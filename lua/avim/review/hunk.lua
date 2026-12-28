-- Native zero-dependency Git Hunk parser and single-hunk Stage / Unstage / Revert engine.
-- Uses `git diff -U0` + `git apply --unidiff-zero` in binary mode to preserve CRLF/LF and UTF-8 paths.
-- Coexists intentionally with `gitsigns.nvim`: gitsigns handles live gutter signs and inline blame,
-- while this engine guarantees byte-exact CRLF hunk apply on Windows and zero-plugin Review workbench support.

local git = require("avim.core.git")

local M = {}

local function git_run(root, args, stdin_bytes)
  local ok, out, err = git.run(root, args, { text = false, stdin = stdin_bytes })
  return ok, out, err
end

---Parse a `git diff -U0` unified diff output into structured hunk descriptors.
---Preserves raw line endings (including `\r` on CRLF files) so generated patches apply byte-cleanly.
---@param diff_bytes string
---@return table[]
function M.parse_diff(diff_bytes)
  if type(diff_bytes) ~= "string" or diff_bytes == "" then
    return {}
  end

  local raw_lines = vim.split(diff_bytes, "\n", { plain = true })
  if #raw_lines > 0 and raw_lines[#raw_lines] == "" then
    table.remove(raw_lines, #raw_lines)
  end

  local file_header = {}
  local hunks = {}
  local current = nil
  local in_header = true
  local meta = { binary = false, mode_only = false, rename_only = false }
  local saw_mode = false
  local saw_rename = false

  for _, line in ipairs(raw_lines) do
    local clean = line:gsub("\r$", "")
    if clean:match("^diff %-%-git ") then
      in_header = true
      file_header = { line }
      current = nil
    else
      local os_s, oc_s, ns_s, nc_s = clean:match("^@@ %-(%d+),?(%d*) %+(%d+),?(%d*) @@")
      if os_s and ns_s then
        in_header = false
        local old_start = tonumber(os_s) or 0
        local old_count = (oc_s ~= "" and tonumber(oc_s)) or 1
        local new_start = tonumber(ns_s) or 0
        local new_count = (nc_s ~= "" and tonumber(nc_s)) or 1
        local start_line = new_count > 0 and new_start or math.max(1, new_start)
        local end_line = new_count > 0 and (new_start + new_count - 1) or math.max(1, new_start + 1)

        current = {
          header = vim.deepcopy(file_header),
          hunk_header = line,
          lines = {},
          old_start = old_start,
          old_count = old_count,
          new_start = new_start,
          new_count = new_count,
          start_line = start_line,
          end_line = end_line,
        }
        hunks[#hunks + 1] = current
      elseif in_header then
        file_header[#file_header + 1] = line
        if clean:match("^Binary files ") or clean == "GIT binary patch" then
          meta.binary = true
        elseif clean:match("^old mode ") or clean:match("^new mode ") then
          saw_mode = true
        elseif clean:match("^rename from ") or clean:match("^rename to ") then
          saw_rename = true
        end
      elseif current then
        current.lines[#current.lines + 1] = line
      end
    end
  end

  if #hunks == 0 and not meta.binary then
    meta.mode_only = saw_mode
    meta.rename_only = saw_rename
  end

  return hunks, meta
end

---Locate the hunk containing `lnum` (1-indexed line in the working tree / target version).
---Prioritizes non-deletion hunks covering `lnum` before falling back to adjacent pure-deletion hunks.
---@param hunks table[]
---@param lnum integer
---@return table|nil hunk, integer|nil index
function M.find_hunk_at_line(hunks, lnum)
  if type(hunks) ~= "table" or type(lnum) ~= "number" then
    return nil, nil
  end
  for i, h in ipairs(hunks) do
    if h.new_count > 0 and lnum >= h.start_line and lnum <= h.end_line then
      return h, i
    end
  end
  for i, h in ipairs(hunks) do
    if h.new_count == 0 then
      -- Pure deletion hunk sits between new_start and new_start + 1 (or line 1 if deleted at BOF)
      if lnum == h.new_start or lnum == h.new_start + 1 or (h.new_start == 0 and lnum == 1) then
        return h, i
      end
    end
  end
  return nil, nil
end

---Serialize a single parsed hunk into a standalone unified patch accepted by `git apply --unidiff-zero`.
---@param hunk table
---@return string
function M.build_patch(hunk)
  local parts = {}
  for _, l in ipairs(hunk.header or {}) do
    parts[#parts + 1] = l
  end
  parts[#parts + 1] = hunk.hunk_header
  for _, l in ipairs(hunk.lines or {}) do
    parts[#parts + 1] = l
  end
  return table.concat(parts, "\n") .. "\n"
end

---List hunks for a file (`mode` = "unstaged" | "staged").
---@param root string
---@param rel_path string
---@param mode? "unstaged"|"staged"
---@return table[] hunks, { binary: boolean, mode_only: boolean, rename_only: boolean } meta
function M.list_hunks(root, rel_path, mode)
  local args = {
    "diff",
    "-U0",
    "--no-color",
    "--src-prefix=a/",
    "--dst-prefix=b/",
    "--no-ext-diff",
    "--no-textconv",
  }
  if mode == "staged" then
    args[#args + 1] = "--cached"
  end
  args[#args + 1] = "--"
  args[#args + 1] = rel_path

  local ok, out, err = git_run(root, args)
  if not ok then
    return {}, { binary = false, mode_only = false, rename_only = false, git_error = vim.trim(err ~= "" and err or "git diff failed") }
  end
  if out == "" then
    return {}, { binary = false, mode_only = false, rename_only = false }
  end
  return M.parse_diff(out)
end

local function is_untracked_file(root, rel_path)
  local ok, out = git_run(root, { "status", "--porcelain=v1", "-z", "--", rel_path })
  return ok and #out >= 2 and out:sub(1, 2) == "??"
end

local function missing_hunk_reason(root, rel_path, lnum, label, meta)
  if meta and meta.git_error then
    return ("git diff failed for %s: %s"):format(rel_path, tostring(meta.git_error))
  end
  if meta and meta.binary then
    return ("%s is a binary file — use file-level stage/revert instead of hunk operations"):format(rel_path)
  end
  if meta and (meta.mode_only or meta.rename_only) then
    return ("%s has only mode/rename metadata changes (no text hunks) — use file-level stage/revert"):format(rel_path)
  end
  if is_untracked_file(root, rel_path) then
    return ("%s is untracked — use file-level stage/revert (`s` / `X` or :AVimReviewStage) instead of hunk operations"):format(rel_path)
  end
  return ("no %s hunk at %s:L%d"):format(label, rel_path, lnum)
end

---Stage only the unstaged hunk at `lnum` in `rel_path`.
---@param root string
---@param rel_path string
---@param lnum integer
---@return boolean ok, string|nil err
function M.stage_hunk(root, rel_path, lnum)
  local hunks, meta = M.list_hunks(root, rel_path, "unstaged")
  local hunk = M.find_hunk_at_line(hunks, lnum)
  if not hunk then
    return false, missing_hunk_reason(root, rel_path, lnum, "unstaged", meta)
  end
  local patch = M.build_patch(hunk)
  local ok, _, err = git_run(root, { "apply", "--cached", "--unidiff-zero", "-" }, patch)
  if not ok then
    return false, vim.trim(tostring(err))
  end
  return true, nil
end

---Unstage only the staged hunk at `lnum` in `rel_path` (working tree untouched).
---@param root string
---@param rel_path string
---@param lnum integer
---@return boolean ok, string|nil err
function M.unstage_hunk(root, rel_path, lnum)
  local hunks, meta = M.list_hunks(root, rel_path, "staged")
  local hunk = M.find_hunk_at_line(hunks, lnum)
  if not hunk then
    return false, missing_hunk_reason(root, rel_path, lnum, "staged", meta)
  end
  local patch = M.build_patch(hunk)
  local ok, _, err = git_run(root, { "apply", "--cached", "--reverse", "--unidiff-zero", "-" }, patch)
  if not ok then
    return false, vim.trim(tostring(err))
  end
  return true, nil
end

---Revert (reject) only the hunk at `lnum` in `rel_path`.
---Reverts an unstaged hunk directly in the working tree; if none exists at `lnum`,
---checks staged hunks against HEAD and reverses the hunk from both index and working tree.
---@param root string
---@param rel_path string
---@param lnum integer
---@return boolean ok, string|nil err
function M.revert_hunk(root, rel_path, lnum)
  local unstaged, u_meta = M.list_hunks(root, rel_path, "unstaged")
  local hunk = M.find_hunk_at_line(unstaged, lnum)
  if hunk then
    local patch = M.build_patch(hunk)
    local ok, _, err = git_run(root, { "apply", "--reverse", "--unidiff-zero", "-" }, patch)
    if not ok then
      return false, vim.trim(tostring(err))
    end
    return true, nil
  end

  local staged, s_meta = M.list_hunks(root, rel_path, "staged")
  local shunk = M.find_hunk_at_line(staged, lnum)
  if shunk then
    if #unstaged > 0 then
      return false, "file has unstaged edits that shift line numbers — stage/revert unstaged changes or use :AVimReviewUnstageHunk first"
    end
    local patch = M.build_patch(shunk)
    -- `--index` atomically validates and reverses the hunk in both index and working tree
    local ok_both, _, err_both = git_run(root, { "apply", "--index", "--reverse", "--unidiff-zero", "-" }, patch)
    if ok_both then
      return true, nil
    end
    return false, vim.trim(tostring(err_both))
  end

  local combined_meta = {
    binary = u_meta.binary or s_meta.binary,
    mode_only = u_meta.mode_only or s_meta.mode_only,
    rename_only = u_meta.rename_only or s_meta.rename_only,
  }
  return false, missing_hunk_reason(root, rel_path, lnum, "changed", combined_meta)
end

return M

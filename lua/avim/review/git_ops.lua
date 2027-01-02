local git = require("avim.core.git")
local platform = require("avim.core.platform")
local project = require("avim.core.project")

local M = {}

local MAX_UNTRACKED_STAT_BYTES = 512 * 1024

local function git_system(root, args, binary)
  local ok, stdout, stderr = git.run(root, args, { text = not binary, timeout = 15000 })
  return ok, stdout, stderr
end

local function git_system_async(root, args, binary, cb)
  git.run_async(root, args, { text = not binary, timeout = 15000 }, function(ok, stdout, stderr)
    cb(ok, stdout, stderr)
  end)
end

---Parse `git status --porcelain=v1 -z -uall` output safely (re-exported from `avim.core.git`).
M.parse_porcelain_z = git.parse_porcelain_z

---Parse `git diff HEAD --numstat -z` output safely (UTF-8/Chinese, spaces, renames, binary files).
---@param out string|nil
---@return table<string, { added?: integer, deleted?: integer, binary: boolean }>
function M.parse_numstat_z(out)
  local stats = {}
  if not out or out == "" then
    return stats
  end

  local pos = 1
  local len = #out
  while pos <= len do
    local nul = out:find("\0", pos, true)
    if not nul then
      break
    end
    local token = out:sub(pos, nul - 1)
    pos = nul + 1
    local add_s, del_s, path = token:match("^([^\t]+)\t([^\t]+)\t(.*)$")
    if add_s then
      local target_path = path
      if target_path == "" then
        local old_nul = out:find("\0", pos, true)
        if not old_nul then
          break
        end
        pos = old_nul + 1
        local new_nul = out:find("\0", pos, true)
        if not new_nul then
          break
        end
        target_path = out:sub(pos, new_nul - 1)
        pos = new_nul + 1
      end
      if target_path ~= "" then
        if add_s == "-" or del_s == "-" then
          stats[target_path] = { binary = true }
        else
          stats[target_path] = {
            added = tonumber(add_s) or 0,
            deleted = tonumber(del_s) or 0,
            binary = false,
          }
        end
      end
    end
  end
  return stats
end

---Lightweight line count for untracked (or pre-initial-commit added) files under size guard.
---@param root string
---@param rel_path string
---@return { added?: integer, deleted?: integer, binary?: boolean }|nil
local function count_worktree_lines(root, rel_path)
  if not rel_path or rel_path == "" or rel_path:sub(-1) == "/" then
    return nil
  end
  local uv = vim.uv or vim.loop
  local abs = root .. "/" .. rel_path
  local st = uv.fs_stat(abs)
  if not st or st.type ~= "file" then
    return nil
  end
  if st.size == 0 then
    return { added = 0, deleted = 0, binary = false }
  end
  if st.size > MAX_UNTRACKED_STAT_BYTES then
    return nil
  end
  local fd = uv.fs_open(abs, "r", 438)
  if not fd then
    return nil
  end
  local data = uv.fs_read(fd, st.size, 0)
  uv.fs_close(fd)
  if not data or data == "" then
    return { added = 0, deleted = 0, binary = false }
  end
  if data:find("\0", 1, true) then
    return { binary = true }
  end
  local count = 0
  for _ in data:gmatch("\n") do
    count = count + 1
  end
  if data:sub(-1) ~= "\n" then
    count = count + 1
  end
  return { added = count, deleted = 0, binary = false }
end

local function attach_diff_stats(root, entries, numstat_ok, numstat_out)
  local stats = numstat_ok and M.parse_numstat_z(numstat_out) or {}
  for _, entry in ipairs(entries) do
    local st = stats[entry.path]
    if not st and (entry.untracked or (not numstat_ok and entry.xy and entry.xy:sub(1, 1) == "A")) then
      st = count_worktree_lines(root, entry.path)
    end
    if st then
      entry.added = st.added
      entry.deleted = st.deleted
      entry.binary = st.binary == true
    end
  end
  return entries
end

local function interpret_changed_files(ok, out, stderr)
  if not ok then
    local detail = vim.trim(tostring(stderr or ""))
    return {}, detail ~= "" and detail or "git status failed (not a git repository?)"
  end
  return M.parse_porcelain_z(out), nil
end

local function query_changed_files(root, cb)
  root = root or project.root()
  local status_args = { "status", "--porcelain=v1", "-z", "-uall" }
  local numstat_args = { "diff", "HEAD", "--numstat", "-z" }
  if cb then
    local pending = 2
    local status_res = nil
    local numstat_res = nil
    local function finish()
      pending = pending - 1
      if pending > 0 then
        return
      end
      local entries, err = interpret_changed_files(status_res[1], status_res[2], status_res[3])
      if not err and #entries > 0 then
        attach_diff_stats(root, entries, numstat_res[1], numstat_res[2])
      end
      cb(entries, err)
    end
    git.dispatch(root, status_args, { text = false, timeout = 15000 }, function(ok, out, stderr)
      status_res = { ok, out, stderr }
      finish()
    end)
    git.dispatch(root, numstat_args, { text = false, timeout = 15000 }, function(ok, out, stderr)
      numstat_res = { ok, out, stderr }
      finish()
    end)
    return nil
  end
  local ok, out, stderr = git.dispatch(root, status_args, { text = false, timeout = 15000 })
  local entries, err = interpret_changed_files(ok, out, stderr)
  if not err and #entries > 0 then
    local ok_stat, stat_out = git.dispatch(root, numstat_args, { text = false, timeout = 15000 })
    attach_diff_stats(root, entries, ok_stat, stat_out)
  end
  return entries, err
end

---Non-blocking git status query (primary API for UI-driven Review refreshes).
---@param root? string
---@param cb fun(entries: table[], err?: string|nil)
function M.changed_files_async(root, cb)
  query_changed_files(root, cb)
end

---Thin synchronous wrapper over `query_changed_files` (safe for UTF-8/Chinese, spaces, renames/copies).
---@param root? string
---@return { status: string, path: string, old_path?: string, untracked: boolean, xy: string }[] entries, string|nil err
function M.changed_files(root)
  return query_changed_files(root)
end

local function populate_head_buf(buf, head_ref_path, ok, out, err)
  if not vim.api.nvim_buf_is_valid(buf) then
    return
  end
  local lines
  if ok then
    local has_crlf = out:find("\r\n", 1, true) ~= nil
    local normalized = has_crlf and out:gsub("\r\n", "\n") or out
    lines = vim.split(normalized, "\n", { plain = true })
    if #lines > 0 and lines[#lines] == "" then
      table.remove(lines, #lines)
    end
    if has_crlf then
      vim.bo[buf].fileformat = "dos"
    end
  else
    vim.notify(("aVim review: could not load HEAD:%s (%s)"):format(head_ref_path, vim.trim(err)), vim.log.levels.WARN)
    lines = { ("-- [HEAD:%s unavailable: %s]"):format(head_ref_path, vim.trim(err)) }
  end
  vim.bo[buf].readonly = false
  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
  vim.bo[buf].readonly = true
end

---Create a read-only HEAD scratch buffer for the left diff pane.
---@param root string
---@param entry table
---@param use_async boolean
---@param is_current fun(): boolean
---@param on_loaded? fun()
---@return integer bufnr
function M.create_head_scratch(root, entry, use_async, is_current, on_loaded)
  local buf = vim.api.nvim_create_buf(false, true)
  local head_ref_path = entry.old_path or entry.path
  local is_added = entry.untracked or (entry.xy and entry.xy:sub(1, 1) == "A")

  vim.bo[buf].buftype = "nofile"
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].buflisted = false
  vim.bo[buf].swapfile = false
  vim.b[buf].avim_review_head = true
  vim.b[buf].avim_review_relpath = entry.path
  pcall(vim.api.nvim_buf_set_name, buf, "HEAD:" .. head_ref_path)
  local ft = vim.filetype.match({ filename = entry.path })
  if ft then
    vim.bo[buf].filetype = ft
  end

  if is_added then
    vim.bo[buf].modifiable = false
    vim.bo[buf].readonly = true
    return buf
  end

  if use_async then
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "-- Loading HEAD:" .. head_ref_path .. "..." })
    vim.bo[buf].modifiable = false
    vim.bo[buf].readonly = true
    git_system_async(root, { "show", "HEAD:" .. head_ref_path }, true, function(ok, out, err)
      if not is_current() or not vim.api.nvim_buf_is_valid(buf) then
        return
      end
      populate_head_buf(buf, head_ref_path, ok, out, err)
      if on_loaded then
        on_loaded()
      end
    end)
  else
    local ok, out, err = git_system(root, { "show", "HEAD:" .. head_ref_path }, true)
    populate_head_buf(buf, head_ref_path, ok, out, err)
  end
  return buf
end

local function resolve_entry(entry_or_path, root, fallback_entry)
  if type(entry_or_path) == "table" and type(entry_or_path.path) == "string" then
    return entry_or_path
  end
  if type(entry_or_path) == "string" and entry_or_path ~= "" then
    for _, e in ipairs(M.changed_files(root)) do
      if e.path == entry_or_path or e.old_path == entry_or_path then
        return e
      end
    end
    return { path = entry_or_path, xy = "  ", untracked = false }
  end
  return fallback_entry
end

---Stage a changed file (or rename pair old_path + path) in git.
---@param entry_or_path? string|table
---@param root string
---@param fallback_entry? table
---@param on_refresh? fun(root: string)
---@return boolean
function M.stage_file(entry_or_path, root, fallback_entry, on_refresh)
  local entry = resolve_entry(entry_or_path, root, fallback_entry)
  if not entry or not entry.path or entry.path == "" then
    vim.notify("aVim review: no file selected to stage", vim.log.levels.WARN)
    return false
  end
  local args = { "add", "-A", "--" }
  if entry.old_path and entry.old_path ~= "" then
    args[#args + 1] = entry.old_path
  end
  args[#args + 1] = entry.path

  local ok, _, err = git_system(root, args)
  if not ok then
    vim.notify("aVim review: git add failed: " .. tostring(err), vim.log.levels.ERROR)
    return false
  end
  local label = entry.old_path and (entry.old_path .. " -> " .. entry.path) or entry.path
  vim.notify("aVim review: staged " .. label, vim.log.levels.INFO)
  if on_refresh then
    on_refresh(root)
  end
  return true
end

local function reload_loaded_buffer(abs_path)
  local target_key = platform.path_key(abs_path)
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_valid(b) and vim.api.nvim_buf_is_loaded(b) then
      local bname = vim.api.nvim_buf_get_name(b)
      if bname ~= "" and platform.path_key(bname) == target_key then
        pcall(vim.api.nvim_buf_call, b, function()
          vim.cmd("silent! edit!")
        end)
      end
    end
  end
end

local function restore_from_head(root, target_path)
  local ok, _, err = git_system(root, { "restore", "--source=HEAD", "--staged", "--worktree", "--", target_path })
  if not ok then
    git_system(root, { "reset", "HEAD", "--", target_path })
    ok, _, err = git_system(root, { "checkout", "HEAD", "--", target_path })
  end
  if ok then
    reload_loaded_buffer(platform.normalize((root .. "/" .. target_path):gsub("/+$", "")))
  end
  return ok, err
end

local function delete_loaded_buffer(abs_path)
  local target_key = platform.path_key(abs_path)
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_valid(b) then
      local bname = vim.api.nvim_buf_get_name(b)
      if bname ~= "" and platform.path_key(bname) == target_key then
        pcall(vim.api.nvim_buf_delete, b, { force = true })
      end
    end
  end
end

local function revert_untracked_path(root, rel_path)
  local abs = platform.normalize((root .. "/" .. rel_path):gsub("/+$", ""))
  if not platform.is_subpath(abs, root) then
    return false, "refusing to delete path outside repository root: " .. abs
  end
  local is_dir = vim.fn.isdirectory(abs) == 1
  local ok = (is_dir and vim.fn.delete(abs, "rf") or vim.fn.delete(abs)) == 0
  if ok then
    delete_loaded_buffer(abs)
    return true, ""
  end
  return false, ("failed to delete untracked " .. (is_dir and "directory: " or "file: ") .. abs)
end

local function revert_tracked_path(root, rel_path)
  if not git_system(root, { "cat-file", "-e", "HEAD:" .. rel_path }) then
    local ok, _, err = git_system(root, { "rm", "-f", "--", rel_path })
    if ok then
      delete_loaded_buffer(root .. "/" .. rel_path)
    end
    return ok, err
  end
  return restore_from_head(root, rel_path)
end

local function revert_rename_pair(root, old_path, rel_path)
  local ok, err
  if git_system(root, { "cat-file", "-e", "HEAD:" .. rel_path }) then
    ok, err = restore_from_head(root, rel_path)
  else
    local ok_rm, _, rm_err = git_system(root, { "rm", "-f", "--", rel_path })
    if ok_rm then
      ok, err = true, ""
      delete_loaded_buffer(root .. "/" .. rel_path)
    else
      git_system(root, { "reset", "HEAD", "--", rel_path })
      ok, err = revert_untracked_path(root, rel_path)
      if not ok and err == "" then
        err = rm_err
      end
    end
  end
  if not ok then
    return false, err
  end
  return restore_from_head(root, old_path)
end

local function has_modified_buffer(root, paths)
  local keys = {}
  for _, rel in ipairs(paths) do
    if rel and rel ~= "" then
      keys[platform.path_key(root .. "/" .. rel)] = true
    end
  end
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_valid(b) and vim.bo[b].modified then
      local bname = vim.api.nvim_buf_get_name(b)
      if bname ~= "" and keys[platform.path_key(bname)] then
        return true
      end
    end
  end
  return false
end

---Revert a changed file (or rename/copy pair) accurately according to its real git status.
---@param entry_or_path? string|table
---@param root string
---@param fallback_entry? table
---@param opts? { force?: boolean, on_done?: fun(ok: boolean) }
---@param on_refresh? fun(root: string)
---@return boolean ok_sync
function M.revert_file(entry_or_path, root, fallback_entry, opts, on_refresh)
  opts = opts or {}
  local entry = resolve_entry(entry_or_path, root, fallback_entry)
  if not entry or not entry.path or entry.path == "" then
    vim.notify("aVim review: no file selected to revert", vim.log.levels.WARN)
    return false
  end

  local rel_path = entry.path
  local old_path = entry.old_path
  local label = old_path and (old_path .. " -> " .. rel_path) or rel_path

  local function do_revert()
    local ok, err
    local check_paths = { rel_path }
    if old_path and old_path ~= "" then
      check_paths[#check_paths + 1] = old_path
      ok, err = revert_rename_pair(root, old_path, rel_path)
    else
      local _, st_out = git_system(root, { "status", "--porcelain=v1", "-z", "--", rel_path }, true)
      local xy = #st_out >= 2 and st_out:sub(1, 2) or ""
      if xy == "??" then
        ok, err = revert_untracked_path(root, rel_path)
      else
        ok, err = revert_tracked_path(root, rel_path)
      end
    end

    if not ok then
      vim.notify("aVim review: revert failed: " .. vim.trim(tostring(err)), vim.log.levels.ERROR)
      if opts.on_done then opts.on_done(false) end
      return false
    end

    local verify_args = { "status", "--porcelain=v1", "--" }
    for _, p in ipairs(check_paths) do
      verify_args[#verify_args + 1] = p
    end
    local _, after = git_system(root, verify_args)
    if vim.trim(after) ~= "" then
      vim.notify("aVim review: revert incomplete for " .. label .. " (" .. vim.trim(after) .. ")", vim.log.levels.WARN)
      if opts.on_done then opts.on_done(false) end
      return false
    end

    vim.notify("aVim review: reverted " .. label, vim.log.levels.INFO)
    if on_refresh then
      on_refresh(root)
    end
    if opts.on_done then opts.on_done(true) end
    return true
  end

  if opts.force then
    return do_revert()
  end

  local warn_unsaved = has_modified_buffer(root, { rel_path, old_path })
  local msg = warn_unsaved
      and (label .. "\nDiscards unsaved buffer edits!")
    or label

  require("avim.ui.dialogs").confirm({
    title = "Revert File",
    message = msg,
    default_id = "cancel",
    choices = {
      { id = "confirm", label = "Revert", key = "y", hl = "AVimBadgeError" },
      { id = "cancel", label = "Cancel", key = "n", hl = "AVimMuted" },
    },
  }, function(choice)
    if choice and choice.id == "confirm" then
      do_revert()
    elseif opts.on_done then
      opts.on_done(false)
    end
  end)
  return false
end

return M

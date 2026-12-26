local agent = require("avim.agent")
local git = require("avim.core.git")
local hunk = require("avim.review.hunk")
local keymaps = require("avim.core.keymaps")
local platform = require("avim.core.platform")
local workspace = require("avim.workspace")

local M = {}

local review_tab = nil
local files_buf = nil
local files_win = nil
local left_win = nil
local right_win = nil
local current_root = nil
local current_entries = {}
local rendered_count = 0
local current_index = nil
local diff_mapped_bufs = {} -- bufnr -> { next_hunk = bool, prev_hunk = bool }
local autoread_augroup_bufs = {} -- bufnr -> true
local open_seq = 0
local refresh_seq = 0

local function git_system(root, args, binary)
  local ok, stdout, stderr = git.run(root, args, { text = not binary, timeout = 15000 })
  return ok, stdout, stderr
end

local function git_system_async(root, args, binary, cb)
  git.run_async(root, args, { text = not binary, timeout = 15000 }, function(ok, stdout, stderr)
    cb(ok, stdout, stderr)
  end)
end

local function parse_porcelain_z(out)
  if not out or out == "" then
    return {}
  end

  local entries = {}
  local pos = 1
  local len = #out
  while pos <= len do
    local nul = out:find("\0", pos, true)
    if not nul then
      break
    end
    local token = out:sub(pos, nul - 1)
    pos = nul + 1
    if #token >= 4 then
      local xy = token:sub(1, 2)
      local path = token:sub(4)
      local old_path = nil
      local x, y = xy:sub(1, 1), xy:sub(2, 2)
      if x == "R" or y == "R" or x == "C" or y == "C" then
        local next_nul = out:find("\0", pos, true)
        if next_nul then
          old_path = out:sub(pos, next_nul - 1)
          pos = next_nul + 1
        end
      end
      local untracked = xy == "??"
      local tag = untracked and "??" or xy:gsub(" ", "")
      if tag == "" then
        tag = "M"
      end
      entries[#entries + 1] = {
        status = tag,
        xy = xy,
        path = path,
        old_path = old_path,
        untracked = untracked,
      }
    end
  end
  return entries
end

---List changed files in the git repository (safe for UTF-8/Chinese, spaces, and renames/copies).
---Preserves old_path for R/C entries so HEAD snapshots resolve accurately.
---@param root? string
---@return { status: string, path: string, old_path?: string, untracked: boolean, xy: string }[] entries, string|nil err
function M.changed_files(root)
  root = root or workspace.root()
  local ok, out, stderr = git_system(root, { "status", "--porcelain=v1", "-z", "-uall" }, true)
  if not ok then
    local detail = vim.trim(tostring(stderr or ""))
    return {}, detail ~= "" and detail or "git status failed (not a git repository?)"
  end
  return parse_porcelain_z(out), nil
end

---Non-blocking git status query for UI-driven Review refreshes on large repositories.
---@param root? string
---@param cb fun(entries: table[], err?: string|nil)
function M.changed_files_async(root, cb)
  root = root or workspace.root()
  git_system_async(root, { "status", "--porcelain=v1", "-z", "-uall" }, true, function(ok, out, stderr)
    if not ok then
      local detail = vim.trim(tostring(stderr or ""))
      cb({}, detail ~= "" and detail or "git status failed (not a git repository?)")
      return
    end
    cb(parse_porcelain_z(out), nil)
  end)
end

---Build a structured code-review prompt with relative path, line range, code, and optional comment.
---@param opts { path: string, start_line: integer, end_line: integer, lines: string[], comment?: string, is_head?: boolean }
---@return string
function M.format_review_payload(opts)
  local range = opts.start_line == opts.end_line
      and ("L" .. tostring(opts.start_line))
    or ("L" .. tostring(opts.start_line) .. "-L" .. tostring(opts.end_line))
  local qualifier = opts.is_head and " (HEAD snapshot)" or ""
  local header = ("Review comment on `%s:%s`%s"):format(opts.path, range, qualifier)
  local parts = { header }
  if opts.comment and opts.comment ~= "" then
    parts[#parts + 1] = "Comment: " .. opts.comment
  end
  if opts.lines and #opts.lines > 0 then
    parts[#parts + 1] = "```"
    for _, l in ipairs(opts.lines) do
      parts[#parts + 1] = l
    end
    parts[#parts + 1] = "```"
  end
  return table.concat(parts, "\n")
end

local function resolve_buffer_relpath(bufnr)
  if not vim.api.nvim_buf_is_valid(bufnr) then
    return "[No Name]", false
  end
  if vim.b[bufnr].avim_review_relpath then
    return vim.b[bufnr].avim_review_relpath, vim.b[bufnr].avim_review_head == true
  end

  local full_path = vim.api.nvim_buf_get_name(bufnr)
  if full_path == "" then
    return "[No Name]", false
  end
  local root = current_root or workspace.root()
  local norm = platform.normalize(full_path)
  local norm_root = platform.normalize(root)
  local prefix = norm_root:sub(-1) == "/" and norm_root or (norm_root .. "/")
  if platform.path_key(norm):sub(1, #prefix) == platform.path_key(prefix) then
    return norm:sub(#prefix + 1), false
  end
  return vim.fn.fnamemodify(full_path, ":~:."), false
end

local function capture_selection(bufnr, opts)
  if opts.lines then
    return opts.line1 or 1, opts.line2 or (opts.line1 or 1), opts.lines
  end
  if opts.line1 and opts.line2 then
    local lines = vim.api.nvim_buf_get_lines(bufnr, opts.line1 - 1, opts.line2, false)
    return opts.line1, opts.line2, lines
  end

  local mode = vim.fn.mode()
  if mode == "v" or mode == "V" or mode == "\22" then
    local p1 = vim.fn.getpos("v")
    local p2 = vim.fn.getpos(".")
    local start_line = math.min(p1[2], p2[2])
    local end_line = math.max(p1[2], p2[2])
    local region = vim.fn.getregion(p1, p2, { type = mode })
    return start_line, end_line, region
  end

  local l = vim.api.nvim_win_get_cursor(0)[1]
  return l, l, vim.api.nvim_buf_get_lines(bufnr, l - 1, l, false)
end

---Send current selection (or current line) with file path, line range, and optional comment to Agent.
---Returns `(sent_or_nil, status)` where `(nil, "pending")` indicates an async comment prompt or multi-agent picker is open.
---@param opts? { submit?: boolean, ask_comment?: boolean, comment?: string, line1?: integer, line2?: integer, lines?: string[], bufnr?: integer, target_bufnr?: integer, prompt_multi?: boolean, on_done?: fun(sent: boolean) }
---@return boolean|nil, "sent"|"pending"|"empty"|"cancelled"|"failed"
function M.send_selection(opts)
  opts = opts or {}
  local bufnr = opts.bufnr or vim.api.nvim_get_current_buf()
  local rel_path, is_head = resolve_buffer_relpath(bufnr)
  local start_line, end_line, selected = capture_selection(bufnr, opts)

  local function deliver(comment)
    local payload = M.format_review_payload({
      path = rel_path,
      start_line = start_line,
      end_line = end_line,
      lines = selected,
      comment = comment,
      is_head = is_head,
    })
    local submit = opts.submit
    if submit == nil then
      submit = comment ~= nil and comment ~= ""
    end
    local sent, status = agent.send(payload, {
      bufnr = opts.target_bufnr,
      submit = submit,
      prompt_multi = opts.prompt_multi,
      on_sent = function()
        vim.notify(("aVim review: sent %s:L%d-L%d to agent"):format(rel_path, start_line, end_line), vim.log.levels.INFO)
      end,
      on_done = opts.on_done,
    })
    return sent, status
  end

  if opts.comment ~= nil then
    return deliver(opts.comment)
  end
  if opts.ask_comment == false then
    return deliver("")
  end

  local settled = false
  local res_ok, res_status = nil, "pending"
  vim.ui.input({ prompt = ("Review comment for %s (empty = paste draft): "):format(rel_path) }, function(input)
    settled = true
    if input == nil then
      res_ok, res_status = false, "cancelled"
      if opts.on_done then
        opts.on_done(false)
      end
      return
    end
    res_ok, res_status = deliver(input)
  end)
  if settled then
    return res_ok, res_status
  end
  return nil, "pending"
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

local function create_head_scratch(root, entry, use_async, seq)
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
      if seq ~= open_seq or not vim.api.nvim_buf_is_valid(buf) then
        return
      end
      populate_head_buf(buf, head_ref_path, ok, out, err)
      if review_tab and vim.api.nvim_tabpage_is_valid(review_tab) then
        pcall(vim.cmd, "diffupdate")
      end
    end)
  else
    local ok, out, err = git_system(root, { "show", "HEAD:" .. head_ref_path }, true)
    populate_head_buf(buf, head_ref_path, ok, out, err)
  end
  return buf
end

local function send_visual_with_prompt()
  local bufnr = vim.api.nvim_get_current_buf()
  local mode = vim.fn.mode()
  local p1 = vim.fn.getpos("v")
  local p2 = vim.fn.getpos(".")
  local start_line = math.min(p1[2], p2[2])
  local end_line = math.max(p1[2], p2[2])
  local region = vim.fn.getregion(p1, p2, { type = mode })
  local esc = vim.api.nvim_replace_termcodes("<Esc>", true, false, true)
  vim.api.nvim_feedkeys(esc, "nx", false)
  M.send_selection({
    bufnr = bufnr,
    line1 = start_line,
    line2 = end_line,
    lines = region,
    ask_comment = true,
  })
end

local function has_existing_keymap(buf, mode, lhs)
  for _, m in ipairs(vim.api.nvim_buf_get_keymap(buf, mode)) do
    if m.lhs == lhs then
      return true
    end
  end
  for _, m in ipairs(vim.api.nvim_get_keymap(mode)) do
    if m.lhs == lhs then
      return true
    end
  end
  return false
end

local function wire_diff_keymaps(buf)
  local added = {}
  if not has_existing_keymap(buf, "n", "]h") then
    vim.keymap.set("n", "]h", "]c", { buffer = buf, remap = false, silent = true, desc = "Next diff hunk" })
    added.next_hunk = true
  end
  if not has_existing_keymap(buf, "n", "[h") then
    vim.keymap.set("n", "[h", "[c", { buffer = buf, remap = false, silent = true, desc = "Previous diff hunk" })
    added.prev_hunk = true
  end
  if next(added) ~= nil then
    diff_mapped_bufs[buf] = added
  end
end

local function unwire_diff_keymaps(buf)
  local added = diff_mapped_bufs[buf]
  if not added then
    return
  end
  diff_mapped_bufs[buf] = nil
  if not vim.api.nvim_buf_is_valid(buf) then
    return
  end
  if added.next_hunk then
    pcall(vim.keymap.del, "n", "]h", { buffer = buf })
  end
  if added.prev_hunk then
    pcall(vim.keymap.del, "n", "[h", { buffer = buf })
  end
end

local function unwire_all_diff_keymaps()
  local bufs = vim.tbl_keys(diff_mapped_bufs)
  for _, buf in ipairs(bufs) do
    unwire_diff_keymaps(buf)
  end
end

local function clear_autoread_augroups()
  for buf in pairs(autoread_augroup_bufs) do
    pcall(vim.api.nvim_del_augroup_by_name, "avim_review_autoread_" .. buf)
  end
  autoread_augroup_bufs = {}
end

local function clear_diff_panes()
  unwire_all_diff_keymaps()
  clear_autoread_augroups()
  if left_win and vim.api.nvim_win_is_valid(left_win) then
    vim.api.nvim_win_call(left_win, function()
      pcall(vim.cmd, "diffoff")
      local blank = vim.api.nvim_create_buf(false, true)
      vim.bo[blank].buftype = "nofile"
      vim.bo[blank].bufhidden = "wipe"
      vim.bo[blank].modifiable = false
      vim.api.nvim_win_set_buf(left_win, blank)
    end)
  end
  if right_win and vim.api.nvim_win_is_valid(right_win) then
    vim.api.nvim_win_call(right_win, function()
      pcall(vim.cmd, "diffoff")
      local blank = vim.api.nvim_create_buf(false, true)
      vim.bo[blank].buftype = "nofile"
      vim.bo[blank].bufhidden = "wipe"
      vim.bo[blank].modifiable = false
      vim.api.nvim_win_set_buf(right_win, blank)
    end)
  end
  current_index = nil
end

local function open_entry(idx, opts)
  opts = opts or {}
  local entry = current_entries[idx]
  if not entry then
    return
  end
  if not (left_win and vim.api.nvim_win_is_valid(left_win) and right_win and vim.api.nvim_win_is_valid(right_win)) then
    return
  end
  current_index = idx
  open_seq = open_seq + 1
  local seq = open_seq
  unwire_all_diff_keymaps()
  clear_autoread_augroups()

  vim.api.nvim_win_call(left_win, function()
    pcall(vim.cmd, "diffoff")
  end)
  vim.api.nvim_win_call(right_win, function()
    pcall(vim.cmd, "diffoff")
  end)

  local use_async = opts.async == true and #vim.api.nvim_list_uis() > 0
  local head_buf = create_head_scratch(current_root, entry, use_async, seq)
  vim.api.nvim_win_set_buf(left_win, head_buf)
  wire_diff_keymaps(head_buf)

  local abs_path = current_root .. "/" .. entry.path
  if vim.fn.filereadable(abs_path) == 1 then
    platform.open_file(abs_path, right_win)
  end
  vim.api.nvim_win_call(right_win, function()
    if vim.fn.filereadable(abs_path) ~= 1 then
      local deleted_buf = vim.api.nvim_create_buf(false, true)
      vim.api.nvim_win_set_buf(right_win, deleted_buf)
      vim.bo[deleted_buf].buftype = "nofile"
      vim.bo[deleted_buf].bufhidden = "wipe"
      vim.bo[deleted_buf].modifiable = false
      vim.b[deleted_buf].avim_review_relpath = entry.path
      pcall(vim.api.nvim_buf_set_name, deleted_buf, "DELETED:" .. entry.path)
    end
    wire_diff_keymaps(vim.api.nvim_get_current_buf())
    vim.cmd("diffthis")
  end)

  vim.api.nvim_win_call(left_win, function()
    vim.cmd("diffthis")
  end)

  local right_buf = vim.api.nvim_win_get_buf(right_win)
  local group = vim.api.nvim_create_augroup("avim_review_autoread_" .. right_buf, { clear = true })
  autoread_augroup_bufs[right_buf] = true
  vim.api.nvim_create_autocmd({ "FileChangedShellPost", "BufWritePost" }, {
    group = group,
    buffer = right_buf,
    callback = function()
      if review_tab and vim.api.nvim_tabpage_is_valid(review_tab) then
        pcall(vim.cmd, "diffupdate")
      end
    end,
  })
end

local show_all_entries = false

local function render_file_list()
  if not (files_buf and vim.api.nvim_buf_is_valid(files_buf)) then
    return
  end
  local lines = {
    " Changed Files (" .. tostring(#current_entries) .. ")",
    " ───────────────────────",
  }
  local max_render = 200
  local shown = show_all_entries and #current_entries or math.min(#current_entries, max_render)
  rendered_count = shown
  for i = 1, shown do
    local e = current_entries[i]
    local display = e.old_path and (e.old_path .. " -> " .. e.path) or e.path
    lines[#lines + 1] = (" [%2s] %s"):format(e.status, display)
  end
  if #current_entries > shown then
    lines[#lines + 1] = (" ... and %d more (<CR> to show all)"):format(#current_entries - shown)
  end
  lines[#lines + 1] = ""
  lines[#lines + 1] = " <CR>/dbl-click open  R refresh"
  lines[#lines + 1] = " s stage  X revert    q close"

  vim.bo[files_buf].modifiable = true
  vim.api.nvim_buf_set_lines(files_buf, 0, -1, false, lines)
  vim.bo[files_buf].modifiable = false

  local ns = vim.api.nvim_create_namespace("avim_review_files_hl")
  vim.api.nvim_buf_clear_namespace(files_buf, ns, 0, -1)
  vim.api.nvim_buf_add_highlight(files_buf, ns, "AVimTitle", 0, 0, -1)
  vim.api.nvim_buf_add_highlight(files_buf, ns, "AVimBorder", 1, 0, -1)
  for i = 1, shown do
    local row = i + 1 -- 0-indexed line for entry i (lines[i + 2])
    vim.api.nvim_buf_add_highlight(files_buf, ns, "AVimKey", row, 1, 5)
    vim.api.nvim_buf_add_highlight(files_buf, ns, "AVimLabel", row, 6, -1)
  end
  if #current_entries > shown then
    vim.api.nvim_buf_add_highlight(files_buf, ns, "AVimMuted", shown + 2, 0, -1)
  end
  vim.api.nvim_buf_add_highlight(files_buf, ns, "AVimMuted", #lines - 2, 0, -1)
  vim.api.nvim_buf_add_highlight(files_buf, ns, "AVimMuted", #lines - 1, 0, -1)
end

local function resolve_entry(entry_or_path, root)
  if type(entry_or_path) == "table" and type(entry_or_path.path) == "string" then
    return entry_or_path
  end
  if type(entry_or_path) == "string" and entry_or_path ~= "" then
    -- Look up full entry (with old_path & xy) from live git status so renames are never lost
    for _, e in ipairs(M.changed_files(root)) do
      if e.path == entry_or_path or e.old_path == entry_or_path then
        return e
      end
    end
    return { path = entry_or_path, xy = "  ", untracked = false }
  end
  local cur = current_index and current_entries[current_index]
  return cur
end

---Stage a changed file (or rename pair old_path + path) in git.
---@param entry_or_path? string|table
---@param root? string
---@return boolean
function M.stage_file(entry_or_path, root)
  root = root or current_root or workspace.root()
  local entry = resolve_entry(entry_or_path, root)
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
  if review_tab and vim.api.nvim_tabpage_is_valid(review_tab) then
    if #vim.api.nvim_list_uis() > 0 then
      M.refresh_async(root)
    else
      M.refresh(root)
    end
  end
  return true
end

---Revert a changed file (or rename/copy pair) accurately according to its real git status:
---  - rename (old_path present): remove new path AND restore old_path from HEAD
---  - untracked: delete file
---  - staged new (not in HEAD): git rm -f
---  - tracked (staged/unstaged): git restore --staged --worktree (fallback git reset + checkout)
---Verifies git status is clean for ALL affected paths before reporting success.
---When `opts.force == true`, executes synchronously and returns the boolean result.
---Otherwise opens an async confirmation picker, returns `false` immediately, and delivers the real result via `opts.on_done`.
---@param entry_or_path? string|table
---@param root? string
---@param opts? { force?: boolean, on_done?: fun(ok: boolean) }
---@return boolean ok_sync
function M.revert_file(entry_or_path, root, opts)
  opts = opts or {}
  root = root or current_root or workspace.root()
  local entry = resolve_entry(entry_or_path, root)
  if not entry or not entry.path or entry.path == "" then
    vim.notify("aVim review: no file selected to revert", vim.log.levels.WARN)
    return false
  end

  local rel_path = entry.path
  local old_path = entry.old_path
  local label = old_path and (old_path .. " -> " .. rel_path) or rel_path

  local function restore_from_head(target_path)
    local ok, _, err = git_system(root, { "restore", "--source=HEAD", "--staged", "--worktree", "--", target_path })
    if not ok then
      git_system(root, { "reset", "HEAD", "--", target_path })
      ok, _, err = git_system(root, { "checkout", "HEAD", "--", target_path })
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

  local function do_revert()
    local ok, err = false, ""
    local check_paths = { rel_path }

    if old_path and old_path ~= "" then
      check_paths[#check_paths + 1] = old_path
      local new_in_head = git_system(root, { "cat-file", "-e", "HEAD:" .. rel_path })
      if new_in_head then
        ok, err = restore_from_head(rel_path)
      else
        local ok_rm, _, rm_err = git_system(root, { "rm", "-f", "--", rel_path })
        if not ok_rm then
          git_system(root, { "reset", "HEAD", "--", rel_path })
          local abs_new = platform.normalize((root .. "/" .. rel_path):gsub("/+$", ""))
          if platform.is_subpath(abs_new, root) then
            if vim.fn.isdirectory(abs_new) == 1 then
              vim.fn.delete(abs_new, "rf")
            elseif vim.fn.filereadable(abs_new) == 1 then
              vim.fn.delete(abs_new)
            end
          end
          ok = vim.fn.filereadable(abs_new) == 0 and vim.fn.isdirectory(abs_new) == 0
          err = ok and "" or rm_err
        else
          ok = true
        end
        if ok then
          delete_loaded_buffer(root .. "/" .. rel_path)
        end
      end
      if ok then
        local ok_old, old_err = restore_from_head(old_path)
        if not ok_old then
          ok, err = false, old_err
        end
      end
    else
      local _, st_out = git_system(root, { "status", "--porcelain=v1", "-z", "--", rel_path }, true)
      local xy = #st_out >= 2 and st_out:sub(1, 2) or ""

      if xy == "??" then
        local abs = platform.normalize((root .. "/" .. rel_path):gsub("/+$", ""))
        if not platform.is_subpath(abs, root) then
          ok = false
          err = "refusing to delete path outside repository root: " .. abs
        else
          local is_dir = vim.fn.isdirectory(abs) == 1
          ok = (is_dir and vim.fn.delete(abs, "rf") or vim.fn.delete(abs)) == 0
          err = ok and "" or ("failed to delete untracked " .. (is_dir and "directory: " or "file: ") .. abs)
          if ok then
            delete_loaded_buffer(abs)
          end
        end
      else
        local in_head = git_system(root, { "cat-file", "-e", "HEAD:" .. rel_path })
        if not in_head then
          ok, _, err = git_system(root, { "rm", "-f", "--", rel_path })
          if ok then
            delete_loaded_buffer(root .. "/" .. rel_path)
          end
        else
          ok, err = restore_from_head(rel_path)
        end
      end
    end

    if not ok then
      vim.notify("aVim review: revert failed: " .. vim.trim(tostring(err)), vim.log.levels.ERROR)
      if opts.on_done then opts.on_done(false) end
      return false
    end

    -- Verify ALL affected paths (both old_path and rel_path for renames) are clean in git status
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
    if review_tab and vim.api.nvim_tabpage_is_valid(review_tab) then
      if #vim.api.nvim_list_uis() > 0 then
        M.refresh_async(root)
      else
        M.refresh(root)
      end
    end
    if opts.on_done then opts.on_done(true) end
    return true
  end

  local function has_modified_buffer(paths)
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

  if opts.force then
    return do_revert()
  end

  local warn_unsaved = has_modified_buffer({ rel_path, old_path })
  local confirm_label = warn_unsaved
      and ("Revert changes in %s (DISCARDS unsaved buffer edits!)"):format(label)
    or ("Revert changes in " .. label)

  vim.ui.select({
    { id = "cancel", label = "Cancel" },
    { id = "confirm", label = confirm_label },
  }, {
    prompt = warn_unsaved and "Unsaved buffer edits detected — confirm revert:" or "Confirm revert:",
    format_item = function(item) return item.label end,
  }, function(choice)
    if choice and choice.id == "confirm" then
      do_revert()
    elseif opts.on_done then
      opts.on_done(false)
    end
  end)
  return false
end

local function resolve_hunk_target(opts)
  opts = opts or {}
  local root = opts.root or current_root or workspace.root()
  if opts.path and opts.path ~= "" then
    return root, opts.path, opts.lnum or 1, opts.bufnr
  end

  local bufnr = opts.bufnr or vim.api.nvim_get_current_buf()
  local lnum = opts.lnum
  if not lnum then
    if bufnr == vim.api.nvim_get_current_buf() then
      lnum = vim.api.nvim_win_get_cursor(0)[1]
    else
      lnum = 1
    end
  end

  -- When invoked from the HEAD scratch pane, fall back to the right working-tree pane if open
  if vim.b[bufnr].avim_review_head and right_win and vim.api.nvim_win_is_valid(right_win) then
    bufnr = vim.api.nvim_win_get_buf(right_win)
    if not opts.lnum then
      lnum = vim.api.nvim_win_get_cursor(right_win)[1]
    end
  end

  if vim.bo[bufnr].buftype ~= "" then
    return nil, nil, nil, nil, "move cursor into a working-tree file buffer to run hunk actions"
  end
  if vim.bo[bufnr].modified then
    return nil, nil, nil, nil, "save the buffer (:w) before running hunk operations"
  end

  local rel_path = resolve_buffer_relpath(bufnr)
  if not rel_path or rel_path == "[No Name]" then
    return nil, nil, nil, nil, "current buffer has no file path"
  end
  return root, rel_path, lnum, bufnr, nil
end

local function refresh_after_hunk(root, bufnr, reload_buf)
  if reload_buf and bufnr and vim.api.nvim_buf_is_valid(bufnr) and not vim.bo[bufnr].modified then
    pcall(vim.api.nvim_buf_call, bufnr, function()
      pcall(vim.cmd, "edit!")
    end)
  end
  if review_tab and vim.api.nvim_tabpage_is_valid(review_tab) then
    if #vim.api.nvim_list_uis() > 0 then
      M.refresh_async(root)
    else
      M.refresh(root)
    end
  end
end

---Stage only the unstaged diff hunk at the cursor (or specified file/line).
---@param opts? { root?: string, path?: string, lnum?: integer, bufnr?: integer }
---@return boolean
function M.stage_hunk(opts)
  local root, rel_path, lnum, bufnr, err = resolve_hunk_target(opts)
  if not root then
    vim.notify("aVim review: " .. tostring(err), vim.log.levels.WARN)
    return false
  end
  local ok, herr = hunk.stage_hunk(root, rel_path, lnum)
  if not ok then
    vim.notify("aVim review: stage hunk failed — " .. tostring(herr), vim.log.levels.WARN)
    return false
  end
  vim.notify(("aVim review: staged hunk at %s:L%d"):format(rel_path, lnum), vim.log.levels.INFO)
  refresh_after_hunk(root, bufnr, false)
  return true
end

---Unstage only the staged diff hunk at the cursor (or specified file/line).
---@param opts? { root?: string, path?: string, lnum?: integer, bufnr?: integer }
---@return boolean
function M.unstage_hunk(opts)
  local root, rel_path, lnum, bufnr, err = resolve_hunk_target(opts)
  if not root then
    vim.notify("aVim review: " .. tostring(err), vim.log.levels.WARN)
    return false
  end
  local ok, herr = hunk.unstage_hunk(root, rel_path, lnum)
  if not ok then
    vim.notify("aVim review: unstage hunk failed — " .. tostring(herr), vim.log.levels.WARN)
    return false
  end
  vim.notify(("aVim review: unstaged hunk at %s:L%d"):format(rel_path, lnum), vim.log.levels.INFO)
  refresh_after_hunk(root, bufnr, false)
  return true
end

---Revert (reject) only the diff hunk at the cursor (or specified file/line).
---Prompts for confirmation unless `opts.force == true`.
---@param opts? { root?: string, path?: string, lnum?: integer, bufnr?: integer, force?: boolean, on_done?: fun(ok: boolean) }
---@return boolean
function M.revert_hunk(opts)
  opts = opts or {}
  local root, rel_path, lnum, bufnr, err = resolve_hunk_target(opts)
  if not root then
    vim.notify("aVim review: " .. tostring(err), vim.log.levels.WARN)
    if opts.on_done then opts.on_done(false) end
    return false
  end

  local function execute()
    local ok, herr = hunk.revert_hunk(root, rel_path, lnum)
    if not ok then
      vim.notify("aVim review: revert hunk failed — " .. tostring(herr), vim.log.levels.WARN)
      if opts.on_done then opts.on_done(false) end
      return false
    end
    vim.notify(("aVim review: reverted hunk at %s:L%d"):format(rel_path, lnum), vim.log.levels.INFO)
    refresh_after_hunk(root, bufnr, true)
    if opts.on_done then opts.on_done(true) end
    return true
  end

  if opts.force then
    return execute()
  end

  vim.ui.select({
    { id = "cancel", label = "Cancel" },
    { id = "confirm", label = ("Revert hunk at %s:L%d"):format(rel_path, lnum) },
  }, {
    prompt = "Confirm hunk revert:",
    format_item = function(item) return item.label end,
  }, function(choice)
    if choice and choice.id == "confirm" then
      execute()
    elseif opts.on_done then
      opts.on_done(false)
    end
  end)
  return false
end

---Refresh the Review workbench (clears stale Diff panes when repo is clean).
---@param force_root? string
function M.refresh(force_root)
  current_root = force_root or current_root or workspace.root()
  local entries, git_err = M.changed_files(current_root)
  if git_err then
    vim.notify("aVim review: git status failed — " .. git_err, vim.log.levels.WARN)
    return
  end
  current_entries = entries
  render_file_list()
  if #current_entries == 0 then
    clear_diff_panes()
    vim.notify("aVim review: working tree is clean", vim.log.levels.INFO)
    return
  end
  local idx = (current_index and current_index <= #current_entries) and current_index or 1
  open_entry(idx)
end

---Non-blocking refresh for interactive UI triggers (sidebar `R`, `DirChanged`).
---@param force_root? string
---@param on_done? fun(entries: table[])
function M.refresh_async(force_root, on_done)
  local target_root = force_root or current_root or workspace.root()
  current_root = target_root
  refresh_seq = refresh_seq + 1
  local seq = refresh_seq
  M.changed_files_async(target_root, function(entries, git_err)
    if seq ~= refresh_seq
      or not (review_tab and vim.api.nvim_tabpage_is_valid(review_tab))
      or current_root ~= target_root
    then
      if on_done then on_done(entries) end
      return
    end
    if git_err then
      vim.notify("aVim review: git status failed — " .. git_err, vim.log.levels.WARN)
      if on_done then on_done(entries) end
      return
    end
    current_entries = entries
    render_file_list()
    if #current_entries == 0 then
      clear_diff_panes()
      vim.notify("aVim review: working tree is clean", vim.log.levels.INFO)
    else
      local idx = (current_index and current_index <= #current_entries) and current_index or 1
      open_entry(idx, { async = true })
    end
    if on_done then on_done(entries) end
  end)
end

function M.close()
  unwire_all_diff_keymaps()
  clear_autoread_augroups()
  if review_tab and vim.api.nvim_tabpage_is_valid(review_tab) then
    local prev_tab = vim.api.nvim_get_current_tabpage()
    if #vim.api.nvim_list_tabpages() > 1 then
      vim.api.nvim_set_current_tabpage(review_tab)
      vim.cmd("tabclose")
      if prev_tab ~= review_tab and vim.api.nvim_tabpage_is_valid(prev_tab) then
        vim.api.nvim_set_current_tabpage(prev_tab)
      end
    else
      vim.api.nvim_set_current_tabpage(review_tab)
      pcall(vim.cmd, "diffoff!")
      if files_win and vim.api.nvim_win_is_valid(files_win) and #vim.api.nvim_tabpage_list_wins(review_tab) > 1 then
        pcall(vim.api.nvim_win_close, files_win, true)
      end
      if left_win and vim.api.nvim_win_is_valid(left_win) and #vim.api.nvim_tabpage_list_wins(review_tab) > 1 then
        pcall(vim.api.nvim_win_close, left_win, true)
      end
      local cur_buf = vim.api.nvim_get_current_buf()
      if vim.bo[cur_buf].buftype == "nofile" then
        vim.cmd("enew")
      end
    end
  end
  review_tab = nil
  files_buf = nil
  files_win = nil
  left_win = nil
  right_win = nil
  current_root = nil
  current_entries = {}
  rendered_count = 0
  show_all_entries = false
  current_index = nil
  open_seq = open_seq + 1
  refresh_seq = refresh_seq + 1
end

local function open_with_entries(target_root, entries)
  if #entries == 0 then
    if review_tab and vim.api.nvim_tabpage_is_valid(review_tab) then
      M.close()
    end
    vim.notify("aVim review: no changed files in " .. target_root, vim.log.levels.INFO)
    return false
  end

  current_root = target_root
  current_entries = entries

  if review_tab and vim.api.nvim_tabpage_is_valid(review_tab) then
    vim.api.nvim_set_current_tabpage(review_tab)
    render_file_list()
    local idx = (current_index and current_index <= #current_entries) and current_index or 1
    open_entry(idx, { async = true })
    return true
  end

  vim.cmd("tabnew")
  review_tab = vim.api.nvim_get_current_tabpage()
  left_win = vim.api.nvim_get_current_win()

  vim.cmd("rightbelow vsplit")
  right_win = vim.api.nvim_get_current_win()

  vim.api.nvim_set_current_win(left_win)
  local sidebar_w = math.max(24, math.min(36, math.floor(vim.o.columns * 0.22)))
  vim.cmd("topleft " .. tostring(sidebar_w) .. "vsplit")
  files_win = vim.api.nvim_get_current_win()

  files_buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_win_set_buf(files_win, files_buf)
  vim.bo[files_buf].buftype = "nofile"
  vim.bo[files_buf].bufhidden = "wipe"
  vim.bo[files_buf].buflisted = false
  vim.bo[files_buf].swapfile = false
  vim.bo[files_buf].filetype = "avim-review-files"
  vim.wo[files_win].number = false
  vim.wo[files_win].relativenumber = false
  vim.wo[files_win].signcolumn = "no"
  vim.wo[files_win].winfixwidth = true
  vim.wo[files_win].cursorline = true

  render_file_list()

  local function sidebar_entry_at_cursor()
    local lnum = vim.api.nvim_win_get_cursor(0)[1]
    local idx = lnum - 2
    if idx >= 1 and idx <= rendered_count and idx <= #current_entries then
      return idx, current_entries[idx]
    end
    return nil, nil
  end

  local function open_sidebar_row(focus_right)
    local lnum = vim.api.nvim_win_get_cursor(0)[1]
    if #current_entries > rendered_count and lnum == rendered_count + 3 then
      show_all_entries = true
      render_file_list()
      return
    end
    local idx = sidebar_entry_at_cursor()
    if idx then
      open_entry(idx, { async = true })
      if focus_right and right_win and vim.api.nvim_win_is_valid(right_win) then
        vim.api.nvim_set_current_win(right_win)
      end
    end
  end

  local bopts = { buffer = files_buf, silent = true, nowait = true }
  vim.keymap.set("n", "<CR>", function() open_sidebar_row(true) end, bopts)
  vim.keymap.set("n", "<2-LeftMouse>", function() open_sidebar_row(true) end, bopts)
  vim.keymap.set("n", "o", function() open_sidebar_row(false) end, bopts)

  vim.keymap.set("n", "s", function()
    local _, entry = sidebar_entry_at_cursor()
    if entry then
      M.stage_file(entry, current_root)
    end
  end, bopts)

  vim.keymap.set("n", "X", function()
    local _, entry = sidebar_entry_at_cursor()
    if entry then
      M.revert_file(entry, current_root)
    end
  end, bopts)

  vim.keymap.set("n", "R", function()
    if #vim.api.nvim_list_uis() > 0 then
      M.refresh_async()
    else
      M.refresh()
    end
  end, bopts)
  vim.keymap.set("n", "q", M.close, bopts)

  pcall(vim.api.nvim_win_set_cursor, files_win, { 3, 1 })
  open_entry(1, { async = true })
  vim.api.nvim_set_current_win(right_win)
  return true
end

---Open the native side-by-side Git Diff Review tab (synchronous API).
---@param root? string
---@return boolean
function M.open(root)
  local target_root = root or workspace.root()
  local entries, git_err = M.changed_files(target_root)
  if git_err then
    vim.notify("aVim review: cannot open diff — " .. git_err, vim.log.levels.WARN)
    return false
  end
  return open_with_entries(target_root, entries)
end

---Non-blocking Review open for interactive UI triggers on large repositories.
---@param root? string
---@param on_done? fun(opened: boolean)
function M.open_async(root, on_done)
  local target_root = root or workspace.root()
  M.changed_files_async(target_root, function(entries, git_err)
    if git_err then
      vim.notify("aVim review: cannot open diff — " .. git_err, vim.log.levels.WARN)
      if on_done then on_done(false) end
      return
    end
    local opened = open_with_entries(target_root, entries)
    if on_done then
      on_done(opened)
    end
  end)
end

function M.setup()
  vim.api.nvim_create_user_command("AVimReview", function()
    if #vim.api.nvim_list_uis() > 0 then
      M.open_async()
    else
      M.open()
    end
  end, { desc = "Open side-by-side Git Diff Review workbench" })

  vim.api.nvim_create_user_command("AVimReviewRefresh", function(cmd_opts)
    local target = cmd_opts.bang and workspace.root() or nil
    if #vim.api.nvim_list_uis() > 0 then
      M.refresh_async(target)
    else
      M.refresh(target)
    end
  end, { bang = true, desc = "Refresh Git Diff Review workbench (! = re-anchor to current workspace root)" })

  vim.api.nvim_create_user_command("AVimReviewClose", function()
    M.close()
  end, { desc = "Close Git Diff Review workbench" })

  vim.api.nvim_create_user_command("AVimReviewStage", function()
    M.stage_file()
  end, { desc = "Stage current reviewed file in git" })

  vim.api.nvim_create_user_command("AVimReviewRevert", function(cmd_opts)
    M.revert_file(nil, nil, { force = cmd_opts.bang })
  end, { bang = true, desc = "Revert changes in current reviewed file (! = skip confirmation)" })

  vim.api.nvim_create_user_command("AVimReviewStageHunk", function()
    M.stage_hunk()
  end, { desc = "Stage the diff hunk under the cursor" })

  vim.api.nvim_create_user_command("AVimReviewUnstageHunk", function()
    M.unstage_hunk()
  end, { desc = "Unstage the diff hunk under the cursor" })

  vim.api.nvim_create_user_command("AVimReviewRevertHunk", function(cmd_opts)
    M.revert_hunk({ force = cmd_opts.bang })
  end, { bang = true, desc = "Revert the diff hunk under the cursor (! = skip confirmation)" })

  vim.api.nvim_create_user_command("AVimReviewComment", function(cmd_opts)
    local has_range = cmd_opts.range > 0
    local submit = cmd_opts.bang and true or nil
    M.send_selection({
      line1 = has_range and cmd_opts.line1 or nil,
      line2 = has_range and cmd_opts.line2 or nil,
      comment = cmd_opts.args ~= "" and cmd_opts.args or nil,
      ask_comment = cmd_opts.args == "",
      submit = submit,
    })
  end, { range = true, bang = true, nargs = "?", desc = "Send selection with file/line and review comment to Agent" })

  keymaps.map_default("n", "<leader>gr", "<cmd>AVimReview<cr>", { desc = "Review: open Git Diff workbench" })
  keymaps.map_default("n", "<leader>gs", "<cmd>AVimReviewStageHunk<cr>", { desc = "Review: stage hunk at cursor" })
  keymaps.map_default("n", "<leader>gu", "<cmd>AVimReviewUnstageHunk<cr>", { desc = "Review: unstage hunk at cursor" })
  keymaps.map_default("n", "<leader>gx", "<cmd>AVimReviewRevertHunk<cr>", { desc = "Review: revert hunk at cursor" })
  keymaps.map_default("n", "<leader>ac", function()
    M.send_selection({ ask_comment = true })
  end, { desc = "Review: send line + comment to Agent" })
  keymaps.map_default("x", "<leader>ac", send_visual_with_prompt, { desc = "Review: send selection + comment to Agent" })

  local group = vim.api.nvim_create_augroup("avim_review_dir", { clear = true })
  vim.api.nvim_create_autocmd("DirChanged", {
    group = group,
    callback = function()
      if review_tab and vim.api.nvim_tabpage_is_valid(review_tab) then
        if #vim.api.nvim_list_uis() > 0 then
          M.refresh_async(workspace.root())
        else
          M.refresh(workspace.root())
        end
      else
        current_root = nil
        current_entries = {}
        current_index = nil
      end
    end,
  })
end

return M

-- Side-by-side Git Diff Review workbench orchestrator for aVim (:AVimReview).
-- Delegates diff pane lifecycle & sidebar rendering to `avim.review.panes`,
-- Git file operations to `avim.review.git_ops`, hunk engine to `avim.review.hunk`,
-- and selection handoff to `avim.review.comment`.

local comment = require("avim.review.comment")
local git_ops = require("avim.review.git_ops")
local hunk = require("avim.review.hunk")
local panes = require("avim.review.panes")
local platform = require("avim.core.platform")
local project = require("avim.core.project")

local M = {}

local review_tab = nil
local files_buf = nil
local files_win = nil
local left_win = nil
local right_win = nil
local current_root = nil
local current_entries = {}
local rendered_count = 0
local sidebar_row_map = {}
local show_all_entries = false
local current_index = nil
local open_seq = 0
local refresh_seq = 0

-- Re-export Git status and Review comment helpers for callers and tests
M.changed_files = git_ops.changed_files
M.changed_files_async = git_ops.changed_files_async
M.format_review_payload = comment.format_review_payload
M.format_file_payload = comment.format_file_payload

local function sidebar_entry_at_win(win)
  if not (win and vim.api.nvim_win_is_valid(win)) then
    return nil, nil
  end
  local lnum = vim.api.nvim_win_get_cursor(win)[1]
  local mapped = sidebar_row_map[lnum]
  if type(mapped) == "number" and mapped >= 1 and mapped <= #current_entries then
    return mapped, current_entries[mapped]
  end
  return nil, nil
end

local function entry_by_relpath(rel_path)
  if not rel_path or rel_path == "" then
    return nil
  end
  for _, e in ipairs(current_entries) do
    if e.path == rel_path or e.old_path == rel_path then
      return e
    end
  end
  return nil
end

function M.send_file_comment(opts)
  opts = vim.tbl_extend("force", {}, opts or {})
  local bufnr = opts.bufnr or vim.api.nvim_get_current_buf()
  local entry = nil
  if not opts.path and files_buf and bufnr == files_buf then
    local _, cursor_entry = sidebar_entry_at_win(vim.api.nvim_get_current_win())
    entry = cursor_entry or (current_index and current_entries[current_index] or nil)
    if not entry then
      vim.notify("aVim review: move cursor to a changed file row to send a file comment", vim.log.levels.WARN)
      if opts.on_done then
        opts.on_done(false)
      end
      return false, "empty"
    end
  elseif not opts.path then
    local rel = comment.resolve_buffer_relpath(bufnr, current_root)
    entry = entry_by_relpath(rel)
  end
  if entry then
    opts.path = opts.path or entry.path
    opts.old_path = opts.old_path or entry.old_path
    opts.status = opts.status or entry.status
    if opts.added == nil then opts.added = entry.added end
    if opts.deleted == nil then opts.deleted = entry.deleted end
    if opts.binary == nil then opts.binary = entry.binary end
  end
  return comment.send_file_comment(opts, current_root)
end

function M.send_selection(opts)
  opts = opts or {}
  local bufnr = opts.bufnr or vim.api.nvim_get_current_buf()
  -- In the Changed Files sidebar, `<leader>ac` sends a clean file-level comment instead of leaking UI chrome
  if files_buf and bufnr == files_buf and not opts.lines then
    return M.send_file_comment(opts)
  end
  return comment.send_selection(opts, current_root)
end

local function refresh_if_open(root)
  if review_tab and vim.api.nvim_tabpage_is_valid(review_tab) then
    M.refresh_async(root)
  end
end

function M.stage_file(entry_or_path, root)
  local target_root = root or current_root or project.root()
  local cur = current_index and current_entries[current_index] or nil
  return git_ops.stage_file(entry_or_path, target_root, cur, refresh_if_open)
end

function M.revert_file(entry_or_path, root, opts)
  local target_root = root or current_root or project.root()
  local cur = current_index and current_entries[current_index] or nil
  return git_ops.revert_file(entry_or_path, target_root, cur, opts, refresh_if_open)
end

local function render_file_list()
  local saved_cursor = nil
  if files_win and vim.api.nvim_win_is_valid(files_win) then
    saved_cursor = vim.api.nvim_win_get_cursor(files_win)
  end
  rendered_count, sidebar_row_map = panes.render_file_list(files_buf, current_entries, show_all_entries, current_index)
  sidebar_row_map = sidebar_row_map or {}
  if saved_cursor and files_win and vim.api.nvim_win_is_valid(files_win) and files_buf and vim.api.nvim_buf_is_valid(files_buf) then
    local max_line = vim.api.nvim_buf_line_count(files_buf)
    pcall(vim.api.nvim_win_set_cursor, files_win, { math.min(saved_cursor[1], max_line), saved_cursor[2] })
  end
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
  render_file_list()
  open_seq = open_seq + 1
  local seq = open_seq
  panes.open_entry({
    root = current_root,
    entry = entry,
    left_win = left_win,
    right_win = right_win,
    review_tab = review_tab,
    async = opts.async == true,
    is_current = function()
      return seq == open_seq
    end,
  })
end

local function resolve_hunk_target(opts)
  opts = opts or {}
  local root = opts.root or current_root or project.root()
  if opts.path and opts.path ~= "" then
    return root, opts.path, opts.lnum or 1, opts.bufnr
  end

  local bufnr = opts.bufnr or vim.api.nvim_get_current_buf()
  local lnum = opts.lnum
  if not lnum then
    if bufnr == vim.api.nvim_get_current_buf() then
      lnum = vim.api.nvim_win_get_cursor(0)[1]
    else
      local wins = vim.fn.win_findbuf(bufnr)
      if type(wins) == "table" and wins[1] and vim.api.nvim_win_is_valid(wins[1]) then
        lnum = vim.api.nvim_win_get_cursor(wins[1])[1]
      else
        return nil, nil, nil, nil, "focus the target file buffer or pass an explicit line number for hunk actions"
      end
    end
  end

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

  local rel_path = comment.resolve_buffer_relpath(bufnr, root)
  if not rel_path or rel_path == "[No Name]" then
    return nil, nil, nil, nil, "current buffer has no file path"
  end
  return root, rel_path, lnum, bufnr, nil
end

local function refresh_after_hunk(root, bufnr, reload_buf)
  if reload_buf and bufnr and vim.api.nvim_buf_is_valid(bufnr) and not vim.bo[bufnr].modified then
    pcall(vim.api.nvim_buf_call, bufnr, function() pcall(vim.cmd, "edit!") end)
  end
  refresh_if_open(root)
end

local function run_hunk_action(action_label, done_verb, fn, opts)
  local root, rel_path, lnum, bufnr, err = resolve_hunk_target(opts)
  if not root then
    vim.notify("aVim review: " .. tostring(err), vim.log.levels.WARN)
    return false
  end
  local ok, herr = fn(root, rel_path, lnum)
  if not ok then
    vim.notify(("aVim review: %s hunk failed — %s"):format(action_label, tostring(herr)), vim.log.levels.WARN)
    return false
  end
  vim.notify(("aVim review: %s hunk at %s:L%d"):format(done_verb, rel_path, lnum), vim.log.levels.INFO)
  refresh_after_hunk(root, bufnr, false)
  return true
end

---Stage only the unstaged diff hunk at the cursor (or specified file/line).
---@param opts? { root?: string, path?: string, lnum?: integer, bufnr?: integer }
---@return boolean
function M.stage_hunk(opts)
  return run_hunk_action("stage", "staged", hunk.stage_hunk, opts)
end

---Unstage only the staged diff hunk at the cursor (or specified file/line).
---@param opts? { root?: string, path?: string, lnum?: integer, bufnr?: integer }
---@return boolean
function M.unstage_hunk(opts)
  return run_hunk_action("unstage", "unstaged", hunk.unstage_hunk, opts)
end

---Revert (reject) only the diff hunk at the cursor (or specified file/line).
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

local function apply_refresh(entries, git_err, opts, use_async)
  opts = opts or {}
  if git_err then
    vim.notify("aVim review: git status failed — " .. git_err, vim.log.levels.WARN)
    return
  end
  current_entries = entries
  render_file_list()
  if #current_entries == 0 then
    panes.clear_diff_panes(left_win, right_win)
    current_index = nil
    if not opts.silent then
      vim.notify("aVim review: working tree is clean", vim.log.levels.INFO)
    end
    return
  end
  local idx = (current_index and current_index <= #current_entries) and current_index or 1
  open_entry(idx, use_async and { async = true } or nil)
end

---Non-blocking refresh (primary API for interactive UI triggers: sidebar `R`, `:AVimReviewRefresh`, `DirChanged`).
---@param force_root? string
---@param on_done? fun(entries: table[])
---@param opts? { silent?: boolean }
function M.refresh_async(force_root, on_done, opts)
  local target_root = force_root or current_root or project.root()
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
    apply_refresh(entries, git_err, opts, true)
    if on_done then on_done(entries) end
  end)
end

---Thin synchronous wrapper over `apply_refresh` for callers/tests needing immediate completion.
---@param force_root? string
---@param opts? { silent?: boolean }
function M.refresh(force_root, opts)
  current_root = force_root or current_root or project.root()
  local entries, git_err = M.changed_files(current_root)
  apply_refresh(entries, git_err, opts, false)
end

local function reset_state()
  review_tab = nil
  files_buf = nil
  files_win = nil
  left_win = nil
  right_win = nil
  current_root = nil
  current_entries = {}
  rendered_count = 0
  sidebar_row_map = {}
  show_all_entries = false
  current_index = nil
end

function M.close()
  open_seq = open_seq + 1
  refresh_seq = refresh_seq + 1
  panes.unwire_all_diff_keymaps()
  panes.clear_autoread_augroups()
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
      if vim.bo[vim.api.nvim_get_current_buf()].buftype == "nofile" then
        vim.cmd("enew")
      end
    end
  end
  reset_state()
  open_seq = open_seq + 1
  refresh_seq = refresh_seq + 1
end

local function open_with_entries(target_root, entries, use_async)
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
    open_entry(idx, { async = use_async == true })
    return true
  end

  local function sidebar_entry_at_cursor()
    return sidebar_entry_at_win(0)
  end

  local layout = panes.create_workbench_layout({
    open_row = function(focus_right)
      local lnum = vim.api.nvim_win_get_cursor(0)[1]
      if sidebar_row_map[lnum] == "show_all" then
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
    end,
    comment = function()
      local _, entry = sidebar_entry_at_cursor()
      if entry then
        M.send_file_comment({
          path = entry.path,
          old_path = entry.old_path,
          status = entry.status,
          added = entry.added,
          deleted = entry.deleted,
          binary = entry.binary,
          ask_comment = true,
        })
      end
    end,
    stage = function()
      local _, entry = sidebar_entry_at_cursor()
      if entry then M.stage_file(entry, current_root) end
    end,
    revert = function()
      local _, entry = sidebar_entry_at_cursor()
      if entry then M.revert_file(entry, current_root) end
    end,
    refresh = function() M.refresh_async() end,
    close = M.close,
  })
  review_tab = layout.review_tab
  files_buf = layout.files_buf
  files_win = layout.files_win
  left_win = layout.left_win
  right_win = layout.right_win

  render_file_list()
  pcall(vim.api.nvim_win_set_cursor, files_win, { 3, 1 })
  open_entry(1, { async = use_async == true })
  vim.api.nvim_set_current_win(right_win)
  return true
end

---Open the native side-by-side Git Diff Review tab (thin synchronous wrapper for tests/callers).
---@param root? string
---@return boolean
function M.open(root)
  local target_root = root or project.root()
  local entries, git_err = M.changed_files(target_root)
  if git_err then
    vim.notify("aVim review: cannot open diff — " .. git_err, vim.log.levels.WARN)
    return false
  end
  return open_with_entries(target_root, entries, false)
end

---Non-blocking Review open (primary API for interactive UI triggers on large repositories).
---@param root? string
---@param on_done? fun(opened: boolean)
function M.open_async(root, on_done)
  local target_root = root or project.root()
  open_seq = open_seq + 1
  local seq = open_seq
  M.changed_files_async(target_root, function(entries, git_err)
    if seq ~= open_seq then
      if on_done then on_done(false) end
      return
    end
    if git_err then
      vim.notify("aVim review: cannot open diff — " .. git_err, vim.log.levels.WARN)
      if on_done then on_done(false) end
      return
    end
    local opened = open_with_entries(target_root, entries, true)
    if on_done then on_done(opened) end
  end)
end

local function register_commands()
  vim.api.nvim_create_user_command("AVimReview", function()
    M.open_async()
  end, { desc = "Open side-by-side Git Diff Review workbench" })

  vim.api.nvim_create_user_command("AVimReviewRefresh", function(cmd_opts)
    local target = cmd_opts.bang and project.root() or nil
    M.refresh_async(target)
  end, { bang = true, desc = "Refresh Git Diff Review workbench (! = re-anchor to current workspace root)" })

  vim.api.nvim_create_user_command("AVimReviewClose", function() M.close() end, { desc = "Close Git Diff Review workbench" })
  vim.api.nvim_create_user_command("AVimReviewStage", function() M.stage_file() end, { desc = "Stage current reviewed file in git" })
  vim.api.nvim_create_user_command("AVimReviewRevert", function(cmd_opts)
    M.revert_file(nil, nil, { force = cmd_opts.bang })
  end, { bang = true, desc = "Revert changes in current reviewed file (! = skip confirmation)" })
  vim.api.nvim_create_user_command("AVimReviewStageHunk", function() M.stage_hunk() end, { desc = "Stage the diff hunk under the cursor" })
  vim.api.nvim_create_user_command("AVimReviewUnstageHunk", function() M.unstage_hunk() end, { desc = "Unstage the diff hunk under the cursor" })
  vim.api.nvim_create_user_command("AVimReviewRevertHunk", function(cmd_opts)
    M.revert_hunk({ force = cmd_opts.bang })
  end, { bang = true, desc = "Revert the diff hunk under the cursor (! = skip confirmation)" })

  vim.api.nvim_create_user_command("AVimReviewComment", function(cmd_opts)
    local has_range = cmd_opts.range > 0
    M.send_selection({
      line1 = has_range and cmd_opts.line1 or nil,
      line2 = has_range and cmd_opts.line2 or nil,
      comment = cmd_opts.args ~= "" and cmd_opts.args or nil,
      ask_comment = cmd_opts.args == "",
      submit = cmd_opts.bang and true or nil,
    })
  end, { range = true, bang = true, nargs = "?", desc = "Send selection with file/line and review comment to Agent" })

  vim.api.nvim_create_user_command("AVimReviewFileComment", function(cmd_opts)
    M.send_file_comment({
      comment = cmd_opts.args ~= "" and cmd_opts.args or nil,
      ask_comment = cmd_opts.args == "",
      submit = cmd_opts.bang and true or nil,
    })
  end, { bang = true, nargs = "?", desc = "Send file-level architecture or style review comment to Agent" })
end

local function refresh_git_surfaces()
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_valid(b) and vim.api.nvim_buf_is_loaded(b) and vim.bo[b].buftype == "" and not vim.bo[b].modified then
      pcall(vim.api.nvim_buf_call, b, function()
        vim.cmd("silent! checktime")
      end)
    end
  end
  local ok_gs, gs = pcall(require, "gitsigns")
  if ok_gs and type(gs.refresh) == "function" then
    pcall(gs.refresh)
  end
  refresh_if_open(nil)
  pcall(vim.cmd.redrawstatus)
end

---Open floating LazyGit via `snacks.lazygit` in project root (or current file dir when `use_file_dir == true`).
---@param use_file_dir? boolean
function M.lazygit(use_file_dir)
  if not platform.resolve_executable("lazygit") then
    vim.notify(
      "aVim: 'lazygit' not found on PATH. Install with:\n"
        .. "  Windows: winget install JesseDuffield.lazygit  (or: scoop install lazygit)\n"
        .. "  macOS:   brew install lazygit\n"
        .. "  Linux:   https://github.com/jesseduffield/lazygit#installation",
      vim.log.levels.WARN
    )
    return
  end
  local cwd = nil
  if use_file_dir then
    local buf_name = vim.api.nvim_buf_get_name(0)
    cwd = (buf_name ~= "" and vim.bo.buftype == "") and vim.fs.dirname(buf_name) or vim.fn.getcwd()
  else
    cwd = project.root()
  end
  local ok_s, snacks = pcall(require, "snacks")
  if ok_s and type(snacks) == "table" and type(snacks.lazygit) == "table" and type(snacks.lazygit.open) == "function" then
    snacks.lazygit.open({
      cwd = cwd,
      win = {
        position = "float",
        border = require("avim.ui.board").float_border(),
        on_close = function()
          vim.schedule(refresh_git_surfaces)
        end,
      },
    })
    return
  end
  vim.notify("aVim: snacks.nvim is not installed yet (run :Lazy sync)", vim.log.levels.WARN)
end

local function register_actions()
  vim.api.nvim_create_user_command("AVimLazyGit", function(cmd_opts)
    M.lazygit(cmd_opts.bang)
  end, { bang = true, desc = "Open floating LazyGit via snacks.lazygit (! = current file dir)" })

  local actions = require("avim.core.actions")
  actions.map("n", "<leader>gg", function() M.lazygit(false) end, { group = "Review", module = "review", desc = "LazyGit (Root)", label = "Open LazyGit in project root (:AVimLazyGit)", cmd = "AVimLazyGit" })
  actions.map("n", "<leader>gG", function() M.lazygit(true) end, { group = "Review", module = "review", desc = "LazyGit (cwd)", label = "Open LazyGit in current file dir (:AVimLazyGit!)", cmd = "AVimLazyGit!" })
  actions.map("n", "<leader>gr", "<cmd>AVimReview<cr>", { group = "Review", module = "review", desc = "Diff review", label = "Open Git Diff Review workbench (sidebar: c/s/X/R/q)", cmd = "AVimReview" })
  actions.register_many({
    { group = "Review", module = "review", key = ":AVimReviewFileComment", label = "Send file-level review comment to Agent (sidebar: c)", cmd = "AVimReviewFileComment" },
    { group = "Review", module = "review", key = ":AVimReviewStage", label = "Stage current reviewed file (sidebar: s)", cmd = "AVimReviewStage" },
    { group = "Review", module = "review", key = ":AVimReviewRevert", label = "Revert current reviewed file (sidebar: X)", cmd = "AVimReviewRevert" },
  })
  actions.map("n", "<leader>gs", "<cmd>AVimReviewStageHunk<cr>", { group = "Review", module = "review", desc = "Stage hunk", label = "Stage diff hunk under cursor (:AVimReviewStageHunk)", cmd = "AVimReviewStageHunk" })
  actions.map("n", "<leader>gu", "<cmd>AVimReviewUnstageHunk<cr>", { group = "Review", module = "review", desc = "Unstage hunk", label = "Unstage diff hunk under cursor (:AVimReviewUnstageHunk)", cmd = "AVimReviewUnstageHunk" })
  actions.map("n", "<leader>gx", "<cmd>AVimReviewRevertHunk<cr>", { group = "Review", module = "review", desc = "Revert hunk", label = "Revert diff hunk under cursor (:AVimReviewRevertHunk)", cmd = "AVimReviewRevertHunk" })
  actions.register_many({
    {
      group = "Review",
      module = "gitsigns",
      key = "<leader>gb",
      label = "Toggle inline Git blame (gitsigns.nvim)",
      cmd = function()
        local ok_gs, gs = pcall(require, "gitsigns")
        if ok_gs and type(gs.toggle_current_line_blame) == "function" then
          gs.toggle_current_line_blame()
        else
          vim.notify("aVim: gitsigns.nvim is not loaded", vim.log.levels.INFO)
        end
      end,
    },
    {
      group = "Review",
      module = "gitsigns",
      key = "]h",
      label = "Jump to next Git hunk (gitsigns.nvim)",
      cmd = function()
        local ok_gs, gs = pcall(require, "gitsigns")
        if ok_gs and type(gs.nav_hunk) == "function" then
          gs.nav_hunk("next")
        end
      end,
    },
    {
      group = "Review",
      module = "gitsigns",
      key = "[h",
      label = "Jump to previous Git hunk (gitsigns.nvim)",
      cmd = function()
        local ok_gs, gs = pcall(require, "gitsigns")
        if ok_gs and type(gs.nav_hunk) == "function" then
          gs.nav_hunk("prev")
        end
      end,
    },
    { group = "Review", module = "review", key = ":AVimReviewRefresh", label = "Refresh Git Diff Review (sidebar: R)", cmd = "AVimReviewRefresh" },
    { group = "Review", module = "review", key = ":AVimReviewClose", label = "Close Git Diff Review tab (sidebar: q)", cmd = "AVimReviewClose" },
    { group = "Review", module = "review", key = ":AVimReviewComment", label = "Send line/selection + comment to Agent (:AVimReviewComment)", cmd = "AVimReviewComment" },
  })
end

local function wire_autocmds()
  local group = vim.api.nvim_create_augroup("avim_review_dir", { clear = true })
  vim.api.nvim_create_autocmd("TabClosed", {
    group = group,
    callback = function()
      if review_tab and not vim.api.nvim_tabpage_is_valid(review_tab) then
        panes.unwire_all_diff_keymaps()
        panes.clear_autoread_augroups()
        reset_state()
      end
    end,
    desc = "Clean up Review keymaps and autoread augroups when Review tab is closed via :tabclose",
  })

  vim.api.nvim_create_autocmd("DirChanged", {
    group = group,
    callback = function()
      if review_tab and vim.api.nvim_tabpage_is_valid(review_tab) then
        M.refresh_async(project.root(), nil, { silent = true })
      else
        current_root = nil
        current_entries = {}
        current_index = nil
      end
    end,
  })
end

function M.setup()
  register_commands()
  register_actions()
  wire_autocmds()
end

return M

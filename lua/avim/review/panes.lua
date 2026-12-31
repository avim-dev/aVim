-- Diff pane lifecycle, sidebar rendering, diff keymaps, and autoread sync for aVim Review.
-- Keeps `avim.review` focused on workbench orchestration, file/hunk actions, and command registration.

local board = require("avim.ui.board")
local fs = require("avim.core.fs")
local git_ops = require("avim.review.git_ops")
local keymaps = require("avim.core.keymaps")

local M = {}

local diff_mapped_bufs = {} -- bufnr -> { next_hunk = bool, prev_hunk = bool }
local autoread_augroup_bufs = {} -- bufnr -> true

local function wire_diff_keymaps(buf)
  local added = {}
  if not keymaps.has_keymap("n", "]h", buf) then
    vim.keymap.set("n", "]h", "]c", { buffer = buf, remap = false, silent = true, desc = "Next diff hunk" })
    added.next_hunk = true
  end
  if not keymaps.has_keymap("n", "[h", buf) then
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

function M.unwire_all_diff_keymaps()
  for _, buf in ipairs(vim.tbl_keys(diff_mapped_bufs)) do
    unwire_diff_keymaps(buf)
  end
end

function M.clear_autoread_augroups()
  for buf in pairs(autoread_augroup_bufs) do
    pcall(vim.api.nvim_del_augroup_by_name, "avim_review_autoread_" .. buf)
  end
  autoread_augroup_bufs = {}
end

---Reset both diff panes to blank scratch buffers and tear down diff keymaps/augroups.
---@param left_win integer|nil
---@param right_win integer|nil
function M.clear_diff_panes(left_win, right_win)
  M.unwire_all_diff_keymaps()
  M.clear_autoread_augroups()
  for _, win in ipairs({ left_win, right_win }) do
    if win and vim.api.nvim_win_is_valid(win) then
      vim.api.nvim_win_call(win, function()
        pcall(vim.cmd, "diffoff")
        local blank = board.create_scratch()
        vim.bo[blank].modifiable = false
        vim.api.nvim_win_set_buf(win, blank)
      end)
    end
  end
end

---Open a changed-file entry into the left (HEAD) and right (working tree) diff panes.
---@param opts { root: string, entry: table, left_win: integer, right_win: integer, review_tab: integer, async?: boolean, is_current: fun(): boolean }
---@return boolean
function M.open_entry(opts)
  local left_win = opts.left_win
  local right_win = opts.right_win
  if not (left_win and vim.api.nvim_win_is_valid(left_win) and right_win and vim.api.nvim_win_is_valid(right_win)) then
    return false
  end

  local entry = opts.entry
  local review_tab = opts.review_tab
  M.unwire_all_diff_keymaps()
  M.clear_autoread_augroups()

  vim.api.nvim_win_call(left_win, function() pcall(vim.cmd, "diffoff") end)
  vim.api.nvim_win_call(right_win, function() pcall(vim.cmd, "diffoff") end)

  local head_buf = git_ops.create_head_scratch(
    opts.root,
    entry,
    opts.async == true,
    opts.is_current,
    function()
      if review_tab and vim.api.nvim_tabpage_is_valid(review_tab) then
        pcall(vim.cmd, "diffupdate")
      end
    end
  )
  vim.api.nvim_win_set_buf(left_win, head_buf)
  wire_diff_keymaps(head_buf)

  local abs_path = opts.root .. "/" .. entry.path
  if vim.fn.filereadable(abs_path) == 1 then
    fs.open_file(abs_path, right_win)
  end
  vim.api.nvim_win_call(right_win, function()
    if vim.fn.filereadable(abs_path) ~= 1 then
      local deleted_buf = board.create_scratch()
      vim.api.nvim_win_set_buf(right_win, deleted_buf)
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
  return true
end

---Render the Changed Files sidebar buffer using the shared `avim.ui.board` primitive.
---@param files_buf integer|nil
---@param entries table[]
---@param show_all boolean
---@param current_idx? integer
---@return integer rendered_count, table<integer, integer> row_map
function M.render_file_list(files_buf, entries, show_all, current_idx)
  if not (files_buf and vim.api.nvim_buf_is_valid(files_buf)) then
    return 0, {}
  end
  local total_added = 0
  local total_deleted = 0
  for _, e in ipairs(entries) do
    if not e.binary then
      total_added = total_added + (e.added or 0)
      total_deleted = total_deleted + (e.deleted or 0)
    end
  end

  local title_segs = {
    { " Changed Files (" .. tostring(#entries) .. ")", "AVimTitle" },
  }
  if total_added > 0 or total_deleted > 0 then
    title_segs[#title_segs + 1] = { "  " }
    if total_added > 0 then
      title_segs[#title_segs + 1] = { "+" .. tostring(total_added), "AVimBadgeActive" }
    end
    if total_deleted > 0 then
      if total_added > 0 then
        title_segs[#title_segs + 1] = { " " }
      end
      title_segs[#title_segs + 1] = { "-" .. tostring(total_deleted), "AVimBadgeError" }
    end
  end
  local title_line, title_spans = board.build_row(title_segs)

  local lines = {
    title_line,
    " ───────────────────────────",
  }
  local spans_by_row = {
    [1] = title_spans,
    [2] = { { hl = "AVimBorder", start_col = 0, end_col = -1 } },
  }
  local shown = show_all and #entries or math.min(#entries, 200)
  local row_map = {}
  for i = 1, shown do
    local e = entries[i]
    local display = e.old_path and (e.old_path .. " -> " .. e.path) or e.path
    local tag = ("[%2s]"):format(e.status)
    local active = current_idx == i
    local segs = {
      { active and "▸" or " ", active and "AVimSection" or nil },
      { tag, "AVimKey" },
      { " " },
      { display, active and "AVimTitle" or "AVimLabel" },
    }
    if e.binary then
      segs[#segs + 1] = { "  bin", "AVimMuted" }
    elseif (e.added or 0) > 0 or (e.deleted or 0) > 0 then
      segs[#segs + 1] = { "  " }
      if (e.added or 0) > 0 then
        segs[#segs + 1] = { "+" .. tostring(e.added), "AVimBadgeActive" }
      end
      if (e.deleted or 0) > 0 then
        if (e.added or 0) > 0 then
          segs[#segs + 1] = { " " }
        end
        segs[#segs + 1] = { "-" .. tostring(e.deleted), "AVimBadgeError" }
      end
    end
    local row_line, row_spans = board.build_row(segs)
    lines[#lines + 1] = row_line
    spans_by_row[#lines] = row_spans
    row_map[#lines] = i
  end
  if #entries > shown then
    lines[#lines + 1] = (" ... and %d more (<CR> to show all)"):format(#entries - shown)
    spans_by_row[#lines] = { { hl = "AVimMuted", start_col = 0, end_col = -1 } }
    row_map[#lines] = "show_all"
  end
  lines[#lines + 1] = ""
  local f1_line, f1_spans = board.build_row({
    { " " },
    { "[<CR>]", "AVimKey" },
    { " open  ", "AVimMuted" },
    { "[c]", "AVimKey" },
    { " comment  ", "AVimMuted" },
    { "[R]", "AVimKey" },
    { " refresh", "AVimMuted" },
  })
  lines[#lines + 1] = f1_line
  spans_by_row[#lines] = f1_spans
  local f2_line, f2_spans = board.build_row({
    { " " },
    { "[s]", "AVimKey" },
    { " stage  ", "AVimMuted" },
    { "[X]", "AVimKey" },
    { " revert  ", "AVimMuted" },
    { "[q]", "AVimKey" },
    { " close", "AVimMuted" },
  })
  lines[#lines + 1] = f2_line
  spans_by_row[#lines] = f2_spans

  local ns = vim.api.nvim_create_namespace("avim_review_files_hl")
  board.render(files_buf, ns, lines, spans_by_row)
  return shown, row_map
end

---Create the three-pane Diff Review tab (sidebar + HEAD left + working-tree right) and bind sidebar keys.
---@param cb { open_row: fun(focus_right: boolean), comment: fun(), stage: fun(), revert: fun(), refresh: fun(), close: fun() }
---@return { review_tab: integer, files_buf: integer, files_win: integer, left_win: integer, right_win: integer }
function M.create_workbench_layout(cb)
  local prev_lr = vim.o.lazyredraw
  vim.o.lazyredraw = true
  local review_tab, left_win, right_win, files_win, files_buf
  local ok, err = pcall(function()
    vim.cmd("tabnew")
    review_tab = vim.api.nvim_get_current_tabpage()
    left_win = vim.api.nvim_get_current_win()

    vim.cmd("rightbelow vsplit")
    right_win = vim.api.nvim_get_current_win()

    vim.api.nvim_set_current_win(left_win)
    local sidebar_w = math.max(28, math.min(42, math.floor(vim.o.columns * 0.24)))
    vim.cmd("topleft " .. tostring(sidebar_w) .. "vsplit")
    files_win = vim.api.nvim_get_current_win()

    files_buf = board.create_scratch("avim-review-files")
    vim.api.nvim_win_set_buf(files_win, files_buf)
    pcall(vim.api.nvim_set_option_value, "number", false, { scope = "local", win = files_win })
    pcall(vim.api.nvim_set_option_value, "relativenumber", false, { scope = "local", win = files_win })
    pcall(vim.api.nvim_set_option_value, "signcolumn", "no", { scope = "local", win = files_win })
    pcall(vim.api.nvim_set_option_value, "winfixwidth", true, { scope = "local", win = files_win })
    pcall(vim.api.nvim_set_option_value, "cursorline", true, { scope = "local", win = files_win })
    pcall(vim.api.nvim_set_option_value, "winhighlight", "Normal:AVimDockNormal,NormalNC:AVimDockNormalNC,EndOfBuffer:AVimDockEndOfBuffer,CursorLine:AVimSelectBg", { scope = "local", win = files_win })

    local bopts = { buffer = files_buf, silent = true, nowait = true }
    vim.keymap.set("n", "<CR>", function() cb.open_row(true) end, bopts)
    vim.keymap.set("n", "<2-LeftMouse>", function() cb.open_row(true) end, bopts)
    vim.keymap.set("n", "o", function() cb.open_row(false) end, bopts)
    vim.keymap.set("n", "c", cb.comment, bopts)
    vim.keymap.set("n", "s", cb.stage, bopts)
    vim.keymap.set("n", "X", cb.revert, bopts)
    vim.keymap.set("n", "R", cb.refresh, bopts)
    vim.keymap.set("n", "q", cb.close, bopts)
  end)
  vim.o.lazyredraw = prev_lr
  if #vim.api.nvim_list_uis() > 0 then
    pcall(vim.cmd, "redraw")
  end
  if not ok then
    error(err)
  end

  return {
    review_tab = review_tab,
    files_buf = files_buf,
    files_win = files_win,
    left_win = left_win,
    right_win = right_win,
  }
end

return M

-- Sidebar project file tree for aVim (:AVimExplorer / <leader>fe).
-- Backed by `folke/snacks.nvim` (`snacks.explorer`) for LazyVim-grade top search input,
-- `│ ├ └ ─` tree guides, async Git/file scanning, and native mouse-draggable width resize,
-- falling back cleanly to `nvim-tree.lua` or a left-docked native split when offline.

local board = require("avim.ui.board")
local project = require("avim.core.project")

local M = {}

local EXPLORER_FTS = {
  snacks_picker_list = true,
  snacks_picker_input = true,
  snacks_layout_box = true,
  NvimTree = true,
}

M.HELP_SECTIONS = {
  {
    title = "Navigation",
    items = {
      { key = "l / <CR>", desc = "Open file or expand directory" },
      { key = "h / <BS>", desc = "Collapse directory or jump to parent" },
      { key = "j / k", desc = "Move cursor down / up" },
      { key = "Mouse Wheel", desc = "Move selected item up / down" },
      { key = "<C-h/j/k/l>", desc = "Move focus to adjacent window" },
    },
  },
  {
    title = "Search & Filter",
    items = {
      { key = "/", desc = "Focus top search box to filter files live" },
      { key = "<Esc>", desc = "Return focus to tree list" },
      { key = "H / I", desc = "Toggle hidden dotfiles / gitignored files" },
    },
  },
  {
    title = "Files & Folders",
    items = {
      { key = "a", desc = "Create file or directory (trailing /)" },
      { key = "r / m", desc = "Rename / move file or folder" },
      { key = "d / c / p", desc = "Delete / copy / paste" },
      { key = "y", desc = "Copy path to clipboard" },
    },
  },
  {
    title = "Resize & Layout",
    items = {
      { key = "Mouse Drag", desc = "Drag vertical separator to resize width" },
      { key = "< / > / =", desc = "Narrow / widen / reset Explorer width" },
      { key = "v / s", desc = "Open in vertical / horizontal split" },
      { key = "q / ?", desc = "Close Explorer / toggle this help" },
    },
  },
}

---Return whether `ft` belongs to the file explorer sidebar.
---@param ft string
---@return boolean
function M.is_explorer_ft(ft)
  return EXPLORER_FTS[ft] == true
end

---Open a centered elevated Keymap Help popup for the File Explorer (`?`).
---@return integer win, integer buf
function M.show_help()
  local buf = board.create_scratch("avim-help")
  local ns = vim.api.nvim_create_namespace("avim_explorer_help")
  local lines = { "" }
  local spans_by_row = {}

  local function push(segs)
    local l, sp = board.build_row(segs)
    lines[#lines + 1] = l
    if sp and #sp > 0 then
      spans_by_row[#lines] = sp
    end
  end

  for idx, sec in ipairs(M.HELP_SECTIONS) do
    if idx > 1 then
      lines[#lines + 1] = ""
    end
    push({ { "  " }, { sec.title, "AVimSection" } })
    for _, item in ipairs(sec.items) do
      push({
        { "    " },
        { item.key, "AVimKey", 18 },
        { "  " },
        { item.desc, "AVimLabel" },
      })
    end
  end
  lines[#lines + 1] = ""
  push({ { "  " }, { "Press ?, q, or <Esc> to close", "AVimMuted" } })

  board.render(buf, ns, lines, spans_by_row)
  local win = board.open_centered_float(buf, {
    title = " File Explorer · Keymaps ",
    max_width = 74,
    min_width = 56,
    target_height = math.min(#lines + 1, 32),
    min_height = 14,
  })
  local function close()
    if vim.api.nvim_win_is_valid(win) then
      pcall(vim.api.nvim_win_close, win, true)
    end
  end
  local bopts = { buffer = buf, silent = true, nowait = true }
  for _, k in ipairs({ "q", "<Esc>", "<CR>", "?" }) do
    vim.keymap.set("n", k, close, bopts)
  end
  return win, buf
end

local function get_snacks()
  local ok, snacks = pcall(require, "snacks")
  if ok and type(snacks) == "table" and type(snacks.explorer) == "table" then
    return snacks
  end
  return nil
end

local function active_snacks_explorers(tab)
  local snacks = package.loaded["snacks"]
  if type(snacks) ~= "table" or type(snacks.picker) ~= "table" or type(snacks.picker.get) ~= "function" then
    return {}
  end
  local ok, list = pcall(snacks.picker.get, { source = "explorer", tab = tab })
  if ok and type(list) == "table" then
    return list
  end
  return {}
end

local function get_nvim_tree_api()
  local ok, api = pcall(require, "nvim-tree.api")
  if ok and type(api) == "table" and type(api.tree) == "table" then
    return api
  end
  return nil
end

---Return whether the sidebar file tree is currently open in this tabpage.
---@return boolean
function M.is_open()
  if #active_snacks_explorers(true) > 0 then
    return true
  end
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    if vim.api.nvim_win_is_valid(win) and vim.api.nvim_win_get_config(win).relative == "" then
      local b = vim.api.nvim_win_get_buf(win)
      if vim.api.nvim_buf_is_valid(b) and EXPLORER_FTS[vim.bo[b].filetype] then
        return true
      end
    end
  end
  return false
end

---Close any open file explorer windows in `tab` (defaults to current tabpage).
---@param tab? integer
function M.close_in_tab(tab)
  tab = tab or vim.api.nvim_get_current_tabpage()
  local cur_tab = vim.api.nvim_get_current_tabpage()
  if tab == cur_tab then
    for _, picker in ipairs(active_snacks_explorers(true)) do
      pcall(function() picker:close() end)
    end
    local nt = package.loaded["nvim-tree.api"]
    if type(nt) == "table" and type(nt.tree) == "table" and type(nt.tree.close) == "function" then
      pcall(nt.tree.close)
    end
  end
  if not vim.api.nvim_tabpage_is_valid(tab) then
    return
  end
  for _, w in ipairs(vim.api.nvim_tabpage_list_wins(tab)) do
    if vim.api.nvim_win_is_valid(w) and vim.api.nvim_win_get_config(w).relative == "" then
      local b = vim.api.nvim_win_get_buf(w)
      if vim.api.nvim_buf_is_valid(b) and EXPLORER_FTS[vim.bo[b].filetype] and #vim.api.nvim_tabpage_list_wins(tab) > 1 then
        pcall(vim.api.nvim_win_close, w, true)
      end
    end
  end
end

---Open the left sidebar file tree without stealing focus when `opts.focus == false`.
---@param opts? { focus?: boolean, root?: string, defer_git?: boolean }
---@return boolean opened
function M.open_sidebar(opts)
  opts = opts or {}
  local prev_win = vim.api.nvim_get_current_win()
  local root = opts.root or project.root()

  local snacks = get_snacks()
  if snacks and type(snacks.explorer.open) == "function" then
    local existing = active_snacks_explorers(true)
    if #existing == 0 then
      local ok = pcall(snacks.explorer.open, {
        cwd = root,
        focus = opts.focus == true and "list" or false,
      })
      if not ok then
        return false
      end
    end
    if opts.focus == false and prev_win and vim.api.nvim_win_is_valid(prev_win) then
      pcall(vim.cmd, "stopinsert")
      pcall(vim.api.nvim_set_current_win, prev_win)
    end
    return true
  end

  local api = get_nvim_tree_api()
  if api then
    local ok = pcall(api.tree.open, { path = root, find_file = false })
    if not ok then
      return false
    end
    if opts.focus == false and prev_win and vim.api.nvim_win_is_valid(prev_win) then
      pcall(vim.api.nvim_set_current_win, prev_win)
    end
    return true
  end

  return false
end

---Toggle the sidebar file explorer (or reveal the current file when `opts.find_file` is true).
---@param opts? { find_file?: boolean, root?: string }
---@return boolean
function M.toggle(opts)
  opts = opts or {}
  local dash = package.loaded["avim.ui.dashboard"]
  if type(dash) == "table" and type(dash.mark_sidebar_manual) == "function" then
    dash.mark_sidebar_manual("tree")
  end
  local root = opts.root or project.root()

  local snacks = get_snacks()
  if snacks then
    if opts.find_file and type(snacks.explorer.reveal) == "function" then
      pcall(snacks.explorer.reveal, { cwd = root })
      return true
    end
    local existing = active_snacks_explorers(true)
    if #existing > 0 then
      for _, picker in ipairs(existing) do
        pcall(function() picker:close() end)
      end
      return true
    end
    if type(snacks.explorer.open) == "function" then
      pcall(snacks.explorer.open, { cwd = root, focus = "list" })
      return true
    end
  end

  local api = get_nvim_tree_api()
  if api then
    if opts.find_file then
      api.tree.open({ path = root, find_file = true })
    else
      api.tree.toggle({ path = root, focus = true })
    end
    return true
  end

  -- Offline / zero-plugin fallback: toggle a clean left-docked Netrw sidebar
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    local b = vim.api.nvim_win_get_buf(win)
    if vim.bo[b].filetype == "netrw" then
      if #vim.api.nvim_tabpage_list_wins(0) > 1 then
        pcall(vim.api.nvim_win_close, win, true)
      else
        vim.cmd("enew")
      end
      return true
    end
  end
  vim.cmd("topleft 32vsplit")
  pcall(vim.cmd.edit, vim.fn.fnameescape(root))
  return true
end

function M.setup()
  vim.api.nvim_create_user_command("AVimExplorer", function(cmd_opts)
    M.toggle({ find_file = cmd_opts.bang })
  end, { bang = true, desc = "Toggle sidebar file explorer (! = reveal current file)" })

  local actions = require("avim.core.actions")
  actions.map("n", "<leader>fe", "<cmd>AVimExplorer<cr>", {
    group = "Project",
    module = "explorer",
    desc = "File tree",
    label = "Toggle file tree (:AVimExplorer)",
    cmd = "AVimExplorer",
  })

  -- When mouse-scrolling over sidebar lists (Explorer / Agent Dock / Workflow Dock),
  -- move the selected item cursor rather than scrolling the viewport away from selection.
  local SIDEBAR_SCROLL_FTS = {
    snacks_picker_list = true,
    NvimTree = true,
    ["avim-agent-dock"] = true,
    ["avim-workflow-dock"] = true,
  }
  local function wheel_sidebar(delta, fallback)
    local mp = vim.fn.getmousepos()
    local w = type(mp) == "table" and mp.winid or nil
    if type(w) == "number" and w > 0 and vim.api.nvim_win_is_valid(w) then
      local b = vim.api.nvim_win_get_buf(w)
      local ft = vim.api.nvim_buf_is_valid(b) and vim.bo[b].filetype or ""
      if SIDEBAR_SCROLL_FTS[ft] then
        vim.schedule(function()
          if not (vim.api.nvim_win_is_valid(w) and vim.api.nvim_buf_is_valid(b)) then
            return
          end
          local line_cnt = vim.api.nvim_buf_line_count(b)
          local cur = vim.api.nvim_win_get_cursor(w)
          local next_row = math.max(1, math.min(line_cnt, cur[1] + delta))
          pcall(vim.api.nvim_win_set_cursor, w, { next_row, cur[2] })
        end)
        return ""
      end
    end
    return fallback
  end

  local keymaps = require("avim.core.keymaps")
  keymaps.map_default("n", "<ScrollWheelDown>", function()
    return wheel_sidebar(1, "<ScrollWheelDown>")
  end, { expr = true, silent = true, desc = "Scroll (select next item in sidebars)" })
  keymaps.map_default("n", "<ScrollWheelUp>", function()
    return wheel_sidebar(-1, "<ScrollWheelUp>")
  end, { expr = true, silent = true, desc = "Scroll (select prev item in sidebars)" })
end

return M

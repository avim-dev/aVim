-- Sidebar project file tree for aVim (:AVimExplorer / <leader>fe).
-- Backed by `folke/snacks.nvim` (`snacks.explorer`) for LazyVim-grade top search input,
-- `│ ├ └ ─` tree guides, async Git/file scanning, and native mouse-draggable width resize,
-- falling back cleanly to a left-docked native Netrw split when offline.

local board = require("avim.ui.board")
local project = require("avim.core.project")

local M = {}

local EXPLORER_FTS = {
  snacks_picker_list = true,
  snacks_picker_input = true,
  snacks_layout_box = true,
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

---Open buffer-local keymap help for the File Explorer (`?`).
---@return integer|nil win, integer|nil buf
function M.show_help()
  return board.show_keymap_help({
    title = " File Explorer · Keymaps ",
    ns = "avim_explorer_help",
    sections = M.HELP_SECTIONS,
    key_width = 18,
  })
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
      -- Keep `focus = "list"` and use `enter = false` so snacks.picker remembers `"list"`
      -- as the default focus target instead of falling back to `"input"` on later `<C-h>` jumps.
      local ok = pcall(snacks.explorer.open, {
        cwd = root,
        focus = "list",
        enter = opts.focus == true,
      })
      if not ok then
        return false
      end
    elseif opts.focus == true then
      pcall(function() existing[1]:focus("list") end)
    end
    if opts.focus == false and prev_win and vim.api.nvim_win_is_valid(prev_win) then
      pcall(vim.cmd, "stopinsert")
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
end

return M

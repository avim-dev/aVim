-- Sidebar project file tree for aVim (:AVimExplorer / <leader>e).
-- Uses nvim-tree.lua when installed, falling back cleanly to a minimal left-docked native split offline.

local board = require("avim.ui.board")
local project = require("avim.core.project")

local M = {}

M.HELP_SECTIONS = {
  {
    title = "Navigation",
    items = {
      { key = "l / <Right> / <CR>", desc = "Open file or expand directory" },
      { key = "h / <Left>", desc = "Collapse directory or jump to parent" },
      { key = "j / k", desc = "Move cursor down / up" },
      { key = "P", desc = "Jump to parent directory" },
      { key = "<C-h/j/k/l>", desc = "Move focus to adjacent window" },
    },
  },
  {
    title = "Open & Split",
    items = {
      { key = "o / <CR>", desc = "Open file in main window" },
      { key = "v / s / t", desc = "Open in vertical split / horizontal split / new tab" },
      { key = "<Tab>", desc = "Preview file without leaving Explorer" },
    },
  },
  {
    title = "Files & Folders",
    items = {
      { key = "a", desc = "Create new file (trailing / creates directory)" },
      { key = "r / d", desc = "Rename / delete file or folder" },
      { key = "x / c / p", desc = "Cut / copy / paste" },
      { key = "y / Y / gy", desc = "Copy name / relative path / absolute path" },
    },
  },
  {
    title = "View & Help",
    items = {
      { key = "H / I", desc = "Toggle dotfiles / gitignored files" },
      { key = "E / W", desc = "Expand all / collapse all directories" },
      { key = "R / K", desc = "Refresh tree / inspect file details" },
      { key = "? / g?", desc = "Toggle this help popup / full nvim-tree help" },
      { key = "q", desc = "Close Explorer" },
    },
  },
}

---Open a centered rounded Keymap Help popup for the File Explorer (`?`).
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
        { item.key, "AVimKey", 20 },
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
    max_width = 76,
    min_width = 58,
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
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    if vim.api.nvim_win_is_valid(win) and vim.api.nvim_win_get_config(win).relative == "" then
      local b = vim.api.nvim_win_get_buf(win)
      if vim.api.nvim_buf_is_valid(b) and vim.bo[b].filetype == "NvimTree" then
        return true
      end
    end
  end
  return false
end

---Open the left sidebar file tree without stealing focus when `opts.focus == false`.
---Only auto-opens when `nvim-tree.lua` is installed (never pops up stock Netrw automatically).
---When `opts.defer_git == true`, opens the tree immediately without blocking on synchronous
---`git.exe` discovery, then refreshes git decorations on a deferred tick after first paint.
---@param opts? { focus?: boolean, root?: string, defer_git?: boolean }
---@return boolean opened
function M.open_sidebar(opts)
  opts = opts or {}
  local api = get_nvim_tree_api()
  if not api then
    return false
  end
  local prev_win = vim.api.nvim_get_current_win()
  local root = opts.root or project.root()

  local deferred_git = false
  local nt_cfg = nil
  if opts.defer_git then
    local ok_cfg, cfg = pcall(require, "nvim-tree.config")
    if ok_cfg and type(cfg) == "table" and type(cfg.g) == "table" and type(cfg.g.git) == "table" and cfg.g.git.enable == true then
      nt_cfg = cfg
      nt_cfg.g.git.enable = false
      deferred_git = true
    end
  end

  local ok = pcall(api.tree.open, { path = root, find_file = false })
  if deferred_git and nt_cfg then
    nt_cfg.g.git.enable = true
  end
  if not ok then
    return false
  end
  if opts.focus == false and prev_win and vim.api.nvim_win_is_valid(prev_win) then
    pcall(vim.api.nvim_set_current_win, prev_win)
  end
  if deferred_git then
    vim.defer_fn(function()
      if not M.is_open() then
        return
      end
      local ok_git, nt_git = pcall(require, "nvim-tree.git")
      if ok_git and type(nt_git) == "table" and type(nt_git.load_project) == "function" then
        pcall(nt_git.load_project, root)
      end
      if type(api.tree.reload) == "function" then
        pcall(api.tree.reload)
      end
    end, 30)
  end
  return true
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
  actions.map("n", "<leader>ue", "<cmd>AVimExplorer<cr>", {
    group = "Project",
    module = "explorer",
    desc = "File tree",
    label = "Toggle file tree (:AVimExplorer)",
    cmd = "AVimExplorer",
  })
end

return M

-- Sidebar project file tree for aVim (:AVimExplorer / <leader>e).
-- Uses nvim-tree.lua when installed, falling back cleanly to a minimal left-docked native split offline.

local project = require("avim.core.project")

local M = {}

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
---@param opts? { focus?: boolean, root?: string }
---@return boolean opened
function M.open_sidebar(opts)
  opts = opts or {}
  local api = get_nvim_tree_api()
  if not api then
    return false
  end
  local prev_win = vim.api.nvim_get_current_win()
  local root = opts.root or project.root()
  local ok = pcall(api.tree.open, { path = root, find_file = false })
  if not ok then
    return false
  end
  if opts.focus == false and prev_win and vim.api.nvim_win_is_valid(prev_win) then
    pcall(vim.api.nvim_set_current_win, prev_win)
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
  actions.map("n", "<leader>e", "<cmd>AVimExplorer<cr>", {
    group = "Project",
    module = "explorer",
    desc = "File tree",
    label = "Toggle file tree (:AVimExplorer)",
    cmd = "AVimExplorer",
  })
end

return M

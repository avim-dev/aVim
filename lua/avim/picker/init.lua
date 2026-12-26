-- Unified thin picker adapter: delegates to mini.pick when installed,
-- and falls back cleanly to native Neovim pickers when offline or without external plugins.

local keymaps = require("avim.core.keymaps")
local platform = require("avim.core.platform")
local workspace = require("avim.workspace")

local M = {}

local function get_mini_pick()
  local ok, pick = pcall(require, "mini.pick")
  if ok and type(pick.builtin) == "table" then
    return pick
  end
  return nil
end

---Find and open a file in the project (mini.pick files, or native completion input fallback).
---@param root? string
function M.files(root)
  root = root or workspace.root()
  local pick = get_mini_pick()
  if pick and type(pick.builtin.files) == "function" then
    pick.builtin.files(nil, { source = { cwd = root } })
    return
  end
  vim.ui.input({ prompt = "Open file: ", completion = "file" }, function(input)
    if input and vim.trim(input) ~= "" then
      local target = vim.trim(input)
      if not target:match("^/") and not target:match("^%a:[/\\]") then
        target = root .. "/" .. target
      end
      platform.open_file(target)
    end
  end)
end

---Search text across the project (mini.pick grep_live, or native :vimgrep Quickfix fallback).
---@param root? string
function M.grep(root)
  root = root or workspace.root()
  local pick = get_mini_pick()
  if pick and type(pick.builtin.grep_live) == "function" then
    pick.builtin.grep_live(nil, { source = { cwd = root } })
    return
  end
  vim.ui.input({ prompt = "Grep pattern: " }, function(pattern)
    if not pattern or vim.trim(pattern) == "" then
      return
    end
    local escaped_pat = vim.fn.escape(pattern, "/\\")
    local escaped_root = vim.fn.escape(platform.normalize(root), " \t\n*?[{`$\\%#'\"|!<")
    local ok = pcall(vim.cmd, ("silent! vimgrep /\\V%s/j %s/**"):format(escaped_pat, escaped_root))
    if ok then
      vim.cmd("copen")
    end
  end)
end

---Switch between open listed buffers (mini.pick buffers, or native vim.ui.select fallback).
function M.buffers()
  local pick = get_mini_pick()
  if pick and type(pick.builtin.buffers) == "function" then
    pick.builtin.buffers()
    return
  end
  local items = {}
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_valid(b) and vim.bo[b].buflisted then
      local name = vim.api.nvim_buf_get_name(b)
      items[#items + 1] = {
        bufnr = b,
        label = (name ~= "" and vim.fn.fnamemodify(name, ":~:.") or "[No Name]") .. (vim.bo[b].modified and " [+]" or ""),
      }
    end
  end
  if #items == 0 then
    vim.notify("aVim: no listed buffers open", vim.log.levels.INFO)
    return
  end
  vim.ui.select(items, {
    prompt = "Switch buffer:",
    format_item = function(item)
      return item.label
    end,
  }, function(choice)
    if choice and vim.api.nvim_buf_is_valid(choice.bufnr) then
      vim.api.nvim_set_current_buf(choice.bufnr)
    end
  end)
end

function M.setup()
  vim.api.nvim_create_user_command("AVimFiles", function()
    M.files()
  end, { desc = "Find and open file in project" })

  vim.api.nvim_create_user_command("AVimGrep", function()
    M.grep()
  end, { desc = "Search text across project" })

  vim.api.nvim_create_user_command("AVimBuffers", function()
    M.buffers()
  end, { desc = "Switch open buffer" })

  keymaps.map_default("n", "<leader>ff", "<cmd>AVimFiles<cr>", { desc = "Find files" })
  keymaps.map_default("n", "<leader>fg", "<cmd>AVimGrep<cr>", { desc = "Live grep in project" })
  keymaps.map_default("n", "<leader>fb", "<cmd>AVimBuffers<cr>", { desc = "Switch buffer" })
end

return M

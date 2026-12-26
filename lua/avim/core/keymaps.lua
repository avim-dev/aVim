local M = {}

local function has_buf_keymap(bufnr, mode, lhs)
  local target = vim.api.nvim_replace_termcodes(lhs, true, true, true)
  local ok, maps = pcall(vim.api.nvim_buf_get_keymap, bufnr, mode)
  if not ok or type(maps) ~= "table" then
    return false
  end
  for _, km in ipairs(maps) do
    local k_lhs = vim.api.nvim_replace_termcodes(km.lhs or "", true, true, true)
    if k_lhs == target then
      return true
    end
  end
  return false
end

---Set a default global or buffer-local keymap only when the user has not already bound `lhs` in `mode`.
---Supports single mode string or list of modes, and `opts.buffer` for buffer-local mappings.
---@param mode string|string[]
---@param lhs string
---@param rhs string|function
---@param opts? table
function M.map_default(mode, lhs, rhs, opts)
  local modes = type(mode) == "table" and mode or { mode }
  local buf = opts and opts.buffer
  if buf == true or buf == 0 then
    buf = vim.api.nvim_get_current_buf()
  end
  for _, m in ipairs(modes) do
    local exists = type(buf) == "number" and has_buf_keymap(buf, m, lhs) or (vim.fn.maparg(lhs, m) ~= "")
    if not exists then
      vim.keymap.set(m, lhs, rhs, opts)
    end
  end
end

---@param user_opts? { clear_search_on_esc?: boolean }
function M.setup(user_opts)
  user_opts = type(user_opts) == "table" and user_opts or {}
  local map_default = M.map_default

  -- Clear search highlight (opt-out via options.clear_search_on_esc = false; never clobbers existing <Esc> map)
  if user_opts.clear_search_on_esc ~= false then
    map_default("n", "<Esc>", "<cmd>nohlsearch<cr>", { desc = "Clear search highlight" })
  end

  -- Window navigation (native Vim muscle memory)
  map_default("n", "<C-h>", "<C-w>h", { desc = "Focus left window" })
  map_default("n", "<C-j>", "<C-w>j", { desc = "Focus lower window" })
  map_default("n", "<C-k>", "<C-w>k", { desc = "Focus upper window" })
  map_default("n", "<C-l>", "<C-w>l", { desc = "Focus right window" })

  -- Better visual indenting
  map_default("v", "<", "<gv", { desc = "Indent left" })
  map_default("v", ">", ">gv", { desc = "Indent right" })

  -- Quick save / quit
  map_default("n", "<leader>w", "<cmd>write<cr>", { desc = "Save buffer" })
  map_default("n", "<leader>q", "<cmd>quit<cr>", { desc = "Quit window" })

  -- Health check (<leader>h is registered by avim.ui.dashboard only when enabled)
  map_default("n", "<leader>H", "<cmd>checkhealth avim<cr>", { desc = "Check aVim health" })
end

return M

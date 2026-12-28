local M = {}

local function has_keymap_in(maps, lhs, allow_builtin_desc)
  local target = vim.api.nvim_replace_termcodes(lhs, true, true, true)
  for _, km in ipairs(maps) do
    local k_lhs = vim.api.nvim_replace_termcodes(km.lhs or "", true, true, true)
    if k_lhs == target then
      if allow_builtin_desc and km.sid == -8 and (km.lnum or 0) == 0 and km.desc == allow_builtin_desc then
        return false
      end
      return true
    end
  end
  return false
end

---Check whether `lhs` is already bound in `mode` (checks both buffer-local when `bufnr` is given AND global mappings).
---@param mode string
---@param lhs string
---@param bufnr? integer
---@param allow_builtin_desc? string
---@return boolean
function M.has_keymap(mode, lhs, bufnr, allow_builtin_desc)
  if type(bufnr) == "number" then
    local ok_b, bmaps = pcall(vim.api.nvim_buf_get_keymap, bufnr, mode)
    if ok_b and type(bmaps) == "table" and has_keymap_in(bmaps, lhs, allow_builtin_desc) then
      return true
    end
  end
  local ok_g, gmaps = pcall(vim.api.nvim_get_keymap, mode)
  if ok_g and type(gmaps) == "table" and has_keymap_in(gmaps, lhs, allow_builtin_desc) then
    return true
  end
  return false
end

---Set a default global or buffer-local keymap only when the user has not already bound `lhs` in `mode`.
---Buffer-local mappings also respect existing global user mappings so aVim never shadows global bindings.
---Supports single mode string or list of modes, `opts.buffer` for buffer-local mappings, and
---`opts.replace_builtin_desc` to opt into replacing a specific stock Neovim default while still preserving user maps.
---@param mode string|string[]
---@param lhs string
---@param rhs string|function
---@param opts? table
function M.map_default(mode, lhs, rhs, opts)
  local modes = type(mode) == "table" and mode or { mode }
  local allow_builtin = opts and opts.replace_builtin_desc or nil
  local map_opts = opts
  if allow_builtin then
    map_opts = vim.tbl_extend("force", {}, opts)
    map_opts.replace_builtin_desc = nil
  end
  local buf = map_opts and map_opts.buffer
  if buf == true or buf == 0 then
    buf = vim.api.nvim_get_current_buf()
  end
  local bufnr = type(buf) == "number" and buf or nil
  for _, m in ipairs(modes) do
    if not M.has_keymap(m, lhs, bufnr, allow_builtin) then
      vim.keymap.set(m, lhs, rhs, map_opts)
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

  -- Quick save / quit & health check (lazy-require actions to avoid circular load)
  local actions = require("avim.core.actions")
  actions.map("n", "<leader>w", "<cmd>write<cr>", { group = "Editor & System", desc = "Save buffer", label = "Save current buffer", cmd = "write" })
  actions.map("n", "<leader>q", "<cmd>quit<cr>", { group = "Editor & System", desc = "Quit window", label = "Quit current window", cmd = "quit" })
  actions.map("n", "<leader>H", "<cmd>checkhealth avim<cr>", { group = "Editor & System", desc = "Check aVim health", label = "Run :checkhealth avim", cmd = "checkhealth avim" })
end

return M

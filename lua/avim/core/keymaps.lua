local M = {}

---@param user_opts? { clear_search_on_esc?: boolean }
function M.setup(user_opts)
  user_opts = user_opts or {}
  local map = vim.keymap.set

  -- Clear search highlight (opt-out via options.clear_search_on_esc = false; never clobbers existing <Esc> map)
  if user_opts.clear_search_on_esc ~= false and vim.fn.maparg("<Esc>", "n") == "" then
    map("n", "<Esc>", "<cmd>nohlsearch<cr>", { desc = "Clear search highlight" })
  end

  -- Window navigation (native Vim muscle memory)
  map("n", "<C-h>", "<C-w>h", { desc = "Focus left window" })
  map("n", "<C-j>", "<C-w>j", { desc = "Focus lower window" })
  map("n", "<C-k>", "<C-w>k", { desc = "Focus upper window" })
  map("n", "<C-l>", "<C-w>l", { desc = "Focus right window" })

  -- Better visual indenting
  map("v", "<", "<gv", { desc = "Indent left" })
  map("v", ">", ">gv", { desc = "Indent right" })

  -- Quick save / quit
  map("n", "<leader>w", "<cmd>write<cr>", { desc = "Save buffer" })
  map("n", "<leader>q", "<cmd>quit<cr>", { desc = "Quit window" })

  -- Health check (<leader>h is registered by avim.ui.dashboard only when enabled)
  map("n", "<leader>H", "<cmd>checkhealth avim<cr>", { desc = "Check aVim health" })

  -- Native file open fallback
  map("n", "<leader>f", function()
    vim.ui.input({ prompt = "Open file: ", completion = "file" }, function(input)
      if input and input ~= "" then
        vim.cmd.edit(vim.fn.fnameescape(input))
      end
    end)
  end, { desc = "Open file" })
end

return M

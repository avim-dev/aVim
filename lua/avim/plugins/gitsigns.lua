-- Restrained inline Git gutter signs & optional line blame toggle (lewis6991/gitsigns.nvim).
-- Complements aVim's side-by-side Diff Review without taking over <leader>h* or diff mappings.
-- Disable via lua/user/config.lua: `return { modules = { gitsigns = false } }`.

local function is_disabled()
  local d = vim.g.avim_disabled_plugins
  return type(d) == "table" and d.gitsigns == true
end

return {
  {
    "lewis6991/gitsigns.nvim",
    lazy = true,
    event = { "BufReadPre", "BufNewFile" },
    enabled = function()
      return not is_disabled() and not vim.g.avim_no_bootstrap
    end,
    opts = function(_, base)
      local all = vim.g.avim_plugin_opts
      local base_tbl = type(base) == "table" and vim.deepcopy(base) or {}
      local user_tbl = (type(all) == "table" and type(all["gitsigns"]) == "table") and vim.deepcopy(all["gitsigns"]) or {}
      local base_attach = type(base_tbl.on_attach) == "function" and base_tbl.on_attach or nil
      local user_attach = type(user_tbl.on_attach) == "function" and user_tbl.on_attach or nil
      base_tbl.on_attach = nil
      user_tbl.on_attach = nil

      return vim.tbl_deep_extend("force", {
        signs = {
          add = { text = "│" },
          change = { text = "│" },
          delete = { text = "_" },
          topdelete = { text = "‾" },
          changedelete = { text = "~" },
        },
        current_line_blame = false,
        on_attach = function(bufnr)
          local ok_gs, gs = pcall(require, "gitsigns")
          if ok_gs then
            require("avim.core.keymaps").map_default("n", "<leader>gb", function()
              gs.toggle_current_line_blame()
            end, { buffer = bufnr, desc = "Git: toggle inline line blame" })
          end
          if base_attach then
            base_attach(bufnr)
          end
          if user_attach then
            user_attach(bufnr)
          end
        end,
      }, base_tbl, user_tbl)
    end,
  },
}

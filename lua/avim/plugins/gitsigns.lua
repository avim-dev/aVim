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
      local user_raw = (type(all) == "table" and type(all["gitsigns"]) == "table") and all["gitsigns"] or {}
      local base_attach = type(base) == "table" and type(base.on_attach) == "function" and base.on_attach or nil
      local user_attach = type(user_raw.on_attach) == "function" and user_raw.on_attach or nil

      local merged = require("avim.core.lazy").merge_plugin_opts("gitsigns", {
        signs = {
          add = { text = "│" },
          change = { text = "│" },
          delete = { text = "_" },
          topdelete = { text = "‾" },
          changedelete = { text = "~" },
        },
        current_line_blame = false,
      }, base)

      merged.on_attach = function(bufnr)
        local ok_gs, gs = pcall(require, "gitsigns")
        if ok_gs then
          local map_default = require("avim.core.keymaps").map_default
          map_default("n", "<leader>gb", function()
            gs.toggle_current_line_blame()
          end, { buffer = bufnr, desc = "Blame" })
          map_default("n", "]h", function()
            if vim.wo.diff then
              vim.cmd.normal({ "]c", bang = true })
            elseif type(gs.nav_hunk) == "function" then
              gs.nav_hunk("next")
            elseif type(gs.next_hunk) == "function" then
              gs.next_hunk()
            end
          end, { buffer = bufnr, desc = "Next Git hunk" })
          map_default("n", "[h", function()
            if vim.wo.diff then
              vim.cmd.normal({ "[c", bang = true })
            elseif type(gs.nav_hunk) == "function" then
              gs.nav_hunk("prev")
            elseif type(gs.prev_hunk) == "function" then
              gs.prev_hunk()
            end
          end, { buffer = bufnr, desc = "Prev Git hunk" })
        end
        if base_attach then
          base_attach(bufnr)
        end
        if user_attach then
          user_attach(bufnr)
        end
      end

      return merged
    end,
  },
}

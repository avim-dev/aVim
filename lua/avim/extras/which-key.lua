-- Built-in Discoverability layer (which-key.nvim), enabled by default.
-- Disable via lua/user/config.lua: `return { extras = { ["which-key"] = false } }`.

return {
  {
    "folke/which-key.nvim",
    event = "VeryLazy",
    lazy = true,
    opts = function(_, opts)
      local icons = require("avim.ui.icons")
      opts = vim.tbl_deep_extend("force", {
        preset = "helix",
        delay = 200,
        win = {
          border = "rounded",
        },
        icons = {
          mappings = icons.use_nerd(),
        },
        replace = {
          key = {
            { "<Bar>", "|" },
          },
        },
      }, type(opts) == "table" and opts or {})
      if not opts.spec then
        opts.spec = require("avim.core.actions").which_key_spec()
      end
      return opts
    end,
    config = function(_, opts)
      require("which-key").setup(opts)
      -- Pressing <BS> at the top-level <leader> menu should cancel cleanly instead of
      -- climbing into level-0 root Normal-mode keys.
      local ok_st, wk_state = pcall(require, "which-key.state")
      if ok_st and type(wk_state) == "table" and type(wk_state.check) == "function" and not wk_state._avim_bs_wrapped then
        wk_state._avim_bs_wrapped = true
        local orig_check = wk_state.check
        wk_state.check = function(state, key)
          if key == "<BS>" and type(state) == "table" and state.node and state.mode and state.mode.tree then
            local parent = state.node.parent
            if not parent or parent == state.mode.tree.root then
              return orig_check(state, "<Esc>")
            end
          end
          return orig_check(state, key)
        end
      end
    end,
  },
}

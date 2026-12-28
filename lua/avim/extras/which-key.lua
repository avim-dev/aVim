-- Optional lazy-loaded Discoverability Extra (which-key.nvim).
-- Enable via lua/user/config.lua: `return { extras = { ["which-key"] = true } }`.

return {
  {
    "folke/which-key.nvim",
    event = "VeryLazy",
    lazy = true,
    opts = function(_, opts)
      opts = type(opts) == "table" and opts or {}
      if not opts.spec then
        opts.spec = require("avim.core.actions").which_key_spec()
      end
      return opts
    end,
  },
}

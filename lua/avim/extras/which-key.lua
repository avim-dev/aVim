-- Optional lazy-loaded Discoverability Extra (which-key.nvim).
-- Enable via lua/user/config.lua: `return { extras = { ["which-key"] = true } }`.

return {
  {
    "folke/which-key.nvim",
    event = "VeryLazy",
    lazy = true,
    opts = {
      spec = {
        { "<leader>a", group = "agent" },
        { "<leader>aw", group = "workflow (agent-powers)" },
        { "<leader>f", group = "find & files" },
        { "<leader>g", group = "git & review" },
        { "<leader>t", group = "test & UAT" },
        { "<leader>d", group = "diagnostics & debug" },
      },
    },
  },
}

-- Optional lazy-loaded Test Extra (neotest).
-- Auto-registers any installed neotest adapters while respecting user opts.adapters.
-- Enable via lua/user/config.lua: `return { extras = { test = true } }`.

local KNOWN_ADAPTERS = {
  "neotest-python",
  "neotest-jest",
  "neotest-vitest",
  "neotest-go",
  "neotest-golang",
  "neotest-rust",
  "neotest-plenary",
}

return {
  {
    "nvim-neotest/neotest",
    lazy = true,
    dependencies = {
      "nvim-neotest/nvim-nio",
      "nvim-lua/plenary.nvim",
      "nvim-treesitter/nvim-treesitter",
    },
    keys = {
      {
        "<leader>tn",
        function()
          require("neotest").run.run()
        end,
        desc = "Neotest: run nearest test",
      },
      {
        "<leader>tf",
        function()
          require("neotest").run.run(vim.fn.expand("%"))
        end,
        desc = "Neotest: run current file",
      },
      {
        "<leader>tS",
        function()
          require("neotest").summary.toggle()
        end,
        desc = "Neotest: toggle test tree summary",
      },
      {
        "<leader>to",
        function()
          require("neotest").output.open({ enter = true, auto_close = true })
        end,
        desc = "Neotest: show test output",
      },
    },
    opts = function(_, opts)
      opts = opts or {}
      opts.adapters = opts.adapters or {}
      if #opts.adapters == 0 then
        for _, mod in ipairs(KNOWN_ADAPTERS) do
          local ok, adapter = pcall(require, mod)
          if ok and adapter then
            table.insert(opts.adapters, type(adapter) == "function" and adapter({}) or adapter)
          end
        end
      end
      opts.status = opts.status or { virtual_text = true }
      opts.output = opts.output or { open_on_run = true }
      return opts
    end,
  },
}

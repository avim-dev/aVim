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
      if opts.adapters == nil then
        opts.adapters = {}
        for _, mod in ipairs(KNOWN_ADAPTERS) do
          local ok, adapter = pcall(require, mod)
          if ok and adapter then
            table.insert(opts.adapters, type(adapter) == "function" and adapter({}) or adapter)
          end
        end
      end
      if opts.status == nil then
        opts.status = { virtual_text = true }
      end
      if opts.output == nil then
        opts.output = { open_on_run = true }
      end
      return opts
    end,
  },
}

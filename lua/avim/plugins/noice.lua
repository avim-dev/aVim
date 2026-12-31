-- LazyVim-style floating Cmdline & completion popupmenu (folke/noice.nvim).
-- Styled natively by `loong.nvim` (`Noice*` highlights); scoped strictly to floating
-- cmdline + popupmenu so `avim.ui.dialogs`, `vim.notify`, and read-only LSP stay lightweight.
-- Disable via lua/user/config.lua: `return { modules = { cmdline = false } }`.

local function is_disabled()
  local d = vim.g.avim_disabled_plugins
  return type(d) == "table" and d.cmdline == true
end

local function build_default_opts()
  local icons = require("avim.ui.icons")
  local nerd = icons.use_nerd()
  return {
    cmdline = {
      enabled = true,
      view = "cmdline_popup",
      format = {
        cmdline = { pattern = "^:", icon = nerd and "" or ":", lang = "vim", title = " Cmdline " },
        search_down = { kind = "search", pattern = "^/", icon = icons.get("files") .. " ↓", lang = "regex", title = " Search " },
        search_up = { kind = "search", pattern = "^%?", icon = icons.get("files") .. " ↑", lang = "regex", title = " Search " },
        filter = { pattern = "^:%s*!", icon = nerd and "" or "$", lang = "bash", title = " Shell " },
        lua = { pattern = { "^:%s*lua%s+", "^:%s*lua%s*=%s*", "^:%s*=%s*" }, icon = nerd and "󰢱" or "λ", lang = "lua", title = " Lua " },
        help = { pattern = "^:%s*he?l?p?%s+", icon = icons.get("menu"), title = " Help " },
      },
    },
    messages = {
      enabled = false,
    },
    popupmenu = {
      enabled = true,
      backend = "nui",
    },
    notify = {
      enabled = false,
    },
    lsp = {
      progress = { enabled = false },
      hover = { enabled = false },
      signature = { enabled = false },
      message = { enabled = false },
      override = {
        ["vim.lsp.util.convert_input_to_markdown_lines"] = false,
        ["vim.lsp.util.stylize_markdown"] = false,
        ["cmp.entry.get_documentation"] = false,
      },
    },
    views = {
      cmdline_popup = {
        position = {
          row = "24%",
          col = "50%",
        },
        size = {
          width = 60,
          height = "auto",
        },
        border = {
          style = { " ", " ", " ", " ", " ", " ", " ", " " },
          padding = { 0, 1 },
        },
        win_options = {
          winhighlight = {
            Normal = "NoiceCmdlinePopup",
            FloatBorder = "NoiceCmdlinePopupBorder",
            FloatTitle = "NoiceCmdlinePopupTitle",
          },
        },
      },
      popupmenu = {
        relative = "editor",
        position = {
          row = "31%",
          col = "50%",
        },
        size = {
          width = 60,
          height = 10,
        },
        border = {
          style = { " ", " ", " ", " ", " ", " ", " ", " " },
          padding = { 0, 1 },
        },
        win_options = {
          winhighlight = {
            Normal = "NoicePopupmenu",
            FloatBorder = "NoicePopupmenuBorder",
            CursorLine = "NoicePopupmenuSelected",
          },
        },
      },
    },
  }
end

return {
  {
    "folke/noice.nvim",
    lazy = true,
    event = "VeryLazy",
    dependencies = {
      "MunifTanjim/nui.nvim",
    },
    enabled = function()
      return not is_disabled() and not vim.g.avim_no_bootstrap and #vim.api.nvim_list_uis() > 0
    end,
    opts = function(_, base)
      return require("avim.core.lazy").merge_plugin_opts("noice", build_default_opts(), base)
    end,
    config = function(_, opts)
      local merged = require("avim.core.lazy").merge_plugin_opts("noice", build_default_opts(), opts)
      local ok, noice = pcall(require, "noice")
      if ok and type(noice) == "table" and type(noice.setup) == "function" then
        noice.setup(merged)
      end
    end,
  },
}

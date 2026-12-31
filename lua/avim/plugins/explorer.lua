-- LazyVim-grade sidebar project file tree (folke/snacks.nvim — explorer + picker explorer source only).
-- Gives aVim a persistent top search box, crisp `│ ├ └ ─` tree guides at every depth,
-- async file & Git scanning (zero Windows git.exe freezes), native mouse-drag width resize,
-- and mouse-wheel cursor selection — styled natively by `loong.nvim`.
-- Disable via lua/user/config.lua: `return { modules = { explorer = false } }`.

local function is_disabled()
  local d = vim.g.avim_disabled_plugins
  return type(d) == "table" and d.explorer == true
end

local function resize_explorer(delta)
  if delta == 0 then
    pcall(vim.cmd, "vertical resize 32")
  else
    pcall(vim.cmd, ("vertical resize %+d"):format(delta))
  end
end

local function format_explorer_item(item, picker)
  -- Snacks prepends a 1-cell selection prefix, so 1 leading space yields a clean 2-cell left margin.
  local ret = { { " " } }
  if item.dir then
    ret[#ret + 1] = {
      col = 0,
      line_hl_group = "SnacksExplorerDirLine",
      priority = 50,
    }
  end
  local base = require("snacks.picker.format").file(item, picker)
  for _, seg in ipairs(base) do
    ret[#ret + 1] = seg
    if seg[2] == "SnacksPickerTree" then
      ret[#ret + 1] = { " " }
    end
  end
  return ret
end

local function build_default_opts()
  local icons = require("avim.ui.icons")
  return {
    -- Keep every unrelated snacks module disabled so aVim's Dashboard, Picker, and Dialogs stay sovereign.
    bigfile = { enabled = false },
    dashboard = { enabled = false },
    indent = { enabled = false },
    input = { enabled = false },
    lazygit = { enabled = false },
    notifier = { enabled = false },
    quickfile = { enabled = false },
    scope = { enabled = false },
    scroll = { enabled = false },
    statuscolumn = { enabled = false },
    terminal = { enabled = false },
    words = { enabled = false },

    -- Inherit global fillchars (loong.nvim double-line meander split separators) instead of snacks's minimal style reset.
    styles = {
      minimal = {
        wo = {
          fillchars = "",
        },
      },
    },

    explorer = {
      enabled = true,
      replace_netrw = false,
    },
    picker = {
      enabled = true,
      sources = {
        explorer = {
          tree = true,
          follow_file = true,
          auto_close = false,
          hidden = true,
          ignored = false,
          git_status = true,
          diagnostics = true,
          jump = { close = false },
          prompt = " " .. icons.get("files") .. " ",
          format = format_explorer_item,
          formatters = {
            file = {
              filename_only = true,
              icon_width = 3,
            },
            severity = { pos = "right" },
          },
          layout = {
            preview = false,
            layout = {
              backdrop = false,
              position = "left",
              width = 32,
              min_width = 24,
              height = 0,
              border = "none",
              box = "vertical",
              {
                win = "input",
                height = 1,
                border = "bottom",
              },
              {
                win = "list",
                border = "none",
              },
            },
          },
          icons = {
            tree = {
              vertical = "│ ",
              middle = "├╴",
              last = "└╴",
            },
          },
          win = {
            input = {
              keys = {
                ["<Esc>"] = { "focus_list", mode = { "i", "n" } },
                ["q"] = { "close", mode = { "n" } },
              },
              wo = {
                number = false,
                relativenumber = false,
                signcolumn = "no",
                foldcolumn = "0",
                winfixwidth = true,
                winhighlight = "Normal:SnacksPickerInput,NormalNC:SnacksPickerInput,FloatBorder:SnacksPickerInputBorder,WinSeparator:WinSeparator",
              },
            },
            list = {
              keys = {
                ["?"] = function()
                  require("avim.explorer").show_help()
                end,
                [">"] = function()
                  resize_explorer(4)
                end,
                ["<"] = function()
                  resize_explorer(-4)
                end,
                ["<C-Right>"] = function()
                  resize_explorer(4)
                end,
                ["<C-Left>"] = function()
                  resize_explorer(-4)
                end,
                ["="] = function()
                  resize_explorer(0)
                end,
                ["<ScrollWheelDown>"] = { "list_down", mode = { "n", "i" } },
                ["<ScrollWheelUp>"] = { "list_up", mode = { "n", "i" } },
              },
              wo = {
                number = false,
                relativenumber = false,
                signcolumn = "no",
                foldcolumn = "0",
                cursorline = true,
                winfixwidth = true,
                winhighlight = "Normal:SnacksExplorerNormal,NormalNC:SnacksExplorerNormal,EndOfBuffer:SnacksExplorerNormal,CursorLine:SnacksPickerListCursorLine,WinSeparator:WinSeparator",
              },
            },
          },
        },
      },
    },
  }
end

return {
  {
    "folke/snacks.nvim",
    lazy = true,
    cmd = { "Snacks" },
    enabled = function()
      return not is_disabled() and not vim.g.avim_no_bootstrap
    end,
    opts = function(_, base)
      return require("avim.core.lazy").merge_plugin_opts("snacks", build_default_opts(), base)
    end,
    config = function(_, opts)
      local merged = require("avim.core.lazy").merge_plugin_opts("snacks", build_default_opts(), opts)
      local ok, snacks = pcall(require, "snacks")
      if ok and type(snacks) == "table" and type(snacks.setup) == "function" then
        snacks.setup(merged)
      end
    end,
  },
}

-- Unified LazyVim-aligned core UI utilities (folke/snacks.nvim):
--   - explorer : sidebar project file tree (`<leader>fe`, top search box, `│ ├ └ ─` guides, async Git/file scan)
--   - picker   : centered 3-pane fuzzy finder (`<leader><space>` Quick Open, `<leader>f*`, `<leader>s*`, `<leader>?`, `vim.ui.select`)
--   - input    : centered floating `vim.ui.input` with native completion support
--   - terminal : persistent bottom shell terminal (`<C-/>` / `<leader>ft`)
--   - lazygit  : floating LazyGit (`<leader>gg` root / `<leader>gG` cwd) with buffer & Diff Review auto-refresh
--   - scratch  : persistent Scratchpad (`<leader>.` / `<M-n>` / `:AVimScratch`)
-- Styled natively by `loong.nvim`. Toggle sub-features via `lua/user/config.lua`:
-- `modules = { explorer = false, picker = false, review = false, scratch = false, dialogs = false }`.

local function disabled_map()
  local d = vim.g.avim_disabled_plugins
  return type(d) == "table" and d or {}
end

local function is_all_disabled()
  local d = disabled_map()
  return d.explorer == true and d.picker == true and d.review == true and d.scratch == true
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
  local d = disabled_map()
  local board = require("avim.ui.board")
  local icons = require("avim.ui.icons")
  return {
    -- Keep unrelated snacks modules disabled so aVim's Dashboard, Dialogs, and Noice stay sovereign.
    -- `avim.ui.dialogs` delegates general `vim.ui.input` / `vim.ui.select` to `snacks.input.input`
    -- and `snacks.picker.select` directly while preserving centered y/N confirmations and headless guards.
    bigfile = { enabled = false },
    dashboard = { enabled = false },
    indent = { enabled = false },
    input = {
      enabled = false,
    },
    notifier = { enabled = false },
    quickfile = { enabled = false },
    scope = { enabled = false },
    scroll = { enabled = false },
    statuscolumn = { enabled = false },
    -- Keep terminal.win position unset so snacks.terminal preserves its default (`cmd and "float" or "bottom"`),
    -- allowing floating CLI tools like snacks.lazygit to open as centered floats while `<C-/>` splits at bottom.
    terminal = {
      enabled = true,
    },
    words = { enabled = false },

    -- Inherit global fillchars (loong.nvim double-line meander split separators) instead of snacks's minimal style reset.
    styles = {
      minimal = {
        wo = {
          fillchars = "",
        },
      },
    },

    lazygit = {
      enabled = d.review ~= true,
      configure = true,
      win = {
        style = "lazygit",
        position = "float",
        width = 0.9,
        height = 0.9,
        border = board.float_border(),
        backdrop = 60,
        wo = {
          winbar = "",
        },
      },
    },

    scratch = {
      enabled = d.scratch ~= true,
      ft = "markdown",
      win = {
        width = 88,
        height = 28,
      },
    },

    explorer = {
      enabled = d.explorer ~= true,
      replace_netrw = false,
    },

    picker = {
      enabled = (d.explorer ~= true) or (d.picker ~= true),
      ui_select = false,
      sources = {
        explorer = {
          tree = true,
          focus = "list",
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
                border = { "", { " ", "SnacksExplorerNormal" }, "", "", "", { "─", "SnacksPickerInputBorder" }, "", "" },
              },
              {
                win = "list",
                border = "none",
              },
            },
          },
          on_show = function(picker)
            local wb = package.loaded["avim.ui.winbar"]
            local root = picker and picker.layout and picker.layout.root
            local root_win = root and root.win
            if root_win and vim.api.nvim_win_is_valid(root_win) and type(wb) == "table" and type(wb.sync_win) == "function" then
              wb.sync_win(root_win)
              if type(root.opts) == "table" then
                root.opts.wo = type(root.opts.wo) == "table" and root.opts.wo or {}
                root.opts.wo.winbar = vim.wo[root_win].winbar
              end
              pcall(vim.cmd, "redrawstatus")
            end
            -- Window-navigation jumps (`<C-h>` / `<C-w>h`) enter `layout.root` first; always land on
            -- the tree list in Normal mode even if the previous explorer focus was the search input.
            -- Direct `/` search or clicking the input box bypasses `layout.root` and still focuses input.
            if root and type(root.on) == "function" then
              root:on("WinEnter", function()
                local input_win = picker.input and picker.input.win and picker.input.win.win
                local list_win = picker.list and picker.list.win and picker.list.win.win
                if input_win and list_win
                  and vim.api.nvim_get_current_win() == input_win
                  and vim.api.nvim_win_is_valid(list_win)
                then
                  pcall(vim.cmd, "stopinsert")
                  picker:focus("list")
                  vim.schedule(function()
                    if not picker.closed
                      and vim.api.nvim_win_is_valid(list_win)
                      and vim.api.nvim_get_current_win() == list_win
                    then
                      pcall(vim.cmd, "stopinsert")
                    end
                  end)
                end
              end, { buf = true, nested = true })
            end
          end,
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
                ["?"] = {
                  function()
                    require("avim.explorer").show_help()
                  end,
                  desc = "Show Explorer keymaps",
                },
                [">"] = {
                  function()
                    resize_explorer(4)
                  end,
                  desc = "Widen Explorer",
                },
                ["<"] = {
                  function()
                    resize_explorer(-4)
                  end,
                  desc = "Narrow Explorer",
                },
                ["<C-Right>"] = {
                  function()
                    resize_explorer(4)
                  end,
                  desc = "Widen Explorer",
                },
                ["<C-Left>"] = {
                  function()
                    resize_explorer(-4)
                  end,
                  desc = "Narrow Explorer",
                },
                ["="] = {
                  function()
                    resize_explorer(0)
                  end,
                  desc = "Reset Explorer width",
                },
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
                winbar = "",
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
    event = "VeryLazy",
    cmd = { "Snacks" },
    enabled = function()
      return not is_all_disabled() and not vim.g.avim_no_bootstrap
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

-- Lightweight sidebar project file tree (nvim-tree/nvim-tree.lua).
-- Uses `avim.ui.icons` + `mini.icons` for crisp filetype/folder icons (with automatic Unicode fallback).
-- Disable via lua/user/config.lua: `return { modules = { explorer = false } }`.

local function is_disabled()
  local d = vim.g.avim_disabled_plugins
  return type(d) == "table" and d.explorer == true
end

local function build_default_opts()
  local icons = require("avim.ui.icons")
  local nerd = icons.use_nerd()
  return {
    hijack_netrw = false,
    sync_root_with_cwd = true,
    respect_buf_cwd = false,
    update_focused_file = {
      enable = true,
      update_root = false,
    },
    view = {
      width = 30,
      side = "left",
      signcolumn = "yes",
      cursorline = true,
      preserve_window_proportions = true,
    },
    renderer = {
      group_empty = true,
      highlight_git = "name",
      highlight_opened_files = "name",
      root_folder_label = ":t",
      special_files = { "README.md", "spec.md", "AGENTS.md", "Makefile", "package.json" },
      indent_markers = {
        enable = true,
        inline_arrows = true,
        icons = {
          corner = "└",
          edge = "│",
          item = "│",
          bottom = "─",
          none = " ",
        },
      },
      icons = {
        show = {
          file = nerd,
          folder = nerd,
          folder_arrow = true,
          git = true,
        },
        glyphs = {
          default = icons.get("file"),
          folder = {
            arrow_closed = icons.get("arrow_closed"),
            arrow_open = icons.get("arrow_open"),
            default = icons.get("folder"),
            open = icons.get("folder_open"),
            empty = icons.get("folder_empty"),
            empty_open = icons.get("folder_empty_open"),
          },
          git = {
            unstaged = icons.get("git_unstaged"),
            staged = icons.get("git_staged"),
            unmerged = icons.get("git_unmerged"),
            renamed = icons.get("git_renamed"),
            untracked = icons.get("git_untracked"),
            deleted = icons.get("git_deleted"),
            ignored = icons.get("git_ignored"),
          },
        },
      },
    },
    git = {
      enable = true,
      ignore = false,
    },
    filters = {
      dotfiles = false,
      custom = { "^\\.git$" },
    },
    actions = {
      open_file = {
        quit_on_open = false,
        resize_window = true,
        window_picker = {
          enable = false,
          exclude = {
            filetype = { "avim-agent-dock", "notify", "qf", "diff", "fugitive", "fugitiveblame" },
            buftype = { "terminal", "help" },
          },
        },
      },
    },
  }
end

return {
  {
    "nvim-tree/nvim-tree.lua",
    lazy = true,
    cmd = { "NvimTreeToggle", "NvimTreeFocus", "NvimTreeFindFile", "NvimTreeOpen" },
    enabled = function()
      return not is_disabled() and not vim.g.avim_no_bootstrap
    end,
    opts = function(_, base)
      return require("avim.core.lazy").merge_plugin_opts("nvim-tree", build_default_opts(), base)
    end,
    config = function(_, opts)
      local merged = require("avim.core.lazy").merge_plugin_opts("nvim-tree", build_default_opts(), opts)
      local ok, ntree = pcall(require, "nvim-tree")
      if ok and type(ntree) == "table" and type(ntree.setup) == "function" then
        ntree.setup(merged)
      end
    end,
  },
}

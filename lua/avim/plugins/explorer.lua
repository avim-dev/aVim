-- Lightweight sidebar project file tree (nvim-tree/nvim-tree.lua).
-- Uses `avim.ui.icons` + `mini.icons` for crisp filetype/folder icons (with automatic Unicode fallback).
-- Disable via lua/user/config.lua: `return { modules = { explorer = false } }`.

local function is_disabled()
  local d = vim.g.avim_disabled_plugins
  return type(d) == "table" and d.explorer == true
end

local function explorer_on_attach(bufnr)
  local ok_api, api = pcall(require, "nvim-tree.api")
  if not ok_api or type(api) ~= "table" then
    return
  end
  -- Keep all built-in nvim-tree file operations (a create, d delete, r rename, x/c/p cut/copy/paste, y/Y/gy yank, H/I/R/E/W/g?/q)
  api.config.mappings.default_on_attach(bufnr)

  local function bopts(desc)
    return { desc = "Explorer: " .. desc, buffer = bufnr, noremap = true, silent = true, nowait = true }
  end

  local function open_or_expand()
    local node = api.tree.get_node_under_cursor()
    if not node then
      return
    end
    if node.type == "directory" then
      if node.open then
        local cur = vim.api.nvim_win_get_cursor(0)
        local last = vim.api.nvim_buf_line_count(bufnr)
        if cur[1] < last then
          pcall(vim.api.nvim_win_set_cursor, 0, { cur[1] + 1, cur[2] })
        end
      else
        api.node.open.edit()
      end
    else
      api.node.open.edit()
    end
  end

  local function collapse_or_parent()
    local node = api.tree.get_node_under_cursor()
    if not node then
      return
    end
    if node.type == "directory" and node.open then
      api.node.open.edit()
    else
      api.node.navigate.parent_close()
    end
  end

  -- LazyVim-style h/l/<Left>/<Right> directory navigation, v/s/t split/tab open, K info, and ? keymap help
  vim.keymap.set("n", "l", open_or_expand, bopts("Open file or expand folder"))
  vim.keymap.set("n", "<Right>", open_or_expand, bopts("Open file or expand folder"))
  vim.keymap.set("n", "h", collapse_or_parent, bopts("Collapse folder or jump to parent"))
  vim.keymap.set("n", "<Left>", collapse_or_parent, bopts("Collapse folder or jump to parent"))
  vim.keymap.set("n", "v", api.node.open.vertical, bopts("Open in vertical split"))
  vim.keymap.set("n", "s", api.node.open.horizontal, bopts("Open in horizontal split"))
  vim.keymap.set("n", "t", api.node.open.tab, bopts("Open in new tab"))
  vim.keymap.set("n", "K", api.node.show_info_popup, bopts("Inspect node details"))
  vim.keymap.set("n", "?", function()
    require("avim.explorer").show_help()
  end, bopts("Show Explorer keymaps"))
end

local function build_default_opts()
  local icons = require("avim.ui.icons")
  local nerd = icons.use_nerd()
  return {
    on_attach = explorer_on_attach,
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
    experimental = {
      git_async_load = true,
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
            filetype = { "avim-agent-dock", "avim-workflow-dock", "avim-spacer", "notify", "qf", "diff", "fugitive", "fugitiveblame" },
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

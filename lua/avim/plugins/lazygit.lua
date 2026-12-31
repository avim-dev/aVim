-- Floating LazyGit integration (kdheepak/lazygit.nvim), LazyVim-aligned `<leader>gg` / `<leader>gG`.
-- Styled natively by `loong.nvim` (`LazyGitFloat` / `LazyGitBorder`); refreshes open buffers,
-- gitsigns, and Diff Review automatically when LazyGit exits.
-- Disable via lua/user/config.lua: `return { modules = { review = false } }`.

local function is_disabled()
  local d = vim.g.avim_disabled_plugins
  return type(d) == "table" and d.review == true
end

local function refresh_git_surfaces()
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_valid(b) and vim.api.nvim_buf_is_loaded(b) and vim.bo[b].buftype == "" and not vim.bo[b].modified then
      pcall(vim.api.nvim_buf_call, b, function()
        vim.cmd("silent! checktime")
      end)
    end
  end
  local ok_gs, gs = pcall(require, "gitsigns")
  if ok_gs and type(gs.refresh) == "function" then
    pcall(gs.refresh)
  end
  local rev = package.loaded["avim.review"]
  if type(rev) == "table" and type(rev.refresh_async) == "function" then
    pcall(rev.refresh_async, nil, nil, { silent = true })
  end
  pcall(vim.cmd.redrawstatus)
end

local function open_lazygit(use_cwd)
  local platform = require("avim.core.platform")
  if not platform.resolve_executable("lazygit") then
    vim.notify(
      "aVim: 'lazygit' not found on PATH. Install with:\n"
        .. "  Windows: winget install JesseDuffield.lazygit  (or: scoop install lazygit)\n"
        .. "  macOS:   brew install lazygit\n"
        .. "  Linux:   https://github.com/jesseduffield/lazygit#installation",
      vim.log.levels.WARN
    )
    return
  end
  local ok_lg, lg = pcall(require, "lazygit")
  if ok_lg and type(lg) == "table" then
    if use_cwd and type(lg.lazygitcurrentfile) == "function" then
      lg.lazygitcurrentfile()
      return
    elseif type(lg.lazygit) == "function" then
      lg.lazygit()
      return
    end
  end
  vim.cmd(use_cwd and "LazyGitCurrentFile" or "LazyGit")
end

return {
  {
    "kdheepak/lazygit.nvim",
    lazy = true,
    cmd = {
      "LazyGit",
      "LazyGitConfig",
      "LazyGitCurrentFile",
      "LazyGitFilter",
      "LazyGitFilterCurrentFile",
    },
    enabled = function()
      return not is_disabled() and not vim.g.avim_no_bootstrap
    end,
    init = function()
      vim.g.lazygit_floating_window_scaling_factor = 0.78
      vim.g.lazygit_floating_window_border_chars = { " ", " ", " ", " ", " ", " ", " ", " " }
      vim.g.lazygit_floating_window_use_plenary = 0
      vim.g.lazygit_use_neovim_remote = 0
      vim.g.lazygit_on_exit_callback = function()
        vim.schedule(refresh_git_surfaces)
      end

      local actions = require("avim.core.actions")
      actions.map("n", "<leader>gg", function() open_lazygit(false) end, {
        group = "Review",
        module = "review",
        desc = "LazyGit (Root)",
        label = "Open LazyGit in project root (:LazyGit)",
        cmd = "LazyGit",
      })
      actions.map("n", "<leader>gG", function() open_lazygit(true) end, {
        group = "Review",
        module = "review",
        desc = "LazyGit (cwd)",
        label = "Open LazyGit in current file dir (:LazyGitCurrentFile)",
        cmd = "LazyGitCurrentFile",
      })
    end,
  },
}

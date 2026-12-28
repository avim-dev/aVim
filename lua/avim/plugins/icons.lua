-- Lightweight filetype & UI icon provider (echasnovski/mini.icons).
-- Mocks nvim-web-devicons so nvim-tree, which-key, mini.pick, winbar, and statusline all render crisp icons.
-- Disable via lua/user/config.lua: `return { modules = { theme = false } }` or `vim.g.have_nerd_font = false`.

local function is_disabled()
  local d = vim.g.avim_disabled_plugins
  return (type(d) == "table" and d.theme == true) or vim.g.have_nerd_font == false
end

return {
  {
    "echasnovski/mini.icons",
    lazy = false,
    priority = 900,
    enabled = function()
      return not is_disabled() and not vim.g.avim_no_bootstrap
    end,
    opts = function(_, base)
      return require("avim.core.lazy").merge_plugin_opts("mini.icons", {}, base)
    end,
    config = function(_, opts)
      local merged = require("avim.core.lazy").merge_plugin_opts("mini.icons", {}, opts)
      local ok, icons = pcall(require, "mini.icons")
      if ok and type(icons) == "table" and type(icons.setup) == "function" then
        icons.setup(merged)
        if type(icons.mock_nvim_web_devicons) == "function" then
          pcall(icons.mock_nvim_web_devicons)
        end
      end
    end,
  },
}

-- Signature curated colorscheme for aVim (dusk1644/loong.nvim).
-- Defaults to pure `mode = "colorscheme"` so loong's ink-black + cinnabar palette and shichen accent
-- shine out of the box without altering aVim's own Dashboard, Statusline, or window borders.
-- Customize via `lua/user/config.lua`: `core_plugin_opts = { loong = { mode = "theme", variant = "blade" } }`.

local platform = require("avim.core.platform")

local function is_disabled()
  local d = vim.g.avim_disabled_plugins
  return type(d) == "table" and d.theme == true
end

local local_dir = platform.sibling_dir("loong.nvim")

local function resolve_opts(base)
  local base_tbl = type(base) == "function" and base() or base
  return require("avim.core.lazy").merge_plugin_opts("loong", { mode = "colorscheme" }, base_tbl)
end

local spec = {
  name = "loong.nvim",
  priority = 1000,
  lazy = false,
  enabled = function()
    if is_disabled() then
      return false
    end
    return local_dir ~= nil or not vim.g.avim_no_bootstrap
  end,
  opts = function(_, base)
    return resolve_opts(base)
  end,
  config = function(_, opts)
    local merged = resolve_opts(opts)
    local ok_cfg, loong_cfg = pcall(require, "loong.config")
    local ok_cmd, loong_cmd = pcall(require, "loong.command")
    if ok_cfg and type(loong_cfg.setup) == "function" then
      loong_cfg.setup(merged)
    end
    if ok_cmd and type(loong_cmd.setup) == "function" then
      loong_cmd.setup()
    end
    -- Only activate components-only mode eagerly here; colorscheme application itself is
    -- coordinated by `avim.ui.theme` so explicit `options.colorscheme` and persisted `:AVimTheme` always win.
    if merged.mode == "components" then
      local ok_l, loong = pcall(require, "loong")
      if ok_l and type(loong.setup) == "function" then
        loong.setup(merged)
      end
    end
  end,
}

if local_dir then
  spec.dir = local_dir
else
  spec[1] = "dusk1644/loong.nvim"
end

return spec

-- Non-blocking in-process FFI input method switcher for Windows & macOS (dusk1644/im-switch.nvim).
-- Automatically switches to English on Esc/Normal mode and restores CJK in Insert / Agent chat buffers
-- (leaving shell :terminal in English) with zero external dependencies and lazy event loading.
-- Disable via lua/user/config.lua: `return { modules = { im_switch = false } }`.
-- Customize via `core_plugin_opts = { ["im-switch"] = { on_enter = false } }`.

local platform = require("avim.core.platform")

local function is_supported_os()
  return vim.fn.has("win32") == 1 or vim.fn.has("mac") == 1
end

local function is_disabled()
  local d = vim.g.avim_disabled_plugins
  return type(d) == "table" and d.im_switch == true
end

local local_dir = platform.sibling_dir("im-switch.nvim")

local spec = {
  name = "im-switch.nvim",
  lazy = true,
  event = { "InsertEnter", "TermEnter", "CmdlineEnter" },
  cmd = "IMSwitch",
  enabled = function()
    if is_disabled() or not is_supported_os() then
      return false
    end
    return local_dir ~= nil or not vim.g.avim_no_bootstrap
  end,
  opts = function(_, base)
    local base_tbl = type(base) == "function" and base() or base
    return require("avim.core.lazy").merge_plugin_opts("im-switch", {}, base_tbl)
  end,
  config = function(_, opts)
    local merged = require("avim.core.lazy").merge_plugin_opts("im-switch", {}, opts)
    local ok, im_switch = pcall(require, "im-switch")
    if ok and type(im_switch) == "table" and type(im_switch.setup) == "function" then
      im_switch.setup(merged)
    end
  end,
}

if local_dir then
  spec.dir = local_dir
else
  spec[1] = "dusk1644/im-switch.nvim"
end

return spec

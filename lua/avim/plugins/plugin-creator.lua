local platform = require("avim.core.platform")

local function is_disabled()
  local d = vim.g.avim_disabled_plugins
  return type(d) == "table" and d.plugin_creator == true
end

local function wire_keymaps()
  local actions = require("avim.core.actions")
  local has_pc = function()
    return actions.plugin_available("plugin-creator", "plugin_creator")
  end
  actions.map("n", "<leader>aN", "<cmd>PluginCreate<cr>", {
    group = "Settings",
    module = "plugin_creator",
    desc = "Plugin Creator: create Neovim plugin with AI",
    label = "Create new Neovim plugin with AI (:PluginCreate)",
    cmd = "PluginCreate",
    when = has_pc,
  })
  actions.map("n", "<leader>aM", "<cmd>PluginList<cr>", {
    group = "Settings",
    module = "plugin_creator",
    desc = "Plugin Creator: manage local AI plugins",
    label = "Manage / verify / reload / export local plugins (:PluginList)",
    cmd = "PluginList",
    when = has_pc,
  })
end

local local_dir = platform.sibling_dir("plugin-creator.nvim")

local function resolve_opts(base)
  local base_tbl = type(base) == "function" and base() or base
  return require("avim.core.lazy").merge_plugin_opts(
    "plugin-creator",
    { plugins_dir = platform.user_dir() .. "/local" },
    base_tbl
  )
end

local spec = {
  name = "plugin-creator.nvim",
  dependencies = { "agent-buffer.nvim" },
  enabled = function()
    if is_disabled() then
      return false
    end
    return local_dir ~= nil or not vim.g.avim_no_bootstrap
  end,
  lazy = false,
  opts = function(_, base)
    return resolve_opts(base)
  end,
  config = function(_, opts)
    local ok, pc = pcall(require, "plugin-creator")
    if ok and type(pc) == "table" and type(pc.setup) == "function" then
      local ok_setup, err_setup = pcall(pc.setup, resolve_opts(opts))
      if not ok_setup then
        vim.notify("aVim: plugin-creator.nvim setup failed: " .. tostring(err_setup), vim.log.levels.ERROR)
        return
      end
      wire_keymaps()
    else
      vim.notify("aVim: failed to load plugin-creator.nvim: " .. tostring(pc), vim.log.levels.WARN)
    end
  end,
}

if local_dir then
  spec.dir = local_dir
else
  spec[1] = "dusk1644/plugin-creator.nvim"
end

return spec

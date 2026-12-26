local platform = require("avim.core.platform")

local function is_disabled()
  local d = vim.g.avim_disabled_plugins
  return type(d) == "table" and d.plugin_creator == true
end

local function wire_keymaps()
  local map = require("avim.core.keymaps").map_default
  map("n", "<leader>aN", "<cmd>PluginCreate<cr>", { desc = "Plugin Creator: create Neovim plugin with AI" })
  map("n", "<leader>aM", "<cmd>PluginList<cr>", { desc = "Plugin Creator: manage local AI plugins" })
end

local local_dir = platform.sibling_dir("plugin-creator.nvim")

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
    local all = vim.g.avim_plugin_opts
    local user_opts = (type(all) == "table" and type(all["plugin-creator"]) == "table") and all["plugin-creator"] or {}
    return vim.tbl_deep_extend(
      "force",
      { plugins_dir = platform.user_dir() .. "/local" },
      type(base) == "table" and base or {},
      user_opts
    )
  end,
  config = function(_, opts)
    local ok, pc = pcall(require, "plugin-creator")
    if ok and type(pc) == "table" and type(pc.setup) == "function" then
      local all = vim.g.avim_plugin_opts
      local user_opts = (type(all) == "table" and type(all["plugin-creator"]) == "table") and all["plugin-creator"] or {}
      local base_opts = type(opts) == "function" and opts() or (type(opts) == "table" and opts or {})
      local final_opts = vim.tbl_deep_extend("force", { plugins_dir = platform.user_dir() .. "/local" }, base_opts, user_opts)
      pc.setup(final_opts)
      wire_keymaps()
    end
  end,
}

if local_dir then
  spec.dir = local_dir
else
  spec[1] = "pyman666/plugin-creator.nvim"
end

return spec

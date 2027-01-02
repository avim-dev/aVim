local platform = require("avim.core.platform")

local M = {}

M.VERSION = "0.2.0"

local initialized = false
local enabled_modules = {}
local enabled_extras = {}

M.user_load_error = nil
M.module_errors = {}

local MODULE_SPECS = {
  { name = "theme", mod = "avim.ui.theme" },
  { name = "dialogs", mod = "avim.ui.dialogs" },
  { name = "updater", mod = "avim.core.updater" },
  { name = "workspace", mod = "avim.workspace" },
  { name = "explorer", mod = "avim.explorer" },
  { name = "picker", mod = "avim.picker" },
  { name = "workflow", mod = "avim.workflow" },
  { name = "spec", mod = "avim.spec" },
  { name = "review", mod = "avim.review" },
  { name = "diagnostics", mod = "avim.review.diagnostics" },
  { name = "agent_config", mod = "avim.agent_config" },
  { name = "customize", mod = "avim.customize" },
  { name = "help", mod = "avim.ui.help" },
  { name = "scratch", mod = "avim.scratch" },
  { name = "markdown", mod = "avim.markdown" },
  { name = "winbar", mod = "avim.ui.winbar" },
  { name = "statusline", mod = "avim.ui.statusline" },
  { name = "dashboard", mod = "avim.ui.dashboard" },
}
M.MODULE_SPECS = MODULE_SPECS

---Load optional lua/user/config.lua returning { options = ..., modules = ..., extras = ... }.
---@return table, string|nil
local function load_user_config()
  local cfg_file = platform.user_dir() .. "/config.lua"
  if vim.fn.filereadable(cfg_file) == 0 then
    return {}, nil
  end
  local fn, syn_err = loadfile(cfg_file)
  if not fn then
    return {}, "lua/user/config.lua syntax error: " .. tostring(syn_err)
  end
  local ok, res = pcall(fn)
  if not ok then
    return {}, "lua/user/config.lua runtime error: " .. tostring(res)
  end
  if res ~= nil and type(res) ~= "table" then
    return {}, "lua/user/config.lua must return a table (got " .. type(res) .. ")"
  end
  return res or {}, nil
end

---Query whether a built-in module is enabled in this aVim session.
---@param name string
---@return boolean
function M.is_enabled(name)
  return enabled_modules[name] == true
end

---Query whether an opt-in Extra (`extras.<name>`) is enabled in this aVim session.
---@param name string
---@return boolean
function M.is_extra_enabled(name)
  return enabled_extras[name] == true
end

---Reset setup guard (for tests).
function M._reset_for_test()
  initialized = false
  enabled_modules = {}
  enabled_extras = {}
  M.user_load_error = nil
  M.module_errors = {}
  if not package.loaded["lazy"] and package.loaded["avim.core.lazy"] then
    package.loaded["avim.core.lazy"].loaded = false
  end
end

---@param opts? { options?: table, lazy?: table, extras?: table<string, boolean>, modules?: table<string, boolean|table> }
function M.setup(opts)
  if initialized then
    return
  end
  M.user_load_error = nil
  M.module_errors = {}

  local user_cfg, cfg_err = load_user_config()
  if cfg_err then
    M.user_load_error = cfg_err
    vim.notify("aVim: " .. cfg_err, vim.log.levels.ERROR)
  end

  -- Merge lua/user/config.lua with explicit opts (explicit caller opts take precedence)
  opts = vim.tbl_deep_extend("force", {}, user_cfg, type(opts) == "table" and opts or {})

  local function ensure_table(field)
    local v = opts[field]
    if v ~= nil and type(v) ~= "table" then
      local msg = ("lua/user/config.lua: '%s' must be a table (got %s); using defaults"):format(field, type(v))
      M.user_load_error = M.user_load_error and (M.user_load_error .. "\n" .. msg) or msg
      vim.notify("aVim: " .. msg, vim.log.levels.ERROR)
      opts[field] = {}
    end
    return opts[field] or {}
  end

  local user_options = ensure_table("options")
  local user_modules = ensure_table("modules")
  local user_extras = vim.tbl_extend("force", { ["which-key"] = true }, ensure_table("extras"))
  local user_lazy = ensure_table("lazy")
  local user_core_plugin_opts = ensure_table("core_plugin_opts")
  local user_ap = ensure_table("agent_powers")

  -- Warn if user accidentally puts a lazy.nvim spec list into core_plugin_opts
  if #user_core_plugin_opts > 0 then
    vim.notify(
      "aVim: lua/user/config.lua 'core_plugin_opts' expects a map of core plugin opts (e.g. core_plugin_opts = { ['agent-powers'] = { ... } }); put community lazy.nvim specs in lua/user/plugins/*.lua",
      vim.log.levels.WARN
    )
  end

  local function get_core_plugin_opts(name)
    return type(user_core_plugin_opts[name]) == "table" and user_core_plugin_opts[name] or {}
  end

  -- Unified runtime contract: merge declarative user opts so core plugin specs always receive them
  local ap_opts = vim.tbl_deep_extend("force", get_core_plugin_opts("agent-powers"), user_ap)
  vim.g.avim_plugin_opts = {
    ["agent-powers"] = ap_opts,
    ["agent-buffer"] = get_core_plugin_opts("agent-buffer"),
    ["loong"] = get_core_plugin_opts("loong"),
    ["mini.icons"] = get_core_plugin_opts("mini.icons"),
    ["snacks"] = get_core_plugin_opts("snacks"),
    ["gitsigns"] = get_core_plugin_opts("gitsigns"),
    ["bufferline"] = get_core_plugin_opts("bufferline"),
    ["noice"] = get_core_plugin_opts("noice"),
    ["render-markdown"] = get_core_plugin_opts("render-markdown"),
  }

  enabled_extras = {}
  for ename, eon in pairs(user_extras) do
    if eon == true then
      enabled_extras[tostring(ename)] = true
    end
  end

  local function run_core(name, fn)
    local ok_core, err_core = pcall(fn)
    if not ok_core then
      M.module_errors[name] = tostring(err_core)
      vim.notify(("aVim: core '%s' failed to initialize: %s"):format(name, tostring(err_core)), vim.log.levels.ERROR)
    end
  end

  local known_modules = { gitsigns = true, tabline = true, cmdline = true }
  for _, spec in ipairs(MODULE_SPECS) do
    known_modules[spec.name] = true
  end
  local unknown_mods = {}
  for mname in pairs(user_modules) do
    if not known_modules[mname] then
      unknown_mods[#unknown_mods + 1] = tostring(mname)
    end
  end
  if #unknown_mods > 0 then
    table.sort(unknown_mods)
    vim.notify(
      "aVim: unknown modules key(s) in lua/user/config.lua (ignored): " .. table.concat(unknown_mods, ", "),
      vim.log.levels.WARN
    )
  end

  local disabled_plugins = {}
  for _, pname in ipairs({ "dialogs", "explorer", "picker", "scratch", "gitsigns", "theme", "tabline", "cmdline", "markdown", "review", "winbar" }) do
    local pcfg = user_modules[pname]
    if pcfg == false or (type(pcfg) == "table" and pcfg.enabled == false) then
      disabled_plugins[pname] = true
    end
  end
  vim.g.avim_disabled_plugins = disabled_plugins
  enabled_modules["gitsigns"] = not disabled_plugins.gitsigns
  enabled_modules["tabline"] = not disabled_plugins.tabline
  enabled_modules["cmdline"] = not disabled_plugins.cmdline

  run_core("options", function() require("avim.core.options").setup(user_options) end)
  run_core("keymaps", function() require("avim.core.keymaps").setup(user_options) end)
  run_core("mode", function() require("avim.core.mode").setup(user_options) end)
  run_core("session", function() require("avim.core.session").setup() end)
  run_core("lazy", function() require("avim.core.lazy").setup(user_lazy, user_extras) end)
  run_core("agent", function() require("avim.agent").setup() end)
  run_core("agent_dock", function() require("avim.ui.agent_dock").setup() end)
  run_core("agent_monitor", function() require("avim.ui.agent_monitor").setup() end)
  local wf_cfg = user_modules.workflow
  if wf_cfg ~= false and not (type(wf_cfg) == "table" and wf_cfg.enabled == false) then
    run_core("workflow_dock", function() require("avim.ui.workflow_dock").setup() end)
  end
  run_core("modes", function() require("avim.ui.modes").setup() end)
  run_core("settings", function() require("avim.ui.settings").setup() end)

  for _, spec in ipairs(MODULE_SPECS) do
    local cfg = user_modules[spec.name]
    local is_on = cfg ~= false and not (type(cfg) == "table" and cfg.enabled == false)
    enabled_modules[spec.name] = false
    if is_on then
      local mod_opts = type(cfg) == "table" and vim.deepcopy(cfg) or nil
      if spec.name == "theme" and user_options.colorscheme then
        mod_opts = mod_opts or {}
        if mod_opts.colorscheme == nil then
          mod_opts.colorscheme = user_options.colorscheme
        end
      end
      local ok_mod, err_mod = pcall(function()
        require(spec.mod).setup(mod_opts)
      end)
      if ok_mod then
        enabled_modules[spec.name] = true
      else
        M.module_errors[spec.name] = tostring(err_mod)
        vim.notify(("aVim: module '%s' failed to initialize: %s"):format(spec.name, tostring(err_mod)), vim.log.levels.ERROR)
      end
    end
  end

  -- Optional imperative user entry point: lua/user/init.lua (never swallow real errors)
  local user_init = platform.user_dir() .. "/init.lua"
  if vim.fn.filereadable(user_init) == 1 then
    local fn, syn_err = loadfile(user_init)
    if not fn then
      local msg = "lua/user/init.lua syntax error: " .. tostring(syn_err)
      M.user_load_error = M.user_load_error and (M.user_load_error .. "\n" .. msg) or msg
      vim.notify("aVim: " .. msg, vim.log.levels.ERROR)
    else
      local ok_user, err_user = pcall(fn)
      if not ok_user then
        local msg = "lua/user/init.lua runtime error: " .. tostring(err_user)
        M.user_load_error = M.user_load_error and (M.user_load_error .. "\n" .. msg) or msg
        vim.notify("aVim: " .. msg, vim.log.levels.ERROR)
      end
    end
  end

  initialized = true
end

return M

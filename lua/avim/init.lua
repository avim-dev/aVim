local platform = require("avim.core.platform")

local M = {}

local initialized = false
local enabled_modules = {}

M.user_load_error = nil
M.module_errors = {}

local MODULE_SPECS = {
  { name = "workspace", mod = "avim.workspace" },
  { name = "plan", mod = "avim.plan" },
  { name = "review", mod = "avim.review" },
  { name = "diagnostics", mod = "avim.review.diagnostics" },
  { name = "test", mod = "avim.test" },
  { name = "debug", mod = "avim.debug" },
  { name = "agent_config", mod = "avim.agent_config" },
  { name = "customize", mod = "avim.customize" },
  { name = "help", mod = "avim.ui.help" },
  { name = "statusline", mod = "avim.ui.statusline" },
  { name = "dashboard", mod = "avim.ui.dashboard" },
}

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

---Reset setup guard (for tests).
function M._reset_for_test()
  initialized = false
  enabled_modules = {}
  M.user_load_error = nil
  M.module_errors = {}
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
  opts = vim.tbl_deep_extend("force", {}, user_cfg, opts or {})

  local user_modules = opts.modules or {}

  require("avim.core.options").setup(opts.options)
  require("avim.core.keymaps").setup(opts.options)
  require("avim.core.lazy").setup(opts.lazy, opts.extras)
  require("avim.agent").setup()

  for _, spec in ipairs(MODULE_SPECS) do
    local cfg = user_modules[spec.name]
    local is_on = cfg ~= false and not (type(cfg) == "table" and cfg.enabled == false)
    enabled_modules[spec.name] = is_on
    if is_on then
      local mod_opts = type(cfg) == "table" and cfg or nil
      local ok_mod, err_mod = pcall(function()
        require(spec.mod).setup(mod_opts)
      end)
      if not ok_mod then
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

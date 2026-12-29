-- Shared plugin spec option merging, strict spec validation, and offline fallback loader.
-- Consumed by both `avim.core.lazy` (runtime fallback) and `scripts/verify-user.lua` (strict startup gate).

local platform = require("avim.core.platform")

local M = {}

---Merge bundled defaults, spec base opts, and declarative user overrides (`vim.g.avim_plugin_opts[name]`).
---@param name string
---@param defaults? table
---@param base? table|function
---@return table
function M.merge_plugin_opts(name, defaults, base)
  local all = vim.g.avim_plugin_opts
  local user_opts = (type(all) == "table" and type(all[name]) == "table") and all[name] or {}
  local base_tbl = type(base) == "table" and base or {}
  local def_tbl = type(defaults) == "table" and defaults or {}
  return vim.tbl_deep_extend("force", {}, def_tbl, base_tbl, user_opts)
end

---Resolve an installed plugin directory across isolated verify lazy root and standard stdpath("data")/lazy.
---@param repo_name string
---@return string|nil
local function resolve_installed_lazy_dir(repo_name)
  if type(repo_name) ~= "string" or repo_name == "" then
    return nil
  end
  local candidates = {}
  if type(vim.g.avim_verify_lazy_root) == "string" and vim.g.avim_verify_lazy_root ~= "" then
    candidates[1] = platform.normalize(vim.g.avim_verify_lazy_root .. "/" .. repo_name)
  else
    candidates[1] = platform.normalize(vim.fn.stdpath("data") .. "/lazy/" .. repo_name)
  end
  for _, dir in ipairs(candidates) do
    if vim.fn.isdirectory(dir) == 1 then
      return dir
    end
  end
  return nil
end

---Check whether a plugin spec refers to a remote repo that is not installed in the active lazy root.
---@param spec table
---@return boolean
function M.is_remote_uninstalled(spec)
  if type(spec.dir) == "string" and spec.dir ~= "" then
    return false
  end
  if type(spec[1]) == "string" and spec[1]:find("/", 1, true) ~= nil then
    local repo_name = spec.name or spec[1]:match("/([^/]+)$")
    if resolve_installed_lazy_dir(repo_name) then
      return false
    end
    return true
  end
  return false
end

---Single shared spec validator & executor used by BOTH offline fallback loading AND scripts/verify-user.lua.
---When `opts.strict == true`, raises descriptive errors on invalid spec contracts or init/opts/config failures.
---@param spec any
---@param opts? { strict?: boolean, source?: string }
function M.validate_and_run_spec(spec, opts)
  opts = opts or {}
  local strict = opts.strict == true
  local src = opts.source or "<plugin spec>"

  if type(spec) ~= "table" then
    if strict then
      error(("invalid plugin spec in %s: expected table, got %s"):format(src, type(spec)))
    end
    return
  end
  if type(spec[1]) == "table" then
    for _, child in ipairs(spec) do
      M.validate_and_run_spec(child, opts)
    end
    return
  end
  if spec.enabled == false then
    return
  end
  if type(spec.enabled) == "function" then
    local ok_en, res_en = pcall(spec.enabled)
    if not ok_en then
      if strict then
        error(("plugin enabled() error in %s: %s"):format(src, tostring(res_en)))
      end
      return
    end
    if res_en == false then
      return
    end
  end
  if strict then
    if spec.init ~= nil and type(spec.init) ~= "function" then
      error(("invalid plugin spec in %s: init must be function, got %s"):format(src, type(spec.init)))
    end
    if spec.config ~= nil and type(spec.config) ~= "function" and type(spec.config) ~= "boolean" then
      error(("invalid plugin spec in %s: config must be function or boolean, got %s"):format(src, type(spec.config)))
    end
  end
  if type(spec.dir) == "string" and vim.fn.isdirectory(spec.dir) == 1 then
    vim.opt.rtp:prepend(spec.dir)
  end
  if spec.dependencies ~= nil then
    if type(spec.dependencies) == "table" then
      local is_single_dep = (#spec.dependencies <= 1) and (
        spec.dependencies.dir ~= nil
        or spec.dependencies.url ~= nil
        or spec.dependencies.config ~= nil
        or spec.dependencies.init ~= nil
        or spec.dependencies.opts ~= nil
        or spec.dependencies.name ~= nil
        or spec.dependencies.enabled ~= nil
        or spec.dependencies.dependencies ~= nil
      )
      if is_single_dep then
        M.validate_and_run_spec(spec.dependencies, opts)
      else
        for _, dep in ipairs(spec.dependencies) do
          if type(dep) == "table" then
            M.validate_and_run_spec(dep, opts)
          elseif strict and type(dep) ~= "string" then
            error(("invalid plugin dependency in %s: expected string or table, got %s"):format(src, type(dep)))
          end
        end
      end
    elseif strict and type(spec.dependencies) ~= "string" then
      error(("invalid plugin spec in %s: dependencies must be string or table, got %s"):format(src, type(spec.dependencies)))
    end
  end
  if type(spec.init) == "function" then
    local ok_init, err_init = pcall(spec.init, spec)
    if not ok_init then
      if strict then
        error(("plugin init error in %s: %s"):format(src, tostring(err_init)))
      end
      vim.notify(("aVim fallback: plugin init error in %s: %s"):format(src, tostring(err_init)), vim.log.levels.ERROR)
      return
    end
  end
  if M.is_remote_uninstalled(spec) then
    return
  end
  if (type(spec.dir) ~= "string" or spec.dir == "") and type(spec[1]) == "string" and spec[1]:find("/", 1, true) ~= nil then
    local repo_name = spec.name or spec[1]:match("/([^/]+)$")
    local installed_dir = resolve_installed_lazy_dir(repo_name)
    if installed_dir then
      vim.opt.rtp:prepend(installed_dir)
    end
  end
  local resolved_opts = spec.opts
  if type(resolved_opts) == "function" then
    local ok_opts, out_opts = pcall(resolved_opts, spec, {})
    if not ok_opts then
      if strict then
        error(("plugin opts() error in %s: %s"):format(src, tostring(out_opts)))
      end
      vim.notify(("aVim fallback: plugin opts() error in %s: %s"):format(src, tostring(out_opts)), vim.log.levels.ERROR)
      return
    end
    resolved_opts = out_opts
  end
  if type(spec.config) == "function" then
    local ok_cfg, err_cfg = pcall(spec.config, spec, resolved_opts or {})
    if not ok_cfg then
      if strict then
        error(("plugin config error in %s: %s"):format(src, tostring(err_cfg)))
      end
      vim.notify(("aVim fallback: plugin config error in %s: %s"):format(src, tostring(err_cfg)), vim.log.levels.ERROR)
    end
  end
end

local function resolve_core_plugin_dir(dir_name)
  local sibling = platform.sibling_dir(dir_name)
  if sibling then
    return sibling
  end
  local installed = resolve_installed_lazy_dir(dir_name)
  if installed and vim.fn.isdirectory(installed .. "/lua") == 1 then
    return installed
  end
  return nil
end

---Fallback loader when lazy.nvim is unavailable (e.g. offline first run or isolated tests).
---Loads core plugins (sibling dev dirs or host lazy root) AND user plugin specs from lua/user/plugins/*.lua.
---@param extras? table<string, boolean>
function M.fallback_load_local_plugins(extras)
  local local_plugins = {
    { dir_name = "loong.nvim", spec = "avim.plugins.loong", disable_key = "theme" },
    { dir_name = "im-switch.nvim", spec = "avim.plugins.im-switch", disable_key = "im_switch" },
    { dir_name = "agent-buffer.nvim", spec = "avim.plugins.agent-buffer" },
    { dir_name = "agent-powers.nvim", spec = "avim.plugins.agent-powers" },
    { dir_name = "plugin-creator.nvim", spec = "avim.plugins.plugin-creator", disable_key = "plugin_creator" },
  }
  local disabled = type(vim.g.avim_disabled_plugins) == "table" and vim.g.avim_disabled_plugins or {}
  for _, entry in ipairs(local_plugins) do
    local is_user_disabled = entry.disable_key and disabled[entry.disable_key] == true
    local dir = not is_user_disabled and resolve_core_plugin_dir(entry.dir_name) or nil
    if dir then
      vim.opt.rtp:prepend(dir)
      -- Source standard runtime plugin/*.lua and plugin/*.vim files so user commands and <Plug> mappings
      -- (e.g. :AgentBuffer*, <Plug>(AgentBufferSendLine)) are available in offline fallback mode too.
      for _, pat in ipairs({ dir .. "/plugin/*.lua", dir .. "/plugin/*.vim" }) do
        local pfiles = vim.fn.glob(pat, false, true)
        table.sort(pfiles)
        for _, pfile in ipairs(pfiles) do
          pcall(vim.cmd.source, pfile)
        end
      end
      local ok_s, spec_mod = pcall(require, entry.spec)
      if ok_s and type(spec_mod) == "table" then
        -- Anchor spec.dir to the resolved local directory so validate_and_run_spec executes opts()/config()
        -- even when verifying an installed (non-sibling) layout with isolated XDG_DATA_HOME.
        local run_spec = vim.tbl_extend("force", {}, spec_mod, { dir = dir, enabled = true })
        M.validate_and_run_spec(run_spec, { strict = false })
      end
    end
  end

  -- Load user plugin specs in fallback mode too (unless already executed by standalone verifier)
  local user_pdir = platform.user_dir() .. "/plugins"
  if not vim.g.avim_verify_skip_user_plugins and vim.fn.isdirectory(user_pdir) == 1 then
    local files = vim.fn.glob(user_pdir .. "/*.lua", false, true)
    table.sort(files)
    for _, file in ipairs(files) do
      local fn, err = loadfile(file)
      if not fn then
        vim.notify("aVim fallback: syntax error in " .. file .. ": " .. tostring(err), vim.log.levels.ERROR)
      else
        local ok_r, res = pcall(fn)
        if not ok_r then
          vim.notify("aVim fallback: error loading " .. file .. ": " .. tostring(res), vim.log.levels.ERROR)
        elseif type(res) ~= "table" then
          vim.notify("aVim fallback: invalid spec in " .. file .. " (expected table, got " .. type(res) .. ")", vim.log.levels.ERROR)
        else
          M.validate_and_run_spec(res, { strict = false })
        end
      end
    end
  end

  if type(extras) == "table" then
    local requested = {}
    for name, on in pairs(extras) do
      if on then
        requested[#requested + 1] = name
      end
    end
    if #requested > 0 then
      vim.notify(
        "aVim fallback: lazy.nvim is unavailable; requested extras (" .. table.concat(requested, ", ") .. ") require lazy.nvim",
        vim.log.levels.WARN
      )
    end
  end
end

return M

-- Standalone headless verifier for aVim lua/user/ customizations.
-- Run with `-l` so any syntax, spec, plugin config(), or startup error exits with non-zero code (1):
--   nvim --headless -u NONE -l <AVIM_ROOT>/scripts/verify-user.lua

local function normalize(p)
  if type(p) ~= "string" then
    return ""
  end
  local s = p:gsub("\\", "/")
  local unc = s:sub(1, 2) == "//"
  if unc then
    s = "//" .. s:sub(3):gsub("/+", "/")
  else
    s = s:gsub("/+", "/")
  end
  if s == "/" or s:match("^%a:/$") then
    return s
  end
  return (s:gsub("/+$", ""))
end

local script = normalize(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p"))
local inferred_root = script:match("^(.*)/scripts/verify%-user%.lua$")
local root = (vim.env.AVIM_VERIFY_ROOT and vim.env.AVIM_VERIFY_ROOT ~= "")
    and normalize(vim.env.AVIM_VERIFY_ROOT)
  or inferred_root
assert(root and root ~= "", "failed to resolve aVim root")

local udir = (vim.env.AVIM_VERIFY_USER_DIR and vim.env.AVIM_VERIFY_USER_DIR ~= "")
    and normalize(vim.env.AVIM_VERIFY_USER_DIR)
  or (root .. "/lua/user")

local tmp_state = vim.fn.tempname()
vim.g.avim_state_dir = tmp_state
vim.g.avim_config_root = root
vim.g.avim_user_dir = udir
vim.g.avim_no_bootstrap = true
vim.go.loadplugins = true
vim.opt.rtp:prepend(root)

-- In installed (non-sibling) layouts, expose bundled core plugins from the host lazy.nvim directory
-- so user code in lua/user/init.lua or plugin specs referencing agent-buffer / agent-powers / plugin-creator resolves cleanly.
local host_lazy_root = (vim.env.AVIM_VERIFY_LAZY_ROOT and vim.env.AVIM_VERIFY_LAZY_ROOT ~= "")
    and normalize(vim.env.AVIM_VERIFY_LAZY_ROOT)
  or normalize(vim.fn.stdpath("data") .. "/lazy")
if host_lazy_root ~= "" and vim.fn.isdirectory(host_lazy_root) == 1 then
  for _, core_repo in ipairs({ "agent-buffer.nvim", "agent-powers.nvim", "plugin-creator.nvim" }) do
    local pdir = host_lazy_root .. "/" .. core_repo
    if vim.fn.isdirectory(pdir .. "/lua") == 1 then
      vim.opt.rtp:append(pdir)
    end
  end
end

-- Capture ERROR notifications (including lazy.nvim 'Failed to run config' messages)
local captured_errors = {}
local orig_notify = vim.notify
vim.notify = function(msg, level, ...)
  local text = tostring(msg or "")
  if level == vim.log.levels.ERROR or text:find("Failed to run config", 1, true) then
    captured_errors[#captured_errors + 1] = text
  end
  return orig_notify(msg, level, ...)
end

local function scan_lua_recursive(dir)
  local uv = vim.uv or vim.loop
  local out = {}
  local function walk(d)
    local h = uv.fs_scandir(d)
    if not h then return end
    while true do
      local name, typ = uv.fs_scandir_next(h)
      if not name then break end
      local abs = d .. "/" .. name
      if typ == "directory" then
        walk(abs)
      elseif typ == "file" and name:lower():match("%.lua$") then
        out[#out + 1] = abs
      end
    end
  end
  if vim.fn.isdirectory(dir) == 1 then
    walk(dir)
  end
  table.sort(out)
  return out
end

local function is_remote_uninstalled(spec)
  if type(spec.dir) == "string" and spec.dir ~= "" then
    return false
  end
  if type(spec[1]) == "string" and spec[1]:find("/", 1, true) then
    local repo_name = spec.name or spec[1]:match("/([^/]+)$")
    if repo_name then
      local lazy_dir = normalize(vim.fn.stdpath("data") .. "/lazy/" .. repo_name)
      if vim.fn.isdirectory(lazy_dir) == 1 then
        return false
      end
    end
    return true
  end
  return false
end

local function validate_and_run_spec(file, spec)
  if type(spec) ~= "table" then
    error(("invalid plugin spec in %s: expected table, got %s"):format(file, type(spec)))
  end
  if type(spec[1]) == "table" then
    for _, child in ipairs(spec) do
      validate_and_run_spec(file, child)
    end
    return
  end
  if spec.enabled == false then
    return
  end
  if type(spec.enabled) == "function" then
    local ok_en, res_en = pcall(spec.enabled)
    if not ok_en then
      error(("plugin enabled() error in %s: %s"):format(file, tostring(res_en)))
    end
    if res_en == false then
      return
    end
  end
  if spec.init ~= nil and type(spec.init) ~= "function" then
    error(("invalid plugin spec in %s: init must be function, got %s"):format(file, type(spec.init)))
  end
  if spec.config ~= nil and type(spec.config) ~= "function" and type(spec.config) ~= "boolean" then
    error(("invalid plugin spec in %s: config must be function or boolean, got %s"):format(file, type(spec.config)))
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
        validate_and_run_spec(file, spec.dependencies)
      else
        for _, dep in ipairs(spec.dependencies) do
          if type(dep) == "table" then
            validate_and_run_spec(file, dep)
          elseif type(dep) ~= "string" then
            error(("invalid plugin dependency in %s: expected string or table, got %s"):format(file, type(dep)))
          end
        end
      end
    elseif type(spec.dependencies) ~= "string" then
      error(("invalid plugin spec in %s: dependencies must be string or table, got %s"):format(file, type(spec.dependencies)))
    end
  end
  if type(spec.init) == "function" then
    local ok_init, err_init = pcall(spec.init, spec)
    if not ok_init then
      error(("plugin init error in %s: %s"):format(file, tostring(err_init)))
    end
  end
  -- Remote community plugin specs (e.g. "folke/tokyonight.nvim") are not cloned in offline verification:
  -- validate syntax, init(), dependencies & spec contract, and skip executing config() until lazy.nvim installs the repo.
  if is_remote_uninstalled(spec) then
    return
  end
  local resolved_opts = spec.opts
  if type(resolved_opts) == "function" then
    local ok_opts, out_opts = pcall(resolved_opts, spec, {})
    if not ok_opts then
      error(("plugin opts() error in %s: %s"):format(file, tostring(out_opts)))
    end
    resolved_opts = out_opts
  end
  if type(spec.config) == "function" then
    local ok, err = pcall(spec.config, spec, resolved_opts or {})
    if not ok then
      error(("plugin config error in %s: %s"):format(file, tostring(err)))
    end
  end
end

local ok_all, err_all = pcall(function()
  -- 1. Syntax check ALL lua/user/**/*.lua recursively
  for _, f in ipairs(scan_lua_recursive(udir)) do
    local fn, syn_err = loadfile(f)
    if not fn then
      error(("syntax error in %s: %s"):format(f, tostring(syn_err)))
    end
  end

  -- 2. Recursively validate & test-execute config() of every lua/user/plugins/**/*.lua spec
  local pdir = udir .. "/plugins"
  for _, f in ipairs(scan_lua_recursive(pdir)) do
    local fn, syn_err = loadfile(f)
    if not fn then
      error(("plugin syntax error in %s: %s"):format(f, tostring(syn_err)))
    end
    local ok_r, spec = pcall(fn)
    if not ok_r then
      error(("plugin load error in %s: %s"):format(f, tostring(spec)))
    end
    validate_and_run_spec(f, spec)
  end

  -- 3. Execute real aVim startup (skip re-executing user plugin specs already validated once above)
  vim.g.avim_verify_skip_user_plugins = true
  local avim = require("avim")
  avim.setup()
  vim.g.avim_verify_skip_user_plugins = nil

  -- Drain scheduled callbacks (e.g. deferred lazy.nvim ERROR notifications) before judging startup
  vim.wait(50, function() return false end, 10)

  if avim.user_load_error then
    error("lua/user/ startup error: " .. tostring(avim.user_load_error))
  end
  if avim.module_errors and next(avim.module_errors) ~= nil then
    error("module startup error(s): " .. vim.inspect(avim.module_errors))
  end

  if #captured_errors > 0 then
    error("startup error(s) detected:\n" .. table.concat(captured_errors, "\n"))
  end

  -- 4. Validate declarative custom workflows declared via lua/user/config.lua arrived in agent-powers
  local plugin_opts = type(vim.g.avim_plugin_opts) == "table" and vim.g.avim_plugin_opts or {}
  local ap_user_opts = type(plugin_opts["agent-powers"]) == "table" and plugin_opts["agent-powers"] or {}
  local ap_cfg_ok, ap_cfg = pcall(require, "agent-powers.config")
  if ap_cfg_ok and type(ap_cfg) == "table" and type(ap_cfg.get_workflow) == "function" then
    if type(ap_user_opts.default_workflow) == "string" and ap_user_opts.default_workflow ~= "" then
      local wf, werr = ap_cfg.get_workflow(ap_user_opts.default_workflow)
      if not wf then
        error("invalid default_workflow in lua/user/config.lua: " .. tostring(werr))
      end
    end
    if type(ap_user_opts.workflows) == "table" then
      for wf_name, _ in pairs(ap_user_opts.workflows) do
        local wf, werr = ap_cfg.get_workflow(wf_name)
        if not wf then
          error("invalid custom workflow '" .. tostring(wf_name) .. "' in lua/user/config.lua: " .. tostring(werr))
        end
      end
    end
  end

  -- 5. Unified local plugin verification: delegate lua/user/local/* to plugin-creator.verify
  local local_dir = normalize(udir .. "/local")
  local verified_local_count = 0
  if vim.fn.isdirectory(local_dir) == 1 then
    local candidate_dirs = {}
    local uv = vim.uv or vim.loop
    local h = uv.fs_scandir(local_dir)
    if h then
      while true do
        local name, typ = uv.fs_scandir_next(h)
        if not name then break end
        if typ == "directory" and name:sub(1, 1) ~= "." and vim.fn.isdirectory(local_dir .. "/" .. name .. "/lua") == 1 then
          candidate_dirs[#candidate_dirs + 1] = name
        end
      end
    end

    if #candidate_dirs > 0 then
      local disabled = type(vim.g.avim_disabled_plugins) == "table" and vim.g.avim_disabled_plugins.plugin_creator == true
      if disabled then
        orig_notify("aVim verify: skipped " .. tostring(#candidate_dirs) .. " local plugin(s) because modules.plugin_creator = false", vim.log.levels.WARN)
      else
        -- In installed (non-sibling) layouts, check forwarded lazy root or current stdpath("data")/lazy
        local lazy_root = (vim.env.AVIM_VERIFY_LAZY_ROOT and vim.env.AVIM_VERIFY_LAZY_ROOT ~= "")
            and normalize(vim.env.AVIM_VERIFY_LAZY_ROOT)
          or normalize(vim.fn.stdpath("data") .. "/lazy")
        if lazy_root ~= "" and not package.loaded["plugin-creator.verify"] then
          local lazy_pc = lazy_root .. "/plugin-creator.nvim"
          if vim.fn.isdirectory(lazy_pc .. "/lua") == 1 then
            vim.opt.rtp:append(lazy_pc)
            local ok_pc_cfg, pc_cfg_tmp = pcall(require, "plugin-creator.config")
            if ok_pc_cfg and type(pc_cfg_tmp.setup) == "function" then
              pc_cfg_tmp.setup({ plugins_dir = local_dir })
            end
          end
        end

        local ok_cfg, pc_cfg = pcall(require, "plugin-creator.config")
        local ok_sc, pc_scaffold = pcall(require, "plugin-creator.scaffold")
        local ok_vf, pc_verify = pcall(require, "plugin-creator.verify")
        if not (ok_cfg and ok_sc and ok_vf) then
          local parent_for_sib = vim.fs.dirname(root)
          local has_sibling = parent_for_sib and vim.fn.isdirectory(normalize(parent_for_sib .. "/plugin-creator.nvim")) == 1
          if has_sibling or vim.env.AVIM_VERIFY_STRICT == "1" then
            error(
              ("local plugin(s) present under %s (%s), but plugin-creator.nvim failed to load"):format(
                local_dir,
                table.concat(candidate_dirs, ", ")
              )
            )
          end
          print("AVIM_LOCAL_PLUGINS_SKIPPED=" .. tostring(#candidate_dirs) .. " (plugin-creator.nvim not installed in isolated verifier)")
        else
          local configured_dir = normalize(pc_cfg.plugins_dir())
          if configured_dir ~= local_dir then
            error(("plugin-creator plugins_dir mismatch: expected %s, got %s"):format(local_dir, configured_dir))
          end
          local inner_timeout = tonumber(vim.env.AVIM_VERIFY_LOCAL_TIMEOUT) or 8000
          for _, item in ipairs(pc_scaffold.list_local()) do
            local ok_p, pout = pc_verify.verify_sync(item.dir, {
              module_name = item.module_name,
              timeout = inner_timeout,
            })
            if not ok_p then
              error(("local plugin '%s' verification failed:\n%s"):format(item.name, tostring(pout)))
            end
            verified_local_count = verified_local_count + 1
          end
        end
      end
    end
  end

  -- 6. Read-only dirty-tree warning for sibling plugin repos (active customize session or AVIM_VERIFY_STRICT=1 only)
  if vim.env.AVIM_VERIFY_CHECK_SIBLINGS == "1" or vim.env.AVIM_VERIFY_STRICT == "1" then
    local platform = require("avim.core.platform")
    local git_exe = platform.resolve_executable("git")
    local parent_dir = vim.fs.dirname(root)
    if git_exe and parent_dir and parent_dir ~= "" then
      for _, sib in ipairs({ "agent-buffer.nvim", "agent-powers.nvim", "plugin-creator.nvim" }) do
        local sdir = normalize(parent_dir .. "/" .. sib)
        if vim.fn.isdirectory(sdir .. "/.git") == 1 or vim.fn.filereadable(sdir .. "/.git") == 1 then
          local ok_g, proc = pcall(vim.system, { git_exe, "-C", sdir, "status", "--porcelain=v1" }, { text = true, timeout = 3000 })
          if ok_g and proc then
            local gres = proc:wait()
            local raw_out = (gres.code == 0 and gres.stdout) or ""
            if raw_out:match("%S") then
              local changed = {}
              -- Never trim raw_out before splitting: porcelain line 1 can start with leading space (" M README.md")
              for _, line in ipairs(vim.split(raw_out:gsub("\r\n", "\n"), "\n", { plain = true })) do
                if #line >= 4 then
                  local f = vim.trim(line:sub(4))
                  if f ~= "" then changed[#changed + 1] = f end
                end
              end
              if #changed > 0 then
                print(("AVIM_VERIFY_SIBLING_WARN=%s (%d uncommitted): %s"):format(sib, #changed, table.concat(changed, ", ")))
              end
            end
          end
        end
      end
    end
  end

  print("AVIM_LOCAL_PLUGINS_VERIFIED=" .. tostring(verified_local_count))
end)

vim.fn.delete(tmp_state, "rf")

if not ok_all then
  error(err_all)
end

print("AVIM_USER_VERIFY_OK")
print("AVIM_VERIFY_DATA=" .. normalize(vim.fn.stdpath("data")))
print("AVIM_VERIFY_STATE=" .. normalize(vim.fn.stdpath("state")))

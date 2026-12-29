-- Standalone headless verifier for aVim lua/user/ customizations.
-- Run with `-l` so any syntax, spec, plugin config(), or startup error exits with non-zero code (1):
--   nvim --headless -u NONE -l <AVIM_ROOT>/scripts/verify-user.lua

local raw_script = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p"):gsub("\\", "/")
local inferred_root = raw_script:match("^(.*)/scripts/verify%-user%.lua$")
local raw_root = (vim.env.AVIM_VERIFY_ROOT and vim.env.AVIM_VERIFY_ROOT ~= "")
    and vim.env.AVIM_VERIFY_ROOT:gsub("\\", "/")
  or inferred_root
assert(raw_root and raw_root ~= "", "failed to resolve aVim root")

vim.opt.rtp:prepend(raw_root)

local backup = require("avim.customize.backup")
local fs = require("avim.core.fs")
local platform = require("avim.core.platform")
local normalize = platform.normalize

local root = normalize(raw_root)
local udir = (vim.env.AVIM_VERIFY_USER_DIR and vim.env.AVIM_VERIFY_USER_DIR ~= "")
    and normalize(vim.env.AVIM_VERIFY_USER_DIR)
  or (root .. "/lua/user")

local tmp_state = vim.fn.tempname()
vim.g.avim_state_dir = tmp_state
vim.g.avim_config_root = root
vim.g.avim_user_dir = udir
vim.g.avim_no_bootstrap = true
vim.go.loadplugins = true

-- In installed (non-sibling) layouts, forward the host lazy.nvim directory to avim.core.lazy's
-- fallback loader so bundled core plugins execute their opts() & config() with vim.g.avim_plugin_opts.
local host_lazy_root = platform.resolve_lazy_root(root, vim.env.AVIM_VERIFY_LAZY_ROOT)
if host_lazy_root ~= "" then
  vim.g.avim_verify_lazy_root = host_lazy_root
end

-- Capture ERROR notifications and strict config-key validation warnings (typos in options/modules)
local captured_errors = {}
local orig_notify = vim.notify
vim.notify = function(msg, level, ...)
  local text = tostring(msg or "")
  if
    level == vim.log.levels.ERROR
    or text:find("Failed to run config", 1, true)
    or text:find("aVim: invalid options.", 1, true)
    or text:find("aVim: unknown modules key(s)", 1, true)
  then
    captured_errors[#captured_errors + 1] = text
  end
  return orig_notify(msg, level, ...)
end

local scan_lua_recursive = backup.user_lua_files

local lazy_core = require("avim.core.lazy")

local function validate_and_run_spec(file, spec)
  lazy_core.validate_and_run_spec(spec, { strict = true, source = file })
end

local check_status = {
  user_syntax = "PASS",
  startup = "PASS",
  core_plugins = "PASS",
  workflows = "PASS",
  local_plugins = "PASS",
}
local skipped_reasons = {}

local ok_all, err_all = pcall(function()
  -- 1. Syntax check ALL lua/user/**/*.lua recursively
  for _, f in ipairs(scan_lua_recursive(udir)) do
    local fn, syn_err = loadfile(f)
    if not fn then
      check_status.user_syntax = "FAIL"
      error(("syntax error in %s: %s"):format(f, tostring(syn_err)))
    end
  end

  -- 2. Recursively validate & test-execute config() of every lua/user/plugins/**/*.lua spec
  local pdir = udir .. "/plugins"
  for _, f in ipairs(scan_lua_recursive(pdir)) do
    local fn, syn_err = loadfile(f)
    if not fn then
      check_status.user_syntax = "FAIL"
      error(("plugin syntax error in %s: %s"):format(f, tostring(syn_err)))
    end
    local ok_r, spec = pcall(fn)
    if not ok_r then
      check_status.user_syntax = "FAIL"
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
  vim.wait(150, function() return #captured_errors > 0 end, 10)

  if avim.user_load_error then
    check_status.startup = "FAIL"
    error("lua/user/ startup error: " .. tostring(avim.user_load_error))
  end
  if avim.module_errors and next(avim.module_errors) ~= nil then
    check_status.startup = "FAIL"
    error("module startup error(s): " .. vim.inspect(avim.module_errors))
  end

  if #captured_errors > 0 then
    check_status.startup = "FAIL"
    error("startup error(s) detected:\n" .. table.concat(captured_errors, "\n"))
  end

  -- Check whether core runtime plugins were actually initialized (not merely present on rtp)
  local ab_cfg_ok, ab_cfg = pcall(require, "agent-buffer.config")
  local ab_ready = type(package.loaded["agent-buffer"]) == "table" and ab_cfg_ok and type(ab_cfg) == "table" and ab_cfg.setup_done == true
  local ap_mod = package.loaded["agent-powers"]
  local ap_cfg_ok, ap_cfg = pcall(require, "agent-powers.config")
  local ap_ready = type(ap_mod) == "table" and type(ap_mod.workflows) == "function" and ap_cfg_ok and type(ap_cfg) == "table"
  if not ab_ready or not ap_ready then
    check_status.core_plugins = "SKIPPED"
    skipped_reasons[#skipped_reasons + 1] = "core plugins not installed yet (run aVim once to bootstrap via lazy.nvim)"
  end

  -- 4. Validate declarative plugin opts & custom workflows from lua/user/config.lua arrived in core plugins
  local plugin_opts = type(vim.g.avim_plugin_opts) == "table" and vim.g.avim_plugin_opts or {}
  local ap_user_opts = type(plugin_opts["agent-powers"]) == "table" and plugin_opts["agent-powers"] or {}
  local ab_user_opts = type(plugin_opts["agent-buffer"]) == "table" and plugin_opts["agent-buffer"] or {}
  if ab_ready and type(ab_cfg.options) == "table" then
    if ab_user_opts.default_profile ~= nil and ab_cfg.options.default_profile ~= ab_user_opts.default_profile then
      check_status.core_plugins = "FAIL"
      error(("core_plugin_opts['agent-buffer'].default_profile did not land (expected %s, got %s)"):format(
        tostring(ab_user_opts.default_profile),
        tostring(ab_cfg.options.default_profile)
      ))
    end
  end
  if ap_ready and type(ap_cfg.get_workflow) == "function" then
    if type(ap_user_opts.default_workflow) == "string" and ap_user_opts.default_workflow ~= "" then
      if type(ap_cfg.options) == "table" and ap_cfg.options.default_workflow ~= ap_user_opts.default_workflow then
        check_status.workflows = "FAIL"
        error(("agent_powers.default_workflow did not land (expected %s, got %s)"):format(
          tostring(ap_user_opts.default_workflow),
          tostring(ap_cfg.options.default_workflow)
        ))
      end
      local wf, werr = ap_cfg.get_workflow(ap_user_opts.default_workflow)
      if not wf then
        check_status.workflows = "FAIL"
        error("invalid default_workflow in lua/user/config.lua: " .. tostring(werr))
      end
    end
    if ap_user_opts.mode ~= nil and ap_user_opts.mode ~= "preset" and ap_user_opts.mode ~= "simple" then
      check_status.workflows = "FAIL"
      error("invalid agent_powers.mode in lua/user/config.lua (expected 'preset' or 'simple'): " .. tostring(ap_user_opts.mode))
    end
    if ap_user_opts.profile ~= nil and type(ap_cfg.PROFILES) == "table" and not ap_cfg.PROFILES[ap_user_opts.profile] then
      check_status.workflows = "FAIL"
      error("invalid agent_powers.profile in lua/user/config.lua: " .. tostring(ap_user_opts.profile))
    end
  else
    check_status.workflows = "SKIPPED"
    skipped_reasons[#skipped_reasons + 1] = "agent-powers.nvim unavailable for workflow schema validation"
  end

  -- 5. Unified local plugin verification: delegate lua/user/local/* to plugin-creator.verify
  local local_dir = normalize(udir .. "/local")
  local verified_local_count = 0
  local candidate_dirs = fs.list_local_plugin_dirs(udir)
  if #candidate_dirs > 0 then
    local disabled = type(vim.g.avim_disabled_plugins) == "table" and vim.g.avim_disabled_plugins.plugin_creator == true
    if disabled then
      check_status.local_plugins = "SKIPPED"
      skipped_reasons[#skipped_reasons + 1] = "modules.plugin_creator = false"
      orig_notify("aVim verify: skipped " .. tostring(#candidate_dirs) .. " local plugin(s) because modules.plugin_creator = false", vim.log.levels.WARN)
    else
      -- In installed (non-sibling) layouts, reuse the resolved host lazy root
      local lazy_root = host_lazy_root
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
          check_status.local_plugins = "FAIL"
          error(
            ("local plugin(s) present under %s (%s), but plugin-creator.nvim failed to load"):format(
              local_dir,
              table.concat(candidate_dirs, ", ")
            )
          )
        end
        check_status.local_plugins = "SKIPPED"
        skipped_reasons[#skipped_reasons + 1] = "plugin-creator.nvim not installed in isolated verifier"
        print("AVIM_LOCAL_PLUGINS_SKIPPED=" .. tostring(#candidate_dirs) .. " (plugin-creator.nvim not installed in isolated verifier)")
      else
        local configured_dir = normalize(pc_cfg.plugins_dir())
        if configured_dir ~= local_dir then
          check_status.local_plugins = "FAIL"
          error(("plugin-creator plugins_dir mismatch: expected %s, got %s"):format(local_dir, configured_dir))
        end
        local inner_timeout = tonumber(vim.env.AVIM_VERIFY_LOCAL_TIMEOUT) or 8000
        for _, item in ipairs(pc_scaffold.list_local()) do
          local ok_p, pout = pc_verify.verify_sync(item.dir, {
            module_name = item.module_name,
            timeout = inner_timeout,
          })
          if not ok_p then
            check_status.local_plugins = "FAIL"
            error(("local plugin '%s' verification failed:\n%s"):format(item.name, tostring(pout)))
          end
          verified_local_count = verified_local_count + 1
        end
      end
    end
  end

  -- 6. Read-only dirty-tree warning for sibling plugin repos (active customize session or AVIM_VERIFY_STRICT=1 only)
  if vim.env.AVIM_VERIFY_CHECK_SIBLINGS == "1" or vim.env.AVIM_VERIFY_STRICT == "1" then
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

  if vim.env.AVIM_VERIFY_STRICT == "1" and #skipped_reasons > 0 then
    error("strict verification failed because check(s) were SKIPPED: " .. table.concat(skipped_reasons, "; "))
  end

  print("AVIM_LOCAL_PLUGINS_VERIFIED=" .. tostring(verified_local_count))
end)

vim.fn.delete(tmp_state, "rf")

print("AVIM_CHECK_USER_SYNTAX=" .. check_status.user_syntax)
print("AVIM_CHECK_STARTUP=" .. check_status.startup)
print("AVIM_CHECK_CORE_PLUGINS=" .. check_status.core_plugins)
print("AVIM_CHECK_WORKFLOWS=" .. check_status.workflows)
print("AVIM_CHECK_LOCAL_PLUGINS=" .. check_status.local_plugins)

if not ok_all then
  error(err_all)
end

if #skipped_reasons > 0 then
  print("AVIM_VERIFY_MODE=static")
  print("AVIM_STATIC_VERIFY_OK")
else
  print("AVIM_VERIFY_MODE=full")
  print("AVIM_FULL_VERIFY_OK")
  print("AVIM_USER_VERIFY_OK")
end
print("AVIM_VERIFY_DATA=" .. normalize(vim.fn.stdpath("data")))
print("AVIM_VERIFY_STATE=" .. normalize(vim.fn.stdpath("state")))

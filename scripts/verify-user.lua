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

  -- Check whether core runtime plugins were actually initialized (strictly via public APIs)
  local ab_mod = package.loaded["agent-buffer"]
  local ab_ready = type(ab_mod) == "table"
    and type(ab_mod.runnable_profiles) == "function"
    and type(ab_mod.profiles) == "function"
    and #ab_mod.profiles() > 0
  local ap_mod = package.loaded["agent-powers"]
  local ap_ready = type(ap_mod) == "table"
    and type(ap_mod.workflows) == "function"
    and type(ap_mod.configure) == "function"
  if not ab_ready or not ap_ready then
    check_status.core_plugins = "SKIPPED"
    skipped_reasons[#skipped_reasons + 1] = "core plugins not installed yet (launch aVim and press <leader>L or run :Lazy sync to install plugins)"
  end

  -- 4. Validate declarative plugin opts & custom workflows from lua/user/config.lua arrived in core plugins
  local plugin_opts = type(vim.g.avim_plugin_opts) == "table" and vim.g.avim_plugin_opts or {}
  local ap_user_opts = type(plugin_opts["agent-powers"]) == "table" and plugin_opts["agent-powers"] or {}
  local ab_user_opts = type(plugin_opts["agent-buffer"]) == "table" and plugin_opts["agent-buffer"] or {}
  if ab_ready then
    local ab_runnable, ab_default = ab_mod.runnable_profiles()
    local ap_main = type(ap_user_opts.roles) == "table" and ap_user_opts.roles.main or nil
    local want_def = ab_user_opts.default_profile
    if want_def ~= nil and (ap_main == nil or ap_main == want_def) and vim.tbl_contains(ab_runnable or {}, want_def) and ab_default ~= want_def then
      check_status.core_plugins = "FAIL"
      error(("core_plugin_opts['agent-buffer'].default_profile did not land (expected %s, got %s)"):format(
        tostring(want_def),
        tostring(ab_default)
      ))
    end
  end
  if ap_ready then
    local ap_opts = ap_mod.configure()
    if type(ap_user_opts.default_workflow) == "string" and ap_user_opts.default_workflow ~= "" then
      if type(ap_opts) == "table" and ap_opts.default_workflow ~= ap_user_opts.default_workflow then
        check_status.workflows = "FAIL"
        error(("agent_powers.default_workflow did not land (expected %s, got %s)"):format(
          tostring(ap_user_opts.default_workflow),
          tostring(ap_opts.default_workflow)
        ))
      end
      local wf_found = false
      local wf_names = {}
      for _, wf in ipairs(ap_mod.workflows()) do
        wf_names[#wf_names + 1] = wf.name
        if wf.name == ap_user_opts.default_workflow then
          wf_found = true
          break
        end
      end
      if not wf_found then
        check_status.workflows = "FAIL"
        error(("invalid default_workflow in lua/user/config.lua: unknown workflow '%s' (available: %s)"):format(
          tostring(ap_user_opts.default_workflow),
          table.concat(wf_names, ", ")
        ))
      end
    end
    if ap_user_opts.mode ~= nil and ap_user_opts.mode ~= "preset" and ap_user_opts.mode ~= "simple" then
      check_status.workflows = "FAIL"
      error("invalid agent_powers.mode in lua/user/config.lua (expected 'preset' or 'simple'): " .. tostring(ap_user_opts.mode))
    end
    local ap_profiles = type(ap_mod.profiles) == "function" and ap_mod.profiles() or nil
    if ap_user_opts.profile ~= nil and type(ap_profiles) == "table" and not ap_profiles[ap_user_opts.profile] then
      check_status.workflows = "FAIL"
      error("invalid agent_powers.profile in lua/user/config.lua: " .. tostring(ap_user_opts.profile))
    end
    if ap_user_opts.audit_storage ~= nil and ap_user_opts.audit_storage ~= "state" and ap_user_opts.audit_storage ~= "project" then
      check_status.workflows = "FAIL"
      error("invalid agent_powers.audit_storage in lua/user/config.lua (expected 'state' or 'project'): " .. tostring(ap_user_opts.audit_storage))
    end
    if type(ap_user_opts.watch) == "table" and ap_user_opts.watch.policy ~= nil
      and ap_user_opts.watch.policy ~= "auto" and ap_user_opts.watch.policy ~= "allow_all"
    then
      check_status.workflows = "FAIL"
      error("invalid agent_powers.watch.policy in lua/user/config.lua (expected 'auto' or 'allow_all'): " .. tostring(ap_user_opts.watch.policy))
    end
    if type(ap_mod.validate_user_workflows) == "function" then
      local wf_report = ap_mod.validate_user_workflows(udir .. "/workflows")
      if type(wf_report) == "table" and type(wf_report.errors) == "table" and #wf_report.errors > 0 then
        check_status.workflows = "FAIL"
        error("invalid user workflow(s) under lua/user/workflows/:\n" .. table.concat(wf_report.errors, "\n"))
      end
    end
  else
    check_status.workflows = "SKIPPED"
    skipped_reasons[#skipped_reasons + 1] = "agent-powers.nvim unavailable for workflow schema validation"
  end

  -- 5. Read-only dirty-tree warning for sibling plugin repos (active customize session or AVIM_VERIFY_STRICT=1 only)
  if vim.env.AVIM_VERIFY_CHECK_SIBLINGS == "1" or vim.env.AVIM_VERIFY_STRICT == "1" then
    local git_exe = platform.resolve_executable("git")
    local parent_dir = vim.fs.dirname(root)
    if git_exe and parent_dir and parent_dir ~= "" then
      for _, sib in ipairs({ "agent-buffer.nvim", "agent-powers.nvim" }) do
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
end)

vim.fn.delete(tmp_state, "rf")

print("AVIM_CHECK_USER_SYNTAX=" .. check_status.user_syntax)
print("AVIM_CHECK_STARTUP=" .. check_status.startup)
print("AVIM_CHECK_CORE_PLUGINS=" .. check_status.core_plugins)
print("AVIM_CHECK_WORKFLOWS=" .. check_status.workflows)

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

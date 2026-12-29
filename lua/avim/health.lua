-- :checkhealth avim
-- Strictly read-only: checks package.loaded and avim.is_enabled() without side-effect require() calls.

local platform = require("avim.core.platform")
local project = require("avim.core.project")

local M = {}

local function module_path_map(avim)
  local map = {}
  if avim and type(avim.MODULE_SPECS) == "table" then
    for _, spec in ipairs(avim.MODULE_SPECS) do
      map[spec.name] = spec.mod
    end
  end
  return map
end

function M.check()
  local health = vim.health
  local avim = package.loaded["avim"]
  local mod_paths = module_path_map(avim)
  local function enabled(mod_name)
    if avim and type(avim.is_enabled) == "function" then
      return avim.is_enabled(mod_name)
    end
    return package.loaded[mod_paths[mod_name] or ("avim." .. mod_name)] ~= nil
  end

  health.start("aVim Environment")
  if vim.fn.has("nvim-0.13") == 1 then
    health.ok("Neovim " .. tostring(vim.version()) .. " (>= 0.13)")
  else
    health.warn("Neovim " .. tostring(vim.version()) .. " (< 0.13; native filewatcher autoread requires 0.13+)")
  end

  if vim.o.autoread then
    health.ok("'autoread' is enabled")
  else
    health.warn("'autoread' is disabled; external agent edits will not reload automatically")
  end

  local appname = vim.env.NVIM_APPNAME or "nvim"
  if appname ~= "nvim" then
    health.ok("NVIM_APPNAME=" .. appname .. " (isolated coexistence mode)")
  else
    health.info("NVIM_APPNAME=nvim (set NVIM_APPNAME=aVim or use bin/avim for side-by-side coexistence)")
  end
  health.info("config: " .. platform.normalize(vim.fn.stdpath("config")))
  health.info("data:   " .. platform.normalize(vim.fn.stdpath("data")))
  health.info("state:  " .. platform.state_dir_path())

  if avim and avim.user_load_error then
    health.error("lua/user/ (config.lua / init.lua) failed to load: " .. tostring(avim.user_load_error))
  end
  if avim and type(avim.module_errors) == "table" then
    local mod_names = {}
    for mname, _ in pairs(avim.module_errors) do
      mod_names[#mod_names + 1] = mname
    end
    table.sort(mod_names)
    for _, mname in ipairs(mod_names) do
      health.error(("module/core '%s' failed to initialize: %s"):format(mname, tostring(avim.module_errors[mname])))
    end
  end

  health.start("Core Runtime & Tools")
  local git_exe = platform.resolve_executable("git")
  if git_exe then
    health.ok("git: " .. git_exe)
  else
    health.error("git not found on PATH")
  end

  if package.loaded["lazy"] then
    health.ok("lazy.nvim loaded")
  else
    health.warn("lazy.nvim not loaded (offline fallback mode)")
  end

  local ab = package.loaded["agent-buffer"]
  if ab and type(ab.list) == "function" then
    local running = 0
    for _, item in ipairs(ab.list()) do
      if item.status == "running" then
        running = running + 1
      end
    end
    health.ok(("agent-buffer.nvim loaded (%d running agent(s))"):format(running))
  else
    health.error("agent-buffer.nvim is not loaded")
  end

  if package.loaded["agent-powers"] then
    health.ok("agent-powers.nvim loaded")
  else
    health.info("agent-powers.nvim not loaded")
  end

  if package.loaded["plugin-creator"] then
    local pc = package.loaded["plugin-creator"]
    local count = (type(pc.list) == "function") and #pc.list() or 0
    health.ok(("plugin-creator.nvim loaded (%d local plugin(s))"):format(count))
  else
    health.info("plugin-creator.nvim not loaded")
  end

  health.info(
    ("Built-in Infra: nvim-tree=%s, mini.pick=%s, gitsigns=%s"):format(
      package.loaded["nvim-tree"] and "loaded" or "lazy/fallback",
      package.loaded["mini.pick"] and "loaded" or "lazy/fallback",
      package.loaded["gitsigns"] and "loaded" or "lazy"
    )
  )

  if enabled("diagnostics") then
    local diag_mod = package.loaded["avim.review.diagnostics"]
    if diag_mod and type(diag_mod.is_lsp_enabled) == "function" and not diag_mod.is_lsp_enabled() then
      health.info("Built-in read-only LSP disabled via modules.diagnostics = { lsp = false }")
    elseif diag_mod and type(diag_mod.enabled_servers) == "function" then
      local srvs = diag_mod.enabled_servers()
      if #srvs > 0 then
        health.ok("Read-only LSP enabled: " .. table.concat(srvs, ", "))
      else
        health.info("No built-in LSP server binaries detected on PATH (install e.g. lua-language-server / basedpyright / gopls)")
      end
    end
  else
    health.info("diagnostics module disabled")
  end

  health.start("CLI Agents")
  local cli_list = (ab and type(ab.profiles) == "function") and ab.profiles() or {}
  local has_runtime_resolver = ab ~= nil and type(ab.runnable_profiles) == "function"
  local runnable_set = {}
  if has_runtime_resolver then
    local runnable = ab.runnable_profiles() or {}
    for _, rname in ipairs(runnable) do
      runnable_set[rname] = true
    end
  end
  local found_any = false
  for _, name in ipairs(cli_list) do
    local prof = (ab and type(ab.profile) == "function") and ab.profile(name) or nil
    local cmd_bin = (type(prof) == "table" and type(prof.cmd) == "table" and type(prof.cmd[1]) == "string")
        and prof.cmd[1]
      or name
    local exe = platform.resolve_executable(cmd_bin)
    local is_runnable = has_runtime_resolver and (runnable_set[name] == true) or (exe ~= nil)
    if is_runnable then
      found_any = true
      health.ok(exe and (name .. ": " .. exe) or (name .. ": runnable (" .. cmd_bin .. ")"))
    else
      health.info(name .. ": not found (" .. cmd_bin .. ")")
    end
  end
  if #cli_list == 0 then
    health.info("No CLI Agent profiles loaded from agent-buffer.nvim")
  elseif not found_any then
    health.warn("No configured CLI Agent executables found on PATH (" .. table.concat(cli_list, "/") .. ")")
  end

  health.start("Workspace, Verification & Configs")
  local ws = enabled("workspace") and project.workspace() or nil
  local root = ws and ws.root() or platform.normalize(vim.fn.getcwd())
  health.info("project root: " .. root)
  if ws then
    health.info("spec.md: " .. (vim.fn.filereadable(ws.spec_file(root)) == 1 and "present" or "not present"))
    health.info("uat.md:  " .. (vim.fn.filereadable(ws.uat_file(root)) == 1 and "present" or "not present"))
    health.info("recent projects recorded: " .. tostring(#ws.recent_projects()))
  else
    health.info("workspace module disabled")
  end

  if enabled("test") then
    local test_mod = package.loaded["avim.test"]
    if test_mod and type(test_mod.detect_command) == "function" then
      local detected = test_mod.detect_command(root)
      if detected then
        health.ok("Detected test command: " .. table.concat(detected, " "))
      else
        health.info("No default test runner auto-detected in " .. root .. " (:AVimTest will prompt)")
      end
    end
  else
    health.info("test module disabled")
  end

  local function extra_status(extra_name, mod_name)
    if package.loaded[mod_name] then
      return "loaded"
    end
    if avim and type(avim.is_extra_enabled) == "function" then
      if avim.is_extra_enabled(extra_name) then
        return "enabled (lazy)"
      end
      return extra_name == "which-key" and "disabled" or "opt-in"
    end
    return "opt-in"
  end

  health.info(
    ("Extras: neotest=%s, dap=%s, which-key=%s"):format(
      extra_status("test", "neotest"),
      extra_status("debug", "dap"),
      extra_status("which-key", "which-key")
    )
  )

  if enabled("customize") then
    local cust_mod = package.loaded["avim.customize"]
    if cust_mod then
      local ufiles = cust_mod.user_lua_files()
      if #ufiles == 0 then
        health.info("lua/user/ has no personal overrides yet (run :AVimCustomize to configure with AI)")
      else
        local syn_ok, syn_errs = cust_mod.check_user_syntax()
        if syn_ok then
          health.ok(("lua/user/ syntax OK (%d file(s))"):format(#ufiles))
        else
          health.error(("lua/user/ has %d Lua syntax error(s) — run :AVimCustomizeVerify or :AVimCustomizeRollback"):format(#syn_errs))
        end
      end
    end
  else
    health.info("customize module disabled")
  end

  if enabled("agent_config") then
    local agent_cfg = package.loaded["avim.agent_config"]
    local found_cfg = 0
    if agent_cfg then
      for _, cfg in ipairs(agent_cfg.discover(root)) do
        if cfg.exists then
          found_cfg = found_cfg + 1
          health.ok(("[%s] %s (%s)"):format(cfg.scope, cfg.label, cfg.path))
        end
      end
    end
    if found_cfg == 0 then
      health.info("No CLI Agent config files detected yet")
    end
  else
    health.info("agent_config module disabled")
  end
end

return M

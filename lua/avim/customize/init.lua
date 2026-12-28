-- AI-driven self-configuration for aVim (:AVimCustomize).
-- Delegates backup/rollback to `avim.customize.backup` and core integrity to `avim.customize.baseline`.

local backup = require("avim.customize.backup")
local baseline_mod = require("avim.customize.baseline")
local fs = require("avim.core.fs")
local job = require("avim.core.job")
local platform = require("avim.core.platform")

local M = {}

local active_sessions = {} -- bufnr -> true (survives buffer wipeout!)
local customize_wired = false

---Resolve the config root being protected (supports test override via vim.g.avim_config_root).
---@return string
function M.config_root()
  local override = vim.g.avim_config_root
  if type(override) == "string" and override ~= "" then
    return platform.normalize(override)
  end
  return platform.config_root()
end

---Resolve the isolated user customization directory.
---@return string
function M.user_dir()
  return platform.user_dir(M.config_root())
end

-- Public backup & baseline API delegates (explicit wrappers for zero-magic readability and LSP go-to-definition)
function M.backups_root(...) return backup.backups_root(M.user_dir(), ...) end
function M.user_lua_files(...) return backup.user_lua_files(M.user_dir(), ...) end
function M.ensure_user_layer(...) return backup.ensure_user_layer(M.user_dir(), ...) end
function M.backup_user_layer(...) return backup.backup_user_layer(M.user_dir(), ...) end
function M.restore_latest_backup(...) return backup.restore_latest_backup(M.user_dir(), ...) end

function M.load_core_baseline(root, ...) return baseline_mod.load_core_baseline(root or M.config_root(), ...) end
function M.end_core_session(root, ...) return baseline_mod.end_core_session(root or M.config_root(), ...) end
function M.snapshot_core_baseline(root, ...) return baseline_mod.snapshot_core_baseline(root or M.config_root(), ...) end
function M.check_core_integrity(root, ...) return baseline_mod.check_core_integrity(root or M.config_root(), ...) end
function M.restore_core_baseline(root, ...) return baseline_mod.restore_core_baseline(root or M.config_root(), ...) end

---Fast synchronous Lua syntax check across all .lua files in lua/user/.
---@return boolean ok, { file: string, err: string }[] errors
function M.check_user_syntax()
  local errors = {}
  for _, file in ipairs(M.user_lua_files()) do
    local fn, err = loadfile(file)
    if not fn then
      errors[#errors + 1] = { file = file, err = tostring(err) }
    end
  end
  return #errors == 0, errors
end

---Validate protected core files before a headless verification run.
---@param root string
---@param opts { auto_restore_core?: boolean }
---@param on_done? fun(ok: boolean, detail: string)
---@return boolean proceed, string[]|nil core_warn_paths
local function check_core_before_verify(root, opts, on_done)
  local core_ok, violations, _, enforce, core_check_err = M.check_core_integrity(root)
  if core_check_err then
    vim.notify(
      "aVim customize: core integrity could not be verified (git error: " .. tostring(core_check_err) .. ")",
      vim.log.levels.WARN
    )
    return true, { "git status failed: " .. tostring(core_check_err) }
  end
  if core_ok then
    return true, nil
  end

  local paths = {}
  for _, v in ipairs(violations) do
    paths[#paths + 1] = ("%s (%s)"):format(v.path, v.kind)
  end
  if not enforce then
    local diff_stat = baseline_mod.git_diff_stat(root)
    local msg = "aVim customize: core files changed (warn-only, not auto-restored): " .. table.concat(paths, ", ")
    if diff_stat then
      msg = msg .. "\n" .. diff_stat
    end
    vim.notify(msg, vim.log.levels.WARN)
    return true, paths
  end

  if opts.auto_restore_core ~= false then
    local _, restore_err, remaining, recovery_dir = M.restore_core_baseline(root)
    local detail
    if restore_err or (type(remaining) == "table" and #remaining > 0) then
      local rem_paths = {}
      for _, rv in ipairs(remaining or {}) do
        rem_paths[#rem_paths + 1] = ("%s (%s)"):format(rv.path, rv.kind)
      end
      detail = "Protected core file violation detected, but automatic git restore failed for: "
        .. (#rem_paths > 0 and table.concat(rem_paths, ", ") or table.concat(paths, ", "))
    else
      detail = "Protected core file violation detected and restored via git: " .. table.concat(paths, ", ")
        .. (recovery_dir and (" (recovery patch saved at " .. recovery_dir .. ")") or "")
    end
    vim.notify("aVim customize verify FAILED: " .. detail, vim.log.levels.ERROR)
    if on_done then on_done(false, detail) end
    return false, nil
  end

  local diff_stat = baseline_mod.git_diff_stat(root)
  local detail = "Protected core files differ from HEAD: "
    .. table.concat(paths, ", ")
    .. (diff_stat and ("\n" .. diff_stat) or "")
    .. " (run :AVimCustomizeRestore! to revert via git)"
  vim.notify("aVim customize verify FAILED: " .. detail, vim.log.levels.ERROR)
  if on_done then on_done(false, detail) end
  return false, nil
end

---Run isolated headless Neovim verification with timeout protection.
---@param on_done? fun(ok: boolean, detail: string)
---@param opts? { timeout_ms?: integer, auto_restore_core?: boolean }
function M.verify_headless(on_done, opts)
  opts = opts or {}
  local root = M.config_root()

  local proceed, core_warn_paths = check_core_before_verify(root, opts, on_done)
  if not proceed then
    return
  end

  local syn_ok, syn_errs = M.check_user_syntax()
  if not syn_ok then
    local msgs = {}
    for _, e in ipairs(syn_errs) do
      msgs[#msgs + 1] = e.file .. ": " .. e.err
    end
    local detail = "Lua syntax error(s):\n" .. table.concat(msgs, "\n")
    vim.notify("aVim customize verify FAILED:\n" .. detail, vim.log.levels.ERROR)
    if on_done then on_done(false, detail) end
    return
  end

  local udir = M.user_dir()
  local verifier = root .. "/scripts/verify-user.lua"
  if vim.fn.filereadable(verifier) == 0 then
    verifier = platform.config_root() .. "/scripts/verify-user.lua"
  end
  local base = M.load_core_baseline(root)
  if vim.fn.filereadable(verifier) == 0 then
    local detail = "verification script not found: " .. verifier
    vim.notify("aVim customize verify FAILED: " .. detail, vim.log.levels.ERROR)
    if on_done then on_done(false, detail) end
    return
  end

  local tmp_xdg = platform.normalize(vim.fn.tempname())
  for _, sub in ipairs({ "data", "state", "cache", "config" }) do
    vim.fn.mkdir(tmp_xdg .. "/" .. sub, "p")
  end

  local total_local_steps = 0
  local local_dir = udir .. "/local"
  for _, name in ipairs(fs.list_local_plugin_dirs(udir)) do
    local tfiles = vim.fn.glob(local_dir .. "/" .. name .. "/tests/*.lua", false, true)
    total_local_steps = total_local_steps + 1 + #tfiles
  end
  local timeout_ms = opts.timeout_ms or (10000 + total_local_steps * 9000)

  local ok_sys, sys_err = pcall(
    vim.system,
    { vim.v.progpath, "--headless", "-u", "NONE", "-l", verifier },
    {
      text = true,
      timeout = timeout_ms,
      env = {
        NVIM_APPNAME = "avim-verify",
        XDG_DATA_HOME = tmp_xdg .. "/data",
        XDG_STATE_HOME = tmp_xdg .. "/state",
        XDG_CACHE_HOME = tmp_xdg .. "/cache",
        XDG_CONFIG_HOME = tmp_xdg .. "/config",
        AVIM_VERIFY_ROOT = root,
        AVIM_VERIFY_USER_DIR = udir,
        AVIM_VERIFY_LAZY_ROOT = platform.normalize(vim.fn.stdpath("data") .. "/lazy"),
        AVIM_VERIFY_LOCAL_TIMEOUT = "8000",
        AVIM_VERIFY_CHECK_SIBLINGS = (base and base.active_session == true) and "1" or "0",
      },
    },
    function(res)
      local out = ((res.stdout or "") .. "\n" .. (res.stderr or "")):gsub("\r\n", "\n")
      local timed_out = res.code == 124 or res.signal == 9 or res.signal == 15
      local full_ok = out:find("AVIM_FULL_VERIFY_OK", 1, true) ~= nil or out:find("AVIM_USER_VERIFY_OK", 1, true) ~= nil
      local static_ok = out:find("AVIM_STATIC_VERIFY_OK", 1, true) ~= nil
      local passed = (not timed_out) and res.code == 0 and (full_ok or static_ok)
      vim.schedule(function()
        pcall(vim.fn.delete, tmp_xdg, "rf")
        if passed and static_ok and not full_ok then
          vim.notify(
            "aVim customize verify STATIC-ONLY (Lua syntax & bare core passed, but core plugin/workflow checks were SKIPPED — launch aVim once to bootstrap plugins, then re-run :AVimCustomizeVerify)",
            vim.log.levels.WARN
          )
        elseif passed and core_warn_paths then
          vim.notify(
            ("aVim customize verify PASSED WITH WARNINGS (lua/user/ clean; core integrity warn-only with %d uncommitted change(s): %s)"):format(
              #core_warn_paths,
              table.concat(core_warn_paths, ", ")
            ),
            vim.log.levels.WARN
          )
        elseif passed then
          vim.notify("aVim customize verify PASSED (full: core intact, specs/workflows valid, startup clean)", vim.log.levels.INFO)
        elseif timed_out then
          local trimmed = vim.trim(out)
          local detail = ("verification timed out after %dms"):format(timeout_ms)
          if trimmed ~= "" then
            local tail = job.tail_lines(vim.split(trimmed, "\n", { plain = true }), 12)
            detail = detail .. "\nLast output:\n" .. table.concat(tail, "\n")
          end
          vim.notify("aVim customize verify FAILED: " .. detail, vim.log.levels.ERROR)
          if on_done then on_done(false, detail) end
          return
        else
          vim.notify("aVim customize verify FAILED:\n" .. vim.trim(out), vim.log.levels.ERROR)
        end
        if on_done then on_done(passed, vim.trim(out)) end
      end)
    end
  )
  if not ok_sys then
    pcall(vim.fn.delete, tmp_xdg, "rf")
    local detail = "failed to spawn headless verifier: " .. tostring(sys_err)
    vim.notify("aVim customize verify FAILED: " .. detail, vim.log.levels.ERROR)
    if on_done then on_done(false, detail) end
  end
end

---Render the bundled skills/avim-customize/SKILL.md with real paths.
---@return string
function M.render_skill()
  local root = M.config_root()
  local skill_path = root .. "/skills/avim-customize/SKILL.md"
  if vim.fn.filereadable(skill_path) == 0 then
    skill_path = platform.config_root() .. "/skills/avim-customize/SKILL.md"
  end
  if vim.fn.filereadable(skill_path) == 0 then
    return ""
  end
  local text = table.concat(vim.fn.readfile(skill_path), "\n")
  return (text:gsub("<AVIM_ROOT>", function() return root end))
end

---Build a structured, guardrail-enforcing prompt embedding the rendered built-in Skill.
---@param request string
---@return string
function M.build_prompt(request)
  local root = M.config_root()
  local udir = M.user_dir()
  local skill_text = M.render_skill()
  local parts = {
    "You are customizing the user's aVim (Neovim 0.13+) configuration.",
    ("aVim config root: `%s`"):format(root),
    ("Allowed write directory (STRICT): `%s` (`config.lua`, `init.lua`, `plugins/*.lua`, and `local/**` only)."):format(udir),
    "Protected core files (`init.lua`, `lua/avim/**`, `scripts/**`, `skills/**`, `bin/**`, `vim/**`) are checked via Git (`git status` / `git diff --stat`) and restored on clean active sessions.",
    "",
  }
  if skill_text ~= "" then
    parts[#parts + 1] = skill_text
    parts[#parts + 1] = ""
  end
  parts[#parts + 1] = "User customization request:"
  parts[#parts + 1] = (request and request ~= "")
      and request
    or "(Ask the user what they want to configure or build in aVim.)"
  return table.concat(parts, "\n")
end

---Launch an AI configuration session in aVim's config_root with persisted core baseline, backup & auto-verify.
---@param request? string
---@param opts? { profile?: string, dry_run?: boolean, on_done?: fun(ok: boolean) }
---@return boolean
function M.start(request, opts)
  opts = opts or {}

  local function launch(req)
    if opts.dry_run then
      return true
    end

    local root = M.config_root()
    local intact, violations, has_baseline = M.check_core_integrity(root)
    if has_baseline and not intact then
      local paths = {}
      for _, v in ipairs(violations) do
        paths[#paths + 1] = ("%s (%s)"):format(v.path, v.kind)
      end
      vim.notify(
        "aVim customize: core files already have local edits ("
          .. table.concat(paths, ", ")
          .. ") — running in warn-only mode so your edits are never overwritten",
        vim.log.levels.WARN
      )
    end
    M.snapshot_core_baseline(root, { active_session = true })

    M.ensure_user_layer()
    local bak = M.backup_user_layer()
    local prompt = M.build_prompt(req or "")

    local ok, ab = pcall(require, "agent-buffer")
    if not ok or type(ab.spawn) ~= "function" then
      vim.notify("aVim customize: agent-buffer.nvim with spawn() is required", vim.log.levels.ERROR)
      return false
    end

    local bufnr, err = ab.spawn(opts.profile, {
      cwd = root,
      prompt = prompt,
      submit = true,
      visible = true,
    })
    if not bufnr then
      vim.notify("aVim customize: failed to launch agent: " .. tostring(err), vim.log.levels.ERROR)
      return false
    end

    active_sessions[bufnr] = true
    vim.b[bufnr].avim_customize_session = true
    if bak then
      vim.notify("aVim customize: lua/user/ snapshot saved (auto-verifies on exit/close; :AVimCustomizeRollback to undo)", vim.log.levels.INFO)
    end
    return true
  end

  if request ~= nil then
    local res = launch(request)
    if opts.on_done then opts.on_done(res) end
    return res
  end

  vim.ui.input({ prompt = "Customize aVim with AI (describe change or plugin): " }, function(input)
    local res = false
    if input ~= nil then
      res = launch(input)
    end
    if opts.on_done then opts.on_done(res) end
  end)
  return false
end

local function trigger_post_session_verify(bufnr)
  if not bufnr or not active_sessions[bufnr] then
    return
  end
  active_sessions[bufnr] = nil
  if vim.api.nvim_buf_is_valid(bufnr) then
    vim.b[bufnr].avim_customize_session = nil
  end
  local root = M.config_root()
  M.verify_headless(function(passed)
    M.end_core_session(root)
    if not passed then
      vim.notify(
        "aVim customize gate: verification failed after Agent session ended — run :AVimCustomizeRollback to restore lua/user/",
        vim.log.levels.ERROR
      )
    end
  end, { auto_restore_core = true })
end

function M.setup()
  if not customize_wired then
    customize_wired = true
    local group = vim.api.nvim_create_augroup("avim_customize_gate", { clear = true })
    vim.api.nvim_create_autocmd("User", {
      group = group,
      pattern = "AgentBufferExit",
      callback = function(ev) trigger_post_session_verify(ev.data and ev.data.bufnr) end,
      desc = "Auto-verify core integrity and lua/user/ startup when Customize Agent exits",
    })
    vim.api.nvim_create_autocmd({ "BufWipeout", "BufDelete", "BufUnload" }, {
      group = group,
      callback = function(ev) trigger_post_session_verify(ev.buf) end,
      desc = "Auto-verify even when user wipes, deletes, or unloads Customize Agent buffer",
    })
    vim.api.nvim_create_autocmd("VimLeavePre", {
      group = group,
      callback = function()
        if next(active_sessions) ~= nil then
          local root = M.config_root()
          local ok_chk, ok_core, _, has_base, enforce = pcall(M.check_core_integrity, root)
          if ok_chk and has_base and not ok_core and enforce then
            pcall(M.restore_core_baseline, root)
          end
          M.end_core_session(root)
          active_sessions = {}
        end
      end,
      desc = "Enforce core integrity and close customize session cleanly on Neovim exit",
    })
  end

  vim.api.nvim_create_user_command("AVimCustomize", function(cmd_opts)
    M.start(cmd_opts.args ~= "" and cmd_opts.args or nil)
  end, { nargs = "?", desc = "Customize aVim or author a local plugin with an AI Agent (isolated in lua/user/)" })

  vim.api.nvim_create_user_command("AVimCustomizeVerify", function()
    M.verify_headless(nil, { auto_restore_core = false })
  end, { desc = "Verify persisted core integrity, plugin specs/config(), and isolated headless startup" })

  vim.api.nvim_create_user_command("AVimCustomizeRestore", function(cmd_opts)
    if not cmd_opts.bang then
      vim.notify("aVim customize: use :AVimCustomizeRestore! to explicitly restore protected core files from baseline", vim.log.levels.WARN)
      return
    end
    local count, reason, remaining, recovery_dir = M.restore_core_baseline(nil, { force = true })
    if reason == "non_git" or reason == "git_error" then
      return
    end
    if reason == "restore_incomplete" and type(remaining) == "table" and #remaining > 0 then
      local rem_paths = {}
      for _, rv in ipairs(remaining) do
        rem_paths[#rem_paths + 1] = ("%s (%s)"):format(rv.path, rv.kind)
      end
      vim.notify(
        ("aVim customize: restored %d protected core file(s), but failed to restore: %s"):format(count, table.concat(rem_paths, ", ")),
        vim.log.levels.ERROR
      )
    elseif count > 0 then
      local patch_hint = recovery_dir and (" (recovery patch saved at " .. recovery_dir .. ")") or ""
      vim.notify(("aVim customize: restored %d protected core file(s) from baseline%s"):format(count, patch_hint), vim.log.levels.INFO)
    else
      vim.notify("aVim customize: core files already match persisted baseline", vim.log.levels.INFO)
    end
  end, { bang = true, desc = "Explicitly restore protected core files from baseline (requires !)" })

  vim.api.nvim_create_user_command("AVimCustomizeRollback", function(cmd_opts)
    local ok, detail = M.restore_latest_backup({ undo = cmd_opts.bang })
    if ok then
      local action = cmd_opts.bang and "undid rollback from " or "restored lua/user/ from "
      vim.notify("aVim customize: " .. action .. detail, vim.log.levels.INFO)
    else
      vim.notify("aVim customize: " .. detail, vim.log.levels.WARN)
    end
  end, { bang = true, desc = "Restore lua/user/ from previous backup snapshot (! = undo last rollback)" })

  vim.api.nvim_create_user_command("AVimCustomizeEdit", function()
    local init_file = M.ensure_user_layer()
    vim.cmd.edit(vim.fn.fnameescape(init_file))
  end, { desc = "Open lua/user/init.lua directly in a native buffer" })

  local actions = require("avim.core.actions")
  actions.map("n", "<leader>aU", "<cmd>AVimCustomize<cr>", { group = "Settings", module = "customize", desc = "aVim: customize config/plugins with AI", label = "Customize aVim config/plugins with AI", cmd = "AVimCustomize" })
  actions.register_many({
    { group = "Settings", module = "customize", key = ":AVimCustomizeVerify", label = "Verify lua/user/ syntax & headless load", cmd = "AVimCustomizeVerify" },
    { group = "Settings", module = "customize", key = ":AVimCustomizeRollback", label = "Restore previous lua/user/ backup (! = undo)", cmd = "AVimCustomizeRollback" },
    { group = "Settings", module = "customize", key = ":AVimCustomizeEdit", label = "Open lua/user/init.lua for manual edits", cmd = "AVimCustomizeEdit" },
    { group = "Settings", module = "customize", key = ":AVimCustomizeRestore!", label = "Restore protected core files via git", cmd = "AVimCustomizeRestore!" },
  })
end

return M

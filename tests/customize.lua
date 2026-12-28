-- Headless test for aVim AI Self-Configuration (:AVimCustomize).
-- Covers dry_run safety, cross-process core integrity detection & restoration,
-- isolated XDG plugin spec & config() verification, buffer wipeout auto-verify,
-- recursive backup/rollback with retention, and lua/user/config.lua overrides.
-- Run: nvim --headless -u NONE -l aVim/tests/customize.lua

local function assert_eq(actual, expected, label)
  if actual ~= expected then
    error(("FAIL [%s]: expected %s, got %s"):format(label, vim.inspect(expected), vim.inspect(actual)))
  end
end

local function assert_true(cond, label)
  if not cond then
    error("FAIL [" .. label .. "]: expected truthy value")
  end
end

local script = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p"):gsub("\\", "/")
local avim_root = script:match("^(.*)/tests/customize%.lua$")
assert_true(avim_root ~= nil, "resolve aVim root")

local tmp_state = vim.fn.tempname()
local tmp_user = vim.fn.tempname()
local tmp_core = vim.fn.tempname()
vim.g.avim_state_dir = tmp_state
vim.g.avim_user_dir = tmp_user
vim.go.loadplugins = true
vim.g.avim_no_bootstrap = true
vim.opt.rtp:prepend(avim_root)

local ok_test, test_err = pcall(function()
  require("avim").setup()
  local cust = require("avim.customize")

  -- 1. dry_run has ZERO filesystem side effects
  assert_eq(cust.start("test dry run", { dry_run = true }), true, "dry_run returns true")
  assert_eq(vim.fn.isdirectory(tmp_user), 0, "dry_run did not create lua/user/")

  -- 2. Built-in SKILL.md rendered with real scripts/verify-user.lua path (zero placeholders)
  local prompt = cust.build_prompt("Switch theme to habamax")
  assert_true(prompt:find("Switch theme to habamax", 1, true) ~= nil, "prompt includes user request")
  assert_true(prompt:find("<AVIM_ROOT>", 1, true) == nil, "prompt rendered all <AVIM_ROOT> placeholders")
  assert_true(prompt:find("verify-user.lua", 1, true) ~= nil, "prompt references -l verify-user.lua")

  -- 3. Real start() + wiping the customize session buffer still triggers post-session verify
  local ab = require("agent-buffer")
  local orig_spawn = ab.spawn
  local spawn_rec = nil
  ab.spawn = function(prof, opts)
    local b = vim.api.nvim_create_buf(false, true)
    spawn_rec = { profile = prof, opts = opts, bufnr = b }
    return b, nil
  end

  local wipe_verify_called = false
  local orig_verify = cust.verify_headless
  cust.verify_headless = function(cb, opts)
    wipe_verify_called = true
    if cb then cb(true, "mocked") end
  end

  assert_eq(cust.start("Add keymap"), true, "start() succeeded")
  assert_true(spawn_rec ~= nil, "ab.spawn was invoked")
  assert_eq(spawn_rec.opts.cwd, cust.config_root(), "spawn cwd is aVim config root")
  vim.api.nvim_buf_delete(spawn_rec.bufnr, { force = true })
  assert_eq(wipe_verify_called, true, "wiping customize buffer triggers post-session verify gate")

  cust.verify_headless = orig_verify
  ab.spawn = orig_spawn

  -- 4. Full recursive backup & rollback preserves non-Lua files + multi-step & undoable rollback
  local init_path = cust.ensure_user_layer()
  vim.fn.writefile({ 'vim.g.avim_custom_ok = "v1"' }, init_path)
  vim.fn.writefile({ "important user note" }, tmp_user .. "/note.txt")
  local bdir1 = cust.backup_user_layer()
  assert_true(bdir1 ~= nil and vim.fn.filereadable(bdir1 .. "/note.txt") == 1, "backup includes non-Lua file")

  vim.fn.writefile({ 'vim.g.avim_custom_ok = "v2"' }, init_path)
  local bdir2 = cust.backup_user_layer()
  assert_true(bdir2 ~= nil, "second backup created")

  vim.fn.writefile({ 'vim.g.avim_custom_ok = "v3"' }, init_path)
  vim.fn.delete(tmp_user .. "/note.txt")

  -- Rollback #1: v3 -> v2
  assert_eq(cust.restore_latest_backup(), true, "rollback #1 succeeded")
  assert_eq(vim.fn.readfile(init_path)[1], 'vim.g.avim_custom_ok = "v2"', "rollback #1 restored v2")
  assert_eq(vim.fn.filereadable(tmp_user .. "/note.txt"), 1, "non-Lua note.txt preserved after rollback")
  assert_eq(vim.fn.readfile(tmp_user .. "/note.txt")[1], "important user note", "non-Lua content intact")

  -- Undo rollback (!): v2 -> v3
  assert_eq(cust.restore_latest_backup({ undo = true }), true, "undo rollback succeeded")
  assert_eq(vim.fn.readfile(init_path)[1], 'vim.g.avim_custom_ok = "v3"', "undo rollback restored v3")

  -- Multi-step rollback: v3 -> v2 -> v1
  assert_eq(cust.restore_latest_backup(), true, "step rollback #1 -> v2")
  assert_eq(vim.fn.readfile(init_path)[1], 'vim.g.avim_custom_ok = "v2"', "step #1 at v2")
  assert_eq(cust.restore_latest_backup(), true, "step rollback #2 -> v1")
  assert_eq(vim.fn.readfile(init_path)[1], 'vim.g.avim_custom_ok = "v1"', "step #2 at v1")
  vim.fn.writefile({
    'vim.g.avim_init_exec_count = (vim.g.avim_init_exec_count or 0) + 1',
    'if vim.g.avim_init_exec_count > 1 then error("init.lua executed twice!") end',
    'vim.g.avim_custom_ok = "yes"',
  }, init_path)

  -- 4b. Backup retention prunes excess regular snapshots (cap = 20)
  for _ = 1, 22 do
    cust.backup_user_layer()
  end
  local all_snaps = vim.fn.glob(tmp_state .. "/user-backups/*", false, true)
  local reg_count = 0
  for _, s in ipairs(all_snaps) do
    if not s:match("%-pre%-rollback$") then
      reg_count = reg_count + 1
    end
  end
  assert_true(reg_count <= 20, "regular backups pruned to <= 20 (got " .. tostring(reg_count) .. ")")

  -- 5. Valid Lua passes isolated XDG headless verification (confirming isolated data/state dirs)
  local v1_done, v1_ok, v1_detail = false, false, ""
  cust.verify_headless(function(ok, detail)
    v1_done, v1_ok, v1_detail = true, ok, detail
  end)
  assert_true(vim.wait(10000, function() return v1_done end, 20), "headless verify completed")
  assert_eq(v1_ok, true, "valid user config passed isolated headless verification")
  assert_true(v1_detail:find("AVIM_VERIFY_DATA=", 1, true) ~= nil, "verifier reported isolated XDG data path")
  assert_true(v1_detail:find("avim-verify", 1, true) ~= nil, "verifier ran under isolated NVIM_APPNAME=avim-verify")
  assert_true(v1_detail:find("AppData/Local/nvim-data", 1, true) == nil, "verifier did NOT touch real user nvim-data")

  -- 6. Remote community plugin spec passes offline verify, while bad spec & local config() errors fail
  local remote_spec = tmp_user .. "/plugins/tokyonight.lua"
  vim.fn.writefile({
    'return { "folke/tokyonight.nvim", config = function() require("tokyonight").setup() end }',
  }, remote_spec)
  local vr_done, vr_ok, vr_detail = false, false, ""
  cust.verify_headless(function(ok, detail) vr_done, vr_ok, vr_detail = true, ok, detail end)
  assert_true(vim.wait(10000, function() return vr_done end, 20), "remote plugin spec verify completed")
  assert_eq(vr_ok, true, "remote community plugin spec MUST pass offline verify: " .. tostring(vr_detail))
  vim.fn.delete(remote_spec)

  -- Non-idempotent local plugin config() executes STRICTLY ONCE during verify_headless (no double run)
  local once_spec = tmp_user .. "/plugins/once_only.lua"
  vim.fn.writefile({
    "return {",
    "  name = 'once_only',",
    "  config = function()",
    "    vim.g.avim_once_cfg_runs = (vim.g.avim_once_cfg_runs or 0) + 1",
    '    if vim.g.avim_once_cfg_runs > 1 then error("plugin config executed twice!") end',
    "  end,",
    "}",
  }, once_spec)
  local vo_done, vo_ok, vo_detail = false, false, ""
  cust.verify_headless(function(ok, detail) vo_done, vo_ok, vo_detail = true, ok, detail end)
  assert_true(vim.wait(10000, function() return vo_done end, 20), "single-execution plugin config verify completed")
  assert_eq(vo_ok, true, "non-idempotent plugin config() must execute exactly once: " .. tostring(vo_detail))
  vim.fn.delete(once_spec)

  local bad_spec = tmp_user .. "/plugins/bad_spec.lua"
  vim.fn.writefile({ "return 12345" }, bad_spec)
  local vb_done, vb_ok = false, true
  cust.verify_headless(function(ok) vb_done, vb_ok = true, ok end)
  assert_true(vim.wait(10000, function() return vb_done end, 20), "bad spec verify completed")
  assert_eq(vb_ok, false, "bad plugin spec (return 12345) rejected")
  vim.fn.delete(bad_spec)

  local bad_cfg = tmp_user .. "/plugins/nested/badcfg.lua"
  vim.fn.mkdir(tmp_user .. "/plugins/nested", "p")
  vim.fn.writefile({
    "return {",
    "  name = 'localplug',",
    "  config = function()",
    '    error("plugin config boom")',
    "  end,",
    "}",
  }, bad_cfg)
  local vc_done, vc_ok, vc_detail = false, true, ""
  cust.verify_headless(function(ok, detail) vc_done, vc_ok, vc_detail = true, ok, detail end)
  assert_true(vim.wait(10000, function() return vc_done end, 20), "bad config() verify completed")
  assert_eq(vc_ok, false, "nested plugin spec whose config() throws MUST fail verify_headless")
  assert_true(vc_detail:find("plugin config boom", 1, true) ~= nil, "error message surfaced")
  vim.fn.delete(tmp_user .. "/plugins/nested", "rf")

  -- 7. Lightweight Git-native core integrity: non-git stays honestly read-only; Git tracks HEAD
  -- 7a. Non-git / tarball install: honestly reports no Git baseline and never touches files
  vim.fn.mkdir(tmp_core .. "/lua/avim", "p")
  vim.fn.mkdir(tmp_core .. "/scripts", "p")
  vim.fn.writefile({ "-- original init" }, tmp_core .. "/init.lua")
  vim.fn.writefile({ "-- original core" }, tmp_core .. "/lua/avim/core.lua")
  cust.snapshot_core_baseline(tmp_core)

  vim.fn.writefile({ "-- edited in tarball" }, tmp_core .. "/init.lua")
  vim.fn.writefile({ "-- added in tarball" }, tmp_core .. "/lua/avim/new_module.lua")
  local ng_ok, ng_viols, ng_has, ng_enforce = cust.check_core_integrity(tmp_core)
  assert_eq(ng_has, false, "non-git install has no git baseline")
  assert_eq(ng_ok, true, "non-git install does not fabricate hash errors")
  assert_eq(#ng_viols, 0, "non-git install produces no false violations")
  assert_eq(ng_enforce, false, "non-git install never enforces restore")
  assert_eq(cust.restore_core_baseline(tmp_core), 0, "non-git install does not pretend to auto-restore core files")
  assert_eq(vim.fn.filereadable(tmp_core .. "/lua/avim/new_module.lua"), 1, "non-git added file never deleted")
  vim.fn.delete(tmp_core .. "/lua/avim/new_module.lua")

  -- 7c. Git installation: native `git status --porcelain` + `git diff --stat` + clean-session `git checkout` restore
  local tmp_git_core = vim.fn.tempname()
  vim.fn.mkdir(tmp_git_core .. "/lua/avim", "p")
  local function g(args)
    local cmd = { "git", "-C", tmp_git_core }
    for _, a in ipairs(args) do cmd[#cmd + 1] = a end
    local res = vim.system(cmd, { text = true }):wait()
    assert_eq(res.code, 0, "git " .. table.concat(args, " "))
  end
  g({ "init" })
  g({ "config", "user.email", "test@example.com" })
  g({ "config", "user.name", "aVim Test" })
  vim.fn.writefile({ "-- avim v1" }, tmp_git_core .. "/init.lua")
  g({ "add", "init.lua" })
  g({ "commit", "-m", "v1" })

  -- Clean active session enforces restoration of modified & added core files via git
  cust.snapshot_core_baseline(tmp_git_core, { active_session = true })
  vim.fn.writefile({ "-- AI_TAMPER" }, tmp_git_core .. "/init.lua")
  vim.fn.writefile({ "-- rogue" }, tmp_git_core .. "/lua/avim/rogue.lua")
  local t_ok, t_viols, _, t_enforce = cust.check_core_integrity(tmp_git_core)
  assert_eq(t_ok, false, "git status detects modified and added core files")
  assert_eq(#t_viols, 2, "sees both init.lua and rogue.lua")
  assert_eq(t_enforce, true, "clean active git session enforces restore")
  local dstat = require("avim.customize.baseline").git_diff_stat(tmp_git_core)
  assert_true(type(dstat) == "string" and dstat:find("init.lua", 1, true) ~= nil, "git_diff_stat reports modified core file")
  assert_eq(cust.restore_core_baseline(tmp_git_core), 2, "git restore reverts modified init.lua and removes rogue.lua")
  assert_eq(vim.fn.readfile(tmp_git_core .. "/init.lua")[1], "-- avim v1", "init.lua restored to HEAD")
  assert_eq(vim.fn.filereadable(tmp_git_core .. "/lua/avim/rogue.lua"), 0, "rogue.lua removed")

  -- Outside an active session, developer edits & git upgrades are strictly warn-only (never reverted!)
  cust.end_core_session(tmp_git_core)
  vim.fn.writefile({ "-- developer local edit" }, tmp_git_core .. "/init.lua")
  vim.fn.writefile({ "-- developer new file" }, tmp_git_core .. "/lua/avim/dev_new.lua")
  local dev_ok, dev_viols, _, dev_enforce = cust.check_core_integrity(tmp_git_core)
  assert_eq(dev_ok, false, "developer edit reported by git status")
  assert_eq(#dev_viols, 2, "sees both edited init.lua and added dev_new.lua")
  assert_eq(dev_enforce, false, "closed session is warn-only (enforce=false)")
  assert_eq(cust.restore_core_baseline(tmp_git_core), 0, "restore_core_baseline refuses to wipe developer edits")
  assert_eq(vim.fn.readfile(tmp_git_core .. "/init.lua")[1], "-- developer local edit", "developer edit preserved")
  assert_eq(vim.fn.filereadable(tmp_git_core .. "/lua/avim/dev_new.lua"), 1, "developer new file preserved")

  -- Starting a customize session on an ALREADY-dirty git repo stays warn-only so developer edits stay safe
  cust.snapshot_core_baseline(tmp_git_core, { active_session = true })
  local dirty_start_ok, _, _, dirty_start_enforce = cust.check_core_integrity(tmp_git_core)
  assert_eq(dirty_start_ok, false, "dirty-start repo reports existing core changes")
  assert_eq(dirty_start_enforce, false, "dirty-start session stays warn-only instead of wiping developer edits")
  assert_eq(cust.restore_core_baseline(tmp_git_core, { force = true }), 2, "explicit :AVimCustomizeRestore! (force=true) restores via git")
  assert_eq(vim.fn.readfile(tmp_git_core .. "/init.lua")[1], "-- avim v1", "force restore reverted init.lua to HEAD")
  vim.fn.delete(tmp_git_core, "rf")

  -- 7d. Unborn-HEAD git repo (0 commits) is always warn-only
  local tmp_unborn = vim.fn.tempname()
  vim.fn.mkdir(tmp_unborn .. "/lua/avim", "p")
  assert_eq(vim.system({ "git", "-C", tmp_unborn, "init" }, { text = true }):wait().code, 0, "git init unborn repo")
  vim.fn.writefile({ "-- unborn edit" }, tmp_unborn .. "/init.lua")
  cust.snapshot_core_baseline(tmp_unborn, { active_session = true })
  local u_ok, u_viols, u_has, u_enforce = cust.check_core_integrity(tmp_unborn)
  assert_eq(u_has, true, "unborn repo detected")
  assert_eq(u_ok, false, "unborn repo reports untracked core file")
  assert_eq(#u_viols, 1, "unborn repo sees init.lua")
  assert_eq(u_enforce, false, "unborn repo is strictly warn-only")
  assert_eq(cust.restore_core_baseline(tmp_unborn), 0, "unborn repo never deletes files")
  vim.fn.delete(tmp_unborn, "rf")

  -- 8. Standalone scripts/verify-user.lua returns non-zero exit code (1) on broken user init!
  vim.fn.writefile({ 'error("standalone boom")' }, init_path)
  local standalone = vim.system(
    { vim.v.progpath, "--headless", "-u", "NONE", "-l", avim_root .. "/scripts/verify-user.lua" },
    { text = true, env = { AVIM_VERIFY_ROOT = avim_root, AVIM_VERIFY_USER_DIR = tmp_user } }
  ):wait()
  assert_true(standalone.code ~= 0, "standalone -l verify-user.lua MUST exit non-zero on error")
  vim.fn.writefile({ 'vim.g.avim_custom_ok = "yes"' }, init_path)

  -- 9. lua/user/config.lua reaches options/modules/extras and disables unused entries cleanly
  vim.fn.writefile({
    "return {",
    "  options = { mouse = false },",
    "  modules = { review = false, dashboard = false, customize = false, statusline = false },",
    "}",
  }, tmp_user .. "/config.lua")
  vim.opt.showmode = true
  pcall(vim.keymap.del, "n", "<leader>h")
  local avim = require("avim")
  avim._reset_for_test()
  avim.setup()
  assert_eq(next(avim.module_errors), nil, "re-setup after _reset_for_test produces zero module_errors: " .. vim.inspect(avim.module_errors))
  assert_eq(vim.o.showmode, true, "disabling statusline preserves native showmode indicator")
  assert_eq(vim.o.mouse, "", "lua/user/config.lua options.mouse=false applied")
  assert_eq(avim.is_enabled("review"), false, "lua/user/config.lua modules.review=false applied")
  assert_eq(avim.is_enabled("dashboard"), false, "lua/user/config.lua modules.dashboard=false applied")
  assert_eq(avim.is_enabled("customize"), false, "lua/user/config.lua modules.customize=false applied")
  assert_eq(vim.fn.maparg("<leader>h", "n"), "", "disabled dashboard does not bind broken <leader>h")
  local hbuf, hwin = require("avim.ui.help").open()
  local htext = table.concat(vim.api.nvim_buf_get_lines(hbuf, 0, -1, false), "\n")
  vim.api.nvim_win_close(hwin, true)
  assert_true(htext:find("AVimCustomize", 1, true) == nil, "disabled customize hidden from Action Palette")
  assert_true(htext:find("AVimDashboard", 1, true) == nil and htext:find("<leader>h", 1, true) == nil, "disabled dashboard <leader>h hidden from Action Palette")

  -- 10. Malformed lua/user/config.lua field types degrade gracefully without aborting startup
  vim.g.avim_malformed_init_ran = nil
  vim.fn.writefile({ 'vim.g.avim_malformed_init_ran = true' }, tmp_user .. "/init.lua")
  vim.fn.writefile({
    "return {",
    '  lazy = "oops",',
    '  options = "invalid",',
    "  modules = 5,",
    "}",
  }, tmp_user .. "/config.lua")
  avim._reset_for_test()
  local ok_malformed = pcall(avim.setup)
  assert_eq(ok_malformed, true, "malformed config.lua types do not crash avim.setup()")
  assert_true(type(avim.user_load_error) == "string" and avim.user_load_error:find("must be a table", 1, true) ~= nil, "type error recorded in user_load_error")
  assert_eq(avim.is_enabled("dashboard"), true, "dashboard still initializes on malformed config.lua")
  assert_eq(avim.is_enabled("statusline"), true, "statusline still initializes on malformed config.lua")
  assert_eq(vim.g.avim_malformed_init_ran, true, "lua/user/init.lua still runs after malformed config.lua")

  -- 11. Declarative workflows in lua/user/config.lua arrive in agent-powers AND are validated by verify-user.lua
  vim.fn.writefile({ 'vim.g.avim_custom_ok = "yes"' }, tmp_user .. "/init.lua")
  vim.fn.writefile({
    "return {",
    "  workflows = {",
    "    frontend_refactor = {",
    '      description = "Frontend refactor",',
    "      stages = {",
    '        { name = "inspect", role = "planner", artifact = "inspect.md" },',
    '        { name = "refactor", role = "coder", artifact = "inspect.md" },',
    "      },",
    "    },",
    "  },",
    "}",
  }, tmp_user .. "/config.lua")
  avim._reset_for_test()
  avim.setup()
  -- Re-run the agent-powers plugin spec hook (lazy.nvim itself does not support re-sourcing in the same process)
  local ap_spec = require("avim.plugins.agent-powers")
  ap_spec.config(ap_spec, ap_spec.opts or {})
  local ap_cfg = require("agent-powers.config")
  local got_wf = ap_cfg.get_workflow("frontend_refactor")
  assert_true(got_wf ~= nil and #got_wf.stages == 2, "lua/user/config.lua workflows delivered to agent-powers")

  local wf_ok_res = vim.system(
    { vim.v.progpath, "--headless", "-u", "NONE", "-l", avim_root .. "/scripts/verify-user.lua" },
    { text = true, env = { AVIM_VERIFY_ROOT = avim_root, AVIM_VERIFY_USER_DIR = tmp_user } }
  ):wait()
  assert_eq(wf_ok_res.code, 0, "verify-user.lua accepts valid custom workflow: " .. tostring(wf_ok_res.stderr))

  -- Malformed custom workflow (empty stages) MUST be caught by verify-user.lua
  vim.fn.writefile({
    "return {",
    "  workflows = { broken_flow = { stages = {} } },",
    "}",
  }, tmp_user .. "/config.lua")
  local wf_bad_res = vim.system(
    { vim.v.progpath, "--headless", "-u", "NONE", "-l", avim_root .. "/scripts/verify-user.lua" },
    { text = true, env = { AVIM_VERIFY_ROOT = avim_root, AVIM_VERIFY_USER_DIR = tmp_user } }
  ):wait()
  assert_true(wf_bad_res.code ~= 0, "verify-user.lua rejects malformed custom workflow")
  assert_true((wf_bad_res.stderr or ""):find("broken_flow", 1, true) ~= nil, "verify-user.lua reports broken workflow name")

  -- 11b. lazy.nvim specs using function-valued `opts` and `enabled` are evaluated cleanly by verify-user.lua
  vim.fn.writefile({ "return {}" }, tmp_user .. "/config.lua")
  local fn_spec = tmp_user .. "/plugins/fn_opts_spec.lua"
  vim.fn.writefile({
    "return {",
    "  {",
    '    name = "fn-opts-demo",',
    "    opts = function() return { flag = true } end,",
    "    config = function(_, opts)",
    '      assert(type(opts) == "table" and opts.flag == true, "opts function must be evaluated before config()")',
    "    end,",
    "  },",
    "  {",
    '    name = "fn-disabled-demo",',
    "    enabled = function() return false end,",
    '    config = function() error("disabled spec config() must never run") end,',
    "  },",
    "}",
  }, fn_spec)
  local fn_spec_res = vim.system(
    { vim.v.progpath, "--headless", "-u", "NONE", "-l", avim_root .. "/scripts/verify-user.lua" },
    { text = true, env = { AVIM_VERIFY_ROOT = avim_root, AVIM_VERIFY_USER_DIR = tmp_user } }
  ):wait()
  vim.fn.delete(fn_spec)
  assert_eq(fn_spec_res.code, 0, "verify-user.lua evaluates function opts/enabled cleanly: " .. tostring(fn_spec_res.stderr))

  -- 11b. verify-user.lua validates spec.init() and recursive spec.dependencies (including under remote specs)
  local bad_init_spec = tmp_user .. "/plugins/bad_init.lua"
  vim.fn.writefile({
    "return {",
    '  "example/uninstalled-remote.nvim",',
    '  init = function() error("init_boom_marker") end,',
    "}",
  }, bad_init_spec)
  local bad_init_res = vim.system(
    { vim.v.progpath, "--headless", "-u", "NONE", "-l", avim_root .. "/scripts/verify-user.lua" },
    { text = true, env = { AVIM_VERIFY_ROOT = avim_root, AVIM_VERIFY_USER_DIR = tmp_user } }
  ):wait()
  vim.fn.delete(bad_init_spec)
  assert_true(bad_init_res.code ~= 0, "verify-user.lua catches throwing spec.init() even on remote specs")
  assert_true(tostring(bad_init_res.stderr):find("init_boom_marker", 1, true) ~= nil, "stderr reports spec.init() failure")

  local bad_dep_spec = tmp_user .. "/plugins/bad_dep.lua"
  vim.fn.writefile({
    "return {",
    '  "example/uninstalled-remote.nvim",',
    "  dependencies = {",
    '    "example/ok-string-dep.nvim",',
    "    {",
    '      name = "nested-bad-dep",',
    '      config = function() error("dep_boom_marker") end,',
    "    },",
    "  },",
    "}",
  }, bad_dep_spec)
  local bad_dep_res = vim.system(
    { vim.v.progpath, "--headless", "-u", "NONE", "-l", avim_root .. "/scripts/verify-user.lua" },
    { text = true, env = { AVIM_VERIFY_ROOT = avim_root, AVIM_VERIFY_USER_DIR = tmp_user } }
  ):wait()
  vim.fn.delete(bad_dep_spec)
  assert_true(bad_dep_res.code ~= 0, "verify-user.lua catches failing nested spec.dependencies")
  assert_true(tostring(bad_dep_res.stderr):find("dep_boom_marker", 1, true) ~= nil, "stderr reports nested dependency failure")

  -- 11c. gitsigns core_plugin_opts.on_attach chains with aVim's default <leader>gb without losing either
  local gs_spec_list = dofile(avim_root .. "/lua/avim/plugins/gitsigns.lua")
  local gs_spec = gs_spec_list[1]
  local user_attach_called_buf = nil
  local prev_popts = vim.g.avim_plugin_opts
  vim.g.avim_plugin_opts = {
    gitsigns = {
      on_attach = function(bufnr)
        user_attach_called_buf = bufnr
      end,
    },
  }
  local gs_resolved = gs_spec.opts(gs_spec, {})
  assert_eq(type(gs_resolved.on_attach), "function", "gitsigns opts returns chained on_attach function")
  local gs_test_buf = vim.api.nvim_create_buf(false, true)
  gs_resolved.on_attach(gs_test_buf)
  assert_eq(user_attach_called_buf, gs_test_buf, "user gitsigns on_attach callback invoked")
  vim.api.nvim_buf_delete(gs_test_buf, { force = true })
  vim.g.avim_plugin_opts = prev_popts

  -- 12. Unified verification: failing tests in lua/user/local/<plugin>/tests/*.lua fail verify-user.lua (when sibling plugin-creator is present)
  local sibling_pc = vim.fs.dirname(avim_root) .. "/plugin-creator.nvim"
  if vim.fn.isdirectory(sibling_pc) == 1 then
    vim.fn.writefile({ "return {}" }, tmp_user .. "/config.lua")
    local bad_local = tmp_user .. "/local/bad-local.nvim"
    vim.fn.mkdir(bad_local .. "/lua/bad_local", "p")
    vim.fn.mkdir(bad_local .. "/tests", "p")
    vim.fn.writefile({ "local M = {}", "function M.setup() end", "return M" }, bad_local .. "/lua/bad_local/init.lua")
    vim.fn.writefile({ 'error("local plugin test failed")' }, bad_local .. "/tests/bad_local.lua")
    local local_bad_res = vim.system(
      { vim.v.progpath, "--headless", "-u", "NONE", "-l", avim_root .. "/scripts/verify-user.lua" },
      { text = true, env = { AVIM_VERIFY_ROOT = avim_root, AVIM_VERIFY_USER_DIR = tmp_user } }
    ):wait()
    assert_true(local_bad_res.code ~= 0, "verify-user.lua delegates lua/user/local/* to plugin-creator and catches failing tests")
    vim.fn.delete(bad_local, "rf")

    -- Passing local plugin prints explicit AVIM_LOCAL_PLUGINS_VERIFIED=1 sentinel & core_plugin_opts reaches agent-powers
    vim.fn.writefile({
      "return {",
      '  core_plugin_opts = { ["agent-powers"] = { default_workflow = "audit" } },',
      "}",
    }, tmp_user .. "/config.lua")
    local good_local = tmp_user .. "/local/good-local.nvim"
    vim.fn.mkdir(good_local .. "/lua/good_local", "p")
    vim.fn.mkdir(good_local .. "/tests", "p")
    vim.fn.writefile({ "local M = {}", "function M.setup() end", "return M" }, good_local .. "/lua/good_local/init.lua")
    vim.fn.writefile({ 'print("good_local ok")' }, good_local .. "/tests/good_local.lua")
    local local_ok_res = vim.system(
      { vim.v.progpath, "--headless", "-u", "NONE", "-l", avim_root .. "/scripts/verify-user.lua" },
      { text = true, env = { AVIM_VERIFY_ROOT = avim_root, AVIM_VERIFY_USER_DIR = tmp_user } }
    ):wait()
    assert_eq(local_ok_res.code, 0, "verify-user.lua passes valid local plugin: " .. tostring(local_ok_res.stderr))
    assert_true((local_ok_res.stdout or ""):find("AVIM_VERIFY_MODE=full", 1, true) ~= nil, "full verify reports AVIM_VERIFY_MODE=full")
    assert_true((local_ok_res.stdout or ""):find("AVIM_FULL_VERIFY_OK", 1, true) ~= nil, "full verify prints AVIM_FULL_VERIFY_OK")
    assert_true((local_ok_res.stdout or ""):find("AVIM_LOCAL_PLUGINS_VERIFIED=1", 1, true) ~= nil, "verify-user.lua explicitly reports 1 verified local plugin")
    assert_true((local_ok_res.stdout or ""):find("AVIM_VERIFY_SIBLING_WARN=", 1, true) == nil, "sibling dirty warning stays silent outside active customize session")
    avim._reset_for_test()
    avim.setup()
    ap_spec.config(ap_spec, ap_spec.opts or {})
    assert_eq(require("agent-powers.config").options.default_workflow, "audit", "core_plugin_opts['agent-powers'] delivered to agent-powers")

    -- Non-sibling standalone install copy without plugin-creator on rtp reports STATIC mode honestly (never spoofs FULL OK)
    local standalone_copy = vim.fn.tempname() .. "/avim_copy"
    vim.fn.mkdir(standalone_copy, "p")
    local function copy_dir_simple(src, dst)
      vim.fn.mkdir(dst, "p")
      local uv = vim.uv or vim.loop
      local sh = uv.fs_scandir(src)
      if not sh then return end
      while true do
        local n, t = uv.fs_scandir_next(sh)
        if not n then break end
        if t == "directory" then
          copy_dir_simple(src .. "/" .. n, dst .. "/" .. n)
        elseif t == "file" then
          vim.fn.writefile(vim.fn.readfile(src .. "/" .. n, "b"), dst .. "/" .. n, "b")
        end
      end
    end
    vim.fn.writefile(vim.fn.readfile(avim_root .. "/init.lua", "b"), standalone_copy .. "/init.lua", "b")
    copy_dir_simple(avim_root .. "/lua/avim", standalone_copy .. "/lua/avim")
    copy_dir_simple(avim_root .. "/scripts", standalone_copy .. "/scripts")
    -- Standalone non-sibling install: (a) with plugin-creator in lazy root -> verified, (b) without -> static-only, (c) strict -> fails
    local fake_lazy_root = vim.fs.dirname(standalone_copy) .. "/fake_lazy"
    copy_dir_simple(sibling_pc .. "/lua", fake_lazy_root .. "/plugin-creator.nvim/lua")
    local nosib_with_lazy = vim.system(
      { vim.v.progpath, "--headless", "-u", "NONE", "-l", standalone_copy .. "/scripts/verify-user.lua" },
      { text = true, env = { AVIM_VERIFY_ROOT = standalone_copy, AVIM_VERIFY_USER_DIR = tmp_user, AVIM_VERIFY_LAZY_ROOT = fake_lazy_root } }
    ):wait()
    assert_eq(nosib_with_lazy.code, 0, "standalone install with lazy plugin-creator passes: " .. tostring(nosib_with_lazy.stderr))
    assert_true((nosib_with_lazy.stdout or ""):find("AVIM_LOCAL_PLUGINS_VERIFIED=1", 1, true) ~= nil, "standalone install verifies local plugin via lazy root")

    -- Installed non-sibling layout with ALL 3 core plugins in lazy root + custom workflow -> FULL verify passes!
    local sib_parent = vim.fs.dirname(avim_root)
    if vim.fn.isdirectory(sib_parent .. "/agent-buffer.nvim/lua") == 1 and vim.fn.isdirectory(sib_parent .. "/agent-powers.nvim/lua") == 1 then
      copy_dir_simple(sib_parent .. "/agent-buffer.nvim/lua", fake_lazy_root .. "/agent-buffer.nvim/lua")
      copy_dir_simple(sib_parent .. "/agent-powers.nvim/lua", fake_lazy_root .. "/agent-powers.nvim/lua")
      if vim.fn.isdirectory(sib_parent .. "/agent-powers.nvim/prompts") == 1 then
        copy_dir_simple(sib_parent .. "/agent-powers.nvim/prompts", fake_lazy_root .. "/agent-powers.nvim/prompts")
      end
      local full_wf_user = vim.fs.dirname(standalone_copy) .. "/wf_user"
      vim.fn.mkdir(full_wf_user, "p")
      vim.fn.writefile({
        "return {",
        "  workflows = {",
        "    installed_flow = {",
        '      description = "Installed custom workflow",',
        "      stages = {",
        '        { name = "spec", role = "main", artifact = "installed-spec.md" },',
        '        { name = "build", role = "main", artifact = "installed-spec.md" },',
        "      },",
        "    },",
        "  },",
        "}",
      }, full_wf_user .. "/config.lua")
      local nosib_full_res = vim.system(
        { vim.v.progpath, "--headless", "-u", "NONE", "-l", standalone_copy .. "/scripts/verify-user.lua" },
        { text = true, env = { AVIM_VERIFY_ROOT = standalone_copy, AVIM_VERIFY_USER_DIR = full_wf_user, AVIM_VERIFY_LAZY_ROOT = fake_lazy_root, AVIM_VERIFY_STRICT = "1" } }
      ):wait()
      local nosib_full_out = nosib_full_res.stdout or ""
      assert_eq(nosib_full_res.code, 0, "installed non-sibling layout validates custom workflow strictly: " .. tostring(nosib_full_res.stderr))
      assert_true(nosib_full_out:find("AVIM_CHECK_CORE_PLUGINS=PASS", 1, true) ~= nil, "installed layout reports core_plugins=PASS")
      assert_true(nosib_full_out:find("AVIM_CHECK_WORKFLOWS=PASS", 1, true) ~= nil, "installed layout reports workflows=PASS")
      assert_true(nosib_full_out:find("AVIM_FULL_VERIFY_OK", 1, true) ~= nil, "installed layout reports AVIM_FULL_VERIFY_OK")

      -- Manual invocation WITHOUT AVIM_VERIFY_LAZY_ROOT or NVIM_APPNAME auto-discovers <data_parent>/<appname>[-data]/lazy
      local manual_xdg_data = vim.fs.dirname(standalone_copy) .. "/manual_xdg_data"
      local is_win = vim.fn.has("win32") == 1 or vim.fn.has("win64") == 1
      local appname_dir = manual_xdg_data .. "/" .. (is_win and "avim_copy-data" or "avim_copy") .. "/lazy"
      copy_dir_simple(fake_lazy_root, appname_dir)
      local manual_res = vim.system(
        { vim.v.progpath, "--headless", "-u", "NONE", "-l", standalone_copy .. "/scripts/verify-user.lua" },
        {
          text = true,
          env = {
            XDG_DATA_HOME = manual_xdg_data,
            AVIM_VERIFY_ROOT = standalone_copy,
            AVIM_VERIFY_USER_DIR = full_wf_user,
            AVIM_VERIFY_STRICT = "1",
          },
        }
      ):wait()
      local manual_out = manual_res.stdout or ""
      assert_eq(manual_res.code, 0, "manual verify-user.lua auto-discovers isolated appname lazy root: " .. tostring(manual_res.stderr))
      assert_true(manual_out:find("AVIM_FULL_VERIFY_OK", 1, true) ~= nil, "manual verify-user.lua reaches AVIM_FULL_VERIFY_OK without env override")
    end

    local empty_lazy = vim.fs.dirname(standalone_copy) .. "/empty_lazy"
    vim.fn.mkdir(empty_lazy, "p")
    local nosib_res = vim.system(
      { vim.v.progpath, "--headless", "-u", "NONE", "-l", standalone_copy .. "/scripts/verify-user.lua" },
      { text = true, env = { AVIM_VERIFY_ROOT = standalone_copy, AVIM_VERIFY_USER_DIR = tmp_user, AVIM_VERIFY_LAZY_ROOT = empty_lazy } }
    ):wait()
    local nosib_out = nosib_res.stdout or ""
    assert_eq(nosib_res.code, 0, "standalone non-sibling Day-0 install passes static verify: " .. tostring(nosib_res.stderr))
    assert_true(nosib_out:find("AVIM_LOCAL_PLUGINS_SKIPPED=1", 1, true) ~= nil, "Day-0 logs skipped local plugin count")
    assert_true(nosib_out:find("AVIM_CHECK_CORE_PLUGINS=SKIPPED", 1, true) ~= nil, "Day-0 reports AVIM_CHECK_CORE_PLUGINS=SKIPPED")
    assert_true(nosib_out:find("AVIM_STATIC_VERIFY_OK", 1, true) ~= nil, "Day-0 reports AVIM_STATIC_VERIFY_OK")
    assert_true(nosib_out:find("AVIM_FULL_VERIFY_OK", 1, true) == nil, "Day-0 MUST NOT claim AVIM_FULL_VERIFY_OK when checks were skipped")
    assert_true(nosib_out:find("AVIM_USER_VERIFY_OK", 1, true) == nil, "Day-0 MUST NOT print AVIM_USER_VERIFY_OK when checks were skipped")

    local strict_res = vim.system(
      { vim.v.progpath, "--headless", "-u", "NONE", "-l", standalone_copy .. "/scripts/verify-user.lua" },
      { text = true, env = { AVIM_VERIFY_ROOT = standalone_copy, AVIM_VERIFY_USER_DIR = tmp_user, AVIM_VERIFY_LAZY_ROOT = empty_lazy, AVIM_VERIFY_STRICT = "1" } }
    ):wait()
    assert_true(strict_res.code ~= 0, "AVIM_VERIFY_STRICT=1 fails loudly when any check is SKIPPED")
    vim.fn.delete(vim.fs.dirname(standalone_copy), "rf")
    vim.fn.delete(good_local, "rf")
  end

  -- 13. Empty/corrupted backup snapshot refuses rollback instead of wiping lua/user/
  local empty_snap = cust.backups_root() .. "/99999999-999999-9999999999-000000-9999"
  vim.fn.mkdir(empty_snap, "p")
  vim.fn.writefile({ 'vim.g.avim_preserve_me = true' }, tmp_user .. "/init.lua")
  local ok_empty_rb, empty_rb_msg = cust.restore_latest_backup()
  assert_eq(ok_empty_rb, false, "empty backup snapshot refuses rollback")
  assert_true(tostring(empty_rb_msg):find("empty", 1, true) ~= nil, "explains empty snapshot refusal")
  assert_eq(vim.fn.readfile(tmp_user .. "/init.lua")[1], 'vim.g.avim_preserve_me = true', "lua/user/init.lua preserved when snapshot is empty")
  vim.fn.delete(empty_snap, "rf")

  -- 14. Warn-only verification reports PASSED WITH WARNINGS + git diff --stat without claiming "core intact"
  local tmp_vcore = vim.fn.tempname()
  vim.fn.mkdir(tmp_vcore .. "/scripts", "p")
  local function gv(args)
    local cmd = { "git", "-C", tmp_vcore }
    for _, a in ipairs(args) do cmd[#cmd + 1] = a end
    local res = vim.system(cmd, { text = true }):wait()
    assert_eq(res.code, 0, "git " .. table.concat(args, " "))
  end
  gv({ "init" })
  gv({ "config", "user.email", "test@example.com" })
  gv({ "config", "user.name", "aVim Test" })
  vim.fn.writefile({ "-- clean init" }, tmp_vcore .. "/init.lua")
  vim.fn.writefile({ 'print("AVIM_FULL_VERIFY_OK")', "os.exit(0)" }, tmp_vcore .. "/scripts/verify-user.lua")
  gv({ "add", "." })
  gv({ "commit", "-m", "v1" })

  vim.fn.writefile({ "-- developer warn-only edit" }, tmp_vcore .. "/init.lua")
  vim.g.avim_config_root = tmp_vcore
  local captured_msgs = {}
  local orig_notify = vim.notify
  vim.notify = function(msg) captured_msgs[#captured_msgs + 1] = tostring(msg) end
  local w_done, w_ok = false, nil
  cust.verify_headless(function(ok_res)
    w_ok, w_done = ok_res, true
  end)
  vim.wait(10000, function() return w_done end, 20)
  vim.notify = orig_notify
  vim.g.avim_config_root = nil
  vim.fn.delete(tmp_vcore, "rf")
  assert_eq(w_ok, true, "warn-only verification passes when user layer is valid")
  local joined_msgs = table.concat(captured_msgs, "\n")
  assert_true(joined_msgs:find("PASSED WITH WARNINGS", 1, true) ~= nil, "warn-only verification notifies PASSED WITH WARNINGS")
  assert_true(joined_msgs:find("init.lua", 1, true) ~= nil, "warn-only verification surfaces modified core file / git diff --stat")
  assert_true(joined_msgs:find("core intact", 1, true) == nil, "warn-only verification never claims core intact")

  -- 15. Staged added & renamed core files are fully restored (clean git index) and tarball :AVimCustomizeRestore! stays honest
  local tmp_staged = vim.fn.tempname()
  vim.fn.mkdir(tmp_staged .. "/lua/avim", "p")
  local function gs(args)
    local cmd = { "git", "-C", tmp_staged }
    for _, a in ipairs(args) do cmd[#cmd + 1] = a end
    assert_eq(vim.system(cmd, { text = true }):wait().code, 0, "git " .. table.concat(args, " "))
  end
  gs({ "init" })
  gs({ "config", "user.email", "test@example.com" })
  gs({ "config", "user.name", "aVim Test" })
  vim.fn.writefile({ "-- orig" }, tmp_staged .. "/lua/avim/orig.lua")
  gs({ "add", "." })
  gs({ "commit", "-m", "init" })

  cust.snapshot_core_baseline(tmp_staged, { active_session = true })
  vim.fn.writefile({ "-- rogue" }, tmp_staged .. "/lua/avim/rogue.lua")
  gs({ "add", "lua/avim/rogue.lua" })
  gs({ "mv", "lua/avim/orig.lua", "lua/avim/moved.lua" })
  local restored_cnt = cust.restore_core_baseline(tmp_staged)
  assert_true(restored_cnt >= 2, "restored staged added + renamed core files")
  local ok_after_staged, viols_after_staged = cust.check_core_integrity(tmp_staged)
  assert_eq(ok_after_staged, true, "core integrity clean after restoring staged added/renamed files: " .. vim.inspect(viols_after_staged))
  assert_eq(vim.fn.filereadable(tmp_staged .. "/lua/avim/orig.lua"), 1, "renamed original core file restored")
  assert_eq(vim.fn.filereadable(tmp_staged .. "/lua/avim/moved.lua"), 0, "rename destination removed")
  assert_eq(vim.fn.filereadable(tmp_staged .. "/lua/avim/rogue.lua"), 0, "staged added rogue file removed")
  vim.fn.delete(tmp_staged, "rf")

  -- Non-git tarball :AVimCustomizeRestore! warns cleanly without contradicting itself
  local tmp_tar = vim.fn.tempname()
  vim.fn.mkdir(tmp_tar .. "/lua/avim", "p")
  vim.fn.writefile({ "-- tarball core" }, tmp_tar .. "/init.lua")
  vim.g.avim_config_root = tmp_tar
  local tar_msgs = {}
  local prev_n = vim.notify
  vim.notify = function(m) tar_msgs[#tar_msgs + 1] = tostring(m) end
  vim.cmd("AVimCustomizeRestore!")
  vim.notify = prev_n
  vim.g.avim_config_root = nil
  vim.fn.delete(tmp_tar, "rf")
  local tar_joined = table.concat(tar_msgs, "\n")
  assert_true(tar_joined:find("requires a git installation", 1, true) ~= nil, "tarball restore warns git is required")
  assert_true(tar_joined:find("already match", 1, true) == nil, "tarball restore does not contradict itself with 'already match'")

  -- 16. Backup rollback cursor is isolated per user-layer root (no cross-root state leak)
  local backup_mod = require("avim.customize.backup")
  local root_a = tmp_state .. "/iso_user_a"
  local root_b = tmp_state .. "/iso_user_b"
  vim.fn.mkdir(root_a, "p")
  vim.fn.mkdir(root_b, "p")
  vim.fn.writefile({ "-- a1" }, root_a .. "/init.lua")
  backup_mod.backup_user_layer(root_a)
  vim.fn.writefile({ "-- b1" }, root_b .. "/init.lua")
  backup_mod.backup_user_layer(root_b)
  vim.fn.writefile({ "-- b2" }, root_b .. "/init.lua")
  local snap_b2 = backup_mod.backup_user_layer(root_b)
  local ok_rb_a = backup_mod.restore_latest_backup(root_a)
  local ok_rb_b, res_rb_b = backup_mod.restore_latest_backup(root_b)
  assert_eq(ok_rb_a, true, "rollback succeeds on root_a")
  assert_eq(ok_rb_b, true, "rollback on root_b is not poisoned by root_a cursor: " .. tostring(res_rb_b))
  assert_eq(res_rb_b, snap_b2, "root_b restores its own latest snapshot")
  vim.fn.delete(root_a, "rf")
  vim.fn.delete(root_b, "rf")

  -- 17. NUL-delimited (-z) core integrity handles UTF-8, spaces, and renames + honest restore-failure reporting
  local tmp_utf8 = vim.fn.tempname()
  vim.fn.mkdir(tmp_utf8 .. "/lua/avim", "p")
  local function gu(args)
    local cmd = { "git", "-C", tmp_utf8, "-c", "core.quotepath=false" }
    for _, a in ipairs(args) do cmd[#cmd + 1] = a end
    assert_eq(vim.system(cmd, { text = true }):wait().code, 0, "git " .. table.concat(args, " "))
  end
  gu({ "init" })
  gu({ "config", "user.email", "test@example.com" })
  gu({ "config", "user.name", "aVim Test" })
  vim.fn.writefile({ "-- original utf8 spaced" }, tmp_utf8 .. "/lua/avim/中文 模块.lua")
  gu({ "add", "." })
  gu({ "commit", "-m", "init utf8" })

  cust.snapshot_core_baseline(tmp_utf8, { active_session = true })
  gu({ "mv", "lua/avim/中文 模块.lua", "lua/avim/移动 后.lua" })
  vim.fn.writefile({ "-- rogue utf8" }, tmp_utf8 .. "/lua/avim/新增 文件.lua")
  local ok_u_dirty, viols_u = cust.check_core_integrity(tmp_utf8)
  assert_eq(ok_u_dirty, false, "UTF-8 & spaced core file violations detected via -z")
  assert_eq(#viols_u, 2, "detected both renamed and added UTF-8 spaced paths")

  local u_cnt, u_err, u_rem = cust.restore_core_baseline(tmp_utf8)
  assert_eq(u_err, nil, "UTF-8 & spaced core files restored cleanly")
  assert_eq(#u_rem, 0, "no remaining violations after UTF-8 restore")
  assert_true(u_cnt >= 2, "restored count reflects both UTF-8 files")
  assert_eq(vim.fn.filereadable(tmp_utf8 .. "/lua/avim/中文 模块.lua"), 1, "original UTF-8 spaced file restored")
  assert_eq(vim.fn.filereadable(tmp_utf8 .. "/lua/avim/移动 后.lua"), 0, "renamed UTF-8 destination removed")
  assert_eq(vim.fn.filereadable(tmp_utf8 .. "/lua/avim/新增 文件.lua"), 0, "added UTF-8 file removed")

  -- When restore_core_baseline fails, verify_headless must NOT falsely claim 'restored via git'
  vim.fn.writefile({ "-- tampered" }, tmp_utf8 .. "/lua/avim/中文 模块.lua")
  vim.g.avim_config_root = tmp_utf8
  local baseline_mod = require("avim.customize.baseline")
  local orig_restore = baseline_mod.restore_core_baseline
  baseline_mod.restore_core_baseline = function()
    return 0, "restore_incomplete", { { kind = "modified", path = "lua/avim/中文 模块.lua" } }
  end
  local fail_detail = nil
  local orig_notify_rf = vim.notify
  vim.notify = function() end
  cust.verify_headless(function(ok_rf, det_rf)
    assert_eq(ok_rf, false, "verify_headless fails on unrecoverable core violation")
    fail_detail = det_rf
  end, { auto_restore_core = true })
  vim.notify = orig_notify_rf
  baseline_mod.restore_core_baseline = orig_restore
  vim.g.avim_config_root = nil
  vim.fn.delete(tmp_utf8, "rf")
  assert_true(tostring(fail_detail):find("restore failed", 1, true) ~= nil, "verify_headless reports restore failure honestly")
  assert_true(tostring(fail_detail):find("and restored via git", 1, true) == nil, "verify_headless never falsely claims restored via git")

  -- 18. spec_runner.is_remote_uninstalled and validate_and_run_spec honor vim.g.avim_verify_lazy_root
  local spec_runner = require("avim.core.spec_runner")
  local fake_iso_lazy = vim.fn.tempname()
  vim.fn.mkdir(fake_iso_lazy .. "/iso_demo_plugin/lua/iso_demo", "p")
  vim.fn.writefile({ "return { ok = true }" }, fake_iso_lazy .. "/iso_demo_plugin/lua/iso_demo/init.lua")
  local prev_lazy_root = vim.g.avim_verify_lazy_root
  vim.g.avim_verify_lazy_root = fake_iso_lazy
  local iso_spec = {
    "example/iso_demo_plugin",
    config = function()
      local m = require("iso_demo")
      assert_eq(m.ok, true, "remote plugin in avim_verify_lazy_root added to rtp")
      error("intentional config failure")
    end,
  }
  assert_eq(spec_runner.is_remote_uninstalled(iso_spec), false, "is_remote_uninstalled recognizes plugin in avim_verify_lazy_root")
  local ok_iso_strict, iso_strict_err = pcall(spec_runner.validate_and_run_spec, iso_spec, { strict = true, source = "iso_test.lua" })
  vim.g.avim_verify_lazy_root = prev_lazy_root
  package.loaded["iso_demo"] = nil
  vim.fn.delete(fake_iso_lazy, "rf")
  assert_eq(ok_iso_strict, false, "validate_and_run_spec executes config() for plugin installed in avim_verify_lazy_root")
  assert_true(tostring(iso_strict_err):find("intentional config failure", 1, true) ~= nil, "strict verifier surfaces config() error from avim_verify_lazy_root plugin")
  -- 19. Declarative options.mapleader applies before core keymaps, core restore saves recovery patch,
  --     and git status failure never reports core intact
  local prev_leader = vim.g.mapleader
  vim.g.mapleader = nil
  require("avim.core.options").setup({ mapleader = ",", maplocalleader = ";" })
  assert_eq(vim.g.mapleader, ",", "options.mapleader sets vim.g.mapleader declaratively")
  assert_eq(vim.g.maplocalleader, ";", "options.maplocalleader sets vim.g.maplocalleader declaratively")
  vim.g.mapleader = prev_leader

  local tmp_patch_repo = vim.fn.tempname()
  vim.fn.mkdir(tmp_patch_repo .. "/lua/avim", "p")
  local function gp(args)
    local cmd = { "git", "-C", tmp_patch_repo }
    for _, a in ipairs(args) do cmd[#cmd + 1] = a end
    assert_eq(vim.system(cmd, { text = true }):wait().code, 0, "git " .. table.concat(args, " "))
  end
  gp({ "init" })
  gp({ "config", "user.email", "test@example.com" })
  gp({ "config", "user.name", "aVim Test" })
  vim.fn.writefile({ "-- original" }, tmp_patch_repo .. "/init.lua")
  gp({ "add", "." })
  gp({ "commit", "-m", "init" })
  cust.snapshot_core_baseline(tmp_patch_repo, { active_session = true })
  vim.fn.writefile({ "-- manual edit" }, tmp_patch_repo .. "/init.lua")
  local _, r_err, _, rec_dir = cust.restore_core_baseline(tmp_patch_repo)
  assert_eq(r_err, nil, "core restore succeeds cleanly")
  assert_true(type(rec_dir) == "string" and vim.fn.filereadable(rec_dir .. "/core.patch") == 1, "core restore saves recovery patch before git checkout")

  -- Simulated git status failure must NOT report core intact
  local git_mod = require("avim.core.git")
  local orig_git_run = git_mod.run
  git_mod.run = function(root_arg, args, gopts)
    if args[1] == "status" then
      return false, "", "fatal: dubious ownership in repository", { code = 128 }
    end
    return orig_git_run(root_arg, args, gopts)
  end
  local err_ok, _, _, err_enforce, check_err = cust.check_core_integrity(tmp_patch_repo)
  git_mod.run = orig_git_run
  vim.fn.delete(tmp_patch_repo, "rf")
  assert_eq(err_ok, false, "git status failure never falsely reports core intact")
  assert_eq(err_enforce, false, "git status failure does not trigger destructive auto-restore")
  assert_true(type(check_err) == "string" and check_err:find("dubious ownership", 1, true) ~= nil, "git status error message preserved")
end)

vim.g.avim_config_root = nil
vim.fn.delete(tmp_state, "rf")
vim.fn.delete(tmp_user, "rf")
vim.fn.delete(tmp_core, "rf")

if not ok_test then
  error(test_err)
end

print("aVim customize test PASSED")

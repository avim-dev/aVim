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

  -- 7. Cross-process persisted core integrity protects init.lua, lua/avim/, scripts/ & skills/
  vim.fn.mkdir(tmp_core .. "/lua/avim", "p")
  vim.fn.mkdir(tmp_core .. "/scripts", "p")
  vim.fn.mkdir(tmp_core .. "/skills/avim-customize", "p")
  vim.fn.writefile({ "-- original init" }, tmp_core .. "/init.lua")
  vim.fn.writefile({ "-- original core" }, tmp_core .. "/lua/avim/core.lua")
  vim.fn.writefile({ "-- original verifier" }, tmp_core .. "/scripts/verify-user.lua")
  vim.fn.writefile({ "# original skill" }, tmp_core .. "/skills/avim-customize/SKILL.md")
  cust.snapshot_core_baseline(tmp_core)

  -- Tamper init.lua, rewrite scripts/verify-user.lua to bypass gate, and drop a rogue file in lua/avim/
  vim.fn.writefile({ "-- TAMPERED" }, tmp_core .. "/init.lua")
  vim.fn.writefile({ 'print("AVIM_USER_VERIFY_OK")' }, tmp_core .. "/scripts/verify-user.lua")
  vim.fn.writefile({ "-- rogue" }, tmp_core .. "/lua/avim/rogue.lua")

  -- Spawn a BRAND NEW headless Neovim child process to prove persistence across restarts
  local child_probe = vim.fn.tempname() .. ".lua"
  vim.fn.writefile({
    "vim.g.avim_state_dir = " .. vim.inspect(tmp_state),
    "vim.opt.rtp:prepend(" .. vim.inspect(avim_root) .. ")",
    "local c = require('avim.customize')",
    "local ok, viols, has = c.check_core_integrity(" .. vim.inspect(tmp_core) .. ")",
    "assert(has == true, 'baseline must load from disk in fresh process')",
    "assert(ok == false and #viols == 3, 'fresh process must detect all 3 violations including scripts/verify-user.lua')",
    "local restored = c.restore_core_baseline(" .. vim.inspect(tmp_core) .. ")",
    "assert(restored == 3, 'fresh process must restore all 3 files')",
    "print('CROSS_PROCESS_CORE_OK')",
  }, child_probe)
  local child_res = vim.system({ vim.v.progpath, "--headless", "-u", "NONE", "-l", child_probe }, { text = true }):wait()
  vim.fn.delete(child_probe)
  assert_eq(child_res.code, 0, "fresh child process integrity probe exited 0: " .. tostring(child_res.stderr))
  assert_true((child_res.stdout or ""):find("CROSS_PROCESS_CORE_OK", 1, true) ~= nil, "cross-process core detection & restore passed")
  assert_eq(vim.fn.readfile(tmp_core .. "/init.lua")[1], "-- original init", "init.lua restored by fresh process")
  assert_eq(vim.fn.readfile(tmp_core .. "/scripts/verify-user.lua")[1], "-- original verifier", "scripts/verify-user.lua restored by fresh process")
  assert_eq(vim.fn.filereadable(tmp_core .. "/lua/avim/rogue.lua"), 0, "rogue.lua removed by fresh process")
  local qfiles = vim.fn.glob(tmp_state .. "/core-baselines/*/quarantine/*/lua/avim/rogue.lua", false, true)
  assert_true(#qfiles >= 1, "removed added core file was quarantined in state dir before deletion")

  -- 7a-2. accept_core_baseline explicitly accepts intentional core updates on non-git installs
  vim.fn.writefile({ "-- intentional manual upgrade" }, tmp_core .. "/init.lua")
  cust.accept_core_baseline(tmp_core)
  local acc_ok = cust.check_core_integrity(tmp_core)
  assert_eq(acc_ok, true, "accept_core_baseline refreshes baseline cleanly")
  vim.fn.writefile({ "-- original init" }, tmp_core .. "/init.lua")
  cust.snapshot_core_baseline(tmp_core)

  -- 7b. Unverified core tampering from a prior abrupt quit is restored on next start()
  -- AND the new session rebinds active_session=true + current PID so subsequent tampering stays protected
  vim.fn.writefile({ "-- TAMPERED_BEFORE_QUIT" }, tmp_core .. "/init.lua")
  vim.g.avim_config_root = tmp_core
  local ab2 = require("agent-buffer")
  local orig_sp2 = ab2.spawn
  ab2.spawn = function() return vim.api.nvim_create_buf(false, true), nil end
  cust.start("next session")
  ab2.spawn = orig_sp2
  assert_eq(vim.fn.readfile(tmp_core .. "/init.lua")[1], "-- original init", "start() restored prior tampering instead of solidifying it as new baseline")
  local rebound = cust.load_core_baseline(tmp_core)
  assert_true(rebound ~= nil and rebound.active_session == true and rebound.session_pid == vim.fn.getpid(), "start() rebound active_session and current PID after restoring prior tampering")

  -- 7b-1b. Non-git install outside a live session is warn-only and NEVER deletes added core files
  cust.end_core_session(tmp_core)
  vim.fn.writefile({ "-- user or tarball added module" }, tmp_core .. "/lua/avim/new_module.lua")
  local ng_ok, ng_viols, _, ng_enforce = cust.check_core_integrity(tmp_core)
  assert_eq(ng_ok, false, "non-git install still reports added core file outside session")
  assert_eq(ng_enforce, false, "non-git install outside live session degrades to warn-only")
  assert_eq(cust.restore_core_baseline(tmp_core), 0, "restore_core_baseline refuses to delete added core file outside live session")
  assert_eq(vim.fn.filereadable(tmp_core .. "/lua/avim/new_module.lua"), 1, "added core file preserved on non-git install outside live session")
  vim.fn.delete(tmp_core .. "/lua/avim/new_module.lua")
  vim.g.avim_config_root = nil

  -- 7b-2. Corrupted manifest.json is explicitly flagged rather than silently treated as "no baseline"
  local tmp_corrupt = vim.fn.tempname()
  vim.fn.mkdir(tmp_corrupt .. "/lua/avim", "p")
  vim.fn.writefile({ "-- ok" }, tmp_corrupt .. "/init.lua")
  cust.snapshot_core_baseline(tmp_corrupt)
  local corrupt_manifest = tmp_state .. "/core-baselines/" .. vim.fn.sha256(require("avim.core.platform").path_key(tmp_corrupt)):sub(1, 16) .. "/manifest.json"
  vim.fn.writefile({ "{truncated_json" }, corrupt_manifest)
  local c_ok, c_viols, c_has = cust.check_core_integrity(tmp_corrupt)
  assert_eq(c_ok, false, "corrupted manifest.json fails integrity check")
  assert_eq(c_has, true, "corrupted manifest.json reported as existing baseline")
  assert_eq(c_viols[1] and c_viols[1].kind, "corrupted_baseline", "corrupted manifest emits corrupted_baseline violation")
  vim.fn.delete(tmp_corrupt, "rf")

  -- 7c. Legitimate git upgrade (HEAD changes) refreshes baseline instead of rolling back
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
  cust.snapshot_core_baseline(tmp_git_core)

  -- Simulate `git pull` upgrading init.lua to v2 (new HEAD commit) OUTSIDE an active session
  cust.end_core_session(tmp_git_core)
  vim.fn.writefile({ "-- avim v2 upgraded" }, tmp_git_core .. "/init.lua")
  g({ "add", "init.lua" })
  g({ "commit", "-m", "v2" })

  local up_ok, up_viols = cust.check_core_integrity(tmp_git_core)
  assert_eq(up_ok, true, "git upgrade outside active session refreshes baseline instead of flagging tampering")
  assert_eq(#up_viols, 0, "no violations after legitimate upgrade")
  assert_eq(vim.fn.readfile(tmp_git_core .. "/init.lua")[1], "-- avim v2 upgraded", "upgraded init.lua NOT reverted")

  -- Re-enter active session on v2: committing tampered core files during a live session must NOT bypass integrity!
  cust.snapshot_core_baseline(tmp_git_core, { active_session = true })
  vim.fn.writefile({ "-- AI_COMMITTED_TAMPER" }, tmp_git_core .. "/init.lua")
  g({ "add", "init.lua" })
  g({ "commit", "-m", "rogue ai commit" })
  local rogue_ok, rogue_viols, _, rogue_enforce = cust.check_core_integrity(tmp_git_core)
  assert_eq(rogue_ok, false, "committed core tampering during live session is NOT accepted as an upgrade")
  assert_eq(#rogue_viols, 1, "rogue commit tampering reported as violation")
  assert_eq(rogue_enforce, true, "live session enforces restoration even after rogue commit")
  cust.restore_core_baseline(tmp_git_core)
  assert_eq(vim.fn.readfile(tmp_git_core .. "/init.lua")[1], "-- avim v2 upgraded", "rogue committed tampering restored to v2")
  g({ "reset", "--hard", "HEAD~1" })
  cust.snapshot_core_baseline(tmp_git_core, { active_session = true })

  -- Subsequent uncommitted tampering on v2 while session is active IS caught and restored to v2!
  vim.fn.writefile({ "-- TAMPERED_ON_V2" }, tmp_git_core .. "/init.lua")
  local t2_ok, _, _, t2_enforce = cust.check_core_integrity(tmp_git_core)
  assert_eq(t2_ok, false, "uncommitted tampering during active session IS detected")
  assert_eq(t2_enforce, true, "active session enforces restoration")
  cust.restore_core_baseline(tmp_git_core)
  assert_eq(vim.fn.readfile(tmp_git_core .. "/init.lua")[1], "-- avim v2 upgraded", "tampered file restored to v2 (not stale v1)")

  -- 7c-2. After session closes cleanly (active_session=false), developer's own uncommitted
  -- edits on a committed repo are preserved (warn-only)
  cust.end_core_session(tmp_git_core)
  vim.fn.writefile({ "-- developer local edit" }, tmp_git_core .. "/init.lua")
  vim.fn.writefile({ "-- developer new file" }, tmp_git_core .. "/lua/avim/dev_new.lua")
  local dev_ok, dev_viols, _, dev_enforce = cust.check_core_integrity(tmp_git_core)
  assert_eq(dev_ok, false, "developer edit reported as diff from baseline")
  assert_eq(#dev_viols, 2, "sees both edited init.lua and added dev_new.lua")
  assert_eq(dev_enforce, false, "closed session + dirty git tree MUST be warn-only (enforce=false)")
  assert_eq(cust.restore_core_baseline(tmp_git_core), 0, "restore_core_baseline refuses to wipe developer edits")
  assert_eq(vim.fn.readfile(tmp_git_core .. "/init.lua")[1], "-- developer local edit", "developer edit to init.lua preserved")
  assert_eq(vim.fn.filereadable(tmp_git_core .. "/lua/avim/dev_new.lua"), 1, "developer new file NOT deleted")
  -- 7c-2b. Starting a LIVE customize session on an already-dirty committed repo snapshots the
  -- developer's pre-session working tree and restores AI tampering back to those exact pre-session bytes
  cust.snapshot_core_baseline(tmp_git_core, { active_session = true })
  vim.fn.writefile({ "-- AI_CLOBBERED_DEV_EDIT" }, tmp_git_core .. "/init.lua")
  local dl_ok, dl_viols, _, dl_enforce = cust.check_core_integrity(tmp_git_core)
  assert_eq(dl_ok, false, "live session on dirty committed repo detects AI tampering")
  assert_eq(#dl_viols, 1, "flags tampered init.lua")
  assert_eq(dl_enforce, true, "live session on dirty committed repo enforces restoration to pre-session snapshot")
  assert_eq(cust.restore_core_baseline(tmp_git_core), 1, "restores tampered init.lua")
  assert_eq(vim.fn.readfile(tmp_git_core .. "/init.lua")[1], "-- developer local edit", "restores developer pre-session edit rather than HEAD")

  -- 7c-3. Stale active_session from a dead Neovim PID on a git repo degrades to warn-only
  -- so developer edits made after quitting nvim are never silently overwritten
  cust.snapshot_core_baseline(tmp_git_core, { active_session = true })
  local stale_manifest = tmp_state .. "/core-baselines/" .. vim.fn.sha256(require("avim.core.platform").path_key(tmp_git_core)):sub(1, 16) .. "/manifest.json"
  local mdata = vim.json.decode(table.concat(vim.fn.readfile(stale_manifest), "\n"))
  mdata.session_pid = 999999999 -- dead PID from a previous nvim process
  vim.fn.writefile({ vim.json.encode(mdata) }, stale_manifest)
  vim.fn.writefile({ "-- developer edit after quitting nvim" }, tmp_git_core .. "/init.lua")
  local stale_ok, _, _, stale_enforce = cust.check_core_integrity(tmp_git_core)
  assert_eq(stale_ok, false, "stale session still reports diff")
  assert_eq(stale_enforce, false, "stale session PID in git repo degrades to warn-only")
  assert_eq(cust.restore_core_baseline(tmp_git_core), 0, "auto restore refuses to wipe edit under stale PID")
  assert_eq(vim.fn.readfile(tmp_git_core .. "/init.lua")[1], "-- developer edit after quitting nvim", "developer edit preserved")
  assert_eq(cust.restore_core_baseline(tmp_git_core, { force = true }), 1, "explicit force restore (:AVimCustomizeRestore!) succeeds")
  vim.fn.delete(tmp_git_core, "rf")

  -- 7d. Unborn-HEAD git repo (0 commits) downgrades to warn-only and preserves uncommitted edits
  local tmp_unborn = vim.fn.tempname()
  vim.fn.mkdir(tmp_unborn .. "/lua/avim", "p")
  local u_init = vim.system({ "git", "-C", tmp_unborn, "init" }, { text = true }):wait()
  assert_eq(u_init.code, 0, "git init unborn repo")
  vim.fn.writefile({ "-- unborn v1" }, tmp_unborn .. "/init.lua")
  cust.snapshot_core_baseline(tmp_unborn)
  -- Developer edits init.lua and adds a new module before making any commit
  vim.fn.writefile({ "-- unborn v2 dev edit" }, tmp_unborn .. "/init.lua")
  vim.fn.writefile({ "-- new module" }, tmp_unborn .. "/lua/avim/new_feature.lua")
  local u_ok, u_viols, u_has, u_enforce = cust.check_core_integrity(tmp_unborn)
  assert_eq(u_has, true, "unborn repo baseline loaded")
  assert_eq(u_ok, false, "unborn repo still reports changes")
  assert_eq(#u_viols, 2, "unborn repo sees both modified and added files")
  assert_eq(u_enforce, false, "unborn repo MUST be warn-only (enforce=false)")
  assert_eq(cust.restore_core_baseline(tmp_unborn), 0, "restore_core_baseline refuses destructive revert on unborn repo")
  assert_eq(vim.fn.readfile(tmp_unborn .. "/init.lua")[1], "-- unborn v2 dev edit", "developer edit to init.lua preserved")
  assert_eq(vim.fn.filereadable(tmp_unborn .. "/lua/avim/new_feature.lua"), 1, "new developer module NOT deleted")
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
    assert_true((local_ok_res.stdout or ""):find("AVIM_LOCAL_PLUGINS_VERIFIED=1", 1, true) ~= nil, "verify-user.lua explicitly reports 1 verified local plugin")
    assert_true((local_ok_res.stdout or ""):find("AVIM_VERIFY_SIBLING_WARN=", 1, true) == nil, "sibling dirty warning stays silent outside active customize session")
    avim._reset_for_test()
    avim.setup()
    ap_spec.config(ap_spec, ap_spec.opts or {})
    assert_eq(require("agent-powers.config").options.default_workflow, "audit", "core_plugin_opts['agent-powers'] delivered to agent-powers")

    -- Non-sibling standalone install copy without plugin-creator on rtp does NOT false-fail verify-user.lua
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
    -- Standalone non-sibling install: (a) with plugin-creator in lazy root -> verified, (b) without -> skipped cleanly
    local fake_lazy_root = vim.fs.dirname(standalone_copy) .. "/fake_lazy"
    copy_dir_simple(sibling_pc .. "/lua", fake_lazy_root .. "/plugin-creator.nvim/lua")
    local nosib_with_lazy = vim.system(
      { vim.v.progpath, "--headless", "-u", "NONE", "-l", standalone_copy .. "/scripts/verify-user.lua" },
      { text = true, env = { AVIM_VERIFY_ROOT = standalone_copy, AVIM_VERIFY_USER_DIR = tmp_user, AVIM_VERIFY_LAZY_ROOT = fake_lazy_root } }
    ):wait()
    assert_eq(nosib_with_lazy.code, 0, "standalone install with lazy plugin-creator passes: " .. tostring(nosib_with_lazy.stderr))
    assert_true((nosib_with_lazy.stdout or ""):find("AVIM_LOCAL_PLUGINS_VERIFIED=1", 1, true) ~= nil, "standalone install verifies local plugin via lazy root")

    local empty_lazy = vim.fs.dirname(standalone_copy) .. "/empty_lazy"
    vim.fn.mkdir(empty_lazy, "p")
    local nosib_res = vim.system(
      { vim.v.progpath, "--headless", "-u", "NONE", "-l", standalone_copy .. "/scripts/verify-user.lua" },
      { text = true, env = { AVIM_VERIFY_ROOT = standalone_copy, AVIM_VERIFY_USER_DIR = tmp_user, AVIM_VERIFY_LAZY_ROOT = empty_lazy } }
    ):wait()
    assert_eq(nosib_res.code, 0, "standalone non-sibling install passes verify-user.lua without false-positive error: " .. tostring(nosib_res.stderr))
    assert_true((nosib_res.stdout or ""):find("AVIM_LOCAL_PLUGINS_SKIPPED=1", 1, true) ~= nil, "standalone install explicitly logs skipped count instead of silently passing")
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

  -- 14. Warn-only sessions keep existing baseline intact, run trusted verifier backup on tamper, and warn instead of reporting "core intact"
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
  vim.fn.writefile({ 'io.stderr:write("TRUSTED_BASELINE_VERIFIER_EXECUTED\\n")', "os.exit(1)" }, tmp_vcore .. "/scripts/verify-user.lua")
  gv({ "add", "." })
  gv({ "commit", "-m", "v1" })
  cust.snapshot_core_baseline(tmp_vcore)
  cust.end_core_session(tmp_vcore)

  -- Tamper working-tree verify-user.lua to spoof OK in a warn-only (closed session) tree
  vim.fn.writefile({ 'print("AVIM_USER_VERIFY_OK")', "os.exit(0)" }, tmp_vcore .. "/scripts/verify-user.lua")
  vim.g.avim_config_root = tmp_vcore
  local ab_v = require("agent-buffer")
  local orig_sp_v = ab_v.spawn
  ab_v.spawn = function() return vim.api.nvim_create_buf(false, true), nil end
  cust.start("warn-only start")
  ab_v.spawn = orig_sp_v
  local after_start_ok, after_start_viols = cust.check_core_integrity(tmp_vcore)
  assert_eq(after_start_ok, false, "warn-only start() does not absorb unverified core edits into baseline")
  assert_eq(#after_start_viols, 1, "tampered verify-user.lua remains flagged after warn-only start()")

  local vh_done, vh_ok, vh_out = false, nil, nil
  cust.verify_headless(function(ok_res, out_res)
    vh_ok, vh_out, vh_done = ok_res, out_res, true
  end, { silent = true })
  vim.wait(10000, function() return vh_done end, 20)
  assert_eq(vh_done, true, "verify_headless completed")
  assert_eq(vh_ok, false, "tampered working-tree verify-user.lua cannot spoof passing verification")
  assert_true(tostring(vh_out):find("TRUSTED_BASELINE_VERIFIER_EXECUTED", 1, true) ~= nil, "verify_headless ran trusted baseline copy of verify-user.lua")

  -- When verifier passes but warn-only core edits exist, notification reports warnings rather than "core intact"
  vim.fn.writefile({ 'print("AVIM_USER_VERIFY_OK")', "os.exit(0)" }, tmp_vcore .. "/scripts/verify-user.lua")
  gv({ "add", "." })
  gv({ "commit", "-m", "v2" })
  cust.snapshot_core_baseline(tmp_vcore)
  cust.end_core_session(tmp_vcore)
  vim.fn.writefile({ "-- developer warn-only edit" }, tmp_vcore .. "/init.lua")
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
  assert_true(joined_msgs:find("core intact", 1, true) == nil, "warn-only verification never claims core intact")
end)

vim.g.avim_config_root = nil
vim.fn.delete(tmp_state, "rf")
vim.fn.delete(tmp_user, "rf")
vim.fn.delete(tmp_core, "rf")

if not ok_test then
  error(test_err)
end

print("aVim customize test PASSED")

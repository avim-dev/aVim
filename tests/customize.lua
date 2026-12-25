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

  -- 7b. Unverified core tampering from a prior abrupt quit is restored on next start()
  vim.fn.writefile({ "-- TAMPERED_BEFORE_QUIT" }, tmp_core .. "/init.lua")
  vim.g.avim_config_root = tmp_core
  local ab2 = require("agent-buffer")
  local orig_sp2 = ab2.spawn
  ab2.spawn = function() return vim.api.nvim_create_buf(false, true), nil end
  cust.start("next session")
  ab2.spawn = orig_sp2
  assert_eq(vim.fn.readfile(tmp_core .. "/init.lua")[1], "-- original init", "start() restored prior tampering instead of solidifying it as new baseline")
  vim.g.avim_config_root = nil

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

  -- Simulate `git pull` upgrading init.lua to v2 (new HEAD commit)
  vim.fn.writefile({ "-- avim v2 upgraded" }, tmp_git_core .. "/init.lua")
  g({ "add", "init.lua" })
  g({ "commit", "-m", "v2" })

  local up_ok, up_viols = cust.check_core_integrity(tmp_git_core)
  assert_eq(up_ok, true, "git upgrade refreshes baseline instead of flagging tampering")
  assert_eq(#up_viols, 0, "no violations after legitimate upgrade")
  assert_eq(vim.fn.readfile(tmp_git_core .. "/init.lua")[1], "-- avim v2 upgraded", "upgraded init.lua NOT reverted")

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
end)

vim.g.avim_config_root = nil
vim.fn.delete(tmp_state, "rf")
vim.fn.delete(tmp_user, "rf")
vim.fn.delete(tmp_core, "rf")

if not ok_test then
  error(test_err)
end

print("aVim customize test PASSED")

-- Regression tests for global Role Context, Workflow-Native Workspaces (SDD/Audit/Wiki),
-- Pane Groups (Agent Group + Live Docs Preview), cockpit auto-hide, and centered floating dialogs.
-- Run: nvim --headless -u NONE -l aVim/tests/roles_and_workflow.lua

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
local avim_root = script:match("^(.*)/tests/roles_and_workflow%.lua$")
assert_true(avim_root ~= nil, "resolve aVim root")
local parent = vim.fs.dirname(avim_root)

vim.g.avim_no_bootstrap = true
vim.g.avim_verify_lazy_root = vim.fn.tempname()
vim.opt.rtp:prepend(parent .. "/agent-buffer.nvim")
vim.opt.rtp:prepend(parent .. "/agent-powers.nvim")
vim.opt.rtp:prepend(avim_root)

local tmp_avim_state = vim.fn.tempname()
local tmp_ap_state = vim.fn.tempname()
local tmp_proj = vim.fn.tempname()
local tmp_wiki = vim.fn.tempname()
vim.fn.mkdir(tmp_proj, "p")
vim.fn.mkdir(tmp_wiki, "p")
vim.g.avim_state_dir = tmp_avim_state
vim.g.agent_powers_state_dir = tmp_ap_state

local ok_test, test_err = pcall(function()
  require("avim").setup({})

  local ab = require("agent-buffer")
  local ap = require("agent-powers")
  local ag = require("avim.agent")
  local roles = require("avim.agent.roles")
  local wf = require("avim.workflow")
  local dash = require("avim.ui.dashboard")
  local dock = require("avim.ui.agent_dock")
  local pg = require("avim.ui.pane_group")
  local dialogs = require("avim.ui.dialogs")

  local orig_ab_runnable = ab.runnable_profiles
  local fake_runnable = { "claude", "codex" }
  local fake_default = "claude"
  ab.runnable_profiles = function()
    return fake_runnable, fake_default
  end

  -- 1. Global Role Context: declarative agent_powers config preserved on startup,
  --    auto-MAIN* never pinned, cfg_roles toggles off, clearing resets agent-powers
  local decl_po = vim.g.avim_plugin_opts or {}
  decl_po["agent-powers"] = vim.tbl_deep_extend("force", decl_po["agent-powers"] or {}, { default_workflow = "audit" })
  vim.g.avim_plugin_opts = decl_po
  ap.configure({ default_workflow = "audit" })
  roles._reset_for_test()
  roles.sync_runtime({ persist = false })
  assert_eq(ap.configure().default_workflow, "audit", "startup roles.sync_runtime preserves declarative agent_powers.default_workflow")
  assert_eq(vim.fn.filereadable(tmp_avim_state .. "/roles.json"), 0, "startup sync_runtime({ persist = false }) does not create roles.json")
  decl_po["agent-powers"].default_workflow = nil
  vim.g.avim_plugin_opts = decl_po
  ap.configure({ default_workflow = "sdd" })

  roles._reset_for_test()
  local snap1 = roles.sync_runtime({ persist = true })
  assert_eq(snap1.main, "claude", "auto-resolved main is claude")
  assert_eq(snap1.main_auto, true, "first-run main is marked auto")
  assert_eq(snap1.mode, "preset", "default workflow mode is preset")

  fake_default = "codex"
  roles._reset_for_test()
  local snap2 = roles.snapshot()
  assert_eq(snap2.main, "codex", "auto-resolved MAIN* follows default_profile change")
  assert_eq(snap2.main_auto, true, "still marked main_auto")
  fake_default = "claude"
  roles._reset_for_test()

  local po = vim.g.avim_plugin_opts or {}
  po["agent-powers"] = vim.tbl_deep_extend("force", po["agent-powers"] or {}, { roles = { helper = "codex" } })
  vim.g.avim_plugin_opts = po
  roles._reset_for_test()
  assert_eq(roles.snapshot().roles.helper, "codex", "inherits helper role from config")
  roles.assign("codex", "helper")
  assert_eq(roles.snapshot().roles.helper, nil, "toggling inherited helper role clears it")
  po["agent-powers"].roles = {}
  vim.g.avim_plugin_opts = po

  roles.assign("codex", "auditor")
  assert_eq(ap.configure().roles.auditor, "codex", "auditor role mirrored into agent-powers")
  roles.assign("codex", "none")
  assert_eq(ap.configure().roles.auditor, nil, "clearing auditor role resets agent-powers roles.auditor to nil")
  assert_eq(ab.get_env().AVIM_ROLE_AUDITOR, nil, "clearing auditor removes AVIM_ROLE_AUDITOR from agent-buffer env")

  -- 2. Cascading 3-key <leader>w{s,a,w}* Workflow submenus + <leader>aw Watch + <leader>p* Pane operations + <leader>l* layout submenu
  for _, lhs in ipairs({
    "<leader>wst", "<leader>wss", "<leader>wat", "<leader>was",
    "<leader>wwc", "<leader>wwi", "<leader>aw",
    "<leader>wl", "<leader>pd", "<leader>po", "<leader>p=", "<leader>pm",
    "<leader>la", "<leader>lc", "<leader>lw", "<leader>L", "<leader>da",
  }) do
    local km = vim.fn.maparg(lhs, "n", false, true)
    assert_true(type(km) == "table" and (km.rhs ~= nil or km.callback ~= nil), "keymap bound: " .. lhs)
  end
  for _, removed in ipairs({
    "<leader>ps", "<leader>pS", "<leader>pa", "<leader>pA", "<leader>pk", "<leader>pw", "<leader>pW", "<leader>pl",
    "<leader>wka", "<leader>wky", "<leader>wg",
    "<leader>wd", "<leader>wo", "<leader>w=", "<leader>wm",
    "<leader>pp", "<leader>qc", "<leader>bn", "<leader>w-", "<leader>w|",
    "<leader>uC", "<leader>un", "<leader>uw", "<leader>ud", "<leader>um", "<leader>ulr", "<leader>ulwm",
  }) do
    local rm = vim.fn.maparg(removed, "n", false, true)
    assert_true(rm == nil or (rm.rhs == nil and rm.callback == nil), "redundant keymap removed: " .. removed)
  end
  -- workflow.presets() routes cleanly to Settings Center -> Agents tab with all 5 team roles + Dialog Watch
  local settings_mod = require("avim.ui.settings")
  wf.presets()
  local sp_win = vim.api.nvim_get_current_win()
  local sp_buf = vim.api.nvim_win_get_buf(sp_win)
  assert_eq(vim.bo[sp_buf].filetype, "avim-settings", "workflow.presets() opens unified Settings Center")
  local sp_txt = table.concat(vim.api.nvim_buf_get_lines(sp_buf, 0, -1, false), "\n")
  for _, role_lbl in ipairs({
    "Main (Plan & lead)",
    "Worker (Execute & code)",
    "Helper (Search & assist)",
    "Auditor (Review & guard)",
    "Wiki (Vault & sync)",
    "Watcher CLI",
    "Default Policy",
  }) do
    assert_true(sp_txt:find(role_lbl, 1, true) ~= nil, "Settings Agents tab includes " .. role_lbl)
  end
  settings_mod.close()
  -- roles.set_watch syncs watcher/policy into roles.json and agent-powers without leaking global AVIM_WATCH_POLICY
  roles.set_watch("watcher", "claude")
  roles.set_watch("policy", "allow_all")
  assert_eq(ap.configure().watch.watcher, "claude", "roles.set_watch syncs watcher into agent-powers")
  assert_eq(ap.configure().watch.policy, "allow_all", "roles.set_watch syncs policy into agent-powers")
  assert_eq(ab.get_env().AVIM_WATCH_POLICY, nil, "roles.set_watch does not pollute foreground agent env with global AVIM_WATCH_POLICY")
  roles.set_watch("watcher", nil)
  roles.set_watch("policy", "auto")
  -- roles.set_role & roles.set_default_workflow sync immediately into both roles.json and agent-powers.configure()
  roles.set_role("worker", "codex")
  assert_eq(ap.configure().roles.worker, "codex", "roles.set_role syncs worker into agent-powers immediately")
  roles.set_role("worker", nil)
  assert_eq(ap.configure().roles.worker, nil, "roles.set_role(nil) clears worker in agent-powers immediately")
  roles.set_default_workflow("audit")
  assert_eq(ap.configure().default_workflow, "audit", "roles.set_default_workflow syncs default_workflow into agent-powers")
  roles.set_default_workflow("sdd")

  -- 3. Launcher prefill contract (SDD / Audit with mode tags, Wiki without mode tag, NEVER auto-submits)
  assert_eq(ap.format_invoke("sdd", "claude", nil, "preset"), "/sdd [preset] ", "SDD preset prefills '/sdd [preset] '")
  assert_eq(ap.format_invoke("sdd", "claude", nil, "simple"), "/sdd [simple] ", "SDD fast prefills '/sdd [simple] '")
  assert_eq(ap.format_invoke("audit", "codex", nil, "preset"), "$audit [preset] ", "Audit codex prefills '$audit [preset] '")
  assert_eq(ap.format_invoke("wiki", "claude", nil, "preset"), "/wiki ", "Wiki omits mode tag (always single-agent)")

  -- 4. 3-Pane Role Presets Composer lists SDD, Audit & Wiki (no Develop),
  --    and Prepare without changes does not write roles.json
  local function count_floats()
    local n = 0
    for _, w in ipairs(vim.api.nvim_list_wins()) do
      if vim.api.nvim_win_is_valid(w) and vim.api.nvim_win_get_config(w).relative ~= "" then
        n = n + 1
      end
    end
    return n
  end
  vim.fn.delete(tmp_avim_state .. "/roles.json")
  roles._reset_for_test()
  local f_before = count_floats()
  local pui_buf, pui_win = ap.presets_panel({
    root = tmp_proj,
    on_change = roles.apply_preset_change,
    on_prepare = function() end,
  })
  assert_true(vim.api.nvim_buf_is_valid(pui_buf) and vim.api.nvim_win_is_valid(pui_win), "3-pane Composer opens")
  assert_eq(count_floats() - f_before, 4, "3-pane Composer opens 3 cards + 1 footer")
  local pui_txt = table.concat(vim.api.nvim_buf_get_lines(pui_buf, 0, -1, false), "\n")
  assert_true(pui_txt:find("SDD", 1, true) ~= nil and pui_txt:find("Audit", 1, true) ~= nil and pui_txt:find("Wiki", 1, true) ~= nil, "Composer lists SDD, Audit, and Wiki")
  assert_true(pui_txt:find("Develop", 1, true) == nil, "Composer excludes Develop")
  vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<CR>", true, false, true), "x", false)
  assert_eq(count_floats(), f_before, "Composer closes all 4 floats cleanly on Prepare")
  assert_eq(vim.fn.filereadable(tmp_avim_state .. "/roles.json"), 0, "untouched Prepare does not write explicit_prefs into roles.json")
  roles.apply_preset_change("role_note", "helper", "API docs")
  roles._reset_for_test()
  assert_eq(roles.snapshot().role_notes.helper, "API docs", "editable role note persisted cleanly")

  -- Mock agent-buffer spawn/send/status/list for workspace & Pane Group tests
  local spawned = {}
  local sent = {}
  local orig_spawn, orig_send, orig_status, orig_is_ab, orig_list =
    ab.spawn, ab.send, ab.status, ab.is_agent_buffer, ab.list

  ab.spawn = function(prof, opts)
    opts = opts or {}
    local is_vis = opts.visible ~= false
    local b = vim.api.nvim_create_buf(is_vis, false)
    vim.api.nvim_buf_set_lines(b, 0, -1, false, { "Agent ready." })
    if is_vis then
      if type(opts.win) == "number" and vim.api.nvim_win_is_valid(opts.win) then
        vim.api.nvim_set_current_win(opts.win)
        vim.api.nvim_win_set_buf(opts.win, b)
      else
        vim.cmd("vertical split")
        vim.api.nvim_set_current_buf(b)
      end
    end
    spawned[#spawned + 1] = { profile = prof, opts = opts, bufnr = b }
    return b, nil
  end
  ab.send = function(text, opts)
    sent[#sent + 1] = { bufnr = opts and opts.bufnr or nil, text = text }
    return true
  end
  ab.status = function(bufnr)
    for _, s in ipairs(spawned) do
      if s.bufnr == bufnr then
        return { bufnr = bufnr, profile = s.profile, status = "running", running = true, cwd = s.opts.cwd }
      end
    end
    return nil
  end
  ab.is_agent_buffer = function(bufnr)
    return ab.status(bufnr) ~= nil
  end
  ab.list = function()
    local out = {}
    for _, s in ipairs(spawned) do
      out[#out + 1] = { bufnr = s.bufnr, profile = s.profile, status = "running", cwd = s.opts.cwd, started_at = 1 }
    end
    return out
  end

  -- 5. Dashboard -> SDD Workspace:
  --    - Dashboard exits AND Agent Dock / Tree auto-hide
  --    - Opens Left Agent Pane Group + Right Live Docs Preview Pane Group
  --    - Does NOT write junk empty spec.md to disk; loads spec.md cleanly once written
  --    - Agent Pane Group tracks newly spawned helper Agents in its Winbar strip
  vim.o.columns = 120
  vim.o.lines = 40
  vim.cmd("tabnew")
  local sdd_tab = vim.api.nvim_get_current_tabpage()
  dash.open()
  local dock_win = dock.open({ side = "left", focus = false })
  assert_true(dock_win ~= nil and vim.api.nvim_win_is_valid(dock_win), "Agent Dock opens cleanly before SDD launch")

  spawned = {}
  local sdd_buf, agent_grp, docs_grp = wf.sdd({ root = tmp_proj, mode = "preset" })
  vim.wait(80, function() return false end, 20)
  assert_true(sdd_buf ~= nil and vim.api.nvim_buf_is_valid(sdd_buf), "SDD Agent buffer created")
  assert_eq(spawned[1].opts.prompt, "/sdd [preset] ", "SDD preset prefills '/sdd [preset] '")
  assert_eq(spawned[1].opts.submit, false, "SDD NEVER auto-submits")
  local function count_normal_wins(tab)
    local n = 0
    for _, w in ipairs(vim.api.nvim_tabpage_list_wins(tab)) do
      if vim.api.nvim_win_is_valid(w) and vim.api.nvim_win_get_config(w).relative == "" then
        n = n + 1
      end
    end
    return n
  end
  assert_true(not vim.api.nvim_win_is_valid(dock_win), "Agent Dock auto-hides when entering SDD workspace")
  assert_eq(count_normal_wins(sdd_tab), 2, "SDD workspace has exactly 2 native panes (Agent Group + Docs Group)")
  assert_eq(vim.fn.filereadable(tmp_proj .. "/spec.md"), 0, "SDD Docs Group does NOT create empty junk spec.md on disk")
  assert_true(docs_grp ~= nil and #docs_grp.members >= 2, "Docs Pane Group tracks spec.md and AGENTS.md")
  local docs_wb = pg.render_winbar(docs_grp.win)
  assert_true(type(docs_wb) == "string" and docs_wb:find("spec.md", 1, true) ~= nil, "Docs Group renders Winbar pill for spec.md")

  -- Simulate Agent spawning a helper in same root -> Agent Pane Group adds it automatically
  local helper_buf = vim.api.nvim_create_buf(false, true)
  spawned[#spawned + 1] = { profile = "codex", opts = { cwd = tmp_proj:gsub("\\", "/") }, bufnr = helper_buf }
  vim.b[helper_buf].avim_agent_role = "helper"
  vim.api.nvim_exec_autocmds("User", { pattern = "AgentBufferOpen", data = { bufnr = helper_buf, profile = "codex" } })
  vim.wait(80, function() return #agent_grp.members >= 2 end, 15)
  assert_eq(#agent_grp.members, 2, "Agent Pane Group auto-tracks spawned helper Agent")
  local ag_wb = pg.render_winbar(agent_grp.win)
  assert_true(type(ag_wb) == "string" and ag_wb:find("Helper", 1, true) ~= nil, "Agent Group Winbar shows Helper pill")

  -- Write real spec.md and AGENTS.md -> verify Docs Group switching & split-expand/collapse
  vim.fn.writefile({ "# Spec", "", "- Live preview works" }, tmp_proj .. "/spec.md")
  vim.fn.writefile({ "# AGENTS", "", "- Keep layers clean" }, tmp_proj .. "/AGENTS.md")
  assert_eq(pg.select(docs_grp.id, 1), true, "Docs Group loads newly created spec.md")
  assert_eq(vim.fs.basename(vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(docs_grp.win))), "spec.md", "Docs Group shows real spec.md buffer")
  assert_eq(pg.toggle_expand(docs_grp.id), true, "Docs Group expands into split view")
  assert_eq(count_normal_wins(sdd_tab), 3, "expanded Docs Group adds real split window")
  assert_eq(pg.toggle_expand(docs_grp.id), false, "Docs Group collapses back to single tabbed window")
  assert_eq(count_normal_wins(sdd_tab), 2, "collapsed SDD workspace returns to 2 panes")

  -- Re-invoking wf.sdd from another tab with a real file reuses existing SDD tab without leaking an empty tab or duplicating PaneGroup
  vim.cmd("tabnew")
  local real_file_buf = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_buf_set_name(real_file_buf, tmp_proj .. "/real_code.lua")
  vim.api.nvim_set_current_buf(real_file_buf)
  local tabs_before_reuse = #vim.api.nvim_list_tabpages()
  local sdd_buf2, agent_grp2 = wf.sdd({ root = tmp_proj, mode = "preset" })
  assert_eq(#vim.api.nvim_list_tabpages(), tabs_before_reuse, "re-invoking SDD does not leak an extra empty tab")
  assert_eq(sdd_buf2, sdd_buf, "re-invoking SDD reuses live SDD Agent buffer")
  assert_eq(agent_grp2.id, agent_grp.id, "re-invoking SDD reuses existing Agent Pane Group idempotently")
  assert_eq(count_normal_wins(sdd_tab), 2, "re-invoking SDD does not open duplicate docs splits")
  pcall(vim.cmd, "tabclose!")
  pcall(vim.cmd, "tabclose!")

  -- 6. Audit Workspace (Preset & Fast): enforces fresh = true, picks heterogeneous CLI even in simple mode, opens clean tab, attaches Agent Pane Group
  spawned = {}
  local aud_buf, aud_grp = wf.audit({ root = tmp_proj, mode = "simple" })
  assert_true(aud_buf ~= nil and aud_grp ~= nil, "Audit Fast workspace opens Agent Pane Group")
  assert_eq(spawned[1].profile, "codex", "Audit Fast selects heterogeneous auditor CLI when 2+ CLIs installed")
  assert_eq(spawned[1].opts.fresh, true, "Audit enforces fresh=true isolated session")
  assert_eq(spawned[1].opts.prompt, "$audit [simple] ", "Audit Fast prefills heterogeneous '$audit [simple] '")
  assert_eq(spawned[1].opts.submit, false, "Audit NEVER auto-submits")
  if #vim.api.nvim_list_tabpages() > 1 then
    pcall(vim.cmd, "tabclose!")
  end

  -- 6b. Workflow layout Live Docs cleanup on switch & audit_storage persistence
  do
    vim.cmd("tabnew")
    local switch_tab = vim.api.nvim_get_current_tabpage()
    local switch_dock = require("avim.ui.workflow_dock")
    switch_dock.open({ side = "left", focus = false })
    spawned = {}
    wf.sdd({ root = tmp_proj, mode = "preset", keep_workflow_dock = true, dedicated_tab = false })
    assert_eq(count_normal_wins(switch_tab), 3, "Workflow layout SDD opens Dock + Agent + Live Docs (3 panes)")
    wf.wiki_bot({ root = tmp_proj })
    assert_eq(count_normal_wins(switch_tab), 2, "Switching from SDD to Wiki inside Workflow layout closes right-side spec.md pane")
    assert_eq(pg.for_win(vim.api.nvim_get_current_win()), nil, "Switching to Wiki detaches stale Agent/Docs PaneGroup cleanly")
    if #vim.api.nvim_list_tabpages() > 1 then
      pcall(vim.cmd, "tabclose!")
    end

    -- Persisted audit_storage survives roles.json reload across restarts
    roles.set_audit_storage("project")
    roles._reset_for_test()
    assert_eq(roles.snapshot().explicit_prefs.audit_storage, "project", "roles.set_audit_storage persists across roles.json reload")
    roles.set_audit_storage("state")
  end

  -- 7. Git-Backed Wiki: wiki_init scaffolds raw/, wiki/, INDEX.md, async .git (NO log.md/schema.md) and prefills pure '/wiki '
  spawned = {}
  local git_done_ok = nil
  local ok_wi, wiki_buf = wf.wiki_init({
    root = tmp_wiki,
    on_git_done = function(ok) git_done_ok = ok end,
  })
  assert_eq(ok_wi, true, "wiki_init succeeds")
  assert_eq(vim.fn.isdirectory(tmp_wiki .. "/raw"), 1, "wiki_init creates raw/")
  assert_eq(vim.fn.isdirectory(tmp_wiki .. "/wiki"), 1, "wiki_init creates wiki/")
  assert_eq(vim.fn.filereadable(tmp_wiki .. "/INDEX.md"), 1, "wiki_init creates INDEX.md")
  assert_true(vim.wait(4000, function() return git_done_ok ~= nil end, 20), "wiki_init async git init finished")
  assert_eq(git_done_ok, true, "wiki_init async git init succeeded")
  assert_eq(vim.fn.isdirectory(tmp_wiki .. "/.git"), 1, "wiki_init initializes git repo")
  assert_eq(vim.fn.filereadable(tmp_wiki .. "/wiki/log.md"), 0, "Git-backed wiki does NOT create log.md")
  assert_true(wiki_buf ~= nil and vim.api.nvim_buf_is_valid(wiki_buf), "wiki_init opens Wiki Bot Agent")
  assert_eq(spawned[1].opts.prompt, "/wiki ", "Wiki prefills pure '/wiki ' without mode tag")
  assert_eq(spawned[1].opts.submit, false, "Wiki NEVER auto-submits")
  pcall(vim.cmd, "tabclose!")

  -- Workflow Mode (`keep_workflow_dock = true`) keeps Workflows as the sole left sidebar and never spawns File Tree
  local exp_mod = require("avim.explorer")
  local orig_exp_open = exp_mod.open_sidebar
  local exp_open_calls = 0
  exp_mod.open_sidebar = function()
    exp_open_calls = exp_open_calls + 1
    return true
  end
  vim.cmd("tabnew")
  local wf_dock_mod = require("avim.ui.workflow_dock")
  wf_dock_mod.open({ side = "left", focus = false })
  local wiki_mode_buf = wf.wiki_bot({ root = tmp_wiki, keep_workflow_dock = true, dedicated_tab = false })
  exp_mod.open_sidebar = orig_exp_open
  assert_true(wiki_mode_buf ~= nil and vim.api.nvim_buf_is_valid(wiki_mode_buf), "Workflow Mode Wiki launches Agent cleanly")
  assert_eq(exp_open_calls, 0, "Workflow Mode Wiki does not spawn a duplicate left File Tree beside Workflows")
  pcall(vim.cmd, "tabclose!")

  -- 8. Centered floating dialogs (confirm j+<CR>, select, y/N auto-upgrade)
  local f0 = count_floats()
  local got_confirm = nil
  local cw = dialogs.confirm({ title = "Quit aVim", message = "1 running session(s)" }, function(ch)
    got_confirm = ch and ch.id or nil
  end)
  assert_true(vim.api.nvim_win_is_valid(cw), "confirm dialog opens floating window")
  vim.api.nvim_feedkeys("j" .. vim.api.nvim_replace_termcodes("<CR>", true, false, true), "x", false)
  assert_eq(got_confirm, "no", "confirm dialog j + <CR> selects second option cleanly")
  assert_eq(count_floats(), f0, "confirm dialog closes cleanly")

  local got_yn = nil
  local ynw, ynb = dialogs.input({ prompt = "Remove demo.lua? y/N: " }, function(val)
    got_yn = val
  end)
  assert_true(vim.api.nvim_win_is_valid(ynw), "y/N input upgrades to centered confirm dialog")
  local yn_txt = table.concat(vim.api.nvim_buf_get_lines(ynb, 0, -1, false), "\n")
  assert_true(yn_txt:find("y/N", 1, true) == nil, "y/N suffix stripped cleanly")
  vim.api.nvim_feedkeys("n", "x", false)
  assert_eq(got_yn, "n", "y/n confirm returns 'n'")
  assert_eq(count_floats(), f0, "y/n dialog closes cleanly")

  -- 9. :AVimMode respects explicit user keymaps & options, and Mouse Mode auto-enters Insert on editable files
  local mode_mod = require("avim.core.mode")
  mode_mod._reset_for_test()
  vim.keymap.set("n", "<C-s>", function() end, { desc = "user custom save" })
  vim.opt.relativenumber = true
  mode_mod.setup({ relativenumber = true })
  mode_mod.apply("mouse", { persist = false, silent = true })
  assert_eq(mode_mod.current(), "mouse", "active mode reports mouse")
  assert_eq(vim.o.relativenumber, true, "mouse mode preserves explicit user options.relativenumber")
  local cs_map = vim.fn.maparg("<C-s>", "n", false, true)
  assert_eq(cs_map.desc, "user custom save", "mouse mode does not overwrite existing user <C-s> mapping")
  local cs_imap = vim.fn.maparg("<C-s>", "i", false, true)
  assert_true(type(cs_imap) == "table" and tostring(cs_imap.rhs or ""):find("<esc>", 1, true) == nil, "mouse mode Insert <C-s> saves without kicking out of Insert mode")
  local cz_map = vim.fn.maparg("<C-z>", "n", false, true)
  assert_true(type(cz_map) == "table" and tostring(cz_map.desc or ""):find("Mouse mode", 1, true) ~= nil, "mouse mode binds unmapped <C-z>")
  local lr_map = vim.fn.maparg("<LeftRelease>", "n", false, true)
  assert_true(type(lr_map) == "table" and tostring(lr_map.desc or ""):find("Mouse mode", 1, true) ~= nil, "mouse mode binds <LeftRelease> click-to-type")
  local rm_nmap = vim.fn.maparg("<RightMouse>", "n", false, true)
  local rm_imap = vim.fn.maparg("<RightMouse>", "i", false, true)
  local rm_vmap = vim.fn.maparg("<RightMouse>", "v", false, true)
  assert_true(type(rm_nmap) == "table" and tostring(rm_nmap.desc or ""):find("Leader Menu", 1, true) ~= nil, "mouse mode binds Normal <RightMouse> to clickable Leader Menu")
  assert_true(type(rm_imap) == "table" and tostring(rm_imap.desc or ""):find("Leader Menu", 1, true) ~= nil, "mouse mode binds Insert <RightMouse> to clickable Leader Menu")
  assert_true(type(rm_vmap) == "table" and tostring(rm_vmap.desc or ""):find("Leader Menu", 1, true) ~= nil, "mouse mode binds Visual <RightMouse> to clickable Leader Menu")

  -- Right-click Leader Menu opens root groups, drills into a group, goes back, and includes selection actions when selection passed
  local ctx_menu = require("avim.ui.context_menu")
  local cm_win, cm_buf = ctx_menu.open({ selection = "hello world", l1 = 1, l2 = 1 })
  assert_true(vim.api.nvim_win_is_valid(cm_win) and vim.api.nvim_buf_is_valid(cm_buf), "right-click Leader Menu opens floating window")
  local cm_root_txt = table.concat(vim.api.nvim_buf_get_lines(cm_buf, 0, -1, false), "\n")
  assert_true(cm_root_txt:find("Send to Agent", 1, true) ~= nil, "Leader Menu shows concise Visual selection actions")
  assert_true(cm_root_txt:find("+Agent", 1, true) ~= nil and cm_root_txt:find("+Workflow", 1, true) ~= nil, "Leader Menu lists core Leader groups")
  -- Press `a` hotkey inside popup to drill into +Agent submenu, then `<BS>` to go back to root
  vim.api.nvim_feedkeys("a", "x", false)
  local cm_sub_txt = table.concat(vim.api.nvim_buf_get_lines(cm_buf, 0, -1, false), "\n")
  assert_true(cm_sub_txt:find("Back", 1, true) ~= nil and cm_sub_txt:find("Default", 1, true) ~= nil and cm_sub_txt:find("␣a␣", 1, true) ~= nil, "Leader Menu drills into concise which-key +Agent submenu")
  vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<BS>", true, false, true), "x", false)
  local cm_back_txt = table.concat(vim.api.nvim_buf_get_lines(cm_buf, 0, -1, false), "\n")
  assert_true(cm_back_txt:find("+Workflow", 1, true) ~= nil, "Leader Menu <BS> returns cleanly to root")
  ctx_menu.close()
  assert_true(not vim.api.nvim_win_is_valid(cm_win), "Leader Menu closes cleanly")

  -- Entering a real editable file buffer in Mouse mode qualifies for auto-Insert; Dashboard stays Normal
  local edit_file = tmp_proj .. "/mouse_edit.lua"
  vim.fn.writefile({ "local x = 1" }, edit_file)
  vim.cmd("edit " .. vim.fn.fnameescape(edit_file))
  local edit_buf = vim.api.nvim_get_current_buf()
  assert_eq(mode_mod.should_auto_insert(), true, "mouse mode enables auto-Insert on editable file buffer")
  local mouse_aus = vim.api.nvim_get_autocmds({ group = "avim_mouse_mode" })
  assert_true(#mouse_aus >= 2, "mouse mode registers BufEnter/WinEnter auto-Insert autocmds")
  dash.open({ cockpit = false })
  assert_eq(mode_mod.should_auto_insert(), false, "mouse mode does NOT auto-Insert on Dashboard")
  pcall(vim.api.nvim_buf_delete, edit_buf, { force = true })

  mode_mod.apply("vim", { persist = false, silent = true })
  assert_eq(mode_mod.current(), "vim", "active mode reports vim after switch")
  assert_eq(#vim.api.nvim_get_autocmds({ group = "avim_mouse_mode" }), 0, "switching back to vim mode clears mouse auto-Insert autocmds")
  local cs_after = vim.fn.maparg("<C-s>", "n", false, true)
  assert_eq(cs_after.desc, "user custom save", "switching back to vim mode does not delete user <C-s> mapping")
  assert_eq(vim.fn.maparg("<C-z>", "n"), "", "switching back to vim mode removes module-owned <C-z> mapping")
  assert_eq(vim.fn.maparg("<LeftRelease>", "n"), "", "switching back to vim mode removes module-owned <LeftRelease> mapping")
  assert_eq(vim.fn.maparg("<RightMouse>", "n"), "", "switching back to vim mode removes module-owned <RightMouse> mapping")
  pcall(vim.keymap.del, "n", "<C-s>")
  mode_mod._reset_for_test()

  -- 10. agent.send_or_open passes initial prompt to ab.open and reports "queued" when opening a new Agent
  local orig_ab_open = ab.open
  local seen_open_opts = nil
  local saved_spawned = spawned
  spawned = {}
  ab.open = function(_, oopts)
    seen_open_opts = oopts
    local b = vim.api.nvim_create_buf(false, true)
    return b
  end
  local so_ok, so_status = ag.send_or_open("@app.lua ", { submit = false, root = tmp_proj })
  ab.open = orig_ab_open
  spawned = saved_spawned
  assert_eq(so_ok, true, "send_or_open returns true on cold open")
  assert_eq(so_status, "queued", "send_or_open reports 'queued' instead of 'sent' on cold open")
  assert_true(seen_open_opts ~= nil and seen_open_opts.prompt == "@app.lua ", "send_or_open delegates prompt to agent-buffer ready gate")

  -- 11. Bottom terminal (<C-/> / <leader>ft) shows at bottom without dismissing Dashboard,
  --     hides on second toggle or `q`, and Explorer help popup (`?`) opens & closes cleanly
  local km_mod = require("avim.core.keymaps")
  assert_true(km_mod.has_keymap("t", "<Esc><Esc>"), "Terminal mode <Esc><Esc> mapped")
  assert_true(km_mod.has_keymap("t", "<C-h>"), "Terminal mode <C-h> window nav mapped")
  assert_true(km_mod.has_keymap("n", "<leader>ft"), "<leader>ft bottom terminal toggle mapped")

  vim.cmd("tabnew")
  dash.open({ cockpit = true })
  local wins_before_term = count_normal_wins(0)
  local orig_shell = vim.o.shell
  local is_win = vim.fn.has("win32") == 1 or vim.fn.has("win64") == 1
  local keepalive_shell = vim.fn.tempname() .. (is_win and ".cmd" or ".sh")
  if is_win then
    vim.fn.writefile({
      ("@\"%s\" --headless -u NONE -c \"lua vim.wait(10000, function() return false end)\" -c qa"):format(vim.v.progpath),
    }, keepalive_shell)
  else
    vim.fn.writefile({
      "#!/bin/sh",
      ("exec \"%s\" --headless -u NONE -c 'lua vim.wait(10000, function() return false end)' -c qa"):format(vim.v.progpath),
    }, keepalive_shell)
    vim.fn.setfperm(keepalive_shell, "rwxr-xr-x")
  end
  vim.o.shell = keepalive_shell
  local term_buf_open = nil
  local ok_term_test, term_test_err = pcall(function()
    km_mod.toggle_terminal()
    vim.wait(80, function() return false end, 20)
    local term_win_open = vim.api.nvim_get_current_win()
    term_buf_open = vim.api.nvim_win_get_buf(term_win_open)
    assert_eq(vim.b[term_buf_open].avim_bottom_term, true, "bottom terminal buffer flagged with avim_bottom_term")
    assert_eq(count_normal_wins(0), wins_before_term + 1, "bottom terminal splits below without dismissing Dashboard")
    -- Pressing `q` in Normal mode hides bottom terminal (never quits aVim)
    local q_map = vim.fn.maparg("q", "n", false, true)
    assert_true(type(q_map) == "table" and type(q_map.callback) == "function", "bottom terminal maps buffer-local `q` to hide")
    km_mod.toggle_terminal()
    assert_eq(count_normal_wins(0), wins_before_term, "second toggle_terminal hides bottom terminal cleanly")
    assert_true(vim.api.nvim_buf_is_valid(term_buf_open), "hidden bottom terminal stays alive in background")
  end)
  if term_buf_open and vim.api.nvim_buf_is_valid(term_buf_open) then
    local jid = vim.b[term_buf_open].terminal_job_id
    if type(jid) == "number" and jid > 0 then
      pcall(vim.fn.jobstop, jid)
      pcall(vim.fn.jobwait, { jid }, 500)
    end
    pcall(vim.api.nvim_buf_delete, term_buf_open, { force = true })
  end
  vim.o.shell = orig_shell
  pcall(vim.fn.delete, keepalive_shell)
  pcall(vim.cmd, "tabclose!")
  if not ok_term_test then
    error(term_test_err)
  end

  -- Explorer `?` help popup opens and closes cleanly
  local exp_mod = require("avim.explorer")
  local eh_win, eh_buf = exp_mod.show_help()
  assert_true(vim.api.nvim_win_is_valid(eh_win) and vim.api.nvim_buf_is_valid(eh_buf), "Explorer `?` help popup opens")
  local eh_txt = table.concat(vim.api.nvim_buf_get_lines(eh_buf, 0, -1, false), "\n")
  assert_true(eh_txt:find("h / ←", 1, true) ~= nil and eh_txt:find("l / ↵", 1, true) ~= nil, "Explorer help documents h/l folder navigation")
  pcall(vim.api.nvim_win_close, eh_win, true)

  -- 12. Mode layout lifecycle (Dashboard -> Agent Mode -> Workflow Mode -> exit_layout -> single-window Dashboard)
  local function tab_ft_set(tab)
    local out = {}
    for _, w in ipairs(vim.api.nvim_tabpage_list_wins(tab)) do
      if vim.api.nvim_win_is_valid(w) and vim.api.nvim_win_get_config(w).relative == "" then
        local b = vim.api.nvim_win_get_buf(w)
        if vim.api.nvim_buf_is_valid(b) then
          out[vim.bo[b].filetype] = (out[vim.bo[b].filetype] or 0) + 1
        end
      end
    end
    return out
  end

  pcall(vim.cmd, "tabonly!")
  vim.cmd("enew")
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if b ~= vim.api.nvim_get_current_buf() and vim.api.nvim_buf_is_valid(b) and vim.bo[b].buflisted then
      pcall(vim.api.nvim_buf_delete, b, { force = true })
    end
  end
  vim.o.columns = 160
  vim.o.lines = 44
  local modes_mod = require("avim.ui.modes")
  local lc_tab = vim.api.nvim_get_current_tabpage()
  dash.open()
  assert_eq(tab_ft_set(lc_tab)["avim-dashboard"], 1, "lifecycle: initial minimalist Dashboard open")
  assert_eq(count_normal_wins(lc_tab), 1, "lifecycle: minimalist Dashboard uses single window")

  -- Enter Agent Mode -> left Agent Dock + right Agent pane (no inner horizontal bar)
  local orig_ab_open2 = ab.open
  local launched_agent_buf = nil
  ab.open = function()
    local b = vim.api.nvim_create_buf(true, false)
    vim.api.nvim_buf_set_name(b, tmp_proj .. "/mock_agent_session")
    vim.api.nvim_set_current_buf(b)
    launched_agent_buf = b
    return b
  end
  modes_mod.open_agent({ root = tmp_proj })
  ab.open = orig_ab_open2
  vim.wait(80, function() return false end, 20)
  assert_eq(vim.t[lc_tab].avim_mode, "agent", "lifecycle: active mode is agent")
  assert_eq(tab_ft_set(lc_tab)["avim-agent-dock"], 1, "lifecycle: Agent mode opens left Agent List")
  local _, ad_buf = dock.find_win()
  local ad_txt = table.concat(vim.api.nvim_buf_get_lines(ad_buf, 0, -1, false), "\n")
  assert_true(ad_txt:find("────", 1, true) == nil, "CLI Agents box has no inner horizontal divider bar")

  -- Switch directly from Agent Mode -> Workflow Mode cleanly in-place
  local tmp_sdd_clean = vim.fn.tempname()
  vim.fn.mkdir(tmp_sdd_clean, "p")
  spawned = {}
  modes_mod.open_workflow({ root = tmp_sdd_clean, workflow = "sdd" })
  vim.wait(80, function() return false end, 20)
  assert_eq(vim.t[lc_tab].avim_mode, "workflow", "lifecycle: switched cleanly to workflow mode")
  assert_eq(tab_ft_set(lc_tab)["avim-agent-dock"], nil, "lifecycle: switching to Workflow closes Agent List")
  assert_eq(tab_ft_set(lc_tab)["avim-workflow-dock"], 1, "lifecycle: Workflow mode opens left Workflow List")
  local _, wf_buf_chk = require("avim.ui.workflow_dock").find_win()
  local wf_txt = table.concat(vim.api.nvim_buf_get_lines(wf_buf_chk, 0, -1, false), "\n")
  assert_true(wf_txt:find("────", 1, true) == nil, "Workflows box has no inner horizontal divider bar")

  -- Whole-layout exit (<leader>h / :AVimModeExit) collapses all panes back to single-window Dashboard
  modes_mod.exit_layout()
  assert_eq(vim.t[lc_tab].avim_mode, nil, "lifecycle: exit_layout clears tab mode")
  assert_eq(count_normal_wins(lc_tab), 1, "lifecycle: exit_layout leaves 1 clean window")
  assert_eq(tab_ft_set(lc_tab)["avim-dashboard"], 1, "lifecycle: exit_layout returns to minimalist Dashboard")
  if launched_agent_buf and vim.api.nvim_buf_is_valid(launched_agent_buf) then
    pcall(vim.api.nvim_buf_delete, launched_agent_buf, { force = true })
  end
  vim.fn.delete(tmp_sdd_clean, "rf")

  -- Cross-project Coding layout: never reuse an open file buffer from another project root
  local foreign_dir = vim.fn.tempname()
  local target_dir = vim.fn.tempname()
  vim.fn.mkdir(foreign_dir, "p")
  vim.fn.mkdir(target_dir, "p")
  vim.fn.writefile({ "# Foreign" }, foreign_dir .. "/README.md")
  vim.fn.writefile({ "# Target" }, target_dir .. "/README.md")
  local foreign_buf = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_buf_set_name(foreign_buf, foreign_dir .. "/README.md")
  local orig_ab_open3 = ab.open
  ab.open = function() return nil end
  modes_mod.open_code({ root = target_dir })
  ab.open = orig_ab_open3
  local center_path = require("avim.core.platform").normalize(vim.api.nvim_buf_get_name(0))
  assert_eq(center_path, require("avim.core.platform").normalize(target_dir .. "/README.md"), "Coding layout opens current project's file instead of foreign project buffer")
  assert_eq(vim.api.nvim_buf_is_valid(foreign_buf), true, "foreign project buffer stays untouched in buffer list")
  modes_mod.exit_layout()
  pcall(vim.api.nvim_buf_delete, foreign_buf, { force = true })
  vim.fn.delete(foreign_dir, "rf")
  vim.fn.delete(target_dir, "rf")

  -- Re-entering Coding layout while already in Coding layout (even in an empty directory with active UI)
  -- stays idempotent and never lets open_if_empty replace the editing pane with Dashboard
  local empty_code_dir = vim.fn.tempname()
  vim.fn.mkdir(empty_code_dir, "p")
  local orig_list_uis_re = vim.api.nvim_list_uis
  vim.api.nvim_list_uis = function() return { {} } end
  dash.open()
  modes_mod.open_code({ root = empty_code_dir })
  vim.wait(80, function() return false end, 15)
  local first_code_win = vim.api.nvim_get_current_win()
  local first_code_buf = vim.api.nvim_win_get_buf(first_code_win)
  assert_true(vim.bo[first_code_buf].filetype ~= "avim-dashboard", "initial Coding layout in empty dir does not show Dashboard")
  modes_mod.open_code({ root = empty_code_dir })
  vim.wait(80, function() return false end, 15)
  local second_code_buf = vim.api.nvim_win_get_buf(vim.api.nvim_get_current_win())
  assert_true(vim.bo[second_code_buf].filetype ~= "avim-dashboard", "re-entering Coding layout keeps edit buffer instead of hijacking to Dashboard")
  assert_eq(second_code_buf, first_code_buf, "re-entering Coding layout preserves current editing buffer idempotently")
  vim.api.nvim_list_uis = orig_list_uis_re
  modes_mod.exit_layout()
  vim.fn.delete(empty_code_dir, "rf")

  -- 13. Left-first atomic layout ordering, defer_insert forwarding, notify buffering, and noice mini routing
  local order_dir = vim.fn.tempname()
  vim.fn.mkdir(order_dir, "p")
  vim.fn.writefile({ "# Ordering" }, order_dir .. "/README.md")

  -- Coding layout opens left Explorer BEFORE loading the right edit file
  local code_order = {}
  local fs_mod = require("avim.core.fs")
  local orig_exp_open = exp_mod.open_sidebar
  local orig_fs_open = fs_mod.open_file
  exp_mod.open_sidebar = function(o)
    code_order[#code_order + 1] = "sidebar"
    return orig_exp_open(o)
  end
  fs_mod.open_file = function(p, w)
    code_order[#code_order + 1] = "file"
    return orig_fs_open(p, w)
  end
  modes_mod.open_code({ root = order_dir })
  exp_mod.open_sidebar = orig_exp_open
  fs_mod.open_file = orig_fs_open
  assert_eq(code_order[1], "sidebar", "Coding layout anchors left File Tree before loading edit buffer")
  assert_eq(code_order[2], "file", "Coding layout loads edit buffer into right pane after File Tree")
  modes_mod.exit_layout()

  -- Bare <leader>la and <leader>lw NEVER auto-spawn a surprise CLI process when none is running
  local bare_spawned = 0
  local orig_ab_open_bare = ab.open
  local orig_ab_new_bare = ab.new
  local orig_ap_launch_bare = ap.launch
  ab.open = function() bare_spawned = bare_spawned + 1; return nil end
  ab.new = function() bare_spawned = bare_spawned + 1; return nil end
  ap.launch = function() bare_spawned = bare_spawned + 1; return nil end
  spawned = {}
  modes_mod.open_agent({ root = order_dir })
  assert_eq(bare_spawned, 0, "bare open_agent does not auto-spawn a CLI process when none is running")
  assert_eq(vim.bo[vim.api.nvim_get_current_buf()].filetype, dock.FILETYPE, "bare open_agent focuses left CLI Agents sidebar")
  modes_mod.open_workflow({ root = order_dir })
  assert_eq(bare_spawned, 0, "bare open_workflow does not auto-spawn Wiki/SDD when none is running")
  assert_eq(vim.bo[vim.api.nvim_get_current_buf()].filetype, require("avim.ui.workflow_dock").FILETYPE, "bare open_workflow focuses left Workflows sidebar")
  modes_mod.exit_layout()
  ab.open = orig_ab_open_bare
  ab.new = orig_ab_new_bare
  ap.launch = orig_ap_launch_bare

  -- Agent layout with explicit profile opens left Agent Dock BEFORE calling ab.open/ab.new(..., { defer_insert = true })
  local agent_order = {}
  local seen_agent_defer = nil
  local orig_ad_open = dock.open
  local orig_ab_open4 = ab.open
  local orig_ab_new4 = ab.new
  dock.open = function(o)
    agent_order[#agent_order + 1] = "dock"
    return orig_ad_open(o)
  end
  local function mock_agent_launch(_, o)
    agent_order[#agent_order + 1] = "agent"
    seen_agent_defer = o and o.defer_insert
    local b = vim.api.nvim_create_buf(true, false)
    vim.api.nvim_set_current_buf(b)
    return b
  end
  ab.open = mock_agent_launch
  ab.new = mock_agent_launch
  modes_mod.open_agent({ root = order_dir, profile = "claude" })
  local order_ag_buf = vim.api.nvim_get_current_buf()
  dock.open = orig_ad_open
  ab.open = orig_ab_open4
  ab.new = orig_ab_new4
  assert_eq(agent_order[1], "dock", "Agent layout pins left Agent Dock before spawning Agent")
  assert_eq(agent_order[2], "agent", "Agent layout opens Agent buffer after left Agent Dock")
  assert_eq(seen_agent_defer, true, "Agent layout passes defer_insert=true to ab.open during atomic build")
  assert_eq(modes_mod.toggle_sidebar(), false, "<leader>e hides Agent List inside Agent layout")
  assert_eq(dock.find_win(), nil, "Agent List closed by toggle_sidebar")
  assert_eq(modes_mod.toggle_sidebar(), true, "<leader>e reopens Agent List inside Agent layout")
  local ad_reopen_win = dock.find_win()
  assert_true(ad_reopen_win ~= nil and vim.api.nvim_win_get_position(ad_reopen_win)[2] == 0, "reopened Agent List stays pinned on the left")
  modes_mod.exit_layout()
  if vim.api.nvim_buf_is_valid(order_ag_buf) then
    pcall(vim.api.nvim_buf_delete, order_ag_buf, { force = true })
  end

  -- Workflow layout opens left Workflow Dock BEFORE ap.launch, forwards defer_insert=true, and buffers vim.notify
  local wf_dock = require("avim.ui.workflow_dock")
  local wf_order = {}
  local seen_wf_defer = nil
  local mid_notify_ran = false
  local orig_wd_open = wf_dock.open
  local orig_ap_launch = ap.launch
  local orig_notify_wf = vim.notify
  vim.notify = function()
    mid_notify_ran = true
  end
  wf_dock.open = function(o)
    wf_order[#wf_order + 1] = "dock"
    return orig_wd_open(o)
  end
  ap.launch = function(name, o)
    wf_order[#wf_order + 1] = "launch"
    seen_wf_defer = o and o.defer_insert
    vim.notify("mid-transition notice", vim.log.levels.INFO)
    assert_eq(mid_notify_ran, false, "vim.notify is buffered during with_atomic_layout to prevent cmdheight=0 Hit-Enter")
    return orig_ap_launch(name, o)
  end
  spawned = {}
  modes_mod.open_workflow({ root = order_dir, workflow = "sdd" })
  wf_dock.open = orig_wd_open
  ap.launch = orig_ap_launch
  vim.notify = orig_notify_wf
  assert_eq(wf_order[1], "dock", "Workflow layout pins left Workflow Dock before launching Workflow Agent")
  assert_eq(wf_order[2], "launch", "Workflow layout launches Workflow Agent after left Workflow Dock")
  assert_eq(seen_wf_defer, true, "Workflow layout forwards defer_insert=true into ap.launch")
  assert_eq(mid_notify_ran, true, "buffered notifications flush cleanly after atomic layout finishes")
  assert_eq(modes_mod.toggle_sidebar(), false, "<leader>e hides Workflow List inside Workflow layout")
  assert_eq(wf_dock.find_win(), nil, "Workflow List closed by toggle_sidebar")
  assert_eq(wf_dock.toggle(), true, "<leader>wl reopens Workflow List inside Workflow layout")
  local wd_reopen_win = wf_dock.find_win()
  assert_true(wd_reopen_win ~= nil and vim.api.nvim_win_get_position(wd_reopen_win)[2] == 0, "reopened Workflow List stays pinned on the left")
  modes_mod.exit_layout()
  vim.fn.delete(order_dir, "rf")

  -- Noice plugin spec routes cmdheight=0 messages & notify to non-blocking mini view; snacks pre-warms on VeryLazy
  local noice_spec = require("avim.plugins.noice")[1]
  local noice_opts = noice_spec.opts(noice_spec, {})
  assert_eq(noice_opts.messages.enabled, true, "noice routes messages to prevent cmdheight=0 Hit-Enter")
  assert_eq(noice_opts.messages.view, "mini", "noice uses compact mini view for messages")
  assert_eq(noice_opts.notify.enabled, true, "noice routes vim.notify to prevent cmdheight=0 Hit-Enter")
  assert_eq(noice_opts.notify.view, "mini", "noice uses compact mini view for notify")
  assert_true(type(noice_opts.views.mini) == "table", "noice defines mini view styling")
  local exp_spec = require("avim.plugins.snacks")[1]
  assert_eq(exp_spec.event, "VeryLazy", "snacks.nvim pre-warms on VeryLazy to avoid cold-load stutter on Coding layout")
  local sn_opts = exp_spec.opts(exp_spec, {})
  assert_eq(sn_opts.lazygit.enabled, true, "snacks.lazygit enabled by default")
  assert_eq(sn_opts.lazygit.win.position, "float", "snacks.lazygit opens as a centered floating popup")
  assert_eq(sn_opts.terminal.win, nil, "snacks.terminal leaves global win.position unset so floating CLI commands stay float")
  assert_eq(sn_opts.scratch.enabled, true, "snacks.scratch enabled by default")

  -- Quit confirmation card uses symmetric Y Quit / N Cancel labels when no modified buffers exist
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_valid(b) and vim.bo[b].buftype == "" and vim.bo[b].modified then
      vim.bo[b].modified = false
    end
  end
  local orig_list_uis_q = vim.api.nvim_list_uis
  local orig_confirm_q = dialogs.confirm
  local seen_quit_opts = nil
  vim.api.nvim_list_uis = function() return { {} } end
  dialogs.confirm = function(qopts)
    seen_quit_opts = qopts
  end
  require("avim.core.keymaps").quit_avim()
  vim.api.nvim_list_uis = orig_list_uis_q
  dialogs.confirm = orig_confirm_q
  assert_true(type(seen_quit_opts) == "table" and #seen_quit_opts.choices == 2, "quit_avim presents two choices when clean")
  assert_eq(seen_quit_opts.choices[1].key, "y", "quit choice uses Y hotkey")
  assert_eq(seen_quit_opts.choices[1].label, "Quit", "quit choice uses crisp 'Quit' label")
  assert_eq(seen_quit_opts.choices[2].key, "n", "cancel choice uses N hotkey")
  assert_eq(seen_quit_opts.choices[2].label, "Cancel", "cancel choice uses symmetric 'Cancel' label")
  -- Winbar must NOT bind TextChangedI (per-keystroke insert overhead); uses BufModifiedSet + AgentBufferActivity
  local wb_aus = vim.api.nvim_get_autocmds({ group = "avim_winbar_sync" })
  for _, au in ipairs(wb_aus) do
    assert_true(au.event ~= "TextChangedI" and au.event ~= "TextChanged", "winbar avoids per-keystroke TextChanged/TextChangedI")
  end

  -- 14. Clean top chrome: BufferLine excludes terminal buffers, Winbar uses calm Agent labels,
  --     and PaneGroup skips already-visible split helpers so Winbar never duplicates or overflows
  local bl_spec = require("avim.plugins.bufferline")[1]
  local bl_opts = bl_spec.opts(bl_spec, {})
  assert_eq(bl_opts.options.always_show_bufferline, false, "BufferLine stays hidden when fewer than 2 real files are open")
  local fake_file_b = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_buf_set_name(fake_file_b, tmp_proj .. "/clean_tab.lua")
  assert_eq(bl_opts.options.custom_filter(fake_file_b), true, "BufferLine keeps real editable file buffers")
  local ghost_unnamed_b = vim.api.nvim_create_buf(true, false)
  assert_eq(bl_opts.options.custom_filter(ghost_unnamed_b), false, "BufferLine hides unmodified [No Name] buffer")
  pcall(vim.api.nvim_buf_delete, ghost_unnamed_b, { force = true })
  local wb_mod = require("avim.ui.winbar")
  local wb_ag_buf = vim.api.nvim_create_buf(false, true)
  spawned[#spawned + 1] = { profile = "claude", opts = { cwd = tmp_proj }, bufnr = wb_ag_buf }
  vim.b[wb_ag_buf].avim_agent_role = "auditor"
  assert_eq(bl_opts.options.custom_filter(wb_ag_buf), false, "BufferLine excludes Agent buffers to prevent double tab bars")
  assert_eq(wb_mod.buffer_label(wb_ag_buf), "Auditor · claude", "Winbar formats calm role + profile label instead of verbose agent:...@N [running]")
  local lg_term_buf = vim.api.nvim_create_buf(false, true)
  vim.b[lg_term_buf].snacks_terminal = { cmd = { "lazygit" } }
  assert_eq(wb_mod.buffer_label(lg_term_buf), "LazyGit", "statusline/winbar formats snacks lazygit terminal as LazyGit")
  vim.b[lg_term_buf].snacks_terminal = {}
  assert_eq(wb_mod.buffer_label(lg_term_buf), "Terminal", "statusline/winbar formats snacks shell terminal as Terminal")
  pcall(vim.api.nvim_buf_delete, lg_term_buf, { force = true })

  -- PaneGroup Winbar renders consistent Role · cli labels, spawn flash (✦), breathing busy light (● / ◉),
  -- done (✓), error (✕), omits cryptic [g/]g hints, and auto-detaches when window switches to unrelated buffer
  vim.cmd("tabnew")
  local pg_win = vim.api.nvim_get_current_win()
  local pg_main = vim.api.nvim_create_buf(false, true)
  local pg_sub = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_win_set_buf(pg_win, pg_main)
  local orig_st_pg = ab.status
  local sub_state = { bufnr = pg_sub, profile = "pi", status = "running", running = true, busy = true, cwd = tmp_proj }
  ab.status = function(b)
    if b == pg_main then return { bufnr = pg_main, profile = "agy", status = "running", running = true, busy = false, cwd = tmp_proj } end
    if b == pg_sub then return sub_state end
    return orig_st_pg(b)
  end
  local anim_grp = pg.attach_agent_group(pg_win, pg_main, { root = tmp_proj, label = "Main · agy", title = "SDD · Team" })
  vim.api.nvim_exec_autocmds("User", { pattern = "AgentBufferOpen", data = { bufnr = pg_sub, profile = "pi" } })
  vim.wait(80, function() return #anim_grp.members >= 2 end, 10)
  assert_eq(anim_grp.members[2].label, "Sub · pi", "untagged sub-agent uses consistent Role · cli format (Sub · pi)")
  local wb_spawn = pg.render_winbar(pg_win)
  assert_true(wb_spawn:find("AVimWinbarAgentSpawn", 1, true) ~= nil and wb_spawn:find("✦", 1, true) ~= nil, "newly spawned background helper flashes ✦ with AVimWinbarAgentSpawn")
  assert_true(wb_spawn:find("[g/]g", 1, true) == nil and wb_spawn:find("z split", 1, true) == nil, "Winbar omits cryptic [g/]g and z split hints")
  -- After spawn flash completes, busy background helper alternates ● (Bright) and ◉ (Dim) breathing dot
  anim_grp.members[2].spawned_at = 0
  anim_grp.pulse_phase = 0
  local wb_busy0 = pg.render_winbar(pg_win)
  assert_true(wb_busy0:find("AVimWinbarAgentBusyBright", 1, true) ~= nil and wb_busy0:find("●", 1, true) ~= nil, "working helper renders bright breathing dot on even phase")
  anim_grp.pulse_phase = 1
  local wb_busy1 = pg.render_winbar(pg_win)
  assert_true(wb_busy1:find("AVimWinbarAgentBusyDim", 1, true) ~= nil and wb_busy1:find("◉", 1, true) ~= nil, "working helper renders soft breathing dot on odd phase")
  -- Exited states distinguish clean completion (✓) vs failure (✕)
  sub_state = { bufnr = pg_sub, profile = "pi", status = "exited", running = false, busy = false, exit_code = 0, cwd = tmp_proj }
  local wb_done = pg.render_winbar(pg_win)
  assert_true(wb_done:find("AVimWinbarAgentDone", 1, true) ~= nil and wb_done:find("✓", 1, true) ~= nil, "completed helper shows green ✓")
  sub_state = { bufnr = pg_sub, profile = "pi", status = "exited", running = false, busy = false, exit_code = 1, cwd = tmp_proj }
  local wb_err = pg.render_winbar(pg_win)
  assert_true(wb_err:find("AVimWinbarAgentErr", 1, true) ~= nil and wb_err:find("✕", 1, true) ~= nil, "failed helper shows red ✕")
  -- Replacing the window buffer with an unrelated edit buffer auto-detaches the stale PaneGroup
  -- and collapses local winbar on empty unnamed unmodified buffers (global winbar stays empty)
  assert_eq(vim.go.winbar, "", "global winbar stays empty so opted-out windows collapse row 0 completely")
  assert_true(vim.wo[pg_win].winbar ~= "", "active PaneGroup window sets local WinBar expression")
  local unrelated_buf = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_win_set_buf(pg_win, unrelated_buf)
  assert_eq(pg.render_winbar(pg_win), nil, "stale PaneGroup auto-detaches when window switches to unrelated buffer")
  assert_eq(pg.for_win(pg_win), nil, "detached PaneGroup removed from window map")
  wb_mod.sync_win(pg_win)
  assert_eq(vim.wo[pg_win].winbar, "", "empty unnamed unmodified buffer collapses local WinBar to empty string")
  vim.o.showtabline = 0
  vim.api.nvim_win_set_buf(pg_win, fake_file_b)
  wb_mod.sync_win(pg_win)
  assert_true(vim.wo[pg_win].winbar ~= "", "real named file window shows local WinBar when BufferLine is hidden")
  -- Sidebar File Tree (snacks_layout_box) shares the exact flat EXPLORER header bar style
  -- with CLI AGENTS & WORKFLOWS, adds a 1-row dark breathing gap above search input, and syncs on_show
  local exp_opts = exp_spec.opts(exp_spec, {})
  local exp_src = exp_opts.picker.sources.explorer
  assert_eq(exp_src.focus, "list", "snacks.explorer defaults focus to tree list rather than search input")
  assert_eq(type(exp_src.on_show), "function", "snacks.explorer syncs EXPLORER header immediately on_show")
  assert_eq(type(exp_src.layout.layout[1].border), "table", "snacks.explorer input uses top spacer + bottom hairline border")

  -- Opening sidebar Explorer unfocused preserves focus="list" with enter=false so <C-h> lands in the tree list,
  -- and on_show redirects root WinEnter away from input back to list in Normal mode
  do
    local orig_snacks_exp = package.loaded["snacks"]
    local seen_sidebar_open = nil
    package.loaded["snacks"] = {
      explorer = {
        open = function(o)
          seen_sidebar_open = o
        end,
      },
      picker = {
        get = function()
          return {}
        end,
      },
    }
    assert_eq(exp_mod.open_sidebar({ root = tmp_proj, focus = false }), true, "open_sidebar succeeds with mocked snacks")
    assert_eq(seen_sidebar_open.focus, "list", "open_sidebar keeps focus='list' instead of focus=false")
    assert_eq(seen_sidebar_open.enter, false, "open_sidebar uses enter=false to avoid stealing focus on initial open")
    seen_sidebar_open = nil
    assert_eq(exp_mod.open_sidebar({ root = tmp_proj, focus = true }), true, "open_sidebar(focus=true) succeeds")
    assert_eq(seen_sidebar_open.focus, "list", "open_sidebar(focus=true) keeps focus='list'")
    assert_eq(seen_sidebar_open.enter, true, "open_sidebar(focus=true) passes enter=true")
    package.loaded["snacks"] = orig_snacks_exp

    vim.cmd("vsplit")
    local mock_input_win = vim.api.nvim_get_current_win()
    vim.cmd("vsplit")
    local mock_list_win = vim.api.nvim_get_current_win()
    local root_winenter_cb = nil
    local focused_target = nil
    local mock_picker = {
      closed = false,
      layout = {
        root = {
          win = pg_win,
          opts = {},
          on = function(_, ev, cb)
            if ev == "WinEnter" then
              root_winenter_cb = cb
            end
          end,
        },
      },
      input = { win = { win = mock_input_win } },
      list = { win = { win = mock_list_win } },
      focus = function(_, target)
        focused_target = target
        if target == "list" then
          vim.api.nvim_set_current_win(mock_list_win)
        end
      end,
    }
    exp_src.on_show(mock_picker)
    assert_eq(type(root_winenter_cb), "function", "on_show registers layout.root WinEnter guard")
    vim.api.nvim_set_current_win(mock_input_win)
    root_winenter_cb()
    assert_eq(focused_target, "list", "layout.root WinEnter redirects search input focus to tree list")
    assert_eq(vim.api.nvim_get_current_win(), mock_list_win, "current window moved to explorer tree list")
    pcall(vim.api.nvim_win_close, mock_list_win, true)
    pcall(vim.api.nvim_win_close, mock_input_win, true)
  end
  vim.api.nvim_set_current_win(pg_win)
  local exp_box_buf = vim.api.nvim_create_buf(false, true)
  vim.bo[exp_box_buf].filetype = "snacks_layout_box"
  vim.api.nvim_win_set_buf(pg_win, exp_box_buf)
  vim.o.showtabline = 0
  wb_mod.sync_win(pg_win)
  assert_true(vim.wo[pg_win].winbar ~= "", "snacks_layout_box shows flat EXPLORER WinBar when BufferLine is hidden")
  vim.g.statusline_winid = pg_win
  local exp_wb = wb_mod.render()
  vim.g.statusline_winid = nil
  assert_true(exp_wb:find("EXPLORER", 1, true) ~= nil, "snacks_layout_box WinBar renders EXPLORER title")
  vim.o.showtabline = 2
  wb_mod.sync_win(pg_win)
  assert_eq(vim.wo[pg_win].winbar, "", "snacks_layout_box hands EXPLORER over to BufferLine offset when showtabline == 2")
  local exp_list_buf = vim.api.nvim_create_buf(false, true)
  vim.bo[exp_list_buf].filetype = "snacks_picker_list"
  vim.api.nvim_win_set_buf(pg_win, exp_list_buf)
  vim.o.showtabline = 0
  wb_mod.sync_win(pg_win)
  assert_eq(vim.wo[pg_win].winbar, "", "snacks_picker_list never adds a WinBar inside File Tree")
  pcall(vim.api.nvim_buf_delete, exp_box_buf, { force = true })
  pcall(vim.api.nvim_buf_delete, exp_list_buf, { force = true })
  ab.status = orig_st_pg
  pcall(vim.cmd, "tabclose!")
  pcall(vim.api.nvim_buf_delete, unrelated_buf, { force = true })
  pcall(vim.api.nvim_buf_delete, pg_main, { force = true })
  pcall(vim.api.nvim_buf_delete, pg_sub, { force = true })
  pcall(vim.api.nvim_buf_delete, fake_file_b, { force = true })
  pcall(vim.api.nvim_buf_delete, wb_ag_buf, { force = true })

  -- Workflow mode preserves declarative User Workflow ids instead of forcing back to sdd
  do
    local tmp_uwf_mode = vim.fn.tempname()
    vim.fn.mkdir(tmp_uwf_mode .. "/release-gate", "p")
    vim.fn.writefile({
      '{"label":"Release Gate","role":"main","fresh":false,"supports_mode":false,"layout":"agent"}',
    }, tmp_uwf_mode .. "/release-gate/workflow.json")
    vim.fn.writefile({ "---", "name: release-gate", "description: gate", "---", "# Gate" }, tmp_uwf_mode .. "/release-gate/SKILL.md")
    local prev_uwf_dir = ap.configure().user_workflows_dir
    ap.configure({ user_workflows_dir = tmp_uwf_mode })
    local launched_wf_name = nil
    local orig_wf_open_u = wf.open_workflow
    wf.open_workflow = function(name, o)
      launched_wf_name = name
      return orig_wf_open_u(name, o)
    end
    spawned = {}
    modes_mod.open_workflow({ root = tmp_proj, workflow = "release-gate" })
    wf.open_workflow = orig_wf_open_u
    modes_mod.exit_layout()
    ap.configure({ user_workflows_dir = prev_uwf_dir or vim.NIL })
    vim.fn.delete(tmp_uwf_mode, "rf")
    assert_eq(launched_wf_name, "release-gate", "modes.open_workflow preserves declarative User Workflow instead of resetting to sdd")
  end

  -- 15. Agent List omits Discover, renders Actions, Settings Agents exposes Rescan + Add Custom CLI,
  --     and hot PATH rescan + custom CLI persistence work without restarting Neovim
  local custom_ag = require("avim.agent.custom")
  local plat = require("avim.core.platform")
  local tmp_bin = vim.fn.tempname()
  vim.fn.mkdir(tmp_bin, "p")
  local is_win_ag = vim.fn.has("win32") == 1 or vim.fn.has("win64") == 1
  local path_sep = is_win_ag and ";" or ":"
  local orig_path_env = vim.env.PATH or ""
  vim.env.PATH = tmp_bin .. path_sep .. orig_path_env
  ab.runnable_profiles = orig_ab_runnable

  local ok_ag_test, ag_test_err = pcall(function()
    -- Prime PATH cache before the new binary exists on disk
    plat.invalidate_path_cache()
    if type(ab.refresh_path) == "function" then
      ab.refresh_path()
    end
    assert_eq(plat.resolve_executable("avim_hot_cli"), nil, "newly named binary absent before creation")

    -- Reject nonexistent CLI on add()
    local bad_ok, bad_err = custom_ag.add("definitely_missing_avim_cli_999")
    assert_eq(bad_ok, false, "custom.add rejects binary not found on PATH")
    assert_true(type(bad_err) == "string" and #bad_err > 0, "custom.add returns clear error message")

    -- Drop a brand-new executable into the already-cached PATH dir without changing vim.env.PATH
    local bin_file = tmp_bin .. "/avim_hot_cli" .. (is_win_ag and ".cmd" or "")
    if is_win_ag then
      vim.fn.writefile({ "@echo off", "exit /b 0" }, bin_file)
    else
      vim.fn.writefile({ "#!/bin/sh", "exit 0" }, bin_file)
      vim.fn.setfperm(bin_file, "rwxr-xr-x")
    end

    -- Calling agent.rescan() invalidates cached PATH indexes and discovers the new binary immediately
    ag.rescan()
    assert_true(plat.resolve_executable("avim_hot_cli") ~= nil, "agent.rescan() discovers newly installed binary on unchanged PATH")

    -- Add custom CLI with args -> persisted to agents.json and registered in agent-buffer profiles
    local add_ok, add_entry = custom_ag.add("avim_hot_cli --model fast")
    assert_eq(add_ok, true, "custom.add registers executable CLI with args")
    assert_eq(add_entry.id, "avim_hot_cli", "custom CLI id defaults to binary stem")
    assert_eq(custom_ag.is_custom("avim_hot_cli"), true, "custom CLI tracked in agents.json")
    assert_eq(vim.fn.filereadable(tmp_avim_state .. "/agents.json"), 1, "agents.json written in state dir")
    local prof_after = ab.profile("avim_hot_cli")
    assert_true(type(prof_after) == "table", "custom CLI registered in agent-buffer runtime")
    assert_eq(prof_after.cmd[2], "--model", "custom CLI preserves command flags")

    -- Agent List renders INSTALLED (including custom CLI) + ACTIONS and omits DISCOVER
    vim.cmd("tabnew")
    local d_win, d_buf = dock.open({ side = "left", focus = true })
    assert_true(vim.api.nvim_win_is_valid(d_win) and vim.api.nvim_buf_is_valid(d_buf), "Agent List opens cleanly")
    local d_txt = table.concat(vim.api.nvim_buf_get_lines(d_buf, 0, -1, false), "\n")
    assert_true(d_txt:find("INSTALLED", 1, true) ~= nil, "Agent List renders INSTALLED section")
    assert_true(d_txt:find("avim_hot_cli", 1, true) ~= nil, "Agent List shows added custom CLI")
    assert_true(d_txt:find("ACTIONS", 1, true) ~= nil, "Agent List renders ACTIONS section")
    assert_true(d_txt:find("Add Custom CLI", 1, true) ~= nil, "Agent List includes Add Custom CLI action")
    assert_true(d_txt:find("Rescan PATH", 1, true) ~= nil, "Agent List includes Rescan PATH action")
    assert_true(d_txt:find("Role Settings", 1, true) ~= nil, "Agent List includes Role Settings action")
    assert_true(d_txt:find("DISCOVER", 1, true) == nil, "Agent List omits decorative DISCOVER section")
    pcall(vim.cmd, "tabclose!")

    -- Settings -> Agents renders interactive Rescan Installed CLIs and Add Custom CLI Agent rows
    settings_mod.open({ tab = "agents" })
    local sa_buf = vim.api.nvim_win_get_buf(vim.api.nvim_get_current_win())
    local sa_txt = table.concat(vim.api.nvim_buf_get_lines(sa_buf, 0, -1, false), "\n")
    assert_true(sa_txt:find("Rescan Installed CLIs (PATH)", 1, true) ~= nil, "Settings Agents includes Rescan Installed CLIs")
    assert_true(sa_txt:find("Add Custom CLI Agent", 1, true) ~= nil, "Settings Agents includes Add Custom CLI Agent")
    assert_true(sa_txt:find("avim_hot_cli", 1, true) ~= nil, "Settings Agents reflects added custom CLI")
    settings_mod.close()

    -- Remove custom CLI cleanly from both agents.json and runtime profiles
    assert_eq(custom_ag.remove("avim_hot_cli"), true, "custom.remove removes saved custom CLI")
    assert_eq(custom_ag.is_custom("avim_hot_cli"), false, "removed custom CLI no longer listed")
    assert_eq(ab.profile("avim_hot_cli"), nil, "removed custom CLI unregistered from runtime profiles")
  end)

  -- 14. 1-to-1 Dialog Watch isolation (invisible in foreground lists & PaneGroup, subtle pill icon)
  ;(function()
    ab.runnable_profiles = function()
      return fake_runnable, fake_default
    end
    local orig_ab_kill = ab.kill
    local orig_proj_ws = require("avim.core.project").workspace_root
    require("avim.core.project").workspace_root = function() return tmp_proj end
    local watch_kills = {}
    ab.kill = function(kopts)
      if kopts and kopts.bufnr then
        watch_kills[#watch_kills + 1] = kopts.bufnr
        for i = #spawned, 1, -1 do
          if spawned[i].bufnr == kopts.bufnr then
            table.remove(spawned, i)
          end
        end
      end
      return true
    end

    local watch_target = vim.api.nvim_create_buf(true, true)
    vim.api.nvim_set_current_buf(watch_target)
    spawned[#spawned + 1] = { profile = "claude", opts = { cwd = tmp_proj }, bufnr = watch_target }
    local watch_grp = pg.attach_agent_group(vim.api.nvim_get_current_win(), watch_target, {
      root = tmp_proj,
      label = "Main · claude",
      title = "SDD · Team",
    })
    local ok_w, err_w, w_entry = ap.watch(watch_target, { policy = "auto" })
    assert_eq(ok_w, true, "ap.watch arms 1-to-1 Watch on running Agent: " .. tostring(err_w))
    assert_true(w_entry and type(w_entry.bufnr) == "number", "ap.watch returns Watcher record")
    assert_eq(ag.watched_count(), 1, "ag.watched_count reflects active 1-to-1 Watch")

    -- Background Watcher is completely invisible to foreground lists and target routing
    local fg_list = ag.running()
    for _, item in ipairs(fg_list) do
      assert_true(item.bufnr ~= w_entry.bufnr and not ag.is_watcher(item.bufnr), "ag.running() excludes background Watcher")
    end
    local routed_buf = nil
    ag.with_target(function(b) routed_buf = b end, { root = tmp_proj })
    assert_eq(routed_buf, watch_target, "ag.with_target routes to foreground Agent, never background Watcher")

    -- PaneGroup ignores hidden Watcher AgentBufferOpen (never adopts it as a pill), and shows subtle watch icon on watched pill
    vim.api.nvim_exec_autocmds("User", {
      pattern = "AgentBufferOpen",
      data = { bufnr = w_entry.bufnr, profile = w_entry.watcher, cwd = tmp_proj },
    })
    vim.wait(40, function() return false end, 10)
    assert_eq(#watch_grp.members, 1, "PaneGroup never folds background Watcher into foreground pills")
    local watch_icon = require("avim.ui.icons").get("watch")
    local pill_wb = pg.render_winbar(watch_grp.win)
    assert_true(type(pill_wb) == "string" and pill_wb:find(watch_icon, 1, true) ~= nil, "PaneGroup pill renders subtle watch icon for watched Agent")

    assert_eq(ap.unwatch(watch_target), true, "ap.unwatch stops active Watcher")
    assert_eq(ag.watched_count(), 0, "ag.watched_count returns to 0 after unwatch")
    assert_true(vim.tbl_contains(watch_kills, w_entry.bufnr), "unwatch kills background Watcher process")
    local pill_wb_off = pg.render_winbar(watch_grp.win)
    assert_true(type(pill_wb_off) == "string" and pill_wb_off:find(watch_icon, 1, true) == nil, "PaneGroup pill hides watch icon once unwatched")

    -- ag.toggle_watch resolves focused Agent, prompts policy via dialogs.confirm, and toggles off cleanly
    local orig_confirm = dialogs.confirm
    local confirm_called = false
    dialogs.confirm = function(copts, on_choice)
      confirm_called = true
      on_choice(copts.choices[2])
    end
    vim.api.nvim_set_current_buf(watch_target)
    ag.toggle_watch()
    dialogs.confirm = orig_confirm
    assert_eq(confirm_called, true, "ag.toggle_watch prompts policy via dialogs.confirm")
    local tw_st = ag.watch_status(watch_target)
    assert_true(type(tw_st) == "table" and tw_st.policy == "allow_all", "ag.toggle_watch arms Watcher with chosen policy")
    ag.toggle_watch(watch_target)
    assert_eq(ag.watch_status(watch_target), nil, "ag.toggle_watch stops active Watcher on second call")

    -- :AgentPowersWatch auto command bridges cleanly to target Agent and unwatches on repeat
    vim.cmd("AgentPowersWatch auto")
    local cmd_st = ag.watch_status(watch_target)
    assert_true(type(cmd_st) == "table" and cmd_st.policy == "auto", ":AgentPowersWatch auto arms Watch on current Agent")
    vim.cmd("AgentPowersWatch")
    assert_eq(ag.watch_status(watch_target), nil, ":AgentPowersWatch toggles Watch off cleanly")

    pg.detach(vim.api.nvim_get_current_win())
    pcall(vim.api.nvim_buf_delete, watch_target, { force = true })
    for i = #spawned, 1, -1 do
      if spawned[i].bufnr == watch_target then
        table.remove(spawned, i)
      end
    end
    require("avim.core.project").workspace_root = orig_proj_ws
    ab.kill = orig_ab_kill
  end)()

  -- 15. Per-workflow mode override, PaneGroup for_win(0), and <M-a> hide->show in Workflow & Agent modes
  ;(function()
    -- Per-workflow mode override (workflow_modes) wins over global snap.mode
    roles.set_mode("preset")
    roles.set_workflow_mode("audit", "simple")
    local orig_ap_launch_wm = ap.launch
    local seen_audit_mode = nil
    ap.launch = function(wname, lopts)
      if wname == "audit" then
        seen_audit_mode = lopts and lopts.mode or nil
      end
      return orig_ap_launch_wm(wname, lopts)
    end
    wf.audit({ root = tmp_proj })
    ap.launch = orig_ap_launch_wm
    assert_eq(seen_audit_mode, "simple", "avim.workflow honors per-workflow workflow_modes override")
    pcall(vim.cmd, "tabclose!")

    -- pane_group.for_win(0) resolves current window's PaneGroup
    vim.cmd("tabnew")
    local fw_win = vim.api.nvim_get_current_win()
    local fw_buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_win_set_buf(fw_win, fw_buf)
    local fw_grp = pg.attach_agent_group(fw_win, fw_buf, { root = tmp_proj, label = "Main · claude", title = "Test" })
    assert_eq(pg.for_win(0), fw_grp, "pane_group.for_win(0) resolves current window instead of treating 0 as literal win id")
    pg.detach(fw_win)
    pcall(vim.cmd, "tabclose!")
    pcall(vim.api.nvim_buf_delete, fw_buf, { force = true })

    -- <M-a> toggle_agent stays non-destructive in Workflow & Agent modes (preserving multi-pane / PaneGroup layouts)
    local layout_mod = require("avim.agent.layout")
    layout_mod.reset()
    vim.cmd("tabnew")
    vim.t[0].avim_mode = "workflow"
    local wf_doc_buf = vim.api.nvim_create_buf(true, false)
    vim.api.nvim_buf_set_name(wf_doc_buf, tmp_proj .. "/spec_toggle.md")
    vim.api.nvim_set_current_buf(wf_doc_buf)
    vim.cmd("vsplit")
    local wf_ag_win = vim.api.nvim_get_current_win()
    local wf_ag_buf = vim.api.nvim_create_buf(true, true)
    local wf_hlp_buf = vim.api.nvim_create_buf(false, true)
    vim.b[wf_ag_buf].avim_workflow = "sdd"
    vim.b[wf_ag_buf].avim_origin_mode = "workflow"
    vim.api.nvim_set_current_buf(wf_ag_buf)
    spawned[#spawned + 1] = { profile = "claude", opts = { cwd = tmp_proj }, bufnr = wf_ag_buf }
    spawned[#spawned + 1] = { profile = "codex", opts = { cwd = tmp_proj }, bufnr = wf_hlp_buf }
    local wf_pg = pg.attach_agent_group(wf_ag_win, wf_ag_buf, {
      root = tmp_proj,
      label = "Main · claude",
      title = "SDD",
      companion_bufs = { wf_hlp_buf },
    })
    local before_cnt = #spawned
    assert_eq(layout_mod.toggle_agent(ag), "split", "toggle_agent is a non-destructive no-op in Workflow Mode")
    assert_eq(#vim.api.nvim_tabpage_list_wins(0), 2, "Workflow Mode keeps both windows intact")
    assert_eq(pg.for_win(wf_ag_win), wf_pg, "Workflow Mode preserves PaneGroup on toggle_agent")
    assert_eq(#spawned, before_cnt, "toggle_agent in Workflow Mode spawns no new process")

    -- Clean exit (code 0) of active member in multi-member PaneGroup switches grp.win before close_on_exit runs
    vim.api.nvim_exec_autocmds("User", {
      pattern = "AgentBufferExit",
      data = { bufnr = wf_ag_buf, profile = "claude", exit_code = 0 },
    })
    assert_eq(vim.api.nvim_win_get_buf(wf_ag_win), wf_hlp_buf, "AgentBufferExit(0) switches PaneGroup window to surviving member before close_on_exit")
    assert_eq(pg.for_win(wf_ag_win), wf_pg, "PaneGroup survives active member clean exit")
    vim.api.nvim_buf_delete(wf_ag_buf, { force = true })
    vim.api.nvim_exec_autocmds("User", {
      pattern = "AgentBufferClosed",
      data = { bufnr = wf_ag_buf, profile = "claude", exit_code = 0 },
    })
    assert_eq(#wf_pg.members, 1, "exited member removed cleanly after AgentBufferClosed")
    assert_eq(wf_pg.members[1].buf, wf_hlp_buf, "surviving member stays active in PaneGroup")
    pcall(vim.cmd, "tabclose!")

    vim.cmd("tabnew")
    vim.t[0].avim_mode = "agent"
    local am_ag_buf = vim.api.nvim_create_buf(true, true)
    local am_ag_buf2 = vim.api.nvim_create_buf(true, true)
    vim.b[am_ag_buf].avim_origin_mode = "agent"
    vim.b[am_ag_buf2].avim_origin_mode = "agent"
    vim.api.nvim_set_current_buf(am_ag_buf)
    local am_win = vim.api.nvim_get_current_win()
    spawned[#spawned + 1] = { profile = "claude", opts = { cwd = tmp_proj }, bufnr = am_ag_buf }
    spawned[#spawned + 1] = { profile = "codex", opts = { cwd = tmp_proj }, bufnr = am_ag_buf2 }
    assert_eq(layout_mod.toggle_agent(ag), "split", "toggle_agent is a non-destructive no-op in Agent Mode")
    assert_eq(vim.api.nvim_get_current_buf(), am_ag_buf, "Agent Mode keeps active Agent buffer untouched")

    -- Explicit vertical split (<leader>av*) must spawn a new Agent instead of re-mounting a buffer folded in a PaneGroup
    local am_pg = pg.attach_agent_group(am_win, am_ag_buf2, {
      root = tmp_proj,
      label = "codex",
      prepend_buf = am_ag_buf,
      prepend_label = "claude",
      title = "Chat",
      auto_adopt = false,
    })
    pg.select(am_pg.id, 2)
    assert_eq(vim.api.nvim_win_get_buf(am_win), am_ag_buf2, "codex is active while claude is folded in Chat PaneGroup")
    local orig_ab_new = ab.new
    local new_called_with = nil
    local split_new_buf = nil
    ab.new = function(prof, o)
      new_called_with = prof
      vim.cmd("vsplit")
      split_new_buf = vim.api.nvim_create_buf(true, true)
      vim.api.nvim_set_current_buf(split_new_buf)
      spawned[#spawned + 1] = { profile = prof, opts = { cwd = (o and o.cwd) or tmp_proj }, bufnr = split_new_buf }
      return split_new_buf
    end
    local split_res = ag.open_for_mode("claude", { mode = "agent", smods = { vertical = true }, cwd = tmp_proj })
    ab.new = orig_ab_new
    assert_eq(new_called_with, "claude", "open_for_mode with vertical split spawns a new instance when matching buffer is folded in PaneGroup")
    assert_true(split_res == split_new_buf and split_res ~= am_ag_buf, "vertical split does not duplicate the PaneGroup-folded Agent buffer")
    assert_eq(vim.b[split_res].avim_origin_mode, "agent", "newly split Agent in Agent Mode is tagged as chat/agent origin")
    pg.detach(am_win)
    pcall(vim.cmd, "tabclose!")
    for i = #spawned, 1, -1 do
      if spawned[i].bufnr == wf_ag_buf or spawned[i].bufnr == wf_hlp_buf
        or spawned[i].bufnr == am_ag_buf or spawned[i].bufnr == am_ag_buf2 or spawned[i].bufnr == split_new_buf
      then
        table.remove(spawned, i)
      end
    end
    pcall(vim.api.nvim_buf_delete, wf_doc_buf, { force = true })
    pcall(vim.api.nvim_buf_delete, wf_hlp_buf, { force = true })
    pcall(vim.api.nvim_buf_delete, am_ag_buf, { force = true })
    pcall(vim.api.nvim_buf_delete, am_ag_buf2, { force = true })
    if split_new_buf then
      pcall(vim.api.nvim_buf_delete, split_new_buf, { force = true })
    end
  end)()

  vim.env.PATH = orig_path_env
  plat.invalidate_path_cache()
  if type(ab.refresh_path) == "function" then
    ab.refresh_path()
  end
  vim.fn.delete(tmp_bin, "rf")
  if not ok_ag_test then
    error(ag_test_err)
  end

  pg._reset_for_test()
  ab.list = orig_list
  ab.spawn, ab.send, ab.status, ab.is_agent_buffer = orig_spawn, orig_send, orig_status, orig_is_ab
  ab.runnable_profiles = orig_ab_runnable
  for _, s in ipairs(spawned) do pcall(vim.api.nvim_buf_delete, s.bufnr, { force = true }) end
end)

vim.fn.delete(tmp_avim_state, "rf")
vim.fn.delete(tmp_ap_state, "rf")
vim.fn.delete(tmp_proj, "rf")
vim.fn.delete(tmp_wiki, "rf")

if not ok_test then
  error(test_err)
end

print("aVim roles and workflow test PASSED")

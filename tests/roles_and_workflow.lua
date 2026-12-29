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
  local ap_rt = require("agent-powers.runtime")
  local ag = require("avim.agent")
  local roles = require("avim.agent.roles")
  local wf = require("avim.workflow")
  local dash = require("avim.ui.dashboard")
  local dock = require("avim.ui.agent_dock")
  local pg = require("avim.ui.pane_group")
  local dialogs = require("avim.ui.dialogs")

  local orig_runnable = ag.runnable_profiles
  local orig_ap_avail = ap_rt.available_profiles
  local fake_runnable = { "claude", "codex" }
  local fake_default = "claude"
  ag.runnable_profiles = function()
    return fake_runnable, fake_default
  end
  ap_rt.available_profiles = function()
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

  -- 2. Flat 2-key <leader>p* surface (7 keys, zero Develop) + top-level <leader>A / <leader>W sidebar toggles
  for _, lhs in ipairs({ "<leader>pp", "<leader>ps", "<leader>pS", "<leader>pa", "<leader>pA", "<leader>pw", "<leader>pW", "<leader>A", "<leader>W" }) do
    local km = vim.fn.maparg(lhs, "n", false, true)
    assert_true(type(km) == "table" and (km.rhs ~= nil or km.callback ~= nil), "keymap bound: " .. lhs)
  end
  local pd_map = vim.fn.maparg("<leader>pd", "n", false, true)
  assert_true(pd_map == nil or (pd_map.rhs == nil and pd_map.callback == nil), "<leader>pd Develop shortcut removed")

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
    local b = vim.api.nvim_create_buf(true, false)
    vim.api.nvim_buf_set_lines(b, 0, -1, false, { "Agent ready." })
    if type(opts.win) == "number" and vim.api.nvim_win_is_valid(opts.win) then
      vim.api.nvim_set_current_win(opts.win)
      vim.api.nvim_win_set_buf(opts.win, b)
    else
      vim.cmd("vertical split")
      vim.api.nvim_set_current_buf(b)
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
  assert_true(cm_sub_txt:find("Back", 1, true) ~= nil and cm_sub_txt:find("Default", 1, true) ~= nil and cm_sub_txt:find("␣aa", 1, true) ~= nil, "Leader Menu drills into concise which-key +Agent submenu")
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
  assert_true(eh_txt:find("h / <Left>", 1, true) ~= nil and eh_txt:find("l / <Right>", 1, true) ~= nil, "Explorer help documents h/l folder navigation")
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

  pg._reset_for_test()
  ab.list = orig_list
  ab.spawn, ab.send, ab.status, ab.is_agent_buffer = orig_spawn, orig_send, orig_status, orig_is_ab
  ag.runnable_profiles = orig_runnable
  ap_rt.available_profiles = orig_ap_avail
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

-- Headless integration test for aVim + agent-powers.nvim + agent-buffer.nvim wiring.
-- Run: nvim --headless -u NONE -l aVim/tests/workflow.lua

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
local avim_root = script:match("^(.*)/tests/workflow%.lua$")
assert_true(avim_root ~= nil, "resolve aVim root")

local tmp_state = vim.fn.tempname()
local tmp_ap_state = vim.fn.tempname()
local tmp_proj = vim.fn.tempname()
vim.fn.mkdir(tmp_proj, "p")

vim.g.avim_state_dir = tmp_state
vim.g.agent_powers_state_dir = tmp_ap_state
vim.go.loadplugins = true
vim.g.avim_no_bootstrap = true
vim.opt.rtp:prepend(avim_root)

local ok_test, test_err = pcall(function()
  require("avim").setup()

  -- 1. agent-powers.nvim loaded alongside agent-buffer.nvim
  local ap_ok, ap = pcall(require, "agent-powers")
  assert_true(ap_ok and type(ap.launch) == "function", "agent-powers.nvim loaded")
  assert_eq(#ap.workflows(), 4, "agent-powers exposes built-in sdd, audit, latchkey, wiki workflows")

  -- Switch to isolated project
  local ws = require("avim.workspace")
  assert_true(ws.switch(tmp_proj), "switched to temp project")

  -- 2. Active native-Skill workflow buffer updates statusline badge, Dashboard header & workspace.context
  local ab = require("agent-buffer")
  local orig_list = ab.list
  local b_in = vim.api.nvim_create_buf(false, true)
  local b_out = vim.api.nvim_create_buf(false, true)
  vim.b[b_in].avim_workflow = "sdd"
  vim.b[b_in].avim_workflow_mode = "preset"
  vim.b[b_in].avim_agent_role = "main"
  ab.list = function()
    return {
      { bufnr = b_in, profile = "claude", status = "running", cwd = tmp_proj, started_at = 100 },
      { bufnr = b_out, profile = "codex", status = "running", cwd = avim_root, started_at = 200 },
    }
  end

  require("avim.agent").refresh_workflow_summary()
  local stl = require("avim.ui.statusline").render()
  assert_true(stl:find("WF:sdd [preset]", 1, true) ~= nil, "statusline displays active native-Skill workflow badge")

  local dbuf = require("avim.ui.dashboard").open()
  local dtext = table.concat(vim.api.nvim_buf_get_lines(dbuf, 0, -1, false), "\n")
  assert_true(dtext:find("Workflow", 1, true) ~= nil, "Dashboard renders Workflow mode launcher")

  local ctx = ws.context(tmp_proj)
  assert_true(ctx.workflow ~= nil and ctx.workflow.workflow == "sdd" and ctx.workflow.bufnr == b_in, "workspace.context links active native-Skill workflow session")
  assert_eq(#ctx.agents, 1, "workspace.context filters running agents to current project")
  assert_eq(ctx.agents[1].bufnr, b_in, "workspace.context returns project agent")

  -- Dashboard Continue jumps directly to active workflow session buffer
  require("avim.ui.dashboard_actions").action_continue()
  assert_eq(vim.api.nvim_get_current_buf(), b_in, "Dashboard Continue focuses active workflow Agent buffer")
  ab.list = orig_list
  pcall(vim.api.nvim_buf_delete, b_in, { force = true })
  pcall(vim.api.nvim_buf_delete, b_out, { force = true })
  require("avim.agent").refresh_workflow_summary()

  -- 5. :checkhealth avim succeeds with agent-powers loaded
  local h_ok, h_err = pcall(require("avim.health").check)
  assert_true(h_ok, "aVim healthcheck passed: " .. tostring(h_err))

  -- 6. Tri-state workspace switching (File-only <-> Split <-> Agent-only) + Multi-Agent coordination
  local av_agent = require("avim.agent")
  local km = require("avim.core.keymaps")
  for _, lhs in ipairs({
    "<leader>a<space>", "<M-a>", "<leader>la", "<leader>lc", "<leader>lw", "<leader>e", "<leader>fe",
    "]a", "[a", "<leader>av<space>", "<leader>as<space>", "<leader>at<space>",
    "<leader>af<space>", "<leader>am<space>", "<leader>amc",
  }) do
    assert_eq(km.has_keymap("n", lhs), true, "workspace/multi-agent keymap registered: " .. lhs)
  end
  for _, lhs in ipairs({ "<leader>am<space>", "<leader>amc", "<leader>amx" }) do
    assert_eq(km.has_keymap("x", lhs), true, "visual send keymap registered: " .. lhs)
  end
  for _, removed_lhs in ipairs({ "<leader>aa", "<leader>A", "<leader>c", "<leader>W", "<leader>aff", "<leader>amm", "<leader>amf", "<leader>aml", "<leader>amv", "<leader>amd", "<leader>ue" }) do
    assert_eq(km.has_keymap("n", removed_lhs), false, "removed keymap not bound: " .. removed_lhs)
  end
  assert_eq(vim.fn.maparg("<leader>al", "n", false, true).desc, "Agent list", "<leader>al desc is Agent list")
  assert_eq(vim.fn.maparg("<leader>la", "n", false, true).desc, "Agent", "<leader>la desc is Agent")
  assert_eq(vim.fn.maparg("<leader>lc", "n", false, true).desc, "Coding", "<leader>lc desc is Coding")
  assert_eq(vim.fn.maparg("<leader>lw", "n", false, true).desc, "Workflow", "<leader>lw desc is Workflow")

  -- Quick Open (<leader><space>) pins installed Agents and defined Workflows with icons & streams project files into 3-pane floating picker
  local picker_mod = require("avim.picker")
  local qitems = picker_mod.quick_items(tmp_proj)
  local saw_wf_sdd_preset, saw_wf_sdd_fast = false, false
  for _, qi in ipairs(qitems) do
    assert_true(type(qi.icon) == "string" and qi.icon ~= "", "quick_items entry has icon glyph")
    assert_true(qi.text:find("[Agent]", 1, true) == nil and qi.text:find("[Workflow]", 1, true) == nil, "quick_items uses icons instead of bracketed prefixes")
    if qi.kind == "workflow" and qi.text:find("SDD Preset", 1, true) then saw_wf_sdd_preset = true end
    if qi.kind == "workflow" and qi.text:find("SDD Fast", 1, true) then saw_wf_sdd_fast = true end
  end
  assert_true(saw_wf_sdd_preset and saw_wf_sdd_fast, "quick_items pins SDD Preset and SDD Fast workflows at top")

  -- Quick Open delegates to snacks.picker with multi-source (pinned Agents/Workflows + files)
  local orig_snacks_q = package.loaded["snacks"]
  local seen_quick_opts = nil
  package.loaded["snacks"] = {
    picker = setmetatable({}, {
      __call = function(_, popts)
        seen_quick_opts = popts
        return popts
      end,
    }),
  }
  picker_mod.quick_open(tmp_proj)
  package.loaded["snacks"] = orig_snacks_q
  assert_true(seen_quick_opts ~= nil and seen_quick_opts.title == "Quick Open", "quick_open delegates to snacks.picker")
  assert_true(type(seen_quick_opts.multi) == "table" and #seen_quick_opts.multi == 2, "quick_open combines pinned source + files source")
  assert_eq(seen_quick_opts.multi[2].source, "files", "quick_open second source is snacks files picker")
  assert_eq(seen_quick_opts.multi[2].hidden, true, "quick_open includes hidden dotfiles")

  -- Visual selection handoff works from both active Visual mode and Normal mode (last visual marks) with profile targeting
  local vis_buf = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_buf_set_name(vis_buf, tmp_proj .. "/vis_sample.lua")
  vim.api.nvim_buf_set_lines(vis_buf, 0, -1, false, { "local alpha = 1", "local beta = 2", "return alpha + beta" })
  vim.api.nvim_set_current_buf(vis_buf)
  local orig_list_vis, orig_send_vis, orig_status_vis = ab.list, ab.send, ab.status
  local vis_ag_claude = vim.api.nvim_create_buf(false, true)
  local vis_ag_codex = vim.api.nvim_create_buf(false, true)
  ab.status = function(b)
    if b == vis_ag_claude then return { bufnr = vis_ag_claude, profile = "claude", status = "running", running = true, cwd = tmp_proj } end
    if b == vis_ag_codex then return { bufnr = vis_ag_codex, profile = "codex", status = "running", running = true, cwd = tmp_proj } end
    return orig_status_vis(b)
  end
  ab.list = function()
    return {
      { bufnr = vis_ag_claude, profile = "claude", status = "running", cwd = tmp_proj, started_at = 100, focused_at = 50 },
      { bufnr = vis_ag_codex, profile = "codex", status = "running", cwd = tmp_proj, started_at = 110, focused_at = 10 },
    }
  end
  local vis_sent_buf, vis_sent_text = nil, nil
  ab.send = function(txt, sopts)
    vis_sent_text = txt
    vis_sent_buf = sopts and sopts.bufnr
    return true
  end
  assert_eq(av_agent.send_visual({ profile = "codex" }), false, "send_visual returns false when buffer has no prior visual selection")
  -- Create a real visual selection on lines 1-2, exit to Normal, and send via Normal-mode fallback to codex
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  vim.cmd("normal! Vj\27")
  assert_eq(av_agent.send_visual({ profile = "codex" }), true, "send_visual sends last visual/mouse selection in Normal mode")
  assert_eq(vis_sent_buf, vis_ag_codex, "send_visual respects explicit target profile (codex)")
  assert_true(tostring(vis_sent_text):find("local alpha = 1\nlocal beta = 2", 1, true) ~= nil, "send_visual payload includes selected lines")
  assert_true(tostring(vis_sent_text):find("vis_sample.lua:L1-L2", 1, true) ~= nil, "send_visual payload includes file:L1-L2")
  ab.list, ab.send, ab.status = orig_list_vis, orig_send_vis, orig_status_vis
  pcall(vim.cmd, "only")
  pcall(vim.api.nvim_buf_delete, vis_buf, { force = true })
  pcall(vim.api.nvim_buf_delete, vis_ag_claude, { force = true })
  pcall(vim.api.nvim_buf_delete, vis_ag_codex, { force = true })

  -- Set up a clean tab with 1 Code buffer and 2 running mock Agent buffers
  vim.cmd("tabnew")
  local code_buf = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_buf_set_lines(code_buf, 0, -1, false, { "local code = true" })
  vim.api.nvim_set_current_buf(code_buf)

  local ag1 = vim.api.nvim_create_buf(false, true)
  local ag2 = vim.api.nvim_create_buf(false, true)
  local orig_list2 = ab.list
  local orig_status2 = ab.status
  local mock_meta = {
    [ag1] = { bufnr = ag1, profile = "claude", status = "running", running = true, cwd = tmp_proj, started_at = 100, focused_at = 10 },
    [ag2] = { bufnr = ag2, profile = "codex", status = "running", running = true, cwd = tmp_proj, started_at = 200, focused_at = 5 },
  }
  ab.status = function(b)
    return mock_meta[b] or orig_status2(b)
  end
  ab.list = function()
    return { mock_meta[ag1], mock_meta[ag2] }
  end

  -- File-only -> Split via toggle_agent
  assert_eq(#vim.api.nvim_tabpage_list_wins(0), 1, "starts File-only (1 win)")
  assert_eq(av_agent.toggle_agent(), "split", "toggle_agent opens Agent split")
  assert_eq(#vim.api.nvim_tabpage_list_wins(0), 2, "now in Split view (2 wins)")
  assert_eq(vim.api.nvim_get_current_buf(), ag1, "toggle_agent focused preferred Agent buffer")

  -- Agent <-> Code focus jump
  assert_eq(av_agent.jump_focus(), "code", "jump_focus jumps from Agent to Code")
  assert_eq(vim.api.nvim_get_current_buf(), code_buf, "focused back on Code buffer")
  assert_eq(av_agent.jump_focus(), "agent", "jump_focus jumps from Code back to Agent")
  assert_eq(vim.api.nvim_get_current_buf(), ag1, "focused back on Agent buffer")

  -- Split -> Agent-only Zoom -> restore Split
  assert_eq(av_agent.toggle_zoom_agent(), "agent_only", "toggle_zoom_agent zooms to Agent-only")
  assert_eq(#vim.api.nvim_tabpage_list_wins(0), 1, "Agent-only has 1 window")
  assert_eq(vim.api.nvim_get_current_buf(), ag1, "zoomed window shows Agent")
  assert_eq(av_agent.toggle_zoom_agent(), "split", "second toggle_zoom_agent restores Split")
  assert_eq(#vim.api.nvim_tabpage_list_wins(0), 2, "Split restored with 2 windows")

  -- Split -> File-only via toggle_agent (Agent buffer stays alive in background)
  assert_eq(av_agent.toggle_agent(), "code_only", "toggle_agent hides Agent back to File-only")
  assert_eq(#vim.api.nvim_tabpage_list_wins(0), 1, "back to File-only (1 win)")
  assert_eq(vim.api.nvim_get_current_buf(), code_buf, "File-only shows Code buffer")
  assert_eq(vim.api.nvim_buf_is_valid(ag1), true, "hidden Agent buffer stays alive")

  -- Multi-Agent cycling (]a / [a) & side-by-side Agent split (<leader>aS)
  av_agent.toggle_agent()
  assert_eq(vim.api.nvim_get_current_buf(), ag1, "reopened ag1")
  assert_eq(av_agent.cycle_running(1), ag2, "]a cycles ag1 -> ag2")
  assert_eq(vim.api.nvim_get_current_buf(), ag2, "now viewing ag2")
  assert_eq(av_agent.cycle_running(-1), ag1, "[a cycles ag2 -> ag1")
  assert_eq(vim.api.nvim_get_current_buf(), ag1, "back on ag1")
  assert_eq(av_agent.split_running(), true, "split_running opens second Agent side-by-side")
  assert_eq(#vim.api.nvim_tabpage_list_wins(0), 3, "now showing Code + ag1 + ag2 side-by-side")
  assert_eq(vim.api.nvim_get_current_buf(), ag2, "new split focused on ag2")

  -- Multi-Agent <leader>am (message_agent) prompts target selector when 2+ Agents are running
  local orig_input = vim.ui.input
  local orig_select = vim.ui.select
  local orig_send = ab.send
  local prompted_choices = nil
  local sent_target, sent_text = nil, nil
  vim.ui.input = function(_, cb) cb("check edge cases") end
  vim.ui.select = function(items, _, cb)
    prompted_choices = items
    cb(items[2]) -- explicitly pick the 2nd running agent
  end
  ab.send = function(txt, sopts)
    sent_target = sopts and sopts.bufnr
    sent_text = txt
    return true
  end
  av_agent.message_agent({ selection = "local x = 1" })
  vim.ui.input = orig_input
  vim.ui.select = orig_select
  ab.send = orig_send
  assert_true(type(prompted_choices) == "table" and #prompted_choices == 2, "message_agent prompts target picker when 2+ Agents run")
  assert_eq(sent_target, prompted_choices[2].bufnr, "message_agent sends to user-selected Agent")
  assert_true(tostring(sent_text):find("local x = 1", 1, true) ~= nil and tostring(sent_text):find("check edge cases", 1, true) ~= nil, "message_agent combines selection and message")

  ab.list = orig_list2
  ab.status = orig_status2
  pcall(vim.cmd, "tabclose!")

  -- 7. Default MAIN stays neutral (follows agent-buffer default / claude fallback, never hardcoded personal CLI)
  local roles_mod = require("avim.agent.roles")
  local agent_dock = require("avim.ui.agent_dock")
  local workflow_dock = require("avim.ui.workflow_dock")
  local orig_runnable = av_agent.runnable_profiles
  local orig_ab_runnable = ab.runnable_profiles
  local orig_ab_set_def = ab.set_default_profile
  local synced_default = nil
  av_agent.runnable_profiles = function()
    return { "agy", "claude", "codex" }, nil
  end
  ab.runnable_profiles = function()
    return { "agy", "claude", "codex" }, synced_default
  end
  ab.set_default_profile = function(name)
    synced_default = name
    return true
  end

  roles_mod._reset_for_test()
  local snap_def = roles_mod.sync_runtime({ persist = false })
  assert_eq(snap_def.main, "claude", "default MAIN resolves neutrally to claude when no explicit default is configured")
  assert_eq(synced_default, "claude", "sync_runtime syncs agent-buffer default_profile to MAIN (claude)")

  roles_mod.apply_preset_change("role", "wiki", "codex")
  local snap_wiki = roles_mod.snapshot()
  assert_eq(snap_wiki.roles.main, "claude", "setting wiki role preserves main=claude")
  assert_eq(snap_wiki.roles.wiki, "codex", "wiki role persisted independently")

  local wf_entries = workflow_dock.entries()
  assert_eq(#wf_entries, 8, "workflow_dock lists SDD Preset/Fast, Audit Preset/Fast, Wiki, and Latchkey Auto/Allow/Safe")
  assert_eq(wf_entries[1].id, "sdd_preset", "workflow_dock item 1 is SDD Preset")
  assert_eq(wf_entries[1].workflow, "sdd", "workflow_dock item 1 workflow is sdd")
  assert_eq(wf_entries[1].mode, "preset", "workflow_dock item 1 mode is preset")
  assert_eq(wf_entries[1].cli, "claude", "workflow_dock SDD Preset shows main=claude")
  assert_eq(wf_entries[2].id, "sdd_fast", "workflow_dock item 2 is SDD Fast")
  assert_eq(wf_entries[2].mode, "simple", "workflow_dock item 2 mode is simple")
  assert_eq(wf_entries[3].id, "audit_preset", "workflow_dock item 3 is Audit Preset")
  assert_eq(wf_entries[3].mode, "preset", "workflow_dock item 3 mode is preset")
  assert_eq(wf_entries[4].id, "audit_fast", "workflow_dock item 4 is Audit Fast")
  assert_eq(wf_entries[4].mode, "simple", "workflow_dock item 4 mode is simple")
  assert_eq(wf_entries[5].id, "wiki", "workflow_dock item 5 is Wiki")
  assert_eq(wf_entries[5].mode, "simple", "workflow_dock Wiki shows simple mode")
  assert_eq(wf_entries[5].cli, "codex", "workflow_dock Wiki reflects dedicated wiki agent")
  assert_eq(wf_entries[6].id, "latchkey_auto", "workflow_dock item 6 is Latchkey Auto")
  assert_eq(wf_entries[6].policy, "auto", "workflow_dock Latchkey Auto uses auto policy")
  assert_eq(wf_entries[6].mode_badge, "pair", "workflow_dock Latchkey Auto uses orthogonal 'pair' topology badge")
  assert_eq(wf_entries[6].cli, "claude", "workflow_dock Latchkey watcher falls back to helper/main")
  assert_eq(wf_entries[7].id, "latchkey_allow", "workflow_dock item 7 is Latchkey Allow")
  assert_eq(wf_entries[7].policy, "allow_all", "workflow_dock Latchkey Allow uses allow_all policy")
  assert_eq(wf_entries[7].mode_badge, "pair", "workflow_dock Latchkey Allow uses orthogonal 'pair' topology badge")
  assert_eq(wf_entries[8].id, "latchkey_safe", "workflow_dock item 8 is Latchkey Safe")
  assert_eq(wf_entries[8].policy, "conservative", "workflow_dock Latchkey Safe uses conservative policy")
  assert_eq(wf_entries[8].mode_badge, "pair", "workflow_dock Latchkey Safe uses orthogonal 'pair' topology badge")

  vim.cmd("tabnew")
  local orig_cols, orig_lines = vim.o.columns, vim.o.lines
  vim.o.columns = 150
  vim.o.lines = 40
  local modes_mod = require("avim.ui.modes")
  local dash_mod = require("avim.ui.dashboard")
  dash_mod.open()
  assert_eq(workflow_dock.find_win(), nil, "Minimalist Dashboard stays single-buffer without startup sidebars")
  local wd_win, wd_buf = workflow_dock.open({ side = "left", focus = false })
  assert_true(wd_win ~= nil and vim.api.nvim_win_is_valid(wd_win), "workflow_dock opens cleanly on left")
  local ad_win = agent_dock.open({ side = "left", focus = false, show_discover = true })
  assert_true(ad_win ~= nil and vim.api.nvim_win_is_valid(ad_win), "agent_dock opens cleanly on left")

  -- Top <-> bottom wrap navigation via k / j in both Workflow Dock and Agent Dock
  for _, pair in ipairs({ { name = "workflow_dock", win = wd_win }, { name = "agent_dock", win = ad_win } }) do
    vim.api.nvim_set_current_win(pair.win)
    local top_row = vim.api.nvim_win_get_cursor(pair.win)[1]
    vim.api.nvim_feedkeys("k", "x", false)
    local bottom_row = vim.api.nvim_win_get_cursor(pair.win)[1]
    assert_true(bottom_row > top_row, pair.name .. " k at top wraps to bottom item")
    vim.api.nvim_feedkeys("j", "x", false)
    local back_top = vim.api.nvim_win_get_cursor(pair.win)[1]
    assert_eq(back_top, top_row, pair.name .. " j at bottom wraps back to top item")
  end
  local wd_text = table.concat(vim.api.nvim_buf_get_lines(wd_buf, 0, -1, false), "\n")
  assert_true(
    wd_text:find("SDD Preset", 1, true) ~= nil
      and wd_text:find("SDD Fast", 1, true) ~= nil
      and wd_text:find("Audit Preset", 1, true) ~= nil
      and wd_text:find("Audit Fast", 1, true) ~= nil
      and wd_text:find("Wiki", 1, true) ~= nil
      and wd_text:find("Latchkey Auto", 1, true) ~= nil
      and wd_text:find("Latchkey Allow", 1, true) ~= nil
      and wd_text:find("Latchkey Safe", 1, true) ~= nil,
    "workflow_dock renders SDD Preset/Fast, Audit Preset/Fast, Wiki, and Latchkey Auto/Allow/Safe"
  )

  -- Declarative User Workflow appears dynamically in workflow_dock under User Workflows AND in quick_items
  local tmp_uwf_dir = vim.fn.tempname()
  vim.fn.mkdir(tmp_uwf_dir .. "/release-check", "p")
  vim.fn.writefile({
    '{"label":"Release Check","role":"main","fresh":false,"supports_mode":false,"layout":"agent"}',
  }, tmp_uwf_dir .. "/release-check/workflow.json")
  vim.fn.writefile({ "---", "name: release-check", "description: Release check", "---", "# Release Check" }, tmp_uwf_dir .. "/release-check/SKILL.md")
  local orig_uwf_dir = ap.configure().user_workflows_dir
  ap.configure({ user_workflows_dir = tmp_uwf_dir })
  local entries_with_user = workflow_dock.entries()
  assert_eq(#entries_with_user, 9, "workflow_dock dynamically appends User Workflow entry")
  assert_eq(entries_with_user[9].workflow, "release-check", "user workflow id resolved")
  assert_eq(entries_with_user[9].builtin, false, "user workflow marked builtin=false")
  workflow_dock.refresh_all()
  local wd_text_u = table.concat(vim.api.nvim_buf_get_lines(wd_buf, 0, -1, false), "\n")
  assert_true(wd_text_u:find("CUSTOM", 1, true) ~= nil and wd_text_u:find("Release Check", 1, true) ~= nil, "workflow_dock renders CUSTOM section for User Workflows")
  local qitems_u = picker_mod.quick_items(tmp_proj)
  local saw_user_wf = false
  for _, qi in ipairs(qitems_u) do
    if qi.kind == "workflow" and qi.text:find("Release Check", 1, true) then saw_user_wf = true end
  end
  assert_true(saw_user_wf, "quick_items automatically includes User Workflows at top")
  ap.configure({ user_workflows_dir = orig_uwf_dir or vim.NIL })
  vim.fn.delete(tmp_uwf_dir, "rf")
  modes_mod.exit_layout()
  assert_eq(workflow_dock.find_win(), nil, "exit_layout closes workflow_dock cleanly")
  assert_eq(agent_dock.find_win(), nil, "exit_layout closes agent_dock cleanly")
  vim.o.columns = orig_cols
  vim.o.lines = orig_lines
  pcall(vim.cmd, "tabclose!")

  av_agent.runnable_profiles = orig_runnable
  ab.runnable_profiles = orig_ab_runnable
  ab.set_default_profile = orig_ab_set_def
  roles_mod._reset_for_test()
end)

vim.fn.delete(tmp_state, "rf")
vim.fn.delete(tmp_ap_state, "rf")
vim.fn.delete(tmp_proj, "rf")

if not ok_test then
  error(test_err)
end

print("aVim workflow integration test PASSED")

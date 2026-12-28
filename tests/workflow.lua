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
  assert_true(ap_ok and type(ap.start) == "function", "agent-powers.nvim loaded")

  -- Switch to isolated project
  local ws = require("avim.workspace")
  assert_true(ws.switch(tmp_proj), "switched to temp project")

  -- 2. Starting a workflow updates statusline badge & Dashboard header
  ap.start("Build workflow integration", { root = tmp_proj, no_launch = true })
  local stl = require("avim.ui.statusline").render()
  assert_true(stl:find("WF:spec [running]", 1, true) ~= nil, "statusline displays active workflow badge")

  local dbuf = require("avim.ui.dashboard").open()
  local dtext = table.concat(vim.api.nvim_buf_get_lines(dbuf, 0, -1, false), "\n")
  assert_true(dtext:find("Workflow: spec [running]", 1, true) ~= nil, "Dashboard header displays active workflow")

  -- 3. Workspace context links project root, workflow, and project-scoped running agents
  local ab = require("agent-buffer")
  local orig_list = ab.list
  local b_in = vim.api.nvim_create_buf(false, true)
  local b_out = vim.api.nvim_create_buf(false, true)
  ab.list = function()
    return {
      { bufnr = b_in, profile = "claude", status = "running", cwd = tmp_proj, started_at = 100 },
      { bufnr = b_out, profile = "codex", status = "running", cwd = avim_root, started_at = 200 },
    }
  end

  local ctx = ws.context(tmp_proj)
  assert_true(ctx.workflow ~= nil and ctx.workflow.stage == "spec", "workspace.context links active workflow")
  assert_eq(#ctx.agents, 1, "workspace.context filters running agents to current project")
  assert_eq(ctx.agents[1].bufnr, b_in, "workspace.context returns project agent")
  ab.list = orig_list

  -- 4. Gate rejects running stage & untouched template; real evidence opens gate; approving updates statusline badge
  assert_eq(ap.approve({ root = tmp_proj }), nil, "approve blocked while stage is still running")
  assert_eq(ap.mark_ready({ root = tmp_proj }), false, "mark_ready blocked when spec.md is still untouched template")
  vim.fn.writefile({ "# Spec", "## Requirements", "- [ ] Integrate agent-powers workflow badge" }, tmp_proj .. "/spec.md")
  assert_eq(ap.mark_ready({ root = tmp_proj }), true, "mark_ready opens approval gate once spec has real content")
  local stl_gate = require("avim.ui.statusline").render()
  assert_true(stl_gate:find("WF:spec [gate]", 1, true) ~= nil, "statusline shows gate badge")
  assert_true(ap.approve({ root = tmp_proj }) ~= nil, "approve succeeds once awaiting_approval with evidence")
  local stl2 = require("avim.ui.statusline").render()
  assert_true(stl2:find("WF:implement [pending]", 1, true) ~= nil, "statusline updated after stage approval")

  -- 5. :checkhealth avim succeeds with agent-powers loaded
  local h_ok, h_err = pcall(require("avim.health").check)
  assert_true(h_ok, "aVim healthcheck passed: " .. tostring(h_err))

  -- 6. Tri-state workspace switching (File-only <-> Split <-> Agent-only) + Multi-Agent coordination
  local av_agent = require("avim.agent")
  local km = require("avim.core.keymaps")
  for _, lhs in ipairs({ "<leader>aa", "<M-a>", "<leader>az", "<leader>aj", "]a", "[a", "<leader>aS", "<leader>am" }) do
    assert_eq(km.has_keymap("n", lhs), true, "workspace/multi-agent keymap registered: " .. lhs)
  end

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
end)

vim.fn.delete(tmp_state, "rf")
vim.fn.delete(tmp_ap_state, "rf")
vim.fn.delete(tmp_proj, "rf")

if not ok_test then
  error(test_err)
end

print("aVim workflow integration test PASSED")

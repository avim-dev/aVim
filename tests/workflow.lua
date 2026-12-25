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
  ap.start("Build workflow integration", { root = tmp_proj, dry_run = true })
  local stl = require("avim.ui.statusline").render()
  assert_true(stl:find("WF:plan [running]", 1, true) ~= nil, "statusline displays active workflow badge")

  local dbuf = require("avim.ui.dashboard").open()
  local dtext = table.concat(vim.api.nvim_buf_get_lines(dbuf, 0, -1, false), "\n")
  assert_true(dtext:find("Workflow: plan [running]", 1, true) ~= nil, "Dashboard header displays active workflow")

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
  assert_true(ctx.workflow ~= nil and ctx.workflow.stage == "plan", "workspace.context links active workflow")
  assert_eq(#ctx.agents, 1, "workspace.context filters running agents to current project")
  assert_eq(ctx.agents[1].bufnr, b_in, "workspace.context returns project agent")
  ab.list = orig_list

  -- 4. Gate rejects running stage; mark_ready opens gate; approving updates statusline badge
  assert_eq(ap.approve({ root = tmp_proj }), nil, "approve blocked while stage is still running")
  assert_eq(ap.mark_ready({ root = tmp_proj }), true, "mark_ready opens approval gate")
  local stl_gate = require("avim.ui.statusline").render()
  assert_true(stl_gate:find("WF:plan [gate]", 1, true) ~= nil, "statusline shows gate badge")
  assert_true(ap.approve({ root = tmp_proj }) ~= nil, "approve succeeds once awaiting_approval")
  local stl2 = require("avim.ui.statusline").render()
  assert_true(stl2:find("WF:implement [pending]", 1, true) ~= nil, "statusline updated after stage approval")

  -- 5. :checkhealth avim succeeds with agent-powers loaded
  local h_ok, h_err = pcall(require("avim.health").check)
  assert_true(h_ok, "aVim healthcheck passed: " .. tostring(h_err))
end)

vim.fn.delete(tmp_state, "rf")
vim.fn.delete(tmp_ap_state, "rf")
vim.fn.delete(tmp_proj, "rf")

if not ok_test then
  error(test_err)
end

print("aVim workflow integration test PASSED")

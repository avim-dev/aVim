-- Headless smoke test for aVim core bootstrap, options, platform, dashboard, and healthcheck.
-- Run: nvim --headless -u NONE -l aVim/tests/smoke.lua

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

-- Resolve aVim root relative to this script
local script = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p"):gsub("\\", "/")
local avim_root = script:match("^(.*)/tests/smoke%.lua$")
assert_true(avim_root ~= nil, "resolve aVim root")

-- Isolate persistent state so tests never pollute user stdpath("state")
local tmp_state = vim.fn.tempname()
vim.g.avim_state_dir = tmp_state
vim.go.loadplugins = true
vim.g.avim_no_bootstrap = true
vim.opt.rtp:prepend(avim_root)

local ok_test, test_err = pcall(function()
  -- 1. Core setup & mouse toggle
  require("avim").setup()
  assert_eq(vim.o.autoread, true, "autoread enabled")
  assert_eq(vim.o.laststatus, 3, "global statusline")
  assert_eq(vim.g.mapleader, " ", "default leader is space")
  assert_eq(vim.o.mouse, "a", "mouse enabled by default")

  require("avim.core.options").setup({ mouse = false, clipboard = false })
  assert_eq(vim.o.mouse, "", "mouse can be disabled via options.mouse = false")
  assert_eq(vim.o.clipboard, "", "clipboard can be disabled via options.clipboard = false")
  pcall(vim.keymap.del, "n", "<Esc>")
  require("avim.core.keymaps").setup({ clear_search_on_esc = false })
  assert_eq(vim.fn.maparg("<Esc>", "n"), "", "<Esc> not bound when clear_search_on_esc = false")
  require("avim.core.options").setup({ mouse = true, clipboard = true })
  assert_eq(vim.o.mouse, "a", "mouse restored to 'a'")
  assert_eq(vim.o.clipboard, "unnamedplus", "clipboard restored to 'unnamedplus'")

  -- 2. agent-buffer.nvim & agent-powers.nvim specs
  local ab_ok, ab = pcall(require, "agent-buffer")
  assert_true(ab_ok and type(ab.list) == "function", "agent-buffer loaded")

  local ap_spec = require("avim.plugins.agent-powers")
  assert_eq(ap_spec.name, "agent-powers.nvim", "agent-powers spec registered")
  assert_eq(ap_spec.dependencies[1], "agent-buffer.nvim", "agent-powers depends on agent-buffer")

  -- 3. Statusline renders cleanly with cached Agents segment
  local stl = require("avim.ui.statusline").render()
  assert_true(stl:find("Agents: 0", 1, true) ~= nil, "statusline shows Agents: 0")

  -- 4. Workspace root & isolated state dir (zero repo pollution)
  local ws = require("avim.workspace")
  local root = ws.root(avim_root)
  assert_true(type(root) == "string" and #root > 0, "workspace root resolved")
  assert_true(vim.fn.filereadable(avim_root .. "/.avim/workspace.json") == 0, "no repo pollution")
  assert_eq(ws.discover_agent_configs, nil, "no duplicate config discovery on workspace")
  local configs = require("avim.agent_config").discover(root)
  assert_true(#configs >= 10, "agent_config discovery returns known entries")

  -- 5. Dashboard renders 5 main entries + quick shortcuts
  local dash = require("avim.ui.dashboard")
  local dash_buf = dash.open()
  assert_true(vim.api.nvim_buf_is_valid(dash_buf), "dashboard buffer valid")
  assert_eq(vim.bo[dash_buf].filetype, "avim-dashboard", "dashboard filetype")
  local lines = table.concat(vim.api.nvim_buf_get_lines(dash_buf, 0, -1, false), "\n")
  for _, needle in ipairs({ "Continue", "Agent", "Workflow", "Plan", "Diff Review", "UAT / Debug", "Project", "Settings", "Open file" }) do
    assert_true(lines:find(needle, 1, true) ~= nil, "dashboard contains " .. needle)
  end

  -- 6. Health check runs cleanly without throwing
  local health = require("avim.health")
  local health_ok, health_err = pcall(health.check)
  assert_true(health_ok, "health.check succeeded: " .. tostring(health_err))

  -- 7. platform.normalize UNC/root & Windows .cmd preference over extensionless POSIX shim
  local platform = require("avim.core.platform")
  assert_eq(platform.normalize("//server/share/"), "//server/share", "UNC prefix preserved")
  assert_eq(platform.normalize("/"), "/", "POSIX root preserved")
  assert_eq(platform.normalize("C:\\"), "C:/", "Windows drive root preserved")

  if platform.is_windows then
    local tmp_bin = vim.fn.tempname()
    vim.fn.mkdir(tmp_bin, "p")
    vim.fn.writefile({ "#!/bin/sh" }, tmp_bin .. "/fake_npm")
    vim.fn.writefile({ "@echo off" }, tmp_bin .. "/fake_npm.cmd")
    local orig_path = vim.env.PATH
    vim.env.PATH = tmp_bin .. ";" .. (orig_path or "")
    local resolved = platform.resolve_executable("fake_npm")
    vim.env.PATH = orig_path
    vim.fn.delete(tmp_bin, "rf")
    assert_true(resolved ~= nil and resolved:lower():match("%.cmd$") ~= nil, "Windows prefers fake_npm.cmd over extensionless POSIX shim")
  end
end)

vim.fn.delete(tmp_state, "rf")

if not ok_test then
  error(test_err)
end

print("aVim smoke test PASSED")

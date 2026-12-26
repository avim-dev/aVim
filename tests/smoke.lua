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
  pcall(vim.keymap.del, "n", "<C-h>")
  vim.keymap.set("n", "<C-h>", function() end, { desc = "user custom left" })
  require("avim.core.keymaps").setup({ clear_search_on_esc = false })
  assert_eq(vim.fn.maparg("<Esc>", "n"), "", "<Esc> not bound when clear_search_on_esc = false")
  local ch_desc = nil
  for _, m in ipairs(vim.api.nvim_get_keymap("n")) do
    if m.lhs == "<C-H>" or m.lhs == "<C-h>" then ch_desc = m.desc end
  end
  assert_eq(ch_desc, "user custom left", "existing user <C-h> keymap preserved by keymaps.setup")
  pcall(vim.keymap.del, "n", "<C-h>")
  require("avim.core.options").setup({ mouse = true, clipboard = "bogus_invalid_cb" })
  assert_eq(vim.o.clipboard, "unnamedplus", "invalid clipboard falls back safely to 'unnamedplus'")
  assert_eq(vim.o.hidden, true, "options.setup continues after invalid clipboard")
  assert_eq(vim.o.mouse, "a", "mouse restored to 'a'")

  -- 2. agent-buffer.nvim & agent-powers.nvim specs
  local ab_ok, ab = pcall(require, "agent-buffer")
  assert_true(ab_ok and type(ab.list) == "function", "agent-buffer loaded")

  local ap_spec = require("avim.plugins.agent-powers")
  assert_eq(ap_spec.name, "agent-powers.nvim", "agent-powers spec registered")
  assert_eq(ap_spec.dependencies[1], "agent-buffer.nvim", "agent-powers depends on agent-buffer")

  if require("avim.core.platform").sibling_dir("plugin-creator.nvim") then
    local pc_ok, pc = pcall(require, "plugin-creator")
    assert_true(pc_ok and type(pc.create) == "function", "plugin-creator.nvim loaded in sibling fallback")
    assert_eq(vim.fn.exists(":PluginCreate"), 2, ":PluginCreate command registered")
    assert_true(vim.fn.maparg("<leader>aN", "n") ~= "", "<leader>aN mapped for PluginCreate")
  end

  -- 2b. Built-in picker commands & zero <leader>f prefix collision + gitsigns/picker specs
  assert_eq(vim.fn.exists(":AVimFiles"), 2, ":AVimFiles command registered")
  assert_eq(vim.fn.exists(":AVimGrep"), 2, ":AVimGrep command registered")
  assert_eq(vim.fn.exists(":AVimBuffers"), 2, ":AVimBuffers command registered")
  assert_true(vim.fn.maparg("<leader>ff", "n") ~= "", "<leader>ff mapped for AVimFiles")
  assert_eq(vim.fn.maparg("<leader>f", "n"), "", "bare <leader>f not mapped (no prefix lag on <leader>ff/fg/fb)")
  local pick_spec = require("avim.plugins.picker")
  assert_eq(pick_spec[1][1], "echasnovski/mini.pick", "mini.pick spec declared")
  local gs_spec = require("avim.plugins.gitsigns")
  assert_eq(gs_spec[1][1], "lewis6991/gitsigns.nvim", "gitsigns.nvim spec declared")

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

  -- 5. Dashboard renders 5 main entries + quick shortcuts and restores window options on leave
  local dash = require("avim.ui.dashboard")
  vim.wo.number = true
  vim.wo.relativenumber = true
  vim.wo.signcolumn = "yes"
  vim.wo.cursorline = false
  local dash_buf = dash.open()
  assert_true(vim.api.nvim_buf_is_valid(dash_buf), "dashboard buffer valid")
  assert_eq(vim.bo[dash_buf].filetype, "avim-dashboard", "dashboard filetype")
  assert_eq(vim.wo.number, false, "dashboard hides line numbers while focused")
  assert_eq(vim.wo.cursorline, true, "dashboard enables cursorline while focused")
  local raw_dash_lines = vim.api.nvim_buf_get_lines(dash_buf, 0, -1, false)
  local lines = table.concat(raw_dash_lines, "\n")
  for _, needle in ipairs({ "Continue", "Agent", "Workflow", "Plan", "Diff Review", "UAT / Debug", "Project", "Settings", "Open file" }) do
    assert_true(lines:find(needle, 1, true) ~= nil, "dashboard contains " .. needle)
  end
  -- Multibyte '↳' rows must align their description column identically to ASCII rows
  local col_agent, col_plan = nil, nil
  for _, dl in ipairs(raw_dash_lines) do
    local p_ag = dl:find("Open default CLI Agent", 1, true)
    if p_ag then col_agent = vim.fn.strdisplaywidth(dl:sub(1, p_ag - 1)) end
    local p_pl = dl:find("Edit plan.md", 1, true)
    if p_pl then col_plan = vim.fn.strdisplaywidth(dl:sub(1, p_pl - 1)) end
  end
  assert_true(col_agent ~= nil and col_plan == col_agent, "Dashboard '↳ Plan' description aligns to same display column as 'Agent'")
  assert_eq(vim.fn.filereadable(avim_root .. "/doc/avim.txt"), 1, "doc/avim.txt help documentation exists")
  assert_eq(vim.fn.filereadable(avim_root .. "/doc/tags"), 1, "doc/tags helptags index exists")
  local ok_help, help_err = pcall(vim.cmd, "help avim")
  assert_true(ok_help, ":help avim opens built-in docs without E149: " .. tostring(help_err))
  assert_true(vim.api.nvim_buf_get_name(0):gsub("\\", "/"):find("doc/avim.txt", 1, true) ~= nil, ":help avim landed on doc/avim.txt")
  pcall(vim.cmd, "helpclose")
  vim.cmd("enew")
  vim.wait(100, function() return vim.wo.number == true end, 5)
  assert_eq(vim.wo.number, true, "leaving dashboard restores number")
  assert_eq(vim.wo.relativenumber, true, "leaving dashboard restores relativenumber")
  assert_eq(vim.wo.signcolumn, "yes", "leaving dashboard restores signcolumn")
  assert_eq(vim.wo.cursorline, false, "leaving dashboard restores user cursorline=false")

  -- 6. Health check runs cleanly without throwing
  local health = require("avim.health")
  local health_ok, health_err = pcall(health.check)
  assert_true(health_ok, "health.check succeeded: " .. tostring(health_err))

  -- 7. platform.normalize UNC/root, is_subpath drive root & Windows .cmd preference over extensionless POSIX shim
  local platform = require("avim.core.platform")
  assert_eq(platform.normalize("//server/share/"), "//server/share", "UNC prefix preserved")
  assert_eq(platform.normalize("/"), "/", "POSIX root preserved")
  assert_eq(platform.normalize("C:\\"), "C:/", "Windows drive root preserved")
  assert_eq(platform.is_subpath("C:/repo/sub", "C:/"), true, "is_subpath matches Windows drive root C:/")
  assert_eq(platform.is_subpath("/repo/sub", "/"), true, "is_subpath matches POSIX root /")
  assert_eq(ws.name("C:/"), "C:/", "workspace.name preserves Windows drive root")
  assert_eq(ws.name("/"), "/", "workspace.name preserves POSIX root")

  -- 8. workspace.recent_projects is strictly read-only (does not mkdir non-existent state dir)
  local ro_state = vim.fn.tempname()
  vim.g.avim_state_dir = ro_state
  assert_eq(#ws.recent_projects(), 0, "recent_projects returns empty on missing state dir")
  assert_eq(vim.fn.isdirectory(ro_state), 0, "recent_projects did not create missing state dir")
  vim.g.avim_state_dir = tmp_state

  local git_exe = platform.resolve_executable("git")
  if git_exe then
    assert_eq(git_exe:find("\\", 1, true), nil, "resolve_executable returns normalized forward-slash path")
  end

  if platform.is_windows then
    local tmp_bin = vim.fn.tempname()
    local tmp_shim = tmp_bin .. "/copilot-shim"
    vim.fn.mkdir(tmp_shim, "p")
    vim.fn.writefile({ "#!/bin/sh" }, tmp_bin .. "/fake_npm")
    vim.fn.writefile({ "@echo off" }, tmp_bin .. "/fake_npm.cmd")
    vim.fn.writefile({ "#!/bin/sh" }, tmp_bin .. "/only_posix_shim")
    vim.fn.writefile({ "Write-Output hi" }, tmp_bin .. "/only_ps1_tool.ps1")
    vim.fn.writefile({ "MZ" }, tmp_shim .. "/copilot.exe")
    local orig_path = vim.env.PATH
    vim.env.PATH = tmp_bin .. ";" .. tmp_shim .. ";" .. (orig_path or "")
    local resolved = platform.resolve_executable("fake_npm")
    local shim_resolved = platform.resolve_executable("only_posix_shim")
    local ps1_resolved = platform.resolve_executable("only_ps1_tool")
    local copilot_resolved = platform.resolve_executable("copilot")
    vim.env.PATH = orig_path
    vim.fn.delete(tmp_bin, "rf")
    assert_true(resolved ~= nil and resolved:lower():match("%.cmd$") ~= nil, "Windows prefers fake_npm.cmd over extensionless POSIX shim")
    assert_eq(shim_resolved, nil, "Windows skips standalone extensionless POSIX shims that CreateProcess cannot spawn")
    assert_eq(ps1_resolved, nil, "Windows skips .ps1 scripts that CreateProcess cannot spawn directly")
    assert_true(copilot_resolved == nil or copilot_resolved:lower():find("copilot%-shim/", 1, false) == nil, "Windows skips VS Code copilot-shim/copilot.exe false positive")
  end

  -- 9. core.options respects pre-existing explicit user options and supports options.treesitter = false
  local opts_mod = require("avim.core.options")
  vim.opt.shiftwidth = 4
  opts_mod.setup({ treesitter = false })
  assert_eq(vim.o.shiftwidth, 4, "core.options preserves user-set shiftwidth=4")
  local ts_aus = vim.api.nvim_get_autocmds({ group = "avim_native_treesitter" })
  assert_eq(#ts_aus, 0, "options.treesitter=false skips registering native Treesitter autocmd")
  -- 10. bin/avim.cmd uses CRLF line endings (matching .gitattributes for cmd.exe reliability)
  local uv_s = vim.uv or vim.loop
  local cmd_fd = uv_s.fs_open(avim_root .. "/bin/avim.cmd", "r", 438)
  assert_true(cmd_fd ~= nil, "bin/avim.cmd readable")
  local cmd_stat = uv_s.fs_fstat(cmd_fd)
  local cmd_raw = uv_s.fs_read(cmd_fd, cmd_stat.size, 0) or ""
  uv_s.fs_close(cmd_fd)
  assert_true(cmd_raw:find("\r\n", 1, true) ~= nil, "bin/avim.cmd contains CRLF line endings")

  -- 11. AI-Native Setup Kit (avim-setup.md + read-only scripts/preflight.lua JSON output)
  assert_eq(vim.fn.filereadable(avim_root .. "/avim-setup.md"), 1, "avim-setup.md Setup Kit exists")
  local preflight_res = vim.system(
    { vim.v.progpath, "--headless", "-u", "NONE", "-l", avim_root .. "/scripts/preflight.lua" },
    { text = true, timeout = 10000 }
  ):wait()
  assert_eq(preflight_res.code, 0, "scripts/preflight.lua exited 0: " .. tostring(preflight_res.stderr))
  local ok_pf, pf_data = pcall(vim.json.decode, vim.trim(preflight_res.stdout or ""))
  assert_true(ok_pf and type(pf_data) == "table", "scripts/preflight.lua emits valid JSON")
  assert_eq(pf_data.nvim_ok, true, "preflight confirms Neovim >= 0.13")
  assert_true(type(pf_data.cli_agents) == "table" and type(pf_data.cli_agents.detected) == "table", "preflight reports cli_agents.detected")
  assert_true(type(pf_data.launcher) == "string" and pf_data.launcher:find("bin/avim", 1, true) ~= nil, "preflight reports launcher path")
end)

vim.fn.delete(tmp_state, "rf")

if not ok_test then
  error(test_err)
end

print("aVim smoke test PASSED")

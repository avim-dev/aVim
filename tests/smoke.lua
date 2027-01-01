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

  -- 2a. Interactive startup never auto-opens lazy.nvim install UI (manual <leader>L / :Lazy sync); explicit override honored
  local lazy_core = require("avim.core.lazy")
  local prev_nb = vim.g.avim_no_bootstrap
  vim.g.avim_no_bootstrap = false
  local ui_lazy_opts = lazy_core.build_setup_opts(tmp_state, true, {}, true)
  assert_eq(ui_lazy_opts.install.missing, false, "interactive startup keeps install.missing=false (no auto Lazy popup)")
  assert_eq(ui_lazy_opts.checker.enabled, false, "startup update checker stays disabled")
  assert_eq(ui_lazy_opts.ui.backdrop, 100, "lazy.nvim disables full-screen backdrop so global winborder does not draw a full-screen frame")
  assert_eq(ui_lazy_opts.ui.border, "rounded", "lazy.nvim uses a bounded floating border")
  local ui_override_opts = lazy_core.build_setup_opts(tmp_state, true, { install = { missing = true }, ui = { backdrop = 60 } }, true)
  assert_eq(ui_override_opts.install.missing, true, "explicit user lazy.install.missing=true override honored")
  assert_eq(ui_override_opts.ui.backdrop, 60, "explicit user lazy.ui.backdrop override honored")
  local headless_lazy_opts = lazy_core.build_setup_opts(tmp_state, true, {}, false)
  assert_eq(headless_lazy_opts.install.missing, true, "headless CI bootstrap retains install.missing=true")
  vim.g.avim_no_bootstrap = prev_nb

  -- Lazy float binds <Esc> to close cleanly without trapping focus
  local lazy_buf = vim.api.nvim_create_buf(false, true)
  local lazy_win = vim.api.nvim_open_win(lazy_buf, true, {
    relative = "editor",
    row = 2,
    col = 4,
    width = 40,
    height = 10,
    style = "minimal",
    border = "rounded",
  })
  vim.bo[lazy_buf].filetype = "lazy"
  vim.wait(40, function() return false end, 10)
  vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Esc>", true, false, true), "x", false)
  assert_eq(vim.api.nvim_win_is_valid(lazy_win), false, "pressing <Esc> inside Lazy float closes it cleanly")
  if vim.api.nvim_buf_is_valid(lazy_buf) then
    pcall(vim.api.nvim_buf_delete, lazy_buf, { force = true })
  end

  -- 2b. Built-in picker commands & zero <leader>f prefix collision + gitsigns/picker specs
  assert_eq(vim.fn.exists(":AVimFiles"), 2, ":AVimFiles command registered")
  assert_eq(vim.fn.exists(":AVimGrep"), 2, ":AVimGrep command registered")
  assert_eq(vim.fn.exists(":AVimBuffers"), 2, ":AVimBuffers command registered")
  assert_true(vim.fn.maparg("<leader>ff", "n") ~= "", "<leader>ff mapped for AVimFiles")
  assert_eq(vim.fn.maparg("<leader>f", "n"), "", "bare <leader>f not mapped (no prefix lag on <leader>ff/fg/fb)")
  local snacks_spec = require("avim.plugins.snacks")
  assert_eq(snacks_spec[1][1], "folke/snacks.nvim", "snacks.nvim spec declared")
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

  -- 5. Minimalist Dashboard renders 4 modes, timeline & quote, and restores window options on leave
  local dash = require("avim.ui.dashboard")
  vim.wo.number = true
  vim.wo.relativenumber = true
  vim.wo.signcolumn = "yes"
  vim.wo.cursorline = false
  local dash_buf = dash.open()
  assert_true(vim.api.nvim_buf_is_valid(dash_buf), "dashboard buffer valid")
  assert_eq(vim.bo[dash_buf].filetype, "avim-dashboard", "dashboard filetype")
  assert_eq(vim.wo.number, false, "dashboard hides line numbers while focused")
  assert_eq(vim.wo.cursorline, false, "dashboard disables cursorline (uses rounded selection box)")
  local raw_dash_lines = vim.api.nvim_buf_get_lines(dash_buf, 0, -1, false)
  local lines = table.concat(raw_dash_lines, "\n")
  for _, needle in ipairs({ "Coding", "Agent", "Workflow", "Settings", "the feature has arrived. it commences now." }) do
    assert_true(lines:find(needle, 1, true) ~= nil, "dashboard contains " .. needle)
  end
  -- Dashboard mode descriptions align to the same display column across rows
  local col_code, col_agent = nil, nil
  for _, dl in ipairs(raw_dash_lines) do
    local p_cd = dl:find("Browse, edit & review", 1, true)
    if p_cd then col_code = vim.fn.strdisplaywidth(dl:sub(1, p_cd - 1)) end
    local p_ag = dl:find("Manage agents & conversations", 1, true)
    if p_ag then col_agent = vim.fn.strdisplaywidth(dl:sub(1, p_ag - 1)) end
  end
  assert_true(col_code ~= nil and col_agent == col_code, "Dashboard 'Agent' description aligns to same display column as 'Code'")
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

  -- 11b. Setup Kit mandatory skill installer (scripts/install-skills.lua) links avim/sdd/audit/wiki/workflow/engineering-principles/buffer
  local tmp_skill_dest = vim.fn.tempname()
  local sk_res = vim.system(
    { vim.v.progpath, "--headless", "-u", "NONE", "-l", avim_root .. "/scripts/install-skills.lua" },
    { text = true, timeout = 10000, env = { AVIM_SKILL_TARGET_DIR = tmp_skill_dest } }
  ):wait()
  assert_eq(sk_res.code, 0, "scripts/install-skills.lua exited 0: " .. tostring(sk_res.stderr))
  local ok_sk, sk_data = pcall(vim.json.decode, vim.trim(sk_res.stdout or ""))
  assert_true(ok_sk and type(sk_data) == "table" and sk_data.status == "ok", "install-skills.lua emits ok JSON")
  assert_true(sk_data.linked + sk_data.fallback_copied >= 7, "install-skills.lua installs all 7 mandatory skills")
  for _, sname in ipairs({ "avim", "sdd", "audit", "wiki", "workflow", "engineering-principles", "buffer" }) do
    assert_eq(vim.fn.filereadable(tmp_skill_dest .. "/" .. sname .. "/SKILL.md"), 1, "mandatory skill installed: " .. sname)
  end
  vim.fn.delete(tmp_skill_dest, "rf")

  -- 12. keymaps.map_default buffer-local mappings respect existing global user mappings
  local km_mod = require("avim.core.keymaps")
  local test_lhs = "<leader>z9"
  vim.keymap.set("n", test_lhs, function() end, { desc = "user global test map" })
  local km_buf = vim.api.nvim_create_buf(false, true)
  km_mod.map_default("n", test_lhs, function() end, { buffer = km_buf, desc = "should not shadow global" })
  local buf_maps = vim.api.nvim_buf_get_keymap(km_buf, "n")
  local target_norm = vim.api.nvim_replace_termcodes(test_lhs, true, true, true)
  local shadowed = false
  for _, bm in ipairs(buf_maps) do
    if vim.api.nvim_replace_termcodes(bm.lhs or "", true, true, true) == target_norm then
      shadowed = true
      break
    end
  end
  vim.api.nvim_buf_delete(km_buf, { force = true })
  pcall(vim.keymap.del, "n", test_lhs)
  assert_eq(shadowed, false, "buffer-local map_default never shadows existing global user mapping")

  -- 13. avim.agent.profiles() reads directly from agent-buffer.profiles() (single runtime source of truth)
  local ab_mod = require("agent-buffer")
  assert_eq(type(ab_mod.profiles), "function", "agent-buffer exposes public profiles() API")
  local ab_profs = ab_mod.profiles()
  local avim_profs = require("avim.agent").profiles()
  assert_true(#ab_profs >= 6, "agent-buffer.profiles() returns built-in profiles")
  assert_eq(table.concat(avim_profs, ","), table.concat(ab_profs, ","), "avim.agent.profiles() matches agent-buffer.profiles() verbatim")
  assert_eq(type(ab_mod.runnable_profiles), "function", "agent-buffer exposes public runnable_profiles() API")
  ab_mod.setup({ profiles = { agy = false } })
  local after_disable = table.concat(ab_mod.profiles(), ",")
  assert_true(after_disable:find("agy", 1, true) == nil, "agent-buffer profiles = { agy = false } removes built-in profile")
  ab_mod.setup({})

  -- 14. agent-buffer message.sanitize strips ESC / bracketed-paste breakout bytes while keeping \n and \t
  local ab_msg = require("agent-buffer.message")
  local sanitized = ab_msg.sanitize("line1\27[31mred\27[201~\r\n\tline2\7")
  assert_eq(sanitized:find("\27", 1, true), nil, "ESC stripped from outbound agent text")
  assert_eq(sanitized:find("\7", 1, true), nil, "BEL stripped from outbound agent text")
  assert_true(sanitized:find("\n\tline2", 1, true) ~= nil, "newline and tab preserved")

  -- 15. Offline fallback mode sources plugin/*.lua (:AgentBuffer* & <Plug>) and binds ]a/[a over stock arglist defaults
  assert_eq(vim.fn.exists(":AgentBuffer"), 2, ":AgentBuffer command loaded in fallback mode")
  assert_eq(vim.fn.exists(":AgentBufferRestart"), 2, ":AgentBufferRestart command loaded in fallback mode")
  assert_true(not vim.tbl_isempty(vim.fn.maparg("<Plug>(AgentBufferSendLine)", "n", false, true)), "<Plug>(AgentBufferSendLine) loaded in fallback mode")
  local next_agent_map = vim.fn.maparg("]a", "n", false, true)
  local prev_agent_map = vim.fn.maparg("[a", "n", false, true)
  assert_true(tostring(next_agent_map.desc or ""):find("Agent", 1, true) ~= nil, "]a maps to Agent cycling on Neovim 0.13")
  assert_true(tostring(prev_agent_map.desc or ""):find("Agent", 1, true) ~= nil, "[a maps to Agent cycling on Neovim 0.13")

  -- 16. core.fs exports file I/O primitives & open_file splits safely when hidden=false and buffer is modified
  local fs_mod = require("avim.core.fs")
  assert_eq(type(fs_mod.open_file), "function", "avim.core.fs exports open_file")
  assert_eq(type(fs_mod.write_bytes_atomic), "function", "avim.core.fs exports write_bytes_atomic")
  assert_eq(type(fs_mod.write_file_atomic), "function", "avim.core.fs exports write_file_atomic")

  local orig_hidden = vim.o.hidden
  local target_f = tmp_state .. "/open_file_safe.txt"
  vim.fn.writefile({ "safe target" }, target_f)
  vim.cmd("enew!")
  local dirty_buf = vim.api.nvim_get_current_buf()
  vim.api.nvim_buf_set_lines(dirty_buf, 0, -1, false, { "unsaved user text" })
  vim.bo[dirty_buf].modified = true
  vim.o.hidden = false
  local opened_buf = fs_mod.open_file(target_f)
  assert_true(opened_buf ~= dirty_buf, "open_file opens target in a split when hidden=false and buffer is modified")
  assert_eq(vim.bo[dirty_buf].modified, true, "modified buffer stays untouched without confirm save")
  vim.o.hidden = orig_hidden
  pcall(vim.cmd, "only")
  pcall(vim.api.nvim_buf_delete, dirty_buf, { force = true })

  -- 17. health.check resolves custom profile cmd[1] (not profile name) via agent-buffer public API
  ab_mod.setup({
    profiles = {
      git_alias = { cmd = { "git" } },
      missing_custom = { cmd = { "definitely_nonexistent_cli_xyz_987" } },
    },
  })
  local orig_vim_health = vim.health
  local health_ok_msgs, health_info_msgs = {}, {}
  vim.health = {
    start = function() end,
    ok = function(m) health_ok_msgs[#health_ok_msgs + 1] = tostring(m) end,
    info = function(m) health_info_msgs[#health_info_msgs + 1] = tostring(m) end,
    warn = function() end,
    error = function() end,
  }
  require("avim.health").check()
  vim.health = orig_vim_health
  ab_mod.setup({})
  assert_true(
    table.concat(health_ok_msgs, "\n"):find("git_alias:", 1, true) ~= nil,
    "health.check reports custom profile 'git_alias' runnable via its configured cmd[1]"
  )
  assert_true(
    table.concat(health_info_msgs, "\n"):find("missing_custom: not found", 1, true) ~= nil,
    "health.check reports unrunnable custom profile as not found"
  )
end)

vim.fn.delete(tmp_state, "rf")

if not ok_test then
  error(test_err)
end

print("aVim smoke test PASSED")

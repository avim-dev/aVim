-- Headless integration test for semantic theming (:AVimTheme), searchable aVim Menu,
-- Dashboard CLI detection, closed-loop config restart prompt, and safe self-updater (:AVimUpdate).
-- Run: nvim --headless -u NONE -l aVim/tests/theme_and_menu.lua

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
local avim_root = script:match("^(.*)/tests/theme_and_menu%.lua$")
assert_true(avim_root ~= nil, "resolve aVim root")

local tmp_state = vim.fn.tempname()
local tmp_repo = vim.fn.tempname()
vim.g.avim_state_dir = tmp_state
vim.go.loadplugins = true
vim.g.avim_no_bootstrap = true
vim.opt.rtp:prepend(avim_root)

local ok_test, test_err = pcall(function()
  local avim = require("avim")
  avim.setup()

  -- 1. Unified AVim* semantic highlight groups registered on startup
  local theme = require("avim.ui.theme")
  for _, hl_name in ipairs({
    "AVimBrand",
    "AVimTitle",
    "AVimSection",
    "AVimKey",
    "AVimLabel",
    "AVimMuted",
    "AVimBorder",
    "AVimBadgeActive",
    "AVimBadgeGate",
    "AVimStatusMode",
    "AVimStatusProject",
    "AVimStatusAgent",
  }) do
    local hl = vim.api.nvim_get_hl(0, { name = hl_name })
    assert_true(hl ~= nil and hl.link ~= nil, hl_name .. " linked to active colorscheme")
  end

  -- Explicit user AVim* highlight override is preserved across apply_highlights()
  vim.api.nvim_set_hl(0, "AVimTitle", { fg = 0xff0000 })
  theme.apply_highlights()
  local custom_hl = vim.api.nvim_get_hl(0, { name = "AVimTitle" })
  assert_eq(custom_hl.fg, 0xff0000, "explicit user AVimTitle highlight preserved by default=true")
  vim.api.nvim_set_hl(0, "AVimTitle", {})
  theme.apply_highlights()

  -- 2. Theme discovery, switching, persistence, and explicit options.colorscheme precedence
  local available = theme.available_themes()
  assert_true(#available >= 4, "discovers curated built-in colorschemes")
  local ok_apply, apply_err = theme.apply("habamax", { persist = true, silent = true })
  assert_eq(ok_apply, true, "theme.apply('habamax') succeeded: " .. tostring(apply_err))
  assert_eq(vim.g.colors_name, "habamax", "active colorscheme switched to habamax")
  assert_eq(theme.saved_theme(), "habamax", "selected theme persisted in state dir")

  -- Explicit options.colorscheme overrides persisted state even when modules.theme is a table
  avim._reset_for_test()
  avim.setup({ options = { colorscheme = "slate" }, modules = { theme = { enabled = true } } })
  assert_eq(vim.g.colors_name, "slate", "explicit options.colorscheme merges into modules.theme table and overrides persisted theme")

  -- Persisted uninstalled theme falls back cleanly and clears stale theme.json after warning once
  vim.fn.writefile({ '{"colorscheme":"avim_nonexistent_theme_xyz"}' }, tmp_state .. "/theme.json")
  avim._reset_for_test()
  avim.setup()
  local fallback_brand = vim.api.nvim_get_hl(0, { name = "AVimBrand" })
  assert_true(fallback_brand ~= nil and fallback_brand.link ~= nil, "AVimBrand linked after uninstalled theme fallback")
  assert_eq(theme.saved_theme(), nil, "stale unavailable persisted theme.json removed after warning")

  -- 3. Searchable aVim Menu fuzzy matching, default visibility of plugin-backed entries, & pre-filtered open
  assert_eq(avim.is_enabled("gitsigns"), true, "gitsigns reported enabled by default")
  assert_eq(avim.is_enabled("plugin_creator"), true, "plugin_creator reported enabled by default")
  local help = require("avim.ui.help")
  local abuf, awin = help.open()
  local atext = table.concat(vim.api.nvim_buf_get_lines(abuf, 0, -1, false), "\n")
  vim.api.nvim_win_close(awin, true)
  assert_true(atext:find("<leader>gb", 1, true) ~= nil, "enabled gitsigns <leader>gb visible in default aVim Menu")
  if package.loaded["plugin-creator"] ~= nil or vim.fn.exists(":PluginCreate") == 2 then
    assert_true(atext:find("PluginCreate", 1, true) ~= nil, "enabled plugin_creator :PluginCreate visible in default aVim Menu")
    assert_true(atext:find("PluginList", 1, true) ~= nil, "enabled plugin_creator :PluginList visible in default aVim Menu")
  end
  local matched_theme = help.filter_actions("theme")
  assert_true(#matched_theme >= 1, "fuzzy filter 'theme' finds theme switcher")
  local found_theme_entry = false
  for _, item in ipairs(matched_theme) do
    if item.cmd == "AVimTheme" then found_theme_entry = true end
  end
  assert_true(found_theme_entry, "filtered results contain AVimTheme")

  local matched_subseq = help.filter_actions("rvw")
  assert_true(#matched_subseq >= 1, "subsequence fuzzy filter 'rvw' matches Review actions")

  local fbuf, fwin = help.open({ query = "theme" })
  local ftext = table.concat(vim.api.nvim_buf_get_lines(fbuf, 0, -1, false), "\n")
  assert_true(ftext:find("Filter: theme", 1, true) ~= nil, "menu banner displays active filter")
  assert_true(ftext:find("AVimTheme", 1, true) ~= nil, "filtered menu shows AVimTheme")
  vim.api.nvim_win_close(fwin, true)

  -- Empty-match filter shows helpful clear hint without erroring
  local ebuf, ewin = help.open({ query = "zzzz_no_such_action_999" })
  local etext = table.concat(vim.api.nvim_buf_get_lines(ebuf, 0, -1, false), "\n")
  assert_true(etext:find("No actions matching", 1, true) ~= nil, "no-match filter displays friendly message")
  vim.api.nvim_win_close(ewin, true)

  -- Live fuzzy Command Center delegates to mini.pick.start when available
  local orig_mp = package.loaded["mini.pick"]
  local picked_opts = nil
  package.loaded["mini.pick"] = {
    start = function(p_opts)
      picked_opts = p_opts
    end,
  }
  local pbuf, pwin = help.open({ use_picker = true, query = "theme" })
  package.loaded["mini.pick"] = orig_mp
  assert_eq(pbuf, nil, "mini.pick mode does not create fallback float")
  assert_eq(pwin, nil, "mini.pick mode returns nil fallback win")
  assert_true(picked_opts ~= nil and picked_opts.source and picked_opts.source.name == "aVim Menu", "mini.pick.start invoked with aVim Menu source")
  assert_true(#picked_opts.source.items >= 1, "mini.pick source populated with matching actions")

  -- 4. Semantic statusline & Dashboard CLI strip
  local stl_mod = require("avim.ui.statusline")
  local stl = stl_mod.render()
  assert_true(stl:find("%#AVimStatusMode#", 1, true) ~= nil, "statusline uses AVimStatusMode highlight")
  assert_true(stl:find("%#AVimStatusProject#", 1, true) ~= nil, "statusline uses AVimStatusProject highlight")

  -- Statusline preserves an already-customized statusline (e.g. set by lualine) AND escapes '%' in filenames
  local prev_stl = vim.o.statusline
  vim.opt.showmode = true
  vim.o.statusline = "USER-CUSTOM-STL"
  stl_mod.setup({})
  assert_eq(vim.o.statusline, "USER-CUSTOM-STL", "statusline.setup() preserves custom statusline set by user plugin")
  assert_eq(vim.o.showmode, true, "showmode preserved when statusline not taken over")
  stl_mod.setup({ showmode = true, override_statusline = false })
  assert_eq(vim.o.showmode, true, "statusline showmode=true option preserved")
  assert_eq(vim.o.statusline, "USER-CUSTOM-STL", "override_statusline=false preserves custom statusline")
  vim.o.statusline = prev_stl

  local pct_buf = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_buf_set_name(pct_buf, tmp_state .. "/100%_report.txt")
  vim.api.nvim_set_current_buf(pct_buf)
  local pct_stl = stl_mod.render()
  assert_true(pct_stl:find("100%%_report.txt", 1, true) ~= nil, "statusline escapes literal '%' in filename")
  vim.api.nvim_buf_delete(pct_buf, { force = true })

  local dash = require("avim.ui.dashboard")
  local dbuf = dash.open()
  local dtext = table.concat(vim.api.nvim_buf_get_lines(dbuf, 0, -1, false), "\n")
  assert_true(
    dtext:find("CLIs:", 1, true) ~= nil or dtext:find("No CLI Agent found", 1, true) ~= nil,
    "Dashboard renders CLI detection or onboarding setup strip"
  )

  -- 5. Closed-loop config restart prompt helper
  local agent_cfg = require("avim.agent_config")
  local ab = require("agent-buffer")
  local agent_mod = require("avim.agent")
  local orig_list, orig_restart, orig_select = ab.list, ab.restart, vim.ui.select

  -- Idle profile -> does not prompt
  ab.list = function() return {} end
  agent_mod._reset_for_test()
  assert_eq(agent_cfg.prompt_restart_if_running("claude"), false, "idle profile skips restart prompt")

  -- Running profile -> prompts and invokes ab.restart() on confirmation
  local run_buf = vim.api.nvim_create_buf(false, true)
  vim.b[run_buf].agent_buffer = { profile = "claude", status = "running" }
  ab.list = function()
    return { { bufnr = run_buf, profile = "claude", status = "running", started_at = 100 } }
  end
  local restarted_called = false
  ab.restart = function() restarted_called = true end
  vim.ui.select = function(items, _, cb) cb(items[1]) end
  agent_mod._reset_for_test()

  local done_restarted = nil
  local prompted = agent_cfg.prompt_restart_if_running("claude", {
    on_done = function(ok) done_restarted = ok end,
  })
  assert_eq(prompted, true, "running profile triggers restart prompt")
  assert_eq(restarted_called, true, "confirming prompt restarts running agent")
  assert_eq(done_restarted, true, "on_done reports restarted=true")

  ab.list, ab.restart, vim.ui.select = orig_list, orig_restart, orig_select
  agent_mod._reset_for_test()

  -- 6. Safe self-updater blocks non-git / dirty repos and accepts clean git repos
  local updater = require("avim.core.updater")
  vim.fn.mkdir(tmp_repo, "p")
  local s_nongit = updater.check_update_safety(tmp_repo)
  assert_eq(s_nongit, false, "updater blocks non-git directory")

  local function g(args)
    local cmd = { "git", "-C", tmp_repo }
    for _, a in ipairs(args) do cmd[#cmd + 1] = a end
    local res = vim.system(cmd, { text = true }):wait()
    assert_eq(res.code, 0, "git " .. table.concat(args, " "))
  end
  g({ "init" })
  g({ "config", "user.email", "test@example.com" })
  g({ "config", "user.name", "aVim Test" })
  vim.fn.writefile({ "-- clean" }, tmp_repo .. "/init.lua")
  g({ "add", "init.lua" })
  g({ "commit", "-m", "init" })

  local s_clean = updater.check_update_safety(tmp_repo)
  assert_eq(s_clean, true, "updater permits clean git repository")

  local async_clean = nil
  updater.check_update_safety_async(tmp_repo, function(ok) async_clean = ok end)
  vim.wait(3000, function() return async_clean ~= nil end, 10)
  assert_eq(async_clean, true, "async updater safety check permits clean git repository")

  -- Untracked local files do not block git pull --ff-only safety check
  vim.fn.writefile({ "scratch" }, tmp_repo .. "/untracked.tmp")
  assert_eq(updater.check_update_safety(tmp_repo), true, "updater permits untracked files in clean repo")
  local async_untracked = nil
  updater.check_update_safety_async(tmp_repo, function(ok) async_untracked = ok end)
  vim.wait(3000, function() return async_untracked ~= nil end, 10)
  assert_eq(async_untracked, true, "async updater safety check permits untracked files")
  vim.fn.delete(tmp_repo .. "/untracked.tmp")

  vim.fn.writefile({ "-- dirty" }, tmp_repo .. "/init.lua")
  local s_dirty, dirty_reason = updater.check_update_safety(tmp_repo)
  assert_eq(s_dirty, false, "updater blocks dirty git working tree")
  assert_true(dirty_reason:find("uncommitted", 1, true) ~= nil, "dirty reason explains uncommitted changes")

  local async_dirty = nil
  updater.check_update_safety_async(tmp_repo, function(ok) async_dirty = ok end)
  vim.wait(3000, function() return async_dirty ~= nil end, 10)
  assert_eq(async_dirty, false, "async updater safety check blocks dirty git working tree")

  -- 7. Strict module disabling hides theme, updater, gitsigns & plugin_creator from aVim Menu, and statusline tracks cd with workspace=false
  avim._reset_for_test()
  avim.setup({ modules = { theme = false, updater = false, workspace = false, gitsigns = false, plugin_creator = false } })
  assert_eq(next(avim.module_errors), nil, "zero module_errors on re-setup: " .. vim.inspect(avim.module_errors))
  assert_eq(avim.is_enabled("theme"), false, "theme module disabled")
  assert_eq(avim.is_enabled("updater"), false, "updater module disabled")
  local mbuf, mwin = help.open()
  local mtext = table.concat(vim.api.nvim_buf_get_lines(mbuf, 0, -1, false), "\n")
  vim.api.nvim_win_close(mwin, true)
  assert_true(mtext:find("AVimTheme", 1, true) == nil, "disabled theme hidden from aVim Menu")
  assert_true(mtext:find("AVimUpdate", 1, true) == nil, "disabled updater hidden from aVim Menu")
  assert_true(mtext:find("<leader>gb", 1, true) == nil, "disabled gitsigns hidden from aVim Menu")
  assert_true(mtext:find("PluginCreate", 1, true) == nil, "disabled plugin_creator hidden from aVim Menu")

  -- With modules.workspace = false, changing directory still refreshes statusline project name
  local dir_a = vim.fn.tempname() .. "_projA"
  local dir_b = vim.fn.tempname() .. "_projB"
  vim.fn.mkdir(dir_a, "p")
  vim.fn.mkdir(dir_b, "p")
  local orig_cwd = vim.fn.getcwd()
  vim.cmd.cd(vim.fn.fnameescape(dir_a))
  local stl_a = stl_mod.render()
  assert_true(stl_a:find("_projA", 1, true) ~= nil, "statusline shows dir_a when workspace disabled")
  vim.cmd.cd(vim.fn.fnameescape(dir_b))
  local stl_b = stl_mod.render()
  assert_true(stl_b:find("_projB", 1, true) ~= nil, "statusline updates to dir_b on DirChanged even with workspace=false")
  vim.cmd.cd(vim.fn.fnameescape(orig_cwd))
  vim.fn.delete(dir_a, "rf")
  vim.fn.delete(dir_b, "rf")
end)

vim.fn.delete(tmp_state, "rf")
vim.fn.delete(tmp_repo, "rf")

if not ok_test then
  error(test_err)
end

print("aVim theme & menu test PASSED")

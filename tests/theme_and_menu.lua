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
vim.g.avim_user_dir = tmp_state .. "/empty_user"
vim.go.loadplugins = true
vim.g.avim_no_bootstrap = true
vim.opt.rtp:prepend(avim_root)

local ok_test, test_err = pcall(function()
  local avim = require("avim")
  avim.setup()

  -- 1. Signature default colorscheme (loong when present, else habamax) + unified AVim* semantic highlights
  if require("avim.core.platform").sibling_dir("loong.nvim") then
    assert_eq(vim.g.colors_name, "loong", "default signature colorscheme is loong when loong.nvim is present")
  else
    assert_eq(vim.g.colors_name, "habamax", "default fallback colorscheme is habamax when loong.nvim is absent")
  end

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
    "AVimStatusProject",
    "AVimStatusAgent",
  }) do
    local hl = vim.api.nvim_get_hl(0, { name = hl_name })
    assert_true(hl ~= nil and (hl.link ~= nil or hl.fg ~= nil), hl_name .. " defined for active colorscheme")
  end
  local muted_hl = vim.api.nvim_get_hl(0, { name = "AVimMuted", link = false })
  assert_true(muted_hl ~= nil and muted_hl.italic ~= true, "AVimMuted stays upright (non-italic) for clean UI readability")
  local mode_hl = vim.api.nvim_get_hl(0, { name = "AVimStatusMode" })
  assert_true(mode_hl ~= nil and (mode_hl.link ~= nil or (mode_hl.fg ~= nil and mode_hl.bg ~= nil)), "AVimStatusMode defined with explicit pill or link highlight")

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

  -- Temporary habamax applied by lazy.nvim first-run install does not block signature loong theme
  if require("avim.core.platform").sibling_dir("loong.nvim") then
    vim.cmd.colorscheme("habamax")
    vim.g.avim_lazy_fallback_cs = true
    theme.setup({})
    assert_eq(vim.g.colors_name, "loong", "lazy.nvim install fallback habamax does not block signature loong theme")
    assert_eq(vim.g.avim_lazy_fallback_cs, nil, "avim_lazy_fallback_cs flag cleared after theme.setup")
  end

  -- 3. Searchable aVim Menu fuzzy matching, default visibility of plugin-backed entries, & pre-filtered open
  assert_eq(avim.is_enabled("gitsigns"), true, "gitsigns reported enabled by default")
  local help = require("avim.ui.help")
  local abuf, awin = help.open()
  local atext = table.concat(vim.api.nvim_buf_get_lines(abuf, 0, -1, false), "\n")
  vim.api.nvim_win_close(awin, true)
  assert_true(atext:find("<leader>gb", 1, true) ~= nil, "enabled gitsigns <leader>gb visible in default aVim Menu")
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

  -- Live fuzzy Command Center delegates to snacks.picker when available
  local orig_snacks = package.loaded["snacks"]
  local picked_opts = nil
  package.loaded["snacks"] = {
    picker = setmetatable({}, {
      __call = function(_, p_opts)
        picked_opts = p_opts
      end,
    }),
  }
  local pbuf, pwin = help.open({ use_picker = true, query = "theme" })
  package.loaded["snacks"] = orig_snacks
  assert_eq(pbuf, nil, "snacks.picker mode does not create fallback float")
  assert_eq(pwin, nil, "snacks.picker mode returns nil fallback win")
  assert_true(picked_opts ~= nil and picked_opts.title == "aVim Menu", "snacks.picker invoked with aVim Menu title")
  assert_eq(picked_opts.pattern, "theme", "snacks.picker receives initial query pattern")
  assert_true(#picked_opts.items >= 1, "snacks.picker items populated with actions")

  -- 4. Semantic statusline activates over Neovim 0.13's built-in default & Dashboard CLI strip
  assert_eq(
    vim.o.statusline,
    "%!v:lua.require('avim.ui.statusline').render()",
    "statusline.setup() activates aVim statusline over Neovim 0.13 built-in default"
  )
  local stl_mod = require("avim.ui.statusline")
  local stl = stl_mod.render()
  assert_true(
    stl:find("%#AVimStatusMode", 1, true) ~= nil or stl:find("%#LoongFlagMode", 1, true) ~= nil,
    "statusline uses AVimStatusMode or LoongFlagMode highlight"
  )
  assert_true(stl:find("NORMAL", 1, true) ~= nil, "default statusline displays English NORMAL mode instead of Chinese seal")
  assert_true(stl:find("%d%d:%d%d") ~= nil, "default statusline displays standard HH:MM time instead of Chinese shichen")
  assert_true(stl:find("%#AVimStatusProjBar#", 1, true) ~= nil, "statusline uses AVimStatusProjBar highlight")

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
    dtext:find("Coding", 1, true) ~= nil and dtext:find("Settings", 1, true) ~= nil,
    "Dashboard renders minimalist mode launcher entries"
  )

  -- Dashboard.detected_clis() honors custom agent-buffer profile cmd via ab.runnable_profiles()
  local ab_d = require("agent-buffer")
  local orig_rp = ab_d.runnable_profiles
  ab_d.runnable_profiles = function() return { "custom_alias" }, "custom_alias" end
  local det_custom = dash.detected_clis()
  ab_d.runnable_profiles = orig_rp
  assert_eq(det_custom[1], "custom_alias", "Dashboard detected_clis() uses agent-buffer runnable_profiles()")

  -- Dashboard startup_decision opens Dashboard for single-directory startup (`avim .`), skips regular files
  local open_dir, dir_target = dash.startup_decision({ has_ui = true, argc = 1, argv0 = avim_root })
  assert_eq(open_dir, true, "single-directory startup (`avim <dir>`) opens aVim Dashboard instead of Netrw")
  assert_true(type(dir_target) == "string" and dir_target ~= "", "single-directory startup resolves target directory")
  local open_file, file_target = dash.startup_decision({ has_ui = true, argc = 1, argv0 = avim_root .. "/init.lua" })
  assert_eq(open_file, false, "single-file startup (`avim init.lua`) opens file directly without Dashboard")
  assert_eq(file_target, nil, "single-file startup returns nil target_dir")
  local open_multi = dash.startup_decision({ has_ui = true, argc = 2, argv0 = avim_root })
  assert_eq(open_multi, false, "multi-arg startup skips Dashboard")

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
  local orig_status_cfg = ab.status
  ab.status = function(b)
    if b == run_buf then
      return { bufnr = run_buf, profile = "claude", status = "running", running = true }
    end
    return orig_status_cfg(b)
  end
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

  ab.list, ab.restart, ab.status, vim.ui.select = orig_list, orig_restart, orig_status_cfg, orig_select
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

  -- 7. Strict module disabling hides theme, updater & gitsigns from aVim Menu, and statusline tracks cd with workspace=false
  avim._reset_for_test()
  avim.setup({ modules = { theme = false, updater = false, workspace = false, gitsigns = false } })
  assert_eq(next(avim.module_errors), nil, "zero module_errors on re-setup: " .. vim.inspect(avim.module_errors))
  assert_eq(avim.is_enabled("theme"), false, "theme module disabled")
  assert_eq(avim.is_enabled("updater"), false, "updater module disabled")
  local mbuf, mwin = help.open()
  local mtext = table.concat(vim.api.nvim_buf_get_lines(mbuf, 0, -1, false), "\n")
  vim.api.nvim_win_close(mwin, true)
  assert_true(mtext:find("AVimTheme", 1, true) == nil, "disabled theme hidden from aVim Menu")
  assert_true(mtext:find("AVimUpdate", 1, true) == nil, "disabled updater hidden from aVim Menu")
  assert_true(mtext:find("<leader>gb", 1, true) == nil, "disabled gitsigns hidden from aVim Menu")

  -- Dashboard Settings opens the compact 4-tab floating Settings Center and closes cleanly on q
  local settings_mod = require("avim.ui.settings")
  local dbuf_s = dash.open()
  vim.api.nvim_set_current_buf(dbuf_s)
  vim.api.nvim_feedkeys("s", "mx", false)
  local s_win = vim.api.nvim_get_current_win()
  local s_buf = vim.api.nvim_win_get_buf(s_win)
  assert_eq(vim.bo[s_buf].filetype, "avim-settings", "Dashboard `s` opens floating Settings Center")
  local s_text = table.concat(vim.api.nvim_buf_get_lines(s_buf, 0, -1, false), "\n")
  assert_true(s_text:find("Theme & Colorscheme", 1, true) ~= nil, "Settings Center renders Appearance pane")
  vim.api.nvim_feedkeys("q", "mx", false)
  assert_eq(vim.api.nvim_win_is_valid(s_win), false, "Settings Center closes cleanly on q")

  -- Editor tab omits Quick Utilities (Scratchpad / LazyGit) and ephemeral Git Blame, and spaces controls cleanly;
  -- System tab merges Plugins (:Lazy), Updates, Health & Customize (and honors legacy tab aliases)
  local _, ed_buf = settings_mod.open({ tab = "editor" })
  local ed_lines = vim.api.nvim_buf_get_lines(ed_buf, 0, -1, false)
  local ed_txt = table.concat(ed_lines, "\n")
  assert_true(ed_txt:find("Input Mode", 1, true) ~= nil, "Settings Editor tab renders Input Mode")
  assert_true(ed_txt:find("Scratchpad", 1, true) == nil, "Settings Editor tab omits Scratchpad quick utility")
  assert_true(ed_txt:find("LazyGit", 1, true) == nil, "Settings Editor tab omits LazyGit quick utility")
  assert_true(ed_txt:find("Git Blame", 1, true) == nil, "Settings Editor tab omits buffer-local Git Blame")
  local sec_row, im_row, ln_row = nil, nil, nil
  for i, l in ipairs(ed_lines) do
    if l:find("Input & Editing", 1, true) then sec_row = i end
    if l:find("Input Mode", 1, true) then im_row = i end
    if l:find("Line Numbers", 1, true) then ln_row = i end
  end
  assert_true(sec_row ~= nil and im_row ~= nil and (im_row - sec_row) == 2, "Settings right pane adds 1 breathing row below section headers")
  assert_true(ln_row ~= nil and (ln_row - im_row) == 1, "Settings sibling controls stay cleanly grouped without double-spacing")
  settings_mod.close()

  -- Dashboard locks single-screen viewport against <C-d>/<C-f>/<PageDown> scrolling into blank void
  vim.o.lines = 44
  vim.o.columns = 120
  local dbuf_scroll = dash.open()
  vim.api.nvim_set_current_buf(dbuf_scroll)
  vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<C-d><C-f><PageDown>", true, false, true), "mx", false)
  assert_eq(vim.fn.winsaveview().topline, 1, "Dashboard stays anchored at topline=1 on page-scroll keys")

  local _, sys_buf = settings_mod.open({ tab = "plugins" })
  local sys_txt = table.concat(vim.api.nvim_buf_get_lines(sys_buf, 0, -1, false), "\n")
  assert_true(sys_txt:find("Plugin Manager", 1, true) ~= nil and sys_txt:find("Update aVim", 1, true) ~= nil and sys_txt:find("Customize aVim", 1, true) ~= nil, "Settings System tab consolidates Plugins, Updates & Customize (and accepts plugins alias)")
  settings_mod.close()

  -- Settings modal traps <C-h>/<C-l> between panes (never escapes to background) and auto-closes if focus leaves
  local bg_win = vim.api.nvim_get_current_win()
  local r_win = settings_mod.open({ tab = "appearance" })
  vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<C-h>", true, false, true), "mx", false)
  local after_ch1 = vim.api.nvim_get_current_win()
  assert_eq(vim.bo[vim.api.nvim_win_get_buf(after_ch1)].filetype, "avim-settings-nav", "<C-h> from right pane focuses left Settings rail")
  vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<C-h>", true, false, true), "mx", false)
  assert_eq(vim.api.nvim_get_current_win(), after_ch1, "second <C-h> stays trapped inside left Settings rail")
  vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<C-l>", true, false, true), "mx", false)
  assert_eq(vim.api.nvim_get_current_win(), r_win, "<C-l> returns focus to right Settings pane")
  vim.api.nvim_set_current_win(bg_win)
  vim.wait(80, function() return not vim.api.nvim_win_is_valid(r_win) end, 10)
  assert_eq(vim.api.nvim_win_is_valid(r_win), false, "leaving Settings to an outside window auto-closes Settings cleanly")

  -- With modules.workspace = false, avim.workspace is NEVER loaded by any other module,
  -- Continue stays strictly scoped to the current project's agents, and cd still refreshes statusline
  package.loaded["avim.workspace"] = nil
  avim._reset_for_test()
  avim.setup({ modules = { workspace = false } })
  assert_eq(package.loaded["avim.workspace"], nil, "modules.workspace=false never force-loads avim.workspace")
  assert_eq(avim.is_enabled("workspace"), false, "avim.is_enabled('workspace') is false")
  require("avim.ui.dashboard").open()
  assert_eq(package.loaded["avim.workspace"], nil, "Dashboard open works without force-loading avim.workspace")
  local dir_a = vim.fn.tempname() .. "_projA"
  local dir_b = vim.fn.tempname() .. "_projB"
  vim.fn.mkdir(dir_a, "p")
  vim.fn.mkdir(dir_b, "p")
  local orig_cwd = vim.fn.getcwd()
  vim.cmd.cd(vim.fn.fnameescape(dir_a))
  local stl_a = stl_mod.render()
  assert_true(stl_a:find("_projA", 1, true) ~= nil, "statusline shows dir_a when workspace disabled")
  -- Continue with workspace=false must NOT jump to an Agent running in unrelated dir_b
  local foreign_buf = vim.api.nvim_create_buf(false, true)
  local ab_c = require("agent-buffer")
  local orig_ab_list_c, orig_ab_open_c, orig_ab_status_c = ab_c.list, ab_c.open, ab_c.status
  local opened_fresh_agent = false
  ab_c.status = function(b)
    if b == foreign_buf then
      return { bufnr = foreign_buf, profile = "claude", status = "running", running = true, cwd = dir_b }
    end
    return orig_ab_status_c(b)
  end
  ab_c.list = function()
    return { { bufnr = foreign_buf, profile = "claude", status = "running", cwd = dir_b, started_at = 500 } }
  end
  ab_c.open = function() opened_fresh_agent = true end
  require("avim.ui.dashboard_actions").action_continue()
  ab_c.list, ab_c.open, ab_c.status = orig_ab_list_c, orig_ab_open_c, orig_ab_status_c
  assert_eq(opened_fresh_agent, true, "Continue opens fresh agent instead of jumping to another project's agent when workspace=false")
  assert_true(vim.api.nvim_get_current_buf() ~= foreign_buf, "Continue did not switch to unrelated project's agent buffer")
  vim.api.nvim_buf_delete(foreign_buf, { force = true })
  vim.cmd.cd(vim.fn.fnameescape(dir_b))
  local stl_b = stl_mod.render()
  assert_true(stl_b:find("_projB", 1, true) ~= nil, "statusline updates to dir_b on DirChanged even with workspace=false")
  vim.cmd.cd(vim.fn.fnameescape(orig_cwd))
  vim.fn.delete(dir_a, "rf")
  vim.fn.delete(dir_b, "rf")

  -- Enabled lazy Extras (test, debug) are immediately discoverable in aVim Menu even before lazy-loading
  avim._reset_for_test()
  avim.setup({ extras = { test = true, debug = true } })
  local ex_buf, ex_win = help.open()
  local ex_text = table.concat(vim.api.nvim_buf_get_lines(ex_buf, 0, -1, false), "\n")
  vim.api.nvim_win_close(ex_win, true)
  assert_true(ex_text:find("<leader>tn", 1, true) ~= nil, "enabled extras.test Neotest actions discoverable in aVim Menu before lazy load")
  assert_true(ex_text:find("<leader>db", 1, true) ~= nil, "enabled extras.debug DAP actions discoverable in aVim Menu before lazy load")
  assert_true(ex_text:find("<leader>dA", 1, true) ~= nil, "enabled extras.debug DAP stack handoff discoverable in aVim Menu")

  -- 8. Single Action Registry <-> which-key / README / doc/avim.txt / lazy-lock.json drift checks
  avim._reset_for_test()
  avim.setup()
  local actions = require("avim.core.actions")
  local all_actions = actions.all()
  assert_true(#all_actions >= 35, "Action Registry populated with core & plugin actions")

  local wk_spec_mod = require("avim.extras.which-key")
  local wk_opts = wk_spec_mod[1].opts(wk_spec_mod[1], {})
  assert_true(type(wk_opts.spec) == "table" and #wk_opts.spec >= 6, "which-key consumes canonical actions.which_key_spec()")
  -- which-key dynamically hides uninstalled CLI sub-keys under `<leader>a{v,s,t,f,m}*` when at least 1 CLI is runnable
  local ag_wk = require("avim.agent")
  local orig_wk_rp = ag_wk.runnable_profiles
  ag_wk.runnable_profiles = function() return { "claude" }, "claude" end
  assert_eq(wk_opts.filter({ lhs = " avc" }), true, "which-key keeps runnable CLI sub-key (<leader>avc)")
  assert_eq(wk_opts.filter({ lhs = " avx" }), false, "which-key hides uninstalled CLI sub-key (<leader>avx)")
  assert_eq(wk_opts.filter({ lhs = " av " }), true, "which-key always keeps default sub-key (<leader>av<space>)")
  ag_wk.runnable_profiles = orig_wk_rp

  local readme_en = table.concat(vim.fn.readfile(avim_root .. "/README.md"), "\n")
  local readme_zh = table.concat(vim.fn.readfile(avim_root .. "/README.zh-CN.md"), "\n")
  local help_doc = table.concat(vim.fn.readfile(avim_root .. "/doc/avim.txt"), "\n")

  -- Every primary shortcut/command in Action Registry must be documented in EN README, ZH README, and :help avim
  for _, item in ipairs(all_actions) do
    local token = item.key:match("^([^/%s]+)")
    if token and (token:match("^<leader>") or token:match("^:AVim") or token:match("^:AgentPowers") or token:match("^:Plugin")) then
      local short_leader = token:match("^<leader>(.+)$")
      local function has_token(doc)
        local normalized = doc:gsub("\\|", "|")
        if normalized:find(token, 1, true) ~= nil then
          return true
        end
        if short_leader then
          return normalized:find("/" .. short_leader, 1, true) ~= nil
            or normalized:find("/ " .. short_leader, 1, true) ~= nil
            or normalized:find("/`" .. short_leader .. "`", 1, true) ~= nil
        end
        return false
      end
      assert_true(has_token(readme_en), "README.md documents action " .. token)
      assert_true(has_token(readme_zh), "README.zh-CN.md documents action " .. token)
      assert_true(has_token(help_doc), "doc/avim.txt documents action " .. token)
    end
  end

  -- Reverse drift check: every primary :AVim* / :AgentPowers* user command must be discoverable in Action Registry
  -- (except internal/help/sub-action aliases that are surfaced via parent actions or direct command-line flags)
  local registered_cmds = {}
  for _, item in ipairs(all_actions) do
    if type(item.cmd) == "string" then
      registered_cmds[item.cmd:gsub("!$", "")] = true
    end
    local key_cmd = type(item.key) == "string" and item.key:match("^:([A-Z][A-Za-z0-9]+)") or nil
    if key_cmd then
      registered_cmds[key_cmd] = true
    end
  end
  local cli_only_allowlist = {
    AVimHelp = true, -- the Menu itself (<leader>?)
  }
  local live_cmds = vim.api.nvim_get_commands({})
  for cname, cdef in pairs(live_cmds) do
    if (cname:match("^AVim") or cname:match("^AgentPowers")) and not cli_only_allowlist[cname] then
      assert_true(
        registered_cmds[cname] == true,
        "reverse drift: registered command :" .. cname .. " must be discoverable in core/actions.lua"
      )
    end
    -- Semantic doc drift: every live :AVim* command (and its bang capability) must match doc/avim.txt
    if cname:match("^AVim") then
      assert_true(help_doc:find(":" .. cname, 1, true) ~= nil, "doc/avim.txt documents command :" .. cname)
      if cdef.bang then
        local has_bang_doc = help_doc:find(":" .. cname .. "[!]", 1, true) ~= nil
          or help_doc:find(":" .. cname .. "!", 1, true) ~= nil
        assert_true(has_bang_doc, "doc/avim.txt documents bang (!) support for :" .. cname)
      end
    end
  end

  -- lazy-lock.json is tracked (not ignored) and valid JSON pinning bundled plugins
  local gitignore = table.concat(vim.fn.readfile(avim_root .. "/.gitignore"), "\n")
  assert_true(gitignore:find("lazy-lock.json", 1, true) == nil, ".gitignore does not ignore lazy-lock.json")
  local lock_raw = table.concat(vim.fn.readfile(avim_root .. "/lazy-lock.json"), "\n")
  local ok_lock, lock_tbl = pcall(vim.json.decode, lock_raw)
  assert_true(ok_lock and type(lock_tbl) == "table", "lazy-lock.json is valid JSON")
  assert_true(
    lock_tbl["lazy.nvim"]
      and lock_tbl["snacks.nvim"]
      and lock_tbl["bufferline.nvim"]
      and lock_tbl["noice.nvim"]
      and lock_tbl["nui.nvim"]
      and lock_tbl["render-markdown.nvim"]
      and lock_tbl["mini.icons"]
      and lock_tbl["gitsigns.nvim"]
      and lock_tbl["which-key.nvim"],
    "lazy-lock.json pins all 9 bundled remote plugins"
  )

  -- Reverse README <leader> keymap check: every literal <leader>... shortcut cited in README.md
  -- and README.zh-CN.md must correspond to an actually registered Action Registry entry or keymap
  local known_leader_keys = {}
  for _, item in ipairs(all_actions) do
    for tok in tostring(item.key or ""):gmatch("<leader>[%w%-%|%?<>/]+") do
      known_leader_keys[tok] = true
    end
  end
  for _, m in ipairs(vim.api.nvim_get_keymap("n")) do
    if type(m.lhs) == "string" and m.lhs:sub(1, 1) == " " then
      known_leader_keys["<leader>" .. m.lhs:sub(2)] = true
    end
  end
  for _, m in ipairs(vim.api.nvim_get_keymap("x")) do
    if type(m.lhs) == "string" and m.lhs:sub(1, 1) == " " then
      known_leader_keys["<leader>" .. m.lhs:sub(2)] = true
    end
  end
  local doc_leader_allowlist = {
    ["<leader>l"] = true,  -- group prefix expanded inline as (`c`/`a`/`w`)
    ["<leader>f"] = true,  -- group prefix expanded inline as (`f`/`e`/`c`/`r`/`b`)
    ["<leader>s"] = true,  -- group prefix expanded inline as (`g`/`s`/`R`)
    ["<leader>w"] = true,  -- group prefix expanded inline as (`s`/`a`/`k`/`w` · `l`)
    ["<leader>p"] = true,  -- group prefix (Pane)
    ["<leader>u"] = true,  -- group prefix expanded inline as (`C`/`l`/`n`/`w`/`d`)
    ["<leader>S"] = true,  -- group prefix expanded inline as (`S`/`p`/`c`/`m`/`u`/`U`/`h`)
    ["<leader>a"] = true,  -- group prefix
    ["<leader>g"] = true,  -- group prefix
    ["<leader>d"] = true,  -- group prefix
    ["<leader>q"] = true,  -- group prefix expanded inline as (`q`/`h`/`r`/`l`/`d`)
    ["<leader>gz"] = true, -- buffer-local Pane Group zoom key
    ["<leader>tn"] = true, -- opt-in extras.test
    ["<leader>tf"] = true, -- opt-in extras.test
    ["<leader>tS"] = true, -- opt-in extras.test
    ["<leader>to"] = true, -- opt-in extras.test
    ["<leader>db"] = true, -- opt-in extras.debug
    ["<leader>du"] = true, -- opt-in extras.debug
    ["<leader>dA"] = true, -- opt-in extras.debug
    ["<leader>a<space>"] = true,
    ["<leader><space>"] = true,
    ["<leader><tab><tab>"] = true,
    ["<leader><tab>d"] = true,
    ["<leader><tab>]"] = true,
    ["<leader><tab>["] = true,
    ["<leader><tab>o"] = true,
  }
  for label, doc_txt in pairs({ ["README.md"] = readme_en, ["README.zh-CN.md"] = readme_zh }) do
    local normalized = doc_txt:gsub("\\|", "|")
    for raw_tok in normalized:gmatch("<leader>[%w%-%|%?]+") do
      local tok = raw_tok
      local is_prefix_pattern = normalized:find(tok .. "*", 1, true) ~= nil
        or normalized:find(tok .. "{", 1, true) ~= nil
      if not is_prefix_pattern and not doc_leader_allowlist[tok] then
        assert_true(
          known_leader_keys[tok] == true,
          label .. " cites unmapped or stale shortcut " .. tok
        )
      end
    end
  end

  -- Schema & semantic drift check: top-level keys, special options, module toggles, and extras
  -- must stay synchronized across README.md, README.zh-CN.md, and doc/avim.txt
  for _, cfg_key in ipairs({ "options", "modules", "extras", "lazy", "agent_powers", "core_plugin_opts" }) do
    assert_true(readme_en:find(cfg_key, 1, true) ~= nil, "README.md documents config key " .. cfg_key)
    assert_true(readme_zh:find(cfg_key, 1, true) ~= nil, "README.zh-CN.md documents config key " .. cfg_key)
    assert_true(help_doc:find(cfg_key, 1, true) ~= nil, "doc/avim.txt documents config key " .. cfg_key)
  end
  for opt_key in pairs(require("avim.core.options").SPECIAL_KEYS) do
    assert_true(readme_en:find(opt_key, 1, true) ~= nil, "README.md documents options." .. opt_key)
    assert_true(readme_zh:find(opt_key, 1, true) ~= nil, "README.zh-CN.md documents options." .. opt_key)
    assert_true(help_doc:find("`" .. opt_key .. "`", 1, true) ~= nil, "doc/avim.txt documents options." .. opt_key)
  end
  local all_mod_names = { "gitsigns" }
  for _, spec in ipairs(avim.MODULE_SPECS) do
    all_mod_names[#all_mod_names + 1] = spec.name
  end
  for _, mname in ipairs(all_mod_names) do
    assert_true(readme_en:find(mname .. " =", 1, true) ~= nil, "README.md documents module toggle " .. mname)
    assert_true(readme_zh:find(mname .. " =", 1, true) ~= nil, "README.zh-CN.md documents module toggle " .. mname)
    assert_true(help_doc:find("`" .. mname .. "`", 1, true) ~= nil, "doc/avim.txt documents module toggle " .. mname)
  end
  for _, ex_file in ipairs(vim.fn.glob(avim_root .. "/lua/avim/extras/*.lua", false, true)) do
    local ex_name = vim.fn.fnamemodify(ex_file, ":t:r")
    assert_true(readme_en:find(ex_name, 1, true) ~= nil, "README.md documents extra " .. ex_name)
    assert_true(readme_zh:find(ex_name, 1, true) ~= nil, "README.zh-CN.md documents extra " .. ex_name)
    assert_true(help_doc:find("`" .. ex_name .. "`", 1, true) ~= nil, "doc/avim.txt documents extra " .. ex_name)
  end

  -- Setup Kit contract check: files and commands referenced in avim-setup.md actually exist
  local setup_doc = table.concat(vim.fn.readfile(avim_root .. "/avim-setup.md"), "\n")
  for _, rel_asset in ipairs({ "scripts/preflight.lua", "scripts/install-skills.lua", "scripts/verify-user.lua", "bin/avim", "bin/avim.cmd" }) do
    assert_true(setup_doc:find(rel_asset, 1, true) ~= nil, "avim-setup.md references " .. rel_asset)
    assert_eq(vim.fn.filereadable(avim_root .. "/" .. rel_asset), 1, "Setup Kit asset exists: " .. rel_asset)
  end
  for _, token in ipairs({ ":AVimCustomize", ":AVimCustomizeVerify", "<leader>?", "<leader>S", '["which-key"]' }) do
    assert_true(setup_doc:find(token, 1, true) ~= nil, "avim-setup.md documents " .. token)
  end
  assert_eq(vim.fn.exists(":AVimCustomizeVerify"), 2, ":AVimCustomizeVerify referenced in avim-setup.md is registered")

  -- fs.write_file_atomic refuses non-atomic fallback when target is an existing directory
  local fs_mod = require("avim.core.fs")
  local bad_atomic_dir = tmp_state .. "/atomic_dir_target"
  vim.fn.mkdir(bad_atomic_dir, "p")
  local ok_at, at_err = fs_mod.write_file_atomic(bad_atomic_dir, { "nope" })
  assert_eq(ok_at, false, "fs.write_file_atomic fails cleanly on directory target")
  assert_true(type(at_err) == "string" and at_err ~= "", "fs.write_file_atomic returns error message")

  -- Public API boundary check: lua/avim/** must consume agent-buffer via ab.status() instead of internal vim.b.agent_buffer,
  -- and must consume project/workspace helpers via avim.core.project rather than removed platform.* names
  local removed_platform_fns = {
    "platform%.project_root",
    "platform%.project_name",
    "platform%.workspace",
    "platform%.relative_path",
    "platform%.find_git_root",
  }
  for _, lua_file in ipairs(vim.fn.glob(avim_root .. "/lua/avim/**/*.lua", false, true)) do
    local src = table.concat(vim.fn.readfile(lua_file), "\n")
    assert_true(
      src:find('require%s*%(?%s*["\']agent%-buffer%.') == nil,
      "aVim module must use agent-buffer public API instead of private agent-buffer.* submodule: " .. lua_file
    )
    assert_true(
      src:find('require%s*%(?%s*["\']loong%.') == nil and src:find('package%.loaded%[%s*["\']loong%.') == nil,
      "aVim module must use top-level loong facade instead of private loong.* submodule: " .. lua_file
    )
    assert_true(
      src:find("%.agent_buffer") == nil,
      "aVim module must use ab.status() instead of internal vim.b.agent_buffer: " .. lua_file
    )
    for _, pat in ipairs(removed_platform_fns) do
      assert_true(
        src:find(pat) == nil,
        "aVim module must use avim.core.project instead of " .. pat .. ": " .. lua_file
      )
    end
  end

  -- 9. Shared UI board primitive computes CJK/Unicode display widths & UTF-8 byte spans accurately
  local board = require("avim.ui.board")
  local cjk_line, cjk_spans = board.build_row({
    { "  " },
    { "中文标签", "AVimLabel", 12 }, -- 4 CJK chars = 8 display cells -> +4 spaces = 16 bytes
    { "  " },
    { "说明", "AVimMuted" },
  })
  assert_eq(vim.fn.strdisplaywidth(board.pad_display("中文标签", 12)), 12, "pad_display aligns CJK by display cells")
  assert_eq(#cjk_spans, 2, "build_row emits 2 highlight spans")
  assert_eq(cjk_line:sub(cjk_spans[1].start_col + 1, cjk_spans[1].end_col), "中文标签    ", "CJK label byte span matches exact UTF-8 bytes")
  assert_eq(cjk_line:sub(cjk_spans[2].start_col + 1, cjk_spans[2].end_col), "说明", "trailing CJK desc byte span matches exact UTF-8 bytes")

  -- 10. Loong appearance preferences persist cleanly and yield to explicit core_plugin_opts.loong
  theme.clear_loong_prefs()
  assert_eq(next(theme.saved_loong_prefs()), nil, "saved_loong_prefs starts empty after clear")
  assert_eq(theme.save_loong_pref("transparent", true), true, "save_loong_pref writes transparent=true")
  assert_eq(theme.save_loong_pref("border", "lattice"), true, "save_loong_pref writes border=lattice")
  local lp = theme.saved_loong_prefs()
  assert_eq(lp.transparent, true, "saved_loong_prefs reads back transparent")
  assert_eq(lp.border, "lattice", "saved_loong_prefs reads back border")
  local seen_patch = nil
  local prev_loong = package.loaded["loong"]
  local prev_popts = vim.g.avim_plugin_opts
  package.loaded["loong"] = setmetatable({
    configure = function(p)
      seen_patch = p
    end,
  }, { __index = prev_loong or {} })
  vim.g.avim_plugin_opts = { loong = { border = "ice" } }
  theme.setup({ colorscheme = "habamax" })
  package.loaded["loong"] = prev_loong
  vim.g.avim_plugin_opts = prev_popts
  assert_true(type(seen_patch) == "table" and seen_patch.transparent == true, "theme.setup restores persisted loong prefs")
  assert_eq(seen_patch.border, nil, "explicit core_plugin_opts.loong wins over persisted loong.json")
  theme.clear_loong_prefs()
  assert_eq(next(theme.saved_loong_prefs()), nil, "clear_loong_prefs deletes loong.json")

  -- AVim* semantic highlights derived via loong's public on_highlights hook track sub-theme switches
  if require("avim.core.platform").sibling_dir("loong.nvim") then
    local loong_mod = require("loong")
    loong_mod.setup({ theme = "只此青綠", variant = "default" })
    local song_title = vim.api.nvim_get_hl(0, { name = "AVimFloatTitle", link = false })
    assert_eq(song_title.fg, 0x66D9CE, "AVimFloatTitle tracks 只此青綠 ui_primary via loong on_highlights")
    loong_mod.setup({ theme = "封狼居胥", variant = "default" })
    local han_title = vim.api.nvim_get_hl(0, { name = "AVimFloatTitle", link = false })
    assert_eq(han_title.fg, 0xF0C239, "AVimFloatTitle tracks 封狼居胥 ui_primary via loong on_highlights")
    loong_mod.setup({ theme = "只此青綠", variant = "default" })
  end

  -- modules.dialogs = false disables snacks.input and snacks.picker.ui_select so stock vim.ui stays active
  avim._reset_for_test()
  avim.setup({ modules = { dialogs = false } })
  assert_eq(vim.g.avim_disabled_plugins.dialogs, true, "modules.dialogs=false records dialogs in avim_disabled_plugins")
  local snacks_spec = require("avim.plugins.snacks")[1]
  local snacks_opts = snacks_spec.opts(snacks_spec, {})
  assert_eq(snacks_opts.input.enabled, false, "modules.dialogs=false disables snacks.input")
  assert_eq(snacks_opts.picker.ui_select, false, "modules.dialogs=false disables snacks.picker.ui_select")
  avim._reset_for_test()
  avim.setup()

  -- theme.pick({ on_done }) fires callback on both selection and cancel (used by Settings -> Colorscheme return)
  local orig_ui_select = vim.ui.select
  local done_val = "unset"
  vim.ui.select = function(_, _, on_choice)
    on_choice(nil)
  end
  theme.pick({
    on_done = function(ch)
      done_val = ch
    end,
  })
  vim.wait(100, function() return done_val ~= "unset" end, 10)
  vim.ui.select = orig_ui_select
  assert_eq(done_val, nil, "theme.pick invokes on_done(nil) on cancel so Settings can reopen")

  -- palette.lua stays decoupled from loong's internal palette and submodules
  local pal_src = table.concat(vim.fn.readfile(avim_root .. "/lua/avim/ui/palette.lua"), "\n")
  assert_true(pal_src:find("active_palette", 1, true) == nil, "palette.lua does not read loong.active_palette()")
  assert_true(pal_src:find('require%s*%(?%s*["\']loong%.') == nil, "palette.lua uses only top-level loong facade")
end)

vim.fn.delete(tmp_state, "rf")
vim.fn.delete(tmp_repo, "rf")

if not ok_test then
  error(test_err)
end

print("aVim theme & menu test PASSED")

-- Headless integration test for Review, Diagnostics/LSP, Agent routing, CLI Agent Config, and Plan.
-- Run: nvim --headless -u NONE -l aVim/tests/review_and_config.lua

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

local function git(dir, args)
  local cmd = { "git", "-C", dir, "-c", "core.quotepath=false" }
  for _, a in ipairs(args) do
    cmd[#cmd + 1] = a
  end
  local res = vim.system(cmd, { text = true }):wait()
  assert_eq(res.code, 0, "git " .. table.concat(args, " ") .. ": " .. (res.stderr or ""))
  return res.stdout or ""
end

local script = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p"):gsub("\\", "/")
local avim_root = script:match("^(.*)/tests/review_and_config%.lua$")
assert_true(avim_root ~= nil, "resolve aVim root")

local tmp_state = vim.fn.tempname()
vim.g.avim_state_dir = tmp_state
vim.go.loadplugins = true
vim.g.avim_no_bootstrap = true
vim.opt.rtp:prepend(avim_root)

require("avim").setup()

local tmp = vim.fn.tempname()
vim.fn.mkdir(tmp, "p")

local ok_test, test_err = pcall(function()
  git(tmp, { "init" })
  git(tmp, { "config", "user.email", "test@example.com" })
  git(tmp, { "config", "user.name", "aVim Test" })

  vim.fn.writefile({ "local x = 1", "return x" }, tmp .. "/app.lua")
  vim.fn.writefile({ "旧内容" }, tmp .. "/中文.txt")
  vim.fn.writefile({ "rename me" }, tmp .. "/old_name.lua")
  git(tmp, { "add", "app.lua", "中文.txt", "old_name.lua" })
  git(tmp, { "commit", "-m", "initial" })

  -- Modify tracked ASCII + Chinese file, rename a file, add spaced untracked file
  vim.fn.writefile({ "local x = 2", "local y = 3", "return x + y" }, tmp .. "/app.lua")
  vim.fn.writefile({ "新内容" }, tmp .. "/中文.txt")
  git(tmp, { "mv", "old_name.lua", "new_name.lua" })
  vim.fn.writefile({ "print('hello')" }, tmp .. "/my file.lua")

  -- 1. Workspace git branch detection (sync + cached)
  local ws = require("avim.workspace")
  local branch = ws.git_branch(tmp)
  assert_true(type(branch) == "string" and #branch > 0, "git branch detected")

  -- 2. Review: UTF-8/Chinese, spaces, and renames parsed cleanly via -z
  local review = require("avim.review")
  local changed = review.changed_files(tmp)
  assert_eq(#changed, 4, "4 changed files detected (app.lua, 中文.txt, new_name.lua, my file.lua)")

  local by_path = {}
  for _, e in ipairs(changed) do
    by_path[e.path] = e
  end
  assert_true(by_path["app.lua"] ~= nil, "app.lua detected")
  assert_eq(by_path["app.lua"].added, 3, "app.lua numstat added lines counted")
  assert_eq(by_path["app.lua"].deleted, 2, "app.lua numstat deleted lines counted")
  assert_true(by_path["中文.txt"] ~= nil, "Chinese filename 中文.txt parsed without octal corruption")
  assert_eq(by_path["中文.txt"].added, 1, "Chinese file numstat added count parsed")
  assert_eq(by_path["中文.txt"].deleted, 1, "Chinese file numstat deleted count parsed")
  assert_true(by_path["new_name.lua"] ~= nil, "renamed file resolves to new_name.lua")
  assert_true(by_path["my file.lua"] ~= nil, "spaced filename parsed cleanly")
  assert_eq(by_path["my file.lua"].added, 1, "untracked spaced file line count computed")

  -- 2b. git_ops.parse_numstat_z handles renames, binary files, UTF-8, and spaces cleanly
  local git_ops = require("avim.review.git_ops")
  local parsed_ns = git_ops.parse_numstat_z(
    "12\t3\t中文 路径.lua\0"
      .. "-\t-\tassets/logo.png\0"
      .. "4\t1\t\0old/a.lua\0new/b.lua\0"
  )
  assert_eq(parsed_ns["中文 路径.lua"].added, 12, "parse_numstat_z parses UTF-8 spaced added")
  assert_eq(parsed_ns["中文 路径.lua"].deleted, 3, "parse_numstat_z parses UTF-8 spaced deleted")
  assert_eq(parsed_ns["assets/logo.png"].binary, true, "parse_numstat_z marks binary file")
  assert_eq(parsed_ns["new/b.lua"].added, 4, "parse_numstat_z resolves rename target path")
  assert_eq(parsed_ns["new/b.lua"].deleted, 1, "parse_numstat_z preserves rename deleted count")

  -- 3. Review multi-tab open, sidebar +N/-M overview & HEAD scratch buffer path resolution
  local opened = review.open(tmp)
  assert_true(opened, "review tab opened")
  assert_eq(#vim.api.nvim_list_tabpages(), 2, "review opened in dedicated tab")
  local wins = vim.api.nvim_tabpage_list_wins(0)
  assert_eq(#wins, 3, "review tab has 3 panes (files, HEAD, working tree)")

  -- Verify sidebar renders total +N/-M scale, per-file stats, active indicator, and [c] comment hint
  local sidebar_win, sidebar_buf = nil, nil
  for _, w in ipairs(wins) do
    local b = vim.api.nvim_win_get_buf(w)
    if vim.bo[b].filetype == "avim-review-files" then
      sidebar_win = w
      sidebar_buf = b
      break
    end
  end
  assert_true(sidebar_buf ~= nil, "review sidebar buffer present")
  local sidebar_text = table.concat(vim.api.nvim_buf_get_lines(sidebar_buf, 0, -1, false), "\n")
  assert_true(sidebar_text:find("Changed Files (4)", 1, true) ~= nil, "sidebar shows file count")
  assert_true(sidebar_text:find("+5 -3", 1, true) ~= nil, "sidebar header shows total +N -M scale")
  assert_true(sidebar_text:find("+3 -2", 1, true) ~= nil, "sidebar shows app.lua +3 -2 scale")
  assert_true(sidebar_text:find("[c] comment", 1, true) ~= nil, "sidebar hints [c] file comment")
  assert_true(sidebar_text:find("▸", 1, true) ~= nil, "sidebar marks active reviewed file")

  local cur_win = vim.api.nvim_get_current_win()
  local cur_buf = vim.api.nvim_win_get_buf(cur_win)
  assert_eq(vim.bo[cur_buf].buftype, "", "working-tree pane is a real file buffer for autoread")
  assert_eq(vim.wo[cur_win].diff, true, "working-tree pane is in diff mode")

  -- Verify HEAD scratch buffer carries real relative path metadata
  local head_buf = nil
  for _, w in ipairs(wins) do
    local b = vim.api.nvim_win_get_buf(w)
    if vim.b[b].avim_review_head then
      head_buf = b
      break
    end
  end
  assert_true(head_buf ~= nil, "HEAD scratch buffer marked with avim_review_head")
  assert_true(type(vim.b[head_buf].avim_review_relpath) == "string", "HEAD buffer carries real relpath")

  review.close()
  assert_eq(#vim.api.nvim_list_tabpages(), 1, "multi-tab review closed cleanly")

  -- 4. Single-tab close tears down all review panes cleanly
  assert_true(review.open(tmp), "re-open review for single-tab test")
  -- Close the first tab so review_tab becomes the ONLY tab
  vim.cmd("tabfirst | tabclose")
  assert_eq(#vim.api.nvim_list_tabpages(), 1, "review is now the sole tab")
  assert_eq(#vim.api.nvim_tabpage_list_wins(0), 3, "sole tab still has 3 review panes")
  review.close()
  assert_eq(#vim.api.nvim_tabpage_list_wins(0), 1, "single-tab close leaves exactly 1 normal window")
  assert_eq(vim.wo[0].diff, false, "single-tab close turns off diff mode")

  -- 5. Multi-agent target selection picks MOST RECENTLY FOCUSED (not oldest)
  local agent_mod = require("avim.agent")
  local ab = require("agent-buffer")
  local orig_list = ab.list
  local orig_send = ab.send
  local orig_status = ab.status
  local orig_mark_focused = ab.mark_focused
  local b1 = vim.api.nvim_create_buf(false, true)
  local b2 = vim.api.nvim_create_buf(false, true)
  local mock_focus_seq = 0
  local mock_focus = {}
  local mock_status = {
    [b1] = { bufnr = b1, profile = "claude", status = "running", running = true },
    [b2] = { bufnr = b2, profile = "codex", status = "running", running = true },
  }
  ab.mark_focused = function(b)
    if mock_status[b] then
      mock_focus_seq = mock_focus_seq + 1
      mock_focus[b] = mock_focus_seq
      return true
    end
    return false
  end
  ab.status = function(b)
    local st = mock_status[b]
    if st then
      return vim.tbl_extend("force", st, { focused_at = mock_focus[b] or 0 })
    end
    return orig_status(b)
  end
  ab.list = function()
    -- Mimic agent-buffer.list() ascending started_at order (b1 oldest, b2 newer) with runtime focused_at
    return {
      { bufnr = b1, profile = "claude", status = "running", started_at = 100, focused_at = mock_focus[b1] or 0 },
      { bufnr = b2, profile = "codex", status = "running", started_at = 200, focused_at = mock_focus[b2] or 0 },
    }
  end
  local last_sent_buf = nil
  local last_sent_text = nil
  ab.send = function(text, opts)
    last_sent_text = text
    last_sent_buf = opts and opts.bufnr
    return true
  end

  agent_mod._reset_for_test()
  -- Without explicit focus, should pick most recently started (b2), NOT oldest (b1)
  assert_eq(agent_mod.running()[1].bufnr, b2, "default target is newest running agent, not oldest")
  -- After focusing b1, should pick b1
  agent_mod.mark_focused(b1)
  assert_eq(agent_mod.running()[1].bufnr, b1, "focused agent b1 takes priority")
  -- After focusing b2, review.send_selection should deliver to b2 and map HEAD buffer to real relpath
  agent_mod.mark_focused(b2)
  local head_test_buf = vim.api.nvim_create_buf(false, true)
  vim.b[head_test_buf].avim_review_head = true
  vim.b[head_test_buf].avim_review_relpath = "中文.txt"
  local sent = review.send_selection({
    bufnr = head_test_buf,
    line1 = 1,
    line2 = 1,
    lines = { "旧内容" },
    comment = "check HEAD version",
  })
  assert_eq(sent, true, "review.send_selection succeeded")
  assert_eq(last_sent_buf, b2, "review comment delivered to most recently focused agent b2")
  assert_true(last_sent_text:find("中文.txt:L1", 1, true) ~= nil, "HEAD buffer payload carries real UTF-8 relpath")
  assert_true(last_sent_text:find("(HEAD snapshot)", 1, true) ~= nil, "HEAD buffer payload notes HEAD snapshot")
  assert_true(last_sent_text:find("HEAD:", 1, true) == nil, "HEAD buffer payload does not leak bogus HEAD: prefix")

  -- 5a. File-level comment formatting, direct delivery, and sidebar `c` / `:AVimReviewFileComment` smart routing
  local file_payload = review.format_file_payload({
    path = "new_name.lua",
    old_path = "old_name.lua",
    status = "R",
    added = 4,
    deleted = 1,
    comment = "keep this module cohesive",
  })
  assert_true(file_payload:find("`old_name.lua -> new_name.lua` (file-level, R, +4 -1)", 1, true) ~= nil, "file-level payload carries rename, status, and +N/-M scale")
  assert_true(file_payload:find("Comment: keep this module cohesive", 1, true) ~= nil, "file-level payload carries comment text")

  assert_true(review.open(tmp), "open review for sidebar file-comment routing test")
  local sb_win, sb_buf = nil, nil
  for _, w in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    local b = vim.api.nvim_win_get_buf(w)
    if vim.bo[b].filetype == "avim-review-files" then
      sb_win = w
      sb_buf = b
      break
    end
  end
  assert_true(sb_win ~= nil and sb_buf ~= nil, "located sidebar window for file-comment test")
  vim.api.nvim_set_current_win(sb_win)
  vim.api.nvim_win_set_cursor(sb_win, { 3, 1 })
  last_sent_text = nil
  local sb_sent = review.send_selection({ comment = "simplify file structure" })
  assert_eq(sb_sent, true, "send_selection in sidebar succeeded via file-level comment")
  assert_true(last_sent_text ~= nil and last_sent_text:find("(file-level", 1, true) ~= nil, "sidebar send_selection routes to file-level comment")
  assert_true(last_sent_text:find("```", 1, true) == nil, "sidebar file-level comment does not leak sidebar UI text as code block")
  review.close()

  -- 5b. Multi-agent async picker returns (nil, "pending") and delivers true via on_done when chosen
  local orig_ui_select = vim.ui.select
  local deferred_cb = nil
  local deferred_items = nil
  vim.ui.select = function(items, _, cb)
    deferred_items = items
    deferred_cb = cb
  end
  local async_done = nil
  local p_ok, p_status = agent_mod.send("hello multi", {
    prompt_multi = true,
    on_done = function(ok) async_done = ok end,
  })
  assert_eq(p_ok, nil, "async multi-agent picker returns nil (not false)")
  assert_eq(p_status, "pending", "async multi-agent picker reports 'pending' status")
  assert_eq(async_done, nil, "on_done not called prematurely while picker is open")
  deferred_cb(deferred_items[1])
  assert_eq(async_done, true, "on_done receives true once user picks target agent")

  -- Synchronous cancellation returns (false, "cancelled")
  vim.ui.select = function(_, _, cb) cb(nil) end
  local cancel_done = nil
  local c_ok, c_status = agent_mod.send("cancel me", {
    prompt_multi = true,
    on_done = function(ok) cancel_done = ok end,
  })
  assert_eq(c_ok, false, "cancelled picker returns false")
  assert_eq(c_status, "cancelled", "cancelled picker reports 'cancelled'")
  assert_eq(cancel_done, false, "cancelled picker invokes on_done(false)")
  vim.ui.select = orig_ui_select

  -- 5c. review.send_selection with async vim.ui.input returns (nil, "pending")
  local orig_ui_input = vim.ui.input
  local input_cb = nil
  vim.ui.input = function(_, cb) input_cb = cb end
  local rev_done = nil
  local r_ok, r_status = review.send_selection({
    bufnr = head_test_buf,
    line1 = 1,
    line2 = 1,
    lines = { "旧内容" },
    ask_comment = true,
    on_done = function(ok) rev_done = ok end,
  })
  assert_eq(r_ok, nil, "async comment input returns nil (not false)")
  assert_eq(r_status, "pending", "async comment input reports 'pending'")
  input_cb(nil)
  assert_eq(rev_done, false, "cancelled comment input invokes on_done(false)")
  vim.ui.input = orig_ui_input

  -- 5d. agent.send prefers the current project's running Agent over a more-recently-focused Agent in another project
  local proj_a = tmp .. "/proj_alpha"
  local proj_b = tmp .. "/proj_beta"
  vim.fn.mkdir(proj_a, "p")
  vim.fn.mkdir(proj_b, "p")
  local buf_a = vim.api.nvim_create_buf(false, true)
  local buf_b = vim.api.nvim_create_buf(false, true)
  mock_status[buf_a] = { bufnr = buf_a, profile = "claude", status = "running", running = true, cwd = proj_a }
  mock_status[buf_b] = { bufnr = buf_b, profile = "codex", status = "running", running = true, cwd = proj_b }
  ab.list = function()
    return {
      { bufnr = buf_a, profile = "claude", status = "running", cwd = proj_a, started_at = 10, focused_at = mock_focus[buf_a] or 0 },
      { bufnr = buf_b, profile = "codex", status = "running", cwd = proj_b, started_at = 20, focused_at = mock_focus[buf_b] or 0 },
    }
  end
  local last_sent_buf = nil
  ab.send = function(_, sopts)
    last_sent_buf = sopts and sopts.bufnr
    return true
  end
  agent_mod._reset_for_test()
  agent_mod.mark_focused(buf_b) -- buf_b in proj_beta is globally more recent
  local scoped_ok = agent_mod.send("ping alpha", { root = proj_a })
  assert_eq(scoped_ok, true, "project-scoped send succeeded")
  assert_eq(last_sent_buf, buf_a, "agent.send prefers current project's Agent over another project's recent Agent")

  ab.list = orig_list
  ab.send = orig_send
  ab.status = orig_status
  ab.mark_focused = orig_mark_focused
  agent_mod._reset_for_test()

  -- 6. Diagnostics formatting (line vs whole buffer)
  local diag_mod = require("avim.review.diagnostics")
  local diag_buf = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_buf_set_name(diag_buf, tmp .. "/diag_sample.lua")
  vim.api.nvim_buf_set_lines(diag_buf, 0, -1, false, { "local x = 2", "local y = 3", "return x + y" })
  local ns = vim.api.nvim_create_namespace("avim_test_diag")
  vim.diagnostic.set(ns, diag_buf, {
    { lnum = 0, col = 6, severity = vim.diagnostic.severity.ERROR, message = "unused x", source = "lua_ls" },
    { lnum = 2, col = 0, severity = vim.diagnostic.severity.WARN, message = "check return", source = "lua_ls" },
  })
  local line_payload = diag_mod.format_diagnostics(diag_buf, { all = false, lnum = 0 })
  assert_true(line_payload ~= nil and line_payload:find("unused x", 1, true) ~= nil, "line diagnostic formatted")
  assert_true(line_payload:find("check return", 1, true) == nil, "line diagnostic excludes other lines")
  local all_payload = diag_mod.format_diagnostics(diag_buf, { all = true })
  assert_true(all_payload ~= nil and all_payload:find("check return", 1, true) ~= nil, "buffer diagnostics include all")

  -- 6b. Diagnostics apply aVim defaults on stock Neovim 0.13 AND preserve explicit false overrides
  vim.diagnostic.config({ severity_sort = false, virtual_text = false, float = true })
  diag_mod.setup({ lsp = false })
  local default_dcfg = vim.diagnostic.config()
  assert_eq(default_dcfg.severity_sort, true, "stock Neovim 0.13 receives aVim severity_sort=true default")
  assert_true(type(default_dcfg.virtual_text) == "table" and default_dcfg.virtual_text.prefix == "●", "stock Neovim 0.13 receives aVim virtual_text default")
  local want_fb = (vim.fn.exists("+winborder") == 1 and type(vim.o.winborder) == "string" and vim.o.winborder ~= "")
      and vim.o.winborder
    or "solid"
  assert_true(type(default_dcfg.float) == "table" and default_dcfg.float.border == want_fb, "stock Neovim 0.13 receives harmonized diagnostic float border default")

  -- Explicit opts.diagnostic = { false, false, false } is strictly respected
  local user_next_diag_called = false
  vim.keymap.set("n", "]d", function() user_next_diag_called = true end, { desc = "user custom ]d" })
  diag_mod.setup({
    lsp = false,
    diagnostic = { severity_sort = false, virtual_text = false, float = false },
  })
  local dcfg = vim.diagnostic.config()
  assert_eq(dcfg.severity_sort, false, "explicit severity_sort=false preserved")
  assert_eq(dcfg.virtual_text, false, "explicit virtual_text=false preserved")
  assert_eq(dcfg.float, false, "explicit float=false preserved")
  local custom_desc = nil
  for _, m in ipairs(vim.api.nvim_get_keymap("n")) do
    if m.lhs == "]d" then custom_desc = m.desc end
  end
  assert_eq(custom_desc, "user custom ]d", "existing global ]d NOT overwritten by diagnostics.setup")
  pcall(vim.keymap.del, "n", "]d")

  vim.keymap.set("n", "gd", function() end, { desc = "user global gd" })
  local lsp_buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_exec_autocmds("LspAttach", { buffer = lsp_buf, data = { client_id = 1 } })
  local buf_gd = false
  for _, m in ipairs(vim.api.nvim_buf_get_keymap(lsp_buf, "n")) do
    if m.lhs == "gd" then buf_gd = true end
  end
  assert_eq(buf_gd, false, "global user gd is NOT shadowed by buffer-local LSP mapping")
  pcall(vim.keymap.del, "n", "gd")

  local orig_enable = vim.lsp.enable
  vim.lsp.enable = function() return false end
  diag_mod.setup({ lsp = { servers = { fake_srv = { cmd = { vim.v.progpath }, filetypes = { "lua" } } } } })
  assert_eq(#diag_mod.enabled_servers(), 0, "failed vim.lsp.enable returning false not recorded as active")
  vim.lsp.enable = orig_enable

  -- 7. Agent Config discovery + strict JSON/JSONC validation + native :write preservation
  local agent_cfg = require("avim.agent_config")
  local discovered = agent_cfg.discover(tmp)
  assert_true(#discovered >= 10, "agent_config discovers all 6 built-in profiles + project configs")
  -- OpenCode global config uses ~/.config/opencode/opencode.json on Windows by default
  local oc_global = nil
  for _, e in ipairs(discovered) do
    if e.profile == "opencode" and e.scope == "global" then oc_global = e end
  end
  assert_true(oc_global ~= nil and oc_global.path:find("/.config/opencode/opencode.json", 1, true) ~= nil, "OpenCode global path defaults to ~/.config/opencode/opencode.json")

  local json_buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(json_buf, 0, -1, false, { '{"model": "claude"}' })
  assert_eq(agent_cfg.validate_json_buffer(json_buf), true, "valid JSON object passes validation")
  vim.api.nvim_buf_set_lines(json_buf, 0, -1, false, { '\239\187\191{"model": "claude"}' })
  assert_eq(agent_cfg.validate_json_buffer(json_buf), true, "UTF-8 BOM JSON object passes validation")
  -- Copilot-style JSONC (// line comment, /* block comment */, URL inside string, trailing comma)
  vim.api.nvim_buf_set_lines(json_buf, 0, -1, false, {
    "// Copilot CLI configuration",
    "{",
    '  "endpoint": "https://api.github.com/v1", /* inline block */',
    '  "trusted": true,',
    "}",
  })
  assert_eq(agent_cfg.validate_json_buffer(json_buf), true, "JSONC with comments & trailing comma passes validation")
  vim.api.nvim_buf_set_lines(json_buf, 0, -1, false, { "/* unclosed comment", '{"a": 1}' })
  assert_eq(agent_cfg.validate_json_buffer(json_buf), false, "unclosed /* comment rejected")
  vim.api.nvim_buf_set_lines(json_buf, 0, -1, false, { "   " })
  assert_eq(agent_cfg.validate_json_buffer(json_buf), false, "empty JSON fails validation")
  vim.api.nvim_buf_set_lines(json_buf, 0, -1, false, { "null" })
  assert_eq(agent_cfg.validate_json_buffer(json_buf), false, "bare JSON null rejected")
  vim.api.nvim_buf_set_lines(json_buf, 0, -1, false, { "[]" })
  assert_eq(agent_cfg.validate_json_buffer(json_buf), false, "empty JSON array [] rejected")
  vim.api.nvim_buf_set_lines(json_buf, 0, -1, false, { '{"broken": ' })
  assert_eq(agent_cfg.validate_json_buffer(json_buf), false, "invalid JSON fails validation")

  -- Pre-write protection: saving invalid JSON MUST fail and leave disk untouched!
  local cfg_json = tmp .. "/settings.json"
  vim.fn.writefile({ '{"ok": true}' }, cfg_json)
  agent_cfg.open_entry({ profile = "claude", label = "test.json", scope = "project", path = cfg_json, exists = true })
  vim.api.nvim_buf_set_lines(0, 0, -1, false, { "{ invalid json" })
  local ok_wjson = pcall(vim.cmd, "write")
  assert_eq(ok_wjson, false, "invalid JSON :write MUST fail")
  assert_eq(vim.fn.readfile(cfg_json)[1], '{"ok": true}', "disk JSON untouched after blocked write")
  -- `:write!` provides an explicit escape hatch so users are never locked out of saving their own config
  local ok_wjson_bang = pcall(vim.cmd, "write!")
  assert_eq(ok_wjson_bang, true, "invalid JSON :write! escape hatch succeeds")
  assert_eq(vim.fn.readfile(cfg_json)[1], "{ invalid json", "disk JSON updated after :write!")

  -- Saving a valid CRLF JSON config preserves CRLF line endings via native :write
  local crlf_json = tmp .. "/crlf_settings.json"
  local uv = vim.uv or vim.loop
  local fd = uv.fs_open(crlf_json, "w", 438)
  uv.fs_write(fd, '{\r\n  "model": "claude"\r\n}\r\n', 0)
  uv.fs_close(fd)
  agent_cfg.open_entry({ profile = "claude", label = "crlf.json", scope = "project", path = crlf_json, exists = true })
  vim.api.nvim_buf_set_lines(0, 0, -1, false, { "{", '  "model": "codex"', "}" })
  assert_eq(pcall(vim.cmd, "write"), true, "valid CRLF JSON write succeeds")
  local rfd = uv.fs_open(crlf_json, "r", 438)
  local rstat = uv.fs_fstat(rfd)
  local raw_saved = uv.fs_read(rfd, rstat.size, 0)
  uv.fs_close(rfd)
  assert_true(raw_saved:find("\r\n", 1, true) ~= nil, "CRLF line endings preserved on disk")

  -- `:write other.json` writes to other.json rather than clobbering original file
  local other_json = tmp .. "/other_copy.json"
  vim.api.nvim_buf_set_lines(0, 0, -1, false, { '{"copied": true}' })
  assert_eq(pcall(vim.cmd, "write " .. vim.fn.fnameescape(other_json)), true, ":write other.json succeeds")
  assert_eq(vim.fn.filereadable(other_json), 1, "other.json created by :write target")
  assert_true(table.concat(vim.fn.readfile(other_json), "\n"):find('"copied": true', 1, true) ~= nil, "other.json contains written content")
  assert_true(table.concat(vim.fn.readfile(crlf_json), "\n"):find('"model": "codex"', 1, true) ~= nil, "original file untouched by :write other.json")

  -- Existing user <leader>aR global keymap is NOT overwritten when opening a config buffer
  vim.keymap.set("n", "<leader>aR", function() end, { desc = "user custom aR" })
  local cfg_guard = tmp .. "/guard_settings.json"
  vim.fn.writefile({ '{"ok": true}' }, cfg_guard)
  agent_cfg.open_entry({ profile = "claude", label = "guard.json", scope = "project", path = cfg_guard, exists = true })
  local buf_ar = false
  for _, m in ipairs(vim.api.nvim_buf_get_keymap(0, "n")) do
    if m.lhs:find("aR", 1, true) then buf_ar = true end
  end
  assert_eq(buf_ar, false, "existing user <leader>aR mapping not shadowed by buffer-local restart map")
  pcall(vim.keymap.del, "n", "<leader>aR")

  -- TOML config saves cleanly via Neovim native :write
  local cfg_toml = tmp .. "/config.toml"
  vim.fn.writefile({ 'model = "o3"' }, cfg_toml)
  agent_cfg.open_entry({ profile = "codex", label = "test.toml", scope = "project", path = cfg_toml, exists = true })
  vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'model = "gpt-5"' })
  assert_eq(pcall(vim.cmd, "write"), true, "TOML config saves cleanly via native :write")
  assert_eq(vim.fn.readfile(cfg_toml)[1], 'model = "gpt-5"', "TOML config persisted cleanly")

  -- Non-git directory returns explicit git error rather than masquerading as a clean working tree
  local non_git = vim.fn.tempname() .. "_nongit"
  vim.fn.mkdir(non_git, "p")
  local ng_entries, ng_err = review.changed_files(non_git)
  assert_eq(#ng_entries, 0, "non-git dir returns 0 entries")
  assert_true(type(ng_err) == "string" and #ng_err > 0, "non-git dir reports explicit git error")
  vim.fn.delete(non_git, "rf")

  -- 7b. Nil-root fallback: changed_files() and stage_hunk() resolve project.root() cleanly when Review is closed
  local prev_cwd_nil = vim.fn.getcwd()
  vim.cmd.cd(vim.fn.fnameescape(tmp))
  review.close()
  local nil_entries, nil_err = review.changed_files()
  assert_eq(nil_err, nil, "changed_files() with nil root resolves project root cleanly")
  assert_true(#nil_entries >= 1, "changed_files() with nil root returns dirty entries")
  local hk_file = tmp .. "/hunk_nil_root.lua"
  vim.fn.writefile({ "local x = 1" }, hk_file)
  assert_eq(vim.system({ "git", "-C", tmp, "add", "hunk_nil_root.lua" }, { text = true }):wait().code, 0, "git add hunk_nil_root.lua")
  assert_eq(vim.system({ "git", "-C", tmp, "commit", "-m", "add hunk_nil_root" }, { text = true }):wait().code, 0, "git commit hunk_nil_root.lua")
  vim.fn.writefile({ "local x = 2" }, hk_file)
  vim.cmd("edit " .. vim.fn.fnameescape(hk_file))
  local ok_nil_stage = review.stage_hunk()
  assert_eq(ok_nil_stage, true, "stage_hunk() with nil root succeeds while Review tab is closed")
  vim.cmd.cd(vim.fn.fnameescape(prev_cwd_nil))

  -- 8. Spec workspace seeding & re-opening an unsaved buffer preserves dirty state without silent write
  local spec_mod = require("avim.spec")
  local spec_buf = spec_mod.open({ root = tmp })
  local spec_lines = table.concat(vim.api.nvim_buf_get_lines(spec_buf, 0, -1, false), "\n")
  assert_true(spec_lines:find("# Spec", 1, true) ~= nil, "new spec.md seeded with clean template")
  vim.api.nvim_buf_set_lines(spec_buf, -1, -1, false, { "unsaved draft line" })
  assert_eq(vim.bo[spec_buf].modified, true, "spec buffer marked modified")
  local spec_buf_again = spec_mod.open({ root = tmp })
  assert_eq(spec_buf_again, spec_buf, "re-opening spec reuses existing buffer")
  assert_eq(vim.bo[spec_buf].modified, true, "re-opening spec preserves unsaved state without silent save")
  assert_eq(vim.fn.filereadable(tmp .. "/spec.md"), 0, "unsaved spec.md was not silently written to disk")

  -- Line diagnostic float uses <leader>dd so <leader>d* debug mappings suffer zero prefix lag
  assert_true(vim.fn.maparg("<leader>dd", "n") ~= "", "<leader>dd mapped for line diagnostics")
  assert_eq(vim.fn.maparg("<leader>d", "n"), "", "<leader>d not directly mapped to avoid prefix collision")

  -- 9. Strict module disabling hides disabled modules from Dashboard
  local avim = require("avim")
  avim._reset_for_test()
  avim.setup({ modules = { review = false, spec = false } })
  assert_eq(avim.is_enabled("review"), false, "review module disabled")
  assert_eq(avim.is_enabled("spec"), false, "spec module disabled")
  local dbuf = require("avim.ui.dashboard").open()
  local dtext = table.concat(vim.api.nvim_buf_get_lines(dbuf, 0, -1, false), "\n")
  assert_true(dtext:find("Diff Review", 1, true) == nil, "disabled review hidden from Dashboard")
  assert_true(dtext:find("↳ Spec", 1, true) == nil, "disabled spec hidden from Dashboard")
end)

vim.fn.delete(tmp, "rf")
vim.fn.delete(tmp_state, "rf")

if not ok_test then
  error(test_err)
end

print("aVim review & config test PASSED")

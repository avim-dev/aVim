-- Headless integration test for Test runner, Quickfix, UAT checklists, Debug repro, and lazy Extras.
-- Run: nvim --headless -u NONE -l aVim/tests/test_and_debug.lua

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
local avim_root = script:match("^(.*)/tests/test_and_debug%.lua$")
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

  local test_mod = require("avim.test")
  local debug_mod = require("avim.debug")
  assert_eq(vim.fn.exists(":AVimTestStop"), 2, ":AVimTestStop command registered")
  assert_eq(vim.fn.exists(":AVimDebugStop"), 2, ":AVimDebugStop command registered")

  -- 1. Auto-detect project test runners (and do NOT mis-detect arbitrary tests/smoke.lua as aVim)
  vim.fn.mkdir(tmp_proj .. "/tests", "p")
  vim.fn.writefile({ "print('unrelated')" }, tmp_proj .. "/tests/smoke.lua")
  assert_eq(test_mod.detect_command(tmp_proj), nil, "unrelated tests/smoke.lua without lua/avim/init.lua is not detected as aVim")
  vim.fn.delete(tmp_proj .. "/tests", "rf")

  vim.fn.writefile({ '{"name": "demo"}' }, tmp_proj .. "/package.json")
  assert_eq(test_mod.detect_command(tmp_proj), nil, "package.json without scripts.test is not mis-detected as npm test")
  vim.fn.writefile({ '{"name": "demo", "scripts": {"test": "vitest run"}}' }, tmp_proj .. "/package.json")
  assert_eq(table.concat(test_mod.detect_command(tmp_proj), " "), "npm test", "detect npm test when scripts.test is defined")
  vim.fn.writefile({ "[project]" }, tmp_proj .. "/pyproject.toml")
  assert_eq(table.concat(test_mod.detect_command(tmp_proj), " "), "pytest", "detect pytest")
  vim.fn.writefile({ "module demo" }, tmp_proj .. "/go.mod")
  assert_eq(table.concat(test_mod.detect_command(tmp_proj), " "), "go test ./...", "detect go test")
  vim.fn.writefile({ "[package]" }, tmp_proj .. "/Cargo.toml")
  assert_eq(table.concat(test_mod.detect_command(tmp_proj), " "), "cargo test", "detect cargo test")

  -- 2. Real async failing test command -> Quickfix populated -> handoff to focused Agent
  local nvim_exe = vim.v.progpath
  local fail_script = tmp_proj .. "/fail_case.lua"
  vim.fn.writefile({
    'io.stderr:write("src/app.lua:42:7: assertion failed: expected 1 got 2\\n")',
    "os.exit(1)",
  }, fail_script)

  local done_rec = nil
  test_mod.run({ nvim_exe, "--headless", "-u", "NONE", "-l", fail_script }, {
    root = tmp_proj,
    open_output = false,
    on_done = function(rec)
      done_rec = rec
    end,
  })
  assert_true(vim.wait(5000, function() return done_rec ~= nil end, 20), "async test run finished")
  assert_eq(done_rec.code, 1, "failing test exit code captured")

  local out_buf = nil
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_valid(b) and vim.bo[b].filetype == "avim-test-output" then
      out_buf = b
      break
    end
  end
  assert_true(out_buf ~= nil, "test output scratch buffer created")
  local out_ns = vim.api.nvim_create_namespace("avim_test_output_hl")
  local out_marks = vim.api.nvim_buf_get_extmarks(out_buf, out_ns, 0, -1, { details = true })
  local seen_hls = {}
  for _, m in ipairs(out_marks) do
    if m[4] and m[4].hl_group then
      seen_hls[m[4].hl_group] = true
    end
  end
  assert_true(seen_hls["AVimBadgeError"] and seen_hls["AVimBorder"] and seen_hls["AVimKey"], "test output buffer uses unified AVim* highlights via board.render")

  local qf = vim.fn.getqflist()
  assert_true(#qf >= 1, "Quickfix populated from failure output")
  assert_eq(qf[1].lnum, 42, "Quickfix parsed line number 42")

  -- 2b. Quickfix parser handles Windows drive+spaces, Chinese paths, Python tracebacks, extensionless Makefile, and embedded locations
  local parsed = test_mod.parse_quickfix_items(tmp_proj, {
    [[C:\Users\me\My Project\src\app.lua:42:7: boom]],
    "源码/中文 文件.lua:12: utf8 err",
    [[  File "C:\Users\me\My Project\handler.py", line 18, in run]],
    "Makefile:12: *** missing separator. Stop.",
    "src/main.lua:42:7: see other.lua:10:5: boom",
    "src/main.lua:42: see other.lua:10:5: boom",
  })
  assert_eq(#parsed, 6, "all 6 complex Quickfix paths parsed")
  assert_eq(parsed[1].filename, "C:/Users/me/My Project/src/app.lua", "Windows path with spaces preserved intact")
  assert_eq(parsed[1].lnum, 42, "Windows path line parsed")
  assert_true(parsed[2].filename:find("源码/中文 文件.lua", 1, true) ~= nil, "Chinese+space path preserved intact")
  assert_true(parsed[5].filename:find("src/main.lua", 1, true) ~= nil and parsed[5].filename:find("other.lua", 1, true) == nil, "embedded location does not hijack file:line:col")
  assert_eq(parsed[5].lnum, 42, "embedded location line stays 42")
  assert_eq(parsed[5].col, 7, "embedded location col stays 7")
  assert_true(parsed[6].filename:find("src/main.lua", 1, true) ~= nil and parsed[6].filename:find("other.lua", 1, true) == nil, "embedded location does not hijack file:line")
  assert_eq(parsed[6].lnum, 42, "embedded location (no col) line stays 42")
  assert_eq(parsed[3].filename, "C:/Users/me/My Project/handler.py", "Python traceback path parsed")
  assert_eq(parsed[3].lnum, 18, "Python traceback line parsed")
  assert_true(parsed[4].filename:find("Makefile", 1, true) ~= nil and parsed[4].lnum == 12, "extensionless Makefile:12 parsed")

  -- Mock agent-buffer to verify failure & Quickfix handoff reaches focused Agent
  local ab = require("agent-buffer")
  local agent_mod = require("avim.agent")
  local orig_list, orig_send, orig_status = ab.list, ab.send, ab.status
  local target_buf = vim.api.nvim_create_buf(false, true)
  ab.status = function(b)
    if b == target_buf then
      return { bufnr = target_buf, profile = "claude", status = "running", running = true }
    end
    return orig_status(b)
  end
  ab.list = function()
    return { { bufnr = target_buf, profile = "claude", status = "running", started_at = 100 } }
  end
  local sent_messages = {}
  ab.send = function(text, opts)
    sent_messages[#sent_messages + 1] = { text = text, bufnr = opts and opts.bufnr, submit = opts and opts.submit }
    return true
  end
  agent_mod._reset_for_test()
  agent_mod.mark_focused(target_buf)

  assert_eq(test_mod.send_last_failure({ root = tmp_proj }), true, "send_last_failure succeeded")
  assert_eq(sent_messages[1].bufnr, target_buf, "test failure sent to focused agent")
  assert_true(sent_messages[1].text:find("assertion failed", 1, true) ~= nil, "payload includes test error output")

  assert_eq(test_mod.send_quickfix(), true, "send_quickfix succeeded")
  assert_true(sent_messages[2].text:find(":42:", 1, true) ~= nil, "Quickfix payload includes line 42")

  -- 2c. Passing test must not wipe out a user's :grep Quickfix list
  vim.fn.setqflist({}, "r", { title = ":grep foo", items = { { filename = "a.lua", lnum = 1, text = "match" } } })
  local pass_script = tmp_proj .. "/pass_case.lua"
  vim.fn.writefile({ "print('ok')" }, pass_script)
  local pass_done = nil
  test_mod.run({ nvim_exe, "--headless", "-u", "NONE", "-l", pass_script }, {
    root = tmp_proj,
    open_output = false,
    on_done = function(rec) pass_done = rec end,
  })
  assert_true(vim.wait(5000, function() return pass_done ~= nil end, 20), "passing test run finished")
  assert_eq(pass_done.code, 0, "passing test exited 0")
  assert_eq(#vim.fn.getqflist(), 1, "user :grep Quickfix preserved on passing test")

  -- 2c-2. send_last_failure refuses to misreport passing test (code 0) unless force=true
  local before_count = #sent_messages
  local p_sent, p_reason = test_mod.send_last_failure({ root = tmp_proj })
  assert_eq(p_sent, false, "send_last_failure does not send passing test by default")
  assert_eq(p_reason, "passed", "send_last_failure reports 'passed' reason")
  assert_eq(#sent_messages, before_count, "no spurious message sent on passing test")
  local f_payload = test_mod.format_failure_payload(pass_done)
  assert_true(f_payload:find("Test command failed", 1, true) == nil, "code 0 payload does not say 'Test command failed'")

  -- 2d. Failing test pushes a new "aVim Test" list onto Quickfix stack instead of destroying :grep
  local prev_qf_nr = vim.fn.getqflist({ nr = 0 }).nr
  local fail_done2 = nil
  test_mod.run({ nvim_exe, "--headless", "-u", "NONE", "-l", fail_script }, {
    root = tmp_proj,
    open_output = false,
    on_done = function(rec) fail_done2 = rec end,
  })
  assert_true(vim.wait(5000, function() return fail_done2 ~= nil end, 20), "failing test with existing :grep finished")
  assert_eq(vim.fn.getqflist({ title = 1 }).title, "aVim Test", "active Quickfix list shows failing test items")
  local preserved_grep = vim.fn.getqflist({ nr = prev_qf_nr, title = 1, items = 1 })
  assert_eq(preserved_grep.title, ":grep foo", "user :grep Quickfix list preserved on stack (:colder)")
  assert_eq(#preserved_grep.items, 1, "user :grep Quickfix items intact")

  -- 2e. Missing test executable fails gracefully (no synchronous vim.system ENOENT throw)
  local missing_rec = nil
  local ok_missing = pcall(function()
    test_mod.run({ "avim_nonexistent_test_bin_999" }, {
      root = tmp_proj,
      open_output = false,
      on_done = function(rec) missing_rec = rec end,
    })
  end)
  assert_eq(ok_missing, true, "missing test executable does not throw synchronously")
  assert_true(missing_rec ~= nil and missing_rec.code == -1, "missing test executable invokes on_done with code -1")

  -- 3. UAT checklist seeding & checkbox toggle
  local uat_buf = test_mod.open_uat({ root = tmp_proj, with_agent = false })
  local uat_lines = vim.api.nvim_buf_get_lines(uat_buf, 0, -1, false)
  local check_row = nil
  for i, l in ipairs(uat_lines) do
    if l:find("- [ ]", 1, true) then
      check_row = i
      break
    end
  end
  assert_true(check_row ~= nil, "uat.md seeded with checklist items")
  assert_eq(test_mod.toggle_checkbox(uat_buf, check_row), true, "checkbox toggled to [x]")
  assert_true(vim.api.nvim_buf_get_lines(uat_buf, check_row - 1, check_row, false)[1]:find("- [x]", 1, true) ~= nil, "line is now checked")
  assert_eq(test_mod.toggle_checkbox(uat_buf, check_row), true, "checkbox toggled back to [ ]")
  assert_true(vim.api.nvim_buf_get_lines(uat_buf, check_row - 1, check_row, false)[1]:find("- [ ]", 1, true) ~= nil, "line is unchecked again")

  -- Opening uat.md directly via :edit (without <leader>tu) also binds buffer-local <leader>tx
  local direct_uat = tmp_proj .. "/sub_uat/uat.md"
  vim.fn.mkdir(tmp_proj .. "/sub_uat", "p")
  vim.fn.writefile({ "- [ ] direct check" }, direct_uat)
  vim.cmd.edit(vim.fn.fnameescape(direct_uat))
  local direct_buf = vim.api.nvim_get_current_buf()
  local has_tx = false
  for _, m in ipairs(vim.api.nvim_buf_get_keymap(direct_buf, "n")) do
    if m.lhs:find("tx", 1, true) then has_tx = true end
  end
  assert_eq(has_tx, true, "opening uat.md directly via :edit automatically binds <leader>tx")

  -- 4. Debug reproduction capture + log handoff
  local repro_done = nil
  debug_mod.run_repro({ nvim_exe, "--headless", "-u", "NONE", "-l", fail_script }, {
    root = tmp_proj,
    auto_send = true,
    on_done = function(rec)
      repro_done = rec
    end,
  })
  assert_true(vim.wait(5000, function() return repro_done ~= nil end, 20), "async debug repro finished")
  assert_eq(repro_done.code, 1, "repro failure code captured")
  assert_eq(#sent_messages, 3, "auto_send delivered repro bundle to Debug Agent")
  assert_true(sent_messages[3].text:find("Debug reproduction report", 1, true) ~= nil, "repro payload formatted")

  local log_file = tmp_proj .. "/error.log"
  vim.fn.writefile({ "INFO boot", "ERROR nil pointer at handler.lua:19" }, log_file)
  assert_eq(debug_mod.send_log(log_file), true, "send_log succeeded")
  assert_true(sent_messages[4].text:find("nil pointer", 1, true) ~= nil, "log payload includes error line")

  -- Giant log file (>80KB) is safely capped to tail 64KB without loading full file
  local big_log = tmp_proj .. "/huge.log"
  local big_lines = { "HEAD_MARKER_SHOULD_BE_DROPPED" }
  local filler = string.rep("x", 100)
  for i = 1, 900 do
    big_lines[#big_lines + 1] = ("line_%04d %s"):format(i, filler)
  end
  big_lines[#big_lines + 1] = "TAIL_MARKER_CRITICAL_ERROR"
  vim.fn.writefile(big_lines, big_log)
  assert_eq(debug_mod.send_log(big_log), true, "send_log succeeds on >80KB log")
  assert_true(sent_messages[5].text:find("TAIL_MARKER_CRITICAL_ERROR", 1, true) ~= nil, "big log tail marker included")

  -- 4b. Explicit stop() cancels in-flight test & debug processes cleanly across Windows & POSIX
  local hang_script = tmp_proj .. "/hang_case.lua"
  vim.fn.writefile({ "vim.wait(10000)" }, hang_script)
  test_mod.run({ nvim_exe, "--headless", "-u", "NONE", "-l", hang_script }, {
    root = tmp_proj,
    open_output = false,
  })
  assert_eq(test_mod.stop(tmp_proj), true, "test.stop() cancels running test process")
  local stopped_test = test_mod.last_run(tmp_proj)
  assert_true(stopped_test ~= nil and stopped_test.cancelled == true, "cancelled test recorded immediately in last_run")
  assert_eq(test_mod.stop(tmp_proj), false, "second test.stop() returns false when idle")

  debug_mod.run_repro({ nvim_exe, "--headless", "-u", "NONE", "-l", hang_script }, {
    root = tmp_proj,
  })
  assert_eq(debug_mod.stop(tmp_proj), true, "debug.stop() cancels running repro process")
  local stopped_repro = debug_mod.last_repro(tmp_proj)
  assert_true(stopped_repro ~= nil and stopped_repro.cancelled == true, "cancelled repro recorded immediately in last_repro")
  assert_eq(debug_mod.stop(tmp_proj), false, "second debug.stop() returns false when idle")
  assert_true(sent_messages[5].text:find("HEAD_MARKER_SHOULD_BE_DROPPED", 1, true) == nil, "big log head dropped by 64KB cap")

  ab.list, ab.send, ab.status = orig_list, orig_send, orig_status
  agent_mod._reset_for_test()

  -- 5. Optional lazy Extras specs are valid, strictly lazy-loaded, and respect explicit adapters = {}
  local ex_test = require("avim.extras.test")
  local ex_debug = require("avim.extras.debug")
  assert_eq(ex_test[1][1], "nvim-neotest/neotest", "neotest extra spec valid")
  assert_eq(ex_test[1].lazy, true, "neotest extra is lazy-loaded")
  local orig_np = package.loaded["neotest-python"]
  package.loaded["neotest-python"] = function() return { name = "py" } end
  local explicit_empty = ex_test[1].opts(ex_test[1], { adapters = {}, status = false, output = false })
  assert_eq(#explicit_empty.adapters, 0, "extras.test respects explicit empty adapters = {}")
  assert_eq(explicit_empty.status, false, "extras.test preserves explicit status = false")
  assert_eq(explicit_empty.output, false, "extras.test preserves explicit output = false")
  local auto_adapters = ex_test[1].opts(ex_test[1], {})
  assert_true(#auto_adapters.adapters >= 1, "extras.test auto-discovers installed adapters when opts.adapters is nil")
  package.loaded["neotest-python"] = orig_np
  assert_eq(ex_debug[1][1], "mfussenegger/nvim-dap", "nvim-dap extra spec valid")
  assert_eq(ex_debug[1].lazy, true, "nvim-dap extra is lazy-loaded")

  -- 5b. toggle_checkbox supports ordered Markdown checklists (1. [ ] <-> 1. [x])
  local ord_buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(ord_buf, 0, -1, false, { "1. [ ] Verify checkout flow" })
  assert_eq(test_mod.toggle_checkbox(ord_buf, 1), true, "toggle_checkbox checks ordered task item")
  assert_eq(vim.api.nvim_buf_get_lines(ord_buf, 0, 1, false)[1], "1. [x] Verify checkout flow", "ordered item toggled to [x]")
  assert_eq(test_mod.toggle_checkbox(ord_buf, 1), true, "toggle_checkbox unchecks ordered task item")
  assert_eq(vim.api.nvim_buf_get_lines(ord_buf, 0, 1, false)[1], "1. [ ] Verify checkout flow", "ordered item toggled back to [ ]")
  vim.api.nvim_buf_delete(ord_buf, { force = true })

  -- 6. Strict module disabling hides UAT from Dashboard
  local avim = require("avim")
  avim._reset_for_test()
  avim.setup({ modules = { test = false, debug = false } })
  assert_eq(avim.is_enabled("test"), false, "test module disabled")
  assert_eq(avim.is_enabled("debug"), false, "debug module disabled")
  local dbuf = require("avim.ui.dashboard").open()
  local dtext = table.concat(vim.api.nvim_buf_get_lines(dbuf, 0, -1, false), "\n")
  assert_true(dtext:find("UAT / Debug", 1, true) == nil, "disabled test module hidden from Dashboard")
end)

vim.fn.delete(tmp_state, "rf")
vim.fn.delete(tmp_ap_state, "rf")
vim.fn.delete(tmp_proj, "rf")

if not ok_test then
  error(test_err)
end

print("aVim test & debug integration test PASSED")

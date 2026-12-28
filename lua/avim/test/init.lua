-- Asynchronous project test runner, Quickfix integration, and Agent failure handoff (:AVimTest).
-- Delegates Quickfix parsing to `avim.test.quickfix`, UAT checklists to `avim.test.uat`,
-- async job execution to `avim.core.job`, and output board rendering to `avim.ui.board`.

local agent = require("avim.agent")
local board = require("avim.ui.board")
local job = require("avim.core.job")
local platform = require("avim.core.platform")
local project = require("avim.core.project")
local quickfix = require("avim.test.quickfix")
local uat = require("avim.test.uat")

local M = {}

local last_runs = {} -- path_key(root) -> { cmd, code, output_lines, duration_ms }
local output_bufs = {} -- path_key(root) -> bufnr
local runner = job.new()

-- Re-export pure Quickfix and UAT helpers so public module API stays unchanged
M.parse_quickfix_items = quickfix.parse_items
M.format_quickfix_payload = quickfix.format_payload
M.toggle_checkbox = uat.toggle_checkbox
M.open_uat = uat.open

local function render_output_lines(buf, title, lines, title_hl)
  local content = { title, string.rep("─", 60) }
  local spans_by_row = {
    [1] = { { hl = title_hl or "AVimTitle", start_col = 0, end_col = -1 } },
    [2] = { { hl = "AVimBorder", start_col = 0, end_col = -1 } },
  }
  for _, l in ipairs(lines) do
    content[#content + 1] = l
  end
  content[#content + 1] = ""
  local footer_line, footer_spans = board.build_row({
    { "[r]", "AVimKey" },
    { " re-run  ", "AVimMuted" },
    { "[s]", "AVimKey" },
    { " send output to Agent  ", "AVimMuted" },
    { "[q]", "AVimKey" },
    { " close", "AVimMuted" },
  })
  content[#content + 1] = footer_line
  spans_by_row[#content] = footer_spans

  local ns = vim.api.nvim_create_namespace("avim_test_output_hl")
  board.render(buf, ns, content, spans_by_row)
end

local function show_output_buffer(root, title, lines, open_win, title_hl)
  local rkey = platform.path_key(root)
  local buf = output_bufs[rkey]
  if not (buf and vim.api.nvim_buf_is_valid(buf)) then
    buf = board.create_scratch("avim-test-output")
    vim.bo[buf].bufhidden = "hide"
    output_bufs[rkey] = buf
    local tag = project.name(root) .. "-" .. vim.fn.sha256(platform.path_key(root)):sub(1, 6)
    pcall(vim.api.nvim_buf_set_name, buf, "aVim://test-output/" .. tag)

    local bopts = { buffer = buf, silent = true, nowait = true }
    vim.keymap.set("n", "s", function() M.send_last_failure({ root = root }) end, vim.tbl_extend("force", bopts, { desc = "Send test failure to Agent" }))
    vim.keymap.set("n", "r", function() M.run_last({ root = root }) end, vim.tbl_extend("force", bopts, { desc = "Re-run last test command" }))
    vim.keymap.set("n", "q", function()
      if #vim.api.nvim_list_wins() > 1 then
        vim.cmd("close")
      else
        vim.cmd("enew")
      end
    end, bopts)
  end

  render_output_lines(buf, title, lines, title_hl)

  if open_win then
    local existing_win = nil
    for _, w in ipairs(vim.api.nvim_list_wins()) do
      if vim.api.nvim_win_get_buf(w) == buf then
        existing_win = w
        break
      end
    end
    if existing_win then
      vim.api.nvim_set_current_win(existing_win)
    else
      vim.cmd("botright 14split")
      vim.api.nvim_win_set_buf(0, buf)
    end
  end
  return buf
end

---Cancel any currently running async test process for a project root.
---Marks the job stopped and records a cancelled run immediately so Windows & POSIX behave identically.
---@param root? string
---@return boolean stopped
function M.stop(root)
  local target_root = root or project.root()
  local record = runner.stop_record(target_root, {
    notify_prefix = "aVim test: stopped running test command: ",
    on_record = function(rec, entry)
      last_runs[entry.rkey] = rec
      if output_bufs[entry.rkey] and vim.api.nvim_buf_is_valid(output_bufs[entry.rkey]) then
        local title = ("aVim Test [STOPPED]: %s"):format(tostring(entry.display_cmd))
        render_output_lines(output_bufs[entry.rkey], title, { "(stopped by user)" }, "AVimBadgeGate")
      end
    end,
  })
  return record ~= nil
end

---Detect a sensible default test command for a project root.
---@param root? string
---@return string[]|nil
function M.detect_command(root)
  root = root or project.root()
  if vim.fn.filereadable(root .. "/Cargo.toml") == 1 then
    return { "cargo", "test" }
  end
  if vim.fn.filereadable(root .. "/go.mod") == 1 then
    return { "go", "test", "./..." }
  end
  if vim.fn.filereadable(root .. "/pyproject.toml") == 1 or vim.fn.filereadable(root .. "/pytest.ini") == 1 then
    if vim.fn.filereadable(root .. "/uv.lock") == 1 and platform.resolve_executable("uv") then
      return { "uv", "run", "pytest" }
    end
    if vim.fn.filereadable(root .. "/poetry.lock") == 1 and platform.resolve_executable("poetry") then
      return { "poetry", "run", "pytest" }
    end
    return { "pytest" }
  end
  local pkg_path = root .. "/package.json"
  if vim.fn.filereadable(pkg_path) == 1 then
    local ok_r, lines = pcall(vim.fn.readfile, pkg_path)
    if ok_r and lines and #lines > 0 then
      local ok_j, pkg = pcall(vim.json.decode, table.concat(lines, "\n"))
      if ok_j and type(pkg) == "table" and type(pkg.scripts) == "table" and type(pkg.scripts.test) == "string" and vim.trim(pkg.scripts.test) ~= "" then
        return { "npm", "test" }
      end
    end
  end
  return nil
end

---Run a test command asynchronously, update per-project output buffer and refresh Quickfix list.
---@param cmd string|string[]
---@param opts? { root?: string, open_output?: boolean, on_done?: fun(record: table) }
function M.run(cmd, opts)
  opts = opts or {}
  local root = opts.root or project.root()
  if not cmd or cmd == "" then
    local detected = M.detect_command(root)
    if not detected then
      vim.ui.input({ prompt = "Test command: " }, function(input)
        if input and input ~= "" then
          M.run(input, opts)
        end
      end)
      return
    end
    cmd = detected
  end

  runner.run(root, cmd, { timeout = opts.timeout, on_done = opts.on_done }, function(res)
    local exit_code = res.code
    local display_cmd = res.entry.display_cmd
    local record = {
      root = root,
      cmd = cmd,
      display_cmd = display_cmd,
      code = exit_code,
      signal = res.signal,
      output_lines = res.lines,
      duration_ms = res.duration_ms,
    }
    last_runs[res.entry.rkey] = record

    vim.schedule(function()
      local status = exit_code == 0 and "PASS" or ("FAIL (code " .. tostring(exit_code) .. ")")
      local title = ("aVim Test [%s] (%dms): %s"):format(status, res.duration_ms, display_cmd)
      local title_hl = exit_code == 0 and "AVimBadgeActive" or "AVimBadgeError"
      local should_open = opts.open_output ~= false and (opts.open_output == true or exit_code ~= 0)
      show_output_buffer(root, title, res.lines, should_open, title_hl)

      -- Manage Quickfix cleanly without destroying a user's existing :grep list:
      --   - replace ("r") only when current list is empty or already "aVim Test"
      --   - push a new list (" ") onto Neovim's Quickfix stack when user has a non-aVim list (restorable via :colder)
      if opts.update_quickfix ~= false then
        local info = vim.fn.getqflist({ title = 1, size = 1 })
        local is_avim_qf = info and info.title == "aVim Test"
        local is_empty_qf = not info or (info.size or 0) == 0
        if exit_code ~= 0 then
          local qf = M.parse_quickfix_items(root, res.lines)
          if is_avim_qf or is_empty_qf then
            vim.fn.setqflist({}, "r", { title = "aVim Test", items = qf })
          elseif #qf > 0 then
            vim.fn.setqflist({}, " ", { title = "aVim Test", items = qf })
          end
        elseif is_avim_qf then
          vim.fn.setqflist({}, "r", { title = "aVim Test", items = {} })
        end
      end

      if exit_code ~= 0 then
        vim.notify(title .. " — press <leader>ts to send failure to Agent", vim.log.levels.WARN)
      else
        vim.notify(title, vim.log.levels.INFO)
      end

      if opts.on_done then
        opts.on_done(record)
      end
    end)
  end, function(info)
    local msg = ("aVim test: failed to start '%s': %s"):format(info.executable, tostring(info.err))
    vim.notify(msg, vim.log.levels.ERROR)
    local err_record = {
      root = root,
      cmd = cmd,
      display_cmd = info.entry.display_cmd,
      code = -1,
      output_lines = { msg },
      duration_ms = 0,
    }
    last_runs[info.entry.rkey] = err_record
    if opts.on_done then
      opts.on_done(err_record)
    end
  end)
end

---Re-run the most recent test command for the current project.
---@param opts? { root?: string, open_output?: boolean, on_done?: fun(record: table) }
function M.run_last(opts)
  opts = opts or {}
  local root = opts.root or project.root()
  local rec = last_runs[platform.path_key(root)]
  if rec then
    M.run(rec.cmd, opts)
  else
    M.run(nil, opts)
  end
end

---Return the most recent test run record for a project root.
---@param root? string
---@return table|nil
function M.last_run(root)
  return last_runs[platform.path_key(root or project.root())]
end

---Format a structured payload from a test record (capped to last 80 output lines).
---@param record table
---@return string
function M.format_failure_payload(record)
  local tail = job.tail_lines(record.output_lines, 80)
  local failed = (record.code or -1) ~= 0
  local header = failed
      and ("Test command failed (exit code %d) in `%s`:"):format(record.code or -1, record.root or "")
    or ("Test command output (exit code 0) in `%s`:"):format(record.root or "")
  local footer = failed
      and "Please diagnose the failure, fix the root cause, and explain how to re-verify."
    or "Please review the test output above."

  return table.concat({
    header,
    ("Command: `%s`"):format(record.display_cmd or ""),
    "Output:",
    "```",
    table.concat(tail, "\n"),
    "```",
    footer,
  }, "\n")
end

---Send the last test failure output to the most recently focused running Agent.
---Skips sending when the last run passed (exit code 0) unless `opts.force == true`.
---@param opts? { root?: string, submit?: boolean, target_bufnr?: integer, force?: boolean }
---@return boolean|nil, string
function M.send_last_failure(opts)
  opts = opts or {}
  local rec = M.last_run(opts.root)
  if not rec then
    vim.notify("aVim test: no test run recorded yet (run :AVimTest first)", vim.log.levels.INFO)
    return false, "empty"
  end
  if rec.code == 0 and not opts.force then
    vim.notify("aVim test: last test run passed (exit code 0) — nothing failed to send (use :AVimTestSend! to send anyway)", vim.log.levels.INFO)
    return false, "passed"
  end
  local payload = M.format_failure_payload(rec)
  return agent.send(payload, {
    bufnr = opts.target_bufnr,
    submit = opts.submit ~= false,
    on_sent = function()
      vim.notify("aVim test: sent test output to agent", vim.log.levels.INFO)
    end,
  })
end

---Send current Quickfix items to the most recently focused running Agent.
---@param opts? { submit?: boolean, target_bufnr?: integer }
---@return boolean
function M.send_quickfix(opts)
  opts = opts or {}
  local payload = M.format_quickfix_payload()
  if not payload then
    vim.notify("aVim test: Quickfix list is empty", vim.log.levels.INFO)
    return false
  end
  return agent.send(payload, {
    bufnr = opts.target_bufnr,
    submit = opts.submit ~= false,
    on_sent = function()
      vim.notify("aVim test: sent Quickfix items to agent", vim.log.levels.INFO)
    end,
  })
end

function M.setup()
  uat.setup_autocmds()

  vim.api.nvim_create_user_command("AVimTest", function(cmd_opts)
    M.run(cmd_opts.args ~= "" and cmd_opts.args or nil, { open_output = true })
  end, { nargs = "?", desc = "Run project test command asynchronously" })

  vim.api.nvim_create_user_command("AVimTestLast", function()
    M.run_last({ open_output = true })
  end, { desc = "Re-run last project test command" })

  vim.api.nvim_create_user_command("AVimTestStop", function()
    if not M.stop() then
      vim.notify("aVim test: no test command currently running", vim.log.levels.INFO)
    end
  end, { desc = "Stop currently running async test command" })

  vim.api.nvim_create_user_command("AVimTestSend", function(cmd_opts)
    M.send_last_failure({ force = cmd_opts.bang })
  end, { bang = true, desc = "Send last test failure output to active Agent (! = even if passed)" })

  vim.api.nvim_create_user_command("AVimTestQuickfixSend", function()
    M.send_quickfix()
  end, { desc = "Send Quickfix list items to active Agent" })

  vim.api.nvim_create_user_command("AVimUAT", function(cmd_opts)
    M.open_uat({ with_agent = not cmd_opts.bang, profile = cmd_opts.args ~= "" and cmd_opts.args or nil })
  end, { bang = true, nargs = "?", desc = "Open uat.md + Tester/Debug Agent (! = buffer only)" })

  local actions = require("avim.core.actions")
  actions.map("n", "<leader>tt", "<cmd>AVimTest<cr>", { group = "Test & UAT", module = "test", desc = "Test: run project tests", label = "Run project tests", cmd = "AVimTest" })
  actions.map("n", "<leader>tl", "<cmd>AVimTestLast<cr>", { group = "Test & UAT", module = "test", desc = "Test: re-run last test", label = "Re-run last test command", cmd = "AVimTestLast" })
  actions.register({ group = "Test & UAT", module = "test", key = ":AVimTestStop", label = "Stop running async test command", cmd = "AVimTestStop" })
  actions.map("n", "<leader>ts", "<cmd>AVimTestSend<cr>", { group = "Test & UAT", module = "test", desc = "Test: send failure output to Agent", label = "Send test failure to Agent", cmd = "AVimTestSend" })
  actions.map("n", "<leader>tq", "<cmd>AVimTestQuickfixSend<cr>", { group = "Test & UAT", module = "test", desc = "Test: send Quickfix to Agent", label = "Send Quickfix items to Agent", cmd = "AVimTestQuickfixSend" })
  actions.map("n", "<leader>tu", "<cmd>AVimUAT<cr>", { group = "Test & UAT", module = "test", desc = "Test: open UAT checklist + Tester Agent", label = "Open UAT checklist + Tester Agent", cmd = "AVimUAT" })
  local has_neotest = function() return actions.plugin_available("neotest", nil, "test") end
  actions.register_many({
    { group = "Test & UAT", module = "test", key = "<leader>tx", label = "Toggle UAT '- [ ]' checkbox (inside uat.md)", cmd = function() M.toggle_checkbox() end },
    { group = "Test & UAT", module = "test", key = "<leader>tn", label = "Neotest: run nearest test (extras.test)", cmd = function() require("neotest").run.run() end, when = has_neotest },
    { group = "Test & UAT", module = "test", key = "<leader>tf", label = "Neotest: run current file (extras.test)", cmd = function() require("neotest").run.run(vim.fn.expand("%")) end, when = has_neotest },
    { group = "Test & UAT", module = "test", key = "<leader>tS", label = "Neotest: toggle test tree summary (extras.test)", cmd = function() require("neotest").summary.toggle() end, when = has_neotest },
    { group = "Test & UAT", module = "test", key = "<leader>to", label = "Neotest: show test output (extras.test)", cmd = function() require("neotest").output.open({ enter = true, auto_close = true }) end, when = has_neotest },
  })
end

return M

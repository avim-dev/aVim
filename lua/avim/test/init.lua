local agent = require("avim.agent")
local keymaps = require("avim.core.keymaps")
local platform = require("avim.core.platform")
local workspace = require("avim.workspace")

local M = {}

local UAT_TEMPLATE = {
  "# UAT & Verification",
  "",
  "## Automated Tests",
  "",
  "- [ ] Run project test suite (`:AVimTest`)",
  "",
  "## Manual Acceptance Checklist",
  "",
  "- [ ] Core user flow works end-to-end",
  "- [ ] Edge cases and error handling verified",
  "",
  "## Notes",
  "",
  "- ",
}

local last_runs = {} -- path_key(root) -> { cmd, code, output_lines, duration_ms }
local output_bufs = {} -- path_key(root) -> bufnr
local active_procs = {} -- path_key(root) -> vim.SystemObj
local DEFAULT_TEST_TIMEOUT_MS = 600000

---Cancel any currently running async test process for a project root.
---Marks the job stopped and records a cancelled run immediately so Windows & POSIX behave identically.
---@param root? string
---@return boolean stopped
function M.stop(root)
  local target_root = root or workspace.root()
  local rkey = platform.path_key(target_root)
  local entry = active_procs[rkey]
  if not entry then
    return false
  end
  entry.stopped = true
  active_procs[rkey] = nil
  pcall(function() entry.proc:kill(15) end)
  last_runs[rkey] = {
    root = entry.root,
    cmd = entry.cmd,
    display_cmd = entry.display_cmd,
    code = -1,
    cancelled = true,
    output_lines = { "(stopped by user)" },
    duration_ms = 0,
  }
  vim.notify("aVim test: stopped running test command: " .. tostring(entry.display_cmd), vim.log.levels.INFO)
  return true
end

---Detect a sensible default test command for a project root.
---@param root? string
---@return string[]|nil
function M.detect_command(root)
  root = root or workspace.root()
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

local function normalize_qf_path(root, raw_path)
  local p = vim.trim(raw_path):gsub('^"(.*)"$', "%1"):gsub("^'(.*)'$", "%1")
  if p:match("^/") or p:match("^%a:[\\/]") then
    return (p:gsub("\\", "/"))
  end
  return (root:gsub("\\", "/") .. "/" .. p:gsub("\\", "/"))
end

---Parse compiler / test runner output lines into Quickfix entries.
---Handles Windows drive paths with spaces, UTF-8/Chinese paths, Unix spaced paths, and Python tracebacks.
---@param root string
---@param lines string[]
---@return table[]
function M.parse_quickfix_items(root, lines)
  local items = {}
  for _, line in ipairs(lines) do
    local file, lnum, col, msg

    -- 1. Python traceback: File "/path/with spaces/app.py", line 42, in func
    local py_file, py_line, py_rest = line:match('^%s*File%s+"([^"]+)",%s+line%s+(%d+)(.*)$')
    if py_file and py_line then
      file, lnum, col, msg = py_file, py_line, "1", vim.trim(py_rest or "")
    end

    -- 2. Non-greedy path (with extension OR known extensionless filename like Makefile/Dockerfile) followed by :line[:col]: message
    -- Validates candidate path contains no internal colon (outside Windows drive prefix like C:/) so embedded locations in messages never hijack parsing.
    if not file then
      local function clean_candidate_path(raw_p)
        if not raw_p then return nil end
        local p = raw_p:gsub("^Error:%s+", ""):gsub("^FAIL%s+", ""):gsub("^%s+", "")
        if p == "" then return nil end
        local without_drive = p:gsub("^%a:[/\\]", "")
        if without_drive:find(":", 1, true) then
          return nil
        end
        return p
      end

      local f, l, c, m = line:match("^%s*(.-%.[%w]+):(%d+):(%d+):?%s*(.*)$")
      f = clean_candidate_path(f)
      if not f then
        f, l, m = line:match("^%s*(.-%.[%w]+):(%d+):?%s*(.*)$")
        f = clean_candidate_path(f)
        c = "1"
      end
      if not f then
        local ef, el, ec, em = line:match("^%s*([%w%._/%-%\\]+):(%d+):(%d+):?%s*(.*)$")
        ef = clean_candidate_path(ef)
        if not ef then
          ef, el, em = line:match("^%s*([%w%._/%-%\\]+):(%d+):?%s*(.*)$")
          ef = clean_candidate_path(ef)
          ec = "1"
        end
        if ef and el then
          local base = vim.fs.basename(ef)
          local is_known = base == "Makefile" or base == "GNUmakefile" or base == "Dockerfile"
            or base == "Rakefile" or base == "Justfile" or base == "Vagrantfile"
            or ef:find("[/\\]") ~= nil
          if is_known then
            f, l, c, m = ef, el, ec, em
          end
        end
      end
      if f and l then
        file, lnum, col, msg = f, l, c, m
      end
    end

    if file and lnum then
      items[#items + 1] = {
        filename = normalize_qf_path(root, file),
        lnum = tonumber(lnum) or 1,
        col = tonumber(col) or 1,
        text = (msg and msg ~= "") and msg or line,
      }
    end
  end
  return items
end

local function show_output_buffer(root, title, lines, open_win)
  local rkey = platform.path_key(root)
  local buf = output_bufs[rkey]
  if not (buf and vim.api.nvim_buf_is_valid(buf)) then
    buf = vim.api.nvim_create_buf(false, true)
    output_bufs[rkey] = buf
    vim.bo[buf].buftype = "nofile"
    vim.bo[buf].bufhidden = "hide"
    vim.bo[buf].swapfile = false
    vim.bo[buf].filetype = "avim-test-output"
    local tag = workspace.name(root) .. "-" .. vim.fn.sha256(platform.path_key(root)):sub(1, 6)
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

  local content = { title, string.rep("─", 60) }
  for _, l in ipairs(lines) do
    content[#content + 1] = l
  end
  content[#content + 1] = ""
  content[#content + 1] = "[r] re-run  [s] send output to Agent  [q] close"

  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, content)
  vim.bo[buf].modifiable = false

  local ns = vim.api.nvim_create_namespace("avim_test_output_hl")
  vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  vim.api.nvim_buf_add_highlight(buf, ns, "AVimTitle", 0, 0, -1)
  vim.api.nvim_buf_add_highlight(buf, ns, "AVimBorder", 1, 0, -1)
  vim.api.nvim_buf_add_highlight(buf, ns, "AVimMuted", #content - 1, 0, -1)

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

---Run a test command asynchronously, update per-project output buffer and refresh Quickfix list.
---@param cmd string|string[]
---@param opts? { root?: string, open_output?: boolean, on_done?: fun(record: table) }
function M.run(cmd, opts)
  opts = opts or {}
  local root = opts.root or workspace.root()
  local argv
  local display_cmd
  if type(cmd) == "table" then
    argv = cmd
    display_cmd = table.concat(cmd, " ")
  elseif type(cmd) == "string" and cmd ~= "" then
    display_cmd = cmd
    if platform.is_windows then
      local shell = platform.resolve_executable("cmd.exe") or "cmd.exe"
      argv = { shell, "/C", cmd }
    else
      local shell = platform.resolve_executable("sh") or "sh"
      argv = { shell, "-c", cmd }
    end
  else
    local detected = M.detect_command(root)
    if not detected then
      vim.ui.input({ prompt = "Test command: " }, function(input)
        if input and input ~= "" then
          M.run(input, opts)
        end
      end)
      return
    end
    argv = detected
    display_cmd = table.concat(detected, " ")
  end

  local uv = vim.uv or vim.loop
  local started = uv.now()

  -- Resolve argv[1] via platform.resolve_executable so Windows npm/pytest shims resolve to .cmd/.exe
  local resolved_argv = vim.deepcopy(argv)
  if type(resolved_argv[1]) == "string" then
    resolved_argv[1] = platform.resolve_executable(resolved_argv[1]) or resolved_argv[1]
  end

  local rkey = platform.path_key(root)
  if active_procs[rkey] then
    active_procs[rkey].stopped = true
    pcall(function() active_procs[rkey].proc:kill(15) end)
    active_procs[rkey] = nil
  end

  local job_entry = {
    proc = nil,
    stopped = false,
    root = root,
    cmd = cmd,
    display_cmd = display_cmd,
  }
  local ok_spawn, proc_or_err = pcall(
    vim.system,
    resolved_argv,
    { cwd = root, text = true, timeout = opts.timeout or DEFAULT_TEST_TIMEOUT_MS },
    function(res)
      if active_procs[rkey] == job_entry then
        active_procs[rkey] = nil
      end
      if job_entry.stopped then
        return
      end
      local exit_code = type(res.code) == "number" and res.code or -1
      local duration_ms = uv.now() - started
      local raw = ""
      if res.stdout and res.stdout ~= "" then
        raw = raw .. res.stdout
      end
      if res.stderr and res.stderr ~= "" then
        if raw ~= "" and raw:sub(-1) ~= "\n" then
          raw = raw .. "\n"
        end
        raw = raw .. res.stderr
      end
      local lines = raw ~= "" and vim.split(raw:gsub("\r\n", "\n"), "\n", { plain = true }) or { "(no output)" }
      local record = {
        root = root,
        cmd = cmd,
        display_cmd = display_cmd,
        code = exit_code,
        signal = res.signal,
        output_lines = lines,
        duration_ms = duration_ms,
      }
      last_runs[rkey] = record

      vim.schedule(function()
        local status = exit_code == 0 and "PASS" or ("FAIL (code " .. tostring(exit_code) .. ")")
        local title = ("aVim Test [%s] (%dms): %s"):format(status, duration_ms, display_cmd)
        local should_open = opts.open_output ~= false and (opts.open_output == true or exit_code ~= 0)
        show_output_buffer(root, title, lines, should_open)

        -- Manage Quickfix cleanly without destroying a user's existing :grep list:
        --   - replace ("r") only when current list is empty or already "aVim Test"
        --   - push a new list (" ") onto Neovim's Quickfix stack when user has a non-aVim list (restorable via :colder)
        if opts.update_quickfix ~= false then
          local info = vim.fn.getqflist({ title = 1, size = 1 })
          local is_avim_qf = info and info.title == "aVim Test"
          local is_empty_qf = not info or (info.size or 0) == 0
          if exit_code ~= 0 then
            local qf = M.parse_quickfix_items(root, lines)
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
    end
  )
  if ok_spawn and proc_or_err then
    job_entry.proc = proc_or_err
    active_procs[rkey] = job_entry
  end
  if not ok_spawn then
    local spawn_err = proc_or_err
    local msg = ("aVim test: failed to start '%s': %s"):format(tostring(resolved_argv[1]), tostring(spawn_err))
    vim.notify(msg, vim.log.levels.ERROR)
    local err_record = {
      root = root,
      cmd = cmd,
      display_cmd = display_cmd,
      code = -1,
      output_lines = { msg },
      duration_ms = 0,
    }
    last_runs[platform.path_key(root)] = err_record
    if opts.on_done then
      opts.on_done(err_record)
    end
  end
end

---Re-run the most recent test command for the current project.
---@param opts? { root?: string, open_output?: boolean, on_done?: fun(record: table) }
function M.run_last(opts)
  opts = opts or {}
  local root = opts.root or workspace.root()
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
  return last_runs[platform.path_key(root or workspace.root())]
end

---Format a structured payload from a test record (capped to last 80 output lines).
---@param record table
---@return string
function M.format_failure_payload(record)
  local lines = record.output_lines or {}
  local max_tail = 80
  local start_idx = math.max(1, #lines - max_tail + 1)
  local tail = {}
  for i = start_idx, #lines do
    tail[#tail + 1] = lines[i]
  end

  local failed = (record.code or -1) ~= 0
  local header = failed
      and ("Test command failed (exit code %d) in `%s`:"):format(record.code or -1, record.root or "")
    or ("Test command output (exit code 0) in `%s`:"):format(record.root or "")
  local footer = failed
      and "Please diagnose the failure, fix the root cause, and explain how to re-verify."
    or "Please review the test output above."

  local parts = {
    header,
    ("Command: `%s`"):format(record.display_cmd or ""),
    "Output:",
    "```",
    table.concat(tail, "\n"),
    "```",
    footer,
  }
  return table.concat(parts, "\n")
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

---Format current Quickfix list items for Agent handoff.
---@param qflist? table[]
---@return string|nil
function M.format_quickfix_payload(qflist)
  local list = qflist or vim.fn.getqflist()
  if not list or #list == 0 then
    return nil
  end
  local lines = { "Please inspect and fix the following Quickfix items:" }
  local limit = math.min(#list, 40)
  for i = 1, limit do
    local item = list[i]
    local fname = item.filename
    if (not fname or fname == "") and item.bufnr and item.bufnr > 0 and vim.api.nvim_buf_is_valid(item.bufnr) then
      fname = vim.api.nvim_buf_get_name(item.bufnr)
    end
    fname = (fname and fname ~= "") and vim.fn.fnamemodify(fname, ":~:.") or "[quickfix]"
    local lnum = item.lnum or 0
    local col = item.col or 0
    local text = vim.trim(tostring(item.text or ""))
    if lnum > 0 then
      lines[#lines + 1] = ("- %s:%d:%d %s"):format(fname, lnum, col, text)
    else
      lines[#lines + 1] = ("- %s %s"):format(fname, text)
    end
  end
  return table.concat(lines, "\n")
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

---Toggle a Markdown checklist checkbox on the current line (`- [ ]` <-> `- [x]`).
---@param bufnr? integer
---@param lnum? integer
---@return boolean
function M.toggle_checkbox(bufnr, lnum)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  lnum = lnum or vim.api.nvim_win_get_cursor(0)[1]
  local line = vim.api.nvim_buf_get_lines(bufnr, lnum - 1, lnum, false)[1]
  if not line then
    return false
  end
  local updated, count = line:gsub("^(%s*[-*]%s+)%[ %]", "%1[x]", 1)
  if count == 0 then
    updated, count = line:gsub("^(%s*[-*]%s+)%[[xX]%]", "%1[ ]", 1)
  end
  if count == 0 then
    updated, count = line:gsub("^(%s*%d+[.)]%s+)%[ %]", "%1[x]", 1)
  end
  if count == 0 then
    updated, count = line:gsub("^(%s*%d+[.)]%s+)%[[xX]%]", "%1[ ]", 1)
  end
  if count == 0 then
    return false
  end
  vim.api.nvim_buf_set_lines(bufnr, lnum - 1, lnum, false, { updated })
  return true
end

local function wire_uat_keymap(buf)
  keymaps.map_default("n", "<leader>tx", function()
    M.toggle_checkbox(buf)
  end, { buffer = buf, desc = "UAT: toggle checklist item" })
end

---Open project uat.md (seeded if new) and optionally split with Tester/Debug Agent.
---@param opts? { root?: string, with_agent?: boolean, profile?: string }
---@return integer bufnr
function M.open_uat(opts)
  opts = opts or {}
  local path = workspace.uat_file(opts.root)
  local existed = vim.fn.filereadable(path) == 1
  local buf = platform.open_file(path)

  if not existed then
    local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
    if #lines == 1 and lines[1] == "" then
      vim.api.nvim_buf_set_lines(buf, 0, -1, false, UAT_TEMPLATE)
    end
  end

  wire_uat_keymap(buf)

  if opts.with_agent ~= false then
    local ok, ab = pcall(require, "agent-buffer")
    if ok then
      ab.open_current_file({ profile = opts.profile })
    end
  end
  return buf
end

function M.setup()
  local group = vim.api.nvim_create_augroup("avim_uat_checklist", { clear = true })
  vim.api.nvim_create_autocmd({ "BufReadPost", "BufNewFile" }, {
    group = group,
    pattern = "uat.md",
    callback = function(ev)
      wire_uat_keymap(ev.buf)
    end,
    desc = "Bind <leader>tx checklist toggle automatically in any uat.md buffer",
  })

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

  local map = keymaps.map_default
  map("n", "<leader>tt", "<cmd>AVimTest<cr>", { desc = "Test: run project tests" })
  map("n", "<leader>tl", "<cmd>AVimTestLast<cr>", { desc = "Test: re-run last test" })
  map("n", "<leader>ts", "<cmd>AVimTestSend<cr>", { desc = "Test: send failure output to Agent" })
  map("n", "<leader>tq", "<cmd>AVimTestQuickfixSend<cr>", { desc = "Test: send Quickfix to Agent" })
  map("n", "<leader>tu", "<cmd>AVimUAT<cr>", { desc = "Test: open UAT checklist + Tester Agent" })
end

return M

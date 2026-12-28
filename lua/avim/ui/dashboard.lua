-- AI-Native Dashboard surface for aVim (:AVimDashboard).
-- Delegates action dispatch and pickers to `avim.ui.dashboard_actions`.

local agent = require("avim.agent")
local board = require("avim.ui.board")
local dash_actions = require("avim.ui.dashboard_actions")
local project = require("avim.core.project")

local M = {}

---Detect runnable CLI coding Agents via avim.agent's runtime facade (respects custom profile cmd/cwd).
---@return string[]
function M.detected_clis()
  return (agent.runnable_profiles())
end

-- High-resolution Unicode block wordmark (48 cells wide):
-- Folded Neovim green->teal->cyan chevron + crisp bold `vim` (zero Nerd Font or image protocol dependency).
local HEADER = {
  {
    { "                              ", nil },
    { "██", "AVimBrandWord" },
    { "                ", nil },
  },
  {
    { "     ", nil },
    { "▄▄▄▄", "AVimBrandGreen" },
    { "▄▄", "AVimBrandTeal" },
    { "      ", nil },
    { "▄▄     ▄▄  ▄▄▄▄    ▄▄▄▄  ▄▄▄▄ ", "AVimBrandWord" },
  },
  {
    { "    ", nil },
    { "███▀", "AVimBrandGreen" },
    { "▀", "AVimBrandTeal" },
    { "███", "AVimBrandCyan" },
    { "     ", nil },
    { "██     ██    ██   ██  ▀██▀  ██", "AVimBrandWord" },
  },
  {
    { "   ", nil },
    { "███▀", "AVimBrandGreen" },
    { "  ", nil },
    { "▀███", "AVimBrandCyan" },
    { "    ", nil },
    { "▀██   ██▀    ██   ██   ██   ██", "AVimBrandWord" },
  },
  {
    { "  ", nil },
    { "███▀", "AVimBrandGreen" },
    { "    ", nil },
    { "▀███", "AVimBrandCyan" },
    { "   ", nil },
    { " ▀██ ██▀     ██   ██   ██   ██", "AVimBrandWord" },
  },
  {
    { " ", nil },
    { "███▀", "AVimBrandGreen" },
    { "      ", nil },
    { "▀███", "AVimBrandCyan" },
    { "  ", nil },
    { "  ▀███▀      ██   ██   ██   ██", "AVimBrandWord" },
  },
  {
    { "███▀", "AVimBrandGreen" },
    { "        ", nil },
    { "▀███", "AVimBrandCyan" },
    { " ", nil },
    { "   ▀█▀     ▄▄██▄▄ ██   ██   ██", "AVimBrandWord" },
  },
}

local function format_project_line(root, branch)
  local line = ("    Project: %s"):format(dash_actions.project_name(root))
  if branch then
    line = line .. (" [%s]"):format(branch)
  end
  return line .. ("  (%s)"):format(root)
end

function M.open()
  local win = vim.api.nvim_get_current_win()
  local prev_buf = vim.api.nvim_win_get_buf(win)
  local from_dash = vim.api.nvim_buf_is_valid(prev_buf) and vim.bo[prev_buf].filetype == "avim-dashboard"
  local saved_wo = from_dash and vim.b[prev_buf].avim_dash_saved_wo or {
    number = vim.wo[win].number,
    relativenumber = vim.wo[win].relativenumber,
    signcolumn = vim.wo[win].signcolumn,
    cursorline = vim.wo[win].cursorline,
    wrap = vim.wo[win].wrap,
  }

  local buf = board.create_scratch("avim-dashboard")
  vim.b[buf].avim_dash_saved_wo = saved_wo
  vim.api.nvim_set_current_buf(buf)

  vim.wo[win].number = false
  vim.wo[win].relativenumber = false
  vim.wo[win].signcolumn = "no"
  vim.wo[win].cursorline = true
  vim.wo[win].wrap = false

  -- Restore window options when leaving Dashboard so regular files keep line numbers & signcolumn
  local leave_group = vim.api.nvim_create_augroup("avim_dashboard_leave", { clear = false })
  vim.api.nvim_clear_autocmds({ group = leave_group, buffer = buf })
  vim.api.nvim_create_autocmd("BufWinLeave", {
    group = leave_group,
    buffer = buf,
    once = true,
    callback = function()
      pcall(vim.api.nvim_clear_autocmds, { group = leave_group, buffer = buf })
      vim.schedule(function()
        if not vim.api.nvim_win_is_valid(win) then
          return
        end
        local cur = vim.api.nvim_win_get_buf(win)
        local ft = vim.api.nvim_buf_is_valid(cur) and vim.bo[cur].filetype or ""
        if ft == "avim-dashboard" or ft == "avim-review-files" or ft == "agent-powers-status" then
          return
        end
        vim.wo[win].number = saved_wo.number
        vim.wo[win].relativenumber = saved_wo.relativenumber
        vim.wo[win].signcolumn = saved_wo.signcolumn
        vim.wo[win].cursorline = saved_wo.cursorline
        vim.wo[win].wrap = saved_wo.wrap
      end)
    end,
    desc = "Restore window options when leaving aVim Dashboard",
  })

  local active = agent.running()
  local root = project.root()
  local spec_exists = vim.fn.filereadable(dash_actions.spec_file(root)) == 1
  local wf_summary = agent.workflow_summary()
  local clis = M.detected_clis()
  local lines = { "" }
  local spans_by_row = {}
  local win_width = vim.api.nvim_win_get_width(win)
  if win_width >= 54 then
    for _, segs in ipairs(HEADER) do
      local row_segs = { { "    " } }
      for _, seg in ipairs(segs) do
        row_segs[#row_segs + 1] = seg
      end
      local hline, hspans = board.build_row(row_segs)
      lines[#lines + 1] = hline
      spans_by_row[#lines] = hspans
    end
    lines[#lines + 1] = ""
    local subtitle_row = #lines + 1
    lines[#lines + 1] = "               A I - N A T I V E   V I M"
    spans_by_row[subtitle_row] = { { hl = "AVimSubtitle", start_col = 0, end_col = -1 } }
  else
    local compact_row = #lines + 1
    local cline, cspans = board.build_row({
      { "    " },
      { "a", "AVimBrandGreen" },
      { "Vim", "AVimBrandWord" },
      { "  ·  AI-Native Vim", "AVimSubtitle" },
    })
    lines[compact_row] = cline
    spans_by_row[compact_row] = cspans
  end
  lines[#lines + 1] = ""
  local project_row = #lines + 1
  lines[#lines + 1] = format_project_line(root, nil)
  spans_by_row[project_row] = { { hl = "AVimSection", start_col = 0, end_col = -1 } }
  local runtime_line = ("    Runtime: %d agent(s) running"):format(#active)
  if wf_summary then
    runtime_line = runtime_line .. (" · Workflow: %s"):format(wf_summary)
  end
  runtime_line = runtime_line .. (" · spec.md: %s"):format(spec_exists and "present" or "none")
  local runtime_row = #lines + 1
  lines[#lines + 1] = runtime_line
  spans_by_row[runtime_row] = { { hl = (#active > 0 or wf_summary) and "AVimBadgeActive" or "AVimMuted", start_col = 0, end_col = -1 } }
  local cli_row = #lines + 1
  if #clis > 0 then
    lines[#lines + 1] = "    CLIs:    " .. table.concat(clis, ", ")
  else
    lines[#lines + 1] = "    Setup:   No CLI Agent found on PATH — install claude / codex / opencode, then run :checkhealth avim"
  end
  spans_by_row[cli_row] = { { hl = #clis > 0 and "AVimMuted" or "AVimBadgeGate", start_col = 0, end_col = -1 } }
  lines[#lines + 1] = ""

  local line_actions = {}
  local items = dash_actions.entries(M.open)
  local first_entry_line = nil
  local separator_added = false

  for _, item in ipairs(items) do
    if item.subtle and not separator_added then
      lines[#lines + 1] = ""
      separator_added = true
    end
    local row_line, row_spans = board.build_row({
      { "    " },
      { "[" .. item.key .. "]", "AVimKey" },
      { "  " },
      { item.label, item.subtle and "AVimMuted" or "AVimLabel", 16 },
      { "  " },
      { item.desc, "AVimMuted" },
    })
    lines[#lines + 1] = row_line
    spans_by_row[#lines] = row_spans
    line_actions[#lines] = item.run
    if not first_entry_line then
      first_entry_line = #lines
    end
  end

  lines[#lines + 1] = ""
  lines[#lines + 1] = dash_actions.mod_enabled("help")
      and "    Press a shortcut key, move with j/k + <Enter>, double-click any row, or press ? for aVim Menu."
    or "    Press a shortcut key, move with j/k + <Enter>, or double-click any row."
  spans_by_row[#lines] = { { hl = "AVimMuted", start_col = 0, end_col = -1 } }

  local ns = vim.api.nvim_create_namespace("avim_dashboard")
  board.render(buf, ns, lines, spans_by_row)

  -- Populate git branch asynchronously when workspace module is loaded (never blocks startup).
  local ws = project.workspace()
  if ws and type(ws.git_branch_async) == "function" then
    ws.git_branch_async(root, function(branch)
      if not branch or not vim.api.nvim_buf_is_valid(buf) then
        return
      end
      vim.bo[buf].modifiable = true
      vim.api.nvim_buf_set_lines(buf, project_row - 1, project_row, false, { format_project_line(root, branch) })
      vim.bo[buf].modifiable = false
      vim.api.nvim_buf_add_highlight(buf, ns, "AVimSection", project_row - 1, 0, -1)
    end)
  end

  if first_entry_line then
    pcall(vim.api.nvim_win_set_cursor, win, { first_entry_line, 4 })
  end

  local bopts = { buffer = buf, silent = true, nowait = true }
  for _, item in ipairs(items) do
    vim.keymap.set("n", item.key, item.run, bopts)
  end
  vim.keymap.set("n", "A", function() dash_actions.action_agent(true) end, bopts)
  if dash_actions.mod_enabled("spec") then
    vim.keymap.set("n", "E", function() dash_actions.action_spec(true) end, bopts)
  end
  local function trigger_current_row()
    local lnum = vim.api.nvim_win_get_cursor(0)[1]
    local fn = line_actions[lnum]
    if fn then
      fn()
    end
  end
  vim.keymap.set("n", "<CR>", trigger_current_row, bopts)
  vim.keymap.set("n", "<2-LeftMouse>", trigger_current_row, bopts)

  return buf
end

local function should_auto_open()
  if #vim.api.nvim_list_uis() == 0 then
    return false
  end
  if vim.fn.argc() > 0 then
    return false
  end
  local buf = vim.api.nvim_get_current_buf()
  if vim.api.nvim_buf_get_name(buf) ~= "" or vim.bo[buf].modified then
    return false
  end
  local lines = vim.api.nvim_buf_get_lines(buf, 0, 2, false)
  if #lines > 1 or (#lines == 1 and lines[1] ~= "") then
    return false
  end
  return true
end

function M.setup()
  vim.api.nvim_create_user_command("AVimDashboard", function()
    M.open()
  end, { desc = "Open the aVim AI Native dashboard" })

  local actions = require("avim.core.actions")
  actions.map("n", "<leader>h", "<cmd>AVimDashboard<cr>", { group = "Editor & System", module = "dashboard", desc = "Open aVim dashboard", label = "Open aVim Dashboard", cmd = "AVimDashboard" })

  local group = vim.api.nvim_create_augroup("avim_dashboard", { clear = true })
  vim.api.nvim_create_autocmd("VimEnter", {
    group = group,
    callback = function()
      if should_auto_open() then
        vim.schedule(M.open)
      end
    end,
    desc = "Show aVim dashboard on empty startup",
  })
end

return M

-- Native, zero-dependency Action Palette & Keymap Guide for aVim.
-- Helps developers without Vim experience discover and execute core actions with keyboard or mouse.

local M = {}

local function mod_enabled(name)
  local ok, avim = pcall(require, "avim")
  if not ok or type(avim.is_enabled) ~= "function" then
    return true
  end
  return avim.is_enabled(name)
end

local function build_actions()
  local list = {}

  if pcall(require, "agent-buffer") then
    list[#list + 1] = { group = "Agent", key = "<leader>aa", label = "Open default CLI Agent (split)", cmd = function() require("agent-buffer").open(nil, { smods = { vertical = true } }) end }
    list[#list + 1] = { group = "Agent", key = "<leader>aA", label = "Pick CLI Agent profile", cmd = function() require("avim.agent").pick_profile({ smods = { vertical = true } }) end }
    list[#list + 1] = { group = "Agent", key = "<leader>an", label = "New CLI Agent buffer (vertical)", cmd = function() require("agent-buffer").new(nil, { smods = { vertical = true } }) end }
    list[#list + 1] = { group = "Agent", key = "<leader>at", label = "Open CLI Agent in new tab", cmd = function() require("agent-buffer").open(nil, { smods = { tab = 1 } }) end }
    list[#list + 1] = { group = "Agent", key = "<leader>as", label = "Switch running Agent buffer", cmd = function() require("avim.agent").switch_running() end }
    list[#list + 1] = { group = "Agent", key = "<leader>af", label = "Open Agent with current file", cmd = function() require("agent-buffer").open_current_file() end }
    list[#list + 1] = { group = "Agent", key = "<leader>ar", label = "Restart current Agent buffer", cmd = function() require("agent-buffer").restart() end }
    list[#list + 1] = { group = "Agent", key = "<leader>ak", label = "Kill current Agent buffer", cmd = function() require("agent-buffer").kill() end }
    list[#list + 1] = { group = "Agent", key = "<leader>al / aL", label = "Send current line to Agent (aL submits; <leader>av/aV in Visual)", cmd = function()
      local line = vim.api.nvim_get_current_line()
      require("avim.agent").send(line, { submit = false })
    end }
  end

  if pcall(require, "agent-powers") then
    list[#list + 1] = { group = "Workflow", key = "<leader>aws", label = "Start multi-agent workflow", cmd = "AgentPowersStart" }
    list[#list + 1] = { group = "Workflow", key = "<leader>aww", label = "Open workflow status board", cmd = "AgentPowersStatus" }
    list[#list + 1] = { group = "Workflow", key = "<leader>awr", label = "Run / retry current stage", cmd = "AgentPowersRun" }
    list[#list + 1] = { group = "Workflow", key = "<leader>awa", label = "Approve current human gate (<leader>awA auto-next)", cmd = "AgentPowersApprove" }
    list[#list + 1] = { group = "Workflow", key = "<leader>awf", label = "Focus current stage Agent", cmd = "AgentPowersFocus" }
    list[#list + 1] = { group = "Workflow", key = "<leader>awx", label = "Pause workflow for human takeover", cmd = "AgentPowersStop" }
    list[#list + 1] = { group = "Workflow", key = "<leader>awk", label = "Sync built-in agent-powers skills", cmd = "AgentPowersSyncSkills" }
  end

  if mod_enabled("plan") then
    list[#list + 1] = { group = "Plan", key = "<leader>ap", label = "Edit project plan.md", cmd = "AVimPlan" }
    list[#list + 1] = { group = "Plan", key = "<leader>aP", label = "Co-author plan.md + Planner Agent", cmd = "AVimPlanner" }
  end

  if mod_enabled("review") then
    list[#list + 1] = { group = "Review", key = "<leader>gr", label = "Open Git Diff Review workbench (sidebar: s/X/R/q)", cmd = "AVimReview" }
    list[#list + 1] = { group = "Review", key = ":AVimReviewStage", label = "Stage current reviewed file (sidebar: s)", cmd = "AVimReviewStage" }
    list[#list + 1] = { group = "Review", key = ":AVimReviewRevert", label = "Revert current reviewed file (sidebar: X)", cmd = "AVimReviewRevert" }
    list[#list + 1] = { group = "Review", key = ":AVimReviewRefresh", label = "Refresh Git Diff Review (sidebar: R)", cmd = "AVimReviewRefresh" }
    list[#list + 1] = { group = "Review", key = "<leader>ac", label = "Send line/selection + comment to Agent", cmd = function() require("avim.review").send_selection({ ask_comment = true }) end }
  end

  if mod_enabled("diagnostics") then
    list[#list + 1] = { group = "Diagnostics", key = "<leader>ad", label = "Send line diagnostics to Agent", cmd = "AVimSendDiagnostics" }
    list[#list + 1] = { group = "Diagnostics", key = "<leader>aD", label = "Send all buffer diagnostics to Agent", cmd = "AVimSendDiagnostics!" }
    list[#list + 1] = { group = "Diagnostics", key = "<leader>d", label = "Show line diagnostic float", cmd = function() vim.diagnostic.open_float() end }
    list[#list + 1] = { group = "Diagnostics", key = "]d / [d", label = "Jump to next / previous diagnostic", cmd = function() vim.diagnostic.jump({ count = 1 }) end }
    list[#list + 1] = { group = "Diagnostics", key = "gd / gr / K", label = "LSP go to definition / references / hover", cmd = function() vim.lsp.buf.definition() end }
  end

  if mod_enabled("test") then
    list[#list + 1] = { group = "Test & UAT", key = "<leader>tt", label = "Run project tests", cmd = "AVimTest" }
    list[#list + 1] = { group = "Test & UAT", key = "<leader>tl", label = "Re-run last test command", cmd = "AVimTestLast" }
    list[#list + 1] = { group = "Test & UAT", key = "<leader>ts", label = "Send test failure to Agent", cmd = "AVimTestSend" }
    list[#list + 1] = { group = "Test & UAT", key = "<leader>tq", label = "Send Quickfix items to Agent", cmd = "AVimTestQuickfixSend" }
    list[#list + 1] = { group = "Test & UAT", key = "<leader>tu", label = "Open UAT checklist + Tester Agent", cmd = "AVimUAT" }
    list[#list + 1] = { group = "Test & UAT", key = "<leader>tx", label = "Toggle UAT '- [ ]' checkbox (inside uat.md)", cmd = function() require("avim.test").toggle_checkbox() end }
  end

  if mod_enabled("debug") then
    list[#list + 1] = { group = "Debug", key = "<leader>dr", label = "Run debug reproduction command", cmd = "AVimDebugRun" }
    list[#list + 1] = { group = "Debug", key = "<leader>ds", label = "Send debug bundle to Agent", cmd = "AVimDebugSend" }
    list[#list + 1] = { group = "Debug", key = "<leader>dl", label = "Send log file tail to Agent", cmd = "AVimDebugLog" }
  end

  if mod_enabled("customize") then
    list[#list + 1] = { group = "Settings", key = "<leader>aU", label = "Customize aVim config/plugins with AI", cmd = "AVimCustomize" }
    list[#list + 1] = { group = "Settings", key = ":AVimCustomizeVerify", label = "Verify lua/user/ syntax & headless load", cmd = "AVimCustomizeVerify" }
    list[#list + 1] = { group = "Settings", key = ":AVimCustomizeRollback", label = "Restore previous lua/user/ backup (! = undo)", cmd = "AVimCustomizeRollback" }
  end

  if mod_enabled("agent_config") then
    list[#list + 1] = { group = "Settings", key = "<leader>aC", label = "Edit CLI Agent config file (<leader>aR restarts)", cmd = "AVimAgentConfig" }
  end

  if mod_enabled("workspace") then
    list[#list + 1] = { group = "Project", key = ":AVimProject", label = "Switch project workspace", cmd = "AVimProject" }
  end

  list[#list + 1] = { group = "Editor & System", key = "<leader>f", label = "Open file", cmd = function()
    vim.ui.input({ prompt = "Open file: ", completion = "file" }, function(input)
      if input and input ~= "" then vim.cmd.edit(vim.fn.fnameescape(input)) end
    end)
  end }
  list[#list + 1] = { group = "Editor & System", key = "<leader>w", label = "Save current buffer", cmd = "write" }
  list[#list + 1] = { group = "Editor & System", key = "<leader>q", label = "Quit current window", cmd = "quit" }
  if mod_enabled("dashboard") then
    list[#list + 1] = { group = "Editor & System", key = "<leader>h", label = "Open aVim Dashboard", cmd = "AVimDashboard" }
  end
  list[#list + 1] = { group = "Editor & System", key = "<leader>H", label = "Run :checkhealth avim", cmd = "checkhealth avim" }

  return list
end

---Open the floating Action Palette / Quick Reference guide.
---@return integer bufnr, integer win
function M.open()
  local actions = build_actions()
  local lines = {
    " aVim Action Palette & Quick Guide  (j/k or click, <Enter> run, q/Esc close)",
    " " .. string.rep("─", 74),
  }
  local line_action = {}
  local last_group = nil

  for _, item in ipairs(actions) do
    if item.group ~= last_group then
      lines[#lines + 1] = "  [" .. item.group .. "]"
      last_group = item.group
    end
    lines[#lines + 1] = ("    %-14s  %s"):format(item.key, item.label)
    line_action[#lines] = item
  end

  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].buftype = "nofile"
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].buflisted = false
  vim.bo[buf].swapfile = false
  vim.bo[buf].filetype = "avim-help"
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false

  local width = math.min(78, math.max(50, vim.o.columns - 6))
  local height = math.min(#lines + 1, math.max(12, vim.o.lines - 6))
  local row = math.max(1, math.floor((vim.o.lines - height) / 2) - 1)
  local col = math.max(1, math.floor((vim.o.columns - width) / 2))

  local win = vim.api.nvim_open_win(buf, true, {
    relative = "editor",
    width = width,
    height = height,
    row = row,
    col = col,
    style = "minimal",
    border = "rounded",
    title = " aVim Guide ",
    title_pos = "center",
  })
  vim.wo[win].cursorline = true
  vim.wo[win].wrap = false

  local ns = vim.api.nvim_create_namespace("avim_help")
  vim.api.nvim_buf_add_highlight(buf, ns, "Title", 0, 0, -1)
  vim.api.nvim_buf_add_highlight(buf, ns, "Comment", 1, 0, -1)
  for idx, l in ipairs(lines) do
    if l:match("^  %[.+%]$") then
      vim.api.nvim_buf_add_highlight(buf, ns, "Directory", idx - 1, 0, -1)
    end
  end

  local function close()
    if vim.api.nvim_win_is_valid(win) then
      vim.api.nvim_win_close(win, true)
    end
  end

  local function run_at_cursor()
    local lnum = vim.api.nvim_win_get_cursor(win)[1]
    local item = line_action[lnum]
    if not item then
      return
    end
    close()
    if type(item.cmd) == "function" then
      item.cmd()
    elseif type(item.cmd) == "string" then
      vim.cmd(item.cmd)
    end
  end

  -- Position cursor on first executable action
  for i = 1, #lines do
    if line_action[i] then
      pcall(vim.api.nvim_win_set_cursor, win, { i, 4 })
      break
    end
  end

  local bopts = { buffer = buf, silent = true, nowait = true }
  vim.keymap.set("n", "q", close, bopts)
  vim.keymap.set("n", "<Esc>", close, bopts)
  vim.keymap.set("n", "<CR>", run_at_cursor, bopts)
  vim.keymap.set("n", "<2-LeftMouse>", run_at_cursor, bopts)

  return buf, win
end

function M.setup()
  vim.api.nvim_create_user_command("AVimHelp", function()
    M.open()
  end, { desc = "Open aVim Action Palette and Quick Guide" })

  vim.keymap.set("n", "<leader>?", "<cmd>AVimHelp<cr>", { desc = "aVim: Action Palette & Quick Guide" })
end

return M

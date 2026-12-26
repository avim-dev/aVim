-- Native, zero-dependency searchable aVim Menu & Action Palette (<leader>? / :AVimHelp).
-- Single command center for both newcomers and experienced Neovim users (keyboard + mouse).

local keymaps = require("avim.core.keymaps")

local M = {}

local function mod_enabled(name)
  local ok, avim = pcall(require, "avim")
  if not ok or type(avim.is_enabled) ~= "function" then
    return true
  end
  return avim.is_enabled(name)
end

local function plugin_available(mod_name, avim_mod_name, sentinel_cmd)
  if avim_mod_name and not mod_enabled(avim_mod_name) then
    return false
  end
  if package.loaded[mod_name] ~= nil then
    return true
  end
  if sentinel_cmd and vim.fn.exists(":" .. sentinel_cmd) == 2 then
    return true
  end
  return #vim.api.nvim_get_runtime_file("lua/" .. mod_name .. "/init.lua", false) > 0
end

local function build_actions()
  local list = {}

  if plugin_available("agent-buffer", nil, "AgentBuffer") then
    list[#list + 1] = { group = "Agent", key = "<leader>aa", label = "Open default CLI Agent (split)", cmd = function() require("agent-buffer").open(nil, { smods = { vertical = true } }) end }
    list[#list + 1] = { group = "Agent", key = "<leader>aA", label = "Pick CLI Agent profile", cmd = function() require("avim.agent").pick_profile({ smods = { vertical = true } }) end }
    list[#list + 1] = { group = "Agent", key = "<leader>an", label = "New CLI Agent buffer (vertical)", cmd = function() require("agent-buffer").new(nil, { smods = { vertical = true } }) end }
    list[#list + 1] = { group = "Agent", key = "<leader>at", label = "Open CLI Agent in new tab", cmd = function() require("agent-buffer").open(nil, { smods = { tab = 0 } }) end }
    list[#list + 1] = { group = "Agent", key = "<leader>as", label = "Switch running Agent buffer", cmd = function() require("avim.agent").switch_running() end }
    list[#list + 1] = { group = "Agent", key = "<leader>af", label = "Open Agent with current file", cmd = function() require("agent-buffer").open_current_file() end }
    list[#list + 1] = { group = "Agent", key = "<leader>ar", label = "Restart current Agent buffer", cmd = function() require("agent-buffer").restart() end }
    list[#list + 1] = { group = "Agent", key = "<leader>ak", label = "Kill current Agent buffer", cmd = function() require("agent-buffer").kill() end }
    list[#list + 1] = { group = "Agent", key = "<leader>al", label = "Send current line to Agent (Visual: <leader>av)", cmd = function()
      local line = vim.api.nvim_get_current_line()
      require("avim.agent").send(line, { submit = false })
    end }
    list[#list + 1] = { group = "Agent", key = "<leader>aL", label = "Send current line & submit to Agent (Visual: <leader>aV)", cmd = function()
      local line = vim.api.nvim_get_current_line()
      require("avim.agent").send(line, { submit = true })
    end }
  end

  if plugin_available("agent-powers", nil, "AgentPowersStart") then
    list[#list + 1] = { group = "Workflow", key = "<leader>aws", label = "Start default SDD workflow (Spec -> Implement -> Audit)", cmd = "AgentPowersStart" }
    list[#list + 1] = { group = "Workflow", key = "<leader>awW", label = "Pick workflow preset (sdd / audit / custom)", cmd = "AgentPowersWorkflow" }
    list[#list + 1] = { group = "Workflow", key = "<leader>aww", label = "Open Spec & Audit status board", cmd = "AgentPowersStatus" }
    list[#list + 1] = { group = "Workflow", key = "<leader>awr", label = "Run / retry current stage", cmd = "AgentPowersRun" }
    list[#list + 1] = { group = "Workflow", key = "<leader>awd", label = "Launch new Fresh-Context Audit round", cmd = "AgentPowersAudit" }
    list[#list + 1] = { group = "Workflow", key = "<leader>awb", label = "Rework: send audit findings back to implement/fix", cmd = "AgentPowersRework" }
    list[#list + 1] = { group = "Workflow", key = "<leader>awa", label = "Approve current human gate", cmd = "AgentPowersApprove" }
    list[#list + 1] = { group = "Workflow", key = "<leader>awA", label = "Approve gate & launch next stage", cmd = "AgentPowersApprove!" }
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
    list[#list + 1] = { group = "Review", key = "<leader>gs", label = "Stage diff hunk under cursor (:AVimReviewStageHunk)", cmd = "AVimReviewStageHunk" }
    list[#list + 1] = { group = "Review", key = "<leader>gu", label = "Unstage diff hunk under cursor (:AVimReviewUnstageHunk)", cmd = "AVimReviewUnstageHunk" }
    list[#list + 1] = { group = "Review", key = "<leader>gx", label = "Revert diff hunk under cursor (:AVimReviewRevertHunk)", cmd = "AVimReviewRevertHunk" }
    if mod_enabled("gitsigns") then
      list[#list + 1] = { group = "Review", key = "<leader>gb", label = "Toggle inline Git blame (gitsigns.nvim)", cmd = function()
        local ok_gs, gs = pcall(require, "gitsigns")
        if ok_gs and type(gs.toggle_current_line_blame) == "function" then
          gs.toggle_current_line_blame()
        else
          vim.notify("aVim: gitsigns.nvim is not loaded", vim.log.levels.INFO)
        end
      end }
    end
    list[#list + 1] = { group = "Review", key = ":AVimReviewRefresh", label = "Refresh Git Diff Review (sidebar: R)", cmd = "AVimReviewRefresh" }
    list[#list + 1] = { group = "Review", key = "<leader>ac", label = "Send line/selection + comment to Agent", cmd = function() require("avim.review").send_selection({ ask_comment = true }) end }
  end

  if mod_enabled("diagnostics") then
    list[#list + 1] = { group = "Diagnostics", key = "<leader>ad", label = "Send line diagnostics to Agent", cmd = "AVimSendDiagnostics" }
    list[#list + 1] = { group = "Diagnostics", key = "<leader>aD", label = "Send all buffer diagnostics to Agent", cmd = "AVimSendDiagnostics!" }
    list[#list + 1] = { group = "Diagnostics", key = "<leader>dd", label = "Show line diagnostic float", cmd = function() vim.diagnostic.open_float() end }
    list[#list + 1] = { group = "Diagnostics", key = "]d", label = "Jump to next diagnostic", cmd = function() vim.diagnostic.jump({ count = 1 }) end }
    list[#list + 1] = { group = "Diagnostics", key = "[d", label = "Jump to previous diagnostic", cmd = function() vim.diagnostic.jump({ count = -1 }) end }
    list[#list + 1] = { group = "Diagnostics", key = "gd", label = "LSP go to definition", cmd = function() vim.lsp.buf.definition() end }
    list[#list + 1] = { group = "Diagnostics", key = "gr", label = "LSP list references", cmd = function() vim.lsp.buf.references() end }
    list[#list + 1] = { group = "Diagnostics", key = "K", label = "LSP hover documentation", cmd = function() vim.lsp.buf.hover() end }
  end

  if mod_enabled("test") then
    list[#list + 1] = { group = "Test & UAT", key = "<leader>tt", label = "Run project tests", cmd = "AVimTest" }
    list[#list + 1] = { group = "Test & UAT", key = "<leader>tl", label = "Re-run last test command", cmd = "AVimTestLast" }
    list[#list + 1] = { group = "Test & UAT", key = "<leader>ts", label = "Send test failure to Agent", cmd = "AVimTestSend" }
    list[#list + 1] = { group = "Test & UAT", key = "<leader>tq", label = "Send Quickfix items to Agent", cmd = "AVimTestQuickfixSend" }
    list[#list + 1] = { group = "Test & UAT", key = "<leader>tu", label = "Open UAT checklist + Tester Agent", cmd = "AVimUAT" }
    list[#list + 1] = { group = "Test & UAT", key = "<leader>tx", label = "Toggle UAT '- [ ]' checkbox (inside uat.md)", cmd = function() require("avim.test").toggle_checkbox() end }
    if plugin_available("neotest") then
      list[#list + 1] = { group = "Test & UAT", key = "<leader>tn", label = "Neotest: run nearest test (extras.test)", cmd = function() require("neotest").run.run() end }
      list[#list + 1] = { group = "Test & UAT", key = "<leader>tf", label = "Neotest: run current file (extras.test)", cmd = function() require("neotest").run.run(vim.fn.expand("%")) end }
      list[#list + 1] = { group = "Test & UAT", key = "<leader>tS", label = "Neotest: toggle test tree summary (extras.test)", cmd = function() require("neotest").summary.toggle() end }
      list[#list + 1] = { group = "Test & UAT", key = "<leader>to", label = "Neotest: show test output (extras.test)", cmd = function() require("neotest").output.open({ enter = true, auto_close = true }) end }
    end
  end

  if mod_enabled("debug") then
    list[#list + 1] = { group = "Debug", key = "<leader>dr", label = "Run debug reproduction command", cmd = "AVimDebugRun" }
    list[#list + 1] = { group = "Debug", key = "<leader>ds", label = "Send debug bundle to Agent", cmd = "AVimDebugSend" }
    list[#list + 1] = { group = "Debug", key = "<leader>dl", label = "Send log file tail to Agent", cmd = "AVimDebugLog" }
    if plugin_available("dap") then
      list[#list + 1] = { group = "Debug", key = "<leader>db", label = "DAP: toggle breakpoint (extras.debug)", cmd = function() require("dap").toggle_breakpoint() end }
      list[#list + 1] = { group = "Debug", key = "<leader>du", label = "DAP: toggle debug UI (extras.debug)", cmd = function() require("dapui").toggle() end }
      list[#list + 1] = { group = "Debug", key = "<leader>dA", label = "DAP: send active stack frame to Agent (extras.debug)", cmd = function() vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<leader>dA", true, true, true), "m", false) end }
    end
  end

  if plugin_available("plugin-creator", "plugin_creator", "PluginCreate") then
    list[#list + 1] = { group = "Settings", key = "<leader>aN", label = "Create new Neovim plugin with AI (:PluginCreate)", cmd = "PluginCreate" }
    list[#list + 1] = { group = "Settings", key = "<leader>aM", label = "Manage / verify / reload / export local plugins (:PluginList)", cmd = "PluginList" }
  end

  if mod_enabled("customize") then
    list[#list + 1] = { group = "Settings", key = "<leader>aU", label = "Customize aVim config/plugins with AI", cmd = "AVimCustomize" }
    list[#list + 1] = { group = "Settings", key = ":AVimCustomizeVerify", label = "Verify lua/user/ syntax & headless load", cmd = "AVimCustomizeVerify" }
    list[#list + 1] = { group = "Settings", key = ":AVimCustomizeRollback", label = "Restore previous lua/user/ backup (! = undo)", cmd = "AVimCustomizeRollback" }
  end

  if mod_enabled("agent_config") then
    list[#list + 1] = { group = "Settings", key = "<leader>aC", label = "Edit CLI Agent config file (<leader>aR restarts)", cmd = "AVimAgentConfig" }
  end

  if mod_enabled("theme") then
    list[#list + 1] = { group = "Settings", key = "<leader>aT", label = "Switch colorscheme theme (:AVimTheme)", cmd = "AVimTheme" }
  end

  if mod_enabled("updater") then
    list[#list + 1] = { group = "Settings", key = ":AVimUpdate", label = "Update aVim & plugins (safe git pull --ff-only)", cmd = "AVimUpdate" }
  end

  if mod_enabled("workspace") then
    list[#list + 1] = { group = "Project", key = ":AVimProject", label = "Switch project workspace", cmd = "AVimProject" }
  end

  if mod_enabled("picker") then
    list[#list + 1] = { group = "Editor & System", key = "<leader>ff", label = "Find files in project (:AVimFiles)", cmd = "AVimFiles" }
    list[#list + 1] = { group = "Editor & System", key = "<leader>fg", label = "Live grep across project (:AVimGrep)", cmd = "AVimGrep" }
    list[#list + 1] = { group = "Editor & System", key = "<leader>fb", label = "Switch open buffer (:AVimBuffers)", cmd = "AVimBuffers" }
  end
  list[#list + 1] = { group = "Editor & System", key = "<leader>w", label = "Save current buffer", cmd = "write" }
  list[#list + 1] = { group = "Editor & System", key = "<leader>q", label = "Quit current window", cmd = "quit" }
  if mod_enabled("dashboard") then
    list[#list + 1] = { group = "Editor & System", key = "<leader>h", label = "Open aVim Dashboard", cmd = "AVimDashboard" }
  end
  list[#list + 1] = { group = "Editor & System", key = "<leader>H", label = "Run :checkhealth avim", cmd = "checkhealth avim" }

  return list
end

---Lightweight case-insensitive fuzzy matcher (prefers exact substring, falls back to ordered subsequence).
---@param query string
---@param haystack string
---@return boolean matched, integer score
function M.fuzzy_match(query, haystack)
  local q = vim.trim(tostring(query or "")):lower()
  if q == "" then
    return true, 0
  end
  local h = tostring(haystack or ""):lower()
  local pos = h:find(q, 1, true)
  if pos then
    return true, 1000 - pos
  end
  local qi = 1
  local qlen = #q
  local span_start = nil
  for hi = 1, #h do
    if h:sub(hi, hi) == q:sub(qi, qi) then
      if not span_start then
        span_start = hi
      end
      qi = qi + 1
      if qi > qlen then
        return true, 500 - (hi - span_start)
      end
    end
  end
  return false, 0
end

---Filter available aVim Menu actions by a fuzzy query across group, key, and label.
---@param query? string
---@return table[]
function M.filter_actions(query)
  local all = build_actions()
  local q = vim.trim(tostring(query or ""))
  if q == "" then
    return all
  end
  local matched = {}
  for idx, item in ipairs(all) do
    local hay = item.group .. " " .. item.key .. " " .. item.label
    local ok, score = M.fuzzy_match(q, hay)
    if ok then
      matched[#matched + 1] = { item = item, score = score, idx = idx }
    end
  end
  table.sort(matched, function(a, b)
    if a.score ~= b.score then
      return a.score > b.score
    end
    return a.idx < b.idx
  end)
  local out = {}
  for _, m in ipairs(matched) do
    out[#out + 1] = m.item
  end
  return out
end

local function open_with_mini_pick(initial_query)
  local ok_p, pick = pcall(require, "mini.pick")
  if not ok_p or type(pick.start) ~= "function" then
    return false
  end
  local actions = M.filter_actions(initial_query)
  local items = {}
  for _, item in ipairs(actions) do
    items[#items + 1] = {
      text = ("[%s]  %-18s  %s"):format(item.group, item.key, item.label),
      action = item,
    }
  end
  pick.start({
    source = {
      name = "aVim Menu",
      items = items,
      choose = function(chosen)
        if not chosen or not chosen.action then
          return
        end
        local cmd = chosen.action.cmd
        vim.schedule(function()
          if type(cmd) == "function" then
            cmd()
          elseif type(cmd) == "string" then
            vim.cmd(cmd)
          end
        end)
      end,
    },
  })
  return true
end

---Open the searchable aVim Menu / Command Center.
---Uses `mini.pick` for live-as-you-type fuzzy filtering in interactive UIs when available,
---falling back cleanly to the native floating window offline or in headless sessions.
---@param opts? { query?: string, native?: boolean, use_picker?: boolean }
---@return integer|nil bufnr, integer|nil win
function M.open(opts)
  opts = opts or {}
  local active_query = vim.trim(tostring(opts.query or ""))
  local want_picker = opts.use_picker == true
    or (opts.native ~= true and #vim.api.nvim_list_uis() > 0 and mod_enabled("picker"))
  if want_picker and open_with_mini_pick(active_query) then
    return nil, nil
  end
  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].buftype = "nofile"
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].buflisted = false
  vim.bo[buf].swapfile = false
  vim.bo[buf].filetype = "avim-help"

  local ns = vim.api.nvim_create_namespace("avim_help")
  local line_action = {}

  local function render(win_id)
    local actions = M.filter_actions(active_query)
    local filter_banner = active_query ~= ""
        and (" aVim Menu  ·  Filter: %s  (%d match%s — / refine, c clear, Esc reset)"):format(
          active_query,
          #actions,
          #actions == 1 and "" or "es"
        )
      or " aVim Menu  (/ filter · j/k or click · <Enter> run · q/Esc close)"

    local lines = {
      filter_banner,
      " " .. string.rep("─", 76),
    }
    line_action = {}
    local last_group = nil
    local row_meta = {}

    if #actions == 0 then
      lines[#lines + 1] = ""
      lines[#lines + 1] = ("    No actions matching '%s' (press c or <BS> to clear filter)"):format(active_query)
    else
      for _, item in ipairs(actions) do
        if item.group ~= last_group then
          lines[#lines + 1] = "  [" .. item.group .. "]"
          row_meta[#lines] = { kind = "group" }
          last_group = item.group
        end
        lines[#lines + 1] = ("    %-18s  %s"):format(item.key, item.label)
        line_action[#lines] = item
        row_meta[#lines] = { kind = "item", key_len = math.max(#item.key, 18) }
      end
    end

    vim.bo[buf].modifiable = true
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
    vim.bo[buf].modifiable = false

    vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
    vim.api.nvim_buf_add_highlight(buf, ns, "AVimTitle", 0, 0, -1)
    vim.api.nvim_buf_add_highlight(buf, ns, "AVimMuted", 1, 0, -1)
    for idx, meta in pairs(row_meta) do
      if meta.kind == "group" then
        vim.api.nvim_buf_add_highlight(buf, ns, "AVimSection", idx - 1, 0, -1)
      elseif meta.kind == "item" then
        vim.api.nvim_buf_add_highlight(buf, ns, "AVimKey", idx - 1, 4, 4 + meta.key_len)
        vim.api.nvim_buf_add_highlight(buf, ns, "AVimLabel", idx - 1, 6 + meta.key_len, -1)
      end
    end
    if #actions == 0 then
      vim.api.nvim_buf_add_highlight(buf, ns, "AVimBadgeGate", 3, 0, -1)
    end

    if win_id and vim.api.nvim_win_is_valid(win_id) then
      for i = 1, #lines do
        if line_action[i] then
          pcall(vim.api.nvim_win_set_cursor, win_id, { i, 4 })
          break
        end
      end
    end
    return #lines
  end

  local initial_lines = render(nil)
  local max_w = math.max(20, vim.o.columns - 4)
  local max_h = math.max(6, vim.o.lines - 4)
  local width = math.min(max_w, math.min(82, math.max(54, vim.o.columns - 6)))
  local height = math.min(max_h, math.min(initial_lines + 1, math.max(14, vim.o.lines - 6)))
  local row = math.max(0, math.floor((vim.o.lines - height) / 2) - 1)
  local col = math.max(0, math.floor((vim.o.columns - width) / 2))

  local win = vim.api.nvim_open_win(buf, true, {
    relative = "editor",
    width = width,
    height = height,
    row = row,
    col = col,
    style = "minimal",
    border = "rounded",
    title = " aVim Menu ",
    title_pos = "center",
  })
  vim.wo[win].cursorline = true
  vim.wo[win].wrap = false
  vim.wo[win].winhighlight = "FloatBorder:AVimBorder,FloatTitle:AVimTitle"

  render(win)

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

  local function prompt_filter()
    vim.ui.input({ prompt = "Filter aVim Menu: ", default = active_query }, function(input)
      if input == nil or not vim.api.nvim_buf_is_valid(buf) or not vim.api.nvim_win_is_valid(win) then
        return
      end
      active_query = vim.trim(input)
      render(win)
    end)
  end

  local function clear_filter()
    if active_query ~= "" then
      active_query = ""
      render(win)
    end
  end

  local function backspace_filter()
    local len = vim.fn.strchars(active_query)
    if len > 0 then
      active_query = vim.fn.strcharpart(active_query, 0, len - 1)
      render(win)
    end
  end

  local bopts = { buffer = buf, silent = true, nowait = true }
  vim.keymap.set("n", "q", close, bopts)
  vim.keymap.set("n", "<Esc>", function()
    if active_query ~= "" then
      clear_filter()
    else
      close()
    end
  end, bopts)
  vim.keymap.set("n", "/", prompt_filter, bopts)
  vim.keymap.set("n", "<C-f>", prompt_filter, bopts)
  vim.keymap.set("n", "c", clear_filter, bopts)
  vim.keymap.set("n", "<BS>", backspace_filter, bopts)
  vim.keymap.set("n", "<CR>", run_at_cursor, bopts)
  vim.keymap.set("n", "<2-LeftMouse>", run_at_cursor, bopts)

  return buf, win
end

function M.setup()
  vim.api.nvim_create_user_command("AVimHelp", function(cmd_opts)
    M.open({ query = cmd_opts.args ~= "" and cmd_opts.args or nil })
  end, { nargs = "?", desc = "Open searchable aVim Menu & Action Palette (optional initial filter)" })

  keymaps.map_default("n", "<leader>?", "<cmd>AVimHelp<cr>", { desc = "aVim: searchable Menu & Action Palette" })
end

return M

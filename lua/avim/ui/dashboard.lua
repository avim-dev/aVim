local agent = require("avim.agent")
local workspace = require("avim.workspace")

local M = {}

local HEADER = {
  "        __     ___           ",
  "   __ _ \\ \\   / (_)_ __ ___  ",
  "  / _` | \\ \\ / /| | '_ ` _ \\ ",
  " | (_| |  \\ V / | | | | | | |",
  "  \\__,_|   \\_/  |_|_| |_| |_|",
}

local function mod_enabled(name)
  local ok, avim = pcall(require, "avim")
  if not ok or type(avim.is_enabled) ~= "function" then
    return true
  end
  return avim.is_enabled(name)
end

local function get_ab()
  local ok, ab = pcall(require, "agent-buffer")
  if not ok then
    vim.notify("aVim: agent-buffer.nvim is not loaded (run :checkhealth avim)", vim.log.levels.ERROR)
    return nil
  end
  return ab
end

local function action_continue()
  local ctx = workspace.context()
  if ctx.workflow then
    local ok, ap = pcall(require, "agent-powers")
    if ok and type(ap.status_panel) == "function" then
      ap.status_panel(ctx.root)
      return
    end
  end
  -- Scope Continue strictly to the current project's running agents (never jump silently into another project)
  local active = ctx.agents
  if #active > 0 and vim.api.nvim_buf_is_valid(active[1].bufnr) then
    vim.cmd.buffer(active[1].bufnr)
    agent.mark_focused(active[1].bufnr)
    vim.cmd.startinsert()
    return
  end
  local plan = workspace.plan_file(ctx.root)
  if vim.fn.filereadable(plan) == 1 then
    vim.cmd.edit(vim.fn.fnameescape(plan))
    return
  end
  local recent = workspace.recent_projects()
  if #recent > 1 then
    vim.ui.select(recent, {
      prompt = "Continue recent project:",
      format_item = function(item)
        return ("%s  (%s)"):format(item.name, item.path)
      end,
    }, function(choice)
      if choice and workspace.switch(choice.path) then
        local p = workspace.plan_file(choice.path)
        if vim.fn.filereadable(p) == 1 then
          vim.cmd.edit(vim.fn.fnameescape(p))
        else
          local ab = get_ab()
          if ab then
            ab.open(nil, { smods = { vertical = true } })
          end
        end
      end
    end)
    return
  end
  local ab = get_ab()
  if ab then
    ab.open(nil, { smods = { vertical = true } })
  end
end

local function action_agent(pick)
  if pick then
    agent.pick_profile({ smods = { vertical = true } })
    return
  end
  local ab = get_ab()
  if ab then
    ab.open(nil, { smods = { vertical = true } })
  end
end

local function action_plan(with_agent)
  if not mod_enabled("plan") then
    vim.notify("aVim: plan module is disabled", vim.log.levels.WARN)
    return
  end
  local plan_mod = require("avim.plan")
  if with_agent then
    plan_mod.open_with_planner()
  else
    plan_mod.open()
  end
end

local function action_review()
  if not mod_enabled("review") then
    vim.notify("aVim: review module is disabled", vim.log.levels.WARN)
    return
  end
  require("avim.review").open()
end

local function action_uat()
  if not mod_enabled("test") then
    vim.notify("aVim: test module is disabled", vim.log.levels.WARN)
    return
  end
  require("avim.test").open_uat({ with_agent = true })
end

local function action_workflow()
  local ap_ok, ap = pcall(require, "agent-powers")
  local wf = workspace.active_workflow()
  local choices = {}
  if ap_ok then
    if wf then
      choices[#choices + 1] = {
        id = "ap_status",
        label = ("0. Resume Workflow — %s [%s] (open board)"):format(wf.stage, wf.status),
      }
      choices[#choices + 1] = { id = "ap_approve", label = "   Approve Gate    — Approve current stage & advance" }
    end
    choices[#choices + 1] = { id = "ap_start", label = "★  Start agent-powers — New Plan -> Implement -> Review -> Verify run" }
  end
  if mod_enabled("plan") then
    choices[#choices + 1] = { id = "plan_split", label = "1. Plan         — Edit plan.md + Planner Agent split" }
    choices[#choices + 1] = { id = "plan_only", label = "2. Plan File    — Edit plan.md in native buffer" }
  end
  choices[#choices + 1] = { id = "implement", label = "3. Implement    — Open default Agent for implementation" }
  if mod_enabled("review") then
    choices[#choices + 1] = { id = "review", label = "4. Diff Review  — Open side-by-side Git Diff Review workbench" }
  end
  if mod_enabled("test") then
    choices[#choices + 1] = { id = "run_test", label = "5. Run Tests    — Execute project test command (:AVimTest)" }
    choices[#choices + 1] = { id = "uat", label = "6. Verify / UAT — Open uat.md + Tester/Debug Agent split" }
  end
  if mod_enabled("debug") then
    choices[#choices + 1] = { id = "debug_repro", label = "7. Debug Repro  — Run repro command & capture failure bundle" }
  end

  vim.ui.select(choices, {
    prompt = "Workflow (Plan -> Implement -> Cross-Review -> Verify):",
    format_item = function(item)
      return item.label
    end,
  }, function(choice)
    if not choice then
      return
    end
    if choice.id == "ap_status" and ap_ok then
      ap.status_panel()
    elseif choice.id == "ap_approve" and ap_ok then
      ap.approve({ auto_run = false })
      ap.status_panel()
    elseif choice.id == "ap_start" and ap_ok then
      vim.ui.input({ prompt = "Workflow goal: " }, function(input)
        if input ~= nil then
          ap.start(input, { open_panel = true })
        end
      end)
    elseif choice.id == "plan_split" then
      action_plan(true)
    elseif choice.id == "plan_only" then
      action_plan(false)
    elseif choice.id == "implement" then
      action_agent(false)
    elseif choice.id == "review" then
      action_review()
    elseif choice.id == "run_test" then
      require("avim.test").run(nil, { open_output = true })
    elseif choice.id == "uat" then
      action_uat()
    elseif choice.id == "debug_repro" then
      require("avim.debug").run_repro(nil, {})
    end
  end)
end

local function action_project()
  workspace.pick_project(function()
    if vim.bo.filetype == "avim-dashboard" then
      M.open()
    end
  end)
end

local function action_settings()
  local items = {
    { id = "health", label = "Run :checkhealth avim" },
  }
  if pcall(require, "agent-powers") then
    items[#items + 1] = { id = "sync_skills", label = "Sync agent-powers built-in skills (:AgentPowersSyncSkills)" }
    items[#items + 1] = { id = "health_ap", label = "Run :checkhealth agent-powers" }
  end
  if mod_enabled("customize") then
    items[#items + 1] = {
      id = "customize_ai",
      label = "Customize aVim with AI — edit config or write local plugin (:AVimCustomize)",
    }
    items[#items + 1] = {
      id = "customize_verify",
      label = "Verify lua/user/ config (:AVimCustomizeVerify)",
    }
  end
  if mod_enabled("agent_config") then
    items[#items + 1] = {
      id = "agent_configs",
      label = "Edit CLI Agent config files (settings.json / config.toml / CLAUDE.md...)",
    }
  end
  items[#items + 1] = { id = "lazy", label = "Open plugin manager (:Lazy)" }

  vim.ui.select(items, {
    prompt = "aVim Settings:",
    format_item = function(item)
      return item.label
    end,
  }, function(choice)
    if not choice then
      return
    end
    if choice.id == "health" then
      vim.cmd("checkhealth avim")
    elseif choice.id == "sync_skills" then
      vim.cmd("AgentPowersSyncSkills")
    elseif choice.id == "health_ap" then
      vim.cmd("checkhealth agent-powers")
    elseif choice.id == "lazy" then
      if pcall(require, "lazy") then
        vim.cmd("Lazy")
      else
        vim.notify("aVim: lazy.nvim is not loaded", vim.log.levels.WARN)
      end
    elseif choice.id == "customize_ai" and mod_enabled("customize") then
      require("avim.customize").start(nil)
    elseif choice.id == "customize_verify" and mod_enabled("customize") then
      require("avim.customize").verify_headless()
    elseif choice.id == "agent_configs" and mod_enabled("agent_config") then
      require("avim.agent_config").pick()
    end
  end)
end

local function action_open_file()
  vim.ui.input({ prompt = "Open file: ", completion = "file" }, function(input)
    if input and input ~= "" then
      vim.cmd.edit(vim.fn.fnameescape(input))
    end
  end)
end

local function entries()
  local list = {
    { key = "c", label = "Continue", desc = "Resume active agent, plan.md, or recent project", run = action_continue },
    { key = "a", label = "Agent", desc = "Open default CLI Agent  (A: pick profile)", run = function() action_agent(false) end },
    { key = "w", label = "Workflow", desc = "Plan -> Implement -> Cross-Review -> Verify", run = action_workflow },
  }
  if mod_enabled("plan") then
    list[#list + 1] = { key = "p", label = "  ↳ Plan", desc = "Edit plan.md  (P: split with Planner Agent)", run = function() action_plan(false) end }
  end
  if mod_enabled("review") then
    list[#list + 1] = { key = "d", label = "  ↳ Diff Review", desc = "Side-by-side Git Diff Review workbench", run = action_review }
  end
  if mod_enabled("test") then
    list[#list + 1] = { key = "u", label = "  ↳ UAT / Debug", desc = "Open uat.md + Tester/Debug Agent split", run = action_uat }
  end
  list[#list + 1] = { key = "r", label = "Project", desc = "Switch project workspace", run = action_project }
  list[#list + 1] = { key = "s", label = "Settings", desc = "CLI Agent configs, plugins, :checkhealth avim", run = action_settings }
  list[#list + 1] = { key = "f", label = "Open file", desc = "Native file open", subtle = true, run = action_open_file }
  if mod_enabled("help") then
    list[#list + 1] = { key = "?", label = "Action Guide", desc = "Discover all actions & shortcuts (<leader>?)", subtle = true, run = function() require("avim.ui.help").open() end }
  end
  list[#list + 1] = { key = "q", label = "Quit", desc = "Exit aVim", subtle = true, run = function() vim.cmd("qa") end }
  return list
end

local function format_project_line(root, branch)
  local line = ("    Project: %s"):format(workspace.name(root))
  if branch then
    line = line .. (" [%s]"):format(branch)
  end
  return line .. ("  (%s)"):format(root)
end

function M.open()
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_set_current_buf(buf)

  vim.bo[buf].buftype = "nofile"
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].buflisted = false
  vim.bo[buf].swapfile = false
  vim.bo[buf].filetype = "avim-dashboard"

  local win = vim.api.nvim_get_current_win()
  vim.wo[win].number = false
  vim.wo[win].relativenumber = false
  vim.wo[win].signcolumn = "no"
  vim.wo[win].cursorline = true
  vim.wo[win].wrap = false

  local active = agent.running()
  local root = workspace.root()
  local plan_exists = vim.fn.filereadable(workspace.plan_file(root)) == 1
  local wf_summary = agent.workflow_summary()
  local lines = { "" }
  for _, h in ipairs(HEADER) do
    lines[#lines + 1] = "  " .. h
  end
  lines[#lines + 1] = ""
  lines[#lines + 1] = "    AI Native · Lightweight · Restrained"
  local project_row = #lines + 1
  lines[#lines + 1] = format_project_line(root, nil)
  local runtime_line = ("    Runtime: %d agent(s) running"):format(#active)
  if wf_summary then
    runtime_line = runtime_line .. (" · Workflow: %s"):format(wf_summary)
  end
  runtime_line = runtime_line .. (" · plan.md: %s"):format(plan_exists and "present" or "none")
  lines[#lines + 1] = runtime_line
  lines[#lines + 1] = ""

  local line_actions = {}
  local items = entries()
  local first_entry_line = nil
  local separator_added = false

  for _, item in ipairs(items) do
    if item.subtle and not separator_added then
      lines[#lines + 1] = ""
      separator_added = true
    end
    local row = ("    [%s]  %-16s  %s"):format(item.key, item.label, item.desc)
    lines[#lines + 1] = row
    line_actions[#lines] = item.run
    if not first_entry_line then
      first_entry_line = #lines
    end
  end

  lines[#lines + 1] = ""
  lines[#lines + 1] = "    Press a shortcut key, move with j/k + <Enter>, or double-click any row."

  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false

  local ns = vim.api.nvim_create_namespace("avim_dashboard")
  for i = 2, 1 + #HEADER do
    vim.api.nvim_buf_add_highlight(buf, ns, "Title", i - 1, 0, -1)
  end
  vim.api.nvim_buf_add_highlight(buf, ns, "Comment", 2 + #HEADER, 0, -1)
  vim.api.nvim_buf_add_highlight(buf, ns, "Directory", project_row - 1, 0, -1)
  vim.api.nvim_buf_add_highlight(buf, ns, "Comment", project_row, 0, -1)
  vim.api.nvim_buf_add_highlight(buf, ns, "Comment", #lines - 1, 0, -1)

  -- Populate git branch asynchronously so startup never blocks on a git subprocess.
  workspace.git_branch_async(root, function(branch)
    if not branch or not vim.api.nvim_buf_is_valid(buf) then
      return
    end
    vim.bo[buf].modifiable = true
    vim.api.nvim_buf_set_lines(buf, project_row - 1, project_row, false, { format_project_line(root, branch) })
    vim.bo[buf].modifiable = false
    vim.api.nvim_buf_add_highlight(buf, ns, "Directory", project_row - 1, 0, -1)
  end)

  if first_entry_line then
    pcall(vim.api.nvim_win_set_cursor, win, { first_entry_line, 4 })
  end

  local bopts = { buffer = buf, silent = true, nowait = true }
  for _, item in ipairs(items) do
    vim.keymap.set("n", item.key, item.run, bopts)
  end
  vim.keymap.set("n", "A", function() action_agent(true) end, bopts)
  if mod_enabled("plan") then
    vim.keymap.set("n", "P", function() action_plan(true) end, bopts)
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

  vim.keymap.set("n", "<leader>h", "<cmd>AVimDashboard<cr>", { desc = "Open aVim dashboard" })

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

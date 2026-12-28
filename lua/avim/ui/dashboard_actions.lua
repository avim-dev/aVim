-- Dashboard action dispatch, pickers, and entry definitions for aVim.
-- Keeps `avim.ui.dashboard` focused on surface rendering and window lifecycle.

local actions_mod = require("avim.core.actions")
local agent = require("avim.agent")
local fs = require("avim.core.fs")
local project = require("avim.core.project")

local M = {}

local loaded_workspace = project.workspace

M.project_name = project.name
M.mod_enabled = actions_mod.mod_enabled

function M.spec_file(root)
  if M.mod_enabled("spec") then
    return require("avim.spec").spec_path(root)
  end
  return project.file("spec", root)
end

local function get_ab()
  local ok, ab = pcall(require, "agent-buffer")
  if not ok then
    vim.notify("aVim: agent-buffer.nvim is not loaded (run :checkhealth avim)", vim.log.levels.ERROR)
    return nil
  end
  return ab
end

function M.action_continue()
  local ws = loaded_workspace()
  local root = project.root()
  local ctx = (ws and type(ws.context) == "function") and ws.context() or {
    root = root,
    workflow = package.loaded["agent-powers"] and require("agent-powers").current(root) or nil,
    agents = agent.running_for(root),
  }
  if ctx.workflow then
    local ok, ap = pcall(require, "agent-powers")
    if ok and type(ap.status_panel) == "function" then
      ap.status_panel(ctx.root)
      return
    end
  end
  -- Scope Continue strictly to the current project's running agents (never jump silently into another project)
  local active = ctx.agents or {}
  if #active > 0 and vim.api.nvim_buf_is_valid(active[1].bufnr) then
    vim.cmd.buffer(active[1].bufnr)
    agent.mark_focused(active[1].bufnr)
    if #vim.api.nvim_list_uis() > 0 then
      pcall(vim.cmd, "startinsert")
    end
    return
  end
  local spec = M.spec_file(ctx.root)
  if vim.fn.filereadable(spec) == 1 then
    fs.open_file(spec)
    return
  end
  local recent = (ws and type(ws.recent_projects) == "function") and ws.recent_projects() or {}
  if #recent > 1 and ws and type(ws.switch) == "function" then
    vim.ui.select(recent, {
      prompt = "Continue recent project:",
      format_item = function(item)
        return ("%s  (%s)"):format(item.name, item.path)
      end,
    }, function(choice)
      if choice and ws.switch(choice.path) then
        local s = M.spec_file(choice.path)
        if vim.fn.filereadable(s) == 1 then
          fs.open_file(s)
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

function M.action_agent(pick)
  local dock = package.loaded["avim.ui.agent_dock"]
  local dock_win = (type(dock) == "table" and type(dock.find_win) == "function") and dock.find_win() or nil
  if pick then
    if dock_win and vim.api.nvim_win_is_valid(dock_win) then
      vim.api.nvim_set_current_win(dock_win)
      return
    end
    agent.pick_profile({ smods = { vertical = true } })
    return
  end
  local ab = get_ab()
  if not ab then
    return
  end
  if dock_win and vim.api.nvim_win_is_valid(dock_win) then
    vim.api.nvim_set_current_win(dock_win)
    dock.prepare_win_for_agent(dock_win)
    ab.open(nil, { smods = {} })
    return
  end
  ab.open(nil, { smods = { vertical = true } })
end

function M.action_spec(with_agent)
  if not M.mod_enabled("spec") then
    vim.notify("aVim: spec module is disabled", vim.log.levels.WARN)
    return
  end
  local spec_mod = require("avim.spec")
  if with_agent then
    spec_mod.open_with_agent()
  else
    spec_mod.open()
  end
end

function M.action_review()
  if not M.mod_enabled("review") then
    vim.notify("aVim: review module is disabled", vim.log.levels.WARN)
    return
  end
  require("avim.review").open_async()
end

function M.action_uat()
  if not M.mod_enabled("test") then
    vim.notify("aVim: test module is disabled", vim.log.levels.WARN)
    return
  end
  require("avim.test").open_uat({ with_agent = true })
end

function M.action_workflow()
  if M.mod_enabled("workflow") then
    require("avim.workflow").next_step()
    return
  end
  local ap_ok, ap = pcall(require, "agent-powers")
  if ap_ok and type(ap.pick_and_start) == "function" then
    ap.pick_and_start({ open_panel = true })
  end
end

function M.action_project(on_refresh)
  local ws = loaded_workspace()
  if not ws or type(ws.pick_project) ~= "function" then
    vim.notify("aVim: workspace module is disabled", vim.log.levels.WARN)
    return
  end
  ws.pick_project(function()
    if vim.bo.filetype == "avim-dashboard" and type(on_refresh) == "function" then
      on_refresh()
    end
  end)
end

function M.action_settings()
  local items = {
    { label = "Run :checkhealth avim", cmd = "checkhealth avim" },
  }
  if package.loaded["agent-powers"] then
    items[#items + 1] = { label = "Sync agent-powers built-in skills (:AgentPowersSyncSkills)", cmd = "AgentPowersSyncSkills" }
    items[#items + 1] = { label = "Run :checkhealth agent-powers", cmd = "checkhealth agent-powers" }
  end
  -- Consume canonical Settings actions from the single Action Registry (respects module toggles & exact command flags)
  for _, act in ipairs(actions_mod.list()) do
    if act.group == "Settings" then
      items[#items + 1] = {
        label = ("%s  (%s)"):format(act.label, act.key),
        cmd = act.cmd,
      }
    end
  end
  items[#items + 1] = {
    label = "Open plugin manager (:Lazy)",
    cmd = function()
      if package.loaded["lazy"] then
        vim.cmd("Lazy")
      else
        vim.notify("aVim: lazy.nvim is not loaded", vim.log.levels.WARN)
      end
    end,
  }

  vim.ui.select(items, {
    prompt = "aVim Settings:",
    format_item = function(item)
      return item.label
    end,
  }, function(choice)
    if not choice then
      return
    end
    if type(choice.cmd) == "function" then
      choice.cmd()
    elseif type(choice.cmd) == "string" then
      vim.cmd(choice.cmd)
    end
  end)
end

function M.action_explorer()
  if not M.mod_enabled("explorer") then
    vim.notify("aVim: explorer module is disabled", vim.log.levels.WARN)
    return
  end
  require("avim.explorer").toggle()
end

function M.action_open_file()
  if M.mod_enabled("picker") then
    require("avim.picker").files()
    return
  end
  vim.ui.input({ prompt = "Open file: ", completion = "file" }, function(input)
    if input and input ~= "" then
      fs.open_file(input)
    end
  end)
end

---@param on_refresh? fun()
---@return table[]
function M.entries(on_refresh)
  local list = {
    { key = "c", icon = "continue", hl = "AVimBrandGreen", section = "start", label = "Continue", desc = "Resume last session", run = M.action_continue },
    { key = "a", icon = "agent", hl = "AVimBrandGreen", section = "start", label = "Agent", desc = "Open Agent (A: pick)", run = function() M.action_agent(false) end },
    { key = "w", icon = "workflow", hl = "AVimBrandTeal", section = "start", label = "Workflow", desc = "SDD / Audit / Wiki", run = M.action_workflow },
  }
  if M.mod_enabled("spec") then
    list[#list + 1] = { key = "e", icon = "spec", hl = "AVimBrandCyan", section = "workbench", label = "Spec", desc = "spec.md (E: +Agent)", run = function() M.action_spec(false) end }
  end
  if M.mod_enabled("review") then
    list[#list + 1] = { key = "d", icon = "review", hl = "AVimBrandCyan", section = "workbench", label = "Diff Review", desc = "Side-by-side Git diff", run = M.action_review }
  end
  if M.mod_enabled("test") then
    list[#list + 1] = { key = "u", icon = "uat", hl = "AVimBrandCyan", section = "workbench", label = "UAT / Debug", desc = "uat.md + Tester Agent", run = M.action_uat }
  end
  if M.mod_enabled("explorer") then
    list[#list + 1] = { key = "t", icon = "explorer", hl = "AVimSection", section = "nav", label = "Explorer", desc = "Toggle file tree", run = M.action_explorer }
  end
  list[#list + 1] = { key = "f", icon = "files", hl = "AVimSection", section = "nav", label = "Open file", desc = "Fuzzy find files", run = M.action_open_file }
  if M.mod_enabled("workspace") then
    list[#list + 1] = { key = "r", icon = "project", hl = "AVimSection", section = "nav", label = "Project", desc = "Switch workspace", run = function() M.action_project(on_refresh) end }
  end
  list[#list + 1] = { key = "m", icon = "mode", hl = "AVimMuted", section = "system", label = "Input Mode", desc = "Vim / Mouse mode", subtle = true, run = function() vim.cmd("AVimMode") end }
  list[#list + 1] = { key = "s", icon = "settings", hl = "AVimMuted", section = "system", label = "Settings", desc = "Theme & CLI configs", subtle = true, run = M.action_settings }
  if M.mod_enabled("help") then
    list[#list + 1] = { key = "?", icon = "menu", hl = "AVimMuted", section = "system", label = "aVim Menu", desc = "Search all commands", subtle = true, run = function() require("avim.ui.help").open() end }
  end
  list[#list + 1] = { key = "qq", icon = "quit", hl = "AVimMuted", section = "system", label = "Quit", desc = "Exit aVim", subtle = true, run = function() vim.cmd("confirm qa") end }
  return list
end

return M

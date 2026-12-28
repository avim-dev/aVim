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
  if pick then
    agent.pick_profile({ smods = { vertical = true } })
    return
  end
  local ab = get_ab()
  if ab then
    ab.open(nil, { smods = { vertical = true } })
  end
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
  local ap_ok, ap = pcall(require, "agent-powers")
  local ws = loaded_workspace()
  local wf = (ws and type(ws.active_workflow) == "function") and ws.active_workflow()
    or (ap_ok and type(ap.current) == "function" and ap.current(project.root()) or nil)
  local board_label = wf
      and ("0. Workflow Board — %s [%s] (manage stages, audits & gates)"):format(wf.stage, wf.status)
    or "0. Workflow Board — Start or pick a Spec & Audit workflow"

  local specs = {
    {
      when = ap_ok and type(ap.status_panel) == "function",
      label = board_label,
      run = function() ap.status_panel() end,
    },
    {
      when = M.mod_enabled("spec"),
      label = "1. Project Docs — Open truth docs (spec.md / AGENTS / checklist)",
      run = function()
        local root = project.root()
        local docs = (ap_ok and type(ap.discover_docs) == "function") and ap.discover_docs(root) or {}
        if #docs > 0 then
          vim.ui.select(docs, { prompt = "Open project truth doc:" }, function(rel)
            if rel then
              fs.open_file(root .. "/" .. rel)
            end
          end)
        else
          M.action_spec(false)
        end
      end,
    },
    {
      when = M.mod_enabled("review"),
      label = "2. Diff Review  — Open side-by-side Git Diff Review workbench",
      run = M.action_review,
    },
    {
      when = M.mod_enabled("test"),
      label = "3. Run Tests    — Execute project test command (:AVimTest)",
      run = function() require("avim.test").run(nil, { open_output = true }) end,
    },
    {
      when = M.mod_enabled("test"),
      label = "4. Verify / UAT — Open uat.md + Tester/Debug Agent split",
      run = M.action_uat,
    },
    {
      when = M.mod_enabled("debug"),
      label = "5. Debug Repro  — Run repro command & capture failure bundle",
      run = function() require("avim.debug").run_repro(nil, {}) end,
    },
  }

  local choices = {}
  for _, item in ipairs(specs) do
    if item.when then
      choices[#choices + 1] = item
    end
  end

  vim.ui.select(choices, {
    prompt = "Workflow (Specify deeply -> Implement continuously -> Audit independently):",
    format_item = function(item)
      return item.label
    end,
  }, function(choice)
    if choice and type(choice.run) == "function" then
      choice.run()
    end
  end)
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
    { key = "c", label = "Continue", desc = "Resume active agent, spec.md, or recent project", run = M.action_continue },
    { key = "a", label = "Agent", desc = "Open default CLI Agent  (A: pick profile)", run = function() M.action_agent(false) end },
    { key = "w", label = "Workflow", desc = "Specify deeply -> Implement continuously -> Audit independently", run = M.action_workflow },
  }
  if M.mod_enabled("spec") then
    list[#list + 1] = { key = "e", label = "  ↳ Spec", desc = "Quick-open spec.md  (E: split with Agent)", run = function() M.action_spec(false) end }
  end
  if M.mod_enabled("review") then
    list[#list + 1] = { key = "d", label = "  ↳ Diff Review", desc = "Side-by-side Git Diff Review workbench", run = M.action_review }
  end
  if M.mod_enabled("test") then
    list[#list + 1] = { key = "u", label = "  ↳ UAT / Debug", desc = "Open uat.md + Tester/Debug Agent split", run = M.action_uat }
  end
  if M.mod_enabled("workspace") then
    list[#list + 1] = { key = "r", label = "Project", desc = "Switch project workspace", run = function() M.action_project(on_refresh) end }
  end
  list[#list + 1] = { key = "s", label = "Settings", desc = "CLI Agent configs, plugins, :checkhealth avim", run = M.action_settings }
  list[#list + 1] = { key = "f", label = "Open file", desc = "Native file open", subtle = true, run = M.action_open_file }
  if M.mod_enabled("help") then
    list[#list + 1] = { key = "?", label = "aVim Menu", desc = "Search all actions & shortcuts (<leader>?)", subtle = true, run = function() require("avim.ui.help").open() end }
  end
  list[#list + 1] = { key = "q", label = "Quit", desc = "Exit aVim", subtle = true, run = function() vim.cmd("confirm qa") end }
  return list
end

return M

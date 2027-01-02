local platform = require("avim.core.platform")

local function wire_keymaps()
  local actions = require("avim.core.actions")
  local function has_ap()
    local ap = package.loaded["agent-powers"]
    if type(ap) ~= "table" then
      if not actions.plugin_available("agent-powers") then
        return false
      end
      local ok_ap, loaded = pcall(require, "agent-powers")
      if not ok_ap or type(loaded) ~= "table" then
        return false
      end
      ap = loaded
    end
    return type(ap.launch) == "function"
  end

  actions.map("n", "<leader>aw", function()
    require("avim.agent").toggle_watch()
  end, {
    group = "Agent",
    desc = "Watch",
    label = "Toggle 1-to-1 dialog Watch for current / sole visible Agent (:AgentPowersWatch)",
    cmd = "AgentPowersWatch",
    when = has_ap,
  })

  actions.register_many({
    { group = "Workflow", key = ":AgentPowersPresets", label = "Open Workflow Role Presets (SDD, Audit & Wiki)", cmd = "AgentPowersPresets", when = has_ap },
    { group = "Workflow", key = ":AgentPowersLaunch", label = "Launch native Skill workflow (sdd / audit / wiki)", cmd = "AgentPowersLaunch sdd", when = has_ap },
    { group = "Settings", key = ":AgentPowersLinkSkills", label = "Live-link bundled workflow skills (Junction/Symlink)", cmd = "AgentPowersLinkSkills", when = has_ap },
    { group = "Settings", key = ":AgentPowersSyncSkills", label = "Copy-sync bundled workflow skills", cmd = "AgentPowersSyncSkills", when = has_ap },
  })
end

local function resolve_opts(base)
  local defaults = {
    user_workflows_dir = platform.user_dir() .. "/workflows",
    extra_skill_dirs = { platform.config_root() .. "/skills" },
  }
  return require("avim.core.lazy").merge_plugin_opts("agent-powers", defaults, base)
end

return {
  "dusk1644/agent-powers.nvim",
  name = "agent-powers.nvim",
  dependencies = { "agent-buffer.nvim" },
  lazy = false,
  opts = function(_, base)
    return resolve_opts(base)
  end,
  config = function(_, opts)
    local ok, ap = pcall(require, "agent-powers")
    if ok and type(ap) == "table" and type(ap.setup) == "function" then
      local ok_setup, err_setup = pcall(ap.setup, resolve_opts(opts))
      if not ok_setup then
        vim.notify("aVim: agent-powers.nvim setup failed: " .. tostring(err_setup), vim.log.levels.ERROR)
        return
      end
      local ok_roles, roles_mod = pcall(require, "avim.agent.roles")
      if ok_roles and type(roles_mod) == "table" and type(roles_mod.sync_runtime) == "function" then
        roles_mod.sync_runtime({ persist = false })
      end
      -- Wire :AgentPowersPresets so edits inside the standalone 3-pane Composer also persist to aVim's roles.json
      if type(ap.presets_panel) == "function" then
        vim.api.nvim_create_user_command("AgentPowersPresets", function()
          ap.presets_panel({
            on_change = (ok_roles and type(roles_mod) == "table") and roles_mod.apply_preset_change or nil,
            on_prepare = function(wf_id, mode_id)
              local ok_wf, wf = pcall(require, "avim.workflow")
              if ok_wf and type(wf) == "table" and type(wf.open_workflow) == "function" then
                wf.open_workflow(wf_id, { mode = mode_id })
              end
            end,
          })
        end, { force = true, desc = "Open agent-powers 3-pane Workflow Role Composer (persisted to aVim roles.json)" })
      end
      -- Wire :AgentPowersWatch so both bare and explicit-policy calls share aVim's target resolution & policy card UX
      if type(ap.watch) == "function" then
        vim.api.nvim_create_user_command("AgentPowersWatch", function(cmd_opts)
          local pol = vim.trim(cmd_opts.args or "")
          require("avim.agent").toggle_watch(nil, pol ~= "" and { policy = pol } or nil)
        end, {
          force = true,
          nargs = "?",
          complete = function(arg_lead)
            local out = {}
            for _, p in ipairs({ "auto", "allow_all" }) do
              if arg_lead == "" or p:sub(1, #arg_lead) == arg_lead then
                out[#out + 1] = p
              end
            end
            return out
          end,
          desc = "Toggle 1-to-1 dialog Watch for current / sole visible Agent (prompts Auto vs Allow All)",
        })
      end
      wire_keymaps()
      local ok_ag, ag = pcall(require, "avim.agent")
      if ok_ag and type(ag) == "table" and type(ag.refresh_workflow_summary) == "function" then
        ag.refresh_workflow_summary()
      end
    else
      vim.notify("aVim: failed to load agent-powers.nvim: " .. tostring(ap), vim.log.levels.WARN)
    end
  end,
}

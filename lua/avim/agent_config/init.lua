-- Native CLI Agent config discovery, JSON/JSONC pre-write validation, and closed-loop restart prompt.
-- Uses Neovim's native `:write` pipeline (preserving CRLF, BOM, permissions, symlinks, and W12 guards).

local agent = require("avim.agent")
local fs = require("avim.core.fs")
local keymaps = require("avim.core.keymaps")
local platform = require("avim.core.platform")
local project = require("avim.core.project")
local validate = require("avim.agent_config.validate")

local M = {}

M.validate_json_buffer = validate.validate_json_buffer

---@class AVimAgentConfigEntry
---@field profile string
---@field label string
---@field scope "global"|"project"
---@field path string
---@field exists boolean

-- Built-in CLI config file descriptors owned by the aVim Product Layer.
-- Custom profiles in `agent-buffer.nvim` may also declare `config_files`, which are merged cleanly.
local BUILTIN_CONFIG_FILES = {
  { profile = "agy", label = "Antigravity settings.json", scope = "global", path = "~/.gemini/antigravity-cli/settings.json" },
  { profile = "claude", label = "Claude Code settings.json", scope = "global", path = "~/.claude/settings.json" },
  { profile = "claude", label = "Claude Code CLAUDE.md", scope = "global", path = "~/.claude/CLAUDE.md" },
  { profile = "claude", label = "Project CLAUDE.md", scope = "project", path = "{root}/CLAUDE.md" },
  { profile = "claude", label = "Project .claude/settings.json", scope = "project", path = "{root}/.claude/settings.json" },
  { profile = "codex", label = "Codex config.toml", scope = "global", path = "~/.codex/config.toml" },
  { profile = "codex", label = "Project AGENTS.md", scope = "project", path = "{root}/AGENTS.md" },
  { profile = "copilot", label = "Copilot CLI config.json", scope = "global", path = "~/.copilot/config.json" },
  {
    profile = "opencode",
    label = "OpenCode opencode.json",
    scope = "global",
    path = "~/.config/opencode/opencode.json",
    fallback_appdata = "opencode/opencode.json",
  },
  { profile = "opencode", label = "Project opencode.json", scope = "project", path = "{root}/opencode.json" },
  { profile = "pi", label = "Pi settings.json", scope = "global", path = "~/.pi/agent/settings.json" },
}

local function resolve_config_path(cf, root)
  local resolved
  if cf.path:find("{root}", 1, true) then
    resolved = platform.normalize((cf.path:gsub("{root}", function() return root end)))
  elseif cf.path:sub(1, 1) == "~" then
    resolved = platform.expand_home(cf.path)
  else
    resolved = platform.normalize(cf.path)
  end
  if platform.is_windows and cf.fallback_appdata and vim.fn.filereadable(resolved) == 0 and vim.env.APPDATA and vim.env.APPDATA ~= "" then
    local appdata_path = platform.normalize(vim.env.APPDATA .. "/" .. cf.fallback_appdata)
    if vim.fn.filereadable(appdata_path) == 1 then
      resolved = appdata_path
    end
  end
  return resolved
end

---Discover CLI Agent config files (built-in descriptors filtered to active profiles + custom `ab.config_files()`).
---@param root_dir? string
---@return AVimAgentConfigEntry[]
function M.discover(root_dir)
  local root = root_dir or project.root()
  local active_profiles = {}
  local has_profile_list = false
  local custom_raw = {}

  local ok_ab, ab = pcall(require, "agent-buffer")
  if ok_ab and type(ab) == "table" then
    if type(ab.profiles) == "function" then
      local names = ab.profiles()
      if #names > 0 then
        has_profile_list = true
        for _, name in ipairs(names) do
          active_profiles[name] = true
        end
      end
    end
    if type(ab.config_files) == "function" then
      custom_raw = ab.config_files()
    end
  end

  local out = {}
  local seen = {}
  local function append_entry(cf)
    local resolved = resolve_config_path(cf, root)
    local dedup_key = cf.profile .. "::" .. platform.path_key(resolved)
    if seen[dedup_key] then
      return
    end
    seen[dedup_key] = true
    out[#out + 1] = {
      profile = cf.profile,
      label = cf.label,
      scope = cf.scope == "project" and "project" or "global",
      path = resolved,
      exists = vim.fn.filereadable(resolved) == 1,
    }
  end

  -- Custom profile declarations take precedence over built-ins for the same path
  for _, cf in ipairs(custom_raw) do
    append_entry(cf)
  end
  for _, cf in ipairs(BUILTIN_CONFIG_FILES) do
    if not has_profile_list or active_profiles[cf.profile] then
      append_entry(cf)
    end
  end
  return out
end

---Check whether at least one running Agent buffer matches profile_name.
---@param profile_name string
---@return boolean
function M.has_running_profile(profile_name)
  for _, item in ipairs(agent.running()) do
    if item.profile == profile_name and vim.api.nvim_buf_is_valid(item.bufnr) then
      return true
    end
  end
  return false
end

---Prompt the user to restart a running Agent matching profile_name (closed-loop after saving & closing config).
---@param profile_name string
---@param opts? { on_done?: fun(restarted: boolean) }
---@return boolean prompted
function M.prompt_restart_if_running(profile_name, opts)
  opts = opts or {}
  if not M.has_running_profile(profile_name) then
    if opts.on_done then opts.on_done(false) end
    return false
  end
  local choices = {
    { id = "restart", label = "Restart", key = "y", hl = "AVimBadgeActive" },
    { id = "keep", label = "Later", key = "n", hl = "AVimMuted" },
  }
  local function handle(choice)
    local restarted = false
    if choice and choice.id == "restart" then
      restarted = M.restart_profile(profile_name)
    end
    if opts.on_done then
      opts.on_done(restarted)
    end
  end
  require("avim.ui.dialogs").confirm({
    title = ("Restart %s"):format(profile_name),
    message = "Config saved — apply changes now?",
    choices = choices,
  }, handle)
  return true
end

---Restart the most recently focused running Agent matching profile_name in its own layout/window.
---@param profile_name string
---@return boolean
function M.restart_profile(profile_name)
  for _, item in ipairs(agent.running()) do
    if item.profile == profile_name and vim.api.nvim_buf_is_valid(item.bufnr) then
      return agent.restart_buf(item.bufnr) ~= nil
    end
  end
  vim.notify(("aVim: no running '%s' agent to restart"):format(profile_name), vim.log.levels.INFO)
  return false
end

---Open a discovered Agent config entry in a native buffer with lightweight JSON/JSONC BufWritePre
---validation (leaving disk writing to Neovim's native `:write`) and a closed-loop restart helper.
---@param entry AVimAgentConfigEntry
function M.open_entry(entry)
  local parent = vim.fs.dirname(entry.path)
  if parent and vim.fn.isdirectory(parent) == 0 then
    vim.fn.mkdir(parent, "p")
  end
  local buf = fs.open_file(entry.path)

  local mapped_restart = false
  if not keymaps.has_keymap("n", "<leader>aR", buf) then
    vim.keymap.set("n", "<leader>aR", function()
      M.restart_profile(entry.profile)
    end, { buffer = buf, desc = "Agent Config: restart " .. entry.profile .. " agent" })
    mapped_restart = true
  end
  local restart_hint = mapped_restart
      and ("press <leader>aR inside this buffer to restart " .. entry.profile)
    or ("open :AVimAgents and press R to restart " .. entry.profile)

  local is_json = entry.path:lower():match("%.jsonc?$") ~= nil
  local group = vim.api.nvim_create_augroup("avim_agent_config_save_" .. buf, { clear = true })

  if is_json then
    vim.api.nvim_create_autocmd("BufWritePre", {
      group = group,
      buffer = buf,
      callback = function()
        local valid, err = M.validate_json_buffer(buf)
        if not valid then
          if vim.v.cmdbang == 1 then
            vim.notify(
              ("aVim config: force-writing %s despite JSON validation warning: %s"):format(entry.label, tostring(err)),
              vim.log.levels.WARN
            )
          else
            error(("aVim config: write blocked — invalid JSON in %s: %s (use :w! to force write)"):format(
              entry.label,
              tostring(err)
            ), 0)
          end
        end
      end,
    })
  end

  vim.api.nvim_create_autocmd("BufWritePost", {
    group = group,
    buffer = buf,
    callback = function(ev)
      local target = (ev.file and ev.file ~= "") and vim.fn.fnamemodify(ev.file, ":p") or vim.api.nvim_buf_get_name(buf)
      local buf_path = vim.fn.fnamemodify(vim.api.nvim_buf_get_name(buf), ":p")
      if platform.path_key(target) == platform.path_key(buf_path) then
        vim.b[buf].avim_config_saved = true
        vim.notify(("aVim config: saved %s (%s)"):format(entry.label, restart_hint), vim.log.levels.INFO)
      else
        vim.notify(("aVim config: wrote copy to %s"):format(vim.fs.basename(target)), vim.log.levels.INFO)
      end
    end,
  })

  vim.api.nvim_create_autocmd("BufUnload", {
    group = group,
    buffer = buf,
    callback = function()
      if type(vim.v.exiting) == "number" or not vim.b[buf].avim_config_saved then
        return
      end
      vim.b[buf].avim_config_saved = false
      if #vim.api.nvim_list_uis() > 0 then
        vim.schedule(function()
          if type(vim.v.exiting) == "number" then
            return
          end
          M.prompt_restart_if_running(entry.profile)
        end)
      end
    end,
    desc = "Offer to restart matching running Agent when closing a saved config buffer",
  })

  vim.api.nvim_create_autocmd("BufWipeout", {
    group = group,
    buffer = buf,
    once = true,
    callback = function()
      pcall(vim.api.nvim_del_augroup_by_id, group)
    end,
    desc = "Clean up buffer-scoped config augroup on wipeout",
  })
end

---Interactive picker to browse and edit CLI Agent configuration files.
---@param filter_profile? string
function M.pick(filter_profile)
  local all = M.discover()
  local items = {}
  for _, c in ipairs(all) do
    if not filter_profile or filter_profile == "" or c.profile == filter_profile then
      items[#items + 1] = c
    end
  end
  table.sort(items, function(a, b)
    if a.exists ~= b.exists then
      return a.exists
    end
    if a.scope ~= b.scope then
      return a.scope == "project"
    end
    return a.label < b.label
  end)

  if #items == 0 then
    vim.notify("aVim: no matching agent configs for profile '" .. tostring(filter_profile) .. "'", vim.log.levels.WARN)
    return
  end

  vim.ui.select(items, {
    prompt = "Open CLI Agent Config:",
    format_item = function(c)
      local mark = c.exists and "[found]" or "[new]  "
      return ("%s [%s] %-28s  %s"):format(mark, c.scope, c.label, c.path)
    end,
  }, function(choice)
    if choice then
      M.open_entry(choice)
    end
  end)
end

function M.setup()
  vim.api.nvim_create_user_command("AVimAgentConfig", function(cmd_opts)
    M.pick(cmd_opts.args ~= "" and cmd_opts.args or nil)
  end, {
    nargs = "?",
    complete = function()
      return agent.profiles()
    end,
    desc = "Browse and edit native CLI Agent config files",
  })

  local actions = require("avim.core.actions")
  actions.register({
    group = "Settings",
    module = "agent_config",
    key = ":AVimAgentConfig",
    desc = "CLI configs",
    label = "Edit CLI Agent config file (<leader>aR restarts)",
    cmd = "AVimAgentConfig",
  })
end

return M

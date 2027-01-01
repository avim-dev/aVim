-- Global CLI Agent Role Context for aVim (`main`, `worker`, `helper`, `auditor`, `none`).
-- Declarative `lua/user/config.lua` (`agent_powers`) is always the baseline; `roles.json`
-- under `stdpath("state")/avim/roles.json` stores ONLY explicit UI overrides so startup
-- never clobbers declarative user config. Exports standardized `AVIM_ROLES_FILE` and
-- `AVIM_ROLE_*` env vars via `agent-buffer.set_env(..., { merge = true })`.

local fs = require("avim.core.fs")
local platform = require("avim.core.platform")

local M = {}

M.VALID_ROLES = { "main", "worker", "helper", "auditor", "wiki" }

local ROLE_SHORT = {
  main = "Main",
  worker = "Worker",
  helper = "Helper",
  auditor = "Auditor",
  wiki = "Wiki",
}

local DEFAULT_ROLE_NOTES = {
  main = "Plan & lead",
  worker = "Execute & code",
  helper = "Search & assist",
  auditor = "Review & guard",
  wiki = "Wiki vault & sync",
}

-- Only stores explicit user UI decisions (string id, false = explicitly cleared, nil = inherit baseline).
local cached = nil
local cached_explicit_prefs = nil

local function roles_file()
  return platform.state_dir() .. "/roles.json"
end

local function roles_file_readonly()
  return platform.state_dir_path() .. "/roles.json"
end

local function get_runnable()
  local ok_ag, ag = pcall(require, "avim.agent")
  if ok_ag and type(ag.runnable_profiles) == "function" then
    local list, def = ag.runnable_profiles()
    return list or {}, def
  end
  return {}, nil
end

local function list_contains(list, target)
  for _, v in ipairs(list or {}) do
    if v == target then
      return true
    end
  end
  return false
end

local function sanitize_explicit(val)
  if val == false then
    return false
  end
  if type(val) == "string" and val ~= "" then
    return val
  end
  return nil
end

---Read declarative baseline from `vim.g.avim_plugin_opts["agent-powers"]` and loaded `agent-powers.configure()`.
---@return table
local function baseline_ap_opts()
  local decl = type(vim.g.avim_plugin_opts) == "table"
    and type(vim.g.avim_plugin_opts["agent-powers"]) == "table"
    and vim.g.avim_plugin_opts["agent-powers"]
    or {}
  local ap = package.loaded["agent-powers"]
  local live = (type(ap) == "table" and type(ap.configure) == "function") and ap.configure() or {}
  local function pick(key, fallback)
    if decl[key] ~= nil then
      return decl[key]
    end
    if live[key] ~= nil then
      return live[key]
    end
    return fallback
  end
  local base_notes = vim.deepcopy(DEFAULT_ROLE_NOTES)
  for _, src in ipairs({ live.role_notes, decl.role_notes }) do
    if type(src) == "table" then
      for k, v in pairs(src) do
        if k ~= "main" and type(v) == "string" and vim.trim(v) ~= "" then
          base_notes[k] = vim.trim(v)
        end
      end
    end
  end
  local base_wm = {}
  for _, src in ipairs({ live.workflow_modes, decl.workflow_modes }) do
    if type(src) == "table" then
      for k, v in pairs(src) do
        if v == "simple" or v == "preset" then
          base_wm[k] = v
        end
      end
    end
  end
  local base_lk = { doer = nil, watcher = nil, policy = "auto" }
  for _, src in ipairs({ live.latchkey, decl.latchkey }) do
    if type(src) == "table" then
      if type(src.doer) == "string" and src.doer ~= "" then
        base_lk.doer = src.doer
      end
      if type(src.watcher) == "string" and src.watcher ~= "" then
        base_lk.watcher = src.watcher
      end
      if src.policy == "auto" or src.policy == "allow_all" or src.policy == "conservative" then
        base_lk.policy = src.policy
      end
    end
  end
  return {
    default_workflow = type(pick("default_workflow", "sdd")) == "string" and pick("default_workflow", "sdd") or "sdd",
    mode = pick("mode", "preset") == "simple" and "simple" or "preset",
    profile = type(pick("profile", "collaborative")) == "string" and pick("profile", "collaborative") or "collaborative",
    workflow_modes = base_wm,
    role_notes = base_notes,
    roles = type(decl.roles) == "table" and decl.roles or {},
    latchkey = base_lk,
  }
end

local function load_persisted()
  if cached ~= nil then
    return cached
  end
  cached_explicit_prefs = {
    default_workflow = nil,
    mode = nil,
    profile = nil,
    audit_storage = nil,
    workflow_modes = {},
    role_notes = {},
    latchkey = { doer = nil, watcher = nil, policy = nil },
  }
  local path = roles_file_readonly()
  if vim.fn.filereadable(path) ~= 1 then
    cached = { main = nil, worker = nil, helper = nil, auditor = nil, wiki = nil }
    return cached
  end
  local ok_r, lines = pcall(vim.fn.readfile, path)
  if not ok_r or type(lines) ~= "table" or #lines == 0 then
    cached = { main = nil, worker = nil, helper = nil, auditor = nil, wiki = nil }
    return cached
  end
  local ok_d, decoded = pcall(vim.json.decode, table.concat(lines, "\n"))
  if not ok_d or type(decoded) ~= "table" then
    cached = { main = nil, worker = nil, helper = nil, auditor = nil, wiki = nil }
    return cached
  end

  local ep = type(decoded.explicit_prefs) == "table" and decoded.explicit_prefs or nil
  if ep then
    if type(ep.default_workflow) == "string" and ep.default_workflow ~= "" then
      cached_explicit_prefs.default_workflow = ep.default_workflow
    end
    if ep.mode == "simple" or ep.mode == "preset" then
      cached_explicit_prefs.mode = ep.mode
    end
    if type(ep.profile) == "string" and ep.profile ~= "" then
      cached_explicit_prefs.profile = ep.profile
    end
    if ep.audit_storage == "state" or ep.audit_storage == "project" then
      cached_explicit_prefs.audit_storage = ep.audit_storage
    end
    if type(ep.workflow_modes) == "table" then
      for k, v in pairs(ep.workflow_modes) do
        if v == "simple" or v == "preset" then
          cached_explicit_prefs.workflow_modes[k] = v
        end
      end
    end
    if type(ep.role_notes) == "table" then
      for k, v in pairs(ep.role_notes) do
        if k ~= "main" and type(v) == "string" and vim.trim(v) ~= "" then
          cached_explicit_prefs.role_notes[k] = vim.trim(v)
        end
      end
    end
    if type(ep.latchkey) == "table" then
      cached_explicit_prefs.latchkey.doer = sanitize_explicit(ep.latchkey.doer)
      cached_explicit_prefs.latchkey.watcher = sanitize_explicit(ep.latchkey.watcher)
      if ep.latchkey.policy == "auto" or ep.latchkey.policy == "allow_all" or ep.latchkey.policy == "conservative" then
        cached_explicit_prefs.latchkey.policy = ep.latchkey.policy
      end
    end
  end

  local ex = type(decoded.explicit_roles) == "table" and decoded.explicit_roles or {}
  cached = {
    main = sanitize_explicit(ex.main),
    worker = sanitize_explicit(ex.worker),
    helper = sanitize_explicit(ex.helper),
    auditor = sanitize_explicit(ex.auditor),
    wiki = sanitize_explicit(ex.wiki),
  }
  return cached
end

---Reset in-memory cache (for tests or state-dir switching).
function M._reset_for_test()
  cached = nil
  cached_explicit_prefs = nil
end

---Resolve the effective standardized Role Context snapshot across currently runnable CLIs.
---Precedence: explicit UI override (roles.json) > declarative `lua/user/config.lua` > built-in defaults.
---@return { version: integer, main: string|nil, main_auto: boolean, default_workflow: string, mode: string, profile: string, workflow_modes: table, role_notes: table, roles: table<string, string|nil>, explicit_roles: table<string, string|boolean|nil>, explicit_prefs: table, agents: table[] }
function M.snapshot()
  local stored = load_persisted()
  local ep = cached_explicit_prefs or { workflow_modes = {}, role_notes = {} }
  local base = baseline_ap_opts()
  local cfg_roles = base.roles
  local runnable, default_prof = get_runnable()

  local main = (type(stored.main) == "string" and stored.main)
    or (stored.main ~= false and type(cfg_roles.main) == "string" and cfg_roles.main ~= "" and cfg_roles.main or nil)
  local main_auto = false
  if not main or (#runnable > 0 and not list_contains(runnable, main)) then
    if default_prof and list_contains(runnable, default_prof) then
      main = default_prof
    elseif list_contains(runnable, "claude") then
      main = "claude"
    elseif #runnable > 0 then
      main = runnable[1]
    else
      main = default_prof
    end
    main_auto = main ~= nil
  end

  local function resolve_opt(role_key)
    local v = stored[role_key]
    if v == false then
      return nil
    end
    if v == nil and type(cfg_roles[role_key]) == "string" and cfg_roles[role_key] ~= "" then
      v = cfg_roles[role_key]
    end
    if type(v) == "string" and v ~= "" and (#runnable == 0 or list_contains(runnable, v)) then
      return v
    end
    return nil
  end

  local roles_map = {
    main = main,
    worker = resolve_opt("worker"),
    helper = resolve_opt("helper"),
    auditor = resolve_opt("auditor"),
    wiki = resolve_opt("wiki"),
  }

  local agents = {}
  local seen = {}
  local function push_agent(id)
    if not id or seen[id] then
      return
    end
    seen[id] = true
    local rlist = {}
    for _, rk in ipairs(M.VALID_ROLES) do
      if roles_map[rk] == id then
        rlist[#rlist + 1] = rk
      end
    end
    agents[#agents + 1] = {
      id = id,
      role = rlist[1] or "none",
      roles = rlist,
    }
  end

  for _, id in ipairs(runnable) do
    push_agent(id)
  end
  for _, rk in ipairs(M.VALID_ROLES) do
    push_agent(roles_map[rk])
  end

  local effective_notes = vim.deepcopy(base.role_notes)
  for k, v in pairs(ep.role_notes or {}) do
    if k ~= "main" and type(v) == "string" and v ~= "" then
      effective_notes[k] = v
    end
  end

  local effective_wm = vim.deepcopy(base.workflow_modes)
  if ep.mode ~= nil then
    effective_wm = {}
  end
  for k, v in pairs(ep.workflow_modes or {}) do
    if v == "simple" or v == "preset" then
      effective_wm[k] = v
    end
  end

  local ep_lk = type(ep.latchkey) == "table" and ep.latchkey or {}
  local base_lk = type(base.latchkey) == "table" and base.latchkey or { policy = "auto" }
  local function resolve_lk_role(k)
    local v = ep_lk[k]
    if v == false then
      return nil
    end
    if v == nil and type(base_lk[k]) == "string" and base_lk[k] ~= "" then
      v = base_lk[k]
    end
    if type(v) == "string" and v ~= "" and (#runnable == 0 or list_contains(runnable, v)) then
      return v
    end
    return nil
  end
  local effective_lk = {
    doer = resolve_lk_role("doer"),
    watcher = resolve_lk_role("watcher"),
    policy = ep_lk.policy or base_lk.policy or "auto",
  }

  return {
    version = 1,
    main = main,
    main_auto = main_auto,
    default_workflow = ep.default_workflow or base.default_workflow,
    mode = ep.mode or base.mode,
    profile = ep.profile or base.profile,
    workflow_modes = effective_wm,
    role_notes = effective_notes,
    roles = roles_map,
    latchkey = effective_lk,
    explicit_roles = vim.deepcopy(stored),
    explicit_prefs = vim.deepcopy(ep),
    agents = agents,
  }
end

---Return the list of global role names assigned to CLI profile `id` (e.g. `{"main"}` or `{"worker", "auditor"}`).
---@param id string
---@param snap? table optional precomputed snapshot to reuse across list rendering
---@return string[] roles, boolean main_is_auto
function M.roles_for(id, snap)
  snap = snap or M.snapshot()
  local out = {}
  for _, rk in ipairs(M.VALID_ROLES) do
    if snap.roles[rk] == id then
      out[#out + 1] = rk
    end
  end
  return out, (snap.main == id and snap.main_auto == true)
end

---Return a compact Title-Case badge string for Agent Dock display (e.g. `"Main"` or `"Worker/Auditor"`).
---@param id string
---@param snap? table optional precomputed snapshot to reuse across list rendering
---@return string|nil badge, boolean is_main
function M.badge_for(id, snap)
  local list, is_auto = M.roles_for(id, snap)
  if #list == 0 then
    return nil, false
  end
  local parts = {}
  local is_main = false
  for _, r in ipairs(list) do
    if r == "main" then
      is_main = true
      parts[#parts + 1] = is_auto and "Main*" or "Main"
    else
      parts[#parts + 1] = ROLE_SHORT[r] or (r:sub(1, 1):upper() .. r:sub(2))
    end
  end
  return table.concat(parts, "/"), is_main
end

---Write standardized `roles.json` (only when `opts.persist == true`) and merge Role Context env vars
---into `agent-buffer.set_env(..., { merge = true })`. Mirrors explicit overrides into
---`agent-powers.configure()` unless `opts.sync_ap == false` (used when Presets UI already updated it).
---@param opts? { persist?: boolean, sync_ap?: boolean }
---@return table snapshot
function M.sync_runtime(opts)
  opts = opts or {}
  local snap = M.snapshot()
  local ep = snap.explicit_prefs or {}
  local path = opts.persist == true and roles_file() or roles_file_readonly()

  if opts.persist == true then
    local ok_enc, encoded = pcall(vim.json.encode, snap)
    if ok_enc and encoded then
      pcall(fs.write_file_atomic, path, { encoded })
    end
  end

  local lk = type(snap.latchkey) == "table" and snap.latchkey or {}
  local env = {
    AVIM_ROOT = platform.config_root(),
    AVIM_USER_WORKFLOWS_DIR = platform.user_dir() .. "/workflows",
    AVIM_ROLES_FILE = path,
    AVIM_WORKFLOW_MODE = snap.mode,
    AVIM_PROFILE = snap.profile,
    AVIM_ROLE_MAIN = snap.roles.main or vim.NIL,
    AVIM_ROLE_WORKER = snap.roles.worker or vim.NIL,
    AVIM_ROLE_HELPER = snap.roles.helper or vim.NIL,
    AVIM_ROLE_AUDITOR = snap.roles.auditor or vim.NIL,
    AVIM_ROLE_WIKI = snap.roles.wiki or vim.NIL,
    AVIM_LATCHKEY_DOER = lk.doer or vim.NIL,
    AVIM_LATCHKEY_WATCHER = lk.watcher or vim.NIL,
    AVIM_LATCHKEY_POLICY = lk.policy or "auto",
  }

  local ab = package.loaded["agent-buffer"]
  if type(ab) == "table" then
    if type(ab.set_env) == "function" then
      pcall(ab.set_env, env, { merge = true })
    end
    if type(snap.roles.main) == "string" and snap.roles.main ~= "" and type(ab.set_default_profile) == "function" then
      pcall(ab.set_default_profile, snap.roles.main)
    end
  end

  if opts.sync_ap ~= false then
    local ap = package.loaded["agent-powers"]
    if type(ap) == "table" and type(ap.configure) == "function" then
      local patch = {
        roles = {
          main = snap.roles.main or vim.NIL,
          worker = snap.roles.worker or vim.NIL,
          helper = snap.roles.helper or vim.NIL,
          auditor = snap.roles.auditor or vim.NIL,
          wiki = snap.roles.wiki or vim.NIL,
        },
      }
      if ep.default_workflow ~= nil then
        patch.default_workflow = ep.default_workflow
      end
      if ep.mode ~= nil then
        patch.mode = ep.mode
        patch.workflow_modes = {
          sdd = (ep.workflow_modes and ep.workflow_modes.sdd) or vim.NIL,
          audit = (ep.workflow_modes and ep.workflow_modes.audit) or vim.NIL,
        }
      elseif type(ep.workflow_modes) == "table" and next(ep.workflow_modes) ~= nil then
        patch.workflow_modes = vim.deepcopy(ep.workflow_modes)
      end
      if ep.profile ~= nil then
        patch.profile = ep.profile
      end
      if ep.audit_storage ~= nil then
        patch.audit_storage = ep.audit_storage
      end
      if type(ep.role_notes) == "table" and next(ep.role_notes) ~= nil then
        patch.role_notes = vim.deepcopy(ep.role_notes)
      end
      patch.latchkey = {
        doer = lk.doer or vim.NIL,
        watcher = lk.watcher or vim.NIL,
        policy = lk.policy or "auto",
      }
      pcall(ap.configure, patch)
    end
  end

  local dock = package.loaded["avim.ui.agent_dock"]
  if type(dock) == "table" and type(dock.refresh_all) == "function" then
    vim.schedule(dock.refresh_all)
  end
  local wdock = package.loaded["avim.ui.workflow_dock"]
  if type(wdock) == "table" and type(wdock.refresh_all) == "function" then
    vim.schedule(wdock.refresh_all)
  end

  return snap
end

---Set and persist a Latchkey setting (`doer` | `watcher` | `policy`).
---Pass `nil` or `""` for `doer` / `watcher` to fall back to `roles.main` / `roles.helper`.
---@param key "doer"|"watcher"|"policy"
---@param val string|nil
---@return table snapshot
function M.set_latchkey(key, val)
  load_persisted()
  cached_explicit_prefs.latchkey = cached_explicit_prefs.latchkey or { doer = nil, watcher = nil, policy = nil }
  if key == "policy" then
    if val == "auto" or val == "allow_all" or val == "conservative" then
      cached_explicit_prefs.latchkey.policy = val
    end
  elseif key == "doer" or key == "watcher" then
    cached_explicit_prefs.latchkey[key] = (type(val) == "string" and val ~= "") and val or false
  end
  return M.sync_runtime({ persist = true })
end

---Set and persist `audit_storage` (`"state"` | `"project"`).
---@param storage "state"|"project"
---@return table snapshot
function M.set_audit_storage(storage)
  load_persisted()
  if storage == "state" or storage == "project" then
    cached_explicit_prefs.audit_storage = storage
  end
  return M.sync_runtime({ persist = true })
end

---Set default workflow id (e.g. `"sdd"` | `"audit"` | `"wiki"` or a User Workflow name).
---@param wf string
---@return table snapshot
function M.set_default_workflow(wf)
  load_persisted()
  if type(wf) == "string" and wf ~= "" then
    cached_explicit_prefs.default_workflow = wf
  end
  return M.sync_runtime({ persist = true })
end

---Set or clear (`nil` / `""` -> Auto) a specific team role (`main` | `worker` | `helper` | `auditor` | `wiki`).
---@param role_key string
---@param cli_id string|nil
---@return table snapshot
function M.set_role(role_key, cli_id)
  if role_key == "main" then
    if type(cli_id) == "string" and cli_id ~= "" then
      return M.set_main(cli_id)
    end
    local stored = load_persisted()
    stored.main = nil
    return M.sync_runtime({ persist = true })
  end
  if role_key == "worker" or role_key == "helper" or role_key == "auditor" or role_key == "wiki" then
    local stored = load_persisted()
    stored[role_key] = (type(cli_id) == "string" and cli_id ~= "") and cli_id or false
    return M.sync_runtime({ persist = true })
  end
  return M.sync_runtime({ persist = false })
end

---Set default workflow execution mode (`"simple"` | `"preset"`).
---@param mode "simple"|"preset"
---@return table snapshot
function M.set_mode(mode)
  load_persisted()
  if mode == "simple" or mode == "preset" then
    cached_explicit_prefs.mode = mode
    cached_explicit_prefs.workflow_modes = {}
  end
  return M.sync_runtime({ persist = true })
end

---Toggle default workflow execution mode between `"preset"` (team roles) and `"simple"` (single Agent).
---@return "simple"|"preset"
function M.toggle_mode()
  local cur_mode = M.snapshot().mode
  local next_m = cur_mode == "preset" and "simple" or "preset"
  cached_explicit_prefs.mode = next_m
  cached_explicit_prefs.workflow_modes = {}
  M.sync_runtime({ persist = true })
  return next_m
end

---Set active Profile preset (`"solo"` | `"collaborative"` | `"audit_focused"`).
---@param name string
---@return table snapshot
function M.set_profile(name)
  load_persisted()
  if type(name) == "string" and name ~= "" then
    cached_explicit_prefs.profile = name
  end
  return M.sync_runtime({ persist = true })
end

---Set execution mode (`"simple"` | `"preset"`) for one specific workflow (`sdd` | `audit`).
---@param wf string
---@param mode "simple"|"preset"
---@return table snapshot
function M.set_workflow_mode(wf, mode)
  load_persisted()
  if type(wf) == "string" and (mode == "simple" or mode == "preset") then
    cached_explicit_prefs.workflow_modes[wf] = mode
  end
  return M.sync_runtime({ persist = true })
end

---Bridge callback passed to `agent-powers.presets_panel({ on_change = ... })` so edits in the
---Presets UI persist immediately to `roles.json` and refresh `agent-buffer` env + Agent Dock
---without double-writing back into `agent-powers.configure()`.
---@param kind string
---@param key string
---@param val any
function M.apply_preset_change(kind, key, val)
  local stored = load_persisted()
  if kind == "workflow" and type(val) == "string" and val ~= "" then
    cached_explicit_prefs.default_workflow = val
    M.sync_runtime({ persist = true, sync_ap = false })
  elseif kind == "mode" then
    if val == "simple" or val == "preset" then
      cached_explicit_prefs.mode = val
      cached_explicit_prefs.workflow_modes = {}
    end
    M.sync_runtime({ persist = true, sync_ap = false })
  elseif kind == "profile" then
    if type(val) == "string" and val ~= "" then
      cached_explicit_prefs.profile = val
    end
    M.sync_runtime({ persist = true, sync_ap = false })
  elseif kind == "workflow_mode" then
    if type(key) == "string" and (val == "simple" or val == "preset") then
      cached_explicit_prefs.workflow_modes[key] = val
    end
    M.sync_runtime({ persist = true, sync_ap = false })
  elseif kind == "role_note" and key ~= "main" and type(val) == "string" and vim.trim(val) ~= "" then
    cached_explicit_prefs.role_notes[key] = vim.trim(val)
    M.sync_runtime({ persist = true, sync_ap = false })
  elseif kind == "latchkey_policy" then
    cached_explicit_prefs.latchkey = cached_explicit_prefs.latchkey or { doer = nil, watcher = nil, policy = nil }
    if val == "auto" or val == "allow_all" or val == "conservative" then
      cached_explicit_prefs.latchkey.policy = val
    end
    M.sync_runtime({ persist = true, sync_ap = false })
  elseif kind == "latchkey_role" and (key == "doer" or key == "watcher") then
    cached_explicit_prefs.latchkey = cached_explicit_prefs.latchkey or { doer = nil, watcher = nil, policy = nil }
    cached_explicit_prefs.latchkey[key] = (type(val) == "string" and val ~= "") and val or false
    M.sync_runtime({ persist = true, sync_ap = false })
  elseif kind == "role" then
    if key == "main" then
      if type(val) == "string" and val ~= "" then
        stored.main = val
        local ab = package.loaded["agent-buffer"]
        if type(ab) == "table" and type(ab.set_default_profile) == "function" then
          pcall(ab.set_default_profile, val)
        end
      else
        stored.main = nil
      end
      M.sync_runtime({ persist = true, sync_ap = false })
    elseif key == "worker" or key == "helper" or key == "auditor" or key == "wiki" then
      stored[key] = (type(val) == "string" and val ~= "") and val or false
      M.sync_runtime({ persist = true, sync_ap = false })
    end
  end
end

---Assign `id` as the sole `main` Agent (automatically replaces any previous `main`)
---using agent-buffer's public `set_default_profile()` API.
---@param id string
---@return table snapshot
function M.set_main(id)
  local stored = load_persisted()
  stored.main = id
  local ok_ab, ab = pcall(require, "agent-buffer")
  if ok_ab and type(ab) == "table" and type(ab.set_default_profile) == "function" then
    pcall(ab.set_default_profile, id)
  end
  return M.sync_runtime({ persist = true })
end

---Assign or toggle a global role (`main` | `worker` | `helper` | `auditor` | `none`) for CLI `id`.
---Handles toggling off both persisted roles and roles inherited from `lua/user/config.lua`.
---@param id string
---@param role "main"|"worker"|"helper"|"auditor"|"none"
---@return table snapshot
function M.assign(id, role)
  local stored = load_persisted()
  local snap = M.snapshot()
  if role == "main" then
    return M.set_main(id)
  elseif role == "none" then
    for _, rk in ipairs({ "worker", "helper", "auditor", "wiki" }) do
      if snap.roles[rk] == id or stored[rk] == id then
        stored[rk] = false
      end
    end
    return M.sync_runtime({ persist = true })
  elseif role == "worker" or role == "helper" or role == "auditor" or role == "wiki" then
    if snap.roles[role] == id then
      stored[role] = false
    else
      stored[role] = id
    end
    return M.sync_runtime({ persist = true })
  end
  return M.sync_runtime({ persist = false })
end

return M

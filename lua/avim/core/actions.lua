-- Single Action Registry for aVim.
-- Modules and core plugin specs register commands, keymaps, groups, and conditions once;
-- the searchable aVim Menu (`avim.ui.help`), `which-key` groups, and documentation checks
-- consume this registry directly as the single source of truth.

local keymaps = require("avim.core.keymaps")

local M = {}

local GROUP_ORDER = {
  Agent = 1,
  Workflow = 2,
  Review = 3,
  Diagnostics = 4,
  ["Test & UAT"] = 5,
  Debug = 6,
  Settings = 7,
  Project = 8,
  ["Editor & System"] = 9,
}

local LEADER_GROUPS = {
  { "<leader>a", group = "Agent", mode = { "n", "x" } },
  { "<leader>av", group = "Split right" },
  { "<leader>as", group = "Split below" },
  { "<leader>at", group = "New tab" },
  { "<leader>af", group = "Send file" },
  { "<leader>am", group = "Send visual", mode = { "n", "x" } },
  { "<leader>l", group = "Layout" },
  { "<leader>p", group = "Workflow" },
  { "<leader>f", group = "Files" },
  { "<leader>s", group = "Search" },
  { "<leader>b", group = "Buffer" },
  { "<leader>w", group = "Window" },
  { "<leader><tab>", group = "Tabs" },
  { "<leader>u", group = "UI" },
  { "<leader>ul", group = "Loong" },
  { "<leader>ulo", group = "模式" },
  { "<leader>ulc", group = "組件" },
  { "<leader>ula", group = "配色" },
  { "<leader>ulw", group = "邊線" },
  { "<leader>ulb", group = "邊框" },
  { "<leader>ulm", group = "明暗" },
  { "<leader>ulf", group = "動畫" },
  { "<leader>g", group = "Git" },
  { "<leader>t", group = "Test" },
  { "<leader>d", group = "Diagnostics" },
  { "<leader>q", group = "Quit" },
}

local registry = {}
local index_by_id = {}
local seq = 0

---Query whether an aVim product module is enabled (defaults true if `avim` is not yet loaded).
---@param name string
---@return boolean
function M.mod_enabled(name)
  local ok, avim = pcall(require, "avim")
  if not ok or type(avim.is_enabled) ~= "function" then
    return true
  end
  return avim.is_enabled(name)
end

local function sort_actions(items)
  table.sort(items, function(a, b)
    local ga = GROUP_ORDER[a.group] or 99
    local gb = GROUP_ORDER[b.group] or 99
    if ga ~= gb then
      return ga < gb
    end
    return (a._order or 0) < (b._order or 0)
  end)
  return items
end

---Check whether an optional/core plugin is installed, configured via an enabled Extra, or loaded.
---@param mod_name string
---@param avim_mod_name? string
---@param extra_name? string
---@return boolean
function M.plugin_available(mod_name, avim_mod_name, extra_name)
  if avim_mod_name and not M.mod_enabled(avim_mod_name) then
    return false
  end
  if extra_name then
    local ok_av, avim = pcall(require, "avim")
    if ok_av and type(avim.is_extra_enabled) == "function" and avim.is_extra_enabled(extra_name) then
      return true
    end
  end
  if package.loaded[mod_name] ~= nil then
    return true
  end
  local lazy_cfg = package.loaded["lazy.core.config"]
  if type(lazy_cfg) == "table" and type(lazy_cfg.plugins) == "table" then
    for pname, pspec in pairs(lazy_cfg.plugins) do
      if type(pspec) == "table" and pspec.enabled ~= false then
        if pname == mod_name or pname == ("nvim-" .. mod_name) or pname == (mod_name .. ".nvim") then
          return true
        end
      end
    end
  end
  return #vim.api.nvim_get_runtime_file("lua/" .. mod_name .. "/init.lua", false) > 0
end

---Register (or update by id) a discoverable action for the aVim Command Center.
---@param entry { id?: string, group: string, key: string, label: string, desc?: string, cmd: string|function, module?: string, when?: fun(): boolean }
function M.register(entry)
  if type(entry) ~= "table" or not entry.group or not entry.key or not entry.label then
    return
  end
  local id = entry.id or (entry.group .. "::" .. entry.key)
  entry.id = id
  entry.desc = entry.desc or entry.label
  local existing_idx = index_by_id[id]
  if existing_idx then
    local prev = registry[existing_idx]
    entry._order = prev._order
    registry[existing_idx] = entry
    return
  end
  seq = seq + 1
  entry._order = seq
  registry[#registry + 1] = entry
  index_by_id[id] = #registry
end

---Register a list of actions in order.
---@param entries table[]
function M.register_many(entries)
  for _, e in ipairs(entries or {}) do
    M.register(e)
  end
end

---Bind a default keymap (respecting user overrides) AND register the action in one place.
---@param mode string|string[]
---@param lhs string
---@param rhs string|function
---@param opts { desc?: string, group: string, key?: string, label?: string, cmd?: string|function, module?: string, when?: fun(): boolean, id?: string, remap?: boolean, silent?: boolean, replace_builtin_desc?: string }
function M.map(mode, lhs, rhs, opts)
  opts = opts or {}
  local map_opts = {
    desc = opts.desc or opts.label,
    remap = opts.remap,
    silent = opts.silent,
    replace_builtin_desc = opts.replace_builtin_desc,
  }
  keymaps.map_default(mode, lhs, rhs, map_opts)
  M.register({
    id = opts.id,
    group = opts.group,
    key = opts.key or lhs,
    label = opts.label or opts.desc or lhs,
    desc = opts.desc or opts.label or lhs,
    cmd = opts.cmd or rhs,
    module = opts.module,
    when = opts.when,
  })
end

---Return canonical leader prefix groups for discoverability plugins (e.g. which-key.nvim).
---@return table[]
function M.which_key_spec()
  return vim.deepcopy(LEADER_GROUPS)
end

---Return ALL registered actions in canonical order regardless of current `when()` visibility.
---@return table[]
function M.all()
  local copy = {}
  for _, item in ipairs(registry) do
    copy[#copy + 1] = item
  end
  return sort_actions(copy)
end

---Return currently active actions sorted by canonical group order and registration sequence.
---@return table[]
function M.list()
  local active = {}
  for _, item in ipairs(registry) do
    local ok_mod = (not item.module) or M.mod_enabled(item.module)
    local ok_when = true
    if ok_mod and type(item.when) == "function" then
      local ok_call, res = pcall(item.when)
      ok_when = ok_call and res == true
    end
    if ok_mod and ok_when then
      active[#active + 1] = item
    end
  end
  return sort_actions(active)
end

return M

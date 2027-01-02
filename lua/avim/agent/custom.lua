-- Lightweight persisted registry for user-added custom CLI Agents (`stdpath("state")/avim/agents.json`).
-- Complements built-in agent-buffer profiles and declarative `lua/user/config.lua` without touching core files.

local fs = require("avim.core.fs")
local platform = require("avim.core.platform")

local M = {}

local function store_file_readonly()
  return platform.state_dir_path() .. "/agents.json"
end

local function store_file()
  return platform.state_dir() .. "/agents.json"
end

local function sanitize_id(raw)
  local base = vim.fs.basename(tostring(raw or "")):lower()
  base = base:gsub("%.exe$", ""):gsub("%.cmd$", ""):gsub("%.bat$", ""):gsub("%.com$", "")
  base = base:gsub("[^%w_%-]", "-")
  base = base:gsub("%-+", "-"):gsub("^%-+", ""):gsub("%-+$", "")
  return base
end

---Read persisted custom CLI entries (strictly read-only, never creates state dirs).
---@return { id: string, name: string, cmd: string[] }[]
function M.list()
  local file = store_file_readonly()
  if vim.fn.filereadable(file) ~= 1 then
    return {}
  end
  local ok_r, lines = pcall(vim.fn.readfile, file)
  if not ok_r or type(lines) ~= "table" or #lines == 0 then
    return {}
  end
  local ok_d, decoded = pcall(vim.json.decode, table.concat(lines, "\n"))
  if not ok_d or type(decoded) ~= "table" then
    return {}
  end
  local out = {}
  local seen = {}
  for _, item in ipairs(decoded) do
    if type(item) == "table" and type(item.id) == "string" and item.id ~= ""
      and type(item.cmd) == "table" and type(item.cmd[1]) == "string" and item.cmd[1] ~= ""
      and not seen[item.id]
    then
      seen[item.id] = true
      out[#out + 1] = {
        id = item.id,
        name = (type(item.name) == "string" and item.name ~= "") and item.name or item.id,
        cmd = item.cmd,
      }
    end
  end
  return out
end

local function save_list(items)
  local ok_enc, encoded = pcall(vim.json.encode, items)
  if not ok_enc then
    return false
  end
  return fs.write_file_atomic(store_file(), { encoded })
end

---Register all persisted custom CLI entries into `agent-buffer` (never overwrites explicit profiles).
function M.sync_runtime()
  local ok_ab, ab = pcall(require, "agent-buffer")
  if not (ok_ab and type(ab) == "table" and type(ab.ensure_profile) == "function") then
    return
  end
  for _, entry in ipairs(M.list()) do
    pcall(ab.ensure_profile, entry.id, { cmd = entry.cmd })
  end
end

---Check whether `id` was added via the custom CLI registry.
---@param id string
---@return boolean
function M.is_custom(id)
  for _, item in ipairs(M.list()) do
    if item.id == id then
      return true
    end
  end
  return false
end

local function parse_command_tokens(trimmed, resolve_fn)
  local unquoted = trimmed:gsub('^"(.*)"$', "%1"):gsub("^'(.*)'$", "%1")
  if unquoted ~= "" and resolve_fn(unquoted) then
    return { unquoted }
  end
  local parts = {}
  local i, n = 1, #trimmed
  while i <= n do
    while i <= n and trimmed:sub(i, i):match("%s") do
      i = i + 1
    end
    if i > n then
      break
    end
    local ch = trimmed:sub(i, i)
    if ch == '"' or ch == "'" then
      local close = trimmed:find(ch, i + 1, true)
      if close then
        parts[#parts + 1] = trimmed:sub(i + 1, close - 1)
        i = close + 1
      else
        parts[#parts + 1] = trimmed:sub(i + 1)
        break
      end
    else
      local s, e = trimmed:find("%S+", i)
      if not s then
        break
      end
      parts[#parts + 1] = trimmed:sub(s, e)
      i = e + 1
    end
  end
  return parts
end

---Validate, persist, and register a custom CLI Agent from a command string (e.g. `"gemini"` or `"my-cli --tui"`).
---@param cmd_str string
---@param opts? { id?: string, name?: string, skip_check?: boolean }
---@return boolean ok, table|string entry_or_err
function M.add(cmd_str, opts)
  opts = opts or {}
  local trimmed = vim.trim(tostring(cmd_str or ""))
  if trimmed == "" then
    return false, "command is required"
  end

  platform.invalidate_path_cache()
  local ok_ab, ab = pcall(require, "agent-buffer")
  if ok_ab and type(ab) == "table" and type(ab.refresh_path) == "function" then
    pcall(ab.refresh_path)
  end

  local function resolve_bin(candidate)
    local hit = nil
    if ok_ab and type(ab) == "table" and type(ab.resolve_cmd) == "function" then
      hit = ab.resolve_cmd(candidate)
    end
    return hit or platform.resolve_executable(candidate)
  end

  local parts = parse_command_tokens(trimmed, resolve_bin)
  local bin = parts[1]
  if not bin or bin == "" then
    return false, "command is required"
  end

  if not opts.skip_check then
    if not resolve_bin(bin) then
      return false, ("executable '%s' not found on PATH"):format(bin)
    end
  end

  local id = sanitize_id(opts.id or bin)
  if id == "" then
    return false, "could not derive a valid profile id from command"
  end

  local entry = {
    id = id,
    name = (type(opts.name) == "string" and vim.trim(opts.name) ~= "") and vim.trim(opts.name) or id,
    cmd = parts,
  }

  local items = M.list()
  local updated = false
  for i, it in ipairs(items) do
    if it.id == id then
      items[i] = entry
      updated = true
      break
    end
  end
  if not updated then
    items[#items + 1] = entry
  end

  if not save_list(items) then
    return false, "failed to save custom CLI list"
  end

  if ok_ab and type(ab) == "table" and type(ab.ensure_profile) == "function" then
    if updated and type(ab.remove_profile) == "function" then
      pcall(ab.remove_profile, entry.id)
    end
    pcall(ab.ensure_profile, entry.id, { cmd = entry.cmd })
  end

  local dock = package.loaded["avim.ui.agent_dock"]
  if type(dock) == "table" and type(dock.refresh_all) == "function" then
    vim.schedule(dock.refresh_all)
  end
  return true, entry
end

---Remove a custom CLI entry previously saved via `M.add()`.
---@param id string
---@return boolean removed
function M.remove(id)
  if type(id) ~= "string" or id == "" then
    return false
  end
  local items = M.list()
  local kept = {}
  local found = false
  for _, it in ipairs(items) do
    if it.id == id then
      found = true
    else
      kept[#kept + 1] = it
    end
  end
  if not found then
    return false
  end
  save_list(kept)
  local ok_ab, ab = pcall(require, "agent-buffer")
  if ok_ab and type(ab) == "table" and type(ab.remove_profile) == "function" then
    pcall(ab.remove_profile, id)
  end
  local dock = package.loaded["avim.ui.agent_dock"]
  if type(dock) == "table" and type(dock.refresh_all) == "function" then
    vim.schedule(dock.refresh_all)
  end
  return true
end

---Interactive one-step prompt (`vim.ui.input` / `snacks.input`) to import a custom CLI Agent.
---@param on_done? fun(ok: boolean, entry: table|nil)
function M.prompt_add(on_done)
  vim.ui.input({
    prompt = "Add CLI Agent command (e.g. gemini, aider, /path/to/cli): ",
  }, function(input)
    if input == nil or vim.trim(input) == "" then
      if type(on_done) == "function" then
        on_done(false, nil)
      end
      return
    end
    local ok, res = M.add(input)
    if ok then
      vim.notify(("aVim: added CLI Agent '%s' (%s)"):format(res.id, table.concat(res.cmd, " ")), vim.log.levels.INFO)
      if type(on_done) == "function" then
        on_done(true, res)
      end
    else
      vim.notify("aVim: " .. tostring(res), vim.log.levels.WARN)
      if type(on_done) == "function" then
        on_done(false, nil)
      end
    end
  end)
end

return M

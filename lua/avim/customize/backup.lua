-- Binary-safe lua/user/ layer backup, atomic swap restore, and rollback history for :AVimCustomize.

local fs = require("avim.core.fs")
local platform = require("avim.core.platform")

local M = {}

local USER_CONFIG_TEMPLATE = {
  "-- Declarative aVim configuration (loaded BEFORE aVim initializes).",
  "-- Return a table with options / modules / extras / workflows / agent_powers / core_plugin_opts overrides.",
  "return {",
  "  -- options = { mouse = true, clipboard = true },",
  "  -- modules = { review = true, picker = true, gitsigns = true },",
  "  -- extras = { test = false, debug = false, ['which-key'] = false },",
  "  -- workflows = {},",
  "  -- agent_powers = { default_workflow = 'sdd' },",
  "  -- plugin_creator = { plugin_opts = {} },",
  "  -- core_plugin_opts = {},",
  "}",
}

local USER_INIT_TEMPLATE = {
  "-- Imperative personal aVim configuration (loaded AFTER aVim initializes).",
  "-- Keep all customizations inside lua/user/ so core lua/avim/ stays clean.",
  "",
  "-- Example: switch colorscheme",
  '-- pcall(vim.cmd.colorscheme, "habamax")',
}

local MAX_REGULAR_BACKUPS = 20
local MAX_PRE_ROLLBACK_BACKUPS = 10

local snap_seq = 0
local last_restored_snap = {}

function M.read_binary(path)
  local uv = vim.uv or vim.loop
  local fd = uv.fs_open(path, "r", 438)
  if not fd then
    return nil
  end
  local stat = uv.fs_fstat(fd)
  local data = stat and stat.size > 0 and uv.fs_read(fd, stat.size, 0) or ""
  uv.fs_close(fd)
  return data
end

function M.copy_file_binary(src, dst)
  local parent = vim.fs.dirname(dst)
  if parent and vim.fn.isdirectory(parent) == 0 then
    vim.fn.mkdir(parent, "p")
  end
  local uv = vim.uv or vim.loop
  local src_stat = uv.fs_stat(src)
  local ok = uv.fs_copyfile(src, dst)
  if ok ~= nil and src_stat and src_stat.mode then
    pcall(uv.fs_chmod, dst, bit.band(src_stat.mode, 511))
  end
  return ok ~= nil
end

---Recursively scan ALL regular files under a directory (safe for special chars, preserves non-Lua files).
---@param dir string
---@return string[] relative_paths
function M.scan_all_files(dir)
  local uv = vim.uv or vim.loop
  local out = {}
  local function walk(abs_dir, rel_prefix)
    local handle = uv.fs_scandir(abs_dir)
    if not handle then
      return
    end
    while true do
      local name, typ = uv.fs_scandir_next(handle)
      if not name then
        break
      end
      local abs = abs_dir .. "/" .. name
      local rel = rel_prefix == "" and name or (rel_prefix .. "/" .. name)
      if typ == nil then
        local st = uv.fs_stat(abs)
        typ = st and st.type or nil
      end
      if typ == "directory" then
        walk(abs, rel)
      elseif typ == "file" then
        out[#out + 1] = rel
      end
    end
  end
  if vim.fn.isdirectory(dir) == 1 then
    walk(platform.normalize(dir), "")
  end
  table.sort(out)
  return out
end

function M.copy_tree(src_dir, dst_dir)
  local rels = M.scan_all_files(src_dir)
  if #rels == 0 then
    return 0
  end
  vim.fn.mkdir(dst_dir, "p")
  local count = 0
  for _, rel in ipairs(rels) do
    if M.copy_file_binary(src_dir .. "/" .. rel, dst_dir .. "/" .. rel) then
      count = count + 1
    end
  end
  return count
end

---Per-user-dir backup directory (isolated by SHA-256 of platform path_key so multiple roots never collide).
---@param udir string
---@return string
function M.backups_root(udir)
  local key = vim.fn.sha256(platform.path_key(udir)):sub(1, 16)
  local dir = platform.state_dir() .. "/user-backups/" .. key
  if vim.fn.isdirectory(dir) == 0 then
    vim.fn.mkdir(dir, "p")
  end
  return dir
end

local function read_rollback_cursor(broot)
  if last_restored_snap[broot] then
    return last_restored_snap[broot]
  end
  local cfile = broot .. "/.rollback-cursor"
  if vim.fn.filereadable(cfile) == 1 then
    local ok, lines = pcall(vim.fn.readfile, cfile)
    if ok and lines and lines[1] and vim.trim(lines[1]) ~= "" then
      last_restored_snap[broot] = vim.trim(lines[1])
      return last_restored_snap[broot]
    end
  end
  return nil
end

local function write_rollback_cursor(broot, name)
  last_restored_snap[broot] = name
  local cfile = broot .. "/.rollback-cursor"
  if name and name ~= "" then
    fs.write_file_atomic(cfile, { name })
  elseif vim.fn.filereadable(cfile) == 1 then
    pcall(vim.fn.delete, cfile)
  end
end

---Collect all .lua files inside lua/user/ recursively.
---@param udir string
---@return string[]
function M.user_lua_files(udir)
  local out = {}
  for _, rel in ipairs(M.scan_all_files(udir)) do
    if rel:lower():match("%.lua$") then
      out[#out + 1] = udir .. "/" .. rel
    end
  end
  return out
end

---Ensure lua/user/config.lua, lua/user/init.lua, and lua/user/plugins/ exist without overwriting user files.
---@param udir string
---@return string user_init_path
function M.ensure_user_layer(udir)
  local pdir = udir .. "/plugins"
  if vim.fn.isdirectory(pdir) == 0 then
    vim.fn.mkdir(pdir, "p")
  end
  local cfg_file = udir .. "/config.lua"
  if vim.fn.filereadable(cfg_file) == 0 then
    vim.fn.writefile(USER_CONFIG_TEMPLATE, cfg_file)
  end
  local init_file = udir .. "/init.lua"
  if vim.fn.filereadable(init_file) == 0 then
    vim.fn.writefile(USER_INIT_TEMPLATE, init_file)
  end
  return init_file
end

local function prune_backups(broot)
  local entries = vim.fn.glob(broot .. "/*", false, true)
  table.sort(entries)
  local regular, pre_rb = {}, {}
  for _, entry in ipairs(entries) do
    local norm = platform.normalize(entry)
    local base = vim.fs.basename(norm)
    if base:sub(1, 1) ~= "." then
      if norm:match("%-pre%-rollback$") then
        pre_rb[#pre_rb + 1] = norm
      else
        regular[#regular + 1] = norm
      end
    end
  end
  for i = 1, #regular - MAX_REGULAR_BACKUPS do
    pcall(vim.fn.delete, regular[i], "rf")
  end
  for i = 1, #pre_rb - MAX_PRE_ROLLBACK_BACKUPS do
    pcall(vim.fn.delete, pre_rb[i], "rf")
  end
end

---Snapshot ALL files in lua/user/ with monotonic wall-clock snapshot IDs and retention pruning.
---@param udir string
---@param tag? string
---@return string|nil backup_dir
function M.backup_user_layer(udir, tag)
  local rels = M.scan_all_files(udir)
  if #rels == 0 then
    return nil
  end
  local broot = M.backups_root(udir)
  local uv = vim.uv or vim.loop
  snap_seq = snap_seq + 1
  local sec, usec = uv.gettimeofday()
  local suffix = tag and ("-" .. tag) or ""
  local stamp = ("%s-%010d-%06d-%04d%s"):format(os.date("%Y%m%d-%H%M%S", sec), sec, usec, snap_seq, suffix)
  local dest_root = broot .. "/" .. stamp
  local stage_root = dest_root .. ".tmp"
  if vim.fn.isdirectory(stage_root) == 1 then
    pcall(vim.fn.delete, stage_root, "rf")
  end
  local copied = M.copy_tree(udir, stage_root)
  if copied ~= #rels then
    pcall(vim.fn.delete, stage_root, "rf")
    vim.notify(
      ("aVim customize: backup incomplete (%d/%d files copied); keeping previous snapshots intact"):format(copied, #rels),
      vim.log.levels.WARN
    )
    return nil
  end
  if not uv.fs_rename(stage_root, dest_root) then
    local copied_final = M.copy_tree(stage_root, dest_root)
    pcall(vim.fn.delete, stage_root, "rf")
    if copied_final ~= #rels then
      pcall(vim.fn.delete, dest_root, "rf")
      vim.notify(
        ("aVim customize: failed to finalize backup snapshot (%d/%d files)"):format(copied_final, #rels),
        vim.log.levels.WARN
      )
      return nil
    end
  end
  if tag ~= "pre-rollback" then
    write_rollback_cursor(broot, nil)
  end
  prune_backups(broot)
  return dest_root
end

local function replace_user_dir_from_snapshot(snapshot_dir, udir)
  if vim.fn.isdirectory(snapshot_dir) == 0 then
    return false, "backup snapshot directory is missing: " .. tostring(snapshot_dir)
  end
  local expected = #M.scan_all_files(snapshot_dir)
  if expected == 0 then
    return false, "backup snapshot is empty — refusing to wipe lua/user/"
  end
  local uv = vim.uv or vim.loop
  local stage_dir = platform.normalize(vim.fn.tempname())
  vim.fn.mkdir(stage_dir .. "/plugins", "p")
  local copied = M.copy_tree(snapshot_dir, stage_dir)
  local staged_count = #M.scan_all_files(stage_dir)
  if copied ~= expected or staged_count ~= expected then
    pcall(vim.fn.delete, stage_dir, "rf")
    return false, ("failed to stage full snapshot (%d/%d files)"):format(staged_count, expected)
  end

  local old_dir = nil
  if vim.fn.isdirectory(udir) == 1 then
    old_dir = udir .. ".old-" .. tostring(uv.hrtime())
    if not uv.fs_rename(udir, old_dir) then
      pcall(vim.fn.delete, stage_dir, "rf")
      return false, "failed to move existing lua/user/ aside before restore — keeping original intact"
    end
  end

  local ok_final = false
  if uv.fs_rename(stage_dir, udir) then
    ok_final = (#M.scan_all_files(udir) == expected)
  else
    vim.fn.mkdir(udir .. "/plugins", "p")
    local restored = M.copy_tree(stage_dir, udir)
    pcall(vim.fn.delete, stage_dir, "rf")
    ok_final = (restored == expected)
  end

  if not ok_final then
    local ok_del, del_res = pcall(vim.fn.delete, udir, "rf")
    local del_clean = ok_del and del_res == 0
    if old_dir and vim.fn.isdirectory(old_dir) == 1 then
      local ok_back = del_clean and (uv.fs_rename(old_dir, udir) ~= nil)
      if ok_back then
        return false, "incomplete restore into lua/user/ — original directory restored"
      end
      return false, "incomplete restore into lua/user/ AND failed to restore original directory — previous files preserved at: " .. old_dir
    end
    return false, "incomplete restore into lua/user/"
  end

  if old_dir and vim.fn.isdirectory(old_dir) == 1 then
    pcall(vim.fn.delete, old_dir, "rf")
  end
  return true, nil
end

---Restore a lua/user/ backup snapshot (step back or undo last rollback via `{ undo = true }`).
---@param udir string
---@param opts? { undo?: boolean }
---@return boolean, string
function M.restore_latest_backup(udir, opts)
  opts = opts or {}
  local broot = M.backups_root(udir)
  local entries = vim.fn.glob(broot .. "/*", false, true)
  table.sort(entries)

  local target = nil
  if opts.undo then
    for i = #entries, 1, -1 do
      local norm = platform.normalize(entries[i])
      if norm:match("%-pre%-rollback$") then
        target = norm
        break
      end
    end
    if not target then
      return false, "no rollback to undo (no pre-rollback snapshot found)"
    end
    local ok_rep, rep_err = replace_user_dir_from_snapshot(target, udir)
    if not ok_rep then
      return false, rep_err
    end
    pcall(vim.fn.delete, target, "rf")
    write_rollback_cursor(broot, nil)
    return true, target
  end

  local cursor = read_rollback_cursor(broot)
  for i = #entries, 1, -1 do
    local norm = platform.normalize(entries[i])
    local base = vim.fs.basename(norm)
    if base:sub(1, 1) ~= "." and not norm:match("%-pre%-rollback$") then
      if not cursor or base < cursor then
        target = norm
        break
      end
    end
  end
  if not target then
    if cursor then
      return false, "already at oldest backup snapshot (use :AVimCustomizeRollback! to undo last rollback)"
    end
    return false, "no lua/user/ backup snapshots found"
  end

  if #M.scan_all_files(udir) > 0 then
    local pre_snap = M.backup_user_layer(udir, "pre-rollback")
    if not pre_snap then
      return false, "failed to create pre-rollback backup snapshot — aborting rollback to keep lua/user/ safe"
    end
  end

  local ok_rep, rep_err = replace_user_dir_from_snapshot(target, udir)
  if not ok_rep then
    return false, rep_err
  end
  write_rollback_cursor(broot, vim.fs.basename(target))
  return true, target
end

return M

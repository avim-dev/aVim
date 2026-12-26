-- AI-driven self-configuration for aVim (:AVimCustomize).
-- Real guardrails:
--   1. Persistent per-root core integrity baseline (SHA-256 + byte backups on disk, survives restarts)
--   2. Full recursive binary-safe lua/user/ backup & undoable rollback (preserves non-Lua files)
--   3. Isolated headless verification (isolated XDG env, recursive plugin specs, executes config(), timeout)
--   4. Automatic post-exit verification on BOTH AgentBufferExit AND BufWipeout/BufDelete

local git = require("avim.core.git")
local keymaps = require("avim.core.keymaps")
local platform = require("avim.core.platform")

local M = {}

local USER_CONFIG_TEMPLATE = {
  "-- Declarative aVim configuration (loaded BEFORE aVim initializes).",
  "-- Return a table with options / modules / extras overrides.",
  "return {",
  "  -- options = { mouse = true },",
  "  -- modules = { review = true },",
  "  -- extras = { test = false, debug = false, ['which-key'] = false },",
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
local last_restored_snap = nil
local active_sessions = {} -- bufnr -> true (survives buffer wipeout!)
local customize_wired = false

---Resolve the isolated user customization directory (delegates to shared platform.user_dir).
---@return string
function M.user_dir()
  return platform.user_dir(M.config_root())
end

---Resolve the config root being protected (supports test override via vim.g.avim_config_root).
---@return string
function M.config_root()
  local override = vim.g.avim_config_root
  if type(override) == "string" and override ~= "" then
    return platform.normalize(override)
  end
  return platform.config_root()
end

---Per-user-dir backup directory (isolated by SHA-256 of platform path_key so multiple roots never collide).
---@return string
function M.backups_root()
  local key = vim.fn.sha256(platform.path_key(M.user_dir())):sub(1, 16)
  local dir = platform.state_dir() .. "/user-backups/" .. key
  if vim.fn.isdirectory(dir) == 0 then
    vim.fn.mkdir(dir, "p")
  end
  return dir
end

local backups_root = M.backups_root

local function read_rollback_cursor()
  if last_restored_snap then
    return last_restored_snap
  end
  local cfile = backups_root() .. "/.rollback-cursor"
  if vim.fn.filereadable(cfile) == 1 then
    local ok, lines = pcall(vim.fn.readfile, cfile)
    if ok and lines and lines[1] and vim.trim(lines[1]) ~= "" then
      last_restored_snap = vim.trim(lines[1])
      return last_restored_snap
    end
  end
  return nil
end

local function write_rollback_cursor(name)
  last_restored_snap = name
  local cfile = backups_root() .. "/.rollback-cursor"
  if name and name ~= "" then
    pcall(vim.fn.writefile, { name }, cfile)
  elseif vim.fn.filereadable(cfile) == 1 then
    pcall(vim.fn.delete, cfile)
  end
end

---Per-root persistent baseline directory (keyed by SHA-256 of platform path_key, zero cross-root collisions).
---@param root? string
---@return string
local function baseline_dir_for(root)
  root = platform.normalize(root or M.config_root())
  local key = vim.fn.sha256(platform.path_key(root)):sub(1, 16)
  return platform.state_dir() .. "/core-baselines/" .. key
end

local function read_binary(path)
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

local function copy_file_binary(src, dst)
  local parent = vim.fs.dirname(dst)
  if parent and vim.fn.isdirectory(parent) == 0 then
    vim.fn.mkdir(parent, "p")
  end
  local uv = vim.uv or vim.loop
  local ok = uv.fs_copyfile(src, dst)
  return ok ~= nil
end

---Recursively scan ALL regular files under a directory (safe for special chars, preserves non-Lua files).
---@param dir string
---@return string[] relative_paths
local function scan_all_files(dir)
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

local function copy_tree(src_dir, dst_dir)
  local rels = scan_all_files(src_dir)
  if #rels == 0 then
    return 0
  end
  vim.fn.mkdir(dst_dir, "p")
  local count = 0
  for _, rel in ipairs(rels) do
    if copy_file_binary(src_dir .. "/" .. rel, dst_dir .. "/" .. rel) then
      count = count + 1
    end
  end
  return count
end

---Collect all .lua files inside lua/user/ recursively.
---@return string[]
function M.user_lua_files()
  local udir = M.user_dir()
  local out = {}
  for _, rel in ipairs(scan_all_files(udir)) do
    if rel:lower():match("%.lua$") then
      out[#out + 1] = udir .. "/" .. rel
    end
  end
  return out
end

---Ensure lua/user/config.lua, lua/user/init.lua, and lua/user/plugins/ exist without overwriting user files.
---@return string user_init_path
function M.ensure_user_layer()
  local udir = M.user_dir()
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

local function prune_backups()
  local broot = backups_root()
  local entries = vim.fn.glob(broot .. "/*", false, true)
  table.sort(entries)
  local regular = {}
  local pre_rb = {}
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

---Snapshot ALL files in lua/user/ (including non-Lua files) with monotonic wall-clock snapshot IDs.
---Writes into a staging directory first and verifies full copy count so partial backups never overwrite history.
---Automatically prunes old snapshots beyond retention limits.
---@param tag? string
---@return string|nil backup_dir
function M.backup_user_layer(tag)
  local udir = M.user_dir()
  local rels = scan_all_files(udir)
  if #rels == 0 then
    return nil
  end
  local uv = vim.uv or vim.loop
  snap_seq = snap_seq + 1
  local sec, usec = uv.gettimeofday()
  local suffix = tag and ("-" .. tag) or ""
  local stamp = ("%s-%010d-%06d-%04d%s"):format(os.date("%Y%m%d-%H%M%S", sec), sec, usec, snap_seq, suffix)
  local dest_root = backups_root() .. "/" .. stamp
  local stage_root = dest_root .. ".tmp"
  if vim.fn.isdirectory(stage_root) == 1 then
    pcall(vim.fn.delete, stage_root, "rf")
  end
  local copied = copy_tree(udir, stage_root)
  if copied ~= #rels then
    pcall(vim.fn.delete, stage_root, "rf")
    vim.notify(
      ("aVim customize: backup incomplete (%d/%d files copied); keeping previous snapshots intact"):format(copied, #rels),
      vim.log.levels.WARN
    )
    return nil
  end
  local renamed = uv.fs_rename(stage_root, dest_root)
  if not renamed then
    local copied_final = copy_tree(stage_root, dest_root)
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
    write_rollback_cursor(nil)
  end
  prune_backups()
  return dest_root
end

local function replace_user_dir_from_snapshot(snapshot_dir, udir)
  if vim.fn.isdirectory(snapshot_dir) == 0 then
    return false, "backup snapshot directory is missing: " .. tostring(snapshot_dir)
  end
  local expected = #scan_all_files(snapshot_dir)
  if expected == 0 then
    return false, "backup snapshot is empty — refusing to wipe lua/user/"
  end
  local uv = vim.uv or vim.loop
  local stage_dir = platform.normalize(vim.fn.tempname())
  vim.fn.mkdir(stage_dir .. "/plugins", "p")
  local copied = copy_tree(snapshot_dir, stage_dir)
  local staged_count = #scan_all_files(stage_dir)
  if copied ~= expected or staged_count ~= expected then
    pcall(vim.fn.delete, stage_dir, "rf")
    return false, ("failed to stage full snapshot (%d/%d files)"):format(staged_count, expected)
  end

  -- Move existing lua/user/ aside atomically BEFORE writing restored snapshot so any failure can roll back cleanly
  local old_dir = nil
  if vim.fn.isdirectory(udir) == 1 then
    old_dir = udir .. ".old-" .. tostring(uv.hrtime())
    if not uv.fs_rename(udir, old_dir) then
      pcall(vim.fn.delete, stage_dir, "rf")
      return false, "failed to move existing lua/user/ aside before restore — keeping original intact"
    end
  end

  local swapped = uv.fs_rename(stage_dir, udir)
  local ok_final = false
  if swapped then
    ok_final = (#scan_all_files(udir) == expected)
  else
    vim.fn.mkdir(udir .. "/plugins", "p")
    local restored = copy_tree(stage_dir, udir)
    pcall(vim.fn.delete, stage_dir, "rf")
    ok_final = (restored == expected)
  end

  if not ok_final then
    -- Restore original lua/user/ immediately on any failure
    pcall(vim.fn.delete, udir, "rf")
    if old_dir and vim.fn.isdirectory(old_dir) == 1 then
      uv.fs_rename(old_dir, udir)
    end
    return false, "incomplete restore into lua/user/ — original directory restored"
  end

  if old_dir and vim.fn.isdirectory(old_dir) == 1 then
    pcall(vim.fn.delete, old_dir, "rf")
  end
  return true, nil
end

---Restore a lua/user/ backup snapshot (preserving all file types).
---Default steps back through regular snapshots (saving a pre-rollback snapshot each time).
---Pass `{ undo = true }` (or `:AVimCustomizeRollback!`) to pop and restore the latest pre-rollback snapshot.
---@param opts? { undo?: boolean }
---@return boolean, string
function M.restore_latest_backup(opts)
  opts = opts or {}
  local broot = backups_root()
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
    local ok_rep, rep_err = replace_user_dir_from_snapshot(target, M.user_dir())
    if not ok_rep then
      return false, rep_err
    end
    pcall(vim.fn.delete, target, "rf")
    write_rollback_cursor(nil)
    return true, target
  end

  local cursor = read_rollback_cursor()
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

  if #scan_all_files(M.user_dir()) > 0 then
    local pre_snap = M.backup_user_layer("pre-rollback")
    if not pre_snap then
      return false, "failed to create pre-rollback backup snapshot — aborting rollback to keep lua/user/ safe"
    end
  end

  local ok_rep, rep_err = replace_user_dir_from_snapshot(target, M.user_dir())
  if not ok_rep then
    return false, rep_err
  end
  write_rollback_cursor(vim.fs.basename(target))
  return true, target
end

local PROTECTED_DIRS = { "lua/avim", "scripts", "skills", "bin", "vim" }

local function protected_core_files(root)
  local files = {}
  if vim.fn.filereadable(root .. "/init.lua") == 1 then
    files[#files + 1] = "init.lua"
  end
  for _, sub in ipairs(PROTECTED_DIRS) do
    for _, rel in ipairs(scan_all_files(root .. "/" .. sub)) do
      files[#files + 1] = sub .. "/" .. rel
    end
  end
  table.sort(files)
  return files
end

---Inspect git repository state for protected core paths:
---  - "none":   not a git repo (tarball/copied install -> enforce baseline)
---  - "unborn": git repo with 0 commits yet (HEAD unavailable -> warn-only, never auto-revert)
---  - "clean":  git repo with valid HEAD and clean protected paths (-> enforce baseline)
---  - "dirty":  git repo with valid HEAD and uncommitted edits in protected paths (-> warn-only)
---@param root string
---@return { state: "none"|"unborn"|"clean"|"dirty", head: string|nil }
local function git_repo_state(root)
  if vim.fn.isdirectory(root .. "/.git") == 0 and vim.fn.filereadable(root .. "/.git") == 0 then
    return { state = "none", head = nil }
  end
  local ok_head, head_out, _, head_res = git.run(root, { "rev-parse", "HEAD" }, { timeout = 5000 })
  if not head_res then
    -- .git exists, but git binary is unavailable or failed to spawn: treat conservatively as dirty/warn-only
    return { state = "dirty", head = nil }
  end
  if not ok_head or vim.trim(head_out) == "" then
    return { state = "unborn", head = nil }
  end
  local head = vim.trim(head_out)
  local st_args = { "status", "--porcelain=v1", "--", "init.lua" }
  for _, sub in ipairs(PROTECTED_DIRS) do
    st_args[#st_args + 1] = sub
  end
  local ok_st, st_out, _, st_res = git.run(root, st_args, { timeout = 5000 })
  if not st_res then
    return { state = "dirty", head = head }
  end
  if ok_st and vim.trim(st_out) == "" then
    return { state = "clean", head = head }
  end
  return { state = "dirty", head = head }
end

local function write_manifest_atomic(manifest_path, tbl)
  local ok_enc, encoded = pcall(vim.json.encode, tbl)
  if not ok_enc then
    return false
  end
  return platform.write_file_atomic(manifest_path, { encoded })
end

---Load persisted core baseline manifest from disk for a config root (survives restarts!).
---Returns `nil, "corrupted"` when manifest.json exists on disk but cannot be parsed or validated.
---@param root? string
---@return table|nil baseline, string|nil err
function M.load_core_baseline(root)
  root = platform.normalize(root or M.config_root())
  local bdir = baseline_dir_for(root)
  local manifest_path = bdir .. "/manifest.json"
  if vim.fn.filereadable(manifest_path) == 0 then
    return nil, nil
  end
  local ok_r, lines = pcall(vim.fn.readfile, manifest_path)
  if not ok_r or not lines or #lines == 0 then
    return nil, "corrupted"
  end
  local ok_j, decoded = pcall(vim.json.decode, table.concat(lines, "\n"))
  if not ok_j or type(decoded) ~= "table" or type(decoded.hashes) ~= "table" then
    return nil, "corrupted"
  end
  if platform.normalize(decoded.root or "") ~= root then
    return nil, "corrupted"
  end
  local inferred_state = decoded.git_state or (decoded.git_head and "clean" or "none")
  local active_session = decoded.active_session ~= false
  return {
    root = root,
    avim_version = decoded.avim_version,
    git_head = decoded.git_head,
    git_state = inferred_state,
    active_session = active_session,
    session_pid = decoded.session_pid,
    hashes = decoded.hashes,
    backup_dir = bdir .. "/files",
  }, nil
end

---Atomically update the persisted baseline's active session state and owning PID.
---@param root? string
---@param active boolean
---@return boolean
local function bind_core_session(root, active)
  root = platform.normalize(root or M.config_root())
  local bdir = baseline_dir_for(root)
  local manifest_path = bdir .. "/manifest.json"
  if vim.fn.filereadable(manifest_path) == 0 then
    return false
  end
  local ok_r, lines = pcall(vim.fn.readfile, manifest_path)
  if not ok_r or not lines or #lines == 0 then
    return false
  end
  local ok_j, decoded = pcall(vim.json.decode, table.concat(lines, "\n"))
  if not ok_j or type(decoded) ~= "table" then
    return false
  end
  decoded.active_session = active == true
  decoded.session_pid = active and vim.fn.getpid() or nil
  return write_manifest_atomic(manifest_path, decoded)
end

---Mark the persisted core baseline session as cleanly closed (`active_session = false`).
---Once closed, subsequent manual uncommitted git edits by a developer are treated as warn-only
---and will never be auto-reverted by :AVimCustomizeVerify.
---@param root? string
function M.end_core_session(root)
  bind_core_session(root, false)
end

---Persist SHA-256 hashes, git repo state/HEAD, session flag, and byte-exact backups of protected core files.
---Writes into a unique staging directory and swaps with rollback safety so a mid-swap crash never loses the previous baseline.
---@param root? string
---@param opts? { active_session?: boolean }
---@return table baseline
function M.snapshot_core_baseline(root, opts)
  opts = opts or {}
  root = platform.normalize(root or M.config_root())
  local bdir = baseline_dir_for(root)
  local uv = vim.uv or vim.loop
  local suffix = tostring(uv.hrtime()) .. "-" .. tostring(vim.fn.getpid())
  local stage_dir = bdir .. ".tmp-" .. suffix
  local stage_files = stage_dir .. "/files"
  if vim.fn.isdirectory(stage_dir) == 1 then
    vim.fn.delete(stage_dir, "rf")
  end
  vim.fn.mkdir(stage_files, "p")

  local hashes = {}
  local core_list = protected_core_files(root)
  for _, rel in ipairs(core_list) do
    local abs = root .. "/" .. rel
    local data = read_binary(abs) or ""
    hashes[rel] = vim.fn.sha256(data)
    if not copy_file_binary(abs, stage_files .. "/" .. rel) then
      pcall(vim.fn.delete, stage_dir, "rf")
      error("aVim customize: failed to snapshot protected core file: " .. rel)
    end
  end

  local ok_av, av_mod = pcall(require, "avim")
  local avim_ver = (ok_av and type(av_mod) == "table" and type(av_mod.VERSION) == "string") and av_mod.VERSION or nil
  local repo = git_repo_state(root)
  local active_session = opts.active_session ~= false
  local session_pid = active_session and vim.fn.getpid() or nil
  local manifest = {
    version = 5,
    avim_version = avim_ver,
    root = root,
    git_head = repo.head,
    git_state = repo.state,
    active_session = active_session,
    session_pid = session_pid,
    created_at = os.time(),
    hashes = hashes,
  }
  if not write_manifest_atomic(stage_dir .. "/manifest.json", manifest) then
    pcall(vim.fn.delete, stage_dir, "rf")
    error("aVim customize: failed to write core baseline manifest")
  end

  -- Swap staging baseline into place with previous-generation preservation on failure
  local prev_dir = bdir .. ".prev-" .. suffix
  local had_prev = vim.fn.isdirectory(bdir) == 1
  if had_prev then
    if not uv.fs_rename(bdir, prev_dir) then
      prev_dir = nil
      vim.fn.delete(bdir, "rf")
    end
  end
  local renamed = uv.fs_rename(stage_dir, bdir)
  if not renamed then
    vim.fn.mkdir(bdir .. "/files", "p")
    local copied = copy_tree(stage_dir, bdir)
    pcall(vim.fn.delete, stage_dir, "rf")
    if copied == 0 and prev_dir and vim.fn.isdirectory(prev_dir) == 1 then
      pcall(vim.fn.delete, bdir, "rf")
      uv.fs_rename(prev_dir, bdir)
      error("aVim customize: failed to promote staged core baseline")
    end
  end
  if prev_dir and vim.fn.isdirectory(prev_dir) == 1 then
    pcall(vim.fn.delete, prev_dir, "rf")
  end

  return {
    root = root,
    git_head = repo.head,
    git_state = repo.state,
    active_session = active_session,
    session_pid = session_pid,
    hashes = hashes,
    backup_dir = bdir .. "/files",
  }
end

---Check whether any protected core file was modified, added, or deleted (accidental-edit regression guard).
--- - Outside a live Customize session, if aVim's clean git HEAD commit changed (e.g. after `git pull`),
---   refreshes the baseline. While an AI Customize session is live, HEAD changes are NOT auto-accepted.
--- - When the session is closed (`active_session == false`), or in an unborn/dirty git repo without a live
---   owning Neovim PID (`not session_live`), returns `enforce = false` (warn-only) so manual edits or
---   tarball upgrades are never silently overwritten or deleted.
--- - While `active_session == true` on a committed git repo (matching PID — clean or pre-session dirty,
---   restoring back to the exact pre-session snapshot) or on a non-git install, returns `enforce = true`.
---@param root? string
---@return boolean ok, { kind: string, path: string }[] violations, boolean has_baseline, boolean enforce
function M.check_core_integrity(root)
  root = platform.normalize(root or M.config_root())
  local baseline, load_err = M.load_core_baseline(root)
  if load_err == "corrupted" then
    vim.notify(
      "aVim customize: persisted core baseline manifest is corrupted — run :AVimCustomizeAcceptBaseline! after verifying core files",
      vim.log.levels.ERROR
    )
    return false, { { kind = "corrupted_baseline", path = "manifest.json" } }, true, false
  end
  if not baseline then
    return true, {}, false, true
  end

  local repo = git_repo_state(root)

  -- In a git repo, only auto-enforce while the owning Neovim session is still live.
  -- Compute session_live BEFORE any HEAD-change baseline refresh so a dead PID from an exited
  -- session is never resurrected as active on a subsequent git pull.
  local session_live = baseline.active_session
    and (baseline.session_pid == nil or baseline.session_pid == vim.fn.getpid())

  -- Detect legitimate aVim git upgrade (clean working tree + HEAD changed) OR non-git release update
  -- after a cleanly closed session. Never auto-refresh during a live/abruptly-interrupted session or dirty tree.
  local ok_av, av_mod = pcall(require, "avim")
  local cur_ver = (ok_av and type(av_mod) == "table" and type(av_mod.VERSION) == "string") and av_mod.VERSION or nil
  if not baseline.active_session and repo.state == "none" and cur_ver and baseline.avim_version and baseline.avim_version ~= cur_ver then
    local refreshed = M.snapshot_core_baseline(root, { active_session = false })
    vim.notify(
      ("aVim customize: detected aVim release update (%s -> %s), refreshed core integrity baseline"):format(
        baseline.avim_version,
        cur_ver
      ),
      vim.log.levels.INFO
    )
    return true, {}, true, refreshed.active_session
  end
  if not session_live and repo.state == "clean" and repo.head and ((baseline.git_head and repo.head ~= baseline.git_head) or baseline.git_state == "unborn") then
    local refreshed = M.snapshot_core_baseline(root, { active_session = false })
    vim.notify(
      ("aVim customize: detected aVim git commit change (%s -> %s), refreshed core integrity baseline"):format(
        baseline.git_head and baseline.git_head:sub(1, 7) or "unborn",
        repo.head:sub(1, 7)
      ),
      vim.log.levels.INFO
    )
    return true, {}, true, refreshed.git_state == "clean" and refreshed.active_session
  end

  local enforce = baseline.active_session
    and repo.state ~= "unborn"
    and baseline.git_state ~= "unborn"
    and not (repo.state == "dirty" and not session_live)

  local violations = {}
  local current = {}

  for _, rel in ipairs(protected_core_files(root)) do
    current[rel] = true
    local expected = baseline.hashes[rel]
    local actual = vim.fn.sha256(read_binary(root .. "/" .. rel) or "")
    if not expected then
      violations[#violations + 1] = { kind = "added", path = rel }
    elseif actual ~= expected then
      violations[#violations + 1] = { kind = "modified", path = rel }
    end
  end

  for rel in pairs(baseline.hashes) do
    if not current[rel] then
      violations[#violations + 1] = { kind = "deleted", path = rel }
    end
  end

  table.sort(violations, function(a, b) return a.path < b.path end)
  return #violations == 0, violations, true, enforce
end

---Restore all tampered/deleted core files from persisted disk baseline and remove unauthorized additions.
---Refuses destructive restore in warn-only mode (unborn HEAD / dirty dev tree) unless `opts.force == true`.
---@param root? string
---@param opts? { force?: boolean }
---@return integer restored_count
function M.restore_core_baseline(root, opts)
  opts = opts or {}
  root = platform.normalize(root or M.config_root())
  local baseline = M.load_core_baseline(root)
  if not baseline then
    return 0
  end
  local ok, violations, _, enforce = M.check_core_integrity(root)
  if ok then
    return 0
  end
  if not enforce and not opts.force then
    return 0
  end
  local count = 0
  local quarantine_dir = nil
  local function ensure_quarantine()
    if not quarantine_dir then
      quarantine_dir = baseline_dir_for(root) .. "/quarantine/" .. os.date("%Y%m%d-%H%M%S")
    end
    return quarantine_dir
  end
  for _, v in ipairs(violations) do
    local abs = root .. "/" .. v.path
    if v.kind == "added" then
      -- Quarantine unexpected files under state dir before removing from core so manual user patches are never permanently lost
      copy_file_binary(abs, ensure_quarantine() .. "/" .. v.path)
      pcall(vim.fn.delete, abs)
      count = count + 1
    else
      if v.kind == "modified" and vim.fn.filereadable(abs) == 1 then
        copy_file_binary(abs, ensure_quarantine() .. "/" .. v.path)
      end
      if copy_file_binary(baseline.backup_dir .. "/" .. v.path, abs) then
        count = count + 1
      else
        vim.notify("aVim customize: failed to restore core file " .. v.path, vim.log.levels.ERROR)
      end
    end
  end
  if quarantine_dir then
    vim.notify("aVim customize: pre-restore core file(s) backed up to " .. quarantine_dir, vim.log.levels.INFO)
  end
  return count
end

---Explicitly accept the current core files on disk as the new clean baseline
---(useful after manual upgrades on non-git installations).
---@param root? string
---@return table baseline
function M.accept_core_baseline(root)
  return M.snapshot_core_baseline(root, { active_session = false })
end

---Fast synchronous Lua syntax check across all .lua files in lua/user/.
---@return boolean ok, { file: string, err: string }[] errors
function M.check_user_syntax()
  local errors = {}
  for _, file in ipairs(M.user_lua_files()) do
    local fn, err = loadfile(file)
    if not fn then
      errors[#errors + 1] = { file = file, err = tostring(err) }
    end
  end
  return #errors == 0, errors
end

---Run isolated, equivalent headless Neovim verification with timeout protection:
---  1. Enforces persisted core file integrity (restores tampered core files and fails)
---  2. Checks Lua syntax of all lua/user/**/*.lua
---  3. Runs scripts/verify-user.lua inside an isolated XDG data/state/cache/config environment:
---     recursively validates specs, executes plugin config() hooks, runs real avim.setup()
---@param on_done? fun(ok: boolean, detail: string)
---@param opts? { timeout_ms?: integer, auto_restore_core?: boolean }
function M.verify_headless(on_done, opts)
  opts = opts or {}
  local root = M.config_root()

  -- Gate 1: Persisted core integrity check (warn-only in unborn/dirty dev git repos)
  local core_ok, violations, _, enforce = M.check_core_integrity(root)
  local core_warn_paths = nil
  if not core_ok then
    local paths = {}
    for _, v in ipairs(violations) do
      paths[#paths + 1] = ("%s (%s)"):format(v.path, v.kind)
    end
    if not enforce then
      core_warn_paths = paths
      vim.notify(
        "aVim customize: core files changed in uncommitted git repo (warn-only, not auto-restored): "
          .. table.concat(paths, ", "),
        vim.log.levels.WARN
      )
    else
      if opts.auto_restore_core ~= false then
        M.restore_core_baseline(root)
        local detail = "Protected core file violation detected and restored: " .. table.concat(paths, ", ")
        vim.notify("aVim customize verify FAILED: " .. detail, vim.log.levels.ERROR)
        if on_done then
          on_done(false, detail)
        end
        return
      end
      local detail = "Protected core files differ from baseline: "
        .. table.concat(paths, ", ")
        .. " (run :AVimCustomizeRestore! to revert or :AVimCustomizeAcceptBaseline! to accept manual changes)"
      vim.notify("aVim customize verify FAILED: " .. detail, vim.log.levels.ERROR)
      if on_done then
        on_done(false, detail)
      end
      return
    end
  end

  -- Gate 2: Synchronous syntax check
  local syn_ok, syn_errs = M.check_user_syntax()
  if not syn_ok then
    local msgs = {}
    for _, e in ipairs(syn_errs) do
      msgs[#msgs + 1] = e.file .. ": " .. e.err
    end
    local detail = "Lua syntax error(s):\n" .. table.concat(msgs, "\n")
    vim.notify("aVim customize verify FAILED:\n" .. detail, vim.log.levels.ERROR)
    if on_done then
      on_done(false, detail)
    end
    return
  end

  -- Gate 3 & 4: Fully isolated XDG subprocess running scripts/verify-user.lua (preferring M.config_root())
  local udir = M.user_dir()
  local verifier = root .. "/scripts/verify-user.lua"
  if vim.fn.filereadable(verifier) == 0 then
    verifier = platform.config_root() .. "/scripts/verify-user.lua"
  end
  local baseline = M.load_core_baseline(root)
  -- Never execute a tampered working-tree verify-user.lua: if a baseline exists and its hash differs,
  -- run the trusted baseline backup copy instead so the gate cannot be spoofed even in warn-only repos.
  if baseline and baseline.hashes and baseline.hashes["scripts/verify-user.lua"] then
    local actual_vhash = vim.fn.sha256(read_binary(verifier) or "")
    local trusted_copy = baseline.backup_dir .. "/scripts/verify-user.lua"
    if actual_vhash ~= baseline.hashes["scripts/verify-user.lua"] and vim.fn.filereadable(trusted_copy) == 1 then
      verifier = trusted_copy
      vim.notify("aVim customize: working-tree scripts/verify-user.lua differs from baseline; running trusted baseline copy", vim.log.levels.WARN)
    end
  end
  if vim.fn.filereadable(verifier) == 0 then
    local detail = "verification script not found: " .. verifier
    vim.notify("aVim customize verify FAILED: " .. detail, vim.log.levels.ERROR)
    if on_done then
      on_done(false, detail)
    end
    return
  end
  local tmp_xdg = platform.normalize(vim.fn.tempname())
  vim.fn.mkdir(tmp_xdg .. "/data", "p")
  vim.fn.mkdir(tmp_xdg .. "/state", "p")
  vim.fn.mkdir(tmp_xdg .. "/cache", "p")
  vim.fn.mkdir(tmp_xdg .. "/config", "p")

  -- Scale outer timeout budget by actual verification steps (1 load/setup + N tests/*.lua per plugin)
  -- so inner per-step timeouts (8000ms) never trip the outer process timeout prematurely.
  local total_local_steps = 0
  local local_dir = udir .. "/local"
  if vim.fn.isdirectory(local_dir) == 1 then
    local uv = vim.uv or vim.loop
    local h = uv.fs_scandir(local_dir)
    if h then
      while true do
        local name, typ = uv.fs_scandir_next(h)
        if not name then break end
        if typ == "directory" and name:sub(1, 1) ~= "." and vim.fn.isdirectory(local_dir .. "/" .. name .. "/lua") == 1 then
          local tfiles = vim.fn.glob(local_dir .. "/" .. name .. "/tests/*.lua", false, true)
          total_local_steps = total_local_steps + 1 + #tfiles
        end
      end
    end
  end
  local timeout_ms = opts.timeout_ms or (10000 + total_local_steps * 9000)

  local check_siblings = (baseline and baseline.active_session == true) and "1" or "0"
  local lazy_root = platform.normalize(vim.fn.stdpath("data") .. "/lazy")

  local ok_sys, sys_err = pcall(
    vim.system,
    { vim.v.progpath, "--headless", "-u", "NONE", "-l", verifier },
    {
      text = true,
      timeout = timeout_ms,
      env = {
        NVIM_APPNAME = "avim-verify",
        XDG_DATA_HOME = tmp_xdg .. "/data",
        XDG_STATE_HOME = tmp_xdg .. "/state",
        XDG_CACHE_HOME = tmp_xdg .. "/cache",
        XDG_CONFIG_HOME = tmp_xdg .. "/config",
        AVIM_VERIFY_ROOT = root,
        AVIM_VERIFY_USER_DIR = udir,
        AVIM_VERIFY_LAZY_ROOT = lazy_root,
        AVIM_VERIFY_LOCAL_TIMEOUT = "8000",
        AVIM_VERIFY_CHECK_SIBLINGS = check_siblings,
      },
    },
    function(res)
      local out = ((res.stdout or "") .. "\n" .. (res.stderr or "")):gsub("\r\n", "\n")
      local timed_out = res.code == 124 or res.signal == 9 or res.signal == 15
      local passed = (not timed_out) and res.code == 0 and out:find("AVIM_USER_VERIFY_OK", 1, true) ~= nil
      vim.schedule(function()
        -- Delete temp XDG directory inside vim.schedule (not fast-event callback) to avoid E5560 leak!
        pcall(vim.fn.delete, tmp_xdg, "rf")
        if passed and core_warn_paths then
          vim.notify(
            ("aVim customize verify PASSED WITH WARNINGS (lua/user/ clean; core integrity warn-only with %d uncommitted change(s): %s)"):format(
              #core_warn_paths,
              table.concat(core_warn_paths, ", ")
            ),
            vim.log.levels.WARN
          )
        elseif passed then
          vim.notify("aVim customize verify PASSED (core intact, specs & config() valid, startup clean)", vim.log.levels.INFO)
        elseif timed_out then
          local trimmed = vim.trim(out)
          local detail = ("verification timed out after %dms"):format(timeout_ms)
          if trimmed ~= "" then
            local lines = vim.split(trimmed, "\n", { plain = true })
            local start_idx = math.max(1, #lines - 11)
            local tail = {}
            for i = start_idx, #lines do
              tail[#tail + 1] = lines[i]
            end
            detail = detail .. "\nLast output:\n" .. table.concat(tail, "\n")
          end
          vim.notify("aVim customize verify FAILED: " .. detail, vim.log.levels.ERROR)
          if on_done then
            on_done(false, detail)
          end
          return
        else
          vim.notify("aVim customize verify FAILED:\n" .. vim.trim(out), vim.log.levels.ERROR)
        end
        if on_done then
          on_done(passed, vim.trim(out))
        end
      end)
    end
  )
  if not ok_sys then
    pcall(vim.fn.delete, tmp_xdg, "rf")
    local detail = "failed to spawn headless verifier: " .. tostring(sys_err)
    vim.notify("aVim customize verify FAILED: " .. detail, vim.log.levels.ERROR)
    if on_done then
      on_done(false, detail)
    end
  end
end

---Render the bundled skills/avim-customize/SKILL.md with real paths (preferring M.config_root()).
---@return string
function M.render_skill()
  local root = M.config_root()
  local skill_path = root .. "/skills/avim-customize/SKILL.md"
  if vim.fn.filereadable(skill_path) == 0 then
    skill_path = platform.config_root() .. "/skills/avim-customize/SKILL.md"
  end
  if vim.fn.filereadable(skill_path) == 0 then
    return ""
  end
  local text = table.concat(vim.fn.readfile(skill_path), "\n")
  -- Use function replacement so literal `%` characters in root paths are never interpreted as captures
  return (text:gsub("<AVIM_ROOT>", function()
    return root
  end))
end

---Build a structured, guardrail-enforcing prompt embedding the rendered built-in Skill.
---@param request string
---@return string
function M.build_prompt(request)
  local root = M.config_root()
  local udir = M.user_dir()
  local skill_text = M.render_skill()
  local parts = {
    "You are customizing the user's aVim (Neovim 0.13+) configuration.",
    ("aVim config root: `%s`"):format(root),
    ("Allowed write directory (STRICT): `%s` (`config.lua`, `init.lua`, `plugins/*.lua`, and `local/**` only)."):format(udir),
    "Protected core files (`init.lua`, `lua/avim/**`, `scripts/**`, `skills/**`, `bin/**`, `vim/**`) are hash-verified against a persisted baseline and restored on violation during active sessions.",
    "",
  }
  if skill_text ~= "" then
    parts[#parts + 1] = skill_text
    parts[#parts + 1] = ""
  end
  parts[#parts + 1] = "User customization request:"
  parts[#parts + 1] = (request and request ~= "")
      and request
    or "(Ask the user what they want to configure or build in aVim.)"
  return table.concat(parts, "\n")
end

---Launch an AI configuration session in aVim's config_root with persisted core baseline, backup & auto-verify.
---@param request? string
---@param opts? { profile?: string, dry_run?: boolean, on_done?: fun(ok: boolean) }
---@return boolean
function M.start(request, opts)
  opts = opts or {}

  local function launch(req)
    if opts.dry_run then
      return true
    end

    -- Check existing core baseline BEFORE taking a new snapshot so unverified
    -- tampering from an abruptly-closed prior session is NEVER solidified as the new baseline.
    -- In unborn/dirty developer git repos, warn-only and never auto-revert uncommitted work.
    local root = M.config_root()
    local intact, violations, has_baseline, enforce = M.check_core_integrity(root)
    if has_baseline and not intact then
      local paths = {}
      for _, v in ipairs(violations) do
        paths[#paths + 1] = ("%s (%s)"):format(v.path, v.kind)
      end
      if enforce then
        M.restore_core_baseline(root)
        -- Re-bind active session to the current Neovim PID so this new session remains protected
        bind_core_session(root, true)
        vim.notify(
          "aVim customize: detected and restored unverified core tampering from a prior session: "
            .. table.concat(paths, ", "),
          vim.log.levels.ERROR
        )
      else
        -- Never absorb unverified core changes silently into the baseline; keep the existing persisted baseline
        -- until the user explicitly runs :AVimCustomizeAcceptBaseline! or :AVimCustomizeRestore!.
        vim.notify(
          "aVim customize: core files differ from persisted baseline in warn-only repo ("
            .. table.concat(paths, ", ")
            .. ") — keeping existing baseline (run :AVimCustomizeAcceptBaseline! to accept or :AVimCustomizeRestore! to revert)",
          vim.log.levels.WARN
        )
      end
    else
      M.snapshot_core_baseline(root, { active_session = true })
    end

    M.ensure_user_layer()
    local backup = M.backup_user_layer()
    local prompt = M.build_prompt(req or "")

    local ok, ab = pcall(require, "agent-buffer")
    if not ok or type(ab.spawn) ~= "function" then
      vim.notify("aVim customize: agent-buffer.nvim with spawn() is required", vim.log.levels.ERROR)
      return false
    end

    local bufnr, err = ab.spawn(opts.profile, {
      cwd = M.config_root(),
      prompt = prompt,
      submit = true,
      visible = true,
    })
    if not bufnr then
      vim.notify("aVim customize: failed to launch agent: " .. tostring(err), vim.log.levels.ERROR)
      return false
    end

    active_sessions[bufnr] = true
    vim.b[bufnr].avim_customize_session = true
    if backup then
      vim.notify("aVim customize: snapshot & persisted core baseline saved (auto-verifies on exit/close; :AVimCustomizeRollback to undo)", vim.log.levels.INFO)
    end
    return true
  end

  if request ~= nil then
    local res = launch(request)
    if opts.on_done then
      opts.on_done(res)
    end
    return res
  end

  vim.ui.input({ prompt = "Customize aVim with AI (describe change or plugin): " }, function(input)
    local res = false
    if input ~= nil then
      res = launch(input)
    end
    if opts.on_done then
      opts.on_done(res)
    end
  end)
  return false
end

local function trigger_post_session_verify(bufnr)
  if not bufnr or not active_sessions[bufnr] then
    return
  end
  active_sessions[bufnr] = nil
  if vim.api.nvim_buf_is_valid(bufnr) then
    vim.b[bufnr].avim_customize_session = nil
  end
  local root = M.config_root()
  M.verify_headless(function(passed)
    M.end_core_session(root)
    if not passed then
      vim.notify(
        "aVim customize gate: verification failed after Agent session ended — run :AVimCustomizeRollback to restore lua/user/",
        vim.log.levels.ERROR
      )
    end
  end, { auto_restore_core = true })
end

function M.setup()
  if not customize_wired then
    customize_wired = true
    local group = vim.api.nvim_create_augroup("avim_customize_gate", { clear = true })
    vim.api.nvim_create_autocmd("User", {
      group = group,
      pattern = "AgentBufferExit",
      callback = function(ev)
        trigger_post_session_verify(ev.data and ev.data.bufnr)
      end,
      desc = "Auto-verify core integrity and lua/user/ startup when Customize Agent exits",
    })
    vim.api.nvim_create_autocmd({ "BufWipeout", "BufDelete" }, {
      group = group,
      callback = function(ev)
        trigger_post_session_verify(ev.buf)
      end,
      desc = "Auto-verify even when user wipes/deletes Customize Agent buffer",
    })
    vim.api.nvim_create_autocmd("VimLeavePre", {
      group = group,
      callback = function()
        if next(active_sessions) ~= nil then
          M.end_core_session(M.config_root())
          active_sessions = {}
        end
      end,
      desc = "Mark customize session ended when Neovim exits so later dev edits stay warn-only",
    })
  end

  vim.api.nvim_create_user_command("AVimCustomize", function(cmd_opts)
    M.start(cmd_opts.args ~= "" and cmd_opts.args or nil)
  end, { nargs = "?", desc = "Customize aVim or author a local plugin with an AI Agent (isolated in lua/user/)" })

  vim.api.nvim_create_user_command("AVimCustomizeVerify", function()
    -- Manual verify reports core diffs without destructively reverting user edits;
    -- users can explicitly choose :AVimCustomizeRestore! or :AVimCustomizeAcceptBaseline!.
    M.verify_headless(nil, { auto_restore_core = false })
  end, { desc = "Verify persisted core integrity, plugin specs/config(), and isolated headless startup" })

  vim.api.nvim_create_user_command("AVimCustomizeRestore", function(cmd_opts)
    if not cmd_opts.bang then
      vim.notify("aVim customize: use :AVimCustomizeRestore! to explicitly restore protected core files from baseline", vim.log.levels.WARN)
      return
    end
    local count = M.restore_core_baseline(nil, { force = true })
    if count > 0 then
      vim.notify(("aVim customize: restored %d protected core file(s) from baseline"):format(count), vim.log.levels.INFO)
    else
      vim.notify("aVim customize: core files already match persisted baseline", vim.log.levels.INFO)
    end
  end, { bang = true, desc = "Explicitly restore protected core files from baseline (requires !)" })

  vim.api.nvim_create_user_command("AVimCustomizeAcceptBaseline", function(cmd_opts)
    if not cmd_opts.bang then
      vim.notify("aVim customize: use :AVimCustomizeAcceptBaseline! to accept current core files as the new baseline", vim.log.levels.WARN)
      return
    end
    M.accept_core_baseline()
    vim.notify("aVim customize: accepted current core files as the new integrity baseline", vim.log.levels.INFO)
  end, { bang = true, desc = "Accept current core files as the new integrity baseline (requires !)" })

  vim.api.nvim_create_user_command("AVimCustomizeRollback", function(cmd_opts)
    local ok, detail = M.restore_latest_backup({ undo = cmd_opts.bang })
    if ok then
      local action = cmd_opts.bang and "undid rollback from " or "restored lua/user/ from "
      vim.notify("aVim customize: " .. action .. detail, vim.log.levels.INFO)
    else
      vim.notify("aVim customize: " .. detail, vim.log.levels.WARN)
    end
  end, { bang = true, desc = "Restore lua/user/ from previous backup snapshot (! = undo last rollback)" })

  vim.api.nvim_create_user_command("AVimCustomizeEdit", function()
    local init_file = M.ensure_user_layer()
    vim.cmd.edit(vim.fn.fnameescape(init_file))
  end, { desc = "Open lua/user/init.lua directly in a native buffer" })

  keymaps.map_default("n", "<leader>aU", "<cmd>AVimCustomize<cr>", { desc = "aVim: customize config/plugins with AI" })
end

return M

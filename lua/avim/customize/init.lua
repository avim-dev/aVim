-- AI-driven self-configuration for aVim (:AVimCustomize).
-- Real guardrails:
--   1. Persistent per-root core integrity baseline (SHA-256 + byte backups on disk, survives restarts)
--   2. Full recursive binary-safe lua/user/ backup & undoable rollback (preserves non-Lua files)
--   3. Isolated headless verification (isolated XDG env, recursive plugin specs, executes config(), timeout)
--   4. Automatic post-exit verification on BOTH AgentBufferExit AND BufWipeout/BufDelete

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

local function backups_root()
  local dir = platform.state_dir() .. "/user-backups"
  if vim.fn.isdirectory(dir) == 0 then
    vim.fn.mkdir(dir, "p")
  end
  return dir
end

---Per-root persistent baseline directory (keyed by SHA-256 of root, zero cross-root collisions).
---@param root? string
---@return string
local function baseline_dir_for(root)
  root = platform.normalize(root or M.config_root())
  local key = vim.fn.sha256(root:lower()):sub(1, 16)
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
    if norm:match("%-pre%-rollback$") then
      pre_rb[#pre_rb + 1] = norm
    else
      regular[#regular + 1] = norm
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
  copy_tree(udir, dest_root)
  if tag ~= "pre-rollback" then
    last_restored_snap = nil
  end
  prune_backups()
  return dest_root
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
    local udir = M.user_dir()
    if vim.fn.isdirectory(udir) == 1 then
      vim.fn.delete(udir, "rf")
    end
    vim.fn.mkdir(udir .. "/plugins", "p")
    copy_tree(target, udir)
    pcall(vim.fn.delete, target, "rf")
    last_restored_snap = nil
    return true, target
  end

  for i = #entries, 1, -1 do
    local norm = platform.normalize(entries[i])
    local base = vim.fs.basename(norm)
    if not norm:match("%-pre%-rollback$") then
      if not last_restored_snap or base < last_restored_snap then
        target = norm
        break
      end
    end
  end
  if not target then
    if last_restored_snap then
      return false, "already at oldest backup snapshot (use :AVimCustomizeRollback! to undo last rollback)"
    end
    return false, "no lua/user/ backup snapshots found"
  end

  M.backup_user_layer("pre-rollback")

  local udir = M.user_dir()
  if vim.fn.isdirectory(udir) == 1 then
    vim.fn.delete(udir, "rf")
  end
  vim.fn.mkdir(udir .. "/plugins", "p")
  copy_tree(target, udir)
  last_restored_snap = vim.fs.basename(target)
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
  local git_exe = platform.resolve_executable("git")
  if not git_exe then
    return { state = "none", head = nil }
  end
  local res = vim.system({ git_exe, "-C", root, "rev-parse", "HEAD" }, { text = true }):wait()
  if res.code ~= 0 or not res.stdout or vim.trim(res.stdout) == "" then
    return { state = "unborn", head = nil }
  end
  local head = vim.trim(res.stdout)
  local st_cmd = { git_exe, "-C", root, "status", "--porcelain=v1", "--", "init.lua" }
  for _, sub in ipairs(PROTECTED_DIRS) do
    st_cmd[#st_cmd + 1] = sub
  end
  local st = vim.system(st_cmd, { text = true }):wait()
  if st.code == 0 and vim.trim(st.stdout or "") == "" then
    return { state = "clean", head = head }
  end
  return { state = "dirty", head = head }
end

---Load persisted core baseline manifest from disk for a config root (survives restarts!).
---@param root? string
---@return table|nil
function M.load_core_baseline(root)
  root = platform.normalize(root or M.config_root())
  local bdir = baseline_dir_for(root)
  local manifest_path = bdir .. "/manifest.json"
  if vim.fn.filereadable(manifest_path) == 0 then
    return nil
  end
  local ok_r, lines = pcall(vim.fn.readfile, manifest_path)
  if not ok_r or not lines or #lines == 0 then
    return nil
  end
  local ok_j, decoded = pcall(vim.json.decode, table.concat(lines, "\n"))
  if not ok_j or type(decoded) ~= "table" or type(decoded.hashes) ~= "table" then
    return nil
  end
  if platform.normalize(decoded.root or "") ~= root then
    return nil
  end
  local inferred_state = decoded.git_state or (decoded.git_head and "clean" or "none")
  local active_session = decoded.active_session ~= false
  return {
    root = root,
    git_head = decoded.git_head,
    git_state = inferred_state,
    active_session = active_session,
    hashes = decoded.hashes,
    backup_dir = bdir .. "/files",
  }
end

---Mark the persisted core baseline session as cleanly closed (`active_session = false`).
---Once closed, subsequent manual uncommitted git edits by a developer are treated as warn-only
---and will never be auto-reverted by :AVimCustomizeVerify.
---@param root? string
function M.end_core_session(root)
  root = platform.normalize(root or M.config_root())
  local bdir = baseline_dir_for(root)
  local manifest_path = bdir .. "/manifest.json"
  if vim.fn.filereadable(manifest_path) == 0 then
    return
  end
  local ok_r, lines = pcall(vim.fn.readfile, manifest_path)
  if not ok_r or not lines or #lines == 0 then
    return
  end
  local ok_j, decoded = pcall(vim.json.decode, table.concat(lines, "\n"))
  if not ok_j or type(decoded) ~= "table" then
    return
  end
  decoded.active_session = false
  pcall(vim.fn.writefile, { vim.json.encode(decoded) }, manifest_path)
end

---Persist SHA-256 hashes, git repo state/HEAD, session flag, and byte-exact backups of protected core files.
---@param root? string
---@param opts? { active_session?: boolean }
---@return table baseline
function M.snapshot_core_baseline(root, opts)
  opts = opts or {}
  root = platform.normalize(root or M.config_root())
  local bdir = baseline_dir_for(root)
  local files_dir = bdir .. "/files"
  if vim.fn.isdirectory(bdir) == 1 then
    vim.fn.delete(bdir, "rf")
  end
  vim.fn.mkdir(files_dir, "p")

  local hashes = {}
  for _, rel in ipairs(protected_core_files(root)) do
    local abs = root .. "/" .. rel
    local data = read_binary(abs) or ""
    hashes[rel] = vim.fn.sha256(data)
    copy_file_binary(abs, files_dir .. "/" .. rel)
  end

  local repo = git_repo_state(root)
  local active_session = opts.active_session ~= false
  local manifest = {
    version = 4,
    root = root,
    git_head = repo.head,
    git_state = repo.state,
    active_session = active_session,
    created_at = os.time(),
    hashes = hashes,
  }
  vim.fn.writefile({ vim.json.encode(manifest) }, bdir .. "/manifest.json")

  return {
    root = root,
    git_head = repo.head,
    git_state = repo.state,
    active_session = active_session,
    hashes = hashes,
    backup_dir = files_dir,
  }
end

---Check whether any protected core file was modified, added, or deleted.
--- - If aVim's git HEAD commit changed (e.g. after `git pull` or initial commit), refreshes the baseline.
--- - If the git repo has no commits yet (`unborn`), was already `dirty` when snapshotted, OR is currently
---   `dirty` while NO AI Customize session is active (`active_session == false`), returns `enforce = false`
---   (warn-only) so uncommitted developer edits are NEVER auto-reverted or deleted.
--- - While an AI Customize session IS active (including after an abrupt quit), enforces full restoration
---   back to the pre-session snapshot (even on a clean repo).
---@param root? string
---@return boolean ok, { kind: string, path: string }[] violations, boolean has_baseline, boolean enforce
function M.check_core_integrity(root)
  root = platform.normalize(root or M.config_root())
  local baseline = M.load_core_baseline(root)
  if not baseline then
    return true, {}, false, true
  end

  local repo = git_repo_state(root)

  -- Detect legitimate aVim git upgrade (HEAD changed) OR transition from unborn -> committed repo
  if repo.head and ((baseline.git_head and repo.head ~= baseline.git_head) or baseline.git_state == "unborn") then
    local refreshed = M.snapshot_core_baseline(root, { active_session = baseline.active_session })
    vim.notify(
      ("aVim customize: detected aVim git commit change (%s -> %s), refreshed core integrity baseline"):format(
        baseline.git_head and baseline.git_head:sub(1, 7) or "unborn",
        repo.head:sub(1, 7)
      ),
      vim.log.levels.INFO
    )
    return true, {}, true, refreshed.git_state == "clean" and refreshed.active_session
  end

  local enforce = repo.state ~= "unborn"
    and baseline.git_state ~= "unborn"
    and baseline.git_state ~= "dirty"
    and not (repo.state == "dirty" and not baseline.active_session)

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
  for _, v in ipairs(violations) do
    local abs = root .. "/" .. v.path
    if v.kind == "added" then
      pcall(vim.fn.delete, abs)
      count = count + 1
    else
      if copy_file_binary(baseline.backup_dir .. "/" .. v.path, abs) then
        count = count + 1
      end
    end
  end
  return count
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
  if not core_ok then
    local paths = {}
    for _, v in ipairs(violations) do
      paths[#paths + 1] = ("%s (%s)"):format(v.path, v.kind)
    end
    if not enforce then
      vim.notify(
        "aVim customize: core files changed in uncommitted git repo (warn-only, not auto-restored): "
          .. table.concat(paths, ", "),
        vim.log.levels.WARN
      )
    else
      if opts.auto_restore_core ~= false then
        M.restore_core_baseline(root)
      end
      local detail = "Protected core file violation detected and restored: " .. table.concat(paths, ", ")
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
  local tmp_xdg = platform.normalize(vim.fn.tempname())
  vim.fn.mkdir(tmp_xdg .. "/data", "p")
  vim.fn.mkdir(tmp_xdg .. "/state", "p")
  vim.fn.mkdir(tmp_xdg .. "/cache", "p")
  vim.fn.mkdir(tmp_xdg .. "/config", "p")

  local ok_sys, sys_err = pcall(
    vim.system,
    { vim.v.progpath, "--headless", "-u", "NONE", "-l", verifier },
    {
      text = true,
      timeout = opts.timeout_ms or 10000,
      env = {
        NVIM_APPNAME = "avim-verify",
        XDG_DATA_HOME = tmp_xdg .. "/data",
        XDG_STATE_HOME = tmp_xdg .. "/state",
        XDG_CACHE_HOME = tmp_xdg .. "/cache",
        XDG_CONFIG_HOME = tmp_xdg .. "/config",
        AVIM_VERIFY_ROOT = root,
        AVIM_VERIFY_USER_DIR = udir,
      },
    },
    function(res)
      local out = ((res.stdout or "") .. "\n" .. (res.stderr or "")):gsub("\r\n", "\n")
      local passed = res.code == 0 and out:find("AVIM_USER_VERIFY_OK", 1, true) ~= nil
      vim.schedule(function()
        -- Delete temp XDG directory inside vim.schedule (not fast-event callback) to avoid E5560 leak!
        pcall(vim.fn.delete, tmp_xdg, "rf")
        if passed then
          vim.notify("aVim customize verify PASSED (core intact, specs & config() valid, startup clean)", vim.log.levels.INFO)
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
  return (text:gsub("<AVIM_ROOT>", root))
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
    ("Allowed write directory (STRICT): `%s` (`config.lua`, `init.lua`, and `plugins/*.lua` only)."):format(udir),
    "Protected core files (`init.lua`, `lua/avim/**`) are hash-verified across sessions and automatically restored on violation.",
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
        vim.notify(
          "aVim customize: detected and restored unverified core tampering from a prior session: "
            .. table.concat(paths, ", "),
          vim.log.levels.ERROR
        )
      else
        -- Human developer's local uncommitted edits made outside any AI session: preserve & re-baseline!
        M.snapshot_core_baseline(root, { active_session = true })
        vim.notify(
          "aVim customize: preserved local uncommitted core edits as pre-session baseline: "
            .. table.concat(paths, ", "),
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
  end

  vim.api.nvim_create_user_command("AVimCustomize", function(cmd_opts)
    M.start(cmd_opts.args ~= "" and cmd_opts.args or nil)
  end, { nargs = "?", desc = "Customize aVim or author a local plugin with an AI Agent (isolated in lua/user/)" })

  vim.api.nvim_create_user_command("AVimCustomizeVerify", function()
    M.verify_headless()
  end, { desc = "Verify persisted core integrity, plugin specs/config(), and isolated headless startup" })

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

  vim.keymap.set("n", "<leader>aU", "<cmd>AVimCustomize<cr>", { desc = "aVim: customize config/plugins with AI" })
end

return M

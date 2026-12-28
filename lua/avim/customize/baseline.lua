-- Lightweight Git-native core integrity guardrail for :AVimCustomize.
-- Git installations check core paths directly against HEAD via `git status --porcelain=v1 -z`
-- (reusing `avim.core.git.parse_porcelain_z`) and restore only when an active Customize session
-- started clean (or explicitly forced via :AVimCustomizeRestore!).
-- Non-git / tarball installations stay honestly read-only with zero duplicated hash-baseline machinery.

local git = require("avim.core.git")
local platform = require("avim.core.platform")

local M = {}

local PROTECTED_ARGS = { "init.lua", "lua/avim", "scripts", "skills", "bin", "vim" }

-- Per-root in-memory session tracking: { active = boolean, started_clean = boolean }
local live_sessions = {}

local function is_git_install(root)
  if vim.fn.isdirectory(root .. "/.git") == 0 and vim.fn.filereadable(root .. "/.git") == 0 then
    return false, false
  end
  local ok_h, head_out, _, head_res = git.run(root, { "rev-parse", "HEAD" }, { timeout = 5000 })
  if not head_res then
    return false, false
  end
  local has_head = ok_h and vim.trim(head_out) ~= ""
  return true, has_head
end

local function parse_git_core_status(root)
  local args = { "status", "--porcelain=v1", "-z", "-uall", "--" }
  for _, p in ipairs(PROTECTED_ARGS) do
    args[#args + 1] = p
  end
  local ok_st, out, err_out = git.run(root, args, { text = false, timeout = 5000 })
  if not ok_st then
    local detail = vim.trim(tostring(err_out or "git status failed"))
    return {}, false, detail ~= "" and detail or "git status failed"
  end
  if type(out) ~= "string" or out == "" then
    return {}, true, nil
  end

  local violations = {}
  for _, entry in ipairs(git.parse_porcelain_z(out)) do
    local x, y = entry.xy:sub(1, 1), entry.xy:sub(2, 2)
    if entry.path ~= "" then
      local kind = "modified"
      if entry.old_path or x == "R" or y == "R" or x == "C" or y == "C" then
        kind = "renamed"
      elseif entry.untracked or x == "A" then
        kind = "added"
      elseif x == "D" or y == "D" then
        kind = "deleted"
      end
      violations[#violations + 1] = {
        kind = kind,
        path = entry.path,
        old_path = entry.old_path,
        staged = x ~= " " and x ~= "?",
      }
    end
  end
  table.sort(violations, function(a, b) return a.path < b.path end)
  return violations, true, nil
end

---Save a recovery patch (diff against HEAD + copies of untracked added core files) before restoring core files.
---@param root string
---@param violations table[]
---@return string|nil recovery_dir
local function save_recovery_patch(root, violations)
  local uv = vim.uv or vim.loop
  local stamp = ("%s-%d"):format(os.date("%Y%m%d-%H%M%S"), math.floor((uv.hrtime() % 1000000000) / 1000))
  local rec_dir = platform.state_dir() .. "/core-restore-patches/" .. stamp
  local saved_any = false

  local diff_args = { "diff", "HEAD", "--" }
  for _, p in ipairs(PROTECTED_ARGS) do
    diff_args[#diff_args + 1] = p
  end
  local ok_d, diff_out = git.run(root, diff_args, { text = false, timeout = 5000 })
  if ok_d and type(diff_out) == "string" and diff_out ~= "" then
    vim.fn.mkdir(rec_dir, "p")
    local fd = uv.fs_open(rec_dir .. "/core.patch", "w", 420)
    if fd then
      uv.fs_write(fd, diff_out, 0)
      uv.fs_close(fd)
      saved_any = true
    end
  end

  for _, v in ipairs(violations) do
    if v.kind == "added" then
      local src = root .. "/" .. v.path
      if vim.fn.filereadable(src) == 1 then
        local dst = rec_dir .. "/added/" .. v.path
        vim.fn.mkdir(vim.fs.dirname(dst), "p")
        if uv.fs_copyfile(src, dst) ~= nil then
          saved_any = true
        end
      end
    end
  end

  return saved_any and rec_dir or nil
end

---Return a concise `git diff --stat` summary over protected core paths (nil on non-git or clean tree).
---@param root string
---@return string|nil
function M.git_diff_stat(root)
  root = platform.normalize(root)
  local is_git, has_head = is_git_install(root)
  if not is_git or not has_head then
    return nil
  end
  local args = { "diff", "--stat", "HEAD", "--" }
  for _, p in ipairs(PROTECTED_ARGS) do
    args[#args + 1] = p
  end
  local ok_d, out = git.run(root, args, { timeout = 5000 })
  if ok_d and type(out) == "string" and vim.trim(out) ~= "" then
    local lines = vim.split(vim.trim(out):gsub("\r\n", "\n"), "\n", { plain = true })
    if #lines > 8 then
      local kept = {}
      for i = 1, 6 do kept[#kept + 1] = lines[i] end
      kept[#kept + 1] = (" ... (%d more files)"):format(#lines - 7)
      kept[#kept + 1] = lines[#lines]
      return table.concat(kept, "\n")
    end
    return table.concat(lines, "\n")
  end
  return nil
end

---Return lightweight baseline metadata for callers (`customize/init.lua`).
---@param root string
---@return table|nil
function M.load_core_baseline(root)
  root = platform.normalize(root)
  local sess = live_sessions[platform.path_key(root)]
  local is_git, has_head = is_git_install(root)
  if not is_git then
    return nil
  end
  return {
    mode = "git",
    root = root,
    has_head = has_head,
    active_session = sess ~= nil and sess.active == true,
    started_clean = sess ~= nil and sess.started_clean == true,
  }
end

---Start or end an in-memory Customize session for a config root.
---@param root string
---@param active boolean
---@return boolean
function M.bind_core_session(root, active)
  M.snapshot_core_baseline(root, { active_session = active })
  return true
end

function M.end_core_session(root)
  M.bind_core_session(root, false)
end

---Record whether protected core paths started clean before a Customize session.
---@param root string
---@param opts? { active_session?: boolean }
---@return table baseline
function M.snapshot_core_baseline(root, opts)
  opts = opts or {}
  root = platform.normalize(root)
  local active = opts.active_session ~= false
  local is_git, has_head = is_git_install(root)
  local viols, ok_st = {}, false
  if is_git and has_head then
    viols, ok_st = parse_git_core_status(root)
  end
  local clean = is_git and has_head and ok_st == true and #viols == 0
  if active then
    live_sessions[platform.path_key(root)] = { active = true, started_clean = clean }
  else
    live_sessions[platform.path_key(root)] = nil
  end
  return {
    mode = is_git and "git" or "non_git",
    root = root,
    has_head = has_head,
    active_session = active,
    started_clean = clean,
  }
end

---Check whether any protected core file differs from Git HEAD.
---@param root string
---@return boolean ok, { kind: string, path: string }[] violations, boolean has_baseline, boolean enforce, string|nil check_error
function M.check_core_integrity(root)
  root = platform.normalize(root)
  local sess = live_sessions[platform.path_key(root)]
  local is_git, has_head = is_git_install(root)
  if not is_git then
    return true, {}, false, false, nil
  end
  local viols, ok_st, st_err = parse_git_core_status(root)
  if not ok_st then
    return false, {}, true, false, st_err or "git status failed"
  end
  if not has_head then
    return #viols == 0, viols, true, false, nil
  end
  local enforce = sess ~= nil and sess.active == true and sess.started_clean == true
  return #viols == 0, viols, true, enforce, nil
end

---Restore modified/deleted/added core files via native Git (saving a recovery patch first).
---@param root string
---@param opts? { force?: boolean }
---@return integer restored_count, string|nil reason, table[] remaining, string|nil recovery_dir
function M.restore_core_baseline(root, opts)
  opts = opts or {}
  root = platform.normalize(root)
  local is_git, has_head = is_git_install(root)
  if not is_git or not has_head then
    if opts.force then
      vim.notify(
        "aVim customize: automatic core restore requires a git installation",
        vim.log.levels.WARN
      )
    end
    return 0, "non_git", {}, nil
  end

  local ok, violations, _, enforce, check_err = M.check_core_integrity(root)
  if check_err then
    vim.notify("aVim customize: cannot verify core integrity via git: " .. tostring(check_err), vim.log.levels.ERROR)
    return 0, "git_error", {}, nil
  end
  if ok or (not enforce and not opts.force) then
    return 0, nil, {}, nil
  end

  local recovery_dir = save_recovery_patch(root, violations)

  local count = 0
  for _, v in ipairs(violations) do
    if v.kind == "added" then
      local reset_ok = true
      if v.staged then
        reset_ok = git.run(root, { "reset", "HEAD", "--", v.path }, { timeout = 5000 })
      end
      local abs = root .. "/" .. v.path
      local del_ok = true
      if vim.fn.filereadable(abs) == 1 then
        local ok_d, d_res = pcall(vim.fn.delete, abs)
        del_ok = ok_d and d_res == 0
      end
      if reset_ok and del_ok then
        count = count + 1
      else
        vim.notify("aVim customize: failed to remove added core file " .. v.path, vim.log.levels.ERROR)
      end
    elseif v.kind == "renamed" then
      local step_ok = true
      if v.staged then
        step_ok = git.run(root, { "reset", "HEAD", "--", v.path }, { timeout = 5000 }) and step_ok
      end
      if git.run(root, { "cat-file", "-e", "HEAD:" .. v.path }, { timeout = 5000 }) then
        step_ok = git.run(root, { "checkout", "HEAD", "--", v.path }, { timeout = 5000 }) and step_ok
      else
        local abs = root .. "/" .. v.path
        if vim.fn.filereadable(abs) == 1 then
          local ok_d, d_res = pcall(vim.fn.delete, abs)
          step_ok = (ok_d and d_res == 0) and step_ok
        end
      end
      if v.old_path and v.old_path ~= "" then
        step_ok = git.run(root, { "reset", "HEAD", "--", v.old_path }, { timeout = 5000 }) and step_ok
        step_ok = git.run(root, { "checkout", "HEAD", "--", v.old_path }, { timeout = 5000 }) and step_ok
      end
      if step_ok then
        count = count + 1
      else
        vim.notify("aVim customize: failed to restore renamed core file " .. v.path, vim.log.levels.ERROR)
      end
    else
      if v.staged then
        git.run(root, { "reset", "HEAD", "--", v.path }, { timeout = 5000 })
      end
      local ok_co = git.run(root, { "checkout", "HEAD", "--", v.path }, { timeout = 5000 })
      if ok_co then
        count = count + 1
      else
        vim.notify("aVim customize: git checkout failed for " .. v.path, vim.log.levels.ERROR)
      end
    end
  end

  local remaining, ok_rem = parse_git_core_status(root)
  if not ok_rem or #remaining > 0 then
    return count, "restore_incomplete", remaining, recovery_dir
  end
  return count, nil, {}, recovery_dir
end

return M

local M = {}

M.is_windows = vim.fn.has("win32") == 1 or vim.fn.has("win64") == 1
M.is_macos = vim.fn.has("macunix") == 1
M.is_linux = not M.is_windows and not M.is_macos

---Normalize path separators to forward slashes, preserving UNC roots (//server/share),
---POSIX root (/), and Windows drive roots (C:/).
---@param path string
---@return string
function M.normalize(path)
  local norm = path:gsub("\\", "/")
  local is_unc = norm:sub(1, 2) == "//"
  norm = norm:gsub("/+", "/")
  if is_unc then
    norm = "/" .. norm
  end
  if norm == "/" or norm:match("^%a:/$") then
    return norm
  end
  return (norm:gsub("/+$", ""))
end

---Canonical comparison key for a path (case-insensitive on Windows, case-sensitive on POSIX).
---@param path string
---@return string
function M.path_key(path)
  local norm = M.normalize(path)
  return M.is_windows and norm:lower() or norm
end

---Check whether `child` equals `root` or lies strictly inside `root` (handles `/` and Windows drive roots like `C:/`).
---@param child string
---@param root string
---@return boolean
function M.is_subpath(child, root)
  local c = M.path_key(child)
  local r = M.path_key(root)
  if c == r then
    return true
  end
  local prefix = r:sub(-1) == "/" and r or (r .. "/")
  return c:sub(1, #prefix) == prefix
end

---Resolve the absolute root directory of this aVim configuration repository.
---@return string
function M.config_root()
  local source = debug.getinfo(1, "S").source
  if source:sub(1, 1) == "@" then
    local file = M.normalize(vim.fn.fnamemodify(source:sub(2), ":p"))
    -- <root>/lua/avim/core/platform.lua -> <root>
    local root = file:match("^(.*)/lua/avim/core/platform%.lua$")
    if root then
      return root
    end
  end
  return M.normalize(vim.fn.fnamemodify(vim.fn.stdpath("config"), ":p"))
end

---Resolve the isolated user customization directory (single source of truth across init, lazy, customize).
---Respects `vim.g.avim_user_dir` override, then `config_root` / `vim.g.avim_config_root`, then `M.config_root()`.
---@param config_root? string
---@return string
function M.user_dir(config_root)
  local override = vim.g.avim_user_dir
  if type(override) == "string" and override ~= "" then
    return M.normalize(override)
  end
  local base = config_root
  if type(base) ~= "string" or base == "" then
    local root_override = vim.g.avim_config_root
    base = (type(root_override) == "string" and root_override ~= "") and M.normalize(root_override) or M.config_root()
  else
    base = M.normalize(base)
  end
  return base .. "/lua/user"
end

---Find a sibling plugin directory next to aVim (useful for local multi-repo setups).
---@param name string
---@return string|nil
function M.sibling_dir(name)
  local root = M.config_root()
  local parent = vim.fs.dirname(root)
  if not parent or parent == "" then
    return nil
  end
  local candidate = M.normalize(parent .. "/" .. name)
  if vim.fn.isdirectory(candidate) == 1 then
    return candidate
  end
  return nil
end

---Return the aVim persistent state directory path without creating it (read-only).
---@return string
function M.state_dir_path()
  local override = vim.g.avim_state_dir
  if type(override) == "string" and override ~= "" then
    return M.normalize(override)
  end
  return M.normalize(vim.fn.stdpath("state") .. "/avim")
end

---Return the aVim persistent state directory (outside any project git repo), creating it if needed.
---@return string
function M.state_dir()
  local dir = M.state_dir_path()
  if vim.fn.isdirectory(dir) == 0 then
    vim.fn.mkdir(dir, "p")
  end
  return dir
end

-- Single-pass PATH executable index (avoids 300ms repeated Windows PATH scans on cold start).
local cached_path_env = nil
local path_index = nil

local function build_path_index()
  local env_path = vim.env.PATH or ""
  if path_index and cached_path_env == env_path then
    return path_index
  end
  cached_path_env = env_path
  path_index = {}

  local uv = vim.uv or vim.loop
  local sep = M.is_windows and ";" or ":"
  for dir in env_path:gmatch("[^" .. sep .. "]+") do
    local clean = dir:gsub('^"(.*)"$', "%1")
    if clean ~= "" then
      local handle = uv.fs_scandir(clean)
      if handle then
        while true do
          local name, typ = uv.fs_scandir_next(handle)
          if not name then
            break
          end
          if typ == "file" or typ == "link" or typ == nil then
            local full = M.normalize(clean .. "/" .. name)
            local key = M.is_windows and name:lower() or name
            local is_vscode_copilot_shim = M.is_windows
              and key:match("^copilot") ~= nil
              and full:lower():find("copilot%-shim/", 1, false) ~= nil
            if not is_vscode_copilot_shim and not path_index[key] then
              if M.is_windows then
                path_index[key] = full
              else
                -- On POSIX, verify regular file (following symlinks) has at least one execute bit (0111 = 0x49)
                local st = uv.fs_stat(full)
                if st and st.type == "file" and st.mode and bit.band(st.mode, 0x49) ~= 0 then
                  path_index[key] = full
                end
              end
            end
          end
        end
      end
    end
  end
  return path_index
end

---Check whether an executable exists on PATH (O(1) cached lookup).
---On Windows, prioritizes directly spawnable extensions (.exe/.cmd/.bat/.com) and skips
---extensionless POSIX shims (such as `nodejs\npm`) which CreateProcess cannot execute.
---@param cmd string
---@return string|nil
function M.resolve_executable(cmd)
  if type(cmd) ~= "string" or cmd == "" then
    return nil
  end
  -- Explicit path (absolute or relative with separator)
  if cmd:find("[/\\]") then
    if M.is_windows then
      local lower = cmd:lower()
      local win_exts = { ".exe", ".cmd", ".bat", ".com" }
      local has_win_ext = false
      for _, ext in ipairs(win_exts) do
        if lower:sub(-#ext) == ext then
          has_win_ext = true
          break
        end
      end
      if not has_win_ext then
        for _, ext in ipairs(win_exts) do
          if vim.fn.executable(cmd .. ext) == 1 then
            return M.normalize(cmd .. ext)
          end
        end
      end
    end
    return vim.fn.executable(cmd) == 1 and M.normalize(vim.fn.exepath(cmd)) or nil
  end

  local idx = build_path_index()
  local key = M.is_windows and cmd:lower() or cmd

  if M.is_windows then
    local win_exts = { ".exe", ".cmd", ".bat", ".com" }
    local has_win_ext = false
    for _, ext in ipairs(win_exts) do
      if key:sub(-#ext) == ext then
        has_win_ext = true
        break
      end
    end
    -- Always prefer real Windows executable extensions; never return an unspawnable extensionless POSIX shim
    if not has_win_ext then
      for _, ext in ipairs(win_exts) do
        if idx[key .. ext] then
          return idx[key .. ext]
        end
      end
      return nil
    end
    return idx[key]
  end

  return idx[key]
end

---Expand home directory (~) portably.
---@param path string
---@return string
function M.expand_home(path)
  return M.normalize(vim.fn.expand(path))
end

---Open a file safely in `win` (default current window), reusing an already-open buffer for that path
---instead of calling `:edit` again (avoids E37 or silent confirm-save on unsaved buffers).
---@param path string
---@param win? integer
---@return integer bufnr
function M.open_file(path, win)
  local abs = M.normalize(vim.fn.fnamemodify(path, ":p"))
  local target_key = M.path_key(abs)
  local target_win = (win and vim.api.nvim_win_is_valid(win)) and win or vim.api.nvim_get_current_win()

  local existing = nil
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_valid(b) then
      local bname = vim.api.nvim_buf_get_name(b)
      if bname ~= "" and M.path_key(bname) == target_key then
        existing = b
        break
      end
    end
  end

  if existing then
    if not vim.api.nvim_buf_is_loaded(existing) and vim.fn.filereadable(abs) == 1 then
      pcall(vim.fn.bufload, existing)
    end
    if vim.api.nvim_win_get_buf(target_win) ~= existing then
      local ok_set = pcall(vim.api.nvim_win_set_buf, target_win, existing)
      if not ok_set then
        vim.cmd("split")
        pcall(vim.api.nvim_win_set_buf, vim.api.nvim_get_current_win(), existing)
      end
    end
    return existing
  end

  vim.api.nvim_win_call(target_win, function()
    vim.cmd.edit(vim.fn.fnameescape(abs))
  end)
  return vim.api.nvim_win_get_buf(target_win)
end

---Atomically write `lines` (string[] or single string) to `target` via sibling temp file + rename.
---Verifies `vim.fn.writefile` returns 0 so disk/permission errors are never silently ignored.
---@param target string
---@param lines string|string[]
---@return boolean ok
function M.write_file_atomic(target, lines)
  local payload = type(lines) == "table" and lines or { tostring(lines) }
  local uv = vim.uv or vim.loop
  local tmp = target .. ".tmp-" .. tostring(uv.hrtime()) .. "-" .. tostring(vim.fn.getpid())
  local ok_w, wres = pcall(vim.fn.writefile, payload, tmp)
  if not ok_w or wres ~= 0 then
    pcall(vim.fn.delete, tmp)
    return false
  end
  if uv.fs_rename(tmp, target) then
    return true
  end
  pcall(vim.fn.delete, tmp)
  local ok_fb, fb_res = pcall(vim.fn.writefile, payload, target)
  return ok_fb and fb_res == 0
end

return M

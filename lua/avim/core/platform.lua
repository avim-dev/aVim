local M = {}

M.is_windows = vim.fn.has("win32") == 1 or vim.fn.has("win64") == 1
M.is_macos = vim.fn.has("macunix") == 1
M.is_linux = vim.fn.has("linux") == 1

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

---Find a sibling plugin directory next to aVim (resolves symlinks/junctions for local multi-repo setups).
---@param name string
---@return string|nil
function M.sibling_dir(name)
  local root = M.config_root()
  local uv = vim.uv or vim.loop
  if uv and type(uv.fs_realpath) == "function" then
    local real = uv.fs_realpath(root)
    if type(real) == "string" and real ~= "" then
      real = real:gsub("^\\\\%?\\", "")
      root = M.normalize(real)
    end
  end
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

---Invalidate the cached PATH executable index so newly installed CLIs are discovered immediately.
function M.invalidate_path_cache()
  cached_path_env = nil
  path_index = nil
end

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
            -- VS Code ships a stub `copilot-shim/copilot.exe` on Windows PATH that is not the standalone GitHub Copilot CLI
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

---Resolve the host `lazy.nvim` plugin directory across sibling, explicit env override,
---isolated `bin/avim` appname (`<data_parent>/<appname>[-data]/lazy`), and standard `stdpath("data")/lazy`.
---@param avim_root? string
---@param override? string
---@return string
function M.resolve_lazy_root(avim_root, override)
  if type(override) == "string" and override ~= "" then
    return M.normalize(override)
  end
  local std_data = M.normalize(vim.fn.stdpath("data"))
  local root = avim_root and M.normalize(avim_root) or M.config_root()
  local appname = vim.fs.basename(root)
  local data_parent = vim.fs.dirname(std_data)
  if appname and appname ~= "" and data_parent and data_parent ~= "" then
    local isolated = M.normalize(data_parent .. "/" .. (M.is_windows and (appname .. "-data") or appname) .. "/lazy")
    if vim.fn.isdirectory(isolated) == 1 then
      return isolated
    end
  end
  return M.normalize(std_data .. "/lazy")
end

return M

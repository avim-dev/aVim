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
            local key = M.is_windows and name:lower() or name
            if not path_index[key] then
              path_index[key] = clean .. (M.is_windows and "\\" or "/") .. name
            end
          end
        end
      end
    end
  end
  return path_index
end

---Check whether an executable exists on PATH (O(1) cached lookup).
---On Windows, prioritizes executable extensions (.exe/.cmd/.bat/.com/.ps1) over extensionless
---POSIX shims (such as `nodejs\npm`) which CreateProcess cannot execute.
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
      local win_exts = { ".exe", ".cmd", ".bat", ".com", ".ps1" }
      local has_win_ext = false
      for _, ext in ipairs(win_exts) do
        if lower:sub(-#ext) == ext then
          has_win_ext = true
          break
        end
      end
      if not has_win_ext then
        for _, ext in ipairs(win_exts) do
          if vim.fn.filereadable(cmd .. ext) == 1 then
            return cmd .. ext
          end
        end
      end
    end
    return vim.fn.executable(cmd) == 1 and vim.fn.exepath(cmd) or nil
  end

  local idx = build_path_index()
  local key = M.is_windows and cmd:lower() or cmd

  if M.is_windows then
    local win_exts = { ".exe", ".cmd", ".bat", ".com", ".ps1" }
    local has_win_ext = false
    for _, ext in ipairs(win_exts) do
      if key:sub(-#ext) == ext then
        has_win_ext = true
        break
      end
    end
    -- Always prefer real Windows executable extensions over extensionless POSIX shims (e.g. npm vs npm.cmd)
    if not has_win_ext then
      for _, ext in ipairs(win_exts) do
        if idx[key .. ext] then
          return idx[key .. ext]
        end
      end
    end
    if idx[key] then
      return idx[key]
    end
    return nil
  end

  return idx[key]
end

---Expand home directory (~) portably.
---@param path string
---@return string
function M.expand_home(path)
  return M.normalize(vim.fn.expand(path))
end

return M

-- Project root, display naming, standard project document paths, and optional avim.workspace bridge.
-- Keeps `avim.core.platform` strictly limited to OS/path/PATH primitives while ensuring modules
-- never force-load `avim.workspace` when `modules.workspace = false`.

local platform = require("avim.core.platform")

local M = {}

local STANDARD_FILES = {
  spec = "spec.md",
  uat = "uat.md",
}

---Return the loaded `avim.workspace` module table if enabled/loaded (nil otherwise).
---@return table|nil
function M.workspace()
  local ws = package.loaded["avim.workspace"]
  return type(ws) == "table" and ws or nil
end

---Invalidate cached workspace cwd/root state when `avim.workspace` is loaded.
function M.invalidate_cache()
  local ws = M.workspace()
  if ws and type(ws.invalidate_cache) == "function" then
    ws.invalidate_cache()
  end
end

---Return the active workspace root only when `avim.workspace` is already loaded (nil otherwise).
---@param start_path? string
---@return string|nil
function M.workspace_root(start_path)
  local ws = M.workspace()
  if ws and type(ws.root) == "function" then
    return ws.root(start_path)
  end
  return nil
end

---Return the cached project display name (zero filesystem work on statusline redraw).
---@return string
function M.cached_name()
  local ws = M.workspace()
  if ws and type(ws.cached_name) == "function" then
    return ws.cached_name()
  end
  return M.display_name(vim.fn.getcwd())
end

---Walk upward from `start_path` (or cwd) to the nearest `.git` entry; falls back to the normalized start path.
---@param start_path? string
---@return string
function M.find_git_root(start_path)
  local base = platform.normalize(start_path or vim.fn.getcwd())
  local found = vim.fs.find(".git", { path = base, upward = true })
  if found and found[1] then
    return platform.normalize(vim.fs.dirname(found[1]))
  end
  return base
end

---Canonical short display name for a directory path (single naming rule shared with `avim.workspace`).
---@param path string
---@return string
function M.display_name(path)
  local norm = platform.normalize(path)
  local base = vim.fs.basename(norm)
  if type(base) == "string" and base ~= "" then
    return base
  end
  return norm
end

---Resolve project root without forcing `avim.workspace` to load when `modules.workspace = false`.
---@param start_path? string
---@return string
function M.root(start_path)
  local ws_root = M.workspace_root(start_path)
  if ws_root then
    return ws_root
  end
  return M.find_git_root(start_path)
end

---Resolve a short project display name without forcing `avim.workspace` to load.
---@param root? string
---@return string
function M.name(root)
  local ws = M.workspace()
  if ws and type(ws.name) == "function" then
    return ws.name(root)
  end
  return M.display_name(M.root(root))
end

---Canonical path for a standard project document (`"spec"` -> `spec.md`, `"uat"` -> `uat.md`).
---Shared directly by `avim.workspace` and callers when `modules.workspace = false`.
---@param kind "spec"|"uat"
---@param root? string
---@return string
function M.file(kind, root)
  local fname = STANDARD_FILES[kind] or (tostring(kind) .. ".md")
  return M.root(root) .. "/" .. fname
end

---Format `full_path` relative to `root` (case-safe on Windows), falling back to `fnamemodify(":~:.")`.
---@param full_path string
---@param root? string
---@return string
function M.relative_path(full_path, root)
  if type(full_path) ~= "string" or full_path == "" then
    return "[No Name]"
  end
  local norm = platform.normalize(full_path)
  local norm_root = platform.normalize(root or M.root())
  local prefix = norm_root:sub(-1) == "/" and norm_root or (norm_root .. "/")
  if platform.path_key(norm):sub(1, #prefix) == platform.path_key(prefix) then
    return norm:sub(#prefix + 1)
  end
  return vim.fn.fnamemodify(full_path, ":~:.")
end

return M

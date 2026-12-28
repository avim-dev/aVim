-- Read-only cross-platform environment preflight for the aVim Setup Kit (avim-setup.md).
-- Prints structured JSON to stdout so both humans and CLI coding Agents can inspect
-- OS, Neovim version, git, existing Neovim config, installed CLI Agents, and LSP binaries.
-- Run: nvim --headless -u NONE -l scripts/preflight.lua

local script = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p"):gsub("\\", "/")
local avim_root = script:match("^(.*)/scripts/preflight%.lua$")
if not avim_root then
  io.stderr:write("aVim preflight: failed to resolve repository root\n")
  os.exit(1)
end

vim.opt.rtp:prepend(avim_root)

local platform = require("avim.core.platform")
local agent = require("avim.agent")
local diagnostics = require("avim.review.diagnostics")

-- Mount sibling or already-installed lazy agent-buffer.nvim so preflight reads the runtime's profile list.
local lazy_ab = platform.resolve_lazy_root(avim_root) .. "/agent-buffer.nvim"
local ab_dir = platform.sibling_dir("agent-buffer.nvim")
  or (vim.fn.isdirectory(lazy_ab .. "/lua") == 1 and lazy_ab or nil)
if ab_dir then
  vim.opt.rtp:prepend(ab_dir)
  local ok_ab, ab = pcall(require, "agent-buffer")
  if ok_ab and type(ab) == "table" and type(ab.setup) == "function" then
    pcall(ab.setup, {})
  end
end

local os_name = platform.is_windows and "windows"
  or (platform.is_macos and "macos" or "linux")

local ver = vim.version()
local ver_str = ("%d.%d.%d"):format(ver.major or 0, ver.minor or 0, ver.patch or 0)

local std_cfg = platform.normalize(vim.fn.stdpath("config"))
local std_cfg_init = std_cfg .. "/init.lua"
local std_cfg_vim = std_cfg .. "/init.vim"

local ab = package.loaded["agent-buffer"]
local cli_candidates = agent.profiles()
if #cli_candidates == 0 then
  -- Day-0 fallback before lazy.nvim has cloned agent-buffer.nvim
  cli_candidates = { "claude", "codex", "opencode", "pi", "copilot", "agy" }
end

local has_runtime_resolver = type(ab) == "table" and type(ab.runnable_profiles) == "function"
local runnable_set = {}
if has_runtime_resolver then
  for _, rname in ipairs(ab.runnable_profiles() or {}) do
    runnable_set[rname] = true
  end
end

local detected_clis = {}
local cli_paths = {}
for _, name in ipairs(cli_candidates) do
  local prof = (type(ab) == "table" and type(ab.profile) == "function") and ab.profile(name) or nil
  local cmd_bin = (type(prof) == "table" and type(prof.cmd) == "table" and type(prof.cmd[1]) == "string")
      and prof.cmd[1]
    or name
  local exe = platform.resolve_executable(cmd_bin)
  local is_runnable = has_runtime_resolver and (runnable_set[name] == true) or (exe ~= nil)
  if is_runnable then
    detected_clis[#detected_clis + 1] = name
    cli_paths[name] = exe or cmd_bin
  end
end

local detected_lsps = {}
for _, entry in ipairs(diagnostics.builtin_lsp_binaries()) do
  if platform.resolve_executable(entry.bin) then
    detected_lsps[#detected_lsps + 1] = entry.name
  end
end

local report = {
  os = os_name,
  nvim_version = ver_str,
  nvim_ok = vim.fn.has("nvim-0.13") == 1,
  git = platform.resolve_executable("git"),
  avim_root = avim_root,
  launcher = avim_root .. (platform.is_windows and "/bin/avim.cmd" or "/bin/avim"),
  existing_nvim_config = {
    path = std_cfg,
    exists = vim.fn.filereadable(std_cfg_init) == 1 or vim.fn.filereadable(std_cfg_vim) == 1,
  },
  user_config_exists = vim.fn.filereadable(avim_root .. "/lua/user/config.lua") == 1,
  cli_agents = {
    detected = detected_clis,
    paths = cli_paths,
  },
  lsp_servers = detected_lsps,
}

io.stdout:write(vim.json.encode(report) .. "\n")
os.exit(0)

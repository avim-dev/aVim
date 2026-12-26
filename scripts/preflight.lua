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

local os_name = platform.is_windows and "windows"
  or (vim.fn.has("mac") == 1 and "macos" or "linux")

local ver = vim.version()
local ver_str = ("%d.%d.%d"):format(ver.major or 0, ver.minor or 0, ver.patch or 0)

local std_cfg = platform.normalize(vim.fn.stdpath("config"))
local std_cfg_init = std_cfg .. "/init.lua"
local std_cfg_vim = std_cfg .. "/init.vim"

local detected_clis = {}
local cli_paths = {}
for _, name in ipairs(agent.BUILTIN_PROFILES) do
  local exe = platform.resolve_executable(name)
  if exe then
    detected_clis[#detected_clis + 1] = name
    cli_paths[name] = exe
  end
end

local lsp_bins = {
  { name = "lua_ls", bin = "lua-language-server" },
  { name = "basedpyright", bin = "basedpyright-langserver" },
  { name = "pyright", bin = "pyright-langserver" },
  { name = "ts_ls", bin = "typescript-language-server" },
  { name = "gopls", bin = "gopls" },
  { name = "rust_analyzer", bin = "rust-analyzer" },
  { name = "clangd", bin = "clangd" },
}
local detected_lsps = {}
for _, entry in ipairs(lsp_bins) do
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

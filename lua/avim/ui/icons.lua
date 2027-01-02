-- Single cohesive icon provider for all aVim UI surfaces (Dashboard, Statusline, WinBar, Explorer).
-- Uses crisp Nerd Font glyphs by default (matching LazyVim/modern terminals) with automatic Unicode fallback
-- when `vim.g.have_nerd_font == false`. Resolves per-filetype colored icons via `mini.icons` or
-- `nvim-web-devicons` when available, without hard-requiring either.

local M = {}

local NERD = {
  -- Dashboard actions
  continue = "󰑐",
  agent = "󰚩",
  workflow = "󰣪",
  spec = "󰈙",
  review = "",
  uat = "󰙨",
  explorer = "󰙅",
  files = "",
  project = "󰉋",
  mode = "󰌌",
  settings = "",
  menu = "󰋖",
  quit = "",

  -- Statusline / WinBar / Explorer chrome
  branch = "",
  diff_add = "",
  diff_mod = "",
  diff_del = "",
  lsp = "",
  err = "",
  warn = "",
  agent_on = "󰚩",
  agent_off = "󱚧",
  watch = "󰈈",
  clock = "󰥔",
  file = "󰈚",
  folder = "",
  folder_open = "",
  folder_empty = "",
  folder_empty_open = "",
  arrow_closed = "",
  arrow_open = "",
  modified = "●",
  readonly = "",
  git_unstaged = "",
  git_staged = "✓",
  git_unmerged = "",
  git_renamed = "➜",
  git_untracked = "★",
  git_deleted = "",
  git_ignored = "◌",
}

local UNICODE = {
  continue = "↻",
  agent = "◆",
  workflow = "◈",
  spec = "▤",
  review = "±",
  uat = "⚑",
  explorer = "☰",
  files = "⌕",
  project = "▣",
  mode = "⌨",
  settings = "⚙",
  menu = "?",
  quit = "✕",

  branch = "⎇",
  diff_add = "+",
  diff_mod = "~",
  diff_del = "-",
  lsp = "⚙",
  err = "✕",
  warn = "▲",
  agent_on = "◆",
  agent_off = "◇",
  watch = "◎",
  clock = "◷",
  file = "▪",
  folder = "▸",
  folder_open = "▾",
  folder_empty = "▸",
  folder_empty_open = "▾",
  arrow_closed = "▸",
  arrow_open = "▾",
  modified = "●",
  readonly = "RO",
  git_unstaged = "●",
  git_staged = "✓",
  git_unmerged = "!",
  git_renamed = "➜",
  git_untracked = "+",
  git_deleted = "−",
  git_ignored = "·",
}

---Whether Nerd Font glyphs are enabled (defaults to true; set `vim.g.have_nerd_font = false` for plain Unicode).
---@return boolean
function M.use_nerd()
  return vim.g.have_nerd_font ~= false
end

---Look up a semantic UI glyph by key.
---@param key string
---@return string
function M.get(key)
  local set = M.use_nerd() and NERD or UNICODE
  return set[key] or UNICODE[key] or ""
end

---Return the full active icon table for Explorer / UI consumers.
---@return table<string, string>
function M.all()
  return M.use_nerd() and NERD or UNICODE
end

---Resolve a filetype/filename icon and optional highlight group via `mini.icons` or `nvim-web-devicons`.
---@param path? string
---@param filetype? string
---@return string glyph, string|nil hl
function M.file_icon(path, filetype)
  if not M.use_nerd() then
    return UNICODE.file, nil
  end
  local mi = package.loaded["mini.icons"]
  if not mi then
    local ok_m, loaded = pcall(require, "mini.icons")
    if ok_m and type(loaded) == "table" then
      mi = loaded
    end
  end
  if mi and type(mi.get) == "function" then
    if type(path) == "string" and path ~= "" then
      local ok_g, glyph, hl = pcall(mi.get, "file", path)
      if ok_g and type(glyph) == "string" and glyph ~= "" then
        return glyph, hl
      end
    end
    if type(filetype) == "string" and filetype ~= "" then
      local ok_f, glyph, hl = pcall(mi.get, "filetype", filetype)
      if ok_f and type(glyph) == "string" and glyph ~= "" then
        return glyph, hl
      end
    end
  end
  local devicons = package.loaded["nvim-web-devicons"]
  if devicons and type(devicons.get_icon) == "function" and type(path) == "string" and path ~= "" then
    local fname = vim.fn.fnamemodify(path, ":t")
    local ext = vim.fn.fnamemodify(path, ":e")
    local ok_d, glyph, hl = pcall(devicons.get_icon, fname, ext, { default = true })
    if ok_d and type(glyph) == "string" and glyph ~= "" then
      return glyph, hl
    end
  end
  return NERD.file, nil
end

return M

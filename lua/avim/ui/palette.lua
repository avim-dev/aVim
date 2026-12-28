-- Pure semantic highlight palette and window chrome for aVim UI surfaces.
-- Dynamically harmonizes AVim* groups (borders, wordmark, winbar, statusline, Explorer sidebar)
-- with the active colorscheme (preferring `loong.active_palette()` when loong.nvim is active)
-- using `default = true` so explicit user highlight overrides always win and the skin stays swappable.

local icons = require("avim.ui.icons")

local M = {}

local SEMANTIC_LINKS = {
  AVimBrand = "Title",
  AVimTitle = "Title",
  AVimSubtitle = "Comment",
  AVimSection = "Directory",
  AVimKey = "Constant",
  AVimLabel = "Normal",
  AVimMuted = "Comment",
  AVimBorder = "FloatBorder",
  AVimBadgeActive = "DiagnosticOk",
  AVimBadgeGate = "DiagnosticWarn",
  AVimBadgeError = "DiagnosticError",
  AVimStatusProject = "Directory",
  AVimStatusAgent = "DiagnosticOk",
  AVimStatusWorkflow = "DiagnosticWarn",
  AVimStatusMuted = "Comment",
  AVimStatusDiagErr = "DiagnosticError",
  AVimStatusDiagWarn = "DiagnosticWarn",
}

local function set_default_hl(name, spec)
  spec.default = true
  vim.api.nvim_set_hl(0, name, spec)
end

local function loong_palette()
  local ok, loong = pcall(require, "loong")
  if ok and type(loong) == "table" and type(loong.active_palette) == "function" then
    local p = loong.active_palette()
    if type(p) == "table" then
      return p
    end
  end
  return nil
end

local function loong_components_active()
  local comp = package.loaded["loong.components"]
  return type(comp) == "table" and type(comp.is_active) == "function" and comp.is_active() == true
end

---Apply global window chrome without clobbering loong.nvim's meander/lattice split borders.
---Lives strictly inside `avim.ui.palette` so all visual styling stays cohesive and toggleable via `modules.theme`.
function M.apply_chrome()
  local cur = vim.opt.fillchars:get()
  local merged = vim.tbl_extend("force", {}, cur, {
    eob = " ",
    diff = "╱",
    fold = " ",
    foldopen = icons.get("arrow_open"),
    foldclose = icons.get("arrow_closed"),
  })
  -- When loong's component layer is active, preserve its meander/lattice/ice/gap split separators.
  if not loong_components_active() then
    local border_defaults = {
      vert = "│",
      horiz = "─",
      horizup = "┴",
      horizdown = "┬",
      vertleft = "┤",
      vertright = "├",
      verthoriz = "┼",
    }
    for k, v in pairs(border_defaults) do
      if merged[k] == nil or merged[k] == "" then
        merged[k] = v
      end
    end
  end
  vim.opt.fillchars = merged

  if vim.fn.exists("+winborder") == 1 then
    local ok_info, info = pcall(vim.api.nvim_get_option_info2, "winborder", {})
    if not (ok_info and type(info) == "table" and info.was_set) then
      vim.opt.winborder = "rounded"
    end
  end
end

---Apply all AVim* semantic highlights harmonized with the active colorscheme.
function M.apply()
  M.apply_chrome()
  local is_light = vim.o.background == "light"
  local lp = loong_palette()

  for group, target in pairs(SEMANTIC_LINKS) do
    vim.api.nvim_set_hl(0, group, { link = target, default = true })
  end

  local normal_hl = vim.api.nvim_get_hl(0, { name = "Normal", link = false }) or {}
  local stl_hl = vim.api.nvim_get_hl(0, { name = "StatusLine", link = false }) or {}
  local wb_hl = vim.api.nvim_get_hl(0, { name = "WinBar", link = false }) or {}
  local sep_hl = vim.api.nvim_get_hl(0, { name = "WinSeparator", link = false }) or {}
  local float_hl = vim.api.nvim_get_hl(0, { name = "FloatBorder", link = false }) or {}
  local title_hl = vim.api.nvim_get_hl(0, { name = "Title", link = false }) or {}

  -- Guarantee crisp, visible pane borders even when a colorscheme leaves WinSeparator dim or unset
  local border_fg = (lp and lp.border) or float_hl.fg or (is_light and 0x94a3b8 or 0x4b5263)
  if not sep_hl.fg or sep_hl.fg == normal_hl.bg then
    vim.api.nvim_set_hl(0, "WinSeparator", { fg = border_fg, bg = normal_hl.bg })
  end
  set_default_hl("AVimCardBorder", { fg = border_fg })

  -- Signature aVim wordmark matching assets/logo.svg (mint-green -> teal -> cyan A + crisp VIM)
  local word_fg = (lp and lp.fg) or normal_hl.fg or (is_light and "#111827" or "#F8FAFC")
  local accent_fg = (lp and (lp.ui_primary or lp.gold or lp.accent)) or title_hl.fg or (is_light and "#0F766E" or "#34D17F")
  local shadow_fg = (lp and lp.muted2) or (is_light and "#94A3B8" or "#3B4252")
  set_default_hl("AVimBrandGreen", { fg = "#5CF086", bold = true })
  set_default_hl("AVimBrandTeal", { fg = "#24D198", bold = true })
  set_default_hl("AVimBrandCyan", { fg = "#06B4CF", bold = true })
  set_default_hl("AVimBrandAccent", { fg = accent_fg, bold = true })
  set_default_hl("AVimBrandShadow", { fg = shadow_fg })
  set_default_hl("AVimBrandWord", { fg = word_fg, bold = true })

  -- Grounded 3-tier statusline matching loong.lualine (`a` emblem -> `b` surface -> `c` bg_alt)
  local stl_bg = (lp and lp.bg_alt) or stl_hl.bg or (is_light and "#E2E8F0" or "#121114")
  local stl_fg = (lp and lp.fg) or stl_hl.fg or (is_light and "#0F172A" or "#E2E8F0")
  local stl_muted = (lp and lp.muted) or (is_light and "#64748B" or "#7C8599")
  local stl_sep = (lp and lp.border) or (is_light and "#CBD5E1" or "#2C3242")
  local stl_pill_bg = (lp and (lp.surface or lp.surface2)) or (is_light and "#CBD5E1" or "#24283B")

  set_default_hl("AVimStatusBar", { fg = stl_fg, bg = stl_bg })
  set_default_hl("AVimStatusBarMuted", { fg = stl_muted, bg = stl_bg })
  set_default_hl("AVimStatusBarSep", { fg = stl_sep, bg = stl_bg })
  set_default_hl("AVimStatusProjBar", {
    fg = (lp and (lp.ui_primary or lp.gold)) or accent_fg,
    bg = stl_pill_bg,
    bold = true,
  })
  set_default_hl("AVimStatusBranch", {
    fg = (lp and lp.green_bright) or (is_light and "#0F766E" or "#34D17F"),
    bg = stl_pill_bg,
    bold = true,
  })
  set_default_hl("AVimStatusDiffAdd", { fg = (lp and lp.green_bright) or (is_light and "#15803D" or "#4ADE80"), bg = stl_bg })
  set_default_hl("AVimStatusDiffMod", { fg = (lp and lp.amber) or (is_light and "#B45309" or "#FBBF24"), bg = stl_bg })
  set_default_hl("AVimStatusDiffDel", { fg = (lp and lp.red) or (is_light and "#B91C1C" or "#F87171"), bg = stl_bg })
  set_default_hl("AVimStatusLsp", { fg = (lp and lp.blue) or (is_light and "#0369A1" or "#38BDF8"), bg = stl_bg })
  set_default_hl("AVimStatusPos", { fg = stl_fg, bg = stl_pill_bg, bold = true })
  set_default_hl("AVimStatusAgentBar", { fg = (lp and lp.green_bright) or (is_light and "#15803D" or "#4ADE80"), bg = stl_bg, bold = true })
  set_default_hl("AVimStatusWfBar", { fg = (lp and lp.gold) or (is_light and "#B45309" or "#FBBF24"), bg = stl_bg, bold = true })
  set_default_hl("AVimStatusErrBar", { fg = (lp and lp.red) or (is_light and "#B91C1C" or "#F87171"), bg = stl_bg, bold = true })
  set_default_hl("AVimStatusWarnBar", { fg = (lp and lp.amber) or (is_light and "#B45309" or "#FBBF24"), bg = stl_bg, bold = true })

  -- Focused vs unfocused pane WinBar headers
  local bar_bg = (lp and lp.surface) or wb_hl.bg or stl_pill_bg
  local bar_nc_bg = (lp and lp.bg_alt) or normal_hl.bg or (is_light and "#F3F4F6" or "#12141B")
  local bar_fg = (lp and lp.fg) or stl_fg
  local bar_nc_fg = (lp and lp.muted) or "#64748B"
  set_default_hl("AVimWinbar", { fg = bar_fg, bg = bar_bg, bold = true })
  set_default_hl("AVimWinbarNC", { fg = bar_nc_fg, bg = bar_nc_bg })
  set_default_hl("AVimWinbarAccent", { fg = accent_fg, bg = bar_bg, bold = true })
  set_default_hl("AVimWinbarAgent", { fg = (lp and lp.green_bright) or "#5CF086", bg = bar_bg, bold = true })

  -- Fallback statusline mode pills when loong.statusline is unavailable (offline / modules.theme = false)
  local pill_fg = (lp and lp.bg) or (is_light and "#FFFFFF" or "#0F1117")
  set_default_hl("AVimStatusMode", { fg = pill_fg, bg = (lp and (lp.ui_emblem or lp.red_bright)) or accent_fg, bold = true })
  set_default_hl("AVimStatusModeInsert", { fg = pill_fg, bg = (lp and lp.green_bright) or "#38BDF8", bold = true })
  set_default_hl("AVimStatusModeVisual", { fg = pill_fg, bg = (lp and (lp.ui_visual or lp.gold)) or "#C084FC", bold = true })
  set_default_hl("AVimStatusModeTerminal", { fg = pill_fg, bg = (lp and (lp.ui_terminal or lp.cyan)) or "#4ADE80", bold = true })
  set_default_hl("AVimStatusModeCommand", { fg = pill_fg, bg = (lp and lp.blue) or "#FBBF24", bold = true })
  set_default_hl("AVimStatusModeReplace", { fg = pill_fg, bg = (lp and lp.red) or "#F87171", bold = true })

  -- Brand highlight emblems for the CLI Agent Dock (tuned for dark and light/paper themes)
  set_default_hl("AVimAgentClaude", { fg = is_light and "#B45309" or "#E07B53", bold = true })
  set_default_hl("AVimAgentCodex", { fg = is_light and "#0F766E" or "#10A37F", bold = true })
  set_default_hl("AVimAgentOpenCode", { fg = is_light and "#1D4ED8" or "#93C5FD", bold = true })
  set_default_hl("AVimAgentAgy", { fg = is_light and "#0D9488" or "#24D198", bold = true })
  set_default_hl("AVimAgentGemini", { fg = is_light and "#2563EB" or "#60A5FA", bold = true })
  set_default_hl("AVimAgentCopilot", { fg = is_light and "#6D28D9" or "#A78BFA", bold = true })
  set_default_hl("AVimAgentPi", { fg = is_light and "#B45309" or "#F59E0B", bold = true })
  set_default_hl("AVimAgentAider", { fg = is_light and "#3F6212" or "#84CC16", bold = true })
  set_default_hl("AVimAgentQwen", { fg = is_light and "#4338CA" or "#818CF8", bold = true })
  set_default_hl("AVimAgentKimi", { fg = is_light and "#0369A1" or "#38BDF8", bold = true })
  set_default_hl("AVimAgentGoose", { fg = is_light and "#C2410C" or "#FB923C", bold = true })
  set_default_hl("AVimAgentAmp", { fg = is_light and "#BE123C" or "#FB7185", bold = true })
  set_default_hl("AVimAgentKiro", { fg = is_light and "#7E22CE" or "#C084FC", bold = true })
  set_default_hl("AVimAgentCursor", { fg = is_light and "#0E7490" or "#67E8F9", bold = true })
  set_default_hl("AVimAgentCustom", { fg = accent_fg, bold = true })

  -- Canvas-matched sidebar surfaces so dynamic-height top/bottom rounded cards float cleanly with zero corner bleed
  if normal_hl.bg ~= nil then
    local canvas_bg = (lp and lp.bg) or normal_hl.bg
    set_default_hl("AVimDockNormal", { fg = word_fg, bg = canvas_bg })
    set_default_hl("AVimDockNormalNC", { fg = stl_muted, bg = canvas_bg })
    set_default_hl("AVimDockEndOfBuffer", { fg = canvas_bg, bg = canvas_bg })
    set_default_hl("AVimCardTitleAgent", { fg = (lp and lp.green_bright) or "#5CF086", bg = canvas_bg, bold = true })

    vim.api.nvim_set_hl(0, "NvimTreeNormal", { fg = word_fg, bg = canvas_bg })
    vim.api.nvim_set_hl(0, "NvimTreeNormalNC", { fg = stl_muted, bg = canvas_bg })
    vim.api.nvim_set_hl(0, "NvimTreeEndOfBuffer", { fg = canvas_bg, bg = canvas_bg })
    vim.api.nvim_set_hl(0, "NvimTreeWinSeparator", { fg = border_fg, bg = canvas_bg })
  else
    set_default_hl("AVimDockNormal", { link = "Normal" })
    set_default_hl("AVimDockNormalNC", { link = "NormalNC" })
    set_default_hl("AVimDockEndOfBuffer", { link = "EndOfBuffer" })
    set_default_hl("AVimCardTitleAgent", { fg = "#5CF086", bold = true })
  end
end

return M

-- Pure semantic highlight links and window chrome for aVim UI surfaces.
-- When loong.nvim is active, `avim/plugins/loong.lua` derives AVim* UI groups from loong's resolved
-- palette via its public `on_highlights` hook; this module declares `default = true` links to standard
-- Vim highlight groups plus aVim's signature wordmark & CLI brand emblems so any third-party
-- colorscheme works cleanly with zero loong coupling.

local icons = require("avim.ui.icons")

local M = {}

local SEMANTIC_LINKS = {
  AVimBrand = "Title",
  AVimTitle = "Title",
  AVimLabel = "Normal",
  AVimBorder = "FloatBorder",
  AVimCardBorder = "FloatBorder",
  AVimFloatBorder = "FloatBorder",
  AVimFloatBorderActive = "Title",
  AVimFloatTitle = "FloatTitle",
  AVimFloatFooter = "FloatFooter",
  AVimDialogBtnSel = "Title",
  AVimDialogBtnSelDanger = "DiagnosticError",
  AVimDialogBtnSelOk = "DiagnosticOk",
  AVimDialogKey = "Title",
  AVimDialogKeyDanger = "DiagnosticError",
  AVimDialogKeyOk = "DiagnosticOk",
  AVimDialogCursor = "NormalFloat",
  AVimBadgeActive = "DiagnosticOk",
  AVimBadgeGate = "DiagnosticWarn",
  AVimBadgeError = "DiagnosticError",
  AVimAgentBusyBright = "DiagnosticOk",
  AVimAgentBusyDim = "DiagnosticHint",
  AVimStatusProject = "Directory",
  AVimStatusAgent = "DiagnosticOk",
  AVimStatusWorkflow = "DiagnosticWarn",
  AVimStatusMuted = "Comment",
  AVimStatusDiagErr = "DiagnosticError",
  AVimStatusDiagWarn = "DiagnosticWarn",
  AVimSubtle = "NonText",
  AVimBrandAccent = "Title",
  AVimBrandShadow = "NonText",
  AVimBrandWord = "Normal",
  AVimSubtitleWord = "Normal",
  AVimSubtitleSlash = "NonText",
  AVimSelectBorder = "Title",
  AVimSelectBg = "CursorLine",
  AVimSelectKey = "DiagnosticOk",
  AVimSelectSep = "Title",
  AVimSelectLabel = "Title",
  AVimSelectDesc = "NonText",
  AVimTimelineTitle = "Directory",
  AVimTimelineLine = "FloatBorder",
  AVimTimelineDot = "Title",
  AVimTimelineYear = "Directory",
  AVimTimelineFuture = "Keyword",
  AVimTimelineFutureItalic = "Keyword",
  AVimQuoteMuted = "Comment",
  AVimQuoteAccent = "Directory",
  AVimCatMuted = "Comment",
  AVimCatZzz = "NonText",
  AVimSettingsTabActive = "Title",
  AVimSettingsTab = "Pmenu",
  AVimSettingsTabKey = "Title",
  AVimSettingsNavSel = "PmenuSel",
  AVimSettingsNavItem = "NormalSB",
  AVimSettingsNavMuted = "NonText",
  AVimSettingsSwitchOn = "DiagnosticOk",
  AVimSettingsSwitchOff = "NonText",
  AVimSettingsValue = "NormalFloat",
  AVimSettingsValueAccent = "DiagnosticOk",
  AVimStatusBar = "StatusLine",
  AVimStatusBarMuted = "StatusLineNC",
  AVimStatusBarSep = "WinSeparator",
  AVimStatusProjBar = "TabLineSel",
  AVimStatusBranch = "DiagnosticOk",
  AVimStatusDiffAdd = "DiagnosticOk",
  AVimStatusDiffMod = "DiagnosticWarn",
  AVimStatusDiffDel = "DiagnosticError",
  AVimStatusLsp = "DiagnosticInfo",
  AVimStatusPos = "TabLineSel",
  AVimStatusAgentBar = "DiagnosticOk",
  AVimStatusWfBar = "DiagnosticWarn",
  AVimStatusErrBar = "DiagnosticError",
  AVimStatusWarnBar = "DiagnosticWarn",
  AVimStatusMode = "TabLineSel",
  AVimStatusModeInsert = "DiffAdd",
  AVimStatusModeVisual = "Visual",
  AVimStatusModeTerminal = "DiffChange",
  AVimStatusModeCommand = "Search",
  AVimStatusModeReplace = "DiffDelete",
  AVimWinbar = "WinBar",
  AVimWinbarNC = "WinBarNC",
  AVimWinbarAccent = "Title",
  AVimWinbarAgent = "DiagnosticOk",
  AVimWinbarAgentNormal = "AVimStatusMode",
  AVimWinbarAgentSpawn = "Title",
  AVimWinbarAgentBusyBright = "DiagnosticOk",
  AVimWinbarAgentBusyDim = "DiagnosticHint",
  AVimWinbarAgentDone = "DiagnosticOk",
  AVimWinbarAgentErr = "DiagnosticError",
  AVimWinbarPillSpawn = "Title",
  AVimWinbarPillBusyBright = "DiagnosticOk",
  AVimWinbarPillBusyDim = "DiagnosticHint",
  AVimWinbarPillDone = "DiagnosticOk",
  AVimWinbarPillErr = "DiagnosticError",
  AVimWinbarNCSpawn = "WinBarNC",
  AVimWinbarNCBusyBright = "DiagnosticOk",
  AVimWinbarNCBusyDim = "WinBarNC",
  AVimWinbarNCDone = "DiagnosticOk",
  AVimWinbarNCErr = "DiagnosticError",
  AVimDockNormal = "NormalSB",
  AVimDockNormalNC = "NormalSB",
  AVimDockEndOfBuffer = "EndOfBuffer",
  AVimDockBorder = "FloatBorder",
  AVimDockBorderActive = "Title",
  AVimDockTitle = "FloatTitle",
  AVimDockTitleDim = "FloatFooter",
  BufferLineOffsetTitle = "AVimDockTitle",
  AVimCardTitleExplorer = "Directory",
  AVimCardTitleAgent = "DiagnosticOk",
  AVimCardTitleWorkflow = "Title",
}

local function set_default_hl(name, spec)
  spec.default = true
  vim.api.nvim_set_hl(0, name, spec)
end

local function loong_components_active()
  local loong = package.loaded["loong"]
  return type(loong) == "table" and type(loong.is_components_active) == "function" and loong.is_components_active() == true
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
  if not loong_components_active() then
    local border_defaults = {
      vert = "║",
      horiz = "═",
      horizup = "╩",
      horizdown = "╦",
      vertleft = "╣",
      vertright = "╠",
      verthoriz = "╬",
    }
    for k, v in pairs(border_defaults) do
      if merged[k] == nil or merged[k] == "" then
        merged[k] = v
      end
    end
  end
  vim.opt.fillchars = merged

  if not loong_components_active() and vim.fn.exists("+winborder") == 1 then
    local ok_info, info = pcall(vim.api.nvim_get_option_info2, "winborder", {})
    if not (ok_info and type(info) == "table" and info.was_set) then
      vim.opt.winborder = "rounded"
    end
  end
end

---Apply fallback `default = true` semantic links harmonized with whichever colorscheme is active.
function M.apply()
  M.apply_chrome()
  local is_light = vim.o.background == "light"

  for group, target in pairs(SEMANTIC_LINKS) do
    vim.api.nvim_set_hl(0, group, { link = target, default = true })
  end

  local normal_hl = vim.api.nvim_get_hl(0, { name = "Normal", link = false }) or {}
  local sep_hl = vim.api.nvim_get_hl(0, { name = "WinSeparator", link = false }) or {}
  local float_hl = vim.api.nvim_get_hl(0, { name = "FloatBorder", link = false }) or {}
  local title_hl = vim.api.nvim_get_hl(0, { name = "Title", link = false }) or {}
  local comment_hl = vim.api.nvim_get_hl(0, { name = "Comment", link = false }) or {}

  -- Guarantee visible pane borders even when a third-party colorscheme leaves WinSeparator unset
  if not sep_hl.fg or sep_hl.fg == normal_hl.bg then
    local border_fg = float_hl.fg or (is_light and 0x94a3b8 or 0x4b5263)
    vim.api.nvim_set_hl(0, "WinSeparator", { fg = border_fg, bg = normal_hl.bg })
  end

  -- Upright UI typography fallbacks (default=true so loong.nvim / user definitions always take precedence)
  set_default_hl("AVimSection", { fg = title_hl.fg, bold = true, italic = false })
  set_default_hl("AVimKey", { fg = title_hl.fg, bold = true, italic = false })
  set_default_hl("AVimMuted", { fg = comment_hl.fg, italic = false })

  -- Signature aVim wordmark gradient (green -> teal -> cyan) & matching slogan
  local brand_green = is_light and "#15803D" or "#5CF086"
  local brand_teal = is_light and "#0F766E" or "#24D198"
  local brand_cyan = is_light and "#0369A1" or "#06B4CF"
  set_default_hl("AVimBrandGreen", { fg = brand_green, bold = true })
  set_default_hl("AVimBrandTeal", { fg = brand_teal, bold = true })
  set_default_hl("AVimBrandCyan", { fg = brand_cyan, bold = true })
  set_default_hl("AVimSubtitle", { fg = brand_teal, bold = true, italic = true })
  set_default_hl("AVimSubtitleGreen", { fg = brand_green, bold = true, italic = true })
  set_default_hl("AVimSubtitleTeal", { fg = brand_teal, bold = true, italic = true })
  set_default_hl("AVimSubtitleCyan", { fg = brand_cyan, bold = true, italic = true })

  -- Distinct vendor brand emblems for the CLI Agent Dock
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
  set_default_hl("AVimAgentCustom", { link = "Title" })
end

return M

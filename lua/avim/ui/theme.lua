-- Unified semantic highlight palette (AVim*) and curated theme switcher (:AVimTheme).
-- Zero external visual dependencies: harmonizes Dashboard, Statusline, Action Menu,
-- Diff Review, and Workflow surfaces with whichever colorscheme is active.

local fs = require("avim.core.fs")
local platform = require("avim.core.platform")

local M = {}

local SIGNATURE_THEMES = {
  "loong",
  "loong-blade",
  "loong-paper",
}

local CURATED_BUILTINS = {
  "habamax",
  "retrobox",
  "sorbet",
  "slate",
  "lunaperche",
  "zaibatsu",
  "wildcharm",
  "default",
}

local POPULAR_COMMUNITY = {
  "tokyonight",
  "tokyonight-night",
  "tokyonight-storm",
  "catppuccin",
  "catppuccin-mocha",
  "gruvbox",
  "kanagawa",
  "rose-pine",
  "everforest",
  "nord",
}

local wired = false

local function theme_state_file()
  return platform.state_dir() .. "/theme.json"
end

local function theme_state_file_readonly()
  return platform.state_dir_path() .. "/theme.json"
end

---Read persisted user-selected theme name from state dir (strictly read-only, never mkdirs).
---@return string|nil
function M.saved_theme()
  local file = theme_state_file_readonly()
  if vim.fn.filereadable(file) == 0 then
    return nil
  end
  local ok_r, lines = pcall(vim.fn.readfile, file)
  if not ok_r or not lines or #lines == 0 then
    return nil
  end
  local ok_j, decoded = pcall(vim.json.decode, table.concat(lines, "\n"))
  if not ok_j or type(decoded) ~= "table" or type(decoded.colorscheme) ~= "string" or decoded.colorscheme == "" then
    return nil
  end
  return decoded.colorscheme
end

---Persist selected theme name in Neovim state dir.
---@param name string
---@return boolean
function M.save_theme(name)
  if type(name) ~= "string" or name == "" then
    return false
  end
  local ok_enc, encoded = pcall(vim.json.encode, { colorscheme = name, updated_at = os.time() })
  if not ok_enc then
    return false
  end
  return fs.write_file_atomic(theme_state_file(), { encoded })
end

---Apply unified AVim* semantic highlight groups linked to the active colorscheme.
---Called on startup and automatically on every ColorScheme change.
function M.apply_highlights()
  local links = {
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
    AVimStatusMode = "IncSearch",
    AVimStatusProject = "Directory",
    AVimStatusAgent = "DiagnosticOk",
    AVimStatusWorkflow = "DiagnosticWarn",
    AVimStatusMuted = "Comment",
  }

  for group, target in pairs(links) do
    -- default = true preserves any explicit user highlight overrides across ColorScheme events
    vim.api.nvim_set_hl(0, group, { link = target, default = true })
  end

  -- Signature aVim wordmark palette (Neovim mint-green -> emerald-teal -> cyan chevron + crisp white/ink word)
  local word_fg = vim.o.background == "light" and "#111827" or "#FFFFFF"
  vim.api.nvim_set_hl(0, "AVimBrandGreen", { fg = "#54E884", default = true })
  vim.api.nvim_set_hl(0, "AVimBrandTeal", { fg = "#24D198", default = true })
  vim.api.nvim_set_hl(0, "AVimBrandCyan", { fg = "#06B4CF", default = true })
  vim.api.nvim_set_hl(0, "AVimBrandWord", { fg = word_fg, bold = true, default = true })
end

---Discover curated + installed colorschemes (community/personal themes first, then curated built-ins).
---@return string[]
function M.available_themes()
  local installed = {}
  for _, name in ipairs(vim.fn.getcompletion("", "color")) do
    installed[name] = true
  end

  local out = {}
  local seen = {}
  local function add(name)
    if installed[name] and not seen[name] then
      seen[name] = true
      out[#out + 1] = name
    end
  end

  for _, name in ipairs(SIGNATURE_THEMES) do
    add(name)
  end
  for _, name in ipairs(POPULAR_COMMUNITY) do
    add(name)
  end
  for _, name in ipairs(CURATED_BUILTINS) do
    add(name)
  end

  -- Append remaining installed non-legacy schemes alphabetically
  local rest = {}
  for name in pairs(installed) do
    if not seen[name] then
      rest[#rest + 1] = name
    end
  end
  table.sort(rest)
  for _, name in ipairs(rest) do
    out[#out + 1] = name
  end
  return out
end

---Switch to a colorscheme, re-harmonize AVim* highlights, and optionally persist to state dir.
---@param name string
---@param opts? { persist?: boolean, silent?: boolean }
---@return boolean, string|nil
function M.apply(name, opts)
  opts = opts or {}
  if type(name) ~= "string" or name == "" then
    return false, "theme name is required"
  end
  local ok, err = pcall(vim.cmd.colorscheme, name)
  if not ok then
    if not opts.silent then
      vim.notify(("aVim theme: failed to load '%s': %s"):format(name, tostring(err)), vim.log.levels.ERROR)
    end
    return false, tostring(err)
  end
  M.apply_highlights()
  pcall(vim.cmd.redrawstatus)
  if opts.persist ~= false then
    M.save_theme(name)
  end
  if not opts.silent then
    vim.notify("aVim theme: switched to " .. name, vim.log.levels.INFO)
  end
  return true, nil
end

---Open interactive theme picker (:AVimTheme).
function M.pick()
  local themes = M.available_themes()
  local cur = vim.g.colors_name or "default"
  vim.ui.select(themes, {
    prompt = "Select aVim Theme (current: " .. cur .. "):",
    format_item = function(item)
      return item == cur and (item .. "  (active)") or item
    end,
  }, function(choice)
    if choice then
      M.apply(choice, { persist = true })
    end
  end)
end

local function default_signature_theme()
  for _, name in ipairs(vim.fn.getcompletion("loong", "color")) do
    if name == "loong" then
      return "loong"
    end
  end
  return "habamax"
end

---@param opts? { colorscheme?: string }
function M.setup(opts)
  opts = opts or {}

  if not wired then
    wired = true
    local group = vim.api.nvim_create_augroup("avim_theme_sync", { clear = true })
    vim.api.nvim_create_autocmd("ColorScheme", {
      group = group,
      callback = function()
        M.apply_highlights()
        pcall(vim.cmd.redrawstatus)
      end,
      desc = "Re-harmonize AVim* semantic highlights whenever colorscheme changes",
    })
  end

  -- Precedence: explicit options.colorscheme > persisted :AVimTheme > pre-existing custom colorscheme > signature default (loong / habamax)
  local explicit = (type(opts.colorscheme) == "string" and opts.colorscheme ~= "") and opts.colorscheme or nil
  local saved = not explicit and M.saved_theme() or nil
  local cur_cs = vim.g.colors_name
  local has_preexisting_custom = type(cur_cs) == "string" and cur_cs ~= "" and cur_cs ~= "default"
  local target = explicit or saved or (not has_preexisting_custom and default_signature_theme() or nil)

  if target and target ~= (vim.g.colors_name or "default") then
    local ok_apply = M.apply(target, { persist = false, silent = true })
    if not ok_apply then
      M.apply_highlights()
      if saved then
        -- Clear stale saved theme once so subsequent launches do not repeat the warning forever
        pcall(vim.fn.delete, theme_state_file())
      end
      if explicit or saved then
        local label = explicit and "configured options.colorscheme" or "saved colorscheme"
        vim.notify(
          ("aVim theme: %s '%s' is unavailable; falling back to default"):format(label, target),
          vim.log.levels.WARN
        )
      end
    end
  else
    M.apply_highlights()
  end

  vim.api.nvim_create_user_command("AVimTheme", function(cmd_opts)
    if cmd_opts.args ~= "" then
      M.apply(cmd_opts.args, { persist = true })
    else
      M.pick()
    end
  end, {
    nargs = "?",
    complete = function()
      return M.available_themes()
    end,
    desc = "Switch aVim colorscheme and harmonize semantic UI highlights",
  })

  local actions = require("avim.core.actions")
  actions.map("n", "<leader>aT", "<cmd>AVimTheme<cr>", { group = "Settings", module = "theme", desc = "aVim: switch colorscheme theme", label = "Switch colorscheme theme (:AVimTheme)", cmd = "AVimTheme" })
end

return M

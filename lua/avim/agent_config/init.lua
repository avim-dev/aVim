local agent = require("avim.agent")
local keymaps = require("avim.core.keymaps")
local platform = require("avim.core.platform")
local workspace = require("avim.workspace")

local M = {}

---@class AVimAgentConfigEntry
---@field profile string
---@field label string
---@field scope "global"|"project"
---@field path string
---@field exists boolean

---Single source of truth for discovering CLI Agent config files (global & project).
---@param root_dir? string
---@return AVimAgentConfigEntry[]
function M.discover(root_dir)
  local root = root_dir or workspace.root()
  -- OpenCode uses ~/.config/opencode/opencode.json on all platforms (including Windows);
  -- only fall back to %APPDATA% if that file exists and the standard XDG path does not.
  local opencode_xdg = platform.expand_home("~/.config/opencode/opencode.json")
  local opencode_global = opencode_xdg
  if platform.is_windows and vim.fn.filereadable(opencode_xdg) == 0 and vim.env.APPDATA and vim.env.APPDATA ~= "" then
    local appdata_path = platform.normalize(vim.env.APPDATA .. "/opencode/opencode.json")
    if vim.fn.filereadable(appdata_path) == 1 then
      opencode_global = appdata_path
    end
  end
  local candidates = {
    { profile = "claude", label = "Claude Code settings.json", scope = "global", path = platform.expand_home("~/.claude/settings.json") },
    { profile = "claude", label = "Claude Code CLAUDE.md", scope = "global", path = platform.expand_home("~/.claude/CLAUDE.md") },
    { profile = "codex", label = "Codex config.toml", scope = "global", path = platform.expand_home("~/.codex/config.toml") },
    { profile = "opencode", label = "OpenCode opencode.json", scope = "global", path = opencode_global },
    { profile = "pi", label = "Pi settings.json", scope = "global", path = platform.expand_home("~/.pi/agent/settings.json") },
    { profile = "copilot", label = "Copilot CLI config.json", scope = "global", path = platform.expand_home("~/.copilot/config.json") },
    { profile = "agy", label = "Antigravity settings.json", scope = "global", path = platform.expand_home("~/.gemini/antigravity-cli/settings.json") },
    { profile = "claude", label = "Project CLAUDE.md", scope = "project", path = root .. "/CLAUDE.md" },
    { profile = "claude", label = "Project .claude/settings.json", scope = "project", path = root .. "/.claude/settings.json" },
    { profile = "codex", label = "Project AGENTS.md", scope = "project", path = root .. "/AGENTS.md" },
    { profile = "opencode", label = "Project opencode.json", scope = "project", path = root .. "/opencode.json" },
  }

  local out = {}
  for _, c in ipairs(candidates) do
    c.exists = vim.fn.filereadable(c.path) == 1
    out[#out + 1] = c
  end
  return out
end

local UTF8_BOM = "\239\187\191"

---String-aware JSONC normalizer: strips `//` line comments, `/* */` block comments,
---and trailing commas before `}` or `]` without mutating string literals.
---@param text string
---@return string|nil, string|nil
local function strip_jsonc(text)
  local out = {}
  local i = 1
  local len = #text
  local in_str = false

  while i <= len do
    local ch = text:sub(i, i)
    if in_str then
      out[#out + 1] = ch
      if ch == "\\" and i < len then
        i = i + 1
        out[#out + 1] = text:sub(i, i)
      elseif ch == '"' then
        in_str = false
      end
      i = i + 1
    else
      if ch == '"' then
        in_str = true
        out[#out + 1] = ch
        i = i + 1
      elseif text:sub(i, i + 1) == "//" then
        i = i + 2
        while i <= len and text:sub(i, i) ~= "\n" do
          i = i + 1
        end
      elseif text:sub(i, i + 1) == "/*" then
        local close_idx = text:find("*/", i + 2, true)
        if not close_idx then
          return nil, "unclosed '/*' block comment"
        end
        i = close_idx + 2
      else
        out[#out + 1] = ch
        i = i + 1
      end
    end
  end

  local no_comments = table.concat(out)
  -- Second string-aware pass: drop trailing commas immediately before '}' or ']'
  local cleaned = {}
  local j = 1
  local nlen = #no_comments
  in_str = false
  while j <= nlen do
    local ch = no_comments:sub(j, j)
    if in_str then
      cleaned[#cleaned + 1] = ch
      if ch == "\\" and j < nlen then
        j = j + 1
        cleaned[#cleaned + 1] = no_comments:sub(j, j)
      elseif ch == '"' then
        in_str = false
      end
      j = j + 1
    else
      if ch == '"' then
        in_str = true
        cleaned[#cleaned + 1] = ch
        j = j + 1
      elseif ch == "," then
        local k = j + 1
        while k <= nlen and no_comments:sub(k, k):match("%s") do
          k = k + 1
        end
        local next_ch = k <= nlen and no_comments:sub(k, k) or ""
        if next_ch ~= "}" and next_ch ~= "]" then
          cleaned[#cleaned + 1] = ch
        end
        j = j + 1
      else
        cleaned[#cleaned + 1] = ch
        j = j + 1
      end
    end
  end
  return table.concat(cleaned), nil
end

---Validate JSON / JSONC buffer content strictly (must be a non-empty valid JSON object `{ ... }`,
---tolerating UTF-8 BOM, `//` and `/* */` comments, and trailing commas used by CLI configs like Copilot).
---@param bufnr integer
---@return boolean, string|nil
function M.validate_json_buffer(bufnr)
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  local text = table.concat(lines, "\n")
  if text:sub(1, 3) == UTF8_BOM then
    text = text:sub(4)
  end
  local normalized, strip_err = strip_jsonc(text)
  if not normalized then
    return false, strip_err
  end
  local trimmed = vim.trim(normalized)
  if trimmed == "" then
    return false, "empty JSON document"
  end
  local ok, decoded = pcall(vim.json.decode, trimmed)
  if not ok then
    return false, tostring(decoded)
  end
  -- Reject empty array `[]`, non-empty arrays `[1,2]`, null, primitives
  if type(decoded) ~= "table" or trimmed:sub(1, 1) ~= "{" or trimmed:sub(-1) ~= "}" then
    return false, "top-level JSON config must be an object ({ ... })"
  end
  return true, nil
end

---Strict TOML dotted-key validation (each segment is bare [A-Za-z0-9_-]+ or indexed quoted token '"sN"').
local function is_valid_toml_key(key)
  key = vim.trim(key)
  if key == "" or key:sub(1, 1) == "." or key:sub(-1) == "." or key:find("%.%.") then
    return false
  end
  for seg in key:gmatch("[^%.]+") do
    seg = vim.trim(seg)
    if not seg:match('^"s%d+"$') and not seg:match("^[A-Za-z0-9_%-]+$") then
      return false
    end
  end
  return true
end

---Resolve indexed quoted placeholders (`"s1"`, `"s2"`, ...) into ordered unquoted path segments
---so bare `a` and quoted `"a"` match while `[projects."C:\a"]` and `[projects."C:\b"]` stay distinct.
local function canonical_toml_segments(key, str_values)
  local parts = {}
  for seg in vim.trim(key):gmatch("[^%.]+") do
    seg = vim.trim(seg)
    local tok = seg:match('^"(s%d+)"$')
    if tok then
      parts[#parts + 1] = str_values[tok] or tok
    else
      parts[#parts + 1] = seg
    end
  end
  return parts
end

local function canonical_toml_key(key, str_values)
  local parts = {}
  for seg in vim.trim(key):gmatch("[^%.]+") do
    seg = vim.trim(seg)
    local tok = seg:match('^"(s%d+)"$')
    if tok then
      parts[#parts + 1] = '"' .. (str_values[tok] or tok) .. '"'
    else
      parts[#parts + 1] = seg
    end
  end
  return table.concat(parts, ".")
end

local function is_valid_toml_digits(str, class_pat)
  if str == "" or str:sub(1, 1) == "_" or str:sub(-1) == "_" or str:find("__", 1, true) then
    return false
  end
  return str:match("^[" .. class_pat .. "_]+$") ~= nil
end

local function is_valid_calendar_date(y, m, d)
  local yn, mn, dn = tonumber(y), tonumber(m), tonumber(d)
  if not yn or not mn or not dn or mn < 1 or mn > 12 or dn < 1 or dn > 31 then
    return false
  end
  local is_leap = (yn % 4 == 0) and (yn % 100 ~= 0 or yn % 400 == 0)
  local max_days = { 31, is_leap and 29 or 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31 }
  return dn <= max_days[mn]
end

local function is_valid_clock_time(hh, mm, ss)
  local h, m, s = tonumber(hh), tonumber(mm), tonumber(ss)
  return h and m and s and h <= 23 and m <= 59 and s <= 60
end

local function is_valid_toml_datetime(val)
  -- Local date: YYYY-MM-DD
  local y, m, d = val:match("^(%d%d%d%d)%-(%d%d)%-(%d%d)$")
  if y then
    return is_valid_calendar_date(y, m, d)
  end
  -- Local time: HH:MM:SS(.frac)?
  local th, tm, ts = val:match("^(%d%d):(%d%d):(%d%d)$")
  if not th then
    th, tm, ts = val:match("^(%d%d):(%d%d):(%d%d)%.%d+$")
  end
  if th then
    return is_valid_clock_time(th, tm, ts)
  end
  -- Full / offset datetime: YYYY-MM-DD[T ]HH:MM:SS(.frac)?(Z|[+-]HH:MM)?
  local dy, dm, dd, dh, dmin, ds, rest = val:match("^(%d%d%d%d)%-(%d%d)%-(%d%d)[Tt ](%d%d):(%d%d):(%d%d)(.*)$")
  if not dy or not is_valid_calendar_date(dy, dm, dd) or not is_valid_clock_time(dh, dmin, ds) then
    return false
  end
  if rest == "" then
    return true
  end
  rest = rest:gsub("^%.%d+", "")
  if rest == "" or rest == "Z" or rest == "z" then
    return true
  end
  local oh, om = rest:match("^[%+%-](%d%d):(%d%d)$")
  return oh ~= nil and tonumber(oh) <= 23 and tonumber(om) <= 59
end

---Split a comma-separated list at nesting depth 0.
local function split_top_level(str)
  local parts = {}
  local depth_b, depth_c = 0, 0
  local start = 1
  for i = 1, #str do
    local ch = str:sub(i, i)
    if ch == "[" then
      depth_b = depth_b + 1
    elseif ch == "]" then
      depth_b = depth_b - 1
    elseif ch == "{" then
      depth_c = depth_c + 1
    elseif ch == "}" then
      depth_c = depth_c - 1
    elseif ch == "," and depth_b == 0 and depth_c == 0 then
      parts[#parts + 1] = str:sub(start, i - 1)
      start = i + 1
    end
  end
  parts[#parts + 1] = str:sub(start)
  return parts
end

local is_valid_toml_value

local function is_valid_toml_number(val)
  -- Hex / octal / binary (no sign allowed in TOML spec)
  local hex = val:match("^0x(.+)$")
  if hex then
    return is_valid_toml_digits(hex, "%da-fA-F")
  end
  local oct = val:match("^0o(.+)$")
  if oct then
    return is_valid_toml_digits(oct, "0-7")
  end
  local bin = val:match("^0b(.+)$")
  if bin then
    return is_valid_toml_digits(bin, "01")
  end

  local unsigned = val:gsub("^[%+%-]", "")
  if unsigned == "inf" or unsigned == "nan" then
    return true
  end

  -- Split optional exponent
  local mantissa, exp = unsigned:match("^([^eE]+)[eE](.+)$")
  if mantissa then
    local exp_u = exp:gsub("^[%+%-]", "")
    if not is_valid_toml_digits(exp_u, "%d") then
      return false
    end
  else
    mantissa = unsigned
  end

  -- Split optional fractional part
  local int_part, frac_part = mantissa:match("^([^%.]+)%.(.+)$")
  if int_part then
    if not is_valid_toml_digits(int_part, "%d") or not is_valid_toml_digits(frac_part, "%d") then
      return false
    end
    local clean_int = int_part:gsub("_", "")
    if #clean_int > 1 and clean_int:sub(1, 1) == "0" then
      return false
    end
    return true
  end

  if not is_valid_toml_digits(mantissa, "%d") then
    return false
  end
  local clean = mantissa:gsub("_", "")
  if #clean > 1 and clean:sub(1, 1) == "0" then
    return false
  end
  return true
end

is_valid_toml_value = function(val, str_values)
  val = vim.trim(val)
  if val == "" then
    return false
  end
  if val:match('^"s%d+"$') or val == "true" or val == "false" then
    return true
  end
  if is_valid_toml_datetime(val) or is_valid_toml_number(val) then
    return true
  end
  -- Array: recursively validate every element
  if val:sub(1, 1) == "[" and val:sub(-1) == "]" then
    local inner = vim.trim(val:sub(2, -2))
    if inner == "" then
      return true
    end
    local elems = split_top_level(inner)
    for idx, raw_el in ipairs(elems) do
      local el = vim.trim(raw_el)
      if el == "" then
        -- Allow single trailing comma only
        if idx ~= #elems then
          return false
        end
      elseif not is_valid_toml_value(el, str_values) then
        return false
      end
    end
    return true
  end
  -- Inline table: recursively validate every key = value pair
  if val:sub(1, 1) == "{" and val:sub(-1) == "}" then
    local inner = vim.trim(val:sub(2, -2))
    if inner == "" then
      return true
    end
    local seen = {}
    for _, raw_pair in ipairs(split_top_level(inner)) do
      local pair = vim.trim(raw_pair)
      local k, v = pair:match("^([^=]+)=(.+)$")
      if not k or not v then
        return false
      end
      k = vim.trim(k)
      local ck = canonical_toml_key(k, str_values or {})
      if not is_valid_toml_key(k) or seen[ck] or not is_valid_toml_value(v, str_values) then
        return false
      end
      seen[ck] = true
    end
    return true
  end
  return false
end

---Strict zero-dependency TOML syntax validator.
---Checks section headers, strict dotted keys, recursive arrays/inline-tables, strict numbers/dates,
---duplicate keys per section (preserving exact quoted section/key text), and quote/bracket/brace balance.
---@param bufnr integer
---@return boolean, string|nil
function M.validate_toml_buffer(bufnr)
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  local multi_quote = nil
  local multi_tok = nil
  local multi_buf = {}
  local str_seq = 0
  local str_values = {}
  local bracket_depth = 0
  local brace_depth = 0
  local current_section = ""
  local toml_root = { kind = "table_implicit", children = {} }
  local current_table = toml_root
  local pending_stmt = ""

  local function traverse_parent(base_node, segs, lnum)
    local cur = base_node
    for idx = 1, #segs - 1 do
      local s = segs[idx]
      local child = cur.children[s]
      if not child then
        child = { kind = "table_implicit", children = {} }
        cur.children[s] = child
        cur = child
      elseif child.kind == "table_implicit" or child.kind == "table_explicit" then
        cur = child
      elseif child.kind == "array_table" then
        cur = child.items[#child.items]
      else
        return nil, ("line %d: cannot extend non-table key '%s'"):format(lnum, s)
      end
    end
    return cur, nil
  end

  for lnum, raw in ipairs(lines) do
    if lnum == 1 and raw:sub(1, 3) == UTF8_BOM then
      raw = raw:sub(4)
    end
    local i = 1
    local len = #raw
    local in_quote = nil
    local cur_tok = nil
    local cur_buf = {}
    local code_chars = {}

    while i <= len do
      if multi_quote then
        if raw:sub(i, i + 2) == multi_quote then
          str_values[multi_tok] = table.concat(multi_buf)
          multi_quote = nil
          multi_tok = nil
          multi_buf = {}
          i = i + 3
        elseif multi_quote == '"""' and raw:sub(i, i) == "\\" and i < len then
          multi_buf[#multi_buf + 1] = raw:sub(i, i + 1)
          i = i + 2
        else
          multi_buf[#multi_buf + 1] = raw:sub(i, i)
          i = i + 1
        end
      elseif in_quote then
        local ch = raw:sub(i, i)
        if in_quote == '"' and ch == "\\" and i < len then
          cur_buf[#cur_buf + 1] = raw:sub(i, i + 1)
          i = i + 2
        elseif ch == in_quote then
          str_values[cur_tok] = table.concat(cur_buf)
          in_quote = nil
          cur_tok = nil
          cur_buf = {}
          i = i + 1
        else
          cur_buf[#cur_buf + 1] = ch
          i = i + 1
        end
      else
        local ch = raw:sub(i, i)
        if ch == "#" then
          break
        elseif raw:sub(i, i + 2) == '"""' or raw:sub(i, i + 2) == "'''" then
          multi_quote = raw:sub(i, i + 2)
          str_seq = str_seq + 1
          multi_tok = "s" .. tostring(str_seq)
          multi_buf = {}
          code_chars[#code_chars + 1] = '"' .. multi_tok .. '"'
          i = i + 3
        elseif ch == '"' or ch == "'" then
          in_quote = ch
          str_seq = str_seq + 1
          cur_tok = "s" .. tostring(str_seq)
          cur_buf = {}
          code_chars[#code_chars + 1] = '"' .. cur_tok .. '"'
          i = i + 1
        else
          if ch == "[" then
            bracket_depth = bracket_depth + 1
          elseif ch == "]" then
            bracket_depth = bracket_depth - 1
            if bracket_depth < 0 then
              return false, ("line %d: unexpected ']'"):format(lnum)
            end
          elseif ch == "{" then
            brace_depth = brace_depth + 1
          elseif ch == "}" then
            brace_depth = brace_depth - 1
            if brace_depth < 0 then
              return false, ("line %d: unexpected '}'"):format(lnum)
            end
          end
          code_chars[#code_chars + 1] = ch
          i = i + 1
        end
      end
    end

    if multi_quote then
      multi_buf[#multi_buf + 1] = "\n"
    end

    if in_quote then
      return false, ("line %d: unclosed string literal (%s)"):format(lnum, in_quote)
    end

    local piece = vim.trim(table.concat(code_chars))
    if piece ~= "" then
      pending_stmt = pending_stmt == "" and piece or (pending_stmt .. " " .. piece)
    end

    if pending_stmt ~= "" and not multi_quote and bracket_depth == 0 and brace_depth == 0 then
      local stmt = pending_stmt
      pending_stmt = ""

      local arr_sec = stmt:match("^%[%[(.+)%]%]$")
      local tbl_sec = not arr_sec and stmt:match("^%[(.+)%]$")
      if arr_sec or tbl_sec then
        local sec_name = vim.trim(arr_sec or tbl_sec)
        if not is_valid_toml_key(sec_name) then
          return false, ("line %d: invalid section header '[%s]'"):format(lnum, sec_name)
        end
        local segs = canonical_toml_segments(sec_name, str_values)
        local parent_node, perr = traverse_parent(toml_root, segs, lnum)
        if not parent_node then
          return false, perr
        end
        local leaf = segs[#segs]
        local existing = parent_node.children[leaf]
        if arr_sec then
          if existing and existing.kind ~= "array_table" then
            return false, ("line %d: cannot redefine '%s' as array of tables [[%s]]"):format(lnum, leaf, canonical_toml_key(sec_name, str_values))
          end
          if not existing then
            existing = { kind = "array_table", items = {} }
            parent_node.children[leaf] = existing
          end
          local item = { kind = "table_explicit", children = {} }
          existing.items[#existing.items + 1] = item
          current_table = item
          current_section = canonical_toml_key(sec_name, str_values)
        else
          if existing then
            if existing.kind == "table_explicit" then
              return false, ("line %d: duplicate table [%s]"):format(lnum, canonical_toml_key(sec_name, str_values))
            elseif existing.kind == "table_implicit" then
              existing.kind = "table_explicit"
              current_table = existing
            else
              return false, ("line %d: cannot redefine non-table '%s' as table [%s]"):format(lnum, leaf, canonical_toml_key(sec_name, str_values))
            end
          else
            local tbl_node = { kind = "table_explicit", children = {} }
            parent_node.children[leaf] = tbl_node
            current_table = tbl_node
          end
          current_section = canonical_toml_key(sec_name, str_values)
        end
      else
        local key, val = stmt:match("^([^=]+)=(.+)$")
        if not key or not val then
          return false, ("line %d: expected '[section]' or 'key = value'"):format(lnum)
        end
        key = vim.trim(key)
        val = vim.trim(val)
        if not is_valid_toml_key(key) then
          return false, ("line %d: invalid TOML key '%s'"):format(lnum, key)
        end
        if not is_valid_toml_value(val, str_values) then
          return false, ("line %d: invalid TOML value '%s'"):format(lnum, val)
        end
        local canon_key = canonical_toml_key(key, str_values)
        local segs = canonical_toml_segments(key, str_values)
        local parent_node, perr = traverse_parent(current_table, segs, lnum)
        if not parent_node then
          return false, perr
        end
        local leaf = segs[#segs]
        if parent_node.children[leaf] then
          if current_section == "" then
            return false, ("line %d: duplicate top-level key '%s'"):format(lnum, canon_key)
          end
          return false, ("line %d: duplicate key '%s' in section [%s]"):format(lnum, canon_key, current_section)
        end
        parent_node.children[leaf] = { kind = "scalar" }
      end
    end
  end

  if multi_quote then
    return false, "unclosed multi-line string (" .. multi_quote .. ")"
  end
  if bracket_depth ~= 0 then
    return false, "unbalanced '[' / ']'"
  end
  if brace_depth ~= 0 then
    return false, "unbalanced '{' / '}'"
  end
  return true, nil
end

---Check whether at least one running Agent buffer matches profile_name.
---@param profile_name string
---@return boolean
function M.has_running_profile(profile_name)
  for _, item in ipairs(agent.running()) do
    if item.profile == profile_name and vim.api.nvim_buf_is_valid(item.bufnr) then
      return true
    end
  end
  return false
end

---Prompt the user to restart a running Agent matching profile_name (closed-loop after saving & closing config).
---@param profile_name string
---@param opts? { on_done?: fun(restarted: boolean) }
---@return boolean prompted
function M.prompt_restart_if_running(profile_name, opts)
  opts = opts or {}
  if not M.has_running_profile(profile_name) then
    if opts.on_done then opts.on_done(false) end
    return false
  end
  vim.ui.select(
    {
      { id = "restart", label = ("Restart %s Agent now"):format(profile_name) },
      { id = "keep", label = "Keep running (restart later)" },
    },
    {
      prompt = ("Config for '%s' was saved — apply changes?"):format(profile_name),
      format_item = function(item) return item.label end,
    },
    function(choice)
      local restarted = false
      if choice and choice.id == "restart" then
        restarted = M.restart_profile(profile_name)
      end
      if opts.on_done then
        opts.on_done(restarted)
      end
    end
  )
  return true
end

---Restart the most recently focused running Agent matching profile_name.
---@param profile_name string
---@return boolean
function M.restart_profile(profile_name)
  local ok, ab = pcall(require, "agent-buffer")
  if not ok then
    return false
  end
  for _, item in ipairs(agent.running()) do
    if item.profile == profile_name and vim.api.nvim_buf_is_valid(item.bufnr) then
      vim.cmd.buffer(item.bufnr)
      ab.restart()
      return true
    end
  end
  vim.notify(("aVim: no running '%s' agent to restart"):format(profile_name), vim.log.levels.INFO)
  return false
end

---Open a discovered Agent config entry in a native buffer with PRE-WRITE validation
---(invalid JSON/TOML refuses to write so disk files are never corrupted) and restart helper.
---@param entry AVimAgentConfigEntry
function M.open_entry(entry)
  local parent = vim.fs.dirname(entry.path)
  if parent and vim.fn.isdirectory(parent) == 0 then
    vim.fn.mkdir(parent, "p")
  end
  local buf = platform.open_file(entry.path)

  if vim.fn.maparg("<leader>aR", "n") == "" then
    vim.keymap.set("n", "<leader>aR", function()
      M.restart_profile(entry.profile)
    end, { buffer = buf, desc = "Agent Config: restart " .. entry.profile .. " agent" })
  end

  local lower = entry.path:lower()
  local is_json = lower:match("%.jsonc?$") ~= nil
  local is_toml = lower:match("%.toml$") ~= nil

  local group = vim.api.nvim_create_augroup("avim_agent_config_save_" .. buf, { clear = true })
  if is_json or is_toml then
    -- BufWriteCmd validates BEFORE writing to disk; fires BufWritePre/BufWritePost so user formatters & gitsigns keep working.
    vim.api.nvim_create_autocmd("BufWriteCmd", {
      group = group,
      buffer = buf,
      callback = function(ev)
        pcall(vim.api.nvim_exec_autocmds, "BufWritePre", { buffer = buf, modeline = false })
        local valid, err
        if is_json then
          valid, err = M.validate_json_buffer(buf)
        else
          valid, err = M.validate_toml_buffer(buf)
        end
        if not valid then
          local kind = is_json and "JSON" or "TOML"
          if vim.v.cmdbang == 1 then
            vim.notify(
              ("aVim config: force-writing %s despite %s validation warning: %s"):format(entry.label, kind, tostring(err)),
              vim.log.levels.WARN
            )
          else
            local msg = ("aVim config: write blocked — invalid %s in %s: %s (use :w! to force write)"):format(
              kind,
              entry.label,
              tostring(err)
            )
            error(msg, 0)
          end
        end
        local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
        -- Honor `:w other.json` target path when specified (ev.file), falling back to current buffer path
        local target = (ev.file and ev.file ~= "") and vim.fn.fnamemodify(ev.file, ":p") or vim.api.nvim_buf_get_name(buf)
        local ff = vim.bo[buf].fileformat
        local eol = (ff == "dos" and "\r\n") or (ff == "mac" and "\r") or "\n"
        local body = table.concat(lines, eol)
        if vim.bo[buf].endofline or vim.bo[buf].fixendofline then
          body = body .. eol
        end
        local fenc = vim.bo[buf].fileencoding
        if fenc ~= "" and fenc:lower() ~= "utf-8" and fenc:lower() ~= "utf8" then
          local ok_ic, converted = pcall(vim.iconv, body, "utf-8", fenc)
          if ok_ic and type(converted) == "string" then
            body = converted
          else
            vim.notify(("aVim config: could not convert to fileencoding '%s'; writing UTF-8"):format(fenc), vim.log.levels.WARN)
          end
        end
        if vim.bo[buf].bomb and (fenc == "" or fenc:lower() == "utf-8" or fenc:lower() == "utf8") and body:sub(1, 3) ~= UTF8_BOM then
          body = UTF8_BOM .. body
        end
        -- Atomic temp-file write + rename preserving symlinks (dotfiles) and original file mode (e.g. 0600 on POSIX)
        local uv = vim.uv or vim.loop
        local write_target = target
        local lstat = uv.fs_lstat(target)
        if lstat and lstat.type == "link" then
          local resolved_link = uv.fs_realpath(target)
          if resolved_link and resolved_link ~= "" then
            write_target = resolved_link
          end
        end
        local orig_stat = uv.fs_stat(write_target)
        local orig_mode = (orig_stat and orig_stat.mode) and bit.band(orig_stat.mode, 511) or nil
        local tmp_target = write_target .. ".avim-tmp-" .. tostring(uv.hrtime())
        local fd, open_err = uv.fs_open(tmp_target, "w", orig_mode or 438)
        if not fd then
          error("aVim config: failed to open temp file for " .. write_target .. ": " .. tostring(open_err), 0)
        end
        local offset = 0
        local total = #body
        while offset < total do
          local chunk = offset == 0 and body or body:sub(offset + 1)
          local written, w_err = uv.fs_write(fd, chunk, offset)
          if not written or written <= 0 then
            uv.fs_close(fd)
            pcall(uv.fs_unlink, tmp_target)
            error("aVim config: failed to write " .. write_target .. ": " .. tostring(w_err or "short write"), 0)
          end
          offset = offset + written
        end
        uv.fs_close(fd)
        if orig_mode then
          pcall(uv.fs_chmod, tmp_target, orig_mode)
        end
        local ok_ren, ren_err = uv.fs_rename(tmp_target, write_target)
        if not ok_ren then
          pcall(uv.fs_unlink, tmp_target)
          error("aVim config: failed to commit config file " .. write_target .. ": " .. tostring(ren_err), 0)
        end
        local buf_path = vim.fn.fnamemodify(vim.api.nvim_buf_get_name(buf), ":p")
        local same_file = platform.path_key(target) == platform.path_key(buf_path)
        if same_file then
          vim.bo[buf].modified = false
          vim.b[buf].avim_config_saved = true
          pcall(vim.api.nvim_exec_autocmds, "BufWritePost", { buffer = buf, modeline = false })
          vim.notify(
            ("aVim config: saved %s (press <leader>aR inside this buffer to restart %s)"):format(entry.label, entry.profile),
            vim.log.levels.INFO
          )
        else
          vim.notify(("aVim config: wrote copy to %s"):format(vim.fs.basename(target)), vim.log.levels.INFO)
        end
      end,
    })
  else
    vim.api.nvim_create_autocmd("BufWritePost", {
      group = group,
      buffer = buf,
      callback = function()
        vim.b[buf].avim_config_saved = true
        vim.notify(
          ("aVim config: saved %s (press <leader>aR inside this buffer to restart %s)"):format(entry.label, entry.profile),
          vim.log.levels.INFO
        )
      end,
    })
  end

  vim.api.nvim_create_autocmd("BufUnload", {
    group = group,
    buffer = buf,
    callback = function()
      if not vim.b[buf].avim_config_saved then
        return
      end
      vim.b[buf].avim_config_saved = false
      if #vim.api.nvim_list_uis() > 0 then
        vim.schedule(function()
          M.prompt_restart_if_running(entry.profile)
        end)
      end
    end,
    desc = "Offer to restart matching running Agent when closing a saved config buffer",
  })

  vim.api.nvim_create_autocmd("BufWipeout", {
    group = group,
    buffer = buf,
    once = true,
    callback = function()
      pcall(vim.api.nvim_del_augroup_by_id, group)
    end,
    desc = "Clean up buffer-scoped config augroup on wipeout",
  })
end

---Interactive picker to browse and edit CLI Agent configuration files.
---@param filter_profile? string
function M.pick(filter_profile)
  local all = M.discover()
  local items = {}
  for _, c in ipairs(all) do
    if not filter_profile or filter_profile == "" or c.profile == filter_profile then
      items[#items + 1] = c
    end
  end
  table.sort(items, function(a, b)
    if a.exists ~= b.exists then
      return a.exists
    end
    if a.scope ~= b.scope then
      return a.scope == "project"
    end
    return a.label < b.label
  end)

  if #items == 0 then
    vim.notify("aVim: no matching agent configs for profile '" .. tostring(filter_profile) .. "'", vim.log.levels.WARN)
    return
  end

  vim.ui.select(items, {
    prompt = "Open CLI Agent Config:",
    format_item = function(c)
      local mark = c.exists and "[found]" or "[new]  "
      return ("%s [%s] %-28s  %s"):format(mark, c.scope, c.label, c.path)
    end,
  }, function(choice)
    if choice then
      M.open_entry(choice)
    end
  end)
end

function M.setup()
  vim.api.nvim_create_user_command("AVimAgentConfig", function(cmd_opts)
    M.pick(cmd_opts.args ~= "" and cmd_opts.args or nil)
  end, {
    nargs = "?",
    complete = function()
      return vim.deepcopy(require("avim.agent").BUILTIN_PROFILES)
    end,
    desc = "Browse and edit native CLI Agent config files",
  })

  keymaps.map_default("n", "<leader>aC", function()
    M.pick()
  end, { desc = "Agent: edit CLI config file" })
end

return M

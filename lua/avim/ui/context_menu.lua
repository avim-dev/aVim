-- Clickable which-key-style cascading Leader Menu for Mouse Mode (<RightMouse>).
-- Consumes `avim.core.actions` as the single source of truth so right-click groups and
-- actions stay in sync with `<leader>` mappings and enabled/disabled modules.

local actions = require("avim.core.actions")
local board = require("avim.ui.board")
local icons = require("avim.ui.icons")
local project = require("avim.core.project")

local M = {}

local active_state = nil

local function truncate_display(text, max_w)
  local s = tostring(text or "")
  if vim.fn.strdisplaywidth(s) <= max_w then
    return s
  end
  if max_w <= 1 then
    return "…"
  end
  local out = ""
  local w = 0
  local n = vim.fn.strchars(s)
  for i = 0, n - 1 do
    local ch = vim.fn.strcharpart(s, i, 1)
    local cw = vim.fn.strdisplaywidth(ch)
    if w + cw + 1 > max_w then
      break
    end
    out = out .. ch
    w = w + cw
  end
  return out .. "…"
end

local function exec_cmd(cmd)
  if type(cmd) == "function" then
    cmd()
    return
  end
  if type(cmd) ~= "string" or cmd == "" then
    return
  end
  local inner = cmd:match("^<[Cc][Mm][Dd]>(.+)<[Cc][Rr]>$")
  if inner then
    vim.cmd(inner)
    return
  end
  if cmd:sub(1, 1) == ":" then
    vim.cmd(cmd:sub(2))
    return
  end
  if cmd:sub(1, 1) == "<" then
    local keys = vim.api.nvim_replace_termcodes(cmd, true, false, true)
    vim.api.nvim_feedkeys(keys, "m", false)
    return
  end
  vim.cmd(cmd)
end

local function is_leader_action(it)
  return type(it.key) == "string" and it.key:find("<leader>", 1, true) == 1
end

local function compact_hint(key)
  local s = tostring(key or "")
  -- Drop alternate key suffixes like " / <M-a>" so hints stay tight
  s = s:gsub("%s*/.*$", "")
  s = s:gsub("<leader>", "␣")
  s = s:gsub("<tab>", "⇥")
  return vim.trim(s)
end

local function short_desc(act)
  local d = tostring(act.desc or act.label or act.key or "")
  d = d:gsub("^Review:%s*", "")
  d = d:gsub("^Project:%s*", "")
  d = d:gsub("%s*%b()$", "")
  d = d:gsub("%s+at cursor$", "")
  d = d:gsub("^open Git Diff workbench$", "Diff Review")
  d = d:gsub("^stage hunk$", "Stage hunk")
  d = d:gsub("^unstage hunk$", "Unstage hunk")
  d = d:gsub("^revert hunk$", "Revert hunk")
  d = d:gsub("^Toggle inline Git blame$", "Git blame")
  d = d:gsub("^Send visual selection to Agent$", "Send selection")
  d = d:gsub("^Send custom message$", "Custom message")
  d = d:gsub("^Chat with current file$", "Chat with file")
  d = d:gsub("^Chat with current line$", "Chat with line")
  d = vim.trim(d)
  if #d > 0 then
    d = d:sub(1, 1):upper() .. d:sub(2)
  end
  return d
end
local function find_action_by_key(list, needle)
  for _, item in ipairs(list) do
    if item.key == needle or (type(item.key) == "string" and item.key:find(needle, 1, true) == 1) then
      return item
    end
  end
  return nil
end

local function filter_by_group(list, predicate)
  local out = {}
  for _, item in ipairs(list) do
    if predicate(item) then
      out[#out + 1] = item
    end
  end
  return out
end

---Build cascading root items (top-level shortcuts + expandable groups) from the Action Registry.
---@param opts? { selection?: string, origin_buf?: integer, l1?: integer, l2?: integer }
---@return table[]
function M.build_root_items(opts)
  opts = opts or {}
  local list = actions.list()
  local items = {}

  -- Contextual selection actions when right-clicking an active Visual selection
  if type(opts.selection) == "string" and opts.selection ~= "" then
    local sel = opts.selection
    local buf = opts.origin_buf
    local name = (buf and vim.api.nvim_buf_is_valid(buf) and vim.bo[buf].buftype == "")
        and vim.api.nvim_buf_get_name(buf)
      or ""
    local loc_line = ""
    if opts.l1 and opts.l2 then
      local range = ("L%d-L%d"):format(opts.l1, opts.l2)
      loc_line = (name ~= "" and ("@" .. project.relative_path(name) .. ":" .. range)) or range
    end
    local payload = loc_line ~= "" and ("%s\n```\n%s\n```"):format(loc_line, sel) or sel

    items[#items + 1] = {
      hotkey = "c",
      icon = icons.get("file"),
      hl = "AVimBrandGreen",
      label = "Copy",
      hint = "^C",
      run = function()
        pcall(vim.fn.setreg, "+", sel)
        pcall(vim.fn.setreg, '"', sel)
      end,
    }
    items[#items + 1] = {
      hotkey = "x",
      icon = icons.get("diff_del"),
      hl = "AVimBadgeGate",
      label = "Cut",
      hint = "^X",
      run = function()
        pcall(vim.fn.setreg, "+", sel)
        pcall(vim.fn.setreg, '"', sel)
        pcall(vim.cmd, 'normal! gv"_d')
      end,
    }
    items[#items + 1] = {
      hotkey = "s",
      icon = icons.get("agent"),
      hl = "AVimBrandCyan",
      label = "Send to Agent",
      hint = "␣amv",
      run = function()
        require("avim.agent").send_or_open(payload, { submit = false })
      end,
    }
    items[#items + 1] = {
      hotkey = "m",
      icon = icons.get("agent"),
      hl = "AVimBrandTeal",
      label = "Ask Agent",
      hint = "␣amm",
      run = function()
        require("avim.agent").message_agent({ selection = payload })
      end,
    }
    items[#items + 1] = { sep = true }
  end

  -- Direct top-level actions matching `<leader>` which-key descriptions
  local quick_specs = {
    { key = "<leader>c", hotkey = "c", icon = icons.get("explorer"), hl = "AVimBrandCyan", label = "Coding" },
    { key = "<leader>A", hotkey = "A", icon = icons.get("agent"), hl = "AVimBrandGreen", label = "Agent" },
    { key = "<leader>W", hotkey = "W", icon = icons.get("workflow"), hl = "AVimBrandTeal", label = "Workflow" },
    { key = "<leader>h", hotkey = "h", icon = icons.get("project"), hl = "AVimSection", label = "Dashboard" },
    { key = "<leader>?", hotkey = "?", icon = icons.get("menu"), hl = "AVimSection", label = "Help" },
    { key = "<leader>ft", hotkey = "/", icon = icons.get("continue"), hl = "AVimMuted", label = "Terminal", hint = "^/" },
  }
  local added_quick = 0
  for _, qs in ipairs(quick_specs) do
    local act = find_action_by_key(list, qs.key)
    if act then
      items[#items + 1] = {
        hotkey = qs.hotkey,
        icon = qs.icon,
        hl = qs.hl,
        label = qs.label,
        hint = qs.hint or compact_hint(act.key),
        run = function() exec_cmd(act.cmd) end,
      }
      added_quick = added_quick + 1
    end
  end

  if added_quick > 0 then
    items[#items + 1] = { sep = true }
  end

  -- Expandable Leader groups matching `which-key` `<leader>` prefixes (command-only entries live in aVim Menu)
  local group_defs = {
    {
      hotkey = "a",
      icon = icons.get("agent"),
      hl = "AVimBrandGreen",
      title = "Agent",
      match = function(it) return is_leader_action(it) and it.key:find("<leader>a", 1, true) == 1 end,
    },
    {
      hotkey = "p",
      icon = icons.get("workflow"),
      hl = "AVimBrandTeal",
      title = "Workflow",
      match = function(it) return is_leader_action(it) and it.key:find("<leader>p", 1, true) == 1 end,
    },
    {
      hotkey = "f",
      icon = icons.get("files"),
      hl = "AVimBrandCyan",
      title = "Files",
      match = function(it)
        return is_leader_action(it)
          and (it.key:find("<leader>f", 1, true) == 1 or it.key:find("<leader>s", 1, true) == 1)
          and it.key ~= "<leader>ft"
      end,
    },
    {
      hotkey = "g",
      icon = icons.get("review"),
      hl = "AVimBadgeGate",
      title = "Git",
      match = function(it) return is_leader_action(it) and it.key:find("<leader>g", 1, true) == 1 end,
    },
    {
      hotkey = "t",
      icon = icons.get("uat"),
      hl = "AVimBrandCyan",
      title = "Test",
      match = function(it) return is_leader_action(it) and it.key:find("<leader>t", 1, true) == 1 end,
    },
    {
      hotkey = "d",
      icon = icons.get("warn"),
      hl = "AVimBadgeGate",
      title = "Debug",
      match = function(it) return is_leader_action(it) and it.key:find("<leader>d", 1, true) == 1 end,
    },
    {
      hotkey = "b",
      icon = icons.get("file"),
      hl = "AVimSection",
      title = "Buffers & Win",
      match = function(it)
        return is_leader_action(it)
          and (it.key:find("<leader>b", 1, true) == 1 or it.key:find("<leader>w", 1, true) == 1 or it.key:find("<leader><tab>", 1, true) == 1)
      end,
    },
    {
      hotkey = "u",
      icon = "󰏘",
      hl = "AVimBrandTeal",
      title = "UI",
      match = function(it) return is_leader_action(it) and it.key:find("<leader>u", 1, true) == 1 end,
    },
    {
      hotkey = "S",
      icon = icons.get("settings"),
      hl = "AVimMuted",
      title = "Settings",
      match = function(it) return is_leader_action(it) and it.key:find("<leader>S", 1, true) == 1 end,
    },
  }

  local added_groups = 0
  for _, gd in ipairs(group_defs) do
    local members = filter_by_group(list, gd.match)
    if #members > 0 then
      items[#items + 1] = {
        hotkey = gd.hotkey,
        icon = gd.icon,
        hl = gd.hl,
        label = "+" .. gd.title,
        hint = ("%d ▸"):format(#members),
        group_title = gd.title,
        children = members,
      }
      added_groups = added_groups + 1
    end
  end

  if added_groups > 0 then
    items[#items + 1] = { sep = true }
  end

  items[#items + 1] = {
    hotkey = "q",
    icon = icons.get("quit"),
    hl = "AVimMuted",
    label = "Quit",
    hint = "qq",
    run = function()
      require("avim.core.keymaps").quit_avim()
    end,
  }

  return items
end

---Close the active right-click Leader Menu if open.
function M.close()
  local st = active_state
  if not st then
    return
  end
  active_state = nil
  st.closing = true
  if st.augroup then
    pcall(vim.api.nvim_del_augroup_by_id, st.augroup)
  end
  if st.win and vim.api.nvim_win_is_valid(st.win) then
    pcall(vim.api.nvim_win_close, st.win, true)
  end
end

local function compute_anchor(width, height, anchor_row, anchor_col)
  local max_row = math.max(0, vim.o.lines - height - 3)
  local max_col = math.max(0, vim.o.columns - width - 2)
  if type(anchor_row) == "number" and anchor_row > 0 and type(anchor_col) == "number" and anchor_col > 0 then
    local row = math.max(0, math.min(max_row, anchor_row))
    local col = math.max(0, math.min(max_col, anchor_col))
    return row, col
  end
  -- Fallback when opened without mouse coordinates: bottom-right helix style
  return max_row, math.max(0, max_col - 1)
end

---Open the clickable which-key-style cascading Leader Menu near the mouse cursor.
---@param opts? { mode?: string, selection?: string, l1?: integer, l2?: integer, row?: integer, col?: integer, origin_win?: integer }
---@return integer|nil win, integer|nil buf
function M.open(opts)
  opts = opts or {}
  M.close()

  local mp = vim.fn.getmousepos()
  local origin_win = opts.origin_win
  if not (origin_win and vim.api.nvim_win_is_valid(origin_win)) then
    if type(mp) == "table" and type(mp.winid) == "number" and mp.winid > 0
      and vim.api.nvim_win_is_valid(mp.winid)
      and vim.api.nvim_win_get_config(mp.winid).relative == ""
    then
      origin_win = mp.winid
    else
      origin_win = vim.api.nvim_get_current_win()
    end
  end
  local origin_buf = (origin_win and vim.api.nvim_win_is_valid(origin_win))
      and vim.api.nvim_win_get_buf(origin_win)
    or vim.api.nvim_get_current_buf()

  local anchor_row = opts.row or (type(mp) == "table" and mp.screenrow or 0)
  local anchor_col = opts.col or (type(mp) == "table" and mp.screencol or 0)

  local root_items = M.build_root_items({
    selection = opts.selection,
    origin_buf = origin_buf,
    l1 = opts.l1,
    l2 = opts.l2,
  })

  local buf = board.create_scratch("avim-context-menu")
  local ns = vim.api.nvim_create_namespace("avim_context_menu")
  local st = {
    buf = buf,
    win = nil,
    ns = ns,
    origin_win = origin_win,
    root_items = root_items,
    level = "root",
    current_group = nil,
    row_items = {},
    bound_hotkeys = {},
    closing = false,
  }
  active_state = st

  local function clear_hotkeys()
    for _, k in ipairs(st.bound_hotkeys) do
      pcall(vim.keymap.del, "n", k, { buffer = buf })
    end
    st.bound_hotkeys = {}
  end

  local render_level

  local function run_item(item)
    if not item then
      return
    end
    if item.back then
      render_level("root", nil)
      return
    end
    if type(item.children) == "table" then
      render_level("group", item)
      return
    end
    local target_win = st.origin_win
    M.close()
    if target_win and vim.api.nvim_win_is_valid(target_win) then
      pcall(vim.api.nvim_set_current_win, target_win)
    end
    if type(item.run) == "function" then
      item.run()
    end
  end

  local function build_group_items(group_entry)
    local out = {
      {
        back = true,
        hotkey = nil,
        icon = "←",
        hl = "AVimMuted",
        label = "Back",
        hint = "BS",
      },
      { sep = true },
    }
    local keys = "123456789abcdefghijklmnopqrstuvwxyz"
    for idx, act in ipairs(group_entry.children or {}) do
      local hk = idx <= #keys and keys:sub(idx, idx) or nil
      if hk == "j" or hk == "k" or hk == "q" or hk == "h" then
        hk = nil
      end
      out[#out + 1] = {
        hotkey = hk,
        icon = group_entry.icon,
        hl = group_entry.hl,
        label = short_desc(act),
        hint = compact_hint(act.key),
        run = function() exec_cmd(act.cmd) end,
      }
    end
    return out
  end

  render_level = function(level, group_entry)
    if not vim.api.nvim_buf_is_valid(buf) then
      return
    end
    st.level = level
    st.current_group = group_entry
    clear_hotkeys()

    local view_items = level == "group" and build_group_items(group_entry) or st.root_items
    local max_w = math.max(30, math.min(42, vim.o.columns - 6))
    local max_h = math.max(8, math.min(#view_items, vim.o.lines - 6))
    local inner_w = max_w - 4

    local lines = {}
    local spans_by_row = {}
    local row_items = {}
    local first_action_row = nil

    for _, item in ipairs(view_items) do
      if item.sep then
        local l, sp = board.build_row({
          { "  " },
          { string.rep("─", inner_w), "AVimCardBorder" },
        })
        lines[#lines + 1] = l
        spans_by_row[#lines] = sp
      else
        local hk_txt = item.hotkey or " "
        local hint_txt = truncate_display(item.hint or "", 12)
        local hint_w = vim.fn.strdisplaywidth(hint_txt)
        local prefix_w = 2 + 2 + 1 + 2 + 1 -- "  " + hk(2) + " " + icon(2) + " "
        local label_budget = math.max(10, max_w - 2 - prefix_w - (hint_w > 0 and (hint_w + 2) or 0))
        local label_txt = truncate_display(item.label, label_budget)
        local used_w = prefix_w + vim.fn.strdisplaywidth(label_txt) + hint_w
        local gap = math.max(1, max_w - 2 - used_w)
        local label_hl = item.children and "AVimSection" or (item.back and "AVimMuted" or "AVimLabel")
        local l, sp = board.build_row({
          { "  " },
          { hk_txt, "AVimKey", 2 },
          { " " },
          { item.icon or " ", item.hl or "AVimBrandGreen", 2 },
          { " " },
          { label_txt, label_hl },
          { string.rep(" ", gap) },
          { hint_txt, "AVimMuted" },
        })
        lines[#lines + 1] = l
        spans_by_row[#lines] = sp
        row_items[#lines] = item
        if not first_action_row then
          first_action_row = #lines
        end
        if item.hotkey and item.hotkey ~= "q" and item.hotkey ~= "j" and item.hotkey ~= "k" then
          local target = item
          vim.keymap.set("n", item.hotkey, function()
            run_item(target)
          end, { buffer = buf, silent = true, nowait = true })
          st.bound_hotkeys[#st.bound_hotkeys + 1] = item.hotkey
        end
      end
    end

    st.row_items = row_items
    board.render(buf, ns, lines, spans_by_row)

    local title = level == "group"
        and (" " .. (group_entry.icon or "") .. " " .. group_entry.group_title .. " ")
      or " Leader "
    local win_h = math.max(3, math.min(#lines, max_h))
    local row, col = compute_anchor(max_w, win_h, anchor_row, anchor_col)

    if st.win and vim.api.nvim_win_is_valid(st.win) then
      pcall(vim.api.nvim_win_set_config, st.win, {
        relative = "editor",
        row = row,
        col = col,
        width = max_w,
        height = win_h,
        title = title,
        title_pos = "left",
      })
    else
      st.win = vim.api.nvim_open_win(buf, true, {
        relative = "editor",
        row = row,
        col = col,
        width = max_w,
        height = win_h,
        style = "minimal",
        border = "single",
        title = title,
        title_pos = "left",
        zindex = 90,
      })
      vim.wo[st.win].cursorline = true
      vim.wo[st.win].wrap = false
      vim.wo[st.win].winhighlight = "Normal:NormalFloat,FloatBorder:AVimBorder,FloatTitle:AVimTitle,CursorLine:Visual"
    end

    if first_action_row and st.win and vim.api.nvim_win_is_valid(st.win) then
      pcall(vim.api.nvim_win_set_cursor, st.win, { first_action_row, 2 })
    end
  end

  render_level("root", nil)

  local function activate_cursor_row()
    if not (st.win and vim.api.nvim_win_is_valid(st.win)) then
      return
    end
    local lnum = vim.api.nvim_win_get_cursor(st.win)[1]
    local item = st.row_items[lnum]
    if item then
      run_item(item)
    end
  end

  local function go_back_or_close()
    if st.level == "group" then
      render_level("root", nil)
    else
      M.close()
    end
  end

  local bopts = { buffer = buf, silent = true, nowait = true }
  vim.keymap.set("n", "<CR>", activate_cursor_row, bopts)
  vim.keymap.set("n", "<LeftRelease>", activate_cursor_row, bopts)
  vim.keymap.set("n", "<2-LeftMouse>", function() end, bopts)
  vim.keymap.set("n", "<RightMouse>", go_back_or_close, bopts)
  vim.keymap.set("n", "<BS>", go_back_or_close, bopts)
  vim.keymap.set("n", "h", go_back_or_close, bopts)
  vim.keymap.set("n", "<Esc>", M.close, bopts)
  vim.keymap.set("n", "q", M.close, bopts)

  st.augroup = vim.api.nvim_create_augroup("avim_context_menu_" .. buf, { clear = true })
  vim.api.nvim_create_autocmd({ "WinLeave", "BufLeave" }, {
    group = st.augroup,
    buffer = buf,
    callback = function()
      if not st.closing then
        vim.schedule(M.close)
      end
    end,
    desc = "Close right-click Leader Menu when clicking outside",
  })

  return st.win, buf
end

return M

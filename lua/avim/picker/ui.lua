-- Centered LazyVim-style 3-pane floating fuzzy picker (Prompt + Results List + Live Preview).
-- Zero external visual dependencies: uses Neovim's C-speed `matchfuzzypos()`, `avim.ui.icons`
-- (`mini.icons` colored glyphs + Unicode fallback), native Treesitter/syntax preview, and
-- harmonized `AVim*` / `loong.nvim` highlights.

local board = require("avim.ui.board")
local icons = require("avim.ui.icons")

local M = {}

local MAX_BROWSE_ITEMS = 1000
local MAX_QUERY_ITEMS = 250
local MAX_PREVIEW_BYTES = 65536
local MAX_PREVIEW_LINES = 400

local active_session = nil

local function win_valid(w)
  return type(w) == "number" and vim.api.nvim_win_is_valid(w)
end

local function buf_valid(b)
  return type(b) == "number" and vim.api.nvim_buf_is_valid(b)
end

local function truncate_display(str, max_cells)
  if max_cells <= 1 then
    return ""
  end
  if vim.fn.strdisplaywidth(str) <= max_cells then
    return str
  end
  local out = {}
  local used = 0
  local target = max_cells - 1
  local n = vim.fn.strchars(str)
  for i = 0, n - 1 do
    local ch = vim.fn.strcharpart(str, i, 1)
    local w = vim.fn.strdisplaywidth(ch)
    if used + w > target then
      break
    end
    out[#out + 1] = ch
    used = used + w
  end
  return table.concat(out) .. "…"
end

local function read_file_preview(path, target_lnum)
  local uv = vim.uv or vim.loop
  if not uv or type(path) ~= "string" or path == "" then
    return nil, "Unavailable"
  end
  local fd = uv.fs_open(path, "r", 438)
  if not fd then
    return nil, "Cannot read file"
  end
  local stat = uv.fs_fstat(fd)
  if not stat or stat.type ~= "file" then
    uv.fs_close(fd)
    return nil, "Not a regular file"
  end
  local size = stat.size or 0
  if size == 0 then
    uv.fs_close(fd)
    return { "" }, nil, 1
  end

  local read_len = math.min(size, MAX_PREVIEW_BYTES)
  local offset = 0
  local start_line = 1
  -- For deep line targets (e.g. grep hits past 64KB), read via vim.fn.readfile window when safe
  if target_lnum and target_lnum > 300 and size <= 2 * 1024 * 1024 then
    uv.fs_close(fd)
    local ok_r, all = pcall(vim.fn.readfile, path)
    if not ok_r or type(all) ~= "table" then
      return nil, "Cannot read file"
    end
    local s = math.max(1, target_lnum - 120)
    local e = math.min(#all, s + MAX_PREVIEW_LINES - 1)
    local slice = {}
    for i = s, e do
      slice[#slice + 1] = all[i]
    end
    return slice, nil, s
  end

  local chunk = uv.fs_read(fd, read_len, offset) or ""
  uv.fs_close(fd)

  local probe = chunk:sub(1, 1024)
  if probe:find("\0", 1, true) then
    local kb = math.max(1, math.floor(size / 1024))
    return nil, ("Binary file (%d KB)"):format(kb)
  end

  local lines = vim.split(chunk:gsub("\r\n", "\n"), "\n", { plain = true })
  if #lines > MAX_PREVIEW_LINES then
    local capped = {}
    for i = 1, MAX_PREVIEW_LINES do
      capped[i] = lines[i]
    end
    lines = capped
  end
  return lines, nil, start_line
end

local function compute_layout(opts)
  local cols = vim.o.columns
  local rows = vim.o.lines
  local total_w = math.min(cols - 4, math.max(54, math.floor(cols * 0.86)))
  local total_h = math.min(rows - 4, math.max(12, math.floor(rows * 0.78)))
  local top = math.max(1, math.floor((rows - total_h) / 2) - 1)
  local left = math.max(2, math.floor((cols - total_w) / 2))

  local show_preview = (opts.preview ~= false) and (total_w >= 84) and (total_h >= 12)
  local list_col_w = show_preview and math.floor(total_w * 0.47) or total_w
  local prev_col_w = show_preview and (total_w - list_col_w - 1) or 0

  return {
    top = top,
    left = left,
    total_w = total_w,
    total_h = total_h,
    show_preview = show_preview,
    prompt = {
      row = top,
      col = left,
      width = math.max(20, list_col_w - 2),
      height = 1,
    },
    list = {
      row = top + 3,
      col = left,
      width = math.max(20, list_col_w - 2),
      height = math.max(5, total_h - 5),
    },
    preview = show_preview and {
      row = top,
      col = left + list_col_w + 1,
      width = math.max(24, prev_col_w - 2),
      height = math.max(8, total_h - 2),
    } or nil,
  }
end

---Open a centered 3-pane floating fuzzy picker.
---@param opts {
---  title?: string,
---  items?: table[],
---  loading?: boolean,
---  preview?: boolean,
---  live?: boolean,
---  query?: string,
---  on_query?: fun(query: string, handle: table),
---  on_choose?: fun(item: table, action?: string),
---  on_close?: fun(),
---}
---@return table handle
function M.open(opts)
  opts = opts or {}
  if active_session and type(active_session.close) == "function" then
    pcall(active_session.close)
  end

  local prev_win = vim.api.nvim_get_current_win()
  local has_ui = #vim.api.nvim_list_uis() > 0
  local title = tostring(opts.title or "Quick Open")
  local layout = compute_layout(opts)

  local prompt_buf = vim.api.nvim_create_buf(false, true)
  vim.bo[prompt_buf].buftype = "nofile"
  vim.bo[prompt_buf].bufhidden = "wipe"
  vim.bo[prompt_buf].swapfile = false
  vim.bo[prompt_buf].filetype = "avim-picker-prompt"
  vim.bo[prompt_buf].modifiable = true
  vim.api.nvim_buf_set_lines(prompt_buf, 0, -1, false, { tostring(opts.query or "") })

  local list_buf = board.create_scratch("avim-picker-list")
  local preview_buf = layout.show_preview and board.create_scratch("avim-picker-preview") or nil

  local ns_prompt = vim.api.nvim_create_namespace("avim_picker_prompt")
  local ns_list = vim.api.nvim_create_namespace("avim_picker_list")
  local ns_preview = vim.api.nvim_create_namespace("avim_picker_preview")

  local search_icon = icons.get("files")
  local chevron = icons.use_nerd() and "" or ">"

  -- Open Preview first, then List, then Prompt focused so Prompt is on top
  local preview_win = nil
  if layout.show_preview and preview_buf then
    preview_win = vim.api.nvim_open_win(preview_buf, false, {
      relative = "editor",
      row = layout.preview.row,
      col = layout.preview.col,
      width = layout.preview.width,
      height = layout.preview.height,
      style = "minimal",
      border = "solid",
      title = { { " Preview ", "AVimFloatTitle" } },
      title_pos = "left",
      zindex = 70,
    })
    local function lwo(w, k, v)
      pcall(vim.api.nvim_set_option_value, k, v, { scope = "local", win = w })
    end
    lwo(preview_win, "wrap", false)
    lwo(preview_win, "signcolumn", "no")
    lwo(preview_win, "number", false)
    lwo(preview_win, "relativenumber", false)
    lwo(preview_win, "winhighlight", "Normal:NormalFloat,FloatBorder:AVimFloatBorder,FloatTitle:AVimFloatTitle,FloatFooter:AVimFloatFooter,CursorLine:AVimSelectBg")
  end

  local show_ignored = opts.show_ignored == true
  local function format_title()
    local suffix = show_ignored and " [+ignored]" or ""
    return { { (" %s %s%s "):format(search_icon, title, suffix), "AVimFloatTitle" } }
  end

  local footer_parts = { "↑↓ move", "↵ open", "^v/^s split" }
  if layout.show_preview then
    footer_parts[#footer_parts + 1] = "^d/^u preview"
  end
  if type(opts.on_toggle_ignored) == "function" then
    footer_parts[#footer_parts + 1] = "M-i ignored"
  end
  footer_parts[#footer_parts + 1] = "esc close"
  local footer_text = " " .. table.concat(footer_parts, " · ") .. " "
  local list_win = vim.api.nvim_open_win(list_buf, false, {
    relative = "editor",
    row = layout.list.row,
    col = layout.list.col,
    width = layout.list.width,
    height = layout.list.height,
    style = "minimal",
    border = "solid",
    footer = { { footer_text, "AVimFloatFooter" } },
    footer_pos = "center",
    zindex = 71,
  })
  local function lwo_p(w, k, v)
    pcall(vim.api.nvim_set_option_value, k, v, { scope = "local", win = w })
  end
  lwo_p(list_win, "cursorline", true)
  lwo_p(list_win, "wrap", false)
  lwo_p(list_win, "signcolumn", "no")
  lwo_p(list_win, "number", false)
  lwo_p(list_win, "relativenumber", false)
  lwo_p(list_win, "winhighlight", "Normal:NormalFloat,FloatBorder:AVimFloatBorder,FloatTitle:AVimFloatTitle,FloatFooter:AVimFloatFooter,CursorLine:AVimSelectBg")

  local prompt_win = vim.api.nvim_open_win(prompt_buf, true, {
    relative = "editor",
    row = layout.prompt.row,
    col = layout.prompt.col,
    width = layout.prompt.width,
    height = layout.prompt.height,
    style = "minimal",
    border = "solid",
    title = format_title(),
    title_pos = "left",
    zindex = 72,
  })
  lwo_p(prompt_win, "wrap", false)
  lwo_p(prompt_win, "cursorline", false)
  lwo_p(prompt_win, "signcolumn", "no")
  lwo_p(prompt_win, "number", false)
  lwo_p(prompt_win, "relativenumber", false)
  lwo_p(prompt_win, "statuscolumn", "%#AVimBrandTeal#  " .. chevron .. " %*")
  lwo_p(prompt_win, "winhighlight", "Normal:NormalFloat,FloatBorder:AVimFloatBorderActive,FloatTitle:AVimFloatTitle,FloatFooter:AVimFloatFooter")

  local state = {
    closed = false,
    all_items = opts.items or {},
    loading = opts.loading == true,
    query = tostring(opts.query or ""),
    filtered = {},
    match_positions = {},
    sel_idx = 1,
    preview_timer = nil,
    query_timer = nil,
    last_preview_key = nil,
  }

  local handle = {}
  handle.state = state
  handle.wins = { prompt = prompt_win, list = list_win, preview = preview_win }
  handle.bufs = { prompt = prompt_buf, list = list_buf, preview = preview_buf }

  local function stop_timer(t)
    if t then
      pcall(function()
        t:stop()
        if not t:is_closing() then
          t:close()
        end
      end)
    end
  end

  local function close(restore_prev)
    if state.closed then
      return
    end
    state.closed = true
    if active_session == handle then
      active_session = nil
    end
    stop_timer(state.preview_timer)
    stop_timer(state.query_timer)
    state.preview_timer = nil
    state.query_timer = nil

    if has_ui then
      pcall(vim.cmd, "stopinsert")
    end
    for _, w in ipairs({ prompt_win, list_win, preview_win }) do
      if win_valid(w) then
        pcall(vim.api.nvim_win_close, w, true)
      end
    end
    if restore_prev ~= false and win_valid(prev_win) then
      pcall(vim.api.nvim_set_current_win, prev_win)
    end
    if type(opts.on_close) == "function" then
      pcall(opts.on_close)
    end
  end

  local function update_counter()
    if not buf_valid(prompt_buf) then
      return
    end
    vim.api.nvim_buf_clear_namespace(prompt_buf, ns_prompt, 0, -1)
    local total = #state.all_items
    local shown = #state.filtered
    local txt
    if state.loading then
      txt = shown > 0 and (" %d / %d · scanning… "):format(shown, total) or " scanning… "
    elseif total == 0 then
      txt = " 0 "
    elseif shown == total then
      txt = (" %d / %d "):format(math.min(state.sel_idx, shown), total)
    else
      txt = (" %d / %d (%d) "):format(shown > 0 and state.sel_idx or 0, shown, total)
    end
    pcall(vim.api.nvim_buf_set_extmark, prompt_buf, ns_prompt, 0, 0, {
      virt_text = { { txt, "AVimMuted" } },
      virt_text_pos = "right_align",
      hl_mode = "combine",
    })
  end

  local function render_preview_now()
    if state.closed or not (win_valid(preview_win) and buf_valid(preview_buf)) then
      return
    end
    local item = state.filtered[state.sel_idx]
    local pkey = item and (tostring(item.kind or "") .. "::" .. tostring(item.path or item.id or item.text or "") .. "::" .. tostring(item.lnum or "")) or "__empty__"
    if pkey == state.last_preview_key then
      return
    end
    state.last_preview_key = pkey

    pcall(vim.treesitter.stop, preview_buf)
    vim.bo[preview_buf].syntax = ""
    vim.api.nvim_buf_clear_namespace(preview_buf, ns_preview, 0, -1)

    local pw = layout.preview and layout.preview.width or 48

    if not item then
      vim.wo[preview_win].number = false
      vim.wo[preview_win].cursorline = false
      pcall(vim.api.nvim_win_set_config, preview_win, { title = { { " Preview ", "AVimMuted" } }, title_pos = "left" })
      board.render(preview_buf, ns_preview, { "", "  No matching items." }, { [2] = { { start_col = 2, end_col = 20, hl = "AVimMuted" } } })
      return
    end

    -- File / Grep / Buffer preview with real syntax highlighting
    if type(item.path) == "string" and item.path ~= "" then
      local ic, ic_hl = item.icon, item.icon_hl
      if not ic or ic == "" then
        ic, ic_hl = icons.file_icon(item.path)
      end
      local title_str = truncate_display(item.rel or item.label or vim.fn.fnamemodify(item.path, ":t"), math.max(12, pw - 6))
      pcall(vim.api.nvim_win_set_config, preview_win, {
        title = {
          { " " .. ic .. " ", ic_hl or "AVimFloatTitle" },
          { title_str .. " ", "AVimFloatTitle" },
        },
        title_pos = "left",
      })

      local lines, err, start_line = read_file_preview(item.path, item.lnum)
      if not lines then
        vim.wo[preview_win].number = false
        vim.wo[preview_win].cursorline = false
        local l, sp = board.build_row({ { "  " }, { tostring(err or "Unavailable"), "AVimMuted" } })
        board.render(preview_buf, ns_preview, { "", l }, { [2] = sp })
        return
      end

      vim.bo[preview_buf].modifiable = true
      vim.api.nvim_buf_set_lines(preview_buf, 0, -1, false, lines)
      vim.bo[preview_buf].modifiable = false

      vim.wo[preview_win].number = true
      vim.wo[preview_win].cursorline = (type(item.lnum) == "number")

      local ok_ft, ft = pcall(vim.filetype.match, { filename = item.path, buf = preview_buf })
      if ok_ft and type(ft) == "string" and ft ~= "" then
        local ts_started = false
        local ok_lang, lang = pcall(vim.treesitter.language.get_lang, ft)
        if ok_lang and type(lang) == "string" and lang ~= "" then
          ts_started = pcall(vim.treesitter.start, preview_buf, lang)
        end
        if not ts_started then
          pcall(function()
            vim.bo[preview_buf].syntax = ft
          end)
        end
      end

      local rel_lnum = type(item.lnum) == "number" and math.max(1, math.min(#lines, item.lnum - (start_line - 1))) or 1
      pcall(vim.api.nvim_win_set_cursor, preview_win, { rel_lnum, 0 })
      if type(item.lnum) == "number" then
        pcall(vim.api.nvim_win_call, preview_win, function()
          vim.cmd("normal! zz")
        end)
        pcall(vim.api.nvim_buf_set_extmark, preview_buf, ns_preview, rel_lnum - 1, 0, {
          line_hl_group = "AVimSelectBg",
          priority = 120,
        })
      end
      return
    end

    -- Rich styled card preview for Agents, Workflows, and structured items
    vim.wo[preview_win].number = false
    vim.wo[preview_win].cursorline = false
    local header_ic = item.icon or icons.get("menu")
    local header_hl = item.icon_hl or "AVimTitle"
    local card_title = truncate_display(item.label or item.text or "Preview", math.max(12, pw - 6))
    pcall(vim.api.nvim_win_set_config, preview_win, {
      title = {
        { " " .. header_ic .. " ", header_hl },
        { card_title .. " ", "AVimFloatTitle" },
      },
      title_pos = "left",
    })

    local out_lines = { "" }
    local spans_by_row = {}
    if type(item.preview_card) == "table" then
      local card = item.preview_card
      local hl_row, hl_sp = board.build_row({
        { "  " },
        { header_ic .. "  ", header_hl },
        { tostring(card.title or item.label or ""), "AVimTitle" },
      })
      out_lines[#out_lines + 1] = hl_row
      spans_by_row[#out_lines] = hl_sp

      if type(card.subtitle) == "string" and card.subtitle ~= "" then
        local sl, ssp = board.build_row({ { "     " }, { card.subtitle, "AVimMuted" } })
        out_lines[#out_lines + 1] = sl
        spans_by_row[#out_lines] = ssp
      end

      local rule = "  " .. string.rep("─", math.max(12, math.min(pw - 4, 42)))
      out_lines[#out_lines + 1] = rule
      spans_by_row[#out_lines] = { { start_col = 2, end_col = #rule, hl = "AVimBorder" } }
      out_lines[#out_lines + 1] = ""

      for _, field in ipairs(card.fields or {}) do
        local fl, fsp = board.build_row({
          { "  " },
          { tostring(field.key or ""), "AVimMuted", 11 },
          { " " },
          { tostring(field.value or "-"), field.hl or "AVimLabel" },
        })
        out_lines[#out_lines + 1] = fl
        spans_by_row[#out_lines] = fsp
      end

      if type(card.footer) == "string" and card.footer ~= "" then
        out_lines[#out_lines + 1] = ""
        local ftl, ftsp = board.build_row({ { "  " }, { card.footer, "AVimBrandTeal" } })
        out_lines[#out_lines + 1] = ftl
        spans_by_row[#out_lines] = ftsp
      end
    elseif type(item.preview_lines) == "table" and #item.preview_lines > 0 then
      for _, pl in ipairs(item.preview_lines) do
        local l, sp = board.build_row({ { "  " }, { tostring(pl), "AVimLabel" } })
        out_lines[#out_lines + 1] = l
        spans_by_row[#out_lines] = sp
      end
    else
      local l, sp = board.build_row({ { "  " }, { tostring(item.text or ""), "AVimLabel" } })
      out_lines[#out_lines + 1] = l
      spans_by_row[#out_lines] = sp
    end

    board.render(preview_buf, ns_preview, out_lines, spans_by_row)
  end

  local function schedule_preview(immediate)
    if state.closed or not layout.show_preview then
      return
    end
    stop_timer(state.preview_timer)
    state.preview_timer = nil
    if immediate or not has_ui then
      render_preview_now()
      return
    end
    local uv = vim.uv or vim.loop
    if not uv or type(uv.new_timer) ~= "function" then
      render_preview_now()
      return
    end
    local timer = uv.new_timer()
    state.preview_timer = timer
    timer:start(20, 0, vim.schedule_wrap(function()
      if state.preview_timer == timer then
        state.preview_timer = nil
      end
      stop_timer(timer)
      render_preview_now()
    end))
  end

  local function render_list(immediate_preview)
    if state.closed or not buf_valid(list_buf) then
      return
    end
    local count = #state.filtered
    if count == 0 then
      state.sel_idx = 1
      local empty_msg = state.loading and "  Scanning project files…" or "  No matches found"
      local l, sp = board.build_row({ { empty_msg, "AVimMuted" } })
      board.render(list_buf, ns_list, { l }, { [1] = sp })
      update_counter()
      schedule_preview(immediate_preview)
      return
    end

    state.sel_idx = math.max(1, math.min(state.sel_idx, count))

    local lines = {}
    local spans_by_row = {}
    local badges_by_row = {}
    local match_hl_by_row = {}
    local lw = layout.list.width

    for i = 1, count do
      local item = state.filtered[i]
      local active = (i == state.sel_idx)
      local ptr = active and "▸ " or "  "
      local ic = item.icon or ""
      local ic_seg = ic ~= "" and (ic .. "  ") or ""
      local label = tostring(item.label or item.text or "")
      local detail = tostring(item.detail or "")
      local badge = (type(item.badge) == "string" and item.badge ~= "") and item.badge or nil

      local badge_reserve = badge and (vim.fn.strdisplaywidth(badge) + 3) or 0
      local avail = math.max(10, lw - 3 - vim.fn.strdisplaywidth(ic_seg) - badge_reserve)
      local label_w = vim.fn.strdisplaywidth(label)
      local detail_disp = detail
      if detail_disp ~= "" then
        local rem = avail - label_w - 2
        if rem < 4 then
          detail_disp = ""
        elseif vim.fn.strdisplaywidth(detail_disp) > rem then
          detail_disp = truncate_display(detail_disp, rem)
        end
      end
      local label_disp = label
      if vim.fn.strdisplaywidth(label_disp) > avail then
        label_disp = truncate_display(label_disp, avail)
        detail_disp = ""
      end

      local segs = {
        { " " },
        { ptr, active and "AVimBrandTeal" or "AVimMuted" },
      }
      if ic_seg ~= "" then
        segs[#segs + 1] = { ic_seg, item.icon_hl or "AVimLabel" }
      end
      local label_start_col = 0
      for _, s in ipairs(segs) do
        label_start_col = label_start_col + #s[1]
      end
      segs[#segs + 1] = { label_disp, active and "AVimTitle" or (item.label_hl or "AVimLabel") }

      local detail_start_col = nil
      if detail_disp ~= "" then
        segs[#segs + 1] = { "  " }
        detail_start_col = label_start_col + #label_disp + 2
        segs[#segs + 1] = { detail_disp, item.detail_hl or "AVimMuted" }
      end

      local line, sp = board.build_row(segs)
      lines[i] = line
      spans_by_row[i] = sp

      if badge then
        badges_by_row[i] = { text = " " .. badge .. " ", hl = item.badge_hl or "AVimSubtle" }
      end

      -- Overlay fuzzy match character highlights mapped cleanly onto label & detail byte ranges
      local pos = state.match_positions[i]
      if type(pos) == "table" and #pos > 0 then
        local mhl = {}
        local label_len = #label
        local label_disp_len = #label_disp
        local detail_len = #detail
        local detail_disp_len = #detail_disp
        local is_rel_layout = (item.search_layout == "rel") and detail_len > 0
        for _, p0 in ipairs(pos) do
          if is_rel_layout then
            -- item.search is `dir .. "/" .. fname`: [0, detail_len) -> detail, [detail_len+1, ..) -> label
            if p0 < detail_len then
              if detail_start_col and p0 < detail_disp_len then
                local col = detail_start_col + p0
                local ch_end = math.min(#line, col + (vim.str_utf_end(line, col + 1) or 0) + 1)
                mhl[#mhl + 1] = { start_col = col, end_col = ch_end, hl = "AVimBrandGreen" }
              end
            else
              local lp = p0 - detail_len - 1
              if lp >= 0 and lp < label_disp_len then
                local col = label_start_col + lp
                local ch_end = math.min(#line, col + (vim.str_utf_end(line, col + 1) or 0) + 1)
                mhl[#mhl + 1] = { start_col = col, end_col = ch_end, hl = "AVimBrandGreen" }
              end
            end
          elseif p0 < label_len then
            if p0 < label_disp_len then
              local col = label_start_col + p0
              local ch_end = math.min(#line, col + (vim.str_utf_end(line, col + 1) or 0) + 1)
              mhl[#mhl + 1] = { start_col = col, end_col = ch_end, hl = "AVimBrandGreen" }
            end
          elseif detail_start_col and detail_disp_len > 0 then
            local dp = p0 - label_len - 1
            if dp >= 0 and dp < detail_disp_len then
              local col = detail_start_col + dp
              local ch_end = math.min(#line, col + (vim.str_utf_end(line, col + 1) or 0) + 1)
              mhl[#mhl + 1] = { start_col = col, end_col = ch_end, hl = "AVimBrandGreen" }
            end
          end
        end
        if #mhl > 0 then
          match_hl_by_row[i] = mhl
        end
      end
    end

    board.render(list_buf, ns_list, lines, spans_by_row)

    -- Apply fuzzy match highlights and right-aligned badges
    for row_idx, mhl in pairs(match_hl_by_row) do
      for _, h in ipairs(mhl) do
        pcall(vim.api.nvim_buf_set_extmark, list_buf, ns_list, row_idx - 1, h.start_col, {
          end_col = h.end_col,
          hl_group = h.hl,
          priority = 200,
        })
      end
    end
    for row_idx, b in pairs(badges_by_row) do
      pcall(vim.api.nvim_buf_set_extmark, list_buf, ns_list, row_idx - 1, 0, {
        virt_text = { { b.text, b.hl } },
        virt_text_pos = "right_align",
        hl_mode = "combine",
      })
    end

    if win_valid(list_win) then
      pcall(vim.api.nvim_win_set_cursor, list_win, { state.sel_idx, 0 })
    end
    update_counter()
    schedule_preview(immediate_preview)
  end

  local function refilter(immediate_preview)
    if state.closed then
      return
    end
    local q = vim.trim(state.query)
    if opts.live or q == "" then
      local out = {}
      local n = math.min(#state.all_items, MAX_BROWSE_ITEMS)
      for i = 1, n do
        out[i] = state.all_items[i]
      end
      state.filtered = out
      state.match_positions = {}
    else
      -- Ensure every item has a searchable `search` string
      for _, it in ipairs(state.all_items) do
        if it.search == nil then
          local lbl = tostring(it.label or it.text or "")
          local det = tostring(it.detail or "")
          it.search = det ~= "" and (lbl .. " " .. det) or lbl
        end
      end
      -- Support both single-token path queries (`picker/init`) and space-separated multi-token queries (`init picker`)
      local tokens = vim.split(q, "%s+", { trimempty = true })
      local candidates = state.all_items
      local pos_by_item = {}
      local matched_ok = true
      for t_idx, tok in ipairs(tokens) do
        local mf_opts = { key = "search" }
        if t_idx == #tokens then
          mf_opts.limit = MAX_QUERY_ITEMS
        end
        local ok_mf, res = pcall(vim.fn.matchfuzzypos, candidates, tok, mf_opts)
        if ok_mf and type(res) == "table" and type(res[1]) == "table" then
          candidates = res[1]
          local pos_list = res[2] or {}
          for idx_p, it in ipairs(candidates) do
            local p = pos_list[idx_p]
            if type(p) == "table" then
              if t_idx == 1 then
                pos_by_item[it] = p
              else
                local prev = pos_by_item[it]
                if type(prev) == "table" then
                  local merged = {}
                  local seen = {}
                  for _, v in ipairs(prev) do
                    if not seen[v] then seen[v] = true; merged[#merged + 1] = v end
                  end
                  for _, v in ipairs(p) do
                    if not seen[v] then seen[v] = true; merged[#merged + 1] = v end
                  end
                  pos_by_item[it] = merged
                else
                  pos_by_item[it] = p
                end
              end
            end
          end
        else
          matched_ok = false
          break
        end
      end
      if matched_ok then
        state.filtered = candidates
        local final_pos = {}
        for i, it in ipairs(candidates) do
          final_pos[i] = pos_by_item[it] or {}
        end
        state.match_positions = final_pos
      else
        local low = q:lower()
        local out = {}
        for _, it in ipairs(state.all_items) do
          if tostring(it.search or it.text or ""):lower():find(low, 1, true) then
            out[#out + 1] = it
            if #out >= MAX_QUERY_ITEMS then
              break
            end
          end
        end
        state.filtered = out
        state.match_positions = {}
      end
    end
    state.sel_idx = 1
    state.last_preview_key = nil
    render_list(immediate_preview)
  end

  local function move(delta)
    local count = #state.filtered
    if count == 0 then
      return
    end
    state.sel_idx = ((state.sel_idx - 1 + delta) % count) + 1
    render_list(false)
  end

  local function scroll_preview(delta)
    if not win_valid(preview_win) then
      return
    end
    pcall(vim.api.nvim_win_call, preview_win, function()
      local line_cnt = vim.api.nvim_buf_line_count(preview_buf)
      local cur = vim.api.nvim_win_get_cursor(preview_win)[1]
      local step = math.max(3, math.floor((layout.preview.height or 16) / 2))
      local target = math.max(1, math.min(line_cnt, cur + delta * step))
      vim.api.nvim_win_set_cursor(preview_win, { target, 0 })
      vim.cmd("normal! zz")
    end)
  end

  local function confirm(action)
    local item = state.filtered[state.sel_idx]
    close(true)
    if item and type(opts.on_choose) == "function" then
      vim.schedule(function()
        opts.on_choose(item, action)
      end)
    end
  end

  -- Public controller API for async item updates and tests
  function handle.is_active()
    return not state.closed and win_valid(prompt_win)
  end

  function handle.set_items(items, set_opts)
    if state.closed then
      return
    end
    state.all_items = type(items) == "table" and items or {}
    if type(set_opts) == "table" and set_opts.loading ~= nil then
      state.loading = set_opts.loading == true
    end
    refilter(false)
  end

  function handle.set_query(q)
    if state.closed or not buf_valid(prompt_buf) then
      return
    end
    state.query = tostring(q or "")
    vim.api.nvim_buf_set_lines(prompt_buf, 0, -1, false, { state.query })
    refilter(true)
  end

  function handle.select(idx)
    if state.closed or #state.filtered == 0 then
      return
    end
    state.sel_idx = math.max(1, math.min(idx, #state.filtered))
    render_list(true)
  end

  function handle.confirm(action)
    confirm(action)
  end

  function handle.set_show_ignored(flag)
    if state.closed then
      return
    end
    show_ignored = flag == true
    state.show_ignored = show_ignored
    if win_valid(prompt_win) then
      pcall(vim.api.nvim_win_set_config, prompt_win, { title = format_title(), title_pos = "left" })
    end
  end

  function handle.toggle_ignored()
    if state.closed or type(opts.on_toggle_ignored) ~= "function" then
      return
    end
    handle.set_show_ignored(not show_ignored)
    opts.on_toggle_ignored(show_ignored, handle)
  end

  function handle.close()
    close(true)
  end

  -- Prompt keymaps (Insert + Normal)
  local popts = { buffer = prompt_buf, silent = true, nowait = true }
  vim.keymap.set({ "i", "n" }, "<Down>", function() move(1) end, popts)
  vim.keymap.set({ "i", "n" }, "<Up>", function() move(-1) end, popts)
  vim.keymap.set({ "i", "n" }, "<C-n>", function() move(1) end, popts)
  vim.keymap.set({ "i", "n" }, "<C-p>", function() move(-1) end, popts)
  vim.keymap.set({ "i", "n" }, "<C-j>", function() move(1) end, popts)
  vim.keymap.set({ "i", "n" }, "<C-k>", function() move(-1) end, popts)
  vim.keymap.set({ "i", "n" }, "<C-d>", function() scroll_preview(1) end, popts)
  vim.keymap.set({ "i", "n" }, "<C-u>", function() scroll_preview(-1) end, popts)
  vim.keymap.set({ "i", "n" }, "<PageDown>", function() scroll_preview(1) end, popts)
  vim.keymap.set({ "i", "n" }, "<PageUp>", function() scroll_preview(-1) end, popts)
  vim.keymap.set({ "i", "n" }, "<CR>", function() confirm("open") end, popts)
  vim.keymap.set({ "i", "n" }, "<C-v>", function() confirm("vsplit") end, popts)
  vim.keymap.set({ "i", "n" }, "<C-s>", function() confirm("split") end, popts)
  vim.keymap.set({ "i", "n" }, "<C-x>", function() confirm("split") end, popts)
  vim.keymap.set({ "i", "n" }, "<C-t>", function() confirm("tab") end, popts)
  vim.keymap.set({ "i", "n" }, "<Esc>", function() close(true) end, popts)
  vim.keymap.set({ "i", "n" }, "<C-c>", function() close(true) end, popts)
  if type(opts.on_toggle_ignored) == "function" then
    vim.keymap.set({ "i", "n" }, "<M-i>", function() handle.toggle_ignored() end, popts)
  end
  vim.keymap.set("n", "j", function() move(1) end, popts)
  vim.keymap.set("n", "k", function() move(-1) end, popts)
  vim.keymap.set("n", "q", function() close(true) end, popts)
  vim.keymap.set({ "i", "n" }, "<LeftMouse>", function()
    local pos = vim.fn.getmousepos()
    if pos and pos.winid == list_win and pos.line >= 1 and pos.line <= #state.filtered then
      state.sel_idx = pos.line
      render_list(true)
      return
    end
    if pos and pos.winid == prompt_win and pos.column >= 1 then
      pcall(vim.api.nvim_win_set_cursor, prompt_win, { 1, math.max(0, pos.column - 1) })
    end
  end, popts)
  vim.keymap.set({ "i", "n" }, "<2-LeftMouse>", function()
    local pos = vim.fn.getmousepos()
    if pos and pos.winid == list_win and pos.line >= 1 and pos.line <= #state.filtered then
      state.sel_idx = pos.line
      confirm("open")
    end
  end, popts)
  vim.keymap.set({ "i", "n" }, "<ScrollWheelDown>", function()
    local pos = vim.fn.getmousepos()
    if pos and preview_win and pos.winid == preview_win then
      scroll_preview(1)
    else
      move(2)
    end
  end, popts)
  vim.keymap.set({ "i", "n" }, "<ScrollWheelUp>", function()
    local pos = vim.fn.getmousepos()
    if pos and preview_win and pos.winid == preview_win then
      scroll_preview(-1)
    else
      move(-2)
    end
  end, popts)

  -- List window keyboard + mouse support (clicking selects, double-click opens, wheel scrolls)
  local lopts = { buffer = list_buf, silent = true, nowait = true }
  vim.keymap.set("n", "j", function() move(1) end, lopts)
  vim.keymap.set("n", "k", function() move(-1) end, lopts)
  vim.keymap.set("n", "<Down>", function() move(1) end, lopts)
  vim.keymap.set("n", "<Up>", function() move(-1) end, lopts)
  vim.keymap.set("n", "<CR>", function() confirm("open") end, lopts)
  vim.keymap.set("n", "<C-v>", function() confirm("vsplit") end, lopts)
  vim.keymap.set("n", "<C-s>", function() confirm("split") end, lopts)
  vim.keymap.set("n", "<C-t>", function() confirm("tab") end, lopts)
  vim.keymap.set("n", "<Esc>", function() close(true) end, lopts)
  vim.keymap.set("n", "q", function() close(true) end, lopts)
  if type(opts.on_toggle_ignored) == "function" then
    vim.keymap.set("n", "<M-i>", function() handle.toggle_ignored() end, lopts)
  end
  vim.keymap.set("n", "i", function()
    if win_valid(prompt_win) then
      vim.api.nvim_set_current_win(prompt_win)
      if has_ui then
        pcall(vim.cmd, "startinsert!")
      end
    end
  end, lopts)
  vim.keymap.set({ "n", "i" }, "<LeftMouse>", function()
    local pos = vim.fn.getmousepos()
    if pos and pos.winid == list_win and pos.line >= 1 and pos.line <= #state.filtered then
      state.sel_idx = pos.line
      render_list(true)
      if win_valid(prompt_win) then
        vim.api.nvim_set_current_win(prompt_win)
      end
    end
  end, lopts)
  vim.keymap.set({ "n", "i" }, "<2-LeftMouse>", function()
    local pos = vim.fn.getmousepos()
    if pos and pos.winid == list_win and pos.line >= 1 and pos.line <= #state.filtered then
      state.sel_idx = pos.line
      confirm("open")
    end
  end, lopts)
  vim.keymap.set({ "n", "i" }, "<ScrollWheelDown>", function() move(2) end, lopts)
  vim.keymap.set({ "n", "i" }, "<ScrollWheelUp>", function() move(-2) end, lopts)

  if preview_buf then
    local pvopts = { buffer = preview_buf, silent = true, nowait = true }
    vim.keymap.set("n", "<Esc>", function() close(true) end, pvopts)
    vim.keymap.set("n", "q", function() close(true) end, pvopts)
    vim.keymap.set("n", "i", function()
      if win_valid(prompt_win) then
        vim.api.nvim_set_current_win(prompt_win)
        if has_ui then
          pcall(vim.cmd, "startinsert!")
        end
      end
    end, pvopts)
  end

  local group = vim.api.nvim_create_augroup("avim_picker_session", { clear = true })
  vim.api.nvim_create_autocmd({ "TextChangedI", "TextChanged" }, {
    group = group,
    buffer = prompt_buf,
    callback = function()
      if state.closed or not buf_valid(prompt_buf) then
        return
      end
      local lines = vim.api.nvim_buf_get_lines(prompt_buf, 0, -1, false)
      -- Keep prompt strictly single-line even if user pastes newlines
      local line = (lines[1] or ""):gsub("[\r\n]+", " ")
      if #lines > 1 then
        vim.api.nvim_buf_set_lines(prompt_buf, 0, -1, false, { line })
      end
      if line == state.query then
        return
      end
      state.query = line
      if type(opts.on_query) == "function" then
        stop_timer(state.query_timer)
        local uv = vim.uv or vim.loop
        if uv and type(uv.new_timer) == "function" and has_ui then
          local t = uv.new_timer()
          state.query_timer = t
          t:start(80, 0, vim.schedule_wrap(function()
            if state.query_timer == t then
              state.query_timer = nil
            end
            stop_timer(t)
            if not state.closed then
              opts.on_query(state.query, handle)
            end
          end))
        else
          opts.on_query(state.query, handle)
        end
      else
        refilter(false)
      end
    end,
  })

  vim.api.nvim_create_autocmd("WinClosed", {
    group = group,
    callback = function(ev)
      local closed_win = tonumber(ev.match)
      if closed_win == prompt_win or closed_win == list_win or (preview_win and closed_win == preview_win) then
        vim.schedule(function()
          close(true)
        end)
      end
    end,
  })

  vim.api.nvim_create_autocmd("VimResized", {
    group = group,
    callback = function()
      if state.closed then
        return
      end
      layout = compute_layout(opts)
      if win_valid(prompt_win) then
        pcall(vim.api.nvim_win_set_config, prompt_win, {
          relative = "editor",
          row = layout.prompt.row,
          col = layout.prompt.col,
          width = layout.prompt.width,
          height = layout.prompt.height,
        })
      end
      if win_valid(list_win) then
        pcall(vim.api.nvim_win_set_config, list_win, {
          relative = "editor",
          row = layout.list.row,
          col = layout.list.col,
          width = layout.list.width,
          height = layout.list.height,
        })
      end
      if layout.show_preview and win_valid(preview_win) then
        pcall(vim.api.nvim_win_set_config, preview_win, {
          relative = "editor",
          row = layout.preview.row,
          col = layout.preview.col,
          width = layout.preview.width,
          height = layout.preview.height,
        })
      end
      render_list(false)
    end,
  })

  active_session = handle
  refilter(true)

  if has_ui then
    pcall(vim.cmd, "startinsert!")
  end

  return handle
end

---Return the currently active picker session handle (if any).
---@return table|nil
function M.active()
  if active_session and active_session.is_active() then
    return active_session
  end
  return nil
end

return M

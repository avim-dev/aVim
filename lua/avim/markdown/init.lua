-- Native Markdown reading & navigation companion for `render-markdown.nvim`.
-- Visual rendering is owned by `MeanderingProgrammer/render-markdown.nvim` (styled by `loong.nvim`);
-- this thin module attaches reading ergonomics (wrap/linebreak/conceal) and Vim-native
-- buffer-local navigation (`]]`/`[[`, `gO`, `gx`) automatically without cluttering `<leader>`.

local icons = require("avim.ui.icons")
local keymaps = require("avim.core.keymaps")
local platform = require("avim.core.platform")

local M = {}

local wired = false
local render_enabled = true

local HEADING_ICONS_NERD = { "󰲡", "󰲣", "󰲥", "󰲧", "󰲩", "󰲫" }
local HEADING_ICONS_UNI = { "◉", "◆", "▸", "▪", "·", "·" }

local function is_markdown_buf(buf)
  if not (buf and vim.api.nvim_buf_is_valid(buf)) then
    return false
  end
  local ft = vim.bo[buf].filetype
  return ft == "markdown" or ft == "md" or ft == "mdx"
end

---Collect all Markdown headings in `buf` (ignoring fenced code blocks).
---@param buf? integer
---@return { lnum: integer, level: integer, text: string }[]
function M.headings(buf)
  buf = buf or vim.api.nvim_get_current_buf()
  if not vim.api.nvim_buf_is_valid(buf) then
    return {}
  end
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  local out = {}
  local in_code = false
  for i, line in ipairs(lines) do
    if line:match("^%s*[`~][`~][`~]+") then
      in_code = not in_code
    elseif not in_code then
      local hashes, title = line:match("^(#+)%s+(.+)$")
      if hashes and #hashes <= 6 and title then
        out[#out + 1] = { lnum = i, level = #hashes, text = vim.trim(title) }
      end
    end
  end
  return out
end

---Jump to the next (`delta = 1`) or previous (`delta = -1`) Markdown heading.
---@param delta integer
function M.jump_heading(delta)
  local list = M.headings(0)
  if #list == 0 then
    return
  end
  local cur = vim.api.nvim_win_get_cursor(0)[1]
  if delta > 0 then
    for _, h in ipairs(list) do
      if h.lnum > cur then
        pcall(vim.api.nvim_win_set_cursor, 0, { h.lnum, 0 })
        pcall(vim.cmd, "normal! zz")
        return
      end
    end
    pcall(vim.api.nvim_win_set_cursor, 0, { list[1].lnum, 0 })
  else
    for i = #list, 1, -1 do
      if list[i].lnum < cur then
        pcall(vim.api.nvim_win_set_cursor, 0, { list[i].lnum, 0 })
        pcall(vim.cmd, "normal! zz")
        return
      end
    end
    pcall(vim.api.nvim_win_set_cursor, 0, { list[#list].lnum, 0 })
  end
  pcall(vim.cmd, "normal! zz")
end

---Open a floating Markdown Outline / Table of Contents picker for the current buffer.
function M.outline()
  local buf = vim.api.nvim_get_current_buf()
  local list = M.headings(buf)
  if #list == 0 then
    vim.notify("aVim Markdown: no headings in current buffer", vim.log.levels.INFO)
    return
  end
  local bname = vim.api.nvim_buf_get_name(buf)
  local path = (bname ~= "" and vim.fn.filereadable(bname) == 1) and platform.normalize(bname) or nil
  local h_icons = icons.use_nerd() and HEADING_ICONS_NERD or HEADING_ICONS_UNI
  local items = {}
  for _, h in ipairs(list) do
    local indent = string.rep("  ", math.max(0, h.level - 1))
    items[#items + 1] = {
      kind = "heading",
      icon = h_icons[h.level] or "#",
      icon_hl = "RenderMarkdownH" .. tostring(h.level),
      label = indent .. h.text,
      detail = ("L%d"):format(h.lnum),
      text = ("%s%s  (L%d)"):format(indent, h.text, h.lnum),
      search = h.text,
      path = path,
      lnum = h.lnum,
    }
  end
  local ok_ui, picker_ui = pcall(require, "avim.picker.ui")
  if ok_ui and type(picker_ui.open) == "function" then
    picker_ui.open({
      title = "Markdown Outline",
      items = items,
      preview = path ~= nil,
      on_choose = function(item)
        if item and item.lnum then
          pcall(vim.api.nvim_win_set_cursor, 0, { item.lnum, 0 })
          pcall(vim.cmd, "normal! zz")
        end
      end,
    })
    return
  end
  vim.ui.select(items, {
    prompt = "Markdown Outline:",
    format_item = function(it) return it.text end,
  }, function(choice)
    if choice and choice.lnum then
      pcall(vim.api.nvim_win_set_cursor, 0, { choice.lnum, 0 })
      pcall(vim.cmd, "normal! zz")
    end
  end)
end

---Toggle a Markdown task checkbox on the current line (`- [ ]` <-> `- [x]`),
---or convert a plain bullet (`- item`) into a checkbox (`- [ ] item`).
function M.toggle_checkbox()
  local buf = vim.api.nvim_get_current_buf()
  if not vim.bo[buf].modifiable then
    return
  end
  local row = vim.api.nvim_win_get_cursor(0)[1]
  local line = vim.api.nvim_buf_get_lines(buf, row - 1, row, false)[1] or ""
  local updated = nil
  if line:match("^%s*[-*+]%s+%[%s%]") then
    updated = (line:gsub("^(%s*[-*+]%s+)%[%s%]", "%1[x]", 1))
  elseif line:match("^%s*[-*+]%s+%[[xX%-]%]") then
    updated = (line:gsub("^(%s*[-*+]%s+)%[[xX%-]%]", "%1[ ]", 1))
  elseif line:match("^%s*[-*+]%s+") then
    updated = (line:gsub("^(%s*[-*+]%s+)", "%1[ ] ", 1))
  end
  if updated and updated ~= line then
    vim.api.nvim_buf_set_lines(buf, row - 1, row, false, { updated })
  end
end

---Follow a Markdown link under cursor: opens relative local files inside aVim (with optional `#L12`),
---or opens external URLs via `vim.ui.open`.
function M.follow_link()
  local line = vim.api.nvim_get_current_line()
  local col1 = vim.api.nvim_win_get_cursor(0)[2] + 1

  local target = nil
  local pos = 1
  while pos <= #line do
    local s, e, url = line:find("%[[^%]]*%]%(([^)%s]+)%)", pos)
    if not s then
      break
    end
    if col1 >= s and col1 <= e then
      target = url
      break
    end
    pos = e + 1
  end
  if not target then
    target = vim.fn.expand("<cfile>")
  end
  if type(target) ~= "string" or target == "" then
    return
  end

  if target:match("^https?://") or target:match("^mailto:") then
    if type(vim.ui.open) == "function" then
      pcall(vim.ui.open, target)
    end
    return
  end

  local raw_path = target:gsub("^file:///", ""):gsub("^file://", "")
  local file_part, line_str = raw_path:match("^([^#]+)#L(%d+)")
  if not file_part then
    file_part = raw_path:match("^([^#]+)") or raw_path
  end
  local base_dir = vim.fn.expand("%:p:h")
  local is_abs = (file_part:match("^/") ~= nil) or (file_part:match("^%a:[/\\]") ~= nil)
  local candidate = is_abs and file_part or (base_dir .. "/" .. file_part)
  candidate = platform.normalize(vim.fn.fnamemodify(candidate, ":p"))

  if vim.fn.filereadable(candidate) == 1 then
    require("avim.core.fs").open_file(candidate)
    if line_str then
      pcall(vim.api.nvim_win_set_cursor, 0, { tonumber(line_str) or 1, 0 })
      pcall(vim.cmd, "normal! zz")
    end
  elseif type(vim.ui.open) == "function" then
    pcall(vim.ui.open, target)
  end
end

---Return whether `render-markdown.nvim` rendering is currently enabled.
---@return boolean
function M.is_enabled()
  local ok_st, st = pcall(require, "render-markdown.state")
  if ok_st and type(st) == "table" and type(st.enabled) == "boolean" then
    return st.enabled
  end
  return render_enabled
end

---Toggle `render-markdown.nvim` rendering cleanly.
---@return boolean
function M.toggle()
  local ok_rm, rm = pcall(require, "render-markdown")
  if ok_rm and type(rm) == "table" and type(rm.toggle) == "function" then
    rm.toggle()
    render_enabled = M.is_enabled()
  elseif vim.fn.exists(":RenderMarkdown") == 2 then
    pcall(vim.cmd, "RenderMarkdown toggle")
    render_enabled = M.is_enabled()
  else
    render_enabled = not render_enabled
    vim.notify("aVim: render-markdown.nvim is not installed yet (run :Lazy sync)", vim.log.levels.INFO)
  end
  return render_enabled
end

local function attach_markdown_buf(buf)
  if not is_markdown_buf(buf) or vim.b[buf].avim_markdown_attached then
    return
  end
  vim.b[buf].avim_markdown_attached = true

  for _, w in ipairs(vim.fn.win_findbuf(buf)) do
    if vim.api.nvim_win_is_valid(w) then
      pcall(vim.api.nvim_set_option_value, "wrap", true, { scope = "local", win = w })
      pcall(vim.api.nvim_set_option_value, "linebreak", true, { scope = "local", win = w })
      pcall(vim.api.nvim_set_option_value, "breakindent", true, { scope = "local", win = w })
      pcall(vim.api.nvim_set_option_value, "conceallevel", 2, { scope = "local", win = w })
      pcall(vim.api.nvim_set_option_value, "concealcursor", "nc", { scope = "local", win = w })
    end
  end

  local bopts = { buffer = buf, silent = true }
  keymaps.map_default("n", "]]", function() M.jump_heading(1) end, vim.tbl_extend("force", bopts, { desc = "Next Markdown heading" }))
  keymaps.map_default("n", "[[", function() M.jump_heading(-1) end, vim.tbl_extend("force", bopts, { desc = "Prev Markdown heading" }))
  keymaps.map_default("n", "gO", M.outline, vim.tbl_extend("force", bopts, { desc = "Markdown Outline" }))
  keymaps.map_default("n", "gx", M.follow_link, vim.tbl_extend("force", bopts, { desc = "Follow Markdown link" }))
end

function M.setup()
  vim.api.nvim_create_user_command("AVimMarkdownOutline", function()
    M.outline()
  end, { desc = "Open floating Markdown Outline / Table of Contents" })

  vim.api.nvim_create_user_command("AVimMarkdownToggle", function()
    M.toggle()
  end, { desc = "Toggle Markdown reading render (render-markdown.nvim)" })

  if not wired then
    wired = true
    local group = vim.api.nvim_create_augroup("avim_markdown", { clear = true })
    vim.api.nvim_create_autocmd("FileType", {
      group = group,
      pattern = { "markdown", "md", "mdx" },
      callback = function(ev)
        attach_markdown_buf(ev.buf)
      end,
      desc = "Attach reading ergonomics and navigation keymaps to Markdown buffers",
    })
    for _, b in ipairs(vim.api.nvim_list_bufs()) do
      if is_markdown_buf(b) then
        attach_markdown_buf(b)
      end
    end
  end
end

return M

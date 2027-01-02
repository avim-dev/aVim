-- Thin Markdown reading & navigation companion for `render-markdown.nvim`.
-- Visual rendering is owned by `MeanderingProgrammer/render-markdown.nvim` (styled by `loong.nvim`);
-- this module attaches reading ergonomics (wrap/linebreak/conceal) and Vim-native
-- buffer-local heading navigation (`]]`/`[[`, `gO`).

local icons = require("avim.ui.icons")
local keymaps = require("avim.core.keymaps")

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
  local h_icons = icons.use_nerd() and HEADING_ICONS_NERD or HEADING_ICONS_UNI
  local items = {}
  for _, h in ipairs(list) do
    local indent = string.rep("  ", math.max(0, h.level - 1))
    items[#items + 1] = {
      text = ("%s%s %s  (L%d)"):format(indent, h_icons[h.level] or "#", h.text, h.lnum),
      file = bname ~= "" and bname or nil,
      pos = { h.lnum, 0 },
      lnum = h.lnum,
      level = h.level,
      heading = h.text,
      indent = indent,
      icon = h_icons[h.level] or "#",
    }
  end
  local ok_s, snacks = pcall(require, "snacks")
  if ok_s and type(snacks) == "table" and type(snacks.picker) == "table" then
    snacks.picker({
      title = "Markdown Outline",
      items = items,
      format = function(item)
        return {
          { item.indent },
          { item.icon .. " ", "RenderMarkdownH" .. tostring(item.level) },
          { item.heading, "AVimLabel" },
          { ("  L%d"):format(item.lnum), "AVimMuted" },
        }
      end,
      confirm = function(picker, item)
        picker:close()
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

local function apply_markdown_wo(buf)
  if not is_markdown_buf(buf) then
    return
  end
  for _, w in ipairs(vim.fn.win_findbuf(buf)) do
    if vim.api.nvim_win_is_valid(w) then
      pcall(vim.api.nvim_set_option_value, "wrap", true, { scope = "local", win = w })
      pcall(vim.api.nvim_set_option_value, "linebreak", true, { scope = "local", win = w })
      pcall(vim.api.nvim_set_option_value, "breakindent", true, { scope = "local", win = w })
      pcall(vim.api.nvim_set_option_value, "conceallevel", 2, { scope = "local", win = w })
      pcall(vim.api.nvim_set_option_value, "concealcursor", "nc", { scope = "local", win = w })
    end
  end
end

local function attach_markdown_buf(buf)
  if not is_markdown_buf(buf) then
    return
  end
  apply_markdown_wo(buf)
  if vim.b[buf].avim_markdown_attached then
    return
  end
  vim.b[buf].avim_markdown_attached = true

  local bopts = { buffer = buf, silent = true }
  keymaps.map_default("n", "]]", function() M.jump_heading(1) end, vim.tbl_extend("force", bopts, { desc = "Next Markdown heading" }))
  keymaps.map_default("n", "[[", function() M.jump_heading(-1) end, vim.tbl_extend("force", bopts, { desc = "Prev Markdown heading" }))
  keymaps.map_default("n", "gO", M.outline, vim.tbl_extend("force", bopts, { desc = "Markdown Outline" }))
end

function M.setup()
  vim.api.nvim_create_user_command("AVimMarkdownOutline", function()
    M.outline()
  end, { desc = "Open floating Markdown Outline / Table of Contents" })

  vim.api.nvim_create_user_command("AVimMarkdownToggle", function()
    M.toggle()
  end, { desc = "Toggle Markdown reading render (render-markdown.nvim)" })

  local actions = require("avim.core.actions")
  actions.register_many({
    { group = "Editor & System", module = "markdown", key = ":AVimMarkdownOutline", label = "Open Markdown Outline (:AVimMarkdownOutline)", cmd = "AVimMarkdownOutline" },
    { group = "Settings", module = "markdown", key = ":AVimMarkdownToggle", label = "Toggle Markdown reading render (:AVimMarkdownToggle)", cmd = "AVimMarkdownToggle" },
  })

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
    vim.api.nvim_create_autocmd("BufWinEnter", {
      group = group,
      callback = function(ev)
        if is_markdown_buf(ev.buf) then
          attach_markdown_buf(ev.buf)
        end
      end,
      desc = "Re-apply Markdown reading window options when opened in new splits",
    })
    for _, b in ipairs(vim.api.nvim_list_bufs()) do
      if is_markdown_buf(b) then
        attach_markdown_buf(b)
      end
    end
  end
end

return M

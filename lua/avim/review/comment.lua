local agent = require("avim.agent")
local project = require("avim.core.project")

local M = {}

---Resolve a buffer's path relative to the active review/workspace root (preserving HEAD scratch metadata).
---@param bufnr integer
---@param root? string
---@return string relpath, boolean is_head
function M.resolve_buffer_relpath(bufnr, root)
  if not vim.api.nvim_buf_is_valid(bufnr) then
    return "[No Name]", false
  end
  if vim.b[bufnr].avim_review_relpath then
    return vim.b[bufnr].avim_review_relpath, vim.b[bufnr].avim_review_head == true
  end

  local full_path = vim.api.nvim_buf_get_name(bufnr)
  return project.relative_path(full_path, root), false
end

---Build a structured code-review prompt with relative path, line range, code, and optional comment.
---@param opts { path: string, start_line: integer, end_line: integer, lines: string[], comment?: string, is_head?: boolean }
---@return string
function M.format_review_payload(opts)
  local range = opts.start_line == opts.end_line
      and ("L" .. tostring(opts.start_line))
    or ("L" .. tostring(opts.start_line) .. "-L" .. tostring(opts.end_line))
  local qualifier = opts.is_head and " (HEAD snapshot)" or ""
  local header = ("Review comment on `%s:%s`%s"):format(opts.path, range, qualifier)
  local parts = { header }
  if opts.comment and opts.comment ~= "" then
    parts[#parts + 1] = "Comment: " .. opts.comment
  end
  if opts.lines and #opts.lines > 0 then
    parts[#parts + 1] = "```"
    for _, l in ipairs(opts.lines) do
      parts[#parts + 1] = l
    end
    parts[#parts + 1] = "```"
  end
  return table.concat(parts, "\n")
end

local function capture_selection(bufnr, opts)
  if opts.lines then
    return opts.line1 or 1, opts.line2 or (opts.line1 or 1), opts.lines
  end
  if opts.line1 and opts.line2 then
    local lines = vim.api.nvim_buf_get_lines(bufnr, opts.line1 - 1, opts.line2, false)
    return opts.line1, opts.line2, lines
  end

  local mode = vim.fn.mode()
  if mode == "v" or mode == "V" or mode == "\22" then
    local p1 = vim.fn.getpos("v")
    local p2 = vim.fn.getpos(".")
    local start_line = math.min(p1[2], p2[2])
    local end_line = math.max(p1[2], p2[2])
    local region = vim.fn.getregion(p1, p2, { type = mode })
    return start_line, end_line, region
  end

  local l = vim.api.nvim_win_get_cursor(0)[1]
  return l, l, vim.api.nvim_buf_get_lines(bufnr, l - 1, l, false)
end

---Prompt for an optional review comment (unless supplied or skipped) and invoke `deliver`.
---@param opts table
---@param prompt_text string
---@param deliver fun(comment: string): boolean|nil, string
---@return boolean|nil, "sent"|"pending"|"empty"|"cancelled"|"failed"
local function with_comment_prompt(opts, prompt_text, deliver)
  if opts.comment ~= nil then
    return deliver(opts.comment)
  end
  if opts.ask_comment == false then
    return deliver("")
  end

  local settled = false
  local res_ok, res_status = nil, "pending"
  vim.ui.input({ prompt = prompt_text }, function(input)
    settled = true
    if input == nil then
      res_ok, res_status = false, "cancelled"
      if opts.on_done then
        opts.on_done(false)
      end
      return
    end
    res_ok, res_status = deliver(input)
  end)
  if settled then
    return res_ok, res_status
  end
  return nil, "pending"
end

---Send current selection (or current line) with file path, line range, and optional comment to Agent.
---@param opts? { submit?: boolean, ask_comment?: boolean, comment?: string, line1?: integer, line2?: integer, lines?: string[], bufnr?: integer, target_bufnr?: integer, prompt_multi?: boolean, on_done?: fun(sent: boolean) }
---@param root? string
---@return boolean|nil, "sent"|"pending"|"empty"|"cancelled"|"failed"
function M.send_selection(opts, root)
  opts = opts or {}
  local bufnr = opts.bufnr or vim.api.nvim_get_current_buf()
  local rel_path, is_head = M.resolve_buffer_relpath(bufnr, root)
  local start_line, end_line, selected = capture_selection(bufnr, opts)

  return with_comment_prompt(opts, ("Review comment for %s (empty = paste draft): "):format(rel_path), function(comment)
    local payload = M.format_review_payload({
      path = rel_path,
      start_line = start_line,
      end_line = end_line,
      lines = selected,
      comment = comment,
      is_head = is_head,
    })
    local submit = opts.submit
    if submit == nil then
      submit = comment ~= nil and comment ~= ""
    end
    return agent.send(payload, {
      bufnr = opts.target_bufnr,
      submit = submit,
      prompt_multi = opts.prompt_multi,
      on_sent = function()
        vim.notify(("aVim review: sent %s:L%d-L%d to agent"):format(rel_path, start_line, end_line), vim.log.levels.INFO)
      end,
      on_done = opts.on_done,
    })
  end)
end

---Build a concise file-level review prompt for high-level architecture, structure, or style feedback.
---@param opts { path: string, old_path?: string, status?: string, added?: integer, deleted?: integer, binary?: boolean, comment?: string }
---@return string
function M.format_file_payload(opts)
  local display = opts.old_path and (opts.old_path .. " -> " .. opts.path) or opts.path
  local meta = { "file-level" }
  if opts.status and opts.status ~= "" then
    meta[#meta + 1] = opts.status
  end
  if opts.binary then
    meta[#meta + 1] = "binary"
  elseif opts.added ~= nil or opts.deleted ~= nil then
    local stat_parts = {}
    if (opts.added or 0) > 0 then
      stat_parts[#stat_parts + 1] = "+" .. tostring(opts.added)
    end
    if (opts.deleted or 0) > 0 then
      stat_parts[#stat_parts + 1] = "-" .. tostring(opts.deleted)
    end
    if #stat_parts > 0 then
      meta[#meta + 1] = table.concat(stat_parts, " ")
    end
  end
  local header = ("Review comment on `%s` (%s)"):format(display, table.concat(meta, ", "))
  if opts.comment and opts.comment ~= "" then
    return header .. "\nComment: " .. opts.comment
  end
  return header
end

---Send a file-level review comment (without requiring a specific code line) to the target Agent.
---@param opts? { path?: string, old_path?: string, status?: string, added?: integer, deleted?: integer, binary?: boolean, bufnr?: integer, comment?: string, ask_comment?: boolean, submit?: boolean, target_bufnr?: integer, prompt_multi?: boolean, on_done?: fun(sent: boolean) }
---@param root? string
---@return boolean|nil, "sent"|"pending"|"empty"|"cancelled"|"failed"
function M.send_file_comment(opts, root)
  opts = opts or {}
  local rel_path = opts.path
  if not rel_path or rel_path == "" then
    local bufnr = opts.bufnr or vim.api.nvim_get_current_buf()
    rel_path = M.resolve_buffer_relpath(bufnr, root)
  end
  if not rel_path or rel_path == "" or rel_path == "[No Name]" then
    vim.notify("aVim review: current buffer has no file path", vim.log.levels.WARN)
    if opts.on_done then
      opts.on_done(false)
    end
    return false, "empty"
  end

  return with_comment_prompt(opts, ("File comment for %s (empty = paste draft): "):format(rel_path), function(comment)
    local payload = M.format_file_payload({
      path = rel_path,
      old_path = opts.old_path,
      status = opts.status,
      added = opts.added,
      deleted = opts.deleted,
      binary = opts.binary,
      comment = comment,
    })
    local submit = opts.submit
    if submit == nil then
      submit = comment ~= nil and comment ~= ""
    end
    return agent.send(payload, {
      bufnr = opts.target_bufnr,
      submit = submit,
      prompt_multi = opts.prompt_multi,
      root = root,
      on_sent = function()
        vim.notify(("aVim review: sent file comment for %s to agent"):format(rel_path), vim.log.levels.INFO)
      end,
      on_done = opts.on_done,
    })
  end)
end

---Capture visual selection, exit visual mode cleanly, and prompt for a review comment.
---@param root_getter fun(): string|nil
function M.send_visual_with_prompt(root_getter)
  local bufnr = vim.api.nvim_get_current_buf()
  local mode = vim.fn.mode()
  local p1 = vim.fn.getpos("v")
  local p2 = vim.fn.getpos(".")
  local start_line = math.min(p1[2], p2[2])
  local end_line = math.max(p1[2], p2[2])
  local region = vim.fn.getregion(p1, p2, { type = mode })
  local esc = vim.api.nvim_replace_termcodes("<Esc>", true, false, true)
  vim.api.nvim_feedkeys(esc, "nx", false)
  M.send_selection({
    bufnr = bufnr,
    line1 = start_line,
    line2 = end_line,
    lines = region,
    ask_comment = true,
  }, root_getter and root_getter() or nil)
end

return M

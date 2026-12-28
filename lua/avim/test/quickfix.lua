-- Pure Quickfix output parser and Agent handoff formatter for aVim Test.

local M = {}

local function normalize_qf_path(root, raw_path)
  local p = vim.trim(raw_path):gsub('^"(.*)"$', "%1"):gsub("^'(.*)'$", "%1")
  if p:match("^/") or p:match("^%a:[\\/]") then
    return (p:gsub("\\", "/"))
  end
  return (root:gsub("\\", "/") .. "/" .. p:gsub("\\", "/"))
end

---Parse compiler / test runner output lines into Quickfix entries.
---Handles Windows drive paths with spaces, UTF-8/Chinese paths, Unix spaced paths, and Python tracebacks.
---@param root string
---@param lines string[]
---@return table[]
function M.parse_items(root, lines)
  local items = {}
  for _, line in ipairs(lines) do
    local file, lnum, col, msg

    -- 1. Python traceback: File "/path/with spaces/app.py", line 42, in func
    local py_file, py_line, py_rest = line:match('^%s*File%s+"([^"]+)",%s+line%s+(%d+)(.*)$')
    if py_file and py_line then
      file, lnum, col, msg = py_file, py_line, "1", vim.trim(py_rest or "")
    end

    -- 2. Non-greedy path (with extension OR known extensionless filename like Makefile/Dockerfile) followed by :line[:col]: message
    -- Validates candidate path contains no internal colon (outside Windows drive prefix like C:/) so embedded locations in messages never hijack parsing.
    if not file then
      local function clean_candidate_path(raw_p)
        if not raw_p then return nil end
        local p = raw_p:gsub("^Error:%s+", ""):gsub("^FAIL%s+", ""):gsub("^%s+", "")
        if p == "" then return nil end
        local without_drive = p:gsub("^%a:[/\\]", "")
        if without_drive:find(":", 1, true) then
          return nil
        end
        return p
      end

      local f, l, c, m = line:match("^%s*(.-%.[%w]+):(%d+):(%d+):?%s*(.*)$")
      f = clean_candidate_path(f)
      if not f then
        f, l, m = line:match("^%s*(.-%.[%w]+):(%d+):?%s*(.*)$")
        f = clean_candidate_path(f)
        c = "1"
      end
      if not f then
        local ef, el, ec, em = line:match("^%s*([%w%._/%-%\\]+):(%d+):(%d+):?%s*(.*)$")
        ef = clean_candidate_path(ef)
        if not ef then
          ef, el, em = line:match("^%s*([%w%._/%-%\\]+):(%d+):?%s*(.*)$")
          ef = clean_candidate_path(ef)
          ec = "1"
        end
        if ef and el then
          local base = vim.fs.basename(ef)
          local is_known = base == "Makefile" or base == "GNUmakefile" or base == "Dockerfile"
            or base == "Rakefile" or base == "Justfile" or base == "Vagrantfile"
            or ef:find("[/\\]") ~= nil
          if is_known then
            f, l, c, m = ef, el, ec, em
          end
        end
      end
      if f and l then
        file, lnum, col, msg = f, l, c, m
      end
    end

    if file and lnum then
      items[#items + 1] = {
        filename = normalize_qf_path(root, file),
        lnum = tonumber(lnum) or 1,
        col = tonumber(col) or 1,
        text = (msg and msg ~= "") and msg or line,
      }
    end
  end
  return items
end

---Format current Quickfix list items for Agent handoff.
---@param qflist? table[]
---@return string|nil
function M.format_payload(qflist)
  local list = qflist or vim.fn.getqflist()
  if not list or #list == 0 then
    return nil
  end
  local lines = { "Please inspect and fix the following Quickfix items:" }
  local limit = math.min(#list, 40)
  for i = 1, limit do
    local item = list[i]
    local fname = item.filename
    if (not fname or fname == "") and item.bufnr and item.bufnr > 0 and vim.api.nvim_buf_is_valid(item.bufnr) then
      fname = vim.api.nvim_buf_get_name(item.bufnr)
    end
    fname = (fname and fname ~= "") and vim.fn.fnamemodify(fname, ":~:.") or "[quickfix]"
    local lnum = item.lnum or 0
    local col = item.col or 0
    local text = vim.trim(tostring(item.text or ""))
    if lnum > 0 then
      lines[#lines + 1] = ("- %s:%d:%d %s"):format(fname, lnum, col, text)
    else
      lines[#lines + 1] = ("- %s %s"):format(fname, text)
    end
  end
  return table.concat(lines, "\n")
end

return M

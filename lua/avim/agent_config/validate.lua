-- Lightweight JSON / JSONC pre-write structural check for CLI Agent configs.

local M = {}

local UTF8_BOM = "\239\187\191"
M.UTF8_BOM = UTF8_BOM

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

---Validate JSON / JSONC buffer content (must be a non-empty valid JSON object `{ ... }`,
---tolerating UTF-8 BOM, `//` and `/* */` comments, and trailing commas).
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
  if type(decoded) ~= "table" or trimmed:sub(1, 1) ~= "{" or trimmed:sub(-1) ~= "}" then
    return false, "top-level JSON config must be an object ({ ... })"
  end
  return true, nil
end

return M

-- Interactive UAT checklist (`uat.md`) seeding, checkbox toggle, and Tester Agent split for aVim Test.

local fs = require("avim.core.fs")
local keymaps = require("avim.core.keymaps")
local project = require("avim.core.project")

local M = {}

local UAT_TEMPLATE = {
  "# UAT & Verification",
  "",
  "## Automated Tests",
  "",
  "- [ ] Run project test suite (`:AVimTest`)",
  "",
  "## Manual Acceptance Checklist",
  "",
  "- [ ] Core user flow works end-to-end",
  "- [ ] Edge cases and error handling verified",
  "",
  "## Notes",
  "",
  "- ",
}

---Toggle a Markdown checklist checkbox on the current line (`- [ ]` <-> `- [x]`, `1. [ ]` <-> `1. [x]`).
---@param bufnr? integer
---@param lnum? integer
---@return boolean
function M.toggle_checkbox(bufnr, lnum)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  lnum = lnum or vim.api.nvim_win_get_cursor(0)[1]
  local line = vim.api.nvim_buf_get_lines(bufnr, lnum - 1, lnum, false)[1]
  if not line then
    return false
  end
  local updated, count = line:gsub("^(%s*[-*]%s+)%[ %]", "%1[x]", 1)
  if count == 0 then
    updated, count = line:gsub("^(%s*[-*]%s+)%[[xX]%]", "%1[ ]", 1)
  end
  if count == 0 then
    updated, count = line:gsub("^(%s*%d+[.)]%s+)%[ %]", "%1[x]", 1)
  end
  if count == 0 then
    updated, count = line:gsub("^(%s*%d+[.)]%s+)%[[xX]%]", "%1[ ]", 1)
  end
  if count == 0 then
    return false
  end
  vim.api.nvim_buf_set_lines(bufnr, lnum - 1, lnum, false, { updated })
  return true
end

function M.wire_keymap(buf)
  keymaps.map_default("n", "<leader>tx", function()
    M.toggle_checkbox(buf)
  end, { buffer = buf, desc = "UAT: toggle checklist item" })
end

---Open project uat.md (seeded if new) and optionally split with Tester/Debug Agent.
---@param opts? { root?: string, with_agent?: boolean, profile?: string }
---@return integer bufnr
function M.open(opts)
  opts = opts or {}
  local path = project.file("uat", opts.root)
  local existed = vim.fn.filereadable(path) == 1
  local buf = fs.open_file(path)

  if not existed then
    local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
    if #lines == 1 and lines[1] == "" then
      vim.api.nvim_buf_set_lines(buf, 0, -1, false, UAT_TEMPLATE)
    end
  end

  M.wire_keymap(buf)

  if opts.with_agent ~= false then
    local ok, ab = pcall(require, "agent-buffer")
    if ok then
      ab.open_current_file({ profile = opts.profile })
    end
  end
  return buf
end

function M.setup_autocmds()
  local group = vim.api.nvim_create_augroup("avim_uat_checklist", { clear = true })
  vim.api.nvim_create_autocmd({ "BufReadPost", "BufNewFile" }, {
    group = group,
    pattern = "uat.md",
    callback = function(ev)
      M.wire_keymap(ev.buf)
    end,
    desc = "Bind <leader>tx checklist toggle automatically in any uat.md buffer",
  })
end

return M

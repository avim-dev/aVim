local agent = require("avim.agent")
local keymaps = require("avim.core.keymaps")
local platform = require("avim.core.platform")
local project = require("avim.core.project")

local M = {}

local lsp_enabled_flag = true

local SEVERITY_LABELS = {
  [vim.diagnostic.severity.ERROR] = "ERROR",
  [vim.diagnostic.severity.WARN] = "WARN",
  [vim.diagnostic.severity.INFO] = "INFO",
  [vim.diagnostic.severity.HINT] = "HINT",
}

-- Restrained built-in read-only LSP presets (enabled only when executable exists on PATH).
-- basedpyright and pyright are mutually exclusive (prefer basedpyright when both exist).
local BUILTIN_LSP_ORDER = { "lua_ls", "basedpyright", "pyright", "ts_ls", "gopls", "rust_analyzer", "clangd" }

local BUILTIN_LSP_SERVERS = {
  lua_ls = {
    cmd = { "lua-language-server" },
    filetypes = { "lua" },
    root_markers = { ".luarc.json", ".luarc.jsonc", ".stylua.toml", ".git" },
    settings = {
      Lua = {
        runtime = { version = "LuaJIT" },
        diagnostics = { globals = { "vim" } },
        telemetry = { enable = false },
      },
    },
  },
  basedpyright = {
    cmd = { "basedpyright-langserver", "--stdio" },
    filetypes = { "python" },
    root_markers = { "pyproject.toml", "setup.py", "requirements.txt", ".git" },
    exclusive_group = "python_pyright",
  },
  pyright = {
    cmd = { "pyright-langserver", "--stdio" },
    filetypes = { "python" },
    root_markers = { "pyproject.toml", "setup.py", "requirements.txt", ".git" },
    exclusive_group = "python_pyright",
  },
  ts_ls = {
    cmd = { "typescript-language-server", "--stdio" },
    filetypes = { "javascript", "javascriptreact", "typescript", "typescriptreact" },
    root_markers = { "tsconfig.json", "jsconfig.json", "package.json", ".git" },
  },
  gopls = {
    cmd = { "gopls" },
    filetypes = { "go", "gomod", "gowork" },
    root_markers = { "go.work", "go.mod", ".git" },
  },
  rust_analyzer = {
    cmd = { "rust-analyzer" },
    filetypes = { "rust" },
    root_markers = { "Cargo.toml", ".git" },
  },
  clangd = {
    cmd = { "clangd" },
    filetypes = { "c", "cpp", "objc", "objcpp" },
    root_markers = { "compile_commands.json", ".clangd", ".git" },
  },
}

local active_servers = {}

---Return canonical `{ name, bin }` list of built-in read-only LSP server executables (Single Source of Truth).
---@return { name: string, bin: string }[]
function M.builtin_lsp_binaries()
  local out = {}
  for _, name in ipairs(BUILTIN_LSP_ORDER) do
    local spec = BUILTIN_LSP_SERVERS[name]
    if spec and type(spec.cmd) == "table" and type(spec.cmd[1]) == "string" then
      out[#out + 1] = { name = name, bin = spec.cmd[1] }
    end
  end
  return out
end

---Return names of built-in read-only LSP servers enabled on this machine.
---@return string[]
function M.enabled_servers()
  return vim.deepcopy(active_servers)
end

local function setup_builtin_lsp(lsp_opts)
  active_servers = {}
  if lsp_opts == false then
    return
  end
  if type(vim.lsp.config) ~= "table" and type(vim.lsp.config) ~= "function" then
    return
  end
  if type(vim.lsp.enable) ~= "function" then
    return
  end

  local user_servers = (type(lsp_opts) == "table" and type(lsp_opts.servers) == "table") and lsp_opts.servers or {}
  local ordered = vim.deepcopy(BUILTIN_LSP_ORDER)
  for name in pairs(user_servers) do
    if not BUILTIN_LSP_SERVERS[name] then
      ordered[#ordered + 1] = name
    end
  end

  local claimed_groups = {}

  for _, name in ipairs(ordered) do
    local override = user_servers[name]
    if override == false then
      goto continue
    end
    local base = BUILTIN_LSP_SERVERS[name]
    local spec = base and vim.tbl_deep_extend("force", {}, base, type(override) == "table" and override or {}) or override
    if type(spec) ~= "table" or spec.enabled == false then
      goto continue
    end
    if spec.exclusive_group and claimed_groups[spec.exclusive_group] then
      goto continue
    end

    -- Respect existing user vim.lsp.config[name] without clobbering user fields
    local existing = vim.lsp.config[name]
    if type(existing) == "table" and existing.enabled == false then
      goto continue
    end

    local cmd = (type(existing) == "table" and existing.cmd) or spec.cmd
    if type(cmd) ~= "table" or type(cmd[1]) ~= "string" then
      goto continue
    end
    local exe = platform.resolve_executable(cmd[1])
    if not exe then
      goto continue
    end

    local resolved_cmd = vim.deepcopy(cmd)
    resolved_cmd[1] = exe
    local merged = vim.tbl_deep_extend("keep", type(existing) == "table" and vim.deepcopy(existing) or {}, {
      cmd = resolved_cmd,
      filetypes = spec.filetypes,
      root_markers = spec.root_markers,
      settings = spec.settings,
    })
    vim.lsp.config(name, merged)

    local ok_en, ret_en = pcall(vim.lsp.enable, name)
    local actually_enabled = ok_en and ret_en ~= false
    if actually_enabled and type(vim.lsp.is_enabled) == "function" then
      local ok_chk, is_en = pcall(vim.lsp.is_enabled, name)
      if ok_chk and is_en == false then
        actually_enabled = false
      end
    end
    if actually_enabled then
      active_servers[#active_servers + 1] = name
      if spec.exclusive_group then
        claimed_groups[spec.exclusive_group] = true
      end
    end

    ::continue::
  end
end

---Format diagnostics for a buffer (either current line or all buffer diagnostics).
---@param bufnr integer
---@param opts? { all?: boolean, lnum?: integer }
---@return string|nil
function M.format_diagnostics(bufnr, opts)
  opts = opts or {}
  local diags
  if opts.all then
    diags = vim.diagnostic.get(bufnr)
  else
    local lnum = opts.lnum or (vim.api.nvim_win_get_cursor(0)[1] - 1)
    diags = vim.diagnostic.get(bufnr, { lnum = lnum })
  end
  if not diags or #diags == 0 then
    return nil
  end

  local full_path = vim.api.nvim_buf_get_name(bufnr)
  local rel_path = project.relative_path(full_path)

  local lines = {
    ("Please fix the following diagnostic(s) in `%s`:"):format(rel_path),
  }
  for _, d in ipairs(diags) do
    local sev = SEVERITY_LABELS[d.severity] or "DIAG"
    local src = d.source and (" (" .. d.source .. ")") or ""
    local line_no = (d.lnum or 0) + 1
    local col_no = (d.col or 0) + 1
    local msg = tostring(d.message or ""):gsub("\r\n", "\n"):gsub("\n", " ")
    lines[#lines + 1] = ("- %s:%d:%d [%s]%s %s"):format(rel_path, line_no, col_no, sev, src, msg)
  end
  return table.concat(lines, "\n")
end

---Send diagnostics on the current line (or entire buffer when all=true) to the most recently focused Agent.
---@param opts? { all?: boolean, submit?: boolean, bufnr?: integer, target_bufnr?: integer, prompt_multi?: boolean, on_done?: fun(sent: boolean) }
---@return boolean|nil, string
function M.send_to_agent(opts)
  opts = opts or {}
  local bufnr = opts.bufnr or vim.api.nvim_get_current_buf()
  local payload = M.format_diagnostics(bufnr, { all = opts.all })
  if not payload then
    vim.notify(
      opts.all and "aVim: no diagnostics in current buffer" or "aVim: no diagnostics on current line",
      vim.log.levels.INFO
    )
    if opts.on_done then opts.on_done(false) end
    return false, "empty"
  end

  local submit = opts.submit ~= false
  return agent.send(payload, {
    bufnr = opts.target_bufnr,
    submit = submit,
    prompt_multi = opts.prompt_multi,
    on_sent = function()
      vim.notify("aVim: sent diagnostics to agent", vim.log.levels.INFO)
    end,
    on_done = opts.on_done,
  })
end

---Format current Quickfix list items for Agent handoff.
---@param qflist? table[]
---@return string|nil
function M.format_quickfix(qflist)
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

---Send current Quickfix items to the most recently focused running Agent.
---@param opts? { submit?: boolean, target_bufnr?: integer, prompt_multi?: boolean, on_done?: fun(sent: boolean) }
---@return boolean|nil, string
function M.send_quickfix(opts)
  opts = opts or {}
  local payload = M.format_quickfix()
  if not payload then
    vim.notify("aVim: Quickfix list is empty", vim.log.levels.INFO)
    if opts.on_done then opts.on_done(false) end
    return false, "empty"
  end
  return agent.send(payload, {
    bufnr = opts.target_bufnr,
    submit = opts.submit ~= false,
    prompt_multi = opts.prompt_multi,
    on_sent = function()
      vim.notify("aVim: sent Quickfix items to agent", vim.log.levels.INFO)
    end,
    on_done = opts.on_done,
  })
end

---Send the active nvim-dap breakpoint & stack frame context to the target Agent.
function M.send_dap_context()
  local ok_dap, dap = pcall(require, "dap")
  if not ok_dap then
    vim.notify("aVim debug: nvim-dap is not loaded", vim.log.levels.WARN)
    return
  end
  local session = dap.session()
  if not session then
    vim.notify("aVim debug: no active DAP session", vim.log.levels.INFO)
    return
  end
  local threads = session.threads or {}
  local frame = session.current_frame
  if not frame then
    for _, th in pairs(threads) do
      if th.frames and th.frames[1] then
        frame = th.frames[1]
        break
      end
    end
  end
  local parts = { "Active DAP breakpoint context:" }
  if frame then
    local src = frame.source and (frame.source.path or frame.source.name) or "[unknown]"
    parts[#parts + 1] = ("- Frame: %s at `%s:%s`"):format(tostring(frame.name), tostring(src), tostring(frame.line))
  end
  for _, th in pairs(threads) do
    if th.frames and #th.frames > 0 then
      parts[#parts + 1] = "Stack frames:"
      for i = 1, math.min(#th.frames, 12) do
        local f = th.frames[i]
        local src = f.source and (f.source.path or f.source.name) or "?"
        parts[#parts + 1] = ("  #%d %s (%s:%s)"):format(i, tostring(f.name), tostring(src), tostring(f.line))
      end
      break
    end
  end
  parts[#parts + 1] = "Please help diagnose the issue at this breakpoint."
  agent.send(table.concat(parts, "\n"), { submit = true })
end

---Open diagnostics list (fuzzy picker when enabled, native location list fallback otherwise).
function M.list_diagnostics()
  if require("avim.core.actions").mod_enabled("picker") then
    local ok_p, picker = pcall(require, "avim.picker")
    if ok_p and type(picker) == "table" and type(picker.diagnostics) == "function" then
      picker.diagnostics(0)
      return
    end
  end
  vim.diagnostic.setloclist()
end

---@param opts? { lsp?: boolean|table, diagnostic?: table }
function M.setup(opts)
  opts = opts or {}
  lsp_enabled_flag = opts.lsp ~= false

  -- Apply aVim diagnostic defaults on stock Neovim 0.13 (which defaults to virtual_text=false,
  -- severity_sort=false, float=true), while honoring explicit opts.diagnostic overrides (including `false`)
  -- and any non-default customization already set prior to setup().
  local cur_diag = vim.diagnostic.config() or {}
  local user_diag = type(opts.diagnostic) == "table" and opts.diagnostic or {}
  local merged_diag = vim.deepcopy(user_diag)

  if merged_diag.virtual_text == nil then
    if cur_diag.virtual_text == nil or cur_diag.virtual_text == false then
      merged_diag.virtual_text = { spacing = 2, prefix = "●" }
    end
  end
  if merged_diag.severity_sort == nil then
    if cur_diag.severity_sort == nil or cur_diag.severity_sort == false then
      merged_diag.severity_sort = true
    end
  end
  if merged_diag.float == nil then
    if cur_diag.float == nil or cur_diag.float == true then
      local fb = (vim.fn.exists("+winborder") == 1 and type(vim.o.winborder) == "string" and vim.o.winborder ~= "")
          and vim.o.winborder
        or "solid"
      merged_diag.float = { border = fb, source = "if_many" }
    end
  end
  if next(merged_diag) ~= nil then
    vim.diagnostic.config(merged_diag)
  end

  if #vim.api.nvim_list_uis() > 0 and vim.v.vim_did_enter == 0 then
    vim.api.nvim_create_autocmd("VimEnter", {
      once = true,
      callback = function()
        vim.schedule(function()
          setup_builtin_lsp(opts.lsp)
        end)
      end,
      desc = "Enable built-in read-only LSP servers asynchronously after startup paint",
    })
  else
    setup_builtin_lsp(opts.lsp)
  end

  local group = vim.api.nvim_create_augroup("avim_lsp_review", { clear = true })
  vim.api.nvim_create_autocmd("LspAttach", {
    group = group,
    callback = function(ev)
      keymaps.map_default("n", "gd", vim.lsp.buf.definition, { buffer = ev.buf, silent = true, desc = "LSP: go to definition" })
      keymaps.map_default("n", "gr", vim.lsp.buf.references, { buffer = ev.buf, silent = true, desc = "LSP: list references" })
      keymaps.map_default("n", "K", vim.lsp.buf.hover, { buffer = ev.buf, silent = true, desc = "LSP: hover docs" })
    end,
    desc = "Wire minimal read-only LSP navigation without clobbering user buffer or global maps",
  })

  local actions = require("avim.core.actions")
  actions.map("n", "<leader>dd", vim.diagnostic.open_float, { group = "Diagnostics", module = "diagnostics", desc = "Line diagnostic", label = "Show line diagnostic details" })
  actions.map("n", "<leader>dl", M.list_diagnostics, { group = "Diagnostics", module = "diagnostics", desc = "List diagnostics", label = "List buffer diagnostics" })
  actions.map("n", "<leader>da", "<cmd>AVimSendDiagnostics<cr>", { group = "Diagnostics", module = "diagnostics", desc = "Send line diag", label = "Send line diagnostics to Agent (:AVimSendDiagnostics)", cmd = "AVimSendDiagnostics" })
  actions.map("n", "<leader>df", "<cmd>AVimSendDiagnostics!<cr>", { group = "Diagnostics", module = "diagnostics", desc = "Send file diags", label = "Send file diagnostics to Agent (:AVimSendDiagnostics!)", cmd = "AVimSendDiagnostics!" })
  actions.map("n", "<leader>dq", "<cmd>AVimSendQuickfix<cr>", { group = "Diagnostics", module = "diagnostics", desc = "Send quickfix", label = "Send Quickfix items to Agent (:AVimSendQuickfix)", cmd = "AVimSendQuickfix" })
  actions.map("n", "]d", function()
    vim.diagnostic.jump({ count = 1 })
  end, { group = "Diagnostics", module = "diagnostics", desc = "Next diagnostic", label = "Jump to next diagnostic" })
  actions.map("n", "[d", function()
    vim.diagnostic.jump({ count = -1 })
  end, { group = "Diagnostics", module = "diagnostics", desc = "Previous diagnostic", label = "Jump to previous diagnostic" })

  local has_neotest = function() return actions.plugin_available("neotest", nil, "test") end
  local has_dap = function() return actions.plugin_available("dap", nil, "debug") end
  actions.register_many({
    { group = "Diagnostics", module = "diagnostics", key = "gd", label = "LSP go to definition", cmd = function() vim.lsp.buf.definition() end },
    { group = "Diagnostics", module = "diagnostics", key = "gr", label = "LSP list references", cmd = function() vim.lsp.buf.references() end },
    { group = "Diagnostics", module = "diagnostics", key = "K", label = "LSP hover documentation", cmd = function() vim.lsp.buf.hover() end },
    { group = "Diagnostics", key = "<leader>tn", label = "Neotest: run nearest test (extras.test)", cmd = function() require("neotest").run.run() end, when = has_neotest },
    { group = "Diagnostics", key = "<leader>tf", label = "Neotest: run current file (extras.test)", cmd = function() require("neotest").run.run(vim.fn.expand("%")) end, when = has_neotest },
    { group = "Diagnostics", key = "<leader>tS", label = "Neotest: toggle test tree summary (extras.test)", cmd = function() require("neotest").summary.toggle() end, when = has_neotest },
    { group = "Diagnostics", key = "<leader>to", label = "Neotest: show test output (extras.test)", cmd = function() require("neotest").output.open({ enter = true, auto_close = true }) end, when = has_neotest },
    { group = "Diagnostics", key = "<leader>db", label = "DAP: toggle breakpoint (extras.debug)", cmd = function() require("dap").toggle_breakpoint() end, when = has_dap },
    { group = "Diagnostics", key = "<leader>du", label = "DAP: toggle debug UI (extras.debug)", cmd = function() require("dapui").toggle() end, when = has_dap },
    { group = "Diagnostics", key = "<leader>dA", label = "DAP: send active stack frame to Agent (extras.debug)", cmd = M.send_dap_context, when = has_dap },
  })

  vim.api.nvim_create_user_command("AVimSendDiagnostics", function(cmd_opts)
    M.send_to_agent({ all = cmd_opts.bang, submit = true })
  end, { bang = true, desc = "Send line diagnostics (! = whole buffer) to active Agent" })

  vim.api.nvim_create_user_command("AVimSendQuickfix", function()
    M.send_quickfix()
  end, { desc = "Send Quickfix list items to active Agent" })
end

---Return whether built-in read-only LSP setup is enabled (false when configured with `{ lsp = false }`).
---@return boolean
function M.is_lsp_enabled()
  return lsp_enabled_flag
end

return M

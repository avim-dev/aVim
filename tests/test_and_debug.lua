-- Headless integration test for unified Diagnostics / Quickfix handoff and opt-in test/debug Extras.
-- Run: nvim --headless -u NONE -l aVim/tests/test_and_debug.lua

local function assert_eq(actual, expected, label)
  if actual ~= expected then
    error(("FAIL [%s]: expected %s, got %s"):format(label, vim.inspect(expected), vim.inspect(actual)))
  end
end

local function assert_true(cond, label)
  if not cond then
    error("FAIL [" .. label .. "]: expected truthy value")
  end
end

local script = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p"):gsub("\\", "/")
local avim_root = script:match("^(.*)/tests/test_and_debug%.lua$")
assert_true(avim_root ~= nil, "resolve aVim root")

local tmp_state = vim.fn.tempname()
local tmp_ap_state = vim.fn.tempname()
local tmp_proj = vim.fn.tempname()
vim.fn.mkdir(tmp_proj, "p")

vim.g.avim_state_dir = tmp_state
vim.g.agent_powers_state_dir = tmp_ap_state
vim.go.loadplugins = true
vim.g.avim_no_bootstrap = true
vim.opt.rtp:prepend(avim_root)

local ok_test, test_err = pcall(function()
  require("avim").setup()

  local diag_mod = require("avim.review.diagnostics")
  local actions = require("avim.core.actions")

  -- 1. Unified <leader>d Diagnostics surface with zero legacy <leader>t* or repro clutter
  assert_eq(vim.fn.exists(":AVimSendDiagnostics"), 2, ":AVimSendDiagnostics command registered")
  assert_eq(vim.fn.exists(":AVimSendQuickfix"), 2, ":AVimSendQuickfix command registered")
  for _, removed_cmd in ipairs({ ":AVimTest", ":AVimTestLast", ":AVimTestStop", ":AVimTestSend", ":AVimUAT", ":AVimDebugRun", ":AVimDebugStop", ":AVimDebugSend", ":AVimDebugLog" }) do
    assert_eq(vim.fn.exists(removed_cmd), 0, "removed command not registered: " .. removed_cmd)
  end

  local expected_descs = {
    ["<leader>dd"] = "Line diagnostic",
    ["<leader>dl"] = "List diagnostics",
    ["<leader>da"] = "Send line diag",
    ["<leader>df"] = "Send file diags",
    ["<leader>dq"] = "Send quickfix",
  }
  for lhs, desc in pairs(expected_descs) do
    local km = vim.fn.maparg(lhs, "n", false, true)
    assert_true(type(km) == "table" and (km.rhs ~= nil or km.callback ~= nil), "keymap bound: " .. lhs)
    assert_eq(km.desc, desc, "keymap desc for " .. lhs)
  end
  for _, removed_lhs in ipairs({ "<leader>tt", "<leader>tl", "<leader>ts", "<leader>tq", "<leader>tu", "<leader>dr", "<leader>ds" }) do
    assert_eq(vim.fn.maparg(removed_lhs, "n"), "", "removed keymap not bound: " .. removed_lhs)
  end
  local saw_q_group = false
  for _, grp in ipairs(actions.which_key_spec()) do
    assert_true(grp[1] ~= "<leader>t", "default which-key omits <leader>t Test group")
    if grp[1] == "<leader>d" then
      assert_eq(grp.group, "Diagnostics", "<leader>d group renamed to Diagnostics")
    elseif grp[1] == "<leader>q" then
      saw_q_group = true
      assert_eq(grp.group, "Quit", "<leader>q group is Quit")
    end
  end
  assert_true(saw_q_group, "which-key registers <leader>q Quit group")

  -- 1b. Two-key <leader>q* Quit group (no top-level <leader>h), Agent-first <leader><space>, and clean <leader>f*/<leader>s* shortcuts
  assert_eq(vim.fn.maparg("<leader>h", "n"), "", "top-level <leader>h removed in favor of <leader>qh")
  assert_eq(vim.fn.maparg("<leader>q", "n"), "", "bare <leader>q not bound directly (two-key chord prevents accidental quit)")
  assert_eq(vim.fn.maparg("<leader>fc", "n"), "", "<leader>fc not mapped (config search stays command-only)")
  assert_eq(vim.fn.maparg("<leader>/", "n"), "", "top-level <leader>/ removed in favor of <leader>sg")
  assert_eq(vim.fn.maparg("<leader>,", "n"), "", "top-level <leader>, removed in favor of <leader>fb")
  local extra_expected = {
    ["<leader>qq"] = "Quit",
    ["<leader>qh"] = "Home",
    ["<leader>qr"] = "Restore session",
    ["<leader>ql"] = "Last session",
    ["<leader>qd"] = "Don't save session",
    ["<leader><space>"] = "Running Agents",
    ["<leader>sg"] = "Grep",
    ["<leader>fb"] = "Buffers",
    ["<leader>ss"] = "Symbols",
    ["<leader>sR"] = "Resume",
  }
  for lhs, desc in pairs(extra_expected) do
    local km = vim.fn.maparg(lhs, "n", false, true)
    assert_true(type(km) == "table" and (km.rhs ~= nil or km.callback ~= nil), "keymap bound: " .. lhs)
    assert_eq(km.desc, desc, "keymap desc for " .. lhs)
  end
  assert_eq(vim.fn.exists(":AVimSymbols"), 2, ":AVimSymbols command registered")
  assert_eq(vim.fn.exists(":AVimResume"), 2, ":AVimResume command registered")
  assert_eq(vim.fn.exists(":AVimSessionRestore"), 2, ":AVimSessionRestore command registered")
  assert_eq(vim.fn.exists(":AVimSessionLast"), 2, ":AVimSessionLast command registered")
  assert_eq(vim.fn.exists(":AVimSessionStop"), 2, ":AVimSessionStop command registered")

  -- 1c. Buffer picker (<leader>fb) excludes Agent & terminal buffers while keeping real files
  local picker_mod = require("avim.picker")
  local real_f = tmp_proj .. "/picked_file.lua"
  vim.fn.writefile({ "return 1" }, real_f)
  local real_buf = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_buf_set_name(real_buf, real_f)
  local term_like_buf = vim.api.nvim_create_buf(true, false)
  vim.bo[term_like_buf].buftype = "nofile"
  local fake_ag_buf = vim.api.nvim_create_buf(true, false)
  local orig_is_ag = require("avim.agent").is_agent_buf
  require("avim.agent").is_agent_buf = function(b) return b == fake_ag_buf end
  assert_eq(picker_mod.is_file_buffer(real_buf), true, "buffer picker keeps normal listed file buffer")
  assert_eq(picker_mod.is_file_buffer(term_like_buf), false, "buffer picker excludes non-file buftype buffer")
  assert_eq(picker_mod.is_file_buffer(fake_ag_buf), false, "buffer picker excludes Agent buffer")
  local orig_snacks_b = package.loaded["snacks"]
  local seen_buf_filter = nil
  package.loaded["snacks"] = {
    picker = {
      buffers = function(bopts)
        seen_buf_filter = bopts and bopts.filter and bopts.filter.filter
      end,
    },
  }
  picker_mod.buffers()
  package.loaded["snacks"] = orig_snacks_b
  assert_eq(type(seen_buf_filter), "function", "snacks.picker.buffers receives file-only filter callback")
  assert_eq(seen_buf_filter({ buf = real_buf }), true, "snacks buffer filter accepts real file buffer")
  assert_eq(seen_buf_filter({ buf = fake_ag_buf }), false, "snacks buffer filter rejects Agent buffer")
  require("avim.agent").is_agent_buf = orig_is_ag
  pcall(vim.api.nvim_buf_delete, term_like_buf, { force = true })
  pcall(vim.api.nvim_buf_delete, fake_ag_buf, { force = true })

  -- 1d. Native lightweight session save / restore / last / stop (stored strictly in state dir)
  local session_mod = require("avim.core.session")
  session_mod._reset_for_test()
  local sess_a = tmp_proj .. "/session_a.lua"
  local sess_b = tmp_proj .. "/session_b.lua"
  vim.fn.writefile({ "local a = 1" }, sess_a)
  vim.fn.writefile({ "local b = 2" }, sess_b)
  vim.cmd("tabnew")
  vim.cmd("edit " .. vim.fn.fnameescape(sess_a))
  vim.cmd("vsplit " .. vim.fn.fnameescape(sess_b))
  local saved_ok, saved_path = session_mod.save({ root = tmp_proj })
  assert_eq(saved_ok, true, "session.save writes native vim session file")
  assert_true(type(saved_path) == "string" and vim.fn.filereadable(saved_path) == 1, "session file created in state dir")
  assert_eq(vim.fn.isdirectory(tmp_proj .. "/.avim"), 0, "session storage never pollutes project repo")
  local meta = session_mod.latest_meta()
  assert_true(meta ~= nil and meta.file == saved_path, "latest_meta points to most recently saved session")

  vim.cmd("only")
  vim.cmd("enew!")
  assert_eq(session_mod.restore({ root = tmp_proj, silent = true }), true, "session.restore restores project session")
  local restored_names = {}
  for _, w in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    restored_names[vim.fs.basename(vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(w)))] = true
  end
  assert_true(restored_names["session_a.lua"] and restored_names["session_b.lua"], "restored session reopens both split files")

  vim.cmd("only")
  vim.cmd("enew!")
  assert_eq(session_mod.restore({ last = true, silent = true }), true, "session.restore({ last = true }) restores latest session")

  session_mod.stop()
  assert_eq(session_mod.is_stopped(), true, "session.stop disables auto-save")
  assert_eq(session_mod.save({ root = tmp_proj }), false, "session.save respects stop() unless forced")
  session_mod._reset_for_test()
  pcall(vim.cmd, "only")
  pcall(vim.cmd, "enew!")
  pcall(vim.api.nvim_buf_delete, real_buf, { force = true })

  local gs_spec = require("avim.plugins.gitsigns")[1]
  local orig_gs = package.loaded["gitsigns"]
  local nav_calls = {}
  package.loaded["gitsigns"] = {
    toggle_current_line_blame = function() end,
    nav_hunk = function(dir) nav_calls[#nav_calls + 1] = dir end,
  }
  local gs_opts = gs_spec.opts(gs_spec, {})
  local gs_buf = vim.api.nvim_create_buf(false, true)
  gs_opts.on_attach(gs_buf)
  local gs_bmaps = {}
  for _, bm in ipairs(vim.api.nvim_buf_get_keymap(gs_buf, "n")) do
    gs_bmaps[bm.lhs] = bm
  end
  assert_true(gs_bmaps["]h"] ~= nil and gs_bmaps["[h"] ~= nil, "gitsigns on_attach binds buffer-local ]h and [h")
  gs_bmaps["]h"].callback()
  gs_bmaps["[h"].callback()
  assert_eq(nav_calls[1], "next", "]h navigates to next Git hunk")
  assert_eq(nav_calls[2], "prev", "[h navigates to previous Git hunk")
  vim.api.nvim_buf_delete(gs_buf, { force = true })
  package.loaded["gitsigns"] = orig_gs

  -- 2. Diagnostics & Quickfix handoff to focused Agent
  local ab = require("agent-buffer")
  local agent_mod = require("avim.agent")
  local orig_list, orig_send, orig_status = ab.list, ab.send, ab.status
  local target_buf = vim.api.nvim_create_buf(false, true)
  ab.status = function(b)
    if b == target_buf then
      return { bufnr = target_buf, profile = "claude", status = "running", running = true }
    end
    return orig_status(b)
  end
  ab.list = function()
    return { { bufnr = target_buf, profile = "claude", status = "running", started_at = 100 } }
  end
  local sent_messages = {}
  ab.send = function(text, opts)
    sent_messages[#sent_messages + 1] = { text = text, bufnr = opts and opts.bufnr, submit = opts and opts.submit }
    return true
  end
  agent_mod._reset_for_test()
  agent_mod.mark_focused(target_buf)

  vim.fn.setqflist({}, "r", { title = "Build", items = {} })
  assert_eq(diag_mod.format_quickfix(), nil, "empty Quickfix returns nil payload")
  assert_eq(diag_mod.send_quickfix(), false, "send_quickfix returns false when Quickfix is empty")

  local qf_file = tmp_proj .. "/src/app.lua"
  vim.fn.setqflist({}, "r", {
    title = "Build",
    items = {
      { filename = qf_file, lnum = 42, col = 7, text = "assertion failed: expected 1 got 2" },
    },
  })
  assert_eq(diag_mod.send_quickfix(), true, "send_quickfix succeeded")
  assert_eq(sent_messages[1].bufnr, target_buf, "Quickfix payload sent to focused agent")
  assert_true(sent_messages[1].text:find(":42:7", 1, true) ~= nil, "Quickfix payload includes file:line:col")
  assert_true(sent_messages[1].text:find("assertion failed", 1, true) ~= nil, "Quickfix payload includes message")

  -- 3. DAP stack context handoff helper in diagnostics module
  local orig_dap = package.loaded["dap"]
  package.loaded["dap"] = {
    session = function()
      return {
        current_frame = { name = "handle_req", line = 19, source = { path = "src/server.lua" } },
        threads = {
          [1] = {
            frames = {
              { name = "handle_req", line = 19, source = { path = "src/server.lua" } },
              { name = "dispatch", line = 88, source = { path = "src/router.lua" } },
            },
          },
        },
      }
    end,
  }
  diag_mod.send_dap_context()
  package.loaded["dap"] = orig_dap
  assert_eq(#sent_messages, 2, "send_dap_context delivered stack frame payload to Agent")
  assert_true(sent_messages[2].text:find("handle_req", 1, true) ~= nil and sent_messages[2].text:find("src/server.lua:19", 1, true) ~= nil, "DAP payload includes active frame")

  ab.list, ab.send, ab.status = orig_list, orig_send, orig_status
  agent_mod._reset_for_test()

  -- 4. Optional lazy Extras specs remain valid, strictly lazy-loaded, and respect explicit adapters = {}
  local ex_test = require("avim.extras.test")
  local ex_debug = require("avim.extras.debug")
  assert_eq(ex_test[1][1], "nvim-neotest/neotest", "neotest extra spec valid")
  assert_eq(ex_test[1].lazy, true, "neotest extra is lazy-loaded")
  local orig_np = package.loaded["neotest-python"]
  package.loaded["neotest-python"] = function() return { name = "py" } end
  local explicit_empty = ex_test[1].opts(ex_test[1], { adapters = {}, status = false, output = false })
  assert_eq(#explicit_empty.adapters, 0, "extras.test respects explicit empty adapters = {}")
  assert_eq(explicit_empty.status, false, "extras.test preserves explicit status = false")
  assert_eq(explicit_empty.output, false, "extras.test preserves explicit output = false")
  local auto_adapters = ex_test[1].opts(ex_test[1], {})
  assert_true(#auto_adapters.adapters >= 1, "extras.test auto-discovers installed adapters when opts.adapters is nil")
  package.loaded["neotest-python"] = orig_np
  assert_eq(ex_debug[1][1], "mfussenegger/nvim-dap", "nvim-dap extra spec valid")
  assert_eq(ex_debug[1].lazy, true, "nvim-dap extra is lazy-loaded")
end)

vim.fn.delete(tmp_state, "rf")
vim.fn.delete(tmp_ap_state, "rf")
vim.fn.delete(tmp_proj, "rf")

if not ok_test then
  error(test_err)
end

print("aVim diagnostics & extras integration test PASSED")

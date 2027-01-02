-- Headless integration test for Action Palette, Dashboard mouse actions, Review stage/revert, and Extras.
-- Run: nvim --headless -u NONE -l aVim/tests/ui_and_git.lua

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

local function git(dir, args)
  local cmd = { "git", "-C", dir, "-c", "core.quotepath=false" }
  for _, a in ipairs(args) do
    cmd[#cmd + 1] = a
  end
  local res = vim.system(cmd, { text = true }):wait()
  assert_eq(res.code, 0, "git " .. table.concat(args, " ") .. ": " .. (res.stderr or ""))
  return res.stdout or ""
end

local script = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p"):gsub("\\", "/")
local avim_root = script:match("^(.*)/tests/ui_and_git%.lua$")
assert_true(avim_root ~= nil, "resolve aVim root")

local tmp_state = vim.fn.tempname()
local tmp_ap_state = vim.fn.tempname()
local tmp_repo = vim.fn.tempname()
vim.fn.mkdir(tmp_repo, "p")

vim.g.avim_state_dir = tmp_state
vim.g.agent_powers_state_dir = tmp_ap_state
vim.go.loadplugins = true
vim.g.avim_no_bootstrap = true
vim.opt.rtp:prepend(avim_root)

local ok_test, test_err = pcall(function()
  require("avim").setup()

  -- 1. Floating Action Palette renders grouped actions & closes cleanly
  local help = require("avim.ui.help")
  local hbuf, hwin = help.open()
  assert_true(vim.api.nvim_buf_is_valid(hbuf), "help palette buffer valid")
  assert_true(vim.api.nvim_win_is_valid(hwin), "help palette floating window valid")
  assert_eq(vim.bo[hbuf].filetype, "avim-help", "help palette filetype")
  local htext = table.concat(vim.api.nvim_buf_get_lines(hbuf, 0, -1, false), "\n")
  for _, needle in ipairs({ "[Agent]", "[Workflow]", "[Review]", "[Diagnostics]", "[Settings]", ":AVimReviewStage", ":AVimReviewRevert", ":AVimReviewClose", ":AVimSendQuickfix", ":AVimCustomizeEdit", ":AVimCustomizeRestore!", "<leader>gs", "<leader>gu", "<leader>gx", "<leader>dd", "<leader>dl", "<leader>da", "<leader>df", "<leader>dq", "<leader>a␣", "<leader>la", "<leader>lw", "<leader>lc", "]d", "[d", "gd", "gr", "K" }) do
    assert_true(htext:find(needle, 1, true) ~= nil, "help palette contains " .. needle)
  end
  -- Every registered AVim* user command (except AVimHelp itself) is discoverable in aVim Menu
  local menu_cmds = {}
  for _, item in ipairs(help.actions()) do
    if type(item.cmd) == "string" then
      local base = item.cmd:match("^([%w_]+)")
      if base then
        menu_cmds[base] = true
      end
    end
  end
  for cname in pairs(vim.api.nvim_get_commands({})) do
    if cname:sub(1, 4) == "AVim" and cname ~= "AVimHelp" then
      assert_true(menu_cmds[cname] == true, "aVim Menu covers registered command :" .. cname)
    end
  end
  vim.api.nvim_win_close(hwin, true)

  -- 2. Dashboard includes help hint & double-click mapping (and leaves <Space> free for <leader>)
  local dbuf = require("avim.ui.dashboard").open()
  local dtext = table.concat(vim.api.nvim_buf_get_lines(dbuf, 0, -1, false), "\n")
  assert_true(dtext:find("? help", 1, true) ~= nil, "Dashboard shows ? help hint")
  assert_true(dtext:find("↵ select", 1, true) ~= nil, "Dashboard hints keyboard entry")
  local has_dbl = false
  for _, m in ipairs(vim.api.nvim_buf_get_keymap(dbuf, "n")) do
    if m.lhs == "<2-LeftMouse>" then
      has_dbl = true
    end
    assert_true(m.lhs ~= " " and m.lhs ~= "<Space>", "Dashboard leaves <Space> free for <leader>")
  end
  assert_true(has_dbl, "Dashboard binds <2-LeftMouse> for mouse-first discovery")

  -- 3. Review rename HEAD snapshot, stage_file, staged-new revert, untracked revert & clean-root clear
  git(tmp_repo, { "init" })
  git(tmp_repo, { "config", "user.email", "test@example.com" })
  git(tmp_repo, { "config", "user.name", "aVim Test" })
  vim.fn.writefile({ "v1" }, tmp_repo .. "/demo.txt")
  vim.fn.writefile({ "keep" }, tmp_repo .. "/other.txt")
  vim.fn.writefile({ "original before rename" }, tmp_repo .. "/before.lua")
  git(tmp_repo, { "add", "." })
  git(tmp_repo, { "commit", "-m", "init" })

  vim.fn.writefile({ "v2" }, tmp_repo .. "/demo.txt")
  vim.fn.writefile({ "dirty" }, tmp_repo .. "/other.txt")
  vim.fn.writefile({ "staged new" }, tmp_repo .. "/staged_new.txt")
  git(tmp_repo, { "add", "staged_new.txt" })
  vim.fn.writefile({ "untracked" }, tmp_repo .. "/untracked.txt")
  git(tmp_repo, { "mv", "before.lua", "after.lua" })
  vim.fn.writefile({ "original before rename", "added line" }, tmp_repo .. "/after.lua")

  local review = require("avim.review")
  local files = review.changed_files(tmp_repo)
  local ren = nil
  for _, f in ipairs(files) do
    if f.path == "after.lua" then
      ren = f
      break
    end
  end
  assert_true(ren ~= nil and ren.old_path == "before.lua", "rename preserves old_path for HEAD lookup")

  -- Open review on renamed file and verify HEAD pane is NOT blank, and closing Review leaves NO leaked ]h/[h
  assert_eq(review.open(tmp_repo), true, "review opened on repo with rename")
  local head_has_original = false
  local right_file_buf = nil
  for _, w in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    local b = vim.api.nvim_win_get_buf(w)
    if vim.b[b].avim_review_head then
      local txt = table.concat(vim.api.nvim_buf_get_lines(b, 0, -1, false), "\n")
      if txt:find("original before rename", 1, true) then
        head_has_original = true
      end
    elseif vim.bo[b].buftype == "" then
      right_file_buf = b
    end
  end
  assert_true(head_has_original, "HEAD pane loaded original content via old_path for renamed file")
  -- Refresh without args keeps explicit tmp_repo root; verify no leaked autoread augroups on close
  review.refresh()
  -- Verify changed_files_async matches sync changed_files
  local async_files = nil
  review.changed_files_async(tmp_repo, function(entries) async_files = entries end)
  assert_true(vim.wait(3000, function() return async_files ~= nil end, 20), "changed_files_async completed")
  assert_eq(#async_files, #files, "changed_files_async matches sync entry count")

  review.close()
  local leaked_au = vim.api.nvim_get_autocmds({ event = "FileChangedShellPost" })
  local review_au_count = 0
  for _, au in ipairs(leaked_au) do
    if type(au.group_name) == "string" and au.group_name:find("avim_review_autoread_", 1, true) == 1 then
      review_au_count = review_au_count + 1
    end
  end
  assert_eq(review_au_count, 0, "zero avim_review_autoread_* augroups remain after review.close()")

  if right_file_buf and vim.api.nvim_buf_is_valid(right_file_buf) then
    local leaked = false
    for _, m in ipairs(vim.api.nvim_buf_get_keymap(right_file_buf, "n")) do
      if m.lhs == "]h" or m.lhs == "[h" then
        leaked = true
      end
    end
    assert_eq(leaked, false, "closing Review does NOT leak ]h/[h onto real working-tree buffer")
  end

  assert_eq(review.stage_file("demo.txt", tmp_repo), true, "stage_file stages demo.txt")
  local staged = git(tmp_repo, { "diff", "--cached", "--name-only" })
  assert_true(staged:find("demo.txt", 1, true) ~= nil, "demo.txt is staged in git index")

  -- Revert tracked, staged-new, and untracked files
  assert_eq(review.revert_file("other.txt", tmp_repo, { force = true }), true, "revert_file reverts tracked other.txt")
  assert_eq(vim.fn.readfile(tmp_repo .. "/other.txt")[1], "keep", "other.txt restored to HEAD")

  assert_eq(review.revert_file("staged_new.txt", tmp_repo, { force = true }), true, "revert_file removes staged new file")
  assert_eq(vim.trim(git(tmp_repo, { "status", "--porcelain", "--", "staged_new.txt" })), "", "staged_new.txt completely clean in git status")

  assert_eq(review.revert_file("untracked.txt", tmp_repo, { force = true }), true, "revert_file deletes untracked file")
  assert_eq(vim.fn.filereadable(tmp_repo .. "/untracked.txt"), 0, "untracked.txt deleted")

  -- Revert a staged rename restores old_path, removes new_path, cleans stale buffer, and leaves git status clean
  assert_eq(review.revert_file(ren, tmp_repo, { force = true }), true, "revert_file reverts staged rename")
  assert_eq(vim.fn.filereadable(tmp_repo .. "/before.lua"), 1, "renamed old file before.lua restored")
  assert_eq(vim.fn.readfile(tmp_repo .. "/before.lua")[1], "original before rename", "before.lua original content restored")
  assert_eq(vim.fn.filereadable(tmp_repo .. "/after.lua"), 0, "renamed new file after.lua deleted")
  assert_eq(vim.fn.bufnr(tmp_repo .. "/after.lua"), -1, "stale buffer for deleted after.lua cleaned up (no E211)")
  assert_eq(vim.trim(git(tmp_repo, { "status", "--porcelain", "--", "before.lua", "after.lua" })), "", "rename paths completely clean in git status")

  -- Revert cancellation returns false (via unified dialogs.confirm card)
  local cancel_res = nil
  local ret = review.revert_file("demo.txt", tmp_repo, { on_done = function(ok) cancel_res = ok end })
  assert_eq(ret, false, "interactive revert does not falsely return true synchronously")
  assert_eq(vim.bo[vim.api.nvim_get_current_buf()].filetype, "avim-dialog", "revert_file opens unified avim-dialog card")
  vim.api.nvim_feedkeys("n", "x", false)
  assert_eq(cancel_res, false, "cancelled revert reports false")

  -- 3b. Native Hunk-level stage / unstage / revert on multi-hunk file & pure deletion hunk
  local base_lines = {}
  for i = 1, 12 do
    base_lines[i] = ("line_%02d = %d"):format(i, i)
  end
  vim.fn.writefile(base_lines, tmp_repo .. "/multi.lua")
  git(tmp_repo, { "add", "multi.lua" })
  git(tmp_repo, { "commit", "-m", "add multi.lua" })

  -- Edit hunk #1 (line 2) and hunk #2 (line 11), leaving lines 3..10 untouched
  local edited = vim.deepcopy(base_lines)
  edited[2] = "line_02 = 200 -- hunk 1"
  edited[11] = "line_11 = 1100 -- hunk 2"
  vim.fn.writefile(edited, tmp_repo .. "/multi.lua")

  local hunk_mod = require("avim.review.hunk")
  local hunks_before = hunk_mod.list_hunks(tmp_repo, "multi.lua", "unstaged")
  assert_eq(#hunks_before, 2, "two independent hunks detected in multi.lua")

  -- Stage ONLY hunk #1 (line 2)
  assert_eq(review.stage_hunk({ root = tmp_repo, path = "multi.lua", lnum = 2 }), true, "stage_hunk staged hunk #1")
  assert_eq(#hunk_mod.list_hunks(tmp_repo, "multi.lua", "staged"), 1, "exactly 1 hunk staged")
  assert_eq(#hunk_mod.list_hunks(tmp_repo, "multi.lua", "unstaged"), 1, "hunk #2 remains unstaged")

  -- Unstage hunk #1 (line 2) -> back to 0 staged, 2 unstaged
  assert_eq(review.unstage_hunk({ root = tmp_repo, path = "multi.lua", lnum = 2 }), true, "unstage_hunk unstaged hunk #1")
  assert_eq(#hunk_mod.list_hunks(tmp_repo, "multi.lua", "staged"), 0, "0 hunks staged after unstage")
  assert_eq(#hunk_mod.list_hunks(tmp_repo, "multi.lua", "unstaged"), 2, "both hunks remain in working tree")

  -- Revert ONLY hunk #2 (line 11) -> line 11 restored to original, hunk #1 preserved
  assert_eq(review.revert_hunk({ root = tmp_repo, path = "multi.lua", lnum = 11, force = true }), true, "revert_hunk reverted hunk #2")
  local after_rev2 = vim.fn.readfile(tmp_repo .. "/multi.lua")
  assert_eq(after_rev2[2], "line_02 = 200 -- hunk 1", "hunk #1 preserved after reverting hunk #2")
  assert_eq(after_rev2[11], "line_11 = 11", "hunk #2 restored to HEAD")

  -- Stage hunk #1 and then revert the staged hunk atomically from both index & worktree
  assert_eq(review.stage_hunk({ root = tmp_repo, path = "multi.lua", lnum = 2 }), true, "stage hunk #1 again")
  -- While hunk #1 is staged, adding an unstaged edit elsewhere in multi.lua blocks staged hunk revert to prevent line-shift mismatch
  local shifted = vim.deepcopy(base_lines)
  shifted[2] = "line_02 = 200 -- hunk 1"
  shifted[9] = "line_09 = 999 -- unstaged edit"
  vim.fn.writefile(shifted, tmp_repo .. "/multi.lua")
  assert_eq(review.revert_hunk({ root = tmp_repo, path = "multi.lua", lnum = 2, force = true }), false, "staged hunk revert refused when file has unstaged edits")
  assert_eq(review.revert_hunk({ root = tmp_repo, path = "multi.lua", lnum = 9, force = true }), true, "unstaged hunk at L9 reverted cleanly")
  assert_eq(review.revert_hunk({ root = tmp_repo, path = "multi.lua", lnum = 2, force = true }), true, "revert_hunk reverts staged hunk once worktree matches index")
  assert_eq(vim.trim(git(tmp_repo, { "status", "--porcelain", "--", "multi.lua" })), "", "multi.lua completely clean after reverting staged hunk")

  -- Pure deletion hunk (delete line 5) can be staged and reverted cleanly
  local del_lines = vim.deepcopy(base_lines)
  table.remove(del_lines, 5)
  vim.fn.writefile(del_lines, tmp_repo .. "/multi.lua")
  assert_eq(review.stage_hunk({ root = tmp_repo, path = "multi.lua", lnum = 5 }), true, "pure deletion hunk staged")
  assert_eq(review.revert_hunk({ root = tmp_repo, path = "multi.lua", lnum = 5, force = true }), true, "pure deletion hunk reverted")
  assert_eq(#vim.fn.readfile(tmp_repo .. "/multi.lua"), 12, "deleted line restored")

  -- Hunk operations work even when user git config enables diff.noprefix=true
  git(tmp_repo, { "config", "diff.noprefix", "true" })
  local np_lines = vim.deepcopy(base_lines)
  np_lines[3] = "line_03 = 300 -- noprefix"
  vim.fn.writefile(np_lines, tmp_repo .. "/multi.lua")
  assert_eq(review.stage_hunk({ root = tmp_repo, path = "multi.lua", lnum = 3 }), true, "stage_hunk succeeds with diff.noprefix=true")
  assert_eq(review.unstage_hunk({ root = tmp_repo, path = "multi.lua", lnum = 3 }), true, "unstage_hunk succeeds with diff.noprefix=true")
  assert_eq(review.revert_hunk({ root = tmp_repo, path = "multi.lua", lnum = 3, force = true }), true, "revert_hunk succeeds with diff.noprefix=true")
  git(tmp_repo, { "config", "--unset", "diff.noprefix" })

  -- CRLF file preserves exact CRLF line endings through hunk stage, unstage, and revert
  local crlf_path = tmp_repo .. "/crlf_file.lua"
  local uv = vim.uv or vim.loop
  local function write_raw(path, bytes)
    local fd = uv.fs_open(path, "w", 438)
    uv.fs_write(fd, bytes, 0)
    uv.fs_close(fd)
  end
  local function read_raw(path)
    local fd = uv.fs_open(path, "r", 438)
    local st = uv.fs_fstat(fd)
    local data = st and st.size > 0 and uv.fs_read(fd, st.size, 0) or ""
    uv.fs_close(fd)
    return data
  end
  write_raw(crlf_path, "a = 1\r\nb = 2\r\nc = 3\r\n")
  git(tmp_repo, { "add", "crlf_file.lua" })
  git(tmp_repo, { "commit", "-m", "add crlf_file" })
  write_raw(crlf_path, "a = 1\r\nb = 200\r\nc = 3\r\n")
  assert_eq(review.stage_hunk({ root = tmp_repo, path = "crlf_file.lua", lnum = 2 }), true, "CRLF stage_hunk succeeded")
  assert_eq(review.unstage_hunk({ root = tmp_repo, path = "crlf_file.lua", lnum = 2 }), true, "CRLF unstage_hunk succeeded")
  assert_eq(review.revert_hunk({ root = tmp_repo, path = "crlf_file.lua", lnum = 2, force = true }), true, "CRLF revert_hunk succeeded")
  assert_eq(read_raw(crlf_path), "a = 1\r\nb = 2\r\nc = 3\r\n", "CRLF bytes preserved verbatim after hunk revert")

  -- Multi-file diff parsing resets file headers cleanly on each `diff --git` boundary
  local multi_file_diff = table.concat({
    "diff --git a/alpha.lua b/alpha.lua",
    "--- a/alpha.lua",
    "+++ b/alpha.lua",
    "@@ -1 +1 @@",
    "-old_a",
    "+new_a",
    "diff --git a/beta.lua b/beta.lua",
    "--- a/beta.lua",
    "+++ b/beta.lua",
    "@@ -3 +3 @@",
    "-old_b",
    "+new_b",
  }, "\n") .. "\n"
  local mf_hunks = hunk_mod.parse_diff(multi_file_diff)
  assert_eq(#mf_hunks, 2, "multi-file diff parsed into 2 hunks")
  local p1 = hunk_mod.build_patch(mf_hunks[1])
  local p2 = hunk_mod.build_patch(mf_hunks[2])
  assert_true(p1:find("alpha.lua", 1, true) ~= nil and p1:find("beta.lua", 1, true) == nil, "hunk 1 patch contains only alpha.lua")
  assert_true(p2:find("beta.lua", 1, true) ~= nil and p2:find("alpha.lua", 1, true) == nil, "hunk 2 patch contains only beta.lua")

  -- Unsaved modified buffer warns explicitly during revert_file confirmation and refuses hunk operations safely
  local unsaved_buf = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_buf_set_name(unsaved_buf, tmp_repo .. "/multi.lua")
  vim.api.nvim_buf_set_lines(unsaved_buf, 0, -1, false, { "unsaved change" })
  vim.bo[unsaved_buf].modified = true
  review.revert_file("multi.lua", tmp_repo, {})
  local dlg_buf = vim.api.nvim_get_current_buf()
  assert_eq(vim.bo[dlg_buf].filetype, "avim-dialog", "unsaved revert_file uses unified avim-dialog card")
  local seen_revert_prompt = table.concat(vim.api.nvim_buf_get_lines(dlg_buf, 0, -1, false), "\n")
  vim.api.nvim_feedkeys("n", "x", false)
  assert_true(seen_revert_prompt:find("unsaved", 1, true) ~= nil, "revert_file confirmation explicitly warns about unsaved buffer edits")
  assert_eq(review.stage_hunk({ root = tmp_repo, bufnr = unsaved_buf, lnum = 1 }), false, "unsaved modified buffer rejected for hunk op")
  vim.api.nvim_buf_delete(unsaved_buf, { force = true })

  -- Untracked directory revert removes non-empty directory cleanly; untracked & binary hunk ops give clear reasons
  vim.fn.mkdir(tmp_repo .. "/untracked_dir/nested", "p")
  vim.fn.writefile({ "hello" }, tmp_repo .. "/untracked_dir/nested/a.txt")
  local u_ok, u_err = hunk_mod.stage_hunk(tmp_repo, "untracked_dir/nested/a.txt", 1)
  assert_eq(u_ok, false, "untracked file rejected by stage_hunk")
  assert_true(tostring(u_err):find("untracked", 1, true) ~= nil, "untracked stage_hunk reports clear untracked reason")
  assert_eq(review.revert_file({ path = "untracked_dir/", xy = "??", untracked = true }, tmp_repo, { force = true }), true, "revert_file deletes non-empty untracked directory")
  assert_eq(vim.fn.isdirectory(tmp_repo .. "/untracked_dir"), 0, "untracked directory removed from disk")

  local bin_hunks, bin_meta = hunk_mod.parse_diff("diff --git a/img.png b/img.png\nBinary files a/img.png and b/img.png differ\n")
  assert_eq(#bin_hunks, 0, "binary diff produces zero text hunks")
  assert_eq(bin_meta.binary, true, "binary diff sets meta.binary=true")
  local _, mode_meta = hunk_mod.parse_diff("diff --git a/run.sh b/run.sh\nold mode 100644\nnew mode 100755\n")
  assert_eq(mode_meta.mode_only, true, "mode-only diff sets meta.mode_only=true")

  -- Pure deletion hunk at line N must NOT hijack an adjacent addition/modification hunk starting at line N+1
  local adj_diff = table.concat({
    "diff --git a/adj.lua b/adj.lua",
    "--- a/adj.lua",
    "+++ b/adj.lua",
    "@@ -3,1 +2,0 @@",
    "-removed_line",
    "@@ -4,1 +3,1 @@",
    "-old_line_3",
    "+new_line_3",
  }, "\n") .. "\n"
  local adj_hunks = hunk_mod.parse_diff(adj_diff)
  local hit_hunk, hit_idx = hunk_mod.find_hunk_at_line(adj_hunks, 3)
  assert_eq(hit_idx, 2, "line 3 matches the covering edit hunk (idx 2) instead of adjacent pure-deletion hunk (idx 1)")
  assert_eq(hit_hunk.new_count, 1, "matched hunk is the non-deletion hunk")
  local _, del_idx = hunk_mod.find_hunk_at_line(adj_hunks, 2)
  assert_eq(del_idx, 1, "line 2 still matches the pure-deletion hunk when no non-deletion hunk covers it")

  -- Picker grep fallback handles spaces in root path and regex-like characters literally
  local spaced_dir = tmp_repo .. "/dir with spaces"
  vim.fn.mkdir(spaced_dir, "p")
  vim.fn.writefile({ "token a+b/c|d found here" }, spaced_dir .. "/note.txt")
  local orig_input = vim.ui.input
  local orig_snacks_g = package.loaded["snacks"]
  package.loaded["snacks"] = false
  vim.ui.input = function(_, cb) cb("a+b/c|d") end
  require("avim.picker").grep(spaced_dir)
  vim.ui.input = orig_input
  package.loaded["snacks"] = orig_snacks_g
  local grep_qf = vim.fn.getqflist()
  assert_true(#grep_qf >= 1, "picker.grep fallback finds special-char literal in spaced directory")
  pcall(vim.cmd, "cclose")
  -- When snacks.picker is available, grep_pattern delegates cleanly with --fixed-strings
  local seen_grep_opts = nil
  package.loaded["snacks"] = {
    picker = {
      grep = function(gopts)
        seen_grep_opts = gopts
      end,
    },
  }
  require("avim.picker").grep_pattern("a+b/c|d", spaced_dir)
  package.loaded["snacks"] = orig_snacks_g
  assert_true(seen_grep_opts ~= nil and seen_grep_opts.search == "a+b/c|d", "grep_pattern delegates to snacks.picker.grep")
  vim.fn.delete(spaced_dir, "rf")

  -- 4. Optional which-key Extra spec valid & lazy-loaded
  local wk_spec = require("avim.extras.which-key")
  assert_eq(wk_spec[1][1], "folke/which-key.nvim", "which-key extra spec valid")
  assert_eq(wk_spec[1].lazy, true, "which-key extra is lazy-loaded")

  -- 5. Classic Vim fallback vimrc, LICENSE & bilingual READMEs exist
  assert_eq(vim.fn.filereadable(avim_root .. "/vim/vimrc"), 1, "vim/vimrc exists")
  assert_eq(vim.fn.filereadable(avim_root .. "/LICENSE"), 1, "LICENSE exists")
  assert_eq(vim.fn.filereadable(avim_root .. "/README.md"), 1, "README.md exists")
  assert_eq(vim.fn.filereadable(avim_root .. "/README.zh-CN.md"), 1, "README.zh-CN.md exists")

  -- 6. Strict help module disabling hides aVim Menu row from Dashboard
  local avim = require("avim")
  avim._reset_for_test()
  avim.setup({ modules = { help = false } })
  assert_eq(avim.is_enabled("help"), false, "help module disabled")
  local dbuf2 = require("avim.ui.dashboard").open()
  local dtext2 = table.concat(vim.api.nvim_buf_get_lines(dbuf2, 0, -1, false), "\n")
  assert_true(dtext2:find("? help", 1, true) == nil, "disabled help hint hidden from Dashboard")

  -- 7. layout.toggle_agent matches monorepo subdirectory agents (is_subpath) and refuses to tear apart Diff Review tab
  local agent_mod = require("avim.agent")
  local ab_l = require("agent-buffer")
  local sub_cwd = tmp_repo .. "/packages/web"
  vim.fn.mkdir(sub_cwd, "p")
  local sub_buf = vim.api.nvim_create_buf(true, false)
  local other_buf = vim.api.nvim_create_buf(true, false)
  local orig_ab_list, orig_ab_status = ab_l.list, ab_l.status
  ab_l.status = function(b)
    if b == sub_buf then
      return { bufnr = sub_buf, profile = "claude", status = "running", running = true, cwd = sub_cwd }
    elseif b == other_buf then
      return { bufnr = other_buf, profile = "codex", status = "running", running = true, cwd = tmp_state }
    end
    return orig_ab_status(b)
  end
  ab_l.list = function()
    return {
      { bufnr = other_buf, profile = "codex", status = "running", cwd = tmp_state, started_at = 200 },
      { bufnr = sub_buf, profile = "claude", status = "running", cwd = sub_cwd, started_at = 100 },
    }
  end
  local orig_cwd_l = vim.fn.getcwd()
  vim.cmd.cd(vim.fn.fnameescape(tmp_repo))
  require("avim.workspace").invalidate_cache()
  vim.cmd("tabnew")
  local toggled_mode = agent_mod.toggle_agent()
  assert_eq(toggled_mode, "split", "toggle_agent opens split with preferred running agent")
  assert_eq(vim.api.nvim_get_current_buf(), sub_buf, "layout prefers agent running inside project subdirectory over newer unrelated agent")
  vim.cmd("tabclose!")
  vim.cmd.cd(vim.fn.fnameescape(orig_cwd_l))
  ab_l.list, ab_l.status = orig_ab_list, orig_ab_status
  vim.api.nvim_buf_delete(sub_buf, { force = true })
  vim.api.nvim_buf_delete(other_buf, { force = true })

  -- Zoom guard inside Diff Review tab preserves all 3 review panes
  vim.fn.writefile({ "line = 2" }, tmp_repo .. "/multi.lua")
  assert_eq(review.open(tmp_repo), true, "open Diff Review tab for zoom guard test")
  local wins_before_zoom = #vim.api.nvim_tabpage_list_wins(0)
  assert_eq(agent_mod.toggle_zoom_agent(), "split", "toggle_zoom_agent refuses to destroy Diff Review tab")
  assert_eq(#vim.api.nvim_tabpage_list_wins(0), wins_before_zoom, "Diff Review 3-pane layout stays intact after zoom attempt")
  review.close()

  -- 8. Multi-tab layout isolation & cycle_running reusing an exited agent window
  local layout_mod = require("avim.agent.layout")
  layout_mod.reset()
  local ab_mt = require("agent-buffer")
  local run_agent_buf = vim.api.nvim_create_buf(true, false)
  local exited_agent_buf = vim.api.nvim_create_buf(true, false)
  local tab1_code_buf = vim.api.nvim_create_buf(true, false)
  local tab2_code_buf = vim.api.nvim_create_buf(true, false)
  local orig_mt_list, orig_mt_status = ab_mt.list, ab_mt.status
  ab_mt.status = function(b)
    if b == run_agent_buf then
      return { bufnr = run_agent_buf, profile = "claude", status = "running", running = true, cwd = tmp_repo }
    elseif b == exited_agent_buf then
      return { bufnr = exited_agent_buf, profile = "codex", status = "exited", running = false, cwd = tmp_repo }
    end
    return orig_mt_status(b)
  end
  ab_mt.list = function()
    return {
      { bufnr = run_agent_buf, profile = "claude", status = "running", cwd = tmp_repo, started_at = 300 },
    }
  end

  vim.cmd("tabnew")
  local tab1 = vim.api.nvim_get_current_tabpage()
  vim.api.nvim_set_current_buf(tab1_code_buf)
  layout_mod.track_code_focus(vim.api.nvim_get_current_win(), tab1_code_buf)

  vim.cmd("tabnew")
  local tab2 = vim.api.nvim_get_current_tabpage()
  vim.api.nvim_set_current_buf(tab2_code_buf)
  assert_eq(agent_mod.toggle_agent(), "split", "Tab 2 opens agent split")
  assert_eq(agent_mod.toggle_agent(), "code_only", "Tab 2 hides agent split")
  assert_eq(vim.api.nvim_get_current_tabpage(), tab2, "hiding agent in Tab 2 must not jump back to Tab 1")
  assert_eq(vim.api.nvim_get_current_buf(), tab2_code_buf, "Tab 2 restores Tab 2 code buffer")

  -- Zoom in Tab 1 then Tab 2: each tab restores its own code buffer independently
  vim.api.nvim_set_current_tabpage(tab1)
  assert_eq(agent_mod.toggle_zoom_agent(), "agent_only", "Tab 1 zooms to agent")
  vim.api.nvim_set_current_tabpage(tab2)
  assert_eq(agent_mod.toggle_zoom_agent(), "agent_only", "Tab 2 zooms to agent")
  assert_eq(agent_mod.toggle_zoom_agent(), "split", "Tab 2 unzooms to split")
  assert_eq(vim.api.nvim_get_current_buf(), tab2_code_buf, "Tab 2 unzoom restores Tab 2 code buffer")
  vim.api.nvim_set_current_tabpage(tab1)
  assert_eq(agent_mod.toggle_zoom_agent(), "split", "Tab 1 unzooms to split")
  assert_eq(vim.api.nvim_get_current_buf(), tab1_code_buf, "Tab 1 unzoom restores Tab 1 code buffer")

  -- cycle_running reuses an existing window showing an exited agent instead of opening a duplicate split
  vim.api.nvim_set_current_tabpage(tab2)
  vim.cmd("only")
  vim.api.nvim_set_current_buf(tab2_code_buf)
  vim.cmd("botright vertical sbuffer " .. exited_agent_buf)
  local code_win_t2 = nil
  for _, w in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    if vim.api.nvim_win_get_buf(w) == tab2_code_buf then
      code_win_t2 = w
      break
    end
  end
  vim.api.nvim_set_current_win(code_win_t2)
  assert_eq(#vim.api.nvim_tabpage_list_wins(0), 2, "Tab 2 starts with 1 code window + 1 exited agent window")
  assert_eq(agent_mod.cycle_running(1), run_agent_buf, "cycle_running activates the running agent")
  assert_eq(#vim.api.nvim_tabpage_list_wins(0), 2, "cycle_running reuses exited agent window without extra split")

  vim.cmd("tabclose!")
  if vim.api.nvim_tabpage_is_valid(tab1) then
    vim.api.nvim_set_current_tabpage(tab1)
    vim.cmd("tabclose!")
  end
  ab_mt.list, ab_mt.status = orig_mt_list, orig_mt_status
  for _, b in ipairs({ run_agent_buf, exited_agent_buf, tab1_code_buf, tab2_code_buf }) do
    if vim.api.nvim_buf_is_valid(b) then
      pcall(vim.api.nvim_buf_delete, b, { force = true })
    end
  end

  -- Failed ab.open() during toggle_zoom_agent / toggle_agent MUST preserve existing code splits
  vim.cmd("tabnew")
  local split_a = vim.api.nvim_create_buf(true, false)
  local split_b = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_set_current_buf(split_a)
  vim.cmd("vsplit")
  vim.api.nvim_set_current_buf(split_b)
  local orig_fail_list, orig_fail_open = ab_mt.list, ab_mt.open
  ab_mt.list = function() return {} end
  ab_mt.open = function() return nil end
  assert_eq(agent_mod.toggle_zoom_agent(), "code_only", "failed zoom open returns code_only")
  assert_eq(#vim.api.nvim_tabpage_list_wins(0), 2, "failed zoom open preserves all existing code splits")
  assert_eq(agent_mod.toggle_agent(), "code_only", "failed toggle_agent open returns code_only")
  ab_mt.list, ab_mt.open = orig_fail_list, orig_fail_open
  vim.cmd("tabclose!")
  pcall(vim.api.nvim_buf_delete, split_a, { force = true })
  pcall(vim.api.nvim_buf_delete, split_b, { force = true })

  -- Sidebar classification covers snacks.explorer filetypes and agent_dock_actions skips them
  local board_mod = require("avim.ui.board")
  assert_eq(board_mod.is_explorer_ft("snacks_picker_list"), true, "snacks_picker_list is recognized as explorer")
  assert_eq(board_mod.is_explorer_ft("snacks_layout_box"), true, "snacks_layout_box is recognized as explorer")
  assert_eq(board_mod.is_sidebar_ft("snacks_picker_input"), true, "snacks_picker_input is recognized as sidebar")
  assert_eq(board_mod.is_sidebar_ft("lua"), false, "normal code filetype is not a sidebar")
  vim.cmd("tabnew")
  local exp_buf = vim.api.nvim_create_buf(false, true)
  vim.bo[exp_buf].filetype = "snacks_picker_list"
  local edit_buf = vim.api.nvim_create_buf(true, false)
  vim.bo[edit_buf].filetype = "lua"
  vim.api.nvim_set_current_buf(exp_buf)
  vim.cmd("vsplit")
  vim.api.nvim_set_current_buf(edit_buf)
  local edit_win = vim.api.nvim_get_current_win()
  local dock_actions = require("avim.ui.agent_dock_actions")
  assert_eq(dock_actions.find_content_win(), edit_win, "find_content_win skips snacks_picker_list sidebar and picks code window")
  vim.cmd("tabclose!")
  pcall(vim.api.nvim_buf_delete, exp_buf, { force = true })
  pcall(vim.api.nvim_buf_delete, edit_buf, { force = true })

  -- 9. Floating Running Agents Monitor (:AVimAgents / <leader><space>), symmetrical Agent Dock,
  --    Smart Jump (cross-tab / PaneGroup / hidden), per-instance kill, and cross-mode session isolation
  local dock_mod = require("avim.ui.agent_dock")
  local mon_mod = require("avim.ui.agent_monitor")
  local pg_mod = require("avim.ui.pane_group")
  local stl_mod = require("avim.ui.statusline")
  local orig_live_list, orig_live_status, orig_live_kill = ab_mt.list, ab_mt.status, ab_mt.kill

  -- 9a. Symmetrical Agent Dock (INSTALLED + ACTIONS only) & Running Monitor empty state
  ab_mt.list = function() return {} end
  ab_mt.status = function(b) return orig_live_status(b) end
  vim.cmd("tabnew")
  local dock_tab = vim.api.nvim_get_current_tabpage()
  local dwin0, dbuf0 = dock_mod.open({ side = "left", focus = true })
  local dtxt0 = table.concat(vim.api.nvim_buf_get_lines(dbuf0, 0, -1, false), "\n")
  assert_true(dtxt0:find("INSTALLED", 1, true) ~= nil and dtxt0:find("ACTIONS", 1, true) ~= nil, "Agent Dock renders symmetrical INSTALLED + ACTIONS")
  assert_true(dtxt0:find("RUNNING", 1, true) == nil, "Agent Dock delegates live RUNNING monitoring to floating :AVimAgents")
  dock_mod.close()

  local mwin0, mbuf0 = mon_mod.open()
  assert_true(vim.api.nvim_win_is_valid(mwin0) and vim.api.nvim_buf_is_valid(mbuf0), ":AVimAgents opens centered float")
  assert_eq(vim.bo[mbuf0].filetype, mon_mod.FILETYPE, "monitor buffer has avim-agent-monitor filetype")
  local mtxt0 = table.concat(vim.api.nvim_buf_get_lines(mbuf0, 0, -1, false), "\n")
  assert_true(mtxt0:find("No running agents", 1, true) ~= nil, "Running Monitor shows helpful empty hint when 0 running")
  mon_mod.close()

  -- 9b. Live multi-tab instances: workflow Main (busy), folded PaneGroup Helper (in_dialog),
  --     background Guard Watcher (idle), and hidden Coding split agent
  local live_main = vim.api.nvim_create_buf(true, false)
  local live_helper = vim.api.nvim_create_buf(false, false)
  local live_guard = vim.api.nvim_create_buf(false, false)
  local live_bg = vim.api.nvim_create_buf(true, false)
  vim.b[live_main].avim_workflow = "sdd"
  vim.b[live_main].avim_agent_role = "main"
  vim.b[live_helper].avim_workflow = "sdd"
  vim.b[live_helper].avim_agent_role = "helper"
  vim.b[live_guard].avim_agent_role = "watcher"

  local live_meta = {
    [live_main] = { bufnr = live_main, profile = "claude", status = "running", running = true, busy = true, in_dialog = false, cwd = tmp_repo, started_at = 100 },
    [live_helper] = { bufnr = live_helper, profile = "codex", status = "running", running = true, busy = false, in_dialog = true, cwd = tmp_repo, started_at = 200 },
    [live_guard] = { bufnr = live_guard, profile = "pi", status = "running", running = true, busy = false, in_dialog = false, cwd = tmp_repo, started_at = 300 },
    [live_bg] = { bufnr = live_bg, profile = "claude", status = "running", running = true, busy = false, in_dialog = false, cwd = tmp_repo, started_at = 400 },
  }
  ab_mt.status = function(b)
    return live_meta[b] or orig_live_status(b)
  end
  ab_mt.list = function()
    local out = {}
    for _, m in pairs(live_meta) do
      if vim.api.nvim_buf_is_valid(m.bufnr) then
        out[#out + 1] = m
      end
    end
    return out
  end
  local killed_bufs = {}
  ab_mt.kill = function(kopts)
    local tb = type(kopts) == "table" and kopts.bufnr or kopts
    killed_bufs[#killed_bufs + 1] = tb
    live_meta[tb] = nil
    return true
  end

  -- Mount live_main + folded live_helper in a PaneGroup inside a second tab
  vim.cmd("tabnew")
  local wf_tab = vim.api.nvim_get_current_tabpage()
  local wf_win = vim.api.nvim_get_current_win()
  vim.api.nvim_win_set_buf(wf_win, live_main)
  pg_mod.attach_agent_group(wf_win, live_main, {
    root = tmp_repo,
    label = "Main · claude",
    title = "SDD",
    companion_bufs = { live_helper },
  })
  local pg_hit = pg_mod.find_buf(live_helper)
  assert_true(pg_hit ~= nil and pg_hit.win == wf_win and pg_hit.tab == wf_tab, "pane_group.find_buf locates folded companion across tabs")

  -- Return to dock_tab, open floating Running Agents Monitor, verify 3 foreground instances render with 1-3 hotkeys
  -- (background Watchers stay invisible in the foreground list)
  vim.api.nvim_set_current_tabpage(dock_tab)
  local dwin1 = dock_mod.open({ side = "left", focus = false })
  local mwin1, mbuf1 = mon_mod.open()
  local mtxt1 = table.concat(vim.api.nvim_buf_get_lines(mbuf1, 0, -1, false), "\n")
  local mcfg1 = vim.api.nvim_win_get_config(mwin1)
  local mtitle1 = type(mcfg1.title) == "table" and mcfg1.title[1][1] or tostring(mcfg1.title or "")
  assert_true(mtitle1:find("1 needs input", 1, true) ~= nil, "Running Monitor title surfaces dialog count")
  assert_true(mtxt1:find("[1]", 1, true) ~= nil and mtxt1:find("[3]", 1, true) ~= nil and mtxt1:find("[4]", 1, true) == nil,
    "Running Monitor assigns 1-3 hotkeys to foreground agents only")
  assert_true(mtxt1:find("Main · claude", 1, true) ~= nil, "Running Monitor lists workflow Main instance")
  assert_true(mtxt1:find("Helper · codex", 1, true) ~= nil, "Running Monitor lists folded PaneGroup Helper instance")
  assert_true(mtxt1:find("Watcher · pi", 1, true) == nil, "Background dialog Watcher stays hidden from foreground Running Monitor list")
  assert_true(mtxt1:find("w watch", 1, true) ~= nil, "Running Monitor footer advertises per-agent w watch")
  assert_true(mtxt1:find("needs input", 1, true) ~= nil, "Dialog-blocked Helper marked needs input")
  assert_true(mtxt1:find("zZ", 1, true) ~= nil, "Calm agents render fixed-column zZ status so columns never shift")
  assert_true(mtxt1:find("<CR>", 1, true) == nil and mtxt1:find("<space>", 1, true) == nil, "Running Monitor renders crisp key symbols instead of raw Vim angle-bracket notation")
  assert_true(mtxt1:find("#" .. tostring(live_bg), 1, true) == nil, "Running Monitor omits raw Neovim buffer numbers")
  assert_eq(require("avim.ui.winbar").buffer_label(mbuf1), "Running Agents", "statusline shows Running Agents instead of [No Name] on monitor float")

  -- Statusline is display-only (no click handler) and surfaces dialog wait count in amber
  vim.api.nvim_exec_autocmds("User", { pattern = "AgentBufferActivity" })
  local stl_live = stl_mod.render()
  assert_eq(_G._avim_statusline_agents_click, nil, "statusline Agents click handler removed")
  assert_true(stl_live:find("_avim_statusline_agents_click", 1, true) == nil, "statusline emits pure display text without click wrapper")
  assert_true(stl_live:find("1 wait", 1, true) ~= nil, "statusline surfaces pending dialog count")
  assert_true(stl_live:find("AVimStatusWarnBar", 1, true) ~= nil, "statusline uses warning highlight when dialog pending")

  -- Smart Jump #1 (pressing '2' inside Running Monitor): closes float, switches to wf_tab, selects Helper pill
  vim.api.nvim_feedkeys("2", "x", false)
  assert_eq(vim.api.nvim_win_is_valid(mwin1), false, "Running Monitor float closes on instant jump")
  assert_eq(vim.api.nvim_get_current_tabpage(), wf_tab, "Smart Jump switched to PaneGroup tab")
  assert_eq(vim.api.nvim_get_current_win(), wf_win, "Smart Jump focused PaneGroup host window")
  assert_eq(vim.api.nvim_get_current_buf(), live_helper, "Smart Jump selected Helper pill inside PaneGroup")

  -- Clicking an already-running INSTALLED row from a transient right-side dock closes the dock
  -- and focuses the existing window without duplicating the buffer
  vim.api.nvim_set_current_tabpage(wf_tab)
  local r_dock_win = dock_mod.open({ side = "right", focus = true })
  local wins_with_rdock = #vim.api.nvim_tabpage_list_wins(wf_tab)
  assert_true(wins_with_rdock >= 2, "transient right dock opened beside workflow window")
  local inst_claude = nil
  for _, ie in ipairs(dock_mod.scan().installed) do
    if ie.id == "claude" then
      inst_claude = ie
      break
    end
  end
  if inst_claude then
    inst_claude.running = true
    inst_claude.running_bufnr = live_main
    dock_mod.launch(inst_claude, { win = r_dock_win, mode = "inplace" })
    assert_eq(vim.api.nvim_win_is_valid(r_dock_win), false, "transient right dock closed before jumping")
    assert_eq(vim.api.nvim_get_current_buf(), live_main, "clicking running INSTALLED row jumps to existing window")
    assert_eq(#vim.api.nvim_tabpage_list_wins(wf_tab), wins_with_rdock - 1, "no duplicate split created")
  end

  -- Smart Jump #2: hidden background buffer -> enters Agent Mode with left-pinned dock and focuses buffer
  vim.api.nvim_set_current_tabpage(dock_tab)
  assert_eq(agent_mod.jump_to(live_bg), true, "Smart Jump restores hidden Agent buffer in Agent Mode")
  local jump2_tab = vim.api.nvim_get_current_tabpage()
  assert_eq(vim.t[jump2_tab].avim_mode, "agent", "Smart Jump enters Agent Mode for hidden Agent")
  assert_eq(vim.api.nvim_get_current_buf(), live_bg, "hidden buffer became current")
  assert_true(dock_mod.find_win() ~= nil, "left-pinned Agent Dock present in restored Agent Mode")

  -- Smart Jump #3: hidden Code-origin agent restores Coding layout with its original horizontal split direction
  local orig_code_buf = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_buf_set_lines(orig_code_buf, 0, -1, false, { "local x = 1" })
  vim.b[live_bg].avim_origin_mode = "code"
  vim.b[live_bg].avim_origin_code_buf = orig_code_buf
  vim.b[live_bg].avim_origin_split = "horizontal"
  vim.cmd("tabnew")
  local restore_tab = vim.api.nvim_get_current_tabpage()
  vim.api.nvim_set_current_tabpage(jump2_tab)
  local hide_buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_win_set_buf(0, hide_buf) -- genuinely hide live_bg from jump2_tab
  vim.api.nvim_set_current_tabpage(restore_tab)
  assert_eq(agent_mod.locate(live_bg).location, "hidden", "live_bg is hidden before restore test")
  assert_eq(agent_mod.jump_to(live_bg), true, "Smart Jump restores hidden code-origin agent")
  assert_eq(vim.t[vim.api.nvim_get_current_tabpage()].avim_mode, "code", "restored tab entered Coding layout")
  assert_eq(vim.api.nvim_get_current_buf(), live_bg, "restored Coding layout focused the Agent split")
  local code_win_r, agent_win_r = nil, nil
  for _, w in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    if vim.api.nvim_win_get_buf(w) == orig_code_buf then
      code_win_r = w
    elseif vim.api.nvim_win_get_buf(w) == live_bg then
      agent_win_r = w
    end
  end
  assert_true(code_win_r ~= nil and agent_win_r ~= nil, "restored Coding layout paired the Agent with its original code buffer")
  assert_true(vim.api.nvim_win_get_position(agent_win_r)[1] > vim.api.nvim_win_get_position(code_win_r)[1], "horizontal split restored below original code buffer")

  -- Smart Jump #4: multi-pane Coding tree [File | (pi top-right / claude bottom-right)] restores verbatim after mode switch
  do
    local modes_mod = require("avim.ui.modes")
    local pi_top = vim.api.nvim_create_buf(true, false)
    live_meta[pi_top] = {
      bufnr = pi_top,
      profile = "pi",
      status = "running",
      running = true,
      cwd = tmp_repo,
      started_at = 450,
    }
    vim.b[pi_top].avim_origin_mode = "code"
    vim.b[pi_top].avim_origin_code_buf = orig_code_buf

    -- Build exact 3-pane layout in current Coding tab: [orig_code_buf | (pi_top / live_bg)]
    vim.api.nvim_set_current_win(code_win_r)
    pcall(vim.api.nvim_win_close, agent_win_r, true)
    vim.cmd("rightbelow vertical sbuffer " .. pi_top)
    local pi_win_before = vim.api.nvim_get_current_win()
    vim.cmd("rightbelow sbuffer " .. live_bg)
    assert_eq(vim.api.nvim_win_get_buf(pi_win_before), pi_top, "top-right split hosts pi")

    -- Switch to Agent Mode (collapsing Coding tab -> snapshots 3-pane tree), then Smart Jump straight to live_bg
    modes_mod.open_agent({ root = tmp_repo })
    assert_eq(vim.t[vim.api.nvim_get_current_tabpage()].avim_mode, "agent", "switched away to Agent layout")
    assert_eq(agent_mod.locate(live_bg).location, "hidden", "live_bg hidden after switching to Agent layout")

    assert_eq(agent_mod.jump_to(live_bg), true, "Smart Jump restores 3-pane Coding tree for bottom-right claude")
    assert_eq(vim.t[vim.api.nvim_get_current_tabpage()].avim_mode, "code", "restored back into Coding layout")
    assert_eq(vim.api.nvim_get_current_buf(), live_bg, "Smart Jump focused bottom-right claude")

    local cw_a, pw_a, lw_a = nil, nil, nil
    for _, w in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
      local b = vim.api.nvim_win_get_buf(w)
      if b == orig_code_buf then cw_a = w
      elseif b == pi_top then pw_a = w
      elseif b == live_bg then lw_a = w end
    end
    assert_true(cw_a ~= nil and pw_a ~= nil and lw_a ~= nil, "all 3 panes (file, top-right pi, bottom-right claude) restored")
    local cp = vim.api.nvim_win_get_position(cw_a)
    local pp = vim.api.nvim_win_get_position(pw_a)
    local lp = vim.api.nvim_win_get_position(lw_a)
    assert_true(pp[2] > cp[2] and lp[2] > cp[2], "both pi and claude restored to the right of code buffer")
    assert_true(lp[1] > pp[1], "claude restored strictly below pi in right column")
    assert_eq(pp[2], lp[2], "pi and claude share the exact right column")

    live_meta[pi_top] = nil
    pcall(vim.api.nvim_buf_delete, pi_top, { force = true })
  end

  vim.cmd("tabclose!")
  pcall(vim.api.nvim_buf_delete, orig_code_buf, { force = true })
  pcall(vim.api.nvim_buf_delete, hide_buf, { force = true })

  -- Cross-mode isolation: Coding, Agent/Chat, and Workflow each keep independent instances & stable tags
  local orig_ab_new = ab_mt.new
  local spawned_mode_bufs = {}
  ab_mt.new = function(prof)
    local nb = vim.api.nvim_create_buf(true, false)
    spawned_mode_bufs[#spawned_mode_bufs + 1] = nb
    live_meta[nb] = {
      bufnr = nb,
      profile = prof,
      status = "running",
      running = true,
      cwd = tmp_repo,
      started_at = 500 + #spawned_mode_bufs,
    }
    vim.api.nvim_set_current_buf(nb)
    return nb
  end
  vim.cmd("tabnew")
  local iso_buf = agent_mod.open_for_mode("claude", { mode = "agent", cwd = tmp_repo })
  assert_eq(iso_buf, spawned_mode_bufs[1], "Agent Mode spawns an independent session instead of hijacking Coding/Workflow claude")
  assert_eq(vim.b[live_bg].avim_origin_mode, "code", "Coding claude keeps avim_origin_mode = 'code'")
  assert_eq(vim.b[iso_buf].avim_origin_mode, "agent", "Agent Mode claude gets avim_origin_mode = 'agent'")
  assert_true(agent_mod.locate(iso_buf).context_tag:match("^chat") ~= nil, "Agent Mode instance uses unified 'chat' tag instead of splitting chat/agent")
  assert_true(agent_mod.locate(live_bg).context_tag:match("^code") ~= nil, "Coding Mode instance uses stable 'code' tag")

  -- Opening claude inside Workflow mode spawns a distinct workflow-scoped instance instead of stealing Coding claude
  vim.t[vim.api.nvim_get_current_tabpage()].avim_mode = "workflow"
  local wf_extra_buf = agent_mod.open_for_mode("claude", { mode = "workflow", smods = { vertical = true }, cwd = tmp_repo })
  assert_true(wf_extra_buf ~= live_bg and wf_extra_buf ~= iso_buf, "Workflow split spawns an isolated instance instead of stealing Coding/Chat claude")
  assert_eq(vim.b[wf_extra_buf].avim_origin_mode, "workflow", "Workflow split records avim_origin_mode = 'workflow'")
  vim.cmd("tabclose!")

  -- Agent Layout left sidebar folds multiple opened Agents into a PaneGroup pill strip instead of overwriting
  do
    vim.cmd("tabnew")
    local ag_tab = vim.api.nvim_get_current_tabpage()
    vim.t[ag_tab].avim_mode = "agent"
    local right_w = vim.api.nvim_get_current_win()
    local ld_win = dock_mod.open({ side = "left", focus = false })
    vim.api.nvim_set_current_win(right_w)
    vim.api.nvim_win_set_buf(right_w, iso_buf)
    local second_entry = { id = "codex", name = "codex", installed = true, configured = true }
    assert_eq(dock_mod.launch(second_entry, { win = ld_win, force_new = true, mode = "inplace" }), true, "second Agent launch from left dock succeeds")
    local chat_pg = pg_mod.for_win(right_w)
    assert_true(chat_pg ~= nil and #chat_pg.members == 2, "Agent Layout left sidebar folds 2 opened Agents into a PaneGroup pill bar")
    assert_eq(chat_pg.auto_adopt, false, "Chat PaneGroup sets auto_adopt=false so it never swallows unrelated helpers")
    assert_eq(vim.api.nvim_win_get_buf(right_w), chat_pg.members[2].buf, "newly opened Agent pill is active in right pane")
    local wb2 = pg_mod.render_winbar(right_w)
    assert_true(type(wb2) == "string" and wb2:find("claude", 1, true) ~= nil and wb2:find("codex", 1, true) ~= nil, "Chat PaneGroup WinBar renders BOTH pills after 2nd launch")

    -- Simulate interactive %!winbar evaluation mid-3rd-launch (must preserve all 3 pills without detaching)
    local third_entry = { id = "pi", name = "pi", installed = true, configured = true }
    local orig_inner_new = ab_mt.new
    ab_mt.new = function(prof)
      local nb = orig_inner_new(prof)
      -- Force synchronous render_winbar evaluation while new buffer is in right_w (mimics real UI redraw)
      pg_mod.render_winbar(right_w)
      return nb
    end
    assert_eq(dock_mod.launch(third_entry, { win = ld_win, force_new = true, mode = "inplace" }), true, "third Agent launch from left dock succeeds")
    ab_mt.new = orig_inner_new
    local chat_pg3 = pg_mod.for_win(right_w)
    assert_true(chat_pg3 ~= nil and #chat_pg3.members == 3, "Chat PaneGroup keeps all 3 pills even with synchronous WinBar redraw mid-launch")
    local wb3 = pg_mod.render_winbar(right_w)
    assert_true(type(wb3) == "string" and wb3:find("claude", 1, true) ~= nil and wb3:find("codex", 1, true) ~= nil and wb3:find("pi", 1, true) ~= nil, "Chat PaneGroup WinBar renders all 3 pills")
    -- Shift-H / Shift-L cycles pills inside PaneGroup without detaching
    vim.api.nvim_set_current_win(right_w)
    local cur_before_sh = vim.api.nvim_win_get_buf(right_w)
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<S-h>", true, false, true), "mx", false)
    assert_true(vim.api.nvim_win_get_buf(right_w) ~= cur_before_sh, "<S-h> cycles to previous pill inside PaneGroup")
    assert_true(pg_mod.for_win(right_w) == chat_pg3, "<S-h> keeps PaneGroup intact instead of switching to unrelated file buffer")
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<S-l>", true, false, true), "mx", false)
    assert_eq(vim.api.nvim_win_get_buf(right_w), cur_before_sh, "<S-l> cycles forward back to original pill")
    -- Pressing <S-h>/<S-l> inside the left CLI AGENTS sidebar must NEVER replace the sidebar with an Agent buffer
    vim.api.nvim_set_current_win(ld_win)
    local sb_buf_before = vim.api.nvim_win_get_buf(ld_win)
    assert_eq(vim.wo[ld_win].winfixbuf, true, "left-pinned Agent Dock enables winfixbuf")
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<S-h>", true, false, true), "mx", false)
    assert_eq(vim.api.nvim_win_get_buf(ld_win), sb_buf_before, "<S-h> inside left Agent Dock keeps sidebar buffer intact")

    -- Restarting a folded PaneGroup member replaces the member in-place without detaching the PaneGroup
    local orig_ab_restart = ab_mt.restart
    local restarted_buf = nil
    ab_mt.restart = function()
      local nb = vim.api.nvim_create_buf(true, false)
      restarted_buf = nb
      spawned_mode_bufs[#spawned_mode_bufs + 1] = nb
      live_meta[nb] = { bufnr = nb, profile = "pi", status = "running", running = true, cwd = tmp_repo, started_at = 600 }
      vim.api.nvim_set_current_buf(nb)
      pg_mod.render_winbar(right_w)
      return nb
    end
    local pi_old_buf = chat_pg3.members[3].buf
    local ok_rst = dock_actions.restart_agent({ kind = "running", bufnr = pi_old_buf, profile = "pi", name = "pi", running = true })
    ab_mt.restart = orig_ab_restart
    assert_eq(ok_rst, true, "restart_agent succeeds for folded PaneGroup member")
    assert_true(pg_mod.for_win(right_w) == chat_pg3, "restart_agent keeps PaneGroup attached")
    assert_eq(#chat_pg3.members, 3, "restart_agent preserves all 3 PaneGroup pills")
    assert_eq(chat_pg3.members[3].buf, restarted_buf, "restart_agent replaces pill member with new buffer in-place")
    assert_eq(vim.b[restarted_buf].avim_origin_mode, "agent", "restart_agent carries avim_origin_mode onto restarted buffer")

    -- Replaying a multi-pill Agent Mode tree restores grp.active to the focused pill (so <S-l> steps cleanly)
    local modes_mod = require("avim.ui.modes")
    vim.t[ag_tab].avim_mode_root = tmp_repo
    pg_mod.select(chat_pg3.id, 1)
    assert_eq(vim.api.nvim_win_get_buf(right_w), chat_pg3.members[1].buf, "selected first pill before mode switch")
    modes_mod.open_code({ root = tmp_repo })
    modes_mod.open_agent({ root = tmp_repo, bufnr = iso_buf })
    local replayed_win = vim.api.nvim_get_current_win()
    local replayed_pg = pg_mod.for_win(replayed_win)
    assert_true(replayed_pg ~= nil and #replayed_pg.members == 3, "Agent Mode replay restores all 3 Chat PaneGroup pills")
    assert_eq(replayed_pg.active, 1, "Agent Mode replay syncs grp.active to restored active pill")
    pg_mod.detach(replayed_win)
    vim.cmd("tabclose!")
  end

  -- Inspecting a Running Monitor entry resolves real executable path lazily instead of '(not found on PATH)'
  do
    local orig_ab_profile = ab_mt.profile
    local orig_ab_resolve = ab_mt.resolve_cmd
    ab_mt.profile = function(p)
      if p == "claude" then
        return { cmd = { "claude" } }
      end
      return orig_ab_profile and orig_ab_profile(p) or nil
    end
    ab_mt.resolve_cmd = function(cmd)
      if cmd == "claude" then
        return "/usr/local/bin/claude"
      end
      return orig_ab_resolve and orig_ab_resolve(cmd) or nil
    end
    local info_win, info_buf = dock_actions.show_info({
      kind = "running",
      bufnr = live_bg,
      profile = "claude",
      name = "claude",
      vendor = "Anthropic",
      running = true,
      cwd = tmp_repo,
    })
    ab_mt.profile = orig_ab_profile
    ab_mt.resolve_cmd = orig_ab_resolve
    local info_txt = table.concat(vim.api.nvim_buf_get_lines(info_buf, 0, -1, false), "\n")
    assert_true(info_txt:find("/usr/local/bin/claude", 1, true) ~= nil, "show_info resolves real executable path for Running Monitor entries")
    assert_true(info_txt:find("(not found on PATH)", 1, true) == nil, "show_info does not report running agent as missing from PATH")
    if info_win and vim.api.nvim_win_is_valid(info_win) then
      pcall(vim.api.nvim_win_close, info_win, true)
    end

    -- Restarting a profile from a winfixbuf=true left-pinned Agent Dock never raises E1513,
    -- keeps the sidebar intact, and agent_config.restart_profile returns false when ab.restart returns nil
    local orig_ab_restart = ab_mt.restart
    local ac_mod = require("avim.agent_config")
    local dock_mod = require("avim.ui.agent_dock")
    vim.cmd("tabnew")
    local r_tab = vim.api.nvim_get_current_tabpage()
    local r_content_win = vim.api.nvim_get_current_win()
    local r_old_buf = vim.api.nvim_create_buf(true, true)
    local r_peer_buf = vim.api.nvim_create_buf(true, true)
    local r_new_buf = nil
    live_meta[r_old_buf] = { bufnr = r_old_buf, profile = "claude", status = "running", cwd = tmp_repo, started_at = 200, focused_at = 999 }
    live_meta[r_peer_buf] = { bufnr = r_peer_buf, profile = "pi", status = "running", cwd = tmp_repo, started_at = 201, focused_at = 500 }
    vim.b[r_old_buf].avim_origin_mode = "agent"
    vim.b[r_old_buf].avim_origin_peer_buf = r_peer_buf
    vim.api.nvim_win_set_buf(r_content_win, r_old_buf)
    local r_grp = pg_mod.attach_agent_group(r_content_win, r_old_buf, {
      root = tmp_repo,
      label = "claude",
      title = "Chat",
      auto_adopt = false,
      prepend_buf = r_peer_buf,
      prepend_label = "pi",
    })
    local r_dock_win, r_dock_buf = dock_mod.open({ side = "left", focus = true })
    assert_eq(vim.wo[r_dock_win].winfixbuf, true, "left-pinned Agent Dock has winfixbuf enabled")

    ab_mt.restart = function()
      r_new_buf = vim.api.nvim_create_buf(true, true)
      live_meta[r_new_buf] = { bufnr = r_new_buf, profile = "claude", status = "running", cwd = tmp_repo, started_at = 202, focused_at = 1000 }
      vim.api.nvim_set_current_buf(r_new_buf)
      return r_new_buf
    end
    local ok_dock_r, dock_r_res = pcall(dock_actions.restart_agent, {
      id = "claude",
      name = "Claude Code",
      running = true,
    })
    assert_eq(ok_dock_r, true, "restarting profile from winfixbuf left dock never throws E1513")
    assert_eq(dock_r_res, true, "restarting profile from winfixbuf left dock succeeds")
    assert_eq(vim.api.nvim_win_get_buf(r_dock_win), r_dock_buf, "left-pinned Agent Dock buffer remains untouched after restart")
    assert_eq(vim.b[r_new_buf].avim_origin_mode, "agent", "restarted buffer preserves avim_origin_mode")
    assert_eq(vim.b[r_new_buf].avim_origin_peer_buf, r_peer_buf, "restarted buffer preserves avim_origin_peer_buf")
    assert_true(pg_mod.for_win(r_content_win) ~= nil, "PaneGroup survives profile-row restart from left dock")

    -- Expanded PaneGroup: replacing a member displayed in extra_wins does NOT clobber grp.active
    pg_mod.toggle_expand(r_grp.id)
    assert_eq(r_grp.expanded, true, "PaneGroup expands cleanly for extra_wins restart check")
    local active_before = r_grp.active
    local extra_win = r_grp.extra_wins[1]
    assert_true(extra_win ~= nil and vim.api.nvim_win_is_valid(extra_win), "expanded PaneGroup creates extra window")
    local extra_old = vim.api.nvim_win_get_buf(extra_win)
    local extra_new = vim.api.nvim_create_buf(true, true)
    live_meta[extra_new] = { bufnr = extra_new, profile = "pi", status = "running", cwd = tmp_repo, started_at = 203 }
    vim.api.nvim_win_set_buf(extra_win, extra_new)
    pg_mod.replace_member(r_grp.id, extra_old, extra_new)
    assert_eq(r_grp.active, active_before, "replace_member in extra_wins preserves grp.active of main window")
    local old_has_pg_map = false
    for _, km in ipairs(vim.api.nvim_buf_get_keymap(extra_old, "n")) do
      if vim.api.nvim_replace_termcodes(km.lhs or "", true, true, true) == vim.api.nvim_replace_termcodes("<S-l>", true, true, true) then
        old_has_pg_map = true
        break
      end
    end
    assert_eq(old_has_pg_map, false, "replace_member unbinds PaneGroup <S-l> from replaced buffer")
    -- Manually closing extra_win resets grp.expanded = false so next toggle_expand expands on first press
    vim.api.nvim_win_close(extra_win, true)
    assert_eq(r_grp.expanded, false, "closing expanded extra_win resets grp.expanded to false")
    assert_eq(pg_mod.toggle_expand(r_grp.id), true, "next toggle_expand expands immediately on first press")
    assert_eq(pg_mod.toggle_expand(r_grp.id), false, "collapses cleanly back to single window")

    -- agent_config.restart_profile reports false when ab.restart fails (returns nil)
    ab_mt.restart = function() return nil end
    assert_eq(ac_mod.restart_profile("claude"), false, "restart_profile returns false when ab.restart returns nil")

    -- Detaching a PaneGroup cleans buffer-local <S-h>/<S-l> from real file buffers so Coding cycling works again
    local doc_path = tmp_repo .. "/spec.md"
    vim.fn.writefile({ "# Spec" }, doc_path)
    vim.cmd("vsplit")
    local doc_win = vim.api.nvim_get_current_win()
    local doc_grp = pg_mod.open_docs_group(doc_win, tmp_repo, { "spec.md" })
    local doc_buf = doc_grp.members[1].buf
    local function has_buf_map(b, target_lhs)
      local want = vim.api.nvim_replace_termcodes(target_lhs, true, true, true)
      for _, km in ipairs(vim.api.nvim_buf_get_keymap(b, "n")) do
        if vim.api.nvim_replace_termcodes(km.lhs or "", true, true, true) == want then
          return true
        end
      end
      return false
    end
    assert_eq(has_buf_map(doc_buf, "<S-l>"), true, "PaneGroup binds buffer-local <S-l> while active")
    assert_eq(pg_mod.for_win(doc_win) ~= nil, true, "open_docs_group keeps PaneGroup attached after bufload")
    pg_mod.detach(doc_win)
    assert_eq(has_buf_map(doc_buf, "<S-l>"), false, "PaneGroup detach removes stale buffer-local <S-l> from file buffer")
    assert_eq(has_buf_map(doc_buf, "<S-h>"), false, "PaneGroup detach removes stale buffer-local <S-h> from file buffer")
    pcall(vim.api.nvim_win_close, doc_win, true)
    pcall(vim.api.nvim_buf_delete, doc_buf, { force = true })

    -- Agent Dock scan excludes background dialog Watchers from running_bufnr (Monitoring lives in :AVimAgents)
    local scan_res = dock_mod.scan()
    for _, ie in ipairs(scan_res.installed) do
      if ie.id == "pi" then
        assert_true(ie.running_bufnr ~= live_guard, "agent_dock.scan never points running_bufnr to a hidden dialog Watcher")
      end
    end

    -- Agent Dock refresh_all() re-scans live state (never stuck on stale cached scan)
    local rf_win, rf_buf = dock_mod.open({ side = "right", focus = false })
    assert_true(rf_win ~= nil and vim.api.nvim_buf_is_valid(rf_buf), "open dock for refresh_all regression check")
    local rf_before = table.concat(vim.api.nvim_buf_get_lines(rf_buf, 0, -1, false), "\n")
    assert_true(rf_before:find("○.-pi") ~= nil, "pi starts idle (○) in dock before new session")
    local extra_running = vim.api.nvim_create_buf(true, true)
    local orig_ab_list_rf = ab_mt.list
    ab_mt.list = function()
      local cur = orig_ab_list_rf()
      cur[#cur + 1] = { bufnr = extra_running, profile = "pi", status = "running", cwd = tmp_repo, busy = false }
      return cur
    end
    dock_mod.refresh_all()
    local rf_after = table.concat(vim.api.nvim_buf_get_lines(rf_buf, 0, -1, false), "\n")
    assert_true(rf_after:find("●.-pi") ~= nil,
      "dock.refresh_all() re-scans live running state instead of reusing stale cache")
    ab_mt.list = orig_ab_list_rf
    if vim.api.nvim_win_is_valid(rf_win) then
      pcall(vim.api.nvim_win_close, rf_win, true)
    end
    pcall(vim.api.nvim_buf_delete, extra_running, { force = true })

    -- send_or_open invoked from a left-pinned sidebar escapes to the right placeholder pane instead of splitting the sidebar
    local orig_ab_open_sb = ab_mt.open
    local orig_ab_list_sb = ab_mt.list
    local seen_sb_smods = nil
    local seen_sb_win = nil
    ab_mt.list = function() return {} end
    ab_mt.open = function(_, o)
      seen_sb_smods = o and o.smods
      seen_sb_win = vim.api.nvim_get_current_win()
      local nb = vim.api.nvim_create_buf(true, true)
      vim.api.nvim_set_current_buf(nb)
      return nb
    end
    vim.cmd("tabnew")
    local sb_tab = vim.api.nvim_get_current_tabpage()
    local sb_ph_win = vim.api.nvim_get_current_win()
    local sb_ph_buf = vim.api.nvim_create_buf(false, true)
    vim.bo[sb_ph_buf].filetype = "avim-mode-placeholder"
    vim.api.nvim_win_set_buf(sb_ph_win, sb_ph_buf)
    local wf_dock_mod = require("avim.ui.workflow_dock")
    local sb_left_win = wf_dock_mod.open({ side = "left", focus = true })
    local sb_wins_before = #vim.api.nvim_tabpage_list_wins(sb_tab)
    agent_mod.send_or_open("/workflow ", { root = tmp_repo, submit = false, focus = true })
    assert_eq(seen_sb_win, sb_ph_win, "send_or_open escapes left sidebar into right content window")
    assert_eq(vim.tbl_isempty(seen_sb_smods or {}), true, "send_or_open replaces placeholder in-place without extra split")
    assert_eq(#vim.api.nvim_tabpage_list_wins(sb_tab), sb_wins_before, "left sidebar is never split in half by send_or_open")
    assert_true(vim.api.nvim_win_is_valid(sb_left_win), "left sidebar stays intact")
    -- toggle_agent and open_for_mode inside a placeholder tab replace avim-mode-placeholder in-place without splitting
    vim.t[sb_tab].avim_mode = "workflow"
    vim.api.nvim_win_set_buf(sb_ph_win, sb_ph_buf)
    local wins_before_ph_split = #vim.api.nvim_tabpage_list_wins(sb_tab)
    agent_mod.open_for_mode("claude", { mode = "workflow", smods = { vertical = true }, cwd = tmp_repo })
    local ph_replaced_buf = vim.api.nvim_get_current_buf()
    assert_eq(#vim.api.nvim_tabpage_list_wins(sb_tab), wins_before_ph_split, "open_for_mode replaces avim-mode-placeholder in-place without leaving it split")
    assert_eq(vim.b[ph_replaced_buf].avim_origin_mode, "workflow", "open_for_mode tags replaced placeholder buffer with workflow origin")
    vim.api.nvim_win_set_buf(sb_ph_win, sb_ph_buf)
    agent_mod.toggle_agent()
    assert_eq(vim.api.nvim_get_current_buf(), sb_ph_buf, "toggle_agent is a non-destructive no-op in Workflow Mode")
    vim.t[sb_tab].avim_mode = "code"
    agent_mod.toggle_agent()
    local toggled_code_buf = vim.api.nvim_get_current_buf()
    assert_eq(vim.b[toggled_code_buf].avim_origin_mode, "code", "toggle_agent in Coding Mode opens a code-scoped Agent")
    ab_mt.open = orig_ab_open_sb
    ab_mt.list = orig_ab_list_sb
    vim.cmd("tabclose!")
    pcall(vim.api.nvim_buf_delete, sb_ph_buf, { force = true })
    pcall(vim.api.nvim_buf_delete, ph_replaced_buf, { force = true })
    pcall(vim.api.nvim_buf_delete, toggled_code_buf, { force = true })

    ab_mt.restart = orig_ab_restart
    pg_mod.detach(r_content_win)
    if vim.api.nvim_tabpage_is_valid(r_tab) then
      vim.api.nvim_set_current_tabpage(r_tab)
      vim.cmd("tabclose!")
    end
    for _, tb in ipairs({ r_old_buf, r_peer_buf, r_new_buf, extra_new }) do
      if tb and vim.api.nvim_buf_is_valid(tb) then
        live_meta[tb] = nil
        pcall(vim.api.nvim_buf_delete, tb, { force = true })
      end
    end
  end

  ab_mt.new = orig_ab_new
  for _, nb in ipairs(spawned_mode_bufs) do
    if nb and vim.api.nvim_buf_is_valid(nb) then
      live_meta[nb] = nil
      pcall(vim.api.nvim_buf_delete, nb, { force = true })
    end
  end

  -- Per-instance kill stops ONLY live_bg without killing sibling claude instance live_main
  local mon_entries = mon_mod.entries()
  local bg_entry = nil
  for _, r in ipairs(mon_entries) do
    if r.bufnr == live_bg then
      bg_entry = r
      break
    end
  end
  assert_true(bg_entry ~= nil, "agent_monitor.entries() includes live_bg entry")
  assert_eq(dock_actions.kill_agent(bg_entry), 1, "per-instance kill stops exactly 1 running instance")
  assert_eq(killed_bufs[1], live_bg, "per-instance kill targeted live_bg specifically")
  assert_true(live_meta[live_main] ~= nil, "sibling claude instance live_main remains untouched")

  -- 1-to-1 Watch UX: <leader>aw policy prompt, sole-visible targeting, :AVimAgents fallback,
  -- subtle watch icon in Monitor / Winbar / PaneGroup / Statusline, and on-demand Inspect activity
  do
    local ap_mod = require("agent-powers")
    local orig_ap_watch = ap_mod.watch
    local orig_ap_unwatch = ap_mod.unwatch
    local orig_ap_wstatus = ap_mod.watch_status
    local orig_ap_wcount = ap_mod.watch_count
    local orig_ab_read_w = ab_mt.read
    local orig_ui_select_w = vim.ui.select

    local watched_map = {}
    local watch_calls = {}
    local w_log_buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(w_log_buf, 0, -1, false, { "[watch] allowed once: Edit init.lua" })

    ap_mod.watch = function(tbuf, wopts)
      watch_calls[#watch_calls + 1] = { bufnr = tbuf, policy = wopts and wopts.policy }
      watched_map[tbuf] = { target_buf = tbuf, bufnr = w_log_buf, watcher = "pi", policy = wopts and wopts.policy or "auto", root = tmp_repo }
      vim.api.nvim_exec_autocmds("User", { pattern = "AgentPowersWatchChanged", data = { target_buf = tbuf, active = true } })
      return true, nil, watched_map[tbuf]
    end
    ap_mod.unwatch = function(tbuf)
      watched_map[tbuf] = nil
      vim.api.nvim_exec_autocmds("User", { pattern = "AgentPowersWatchChanged", data = { target_buf = tbuf, active = false } })
      return true
    end
    ap_mod.watch_status = function(tbuf) return watched_map[tbuf] end
    ap_mod.watch_count = function()
      local n = 0
      for _ in pairs(watched_map) do n = n + 1 end
      return n
    end
    ab_mt.read = function(b)
      if b == w_log_buf then
        return "[watch] allowed once: Edit init.lua"
      end
      return orig_ab_read_w and orig_ab_read_w(b) or ""
    end

    -- <leader>aw on tab with 0 visible Agents opens :AVimAgents instead of guessing a hidden background Agent
    vim.cmd("tabnew")
    local empty_w_tab = vim.api.nvim_get_current_tabpage()
    assert_eq(agent_mod.toggle_watch(), false, "toggle_watch with 0 visible Agents opens :AVimAgents without guessing")
    assert_eq(vim.bo[vim.api.nvim_get_current_buf()].filetype, mon_mod.FILETYPE, "0 visible Agents opens Running Agents monitor")
    mon_mod.close()

    -- <leader>aw on tab with 1 visible Agent opens compact avim.ui.dialogs.confirm card (Auto / Allow All)
    vim.api.nvim_set_current_buf(live_main)
    assert_eq(agent_mod.toggle_watch(), true, "toggle_watch targets focused running Agent")
    local dlg_win = vim.api.nvim_get_current_win()
    local dlg_buf = vim.api.nvim_win_get_buf(dlg_win)
    assert_eq(vim.bo[dlg_buf].filetype, "avim-dialog", "Watch policy uses unified avim-dialog card instead of wide picker")
    assert_true(vim.api.nvim_win_get_width(dlg_win) <= 44, "Watch policy card stays compact")
    vim.api.nvim_feedkeys("y", "mx", false) -- pick Allow All via shortcut key
    assert_eq(vim.api.nvim_win_is_valid(dlg_win), false, "Watch policy card closes after selection")
    assert_eq(watch_calls[1].bufnr, live_main, "Watch started on focused Agent buffer")
    assert_eq(watch_calls[1].policy, "allow_all", "Watch honors user-selected policy")

    -- Verify 3-layer progressive disclosure: Winbar, Statusline, Monitor title/row, and K Inspect Watch Activity
    local watch_icon = require("avim.ui.icons").get("watch")
    local orig_lm_bt = vim.bo[live_main].buftype
    vim.bo[live_main].buftype = "nofile"
    local wb_watched = require("avim.ui.winbar").render()
    vim.bo[live_main].buftype = orig_lm_bt
    assert_true(wb_watched:find(watch_icon, 1, true) ~= nil, "Winbar shows subtle watch icon on watched Agent")
    assert_true(wb_watched:find("%%#", 1, true) == nil, "Winbar watch highlight emits single %# without literal escaping")
    local stl_watched = stl_mod.render()
    assert_true(stl_watched:find(watch_icon .. " 1", 1, true) ~= nil, "Statusline shows compact watch count when >=1 Agent watched")
    local mw_w, mb_w = mon_mod.open()
    local mcfg_w = vim.api.nvim_win_get_config(mw_w)
    local mtitle_w = type(mcfg_w.title) == "table" and mcfg_w.title[1][1] or tostring(mcfg_w.title or "")
    assert_true(mtitle_w:find("1 watched", 1, true) ~= nil, "Monitor title surfaces watched count")
    local mtxt_w = table.concat(vim.api.nvim_buf_get_lines(mb_w, 0, -1, false), "\n")
    assert_true(mtxt_w:find(watch_icon, 1, true) ~= nil, "Monitor row renders watch icon")
    mon_mod.close()

    local wi_win, wi_buf = dock_actions.show_info({
      kind = "running",
      bufnr = live_main,
      profile = "claude",
      name = "Main · claude",
      running = true,
      cwd = tmp_repo,
    })
    local wi_txt = table.concat(vim.api.nvim_buf_get_lines(wi_buf, 0, -1, false), "\n")
    assert_true(wi_txt:find("active (pi · allow_all)", 1, true) ~= nil, "Inspect card shows Watch status")
    assert_true(wi_txt:find("Watch Activity", 1, true) ~= nil and wi_txt:find("allowed once: Edit init.lua", 1, true) ~= nil,
      "Inspect card shows on-demand Watch Activity tail without temp log files")
    if wi_win and vim.api.nvim_win_is_valid(wi_win) then
      pcall(vim.api.nvim_win_close, wi_win, true)
    end

    -- Calling toggle_watch again stops Watch immediately without re-prompting
    assert_eq(agent_mod.toggle_watch(), true, "second toggle_watch stops active Watch")
    assert_true(vim.bo[vim.api.nvim_get_current_buf()].filetype ~= "avim-dialog", "turning Watch OFF does not open policy card")
    assert_eq(agent_mod.watched_count(), 0, "watched_count returns to 0 after unwatch")
    local stl_unwatched = stl_mod.render()
    assert_true(stl_unwatched:find(watch_icon, 1, true) == nil, "Statusline hides watch indicator when 0 watched")

    -- Persisted default Watch policy pre-selects that choice in the confirmation card (<CR> picks it directly)
    local roles_w = require("avim.agent.roles")
    roles_w.set_watch("policy", "allow_all")
    assert_eq(agent_mod.toggle_watch(), true, "toggle_watch opens card with persisted default policy")
    local dlg_def_win = vim.api.nvim_get_current_win()
    assert_eq(vim.bo[vim.api.nvim_win_get_buf(dlg_def_win)].filetype, "avim-dialog", "default policy opens avim-dialog card")
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<CR>", true, false, true), "mx", false)
    assert_eq(watch_calls[#watch_calls].policy, "allow_all", "<CR> accepts persisted default Watch policy")
    agent_mod.toggle_watch()
    roles_w.set_watch("policy", "auto")

    -- Floating Running Agents monitor traps <C-h> so focus never escapes into background splits
    local trap_w = mon_mod.open()
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<C-h>", true, false, true), "mx", false)
    assert_eq(vim.api.nvim_get_current_win(), trap_w, "Running Agents float traps <C-h> without leaking focus")
    mon_mod.close()

    -- Agent config restart prompt reuses compact avim-dialog confirmation card
    local ac_mod = require("avim.agent_config")
    local ac_done = nil
    assert_eq(ac_mod.prompt_restart_if_running("claude", { on_done = function(r) ac_done = r end }), true,
      "prompt_restart_if_running opens card for running profile")
    local ac_win = vim.api.nvim_get_current_win()
    assert_eq(vim.bo[vim.api.nvim_win_get_buf(ac_win)].filetype, "avim-dialog",
      "Config restart prompt uses unified avim-dialog card")
    vim.api.nvim_feedkeys("n", "mx", false)
    assert_eq(ac_done, false, "Config restart card closes cleanly on Keep/Later")

    vim.ui.select = orig_ui_select_w
    ab_mt.read = orig_ab_read_w
    ap_mod.watch = orig_ap_watch
    ap_mod.unwatch = orig_ap_unwatch
    ap_mod.watch_status = orig_ap_wstatus
    ap_mod.watch_count = orig_ap_wcount
    if vim.api.nvim_tabpage_is_valid(empty_w_tab) then
      vim.api.nvim_set_current_tabpage(empty_w_tab)
      vim.cmd("tabclose!")
    end
    pcall(vim.api.nvim_buf_delete, w_log_buf, { force = true })
  end

  pg_mod._reset_for_test()
  if vim.api.nvim_tabpage_is_valid(wf_tab) then
    vim.api.nvim_set_current_tabpage(wf_tab)
    vim.cmd("tabclose!")
  end
  if vim.api.nvim_tabpage_is_valid(dock_tab) then
    vim.api.nvim_set_current_tabpage(dock_tab)
    vim.cmd("tabclose!")
  end
  ab_mt.list, ab_mt.status, ab_mt.kill = orig_live_list, orig_live_status, orig_live_kill
  for _, b in ipairs({ live_main, live_helper, live_guard, live_bg }) do
    if vim.api.nvim_buf_is_valid(b) then
      pcall(vim.api.nvim_buf_delete, b, { force = true })
    end
  end
  agent_mod._reset_for_test()

  -- Unified UI/UX primitives & anti-leakage contract checks
  do
    local board = require("avim.ui.board")
    assert_eq(board.format_key("<C-h>/<C-l>"), "⌃h/⌃l", "format_key handles adjacent <C-*> tokens non-greedily")
    assert_eq(board.format_key("<S-h>/<S-l>"), "⇧H/⇧L", "format_key formats Shift-letter tokens in uppercase")
    assert_eq(board.format_key("<S-Tab>"), "⇧⇥", "format_key formats modified special keys (<S-Tab>)")
    assert_eq(board.format_key("<C-Space>"), "⌃␣", "format_key formats modified special keys (<C-Space>)")
    assert_eq(board.format_key("<C-S-k>"), "⌃⇧K", "format_key formats multi-modifier chords")
    assert_eq(board.format_key("<leader>a<space>"), "<leader>a␣", "format_key preserves <leader> while formatting <space>")

    -- dialogs.confirm falls back to vim.ui.select when modules.dialogs = false
    local avim_cfg = require("avim")
    avim_cfg._reset_for_test()
    avim_cfg.setup({ modules = { dialogs = false } })
    local orig_ui_select = vim.ui.select
    local select_called, picked_id = false, nil
    vim.ui.select = function(items, _, on_choice)
      select_called = true
      on_choice(items[2])
    end
    require("avim.ui.dialogs").confirm({
      title = "Fallback Check",
      choices = {
        { id = "one", label = "One" },
        { id = "two", label = "Two" },
      },
    }, function(c)
      picked_id = c and c.id or nil
    end)
    vim.ui.select = orig_ui_select
    avim_cfg._reset_for_test()
    avim_cfg.setup({})
    assert_true(select_called and picked_id == "two", "dialogs.confirm falls back to vim.ui.select when modules.dialogs = false")

    local help_mod = require("avim.ui.help")
    local h_buf, h_win = help_mod.open({ native = true })
    assert_true(h_buf and h_win and vim.api.nvim_win_is_valid(h_win), "native :AVimHelp opens float")
    local h_lines = table.concat(vim.api.nvim_buf_get_lines(h_buf, 0, -1, false), "\n")
    assert_true(h_lines:find("<C-/", 1, true) == nil and h_lines:find("<C-w>", 1, true) == nil,
      "native :AVimHelp formats raw modifier key tokens in action labels")
    local h_maps = {}
    for _, km in ipairs(vim.api.nvim_buf_get_keymap(h_buf, "n")) do
      h_maps[km.lhs:lower()] = true
    end
    assert_true(h_maps["q"] and h_maps["<esc>"] and h_maps["<c-c>"] and h_maps["<c-h>"] and h_maps["<c-l>"],
      "native :AVimHelp uses unified board.bind_modal_keys (close + focus trap)")
    pcall(vim.api.nvim_win_close, h_win, true)

    -- Static guards across all Lua sources under lua/avim/
    local avim_root = require("avim.core.platform").config_root()
    local all_lua = vim.fn.globpath(avim_root .. "/lua/avim", "**/*.lua", false, true)
    local raw_token_leaks = {}
    local dup_dialog_checks = {}
    local forbidden_notify_pats = {
      "<space>", "<cr>", "<enter>", "<esc>", "<tab>", "<bs>", "<c%-", "<s%-", "<m%-", "<a%-",
    }
    for _, fname in ipairs(all_lua) do
      local rel = vim.fn.fnamemodify(fname, ":t")
      local src_lines = vim.fn.readfile(fname)
      local in_notify = false
      local notify_depth = 0
      for lnum, line in ipairs(src_lines) do
        local stripped = line:gsub("%-%-.*$", "")
        if rel ~= "dialogs.lua" and (stripped:find('is_enabled%("dialogs"%)') or stripped:find("is_enabled%('dialogs'%)")) then
          dup_dialog_checks[#dup_dialog_checks + 1] = ("%s:%d"):format(rel, lnum)
        end
        if stripped:find("footer%s*=") then
          local low_f = stripped:lower()
          for _, pat in ipairs(forbidden_notify_pats) do
            if low_f:find(pat) then
              raw_token_leaks[#raw_token_leaks + 1] = ("%s:%d(footer:%s)"):format(rel, lnum, pat)
              break
            end
          end
        end
        if stripped:find("vim%.notify%s*%(") then
          in_notify = true
          notify_depth = 0
        end
        if in_notify then
          local low = stripped:lower()
          for _, pat in ipairs(forbidden_notify_pats) do
            if low:find(pat) then
              raw_token_leaks[#raw_token_leaks + 1] = ("%s:%d(%s)"):format(rel, lnum, pat)
              break
            end
          end
          for ch in stripped:gmatch("[%(%)]") do
            notify_depth = notify_depth + (ch == "(" and 1 or -1)
          end
          if notify_depth <= 0 then
            in_notify = false
          end
        end
      end
    end
    assert_eq(#raw_token_leaks, 0, "zero raw key tokens in vim.notify or float footers: " .. table.concat(raw_token_leaks, ", "))
    assert_eq(#dup_dialog_checks, 0, "zero duplicated is_enabled('dialogs') fallbacks outside dialogs.lua: " .. table.concat(dup_dialog_checks, ", "))

    for _, modal_rel in ipairs({
      "ui/board.lua",
      "ui/dialogs.lua",
      "ui/help.lua",
      "ui/agent_monitor.lua",
      "ui/agent_dock_actions.lua",
      "ui/settings.lua",
      "ui/context_menu.lua",
      "core/lazy.lua",
    }) do
      local content = table.concat(vim.fn.readfile(avim_root .. "/lua/avim/" .. modal_rel), "\n")
      assert_true(content:find("bind_modal_keys", 1, true) ~= nil, modal_rel .. " must use board.bind_modal_keys")
    end

    -- Agent Info card binds `c` directly to edit config (using entry.profile for running instances)
    local ac_mod = require("avim.agent_config")
    local orig_ac_pick = ac_mod.pick
    local picked_profile = nil
    ac_mod.pick = function(prof)
      picked_profile = prof
    end
    local info_win, info_buf = dock_actions.show_info({
      id = "run:99",
      kind = "running",
      bufnr = 99,
      profile = "pi",
      name = "pi",
      vendor = "Pi",
      running = true,
      installed = true,
    })
    local info_txt = table.concat(vim.api.nvim_buf_get_lines(info_buf, 0, -1, false), "\n")
    assert_true(info_txt:find("press c to edit", 1, true) ~= nil, "Agent Info advertises pressing c directly to edit config")
    assert_true(info_txt:find("in dock", 1, true) == nil, "Agent Info no longer tells user to return to dock for c")
    local c_map = nil
    for _, km in ipairs(vim.api.nvim_buf_get_keymap(info_buf, "n")) do
      if km.lhs == "c" then
        c_map = km
        break
      end
    end
    assert_true(c_map ~= nil and type(c_map.callback) == "function", "Agent Info binds buffer-local c keymap")
    c_map.callback()
    assert_true(not vim.api.nvim_win_is_valid(info_win), "pressing c closes Agent Info float")
    assert_eq(picked_profile, "pi", "pressing c in Agent Info passes profile id (not run:<bufnr>) to agent_config.pick")
    ac_mod.pick = orig_ac_pick

    -- Settings Center Loong boolean switches persist `false` (no Lua and/or nil collapse)
    local loong_mod = require("loong")
    local theme_mod = require("avim.ui.theme")
    local settings_mod = require("avim.ui.settings")
    local orig_save_pref = theme_mod.save_loong_pref
    local saved_prefs = {}
    theme_mod.save_loong_pref = function(k, v)
      saved_prefs[k] = v
      return true
    end
    local orig_dim = loong_mod.opts().dim_inactive
    if not orig_dim then
      pcall(vim.cmd, "Loong dim_inactive")
    end
    local s_win, s_buf = settings_mod.open("appearance")
    local s_lines = vim.api.nvim_buf_get_lines(s_buf, 0, -1, false)
    local dim_row = nil
    for r, l in ipairs(s_lines) do
      if l:find("Dim Inactive", 1, true) then
        dim_row = r
        break
      end
    end
    assert_true(dim_row ~= nil, "Settings appearance tab lists Dim Inactive switch")
    vim.api.nvim_win_set_cursor(s_win, { dim_row, 2 })
    local enter_cb = nil
    for _, km in ipairs(vim.api.nvim_buf_get_keymap(s_buf, "n")) do
      if km.lhs == "<CR>" then
        enter_cb = km.callback
        break
      end
    end
    assert_true(type(enter_cb) == "function", "Settings binds <CR> toggle")
    enter_cb()
    assert_eq(loong_mod.opts().dim_inactive, false, "toggling Dim Inactive sets loong option to false")
    assert_eq(saved_prefs.dim_inactive, false, "Settings persists false boolean preference via theme.save_loong_pref")
    pcall(vim.api.nvim_win_close, s_win, true)
    if orig_dim then
      pcall(vim.cmd, "Loong dim_inactive")
    end
    theme_mod.save_loong_pref = orig_save_pref

    -- Dashboard open_if_empty handles winfixbuf sidebars (Agent/Workflow Mode) and preserves active float focus
    local dash_mod = require("avim.ui.dashboard")
    vim.cmd("tabnew")
    local empty_tab = vim.api.nvim_get_current_tabpage()
    -- Clear any real buffers so open_if_empty triggers cleanly
    for _, b in ipairs(vim.api.nvim_list_bufs()) do
      if vim.api.nvim_buf_is_valid(b) and vim.bo[b].buflisted then
        pcall(vim.api.nvim_buf_delete, b, { force = true })
      end
    end
    local side_buf = vim.api.nvim_create_buf(false, true)
    vim.bo[side_buf].filetype = "avim-agent-dock"
    vim.cmd("topleft vsplit")
    local side_win = vim.api.nvim_get_current_win()
    vim.api.nvim_win_set_buf(side_win, side_buf)
    vim.wo[side_win].winfixbuf = true
    vim.wo[side_win].winfixwidth = true
    -- Open a floating modal (simulating :AVimAgents) and keep focus on it
    local float_buf = vim.api.nvim_create_buf(false, true)
    local float_win = vim.api.nvim_open_win(float_buf, true, {
      relative = "editor",
      width = 30,
      height = 5,
      row = 2,
      col = 2,
      style = "minimal",
      border = "rounded",
    })
    local opened = dash_mod.open_if_empty({ force_ui = true })
    assert_eq(opened, true, "open_if_empty succeeds even when wins[1] is a winfixbuf sidebar")
    assert_eq(vim.api.nvim_get_current_win(), float_win, "open_if_empty preserves focus on an active floating modal")
    local tab_normal_wins = {}
    for _, w in ipairs(vim.api.nvim_tabpage_list_wins(empty_tab)) do
      if vim.api.nvim_win_get_config(w).relative == "" then
        tab_normal_wins[#tab_normal_wins + 1] = w
      end
    end
    assert_eq(#tab_normal_wins, 1, "open_if_empty collapses sidebar + content into one Dashboard window")
    assert_eq(vim.bo[vim.api.nvim_win_get_buf(tab_normal_wins[1])].filetype, "avim-dashboard", "collapsed host window shows avim-dashboard")
    assert_eq(vim.wo[tab_normal_wins[1]].winfixbuf, false, "Dashboard host window has winfixbuf cleared")
    pcall(vim.api.nvim_win_close, float_win, true)
    pcall(vim.api.nvim_buf_delete, float_buf, { force = true })
    pcall(vim.api.nvim_buf_delete, side_buf, { force = true })
  end
end)

vim.fn.delete(tmp_state, "rf")
vim.fn.delete(tmp_ap_state, "rf")
vim.fn.delete(tmp_repo, "rf")

if not ok_test then
  error(test_err)
end

print("aVim UI & git actions test PASSED")

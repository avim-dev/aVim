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
  for _, needle in ipairs({ "[Agent]", "[Workflow]", "[Review]", "[Diagnostics]", "[Settings]", ":AVimReviewStage", ":AVimReviewRevert", ":AVimReviewClose", ":AVimSendQuickfix", ":AVimCustomizeEdit", ":AVimCustomizeRestore!", "<leader>gs", "<leader>gu", "<leader>gx", "<leader>dd", "<leader>dl", "<leader>da", "<leader>df", "<leader>dq", "<leader>a<space>", "<leader>la", "<leader>lw", "<leader>lc", "]d", "[d", "gd", "gr", "K" }) do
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
  assert_true(dtext:find("Enter select", 1, true) ~= nil, "Dashboard hints keyboard entry")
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

  -- Revert cancellation returns false
  local orig_select = vim.ui.select
  vim.ui.select = function(_, _, cb) cb("Cancel") end
  local cancel_res = nil
  local ret = review.revert_file("demo.txt", tmp_repo, { on_done = function(ok) cancel_res = ok end })
  assert_eq(ret, false, "interactive revert does not falsely return true synchronously")
  assert_eq(cancel_res, false, "cancelled revert reports false")
  vim.ui.select = orig_select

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
  local seen_revert_prompt = ""
  local orig_select = vim.ui.select
  vim.ui.select = function(items, sopts, cb)
    seen_revert_prompt = (sopts and sopts.prompt or "") .. " " .. tostring(items[2] and items[2].label or "")
    cb(items[1]) -- cancel
  end
  review.revert_file("multi.lua", tmp_repo, {})
  vim.ui.select = orig_select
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
  assert_true(dtext2:find("[?]  aVim Menu", 1, true) == nil, "disabled help hidden from Dashboard")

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
end)

vim.fn.delete(tmp_state, "rf")
vim.fn.delete(tmp_ap_state, "rf")
vim.fn.delete(tmp_repo, "rf")

if not ok_test then
  error(test_err)
end

print("aVim UI & git actions test PASSED")

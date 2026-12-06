-- SDD-049 shell, SDD-051 task list, SDD-052 actions, SDD-053 layout, SDD-060 picker, SDD-065 first use, SDD-066 activity, SDD-067 notifications.
local sb = require("helpers.sandbox")
local pl = require("helpers.plugin")
local v3 = require("helpers.v3")
local ui = require("helpers.ui")
local fx = require("fixtures.state.mixed_snapshot")
local function need_snacks(t) if not pcall(require, "snacks") then t:skip("snacks.nvim not available") end end
local function store() return require("aiswarm.store") end
local function V() return require("aiswarm.view_state") end

return {
  -- ------------------------------------------------------------ SDD-049
  { id = "workspace.single_instance_and_release_only_views", tasks = { "SDD-049" }, suites = { "core" }, run = function(t)
    need_snacks(t); ui.screen(140, 45)
    local root, A = ui.board_with_tasks(t, 3)
    local editor_win = vim.api.nvim_get_current_win()
    local ws = ui.open(t)
    local layout = ws.layout
    ws.open({}); ui.flush()
    t:ok(ws.layout == layout, "repeated open focuses the existing workspace"); t:eq(ws.stats.opens, 1)
    t:eq(vim.tbl_count(vim.tbl_filter(function(b) return vim.api.nvim_buf_get_name(b):match("^aiswarm://tasks") end, vim.api.nvim_list_bufs())), 1)
    ui.keys("<Tab>"); t:ok(ws.is_open(), "pane action does not close the workspace"); t:eq(ws.focus_name(), "inspector")
    ui.keys("<Tab>"); t:eq(ws.focus_name(), "activity"); ui.keys("<S-Tab>"); t:eq(ws.focus_name(), "inspector")
    local S = A.state()
    ui.keys("q")
    t:eq(ws.is_open(), false); t:eq(vim.api.nvim_get_current_win(), editor_win, "q returns editor focus")
    t:eq(S._stopped, false, "closing the workspace keeps the session (and any scheduler/workers) running")
    t:eq(require("aiswarm.ui.render").views.tasks, nil, "view resources released")
    t:eq(#store()._subs >= 1, true, "store keeps its non-view subscribers (notifications)")
  end },
  { id = "workspace.docked_layout_preserves_editing_windows", tasks = { "SDD-049" }, suites = { "core" }, run = function(t)
    need_snacks(t); ui.screen(140, 45)
    local root, A = ui.board_with_tasks(t, 2, { setup = { ui = { layout = "editor" } } })
    local buf = vim.api.nvim_create_buf(true, false); vim.api.nvim_set_current_buf(buf); vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "editing" })
    local editor_win = vim.api.nvim_get_current_win()
    local ws = ui.open(t)
    t:ok(vim.api.nvim_win_is_valid(editor_win), "normal editing window still exists")
    t:eq(vim.api.nvim_win_get_buf(editor_win), buf, "editing window keeps its buffer")
    t:ok(ws.layout.split == true, "docked mode is a split layout, not a float")
    t:ok(ws.mode ~= nil, "docked mode resolved a layout: " .. tostring(ws.mode))
    ws.close()
    t:eq(vim.api.nvim_get_current_win(), editor_win)
  end },
  -- ------------------------------------------------------------ SDD-051
  { id = "tasks.grouped_thousand_fixture", tasks = { "SDD-051" }, suites = { "core", "performance" }, run = function(t)
    pl.unload(); require("aiswarm")
    local S = store(); S.reset(); local Vs = V(); Vs.reset()
    S.apply_snapshot(fx.snapshot(1000))
    local c = S.counts()
    t:eq(c.all, 1000); t:eq(c.running, 167); t:eq(c.queued, 333); t:eq(c.attention, 167); t:eq(c.finished, 333); t:eq(c.blocked, 166)
    local started = vim.uv.hrtime()
    local lines, rowmap, visible = require("aiswarm.ui.tasks").build(S, Vs, { width = 60 })
    local ms = (vim.uv.hrtime() - started) / 1e6
    t:ok(ms < 500, "1,000-task render under 500 ms: " .. ms)
    t:eq(#visible, 1000)
    local g = S.grouped()
    for i = 2, #g.groups.queued do t:ok(require("aiswarm.protocol").compare_queue(g.groups.queued[i - 1], g.groups.queued[i]) or g.groups.queued[i - 1].priority == g.groups.queued[i].priority, "numeric queue order") end
    for i = 2, #g.groups.finished do t:ok((g.groups.finished[i - 1].outcome.finished_at) >= (g.groups.finished[i].outcome.finished_at), "finished newest first") end
    t:eq(S.grouped({ text = "🚀" }).shown, 250); t:eq(S.grouped({ group = "attention" }).shown, 167)
    -- blocked and failed rows carry readable text
    local text = table.concat(vim.tbl_map(function(l) return l[1] end, lines), "\n")
    t:ok(text:find("waiting for T%-005 %(cancelled%)") or text:find("blocked by"), "blocked reason visible as text")
    t:ok(text:find("Failed") and text:find("exit 1"), "failure state as text")
    -- collapsing keeps a valid selected id
    Vs.select("T-004", nil, 1)
    Vs.toggle_group("attention")
    local _, _, vis2 = require("aiswarm.ui.tasks").build(S, Vs, { width = 60 })
    t:eq(Vs.reconcile(vis2), true); t:ok(S.task(Vs.selected.task_id) ~= nil, "selection falls back to a visible task")
  end },
  { id = "tasks.live_status_change_keeps_selection", tasks = { "SDD-051", "SDD-047" }, suites = { "core" }, run = function(t)
    need_snacks(t); ui.screen(140, 45)
    local root, A = ui.board_with_tasks(t, 3)
    local ws = ui.open(t)
    -- select T-002 (second row), then T-001 finishes: order changes but selection stays T-002
    local row = require("aiswarm.ui.tasks").row_of(ws.rowmap, "T-002")
    vim.api.nvim_win_set_cursor(ws.win_of("tasks"), { row, 0 }); ws.on_cursor(); ui.flush()
    t:eq(V().selected.task_id, "T-002")
    v3.cli_json(t, root, { "cancel", "T-001" })
    ui.refresh(t, A)
    t:eq(V().selected.task_id, "T-002", "identity kept across reorder")
    local cur = vim.api.nvim_win_get_cursor(ws.win_of("tasks"))[1]
    t:eq(ws.rowmap[cur].task_id, "T-002", "cursor follows the task, not the row number")
  end },
  -- ------------------------------------------------------------ SDD-052
  { id = "actions.conflict_when_state_changes_under_confirmation", tasks = { "SDD-052" }, suites = { "core" }, run = function(t)
    need_snacks(t); ui.screen(140, 45)
    local root, A = ui.board_with_tasks(t, 2)
    local ws = ui.open(t)
    local actions = require("aiswarm.ui.actions")
    local target = actions.target("T-001")
    t:eq(target.revision, 1)
    local seen = pl.capture_notify(function()
      actions.run("cancel", target)          -- opens the confirmation naming the task
      t:ok(actions.last_confirm and actions.last_confirm.text:match("Cancel T%-001"), "confirmation names the target")
      -- meanwhile the task changes (edited: revision 2)
      v3.cli_json(t, root, { "set", "T-001", "--expect-revision", "1", "--title", "changed" })
      ui.refresh(t, A)
      ui.keys("y")
      vim.wait(300)
    end)
    local msgs = table.concat(vim.tbl_map(function(n) return n.msg end, seen), "\n")
    t:match(msgs, "Task changed; review current state")
    t:eq(v3.cli_json(t, root, { "snapshot" }).tasks[1].state, "queued", "no cancel hit the changed task")
    t:eq(store().task("T-002").state, "queued", "and not another task either")
  end },
  { id = "actions.taskless_row_cannot_act_and_keys_are_explicit", tasks = { "SDD-052" }, suites = { "core" }, run = function(t)
    need_snacks(t); ui.screen(140, 45)
    local root, A = ui.board_with_tasks(t, 2)
    local ws = ui.open(t)
    local twin = ws.win_of("tasks")
    -- cursor on the QUEUED group header
    local hdr
    for i, r in pairs(ws.rowmap) do if r.group and not r.task_id and r.group == "queued" then hdr = i end end
    vim.api.nvim_win_set_cursor(twin, { hdr, 0 })
    local before = V().selected.task_id
    local seen = pl.capture_notify(function() ui.keys("x") end)
    t:ok(ws.is_open(), "workspace stays open")
    t:eq(#vim.tbl_filter(function(n) return n.msg:match("cancel") end, seen), 0, "no cancel executed from a header row (selection unchanged: " .. tostring(before) .. ")")
    ui.keys("<CR>")   -- Enter on a group header toggles it, never closes the board
    t:ok(ws.is_open()); t:eq(V().collapsed.queued, true); ui.keys("<CR>"); t:eq(V().collapsed.queued, false)
    -- Enter on a task inspects; g attaches explicitly (not inside tmux → explicit warning, no session switch)
    local row = require("aiswarm.ui.tasks").row_of(ws.rowmap, "T-001")
    vim.api.nvim_win_set_cursor(twin, { row, 0 }); ws.on_cursor(); ui.flush()
    ui.keys("<CR>"); t:eq(ws.focus_name(), "inspector"); t:ok(ws.is_open(), "Enter inspects without closing")
    vim.env.TMUX = nil
    local seen2 = pl.capture_notify(function() ui.keys("g") end)
    t:ok(#seen2 >= 1 and seen2[1].msg:match("tmux"), "attach is explicit and explains: " .. vim.inspect(seen2))
    -- action menu lists legal actions with reasons for illegal ones
    local list = require("aiswarm.ui.actions").list(require("aiswarm.ui.actions").target("T-001"))
    local by = {}; for _, it in ipairs(list) do by[it.name] = it end
    t:eq(by.retry.legal, false); t:match(by.retry.reason, "finished"); t:eq(by.cancel.legal, true); t:eq(by.edit.legal, true)
  end },
  { id = "actions.commands_resolve_context_or_picker", tasks = { "SDD-052", "SDD-012" }, suites = { "core" }, isolated = true, run = function(t)
    need_snacks(t); ui.screen(80, 24)
    local root, A = ui.board_with_tasks(t, 2)
    pl.source_plugin()
    local ws = ui.open(t)
    V().select("T-002", nil, 2)
    vim.cmd("AISwarm inspect"); ui.flush()
    t:eq(select(1, V().target()), "T-002", "omitted id resolves to the workspace selection")
    vim.cmd("AISwarm report T-001"); ui.flush()
    local tid, _, tab = V().target(); t:eq(tid, "T-001"); t:eq(tab, "report")
    local seen = pl.capture_notify(function() vim.cmd("AISwarm inspect NOPE") end)
    t:match(seen[1].msg, "no such task")
    ws.close()
    -- without a workspace a picker opens for the omitted id
    vim.cmd("AISwarm output"); vim.wait(100)
    local picker = require("aiswarm.ui.picker").current
    t:ok(picker ~= nil and not picker.closed, "picker opened to resolve the target"); picker:close()
  end },
  -- ------------------------------------------------------------ SDD-053
  { id = "layout.resolver_is_total_and_matches_adr", tasks = { "SDD-053", "SDD-007" }, suites = { "core" }, run = function(t)
    local L = require("aiswarm.ui.layout")
    local seen = {}
    for w = 1, 200 do for h = 1, 100 do
      local m = L.resolve(w, h); t:ok(m == "wide" or m == "medium" or m == "narrow" or m == "minimal", ("valid mode at %dx%d"):format(w, h)); seen[m] = true
      local g = L.geometry(m, w, h)
      for k, v in pairs(g) do t:ok(v >= 1 or k == "tray", ("no invalid dimension %s=%s at %dx%d"):format(k, tostring(v), w, h)) end
    end end
    t:eq(L.resolve(110, 28), "wide"); t:eq(L.resolve(110, 27), "medium"); t:eq(L.resolve(109, 28), "medium"); t:eq(L.resolve(80, 24), "medium")
    t:eq(L.resolve(79, 24), "narrow"); t:eq(L.resolve(80, 23), "narrow"); t:eq(L.resolve(40, 12), "narrow"); t:eq(L.resolve(39, 12), "minimal"); t:eq(L.resolve(40, 11), "minimal")
    t:ok(seen.wide and seen.medium and seen.narrow and seen.minimal)
  end },
  { id = "layout.resize_preserves_navigation_state", tasks = { "SDD-053" }, suites = { "core" }, run = function(t)
    need_snacks(t); ui.screen(140, 45)
    local root, A = ui.board_with_tasks(t, 4)
    local ws = ui.open(t)
    t:eq(ws.mode, "wide")
    V().select("T-003", nil, 3); V().set_filter("task"); V().set_tab("output"); V().output.wrap = true
    ws.render_all(); ui.flush()
    ws.focus("inspector")
    -- 35x10 (minimal) is covered by the pure resolver test and the real-terminal SDD-098 evidence: this
    -- development build of Neovim aborts when floats are drawn on a headless grid that small.
    -- expected modes follow the interior (terminal minus border, cmdline and statusline): 100x30 → 98x26 medium,
    -- 80x24 → 78x20 narrow, 60x20 narrow, 42x14 → 40x10 minimal, 112x32 → 110x28 wide, 112x31 medium, 111x32 medium.
    local sizes = { { 100, 30, "medium" }, { 80, 24, "narrow" }, { 60, 20, "narrow" }, { 42, 14, "minimal" }, { 112, 32, "wide" }, { 112, 31, "medium" }, { 111, 32, "medium" }, { 140, 45, "wide" } }
    for _, s in ipairs(sizes) do
      ui.screen(s[1], s[2]); ws.relayout(); ui.flush()
      t:eq(ws.mode, s[3], ("mode at %dx%d"):format(s[1], s[2]))
      for name, win in pairs(ws.wins) do
        t:ok(win:valid(), name .. " valid at " .. s[1] .. "x" .. s[2])
        t:ok(vim.api.nvim_win_get_width(win.win) >= 1 and vim.api.nvim_win_get_height(win.win) >= 1, "no invalid dimensions")
      end
      t:eq(V().selected.task_id, "T-003", "selection survives " .. s[3]); t:eq(V().filter.text, "task"); t:eq(V().tab, "output"); t:eq(V().output.wrap, true)
      if s[3] ~= "minimal" then t:eq(ws.focus_name(), "inspector", "focus kept in " .. s[3]) end
      local cur = vim.api.nvim_get_current_win()
      t:ok(cur == (ws.win_of("inspector") or ws.win_of("tasks")), "focus not stolen by another window")
    end
    -- narrow: Backspace returns to tasks with selection intact; Enter navigates in
    ui.screen(60, 20); ws.relayout(); ui.flush()
    ui.keys("<BS>"); t:eq(ws.focus_name(), "tasks"); t:eq(V().selected.task_id, "T-003")
    ui.keys("<CR>"); t:eq(ws.focus_name(), "inspector")
  end },
  -- ------------------------------------------------------------ SDD-060
  { id = "picker.live_updates_keep_query", tasks = { "SDD-060" }, suites = { "core" }, isolated = true, run = function(t)
    need_snacks(t); ui.screen(80, 24)
    local root, A = ui.board_with_tasks(t, 3)
    local subs_before = #store()._subs
    local picker = require("aiswarm.ui.picker").pick()
    t:defer(function() if not picker.closed then picker:close() end end)
    vim.wait(200)
    picker.input:set("task 2")
    picker:find(); vim.wait(300)
    t:eq(picker.input:get(), "task 2")
    t:ok(#store()._subs == subs_before + 1, "picker subscribes while open")
    v3.cli_json(t, root, { "set", "T-002", "--expect-revision", "1", "--title", "task 2 renamed" })
    ui.refresh(t, A); vim.wait(400)
    t:eq(picker.input:get(), "task 2", "query preserved across live refresh")
    local found = false
    for _, item in ipairs(picker:items()) do if item.id == "T-002" and store().task("T-002").title == "task 2 renamed" then found = true end end
    t:ok(found, "rows refreshed with the new state")
    picker:close(); vim.wait(50)
    t:eq(#store()._subs, subs_before, "closing unsubscribes")
    -- a stale record is rejected by the shared action layer
    local actions = require("aiswarm.ui.actions")
    local stale = { board_id = store().board.board_id, task_id = "T-002", revision = 1, state = "queued" }
    local seen = pl.capture_notify(function() actions.run("retry", stale) end)
    t:ok(#seen >= 1, vim.inspect(seen))
  end },
  -- ------------------------------------------------------------ SDD-065
  { id = "firstuse.no_board_to_running_scheduler", tasks = { "SDD-065" }, suites = { "core" }, isolated = true, run = function(t)
    need_snacks(t); ui.screen(140, 45)
    t:defer(function() sb.tmux({ "kill-server" }) end)
    local dir = t:tmpdir("first"); sb.run({ "git", "init", "-q", dir }, { env = { PATH = vim.env.PATH, HOME = vim.env.HOME } })
    vim.env.AISWARM_ROOT = nil
    pl.unload(); local A = require("aiswarm")
    local cwd = vim.uv.cwd(); vim.cmd.cd(dir); t:defer(function() vim.cmd.cd(cwd) end)
    A.setup({ bin = sb.bin("aiswarm"), follow = false, register_server = false }); t:defer(function() require("aiswarm.project").close() end)
    local ws = ui.open(t)
    t:ok(not sb.exists(dir .. "/.aiswarm"), "opening created nothing")
    local text = ui.text(ws.buf("tasks"))
    t:match(text, "No aiswarm board"); t:match(text, "c   create a board"); t:match(text, "mock%s+available")
    ui.keys("c")
    t:wait(10000, function() return require("aiswarm.project").current ~= nil and require("aiswarm.project").current.schema == "v3" end, "board created from the keyboard")
    ui.refresh(t, A)
    t:ok(sb.exists(dir .. "/.aiswarm/board.json"))
    -- queue a task through the composer (mock is the default provider)
    ui.keys("n"); vim.wait(100)
    local cbuf = vim.api.nvim_get_current_buf()
    t:ok(vim.api.nvim_buf_get_name(cbuf):match("^aiswarm://compose"), "composer opened")
    t:match(ui.lines(cbuf, 1, 2)[1], "Provider:%s+mock")
    vim.api.nvim_buf_set_lines(cbuf, 7, -1, false, { "say hello" })
    require("aiswarm.ui.composer").submit(cbuf)
    t:wait(10000, function() return store().task("T-001") ~= nil end, "task queued")
    ui.flush()
    t:match(ui.text(ws.buf("tasks")), "scheduler stopped: queued tasks wait", "explains why work waits")
    ui.keys("S")
    t:wait(15000, function() return store().scheduler.state == "running" end, "scheduler started from the keyboard")
    ui.flush(); t:ok(not ui.text(ws.buf("tasks")):match("scheduler stopped"))
    -- disconnect keeps cached data with age and a reconnect affordance
    store().set_connection({ state = "offline", error = "backend unreachable" }); ui.flush()
    local banner = ui.lines(ws.buf("tasks"), 0, 1)[1]
    t:match(banner, "offline"); t:match(banner, "cached %d+s ago"); t:match(banner, "Ctrl%-r")
    t:ok(store().task("T-001") ~= nil, "cached tasks retained")
  end },
  -- ------------------------------------------------------------ SDD-066
  { id = "activity.feed_filters_bounds_and_follow", tasks = { "SDD-066" }, suites = { "core", "performance" }, run = function(t)
    need_snacks(t); ui.screen(140, 45)
    local root, A = ui.board_with_tasks(t, 2)
    local ws = ui.open(t)
    local S = store()
    S.apply_activity({ event_id = "l1", ts = "2026-09-14T14:32:05Z", task_id = "T-001", kind = "lifecycle", level = "info", text = "started", source = "backend", provenance = "backend" })
    S.apply_activity({ event_id = "p1", ts = "2026-09-14T14:32:06Z", task_id = "T-002", kind = "progress", level = "info", text = "Updated login helper text", source = "worker", provenance = "worker_report" })
    S.apply_activity({ event_id = "h1", ts = "2026-09-14T14:32:07Z", task_id = "T-001", kind = "heartbeat", level = "debug", text = "alive", hidden = true })
    S.apply_activity({ event_id = "o1", ts = "2026-09-14T14:32:07Z", task_id = "T-001", kind = "output", level = "debug", text = "raw line", hidden = true })
    S.apply_activity({ event_id = "e1", ts = "2026-09-14T14:32:08Z", task_id = "T-001", kind = "lifecycle", level = "error", text = "failed: exit 1", source = "backend" })
    ui.flush()
    local text = ui.text(ws.buf("activity"))
    t:match(text, "14:32:05%s+T%-001"); t:match(text, "Updated login helper"); t:ok(not text:find("alive") and not text:find("raw line"), "heartbeat/raw output hidden by default")
    require("aiswarm.ui.activity").toggle_verbose(); ui.flush()
    t:ok(ui.text(ws.buf("activity")):find("alive"), "queryable when verbose"); require("aiswarm.ui.activity").toggle_verbose(); ui.flush()
    -- scroll up: following pauses, new events do not move the cursor
    ws.focus("activity")
    local awin = ws.win_of("activity")
    vim.api.nvim_win_set_cursor(awin, { 2, 0 }); vim.api.nvim_exec_autocmds("CursorMoved", { buffer = ws.buf("activity") }); ui.flush()
    t:eq(V().feed.follow, false)
    for i = 1, 5 do S.apply_activity({ event_id = "n" .. i, ts = "t", task_id = "T-002", kind = "progress", level = "info", text = "step " .. i }) end
    ui.flush()
    t:eq(vim.api.nvim_win_get_cursor(awin)[1], 2, "cursor did not jump"); t:eq(V().feed.unread, 5)
    ui.keys("f"); t:eq(V().feed.follow, true); t:eq(V().feed.unread, 0)
    -- repeated previews coalesce with an honest count; flood stays bounded
    for _ = 1, 4 do S.apply_activity({ event_id = "r" .. vim.uv.hrtime(), ts = "t", task_id = "T-002", kind = "output", level = "info", text = "same preview" }) end
    ui.flush(); t:match(ui.text(ws.buf("activity")), "same preview%s+×4")
    for i = 1, 2500 do S.apply_activity({ event_id = "f" .. i, ts = "t", task_id = "T-001", kind = "progress", level = "info", text = "flood " .. i }) end
    t:ok(#S.activity.records <= S.LIMITS.activity_records); t:ok(S.activity.bytes <= S.LIMITS.activity_bytes)
    ui.flush(); t:match(ui.text(ws.buf("activity")), "older records evicted")
    t:eq(require("aiswarm.ui.render").stats.renders < 60, true, "burst rendering coalesced: " .. require("aiswarm.ui.render").stats.renders)
  end },
  -- ------------------------------------------------------------ SDD-067
  { id = "notify.dedupe_bursts_and_no_storm", tasks = { "SDD-067" }, suites = { "core" }, run = function(t)
    pl.unload(); local A = require("aiswarm")
    A.config.notify = { failed = true, completed = true, input_required = true, progress = false, started = false }
    local N = require("aiswarm.notify"); N.WINDOW_MS = 100
    local S = store(); S.reset(); N.attach(); t:defer(function() N.detach() end)
    local snap = fx.snapshot(4)
    local toasts = pl.capture_notify(function()
      S.apply_snapshot(snap)  -- history at attach: no toasts
      vim.wait(200)
    end)
    t:eq(#toasts, 0, "reconnect/attach history produces no toast")
    toasts = pl.capture_notify(function()
      local done = vim.tbl_extend("force", snap.tasks[2], { state = "succeeded", outcome = { finished_at = "2026-09-14T02:00:00Z", exit_code = 0 } })
      S.apply_control({ event_id = "push:1", type = "task.finished", task = done, ids = { "T-002" } })
      S.apply_control({ event_id = "stream:1", type = "task.finished", task = done, ids = { "T-002" } }) -- same completion via another channel
      local orphan = vim.tbl_extend("force", snap.tasks[1], { state = "failed", outcome = { finished_at = "2026-09-14T02:00:01Z", reason = "orphaned" } })
      S.apply_control({ event_id = "s:2", type = "task.finished", task = orphan, ids = { "T-001" } })
      for i = 1, 200 do S.apply_activity({ event_id = "prog" .. i, ts = "t", task_id = "T-003", kind = "progress", level = "info", text = "p" .. i }) end
      vim.wait(300)
    end)
    t:eq(#toasts, 1, "one aggregated toast for the burst: " .. vim.inspect(vim.tbl_map(function(x) return x.msg end, toasts)))
    t:match(toasts[1].msg, "✓ T%-002"); t:match(toasts[1].msg, "✗ T%-001 orphaned")
    t:eq(N.stats.toasts, 1, "no second toast for the duplicate completion"); t:eq(#N.pending, 0, "nothing left to toast: " .. vim.inspect(N.pending))
    t:ok(S.attention["T-001"] and not S.attention["T-001"].acknowledged, "attention persists until viewed")
    local before = S.unacknowledged(); S.acknowledge("T-001"); t:eq(S.unacknowledged(), before - 1, "viewing acknowledges only that task")
  end },
  -- ------------------------------------------------------------ SDD-202
  { id = "workspace.sticky_winbars_and_focus_chrome", tasks = { "SDD-202" }, suites = { "core" }, isolated = true, run = function(t)
    pl.unload()
    local A = require("aiswarm")
    local S = store(); S.reset(); local Vs = V(); Vs.reset()
    require("aiswarm.ui.highlights").ensure()
    S.apply_snapshot(fx.snapshot(4))
    Vs.select("T-001", nil, 1)
    local ws = require("aiswarm.ui.workspace")
    -- Verify winbar formatting across panes, pinning, and `%` escaping
    local t1 = S.task("T-001"); t1.title = "100% safe winbar"
    local wb_tasks = ws.pane_winbar("tasks", 50, true)
    t:match(wb_tasks, "%[1%] TASKS")
    t:match(wb_tasks, "AISwarmWinBarActive")
    Vs.pin()
    local wb_insp = ws.pane_winbar("inspector", 100, true)
    t:match(wb_insp, "%[2%] T%-001")
    t:match(wb_insp, "100%%%% safe")
    t:match(wb_insp, "AISwarmTabActive")
    t:match(wb_insp, "%[Overview%]")
    Vs.pin()
    -- Wire 3 real Neovim windows into ws.wins to exercise focus contrast + inspector scrolling without Snacks
    local bufs = {}
    for _, n in ipairs({ "tasks", "inspector", "activity" }) do
      bufs[n] = vim.api.nvim_create_buf(false, true)
      ws.bufs[n] = bufs[n]
    end
    local wins = {}
    for i, n in ipairs({ "tasks", "inspector", "activity" }) do
      local w = vim.api.nvim_open_win(bufs[n], i == 1, { relative = "editor", row = 1, col = (i - 1) * 32 + 1, width = 30, height = 10, border = "rounded" })
      wins[n] = w
      ws.wins[n] = { win = w, buf = bufs[n], valid = function(self) return vim.api.nvim_win_is_valid(self.win) end }
      t:defer(function() pcall(vim.api.nvim_win_close, w, true) end)
    end
    ws.layout = { closed = false, root = { valid = function() return false end, opts = {} } }
    t:defer(function() ws.layout = nil; ws.wins = {}; ws.bufs = {} end)
    Vs.focus = "tasks"
    ws.apply_focus_chrome()
    t:match(vim.wo[wins.tasks].winhighlight, "FloatBorder:AISwarmBorderActive")
    t:match(vim.wo[wins.inspector].winhighlight, "FloatBorder:AISwarmBorderDim")
    t:match(vim.wo[wins.inspector].winbar, "%[2%] T%-001")
    ws.focus("inspector")
    t:eq(vim.api.nvim_get_current_win(), wins.inspector)
    t:match(vim.wo[wins.inspector].winhighlight, "FloatBorder:AISwarmBorderActive")
    t:match(vim.wo[wins.tasks].winhighlight, "FloatBorder:AISwarmBorderDim")
    -- Inspector buffer has no 4-line scrolling header: scrolling Output preserves winbar identity & active tab
    local I = require("aiswarm.ui.inspector")
    local lines_500 = {}
    for i = 1, 550 do lines_500[i] = "log line " .. i end
    local tgt_task, tgt_attempt = Vs.target()
    local att1 = tgt_attempt and S.attempt(tgt_attempt) or S.current_attempt("T-001")
    local out_path = I.paths(t1, att1).stdout
    I.loaded["output:stdout:" .. tostring(tgt_task) .. ":" .. tostring(tgt_attempt)] = { status = "content", path = out_path, lines = lines_500, loaded_at = vim.uv.now() }
    Vs.set_tab("output")
    I.render()
    local first_buf_line = vim.api.nvim_buf_get_lines(bufs.inspector, 0, 1, false)[1]
    t:match(first_buf_line, "^Output · stdout", "inspector buffer starts directly with Output body, no 4-line header")
    vim.api.nvim_win_set_cursor(wins.inspector, { 500, 0 })
    t:match(vim.wo[wins.inspector].winbar, "T%-001")
    t:match(vim.wo[wins.inspector].winbar, "%[Output%]")
  end },
  -- ------------------------------------------------------------ SDD-203
  { id = "workspace.fleet_telemetry_gauge_and_cost", tasks = { "SDD-203" }, suites = { "core" }, isolated = true, run = function(t)
    pl.unload()
    local A = require("aiswarm")
    local T = require("aiswarm.ui.text")
    local S = store(); S.reset(); local Vs = V(); Vs.reset()
    local ws = require("aiswarm.ui.workspace")
    t:eq(T.gauge(2, 3, 3, T.ICONS.unicode), "[██░] 2/3")
    t:eq(T.gauge(2, 3, 3, T.ICONS.ascii), "[##.] 2/3")
    t:eq(T.gauge(1, nil, 3), "[?] 1/?")
    local snap = fx.snapshot(6)
    S.apply_snapshot(snap)
    t:eq(S.session_cost(), nil, "cost is nil when not reported by attempts")
    snap.attempts[1].usage = { cost_usd = 0.15 }
    snap.attempts[2].usage = { cost_usd = 0.27 }
    S.apply_snapshot(snap)
    t:ok(math.abs((S.session_cost() or 0) - 0.42) < 1e-6, "aggregates reported attempt costs")
    for _, icon_mode in ipairs({ "unicode", "ascii" }) do
      A.config.ui.icons = icon_mode
      for _, dims in ipairs({ { 40, 12 }, { 80, 24 }, { 140, 40 } }) do
        local L = require("aiswarm.ui.layout")
        ui.screen(dims[1], dims[2])
        local iw, ih = L.interior(A.config.ui)
        ws.dims = { w = iw, h = ih }
        ws.mode = L.resolve(iw, ih)
        local budget = math.max(8, iw - 4)
        local title = ws.format_title(budget)
        local footer = ws.hints(math.max(8, iw - 6))
        t:ok(T.width(title) <= budget, ("title fits %dx%d (%s): %s"):format(dims[1], dims[2], icon_mode, title))
        t:ok(T.width(footer) <= iw - 2, ("footer fits %dx%d (%s): %s"):format(dims[1], dims[2], icon_mode, footer))
        if icon_mode == "ascii" then
          t:ok(not title:find("[\128-\255]"), "ascii title has zero non-ASCII bytes: " .. title)
          for _, pane in ipairs({ "tasks", "inspector", "activity" }) do
            local wb = ws.pane_winbar(pane, 80, true)
            t:ok(not wb:find("[\128-\255]"), "ascii winbar (" .. pane .. ") has zero non-ASCII bytes: " .. wb)
          end
        end
      end
    end
  end },
  -- ------------------------------------------------------------ SDD-204
  { id = "workspace.motion_loop_full_row_cards_and_cache_pruning", tasks = { "SDD-204" }, suites = { "core" }, isolated = true, run = function(t)
    pl.unload()
    local A = require("aiswarm")
    local S = store(); S.reset(); local Vs = V(); Vs.reset()
    local tasks_ui = require("aiswarm.ui.tasks")
    local ws = require("aiswarm.ui.workspace")
    local snap = fx.snapshot(6)
    snap.attempts[1].config.isolation_info = { mode = "worktree", branch = "feat/auth" }
    snap.tasks[1].health = { message = "running tests" }
    S.apply_snapshot(snap)
    Vs.select("T-001", nil, 1)
    -- motion = false -> zero timer wakeups
    A.config.ui.motion = false
    local buf = vim.api.nvim_create_buf(false, true)
    ws.bufs.tasks = buf
    local w = vim.api.nvim_open_win(buf, true, { relative = "editor", row = 1, col = 1, width = 76, height = 20 })
    ws.wins.tasks = { win = w, buf = buf, valid = function(self) return vim.api.nvim_win_is_valid(self.win) end }
    ws.layout = { closed = false, root = { valid = function() return false end, opts = {} } }
    t:defer(function() ws.stop_motion_timer(); pcall(vim.api.nvim_win_close, w, true); ws.layout = nil; ws.wins = {}; ws.bufs = {} end)
    ws.sync_motion_timer()
    t:eq(ws.has_motion_timer(), false, "no timer created when motion = false")
    vim.wait(160)
    t:eq(ws.stats.motion_ticks, 0)
    -- motion = true with running tasks -> animates spinner and stops cleanly on close or when running == 0
    A.config.ui.motion = true
    ws.sync_motion_timer()
    t:eq(ws.has_motion_timer(), true, "motion timer started when open + visible + running > 0")
    t:wait(600, function() return ws.stats.motion_ticks >= 2 end, "spinner ticker fires")
    local lines0 = tasks_ui.build(S, Vs, { width = 76, motion = true })
    local T = require("aiswarm.ui.text")
    T.set_lines(buf, tasks_ui.ns, lines0)
    local marks = vim.api.nvim_buf_get_extmarks(buf, tasks_ui.ns, 0, -1, { details = true })
    local found_hl_eol = 0
    for _, m in ipairs(marks) do
      if m[4].hl_group == "AISwarmRowSelected" and m[4].hl_eol then found_hl_eol = found_hl_eol + 1 end
    end
    t:eq(found_hl_eol, 2, "selected task primary + secondary lines carry AISwarmRowSelected hl_eol extmark")
    local text = table.concat(vim.tbl_map(function(l) return l[1] end, lines0), "\n")
    t:match(text, "feat/auth", "worktree branch badge rendered on wide layout")
    t:match(text, "┃", "left-edge accent bar rendered")
    -- Removing tasks from store prunes tasks._rows
    local before_cache = vim.tbl_count(tasks_ui._rows)
    t:ok(before_cache >= 6)
    local snap_small = fx.snapshot(2)
    S.apply_snapshot(snap_small)
    tasks_ui.build(S, Vs, { width = 76, motion = true })
    t:eq(vim.tbl_count(tasks_ui._rows), 2, "deleted task ids evicted from tasks._rows")
    -- Zero running tasks stops motion timer
    for _, tk in pairs(S.tasks) do tk.state = "succeeded"; tk.display = "Succeeded" end
    S._cache = {}
    ws.sync_motion_timer()
    t:eq(ws.has_motion_timer(), false, "motion timer stops immediately when running == 0")
    -- Also verify on_close() stops an active motion timer
    S.tasks["T-001"].state = "running"; S._cache = {}
    ws.sync_motion_timer(); t:eq(ws.has_motion_timer(), true)
    ws._released = false; ws.on_close()
    t:eq(ws.has_motion_timer(), false, "on_close() stops motion timer cleanly")
  end },
  -- ------------------------------------------------------------ SDD-205
  { id = "workspace.attention_escalation_badges_and_jumps", tasks = { "SDD-205" }, suites = { "core" }, isolated = true, run = function(t)
    pl.unload()
    local A = require("aiswarm")
    local S = store(); S.reset(); local Vs = V(); Vs.reset()
    local tasks_ui = require("aiswarm.ui.tasks")
    local ws = require("aiswarm.ui.workspace")
    S.apply_snapshot(fx.snapshot(12))   -- running: T-001, T-007; failed: T-004, T-010
    local c0 = S.counts()
    t:eq(c0.attention, 2); t:eq(c0.running, 2); t:eq(c0.states.running, 2)
    -- (a) input_required escalates a running task immediately; t.state stays truthful
    local t1 = S.task("T-001")
    t1.health = { input_required = { request_id = "req-1", prompt = "approve?" }, activity_at = "2026-09-14T02:00:00Z" }
    S.emit({ kind = "health", ids = { "T-001" } })
    local c1 = S.counts()
    t:eq(c1.attention, 3, "input_required moves the task into ATTENTION"); t:eq(c1.running, 1); t:eq(c1.states.running, 2, "state counts stay truthful")
    t:eq(t1.state, "running"); t:eq(S.attention["T-001"].reason, "input_required"); t:eq(S.attention["T-001"].acknowledged, false)
    -- stale telemetry escalates too, and sorts after input requests and failures
    local t7 = S.task("T-007")
    t7.health = { stale = true, stale_for_s = 30, heartbeat_at = "2026-09-14T01:59:00Z" }
    S.emit({ kind = "health", ids = { "T-007" } })
    t:eq(S.counts().attention, 4)
    local order = vim.tbl_map(function(x) return x.id end, S.grouped({ group = "all", text = "" }).groups.attention)
    t:eq(order[1], "T-001", "input request ranks first: " .. table.concat(order, ","))
    t:eq(order[#order], "T-007", "stale ranks last: " .. table.concat(order, ","))
    -- acknowledgement survives re-emits of the same episode; a new request raises it again
    S.acknowledge("T-001"); S.emit({ kind = "health", ids = { "T-001" } })
    t:eq(S.attention["T-001"].acknowledged, true, "same episode keeps acknowledgement")
    t1.health.input_required = { request_id = "req-2" }; S.emit({ kind = "health", ids = { "T-001" } })
    t:eq(S.attention["T-001"].acknowledged, false, "new input request re-raises attention")
    -- sub-badges on attention rows
    local text = table.concat(vim.tbl_map(function(l) return l[1] end, tasks_ui.build(S, Vs, { width = 90, motion = false })), "\n")
    t:match(text, "%[INPUT%]"); t:match(text, "%[STALE%]"); t:match(text, "%[FAILED%]")
    -- (c) ]a / [a cycle attention tasks, expand a collapsed group, and move the cursor
    local buf = vim.api.nvim_create_buf(false, true)
    ws.bufs.tasks = buf
    local w = vim.api.nvim_open_win(buf, true, { relative = "editor", row = 1, col = 1, width = 90, height = 40 })
    ws.wins.tasks = { win = w, buf = buf, valid = function(self) return vim.api.nvim_win_is_valid(self.win) end }
    ws.layout = { closed = false, root = { valid = function() return false end, opts = {} } }
    ws.mode = "wide"
    local project = require("aiswarm.project")
    local prev_project = project.current
    project.current = { root = "/fixture/project/.aiswarm", schema = "v3" }
    S.connection.state = "live"
    t:defer(function() project.current = prev_project; ws.stop_motion_timer(); pcall(vim.api.nvim_win_close, w, true); ws.layout = nil; ws.wins = {}; ws.bufs = {} end)
    local attn = vim.tbl_map(function(x) return x.id end, S.grouped(Vs.filter).groups.attention)
    Vs.select("T-002", nil); Vs.collapsed.attention = true
    t:eq(ws.jump_attention(1), attn[1], "]a from outside the group selects the first attention task")
    t:eq(Vs.collapsed.attention, false, "collapsed ATTENTION group expanded")
    t:eq(ws.rowmap[vim.api.nvim_win_get_cursor(w)[1]].task_id, attn[1], "cursor on the selected row")
    t:eq(ws.jump_attention(1), attn[2])
    t:eq(ws.jump_attention(-1), attn[1])
    t:eq(ws.jump_attention(-1), attn[#attn], "[a wraps to the last attention task")
    -- (b) clearing input_required / stale returns tasks to RUNNING
    t1.health.input_required = nil; S.emit({ kind = "health", ids = { "T-001" } })
    t7.health.stale = false; S.emit({ kind = "health", ids = { "T-007" } })
    local c2 = S.counts()
    t:eq(c2.attention, 2, "cleared health returns to RUNNING"); t:eq(c2.running, 2)
    t:eq(S.attention["T-001"], nil); t:eq(S.attention["T-007"], nil)
    -- no attention tasks -> quiet notice
    for _, id in ipairs({ "T-004", "T-010" }) do S.task(id).state = "succeeded" end
    S._refresh_attention(); S.emit({ kind = "control" })
    local notes = pl.capture_notify(function() t:eq(ws.jump_attention(1), nil) end)
    t:ok(#notes >= 1 and tostring(notes[1].msg or notes[1]):find("no attention tasks", 1, true), "quiet notice: " .. vim.inspect(notes))
  end },
  -- ------------------------------------------------------------ SDD-209
  { id = "activity.pin_scope_attempt_filter_gutters_and_medium_feed", tasks = { "SDD-209" }, suites = { "core" }, run = function(t)
    need_snacks(t); ui.screen(140, 45)
    local root, A = ui.board_with_tasks(t, 3, { name = "feed" })
    A.refresh = function(cb) if cb then cb(nil, "fixture-backed") end end
    local ws = ui.open(t)
    local S, Vs = store(), V()
    local OLD, NEW = "aaaaaaaa-0000-4000-8000-000000000001", "bbbbbbbb-0000-4000-8000-000000000002"
    S.attempts[OLD] = { attempt_id = OLD, task_id = "T-001", ordinal = 1, state = "failed" }
    S.attempts[NEW] = { attempt_id = NEW, task_id = "T-001", ordinal = 2, state = "running" }
    S.task("T-001").current_attempt_id = NEW; S.task("T-001").attempts = { OLD, NEW }
    local n = 0
    local function rec(task, aid, kind, level, text)
      n = n + 1
      S.apply_activity({ event_id = "feed-" .. n, ts = ("2026-09-14T00:00:%02dZ"):format(n), task_id = task, attempt_id = aid, kind = kind, level = level, text = text })
    end
    rec("T-001", OLD, "progress", "info", "old attempt work")
    rec("T-001", NEW, "progress", "info", "new attempt work")
    rec("T-001", NEW, "error", "error", "new attempt boom")
    rec("T-002", nil, "lifecycle", "info", "other task started")
    ui.flush()
    -- (a) p in the Activity tray pins the feed, never the inspector
    Vs.select("T-001", nil); ws.focus("activity"); ui.flush()
    t:eq(Vs.pinned, nil)
    ui.keys("p"); ui.flush()
    t:eq(Vs.feed.pinned and Vs.feed.pinned.task_id, "T-001", "p pins the feed"); t:eq(Vs.pinned, nil, "inspector pin untouched")
    local text = ui.text(ws.buf("activity"))
    t:match(text, "pinned to T%-001 · all attempts"); t:ok(not text:find("other task started", 1, true), "pinned feed hides other tasks")
    t:match(text, "old attempt work"); t:match(text, "new attempt work")
    ui.keys("a"); ui.flush()
    text = ui.text(ws.buf("activity"))
    t:match(text, "attempt #2"); t:ok(not text:find("old attempt work", 1, true), "a narrows the pinned feed to the current attempt")
    ui.keys("a"); ui.keys("p"); ui.flush()
    t:eq(Vs.feed.pinned, nil, "p again unpins")
    -- severity gutters: the error record carries a coloured bar
    local gut = false
    for _, m in ipairs(vim.api.nvim_buf_get_extmarks(ws.buf("activity"), -1, 0, -1, { details = true })) do
      if m[3] == 0 and m[4].hl_group == "AISwarmFailed" then gut = true end
    end
    t:ok(gut, "error record has an AISwarmFailed gutter at column 0")
    t:match(ui.text(ws.buf("activity")), "┃")
    -- (b) attempt:<id> (unique prefix accepted) filters the feed to that attempt
    local orig_input = vim.ui.input
    t:defer(function() vim.ui.input = orig_input end)
    vim.ui.input = function(_, cb) cb("attempt:aaaaaaaa") end
    require("aiswarm.ui.activity").prompt_filter(); ui.flush()
    text = ui.text(ws.buf("activity"))
    t:match(text, "old attempt work"); t:ok(not text:find("new attempt", 1, true) and not text:find("other task", 1, true), "only attempt " .. OLD)
    t:eq(Vs.feed.filters.attempt_id, OLD)
    vim.ui.input = function(_, cb) cb("") end
    require("aiswarm.ui.activity").prompt_filter(); ui.flush()
    -- (d) a in the inspector Activity tab: single attempt vs all attempts
    ws.inspect("T-001", nil, "activity"); ui.flush()
    text = ui.text(ws.buf("inspector"))
    t:match(text, "attempt #2"); t:ok(not text:find("old attempt work", 1, true))
    ui.keys("a"); ui.flush()
    text = ui.text(ws.buf("inspector"))
    t:match(text, "all attempts"); t:match(text, "old attempt work"); t:match(text, "new attempt work")
    ui.keys("a"); ui.flush()
    -- (c) medium layout: :AISwarm activity shows the combined all-agents feed
    ui.screen(100, 30); ws.relayout(); ui.flush()   -- interior ≥ 80×24: medium (the plan's 90×26 resolves to narrow)
    t:eq(ws.mode, "medium")
    require("aiswarm.ui").activity(); ui.flush()
    text = ui.text(ws.buf("inspector"))
    t:match(text, "Combined: All agents"); t:match(text, "T%-001%s+%S+%s+error"); t:match(text, "T%-002%s+%S+%s+lifecycle")
    -- Enter on a feed row inspects that task's own activity
    local row; for i, r in pairs(require("aiswarm.ui.inspector").rows) do if r.feed and r.task_id == "T-002" then row = i end end
    t:ok(row, "combined feed rows are actionable")
    ws.focus("inspector"); vim.api.nvim_win_set_cursor(ws.win_of("inspector"), { row, 0 }); ui.keys("<CR>"); ui.flush()
    t:eq(Vs.target(), "T-002"); t:eq(Vs.feed.medium_combined, false)
    t:ok(not ui.text(ws.buf("inspector")):find("Combined", 1, true), "task-scoped activity after Enter")
  end },
  -- ------------------------------------------------------------ SDD-211
  { id = "actions.palette_ascii_and_key_contract", tasks = { "SDD-211" }, suites = { "core" }, run = function(t)
    need_snacks(t); ui.screen(140, 45)
    local root, A = ui.board_with_tasks(t, 2, { name = "pal" })
    A.refresh = function(cb) if cb then cb(nil, "fixture-backed") end end
    local ws = ui.open(t)
    local S = store()
    local actions = require("aiswarm.ui.actions")
    -- (a) palette: three categories, legal vs disabled with reasons, per state
    local function palette_for(id, state)
      S.task(id).state = state; S._cache = {}
      actions.menu(actions.target(id))
      local p = actions.last_palette
      return table.concat(vim.tbl_map(function(l) return l[1] end, p.lines), "\n"), p
    end
    local text, p = palette_for("T-001", "queued")
    t:match(text, "T%-001 · queued"); t:match(text, " Navigation"); t:match(text, " Execution Control"); t:match(text, " Workspace")
    t:match(text, "%[e%]%s+Edit queued task\n"); t:match(text, "Retry  %(only finished tasks can be retried%)")
    local illegal_hl = false
    for _, m in ipairs(vim.api.nvim_buf_get_extmarks(p.buf, -1, 0, -1, { details = true })) do if m[4].hl_group == "AISwarmHint" then illegal_hl = true end end
    t:ok(illegal_hl, "disabled reasons styled as hints")
    t:eq(p.rows[vim.api.nvim_win_get_cursor(p.win.win)[1]].legal, true, "cursor starts on a legal action")
    ui.keys("q"); t:ok(not p.win:valid(), "q closes without acting")
    text = palette_for("T-001", "running")
    t:match(text, "T%-001 · running"); t:match(text, "Edit queued task  %(only queued tasks can be edited%)"); t:ok(text:find("%[x%]%s+Cancel\n"), "cancel legal while running")
    ui.keys("<Esc>")
    text = palette_for("T-001", "failed")
    t:ok(text:find("%[r%]%s+Retry\n"), "retry legal when failed"); t:match(text, "Cancel  %(T%-001 is already failed%)")
    -- keycap runs directly (y copies the id); illegal keycap warns and does nothing
    ui.keys("y"); vim.wait(50)
    t:ok(not actions.last_palette.win:valid(), "palette closed"); t:eq(vim.fn.getreg('"'), "T-001", "keycap ran copy_id")
    palette_for("T-001", "failed")
    local seen = pl.capture_notify(function() ui.keys("x"); vim.wait(50) end)
    t:match(seen[1].msg, "already failed")
    -- Enter on a row runs it
    palette_for("T-002", "queued")
    local pal = actions.last_palette
    for row, it in pairs(pal.rows) do if it.name == "output" then vim.api.nvim_win_set_cursor(pal.win.win, { row, 0 }) end end
    ui.keys("<CR>"); vim.wait(50); ui.flush()
    t:eq(select(3, V().target()), "output", "Enter ran the highlighted action"); t:eq(V().target(), "T-002")
    -- (b) icons = "ascii": no non-ASCII bytes in panes, winbars, title, footer, statusline, toasts
    A.config.ui.icons = "ascii"; t:defer(function() A.config.ui.icons = "unicode" end)
    S.task("T-001").state = "succeeded"; S.task("T-002").state = "queued"; S._cache = {}
    ws.inspect("T-001", nil, "overview"); ws.render_all(); ui.flush()
    local function ascii(label, str) t:ok(not tostring(str):find("[\128-\255]"), label .. " is ASCII: " .. tostring(str)) end
    for _, name in ipairs({ "tasks", "inspector", "activity" }) do
      ascii(name .. " pane", ui.text(ws.buf(name)))
      local w = ws.win_of(name); if w then ascii(name .. " winbar", vim.wo[w].winbar) end
    end
    ascii("title", ws.layout.root.opts.title); ascii("footer", ws.layout.root.opts.footer)
    S.scheduler.paused = true; S.set_connection({ state = "reconnecting" }); S._cache = {}
    ascii("statusline", A.statusline()); t:match(A.statusline(), "^P %.%.%. R:")
    S.scheduler.paused = false; S.set_connection({ state = "live" })
    local N = require("aiswarm.notify")
    N.WINDOW_MS = 10
    local toasts = pl.capture_notify(function()
      N.on_task({ id = "T-009", state = "failed", outcome = { reason = "exit 1", finished_at = "a" } }, nil)
      N.on_task({ id = "T-010", state = "succeeded", outcome = { finished_at = "b" } }, nil)
      vim.wait(100)
    end)
    t:ok(#toasts >= 1); for _, m in ipairs(toasts) do ascii("toast", m.msg) end
    t:match(toasts[1].msg, "x T%-009 exit 1"); t:match(toasts[1].msg, "%+ T%-010")
    A.config.ui.icons = "unicode"
    -- (c) key contract: every key the footer advertises has a buffer mapping in that pane
    local ALIAS = { Enter = "<CR>", Tab = "<Tab>", Backspace = "<BS>", BS = "<BS>", Esc = "<Esc>", ["Tab/M-1..3"] = { "<Tab>", "<M-1>", "<M-2>", "<M-3>" },
      ["[ ]"] = { "[", "]" }, ["n N"] = { "n", "N" } }
    local function check(pane, variant)
      local buf = ws.buf(pane)
      -- split on runs of 3 spaces: "<keys> <label>"
      for chunk in (variant .. "   "):gmatch("(.-)   ") do
        chunk = vim.trim(chunk)
        if chunk ~= "" then
          local k = chunk:match("^(%[ %])") or chunk:match("^(%]a %[a)") or chunk:match("^(n N)") or chunk:match("^(%S+)")
          local lhs = ALIAS[k] or (k == "]a [a" and { "]a", "[a" }) or k
          for _, one in ipairs(type(lhs) == "table" and lhs or { lhs }) do
            local m = vim.fn.maparg(one, "n", false, true)
            t:ok(m and m.buffer == 1, ("%s footer advertises %q (from %q) with a handler"):format(pane, one, chunk))
          end
        end
      end
    end
    S.task("T-001").state = "failed"; S._cache = {}
    for _, pane in ipairs({ "tasks", "inspector", "activity" }) do
      ws.focus(pane); ui.flush()
      if pane == "inspector" then
        for _, tab in ipairs({ "overview", "output", "activity" }) do V().set_tab(tab); ws.render_all(); ui.flush(); check(pane, ws.hint_variants()[1]) end
      else
        check(pane, ws.hint_variants()[1])
      end
    end
  end },
  -- ------------------------------------------------------------ SDD-212
  { id = "lifecycle.debounced_picker_async_results_and_bounded_caches", tasks = { "SDD-212" }, suites = { "core" }, isolated = true, run = function(t)
    need_snacks(t); ui.screen(140, 45)
    local root, A = ui.board_with_tasks(t, 4, { name = "bounds" })
    A.refresh = function(cb) if cb then cb(nil, "fixture-backed") end end
    local S = store()
    -- (a) 200 health events in ~500 ms coalesce into a handful of finder runs; cursor stays on its task
    local P = require("aiswarm.ui.picker")
    local picker = P.pick()
    t:defer(function() if not picker.closed then picker:close() end end)
    t:wait(2000, function() return #picker:items() == 4 end, "picker populated")
    for i, it in ipairs(picker:items()) do if it.id == "T-003" then picker.list:move(i, true) end end
    vim.wait(50)
    t:eq(picker:current().id, "T-003")
    local finds0 = P.stats.finds
    for i = 1, 200 do
      S.emit({ kind = "health", ids = { "T-00" .. (i % 4 + 1) } })
      if i % 40 == 0 then vim.wait(100) end
    end
    vim.wait(900)
    local runs = P.stats.finds - finds0
    t:ok(runs >= 1 and runs <= 3, "finder runs for 200 events: " .. runs)
    t:eq(picker:current().id, "T-003", "cursor preserved on the same task id")
    picker:close(); vim.wait(50)
    -- (b) results: zero synchronous fs_stat on the command path; missing files dropped asynchronously
    local Res = require("aiswarm.ui.results")
    local sync_stats = 0
    local orig_stat = vim.uv.fs_stat
    vim.uv.fs_stat = function(path, cb) if cb == nil then sync_stats = sync_stats + 1 end return orig_stat(path, cb) end
    local adir = t:tmpdir("reports")
    local a_ok = { attempt_id = "11111111-0000-4000-8000-000000000001", task_id = "T-001", ordinal = 1, state = "succeeded", report = { status = "complete" }, paths = { report = adir .. "/ok.md" } }
    local a_gone = { attempt_id = "22222222-0000-4000-8000-000000000002", task_id = "T-002", ordinal = 1, state = "succeeded", report = { status = "complete" }, paths = { report = adir .. "/gone.md" } }
    sb.write(a_ok.paths.report, "# ok\n")
    S.attempts[a_ok.attempt_id], S.attempts[a_gone.attempt_id] = a_ok, a_gone; S._cache = {}
    local rp = Res.pick()
    vim.uv.fs_stat = orig_stat
    t:defer(function() if rp and not rp.closed then rp:close() end end)
    t:eq(sync_stats, 0, "results.pick() opened without synchronous fs_stat")
    t:wait(2000, function() return (Res.stats.resolved or 0) >= 1 end, "async verification finished")
    local files = vim.tbl_map(function(it) return it.file end, Res._items)
    t:ok(vim.tbl_contains(files, a_ok.paths.report) and not vim.tbl_contains(files, a_gone.paths.report), "missing report dropped: " .. vim.inspect(files))
    rp:close(); vim.wait(50)
    S.attempts[a_ok.attempt_id], S.attempts[a_gone.attempt_id] = nil, nil; S._cache = {}
    -- (c) 20 open / suspend / resume / close cycles: no timers left, caches flat
    local ws = require("aiswarm.ui.workspace")
    local I = require("aiswarm.ui.inspector")
    local N = require("aiswarm.notify")
    local tasks_ui = require("aiswarm.ui.tasks")
    A.config.ui.motion = true; t:defer(function() A.config.ui.motion = false end)
    S.task("T-001").state = "running"; S._cache = {}
    local sizes = {}
    for cycle = 1, 20 do
      ws.open({}); ui.flush()
      S.emit({ kind = "health", ids = { "T-001" } })           -- arms the health redraw timer
      t:ok(ws.active_timers() >= 1, "timers armed while open (cycle " .. cycle .. ")")
      for k = 1, 5 do I.loaded[("output:stdout:X-%d-%d:nil"):format(cycle, k)] = { status = "content", lines = { ("y"):rep(100) }, bytes = 101 } end
      I.enforce_bounds()
      if cycle % 2 == 0 then ws.suspend(); t:eq(ws.active_timers(), 0, "suspend cancels timers"); ws.open({}); ui.flush() end
      ws.close(); ui.flush()
      t:eq(ws.active_timers(), 0, "close leaves zero workspace timers (cycle " .. cycle .. ")")
      sizes[cycle] = { vim.tbl_count(tasks_ui._rows), vim.tbl_count(I.loaded) }
    end
    t:eq(sizes[20][1], sizes[5][1], "tasks._rows flat across cycles")
    t:ok(sizes[20][2] <= I.LIMITS.cache_entries, "inspector.loaded bounded: " .. sizes[20][2])
    -- byte bound and protection of the current target while suspended
    ws.open({}); ui.flush(); ws.inspect("T-001", nil, "output"); ui.flush()
    local tid, aid = V().target()
    local keep = ("output:stdout:%s:%s"):format(tid, tostring(aid))
    I.loaded[keep] = { status = "content", lines = { "current" }, bytes = 8 }
    ws.suspend()
    for k = 1, 100 do I.loaded["report:Z-" .. k .. ":nil"] = { status = "content", text = ("z"):rep(1024 * 1024) } end
    I.enforce_bounds()
    local total = 0; for _, e in pairs(I.loaded) do total = total + (e.bytes or (e.text and #e.text) or 0) end
    t:ok(vim.tbl_count(I.loaded) <= I.LIMITS.cache_entries and total <= I.LIMITS.cache_bytes, ("bounded: %d entries, %d bytes"):format(vim.tbl_count(I.loaded), total))
    t:ok(I.loaded[keep] ~= nil, "current target survives eviction while suspended")
    ws.open({}); ui.flush(); ws.close()
    -- notify.seen ring
    for i = 1, 3000 do N.on_activity({ kind = "input_required", event_id = "ring-" .. i, task_id = "T-001", text = "x" }) end
    t:eq(N.seen_count(), N.MAX_SEEN, "notify.seen capped")
    t:eq(N.seen["input:ring-1"], nil, "oldest key evicted"); t:eq(N.seen["input:ring-3000"], true)
    N.detach(); t:eq(N.timer, nil, "detach cancels the toast timer"); N.attach()
  end },
}

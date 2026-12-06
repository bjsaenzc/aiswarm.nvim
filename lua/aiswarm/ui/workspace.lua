-- Persistent workspace shell (SDD-049, SDD-053, SDD-065): one Snacks layout owning the panes,
-- buffer-local key contract from ADR 0004, responsive relayout, first-use/offline states.
local M = { bufs = {}, wins = {}, layout = nil, mode = nil, rowmap = {}, visible = {}, subs = {}, timers = {} }
local function A() return require("aiswarm") end
local store = require("aiswarm.store")
local V = require("aiswarm.view_state")
local R = require("aiswarm.ui.render")
local T = require("aiswarm.ui.text")
local L = require("aiswarm.ui.layout")
local project = require("aiswarm.project")
local ns = vim.api.nvim_create_namespace("aiswarm-workspace")

M.stats = { opens = 0, relayouts = 0, motion_ticks = 0 }
M.MOTION_MS = 120

function M.available() return package.loaded["snacks"] ~= nil or pcall(require, "snacks") end
function M.is_open() return M.layout ~= nil and not M.layout.closed end

-- ---------------------------------------------------------------- buffers
local function scratch(name, ft)
  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].buftype, vim.bo[buf].bufhidden, vim.bo[buf].swapfile, vim.bo[buf].modifiable = "nofile", "hide", false, false
  vim.bo[buf].undolevels = -1   -- rendered views are rebuilt constantly; undo history would grow without bound
  vim.bo[buf].filetype = ft
  pcall(vim.api.nvim_buf_set_name, buf, "aiswarm://" .. name)
  return buf
end
local function ensure_bufs()
  for _, name in ipairs({ "tasks", "inspector", "activity" }) do
    if not (M.bufs[name] and vim.api.nvim_buf_is_valid(M.bufs[name])) then
      M.bufs[name] = scratch(name, "aiswarm-" .. name)
      M.map_keys(name, M.bufs[name])
    end
  end
end
function M.buf(name) return M.bufs[name] end

--- Window handle currently showing a pane buffer (nil when hidden).
function M.win_of(name)
  local buf = M.bufs[name]
  if not buf then return nil end
  for _, win in pairs(M.wins) do
    if win:valid() and win.buf == buf then return win.win end
  end
  return nil
end
function M.pane_visible(name) return M.win_of(name) ~= nil end

-- ---------------------------------------------------------------- keys (ADR 0004)
local function map(buf, lhs, fn, desc, mode)
  vim.keymap.set(mode or "n", lhs, fn, { buffer = buf, nowait = true, silent = true, desc = "aiswarm: " .. desc })
end
--- Action target for the pane: in the task list it is the task under the cursor (a header or blank
--- row has no target); elsewhere it is the inspector target.
function M.target_at_cursor(name)
  local actions = require("aiswarm.ui.actions")
  if name == "tasks" then
    local win = M.win_of("tasks")
    if win and vim.api.nvim_get_current_win() == win then
      local entry = M.rowmap[vim.api.nvim_win_get_cursor(win)[1]]
      if not entry or not entry.task_id then return nil end
      return actions.target(entry.task_id, nil)
    end
    return actions.target(V.selected.task_id, V.selected.attempt_id)
  end
  local task_id, attempt_id = V.target()
  return actions.target(task_id, attempt_id)
end

function M.map_keys(name, buf)
  local actions = require("aiswarm.ui.actions")
  local function tg() return M.target_at_cursor(name) end
  -- common
  map(buf, "q", function() M.close() end, "close workspace")
  map(buf, "<Tab>", function() M.cycle(1) end, "next pane")
  map(buf, "<S-Tab>", function() M.cycle(-1) end, "previous pane")
  map(buf, "<M-1>", function() M.focus("tasks") end, "focus tasks pane")
  map(buf, "<M-2>", function() M.focus("inspector") end, "focus inspector pane")
  map(buf, "<M-3>", function() M.focus("activity") end, "focus activity pane")
  map(buf, "?", function() actions.menu(tg()) end, "action menu")
  map(buf, "n", function() actions.run("new", nil) end, "new task")
  map(buf, "P", function() actions.run("pause", nil) end, "toggle dispatch pause")
  map(buf, "<C-r>", function() actions.run("refresh", nil) end, "reconcile")
  map(buf, "p", function()
    if M.mode == "minimal" then return require("aiswarm.ui.picker").pick() end
    local t = tg(); if t then actions.run("pin", t) end
  end, "pin inspector (minimal layout: task picker)")
  map(buf, "S", function() actions.run("scheduler_start", nil) end, "start scheduler")
  map(buf, "c", function() if M.state_kind() == "no_board" then require("aiswarm.ui.project").init({}) end end, "create board")
  map(buf, "o", function() if M.state_kind() == "no_board" then require("aiswarm.ui.project").run({ "choose" }) else local t = tg(); if t then actions.run("transcript", t) end end end, "open board / transcript")
  map(buf, "h", function() if M.state_kind() == "no_board" then A().health() end end, "health")
  if name == "tasks" then
    map(buf, "<CR>", function() M.enter() end, "inspect / toggle group")
    map(buf, "t", function() local t = tg(); if t then actions.run("output", t) end end, "output")
    map(buf, "R", function() local t = tg(); if t then actions.run("report", t) end end, "report")
    map(buf, "g", function() local t = tg(); if t then actions.run("attach", t) end end, "attach")
    map(buf, "e", function() local t = tg(); if t then actions.run("edit", t) end end, "edit")
    map(buf, "x", function() local t = tg(); if t then actions.run("cancel", t) end end, "cancel")
    map(buf, "r", function() local t = tg(); if t then actions.run("retry", t) end end, "retry")
    map(buf, "y", function() local t = tg(); if t then actions.run("copy_id", t) end end, "copy id")
    map(buf, "/", function() M.prompt_filter() end, "filter")
    map(buf, "<Esc>", function() if V.filter.text ~= "" then V.set_filter(""); M.render_all() end end, "clear filter")
    map(buf, "]a", function() M.jump_attention(1) end, "next attention task")
    map(buf, "[a", function() M.jump_attention(-1) end, "previous attention task")
    map(buf, "za", function() M.toggle_group_at_cursor() end, "toggle group")
    map(buf, "zc", function() M.toggle_group_at_cursor(true) end, "collapse group")
    map(buf, "zo", function() M.toggle_group_at_cursor(false) end, "expand group")
    for i, g in ipairs({ "all", "running", "queued", "attention", "finished" }) do
      map(buf, tostring(i), function() V.set_filter(nil, g); M.render_all() end, "filter " .. g)
    end
  elseif name == "inspector" then
    local I = require("aiswarm.ui.inspector")
    map(buf, "]", function() I.cycle_tab(1) end, "next tab"); map(buf, "[", function() I.cycle_tab(-1) end, "previous tab")
    map(buf, "L", function() I.cycle_tab(1) end, "next tab"); map(buf, "H", function() I.cycle_tab(-1) end, "previous tab")
    map(buf, "f", function() I.toggle_follow() end, "pause/resume view following")
    map(buf, "s", function() I.toggle_stream() end, "stdout/stderr")
    map(buf, "w", function() I.toggle_wrap() end, "wrap")
    map(buf, "<CR>", function() I.enter() end, "open item")
    map(buf, "d", function() I.diff_at_cursor() end, "diff file")
    map(buf, "<BS>", function() M.back() end, "back to tasks")
    map(buf, "<Esc>", function()
      if I.tab() == "output" and I.clear_search() then return end   -- first Esc clears an active search
      M.back()
    end, "clear search / back to tasks")
    -- Output search and colour (SDD-208); elsewhere the keys keep their native meaning
    local function native(k) return function() vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes(k, true, false, true), "n", false) end end
    map(buf, "/", function()
      if I.tab() == "output" then I.prompt_search()
      elseif I.tab() == "activity" and I.combined() then require("aiswarm.ui.activity").prompt_filter()
      else native("/")() end
    end, "search output / filter feed")
    map(buf, "a", function() if I.tab() == "activity" then I.toggle_attempt_scope() end end, "attempt / all attempts")
    map(buf, "n", function() if I.tab() == "output" and V.output.search then I.search_next(1) else actions.run("new", nil) end end, "next match / new task")
    map(buf, "N", function() if I.tab() == "output" and V.output.search then I.search_next(-1) else native("N")() end end, "previous match")
    map(buf, "c", function()
      if M.state_kind() == "no_board" then return require("aiswarm.ui.project").init({}) end
      I.toggle_color()
    end, "toggle output colour")
    map(buf, "x", function() local t = tg(); if t then actions.run("cancel", t) end end, "cancel")
    map(buf, "r", function() local t = tg(); if t then actions.run("retry", t) end end, "retry")
    map(buf, "g", function() local t = tg(); if t then actions.run("attach", t) end end, "attach")
    map(buf, "G", function() I.jump_end() end, "end (resume following)")
  elseif name == "activity" then
    local Act = require("aiswarm.ui.activity")
    map(buf, "f", function() Act.toggle_follow() end, "pause/resume view following")
    map(buf, "/", function() Act.prompt_filter() end, "filter activity")
    map(buf, "<BS>", function() M.back() end, "back to tasks")
    map(buf, "<Esc>", function() M.back() end, "back to tasks")
    map(buf, "G", function() Act.jump_end() end, "end (resume following)")
    map(buf, "<CR>", function() Act.enter() end, "inspect task of entry")
    map(buf, "v", function() Act.toggle_verbose() end, "verbose (heartbeats/raw output)")
    map(buf, "]a", function() M.jump_attention(1) end, "next attention task")
    map(buf, "[a", function() M.jump_attention(-1) end, "previous attention task")
    -- pane-local scope keys (SDD-209): p pins the feed, never the inspector
    map(buf, "p", function() Act.pin_scope() end, "pin feed to task")
    map(buf, "a", function() Act.toggle_attempt_scope() end, "attempt / all attempts")
  end
end

-- ---------------------------------------------------------------- state kinds (SDD-065)
function M.state_kind()
  local cur = project.current
  if not cur then
    local r = A()._resolved or {}
    return "no_board"
  end
  local schema = cur.schema or project.schema(cur.root)
  if schema == "missing" then return "no_board" end
  if schema == "migrating" then return "migrating" end
  if store.connection.state == "offline" or store.connection.state == "incompatible" then return "offline" end
  if store.connection.state == "connecting" then return "loading" end
  if schema == "v3" and store.scheduler.state ~= "running" and store.counts().all > 0 then return "scheduler_stopped" end
  return "ready"
end

local function state_lines(kind, width)
  local r = A()._resolved or {}
  local lines = {}
  local function add(text, hl) lines[#lines + 1] = { text, hl and { { 0, #text, hl } } or {} } end
  if kind == "no_board" then
    add(""); add("  No aiswarm board in " .. tostring(r.root and vim.fs.dirname(r.root) or vim.uv.cwd()), "AISwarmTitle"); add("")
    add("  c   create a board here (" .. tostring(r.root) .. ")", "AISwarmValue")
    add("  o   open an existing board", "AISwarmValue")
    add("  h   health diagnostics", "AISwarmValue"); add("")
    add("  Opening the workspace never creates a board; creation is explicit.", "AISwarmMuted")
    local reg = require("aiswarm.providers.registry")
    add(""); add("  Providers:", "AISwarmHeader")
    for _, p in ipairs(reg.list()) do add(("    %-8s %s%s"):format(p.id, p.available and "available" or ("unavailable (" .. tostring(p.exe) .. " not found)"), p.id == "mock" and " · simulated execution, spends no tokens" or ""), p.available and "AISwarmDone" or "AISwarmMuted") end
  elseif kind == "migrating" then
    add(""); add("  Interrupted migration on this board.", "AISwarmBlocked"); add("")
    add("  :AISwarm migrate --resume    finish the upgrade", "AISwarmValue"); add("  :AISwarm migrate --rollback  restore the v2 board", "AISwarmValue")
  elseif kind == "loading" then
    add(""); add("  Connecting to " .. tostring(project.root()) .. " …", "AISwarmMuted")
  end
  return lines
end

--- Banner shown above the task list for offline/stopped/legacy states.
function M.banner()
  local kind = M.state_kind()
  local cur = project.current
  if kind == "offline" then
    local age = store.connection.last_success and math.floor((vim.uv.now() - store.connection.last_success) / 1000) or nil
    return ("offline · cached %s ago · Ctrl-r · %s"):format(age and T.age(age) or "?", tostring(store.connection.error)), "AISwarmFailed"
  elseif kind == "scheduler_stopped" then
    return "scheduler stopped: queued tasks wait until it runs · S to start", "AISwarmBlocked"
  elseif cur and cur.schema == "v2" then
    return "legacy board (v2): no attempt history, cancel/retry or telemetry · :AISwarm migrate --dry-run", "AISwarmBlocked"
  elseif store.scheduler.paused then
    return "dispatch paused · P to resume", "AISwarmBlocked"
  end
  return nil
end

-- ---------------------------------------------------------------- rendering
function M.render_tasks()
  local buf = M.bufs.tasks
  if not buf or not vim.api.nvim_buf_is_valid(buf) then return end
  local win = M.win_of("tasks")
  local width = win and vim.api.nvim_win_get_width(win) or 60
  local kind = M.state_kind()
  local lines, rowmap, visible = {}, {}, {}
  if M.mode == "minimal" then
    local c = store.counts()
    lines = { { "aiswarm needs at least 40×12 cells", { { 0, 40, "AISwarmTitle" } } },
      { ("running %d  queued %d  attention %d  done %d"):format(c.running, c.queued, c.attention, c.finished), { { 0, 60, "AISwarmMuted" } } },
      { "p  task picker      :  commands", { { 0, 40, "AISwarmHint" } } }, { "q  close", { { 0, 10, "AISwarmHint" } } } }
  elseif kind == "no_board" or kind == "migrating" or kind == "loading" then
    lines = state_lines(kind, width)
  else
    local banner, hl = M.banner()
    local tl, rm, vis = require("aiswarm.ui.tasks").build(store, V, { width = width })
    if banner then
      lines[1] = { " " .. T.truncate(banner, width - 2), { { 0, #(" " .. T.truncate(banner, width - 2)), hl } } }
      for i, l in ipairs(tl) do lines[i + 1] = l end
      for i, r in pairs(rm) do rowmap[i + 1] = r end
    else lines, rowmap = tl, rm end
    visible = vis
  end
  M.rowmap, M.visible = rowmap, visible
  local changed = M.mode ~= "minimal" and V.reconcile(visible) or false   -- minimal shows no rows; keep the selection
  T.set_lines(buf, ns, lines)
  -- restore the cursor on the selected task without stealing focus
  if win and V.selected.task_id then
    local row = require("aiswarm.ui.tasks").row_of(rowmap, V.selected.task_id)
    if row then
      local cur = vim.api.nvim_win_get_cursor(win)[1]
      if (rowmap[cur] or {}).task_id ~= V.selected.task_id then
        M._setting_cursor = true
        pcall(vim.api.nvim_win_set_cursor, win, { row, 0 })
        M._setting_cursor = false
      end
    end
  end
  if changed then R.mark("inspector") end
  M.sync_motion_timer()
  M.update_chrome()
end

function M.render_all()
  R.mark("tasks"); R.mark("inspector"); R.mark("activity")
end

--- Start/stop the shared 120 ms spinner ticker strictly from open + visible + ui.motion + running state.
function M.stop_motion_timer()
  if M._motion_timer then
    local t = M._motion_timer
    M._motion_timer = nil
    pcall(t.stop, t)
    pcall(t.close, t)
  end
end

function M.sync_motion_timer()
  local want = A().config.ui.motion == true and M.is_open() and M.pane_visible("tasks") and (store.counts().running or 0) > 0
  if not want then
    M.stop_motion_timer()
    return false
  end
  if M._motion_timer then return true end
  local t = vim.uv.new_timer()
  M._motion_timer = t
  t:start(M.MOTION_MS, M.MOTION_MS, vim.schedule_wrap(function()
    if M._motion_timer ~= t then return end
    if not (A().config.ui.motion == true and M.is_open() and M.pane_visible("tasks") and (store.counts().running or 0) > 0) then
      M.stop_motion_timer()
      return
    end
    V.spinner_frame = (V.spinner_frame or 0) + 1
    M.stats.motion_ticks = (M.stats.motion_ticks or 0) + 1
    R.mark("tasks")
  end))
  return true
end

function M.has_motion_timer() return M._motion_timer ~= nil end

--- Health/progress changes only touch secondary row text: redraw the list at most every 250 ms.
M.HEALTH_REDRAW_MS = 250
function M.mark_tasks_throttled()
  if M._health_timer then return end
  -- a uv timer (not defer_fn) so close/suspend can cancel it deterministically (SDD-212)
  local tm = vim.uv.new_timer()
  M._health_timer = tm
  tm:start(M.HEALTH_REDRAW_MS, 0, vim.schedule_wrap(function()
    pcall(tm.close, tm)
    if M._health_timer ~= tm then return end
    M._health_timer = nil
    R.mark("tasks")
  end))
end

function M.stop_health_timer()
  local tm = M._health_timer
  if not tm then return end
  M._health_timer = nil
  pcall(tm.stop, tm); pcall(tm.close, tm)
end

--- Active workspace timers (for leak checks).
function M.active_timers()
  local n = 0
  if M._health_timer then n = n + 1 end
  if M._motion_timer then n = n + 1 end
  return n
end

local function wb_seg(text, hl, base_hl)
  local esc = T.stl_escape(text)
  if hl and hl ~= base_hl then return ("%#" .. hl .. "#" .. esc .. "%#" .. base_hl .. "#") end
  return esc
end

--- Build the sticky statusline-formatted winbar string for pane `name` within `width` cells.
function M.pane_winbar(name, width, active)
  width = math.max(10, width or 40)
  local icons = T.icons()
  local is_ascii = icons.running == "*"
  local dot = is_ascii and " - " or " · "
  local ell = is_ascii and "..." or "…"
  local base_hl = active and "AISwarmWinBarActive" or "AISwarmWinBarDim"
  local parts = { "%#" .. base_hl .. "#" }
  if name == "tasks" then
    local c = store.counts()
    local grp = V.filter.group or "all"
    local shown = (grp == "all" and V.filter.text == "") and c.all or store.grouped(V.filter).shown
    local text = ("[1] TASKS%s%s (%d/%d)"):format(dot, grp, shown, c.all)
    if V.filter.text ~= "" then text = text .. dot .. "/" .. V.filter.text end
    parts[#parts + 1] = wb_seg(T.truncate(text, width - 1, ell), nil, base_hl)
    return table.concat(parts)
  elseif name == "activity" then
    local scope_label = require("aiswarm.ui.activity").scope_label()
    local live_label = V.feed.follow and "Live" or ("Paused (" .. tostring(V.feed.unread or 0) .. " unread)")
    local verb_label = "verbose:" .. (V.feed.filters.show_hidden and "on" or "off")
    local text = ("[3] ACTIVITY%s%s%s%s%s%s"):format(dot, scope_label, dot, live_label, dot, verb_label)
    parts[#parts + 1] = wb_seg(T.truncate(text, width - 1, ell), nil, base_hl)
    return table.concat(parts)
  end
  -- inspector
  local I = require("aiswarm.ui.inspector")
  local task_id, attempt_id, tab = V.target()
  local task = task_id and store.task(task_id)
  if not task then
    parts[#parts + 1] = wb_seg(T.truncate("[2] INSPECTOR" .. dot .. "no task selected", width - 1, ell), nil, base_hl)
    return table.concat(parts)
  end
  local attempt = attempt_id and store.attempt(attempt_id) or store.current_attempt(task.id)
  local fcount = I.files_count(task, attempt)
  local tab_defs = {
    { id = "overview", full = "Overview", short = "Ov" },
    { id = "activity", full = "Activity", short = "Ac" },
    { id = "output",   full = "Output",   short = "Ou" },
    { id = "report",   full = "Report",   short = "Re" },
    { id = "files",    full = fcount and ("Files (" .. fcount .. ")") or "Files", short = fcount and ("F:" .. fcount) or "Fi" },
    { id = "attempts", full = "Attempts", short = "At" },
  }
  local full_tabs_w = 0
  for _, td in ipairs(tab_defs) do full_tabs_w = full_tabs_w + T.width(td.full) + 2 end
  local sep_s = " " .. (icons.sep or "|") .. " "
  local use_short = width < (full_tabs_w + 20)
  local tabs_w = 0
  for _, td in ipairs(tab_defs) do
    local lbl = (not use_short or td.id == tab) and td.full or td.short
    tabs_w = tabs_w + T.width(lbl) + 2
  end
  local id_part = "[2] " .. task.id
  local pin_part = V.pinned and (" " .. icons.pin) or ""
  local title_budget = width - 1 - T.width(id_part) - T.width(pin_part) - T.width(sep_s) - tabs_w
  parts[#parts + 1] = wb_seg(id_part, active and "AISwarmId" or base_hl, base_hl)
  if title_budget >= 5 then
    local title_txt = T.truncate(T.sanitize(task.title or ""), title_budget - 1, ell)
    if title_txt ~= "" then parts[#parts + 1] = wb_seg(" " .. title_txt, nil, base_hl) end
  end
  if pin_part ~= "" then parts[#parts + 1] = wb_seg(pin_part, "AISwarmAccent", base_hl) end
  parts[#parts + 1] = wb_seg(sep_s, "AISwarmMuted", base_hl)
  for _, td in ipairs(tab_defs) do
    local is_cur = td.id == tab
    local lbl = (not use_short or is_cur) and td.full or td.short
    local pill = is_cur and ("[" .. lbl .. "]") or (" " .. lbl .. " ")
    parts[#parts + 1] = wb_seg(pill, is_cur and "AISwarmTabActive" or "AISwarmTabInactive", base_hl)
  end
  return table.concat(parts)
end

--- Format the fleet telemetry root title strictly within `width` display cells.
function M.format_title(width)
  width = math.max(8, width or 76)
  local cur = project.current
  local sched = store.scheduler or {}
  local counts = store.counts()
  local icons = T.icons()
  local is_ascii = icons.running == "*"
  local dot = is_ascii and " - " or " · "
  local ell = is_ascii and "..." or "…"
  local name = cur and (cur.root and vim.fs.basename(vim.fs.dirname(cur.root))) or "no board"
  -- busy workers: every running attempt, including ones escalated into ATTENTION (SDD-205)
  local gauge = T.gauge(counts.states.running or counts.running, tonumber(sched.wip), 3, icons)
  local sched_full, sched_compact
  if sched.state == "running" then
    sched_full = gauge .. " workers"
    sched_compact = gauge
  elseif sched.state == "stopped" then
    sched_full, sched_compact = "stopped", "stopped"
  elseif sched.legacy then
    sched_full = sched.paused and "legacy (paused)" or "legacy"
    sched_compact = sched.paused and "leg:paused" or "legacy"
  else
    sched_full = "sched:" .. tostring(sched.state or "?")
    sched_compact = sched_full
  end
  if sched.paused and sched.state == "running" then
    sched_full = sched_full .. dot .. "paused"
    sched_compact = sched_compact .. dot .. "paused"
  end
  local attn_n = (counts.unacknowledged or 0) > 0 and counts.unacknowledged or (counts.attention or 0)
  local attn_full = attn_n > 0 and (icons.attention .. " " .. attn_n .. " attention") or nil
  local attn_compact = attn_n > 0 and (icons.attention .. attn_n) or nil
  local conn = store.connection.state
  local conn_s = (conn and conn ~= "live") and conn or nil
  local cost = store.session_cost()
  local cost_s = cost and ("$%.2f"):format(cost) or nil

  local function join(list)
    local out = {}
    for _, v in ipairs(list) do if v and v ~= "" then out[#out + 1] = v end end
    return table.concat(out, dot)
  end
  local candidates = {
    join({ "aiswarm", name, sched_full, attn_full, conn_s, cost_s }),
    join({ "aiswarm", name, sched_full, attn_full, conn_s }),
    join({ "aiswarm", name, sched_compact, attn_compact, conn_s }),
    join({ "aiswarm", T.truncate(name, 10, ell), sched_compact, attn_compact, conn_s }),
    join({ "aiswarm", sched_compact, attn_compact, conn_s }),
  }
  for _, c in ipairs(candidates) do
    if T.width(c) <= width then return c end
  end
  return T.truncate(candidates[#candidates], width, ell)
end

--- Set a window-local option only when its value changes (avoids redundant winbar redraws).
local function set_wo(win, opt, value)
  if vim.wo[win][opt] ~= value then vim.wo[win][opt] = value end
end

function M.apply_focus_chrome()
  if not M.is_open() then return end
  local active = M.focus_name()
  if M.mode == "narrow" or M.mode == "minimal" then
    local win = M.wins.main
    if win and win:valid() then
      local pane = (M.mode == "minimal") and "tasks" or active
      local w = math.max(10, vim.api.nvim_win_get_width(win.win))
      set_wo(win.win, "winhighlight", "NormalFloat:Normal,FloatBorder:AISwarmBorderActive,WinBar:AISwarmWinBarActive")
      set_wo(win.win, "winbar", M.pane_winbar(pane, w, true))
    end
    return
  end
  for _, name in ipairs({ "tasks", "inspector", "activity" }) do
    local win = M.win_of(name)
    if win and vim.api.nvim_win_is_valid(win) then
      local is_active = name == active
      local b_hl = is_active and "AISwarmBorderActive" or "AISwarmBorderDim"
      local w_hl = is_active and "AISwarmWinBarActive" or "AISwarmWinBarDim"
      set_wo(win, "winhighlight", ("NormalFloat:Normal,FloatBorder:%s,WinBar:%s"):format(b_hl, w_hl))
      local w = math.max(10, vim.api.nvim_win_get_width(win))
      set_wo(win, "winbar", M.pane_winbar(name, w, is_active))
    end
  end
end

--- Refresh root title/footer and pane winbars. During a render batch the work is coalesced to a
--- single pass at the end of the batch, however many views asked for it.
function M.update_chrome()
  if not M.is_open() then return end
  R.after("workspace.chrome", M.update_chrome_now)
end

function M.update_chrome_now()
  if not M.is_open() then return end
  local root = M.layout.root
  -- title and footer must fit inside the border line; overflow would be clipped by the terminal
  local width = (M.dims and M.dims.w or 80) - 4
  root.opts.title = " " .. M.format_title(math.max(8, width)) .. " "
  root.opts.footer = " " .. T.truncate(M.hints(math.max(8, width - 2)), math.max(8, width), T.icons().running == "*" and "..." or "…") .. " "
  if root:valid() then pcall(root.update, root) end
  M.apply_focus_chrome()
end

--- Footer hints follow the focused pane and shrink with the pane: the longest variant that fits the
--- border line wins, so the close/actions hints survive every width instead of being clipped (SDD-098).
function M.hint_variants()
  local focus = M.focus_name()
  local narrow = M.mode == "narrow" or M.mode == "minimal"
  if M.mode == "minimal" then return { "p picker   : command   q close", "p picker  : cmd  q close", "p picker  q close", "p  q" } end
  if M.state_kind() == "no_board" then return { "c create board   o open board   h health   q close", "c create  o open  h health  q close", "c o h  q close", "c  q" } end
  local back = narrow and "Backspace tasks   " or "Tab/M-1..3 panes   "
  if focus == "inspector" then
    local I = require("aiswarm.ui.inspector")
    local full = "[ ] tabs   f pause view   o transcript   x cancel   r retry   p pin   ? actions   q close"
    local medium = "[ ] tabs  f pause  o log  x cancel  r retry  ? actions  q close"
    if I.tab() == "output" then
      local f = I.following() and "pause view" or "resume view"
      full = "[ ] tabs   f " .. f .. "   / search   n N match   c colour   G end   s stream   w wrap   o transcript   q close"
      medium = "[ ] tabs  f " .. (I.following() and "pause" or "resume") .. "  / search  c colour  G end  s stream  q close"
    elseif I.tab() == "activity" then
      local f = I.following() and "pause view" or "resume view"
      full = "[ ] tabs   f " .. f .. "   a " .. (I.combined() and "task view" or "attempts") .. "   G end   o transcript   q close"
      medium = "[ ] tabs  f " .. (I.following() and "pause" or "resume") .. "  G end  s stream  w wrap  q close"
    end
    return { back .. full, medium, "[ ] tabs  f pause  o log  x r  BS back  q", "? more  q" }
  elseif focus == "activity" then
    local f = V.feed.follow and "pause view" or "resume view"
    return { back .. "f " .. f .. "   / filter   p pin scope   a attempts   v verbose   Enter inspect   q close", "f " .. (V.feed.follow and "pause" or "resume") .. "  / filter  p pin scope  a attempts  v verbose  Enter  q close", "f pause  / filter  p pin  BS back  q", "? more  q" }
  end
  if (store.counts().attention or 0) > 0 then
    return {
      (narrow and "" or "Tab/M-1..3 panes   ") .. "]a [a attention   Enter inspect   t output   R report   n new   e edit   x cancel   r retry   / filter   P pause   ? actions   q close",
      "]a [a attention   Enter inspect   t output   R report   n new   e edit   x cancel   r retry   / filter   P pause   ? actions   q close",
      "]a attention  Enter inspect  t output  n new  e edit  x cancel  r retry  / filter  ? actions  q close",
      "]a attn  Enter  t out  n new  x r  ? more  q",
      "? more  q",
    }
  end
  return {
    (narrow and "" or "Tab/M-1..3 panes   ") .. "Enter inspect   t output   R report   n new   e edit   x cancel   r retry   / filter   P pause   ? actions   q close",
    "Enter inspect   t output   R report   n new   e edit   x cancel   r retry   / filter   P pause   ? actions   q close",
    "Enter inspect  t output  n new  e edit  x cancel  r retry  / filter  ? actions  q close",
    "Enter  t out  R rep  n new  x r  ? more  q",
    "? more  q",
  }
end

--- The footer text for the given budget (columns); defaults to the current layout width.
function M.hints(avail)
  avail = avail or ((M.dims and M.dims.w or 80) - 6)
  local variants = M.hint_variants()
  for _, v in ipairs(variants) do if vim.api.nvim_strwidth(v) <= avail then return v end end
  return variants[#variants]
end

-- ---------------------------------------------------------------- layout lifecycle
function M.focus_name()
  local cur = vim.api.nvim_get_current_win()
  for name in pairs(M.bufs) do
    if M.win_of(name) == cur then return name end
  end
  return V.focus
end

local function make_win(buf, name)
  return Snacks.win({ buf = buf, show = false, enter = false, backdrop = false, border = "none", minimal = true, resize = false, keys = { q = false, ["<esc>"] = false },
    wo = { cursorline = name ~= "inspector", wrap = false, number = false, relativenumber = false, signcolumn = "no", foldenable = false, winhighlight = "NormalFloat:Normal,FloatBorder:AISwarmBorderDim,WinBar:AISwarmWinBarDim" },
    on_win = function(self) end })
end

function M.build(mode)
  local def, _, dims = L.definition(mode)
  M.dims = dims
  M.wins = {}
  if mode == "wide" or mode == "medium" then
    M.wins.tasks = make_win(M.bufs.tasks, "tasks")
    M.wins.inspector = make_win(M.bufs.inspector, "inspector")
    if mode == "wide" then M.wins.activity = make_win(M.bufs.activity, "activity") end
  else
    local first = V.focus == "inspector" and "inspector" or (V.focus == "activity" and "activity" or "tasks")
    if mode == "minimal" then first = "tasks" end
    M.wins.main = make_win(M.bufs[first], first)
  end
  M.layout = Snacks.layout.new({
    show = false, wins = M.wins, layout = def,
    on_close = function() M.on_close() end,
    on_update = function() M.update_chrome() end,
  })
  M.layout:show()
  M.mode = mode
  M.update_chrome()
end

function M.open(opts)
  opts = opts or {}
  if not M.available() then return A().err("snacks.nvim is required for the workspace") end
  require("aiswarm.ui.highlights").ensure()
  if M._suspended and not M.is_open() then
    M.resume()
    if opts.task then M.inspect(opts.task, nil, opts.tab) end
    return M
  end
  if M.is_open() then
    M.focus(V.focus)
    if opts.task then M.inspect(opts.task, nil, opts.tab) end
    A().refresh()
    return M
  end
  M.stats.opens = M.stats.opens + 1
  M._released = false
  ensure_bufs()
  M.prev_win = vim.api.nvim_get_current_win()
  local w, h = L.interior()
  M.build(L.resolve(w, h))
  -- subscriptions
  M.subs = {}
  M.subs[#M.subs + 1] = store.subscribe(function(change)
    if change.kind == "activity" then R.mark("activity"); if require("aiswarm.ui.inspector").tab() == "activity" then R.mark("inspector") end
    elseif change.kind == "health" then M.mark_tasks_throttled(); R.mark("inspector")
    else R.mark("tasks"); R.mark("inspector"); if change.kind == "snapshot" or change.kind == "control" then R.mark("activity") end end
  end)
  M.subs[#M.subs + 1] = project.on_change(function() M.render_all() end)
  R.register("tasks", { render = M.render_tasks, visible = function() return M.pane_visible("tasks") end })
  R.register("inspector", { render = function() require("aiswarm.ui.inspector").render() end, visible = function() return M.pane_visible("inspector") end })
  R.register("activity", { render = function() require("aiswarm.ui.activity").render() end, visible = function() return M.pane_visible("activity") end })
  M.aug = vim.api.nvim_create_augroup("AISwarmWorkspace", { clear = true })
  vim.api.nvim_create_autocmd("CursorMoved", { group = M.aug, buffer = M.bufs.tasks, callback = function() M.on_cursor() end })
  vim.api.nvim_create_autocmd("VimResized", { group = M.aug, callback = function() vim.schedule(M.relayout) end })
  vim.api.nvim_create_autocmd("WinEnter", { group = M.aug, callback = function() if M.is_open() then local n = M.focus_name(); if M.bufs[n] then V.focus = n; M.update_chrome() end end end })
  vim.api.nvim_create_autocmd("WinLeave", { group = M.aug, callback = function() if M.is_open() then vim.schedule(function() if M.is_open() then M.apply_focus_chrome() end end) end end })
  if M.mode ~= "minimal" and not V.selected.task_id then
    local g = store.grouped(V.filter)
    for _, name in ipairs(store.GROUPS) do if g.groups[name][1] then V.select(g.groups[name][1].id, nil, 1); break end end
  end
  M.render_tasks(); require("aiswarm.ui.inspector").render(); require("aiswarm.ui.activity").render()
  if opts.task then M.inspect(opts.task, nil, opts.tab) else M.focus("tasks") end
  M.sync_motion_timer()
  A().refresh()
  return M
end

function M.on_close(opts)
  if M._released then return end
  M._released = true
  M._suspended = nil
  M.stop_motion_timer()
  M.stop_health_timer()
  -- release only view resources: never the scheduler, workers or the session
  for _, unsub in ipairs(M.subs) do pcall(unsub) end
  M.subs = {}
  for _, name in ipairs({ "tasks", "inspector", "activity" }) do R.unregister(name) end
  if M.aug then pcall(vim.api.nvim_del_augroup_by_id, M.aug); M.aug = nil end
  require("aiswarm.ui.inspector").clear()
  M.layout, M.wins = nil, {}
  if not (opts and opts.keep_focus) and M.prev_win and vim.api.nvim_win_is_valid(M.prev_win) then pcall(vim.api.nvim_set_current_win, M.prev_win) end
end

function M.close()
  -- closing a suspended workspace releases what the suspension kept alive
  if M._suspended and not M.is_open() then return M.on_close({ keep_focus = true }) end
  if not M.is_open() then return end
  local layout = M.layout
  M.layout = nil
  layout:close()
  M.on_close()
end

--- Recompute the layout after a resize; keeps buffers, selection, tabs and scroll state.
function M.relayout()
  if not M.is_open() then return end
  local w, h = L.interior()
  local mode = L.resolve(w, h)
  if mode == M.mode then return M.layout:update() end
  M.stats.relayouts = M.stats.relayouts + 1
  local focus = V.focus
  if M.mode == "minimal" and M._focus_before_minimal then focus = M._focus_before_minimal; M._focus_before_minimal = nil end
  if mode == "minimal" then M._focus_before_minimal = focus end
  local layout = M.layout
  M.layout = nil
  layout.opts.on_close = function() end
  layout:close()
  M._released = false
  M.build(mode)
  M.render_tasks(); require("aiswarm.ui.inspector").render(); require("aiswarm.ui.activity").render()
  M.focus(focus)
  M.sync_motion_timer()
end

-- ---------------------------------------------------------------- suspend / resume (SDD-206)
function M.is_suspended() return M._suspended ~= nil and not M.is_open() end

local function is_workspace_win(win)
  local buf = vim.api.nvim_win_get_buf(win)
  for _, b in pairs(M.bufs) do if b == buf then return true end end
  return false
end

--- A normal (non-floating, non-workspace) window to open files in; created above the dock if needed.
local function editing_window()
  if M.prev_win and vim.api.nvim_win_is_valid(M.prev_win) and not is_workspace_win(M.prev_win)
    and vim.api.nvim_win_get_config(M.prev_win).relative == "" then return M.prev_win end
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    if vim.api.nvim_win_get_config(win).relative == "" and not is_workspace_win(win) then return win end
  end
  vim.cmd("topleft new")
  return vim.api.nvim_get_current_win()
end

--- Step aside so a file, diff or transcript can open in an editing window without losing state.
--- Docked (ui.layout = "editor"): the workspace stays open; focus moves to the editing window.
--- Floating: the layout is hidden; buffers, subscriptions, view state and the inspector's loaded
--- artifacts are kept, and :AISwarm (or q on a transient buffer) restores everything in place.
function M.suspend(opts)
  opts = opts or {}
  if not M.is_open() then return false end
  if A().config.ui.layout == "editor" then
    local win = editing_window()
    pcall(vim.api.nvim_set_current_win, win)
    return true
  end
  local snap = { mode = M.mode, focus = V.focus, tab = V.target and select(3, V.target()), views = {} }
  for _, name in ipairs({ "tasks", "inspector", "activity" }) do
    local win = M.win_of(name)
    if win and vim.api.nvim_win_is_valid(win) then
      snap.views[name] = vim.api.nvim_win_call(win, function() return vim.fn.winsaveview() end)
    end
  end
  M.stop_motion_timer()
  M.stop_health_timer()
  local layout = M.layout
  M.layout = nil
  layout.opts.on_close = function() end
  pcall(layout.close, layout)
  M.wins = {}
  require("aiswarm.ui.inspector").enforce_bounds()
  M._suspended = snap
  local win = editing_window()
  pcall(vim.api.nvim_set_current_win, win)
  if not opts.transient then A().notify("Run :AISwarm to return to the workspace") end
  return true
end

--- Restore a suspended workspace: same layout mode, focus, tab and scroll; no cache loss.
function M.resume()
  local snap = M._suspended
  if not snap or M.is_open() then return false end
  M._suspended = nil
  if vim.api.nvim_win_is_valid(vim.api.nvim_get_current_win()) and not is_workspace_win(vim.api.nvim_get_current_win()) then
    M.prev_win = vim.api.nvim_get_current_win()
  end
  M.stats.resumes = (M.stats.resumes or 0) + 1
  local w, h = L.interior()
  M.build(L.resolve(w, h))
  M.render_tasks(); require("aiswarm.ui.inspector").render(); require("aiswarm.ui.activity").render()
  for name, view in pairs(snap.views) do
    local win = M.win_of(name)
    if win and vim.api.nvim_win_is_valid(win) then
      pcall(vim.api.nvim_win_call, win, function() vim.fn.winrestview(view) end)
    end
  end
  M.focus(snap.focus or "tasks")
  M.sync_motion_timer()
  return true
end

--- Map q on a transient read-only buffer (transcript) to return to the suspended workspace.
function M.attach_return(buf)
  vim.keymap.set("n", "q", function()
    local cur = vim.api.nvim_get_current_buf()
    if vim.api.nvim_buf_is_valid(cur) then pcall(vim.api.nvim_buf_delete, cur, {}) end
    if M.is_suspended() then M.resume() elseif not M.is_open() then M.open({}) end
  end, { buffer = buf, nowait = true, desc = "aiswarm: return to workspace" })
end

-- ---------------------------------------------------------------- focus and navigation
function M.focus(name)
  if not M.is_open() then return end
  if M.mode == "narrow" or M.mode == "minimal" then
    if M.mode == "minimal" then M._focus_before_minimal = M._focus_before_minimal or name; name = "tasks" end
    local win = M.wins.main
    if win and win:valid() and win.buf ~= M.bufs[name] then
      win:set_buf(M.bufs[name])
      vim.wo[win.win].cursorline = name ~= "inspector"
    end
    V.focus = name
    if win and win:valid() then pcall(vim.api.nvim_set_current_win, win.win) end
    R.mark(name); M.update_chrome()
    return
  end
  local win = M.win_of(name)
  if not win then name = "tasks"; win = M.win_of("tasks") end
  if win then pcall(vim.api.nvim_set_current_win, win) end
  V.focus = name
  M.update_chrome()
end

function M.cycle(dir)
  local panes = (M.mode == "wide") and { "tasks", "inspector", "activity" } or ((M.mode == "medium") and { "tasks", "inspector" } or { "tasks", "inspector", "activity" })
  local cur = V.focus
  local idx = 1
  for i, p in ipairs(panes) do if p == cur then idx = i end end
  M.focus(panes[(idx - 1 + dir) % #panes + 1])
end

function M.back() M.focus("tasks") end

function M.on_cursor()
  if M._setting_cursor then return end
  local win = M.win_of("tasks"); if not win then return end
  local row = vim.api.nvim_win_get_cursor(win)[1]
  local entry = M.rowmap[row]
  if entry and entry.task_id then
    local index = 0
    for _, id in ipairs(M.visible) do index = index + 1; if id == entry.task_id then break end end
    if V.select(entry.task_id, nil, index) then
      M.render_tasks_selection_only()
      R.mark("inspector")
    end
  end
end
function M.render_tasks_selection_only() R.mark("tasks") end

function M.enter()
  local win = M.win_of("tasks"); if not win then return end
  local row = vim.api.nvim_win_get_cursor(win)[1]
  local entry = M.rowmap[row]
  if not entry then return end
  if entry.task_id then return M.inspect(entry.task_id, nil, nil) end
  if entry.group then V.toggle_group(entry.group); return R.mark("tasks") end
end

function M.toggle_group_at_cursor(collapse)
  local win = M.win_of("tasks"); if not win then return end
  local entry = M.rowmap[vim.api.nvim_win_get_cursor(win)[1]]
  local g = entry and entry.group
  if not g then return end
  if collapse == nil then V.toggle_group(g) else V.collapsed[g] = collapse; V.version = V.version + 1 end
  R.mark("tasks")
end

--- Inspect a task: select it, set the tab and focus the inspector (narrow: navigate in).
function M.inspect(task_id, attempt_id, tab)
  V.feed.medium_combined = false   -- inspecting a task shows that task's own activity
  if not M.is_open() then return M.open({ task = task_id, tab = tab }) end
  V.select(task_id, attempt_id)
  if tab then V.set_tab(tab) end
  store.acknowledge(task_id)
  R.mark("tasks"); R.mark("inspector")
  M.focus("inspector")
end

--- Jump to the next (dir = 1) or previous (dir = -1) task in ATTENTION, wrapping (SDD-205).
--- Expands a collapsed ATTENTION group; returns the selected task id or nil.
function M.jump_attention(dir)
  dir = dir or 1
  local list = store.grouped(V.filter).groups.attention or {}
  if #list == 0 then A().notify("no attention tasks"); return nil end
  local idx
  for i, t in ipairs(list) do if t.id == V.selected.task_id then idx = i; break end end
  if idx then idx = ((idx - 1 + dir) % #list) + 1 else idx = dir >= 0 and 1 or #list end
  local id = list[idx].id
  if V.collapsed.attention then V.collapsed.attention = false; V.version = V.version + 1 end
  V.select(id, nil)
  -- render now so the cursor lands on the row before the next keypress
  M.render_tasks()
  R.mark("inspector")
  return id
end

function M.prompt_filter()
  vim.ui.input({ prompt = "filter tasks: ", default = V.filter.text }, function(text)
    if text == nil then return end
    V.set_filter(text); M.render_all()
  end)
end

return M

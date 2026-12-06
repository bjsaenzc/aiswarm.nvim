# aiswarm UI Evolution — Wave 2 SDD Implementation Plan (Core Orchestration Flow)

Status: **Proposed** · Date: 2026-12-06 · Wave: **2 of 3** · Cards: `SDD-205`, `SDD-206`, `SDD-208`, `SDD-209`
Source: [UI evolution technical specification](aiswarm-ui-evolution-sdd-spec.md), [UX technical specification](../aiswarm-ux-technical-spec.md), [remediation SDD plan](../aiswarm-remediation-sdd-plan.md), [ADR 0004](../aiswarm-decisions/0004-layout-and-key-contract.md).

This plan covers **Wave 2 (Core Orchestration Flow)** of the `SDD-200` UI evolution series. It follows the repository's specification-driven execution rules (requirement → contract → implementation → observable verification → recorded evidence), the isolated test runner (`bash scripts/test-aiswarm.sh --task SDD-2xx`), and the plan validator:

```sh
PLAN=docs/evolution/aiswarm-ui-evolution-wave2-sdd-plan.md EVIDENCE=<dir with only this wave's records> bash scripts/validate-aiswarm-plan.sh
```

**Prior-wave prerequisites:** Wave 1 (`SDD-201`–`SDD-204`) should be landed first so `AISwarmRowSelected`, `AISwarmBadgeAttention`, `AISwarmWinBarActive`/`Dim`, and sticky inspector winbars are already in place before Wave 2 modifies `tasks.lua`, `inspector.lua`, and `workspace.lua`.

No card authorizes operating a user's live board, killing unrelated tmux sessions, or running paid provider tests. All checks run inside disposable sandbox boards.

---

## 1. Requirement traceability

Requirement labels follow `docs/aiswarm-implementation-sdd-plan.md` and `docs/aiswarm-remediation-sdd-plan.md`; owners in this table are the Wave 2 cards.

| Requirement | Focus of Wave 2 | Owning tasks |
|---|---|---|
| R07 Workspace | Unified attention routing and `]a`/`[a` navigation; non-destructive float suspend/resume and docked editing-window preservation | SDD-205, SDD-206 |
| R08 Inspector/actions | Per-tab `M.rows` reset (D09), non-destructive file/diff/transcript drill-down, parameterized loader cache (D01), incremental output tail, `/` search, optional SGR color | SDD-206, SDD-208 |
| R10 Activity/notifications | Reachable `p` pin scope in Activity tray, `attempt:<id>` filter and `A` attempt-scope toggle, severity gutter bars, medium-mode combined all-agents feed | SDD-209 |
| R13 Bounds/retention | Incremental byte-offset tail reads bounded by `M.LIMITS.output_bytes` and `M.LIMITS.output_lines` without re-splitting 2 MiB on every 1 s live poll | SDD-208 |

---

## 2. Delivery order and gates

| Work package | Tasks | Completion boundary |
|---|---|---|
| 2A Attention & Drill-Down | SDD-205, SDD-206 | `input_required` and `stale` tasks escalate into `ATTENTION` with `]a`/`[a` jumps; `<CR>`/`d`/`o` preserve workspace selection, tab, scroll, and loader cache. |
| 2B Streaming Output & Activity Parity | SDD-208, SDD-209 | Live `Output` updates incrementally from byte offset with `/` search and `c` SGR toggle; `Activity` tray binds `p`, renders severity gutters, and exposes combined feed in `medium` mode. |

Intra-wave dependencies: `SDD-205`, `SDD-206`, `SDD-208`, and `SDD-209` have no hard code dependencies on one another; however, `SDD-206` and `SDD-208` both modify `lua/aiswarm/ui/inspector.lua` and `SDD-205`, `SDD-206`, `SDD-209` all touch `lua/aiswarm/ui/workspace.lua`, so landing `SDD-205` → `SDD-206` → `SDD-208` → `SDD-209` avoids merge conflicts.

---

## 3. Atomic task backlog

#### [ ] SDD-205 — Unified Attention Group & Jump Navigation

- **Requires:** none. **Requirement:** R07. **Scope:** `lua/aiswarm/store.lua`, `lua/aiswarm/ui/tasks.lua`, `lua/aiswarm/ui/workspace.lua`, `lua/aiswarm/ui/highlights.lua`, `tests/workspace/workspace_test.lua`.
- **Context:** `group_of(t)` in `lua/aiswarm/store.lua:189-194` routes only `t.state == "failed"` into `"attention"`, leaving `running` tasks with `health.input_required` or `health.stale` hidden inside `"running"`. Likewise, `S._refresh_attention()` (`store.lua:147-158`) populates `S.attention` for `failed` tasks and relies solely on `input_required` activity events (`store.lua:142`) rather than task `health.input_required` / `health.stale` fields. (Addresses `SDD-126` attention escalation.)
- **Contract & Design:**
  - **Escalation rule in `store.group_of(t)`:**
    - Return `"attention"` when `t.state == "failed"` OR (`t.state == "running"` and `t.health` and (`t.health.input_required ~= nil` or `t.health.stale == true`)).
    - Keep `t.state` itself unchanged (`"running"`), so `counts.states.running`, cancellation eligibility, and attempt controls remain truthful while `counts.attention` and `grouped().groups.attention` surface all tasks needing human intervention.
  - **Attention state synchronization in `S._refresh_attention()`:**
    - Sync `S.attention[id]` for `t.state == "failed"`, `t.health.input_required`, and `t.health.stale` (preserving existing `acknowledged = true` when the underlying reason + timestamp has not changed).
    - Sort `groups.attention` in `store.grouped()` with unacknowledged / `input_required` first, then `failed`/`orphaned`, then `stale`, breaking ties by newest timestamp then `id`.
  - **Sub-badges in `tasks.lua`:**
    - Render distinct pill/badge tokens on attention rows: `[INPUT]` (`AISwarmBadgeAttention` / `AISwarmStale`), `[STALE]` (`AISwarmStale`), `[ORPHAN]` (`AISwarmFailed`), `[FAILED]` (`AISwarmFailed`).
  - **Jump navigation (`workspace.lua`):**
    - Add `M.jump_attention(dir)` (`dir = 1` for `]a`, `-1` for `[a`) mapped in the `tasks` buffer (and optionally global workspace panes): finds the next/previous task in `store.grouped(V.filter).groups.attention` (expanding `V.collapsed.attention` if collapsed), selects it via `V.select(id, nil)`, moves the `tasks` cursor to its row, and updates the inspector. If no attention task matches, emit a quiet `A().notify("no attention tasks")`.
  - **Compatibility note:** Existing `tests/fixtures/state/mixed_snapshot.lua` has no `health.input_required` or `health.stale` on running tasks, so `tasks.grouped_thousand_fixture` (`c.running = 167, c.attention = 167`) remains exact.
- **Deliver:**
  - Updated `group_of(t)`, `_refresh_attention()`, and `groups.attention` sort order in `lua/aiswarm/store.lua`.
  - `[INPUT]` / `[STALE]` / `[ORPHAN]` / `[FAILED]` sub-badges in `lua/aiswarm/ui/tasks.lua`.
  - `M.jump_attention(dir)` + `]a` / `[a` keymaps in `lua/aiswarm/ui/workspace.lua` (and hint inclusion when `counts.attention > 0`).
  - Tagged tests verifying: (a) `agent.input_required` or `health.stale = true` moves a running task into `ATTENTION` and increments `counts.attention` immediately; (b) clearing `input_required`/`stale` returns it to `RUNNING`; (c) `]a` and `[a` cycle attention tasks and expand a collapsed `ATTENTION` group.
- **Verify:** `bash scripts/test-aiswarm.sh --task SDD-205` and `bash scripts/test-aiswarm.sh --task SDD-051` pass.

#### [ ] SDD-206 — Non-Destructive Workspace Suspend & Resume

- **Requires:** none. **Requirement:** R07, R08. **Scope:** `lua/aiswarm/ui/workspace.lua`, `lua/aiswarm/ui/inspector.lua`, `lua/aiswarm/init.lua`, `tests/workspace/inspector_test.lua`, `tests/workspace/workspace_test.lua`.
- **Context:** `inspector.enter()` (`lua/aiswarm/ui/inspector.lua:419`), `inspector.diff_at_cursor()` (`lines 433, 435`), and `inspector.open_transcript()` (`line 448`) call `ws().close()`, triggering `on_close()` -> `inspector.clear()` (`workspace.lua:390`). Inspecting a single file destroys the workspace, wipes cached `inspector.loaded` reads, and drops scroll/cursor state. Additionally, `inspector.lua` only resets `M.rows = {}` inside `build_files` (`line 266`) and `build_attempts` (`line 284`), leaving stale rows active on `Overview`, `Activity`, `Output`, and `Report` (Defect D09). (Addresses `SDD-119` and `SDD-120`.)
- **Contract & Design:**
  - **Per-tab `M.rows` isolation (D09 fix):**
    - Reset `M.rows = {}` unconditionally at the start of `M.render()` before calling any tab builder (and inside `build_overview`, `build_activity`, `build_output`, `build_report`), ensuring `<CR>` and `d` on non-row tabs are strict no-ops.
  - **Workspace `suspend()` / `resume()` lifecycle (`workspace.lua`):**
    - Add `M._suspended` state (`{ mode, focus, tab, scroll = { tasks = cursor, inspector = cursor, activity = cursor }, prev_win, target_bufs }`).
    - **`M.suspend(opts)`:**
      - In **docked mode (`config.ui.layout == "editor"`)**: do **not** close or hide the workspace! Focus `M.prev_win` (creating/finding a non-aiswarm editing window if `M.prev_win` is invalid) so the file/diff/transcript opens alongside the workspace.
      - In **floating mode (`config.ui.layout == "float"`)**: record cursor positions of visible panes, set `layout.opts.on_close = function() end`, call `layout:close()`, set `M.layout = nil`, `M._suspended = snapshot`, **keep** `M.subs`, `R.register(...)`, `M.bufs`, `V.*`, and `inspector.loaded` intact (stopping only the Wave 1 motion timer while hidden).
      - Attach a buffer-local return keymap (e.g. `<leader>Aa` if `<leader>` mapping is desired, plus `q` only on newly opened read-only transient transcript buffers via `opts.transient = true`) and emit a non-intrusive status hint `"Run :AISwarm to return to workspace"`.
    - **`M.open(opts)` / `M.resume()`:** When `M._suspended` is present and `M.is_open()` is false, clear `M._suspended`, rebuild layout via `M.build(L.resolve(w, h))`, restore `V.focus` and saved pane cursor/scroll offsets without calling `inspector.clear()`, and restart the motion timer if needed.
    - Add `M.is_suspended()` helper so tests and callers can distinguish closed vs suspended.
  - **Transient read-only transcript/diff buffers:**
    - `inspector.open_transcript()` marks the opened buffer `modifiable = false`, `readonly = true`, and maps `q` (buffer-local) to `:bd` / `M.resume()` when suspended from workspace.
  - **Existing test compatibility:** `tests/workspace/inspector_test.lua:136` checks `t:eq(ws.is_open(), false)` after `open_transcript`; `ws.is_open()` remains `false` when suspended (layout is closed/hidden), while `ws.is_suspended()` is `true` and `ws.open()` restores in place without `inspector.loaded` loss.
- **Deliver:**
  - `M.rows = {}` reset in `lua/aiswarm/ui/inspector.lua` (fixing D09).
  - `M.suspend()`, `M.resume()`, `M.is_suspended()` in `lua/aiswarm/ui/workspace.lua` with docked vs floating handling.
  - Replacement of `ws().close()` with `ws().suspend(...)` in `inspector.enter()`, `diff_at_cursor()`, and `open_transcript()`.
  - Tagged tests verifying: (a) switching `Files` -> `Attempts` -> `Overview` and pressing `<CR>`/`d` never opens a stale file/attempt (D09); (b) opening a file from `Files` in float mode and returning via `ws.open()` / `:AISwarm` preserves exact task, tab, scroll line, and `loader.stats.reads` (zero cache loss); (c) docked mode opens the file in the editing window while keeping the workspace open.
- **Verify:** `bash scripts/test-aiswarm.sh --task SDD-206`, `bash scripts/test-aiswarm.sh --task SDD-058`, and `bash scripts/test-aiswarm.sh --task SDD-059` pass.

#### [ ] SDD-208 — Incremental Output Tail, Search (`/`) & Optional SGR Color

- **Requires:** none. **Requirement:** R08, R13. **Scope:** `lua/aiswarm/ui/inspector.lua`, `lua/aiswarm/ui/loader.lua`, `lua/aiswarm/view_state.lua`, `lua/aiswarm/ui/workspace.lua`, `lua/aiswarm/ui/text.lua`, `tests/workspace/inspector_test.lua`.
- **Context:** `loader.lua:38` keys its cache by `("%s:%d:%d"):format(path, st.mtime.sec, st.size)`, ignoring `tail` and `max_bytes` (Defect D01). `inspector.lua:62` re-splits up to 2 MiB on every 1 s poll of a running task. `view_state.lua:11` declares `V.output.search = nil` with zero consumers. `inspector.lua:205` strips all ANSI codes via `T.sanitize(ln)`, offering no colorized log view. (Addresses `SDD-111`, `SDD-123` output search, and `SDD-129` incremental Output tail.)
- **Contract & Design:**
  - **Parameterized loader cache (D01 fix, `loader.lua`):**
    - Include `tail`, `max_bytes`, and `offset` in cache key: `("%s:%d:%d:%s:%d:%d"):format(path, st.mtime.sec, st.size, tostring(opts.tail == true), max_bytes, opts.offset or 0)`.
    - Add incremental delta read mode (`opts.offset` when `not opts.tail` or via `M.read_delta(path, prev_size, opts, cb)`):
      - `uv.fs_stat(path)`: if `st.size > prev_size` and `(st.size - prev_size) <= max_bytes` (and `prev_inode` matches if checked, or file grew monotonically), read `[prev_size, st.size]` (`n = st.size - prev_size`, `offset = prev_size`) and return `{ status = "delta", text = data, prev_size = prev_size, size = st.size, mtime = st.mtime.sec }`.
      - If `st.size == prev_size`, return `{ status = "unchanged", size = st.size, mtime = st.mtime.sec }` without opening/reading the file.
      - If `st.size < prev_size` (file truncated/replaced) or `(st.size - prev_size) > max_bytes`, fall back to standard tail read (`status = "content"`).
  - **Incremental append in `inspector.lua`:**
    - When `kind:match("^output")` and `entry` has `entry.lines` and `entry.size` for the exact same `path`, pass `prev_size = entry.size` to delta reader. On `"delta"`, split **only** the newly appended bytes (joining partial last line if previous chunk lacked trailing `\n`), append to `entry.lines`, trim front to `M.LIMITS.output_lines`, and compute exact `new_lines` for `V.output.unread`. On `"unchanged"`, update `loaded_at` without re-rendering lines.
  - **Output search (`/`, `n`, `N`, `<Esc>`):**
    - Add `M.prompt_search()` in `inspector.lua` (bound to `/` when `M.tab() == "output"` in `workspace.lua`): prompts via `vim.ui.input({ prompt = "search output: ", default = V.output.search or "" })`, sets `V.output.search` (empty string clears), pauses `V.output.follow = false` when a non-empty search is active, and jumps to the first/nearest match.
    - Bind `n` and `N` in `inspector` (when `M.tab() == "output"` and `V.output.search` is non-empty) to jump forward/backward across matching lines, wrapping cleanly and displaying match index (`[3/14]`) in the Output section header.
    - Apply `Search` extmarks to all case-insensitive literal matches (and `IncSearch` on the active match line) in `build_output()`.
    - `<Esc>` in `inspector` when `M.tab() == "output"` and `V.output.search` is active clears the search highlight before falling back to `M.back()` in narrow mode.
  - **Optional SGR ANSI color (`c` toggle):**
    - Add `V.output.ansi_color = false` in `view_state.lua` (reset in `V.reset()`), toggled via `c` in `inspector` (`M.toggle_color()`).
    - Add `T.parse_sgr(line)` in `lua/aiswarm/ui/text.lua`: strips all dangerous sequences (OSC, DCS/SOS/PM/APC, charset, non-SGR CSI, C0 except `\t`, DEL, C1) identically to `T.sanitize()`, while mapping safe CSI SGR codes (`\27%[[%d;]*m`) for reset (`0`/`39`), bold (`1`), and standard/bright foreground colors (`30-37`, `90-97`) into `{ start_col, end_col, hl_group }` spans (`AISwarmAnsiBlack`..`AISwarmAnsiBrightWhite`, linked in `highlights.lua` with `default = true`).
    - When `ansi_color == false`, continue calling `T.sanitize(ln)` directly (zero overhead, existing tests unaffected).
- **Deliver:**
  - Parameterized cache key + `read_delta` in `lua/aiswarm/ui/loader.lua`.
  - Incremental append/split in `lua/aiswarm/ui/inspector.lua`.
  - `V.output.search`, `V.output.ansi_color` in `lua/aiswarm/view_state.lua` and `T.parse_sgr` + ANSI highlight links in `text.lua` / `highlights.lua`.
  - `/`, `n`, `N`, `c`, `<Esc>` wiring in `lua/aiswarm/ui/workspace.lua` & `inspector.lua`.
  - Tagged tests verifying: (a) head then tail read on same file returns distinct byte ranges (D01); (b) appending 1 KiB to a 1 MiB output file reads and splits only the delta in `< 4 ms`; (c) `/` pauses follow, highlights matches, and `n`/`N` cycle them; (d) `c` renders SGR colors while still stripping OSC/cursor-move sequences.
- **Verify:** `bash scripts/test-aiswarm.sh --task SDD-208` and `bash scripts/test-aiswarm.sh --task SDD-056` pass.

#### [ ] SDD-209 — Activity Tray Parity (`p` Pin Scope, Severity Gutters & Medium-Mode Feed)

- **Requires:** none. **Requirement:** R10. **Scope:** `lua/aiswarm/ui/activity.lua`, `lua/aiswarm/ui/workspace.lua`, `lua/aiswarm/ui/init.lua`, `lua/aiswarm/ui/inspector.lua`, `lua/aiswarm/store.lua`, `tests/workspace/workspace_test.lua`.
- **Context:** `lua/aiswarm/ui/activity.lua:99-102` implements `M.pin_scope()`, and `workspace.lua:285` advertises `p pin` in the activity footer, yet `workspace.lua:80-83` binds `p` globally to `actions.run("pin", t)` (inspector pin) and never overrides `p` inside `elseif name == "activity"`. Additionally, `activity.prompt_filter()` (`activity.lua:83-97`) lacks `attempt:<id>` parsing, lines lack left-edge severity gutters, and `ui/init.lua:24-27` forces `:AISwarm activity` in `medium` mode onto the single-task `inspector` Activity tab rather than the combined all-agents feed. (Addresses `SDD-123` activity scoping.)
- **Contract & Design:**
  - **Pane-local `p` pin scope & `A` attempt scope (`workspace.lua` + `activity.lua`):**
    - In `workspace.lua` (`M.map_keys`), inside `elseif name == "activity"`, bind `p` to `Act.pin_scope()` so pressing `p` in the Activity tray pins/unpins `V.feed.pinned` without mutating `V.pinned` (inspector pin). Keep `p` in `tasks` and `inspector` bound to inspector pinning.
    - Bind `a` (in `inspector` Activity tab and `activity` pane) to toggle `V.feed.scope_all_attempts` (`Act.toggle_attempt_scope()` / `I.toggle_attempt_scope()`), updating header label (`attempt #2` vs `all attempts`).
    - In `activity.prompt_filter()`, parse `attempt:<id>` into `f.attempt_id = v` (and pass `attempt_id = scope.attempt_id or f.attempt_id` in `M.scope()` when not overridden by `V.feed.pinned.attempt_id`), and parse `task:<id>` without clobbering unrelated filter fields.
  - **Severity gutter bars & visual hierarchy (`activity.lua`):**
    - Prefix each activity record line with a 1-cell severity gutter (`icons.bar or "┃"`, ASCII `"|"`) colored by `r.level` / `r.kind`: `error` -> `AISwarmFailed`, `warn` or `input_required` -> `AISwarmBlocked`, `lifecycle` / `progress` -> `AISwarmRunning`, `debug` / `verbose` -> `AISwarmMuted`.
    - Color `task_id` with `AISwarmId`, `provider` with `AISwarmProvider`, and `kind` as a distinct pill token.
  - **Medium-mode combined all-agents feed (`ui/init.lua`, `inspector.lua`, `workspace.lua`):**
    - In `medium` mode (where no separate Activity tray exists), add `V.feed.medium_combined = false` (or an explicit `all-agents` mode on `:AISwarm activity` / `3` key):
      - `:AISwarm activity` in `medium` mode sets `V.feed.medium_combined = true` and opens the `inspector` Activity tab (or switches `inspector` to render the combined `activity.build(width)` feed with `[Combined: All agents · A/p to scope]` header), while `]a`/`[` or selecting a task's Activity tab normally shows the task-scoped Activity unless combined mode is toggled via `A` or `:AISwarm activity`.
      - Update `workspace.lua` `hint_variants()` for `activity` and `inspector` (`activity` tab) to accurately reflect `p pin scope`, `a attempts`, `/ filter`, `v verbose`.
- **Deliver:**
  - Buffer-local `p` (`Act.pin_scope()`) and `a` (`toggle_attempt_scope`) bindings in `lua/aiswarm/ui/workspace.lua`.
  - `attempt:<id>` filter support, severity gutter rendering, and `toggle_attempt_scope` in `lua/aiswarm/ui/activity.lua`.
  - Combined all-agents feed support in `medium` layout for `:AISwarm activity` across `lua/aiswarm/ui/init.lua` and `lua/aiswarm/ui/inspector.lua`.
  - Tagged tests verifying: (a) `p` in Activity tray pins `V.feed.pinned` without changing `V.pinned`; (b) `attempt:<id>` filters the feed to that attempt only; (c) `:AISwarm activity` in a `90x26` (`medium`) terminal displays records from multiple tasks simultaneously; (d) `a` toggles single-attempt vs all-attempts in Inspector Activity.
- **Verify:** `bash scripts/test-aiswarm.sh --task SDD-209` and `bash scripts/test-aiswarm.sh --task SDD-066` pass.

---

## 4. Wave 2 integration & regression checklist

Before closing Wave 2 and moving to Wave 3:

1. Run `bash scripts/test-aiswarm.sh --suite core` and verify all existing `SDD-044`–`SDD-068` and Wave 1 `SDD-201`–`SDD-204` tests pass alongside `SDD-205`, `SDD-206`, `SDD-208`, `SDD-209`.
2. Run `bash scripts/test-aiswarm.sh --suite performance` to verify incremental `Output` polling under a live 1 MiB transcript stays under `< 4 ms` per delta tick and Activity flood bounds hold.
3. Verify zero `ws().close()` calls remain inside `inspector.enter()`, `inspector.diff_at_cursor()`, and `inspector.open_transcript()`.
4. Validate this plan with `PLAN=docs/evolution/aiswarm-ui-evolution-wave2-sdd-plan.md EVIDENCE=<dir with only this wave's records> bash scripts/validate-aiswarm-plan.sh`.

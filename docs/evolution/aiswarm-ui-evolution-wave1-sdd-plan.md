# aiswarm UI Evolution — Wave 1 SDD Implementation Plan (Immediate Visual Transformation)

Status: **Proposed** · Date: 2026-12-06 · Wave: **1 of 3** · Cards: `SDD-201`–`SDD-204`
Source: [UI evolution technical specification](aiswarm-ui-evolution-sdd-spec.md), [UX technical specification](../aiswarm-ux-technical-spec.md), [remediation SDD plan](../aiswarm-remediation-sdd-plan.md), [ADR 0004](../aiswarm-decisions/0004-layout-and-key-contract.md).

This plan covers **Wave 1 (Immediate Visual Transformation)** of the `SDD-200` UI evolution series. It follows the repository's specification-driven execution rules (requirement → contract → implementation → observable verification → recorded evidence), the isolated test runner (`bash scripts/test-aiswarm.sh --task SDD-2xx`), and the plan validator:

```sh
PLAN=docs/evolution/aiswarm-ui-evolution-wave1-sdd-plan.md EVIDENCE=<dir with only this wave's records> bash scripts/validate-aiswarm-plan.sh
```

No card authorizes operating a user's live board, killing unrelated tmux sessions, or running paid provider tests. All checks run inside disposable sandbox boards using `tests/helpers/ui.lua` and `tests/helpers/v3.lua`.

---

## 1. Requirement traceability

Requirement labels follow `docs/aiswarm-implementation-sdd-plan.md` and `docs/aiswarm-remediation-sdd-plan.md`; owners in this table are the Wave 1 cards.

| Requirement | Focus of Wave 1 | Owning tasks |
|---|---|---|
| R07 Workspace | Focus-aware pane chrome, sticky winbars, capacity/telemetry header, full-row selection cards, bounded `_rows` cache | SDD-202, SDD-203, SDD-204 |
| R08 Inspector/actions | Sticky inspector winbar with task identity, pin badge, and tab pills; removal of scrolling 4-line buffer chrome | SDD-202 |
| R14 Lifecycle cleanup | Visibility-gated 120 ms motion timer cancelled on workspace close/hide; eviction of absent IDs from `tasks._rows` | SDD-204 |
| R16 Accessibility | Global highlight registration at plugin/UI load, active/dimmed surface tokens, Unicode/ASCII capacity gauge, `ui.motion` gating | SDD-201, SDD-203, SDD-204 |
| R17 Integration/package | Wire previously unused `config.ui.motion` and `T.ICONS.*.spinner` without dead configuration paths | SDD-204 |

---

## 2. Delivery order and gates

| Work package | Tasks | Completion boundary |
|---|---|---|
| 1A Theme Foundation | SDD-201 | Global highlight registry initialized at setup/UI entry with active/dimmed/pill/badge/selection tokens (`default = true`). |
| 1B Focus Chrome & Telemetry | SDD-202, SDD-203 | Every pane renders a sticky `winbar` and active/dimmed contrast on `WinEnter`/`WinLeave`/`focus()`; root chrome displays `[██░]` capacity gauge, attention pill, and honest reported cost. |
| 1C Live Motion & Task Cards | SDD-204 | Visibility-gated `120 ms` `uv.new_timer()` spinner loop when `ui.motion = true`, `hl_eol` full-row selection extmarks, worktree/accent indicators, and bounded `tasks._rows`. |

Intra-wave dependencies: `SDD-201` must land before `SDD-202`, `SDD-203`, and `SDD-204` because all three consume the new `AISwarm*` surface, border, winbar, badge, and selection highlight groups. `SDD-202` and `SDD-203` touch `lua/aiswarm/ui/workspace.lua` and should merge sequentially or cleanly rebase `update_chrome()`.

---

## 3. Atomic task backlog

#### [ ] SDD-201 — Global Highlight Registry & Layered Surface Tokens

- **Requires:** none. **Requirement:** R16. **Scope:** `lua/aiswarm/ui/highlights.lua`, `lua/aiswarm/init.lua`, `lua/aiswarm/ui/init.lua`, `lua/aiswarm/ui/picker.lua`, `lua/aiswarm/ui/results.lua`, `lua/aiswarm/ui/composer.lua`, `tests/workspace/data_layer_test.lua`.
- **Context:** `lua/aiswarm/ui/highlights.lua:19-23` defines `H.setup()` (linking 22 groups in `H.GROUPS`), but `H.setup()` is only invoked inside `workspace.open()` (`lua/aiswarm/ui/workspace.lua:344`). Launching `:AISwarm pick`, `:AISwarm new`, or `:AISwarm results` before opening the workspace leaves every `AISwarm*` highlight unlinked. Furthermore, `H.GROUPS` has no active/dimmed pane border or winbar groups, no tab/chip pill tokens, and no `hl_eol`-ready row selection token. (Complements `SDD-121` in `docs/aiswarm-remediation-sdd-plan.md`.)
- **Contract & Design:**
  - Extend `H.GROUPS` in `lua/aiswarm/ui/highlights.lua` with `default = true` semantic links:
    - Focus & chrome: `AISwarmBorderActive = "DiagnosticInfo"`, `AISwarmBorderDim = "FloatBorder"`, `AISwarmWinBarActive = "Title"`, `AISwarmWinBarDim = "Comment"`.
    - Tabs & filter chips: `AISwarmTabActive = "Visual"`, `AISwarmTabInactive = "Comment"`, `AISwarmChipActive = "IncSearch"`, `AISwarmChipInactive = "Comment"`.
    - Full-row selection: `AISwarmRowSelected = "CursorLine"`.
    - Semantic badges: `AISwarmBadgeAttention = "DiagnosticError"`, `AISwarmBadgeRunning = "DiagnosticInfo"`, `AISwarmBadgeDone = "DiagnosticOk"`, `AISwarmBadgeBlocked = "DiagnosticWarn"`.
  - Add idempotent `H.ensure()` (runs `H.setup()` once per Neovim session, tracked via `H._initialized = true`, while `ColorScheme` autocmd re-runs `H.apply()` with `default = true` so user overrides are never clobbered).
  - Call `require("aiswarm.ui.highlights").ensure()` inside `aiswarm.setup()` (`lua/aiswarm/init.lua`) and lazily at entry of `ui.open`, `ui.pick`, `ui.results`, `ui.new`, `picker.pick`, `results.pick`, and `composer.open`.
- **Deliver:**
  - Updated `H.GROUPS`, `H.ensure()`, and `H.setup()` in `lua/aiswarm/ui/highlights.lua`.
  - Setup and lazy UI entry hooks across `lua/aiswarm/init.lua` and `lua/aiswarm/ui/{init,picker,results,composer}.lua`.
  - Tagged test case(s) verifying: (a) fresh Neovim calling `:AISwarm pick` / `picker.pick()` before `workspace.open()` resolves all `AISwarm*` groups; (b) explicit `vim.api.nvim_set_hl(0, "AISwarmTitle", { fg = "#ff0000" })` before `setup()` / `ColorScheme` survives `H.apply()` intact.
- **Verify:** `bash scripts/test-aiswarm.sh --task SDD-201` passes with zero failures; `:colorscheme` switches keep user-defined `AISwarm*` overrides intact.

#### [ ] SDD-202 — Focus-Aware Pane Chrome & Sticky Winbars

- **Requires:** SDD-201. **Requirement:** R07, R08. **Scope:** `lua/aiswarm/ui/workspace.lua`, `lua/aiswarm/ui/layout.lua`, `lua/aiswarm/ui/inspector.lua`, `lua/aiswarm/ui/tasks.lua`, `lua/aiswarm/ui/activity.lua`, `tests/workspace/workspace_test.lua`, `tests/workspace/inspector_test.lua`.
- **Context:** `make_win()` in `lua/aiswarm/ui/workspace.lua:312-316` creates every pane with `border = "none"`, `minimal = true`, identical `winhighlight = "NormalFloat:Normal,FloatBorder:AISwarmBorder"`, and `cursorline = name ~= "inspector"`. Meanwhile, `inspector.lua:85-107` renders the task title, provider metadata, and tab strip (`[Overview] Activity Output ...`) into lines 1–4 of the scrollable buffer, causing identity and tabs to scroll off-screen.
- **Contract & Design:**
  - **Sticky per-pane `winbar`:** Render `vim.wo[win].winbar` (using safe `%#Group#` statusline highlight segments and escaped `%` literals via `s:gsub("%%", "%%%%")`, truncated to pane interior width with `T.truncate`) whenever `M.update_chrome()` or a pane render runs:
    - Pane `[1] Tasks`: `[1] TASKS · <filter group> (<shown>/<total>)` (plus `/<text>` when filtering).
    - Pane `[2] Inspector`: `[2] <task_id> <title> [· 📌] │ [Overview] Activity Output Report Files (N) Attempts` (or `[2] INSPECTOR · no task selected`). Truncate title dynamically so all tab pills remain visible when width allows; in `narrow` mode or `< 65` cols, collapse inactive tab labels to short form or scroll tabs around active tab.
    - Pane `[3] Activity`: `[3] ACTIVITY · <All agents | pinned task_id> · <Live | Paused (N unread)> · verbose:<on|off>`.
  - **Remove scrolling chrome from `inspector.lua`:** Remove `header(task, attempt, tab)` lines from the `inspector` buffer (`lua/aiswarm/ui/inspector.lua:85-107, 332`). All 6 tabs render only their body starting at line 1, and `M.current.header` becomes `0` (so scroll/cursor clamping and rowmaps stay accurate).
  - **Focus contrast switching:** Extract helper `apply_focus_chrome()` in `workspace.lua` called on `WinEnter`, `WinLeave`, `M.focus()`, and `M.build()`:
    - Focused pane window gets `winhighlight = "NormalFloat:Normal,FloatBorder:AISwarmBorderActive,WinBar:AISwarmWinBarActive"`.
    - Inactive pane windows get `winhighlight = "NormalFloat:Normal,FloatBorder:AISwarmBorderDim,WinBar:AISwarmWinBarDim"`.
    - Preserve `cursorline = name ~= "inspector"` (or enable subtle `cursorline` on `Files`/`Attempts` only; keep `Output`/`Report`/`Overview` clean).
  - **Pane jump keys vs filter keys (ADR 0004 alignment note):** Keep `1-5` filter bindings in `tasks` untouched until Wave 3 `SDD-211` finalizes the ADR 0004 reconciliation, OR bind `<M-1>`, `<M-2>`, `<M-3>` across all workspace buffers (`M.map_keys`) to `M.focus("tasks")`, `M.focus("inspector")`, `M.focus("activity")` immediately while keeping `<Tab>`/`<S-Tab>` working. Document the exact bindings in `M.hint_variants()`.
  - **Existing test impact:** Update `tests/workspace/inspector_test.lua:117, 133` where `ui.lines(ws.buf("inspector"), 4, 5)` previously expected line 5 due to the 4-line buffer header (now line 1).
- **Deliver:**
  - `winbar` builders for `tasks`, `inspector`, and `activity` panes + `apply_focus_chrome()` on `WinEnter`/`WinLeave`/`focus()`.
  - Removal of the 4-line buffer header in `lua/aiswarm/ui/inspector.lua`.
  - `<M-1>`, `<M-2>`, `<M-3>` pane jump mappings in `workspace.lua`.
  - Updated `tests/workspace/inspector_test.lua` line-index assertions and new tests for `SDD-202` verifying winhighlight contrast shift on `<Tab>` and sticky `winbar` visibility at scroll line 500 of `Output`.
- **Verify:** `bash scripts/test-aiswarm.sh --task SDD-202` and `bash scripts/test-aiswarm.sh --task SDD-056` pass.

#### [ ] SDD-203 — Fleet Telemetry Chrome & Capacity Meter

- **Requires:** SDD-201. **Requirement:** R07, R16. **Scope:** `lua/aiswarm/ui/workspace.lua`, `lua/aiswarm/ui/text.lua`, `lua/aiswarm/store.lua`, `tests/workspace/workspace_test.lua`.
- **Context:** `M.update_chrome()` (`lua/aiswarm/ui/workspace.lua:242-263`) renders only `aiswarm  <name> <badge>   Scheduler running · 2/3 workers`. It lacks a visual capacity meter, aggregate attention jump cue, and optional session cost summary.
- **Contract & Design:**
  - Add `T.gauge(used, total, cells, icons)` in `lua/aiswarm/ui/text.lua` (default `cells = 3` or `4` when `total > 0`):
    - Unicode: `[██░] 2/3` (using `█` and `░`).
    - ASCII (`icons = "ascii"`): `[##.] 2/3`.
    - When `sched.wip` is nil/unknown or `0`, show `[?] <running>/?` without fabricating capacity.
  - Add pure helper `store.session_cost()` in `lua/aiswarm/store.lua`: sums `a.usage.cost_usd` across current/known attempts **only** when at least one attempt explicitly reports numeric `usage.cost_usd` (returns `nil` otherwise — never fabricates or estimates cost).
  - Update `M.update_chrome()` in `lua/aiswarm/ui/workspace.lua`:
    - Compose root title segments in priority order: `aiswarm · <project>` → capacity gauge (`[██░] 2/3`) → attention pill (`! <N> attention` when `counts.unacknowledged > 0` or `counts.attention > 0`) → connection/paused badge (`paused` / `offline` / `reconnecting`) → cost (`$%.2f`, only when `store.session_cost() ~= nil`).
    - Drop low-priority trailing segments (cost, then project name truncation) before calling `T.truncate(..., math.max(8, width))` so the capacity gauge and attention pill survive at `80x24` and `40x12`, and total display width never exceeds `M.dims.w - 4`.
    - Respect `icons = "ascii"` everywhere in the title (no non-ASCII codepoints when `config.ui.icons == "ascii"`).
- **Deliver:**
  - `T.gauge()` in `lua/aiswarm/ui/text.lua`.
  - `store.session_cost()` in `lua/aiswarm/store.lua`.
  - Updated `M.update_chrome()` in `lua/aiswarm/ui/workspace.lua`.
  - Tagged tests covering `40x12`, `80x24`, and `140x40` with both `icons = "unicode"` and `icons = "ascii"`, plus verifying zero cost text when `usage.cost_usd` is absent and exact `$0.42` when reported.
- **Verify:** `bash scripts/test-aiswarm.sh --task SDD-203` passes; display cell width of `root.opts.title` and `root.opts.footer` is `<= M.dims.w - 4` across all tested sizes.

#### [ ] SDD-204 — Wire `ui.motion` Spinner Loop & Full-Row Task Cards

- **Requires:** SDD-201. **Requirement:** R07, R14, R16, R17. **Scope:** `lua/aiswarm/ui/tasks.lua`, `lua/aiswarm/ui/workspace.lua`, `lua/aiswarm/ui/text.lua`, `lua/aiswarm/ui/render.lua`, `tests/workspace/workspace_test.lua`.
- **Context:** `T.ICONS.unicode.spinner` (`lua/aiswarm/ui/text.lua:5`) and `config.ui.motion` (`lua/aiswarm/config.lua:20`) are unused. Selection in `tasks.lua:107` is only a 1-character `>` prefix, worktree branch badges (`attempt.config.isolation_info.branch`) are hidden inside the inspector, `tasks._rows` (`tasks.lua:56`) grows monotonically without evicting deleted/changed-board task IDs, and left-edge severity accent bars are absent. (Addresses `SDD-127` `ui.motion` and `SDD-128` `_rows` eviction.)
- **Contract & Design:**
  - **Visibility-gated motion ticker (`workspace.lua`):**
    - Track `M._motion_timer` and `M._spinner_idx = 1` (single shared `vim.uv.new_timer()`).
    - Helper `M.sync_motion_timer()`: starts a `120 ms` repeating timer **only when** `A().config.ui.motion == true`, `M.is_open()`, `M.pane_visible("tasks")`, and `store.counts().running > 0`. Stops and closes `M._motion_timer` (`M._motion_timer = nil`) immediately in `on_close()`, `relayout()` (when `tasks` is hidden in narrow/minimal), or whenever `counts.running == 0`.
    - Each timer tick increments `M._spinner_idx` (`(idx % #icons.spinner) + 1`), sets `V.spinner_frame = M._spinner_idx`, and calls `R.mark("tasks")`.
    - Expose `M._active_motion_timer()` (or `M.stats.motion_ticks`) for deterministic verification that `motion = false` creates 0 timers/ticks and `close()` leaves 0 active timers.
  - **Full-row selection & accent bars (`tasks.lua` + `text.lua`):**
    - Extend `T.set_lines` / `apply_spans` (`lua/aiswarm/ui/text.lua:100-108`) to support `l.line_hl` (full-row extmark `{ end_row = i, hl_group = l.line_hl, hl_eol = true, priority = 50 }` or `line_hl_group = l.line_hl`).
    - In `tasks.build(store, V, opts)`:
      - When `opts.motion` (or `require("aiswarm").config.ui.motion`) is true and `t.state == "running"` (not `starting`, `stale`, or `input_required`), `state_icon()` returns `icons.spinner[(V.spinner_frame or 1) % #icons.spinner + 1]`; `row_signature()` includes `spinner_frame` **only** for running rows that animate so cached non-running rows never miss!
      - Selected task's primary and secondary lines set `line_hl = "AISwarmRowSelected"`.
      - Prefix primary/secondary lines with a 1-cell left-edge accent bar (`┃` in Unicode, `|` in ASCII) colored `AISwarmAttention` for `failed`/`input_required`/`stale`, `AISwarmRunning` for active running, `AISwarmBlocked` for blocked, or `" "` for normal rows.
      - On non-compact layouts (`width >= 60`), append compact worktree branch badge (`⎇ <branch>` or `@ <branch>` in ASCII) when `attempt.config.isolation_info.mode == "worktree"` and `branch` is set, or `shared` tag when space permits.
      - Distinguish `waiting for input` (`AISwarmAttention`), `quiet (>Xs)` (`AISwarmMuted`), and `stale` (`AISwarmStale`) cleanly on the secondary line.
  - **Bounded `tasks._rows` cache:**
    - At the end of `tasks.build()` (or via `tasks.prune(store.tasks)` called on snapshot/close), delete keys from `M._rows` not present in `store.tasks`, and cap `M._rows` at `1000` entries so memory stays bounded under large churn.
- **Deliver:**
  - `line_hl` (`hl_eol`) support in `lua/aiswarm/ui/text.lua`.
  - Shared `120 ms` `uv.new_timer()` motion ticker in `lua/aiswarm/ui/workspace.lua` with strict open/visible/running gating and cleanup.
  - Updated `tasks.build()`, `row_signature()`, `state_icon()`, and `M._rows` pruning in `lua/aiswarm/ui/tasks.lua`.
  - Tagged tests verifying: (a) `motion = false` triggers zero timer ticks; (b) `motion = true` animates spinner frames while open with a running task and stops/closes cleanly on `q` or when `counts.running == 0`; (c) selected task lines carry `AISwarmRowSelected` `hl_eol` extmarks; (d) `tasks._rows` shrinks when tasks are removed from `store.tasks`; (e) 1,000-task render budget (`< 500 ms` in `tasks.grouped_thousand_fixture`) still holds.
- **Verify:** `bash scripts/test-aiswarm.sh --task SDD-204` and `bash scripts/test-aiswarm.sh --task SDD-051` pass.

---

## 4. Wave 1 integration & regression checklist

Before closing Wave 1 and moving to Wave 2:

1. Run `bash scripts/test-aiswarm.sh --suite core` and confirm all existing `SDD-044`–`SDD-068` workspace/inspector/data_layer tests pass alongside `SDD-201`–`SDD-204`.
2. Run `bash scripts/test-aiswarm.sh --suite performance` and confirm `tasks.grouped_thousand_fixture` and render batch counts stay within budget.
3. Verify `icons = "ascii"` emits zero non-ASCII bytes in `tasks`, `inspector` winbar, `activity` winbar, and `root.opts.title`.
4. Validate this plan with `PLAN=docs/evolution/aiswarm-ui-evolution-wave1-sdd-plan.md EVIDENCE=<dir with only this wave's records> bash scripts/validate-aiswarm-plan.sh`.

# aiswarm UI Evolution — Wave 3 SDD Implementation Plan (Polish, Composer & Hardening)

Status: **Proposed** · Date: 2026-12-06 · Wave: **3 of 3** · Cards: `SDD-207`, `SDD-210`, `SDD-211`, `SDD-212`
Source: [UI evolution technical specification](aiswarm-ui-evolution-sdd-spec.md), [UX technical specification](../aiswarm-ux-technical-spec.md), [remediation SDD plan](../aiswarm-remediation-sdd-plan.md), [ADR 0004](../aiswarm-decisions/0004-layout-and-key-contract.md).

This plan covers **Wave 3 (Polish, Composer & Hardening)** of the `SDD-200` UI evolution series. It follows the repository's specification-driven execution rules (requirement → contract → implementation → observable verification → recorded evidence), the isolated test runner (`bash scripts/test-aiswarm.sh --task SDD-2xx`), and the plan validator:

```sh
PLAN=docs/evolution/aiswarm-ui-evolution-wave3-sdd-plan.md EVIDENCE=<dir with only this wave's records> bash scripts/validate-aiswarm-plan.sh
```

**Prior-wave prerequisites:** Wave 1 (`SDD-201`–`SDD-204`) and Wave 2 (`SDD-205`, `SDD-206`, `SDD-208`, `SDD-209`) should be landed first so global highlight tokens, sticky inspector winbars, per-tab `M.rows` resets, and non-destructive `suspend()`/`resume()` are in place before Wave 3 extends `inspector.lua`, `composer.lua`, `actions.lua`, and lifecycle bounds.

No card authorizes operating a user's live board, killing unrelated tmux sessions, or running paid provider tests. All checks run inside disposable sandbox boards.

---

## 1. Requirement traceability

Requirement labels follow `docs/aiswarm-implementation-sdd-plan.md` and `docs/aiswarm-remediation-sdd-plan.md`; owners in this table are the Wave 3 cards.

| Requirement | Focus of Wave 3 | Owning tasks |
|---|---|---|
| R07 Workspace | Categorized floating `?` action palette, ADR 0004 key contract reconciliation (`1-5` vs `[1-3]` pane jumps), updated `hint_variants()` | SDD-211 |
| R08 Inspector/actions | Rich Markdown `Report` rendering (Treesitter + fallback spans + optional `render-markdown.nvim`), `Overview` prompt preview and legal actions footer | SDD-207 |
| R09 Composer | Styled header card with `virt_text`/`virt_lines`, multi-draft chooser, Snacks multi-select DAG dependency picker, `--legacy` buffer import, inline diagnostics | SDD-210 |
| R14 Lifecycle cleanup | Debounced `picker.lua` refresh (`300 ms`), async `results.lua` file statting, `_health_timer` cancellation, bounded `inspector.loaded` byte-LRU & `notify.seen` pruning | SDD-212 |
| R16 Accessibility | Route `init.lua` statusline and `notify.lua` toasts through `T.icons()` so `icons = "ascii"` emits zero non-ASCII codepoints | SDD-211 |

---

## 2. Delivery order and gates

| Work package | Tasks | Completion boundary |
|---|---|---|
| 3A Rich Inspector & Composer | SDD-207, SDD-210 | `Report` renders styled Markdown and `Overview` displays prompt + legal actions; Composer renders styled header badges, multi-draft chooser, and multi-select DAG picker. |
| 3B Palette, Key Contract & Hardening | SDD-211, SDD-212 | `?` launches categorized action palette, `icons = "ascii"` covers statusline/toasts, ADR 0004 key contract is aligned, and all timers/LRU caches/pickers stay bounded under churn. |

Intra-wave dependencies: `SDD-207`, `SDD-210`, `SDD-211`, and `SDD-212` touch mostly disjoint modules (`inspector.lua`, `composer.lua`, `actions.lua`/`init.lua`/`notify.lua`, `picker.lua`/`results.lua`), with minor shared touches in `workspace.lua` (`SDD-211` + `SDD-212`) and `notify.lua` (`SDD-211` + `SDD-212`).

---

## 3. Atomic task backlog

#### [ ] SDD-207 — Rich Markdown Reports & Enhanced Overview Card

- **Requires:** none. **Requirement:** R08. **Scope:** `lua/aiswarm/ui/inspector.lua`, `lua/aiswarm/ui/highlights.lua`, `tests/workspace/inspector_test.lua`.
- **Context:** `build_report()` (`lua/aiswarm/ui/inspector.lua:218-237`) highlights only lines matching `^#` (`line 233`), leaving code fences, inline code, bold text, and `- [x]`/`- [ ]` checklists as flat text. Meanwhile, `build_overview()` (`lines 114-166`) omits both a prompt preview (`task.prompt_path`) and contextual legal actions (`actions.list(target)`). (Addresses `SDD-125`.)
- **Contract & Design:**
  - **Rich Markdown rendering in `Report` tab (`inspector.lua`):**
    - Keep `build_report()` bounded by `M.LIMITS.report_bytes` (`1 MiB`) and sanitize control sequences via `T.sanitize()`.
    - When rendering `tab == "report"`, attempt `pcall(vim.treesitter.start, buf, "markdown")` if the markdown parser is available; when switching to any other tab, call `pcall(vim.treesitter.stop, buf)` so `Overview`/`Output`/`Files`/`Attempts` never inherit Markdown parsing.
    - Add deterministic span-based styling inside `build_report()` so headless/minimal environments without a Markdown Treesitter parser still render cleanly: ATX headings (`#`..`######` -> `AISwarmHeader`/`AISwarmSection`), fenced code blocks (` ``` ` -> `AISwarmMuted` delimiters, `AISwarmValue`/`AISwarmAccent` body), inline `` `code` `` (`AISwarmId`), bold `**...**` (`AISwarmTitle`), and task checklists (`- [x]` -> `AISwarmDone`, `- [ ]` -> `AISwarmMuted`).
    - Optional `render-markdown.nvim` integration: if `package.loaded["render-markdown"]` (or `pcall(require, "render-markdown")`) is present, notify/enable rendering on the inspector window only during `tab == "report"` and disable it on other tabs (zero hard dependency).
  - **Enhanced `Overview` tab (`build_overview()`):**
    - Add **Prompt** section (`AISwarmSection`) showing the first `6` sanitized lines of the task's prompt (loaded asynchronously via `M.load("prompt", task.prompt_path, { max_bytes = 64 * 1024 })` when `task.prompt_path` exists, with `"loading…"` / `"(prompt unavailable)"` fallback). If the prompt exceeds 6 lines, add an expandable row `{ expand_prompt = true }` into `M.rows` (`… <N> more lines · Enter to expand`) so `<CR>` toggles full vs 6-line preview in place.
    - Add **Actions** section at the bottom of `Overview` listing legal actions from `require("aiswarm.ui.actions").list(actions.target(task.id, attempt and attempt.attempt_id))` as compact keycap chips (`[g] attach  [t] output  [R] report  [x] cancel`), excluding actions whose `legal == false`.
    - Preserve all existing `Overview` field labels (`Provider`, `Attempt`, `Isolation`, `Dependencies`, `Health`, `Outcome`, `Report`, `Verification`, `Cost`) so `SDD-055` (`inspector.overview_labels_are_honest`) remains green.
- **Deliver:**
  - Treesitter attach/detach lifecycle + span-based Markdown formatter + optional `render-markdown.nvim` hook in `lua/aiswarm/ui/inspector.lua`.
  - Prompt preview (async, expandable) + legal contextual actions footer in `build_overview()`.
  - Tagged tests verifying: (a) a report with `## Files changed`, fenced Lua blocks, inline code, and `- [x]` / `- [ ]` checklists produces semantic extmark spans without control characters and respects the `1 MiB` bound; (b) `Overview` shows bounded prompt lines and matches `actions.list(target)` legal actions for `queued` vs `running` vs `failed` tasks.
- **Verify:** `bash scripts/test-aiswarm.sh --task SDD-207`, `bash scripts/test-aiswarm.sh --task SDD-055`, and `bash scripts/test-aiswarm.sh --task SDD-057` pass.

#### [ ] SDD-210 — Styled Composer Card, Draft Chooser & Multi-Select DAG Picker

- **Requires:** none. **Requirement:** R09. **Scope:** `lua/aiswarm/ui/composer.lua`, `lua/aiswarm/ui/init.lua`, `lua/aiswarm/commands.lua`, `lua/aiswarm/ui/highlights.lua`, `tests/workspace/composer_test.lua`.
- **Context:** `composer.lua:54-62` renders raw `Key: value` lines, uses a manual `4,6fold` (`line 299`), auto-resumes `drafts[1]` silently (`line 271`), and `pick_dependencies` (`lines 340-360`) invokes a single-select `vim.ui.select` loop where picking 3 dependencies requires opening the menu 3 times. Moreover, `commands.lua:9-18` ignores `--legacy` when no visual range is passed. (Addresses `SDD-124`.)
- **Contract & Design:**
  - **Preserve text schema, upgrade visual card via extmarks (`composer.lua`):**
    - Keep `M.render_lines()` plain buffer keys (`Title:`, `Provider:`, `Isolation:`, `Dependencies:`, `Priority:`, `Timeout:`, `M.SEPARATOR`) intact so `M.parse()` and `SDD-061`–`SDD-064` text contracts continue to work seamlessly.
    - Enhance `M.render_hints(buf)` with:
      - Highlighted field key labels (`AISwarmField`) and visual card divider `virt_lines` above/below the header block (or styled `M.SEPARATOR` extmark).
      - Inline `virt_text` status pills on `Provider:` (available `AISwarmBadgeRunning`/`AISwarmDone` vs unavailable `AISwarmBadgeAttention`), `Isolation:` (effective path + shared/worktree pill), and `Dependencies:` (per-ID state glyph `✓`/`●`/`✗` + inline cycle check via `P.check_dependency_graph()`).
    - Enhance `show_errors(buf, errors)` (`lines 148-161`) to pair `vim.diagnostic.set()` with inline `virt_lines` error annotations directly beneath each offending field (cleared on next valid collect/submit).
  - **Draft chooser on `:AISwarm new` (`composer.open`):**
    - When `not opts.fresh and not opts.draft and not opts.edit and not opts.prefill and not opts.legacy_lines`:
      - Call `local drafts = M.drafts()`.
      - If `#drafts == 1`: keep existing behavior of resuming `drafts[1]` directly (preserving `SDD-063` `composer.drafts_persist_and_stay_scoped`), OR when `opts.chooser == true` show the chooser.
      - If `#drafts > 1`: open a Snacks picker (with `vim.ui.select` fallback when `not opts.no_ui`) listing `+ New blank task` first followed by all saved drafts (`<Title or untitled> · <updated_at> · <first prompt line>`), with prompt preview; choosing a draft opens it via `M.open({ draft = d })`, choosing `+ New blank task` opens `M.open({ fresh = true })`.
  - **Multi-select Snacks DAG dependency picker (`M.pick_dependencies`):**
    - Replace `vim.ui.select` loop (`lines 340-360`) with `Snacks.picker.pick` configured for multi-selection (`Tab` toggles items, `<CR>` confirms `picker:selected({ fallback = false })` or toggled set):
      - Each item renders `[x]`/`[ ]`, task state icon (`H.for_task(t)`), `t.id`, `t.state`, and `t.title`.
      - Selecting items shows live cycle warning if `P.check_dependency_graph(st.task_id or "NEW", selected_ids, store.tasks)` detects a cycle.
      - On confirm, writes sorted dependency IDs once to the `Dependencies:` field (`set_field(buf, "Dependencies", table.concat(list, ", "))`) and refreshes `render_hints(buf)`.
  - **`--legacy` without visual range (`commands.lua`):**
    - When `:AISwarm new --legacy` is invoked with `a.range == 0`: inspect the current buffer for `#:` metadata lines; if present, pass all lines as `prefill` with `legacy = true`; otherwise report an explicit error `"--legacy requires a visual range or a buffer containing #: headers"`.
- **Deliver:**
  - Styled header extmarks (`virt_text` pills + `virt_lines` error annotations) in `lua/aiswarm/ui/composer.lua`.
  - Multi-draft Snacks chooser when `#drafts > 1`.
  - Multi-select Snacks DAG dependency picker in `M.pick_dependencies(buf)`.
  - `--legacy` no-range buffer/error handling in `lua/aiswarm/commands.lua`.
  - Tagged tests verifying: (a) multi-select dependency confirmation writes sorted IDs in one pass and warns on cycles; (b) 2 saved drafts open the draft chooser allowing fresh task vs either draft, while 1 draft still resumes cleanly; (c) `:AISwarm new --legacy` without a range imports a `#:` buffer or errors explicitly; (d) `show_errors` attaches both diagnostics and `virt_lines`.
- **Verify:** `bash scripts/test-aiswarm.sh --task SDD-210`, `bash scripts/test-aiswarm.sh --task SDD-061`, `bash scripts/test-aiswarm.sh --task SDD-063`, and `bash scripts/test-aiswarm.sh --task SDD-064` pass.

#### [ ] SDD-211 — Categorized Action Palette (`?`) & Key Contract Alignment

- **Requires:** none. **Requirement:** R07, R16. **Scope:** `lua/aiswarm/ui/actions.lua`, `lua/aiswarm/ui/workspace.lua`, `lua/aiswarm/init.lua`, `lua/aiswarm/notify.lua`, `docs/aiswarm-decisions/0004-layout-and-key-contract.md`, `tests/workspace/workspace_test.lua`, `tests/release/health_statusline_test.lua`.
- **Context:** `actions.menu()` (`lua/aiswarm/ui/actions.lua:184-196`) delegates to plain `vim.ui.select`, hiding grouping and disabling keycap activation. `init.lua:91-93` (`statusline()`) and `notify.lua:42-55` hardcode `"⏸"`, `"…"`, `"✓"`, `"✗"`, `"●"`, `"·"` regardless of `config.ui.icons == "ascii"`. Finally, `workspace.lua:102-104` binds `1-5` to group filters while ADR 0004 (`docs/aiswarm-decisions/0004-layout-and-key-contract.md:30`) states `1-5 jump to group` and Wave 1 introduced pane-jump badges `[1]`, `[2]`, `[3]`. (Addresses `SDD-126`.)
- **Contract & Design:**
  - **Categorized floating Action Palette (`actions.lua`):**
    - Add `category` (`"navigation" | "execution" | "workspace"`) to every entry in `M.actions` (`inspect`, `output`, `report`, `transcript`, `pin` -> Navigation; `edit`, `cancel`, `retry`, `kill`, `attach` -> Execution Control; `new`, `pause`, `scheduler_start`, `refresh`, `copy_id` -> Workspace).
    - Upgrade `M.menu(target)` to render a centered `Snacks.win` floating palette (zindex `Snacks.win.zindex(60)`, falling back to `vim.ui.select` only if Snacks is unavailable):
      - Header shows target identity (`T-014 · attempt 2 · running`) or `"Workspace Actions (no task selected)"`.
      - Sections _Navigation_, _Execution Control_, and _Workspace_ rendered with `AISwarmSection` headers, keycap pills (`[x]`, `[r]`, `[g]`, `[<CR>]`) in `AISwarmKey`, legal labels in `AISwarmValue`, and illegal actions dimmed in `AISwarmMuted` with `(reason)` in `AISwarmHint`.
      - Pressing `<CR>` executes the highlighted legal action (or warns with `it.reason` if illegal); pressing an action's single-char keycap (e.g. `x`, `r`, `t`, `R`, `n`, `P`) inside the palette executes it directly after closing the palette; `q` / `<Esc>` closes without action.
      - Re-capture `M.target(target.task_id, target.attempt_id)` / revalidate on execution so stale-target protection (`SDD-052`) stays intact.
  - **ASCII-safe statusline and notifications (`init.lua`, `notify.lua`, `text.lua`):**
    - Add `paused`, `reconnecting` (or `ellipsis`), and `bullet` keys to `T.ICONS.unicode` (`paused = "⏸"`, `reconnecting = "…"`, `bullet = "·"`) and `T.ICONS.ascii` (`paused = "P"`, `reconnecting = "..."`, `bullet = "."`).
    - Update `A.statusline()` (`lua/aiswarm/init.lua:84-96`) and `notify.on_task` / `notify.on_activity` (`lua/aiswarm/notify.lua:37-57`) to read glyphs from `require("aiswarm.ui.text").icons()`. Default `"unicode"` output stays byte-for-byte identical to `SDD-095` (`health_statusline_test.lua:59-66`), while `icons = "ascii"` emits zero bytes `> 0x7F`.
  - **ADR 0004 key contract alignment (`workspace.lua` + ADR 0004):**
    - Align `1-5` in `tasks` pane and `[1-3]` pane jumps cleanly: either (a) bind `<M-1..3>` (or `g1..g3`) to pane focus jumps `[1]`, `[2]`, `[3]` and keep `1-5` as group filters (amending `docs/aiswarm-decisions/0004-layout-and-key-contract.md` explicitly with rationale and updating `M.hint_variants()`), or (b) bind `1-5` to jump cursor to group headers and `f1..f5` to filter chips. Choose **(a) keep `1-5` for quick filter chips + `<M-1..3>` for pane jumps** OR **bind `1-5` per ADR 0004** — whichever choice is taken, **update ADR 0004, `workspace.lua`, `M.hint_variants()`, and `doc/aiswarm.txt` in lockstep** so footer promises, keymaps, and ADR 0004 never diverge.
- **Deliver:**
  - Categorized `Snacks.win` palette in `lua/aiswarm/ui/actions.lua` with section headers, keycaps, disabled reasons, and direct keycap dispatch.
  - `T.icons()` wiring in `lua/aiswarm/ui/text.lua`, `lua/aiswarm/init.lua`, and `lua/aiswarm/notify.lua`.
  - Synchronized key contract across `lua/aiswarm/ui/workspace.lua`, `M.hint_variants()`, and `docs/aiswarm-decisions/0004-layout-and-key-contract.md`.
  - Tagged tests verifying: (a) `?` palette renders all 3 categories, separates legal vs disabled actions with reasons for `queued`/`running`/`failed` tasks, and activates via `<CR>` or keycap; (b) `icons = "ascii"` emits zero non-ASCII codepoints across `workspace`, `statusline()`, and `notify` toasts; (c) key contract test verifies every advertised footer hint executes its documented handler.
- **Verify:** `bash scripts/test-aiswarm.sh --task SDD-211`, `bash scripts/test-aiswarm.sh --task SDD-052`, and `bash scripts/test-aiswarm.sh --task SDD-095` pass.

#### [ ] SDD-212 — Bounded Caches, Debounced Picker & Lifecycle Cleanup

- **Requires:** none. **Requirement:** R14. **Scope:** `lua/aiswarm/ui/picker.lua`, `lua/aiswarm/ui/results.lua`, `lua/aiswarm/ui/workspace.lua`, `lua/aiswarm/ui/inspector.lua`, `lua/aiswarm/notify.lua`, `tests/workspace/workspace_test.lua`.
- **Context:** `picker.lua:99-104` schedules `picker:find({ refresh = true })` on every `store.subscribe` event (excluding `activity`/`connection`), causing excessive finder churn under rapid `health` bursts. `results.lua:15, 18` runs synchronous `vim.uv.fs_stat` inside `M.items()` on the command path. `workspace.on_close()` (`workspace.lua:382-393`) does not cancel `M._health_timer`, `inspector.loaded` has no byte/entry LRU bound (risking unbounded growth while suspended), and `notify.seen` (`notify.lua:30-31`) grows unbounded across long sessions. (Addresses `SDD-128` and `SDD-129` results picker.)
- **Contract & Design:**
  - **Debounced picker refresh with cursor preservation (`picker.lua`):**
    - Add `M.REFRESH_DEBOUNCE_MS = 300` and a single coalescing timer `refresh_timer` in `M.pick()`.
    - On `store.subscribe`, ignore `activity` and `connection`, and coalesce `control`/`snapshot`/`health` events into one `picker:find({ refresh = true })` per `300 ms` window; capture current `item.id` before refresh and restore list cursor to that `item.id` if still present.
    - Stop and close `refresh_timer` inside `on_close()`.
  - **Non-blocking `results.lua` report discovery:**
    - Replace synchronous `vim.uv.fs_stat` loop in `results.lua:8-27` with:
      1. Pure metadata builder `M.items_from_store()` using `a.report and a.report.status ~= "missing"` / `a.paths.report` (zero blocking `fs_stat` on open), plus
      2. Async `vim.uv.fs_stat` verification batch (`M.resolve_async(candidates, cb)`) that filters/annotates existence asynchronously and refreshes the open Snacks picker items (`picker:find({ refresh = true })`) once complete, ensuring `:AISwarm results` opens instantaneously without blocking Neovim's main loop.
  - **Workspace timer cancellation & bounded LRU caches (`workspace.lua`, `inspector.lua`, `notify.lua`):**
    - In `workspace.on_close()` (and `suspend()` for transient timers): cancel and close `M._health_timer` (`if M._health_timer then pcall(M._health_timer.stop, M._health_timer); M._health_timer = nil end` — or track via `vim.uv.new_timer()` instead of `vim.defer_fn` so cancellation is deterministic!) and stop/close `M._motion_timer`.
    - Bound `inspector.loaded` (`lua/aiswarm/ui/inspector.lua`): enforce LRU eviction capped at `M.LIMITS.cache_entries = 64` and `M.LIMITS.cache_bytes = 16 * 1024 * 1024` (always protecting keys belonging to `V.target()` / `M.current` from eviction while suspended).
    - Bound `notify.seen` (`lua/aiswarm/notify.lua`): maintain an ordered ring/queue (`M.MAX_SEEN = 2000`) evicting the oldest key once exceeded, and cancel `M.timer` cleanly in `M.detach()` (when using a `uv` timer or resetting pending).
- **Deliver:**
  - `300 ms` coalesced refresh timer + cursor preservation + cleanup in `lua/aiswarm/ui/picker.lua`.
  - Non-blocking async `vim.uv.fs_stat` batching in `lua/aiswarm/ui/results.lua`.
  - Deterministic timer cancellation (`_health_timer`, `_motion_timer`) in `lua/aiswarm/ui/workspace.lua`.
  - Byte/entry-bounded LRU in `lua/aiswarm/ui/inspector.lua` and `MAX_SEEN` eviction in `lua/aiswarm/notify.lua`.
  - Tagged tests verifying: (a) emitting 200 telemetry/health events in 500 ms triggers `<= 3` picker `finder` executions and preserves cursor item ID; (b) `results.pick()` issues zero synchronous `fs_stat` calls before opening; (c) 20 open/close workspace cycles leave zero active workspace timers and flat `inspector.loaded` / `notify.seen` / `tasks._rows` sizes.
- **Verify:** `bash scripts/test-aiswarm.sh --task SDD-212`, `bash scripts/test-aiswarm.sh --task SDD-060`, and `bash scripts/test-aiswarm.sh --task SDD-067` pass.

---

## 4. Wave 3 integration & regression checklist

Before closing Wave 3 (and the entire `SDD-200` UI Evolution series):

1. Run full suites:
   - `bash scripts/test-aiswarm.sh --suite core`
   - `bash scripts/test-aiswarm.sh --suite performance`
   - `bash scripts/test-aiswarm.sh --suite reliability`
2. Verify `icons = "ascii"` across workspace, statusline, notifications, picker, and results emits zero non-ASCII codepoints.
3. Verify zero orphaned `uv` timers and bounded cache sizes after 20 repeated workspace open/suspend/resume/close cycles.
4. Validate this plan with `PLAN=docs/evolution/aiswarm-ui-evolution-wave3-sdd-plan.md EVIDENCE=<dir with only this wave's records> bash scripts/validate-aiswarm-plan.sh`.

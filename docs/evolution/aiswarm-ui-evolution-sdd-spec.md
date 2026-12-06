# aiswarm.nvim — UX/UI Evolution Technical Specification (SDD-200 Series)

Status: **Proposed** · Date: 2026-12-06 · Target Repo: `/Users/bsaenz/Projects/AgentsOrchestrator/aiswarm.nvim` · Complements: [UX technical specification](aiswarm-ux-technical-spec.md), [implementation audit](aiswarm-implementation-audit.md), [remediation SDD plan](aiswarm-remediation-sdd-plan.md), [ADR 0004](aiswarm-decisions/0004-layout-and-key-contract.md)

---

## 1. Executive Summary & Root-Cause Diagnosis

`aiswarm.nvim` already has an unusually strong foundation: a durable v3 write-ahead control journal, attempt-scoped telemetry streams, a coalescing 16 ms render scheduler (`lua/aiswarm/ui/render.lua`), display-cell-safe UTF-8 primitives (`lua/aiswarm/ui/text.lua`), and responsive breakpoints (`lua/aiswarm/ui/layout.lua`).

However, reading the UI layer (`lua/aiswarm/ui/*.lua`, 2,506 lines) reveals **why the interface currently feels flat, static, and frustrating to live inside** compared to modern TUI benchmarks (`lazygit`, `posting`, `superfile`, `k9s`, `btop`, `anomalyco/opencode`, `nvzone/volt`, and `overseer.nvim`):

| Diagnosis Area                                  | Verified Code Evidence                                                                                                                                                                                                                                           | User-Perceived Symptom                                                                                                                                                        |
| ----------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| **Zero Pane Focus Contrast**                    | `ui/workspace.lua:312-316` creates every pane with `border = "none"`, `minimal = true`, and identical `winhighlight = "NormalFloat:Normal,FloatBorder:AISwarmBorder"`; `cursorline` is disabled in the inspector (`name ~= "inspector"`).                        | You cannot tell at a glance which pane (`tasks`, `inspector`, `activity`) owns keyboard focus; the whole window reads as one flat grey sheet.                                 |
| **Scrolling Chrome Instead of Sticky Winbars**  | `ui/inspector.lua:85-107` places task title, provider metadata, and the tab strip (`[Overview] Activity Output ...`) inside lines 1–4 of the scrollable buffer.                                                                                                  | Scrolling down in `Output`, `Report`, or `Overview` scrolls the task identity and tabs off-screen.                                                                            |
| **Static, Under-Layered Highlights**            | `ui/highlights.lua:3-17` links all 22 groups to basic defaults (`Title`, `Comment`, `Visual`) and is only invoked inside `workspace.open()` (`ui/workspace.lua:344`).                                                                                            | `:AISwarm pick`, `:AISwarm new`, and `:AISwarm results` open uncolored if opened before the workspace; there are no pill/badge surfaces, active/dimmed borders, or tab pills. |
| **Dead Motion & Missing Telemetry Affordances** | `ui/text.lua:5` defines `spinner` frames and `config.lua:20` validates `ui.motion`, yet neither is wired; no worker-capacity bar or activity pulse exists in `update_chrome()`.                                                                                  | Running agents look frozen unless a line of text changes; "quiet" vs. "actively streaming" vs. "stalled" is hard to read in 100 ms.                                           |
| **Split Attention Model**                       | `store.lua:189-194` routes only `t.state == "failed"` into `attention`; `input_required` and `stale` remain in `RUNNING`.                                                                                                                                        | An agent blocked waiting for human input hides inside `RUNNING` instead of escalating to `ATTENTION`.                                                                         |
| **Destructive Drill-Down**                      | `ui/inspector.lua:419,433,435,448` calls `ws().close()` when opening a changed file, diff, or transcript—triggering `on_close()` -> `inspector.clear()`.                                                                                                         | Inspecting one file nukes the workspace and clears cached reads, breaking orchestration flow.                                                                                 |
| **Text-Only Reports & Heavy Output Polling**    | `ui/inspector.lua:233` highlights only `#` headings in `Report`; `Output` has no search (`view_state.output.search` unused), no ANSI color option, and line 318 re-reads/re-splits up to 2 MiB every 1 s.                                                        | Agent reports look like raw Markdown; live logs lack color/search and waste CPU.                                                                                              |
| **Friction in Composer & Action Menus**         | `ui/composer.lua:54-62,340-360` uses plain `Key: value` text, manual `4,6fold`, and repeated single-select `vim.ui.select` for dependencies; `ui/actions.lua:190` uses plain `vim.ui.select`.                                                                    | Composing DAG workflows or discovering contextual actions feels like filling out an INI file instead of using a modern command deck.                                          |
| **Key Contract & Binding Drift**                | `ui/activity.lua:99` defines `pin_scope` with no keybinding while `workspace.lua:285` advertises `p pin`; `workspace.lua:102-104` binds `1-5` to filters instead of ADR 0004 group jumps; `inspector.lua` doesn't reset `M.rows` on non-file/attempt tabs (D09). | Footer promises shortcuts that do something else or fail silently; `Enter` on Overview can trigger stale rows.                                                                |

---

## 2. Design Principles & Reference Patterns

This specification adapts proven visual and ergonomic patterns from leading open-source TUIs while preserving `aiswarm.nvim`'s core constraints (Neovim 0.10.4+, `snacks.nvim`, zero mandatory Nerd Font via `icons = "ascii" | "unicode"`, and strict honesty about state):

1. **Focus-First Command Deck (`jesseduffield/lazygit` + `darrenburns/posting`):** Every visible pane owns a sticky `winbar` with a numbered jump badge (`[1]`, `[2]`, `[3]`), active vs. inactive border/title contrast, and full-row cursor highlight (`hl_eol`).
2. **Fleet Telemetry at a Glance (`derailed/k9s` + `aristocratos/btop`):** A compact, 1-line fleet header renders worker capacity meter (`[██░] 2/3`), active state counts, unacknowledged attention pill, and optional cost/throughput summary without consuming vertical task space.
3. **Structured Progressive Disclosure (`anomalyco/opencode` + `yorukot/superfile` + `stevearc/overseer.nvim`):** Replace text walls with semantic badges, collapsible tool/section blocks, rich Markdown/SGR rendering, and compact vs. expanded row density.
4. **Non-Destructive Drill-Down (`folke/sidekick.nvim` + `yetone/avante.nvim`):** Opening a file, inline diff, or full transcript **suspends** the floating workspace (keeping buffers, cache, selection, and scroll state intact) and restores it cleanly when the user returns.
5. **Componentized Overlays (`nvzone/volt` + `folke/snacks.nvim`):** Replace raw `vim.ui.select` menus with multi-select Snacks pickers (for DAG dependencies & drafts) and a categorized floating action palette.

---

## 3. Proposed Workspace Visual Redesign

### 3.1 Target Wide Layout (`>= 110 cols x >= 28 rows`)

```text
╭─ 󱐋 aiswarm · my-project ──── [██░] 2/3 workers · ! 2 attention · $0.42 ───────────────────────╮
│ All 8   Running 2   Attention 2   Queued 2   Finished 2                          / filter     │
├──────────────────────────────────────────┬────────────────────────────────────────────────────┤
│ [1] TASKS · running + attention          │ [2] INSPECTOR · T-014 Add session refresh · 📌     │
│                                          │  Overview │ Activity │ Output │ Report │ Files (3) │
│ ▾ ATTENTION · 2                          ├────────────────────────────────────────────────────┤
│ ┃ ! T-012  Refresh integration           │  Provider   codex · Attempt #2 · 01:42             │
│ ┃   Failed · exit 1 · 3m ago             │  Worktree   ⎇ feature/session (isolated)           │
│   ? T-015  Update login copy             │  Status     ◔ Waiting for input · 18s ago          │
│     Needs input · "Run migration?"       │  Deps       T-009 ✓ · blocks T-016                 │
│                                          │                                                    │
│ ▾ RUNNING · 1                            │  ── Prompt ──────────────────────────────────────  │
│ ▸ ⠙ T-014  Add session refresh           │  Implement token refresh rotation with unit tests  │
│     codex · testing · 12s ago · ⎇ feat/s │  and update middleware error handling.             │
│                                          │                                                    │
│ ▾ QUEUED · 2                             │  ── Live Health ─────────────────────────────────  │
│   ◌ T-016  Wire refresh UI               │  Heartbeat  ● live (2s ago)   Output 12s ago       │
│     Blocked by T-012 · prio 50           │  Activity   Running focused auth test suite        │
│   ○ T-017  Cleanup stale cookies         │  Report     Pending (attempt running)              │
│     Ready · prio 40                      │  Actions    [g] attach  [t] output  [x] cancel     │
├──────────────────────────────────────────┴────────────────────────────────────────────────────┤
│ [3] ACTIVITY · All agents · Live · 0 unread · verbose:off                                     │
│ 14:32:05 │ T-015 │ claude │ input  │ Waiting for confirmation: "Run migration?"               │
│ 14:32:06 │ T-014 │ codex  │ tool   │ Running authentication tests (14/18 passing)             │
│ 14:32:07 │ T-012 │ mock   │ error  │ Test fixture exited with code 1                          │
╰─ [Tab] pane  [1-3] jump  [Enter] inspect  [n] new  [d] diff  [P] pause  [?] actions  [q] quit ╯
```

### 3.2 Architecture & Focus-Aware Chrome (Diagram 1)

This diagram illustrates how the current monolithic `root` border + scrolling buffers evolve into a **Focus-Aware Command Deck** with per-pane `winbar`s, active/dimmed highlight switching on `WinEnter`, and a dedicated fleet status header.

#### Mermaid (`flowchart TB`)

```mermaid
flowchart TB
    subgraph RootFrame["Snacks Root Container (border=rounded)"]
        TopBar["Fleet Telemetry Chrome (project, capacity meter, attention pill, connection)"]
        FilterStrip["Sticky Filter Strip / Quick Chips (All, Running, Attention, Queued, Finished)"]

        subgraph BodyGrid["Workspace Grid (wide / medium / narrow)"]
            subgraph TasksPane["Pane [1] Tasks"]
                TasksWinbar["Sticky Winbar: [1] TASKS + active filter + count"]
                TasksBuf["Tasks Buffer: Full-row extmark highlight + spinner + branch badge"]
            end

            subgraph InspectorPane["Pane [2] Inspector"]
                InspWinbar["Sticky Winbar: [2] T-014 title + pin badge + Tab Pills"]
                InspBuf["Inspector Body: Overview / Activity / Output / Report / Files / Attempts"]
            end
        end

        subgraph ActivityTray["Pane [3] Activity Tray (wide) / Tab (medium)"]
            ActWinbar["Sticky Winbar: [3] ACTIVITY + scope pin + follow/unread + verbose"]
            ActBuf["Activity Feed: Severity gutter + aligned columns + burst counts"]
        end

        FooterBar["Contextual Keyhint Footer (adapts to focused pane + terminal width)"]
    end

    FocusEvt["WinEnter / WinLeave Autocmd"] -->|"Sets active vs dimmed FloatBorder & WinBar"| TasksPane
    FocusEvt -->|"Sets active vs dimmed FloatBorder & WinBar"| InspectorPane
    FocusEvt -->|"Sets active vs dimmed FloatBorder & WinBar"| ActivityTray
    FocusEvt -->|"Updates contextual hints"| FooterBar
    TasksBuf -->|"Selection V.selected (id, attempt)"| InspBuf
```

#### D2 (`direction: down`)

```d2
direction: down

focus_controller: "Focus Controller (WinEnter / WinLeave / Tab / 1-3)" {
  shape: diamond
}

root: "Snacks Root Frame (rounded border)" {
  fleet_chrome: "Top Fleet Chrome\n(Project · [██░] Workers · ! Attention · Connection)" {
    style.fill: "#1e222a"
  }

  body: "Workspace Body Grid" {
    direction: right

    tasks: "Pane [1] Tasks" {
      winbar: "Sticky Winbar: [1] TASKS · Filter Chips · Search"
      buffer: "Tasks Buffer\n- Full-row hl_eol selection\n- Animated spinner (motion=true)\n- Worktree & Attention badges"
    }

    inspector: "Pane [2] Inspector" {
      winbar: "Sticky Winbar: [2] Task ID + Title + Pin + [Overview|Activity|Output|Report|Files|Attempts]"
      buffer: "Inspector Buffer\n- Overview: prompt snippet + health + actions\n- Report: Treesitter / render-markdown\n- Output: search + SGR/stderr + incremental tail"
    }
  }

  activity: "Pane [3] Activity Tray (wide) / Tab (medium)" {
    winbar: "Sticky Winbar: [3] ACTIVITY · Pinned Scope · Follow/Unread · Verbose"
    buffer: "Activity Buffer\n- Severity gutter bar\n- Attempt-aware burst coalescing"
  }

  footer: "Contextual Keyhint Footer\n(Focused Pane Actions + Responsive Width Variants)"
}

focus_controller -> root.body.tasks: "Active/Dimmed WinBar + Border"
focus_controller -> root.body.inspector: "Active/Dimmed WinBar + Border"
focus_controller -> root.activity: "Active/Dimmed WinBar + Border"
focus_controller -> root.footer: "Update Keyhints"
root.body.tasks.buffer -> root.body.inspector.buffer: "Sync V.target()"
```

---

## 4. Technical Architecture & Reactive Pipelines

### 4.1 Reactive Render, Motion & Highlight Pipeline (Diagram 2)

Currently, `highlights.setup()` runs only inside `workspace.open()`, `ui.motion` is dead config, `tasks._rows` and `notify.seen` grow without eviction, `picker` re-runs its finder on every single `health` event, and `inspector` re-splits up to 2 MiB on every 1 s poll.

The target architecture moves theme registration to plugin setup, introduces a **visibility-gated motion ticker** (driving `spinner` glyphs and relative `age` labels when `ui.motion = true`), and enforces **bounded LRU caches** plus **incremental tail offset reads**.

#### Mermaid (`flowchart LR`)

```mermaid
flowchart LR
    Boot["Plugin Setup / Lazy Load"] -->|"ColorScheme autocmd + default=true"| HL["Global Highlight Registry (Active/Dimmed/Pill/Badge groups)"]

    Store["Normalized Store (tasks, attempts, activity)"] -->|"control / snapshot"| Sched["Render Scheduler (16ms coalesce)"]
    Store -->|"health (debounced 250ms)"| Sched
    Store -->|"debounced 300ms"| Picker["Snacks Picker (if open)"]

    Motion["Motion Ticker (120ms timer, only when workspace visible & ui.motion=true)"] -->|"updates spinner frame"| Sched
    Motion -->|"stops immediately on close/hide"| Sched

    Sched -->|"dirty & visible only"| TasksRender["Tasks Builder (LRU row cache, max 1000)"]
    Sched -->|"dirty & visible only"| InspRender["Inspector Builder (Incremental byte-offset tail + rowmap reset)"]
    Sched -->|"dirty & visible only"| ActRender["Activity Builder (Windowed tail + severity spans)"]

    TasksRender --> LazyExt["Viewport Lazy Extmarks (T.set_lines)"]
    InspRender --> LazyExt
    ActRender --> LazyExt
    LazyExt --> Winbar["Sticky Winbars & Chrome Update"]
```

#### D2 (`direction: right`)

```d2
direction: right

boot: "Plugin Entry\n(setup / command / picker)" -> hl_reg: "Global Highlight Registry\n(ActiveBorder, Pills, Badges)"

store: "Normalized Store\n(tasks, attempts, activity)"

store -> sched: "snapshot / control / activity"
store -> health_deb: "health event (250ms throttle)" -> sched: "Coalesced dirty batch (16ms)"
store -> picker_deb: "debounced refresh (300ms)" -> picker: "Live Snacks Picker"

motion: "Motion Ticker\n(120ms, gated on visible + ui.motion)" -> sched: "Spinner frame tick"

sched -> builders: "Only visible + dirty views" {
  tasks_b: "Tasks Builder\n- LRU Row Cache\n- Full-row hl_eol extmark"
  insp_b: "Inspector Builder\n- Offset-keyed Loader Cache\n- Incremental tail append\n- Per-tab rowmap reset"
  act_b: "Activity Builder\n- Severity gutter extmarks\n- Pinned scope indicator"
}

builders -> extmarks: "Viewport Lazy Extmarks\n(T.set_lines)" -> chrome: "Sticky Winbars + Fleet Chrome"
```

---

### 4.2 Unified Attention Model & Non-Destructive Drill-Down (Diagram 3)

Two critical UX workflows need state-machine alignment:

1. **Attention Escalation (`store.lua`):** An orchestrator UI's #1 job is surfacing blocked humans-in-the-loop. Tasks with `health.input_required` or `health.stale` (and failed/orphaned tasks) must surface in the `ATTENTION` group with distinct severity styling and a single jump key (`A` or `]a`/`[a`).
2. **Non-Destructive Drill-Down (`ui/inspector.lua` + `ui/workspace.lua`):** Pressing `<CR>` (open file), `d` (diff), or `o` (full transcript) must **suspend** the workspace rather than calling `ws().close()` and `inspector.clear()`. Returning via `:bd`, `q`, or `<leader>Aa` restores the workspace with exact selection, tab, scroll offset, and cached reads.

#### Mermaid (`stateDiagram-v2`)

```mermaid
stateDiagram-v2
    [*] --> Queued
    Queued --> Blocked: "Unsatisfied depends_on"
    Blocked --> Queued: "Dependencies succeeded"
    Queued --> Running: "Attempt reserved & spawned"
    Queued --> Cancelled: "Cancel (no requeue)"

    Running --> Attention_Input: "health.input_required set"
    Running --> Attention_Stale: "No heartbeat > 3 intervals"
    Attention_Input --> Running: "Input provided / resumed"
    Attention_Stale --> Running: "Reconciled alive"

    Running --> Attention_Failed: "Exit != 0 or orphaned"
    Attention_Stale --> Attention_Failed: "Reconciled dead"
    Running --> Succeeded: "Exit == 0"
    Running --> Cancelled: "Cancel confirmed"

    Attention_Failed --> Queued: "Explicit Retry (new attempt)"
    Succeeded --> Queued: "Explicit Retry (new attempt)"
    Cancelled --> Queued: "Explicit Retry (new attempt)"

    state "Workspace Drill-Down Lifecycle" as WSDL {
        [*] --> WorkspaceOpen
        WorkspaceOpen --> SuspendedForEditOrDiff: "CR file / d diff / o transcript"
        SuspendedForEditOrDiff --> WorkspaceOpen: "Return (<leader>Aa or WinClosed on target)"
        WorkspaceOpen --> WorkspaceClosed: "q / explicit close"
    }
```

#### D2 (`direction: right`)

```d2
direction: right

task_lifecycle: "Task & Attention Routing (store.lua)" {
  queued: "QUEUED\n(Ready)"
  blocked: "QUEUED\n(Blocked by dep)"
  running: "RUNNING\n(Live worker)"
  attn_input: "ATTENTION\n(Input Required)" {
    style.stroke: "#e5c07b"
  }
  attn_stale: "ATTENTION\n(Telemetry Stale)" {
    style.stroke: "#e5c07b"
  }
  attn_failed: "ATTENTION\n(Failed / Orphaned)" {
    style.stroke: "#e06c75"
  }
  finished: "FINISHED\n(Succeeded / Cancelled)" {
    style.stroke: "#98c379"
  }

  queued -> blocked: "Unsatisfied dep"
  blocked -> queued: "Dep succeeded"
  queued -> running: "Worker spawned"
  running -> attn_input: "input_required"
  running -> attn_stale: "heartbeat timeout"
  attn_input -> running: "Resumed"
  attn_stale -> running: "Reconcile alive"
  running -> attn_failed: "Error / Orphan"
  attn_stale -> attn_failed: "Reconcile dead"
  running -> finished: "Exit 0 / Cancel"
  attn_failed -> queued: "Retry (new attempt)"
  finished -> queued: "Retry (new attempt)"
}

drilldown: "Workspace Drill-Down (workspace.lua)" {
  open: "Workspace Open\n(Cached + Live)"
  suspended: "Workspace Suspended\n(Hidden, state + cache retained)"
  closed: "Workspace Closed\n(Resources released)"

  open -> suspended: "CR file / d diff / o transcript"
  suspended -> open: "Return / <leader>Aa / :bd target"
  open -> closed: "q / :AISwarm close"
}
```

---

### 4.3 Rich Prompt-First Composer & DAG Dependency Flow (Diagram 4)

Replacing raw `Title:` text prefixes and repeated single-select `vim.ui.select` calls in `lua/aiswarm/ui/composer.lua` with inline extmark badges, a collapsible metadata header card, a true **Snacks multi-select DAG dependency picker**, and a **draft chooser** makes task creation feel first-class.

#### Mermaid (`sequenceDiagram`)

```mermaid
sequenceDiagram
    actor User
    participant Comp as Composer Buffer
    participant Pick as Snacks Multi-Picker
    participant Val as Protocol & DAG Validator
    participant CLI as Backend (aiswarm add/set)
    participant WS as Workspace

    User->>Comp: Open (:AISwarm new / n)
    alt Existing project drafts > 0
        Comp->>Pick: Show Draft Chooser (Fresh vs Resume draft)
        Pick-->>Comp: Selected draft or fresh template
    end
    Comp-->>User: Render styled header card (extmark badges + fold summary)

    User->>Comp: Press Ctrl-d (Dependencies)
    Comp->>Pick: Open Snacks multi-select (tasks + state icons + cycle check)
    User->>Pick: Toggle multiple tasks with Tab, confirm CR
    Pick-->>Comp: Update Dependencies field + re-render virt_text badges

    User->>Comp: Edit prompt & press Ctrl-s / :w
    Comp->>Val: Validate fields + check_dependency_graph()
    alt Validation Error
        Val-->>Comp: Inline diagnostic + virtual_lines error + jump to field
    else Valid
        Comp->>CLI: Submit atomic add/set (--expect-revision)
        CLI-->>Comp: Created/Updated task_id
        Comp->>WS: Discard draft, focus new task in Workspace
    end
```

#### D2 (`shape: sequence_diagram`)

```d2
shape: sequence_diagram

user: User
composer: Composer Buffer
picker: Snacks Multi-Picker
validator: Protocol & DAG Validator
backend: Backend CLI (add / set)
workspace: Workspace

user -> composer: Open (:AISwarm new or n)
composer -> picker: Check project drafts (show chooser if > 0)
picker -> composer: Return selected draft or fresh buffer
composer -> user: Render extmark header badges & prompt card

user -> composer: Press Ctrl-d (Dependencies)
composer -> picker: Launch multi-select task picker (with states)
user -> picker: Toggle multiple deps (Tab) + Confirm (Enter)
picker -> composer: Write sorted IDs + update inline badges

user -> composer: Press Ctrl-s / :w to submit
composer -> validator: check_task_fields() + check_dependency_graph()
validator -> composer: Return ok or inline diagnostics + cursor jump
composer -> backend: Atomic add / set (--expect-revision)
backend -> composer: Confirm task_id
composer -> workspace: Discard draft + select task_id
```

---

## 5. SDD Specification Backlog (SDD-201 through SDD-212)

To integrate cleanly with `docs/aiswarm-remediation-sdd-plan.md` (which owns `SDD-108`–`SDD-146`), these UX/UI evolution cards use the `SDD-201`+ namespace.

### Phase 1 — Visual Polish, Focus Contrast & Global Theme (High Impact, Low Risk)

#### [ ] SDD-201 — Global Highlight Registry & Layered Surface Tokens

- **Scope:** `lua/aiswarm/ui/highlights.lua`, `lua/aiswarm/init.lua`
- **Problem:** `highlights.setup()` only executes in `workspace.open()`; all 22 groups link to flat defaults with no active/inactive border distinction, no pill/badge highlights, and no full-row selection token.
- **Deliver:**
  - Call `highlights.setup()` during `aiswarm.setup()` and lazily on any UI entry point (`pick`, `results`, `composer`, `workspace`).
  - Add semantic UI tokens with `default = true`:
    - `AISwarmBorderActive` (`FloatTitle` / `DiagnosticInfo` fg), `AISwarmBorderDim` (`FloatBorder` / `Comment` fg)
    - `AISwarmWinBarActive`, `AISwarmWinBarDim`
    - `AISwarmTabActive` (`Visual` / `IncSearch` style), `AISwarmTabInactive` (`Comment`)
    - `AISwarmChipActive`, `AISwarmChipInactive`
    - `AISwarmRowSelected` (`CursorLine` / `Visual` for `hl_eol` extmark)
    - `AISwarmBadgeAttention`, `AISwarmBadgeRunning`, `AISwarmBadgeDone`, `AISwarmBadgeBlocked`
- **Verify:** Opening `:AISwarm pick`, `:AISwarm new`, or `:AISwarm results` in a fresh Neovim instance (without opening the workspace first) renders full semantic colors; `:colorscheme` switches reapply defaults without clobbering user overrides.

#### [ ] SDD-202 — Focus-Aware Pane Chrome & Sticky Winbars

- **Scope:** `lua/aiswarm/ui/workspace.lua`, `lua/aiswarm/ui/layout.lua`, `lua/aiswarm/ui/inspector.lua`, `lua/aiswarm/ui/tasks.lua`, `lua/aiswarm/ui/activity.lua`
- **Problem:** Panes share identical borders and lack winbars; the inspector's task header and tab strip scroll out of view.
- **Deliver:**
  - Enable window-local `winbar` on `tasks`, `inspector`, and `activity` panes (rendering `[1] TASKS ...`, `[2] T-014 ... [Overview] Activity ...`, `[3] ACTIVITY ...`).
  - Remove the 4-line scrolling header/tab lines from `inspector.lua` buffer content so all 6 tabs scroll only their own body.
  - On `WinEnter` / `WinLeave` / `M.focus()`, update each pane's `winhighlight` (`FloatBorder:AISwarmBorderActive` vs `AISwarmBorderDim`, `WinBar:AISwarmWinBarActive` vs `AISwarmWinBarDim`).
  - Bind `1`, `2`, `3` (or `<M-1..3>` / explicit pane jump) consistently with ADR 0004 or document the split between filter keys and pane-jump keys cleanly in the footer.
- **Verify:** Cycling panes with `<Tab>` visibly shifts border/winbar contrast; scrolling to line 500 of `Output` keeps the task ID, pin state, and active tab visible in the inspector winbar.

#### [ ] SDD-203 — Fleet Telemetry Chrome & Capacity Meter

- **Scope:** `lua/aiswarm/ui/workspace.lua`, `lua/aiswarm/ui/text.lua`, `lua/aiswarm/store.lua`
- **Problem:** `update_chrome()` shows only plain text `Scheduler running · 2/3 workers`.
- **Deliver:**
  - Render a compact capacity gauge (`[██░] 2/3` in Unicode or `[##.] 2/3` in ASCII) in the root title bar, plus aggregate unacknowledged attention count and aggregate session cost (when `usage.cost_usd` is reported by any attempt—never fabricated).
  - Add a clickable/key-jumpable attention summary when `counts.attention > 0` (`! 2 attention · ]a next`).
- **Verify:** Title/footer stay strictly within `M.dims.w - 4` display cells at `40x12`, `80x24`, and `140x40` with both `icons = "unicode"` and `icons = "ascii"`.

#### [ ] SDD-204 — Wire `ui.motion` Spinner Loop & Full-Row Task Cards

- **Scope:** `lua/aiswarm/ui/tasks.lua`, `lua/aiswarm/ui/workspace.lua`, `lua/aiswarm/ui/render.lua`
- **Problem:** `T.ICONS.unicode.spinner` and `ui.motion` are unused; selection is only a 1-char `>` glyph; worktree branch and heartbeat freshness are hidden inside the inspector.
- **Deliver:**
  - Start a single shared `120 ms` `uv.new_timer()` animation loop **only** when `config.ui.motion == true`, the workspace is open and visible, and at least one task is `running` or `starting`. Stop it immediately on close/hide or when `counts.running == 0`.
  - Add full-line `hl_eol` extmark highlighting for the currently selected task's primary + secondary lines.
  - Surface worktree branch badge (`⎇ feat/auth`) or `shared` tag compactly on wide layouts, and distinguish `waiting for input`, `quiet (>60s)`, and `stale` with unmistakable left-edge accent bars (`┃`).
  - Bound `tasks._rows` memoization cache (evict task IDs absent from `store.tasks`).
- **Verify:** With `motion = false`, zero timer wakeups occur; with `motion = true`, closing the workspace stops the timer cleanly (`#active_timers == 0`).

---

### Phase 2 — Attention Routing, Non-Destructive Drill-Down & Rich Inspector

#### [ ] SDD-205 — Unified Attention Group & Jump Navigation

- **Scope:** `lua/aiswarm/store.lua`, `lua/aiswarm/ui/tasks.lua`, `lua/aiswarm/ui/workspace.lua`
- **Problem:** Tasks in `running` with `health.input_required` or `health.stale` remain in `RUNNING` (`store.lua:189-194`).
- **Deliver:**
  - Update `group_of(t)` (or promote via `attention` bucket) so `failed`, `input_required`, and `stale` (or `orphaned`) appear under `ATTENTION` (or clearly pinned at the top of `ATTENTION` with a sub-badge `[INPUT]`, `[STALE]`, `[FAILED]`).
  - Add `]a` / `[a` in the tasks pane to jump directly to the next/previous attention task.
- **Verify:** Emitting `agent.input_required` moves `T-014` into `ATTENTION` immediately and updates `counts.attention`; `]a` focuses it in one keypress.

#### [ ] SDD-206 — Non-Destructive Workspace Suspend & Resume

- **Scope:** `lua/aiswarm/ui/workspace.lua`, `lua/aiswarm/ui/inspector.lua`
- **Problem:** Opening a file (`<CR>`), diff (`d`), or full transcript (`o`) calls `ws().close()`, destroying the workspace and clearing `inspector.loaded`.
- **Deliver:**
  - Replace destructive `ws().close()` in `inspector.enter()`, `diff_at_cursor()`, and `open_transcript()` with `ws().suspend()`: hides the Snacks floating layout without running `on_close()` cache wipe, attaches a one-shot buffer-local return hint/keymap (`<leader>Aa` or `q` on transient transcript/diff buffers), and resumes cleanly in place with selection, scroll, and loaded artifacts intact.
  - Also reset `M.rows = {}` at the start of every tab builder in `inspector.lua` (fixing D09).
- **Verify:** Open `Files` tab -> `<CR>` to edit a file -> return via `<leader>Aa` -> workspace reopens on the exact task, tab, and scroll offset with zero cache loss; `<CR>` on `Overview` never fires a stale `Files`/`Attempts` row action.

#### [ ] SDD-207 — Rich Markdown Reports & Enhanced Overview Card

- **Scope:** `lua/aiswarm/ui/inspector.lua`
- **Problem:** `Report` highlights only `#` headers; `Overview` omits prompt preview and contextual actions.
- **Deliver:**
  - In `Report` tab, attach markdown Treesitter highlighting (`vim.treesitter.start(buf, "markdown")` or span-based formatting for headings, code fences, inline code, bold, and `- [x]` checkboxes) and automatically integrate with `render-markdown.nvim` if installed (no hard dependency).
  - In `Overview` tab, add a structured **Prompt** preview section (first 6 lines, expandable with `<CR>`) and a compact **Contextual Actions** footer (`[g] attach  [t] output  [R] report  [x] cancel / [r] retry`) showing only legal actions for the current state.
- **Verify:** A report with fenced Lua blocks, checklists, and `## Files changed` renders styled code blocks and checkmarks without raw control characters.

#### [ ] SDD-208 — Incremental Output Tail, Search (`/`) & Optional SGR Color

- **Scope:** `lua/aiswarm/ui/inspector.lua`, `lua/aiswarm/ui/loader.lua`, `lua/aiswarm/view_state.lua`
- **Problem:** `Output` re-reads/re-splits 2 MiB every 1 s (`inspector.lua:318`), `view_state.output.search` is unused, and ANSI SGR colors are stripped.
- **Deliver:**
  - Key `loader.lua` cache by `{path, mtime, size, tail, max_bytes}` (fixing D01) and track byte offset so live polling reads only newly appended bytes (`offset = prev_size`) when the file grows monotonically.
  - Wire `/` in the `Output` tab to `V.output.search`, highlighting all matches with `Search`/`IncSearch` extmarks and `n`/`N` match jumping without losing follow-pause semantics.
  - Add an optional `c` toggle (`ansi_color`) in `Output` to convert safe CSI SGR color codes (`30-37`, `90-97`, `1`, `0`) into Neovim extmark highlights while still stripping all dangerous OSC/cursor-movement sequences.
- **Verify:** Live 1 MiB/s output updates incrementally in `< 4 ms` per tick; `/` search highlights matches while paused and `n`/`N` cycles them.

#### [ ] SDD-209 — Activity Tray Parity (`p` Pin Scope, Severity Gutters & Medium-Mode Feed)

- **Scope:** `lua/aiswarm/ui/activity.lua`, `lua/aiswarm/ui/workspace.lua`, `lua/aiswarm/ui/init.lua`
- **Problem:** `activity.pin_scope()` is unbound while footer says `p pin`; medium mode has no combined all-agents feed; lines lack visual severity distinction.
- **Deliver:**
  - Bind `p` inside the `activity` buffer to `activity.pin_scope()` (keeping `p` in `tasks`/`inspector` bound to inspector pinning) and add `A` to toggle `feed.scope_all_attempts`.
  - Add left-edge severity gutter glyphs (`┃` in `AISwarmFailed`/`AISwarmBlocked`/`AISwarmRunning`/`AISwarmMuted`) and highlight `task_id` + `kind` pills.
  - In `medium` layout, allow `:AISwarm activity` (or toggling `3` in narrow/medium) to view the combined all-agents feed directly instead of forcing a single-task `Activity` tab.
- **Verify:** Pressing `p` in the Activity tray pins/unpins the feed to the active task without affecting the Inspector pin; `:AISwarm activity` in `90x26` opens the combined all-agents feed.

---

### Phase 3 — Composer, Action Palette & Polish

#### [ ] SDD-210 — Styled Composer Card, Draft Chooser & Multi-Select DAG Picker

- **Scope:** `lua/aiswarm/ui/composer.lua`
- **Problem:** Plain `Key: value` header, manual folds, silent auto-resume of `drafts[1]`, and single-select `vim.ui.select` for dependencies.
- **Deliver:**
  - Render visual card dividers and inline `virt_text` status pills (provider availability badge, estimated worktree path, dependency state icons `✓`/`●`/`✗`).
  - When `M.drafts()` returns `> 0` drafts on `:AISwarm new`, open a Snacks picker (or quick prompt) offering `+ New blank task` plus timestamped saved drafts with prompt previews.
  - Replace `pick_dependencies` `vim.ui.select` loop with a **Snacks multi-select picker** showing `[x]`/`[ ]`, task state icon, ID, and title, plus live cycle warnings via `protocol.check_dependency_graph()`.
  - Surface validation errors with both `vim.diagnostic` and `virt_lines` right beneath the offending field.
- **Verify:** Selecting 3 dependencies in one multi-select pass populates `Dependencies:` sorted by ID; reopening `:AISwarm new` with 2 saved drafts lets the user choose between a fresh task or either draft.

#### [ ] SDD-211 — Categorized Action Palette (`?`) & Key Contract Alignment

- **Scope:** `lua/aiswarm/ui/actions.lua`, `lua/aiswarm/ui/workspace.lua`, `lua/aiswarm/init.lua`, `lua/aiswarm/notify.lua`
- **Problem:** `?` uses a flat `vim.ui.select`; statusline/toasts hardcode Unicode regardless of `icons = "ascii"`; `1-5` vs group jump discrepancy.
- **Deliver:**
  - Upgrade `actions.menu()` to a custom floating palette (or Snacks picker with preview/sections: _Navigation_, _Execution Control_, _Workspace_) with keycap badges (`[x]`, `[r]`, `[g]`), target header (`T-014 · attempt 2`), and dimmed illegal actions showing the exact reason.
  - Route `init.lua` statusline and `notify.lua` toasts through `T.icons()` so `icons = "ascii"` is honored everywhere.
  - Align `1-5` vs `f1..f5` / `[1-3]` pane jumps cleanly with ADR 0004 and update `M.hint_variants()`.
- **Verify:** Pressing `?` on a `queued` vs `running` vs `failed` task clearly separates legal from disabled actions with reasons; `icons = "ascii"` emits zero non-ASCII codepoints across workspace, statusline, and notifications.

#### [ ] SDD-212 — Bounded Caches, Debounced Picker & Lifecycle Cleanup

- **Scope:** `lua/aiswarm/ui/picker.lua`, `lua/aiswarm/ui/results.lua`, `lua/aiswarm/ui/workspace.lua`, `lua/aiswarm/notify.lua`
- **Problem:** `picker.lua` refreshes on every `health` emit; `results.lua` stats files synchronously; `_health_timer` and caches leak across opens.
- **Deliver:**
  - Coalesce `picker.lua` `store.subscribe` refreshes (`300 ms` debounce) and preserve cursor position on refresh.
  - Move `results.lua` `fs_stat` checks off the blocking command path (async `vim.uv.fs_stat` batch or pre-indexed attempt metadata).
  - Cancel `workspace._health_timer`, stop the motion timer, and cap `notify.seen` / `tasks._rows` / `inspector.loaded` LRU sizes on `on_close()`.
- **Verify:** Under 200 telemetry events/sec, picker finder executes at most ~3 times/sec; opening and closing the workspace 20 times leaves zero orphaned timers and flat Lua memory.

---

## 6. Recommended Implementation Order

| Priority                                     | Cards                                      | Why This Order                                                                                                                                                                                         |
| -------------------------------------------- | ------------------------------------------ | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| **Wave 1 (Immediate Visual Transformation)** | `SDD-201`, `SDD-202`, `SDD-203`, `SDD-204` | Instantly fixes the "flat grey buffer" feel: layered highlights, active pane focus, sticky winbars/tabs, capacity gauge, and smooth `ui.motion` spinner.                                               |
| **Wave 2 (Core Orchestration Flow)**         | `SDD-205`, `SDD-206`, `SDD-208`, `SDD-209` | Fixes the biggest UX frustrations: `input_required`/`stale` escalation to `ATTENTION`, non-destructive file/diff drill-down, fast incremental `Output` with search, and `Activity` pin/medium support. |
| **Wave 3 (Polish, Composer & Hardening)**    | `SDD-207`, `SDD-210`, `SDD-211`, `SDD-212` | Completes the experience with Markdown-rendered reports, multi-select DAG composer, categorized `?` action palette, and bounded caches/timers.                                                         |

# aiswarm.nvim

aiswarm.nvim runs AI agent tasks from Neovim. It has two parts:

- **The control plane** (`bin/aiswarm`). This command-line tool keeps a queue of tasks on disk. It starts each task in its own tmux session and records the output, the telemetry and a report for each attempt.
- **The workspace** (`:AISwarm`). This Neovim interface shows the board live. You use it to write, edit, cancel, retry and inspect tasks.

The two parts share one directory on disk. This directory is the **board** (`.aiswarm/`).

> **Status.** The core architecture is complete, but release acceptance is not complete. The [implementation audit](docs/aiswarm-implementation-audit.md) and the [remediation SDD plan](docs/aiswarm-remediation-sdd-plan.md) list the known gaps. For a long, step-by-step guide, read the [usage tutorial](docs/aiswarm-tutorial.md).

## Contents

1. [Requirements](#requirements)
2. [Installation](#installation)
3. [Quick start from the shell](#quick-start-from-the-shell)
4. [Quick start from Neovim](#quick-start-from-neovim)
5. [Usage examples](#usage-examples)
6. [Workspace keys](#workspace-keys)
7. [Commands](#commands)
8. [Configuration](#configuration)
9. [Boards and the CLI](#boards-and-the-cli)
10. [Known limits](#known-limits)
11. [Development](#development)
12. [License](#license)

## Requirements

| Tool | Version | Why |
| --- | --- | --- |
| Neovim | 0.10.4 or later | Editor. The scheduler machine also needs it, because workers run in headless Neovim. |
| tmux | 3.2 or later | Each task runs in a tmux session. |
| Bash | 3.2 or later | The control plane is a Bash program. |
| jq | any recent | The control plane reads and writes JSON. |
| [snacks.nvim](https://github.com/folke/snacks.nvim) | recent | Windows, pickers and notifications. |
| git | optional | Worktree isolation for tasks. |
| GNU `timeout` | optional | Only for schema-v2 (legacy) boards. |

To use a different Neovim for workers, set `AISWARM_NVIM`.

## Installation

1. Add the plugin to your plugin manager. This example is for [lazy.nvim](https://github.com/folke/lazy.nvim). Replace `<owner>` with the GitHub account that hosts the repository.

   ```lua
   {
     "<owner>/aiswarm.nvim",
     main = "aiswarm",
     dependencies = { "folke/snacks.nvim" },
     cmd = { "AISwarm" },
     keys = {
       { "<leader>Aa", "<cmd>AISwarm<cr>", desc = "AI swarm: workspace" },
       { "<leader>Ap", "<cmd>AISwarm pick<cr>", desc = "AI swarm: search tasks" },
       { "<leader>An", ":AISwarm new<cr>", desc = "AI swarm: new task", mode = { "n", "v" } },
       { "<leader>Al", "<cmd>AISwarm activity<cr>", desc = "AI swarm: activity" },
       { "<leader>Ar", "<cmd>AISwarm results<cr>", desc = "AI swarm: reports" },
     },
     opts = {},
   }
   ```

   The full example is in [examples/lazy.lua](examples/lazy.lua).

2. Restart Neovim.
3. Run `:checkhealth aiswarm`. Correct each item that shows an error.
4. To use the CLI from a shell, add the `bin/` directory of the plugin to your `PATH`:

   ```sh
   export PATH="/absolute/path/to/aiswarm.nvim/bin:$PATH"
   ```

The plugin finds its own `bin/aiswarm`. You do not need to set a path inside Neovim.

## Quick start from the shell

This example uses the `mock` provider. The `mock` provider simulates an agent and spends no tokens.

```sh
cd /path/to/project
aiswarm init                                              # 1. Make a board in .aiswarm/
echo "Say hello and write the report" | aiswarm add --title "hello"   # 2. Queue a task
aiswarm scheduler start                                   # 3. Start the scheduler
aiswarm status                                            # 4. Show the task states
aiswarm stream --once --history 50                        # 5. Show the recent events
```

Add `.aiswarm/` to the ignore file of your project. The script [scripts/aiswarm-quickstart.sh](scripts/aiswarm-quickstart.sh) runs the same steps in a temporary directory.

## Quick start from Neovim

1. Open a file in your project.
2. Run `:AISwarm init` to make a board. The workspace never makes a board automatically.
3. Run `:AISwarm` to open the workspace.
4. Push `n` to open the composer. Type the prompt below the separator line.
5. Push `Ctrl-s` to queue the task.
6. Push `S` to start the scheduler, if it is stopped.
7. Watch the task move from **QUEUED** to **RUNNING** to **FINISHED**.
8. Push `Enter` on the task to inspect it. Push `]` to go through the inspector tabs.
9. Push `q` to close the workspace. The scheduler and the workers continue to run.

## Usage examples

### Example 1: Send selected code to an agent

1. In a normal buffer, select the lines in visual mode.
2. Type `:AISwarm new` and push `Enter`. Neovim adds `'<,'>` for you.
3. The composer opens. Your selection is the start of the prompt.
4. Add your instructions to the prompt.
5. Push `Ctrl-s` to queue the task.

The task keeps a reference to the source file and the line range.

### Example 2: Make a task that waits for other tasks

1. Push `n` to open the composer.
2. Push `Ctrl-d` to open the dependency picker.
3. Push `Tab` on each task that must finish first.
4. Push `Enter`. The composer writes all the IDs to the `Dependencies:` line in one step.
5. Push `Ctrl-s` to queue the task.

The picker marks a task with "would create a cycle" if that dependency makes a loop. The `Dependencies:` line also shows a cycle warning. The composer does not queue a task with a dependency cycle.

From the shell, use `--dep` one time for each dependency:

```sh
echo "Write the tests" | aiswarm add --title "tests" --dep T-001 --dep T-002
```

### Example 3: Find the tasks that need you

A task goes into the **ATTENTION** group when:

- it failed, or
- the agent asks for input, or
- the telemetry of a running task is stale.

The task row shows a badge: `[FAILED]`, `[ORPHAN]`, `[INPUT]` or `[STALE]`. A running task in ATTENTION is still running. The task state does not change.

1. Push `]a` to go to the next task in ATTENTION.
2. Push `[a` to go to the previous task.
3. Push `Enter` to inspect the task.

The workspace title shows the number of tasks that need attention, for example `! 2 attention`.

### Example 4: Search the output of a task

1. Select a task and push `t` to open the **Output** tab.
2. Push `/`, type a word, and push `Enter`. The view stops following new output.
3. Push `n` to go to the next match. Push `N` to go to the previous match. The header shows the position, for example `[2/7]`.
4. Push `Esc` one time to remove the search.
5. Push `f` or `G` to follow the new output again.

To show the terminal colors of the agent, push `c`. The workspace keeps the colors and bold text. It removes all other terminal control sequences.

### Example 5: Read a report

1. Select a task and push `R`.
2. The **Report** tab shows the Markdown report with styled headings, code blocks, inline code and checklists.

If [render-markdown.nvim](https://github.com/MeanderingProgrammer/render-markdown.nvim) is installed, the Report tab uses it. It is not necessary.

To see all reports for all attempts, run `:AISwarm results`.

### Example 6: Open a changed file and come back

1. Inspect a task and push `]` until the **Files** tab shows.
2. Push `Enter` on a file to open it. Push `d` to open a diff (this needs diffview.nvim or vim-fugitive).
3. Edit the file.
4. Run `:AISwarm` to go back to the workspace.

The workspace keeps the same task, tab, cursor and loaded data. With `ui.layout = "editor"`, the workspace stays open. The file opens in an editor window.

To read the full transcript, push `o`. The transcript is read-only. Push `q` in the transcript to go back to the workspace.

### Example 7: Follow one task in the activity feed

1. Select a task in the task list.
2. Push `Tab` until the **Activity** pane has the focus. You can also push `Alt-3`.
3. Push `p` to show only the records of the selected task. This does not pin the inspector.
4. Push `a` to show only the current attempt. Push `a` again to show all attempts.
5. Push `p` again to show all agents.

Push `/` to filter the feed. You can use these words in the filter:

| Filter word | Shows |
| --- | --- |
| `task:T-004` | Records of task T-004 |
| `attempt:1f3c` | Records of one attempt. A unique start of the attempt ID is enough. |
| `provider:claude` | Records of one provider |
| `kind:progress` | Records of one kind |
| `level:warn` | Records at this level or higher |
| any other text | Records that contain the text |

Push `v` to show heartbeats and raw output (verbose mode).

On a medium-size screen, the workspace has no Activity pane. Run `:AISwarm activity` to show the feed of all agents in the inspector. Push `Enter` on a record to inspect that task.

### Example 8: Use the action palette

1. Select a task.
2. Push `?`.
3. The palette shows the actions in three groups: **Navigation**, **Execution Control** and **Workspace**.
4. Push the key of an action (for example `x` for Cancel), or move to the action and push `Enter`.

An action that is not possible stays in the list, dimmed, with the reason. For example: `Retry (only finished tasks can be retried)`.

If the task changes after you open the palette, the action does not run. A message tells you to look at the task again.

### Example 9: Continue a draft

The composer saves a draft while you type. If you push `Esc`, the draft stays.

- With one draft, `:AISwarm new` opens that draft.
- With two or more drafts, `:AISwarm new` shows a list. Select **+ New blank task** or a draft.
- To always start with a blank task, run `:AISwarm new --fresh`.
- To delete the current draft, push `Ctrl-q` in the composer.

### Example 10: Import a legacy `#:` task file

1. Open a buffer that has `#:` header lines, for example:

   ```text
   #: title = Fix the parser
   #: provider = mock
   #: deps = T-003
   ---
   Fix the off-by-one error in parse_line().
   ```

2. Run `:AISwarm new --legacy`.
3. The composer opens with the fields and the prompt from the buffer.

To import only part of a buffer, select the lines first. If the buffer has no `#:` lines, the command shows an error. To export the composer to this format, push `Ctrl-e`.

### Example 11: Retry a failed task

1. Push `]a` to go to the failed task.
2. Push `r`.

A retry makes a new attempt. The workspace keeps the logs and the report of the earlier attempts. To see them, open the **Attempts** tab and push `Enter` on an attempt.

### Example 12: Show the status in your statusline

`require("aiswarm").statusline()` returns a short summary. It uses cached data only, so it is safe to call on each redraw.

```lua
-- lualine.nvim
lualine_x = {
  {
    function() return require("aiswarm").statusline() end,
    cond = function() return package.loaded["aiswarm"] ~= nil end,
  },
}
```

Example output: `R:2 A:1 ✓5 ✗1 !1`. This means 2 queued tasks, 1 running task, 5 succeeded, 1 failed or cancelled, and 1 task that needs attention. The full example is in [examples/lualine.lua](examples/lualine.lua).

## Workspace keys

The workspace has three panes: **[1] Tasks**, **[2] Inspector** and **[3] Activity**. Each pane has a header that stays at the top. The pane with the focus has a bright border.

### All panes

| Key | Action |
| --- | --- |
| `Tab` / `Shift-Tab` | Go to the next or previous pane |
| `Alt-1` / `Alt-2` / `Alt-3` | Go to the Tasks, Inspector or Activity pane |
| `?` | Open the action palette |
| `n` | Make a new task |
| `P` | Pause or continue the dispatch of new tasks |
| `S` | Start the scheduler |
| `Ctrl-r` | Read the board again |
| `q` | Close the workspace |

### Tasks pane

| Key | Action |
| --- | --- |
| `j` / `k` | Move down or up |
| `Enter` | Inspect the task, or open/close a group |
| `t` / `R` | Open the Output or Report tab |
| `e` | Edit a queued task |
| `x` | Cancel the task (asks first) |
| `r` | Retry a finished task |
| `g` | Attach to the tmux session of the task |
| `y` | Copy the task ID |
| `/` | Filter the list. `Esc` removes the filter. |
| `1` to `5` | Show All, Running, Queued, Attention or Finished |
| `]a` / `[a` | Go to the next or previous task in ATTENTION |
| `za` / `zc` / `zo` | Toggle, close or open a group |

### Inspector pane

| Key | Action |
| --- | --- |
| `]` / `[` (or `L` / `H`) | Next or previous tab: Overview, Activity, Output, Report, Files, Attempts |
| `p` | Pin the inspector to this task |
| `f` | Stop or continue to follow new output |
| `G` | Go to the end and follow |
| `s` | Show stdout or stderr |
| `w` | Wrap long lines |
| `o` | Open the full transcript |
| `Enter` | Open a file, select an attempt, or show the full prompt |
| `d` | Open a diff of the file |
| `/`, `n`, `N` | Search the output (Output tab) |
| `c` | Show or hide terminal colors (Output tab) |
| `a` | Current attempt or all attempts (Activity tab) |
| `Backspace` / `Esc` | Go back to the Tasks pane |

### Activity pane

| Key | Action |
| --- | --- |
| `p` | Show only the selected task, or all agents |
| `a` | Current attempt or all attempts of the pinned task |
| `/` | Filter the feed |
| `v` | Verbose mode |
| `f` / `G` | Stop following, or go to the end |
| `Enter` | Inspect the task of the record |
| `]a` / `[a` | Go to the next or previous task in ATTENTION |

### Composer

| Key | Action |
| --- | --- |
| `Ctrl-s` or `:w` | Queue the task |
| `Esc` | Close and keep the draft |
| `Ctrl-p` | Select a provider |
| `Ctrl-d` | Select dependencies |
| `Ctrl-a` | Show or hide the advanced fields |
| `Ctrl-e` | Export to the `#:` format |
| `Ctrl-q` | Delete the draft |

The composer shows errors on the line of the field, and as diagnostics.

## Commands

| Command | Action |
| --- | --- |
| `:AISwarm` | Open the workspace |
| `:AISwarm pick` | Search the tasks |
| `:[range]AISwarm new [--fresh] [--legacy]` | Open the composer |
| `:AISwarm activity` | Show the activity feed |
| `:AISwarm results` | Search the reports |
| `:AISwarm inspect`, `output`, `report` `[ID]` | Show one task |
| `:AISwarm attach`, `tail`, `peek` `[ID]` | Attach to, follow, or preview a task |
| `:AISwarm cancel`, `retry` `[ID]` | Cancel or retry a task |
| `:AISwarm pause` | Pause or continue dispatch |
| `:AISwarm scheduler start\|stop\|pause\|resume` | Control the scheduler |
| `:AISwarm init` | Make a board |
| `:AISwarm project open <root>` | Use a different board |
| `:AISwarm migrate --dry-run` | Examine a legacy board |
| `:AISwarm health` | Show diagnostics |
| `:AISwarm help` | List the subcommands |

If you do not give an ID, the command uses the selected task. If no task is selected, a picker opens. `:help aiswarm` has the full reference.

## Configuration

These are the default values. You only need to set the values that you change.

```lua
require("aiswarm").setup({
  root = nil, -- board path. If nil: AISWARM_ROOT, then the nearest .aiswarm/
  ui = {
    layout = "float",      -- "float" or "editor" (a dock at the bottom)
    width = 0.92,
    height = 0.86,
    icons = "unicode",     -- "ascii" if your font has no Unicode symbols
    motion = false,        -- true: animate the icon of running tasks
    quiet_after_s = 60,    -- a task with no output for this time is "quiet"
  },
  telemetry = { enabled = true, heartbeat_ms = 5000, flush_ms = 100, reconcile_ms = 10000 },
  notify = { completed = true, failed = true, input_required = true, started = false, progress = false },
})
```

### Layouts

The workspace selects a layout from the size of the window:

| Layout | Size (inside the border) | Panes |
| --- | --- | --- |
| wide | 110 × 28 or more | Tasks, Inspector and Activity |
| medium | 80 × 24 or more | Tasks and Inspector |
| narrow | 40 × 12 or more | One pane at a time |
| minimal | less than 40 × 12 | A message and the task picker |

When you change the size of Neovim, the workspace keeps the selection, the filters, the tab and the scroll position.

### ASCII mode

Set `ui.icons = "ascii"` if your font cannot show symbols such as `●`, `✓` or `·`. The workspace, the statusline and the notifications then use ASCII characters. The workspace does not change the text that you or the agents write, for example task titles.

### Highlights

All highlight groups start with `AISwarm` and link to standard groups. To change a color, set the group before or after `setup()`. A color scheme change does not remove your settings.

```lua
vim.api.nvim_set_hl(0, "AISwarmBorderActive", { fg = "#7aa2f7" })
vim.api.nvim_set_hl(0, "AISwarmRowSelected", { bg = "#2a2f45" })
```

## Boards and the CLI

### Where the board is

New boards are in `.aiswarm/` in the project directory. The plugin looks for a board in this order:

1. the `root` option in `setup()`,
2. the `AISWARM_ROOT` environment variable,
3. the nearest `.aiswarm/` in the current directory or a parent directory.

To use a different board in Neovim, run `:AISwarm project open /absolute/path/.aiswarm`.

### CLI examples

```sh
# Queue a task with a prompt file, a provider and worktree isolation
aiswarm add --title "refactor parser" --provider claude --isolation worktree --file prompt.md

# Change a queued task. The revision prevents lost updates.
aiswarm set T-004 --expect-revision 1 --priority 10

# Show one task, the output of an attempt, or the live output
aiswarm show T-004
aiswarm logs T-004 --attempt 2 --stream stderr
aiswarm logs T-004 --follow

# Cancel, retry, and change the queue order
aiswarm cancel T-004
aiswarm retry T-004
aiswarm move T-007 --first

# Control the scheduler
aiswarm scheduler status
aiswarm scheduler start --wip 3
aiswarm scheduler pause

# Read events as an external consumer
aiswarm stream --follow --types attempt.finished
aiswarm ack --consumer my-bot --cursor <cursor>

# Diagnostics
aiswarm doctor
```

Run `aiswarm help` to see all commands. [doc/aiswarm.txt](doc/aiswarm.txt) has the full reference.

### Environment variables

The plugin reads only `AISWARM_*` variables. They set the board root, the provider, the number of parallel workers (WIP), the timeout, the worktree directory, the tmux socket, executable paths and retention limits.

### Legacy (schema-v2) boards

The plugin can read schema-v2 boards. It never moves or renames your data automatically.

1. Select the board: `AISWARM_ROOT=/absolute/board/path`, or `:AISwarm project open /absolute/board/path`.
2. Run `aiswarm migrate --dry-run` to see what will change.
3. Run `aiswarm migrate` to upgrade the board. The migration makes a backup. It can continue after a stop (`--resume`) and go back (`--rollback`).

In legacy commands, `kill` means "cancel and queue again".

## Known limits

- For the CLI, `--root` works reliably only with `init`. For other commands, use `AISWARM_ROOT`.
- Migration does not yet protect against a second program that writes to the board at the same time.
- Provider-native events, interactive input to agents, and delivery to a named orchestrator are **not implemented**. Generic output, heartbeats and explicit progress are available.
- Release checks for minimum versions and for Linux are not complete. The real-terminal checks were done on macOS only.
- The [implementation audit](docs/aiswarm-implementation-audit.md) lists the other open items.

## Development

| Path | Contents |
| --- | --- |
| `lua/aiswarm/` | Client, store, transport, UI and runtime modules |
| `plugin/`, `doc/`, `examples/` | Command entry point, help file, example configurations |
| `bin/` | `aiswarm`, `aiswarm-push`, `aiswarm-progress` |
| `runtime/` | CLI and worker bootstraps, and the mock provider |
| `tests/`, `scripts/` | Test suites, fixtures, benchmarks and terminal checks |
| `docs/` | Specification, plans, ADRs, evidence and audit |

Run the tests:

```sh
bash scripts/test-aiswarm.sh --suite core                 # main tests
bash scripts/test-aiswarm.sh --task SDD-205               # tests of one task card
bash scripts/test-aiswarm.sh --suite performance          # render and load budgets
bash scripts/validate-aiswarm-plan.sh                     # plan and evidence check
```

The test runner uses temporary boards and a private tmux socket. It does not touch your boards or your tmux server. If snacks.nvim is not in the default location, set `AISWARM_TEST_SNACKS`.

The UI changes follow the plans in [docs/evolution/](docs/evolution/).

## License

The client and the new runtime code use the MIT license. See [LICENSE](LICENSE). The bundled Bash control plane keeps its public domain / CC0 notice. See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

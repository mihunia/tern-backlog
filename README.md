# Backlog Board for Tern

Backlog Board opens a native pane for a [Backlog.md](https://github.com/MrLesk/Backlog.md) project—with **List**, **Board**, **Flow**, and **Milestones** views—without running a web server or separate task database. Backlog.md owns persistence, ordering, validation, and project automation.

Tested against **Tern 1.0.2** and **Backlog.md 2.0.5–2.0.6**.

![Backlog Board view](assets/board.png)

## Features

- **List, Board, and Flow views:** Switch between **List** (collapsible status groups plus **Active / Completed / Archived** tabs), **Board** (equal-height, full-pane Kanban columns with status glyphs, count badges, same-column drag/`Shift+↑↓` reordering, and completion readout), and **Flow** (`Milestone` sub-bar with `Ready / In progress / Waiting` counters, `Now → 1 step away` dependency-chain stages, `Independent tasks` grid, and a pinned **Recommended** footer).
- **Milestones view:** Toggle between **Tasks** and **Milestones** in the toolbar to group tasks by milestone (plus **No milestone**), track progress and due dates, expand/collapse groups, show archived milestones, and create, rename, archive, remove (`Clear`, `Keep`, or `Reassign`), restore, or permanently delete milestones.
- **Scannable cards & native icons:** Tern built-in icons across toolbars, views, and actions; signal-bar priority icons; squared `type` tags; rounded `#label` pills; resolved milestone names; footer date/progress with compact `⊘` blocked icon and assignees.
- **Detail view & side drawer:** Switches automatically between side drawer on wide panes, full-pane view on medium panes, and status tabs on narrow splits. Shows properties, `Blocked by TASK-xxx` line, clickable **Dependency graph** (`Depends on` / `Blocks`), checklists, links, documentation, decisions, subtasks, plans, notes, comments, questions, final summary, and collapsible workflow history.
- **Full create & edit forms:** Sticky header (`Save changes`, `More fields`, `Cancel`), grouped extra fields, draft creation, add/remove list rows, inline validation errors pinned at the top, and keyboard shortcuts (`⌘↵` / `Ctrl+Enter` to save, `Escape` to cancel).
- **Search & filters:** Instant client-side search (`/`), **Ready** toggle, **Clear filters**, and collapsible dropdown filters for **Status**, **Exclude status**, **Assignee**, **Labels**, **Type**, **Priority**, and **Milestone**.
- **Safe sync & writes:** 10-second background polling (skips unchanged renders and refreshes active List scopes), serialized per-checkout write queue, linked-worktree and symlink checks, precondition checks before archiving/deleting tasks or mutating milestones, 3-way conflict merging with normalized fields, assignment takeover confirmation, and partial-save recovery for multi-command Definition of Done edits.

## Screenshots

| List | Flow |
| --- | --- |
| ![List view](assets/list.png) | ![Flow view](assets/flow.png) |

| Milestones | Task Detail Drawer |
| --- | --- |
| ![Milestones view](assets/milestones.png) | ![Task detail drawer](assets/detail.png) |

## Installation

Install from GitHub:

```sh
tern plugin install github.com/mihunia/tern-backlog
```

Or link a local checkout during development:

```sh
tern plugin link /absolute/path/to/tern-backlog
```

## Requirements

- [Tern](https://docs.stencil.so/tern/guides/getting-started.html) 1.0.2+
- [Backlog.md](https://github.com/MrLesk/Backlog.md) 2.0.5+ installed at a standard system or Homebrew path (`/opt/homebrew/bin/backlog`, `/usr/local/bin/backlog`, `/home/linuxbrew/.linuxbrew/bin/backlog`, `/usr/bin/backlog`), or configured via `BACKLOG_BOARD_EXECUTABLE` set to its trusted absolute path in the Tern host environment.

## Usage

Focus a terminal in an initialized Backlog.md checkout and choose **Open Backlog Board** from the command palette.

| Action | Control |
| --- | --- |
| Navigate columns and cards | Arrow keys (Board view) |
| Inspect a task | Click its card/row or press `Enter` |
| Create a task | **New task** or `N` (project default status); **+** or **Add card** (lane status). Toggle **Create on board / Create in drafts** for drafts. |
| Edit task fields | Open an active task and click **Edit** or press `E` |
| Archive or delete a task | Open an active task and use **Archive** or **Delete** under **Actions** (both ask for confirmation; **Delete** archives first, then permanently deletes, and warns on completed history) |
| Search and filter | Press `/` to focus search, toggle **Ready**, or click **Filter** for Status, Exclude status, Assignee, Labels, Type, Priority, and Milestone dropdowns |
| Save / cancel form | `⌘↵` / `Ctrl+Enter` to save, `Escape` to cancel |
| Change status | Drag to another column, press `M` for the destination picker (Board view), or change Status in the edit form |
| Reorder within a column | Drag a card to another position in the same column, or press `Shift+↑` / `Shift+↓` (Board view) |
| Switch task view | Click **List**, **Board**, or **Flow** in the filter bar (in **List**, toggle **Active**, **Completed**, or **Archived**) |
| Switch to Milestones | Click **Milestones** in the toolbar to group tasks by milestone and create, rename, archive, remove (`Clear`, `Keep`, or `Reassign`), restore, or delete milestones |
| Refresh | **Refresh** or `R` (plus automatic 10-second polling) |
| Close details or picker | `Escape` |

### Forms & editing notes

- **Assignees, labels, and dependencies** are single-line fields that accept comma-separated values. Bare numeric dependency IDs (e.g. `1`, `1.1`) are normalized against the project's task IDs during conflict detection and save verification.
- **References, documentation, decisions, and modified files** use add/remove item rows (any pending text in the entry input is committed on save).
- **Acceptance criteria and Definition of Done** use `- [ ]` and `- [x]` lines. New tasks inherit project Definition of Done defaults when that field is blank; entering items replaces those defaults.
- **Clearing fields:** Empty list fields clear existing entries on edit. Priority cannot be cleared because Backlog.md provides no clear flag.
- **Questions and comments:** Available under **More fields** when editing a task. Ask a question before saving other field changes.
- **Concurrent edits:** Non-overlapping changes (including parallel list additions) merge automatically. Conflicts prompt you to choose **Keep mine** or **Use saved**. Assignment takeovers reported by Backlog.md require clicking **Confirm assignment change**.
- **Partial or uncertain writes:** Timeouts or abnormal exits pause resubmission until you review the refreshed task or matching drafts/tasks. If a multi-command Definition of Done edit commits its main changes but fails to apply check states, the committed comment draft is cleared and retrying sends only the remaining check-state flags.

## Trust & Safety

Open the board only from a checkout you trust. Task and milestone operations execute Backlog.md directly in the checkout shown in the pane, whose configuration may enable Git hooks or automatic commits. To edit a task visible from another branch or linked worktree, open the board from the checkout containing that task's local file.

## Known Limitations

- **Unrecognized statuses** are displayed in a separate read-only column.
- **Pane reuse** by canonical project root is not yet available from Tern's window pane API, so running **Open Backlog Board** opens a new pane.

## Troubleshooting

- **`Backlog.md executable not found`:** Install Backlog.md 2.0.5+ or set `BACKLOG_BOARD_EXECUTABLE` to its absolute path in the Tern host environment.
- **`No Backlog.md project found`:** Open the board from a terminal inside an initialized checkout (or run `backlog init` in that project).
- **`This task has no local file in this checkout`:** The task likely lives on another branch or linked worktree; open the board from that checkout to edit it.
- **`Showing last successful load`:** The latest read failed or timed out; the previous snapshot remains visible until refresh succeeds.

## Development & Tests

```sh
tern plugin test /absolute/path/to/tern-backlog --out /tmp/tern-backlog-out
./tests/cli-contract.sh
```

- **Headless Tern scenarios** (`--out` should stay outside the package directory so a linked Tern window doesn't reload on output writes):
  - `tests/open-board.txt` — opens Backlog Board from the command palette.
  - `tests/board-workflow.txt` — detail drawer, task creation, move picker, compact tabs, 10s poll sync, and `Shift+Down` same-column reorder.
  - `tests/archive-delete.txt` — inline archive/delete confirmations and external-completion stale guard.
  - `tests/search-filters.txt` — search (`/`), `Clear filters`, filter strip, and `Ready` toggle.
  - `tests/milestones.txt` — Milestones view, creation, archiving, showing archived, and permanent deletion.
  - `tests/list-flow.txt` — List view (`Active / Completed / Archived`), Flow dependency chains (`Now → 1 step away → 2 steps away`), `Independent tasks`, and `Recommended` footer click.
- **`tests/cli-contract.sh`** — verifies the Backlog.md 2.0.5–2.0.6 CLI contract in a temporary Git repo (normalization, subtask IDs, AC/DoD round-trips, assignment takeover, archive/delete, milestones including reassign, and linked worktrees).
- **`tests/conflict-logic.luau`** — Luau unit tests covering merge/normalization, `statuses_array`, UTF-16 cursor navigation, `takeover_revision`, partial-save recovery, `check_archive`, `check_milestone_op`, `plan_reorder`, milestone helpers/validation, and Flow graph logic.

## License

[MIT](LICENSE)

# Backlog Board for Tern

Backlog Board opens a native pane for a [Backlog.md](https://github.com/MrLesk/Backlog.md) project—with **Overview**, **Tasks** (`List`, `Board`, `Lanes`, `Flow`, `Calendar`), **Milestones**, **Drafts**, **Docs**, **Decisions**, **Global Search**, and **Settings**—without running a web server or separate task database. Backlog.md owns persistence, ordering, validation, and project automation.

Tested against **Tern 1.0.2** and **Backlog.md 2.0.5–2.1.1**.

![Backlog Board view](assets/board.png)

## Features

- **Left sidebar navigation:** Compact full-width sidebar beneath the repo header with live counts for **Overview** (waiting-on-you badge), **Tasks**, **Milestones**, **Drafts**, **Docs**, **Decisions**, **Search**, and **Settings**.
- **Overview & Trends:** Powered by `backlog statistics --json`—`All / 90d / 30d / 14d` window selector, KPI cards (including `Cycle time (avg)`, `WIP age (avg)`, and `Backlog age (avg)` with `med` / `p85` / `n` subtitles), weekly activity bars (created vs. completed), **Waiting on you** (`Open questions`, `Proposed decisions`, `Drafts`), **Bottlenecks** (`Top unblockers`, `Blocked`, `Overdue`, `Stalled WIP`) with clickable `Open` actions, **Delivery** (milestone & epic progress plus unassigned open count on Backlog.md 2.1.x), **Records** (doc/decision counts), and status/priority/type/assignee/label breakdown chips.
- **List, Board, Lanes, Flow, and Calendar views:**
  - **Quick filter pills:** One-click chips below the filter bar for `waiting for you`, `Overdue (N)`, `Blocked (N)`, and `Mine (@handle)` (from `defaultAssignee` or a single unique project assignee).
  - **List:** Full-width rows, collapsible status groups, responsive inline label capping with `+N` overflow tooltips so titles always stay readable, recursive subtask indentation (up to 3 visual levels) with `↳ X/Y` parent progress badges (and `↳ <parentId>` chips when a subtask's parent is in another group or filtered out), plus **Active / Completed / Archived** tabs.
  - **Board & Milestone Lanes:** Equal-height Kanban columns with status glyphs, count badges, same-column drag/`Shift+↑↓` reordering, confirmed **Finish anyway** (`--force`) retry when moving tasks with unchecked AC / Definition of Done items to the final status, confirmed **Archive all Done** button on completion columns, a **Tasks** header progress bar (`%` and `done of total`), and a **Lanes** toggle grouping full task cards into collapsible milestone swimlanes (`▼`/`▶`, with compact status tabs on narrow panes).
  - **Flow:** `Milestone` sub-bar with `Ready / In progress / Waiting` counters, `Now → 1 step away` dependency-chain stages, `Independent tasks` grid, and a pinned **Recommended** footer.
  - **Calendar:** 7-column `Mon–Sun` grid with **`Month | Week`** toggle (rich week cards with IDs, wrapped titles, and `status · assignee` metadata), `‹ Month YYYY ›` / week-range + `Today` navigation (with midnight rollover on refresh), **`Due | Updated`** toggle, clickable `N overdue` link that preserves active filters and jumps straight to overdue tasks in **List** view, priority left bars, muted completed chips, clickable `◆` milestone markers (respecting the Milestone filter), `+N more` / `Show less` overflow, hover `+` quick-create pre-filled with `dueDate`, and a collapsible **No due date** strip.
- **Milestones view:** Group tasks by milestone (plus **No milestone**), track progress and due dates (including linked workspace project badges), expand/collapse groups, show archived milestones, and create (with optional cross-repo `--link` projects on Backlog.md 2.1+), rename, archive, remove (`Clear`, `Keep`, or `Reassign`), restore, or permanently delete milestones.
- **Drafts, Docs & Decisions:** Full active/archived browsing, search, create, and lifecycle actions (**Draft** create/promote/archive/restore/delete; **Doc** table list, two-column detail view with `Properties` card, create/edit/archive/restore/delete; **Decision** table list with status glyphs and `All / Proposed / Accepted / Rejected / Superseded` filters, two-column detail view with `ON THIS PAGE` and `Properties` card, and create, edit, accept, reject, supersede with an existing or new replacement decision, archive, restore, and delete).
- **Markdown rendering:** Native renderer for task descriptions, doc content, and decision sections (headings levels 1–6, fenced code blocks, blockquotes, bullet and ordered lists, inline `` `code` ``, `**bold**`, and `[label](url)` links).
- **Global Search (`⌘K` / `Ctrl+K`):** Cross-entity search powered by `backlog search --json` across **Tasks**, **Docs**, and **Decisions** with type filter pills. Pressing `/` outside **Tasks**, **Milestones**, or **Search** also opens Global Search.
- **Settings, Multi-Project Switcher & Health Check:** Editable project configuration (`backlog config set`) with inline validation, confirmation banners, `true`/`false` toggles, `defaultStatus` pills, and `read-only` badges; multi-repo workspace switcher (`backlog workspace list --json`) in both the header (for workspaces with 2+ projects, preserved when jumping into a child repo) and **Settings**; and `backlog doctor` with confirmed, write-queued `--fix --yes` repair for duplicate IDs.
- **Keyboard shortcuts modal (`?`):** Click `?` in the header or press `?` outside text inputs to open a cheat sheet of board, navigation, search, and form shortcuts (available across views, including task/doc/decision detail).
- **Interactive Q&A & Cross-links:** Always-visible inline answer boxes for open questions (`Q1 · open` amber border), follow-up **Reply** composer for multiple answers per question (`A1:`, `A2:` on Backlog.md 2.1+), inline `Ask a question` composer, promote answered questions (including per-answer **Promote** via `--answer`) straight to proposed decisions (`task promote-answer`), demote tasks back to drafts (`task demote`), and jump across clickable parent/subtask links, `referencedBy`, `lineage`, `supersededBy`, documentation, and decision links.
- **Scannable cards & native icons:** Tern built-in icons across toolbars, views, and actions; signal-bar priority icons; compact amber `message`-icon feedback badge, `○ X/Y` acceptance criteria progress, and `↳ X/Y` subtask progress in the card meta row; `↳ <parentId>` chip on subtask cards; squared `type` tags; rounded `#label` pills; resolved milestone names; footer date with exact-count `⊘ <count>` blocker badge and assignees.
- **Detail view & side drawer:** Side drawer on wide panes in **Tasks**; full-pane detail views on medium splits, narrow tabbed splits, and when jumping from **Overview** or **Search**.
- **Full create & edit forms:** Sticky header (`Save changes`, `More fields`, `Cancel`), grouped extra fields, floating search-with-suggestions dropdowns on **Labels**, **Assignees**, **Milestone**, **Dependencies**, and **Parent task** (click or `↑`/`↓`/`Enter`, `Escape` or click outside to close), floating calendar date picker on **Due date** (task and milestone forms, with `‹`/`›`, `Today`, and `Clear`), draft creation, add/remove list rows, inline validation errors pinned at the top, and keyboard shortcuts (`⌘↵` / `Ctrl+Enter` to save, `Escape` to cancel).
- **Safe sync & writes:** 10-second background polling (skips unchanged renders and refreshes active List/section scopes), serialized per-checkout write queue, linked-worktree and symlink checks, precondition checks plus native `--revision` guards on `task`/`doc`/`decision edit` (Backlog.md 2.1.1+) before mutating records, 3-way conflict merging with normalized fields, assignment takeover confirmation, and partial-save recovery for multi-command Definition of Done edits.

## Screenshots

| Overview | Global Search |
| --- | --- |
| ![Overview view](assets/overview.png) | ![Global Search view](assets/search.png) |

| List | Milestone Lanes |
| --- | --- |
| ![List view](assets/list.png) | ![Milestone Lanes view](assets/lanes.png) |

| Flow | Calendar |
| --- | --- |
| ![Flow view](assets/flow.png) | ![Calendar view](assets/calendar.png) |

| Milestones | Docs |
| --- | --- |
| ![Milestones view](assets/milestones.png) | ![Docs view](assets/docs.png) |

| Decisions | Settings & Health |
| --- | --- |
| ![Decisions view](assets/decisions.png) | ![Settings & Health view](assets/settings.png) |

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
- [Backlog.md](https://github.com/MrLesk/Backlog.md) 2.0.5+ installed at a standard path:
  - **macOS / Linux:** `/opt/homebrew/bin/backlog`, `/usr/local/bin/backlog`, `/home/linuxbrew/.linuxbrew/bin/backlog`, or `/usr/bin/backlog`.
  - **Windows:** `%APPDATA%\npm`, `%USERPROFILE%\.bun\bin`, `%USERPROFILE%\scoop\shims`, `%LOCALAPPDATA%\Microsoft\WinGet\Links`, `%PNPM_HOME%` / `%LOCALAPPDATA%\pnpm`, `%VOLTA_HOME%\bin` / `%USERPROFILE%\.volta\bin`, `%NVM_SYMLINK%`, Yarn, Chocolatey, `%ProgramFiles%\nodejs`, or an absolute `PATH` entry containing `backlog.exe` / `backlog.cmd` / `backlog.bat`, with a `where.exe` fallback (uses built-in `powershell.exe` for path canonicalization and symlink checks).
  - **Any OS:** Or set `BACKLOG_BOARD_EXECUTABLE` to its trusted absolute path in the Tern host environment.

## Usage

Focus a terminal in an initialized Backlog.md checkout and choose **Open Backlog Board** from the command palette.

| Action | Control |
| --- | --- |
| Switch section | Click **Overview**, **Tasks**, **Milestones**, **Drafts**, **Docs**, **Decisions**, **Search**, or **Settings** in the left sidebar |
| Switch workspace project | Click a project pill in the header (2+ workspace repos) or **Switch** under **Workspace projects** in **Settings** |
| Quick Global Search | Press `⌘K` / `Ctrl+K` from any non-form view |
| Keyboard shortcuts sheet | Click **?** in the header or press `?` outside text inputs |
| Navigate columns and cards | Arrow keys (Board view; disabled in **Lanes** mode) |
| Inspect an item | Click its card/row or press `Enter` |
| Create an item | **New task / milestone / draft / doc / decision** or `N` (when in a creatable section); **+** or **Add card** for a Board column; hover **+** on a calendar day to pre-fill `dueDate` |
| Edit task / doc / decision | Open an active record and click **Edit** or press `E` |
| Supersede a decision | Open an active non-superseded decision, click **Supersede**, then create a replacement decision or pick an existing one |
| Edit project settings | Open **Settings** and use the boolean toggles, `defaultStatus` pills, or **Edit** buttons (confirmed inline before running `backlog config set`) |
| Ask, answer, or promote a question | Use the inline **Ask a question** row or **Answer** box in **Questions & answers**, then **Promote to decision** |
| Demote, archive, or delete | Open an active task/doc/decision and use **Demote**, **Archive**, or **Delete** (all ask for confirmation); use the box icon on a completion column header for **Archive all Done** |
| Search and filter | Press `/` to focus search in **Tasks**, **Milestones**, or **Search** (opens **Global Search** from other sections); use quick filter pills below the filter bar |
| Save / cancel form | `⌘↵` / `Ctrl+Enter` to save, `Escape` to cancel |
| Change status | Drag to another column, press `M` for the destination picker (Board view), or change Status in the edit form |
| Reorder within a column | Drag a card to another position in the same column, or press `Shift+↑` / `Shift+↓` (Board view) |
| Switch task view | Click **List**, **Board**, **Flow**, or **Calendar** in the filter bar (**Lanes** toggle inside **Board**; **Active / Completed / Archived** inside **List**; **Month / Week** and **Due / Updated** inside **Calendar**) |
| Jump to overdue tasks | Click **`N overdue`** in **Calendar** or the **`Overdue (N)`** quick filter pill |
| Refresh | **Refresh** or `R` (plus automatic 10-second polling) |
| Close overlay, details, picker, or confirm | `Escape` (closes details, pickers, the `?` shortcuts modal, or inline confirm banners) |

### Forms & editing notes

- **Assignees, labels, and dependencies** are single-line fields that accept comma-separated values. Bare numeric dependency IDs (e.g. `1`, `1.1`) are normalized against the project's task IDs during conflict detection and save verification.
- **References, documentation, decisions, and modified files** use add/remove item rows (any pending text in the entry input is committed on save).
- **Acceptance criteria and Definition of Done** use `- [ ]` and `- [x]` lines. New tasks inherit project Definition of Done defaults when that field is blank; entering items replaces those defaults.
- **Clearing fields:** Empty list fields clear existing entries on edit. Priority cannot be cleared because Backlog.md provides no clear flag.
- **Questions and comments:** Ask questions and answer open ones directly inline under **Questions & answers** on the task detail view (and promote answers to proposed decisions). Both questions and comments are also available under **More fields** when editing a task.
- **Concurrent edits:** Non-overlapping changes (including parallel list additions) merge automatically. Conflicts prompt you to choose **Keep mine** or **Use saved**. Assignment takeovers reported by Backlog.md require clicking **Confirm assignment change**.
- **Partial or uncertain writes:** Timeouts or abnormal exits pause resubmission until you review the refreshed task or matching drafts/tasks. If a multi-command Definition of Done edit commits its main changes but fails to apply check states, the committed comment draft is cleared and retrying sends only the remaining check-state flags.

## Trust & Safety

Open the board only from a checkout you trust. Task, milestone, draft, doc, decision, configuration (`config set`), and health-repair (`doctor --fix --yes`) operations execute Backlog.md directly in the checkout shown in the pane, whose configuration may enable Git hooks or automatic commits. To edit a task visible from another branch or linked worktree, open the board from the checkout containing that task's local file.

## Known Limitations

- **Draft detail/edit view** is not yet available because Backlog.md 2.1.x does not support `--json` on `draft view`.
- **Unrecognized statuses** are displayed in a separate read-only column.
- **Pane reuse** by canonical project root is not yet available from Tern's window pane API, so running **Open Backlog Board** opens a new pane.
- **Windows ancestor symlinks:** Canonical path resolution on Windows follows leaf junctions/symlinks (up to 8 hops), but does not resolve symlinked parent directories above the checkout root.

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
  - `tests/sections.txt` — Drafts (create/promote), Docs (table list/detail/edit), and Decisions (table list/two-column detail/accept/status filter).
  - `tests/overview-search.txt` — Overview KPIs and waiting-on-you links, Global Search, Decision detail archive action, inline question answer, and promote-to-decision.
  - `tests/v03-features.txt` — Milestone Lanes, `Archive all Done`, Overview trends & window pills, Markdown rendering in Docs, and Settings/`doctor`.
  - `tests/calendar.txt` — Calendar month grid, `Due / Updated` toggle, overdue count, `+N more` expand, undated strip, `+` due-date preset, and task drawer.
  - `tests/v04-features.txt` — quick filter pills, subtask `↳ X/Y` progress and List nesting, decision supersede flow, and editable Settings (`backlog config set` persistence).
  - `tests/nice-to-have.txt` — Overview timing KPIs, `/` opening Global Search from Overview, Calendar `Week` view, clickable `N overdue` jump to List view, and the `?` shortcuts modal.
  - `tests/workspace-switch.txt` — multi-repo workspace header switcher pills, Settings `Workspace projects` switch buttons, and round-trip switching between a superproject and child repo.
  - `tests/v21-features.txt` — Backlog.md 2.1 features: **Finish anyway** (`--force`) move retry on unchecked DoD, follow-up replies (`A1:`/`A2:`), per-answer promote (`--answer`), and Overview **Delivery** & **Records** cards.
  - `tests/form-suggest.txt` — search-with-suggestions dropdowns for **Dependencies**, **Milestone**, **Labels**, and **Assignees** (browse on focus, filter by typing, `Escape`, `Enter`, and click-to-append).
  - `tests/date-picker.txt` — floating calendar date picker on task and milestone **Due date** fields (month navigation, pick day, `Clear`, `Escape`).
- **`tests/cli-contract.sh`** — verifies the Backlog.md 2.0.5–2.1.x CLI contract in a temporary Git repo (normalization, subtask IDs, AC/DoD round-trips, assignment takeover, archive/delete, milestones including reassign, draft/doc/decision lifecycles, `answer`, `promote-answer`, `demote`, `search`, and linked worktrees).
- **`tests/conflict-logic.luau`** — Luau unit tests covering merge/normalization, `statuses_array`, UTF-16 cursor navigation, `takeover_revision`, partial-save recovery, `check_archive`, `check_milestone_op`, `check_record_op`, `plan_reorder`, quick filters, config validation (`config_spec` / `validate_config_value`), Windows path handling (`backlog-path.luau`), form search/suggestion helpers (`token_at_cursor`, `build_suggestions`, `apply_suggestion`, bare-assignee deduplication), milestone helpers/validation, Flow graph logic, Draft/Doc/Decision parsers/filters/forms, `search_results`, `statistics` (including trends/timings), `parse_config`, `workspace_projects` (`openTasks` fallback), Markdown parsing, and Calendar date/month/week logic (`shift_days`, `build_week`, leap years).

## License

[MIT](LICENSE)

--!strict

local data = require("./backlog-data")
local paths = require("./backlog-path")
local writes = require("./backlog-write")
local input = require("./text-draft")
local forms = require("./backlog-form")
local filters = require("./backlog-filter")
local views = require("./backlog-view")
local session = require("./backlog-session")
local milestones = require("./backlog-milestone")
local records = require("./backlog-records")
local sections_view = require("./backlog-sections-view")
local calendar = require("./backlog-calendar")
type Task = data.Task
type Details = data.Details
type Milestone = data.Milestone
type MilestoneForm = milestones.MilestoneForm
type MilestoneConfirm = milestones.MilestoneConfirm
type Document = data.Document
type Decision = data.Decision
type RecordConfirm = records.RecordConfirm
type DraftForm = records.DraftForm
type DocForm = records.DocForm
type DecisionForm = records.DecisionForm
type SectionDetail = sections_view.SectionDetail

type Column = views.Column
type Location = { column: number, row: number }
type DetailView = views.DetailView

type MovePicker = views.MovePicker
type TaskForm = forms.TaskForm

type State = {
	directory: string?,
	root: string?,
	name: string?,
	executable: string?,
	cli_version: string?,
	columns: { Column },
	locations: { [string]: Location },
	all_statuses: { string },
	all_tasks: { Task },
	mode: "overview" | "search" | "tasks" | "milestones" | "drafts" | "docs" | "decisions" | "settings",
	stats: data.StatsSnapshot?,
	stats_days: string,
	board_lanes: boolean,
	archive_done_confirm: { status: string, filtered: boolean, tasks: { { id: string, title: string } } }?,
	config_entries: { data.ConfigEntry }?,
	config_loading: boolean,
	config_error: string?,
	config_confirm: { key: string, value: string }?,
	config_draft: { key: string, draft: input.Draft }?,
	config_saving: boolean,
	config_save_error: string?,
	settings_revision: number,
	doctor_output: string?,
	doctor_ok: boolean?,
	doctor_loading: boolean,
	doctor_fix_confirm: boolean,
	workspace_projects: { data.WorkspaceProject }?,
	global_search_draft: input.Draft,
	global_search_focused: boolean,
	global_search_type: string,
	global_search_results: { data.SearchResult }?,
	global_search_loading: boolean,
	global_search_revision: number,
	global_search_error: string?,
	drafts: { Task }?,
	archived_drafts: { Task }?,
	docs: { Document }?,
	archived_docs: { Document }?,
	decisions: { Decision }?,
	archived_decisions: { Decision }?,
	section_scope: "active" | "archived",
	section_loading: boolean,
	section_revision: number,
	section_error: string?,
	section_detail: SectionDetail?,
	record_confirm: RecordConfirm?,
	draft_form: DraftForm?,
	doc_form: DocForm?,
	decision_form: DecisionForm?,
	decision_status_filter: string,
	tasks_view: "list" | "board" | "flow" | "calendar",
	calendar_year: number,
	calendar_month: number,
	calendar_scale: "month" | "week",
	calendar_anchor_date: string,
	calendar_last_today: string,
	calendar_field: calendar.DateField,
	calendar_expanded_days: { [string]: boolean },
	calendar_undated_open: boolean,
	shortcuts_open: boolean,
	list_scope: "active" | "completed" | "archived",
	completed_tasks: { Task }?,
	archived_tasks: { Task }?,
	completed_lookup_failed: boolean?,
	archived_lookup_failed: boolean?,
	scope_loading: boolean,
	scope_revision: number,
	scope_error: string?,
	list_collapsed: { [string]: boolean },
	milestones: { Milestone },
	archived_milestones: { Milestone },
	milestone_labels: { [string]: string },
	milestone_show_archived: boolean,
	milestone_collapsed: { [string]: boolean },
	milestone_show_all: { [string]: boolean },
	milestone_form: MilestoneForm?,
	milestone_confirm: MilestoneConfirm?,
	milestone_error: string?,
	milestone_load_error: string?,
	filters: filters.Filters,
	filter_options: filters.FilterOptions,
	filters_open: boolean,
	filter_select_open: { [string]: boolean },
	filter_select_active: { [string]: string },
	search_draft: input.Draft,
	search_focused: boolean,
	filtered_count: number,
	column: number,
	selected: string?,
	detail: DetailView?,
	form: TaskForm?,
	picker: MovePicker?,
	move_error: { id: string, message: string, sticky: boolean?, retry_to: string?, can_force: boolean? }?,
	read_revision: number,
	count: number,
	updated: string?,
	workflow_expanded: { [string]: boolean },
	detail_refresh_id: string?,
	pane: number,
	poll_timer: TimerHandle?,
	snapshot_digest: string?,
	loading: boolean,
	refreshing: boolean,
	polling: boolean,
	error: string?,
	closed: boolean,
}

local ui = tern.ui
local boards: { [string]: { [State]: BlockCx } } = {}
local running: { [number]: State } = {}
local cli_versions: { [string]: string } = {}
local TIMEOUT_MS = 10000
local POLL_MS = 10000
local INSTALL_LOCATIONS = {
	"/opt/homebrew/bin/backlog",
	"/usr/local/bin/backlog",
	"/home/linuxbrew/.linuxbrew/bin/backlog",
	"/usr/bin/backlog",
}
local CLI_SETUP = "Install Backlog.md 2.0.5+ or set BACKLOG_BOARD_EXECUTABLE to its trusted absolute path in the Tern host environment."

local function absolute(value: any): boolean
	return paths.is_absolute(value)
end

local function resolve_executable(): string?
	local configured = tern.getenv("BACKLOG_BOARD_EXECUTABLE")
	if configured and configured ~= "" then
		return if absolute(configured) and tern.fs.exists(configured) then configured else nil
	end
	local candidates = if paths.is_windows() then paths.windows_candidates(tern.getenv) else INSTALL_LOCATIONS
	for _, path in candidates do
		if tern.fs.exists(path) then
			return path
		end
	end
	return nil
end

local function is_live(state: State): boolean
	return not state.closed and running[state.pane] == state
end

local function pane_alive(pane: number): boolean
	for _, info in tern.pane.list() do
		if info.pane == pane then
			return true
		end
	end
	return false
end

local function retire(state: State)
	state.closed = true
	local timer = state.poll_timer
	state.poll_timer = nil
	if timer then
		timer:cancel()
	end
	if running[state.pane] == state then
		running[state.pane] = nil
	end
	local root = state.root
	local live = root and boards[root]
	if root and live then
		live[state] = nil
		if next(live) == nil then
			boards[root] = nil
		end
	end
end

local function run(
	state: State,
	cx: BlockCx,
	cwd: string,
	argv: { string },
	label: string,
	spawn_help: string,
	on_success: (string) -> (),
	on_failure: ((string) -> ())?,
	valid: (() -> boolean)?
)
	local function fail(message: string)
		if on_failure then
			on_failure(message)
		else
			state.error = message
			state.loading = false
			state.refreshing = false
			state.polling = false
			cx:render()
		end
	end

	local ok, err = pcall(tern.process.run, argv, { cwd = cwd, timeout_ms = TIMEOUT_MS }, function(result: ProcessResult)
		if not is_live(state) or (valid and not valid()) then
			return
		end
		if result.timed_out then
			fail(label .. " timed out. Check the checkout and reopen Backlog Board.")
		elseif result.status ~= 0 then
			local diagnostic = data.trim(result.stderr)
			if diagnostic == "" then
				diagnostic = data.trim(result.stdout)
			end
			if string.find(diagnostic, "No Backlog.md project found", 1, true) then
				fail("No Backlog.md project found. Open the board from an initialized checkout or run backlog init in the intended project.")
			else
				fail(label .. " failed (exit " .. tostring(result.status) .. "). " .. string.sub(diagnostic, 1, 500))
			end
		else
			on_success(result.stdout)
		end
	end)
	if not ok then
		fail(label .. " could not start. " .. spawn_help .. " " .. tostring(err))
	end
end

local function unsupported(command: string): string
	return "Backlog.md returned unsupported output for " .. command .. ". " .. CLI_SETUP
end

local function rebuild_columns(state: State)
	local statuses = state.all_statuses
	local all_tasks = state.all_tasks
	local visible_tasks = filters.filter_tasks(all_tasks, state.filters, state.milestone_labels)
	state.filter_options = filters.build_options(statuses, all_tasks, state.milestone_labels)
	local columns: { Column } = {}
	local indices = {}
	local previous = state.columns[state.column]
	local current = 1
	for _, status in statuses do
		local key = "status:" .. string.lower(status)
		local index = #columns + 1
		columns[index] = { key = key, label = status, tasks = {} }
		indices[string.lower(status)] = index
		if previous and previous.key == key then
			current = index
		end
	end

	local unknown: Column = { key = "unknown", label = "Unrecognized status", tasks = {}, unknown = true }
	local locations: { [string]: Location } = {}
	for _, task in visible_tasks do
		local index = indices[string.lower(task.status)] or (#statuses + 1)
		local column = columns[index] or unknown
		table.insert(column.tasks, task)
		locations[task.id] = { column = index, row = #column.tasks }
	end
	if #unknown.tasks > 0 then
		table.insert(columns, unknown)
		if previous and previous.unknown then
			current = #columns
		end
	end

	local location = state.selected and locations[state.selected]
	state.column = if location then location.column else math.min(current, math.max(1, #columns))
	local col = columns[state.column]
	local first = col and col.tasks[1]
	if not location then
		state.selected = if first then first.id else nil
	end
	state.columns = columns
	state.locations = locations
	state.count = #all_tasks
	state.filtered_count = #visible_tasks
end

local function find_task(tasks: { Task }, id: string): Task?
	for _, task in tasks do
		if task.id == id then
			return task
		end
	end
	return nil
end

local function replace_snapshot(
	state: State,
	statuses: { string },
	tasks: { Task },
	active_milestones: { Milestone },
	archived_milestones: { Milestone }
)
	state.all_statuses = statuses
	state.all_tasks = tasks
	state.milestones = active_milestones
	state.archived_milestones = archived_milestones
	state.milestone_labels = milestones.label_map(active_milestones, archived_milestones)
	rebuild_columns(state)
	state.updated = os.date("%H:%M:%S") :: string
	if state.move_error then
		local existing = find_task(tasks, state.move_error.id)
		if state.move_error.can_force then
			if not existing or (state.move_error.retry_to and string.lower(existing.status) == string.lower(state.move_error.retry_to)) then
				state.move_error = nil
			end
		elseif not state.move_error.sticky and not existing then
			state.move_error = nil
		end
	end
end

local function awaiting_task_details(form: TaskForm): boolean
	return session.awaiting_details(form.phase)
end

local open_details: (State, BlockCx, string) -> ()
local load_scope_tasks: (State, BlockCx, "completed" | "archived", boolean?) -> ()
local load_section: (State, BlockCx, "drafts" | "docs" | "decisions", "active" | "archived", boolean?) -> ()
local load_settings: (State, BlockCx) -> ()
local merge_task_refresh = forms.merge_refresh
local schedule_poll: (State, BlockCx) -> ()

local function snapshot_digest(
	statuses: { string },
	tasks: { Task },
	active_milestones: { Milestone },
	archived_milestones: { Milestone }
): string?
	local ok, encoded = pcall(tern.json.encode, {
		statuses = statuses,
		tasks = tasks,
		milestones = active_milestones,
		archived_milestones = archived_milestones,
	})
	return if ok then encoded else nil
end

local function load_snapshot(
	state: State,
	cx: BlockCx,
	root: string,
	executable: string,
	valid: () -> boolean,
	scope_statuses: { string }?,
	background: boolean?,
	had_error: boolean?
)
	local function fail(command: string)
		state.error = unsupported(command)
		state.loading = false
		state.refreshing = false
		state.polling = false
		cx:render()
	end

	local function load_tasks(statuses: { string })
		run(state, cx, root, { executable, "--project", ".", "task", "list", "--json" }, "Load tasks", CLI_SETUP, function(task_output)
			local tasks = data.tasks(task_output)
			if not tasks then
				fail("task list")
				return
			end
			local function commit(active_ms: { Milestone }, archived_ms: { Milestone })
				local digest = snapshot_digest(statuses, tasks, active_ms, archived_ms)
				local changed = digest == nil or digest ~= state.snapshot_digest
				local detail_id = state.detail_refresh_id
				state.detail_refresh_id = nil
				local previous_detail = state.detail
				if changed or not background then
					state.snapshot_digest = digest
					replace_snapshot(state, statuses, tasks, active_ms, archived_ms)
				end
				state.loading = false
				state.refreshing = false
				state.polling = false
				state.error = nil
				if changed or not background or had_error or detail_id ~= nil then
					cx:render()
				end
				if detail_id then
					open_details(state, cx, detail_id)
				elseif background and changed and previous_detail and not state.form then
					local updated = find_task(tasks, previous_detail.task.id)
					if updated and (
						updated.updatedAt ~= previous_detail.task.updatedAt
						or updated.status ~= previous_detail.task.status
						or updated.title ~= previous_detail.task.title
					) then
						open_details(state, cx, updated.id)
					end
				end
				if state.tasks_view == "list" and state.list_scope ~= "active" then
					load_scope_tasks(state, cx, state.list_scope, background)
				end
				if state.mode == "drafts" or state.mode == "docs" or state.mode == "decisions" then
					load_section(state, cx, state.mode, state.section_scope, background)
				end
			end

			local function fetch_archived(active_ms: { Milestone }, active_err: string?)
				local ok = pcall(tern.process.run, { executable, "--project", ".", "milestone", "list", "--archived", "--show-completed", "--json" }, { cwd = root, timeout_ms = TIMEOUT_MS }, function(result: ProcessResult)
					if not is_live(state) or not valid() then
						return
					end
					local parsed = if not result.timed_out and result.status == 0 then data.milestones(result.stdout, true) else nil
					local archived_err = if parsed then nil
						elseif result.timed_out then "Archived milestone list timed out."
						else "Could not refresh archived milestones."
					state.milestone_load_error = active_err or archived_err
					commit(active_ms, parsed or state.archived_milestones)
				end)
				if not ok then
					state.milestone_load_error = active_err or "Could not start archived milestone list."
					commit(active_ms, state.archived_milestones)
				end
			end

			local ok = pcall(tern.process.run, { executable, "--project", ".", "milestone", "list", "--show-completed", "--json" }, { cwd = root, timeout_ms = TIMEOUT_MS }, function(result: ProcessResult)
				if not is_live(state) or not valid() then
					return
				end
				local parsed = if not result.timed_out and result.status == 0 then data.milestones(result.stdout, false) else nil
				local active_err = if parsed then nil
					elseif result.timed_out then "Milestone list timed out."
					else "Could not refresh milestones."
				fetch_archived(parsed or state.milestones, active_err)
			end)
			if not ok then
				fetch_archived(state.milestones, "Could not start milestone list.")
			end
		end, nil, valid)
	end

	if scope_statuses then
		load_tasks(scope_statuses)
		return
	end

	run(state, cx, root, { executable, "--project", ".", "config", "get", "statuses" }, "Load statuses", CLI_SETUP, function(stdout)
		local statuses = data.statuses(stdout)
		if not statuses then
			fail("config get statuses")
			return
		end
		load_tasks(statuses)
	end, nil, valid)
end

local function contains_directory(root: string, directory: string): boolean
	if not paths.is_inside(root, directory) then
		return false
	end
	local current = paths.normalize(directory)
	local target = paths.normalize(root)
	while not paths.same_path(current, target) do
		-- A linked worktree has a .git file. An outer project must not claim it.
		if tern.fs.exists(paths.join(current, ".git")) then
			return false
		end
		local parent = paths.parent_dir(current)
		if not parent then
			return false
		end
		current = parent
	end
	return true
end

local function merge_workspace_projects(existing: { data.WorkspaceProject }?, incoming: { data.WorkspaceProject }, root: string): { data.WorkspaceProject }
	if #incoming >= 2 or not existing or #existing < 2 then
		return incoming
	end
	for _, proj in existing do
		if type(proj.path) == "string" and paths.same_path(proj.path, root) then
			return existing
		end
	end
	return incoming
end

local function load(state: State, cx: BlockCx, directory: string, executable: string, saved_root: string?, background: boolean?, had_error: boolean?)
	state.read_revision += 1
	local revision = state.read_revision
	local function valid(): boolean
		return state.read_revision == revision
	end
	run(state, cx, directory, paths.pwd_command(), "Resolve project directory", "Reopen from a terminal in the checkout.", function(stdout)
		local directory_path = string.gsub(stdout, "\r?\n$", "")
		if not absolute(directory_path) then
			state.error = "Project directory unavailable. Reopen from a terminal in the checkout."
			state.loading = false
			state.refreshing = false
			state.polling = false
			cx:render()
			return
		end
		directory_path = paths.normalize(directory_path)
		state.directory = directory_path

		local stats_args = { executable, "--project", ".", "statistics" }
		if state.stats_days and state.stats_days ~= "" then
			table.insert(stats_args, "--days=" .. state.stats_days)
		end
		table.insert(stats_args, "--json")
		run(state, cx, directory_path, stats_args, "Discover Backlog.md project", CLI_SETUP, function(stats)
			local project = data.envelope(stats, "statistics")
			local scope = project and project.scope
			if type(scope) ~= "table" or scope.kind ~= "project" or scope.id ~= "."
				or not absolute(scope.path) or type(scope.name) ~= "string" or data.trim(scope.name) == ""
			then
				state.error = unsupported("statistics")
				state.loading = false
				state.refreshing = false
				state.polling = false
				cx:render()
				return
			end

			local root: string = paths.normalize(scope.path)
			if (saved_root and not paths.same_path(root, saved_root)) or not contains_directory(root, directory_path) then
				state.error = "The Backlog.md project directory could not be verified. Reopen the board from the intended project root."
				state.loading = false
				state.refreshing = false
				state.polling = false
				cx:render()
				return
			end

			local first_bind = state.root == nil
			state.root = root
			state.name = scope.name
			local parsed_stats = data.statistics(stats)
			if parsed_stats then
				state.stats = parsed_stats
			end
			local live = boards[root] or {}
			boards[root] = live
			live[state] = cx
			if first_bind or not background then
				cx:render()
			end
			if not state.poll_timer then
				schedule_poll(state, cx)
			end
			if first_bind then
				local cached_ver = cli_versions[executable]
				if cached_ver then
					state.cli_version = cached_ver
				else
					pcall(tern.process.run, { executable, "--version" }, { cwd = root, timeout_ms = TIMEOUT_MS }, function(result: ProcessResult)
						if not is_live(state) or not valid() then return end
						if not result.timed_out and result.status == 0 then
							local ver = data.trim(result.stdout)
							if ver ~= "" then
								cli_versions[executable] = ver
								state.cli_version = ver
								cx:render()
							end
						end
					end)
				end
				pcall(tern.process.run, { executable, "--project", ".", "workspace", "list", "--json" }, { cwd = root, timeout_ms = TIMEOUT_MS }, function(result: ProcessResult)
					if not is_live(state) or not valid() then return end
					if not result.timed_out and result.status == 0 then
						local projects = data.workspace_projects(result.stdout)
						if projects then
							state.workspace_projects = merge_workspace_projects(state.workspace_projects, projects, root)
							cx:render()
						end
					end
				end)
			end
			load_snapshot(state, cx, root, executable, valid, data.statuses_array(scope.statuses), background, had_error)
		end, nil, valid)
	end, nil, valid)
end

local function discover_windows_executable(
	state: State,
	cx: BlockCx,
	directory: string,
	saved_root: string?
)
	local sysroot = tern.getenv("SystemRoot")
	local probe_cwd = if sysroot and paths.is_windows_path(sysroot, true) then sysroot else "C:\\Windows"
	local function fail_missing(detail: string?)
		if not is_live(state) then
			return
		end
		local os_name = if tern.runtime and type(tern.runtime.os) == "string" then tern.runtime.os else "unknown"
		local suffix = " (os=" .. os_name .. (if detail and detail ~= "" then ", " .. detail else "") .. ")"
		state.loading = false
		state.error = "Backlog.md executable not found. " .. CLI_SETUP .. suffix
		cx:render()
	end
	local ok, err = pcall(tern.process.run, { "where.exe", "backlog" }, { cwd = probe_cwd, timeout_ms = TIMEOUT_MS }, function(result: ProcessResult)
		if not is_live(state) then
			return
		end
		if not result.timed_out and result.status == 0 then
			local found = paths.parse_where_output(result.stdout, directory)
			local chosen: string? = nil
			for _, candidate in found do
				if tern.fs.exists(candidate) then
					chosen = candidate
					break
				end
			end
			if not chosen and #found > 0 then
				chosen = found[1]
			end
			if chosen then
				state.executable = chosen
				load(state, cx, directory, chosen, saved_root)
				return
			end
			local raw = data.trim(result.stdout)
			fail_missing(if raw ~= "" then "where returned: " .. string.sub(raw, 1, 160) else "where returned no usable executable")
		else
			local diag = data.trim(if data.trim(result.stderr) ~= "" then result.stderr else result.stdout)
			fail_missing(if result.timed_out then "where.exe timed out" elseif diag ~= "" then "where.exe: " .. string.sub(diag, 1, 160) else "where.exe exit " .. tostring(result.status))
		end
	end)
	if not ok then
		fail_missing("where.exe spawn failed: " .. tostring(err))
	end
end

local function select_row(state: State, column: number, row: number)
	state.column = column
	local task = state.columns[column].tasks[row]
	state.selected = if task then task.id else nil
end

local function cancel_scope_load(state: State)
	state.scope_revision += 1
	state.scope_loading = false
	state.scope_error = nil
end

load_scope_tasks = function(state: State, cx: BlockCx, scope: "completed" | "archived", background: boolean?)
	local root, executable = state.root, state.executable
	if not root or not executable then
		return
	end
	state.scope_revision += 1
	local rev = state.scope_revision
	local flag = if scope == "completed" then "--completed" else "--archived"
	if not background then
		state.scope_loading = true
		state.scope_error = nil
		cx:render()
	end
	local ok = pcall(tern.process.run, { executable, "--project", ".", "task", "list", flag, "--json" }, { cwd = root, timeout_ms = TIMEOUT_MS }, function(result: ProcessResult)
		if not is_live(state) or state.scope_revision ~= rev then
			return
		end
		local parsed = if not result.timed_out and result.status == 0 then data.tasks(result.stdout) else nil
		local previous = if scope == "completed" then state.completed_tasks else state.archived_tasks
		local prev_err = state.scope_error
		local changed = true
		if background and parsed and previous then
			local ok_p, enc_prev = pcall(tern.json.encode, previous)
			local ok_n, enc_next = pcall(tern.json.encode, parsed)
			changed = not ok_p or not ok_n or enc_prev ~= enc_next
		end
		if scope == "completed" then
			state.completed_tasks = parsed or state.completed_tasks or {}
			state.completed_lookup_failed = parsed == nil
		else
			state.archived_tasks = parsed or state.archived_tasks or {}
			state.archived_lookup_failed = parsed == nil
		end
		state.scope_loading = false
		if not parsed then
			state.scope_error = if result.timed_out then "Loading " .. scope .. " tasks timed out." else unsupported("task list " .. flag)
		else
			state.scope_error = nil
		end
		if not background or changed or prev_err ~= state.scope_error then
			cx:render()
		end
	end)
	if not ok and state.scope_revision == rev then
		state.scope_loading = false
		state.scope_error = "Could not start loading " .. scope .. " tasks."
		cx:render()
	end
end

open_details = function(state: State, cx: BlockCx, id: string)
	local form = state.form
	local edit_form = if form and form.mode == "edit" and form.id == id then form else nil
	local location, root, executable = state.locations[id], state.root, state.executable
	local task = if location then state.columns[location.column].tasks[location.row] else find_task(state.all_tasks, id)
	if not task and state.completed_tasks then
		task = find_task(state.completed_tasks, id)
	end
	if not task and state.archived_tasks then
		task = find_task(state.archived_tasks, id)
	end
	if not task or not root or not executable or state.loading then
		if edit_form and awaiting_task_details(edit_form) then
			edit_form.phase = "refresh-failed"
			edit_form.detail_refresh_error = "The task is unavailable in the refreshed board."
			cx:render()
		end
		return
	end
	if location then
		select_row(state, location.column, location.row)
	end
	local detail: DetailView = { task = task }
	state.detail = detail

	local function fail(message: string)
		if state.detail == detail then
			detail.error = message
			if edit_form and state.form == edit_form and awaiting_task_details(edit_form) then
				edit_form.phase = "refresh-failed"
				edit_form.detail_refresh_error = message
			end
			cx:render()
		end
	end

	run(state, cx, root, { executable, "--project", ".", "task", "view", id, "--json" }, "Load task " .. id, CLI_SETUP, function(stdout)
		if state.detail ~= detail then
			return
		end
		local parsed = data.details(stdout, id)
		if not parsed then
			fail(unsupported("task view"))
			return
		end
		detail.data = parsed
		if edit_form and state.form == edit_form then
			merge_task_refresh(edit_form, parsed)
			if awaiting_task_details(edit_form) then
				-- Preserve edit_form.error so stale-task / edit-unverified / uncertain-write warnings stay visible.
				edit_form.phase = "editing"
				edit_form.detail_refresh_error = nil
			end
		end
		cx:render()
		-- Lazily resolve dependencies stored in backlog/completed/ or backlog/archive/tasks/.
		local need_completed = state.completed_tasks == nil and not state.completed_lookup_failed
		local need_archived = state.archived_tasks == nil and not state.archived_lookup_failed
		if #parsed.dependencies > 0 and (need_completed or need_archived) then
			local has_missing = false
			for _, dep in parsed.dependencies do
				local dep_lower = string.lower(data.trim(dep))
				local found = false
				for _, t in state.all_tasks do
					if string.lower(t.id) == dep_lower then
						found = true
						break
					end
				end
				if not found then
					has_missing = true
					break
				end
			end
			if has_missing then
				local function fetch_dep_scope(flag: string, done: ({ Task }?) -> ())
					local ok = pcall(tern.process.run, { executable, "--project", ".", "task", "list", flag, "--json" }, { cwd = root, timeout_ms = TIMEOUT_MS }, function(res: ProcessResult)
						if not is_live(state) then return end
						done(if not res.timed_out and res.status == 0 then data.tasks(res.stdout) else nil)
					end)
					if not ok then done(nil) end
				end
				local function maybe_fetch_archived()
					if state.archived_tasks ~= nil or state.archived_lookup_failed then
						return
					end
					fetch_dep_scope("--archived", function(arch)
						if arch then
							state.archived_tasks = arch
							state.archived_lookup_failed = false
							if state.detail == detail then cx:render() end
						else
							state.archived_lookup_failed = true
						end
					end)
				end
				if need_completed then
					fetch_dep_scope("--completed", function(comp)
						if comp then
							state.completed_tasks = comp
							state.completed_lookup_failed = false
							if state.detail == detail then cx:render() end
						else
							state.completed_lookup_failed = true
						end
						maybe_fetch_archived()
					end)
				else
					maybe_fetch_archived()
				end
			end
		end
	end, fail)
end

local function refresh(state: State, cx: BlockCx, force: boolean?, background: boolean?)
	local directory, executable = state.root or state.directory, state.executable
	local today = os.date("%Y-%m-%d") :: string
	if state.calendar_last_today and today ~= state.calendar_last_today then
		local prev_y, prev_m = calendar.parse_ymd(state.calendar_last_today)
		local now_y, now_m = calendar.parse_ymd(today)
		if state.calendar_anchor_date == state.calendar_last_today then
			state.calendar_anchor_date = today
		end
		if prev_y and prev_m and now_y and now_m and state.calendar_year == prev_y and state.calendar_month == prev_m then
			state.calendar_year = now_y
			state.calendar_month = now_m
		end
		state.calendar_last_today = today
		cx:render()
	end
	local busy = state.loading or state.refreshing or (background == true and state.polling)
	if (force or not busy) and directory and executable then
		local had_error = state.error ~= nil
		if state.mode == "settings" and state.root then
			load_settings(state, cx)
		end
		if state.updated == nil then
			state.loading = true
		elseif background then
			state.polling = true
		else
			state.refreshing = true
			state.polling = false
		end
		if not background then
			state.error = nil
			state.completed_lookup_failed = nil
			state.archived_lookup_failed = nil
		end
		load(state, cx, directory, executable, state.root, background, had_error)
	end
end

schedule_poll = function(state: State, cx: BlockCx)
	local previous = state.poll_timer
	state.poll_timer = nil
	if previous then
		previous:cancel()
	end
	if not is_live(state) or not state.executable or not state.root then
		return
	end
	state.poll_timer = tern.timer(POLL_MS, function()
		state.poll_timer = nil
		if not is_live(state) or not pane_alive(state.pane) then
			retire(state)
			return
		end
		if not state.loading and not state.refreshing and not state.polling then
			refresh(state, cx, false, true)
		end
		schedule_poll(state, cx)
	end)
end

local function can_write(state: State): boolean
	return state.root ~= nil and state.executable ~= nil and state.updated ~= nil
		and not state.loading and state.error == nil
end

local function render_checkout(root: string)
	for _, cx in boards[root] or {} do
		cx:render()
	end
end

local function reconcile(root: string)
	for state, cx in boards[root] or {} do
		refresh(state, cx, true)
	end
end

local function queue_form_detail_refresh(state: State, form: TaskForm)
	form.phase = "refreshing"
	form.detail_refresh_error = nil
	state.detail_refresh_id = form.id
end

local scalar_text = forms.scalar_text
local field_values = forms.field_values
local replace_form_value = forms.replace_value
local use_saved_conflict_values = forms.use_saved_conflicts
local new_form = forms.new_form
local field_text = forms.field_text
local field_multiline = forms.field_multiline
local field_advanced = forms.field_advanced
local select_options_for = forms.select_options_for
local choice_value = forms.choice_value
local choice_index = forms.choice_index
local initial_choice = forms.initial_choice
local add_list_item = forms.add_list_item
local remove_list_item = forms.remove_list_item
local commit_pending_list_items = forms.commit_pending_list_items
local create_options = forms.create_options
local edit_options = forms.edit_options
local takeover_revision = forms.takeover_revision

local function status_options(state: State, include_default: boolean, current: string?): { any }
	local options: { any } = {}
	if include_default then
		table.insert(options, { value = "", label = "Project default" })
	end
	local found = false
	for _, column in state.columns do
		if not column.unknown then
			table.insert(options, column.label)
			if current and string.lower(column.label) == string.lower(current) then
				found = true
			end
		end
	end
	if current and current ~= "" and not found then
		table.insert(options, current)
	end
	return options
end

local function select_key(form: TaskForm, key: Key): boolean
	for field_key, open in form.select_open do
		if open then
			local options = select_options_for(form, field_key)
			if options then
				if key.name == "escape" then
					form.select_open[field_key] = false
				elseif key.name == "up" or key.name == "down" then
					local current = if field_key == "status" then (form.status or "") else field_text(form, field_key)
					local active = form.select_active[field_key] or initial_choice(options, current)
					local offset = if key.name == "down" then 1 else -1
					local index = math.clamp(choice_index(options, active) + offset, 1, #options)
					form.select_active[field_key] = choice_value(options[index])
				elseif key.name == "enter" or key.name == "space" then
					local current = if field_key == "status" then (form.status or "") else field_text(form, field_key)
					local selected = form.select_active[field_key] or initial_choice(options, current)
					local field = form.fields[field_key]
					if field_key == "status" and selected ~= nil then
						form.status = selected
						form.error = nil
					elseif field and selected ~= nil then
						field.text = selected
						field.cursor = input.length(selected)
						field.anchor = nil
						form.error = nil
					end
					form.select_active[field_key] = selected
					form.select_open[field_key] = false
				end
				return true
			end
		end
	end
	return false
end

local function form_suggest_sources(state: State, form: TaskForm): forms.SuggestSources
	return forms.make_suggest_sources(
		state.filter_options.labels,
		state.filter_options.assignees,
		state.milestones,
		state.all_tasks,
		state.completed_tasks,
		form.id
	)
end

local function dp_initial_month(value: string): { year: number, month: number }
	local y, m = calendar.parse_ymd(value)
	if y and m then
		return { year = y, month = m }
	end
	local now = os.date("*t") :: any
	return { year = now.year, month = now.month }
end

local function handle_dp_action(
	act: string,
	prefix: string,
	current: { year: number, month: number }?,
	draft: input.Draft
): (boolean, { year: number, month: number }?)
	if act == prefix .. "-toggle" then
		if current then
			return true, nil
		end
		return true, dp_initial_month(draft.text)
	elseif act == prefix .. "-prev" and current then
		local ny, nm = calendar.shift_month(current.year, current.month, -1)
		return true, { year = ny, month = nm }
	elseif act == prefix .. "-next" and current then
		local ny, nm = calendar.shift_month(current.year, current.month, 1)
		return true, { year = ny, month = nm }
	elseif act == prefix .. "-today" then
		local today = os.date("%Y-%m-%d") :: string
		draft.text = today
		draft.cursor = input.length(today)
		draft.anchor = nil
		return true, nil
	elseif act == prefix .. "-clear" then
		draft.text = ""
		draft.cursor = 0
		draft.anchor = nil
		return true, nil
	end
	local pat_prefix = string.gsub(prefix, "%-", "%%-")
	local day_str = string.match(act, "^" .. pat_prefix .. "%-day%-(%d%d%d%d%-%d%d%-%d%d)$")
	if day_str then
		draft.text = day_str
		draft.cursor = input.length(day_str)
		draft.anchor = nil
		return true, nil
	end
	return false, current
end

local function suggest_key(state: State, form: TaskForm, key: Key): boolean
	local field_key = form.suggest_field
	if not field_key or field_key ~= form.focused or not forms.is_suggest_field(field_key) then
		return false
	end
	local field = form.fields[field_key]
	if not field then
		return false
	end
	local items, _, append_token = forms.build_suggestions(field_key, field, form_suggest_sources(state, form), form.suggest_browse == true)
	if key.name == "escape" then
		form.suggest_field = nil
		form.suggest_index = 1
		form.suggest_browse = false
		return true
	elseif #items == 0 or key.ctrl or key.meta then
		return false
	elseif key.name == "down" or key.name == "up" then
		local offset = if key.name == "down" then 1 else -1
		form.suggest_index = math.clamp(form.suggest_index + offset, 1, #items)
		return true
	elseif key.name == "enter" then
		local picked = items[math.clamp(form.suggest_index, 1, #items)]
		if picked then
			forms.apply_suggestion(field, picked.value, forms.is_multi_suggest(field_key), append_token)
			form.takeover_revision = nil
			form.error = nil
			form.suggest_field = nil
			form.suggest_index = 1
			form.suggest_browse = false
			return true
		end
	end
	return false
end

local function form_field_id(key: string): string
	return "main.task-form-fields.field-" .. key .. "." .. key
end

local function list_field_id(key: string): string
	return "main.task-form-fields.additional-fields.list-" .. key .. ".entry-row.entry"
end

local function start_create(state: State, cx: BlockCx, status: string?, preset_milestone: string?, preset_due_date: string?)
	if not can_write(state) then
		return
	end
	state.detail = nil
	state.picker = nil
	local form = new_form("create", status, nil, status_options(state, true, status))
	if preset_milestone and preset_milestone ~= "" then
		replace_form_value(form, "milestone", preset_milestone)
	end
	if preset_due_date and preset_due_date ~= "" then
		replace_form_value(form, "dueDate", preset_due_date)
	end
	state.form = form
	cx:render()
	cx:frame({ { "focus", form_field_id("title") } })
end

local function start_edit(state: State, cx: BlockCx)
	local detail = state.detail
	if not detail or not detail.data or detail.data.archived == true or detail.task.archived == true or not can_write(state) then
		return
	end
	state.form = new_form("edit", detail.data.status, detail.data, status_options(state, false, detail.data.status))
	cx:render()
	cx:frame({ { "focus", form_field_id("title") } })
end

local function cancel_form(state: State, cx: BlockCx)
	if state.form and state.form.phase ~= "writing" then
		state.form = nil
		cx:frame({ { "focus", tern.json.null } })
	end
end

local function submit_question(state: State, cx: BlockCx)
	local form, root, executable = state.form, state.root, state.executable
	if not form or form.mode ~= "edit" or form.phase == "writing" or form.removed or not form.id or not form.original
		or awaiting_task_details(form) or form.write_outcome_uncertain or not root or not executable or not can_write(state)
	then
		return
	end
	local question = data.trim(field_text(form, "question"))
	if question == "" then
		return
	end
	form.phase = "writing"
	form.error = nil
	local accepted = writes.enqueue(root, {
		key = form.id,
		executable = executable,
		edit = {
			id = form.id,
			question = question,
			before_question = function(latest)
				form.question_attempt = session.append_attempt(latest.questions, question)
			end,
		},
		finish = function(message, failure_kind)
			if is_live(state) and state.form == form then
				form.phase = "editing"
				form.error = message
				if not message then
					form.question_outcome_uncertain = nil
					replace_form_value(form, "question", "")
					queue_form_detail_refresh(state, form)
				elseif failure_kind == "question-uncertain" then
					form.question_outcome_uncertain = true
					form.more = true
					queue_form_detail_refresh(state, form)
				elseif failure_kind == "stale-task" then
					queue_form_detail_refresh(state, form)
				end
				cx:render()
			end
			reconcile(root)
		end,
	})
	if not accepted then
		form.phase = "editing"
		form.error = "This task already has a pending change in this checkout."
	end
end

local function submit_form(state: State, cx: BlockCx)
	local form, root, executable = state.form, state.root, state.executable
	if not form or form.phase == "writing" or awaiting_task_details(form) or form.write_outcome_uncertain or next(form.conflicts) ~= nil
		or not root or not executable or not can_write(state)
	then
		return
	end
	if form.removed then
		if not form.error then
			form.error = "This task was archived or removed from the board. Copy any unsaved edits before closing."
		end
		return
	end
	commit_pending_list_items(form)
	form.suggest_field = nil
	form.suggest_index = 1
	form.suggest_browse = false
	form.date_picker = nil
	local title = data.trim(field_text(form, "title"))
	local question = data.trim(field_text(form, "question"))
	if form.question_outcome_uncertain and question ~= "" then
		form.error = "Check the saved questions, then retry or clear the question draft."
		return
	end
	local options, error_message
	if form.mode == "create" then
		options, error_message = create_options(form)
	else
		options, error_message = edit_options(form)
	end
	if not options then
		form.error = error_message
		return
	end
	local original = form.original
	if form.mode == "edit" and (not form.id or not original) then
		form.error = "Task details are unavailable. Reload the task and try again."
		return
	end
	if form.mode == "edit" then
		if #options == 0 then
			if question ~= "" then
				submit_question(state, cx)
			else
				state.form = nil
				cx:frame({ { "focus", tern.json.null } })
			end
			return
		elseif question ~= "" then
			form.error = "Ask the question before saving the other changes."
			return
		end
	end
	local milestone = data.trim(field_text(form, "milestone"))
	local milestone_changed = original ~= nil and milestone ~= scalar_text(original.milestone)
	form.phase = "writing"
	form.error = nil
	local request: writes.Request = if form.mode == "create" then {
		key = "create:" .. title,
		executable = executable,
		create = { title = title, status = if form.as_draft or form.status == "" then nil else form.status, options = options },
		finish = function(message, failure_kind)
			if is_live(state) and state.form == form then
				form.phase = "editing"
				form.error = message
				if not message then
					state.form = nil
					cx:frame({ { "focus", tern.json.null } })
				elseif failure_kind == "write-uncertain" then
					form.write_outcome_uncertain = title
					if form.as_draft or form.status == "Draft" then
						form.draft_checking = true
						form.draft_check_error = nil
						form.draft_matches = nil
						local function draft_lookup_failed(problem: string)
							form.draft_checking = nil
							form.draft_check_error = problem
							cx:render()
						end
						run(state, cx, root, { executable, "--project", ".", "draft", "list", "--json" },
							"Load drafts", CLI_SETUP, function(stdout)
								local reply = data.envelope(stdout, "draft-list")
								if not reply or type(reply.drafts) ~= "table" then
									draft_lookup_failed(unsupported("draft list"))
									return
								end
								local matches = {}
								for _, draft in reply.drafts do
									if type(draft) == "table" and draft.title == title and type(draft.id) == "string" then
										table.insert(matches, draft.id .. " · " .. title)
									end
								end
								form.draft_matches = matches
								form.draft_checking = nil
								cx:render()
							end, draft_lookup_failed, function() return state.form == form end)
					end
				end
				cx:render()
			end
			reconcile(root)
		end,
	} else {
		key = form.id :: string,
		executable = executable,
		supports_revision = data.supports_revision(state.cli_version),
		edit = {
			id = form.id :: string,
			milestone = if milestone_changed and milestone ~= "" then milestone else nil,
			prepare = function(latest, milestone_id)
				if not is_live(state) or state.form ~= form then
					return nil, "The edit form was closed."
				end
				if milestone_id then replace_form_value(form, "milestone", milestone_id) end
				merge_task_refresh(form, latest)
				if next(form.conflicts) ~= nil then
					return nil, "Resolve the conflicting fields before saving."
				end
				local current_options, problem, follow_up = edit_options(form)
				local comment = data.trim(field_text(form, "comment"))
				form.comment_attempt = if comment ~= "" then session.append_attempt(latest.comments, comment) else nil
				return current_options, problem, form.takeover_revision, follow_up
			end,
		},
		finish = function(message, failure_kind, saved, partial_save)
			if is_live(state) and state.form == form then
				form.phase = "editing"
				form.error = message
				form.takeover_revision = if message then takeover_revision(message) else nil
				if partial_save then
					-- Step 1 already committed (including any comment), so clear it before a retry.
					replace_form_value(form, "comment", "")
				end
				if saved then
					if not partial_save then
						replace_form_value(form, "comment", "")
					end
					merge_task_refresh(form, saved, partial_save)
					if not message then
						local remaining = edit_options(form)
						if remaining and #remaining == 0 and next(form.conflicts) == nil then
							state.form = nil
							state.detail_refresh_id = form.id
							cx:frame({ { "focus", tern.json.null } })
						else
							form.error = "Backlog.md accepted the edit. Review the draft against the saved task."
						end
					elseif failure_kind == "write-uncertain" then
						form.write_outcome_uncertain = title
					end
				elseif failure_kind == "partial-save" then
					form.partial_dod_pending = true
					queue_form_detail_refresh(state, form)
				elseif failure_kind == "stale-task" or failure_kind == "edit-unverified" then
					if failure_kind == "edit-unverified" then replace_form_value(form, "comment", "") end
					queue_form_detail_refresh(state, form)
				elseif failure_kind == "write-uncertain" then
					form.write_outcome_uncertain = title
					queue_form_detail_refresh(state, form)
				end
				cx:render()
			end
			reconcile(root)
		end,
	}
	local accepted = writes.enqueue(root, request)
	if not accepted then
		form.phase = "editing"
		form.error = if form.mode == "create" then "A task with this title is already being submitted from this checkout." else "This task already has a pending change in this checkout."
	end
end

local function submit_reorder(state: State, id: string, status: string, anchor_id: string, placement: "before" | "after")
	local root, executable, location = state.root, state.executable, state.locations[id]
	if not root or not executable or not location or not can_write(state) or writes.pending(root, id) then
		return
	end
	local column = state.columns[location.column]
	local task = column and column.tasks[location.row]
	if not column or column.unknown or not task or string.lower(column.label) ~= string.lower(status) or id == anchor_id then
		return
	end
	for live in boards[root] or {} do
		if live.move_error and live.move_error.id == id then
			live.move_error = nil
		end
	end
	writes.enqueue(root, {
		key = id,
		extra_keys = { anchor_id },
		executable = executable,
		reorder = {
			id = id,
			title = task.title,
			status = column.label,
			anchor_id = anchor_id,
			placement = placement,
		},
		finish = function(message, _, _, partial_save)
			if message then
				for live in boards[root] or {} do
					live.move_error = { id = id, message = message, sticky = partial_save == true }
				end
			end
			render_checkout(root)
			reconcile(root)
		end,
	})
	render_checkout(root)
end

local function submit_move(state: State, id: string, destination: string, force: boolean?)
	local root, executable, location = state.root, state.executable, state.locations[id]
	if not root or not executable or not location or not can_write(state) or writes.pending(root, id) then
		return
	end
	local from = state.columns[location.column]
	local target = nil
	for _, column in state.columns do
		if not column.unknown and column.label == destination then
			target = column
			break
		end
	end
	if from.unknown or not target or target == from then
		return
	end

	state.picker = nil
	for live in boards[root] or {} do
		if live.move_error and live.move_error.id == id then
			live.move_error = nil
		end
	end
	writes.enqueue(root, {
		key = id, executable = executable,
		move = { id = id, title = from.tasks[location.row].title, from = from.label, to = target.label, force = force == true },
		finish = function(message)
			if message then
				local can_force = not force and string.find(string.lower(message), "use --force", 1, true) ~= nil
				for live in boards[root] or {} do
					live.move_error = {
						id = id,
						message = message,
						sticky = can_force or nil,
						retry_to = if can_force then target.label else nil,
						can_force = can_force or nil,
					}
				end
				render_checkout(root)
			end
			reconcile(root)
		end,
	})
	render_checkout(root)
end

local function notify_task_removed(root: string, id: string, message: string?, partial_save: boolean?)
	for live in boards[root] or {} do
		if live.detail and live.detail.task.id == id then
			live.detail = nil
		end
		if live.detail_refresh_id == id then
			live.detail_refresh_id = nil
		end
		if live.form and live.form.mode == "edit" and live.form.id == id then
			live.form.removed = true
			live.form.phase = "editing"
			live.form.detail_refresh_error = nil
			live.form.error = if partial_save and message
				then message .. " Copy any unsaved edits before closing."
				else "This task was archived or removed from the board. Copy any unsaved edits before closing."
		end
		if message then
			live.move_error = { id = id, message = message, sticky = partial_save == true }
		end
	end
end

local function submit_archive(state: State, id: string, should_delete: boolean, expected_status: string?, confirm_completed: boolean?)
	local root, executable, location = state.root, state.executable, state.locations[id]
	if not root or not executable or not can_write(state) or writes.pending(root, id) then
		return
	end
	local detail_data = if state.detail and state.detail.task.id == id then state.detail.data else nil
	local task = if location then state.columns[location.column].tasks[location.row] else find_task(state.all_tasks, id)
	local title = if detail_data then detail_data.title else if task then task.title else nil
	if not title then
		return
	end
	for live in boards[root] or {} do
		if live.move_error and live.move_error.id == id then
			live.move_error = nil
		end
	end
	writes.enqueue(root, {
		key = id,
		executable = executable,
		archive = {
			id = id,
			title = title,
			delete = should_delete,
			expected_status = expected_status,
			confirm_completed = confirm_completed,
		},
		finish = function(message, _, _, partial_save)
			if not message or partial_save then
				notify_task_removed(root, id, message, partial_save)
			elseif message then
				for live in boards[root] or {} do
					if live.detail and live.detail.task.id == id then
						live.detail.error = message
						live.detail.confirm_action = nil
						live.detail.confirm_status = nil
						live.detail.confirm_completed = nil
					else
						live.move_error = { id = id, message = message }
					end
				end
			end
			render_checkout(root)
			reconcile(root)
		end,
	})
	render_checkout(root)
end

local function find_milestone(state: State, id: string): Milestone?
	for _, entry in state.milestones do
		if entry.id == id then
			return entry
		end
	end
	for _, entry in state.archived_milestones do
		if entry.id == id then
			return entry
		end
	end
	return nil
end

local function milestone_field_id(key: string): string
	return "main.milestone-form-fields.field-" .. key .. "." .. key
end

local function start_milestone_create(state: State, cx: BlockCx)
	if not can_write(state) then
		return
	end
	state.detail = nil
	state.milestone_confirm = nil
	state.milestone_error = nil
	state.milestone_form = milestones.new_form("add")
	cx:render()
	cx:frame({ { "focus", milestone_field_id("title") } })
end

local function start_milestone_rename(state: State, cx: BlockCx, id: string)
	if not can_write(state) then
		return
	end
	local existing = find_milestone(state, id)
	if not existing or existing.archived then
		return
	end
	state.detail = nil
	state.milestone_confirm = nil
	state.milestone_error = nil
	state.milestone_form = milestones.new_form("rename", existing)
	cx:render()
	cx:frame({ { "focus", milestone_field_id("title") } })
end

local function submit_milestone_op(state: State, op: writes.MilestoneOp)
	local root, executable = state.root, state.executable
	if not root or not executable or not can_write(state) then
		return
	end
	local key = "milestone:" .. (op.id or op.title or "new")
	if writes.pending(root, key) then
		return
	end
	state.milestone_error = nil
	local accepted = writes.enqueue(root, {
		key = key,
		executable = executable,
		milestone_op = op,
		finish = function(message)
			for live in boards[root] or {} do
				if op.id and live.milestone_confirm and live.milestone_confirm.id == op.id then
					live.milestone_confirm = nil
				end
				if message then
					live.milestone_error = message
				end
			end
			render_checkout(root)
			reconcile(root)
		end,
	})
	if not accepted then
		state.milestone_error = "That milestone already has a pending change in this checkout."
	end
	render_checkout(root)
end

local function submit_milestone_form(state: State, cx: BlockCx)
	local form, root, executable = state.milestone_form, state.root, state.executable
	if not form or form.saving or not root or not executable or not can_write(state) then
		return
	end
	form.date_picker = nil
	local title, description, due_date, clear_due, err, link_projects = milestones.validate_form(form)
	if err or not title then
		form.error = err or "Invalid milestone."
		return
	end
	if form.mode == "rename" and form.id
		and title == form.original_title
		and (due_date or "") == (form.original_due_date or "")
	then
		state.milestone_form = nil
		cx:frame({ { "focus", tern.json.null } })
		return
	end
	local key = "milestone:" .. (form.id or title)
	form.saving = true
	form.error = nil
	local op: writes.MilestoneOp = if form.mode == "add" then {
		kind = "add",
		title = title,
		description = description,
		due_date = due_date,
		link_projects = if data.supports_multi_answer(state.cli_version) then link_projects else nil,
	} else {
		kind = "rename",
		id = form.id,
		title = title,
		expected_title = form.original_title,
		expected_archived = false,
		due_date = due_date,
		clear_due_date = clear_due,
	}
	local accepted = writes.enqueue(root, {
		key = key,
		executable = executable,
		milestone_op = op,
		finish = function(message)
			if is_live(state) and state.milestone_form == form then
				form.saving = false
				if not message then
					state.milestone_form = nil
					cx:frame({ { "focus", tern.json.null } })
				else
					form.error = message
				end
				cx:render()
			end
			reconcile(root)
		end,
	})
	if not accepted then
		form.saving = false
		form.error = "That milestone already has a pending change in this checkout."
	end
end

local function find_record_by_id(list: { any }?, id: string): any
	local target = string.lower(id)
	for _, entry in list or {} do
		if type(entry.id) == "string" and string.lower(entry.id) == target then
			return entry
		end
	end
	return nil
end

load_section = function(state: State, cx: BlockCx, section: "drafts" | "docs" | "decisions", scope: "active" | "archived", background: boolean?)
	local root, executable = state.root, state.executable
	if not root or not executable then
		return
	end
	state.section_revision += 1
	local rev = state.section_revision
	local cmd = if section == "drafts" then "draft" elseif section == "docs" then "doc" else "decision"
	local args = { executable, "--project", ".", cmd, "list" }
	if scope == "archived" then
		table.insert(args, "--archived")
	end
	table.insert(args, "--json")
	if not background then
		state.section_loading = true
		state.section_error = nil
		cx:render()
	end
	local ok = pcall(tern.process.run, args, { cwd = root, timeout_ms = TIMEOUT_MS }, function(result: ProcessResult)
		if not is_live(state) or state.section_revision ~= rev then
			return
		end
		local archived = scope == "archived"
		local parsed: any = nil
		if not result.timed_out and result.status == 0 then
			if section == "drafts" then
				parsed = data.drafts(result.stdout, archived)
			elseif section == "docs" then
				parsed = data.documents(result.stdout, archived)
			else
				parsed = data.decisions(result.stdout, archived)
			end
		end
		state.section_loading = false
		if parsed then
			if section == "drafts" then
				if archived then state.archived_drafts = parsed else state.drafts = parsed end
			elseif section == "docs" then
				if archived then state.archived_docs = parsed else state.docs = parsed end
			else
				if archived then state.archived_decisions = parsed else state.decisions = parsed end
			end
			state.section_error = nil
		else
			state.section_error = if result.timed_out then "Loading " .. section .. " timed out." else unsupported(cmd .. " list")
		end
		cx:render()
	end)
	if not ok and state.section_revision == rev then
		state.section_loading = false
		state.section_error = "Could not start loading " .. section .. "."
		cx:render()
	end
end

local function open_section_detail(state: State, cx: BlockCx, section: "docs" | "decisions", id: string)
	local root, executable = state.root, state.executable
	if not root or not executable then
		return
	end
	local pool: { any }? = if section == "docs"
		then (if state.section_scope == "archived" then state.archived_docs else state.docs)
		else (if state.section_scope == "archived" then state.archived_decisions else state.decisions)
	local entry = find_record_by_id(pool, id)
	local detail: SectionDetail = {
		section = section,
		id = if entry then entry.id else id,
		title = if entry then entry.title else id,
		loading = true,
	}
	state.section_detail = detail
	state.record_confirm = nil
	cx:render()
	local cmd = if section == "docs" then "doc" else "decision"
	local ok = pcall(tern.process.run, { executable, "--project", ".", cmd, "view", detail.id, "--json" }, { cwd = root, timeout_ms = TIMEOUT_MS }, function(result: ProcessResult)
		if not is_live(state) or state.section_detail ~= detail then
			return
		end
		detail.loading = false
		if result.timed_out or result.status ~= 0 then
			detail.error = if result.timed_out then "Timed out loading " .. detail.id .. "." else unsupported(cmd .. " view")
			cx:render()
			return
		end
		if section == "docs" then
			local parsed = data.document_details(result.stdout, detail.id)
			if not parsed then detail.error = unsupported("doc view") else detail.doc = parsed; detail.title = parsed.title end
		else
			local parsed = data.decision_details(result.stdout, detail.id)
			if not parsed then detail.error = unsupported("decision view") else detail.decision = parsed; detail.title = parsed.title end
		end
		cx:render()
	end)
	if not ok and state.section_detail == detail then
		detail.loading = false
		detail.error = "Could not start " .. cmd .. " view."
		cx:render()
	end
end

local function submit_section_op(state: State, cx: BlockCx, section: "drafts" | "docs" | "decisions", key: string, request: writes.Request)
	local root = state.root
	if not root or not can_write(state) then
		return
	end
	if writes.pending(root, key) then
		return
	end
	state.section_error = nil
	request.key = key
	local prev_finish = request.finish
	request.finish = function(message, failure_kind, saved, partial_save)
		for live in boards[root] or {} do
			if live.record_confirm and ("draft:" .. live.record_confirm.id == key or "doc:" .. live.record_confirm.id == key or "decision:" .. live.record_confirm.id == key) then
				live.record_confirm = nil
			end
			if message then
				live.section_error = message
			elseif live.section_detail then
				local sd = live.section_detail
				local matches_doc = sd.section == "docs" and "doc:" .. sd.id == key and request.doc_op ~= nil
				local matches_dec = sd.section == "decisions" and "decision:" .. sd.id == key and request.decision_op ~= nil
				if matches_doc or matches_dec then
					local op_kind = if request.doc_op then request.doc_op.kind else (request.decision_op and request.decision_op.kind)
					if op_kind == "delete" then
						live.section_detail = nil
					elseif is_live(live) and boards[root] and boards[root][live]
						and (op_kind == "archive" or op_kind == "restore" or op_kind == "edit" or op_kind == "accept" or op_kind == "reject" or op_kind == "supersede")
					then
						open_section_detail(live, boards[root][live], sd.section, sd.id)
					end
				end
			end
		end
		prev_finish(message, failure_kind, saved, partial_save)
		render_checkout(root)
		reconcile(root)
	end
	if not writes.enqueue(root, request) then
		state.section_error = "That item already has a pending change in this checkout."
	end
	render_checkout(root)
end

local function submit_supersede_new(state: State, cx: BlockCx)
	local sd = state.section_detail
	if not sd or not sd.decision or sd.decision.archived or not state.executable or not can_write(state) then
		return
	end
	local title = if sd.supersede_draft then data.trim(sd.supersede_draft.text) else ""
	if title == "" then
		sd.supersede_error = "Enter a title for the replacement decision."
		return
	end
	local d = sd.decision
	if string.lower(d.status) == "superseded" then
		sd.supersede_error = "This decision is already superseded."
		return
	end
	sd.supersede_error = nil
	sd.supersede_open = false
	sd.supersede_focused = false
	sd.supersede_draft = nil
	submit_section_op(state, cx, "decisions", "decision:" .. d.id, {
		key = "decision:" .. d.id,
		executable = state.executable,
		decision_op = {
			kind = "supersede",
			id = d.id,
			title = title,
			status = "accepted",
			expected_title = d.title,
			expected_archived = false,
			expected_status = d.status,
		},
		finish = function(message)
			if message and is_live(state) and state.section_detail == sd then
				sd.supersede_open = true
				sd.supersede_draft = { text = title, cursor = input.length(title) }
				sd.supersede_error = message
			end
		end,
	})
end

local function submit_draft_form(state: State, cx: BlockCx)
	local form, root, executable = state.draft_form, state.root, state.executable
	if not form or form.saving or not root or not executable or not can_write(state) then
		return
	end
	local title, desc, labels, assignees, err = records.validate_draft_form(form)
	if err or not title then
		form.error = err or "Invalid draft."
		return
	end
	form.saving = true
	form.error = nil
	local accepted = writes.enqueue(root, {
		key = "draft:new:" .. title,
		executable = executable,
		draft_op = { kind = "create", title = title, description = desc, labels = labels, assignees = assignees },
		finish = function(message)
			if is_live(state) and state.draft_form == form then
				form.saving = false
				if not message then
					state.draft_form = nil
					cx:frame({ { "focus", tern.json.null } })
				else
					form.error = message
				end
				cx:render()
			end
			reconcile(root)
		end,
	})
	if not accepted then
		form.saving = false
		form.error = "That draft is already being created."
	end
end

local function submit_doc_form(state: State, cx: BlockCx)
	local form, root, executable = state.doc_form, state.root, state.executable
	if not form or form.saving or not root or not executable or not can_write(state) then
		return
	end
	local title, rel_path, labels, content, clear_content, err = records.validate_doc_form(form)
	if err or not title then
		form.error = err or "Invalid document."
		return
	end
	form.saving = true
	form.error = nil
	local op: writes.DocOp = if form.mode == "create" then {
		kind = "create",
		title = title,
		path = rel_path,
		labels = labels,
		content = content,
	} else {
		kind = "edit",
		id = form.id,
		title = title,
		expected_title = form.original_title,
		expected_archived = false,
		expected_revision = form.expected_revision,
		labels = labels,
		clear_labels = #labels == 0 and (form.original_labels or "") ~= "",
		content = content,
		clear_content = clear_content,
	}
	local accepted = writes.enqueue(root, {
		key = "doc:" .. (form.id or ("new:" .. title)),
		executable = executable,
		supports_revision = data.supports_revision(state.cli_version),
		doc_op = op,
		finish = function(message)
			if is_live(state) and state.doc_form == form then
				form.saving = false
				if not message then
					local reopen_id = form.id
					state.doc_form = nil
					cx:frame({ { "focus", tern.json.null } })
					if reopen_id and state.section_detail and state.section_detail.id == reopen_id then
						open_section_detail(state, cx, "docs", reopen_id)
					end
				else
					form.error = message
				end
				cx:render()
			end
			reconcile(root)
		end,
	})
	if not accepted then
		form.saving = false
		form.error = "That document already has a pending change."
	end
end

local function submit_decision_form(state: State, cx: BlockCx)
	local form, root, executable = state.decision_form, state.root, state.executable
	if not form or form.saving or not root or not executable or not can_write(state) then
		return
	end
	local title, ctx_text, dec_text, cons_text, alt_text, err = records.validate_decision_form(form)
	if err or not title then
		form.error = err or "Invalid decision."
		return
	end
	form.saving = true
	form.error = nil
	local op: writes.DecisionOp = if form.mode == "create" then {
		kind = "create",
		title = title,
		status = form.status,
		context = ctx_text,
		decision = dec_text,
		consequences = cons_text,
		alternatives = alt_text,
	} else {
		kind = "edit",
		id = form.id,
		title = title,
		expected_title = form.original_title,
		expected_archived = false,
		expected_revision = form.expected_revision,
		context = ctx_text,
		decision = dec_text,
		consequences = cons_text,
		alternatives = alt_text,
	}
	local accepted = writes.enqueue(root, {
		key = "decision:" .. (form.id or ("new:" .. title)),
		executable = executable,
		supports_revision = data.supports_revision(state.cli_version),
		decision_op = op,
		finish = function(message)
			if is_live(state) and state.decision_form == form then
				form.saving = false
				if not message then
					local reopen_id = form.id
					state.decision_form = nil
					cx:frame({ { "focus", tern.json.null } })
					if reopen_id and state.section_detail and state.section_detail.id == reopen_id then
						open_section_detail(state, cx, "decisions", reopen_id)
					end
				else
					form.error = message
				end
				cx:render()
			end
			reconcile(root)
		end,
	})
	if not accepted then
		form.saving = false
		form.error = "That decision already has a pending change."
	end
end

local function run_global_search(state: State, cx: BlockCx)
	local root, executable = state.root, state.executable
	if not root or not executable then
		return
	end
	local query = data.trim(state.global_search_draft.text)
	state.global_search_revision += 1
	local rev = state.global_search_revision
	if query == "" then
		state.global_search_loading = false
		state.global_search_error = nil
		state.global_search_results = {}
		cx:render()
		return
	end
	local args = { executable, "--project", ".", "search" }
	if state.global_search_type ~= "" then
		table.insert(args, "--type=" .. state.global_search_type)
	end
	table.insert(args, "--json")
	table.insert(args, "--")
	table.insert(args, query)
	state.global_search_loading = true
	state.global_search_error = nil
	cx:render()
	local ok = pcall(tern.process.run, args, { cwd = root, timeout_ms = TIMEOUT_MS }, function(result: ProcessResult)
		if not is_live(state) or state.global_search_revision ~= rev then
			return
		end
		state.global_search_loading = false
		local parsed = if not result.timed_out and result.status == 0 then data.search_results(result.stdout) else nil
		if parsed then
			state.global_search_results = parsed
			state.global_search_error = nil
		else
			state.global_search_error = if result.timed_out then "Search timed out." else unsupported("search")
		end
		cx:render()
	end)
	if not ok and state.global_search_revision == rev then
		state.global_search_loading = false
		state.global_search_error = "Could not start search."
		cx:render()
	end
end

local function submit_answer(state: State, cx: BlockCx, q_num_override: number?)
	local detail, root, executable = state.detail, state.root, state.executable
	local q_num = q_num_override or (detail and detail.answer_index)
	if not detail or not q_num or q_num < 1 or detail.answer_saving or not root or not executable or not can_write(state) then
		return
	end
	local draft = (detail.answer_drafts and detail.answer_drafts[q_num]) or (if detail.answer_index == q_num then detail.answer_draft else nil)
	local answer = if draft then data.trim(draft.text) else ""
	if answer == "" then
		detail.answer_index = q_num
		detail.answer_error = "Enter an answer."
		return
	end
	local id = detail.task.id
	detail.answer_index = q_num
	detail.answer_saving = true
	detail.answer_error = nil
	local accepted = writes.enqueue(root, {
		key = id,
		executable = executable,
		answer_op = { id = id, number = q_num, answer = answer },
		finish = function(message)
			if is_live(state) and state.detail == detail then
				detail.answer_saving = false
				if not message then
					if detail.answer_drafts then
						detail.answer_drafts[q_num] = nil
					end
					detail.answer_index = nil
					detail.answer_draft = nil
					detail.answer_error = nil
					cx:frame({ { "focus", tern.json.null } })
					open_details(state, cx, id)
				else
					detail.answer_error = message
				end
				cx:render()
			end
			reconcile(root)
		end,
	})
	if not accepted then
		detail.answer_saving = false
		detail.answer_error = "That task already has a pending change."
	end
end

local function submit_ask(state: State, cx: BlockCx)
	local detail, root, executable = state.detail, state.root, state.executable
	if not detail or detail.ask_saving or not root or not executable or not can_write(state) then
		return
	end
	local question = if detail.ask_draft then data.trim(detail.ask_draft.text) else ""
	if question == "" then
		detail.ask_error = "Enter a question."
		return
	end
	local id = detail.task.id
	detail.ask_saving = true
	detail.ask_error = nil
	local accepted = writes.enqueue(root, {
		key = id,
		executable = executable,
		edit = { id = id, question = question },
		finish = function(message)
			if is_live(state) and state.detail == detail then
				detail.ask_saving = false
				if not message then
					detail.ask_draft = nil
					detail.ask_error = nil
					if detail.answer_index == -1 then
						detail.answer_index = nil
					end
					cx:frame({ { "focus", tern.json.null } })
					open_details(state, cx, id)
				else
					detail.ask_error = message
				end
				cx:render()
			end
			reconcile(root)
		end,
	})
	if not accepted then
		detail.ask_saving = false
		detail.ask_error = "That task already has a pending change."
	end
end

local function submit_promote_answer(state: State, cx: BlockCx, q_num: number, a_num: number?)
	local detail, root, executable = state.detail, state.root, state.executable
	if not detail or not root or not executable or not can_write(state) then
		return
	end
	local id = detail.task.id
	local accepted = writes.enqueue(root, {
		key = id,
		executable = executable,
		promote_answer_op = { id = id, number = q_num, answer_number = a_num },
		finish = function(message)
			if is_live(state) and state.detail == detail then
				if message then
					state.move_error = { id = id, message = message, sticky = true }
				else
					open_details(state, cx, id)
				end
				cx:render()
			end
			reconcile(root)
		end,
	})
	if not accepted then
		state.move_error = { id = id, message = "That task already has a pending change.", sticky = true }
	end
end

local function submit_demote(state: State, cx: BlockCx)
	local detail, root, executable = state.detail, state.root, state.executable
	if not detail or not detail.data or not root or not executable or not can_write(state) then
		return
	end
	local id = detail.task.id
	local title = detail.data.title
	local expected_status = detail.confirm_status
	local accepted = writes.enqueue(root, {
		key = id,
		executable = executable,
		demote_op = { id = id, expected_title = title, expected_status = expected_status },
		finish = function(message)
			if is_live(state) then
				if message then
					state.move_error = { id = id, message = message, sticky = true }
					if state.detail == detail then
						detail.confirm_action = nil
						detail.confirm_status = nil
					end
				else
					if state.detail == detail then
						state.detail = nil
					end
				end
				cx:render()
			end
			reconcile(root)
		end,
	})
	if not accepted then
		state.move_error = { id = id, message = "That task already has a pending change.", sticky = true }
	end
end

load_settings = function(state: State, cx: BlockCx)
	local root, executable = state.root, state.executable
	if not root or not executable then return end
	state.settings_revision += 1
	local rev = state.settings_revision
	state.config_loading = true
	state.config_error = nil
	cx:render()
	local ok = pcall(tern.process.run, { executable, "--project", ".", "config", "list" }, { cwd = root, timeout_ms = TIMEOUT_MS }, function(result: ProcessResult)
		if not is_live(state) or state.settings_revision ~= rev then return end
		state.config_loading = false
		if not result.timed_out and result.status == 0 then
			state.config_entries = data.parse_config(result.stdout)
			state.config_error = nil
		else
			state.config_error = if result.timed_out then "Loading config timed out." else "Could not load project configuration."
		end
		cx:render()
	end)
	if not ok and state.settings_revision == rev then
		state.config_loading = false
		state.config_error = "Could not start backlog config list."
		cx:render()
	end
	pcall(tern.process.run, { executable, "--project", ".", "workspace", "list", "--json" }, { cwd = root, timeout_ms = TIMEOUT_MS }, function(result: ProcessResult)
		if not is_live(state) or state.settings_revision ~= rev then return end
		if not result.timed_out and result.status == 0 then
			local projects = data.workspace_projects(result.stdout)
			if projects then state.workspace_projects = merge_workspace_projects(state.workspace_projects, projects, root) end
		end
		cx:render()
	end)
end

local function run_doctor(state: State, cx: BlockCx, fix: boolean)
	local root, executable = state.root, state.executable
	if not root or not executable or state.doctor_loading then return end
	if fix and not can_write(state) then return end
	state.doctor_loading = true
	state.doctor_fix_confirm = false
	cx:render()
	if fix then
		state.doctor_output = nil
		state.doctor_ok = nil
		local accepted = writes.enqueue(root, {
			key = "doctor:fix",
			executable = executable,
			doctor_fix = {
				on_output = function(ok, text)
					if not is_live(state) then return end
					state.doctor_ok = ok
					state.doctor_output = text
				end,
			},
			finish = function(message)
				if is_live(state) then
					state.doctor_loading = false
					if message and not state.doctor_output then
						state.doctor_ok = false
						state.doctor_output = message
					end
					cx:render()
				end
				reconcile(root)
			end,
		})
		if not accepted then
			state.doctor_loading = false
			state.doctor_ok = false
			state.doctor_output = "A health repair is already queued."
			cx:render()
		end
		return
	end
	local ok = pcall(tern.process.run, { executable, "--project", ".", "doctor" }, { cwd = root, timeout_ms = TIMEOUT_MS }, function(result: ProcessResult)
		if not is_live(state) then return end
		state.doctor_loading = false
		local out = data.trim(result.stdout)
		local err = data.trim(result.stderr)
		local combined = if out ~= "" and err ~= "" then out .. "\n" .. err elseif out ~= "" then out else err
		state.doctor_ok = not result.timed_out and result.status == 0
		state.doctor_output = if result.timed_out then "Health check timed out."
			elseif combined ~= "" then combined
			else (if state.doctor_ok then "No issues found." else "Health check reported issues.")
		cx:render()
	end)
	if not ok then
		state.doctor_loading = false
		state.doctor_ok = false
		state.doctor_output = "Could not start backlog doctor."
		cx:render()
	end
end

local function submit_archive_all_done(state: State, cx: BlockCx)
	local root, executable, confirm = state.root, state.executable, state.archive_done_confirm
	state.archive_done_confirm = nil
	if not root or not executable or not confirm or not can_write(state) or #confirm.tasks == 0 then
		return
	end
	local remaining = 0
	local errors: { string } = {}
	local function report_errors()
		if #errors > 0 and is_live(state) then
			local summary = if #errors == 1 then errors[1] else tostring(#errors) .. " issue(s): " .. table.concat(errors, "; ")
			state.move_error = { id = "archive-done", message = summary, sticky = true }
		end
	end
	for _, entry in confirm.tasks do
		local accepted = writes.enqueue(root, {
			key = entry.id,
			executable = executable,
			archive = { id = entry.id, title = entry.title, delete = false, expected_status = confirm.status },
			finish = function(message, _, _, partial_save)
				remaining -= 1
				if not message or partial_save then
					notify_task_removed(root, entry.id, message, partial_save)
				elseif message then
					table.insert(errors, entry.id .. ": " .. message)
				end
				if remaining <= 0 then
					report_errors()
					render_checkout(root)
					reconcile(root)
				end
			end,
		})
		if accepted then
			remaining += 1
		else
			table.insert(errors, entry.id .. ": already has a pending change")
		end
	end
	if remaining > 0 then
		render_checkout(root)
	elseif #errors > 0 then
		report_errors()
		render_checkout(root)
	end
end

local function submit_config_edit(state: State, cx: BlockCx)
	local cd = state.config_draft
	if not cd or not can_write(state) then
		return
	end
	local normalized, err = data.validate_config_value(cd.key, cd.draft.text, state.all_statuses)
	if err or normalized == nil then
		state.config_save_error = err or "Invalid configuration value."
		return
	end
	state.config_save_error = nil
	state.config_draft = nil
	state.config_confirm = { key = cd.key, value = normalized }
	cx:frame({ { "focus", tern.json.null } })
end

local function submit_config_set(state: State, cx: BlockCx)
	local root, executable, confirm = state.root, state.executable, state.config_confirm
	if not root or not executable or not confirm or state.config_saving or not can_write(state) then
		return
	end
	state.config_saving = true
	state.config_save_error = nil
	local accepted = writes.enqueue(root, {
		key = "config:" .. confirm.key,
		executable = executable,
		config_op = { config_key = confirm.key, value = confirm.value },
		finish = function(message)
			if is_live(state) then
				state.config_saving = false
				if message then
					state.config_save_error = message
				else
					state.config_confirm = nil
					state.config_draft = nil
					state.config_save_error = nil
					load_settings(state, cx)
				end
				cx:render()
			end
			reconcile(root)
		end,
	})
	if not accepted then
		state.config_saving = false
		state.config_save_error = "That setting already has a pending change."
	end
end

local function clear_transient_confirms(state: State)
	state.archive_done_confirm = nil
	state.doctor_fix_confirm = false
	state.config_confirm = nil
	state.config_draft = nil
	state.config_save_error = nil
	state.shortcuts_open = false
	if state.section_detail then
		state.section_detail.supersede_open = false
		state.section_detail.supersede_focused = false
		state.section_detail.supersede_error = nil
	end
end

local function switch_project(state: State, cx: BlockCx, target_path: string)
	local executable = state.executable
	if not executable or not paths.is_absolute(target_path) then
		return
	end
	if state.root and paths.same_path(target_path, state.root) then
		clear_transient_confirms(state)
		state.mode = "tasks"
		return
	end
	local timer = state.poll_timer
	state.poll_timer = nil
	if timer then
		timer:cancel()
	end
	local old_root = state.root
	if old_root and boards[old_root] then
		boards[old_root][state] = nil
		if next(boards[old_root]) == nil then
			boards[old_root] = nil
		end
	end
	clear_transient_confirms(state)
	state.scope_revision += 1
	state.section_revision += 1
	state.settings_revision += 1
	state.global_search_revision += 1
	state.root = nil
	state.directory = target_path
	state.name = nil
	state.mode = "tasks"
	state.list_scope = "active"
	state.section_scope = "active"
	state.columns = {}
	state.locations = {}
	state.all_statuses = {}
	state.all_tasks = {}
	state.count = 0
	state.updated = nil
	state.snapshot_digest = nil
	state.stats = nil
	state.column = 1
	state.selected = nil
	state.filtered_count = 0
	state.detail = nil
	state.form = nil
	state.milestone_form = nil
	state.draft_form = nil
	state.doc_form = nil
	state.decision_form = nil
	state.picker = nil
	state.section_detail = nil
	state.record_confirm = nil
	state.milestone_confirm = nil
	state.milestone_error = nil
	state.milestone_load_error = nil
	state.milestones = {}
	state.archived_milestones = {}
	state.milestone_labels = {}
	state.milestone_collapsed = {}
	state.milestone_show_all = {}
	state.drafts = nil
	state.archived_drafts = nil
	state.docs = nil
	state.archived_docs = nil
	state.decisions = nil
	state.archived_decisions = nil
	state.completed_tasks = nil
	state.archived_tasks = nil
	state.completed_lookup_failed = nil
	state.archived_lookup_failed = nil
	state.scope_loading = false
	state.scope_error = nil
	state.section_loading = false
	state.section_error = nil
	state.config_entries = nil
	state.config_loading = false
	state.config_error = nil
	state.config_saving = false
	state.doctor_output = nil
	state.doctor_ok = nil
	state.doctor_loading = false
	state.global_search_draft = { text = "", cursor = 0 }
	state.global_search_focused = false
	state.global_search_results = nil
	state.global_search_loading = false
	state.global_search_error = nil
	state.search_draft = { text = "", cursor = 0 }
	state.search_focused = false
	state.filters = filters.empty()
	state.filter_options = filters.build_options({}, {})
	state.filters_open = false
	state.filter_select_open = {}
	state.filter_select_active = {}
	state.list_collapsed = {}
	state.calendar_expanded_days = {}
	state.workflow_expanded = {}
	state.move_error = nil
	state.error = nil
	state.loading = true
	state.refreshing = false
	state.polling = false
	cx:render()
	load(state, cx, target_path, executable, nil)
end

local function switch_section_mode(state: State, cx: BlockCx, target: "drafts" | "docs" | "decisions")
	cancel_scope_load(state)
	clear_transient_confirms(state)
	state.mode = target
	state.detail = nil
	state.section_detail = nil
	state.record_confirm = nil
	state.milestone_confirm = nil
	state.milestone_error = nil
	state.section_error = nil
	state.picker = nil
	state.search_focused = false
	state.global_search_focused = false
	state.section_scope = "active"
	load_section(state, cx, target, "active")
end

local function start_move(state: State)
	if state.mode ~= "tasks" or (state.tasks_view == "list" and state.list_scope ~= "active") then
		return
	end
	if state.detail and state.detail.task.archived == true then
		return
	end
	local id = state.detail and state.detail.task.id or state.selected
	local location = id and state.locations[id]
	if not id or not location or not can_write(state) or writes.pending(state.root, id) or state.columns[location.column].unknown then
		return
	end
	local candidates = {}
	for index, column in state.columns do
		if not column.unknown and index ~= location.column then
			table.insert(candidates, column.label)
		end
	end
	if #candidates > 0 then
		state.detail = nil
		state.picker = { task = id, destinations = candidates, index = 1 }
	end
end

local view_deps: views.Deps = {
	can_write = function(state)
		return can_write(state)
	end,
	status_options = function(state, include_default, current)
		return status_options(state, include_default, current)
	end,
}

local function item_id(item: string): string?
	local token = string.match(item, "%.task%-([%w_%-]+)$")
	return if token then string.gsub(token, "_", ".") else nil
end

local board: BlockDef<State> = {
	font = "sans",
	features = { "edit" },
	init = function(cx, args, saved)
		local previous = running[cx.pane]
		if previous then
			retire(previous)
		end
		local state: State = {
			pane = cx.pane,
			closed = false,
			loading = false,
			refreshing = false,
			polling = false,
			columns = {},
			locations = {},
			all_statuses = {},
			all_tasks = {},
			mode = "tasks",
			stats_days = "",
			board_lanes = false,
			archive_done_confirm = nil,
			config_loading = false,
			config_saving = false,
			settings_revision = 0,
			doctor_loading = false,
			doctor_fix_confirm = false,
			global_search_draft = { text = "", cursor = 0 },
			global_search_focused = false,
			global_search_type = "",
			global_search_loading = false,
			global_search_revision = 0,
			tasks_view = "board",
			calendar_year = (os.date("*t") :: any).year,
			calendar_month = (os.date("*t") :: any).month,
			calendar_scale = "month",
			calendar_anchor_date = os.date("%Y-%m-%d") :: string,
			calendar_last_today = os.date("%Y-%m-%d") :: string,
			calendar_field = "due",
			calendar_expanded_days = {},
			calendar_undated_open = false,
			shortcuts_open = false,
			list_scope = "active",
			scope_loading = false,
			scope_revision = 0,
			list_collapsed = {},
			section_scope = "active",
			section_loading = false,
			section_revision = 0,
			decision_status_filter = "",
			milestones = {},
			archived_milestones = {},
			milestone_labels = {},
			milestone_show_archived = false,
			milestone_collapsed = {},
			milestone_show_all = {},
			filters = filters.empty(),
			filter_options = filters.build_options({}, {}),
			filters_open = false,
			filter_select_open = {},
			filter_select_active = {},
			search_draft = { text = "", cursor = 0 },
			search_focused = false,
			filtered_count = 0,
			column = 1,
			count = 0,
			workflow_expanded = {},
			detail_refresh_id = nil,
			read_revision = 0,
		}
		running[cx.pane] = state
		local saved_root = if type(saved) == "string" and absolute(saved) then saved else nil
		local directory = saved_root or args[1]
		if not directory or not absolute(directory) then
			state.error = "Project directory unavailable. Open Backlog Board from a terminal in the checkout."
			return state
		end
		state.directory = directory

		local configured = tern.getenv("BACKLOG_BOARD_EXECUTABLE")
		local executable = resolve_executable()
		if not executable then
			if configured and configured ~= "" then
				local reason = if not absolute(configured) then "must be an absolute path" else "file not found"
				state.error = "BACKLOG_BOARD_EXECUTABLE (" .. configured .. ") " .. reason .. ". " .. CLI_SETUP
				return state
			end
			if paths.is_windows() then
				state.loading = true
				discover_windows_executable(state, cx, directory, saved_root)
				return state
			end
			state.error = "Backlog.md executable not found. " .. CLI_SETUP
			return state
		end
		state.executable = executable
		state.loading = true
		load(state, cx, directory, executable, saved_root)
		return state
	end,
	save = function(state)
		return state.root
	end,
	unmount = function(state)
		retire(state)
	end,
	view = function(state, cx)
		if state.form then
			return { main = views.form_view(state, view_deps, state.form) }
		elseif state.milestone_form then
			return { main = views.milestone_form_view(state, view_deps, state.milestone_form) }
		elseif state.draft_form then
			return { main = sections_view.draft_form_view(state, view_deps, state.draft_form) }
		elseif state.doc_form then
			return { main = sections_view.doc_form_view(state, view_deps, state.doc_form) }
		elseif state.decision_form then
			return { main = sections_view.decision_form_view(state, view_deps, state.decision_form) }
		elseif state.picker then
			return { main = views.picker_view(state.picker) }
		elseif state.section_detail then
			return {
				main = sections_view.section_detail_view(state, view_deps, state.section_detail),
				layer = if state.shortcuts_open then ui.col({ views.shortcuts_modal() }) else nil,
			}
		end
		local detail = state.detail
		local drawer = detail and views.uses_detail_panel(state, cx)
		local main = if detail and not drawer then views.details_view(state, view_deps, detail, false)
			elseif state.mode == "overview" then views.with_sidebar(state, view_deps, sections_view.overview_view(state, view_deps))
			elseif state.mode == "search" then views.with_sidebar(state, view_deps, sections_view.search_view(state, view_deps))
			elseif state.mode == "settings" then views.with_sidebar(state, view_deps, sections_view.settings_view(state, view_deps))
			elseif state.mode == "milestones" then views.with_sidebar(state, view_deps, views.milestones_view(state, view_deps, detail))
			elseif state.mode == "drafts" then views.with_sidebar(state, view_deps, sections_view.drafts_view(state, view_deps))
			elseif state.mode == "docs" then views.with_sidebar(state, view_deps, sections_view.docs_view(state, view_deps))
			elseif state.mode == "decisions" then views.with_sidebar(state, view_deps, sections_view.decisions_view(state, view_deps))
			else views.with_sidebar(state, view_deps, views.board_view(state, view_deps, cx, detail))
		return {
			main = main,
			layer = if state.shortcuts_open
				then ui.col({ views.shortcuts_modal() })
				elseif detail and drawer
				then ui.col({ views.details_view(state, view_deps, detail, true) })
				else nil,
		}
	end,
	key = function(state, key, cx)
		if state.config_draft and state.mode == "settings" then
			if state.config_saving then return false end
			if key.name == "escape" then
				state.config_draft = nil
				state.config_save_error = nil
				cx:frame({ { "focus", tern.json.null } })
			elseif key.name == "enter" then
				submit_config_edit(state, cx)
			else
				return input.key(state.config_draft.draft, key, false)
			end
			return true
		end
		if state.section_detail and state.section_detail.supersede_open and state.section_detail.supersede_focused and state.section_detail.supersede_draft then
			local sd = state.section_detail
			if key.name == "escape" then
				sd.supersede_open = false
				sd.supersede_focused = false
				sd.supersede_error = nil
				cx:frame({ { "focus", tern.json.null } })
			elseif key.name == "enter" then
				submit_supersede_new(state, cx)
			else
				return input.key(sd.supersede_draft :: input.Draft, key, false)
			end
			return true
		end
		if state.draft_form then
			local df = state.draft_form
			if df.saving then return false end
			if key.name == "escape" then
				state.draft_form = nil
				cx:frame({ { "focus", tern.json.null } })
			elseif key.name == "enter" and ((key.ctrl or key.meta) or df.focused ~= "description") then
				submit_draft_form(state, cx)
			else
				local draft = if df.focused == "title" then df.title
					elseif df.focused == "description" then df.description
					elseif df.focused == "labels" then df.labels
					else df.assignees
				return input.key(draft, key, df.focused == "description")
			end
			return true
		end
		if state.doc_form then
			local df = state.doc_form
			if df.saving then return false end
			if key.name == "escape" then
				state.doc_form = nil
				cx:frame({ { "focus", tern.json.null } })
			elseif key.name == "enter" and ((key.ctrl or key.meta) or df.focused ~= "content") then
				submit_doc_form(state, cx)
			else
				local draft = if df.focused == "title" then df.title
					elseif df.focused == "path" then df.path
					elseif df.focused == "labels" then df.labels
					else df.content
				return input.key(draft, key, df.focused == "content")
			end
			return true
		end
		if state.decision_form then
			local df = state.decision_form
			if df.saving then return false end
			if key.name == "escape" then
				state.decision_form = nil
				cx:frame({ { "focus", tern.json.null } })
			elseif key.name == "enter" and ((key.ctrl or key.meta) or df.focused == "title") then
				submit_decision_form(state, cx)
			else
				local draft = if df.focused == "title" then df.title
					elseif df.focused == "context" then df.context
					elseif df.focused == "decision" then df.decision
					elseif df.focused == "consequences" then df.consequences
					else df.alternatives
				return input.key(draft, key, df.focused ~= "title")
			end
			return true
		end
		local m_form = state.milestone_form
		if m_form then
			if m_form.saving then
				return false
			elseif m_form.date_picker then
				if key.name == "escape" then
					m_form.date_picker = nil
				end
				return true
			elseif key.name == "escape" then
				state.milestone_form = nil
				cx:frame({ { "focus", tern.json.null } })
			elseif key.name == "enter" and ((key.ctrl or key.meta) or (m_form.focused ~= "" and m_form.focused ~= "description")) then
				submit_milestone_form(state, cx)
			elseif m_form.focused == "" then
				return false
			else
				local draft = if m_form.focused == "title" then m_form.title
					elseif m_form.focused == "description" then m_form.description
					elseif m_form.focused == "link_projects" then m_form.link_projects
					else m_form.due_date
				return input.key(draft, key, m_form.focused == "description")
			end
			return true
		end
		local form = state.form
		if form then
			if form.phase == "writing" then
				return false
			elseif select_key(form, key) then
				if key.name == "enter" or key.name == "space" then
					form.takeover_revision = nil
				end
				return true
			elseif suggest_key(state, form, key) then
				return true
			elseif form.date_picker then
				if key.name == "escape" then
					form.date_picker = nil
				end
				return true
			elseif key.name == "escape" then
				cancel_form(state, cx)
			elseif key.name == "enter" and (key.ctrl or key.meta) then
				if form.takeover_revision then
					form.error = "Review the assignment change and click Confirm assignment change to save."
				else
					submit_form(state, cx)
				end
			else
				local item_key = string.match(form.focused, "^item:(.+)$")
				local item_draft = item_key and form.item_inputs[item_key]
				local field = form.fields[form.focused]
				local select_options = select_options_for(form, form.focused)
				if select_options and (key.name == "enter" or key.name == "space") then
					local current = if form.focused == "status" then (form.status or "") else field_text(form, form.focused)
					form.select_open[form.focused] = true
					form.select_active[form.focused] = initial_choice(select_options, current)
				elseif item_draft and key.name == "enter" then
					form.takeover_revision = nil
					add_list_item(form, item_key :: string)
					cx:frame({ { "focus", list_field_id(item_key :: string) } })
				elseif item_draft then
					if key.text ~= nil or key.name == "backspace" or key.name == "delete" then
						form.takeover_revision = nil
					end
					return input.key(item_draft, key, false)
				elseif field and key.name == "enter" and not field_multiline(form, form.focused) then
					if form.takeover_revision then
						form.error = "Review the assignment change and click Confirm assignment change to save."
					else
						submit_form(state, cx)
					end
				elseif field then
					local changed = key.text ~= nil or key.name == "backspace" or key.name == "delete" or key.name == "paste"
						or (key.name == "enter" and field_multiline(form, form.focused))
					if changed then
						form.takeover_revision = nil
					end
					local handled = input.key(field, key, field_multiline(form, form.focused))
					if handled and changed and forms.is_suggest_field(form.focused) then
						form.suggest_field = form.focused
						form.suggest_index = 1
						form.suggest_browse = false
					elseif handled and forms.is_suggest_field(form.focused) and form.suggest_field == form.focused then
						form.suggest_index = 1
						form.suggest_browse = false
					end
					return handled
				else
					return false
				end
			end
			return true
		end
		if state.shortcuts_open then
			if key.name == "escape" or key.name == "?" or key.text == "?" or (key.name == "/" and key.shift) then
				state.shortcuts_open = false
				cx:frame({ { "focus", tern.json.null } })
			end
			return true
		end
		if key.name == "k" and (key.meta or key.ctrl) and not state.form and not state.milestone_form and not state.draft_form and not state.doc_form and not state.decision_form then
			cancel_scope_load(state)
			clear_transient_confirms(state)
			state.section_revision += 1
			state.section_loading = false
			state.mode = "search"
			state.detail = nil
			state.section_detail = nil
			state.record_confirm = nil
			state.section_error = nil
			state.picker = nil
			state.search_focused = false
			state.global_search_focused = true
			cx:render()
			cx:frame({ { "focus", "main.workspace.body.global-search-bar.right.search-wrap.global-search" } })
			return true
		end
		if key.ctrl or key.alt or key.meta then
			return false
		end
		if state.detail and state.detail.ask_draft and state.detail.answer_index == -1 and not state.picker then
			local detail = state.detail
			if detail.ask_saving then return false end
			if key.name == "escape" then
				detail.answer_index = nil
				cx:frame({ { "focus", tern.json.null } })
			elseif key.name == "enter" then
				submit_ask(state, cx)
			else
				return input.key(detail.ask_draft :: input.Draft, key, false)
			end
			return true
		end
		if state.detail and state.detail.answer_index and state.detail.answer_index > 0 and not state.picker then
			local detail = state.detail
			if detail.answer_saving then return false end
			local q_num = detail.answer_index
			local draft = (detail.answer_drafts and detail.answer_drafts[q_num]) or detail.answer_draft
			if not draft then return false end
			if key.name == "escape" then
				detail.answer_index = nil
				detail.answer_draft = nil
				detail.answer_error = nil
				cx:frame({ { "focus", tern.json.null } })
			elseif key.name == "enter" then
				submit_answer(state, cx, q_num)
			else
				return input.key(draft, key, false)
			end
			return true
		end
		if state.global_search_focused and state.mode == "search" and not state.detail and not state.section_detail then
			if key.name == "escape" then
				state.global_search_focused = false
				cx:frame({ { "focus", tern.json.null } })
				return true
			elseif key.name == "enter" then
				run_global_search(state, cx)
				return true
			end
			local handled = input.key(state.global_search_draft, key, false)
			if handled then
				run_global_search(state, cx)
			end
			return handled
		end
		if state.search_focused and not state.form and not state.picker then
			if key.name == "escape" then
				state.search_focused = false
				cx:frame({ { "focus", tern.json.null } })
				return true
			elseif key.name == "enter" then
				state.search_focused = false
				cx:frame({ { "focus", tern.json.null } })
				return true
			end
			local handled = input.key(state.search_draft, key, false)
			if handled then
				state.filters.query = state.search_draft.text
				rebuild_columns(state)
			end
			return handled
		end
		if key.name == "paste" then
			return false
		end
		local picker = state.picker
		if picker then
			if key.name == "escape" then
				state.picker = nil
			elseif key.name == "up" or key.name == "down" then
				local offset = if key.name == "up" then -1 else 1
				picker.index = math.clamp(picker.index + offset, 1, #picker.destinations)
			elseif key.name == "enter" then
				state.picker = nil
				submit_move(state, picker.task, picker.destinations[picker.index])
			else
				return false
			end
			return true
		end
		if (key.name == "?" or key.text == "?" or (key.name == "/" and key.shift)) and not state.picker then
			state.shortcuts_open = not state.shortcuts_open
			if state.shortcuts_open then
				state.search_focused = false
				state.global_search_focused = false
			end
			cx:frame({ { "focus", tern.json.null } })
			return true
		end
		if key.name == "/" and not state.detail and not state.section_detail then
			if state.mode == "search" then
				state.global_search_focused = true
				cx:frame({ { "focus", "main.workspace.body.global-search-bar.right.search-wrap.global-search" } })
			elseif (state.mode == "tasks" or state.mode == "milestones") and state.updated then
				state.search_focused = true
				cx:frame({ { "focus", "main.workspace.body.filter-bar.right.search-wrap.search" } })
			else
				cancel_scope_load(state)
				clear_transient_confirms(state)
				state.section_revision += 1
				state.section_loading = false
				state.mode = "search"
				state.picker = nil
				state.search_focused = false
				state.global_search_focused = true
				cx:render()
				cx:frame({ { "focus", "main.workspace.body.global-search-bar.right.search-wrap.global-search" } })
			end
			return true
		elseif key.name == "n" and not state.section_detail then
			if state.mode == "milestones" then
				start_milestone_create(state, cx)
			elseif state.mode == "drafts" then
				if can_write(state) then
					state.draft_form = records.new_draft_form()
					cx:render()
					cx:frame({ { "focus", "main.draft-form-fields.field-title.title" } })
				end
			elseif state.mode == "docs" then
				if can_write(state) then
					state.doc_form = records.new_doc_form("create")
					cx:render()
					cx:frame({ { "focus", "main.doc-form-fields.field-title.title" } })
				end
			elseif state.mode == "decisions" then
				if can_write(state) then
					state.decision_form = records.new_decision_form("create")
					cx:render()
					cx:frame({ { "focus", "main.decision-form-fields.field-title.title" } })
				end
			elseif state.mode == "overview" or state.mode == "search" or state.mode == "settings" then
				-- No create shortcut in Overview, Search, or Settings.
			else
				start_create(state, cx)
			end
			return true
		elseif key.name == "escape" and state.record_confirm then
			state.record_confirm = nil
			return true
		elseif key.name == "escape" and state.section_detail then
			state.section_detail = nil
			return true
		elseif key.name == "r" and state.section_detail then
			open_section_detail(state, cx, state.section_detail.section, state.section_detail.id)
			return true
		elseif key.name == "e" and state.section_detail and can_write(state) then
			local sd = state.section_detail
			if sd.section == "docs" and sd.doc and not sd.doc.archived then
				state.doc_form = records.new_doc_form("edit", sd.doc)
				cx:render()
				cx:frame({ { "focus", "main.doc-form-fields.field-title.title" } })
				return true
			elseif sd.section == "decisions" and sd.decision and not sd.decision.archived then
				state.decision_form = records.new_decision_form("edit", sd.decision)
				cx:render()
				cx:frame({ { "focus", "main.decision-form-fields.field-title.title" } })
				return true
			end
		elseif key.name == "m" and state.mode == "tasks" and state.tasks_view == "board" and not state.board_lanes then
			start_move(state)
			return true
		elseif key.name == "escape" and state.archive_done_confirm then
			state.archive_done_confirm = nil
			return true
		elseif key.name == "escape" and state.doctor_fix_confirm then
			state.doctor_fix_confirm = false
			return true
		elseif key.name == "escape" and state.config_confirm then
			state.config_confirm = nil
			return true
		elseif key.name == "escape" and state.milestone_confirm then
			state.milestone_confirm = nil
			return true
		end
		local detail = state.detail
		if detail then
			if key.name == "escape" then
				if detail.confirm_action then
					detail.confirm_action = nil
					detail.confirm_status = nil
					detail.confirm_completed = nil
				else
					state.detail = nil
				end
			elseif key.name == "r" then
				open_details(state, cx, detail.task.id)
			elseif key.name == "e" and detail.data and detail.data.archived ~= true and detail.task.archived ~= true then
				start_edit(state, cx)
			else
				return false
			end
			return true
		end

		local column = state.columns[state.column]
		if key.name == "r" then
			refresh(state, cx)
			return true
		elseif state.mode ~= "tasks" or state.tasks_view ~= "board" or state.board_lanes or not column then
			return false
		elseif key.name == "left" or key.name == "right" then
			local offset = if key.name == "left" then -1 else 1
			local target = math.clamp(state.column + offset, 1, #state.columns)
			if target ~= state.column then
				select_row(state, target, 1)
			end
		elseif key.name == "up" or key.name == "down" then
			local selected = state.selected and state.locations[state.selected]
			if selected then
				local offset = if key.name == "up" then -1 else 1
				local target_row = math.clamp(selected.row + offset, 1, #column.tasks)
				if key.shift then
					if target_row ~= selected.row and not column.unknown then
						local anchor = column.tasks[target_row]
						if anchor then
							local placement: "before" | "after" = if target_row < selected.row then "before" else "after"
							submit_reorder(state, state.selected :: string, column.label, anchor.id, placement)
						end
					end
				else
					select_row(state, state.column, target_row)
				end
			end
		elseif key.name == "enter" and state.selected then
			open_details(state, cx, state.selected)
		else
			return false
		end
		return true
	end,
	event = function(state, ev, cx)
		if state.draft_form then
			local df = state.draft_form
			local field_key = if type(ev.id) == "string" then string.match(ev.id, "%.field%-([%w_]+)%.") else nil
			local draft = if field_key == "title" then df.title
				elseif field_key == "description" then df.description
				elseif field_key == "labels" then df.labels
				elseif field_key == "assignees" then df.assignees
				else nil
			if ev.ev == "edit" and draft and not df.saving then
				df.focused = field_key :: any
				input.edit(draft, ev, field_key == "description")
				df.error = nil
			elseif ev.ev == "focus" and draft then
				df.focused = field_key :: any
				cx:frame({ { "focus", ev.id } })
			elseif ev.ev == "action" then
				if ev.act == "submit-draft-form" then submit_draft_form(state, cx)
				elseif ev.act == "cancel-draft-form" and not df.saving then state.draft_form = nil; cx:frame({ { "focus", tern.json.null } })
				elseif ev.act == "dismiss-draft-form-error" then df.error = nil
				end
			end
			return
		end
		if state.doc_form then
			local df = state.doc_form
			local field_key = if type(ev.id) == "string" then string.match(ev.id, "%.field%-([%w_]+)%.") else nil
			local draft = if field_key == "title" then df.title
				elseif field_key == "path" then df.path
				elseif field_key == "labels" then df.labels
				elseif field_key == "content" then df.content
				else nil
			if ev.ev == "edit" and draft and not df.saving then
				df.focused = field_key :: any
				input.edit(draft, ev, field_key == "content")
				df.error = nil
			elseif ev.ev == "focus" and draft then
				df.focused = field_key :: any
				cx:frame({ { "focus", ev.id } })
			elseif ev.ev == "action" then
				if ev.act == "submit-doc-form" then submit_doc_form(state, cx)
				elseif ev.act == "cancel-doc-form" and not df.saving then state.doc_form = nil; cx:frame({ { "focus", tern.json.null } })
				elseif ev.act == "dismiss-doc-form-error" then df.error = nil
				end
			end
			return
		end
		if state.decision_form then
			local df = state.decision_form
			local field_key = if type(ev.id) == "string" then string.match(ev.id, "%.field%-([%w_]+)%.") else nil
			local draft = if field_key == "title" then df.title
				elseif field_key == "context" then df.context
				elseif field_key == "decision" then df.decision
				elseif field_key == "consequences" then df.consequences
				elseif field_key == "alternatives" then df.alternatives
				else nil
			if ev.ev == "edit" and draft and not df.saving then
				df.focused = field_key :: any
				input.edit(draft, ev, field_key ~= "title")
				df.error = nil
			elseif ev.ev == "focus" and draft then
				df.focused = field_key :: any
				cx:frame({ { "focus", ev.id } })
			elseif ev.ev == "action" then
				if ev.act == "submit-decision-form" then submit_decision_form(state, cx)
				elseif ev.act == "cancel-decision-form" and not df.saving then state.decision_form = nil; cx:frame({ { "focus", tern.json.null } })
				elseif ev.act == "dismiss-decision-form-error" then df.error = nil
				end
			end
			return
		end
		if state.milestone_form then
			local m_form = state.milestone_form
			local field_key = if type(ev.id) == "string" then string.match(ev.id, "%.field%-([%w_]+)%.") else nil
			local draft = if field_key == "title" then m_form.title
				elseif field_key == "description" then m_form.description
				elseif field_key == "due_date" then m_form.due_date
				elseif field_key == "link_projects" then m_form.link_projects
				else nil
			if ev.ev == "edit" and draft and not m_form.saving then
				m_form.focused = field_key :: any
				m_form.date_picker = nil
				input.edit(draft, ev, field_key == "description")
				m_form.error = nil
			elseif ev.ev == "focus" and draft then
				m_form.focused = field_key :: any
				m_form.date_picker = nil
				cx:frame({ { "focus", ev.id } })
			elseif ev.ev == "action" then
				if ev.act == "submit-milestone-form" then
					submit_milestone_form(state, cx)
				elseif ev.act == "cancel-milestone-form" and not m_form.saving then
					state.milestone_form = nil
					cx:frame({ { "focus", tern.json.null } })
				elseif ev.act == "dismiss-milestone-form-error" then
					m_form.error = nil
				elseif ev.act == "dismiss-suggest" then
					m_form.date_picker = nil
					m_form.focused = ""
					cx:frame({ { "focus", tern.json.null } })
				elseif type(ev.act) == "string" and not m_form.saving then
					local handled, next_dp = handle_dp_action(ev.act, "dp-ms", m_form.date_picker, m_form.due_date)
					if handled then
						m_form.date_picker = next_dp
						m_form.error = nil
						if next_dp then
							m_form.focused = ""
							cx:frame({ { "focus", tern.json.null } })
						end
					end
				end
			end
			return
		end
		if state.form then
			local form = state.form
			local field_key = if type(ev.id) == "string" then string.match(ev.id, "%.field%-([^.]+)%.") else nil
			local list_key = if type(ev.id) == "string" then string.match(ev.id, "%.list%-([^.]+)%.entry%-row%.entry$") else nil
			local list_draft = list_key and form.item_inputs[list_key]
			local field = field_key and form.fields[field_key]
			if ev.ev == "edit" and list_draft and form.phase ~= "writing" then
				form.takeover_revision = nil
				form.focused = "item:" .. (list_key :: string)
				form.date_picker = nil
				input.edit(list_draft, ev, false)
				form.error = nil
			elseif ev.ev == "focus" and list_draft then
				form.focused = "item:" .. (list_key :: string)
				form.focused_id = if type(ev.id) == "string" then ev.id else nil
				form.suggest_field = nil
				form.suggest_index = 1
				form.date_picker = nil
				cx:frame({ { "focus", ev.id } })
			elseif ev.ev == "edit" and field and form.phase ~= "writing" then
				local text_changed = ev.from ~= ev.to or ev.text ~= ""
				if text_changed then
					form.takeover_revision = nil
				end
				form.focused = field_key :: string
				form.date_picker = nil
				input.edit(field, ev, field_multiline(form, field_key :: string))
				if forms.is_suggest_field(field_key :: string) then
					local was_closed = form.suggest_field ~= field_key
					form.suggest_field = field_key :: string
					if text_changed then
						form.suggest_index = 1
						form.suggest_browse = false
					elseif was_closed then
						form.suggest_index = 1
						form.suggest_browse = true
					end
				end
				form.error = nil
			elseif ev.ev == "focus" and (field or field_key == "status") then
				form.focused = field_key :: string
				form.focused_id = if type(ev.id) == "string" then ev.id else nil
				form.date_picker = nil
				if forms.is_suggest_field(field_key :: string) then
					form.suggest_field = field_key :: string
					form.suggest_index = 1
					form.suggest_browse = true
				else
					form.suggest_field = nil
					form.suggest_index = 1
					form.suggest_browse = false
				end
				cx:frame({ { "focus", ev.id } })
			elseif ev.ev == "change" and field_key and type(ev.value) == "string" and form.phase ~= "writing" then
				form.takeover_revision = nil
				form.date_picker = nil
				local options = select_options_for(form, field_key :: string)
				if options then
					if field_key == "status" then
						form.status = ev.value
					elseif field then
						field.text = ev.value
						field.cursor = input.length(ev.value)
						field.anchor = nil
					end
					form.select_active[field_key :: string] = ev.value
					form.select_open[field_key :: string] = false
					form.error = nil
				end
			elseif ev.ev == "toggle" and field_key and form.phase ~= "writing" then
				local options = select_options_for(form, field_key :: string)
				if options then
					form.select_open[field_key :: string] = ev.open == true
					if ev.open == true then
						form.suggest_field = nil
						form.suggest_index = 1
						form.date_picker = nil
					end
					local current = if field_key == "status" then (form.status or "") else if field then field.text else ""
					form.select_active[field_key :: string] = initial_choice(options, current)
				end
			elseif ev.ev == "action" then
				if ev.act == "submit-form" then
					submit_form(state, cx)
				elseif ev.act == "use-saved-conflict-values" and form.phase ~= "writing" and next(form.conflicts) ~= nil then
					use_saved_conflict_values(form)
				elseif ev.act == "acknowledge-write-outcome" and not form.draft_checking
					and not awaiting_task_details(form) and can_write(state)
				then
					form.write_outcome_uncertain = nil
					form.draft_matches = nil
					form.draft_check_error = nil
					form.error = nil
				elseif ev.act == "clear-comment-draft" and form.write_outcome_uncertain and not awaiting_task_details(form) then
					replace_form_value(form, "comment", "")
				elseif ev.act == "ask-question" then
					submit_question(state, cx)
				elseif ev.act == "clear-question-draft" and form.question_outcome_uncertain
					and form.phase ~= "writing" and not awaiting_task_details(form)
				then
					replace_form_value(form, "question", "")
					form.question_outcome_uncertain = nil
					form.error = nil
				elseif ev.act == "cancel-form" then
					cancel_form(state, cx)
				elseif ev.act == "dismiss-form-error" then
					form.error = nil
				elseif ev.act == "dismiss-suggest" then
					form.suggest_field = nil
					form.suggest_index = 1
					form.suggest_browse = false
					form.date_picker = nil
					form.focused = ""
					form.focused_id = nil
					cx:frame({ { "focus", tern.json.null } })
				elseif ev.act == "toggle-more" and form.phase ~= "writing" then
					local focused_key = string.match(form.focused, "^item:(.+)$") or form.focused
					form.date_picker = nil
					if form.more and field_advanced(form, focused_key) then
						form.focused = "title"
						form.focused_id = form_field_id("title")
						form.suggest_field = nil
						form.suggest_index = 1
						cx:frame({ { "focus", form_field_id("title") } })
					end
					form.more = not form.more
				elseif ev.act == "toggle-assignee-default" and form.mode == "create" and form.phase ~= "writing" then
					form.leave_unassigned = not form.leave_unassigned
				elseif ev.act == "toggle-draft" and form.mode == "create" and form.phase ~= "writing" then
					form.as_draft = not form.as_draft
				elseif (ev.act == "retry-form-detail" or ev.act == "refresh") and not state.loading and not state.refreshing then
					if awaiting_task_details(form) then
						queue_form_detail_refresh(state, form)
					end
					refresh(state, cx)
				elseif type(ev.act) == "string" and form.phase ~= "writing" then
					local mine = string.match(ev.act, "^keep%-mine%-(%w+)$")
					local saved = string.match(ev.act, "^use%-saved%-(%w+)$")
					local conflict = mine or saved
					local add_key = string.match(ev.act, "^add%-item%-(%w+)$")
					local remove_key, remove_index = string.match(ev.act, "^remove%-item%-(%w+)%-(%d+)$")
					local pick_key, pick_idx = string.match(ev.act, "^pick%-suggest%-([%a]+)%-(%d+)$")
					if pick_key and pick_idx and forms.is_suggest_field(pick_key) then
						local target = form.fields[pick_key]
						local index = tonumber(pick_idx)
						if target and index then
							local items, _, append_token = forms.build_suggestions(pick_key, target, form_suggest_sources(state, form), form.suggest_browse == true)
							local picked = items[index]
							if picked then
								forms.apply_suggestion(target, picked.value, forms.is_multi_suggest(pick_key), append_token)
								form.takeover_revision = nil
								form.error = nil
							end
						end
						form.suggest_field = nil
						form.suggest_index = 1
						form.suggest_browse = false
						if form.focused == pick_key and form.focused_id then
							cx:frame({ { "focus", form.focused_id } })
						end
					elseif form.fields.dueDate then
						local before_date = form.fields.dueDate.text
						local dp_handled, next_dp = handle_dp_action(ev.act, "dp-task", form.date_picker, form.fields.dueDate)
						if dp_handled then
							form.date_picker = next_dp
							form.suggest_field = nil
							form.suggest_index = 1
							form.suggest_browse = false
							form.error = nil
							if form.fields.dueDate.text ~= before_date then
								form.takeover_revision = nil
							end
							if next_dp then
								form.focused = ""
								form.focused_id = nil
								cx:frame({ { "focus", tern.json.null } })
							end
							return
						end
					end
					if conflict and form.conflicts[conflict] then
						local original = form.original
						if saved and original then
							replace_form_value(form, saved, if saved == "status" then original.status else (field_values(original)[saved] or ""))
						end
						form.conflicts[conflict] = nil
						form.takeover_revision = nil
						form.error = nil
					elseif add_key and form.item_inputs[add_key] then
						form.takeover_revision = nil
						add_list_item(form, add_key)
						form.focused = "item:" .. add_key
						cx:frame({ { "focus", list_field_id(add_key) } })
					elseif remove_key and remove_index and form.item_inputs[remove_key] then
						form.takeover_revision = nil
						remove_list_item(form, remove_key, tonumber(remove_index) :: number)
					end
				end
			end
			return
		end
		local picker = state.picker
		if picker then
			if ev.ev == "action" and ev.act == "cancel-move" then
				state.picker = nil
			elseif (ev.ev == "select" or ev.ev == "activate") and ev.id == "main.destinations" and ev.item then
				local index = tonumber(string.match(ev.item, "%.(%d+)$"))
				if index and picker.destinations[index] then
					state.picker = nil
					submit_move(state, picker.task, picker.destinations[index])
				end
			end
			return
		end
		if ev.ev == "edit" and type(ev.id) == "string" and string.match(ev.id, "%.global%-search$") then
			state.global_search_focused = true
			input.edit(state.global_search_draft, ev, false)
			run_global_search(state, cx)
			return
		elseif ev.ev == "focus" and type(ev.id) == "string" and string.match(ev.id, "%.global%-search$") then
			state.global_search_focused = true
			cx:frame({ { "focus", ev.id } })
			return
		elseif ev.ev == "edit" and type(ev.id) == "string" and string.match(ev.id, "%.config%-edit%-input$") and state.config_draft and not state.config_saving then
			input.edit(state.config_draft.draft, ev, false)
			state.config_save_error = nil
			return
		elseif ev.ev == "focus" and type(ev.id) == "string" and string.match(ev.id, "%.config%-edit%-input$") and state.config_draft then
			cx:frame({ { "focus", ev.id } })
			return
		elseif ev.ev == "edit" and type(ev.id) == "string" and string.match(ev.id, "%.supersede%-title%-input$") and state.section_detail and state.section_detail.supersede_open then
			if not state.section_detail.supersede_draft then state.section_detail.supersede_draft = { text = "", cursor = 0 } end
			state.section_detail.supersede_focused = true
			input.edit(state.section_detail.supersede_draft, ev, false)
			state.section_detail.supersede_error = nil
			return
		elseif ev.ev == "focus" and type(ev.id) == "string" and string.match(ev.id, "%.supersede%-title%-input$") and state.section_detail and state.section_detail.supersede_open then
			if not state.section_detail.supersede_draft then state.section_detail.supersede_draft = { text = "", cursor = 0 } end
			state.section_detail.supersede_focused = true
			cx:frame({ { "focus", ev.id } })
			return
		elseif ev.ev == "edit" and type(ev.id) == "string" and string.match(ev.id, "%.answer%-input%-(%d+)$") and state.detail and not state.detail.answer_saving then
			local q_num = tonumber(string.match(ev.id, "%.answer%-input%-(%d+)$"))
			if q_num then
				if not state.detail.answer_drafts then state.detail.answer_drafts = {} end
				if not state.detail.answer_drafts[q_num] then state.detail.answer_drafts[q_num] = { text = "", cursor = 0 } end
				state.detail.answer_index = q_num
				input.edit(state.detail.answer_drafts[q_num], ev, false)
				state.detail.answer_error = nil
			end
			return
		elseif ev.ev == "focus" and type(ev.id) == "string" and string.match(ev.id, "%.answer%-input%-(%d+)$") and state.detail then
			local q_num = tonumber(string.match(ev.id, "%.answer%-input%-(%d+)$"))
			if q_num then
				if not state.detail.answer_drafts then state.detail.answer_drafts = {} end
				if not state.detail.answer_drafts[q_num] then state.detail.answer_drafts[q_num] = { text = "", cursor = 0 } end
				state.detail.answer_index = q_num
				cx:frame({ { "focus", ev.id } })
			end
			return
		elseif ev.ev == "edit" and type(ev.id) == "string" and string.match(ev.id, "%.ask%-input$") and state.detail and not state.detail.ask_saving then
			if not state.detail.ask_draft then state.detail.ask_draft = { text = "", cursor = 0 } end
			state.detail.answer_index = -1
			input.edit(state.detail.ask_draft, ev, false)
			state.detail.ask_error = nil
			return
		elseif ev.ev == "focus" and type(ev.id) == "string" and string.match(ev.id, "%.ask%-input$") and state.detail then
			if not state.detail.ask_draft then state.detail.ask_draft = { text = "", cursor = 0 } end
			state.detail.answer_index = -1
			cx:frame({ { "focus", ev.id } })
			return
		elseif ev.ev == "edit" and type(ev.id) == "string" and string.match(ev.id, "%.answer%-input$") and state.detail and state.detail.answer_draft and not state.detail.answer_saving then
			input.edit(state.detail.answer_draft, ev, false)
			state.detail.answer_error = nil
			return
		elseif ev.ev == "edit" and type(ev.id) == "string" and string.match(ev.id, "%.search$") then
			state.search_focused = true
			input.edit(state.search_draft, ev, false)
			state.filters.query = state.search_draft.text
			rebuild_columns(state)
			return
		elseif ev.ev == "focus" and type(ev.id) == "string" and string.match(ev.id, "%.search$") then
			state.search_focused = true
			cx:frame({ { "focus", ev.id } })
			return
		elseif ev.ev == "change" and type(ev.id) == "string" and type(ev.value) == "string" and string.match(ev.id, "%.milestone%-reassign%-target$") then
			if state.milestone_confirm and state.milestone_confirm.kind == "remove" then
				state.milestone_confirm.reassign_to = ev.value
				state.milestone_confirm.reassign_active = ev.value
				state.milestone_confirm.reassign_open = false
			end
			return
		elseif ev.ev == "toggle" and type(ev.id) == "string" and string.match(ev.id, "%.milestone%-reassign%-target$") then
			if state.milestone_confirm and state.milestone_confirm.kind == "remove" then
				state.milestone_confirm.reassign_open = ev.open == true
				state.milestone_confirm.reassign_active = state.milestone_confirm.reassign_to
			end
			return
		elseif ev.ev == "change" and type(ev.id) == "string" and type(ev.value) == "string" then
			local filter_key = string.match(ev.id, "%.filter%-([%w_]+)$")
			if filter_key and table.find(filters.FILTER_KEYS, filter_key) then
				filters.set_field(state.filters, filter_key, ev.value)
				state.filter_select_active[filter_key] = ev.value
				state.filter_select_open[filter_key] = false
				rebuild_columns(state)
				return
			end
		elseif ev.ev == "toggle" and type(ev.id) == "string" then
			local filter_key = string.match(ev.id, "%.filter%-([%w_]+)$")
			if filter_key and table.find(filters.FILTER_KEYS, filter_key) then
				state.filter_select_open[filter_key] = ev.open == true
				state.filter_select_active[filter_key] = filters.field_value(state.filters, filter_key)
				return
			end
		end
		if ev.ev == "action" then
			if ev.act == "clear" and type(ev.id) == "string" and string.match(ev.id, "%.global%-search$") then
				state.global_search_draft = { text = "", cursor = 0 }
				state.global_search_results = {}
				state.global_search_error = nil
				return
			elseif ev.act == "clear" and type(ev.id) == "string" and string.match(ev.id, "%.search$") then
				state.search_draft = { text = "", cursor = 0 }
				state.filters.query = ""
				rebuild_columns(state)
				return
			elseif ev.act == "toggle-ready-filter" then
				state.filters.ready_only = not state.filters.ready_only
				rebuild_columns(state)
				return
			elseif ev.act == "toggle-waiting-filter" then
				state.filters.waiting_only = not state.filters.waiting_only
				rebuild_columns(state)
				return
			elseif ev.act == "toggle-overdue-filter" then
				state.filters.overdue_only = not state.filters.overdue_only
				rebuild_columns(state)
				return
			elseif ev.act == "toggle-blocked-filter" then
				state.filters.blocked_only = not state.filters.blocked_only
				rebuild_columns(state)
				return
			elseif ev.act == "toggle-mine-filter" and type(ev.value) == "string" and ev.value ~= "" then
				if string.lower(state.filters.assignee) == string.lower(ev.value) then
					state.filters.assignee = ""
				else
					state.filters.assignee = ev.value
				end
				rebuild_columns(state)
				return
			elseif ev.act == "toggle-filters" then
				state.filters_open = not state.filters_open
				if not state.filters_open then
					state.filter_select_open = {}
				end
				return
			elseif ev.act == "clear-filters" then
				filters.reset(state.filters)
				state.search_draft = { text = "", cursor = 0 }
				state.search_focused = false
				state.filter_select_open = {}
				state.filter_select_active = {}
				rebuild_columns(state)
				cx:frame({ { "focus", tern.json.null } })
				return
			elseif ev.act == "toggle-workflow-history" and state.detail then
				local id = state.detail.task.id
				state.workflow_expanded[id] = not state.workflow_expanded[id]
			elseif ev.act == "board" then
				state.detail = nil
			elseif ev.act == "edit-task" then
				start_edit(state, cx)
			elseif ev.act == "prompt-archive" and state.detail and state.detail.data then
				state.detail.confirm_action = "archive"
				state.detail.confirm_status = state.detail.data.status
				state.detail.confirm_completed = nil
			elseif ev.act == "prompt-demote" and state.detail and state.detail.data then
				state.detail.confirm_action = "demote"
				state.detail.confirm_status = state.detail.data.status
				state.detail.confirm_completed = nil
			elseif ev.act == "confirm-demote" and state.detail and state.detail.confirm_action == "demote" then
				submit_demote(state, cx)
			elseif ev.act == "open-answer" and state.detail and type(ev.value) == "string" then
				local q_num = tonumber(ev.value)
				if q_num then
					state.detail.answer_index = q_num
					state.detail.answer_draft = { text = "", cursor = 0 }
					state.detail.answer_error = nil
					cx:render()
				end
			elseif ev.act == "cancel-answer" and state.detail then
				state.detail.answer_index = nil
				state.detail.answer_draft = nil
				state.detail.answer_error = nil
				cx:frame({ { "focus", tern.json.null } })
			elseif ev.act == "submit-answer" then
				submit_answer(state, cx, tonumber(ev.value))
			elseif ev.act == "submit-ask" then
				submit_ask(state, cx)
			elseif ev.act == "promote-answer" and state.detail and type(ev.value) == "string" then
				local sep = string.find(ev.value, "|", 1, true)
				if sep then
					local q_num = tonumber(string.sub(ev.value, 1, sep - 1))
					local a_num = tonumber(string.sub(ev.value, sep + 1))
					if q_num and a_num then
						submit_promote_answer(state, cx, q_num, a_num)
					end
				else
					local q_num = tonumber(ev.value)
					if q_num then
						submit_promote_answer(state, cx, q_num, nil)
					end
				end
			elseif ev.act == "prompt-delete" and state.detail and state.detail.data then
				local final_status = state.all_statuses[#state.all_statuses]
				local current_status = state.detail.data.status
				state.detail.confirm_action = "delete"
				state.detail.confirm_status = current_status
				state.detail.confirm_completed = final_status ~= nil
					and string.lower(current_status) == string.lower(final_status)
			elseif ev.act == "cancel-detail-confirm" and state.detail then
				state.detail.confirm_action = nil
				state.detail.confirm_status = nil
				state.detail.confirm_completed = nil
			elseif ev.act == "confirm-archive" and state.detail and state.detail.confirm_action == "archive" then
				submit_archive(state, state.detail.task.id, false, state.detail.confirm_status, nil)
			elseif ev.act == "confirm-delete" and state.detail and state.detail.confirm_action == "delete" then
				submit_archive(state, state.detail.task.id, true, state.detail.confirm_status, state.detail.confirm_completed)
			elseif ev.act == "mode-overview" then
				cancel_scope_load(state)
				clear_transient_confirms(state)
				state.section_revision += 1
				state.section_loading = false
				state.mode = "overview"
				state.detail = nil
				state.section_detail = nil
				state.record_confirm = nil
				state.section_error = nil
				state.picker = nil
				state.search_focused = false
				state.global_search_focused = false
			elseif ev.act == "mode-settings" then
				cancel_scope_load(state)
				clear_transient_confirms(state)
				state.section_revision += 1
				state.section_loading = false
				state.mode = "settings"
				state.detail = nil
				state.section_detail = nil
				state.record_confirm = nil
				state.section_error = nil
				state.picker = nil
				state.search_focused = false
				state.global_search_focused = false
				load_settings(state, cx)
			elseif ev.act == "run-doctor" then
				run_doctor(state, cx, false)
			elseif ev.act == "prompt-doctor-fix" and can_write(state) then
				state.doctor_fix_confirm = true
			elseif ev.act == "cancel-doctor-fix" then
				state.doctor_fix_confirm = false
			elseif ev.act == "confirm-doctor-fix" and can_write(state) then
				run_doctor(state, cx, true)
			elseif ev.act == "prompt-config-set" and type(ev.value) == "string" and can_write(state) and not state.config_saving then
				local sep = string.find(ev.value, "|", 1, true)
				if sep then
					local k = string.sub(ev.value, 1, sep - 1)
					local v = string.sub(ev.value, sep + 1)
					local normalized, err = data.validate_config_value(k, v, state.all_statuses)
					if err or normalized == nil then
						state.config_save_error = err or "Invalid configuration value."
					else
						state.config_save_error = nil
						state.config_draft = nil
						state.config_confirm = { key = k, value = normalized }
					end
				end
			elseif ev.act == "confirm-config-set" and can_write(state) and not state.config_saving then
				submit_config_set(state, cx)
			elseif ev.act == "cancel-config-set" and not state.config_saving then
				state.config_confirm = nil
			elseif ev.act == "open-config-edit" and type(ev.value) == "string" and can_write(state) and not state.config_saving then
				local k = ev.value
				local cur = ""
				for _, entry in state.config_entries or {} do
					if entry.key == k then
						cur = if entry.value == "(not set)" or entry.value == "[]" then "" else entry.value
						break
					end
				end
				state.config_save_error = nil
				state.config_confirm = nil
				state.config_draft = { key = k, draft = { text = cur, cursor = input.length(cur) } }
				cx:render()
				for i, entry in state.config_entries or {} do
					if entry.key == k then
						cx:frame({ { "focus", "main.workspace.body.settings-scroll.config-card.cfg-" .. tostring(i) .. ".edit.config-edit-input" } })
						break
					end
				end
			elseif ev.act == "submit-config-edit" and not state.config_saving then
				submit_config_edit(state, cx)
			elseif ev.act == "cancel-config-edit" and not state.config_saving then
				state.config_draft = nil
				state.config_save_error = nil
				cx:frame({ { "focus", tern.json.null } })
			elseif ev.act == "toggle-board-lanes" then
				state.archive_done_confirm = nil
				state.board_lanes = not state.board_lanes
			elseif ev.act == "prompt-archive-done" and can_write(state) then
				local target_label = if type(ev.value) == "string" and ev.value ~= "" then ev.value else nil
				for _, col in state.columns do
					if not col.unknown then
						local sk = string.lower(data.trim(col.label))
						local is_done = sk == "done" or sk == "completed" or sk == "complete" or sk == "closed"
						if is_done and #col.tasks > 0 and (not target_label or col.label == target_label) then
							local snapshot: { { id: string, title: string } } = {}
							for _, t in col.tasks do
								table.insert(snapshot, { id = t.id, title = t.title })
							end
							state.archive_done_confirm = { status = col.label, filtered = filters.is_active(state.filters), tasks = snapshot }
							break
						end
					end
				end
			elseif ev.act == "cancel-archive-done" then
				state.archive_done_confirm = nil
			elseif ev.act == "confirm-archive-done" and can_write(state) then
				submit_archive_all_done(state, cx)
			elseif ev.act == "stats-days-all" then
				state.stats_days = ""; refresh(state, cx, true)
			elseif ev.act == "stats-days-90" then
				state.stats_days = "90"; refresh(state, cx, true)
			elseif ev.act == "stats-days-30" then
				state.stats_days = "30"; refresh(state, cx, true)
			elseif ev.act == "stats-days-14" then
				state.stats_days = "14"; refresh(state, cx, true)
			elseif ev.act == "mode-search" then
				cancel_scope_load(state)
				clear_transient_confirms(state)
				state.section_revision += 1
				state.section_loading = false
				state.mode = "search"
				state.detail = nil
				state.section_detail = nil
				state.record_confirm = nil
				state.section_error = nil
				state.picker = nil
				state.search_focused = false
				state.global_search_focused = true
				cx:render()
				cx:frame({ { "focus", "main.workspace.body.global-search-bar.right.search-wrap.global-search" } })
			elseif ev.act == "gs-type-all" then
				state.global_search_type = ""; run_global_search(state, cx)
			elseif ev.act == "gs-type-task" then
				state.global_search_type = "task"; run_global_search(state, cx)
			elseif ev.act == "gs-type-document" then
				state.global_search_type = "document"; run_global_search(state, cx)
			elseif ev.act == "gs-type-decision" then
				state.global_search_type = "decision"; run_global_search(state, cx)
			elseif ev.act == "mode-tasks" then
				state.section_revision += 1
				state.section_loading = false
				state.section_detail = nil
				state.record_confirm = nil
				state.section_error = nil
				state.mode = "tasks"
				state.milestone_confirm = nil
				state.milestone_error = nil
				clear_transient_confirms(state)
				state.search_focused = false
				state.global_search_focused = false
			elseif ev.act == "view-list" then
				clear_transient_confirms(state)
				state.mode = "tasks"
				state.tasks_view = "list"
				state.search_focused = false
				if state.list_scope ~= "active" then
					load_scope_tasks(state, cx, state.list_scope)
				end
			elseif ev.act == "view-board" then
				cancel_scope_load(state)
				clear_transient_confirms(state)
				state.mode = "tasks"
				state.tasks_view = "board"
				state.search_focused = false
			elseif ev.act == "view-flow" then
				cancel_scope_load(state)
				clear_transient_confirms(state)
				state.mode = "tasks"
				state.tasks_view = "flow"
				state.search_focused = false
			elseif ev.act == "view-calendar" then
				cancel_scope_load(state)
				clear_transient_confirms(state)
				state.mode = "tasks"
				state.tasks_view = "calendar"
				state.search_focused = false
			elseif ev.act == "toggle-shortcuts" then
				state.shortcuts_open = not state.shortcuts_open
				if state.shortcuts_open then
					state.search_focused = false
					state.global_search_focused = false
				end
				cx:frame({ { "focus", tern.json.null } })
			elseif ev.act == "close-shortcuts" then
				state.shortcuts_open = false
				cx:frame({ { "focus", tern.json.null } })
			elseif ev.act == "switch-project" and type(ev.value) == "string" then
				switch_project(state, cx, ev.value)
			elseif ev.act == "cal-scale-month" then
				local ay, am = calendar.parse_ymd(state.calendar_anchor_date)
				if ay and am then
					state.calendar_year = ay
					state.calendar_month = am
				end
				state.calendar_scale = "month"
			elseif ev.act == "cal-scale-week" then
				local now = os.date("*t") :: any
				if state.calendar_scale ~= "week" then
					if state.calendar_year == now.year and state.calendar_month == now.month then
						state.calendar_anchor_date = os.date("%Y-%m-%d") :: string
					else
						state.calendar_anchor_date = calendar.format_ymd(state.calendar_year, state.calendar_month, 1)
					end
				end
				state.calendar_scale = "week"
			elseif ev.act == "cal-jump-overdue" then
				cancel_scope_load(state)
				clear_transient_confirms(state)
				state.filters.overdue_only = true
				state.mode = "tasks"
				state.tasks_view = "list"
				state.list_scope = "active"
				state.search_focused = false
				rebuild_columns(state)
			elseif ev.act == "cal-prev" then
				if state.calendar_scale == "week" then
					local next_anchor = calendar.shift_days(state.calendar_anchor_date, -7)
					state.calendar_anchor_date = next_anchor
					local ay, am = calendar.parse_ymd(next_anchor)
					if ay and am then state.calendar_year, state.calendar_month = ay, am end
				else
					local ny, nm = calendar.shift_month(state.calendar_year, state.calendar_month, -1)
					state.calendar_year = ny
					state.calendar_month = nm
				end
			elseif ev.act == "cal-next" then
				if state.calendar_scale == "week" then
					local next_anchor = calendar.shift_days(state.calendar_anchor_date, 7)
					state.calendar_anchor_date = next_anchor
					local ay, am = calendar.parse_ymd(next_anchor)
					if ay and am then state.calendar_year, state.calendar_month = ay, am end
				else
					local ny, nm = calendar.shift_month(state.calendar_year, state.calendar_month, 1)
					state.calendar_year = ny
					state.calendar_month = nm
				end
			elseif ev.act == "cal-today" then
				local today = os.date("%Y-%m-%d") :: string
				local now_y, now_m = calendar.parse_ymd(today)
				if now_y and now_m then
					state.calendar_year = now_y
					state.calendar_month = now_m
				end
				state.calendar_anchor_date = today
				state.calendar_last_today = today
			elseif ev.act == "cal-field-due" then
				state.calendar_field = "due"
			elseif ev.act == "cal-field-updated" then
				state.calendar_field = "updated"
			elseif ev.act == "cal-toggle-day" and type(ev.value) == "string" then
				state.calendar_expanded_days[ev.value] = not state.calendar_expanded_days[ev.value]
			elseif ev.act == "cal-toggle-undated" then
				state.calendar_undated_open = not state.calendar_undated_open
			elseif ev.act == "cal-add-task" and type(ev.value) == "string" then
				start_create(state, cx, nil, nil, ev.value)
			elseif ev.act == "cal-open-milestone" and type(ev.value) == "string" then
				cancel_scope_load(state)
				clear_transient_confirms(state)
				state.section_revision += 1
				state.section_loading = false
				state.mode = "milestones"
				state.milestone_collapsed[ev.value] = false
				state.detail = nil
				state.section_detail = nil
				state.record_confirm = nil
				state.section_error = nil
				state.picker = nil
				state.search_focused = false
				state.global_search_focused = false
			elseif ev.act == "open-task" and type(ev.value) == "string" then
				state.section_detail = nil
				state.record_confirm = nil
				open_details(state, cx, ev.value)
			elseif ev.act == "list-scope-active" then
				cancel_scope_load(state)
				state.list_scope = "active"
			elseif ev.act == "list-scope-completed" then
				state.list_scope = "completed"
				load_scope_tasks(state, cx, "completed")
			elseif ev.act == "list-scope-archived" then
				state.list_scope = "archived"
				load_scope_tasks(state, cx, "archived")
			elseif ev.act == "toggle-list-group" and type(ev.value) == "string" then
				state.list_collapsed[ev.value] = not state.list_collapsed[ev.value]
			elseif ev.act == "mode-milestones" then
				cancel_scope_load(state)
				clear_transient_confirms(state)
				state.section_revision += 1
				state.section_loading = false
				state.mode = "milestones"
				state.detail = nil
				state.section_detail = nil
				state.record_confirm = nil
				state.section_error = nil
				state.picker = nil
				state.search_focused = false
				state.global_search_focused = false
			elseif ev.act == "mode-drafts" then
				switch_section_mode(state, cx, "drafts")
			elseif ev.act == "mode-docs" then
				switch_section_mode(state, cx, "docs")
			elseif ev.act == "mode-decisions" then
				switch_section_mode(state, cx, "decisions")
			elseif ev.act == "section-scope-active" then
				state.section_scope = "active"
				state.record_confirm = nil
				if state.mode == "drafts" or state.mode == "docs" or state.mode == "decisions" then
					load_section(state, cx, state.mode, "active")
				end
			elseif ev.act == "section-scope-archived" then
				state.section_scope = "archived"
				state.record_confirm = nil
				if state.mode == "drafts" or state.mode == "docs" or state.mode == "decisions" then
					load_section(state, cx, state.mode, "archived")
				end
			elseif ev.act == "dismiss-section-error" then
				state.section_error = nil
			elseif ev.act == "cancel-record-confirm" then
				state.record_confirm = nil
			elseif ev.act == "close-section-detail" then
				state.section_detail = nil
			elseif ev.act == "dec-status-all" then
				state.decision_status_filter = ""
			elseif ev.act == "dec-status-proposed" then
				state.decision_status_filter = "proposed"
			elseif ev.act == "dec-status-accepted" then
				state.decision_status_filter = "accepted"
			elseif ev.act == "dec-status-rejected" then
				state.decision_status_filter = "rejected"
			elseif ev.act == "dec-status-superseded" then
				state.decision_status_filter = "superseded"
			elseif ev.act == "new-draft" and can_write(state) then
				state.draft_form = records.new_draft_form()
				cx:render()
				cx:frame({ { "focus", "main.draft-form-fields.field-title.title" } })
			elseif ev.act == "new-doc" and can_write(state) then
				state.doc_form = records.new_doc_form("create")
				cx:render()
				cx:frame({ { "focus", "main.doc-form-fields.field-title.title" } })
			elseif ev.act == "new-decision" and can_write(state) then
				state.decision_form = records.new_decision_form("create")
				cx:render()
				cx:frame({ { "focus", "main.decision-form-fields.field-title.title" } })
			elseif ev.act == "open-doc" and type(ev.value) == "string" then
				state.detail = nil
				open_section_detail(state, cx, "docs", ev.value)
			elseif ev.act == "open-decision" and type(ev.value) == "string" then
				state.detail = nil
				open_section_detail(state, cx, "decisions", ev.value)
			elseif ev.act == "prompt-detail-record-archive" and state.section_detail then
				local sd = state.section_detail
				local archived = (sd.doc and sd.doc.archived) or (sd.decision and sd.decision.archived) or false
				if not archived then
					state.record_confirm = { section = sd.section, kind = "archive", id = sd.id, title = sd.title, expected_archived = false }
				end
			elseif ev.act == "prompt-detail-record-delete" and state.section_detail then
				local sd = state.section_detail
				local archived = (sd.doc and sd.doc.archived) or (sd.decision and sd.decision.archived) or false
				if archived then
					state.record_confirm = { section = sd.section, kind = "delete", id = sd.id, title = sd.title, expected_archived = true }
				end
			elseif ev.act == "prompt-detail-decision-accept" and can_write(state) and state.section_detail and state.section_detail.decision and not state.section_detail.decision.archived then
				local d = state.section_detail.decision
				state.record_confirm = { section = "decisions", kind = "accept", id = d.id, title = d.title, expected_archived = false, expected_status = d.status }
			elseif ev.act == "prompt-detail-decision-reject" and can_write(state) and state.section_detail and state.section_detail.decision and not state.section_detail.decision.archived then
				local d = state.section_detail.decision
				state.record_confirm = { section = "decisions", kind = "reject", id = d.id, title = d.title, expected_archived = false, expected_status = d.status }
			elseif ev.act == "open-supersede" and can_write(state) and state.section_detail and state.section_detail.decision and not state.section_detail.decision.archived and string.lower(state.section_detail.decision.status) ~= "superseded" then
				local sd = state.section_detail
				sd.supersede_open = true
				sd.supersede_error = nil
				if not sd.supersede_draft then sd.supersede_draft = { text = "", cursor = 0 } end
				sd.supersede_focused = true
				cx:render()
				cx:frame({ { "focus", "main.supersede-panel.new-sup-row.supersede-title-input" } })
			elseif ev.act == "cancel-supersede" and state.section_detail then
				local sd = state.section_detail
				sd.supersede_open = false
				sd.supersede_focused = false
				sd.supersede_error = nil
				cx:frame({ { "focus", tern.json.null } })
			elseif ev.act == "submit-supersede-new" then
				submit_supersede_new(state, cx)
			elseif ev.act == "supersede-with" and type(ev.value) == "string" and can_write(state) and state.section_detail and state.section_detail.decision and not state.section_detail.decision.archived and string.lower(state.section_detail.decision.status) ~= "superseded" then
				local sd = state.section_detail
				local d = sd.decision :: data.DecisionDetails
				local with_id = ev.value
				sd.supersede_open = false
				sd.supersede_focused = false
				sd.supersede_error = nil
				sd.supersede_draft = nil
				submit_section_op(state, cx, "decisions", "decision:" .. d.id, {
					key = "decision:" .. d.id,
					extra_keys = { "decision:" .. with_id },
					executable = state.executable,
					decision_op = {
						kind = "supersede",
						id = d.id,
						with_id = with_id,
						expected_title = d.title,
						expected_archived = false,
						expected_status = d.status,
					},
					finish = function() end,
				})
			elseif ev.act == "edit-doc" and state.section_detail and state.section_detail.doc and not state.section_detail.doc.archived and can_write(state) then
				state.doc_form = records.new_doc_form("edit", state.section_detail.doc)
				cx:render()
				cx:frame({ { "focus", "main.doc-form-fields.field-title.title" } })
			elseif ev.act == "edit-decision" and state.section_detail and state.section_detail.decision and not state.section_detail.decision.archived and can_write(state) then
				state.decision_form = records.new_decision_form("edit", state.section_detail.decision)
				cx:render()
				cx:frame({ { "focus", "main.decision-form-fields.field-title.title" } })
			elseif ev.act == "prompt-draft-promote" and type(ev.value) == "string" then
				local d = find_record_by_id(state.drafts, ev.value)
				if d then state.record_confirm = { section = "drafts", kind = "promote", id = d.id, title = d.title, expected_archived = false } end
			elseif ev.act == "prompt-draft-archive" and type(ev.value) == "string" then
				local d = find_record_by_id(state.drafts, ev.value)
				if d then state.record_confirm = { section = "drafts", kind = "archive", id = d.id, title = d.title, expected_archived = false } end
			elseif ev.act == "prompt-draft-delete" and type(ev.value) == "string" then
				local d = find_record_by_id(state.archived_drafts, ev.value)
				if d then state.record_confirm = { section = "drafts", kind = "delete", id = d.id, title = d.title, expected_archived = true } end
			elseif ev.act == "restore-draft" and type(ev.value) == "string" and state.executable then
				local d = find_record_by_id(state.archived_drafts, ev.value)
				submit_section_op(state, cx, "drafts", "draft:" .. ev.value, {
					key = "draft:" .. ev.value, executable = state.executable,
					draft_op = { kind = "restore", id = ev.value, expected_title = if d then d.title else nil, expected_archived = true },
					finish = function() end,
				})
			elseif ev.act == "prompt-doc-archive" and type(ev.value) == "string" then
				local d = find_record_by_id(state.docs, ev.value)
				if d then state.record_confirm = { section = "docs", kind = "archive", id = d.id, title = d.title, expected_archived = false } end
			elseif ev.act == "prompt-doc-delete" and type(ev.value) == "string" then
				local d = find_record_by_id(state.archived_docs, ev.value)
				if d then state.record_confirm = { section = "docs", kind = "delete", id = d.id, title = d.title, expected_archived = true } end
			elseif ev.act == "restore-doc" and type(ev.value) == "string" and state.executable then
				local d = find_record_by_id(state.archived_docs, ev.value)
				submit_section_op(state, cx, "docs", "doc:" .. ev.value, {
					key = "doc:" .. ev.value, executable = state.executable,
					doc_op = { kind = "restore", id = ev.value, expected_title = if d then d.title else nil, expected_archived = true },
					finish = function() end,
				})
			elseif ev.act == "prompt-decision-accept" and type(ev.value) == "string" then
				local d = find_record_by_id(state.decisions, ev.value)
				if d then state.record_confirm = { section = "decisions", kind = "accept", id = d.id, title = d.title, expected_archived = false, expected_status = d.status } end
			elseif ev.act == "prompt-decision-reject" and type(ev.value) == "string" then
				local d = find_record_by_id(state.decisions, ev.value)
				if d then state.record_confirm = { section = "decisions", kind = "reject", id = d.id, title = d.title, expected_archived = false, expected_status = d.status } end
			elseif ev.act == "prompt-decision-archive" and type(ev.value) == "string" then
				local d = find_record_by_id(state.decisions, ev.value)
				if d then state.record_confirm = { section = "decisions", kind = "archive", id = d.id, title = d.title, expected_archived = false } end
			elseif ev.act == "prompt-decision-delete" and type(ev.value) == "string" then
				local d = find_record_by_id(state.archived_decisions, ev.value)
				if d then state.record_confirm = { section = "decisions", kind = "delete", id = d.id, title = d.title, expected_archived = true } end
			elseif ev.act == "restore-decision" and type(ev.value) == "string" and state.executable then
				local d = find_record_by_id(state.archived_decisions, ev.value)
				submit_section_op(state, cx, "decisions", "decision:" .. ev.value, {
					key = "decision:" .. ev.value, executable = state.executable,
					decision_op = { kind = "restore", id = ev.value, expected_title = if d then d.title else nil, expected_archived = true },
					finish = function() end,
				})
			elseif ev.act == "confirm-record-promote" and state.record_confirm and state.record_confirm.section == "drafts" and state.executable then
				local c = state.record_confirm
				submit_section_op(state, cx, "drafts", "draft:" .. c.id, {
					key = "draft:" .. c.id, executable = state.executable,
					draft_op = { kind = "promote", id = c.id, expected_title = c.title, expected_archived = false },
					finish = function() end,
				})
			elseif ev.act == "confirm-record-archive" and state.record_confirm and state.executable then
				local c = state.record_confirm
				if c.section == "drafts" then
					submit_section_op(state, cx, "drafts", "draft:" .. c.id, {
						key = "draft:" .. c.id, executable = state.executable,
						draft_op = { kind = "archive", id = c.id, expected_title = c.title, expected_archived = false },
						finish = function() end,
					})
				elseif c.section == "docs" then
					submit_section_op(state, cx, "docs", "doc:" .. c.id, {
						key = "doc:" .. c.id, executable = state.executable,
						doc_op = { kind = "archive", id = c.id, expected_title = c.title, expected_archived = false },
						finish = function() end,
					})
				else
					submit_section_op(state, cx, "decisions", "decision:" .. c.id, {
						key = "decision:" .. c.id, executable = state.executable,
						decision_op = { kind = "archive", id = c.id, expected_title = c.title, expected_archived = false },
						finish = function() end,
					})
				end
			elseif ev.act == "confirm-record-delete" and state.record_confirm and state.executable then
				local c = state.record_confirm
				if c.section == "drafts" then
					submit_section_op(state, cx, "drafts", "draft:" .. c.id, {
						key = "draft:" .. c.id, executable = state.executable,
						draft_op = { kind = "delete", id = c.id, expected_title = c.title, expected_archived = true },
						finish = function() end,
					})
				elseif c.section == "docs" then
					submit_section_op(state, cx, "docs", "doc:" .. c.id, {
						key = "doc:" .. c.id, executable = state.executable,
						doc_op = { kind = "delete", id = c.id, expected_title = c.title, expected_archived = true },
						finish = function() end,
					})
				else
					submit_section_op(state, cx, "decisions", "decision:" .. c.id, {
						key = "decision:" .. c.id, executable = state.executable,
						decision_op = { kind = "delete", id = c.id, expected_title = c.title, expected_archived = true },
						finish = function() end,
					})
				end
			elseif ev.act == "confirm-record-accept" and state.record_confirm and state.record_confirm.section == "decisions" and state.executable then
				local c = state.record_confirm
				submit_section_op(state, cx, "decisions", "decision:" .. c.id, {
					key = "decision:" .. c.id, executable = state.executable,
					decision_op = { kind = "accept", id = c.id, expected_title = c.title, expected_archived = false, expected_status = c.expected_status },
					finish = function() end,
				})
			elseif ev.act == "confirm-record-reject" and state.record_confirm and state.record_confirm.section == "decisions" and state.executable then
				local c = state.record_confirm
				submit_section_op(state, cx, "decisions", "decision:" .. c.id, {
					key = "decision:" .. c.id, executable = state.executable,
					decision_op = { kind = "reject", id = c.id, expected_title = c.title, expected_archived = false, expected_status = c.expected_status },
					finish = function() end,
				})
			elseif ev.act == "new-milestone" then
				start_milestone_create(state, cx)
			elseif ev.act == "rename-milestone" and type(ev.value) == "string" then
				start_milestone_rename(state, cx, ev.value)
			elseif ev.act == "new-in-milestone" and type(ev.value) == "string" then
				start_create(state, cx, nil, ev.value)
			elseif ev.act == "toggle-milestone-group" and type(ev.value) == "string" then
				state.milestone_collapsed[ev.value] = not state.milestone_collapsed[ev.value]
			elseif ev.act == "toggle-milestone-show-all" and type(ev.value) == "string" then
				state.milestone_show_all[ev.value] = not state.milestone_show_all[ev.value]
			elseif ev.act == "toggle-milestone-archived" then
				state.milestone_show_archived = not state.milestone_show_archived
			elseif ev.act == "dismiss-milestone-error" then
				state.milestone_error = nil
			elseif ev.act == "cancel-milestone-confirm" then
				state.milestone_confirm = nil
			elseif ev.act == "prompt-milestone-archive" and type(ev.value) == "string" then
				local ms = find_milestone(state, ev.value)
				if ms and not ms.archived then
					state.milestone_confirm = { kind = "archive", id = ms.id, title = ms.title }
				end
			elseif ev.act == "prompt-milestone-remove" and type(ev.value) == "string" then
				local ms = find_milestone(state, ev.value)
				if ms and not ms.archived then
					local first_other: string? = nil
					for _, candidate in state.milestones do
						if candidate.id ~= ms.id and not candidate.archived then
							first_other = candidate.id
							break
						end
					end
					state.milestone_confirm = { kind = "remove", id = ms.id, title = ms.title, reassign_to = first_other }
				end
			elseif ev.act == "prompt-milestone-delete" and type(ev.value) == "string" then
				local ms = find_milestone(state, ev.value)
				if ms and ms.archived then
					state.milestone_confirm = { kind = "delete", id = ms.id, title = ms.title }
				end
			elseif ev.act == "confirm-milestone-archive" and state.milestone_confirm and state.milestone_confirm.kind == "archive" then
				local c = state.milestone_confirm
				submit_milestone_op(state, { kind = "archive", id = c.id, expected_title = c.title, expected_archived = false })
			elseif ev.act == "confirm-milestone-remove-clear" and state.milestone_confirm and state.milestone_confirm.kind == "remove" then
				local c = state.milestone_confirm
				submit_milestone_op(state, { kind = "remove", id = c.id, expected_title = c.title, expected_archived = false, task_handling = "clear" })
			elseif ev.act == "confirm-milestone-remove-keep" and state.milestone_confirm and state.milestone_confirm.kind == "remove" then
				local c = state.milestone_confirm
				submit_milestone_op(state, { kind = "remove", id = c.id, expected_title = c.title, expected_archived = false, task_handling = "keep" })
			elseif ev.act == "confirm-milestone-remove-reassign" and state.milestone_confirm and state.milestone_confirm.kind == "remove" then
				local c = state.milestone_confirm
				if c.reassign_to and c.reassign_to ~= "" then
					submit_milestone_op(state, {
						kind = "remove",
						id = c.id,
						expected_title = c.title,
						expected_archived = false,
						task_handling = "reassign",
						reassign_to = c.reassign_to,
					})
				end
			elseif ev.act == "confirm-milestone-delete" and state.milestone_confirm and state.milestone_confirm.kind == "delete" then
				local c = state.milestone_confirm
				submit_milestone_op(state, { kind = "delete", id = c.id, expected_title = c.title, expected_archived = true })
			elseif ev.act == "restore-milestone" and type(ev.value) == "string" then
				local ms = find_milestone(state, ev.value)
				submit_milestone_op(state, { kind = "restore", id = ev.value, expected_title = if ms then ms.title else nil, expected_archived = true })
			elseif ev.act == "new-task" then
				start_create(state, cx)
			elseif ev.act == "new-in-lane" and type(ev.value) == "string" then
				for _, column in state.columns do
					if not column.unknown and column.label == ev.value then
						start_create(state, cx, column.label)
						break
					end
				end
			elseif ev.act == "same-column" and type(ev.item) == "string" and type(ev.id) == "string" and type(ev.value) == "number" then
				local index = tonumber(string.match(ev.id, "%.columns%.column%-(%d+)%.tasks$"))
				local column = index and state.columns[index]
				local id = item_id(ev.item)
				if column and not column.unknown and id and #column.tasks > 1 then
					local old_index: number? = nil
					for row, task in column.tasks do
						if task.id == id then
							old_index = row
							break
						end
					end
					if old_index then
						local new_index = math.clamp(math.floor(ev.value) + 1, 1, #column.tasks)
						if new_index ~= old_index then
							local anchor = column.tasks[new_index]
							if anchor then
								local placement: "before" | "after" = if new_index < old_index then "before" else "after"
								submit_reorder(state, id, column.label, anchor.id, placement)
							end
						end
					end
				end
			elseif ev.act == "move-task" and ev.item and ev.id then
				local index = tonumber(string.match(ev.id, "%.columns%.column%-(%d+)"))
				local column = index and state.columns[index]
				local id = item_id(ev.item)
				if id and column then
					submit_move(state, id, column.label)
				end
			elseif ev.act == "refresh" and not state.detail then
				refresh(state, cx)
			elseif ev.act == "force-move" and state.move_error and state.move_error.can_force and state.move_error.retry_to then
				submit_move(state, state.move_error.id, state.move_error.retry_to, true)
			elseif ev.act == "dismiss-move-error" then
				state.move_error = nil
			elseif ev.act == "retry-detail" and state.detail then
				open_details(state, cx, state.detail.task.id)
			end
		elseif (ev.ev == "select" or ev.ev == "activate") and type(ev.item) == "string"
			and (not state.detail or views.uses_detail_panel(state, cx))
		then
			if type(ev.id) == "string" and string.match(ev.id, "%.status%-tabs$") then
				local column = tonumber(ev.item)
				if column and state.columns[column] and column ~= state.column then
					select_row(state, column, 1)
				end
				return
			end
			local id = item_id(ev.item)
			if id then
				open_details(state, cx, id)
			end
		end
	end,
}

tern.block.define("board", board)

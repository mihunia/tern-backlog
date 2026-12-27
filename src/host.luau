--!strict

local data = require("./backlog-data")
local writes = require("./backlog-write")
local input = require("./text-draft")
local forms = require("./backlog-form")
local filters = require("./backlog-filter")
local views = require("./backlog-view")
local session = require("./backlog-session")
local milestones = require("./backlog-milestone")
type Task = data.Task
type Details = data.Details
type Milestone = data.Milestone
type MilestoneForm = milestones.MilestoneForm
type MilestoneConfirm = milestones.MilestoneConfirm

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
	columns: { Column },
	locations: { [string]: Location },
	all_statuses: { string },
	all_tasks: { Task },
	mode: "tasks" | "milestones",
	tasks_view: "list" | "board" | "flow",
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
	move_error: { id: string, message: string, sticky: boolean? }?,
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
	return type(value) == "string" and string.sub(value, 1, 1) == "/" and not string.find(value, "%c")
end

local function resolve_executable(): string?
	local configured = tern.getenv("BACKLOG_BOARD_EXECUTABLE")
	if configured and configured ~= "" then
		return if absolute(configured) and tern.fs.exists(configured) then configured else nil
	end
	for _, path in INSTALL_LOCATIONS do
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
	if state.move_error and not state.move_error.sticky then
		if not find_task(tasks, state.move_error.id) then
			state.move_error = nil
		end
	end
end

local function awaiting_task_details(form: TaskForm): boolean
	return session.awaiting_details(form.phase)
end

local open_details: (State, BlockCx, string) -> ()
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
	local prefix = if root == "/" then "/" else root .. "/"
	if directory ~= root and string.sub(directory, 1, #prefix) ~= prefix then
		return false
	end
	while directory ~= root do
		-- A linked worktree has a .git file. An outer project must not claim it.
		if tern.fs.exists(directory .. "/.git") then
			return false
		end
		local parent = string.match(directory, "^(.*)/[^/]+$")
		directory = if parent and parent ~= "" then parent else "/"
	end
	return true
end

local function load(state: State, cx: BlockCx, directory: string, executable: string, saved_root: string?, background: boolean?, had_error: boolean?)
	state.read_revision += 1
	local revision = state.read_revision
	local function valid(): boolean
		return state.read_revision == revision
	end
	run(state, cx, directory, { "/bin/pwd", "-P" }, "Resolve project directory", "Reopen from a terminal in the checkout.", function(stdout)
		local directory_path = string.gsub(stdout, "\n$", "")
		if not absolute(directory_path) then
			state.error = "Project directory unavailable. Reopen from a terminal in the checkout."
			state.loading = false
			state.refreshing = false
			state.polling = false
			cx:render()
			return
		end
		state.directory = directory_path

		run(state, cx, directory_path, { executable, "--project", ".", "statistics", "--json" }, "Discover Backlog.md project", CLI_SETUP, function(stats)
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

			local root: string = scope.path
			if (saved_root and root ~= saved_root) or not contains_directory(root, directory_path) then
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
			local live = boards[root] or {}
			boards[root] = live
			live[state] = cx
			if first_bind or not background then
				cx:render()
			end
			if not state.poll_timer then
				schedule_poll(state, cx)
			end
			load_snapshot(state, cx, root, executable, valid, data.statuses_array(scope.statuses), background, had_error)
		end, nil, valid)
	end, nil, valid)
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

local function load_scope_tasks(state: State, cx: BlockCx, scope: "completed" | "archived", background: boolean?)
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
	local busy = state.loading or state.refreshing or (background == true and state.polling)
	if (force or not busy) and directory and executable then
		local had_error = state.error ~= nil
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

local function form_field_id(key: string): string
	return "main.task-form-fields.field-" .. key .. "." .. key
end

local function list_field_id(key: string): string
	return "main.task-form-fields.additional-fields.list-" .. key .. ".entry-row.entry"
end

local function start_create(state: State, cx: BlockCx, status: string?, preset_milestone: string?)
	if not can_write(state) then
		return
	end
	state.detail = nil
	state.picker = nil
	local form = new_form("create", status, nil, status_options(state, true, status))
	if preset_milestone and preset_milestone ~= "" then
		replace_form_value(form, "milestone", preset_milestone)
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

local function submit_move(state: State, id: string, destination: string)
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
		move = { id = id, title = from.tasks[location.row].title, from = from.label, to = target.label },
		finish = function(message)
			if message then
				for live in boards[root] or {} do
					live.move_error = { id = id, message = message }
				end
				render_checkout(root)
			end
			reconcile(root)
		end,
	})
	render_checkout(root)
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
	local title, description, due_date, clear_due, err = milestones.validate_form(form)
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
			tasks_view = "board",
			list_scope = "active",
			scope_loading = false,
			scope_revision = 0,
			list_collapsed = {},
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

		local executable = resolve_executable()
		if not executable then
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
		elseif state.picker then
			return { main = views.picker_view(state.picker) }
		end
		local detail = state.detail
		local drawer = detail and views.uses_detail_panel(state, cx)
		local main = if detail and not drawer then views.details_view(state, view_deps, detail, false)
			elseif state.mode == "milestones" then views.milestones_view(state, view_deps, detail)
			else views.board_view(state, view_deps, cx, detail)
		return {
			main = main,
			layer = if detail and drawer then ui.col({ views.details_view(state, view_deps, detail, true) }) else nil,
		}
	end,
	key = function(state, key, cx)
		local m_form = state.milestone_form
		if m_form then
			if m_form.saving then
				return false
			elseif key.name == "escape" then
				state.milestone_form = nil
				cx:frame({ { "focus", tern.json.null } })
			elseif key.name == "enter" and ((key.ctrl or key.meta) or m_form.focused ~= "description") then
				submit_milestone_form(state, cx)
			else
				local draft = if m_form.focused == "title" then m_form.title
					elseif m_form.focused == "description" then m_form.description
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
				elseif key.name == "enter" and not field_multiline(form, form.focused) then
					if form.takeover_revision then
						form.error = "Review the assignment change and click Confirm assignment change to save."
					else
						submit_form(state, cx)
					end
				elseif field then
					if key.text ~= nil or key.name == "backspace" or key.name == "delete"
						or (key.name == "enter" and field_multiline(form, form.focused))
					then
						form.takeover_revision = nil
					end
					return input.key(field, key, field_multiline(form, form.focused))
				else
					return false
				end
			end
			return true
		end
		if key.ctrl or key.alt or key.meta then
			return false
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
		if key.name == "/" and not state.detail then
			state.search_focused = true
			cx:frame({ { "focus", "main.filter-bar.right.search-wrap.search" } })
			return true
		elseif key.name == "n" then
			if state.mode == "milestones" then
				start_milestone_create(state, cx)
			else
				start_create(state, cx)
			end
			return true
		elseif key.name == "m" and state.mode == "tasks" and state.tasks_view == "board" then
			start_move(state)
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
		elseif state.mode ~= "tasks" or state.tasks_view ~= "board" or not column then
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
		if state.milestone_form then
			local m_form = state.milestone_form
			local field_key = if type(ev.id) == "string" then string.match(ev.id, "%.field%-([%w_]+)%.") else nil
			local draft = if field_key == "title" then m_form.title
				elseif field_key == "description" then m_form.description
				elseif field_key == "due_date" then m_form.due_date
				else nil
			if ev.ev == "edit" and draft and not m_form.saving then
				m_form.focused = field_key :: any
				input.edit(draft, ev, field_key == "description")
				m_form.error = nil
			elseif ev.ev == "focus" and draft then
				m_form.focused = field_key :: any
				cx:frame({ { "focus", ev.id } })
			elseif ev.ev == "action" then
				if ev.act == "submit-milestone-form" then
					submit_milestone_form(state, cx)
				elseif ev.act == "cancel-milestone-form" and not m_form.saving then
					state.milestone_form = nil
					cx:frame({ { "focus", tern.json.null } })
				elseif ev.act == "dismiss-milestone-form-error" then
					m_form.error = nil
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
				input.edit(list_draft, ev, false)
				form.error = nil
			elseif ev.ev == "focus" and list_draft then
				form.focused = "item:" .. (list_key :: string)
				cx:frame({ { "focus", ev.id } })
			elseif ev.ev == "edit" and field and form.phase ~= "writing" then
				form.takeover_revision = nil
				form.focused = field_key :: string
				input.edit(field, ev, field_multiline(form, field_key :: string))
				form.error = nil
			elseif ev.ev == "focus" and (field or field_key == "status") then
				form.focused = field_key :: string
				cx:frame({ { "focus", ev.id } })
			elseif ev.ev == "change" and field_key and type(ev.value) == "string" and form.phase ~= "writing" then
				form.takeover_revision = nil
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
				elseif ev.act == "toggle-more" and form.phase ~= "writing" then
					local focused_key = string.match(form.focused, "^item:(.+)$") or form.focused
					if form.more and field_advanced(form, focused_key) then
						form.focused = "title"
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
		if ev.ev == "edit" and type(ev.id) == "string" and string.match(ev.id, "%.search$") then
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
			if ev.act == "clear" and type(ev.id) == "string" and string.match(ev.id, "%.search$") then
				state.search_draft = { text = "", cursor = 0 }
				state.filters.query = ""
				rebuild_columns(state)
				return
			elseif ev.act == "toggle-ready-filter" then
				state.filters.ready_only = not state.filters.ready_only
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
			elseif ev.act == "mode-tasks" then
				state.mode = "tasks"
				state.milestone_confirm = nil
				state.milestone_error = nil
				state.search_focused = false
			elseif ev.act == "view-list" then
				state.mode = "tasks"
				state.tasks_view = "list"
				state.search_focused = false
				if state.list_scope ~= "active" then
					load_scope_tasks(state, cx, state.list_scope)
				end
			elseif ev.act == "view-board" then
				cancel_scope_load(state)
				state.mode = "tasks"
				state.tasks_view = "board"
				state.search_focused = false
			elseif ev.act == "view-flow" then
				cancel_scope_load(state)
				state.mode = "tasks"
				state.tasks_view = "flow"
				state.search_focused = false
			elseif ev.act == "open-task" and type(ev.value) == "string" then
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
				state.mode = "milestones"
				state.detail = nil
				state.picker = nil
				state.search_focused = false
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
				local index = tonumber(string.match(ev.id, "^main%.columns%.column%-(%d+)%.tasks$"))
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
				local index = tonumber(string.match(ev.id, "^main%.columns%.column%-(%d+)"))
				local column = index and state.columns[index]
				local id = item_id(ev.item)
				if id and column then
					submit_move(state, id, column.label)
				end
			elseif ev.act == "refresh" and not state.detail then
				refresh(state, cx)
			elseif ev.act == "dismiss-move-error" then
				state.move_error = nil
			elseif ev.act == "retry-detail" and state.detail then
				open_details(state, cx, state.detail.task.id)
			end
		elseif (ev.ev == "select" or ev.ev == "activate") and type(ev.item) == "string"
			and (not state.detail or views.uses_detail_panel(state, cx))
		then
			if ev.id == "main.status-tabs" then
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

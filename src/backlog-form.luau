--!strict

local data = require("./backlog-data")
local input = require("./text-draft")
local merge = require("./backlog-merge")
local session = require("./backlog-session")

type Details = data.Details

export type Suggestion = { value: string, label: string, meta: string? }
export type SuggestSources = {
	labels: { string },
	assignees: { string },
	milestones: { data.Milestone },
	tasks: { data.Task },
	exclude_task_id: string?,
}

export type TaskForm = {
	mode: "create" | "edit",
	id: string?,
	takeover_revision: string?,
	status: string?,
	status_options: { any },
	original: Details?,
	conflicts: { [string]: boolean },
	fields: { [string]: input.Draft },
	item_inputs: { [string]: input.Draft },
	focused: string,
	focused_id: string?,
	more: boolean,
	select_open: { [string]: boolean },
	select_active: { [string]: string },
	suggest_field: string?,
	suggest_index: number,
	suggest_browse: boolean?,
	date_picker: { year: number, month: number }?,
	as_draft: boolean,
	leave_unassigned: boolean,
	phase: session.Phase,
	error: string?,
	detail_refresh_error: string?,
	question_outcome_uncertain: boolean?,
	write_outcome_uncertain: string?,
	draft_matches: { string }?,
	draft_checking: boolean?,
	draft_check_error: string?,
	question_attempt: session.AppendAttempt?,
	comment_attempt: session.AppendAttempt?,
	partial_dod_pending: boolean?,
	removed: boolean?,
}

local SUGGEST_FIELDS: { [string]: boolean } = {
	labels = true,
	assignees = true,
	milestone = true,
	dependencies = true,
	parentTaskId = true,
}

local MULTI_SUGGEST_FIELDS: { [string]: boolean } = {
	labels = true,
	assignees = true,
	dependencies = true,
}

local function is_suggest_field(key: string): boolean
	return SUGGEST_FIELDS[key] == true
end

local function is_multi_suggest(key: string): boolean
	return MULTI_SUGGEST_FIELDS[key] == true
end

local function utf16_offsets(text: string): ({ [number]: number }, number)
	local bytes = { [0] = 1 }
	local length = 0
	for byte, code in utf8.codes(text) do
		bytes[length] = byte
		length += if code > 0xFFFF then 2 else 1
	end
	bytes[length] = #text + 1
	return bytes, length
end

local function token_at_cursor(text: string, cursor: number, multi: boolean): (string, number, number, { [string]: boolean })
	local _, total = utf16_offsets(text)
	if not multi then
		return data.trim(text), 0, total, {}
	end
	local clamped = math.clamp(cursor, 0, total)
	local segs: { { start_u: number, end_u: number, raw: string } } = {}
	local seg_start = 0
	local units = 0
	local buf = {}
	for _, code in utf8.codes(text) do
		local width = if code > 0xFFFF then 2 else 1
		if code == 44 then -- ','
			table.insert(segs, { start_u = seg_start, end_u = units, raw = table.concat(buf) })
			table.clear(buf)
			seg_start = units + 1
		else
			table.insert(buf, utf8.char(code))
		end
		units += width
	end
	table.insert(segs, { start_u = seg_start, end_u = units, raw = table.concat(buf) })
	local active_idx = #segs
	for i, seg in segs do
		if clamped >= seg.start_u and clamped <= seg.end_u then
			active_idx = i
			break
		end
	end
	local used: { [string]: boolean } = {}
	for i, seg in segs do
		if i ~= active_idx then
			local trimmed = data.trim(seg.raw)
			if trimmed ~= "" then
				used[string.lower(trimmed)] = true
			end
		end
	end
	local active = segs[active_idx]
	return data.trim(active.raw), active.start_u, active.end_u, used
end

local function is_exact_known(key: string, token: string, sources: SuggestSources): boolean
	if token == "" then
		return false
	end
	local needle = string.lower(token)
	if key == "labels" then
		for _, label in sources.labels do
			if string.lower(label) == needle then return true end
		end
	elseif key == "assignees" then
		local bare_n = string.gsub(needle, "^@", "")
		for _, a in sources.assignees do
			if string.lower(a) == needle or string.lower(string.gsub(a, "^@", "")) == bare_n then return true end
		end
	elseif key == "milestone" then
		for _, ms in sources.milestones do
			if string.lower(ms.id) == needle or string.lower(ms.title) == needle then return true end
		end
	elseif key == "dependencies" or key == "parentTaskId" then
		for _, task in sources.tasks do
			if string.lower(task.id) == needle then return true end
		end
	end
	return false
end

local function apply_suggestion(draft: input.Draft, value: string, multi: boolean, append_token: boolean?)
	if not multi then
		draft.text = value
		draft.cursor = input.length(value)
		draft.anchor = nil
		return
	end
	if append_token then
		local trimmed = data.trim(draft.text)
		local next_text = if trimmed == "" then value
			elseif string.sub(trimmed, -1) == "," then (trimmed .. " " .. value)
			else (trimmed .. ", " .. value)
		draft.text = next_text
		draft.cursor = input.length(next_text)
		draft.anchor = nil
		return
	end
	local _, start_u, end_u = token_at_cursor(draft.text, draft.cursor, true)
	local bytes = utf16_offsets(draft.text)
	local start_byte = bytes[start_u] or 1
	local end_byte = bytes[end_u] or (#draft.text + 1)
	local insertion = if start_u > 0 then (" " .. value) else value
	draft.text = string.sub(draft.text, 1, start_byte - 1) .. insertion .. string.sub(draft.text, end_byte)
	draft.cursor = start_u + input.length(insertion)
	draft.anchor = nil
end

local function match_rank(needle: string, primary: string, secondary: string?): number?
	if needle == "" then
		return 0
	end
	local p = string.lower(primary)
	local s = if secondary then string.lower(secondary) else nil
	local p_pos = string.find(p, needle, 1, true)
	local s_pos = if s then string.find(s, needle, 1, true) else nil
	if p_pos == 1 or s_pos == 1 then
		return 0
	elseif p_pos or s_pos then
		return 1
	end
	return nil
end

local function build_suggestions(key: string, draft: input.Draft, sources: SuggestSources, browse: boolean?): ({ Suggestion }, string, boolean)
	local multi = is_multi_suggest(key)
	local raw_query, _, _, used = token_at_cursor(draft.text, draft.cursor, multi)
	local append_token = false
	local query = raw_query
	if browse and raw_query ~= "" and is_exact_known(key, raw_query, sources) then
		query = ""
		if multi then
			used[string.lower(raw_query)] = true
			append_token = true
		end
	end
	local needle = string.lower(query)
	local ranked: { { rank: number, item: Suggestion, order: number } } = {}
	local order = 0
	local function add(rank: number?, value: string, label: string, meta: string?)
		if not rank then
			return
		end
		order += 1
		table.insert(ranked, { rank = rank, item = { value = value, label = label, meta = meta }, order = order })
	end

	if key == "labels" then
		for _, label in sources.labels do
			if not used[string.lower(label)] then
				add(match_rank(needle, label, nil), label, label, nil)
			end
		end
	elseif key == "assignees" then
		local bare_needle = string.gsub(needle, "^@", "")
		local bare_used: { [string]: boolean } = {}
		for token in used do
			bare_used[string.gsub(token, "^@", "")] = true
		end
		for _, assignee in sources.assignees do
			local lower = string.lower(assignee)
			local bare = string.gsub(assignee, "^@", "")
			local bare_lower = string.lower(bare)
			if not used[lower] and not bare_used[bare_lower] then
				add(match_rank(bare_needle, bare, assignee), assignee, assignee, nil)
			end
		end
	elseif key == "milestone" then
		for _, ms in sources.milestones do
			add(match_rank(needle, ms.title, ms.id), ms.id, ms.title, ms.id)
		end
	elseif key == "dependencies" or key == "parentTaskId" then
		local excluded = if sources.exclude_task_id then string.lower(sources.exclude_task_id) else nil
		for _, task in sources.tasks do
			local tid = string.lower(task.id)
			if tid ~= excluded and not used[tid] then
				add(match_rank(needle, task.id, task.title), task.id, task.title, task.id .. " · " .. task.status)
			end
		end
	end

	table.sort(ranked, function(a, b)
		if a.rank ~= b.rank then
			return a.rank < b.rank
		end
		return a.order < b.order
	end)
	local out: { Suggestion } = {}
	local limit = math.min(#ranked, 8)
	for i = 1, limit do
		table.insert(out, ranked[i].item)
	end
	return out, query, append_token
end

local function make_suggest_sources(
	labels: { any },
	assignees: { any },
	milestones: { data.Milestone },
	all_tasks: { data.Task },
	completed_tasks: { data.Task }?,
	exclude_task_id: string?
): SuggestSources
	local seen: { [string]: boolean } = {}
	local tasks: { data.Task } = {}
	local seen_l: { [string]: boolean } = {}
	local out_labels: { string } = {}
	local seen_a: { [string]: boolean } = {}
	local out_assignees: { string } = {}
	local function add_str(list: { string }, map: { [string]: boolean }, raw: any)
		local v = if type(raw) == "string" then raw
			elseif type(raw) == "table" and type(raw.value) == "string" then raw.value
			else ""
		v = data.trim(v)
		if v == "" or string.sub(v, 1, 2) == "__" then
			return
		end
		local k = string.lower(v)
		if not map[k] then
			map[k] = true
			table.insert(list, v)
		end
	end
	for _, raw in labels do add_str(out_labels, seen_l, raw) end
	for _, raw in assignees do add_str(out_assignees, seen_a, raw) end
	local function add_task(task: data.Task)
		local k = string.lower(task.id)
		if not seen[k] then
			seen[k] = true
			table.insert(tasks, task)
			for _, l in task.labels or {} do add_str(out_labels, seen_l, l) end
			for _, a in task.assignees or {} do add_str(out_assignees, seen_a, a) end
		end
	end
	for _, task in all_tasks do add_task(task) end
	if completed_tasks then
		for _, task in completed_tasks do add_task(task) end
	end
	table.sort(out_labels)
	table.sort(out_assignees)
	return {
		labels = out_labels,
		assignees = out_assignees,
		milestones = milestones,
		tasks = tasks,
		exclude_task_id = exclude_task_id,
	}
end

local LIST_FIELD_KEYS = { "references", "documentation", "decisions", "modifiedFiles" }

local function build_field_specs(mode: string): { any }
	local fields = {
		{ key = "title", label = "Title", placeholder = "Task title", multiline = false, advanced = false },
		{ key = "description", label = "Description", placeholder = "Why this task exists and useful context", multiline = true, advanced = false },
		{ key = "type", label = "Type", placeholder = "Select a type", options = { { value = "", label = "No type" }, "bug", "feature", "enhancement", "task", "chore", "docs", "spike" }, multiline = false, advanced = false },
		{ key = "priority", label = "Priority", placeholder = "Select a priority", options = { "High", "Medium", "Low" }, multiline = false, advanced = false },
		{ key = "labels", label = "Labels", placeholder = "Comma-separated labels", multiline = false, advanced = false },
		{ key = "assignees", label = "Assignees", placeholder = "@name, @name", multiline = false, advanced = false },
		{ key = "milestone", label = "Milestone", placeholder = "Milestone ID or title", multiline = false, advanced = false },
		{ key = "dueDate", label = "Due date", placeholder = "YYYY-MM-DD", multiline = false, advanced = false },
		{ key = "dependencies", label = "Dependencies", placeholder = "Task IDs, comma-separated", multiline = false, advanced = false },
		{ key = "references", label = "References", placeholder = "Groma ID, URL, or file path", multiline = true, advanced = true },
		{ key = "documentation", label = "Documentation", placeholder = "Documentation ID, URL, or path", multiline = true, advanced = true },
		{ key = "decisions", label = "Decisions", placeholder = "Decision ID", multiline = true, advanced = true },
		{ key = "modifiedFiles", label = "Modified files", placeholder = "Project-relative file path", multiline = true, advanced = true },
		{ key = "acceptanceCriteria", label = "Acceptance criteria", placeholder = "One criterion per line. Use - [x] or - [ ] to set its check state.", multiline = true, advanced = true },
		{ key = "definitionOfDone", label = "Definition of done", placeholder = "One item per line. Use - [x] or - [ ] to set its check state.", multiline = true, advanced = true },
		{ key = "implementationPlan", label = "Implementation plan", placeholder = "Plan", multiline = true, advanced = true },
		{ key = "implementationNotes", label = "Implementation notes", placeholder = "Notes", multiline = true, advanced = true },
		{ key = "finalSummary", label = "Final summary", placeholder = "Completion summary", multiline = true, advanced = true },
	}
	if mode == "create" then
		table.insert(fields, 8, { key = "parentTaskId", label = "Parent task", placeholder = "Parent task ID", multiline = false, advanced = true })
	else
		table.insert(fields, { key = "question", label = "Questions & Answers", placeholder = "Ask a question about this task…", multiline = true, advanced = true })
		table.insert(fields, { key = "comment", label = "Comments", placeholder = "Add a comment…", multiline = true, advanced = true })
	end
	return fields
end

local FIELD_SPECS = {
	create = build_field_specs("create"),
	edit = build_field_specs("edit"),
}

local function field_specs(mode: string): { any }
	return if mode == "create" then FIELD_SPECS.create else FIELD_SPECS.edit
end

local function scalar_text(value: any): string
	if type(value) == "string" then
		return value
	elseif type(value) == "number" then
		return tostring(value)
	elseif type(value) == "table" then
		for _, key in { "id", "path", "url", "reference", "title", "name" } do
			if type(value[key]) == "string" then
				return value[key]
			end
		end
	end
	return ""
end

local function list_text(items: { any }?): string
	local lines = {}
	for _, item in items or {} do
		local value = scalar_text(item)
		if data.trim(value) ~= "" then
			table.insert(lines, value)
		end
	end
	return table.concat(lines, "\n")
end

local checklist_text = merge.checklist_text
local parse_checklist = merge.parse_checklist

local function field_values(detail: Details?): { [string]: string }
	local task = detail
	if not task then
		return {}
	end
	return {
		title = task.title,
		description = task.description or "",
		type = task.type or "",
		priority = task.priority or "",
		assignees = table.concat(task.assignees or {}, ", "),
		milestone = scalar_text(task.milestone),
		dueDate = task.dueDate or "",
		labels = table.concat(task.labels or {}, ", "),
		parentTaskId = task.parentTaskId or "",
		dependencies = table.concat(task.dependencies, ", "),
		references = table.concat(task.references or {}, "\n"),
		documentation = list_text(task.documentation),
		decisions = list_text(task.decisions),
		modifiedFiles = table.concat(task.modifiedFiles or {}, "\n"),
		acceptanceCriteria = checklist_text(task.acceptanceCriteria),
		definitionOfDone = checklist_text(task.definitionOfDone),
		implementationPlan = task.implementationPlan or "",
		implementationNotes = task.implementationNotes or "",
		finalSummary = task.finalSummary or "",
		question = "",
		comment = "",
	}
end

local function replace_value(form: TaskForm, key: string, value: string)
	if key == "status" then
		form.status = value
	else
		local field = form.fields[key]
		if field then
			field.text = value
			field.cursor = input.length(value)
			field.anchor = nil
		end
	end
	form.select_open[key] = nil
	form.select_active[key] = nil
	if form.suggest_field == key then
		form.suggest_field = nil
		form.suggest_index = 1
		form.suggest_browse = false
	end
	if key == "dueDate" then
		form.date_picker = nil
	end
end

local function checklist_texts_match(left: string, right: string): boolean
	local left_items = parse_checklist(left)
	local right_items = parse_checklist(right)
	if #left_items ~= #right_items then
		return false
	end
	for index, item in left_items do
		if right_items[index].text ~= item.text then
			return false
		end
	end
	return true
end

local function merge_refresh(form: TaskForm, refreshed: Details, partial_save: boolean?)
	local original = form.original
	if not original then
		return
	end
	local previous_values = field_values(original)
	local refreshed_values = field_values(refreshed)
	local context: merge.Context = { id = refreshed.id, dependencies = refreshed.dependencies }
	local saved_changed = false
	local retain_dod_checks = partial_save == true or form.partial_dod_pending == true

	local function merge_value(key: string, previous: string, draft: string, saved: string)
		if merge.normalize(key, previous, context, saved) ~= merge.normalize(key, saved, context, saved) then
			saved_changed = true
		end
		if retain_dod_checks and key == "definitionOfDone" and checklist_texts_match(draft, saved) then
			-- Step 1 already committed the DoD text; keep the user's pending check states as retryable.
			form.conflicts[key] = nil
			return
		end
		local value, conflict = merge.field(key, previous, draft, saved, form.conflicts[key], context)
		form.conflicts[key] = if conflict then true else nil
		if value ~= draft then replace_value(form, key, value) end
	end

	for key, field in form.fields do
		merge_value(key, previous_values[key] or "", field.text, refreshed_values[key] or "")
	end
	merge_value("status", original.status, form.status or original.status, refreshed.status)
	form.original = refreshed
	form.partial_dod_pending = nil
	-- Keep takeover_revision intact when the pre-save refresh matches the task the user confirmed.
	if saved_changed or next(form.conflicts) ~= nil then
		form.takeover_revision = nil
	end
end

local function use_saved_conflicts(form: TaskForm)
	local original = form.original
	if not original then
		return
	end
	local saved_values = field_values(original)
	for key in form.conflicts do
		replace_value(form, key, if key == "status" then original.status else (saved_values[key] or ""))
	end
	form.conflicts = {}
	form.error = nil
	form.takeover_revision = nil
end

local function new_form(mode: "create" | "edit", status: string?, detail: Details?, status_options: { any }): TaskForm
	local values = field_values(detail)
	local fields: { [string]: input.Draft } = {}
	local item_inputs: { [string]: input.Draft } = {}
	for _, spec in field_specs(mode) do
		local text = values[spec.key] or ""
		fields[spec.key] = { text = text, cursor = input.length(text) }
	end
	for _, key in LIST_FIELD_KEYS do
		item_inputs[key] = { text = "", cursor = 0 }
	end
	return {
		mode = mode,
		id = if detail then detail.id else nil,
		takeover_revision = nil,
		status = if mode == "edit" and detail then detail.status else (status or ""),
		status_options = status_options,
		original = detail,
		conflicts = {},
		fields = fields,
		item_inputs = item_inputs,
		focused = "title",
		focused_id = nil,
		more = false,
		select_open = {},
		select_active = {},
		suggest_field = nil,
		suggest_index = 1,
		suggest_browse = false,
		date_picker = nil,
		as_draft = false,
		leave_unassigned = false,
		phase = "editing",
	}
end

local function field_text(form: TaskForm, key: string): string
	local field = form.fields[key]
	return if field then field.text else ""
end

local function field_multiline(form: TaskForm, key: string): boolean
	for _, spec in field_specs(form.mode) do
		if spec.key == key then
			return spec.multiline
		end
	end
	return false
end

local function field_advanced(form: TaskForm, key: string): boolean
	for _, spec in field_specs(form.mode) do
		if spec.key == key then
			return spec.advanced
		end
	end
	return false
end

local function select_options_for(form: TaskForm, key: string): { any }?
	if key == "status" then
		return form.status_options
	end
	for _, spec in field_specs(form.mode) do
		if spec.key == key and spec.options then
			return spec.options :: { any }
		end
	end
	return nil
end

local function choice_value(option: any): string
	if type(option) == "string" then
		return option
	elseif type(option) == "table" and type(option.value) == "string" then
		return option.value
	end
	return ""
end

local function choice_index(options: { any }, value: string): number
	for index, option in options do
		if choice_value(option) == value then
			return index
		end
	end
	return 1
end

local function initial_choice(options: { any }, current: string): string
	for _, option in options do
		local value = choice_value(option)
		if string.lower(value) == string.lower(current) then
			return value
		end
	end
	return choice_value(options[1])
end

local function with_current_option(options: { any }, current: string): { any }
	if current == "" then
		return options
	end
	local lower = string.lower(current)
	for _, option in options do
		if string.lower(choice_value(option)) == lower then
			return options
		end
	end
	local copy = table.clone(options)
	table.insert(copy, current)
	return copy
end

local function append_option(args: { string }, name: string, value: string)
	table.insert(args, name .. "=" .. value)
end

local function append_empty_option(args: { string }, name: string)
	table.insert(args, name)
	table.insert(args, "")
end

local split_values = merge.split_entries

local function write_list_values(form: TaskForm, key: string, values: { string })
	local field = form.fields[key]
	if field then
		field.text = table.concat(values, "\n")
		field.cursor = input.length(field.text)
		field.anchor = nil
	end
end

local function add_list_item(form: TaskForm, key: string): boolean
	local draft = form.item_inputs[key]
	local value = draft and data.trim(draft.text) or ""
	if value == "" then
		return false
	end
	local values = split_values(field_text(form, key))
	table.insert(values, value)
	write_list_values(form, key, values)
	draft.text = ""
	draft.cursor = 0
	draft.anchor = nil
	form.error = nil
	return true
end

local function remove_list_item(form: TaskForm, key: string, index: number)
	local values = split_values(field_text(form, key))
	if index < 1 or index > #values then
		return
	end
	table.remove(values, index)
	write_list_values(form, key, values)
	form.error = nil
end

local function commit_pending_list_items(form: TaskForm)
	for _, key in LIST_FIELD_KEYS do
		add_list_item(form, key)
	end
end

local function add_values(args: { string }, flag: string, values: { string })
	for _, value in values do
		append_option(args, flag, value)
	end
end

local function same_values(left: { string }, right: { string }): boolean
	if #left ~= #right then
		return false
	end
	for index, value in left do
		if right[index] ~= value then
			return false
		end
	end
	return true
end

local function checklist_values(items: { data.ChecklistItem }): { string }
	local values = {}
	for _, item in items do
		table.insert(values, item.text)
	end
	return values
end

local function create_options(form: TaskForm): ({ string }?, string?)
	local options = {}
	local title = data.trim(field_text(form, "title"))
	if title == "" then
		return nil, "Enter a task title."
	end
	local description = field_text(form, "description")
	if data.trim(description) ~= "" then append_option(options, "--description", description) end
	local task_type = data.trim(field_text(form, "type"))
	if task_type ~= "" then append_option(options, "--type", task_type) end
	local priority = data.trim(field_text(form, "priority"))
	if priority ~= "" then append_option(options, "--priority", priority) end
	local assignees = split_values(field_text(form, "assignees"), true)
	if #assignees > 0 then
		add_values(options, "--assignee", assignees)
	elseif form.leave_unassigned then
		append_empty_option(options, "--assignee")
	end
	local milestone = data.trim(field_text(form, "milestone"))
	if milestone ~= "" then append_option(options, "--milestone", milestone) end
	local due_date = data.trim(field_text(form, "dueDate"))
	if due_date ~= "" then append_option(options, "--due-date", due_date) end
	add_values(options, "--label", split_values(field_text(form, "labels"), true))
	local parent = data.trim(field_text(form, "parentTaskId"))
	if parent ~= "" then append_option(options, "--parent", parent) end
	add_values(options, "--dep", split_values(field_text(form, "dependencies"), true))
	add_values(options, "--ref", split_values(field_text(form, "references")))
	add_values(options, "--doc", split_values(field_text(form, "documentation")))
	add_values(options, "--decision", split_values(field_text(form, "decisions")))
	add_values(options, "--modified-file", split_values(field_text(form, "modifiedFiles")))
	local ac = parse_checklist(field_text(form, "acceptanceCriteria"))
	local dod = parse_checklist(field_text(form, "definitionOfDone"))
	for _, item in ac do
		if item.checked then return nil, "New acceptance criteria start unchecked. Remove [x] from the create form." end
		append_option(options, "--ac", item.text)
	end
	for _, item in dod do
		if item.checked then return nil, "New definition of done items start unchecked. Remove [x] from the create form." end
		append_option(options, "--dod", item.text)
	end
	if #dod > 0 then
		table.insert(options, "--no-dod-defaults")
	end
	local plan = field_text(form, "implementationPlan")
	local notes = field_text(form, "implementationNotes")
	local summary = field_text(form, "finalSummary")
	if data.trim(plan) ~= "" then append_option(options, "--plan", plan) end
	if data.trim(notes) ~= "" then append_option(options, "--notes", notes) end
	if data.trim(summary) ~= "" then append_option(options, "--final-summary", summary) end
	if form.as_draft then table.insert(options, "--draft") end
	return options, nil
end

local function edit_options(form: TaskForm): ({ string }?, string?, { string }?)
	local original = form.original
	if not original then
		return nil, "Task details are unavailable. Reload the task and try again."
	end
	local options = {}
	local follow_up: { string } = {}
	local context: merge.Context = { id = original.id, dependencies = original.dependencies }
	local title = merge.normalize("title", field_text(form, "title"), context)
	if title == "" then return nil, "Enter a task title." end
	local status = data.trim(form.status or original.status)
	if merge.normalize("status", status, context) ~= merge.normalize("status", original.status, context) then
		if status == "" then return nil, "Choose a task status." end
		append_option(options, "--status", status)
	end
	if title ~= merge.normalize("title", original.title, context) then append_option(options, "--title", title) end
	local description = merge.normalize("description", field_text(form, "description"), context)
	if description ~= merge.normalize("description", original.description or "", context) then
		if description == "" then append_empty_option(options, "--description") else append_option(options, "--description", description) end
	end
	local task_type = merge.normalize("type", field_text(form, "type"), context)
	if task_type ~= merge.normalize("type", original.type or "", context) then
		if task_type == "" then append_empty_option(options, "--type") else append_option(options, "--type", task_type) end
	end
	local priority = data.trim(field_text(form, "priority"))
	if merge.normalize("priority", priority, context) ~= merge.normalize("priority", original.priority or "", context) then
		if priority == "" then return nil, "Choose High, Medium, or Low. Backlog.md does not provide a priority clear flag." end
		append_option(options, "--priority", priority)
	end
	local assignees = split_values(field_text(form, "assignees"), true)
	if not same_values(assignees, original.assignees or {}) then
		if #assignees == 0 then table.insert(options, "--clear-assignees") else add_values(options, "--assignee", assignees) end
	end
	local milestone = merge.normalize("milestone", field_text(form, "milestone"), context)
	local old_milestone = merge.normalize("milestone", scalar_text(original.milestone), context)
	if milestone ~= old_milestone then
		if milestone == "" then table.insert(options, "--clear-milestone") else append_option(options, "--milestone", milestone) end
	end
	local due_date = merge.normalize("dueDate", field_text(form, "dueDate"), context)
	if due_date ~= merge.normalize("dueDate", original.dueDate or "", context) then
		if due_date == "" then table.insert(options, "--clear-due-date") else append_option(options, "--due-date", due_date) end
	end
	local labels = split_values(field_text(form, "labels"), true)
	if not same_values(labels, original.labels or {}) then
		if #labels == 0 then table.insert(options, "--clear-labels") else add_values(options, "--label", labels) end
	end
	local dependencies = merge.normalize_dependencies(field_text(form, "dependencies"), context)
	local old_dependencies = merge.normalize_dependencies(table.concat(original.dependencies, ", "), context)
	if not same_values(dependencies, old_dependencies) then
		if #dependencies == 0 then table.insert(options, "--clear-deps") else add_values(options, "--dep", dependencies) end
	end
	local references = split_values(field_text(form, "references"))
	if not same_values(references, original.references or {}) then
		if #references == 0 then table.insert(options, "--clear-refs") else add_values(options, "--ref", references) end
	end
	local documentation = split_values(field_text(form, "documentation"))
	local old_documentation = split_values(list_text(original.documentation))
	if not same_values(documentation, old_documentation) then
		if #documentation == 0 then table.insert(options, "--clear-docs") else add_values(options, "--doc", documentation) end
	end
	local decisions = split_values(field_text(form, "decisions"))
	local old_decisions = split_values(list_text(original.decisions))
	if not same_values(decisions, old_decisions) then
		if #decisions == 0 then table.insert(options, "--clear-decisions") else add_values(options, "--decision", decisions) end
	end
	local modified_files = split_values(field_text(form, "modifiedFiles"))
	if not same_values(modified_files, original.modifiedFiles or {}) then
		if #modified_files == 0 then table.insert(options, "--clear-modified-files") else add_values(options, "--modified-file", modified_files) end
	end

	local acceptance = parse_checklist(field_text(form, "acceptanceCriteria"))
	local old_acceptance = original.acceptanceCriteria
	local acceptance_changed = not same_values(checklist_values(acceptance), checklist_values(old_acceptance))
	if acceptance_changed then
		for index = #old_acceptance, 1, -1 do
			table.insert(options, "--remove-ac=" .. tostring(index))
		end
		for _, item in acceptance do
			append_option(options, "--ac", item.text)
		end
		for index, item in acceptance do
			if item.checked then
				table.insert(options, "--check-ac=" .. tostring(index))
			end
		end
	else
		for index, item in acceptance do
			local old = old_acceptance[index]
			if not old or old.checked ~= item.checked then
				table.insert(options, (if item.checked then "--check-ac=" else "--uncheck-ac=") .. tostring(index))
			end
		end
	end

	local definition = parse_checklist(field_text(form, "definitionOfDone"))
	local old_definition = original.definitionOfDone
	local definition_changed = not same_values(checklist_values(definition), checklist_values(old_definition))
	if definition_changed then
		for index = #old_definition, 1, -1 do
			table.insert(options, "--remove-dod=" .. tostring(index))
		end
		for _, item in definition do
			append_option(options, "--dod", item.text)
		end
		-- Backlog.md 2.0.6 resets check state when replacing DoD items in one command.
		for index, item in definition do
			if item.checked then
				table.insert(follow_up, "--check-dod=" .. tostring(index))
			end
		end
	else
		for index, item in definition do
			local old = old_definition[index]
			if not old or old.checked ~= item.checked then
				table.insert(options, (if item.checked then "--check-dod=" else "--uncheck-dod=") .. tostring(index))
			end
		end
	end

	local plan = merge.normalize("implementationPlan", field_text(form, "implementationPlan"), context)
	if plan ~= merge.normalize("implementationPlan", original.implementationPlan or "", context) then
		if plan == "" then append_empty_option(options, "--plan") else append_option(options, "--plan", plan) end
	end
	local notes = merge.normalize("implementationNotes", field_text(form, "implementationNotes"), context)
	if notes ~= merge.normalize("implementationNotes", original.implementationNotes or "", context) then
		if notes == "" then append_empty_option(options, "--notes") else append_option(options, "--notes", notes) end
	end
	local summary = merge.normalize("finalSummary", field_text(form, "finalSummary"), context)
	if summary ~= merge.normalize("finalSummary", original.finalSummary or "", context) then
		if summary == "" then table.insert(options, "--clear-final-summary") else append_option(options, "--final-summary", summary) end
	end
	local comment = field_text(form, "comment")
	if data.trim(comment) ~= "" then append_option(options, "--comment", comment) end
	return options, nil, if #follow_up > 0 then follow_up else nil
end

local function takeover_revision(message: string): string?
	local revision = string.match(message, "%-%-take%-over%s*=?%s*<([^>]+)>")
		or string.match(message, "%-%-take%-over%s*=?%s*([^%s,;]+)")
	if not revision then
		return nil
	end
	revision = string.gsub(revision, "[%),;:.]+$", "")
	if revision == "" or string.lower(revision) == "revision" then
		return nil
	end
	return revision
end

return {
	LIST_FIELD_KEYS = LIST_FIELD_KEYS,
	field_specs = field_specs,
	scalar_text = scalar_text,
	list_text = list_text,
	checklist_text = checklist_text,
	parse_checklist = parse_checklist,
	field_values = field_values,
	replace_value = replace_value,
	merge_refresh = merge_refresh,
	use_saved_conflicts = use_saved_conflicts,
	new_form = new_form,
	field_text = field_text,
	field_multiline = field_multiline,
	field_advanced = field_advanced,
	select_options_for = select_options_for,
	choice_value = choice_value,
	choice_index = choice_index,
	initial_choice = initial_choice,
	with_current_option = with_current_option,
	split_values = split_values,
	add_list_item = add_list_item,
	remove_list_item = remove_list_item,
	commit_pending_list_items = commit_pending_list_items,
	create_options = create_options,
	edit_options = edit_options,
	takeover_revision = takeover_revision,
	is_suggest_field = is_suggest_field,
	is_multi_suggest = is_multi_suggest,
	token_at_cursor = token_at_cursor,
	apply_suggestion = apply_suggestion,
	build_suggestions = build_suggestions,
	make_suggest_sources = make_suggest_sources,
}

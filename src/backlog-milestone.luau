--!strict

local data = require("./backlog-data")
local input = require("./text-draft")

type Task = data.Task
type Milestone = data.Milestone

export type MilestoneGroup = {
	key: string,
	id: string?,
	title: string,
	due_date: string?,
	total: number,
	done_count: number,
	progress: number,
	is_completed: boolean,
	archived: boolean,
	freeform: boolean,
	linked_milestones: { any }?,
	tasks: { Task },
}

export type MilestoneForm = {
	mode: "add" | "rename",
	id: string?,
	original_title: string?,
	original_due_date: string?,
	title: input.Draft,
	description: input.Draft,
	due_date: input.Draft,
	link_projects: input.Draft,
	focused: "title" | "description" | "due_date" | "link_projects" | "",
	date_picker: { year: number, month: number }?,
	saving: boolean,
	error: string?,
}

export type MilestoneConfirm = {
	kind: "archive" | "remove" | "delete",
	id: string,
	title: string,
	reassign_to: string?,
	reassign_open: boolean?,
	reassign_active: string?,
}

local function scalar_text(value: any): string
	if type(value) == "string" then
		return value
	elseif type(value) == "number" then
		return tostring(value)
	elseif type(value) == "table" then
		for _, key in { "id", "title", "name" } do
			if type(value[key]) == "string" then
				return value[key]
			end
		end
	end
	return ""
end

local function is_done_status(status: string): boolean
	local key = string.lower(data.trim(status))
	return key == "done" or key == "completed" or key == "complete" or key == "closed"
end

local function label_map(active: { Milestone }, archived: { Milestone }): { [string]: string }
	local map: { [string]: string } = {}
	for _, entry in archived do
		map[string.lower(entry.id)] = entry.title
	end
	for _, entry in active do
		map[string.lower(entry.id)] = entry.title
	end
	return map
end

local function display_label(value: any, labels: { [string]: string }?): string
	local raw = data.trim(scalar_text(value))
	if raw == "" then
		return ""
	end
	local mapped = labels and labels[string.lower(raw)]
	return if mapped and mapped ~= "" then mapped else raw
end

local function task_matches_query(task: Task, needle: string, labels: { [string]: string }): boolean
	if needle == "" then
		return true
	end
	local m_raw = scalar_text(task.milestone)
	local m_label = display_label(m_raw, labels)
	local fields: { string? } = {
		task.id,
		task.title,
		task.status,
		task.type,
		task.priority,
		m_raw,
		m_label,
		task.parentTaskId,
	}
	for _, value in fields do
		if type(value) == "string" and string.find(string.lower(value), needle, 1, true) ~= nil then
			return true
		end
	end
	for _, list in { task.assignees, task.labels } do
		if list then
			for _, item in list do
				if string.find(string.lower(item), needle, 1, true) ~= nil then
					return true
				end
			end
		end
	end
	return false
end

local function compute_counts(items: { Task }): (number, number, number)
	local total = #items
	local done = 0
	for _, task in items do
		if is_done_status(task.status) then
			done += 1
		end
	end
	local progress = if total > 0 then math.floor((done / total) * 100 + 0.5) else 0
	return total, done, progress
end

local function group_tasks(
	active: { Milestone },
	archived: { Milestone },
	all_tasks: { Task },
	query: string
): ({ MilestoneGroup }, { MilestoneGroup })
	local labels = label_map(active, archived)
	local needle = string.lower(data.trim(query))

	local by_key: { [string]: { Task } } = {}
	local no_milestone: { Task } = {}
	for _, task in all_tasks do
		local raw = data.trim(scalar_text(task.milestone))
		if raw == "" then
			table.insert(no_milestone, task)
		else
			local key = string.lower(raw)
			local list = by_key[key]
			if not list then
				list = {}
				by_key[key] = list
			end
			table.insert(list, task)
		end
	end

	local function filtered(items: { Task }): { Task }
		if needle == "" then
			return items
		end
		local matched: { Task } = {}
		for _, task in items do
			if task_matches_query(task, needle, labels) then
				table.insert(matched, task)
			end
		end
		return matched
	end

	local groups: { MilestoneGroup } = {}
	local claimed: { [string]: boolean } = {}
	for _, ms in active do
		local id_key = string.lower(ms.id)
		local title_key = string.lower(ms.title)
		claimed[id_key] = true
		claimed[title_key] = true
		local assigned: { Task } = {}
		for _, item in by_key[id_key] or {} do
			table.insert(assigned, item)
		end
		if title_key ~= id_key then
			for _, item in by_key[title_key] or {} do
				table.insert(assigned, item)
			end
		end
		local visible = filtered(assigned)
		if needle == "" or #visible > 0 or string.find(string.lower(ms.title), needle, 1, true) ~= nil then
			local total, done, progress = compute_counts(assigned)
			local resolved_total = if ms.total ~= nil then ms.total else total
			local resolved_done = if ms.doneCount ~= nil then ms.doneCount else done
			local resolved_progress = if ms.progress ~= nil then math.floor(ms.progress + 0.5) else progress
			table.insert(groups, {
				key = "ms:" .. id_key,
				id = ms.id,
				title = ms.title,
				due_date = ms.dueDate,
				total = resolved_total,
				done_count = resolved_done,
				progress = resolved_progress,
				is_completed = ms.isCompleted == true or (resolved_total > 0 and resolved_done == resolved_total),
				archived = false,
				freeform = false,
				linked_milestones = ms.linkedMilestones,
				tasks = visible,
			})
		end
	end

	local archived_groups: { MilestoneGroup } = {}
	for _, ms in archived do
		local id_key = string.lower(ms.id)
		local title_key = string.lower(ms.title)
		claimed[id_key] = true
		claimed[title_key] = true
		local assigned: { Task } = {}
		for _, item in by_key[id_key] or {} do
			table.insert(assigned, item)
		end
		if title_key ~= id_key then
			for _, item in by_key[title_key] or {} do
				table.insert(assigned, item)
			end
		end
		local visible = filtered(assigned)
		local total, done, progress = compute_counts(assigned)
		table.insert(archived_groups, {
			key = "arch:" .. id_key,
			id = ms.id,
			title = ms.title,
			due_date = ms.dueDate,
			total = total,
			done_count = done,
			progress = progress,
			is_completed = total > 0 and done == total,
			archived = true,
			freeform = false,
			tasks = visible,
		})
	end

	local extra_keys: { string } = {}
	for key in by_key do
		if not claimed[key] then
			table.insert(extra_keys, key)
		end
	end
	table.sort(extra_keys)
	for _, key in extra_keys do
		local assigned = by_key[key]
		local visible = filtered(assigned)
		if needle == "" or #visible > 0 then
			local display = data.trim(scalar_text(assigned[1].milestone))
			local total, done, progress = compute_counts(assigned)
			table.insert(groups, {
				key = "raw:" .. key,
				id = display,
				title = display,
				total = total,
				done_count = done,
				progress = progress,
				is_completed = total > 0 and done == total,
				archived = false,
				freeform = true,
				tasks = visible,
			})
		end
	end

	local visible_none = filtered(no_milestone)
	if (needle == "" and #no_milestone > 0) or #visible_none > 0 then
		local total, done, progress = compute_counts(no_milestone)
		table.insert(groups, {
			key = "none",
			id = nil,
			title = "No milestone",
			total = total,
			done_count = done,
			progress = progress,
			is_completed = false,
			archived = false,
			freeform = false,
			tasks = visible_none,
		})
	end

	return groups, archived_groups
end

local function make_draft(text: string): input.Draft
	return { text = text, cursor = input.length(text) }
end

local function new_form(mode: "add" | "rename", existing: Milestone?): MilestoneForm
	local title = if existing then existing.title else ""
	local due = if existing and existing.dueDate then existing.dueDate else ""
	return {
		mode = mode,
		id = if existing then existing.id else nil,
		original_title = if existing then existing.title else nil,
		original_due_date = if existing and existing.dueDate then existing.dueDate else "",
		title = make_draft(title),
		description = make_draft(""),
		due_date = make_draft(due),
		link_projects = make_draft(""),
		focused = "title",
		saving = false,
		error = nil,
	}
end

local function is_leap_year(year: number): boolean
	return (year % 4 == 0 and year % 100 ~= 0) or (year % 400 == 0)
end

local function valid_due_date(value: string): boolean
	if value == "" then
		return true
	end
	local y, m, d = string.match(value, "^(%d%d%d%d)%-(%d%d)%-(%d%d)$")
	if not y then
		return false
	end
	local year, month, day = tonumber(y), tonumber(m), tonumber(d)
	if not year or not month or not day or month < 1 or month > 12 or day < 1 then
		return false
	end
	local days_in_month = { 31, if is_leap_year(year) then 29 else 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31 }
	return day <= days_in_month[month]
end

local function parse_link_projects(raw: string): { string }
	local out: { string } = {}
	local seen: { [string]: boolean } = {}
	for _, part in string.split(raw, ",") do
		local trimmed = data.trim(part)
		local key = string.lower(trimmed)
		if trimmed ~= "" and not seen[key] then
			seen[key] = true
			table.insert(out, trimmed)
		end
	end
	return out
end

local function validate_form(form: MilestoneForm): (string?, string?, string?, boolean, string?, { string }?)
	local title = data.trim(form.title.text)
	if title == "" then
		return nil, nil, nil, false, "Enter a milestone title.", nil
	end
	if string.find(title, "%c") then
		return nil, nil, nil, false, "Milestone title cannot contain control characters.", nil
	end
	local description = data.trim(form.description.text)
	local due_date = data.trim(form.due_date.text)
	if not valid_due_date(due_date) then
		return nil, nil, nil, false, "Due date must use YYYY-MM-DD.", nil
	end
	local link_raw = if form.link_projects then form.link_projects.text else ""
	if string.find(link_raw, "%c") then
		return nil, nil, nil, false, "Linked projects cannot contain control characters.", nil
	end
	local links = if form.mode == "add" then parse_link_projects(link_raw) else {}
	local clear_due = form.mode == "rename" and due_date == "" and (form.original_due_date or "") ~= ""
	return title, (if description ~= "" then description else nil), (if due_date ~= "" then due_date else nil), clear_due, nil, (if #links > 0 then links else nil)
end

return {
	label_map = label_map,
	display_label = display_label,
	group_tasks = group_tasks,
	new_form = new_form,
	validate_form = validate_form,
}

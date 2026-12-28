--!strict

local data = require("./backlog-data")
local forms = require("./backlog-form")
local calendar = require("./backlog-calendar")

type Task = data.Task

export type Filters = {
	query: string,
	ready_only: boolean,
	waiting_only: boolean,
	overdue_only: boolean,
	blocked_only: boolean,
	status: string,
	exclude_status: string,
	assignee: string,
	label: string,
	task_type: string,
	priority: string,
	milestone: string,
}

export type FilterOptions = {
	statuses: { any },
	exclude_statuses: { any },
	assignees: { any },
	labels: { any },
	types: { any },
	priorities: { any },
	milestones: { any },
}

local FILTER_KEYS = { "status", "exclude_status", "assignee", "label", "task_type", "priority", "milestone" }

local function empty(): Filters
	return {
		query = "",
		ready_only = false,
		waiting_only = false,
		overdue_only = false,
		blocked_only = false,
		status = "",
		exclude_status = "",
		assignee = "",
		label = "",
		task_type = "",
		priority = "",
		milestone = "",
	}
end

local function field_value(filters: Filters, key: string): string
	if key == "status" then return filters.status
	elseif key == "exclude_status" then return filters.exclude_status
	elseif key == "assignee" then return filters.assignee
	elseif key == "label" then return filters.label
	elseif key == "task_type" then return filters.task_type
	elseif key == "priority" then return filters.priority
	elseif key == "milestone" then return filters.milestone
	end
	return ""
end

local function set_field(filters: Filters, key: string, value: string)
	if key == "status" then filters.status = value
	elseif key == "exclude_status" then filters.exclude_status = value
	elseif key == "assignee" then filters.assignee = value
	elseif key == "label" then filters.label = value
	elseif key == "task_type" then filters.task_type = value
	elseif key == "priority" then filters.priority = value
	elseif key == "milestone" then filters.milestone = value
	end
end

local function reset(filters: Filters)
	filters.query = ""
	filters.ready_only = false
	filters.waiting_only = false
	filters.overdue_only = false
	filters.blocked_only = false
	filters.status = ""
	filters.exclude_status = ""
	filters.assignee = ""
	filters.label = ""
	filters.task_type = ""
	filters.priority = ""
	filters.milestone = ""
end

local function dropdown_count(filters: Filters): number
	local count = 0
	for _, key in FILTER_KEYS do
		if field_value(filters, key) ~= "" then
			count += 1
		end
	end
	return count
end

local function is_active(filters: Filters): boolean
	return data.trim(filters.query) ~= ""
		or filters.ready_only
		or filters.waiting_only
		or filters.overdue_only
		or filters.blocked_only
		or dropdown_count(filters) > 0
end

local function is_done_status(status: string): boolean
	local key = string.lower(data.trim(status))
	return key == "done" or key == "completed" or key == "complete" or key == "closed"
end

local function list_contains_lower(items: { string }?, needle: string): boolean
	if not items then
		return false
	end
	for _, item in items do
		if string.lower(item) == needle then
			return true
		end
	end
	return false
end

local function query_matches(task: Task, needle: string, milestone_labels: { [string]: string }?): boolean
	if needle == "" then
		return true
	end
	local milestone = forms.scalar_text(task.milestone)
	local milestone_title = if milestone ~= "" and milestone_labels then milestone_labels[string.lower(milestone)] else nil
	local fields: { string? } = {
		task.id,
		task.title,
		task.status,
		task.type,
		task.priority,
		milestone,
		milestone_title,
		task.parentTaskId,
	}
	for _, value in fields do
		if type(value) == "string" and string.find(string.lower(value), needle, 1, true) then
			return true
		end
	end
	for _, item in task.labels or {} do
		if string.find(string.lower(item), needle, 1, true) or string.find("#" .. string.lower(item), needle, 1, true) then
			return true
		end
	end
	for _, item in task.assignees or {} do
		if string.find(string.lower(item), needle, 1, true) then
			return true
		end
	end
	return false
end

local function matches(task: Task, filters: Filters, milestone_labels: { [string]: string }?, today_opt: string?): boolean
	if filters.ready_only and task.isReady ~= true then
		return false
	end
	if filters.waiting_only and not ((task.openQuestionCount or 0) > 0 or task.needsFeedback == true) then
		return false
	end
	if filters.blocked_only and task.isBlocked ~= true then
		return false
	end
	if filters.overdue_only then
		local today = today_opt or (os.date("%Y-%m-%d") :: string)
		local due = calendar.extract_date(task.dueDate)
		if not due or not calendar.is_overdue(due, today, is_done_status(task.status)) then
			return false
		end
	end
	if filters.status ~= "" and string.lower(task.status) ~= string.lower(filters.status) then
		return false
	end
	if filters.exclude_status ~= "" and string.lower(task.status) == string.lower(filters.exclude_status) then
		return false
	end
	if filters.assignee ~= "" then
		if filters.assignee == "__unassigned__" then
			if task.assignees and #task.assignees > 0 then
				return false
			end
		elseif not list_contains_lower(task.assignees, string.lower(filters.assignee)) then
			return false
		end
	end
	if filters.label ~= "" and not list_contains_lower(task.labels, string.lower(filters.label)) then
		return false
	end
	if filters.task_type ~= "" then
		local t = data.trim(task.type or "")
		if filters.task_type == "__none__" then
			if t ~= "" then
				return false
			end
		elseif string.lower(t) ~= string.lower(filters.task_type) then
			return false
		end
	end
	if filters.priority ~= "" then
		local p = data.trim(task.priority or "")
		if filters.priority == "__none__" then
			if p ~= "" then
				return false
			end
		elseif string.lower(p) ~= string.lower(filters.priority) then
			return false
		end
	end
	if filters.milestone ~= "" then
		local m = data.trim(forms.scalar_text(task.milestone))
		if filters.milestone == "__none__" then
			if m ~= "" then
				return false
			end
		else
			local m_lower = string.lower(m)
			local f_lower = string.lower(filters.milestone)
			local m_label = milestone_labels and milestone_labels[m_lower]
			if m_lower ~= f_lower and (not m_label or string.lower(m_label) ~= f_lower) then
				return false
			end
		end
	end
	return query_matches(task, string.lower(data.trim(filters.query)), milestone_labels)
end

local function filter_tasks(tasks: { Task }, filters: Filters, milestone_labels: { [string]: string }?): { Task }
	if not is_active(filters) then
		return tasks
	end
	local result: { Task } = {}
	for _, task in tasks do
		if matches(task, filters, milestone_labels) then
			table.insert(result, task)
		end
	end
	return result
end

local function add_unique(list: { string }, seen: { [string]: boolean }, value: string)
	local trimmed = data.trim(value)
	local key = string.lower(trimmed)
	if trimmed ~= "" and not seen[key] then
		seen[key] = true
		table.insert(list, trimmed)
	end
end

local function build_options(statuses: { string }, tasks: { Task }, milestone_labels: { [string]: string }?): FilterOptions
	local assignees, seen_a = {}, {}
	local labels, seen_l = {}, {}
	local types, seen_t = {}, {}
	local priorities, seen_p = {}, {}
	local milestones, seen_m = {}, {}

	for _, p in { "High", "Medium", "Low" } do
		add_unique(priorities, seen_p, p)
	end
	for _, task in tasks do
		for _, a in task.assignees or {} do add_unique(assignees, seen_a, a) end
		for _, l in task.labels or {} do add_unique(labels, seen_l, l) end
		if task.type then add_unique(types, seen_t, task.type) end
		if task.priority then add_unique(priorities, seen_p, task.priority) end
		add_unique(milestones, seen_m, forms.scalar_text(task.milestone))
	end
	table.sort(assignees)
	table.sort(labels)
	table.sort(types)
	table.sort(milestones)

	local status_opts: { any } = { { value = "", label = "All" } }
	local exclude_opts: { any } = { { value = "", label = "None" } }
	for _, status in statuses do
		table.insert(status_opts, status)
		table.insert(exclude_opts, status)
	end
	local assignee_opts: { any } = {
		{ value = "", label = "All" },
		{ value = "__unassigned__", label = "Unassigned" },
	}
	for _, a in assignees do table.insert(assignee_opts, a) end

	local label_opts: { any } = { { value = "", label = "All" } }
	for _, l in labels do table.insert(label_opts, { value = l, label = "#" .. l }) end

	local type_opts: { any } = {
		{ value = "", label = "All" },
		{ value = "__none__", label = "No type" },
	}
	for _, t in types do table.insert(type_opts, t) end

	local priority_opts: { any } = {
		{ value = "", label = "All" },
		{ value = "__none__", label = "None" },
	}
	for _, p in priorities do table.insert(priority_opts, p) end

	local milestone_opts: { any } = {
		{ value = "", label = "All" },
		{ value = "__none__", label = "No milestone" },
	}
	for _, m in milestones do
		local mapped = milestone_labels and milestone_labels[string.lower(m)]
		if mapped and mapped ~= "" and mapped ~= m then
			table.insert(milestone_opts, { value = m, label = mapped })
		else
			table.insert(milestone_opts, m)
		end
	end

	return {
		statuses = status_opts,
		exclude_statuses = exclude_opts,
		assignees = assignee_opts,
		labels = label_opts,
		types = type_opts,
		priorities = priority_opts,
		milestones = milestone_opts,
	}
end

return {
	FILTER_KEYS = FILTER_KEYS,
	empty = empty,
	field_value = field_value,
	set_field = set_field,
	reset = reset,
	dropdown_count = dropdown_count,
	is_active = is_active,
	matches = matches,
	filter_tasks = filter_tasks,
	build_options = build_options,
}

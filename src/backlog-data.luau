--!strict

export type Task = {
	id: string,
	title: string,
	status: string,
	type: string?,
	priority: string?,
	assignees: { string }?,
	reporter: string?,
	labels: { string }?,
	milestone: any,
	parentTaskId: string?,
	dueDate: string?,
	createdAt: string?,
	updatedAt: string?,
	ordinal: number?,
	dependencies: { string }?,
	references: { string }?,
	modifiedFiles: { string }?,
	archived: boolean?,
	acceptanceCriteriaCompleted: number?,
	acceptanceCriteriaCount: number?,
	isBlocked: boolean?,
	needsFeedback: boolean?,
	isReady: boolean?,
	openQuestionCount: number?,
}

export type ChecklistItem = { text: string, checked: boolean }
export type Milestone = {
	id: string,
	title: string,
	dueDate: string?,
	total: number?,
	doneCount: number?,
	progress: number?,
	isCompleted: boolean?,
	archived: boolean?,
}
export type Details = {
	id: string,
	title: string,
	status: string,
	type: string?,
	priority: string?,
	assignees: { string }?,
	reporter: string?,
	labels: { string }?,
	milestone: any,
	parentTaskId: string?,
	dueDate: string?,
	createdAt: string?,
	updatedAt: string?,
	ordinal: number?,
	path: string?,
	archived: boolean?,
	isReady: boolean?,
	isBlocked: boolean?,
	needsFeedback: boolean?,
	openQuestionCount: number?,
	description: string?,
	dependencies: { string },
	references: { string }?,
	modifiedFiles: { string }?,
	documentation: { any }?,
	decisions: { any }?,
	resolvedDecisions: { any }?,
	decisionNotices: { any }?,
	subtasks: { any }?,
	acceptanceCriteria: { ChecklistItem },
	definitionOfDone: { ChecklistItem },
	implementationPlan: string?,
	implementationNotes: string?,
	comments: { any }?,
	questions: { any }?,
	finalSummary: string?,
	workflowHistory: { any }?,
}

local function trim(value: string): string
	return (string.match(value, "^%s*(.-)%s*$") :: string)
end

local function envelope(stdout: string, kind: string): any
	local ok, data = pcall(tern.json.decode, stdout)
	if ok and type(data) == "table" and data.schemaVersion == 2 and data.kind == kind then
		return data
	end
	return nil
end

local function array(value: any): boolean
	if type(value) ~= "table" then
		return false
	end
	if next(value) == nil then
		-- Tern preserves the array tag when decoding an empty JSON array.
		return tern.json.encode(value) == "[]"
	end
	for key in value do
		if type(key) ~= "number" or key < 1 or key > #value or key % 1 ~= 0 then
			return false
		end
	end
	return true
end

local function strings(value: any): boolean
	if not array(value) then
		return false
	end
	for _, item in value do
		if type(item) ~= "string" then
			return false
		end
	end
	return true
end

local function checklist(value: any): boolean
	if not array(value) then
		return false
	end
	for _, item in value do
		if type(item) ~= "table" or type(item.text) ~= "string" or type(item.checked) ~= "boolean" then
			return false
		end
	end
	return true
end

local function statuses_array(value: any): { string }?
	if not array(value) or #value == 0 then
		return nil
	end
	local result = {}
	local seen = {}
	for _, item in value do
		if type(item) ~= "string" then
			return nil
		end
		local status = trim(item)
		local key = string.lower(status)
		if status == "" or string.find(status, "%c") or seen[key] then
			return nil
		end
		seen[key] = true
		table.insert(result, status)
	end
	return result
end

local function statuses(stdout: string): { string }?
	return statuses_array(string.split(stdout, ","))
end

local function optional_nonneg_number(value: any): boolean
	return value == nil or (type(value) == "number" and value >= 0 and value == value and value < math.huge)
end

local function count(value: any): boolean
	return value == nil or (type(value) == "number" and value >= 0 and value % 1 == 0)
end

local function optional_string(value: any): boolean
	return value == nil or type(value) == "string"
end

local function optional_boolean(value: any): boolean
	return value == nil or type(value) == "boolean"
end

local function optional_array(value: any): boolean
	return value == nil or array(value)
end

local function optional_strings(value: any): boolean
	return value == nil or strings(value)
end

local function valid_common_task(task: any): boolean
	return type(task) == "table" and type(task.id) == "string"
		and type(task.title) == "string" and type(task.status) == "string"
		and optional_string(task.type) and optional_string(task.priority)
		and optional_strings(task.assignees) and optional_string(task.reporter)
		and optional_strings(task.labels)
		and (task.milestone == nil or type(task.milestone) == "string" or type(task.milestone) == "table")
		and optional_string(task.parentTaskId) and optional_string(task.dueDate)
		and optional_string(task.createdAt) and optional_string(task.updatedAt) and optional_nonneg_number(task.ordinal)
		and optional_strings(task.dependencies)
		and optional_strings(task.references) and optional_strings(task.modifiedFiles)
		and optional_boolean(task.archived)
		and optional_boolean(task.isBlocked) and optional_boolean(task.needsFeedback)
		and optional_boolean(task.isReady) and count(task.openQuestionCount)
end

local function tasks(stdout: string): { Task }?
	local data = envelope(stdout, "task-list")
	if not data or not array(data.tasks) then
		return nil
	end
	local seen = {}
	for _, task in data.tasks do
		if not valid_common_task(task) or not string.match(task.id, "^[%w][%w.%-]*$") or seen[task.id]
			or not count(task.acceptanceCriteriaCompleted) or not count(task.acceptanceCriteriaCount)
		then
			return nil
		end
		seen[task.id] = true
	end
	return data.tasks
end

local function details(stdout: string, id: string): Details?
	local data = envelope(stdout, "task-view")
	local task = data and data.task
	if not valid_common_task(task) or task.id ~= id
		or not optional_string(task.path)
		or not optional_string(task.description)
		or not checklist(task.acceptanceCriteria) or not checklist(task.definitionOfDone)
		or not strings(task.dependencies)
		or not optional_array(task.documentation) or not optional_array(task.decisions)
		or not optional_array(task.resolvedDecisions)
		or not optional_array(task.decisionNotices) or not optional_array(task.subtasks)
		or not optional_string(task.implementationPlan) or not optional_string(task.implementationNotes)
		or not optional_array(task.comments) or not optional_array(task.questions)
		or not optional_string(task.finalSummary) or not optional_array(task.workflowHistory)
	then
		return nil
	end
	return task
end

local function milestone_id(stdout: string, value: string): (string?, string?)
	local record = envelope(stdout, "milestone-list")
	if not record or not array(record.milestones) then
		return nil, "Backlog.md returned an invalid milestone list."
	end
	local lookup = string.lower(value)
	local title_match: string? = nil
	local ambiguous = false
	for _, entry in record.milestones do
		if type(entry) ~= "table" or type(entry.id) ~= "string" then
			return nil, "Backlog.md returned an invalid milestone."
		end
		local id = entry.id
		if string.lower(id) == lookup then
			return id, nil
		end
		local title = entry.title or entry.name
		if type(title) == "string" and string.lower(title) == lookup then
			if title_match and title_match ~= id then ambiguous = true end
			title_match = id
		end
	end
	if ambiguous then return nil, "More than one milestone has that title. Enter its ID." end
	return title_match, nil
end

local function milestones(stdout: string, archived: boolean?): { Milestone }?
	local record = envelope(stdout, "milestone-list")
	if not record or not array(record.milestones) then
		return nil
	end
	local result: { Milestone } = {}
	local seen = {}
	for _, entry in record.milestones do
		if type(entry) ~= "table" or type(entry.id) ~= "string" then
			return nil
		end
		local title = if type(entry.title) == "string" then entry.title
			elseif type(entry.name) == "string" then entry.name
			else nil
		if not title or seen[entry.id] or not optional_string(entry.dueDate)
			or not count(entry.total) or not count(entry.doneCount)
			or not optional_nonneg_number(entry.progress)
			or not optional_boolean(entry.isCompleted)
		then
			return nil
		end
		seen[entry.id] = true
		table.insert(result, {
			id = entry.id,
			title = title,
			dueDate = entry.dueDate,
			total = entry.total,
			doneCount = entry.doneCount,
			progress = entry.progress,
			isCompleted = entry.isCompleted,
			archived = archived == true,
		})
	end
	return result
end

return {
	trim = trim,
	envelope = envelope,
	statuses = statuses,
	statuses_array = statuses_array,
	tasks = tasks,
	details = details,
	milestone_id = milestone_id,
	milestones = milestones,
}

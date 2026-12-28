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
	linkedMilestones: { any }?,
}
export type Document = {
	id: string,
	title: string,
	path: string?,
	labels: { string }?,
	createdAt: string?,
	updatedAt: string?,
	archived: boolean?,
}
export type ReferencedBy = {
	tasks: { any }?,
	documents: { any }?,
	decisions: { any }?,
}
export type DocumentDetails = Document & {
	content: string?,
	revision: string?,
	capabilities: { [string]: any }?,
	referencedBy: ReferencedBy?,
}
export type Decision = {
	id: string,
	title: string,
	status: string,
	date: string?,
	supersededBy: string?,
	updatedAt: string?,
	archived: boolean?,
}
export type DecisionDetails = Decision & {
	content: string?,
	revision: string?,
	capabilities: { [string]: any }?,
	lineage: { supersedes: { any }? }?,
	referencedBy: ReferencedBy?,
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
	revision: string?,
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
	if ok and type(data) == "table" and (data.schemaVersion == 2 or data.schemaVersion == 3) and data.kind == kind then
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
			linkedMilestones = if array(entry.linkedMilestones) then entry.linkedMilestones else nil,
		})
	end
	return result
end

local function drafts(stdout: string, archived: boolean?): { Task }?
	local record = envelope(stdout, "draft-list")
	if not record or not array(record.drafts) then
		return nil
	end
	local seen = {}
	local result: { Task } = {}
	for _, entry in record.drafts do
		if not valid_common_task(entry) or not string.match(entry.id, "^[%w][%w.%-]*$") or seen[entry.id]
			or not count(entry.acceptanceCriteriaCompleted) or not count(entry.acceptanceCriteriaCount)
		then
			return nil
		end
		seen[entry.id] = true
		entry.archived = if entry.archived ~= nil then entry.archived else (archived == true)
		table.insert(result, entry)
	end
	return result
end

local function valid_doc_common(doc: any): boolean
	return type(doc) == "table" and type(doc.id) == "string" and type(doc.title) == "string"
		and optional_string(doc.path) and optional_strings(doc.labels)
		and optional_string(doc.createdAt) and optional_string(doc.updatedAt)
		and optional_boolean(doc.archived)
end

local function documents(stdout: string, archived: boolean?): { Document }?
	local record = envelope(stdout, "document-list")
	if not record or not array(record.documents) then
		return nil
	end
	local seen = {}
	local result: { Document } = {}
	for _, entry in record.documents do
		if not valid_doc_common(entry) or seen[entry.id] then
			return nil
		end
		seen[entry.id] = true
		entry.archived = if entry.archived ~= nil then entry.archived else (archived == true)
		table.insert(result, entry)
	end
	return result
end

local function document_details(stdout: string, id: string): DocumentDetails?
	local record = envelope(stdout, "document-view")
	local doc = record and record.document
	if not valid_doc_common(doc) or doc.id ~= id or not optional_string(doc.content) then
		return nil
	end
	return doc
end

local function valid_decision_common(dec: any): boolean
	return type(dec) == "table" and type(dec.id) == "string" and type(dec.title) == "string"
		and type(dec.status) == "string" and optional_string(dec.date)
		and optional_string(dec.supersededBy) and optional_string(dec.updatedAt)
		and optional_boolean(dec.archived)
end

local function decisions(stdout: string, archived: boolean?): { Decision }?
	local record = envelope(stdout, "decision-list")
	if not record or not array(record.decisions) then
		return nil
	end
	local seen = {}
	local result: { Decision } = {}
	for _, entry in record.decisions do
		if not valid_decision_common(entry) or seen[entry.id] then
			return nil
		end
		seen[entry.id] = true
		entry.archived = if entry.archived ~= nil then entry.archived else (archived == true)
		table.insert(result, entry)
	end
	return result
end

export type SearchResult = {
	type: "task" | "document" | "decision",
	data: any,
}

export type ConfigEntry = { key: string, value: string }
export type WorkspaceProject = { key: string, name: string?, path: string?, taskCount: number? }
export type WeeklyPoint = { label: string, created: number, completed: number, netDelta: number, cumulativeOpen: number }
export type TimingMetric = { count: number, averageDays: number, medianDays: number, p85Days: number }

export type StatsSnapshot = {
	summary: {
		totalTasks: number,
		openTasks: number,
		completedTasks: number,
		boardDoneCount: number,
		archivedDoneCount: number,
		completionPercentage: number,
		draftCount: number,
		readyCount: number,
		inProgressCount: number,
		blockedCount: number,
		stalledWipCount: number,
		overdueCount: number,
		dueSoonCount: number,
		openBugCount: number,
		waitingOnHumanCount: number,
	},
	trends: {
		createdInWindow: number,
		completedInWindow: number,
		netDelta: number,
		avgCompletedPerWeek: number,
		weeklySeries: { WeeklyPoint },
	},
	timings: {
		cycleTime: TimingMetric,
		activeWipAge: TimingMetric,
		backlogAge: TimingMetric,
	},
	waiting: {
		total: number,
		openQuestionsCount: number,
		tasksWithQuestionsCount: number,
		proposedDecisionsCount: number,
		draftCount: number,
		questions: { any },
		decisions: { any },
		drafts: { any },
	},
	bottlenecks: {
		unblockers: { total: number, items: { any } },
		blockedTasks: { total: number, items: { any } },
		stalledWipTasks: { total: number, items: { any } },
		overdueTasks: { total: number, items: { any } },
		dueSoonTasks: { total: number, items: { any } },
	},
	distributions: {
		statusOrder: { string },
		statusCounts: { [string]: number },
		priorityOrder: { string },
		priorityCounts: { [string]: number },
		noPriorityCount: number,
		types: { any },
		assignees: { any },
		labels: { any },
	},
	rigor: {
		acceptanceCriteria: { checked: number, total: number, percentage: number },
		definitionOfDone: { checked: number, total: number, percentage: number },
	},
	delivery: {
		milestones: { any },
		unassignedMilestoneOpenCount: number,
		epics: { any },
	}?,
	records: {
		documents: { total: number, active: number, archived: number },
		decisions: { total: number, active: number, archived: number, byStatus: { [string]: number } },
	}?,
}

local function decision_details(stdout: string, id: string): DecisionDetails?
	local record = envelope(stdout, "decision-view")
	local dec = record and record.decision
	if not valid_decision_common(dec) or dec.id ~= id or not optional_string(dec.content) then
		return nil
	end
	return dec
end

local function search_results(stdout: string): { SearchResult }?
	local record = envelope(stdout, "search")
	if not record or not array(record.results) then
		return nil
	end
	local out: { SearchResult } = {}
	for _, entry in record.results do
		if type(entry) ~= "table" or type(entry.data) ~= "table" or type(entry.data.id) ~= "string" or type(entry.data.title) ~= "string" then
			return nil
		end
		if entry.type ~= "task" and entry.type ~= "document" and entry.type ~= "decision" then
			return nil
		end
		table.insert(out, { type = entry.type, data = entry.data })
	end
	return out
end

local function num(value: any): number
	return if type(value) == "number" then value else 0
end

local function list_field(value: any): { any }
	return if array(value) then value else {}
end

local function bucket_field(value: any): { total: number, items: { any } }
	if type(value) ~= "table" then
		return { total = 0, items = {} }
	end
	return { total = num(value.total), items = list_field(value.items) }
end

local function pct_field(value: any): { checked: number, total: number, percentage: number }
	if type(value) ~= "table" then
		return { checked = 0, total = 0, percentage = 0 }
	end
	return { checked = num(value.checked), total = num(value.total), percentage = num(value.percentage) }
end

local function timing_field(value: any): TimingMetric
	if type(value) ~= "table" then
		return { count = 0, averageDays = 0, medianDays = 0, p85Days = 0 }
	end
	return {
		count = num(value.count),
		averageDays = num(value.averageDays),
		medianDays = num(value.medianDays),
		p85Days = num(value.p85Days),
	}
end

local function statistics(stdout: string): StatsSnapshot?
	local record = envelope(stdout, "statistics")
	if not record or type(record.summary) ~= "table" then
		return nil
	end
	local s = record.summary
	local w = if type(record.waiting) == "table" then record.waiting else {}
	local b = if type(record.bottlenecks) == "table" then record.bottlenecks else {}
	local d = if type(record.distributions) == "table" then record.distributions else {}
	local r = if type(record.rigor) == "table" then record.rigor else {}
	local tr = if type(record.trends) == "table" then record.trends else {}
	local tm = if type(record.timings) == "table" then record.timings else {}
	local dl = if type(record.delivery) == "table" then record.delivery else nil
	local rc = if type(record.records) == "table" then record.records else nil
	local parsed_delivery = if dl then {
		milestones = list_field(dl.milestones),
		unassignedMilestoneOpenCount = num(dl.unassignedMilestoneOpenCount),
		epics = list_field(dl.epics),
	} else nil
	local parsed_records = nil
	if rc then
		local rdoc = if type(rc.documents) == "table" then rc.documents else {}
		local rdec = if type(rc.decisions) == "table" then rc.decisions else {}
		parsed_records = {
			documents = { total = num(rdoc.total), active = num(rdoc.active), archived = num(rdoc.archived) },
			decisions = {
				total = num(rdec.total),
				active = num(rdec.active),
				archived = num(rdec.archived),
				byStatus = if type(rdec.byStatus) == "table" then rdec.byStatus else {},
			},
		}
	end
	local weekly: { WeeklyPoint } = {}
	for _, pt in list_field(tr.weeklySeries) do
		if type(pt) == "table" and type(pt.label) == "string" then
			table.insert(weekly, {
				label = pt.label,
				created = num(pt.created),
				completed = num(pt.completed),
				netDelta = num(pt.netDelta),
				cumulativeOpen = num(pt.cumulativeOpen),
			})
		end
	end
	return {
		summary = {
			totalTasks = num(s.totalTasks),
			openTasks = num(s.openTasks),
			completedTasks = num(s.completedTasks),
			boardDoneCount = num(s.boardDoneCount),
			archivedDoneCount = num(s.archivedDoneCount),
			completionPercentage = num(s.completionPercentage),
			draftCount = num(s.draftCount),
			readyCount = num(s.readyCount),
			inProgressCount = num(s.inProgressCount),
			blockedCount = num(s.blockedCount),
			stalledWipCount = num(s.stalledWipCount),
			overdueCount = num(s.overdueCount),
			dueSoonCount = num(s.dueSoonCount),
			openBugCount = num(s.openBugCount),
			waitingOnHumanCount = num(s.waitingOnHumanCount),
		},
		trends = {
			createdInWindow = num(tr.createdInWindow),
			completedInWindow = num(tr.completedInWindow),
			netDelta = num(tr.netDelta),
			avgCompletedPerWeek = num(tr.avgCompletedPerWeek),
			weeklySeries = weekly,
		},
		timings = {
			cycleTime = timing_field(tm.cycleTime),
			activeWipAge = timing_field(tm.activeWipAge),
			backlogAge = timing_field(tm.backlogAge),
		},
		waiting = {
			total = num(w.total),
			openQuestionsCount = num(w.openQuestionsCount),
			tasksWithQuestionsCount = num(w.tasksWithQuestionsCount),
			proposedDecisionsCount = num(w.proposedDecisionsCount),
			draftCount = num(w.draftCount),
			questions = list_field(w.questions),
			decisions = list_field(w.decisions),
			drafts = list_field(w.drafts),
		},
		bottlenecks = {
			unblockers = bucket_field(b.unblockers),
			blockedTasks = bucket_field(b.blockedTasks),
			stalledWipTasks = bucket_field(b.stalledWipTasks),
			overdueTasks = bucket_field(b.overdueTasks),
			dueSoonTasks = bucket_field(b.dueSoonTasks),
		},
		distributions = {
			statusOrder = list_field(d.statusOrder),
			statusCounts = if type(d.statusCounts) == "table" then d.statusCounts else {},
			priorityOrder = list_field(d.priorityOrder),
			priorityCounts = if type(d.priorityCounts) == "table" then d.priorityCounts else {},
			noPriorityCount = num(d.noPriorityCount),
			types = list_field(d.types),
			assignees = list_field(d.assignees),
			labels = list_field(d.labels),
		},
		rigor = {
			acceptanceCriteria = pct_field(r.acceptanceCriteria),
			definitionOfDone = pct_field(r.definitionOfDone),
		},
		delivery = parsed_delivery,
		records = parsed_records,
	}
end

local function parse_config(stdout: string): { ConfigEntry }
	local out: { ConfigEntry } = {}
	for _, line in string.split(string.gsub(stdout, "\r\n", "\n"), "\n") do
		local k, v = string.match(line, "^%s+([%w_]+):%s*(.*)$")
		if k then
			table.insert(out, { key = k, value = v })
		end
	end
	return out
end

export type ConfigSpec = {
	kind: "bool" | "int" | "port" | "status" | "string",
	min: number?,
	max: number?,
}

local CONFIG_SPECS: { [string]: ConfigSpec } = {
	projectName = { kind = "string" },
	defaultEditor = { kind = "string" },
	defaultAssignee = { kind = "string" },
	dateFormat = { kind = "string" },
	defaultStatus = { kind = "status" },
	maxColumnWidth = { kind = "int", min = 1 },
	defaultPort = { kind = "port", min = 1, max = 65535 },
	zeroPaddedIds = { kind = "int", min = 0 },
	activeBranchDays = { kind = "int", min = 0 },
	autoOpenBrowser = { kind = "bool" },
	hideEmptyColumns = { kind = "bool" },
	remoteOperations = { kind = "bool" },
	autoCommit = { kind = "bool" },
	filesystemOnly = { kind = "bool" },
	bypassGitHooks = { kind = "bool" },
	autoAssignDocumentIds = { kind = "bool" },
	checkActiveBranches = { kind = "bool" },
}

local function config_spec(key: string): ConfigSpec?
	return CONFIG_SPECS[key]
end

local function validate_config_value(key: string, raw: string, valid_statuses: { string }?): (string?, string?)
	local spec = CONFIG_SPECS[key]
	if not spec then
		return nil, "Configuration key \"" .. key .. "\" is read-only."
	end
	if string.find(raw, "%c") then
		return nil, "Value cannot contain control characters."
	end
	local value = trim(raw)
	if spec.kind == "bool" then
		local lower = string.lower(value)
		if lower == "true" or lower == "false" then
			return lower, nil
		end
		return nil, key .. " must be true or false."
	elseif spec.kind == "int" or spec.kind == "port" then
		if not string.match(value, "^%d+$") then
			return nil, key .. " must be a whole number."
		end
		local n = tonumber(value)
		if not n then
			return nil, key .. " must be a valid number."
		end
		if spec.min and n < spec.min then
			return nil, key .. " must be at least " .. tostring(spec.min) .. "."
		end
		if spec.max and n > spec.max then
			return nil, key .. " must be at most " .. tostring(spec.max) .. "."
		end
		return tostring(math.floor(n)), nil
	elseif spec.kind == "status" then
		if value == "" then
			return nil, key .. " cannot be empty."
		end
		if valid_statuses and #valid_statuses > 0 then
			local lower = string.lower(value)
			for _, st in valid_statuses do
				if string.lower(st) == lower then
					return st, nil
				end
			end
			return nil, key .. " must match one of the project statuses."
		end
		return value, nil
	end
	return value, nil
end

local function workspace_projects(stdout: string): { WorkspaceProject }?
	local record = envelope(stdout, "workspace-list")
	if not record or not array(record.projects) then
		return nil
	end
	local out: { WorkspaceProject } = {}
	for _, entry in record.projects do
		if type(entry) == "table" then
			local key = if type(entry.key) == "string" then entry.key
				elseif type(entry.id) == "string" then entry.id
				else nil
			if key then
				table.insert(out, {
					key = key,
					name = if type(entry.name) == "string" then entry.name else key,
					path = if type(entry.path) == "string" then entry.path else nil,
					taskCount = if type(entry.taskCount) == "number" then entry.taskCount
						elseif type(entry.openTasks) == "number" then entry.openTasks
						else nil,
				})
			end
		end
	end
	return out
end

local function parse_semver(stdout: string?): (number?, number?, number?)
	if type(stdout) ~= "string" then
		return nil, nil, nil
	end
	local maj, min, pat = string.match(stdout, "(%d+)%.(%d+)%.(%d+)")
	if not maj or not min or not pat then
		return nil, nil, nil
	end
	return tonumber(maj), tonumber(min), tonumber(pat)
end

local function version_at_least(version: string?, req_maj: number, req_min: number, req_pat: number): boolean
	local maj, min, pat = parse_semver(version)
	if not maj or not min or not pat then
		return false
	end
	if maj ~= req_maj then return maj > req_maj end
	if min ~= req_min then return min > req_min end
	return pat >= req_pat
end

local function supports_revision(version: string?): boolean
	return version_at_least(version, 2, 1, 1)
end

local function supports_multi_answer(version: string?): boolean
	return version_at_least(version, 2, 1, 0)
end

return {
	trim = trim,
	parse_semver = parse_semver,
	supports_revision = supports_revision,
	supports_multi_answer = supports_multi_answer,
	envelope = envelope,
	statuses = statuses,
	statuses_array = statuses_array,
	tasks = tasks,
	details = details,
	milestone_id = milestone_id,
	milestones = milestones,
	drafts = drafts,
	documents = documents,
	document_details = document_details,
	decisions = decisions,
	decision_details = decision_details,
	search_results = search_results,
	statistics = statistics,
	parse_config = parse_config,
	config_spec = config_spec,
	validate_config_value = validate_config_value,
	workspace_projects = workspace_projects,
}

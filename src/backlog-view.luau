--!strict

local data = require("./backlog-data")
local writes = require("./backlog-write")
local input = require("./text-draft")
local forms = require("./backlog-form")
local filters = require("./backlog-filter")
local session = require("./backlog-session")
local milestones = require("./backlog-milestone")
local flow = require("./backlog-flow")
local markdown = require("./backlog-markdown")
local paths = require("./backlog-path")
local calendar = require("./backlog-calendar")

type Task = data.Task
type Details = data.Details
type Milestone = data.Milestone
type TaskForm = forms.TaskForm
type MilestoneGroup = milestones.MilestoneGroup
type MilestoneForm = milestones.MilestoneForm
type MilestoneConfirm = milestones.MilestoneConfirm

export type Column = { label: string, key: string, tasks: { Task }, unknown: boolean? }
export type DetailView = {
	task: Task,
	data: Details?,
	error: string?,
	confirm_action: ("archive" | "delete" | "demote")?,
	confirm_status: string?,
	confirm_completed: boolean?,
	answer_index: number?,
	answer_draft: input.Draft?,
	answer_drafts: { [number]: input.Draft }?,
	answer_saving: boolean?,
	answer_error: string?,
	ask_draft: input.Draft?,
	ask_saving: boolean?,
	ask_error: string?,
}
export type MovePicker = { task: string, destinations: { string }, index: number }

export type ViewState = {
	directory: string?,
	root: string?,
	name: string?,
	executable: string?,
	cli_version: string?,
	columns: { Column },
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
	doctor_output: string?,
	doctor_ok: boolean?,
	doctor_loading: boolean,
	doctor_fix_confirm: boolean,
	workspace_projects: { data.WorkspaceProject }?,
	global_search_draft: input.Draft,
	global_search_type: string,
	global_search_results: { data.SearchResult }?,
	global_search_loading: boolean,
	global_search_error: string?,
	drafts: { Task }?,
	archived_drafts: { Task }?,
	docs: { data.Document }?,
	archived_docs: { data.Document }?,
	decisions: { data.Decision }?,
	archived_decisions: { data.Decision }?,
	section_scope: "active" | "archived",
	section_loading: boolean,
	section_error: string?,
	decision_status_filter: string,
	tasks_view: "list" | "board" | "flow" | "calendar",
	calendar_year: number,
	calendar_month: number,
	calendar_scale: "month" | "week",
	calendar_anchor_date: string,
	calendar_field: calendar.DateField,
	calendar_expanded_days: { [string]: boolean },
	calendar_undated_open: boolean,
	shortcuts_open: boolean,
	list_scope: "active" | "completed" | "archived",
	completed_tasks: { Task }?,
	archived_tasks: { Task }?,
	scope_loading: boolean,
	scope_error: string?,
	list_collapsed: { [string]: boolean },
	milestones: { Milestone },
	archived_milestones: { Milestone },
	milestone_labels: { [string]: string },
	milestone_show_archived: boolean,
	milestone_collapsed: { [string]: boolean },
	milestone_show_all: { [string]: boolean },
	milestone_confirm: MilestoneConfirm?,
	milestone_error: string?,
	milestone_load_error: string?,
	filters: filters.Filters,
	filter_options: filters.FilterOptions,
	filters_open: boolean,
	filter_select_open: { [string]: boolean },
	filter_select_active: { [string]: string },
	search_draft: input.Draft,
	filtered_count: number,
	column: number,
	selected: string?,
	detail: DetailView?,
	move_error: { id: string, message: string, sticky: boolean?, retry_to: string?, can_force: boolean? }?,
	count: number,
	updated: string?,
	workflow_expanded: { [string]: boolean },
	loading: boolean,
	refreshing: boolean,
	error: string?,
}

export type Deps = {
	can_write: (any) -> boolean,
	status_options: (any, boolean, string?) -> { any },
}

local ui = tern.ui
local LIST_FIELD_KEYS = forms.LIST_FIELD_KEYS
local field_specs = forms.field_specs
local scalar_text = forms.scalar_text
local field_values = forms.field_values
local field_text = forms.field_text
local choice_value = forms.choice_value
local initial_choice = forms.initial_choice
local with_current_option = forms.with_current_option
local split_values = forms.split_values

local function awaiting_task_details(form: TaskForm): boolean
	return session.awaiting_details(form.phase)
end

local function action_button(label: string, action: string, key: string, busy: boolean?, icon: string?): Node
	return ui.button(label, { icon = icon, actions = { click = action }, keys = { key }, busy = busy })
end

local function status_glyph(status: string, unknown: boolean?): string
	if unknown then
		return "!"
	end
	local key = string.lower(data.trim(status))
	if key == "done" or key == "completed" or key == "complete" or key == "closed" then
		return "✓"
	elseif key == "in progress" or key == "active" or key == "doing" or key == "review" then
		return "◐"
	elseif key == "blocked" then
		return "⊘"
	end
	return "○"
end

local function status_tone(status: string): string
	local key = string.lower(data.trim(status))
	if key == "done" or key == "completed" or key == "complete" or key == "closed" then
		return "success"
	elseif key == "in progress" or key == "active" or key == "doing" or key == "review" then
		return "accent"
	elseif key == "blocked" then
		return "error"
	end
	return "neutral"
end

local function priority_tone(priority: string): string
	local key = string.lower(data.trim(priority))
	if key == "high" or key == "urgent" or key == "critical" then
		return "error"
	elseif key == "medium" then
		return "warning"
	end
	return "neutral"
end

local function priority_label(priority: string): string
	local trimmed = data.trim(priority)
	if trimmed == "" then
		return ""
	end
	return string.upper(string.sub(trimmed, 1, 1)) .. string.lower(string.sub(trimmed, 2))
end

local function priority_icon(priority: string?): Node
	local key = string.lower(data.trim(priority or ""))
	local role = if key == "high" or key == "urgent" or key == "critical" then "backlog-prio-high"
		elseif key == "medium" then "backlog-prio-medium"
		elseif key ~= "" then "backlog-prio-low"
		else "backlog-prio-none"
	local label = if key ~= "" then priority_label(priority :: string) .. " priority" else "No priority"
	return ui.node("row", {
		key = "prio-icon",
		role = role,
		align = "end",
		title = label,
		aria = label,
	}, {
		ui.node("text", { key = "1", role = "backlog-prio-b1", spans = { " " } }),
		ui.node("text", { key = "2", role = "backlog-prio-b2", spans = { " " } }),
		ui.node("text", { key = "3", role = "backlog-prio-b3", spans = { " " } }),
	})
end

local function detail_section(key: string, title: string, children: { Node }): Node
	local body: { Node } = {
		ui.node("text", {
			key = "heading", role = "backlog-form-section-title",
			spans = { ui.span(title, "muted") },
		}),
	}
	for _, child in children do
		table.insert(body, child)
	end
	return ui.node("col", { key = key, role = "backlog-detail-section", gap = "sm" }, body)
end

local function checklist_section(title: string, items: { data.ChecklistItem }): Node
	local lines = {}
	for _, item in items do
		table.insert(lines, ui.text({ ui.span(if item.checked then "✓  " else "☐  ", if item.checked then "accent" else "muted"), item.text }))
	end
	return detail_section("checklist-" .. string.lower(string.gsub(title, "%s+", "-")), title, { ui.lines(lines) })
end

local function record_text(value: any): string?
	if type(value) == "string" then
		return if data.trim(value) ~= "" then value else nil
	elseif type(value) == "number" or type(value) == "boolean" then
		return tostring(value)
	elseif type(value) == "table" then
		local parts = {}
		for _, key in {
			"id", "taskId", "title", "name", "status", "state", "from", "author", "askedBy", "answeredBy",
			"at", "date", "createdAt", "updatedAt", "askedAt", "answeredAt", "url", "path", "text", "content",
			"body", "message", "reason", "question", "answer",
		} do
			local item = value[key]
			if type(item) == "string" and data.trim(item) ~= "" then
				table.insert(parts, item)
			end
		end
		if #parts > 0 then
			return table.concat(parts, " · ")
		end
		local ok, encoded = pcall(tern.json.encode, value)
		if ok and encoded ~= "{}" and encoded ~= "[]" then
			return encoded
		end
	end
	return nil
end

local function append_field(lines: { Node }, label: string, value: any)
	local text = record_text(value)
	if text then
		table.insert(lines, ui.text({ ui.span(label, "muted"), "  ", text }))
	end
end

local function display_task_date(value: string?, relative: boolean): string?
	if not value or data.trim(value) == "" then
		return nil
	end
	local date = string.match(value, "^(%d%d%d%d%-%d%d%-%d%d)")
	if not date then
		return value
	end
	local y, m, d, hh, mm, ss, zone = string.match(value, "^(%d+)%-(%d+)%-(%d+)[Tt ](%d+):(%d+):(%d+)(.*)$")
	if y and m and d and hh and mm and ss then
		local year, month, day = tonumber(y) :: number, tonumber(m) :: number, tonumber(d) :: number
		local suffix_zone = string.match(zone, "([+-]%d%d:?%d%d)$")
		local sign, zone_hours, zone_minutes = string.match(suffix_zone or "", "^([+-])(%d%d):?(%d%d)$")
		if string.match(zone, "[Zz]$") or sign then
			local adjusted_year = if month <= 2 then year - 1 else year
			local era = adjusted_year // 400
			local year_of_era = adjusted_year - era * 400
			local day_of_year = (153 * (if month > 2 then month - 3 else month + 9) + 2) // 5 + day - 1
			local day_of_era = year_of_era * 365 + year_of_era // 4 - year_of_era // 100 + day_of_year
			local days = era * 146097 + day_of_era - 719468
			local epoch = days * 86400 + (tonumber(hh) :: number) * 3600 + (tonumber(mm) :: number) * 60 + (tonumber(ss) :: number)
			if sign and zone_hours and zone_minutes then
				local offset = (tonumber(zone_hours) :: number) * 3600 + (tonumber(zone_minutes) :: number) * 60
				epoch -= if sign == "-" then -offset else offset
			end
			date = os.date("%Y-%m-%d", epoch)
		end
	end
	if relative and date == os.date("%Y-%m-%d") then
		return "today"
	end
	return date
end

local function show_not_ready(task: any): boolean
	if task.isReady ~= false or task.isBlocked then
		return false
	end
	local tone = status_tone(task.status)
	return tone ~= "success" and tone ~= "accent"
end

local function task_flags_row(task: Details, blockers: { string }): Node?
	local chips: { Node } = {}
	if task.archived then
		table.insert(chips, ui.badge("Archived", "muted"))
	end
	if task.isBlocked and #blockers == 0 then
		table.insert(chips, ui.badge("Blocked", "error"))
	end
	local open_q = task.openQuestionCount or 0
	if open_q > 0 then
		local q_label = tostring(open_q) .. (if open_q == 1 then " open question" else " open questions")
		table.insert(chips, ui.button(q_label, {
			key = "open-questions",
			icon = "message",
			size = "sm",
			variant = "quiet",
			role = "backlog-card-feedback",
			title = q_label,
			aria = q_label,
		}))
	elseif task.needsFeedback then
		table.insert(chips, ui.button("Needs feedback", {
			key = "needs-feedback",
			icon = "message",
			size = "sm",
			variant = "quiet",
			role = "backlog-card-feedback",
			title = "Needs feedback",
			aria = "Needs feedback",
		}))
	end
	if show_not_ready(task) then
		table.insert(chips, ui.badge("Not ready", "warning"))
	end
	return if #chips > 0 then ui.node("row", { key = "task-flags", role = "backlog-detail-flags", gap = "xs", wrap = true }, chips) else nil
end

local function type_badge(task_type: string): Node
	return ui.node("badge", {
		text = task_type,
		role = "backlog-type-badge",
	})
end

local function label_badge(label: string): Node
	return ui.node("badge", {
		text = "#" .. label,
		tone = "info",
		role = "backlog-label-badge",
	})
end

local function detail_property(label: string, value: string, empty_label: string, badge_tone: string?): Node
	local is_empty = data.trim(value) == ""
	local value_node: Node
	if is_empty then
		value_node = ui.node("text", {
			key = "value", role = "backlog-detail-prop-empty",
			spans = { ui.span(empty_label, "muted") },
		})
	elseif badge_tone then
		value_node = ui.node("row", { key = "value", role = "backlog-detail-prop-badge", gap = "xs", align = "center" }, {
			ui.badge(value, badge_tone),
		})
	else
		value_node = ui.node("text", {
			key = "value", role = "backlog-detail-prop-value",
			spans = { value },
		})
	end
	return ui.node("row", {
		key = "view-field-" .. label, role = "backlog-detail-property",
		grow = 1, basis = 0, min = { w = "24ch" }, gap = "sm", align = "center",
	}, {
		ui.node("text", { key = "label", role = "backlog-detail-prop-label", spans = { label }, min = { w = "14ch" } }),
		value_node,
	})
end

local function task_detail_properties(task: Details, milestone_labels: { [string]: string }): Node
	local priority = task.priority or ""
	local assignees = table.concat(task.assignees or {}, ", ")
	local label_list = task.labels or {}
	local deps = table.concat(task.dependencies or {}, ", ")
	local milestone = milestones.display_label(task.milestone, milestone_labels)
	local due_date = task.dueDate or ""
	local labels_value: Node
	if #label_list == 0 then
		labels_value = ui.node("text", {
			key = "value", role = "backlog-detail-prop-empty",
			spans = { ui.span("No labels", "muted") },
		})
	else
		local chips: { Node } = {}
		for _, item in label_list do
			table.insert(chips, label_badge(item))
		end
		labels_value = ui.node("row", { key = "value", role = "backlog-detail-prop-badge", gap = "xs", wrap = true, align = "center" }, chips)
	end
	local labels_row = ui.node("row", {
		key = "view-field-Labels", role = "backlog-detail-property",
		grow = 1, basis = 0, min = { w = "24ch" }, gap = "sm", align = "center",
	}, {
		ui.node("text", { key = "label", role = "backlog-detail-prop-label", spans = { "Labels" }, min = { w = "14ch" } }),
		labels_value,
	})
	local type_node = if task.type and data.trim(task.type) ~= "" then
		ui.node("row", {
			key = "view-field-Type", role = "backlog-detail-property",
			grow = 1, basis = 0, min = { w = "24ch" }, gap = "sm", align = "center",
		}, {
			ui.node("text", { key = "label", role = "backlog-detail-prop-label", spans = { "Type" }, min = { w = "14ch" } }),
			ui.node("row", { key = "value", role = "backlog-detail-prop-badge", gap = "xs", align = "center" }, { type_badge(task.type) }),
		})
	else
		detail_property("Type", "", "No type")
	local priority_node = if priority ~= "" then
		ui.node("row", {
			key = "view-field-Priority", role = "backlog-detail-property",
			grow = 1, basis = 0, min = { w = "24ch" }, gap = "sm", align = "center",
		}, {
			ui.node("text", { key = "label", role = "backlog-detail-prop-label", spans = { "Priority" }, min = { w = "14ch" } }),
			ui.node("row", { key = "value", gap = "xs", align = "center" }, {
				priority_icon(priority),
				ui.badge(priority_label(priority), priority_tone(priority)),
			}),
		})
	else
		detail_property("Priority", "", "None")
	local rows: { { Node } } = {
		{
			detail_property("Status", status_glyph(task.status, false) .. " " .. task.status, "No status", status_tone(task.status)),
			priority_node,
		},
		{
			detail_property("Assignee", assignees, "Unassigned"),
			type_node,
		},
		{
			labels_row,
			detail_property("Milestone", milestone, "None"),
		},
		{
			detail_property("Dependencies", deps, "None"),
			detail_property("Due date", due_date, "No due date"),
		},
	}
	if (task.reporter and data.trim(task.reporter) ~= "") or (task.parentTaskId and data.trim(task.parentTaskId) ~= "") then
		local parent_id = data.trim(task.parentTaskId or "")
		local parent_node: Node = if parent_id ~= ""
			then ui.node("row", { key = "parent-task", role = "backlog-detail-property", gap = "sm", align = "center" }, {
				ui.node("text", { key = "label", role = "backlog-detail-prop-label", spans = { ui.span("Parent task", "muted") } }),
				ui.button("↳ " .. parent_id, {
					key = "open-parent", size = "sm", variant = "quiet", role = "backlog-dep-chip",
					actions = { click = "open-task=" .. parent_id },
				}),
			})
			else detail_property("Parent task", "", "None")
		table.insert(rows, {
			detail_property("Reporter", task.reporter or "", "None"),
			parent_node,
		})
	end
	local properties: { Node } = {
		ui.node("text", { key = "heading", role = "backlog-form-section-title", spans = { ui.span("Properties", "muted") } }),
	}
	for index, fields in rows do
		table.insert(properties, ui.node("row", { key = "view-property-row-" .. tostring(index), role = "backlog-detail-property-row", gap = "md", wrap = true, align = "center" }, fields))
	end
	return ui.node("col", { key = "task-properties", role = "backlog-detail-properties", gap = "sm" }, properties)
end

local function records_section(title: string, items: { any }?): Node?
	local lines = {}
	for _, item in items or {} do
		local text = record_text(item)
		if text then
			table.insert(lines, ui.text(text))
		end
	end
	return if #lines > 0 then detail_section("records-" .. string.lower(string.gsub(title, "%s+", "-")), title, { ui.lines(lines) }) else nil
end

local function text_section(title: string, value: string?): Node?
	return if value and data.trim(value) ~= "" then detail_section("text-" .. string.lower(string.gsub(title, "%s+", "-")), title, { ui.text(value) }) else nil
end

local function append_section(body: { Node }, section: Node?)
	if section then
		table.insert(body, section)
	end
end

local function workflow_history_section(state: ViewState, task: Details): Node?
	local items: { Node } = {}
	local history = task.workflowHistory or {}
	for _, item in history do
		local text = record_text(item)
		if text then
			table.insert(items, ui.text(text))
		end
	end
	if #items == 0 then
		return nil
	end
	local expanded = state.workflow_expanded[task.id] == true
	local history_count = #history
	local children: { Node } = {
		ui.node("row", { key = "header", role = "backlog-workflow-history-header", gap = "sm", align = "center" }, {
			ui.node("text", {
				key = "heading", role = "backlog-form-section-title",
				spans = { ui.span("Workflow history", "muted") },
			}),
			ui.badge(tostring(history_count), "neutral"),
			ui.button(if expanded then "▾ Collapse" else "▸ Expand", {
				key = "toggle", size = "sm", variant = "default", actions = { click = "toggle-workflow-history" },
			}),
		}),
	}
	if expanded then
		table.insert(children, ui.node("col", { key = "items", role = "backlog-workflow-history-items", gap = "xs" }, items))
	end
	return ui.node("col", { key = "workflow-history", role = "backlog-workflow-history", gap = "sm" }, children)
end

local function task_dates_line(task: Details): Node?
	local created = display_task_date(task.createdAt, false)
	local updated = display_task_date(task.updatedAt, true)
	if not created and not updated then
		return nil
	end
	local spans = {}
	if created then
		table.insert(spans, ui.span("Created " .. created, "muted"))
	end
	if updated then
		if #spans > 0 then table.insert(spans, ui.span(" · ", "muted")) end
		table.insert(spans, ui.span("Updated " .. updated, "muted"))
	end
	return ui.node("text", { key = "date-metadata", role = "backlog-form-meta", spans = spans })
end

local function dependency_link_row(link: flow.DependencyLink, idx: number): Node
	local children: { Node } = {
		ui.node("text", {
			key = "id", role = "backlog-dep-id",
			spans = { ui.span(link.id, "mono muted") },
		}),
		ui.node("text", {
			key = "title", role = "backlog-dep-title",
			spans = { link.title or "(not in current view)" }, grow = 1, truncate = "end",
		}),
	}
	if link.status then
		table.insert(children, ui.badge(link.status, if link.done then "success" else "neutral"))
	end
	return ui.node("row", {
		key = "dep-" .. tostring(idx) .. "-" .. link.id,
		role = "backlog-dep-row",
		gap = "sm",
		align = "center",
		actions = if link.title then { click = "open-task=" .. link.id } else nil,
	}, children)
end

local function dependency_graph_section(
	depends_on: { flow.DependencyLink },
	blocks: { flow.DependencyLink }
): Node?
	if #depends_on == 0 and #blocks == 0 then
		return nil
	end
	local sections: { Node } = {}
	if #depends_on > 0 then
		table.insert(sections, ui.node("row", { key = "dep-head", gap = "sm", align = "center", justify = "between" }, {
			ui.text(ui.span("Depends on", "strong")),
			ui.text(ui.span(tostring(#depends_on) .. " direct", "muted")),
		}))
		for i, link in depends_on do
			table.insert(sections, dependency_link_row(link, i))
		end
	end
	if #blocks > 0 then
		table.insert(sections, ui.node("row", { key = "blk-head", gap = "sm", align = "center", justify = "between" }, {
			ui.text(ui.span("Blocks", "strong")),
			ui.text(ui.span(tostring(#blocks) .. " direct", "muted")),
		}))
		for i, link in blocks do
			table.insert(sections, dependency_link_row(link, 100 + i))
		end
	end
	return detail_section("dependency-graph", "Dependency graph", sections)
end

local function details_view(state: ViewState, deps: Deps, detail: DetailView, side_panel: boolean): Node
	local task = detail.data
	local current_status = if task then task.status else detail.task.status
	local metadata = ui.node("row", { key = "meta", gap = "sm", align = "center" }, {
		ui.node("text", { role = "backlog-detail-id", spans = { ui.span(detail.task.id, "mono muted") } }),
		ui.badge(status_glyph(current_status, false) .. " " .. current_status, status_tone(current_status)),
	})
	local close = if side_panel then ui.button("", {
		key = "close", icon = "x", title = "Close details", aria = "Close details", variant = "default",
		keys = { "escape" }, actions = { click = "board" },
	}) else ui.button("Back to board", {
		key = "back", variant = "default", keys = { "escape" }, actions = { click = "board" },
	})
	local controls = {}
	local pending = writes.pending(state.root, detail.task.id)
	local is_archived = (task ~= nil and task.archived == true) or detail.task.archived == true
	if task and not is_archived then
		table.insert(controls, ui.button("Edit", {
			key = "edit-task", icon = "pencil", variant = "primary", keys = { "e" }, actions = { click = "edit-task" },
			disabled = not deps.can_write(state) or pending,
		}))
	end
	table.insert(controls, close)
	local title = ui.node("text", {
		key = "title", role = "backlog-detail-title",
		spans = { ui.span(if task then task.title else detail.task.title, "strong") },
	})
	local body: { Node } = { title }
	if detail.error then
		table.insert(body, ui.text(ui.span(detail.error, "warning")))
		table.insert(body, ui.row({ action_button("Retry", "retry-detail", "r", nil, "refresh") }))
	elseif task then
		local lookup_tasks: { Task } = state.all_tasks
		if state.completed_tasks or state.archived_tasks then
			local merged: { Task } = {}
			for _, t in state.all_tasks do table.insert(merged, t) end
			for _, t in state.completed_tasks or {} do table.insert(merged, t) end
			for _, t in state.archived_tasks or {} do table.insert(merged, t) end
			lookup_tasks = merged
		end
		local blockers, depends_on, blocks = flow.dependency_info(
			task.id, task.dependencies, task.isBlocked, lookup_tasks, state.all_statuses
		)
		append_section(body, task_flags_row(task, blockers))
		table.insert(body, task_detail_properties(task, state.milestone_labels))
		if #blockers > 0 then
			table.insert(body, ui.node("text", {
				key = "blocked-by-note", role = "backlog-blocked-line",
				spans = { ui.span("⊘ Blocked by " .. table.concat(blockers, ", "), "error") },
			}))
		end
		append_section(body, task_dates_line(task))
		if task.description and data.trim(task.description) ~= "" then
			table.insert(body, detail_section("description", "Description", { markdown.render(task.description, "task-desc") }))
		end
		if #task.acceptanceCriteria > 0 then
			table.insert(body, checklist_section("Acceptance criteria", task.acceptanceCriteria))
		end
		if #task.definitionOfDone > 0 then
			table.insert(body, checklist_section("Definition of done", task.definitionOfDone))
		end
local function linked_record_id(entry: any, prefix: string): (string?, string)
	if type(entry) == "string" then
		local trimmed = data.trim(entry)
		local lower = string.lower(trimmed)
		if string.sub(lower, 1, #prefix) == prefix then
			return trimmed, trimmed
		end
		return nil, trimmed
	elseif type(entry) == "table" then
		local id = if type(entry.id) == "string" then entry.id else nil
		local title = if type(entry.title) == "string" and entry.title ~= "" then entry.title else nil
		local label = if id and title then id .. " · " .. title else (id or title or record_text(entry) or "")
		return id, label
	end
	return nil, record_text(entry) or ""
end

local function cross_link_section(key: string, title: string, entries: { any }?, prefix: string, act: string): Node?
	if not entries or #entries == 0 then
		return nil
	end
	local chips: { Node } = {}
	for index, entry in entries do
		local id, label = linked_record_id(entry, prefix)
		if label ~= "" then
			if id then
				table.insert(chips, ui.button(label, {
					key = "link-" .. tostring(index), size = "sm", variant = "quiet",
					role = "backlog-dep-chip",
					actions = { click = act .. "=" .. id },
				}))
			else
				table.insert(chips, ui.node("text", {
					key = "plain-" .. tostring(index),
					spans = { ui.span(label, "muted") },
				}))
			end
		end
	end
	if #chips == 0 then
		return nil
	end
	return detail_section(key, title, { ui.node("row", { key = "chips", gap = "xs", wrap = true }, chips) })
end

local function questions_section(state: ViewState, detail: DetailView, task: Details, editable: boolean, pending: boolean): Node?
	local questions = task.questions or {}
	local is_archived = task.archived == true
	if #questions == 0 and is_archived then
		return nil
	end
	local open_count = 0
	local answered_count = 0
	local rows: { Node } = {}
	for i, q in questions do
		if type(q) == "table" then
			local q_num = if type(q.index) == "number" then q.index else i
			local body_text = if type(q.body) == "string" then q.body else (record_text(q) or "")
			local meta_parts: { string } = {}
			if type(q.author) == "string" and q.author ~= "" then
				table.insert(meta_parts, "Asked by " .. q.author)
			else
				table.insert(meta_parts, "Asked")
			end
			local q_date = display_task_date(if type(q.createdAt) == "string" then q.createdAt else nil, true)
			if q_date then table.insert(meta_parts, q_date) end
			local ans_list: { any } = {}
			if type(q.answers) == "table" then
				for _, entry in q.answers do
					if type(entry) == "table" and type(entry.body) == "string" and data.trim(entry.body) ~= "" then
						table.insert(ans_list, entry)
					end
				end
			end
			if #ans_list == 0 and type(q.answer) == "table" and type(q.answer.body) == "string" and data.trim(q.answer.body) ~= "" then
				table.insert(ans_list, q.answer)
			end
			local is_answered = #ans_list > 0
			if is_answered then
				answered_count += 1
				local card_children: { Node } = {
					ui.node("text", { key = "q-body", spans = { ui.span("Q" .. tostring(q_num) .. " · answered  ", "muted mono"), ui.span(body_text, "strong") } }),
					ui.node("text", { key = "q-meta", role = "backlog-form-meta", spans = { ui.span(table.concat(meta_parts, " · "), "muted") } }),
				}
				local has_dec = type(q.decisionId) == "string" and q.decisionId ~= ""
				local allow_multi = data.supports_multi_answer(state.cli_version)
				local multi = #ans_list > 1
				for ai, a in ans_list do
					local a_num = if type(a.index) == "number" then a.index else ai
					local prefix = if multi then "A" .. tostring(a_num) .. ": " else "A: "
					if multi and not has_dec then
						table.insert(card_children, ui.node("row", { key = "a-body-" .. tostring(ai), gap = "sm", align = "center", justify = "between" }, {
							ui.node("text", { key = "txt", spans = { ui.span(prefix, "accent"), a.body }, grow = 1 }),
							ui.button("Promote", {
								key = "promote-a-" .. tostring(a_num), size = "sm", variant = "quiet", busy = pending,
								actions = { click = "promote-answer=" .. tostring(q_num) .. "|" .. tostring(a_num) },
								disabled = not editable or pending,
							}),
						}))
					else
						table.insert(card_children, ui.node("text", { key = "a-body-" .. tostring(ai), spans = { ui.span(prefix, "accent"), a.body } }))
					end
					if multi then
						local per_meta: { string } = {}
						if type(a.author) == "string" and a.author ~= "" then table.insert(per_meta, a.author) end
						local per_date = display_task_date(if type(a.createdAt) == "string" then a.createdAt else nil, true)
						if per_date then table.insert(per_meta, per_date) end
						if #per_meta > 0 then
							table.insert(card_children, ui.node("text", { key = "a-meta-" .. tostring(ai), role = "backlog-form-meta", spans = { ui.span(table.concat(per_meta, " · "), "muted") } }))
						end
					end
				end
				local footer_nodes: { Node } = {}
				if not multi then
					local ans = ans_list[1]
					local a_meta: { string } = {}
					if type(ans.author) == "string" and ans.author ~= "" then table.insert(a_meta, ans.author) end
					local a_date = display_task_date(if type(ans.createdAt) == "string" then ans.createdAt else nil, true)
					if a_date then table.insert(a_meta, a_date) end
					if #a_meta > 0 then
						table.insert(footer_nodes, ui.node("text", { key = "a-meta", role = "backlog-form-meta", spans = { ui.span(table.concat(a_meta, " · "), "muted") } }))
					end
				end
				if has_dec then
					local dec_label = "↗ " .. q.decisionId .. (if multi and type(q.decisionAnswer) == "number" then " (A" .. tostring(q.decisionAnswer) .. ")" else "")
					table.insert(footer_nodes, ui.button(dec_label, {
						key = "open-q-dec", size = "sm", variant = "quiet", role = "backlog-dep-chip",
						actions = { click = "open-decision=" .. q.decisionId },
					}))
				elseif not multi then
					table.insert(footer_nodes, ui.button("Promote to decision", {
						key = "promote-q", size = "sm", variant = "quiet", busy = pending,
						actions = { click = "promote-answer=" .. tostring(q_num) },
						disabled = not editable or pending,
					}))
				end
				if #footer_nodes > 0 then
					table.insert(card_children, ui.node("row", { key = "a-footer", gap = "sm", align = "center", wrap = true }, footer_nodes))
				end
				if allow_multi and not is_archived then
					local draft = (detail.answer_drafts and detail.answer_drafts[q_num]) or { text = "", cursor = 0 }
					if detail.answer_index == q_num and detail.answer_error then
						table.insert(card_children, ui.text(ui.span(detail.answer_error, "warning")))
					end
					table.insert(card_children, ui.node("row", { key = "reply-row", gap = "xs", align = "center" }, {
						ui.node("input", {
							key = "answer-input-" .. tostring(q_num),
							text = draft.text, cursor = draft.cursor, anchor = draft.anchor,
							placeholder = "Add a follow-up reply…", aria = "Reply to question " .. tostring(q_num),
							disabled = not editable or detail.answer_saving == true,
							grow = 1,
							basis = 0,
						}),
						ui.button("Reply", {
							key = "submit-answer-" .. tostring(q_num), size = "sm", variant = "quiet",
							role = "backlog-answer-btn",
							busy = detail.answer_saving == true and detail.answer_index == q_num,
							actions = { click = "submit-answer=" .. tostring(q_num) },
							disabled = not editable or detail.answer_saving == true,
						}),
					}))
				end
				table.insert(rows, ui.node("col", { key = "q-" .. tostring(q_num), role = "backlog-question-card", gap = "xs" }, card_children))
			else
				open_count += 1
				local draft = (detail.answer_drafts and detail.answer_drafts[q_num]) or { text = "", cursor = 0 }
				local card_items: { Node } = {
					ui.node("text", { key = "q-body", spans = { ui.span("Q" .. tostring(q_num) .. " · open  ", "warning mono"), ui.span(body_text, "strong") } }),
					ui.node("text", { key = "q-meta", role = "backlog-form-meta", spans = { ui.span(table.concat(meta_parts, " · "), "muted") } }),
				}
				if detail.answer_index == q_num and detail.answer_error then
					table.insert(card_items, ui.text(ui.span(detail.answer_error, "warning")))
				end
				if not is_archived then
					table.insert(card_items, ui.node("row", { key = "answer-row", gap = "xs", align = "center" }, {
						ui.node("input", {
							key = "answer-input-" .. tostring(q_num),
							text = draft.text, cursor = draft.cursor, anchor = draft.anchor,
							placeholder = "Write an answer…", aria = "Answer for question " .. tostring(q_num),
							disabled = not editable or detail.answer_saving == true,
							grow = 1,
							basis = 0,
						}),
						ui.button("Answer", {
							key = "submit-answer-" .. tostring(q_num), size = "sm", variant = "default",
							role = "backlog-answer-btn",
							busy = detail.answer_saving == true and detail.answer_index == q_num,
							actions = { click = "submit-answer=" .. tostring(q_num) },
							disabled = not editable or detail.answer_saving == true,
						}),
					}))
				end
				table.insert(rows, ui.node("col", { key = "q-" .. tostring(q_num), role = "backlog-question-card-open", gap = "xs" }, card_items))
			end
		end
	end
	if not is_archived then
		local ask_draft = detail.ask_draft or { text = "", cursor = 0 }
		if detail.ask_error then
			table.insert(rows, ui.text(ui.span(detail.ask_error, "warning")))
		end
		table.insert(rows, ui.node("row", { key = "ask-row", gap = "xs", align = "center" }, {
			ui.node("input", {
				key = "ask-input",
				text = ask_draft.text, cursor = ask_draft.cursor, anchor = ask_draft.anchor,
				placeholder = "Ask a question about this task…", aria = "Ask a question about this task",
				disabled = not editable or detail.ask_saving == true,
				grow = 1,
				basis = 0,
			}),
			ui.button("Ask a question", {
				key = "submit-ask", size = "sm", variant = "default",
				busy = detail.ask_saving == true,
				actions = { click = "submit-ask" },
				disabled = not editable or detail.ask_saving == true,
			}),
		}))
	end
	local count_label = tostring(open_count) .. " open · " .. tostring(answered_count) .. " answered"
	local section_children: { Node } = {
		ui.node("row", { key = "heading-row", gap = "sm", align = "center" }, {
			ui.node("text", { key = "heading", role = "backlog-form-section-title", spans = { ui.span("Questions & answers", "muted") } }),
			ui.node("text", { key = "counts", role = "backlog-form-meta", spans = { ui.span(count_label, "muted") } }),
		}),
	}
	for _, r in rows do
		table.insert(section_children, r)
	end
	return ui.node("col", { key = "questions", role = "backlog-detail-section", gap = "sm" }, section_children)
end

local function subtask_links_section(entries: { any }?): Node?
	if not entries or #entries == 0 then
		return nil
	end
	local chips: { Node } = {}
	for i, entry in entries do
		local id: string? = nil
		local label = ""
		if type(entry) == "string" then
			local trimmed = data.trim(entry)
			if trimmed ~= "" then
				id = trimmed
				label = trimmed
			end
		elseif type(entry) == "table" and type(entry.id) == "string" then
			id = entry.id
			label = entry.id .. (if type(entry.title) == "string" and entry.title ~= "" then " · " .. entry.title else "")
		end
		if id then
			table.insert(chips, ui.button("↳ " .. label, {
				key = "sub-" .. tostring(i) .. "-" .. id,
				size = "sm", variant = "quiet", role = "backlog-dep-chip",
				actions = { click = "open-task=" .. id },
			}))
		end
	end
	if #chips == 0 then
		return nil
	end
	return detail_section("subtasks", "Subtasks", { ui.node("row", { key = "chips", gap = "xs", wrap = true }, chips) })
end

		append_section(body, records_section("References", task.references))
		append_section(body, cross_link_section("documentation", "Documentation", task.documentation, "doc-", "open-doc"))
		append_section(body, cross_link_section("decisions", "Decisions", task.decisions, "decision-", "open-decision"))
		append_section(body, records_section("Resolved decisions", task.resolvedDecisions))
		append_section(body, records_section("Decision notices", task.decisionNotices))
		append_section(body, records_section("Modified files", task.modifiedFiles))
		append_section(body, subtask_links_section(task.subtasks))
		append_section(body, text_section("Implementation plan", task.implementationPlan))
		append_section(body, text_section("Implementation notes", task.implementationNotes))
		append_section(body, records_section("Comments", task.comments))
		append_section(body, questions_section(state, detail, task, deps.can_write(state), pending))
		append_section(body, dependency_graph_section(depends_on, blocks))
		append_section(body, text_section("Final summary", task.finalSummary))
		append_section(body, workflow_history_section(state, task))
		if #body == 1 then
			table.insert(body, ui.text(ui.span("No additional details", "muted")))
		end
		local actions_body: { Node } = {}
		if detail.confirm_action == "archive" then
			table.insert(actions_body, ui.node("col", { key = "confirm-archive", role = "backlog-detail-confirm", gap = "sm" }, {
				ui.text("Archive " .. task.id .. "? Moves it off the board while keeping its ID and links."),
				ui.node("row", { gap = "sm", wrap = true }, {
					ui.button("Confirm archive", {
						key = "confirm-archive-btn", variant = "primary", busy = pending,
						actions = { click = "confirm-archive" }, disabled = not deps.can_write(state) or pending,
					}),
					ui.button("Cancel", {
						key = "cancel-confirm", variant = "default",
						actions = { click = "cancel-detail-confirm" }, disabled = pending,
					}),
				}),
			}))
		elseif detail.confirm_action == "demote" then
			table.insert(actions_body, ui.node("col", { key = "confirm-demote", role = "backlog-detail-confirm", gap = "sm" }, {
				ui.text("Demote " .. task.id .. " back to Drafts? Moves it off the board and assigns a draft ID."),
				ui.node("row", { gap = "sm", wrap = true }, {
					ui.button("Confirm demote", {
						key = "confirm-demote-btn", variant = "primary", busy = pending,
						actions = { click = "confirm-demote" }, disabled = not deps.can_write(state) or pending,
					}),
					ui.button("Cancel", {
						key = "cancel-confirm", variant = "default",
						actions = { click = "cancel-detail-confirm" }, disabled = pending,
					}),
				}),
			}))
		elseif detail.confirm_action == "delete" then
			local final_status = state.all_statuses[#state.all_statuses]
			local is_final = if detail.confirm_completed ~= nil
				then detail.confirm_completed
				else (final_status ~= nil and string.lower(task.status) == string.lower(final_status))
			local warning = "Permanently delete " .. task.id .. "? It will be archived off the board and deleted."
				.. (if is_final then " Completed history will be permanently removed." else "")
			table.insert(actions_body, ui.node("col", { key = "confirm-delete", role = "backlog-detail-confirm-danger", gap = "sm" }, {
				ui.text(ui.span(warning, "warning")),
				ui.node("row", { gap = "sm", wrap = true }, {
					ui.button("Confirm delete", {
						key = "confirm-delete-btn", role = "backlog-danger-button", variant = "default", busy = pending,
						actions = { click = "confirm-delete" }, disabled = not deps.can_write(state) or pending,
					}),
					ui.button("Cancel", {
						key = "cancel-confirm", variant = "default",
						actions = { click = "cancel-detail-confirm" }, disabled = pending,
					}),
				}),
			}))
		else
			table.insert(actions_body, ui.node("row", { key = "danger-row", gap = "sm", wrap = true }, {
				ui.button("Demote", {
					key = "demote-task", icon = "edit", variant = "default", busy = pending,
					actions = { click = "prompt-demote" }, disabled = not deps.can_write(state) or pending,
				}),
				ui.button("Archive", {
					key = "archive-task", icon = "box", variant = "default", busy = pending,
					actions = { click = "prompt-archive" }, disabled = not deps.can_write(state) or pending,
				}),
				ui.button("Delete", {
					key = "delete-task", icon = "trash", role = "backlog-danger-button", variant = "default", busy = pending,
					actions = { click = "prompt-delete" }, disabled = not deps.can_write(state) or pending,
				}),
			}))
		end
		if not is_archived then
			table.insert(body, detail_section("actions", "Actions", actions_body))
		else
			table.insert(body, ui.node("text", {
				key = "archived-note", role = "backlog-form-meta",
				spans = { ui.span("Archived task (read-only)", "muted") },
			}))
		end
	else
		table.insert(body, ui.text("Loading task…"))
	end
	if side_panel then
		return ui.node("col", {
			key = "details", role = "backlog-detail-drawer", aria = "Task details", gap = "md",
		}, {
			ui.node("row", { key = "header", role = "backlog-drawer-header", gap = "sm", justify = "between" }, {
				metadata, ui.node("row", { key = "controls", gap = "xs" }, controls),
			}),
			ui.node("scroll", {
				key = "content-" .. string.gsub(detail.task.id, "%.", "_"),
				role = "backlog-detail-content", gap = "md", grow = 1,
			}, body),
		})
	end
	local rows = { ui.node("row", { key = "header", role = "backlog-detail-header", gap = "sm", justify = "between", align = "center" }, { metadata, ui.node("row", { key = "controls", gap = "sm", align = "center" }, controls) }) }
	for _, row in body do
		table.insert(rows, row)
	end
	return ui.node("col", { role = "backlog-detail-page", gap = "md" }, rows)
end

local function task_key(id: string): string
	return "task-" .. string.gsub(id, "%.", "_")
end

local function build_subtask_stats(state: ViewState): { [string]: { total: number, done: number } }
	local stats: { [string]: { total: number, done: number } } = {}
	local seen: { [string]: boolean } = {}
	local function scan(list: { Task }?)
		if not list then return end
		for _, t in list do
			if not seen[t.id] then
				seen[t.id] = true
				local parent = data.trim(t.parentTaskId or "")
				if parent ~= "" then
					local pk = string.lower(parent)
					local entry = stats[pk]
					if not entry then
						entry = { total = 0, done = 0 }
						stats[pk] = entry
					end
					entry.total += 1
					if status_tone(t.status) == "success" then
						entry.done += 1
					end
				end
			end
		end
	end
	scan(state.all_tasks)
	scan(state.completed_tasks)
	scan(state.archived_tasks)
	return stats
end

local function build_card_body(state: ViewState, task: Task, show_status: boolean, show_milestone: boolean, sub_stats_opt: { [string]: { total: number, done: number } }?): (Node, string)
	local tooltip_parts = { task.id }
	local top_left: { Node } = {}
	local top_right: { Node } = {}
	local chips: { Node } = {}
	if task.priority then
		local p_label = priority_label(task.priority)
		table.insert(tooltip_parts, p_label)
		table.insert(top_left, priority_icon(task.priority))
	end
	table.insert(top_left, ui.node("text", { key = "id", role = "backlog-card-id", spans = { ui.span(task.id, "mono muted") } }))
	if writes.pending(state.root, task.id) then
		table.insert(tooltip_parts, "Task change pending")
		table.insert(chips, ui.badge("Pending", "pending"))
	elseif state.move_error and state.move_error.id == task.id then
		table.insert(tooltip_parts, "Move failed")
		table.insert(chips, ui.badge("Move failed", "error"))
	end
	if show_status then
		local label = if task.status == "" then "No status" else task.status
		table.insert(tooltip_parts, label)
		table.insert(chips, ui.badge(label, status_tone(task.status)))
	end
	if task.isBlocked then
		table.insert(tooltip_parts, "Blocked")
	end
	local open_q = task.openQuestionCount or 0
	if task.needsFeedback then
		table.insert(tooltip_parts, "Needs feedback")
	end
	if open_q > 0 then
		table.insert(tooltip_parts, tostring(open_q) .. (if open_q == 1 then " question" else " questions"))
	end
	if task.isReady == false and show_not_ready(task) then
		table.insert(tooltip_parts, "Not ready")
		table.insert(chips, ui.badge("Not ready", "warning"))
	end
	local parent_id = data.trim(task.parentTaskId or "")
	if parent_id ~= "" then
		table.insert(tooltip_parts, "Subtask of " .. parent_id)
		table.insert(chips, ui.node("badge", {
			key = "parent",
			text = "↳ " .. parent_id,
			tone = "neutral",
			role = "backlog-parent-badge",
		}))
	end
	if task.type and data.trim(task.type) ~= "" then
		table.insert(tooltip_parts, task.type)
		table.insert(chips, type_badge(task.type))
	end
	if task.labels and #task.labels > 0 then
		table.insert(tooltip_parts, "#" .. table.concat(task.labels, " #"))
		for _, label in task.labels do
			table.insert(chips, label_badge(label))
		end
	end
	local milestone_raw = record_text(task.milestone)
	local milestone = if milestone_raw then milestones.display_label(milestone_raw, state.milestone_labels) else nil
	if milestone and milestone ~= "" then
		table.insert(tooltip_parts, milestone)
	end
	local assignees_text: string? = if task.assignees and #task.assignees > 0 then table.concat(task.assignees, ", ") else nil
	if assignees_text then
		table.insert(tooltip_parts, assignees_text)
	end

	local footer_left_parts: { string } = {}
	if task.dueDate and data.trim(task.dueDate) ~= "" then
		table.insert(tooltip_parts, "Due " .. task.dueDate)
		table.insert(footer_left_parts, "Due " .. task.dueDate)
	elseif task.updatedAt then
		local updated = display_task_date(task.updatedAt, true)
		if updated then
			table.insert(footer_left_parts, updated)
		end
	end
	local criteria = task.acceptanceCriteriaCount
	local criteria_done = task.acceptanceCriteriaCompleted
	if criteria and criteria > 0 and criteria_done then
		table.insert(tooltip_parts, tostring(criteria_done) .. "/" .. tostring(criteria) .. " accepted")
	end

	local sub_stats = sub_stats_opt or build_subtask_stats(state)
	local sub = sub_stats[string.lower(task.id)]
	local has_subtasks = sub ~= nil and sub.total > 0
	if has_subtasks and sub then
		table.insert(tooltip_parts, tostring(sub.done) .. "/" .. tostring(sub.total) .. " subtasks")
	end
	local has_feedback = open_q > 0 or task.needsFeedback == true
	local has_ac = criteria ~= nil and criteria > 0 and criteria_done ~= nil
	local milestone_in_meta = show_milestone and milestone ~= nil and milestone ~= "" and not has_feedback and not has_ac and not has_subtasks
	local milestone_below_meta = show_milestone and milestone ~= nil and milestone ~= "" and (has_feedback or has_ac or has_subtasks)

	if milestone_in_meta and milestone then
		table.insert(top_right, ui.node("text", {
			key = "milestone", role = "backlog-card-milestone",
			spans = { ui.span(milestone, "muted") },
			truncate = "end",
		}))
	end
	if has_feedback then
		local q_label = if open_q > 0 then tostring(open_q) else ""
		local q_tip = if open_q > 0
			then tostring(open_q) .. (if open_q == 1 then " open question" else " open questions")
			else "Needs feedback"
		table.insert(top_right, ui.button(q_label, {
			key = "feedback",
			role = "backlog-card-feedback",
			icon = "message",
			size = "sm",
			variant = "quiet",
			title = q_tip,
			aria = q_tip,
		}))
	end
	if has_subtasks and sub then
		local all_sub = sub.done >= sub.total
		local sub_tip = tostring(sub.done) .. "/" .. tostring(sub.total) .. " subtasks done"
		table.insert(top_right, ui.node("text", {
			key = "subtasks",
			role = "backlog-card-ac",
			spans = { ui.span("↳ " .. tostring(sub.done) .. "/" .. tostring(sub.total), if all_sub then "success" else "muted") },
			title = sub_tip,
			aria = sub_tip,
		}))
	end
	if has_ac and criteria and criteria_done then
		local all_done = criteria_done >= criteria
		local ac_glyph = if all_done then "● " else "○ "
		local ac_tip = tostring(criteria_done) .. "/" .. tostring(criteria) .. " accepted"
		table.insert(top_right, ui.node("text", {
			key = "ac",
			role = "backlog-card-ac",
			spans = { ui.span(ac_glyph .. tostring(criteria_done) .. "/" .. tostring(criteria), if all_done then "success" else "muted") },
			title = ac_tip,
			aria = ac_tip,
		}))
	end

	local meta_children: { Node } = {
		ui.node("row", { key = "left", role = "backlog-card-meta-left", gap = "sm", align = "center" }, top_left),
	}
	if #top_right > 0 then
		table.insert(meta_children, ui.node("row", { key = "right", role = "backlog-card-meta-right", gap = "xs", align = "center" }, top_right))
	end

	local card_children: { Node } = {
		ui.node("row", { key = "meta-row", role = "backlog-card-meta-row", gap = "sm", align = "center", justify = "between", min = { w = 0 } }, meta_children),
	}
	if milestone_below_meta and milestone then
		table.insert(card_children, ui.node("text", {
			key = "milestone-line", role = "backlog-card-milestone-line",
			spans = { ui.span(milestone, "muted") },
			truncate = "end",
		}))
	end
	table.insert(card_children, ui.node("text", { key = "title", role = "backlog-card-title", spans = { ui.span(task.title, "strong") }, min = { w = 0 } }))
	if #chips > 0 then
		table.insert(card_children, ui.node("row", { key = "chips", role = "backlog-card-chips", gap = "xs", wrap = true, min = { w = 0 } }, chips))
	end
	if #footer_left_parts > 0 or task.isBlocked or assignees_text then
		local footer_children: { Node } = {}
		local has_left = #footer_left_parts > 0 or task.isBlocked == true
		if has_left then
			local left_nodes: { Node } = {}
			if #footer_left_parts > 0 then
				table.insert(left_nodes, ui.node("text", {
					key = "date-text", role = "backlog-card-date",
					spans = { ui.span(table.concat(footer_left_parts, " · "), "muted") },
				}))
			end
			if task.isBlocked then
				local lookup_tasks = state.all_tasks
				if (state.completed_tasks and #state.completed_tasks > 0) or (state.archived_tasks and #state.archived_tasks > 0) then
					local merged: { Task } = {}
					for _, t in state.all_tasks do table.insert(merged, t) end
					for _, t in state.completed_tasks or {} do table.insert(merged, t) end
					for _, t in state.archived_tasks or {} do table.insert(merged, t) end
					lookup_tasks = merged
				end
				local blockers = flow.dependency_info(task.id, task.dependencies, task.isBlocked, lookup_tasks, state.all_statuses)
				local blocker_count = #blockers
				local label = if blocker_count > 0 then "⊘ " .. tostring(blocker_count) else "⊘"
				local tip = if blocker_count > 0
					then "Blocked by " .. table.concat(blockers, ", ")
					else "Blocked"
				table.insert(left_nodes, ui.node("badge", {
					key = "blocked-badge",
					role = "backlog-card-blocked",
					text = label,
					tone = "error",
					title = tip,
					aria = tip,
				}))
			end
			table.insert(footer_children, ui.node("row", {
				key = "date", gap = "xs", align = "center",
			}, left_nodes))
		end
		if assignees_text then
			table.insert(footer_children, ui.node("text", {
				key = "assignee", role = "backlog-card-assignee",
				spans = { assignees_text },
			}))
		end
		table.insert(card_children, ui.node("row", {
			key = "footer", role = "backlog-card-footer", gap = "sm", wrap = true, min = { w = 0 },
			align = "center", justify = if has_left and assignees_text then "between" else "start",
		}, footer_children))
	end

	return ui.node("col", { key = "card", role = "backlog-card-body", gap = "xs", align = "stretch", min = { w = 0 } }, card_children), table.concat(tooltip_parts, " · ")
end

local function task_item(state: ViewState, task: Task, show_status: boolean, drop: string?, sub_stats: { [string]: { total: number, done: number } }): Node
	local card_body, summary = build_card_body(state, task, show_status, true, sub_stats)
	return ui.node("item", {
		key = task_key(task.id),
		label = task.title,
		title = task.title .. "\n" .. summary,
		drop = drop,
	}, {
		card_body,
	})
end

local function column_view(state: ViewState, deps: Deps, column: Column, index: number, active: boolean, compact: boolean, sub_stats: { [string]: { total: number, done: number } }): Node
	local items = {}
	local editable = deps.can_write(state) and not column.unknown
	local drop = if editable then "move-task" else nil
	for _, task in column.tasks do
		table.insert(items, task_item(state, task, column.unknown == true, drop, sub_stats))
	end
	local key = "column-" .. tostring(index)
	local path = "main.columns." .. key .. ".tasks."
	local header: { Node } = {}
	if not compact then
		local glyph = status_glyph(column.label, column.unknown)
		local glyph_role = "backlog-column-glyph-" .. (if column.unknown then "warning" else status_tone(column.label))
		table.insert(header, ui.node("row", { key = "title", gap = "sm", align = "center" }, {
			ui.node("text", { key = "glyph", role = glyph_role, spans = { glyph } }),
			ui.text(ui.span(column.label, if active then "strong accent" else "strong")),
			ui.badge(tostring(#column.tasks), if active then "accent" else "neutral"),
		}))
	end
	local add_action = "new-in-lane=" .. column.label
	local header_right: { Node } = {}
	if not column.unknown and status_tone(column.label) == "success" and #column.tasks > 0 then
		table.insert(header_right, ui.button("", {
			key = "archive-done", icon = "box", size = "sm", variant = "quiet",
			title = "Archive all " .. column.label .. " tasks",
			aria = "Archive all " .. column.label .. " tasks",
			actions = { click = "prompt-archive-done=" .. column.label },
			disabled = not editable,
		}))
	end
	if not column.unknown then
		local label = "Add card to " .. column.label
		table.insert(header_right, ui.button("", {
			key = "add", icon = "plus", size = "sm", variant = "quiet", title = label, aria = label,
			actions = { click = add_action }, disabled = not editable,
		}))
	end
	if #header_right > 0 then
		table.insert(header, ui.node("row", { key = "col-actions", gap = "xs", align = "center" }, header_right))
	end
	local list
	if #items == 0 then
		local empty_label = if filters.is_active(state.filters) then "No matching tasks" else "No tasks"
		local empty_children: { Node } = {
			ui.text(ui.span(empty_label, "muted")),
		}
		if not column.unknown then
			table.insert(empty_children, ui.button("Add card", {
				key = "add-card", icon = "plus", size = "sm", variant = "quiet",
				actions = { click = add_action }, disabled = not editable,
			}))
		end
		list = ui.node("col", { key = "empty", role = "backlog-empty-column", gap = "xs", align = "center" }, empty_children)
	else
		if editable and #items > 200 then
			-- Virtual list rows have no stable drag element. Keep editable cards mounted.
			table.insert(items, ui.node("spacer", { key = "drag-anchor", hidden = true }))
		end
		list = ui.node("list", {
			key = "tasks",
			role = "backlog-cards",
			selected = if active and state.selected then path .. task_key(state.selected) else nil,
			drag = if editable then "same-column" else nil,
			drop = drop,
		}, items)
	end
	local children = {}
	if #header > 0 then
		table.insert(children, ui.node("row", {
			key = "header", role = "backlog-column-header", gap = "sm", align = "center",
			justify = if compact then "end" else "between",
		}, header))
	end
	table.insert(children, list)
	if #items > 0 and not column.unknown then
		table.insert(children, ui.node("row", { key = "footer-add", role = "backlog-column-footer" }, {
			ui.button("Add card", {
				key = "add-card", icon = "plus", size = "sm", variant = "quiet",
				actions = { click = add_action }, disabled = not editable,
			}),
		}))
	end
	return ui.node("col", { key = key, role = "backlog-column", grow = 1, basis = 0, gap = "sm", drop = drop }, children)
end

local function uses_detail_panel(state: ViewState, cx: BlockCx): boolean
	if state.mode == "overview" or state.mode == "search" then
		return false
	end
	local sidebar_cols = if state.updated then 15 else 0
	return cx.cols >= math.max(115 + sidebar_cols, #state.columns * 27 + 40 + sidebar_cols)
end

local function sidebar_nav_item(active: boolean, key: string, label: string, icon: string, count: number?): Node
	local children: { Node } = {
		ui.button(label, {
			key = key,
			icon = icon,
			size = "sm",
			variant = "quiet",
			role = if active then "backlog-nav-btn-active" else "backlog-nav-btn",
			actions = { click = key },
			grow = 1,
		}),
	}
	if count ~= nil then
		table.insert(children, ui.node("text", {
			key = "count",
			role = if active then "backlog-nav-count-active" else "backlog-nav-count",
			spans = { ui.span(tostring(count), if active then "accent mono" else "muted mono") },
		}))
	end
	return ui.node("row", {
		key = "nav-" .. key,
		role = if active then "backlog-nav-row-active" else "backlog-nav-row",
		align = "center",
		justify = "between",
		gap = "xs",
		actions = { click = key },
		w = "100%",
	}, children)
end

local function sidebar(state: ViewState): Node
	local waiting = if state.stats and state.stats.summary.waitingOnHumanCount > 0 then state.stats.summary.waitingOnHumanCount else nil
	local nav = ui.node("col", { key = "nav", role = "backlog-sidebar-nav", gap = "xs", align = "stretch" }, {
		sidebar_nav_item(state.mode == "overview", "mode-overview", "Overview", "sparkles", waiting),
		sidebar_nav_item(state.mode == "tasks", "mode-tasks", "Tasks", "tasks", state.count),
		sidebar_nav_item(state.mode == "milestones", "mode-milestones", "Milestones", "milestone", #state.milestones),
		sidebar_nav_item(state.mode == "drafts", "mode-drafts", "Drafts", "edit", if state.drafts then #state.drafts else nil),
		sidebar_nav_item(state.mode == "docs", "mode-docs", "Docs", "layers", if state.docs then #state.docs else nil),
		sidebar_nav_item(state.mode == "decisions", "mode-decisions", "Decisions", "info", if state.decisions then #state.decisions else nil),
		sidebar_nav_item(state.mode == "search", "mode-search", "Search", "search", nil),
		sidebar_nav_item(state.mode == "settings", "mode-settings", "Settings", "sliders", nil),
	})
	return ui.node("col", { key = "sidebar", role = "backlog-sidebar", gap = "sm", align = "stretch" }, { nav })
end

local function toolbar(state: ViewState, deps: Deps): Node
	local title_row_children: { Node } = {}
	local ws_projects = state.workspace_projects or {}
	local switchable: { data.WorkspaceProject } = {}
	for _, proj in ws_projects do
		if type(proj.path) == "string" and paths.is_absolute(proj.path) then
			table.insert(switchable, proj)
		end
	end
	if #switchable >= 2 then
		local pills: { Node } = {}
		for i, proj in switchable do
			local p_path = proj.path :: string
			local is_cur = state.root ~= nil and paths.same_path(p_path, state.root)
			table.insert(pills, ui.button(proj.name or proj.key, {
				key = "ws-" .. tostring(i),
				size = "sm",
				variant = if is_cur then "primary" else "quiet",
				title = p_path,
				actions = { click = if is_cur then "" else "switch-project=" .. p_path },
				disabled = is_cur,
			}))
		end
		table.insert(title_row_children, ui.node("row", {
			key = "ws-switcher", role = "backlog-ws-switcher",
			gap = "xs", align = "center", wrap = true,
		}, pills))
	else
		table.insert(title_row_children, ui.node("text", { role = "backlog-project-title", spans = { ui.span(state.name or "Backlog Board", "strong") } }))
	end
	local identity: { Node } = {
		ui.node("row", { key = "title-row", gap = "sm", align = "center", wrap = true }, title_row_children),
	}
	local path = state.root or state.directory
	if path then
		table.insert(identity, ui.node("text", { role = "backlog-project-path", spans = { ui.span(path, "muted mono") }, truncate = "middle", title = path }))
	end
	local controls = {}
	if state.executable then
		local done_count = 0
		for _, task in state.all_tasks do
			if status_tone(task.status) == "success" then
				done_count += 1
			end
		end
		local summary: string
		if state.updated then
			local parts: { string } = {}
			if state.mode == "tasks" then
				local pct = if state.count > 0 then math.floor((done_count / state.count) * 100 + 0.5) else 0
				local total_blocks = 12
				local filled = if pct > 0 then math.max(1, math.floor((pct / 100) * total_blocks + 0.5)) else 0
				local empty = total_blocks - filled
				local count_text = if filters.is_active(state.filters)
					then tostring(state.filtered_count) .. " of " .. tostring(state.count) .. " shown"
					else tostring(done_count) .. " of " .. tostring(state.count)
				table.insert(controls, ui.node("row", { key = "tasks-progress", role = "backlog-header-progress", gap = "sm", align = "center" }, {
					ui.node("text", {
						key = "bar", role = "backlog-header-bar",
						spans = {
							if filled > 0 then ui.span(string.rep("━", filled), "accent") else "",
							if empty > 0 then ui.span(string.rep("━", empty), "muted") else "",
						},
					}),
					ui.node("text", { key = "pct", spans = { ui.span(tostring(pct) .. "%", "strong") } }),
					ui.node("text", { key = "ratio", spans = { ui.span(count_text, "muted") } }),
				}))
				summary = ""
			elseif state.mode == "overview" then
				local s = state.stats and state.stats.summary
				if s then
					table.insert(parts, tostring(s.openTasks) .. " open")
					table.insert(parts, tostring(math.floor(s.completionPercentage + 0.5)) .. "% done")
				end
				table.insert(parts, "Updated " .. state.updated)
				summary = table.concat(parts, " · ")
			elseif state.mode == "search" then
				local n = if state.global_search_results then #state.global_search_results else 0
				if data.trim(state.global_search_draft.text) ~= "" then
					table.insert(parts, tostring(n) .. (if n == 1 then " result" else " results"))
				else
					table.insert(parts, "Global search")
				end
				table.insert(parts, "Updated " .. state.updated)
				summary = table.concat(parts, " · ")
			elseif state.mode == "settings" then
				table.insert(parts, "Config & health")
				table.insert(parts, "Updated " .. state.updated)
				summary = table.concat(parts, " · ")
			elseif state.mode == "milestones" then
				local active_n = #state.milestones
				table.insert(parts, tostring(active_n) .. (if active_n == 1 then " milestone" else " milestones"))
				if #state.archived_milestones > 0 then
					table.insert(parts, tostring(#state.archived_milestones) .. " archived")
				end
				table.insert(parts, "Updated " .. state.updated)
				summary = table.concat(parts, " · ")
			elseif state.mode == "drafts" then
				local n = if state.drafts then #state.drafts else 0
				table.insert(parts, tostring(n) .. (if n == 1 then " draft" else " drafts"))
				table.insert(parts, "Updated " .. state.updated)
				summary = table.concat(parts, " · ")
			elseif state.mode == "docs" then
				local n = if state.docs then #state.docs else 0
				table.insert(parts, tostring(n) .. (if n == 1 then " doc" else " docs"))
				table.insert(parts, "Updated " .. state.updated)
				summary = table.concat(parts, " · ")
			elseif state.mode == "decisions" then
				local n = if state.decisions then #state.decisions else 0
				table.insert(parts, tostring(n) .. (if n == 1 then " decision" else " decisions"))
				table.insert(parts, "Updated " .. state.updated)
				summary = table.concat(parts, " · ")
			else
				summary = "Updated " .. state.updated
			end
		else
			summary = "Loading Backlog.md project…"
		end
		if (state.loading or state.updated) and summary ~= "" then
			table.insert(controls, ui.text(ui.span(summary, "muted")))
		end
		local detail = state.detail
		table.insert(controls, if detail then action_button("Refresh task", "retry-detail", "r", not detail.data and not detail.error, "refresh")
			else action_button("Refresh", "refresh", "r", state.loading or state.refreshing, "refresh"))
		table.insert(controls, ui.button("?", {
			key = "shortcuts-help", size = "sm", variant = "quiet",
			role = "backlog-help-button",
			title = "Keyboard shortcuts (?)", aria = "Keyboard shortcuts",
			actions = { click = "toggle-shortcuts" },
		}))
		if not detail and state.updated then
			if state.mode == "milestones" then
				table.insert(controls, ui.button("New milestone", {
					key = "new-milestone", icon = "plus", role = "backlog-new-task", variant = "primary", keys = { "n" },
					actions = { click = "new-milestone" }, disabled = not deps.can_write(state),
				}))
			elseif state.mode == "drafts" then
				table.insert(controls, ui.button("New draft", {
					key = "new-draft", icon = "plus", role = "backlog-new-task", variant = "primary", keys = { "n" },
					actions = { click = "new-draft" }, disabled = not deps.can_write(state),
				}))
			elseif state.mode == "docs" then
				table.insert(controls, ui.button("New doc", {
					key = "new-doc", icon = "plus", role = "backlog-new-task", variant = "primary", keys = { "n" },
					actions = { click = "new-doc" }, disabled = not deps.can_write(state),
				}))
			elseif state.mode == "decisions" then
				table.insert(controls, ui.button("New decision", {
					key = "new-decision", icon = "plus", role = "backlog-new-task", variant = "primary", keys = { "n" },
					actions = { click = "new-decision" }, disabled = not deps.can_write(state),
				}))
			elseif state.mode == "overview" or state.mode == "search" or state.mode == "settings" then
				-- No primary create button in Overview, Search, or Settings views.
			else
				table.insert(controls, ui.button("New task", {
					key = "new-task", icon = "plus", role = "backlog-new-task", variant = "primary", keys = { "n" },
					actions = { click = "new-task" }, disabled = not deps.can_write(state),
				}))
			end
		end
	end
	return ui.node("row", { key = "toolbar", role = "backlog-toolbar", gap = "md", wrap = true, align = "center", justify = "between" }, {
		ui.node("col", { gap = "xs", grow = 1, min = { w = "20ch" } }, identity),
		ui.node("row", { gap = "sm", wrap = true, align = "center" }, controls),
	})
end

local function with_sidebar(state: ViewState, deps: Deps, body: Node): Node
	if not state.updated then
		return body
	end
	local wrapped_body = table.clone(body)
	wrapped_body.key = "body"
	return ui.node("col", { role = "backlog-shell", grow = 1, min = { h = 0 } }, {
		toolbar(state, deps),
		ui.node("row", { key = "workspace", role = "backlog-workspace", grow = 1, min = { h = 0 }, align = "stretch" }, {
			sidebar(state),
			wrapped_body,
		}),
	})
end

local function filter_select(state: ViewState, key: string, label: string, options: { any }, placeholder: string): Node
	local current = filters.field_value(state.filters, key)
	return ui.node("row", {
		key = "wrap-" .. key, role = "backlog-filter-chip", gap = "sm", align = "center",
	}, {
		ui.node("text", { key = "label", role = "backlog-filter-label", spans = { ui.span(label, "muted") } }),
		ui.node("select", {
			key = "filter-" .. key,
			variant = "quiet",
			value = current,
			options = options,
			placeholder = placeholder,
			aria = label,
			open = state.filter_select_open[key] == true,
			active = state.filter_select_active[key] or current,
		}),
	})
end

local function me_assignee(state: ViewState): string?
	if state.config_entries then
		for _, entry in state.config_entries do
			if entry.key == "defaultAssignee" then
				local cleaned = string.gsub(entry.value, "[%[%]]", "")
				local first = string.match(cleaned, "^%s*([^,]+)")
				if first then
					local trimmed = data.trim(first)
					if trimmed ~= "" then
						return trimmed
					end
				end
			end
		end
	end
	local seen: { [string]: boolean } = {}
	local unique: string? = nil
	local count = 0
	for _, task in state.all_tasks do
		for _, a in task.assignees or {} do
			local trimmed = data.trim(a)
			local key = string.lower(trimmed)
			if trimmed ~= "" and not seen[key] then
				seen[key] = true
				unique = trimmed
				count += 1
				if count > 1 then
					return nil
				end
			end
		end
	end
	return if count == 1 then unique else nil
end

local function quick_filter_bar(state: ViewState): Node?
	if state.tasks_view == "list" and state.list_scope ~= "active" then
		return nil
	end
	local today = os.date("%Y-%m-%d") :: string
	local waiting_n, overdue_n, blocked_n = 0, 0, 0
	for _, task in state.all_tasks do
		if (task.openQuestionCount or 0) > 0 or task.needsFeedback == true then
			waiting_n += 1
		end
		if task.isBlocked == true then
			blocked_n += 1
		end
		local due = calendar.extract_date(task.dueDate)
		if due and calendar.is_overdue(due, today, status_tone(task.status) == "success") then
			overdue_n += 1
		end
	end
	local pills: { Node } = {}
	if waiting_n > 0 or state.filters.waiting_only then
		local label = if waiting_n == 1 then "1 waiting for you"
			elseif waiting_n > 1 then tostring(waiting_n) .. " waiting for you"
			else "Waiting for you"
		table.insert(pills, ui.button(label, {
			key = "qf-waiting",
			icon = "message",
			size = "sm",
			variant = if state.filters.waiting_only then "primary" else "default",
			role = if state.filters.waiting_only then "backlog-qf-waiting-active" else "backlog-qf-waiting",
			actions = { click = "toggle-waiting-filter" },
		}))
	end
	if overdue_n > 0 or state.filters.overdue_only then
		local label = if overdue_n > 0 then "Overdue (" .. tostring(overdue_n) .. ")" else "Overdue"
		table.insert(pills, ui.button(label, {
			key = "qf-overdue",
			icon = "warning",
			size = "sm",
			variant = if state.filters.overdue_only then "primary" else "default",
			role = if state.filters.overdue_only then "backlog-qf-overdue-active" else "backlog-qf-overdue",
			actions = { click = "toggle-overdue-filter" },
		}))
	end
	if blocked_n > 0 or state.filters.blocked_only then
		local label = if blocked_n > 0 then "Blocked (" .. tostring(blocked_n) .. ")" else "Blocked"
		table.insert(pills, ui.button(label, {
			key = "qf-blocked",
			size = "sm",
			variant = if state.filters.blocked_only then "primary" else "default",
			role = if state.filters.blocked_only then "backlog-qf-blocked-active" else "backlog-qf-blocked",
			actions = { click = "toggle-blocked-filter" },
		}))
	end
	local me = me_assignee(state)
	if me then
		local active = string.lower(state.filters.assignee) == string.lower(me)
		table.insert(pills, ui.button("Mine (" .. me .. ")", {
			key = "qf-mine",
			icon = "user",
			size = "sm",
			variant = if active then "primary" else "default",
			actions = { click = "toggle-mine-filter=" .. me },
		}))
	end
	if #pills == 0 then
		return nil
	end
	return ui.node("row", {
		key = "quick-filters",
		role = "backlog-quick-filters",
		gap = "xs",
		wrap = true,
		align = "center",
	}, pills)
end

local function filter_controls(state: ViewState): { Node }
	local nodes: { Node } = {}
	local active = filters.is_active(state.filters)
	local dropdown_active = filters.dropdown_count(state.filters)
	local left: { Node } = {
		ui.node("row", { key = "view-switch", role = "backlog-view-switch", gap = "xs", align = "center" }, {
			ui.button("List", {
				key = "view-list", icon = "list", size = "sm",
				variant = if state.tasks_view == "list" then "default" else "quiet",
				actions = { click = "view-list" },
			}),
			ui.button("Board", {
				key = "view-board", icon = "kanban", size = "sm",
				variant = if state.tasks_view == "board" then "default" else "quiet",
				actions = { click = "view-board" },
			}),
			ui.button("Flow", {
				key = "view-flow", icon = "git-branch", size = "sm",
				variant = if state.tasks_view == "flow" then "default" else "quiet",
				actions = { click = "view-flow" },
			}),
			ui.button("Calendar", {
				key = "view-calendar", icon = "calendar", size = "sm",
				variant = if state.tasks_view == "calendar" then "default" else "quiet",
				actions = { click = "view-calendar" },
			}),
		}),
	}
	if state.tasks_view == "board" then
		table.insert(left, ui.button("Lanes", {
			key = "lanes-toggle",
			icon = "columns",
			size = "sm",
			variant = if state.board_lanes then "primary" else "default",
			title = "Toggle milestone swimlanes",
			actions = { click = "toggle-board-lanes" },
		}))
	end
	if state.tasks_view == "board" or state.tasks_view == "calendar" or (state.tasks_view == "list" and state.list_scope == "active") then
		table.insert(left, ui.button("Ready", {
			key = "ready-toggle",
			icon = "check",
			size = "sm",
			variant = if state.filters.ready_only then "primary" else "default",
			actions = { click = "toggle-ready-filter" },
		}))
	end
	if active then
		table.insert(left, ui.button("Clear filters", {
			key = "clear-filters",
			icon = "x",
			size = "sm",
			variant = "quiet",
			actions = { click = "clear-filters" },
		}))
	end
	local filter_btn_label = if dropdown_active > 0 then "Filter (" .. tostring(dropdown_active) .. ")" else "Filter"
	local right: { Node } = {
		ui.node("row", { key = "search-wrap", role = "backlog-search-wrap", grow = 1, basis = 0, min = { w = "18ch" } }, {
			ui.node("input", {
				key = "search",
				text = state.search_draft.text,
				cursor = state.search_draft.cursor,
				anchor = state.search_draft.anchor,
				icon = "search",
				placeholder = "Search tasks",
				aria = "Search tasks",
				keys = { "/" },
				clear = true,
				grow = 1,
				basis = 0,
			}),
		}),
		ui.button(filter_btn_label, {
			key = "toggle-filters",
			icon = "funnel",
			size = "sm",
			variant = if state.filters_open or dropdown_active > 0 then "default" else "quiet",
			actions = { click = "toggle-filters" },
		}),
	}
	table.insert(nodes, ui.node("row", {
		key = "filter-bar", role = "backlog-filter-bar", gap = "md", wrap = true, align = "center", justify = "between",
	}, {
		ui.node("row", { key = "left", gap = "sm", align = "center", wrap = true }, left),
		ui.node("row", { key = "right", role = "backlog-filter-right", gap = "sm", align = "center", grow = 1, min = { w = "24ch" } }, right),
	}))
	local qf = quick_filter_bar(state)
	if qf then
		table.insert(nodes, qf)
	end
	if state.filters_open then
		local opts = state.filter_options
		table.insert(nodes, ui.node("row", {
			key = "filter-row", role = "backlog-filter-row", gap = "sm", wrap = true, align = "center",
		}, {
			filter_select(state, "status", "Status", opts.statuses, "All"),
			filter_select(state, "exclude_status", "Exclude status", opts.exclude_statuses, "None"),
			filter_select(state, "assignee", "Assignee", opts.assignees, "All"),
			filter_select(state, "label", "Labels", opts.labels, "All"),
			filter_select(state, "task_type", "Type", opts.types, "All"),
			filter_select(state, "priority", "Priority", opts.priorities, "All"),
			filter_select(state, "milestone", "Milestone", opts.milestones, "All"),
		}))
	end
	return nodes
end

local function list_task_row(state: ViewState, task: Task, sub_stats: { [string]: { total: number, done: number } }, depth: number, avail_cols: number): Node
	local indented = depth > 0
	local glyph = status_glyph(task.status, false)
	local glyph_role = "backlog-column-glyph-" .. status_tone(task.status)
	local children: { Node } = {}
	if indented then
		table.insert(children, ui.node("text", {
			key = "sub-arrow", role = "backlog-list-sub-arrow",
			spans = { ui.span("↳", "muted") },
		}))
	end
	table.insert(children, priority_icon(task.priority))
	table.insert(children, ui.node("text", {
		key = "id", role = "backlog-list-id",
		spans = { ui.span(task.id, "mono muted") },
	}))
	table.insert(children, ui.node("text", {
		key = "glyph", role = glyph_role,
		spans = { glyph },
	}))
	table.insert(children, ui.node("text", {
		key = "title", role = "backlog-list-title",
		spans = { task.title }, grow = 1, basis = 0, truncate = "end",
	}))
	local tags: { Node } = {}
	local parent_id = data.trim(task.parentTaskId or "")
	if not indented and parent_id ~= "" then
		table.insert(tags, ui.node("badge", {
			key = "parent", text = "↳ " .. parent_id, tone = "neutral", role = "backlog-parent-badge",
		}))
	end
	local sub = sub_stats[string.lower(task.id)]
	if sub and sub.total > 0 then
		local all_sub = sub.done >= sub.total
		table.insert(tags, ui.node("badge", {
			key = "subtasks",
			text = "↳ " .. tostring(sub.done) .. "/" .. tostring(sub.total),
			tone = if all_sub then "success" else "neutral",
		}))
	end
	local show_type = avail_cols >= 72
	local max_labels = if avail_cols >= 105 then 2
		elseif avail_cols >= 88 then 1
		else 0
	if show_type and task.type and data.trim(task.type) ~= "" then
		table.insert(tags, type_badge(task.type))
	end
	local all_labels = task.labels or {}
	if show_type then
		for i, label in all_labels do
			if i > max_labels then
				break
			end
			table.insert(tags, label_badge(label))
		end
		if #all_labels > max_labels then
			local extra_labels = {}
			for i = max_labels + 1, #all_labels do
				table.insert(extra_labels, "#" .. all_labels[i])
			end
			table.insert(tags, ui.node("badge", {
				key = "labels-more",
				text = "+" .. tostring(#extra_labels),
				tone = "neutral",
				role = "backlog-list-labels-more",
				title = table.concat(extra_labels, ", "),
			}))
		end
	end
	if #tags > 0 then
		table.insert(children, ui.node("row", {
			key = "tags", role = "backlog-list-tags",
			gap = "xs", align = "center",
		}, tags))
	end
	local date_text = display_task_date(task.updatedAt, true) or display_task_date(task.createdAt, false)
	if date_text and avail_cols >= 52 then
		table.insert(children, ui.node("text", {
			key = "date", role = "backlog-list-date",
			spans = { ui.span(date_text, "muted") },
		}))
	end
	local clamped_depth = math.min(depth, 3)
	local row_role = if clamped_depth == 0 then "backlog-list-row"
		elseif clamped_depth == 1 then "backlog-list-row-subtask"
		else "backlog-list-row-subtask-" .. tostring(clamped_depth)
	return ui.node("item", {
		key = task_key(task.id),
		label = task.title,
		title = task.id .. " · " .. task.status .. " · " .. task.title,
	}, {
		ui.node("row", {
			key = "row",
			role = row_role,
			gap = "sm", align = "center",
		}, children),
	})
end

local function ordered_list_items(state: ViewState, tasks: { Task }, sub_stats: { [string]: { total: number, done: number } }, avail_cols: number): { Node }
	local present: { [string]: boolean } = {}
	local children_by_parent: { [string]: { Task } } = {}
	for _, t in tasks do
		present[string.lower(t.id)] = true
	end
	for _, t in tasks do
		local parent = data.trim(t.parentTaskId or "")
		local pk = string.lower(parent)
		if parent ~= "" and present[pk] then
			if not children_by_parent[pk] then children_by_parent[pk] = {} end
			table.insert(children_by_parent[pk], t)
		end
	end
	local items: { Node } = {}
	local emitted: { [string]: boolean } = {}
	local function emit_tree(t: Task, depth: number)
		local lk = string.lower(t.id)
		if emitted[lk] then return end
		emitted[lk] = true
		table.insert(items, list_task_row(state, t, sub_stats, depth, avail_cols))
		for _, child in children_by_parent[lk] or {} do
			emit_tree(child, depth + 1)
		end
	end
	for _, t in tasks do
		local parent = data.trim(t.parentTaskId or "")
		local pk = string.lower(parent)
		if parent == "" or not present[pk] then
			emit_tree(t, 0)
		end
	end
	for _, t in tasks do
		emit_tree(t, 1)
	end
	return items
end

local function list_content(state: ViewState, avail_cols: number): { Node }
	local sub_stats = build_subtask_stats(state)
	local out: { Node } = {
		ui.node("row", { key = "list-scope", role = "backlog-list-scope", gap = "xs", align = "center" }, {
			ui.button("Active", {
				key = "scope-active", size = "sm",
				variant = if state.list_scope == "active" then "default" else "quiet",
				actions = { click = "list-scope-active" },
			}),
			ui.button("Completed", {
				key = "scope-completed", size = "sm",
				variant = if state.list_scope == "completed" then "default" else "quiet",
				actions = { click = "list-scope-completed" },
			}),
			ui.button("Archived", {
				key = "scope-archived", size = "sm",
				variant = if state.list_scope == "archived" then "default" else "quiet",
				actions = { click = "list-scope-archived" },
			}),
		}),
	}
	local body: { Node } = {}
	if state.list_scope ~= "active" then
		if state.scope_error then
			table.insert(body, ui.text(ui.span(state.scope_error, "warning")))
		end
		if state.scope_loading then
			table.insert(body, ui.text(ui.span("Loading " .. state.list_scope .. " tasks…", "muted")))
		else
			local raw = if state.list_scope == "completed" then (state.completed_tasks or {}) else (state.archived_tasks or {})
			local visible = filters.filter_tasks(raw, state.filters, state.milestone_labels)
			if #visible == 0 then
				table.insert(body, ui.node("text", {
					key = "empty", role = "backlog-milestone-empty",
					spans = { ui.span("No " .. state.list_scope .. " tasks", "muted") },
				}))
			else
				table.insert(body, ui.node("col", { key = "scope-group", role = "backlog-list-group", gap = "xs" }, {
					ui.node("list", { key = "tasks", role = "backlog-list-items", selected = nil }, ordered_list_items(state, visible, sub_stats, avail_cols)),
				}))
			end
		end
	else
		local any_tasks = false
		for _, column in state.columns do
			if #column.tasks > 0 then
				any_tasks = true
				local collapsed = state.list_collapsed[column.key] == true
				local glyph = status_glyph(column.label, column.unknown)
				local glyph_role = "backlog-column-glyph-" .. (if column.unknown then "warning" else status_tone(column.label))
				local group_children: { Node } = {
					ui.node("row", { key = "header", role = "backlog-list-group-header", gap = "sm", align = "center" }, {
						ui.button(if collapsed then "▶" else "▼", {
							key = "toggle", size = "sm", variant = "quiet",
							role = "backlog-milestone-chevron",
							actions = { click = "toggle-list-group=" .. column.key },
						}),
						ui.node("text", { key = "glyph", role = glyph_role, spans = { glyph } }),
						ui.text(ui.span(column.label, "strong")),
						ui.badge(tostring(#column.tasks), "neutral"),
					}),
				}
				if not collapsed then
					table.insert(group_children, ui.node("list", { key = "tasks", role = "backlog-list-items", selected = nil }, ordered_list_items(state, column.tasks, sub_stats, avail_cols)))
				end
				table.insert(body, ui.node("col", { key = column.key, role = "backlog-list-group", gap = "xs" }, group_children))
			end
		end
		if not any_tasks then
			table.insert(body, ui.node("text", {
				key = "empty", role = "backlog-milestone-empty",
				spans = { ui.span(if filters.is_active(state.filters) then "No matching tasks" else "No tasks", "muted") },
			}))
		end
	end
	table.insert(out, ui.node("scroll", {
		key = "list-view", role = "backlog-list-view",
		grow = 1, basis = 0, min = { h = 0 }, gap = "md",
	}, body))
	return out
end

local function flow_card(item: flow.FlowItem): Node
	local task = item.task
	local dot = if item.kind == "ready" then "●"
		elseif item.kind == "in_progress" then "◐"
		elseif item.kind == "cycle" then "!"
		else "○"
	local dot_role = if item.kind == "ready" then "backlog-flow-dot-ready"
		elseif item.kind == "in_progress" then "backlog-flow-dot-progress"
		elseif item.kind == "cycle" then "backlog-flow-dot-cycle"
		else "backlog-flow-dot-waiting"

	local top_left: { Node } = {
		ui.node("text", { key = "dot", role = dot_role, spans = { dot } }),
		ui.node("text", {
			key = "id", role = "backlog-card-id",
			spans = { ui.span(task.id, "mono muted") },
		}),
	}
	local top_children: { Node } = {
		ui.node("row", { key = "left", gap = "xs", align = "center" }, top_left),
	}
	if task.priority then
		table.insert(top_children, priority_icon(task.priority))
	end
	local body: { Node } = {
		ui.node("row", { key = "top", gap = "sm", align = "center", justify = "between" }, top_children),
		ui.node("text", { key = "title", role = "backlog-flow-card-title", spans = { task.title } }),
	}
	if (item.kind == "waiting" or item.kind == "cycle") and #item.deps > 0 then
		table.insert(body, ui.node("text", {
			key = "deps", role = "backlog-flow-relation",
			spans = { ui.span("← " .. table.concat(item.deps, ", "), "muted") },
		}))
	end
	return ui.node("col", {
		key = task_key(task.id),
		role = if item.recommended then "backlog-flow-card-recommended" else "backlog-flow-card",
		gap = "xs",
		actions = { click = "open-task=" .. task.id },
	}, body)
end

local function flow_content(state: ViewState): { Node }
	local visible_ids: { [string]: boolean }? = nil
	if filters.is_active(state.filters) then
		local filtered = filters.filter_tasks(state.all_tasks, state.filters, state.milestone_labels)
		local map: { [string]: boolean } = {}
		for _, task in filtered do
			map[string.lower(task.id)] = true
		end
		visible_ids = map
	end
	local summary = flow.build_flow(state.all_tasks, state.all_statuses, visible_ids)
	local out: { Node } = {
		ui.node("row", {
			key = "flow-subbar", role = "backlog-flow-subbar",
			gap = "md", wrap = true, align = "center", justify = "between",
		}, {
			filter_select(state, "milestone", "Milestone", state.filter_options.milestones, "All"),
			ui.node("row", { key = "flow-counts", role = "backlog-flow-counts", gap = "md", align = "center" }, {
				ui.node("text", {
					key = "ready", role = "backlog-flow-count",
					spans = { ui.span("● ", "accent"), tostring(summary.ready) .. " Ready" },
				}),
				ui.node("text", {
					key = "progress", role = "backlog-flow-count",
					spans = { ui.span("◐ ", "accent"), tostring(summary.in_progress) .. " In progress" },
				}),
				ui.node("text", {
					key = "waiting", role = "backlog-flow-count",
					spans = { ui.span("○ ", "muted"), tostring(summary.waiting) .. " Waiting" },
				}),
			}),
		}),
	}

	local body: { Node } = {}
	if #summary.chain_stages == 0 and #summary.independent == 0 then
		table.insert(body, ui.node("text", {
			key = "empty", role = "backlog-milestone-empty",
			spans = { ui.span(if filters.is_active(state.filters) then "No matching active tasks" else "No active tasks", "muted") },
		}))
	else
		if #summary.chain_stages > 0 then
			local stage_nodes: { Node } = {}
			for index, stage in summary.chain_stages do
				if index > 1 then
					table.insert(stage_nodes, ui.node("text", {
						key = "conn-" .. tostring(index),
						role = "backlog-flow-connector",
						spans = { ui.span("──", "muted") },
					}))
				end
				local cards: { Node } = {}
				for _, item in stage.items do
					table.insert(cards, flow_card(item))
				end
				table.insert(stage_nodes, ui.node("col", {
					key = stage.key, role = "backlog-flow-stage", gap = "sm",
				}, {
					ui.node("row", { key = "header", role = "backlog-flow-band-header", gap = "sm", align = "center" }, {
						ui.text(ui.span(stage.label, if stage.is_cycle then "strong error" else "muted strong")),
						ui.badge(tostring(#stage.items), if stage.is_cycle then "error" else "neutral"),
					}),
					ui.node("col", { key = "cards", gap = "sm" }, cards),
				}))
			end
			table.insert(body, ui.node("row", {
				key = "chain", role = "backlog-flow-chain",
				gap = "xs", align = "start", wrap = true,
			}, stage_nodes))
		end
		if #summary.independent > 0 then
			local cards: { Node } = {}
			for _, item in summary.independent do
				table.insert(cards, flow_card(item))
			end
			table.insert(body, ui.node("col", { key = "independent", role = "backlog-flow-band", gap = "sm" }, {
				ui.node("row", { key = "header", role = "backlog-flow-band-header", gap = "sm", align = "center" }, {
					ui.text(ui.span("Independent tasks", "muted strong")),
					ui.badge(tostring(#summary.independent), "neutral"),
				}),
				ui.node("row", { key = "grid", role = "backlog-flow-grid", gap = "sm", wrap = true, align = "stretch" }, cards),
			}))
		end
	end

	table.insert(out, ui.node("scroll", {
		key = "flow-scroll", role = "backlog-flow-scroll",
		grow = 1, basis = 0, min = { h = 0 }, gap = "lg",
	}, body))

	local rec = summary.recommended
	if rec then
		local sub = if #rec.makes_ready > 0
			then "Recommended · Makes " .. table.concat(rec.makes_ready, ", ") .. " ready"
			else "Recommended"
		table.insert(out, ui.node("col", {
			key = "flow-footer", role = "backlog-flow-footer", gap = "xs",
			actions = { click = "open-task=" .. rec.task.id },
		}, {
			ui.node("text", {
				key = "headline", role = "backlog-flow-footer-title",
				spans = { ui.span(rec.task.id .. " · " .. rec.task.title .. " ↗", "strong") },
			}),
			ui.node("text", {
				key = "sub", role = "backlog-flow-footer-sub",
				spans = { ui.span(sub, "muted") },
			}),
		}))
	end
	return out
end

local CALENDAR_VISIBLE_LIMIT = 3
local CALENDAR_WEEK_VISIBLE_LIMIT = 12

local function calendar_task_chip(task: Task, date_str: string, today: string, check_overdue: boolean, show_id: boolean, rich: boolean?): Node
	local tone = status_tone(task.status)
	local is_done = tone == "success"
	local overdue = check_overdue and calendar.is_overdue(date_str, today, is_done)
	local glyph = status_glyph(task.status, false)
	local glyph_role = "backlog-column-glyph-" .. (if overdue then "error" else tone)
	local role = if rich
		then (if overdue then "backlog-cal-task-overdue-rich" elseif is_done then "backlog-cal-task-done-rich" else "backlog-cal-task-rich")
		elseif overdue
		then "backlog-cal-task-overdue"
		elseif is_done
		then "backlog-cal-task-done"
		else "backlog-cal-task"
	local prio = string.lower(task.priority or "")
	local tip = task.id .. " · " .. task.status .. (if prio ~= "" then " · " .. prio else "") .. " · " .. task.title .. (if overdue then " (overdue)" else "")
	if rich then
		local top: { Node } = {}
		if prio == "high" or prio == "medium" then
			table.insert(top, ui.node("text", {
				key = "prio",
				role = "backlog-cal-prio-" .. prio,
				spans = { " " },
			}))
		end
		table.insert(top, ui.node("text", { key = "g", role = glyph_role, spans = { glyph } }))
		table.insert(top, ui.node("text", {
			key = "id", role = "backlog-cal-task-id",
			spans = { ui.span(task.id, "mono muted") },
		}))
		local meta_parts: { string } = {}
		if task.status ~= "" then table.insert(meta_parts, task.status) end
		if task.assignees and #task.assignees > 0 then table.insert(meta_parts, task.assignees[1]) end
		local col_children: { Node } = {
			ui.node("row", { key = "top", gap = "xs", align = "center", min = { w = 0 } }, top),
			ui.node("text", {
				key = "t", role = if is_done then "backlog-cal-task-title-done" else "backlog-cal-task-title",
				spans = { task.title },
			}),
		}
		if #meta_parts > 0 then
			table.insert(col_children, ui.node("text", {
				key = "meta", role = "backlog-cal-task-meta",
				spans = { ui.span(table.concat(meta_parts, " · "), "muted") },
				truncate = "end",
			}))
		end
		return ui.node("col", {
			key = "ct-" .. task_key(task.id),
			role = role,
			gap = "xs",
			align = "stretch",
			min = { w = 0 },
			title = tip,
			actions = { click = "open-task=" .. task.id },
		}, col_children)
	end
	local row_children: { Node } = {}
	if prio == "high" or prio == "medium" then
		table.insert(row_children, ui.node("text", {
			key = "prio",
			role = "backlog-cal-prio-" .. prio,
			spans = { " " },
		}))
	end
	table.insert(row_children, ui.node("text", { key = "g", role = glyph_role, spans = { glyph } }))
	if show_id then
		table.insert(row_children, ui.node("text", {
			key = "id", role = "backlog-cal-task-id",
			spans = { ui.span(task.id, "mono muted") },
		}))
	end
	table.insert(row_children, ui.node("text", {
		key = "t", role = if is_done then "backlog-cal-task-title-done" else "backlog-cal-task-title",
		spans = { task.title },
		grow = 1, basis = 0, min = { w = 0 }, truncate = "end",
	}))
	return ui.node("row", {
		key = "ct-" .. task_key(task.id),
		role = role,
		gap = "xs",
		align = "center",
		min = { w = 0 },
		title = tip,
		actions = { click = "open-task=" .. task.id },
	}, row_children)
end

local function calendar_milestones_for_filter(state: ViewState): { Milestone }
	local filter_ms = data.trim(state.filters.milestone or "")
	if filter_ms == "" then
		return state.milestones
	end
	if filter_ms == "__none__" then
		return {}
	end
	local f_lower = string.lower(filter_ms)
	local out: { Milestone } = {}
	for _, m in state.milestones do
		if string.lower(m.id) == f_lower or string.lower(m.title) == f_lower then
			table.insert(out, m)
		end
	end
	return out
end

local function calendar_content(state: ViewState, deps: Deps): { Node }
	local visible_tasks: { Task } = {}
	for _, column in state.columns do
		for _, task in column.tasks do
			table.insert(visible_tasks, task)
		end
	end
	local today = os.date("%Y-%m-%d") :: string
	local overdue_count = 0
	if state.calendar_field == "due" then
		for _, task in visible_tasks do
			local due = calendar.extract_date(task.dueDate)
			if due and calendar.is_overdue(due, today, status_tone(task.status) == "success") then
				overdue_count += 1
			end
		end
	end
	local is_week = state.calendar_scale == "week"
	local grid = if is_week
		then calendar.build_week(
			state.calendar_anchor_date,
			today,
			visible_tasks,
			calendar_milestones_for_filter(state),
			state.calendar_field
		)
		else calendar.build_month(
			state.calendar_year,
			state.calendar_month,
			today,
			visible_tasks,
			calendar_milestones_for_filter(state),
			state.calendar_field
		)
	local period_word = if is_week then "this week" else "this month"
	local count_label = if state.calendar_field == "due"
		then tostring(grid.dated_count) .. " due " .. period_word
		else tostring(grid.dated_count) .. " updated " .. period_word
	local count_children: { Node } = {}
	if overdue_count > 0 then
		table.insert(count_children, ui.button(tostring(overdue_count) .. " overdue", {
			key = "cal-overdue-link", size = "sm", variant = "quiet",
			role = "backlog-cal-overdue-link",
			title = "View all overdue tasks in List view",
			actions = { click = "cal-jump-overdue" },
		}))
		table.insert(count_children, ui.node("text", { key = "sep", role = "backlog-form-meta", spans = { ui.span("·", "muted") } }))
	end
	table.insert(count_children, ui.node("text", { key = "cnt", role = "backlog-form-meta", spans = { ui.span(count_label, "muted") } }))

	local subbar = ui.node("row", {
		key = "cal-bar", role = "backlog-cal-bar",
		gap = "md", wrap = true, align = "center", justify = "between",
	}, {
		ui.node("row", { key = "nav", gap = "xs", align = "center" }, {
			ui.button("‹", {
				key = "cal-prev", size = "sm", variant = "quiet",
				title = if is_week then "Previous week" else "Previous month",
				aria = if is_week then "Previous week" else "Previous month",
				actions = { click = "cal-prev" },
			}),
			ui.node("text", {
				key = "month-label", role = if is_week then "backlog-cal-week-label" else "backlog-cal-month",
				spans = { ui.span(grid.label, "strong") },
			}),
			ui.button("›", {
				key = "cal-next", size = "sm", variant = "quiet",
				title = if is_week then "Next week" else "Next month",
				aria = if is_week then "Next week" else "Next month",
				actions = { click = "cal-next" },
			}),
			ui.button("Today", {
				key = "cal-today", size = "sm", variant = "default",
				actions = { click = "cal-today" },
			}),
		}),
		ui.node("row", { key = "right", gap = "sm", align = "center", wrap = true }, {
			ui.node("row", { key = "cal-count", gap = "xs", align = "center" }, count_children),
			ui.node("row", { key = "cal-scale", role = "backlog-view-switch", gap = "xs", align = "center" }, {
				ui.button("Month", {
					key = "cal-scale-month", size = "sm",
					variant = if not is_week then "default" else "quiet",
					actions = { click = "cal-scale-month" },
				}),
				ui.button("Week", {
					key = "cal-scale-week", size = "sm",
					variant = if is_week then "default" else "quiet",
					actions = { click = "cal-scale-week" },
				}),
			}),
			ui.node("row", { key = "cal-field", role = "backlog-view-switch", gap = "xs", align = "center" }, {
				ui.button("Due", {
					key = "cal-field-due", size = "sm",
					variant = if state.calendar_field == "due" then "default" else "quiet",
					actions = { click = "cal-field-due" },
				}),
				ui.button("Updated", {
					key = "cal-field-updated", size = "sm",
					variant = if state.calendar_field == "updated" then "default" else "quiet",
					actions = { click = "cal-field-updated" },
				}),
			}),
		}),
	})

	local header_cells: { Node } = {}
	for _, wd in calendar.WEEKDAY_LABELS do
		table.insert(header_cells, ui.node("text", {
			key = "wd-" .. wd, role = "backlog-cal-weekday",
			spans = { ui.span(wd, "muted") },
		}))
	end
	local weekdays = ui.node("row", { key = "cal-weekdays", role = "backlog-cal-weekdays", gap = "xs" }, header_cells)

	local writable = deps.can_write(state)
	local week_rows: { Node } = {}
	local check_overdue = state.calendar_field == "due"
	for wi, week in grid.weeks do
		local cells: { Node } = {}
		for di, day in week do
			local is_weekend = di == 6 or di == 7
			local cell_role = if day.is_today
				then "backlog-cal-cell-today"
				elseif not day.in_month
				then "backlog-cal-cell-outside"
				elseif is_weekend
				then "backlog-cal-cell-weekend"
				else "backlog-cal-cell"
			local header_children: { Node } = {
				ui.node("text", {
					key = "num", role = "backlog-cal-daynum",
					spans = { ui.span(tostring(day.day), if day.is_today then "accent strong" elseif day.in_month then "strong" else "muted") },
				}),
			}
			if writable then
				table.insert(header_children, ui.button("+", {
					key = "add", size = "sm", variant = "quiet",
					role = "backlog-cal-add",
					title = "New task due " .. day.date,
					aria = "New task due " .. day.date,
					actions = { click = "cal-add-task=" .. day.date },
				}))
			end
			local items: { Node } = {
				ui.node("row", { key = "dh", role = "backlog-cal-dayhead", gap = "xs", align = "center", justify = "between" }, header_children),
			}
			for _, m in day.milestones do
				local m_tip = "Milestone: " .. m.title .. (if m.dueDate then " · Due " .. m.dueDate else "")
				table.insert(items, ui.node("row", {
					key = "cm-" .. m.id,
					role = "backlog-cal-milestone",
					gap = "xs",
					align = "center",
					min = { w = 0 },
					title = m_tip,
					actions = { click = "cal-open-milestone=" .. m.id },
				}, {
					ui.node("text", { key = "g", role = "backlog-column-glyph-accent", spans = { "◆" } }),
					ui.node("text", {
						key = "mt", role = "backlog-cal-milestone-title",
						spans = { ui.span(m.title, "accent") },
						grow = 1, basis = 0, min = { w = 0 }, truncate = "end",
					}),
				}))
			end
			local expanded = state.calendar_expanded_days[day.date] == true
			local vis_limit = if is_week then CALENDAR_WEEK_VISIBLE_LIMIT else CALENDAR_VISIBLE_LIMIT
			local shown_count = if expanded then #day.tasks else math.min(#day.tasks, vis_limit)
			for i = 1, shown_count do
				table.insert(items, calendar_task_chip(day.tasks[i], day.date, today, check_overdue, is_week, is_week))
			end
			local remaining = #day.tasks - shown_count
			if remaining > 0 then
				table.insert(items, ui.button("+" .. tostring(remaining) .. " more", {
					key = "more", size = "sm", variant = "quiet",
					role = "backlog-cal-more",
					actions = { click = "cal-toggle-day=" .. day.date },
				}))
			elseif expanded and #day.tasks > vis_limit then
				table.insert(items, ui.button("Show less", {
					key = "less", size = "sm", variant = "quiet",
					role = "backlog-cal-more",
					actions = { click = "cal-toggle-day=" .. day.date },
				}))
			end
			table.insert(cells, ui.node("col", {
				key = "d-" .. day.date,
				role = if is_week then (if day.is_today then "backlog-cal-week-cell-today" else "backlog-cal-week-cell") else cell_role,
				gap = "xs",
				align = "stretch",
				min = { w = 0 },
			}, items))
		end
		table.insert(week_rows, ui.node("row", {
			key = "week-" .. tostring(wi),
			role = "backlog-cal-week",
			gap = "xs",
			align = "stretch",
		}, cells))
	end

	local scroll_children: { Node } = {
		ui.node("col", { key = "cal-grid", role = "backlog-cal-grid", gap = "xs", align = "stretch" }, week_rows),
	}

	if #grid.undated_tasks > 0 then
		local undated_label = if state.calendar_field == "due" then "No due date" else "No date"
		local undated_children: { Node } = {
			ui.node("row", { key = "uh", gap = "sm", align = "center" }, {
				ui.button(if state.calendar_undated_open then "▼" else "▶", {
					key = "toggle-undated", size = "sm", variant = "quiet",
					role = "backlog-milestone-chevron",
					actions = { click = "cal-toggle-undated" },
				}),
				ui.text(ui.span(undated_label, "strong")),
				ui.badge(tostring(#grid.undated_tasks), "neutral"),
			}),
		}
		if state.calendar_undated_open then
			local chips: { Node } = {}
			for _, task in grid.undated_tasks do
				table.insert(chips, calendar_task_chip(task, "", today, false, true))
			end
			table.insert(undated_children, ui.node("row", {
				key = "undated-grid", role = "backlog-cal-undated-grid",
				gap = "xs", wrap = true,
			}, chips))
		end
		table.insert(scroll_children, ui.node("col", {
			key = "cal-undated", role = "backlog-cal-undated",
			gap = "xs", align = "stretch",
		}, undated_children))
	end

	return {
		subbar,
		weekdays,
		ui.node("scroll", {
			key = "calendar-view", role = "backlog-cal-scroll",
			grow = 1, basis = 0, min = { h = 0 }, gap = "sm",
		}, scroll_children),
	}
end

local function board_view(state: ViewState, deps: Deps, cx: BlockCx, detail: DetailView?): Node
	local rows: { Node } = {}
	if not state.updated then
		table.insert(rows, toolbar(state, deps))
	end
	if state.updated and #state.columns > 0 then
		for _, node in filter_controls(state) do
			table.insert(rows, node)
		end
	end
	if state.error then
		local message = if state.updated then "Showing last successful load. " .. state.error else state.error
		table.insert(rows, ui.text(ui.span(message, "warning")))
	end
	if state.move_error then
		local err_children: { Node } = {
			ui.text(ui.span(state.move_error.id .. " · " .. state.move_error.message, "warning")),
		}
		if state.move_error.can_force and state.move_error.retry_to then
			table.insert(err_children, ui.button("Finish anyway", {
				key = "force-move", size = "sm", variant = "default",
				title = "Allow final status with unchecked AC or Definition of Done items (--force)",
				actions = { click = "force-move" },
			}))
		end
		table.insert(err_children, ui.button("Dismiss", {
			key = "dismiss", size = "sm", variant = "quiet",
			actions = { click = "dismiss-move-error" },
		}))
		table.insert(rows, ui.node("row", { key = "move-error", gap = "sm", align = "center", wrap = true }, err_children))
	end
	if #state.columns == 0 then
		return ui.col(rows)
	end

	if state.tasks_view == "list" then
		local avail_cols = if detail then math.max(0, cx.cols - 36) else cx.cols
		for _, node in list_content(state, avail_cols) do
			table.insert(rows, node)
		end
		return ui.node("col", { role = if detail then "backlog-main-with-drawer" else "backlog-board", grow = 1, min = { h = 0 } }, rows)
	elseif state.tasks_view == "flow" then
		for _, node in flow_content(state) do
			table.insert(rows, node)
		end
		return ui.node("col", { role = if detail then "backlog-main-with-drawer" else "backlog-board", grow = 1, min = { h = 0 } }, rows)
	elseif state.tasks_view == "calendar" then
		for _, node in calendar_content(state, deps) do
			table.insert(rows, node)
		end
		return ui.node("col", { role = if detail then "backlog-main-with-drawer" else "backlog-board", grow = 1, min = { h = 0 } }, rows)
	end
	if state.archive_done_confirm then
		local confirm = state.archive_done_confirm
		local done_n = #confirm.tasks
		local scope_word = if confirm.filtered then "visible " else "all "
		table.insert(rows, ui.node("row", { key = "archive-done-confirm", role = "backlog-detail-confirm", gap = "sm", align = "center", justify = "between", wrap = true }, {
			ui.text("Archive " .. scope_word .. tostring(done_n) .. " " .. confirm.status .. " " .. (if done_n == 1 then "task" else "tasks") .. " to Completed? Keeps IDs and history."),
			ui.node("row", { key = "btns", gap = "xs", align = "center" }, {
				ui.button("Confirm archive", {
					key = "confirm-archive-done", size = "sm", variant = "primary",
					actions = { click = "confirm-archive-done" }, disabled = not deps.can_write(state) or done_n == 0,
				}),
				ui.button("Cancel", {
					key = "cancel-archive-done", size = "sm", variant = "default",
					actions = { click = "cancel-archive-done" },
				}),
			}),
		}))
	end
	if state.board_lanes then
		local filtered_tasks: { Task } = {}
		local lane_cols: { Column } = {}
		local known_keys: { [string]: boolean } = {}
		for _, col in state.columns do
			for _, task in col.tasks do
				table.insert(filtered_tasks, task)
			end
			if not col.unknown then
				table.insert(lane_cols, col)
				known_keys[string.lower(col.label)] = true
			elseif #col.tasks > 0 then
				table.insert(lane_cols, col)
			end
		end
		local active_groups, archived_groups = milestones.group_tasks(state.milestones, state.archived_milestones, filtered_tasks, "")
		local groups = {}
		for _, g in active_groups do table.insert(groups, g) end
		for _, g in archived_groups do
			if #g.tasks > 0 then table.insert(groups, g) end
		end
		local compact_lanes = not detail and cx.cols < #lane_cols * 33
		local active_col_idx = math.clamp(state.column, 1, math.max(1, #state.columns))
		if compact_lanes then
			local tabs = {}
			for index, column in state.columns do
				table.insert(tabs, { id = tostring(index), label = column.label, badge = tostring(#column.tasks) })
			end
			table.insert(rows, ui.node("tabs", {
				key = "status-tabs",
				role = "backlog-status-tabs",
				items = tabs,
				active = tostring(active_col_idx),
			}))
		end
		local active_col = state.columns[active_col_idx]
		local active_key = if not active_col then "" elseif active_col.unknown then "__unknown__" else string.lower(active_col.label)
		local lane_nodes: { Node } = {}
		local sub_stats = build_subtask_stats(state)
		for _, group in groups do
			local lane_key = "lane:" .. group.key
			local collapsed = state.milestone_collapsed[lane_key] == true
			local by_status: { [string]: { Task } } = {}
			for _, task in group.tasks do
				local sk = string.lower(task.status)
				local bucket_key = if known_keys[sk] then sk else "__unknown__"
				if not by_status[bucket_key] then by_status[bucket_key] = {} end
				table.insert(by_status[bucket_key], task)
			end
			local cells: { Node } = {}
			if not collapsed then
				for ci, col in lane_cols do
					local bucket_key = if col.unknown then "__unknown__" else string.lower(col.label)
					if not compact_lanes or bucket_key == active_key then
						local ctasks = by_status[bucket_key] or {}
						local cards: { Node } = {}
						for _, task in ctasks do
							local card_body, summary = build_card_body(state, task, col.unknown == true, false, sub_stats)
							table.insert(cards, ui.node("col", {
								key = "lane-t-" .. task_key(task.id), role = "backlog-lane-card",
								title = task.title .. "\n" .. summary,
								align = "stretch", min = { w = 0 },
								actions = { click = "open-task=" .. task.id },
							}, { card_body }))
						end
						if #cards == 0 then
							table.insert(cards, ui.node("text", { key = "empty", spans = { ui.span("—", "muted") } }))
						end
						local cell_children: { Node } = {}
						if not compact_lanes then
							table.insert(cell_children, ui.node("row", { key = "ch", gap = "xs", align = "center" }, {
								ui.node("text", { key = "g", role = "backlog-column-glyph-" .. (if col.unknown then "warning" else status_tone(col.label)), spans = { status_glyph(col.label, col.unknown) } }),
								ui.node("text", { key = "l", role = "backlog-form-meta", spans = { ui.span(col.label .. " " .. tostring(#ctasks), "muted") } }),
							}))
						end
						table.insert(cell_children, ui.node("col", { key = "cards", gap = "xs", align = "stretch", min = { w = 0 } }, cards))
						table.insert(cells, ui.node("col", { key = "cell-" .. tostring(ci), role = "backlog-lane-cell", gap = "xs", grow = 1, basis = 0, align = "stretch", min = { w = 0 } }, cell_children))
					end
				end
				if #cells == 0 and compact_lanes then
					table.insert(cells, ui.node("col", { key = "cell-empty", role = "backlog-lane-cell", gap = "xs", grow = 1, basis = 0, align = "stretch", min = { w = 0 } }, {
						ui.node("text", { key = "empty", spans = { ui.span("—", "muted") } }),
					}))
				end
			end
			local pct = math.floor(group.progress + 0.5)
			local header_children: { Node } = {
				ui.button(if collapsed then "▶" else "▼", {
					key = "toggle", size = "sm", variant = "quiet",
					role = "backlog-milestone-chevron",
					title = if collapsed then "Expand lane" else "Collapse lane",
					aria = if collapsed then "Expand " .. group.title else "Collapse " .. group.title,
					actions = { click = "toggle-milestone-group=" .. lane_key },
				}),
				ui.node("text", {
					key = "lt", role = "backlog-lane-title",
					title = if collapsed then "Expand lane" else "Collapse lane",
					spans = { ui.span(group.title, "strong") },
					actions = { click = "toggle-milestone-group=" .. lane_key },
				}),
				ui.badge(tostring(group.done_count) .. "/" .. tostring(group.total) .. " · " .. tostring(pct) .. "%", if pct == 100 then "success" else "neutral"),
			}
			if compact_lanes and active_key ~= "" then
				local active_n = #(by_status[active_key] or {})
				if active_n > 0 then
					table.insert(header_children, ui.badge(tostring(active_n) .. " shown", "neutral"))
				end
			end
			local lane_children: { Node } = {
				ui.node("row", { key = "lh", gap = "sm", align = "center", wrap = true }, header_children),
			}
			if not collapsed then
				table.insert(lane_children, ui.node("row", { key = "cells", gap = "sm", align = "stretch", min = { w = 0 } }, cells))
			end
			table.insert(lane_nodes, ui.node("col", { key = "lane-" .. group.key, role = "backlog-milestone-group", gap = "sm", align = "stretch", min = { w = 0 } }, lane_children))
		end
		table.insert(rows, ui.node("scroll", { key = "lanes-scroll", role = "backlog-milestones", grow = 1, basis = 0, min = { h = 0 }, gap = "sm" }, lane_nodes))
		return ui.node("col", { role = if detail then "backlog-main-with-drawer" else "backlog-board", grow = 1, min = { h = 0 } }, rows)
	end

	local compact = not detail and cx.cols < #state.columns * 33
	local columns = {}
	if compact then
		local tabs = {}
		for index, column in state.columns do
			table.insert(tabs, { id = tostring(index), label = column.label, badge = tostring(#column.tasks) })
		end
		table.insert(rows, ui.node("tabs", {
			key = "status-tabs",
			role = "backlog-status-tabs",
			items = tabs,
			active = tostring(state.column),
		}))
	end
	local sub_stats = build_subtask_stats(state)
	for index, column in state.columns do
		local active = index == state.column
		if active or not compact then
			table.insert(columns, column_view(state, deps, column, index, active, compact, sub_stats))
		end
	end
	table.insert(rows, ui.node("row", { key = "columns", role = "backlog-columns", gap = "md", align = "stretch", grow = 1, basis = 0, min = { h = 0 } }, columns))
	return ui.node("col", { role = if detail then "backlog-main-with-drawer" else "backlog-board", grow = 1, min = { h = 0 } }, rows)
end

local function suggest_dropdown(form: TaskForm, spec: any, draft: input.Draft, suggest_sources: forms.SuggestSources?): Node?
	if not suggest_sources or not forms.is_suggest_field(spec.key) or form.suggest_field ~= spec.key or form.phase == "writing" then
		return nil
	end
	local items, query = forms.build_suggestions(spec.key, draft, suggest_sources, form.suggest_browse == true)
	if #items == 0 then
		if query == "" then
			return nil
		end
		return ui.node("col", { key = "suggest-list", role = "backlog-suggest-list" }, {
			ui.node("text", {
				key = "empty", role = "backlog-suggest-empty",
				spans = { ui.span("No matching " .. string.lower(spec.label), "muted") },
			}),
		})
	end
	local active_idx = math.clamp(form.suggest_index, 1, #items)
	local rows: { Node } = {}
	for i, item in items do
		local item_role = if i == active_idx then "backlog-suggest-item-active" else "backlog-suggest-item"
		local tip = if item.meta then (item.label .. " (" .. item.meta .. ")") else item.label
		if item.meta then
			table.insert(rows, ui.node("col", {
				key = "s-" .. tostring(i),
				role = item_role,
				align = "stretch",
				min = { w = 0 },
				title = tip,
				actions = { click = "pick-suggest-" .. spec.key .. "-" .. tostring(i) },
			}, {
				ui.node("text", {
					key = "l", role = "backlog-suggest-label",
					spans = { ui.span(item.label, if i == active_idx then "strong" else nil) },
				}),
				ui.node("text", {
					key = "m", role = "backlog-suggest-meta",
					spans = { ui.span(item.meta, "mono muted") },
				}),
			}))
		else
			table.insert(rows, ui.node("row", {
				key = "s-" .. tostring(i),
				role = item_role,
				align = "center",
				min = { w = 0 },
				title = tip,
				actions = { click = "pick-suggest-" .. spec.key .. "-" .. tostring(i) },
			}, {
				ui.node("text", {
					key = "l", role = "backlog-suggest-label",
					spans = { ui.span(item.label, if i == active_idx then "strong" else nil) },
					grow = 1, basis = 0,
				}),
			}))
		end
	end
	return ui.node("col", { key = "suggest-list", role = "backlog-suggest-list", gap = "xs" }, rows)
end

local function date_picker_popover(picker: { year: number, month: number }, current_value: string, prefix: string): Node
	local today = os.date("%Y-%m-%d") :: string
	local selected = calendar.extract_date(current_value)
	local grid = calendar.build_month(picker.year, picker.month, today, {}, {}, "due")
	local header = ui.node("row", { key = "dp-head", role = "backlog-dp-header", gap = "xs", align = "center", justify = "between" }, {
		ui.button("‹", {
			key = "prev", size = "sm", variant = "quiet",
			title = "Previous month", aria = "Previous month",
			actions = { click = prefix .. "-prev" },
		}),
		ui.node("text", {
			key = "label", role = "backlog-dp-month",
			spans = { ui.span(grid.label, "strong") }, grow = 1,
		}),
		ui.button("›", {
			key = "next", size = "sm", variant = "quiet",
			title = "Next month", aria = "Next month",
			actions = { click = prefix .. "-next" },
		}),
	})
	local weekday_nodes: { Node } = {}
	for i, wlabel in calendar.WEEKDAY_LABELS do
		table.insert(weekday_nodes, ui.node("text", {
			key = "wd-" .. tostring(i), role = "backlog-dp-weekday",
			spans = { string.sub(wlabel, 1, 2) },
		}))
	end
	local week_rows: { Node } = {
		ui.node("row", { key = "dp-weekdays", role = "backlog-dp-weekdays" }, weekday_nodes),
	}
	for wi, week in grid.weeks do
		local day_nodes: { Node } = {}
		for di, day in week do
			local role = if selected and day.date == selected then "backlog-dp-day-selected"
				elseif day.is_today then "backlog-dp-day-today"
				elseif not day.in_month then "backlog-dp-day-out"
				else "backlog-dp-day"
			table.insert(day_nodes, ui.button(tostring(day.day), {
				key = "d-" .. tostring(di),
				size = "sm",
				variant = if selected and day.date == selected then "primary" else "quiet",
				role = role,
				title = day.date,
				aria = day.date,
				actions = { click = prefix .. "-day-" .. day.date },
			}))
		end
		table.insert(week_rows, ui.node("row", { key = "w-" .. tostring(wi), role = "backlog-dp-week" }, day_nodes))
	end
	local footer = ui.node("row", { key = "dp-foot", role = "backlog-dp-footer", gap = "xs", align = "center", justify = "between" }, {
		ui.button("Today", {
			key = "today", size = "sm", variant = "quiet",
			actions = { click = prefix .. "-today" },
		}),
		ui.button("Clear", {
			key = "clear", size = "sm", variant = "quiet",
			disabled = data.trim(current_value) == "",
			actions = { click = prefix .. "-clear" },
		}),
	})
	return ui.node("col", { key = "dp-popover", role = "backlog-dp-popover", gap = "xs", aria = "Date picker" }, {
		header,
		ui.node("col", { key = "dp-grid", role = "backlog-dp-grid", gap = "xs" }, week_rows),
		footer,
	})
end

local function form_field_view(form: TaskForm, spec: any, layout: string, suggest_sources: forms.SuggestSources?): Node
	local draft = form.fields[spec.key] :: input.Draft
	local horizontal = layout == "property"
	local is_suggest = forms.is_suggest_field(spec.key)
	local is_date = spec.key == "dueDate"
	local dropdown = suggest_dropdown(form, spec, draft, suggest_sources)
	local date_popover = if is_date and form.date_picker and form.phase ~= "writing"
		then date_picker_popover(form.date_picker, draft.text, "dp-task")
		else nil
	local wrap_in_col = is_suggest or is_date or (spec.key == "assignees" and form.mode == "create")
	local common = {
		key = spec.key,
		text = draft.text,
		cursor = draft.cursor,
		anchor = draft.anchor,
		placeholder = spec.placeholder,
		aria = spec.label,
		readonly = form.phase == "writing",
		grow = if (horizontal and not wrap_in_col) or spec.key == "question" then 1 else nil,
		basis = if (horizontal and not wrap_in_col) or spec.key == "question" then 0 else nil,
	}
	local control: Node
	if spec.options then
		local resolved_options = with_current_option(spec.options, draft.text)
		local matched = if draft.text == "" and spec.key ~= "type" then nil else initial_choice(resolved_options, draft.text)
		control = ui.node("select", {
			key = common.key,
			variant = "field",
			value = matched,
			options = resolved_options,
			placeholder = common.placeholder,
			aria = common.aria,
			open = form.select_open[spec.key] == true,
			active = form.select_active[spec.key] or initial_choice(resolved_options, draft.text),
			disabled = form.phase == "writing",
			grow = common.grow,
			basis = common.basis,
		})
	elseif spec.multiline then
		control = ui.node("editor", {
			key = common.key, text = common.text, cursor = common.cursor, anchor = common.anchor,
			placeholder = common.placeholder, aria = common.aria, readonly = common.readonly,
			maxLines = 4, grow = common.grow, basis = common.basis,
		})
	else
		control = ui.node("input", common)
	end

	local value: Node = control
	local wrap_role = if dropdown then "backlog-suggest-wrap-open" else "backlog-suggest-wrap"
	if spec.key == "assignees" and form.mode == "create" then
		local anchor_children: { Node } = { control }
		if dropdown then
			table.insert(anchor_children, dropdown)
		end
		value = ui.node("col", { key = "assignee-value", grow = if horizontal then 1 else nil, basis = if horizontal then 0 else nil, gap = "xs", min = { w = 0 } }, {
			ui.node("col", { key = "anchor", role = wrap_role, min = { w = 0 } }, anchor_children),
			ui.button(if form.leave_unassigned then "Leave blank unassigned" else "Use project default when blank", {
				key = "assignee-default", size = "sm", variant = "quiet",
				actions = { click = "toggle-assignee-default" }, disabled = form.phase == "writing",
			}),
		})
	elseif is_date then
		local dp_row = ui.node("row", { key = "dp-row", role = "backlog-dp-row", gap = "xs", align = "center" }, {
			control,
			ui.button("", {
				key = "dp-trigger", icon = "calendar", size = "sm",
				variant = if date_popover then "primary" else "default",
				role = "backlog-dp-trigger",
				title = "Pick due date", aria = "Pick due date",
				disabled = form.phase == "writing",
				actions = { click = "dp-task-toggle" },
			}),
		})
		local wrap_children: { Node } = { dp_row }
		if date_popover then
			table.insert(wrap_children, date_popover)
		end
		value = ui.node("col", {
			key = "dp-wrap",
			role = if date_popover then "backlog-suggest-wrap-open" else "backlog-suggest-wrap",
			grow = if horizontal then 1 else nil,
			basis = if horizontal then 0 else nil,
			min = { w = 0 },
		}, wrap_children)
	elseif is_suggest then
		local wrap_children: { Node } = { control }
		if dropdown then
			table.insert(wrap_children, dropdown)
		end
		value = ui.node("col", { key = "suggest-wrap", role = wrap_role, grow = if horizontal then 1 else nil, basis = if horizontal then 0 else nil, min = { w = 0 } }, wrap_children)
	end

	local label = ui.node("text", {
		key = "label", role = if layout == "title" then "backlog-form-section-title" else nil,
		spans = { ui.span(spec.label, "muted") },
	})
	if spec.key == "question" then
		local can_ask = form.phase ~= "writing" and not form.removed and not awaiting_task_details(form)
			and form.write_outcome_uncertain == nil and data.trim(draft.text) ~= ""
		local children: { Node } = { label }
		if form.question_outcome_uncertain and not awaiting_task_details(form) then
			local saved = form.original and form.original.questions
			table.insert(children, ui.text(ui.span("The previous submission did not finish normally. Check the saved questions before retrying.", "warning")))
			if session.new_matching_record(saved, form.question_attempt) then
				table.insert(children, ui.text("A new saved question matches the submitted text."))
			end
			table.insert(children, records_section("Saved questions", saved)
				or ui.text(ui.span("This task has no saved questions.", "muted")))
			table.insert(children, ui.row({
				ui.button("Clear question draft", {
					actions = { click = "clear-question-draft" }, disabled = form.phase == "writing",
				}),
			}))
		end
		table.insert(children,
			ui.node("row", { key = "question-composer", role = "backlog-form-question-composer", gap = "sm", align = "end" }, {
				control,
				ui.button(if form.question_outcome_uncertain then "Retry question" else "Ask a question", {
					key = "ask-question", variant = if can_ask then "primary" else "default", actions = { click = "ask-question" },
					disabled = not can_ask,
				}),
			}))
		return ui.node("col", { key = "field-question", role = "backlog-form-extra-field", gap = "xs" }, children)
	end
	if layout == "property" then
		local align_top = spec.multiline or (spec.key == "assignees" and form.mode == "create")
		return ui.node("row", { key = "field-" .. spec.key, role = "backlog-form-property", grow = 1, basis = 0, min = { w = "24ch" }, gap = "sm", align = if align_top then "start" else "center" }, {
			ui.node("text", { key = "label", role = "backlog-form-property-label", spans = { ui.span(spec.label, "muted") }, min = { w = "14ch" } }),
			value,
		})
	elseif layout == "body" then
		return ui.node("col", { key = "field-" .. spec.key, role = "backlog-form-body-field" }, { control })
	elseif layout == "title" then
		return ui.node("col", { key = "field-" .. spec.key, role = "backlog-form-title-field", gap = "xs" }, { label, control })
	else
		return ui.node("col", { key = "field-" .. spec.key, role = "backlog-form-extra-field", gap = "xs" }, { label, value })
	end
end

local function list_field_view(form: TaskForm, spec: any): Node
	local draft = form.item_inputs[spec.key] :: input.Draft
	local values = split_values(field_text(form, spec.key))
	local items: { Node } = {}
	for index, value in values do
		table.insert(items, ui.node("row", {
			key = "item-" .. tostring(index), role = "backlog-form-list-item", gap = "sm", align = "center",
		}, {
			ui.text(value),
			ui.button("Remove", {
				key = "remove", size = "sm", variant = "quiet",
				actions = { click = "remove-item-" .. spec.key .. "-" .. tostring(index) },
				disabled = form.phase == "writing",
			}),
		}))
	end
	return ui.node("col", { key = "list-" .. spec.key, role = "backlog-form-list-field", gap = "xs" }, {
		ui.node("text", { key = "label", spans = { ui.span(spec.label, "muted") } }),
		ui.node("row", { key = "entry-row", role = "backlog-form-list-entry", gap = "sm", align = "center" }, {
			ui.node("input", {
				key = "entry", text = draft.text, cursor = draft.cursor, anchor = draft.anchor,
				placeholder = spec.placeholder, aria = spec.label, readonly = form.phase == "writing", grow = 1, basis = 0,
			}),
			ui.button("Add", {
				key = "add", variant = "default", actions = { click = "add-item-" .. spec.key },
				disabled = form.phase == "writing" or data.trim(draft.text) == "",
			}),
		}),
		if #items > 0 then ui.node("col", { key = "items", role = "backlog-form-list-items", gap = "xs" }, items)
			else ui.node("text", { key = "items-empty", role = "backlog-form-list-empty", spans = { "No items" } }),
	})
end

local function append_property_row(children: { Node }, form: TaskForm, specs: { [string]: any }, keys: { string }, row_key: string, suggest_sources: forms.SuggestSources?)
	local fields = {}
	for _, key in keys do
		local spec = specs[key]
		if spec then
			table.insert(fields, form_field_view(form, spec, "property", suggest_sources))
		end
	end
	if #fields > 0 then
		table.insert(children, ui.node("row", {
			key = row_key,
			role = "backlog-form-property-row",
			gap = "md", wrap = true, align = "start",
		}, fields))
	end
end

local function form_view(state: ViewState, deps: Deps, form: TaskForm): Node
	local has_conflicts = next(form.conflicts) ~= nil
	local primary_label = if form.mode == "create" then "Create task"
		elseif form.takeover_revision then "Confirm assignment change"
		else "Save changes"
	local heading = ui.node("text", {
		key = "heading",
		role = "backlog-form-heading",
		spans = { ui.span(
			if form.mode == "edit" then "Edit " .. (form.id or "task")
			elseif form.as_draft then "Create draft"
			elseif form.status and form.status ~= "" then "Add card to " .. form.status
			else "New task",
			"strong"
		) },
	})
	local header_controls: { Node } = {
		ui.button(primary_label, {
			key = "submit-top", icon = "check", variant = "primary", keys = { "cmd", "enter" }, actions = { click = "submit-form" }, busy = form.phase == "writing",
			disabled = not deps.can_write(state) or form.phase == "writing" or form.removed == true or awaiting_task_details(form) or has_conflicts or form.write_outcome_uncertain ~= nil,
		}),
		ui.button(if form.more then "Hide extra fields" else "More fields", {
			key = "more-fields", icon = "sliders", variant = "default", actions = { click = "toggle-more" }, disabled = form.phase == "writing",
		}),
		ui.button("Cancel", {
			key = "cancel-form", icon = "x", variant = "default", keys = { "escape" }, actions = { click = "cancel-form" }, disabled = form.phase == "writing",
		}),
	}
	local rows: { Node } = {
		ui.node("row", { key = "header", role = "backlog-form-header", gap = "md", wrap = true, align = "center", justify = "between" }, {
			heading,
			ui.node("row", { key = "controls", gap = "sm", wrap = true, align = "center" }, header_controls),
		}),
	}
	if form.mode == "create" then
		table.insert(rows, ui.node("row", { key = "mode-toolbar", role = "backlog-form-toolbar", gap = "sm", wrap = true }, {
			ui.button(if form.as_draft then "Create in drafts" else "Create on board", {
				key = "draft-toggle", variant = if form.as_draft then "default" else "quiet",
				actions = { click = "toggle-draft" }, disabled = form.phase == "writing",
			}),
		}))
	end
	if form.error then
		table.insert(rows, ui.node("row", { key = "form-error", role = "backlog-form-error-banner", gap = "sm", align = "center", justify = "between" }, {
			ui.node("text", { key = "message", role = "backlog-form-error-text", spans = { ui.span(form.error, "warning") }, grow = 1 }),
			ui.button("Dismiss", {
				key = "dismiss", size = "sm", variant = "quiet",
				actions = { click = "dismiss-form-error" },
			}),
		}))
	end

	local specs: { any } = {}
	local by_key: { [string]: any } = {}
	for _, spec in field_specs(form.mode) do
		table.insert(specs, spec)
		by_key[spec.key] = spec
	end

	local suggest_sources = forms.make_suggest_sources(
		state.filter_options.labels,
		state.filter_options.assignees,
		state.milestones,
		state.all_tasks,
		state.completed_tasks,
		form.id
	)
	local fields = {
		form_field_view(form, by_key.title, "title", suggest_sources),
	}
	local properties: { Node } = {
		ui.node("text", {
			key = "heading", role = "backlog-form-section-title",
			spans = { ui.span("Properties", "muted") },
		}),
	}
	local status_value = form.status or ""
	local status_control: Node = if form.as_draft then ui.node("text", {
		key = "status-value", role = "backlog-form-status-value", spans = { ui.span("Draft", "strong") }, grow = 1, basis = 0,
	}) else ui.node("select", {
		key = "status", variant = "field", value = if status_value == "" then nil else status_value,
		options = form.status_options, placeholder = "Project default", aria = "Status",
		open = form.select_open.status == true,
		active = form.select_active.status or initial_choice(form.status_options, status_value),
		grow = 1, basis = 0, disabled = form.phase == "writing",
	})
	local status = ui.node("row", {
		key = "field-status", role = "backlog-form-property", grow = 1, basis = 0,
		min = { w = "24ch" }, gap = "sm", align = "center",
	}, {
		ui.node("text", {
			key = "label", role = "backlog-form-property-label",
			spans = { ui.span("Status", "muted") }, min = { w = "14ch" },
		}),
		status_control,
	})
	table.insert(properties, ui.node("row", {
		key = "property-status-priority", role = "backlog-form-property-row",
		gap = "md", wrap = true, align = "start",
	}, { status, form_field_view(form, by_key.priority, "property", suggest_sources) }))
	append_property_row(properties, form, by_key, { "labels", "milestone" }, "property-labels-milestone", suggest_sources)
	append_property_row(properties, form, by_key, { "assignees", "type" }, "property-assignee-type", suggest_sources)
	append_property_row(properties, form, by_key, { "dueDate", "dependencies" }, "property-date-dependencies", suggest_sources)
	table.insert(fields, ui.node("col", {
		key = "properties",
		role = "backlog-form-properties",
		gap = "md",
	}, properties))
	if form.mode == "edit" and form.original then
		append_section(fields, task_dates_line(form.original))
	end
	table.insert(fields, ui.node("col", {
		key = "description-section", role = "backlog-form-section", gap = "sm",
	}, {
		ui.node("text", {
			key = "heading", role = "backlog-form-section-title",
			spans = { ui.span("Description", "muted") },
		}),
		form_field_view(form, by_key.description, "body"),
	}))
	if form.more then
		local groups = {
			{ key = "group-relationships", title = "Relationships", keys = { "parentTaskId" } },
			{ key = "group-checklists", title = "Checklists", keys = { "acceptanceCriteria", "definitionOfDone" } },
			{ key = "group-discussion", title = "Discussion", keys = { "question", "comment" } },
			{ key = "group-links", title = "Links & context", keys = { "references", "documentation", "modifiedFiles", "decisions" } },
			{ key = "group-notes", title = "Notes & summary", keys = { "implementationPlan", "implementationNotes", "finalSummary" } },
		}
		local extra: { Node } = {}
		for _, group in groups do
			local group_children: { Node } = {}
			for _, key in group.keys do
				local spec = by_key[key]
				if spec and spec.advanced then
					table.insert(group_children, if table.find(LIST_FIELD_KEYS, key) then list_field_view(form, spec) else form_field_view(form, spec, "extra", suggest_sources))
				end
			end
			if #group_children > 0 then
				local section: { Node } = {
					ui.node("text", {
						key = "heading", role = "backlog-form-section-title",
						spans = { ui.span(group.title, "muted") },
					}),
				}
				for _, child in group_children do
					table.insert(section, child)
				end
				table.insert(extra, ui.node("col", {
					key = group.key,
					role = "backlog-form-subsection",
					gap = "md",
				}, section))
			end
		end
		table.insert(fields, ui.node("col", {
			key = "additional-fields", role = "backlog-form-extra-groups", gap = "md",
		}, extra))
	end
	table.insert(rows, ui.node("scroll", {
		key = "task-form-fields", role = "backlog-form-fields", grow = 1, basis = 0, min = { h = 0 }, gap = "md",
	}, fields))
	if form.write_outcome_uncertain and not awaiting_task_details(form) and deps.can_write(state) then
		local review: { Node } = {}
		if form.mode == "create" then
			table.insert(review, ui.text(ui.span("Check the saved results for the same title before creating the task again.", "warning")))
			if form.draft_checking then
				table.insert(review, ui.text("Checking saved drafts…"))
			elseif form.draft_check_error then
				table.insert(review, ui.text(ui.span(form.draft_check_error, "warning")))
			elseif form.draft_matches then
				if #form.draft_matches == 0 then table.insert(review, ui.text("No matching drafts found.")) end
				for _, match in form.draft_matches do table.insert(review, ui.text(match)) end
			end
			for _, column in state.columns do
				for _, task in column.tasks do
					if task.title == form.write_outcome_uncertain then
						table.insert(review, ui.text(task.id .. " · " .. task.title))
					end
				end
			end
		else
			table.insert(review, ui.text(ui.span("Check the refreshed task before saving again. A comment may already have been posted.", "warning")))
			local comments = form.original and form.original.comments
			if session.new_matching_record(comments, form.comment_attempt) then
				table.insert(review, ui.text("A new saved comment matches the submitted text."))
			end
			table.insert(review, records_section("Saved comments", comments) or ui.text("No saved comments."))
		end
		local actions = {
			ui.button("Continue editing", { actions = { click = "acknowledge-write-outcome" }, disabled = form.draft_checking == true }),
		}
		if form.mode == "edit" and data.trim(field_text(form, "comment")) ~= "" then
			table.insert(actions, ui.button("Clear comment draft", { actions = { click = "clear-comment-draft" } }))
		end
		table.insert(review, ui.row(actions))
		table.insert(rows, ui.node("col", { key = "write-outcome", gap = "sm" }, review))
	end
	if awaiting_task_details(form) and not state.error then
		if form.detail_refresh_error then
			table.insert(rows, ui.text(ui.span(form.detail_refresh_error, "warning")))
			table.insert(rows, ui.row({
				ui.button("Retry task refresh", {
					actions = { click = "retry-form-detail" }, disabled = state.loading or state.refreshing,
				}),
			}))
		else
			table.insert(rows, ui.text(ui.span("Refreshing task details…", "muted")))
		end
	end
	if has_conflicts then
		local keys = {}
		for key in form.conflicts do
			table.insert(keys, key)
		end
		table.sort(keys)
		local original = form.original
		local saved = field_values(original)
		local conflicts: { Node } = {}
		for _, key in keys do
			local mine = if key == "status" then (form.status or "") else field_text(form, key)
			local theirs = if key == "status" and original then original.status else (saved[key] or "")
			table.insert(conflicts, ui.node("col", { key = key, gap = "xs" }, {
				ui.text(if key == "status" then "Status" else by_key[key].label),
				ui.text({ ui.span("Your draft  ", "muted"), if mine == "" then "(empty)" else mine }),
				ui.text({ ui.span("Saved  ", "muted"), if theirs == "" then "(empty)" else theirs }),
				ui.row({
					ui.button("Keep mine", { actions = { click = "keep-mine-" .. key }, disabled = form.phase == "writing" }),
					ui.button("Use saved", { actions = { click = "use-saved-" .. key }, disabled = form.phase == "writing" }),
				}),
			}))
		end
		table.insert(conflicts, ui.row({
			ui.button("Use saved values for conflicts", {
				actions = { click = "use-saved-conflict-values" }, disabled = form.phase == "writing",
			}),
		}))
		table.insert(rows, ui.text(ui.span("Resolve fields changed in both your draft and the saved task.", "warning")))
		table.insert(rows, ui.node("scroll", { key = "conflicts", max = 0.30 }, conflicts))
	end
	if state.error then
		table.insert(rows, ui.text(ui.span(state.error, "warning")))
		table.insert(rows, ui.row({ action_button("Refresh", "refresh", "r", state.loading or state.refreshing) }))
	end
	if (form.suggest_field or form.date_picker) and form.phase ~= "writing" then
		table.insert(rows, ui.node("col", {
			key = "suggest-backdrop",
			role = "backlog-suggest-backdrop",
			actions = { click = "dismiss-suggest" },
		}, { ui.text(" ") }))
	end
	return ui.node("col", {
		role = "backlog-task-form",
		gap = "md",
	}, rows)
end

local function milestone_task_row(task: Task): Node
	local glyph = status_glyph(task.status, false)
	local glyph_role = "backlog-column-glyph-" .. status_tone(task.status)
	local children: { Node } = {
		priority_icon(task.priority),
		ui.node("text", {
			key = "id", role = "backlog-milestone-task-id",
			spans = { ui.span(task.id, "mono muted") },
		}),
		ui.node("text", {
			key = "glyph", role = glyph_role,
			spans = { glyph },
		}),
		ui.node("text", {
			key = "title", role = "backlog-milestone-task-title",
			spans = { task.title }, grow = 1, truncate = "end",
		}),
	}
	return ui.node("item", {
		key = task_key(task.id),
		label = task.title,
		title = task.id .. " · " .. task.status .. " · " .. task.title,
	}, {
		ui.node("row", { key = "row", role = "backlog-milestone-task-row", gap = "sm", align = "center" }, children),
	})
end

local function milestone_group_view(state: ViewState, deps: Deps, group: MilestoneGroup): Node
	local collapsed = state.milestone_collapsed[group.key] == true
	local show_all = state.milestone_show_all[group.key] == true
	local editable = deps.can_write(state)
	local pending = group.id ~= nil and writes.pending(state.root, "milestone:" .. (group.id :: string))

	local left: { Node } = {
		ui.button(if collapsed then "▶" else "▼", {
			key = "toggle", size = "sm", variant = "quiet",
			role = "backlog-milestone-chevron",
			title = if collapsed then "Expand milestone" else "Collapse milestone",
			actions = { click = "toggle-milestone-group=" .. group.key },
		}),
		ui.node("text", {
			key = "title", role = "backlog-milestone-title",
			spans = { ui.span(group.title, "strong") },
		}),
		ui.badge(tostring(#group.tasks), if group.archived then "muted" else "neutral"),
	}
	if group.is_completed and not group.archived then
		table.insert(left, ui.badge("Completed", "success"))
	elseif group.total > 0 and not group.archived and group.key ~= "none" then
		table.insert(left, ui.node("text", {
			key = "progress", role = "backlog-milestone-progress",
			spans = { ui.span(tostring(group.done_count) .. "/" .. tostring(group.total) .. " · " .. tostring(group.progress) .. "%", "muted") },
		}))
	end
	if group.due_date and data.trim(group.due_date) ~= "" then
		table.insert(left, ui.node("text", {
			key = "due", role = "backlog-milestone-due",
			spans = { ui.span("Due " .. group.due_date, "muted") },
		}))
	end
	if group.linked_milestones and #group.linked_milestones > 0 then
		for li, lm in group.linked_milestones do
			if type(lm) == "table" then
				local pname = if type(lm.projectName) == "string" and lm.projectName ~= "" then lm.projectName
					elseif type(lm.project) == "string" and lm.project ~= "" then lm.project
					else nil
				if pname then
					local lt = if type(lm.total) == "number" then lm.total else 0
					local ld = if type(lm.doneCount) == "number" then lm.doneCount else 0
					table.insert(left, ui.badge(pname .. " " .. tostring(ld) .. "/" .. tostring(lt), "info"))
				end
			end
		end
	end

	local right: { Node } = {}
	if group.id and not group.archived and not group.freeform then
		table.insert(right, ui.button("", {
			key = "add-task", icon = "plus", size = "sm", variant = "quiet",
			title = "Add task to " .. group.title, aria = "Add task to " .. group.title,
			actions = { click = "new-in-milestone=" .. (group.id :: string) },
			disabled = not editable or pending,
		}))
		table.insert(right, ui.button("Rename", {
			key = "rename", icon = "pencil", size = "sm", variant = "quiet",
			actions = { click = "rename-milestone=" .. (group.id :: string) },
			disabled = not editable or pending,
		}))
		table.insert(right, ui.button("Archive", {
			key = "archive", icon = "box", size = "sm", variant = "quiet",
			actions = { click = "prompt-milestone-archive=" .. (group.id :: string) },
			disabled = not editable or pending,
		}))
		table.insert(right, ui.button("Remove", {
			key = "remove", icon = "x", size = "sm", variant = "quiet",
			actions = { click = "prompt-milestone-remove=" .. (group.id :: string) },
			disabled = not editable or pending,
		}))
	elseif group.id and group.archived then
		table.insert(right, ui.button("Restore", {
			key = "restore", icon = "undo", size = "sm", variant = "default", busy = pending,
			actions = { click = "restore-milestone=" .. (group.id :: string) },
			disabled = not editable or pending,
		}))
		table.insert(right, ui.button("Delete", {
			key = "delete", icon = "trash", role = "backlog-danger-button", size = "sm", variant = "default", busy = pending,
			actions = { click = "prompt-milestone-delete=" .. (group.id :: string) },
			disabled = not editable or pending,
		}))
	elseif group.key == "none" then
		table.insert(right, ui.button("", {
			key = "add-task", icon = "plus", size = "sm", variant = "quiet",
			title = "New task", aria = "New task",
			actions = { click = "new-task" },
			disabled = not editable,
		}))
	end

	local children: { Node } = {
		ui.node("row", {
			key = "header", role = "backlog-milestone-header",
			gap = "sm", align = "center", justify = "between", wrap = true,
		}, {
			ui.node("row", { key = "left", gap = "sm", align = "center", wrap = true }, left),
			ui.node("row", { key = "right", gap = "xs", align = "center", wrap = true }, right),
		}),
	}

	local confirm = state.milestone_confirm
	if confirm and group.id == confirm.id then
		local confirm_text: string
		local confirm_actions: { Node }
		if confirm.kind == "archive" then
			confirm_text = "Archive " .. confirm.title .. "? Tasks keep this milestone."
			confirm_actions = {
				ui.button("Confirm archive", {
					key = "confirm-archive", size = "sm", variant = "primary", busy = pending,
					actions = { click = "confirm-milestone-archive" }, disabled = not editable or pending,
				}),
				ui.button("Cancel", {
					key = "cancel", size = "sm", variant = "default",
					actions = { click = "cancel-milestone-confirm" }, disabled = pending,
				}),
			}
		elseif confirm.kind == "remove" then
			confirm_text = "Remove " .. confirm.title .. "? Archives the milestone; choose how to update board tasks."
			local other_options: { any } = {}
			for _, ms in state.milestones do
				if ms.id ~= confirm.id and not ms.archived then
					table.insert(other_options, { value = ms.id, label = ms.title })
				end
			end
			confirm_actions = {
				ui.button("Clear from tasks", {
					key = "confirm-remove-clear", size = "sm", variant = "primary", busy = pending,
					actions = { click = "confirm-milestone-remove-clear" }, disabled = not editable or pending,
				}),
				ui.button("Keep on tasks", {
					key = "confirm-remove-keep", size = "sm", variant = "default", busy = pending,
					actions = { click = "confirm-milestone-remove-keep" }, disabled = not editable or pending,
				}),
			}
			if #other_options > 0 then
				local target = confirm.reassign_to or other_options[1].value
				table.insert(confirm_actions, ui.node("select", {
					key = "milestone-reassign-target",
					variant = "field",
					value = target,
					options = other_options,
					aria = "Reassign target milestone",
					open = confirm.reassign_open == true,
					active = confirm.reassign_active or target,
					disabled = not editable or pending,
				}))
				table.insert(confirm_actions, ui.button("Reassign", {
					key = "confirm-remove-reassign", size = "sm", variant = "default", busy = pending,
					actions = { click = "confirm-milestone-remove-reassign" }, disabled = not editable or pending,
				}))
			end
			table.insert(confirm_actions, ui.button("Cancel", {
				key = "cancel", size = "sm", variant = "default",
				actions = { click = "cancel-milestone-confirm" }, disabled = pending,
			}))
		else
			confirm_text = "Permanently delete " .. confirm.title .. "? It will be removed from tasks and drafts and cannot be restored."
			confirm_actions = {
				ui.button("Confirm delete", {
					key = "confirm-delete", role = "backlog-danger-button", size = "sm", variant = "default", busy = pending,
					actions = { click = "confirm-milestone-delete" }, disabled = not editable or pending,
				}),
				ui.button("Cancel", {
					key = "cancel", size = "sm", variant = "default",
					actions = { click = "cancel-milestone-confirm" }, disabled = pending,
				}),
			}
		end
		table.insert(children, ui.node("col", {
			key = "confirm",
			role = if confirm.kind == "delete" then "backlog-detail-confirm-danger" else "backlog-detail-confirm",
			gap = "sm",
		}, {
			ui.text(if confirm.kind == "delete" then ui.span(confirm_text, "warning") else confirm_text),
			ui.node("row", { gap = "sm", wrap = true }, confirm_actions),
		}))
	end

	if not collapsed then
		local visible_limit = 10
		local count = #group.tasks
		if count == 0 then
			table.insert(children, ui.node("text", {
				key = "empty", role = "backlog-milestone-empty",
				spans = { ui.span(if data.trim(state.filters.query) ~= "" then "No matching tasks" else "No tasks", "muted") },
			}))
		else
			local limit = if show_all or count <= visible_limit then count else visible_limit
			local items: { Node } = {}
			for index = 1, limit do
				table.insert(items, milestone_task_row(group.tasks[index]))
			end
			table.insert(children, ui.node("list", {
				key = "tasks", role = "backlog-milestone-tasks",
				selected = nil,
			}, items))
			if count > visible_limit then
				table.insert(children, ui.node("row", { key = "more", role = "backlog-milestone-more" }, {
					ui.button(if show_all then "Show fewer tasks" else "Show all " .. tostring(count) .. " tasks", {
						key = "toggle-show-all", size = "sm", variant = "quiet",
						actions = { click = "toggle-milestone-show-all=" .. group.key },
					}),
				}))
			end
		end
	end

	return ui.node("col", { key = group.key, role = "backlog-milestone-group", gap = "xs" }, children)
end

local function milestones_view(state: ViewState, deps: Deps, detail: DetailView?): Node
	local rows: { Node } = {}
	if not state.updated then
		table.insert(rows, toolbar(state, deps))
	end
	if state.updated then
		local left: { Node } = {}
		if #state.archived_milestones > 0 or state.milestone_show_archived then
			table.insert(left, ui.button(
				(if state.milestone_show_archived then "Hide archived" else "Show archived")
					.. " (" .. tostring(#state.archived_milestones) .. ")",
				{
					key = "toggle-archived", icon = "box", size = "sm",
					variant = if state.milestone_show_archived then "default" else "quiet",
					actions = { click = "toggle-milestone-archived" },
				}
			))
		end
		if data.trim(state.filters.query) ~= "" then
			table.insert(left, ui.button("Clear search", {
				key = "clear-filters", icon = "x", size = "sm", variant = "quiet",
				actions = { click = "clear-filters" },
			}))
		end
		local right: { Node } = {
			ui.node("row", { key = "search-wrap", role = "backlog-search-wrap", grow = 1, basis = 0, min = { w = "18ch" } }, {
				ui.node("input", {
					key = "search",
					text = state.search_draft.text,
					cursor = state.search_draft.cursor,
					anchor = state.search_draft.anchor,
					icon = "search",
					placeholder = "Search tasks",
					aria = "Search tasks",
					keys = { "/" },
					clear = true,
					grow = 1,
					basis = 0,
				}),
			}),
		}
		table.insert(rows, ui.node("row", {
			key = "filter-bar", role = "backlog-filter-bar", gap = "md", wrap = true, align = "center", justify = "between",
		}, {
			ui.node("row", { key = "left", gap = "sm", align = "center", wrap = true, grow = 1 }, left),
			ui.node("row", { key = "right", role = "backlog-filter-right", gap = "sm", align = "center", grow = 1, min = { w = "24ch" } }, right),
		}))
	end
	if state.error then
		local message = if state.updated then "Showing last successful load. " .. state.error else state.error
		table.insert(rows, ui.text(ui.span(message, "warning")))
	end
	if state.milestone_load_error then
		table.insert(rows, ui.text(ui.span("Milestones warning: " .. state.milestone_load_error, "warning")))
	end
	if state.milestone_error then
		table.insert(rows, ui.node("row", { key = "milestone-error", role = "backlog-form-error-banner", gap = "sm", align = "center", justify = "between" }, {
			ui.node("text", { key = "message", role = "backlog-form-error-text", spans = { ui.span(state.milestone_error, "warning") }, grow = 1 }),
			ui.button("Dismiss", {
				key = "dismiss", size = "sm", variant = "quiet",
				actions = { click = "dismiss-milestone-error" },
			}),
		}))
	end
	if state.updated then
		local active_groups, archived_groups = milestones.group_tasks(
			state.milestones, state.archived_milestones, state.all_tasks, state.filters.query
		)
		local body: { Node } = {}
		if #active_groups == 0 and #archived_groups == 0 then
			table.insert(body, ui.node("text", {
				key = "empty-milestones", role = "backlog-milestone-empty",
				spans = { ui.span(if data.trim(state.filters.query) ~= "" then "No matching tasks or milestones." else "No milestones yet. Click New milestone to create one.", "muted") },
			}))
		else
			for _, group in active_groups do
				table.insert(body, milestone_group_view(state, deps, group))
			end
			if state.milestone_show_archived and #archived_groups > 0 then
				table.insert(body, ui.node("text", {
					key = "archived-heading", role = "backlog-form-section-title",
					spans = { ui.span("Archived milestones", "muted") },
				}))
				for _, group in archived_groups do
					table.insert(body, milestone_group_view(state, deps, group))
				end
			end
		end
		table.insert(rows, ui.node("scroll", {
			key = "milestones", role = "backlog-milestones",
			grow = 1, basis = 0, min = { h = 0 }, gap = "md",
		}, body))
	end
	return ui.node("col", { role = if detail then "backlog-main-with-drawer" else "backlog-board", grow = 1, min = { h = 0 } }, rows)
end

local function milestone_form_view(state: ViewState, deps: Deps, form: MilestoneForm): Node
	local heading_text = if form.mode == "add" then "New milestone" else "Rename milestone"
	local primary_text = if form.mode == "add" then "Create milestone" else "Save changes"
	local rows: { Node } = {
		ui.node("row", { key = "header", role = "backlog-form-header", gap = "md", wrap = true, align = "center", justify = "between" }, {
			ui.node("text", { key = "heading", role = "backlog-form-heading", spans = { ui.span(heading_text, "strong") } }),
			ui.node("row", { key = "controls", gap = "sm", wrap = true, align = "center" }, {
				ui.button(primary_text, {
					key = "submit-milestone", icon = "check", variant = "primary", keys = { "cmd", "enter" },
					actions = { click = "submit-milestone-form" }, busy = form.saving,
					disabled = not deps.can_write(state) or form.saving,
				}),
				ui.button("Cancel", {
					key = "cancel-milestone", icon = "x", variant = "default", keys = { "escape" },
					actions = { click = "cancel-milestone-form" }, disabled = form.saving,
				}),
			}),
		}),
	}
	if form.error then
		table.insert(rows, ui.node("row", { key = "milestone-form-error", role = "backlog-form-error-banner", gap = "sm", align = "center", justify = "between" }, {
			ui.node("text", { key = "message", role = "backlog-form-error-text", spans = { ui.span(form.error, "warning") }, grow = 1 }),
			ui.button("Dismiss", {
				key = "dismiss", size = "sm", variant = "quiet",
				actions = { click = "dismiss-milestone-form-error" },
			}),
		}))
	end
	local fields: { Node } = {
		ui.node("col", { key = "field-title", role = "backlog-form-section", gap = "xs" }, {
			ui.node("text", { key = "label", role = "backlog-form-section-title", spans = { ui.span("Title", "muted") } }),
			ui.node("input", {
				key = "title", text = form.title.text, cursor = form.title.cursor, anchor = form.title.anchor,
				placeholder = "Milestone title", aria = "Milestone title", disabled = form.saving,
			}),
		}),
	}
	if form.mode == "add" then
		table.insert(fields, ui.node("col", { key = "field-description", role = "backlog-form-section", gap = "xs" }, {
			ui.node("text", { key = "label", role = "backlog-form-section-title", spans = { ui.span("Description", "muted") } }),
			ui.node("editor", {
				key = "description", text = form.description.text, cursor = form.description.cursor, anchor = form.description.anchor,
				placeholder = "Optional scope or goals", aria = "Milestone description", disabled = form.saving,
			}),
		}))
	end
	local ms_dp = if form.date_picker and not form.saving
		then date_picker_popover(form.date_picker, form.due_date.text, "dp-ms")
		else nil
	local ms_due_children: { Node } = {
		ui.node("row", { key = "dp-row", role = "backlog-dp-row", gap = "xs", align = "center" }, {
			ui.node("input", {
				key = "due_date", text = form.due_date.text, cursor = form.due_date.cursor, anchor = form.due_date.anchor,
				placeholder = if form.mode == "rename" then "Leave blank to clear due date" else "Optional YYYY-MM-DD",
				aria = "Milestone due date", disabled = form.saving,
			}),
			ui.button("", {
				key = "dp-trigger", icon = "calendar", size = "sm",
				variant = if ms_dp then "primary" else "default",
				role = "backlog-dp-trigger",
				title = "Pick due date", aria = "Pick due date",
				disabled = form.saving,
				actions = { click = "dp-ms-toggle" },
			}),
		}),
	}
	if ms_dp then
		table.insert(ms_due_children, ms_dp)
	end
	table.insert(fields, ui.node("col", { key = "field-due_date", role = "backlog-form-section", gap = "xs" }, {
		ui.node("text", { key = "label", role = "backlog-form-section-title", spans = { ui.span("Due date (YYYY-MM-DD)", "muted") } }),
		ui.node("col", {
			key = "dp-wrap",
			role = if ms_dp then "backlog-suggest-wrap-open" else "backlog-suggest-wrap",
			min = { w = 0 },
		}, ms_due_children),
	}))
	if form.mode == "add" and #(state.workspace_projects or {}) >= 2 and data.supports_multi_answer(state.cli_version) then
		table.insert(fields, ui.node("col", { key = "field-link_projects", role = "backlog-form-section", gap = "xs" }, {
			ui.node("text", { key = "label", role = "backlog-form-section-title", spans = { ui.span("Link workspace projects (comma-separated)", "muted") } }),
			ui.node("input", {
				key = "link_projects", text = form.link_projects.text, cursor = form.link_projects.cursor, anchor = form.link_projects.anchor,
				placeholder = "e.g. web, api", aria = "Link workspace projects", disabled = form.saving,
			}),
		}))
	end
	table.insert(rows, ui.node("scroll", {
		key = "milestone-form-fields", role = "backlog-form-fields", grow = 1, basis = 0, min = { h = 0 }, gap = "md",
	}, fields))
	if ms_dp then
		table.insert(rows, ui.node("col", {
			key = "suggest-backdrop",
			role = "backlog-suggest-backdrop",
			actions = { click = "dismiss-suggest" },
		}, { ui.text(" ") }))
	end
	return ui.node("col", { role = "backlog-task-form", gap = "md" }, rows)
end

local function picker_view(picker: MovePicker): Node
	local options = {}
	for index, status in picker.destinations do
		table.insert(options, ui.node("item", { key = tostring(index), label = status }))
	end
	return ui.col({
		ui.text(ui.span("Move " .. picker.task .. " to", "strong")),
		ui.node("list", {
			key = "destinations", max = 0.62,
			selected = "main.destinations." .. tostring(picker.index),
		}, options),
		ui.row({ action_button("Cancel", "cancel-move", "escape") }),
	})
end

local function shortcuts_modal(): Node
	local rows: { { key: string, desc: string } } = {
		{ key = "⌘K / Ctrl+K", desc = "Open global search across tasks, docs & decisions" },
		{ key = "/", desc = "Focus search in Tasks/Milestones, or open global search" },
		{ key = "N", desc = "Create new task, milestone, draft, doc, or decision" },
		{ key = "E", desc = "Edit open task, doc, or decision detail" },
		{ key = "M", desc = "Move selected task to another status (Board)" },
		{ key = "R", desc = "Refresh current board or open detail view" },
		{ key = "↑ ↓ ← →", desc = "Navigate cards and columns (Board)" },
		{ key = "Shift + ↑↓", desc = "Reorder selected task within column (Board)" },
		{ key = "⌘↵ / Ctrl+↵", desc = "Save / submit open form" },
		{ key = "Escape", desc = "Close overlay, cancel edit, or go back" },
		{ key = "?", desc = "Toggle this keyboard shortcuts sheet" },
	}
	local items: { Node } = {}
	for i, item in rows do
		table.insert(items, ui.node("row", {
			key = "sc-" .. tostring(i),
			role = "backlog-shortcuts-row",
			gap = "md", align = "center", justify = "between",
		}, {
			ui.node("text", { key = "desc", spans = { item.desc }, grow = 1 }),
			ui.node("text", { key = "k", role = "backlog-kbd", spans = { ui.span(item.key, "mono strong") } }),
		}))
	end
	return ui.node("col", {
		key = "shortcuts-overlay",
		role = "backlog-shortcuts-overlay",
	}, {
		ui.node("col", {
			key = "backdrop",
			role = "backlog-shortcuts-backdrop",
			actions = { click = "close-shortcuts" },
		}, {}),
		ui.node("col", {
			key = "modal",
			role = "backlog-shortcuts-modal",
			aria = "Keyboard shortcuts",
			gap = "sm",
		}, {
			ui.node("row", { key = "head", gap = "sm", align = "center", justify = "between" }, {
				ui.node("text", { key = "title", role = "backlog-form-heading", spans = { ui.span("Keyboard shortcuts", "strong") } }),
				ui.button("Close", {
					key = "close", size = "sm", variant = "quiet", keys = { "escape" },
					actions = { click = "close-shortcuts" },
				}),
			}),
			ui.node("col", { key = "list", gap = "xs" }, items),
		}),
	})
end

return {
	toolbar = toolbar,
	sidebar = sidebar,
	with_sidebar = with_sidebar,
	shortcuts_modal = shortcuts_modal,
	display_task_date = display_task_date,
	record_text = record_text,
	uses_detail_panel = uses_detail_panel,
	details_view = details_view,
	board_view = board_view,
	milestones_view = milestones_view,
	milestone_form_view = milestone_form_view,
	form_view = form_view,
	picker_view = picker_view,
}

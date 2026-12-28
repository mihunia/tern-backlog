--!strict

local data = require("./backlog-data")
local writes = require("./backlog-write")
local records = require("./backlog-records")
local views = require("./backlog-view")
local markdown = require("./backlog-markdown")
local paths = require("./backlog-path")

type Task = data.Task
type Document = data.Document
type DocumentDetails = data.DocumentDetails
type Decision = data.Decision
type DecisionDetails = data.DecisionDetails
type RecordConfirm = records.RecordConfirm
type DraftForm = records.DraftForm
type DocForm = records.DocForm
type DecisionForm = records.DecisionForm

export type SectionDetail = {
	section: "docs" | "decisions",
	id: string,
	title: string,
	loading: boolean,
	error: string?,
	doc: DocumentDetails?,
	decision: DecisionDetails?,
	supersede_open: boolean?,
	supersede_draft: any,
	supersede_focused: boolean?,
	supersede_error: string?,
}

local ui = tern.ui

local function decision_tone(status: string): string
	local key = string.lower(data.trim(status))
	if key == "accepted" then
		return "success"
	elseif key == "rejected" then
		return "error"
	elseif key == "proposed" then
		return "warning"
	elseif key == "superseded" then
		return "muted"
	end
	return "neutral"
end

local function decision_glyph(status: string): (string, string)
	local key = string.lower(data.trim(status))
	if key == "accepted" then
		return "✓", "backlog-column-glyph-success"
	elseif key == "rejected" then
		return "⊗", "backlog-column-glyph-error"
	elseif key == "proposed" then
		return "◇", "backlog-column-glyph-warning"
	end
	return "⊘", "backlog-column-glyph-neutral"
end

local function format_meta_date(value: string?, relative: boolean): string?
	if not value or data.trim(value) == "" then
		return nil
	end
	if relative then
		local d = views.display_task_date(value, true)
		if d then return d end
	end
	local date, hm = string.match(value, "^(%d%d%d%d%-%d%d%-%d%d)[Tt ](%d%d:%d%d)")
	if date and hm then
		return date .. " " .. hm
	end
	return string.match(value, "^(%d%d%d%d%-%d%d%-%d%d)") or value
end

local function label_badge(label: string): Node
	return ui.node("badge", {
		text = "#" .. label,
		tone = "info",
		role = "backlog-label-badge",
	})
end

local function confirm_banner(state: any, confirm: RecordConfirm, editable: boolean, pending: boolean): Node
	local text: string
	local ok_label: string
	local ok_act: string
	local danger = confirm.kind == "delete" or confirm.kind == "reject"
	if confirm.kind == "archive" then
		text = "Archive " .. confirm.title .. "? Keeps its ID reserved."
		ok_label = "Confirm archive"
		ok_act = "confirm-record-archive"
	elseif confirm.kind == "promote" then
		text = "Promote " .. confirm.title .. " to an active board task?"
		ok_label = "Confirm promote"
		ok_act = "confirm-record-promote"
	elseif confirm.kind == "accept" then
		text = "Mark decision \"" .. confirm.title .. "\" as accepted?"
		ok_label = "Confirm accept"
		ok_act = "confirm-record-accept"
	elseif confirm.kind == "reject" then
		text = "Mark decision \"" .. confirm.title .. "\" as rejected?"
		ok_label = "Confirm reject"
		ok_act = "confirm-record-reject"
	else
		text = "Permanently delete \"" .. confirm.title .. "\"? This cannot be undone."
		ok_label = "Confirm delete"
		ok_act = "confirm-record-delete"
	end
	return ui.node("col", {
		key = "confirm-" .. confirm.id,
		role = if danger then "backlog-detail-confirm-danger" else "backlog-detail-confirm",
		gap = "sm",
	}, {
		ui.text(if danger then ui.span(text, "warning") else text),
		ui.node("row", { gap = "sm", wrap = true }, {
			ui.button(ok_label, {
				key = "confirm-ok",
				role = if danger then "backlog-danger-button" else nil,
				size = "sm",
				variant = if danger then "default" else "primary",
				busy = pending,
				actions = { click = ok_act },
				disabled = not editable or pending,
			}),
			ui.button("Cancel", {
				key = "confirm-cancel",
				size = "sm",
				variant = "default",
				actions = { click = "cancel-record-confirm" },
				disabled = pending,
			}),
		}),
	})
end

local function section_filter_bar(state: any, extra_left: { Node }?): Node
	local left: { Node } = {
		ui.node("row", { key = "scope-switch", role = "backlog-list-scope", gap = "xs", align = "center" }, {
			ui.button("Active", {
				key = "section-scope-active", size = "sm",
				variant = if state.section_scope == "active" then "default" else "quiet",
				actions = { click = "section-scope-active" },
			}),
			ui.button("Archived", {
				key = "section-scope-archived", size = "sm",
				variant = if state.section_scope == "archived" then "default" else "quiet",
				actions = { click = "section-scope-archived" },
			}),
		}),
	}
	for _, node in extra_left or {} do
		table.insert(left, node)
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
				placeholder = "Search " .. state.mode,
				aria = "Search " .. state.mode,
				keys = { "/" },
				clear = true,
				grow = 1,
				basis = 0,
			}),
		}),
	}
	return ui.node("row", {
		key = "filter-bar", role = "backlog-filter-bar", gap = "md", wrap = true, align = "center", justify = "between",
	}, {
		ui.node("row", { key = "left", gap = "sm", align = "center", wrap = true, grow = 1 }, left),
		ui.node("row", { key = "right", role = "backlog-filter-right", gap = "sm", align = "center", grow = 1, min = { w = "24ch" } }, right),
	})
end

local function drafts_view(state: any, deps: views.Deps): Node
	local editable = deps.can_write(state)
	local rows: { Node } = {}
	if not state.updated then
		table.insert(rows, views.toolbar(state, deps))
	end
	if state.updated then
		table.insert(rows, section_filter_bar(state))
	end
	if state.section_error then
		table.insert(rows, ui.node("row", { key = "section-error", role = "backlog-form-error-banner", gap = "sm", align = "center", justify = "between" }, {
			ui.node("text", { key = "msg", role = "backlog-form-error-text", spans = { ui.span(state.section_error, "warning") }, grow = 1 }),
			ui.button("Dismiss", { key = "dismiss", size = "sm", variant = "quiet", actions = { click = "dismiss-section-error" } }),
		}))
	end
	local body: { Node } = {}
	local list = if state.section_scope == "archived" then (state.archived_drafts or {}) else (state.drafts or {})
	local visible = records.filter_drafts(list, state.filters.query)
	if state.section_loading and #list == 0 then
		table.insert(body, ui.text(ui.span("Loading drafts…", "muted")))
	elseif #visible == 0 then
		table.insert(body, ui.node("text", {
			key = "empty", role = "backlog-milestone-empty",
			spans = { ui.span(if state.section_scope == "archived" then "No archived drafts" else "No drafts yet. Click New draft to capture an idea.", "muted") },
		}))
	else
		local confirm: RecordConfirm? = state.record_confirm
		for _, draft in visible do
			local pending = writes.pending(state.root, "draft:" .. draft.id)
			local left: { Node } = {
				ui.node("text", { key = "id", role = "backlog-milestone-task-id", spans = { ui.span(draft.id, "mono muted") } }),
				ui.node("text", { key = "title", role = "backlog-section-title", spans = { ui.span(draft.title, "strong") } }),
			}
			for _, label in draft.labels or {} do
				table.insert(left, label_badge(label))
			end
			local right: { Node } = {}
			if state.section_scope == "archived" then
				table.insert(right, ui.button("Restore", {
					key = "restore", icon = "undo", size = "sm", variant = "default", busy = pending,
					actions = { click = "restore-draft=" .. draft.id }, disabled = not editable or pending,
				}))
				table.insert(right, ui.button("Delete", {
					key = "delete", icon = "trash", role = "backlog-danger-button", size = "sm", variant = "default", busy = pending,
					actions = { click = "prompt-draft-delete=" .. draft.id }, disabled = not editable or pending,
				}))
			else
				table.insert(right, ui.button("Promote", {
					key = "promote", icon = "plus", size = "sm", variant = "default", busy = pending,
					actions = { click = "prompt-draft-promote=" .. draft.id }, disabled = not editable or pending,
				}))
				table.insert(right, ui.button("Archive", {
					key = "archive", icon = "box", size = "sm", variant = "quiet", busy = pending,
					actions = { click = "prompt-draft-archive=" .. draft.id }, disabled = not editable or pending,
				}))
			end
			local group: { Node } = {
				ui.node("row", { key = "row", role = "backlog-milestone-header", gap = "sm", align = "center", justify = "between", wrap = true }, {
					ui.node("row", { key = "left", gap = "sm", align = "center", wrap = true }, left),
					ui.node("row", { key = "right", gap = "xs", align = "center", wrap = true }, right),
				}),
			}
			if confirm and confirm.section == "drafts" and confirm.id == draft.id then
				table.insert(group, confirm_banner(state, confirm, editable, pending))
			end
			table.insert(body, ui.node("col", { key = "draft-" .. draft.id, role = "backlog-milestone-group", gap = "xs" }, group))
		end
	end
	table.insert(rows, ui.node("scroll", {
		key = "drafts-scroll", role = "backlog-milestones", grow = 1, basis = 0, min = { h = 0 }, gap = "sm",
	}, body))
	return ui.node("col", { role = "backlog-board", grow = 1, min = { h = 0 } }, rows)
end

local function docs_view(state: any, deps: views.Deps): Node
	local editable = deps.can_write(state)
	local rows: { Node } = {}
	if not state.updated then
		table.insert(rows, views.toolbar(state, deps))
	end
	if state.updated then
		table.insert(rows, section_filter_bar(state))
	end
	if state.section_error then
		table.insert(rows, ui.node("row", { key = "section-error", role = "backlog-form-error-banner", gap = "sm", align = "center", justify = "between" }, {
			ui.node("text", { key = "msg", role = "backlog-form-error-text", spans = { ui.span(state.section_error, "warning") }, grow = 1 }),
			ui.button("Dismiss", { key = "dismiss", size = "sm", variant = "quiet", actions = { click = "dismiss-section-error" } }),
		}))
	end
	local body: { Node } = {}
	local list = if state.section_scope == "archived" then (state.archived_docs or {}) else (state.docs or {})
	local visible = records.filter_docs(list, state.filters.query)
	if state.section_loading and #list == 0 then
		table.insert(body, ui.text(ui.span("Loading documents…", "muted")))
	elseif #visible == 0 then
		table.insert(body, ui.node("text", {
			key = "empty", role = "backlog-milestone-empty",
			spans = { ui.span(if state.section_scope == "archived" then "No archived documents" else "No documents yet. Click New doc to write project guidance.", "muted") },
		}))
	else
		local confirm: RecordConfirm? = state.record_confirm
		table.insert(body, ui.node("row", { key = "doc-table-header", role = "backlog-table-header", gap = "md", align = "center" }, {
			ui.node("text", { key = "h-id", role = "backlog-table-col-id", spans = { ui.span("ID", "muted") } }),
			ui.node("text", { key = "h-title", role = "backlog-table-col-title", spans = { ui.span("TITLE", "muted") }, grow = 1 }),
			ui.node("text", { key = "h-path", role = "backlog-table-col-path", spans = { ui.span("PATH", "muted") } }),
			ui.node("text", { key = "h-date", role = "backlog-table-col-date", spans = { ui.span("UPDATED", "muted") } }),
			ui.node("text", { key = "h-actions", role = "backlog-table-col-actions-sm", spans = { "" } }),
		}))
		for _, doc in visible do
			local pending = writes.pending(state.root, "doc:" .. doc.id)
			local title_items: { Node } = {
				ui.node("text", {
					key = "title", role = "backlog-section-title",
					spans = { ui.span(doc.title, "strong") },
					actions = { click = "open-doc=" .. doc.id },
					truncate = "tail",
				}),
			}
			for _, label in doc.labels or {} do
				table.insert(title_items, label_badge(label))
			end
			local left: { Node } = {
				ui.node("text", { key = "id", role = "backlog-table-col-id", spans = { ui.span(doc.id, "mono muted") } }),
				ui.node("row", { key = "title-cell", role = "backlog-table-col-title", gap = "xs", align = "center", grow = 1, wrap = true }, title_items),
				ui.node("text", {
					key = "path-cell", role = "backlog-table-col-path",
					spans = { ui.span(doc.path or "—", "mono muted") },
					truncate = "middle",
				}),
				ui.node("text", {
					key = "date-cell", role = "backlog-table-col-date",
					spans = { ui.span(format_meta_date(doc.updatedAt or doc.createdAt, true) or "—", "muted") },
				}),
			}
			local right: { Node } = {
				ui.button("Open", {
					key = "open", size = "sm", variant = "quiet",
					actions = { click = "open-doc=" .. doc.id },
				}),
			}
			if state.section_scope == "archived" then
				table.insert(right, ui.button("Restore", {
					key = "restore", icon = "undo", size = "sm", variant = "default", busy = pending,
					actions = { click = "restore-doc=" .. doc.id }, disabled = not editable or pending,
				}))
				table.insert(right, ui.button("Delete", {
					key = "delete", icon = "trash", role = "backlog-danger-button", size = "sm", variant = "default", busy = pending,
					actions = { click = "prompt-doc-delete=" .. doc.id }, disabled = not editable or pending,
				}))
			else
				table.insert(right, ui.button("Archive", {
					key = "archive", icon = "box", size = "sm", variant = "quiet", busy = pending,
					actions = { click = "prompt-doc-archive=" .. doc.id }, disabled = not editable or pending,
				}))
			end
			local group: { Node } = {
				ui.node("row", { key = "row", role = "backlog-table-row", gap = "md", align = "center", justify = "between" }, {
					ui.node("row", { key = "left", gap = "md", align = "center", grow = 1 }, left),
					ui.node("row", { key = "right", role = "backlog-table-col-actions-sm", gap = "xs", align = "center", justify = "end" }, right),
				}),
			}
			if confirm and confirm.section == "docs" and confirm.id == doc.id then
				table.insert(group, confirm_banner(state, confirm, editable, pending))
			end
			table.insert(body, ui.node("col", { key = "doc-" .. doc.id, role = "backlog-table-item", gap = "xs" }, group))
		end
	end
	table.insert(rows, ui.node("scroll", {
		key = "docs-scroll", role = "backlog-milestones", grow = 1, basis = 0, min = { h = 0 }, gap = "sm",
	}, body))
	return ui.node("col", { role = "backlog-board", grow = 1, min = { h = 0 } }, rows)
end

local function decisions_view(state: any, deps: views.Deps): Node
	local editable = deps.can_write(state)
	local rows: { Node } = {}
	if not state.updated then
		table.insert(rows, views.toolbar(state, deps))
	end
	if state.updated then
		local statuses: { Node } = {
			ui.node("row", { key = "status-filter", role = "backlog-list-scope", gap = "xs", align = "center" }, {
				ui.button("All", { key = "dec-st-all", size = "sm", variant = if state.decision_status_filter == "" then "default" else "quiet", actions = { click = "dec-status-all" } }),
				ui.button("Proposed", { key = "dec-st-proposed", size = "sm", variant = if state.decision_status_filter == "proposed" then "default" else "quiet", actions = { click = "dec-status-proposed" } }),
				ui.button("Accepted", { key = "dec-st-accepted", size = "sm", variant = if state.decision_status_filter == "accepted" then "default" else "quiet", actions = { click = "dec-status-accepted" } }),
				ui.button("Rejected", { key = "dec-st-rejected", size = "sm", variant = if state.decision_status_filter == "rejected" then "default" else "quiet", actions = { click = "dec-status-rejected" } }),
				ui.button("Superseded", { key = "dec-st-superseded", size = "sm", variant = if state.decision_status_filter == "superseded" then "default" else "quiet", actions = { click = "dec-status-superseded" } }),
			}),
		}
		table.insert(rows, section_filter_bar(state, statuses))
	end
	if state.section_error then
		table.insert(rows, ui.node("row", { key = "section-error", role = "backlog-form-error-banner", gap = "sm", align = "center", justify = "between" }, {
			ui.node("text", { key = "msg", role = "backlog-form-error-text", spans = { ui.span(state.section_error, "warning") }, grow = 1 }),
			ui.button("Dismiss", { key = "dismiss", size = "sm", variant = "quiet", actions = { click = "dismiss-section-error" } }),
		}))
	end
	local body: { Node } = {}
	local list = if state.section_scope == "archived" then (state.archived_decisions or {}) else (state.decisions or {})
	local visible = records.filter_decisions(list, state.filters.query, state.decision_status_filter)
	if state.section_loading and #list == 0 then
		table.insert(body, ui.text(ui.span("Loading decisions…", "muted")))
	elseif #visible == 0 then
		table.insert(body, ui.node("text", {
			key = "empty", role = "backlog-milestone-empty",
			spans = { ui.span(if state.section_scope == "archived" then "No archived decisions" else "No decisions yet. Click New decision to record one.", "muted") },
		}))
	else
		local confirm: RecordConfirm? = state.record_confirm
		table.insert(body, ui.node("row", { key = "dec-table-header", role = "backlog-table-header", gap = "md", align = "center" }, {
			ui.node("text", { key = "h-id", role = "backlog-table-col-id", spans = { ui.span("ID", "muted") } }),
			ui.node("text", { key = "h-title", role = "backlog-table-col-title", spans = { ui.span("TITLE", "muted") }, grow = 1 }),
			ui.node("text", { key = "h-status", role = "backlog-table-col-status", spans = { ui.span("STATUS", "muted") } }),
			ui.node("text", { key = "h-date", role = "backlog-table-col-date", spans = { ui.span("DATE", "muted") } }),
			ui.node("text", { key = "h-actions", role = "backlog-table-col-actions", spans = { "" } }),
		}))
		for _, dec in visible do
			local pending = writes.pending(state.root, "decision:" .. dec.id)
			local glyph, glyph_role = decision_glyph(dec.status)
			local left: { Node } = {
				ui.node("row", { key = "id-cell", role = "backlog-table-col-id", gap = "xs", align = "center" }, {
					ui.node("text", { key = "glyph", role = glyph_role, spans = { glyph } }),
					ui.node("text", { key = "id", role = "backlog-milestone-task-id", spans = { ui.span(dec.id, "mono muted") } }),
				}),
				ui.node("text", {
					key = "title", role = "backlog-section-title",
					spans = { ui.span(dec.title, "strong") },
					actions = { click = "open-decision=" .. dec.id },
					grow = 1,
					truncate = "tail",
				}),
				ui.node("row", { key = "status-cell", role = "backlog-table-col-status", align = "center" }, {
					ui.badge(dec.status, decision_tone(dec.status)),
				}),
				ui.node("text", {
					key = "date-cell", role = "backlog-table-col-date",
					spans = { ui.span(format_meta_date(dec.date, true) or "—", "muted") },
				}),
			}
			local right: { Node } = {
				ui.button("Open", {
					key = "open", size = "sm", variant = "quiet",
					actions = { click = "open-decision=" .. dec.id },
				}),
			}
			if state.section_scope == "archived" then
				table.insert(right, ui.button("Restore", {
					key = "restore", icon = "undo", size = "sm", variant = "default", busy = pending,
					actions = { click = "restore-decision=" .. dec.id }, disabled = not editable or pending,
				}))
				table.insert(right, ui.button("Delete", {
					key = "delete", icon = "trash", role = "backlog-danger-button", size = "sm", variant = "default", busy = pending,
					actions = { click = "prompt-decision-delete=" .. dec.id }, disabled = not editable or pending,
				}))
			else
				if string.lower(dec.status) == "proposed" then
					table.insert(right, ui.button("Accept", {
						key = "accept", icon = "check", size = "sm", variant = "default", busy = pending,
						actions = { click = "prompt-decision-accept=" .. dec.id }, disabled = not editable or pending,
					}))
					table.insert(right, ui.button("Reject", {
						key = "reject", icon = "x", size = "sm", variant = "quiet", busy = pending,
						actions = { click = "prompt-decision-reject=" .. dec.id }, disabled = not editable or pending,
					}))
				end
				table.insert(right, ui.button("Archive", {
					key = "archive", icon = "box", size = "sm", variant = "quiet", busy = pending,
					actions = { click = "prompt-decision-archive=" .. dec.id }, disabled = not editable or pending,
				}))
			end
			local group: { Node } = {
				ui.node("row", { key = "row", role = "backlog-table-row", gap = "md", align = "center", justify = "between" }, {
					ui.node("row", { key = "left", gap = "md", align = "center", grow = 1 }, left),
					ui.node("row", { key = "right", role = "backlog-table-col-actions", gap = "xs", align = "center", justify = "end" }, right),
				}),
			}
			if dec.supersededBy and dec.supersededBy ~= "" then
				table.insert(group, ui.node("text", {
					key = "superseded", role = "backlog-form-meta",
					spans = { ui.span("Superseded by " .. dec.supersededBy, "muted") },
				}))
			end
			if confirm and confirm.section == "decisions" and confirm.id == dec.id then
				table.insert(group, confirm_banner(state, confirm, editable, pending))
			end
			table.insert(body, ui.node("col", { key = "dec-" .. dec.id, role = "backlog-table-item", gap = "xs" }, group))
		end
	end
	table.insert(rows, ui.node("scroll", {
		key = "decisions-scroll", role = "backlog-milestones", grow = 1, basis = 0, min = { h = 0 }, gap = "sm",
	}, body))
	return ui.node("col", { role = "backlog-board", grow = 1, min = { h = 0 } }, rows)
end

local function referenced_by_section(ref: data.ReferencedBy?, lineage: any?, superseded_by: string?): Node?
	local items: { Node } = {}
	if ref then
		for _, t in ref.tasks or {} do
			if type(t) == "table" and type(t.id) == "string" then
				local label = t.id .. (if type(t.title) == "string" and t.title ~= "" then " · " .. t.title else "")
				table.insert(items, ui.button(label, {
					key = "ref-t-" .. t.id, size = "sm", variant = "quiet", role = "backlog-dep-chip",
					actions = { click = "open-task=" .. t.id },
				}))
			end
		end
		for _, d in ref.documents or {} do
			if type(d) == "table" and type(d.id) == "string" then
				local label = d.id .. (if type(d.title) == "string" and d.title ~= "" then " · " .. d.title else "")
				table.insert(items, ui.button(label, {
					key = "ref-doc-" .. d.id, size = "sm", variant = "quiet", role = "backlog-dep-chip",
					actions = { click = "open-doc=" .. d.id },
				}))
			end
		end
		for _, dec in ref.decisions or {} do
			if type(dec) == "table" and type(dec.id) == "string" then
				local label = dec.id .. (if type(dec.title) == "string" and dec.title ~= "" then " · " .. dec.title else "")
				table.insert(items, ui.button(label, {
					key = "ref-dec-" .. dec.id, size = "sm", variant = "quiet", role = "backlog-dep-chip",
					actions = { click = "open-decision=" .. dec.id },
				}))
			end
		end
	end
	if superseded_by and superseded_by ~= "" then
		table.insert(items, ui.button("Superseded by " .. superseded_by, {
			key = "superseded-by", size = "sm", variant = "quiet", role = "backlog-dep-chip",
			actions = { click = "open-decision=" .. superseded_by },
		}))
	end
	if type(lineage) == "table" and type(lineage.supersedes) == "table" then
		for i, prev in lineage.supersedes do
			local pid = if type(prev) == "string" then prev elseif type(prev) == "table" and type(prev.id) == "string" then prev.id else nil
			if pid then
				table.insert(items, ui.button("Supersedes " .. pid, {
					key = "supersedes-" .. tostring(i), size = "sm", variant = "quiet", role = "backlog-dep-chip",
					actions = { click = "open-decision=" .. pid },
				}))
			end
		end
	end
	if #items == 0 then
		return nil
	end
	return ui.node("col", { key = "referenced-by", role = "backlog-detail-section", gap = "xs" }, {
		ui.node("text", { key = "heading", role = "backlog-form-section-title", spans = { ui.span("Links & references", "muted") } }),
		ui.node("row", { key = "chips", gap = "xs", wrap = true }, items),
	})
end

local function kpi_card(key: string, label: string, value: number | string, tone: string?): Node
	return ui.node("col", { key = key, role = "backlog-kpi-card", gap = "xs", grow = 1, basis = 0, min = { w = "14ch" } }, {
		ui.node("text", { key = "label", role = "backlog-form-meta", spans = { ui.span(label, "muted") } }),
		ui.node("text", { key = "val", role = "backlog-kpi-value", spans = { ui.span(tostring(value), if tone then tone else "strong") } }),
	})
end

local function format_timing_days(metric: data.TimingMetric): string
	if metric.count <= 0 then
		return "—"
	end
	return string.format("%.1fd", metric.averageDays)
end

local function timing_kpi_card(key: string, label: string, metric: data.TimingMetric): Node
	local sub = if metric.count > 0
		then string.format("med %.1fd · p85 %.1fd · n=%d", metric.medianDays, metric.p85Days, metric.count)
		else "No samples yet"
	return ui.node("col", { key = "kpi-" .. key, role = "backlog-kpi-card", gap = "xs", grow = 1, basis = 0, min = { w = "14ch" } }, {
		ui.node("text", { key = "lbl", role = "backlog-kpi-label", spans = { ui.span(label, "muted") } }),
		ui.node("text", { key = "val", role = "backlog-kpi-value", spans = { ui.span(format_timing_days(metric), "strong") } }),
		ui.node("text", { key = "sub", role = "backlog-form-meta", spans = { ui.span(sub, "muted mono") } }),
	})
end

local function stat_link_rows(key: string, title: string, items: { any }, act: string, empty_label: string?): Node?
	if #items == 0 and not empty_label then
		return nil
	end
	local body: { Node } = {
		ui.node("text", { key = "heading", role = "backlog-form-section-title", spans = { ui.span(title, "muted") } }),
	}
	if #items == 0 then
		table.insert(body, ui.text(ui.span(empty_label :: string, "muted")))
	else
		for i, entry in items do
			if i > 8 then break end
			local nested_task = if type(entry) == "table" and type(entry.task) == "table" then entry.task else nil
			local id = if type(entry) == "table" and type(entry.id) == "string" then entry.id
				elseif type(entry) == "table" and type(entry.taskId) == "string" then entry.taskId
				elseif nested_task and type(nested_task.id) == "string" then nested_task.id
				else nil
			local text = if type(entry) == "table" and type(entry.title) == "string" then entry.title
				elseif type(entry) == "table" and type(entry.questionBody) == "string" then
					(if nested_task and type(nested_task.title) == "string" then nested_task.title .. " · " else "") .. entry.questionBody
				elseif type(entry) == "table" and type(entry.body) == "string" then entry.body
				elseif type(entry) == "table" and type(entry.question) == "string" then entry.question
				else tostring(id or "")
			local status = if type(entry) == "table" and type(entry.status) == "string" then entry.status
				elseif nested_task and type(nested_task.status) == "string" then nested_task.status
				else nil
			local left: { Node } = {}
			if id then
				table.insert(left, ui.node("text", { key = "id", role = "backlog-milestone-task-id", spans = { ui.span(id, "mono muted") } }))
			end
			if status then
				table.insert(left, ui.badge(status, decision_tone(status)))
			end
			table.insert(left, ui.node("text", { key = "t", spans = { text }, truncate = "tail" }))
			local row_opts: any = { key = "item-" .. tostring(i), role = "backlog-milestone-task", gap = "sm", align = "center", justify = "between" }
			if id and act ~= "" then
				table.insert(body, ui.node("row", row_opts, {
					ui.node("row", { key = "left", gap = "sm", align = "center", grow = 1 }, left),
					ui.button("Open", { key = "open", size = "sm", variant = "quiet", actions = { click = act .. "=" .. id } }),
				}))
			else
				table.insert(body, ui.node("row", row_opts, { ui.node("row", { key = "left", gap = "sm", align = "center", grow = 1 }, left) }))
			end
		end
	end
	return ui.node("col", { key = key, role = "backlog-milestone-group", gap = "xs" }, body)
end

local function overview_view(state: any, deps: views.Deps): Node
	local stats: data.StatsSnapshot? = state.stats
	if not stats then
		return ui.node("col", { role = "backlog-board", grow = 1, min = { h = 0 } }, {
			ui.text(ui.span("Loading statistics…", "muted")),
		})
	end
	local s = stats.summary
	local days = state.stats_days or ""
	local window_bar = ui.node("row", { key = "stats-window-bar", role = "backlog-filter-bar", gap = "sm", align = "center", justify = "between", wrap = true }, {
		ui.node("row", { key = "win", role = "backlog-list-scope", gap = "xs", align = "center" }, {
			ui.button("All", { key = "sw-all", size = "sm", variant = if days == "" then "default" else "quiet", actions = { click = "stats-days-all" } }),
			ui.button("90d", { key = "sw-90", size = "sm", variant = if days == "90" then "default" else "quiet", actions = { click = "stats-days-90" } }),
			ui.button("30d", { key = "sw-30", size = "sm", variant = if days == "30" then "default" else "quiet", actions = { click = "stats-days-30" } }),
			ui.button("14d", { key = "sw-14", size = "sm", variant = if days == "14" then "default" else "quiet", actions = { click = "stats-days-14" } }),
		}),
		ui.node("text", {
			key = "trend-summary", role = "backlog-form-meta",
			spans = {
				ui.span("Created " .. tostring(stats.trends.createdInWindow) .. " · Completed " .. tostring(stats.trends.completedInWindow) .. " · Avg/wk " .. tostring(math.floor(stats.trends.avgCompletedPerWeek * 10 + 0.5) / 10), "muted"),
			},
		}),
	})
	local body: { Node } = {
		ui.node("row", { key = "kpis-top", gap = "sm", wrap = true }, {
			kpi_card("open", "Open", s.openTasks),
			kpi_card("ready", "Ready", s.readyCount, "accent"),
			kpi_card("in-progress", "In progress", s.inProgressCount, "info"),
			kpi_card("blocked", "Blocked", s.blockedCount, if s.blockedCount > 0 then "warning" else nil),
			kpi_card("waiting", "Waiting on you", s.waitingOnHumanCount, if s.waitingOnHumanCount > 0 then "warning" else nil),
			kpi_card("done", "Completion", tostring(math.floor(s.completionPercentage + 0.5)) .. "%", "accent"),
		}),
		ui.node("row", { key = "kpis-sub", gap = "sm", wrap = true }, {
			kpi_card("bugs", "Open bugs", s.openBugCount, if s.openBugCount > 0 then "warning" else nil),
			kpi_card("overdue", "Overdue", s.overdueCount, if s.overdueCount > 0 then "warning" else nil),
			kpi_card("due-soon", "Due soon", s.dueSoonCount),
			kpi_card("ac", "AC checked", tostring(math.floor(stats.rigor.acceptanceCriteria.percentage + 0.5)) .. "%"),
			kpi_card("dod", "DoD checked", tostring(math.floor(stats.rigor.definitionOfDone.percentage + 0.5)) .. "%"),
		}),
		ui.node("row", { key = "kpis-timings", gap = "sm", wrap = true }, {
			timing_kpi_card("cycle-time", "Cycle time (avg)", stats.timings.cycleTime),
			timing_kpi_card("wip-age", "WIP age (avg)", stats.timings.activeWipAge),
			timing_kpi_card("backlog-age", "Backlog age (avg)", stats.timings.backlogAge),
		}),
	}
	if #stats.trends.weeklySeries > 0 then
		local cols: { Node } = {}
		local max_val = 1
		for _, pt in stats.trends.weeklySeries do
			if pt.created > max_val then max_val = pt.created end
			if pt.completed > max_val then max_val = pt.completed end
		end
		for i, pt in stats.trends.weeklySeries do
			local c_blocks = if pt.created > 0 then math.max(1, math.floor((pt.created / max_val) * 6 + 0.5)) else 0
			local d_blocks = if pt.completed > 0 then math.max(1, math.floor((pt.completed / max_val) * 6 + 0.5)) else 0
			local bar_spans: { any } = {}
			if c_blocks > 0 then
				table.insert(bar_spans, ui.span(string.rep("▄", c_blocks), "accent"))
			end
			if d_blocks > 0 then
				if c_blocks > 0 then table.insert(bar_spans, ui.span(" ", "muted")) end
				table.insert(bar_spans, ui.span(string.rep("▄", d_blocks), "success"))
			end
			if #bar_spans == 0 then
				table.insert(bar_spans, ui.span("·", "muted"))
			end
			table.insert(cols, ui.node("col", { key = "wk-" .. tostring(i), role = "backlog-trend-col", gap = "xs", grow = 1, basis = 0, align = "center" }, {
				ui.node("text", { key = "bar", role = "backlog-trend-bar", spans = bar_spans }),
				ui.node("text", { key = "vals", role = "backlog-form-meta", spans = { ui.span("+" .. tostring(pt.created), "accent mono"), ui.span(" / ", "muted"), ui.span("✓" .. tostring(pt.completed), "mono") } }),
				ui.node("text", { key = "lbl", role = "backlog-form-meta", spans = { ui.span(pt.label, "muted mono") } }),
			}))
		end
		table.insert(body, ui.node("col", { key = "weekly-trends", role = "backlog-milestone-group", gap = "xs" }, {
			ui.node("text", { key = "heading", role = "backlog-form-section-title", spans = { ui.span("Weekly activity (created / completed)", "muted") } }),
			ui.node("row", { key = "weeks", gap = "sm", align = "center" }, cols),
		}))
	end
	local w = stats.waiting
	if w.total > 0 then
		local q_node = stat_link_rows("wait-q", "Open questions (" .. tostring(w.openQuestionsCount) .. ")", w.questions, "open-task", nil)
		local d_node = stat_link_rows("wait-d", "Proposed decisions (" .. tostring(w.proposedDecisionsCount) .. ")", w.decisions, "open-decision", nil)
		local dr_node = stat_link_rows("wait-dr", "Drafts (" .. tostring(w.draftCount) .. ")", w.drafts, "", nil)
		if q_node then table.insert(body, q_node) end
		if d_node then table.insert(body, d_node) end
		if dr_node then table.insert(body, dr_node) end
	end
	local b = stats.bottlenecks
	local u_node = stat_link_rows("b-unblockers", "Top unblockers (" .. tostring(b.unblockers.total) .. ")", b.unblockers.items, "open-task", nil)
	local bl_node = stat_link_rows("b-blocked", "Blocked tasks (" .. tostring(b.blockedTasks.total) .. ")", b.blockedTasks.items, "open-task", nil)
	local ov_node = stat_link_rows("b-overdue", "Overdue tasks (" .. tostring(b.overdueTasks.total) .. ")", b.overdueTasks.items, "open-task", nil)
	local st_node = stat_link_rows("b-stalled", "Stalled WIP (" .. tostring(b.stalledWipTasks.total) .. ")", b.stalledWipTasks.items, "open-task", nil)
	if u_node then table.insert(body, u_node) end
	if bl_node then table.insert(body, bl_node) end
	if ov_node then table.insert(body, ov_node) end
	if st_node then table.insert(body, st_node) end

	-- Breakdowns: statuses and priorities
	local dist_chips: { Node } = {}
	for _, status in stats.distributions.statusOrder do
		local c = stats.distributions.statusCounts[status] or 0
		table.insert(dist_chips, ui.badge(status .. " " .. tostring(c), "neutral"))
	end
	for _, prio in stats.distributions.priorityOrder do
		local c = stats.distributions.priorityCounts[prio] or 0
		table.insert(dist_chips, ui.badge(prio .. " " .. tostring(c), if prio == "high" then "error" elseif prio == "medium" then "warning" else "neutral"))
	end
	if #dist_chips > 0 then
		table.insert(body, ui.node("col", { key = "distributions", role = "backlog-milestone-group", gap = "xs" }, {
			ui.node("text", { key = "heading", role = "backlog-form-section-title", spans = { ui.span("Status & priority breakdown", "muted") } }),
			ui.node("row", { key = "chips", gap = "xs", wrap = true }, dist_chips),
		}))
	end
	local extra_chips: { Node } = {}
	for _, entry in stats.distributions.types do
		if type(entry) == "table" and type(entry.type) == "string" then
			table.insert(extra_chips, ui.badge(entry.type .. " " .. tostring(entry.total or 0), "neutral"))
		end
	end
	for _, entry in stats.distributions.assignees do
		if type(entry) == "table" and type(entry.assignee) == "string" then
			table.insert(extra_chips, ui.badge(entry.assignee .. " " .. tostring(entry.total or 0), "accent"))
		end
	end
	for _, entry in stats.distributions.labels do
		if type(entry) == "table" and type(entry.label) == "string" then
			table.insert(extra_chips, ui.badge("#" .. entry.label .. " " .. tostring(entry.total or 0), "info"))
		end
	end
	if #extra_chips > 0 then
		table.insert(body, ui.node("col", { key = "dist-extra", role = "backlog-milestone-group", gap = "xs" }, {
			ui.node("text", { key = "heading", role = "backlog-form-section-title", spans = { ui.span("Types, assignees & labels", "muted") } }),
			ui.node("row", { key = "chips", gap = "xs", wrap = true }, extra_chips),
		}))
	end
	if stats.delivery and (#stats.delivery.milestones > 0 or #stats.delivery.epics > 0) then
		local dl_rows: { Node } = {
			ui.node("text", { key = "heading", role = "backlog-form-section-title", spans = { ui.span("Delivery", "muted") } }),
		}
		for i, ms in stats.delivery.milestones do
			if i > 8 then break end
			if type(ms) == "table" and type(ms.title) == "string" then
				local pct = if type(ms.progressPercentage) == "number" then math.floor(ms.progressPercentage + 0.5) else 0
				local done_n = if type(ms.done) == "number" then ms.done else 0
				local tot_n = if type(ms.total) == "number" then ms.total else 0
				local prefix = if type(ms.projectName) == "string" and ms.projectName ~= "" then ms.projectName .. " · " else ""
				local tone = if ms.isOverdue == true or ms.atRisk == true then "warning" elseif pct == 100 and tot_n > 0 then "success" else "neutral"
				table.insert(dl_rows, ui.node("row", { key = "ms-" .. tostring(i), role = "backlog-milestone-task", gap = "sm", align = "center", justify = "between" }, {
					ui.node("text", { key = "t", spans = { prefix .. ms.title }, truncate = "tail", grow = 1 }),
					ui.badge(tostring(done_n) .. "/" .. tostring(tot_n) .. " · " .. tostring(pct) .. "%", tone),
				}))
			end
		end
		for i, ep in stats.delivery.epics do
			if i > 6 then break end
			if type(ep) == "table" and type(ep.title) == "string" then
				local pct = if type(ep.progressPercentage) == "number" then math.floor(ep.progressPercentage + 0.5) else 0
				local id_str = if type(ep.id) == "string" then ep.id .. " " else ""
				table.insert(dl_rows, ui.node("row", { key = "ep-" .. tostring(i), role = "backlog-milestone-task", gap = "sm", align = "center", justify = "between" }, {
					ui.node("text", { key = "t", spans = { ui.span(id_str, "mono muted"), ep.title }, truncate = "tail", grow = 1 }),
					ui.badge(tostring(pct) .. "%", if pct == 100 then "success" else "neutral"),
				}))
			end
		end
		if stats.delivery.unassignedMilestoneOpenCount > 0 then
			table.insert(dl_rows, ui.node("row", { key = "ms-none", role = "backlog-milestone-task", gap = "sm", align = "center", justify = "between" }, {
				ui.node("text", { key = "t", spans = { ui.span("No milestone", "muted") }, grow = 1 }),
				ui.badge(tostring(stats.delivery.unassignedMilestoneOpenCount) .. " open", "neutral"),
			}))
		end
		table.insert(body, ui.node("col", { key = "delivery", role = "backlog-milestone-group", gap = "xs" }, dl_rows))
	end
	if stats.records then
		local rdoc = stats.records.documents
		local rdec = stats.records.decisions
		local rec_chips: { Node } = {
			ui.badge("Docs " .. tostring(rdoc.active) .. (if rdoc.archived > 0 then " (" .. tostring(rdoc.archived) .. " archived)" else ""), "info"),
			ui.badge("Decisions " .. tostring(rdec.active) .. (if rdec.archived > 0 then " (" .. tostring(rdec.archived) .. " archived)" else ""), "neutral"),
		}
		for _, st_name in { "proposed", "accepted", "rejected", "superseded" } do
			local c = rdec.byStatus[st_name]
			if type(c) == "number" and c > 0 then
				table.insert(rec_chips, ui.badge(st_name .. " " .. tostring(c), decision_tone(st_name)))
			end
		end
		table.insert(body, ui.node("col", { key = "records", role = "backlog-milestone-group", gap = "xs" }, {
			ui.node("text", { key = "heading", role = "backlog-form-section-title", spans = { ui.span("Records", "muted") } }),
			ui.node("row", { key = "chips", gap = "xs", wrap = true }, rec_chips),
		}))
	end
	return ui.node("col", { role = "backlog-board", grow = 1, min = { h = 0 } }, {
		window_bar,
		ui.node("scroll", { key = "overview-scroll", role = "backlog-milestones", grow = 1, basis = 0, min = { h = 0 }, gap = "sm" }, body),
	})
end

local function search_view(state: any, deps: views.Deps): Node
	local filter_chips = ui.node("row", { key = "type-filter", role = "backlog-list-scope", gap = "xs", align = "center" }, {
		ui.button("All", { key = "gs-all", size = "sm", variant = if state.global_search_type == "" then "default" else "quiet", actions = { click = "gs-type-all" } }),
		ui.button("Tasks", { key = "gs-task", size = "sm", variant = if state.global_search_type == "task" then "default" else "quiet", actions = { click = "gs-type-task" } }),
		ui.button("Docs", { key = "gs-doc", size = "sm", variant = if state.global_search_type == "document" then "default" else "quiet", actions = { click = "gs-type-document" } }),
		ui.button("Decisions", { key = "gs-dec", size = "sm", variant = if state.global_search_type == "decision" then "default" else "quiet", actions = { click = "gs-type-decision" } }),
	})
	local search_bar = ui.node("row", { key = "global-search-bar", role = "backlog-filter-bar", gap = "md", wrap = true, align = "center", justify = "between" }, {
		filter_chips,
		ui.node("row", { key = "right", role = "backlog-filter-right", gap = "sm", align = "center", grow = 1, min = { w = "24ch" } }, {
			ui.node("row", { key = "search-wrap", role = "backlog-search-wrap", grow = 1, basis = 0, min = { w = "18ch" } }, {
				ui.node("input", {
					key = "global-search",
					text = state.global_search_draft.text,
					cursor = state.global_search_draft.cursor,
					anchor = state.global_search_draft.anchor,
					icon = "search",
					placeholder = "Search tasks, docs, and decisions…",
					aria = "Global search",
					keys = { "/" },
					clear = true,
					grow = 1,
					basis = 0,
				}),
			}),
		}),
	})
	local body: { Node } = {}
	local q = data.trim(state.global_search_draft.text)
	if state.global_search_error then
		table.insert(body, ui.text(ui.span(state.global_search_error, "warning")))
	elseif state.global_search_loading then
		table.insert(body, ui.text(ui.span("Searching…", "muted")))
	elseif q == "" then
		table.insert(body, ui.node("text", {
			key = "hint", role = "backlog-milestone-empty",
			spans = { ui.span("Type to search across tasks, docs, and decisions.", "muted") },
		}))
	else
		local results: { data.SearchResult } = state.global_search_results or {}
		if #results == 0 then
			table.insert(body, ui.node("text", {
				key = "empty", role = "backlog-milestone-empty",
				spans = { ui.span("No matches for \"" .. q .. "\".", "muted") },
			}))
		else
			for i, item in results do
				local d = item.data
				local act = if item.type == "task" then "open-task=" .. d.id
					elseif item.type == "document" then "open-doc=" .. d.id
					else "open-decision=" .. d.id
				local type_label = if item.type == "task" then "task" elseif item.type == "document" then "doc" else "decision"
				local left: { Node } = {
					ui.badge(type_label, if item.type == "task" then "accent" elseif item.type == "document" then "info" else "neutral"),
					ui.node("text", { key = "id", role = "backlog-milestone-task-id", spans = { ui.span(d.id, "mono muted") } }),
					ui.node("text", { key = "title", role = "backlog-section-title", spans = { ui.span(d.title, "strong") }, actions = { click = act } }),
				}
				if type(d.status) == "string" then
					table.insert(left, ui.badge(d.status, decision_tone(d.status)))
				end
				table.insert(body, ui.node("row", { key = "res-" .. tostring(i) .. "-" .. d.id, role = "backlog-milestone-group", gap = "sm", align = "center", justify = "between" }, {
					ui.node("row", { key = "left", gap = "sm", align = "center", wrap = true }, left),
					ui.button("Open", { key = "open", size = "sm", variant = "quiet", actions = { click = act } }),
				}))
			end
		end
	end
	return ui.node("col", { role = "backlog-board", grow = 1, min = { h = 0 } }, {
		search_bar,
		ui.node("scroll", { key = "search-scroll", role = "backlog-milestones", grow = 1, basis = 0, min = { h = 0 }, gap = "sm" }, body),
	})
end

local function section_detail_view(state: any, deps: views.Deps, detail: SectionDetail): Node
	local editable = deps.can_write(state)
	local controls: { Node } = {}
	local pending = writes.pending(state.root, (if detail.section == "docs" then "doc:" else "decision:") .. detail.id)
	if detail.section == "docs" and detail.doc then
		if detail.doc.archived then
			table.insert(controls, ui.button("Restore", {
				key = "restore-section-doc", icon = "undo", variant = "default", busy = pending,
				actions = { click = "restore-doc=" .. detail.id }, disabled = not editable or pending,
			}))
			table.insert(controls, ui.button("Delete", {
				key = "delete-section-doc", icon = "trash", role = "backlog-danger-button", variant = "default", busy = pending,
				actions = { click = "prompt-detail-record-delete" }, disabled = not editable or pending,
			}))
		else
			table.insert(controls, ui.button("Edit", {
				key = "edit-section-doc", icon = "pencil", variant = "primary", keys = { "e" },
				actions = { click = "edit-doc=" .. detail.id }, disabled = not editable or pending,
			}))
			table.insert(controls, ui.button("Archive", {
				key = "archive-section-doc", icon = "box", variant = "default", busy = pending,
				actions = { click = "prompt-detail-record-archive" }, disabled = not editable or pending,
			}))
		end
	elseif detail.section == "decisions" and detail.decision then
		if detail.decision.archived then
			table.insert(controls, ui.button("Restore", {
				key = "restore-section-dec", icon = "undo", variant = "default", busy = pending,
				actions = { click = "restore-decision=" .. detail.id }, disabled = not editable or pending,
			}))
			table.insert(controls, ui.button("Delete", {
				key = "delete-section-dec", icon = "trash", role = "backlog-danger-button", variant = "default", busy = pending,
				actions = { click = "prompt-detail-record-delete" }, disabled = not editable or pending,
			}))
		else
			table.insert(controls, ui.button("Edit", {
				key = "edit-section-dec", icon = "pencil", variant = "primary", keys = { "e" },
				actions = { click = "edit-decision=" .. detail.id }, disabled = not editable or pending,
			}))
			table.insert(controls, ui.button("Archive", {
				key = "archive-section-dec", icon = "box", variant = "default", busy = pending,
				actions = { click = "prompt-detail-record-archive" }, disabled = not editable or pending,
			}))
		end
	end
	table.insert(controls, ui.button("Back", {
		key = "close-section-detail", variant = "default", keys = { "escape" },
		actions = { click = "close-section-detail" },
	}))
	local breadcrumb = (state.name or "Backlog") .. "  ›  " .. (if detail.section == "docs" then "Docs" else "Decisions") .. "  ›  "
	local meta: { Node } = {
		ui.node("text", { role = "backlog-detail-id", spans = { ui.span(breadcrumb, "muted"), ui.span(detail.id, "mono") } }),
	}
	if detail.decision and detail.decision.archived then
		table.insert(meta, ui.badge("Archived", "neutral"))
	elseif detail.doc and detail.doc.archived then
		table.insert(meta, ui.badge("Archived", "neutral"))
	end
	local rows: { Node } = {
		ui.node("row", { key = "header", role = "backlog-detail-header", gap = "sm", justify = "between", align = "center" }, {
			ui.node("row", { key = "meta", gap = "sm", align = "center" }, meta),
			ui.node("row", { key = "controls", gap = "sm", align = "center" }, controls),
		}),
	}
	local confirm: RecordConfirm? = state.record_confirm
	if confirm and confirm.section == detail.section and confirm.id == detail.id then
		table.insert(rows, confirm_banner(state, confirm, editable, pending))
	end
	if state.section_error then
		table.insert(rows, ui.node("row", { key = "section-error", role = "backlog-form-error-banner", gap = "sm", align = "center", justify = "between" }, {
			ui.node("text", { key = "msg", role = "backlog-form-error-text", spans = { ui.span(state.section_error, "warning") }, grow = 1 }),
			ui.button("Dismiss", { key = "dismiss", size = "sm", variant = "quiet", actions = { click = "dismiss-section-error" } }),
		}))
	end
	if detail.error then
		table.insert(rows, ui.text(ui.span(detail.error, "warning")))
	elseif detail.loading then
		table.insert(rows, ui.text(ui.span("Loading…", "muted")))
	elseif detail.doc then
		local doc = detail.doc
		local created_str = format_meta_date(doc.createdAt, false)
		local updated_str = format_meta_date(doc.updatedAt, false)
		local left_col: { Node } = {
			ui.node("text", { key = "title", role = "backlog-detail-title", spans = { ui.span(detail.title, "strong") } }),
			ui.node("text", {
				key = "submeta", role = "backlog-form-meta",
				spans = { ui.span(doc.id .. (if created_str then "  " .. created_str else ""), "mono muted") },
			}),
			ui.node("col", { key = "content", role = "backlog-detail-section", gap = "xs" }, {
				markdown.render(doc.content, "doc-md"),
			}),
		}
		local refs = referenced_by_section(doc.referencedBy, nil, nil)
		if refs then table.insert(left_col, refs) end
		local labels_node: Node
		if doc.labels and #doc.labels > 0 then
			local chips: { Node } = {}
			for _, label in doc.labels do table.insert(chips, label_badge(label)) end
			labels_node = ui.node("row", { key = "lbls", gap = "xs", wrap = true }, chips)
		else
			labels_node = ui.node("text", { key = "v", spans = { ui.span("None", "muted") } })
		end
		local prop_rows: { Node } = {
			ui.node("text", { key = "prop-title", role = "backlog-form-section-title", spans = { ui.span("Properties", "muted") } }),
			ui.node("row", { key = "p-path", gap = "md", align = "center" }, {
				ui.node("text", { key = "k", role = "backlog-prop-label", spans = { ui.span("Path", "muted") } }),
				ui.node("text", { key = "v", spans = { ui.span(doc.path or "—", "mono muted") }, truncate = "middle", grow = 1 }),
			}),
			ui.node("row", { key = "p-labels", gap = "md", align = "center" }, {
				ui.node("text", { key = "k", role = "backlog-prop-label", spans = { ui.span("Labels", "muted") } }),
				labels_node,
			}),
			ui.node("row", { key = "p-created", gap = "md", align = "center" }, {
				ui.node("text", { key = "k", role = "backlog-prop-label", spans = { ui.span("Created", "muted") } }),
				ui.node("text", { key = "v", spans = { ui.span(created_str or "—", "mono") } }),
			}),
			ui.node("row", { key = "p-updated", gap = "md", align = "center" }, {
				ui.node("text", { key = "k", role = "backlog-prop-label", spans = { ui.span("Updated", "muted") } }),
				ui.node("text", { key = "v", spans = { ui.span(updated_str or "Never", "muted") } }),
			}),
		}
		table.insert(rows, ui.node("scroll", { key = "doc-body", role = "backlog-detail-content", grow = 1, basis = 0, min = { h = 0 }, gap = "md" }, {
			ui.node("row", { key = "doc-split", role = "backlog-dec-split", gap = "lg", align = "start", wrap = true }, {
				ui.node("col", { key = "doc-left", role = "backlog-dec-left", gap = "md", grow = 1, basis = 0, min = { w = "36ch" } }, left_col),
				ui.node("col", { key = "doc-right", role = "backlog-dec-right", gap = "md" }, {
					ui.node("col", { key = "props-card", role = "backlog-props-card", gap = "sm" }, prop_rows),
				}),
			}),
		}))
	elseif detail.decision then
		local dec = detail.decision
		local content = dec.content
		local sections = {
			{ key = "context", title = "Context", text = records.extract_section(content, "CONTEXT") },
			{ key = "decision", title = "Decision", text = records.extract_section(content, "DECISION") },
			{ key = "consequences", title = "Consequences", text = records.extract_section(content, "CONSEQUENCES") },
			{ key = "alternatives", title = "Alternatives", text = records.extract_section(content, "ALTERNATIVES") },
		}
		local date_str = format_meta_date(dec.date, false)
		local updated_str = format_meta_date(dec.updatedAt, false)
		local left_col: { Node } = {
			ui.node("text", { key = "title", role = "backlog-detail-title", spans = { ui.span(detail.title, "strong") } }),
			ui.node("text", {
				key = "submeta", role = "backlog-form-meta",
				spans = { ui.span(dec.id .. (if date_str then "  " .. date_str else ""), "mono muted") },
			}),
		}
		for _, sec in sections do
			table.insert(left_col, ui.node("col", { key = sec.key, role = "backlog-detail-section", gap = "xs" }, {
				ui.node("text", { key = "heading", role = "backlog-section-heading", spans = { ui.span(sec.title, "strong") } }),
				if sec.text ~= "" then markdown.render(sec.text, "dec-" .. sec.key) else ui.text(ui.span("Not recorded", "muted")),
			}))
		end
		local refs = referenced_by_section(dec.referencedBy, dec.lineage, dec.supersededBy)
		if refs then table.insert(left_col, refs) end

		local prop_rows: { Node } = {
			ui.node("text", { key = "prop-title", role = "backlog-form-section-title", spans = { ui.span("Properties", "muted") } }),
			ui.node("row", { key = "p-status", gap = "md", align = "center" }, {
				ui.node("text", { key = "k", role = "backlog-prop-label", spans = { ui.span("Status", "muted") } }),
				ui.badge(dec.status, decision_tone(dec.status)),
			}),
			ui.node("row", { key = "p-date", gap = "md", align = "center" }, {
				ui.node("text", { key = "k", role = "backlog-prop-label", spans = { ui.span("Date", "muted") } }),
				ui.node("text", { key = "v", spans = { ui.span(date_str or "—", "mono") } }),
			}),
			ui.node("row", { key = "p-updated", gap = "md", align = "center" }, {
				ui.node("text", { key = "k", role = "backlog-prop-label", spans = { ui.span("Updated", "muted") } }),
				ui.node("text", { key = "v", spans = { ui.span(updated_str or "Never", "muted") } }),
			}),
			ui.node("row", { key = "p-sup", gap = "md", align = "center" }, {
				ui.node("text", { key = "k", role = "backlog-prop-label", spans = { ui.span("Superseded by", "muted") } }),
				if dec.supersededBy and dec.supersededBy ~= ""
					then ui.button(dec.supersededBy, { key = "sup-link", size = "sm", variant = "quiet", role = "backlog-dep-chip", actions = { click = "open-decision=" .. dec.supersededBy } })
					else ui.node("text", { key = "v", spans = { ui.span("None", "muted") } }),
			}),
		}
		if not dec.archived and string.lower(dec.status) ~= "superseded" then
			local action_btns: { Node } = {}
			if string.lower(dec.status) == "proposed" then
				table.insert(action_btns, ui.button("Accept", {
					key = "accept-detail", icon = "check", size = "sm", variant = "default", busy = pending,
					actions = { click = "prompt-detail-decision-accept" }, disabled = not editable or pending,
				}))
				table.insert(action_btns, ui.button("Reject", {
					key = "reject-detail", icon = "x", size = "sm", variant = "quiet", busy = pending,
					actions = { click = "prompt-detail-decision-reject" }, disabled = not editable or pending,
				}))
			end
			table.insert(action_btns, ui.button("Supersede", {
				key = "supersede-detail", icon = "git-branch", size = "sm", variant = "default", busy = pending,
				actions = { click = "open-supersede" }, disabled = not editable or pending,
			}))
			table.insert(prop_rows, ui.node("row", { key = "p-actions", gap = "xs", wrap = true }, action_btns))
		end
		if detail.supersede_open and not dec.archived and string.lower(dec.status) ~= "superseded" then
			local sd_draft = detail.supersede_draft or { text = "", cursor = 0 }
			local sup_items: { Node } = {
				ui.node("text", { key = "sh", role = "backlog-form-section-title", spans = { ui.span("Supersede " .. dec.id, "muted") } }),
			}
			if detail.supersede_error then
				table.insert(sup_items, ui.text(ui.span(detail.supersede_error, "warning")))
			end
			table.insert(sup_items, ui.node("row", { key = "new-sup-row", gap = "xs", align = "center" }, {
				ui.node("input", {
					key = "supersede-title-input",
					text = sd_draft.text, cursor = sd_draft.cursor, anchor = sd_draft.anchor,
					placeholder = "New replacement decision title…",
					aria = "New replacement decision title",
					disabled = not editable or pending,
					grow = 1,
					basis = 0,
				}),
				ui.button("Create & supersede", {
					key = "submit-supersede-new", size = "sm", variant = "primary", busy = pending,
					actions = { click = "submit-supersede-new" },
					disabled = not editable or pending,
				}),
			}))
			local existing_chips: { Node } = {}
			for _, other in state.decisions or {} do
				if other.id ~= dec.id and not other.archived and string.lower(other.status) ~= "superseded" then
					local full_label = other.id .. " · " .. other.title
					table.insert(existing_chips, ui.button(full_label, {
						key = "sup-with-" .. other.id, size = "sm", variant = "default",
						role = "backlog-supersede-chip",
						title = full_label,
						actions = { click = "supersede-with=" .. other.id },
						disabled = not editable or pending,
					}))
				end
			end
			if #existing_chips > 0 then
				table.insert(sup_items, ui.node("text", { key = "ex-lbl", role = "backlog-form-meta", spans = { ui.span("Or supersede with existing:", "muted") } }))
				table.insert(sup_items, ui.node("row", { key = "ex-chips", role = "backlog-supersede-chips", gap = "xs", wrap = true }, existing_chips))
			end
			table.insert(sup_items, ui.node("row", { key = "sup-cancel-row", gap = "xs" }, {
				ui.button("Cancel", {
					key = "cancel-supersede", size = "sm", variant = "quiet",
					actions = { click = "cancel-supersede" },
				}),
			}))
			table.insert(rows, ui.node("col", { key = "supersede-panel", role = "backlog-detail-confirm", gap = "xs" }, sup_items))
		end
		local right_col: { Node } = {
			ui.node("col", { key = "toc", gap = "xs" }, {
				ui.node("text", { key = "toc-h", role = "backlog-form-section-title", spans = { ui.span("On this page", "muted") } }),
				ui.node("text", { key = "t1", spans = { ui.span("Context", "muted") } }),
				ui.node("text", { key = "t2", spans = { ui.span("Decision", "muted") } }),
				ui.node("text", { key = "t3", spans = { ui.span("Consequences", "muted") } }),
				ui.node("text", { key = "t4", spans = { ui.span("Alternatives", "muted") } }),
			}),
			ui.node("col", { key = "props-card", role = "backlog-props-card", gap = "sm" }, prop_rows),
		}
		table.insert(rows, ui.node("scroll", { key = "dec-body", role = "backlog-detail-content", grow = 1, basis = 0, min = { h = 0 }, gap = "md" }, {
			ui.node("row", { key = "dec-split", role = "backlog-dec-split", gap = "lg", align = "start", wrap = true }, {
				ui.node("col", { key = "dec-left", role = "backlog-dec-left", gap = "md", grow = 1, basis = 0, min = { w = "36ch" } }, left_col),
				ui.node("col", { key = "dec-right", role = "backlog-dec-right", gap = "md" }, right_col),
			}),
		}))
	end
	return ui.node("col", { role = "backlog-detail-page", gap = "md", grow = 1, min = { h = 0 } }, rows)
end

local function draft_form_view(state: any, deps: views.Deps, form: DraftForm): Node
	local rows: { Node } = {
		ui.node("row", { key = "header", role = "backlog-form-header", gap = "md", wrap = true, align = "center", justify = "between" }, {
			ui.node("text", { key = "heading", role = "backlog-form-heading", spans = { ui.span("New draft", "strong") } }),
			ui.node("row", { key = "controls", gap = "sm", wrap = true, align = "center" }, {
				ui.button("Create draft", {
					key = "submit-draft", icon = "check", variant = "primary", keys = { "cmd", "enter" },
					actions = { click = "submit-draft-form" }, busy = form.saving,
					disabled = not deps.can_write(state) or form.saving,
				}),
				ui.button("Cancel", {
					key = "cancel-draft", icon = "x", variant = "default", keys = { "escape" },
					actions = { click = "cancel-draft-form" }, disabled = form.saving,
				}),
			}),
		}),
	}
	if form.error then
		table.insert(rows, ui.node("row", { key = "err", role = "backlog-form-error-banner", gap = "sm", align = "center", justify = "between" }, {
			ui.node("text", { key = "msg", role = "backlog-form-error-text", spans = { ui.span(form.error, "warning") }, grow = 1 }),
			ui.button("Dismiss", { key = "dismiss", size = "sm", variant = "quiet", actions = { click = "dismiss-draft-form-error" } }),
		}))
	end
	table.insert(rows, ui.node("scroll", { key = "draft-form-fields", role = "backlog-form-fields", grow = 1, basis = 0, min = { h = 0 }, gap = "md" }, {
		ui.node("col", { key = "field-title", role = "backlog-form-section", gap = "xs" }, {
			ui.node("text", { key = "label", role = "backlog-form-section-title", spans = { ui.span("Title", "muted") } }),
			ui.node("input", { key = "title", text = form.title.text, cursor = form.title.cursor, anchor = form.title.anchor, placeholder = "Draft title", aria = "Draft title", disabled = form.saving }),
		}),
		ui.node("col", { key = "field-description", role = "backlog-form-section", gap = "xs" }, {
			ui.node("text", { key = "label", role = "backlog-form-section-title", spans = { ui.span("Description", "muted") } }),
			ui.node("editor", { key = "description", text = form.description.text, cursor = form.description.cursor, anchor = form.description.anchor, placeholder = "Outline the idea", aria = "Draft description", disabled = form.saving }),
		}),
		ui.node("col", { key = "field-labels", role = "backlog-form-section", gap = "xs" }, {
			ui.node("text", { key = "label", role = "backlog-form-section-title", spans = { ui.span("Labels", "muted") } }),
			ui.node("input", { key = "labels", text = form.labels.text, cursor = form.labels.cursor, anchor = form.labels.anchor, placeholder = "Comma-separated labels", aria = "Draft labels", disabled = form.saving }),
		}),
		ui.node("col", { key = "field-assignees", role = "backlog-form-section", gap = "xs" }, {
			ui.node("text", { key = "label", role = "backlog-form-section-title", spans = { ui.span("Assignees", "muted") } }),
			ui.node("input", { key = "assignees", text = form.assignees.text, cursor = form.assignees.cursor, anchor = form.assignees.anchor, placeholder = "@name, @name", aria = "Draft assignees", disabled = form.saving }),
		}),
	}))
	return ui.node("col", { role = "backlog-task-form", gap = "md" }, rows)
end

local function doc_form_view(state: any, deps: views.Deps, form: DocForm): Node
	local heading = if form.mode == "create" then "New document" else "Edit " .. (form.id or "document")
	local primary = if form.mode == "create" then "Create doc" else "Save changes"
	local rows: { Node } = {
		ui.node("row", { key = "header", role = "backlog-form-header", gap = "md", wrap = true, align = "center", justify = "between" }, {
			ui.node("text", { key = "heading", role = "backlog-form-heading", spans = { ui.span(heading, "strong") } }),
			ui.node("row", { key = "controls", gap = "sm", wrap = true, align = "center" }, {
				ui.button(primary, {
					key = "submit-doc", icon = "check", variant = "primary", keys = { "cmd", "enter" },
					actions = { click = "submit-doc-form" }, busy = form.saving,
					disabled = not deps.can_write(state) or form.saving,
				}),
				ui.button("Cancel", {
					key = "cancel-doc", icon = "x", variant = "default", keys = { "escape" },
					actions = { click = "cancel-doc-form" }, disabled = form.saving,
				}),
			}),
		}),
	}
	if form.error then
		table.insert(rows, ui.node("row", { key = "err", role = "backlog-form-error-banner", gap = "sm", align = "center", justify = "between" }, {
			ui.node("text", { key = "msg", role = "backlog-form-error-text", spans = { ui.span(form.error, "warning") }, grow = 1 }),
			ui.button("Dismiss", { key = "dismiss", size = "sm", variant = "quiet", actions = { click = "dismiss-doc-form-error" } }),
		}))
	end
	local fields: { Node } = {
		ui.node("col", { key = "field-title", role = "backlog-form-section", gap = "xs" }, {
			ui.node("text", { key = "label", role = "backlog-form-section-title", spans = { ui.span("Title", "muted") } }),
			ui.node("input", { key = "title", text = form.title.text, cursor = form.title.cursor, anchor = form.title.anchor, placeholder = "Document title", aria = "Document title", disabled = form.saving }),
		}),
	}
	if form.mode == "create" then
		table.insert(fields, ui.node("col", { key = "field-path", role = "backlog-form-section", gap = "xs" }, {
			ui.node("text", { key = "label", role = "backlog-form-section-title", spans = { ui.span("Subfolder (optional)", "muted") } }),
			ui.node("input", { key = "path", text = form.path.text, cursor = form.path.cursor, anchor = form.path.anchor, placeholder = "e.g. guides", aria = "Document subfolder", disabled = form.saving }),
		}))
	end
	table.insert(fields, ui.node("col", { key = "field-labels", role = "backlog-form-section", gap = "xs" }, {
		ui.node("text", { key = "label", role = "backlog-form-section-title", spans = { ui.span("Labels", "muted") } }),
		ui.node("input", { key = "labels", text = form.labels.text, cursor = form.labels.cursor, anchor = form.labels.anchor, placeholder = "Comma-separated labels", aria = "Document labels", disabled = form.saving }),
	}))
	table.insert(fields, ui.node("col", { key = "field-content", role = "backlog-form-section", gap = "xs" }, {
		ui.node("text", { key = "label", role = "backlog-form-section-title", spans = { ui.span("Content (Markdown)", "muted") } }),
		ui.node("editor", { key = "content", text = form.content.text, cursor = form.content.cursor, anchor = form.content.anchor, placeholder = "Write Markdown documentation…", aria = "Document content", disabled = form.saving }),
	}))
	table.insert(rows, ui.node("scroll", { key = "doc-form-fields", role = "backlog-form-fields", grow = 1, basis = 0, min = { h = 0 }, gap = "md" }, fields))
	return ui.node("col", { role = "backlog-task-form", gap = "md" }, rows)
end

local function decision_form_view(state: any, deps: views.Deps, form: DecisionForm): Node
	local heading = if form.mode == "create" then "New decision" else "Edit " .. (form.id or "decision")
	local primary = if form.mode == "create" then "Create decision" else "Save changes"
	local rows: { Node } = {
		ui.node("row", { key = "header", role = "backlog-form-header", gap = "md", wrap = true, align = "center", justify = "between" }, {
			ui.node("text", { key = "heading", role = "backlog-form-heading", spans = { ui.span(heading, "strong") } }),
			ui.node("row", { key = "controls", gap = "sm", wrap = true, align = "center" }, {
				ui.button(primary, {
					key = "submit-decision", icon = "check", variant = "primary", keys = { "cmd", "enter" },
					actions = { click = "submit-decision-form" }, busy = form.saving,
					disabled = not deps.can_write(state) or form.saving,
				}),
				ui.button("Cancel", {
					key = "cancel-decision", icon = "x", variant = "default", keys = { "escape" },
					actions = { click = "cancel-decision-form" }, disabled = form.saving,
				}),
			}),
		}),
	}
	if form.error then
		table.insert(rows, ui.node("row", { key = "err", role = "backlog-form-error-banner", gap = "sm", align = "center", justify = "between" }, {
			ui.node("text", { key = "msg", role = "backlog-form-error-text", spans = { ui.span(form.error, "warning") }, grow = 1 }),
			ui.button("Dismiss", { key = "dismiss", size = "sm", variant = "quiet", actions = { click = "dismiss-decision-form-error" } }),
		}))
	end
	table.insert(rows, ui.node("scroll", { key = "decision-form-fields", role = "backlog-form-fields", grow = 1, basis = 0, min = { h = 0 }, gap = "md" }, {
		ui.node("col", { key = "field-title", role = "backlog-form-section", gap = "xs" }, {
			ui.node("text", { key = "label", role = "backlog-form-section-title", spans = { ui.span("Title", "muted") } }),
			ui.node("input", { key = "title", text = form.title.text, cursor = form.title.cursor, anchor = form.title.anchor, placeholder = "Decision title", aria = "Decision title", disabled = form.saving }),
		}),
		ui.node("col", { key = "field-context", role = "backlog-form-section", gap = "xs" }, {
			ui.node("text", { key = "label", role = "backlog-form-section-title", spans = { ui.span("Context", "muted") } }),
			ui.node("editor", { key = "context", text = form.context.text, cursor = form.context.cursor, anchor = form.context.anchor, placeholder = "Why is this decision needed?", aria = "Decision context", disabled = form.saving }),
		}),
		ui.node("col", { key = "field-decision", role = "backlog-form-section", gap = "xs" }, {
			ui.node("text", { key = "label", role = "backlog-form-section-title", spans = { ui.span("Decision", "muted") } }),
			ui.node("editor", { key = "decision", text = form.decision.text, cursor = form.decision.cursor, anchor = form.decision.anchor, placeholder = "What was decided?", aria = "Decision", disabled = form.saving }),
		}),
		ui.node("col", { key = "field-consequences", role = "backlog-form-section", gap = "xs" }, {
			ui.node("text", { key = "label", role = "backlog-form-section-title", spans = { ui.span("Consequences", "muted") } }),
			ui.node("editor", { key = "consequences", text = form.consequences.text, cursor = form.consequences.cursor, anchor = form.consequences.anchor, placeholder = "Tradeoffs and impacts", aria = "Decision consequences", disabled = form.saving }),
		}),
		ui.node("col", { key = "field-alternatives", role = "backlog-form-section", gap = "xs" }, {
			ui.node("text", { key = "label", role = "backlog-form-section-title", spans = { ui.span("Alternatives", "muted") } }),
			ui.node("editor", { key = "alternatives", text = form.alternatives.text, cursor = form.alternatives.cursor, anchor = form.alternatives.anchor, placeholder = "Options considered", aria = "Decision alternatives", disabled = form.saving }),
		}),
	}))
	return ui.node("col", { role = "backlog-task-form", gap = "md" }, rows)
end

local function settings_view(state: any, deps: views.Deps): Node
	local editable = deps.can_write(state)
	local body: { Node } = {}

	-- Health Check (backlog doctor)
	local doctor_items: { Node } = {
		ui.node("row", { key = "dh", gap = "sm", align = "center", justify = "between", wrap = true }, {
			ui.node("text", { key = "t", role = "backlog-form-section-title", spans = { ui.span("Project health (backlog doctor)", "muted") } }),
			ui.node("row", { key = "actions", gap = "xs", align = "center" }, {
				ui.button("Run health check", {
					key = "run-doctor", icon = "refresh", size = "sm", variant = "default",
					busy = state.doctor_loading == true,
					actions = { click = "run-doctor" },
					disabled = state.doctor_loading == true,
				}),
				if state.doctor_ok == false and editable then
					ui.button("Fix duplicate IDs", {
						key = "prompt-doctor-fix", icon = "check", size = "sm", variant = "primary",
						actions = { click = "prompt-doctor-fix" },
						disabled = state.doctor_loading == true,
					})
				else nil,
			}),
		}),
	}
	if state.doctor_fix_confirm then
		table.insert(doctor_items, ui.node("row", { key = "dfix", role = "backlog-detail-confirm", gap = "sm", align = "center", justify = "between", wrap = true }, {
			ui.text("Run backlog doctor --fix --yes to repair duplicate IDs?"),
			ui.node("row", { key = "btns", gap = "xs" }, {
				ui.button("Confirm fix", { key = "confirm-doctor-fix", size = "sm", variant = "primary", actions = { click = "confirm-doctor-fix" }, disabled = not editable }),
				ui.button("Cancel", { key = "cancel-doctor-fix", size = "sm", variant = "default", actions = { click = "cancel-doctor-fix" } }),
			}),
		}))
	end
	if state.doctor_loading then
		table.insert(doctor_items, ui.text(ui.span("Running doctor…", "muted")))
	elseif state.doctor_output then
		table.insert(doctor_items, ui.node("text", {
			key = "doctor-out",
			spans = { ui.span(state.doctor_output, if state.doctor_ok then "accent mono" else "warning mono") },
		}))
	else
		table.insert(doctor_items, ui.text(ui.span("Checks for duplicate IDs, self-referential dependencies, and dependency cycles.", "muted")))
	end
	table.insert(body, ui.node("col", { key = "doctor-card", role = "backlog-milestone-group", gap = "sm" }, doctor_items))

	-- Multi-repo Workspace projects (if configured)
	local ws: { data.WorkspaceProject } = state.workspace_projects or {}
	if #ws > 0 then
		local ws_rows: { Node } = {
			ui.node("text", { key = "h", role = "backlog-form-section-title", spans = { ui.span("Workspace projects", "muted") } }),
		}
		local cur_root = if type(state.root) == "string" then state.root else nil
		for i, proj in ws do
			local p_path = if type(proj.path) == "string" then proj.path else ""
			local is_current = cur_root ~= nil and p_path ~= "" and paths.same_path(p_path, cur_root)
			local can_switch = p_path ~= "" and not is_current and paths.is_absolute(p_path)
			local n_tasks = proj.taskCount or 0
			local right_children: { Node } = {
				ui.badge(tostring(n_tasks) .. (if n_tasks == 1 then " task" else " tasks"), "neutral"),
			}
			if is_current then
				table.insert(right_children, ui.badge("Active", "accent"))
			elseif can_switch then
				table.insert(right_children, ui.button("Switch", {
					key = "ws-switch-" .. tostring(i), size = "sm", variant = "default",
					actions = { click = "switch-project=" .. (proj.path :: string) },
				}))
			end
			table.insert(ws_rows, ui.node("row", {
				key = "ws-" .. proj.key,
				role = if is_current then "backlog-table-item-active" else "backlog-table-item",
				gap = "sm", align = "center", justify = "between",
			}, {
				ui.node("row", { key = "left", gap = "sm", align = "center", wrap = true }, {
					ui.node("text", { key = "k", spans = { ui.span(proj.name or proj.key, "strong") } }),
					if proj.name and proj.name ~= proj.key then ui.node("text", { key = "id", spans = { ui.span(proj.key, "mono muted") } }) else nil,
					ui.node("text", { key = "p", spans = { ui.span(proj.path or "", "muted mono") }, truncate = "middle" }),
				}),
				ui.node("row", { key = "right", gap = "xs", align = "center" }, right_children),
			}))
		end
		table.insert(body, ui.node("col", { key = "workspace-card", role = "backlog-milestone-group", gap = "xs" }, ws_rows))
	end

	-- Editable Config table
	local cfg: { data.ConfigEntry } = state.config_entries or {}
	local cfg_saving = state.config_saving == true
	local cfg_rows: { Node } = {
		ui.node("text", { key = "h", role = "backlog-form-section-title", spans = { ui.span("Project configuration (backlog config list)", "muted") } }),
	}
	if state.config_save_error then
		table.insert(cfg_rows, ui.text(ui.span(state.config_save_error, "warning")))
	end
	if state.config_confirm then
		local cc = state.config_confirm
		local display_val = if cc.value ~= "" then cc.value else "(empty)"
		table.insert(cfg_rows, ui.node("row", { key = "cfg-confirm", role = "backlog-detail-confirm", gap = "sm", align = "center", justify = "between", wrap = true }, {
			ui.text("Set " .. cc.key .. " to \"" .. display_val .. "\"?"),
			ui.node("row", { key = "btns", gap = "xs" }, {
				ui.button("Confirm", {
					key = "confirm-config-set", size = "sm", variant = "primary", busy = cfg_saving,
					actions = { click = "confirm-config-set" }, disabled = not editable or cfg_saving,
				}),
				ui.button("Cancel", {
					key = "cancel-config-set", size = "sm", variant = "default",
					actions = { click = "cancel-config-set" }, disabled = cfg_saving,
				}),
			}),
		}))
	end
	if state.config_error then
		table.insert(cfg_rows, ui.text(ui.span(state.config_error, "warning")))
	elseif state.config_loading and #cfg == 0 then
		table.insert(cfg_rows, ui.text(ui.span("Loading configuration…", "muted")))
	elseif #cfg == 0 then
		table.insert(cfg_rows, ui.text(ui.span("No configuration entries loaded.", "muted")))
	else
		for i, entry in cfg do
			local spec = data.config_spec(entry.key)
			local is_editing = state.config_draft ~= nil and state.config_draft.key == entry.key
			local right_node: Node
			if not spec then
				right_node = ui.node("row", { key = "v", gap = "sm", align = "center", grow = 1 }, {
					ui.node("text", { key = "val", spans = { ui.span(if entry.value ~= "" then entry.value else "(empty)", "mono muted") }, grow = 1 }),
					ui.badge("read-only", "neutral"),
				})
			elseif is_editing then
				local d = state.config_draft.draft
				right_node = ui.node("row", { key = "edit", gap = "xs", align = "center", grow = 1 }, {
					ui.node("input", {
						key = "config-edit-input",
						text = d.text, cursor = d.cursor, anchor = d.anchor,
						placeholder = entry.key, aria = "Value for " .. entry.key,
						disabled = not editable or cfg_saving,
						grow = 1, basis = 0,
					}),
					ui.button("Apply", {
						key = "submit-config-edit", size = "sm", variant = "primary",
						actions = { click = "submit-config-edit" }, disabled = not editable or cfg_saving,
					}),
					ui.button("Cancel", {
						key = "cancel-config-edit", size = "sm", variant = "quiet",
						actions = { click = "cancel-config-edit" }, disabled = cfg_saving,
					}),
				})
			elseif spec.kind == "bool" then
				local is_on = string.lower(entry.value) == "true"
				local is_off = string.lower(entry.value) == "false"
				right_node = ui.node("row", { key = "bool", gap = "xs", align = "center", grow = 1 }, {
					ui.button("true", {
						key = "cfg-true-" .. entry.key, size = "sm",
						variant = if is_on then "primary" else "quiet",
						actions = { click = if is_on then "" else "prompt-config-set=" .. entry.key .. "|true" },
						disabled = not editable or cfg_saving or is_on,
					}),
					ui.button("false", {
						key = "cfg-false-" .. entry.key, size = "sm",
						variant = if is_off then "primary" else "quiet",
						actions = { click = if is_off then "" else "prompt-config-set=" .. entry.key .. "|false" },
						disabled = not editable or cfg_saving or is_off,
					}),
					if not is_on and not is_off then ui.node("text", { key = "raw", spans = { ui.span(entry.value, "muted mono") } }) else nil,
				})
			elseif spec.kind == "status" and #(state.all_statuses or {}) > 0 then
				local st_btns: { Node } = {}
				for si, st in state.all_statuses do
					local is_cur = string.lower(entry.value) == string.lower(st)
					table.insert(st_btns, ui.button(st, {
						key = "cfg-st-" .. tostring(si), size = "sm",
						variant = if is_cur then "primary" else "quiet",
						actions = { click = if is_cur then "" else "prompt-config-set=" .. entry.key .. "|" .. st },
						disabled = not editable or cfg_saving or is_cur,
					}))
				end
				right_node = ui.node("row", { key = "st", gap = "xs", align = "center", wrap = true, grow = 1 }, st_btns)
			else
				right_node = ui.node("row", { key = "v", gap = "sm", align = "center", justify = "between", grow = 1 }, {
					ui.node("text", { key = "val", spans = { ui.span(if entry.value ~= "" then entry.value else "(empty)", "mono") }, grow = 1 }),
					ui.button("Edit", {
						key = "edit-cfg-" .. entry.key, size = "sm", variant = "quiet",
						actions = { click = "open-config-edit=" .. entry.key },
						disabled = not editable or cfg_saving,
					}),
				})
			end
			table.insert(cfg_rows, ui.node("row", { key = "cfg-" .. tostring(i), role = "backlog-table-item", gap = "md", align = "center" }, {
				ui.node("text", { key = "k", role = "backlog-cfg-key", spans = { ui.span(entry.key, "mono muted") } }),
				right_node,
			}))
		end
	end
	table.insert(body, ui.node("col", { key = "config-card", role = "backlog-milestone-group", gap = "xs" }, cfg_rows))

	return ui.node("col", { role = "backlog-board", grow = 1, min = { h = 0 } }, {
		ui.node("scroll", { key = "settings-scroll", role = "backlog-milestones", grow = 1, basis = 0, min = { h = 0 }, gap = "sm" }, body),
	})
end

return {
	overview_view = overview_view,
	search_view = search_view,
	settings_view = settings_view,
	drafts_view = drafts_view,
	docs_view = docs_view,
	decisions_view = decisions_view,
	section_detail_view = section_detail_view,
	draft_form_view = draft_form_view,
	doc_form_view = doc_form_view,
	decision_form_view = decision_form_view,
}

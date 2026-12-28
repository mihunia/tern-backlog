--!strict

local data = require("./backlog-data")
local paths = require("./backlog-path")
local input = require("./text-draft")

type Task = data.Task
type Document = data.Document
type DocumentDetails = data.DocumentDetails
type Decision = data.Decision
type DecisionDetails = data.DecisionDetails

export type RecordConfirm = {
	section: "drafts" | "docs" | "decisions",
	kind: "archive" | "delete" | "promote" | "accept" | "reject",
	id: string,
	title: string,
	expected_archived: boolean?,
	expected_status: string?,
}

export type DraftForm = {
	title: input.Draft,
	description: input.Draft,
	labels: input.Draft,
	assignees: input.Draft,
	focused: "title" | "description" | "labels" | "assignees",
	saving: boolean,
	error: string?,
}

export type DocForm = {
	mode: "create" | "edit",
	id: string?,
	original_title: string?,
	original_labels: string?,
	original_content: string?,
	expected_revision: string?,
	title: input.Draft,
	path: input.Draft,
	labels: input.Draft,
	content: input.Draft,
	focused: "title" | "path" | "labels" | "content",
	saving: boolean,
	error: string?,
}

export type DecisionForm = {
	mode: "create" | "edit",
	id: string?,
	original_title: string?,
	expected_revision: string?,
	status: string,
	status_open: boolean,
	title: input.Draft,
	context: input.Draft,
	decision: input.Draft,
	consequences: input.Draft,
	alternatives: input.Draft,
	focused: "title" | "context" | "decision" | "consequences" | "alternatives",
	saving: boolean,
	error: string?,
}

local function make_draft(text: string): input.Draft
	return { text = text, cursor = input.length(text) }
end

local function split_csv(value: string): { string }
	local out: { string } = {}
	for part in string.gmatch(value, "[^,]+") do
		local trimmed = data.trim(part)
		if trimmed ~= "" then
			table.insert(out, trimmed)
		end
	end
	return out
end

local function extract_section(content: string?, section_name: string): string
	if not content or content == "" then
		return ""
	end
	local upper = string.upper(section_name)
	local begin_tag = "<!-- SECTION:" .. upper .. ":BEGIN -->"
	local end_tag = "<!-- SECTION:" .. upper .. ":END -->"
	local s_start, s_end = string.find(content, begin_tag, 1, true)
	if not s_start or not s_end then
		return ""
	end
	local e_start = string.find(content, end_tag, s_end + 1, true)
	if not e_start then
		return ""
	end
	return data.trim(string.sub(content, s_end + 1, e_start - 1))
end

local function filter_drafts(items: { Task }, query: string): { Task }
	local needle = string.lower(data.trim(query))
	if needle == "" then
		return items
	end
	local matched: { Task } = {}
	for _, item in items do
		local hit = string.find(string.lower(item.id), needle, 1, true) ~= nil
			or string.find(string.lower(item.title), needle, 1, true) ~= nil
		if not hit and item.labels then
			for _, label in item.labels do
				if string.find(string.lower(label), needle, 1, true) ~= nil then
					hit = true
					break
				end
			end
		end
		if hit then
			table.insert(matched, item)
		end
	end
	return matched
end

local function filter_docs(items: { Document }, query: string): { Document }
	local needle = string.lower(data.trim(query))
	if needle == "" then
		return items
	end
	local matched: { Document } = {}
	for _, doc in items do
		local hit = string.find(string.lower(doc.id), needle, 1, true) ~= nil
			or string.find(string.lower(doc.title), needle, 1, true) ~= nil
			or (doc.path ~= nil and string.find(string.lower(doc.path), needle, 1, true) ~= nil)
		if not hit and doc.labels then
			for _, label in doc.labels do
				if string.find(string.lower(label), needle, 1, true) ~= nil then
					hit = true
					break
				end
			end
		end
		if hit then
			table.insert(matched, doc)
		end
	end
	return matched
end

local function filter_decisions(items: { Decision }, query: string, status_filter: string): { Decision }
	local needle = string.lower(data.trim(query))
	local status_key = string.lower(data.trim(status_filter))
	if needle == "" and status_key == "" then
		return items
	end
	local matched: { Decision } = {}
	for _, dec in items do
		local status_ok = status_key == "" or string.lower(dec.status) == status_key
		local query_ok = needle == ""
			or string.find(string.lower(dec.id), needle, 1, true) ~= nil
			or string.find(string.lower(dec.title), needle, 1, true) ~= nil
			or string.find(string.lower(dec.status), needle, 1, true) ~= nil
		if status_ok and query_ok then
			table.insert(matched, dec)
		end
	end
	return matched
end

local function new_draft_form(): DraftForm
	return {
		title = make_draft(""),
		description = make_draft(""),
		labels = make_draft(""),
		assignees = make_draft(""),
		focused = "title",
		saving = false,
		error = nil,
	}
end

local function validate_draft_form(form: DraftForm): (string?, string?, { string }, { string }, string?)
	local title = data.trim(form.title.text)
	if title == "" then
		return nil, nil, {}, {}, "Enter a draft title."
	end
	if string.find(title, "%c") then
		return nil, nil, {}, {}, "Draft title cannot contain control characters."
	end
	local desc = data.trim(form.description.text)
	return title, (if desc ~= "" then desc else nil), split_csv(form.labels.text), split_csv(form.assignees.text), nil
end

local function new_doc_form(mode: "create" | "edit", existing: DocumentDetails?): DocForm
	local labels_str = if existing and existing.labels then table.concat(existing.labels, ", ") else ""
	local content_str = if existing and existing.content then existing.content else ""
	return {
		mode = mode,
		id = if existing then existing.id else nil,
		original_title = if existing then existing.title else nil,
		original_labels = labels_str,
		original_content = content_str,
		expected_revision = if existing then existing.revision else nil,
		title = make_draft(if existing then existing.title else ""),
		path = make_draft(""),
		labels = make_draft(labels_str),
		content = make_draft(content_str),
		focused = "title",
		saving = false,
		error = nil,
	}
end

local function validate_doc_form(form: DocForm): (string?, string?, { string }, string?, boolean, string?)
	local title = data.trim(form.title.text)
	if title == "" then
		return nil, nil, {}, nil, false, "Enter a document title."
	end
	if string.find(title, "%c") then
		return nil, nil, {}, nil, false, "Document title cannot contain control characters."
	end
	local rel_path = data.trim(form.path.text)
	if rel_path ~= "" then
		if not paths.is_safe_relative(rel_path) then
			return nil, nil, {}, nil, false, "Path must be a relative subfolder inside backlog/docs."
		end
	end
	local labels = split_csv(form.labels.text)
	local content = data.trim(form.content.text)
	local clear_content = form.mode == "edit" and content == "" and data.trim(form.original_content or "") ~= ""
	return title, (if rel_path ~= "" then rel_path else nil), labels, (if content ~= "" then form.content.text else nil), clear_content, nil
end

local function new_decision_form(mode: "create" | "edit", existing: DecisionDetails?): DecisionForm
	local content = if existing then existing.content else nil
	return {
		mode = mode,
		id = if existing then existing.id else nil,
		original_title = if existing then existing.title else nil,
		expected_revision = if existing then existing.revision else nil,
		status = if existing then string.lower(existing.status) else "proposed",
		status_open = false,
		title = make_draft(if existing then existing.title else ""),
		context = make_draft(extract_section(content, "CONTEXT")),
		decision = make_draft(extract_section(content, "DECISION")),
		consequences = make_draft(extract_section(content, "CONSEQUENCES")),
		alternatives = make_draft(extract_section(content, "ALTERNATIVES")),
		focused = "title",
		saving = false,
		error = nil,
	}
end

local function validate_decision_form(form: DecisionForm): (string?, string?, string?, string?, string?, string?)
	local title = data.trim(form.title.text)
	if title == "" then
		return nil, nil, nil, nil, nil, "Enter a decision title."
	end
	if string.find(title, "%c") then
		return nil, nil, nil, nil, nil, "Decision title cannot contain control characters."
	end
	return title, form.context.text, form.decision.text, form.consequences.text, form.alternatives.text, nil
end

return {
	split_csv = split_csv,
	extract_section = extract_section,
	filter_drafts = filter_drafts,
	filter_docs = filter_docs,
	filter_decisions = filter_decisions,
	new_draft_form = new_draft_form,
	validate_draft_form = validate_draft_form,
	new_doc_form = new_doc_form,
	validate_doc_form = validate_doc_form,
	new_decision_form = new_decision_form,
	validate_decision_form = validate_decision_form,
}

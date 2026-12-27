--!strict

local data = require("./backlog-data")

export type Context = {
	id: string?,
	dependencies: { string }?,
}

local COMMA_LIST_FIELDS: { [string]: boolean } = {
	labels = true,
	assignees = true,
	dependencies = true,
}

local LINE_LIST_FIELDS: { [string]: boolean } = {
	references = true,
	documentation = true,
	decisions = true,
	modifiedFiles = true,
}

local CHECKLIST_FIELDS: { [string]: boolean } = {
	acceptanceCriteria = true,
	definitionOfDone = true,
}

local TRIMMED_TEXT_FIELDS: { [string]: boolean } = {
	title = true,
	description = true,
	type = true,
	milestone = true,
	dueDate = true,
	parentTaskId = true,
	implementationPlan = true,
	implementationNotes = true,
	finalSummary = true,
}

local LOWERCASE_FIELDS: { [string]: boolean } = {
	priority = true,
	status = true,
}

local function split_entries(value: string, comma_separated: boolean?): { string }
	local entries = {}
	for _, line in string.split(value, "\n") do
		if comma_separated then
			for _, entry in string.split(line, ",") do
				local name = data.trim(entry)
				if name ~= "" and not table.find(entries, name) then
					table.insert(entries, name)
				end
			end
		else
			local name = data.trim(line)
			if name ~= "" and not table.find(entries, name) then
				table.insert(entries, name)
			end
		end
	end
	return entries
end

local function canonical_number_path(value: string): string?
	if value == "" then
		return nil
	end
	local parts: { string } = {}
	for _, segment in string.split(value, ".") do
		if not string.match(segment, "^%d+$") then
			return nil
		end
		table.insert(parts, tostring(tonumber(segment) :: number))
	end
	return table.concat(parts, ".")
end

local function extract_prefix(value: string): string?
	local prefix, suffix = string.match(value, "^(.-)%-(%d[%.%d]*)$")
	if prefix and prefix ~= "" and suffix and canonical_number_path(suffix) then
		return string.upper(prefix)
	end
	return nil
end

local function task_prefix(context: Context?, peer_entries: { string }?): string?
	local id = context and context.id
	if type(id) == "string" then
		local prefix = extract_prefix(id)
		if prefix then
			return prefix
		end
	end
	local deps = context and context.dependencies
	if deps then
		for _, dep in deps do
			local prefix = extract_prefix(dep)
			if prefix then
				return prefix
			end
		end
	end
	if peer_entries then
		for _, dep in peer_entries do
			local prefix = extract_prefix(dep)
			if prefix then
				return prefix
			end
		end
	end
	return nil
end

local function parse_numeric_id(value: string): (string?, string?)
	local bare = canonical_number_path(value)
	if bare then
		return nil, bare
	end
	local prefix, suffix = string.match(value, "^(.-)%-(%d[%.%d]*)$")
	if prefix and prefix ~= "" and suffix then
		local path = canonical_number_path(suffix)
		if path then
			return string.upper(prefix), path
		end
	end
	return nil, nil
end

local function normalize_dependency(raw: string, context: Context?, peer_entries: { string }?): string
	local token = data.trim(raw)
	if token == "" then
		return ""
	end
	local prefix, path = parse_numeric_id(token)
	if not path then
		return token
	end
	local default_prefix = task_prefix(context, peer_entries)
	local candidates: { string } = {}
	if context and context.dependencies then
		for _, dep in context.dependencies do
			table.insert(candidates, dep)
		end
	end
	if peer_entries then
		for _, dep in peer_entries do
			table.insert(candidates, dep)
		end
	end
	for _, candidate in candidates do
		local c_prefix, c_path = parse_numeric_id(candidate)
		if c_prefix and c_path == path and (not prefix or prefix == c_prefix) and (prefix or not default_prefix or c_prefix == default_prefix) then
			return candidate
		end
	end
	if not prefix and default_prefix then
		return default_prefix .. "-" .. path
	end
	return token
end

local function normalize_dependencies(value: string, context: Context?, peer_value: string?): { string }
	local peer_entries = if peer_value then split_entries(peer_value, true) else nil
	local entries: { string } = {}
	for _, entry in split_entries(value, true) do
		local normalized = normalize_dependency(entry, context, peer_entries)
		if normalized ~= "" and not table.find(entries, normalized) then
			table.insert(entries, normalized)
		end
	end
	return entries
end

local function parse_checklist(text: string): { data.ChecklistItem }
	local items: { data.ChecklistItem } = {}
	for _, line in string.split(text, "\n") do
		local value = data.trim(line)
		if value ~= "" then
			local checked, content = string.match(value, "^%- %[([ xX])%]%s*(.-)%s*$")
			if not checked then
				checked, content = string.match(value, "^%[([ xX])%]%s*(.-)%s*$")
			end
			if checked and content ~= "" then
				table.insert(items, { text = content, checked = string.lower(checked) == "x" })
			elseif not checked then
				table.insert(items, { text = value, checked = false })
			end
		end
	end
	return items
end

local function checklist_text(items: { data.ChecklistItem }): string
	local lines = {}
	for _, item in items do
		table.insert(lines, (if item.checked then "- [x] " else "- [ ] ") .. item.text)
	end
	return table.concat(lines, "\n")
end

local function normalize(key: string, value: string, context: Context?, peer_value: string?): string
	if CHECKLIST_FIELDS[key] then
		return checklist_text(parse_checklist(value))
	elseif key == "dependencies" then
		return table.concat(normalize_dependencies(value, context, peer_value), ", ")
	elseif COMMA_LIST_FIELDS[key] then
		return table.concat(split_entries(value, true), ", ")
	elseif LINE_LIST_FIELDS[key] then
		return table.concat(split_entries(value, false), "\n")
	elseif LOWERCASE_FIELDS[key] then
		return string.lower(data.trim(value))
	elseif TRIMMED_TEXT_FIELDS[key] then
		return data.trim(value)
	end
	return value
end

local function normalized_entries(key: string, value: string, context: Context?, peer_value: string?): { string }
	if key == "dependencies" then
		return normalize_dependencies(value, context, peer_value)
	end
	return split_entries(value, COMMA_LIST_FIELDS[key] == true)
end

local function additions(key: string, base: string, value: string, context: Context?, peer_value: string?): { string }?
	local entries = normalized_entries(key, value, context, peer_value)
	for _, name in normalized_entries(key, base, context, peer_value) do
		if not table.find(entries, name) then
			return nil
		end
	end
	return entries
end

local function field(key: string, base: string, draft: string, saved: string, conflicted: boolean?, context: Context?): (string, boolean)
	local norm_draft = normalize(key, draft, context, saved)
	local norm_saved = normalize(key, saved, context, saved)
	if norm_draft == norm_saved then
		return saved, false
	end
	if conflicted then
		return draft, true
	end
	local norm_base = normalize(key, base, context, saved)
	if norm_draft == norm_base then
		return saved, false
	end
	if norm_saved == norm_base then
		return draft, false
	end
	local comma_separated = COMMA_LIST_FIELDS[key] == true
	if comma_separated or LINE_LIST_FIELDS[key] == true then
		local mine = additions(key, base, draft, context, saved)
		local theirs = additions(key, base, saved, context, saved)
		if mine and theirs then
			for _, name in mine do
				if not table.find(theirs, name) then table.insert(theirs, name) end
			end
			return table.concat(theirs, if comma_separated then ", " else "\n"), false
		end
	end
	return draft, true
end

return {
	split_entries = split_entries,
	parse_checklist = parse_checklist,
	checklist_text = checklist_text,
	normalize_dependencies = normalize_dependencies,
	normalize = normalize,
	field = field,
}

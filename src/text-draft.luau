--!strict

export type Draft = { text: string, cursor: number, anchor: number? }

local function offsets(text: string): ({ [number]: number }, number)
	local bytes = { [0] = 1 }
	local length = 0
	for byte, code in utf8.codes(text) do
		bytes[length] = byte
		length += if code > 0xFFFF then 2 else 1
	end
	bytes[length] = #text + 1
	return bytes, length
end

local function line_at(text: string, cursor: number): ({ number }, { number }, number)
	local starts = { 0 }
	local ends = {}
	local units = 0
	for _, code in utf8.codes(text) do
		local width = if code > 0xFFFF then 2 else 1
		if code == 10 then
			table.insert(ends, units)
			table.insert(starts, units + 1)
		end
		units += width
	end
	table.insert(ends, units)
	local index = 1
	while index < #starts and cursor >= starts[index + 1] do
		index += 1
	end
	return starts, ends, index
end

local function splice(draft: Draft, first: number, last: number, text: string, multiline: boolean?)
	if multiline then
		text = string.gsub(string.gsub(text, "\r\n", "\n"), "\r", " ")
		text = string.gsub(text, "\t", " ")
		text = string.gsub(text, "[%z\1-\8\11-\31\127]", " ")
	else
		text = string.gsub(string.gsub(text, "\r\n", " "), "%c", " ")
	end
	local bytes = offsets(draft.text)
	local start_byte, end_byte = bytes[first], bytes[last]
	if not start_byte or not end_byte or first > last then
		return
	end
	local _, units = offsets(text)
	draft.text = string.sub(draft.text, 1, start_byte - 1) .. text .. string.sub(draft.text, end_byte)
	draft.cursor = first + units
	draft.anchor = nil
end

local function edit(draft: Draft, ev: UiEvent, multiline: boolean?)
	local bytes, length = offsets(draft.text)
	if ev.len ~= length or type(ev.from) ~= "number" or type(ev.to) ~= "number" or type(ev.text) ~= "string" then
		return
	end
	if ev.from == ev.to and ev.text == "" then
		if type(ev.cursor) == "number" and bytes[ev.cursor] then
			draft.cursor = ev.cursor
			draft.anchor = nil
		end
	else
		splice(draft, ev.from, ev.to, ev.text, multiline)
	end
end

local function key(draft: Draft, key: Key, multiline: boolean?): boolean
	local bytes, length = offsets(draft.text)
	local cursor = draft.cursor
	local anchor = draft.anchor or cursor
	local first, last = math.min(cursor, anchor), math.max(cursor, anchor)
	local previous = if bytes[cursor - 1] then cursor - 1 else math.max(0, cursor - 2)
	local following = if bytes[cursor + 1] then cursor + 1 else math.min(length, cursor + 2)
	local name = key.name

	if (key.meta or key.ctrl) and name == "a" then
		draft.anchor, draft.cursor = 0, length
	elseif name == "paste" and key.text then
		splice(draft, first, last, key.text, multiline)
	elseif key.meta or key.ctrl or key.alt then
		return false
	elseif name == "enter" and multiline then
		splice(draft, first, last, "\n", true)
	elseif name == "backspace" then
		splice(draft, if first == last then previous else first, last, "", multiline)
	elseif name == "delete" then
		splice(draft, first, if first == last then following else last, "", multiline)
	elseif multiline and (name == "up" or name == "down") then
		local starts, ends, line = line_at(draft.text, cursor)
		local target = math.clamp(line + (if name == "up" then -1 else 1), 1, #starts)
		if target == line then
			return false
		end
		local column = cursor - starts[line]
		local target_cursor = math.min(starts[target] + column, ends[target])
		if not bytes[target_cursor] and target_cursor > starts[target] then
			target_cursor -= 1
		end
		draft.anchor = if key.shift then anchor else nil
		draft.cursor = target_cursor
	elseif name == "left" or name == "right" or name == "home" or name == "end" then
		draft.anchor = if key.shift then anchor else nil
		if name == "home" then
			if multiline then
				local starts, _, line = line_at(draft.text, cursor)
				draft.cursor = starts[line]
			else
				draft.cursor = 0
			end
		elseif name == "end" then
			if multiline then
				local _, ends, line = line_at(draft.text, cursor)
				draft.cursor = ends[line]
			else
				draft.cursor = length
			end
		elseif name == "left" then
			draft.cursor = if not key.shift and first ~= last then first else previous
		else
			draft.cursor = if not key.shift and first ~= last then last else following
		end
	elseif key.text and key.text ~= "" then
		splice(draft, first, last, key.text, multiline)
	else
		return false
	end
	return true
end

local function length(text: string): number
	local _, result = offsets(text)
	return result
end

return { edit = edit, key = key, length = length }

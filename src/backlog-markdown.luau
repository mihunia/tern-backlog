--!strict

export type MdBlock = {
	kind: "heading" | "code" | "quote" | "bullet" | "ordered" | "paragraph",
	level: number?,
	marker: string?,
	text: string,
}

export type InlinePart = {
	kind: "text" | "code" | "bold" | "link",
	text: string,
	url: string?,
}

local function trim(value: string): string
	return (string.gsub(value, "^%s*(.-)%s*$", "%1"))
end

local function parse_inline(text: string): { InlinePart }
	local out: { InlinePart } = {}
	local i = 1
	local n = #text
	local plain_start = 1
	local function flush_plain(up_to: number)
		if up_to > plain_start then
			table.insert(out, { kind = "text", text = string.sub(text, plain_start, up_to - 1) })
		end
	end
	while i <= n do
		local ch = string.sub(text, i, i)
		if ch == "`" then
			local c_end = string.find(text, "`", i + 1, true)
			if c_end then
				flush_plain(i)
				table.insert(out, { kind = "code", text = string.sub(text, i + 1, c_end - 1) })
				i = c_end + 1
				plain_start = i
			else
				i += 1
			end
		elseif ch == "*" and string.sub(text, i + 1, i + 1) == "*" then
			local b_end = string.find(text, "**", i + 2, true)
			if b_end then
				flush_plain(i)
				table.insert(out, { kind = "bold", text = string.sub(text, i + 2, b_end - 1) })
				i = b_end + 2
				plain_start = i
			else
				i += 2
			end
		elseif ch == "[" then
			local _, l_end, l_label, l_url = string.find(text, "^%[([^%]]+)%]%(([^%)%s]+)%)", i)
			if l_end and l_label and l_url then
				flush_plain(i)
				table.insert(out, { kind = "link", text = l_label, url = l_url })
				i = l_end + 1
				plain_start = i
			else
				i += 1
			end
		else
			i += 1
		end
	end
	flush_plain(n + 1)
	if #out == 0 then
		table.insert(out, { kind = "text", text = text })
	end
	return out
end

local function parse_blocks(input: string): { MdBlock }
	local blocks: { MdBlock } = {}
	local normalized = string.gsub(input, "\r\n", "\n")
	local lines = string.split(normalized, "\n")
	local i = 1
	local para: { string } = {}
	local function flush_para()
		if #para > 0 then
			table.insert(blocks, { kind = "paragraph", text = table.concat(para, "\n") })
			para = {}
		end
	end
	while i <= #lines do
		local line = lines[i]
		local trimmed = trim(line)
		if string.sub(trimmed, 1, 3) == "```" then
			flush_para()
			local code_lines: { string } = {}
			i += 1
			while i <= #lines do
				if string.sub(trim(lines[i]), 1, 3) == "```" then
					break
				end
				table.insert(code_lines, lines[i])
				i += 1
			end
			table.insert(blocks, { kind = "code", text = table.concat(code_lines, "\n") })
		elseif trimmed == "" then
			flush_para()
		else
			local hashes, htext = string.match(trimmed, "^(#+)%s+(.+)$")
			if hashes and #hashes <= 6 and htext then
				flush_para()
				table.insert(blocks, { kind = "heading", level = #hashes, text = htext })
			else
				local btext = string.match(line, "^%s*[-*]%s+(.+)$")
				if btext then
					flush_para()
					table.insert(blocks, { kind = "bullet", marker = "•", text = btext })
				else
					local num_marker, otext = string.match(line, "^%s*(%d+%.)%s+(.+)$")
					if num_marker and otext then
						flush_para()
						table.insert(blocks, { kind = "ordered", marker = num_marker, text = otext })
					else
						local qtext = string.match(line, "^%s*>%s?(.*)$")
						if qtext ~= nil then
							flush_para()
							table.insert(blocks, { kind = "quote", text = qtext })
						else
							table.insert(para, line)
						end
					end
				end
			end
		end
		i += 1
	end
	flush_para()
	return blocks
end

local function spans_from_inline(ui: any, text: string, base_style: string?): { any }
	local parts = parse_inline(text)
	local spans: { any } = {}
	for _, part in parts do
		if part.kind == "code" then
			table.insert(spans, ui.span(part.text, "mono accent"))
		elseif part.kind == "bold" then
			table.insert(spans, ui.span(part.text, "strong"))
		elseif part.kind == "link" then
			table.insert(spans, ui.span(part.text, "accent"))
			if part.url and part.url ~= part.text then
				table.insert(spans, ui.span(" (" .. part.url .. ")", "muted"))
			end
		else
			table.insert(spans, if base_style then ui.span(part.text, base_style) else part.text)
		end
	end
	return spans
end

local function render(content: string?, key_prefix: string?): Node
	local ui = tern.ui
	local prefix = key_prefix or "md"
	if not content or trim(content) == "" then
		return ui.text(ui.span("No content", "muted"))
	end
	local blocks = parse_blocks(content)
	local nodes: { Node } = {}
	for idx, block in blocks do
		local k = prefix .. "-" .. tostring(idx)
		if block.kind == "heading" then
			local role = if (block.level or 1) == 1 then "backlog-md-h1" elseif block.level == 2 then "backlog-md-h2" else "backlog-md-h3"
			table.insert(nodes, ui.node("text", { key = k, role = role, spans = spans_from_inline(ui, block.text, "strong") }))
		elseif block.kind == "code" then
			table.insert(nodes, ui.node("col", { key = k, role = "backlog-md-code" }, {
				ui.node("text", { key = "c", spans = { ui.span(block.text, "mono") } }),
			}))
		elseif block.kind == "quote" then
			table.insert(nodes, ui.node("col", { key = k, role = "backlog-md-quote" }, {
				ui.node("text", { key = "q", spans = spans_from_inline(ui, block.text) }),
			}))
		elseif block.kind == "bullet" or block.kind == "ordered" then
			table.insert(nodes, ui.node("row", { key = k, role = "backlog-md-list-row", gap = "xs", align = "start" }, {
				ui.node("text", { key = "m", role = "backlog-md-marker", spans = { ui.span(block.marker or "•", "muted") } }),
				ui.node("text", { key = "t", spans = spans_from_inline(ui, block.text), grow = 1 }),
			}))
		else
			table.insert(nodes, ui.node("text", { key = k, role = "backlog-md-p", spans = spans_from_inline(ui, block.text) }))
		end
	end
	return ui.node("col", { key = prefix .. "-root", role = "backlog-md", gap = "sm" }, nodes)
end

return {
	parse_inline = parse_inline,
	parse_blocks = parse_blocks,
	render = render,
}

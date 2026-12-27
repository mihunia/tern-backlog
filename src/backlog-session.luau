--!strict

local data = require("./backlog-data")

export type Phase = "editing" | "writing" | "refreshing" | "refresh-failed"
export type AppendAttempt = { text: string, previous_matches: number }

local function count_matches(records: { any }?, text: string): number
	local count = 0
	for _, record in records or {} do
		local body: any = record
		if type(record) == "table" then
			body = record.text or record.body or record.content or record.question
		end
		if type(body) == "string" and data.trim(body) == text then count += 1 end
	end
	return count
end

local function append_attempt(records: { any }?, text: string): AppendAttempt
	return { text = text, previous_matches = count_matches(records, text) }
end

local function new_matching_record(records: { any }?, attempt: AppendAttempt?): boolean
	return attempt ~= nil and count_matches(records, attempt.text) > attempt.previous_matches
end

local function awaiting_details(phase: Phase): boolean
	return phase == "refreshing" or phase == "refresh-failed"
end

return {
	append_attempt = append_attempt,
	new_matching_record = new_matching_record,
	awaiting_details = awaiting_details,
}

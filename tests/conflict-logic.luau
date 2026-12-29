local merge = require("../src/backlog-merge")
local session = require("../src/backlog-session")
local data = require("../src/backlog-data")
local draft_input = require("../src/text-draft")
local forms = require("../src/backlog-form")
local filters = require("../src/backlog-filter")
local writes = require("../src/backlog-write")
local ms_helpers = require("../src/backlog-milestone")
local flow = require("../src/backlog-flow")
local records = require("../src/backlog-records")
local markdown = require("../src/backlog-markdown")

local function check(key, base, draft, saved, previous_conflict, expected, conflict)
	local value, has_conflict = merge.field(key, base, draft, saved, previous_conflict)
	assert(value == expected and has_conflict == conflict, key .. ": unexpected merge result")
end

check("title", "A", "A", "B", nil, "B", false)
check("title", "A", "B", "A", nil, "B", false)
check("description", "A", "B", "B", nil, "B", false)
check("description", "A", "  B  ", "B", nil, "B", false)
check("description", "A", "B", "C", nil, "B", true)
check("description", "C", "B", "C", true, "B", true)
check("status", "To Do", "Done", "In Progress", nil, "Done", true)
check("labels", "base", "base, mine", "base, theirs", nil, "base, theirs, mine", false)
check("labels", "base", "base\nmine", "base, theirs", nil, "base, theirs, mine", false)
check("labels", "base", "", "base, theirs", nil, "", true)
check("assignees", "@a", "@a, @mine", "@a, @theirs", nil, "@a, @theirs, @mine", false)
check("dependencies", "t-1", "t-1, t-2", "t-1, t-3", nil, "t-1, t-3, t-2", false)
check("dependencies", "", "1", "TASK-1", nil, "TASK-1", false)
check("dependencies", "", "1", "TASK-001", nil, "TASK-001", false)
check("dependencies", "", "1.1", "TASK-1.1", nil, "TASK-1.1", false)
check("dependencies", "", "1.1", "TASK-001.1", nil, "TASK-001.1", false)
check("dependencies", "", "1.2.3", "TASK-1.2.3", nil, "TASK-1.2.3", false)
check("dependencies", "TASK-1", "TASK-1, 1.1", "TASK-1, TASK-1.2", nil, "TASK-1, TASK-1.2, TASK-1.1", false)
check("dependencies", "TASK-1", "TASK-1, 2", "TASK-1, TASK-3", nil, "TASK-1, TASK-3, TASK-2", false)
check("acceptanceCriteria", "", "Plain criterion", "- [ ] Plain criterion", nil, "- [ ] Plain criterion", false)
check("definitionOfDone", "", "[X] Done", "- [x] Done", nil, "- [x] Done", false)
check("references", "a", "a\nmine", "a\ntheirs", nil, "a\ntheirs\nmine", false)
check("references", "a", "", "a\ntheirs", nil, "", true)
check("priority", "low", "High", "high", nil, "high", false)

local milestones = [[{"schemaVersion":2,"kind":"milestone-list","milestones":[
	{"id":"m-0","title":"Release candidate"},{"id":"m-1","title":"Later"}
]}]]
local milestone = data.milestone_id(milestones, "release candidate")
assert(milestone == "m-0")
assert(data.milestone_id(milestones, "M-1") == "m-1")
local missing, problem = data.milestone_id(milestones, "free-form")
assert(missing == nil and problem == nil)
check("milestone", "", milestone, "m-0", nil, "m-0", false)
check("milestone", "", milestone, "m-1", nil, "m-0", true)

local parsed_statuses = data.statuses_array({ " To Do ", "In Progress", "Done" })
assert(parsed_statuses and #parsed_statuses == 3 and parsed_statuses[1] == "To Do")
assert(data.statuses_array({ "To Do", "to do" }) == nil)
assert(data.statuses_array({}) == nil)

-- Multiline cursor must not land inside a UTF-16 surrogate pair.
local draft = { text = "abc\n😀d", cursor = 1 }
assert(draft_input.key(draft, { name = "down" }, true))
assert(draft.cursor == 4) -- before 😀 (starts[2] = 4, not 5)
assert(draft_input.key(draft, { name = "right" }, true))
assert(draft.cursor == 6) -- after 😀

local attempt = session.append_attempt({ { text = "Same comment" } }, "Same comment")
assert(not session.new_matching_record({ { text = "Same comment" } }, attempt))
assert(session.new_matching_record({ { text = "Same comment" }, { text = "Same comment" } }, attempt))
assert(session.awaiting_details("refreshing"))
assert(session.awaiting_details("refresh-failed"))
assert(not session.awaiting_details("editing"))

-- Form helpers: checklist replacement, DoD follow-up checks, takeover revision, and options.
local parsed_ac = forms.parse_checklist("- [x] Done item\n[ ] Open item\nPlain item")
assert(#parsed_ac == 3 and parsed_ac[1].checked and not parsed_ac[2].checked and not parsed_ac[3].checked)
assert(forms.takeover_revision("Use --take-over=rev-42.") == "rev-42")
assert(forms.takeover_revision("Use --take-over <abc123>") == "abc123")
assert(forms.takeover_revision("Use --take-over=<revision>") == nil)

local sample_task = {
	id = "TASK-1",
	title = "Original",
	status = "To Do",
	priority = "high",
	dependencies = {},
	acceptanceCriteria = { { text = "Old AC", checked = false } },
	definitionOfDone = { { text = "Old DoD", checked = false } },
}
local edit_form = forms.new_form("edit", "To Do", sample_task, { "To Do", "Done" })
forms.replace_value(edit_form, "priority", "High")
forms.replace_value(edit_form, "acceptanceCriteria", "- [x] New AC")
forms.replace_value(edit_form, "definitionOfDone", "- [x] New DoD")
local opts, err, follow_up = forms.edit_options(edit_form)
assert(opts and err == nil)
assert(table.find(opts, "--remove-ac=1") and table.find(opts, "--ac=New AC") and table.find(opts, "--check-ac=1"))
assert(not table.find(opts, "--priority=High")) -- case-insensitive unchanged priority
assert(table.find(opts, "--remove-dod=1") and table.find(opts, "--dod=New DoD"))
assert(follow_up and #follow_up == 1 and follow_up[1] == "--check-dod=1")

local extended = forms.with_current_option({ "High", "Medium", "Low" }, "urgent")
assert(#extended == 4 and extended[4] == "urgent")

-- Takeover confirmation keeps revision across unchanged pre-save refresh, clears when saved changes.
local takeover_form = forms.new_form("edit", "To Do", sample_task, { "To Do", "Done" })
takeover_form.takeover_revision = "rev-42"
forms.merge_refresh(takeover_form, {
	id = "TASK-1",
	title = "Original",
	status = "To Do",
	priority = "HIGH",
	dependencies = {},
	acceptanceCriteria = { { text = "Old AC", checked = false } },
	definitionOfDone = { { text = "Old DoD", checked = false } },
})
assert(takeover_form.takeover_revision == "rev-42", "unchanged pre-save refresh must preserve takeover_revision")
forms.merge_refresh(takeover_form, {
	id = "TASK-1",
	title = "Changed externally",
	status = "To Do",
	priority = "high",
	dependencies = {},
	acceptanceCriteria = { { text = "Old AC", checked = false } },
	definitionOfDone = { { text = "Old DoD", checked = false } },
})
assert(takeover_form.takeover_revision == nil, "changed task refresh must clear takeover_revision")

-- Partial-save retry leaves the form conflict-free and sends only outstanding DoD check state.
local partial_draft = forms.new_form("edit", "To Do", sample_task, { "To Do", "Done" })
forms.replace_value(partial_draft, "definitionOfDone", "- [x] New DoD")
forms.replace_value(partial_draft, "comment", "Already committed")
-- Simulate step 1 committed (comment saved, DoD text replaced unchecked), step 2 failed:
forms.replace_value(partial_draft, "comment", "")
forms.merge_refresh(partial_draft, {
	id = "TASK-1",
	title = "Original",
	status = "To Do",
	priority = "high",
	dependencies = {},
	acceptanceCriteria = { { text = "Old AC", checked = false } },
	definitionOfDone = { { text = "New DoD", checked = false } },
}, true)
assert(next(partial_draft.conflicts) == nil, "partial DoD save must not trigger a false conflict")
local retry_opts, retry_err, retry_follow_up = forms.edit_options(partial_draft)
assert(retry_opts and retry_err == nil and retry_follow_up == nil)
assert(#retry_opts == 1 and retry_opts[1] == "--check-dod=1")

-- Delayed refresh path (when task view failed right after follow-up error) must also stay conflict-free.
local delayed_draft = forms.new_form("edit", "To Do", sample_task, { "To Do", "Done" })
forms.replace_value(delayed_draft, "definitionOfDone", "- [x] New DoD")
delayed_draft.partial_dod_pending = true
forms.merge_refresh(delayed_draft, {
	id = "TASK-1",
	title = "Original",
	status = "To Do",
	priority = "high",
	dependencies = {},
	acceptanceCriteria = { { text = "Old AC", checked = false } },
	definitionOfDone = { { text = "New DoD", checked = false } },
})
assert(not delayed_draft.partial_dod_pending)
assert(next(delayed_draft.conflicts) == nil, "delayed partial DoD refresh must not trigger a false conflict")
local delayed_opts = forms.edit_options(delayed_draft)
assert(delayed_opts and #delayed_opts == 1 and delayed_opts[1] == "--check-dod=1")

-- Normalized fields (including subtask dependency 1.1 -> TASK-1.1) do not produce conflicts after save.
local norm_form = forms.new_form("edit", "To Do", {
	id = "TASK-2",
	title = "Norm",
	status = "To Do",
	description = "",
	dependencies = {},
	acceptanceCriteria = {},
	definitionOfDone = {},
}, { "To Do", "Done" })
forms.replace_value(norm_form, "description", "  trimmed text  ")
forms.replace_value(norm_form, "dependencies", "1, 1.1")
forms.replace_value(norm_form, "acceptanceCriteria", "Plain criterion")
forms.merge_refresh(norm_form, {
	id = "TASK-2",
	title = "Norm",
	status = "To Do",
	description = "trimmed text",
	dependencies = { "TASK-1", "TASK-1.1" },
	acceptanceCriteria = { { text = "Plain criterion", checked = false } },
	definitionOfDone = {},
})
local after_save_opts = forms.edit_options(norm_form)
assert(after_save_opts and #after_save_opts == 0 and next(norm_form.conflicts) == nil)

-- Search & filter helpers.
local filter_tasks_sample = {
	{ id = "TASK-1", title = "Network rebalance", status = "To Do", type = "task", priority = "high", labels = { "net" }, assignees = { "@alice" }, milestone = "M1", isReady = true },
	{ id = "TASK-2", title = "UI polish", status = "In Progress", type = "enhancement", priority = "low", labels = { "ui" }, assignees = {}, milestone = nil, isReady = false },
	{ id = "TASK-3", title = "Safe mode bug", status = "Done", type = "bug", priority = "high", labels = { "net", "bug" }, assignees = { "@bob" }, milestone = "M1", isReady = false },
}
local f = filters.empty()
assert(not filters.is_active(f))
assert(#filters.filter_tasks(filter_tasks_sample, f) == 3)
f.query = "network"
assert(filters.is_active(f) and #filters.filter_tasks(filter_tasks_sample, f) == 1)
filters.reset(f)
f.ready_only = true
assert(#filters.filter_tasks(filter_tasks_sample, f) == 1)
filters.reset(f)
f.exclude_status = "Done"
f.label = "net"
assert(filters.dropdown_count(f) == 2)
local matched = filters.filter_tasks(filter_tasks_sample, f)
assert(#matched == 1 and matched[1].id == "TASK-1")
filters.reset(f)
f.assignee = "__unassigned__"
local unassigned = filters.filter_tasks(filter_tasks_sample, f)
assert(#unassigned == 1 and unassigned[1].id == "TASK-2")
filters.reset(f)
f.milestone = "__none__"
local no_ms = filters.filter_tasks(filter_tasks_sample, f)
assert(#no_ms == 1 and no_ms[1].id == "TASK-2")
local built_opts = filters.build_options({ "To Do", "In Progress", "Done" }, filter_tasks_sample)
assert(#built_opts.statuses == 4 and #built_opts.labels == 4 and #built_opts.milestones == 3)

-- Archive/delete precondition checks prevent silent --force deletion after external status changes.
do
	local err, completed = writes.check_archive(
		{ id = "TASK-1", title = "Keep", status = "To Do" },
		{ id = "TASK-1", title = "Keep", delete = true, expected_status = "To Do", confirm_completed = false },
		"Done"
	)
	assert(err == nil and completed == false, "unchanged unfinished delete should proceed without force")

	err, completed = writes.check_archive(
		{ id = "TASK-1", title = "Keep", status = "Done" },
		{ id = "TASK-1", title = "Keep", delete = true, expected_status = "Done", confirm_completed = true },
		"Done"
	)
	assert(err == nil and completed == true, "confirmed completed delete should proceed with force")

	err, completed = writes.check_archive(
		{ id = "TASK-1", title = "Keep", status = "Done" },
		{ id = "TASK-1", title = "Keep", delete = true, expected_status = "To Do", confirm_completed = false },
		"Done"
	)
	assert(err ~= nil and string.find(err, "moved to Done", 1, true) ~= nil and completed == false,
		"externally completed task must require renewed confirmation before --force")

	err, completed = writes.check_archive(
		{ id = "TASK-1", title = "Keep", status = "done" },
		{ id = "TASK-1", title = "Keep", delete = true },
		"Done"
	)
	assert(err ~= nil and string.find(err, "completed", 1, true) ~= nil and completed == false,
		"completed delete without confirm_completed must abort even without expected_status")

	err, completed = writes.check_archive(
		{ id = "TASK-1", title = "Keep", status = "In Progress" },
		{ id = "TASK-1", title = "Keep", delete = true, expected_status = "To Do", confirm_completed = false },
		"Done"
	)
	assert(err ~= nil and string.find(err, "status changed", 1, true) ~= nil and completed == false,
		"any external status change must abort before archiving")

	err, completed = writes.check_archive(
		{ id = "TASK-1", title = "Renamed", status = "To Do" },
		{ id = "TASK-1", title = "Keep", delete = false, expected_status = "To Do" },
		"Done"
	)
	assert(err ~= nil and completed == false, "title mismatch must abort before archiving")
end

-- Same-column reorder planning uses minimal integer updates and rebalances only when needed.
do
	local function mk(id, ord)
		return { id = id, title = id, status = "To Do", ordinal = ord }
	end

	-- Move between tasks with room -> single midpoint edit.
	local updates, err = writes.plan_reorder({ mk("A", 1000), mk("B", 2000), mk("C", 3000) }, "C", "B", "before")
	assert(err == nil and updates and #updates == 1 and updates[1].id == "C" and updates[1].ordinal == 1500,
		"expected single midpoint update to 1500")

	-- Move to top when first ordinal == 1000 -> single edit to 500.
	updates, err = writes.plan_reorder({ mk("A", 1000), mk("B", 2000), mk("C", 3000) }, "C", "A", "before")
	assert(err == nil and updates and #updates == 1 and updates[1].id == "C" and updates[1].ordinal == 500,
		"expected single top update to 500")

	-- Move to bottom -> single edit to prev + 1000.
	updates, err = writes.plan_reorder({ mk("A", 1000), mk("B", 2000), mk("C", 3000) }, "A", "C", "after")
	assert(err == nil and updates and #updates == 1 and updates[1].id == "A" and updates[1].ordinal == 4000,
		"expected single bottom update to 4000")

	-- Adjacent ordinals with no integer gap -> rebalance to clean 1000 steps (only changed tasks emitted).
	updates, err = writes.plan_reorder({ mk("A", 1000), mk("B", 1001), mk("C", 2000) }, "C", "A", "after")
	assert(err == nil and updates and #updates == 1
		and updates[1].id == "B" and updates[1].ordinal == 3000,
		"expected minimal rebalance when no integer gap exists")

	-- Equal ordinals -> rebalance cleanly (A=1000, C=2000 already match targets; only B moves to 3000).
	updates, err = writes.plan_reorder({ mk("A", 1000), mk("B", 1000), mk("C", 2000) }, "C", "B", "before")
	assert(err == nil and updates and #updates == 1
		and updates[1].id == "B" and updates[1].ordinal == 3000,
		"expected rebalance on equal ordinals")

	-- Top ordinal 0 -> rebalance cleanly so no negative ordinal is emitted (B already matches 1000; A moves to 2000).
	updates, err = writes.plan_reorder({ mk("A", 0), mk("B", 1000) }, "B", "A", "before")
	assert(err == nil and updates and #updates == 1
		and updates[1].id == "A" and updates[1].ordinal == 2000,
		"expected rebalance when top ordinal is 0")

	-- Missing ordinals -> rebalance cleanly.
	updates, err = writes.plan_reorder({ mk("A", nil), mk("B", nil) }, "B", "A", "before")
	assert(err == nil and updates and #updates == 2
		and updates[1].id == "B" and updates[1].ordinal == 1000
		and updates[2].id == "A" and updates[2].ordinal == 2000,
		"expected rebalance when ordinals are missing")

	-- No-op when inserting at current position.
	updates, err = writes.plan_reorder({ mk("A", 1000), mk("B", 2000) }, "A", "B", "before")
	assert(err == nil and updates and #updates == 0, "expected no-op reorder")

	-- Stale task / anchor returns error.
	updates, err = writes.plan_reorder({ mk("A", 1000), mk("B", 2000) }, "MISSING", "A", "before")
	assert(updates == nil and err ~= nil, "expected error for missing moved task")
	updates, err = writes.plan_reorder({ mk("A", 1000), mk("B", 2000) }, "A", "MISSING", "after")
	assert(updates == nil and err ~= nil, "expected error for missing anchor task")

	-- Float ordinals parse validly from task-list JSON.
	local parsed = data.tasks('{"schemaVersion":2,"kind":"task-list","tasks":[{"id":"TASK-1","title":"F","status":"To Do","ordinal":1250.5}]}')
	assert(parsed ~= nil and #parsed == 1 and parsed[1].ordinal == 1250.5, "float ordinal should be accepted")
end

-- Milestone parsing, label resolution, grouping, validation, and filter matching.
do
	local active_ms = data.milestones('{"schemaVersion":2,"kind":"milestone-list","milestones":[{"id":"m-0","title":"Release 1.0","dueDate":"2026-06-01","total":2,"doneCount":1,"progress":50,"isCompleted":false}]}', false)
	assert(active_ms ~= nil and #active_ms == 1 and active_ms[1].title == "Release 1.0" and active_ms[1].archived == false)
	local archived_ms = data.milestones('{"schemaVersion":2,"kind":"milestone-list","milestones":[{"id":"m-1","title":"Old Beta","dueDate":null}]}', true)
	assert(archived_ms ~= nil and #archived_ms == 1 and archived_ms[1].archived == true)
	local labels = ms_helpers.label_map(active_ms, archived_ms)
	assert(ms_helpers.display_label("m-0", labels) == "Release 1.0")
	assert(ms_helpers.display_label("m-1", labels) == "Old Beta")
	assert(ms_helpers.display_label("custom-ms", labels) == "custom-ms")

	local sample_tasks = {
		{ id = "TASK-1", title = "Ship v1", status = "To Do", milestone = "m-0" },
		{ id = "TASK-2", title = "Setup CI", status = "Done", milestone = "m-0" },
		{ id = "TASK-3", title = "Legacy item", status = "Done", milestone = "m-1" },
		{ id = "TASK-4", title = "Freeform item", status = "To Do", milestone = "Spike" },
		{ id = "TASK-5", title = "Unassigned ms", status = "To Do" },
	}
	local groups, arch_groups = ms_helpers.group_tasks(active_ms, archived_ms, sample_tasks, "")
	assert(#groups == 3, "expected active + freeform + No milestone groups")
	assert(groups[1].title == "Release 1.0" and #groups[1].tasks == 2 and groups[1].progress == 50)
	assert(groups[2].title == "Spike" and groups[2].freeform == true and #groups[2].tasks == 1)
	assert(groups[3].key == "none" and #groups[3].tasks == 1)
	assert(#arch_groups == 1 and arch_groups[1].title == "Old Beta" and #arch_groups[1].tasks == 1)

	local q_groups = ms_helpers.group_tasks(active_ms, archived_ms, sample_tasks, "release 1.0")
	assert(#q_groups == 1 and q_groups[1].id == "m-0" and #q_groups[1].tasks == 2)

	local mf = filters.empty()
	mf.milestone = "m-0"
	local matched = filters.filter_tasks(sample_tasks, mf, labels)
	assert(#matched == 2)
	local m_opts = filters.build_options({ "To Do", "Done" }, sample_tasks, labels)
	local saw_label = false
	for _, opt in m_opts.milestones do
		if type(opt) == "table" and opt.value == "m-0" and opt.label == "Release 1.0" then
			saw_label = true
		end
	end
	assert(saw_label, "expected milestone filter option to show resolved title")

	local mf_form = ms_helpers.new_form("add")
	local _, _, _, _, err = ms_helpers.validate_form(mf_form)
	assert(err ~= nil, "empty milestone title must fail validation")
	mf_form.title.text = "v2.0"
	mf_form.due_date.text = "2026-13-01"
	_, _, _, _, err = ms_helpers.validate_form(mf_form)
	assert(err ~= nil, "invalid due date must fail validation")
	mf_form.due_date.text = "2026-02-31"
	_, _, _, _, err = ms_helpers.validate_form(mf_form)
	assert(err ~= nil, "Feb 31 must fail calendar validation")
	mf_form.due_date.text = "2026-04-31"
	_, _, _, _, err = ms_helpers.validate_form(mf_form)
	assert(err ~= nil, "Apr 31 must fail calendar validation")
	mf_form.due_date.text = "2026-02-29"
	_, _, _, _, err = ms_helpers.validate_form(mf_form)
	assert(err ~= nil, "non-leap Feb 29 must fail validation")
	mf_form.due_date.text = "2024-02-29"
	local leap_title, _, leap_due, _, leap_err = ms_helpers.validate_form(mf_form)
	assert(leap_err == nil and leap_title == "v2.0" and leap_due == "2024-02-29", "leap Feb 29 should pass")
	mf_form.due_date.text = "2026-08-15"
	local title, _, due, clear_due, ok_err = ms_helpers.validate_form(mf_form)
	assert(ok_err == nil and title == "v2.0" and due == "2026-08-15" and clear_due == false)

	local rename_form = ms_helpers.new_form("rename", active_ms[1])
	rename_form.due_date.text = ""
	local r_title, _, r_due, r_clear, r_err = ms_helpers.validate_form(rename_form)
	assert(r_err == nil and r_title == "Release 1.0" and r_due == nil and r_clear == true)

	-- Milestone precondition checks guard against external rename or archive/restore drift.
	assert(writes.check_milestone_op(active_ms[1], { kind = "archive", id = "m-0", expected_title = "Release 1.0", expected_archived = false }) == nil)
	assert(writes.check_milestone_op(active_ms[1], { kind = "archive", id = "m-0", expected_title = "Renamed", expected_archived = false }) ~= nil)
	assert(writes.check_milestone_op(nil, { kind = "delete", id = "m-1", expected_title = "Old Beta", expected_archived = true }) ~= nil)
	assert(writes.check_milestone_op(archived_ms[1], { kind = "delete", id = "m-1", expected_title = "Old Beta", expected_archived = true }) == nil)
	assert(writes.check_milestone_op(active_ms[1], { kind = "delete", id = "m-0", expected_title = "Release 1.0", expected_archived = true }) ~= nil)
end

-- Flow builder splits dependency chains (Now / 1 step away / Cycle) from Independent tasks,
-- picks the highest-leverage Recommended task with makes_ready, and computes detail dependency_info.
do
	local flow_tasks = data.tasks('{"schemaVersion":2,"kind":"task-list","tasks":['
		.. '{"id":"TASK-1","title":"Base","status":"To Do","dependencies":[]},'
		.. '{"id":"TASK-2","title":"Mid","status":"To Do","dependencies":["TASK-1"]},'
		.. '{"id":"TASK-3","title":"Independent","status":"To Do","dependencies":[]},'
		.. '{"id":"TASK-4","title":"Active","status":"In Progress","dependencies":[]},'
		.. '{"id":"TASK-5","title":"Finished","status":"Done","dependencies":[]}'
		.. ']}')
	assert(flow_tasks ~= nil and #flow_tasks == 5)
	local summary = flow.build_flow(flow_tasks, { "To Do", "In Progress", "Done" })
	assert(summary.ready == 2 and summary.in_progress == 1 and summary.waiting == 1,
		"expected 2 ready, 1 in progress, 1 waiting")
	assert(summary.recommended ~= nil and summary.recommended.task.id == "TASK-1" and summary.recommended.recommended == true)
	assert(#summary.recommended.makes_ready == 1 and summary.recommended.makes_ready[1] == "TASK-2")
	assert(#summary.chain_stages == 2 and summary.chain_stages[1].label == "Now" and summary.chain_stages[2].label == "1 step away")
	assert(summary.chain_stages[1].items[1].task.id == "TASK-1")
	assert(summary.chain_stages[2].items[1].task.id == "TASK-2")
	assert(#summary.independent == 2)

	local blockers, depends_on, blocks = flow.dependency_info("TASK-2", { "TASK-1" }, true, flow_tasks, { "To Do", "In Progress", "Done" })
	assert(#blockers == 1 and blockers[1] == "TASK-1")
	assert(#depends_on == 1 and depends_on[1].id == "TASK-1" and depends_on[1].title == "Base" and depends_on[1].done == false)
	assert(#blocks == 0)

	local _, _, base_blocks = flow.dependency_info("TASK-1", {}, false, flow_tasks, { "To Do", "In Progress", "Done" })
	assert(#base_blocks == 1 and base_blocks[1].id == "TASK-2")

	-- Filtering out a blocker keeps blocked tasks in their true chain depth (1 step away, not Now).
	local vis_summary = flow.build_flow(flow_tasks, { "To Do", "In Progress", "Done" }, { ["task-2"] = true })
	assert(vis_summary.ready == 0 and vis_summary.waiting == 1 and vis_summary.recommended == nil)
	assert(#vis_summary.chain_stages == 1 and vis_summary.chain_stages[1].label == "1 step away")
	assert(#vis_summary.chain_stages[1].items == 1 and vis_summary.chain_stages[1].items[1].task.id == "TASK-2")

	-- makes_ready ignores In Progress dependents and tasks with extra external dependencies.
	local mr_summary = flow.build_flow({
		{ id = "TASK-1", title = "Root", status = "To Do", dependencies = {} },
		{ id = "TASK-2", title = "External blocked", status = "To Do", dependencies = { "TASK-1", "TASK-99" } },
		{ id = "TASK-3", title = "Already active", status = "In Progress", dependencies = { "TASK-1" } },
	}, { "To Do", "In Progress", "Done" })
	assert(mr_summary.recommended ~= nil and mr_summary.recommended.task.id == "TASK-1" and #mr_summary.recommended.makes_ready == 0,
		"makes_ready must not claim In Progress or externally-blocked tasks")

	-- Cycle detection isolates cyclic tasks into Cycle stage and counts them as waiting.
	local cyc_summary = flow.build_flow({
		{ id = "TASK-A", title = "A", status = "To Do", dependencies = { "TASK-B" } },
		{ id = "TASK-B", title = "B", status = "To Do", dependencies = { "TASK-A" } },
	}, { "To Do", "In Progress", "Done" })
	assert(cyc_summary.ready == 0 and cyc_summary.waiting == 2 and #cyc_summary.chain_stages == 1 and cyc_summary.chain_stages[1].is_cycle == true)
	assert(cyc_summary.recommended == nil)
end

-- Drafts, Docs, and Decisions parsers, filters, forms, and preconditions.
do
	local draft_json = tern.json.encode({
		schemaVersion = 2,
		kind = "draft-list",
		drafts = {
			{ id = "DRAFT-1", title = "Try caching", status = "Draft", labels = { "perf" }, acceptanceCriteriaCompleted = 0, acceptanceCriteriaCount = 0 },
		},
	})
	local parsed_drafts = data.drafts(draft_json, false)
	assert(parsed_drafts and #parsed_drafts == 1 and parsed_drafts[1].id == "DRAFT-1" and parsed_drafts[1].archived == false)
	local archived_drafts = data.drafts(draft_json, true)
	assert(archived_drafts and archived_drafts[1].archived == true)
	assert(data.drafts(tern.json.encode({ schemaVersion = 2, kind = "task-list", drafts = {} }), false) == nil)

	local doc_list_json = tern.json.encode({
		schemaVersion = 2,
		kind = "document-list",
		documents = {
			{ id = "doc-1", title = "Architecture", path = "guides/arch.md", labels = { "design" } },
			{ id = "doc-2", title = "Runbook", path = "ops/runbook.md", labels = { "ops" } },
		},
	})
	local parsed_docs = data.documents(doc_list_json, false)
	assert(parsed_docs and #parsed_docs == 2 and parsed_docs[1].id == "doc-1" and parsed_docs[1].archived == false)
	assert(#records.filter_docs(parsed_docs, "design") == 1)
	assert(#records.filter_docs(parsed_docs, "runbook.md") == 1)
	assert(#records.filter_docs(parsed_docs, "missing") == 0)

	local doc_view_json = tern.json.encode({
		schemaVersion = 2,
		kind = "document-view",
		document = { id = "doc-1", title = "Architecture", path = "guides/arch.md", labels = { "design" }, archived = false, content = "# Hello" },
	})
	local doc_detail = data.document_details(doc_view_json, "doc-1")
	assert(doc_detail and doc_detail.content == "# Hello" and doc_detail.archived == false)
	assert(data.document_details(doc_view_json, "doc-999") == nil)

	local dec_list_json = tern.json.encode({
		schemaVersion = 2,
		kind = "decision-list",
		decisions = {
			{ id = "decision-1", title = "Use Luau", status = "proposed" },
			{ id = "decision-2", title = "Use Git", status = "accepted" },
		},
	})
	local parsed_decs = data.decisions(dec_list_json, false)
	assert(parsed_decs and #parsed_decs == 2 and parsed_decs[1].id == "decision-1")
	assert(#records.filter_decisions(parsed_decs, "", "accepted") == 1)
	assert(#records.filter_decisions(parsed_decs, "luau", "") == 1)
	assert(#records.filter_decisions(parsed_decs, "luau", "accepted") == 0)

	local adr_body = "<!-- SECTION:CONTEXT:BEGIN -->\nNeed fast UI\n<!-- SECTION:CONTEXT:END -->\n\n<!-- SECTION:DECISION:BEGIN -->\nUse Tern native blocks\n<!-- SECTION:DECISION:END -->\n\n<!-- SECTION:CONSEQUENCES:BEGIN -->\nTiny bundle\n<!-- SECTION:CONSEQUENCES:END -->"
	assert(records.extract_section(adr_body, "CONTEXT") == "Need fast UI")
	assert(records.extract_section(adr_body, "DECISION") == "Use Tern native blocks")
	assert(records.extract_section(adr_body, "CONSEQUENCES") == "Tiny bundle")
	assert(records.extract_section(adr_body, "ALTERNATIVES") == "")

	local dec_view_json = tern.json.encode({
		schemaVersion = 2,
		kind = "decision-view",
		decision = { id = "decision-1", title = "Use Luau", status = "proposed", archived = false, content = adr_body },
	})
	local dec_detail = data.decision_details(dec_view_json, "decision-1")
	assert(dec_detail and dec_detail.title == "Use Luau")
	assert(data.decision_details(dec_view_json, "decision-2") == nil)

	assert(#records.filter_drafts(parsed_drafts, "perf") == 1)
	assert(#records.filter_drafts(parsed_drafts, "nope") == 0)

	-- Draft form validation
	local df = records.new_draft_form()
	local _, _, _, _, df_err = records.validate_draft_form(df)
	assert(df_err ~= nil)
	df.title = { text = "  Idea  ", cursor = 8 }
	df.labels = { text = "a, b, ", cursor = 6 }
	local dt, _, dl, _, ok_df_err = records.validate_draft_form(df)
	assert(ok_df_err == nil and dt == "Idea" and #dl == 2 and dl[1] == "a" and dl[2] == "b")

	-- Doc form validation (including path traversal rejection and clear_content)
	local docf = records.new_doc_form("create")
	docf.title = { text = "Guide", cursor = 5 }
	docf.path = { text = "../escape", cursor = 9 }
	local _, _, _, _, _, path_err = records.validate_doc_form(docf)
	assert(path_err ~= nil)
	docf.path = { text = "/abs/path", cursor = 9 }
	local _, _, _, _, _, abs_err = records.validate_doc_form(docf)
	assert(abs_err ~= nil)
	local edit_docf = records.new_doc_form("edit", doc_detail)
	edit_docf.content = { text = "   ", cursor = 3 }
	local _, _, _, edit_content, clear_content, edit_err = records.validate_doc_form(edit_docf)
	assert(edit_err == nil and edit_content == nil and clear_content == true)

	-- Decision form validation
	local decf = records.new_decision_form("edit", dec_detail)
	assert(decf.context.text == "Need fast UI" and decf.decision.text == "Use Tern native blocks")
	decf.title = { text = "", cursor = 0 }
	local _, _, _, _, _, dec_err = records.validate_decision_form(decf)
	assert(dec_err ~= nil)

	-- check_record_op preconditions
	assert(writes.check_record_op("decision", nil, "Use Luau", false, "proposed") ~= nil)
	assert(writes.check_record_op("decision", { title = "Renamed", archived = false, status = "proposed" }, "Use Luau", false, "proposed") ~= nil)
	assert(writes.check_record_op("decision", { title = "Use Luau", archived = true, status = "proposed" }, "Use Luau", false, "proposed") ~= nil)
	assert(writes.check_record_op("decision", { title = "Use Luau", archived = false, status = "accepted" }, "Use Luau", false, "proposed") ~= nil)
	assert(writes.check_record_op("decision", { title = "Use Luau", archived = false, status = "proposed" }, "Use Luau", false, "proposed") == nil)
end

-- Search results and statistics parsers.
do
	local search_json = tern.json.encode({
		schemaVersion = 2,
		kind = "search",
		results = {
			{ type = "task", data = { id = "TASK-1", title = "Fix bug", status = "To Do" } },
			{ type = "document", data = { id = "doc-1", title = "Spec" } },
			{ type = "decision", data = { id = "decision-1", title = "Use SQLite", status = "proposed" } },
		},
	})
	local sres = data.search_results(search_json)
	assert(sres and #sres == 3 and sres[1].type == "task" and sres[2].type == "document" and sres[3].type == "decision")
	assert(data.search_results(tern.json.encode({ schemaVersion = 2, kind = "wrong", results = {} })) == nil)
	assert(data.search_results(tern.json.encode({ schemaVersion = 2, kind = "search", results = { { type = "bogus", data = { id = "x", title = "y" } } } })) == nil)

	local stats_json = tern.json.encode({
		schemaVersion = 2,
		kind = "statistics",
		summary = { totalTasks = 5, openTasks = 3, readyCount = 2, inProgressCount = 1, blockedCount = 1, waitingOnHumanCount = 2, completionPercentage = 40 },
		waiting = { total = 2, openQuestionsCount = 1, proposedDecisionsCount = 1, draftCount = 0, questions = { { id = "TASK-1", body = "Which?" } }, decisions = { { id = "decision-1", title = "DB", status = "proposed" } }, drafts = {} },
		bottlenecks = { unblockers = { total = 1, items = { { id = "TASK-1", title = "Base" } } } },
		distributions = { statusOrder = { "To Do", "Done" }, statusCounts = { ["To Do"] = 3, Done = 2 }, priorityOrder = { "high" }, priorityCounts = { high = 1 } },
		rigor = { acceptanceCriteria = { checked = 1, total = 2, percentage = 50 }, definitionOfDone = { checked = 0, total = 0, percentage = 0 } },
	})
	local st = data.statistics(stats_json)
	assert(st and st.summary.openTasks == 3 and st.summary.waitingOnHumanCount == 2 and st.waiting.openQuestionsCount == 1)
	assert(st.bottlenecks.unblockers.total == 1 and st.rigor.acceptanceCriteria.percentage == 50)
	assert(data.statistics(tern.json.encode({ schemaVersion = 2, kind = "task-list" })) == nil)
end

-- v0.3: Markdown parser, config parser, workspace parser, trends & timings.
do
	local blocks = markdown.parse_blocks("# Title\n\nHello **world** and `code`\n- Item 1\n1. Step 1\n> Note\n```lua\nlocal x = 1\n```")
	assert(#blocks == 6)
	assert(blocks[1].kind == "heading" and blocks[1].level == 1 and blocks[1].text == "Title")
	assert(blocks[2].kind == "paragraph")
	assert(blocks[3].kind == "bullet" and blocks[3].text == "Item 1")
	assert(blocks[4].kind == "ordered" and blocks[4].marker == "1." and blocks[4].text == "Step 1")
	assert(blocks[5].kind == "quote" and blocks[5].text == "Note")
	assert(blocks[6].kind == "code" and blocks[6].text == "local x = 1")

	local inline = markdown.parse_inline("Use `foo` and **bar** or [Docs](https://example.com)!")
	assert(#inline == 7 and inline[2].kind == "code" and inline[2].text == "foo" and inline[4].kind == "bold" and inline[4].text == "bar")
	assert(inline[6].kind == "link" and inline[6].text == "Docs" and inline[6].url == "https://example.com")

	local stray = markdown.parse_inline("See [WIP] and [Guide](https://example.org) with ` unclosed and **bold**")
	local saw_link, saw_bold = false, false
	for _, part in stray do
		if part.kind == "link" and part.text == "Guide" and part.url == "https://example.org" then saw_link = true end
		if part.kind == "bold" and part.text == "bold" then saw_bold = true end
	end
	assert(saw_link and saw_bold, "unmatched [ or ` must not swallow later inline tokens")

	local cfg = data.parse_config("Configuration:\n  projectName: demo\n  defaultStatus: To Do\n  zeroPaddedIds: 3\n")
	assert(#cfg == 3 and cfg[1].key == "projectName" and cfg[1].value == "demo" and cfg[3].value == "3")

	local ws = data.workspace_projects(tern.json.encode({
		schemaVersion = 2,
		kind = "workspace-list",
		projects = { { key = "api", name = "API", path = "packages/api", taskCount = 4 } },
	}))
	assert(ws and #ws == 1 and ws[1].key == "api" and ws[1].taskCount == 4)
	assert(data.workspace_projects(tern.json.encode({ schemaVersion = 2, kind = "wrong", projects = {} })) == nil)

	local st2 = data.statistics(tern.json.encode({
		schemaVersion = 2,
		kind = "statistics",
		summary = { totalTasks = 2 },
		trends = { createdInWindow = 2, completedInWindow = 1, avgCompletedPerWeek = 1, weeklySeries = { { label = "12-21", created = 2, completed = 1, netDelta = 1, cumulativeOpen = 1 } } },
		timings = { activeWipAge = { count = 1, averageDays = 2.5, medianDays = 2.5, p85Days = 2.5 } },
	}))
	assert(st2 and st2.trends.createdInWindow == 2 and #st2.trends.weeklySeries == 1 and st2.timings.activeWipAge.averageDays == 2.5)
end

do
	local cal = require("../src/backlog-calendar")
	assert(cal.is_leap_year(2024) == true and cal.is_leap_year(2026) == false and cal.is_leap_year(2000) == true and cal.is_leap_year(1900) == false)
	assert(cal.days_in_month(2024, 2) == 29 and cal.days_in_month(2026, 2) == 28 and cal.days_in_month(2026, 4) == 30)
	local y1, m1 = cal.shift_month(2026, 12, 1)
	assert(y1 == 2027 and m1 == 1)
	local y2, m2 = cal.shift_month(2026, 1, -1)
	assert(y2 == 2025 and m2 == 12)
	assert(cal.weekday_mon(1970, 1, 1) == 4, "1970-01-01 must be Thursday")
	assert(cal.weekday_mon(2026, 12, 27) == 7, "2026-12-27 must be Sunday")
	assert(cal.extract_date("2026-12-05") == "2026-12-05")
	assert(cal.extract_date("2026-02-30") == nil, "invalid calendar date rejected")
	assert(cal.extract_date("2026-02-30T10:00:00Z") == nil, "invalid ISO calendar date rejected")
	assert(cal.extract_date("2026-12-05T25:00:00Z") == nil, "invalid ISO time rejected")
	local iso_ok = cal.extract_date("2026-12-05T12:00:00Z")
	assert(iso_ok ~= nil and string.match(iso_ok, "^%d%d%d%d%-%d%d%-%d%d$"), "valid ISO date parsed")
	local md_h = markdown.parse_blocks("##### Deep `heading`\n###### Level six")
	assert(#md_h == 2 and md_h[1].kind == "heading" and md_h[1].level == 5 and md_h[2].kind == "heading" and md_h[2].level == 6)
	local md_h_inline = markdown.parse_inline(md_h[1].text)
	assert(md_h_inline[2] and md_h_inline[2].kind == "code" and md_h_inline[2].text == "heading")
	assert(cal.is_overdue("2026-12-20", "2026-12-27", false) == true)
	assert(cal.is_overdue("2026-12-20", "2026-12-27", true) == false)
	assert(cal.is_overdue("2026-12-27", "2026-12-27", false) == false)

	local grid = cal.build_month(2026, 12, "2026-12-27", {
		{ id = "TASK-2", title = "Low", status = "To Do", priority = "low", dueDate = "2026-12-15" },
		{ id = "TASK-1", title = "High", status = "To Do", priority = "high", dueDate = "2026-12-15" },
		{ id = "TASK-3", title = "Undated", status = "To Do" },
		{ id = "TASK-4", title = "Next", status = "To Do", dueDate = "2027-01-02" },
	}, {
		{ id = "m-0", title = "v1.0", dueDate = "2026-12-20" },
		{ id = "m-1", title = "Old", dueDate = "2026-12-10", archived = true },
	}, "due")
	assert(grid.label == "December 2026")
	assert(grid.dated_count == 2)
	assert(#grid.undated_tasks == 1 and grid.undated_tasks[1].id == "TASK-3")
	local found_15, found_20, found_10, found_today = nil, nil, nil, nil
	for _, w in grid.weeks do
		assert(#w == 7)
		for _, d in w do
			if d.date == "2026-12-15" then found_15 = d end
			if d.date == "2026-12-20" then found_20 = d end
			if d.date == "2026-12-10" then found_10 = d end
			if d.is_today then found_today = d end
		end
	end
	assert(found_15 and #found_15.tasks == 2 and found_15.tasks[1].id == "TASK-1", "sorted by priority")
	assert(found_20 and #found_20.milestones == 1 and found_20.milestones[1].id == "m-0")
	assert(found_10 and #found_10.milestones == 0, "archived milestones excluded")
	assert(found_today and found_today.date == "2026-12-27")
end

do
	local paths = require("../src/backlog-path")
	assert(paths.is_absolute("/Users/zero/repo", false) == true)
	assert(paths.is_absolute("C:\\Users\\zero\\repo", false) == false)
	assert(paths.is_absolute("C:\\Users\\zero\\repo", true) == true)
	assert(paths.is_absolute("c:/Users/zero/repo", true) == true)
	assert(paths.is_windows_path("\\\\?\\C:\\Users\\zero\\repo", false) == true)
	assert(paths.is_windows_path("\\\\?\\UNC\\server\\share\\repo", false) == true)
	assert(paths.is_windows_path("//Users/zero/repo", false) == false)
	assert(paths.is_absolute("\\\\?\\C:\\Users\\zero\\repo", true) == true)
	assert(paths.is_absolute("\\\\server\\share\\repo", true) == true)
	assert(paths.is_absolute("//server/share/repo", true) == true)
	assert(paths.is_absolute("C:relative", true) == false)
	assert(paths.is_absolute("relative/path", true) == false)
	assert(paths.is_absolute("/usr/local/bin", true) == false)
	assert(paths.is_absolute("", true) == false)
	assert(paths.is_absolute(nil, true) == false)

	assert(paths.normalize("C:\\Users\\Zero\\Repo\\\r\n", true) == "c:/Users/Zero/Repo")
	assert(paths.normalize("\\\\?\\C:\\Users\\Zero\\Repo\\", true) == "c:/Users/Zero/Repo")
	assert(paths.normalize("\\\\?\\UNC\\server\\share\\repo\\", true) == "//server/share/repo")
	assert(paths.normalize("C:\\", true) == "c:/")
	assert(paths.normalize("/Users/zero/repo/\n", false) == "/Users/zero/repo")
	assert(paths.normalize("/", false) == "/")

	assert(paths.same_path("C:\\Users\\Zero\\Repo", "c:/users/zero/repo/", true) == true)
	assert(paths.same_path("\\\\?\\C:\\Users\\Zero\\Repo", "c:/users/zero/repo", true) == true)
	assert(paths.same_path("/Users/Zero/Repo", "/Users/zero/repo", false) == false)
	assert(paths.same_path("//Users/Zero/Repo", "//Users/zero/repo", false) == false, "POSIX // paths stay case-sensitive")

	assert(paths.is_inside("C:\\Repo", "c:/repo/sub/dir", true) == true)
	assert(paths.is_inside("C:\\Repo", "C:\\Repo2\\sub", true) == false)
	assert(paths.is_inside("C:\\", "C:\\Repo", true) == true)
	assert(paths.is_inside("/repo", "/repo/sub", false) == true)
	assert(paths.is_inside("/repo", "/repo2/sub", false) == false)
	assert(paths.is_inside("/", "/repo", false) == true)

	assert(paths.parent_dir("C:\\Users\\Zero", true) == "c:/Users")
	assert(paths.parent_dir("C:\\Users", true) == "c:/")
	assert(paths.parent_dir("C:\\", true) == nil)
	assert(paths.parent_dir("\\\\server\\share\\repo", true) == "//server/share")
	assert(paths.parent_dir("\\\\server\\share", true) == nil)
	assert(paths.parent_dir("/Users/zero", false) == "/Users")
	assert(paths.parent_dir("/Users", false) == "/")
	assert(paths.parent_dir("/", false) == nil)

	assert(paths.join("C:\\Repo\\", "backlog\\tasks\\t-1.md", true) == "c:/Repo/backlog/tasks/t-1.md")
	assert(paths.join("C:\\", "repo", true) == "c:/repo")
	assert(paths.join("/repo/", "backlog/tasks/t-1.md", false) == "/repo/backlog/tasks/t-1.md")

	assert(paths.is_safe_relative("backlog/tasks/task-1.md") == true)
	assert(paths.is_safe_relative("guides\\intro") == true)
	assert(paths.is_safe_relative("..\\secret") == false)
	assert(paths.is_safe_relative("a/../b") == false)
	assert(paths.is_safe_relative("C:\\abs\\file") == false)
	assert(paths.is_safe_relative("C:rel") == false)
	assert(paths.is_safe_relative("/abs/file") == false)
	assert(paths.is_safe_relative("") == false)

	assert(paths.pwd_command(true)[1] == "powershell.exe")
	assert(string.find(paths.pwd_command(true)[5], "ErrorActionPreference = 'Stop'", 1, true) ~= nil)
	assert(string.find(paths.pwd_command(true)[5], "LinkType", 1, true) ~= nil)
	assert(paths.pwd_command(false)[1] == "/bin/pwd")
	local sym_cmd = paths.check_not_symlink_command("C:\\it's\\file.md", true)
	assert(sym_cmd[1] == "powershell.exe")
	assert(string.find(sym_cmd[5], "ErrorActionPreference = 'Stop'", 1, true) ~= nil, "fails closed on Get-Item errors")
	assert(string.find(sym_cmd[5], "null -eq $i", 1, true) ~= nil, "exits non-zero when item missing")
	assert(string.find(sym_cmd[5], "it''s", 1, true) ~= nil, "escapes single quotes for PowerShell")
	assert(paths.check_not_symlink_command("/repo/file.md", false)[1] == "/bin/test")

	local fake_env = function(name: string): string?
		if name == "APPDATA" then return "C:\\Users\\z\\AppData\\Roaming" end
		if name == "Path" then return '"C:\\Program Files\\nodejs";/usr/local/bin;relative\\dir;D:\\tools\\' end
		return nil
	end
	local cands = paths.windows_candidates(fake_env)
	assert(table.find(cands, "C:\\Users\\z\\AppData\\Roaming\\npm\\backlog.cmd") ~= nil)
	assert(table.find(cands, "C:\\Program Files\\nodejs\\backlog.cmd") ~= nil, "strips quotes and reads Path")
	assert(table.find(cands, "D:\\tools\\backlog.bat") ~= nil)
	assert(table.find(cands, "/usr/local/bin/backlog.exe") == nil, "ignores POSIX entries in Windows PATH")

	local parsed_where = paths.parse_where_output("C:\\repo\\backlog.exe\r\nC:\\Users\\z\\AppData\\Roaming\\npm\\backlog\r\nC:\\Users\\z\\AppData\\Roaming\\npm\\backlog.cmd\r\n", "C:\\repo")
	assert(#parsed_where == 1 and parsed_where[1] == "C:\\Users\\z\\AppData\\Roaming\\npm\\backlog.cmd", "skips repo-local and extensionless shims")
end

do
	local f = filters.empty()
	f.waiting_only = true
	assert(filters.is_active(f) == true)
	assert(filters.matches({ id = "TASK-1", title = "Q", status = "To Do", openQuestionCount = 1 }, f, nil, "2026-12-28") == true)
	assert(filters.matches({ id = "TASK-2", title = "No Q", status = "To Do", openQuestionCount = 0 }, f, nil, "2026-12-28") == false)
	filters.reset(f)
	assert(filters.is_active(f) == false)

	f.overdue_only = true
	assert(filters.matches({ id = "TASK-1", title = "Late", status = "To Do", dueDate = "2026-12-20" }, f, nil, "2026-12-28") == true)
	assert(filters.matches({ id = "TASK-2", title = "Done", status = "Done", dueDate = "2026-12-20" }, f, nil, "2026-12-28") == false)
	assert(filters.matches({ id = "TASK-3", title = "Today", status = "To Do", dueDate = "2026-12-28" }, f, nil, "2026-12-28") == false)
	filters.reset(f)

	f.blocked_only = true
	assert(filters.matches({ id = "TASK-1", title = "Blk", status = "To Do", isBlocked = true }, f, nil, "2026-12-28") == true)
	assert(filters.matches({ id = "TASK-2", title = "Ok", status = "To Do", isBlocked = false }, f, nil, "2026-12-28") == false)

	assert(data.config_spec("autoCommit") ~= nil and data.config_spec("autoCommit").kind == "bool")
	assert(data.config_spec("taskPrefix") == nil)
	local bv, berr = data.validate_config_value("autoCommit", "TRUE")
	assert(bv == "true" and berr == nil)
	local _, berr2 = data.validate_config_value("autoCommit", "maybe")
	assert(berr2 ~= nil)
	local _, perr = data.validate_config_value("defaultPort", "70000")
	assert(perr ~= nil)
	local pv, perr2 = data.validate_config_value("defaultPort", "6420")
	assert(pv == "6420" and perr2 == nil)
	local sv, serr = data.validate_config_value("defaultStatus", "in progress", { "To Do", "In Progress", "Done" })
	assert(sv == "In Progress" and serr == nil)
	local _, rerr = data.validate_config_value("statuses", "[]")
	assert(rerr ~= nil)
end

do
	local cal = require("../src/backlog-calendar")
	assert(cal.shift_days("2026-12-28", 7) == "2027-01-04")
	assert(cal.shift_days("2027-01-04", -7) == "2026-12-28")
	assert(cal.shift_days("2024-02-28", 1) == "2024-02-29", "leap year day")
	assert(cal.shift_days("2024-02-29", 1) == "2024-03-01")
	assert(cal.shift_days("2026-02-28", 1) == "2026-03-01", "non-leap year")

	local wk_same = cal.build_week("2026-12-16", "2026-12-16", {
		{ id = "TASK-1", title = "Wed", status = "To Do", dueDate = "2026-12-16" },
		{ id = "TASK-2", title = "Other week", status = "To Do", dueDate = "2026-12-28" },
	}, {}, "due")
	assert(wk_same.label == "14–20 Dec 2026", "got: " .. wk_same.label)
	assert(#wk_same.weeks == 1 and #wk_same.weeks[1] == 7)
	assert(wk_same.dated_count == 1)

	local wk_cross = cal.build_week("2026-12-30", "2026-12-28", {
		{ id = "TASK-1", title = "Mon", status = "To Do", dueDate = "2026-12-28" },
		{ id = "TASK-2", title = "Sun", status = "To Do", dueDate = "2027-01-03" },
	}, {}, "due")
	assert(wk_cross.label == "28 Dec 2026 – 3 Jan 2027", "got: " .. wk_cross.label)
	assert(wk_cross.dated_count == 2)

	local wk_month = cal.build_week("2026-12-02", "2026-12-02", {}, {}, "due")
	assert(wk_month.label == "30 Nov – 6 Dec 2026", "got: " .. wk_month.label)

	local ws2 = data.workspace_projects(tern.json.encode({
		schemaVersion = 2,
		kind = "workspace-list",
		projects = {
			{ id = ".", name = "proj-a", path = "/tmp/a", openTasks = 3 },
			{ id = "b", name = "proj-b", path = "/tmp/b", openTasks = 1, taskCount = 5 },
		},
	}))
	assert(ws2 and #ws2 == 2 and ws2[1].taskCount == 3 and ws2[2].taskCount == 5, "openTasks fallback with taskCount precedence")

	assert(data.envelope('{"schemaVersion":3,"kind":"statistics"}', "statistics") ~= nil, "accepts schemaVersion 3")
	assert(data.envelope('{"schemaVersion":2,"kind":"statistics"}', "statistics") ~= nil, "accepts schemaVersion 2")
	assert(data.envelope('{"schemaVersion":1,"kind":"statistics"}', "statistics") == nil, "rejects schemaVersion 1")
	assert(data.envelope('{"schemaVersion":99,"kind":"statistics"}', "statistics") == nil, "rejects unknown schemaVersion")

	assert(data.supports_revision("2.1.1") == true)
	assert(data.supports_revision("2.1.0") == false)
	assert(data.supports_revision("2.0.6") == false)
	assert(data.supports_revision("3.0.0") == true)
	assert(data.supports_revision(nil) == false)
	assert(data.supports_multi_answer("2.1.0") == true)
	assert(data.supports_multi_answer("2.1.1") == true)
	assert(data.supports_multi_answer("2.0.6") == false)

	local st3 = data.statistics(tern.json.encode({
		schemaVersion = 3,
		kind = "statistics",
		summary = { totalTasks = 1 },
		delivery = {
			milestones = { { id = "m-0", title = "Rel 1", total = 2, done = 1, progressPercentage = 50 } },
			unassignedMilestoneOpenCount = 1,
			epics = { { id = "TASK-1", title = "Epic", progressPercentage = 50 } },
		},
		records = {
			documents = { total = 2, active = 1, archived = 1 },
			decisions = { total = 3, active = 2, archived = 1, byStatus = { accepted = 2 } },
		},
	}))
	assert(st3 and st3.delivery and #st3.delivery.milestones == 1 and #st3.delivery.epics == 1)
	assert(st3 and st3.records and st3.records.documents.active == 1 and st3.records.decisions.byStatus.accepted == 2)

	local linked_ms = data.milestones(tern.json.encode({
		schemaVersion = 3,
		kind = "milestone-list",
		milestones = {
			{ id = "m-0", title = "Rel 1", linkedMilestones = { { project = "api", projectName = "API", total = 3, doneCount = 1 } } },
		},
	}), false)
	assert(linked_ms and #linked_ms == 1 and linked_ms[1].linkedMilestones and #linked_ms[1].linkedMilestones == 1)

	local ms_mod = require("../src/backlog-milestone")
	local mf = ms_mod.new_form("add")
	mf.title = { text = "Release 2", cursor = 9 }
	mf.link_projects = { text = " web, api, WEB ", cursor = 15 }
	local mt, _, _, _, merr, mlinks = ms_mod.validate_form(mf)
	assert(mt == "Release 2" and merr == nil and mlinks and #mlinks == 2 and mlinks[1] == "web" and mlinks[2] == "api")
end

-- Form field search & suggestions (labels, assignees, milestone, dependencies, parentTaskId)
do
	local sources = forms.make_suggest_sources(
		{ "core", "ui", "backend", "docs" },
		{ "@Mihai", "@Alice", "@Bob" },
		{
			{ id = "m-0", title = "v1.0 Launch", archived = false },
			{ id = "m-1", title = "Polish Pass", archived = false },
		},
		{
			{ id = "TASK-1", title = "Seed task", status = "To Do", labels = {}, assignees = {}, dependencies = {}, acceptanceCriteria = {}, definitionOfDone = {} },
			{ id = "TASK-2", title = "Build auth", status = "In Progress", labels = {}, assignees = {}, dependencies = {}, acceptanceCriteria = {}, definitionOfDone = {} },
			{ id = "TASK-3", title = "Ship docs", status = "Done", labels = {}, assignees = {}, dependencies = {}, acceptanceCriteria = {}, definitionOfDone = {} },
		},
		{
			{ id = "TASK-3", title = "Ship docs", status = "Done", labels = {}, assignees = {}, dependencies = {}, acceptanceCriteria = {}, definitionOfDone = {} },
			{ id = "TASK-4", title = "Archived setup", status = "Done", labels = {}, assignees = {}, dependencies = {}, acceptanceCriteria = {}, definitionOfDone = {} },
		},
		"TASK-1"
	)
	assert(#sources.tasks == 4, "make_suggest_sources should deduplicate tasks by id")

	-- token_at_cursor on multi-value comma list
	local q1, s1, e1, used1 = forms.token_at_cursor("core, ba, docs", 7, true)
	assert(q1 == "ba" and s1 == 5 and e1 == 8 and used1.core and used1.docs and not used1.ba)

	-- Labels excludes already used tokens and ranks prefix first
	local ld = { text = "core, u", cursor = 7 }
	local ls, lq = forms.build_suggestions("labels", ld, sources)
	assert(lq == "u" and #ls == 1 and ls[1].value == "ui")
	forms.apply_suggestion(ld, "ui", true)
	assert(ld.text == "core, ui" and ld.cursor == 8)

	-- Middle comma token replacement preserves surrounding tokens
	local md = { text = "core, b, docs", cursor = 7 }
	forms.apply_suggestion(md, "backend", true)
	assert(md.text == "core, backend, docs")

	-- Assignees matches with or without leading '@'
	local ad = { text = "mi", cursor = 2 }
	local as = forms.build_suggestions("assignees", ad, sources)
	assert(#as == 1 and as[1].value == "@Mihai")
	local ad2 = { text = "@al", cursor = 3 }
	local as2 = forms.build_suggestions("assignees", ad2, sources)
	assert(#as2 == 1 and as2[1].value == "@Alice")
	forms.apply_suggestion(ad2, "@Alice", true)
	assert(ad2.text == "@Alice")
	local ad_bare = { text = "Mihai, ", cursor = 7 }
	local as_bare = forms.build_suggestions("assignees", ad_bare, sources)
	assert(#as_bare == 2 and as_bare[1].value == "@Alice" and as_bare[2].value == "@Bob")

	-- Milestone matches by title or ID, replaces whole field
	local msd = { text = "launch", cursor = 6 }
	local mss = forms.build_suggestions("milestone", msd, sources)
	assert(#mss == 1 and mss[1].value == "m-0" and mss[1].label == "v1.0 Launch")
	forms.apply_suggestion(msd, "m-0", false)
	assert(msd.text == "m-0" and msd.cursor == 3)

	-- Dependencies excludes self (TASK-1) and already-entered TASK-2
	local dd = { text = "TASK-2, ", cursor = 8 }
	local ds = forms.build_suggestions("dependencies", dd, sources)
	assert(#ds == 2 and ds[1].value == "TASK-3" and ds[2].value == "TASK-4")
	forms.apply_suggestion(dd, "TASK-3", true)
	assert(dd.text == "TASK-2, TASK-3")

	-- Non-matching query returns empty list
	local none, nq = forms.build_suggestions("milestone", { text = "nonexistent", cursor = 11 }, sources)
	assert(#none == 0 and nq == "nonexistent")

	-- Browse mode on untouched existing single-value field shows all milestones
	local mbd = { text = "m-0", cursor = 3 }
	local mbs, mbq, mbapp = forms.build_suggestions("milestone", mbd, sources, true)
	assert(#mbs == 2 and mbq == "" and mbapp == false)

	-- Browse mode on untouched existing multi-value field hides already-set tokens and appends on pick
	local lbd = { text = "core, ui", cursor = 8 }
	local lbs, lbq, lbapp = forms.build_suggestions("labels", lbd, sources, true)
	assert(#lbs == 2 and lbq == "" and lbapp == true and lbs[1].value == "backend")
	forms.apply_suggestion(lbd, lbs[1].value, true, lbapp)
	assert(lbd.text == "core, ui, backend")
end

return true

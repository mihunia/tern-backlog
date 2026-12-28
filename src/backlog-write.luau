--!strict

local data = require("./backlog-data")
local paths = require("./backlog-path")

export type Move = { id: string, title: string, from: string, to: string, force: boolean? }
export type Reorder = {
	id: string,
	title: string,
	status: string,
	anchor_id: string,
	placement: "before" | "after",
}
export type OrdinalUpdate = { id: string, ordinal: number }
export type Create = { title: string, status: string?, options: { string } }
export type MilestoneOp = {
	kind: "add" | "rename" | "archive" | "remove" | "restore" | "delete",
	id: string?,
	title: string?,
	expected_title: string?,
	expected_archived: boolean?,
	description: string?,
	due_date: string?,
	clear_due_date: boolean?,
	link_projects: { string }?,
	task_handling: ("clear" | "keep" | "reassign")?,
	reassign_to: string?,
}
export type Archive = {
	id: string,
	title: string,
	delete: boolean?,
	expected_status: string?,
	confirm_completed: boolean?,
}
export type FailureKind = "stale-task" | "question-uncertain" | "write-uncertain" | "edit-unverified" | "partial-save"
export type Edit = {
	id: string,
	prepare: ((data.Details, string?) -> ({ string }?, string?, string?, { string }?))?,
	milestone: string?,
	question: string?,
	before_question: ((data.Details) -> ())?,
}
type Finish = (string?, FailureKind?, data.Details?, boolean?) -> ()
export type DraftOp = {
	kind: "create" | "promote" | "archive" | "restore" | "delete",
	id: string?,
	title: string?,
	expected_title: string?,
	expected_archived: boolean?,
	description: string?,
	labels: { string }?,
	assignees: { string }?,
}
export type DocOp = {
	kind: "create" | "edit" | "archive" | "restore" | "delete",
	id: string?,
	title: string?,
	expected_title: string?,
	expected_archived: boolean?,
	expected_revision: string?,
	path: string?,
	labels: { string }?,
	clear_labels: boolean?,
	content: string?,
	clear_content: boolean?,
}
export type DecisionOp = {
	kind: "create" | "edit" | "accept" | "reject" | "supersede" | "archive" | "restore" | "delete",
	id: string?,
	title: string?,
	with_id: string?,
	expected_title: string?,
	expected_archived: boolean?,
	expected_status: string?,
	expected_revision: string?,
	status: string?,
	context: string?,
	decision: string?,
	consequences: string?,
	alternatives: string?,
}
export type AnswerOp = {
	id: string,
	number: number,
	answer: string,
	author: string?,
}
export type PromoteAnswerOp = {
	id: string,
	number: number,
	answer_number: number?,
}
export type DemoteOp = {
	id: string,
	expected_title: string,
	expected_status: string?,
}
export type DoctorFix = {
	on_output: (boolean, string) -> (),
}
export type ConfigOp = {
	config_key: string,
	value: string,
}
export type Request = {
	key: string,
	extra_keys: { string }?,
	executable: string,
	supports_revision: boolean?,
	create: Create?,
	edit: Edit?,
	move: Move?,
	reorder: Reorder?,
	archive: Archive?,
	doctor_fix: DoctorFix?,
	config_op: ConfigOp?,
	answer_op: AnswerOp?,
	promote_answer_op: PromoteAnswerOp?,
	demote_op: DemoteOp?,
	milestone_op: MilestoneOp?,
	draft_op: DraftOp?,
	doc_op: DocOp?,
	decision_op: DecisionOp?,
	finish: Finish,
}
type Queue = { requests: { Request }, pending: { [string]: boolean } }
local queues: { [string]: Queue } = {}
local REOPEN = "The project directory could not be verified. Reopen Backlog Board from the intended project root."

local function process(root: string, argv: { string }, done: (ProcessResult) -> (), fail: (string) -> ())
	local ok, err = pcall(tern.process.run, argv, { cwd = root, timeout_ms = 10000 }, done)
	if not ok then
		fail("Could not start " .. argv[1] .. ". " .. tostring(err))
	end
end

local function diagnostic(result: ProcessResult): string
	local text = data.trim(result.stderr)
	if text == "" then
		text = data.trim(result.stdout)
	end
	return if text ~= "" then string.sub(text, 1, 1000) else "Backlog.md exited with status " .. tostring(result.status) .. "."
end

local function inside(root: string, path: string): boolean
	return paths.is_inside(root, path)
end

local function check_record_op(
	label: string,
	entry: any,
	expected_title: string?,
	expected_archived: boolean?,
	expected_status: string?
): string?
	if type(entry) ~= "table" then
		return "This " .. label .. " changed or moved since you opened confirmation. Refresh and try again."
	end
	if expected_title ~= nil and entry.title ~= expected_title then
		return "This " .. label .. " was renamed to \"" .. tostring(entry.title) .. "\". Refresh and try again."
	end
	if expected_archived ~= nil and (entry.archived == true) ~= expected_archived then
		return "This " .. label .. " moved between active and archived. Refresh and try again."
	end
	if expected_status ~= nil and (type(entry.status) ~= "string" or string.lower(entry.status) ~= string.lower(expected_status)) then
		return "This " .. label .. " status changed to \"" .. tostring(entry.status) .. "\". Refresh and try again."
	end
	return nil
end

local function check_milestone_op(entry: data.Milestone?, op: MilestoneOp): string?
	if op.kind == "add" then
		return nil
	end
	if not entry then
		return "This milestone changed or moved since you opened confirmation. Refresh and try again."
	end
	if op.expected_title ~= nil and entry.title ~= op.expected_title then
		return "This milestone was renamed to \"" .. entry.title .. "\". Refresh and try again."
	end
	if op.expected_archived ~= nil and (entry.archived == true) ~= op.expected_archived then
		return "This milestone moved between active and archived. Refresh and try again."
	end
	return nil
end

local function check_archive(task: any, archive: Archive, final_status: string?): (string?, boolean)
	if type(task) ~= "table" or task.title ~= archive.title then
		return "The task changed. Check the refreshed board before removing it.", false
	end
	local status = task.status
	local is_completed = final_status ~= nil and type(status) == "string"
		and string.lower(status) == string.lower(final_status)
	if archive.expected_status ~= nil and (type(status) ~= "string"
		or string.lower(status) ~= string.lower(archive.expected_status))
	then
		if archive.delete and is_completed and not archive.confirm_completed then
			return "This task moved to " .. tostring(status) .. " after you opened confirmation. Refresh and confirm permanent deletion of completed history.", false
		end
		return "The task status changed to " .. tostring(status) .. ". Check the refreshed board before removing it.", false
	end
	if archive.delete and is_completed and not archive.confirm_completed then
		return "This task is completed. Refresh and confirm permanent deletion of completed history.", false
	end
	return nil, is_completed
end

local function valid_ordinal(value: any): boolean
	return type(value) == "number" and value >= 0 and value == value and value < math.huge
end

local function plan_reorder(
	column_tasks: { data.Task },
	moved_id: string,
	anchor_id: string,
	placement: "before" | "after"
): ({ OrdinalUpdate }?, string?)
	local moved_index: number? = nil
	local moved_task: data.Task? = nil
	local anchor_exists = false
	for index, task in column_tasks do
		if task.id == moved_id then
			moved_index = index
			moved_task = task
		end
		if task.id == anchor_id then
			anchor_exists = true
		end
	end
	if not moved_index or not moved_task then
		return nil, "The task changed. Check the refreshed board before reordering it."
	end
	if not anchor_exists then
		return nil, "The target task changed. Check the refreshed board before reordering it."
	end
	if moved_id == anchor_id then
		return {}, nil
	end

	local next_order: { data.Task } = {}
	local anchor_pos: number? = nil
	for _, task in column_tasks do
		if task.id ~= moved_id then
			table.insert(next_order, task)
			if task.id == anchor_id then
				anchor_pos = #next_order
			end
		end
	end
	if not anchor_pos then
		return nil, "The target task changed. Check the refreshed board before reordering it."
	end
	local insert_at = if placement == "before" then anchor_pos else anchor_pos + 1
	table.insert(next_order, insert_at, moved_task)
	if insert_at == moved_index then
		return {}, nil
	end

	local prev = next_order[insert_at - 1]
	local nxt = next_order[insert_at + 1]
	if prev and nxt then
		if valid_ordinal(prev.ordinal) and valid_ordinal(nxt.ordinal) then
			local prev_ord = prev.ordinal :: number
			local next_ord = nxt.ordinal :: number
			if next_ord - prev_ord >= 2 then
				local candidate = math.floor((prev_ord + next_ord) / 2)
				if candidate > prev_ord and candidate < next_ord then
					return { { id = moved_id, ordinal = candidate } }, nil
				end
			end
		end
	elseif not prev and nxt then
		if valid_ordinal(nxt.ordinal) then
			local next_ord = nxt.ordinal :: number
			if next_ord > 1000 then
				return { { id = moved_id, ordinal = math.floor(next_ord - 1000) } }, nil
			elseif next_ord >= 2 then
				return { { id = moved_id, ordinal = math.floor(next_ord / 2) } }, nil
			end
		end
	elseif prev and not nxt then
		if valid_ordinal(prev.ordinal) then
			local prev_ord = prev.ordinal :: number
			local candidate = math.floor(prev_ord) + 1000
			if candidate > prev_ord then
				return { { id = moved_id, ordinal = candidate } }, nil
			end
		end
	end

	local updates: { OrdinalUpdate } = {}
	for index, task in next_order do
		local target = index * 1000
		if task.ordinal ~= target then
			table.insert(updates, { id = task.id, ordinal = target })
		end
	end
	return updates, nil
end

local function perform(root: string, request: Request, finish: Finish)
	local executable = request.executable
	local function read(args: { string }, accept: (string) -> (), fail_override: ((string) -> ())?)
		local fail = fail_override or finish
		process(root, args, function(result)
			if result.timed_out then
				fail("Project verification timed out. Refresh and try again.")
			elseif result.status ~= 0 then
				fail(diagnostic(result))
			else
				accept(result.stdout)
			end
		end, fail)
	end

	local function resolve_milestone(value: string?, done: (string?) -> ())
		if not value then
			done(nil)
			return
		end
		read({ executable, "--project", ".", "milestone", "list", "--show-completed", "--json" }, function(stdout)
			local id, message = data.milestone_id(stdout, value)
			if id then
				done(id)
			elseif message then
				finish(message)
			else
				read({ executable, "--project", ".", "milestone", "list", "--archived", "--show-completed", "--json" }, function(archived)
					local archived_id, problem = data.milestone_id(archived, value)
					if problem then
						finish(problem)
					else
						-- Let Backlog.md validate unknown milestone values (2.1+ rejects free-form milestones).
						done(archived_id or value)
					end
				end)
			end
		end)
	end

	local function write(args: { string }, after: (() -> ())?)
		process(root, args, function(result)
			if result.timed_out or result.status < 0 then
				finish("Backlog.md did not finish normally. Check the saved result before retrying.", "write-uncertain")
			elseif result.status ~= 0 then
				finish(diagnostic(result))
			elseif after then
				after()
			else
				finish(nil)
			end
		end, finish)
	end

	local function ask_task(id: string, question: string)
		process(root, { executable, "--project", ".", "task", "ask", id, question }, function(result)
			if result.timed_out or result.status < 0 then
				finish("The question outcome is uncertain.", "question-uncertain")
			elseif result.status ~= 0 then
				finish("The question could not be added. " .. diagnostic(result))
			else
				finish(nil)
			end
		end, function(message)
			finish("The question command could not start. " .. message)
		end)
	end

	local function update_task(
		id: string,
		save: (string) -> (),
		fail_override: ((string, FailureKind?) -> ())?
	)
		local report: (string, FailureKind?) -> () = fail_override or function(message: string, kind: FailureKind?)
			finish(message, kind)
		end
		local function report_msg(message: string)
			report(message, nil)
		end
		read({ executable, "--project", ".", "task", "view", id, "--json" }, function(stdout)
			local record = data.envelope(stdout, "task-view")
			local task = record and record.task
			if type(task) ~= "table" or task.id ~= id or task.archived ~= false then
				report("Backlog.md could not verify an active task with ID " .. id .. ". Refresh the board and try again.")
				return
			end
			local path = task.path
			if not paths.is_safe_relative(path) or not tern.fs.exists(paths.join(root, path)) then
				report("This task has no local file in this checkout. Open the board from the checkout where the task lives.")
				return
			end
			local rel_norm = paths.normalize_rel(path)
			local parent = string.match(rel_norm, "^(.+)/[^/]+$")
			local directory = if parent then paths.join(root, parent) else root
			process(directory, paths.pwd_command(), function(result)
				if result.status ~= 0 or not inside(root, string.gsub(result.stdout, "\r?\n$", "")) then
					report("The task file points outside this checkout.")
					return
				end
				process(root, paths.check_not_symlink_command(paths.join(root, rel_norm)), function(check)
					if check.status ~= 0 then
						report("The task file is a symbolic link. Open the task in its owning checkout.")
						return
					end
					read({ executable, "--project", ".", "task", "view", id, "--json" }, function(latest_stdout)
						local latest_record = data.envelope(latest_stdout, "task-view")
						local latest = latest_record and latest_record.task
						if type(latest) ~= "table" or latest.id ~= id or latest.archived ~= false then
							report("Backlog.md could not verify an active task with ID " .. id .. ". Refresh the board and try again.")
							return
						end
						if type(latest.path) ~= "string" or paths.normalize_rel(latest.path) ~= rel_norm then
							report("The task file changed while you were editing. Refresh the task and retry.", "stale-task")
							return
						end
						save(latest_stdout)
					end, report_msg)
				end, report_msg)
			end, report_msg)
		end, report_msg)
	end

	local function reorder_task(reorder: Reorder)
		read({ executable, "--project", ".", "task", "list", "--json" }, function(stdout)
			local all_tasks = data.tasks(stdout)
			if not all_tasks then
				finish("Could not read the latest task order. Refresh the board and try again.")
				return
			end
			local column_tasks: { data.Task } = {}
			local moved_task: data.Task? = nil
			local target_status = string.lower(reorder.status)
			for _, task in all_tasks do
				if string.lower(task.status) == target_status then
					table.insert(column_tasks, task)
					if task.id == reorder.id then
						moved_task = task
					end
				end
			end
			if not moved_task or moved_task.title ~= reorder.title then
				finish("The task changed. Check the refreshed board before reordering it.", "stale-task")
				return
			end
			local updates, err = plan_reorder(column_tasks, reorder.id, reorder.anchor_id, reorder.placement)
			if not updates then
				finish(err or "Could not compute the new task order.", "stale-task")
				return
			end
			if #updates == 0 then
				finish(nil)
				return
			end
			local function apply_step(index: number)
				local step = updates[index]
				if not step then
					finish(nil)
					return
				end
				local partial = index > 1
				local function fail_step(message: string, kind: FailureKind?)
					if partial then
						local prefix = "Saved " .. tostring(index - 1) .. " of " .. tostring(#updates) .. " ordering updates, then " .. step.id .. " failed: "
						finish(prefix .. message, kind or "partial-save", nil, true)
					else
						finish(message, kind)
					end
				end
				update_task(step.id, function()
					process(root, { executable, "--project", ".", "task", "edit", step.id, "--ordinal=" .. tostring(step.ordinal) }, function(result)
						if result.timed_out or result.status < 0 then
							local msg = if partial
								then "did not finish normally. Check the board order before retrying."
								else "Backlog.md did not finish normally. Check the saved order before retrying."
							fail_step(msg, "write-uncertain")
						elseif result.status ~= 0 then
							fail_step(diagnostic(result), nil)
						else
							apply_step(index + 1)
						end
					end, function(spawn_err)
						fail_step("Could not start " .. executable .. ". " .. tostring(spawn_err), nil)
					end)
				end, fail_step)
			end
			apply_step(1)
		end)
	end

	local function move_task(move: Move)
		update_task(move.id, function(stdout)
			local record = data.envelope(stdout, "task-view")
			local task = record and record.task
			if not task or task.title ~= move.title or type(task.status) ~= "string"
				or string.lower(task.status) ~= string.lower(move.from)
			then
				finish("The task changed. Check the refreshed board before moving it.", "stale-task")
				return
			end
			local args = { executable, "--project", ".", "task", "edit", move.id, "--status=" .. move.to }
			if move.force then
				table.insert(args, "--force")
			end
			write(args, nil)
		end)
	end

	local function archive_task(archive: Archive, final_status: string?)
		update_task(archive.id, function(stdout)
			local record = data.envelope(stdout, "task-view")
			local task = record and record.task
			local err, is_completed = check_archive(task, archive, final_status)
			if err then
				finish(err, "stale-task")
				return
			end
			local archive_args = { executable, "--project", ".", "task", "archive", archive.id }
			if not archive.delete then
				write(archive_args, nil)
				return
			end
			write(archive_args, function()
				local delete_args = { executable, "--project", ".", "task", "delete" }
				if is_completed then
					table.insert(delete_args, "--force")
				end
				table.insert(delete_args, archive.id)
				process(root, delete_args, function(result)
					if result.timed_out or result.status < 0 then
						finish(archive.id .. " was archived, but deleting it did not finish normally. Check the archive before retrying.", "write-uncertain", nil, true)
					elseif result.status ~= 0 then
						finish(archive.id .. " was archived, but could not be deleted: " .. diagnostic(result), "partial-save", nil, true)
					else
						finish(nil)
					end
				end, function(err)
					finish(archive.id .. " was archived, but could not start delete: " .. tostring(err), "partial-save", nil, true)
				end)
			end)
		end)
	end

	local function edit_task(edit: Edit, milestone_id: string?)
		update_task(edit.id, function(stdout)
			local latest = data.details(stdout, edit.id)
			if not latest then
				finish("Could not read the latest saved task.")
				return
			end
			if edit.question then
				if edit.before_question then edit.before_question(latest) end
				ask_task(edit.id, edit.question)
				return
			end
			local prepare = edit.prepare
			if not prepare then return finish("The edit could not be prepared.") end
			local options, message, revision, follow_up = prepare(latest, milestone_id)
			if not options then return finish(message or "The edit could not be prepared.") end
			if #options == 0 and (not follow_up or #follow_up == 0) then return finish(nil, nil, latest) end
			local function verify_saved()
				local function unverified()
					finish("Backlog.md accepted the edit. Reload the task to verify it.", "edit-unverified")
				end
				process(root, { executable, "--project", ".", "task", "view", edit.id, "--json" }, function(result)
					local saved = if not result.timed_out and result.status == 0 then data.details(result.stdout, edit.id) else nil
					if saved then finish(nil, nil, saved) else unverified() end
				end, unverified)
			end
			local function apply_follow_up(primary_committed: boolean)
				if not follow_up or #follow_up == 0 then
					verify_saved()
					return
				end
				local next_args = { executable, "--project", ".", "task", "edit", edit.id }
				for _, option in follow_up do table.insert(next_args, option) end
				local function finish_partial(message: string, uncertain: boolean)
					local kind: FailureKind = if uncertain then "write-uncertain" else "partial-save"
					if not primary_committed then
						finish(message, kind, nil, false)
						return
					end
					process(root, { executable, "--project", ".", "task", "view", edit.id, "--json" }, function(view_result)
						local saved = if not view_result.timed_out and view_result.status == 0 then data.details(view_result.stdout, edit.id) else nil
						finish(message, kind, saved, true)
					end, function()
						finish(message, kind, nil, true)
					end)
				end
				process(root, next_args, function(result)
					if result.timed_out or result.status < 0 then
						local prefix = if primary_committed then "Saved the main changes, but applying Definition of Done check states did not finish normally." else "Backlog.md did not finish normally."
						finish_partial(prefix .. " Check the saved result before retrying.", true)
					elseif result.status ~= 0 then
						local prefix = if primary_committed then "Saved the main changes, but failed to apply Definition of Done check states. " else ""
						finish_partial(prefix .. diagnostic(result), false)
					else
						verify_saved()
					end
				end, function(err)
					local prefix = if primary_committed then "Saved the main changes, but could not start Definition of Done check-state update. " else "Could not start " .. next_args[1] .. ". "
					finish_partial(prefix .. tostring(err), false)
				end)
			end
			if #options == 0 then
				apply_follow_up(false)
				return
			end
			local args = { executable, "--project", ".", "task", "edit", edit.id }
			for _, option in options do table.insert(args, option) end
			if revision then
				table.insert(args, "--take-over=" .. revision)
			elseif request.supports_revision and type(latest.revision) == "string" and latest.revision ~= "" then
				table.insert(args, "--revision=" .. latest.revision)
			end
			write(args, function() apply_follow_up(true) end)
		end)
	end

	read(paths.pwd_command(), function(stdout)
		if not paths.same_path(string.gsub(stdout, "\r?\n$", ""), root) then
			finish(REOPEN)
			return
		end
		read({ executable, "--project", ".", "statistics", "--json" }, function(stats)
			local project = data.envelope(stats, "statistics")
			local scope = project and project.scope
			if type(scope) ~= "table" or scope.kind ~= "project" or scope.id ~= "."
				or type(scope.path) ~= "string" or not paths.same_path(scope.path, root)
				or type(scope.statuses) ~= "table"
			then
				finish(REOPEN)
				return
			end
			local destination = if request.move then request.move.to else if request.create then request.create.status else nil
			if destination and not table.find(scope.statuses, destination) then
				finish("That destination status changed. Choose a current status on the board.")
			elseif request.move then
				move_task(request.move)
			elseif request.reorder then
				reorder_task(request.reorder)
			elseif request.archive then
				local last_status = scope.statuses[#scope.statuses]
				archive_task(request.archive, if type(last_status) == "string" then last_status else nil)
			elseif request.doctor_fix then
				local df = request.doctor_fix
				process(root, { executable, "--project", ".", "doctor", "--fix", "--yes" }, function(result)
					local out = data.trim(result.stdout)
					local err = data.trim(result.stderr)
					local combined = if out ~= "" and err ~= "" then out .. "\n" .. err elseif out ~= "" then out else err
					local ok = not result.timed_out and result.status == 0
					local text = if result.timed_out then "Health check repair timed out."
						elseif combined ~= "" then combined
						else (if ok then "No issues found." else "Health check repair reported issues.")
					df.on_output(ok, text)
					finish(if ok then nil else text)
				end, function(spawn_err)
					local msg = "Could not start backlog doctor. " .. tostring(spawn_err)
					df.on_output(false, msg)
					finish(msg)
				end)
			elseif request.config_op then
				local op = request.config_op
				local normalized, val_err = data.validate_config_value(op.config_key, op.value, scope.statuses)
				if val_err or normalized == nil then
					finish(val_err or "Invalid configuration value.")
					return
				end
				write({ executable, "--project", ".", "config", "set", "--", op.config_key, normalized }, nil)
			elseif request.answer_op then
				local op = request.answer_op
				update_task(op.id, function()
					local args = { executable, "--project", ".", "task", "answer" }
					if op.author and op.author ~= "" then
						table.insert(args, "--author=" .. op.author)
					end
					table.insert(args, "--")
					table.insert(args, op.id)
					table.insert(args, tostring(op.number))
					table.insert(args, op.answer)
					write(args, nil)
				end)
			elseif request.promote_answer_op then
				local op = request.promote_answer_op
				update_task(op.id, function()
					local args = { executable, "--project", ".", "task", "promote-answer" }
					if op.answer_number and op.answer_number > 0 then
						table.insert(args, "--answer=" .. tostring(op.answer_number))
					end
					table.insert(args, "--")
					table.insert(args, op.id)
					table.insert(args, tostring(op.number))
					write(args, nil)
				end)
			elseif request.demote_op then
				local op = request.demote_op
				update_task(op.id, function(stdout)
					local record = data.envelope(stdout, "task-view")
					local task = record and record.task
					if type(task) ~= "table" or task.title ~= op.expected_title then
						finish("The task changed. Refresh before demoting it to a draft.", "stale-task")
						return
					end
					if op.expected_status ~= nil and (type(task.status) ~= "string" or string.lower(task.status) ~= string.lower(op.expected_status)) then
						finish("The task status changed to \"" .. tostring(task.status) .. "\". Refresh before demoting it.", "stale-task")
						return
					end
					write({ executable, "--project", ".", "task", "demote", "--", op.id }, nil)
				end)
			elseif request.edit then
				local edit = request.edit
				resolve_milestone(edit.milestone, function(id) edit_task(edit, id) end)
			elseif request.milestone_op then
				local op = request.milestone_op
				local function run_milestone_cmd()
					local args = { executable, "--project", ".", "milestone", op.kind }
					if op.kind == "add" then
						if op.description and op.description ~= "" then
							table.insert(args, "--description=" .. op.description)
						end
						if op.due_date and op.due_date ~= "" then
							table.insert(args, "--due-date=" .. op.due_date)
						end
						if op.link_projects and #op.link_projects > 0 then
							table.insert(args, "--link=" .. table.concat(op.link_projects, ","))
						end
						table.insert(args, "--")
						table.insert(args, op.title or "")
					elseif op.kind == "rename" then
						if op.clear_due_date then
							table.insert(args, "--clear-due-date")
						elseif op.due_date and op.due_date ~= "" then
							table.insert(args, "--due-date=" .. op.due_date)
						end
						table.insert(args, "--")
						table.insert(args, op.id or "")
						table.insert(args, op.title or "")
					elseif op.kind == "remove" then
						table.insert(args, "--task-handling=" .. (op.task_handling or "clear"))
						if op.task_handling == "reassign" and op.reassign_to and op.reassign_to ~= "" then
							table.insert(args, "--reassign-to=" .. op.reassign_to)
						end
						table.insert(args, "--")
						table.insert(args, op.id or "")
					else
						table.insert(args, "--")
						table.insert(args, op.id or "")
					end
					write(args, nil)
				end
				if op.kind == "add" then
					run_milestone_cmd()
				else
					local expect_archived = op.kind == "restore" or op.kind == "delete"
					local list_args = { executable, "--project", ".", "milestone", "list" }
					if expect_archived then
						table.insert(list_args, "--archived")
					end
					table.insert(list_args, "--show-completed")
					table.insert(list_args, "--json")
					read(list_args, function(list_stdout)
						local list = data.milestones(list_stdout, expect_archived)
						if not list then
							finish("Could not verify the milestone list. Refresh and try again.")
							return
						end
						local matched: data.Milestone? = nil
						local target = string.lower(op.id or "")
						for _, entry in list do
							if string.lower(entry.id) == target then
								matched = entry
								break
							end
						end
						local check_err = check_milestone_op(matched, {
							kind = op.kind,
							id = op.id,
							expected_title = op.expected_title,
							expected_archived = expect_archived,
						})
						if check_err then
							finish(check_err, "stale-task")
							return
						end
						if op.kind == "remove" and op.task_handling == "reassign" then
							local dest = string.lower(op.reassign_to or "")
							local dest_found = false
							for _, entry in list do
								if string.lower(entry.id) == dest or string.lower(entry.title) == dest then
									dest_found = true
									break
								end
							end
							if dest == "" or not dest_found then
								finish("The target milestone for reassignment is no longer active. Refresh and choose another milestone.", "stale-task")
								return
							end
						end
						run_milestone_cmd()
					end)
				end
			elseif request.draft_op then
				local op = request.draft_op
				local function run_draft_cmd()
					local args = { executable, "--project", ".", "draft", op.kind }
					if op.kind == "create" then
						if op.description and op.description ~= "" then
							table.insert(args, "--description=" .. op.description)
						end
						for _, label in op.labels or {} do
							table.insert(args, "--label=" .. label)
						end
						for _, assignee in op.assignees or {} do
							table.insert(args, "--assignee=" .. assignee)
						end
						table.insert(args, "--")
						table.insert(args, op.title or "")
					else
						table.insert(args, "--")
						table.insert(args, op.id or "")
					end
					write(args, nil)
				end
				if op.kind == "create" then
					run_draft_cmd()
				else
					local expect_archived = op.kind == "restore" or op.kind == "delete"
					local list_args = { executable, "--project", ".", "draft", "list" }
					if expect_archived then table.insert(list_args, "--archived") end
					table.insert(list_args, "--json")
					read(list_args, function(list_stdout)
						local list = data.drafts(list_stdout, expect_archived)
						if not list then
							finish("Could not verify the draft list. Refresh and try again.")
							return
						end
						local matched: data.Task? = nil
						local target = string.lower(op.id or "")
						for _, entry in list do
							if string.lower(entry.id) == target then matched = entry; break end
						end
						local err = check_record_op("draft", matched, op.expected_title, expect_archived, nil)
						if err then finish(err, "stale-task"); return end
						run_draft_cmd()
					end)
				end
			elseif request.doc_op then
				local op = request.doc_op
				local function run_doc_cmd()
					local args = { executable, "--project", ".", "doc", op.kind }
					if op.kind == "create" then
						if op.path and op.path ~= "" then
							table.insert(args, "--path=" .. op.path)
						end
						for _, label in op.labels or {} do
							table.insert(args, "--label=" .. label)
						end
						if op.content and op.content ~= "" then
							table.insert(args, "--content=" .. op.content)
						end
						table.insert(args, "--")
						table.insert(args, op.title or "")
					elseif op.kind == "edit" then
						if op.title and op.title ~= "" then
							table.insert(args, "--title=" .. op.title)
						end
						if op.clear_content then
							table.insert(args, "--clear-content")
						elseif op.content and op.content ~= "" then
							table.insert(args, "--content=" .. op.content)
						end
						if op.clear_labels then
							table.insert(args, "--clear-labels")
						elseif op.labels and #op.labels > 0 then
							for _, label in op.labels do
								table.insert(args, "--label=" .. label)
							end
						end
						if request.supports_revision and op.expected_revision and op.expected_revision ~= "" then
							table.insert(args, "--revision=" .. op.expected_revision)
						end
						table.insert(args, "--")
						table.insert(args, op.id or "")
					else
						table.insert(args, "--")
						table.insert(args, op.id or "")
					end
					write(args, nil)
				end
				if op.kind == "create" then
					run_doc_cmd()
				else
					local expect_archived = op.kind == "restore" or op.kind == "delete"
					local list_args = { executable, "--project", ".", "doc", "list" }
					if expect_archived then table.insert(list_args, "--archived") end
					table.insert(list_args, "--json")
					read(list_args, function(list_stdout)
						local list = data.documents(list_stdout, expect_archived)
						if not list then
							finish("Could not verify the document list. Refresh and try again.")
							return
						end
						local matched: data.Document? = nil
						local target = string.lower(op.id or "")
						for _, entry in list do
							if string.lower(entry.id) == target then matched = entry; break end
						end
						local err = check_record_op("document", matched, op.expected_title, expect_archived, nil)
						if err then finish(err, "stale-task"); return end
						run_doc_cmd()
					end)
				end
			elseif request.decision_op then
				local op = request.decision_op
				local function run_decision_cmd()
					local args = { executable, "--project", ".", "decision", op.kind }
					if op.kind == "create" then
						if op.status and op.status ~= "" then table.insert(args, "--status=" .. op.status) end
						if op.context and op.context ~= "" then table.insert(args, "--context=" .. op.context) end
						if op.decision and op.decision ~= "" then table.insert(args, "--decision=" .. op.decision) end
						if op.consequences and op.consequences ~= "" then table.insert(args, "--consequences=" .. op.consequences) end
						if op.alternatives and op.alternatives ~= "" then table.insert(args, "--alternatives=" .. op.alternatives) end
						table.insert(args, "--")
						table.insert(args, op.title or "")
					elseif op.kind == "edit" then
						if op.title and op.title ~= "" then table.insert(args, "--title=" .. op.title) end
						if op.status and op.status ~= "" then table.insert(args, "--status=" .. op.status) end
						if op.context ~= nil then table.insert(args, "--context=" .. op.context) end
						if op.decision ~= nil then table.insert(args, "--decision=" .. op.decision) end
						if op.consequences ~= nil then table.insert(args, "--consequences=" .. op.consequences) end
						if op.alternatives ~= nil then table.insert(args, "--alternatives=" .. op.alternatives) end
						if request.supports_revision and op.expected_revision and op.expected_revision ~= "" then
							table.insert(args, "--revision=" .. op.expected_revision)
						end
						table.insert(args, "--")
						table.insert(args, op.id or "")
					elseif op.kind == "supersede" then
						if op.with_id and op.with_id ~= "" then
							table.insert(args, "--with=" .. op.with_id)
							table.insert(args, "--")
							table.insert(args, op.id or "")
						else
							if op.status and op.status ~= "" then table.insert(args, "--status=" .. op.status) end
							table.insert(args, "--")
							table.insert(args, op.id or "")
							table.insert(args, op.title or "")
						end
					else
						table.insert(args, "--")
						table.insert(args, op.id or "")
					end
					write(args, nil)
				end
				if op.kind == "create" then
					run_decision_cmd()
				else
					local expect_archived = op.kind == "restore" or op.kind == "delete"
					local list_args = { executable, "--project", ".", "decision", "list" }
					if expect_archived then table.insert(list_args, "--archived") end
					table.insert(list_args, "--json")
					read(list_args, function(list_stdout)
						local list = data.decisions(list_stdout, expect_archived)
						if not list then
							finish("Could not verify the decision list. Refresh and try again.")
							return
						end
						local matched: data.Decision? = nil
						local target = string.lower(op.id or "")
						for _, entry in list do
							if string.lower(entry.id) == target then matched = entry; break end
						end
						local err = check_record_op("decision", matched, op.expected_title, expect_archived, op.expected_status)
						if err then finish(err, "stale-task"); return end
						if op.kind == "supersede" then
							if matched and string.lower(matched.status) == "superseded" then
								finish("This decision is already superseded. Refresh and try again.", "stale-task")
								return
							end
							if op.with_id and op.with_id ~= "" then
								local with_lower = string.lower(op.with_id)
								if with_lower == target then
									finish("Choose a different decision as the replacement.")
									return
								end
								local found_with = false
								for _, entry in list do
									if string.lower(entry.id) == with_lower then found_with = true; break end
								end
								if not found_with then
									finish("Replacement decision " .. op.with_id .. " was not found among active decisions. Refresh and try again.", "stale-task")
									return
								end
							elseif not op.title or data.trim(op.title) == "" then
								finish("Enter a title for the replacement decision.")
								return
							end
						end
						run_decision_cmd()
					end)
				end
			elseif request.create then
				local create = request.create
				local args = { executable, "--project", ".", "task", "create" }
				if create.status then
					table.insert(args, "--status=" .. create.status)
				end
				for _, option in create.options do
					table.insert(args, option)
				end
				table.insert(args, "--")
				table.insert(args, create.title)
				write(args, nil)
			end
		end)
	end)
end

local function advance(root: string, queue: Queue)
	local request = queue.requests[1]
	if not request then
		queues[root] = nil
		return
	end
	perform(root, request, function(message, failure_kind, saved, partial_save)
		queue.pending[request.key] = nil
		for _, extra in request.extra_keys or {} do
			queue.pending[extra] = nil
		end
		local ok, err = pcall(request.finish, message, failure_kind, saved, partial_save)
		table.remove(queue.requests, 1)
		advance(root, queue)
		if not ok then
			error(err)
		end
	end)
end

local function pending(root: string?, key: string): boolean
	local queue = root and queues[root]
	return queue ~= nil and queue.pending[key] == true
end

local function enqueue(root: string, request: Request): boolean
	local queue = queues[root]
	if not queue then
		queue = { requests = {}, pending = {} }
		queues[root] = queue
	end
	if queue.pending[request.key] then
		return false
	end
	for _, extra in request.extra_keys or {} do
		if queue.pending[extra] then
			return false
		end
	end
	queue.pending[request.key] = true
	for _, extra in request.extra_keys or {} do
		queue.pending[extra] = true
	end
	table.insert(queue.requests, request)
	if #queue.requests == 1 then
		advance(root, queue)
	end
	return true
end

return {
	enqueue = enqueue,
	pending = pending,
	check_archive = check_archive,
	check_milestone_op = check_milestone_op,
	check_record_op = check_record_op,
	plan_reorder = plan_reorder,
}

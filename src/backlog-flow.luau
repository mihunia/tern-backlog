--!strict

local data = require("./backlog-data")

type Task = data.Task

export type FlowKind = "ready" | "in_progress" | "waiting" | "cycle"

export type FlowItem = {
	task: Task,
	kind: FlowKind,
	deps: { string },
	blocks: { string },
	makes_ready: { string },
	recommended: boolean,
}

export type FlowGroup = {
	key: string,
	label: string,
	items: { FlowItem },
	is_cycle: boolean,
}

export type FlowSummary = {
	ready: number,
	in_progress: number,
	waiting: number,
	chain_stages: { FlowGroup },
	independent: { FlowItem },
	recommended: FlowItem?,
}

export type DependencyLink = {
	id: string,
	title: string?,
	status: string?,
	done: boolean,
}

local function is_done_status(status: string, final_status: string?): boolean
	local key = string.lower(data.trim(status))
	if key == "done" or key == "completed" or key == "complete" or key == "closed" then
		return true
	end
	return final_status ~= nil and key == string.lower(data.trim(final_status))
end

local function is_in_progress_status(status: string, first_status: string?): boolean
	local key = string.lower(data.trim(status))
	if key == "in progress" or key == "active" or key == "doing" or key == "review" then
		return true
	end
	if first_status and key == string.lower(data.trim(first_status)) then
		return false
	end
	return false
end

local function dependency_info(
	task_id: string,
	task_deps: { string }?,
	is_blocked: boolean?,
	all_tasks: { Task },
	statuses: { string }?
): ({ string }, { DependencyLink }, { DependencyLink })
	local final_status = if statuses and #statuses > 1 then statuses[#statuses] else nil
	local by_id: { [string]: Task } = {}
	for _, t in all_tasks do
		by_id[string.lower(t.id)] = t
	end
	local self_key = string.lower(task_id)
	local depends_on: { DependencyLink } = {}
	local blockers: { string } = {}
	local seen: { [string]: boolean } = {}
	for _, raw_dep in task_deps or {} do
		local d = data.trim(raw_dep)
		local d_key = string.lower(d)
		if d ~= "" and d_key ~= self_key and not seen[d_key] then
			seen[d_key] = true
			local match = by_id[d_key]
			local done = match ~= nil and is_done_status(match.status, final_status)
			table.insert(depends_on, {
				id = if match then match.id else d,
				title = if match then match.title else nil,
				status = if match then match.status else nil,
				done = done,
			})
			if match and not done then
				table.insert(blockers, match.id)
			elseif not match and is_blocked then
				table.insert(blockers, d)
			end
		end
	end

	local blocks: { DependencyLink } = {}
	for _, t in all_tasks do
		if string.lower(t.id) ~= self_key then
			for _, raw_dep in t.dependencies or {} do
				if string.lower(data.trim(raw_dep)) == self_key then
					table.insert(blocks, {
						id = t.id,
						title = t.title,
						status = t.status,
						done = is_done_status(t.status, final_status),
					})
					break
				end
			end
		end
	end
	return blockers, depends_on, blocks
end

local function stage_label(depth: number): string
	if depth == 0 then
		return "Now"
	elseif depth == 1 then
		return "1 step away"
	end
	return tostring(depth) .. " steps away"
end

local function build_flow(tasks: { Task }, statuses: { string }?, visible_ids: { [string]: boolean }?): FlowSummary
	local first_status = if statuses and #statuses > 0 then statuses[1] else nil
	local final_status = if statuses and #statuses > 1 then statuses[#statuses] else nil

	local active: { Task } = {}
	local by_id: { [string]: Task } = {}
	local order_index: { [string]: number } = {}
	for _, task in tasks do
		if not is_done_status(task.status, final_status) then
			table.insert(active, task)
			local key = string.lower(task.id)
			by_id[key] = task
			order_index[key] = #active
		end
	end

	local deps_by_key: { [string]: { string } } = {}
	local active_deps_by_key: { [string]: { string } } = {}
	local blocks_by_key: { [string]: { string } } = {}
	local indegree: { [string]: number } = {}
	for _, task in active do
		local key = string.lower(task.id)
		local deps: { string } = {}
		local active_deps: { string } = {}
		local seen: { [string]: boolean } = {}
		for _, raw_dep in task.dependencies or {} do
			local d = data.trim(raw_dep)
			local d_key = string.lower(d)
			if d ~= "" and d_key ~= key and not seen[d_key] then
				seen[d_key] = true
				table.insert(deps, d)
				if by_id[d_key] then
					table.insert(active_deps, d_key)
					local list = blocks_by_key[d_key]
					if not list then
						list = {}
						blocks_by_key[d_key] = list
					end
					table.insert(list, task.id)
				end
			end
		end
		deps_by_key[key] = deps
		active_deps_by_key[key] = active_deps
		indegree[key] = #active_deps
	end

	-- Topological sweep to detect dependency cycles and compute chain depth.
	local placed: { [string]: boolean } = {}
	local depth_by_key: { [string]: number } = {}
	local wave: { string } = {}
	for _, task in active do
		local key = string.lower(task.id)
		if indegree[key] == 0 then
			depth_by_key[key] = 0
			table.insert(wave, key)
		end
	end
	while #wave > 0 do
		table.sort(wave, function(a, b)
			return order_index[a] < order_index[b]
		end)
		local next_wave: { string } = {}
		local next_seen: { [string]: boolean } = {}
		for _, key in wave do
			placed[key] = true
			local my_depth = depth_by_key[key] or 0
			for _, child_id in blocks_by_key[key] or {} do
				local child_key = string.lower(child_id)
				local candidate = my_depth + 1
				if (depth_by_key[child_key] or 0) < candidate then
					depth_by_key[child_key] = candidate
				end
				indegree[child_key] -= 1
				if indegree[child_key] == 0 and not placed[child_key] and not next_seen[child_key] then
					next_seen[child_key] = true
					table.insert(next_wave, child_key)
				end
			end
		end
		wave = next_wave
	end

	local ready_count = 0
	local progress_count = 0
	local waiting_count = 0
	local items_by_key: { [string]: FlowItem } = {}
	local chain_buckets: { [number]: { FlowItem } } = {}
	local max_depth = -1
	local cycle_items: { FlowItem } = {}
	local independent: { FlowItem } = {}
	local ready_items: { FlowItem } = {}

	for _, task in active do
		local key = string.lower(task.id)
		local active_deps = active_deps_by_key[key] or {}
		local blocks = blocks_by_key[key] or {}
		local has_active_dep = #active_deps > 0
		local is_cycle = not placed[key]

		local kind: FlowKind
		if is_cycle then
			kind = "cycle"
			waiting_count += 1
		elseif is_in_progress_status(task.status, first_status) then
			kind = "in_progress"
			progress_count += 1
		elseif task.isBlocked == true or has_active_dep then
			kind = "waiting"
			waiting_count += 1
		else
			kind = "ready"
			ready_count += 1
		end

		local item: FlowItem = {
			task = task,
			kind = kind,
			deps = deps_by_key[key] or {},
			blocks = blocks,
			makes_ready = {},
			recommended = false,
		}
		items_by_key[key] = item
		if kind == "ready" then
			table.insert(ready_items, item)
		end

		local in_chain = is_cycle or has_active_dep or #blocks > 0 or task.isBlocked == true
		if is_cycle then
			table.insert(cycle_items, item)
		elseif in_chain then
			local d = depth_by_key[key] or 0
			if d > max_depth then
				max_depth = d
			end
			local bucket = chain_buckets[d]
			if not bucket then
				bucket = {}
				chain_buckets[d] = bucket
			end
			table.insert(bucket, item)
		else
			table.insert(independent, item)
		end
	end

	-- Compute which waiting tasks become ready immediately when a task finishes.
	for _, item in ready_items do
		for _, child_id in item.blocks do
			local child_key = string.lower(child_id)
			local child_item = items_by_key[child_key]
			local child_deps = active_deps_by_key[child_key] or {}
			if child_item and child_item.kind == "waiting"
				and #child_deps == 1 and #child_item.deps == 1
				and child_deps[1] == string.lower(item.task.id)
			then
				table.insert(item.makes_ready, child_id)
			end
		end
	end

	local function is_visible(item: FlowItem): boolean
		return visible_ids == nil or visible_ids[string.lower(item.task.id)] == true
	end

	-- Recommend the visible ready task that unblocks the most tasks, breaking ties by total blocks then board order.
	local recommended: FlowItem? = nil
	for _, item in ready_items do
		if is_visible(item) then
			if not recommended then
				recommended = item
			elseif #item.makes_ready > #recommended.makes_ready then
				recommended = item
			elseif #item.makes_ready == #recommended.makes_ready and #item.blocks > #recommended.blocks then
				recommended = item
			end
		end
	end
	if recommended then
		recommended.recommended = true
	end

	local vis_ready, vis_progress, vis_waiting = 0, 0, 0
	for _, item in items_by_key do
		if is_visible(item) then
			if item.kind == "ready" then
				vis_ready += 1
			elseif item.kind == "in_progress" then
				vis_progress += 1
			else
				vis_waiting += 1
			end
		end
	end

	local chain_stages: { FlowGroup } = {}
	for d = 0, max_depth do
		local bucket = chain_buckets[d]
		if bucket and #bucket > 0 then
			local filtered_bucket: { FlowItem } = {}
			for _, item in bucket do
				if is_visible(item) then
					table.insert(filtered_bucket, item)
				end
			end
			if #filtered_bucket > 0 then
				table.sort(filtered_bucket, function(a, b)
					if a.recommended ~= b.recommended then
						return a.recommended
					end
					return order_index[string.lower(a.task.id)] < order_index[string.lower(b.task.id)]
				end)
				table.insert(chain_stages, {
					key = "depth-" .. tostring(d),
					label = stage_label(d),
					items = filtered_bucket,
					is_cycle = false,
				})
			end
		end
	end
	if #cycle_items > 0 then
		local filtered_cycle: { FlowItem } = {}
		for _, item in cycle_items do
			if is_visible(item) then
				table.insert(filtered_cycle, item)
			end
		end
		if #filtered_cycle > 0 then
			table.insert(chain_stages, {
				key = "cycle",
				label = "Cycle",
				items = filtered_cycle,
				is_cycle = true,
			})
		end
	end

	local filtered_independent: { FlowItem } = {}
	for _, item in independent do
		if is_visible(item) then
			table.insert(filtered_independent, item)
		end
	end
	table.sort(filtered_independent, function(a, b)
		if a.kind ~= b.kind then
			if a.kind == "ready" then return true end
			if b.kind == "ready" then return false end
		end
		return order_index[string.lower(a.task.id)] < order_index[string.lower(b.task.id)]
	end)

	return {
		ready = if visible_ids then vis_ready else ready_count,
		in_progress = if visible_ids then vis_progress else progress_count,
		waiting = if visible_ids then vis_waiting else waiting_count,
		chain_stages = chain_stages,
		independent = filtered_independent,
		recommended = recommended,
	}
end

return {
	build_flow = build_flow,
	dependency_info = dependency_info,
}

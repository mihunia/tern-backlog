--!strict

local data = require("./backlog-data")

type Task = data.Task
type Milestone = data.Milestone

export type DateField = "due" | "updated"

export type CalendarDay = {
	date: string,
	day: number,
	in_month: boolean,
	is_today: boolean,
	tasks: { Task },
	milestones: { Milestone },
}

export type CalendarGrid = {
	year: number,
	month: number,
	label: string,
	weeks: { { CalendarDay } },
	undated_tasks: { Task },
	dated_count: number,
}

local MONTH_NAMES = {
	"January", "February", "March", "April", "May", "June",
	"July", "August", "September", "October", "November", "December",
}

local SHORT_MONTH_NAMES = {
	"Jan", "Feb", "Mar", "Apr", "May", "Jun",
	"Jul", "Aug", "Sep", "Oct", "Nov", "Dec",
}

local WEEKDAY_LABELS = { "Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun" }

local PRIORITY_RANK: { [string]: number } = {
	high = 1,
	medium = 2,
	low = 3,
}

local function is_leap_year(year: number): boolean
	return (year % 4 == 0 and year % 100 ~= 0) or (year % 400 == 0)
end

local function days_in_month(year: number, month: number): number
	if month == 2 then
		return if is_leap_year(year) then 29 else 28
	elseif month == 4 or month == 6 or month == 9 or month == 11 then
		return 30
	end
	return 31
end

local function format_ymd(year: number, month: number, day: number): string
	return string.format("%04d-%02d-%02d", year, month, day)
end

local function parse_ymd(value: string?): (number?, number?, number?)
	if not value then
		return nil, nil, nil
	end
	local y_s, m_s, d_s = string.match(value, "^%s*(%d%d%d%d)%-(%d%d)%-(%d%d)")
	if not y_s or not m_s or not d_s then
		return nil, nil, nil
	end
	local year, month, day = tonumber(y_s), tonumber(m_s), tonumber(d_s)
	if not year or not month or not day then
		return nil, nil, nil
	end
	if month < 1 or month > 12 then
		return nil, nil, nil
	end
	if day < 1 or day > days_in_month(year, month) then
		return nil, nil, nil
	end
	return year, month, day
end

-- Normalizes a YYYY-MM-DD date or ISO timestamp to a local YYYY-MM-DD string.
local function extract_date(value: string?): string?
	if not value then
		return nil
	end
	local trimmed = data.trim(value)
	if trimmed == "" then
		return nil
	end
	local y, m, d, hh, mm, ss, zone = string.match(trimmed, "^(%d%d%d%d)%-(%d%d)%-(%d%d)[Tt ](%d+):(%d+):(%d+)(.*)$")
	if y and m and d and hh and mm and ss then
		local year, month, day = tonumber(y) :: number, tonumber(m) :: number, tonumber(d) :: number
		local hour, minute, second = tonumber(hh) :: number, tonumber(mm) :: number, tonumber(ss) :: number
		if month < 1 or month > 12 or day < 1 or day > days_in_month(year, month) then
			return nil
		end
		if hour < 0 or hour > 23 or minute < 0 or minute > 59 or second < 0 or second > 59 then
			return nil
		end
		local suffix_zone = string.match(zone, "([+-]%d%d:?%d%d)$")
		local sign, zone_hours, zone_minutes = string.match(suffix_zone or "", "^([+-])(%d%d):?(%d%d)$")
		if string.match(zone, "[Zz]$") or sign then
			local adjusted_year = if month <= 2 then year - 1 else year
			local era = adjusted_year // 400
			local year_of_era = adjusted_year - era * 400
			local day_of_year = (153 * (if month > 2 then month - 3 else month + 9) + 2) // 5 + day - 1
			local day_of_era = year_of_era * 365 + year_of_era // 4 - year_of_era // 100 + day_of_year
			local days = era * 146097 + day_of_era - 719468
			local epoch = days * 86400 + hour * 3600 + minute * 60 + second
			if sign and zone_hours and zone_minutes then
				local offset = (tonumber(zone_hours) :: number) * 3600 + (tonumber(zone_minutes) :: number) * 60
				epoch -= if sign == "-" then -offset else offset
			end
			return os.date("%Y-%m-%d", epoch) :: string
		end
	end
	local year, month, day = parse_ymd(trimmed)
	if not year or not month or not day then
		return nil
	end
	return format_ymd(year, month, day)
end

-- Civil date <-> days since 1970-01-01 (Howard Hinnant's algorithm, DST-free).
local function days_from_civil(year: number, month: number, day: number): number
	local y = if month <= 2 then year - 1 else year
	local era = y // 400
	local yoe = y - era * 400
	local doy = (153 * (if month > 2 then month - 3 else month + 9) + 2) // 5 + day - 1
	local doe = yoe * 365 + yoe // 4 - yoe // 100 + doy
	return era * 146097 + doe - 719468
end

local function civil_from_days(z: number): (number, number, number)
	local zz = z + 719468
	local era = zz // 146097
	local doe = zz - era * 146097
	local yoe = (doe - doe // 1460 + doe // 36524 - doe // 146096) // 365
	local y = yoe + era * 400
	local doy = doe - (365 * yoe + yoe // 4 - yoe // 100)
	local mp = (5 * doy + 2) // 153
	local d = doy - (153 * mp + 2) // 5 + 1
	local m = if mp < 10 then mp + 3 else mp - 9
	if m <= 2 then
		y += 1
	end
	return y, m, d
end

local function shift_days(date_str: string, delta: number): string
	local year, month, day = parse_ymd(date_str)
	if not year or not month or not day then
		return date_str
	end
	local ny, nm, nd = civil_from_days(days_from_civil(year, month, day) + delta)
	return format_ymd(ny, nm, nd)
end

-- Returns weekday index with Monday = 1 .. Sunday = 7 (civil calendar math, DST-free).
local function weekday_mon(year: number, month: number, day: number): number
	return ((days_from_civil(year, month, day) + 3) % 7) + 1
end

local function shift_month(year: number, month: number, delta: number): (number, number)
	local total = (year * 12 + (month - 1)) + delta
	local new_year = total // 12
	local new_month = (total % 12) + 1
	return new_year, new_month
end

local function month_label(year: number, month: number): string
	local name = MONTH_NAMES[month] or tostring(month)
	return name .. " " .. tostring(year)
end

local function task_sort_less(a: Task, b: Task): boolean
	local pa = PRIORITY_RANK[string.lower(a.priority or "")] or 9
	local pb = PRIORITY_RANK[string.lower(b.priority or "")] or 9
	if pa ~= pb then
		return pa < pb
	end
	if a.id ~= b.id then
		return a.id < b.id
	end
	return a.title < b.title
end

local function is_overdue(date_str: string, today: string, done: boolean): boolean
	return not done and date_str < today
end

local function index_items(
	tasks: { Task },
	milestones: { Milestone },
	date_field: DateField
): ({ [string]: { Task } }, { Task }, { [string]: { Milestone } })
	local by_date_tasks: { [string]: { Task } } = {}
	local undated_tasks: { Task } = {}
	for _, task in tasks do
		local raw_date = if date_field == "due"
			then task.dueDate
			else (task.updatedAt or task.createdAt)
		local date_key = extract_date(raw_date)
		if date_key then
			if not by_date_tasks[date_key] then
				by_date_tasks[date_key] = {}
			end
			table.insert(by_date_tasks[date_key], task)
		else
			table.insert(undated_tasks, task)
		end
	end
	for _, bucket in by_date_tasks do
		table.sort(bucket, task_sort_less)
	end
	table.sort(undated_tasks, task_sort_less)

	local by_date_milestones: { [string]: { Milestone } } = {}
	for _, m in milestones do
		if not m.archived then
			local m_date = extract_date(m.dueDate)
			if m_date then
				if not by_date_milestones[m_date] then
					by_date_milestones[m_date] = {}
				end
				table.insert(by_date_milestones[m_date], m)
			end
		end
	end
	return by_date_tasks, undated_tasks, by_date_milestones
end

local function build_month(
	year: number,
	month: number,
	today: string,
	tasks: { Task },
	milestones: { Milestone },
	date_field: DateField
): CalendarGrid
	local by_date_tasks, undated_tasks, by_date_milestones = index_items(tasks, milestones, date_field)
	local month_prefix = string.format("%04d-%02d-", year, month)
	local dated_count = 0
	for date_key, bucket in by_date_tasks do
		if string.sub(date_key, 1, 8) == month_prefix then
			dated_count += #bucket
		end
	end

	local first_wd = weekday_mon(year, month, 1)
	local lead_days = first_wd - 1
	local dim = days_in_month(year, month)
	local total_cells = math.ceil((lead_days + dim) / 7) * 7
	local num_weeks = total_cells // 7

	local prev_y, prev_m = shift_month(year, month, -1)
	local prev_dim = days_in_month(prev_y, prev_m)
	local next_y, next_m = shift_month(year, month, 1)

	local weeks: { { CalendarDay } } = {}
	local idx = 0
	for _ = 1, num_weeks do
		local week: { CalendarDay } = {}
		for _ = 1, 7 do
			idx += 1
			local cell_y, cell_m, cell_d
			local in_month = false
			if idx <= lead_days then
				cell_y, cell_m = prev_y, prev_m
				cell_d = prev_dim - (lead_days - idx)
			elseif idx > lead_days + dim then
				cell_y, cell_m = next_y, next_m
				cell_d = idx - (lead_days + dim)
			else
				cell_y, cell_m = year, month
				cell_d = idx - lead_days
				in_month = true
			end
			local date_str = format_ymd(cell_y, cell_m, cell_d)
			table.insert(week, {
				date = date_str,
				day = cell_d,
				in_month = in_month,
				is_today = date_str == today,
				tasks = by_date_tasks[date_str] or {},
				milestones = by_date_milestones[date_str] or {},
			})
		end
		table.insert(weeks, week)
	end

	return {
		year = year,
		month = month,
		label = month_label(year, month),
		weeks = weeks,
		undated_tasks = undated_tasks,
		dated_count = dated_count,
	}
end

local function week_label(y1: number, m1: number, d1: number, y2: number, m2: number, d2: number): string
	local sm1 = SHORT_MONTH_NAMES[m1] or tostring(m1)
	local sm2 = SHORT_MONTH_NAMES[m2] or tostring(m2)
	if y1 == y2 and m1 == m2 then
		return string.format("%d–%d %s %d", d1, d2, sm1, y1)
	elseif y1 == y2 then
		return string.format("%d %s – %d %s %d", d1, sm1, d2, sm2, y1)
	end
	return string.format("%d %s %d – %d %s %d", d1, sm1, y1, d2, sm2, y2)
end

local function build_week(
	anchor_date: string,
	today: string,
	tasks: { Task },
	milestones: { Milestone },
	date_field: DateField
): CalendarGrid
	local ay, am, ad = parse_ymd(anchor_date)
	if not ay or not am or not ad then
		ay, am, ad = parse_ymd(today)
	end
	local y = ay :: number
	local m = am :: number
	local d = ad :: number
	local by_date_tasks, undated_tasks, by_date_milestones = index_items(tasks, milestones, date_field)
	local start_days = days_from_civil(y, m, d) - (weekday_mon(y, m, d) - 1)
	local week: { CalendarDay } = {}
	local dated_count = 0
	for offset = 0, 6 do
		local cy, cm, cd = civil_from_days(start_days + offset)
		local date_str = format_ymd(cy, cm, cd)
		local day_tasks = by_date_tasks[date_str] or {}
		dated_count += #day_tasks
		table.insert(week, {
			date = date_str,
			day = cd,
			in_month = true,
			is_today = date_str == today,
			tasks = day_tasks,
			milestones = by_date_milestones[date_str] or {},
		})
	end
	local y1, m1, d1 = civil_from_days(start_days)
	local y2, m2, d2 = civil_from_days(start_days + 6)
	return {
		year = y,
		month = m,
		label = week_label(y1, m1, d1, y2, m2, d2),
		weeks = { week },
		undated_tasks = undated_tasks,
		dated_count = dated_count,
	}
end

return {
	WEEKDAY_LABELS = WEEKDAY_LABELS,
	is_leap_year = is_leap_year,
	days_in_month = days_in_month,
	format_ymd = format_ymd,
	parse_ymd = parse_ymd,
	extract_date = extract_date,
	weekday_mon = weekday_mon,
	shift_days = shift_days,
	shift_month = shift_month,
	month_label = month_label,
	is_overdue = is_overdue,
	build_month = build_month,
	build_week = build_week,
}

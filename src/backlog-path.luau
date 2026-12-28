--!strict

local function is_windows(): boolean
	return tern.runtime ~= nil and tern.runtime.os == "windows"
end

local function is_windows_path(value: string, win: boolean?): boolean
	local use_win = if win ~= nil then win else is_windows()
	if string.match(value, "^[A-Za-z]:[\\/]") ~= nil
		or string.match(value, "^\\\\%?\\[A-Za-z]:[\\/]") ~= nil
		or string.match(value, "^\\\\%?\\[Uu][Nn][Cc]\\[^\\]+\\[^\\]+") ~= nil
		or string.match(value, "^\\\\[^\\]+\\[^\\]+") ~= nil
	then
		return true
	end
	if use_win then
		return string.match(value, "^//%?/[A-Za-z]:/") ~= nil
			or string.match(value, "^//[^/]+/[^/]+") ~= nil
	end
	return false
end

local function is_absolute(value: any, win: boolean?): boolean
	if type(value) ~= "string" or value == "" or string.find(value, "%c") then
		return false
	end
	local use_win = if win ~= nil then win else is_windows()
	if use_win then
		return is_windows_path(value, true)
	end
	return string.sub(value, 1, 1) == "/"
end

local function normalize(path: string, win: boolean?): string
	local use_win = if win ~= nil then win else (is_windows() or is_windows_path(path, false))
	local out = string.gsub(path, "\r?\n$", "")
	if use_win then
		out = string.gsub(out, "\\", "/")
		-- Strip Windows extended-length prefixes (\\?\C:\... and \\?\UNC\server\share\...).
		local unc_rest = string.match(out, "^//%?/[Uu][Nn][Cc]/(.+)$")
		if unc_rest then
			out = "//" .. unc_rest
		else
			local ext_drive = string.match(out, "^//%?/([A-Za-z]:/.*)$")
			if ext_drive then
				out = ext_drive
			end
		end
		local drive, rest = string.match(out, "^([A-Za-z]):/(.*)$")
		if drive then
			rest = string.gsub(rest, "/+$", "")
			return string.lower(drive) .. ":/" .. rest
		end
		out = string.gsub(out, "/+$", "")
		return out
	end
	out = string.gsub(out, "/+$", "")
	return if out == "" and string.sub(path, 1, 1) == "/" then "/" else out
end

local function normalize_rel(rel: string): string
	local out = string.gsub(rel, "\\", "/")
	out = string.gsub(out, "/+$", "")
	return out
end

local function is_safe_relative(rel: any): boolean
	if type(rel) ~= "string" or rel == "" or string.find(rel, "%c") then
		return false
	end
	if string.sub(rel, 1, 1) == "/" or string.sub(rel, 1, 1) == "\\"
		or string.match(rel, "^[A-Za-z]:") ~= nil
		or is_windows_path(rel, true)
	then
		return false
	end
	local normalized = normalize_rel(rel)
	for _, seg in string.split(normalized, "/") do
		if seg == ".." then
			return false
		end
	end
	return true
end

local function same_path(a: string, b: string, win: boolean?): boolean
	local use_win = if win ~= nil then win else (is_windows() or is_windows_path(a, false) or is_windows_path(b, false))
	local na = normalize(a, use_win)
	local nb = normalize(b, use_win)
	if use_win then
		return string.lower(na) == string.lower(nb)
	end
	return na == nb
end

local function is_inside(root: string, path: string, win: boolean?): boolean
	local use_win = if win ~= nil then win else (is_windows() or is_windows_path(root, false) or is_windows_path(path, false))
	local nr = normalize(root, use_win)
	local np = normalize(path, use_win)
	if use_win then
		nr = string.lower(nr)
		np = string.lower(np)
	end
	if np == nr then
		return true
	end
	local prefix = if nr == "/" or string.match(nr, "^[a-z]:/$") ~= nil then nr else nr .. "/"
	return string.sub(np, 1, #prefix) == prefix
end

local function parent_dir(path: string, win: boolean?): string?
	local use_win = if win ~= nil then win else (is_windows() or is_windows_path(path, false))
	local n = normalize(path, use_win)
	if n == "" or n == "/" or (use_win and (string.match(n, "^[a-z]:/$") ~= nil or string.match(n, "^//[^/]+/[^/]+$") ~= nil)) then
		return nil
	end
	local p = string.match(n, "^(.*)/[^/]+$")
	if not p then
		return nil
	end
	if p == "" then
		return "/"
	end
	if use_win and string.match(p, "^[a-z]:$") ~= nil then
		return p .. "/"
	end
	return p
end

local function join(base: string, rel: string, win: boolean?): string
	local use_win = if win ~= nil then win else (is_windows() or is_windows_path(base, false))
	local nb = normalize(base, use_win)
	local nr = string.gsub(normalize_rel(rel), "^/+", "")
	if nr == "" then
		return nb
	end
	if nb == "/" or (use_win and string.match(nb, "^[a-z]:/$") ~= nil) then
		return nb .. nr
	end
	return nb .. "/" .. nr
end

local function pwd_command(win: boolean?): { string }
	local use_win = if win ~= nil then win else is_windows()
	if use_win then
		return {
			"powershell.exe", "-NoProfile", "-NonInteractive", "-Command",
			"$ErrorActionPreference = 'Stop'; [Console]::OutputEncoding = [System.Text.Encoding]::UTF8; $p = (Get-Location).ProviderPath; for ($n = 0; $n -lt 8; $n++) { $i = Get-Item -LiteralPath $p -Force; if ($i.LinkType -and $i.Target) { $t = @($i.Target)[0]; if (-not $t) { break }; if ([IO.Path]::IsPathRooted($t)) { $p = $t } else { $p = [IO.Path]::GetFullPath((Join-Path (Split-Path -Parent $p) $t)) } } else { break } }; $p",
		}
	end
	return { "/bin/pwd", "-P" }
end

local function check_not_symlink_command(full_path: string, win: boolean?): { string }
	local use_win = if win ~= nil then win else is_windows()
	if use_win then
		local escaped = string.gsub(full_path, "'", "''")
		return {
			"powershell.exe", "-NoProfile", "-NonInteractive", "-Command",
			"$ErrorActionPreference = 'Stop'; $i = Get-Item -LiteralPath '" .. escaped .. "' -Force; if ($null -eq $i) { exit 1 }; if ($i.Attributes -band [IO.FileAttributes]::ReparsePoint) { exit 1 }",
		}
	end
	return { "/bin/test", "!", "-L", full_path }
end

local function windows_candidates(getenv: (string) -> string?): { string }
	local out: { string } = {}
	local appdata = getenv("APPDATA")
	if appdata and appdata ~= "" then
		table.insert(out, join(appdata, "npm/backlog.exe", true))
		table.insert(out, join(appdata, "npm/backlog.cmd", true))
	end
	local userprofile = getenv("USERPROFILE")
	if userprofile and userprofile ~= "" then
		table.insert(out, join(userprofile, ".bun/bin/backlog.exe", true))
		table.insert(out, join(userprofile, ".bun/bin/backlog.cmd", true))
		table.insert(out, join(userprofile, "scoop/shims/backlog.exe", true))
		table.insert(out, join(userprofile, "scoop/shims/backlog.cmd", true))
	end
	local localappdata = getenv("LOCALAPPDATA")
	if localappdata and localappdata ~= "" then
		table.insert(out, join(localappdata, "Microsoft/WinGet/Links/backlog.exe", true))
	end
	local path_env = getenv("PATH") or getenv("Path")
	if path_env and path_env ~= "" then
		for _, entry in string.split(path_env, ";") do
			local trimmed = string.gsub(entry, "^%s*(.-)%s*$", "%1")
			trimmed = string.gsub(trimmed, '^"(.*)"$', "%1")
			if trimmed ~= "" and is_windows_path(trimmed, true) then
				table.insert(out, join(trimmed, "backlog.exe", true))
				table.insert(out, join(trimmed, "backlog.cmd", true))
			end
		end
	end
	return out
end

return {
	is_windows = is_windows,
	is_windows_path = is_windows_path,
	is_absolute = is_absolute,
	normalize = normalize,
	normalize_rel = normalize_rel,
	is_safe_relative = is_safe_relative,
	same_path = same_path,
	is_inside = is_inside,
	parent_dir = parent_dir,
	join = join,
	pwd_command = pwd_command,
	check_not_symlink_command = check_not_symlink_command,
	windows_candidates = windows_candidates,
}

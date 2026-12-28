--!strict

local function is_absolute_path(value: any): boolean
	if type(value) ~= "string" or value == "" or string.find(value, "%c") then
		return false
	end
	local os_name = if tern.runtime ~= nil and type(tern.runtime.os) == "string" then string.lower(tern.runtime.os) else ""
	if os_name == "windows" or os_name == "win32" then
		return string.match(value, "^[A-Za-z]:[\\/]") ~= nil
			or string.match(value, "^\\\\%?\\[A-Za-z]:[\\/]") ~= nil
			or string.match(value, "^\\\\[^\\]+\\[^\\]+") ~= nil
			or string.match(value, "^//[^/]+/[^/]+") ~= nil
	end
	return string.sub(value, 1, 1) == "/"
end

tern.command({
	id = "open",
	title = "Open Backlog Board",
	run = function(cx)
		local focused = cx.session:focused()
		local pane = if focused then cx.session:pane(focused) else nil
		local cwd = pane and pane.cwd
		if not is_absolute_path(cwd) then
			cx:toast("error", "Project directory unavailable", "Focus a terminal in your Backlog.md checkout and try again.")
			return
		end

		if cx:new_block("backlog.board", { cwd :: string }, "beside", { target = focused }) == nil then
			cx:toast("error", "Backlog Board is unavailable", "Check that the plugin is loaded on this host.")
		end
	end,
})

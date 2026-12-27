--!strict

tern.command({
	id = "open",
	title = "Open Backlog Board",
	run = function(cx)
		local focused = cx.session:focused()
		local pane = if focused then cx.session:pane(focused) else nil
		local cwd = pane and pane.cwd
		if not cwd or string.sub(cwd, 1, 1) ~= "/" then
			cx:toast("error", "Project directory unavailable", "Focus a terminal in your Backlog.md checkout and try again.")
			return
		end

		if cx:new_block("backlog.board", { cwd }, "beside", { target = focused }) == nil then
			cx:toast("error", "Backlog Board is unavailable", "Check that the plugin is loaded on this host.")
		end
	end,
})

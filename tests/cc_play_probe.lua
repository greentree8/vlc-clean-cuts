-- Logs playback time and mute state every 50 ms (see run_tests.sh / check_playback.py).
local log = io.open(os.getenv("CC_PLAYLOG"), "w")
local cc = require "cleancuts"
for _ = 1, 1200 do
  local input = vlc.object.input()
  if input then
    local t = vlc.var.get(input, "time") / 1000000
    local aout = vlc.object.aout()
    local muted = false
    if aout then local ok, v = pcall(vlc.var.get, aout, "mute"); muted = ok and v end
    log:write(string.format("%.3f %d %d\n", t, muted and 1 or 0, cc.intf_running() and 1 or 0))
    log:flush()
    if t > 45 then break end
  end
  vlc.misc.mwait(vlc.misc.mdate() + 50000)
end
log:close()
vlc.misc.quit()

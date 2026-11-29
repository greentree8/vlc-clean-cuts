-- Logs playback time and mute state every 50 ms (see run_tests.sh / check_playback.py).
local log = io.open(os.getenv("CC_PLAYLOG"), "w")
local cc = require "cleancuts"
for _ = 1, 1200 do
  local input = vlc.object.input()
  if input then
    local t = vlc.var.get(input, "time") / 1000000
    -- Headless audio outputs report volume 0, so use the marker the
    -- background script writes while it has VLC muted.
    local muted = cc.exists(cc.join(cc.datadir(), "muted.flag"))
    log:write(string.format("%.3f %d %d\n", t, muted and 1 or 0, cc.intf_running() and 1 or 0))
    log:flush()
    if t > 45 then break end
  end
  vlc.misc.mwait(vlc.misc.mdate() + 50000)
end
log:close()
vlc.misc.quit()

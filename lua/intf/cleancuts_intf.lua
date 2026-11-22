--[[
  Clean Cuts — background interface script.

  Runs alongside VLC's normal interface and enforces the active filter while a
  video plays: skips scenes, mutes audio and loads masked subtitles.

  Enabled by adding to VLC preferences (the installer does this for you):
    extraintf=luaintf{intf=cleancuts_intf}
]]

local cc = require "cleancuts"

local POLL_US = 50000       -- check playback position 20x per second
local MUTE_LEAD = 0.08      -- start muting slightly early to cover the polling gap
local SKIP_LEAD = 0.05

local libvlc = vlc.object.libvlc()
pcall(vlc.var.create, libvlc, cc.REV_VAR, 0)
pcall(vlc.var.create, libvlc, cc.ALIVE_VAR, cc.VERSION)

local state = {
  uri = nil,
  events = {},
  muted = false,
  last_skip = nil,
  subs_added = {},
  rev = -1,
}

local function log(msg) vlc.msg.info("[cleancuts] " .. msg) end
local function osd(msg) pcall(vlc.osd.message, msg) end

---------------------------------------------------------------------------
-- Muting (uses the audio output's mute switch, so the volume level is untouched)
---------------------------------------------------------------------------

local function mute_flag_path() return cc.join(cc.datadir(), "muted.flag") end

local function set_mute(on)
  local aout = vlc.object.aout()
  if aout and pcall(vlc.var.set, aout, "mute", on) then
    state.muted = on
  elseif on then
    state.saved_volume = vlc.volume.get()
    vlc.volume.set(0)
    state.muted = true
  else
    if state.saved_volume then vlc.volume.set(state.saved_volume) end
    state.saved_volume = nil
    state.muted = false
  end
  -- Remember that we muted, so a crash mid-mute doesn't leave VLC silent next time.
  if on then cc.write_file(mute_flag_path(), "1") else os.remove(mute_flag_path()) end
end

local function is_muted_now()
  local aout = vlc.object.aout()
  if aout then
    local ok, v = pcall(vlc.var.get, aout, "mute")
    if ok then return v end
  end
  return state.muted
end

---------------------------------------------------------------------------
-- Loading the filter for the current video
---------------------------------------------------------------------------

local function reload()
  state.events, state.last_skip = {}, nil
  local media = cc.current_media()
  if not media then return end
  local settings = cc.load_settings()
  if not settings.enabled then log("disabled in settings") return end

  local events, summary = {}, {}

  local filter, path = cc.load_for_media(media)
  if filter then
    local how = cc.ensure_alignment(filter, media, path)
    for _, e in ipairs(cc.local_events(filter, settings)) do events[#events + 1] = e end
    local skips, mutes = cc.count_events(filter)
    summary[#summary + 1] = string.format("%d skips, %d mutes (%s)", skips, mutes, how)
    log("filter " .. path .. ": " .. summary[#summary])
  end

  if (settings.auto_mute_subtitles or settings.mask_subtitles) and media.path then
    local srt = cc.find_local_srt(media.path)
    if srt then
      local cues = cc.parse_srt(cc.read_file(srt))
      local mutes, masked, hits = cc.scan_cues(cues, cc.load_words(), settings.mute_mode)
      if settings.auto_mute_subtitles and settings.categories.language ~= false then
        for _, e in ipairs(mutes) do
          events[#events + 1] = { start = e.start, stop = e["end"], action = "mute", category = "language" }
        end
        if hits > 0 then summary[#summary + 1] = hits .. " words muted from subtitles" end
      end
      if settings.mask_subtitles and hits > 0 and not state.subs_added[media.uri] then
        local clean = cc.write_clean_srt(masked, media)
        if clean and pcall(vlc.input.add_subtitle, clean) then
          state.subs_added[media.uri] = true
          log("loaded masked subtitles " .. clean)
        end
      end
    end
  end

  table.sort(events, function(a, b) return a.start < b.start end)
  state.events = events
  if #summary > 0 then osd("Clean Cuts: " .. table.concat(summary, "; ")) end
end

---------------------------------------------------------------------------
-- Main loop
---------------------------------------------------------------------------

local function step()
  if state.fix_stale and vlc.object.aout() then
    pcall(vlc.var.set, vlc.object.aout(), "mute", false)
    os.remove(mute_flag_path())
    state.fix_stale = false
  end

  local input = vlc.object.input()
  if not input then
    if state.muted then set_mute(false) end
    state.uri = nil
    return
  end

  local item = vlc.input.item()
  local uri = item and item:uri()
  local ok, rev = pcall(vlc.var.get, libvlc, cc.REV_VAR)
  rev = ok and rev or 0
  if uri ~= state.uri then
    state.uri = uri
    if state.muted then set_mute(false) end
    reload()
  elseif rev ~= state.rev then
    reload()
  end
  state.rev = rev

  -- VLC only updates "time" every ~250 ms, so estimate the position in between.
  local raw = vlc.var.get(input, "time") / 1000000
  local clock = vlc.misc.mdate() / 1000000
  if raw ~= state.raw_t then state.raw_t, state.raw_clock = raw, clock end
  local t = raw
  local okp, playing = pcall(vlc.var.get, input, "state")
  if okp and playing == 2 then -- PLAYING_S
    local okr, rate = pcall(vlc.var.get, input, "rate")
    t = raw + math.min(clock - state.raw_clock, 0.6) * ((okr and rate) or 1)
  end
  local want_mute = false

  for _, e in ipairs(state.events) do
    if e.start > t + MUTE_LEAD then break end -- sorted by start time
    if e.action == "skip" then
      if t >= e.start - SKIP_LEAD and t < e.stop - 0.2 then
        vlc.var.set(input, "time", math.floor(e.stop * 1000000))
        if state.last_skip ~= e then
          osd("Skipped " .. (cc.CATEGORY_LABELS[e.category] or "scene"):lower() .. " (" .. cc.fmt_time(e.stop - e.start) .. ")")
          state.last_skip = e
        end
        t = e.stop
      end
    elseif t >= e.start - MUTE_LEAD and t < e.stop then
      want_mute = true
    end
  end

  if want_mute then
    -- If the viewer already muted VLC themselves, leave it alone.
    if not is_muted_now() then set_mute(true) end
  elseif state.muted then
    set_mute(false)
  end
end

-- Undo a mute left behind by a crash.
if cc.exists(mute_flag_path()) then state.fix_stale = true end

log("background script started (v" .. cc.VERSION .. ")")
while true do
  local ok, err = pcall(step)
  if not ok then log("error: " .. tostring(err)) end
  vlc.misc.mwait(vlc.misc.mdate() + POLL_US)
end

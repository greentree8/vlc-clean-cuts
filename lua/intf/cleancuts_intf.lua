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
pcall(vlc.var.create, libvlc, cc.TEST_MUTE_UNTIL_VAR, 0)
pcall(vlc.var.create, libvlc, cc.TEST_SKIP_TO_VAR, 0)

local state = {
  uri = nil,
  spu_id = nil,
  events = {},
  muted = false,
  last_skip = nil,
  subs_added = {},
  rev = -1,
}

local function log(msg) vlc.msg.info("[cleancuts] " .. msg) end
local function osd(msg) pcall(vlc.osd.message, msg) end

---------------------------------------------------------------------------
-- Muting (temporarily lowers VLC's volume, then restores the saved level)
---------------------------------------------------------------------------

local function mute_flag_path() return cc.join(cc.datadir(), "muted.flag") end

local function mute_value(value)
  if type(value) == "boolean" then return value end
  if type(value) == "number" then return value ~= 0 end
  if type(value) == "string" then
    local v = value:lower()
    if v == "true" or v == "yes" or v == "on" or v == "1" then return true end
    if v == "false" or v == "no" or v == "off" or v == "0" then return false end
  end
  return nil
end

local function set_mute(on)
  local aout = vlc.object.aout()
  if on then
    -- Set VLC's playback volume directly. The output mute flag can report a
    -- successful change on some builds without silencing the audio.
    local volume = vlc.volume.get()
    if type(volume) == "number" then
      if state.saved_volume == nil then state.saved_volume = volume end
      vlc.volume.set(0)
      state.muted = true
    elseif aout then
      pcall(vlc.var.set, aout, "mute", true)
      local ok, actual = pcall(vlc.var.get, aout, "mute")
      state.muted = ok and mute_value(actual) == true
    end
  else
    if aout then pcall(vlc.var.set, aout, "mute", false) end
    if state.saved_volume ~= nil then vlc.volume.set(state.saved_volume) end
    state.saved_volume = nil
    state.muted = false
  end
  -- Remember that we muted, so a crash mid-mute doesn't leave VLC silent next time.
  if on then
    local marker = state.saved_volume ~= nil and ("volume:" .. tostring(state.saved_volume)) or "1"
    cc.write_file(mute_flag_path(), marker)
  else
    os.remove(mute_flag_path())
  end
end

local function is_muted_now()
  if state.saved_volume ~= nil then return true end
  local aout = vlc.object.aout()
  if aout then
    local ok, v = pcall(vlc.var.get, aout, "mute")
    if ok then
      local muted = mute_value(v)
      if muted ~= nil then return muted end
    end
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
    local cues, subtitle_source = cc.load_subtitles(media, vlc.object.input())
    if cues then
      if subtitle_source and subtitle_source:match("^embedded") then log("scanning " .. subtitle_source) end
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
  if state.fix_stale then
    local aout = vlc.object.aout()
    if aout then pcall(vlc.var.set, aout, "mute", false) end
    if state.stale_volume ~= nil then vlc.volume.set(state.stale_volume) end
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
  local ok_spu, spu_id = pcall(vlc.var.get, input, "spu-es")
  if not ok_spu then spu_id = nil end
  if uri ~= state.uri then
    state.uri = uri
    state.spu_id = spu_id
    if state.muted then set_mute(false) end
    reload()
  elseif (spu_id ~= state.spu_id and not state.subs_added[uri]) or rev ~= state.rev then
    state.spu_id = spu_id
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

  local test_skip_ok, test_skip_to = pcall(vlc.var.get, libvlc, cc.TEST_SKIP_TO_VAR)
  if test_skip_ok and type(test_skip_to) == "number" and test_skip_to > 0 then
    pcall(vlc.var.set, libvlc, cc.TEST_SKIP_TO_VAR, 0)
    if test_skip_to > t then
      vlc.var.set(input, "time", math.floor(test_skip_to * 1000000))
      t = test_skip_to
      state.last_skip = nil
      osd("Clean Cuts test skip (+5s)")
    end
  end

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

  local test_mute_ok, test_mute_until = pcall(vlc.var.get, libvlc, cc.TEST_MUTE_UNTIL_VAR)
  if test_mute_ok and type(test_mute_until) == "number" and test_mute_until > t then
    if not state.test_mute_active then osd("Clean Cuts test mute (2 seconds)") end
    state.test_mute_active = true
    want_mute = true
  else
    state.test_mute_active = false
    if test_mute_ok and type(test_mute_until) == "number" and test_mute_until > 0 then
      pcall(vlc.var.set, libvlc, cc.TEST_MUTE_UNTIL_VAR, 0)
    end
  end

  if want_mute then
    -- If the viewer already muted VLC themselves, leave it alone.
    if not is_muted_now() then set_mute(true) end
  elseif state.muted then
    set_mute(false)
  end
end

-- Undo a mute left behind by a crash, including restoring a volume-based mute.
local stale_mute = cc.read_file(mute_flag_path())
if stale_mute then
  state.fix_stale = true
  state.stale_volume = tonumber(stale_mute:match("^volume:(%-?[%d%.]+)$"))
end

log("background script started (v" .. cc.VERSION .. ")")
while true do
  local ok, err = pcall(step)
  if not ok then log("error: " .. tostring(err)) end
  vlc.misc.mwait(vlc.misc.mdate() + POLL_US)
end

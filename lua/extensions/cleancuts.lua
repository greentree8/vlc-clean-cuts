--[[
  Clean Cuts — VLC extension (View > Clean Cuts).

  Mark scenes to skip and audio to mute while you watch, scan subtitles for
  swear words, line up a shared filter with your copy of the video, and
  find/export filters to share. Playback filtering itself is done by the
  background script (lua/intf/cleancuts_intf.lua).
]]

local cc

local function load_module()
  local ok, mod = pcall(require, "cleancuts")
  if ok and type(mod) == "table" then return mod end
  -- Fallback: load the module relative to this file. VLC scans extension
  -- descriptors with a stubbed require, so defer this until activation.
  local src = debug.getinfo(1, "S").source:gsub("^@", "")
  local root = src:match("^(.*)[/\\]extensions[/\\][^/\\]+$")
  return dofile(root .. "/modules/cleancuts.lua")
end

function descriptor()
  return {
    title = "Clean Cuts",
    -- Keep descriptor() independent of require: VLC calls it while scanning
    -- extensions with module loading disabled.
    version = "1.1.2",
    author = "greentree8",
    url = "https://github.com/greentree8/vlc-clean-cuts",
    shortdesc = "Clean Cuts",
    description = "Skip scenes, mute swear words and mask subtitles. Mark filters while you watch and share them.",
    capabilities = { "input-listener" },
  }
end

local d            -- dialog
local w = {}       -- widgets
local media, filter, filter_path
local settings
local mark = nil   -- { t = seconds, action = ..., category = ... }
local search_results = {}

---------------------------------------------------------------------------
-- Helpers
---------------------------------------------------------------------------

local function now()
  local input = vlc.object.input()
  if not input then return nil end
  return vlc.var.get(input, "time") / 1000000
end

local function seek(t)
  local input = vlc.object.input()
  if input then vlc.var.set(input, "time", math.floor(math.max(t, 0) * 1000000)) end
end

local function set(widget, text) if widget then widget:set_text(text) end end

local function selected_index(list)
  local sel = list:get_selection()
  for id in pairs(sel or {}) do return id end
  return nil
end

local function ensure_filter()
  if filter then return filter end
  if not media then return nil end
  filter = cc.new_filter(media)
  filter_path = cc.default_save_path(media)
  return filter
end

local function save()
  if not filter then return end
  filter.media = filter.media or {}
  if media and media.duration and media.duration > 0 and not filter.media.duration then
    filter.media.duration = media.duration
  end
  cc.sort_events(filter.events)
  local ok, err = cc.save_json(filter_path, filter)
  if not ok then set(w.mark_status, "Could not save: " .. tostring(err)) end
  cc.signal_reload()
end

local function action_value() local id = w.action:get_value(); return id == 2 and "mute" or "skip" end
local function category_value() local id = w.category:get_value(); return cc.CATEGORIES[id or 1] or "other" end

---------------------------------------------------------------------------
-- Refreshing the UI
---------------------------------------------------------------------------

local function refresh_status()
  local parts = {}
  if not media then
    parts[1] = "Play a video to start."
  elseif filter then
    local s, m = cc.count_events(filter)
    parts[1] = string.format("<b>%s</b> — %d skips, %d mutes", filter.title or media.name, s, m)
  else
    parts[1] = "<b>" .. (media.name or "") .. "</b> — no filter yet. Mark a scene to create one, or search online below."
  end
  if not cc.intf_running() then
    parts[#parts + 1] = "<br><font color='#c00'>Background script not running — filters won't play. " ..
      "Run the installer, or see the README (Setup).</font>"
  elseif settings and not settings.enabled then
    parts[#parts + 1] = "<br><font color='#c60'>Filtering is turned off (see 'What to filter').</font>"
  end
  set(w.status, table.concat(parts))
  set(w.sync, filter and ("Timing: " .. cc.describe_alignment(filter)) or "Timing: —")
end

local function refresh_list()
  w.list:clear()
  if not filter then return end
  cc.sort_events(filter.events)
  for i, e in ipairs(filter.events) do
    local text = string.format("%s – %s   %s   %s%s",
      cc.fmt_time(cc.to_local(filter, e.start)), cc.fmt_time(cc.to_local(filter, e["end"])),
      e.action == "skip" and "SKIP" or "MUTE", cc.CATEGORY_LABELS[e.category] or e.category or "",
      (e.note and e.note ~= "") and ("  · " .. e.note) or "")
    w.list:add_value(text, i)
  end
end

local function refresh_info()
  local f = filter
  local title, season, episode
  if f then
    title, season, episode = f.title, f.season, f.episode
  elseif media then
    title, season, episode = cc.guess_title(media.filename or media.name)
  end
  set(w.title, title or "")
  set(w.season, season and tostring(season) or "")
  set(w.episode, episode and tostring(episode) or "")
  if media and w.query:get_text() == "" then
    set(w.query, (title or "") .. ((season and episode) and string.format(" S%02dE%02d", season, episode) or ""))
  end
end

local function refresh_all()
  refresh_status()
  refresh_list()
  refresh_info()
  if d then d:update() end
end

local function load_media()
  media = cc.current_media()
  filter, filter_path, mark = nil, nil, nil
  if media then
    filter, filter_path = cc.load_for_media(media)
    if filter then
      filter.events = filter.events or {}
      cc.ensure_alignment(filter, media, filter_path)
    end
  end
  set(w.mark_status, "")
end

---------------------------------------------------------------------------
-- Marking
---------------------------------------------------------------------------

local function add_event(start_local, end_local, action, category, note)
  local f = ensure_filter()
  if not f then set(w.mark_status, "Play a video first.") return end
  if end_local < start_local then start_local, end_local = end_local, start_local end
  if end_local - start_local < 0.2 then set(w.mark_status, "That range is too short.") return end
  f.events[#f.events + 1] = {
    start = cc.to_ref(f, start_local), ["end"] = cc.to_ref(f, end_local),
    action = action, category = category, note = note,
  }
  save()
  set(w.mark_status, string.format("Added %s %s – %s.", action, cc.fmt_time(start_local), cc.fmt_time(end_local)))
  refresh_all()
end

function on_mark_start()
  local t = now()
  if not t then set(w.mark_status, "Play a video first.") return end
  mark = { t = t, action = action_value(), category = category_value() }
  set(w.mark_status, string.format("Marking %s from %s… press <b>Mark end</b> when it's over.",
    mark.action == "skip" and "a skip" or "a mute", cc.fmt_time(t)))
end

function on_mark_end()
  local t = now()
  if not t then set(w.mark_status, "Play a video first.") return end
  if not mark then set(w.mark_status, "Press <b>Mark start</b> first.") return end
  local m = mark
  mark = nil
  add_event(m.t, t, m.action, m.category)
end

function on_mute_last()
  local t = now()
  if t then add_event(t - 3, t, "mute", "language") end
end

function on_skip_last()
  local t = now()
  if t then add_event(t - 10, t, "skip", category_value() == "language" and "other" or category_value()) end
end

local function request_playback_test(var_name, seconds, description)
  if not media then set(w.mark_status, "Play a video first."); return end
  if not cc.intf_running() then
    set(w.mark_status, "Background script not running; playback test unavailable.")
    return
  end
  local t = now()
  if not t then set(w.mark_status, "Play a video first."); return end
  local ok = pcall(vlc.var.set, vlc.object.libvlc(), var_name, t + seconds)
  if not ok then set(w.mark_status, "Could not request playback test."); return end
  set(w.mark_status, description)
end

function on_test_mute()
  request_playback_test(cc.TEST_MUTE_UNTIL_VAR, 2, "Test mute requested: expect 2 seconds of silence.")
end

function on_test_skip()
  request_playback_test(cc.TEST_SKIP_TO_VAR, 5, "Test skip requested: expect a 5-second jump.")
end

---------------------------------------------------------------------------
-- Editing the list
---------------------------------------------------------------------------

local function selected_event()
  local i = selected_index(w.list)
  if not i or not filter or not filter.events[i] then
    set(w.mark_status, "Select an item in the list first.")
    return nil
  end
  return filter.events[i], i
end

function on_goto()
  local e = selected_event()
  if e then seek(cc.to_local(filter, e.start) - 3) end
end

function on_delete()
  local _, i = selected_event()
  if not i then return end
  table.remove(filter.events, i)
  save()
  refresh_all()
end

local function nudge(field, delta)
  local e = selected_event()
  if not e then return end
  e[field] = e[field] + delta / ((filter["local"] or {}).scale or 1)
  if e["end"] - e.start < 0.2 then e[field] = e[field] - delta end
  save()
  refresh_all()
end

function on_start_minus() nudge("start", -0.5) end
function on_start_plus() nudge("start", 0.5) end
function on_end_minus() nudge("end", -0.5) end
function on_end_plus() nudge("end", 0.5) end

function on_save_info()
  local f = ensure_filter()
  if not f then return end
  f.title = cc.trim(w.title:get_text())
  f.season = tonumber(w.season:get_text())
  f.episode = tonumber(w.episode:get_text())
  save()
  set(w.mark_status, "Saved title info.")
  refresh_all()
end

---------------------------------------------------------------------------
-- Timing
---------------------------------------------------------------------------

local function shift(delta)
  if not filter then set(w.mark_status, "No filter loaded.") return end
  filter["local"] = filter["local"] or {}
  local L = filter["local"]
  L.offset = (L.offset or 0) + delta
  L.scale = L.scale or 1
  L.method, L.note = "manual", nil
  save()
  refresh_all()
end

function on_shift_m1() shift(-1) end
function on_shift_m01() shift(-0.1) end
function on_shift_p01() shift(0.1) end
function on_shift_p1() shift(1) end

function on_autoalign()
  if not filter or not media then set(w.mark_status, "No filter loaded.") return end
  cc.ensure_alignment(filter, media, filter_path, true)
  cc.signal_reload()
  refresh_all()
end

---------------------------------------------------------------------------
-- Subtitles
---------------------------------------------------------------------------

function on_scan()
  if not media then set(w.mark_status, "Play a video first.") return end
  local cues, subtitle_source = cc.load_subtitles(media, vlc.object.input())
  if not cues then
    set(w.mark_status, "No readable subtitle file or selected embedded text track. Bitmap tracks are skipped.")
    return
  end
  local f = ensure_filter()
  if not f.sync then f.sync = { cues = {} } for i, c in ipairs(cc.cue_starts(cues)) do f.sync.cues[i] = cc.to_ref(f, c) end end
  local mutes, _, hits = cc.scan_cues(cues, cc.load_words(), settings.mute_mode)
  -- Replace results of any earlier scan.
  local kept = {}
  for _, e in ipairs(f.events) do if e.note ~= "subtitle scan" then kept[#kept + 1] = e end end
  for _, e in ipairs(mutes) do
    kept[#kept + 1] = { start = cc.to_ref(f, e.start), ["end"] = cc.to_ref(f, e["end"]), action = "mute",
      category = "language", note = "subtitle scan" }
  end
  f.events = kept
  save()
  local source_label = subtitle_source and subtitle_source:match("^(embedded .*)") or "subtitles"
  set(w.mark_status, string.format("Found %d words; added %d mutes (%s).", hits, #mutes, source_label))
  refresh_all()
end

---------------------------------------------------------------------------
-- Viewer settings
---------------------------------------------------------------------------

function on_apply_settings()
  for _, c in ipairs(cc.CATEGORIES) do settings.categories[c] = w["cat_" .. c]:get_checked() end
  settings.enabled = w.enabled:get_checked()
  settings.auto_mute_subtitles = w.auto_mute:get_checked()
  settings.mask_subtitles = w.mask:get_checked()
  settings.mute_mode = (w.mute_mode:get_value() == 2) and "line" or "word"
  cc.save_settings(settings)
  cc.signal_reload()
  set(w.mark_status, "Settings saved.")
  refresh_all()
end

---------------------------------------------------------------------------
-- Sharing
---------------------------------------------------------------------------

function on_search()
  set(w.share_status, "Searching…")
  d:update()
  local entries, err = cc.fetch_index()
  if not entries then set(w.share_status, "Could not reach the online library: " .. tostring(err)) return end
  search_results = cc.search_index(entries, w.query:get_text(), media)
  w.results:clear()
  for i, r in ipairs(search_results) do
    if i > 25 then break end
    local e = r.entry
    local label = (e.title or "?") ..
      ((e.season and e.episode) and string.format(" S%02dE%02d", e.season, e.episode) or (e.year and (" (" .. e.year .. ")") or "")) ..
      string.format(" — %d skips, %d mutes", e.skips or 0, e.mutes or 0) ..
      ((e.author and e.author ~= "") and (" by " .. e.author) or "") ..
      (r.exact and "  ✓ exact match for your file" or "")
    w.results:add_value(label, i)
  end
  set(w.share_status, #search_results > 0 and (#search_results .. " found. Pick one and press Download.")
    or "Nothing found. Try a different search, or mark your own and share it!")
end

function on_download()
  if not media then set(w.share_status, "Play the video first, then download its filter.") return end
  local i = w.results:get_value()
  local r = i and search_results[i]
  if not r then set(w.share_status, "Search, then pick a result first.") return end
  set(w.share_status, "Downloading…")
  d:update()
  local body, err = cc.fetch(cc.RAW_BASE .. r.entry.path)
  local f = body and cc.json.decode(body)
  if type(f) ~= "table" or f.format ~= "cleancuts" then
    set(w.share_status, "Download failed: " .. tostring(err or "not a Clean Cuts file"))
    return
  end
  local path = cc.default_save_path(media)
  local existing = cc.read_file(path)
  if existing then cc.write_file(path .. ".bak", existing) end
  f["local"] = nil
  f.events = f.events or {}
  filter, filter_path = f, path
  local how = cc.ensure_alignment(filter, media, filter_path, true)
  cc.signal_reload()
  set(w.share_status, "Downloaded. Timing: " .. how)
  refresh_all()
end

function on_export()
  if not filter then set(w.share_status, "Nothing to export yet.") return end
  if (not filter.title or filter.title == "") then set(w.share_status, "Fill in the title first (and Save info).") return end
  local copy = cc.export_copy(filter)
  if not copy.sync and media then
    local cues = cc.load_subtitles(media, vlc.object.input())
    if cues then
      copy.sync = { cues = {} }
      for i, c in ipairs(cc.cue_starts(cues)) do copy.sync.cues[i] = cc.to_ref(filter, c) end
    end
  end
  local path = cc.join(cc.datadir(), "export", cc.export_name(filter) .. ".json")
  local ok, err = cc.save_json(path, copy)
  if not ok then set(w.share_status, "Export failed: " .. tostring(err)) return end
  set(w.share_status, "Saved <b>" .. path .. "</b><br>Send that file to friends (they put it next to the video), or " ..
    "submit it to " .. cc.REPO_URL .. " as <b>" .. cc.repo_path(filter) .. "</b>." ..
    (copy.sync and "" or "<br><font color='#c60'>Tip: no subtitle file was found, so others can't auto-align. " ..
      "Add a matching .srt next to the video and export again.</font>"))
end

---------------------------------------------------------------------------
-- Dialog
---------------------------------------------------------------------------

local function build_dialog()
  d = vlc.dialog("Clean Cuts v" .. cc.VERSION)
  local r = 1
  w.status = d:add_label("", 1, r, 6, 1); r = r + 1

  d:add_label("Title / season / episode:", 1, r, 1, 1)
  w.title = d:add_text_input("", 2, r, 2, 1)
  w.season = d:add_text_input("", 4, r, 1, 1)
  w.episode = d:add_text_input("", 5, r, 1, 1)
  d:add_button("Save info", on_save_info, 6, r, 1, 1); r = r + 1

  d:add_label("<hr><b>Mark while watching</b>", 1, r, 6, 1); r = r + 1
  w.action = d:add_dropdown(1, r, 1, 1)
  w.action:add_value("Skip scene", 1)
  w.action:add_value("Mute audio", 2)
  w.category = d:add_dropdown(2, r, 1, 1)
  for i, c in ipairs(cc.CATEGORIES) do w.category:add_value(cc.CATEGORY_LABELS[c], i) end
  d:add_button("Mark start", on_mark_start, 3, r, 1, 1)
  d:add_button("Mark end", on_mark_end, 4, r, 1, 1)
  d:add_button("Mute last 3s", on_mute_last, 5, r, 1, 1)
  d:add_button("Skip last 10s", on_skip_last, 6, r, 1, 1); r = r + 1
  w.mark_status = d:add_label("", 1, r, 2, 1)
  d:add_button("Test mute (2s)", on_test_mute, 3, r, 2, 1)
  d:add_button("Test skip (+5s)", on_test_skip, 5, r, 2, 1); r = r + 1

  w.list = d:add_list(1, r, 6, 1); r = r + 1
  d:add_button("Go to", on_goto, 1, r, 1, 1)
  d:add_button("Delete", on_delete, 2, r, 1, 1)
  d:add_button("Start −½s", on_start_minus, 3, r, 1, 1)
  d:add_button("Start +½s", on_start_plus, 4, r, 1, 1)
  d:add_button("End −½s", on_end_minus, 5, r, 1, 1)
  d:add_button("End +½s", on_end_plus, 6, r, 1, 1); r = r + 1

  d:add_label("<hr><b>Timing for this copy of the video</b>", 1, r, 6, 1); r = r + 1
  d:add_button("−1s", on_shift_m1, 1, r, 1, 1)
  d:add_button("−0.1s", on_shift_m01, 2, r, 1, 1)
  d:add_button("+0.1s", on_shift_p01, 3, r, 1, 1)
  d:add_button("+1s", on_shift_p1, 4, r, 1, 1)
  d:add_button("Auto-align", on_autoalign, 5, r, 2, 1); r = r + 1
  w.sync = d:add_label("", 1, r, 6, 1); r = r + 1

  d:add_label("<hr><b>Subtitles & swear words</b>", 1, r, 6, 1); r = r + 1
  w.auto_mute = d:add_check_box("Mute swear words automatically", settings.auto_mute_subtitles, 1, r, 2, 1)
  w.mask = d:add_check_box("Mask them in subtitles", settings.mask_subtitles, 3, r, 2, 1)
  w.mute_mode = d:add_dropdown(5, r, 2, 1)
  w.mute_mode:add_value("Mute just the word", 1)
  w.mute_mode:add_value("Mute the whole line", 2)
  if settings.mute_mode == "line" then w.mute_mode:clear(); w.mute_mode:add_value("Mute the whole line", 2); w.mute_mode:add_value("Mute just the word", 1) end
  r = r + 1
  d:add_button("Add subtitle swear words to this filter", on_scan, 1, r, 3, 1)
  d:add_label("Word list: " .. cc.words_path(), 4, r, 3, 1); r = r + 1

  d:add_label("<hr><b>What to filter</b> (your settings)", 1, r, 6, 1); r = r + 1
  for i, c in ipairs(cc.CATEGORIES) do
    w["cat_" .. c] = d:add_check_box(cc.CATEGORY_LABELS[c], settings.categories[c] ~= false, i, r, 1, 1)
  end
  r = r + 1
  w.enabled = d:add_check_box("Filtering on", settings.enabled, 1, r, 2, 1)
  d:add_button("Apply settings", on_apply_settings, 5, r, 2, 1); r = r + 1

  d:add_label("<hr><b>Find & share filters</b>", 1, r, 6, 1); r = r + 1
  w.query = d:add_text_input("", 1, r, 3, 1)
  d:add_button("Search online", on_search, 4, r, 1, 1)
  d:add_button("Download", on_download, 5, r, 1, 1)
  d:add_button("Export to share", on_export, 6, r, 1, 1); r = r + 1
  w.results = d:add_dropdown(1, r, 6, 1); r = r + 1
  w.share_status = d:add_label("", 1, r, 6, 1); r = r + 1

  d:show()
end

---------------------------------------------------------------------------
-- VLC extension hooks
---------------------------------------------------------------------------

function activate()
  cc = load_module()
  settings = cc.load_settings()
  cc.load_words() -- creates the default word list on first run
  build_dialog()
  load_media()
  refresh_all()
end

function deactivate()
  if d then d:delete() end
  d = nil
end

function close() vlc.deactivate() end

function input_changed()
  if not d then return end
  load_media()
  set(w.query, "")
  refresh_all()
end

function meta_changed() end

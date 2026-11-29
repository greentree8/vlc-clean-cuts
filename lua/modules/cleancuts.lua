--[[
  Clean Cuts — shared library for the VLC extension and the background interface script.

  Filter file format (JSON, "cleancuts" v1):
  {
    "format": "cleancuts", "version": 1,
    "title": "Show Name", "season": 1, "episode": 2, "year": 2020,
    "author": "", "notes": "",
    "media":  { "duration": 1312.4, "oshash": "8e245d9679d31e12", "size": 123456789, "filename": "..." },
    "sync":   { "cues": [12.34, 15.02, ...] },        -- subtitle line start times (reference timeline)
    "events": [ { "start": 61.2, "end": 75.0, "action": "skip"|"mute", "category": "violence", "note": "" } ],
    "local":  { "offset": 0, "scale": 1, "method": "auto"|"manual"|"exact", "matched": 412 }  -- never shared
  }
  Event times are in the *reference* timeline (the copy the author used).
  Local time = reference * scale + offset.
]]

local json = require "dkjson"

local M = {}
M.VERSION = "1.1.2"
M.REPO_URL = "https://github.com/greentree8/vlc-clean-cuts"
M.RAW_BASE = "https://raw.githubusercontent.com/greentree8/vlc-clean-cuts/main/"
M.INDEX_URL = M.RAW_BASE .. "index.json"

M.CATEGORIES = { "language", "sexual", "nudity", "violence", "drugs", "other" }
M.CATEGORY_LABELS = {
  language = "Language", sexual = "Sexual content", nudity = "Nudity",
  violence = "Violence/gore", drugs = "Drugs/alcohol", other = "Other",
}

local SEP = package.config:sub(1, 1)
M.SEP = SEP

---------------------------------------------------------------------------
-- Files & paths
---------------------------------------------------------------------------

function M.join(...) return table.concat({ ... }, SEP) end

local function open(path, mode)
  local f = io.open(path, mode)
  if f then return f end
  -- vlc.io handles UTF-8 paths on Windows
  if vlc and vlc.io and vlc.io.open then
    local ok, vf = pcall(vlc.io.open, path, mode)
    if ok and vf then return vf end
  end
  return nil
end
M.open = open

function M.read_file(path)
  local f = open(path, "rb")
  if not f then return nil end
  local s = f:read("*a")
  f:close()
  return s
end

function M.write_file(path, s)
  local f = open(path, "wb")
  if not f then return false, "cannot write " .. path end
  f:write(s)
  f:close()
  return true
end

function M.exists(path)
  local f = open(path, "rb")
  if f then f:close() return true end
  return false
end

local function mkdir(p)
  if vlc and vlc.io and vlc.io.mkdir then pcall(vlc.io.mkdir, p, "0700") end
end

function M.datadir()
  local d = M.join(vlc.config.userdatadir(), "cleancuts")
  if not M._dirs_made then
    mkdir(d)
    for _, sub in ipairs({ "library", "subs", "export" }) do mkdir(M.join(d, sub)) end
    M._dirs_made = true
  end
  return d
end

function M.load_json(path)
  local s = M.read_file(path)
  if not s then return nil end
  local obj, _, err = json.decode(s)
  if err or type(obj) ~= "table" then return nil, err or "invalid JSON" end
  return obj
end

function M.save_json(path, obj)
  return M.write_file(path, json.encode(obj, { indent = true }))
end

M.json = json

---------------------------------------------------------------------------
-- Settings (per viewer, never shared)
---------------------------------------------------------------------------

M.DEFAULT_SETTINGS = {
  enabled = true,
  categories = { language = true, sexual = true, nudity = true, violence = true, drugs = true, other = true },
  auto_mute_subtitles = true,  -- mute swear words found in the video's .srt, even without a filter file
  mask_subtitles = true,       -- show a copy of the subtitles with swear words replaced by ****
  mute_mode = "word",          -- "word" (estimated word timing) or "line" (whole subtitle line)
}

function M.settings_path() return M.join(M.datadir(), "settings.json") end

function M.load_settings()
  local s = M.load_json(M.settings_path()) or {}
  local out = {}
  for k, v in pairs(M.DEFAULT_SETTINGS) do
    if k == "categories" then
      out.categories = {}
      for c, on in pairs(v) do
        local user = s.categories and s.categories[c]
        if user == nil then out.categories[c] = on else out.categories[c] = user end
      end
    elseif s[k] == nil then out[k] = v else out[k] = s[k] end
  end
  return out
end

function M.save_settings(s) return M.save_json(M.settings_path(), s) end

---------------------------------------------------------------------------
-- Word list
---------------------------------------------------------------------------

M.DEFAULT_WORDS = [[
# Clean Cuts word list
# One word or phrase per line. Matching is case-insensitive and whole-word only.
# A trailing * matches any ending:  damn*  ->  damn, damned, damnit
# Lines starting with # are ignored. Edit freely; changes apply to the next video you open.

# Strong profanity
fuck*
motherfuck*
shit*
bullshit*
horseshit*
bitch*
bastard*
asshole*
ass
asses
badass*
dumbass*
jackass*
dick
dicks
dickhead*
cock
cocks
cocksucker*
pussy
pussies
cunt*
twat*
prick
pricks
wank*
whore*
slut*
piss
pissed
pissing

# Milder words (delete any you don't mind)
damn*
goddamn*
goddam*
hell
crap
crappy

# Slurs
nigga*
nigger*
fag
fags
faggot*
retard
retarded
spic
spics
chink
chinks
kike*
wetback*
tranny

# Religious exclamations (remove the # to filter these too)
#oh my god
#jesus christ
#jesus
#christ
#god
#lord
]]

function M.words_path() return M.join(M.datadir(), "words.txt") end

local function escape_pattern(s) return (s:gsub("[%^%$%(%)%%%.%[%]%*%+%-%?]", "%%%0")) end

function M.compile_words(text)
  local words = {}
  for line in (text .. "\n"):gmatch("([^\r\n]*)\r?\n") do
    line = line:gsub("^%s+", ""):gsub("%s+$", ""):lower()
    if line ~= "" and not line:match("^#") then
      local wildcard = line:sub(-1) == "*"
      if wildcard then line = line:sub(1, -2) end
      local p = escape_pattern(line):gsub("%s+", "%%s+")
      if wildcard then p = p .. "%w*" end
      words[#words + 1] = { word = line, pat = "%f[%w]" .. p .. "%f[%W]" }
    end
  end
  return words
end

function M.load_words()
  local path = M.words_path()
  local text = M.read_file(path)
  if not text then
    M.write_file(path, M.DEFAULT_WORDS)
    text = M.DEFAULT_WORDS
  end
  return M.compile_words(text)
end

---------------------------------------------------------------------------
-- Subtitles
---------------------------------------------------------------------------

function M.parse_srt(text)
  local cues = {}
  if not text then return cues end
  text = text:gsub("^\239\187\191", ""):gsub("\r\n", "\n"):gsub("\r", "\n")
  for block in (text .. "\n\n"):gmatch("(.-)\n[ \t]*\n") do
    local h1, m1, s1, f1, h2, m2, s2, f2, body = block:match(
      "(%d+):(%d+):(%d+)[,.](%d+)%s*%-%->%s*(%d+):(%d+):(%d+)[,.](%d+)[^\n]*\n?(.*)")
    if h1 then
      local function t(h, m, s, f) return tonumber(h) * 3600 + tonumber(m) * 60 + tonumber(s) + tonumber(f) / 10 ^ #f end
      cues[#cues + 1] = { start = t(h1, m1, s1, f1), stop = t(h2, m2, s2, f2), text = body }
    end
  end
  table.sort(cues, function(a, b) return a.start < b.start end)
  return cues
end

local function fmt_srt_time(t)
  if t < 0 then t = 0 end
  local ms = math.floor(t * 1000 + 0.5)
  return string.format("%02d:%02d:%02d,%03d", math.floor(ms / 3600000), math.floor(ms / 60000) % 60,
    math.floor(ms / 1000) % 60, ms % 1000)
end

function M.format_srt(cues)
  local out = {}
  for i, c in ipairs(cues) do
    out[#out + 1] = string.format("%d\n%s --> %s\n%s\n", i, fmt_srt_time(c.start), fmt_srt_time(c.stop), c.text)
  end
  return table.concat(out, "\n")
end

-- Returns sorted, merged {s, e} byte spans of matched words in text.
function M.find_words(text, words)
  local low = text:lower()
  local spans = {}
  for _, w in ipairs(words) do
    local init = 1
    while true do
      local s, e = low:find(w.pat, init)
      if not s then break end
      spans[#spans + 1] = { s, e }
      init = e + 1
    end
  end
  table.sort(spans, function(a, b) return a[1] < b[1] end)
  local merged = {}
  for _, sp in ipairs(spans) do
    local last = merged[#merged]
    if last and sp[1] <= last[2] + 1 then
      if sp[2] > last[2] then last[2] = sp[2] end
    else
      merged[#merged + 1] = { sp[1], sp[2] }
    end
  end
  return merged
end

function M.mask_text(text, spans)
  if #spans == 0 then return text end
  local parts, pos = {}, 1
  for _, sp in ipairs(spans) do
    parts[#parts + 1] = text:sub(pos, sp[1] - 1)
    parts[#parts + 1] = string.rep("*", sp[2] - sp[1] + 1)
    pos = sp[2] + 1
  end
  parts[#parts + 1] = text:sub(pos)
  return table.concat(parts)
end

-- Scan subtitle cues for words. Returns mute events (cue timeline), masked cues, and hit count.
function M.scan_cues(cues, words, mode)
  local events, masked, hits = {}, {}, 0
  for i, c in ipairs(cues) do
    local spans = M.find_words(c.text, words)
    if #spans > 0 then
      hits = hits + #spans
      if mode == "line" then
        events[#events + 1] = { start = c.start - 0.1, ["end"] = c.stop + 0.1, action = "mute", category = "language" }
      else
        -- Estimate when each word is spoken from its position in the line.
        local len, dur = math.max(#c.text, 1), c.stop - c.start
        for _, sp in ipairs(spans) do
          local a = c.start + dur * (sp[1] - 1) / len - 0.35
          local b = c.start + dur * sp[2] / len + 0.45
          a = math.max(a, c.start - 0.25)
          b = math.min(b, c.stop + 0.25)
          events[#events + 1] = { start = a, ["end"] = b, action = "mute", category = "language" }
        end
      end
    end
    masked[i] = { start = c.start, stop = c.stop, text = M.mask_text(c.text, spans) }
  end
  return M.merge_events(events), masked, hits
end

-- Find an .srt that belongs to a video file (same base name), excluding our own output.
function M.find_local_srt(video_path)
  if not video_path then return nil end
  local dir, file = video_path:match("^(.*)[/\\]([^/\\]+)$")
  if not dir then return nil end
  local base = file:gsub("%.[^%.]+$", "")
  for _, suffix in ipairs({ ".srt", ".en.srt", ".eng.srt", ".English.srt", ".english.srt" }) do
    local p = M.join(dir, base .. suffix)
    if M.exists(p) then return p end
  end
  if vlc and vlc.io and vlc.io.readdir then
    local ok, list = pcall(vlc.io.readdir, dir)
    if ok and list then
      table.sort(list)
      local lbase = base:lower()
      for _, name in ipairs(list) do
        local l = name:lower()
        if l:sub(1, #lbase) == lbase and l:match("%.srt$") and not l:match("%.clean%.srt$") then
          return M.join(dir, name)
        end
      end
    end
  end
  return nil
end

-- Parse ASS/SSA text tracks exported by mkvextract. Bitmap subtitle formats are
-- deliberately not OCR'd: when we cannot read the selected track, return no cues.
function M.parse_ass(text)
  local cues, format = {}, nil
  if not text then return cues end
  text = text:gsub("^\239\187\191", ""):gsub("\r\n", "\n"):gsub("\r", "\n")
  local function fields(line)
    local out = {}
    for part in (line .. ","):gmatch("(.-),") do out[#out + 1] = M.trim(part) end
    return out
  end
  local function ass_time(s)
    local h, m, sec, cs = s:match("^(%d+):(%d%d):(%d%d)%.(%d%d)$")
    if not h then return nil end
    return tonumber(h) * 3600 + tonumber(m) * 60 + tonumber(sec) + tonumber(cs) / 100
  end
  for line in (text .. "\n"):gmatch("(.-)\n") do
    if line:match("^%s*Format:") then
      format = fields(line:gsub("^%s*Format:%s*", ""))
    elseif line:match("^Dialogue:") and format then
      local rest, values = line:gsub("^Dialogue:%s*", ""), {}
      -- Text is last in ASS's Format declaration and may contain commas.
      for i = 1, #format - 1 do
        local p, n = rest:find("^([^,]*),")
        if not p then values[#values + 1] = rest; rest = ""; break end
        values[#values + 1], rest = n and rest:sub(1, n - 1) or "", rest:sub(n + 1)
      end
      values[#values + 1] = rest
      local ix = {}
      for i, key in ipairs(format) do ix[key:lower()] = i end
      local start = ass_time(values[ix.start] or "")
      local stop = ass_time(values[ix["end"]] or "")
      local body = values[ix.text] or ""
      if start and stop and stop > start then
        body = body:gsub("{[^}]*}", ""):gsub("\\[Nn]", "\n"):gsub("\\h", " ")
        cues[#cues + 1] = { start = start, stop = stop, text = body }
      end
    end
  end
  table.sort(cues, function(a, b) return a.start < b.start end)
  return cues
end

local function shell_quote(s)
  return "'" .. tostring(s):gsub("'", "'\\''") .. "'"
end

local function command_output(command)
  if not io.popen then return nil end
  local ok, pipe = pcall(io.popen, command, "r")
  if not ok or not pipe then return nil end
  local output = pipe:read("*a")
  pcall(function() pipe:close() end)
  return output
end

local tool_cache = {}
local function mkvtool(name)
  if tool_cache[name] ~= nil then return tool_cache[name] or nil end
  local candidates = { name, "/opt/homebrew/bin/" .. name, "/usr/local/bin/" .. name,
    "/Applications/MKVToolNix.app/Contents/MacOS/" .. name }
  for _, path in ipairs(candidates) do
    local version = command_output(shell_quote(path) .. " --version 2>/dev/null")
    if version and version:lower():find(name .. " v", 1, true) then
      tool_cache[name] = path
      return path
    end
  end
  tool_cache[name] = false
  return nil
end

-- Map VLC's selected subtitle choice to Matroska's ordered subtitle tracks.
-- The count and visible label must agree before extraction; if VLC has extra,
-- missing or ambiguous tracks, fail closed instead of guessing a language.
function M.load_selected_mkv_subtitles(media, input)
  if not media or not media.path or not input or M.SEP == "\\" then return nil, nil, "unavailable" end
  if not media.path:lower():match("%.mkv$") then return nil, nil, "not-mkv" end
  local ok, selected = pcall(vlc.var.get, input, "spu-es")
  if not ok or type(selected) ~= "number" or selected < 0 then return nil, nil, "no-track" end
  local ok_list, values, labels = pcall(vlc.var.get_list, input, "spu-es")
  if not ok_list or type(values) ~= "table" or type(labels) ~= "table" then return nil, nil, "unavailable" end
  local selected_order, selected_label, vlc_count = nil, nil, 0
  for i, value in ipairs(values) do
    local id = tonumber(value)
    if id and id >= 0 then
      vlc_count = vlc_count + 1
      if id == selected then selected_order, selected_label = vlc_count, labels[i] end
    end
  end
  if not selected_order then return nil, nil, "unavailable" end

  local merge_tool, extract_tool = mkvtool("mkvmerge"), mkvtool("mkvextract")
  if not merge_tool or not extract_tool then return nil, nil, "unavailable" end
  local listing = command_output(shell_quote(merge_tool) .. " -J " .. shell_quote(media.path) .. " 2>/dev/null")
  if not listing then return nil, nil, "unavailable" end
  local doc, _, err = M.json.decode(listing)
  if err or type(doc) ~= "table" then return nil, nil, "unavailable" end
  local tracks = {}
  for _, track in ipairs(doc.tracks or {}) do
    if track.type == "subtitles" then tracks[#tracks + 1] = track end
  end
  table.sort(tracks, function(a, b)
    return tonumber(a.properties and a.properties.number or 0) < tonumber(b.properties and b.properties.number or 0)
  end)
  if #tracks ~= vlc_count then return nil, nil, "unavailable" end
  local chosen = tracks[selected_order]
  if not chosen then return nil, nil, "unavailable" end

  local props = chosen.properties or {}
  local function norm(s) return (tostring(s or ""):lower():gsub("[^%w]", "")) end
  local label = norm(selected_label)
  local name = norm(props.track_name)
  if name ~= "" and not label:find(name, 1, true) then return nil, nil, "unavailable" end
  if name == "" then
    local lang = (props.language_ietf or props.language or ""):lower():match("^([a-z]+)") or ""
    local language_names = {
      en = "english", eng = "english", fr = "french", fra = "french", fre = "french",
      es = "spanish", spa = "spanish", de = "german", deu = "german", ger = "german",
      it = "italian", ita = "italian", pt = "portuguese", por = "portuguese",
      ja = "japanese", jpn = "japanese", zh = "chinese", zho = "chinese", chi = "chinese",
      ko = "korean", kor = "korean", ru = "russian", rus = "russian", nl = "dutch",
      nld = "dutch", dut = "dutch", und = "undetermined",
    }
    local expected = norm(language_names[lang] or "")
    if expected ~= "" and expected ~= "undetermined" and not label:find(expected, 1, true) then
      return nil, nil, "unavailable"
    end
  end

  local codec = chosen.properties and chosen.properties.codec_id or ""
  local ext
  if codec == "S_TEXT/UTF8" or codec == "S_TEXT/ASCII" then ext = "srt"
  elseif codec == "S_TEXT/ASS" or codec == "S_ASS" then ext = "ass"
  elseif codec == "S_TEXT/SSA" then ext = "ssa"
  else return nil, nil, "unreadable" end -- Includes PGS/VobSub and unknown/image codecs.

  local track_id = tonumber(chosen.id)
  if not track_id or track_id < 0 or track_id ~= math.floor(track_id) then return nil, nil, "unreadable" end
  local key = M.media_hash(media) or M.slug(media.filename or media.name)
  local target = M.join(M.datadir(), "embedded-" .. key .. "-track" .. track_id .. "." .. ext)
  if not M.exists(target) then
    local command = shell_quote(extract_tool) .. " tracks " .. shell_quote(media.path) .. " " ..
      tostring(track_id) .. ":" .. shell_quote(target) .. " >/dev/null 2>&1"
    command_output(command)
  end
  local contents = M.read_file(target)
  if not contents or #contents == 0 then return nil, nil, "unreadable" end
  local cues = ext == "srt" and M.parse_srt(contents) or M.parse_ass(contents)
  if #cues == 0 then return nil, nil, "unreadable" end
  return cues, string.format("embedded %s subtitle (track ID %d)", codec, track_id), "ok"
end

function M.load_subtitles(media, input)
  if media and media.path and media.path:lower():match("%.mkv$") then
    local cues, source, status = M.load_selected_mkv_subtitles(media, input)
    if cues then return cues, source end
    -- Never silently substitute a sidecar or a different embedded language
    -- for a selected MKV track Clean Cuts could not identify and read.
    return nil
  end
  local srt = M.find_local_srt(media and media.path)
  if srt then return M.parse_srt(M.read_file(srt)), srt end
  local cues, source = M.load_selected_mkv_subtitles(media, input)
  if cues then return cues, source end
  return nil
end

function M.cue_starts(cues)
  local t = {}
  for i, c in ipairs(cues) do t[i] = math.floor(c.start * 100 + 0.5) / 100 end
  return t
end

---------------------------------------------------------------------------
-- Alignment: find scale/offset so that local ≈ ref * scale + offset
---------------------------------------------------------------------------

local function nearest(sorted, x)
  local lo, hi = 1, #sorted
  while lo < hi do
    local mid = math.floor((lo + hi) / 2)
    if sorted[mid] < x then lo = mid + 1 else hi = mid end
  end
  local best = sorted[lo]
  if lo > 1 and math.abs(sorted[lo - 1] - x) < math.abs(best - x) then best = sorted[lo - 1] end
  return best
end

function M.align(ref, loc)
  if #ref < 8 or #loc < 8 then return nil, "not enough subtitle lines to compare" end
  local BIN, WINDOW = 0.25, 600
  local best = { count = 0 }
  -- 1.0 = same speed; the others cover 25fps (PAL) vs 23.976fps releases.
  for _, scale in ipairs({ 1, 25 / 23.976, 23.976 / 25, 24 / 23.976, 23.976 / 24 }) do
    local hist, j0 = {}, 1
    for i = 1, #ref do
      local r = ref[i] * scale
      while j0 <= #loc and loc[j0] < r - WINDOW do j0 = j0 + 1 end
      local j = j0
      while j <= #loc and loc[j] <= r + WINDOW do
        local b = math.floor((loc[j] - r) / BIN + 0.5)
        hist[b] = (hist[b] or 0) + 1
        j = j + 1
      end
    end
    for b, n in pairs(hist) do
      local c = n + (hist[b - 1] or 0) + (hist[b + 1] or 0)
      if c > best.count then best = { count = c, scale = scale, offset = b * BIN } end
    end
  end
  if not best.scale then return nil, "could not line up the subtitles" end

  -- Pair up matching lines and fit a straight line through them.
  local xs, ys = {}, {}
  for i = 1, #ref do
    local p = ref[i] * best.scale + best.offset
    local l = nearest(loc, p)
    if math.abs(l - p) < 0.8 then xs[#xs + 1] = ref[i]; ys[#ys + 1] = l end
  end
  local n = #xs
  if n < 5 then return nil, "too few matching subtitle lines" end
  local mx, my = 0, 0
  for i = 1, n do mx = mx + xs[i]; my = my + ys[i] end
  mx, my = mx / n, my / n
  local sxx, sxy = 0, 0
  for i = 1, n do sxx = sxx + (xs[i] - mx) ^ 2; sxy = sxy + (xs[i] - mx) * (ys[i] - my) end
  local scale, offset = best.scale, best.offset
  if n >= 10 and sxx > 0 then
    local a = sxy / sxx
    if math.abs(a - best.scale) < 0.005 then scale = a end
  end
  -- Robust offset: median of residuals with the chosen scale.
  local d = {}
  for i = 1, n do d[i] = ys[i] - xs[i] * scale end
  table.sort(d)
  offset = d[math.floor((n + 1) / 2)]
  local quality = n / math.min(#ref, #loc)
  return { scale = scale, offset = offset, matched = n, quality = quality }
end

---------------------------------------------------------------------------
-- Media identity
---------------------------------------------------------------------------

-- OpenSubtitles-style hash: file size + 64-bit sum of first and last 64 KiB.
function M.oshash(path)
  local f = path and open(path, "rb")
  if not f then return nil end
  local size = f:seek("end")
  if not size or size < 65536 then f:close() return nil end
  local TWO32 = 4294967296
  local lo, hi = size % TWO32, math.floor(size / TWO32)
  local function add(data)
    if not data then return end
    for i = 1, #data - 7, 8 do
      local b1, b2, b3, b4, b5, b6, b7, b8 = data:byte(i, i + 7)
      lo = lo + b1 + b2 * 256 + b3 * 65536 + b4 * 16777216
      hi = hi + b5 + b6 * 256 + b7 * 65536 + b8 * 16777216
      if lo >= TWO32 then
        local c = math.floor(lo / TWO32)
        lo = lo - c * TWO32
        hi = hi + c
      end
    end
  end
  f:seek("set", 0); add(f:read(65536))
  f:seek("set", size - 65536); add(f:read(65536))
  f:close()
  return string.format("%08x%08x", hi % TWO32, lo), size
end

function M.current_media()
  if not vlc.object.input() then return nil end
  local item = vlc.input.item()
  if not item then return nil end
  local uri = item:uri()
  local m = { uri = uri, name = item:name(), duration = item:duration() }
  if uri and uri:match("^file://") then
    local ok, p = pcall(vlc.strings.make_path, uri)
    if ok and p then m.path = p end
    m.filename = m.path and m.path:match("([^/\\]+)$")
  end
  return m
end

function M.media_hash(media)
  if media.hash == nil and media.path then
    media.hash, media.size = M.oshash(media.path)
    if not media.hash then media.hash = false end
  end
  return media.hash or nil
end

-- "The.Show.Name.S02E05.1080p.mkv" -> "The Show Name", 2, 5
function M.guess_title(name)
  name = (name or ""):gsub("%.[%w]+$", "")
  local s = name:gsub("[%._]", " ")
  local title, se, ep = s:match("^(.-)%s*[Ss](%d+)%s*[Ee](%d+)")
  if not title then title, se, ep = s:match("^(.-)%s*(%d+)x(%d+)") end
  if title then return M.trim(title), tonumber(se), tonumber(ep) end
  -- Movie: title is everything before the last plausible year ("Blade Runner 2049 (2017)").
  local init, year = 1, nil
  local max_year = tonumber(os.date("%Y")) + 1
  while true do
    local a, b, y = s:find("%f[%d](%d%d%d%d)%f[%D]", init)
    if not a then break end
    local n = tonumber(y)
    if a > 1 and n >= 1920 and n <= max_year then
      title, year = s:sub(1, a - 1):gsub("[%(%[%s]+$", ""), n
    end
    init = b + 1
  end
  title = title or s:gsub("%s*%d%d%d%d?p.*$", "")
  return M.trim(title), nil, nil, year
end

function M.trim(s) return ((s or ""):gsub("^%s+", ""):gsub("%s+$", "")) end

function M.slug(s)
  s = (s or "untitled"):lower():gsub("[^%w]+", "-"):gsub("^%-+", ""):gsub("%-+$", "")
  return s ~= "" and s or "untitled"
end

---------------------------------------------------------------------------
-- Filters
---------------------------------------------------------------------------

function M.sidecar_path(video_path) return (video_path:gsub("%.[^%./\\]+$", "")) .. ".cleancuts.json" end

function M.library_path(hash) return M.join(M.datadir(), "library", hash .. ".json") end

-- Find the filter for the playing media: next to the video first, then the personal library.
function M.load_for_media(media)
  if not media or not media.path then return nil end
  local side = M.sidecar_path(media.path)
  local f = M.load_json(side)
  if f then return f, side end
  local h = M.media_hash(media)
  if h then
    local p = M.library_path(h)
    f = M.load_json(p)
    if f then return f, p end
  end
  return nil
end

function M.default_save_path(media)
  local h = M.media_hash(media)
  if h then return M.library_path(h) end
  if media.path then return M.sidecar_path(media.path) end
  return M.join(M.datadir(), "library", M.slug(media.name) .. ".json")
end

function M.new_filter(media)
  local title, season, episode, year = M.guess_title(media.filename or media.name)
  local f = {
    format = "cleancuts", version = 1,
    title = title, season = season, episode = episode, year = year,
    author = "", notes = "",
    media = { duration = media.duration, oshash = M.media_hash(media), size = media.size, filename = media.filename },
    events = {},
    ["local"] = { offset = 0, scale = 1, method = "exact" },
  }
  local cues = M.load_subtitles(media, vlc.object.input())
  if cues then f.sync = { cues = M.cue_starts(cues) } end
  return f
end

-- Work out how this copy of the video lines up with the filter's reference copy.
-- Returns a short status string. Saves the result if it changed.
function M.ensure_alignment(filter, media, path, force)
  filter["local"] = filter["local"] or {}
  local L = filter["local"]
  if not force and L.method then return M.describe_alignment(filter) end
  local h = M.media_hash(media)
  if filter.media and filter.media.oshash and h and filter.media.oshash == h then
    L.offset, L.scale, L.method = 0, 1, "exact"
  else
    local cues = M.load_subtitles(media, vlc.object.input())
    if filter.sync and filter.sync.cues and cues then
      local res, err = M.align(filter.sync.cues, M.cue_starts(cues))
      if res then
        L.offset, L.scale, L.method, L.matched, L.quality = res.offset, res.scale, "auto", res.matched, res.quality
      else
        L.offset, L.scale, L.method, L.note = L.offset or 0, L.scale or 1, "manual", err
      end
    else
      L.offset, L.scale, L.method = L.offset or 0, L.scale or 1, "manual"
      L.note = cues and "filter has no subtitle timing" or "no readable subtitle track selected"
    end
  end
  if path then M.save_json(path, filter) end
  return M.describe_alignment(filter)
end

function M.describe_alignment(filter)
  local L = filter["local"] or {}
  local off = string.format("%+.2fs", L.offset or 0)
  if L.method == "exact" then return "exact same file, no offset" end
  if L.method == "auto" then
    local s = "auto-aligned " .. off
    if L.scale and math.abs(L.scale - 1) > 0.0005 then s = s .. string.format(" (speed x%.4f)", L.scale) end
    if L.quality and L.quality < 0.3 then s = s .. " — weak match, check it" end
    return s
  end
  return "manual offset " .. off .. (L.note and (" (" .. L.note .. ")") or "")
end

function M.to_local(filter, t)
  local L = filter["local"] or {}
  return t * (L.scale or 1) + (L.offset or 0)
end

function M.to_ref(filter, t)
  local L = filter["local"] or {}
  return (t - (L.offset or 0)) / (L.scale or 1)
end

function M.sort_events(events)
  table.sort(events, function(a, b)
    if a.start ~= b.start then return a.start < b.start end
    return a["end"] < b["end"]
  end)
  return events
end

-- Merge overlapping events with the same action and category.
function M.merge_events(events)
  M.sort_events(events)
  local out = {}
  for _, e in ipairs(events) do
    local merged = false
    for i = #out, math.max(1, #out - 5), -1 do
      local o = out[i]
      if o.action == e.action and o.category == e.category and e.start <= o["end"] + 0.05 then
        if e["end"] > o["end"] then o["end"] = e["end"] end
        merged = true
        break
      end
    end
    if not merged then out[#out + 1] = e end
  end
  return out
end

-- Events in this copy's timeline, limited to categories the viewer has turned on.
function M.local_events(filter, settings)
  local out = {}
  for _, e in ipairs(filter.events or {}) do
    local cat = e.category or "other"
    if not settings or settings.categories[cat] ~= false then
      out[#out + 1] = {
        start = M.to_local(filter, e.start), stop = M.to_local(filter, e["end"]),
        action = e.action, category = cat,
      }
    end
  end
  table.sort(out, function(a, b) return a.start < b.start end)
  return out
end

function M.count_events(filter)
  local skips, mutes = 0, 0
  for _, e in ipairs(filter.events or {}) do
    if e.action == "skip" then skips = skips + 1 else mutes = mutes + 1 end
  end
  return skips, mutes
end

-- Copy of the filter suitable for sharing (no per-viewer data).
function M.export_copy(filter)
  local copy = {}
  for k, v in pairs(filter) do if k ~= "local" then copy[k] = v end end
  copy.format, copy.version = "cleancuts", 1
  return copy
end

function M.export_name(filter)
  local name = M.slug(filter.title)
  if filter.season and filter.episode then
    name = name .. string.format("-s%02de%02d", filter.season, filter.episode)
  elseif filter.year then
    name = name .. "-" .. filter.year
  end
  return name
end

-- Path inside the community repo: filters/<title>/<s01e02|title>.json
function M.repo_path(filter)
  local dir = M.slug(filter.title)
  local file = (filter.season and filter.episode) and string.format("s%02de%02d", filter.season, filter.episode)
    or (filter.year and tostring(filter.year)) or dir
  return "filters/" .. dir .. "/" .. file .. ".json"
end

---------------------------------------------------------------------------
-- Clean subtitles
---------------------------------------------------------------------------

function M.write_clean_srt(masked_cues, media)
  local name = (M.media_hash(media) or M.slug(media.filename or media.name)) .. ".clean.srt"
  local path = M.join(M.datadir(), "subs", name)
  local ok = M.write_file(path, M.format_srt(masked_cues))
  return ok and path or nil
end

---------------------------------------------------------------------------
-- Communication with the background script
---------------------------------------------------------------------------

M.REV_VAR = "cleancuts-rev"
M.ALIVE_VAR = "cleancuts-intf"
M.TEST_MUTE_UNTIL_VAR = "cleancuts-test-mute-until"
M.TEST_SKIP_TO_VAR = "cleancuts-test-skip-to"

-- Tell the background script to reload the filter.
function M.signal_reload()
  local lib = vlc.object.libvlc()
  local ok, rev = pcall(vlc.var.get, lib, M.REV_VAR)
  if ok and type(rev) == "number" then pcall(vlc.var.set, lib, M.REV_VAR, rev + 1) return true end
  return false
end

function M.intf_running()
  local ok, v = pcall(vlc.var.get, vlc.object.libvlc(), M.ALIVE_VAR)
  return ok and v ~= nil
end

---------------------------------------------------------------------------
-- Online library
---------------------------------------------------------------------------

function M.fetch(url)
  local ok, s = pcall(vlc.stream, url)
  if not ok or not s then return nil, "could not connect" end
  local parts = {}
  while true do
    local chunk = s:read(65536)
    if not chunk or chunk == "" then break end
    parts[#parts + 1] = chunk
  end
  if #parts == 0 then return nil, "empty response" end
  return table.concat(parts)
end

function M.fetch_index()
  local body, err = M.fetch(M.INDEX_URL)
  if not body then return nil, err end
  local idx, _, jerr = json.decode(body)
  if jerr or type(idx) ~= "table" then return nil, "bad index file" end
  return idx.filters or idx
end

local function tokens(s)
  local t = {}
  for w in (s or ""):lower():gmatch("%w+") do t[w] = true end
  return t
end

-- Rank index entries against a search string and (optionally) the playing media.
function M.search_index(entries, query, media)
  local _, qs, qe = M.guess_title(query)
  local q = tokens(M.guess_title(query))
  local h = media and M.media_hash(media)
  local results = {}
  for _, e in ipairs(entries) do
    local score = 0
    if h and e.oshash == h then score = score + 1000 end
    local et = tokens(e.title)
    for w in pairs(q) do if et[w] then score = score + 10 end end
    if qs and e.season == qs then score = score + 5 end
    if qe and e.episode == qe then score = score + 5 end
    if media and media.duration and e.duration and math.abs(media.duration - e.duration) < 120 then
      score = score + 2
    end
    if score >= 10 then results[#results + 1] = { entry = e, score = score, exact = (h and e.oshash == h) } end
  end
  table.sort(results, function(a, b) return a.score > b.score end)
  return results
end

---------------------------------------------------------------------------
-- Formatting
---------------------------------------------------------------------------

function M.fmt_time(t)
  if not t then return "--:--" end
  local neg = t < 0
  t = math.abs(t)
  local h = math.floor(t / 3600)
  local m = math.floor(t / 60) % 60
  local s = t - math.floor(t / 60) * 60
  local str = h > 0 and string.format("%d:%02d:%04.1f", h, m, s) or string.format("%d:%04.1f", m, s)
  return (neg and "-" or "") .. str
end

return M

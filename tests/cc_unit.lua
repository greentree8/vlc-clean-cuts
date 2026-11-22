-- Unit tests for the cleancuts module. Run inside VLC (see run_tests.sh).
local cc = require "cleancuts"
local out = io.open(os.getenv("CC_RESULTS"), "a")
local function check(name, cond, info)
  out:write((cond and "PASS " or "FAIL ") .. "unit: " .. name .. (info ~= nil and (" — " .. tostring(info)) or "") .. "\n")
end

-- Words & masking
local words = cc.compile_words(cc.DEFAULT_WORDS)
local s = "What the Hell, you dumbass! Hello shell. Fucking hell"
check("find_words", #cc.find_words(s, words) == 4, #cc.find_words(s, words))
local m = cc.mask_text("What the Hell, you dumbass!", cc.find_words("What the Hell, you dumbass!", words))
check("mask_text", m == "What the ****, you *******!", m)
check("no false positives", #cc.find_words("Hello, assume class passes Dickens scrap shellfish spice", words) == 0)
check("phrase", #cc.find_words("Oh  my God!", cc.compile_words("oh my god")) == 1)
check("comments ignored", #cc.compile_words("# hi\n\n  damn* \n#god") == 1)

-- SRT
local srt = "\239\187\1911\r\n00:00:01,000 --> 00:00:02,500\r\nHello there\r\n\r\n2\r\n00:00:40,000 --> 00:00:42,000\r\nWhat the hell is this shit?\r\n"
local cues = cc.parse_srt(srt)
check("parse_srt", #cues == 2 and cues[2].start == 40 and cues[1].stop == 2.5, #cues)
local mutes, masked, hits = cc.scan_cues(cues, words, "word")
check("scan hits", hits == 2, hits)
check("scan word mutes within line", #mutes >= 1 and mutes[1].start >= 39.75 and mutes[#mutes]["end"] <= 42.25)
check("masked cue", masked[2].text == "What the **** is this ****?", masked[2].text)
local lm = cc.scan_cues(cues, words, "line")
check("line mode", #lm == 1 and math.abs(lm[1].start - 39.9) < 1e-9 and math.abs(lm[1]["end"] - 42.1) < 1e-9)
check("srt roundtrip", #cc.parse_srt(cc.format_srt(masked)) == 2)

-- Alignment
math.randomseed(42)
local ref, t = {}, 5
for i = 1, 400 do t = t + 1 + math.random() * 6; ref[i] = t end
local function make(scale, off, drop)
  local l = {}
  for _, r in ipairs(ref) do if math.random() > drop then l[#l + 1] = r * scale + off + (math.random() - 0.5) * 0.1 end end
  for _ = 1, 40 do l[#l + 1] = math.random() * 2000 end -- extra lines only in this copy
  table.sort(l)
  return l
end
for _, c in ipairs({ { 1, 0 }, { 1, 3.5 }, { 1, -42.2 }, { 25 / 23.976, 1.2 }, { 23.976 / 25, -7 } }) do
  local res = cc.align(ref, make(c[1], c[2], 0.15))
  check(string.format("align scale=%.4f offset=%.1f", c[1], c[2]),
    res and math.abs(res.offset - c[2]) < 0.15 and math.abs(res.scale - c[1]) < 0.001,
    res and string.format("got %.3f x%.5f (%d matched)", res.offset, res.scale, res.matched))
end
local junk = {}
for i = 1, 300 do junk[i] = math.random() * 3000 end
table.sort(junk)
local res = cc.align(ref, junk)
check("align unrelated subs = weak", (not res) or res.quality < 0.3, res and res.quality)

-- Timeline mapping
local f = { events = { { start = 10, ["end"] = 20, action = "skip", category = "violence" } }, ["local"] = { offset = 2, scale = 1.5 } }
check("to_local/to_ref", cc.to_local(f, 10) == 17 and cc.to_ref(f, 17) == 10)
local le = cc.local_events(f, { categories = { violence = false } })
check("category off", #le == 0)
check("category on", #cc.local_events(f, { categories = { violence = true } }) == 1)
local merged = cc.merge_events({
  { start = 1, ["end"] = 3, action = "mute", category = "language" },
  { start = 2.5, ["end"] = 4, action = "mute", category = "language" },
  { start = 2, ["end"] = 5, action = "skip", category = "violence" } })
check("merge_events", #merged == 2, #merged)
check("export strips local", cc.export_copy(f)["local"] == nil)

-- Titles
local function gt(n, et, es, ee, ey)
  local a, b, c, d = cc.guess_title(n)
  check("guess_title " .. n, a == et and b == es and c == ee and d == ey,
    tostring(a) .. "|" .. tostring(b) .. "|" .. tostring(c) .. "|" .. tostring(d))
end
gt("The.Office.S02E05.720p.mkv", "The Office", 2, 5)
gt("Bluey 1x03.mp4", "Bluey", 1, 3)
gt("Top.Gun.Maverick.2022.1080p.BluRay.mkv", "Top Gun Maverick", nil, nil, 2022)
gt("Blade Runner 2049 (2017).mkv", "Blade Runner 2049", nil, nil, 2017)
gt("home_video.mp4", "home video")
check("repo_path", cc.repo_path({ title = "The Office", season = 2, episode = 5 }) == "filters/the-office/s02e05.json")

-- Search
local idx = {
  { title = "The Office", season = 2, episode = 5, path = "a" },
  { title = "The Office", season = 2, episode = 6, path = "b" },
  { title = "Bluey", season = 1, episode = 1, path = "c", oshash = "abc" },
}
local r = cc.search_index(idx, "the office S02E05", nil)
check("search ranks episode", r[1] and r[1].entry.path == "a" and #r == 2, #r)
r = cc.search_index(idx, "zzz", { hash = "abc" })
check("search by hash", r[1] and r[1].entry.path == "c" and r[1].exact)

-- Hash (compare with Python's implementation)
local h = cc.oshash(os.getenv("CC_MEDIA"))
check("oshash matches reference", h == os.getenv("CC_HASH"), tostring(h) .. " vs " .. tostring(os.getenv("CC_HASH")))

out:close()
vlc.misc.quit()

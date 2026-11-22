-- Drives the extension's dialog with a mock UI while a test file plays. Run inside VLC (see run_tests.sh).
local cc = require "cleancuts"
local out = io.open(os.getenv("CC_RESULTS"), "a")
local function check(name, cond, info)
  out:write((cond and "PASS " or "FAIL ") .. "extension: " .. name .. (info ~= nil and (" — " .. tostring(info)) or "") .. "\n")
  out:flush()
end
local function wait(sec) vlc.misc.mwait(vlc.misc.mdate() + sec * 1000000) end

-- Mock dialog ------------------------------------------------------------
local all, buttons = {}, {}
local function widget(kind, text)
  local x = { kind = kind, text = text or "", values = {}, checked = false }
  function x:set_text(t) self.text = t end
  function x:get_text() return self.text end
  function x:add_value(t, id) self.values[#self.values + 1] = { t = t, id = id }; if self.sel == nil then self.sel = id end end
  function x:get_value() for _, v in ipairs(self.values) do if v.id == self.sel then return v.id, v.t end end end
  function x:clear() self.values = {}; self.sel = nil end
  function x:get_selection() return self.sel and { [self.sel] = true } or {} end
  function x:get_checked() return self.checked end
  function x:set_checked(c) self.checked = c end
  all[#all + 1] = x
  return x
end
local function find(kind, n) local i = 0 for _, x in ipairs(all) do if x.kind == kind then i = i + 1 if i == (n or 1) then return x end end end end
vlc.dialog = function()
  local D = {}
  function D:add_label(t) return widget("label", t) end
  function D:add_button(t, fn) buttons[t] = fn; return widget("button", t) end
  function D:add_text_input(t) return widget("input", t) end
  function D:add_dropdown() return widget("dropdown") end
  function D:add_list() return widget("list") end
  function D:add_check_box(t, c) local x = widget("check", t); x.checked = c; return x end
  function D:show() end
  function D:update() end
  function D:delete() end
  return D
end
vlc.deactivate = function() end
local function click(name) local fn = buttons[name]; if not fn then check("button exists: " .. name, false) return end fn() end

-- Wait for playback -------------------------------------------------------
for _ = 1, 100 do
  local input = vlc.object.input()
  if input and vlc.var.get(input, "time") > 1000000 then break end
  wait(0.1)
end

dofile(os.getenv("CC_EXT"))
local desc = descriptor()
check("descriptor", desc.title == "Clean Cuts")
activate()
local status = find("label", 1)
check("status shows media", status.text:find("Test.Show.S01E02", 1, true) ~= nil, status.text)
check("warns background script missing", status.text:find("Background script not running", 1, true) ~= nil)
check("guessed title", find("input", 1).text == "Test Show" and find("input", 2).text == "1" and find("input", 3).text == "2",
  find("input", 1).text .. "|" .. find("input", 2).text .. "|" .. find("input", 3).text)

local libpath = cc.library_path(os.getenv("CC_HASH"))
local function saved() return cc.load_json(libpath) end

-- Mark a skip
local input = vlc.object.input()
vlc.var.set(input, "time", 5000000)
wait(0.4)
click("Mark start")
wait(1.5)
click("Mark end")
local f = saved()
check("mark start/end saved", f and #f.events == 1 and f.events[1].action == "skip", f and #f.events)
if f and f.events[1] then
  local len = f.events[1]["end"] - f.events[1].start
  check("marked length ~1.5s", len > 1.2 and len < 2.0, len)
end
check("filter has subtitle timing", f and f.sync and #f.sync.cues == 28)

-- Quick mute
click("Mute last 3s")
f = saved()
check("mute last 3s", f and #f.events == 2)

-- Subtitle scan
click("Add subtitle swear words to this filter")
f = saved()
local scanned = 0
for _, e in ipairs(f.events) do if e.note == "subtitle scan" then scanned = scanned + 1 end end
check("subtitle scan added mutes", scanned >= 1, scanned)
click("Add subtitle swear words to this filter")
f = saved()
local scanned2 = 0
for _, e in ipairs(f.events) do if e.note == "subtitle scan" then scanned2 = scanned2 + 1 end end
check("rescan replaces, not duplicates", scanned2 == scanned, scanned2)

-- Nudge & delete
local list = find("list", 1)
list.sel = 1
local before = f.events[1].start
click("Start +½s")
f = saved()
check("nudge start", math.abs(f.events[1].start - (before + 0.5)) < 1e-6 or f.events[1].start > before)
local n = #f.events
click("Delete")
f = saved()
check("delete", #f.events == n - 1)

-- Manual offset
click("+1s")
f = saved()
check("manual offset", f["local"].offset == 1 and f["local"].method == "manual")

-- Viewer settings
local violence = nil
for _, x in ipairs(all) do if x.kind == "check" and x.text == "Violence/gore" then violence = x end end
violence.checked = false
click("Apply settings")
check("settings saved", cc.load_settings().categories.violence == false)

-- Export
click("Export to share")
local exp = cc.load_json(cc.join(cc.datadir(), "export", "test-show-s01e02.json"))
check("export file", exp ~= nil)
check("export has no local data", exp and exp["local"] == nil)
check("export keeps sync", exp and exp.sync and #exp.sync.cues == 28)

deactivate()
out:close()
vlc.misc.quit()

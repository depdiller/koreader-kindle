-- luajit tools/test-koassistant-action-ids.lua FRONTEND KOASSISTANT_DIR SCRATCH [LEGACY_SERVICE]
local frontend, plugin, scratch, legacy = unpack(arg)
package.path = frontend .. "/?.lua;" .. plugin .. "/?.lua;" .. package.path
local function noop() end
package.loaded.logger = {info=noop, warn=noop, dbg=noop, err=noop}
package.loaded.koassistant_gettext = function(s) return s end
package.loaded["libs/libkoreader-lfs"] = {attributes=function() return nil end}
package.loaded["ffi/util"] = {orderedPairs=pairs}
package.loaded.util = {writeToFile=function(bytes, path)
    local f = assert(io.open(path, "wb"))
    assert(f:write("return ", bytes))
    assert(f:close())
end}
local LuaSettings = require("luasettings")
local Service = require("action_service")
local function action(name, id)
    return {text=name, prompt="Only " .. name, context="highlight", ui_id=id}
end
local function open(path, class)
    local service = (class or Service):new(LuaSettings:open(path))
    service.Actions = require("prompts.actions")
    return service
end

-- Older versions removed the final row but left references in settings.
local path = scratch .. "/legacy.lua"
local service = open(path, legacy and dofile(legacy))
if legacy then
    service:addUserAction(action("Alpha"))
    service:addUserAction(action("Bravo"))
    service:addToDictionaryPopup("ui_2")
    service:deleteUserAction(2)
else
    service.settings:saveSetting("custom_actions", {action("Alpha")})
    service.settings:saveSetting("dictionary_popup_actions", {"dictionary", "ui_2"})
    service.settings:flush()
end
local saved = dofile(path)
assert(#saved.custom_actions == 1 and saved.dictionary_popup_actions[2] == "ui_2")
service = open(path)
local added = service:addUserAction(action("Charlie"))
service = open(path)
for _, target in ipairs(service:getDictionaryPopupActionObjects(true)) do
    assert(target.id ~= "ui_2", "STALE_DICTIONARY_PIN: " .. target.id .. " → " .. target.text)
end
assert(added == "ui_3" and not service:getAction(nil, "ui_2"))
assert(service:getAction("highlight", "ui_1").text == "Alpha")
assert(service:getAction("highlight", added).text == "Charlie")

local other = scratch .. "/mixed.lua"
service = open(other)
service.settings:saveSetting("custom_actions", {
    action("Legacy"), action("Second", 2), action("Fraction", 0.5), action("Negative", -1),
    action("Duplicate", "ui_1"), action("Original", "ui_6"), action("Collision", "ui_6"),
})
service.settings:saveSetting("features", {gesture_actions={["highlight:ui_8"]=true}, dictionary_bypass_action="ui_9"})
service.settings:saveSetting("file_browser_actions", {{id="ui_10",context="book"}})
service.settings:saveSetting("disabled_actions", {["highlight:ui_11"]=true})
service.settings:saveSetting("input_highlight_actions", {"ui_12"})
service.settings:flush()
service = open(other)
service:loadActions()
local seen = {}
for i, row in ipairs(dofile(other).custom_actions) do
    assert(row.ui_id == "ui_" .. i)
    if row.context then
        assert(not seen[row.text])
        seen[row.text] = row.ui_id
        assert(service:getAction("highlight", row.ui_id).text == row.text)
    end
end
for _, name in ipairs({"Legacy", "Second", "Fraction", "Negative", "Duplicate", "Original", "Collision"}) do
    assert(seen[name], name)
end
assert(seen.Legacy == "ui_1" and seen.Second == "ui_2" and seen.Original == "ui_6")
assert(seen.Duplicate == "ui_13" and seen.Collision == "ui_14")
assert(service:updateUserAction(2, action("Renamed")))
assert(service:deleteUserAction(2) and not service:getAction(nil, "ui_2"))
for i = 8, 12 do assert(not service:getAction(nil, "ui_" .. i)) end
print("KOAssistant: legacy pins, invalid IDs and collisions passed")

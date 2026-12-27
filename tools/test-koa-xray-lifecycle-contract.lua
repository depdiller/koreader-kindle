-- Reuse the browser across ReaderUI instances. Run canceled work explicitly:
-- a UIManager callback already taken from the queue must still be harmless.
local tools = arg[0]:match("^(.*[/])") or "./"
local fixture = dofile(tools .. "test-assistant-fixture.lua")
local function noop() end
local function identity(v) return v end
local ui = { scheduled = {}, canceled = {} }
function ui:scheduleIn(delay, callback)
    assert(delay == 0.5)
    self.scheduled[#self.scheduled + 1] = callback
end
function ui:unschedule(callback) self.canceled[callback] = true end
function ui:nextTick(callback) self.tick = callback end
function ui:show(button) self.button = button end
function ui:close(button) assert(button == self.button); self.button = nil end

local reads, opened, restored = {}, {}, {}
local function cache(file, key)
    reads[#reads + 1] = { file, key }
    if file == "missing" then return nil end
    return { result = file }
end
local modules = {
    ["ui/uimanager"] = ui,
    ["ui/size"] = { radius = {} },
    ["ui/widget/button"] = { new = function(_, button)
        button.getSize = function() return { w = 100 } end
        return button
    end },
    ["ffi/util"] = { template = identity },
    device = { screen = { scaleBySize = function(_, n) return n end, getWidth = function() return 600 end } },
    logger = { warn = noop, info = noop },
    koassistant_gettext = identity,
    koassistant_request = {}, koassistant_dialogs = {}, koassistant_constants = {},
    koassistant_action_cache = { getXrayCache = cache, get = cache, describeBookSource = noop },
    koassistant_xray_parser = {
        isJSON = function(file) return file ~= "text" end,
        parse = function(file) return { characters = { { name = file } } } end,
        getItemName = function(item) return item.name end,
        getCategories = function() return { { key = "characters" } } end,
    },
    ["koassistant.app.cache.presentation"] = {},
    ["koassistant.app.cache.staleness"] = function(_, _, _, info) assert(info.skip_stale_popup) end,
    ["koassistant.reading.browser.setup"] = function(browser, data, metadata, reader)
        browser.ui, browser.metadata, browser.xray_data = reader, metadata, data
        browser._opening = { ui = reader, document = reader.document, file = reader.document.file }
    end,
    ["koassistant.reading.browser.main_menu"] = function(browser)
        opened[#opened + 1] = browser.metadata.book_file
    end,
}
for name in ("action_grid action_menu xray_viewport xray_connections"):gmatch("%S+") do
    modules["koassistant_ui." .. name] = {}
end
local widgets = [[
    categories aliases term_input wiki search cross_search export options artifacts pinned
    chapter_text details chapter_picker range_picker mentions chapter_items scan distribution
]]
for name in widgets:gmatch("%S+") do modules["koassistant.reading.browser." .. name] = {} end

local load = fixture(modules).require
local attach = load("koassistant.app.reader.attach")
local showXray = load("koassistant.app.cache.xray")
local overlay = load("koassistant.reading.browser.overlay")
local browser = load("koassistant_xray_browser")
local plugin = { syncDictionaryBypass = noop, syncHighlightBypass = noop, checkRecapReminder = noop }
load("koassistant.app.lifecycle")(plugin)
function plugin:showCacheViewer(info)
    assert(info.name == "X-Ray" and info.key == "_xray_cache")
    return showXray(self, {}, info, {}, nil, nil, modules.koassistant_action_cache)
end
function browser:showItemDetail(_, category, name)
    restored[#restored + 1] = category .. "/" .. name
end
function browser:showCategoryItems(cat) restored[#restored + 1] = cat.key end
function browser:showItemDistribution(_, category, name)
    restored[#restored + 1] = "distribution/" .. category .. "/" .. name
end

local function request(reader, name)
    browser._pending_reopen = {
        book_file = reader.ui.document.file,
        navigate_to = name and { category_key = "characters", item_name = name },
    }
    local before = #ui.scheduled
    reader:onReaderReady()
    assert(#ui.scheduled == before + 1 and not browser._pending_reopen)
    return ui.scheduled[before + 1]
end
local function open(file, target)
    local reader = setmetatable({ ui = { document = { file = file } } }, { __index = plugin })
    attach(reader, {})
    return reader, request(reader, target)
end

local a, stale = open("A", "A")
a:onCloseDocument()
local b, current = open("B", "B")
stale()
assert(#reads == 0 and #opened == 0, "closed reader reopened X-Ray")
assert(ui.canceled[stale] and not ui.canceled[current], "wrong task canceled")
assert(not browser._pending_navigate_to, "shared target while waiting for B")
current()
current()
assert(#reads == 1 and #opened == 1 and opened[1] == "B")
assert(#restored == 1 and restored[1] == "characters/B")

-- A replacement request wins even when the file and ReaderUI are unchanged.
local first = request(b, "B")
local second = request(b, nil)
first()
second()
assert(ui.canceled[first] and #reads == 2 and #opened == 2 and #restored == 1)
local changed = request(b, "B")
b.ui.document = { file = "B" }
changed()
assert(#reads == 2, "replacement document reused a pending request")
b:onCloseDocument()

for _, file in ipairs({ "missing", "text" }) do
    local reader, callback = open(file, "C")
    callback()
    assert(not browser._pending_navigate_to and #opened == 2)
    reader:onCloseDocument()
end
local c, plain = open("C")
plain()
assert(#opened == 3 and #restored == 1)

local function returnFromSearch()
    overlay.show(browser, { ui = c.ui, plugin_ref = c, category_key = "characters", item_name = "C" })
    ui.button.callback()
    assert(not ui.button)
    return ui.tick
end
returnFromSearch()()
assert(reads[#reads][1] == "C" and reads[#reads][2] == "_xray_cache")
assert(#opened == 4 and #restored == 3)
assert(restored[2] == "characters" and restored[3] == "distribution/characters/C")
local late = returnFromSearch()
local count = #reads
c:onCloseDocument()
late()
assert(#reads == count and #opened == 4 and #restored == 3, "search returned to a closed reader")
print("KOAssistant X-Ray lifecycle contract passed")

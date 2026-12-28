-- Run from the repository root with luajit tools/test-storage-button-layouts-contract.lua.
local frontend = "runtime/kindlehf-v2025.10/koreader/frontend/"
local dump = dofile(frontend .. "dump.lua")
local Settings = setfenv(assert(loadfile(frontend .. "luasettings.lua")), setmetatable({
    require = function() end,
}, { __index = _G }))()
local key = "kindle_button_layouts"
local writes, reads = 0, 0
local function wrap(data)
    local settings = Settings:wrap(data)
    function settings:readSetting(name, ...)
        reads = reads + 1
        assert(name == key and select("#", ...) == 0)
        return Settings.readSetting(self, name)
    end
    function settings:saveSetting(name, value)
        writes = writes + 1
        assert(name == key)
        return Settings.saveSetting(self, name, value)
    end
    return settings
end

local env = setmetatable({
    package = { loaded = {} },
    require = function(name)
        assert(name == "datastorage")
        return { getDataDir = function() return "home" end }
    end,
    dofile = function(path)
        local file = assert(path:match("^home/patches/kindlehf/layouts/([%w%-]+%.lua)$"))
        return dofile("addons/modules/kindlehf/layouts/" .. file)
    end,
}, { __index = _G })
local function start()
    setfenv(assert(loadfile("addons/patches/2-button-layouts.lua")), env)()
    return assert(env.package.loaded.kindle_button_layouts)
end

local settings = wrap({ unrelated = "unchanged" })
env.G_reader_settings = settings
local api = start()
assert(writes == 0 and reads == 0)
local stock = api.get()
assert(stock.showPin == false and stock.channels == "both" and stock.clearTap and stock.switchStyle == "icon")
local expected = {
    dict = { "vocab", "", "", "", "vocab word find highlight" },
    book = { "find highlight note copy translate lookup", "", "", "" },
    article = { "lookup note copy", "save", "", "", "lookup note copy save" },
    trans = { "translation", "", "note original both details", "", "translation note original both details" },
    clip = { "lookup note copy save", "", "", "lookup note copy" },
}
for owner, fields in pairs(expected) do
    local item = stock.layouts[owner]
    assert(item.flip == false and item.definition == false and not api.custom(owner))
    for index, row in ipairs({ "a", "b", "m", "icons" }) do
        assert(table.concat(item[row], " ") == fields[index], owner .. "." .. row)
    end
    local catalog, ids = api.catalog(owner), {}
    for i, action in ipairs(catalog) do
        ids[i] = action.id
        assert(type(action.text) == "string" and action.text ~= "")
        if action.icon then
            local file = assert(io.open("addons/icons/" .. action.icon .. ".svg", "r"))
            file:close()
        end
    end
    assert(table.concat(ids, " ") == (fields[5] or fields[1]), owner)
    catalog[1].id = "stale"
    assert(api.catalog(owner)[1].id == ids[1])
end
assert(#api.catalog("other") == 0 and not api.custom("other"))
assert(writes == 0 and settings.data[key] == nil)

-- Preview, cancel and apply use independent copies. Pin options are not layout overrides.
local discarded = api.defaults()
discarded.layouts.book.a[1] = "stale"
assert(api.get().layouts.book.a[1] == "find" and api.defaults().layouts.book.a[1] == "find")
local draft = api.get()
draft.showPin, draft.channels, draft.clearTap, draft.switchStyle = true, "dict", false, "text"
draft.layouts.clip.icons = { "copy", "note", "lookup" }
assert(api.apply(draft) and writes == 1)
for owner in pairs(expected) do assert(not api.custom(owner)) end
draft.channels = "trans"
local rows = draft.layouts
rows.dict.b, rows.dict.m = { "word" }, { "highlight", "find" }
rows.dict.icons, rows.dict.definition = { "word" }, true
rows.book.a[1], rows.book.a[2] = "highlight", "find"
rows.article.flip = true
rows.trans.a, rows.trans.m = { "translation", "note" }, { "original", "both", "details" }
rows.clip.icons = { "lookup" }
assert(api.get().channels == "dict" and not api.custom("book"))
assert(api.apply(draft) and writes == 2)
rows.dict.b[1] = "stale"
api.get().layouts.trans.a[2] = "stale"
assert(settings.data[key].layouts.dict.b[1] == "word")

-- Round-trip through KOReader's serializer without opening a settings file.
settings = wrap(assert(loadstring("return " .. dump(settings.data)))())
env.G_reader_settings = settings
api = start()
local restored = api.get()
assert(writes == 2 and restored.showPin and restored.channels == "trans")
assert(not restored.clearTap and restored.switchStyle == "text")
assert(restored.layouts.dict.b[1] == "word" and restored.layouts.dict.definition)
assert(restored.layouts.trans.a[2] == "note" and restored.layouts.book.a[1] == "highlight")
for owner in pairs(expected) do assert(api.custom(owner), owner) end

local function reject(value)
    local ok, reason = api.apply(value)
    assert(ok == nil and type(reason) == "string" and reason ~= "")
end

-- Reject damage as a whole. Reading it cannot enable Pin or repair settings on disk.
local saved = settings.data[key]
local function damaged(change)
    local sample = api.get()
    change(sample, sample.layouts)
    reject(sample)
    assert(saved == settings.data[key] and writes == 2)
    settings.data[key] = sample
    assert(not api.readForEdit() and not api.get().showPin and not api.custom("book"))
    assert(settings.data[key] == sample and writes == 2)
    settings.data[key] = saved
end
reject(nil)
reject(false)
reject("dict")
damaged(function(c) c.showPin = 1 end)
damaged(function(c) c.clearTap = nil end)
damaged(function(c) c.switchStyle = "image" end)
damaged(function(c) c.channels = "all" end)
damaged(function(c) c.layouts.other = {} end)
damaged(function(c) c.layouts.article = nil end)
damaged(function(c) c.layouts.trans.showPin = true end)
damaged(function(c) c.layouts.book.flip = "true" end)
damaged(function(c) c.layouts.dict.definition = {} end)
damaged(function(c) c.layouts.dict.a[1] = "word" end)
damaged(function(c) c.layouts.dict.a = {} end)
damaged(function(c) c.layouts.dict.m[1] = "provider" end)
damaged(function(c) c.layouts.book.a[2] = nil end)
damaged(function(c) c.layouts.book.m[1] = "lookup" end)
damaged(function(c) c.layouts.book.a.extra = true end)
damaged(function(c) c.layouts.book.a[0] = "lookup" end)
damaged(function(c) c.layouts.clip.icons[2] = "lookup" end)
damaged(function(c) c.layouts.clip.icons[2] = "save" end)
damaged(function(c) c.layouts.dict.icons = { "copy" } end)
damaged(function(c) c.layouts.dict.m = c.layouts end)
damaged(function(c) c.layouts.article.b = setmetatable({ "save" }, {}) end)
damaged(function(c, r) r.article.a[4], r.article.b = "save", {} end)
damaged(function(c, r) r.trans.b[1] = table.remove(r.trans.m) end)
damaged(function(c, r) r.clip.m[1] = table.remove(r.clip.a, 1) end)
damaged(function(c, r) r.trans.m[4] = table.remove(r.trans.a, 1) end)
damaged(function(c, r) r.book.m[1] = table.remove(r.book.a) end)

-- A failed read must never overwrite a previous profile. A failed write must
-- not publish the new layout, even if a backend changed state before failing.
env.G_reader_settings = nil
assert(not api.get().showPin)
reject(stock)
env.G_reader_settings = {}
reject(stock)
env.G_reader_settings = settings
local read, write = settings.readSetting, settings.saveSetting
settings.readSetting = function() error("unavailable") end
assert(not api.readForEdit() and not api.get().showPin)
reject(stock)
settings.readSetting = function() return nil, "unavailable" end
assert(not api.readForEdit())
reject(stock)
assert(writes == 2)
settings.readSetting = read
for _, fail in ipairs({
    function() error("read only") end,
    function() return false end,
    function() return true end,
    function(self, name, value)
        Settings.saveSetting(self, name, value)
        return nil, "interrupted"
    end,
    function(self, name, value)
        Settings.saveSetting(self, name, value)
        error("interrupted")
    end,
}) do
    settings.saveSetting = fail
    reject(stock)
    assert(settings.data[key] == saved and api.get().showPin)
end
settings.saveSetting = write
assert(api.apply(api.defaults()) and writes == 3)
assert(not start().get().showPin and settings.data.unrelated == "unchanged")
for owner in pairs(expected) do assert(not api.custom(owner)) end

-- A failed first write has no old value. Restore absence, not an explicit
-- default. Verification failure must also undo a successful save.
local fresh = Settings:wrap({})
env.G_reader_settings = fresh
function fresh:saveSetting(name, value)
    Settings.saveSetting(self, name, value)
    return false
end
reject(restored)
assert(next(fresh.data) == nil)
fresh.saveSetting = nil
function fresh:readSetting(name)
    if self:has(name) then error("readback unavailable") end
    return Settings.readSetting(self, name)
end
reject(restored)
assert(next(fresh.data) == nil)
fresh.readSetting = nil
fresh.data[key] = "unknown"
assert(not api.get().showPin and fresh.data[key] == "unknown")
assert(api.apply(restored) and api.get().showPin)
local create = dofile("addons/modules/kindlehf/layouts/settings.lua")
local model = dofile("addons/modules/kindlehf/layouts/model.lua")
local unavailable = create(model, function() error("profile not ready") end)
assert(not unavailable.get().showPin and not unavailable.apply(stock))
print("Button layouts: five catalogs, independent drafts, settings round-trip, rejection and recovery verified")

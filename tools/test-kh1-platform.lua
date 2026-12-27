-- Local policy and orchestration checks. Run with luajit tools/test-kh1-platform.lua.
local function isolated(name, operations)
    local chunk = assert(loadfile("addons/modules/kindlehf/platform/" .. name .. ".lua"))
    return setfenv(chunk, setmetatable(operations, {
        __index = function(_, key) error(name .. " requested " .. key) end,
        __newindex = function(_, key) error(name .. " wrote " .. key) end,
    }))()
end

local migrate = isolated("locale", { type = type, next = next })
local Library = isolated("library", {})
local newService = isolated("library-service", { ipairs = ipairs, table = { remove = table.remove } })

local function changes(profile)
    local result = {}
    for _, pair in ipairs(migrate(profile)) do
        assert(result[pair[1]] == nil, "duplicate setting " .. pair[1])
        result[pair[1]] = pair[2]
    end
    assert(result.language == "C" and result.kindle_english_ui_migrated)
    return result
end

assert(not migrate{ migrated = true, language = "de" })
local fresh = changes{}
assert(not fresh.keyboard_layout and not next(fresh.keyboard_layouts) and not fresh.last_migration_date)
local old = changes{ language = "ru" }
assert(old.keyboard_layout == "ru" and old.kindle_content_locale == "ru")
assert(old.keyboard_layouts.ru and old.keyboard_layouts.en and old.last_migration_date == 0)
local empty = {}
local current = changes{ language = "ru", migration_date = 20210831, layouts = empty }
assert(not next(empty) and not current.last_migration_date and table.concat(current.keyboard_layouts) == "enru")
assert(changes{language = "C"}.keyboard_layout == "en")
assert(not changes{language = "en"}.kindle_content_locale)
local custom = changes{ language = "ru", has_keyboard = true, layouts = { "de" } }
assert(not custom.keyboard_layout and not custom.keyboard_layouts and not custom.last_migration_date)

assert(not Library.restoreBrowser(nil))
assert(Library.restoreBrowser(true).coverbrowser)
local restore = Library.restoreBrowser(false)
assert(restore.projecttitle and restore.coverbrowser == nil)
assert(Library.sameView("mosaic_text", "mosaic_image"))
assert(Library.sameView(nil, "list_image_meta"))
assert(not Library.sameView("list_image_meta", "mosaic_image"))
assert(Library.status("simpleui", "standard", "simpleui") == "active")
assert(Library.status("simpleui", "standard", "standard") == "pending")

local retired = "d0ee38248c1792f8dae2ac629c8dd1d721c9d695bb51949757b2757f1c3b8209"
local events, disabled, migrated, installed, manual = {}, true, false, true, true
local function record(event) events[#events + 1] = event end
local function expect(trace)
    assert(table.concat(events, ",") == trace, table.concat(events, ","))
    events = {}
end
local loader = {}
local service = newService(Library, {
    discover = function(owner)
        assert(owner == loader)
        record("discover")
        return {
            {name = "projecttitle.koplugin", path = "retired", disabled = true},
            {name = "projecttitle.koplugin", path = "local"},
            {name = "projecttitle.koplugin", path = "missing"},
            {name = "projecttitle.koplugin", path = "retired", disabled = not manual},
            {name = "coverbrowser.koplugin", disabled = disabled},
            installed and {name = "simpleui.koplugin"} or nil,
        }
    end,
    digest = function(path)
        if path == "retired" then return retired end
        if path == "local" then return "other" end
    end,
    manualMigrated = function() return migrated end,
    browserDisabled = function()
        assert(not migrated, "completed migration must not consult later user overrides")
        return disabled
    end,
    enableBrowser = function()
        record("enable")
        disabled = false
    end,
    finishMigration = function()
        record("finish")
        migrated = true
    end,
    preference = function() return false, true end,
    saveChoice = function(change)
        assert(change.disable_simpleui)
        record("save")
    end,
    invalidatePlugins = function() record("invalidate") end,
})
local function update() record("update") end
local list = service.discover(loader)
expect("discover,enable,discover,finish")
assert(#list == 4 and list[1].path == "local" and list[2].path == "missing" and not list[3].disabled)
assert(service.choose("simpleui", "standard", update))
expect("save,invalidate,update")

-- A new scan must honor a manual override and invalidate a stale SimpleUI item.
disabled, installed = true, false
list = service.discover(loader)
assert(#list == 3 and list[3].disabled and not service.available("simpleui"))
assert(not service.choose("standard", "simpleui", update))
expect("discover")
migrated, manual = false, false
service.discover(loader)
expect("discover")
manual, disabled = true, false
service.discover(loader)
expect("discover,finish")
print("Locale migration, library discovery and layout decisions verified")

-- Installed only in the isolated SDL profile. The shipped patches and library
-- scenario still run from their original files.
local phase = ...
local output = assert(os.getenv("KINDLE_TEST_OUTPUT"))
local function record(...)
    local values = {}
    for i = 1, select("#", ...) do values[i] = tostring(select(i, ...)) end
    local file = assert(io.open(output .. "/state.tsv", "a"))
    assert(file:write(table.concat(values, "\t"), "\n"))
    assert(file:close())
end

local function locale(settings)
    local layouts = settings:readSetting("keyboard_layouts", {})
    local enabled = layouts.en and layouts.ru and "map:en,ru" or table.concat(layouts, ",")
    return settings:readSetting("language"), settings:readSetting("keyboard_layout"), enabled,
        settings:readSetting("kindle_content_locale"), settings:isTrue("kindle_english_ui_migrated")
end

if phase == "before" or phase == "after" then
    local Settings = require("luasettings")
    local path = require("datastorage"):getDataDir() .. "/settings.reader.lua"
    if phase == "before" then
        local flush, calls = Settings.flush, 0
        Settings.flush = function(self, ...)
            if self.file == path then calls = calls + 1 end
            return flush(self, ...)
        end
        _G.KINDLE_LOCALE_RESTORE = function()
            Settings.flush = flush
            _G.KINDLE_LOCALE_RESTORE = nil
            return calls
        end
    else
        record("writes", KINDLE_LOCALE_RESTORE())
    end
    record(phase, locale(Settings:open(path)))
    return
end

local ReaderUI = require("apps/reader/readerui")
local UIManager = require("ui/uimanager")
local screen = require("device").screen
local original = os.getenv("KINDLE_ORIGINAL_LIBRARY")
if original then
    local registry = require("document/documentregistry")
    local pdf = assert(os.getenv("KINDLE_LOCKED_PDF"))
    local exercise = assert(dofile(original))
    local quit = UIManager.quit
    UIManager.quit = function(self, ...)
        local manager = package.loaded.bookinfomanager
        if manager and manager:isExtractingInBackground() then
            local util = require("ffi/util")
            local time = require("ui/time")
            local deadline = time.now() + time.s(5)
            -- CoverBrowser can still read fixture books after the launcher removes its temporary profile.
            manager:terminateBackgroundJobs()
            for _, pid in ipairs(manager.subprocesses_pids) do
                while not util.isSubProcessDone(pid) do
                    assert(time.now() < deadline, "CoverBrowser child survived fixture shutdown")
                    util.usleep(10000)
                end
            end
            manager:collectSubprocesses()
            assert(not manager:isExtractingInBackground())
        end
        return quit(self, ...)
    end
    return function(...)
        -- highlight.png belongs to the revision-specific selection toolbar.
        -- Capture the actual Reader after dismissal, before the library opens.
        assert(ReaderUI.instance and UIManager:getTopmostVisibleWidget() == ReaderUI.instance)
        UIManager:forceRePaint()
        screen:shot(output .. "/library-reader.png")
        local shot, own = screen.shot, rawget(screen, "shot")
        screen.shot = function(self, path, ...)
            local frame = path:match("/([^/]+)%.png$")
            local flags = G_reader_settings:readSetting("plugins_disabled", {})
            local dialog = ReaderUI.password_dialog
            local reader = ReaderUI.instance
            record(frame, registry:getReferenceCount(pdf) or 0, dialog ~= nil,
                reader and reader.document.file == pdf or false, flags.simpleui or false,
                flags.coverbrowser or false, G_reader_settings:isTrue("kindle_library_legacy_projecttitle_migrated"))
            return shot(self, path, ...)
        end
        local ok, err = xpcall(exercise, debug.traceback, ...)
        screen.shot = own
        assert(ok, err)
    end
end

local time = require("ui/time")
local deadline = time.now() + time.s(20)
local function verify()
    local reader = ReaderUI.instance
    if not reader or UIManager:getTopmostVisibleWidget() ~= reader then
        assert(time.now() < deadline, "Reader did not become visible")
        UIManager:scheduleIn(0.05, verify)
        return
    end
    for name, loaded in pairs(require("userpatch").execution_status) do assert(loaded, name) end
    if os.getenv("KINDLE_CUSTOM_PROJECTTITLE") then
        local loader = require("pluginloader")
        local flags = G_reader_settings:readSetting("plugins_disabled", {})
        local plugin = assert(loader:getPluginInstance("projecttitle"))
        assert(plugin.local_fixture and not flags.projecttitle and flags.coverbrowser)
        assert(not G_reader_settings:has("kindle_library_legacy_projecttitle_migrated"))
        local count = 0
        for _, entry in ipairs(loader:_discover()) do
            if entry.name == "projecttitle.koplugin" and not entry.disabled then count = count + 1 end
        end
        record("projecttitle", count, flags.coverbrowser, G_reader_settings:readSetting("projecttitle_local_setting"))
    else
        local assistant = assert(reader.koassistant)
        local features = assistant.settings:readSetting("features")
        record("live", locale(G_reader_settings))
        record("translations", require("gettext")("Close"), require("koassistant_gettext")("Stop"),
            features.ui_language, features.ui_language_auto, features.kindle_english_ui_migrated,
            assistant:getEffectivePrimaryLanguage())
    end
    UIManager:forceRePaint()
    screen:shot(output .. "/highlight.png")
    local metrics = assert(io.open(output .. "/memory.tsv", "w"))
    metrics:write("stage\tlua_kib\nreader\t", collectgarbage("count"), "\n")
    metrics:close()
    reader:onClose(false)
    print("KINDLE_UI_TEST_OK")
    UIManager:quit(0)
end
UIManager:tickAfterNext(verify)

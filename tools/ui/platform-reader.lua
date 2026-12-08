-- Executed only by the platform.reader runner in an isolated SDL profile.
local UIManager = require("ui/uimanager")
local ReaderUI = require("apps/reader/readerui")
local screen = require("device").screen
local Event = require("ui/event")
local time = require("ui/time")

if os.getenv("KINDLE_CHOOSE_LANGUAGE") then
    -- The normal locale fixture closes its Reader after observing the migration.
    local close = ReaderUI.onClose
    function ReaderUI:onClose(...)
        ReaderUI.onClose = close
        local german = require("ui/language"):genLanguageSubItem("de")
        assert(not german.checked_func())
        german.callback()
        assert(german.checked_func())
        local prompt = UIManager:getTopmostVisibleWidget()
        if prompt ~= self then UIManager:close(prompt) end
        return close(self, ...)
    end
    return dofile(os.getenv("KINDLE_LOCALE_TEST"))
end

local library = os.getenv("KINDLE_PLATFORM_LIBRARY")
if library then
    local exercise = dofile(library)
    return function(reader, point, output, finish)
        local file = assert(os.getenv("KINDLE_LOCKED_PDF"))
        local settings = require("docsettings")
        local registry = require("document/documentregistry")
        local info = require("apps/filemanager/filemanagerbookinfo")
        assert(settings:flushCustomCover(file, output .. "/highlight.png"))
        local cover = assert(settings:findCustomCoverFile(file))
        local image, path = info:getCoverImage(nil, file)
        assert(image and path == cover and not registry:getReferenceCount(cover))
        assert(image:getWidth() == screen:getWidth() and image:getHeight() == screen:getHeight())
        image:writePNG(output .. "/custom-cover.png")
        image:free()
        assert(not info:getCoverImage(nil, file, true) and not registry:getReferenceCount(file))
        print("KINDLE_CUSTOM_COVER_OK")
        exercise(reader, point, output, finish)
    end
end

local stream = dofile(assert(os.getenv("KINDLE_ORIGINAL_STREAM")))
return function(reader, point, output, finish)
    local file = assert(io.open(output .. "/reader.tsv", "w"))
    local function snapshot(label)
        assert(reader == ReaderUI.instance and UIManager:getTopmostVisibleWidget() == reader)
        UIManager:forceRePaint()
        screen:shot(output .. "/" .. label .. ".png")
        file:write(label, "\t", reader.rolling.current_page, "\t", reader.document:getXPointer(), "\t",
            screen:getWidth(), "\t", screen:getHeight(), "\n")
        file:flush()
    end
    snapshot("before-stream")
    stream(reader, point, output, function(ok, err)
        if not ok then finish(false, err) return end
        local success, problem = xpcall(function()
            snapshot("after-stream")
            for _, name in ipairs({"hold", "hold_release"}) do
                UIManager:sendEvent(Event:new("Gesture", { ges = name, pos = point, time = time.now() }))
            end
            local dialog = assert(reader.highlight.highlight_dialog, "First gesture did not open the selection")
            UIManager:forceRePaint()
            screen:shot(output .. "/first-gesture.png")
            UIManager:close(dialog)
            reader.highlight:clear()
            snapshot("returned")
            file:close()
        end, debug.traceback)
        finish(success, problem)
    end)
end

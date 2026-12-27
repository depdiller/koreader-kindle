local scenarioDir = assert(os.getenv("KINDLE_UI_DIR")) .. "/acceptance/ui/"
local UI = require("ui/uimanager")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local Bidi = require("ui/bidi")
local Screen = require("device").screen
local time = require("ui/time")
local gettext = require("gettext")

local function top()
    UI:forceRePaint()
    return UI:getTopmostVisibleWidget()
end

local function gesture(kind, pos, fields)
    local event = fields or {}
    event.ges, event.pos, event.time = kind, pos, time.now()
    UI:sendEvent(Event:new("Gesture", event))
    UI:forceRePaint()
end

local function inside(box)
    assert(box.w > 0 and box.h > 0 and box.x >= 0 and box.y >= 0
        and box.x + box.w <= Screen:getWidth() and box.y + box.h <= Screen:getHeight())
    return ("%d,%d,%d,%d"):format(box.x, box.y, box.w, box.h)
end

local function press(box, x, kind)
    gesture(kind or "tap", Geom:new{
        x = box.x + (x or math.floor(box.w / 2)), y = box.y + math.floor(box.h / 2),
    })
end

local function close(widget, owner)
    assert(top() == widget)
    UI:close(widget)
    assert(not UI:isWidgetShown(widget) and top() == owner)
end

local languages = {
    en = { "Open", "Compare the words in the following chapter and explain the final sentence. " },
    ru = { "Открыть", "Сопоставьте слова из следующей главы и объясните последнее предложение. " },
    de = { "Öffnen", "Vergleiche die Wörter des nächsten Kapitels und erkläre den letzten Satz. " },
    zh = { "打开", "请对比下一章出现的词语，仔细说明最后一句话和整个故事之间的关系。 " },
    ar = { "فتح", "قارن الكلمات في الفصل التالي واشرح معنى الجملة الأخيرة من الكتاب. " },
}

-- Each row contains an explicitly truncated native Button and its enabled peer.
-- The two last rows exercise disabled input and the project's ellipsis renderer.
local grid, project = assert(loadfile(scenarioDir .. "buttons.lua")){
    gesture = gesture, inside = inside, languages = languages, press = press, top = top,
}
local quotes = assert(loadfile(scenarioDir .. "quotes.lua")){
    close = close, gesture = gesture, inside = inside, languages = languages, press = press,
    top = top,
}
-- Hold only the thumbnail completion. Ownership, viewport events and cleanup
-- run through the installed Passage and the live Reader's UIManager.
local function rotate(reader, probe, finish)
    local passage = require("kindle_vocab_passage")
    local mode = Screen:getRotationMode()
    local thumb = reader.thumbnail
    local saved = rawget(thumb, "getPageThumbnail")
    local function open()
        local batch, callback
        thumb.getPageThumbnail = function(_, page, w, h, request, ready)
            assert(page == 1 and w > 0 and h > 0)
            batch, callback = request, ready
        end
        local ok, view = pcall(passage.show, reader, reader, 1, reader.document:getPageCount(),
            function() return true end)
        thumb.getPageThumbnail = saved
        assert(ok, view)
        assert(batch and callback and reader._book_passage == view and top() == view)
        return view, batch, callback
    end
    local function afterRotation(action)
        -- Finish the rotation and any deferred close before the next gesture.
        -- On a fast machine both callbacks can share one event-loop tick.
        UI:forceRePaint()
        UI:tickAfterNext(function()
            UI:forceRePaint()
            local ok, err = xpcall(action, debug.traceback)
            if not ok then finish(false, err) end
        end)
    end
    local old, request, late = open()
    local deadline = assert(request.timeout or old.page_timeout)
    assert(old.status and not old.image)
    probe("reader.scrollable-quote/selection-and-embedded-quote", "preview-before-rotation",
        tostring(old.status.text))
    UI:broadcastEvent(Event:new("SetRotationMode", (mode + 1) % 4))
    afterRotation(function()
        assert(Screen:getRotationMode() ~= mode and not UI:isWidgetShown(old) and not reader._book_passage)
        assert(not old.page_request and not old.page_timeout and not (old.requests and old.requests.pending))
        for _, task in ipairs(UI._task_queue) do assert(task.action ~= deadline) end
        local new, batch, ready = open()
        assert(new ~= old and request ~= batch)
        late(setmetatable({}, { __index = function() error("Obsolete tile consumed") end }), request, true)
        assert(top() == new and reader._book_passage == new and not old.image and not new.image)
        assert((new.requests and new.requests.pending or new.page_request) == batch)
        probe("reader.scrollable-quote/selection-and-embedded-quote", "preview-replaced-after-rotation",
            tostring(new.status.text))
        ready(nil, batch, true)
        assert(new.status.text == gettext("Unable to display page. Tap to retry."))
        probe("reader.scrollable-quote/selection-and-embedded-quote", "preview-current-completion",
            tostring(new.status.text))
        new:onClose()
        assert(top() == reader and not reader._book_passage)
        UI:broadcastEvent(Event:new("SetRotationMode", mode))
        afterRotation(function()
            assert(Screen:getRotationMode() == mode and top() == reader)
            finish(true)
        end)
    end)
end

return function(reader, point, probe, finish)
    local language = gettext.current_lang
    local function setLocale(lang, catalog)
        local mirrored = Bidi.mirroredUILayout()
        Bidi.setup(lang)
        gettext.changeLang(catalog or lang)
        -- Switching direction in a live reader also moves its footer.
        if mirrored ~= Bidi.mirroredUILayout() then
            UI:setDirty(reader, "ui")
            UI:forceRePaint()
        end
    end
    local ok, err = pcall(function()
        for _, lang in ipairs({ "en", "ru", "de", "zh", "ar" }) do
            setLocale(lang, lang == "zh" and "zh_CN")
            assert(Bidi.mirroredUILayout() == (lang == "ar"))
            local dialog, metrics = grid(lang)
            probe("native.button-controls/button-and-button-table-with-overlay", "native-grid-" .. lang, metrics)
            close(dialog, reader)
            project(reader, point, lang, probe)
            quotes(reader, point, lang, probe)
        end
    end)
    setLocale(language)
    assert(ok, err)
    rotate(reader, probe, finish)
end

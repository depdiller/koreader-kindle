local Blitbuffer = require("ffi/blitbuffer")
local Event = require("ui/event")
local UIManager = require("ui/uimanager")

local fixture = ...
local gesture = fixture.gesture
local saveRect = fixture.saveRect
local screen = fixture.screen

local function wikipedia(reader, output, mode, done)
    local wikipedia = require("ui/wikipedia")
    local network = require("ui/network/manager")
    local windows = require("ui/widget/dictquicklookup").window_list
    local initial_windows = #windows
    local lookup = assert(reader.wikipedia)
    local vocabulary_settings = assert(G_reader_settings:readSetting("vocabulary_builder"))
    local saved_enabled = vocabulary_settings.enabled
    local saved_history, saved_languages = lookup.disable_history, lookup.wiki_languages
    local saved_images = G_reader_settings:readSetting("wikipedia_show_image")
    local load_page, rerun = wikipedia.loadPage, network.willRerunWhenOnline
    local requests, observations = {}, {}
    local query, title = "harbour", "Fixture Harbour"
    local intro
    local function restore()
        lookup.disable_history, lookup.wiki_languages = saved_history, saved_languages
        vocabulary_settings.enabled = saved_enabled
        wikipedia.loadPage, network.willRerunWhenOnline = load_page, rerun
        G_reader_settings:saveSetting("wikipedia_show_image", saved_images)
    end
    local function protected(action)
        local ok, err = xpcall(action, debug.traceback)
        if not ok then
            restore()
            done(err)
        end
    end
    local function capture(name, lookup_window, buttons)
        local label = lookup_window.lookup_word_text
        local paint, own_paint = label.paintTo, rawget(label, "paintTo")
        local label_box
        label.paintTo = function(self, bb, x, y)
            local size = self:getSize()
            label_box = { x = x, y = y, w = size.w, h = size.h }
            return paint(self, bb, x, y)
        end
        UIManager:setDirty(lookup_window)
        local ok, err = pcall(UIManager.forceRePaint, UIManager)
        label.paintTo = own_paint
        assert(ok, err)
        local box = lookup_window.dict_frame.dimen
        assert(box.x >= 0 and box.y >= 0 and box.x + box.w <= screen:getWidth()
            and box.y + box.h <= screen:getHeight(), "Wikipedia frame is outside of the viewport")
        assert(lookup_window.dict_title.title_widget.text == "Wikipedia EN", "Wrong Wikipedia title")
        assert(lookup_window.lookupword == title and lookup_window.is_wiki)
        local rows, ids = {}, {}
        for id, button in pairs(lookup_window.button_table.button_by_id) do ids[button] = id end
        for _, row in ipairs(lookup_window.button_table.buttons_layout) do
            for _, button in ipairs(row) do rows[#rows + 1] = assert(ids[button], "Unidentified Wikipedia control") end
        end
        assert(table.concat(rows, ",") == buttons, "Wrong Wikipedia control order: " .. table.concat(rows, ","))
        local log = assert(io.open(output .. "/native-wikipedia-" .. name .. ".tsv", "w"))
        log:write("part\tid\tx\ty\tw\th\n")
        saveRect(log, name, "frame", box)
        saveRect(log, name, "title", lookup_window.dict_title.dimen)
        saveRect(log, name, "lookup", assert(label_box, "Wikipedia term was not painted"))
        saveRect(log, name, "body", lookup_window.definition_widget.dimen)
        for _, id in ipairs(rows) do
            saveRect(log, name, id, assert(lookup_window.button_table:getButtonById(id)).dimen)
        end
        log:close()
        local image = Blitbuffer.new(box.w, box.h, screen.bb:getType())
        image:blitFrom(screen.bb, 0, 0, box.x, box.y, box.w, box.h)
        image:writePNG(output .. "/native-wikipedia-" .. name .. ".png")
        image:free()
    end
    lookup.disable_history = true
    lookup.wiki_languages = { "en" }
    G_reader_settings:saveSetting("wikipedia_show_image", false)
    network.willRerunWhenOnline = function() return false end
    wikipedia.loadPage = function(_, text, lang, page_type, plain)
        assert(lang == "en" and plain and (page_type == 1 or page_type == 2))
        assert(text == (page_type == 1 and query or title))
        requests[#requests + 1] = page_type
        local page = { title = title, extract = ("Offline full article fixture.\n"):rep(48) }
        if page_type == 1 then
            page.extract, page.index, page.length = "Offline introduction fixture.", 0, 2048
        end
        return { query = { pages = { page } } }
    end
    local function openIntro()
        reader:handleEvent(Event:new("LookupWikipedia", query, true, nil, false, "en"))
        local window = assert(lookup.dict_window)
        assert(UIManager:getTopmostVisibleWidget() == window and #windows == initial_windows + 1)
        assert(window.is_wiki and not window.is_wiki_fullpage
            and window.results[1].definition:find("Offline introduction fixture.", 1, true))
        return window
    end
    local function tapControl(window, id)
        UIManager:forceRePaint()
        local box = assert(window.button_table:getButtonById(id)).dimen
        gesture("tap", box, math.floor(box.w / 2))
    end
    local function finish()
        local full = assert(lookup.dict_window)
        assert(full ~= intro and full.is_wiki_fullpage
            and UIManager:getTopmostVisibleWidget() == full and #windows == initial_windows + 2)
        assert(full.results[1].definition:find("Offline full article fixture.", 1, true))
        capture("full", full, "save,close")
        assert(full.dict_frame.dimen.w > intro.dict_frame.dimen.w)
        tapControl(full, "close")
        assert(UIManager:getTopmostVisibleWidget() == intro and #windows == initial_windows + 1)
        tapControl(intro, "close")
        assert(UIManager:getTopmostVisibleWidget() == reader and #windows == initial_windows)
        assert(table.concat(requests, ",") == "1,1,2", "Wrong Wikipedia request sequence")
        observations[#observations + 1] = "open-intro\nfull-by-tap\nclose-to-intro\nclose-to-reader\n"
        local log = assert(io.open(output .. "/native-wikipedia-input.tsv", "w"))
        log:write(table.concat(observations))
        log:close()
        restore()
        done()
    end
    protected(function()
        vocabulary_settings.enabled = false
        local configured = openIntro()
        local with_vocabulary = configured.button_table:getButtonById("vocabulary") ~= nil
        assert(with_vocabulary == (mode == "stock"), "Unexpected Vocabulary action in default Wikipedia intro")
        observations[#observations + 1] = "default-vocabulary\t" .. tostring(with_vocabulary) .. "\n"
        tapControl(configured, "close")
        assert(UIManager:getTopmostVisibleWidget() == reader and #windows == initial_windows)
        -- Compare the native controls with the same supported automatic Vocabulary setting.
        vocabulary_settings.enabled = true
        intro = openIntro()
        capture("intro", intro, "prev_dict,highlight,next_dict,wikipedia,search,close")
        tapControl(intro, "wikipedia")
        UIManager:scheduleIn(0.2, function() protected(finish) end)
    end)
end

return wikipedia

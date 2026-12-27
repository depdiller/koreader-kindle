local Device = require("device")
local dbg = require("dbg")

local screen = Device.screen
local notes = require("vocab_notes")
local supportsMultipleCards = notes.getCards ~= nil

local directory = assert(os.getenv("KINDLE_VOCABULARY_SCENARIO"):match("^(.+)/[^/]+$")) .. "/vocabulary-capture/"
local function loadPart(name, ...)
    return assert(loadfile(directory .. name .. ".lua"))(...)
end

return function(reader, _, output, finish)
    local geography = assert(io.open(output .. "/capture-geometry.tsv", "w"))
    geography:write("screen\tx\ty\tw\th\n")
    local headers = assert(io.open(output .. "/card-headers.tsv", "w"))
    headers:write("screen\tdpi\theader_h\ttarget_w\ttarget_h\tedge_x\tedge_y\tarrow_gap\tclose_gap\tschedule\tbody_h\tbaseline_delta\tspace_above_edit\tprevious_to_count\tcount_to_next\tnext_to_close\tmenu_to_title\n")
    local refresh = assert(io.open(output .. "/capture-refresh.tsv", "w"))
    refresh:write("stage\tmode\tx\ty\tw\th\n")
    local session = { reader = reader, output = output, geography = geography, headers = headers }
    local prev_log = dbg.v
    dbg.v = function(self, message, update, ...)
        if session.stage and message == "triggering refresh" and update.region then
            local area = update.region
            refresh:write(("%s\t%s\t%d\t%d\t%d\t%d\n"):format(session.stage, update.mode, area.x, area.y, area.w, area.h))
        end
        return prev_log(self, message, update, ...)
    end

    -- Keep relative schedule labels stable and give successive saves distinct
    -- creation times. UI deadlines continue to use the real monotonic clock.
    local wall_time, save = os.time, notes.saveDefinition
    local now = wall_time{year = 2026, month = 12, day = 26, hour = 12}
    os.time = function(date)
        if date then return wall_time(date) end
        return now
    end
    notes.saveDefinition = function(...)
        now = now + 1
        return save(...)
    end

    local function endTest(ok, err)
        os.time, notes.saveDefinition = wall_time, save
        dbg.v = prev_log
        geography:close()
        headers:close()
        refresh:close()
        finish(ok, err)
    end

    local ok, err = xpcall(function()
        session.endTest = endTest
        session.screen = screen
        session.notes = notes
        session.supportsMultipleCards = supportsMultipleCards

        session.gestures = loadPart("gestures", session)
        session.lookup = loadPart("lookup", session)
        session.save = loadPart("save", session)
        session.header = loadPart("header", session)
        session.cards = loadPart("cards", session)
        local testCrowdedHeader = loadPart("crowded-header", session)
        local reviewCards = loadPart("review", session)
        local showRun = loadPart("two-definitions", session, testCrowdedHeader, reviewCards)
        local showMarch = loadPart("selection", session, showRun)
        local goAi = loadPart("dict-ai", session, showMarch)
        local compareLongDefinitions = loadPart("comparison", session)
        local showWent = loadPart("article-link", session, showRun, compareLongDefinitions, goAi)

        local bookLookup = session.lookup.bookLookup

        reader.koassistant.settings:saveSetting("dictionary_popup_actions", { "dictionary" })
        bookLookup("went", showWent)
    end, debug.traceback)
    if not ok then endTest(false, err) end
end

local Device = require("device")
local UIManager = require("ui/uimanager")
local time = require("ui/time")
local BD = require("ui/bidi")

local screen = Device.screen
local capture = "vocabulary.capture/compare-save-and-conflict"
local cards = "vocabulary.card/card-menu-format-editor-and-remove"
local filter = "vocabulary.words/search-and-book-filter"
local passage = "vocabulary.source-and-passage/source-details-and-book-page"
local ratings = "vocabulary.review/ratings-and-retry"

local directory = assert(os.getenv("KINDLE_ACCEPT_DIR")) .. "/vocab/"
local function loadPart(name, ...)
    return assert(loadfile(directory .. name .. ".lua"))(...)
end

local controls = loadPart("controls")
local layout = loadPart("geometry", screen, controls)
local edit = loadPart("edit", controls, cards, layout)
local captureCases = loadPart("capture", controls, capture, layout, edit)
local bootstrap = loadPart("bootstrap", controls, layout)
local wordsCases = loadPart("words", filter, controls, layout, edit)
local review = loadPart("review", controls, layout, ratings)
local sources = loadPart("sources", controls, passage, review, screen)

local grade = review.grade

return function(reader, point, probe, finish, repair)
    local current_time = os.time
    os.time = function(date) if date then return current_time(date) end return 1700000000 end
    local thread = coroutine.create(function()
        bootstrap(reader, probe)
        captureCases(reader, point, probe)
        wordsCases(reader, probe, repair)
        grade(reader, probe, "small", 16)
        BD.invert()
        local ok, err = xpcall(function() grade(reader, probe, "large-rtl", 26) end, debug.traceback)
        BD.invert()
        assert(ok, err)
        sources(reader, probe)
    end)
    local function complete(ok, error)
        os.time = current_time
        finish(ok, error)
    end
    local function resume()
        local ok, test, description = coroutine.resume(thread)
        if not ok then
            complete(false, debug.traceback(thread, test))
        elseif coroutine.status(thread) == "dead" then
            complete(true)
        else
            local deadline = time.now() + time.s(15)
            local function poll()
                local checked, ready = pcall(test)
                if not checked then complete(false, ready)
                elseif ready then resume()
                elseif time.now() >= deadline then complete(false, "Timed out: " .. description)
                else UIManager:scheduleIn(0.05, poll) end
            end
            UIManager:scheduleIn(0.05, poll)
        end
    end
    resume()
end

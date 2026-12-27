local JSON = require("json")
local UIManager = require("ui/uimanager")
local time = require("ui/time")

local directory = assert(os.getenv("KINDLE_VOCABULARY_SCENARIO"):match("^(.+)/[^/]+$")) .. "/vocab-review-passage/"
local function loadPart(name, ...)
    return assert(loadfile(directory .. name .. ".lua"))(...)
end

local review = loadPart("review")
local writeAndGrade = loadPart("write-and-grade", review)
local location = loadPart("location", review)
local passage = loadPart("passage", location, review)

return function(reader, point, output, finish)
    local current_time = os.time
    os.time = function(date) if date then return current_time(date) end return 1700000000 end
    local thread = coroutine.create(function()
        local result
        if os.getenv("KINDLE_VOCAB_FORMAL_CASE") == "write-and-grade" then
            result = writeAndGrade(reader, point, output)
        else
            local epub, pdf
            reader, epub = passage(reader, assert(os.getenv("KINDLE_VOCAB_EPUB")), "epub", "Anchorage", output)
            reader, pdf = passage(reader, assert(os.getenv("KINDLE_VOCAB_PDF")), "pdf", "Midway", output)
            reader:onClose()
            result = { epub = epub, pdf = pdf }
        end
        local file = assert(io.open(output .. "/vocab-review-passage.json", "w"))
        file:write(JSON.encode(result) .. "\n")
        file:close()
    end)
    local function complete(ok, error)
        os.time = current_time
        if ok then print("VOCAB_REVIEW_PASSAGE_OK") end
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

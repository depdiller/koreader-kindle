local Device = require("device")
local dbg = require("dbg")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local Size = require("ui/size")
local UIManager = require("ui/uimanager")
local time = require("ui/time")

local function observe(output, event, fields)
    if os.getenv("KINDLE_ASSISTANT_FLOW_EVIDENCE") ~= "1" then return end
    fields.event = event
    local file = assert(io.open(output .. "/assistant-chat-events.jsonl", "a"))
    assert(file:write(require("json").encode(fields), "\n"))
    file:close()
end

local function tap(x, y)
    UIManager:sendEvent(Event:new("Gesture", {
        ges = "tap", pos = Geom:new{ x = x, y = y }, time = time.now(),
    }))
    UIManager:forceRePaint()
end

local function tapButton(button)
    local box = button.dimen
    tap(box.x + math.floor(box.w / 2), box.y + 2)
end

local function replaceQuery(query)
    local scope = require("koassistant_dialogs").launchArtifactChat
    for index = 1, debug.getinfo(scope, "u").nups do
        local name, original = debug.getupvalue(scope, index)
        if name == "queryChatGPT" then
            debug.setupvalue(scope, index, query)
            return function() debug.setupvalue(scope, index, original) end
        end
    end
    error("Could not install the local KOAssistant request fixture")
end

local assets = os.getenv("KINDLE_UI_DIR") or debug.getinfo(1, "S").source:match("^@(.+)/") or "."
local dir = assets .. "/assistant-chat/"

local openMatchingCard, selectDefinition = assert(loadfile(dir .. "selection.lua"))(UIManager, Event, Geom, time, tapButton)

local controls = {
    Device = Device,
    dbg = dbg,
    Event = Event,
    Geom = Geom,
    Size = Size,
    UIManager = UIManager,
    time = time,
    observe = observe,
    tap = tap,
    tapButton = tapButton,
    replaceQuery = replaceQuery,
    dir = dir,
    openMatchingCard = openMatchingCard,
    selectDefinition = selectDefinition,
}

local checkDelayedSelection = assert(loadfile(dir .. "delayed-selection.lua"))(controls)
local checkDefinitionVocabulary = assert(loadfile(dir .. "vocabulary.lua"))(controls)
local checkReplacementRequests = assert(loadfile(dir .. "replacement-requests.lua"))(controls)
local checkReplyFailures = assert(loadfile(dir .. "reply-failures.lua"))(controls)
local checkViewer = assert(loadfile(dir .. "viewer.lua"))(controls)
local checkLiveComposerRotation = assert(loadfile(dir .. "composer-rotation.lua"))(controls)
local checkLiveReplyRotation = assert(loadfile(dir .. "reply-rotation.lua"))(controls)
local checkDefinitionRequestOptions = assert(loadfile(dir .. "definition-options.lua"))(controls)
local checkFontSizeOwnership = assert(loadfile(dir .. "font-size.lua"))(controls)
local checkSaveDestinations = assert(loadfile(dir .. "save-destinations.lua"))(controls)
local checkMoreWorkflows = assert(loadfile(dir .. "more-workflows.lua"))(controls)
local checkMultiBookSave = assert(loadfile(dir .. "multi-book-save.lua"))(controls)
local checkComposerOwnership = assert(loadfile(dir .. "composer-ownership.lua"))(controls)

local function checkHistoryAndSources(reader, output, finish)
    local scenario = assert(os.getenv("KINDLE_ASSISTANT_CHAT_SCENARIO"))
    if not scenario:find("/") then scenario = "./" .. scenario end
    local scenarios_dir = assert(scenario:match("^(.*/)"))
    local bulk = dofile(scenarios_dir .. "assistant-history-bulk.lua")
    bulk(reader, output, function(success, failure)
        if not success then return finish(false, failure) end
        local source = dofile(scenarios_dir .. "assistant-source.lua")
        source.checkLifecycle(reader, output, replaceQuery, tap, finish)
    end)
end

-- Advance only once the current scenario has restored its hooks and closed its windows.
local asynchronous = {
    checkLiveComposerRotation,
    checkLiveReplyRotation,
    checkDefinitionRequestOptions,
    checkFontSizeOwnership,
    checkSaveDestinations,
    checkMoreWorkflows,
    checkMultiBookSave,
    checkHistoryAndSources,
}

return function(reader, point, output, finish)
    local document_scenario = os.getenv("KINDLE_ASSISTANT_DOCUMENT_SCENARIO")
    if document_scenario then
        return dofile(document_scenario)(reader, output, finish)
    end
    local check_ownership
    local ok, err = xpcall(function()
        -- Only the pinned pre-migration ZIP uses the one-card toolbar and schema.
        local profile = assert(io.open(output .. "/profile.json", "r"))
        local metadata = profile:read("*a")
        profile:close()
        local source = assert(require("json").decode(metadata).source)
        local single_card = source == "32335ffe8b81827dc6cb5f74f382a474c0b8328d"
        -- Both pinned baselines predate ownership checks for ordinary Send.
        check_ownership = not single_card and source ~= "8d22a5eab309f27c028b3b543b36137b335de08f"
        checkDelayedSelection(reader)
        checkDefinitionVocabulary(reader, point, output, single_card)
        checkReplacementRequests(reader, point, output, single_card)
        local source_scenario = assert(os.getenv("KINDLE_ASSISTANT_CHAT_SCENARIO")):gsub("[^/]+$", "assistant-source.lua")
        dofile(source_scenario).checkRequests(reader, output, replaceQuery, tap)
        local Viewer = require("koassistant_chatgptviewer")
        local language = os.getenv("KINDLE_ASSISTANT_CHAT_LANGUAGE")
        local translate = require("koassistant_gettext")
        checkReplyFailures(Viewer, output)
        checkViewer(reader, point, output, Viewer, language, translate)
    end, debug.traceback)
    if not ok then
        finish(false, err)
        return
    end

    local function run(index)
        local scenario = asynchronous[index]
        if index == #asynchronous then
            scenario(reader, output, function(success, failure)
                if not success or not check_ownership then return finish(success, failure) end
                checkComposerOwnership(reader, finish)
            end)
            return
        end
        scenario(reader, output, function(success, failure)
            if not success then return finish(false, failure) end
            run(index + 1)
        end)
    end
    run(1)
end

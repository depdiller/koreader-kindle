local DataStorage = require("datastorage")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local SQ3 = require("lua-ljsqlite3/init")
local UIManager = require("ui/uimanager")
local time = require("ui/time")

local function top()
    return UIManager:getTopmostVisibleWidget()
end

local function await(test, description)
    coroutine.yield(test, description)
end

local function gesture(name, point, direction)
    UIManager:sendEvent(Event:new("Gesture", { ges = name, pos = point, direction = direction, time = time.now() }))
    UIManager:forceRePaint()
end

local function center(box)
    return Geom:new{ x = box.x + math.floor(box.w / 2), y = box.y + math.floor(box.h / 2) }
end

local function tap(button)
    UIManager:forceRePaint()
    gesture("tap", center(button.dimen))
end

local function reviewAction(widget, label)
    for _, row in ipairs(widget.layout) do
        for _, button in ipairs(row) do
            if button.text == label or button.action_label == label then return button end
        end
    end
end

local function state(view)
    local review = view._review or {
        queue = view.review_queue, index = view.review_index,
        item = view.review_item, revealed = view.review_revealed, stats = view.review_stats,
    }
    return {
        id = review.item and review.item.id, queue = review.queue, index = review.index, word = review.item and review.item.word or "",
        note = review.item and review.item.note or "", revealed = review.revealed == true,
        total = review.stats.total, correct = review.stats.correct,
    }
end

local function identical(a, b)
    if a.id ~= b.id or a.index ~= b.index or a.word ~= b.word or a.note ~= b.note or a.revealed ~= b.revealed
            or a.total ~= b.total or a.correct ~= b.correct or #a.queue ~= #b.queue then return false end
    for i, word in ipairs(a.queue) do
        if word ~= b.queue[i] then return false end
    end
    return true
end

local function withDatabase(action)
    local conn = SQ3.open(DataStorage:getSettingsDir() .. "/vocabulary_builder.sqlite3")
    local ok, err = pcall(action, conn)
    conn:close()
    assert(ok, err)
end

local function exec(sql)
    withDatabase(function(conn) conn:exec(sql) end)
end

local function trigger(sql)
    withDatabase(function(conn)
        local stmt = conn:prepare(sql)
        stmt:step()
        stmt:close()
    end)
end

local function override(object, key, replacement, run)
    local original = rawget(object, key)
    object[key] = replacement
    local ok, err = xpcall(run, debug.traceback)
    object[key] = original
    assert(ok, err)
end

local function find(dialog, label)
    for _, row in ipairs((dialog.button_table or dialog.buttontable).buttons_layout) do
        for _, b in ipairs(row) do
            if b.text == label then return b end
        end
    end
    error("Missing " .. label)
end

local function input(title)
    for w in UIManager:topdown_widgets_iter() do
        if w.title == title and w.getInputText then return w end
    end
    error("Missing editor " .. title)
end

local function notice(probe, surface, label, expected)
    for w in UIManager:topdown_widgets_iter() do
        if w.toast and w.text == expected then
            probe(surface, label, w.text)
            UIManager:close(w)
            return
        end
    end
    error("Missing notification " .. expected .. ", top = " .. tostring(top().text))
end

local function reject(event)
    trigger("CREATE TRIGGER reject " .. event .. " BEGIN SELECT RAISE(ABORT, 'fixture'); END")
end

local function openWords(reader)
    assert(reader:handleEvent(Event:new("ShowVocabBuilder")))
    UIManager:forceRePaint()
    local words = top()
    assert(words._view_mode == "list")
    return words
end

return {
    top = top,
    await = await,
    gesture = gesture,
    center = center,
    tap = tap,
    reviewAction = reviewAction,
    state = state,
    identical = identical,
    exec = exec,
    override = override,
    find = find,
    input = input,
    notice = notice,
    reject = reject,
    openWords = openWords,
}

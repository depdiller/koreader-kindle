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

local function viewerAction(widget, label)
    for _, row in ipairs(widget.buttons_table or widget.buttons) do
        for _, button in ipairs(row) do
            if button.text == label or button.action_label == label then return button end
        end
    end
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

local function snapshot(output, label)
    local path = output .. "/" .. label .. ".sqlite3"
    exec("VACUUM INTO '" .. path:gsub("'", "''") .. "'")
end

local function notification(label)
    for widget in UIManager:topdown_widgets_iter() do
        if widget.toast and widget.text == label then
            UIManager:close(widget)
            return
        end
    end
    error("Expected notification: " .. label)
end

local function startReview(reader)
    assert(reader:handleEvent(Event:new("ShowVocabBuilder")))
    local words = top()
    tap(assert(reviewAction(words, "Start review")))
    assert(words._view_mode == "card")
    return words
end

local function closeCard(card)
    card:onShowMenu()
    assert(viewerAction(top(), "Delete")).callback()
    local confirmation = top()
    assert(confirmation.text == "Delete this Vocabulary card?")
    confirmation.ok_callback()
    assert(not UIManager:isWidgetShown(card) and not UIManager:isWidgetShown(confirmation))
end

local function selectWord(reader, word, p)
    gesture("hold", p)
    local selected = assert(reader.highlight.selected_text, "Hold failed: " .. word)
    assert(selected.text == word, "Selected " .. selected.text .. " expected " .. word)
    return selected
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
    trigger = trigger,
    snapshot = snapshot,
    notification = notification,
    startReview = startReview,
    closeCard = closeCard,
    selectWord = selectWord,
}

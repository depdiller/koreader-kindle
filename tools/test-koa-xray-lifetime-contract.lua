-- The X-Ray singleton can be opened again without a preceding CloseDocument.
-- Keep real timers until after the document is replaced, even at the same path.
local tools = arg[0]:match("^(.*[/])") or "./"
local fixture = dofile(tools .. "test-koa-xray-fixture.lua")

local function start()
    local ui, browser, reader, plugin, open = fixture.session()
    reader.document = fixture.document("A", true)
    open("first")
    return ui, browser, reader, plugin, open
end

local function scan(browser, kind)
    if kind == "mentions" then
        browser:showMentions()
    elseif kind == "chapter" then
        browser:showChapterItemsAt({ start_page = 1, end_page = 2, title = "Intro" })
    else
        browser:showItemDistribution({ name = "Alice" }, "characters", "Alice")
    end
end

local function staleScan(kind, change)
    local ui, browser, reader, plugin, open = start()
    local original = reader.document
    scan(browser, kind)
    local callback = ui:take(0.2)
    if change == "missing" then
        reader.document = nil
    elseif change == "path" then
        original.file = "B"
    elseif change == "reopen" then
        open("first")
    else
        reader.document = fixture.document(change, true)
    end
    local menu, items = browser.menu, browser.menu.item_table
    callback()
    assert(original.last_read == 0 and (not reader.document or reader.document.last_read == 0),
        kind .. " scanned a stale document after " .. change)
    assert(menu.shown and browser.menu == menu and menu.item_table == items)
    assert(not next(browser.nav_stack) and not next(ui.tasks))
    plugin:onCloseDocument()
    assert(not next(ui.windows))
end

local function reopen(change)
    local ui, browser, reader, plugin, open = start()
    local item = { name = "Alice" }
    local function distribution()
        browser:showItemDistribution(item, "characters", item.name)
        ui:take(0.2)()
    end
    local old = browser.menu
    distribution()
    local original = reader.document
    assert(original.last_read == 2)
    original.last_read = 0
    browser:showMentions()
    ui:take(0.2)()
    assert(original.last_read == 0, "a single visit should reuse chapter text")
    old.item_table[1].callback()
    local picker = ui.last[1]
    picker:onMenuSelect(picker.item_table[2])
    local warning = ui.last
    assert(warning.shown and picker.show_parent.shown)
    if change ~= "same" then reader.document = fixture.document(change, true) end
    open("first")
    assert(old.closed and not old.shown and not warning.shown and not picker.show_parent.shown)
    local current = browser.menu
    assert(current ~= old and current.shown)
    warning.buttons[2][1].callback()
    assert(not next(ui.tasks))
    -- Reuse the same item and page numbers to expose either leaked cache.
    distribution()
    assert(reader.document.last_read == 2 and browser.menu == current)
    plugin:onCloseDocument()
    assert(not next(ui.windows) and not next(ui.tasks))
end

-- A queued return from book search must not close a newer search or reopen
-- an older section in the same ReaderUI and document.
local function staleReturn()
    local ui, browser, reader, plugin, open = start()
    function ui:nextTick(callback) self:scheduleIn(0, callback) end
    local function search()
        browser:_buildDistributionView({ name = "Alice" }, "characters", "Alice", {
            chapters = {{ start_page = 3, end_page = 4, title = "Three" }},
            chapter_counts = { 1 }, max_count = 1, has_toc = true,
        }, false)
        browser.menu.item_table[1].callback()
        ui:take(0.2)()
        ui:take(0.3)()
        return assert(browser._search_return_overlay)
    end

    local old = search()
    old.callback()
    open("second")
    ui:take(0.5)()
    reader.search.search_dialog = { onClose = function() error("stale tap closed the new search") end }
    ui:take(0)()
    local current = search()
    old.callback()
    old.hold_callback()
    assert(current.shown and browser._search_return_overlay == current)
    open("first")
    assert(not current.shown and browser.menu.shown)
    ui:take(0.5)()
    plugin:onCloseDocument()
    assert(not next(ui.windows) and not next(ui.tasks))
end

local function pending()
    local ui, browser, reader, plugin = start()
    local refs = setmetatable({ reader = reader, document = reader.document }, { __mode = "v" })
    browser:showMentions()
    plugin:onCloseDocument()
    return ui, refs
end

local function released()
    local ui, refs = pending()
    collectgarbage()
    collectgarbage()
    assert(not next(refs), "the queued scan retained its reader or document")
    ui:take(0.2)()
    assert(not next(ui.windows) and not next(ui.tasks))
end

local errors = {}
local function check(fn, ...)
    local ok, err = pcall(fn, ...)
    if not ok then errors[#errors + 1] = tostring(err) end
end
for _, kind in ipairs{ "mentions", "chapter", "distribution" } do
    for _, change in ipairs{ "missing", "path", "A", "B", "reopen" } do
        check(staleScan, kind, change)
    end
end
for _, change in ipairs{ "same", "A", "B" } do check(reopen, change) end
check(staleReturn)
check(released)
assert(#errors == 0, table.concat(errors, "\n"))
print("KOAssistant X-Ray scan ownership, reopened menus and per-visit caches passed")

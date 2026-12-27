-- Drive the browser, chapter picker, distribution rows and delayed search callbacks.
local tools = arg[0]:match("^(.*[/])") or "./"
local fixture = dofile(tools .. "test-koa-xray-fixture.lua")
local document, session = fixture.document, fixture.session

local function scopes(change)
    local ui, browser, reader, plugin, open = session()
    local function mentions(label)
        open(label)
        browser:showMentions()
        ui:take(0.2)()
    end
    local picker
    local function reveal()
        if not picker or not picker.show_parent.shown then
            browser.menu.item_table[1].callback() -- choose scope from Mentions
            picker = ui.last[1]
        end
        local row = picker.item_table[2]
        assert(row._is_all_reveal)
        picker:onMenuSelect(row)
        return ui.last
    end
    reader.document = document("A", true)
    mentions("first")
    local dialog = reveal()
    if change == "dismiss" then
        ui:close(dialog)
        dialog.buttons[2][1].callback()
        assert(#ui.tasks == 0, "dismissed dialog granted spoiler consent")
        return
    end
    dialog.buttons[1][1].callback() -- cancel
    assert(not dialog.shown and #ui.tasks == 0 and reader.document.last_read == 2)
    if change == "cancel" then
        local retry = reveal()
        dialog.buttons[2][1].callback() -- a stale tap must not accept the new prompt
        assert(retry.shown and #ui.tasks == 0, "canceled dialog granted spoiler consent")
        retry.buttons[1][1].callback()
        return
    end
    dialog = reveal()
    dialog.buttons[2][1].callback()
    ui:take(0.2)()
    assert(reader.document.last_read == 8)
    reveal() -- no second prompt during this visit
    ui:take(0.2)()

    if change == "book" then
        plugin:onCloseDocument()
        reader.document = document("B", true)
    else
        ui:close(browser.menu)
    end
    mentions(change == "book" and "first" or "second")
    local next_dialog = reveal()
    assert(next_dialog.buttons and next_dialog.shown and #ui.tasks == 0,
        "spoiler consent carried over to a different " .. change)
    next_dialog.buttons[1][1].callback()
    plugin:onCloseDocument()
end

local function selectChapter(browser, mode)
    local item = { name = "Alice" }
    if mode ~= "plain" then item.aliases = { "Lila" } end
    browser:_buildDistributionView(item, "characters", item.name, {
        chapters = {{ start_page = 3, end_page = 4, title = "Three" }},
        chapter_counts = { 1 }, max_count = 1, has_toc = true,
    }, false)
    browser.menu.item_table[1].callback()
end

local function search(mode, change, stage, label)
    local ui, browser, reader, plugin, open = session()
    local pdf = mode == "pdf"
    reader.document = document("A", pdf)
    open(label)
    selectChapter(browser, mode)
    if pdf then ui.last.buttons[2][1].callback() end
    assert(reader.jumped and not browser.menu)
    local run = ui:take(0.2)
    local calls = reader.search.calls
    if stage == "return" or not change then
        run()
        local expected = ({ plain = "Alice", pdf = "Lila", regex = "Alice|Lila" })[mode]
        assert(#calls == 1 and calls[1] == expected)
        run = ui:take(0.3)
    end
    if not change then
        run()
        local button = assert(browser._search_return_overlay)
        assert(button.shown and ui.returns == 1)
        button.hold_callback()
        ui:take(0.5)()
        assert(not button.shown and #ui.tasks == 0)
        return
    end

    -- The callback may have left the UIManager queue when close is dispatched.
    if change == "release" then
        plugin:onCloseDocument() -- ReaderUI still holds its document at this point.
    elseif change == "reopen" then
        -- Same ordinary X-Ray, even the data and metadata tables are reused.
        assert(not browser.scope)
        browser:show(browser.xray_data, browser.metadata, reader)
    elseif change == "path" then
        reader.document.file = "B"
    elseif change == "nil" then
        reader.document = nil
    else
        reader.document = document(change, pdf)
    end
    local menu = browser.menu
    run()
    if change == "reopen" then assert(browser.menu == menu and menu.shown) end
    local reason = mode .. " after " .. change
    assert(#calls == (stage == "return" and 1 or 0), "unexpected search " .. reason)
    if stage == "search" then assert(not reader.search.last_search_text, "stale regex " .. reason) end
    assert(ui.returns == 0 and not browser._search_return_overlay, "stale button " .. reason)
    assert(#ui.tasks == 0, "unexpected follow-up " .. reason)
end

local function stalePicker(change)
    local ui, browser, reader, plugin, open = session()
    reader.document = document("A", true)
    open()
    selectChapter(browser, "pdf")
    local old = ui.last
    local stale = old.buttons[1][1].callback
    if change == "reopen" then
        ui:close(browser.menu)
        browser:show(browser.xray_data, browser.metadata, reader)
    elseif change == "release" then
        plugin:onCloseDocument()
    elseif change == "close" then
        ui:close(browser.menu)
        assert(not old.shown and not browser._search_picker)
    elseif change == "path" then
        reader.document.file = "B"
    elseif change == "A" or change == "B" then
        reader.document = document(change, true)
    else
        ui:close(old)
    end
    local menu = browser.menu
    local current
    if change == "replace" or change == "reopen" then
        selectChapter(browser, "pdf")
        current = ui.last
        assert(old ~= current and current.shown)
    end
    stale()
    if current then
        assert(current.shown and browser._search_picker == current, "old picker closed its replacement " .. change)
    end
    assert(not reader.jumped and #ui.tasks == 0, "old picker navigated after " .. change)
    assert(old.closed and not old.shown and browser.menu == menu and (not menu or menu.shown))
    if not current then
        assert(not browser._search_picker)
        return
    end

    local chooseAlias = current.buttons[2][1].callback
    chooseAlias()
    assert(current.closed and not current.shown and not browser._search_picker)
    assert(reader.jumped and not browser.menu)
    chooseAlias() -- a second tap cannot schedule another search
    ui:take(0.2)()
    assert(#reader.search.calls == 1 and reader.search.calls[1] == "Lila")
    ui:take(0.3)()
    assert(ui.returns == 1)
    plugin:onCloseDocument()
    ui:take(0.5)()
    assert(#ui.tasks == 0)
end

local failures = {}
local function check(fn, ...)
    local ok, err = pcall(fn, ...)
    if not ok then failures[#failures + 1] = tostring(err) end
end
check(scopes, "cancel")
check(scopes, "dismiss")
check(scopes, "book")
check(scopes, "scope")
for _, change in ipairs{ "dismiss", "replace", "reopen", "release", "close", "path", "A", "B" } do
    check(stalePicker, change)
end
for _, mode in ipairs{ "plain", "regex", "pdf" } do
    check(search, mode)
    check(search, mode, nil, nil, "first")
    for _, stage in ipairs{ "search", "return" } do
        check(search, mode, "reopen", stage)
        for _, change in ipairs{ "A", "B", "path", "nil", "release" } do
            check(search, mode, change, stage, "first")
        end
    end
end
assert(#failures == 0, table.concat(failures, "\n"))
print("KOAssistant X-Ray spoiler consent and delayed chapter search passed")

-- Observe which PDF pages the browser reads and which independent windows survive.
local tools = arg[0]:match("^(.*[/])") or "./"
local fixture = dofile(tools .. "test-assistant-fixture.lua")
local xray = dofile(tools .. "test-koa-xray-fixture.lua")

local function session(toc, unrestricted)
    local ui, browser, reader, plugin = xray.session()
    ui.reads = {}
    function ui:tick(delay)
        self:take(delay)()
        assert(not next(self.tasks))
    end
    function ui:pages(first, last)
        for i = 1, 80 do
            local expected = first <= i and i <= last
            assert((self.reads[i] or false) == expected, "wrong scan at page " .. i)
        end
    end

    local document = xray.document("A", true)
    document.info.number_of_pages = 80
    function document:getPageText(page)
        ui.reads[page] = true
        return "Alice and Lila"
    end
    reader.document = document
    reader.view = { state = { page = 77 } }
    if toc then reader.toc = { toc = toc } end
    local function open()
        local scope = { start_page = 26, end_page = 46, label = "middle", cache_key = "middle" }
        if unrestricted then scope = nil end
        browser:show({ characters = {{ name = "Alice" }} },
            { scope = scope, book_file = document.file, plugin = plugin }, reader)
    end
    open()
    return ui, browser, plugin, open
end

local function mentions(ui, browser)
    browser:showMentions()
    ui:tick(0.2)
    ui:pages(26, 46)
    browser.menu.item_table[1].callback()
    return ui.last[1]
end

local function boundaries()
    local Coverage = fixture({}).require("koassistant.reading.chapters.coverage")
    for _, total in ipairs{ 1, 8, 41, 1013 } do
        for _, left in ipairs{ 1, math.min(4, total), total } do
            for _, right in ipairs{ left, math.min(left + 3, total), total } do
                local scope = { start_page = left, end_page = right }
                local chunks = Coverage.ranges(left, total, total, scope)
                local expected, current = 1, 0
                for _, chunk in ipairs(chunks) do
                    assert(chunk.start_page == expected and chunk.end_page >= expected)
                    for page = chunk.start_page, chunk.end_page do
                        assert(chunk.out_of_scope == (page < left or page > right))
                    end
                    if chunk.is_current then
                        current = current + 1
                        assert(chunk.start_page == left and not chunk.out_of_scope)
                    end
                    expected = chunk.end_page + 1
                end
                assert(current == 1 and expected == total + 1)
            end
        end
    end
    local normal = Coverage.ranges(3, 80, 31)
    assert(#normal == 4 and normal[1].is_current and not normal[2].unread and normal[3].unread)
end

local function ranges()
    local ui, browser = session(false)
    local picker = mentions(ui, browser)
    local items = picker.item_table
    local ends = { 20, 25, 40, 46, 60, 80 }
    assert(#items == 2 + #ends, "split ranges at both scope edges")
    for i, last in ipairs(ends) do
        local row = items[i + 2]
        local ch = row._chapter
        assert(ch.start_page == (ends[i - 1] or 0) + 1 and ch.end_page == last)
        local hidden = i < 3 or i > 4
        assert(ch.out_of_scope == hidden and not ch.unread and not ch.is_current)
        assert((row.dim or false) == hidden)
    end
    picker:onMenuSelect(items[4]) -- 21–25
    local cancel = ui.last
    cancel.buttons[1][1].callback()
    assert(ui.windows[picker.show_parent] and not next(ui.tasks))
    ui:pages(26, 46)
    picker:onMenuSelect(items[7]) -- 47–60
    ui.last.buttons[2][1].callback()
    ui:tick(0.2)
    ui:pages(26, 60)
end

local function inside()
    local ui, browser = session(false)
    local picker = mentions(ui, browser)
    ui.reads = {}
    picker:onMenuSelect(picker.item_table[5])
    assert(not ui.windows[picker.show_parent] and not browser._spoiler_dialog)
    ui:tick(0.2)
    ui:pages(26, 40)
end

local function contents(first, after)
    return {
        { title = "Intro", page = 1, depth = 1 },
        { title = "Alice", page = first, depth = 1 },
        { title = "After", page = after or 61, depth = 1 },
    }
end

local function appearances(all, toc, unrestricted)
    local ui, browser, plugin = session(toc, unrestricted)
    browser:showItemDistribution({ name = "Alice" }, "characters", "Alice")
    ui:tick(0.2)
    local rows = browser.menu.item_table
    if unrestricted then
        ui:pages(1, 80)
        assert(#rows == 3 and not browser._spoiler_dialog)
        return
    end
    ui:pages(26, 46)
    assert(rows[1].text == "Scan beyond scope")
    if toc then
        local visible = toc[2].page == 26 and 3 or 4
        assert(#rows == visible + 2)
        for i = 2, #rows do assert((rows[i].dim or false) == (i ~= visible)) end
    else
        assert(#rows == 7 and rows[3].dim and not rows[4].dim and not rows[5].dim and rows[6].dim)
    end
    local row = all and rows[1] or rows[3] -- reveal all or just 21–25
    row.callback()
    local canceled = ui.last
    canceled.buttons[1][1].callback()
    row.callback()
    local prompt = ui.last
    canceled.buttons[1][2].callback()
    assert(ui.windows[prompt] and not next(ui.tasks))
    ui:pages(26, 46)
    prompt.buttons[1][2].callback()
    ui:tick(all and 0.2 or 0.1)
    ui:pages(all and 1 or 21, all and 80 or 46)
    plugin:onCloseDocument()
    assert(not next(ui.windows))
end

local function chapterMentions(nested)
    local toc = contents(11)
    if nested then table.insert(toc, 3, { title = "Part", page = 29, depth = 2 }) end
    local ui, browser = session(toc)
    local picker = mentions(ui, browser)
    local chapter = picker.item_table[4]
    assert(chapter.text == "Alice" and not chapter.dim)
    -- Clear the aggregate result to observe the real per-chapter read.
    ui.reads, browser._text_cache = {}, {}
    picker:onMenuSelect(chapter)
    ui:tick(0.2)
    ui:pages(26, 46)
end

local function closeReader(toc)
    local ui, browser, plugin, open = session(toc)
    local picker = mentions(ui, browser)
    local button = browser.menu.item_table[1]
    picker:onMenuSelect(picker.item_table[2])
    local warning = ui.last
    plugin:onCloseDocument()
    assert(not next(ui.windows), "chapter picker survived CloseDocument")
    open()
    local current = mentions(ui, browser)
    button.callback()
    warning.buttons[2][1].callback()
    picker:onMenuSelect(picker.item_table[1])
    picker:onMenuHold(picker.item_table[1])
    picker.close_callback()
    assert(ui.last == current.show_parent and ui.windows[ui.last] and not next(ui.tasks))
    current.close_callback()
    assert(not ui.windows[current.show_parent] and ui.windows[browser.menu])
    current:onMenuSelect(current.item_table[2])
    assert(not ui.windows[ui.last])
    browser.menu.item_table[1].callback()
    local active = ui.last
    active[1]:onMenuSelect(active[1].item_table[2])
    local dialog = ui.last
    ui:close(active)
    assert(not ui.windows[dialog] and not browser._spoiler_dialog and not browser._chapter_picker)
    dialog.buttons[2][1].callback()
    assert(not next(ui.tasks))
    plugin:onCloseDocument()
    assert(not next(ui.windows))
end

local function closeDuringScan(confirmed)
    local ui, browser, plugin, open = session(false)
    browser:showItemDistribution({ name = "Alice" }, "characters", "Alice")
    ui:tick(0.2)
    local row = browser.menu.item_table[1]
    row.callback()
    local prompt = ui.last
    local accept = prompt.buttons[1][2].callback
    if confirmed then accept() end
    plugin:onCloseDocument()
    assert(not next(ui.windows))
    open()
    row.callback()
    accept()
    if confirmed then ui:tick(0.2) end
    assert(ui.last == browser.menu and not next(ui.tasks))
    ui:pages(26, 46)
end

local errors = {}
local function check(name, run, ...)
    local ok, err = pcall(run, ...)
    if not ok then errors[#errors + 1] = name .. ": " .. err end
end
check("range edges", boundaries)
check("mentions", ranges)
check("visible partial range", inside)
check("appearances", appearances, false)
check("scan beyond scope", appearances, true)
check("TOC right edge", appearances, true, contents(26))
check("TOC both edges", appearances, true, contents(11))
check("TOC without scope", appearances, true, contents(11), true)
check("TOC chapter mentions", chapterMentions, false)
check("TOC parent mentions", chapterMentions, true)
check("flat picker", closeReader, false)
check("TOC picker", closeReader, contents(26, 47))
check("closed before reveal", closeDuringScan, false)
check("closed after reveal", closeDuringScan, true)
assert(#errors == 0, table.concat(errors, "\n"))
print("KOAssistant X-Ray section ranges, consent and chapter picker ownership passed")

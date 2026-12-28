local DictQuickLookup = require("ui/widget/dictquicklookup")
local screen = require("device").screen

local function checkArticle(view, word)
    assert(view.lookupword == word, "Unexpected headword: " .. tostring(view.lookupword))
    local result = assert(view.results[view.dict_index], "Missing active dictionary result")
    assert(not result.no_result and result.word == word)
    if word == "Anchorage" then
        assert(result.dict == "Coastal terms" and not result.is_html)
        assert(result.definition:find("A sheltered place for ships.", 1, true))
        assert(view.stw_widget, "Plain definition was not laid out")
        local body = view.stw_widget.text_widget.text
        assert(view.definition ~= result.definition, "Lost built-in query on original window")
        assert(body == (view._pin_session and result.definition or view.definition), "Unexpected query footer")
    else
        assert(word == "starts" and result.dict == "English verbs" and result.is_html)
        assert(result.definition:find("Begins a process or activity.", 1, true))
        assert(view.shw_widget, "HTML definition was not laid out")
    end
end

return function(test)
    local reader, controls = test.reader, test.controls
    local page = reader.rolling.current_page
    local start = controls.word("Anchorage")
    local depth = #DictQuickLookup.window_list
    local full = reader.view.dimen.h

    local function session()
        return test.pin.current(reader)
    end

    local function panelShot(stage)
        local state = session()
        local box = state.area
        assert(state.view == test.top(), "Panel is hidden at " .. stage)
        assert(box.x == 0 and box.w == screen:getWidth())
        assert(box.y == (state.at_top and 0 or screen:getHeight() - box.h))
        assert(reader.view.dimen.h == full, "Pin changed the book viewport")
        local hit = state.view._pin_buttons
        assert(hit and hit.switch and hit.pin and hit.close and hit.size, "Incomplete header")
        local previous, step
        for _, name in ipairs{ "switch", "pin", "size", "close" } do
            local control = hit[name]
            assert(control.y == box.y and control.h == hit.close.h and control.w == hit.close.w,
                "Misaligned pinned button " .. name)
            if previous then
                local distance = control.x - previous.x
                assert(distance >= control.w and (not step or step == distance), "Uneven header spacing")
                step = distance
            end
            previous = control
        end
        test.record("panel", stage, box.y, box.h, reader.view.dimen.h, reader.rolling.current_page)
        test.shot(stage)
    end

    local function active(word, expanded)
        local panel = test.await("pinned " .. word, function()
            local current = session()
            if current and current.view and current.view == test.top() and current.view.lookupword == word
                    and current.expanded == expanded then
                return current
            end
        end)
        assert(panel.reader == reader and panel.channel == "dict")
        assert(reader.highlight.selected_text and reader.highlight.selected_text.text == word,
            "The active article lost its EPUB range")
        checkArticle(panel.view, word)
        return panel.view
    end

    local function ordinary(enabled)
        local view = controls.lookup("Anchorage")
        assert(not session() and reader.view.dimen.h == full, "Dictionary pinned without a tap")
        checkArticle(view, "Anchorage")
        local button = assert(view.button_table:getButtonById("vocabulary"))
        if enabled then
            local pin = assert(controls.header(view, "Pin"), "Show pin button did not expose Pin").dimen
            local row = view.dict_frame[1][3][1]
            local pencil = row[2].dimen
            local count, word = row[3], view.lookup_word_text
            local close = view.dict_title.right_button.ges_events.TapIconButton[1].range
            assert(pin.y > close.y + close.h and view.dict_frame.dimen:contains(pin), "Pin outside word row")
            assert(pin.y == pencil.y and pin.w == pencil.w and pin.h == pencil.h, "Pin differs from Edit")
            local count_end = count.dimen.x + count.padding_left + view.displaynb_text:getSize().w
            assert(pin.x + pin.w < pencil.x and count_end < pin.x,
                "Pin overlaps another action")
            local start_x = pencil.x + pencil.w - row:getSize().w
            assert(start_x + word:getSize().w <= count.dimen.x, "Result count covers the word")
            assert(button.icon == "hl.vocab", "Applied preview differs from Dictionary")
        else
            assert(not controls.header(view, "Pin"), "Pin visible on a clean profile")
            assert(button.text == "Add to Vocabulary" and not button.icon)
        end
        return view
    end

    local function returned()
        controls.reader()
        local anchor = controls.word("Anchorage")
        assert(reader.rolling.current_page == page and start.x == anchor.x and start.y == anchor.y,
            "Lost the first visible line of the EPUB")
        assert(#DictQuickLookup.window_list == depth and reader.view.dimen.h == full,
            "Orphaned dictionary or viewport")
    end

    assert(not test.layouts.get().showPin and not test.layouts.custom("dict"))
    test.record("settings", "off")
    test.shot("reader")
    local stock = ordinary(false)
    test.shot("stock")
    controls.tap(stock.dict_title.right_button.image, "Close stock")
    returned()

    test.configure()
    local view = ordinary(true)
    test.shot("ordinary")
    controls.tap(controls.header(view, "Pin"), "Pin")
    active("Anchorage", false)
    panelShot("pinned")

    local release = controls.hold("starts")
    assert(#test.requests == 2, "Hold started a lookup before release")
    checkArticle(session().view, "Anchorage")
    panelShot("hold")
    release()
    view = active("starts", false)
    assert(#test.requests == 3, "Lookup count changed")
    panelShot("second")
    -- A bare margin used to forward to the detached MovableContainer.
    local margin = view[1].body_area:copy()
    margin.w = 2
    controls.swipe(margin, "north")
    assert(view.shw_widget.htmlbox_widget.page_number == 1, "Margin changed the article")

    controls.tap(controls.header(view, "Expand"), "Expand")
    view = active("starts", true)
    assert(not view._pin_button, "Second Pin in expanded word row")
    panelShot("expanded")
    local html = view.shw_widget.htmlbox_widget
    assert(html.page_number == 1 and html.page_count > 1, "Short scroll fixture")
    controls.swipe(view[1].body_area, "north")
    assert(html.page_number == 2, "Article swipe missed the next page")
    panelShot("scrolled")
    controls.swipe(view[1].body_area, "south")
    assert(html.page_number == 1, "Article did not scroll back")
    controls.tap(controls.header(view, "Shrink"), "Shrink")
    active("starts", false)
    panelShot("compact")

    controls.tapText("Anchorage")
    view = active("Anchorage", false)
    assert(#test.requests == 4, "Tap did not perform a single lookup")
    panelShot("tapped")
    controls.tapText("Anchorage")
    assert(active("Anchorage", false) == view)
    panelShot("again")
    controls.margin()
    assert(active("Anchorage", false) == view and #test.requests == 4)
    panelShot("blank")

    controls.swipe(view._pin_buttons.title, "north")
    assert(active("Anchorage", false) == view and session().at_top)
    panelShot("raised")
    controls.swipe(view._pin_buttons.title, "south")
    assert(active("Anchorage", false) == view and not session().at_top)
    panelShot("reopen")
    test.transitions(test, session, active)
    view = active("Anchorage", false)
    controls.tap(controls.header(view, "Unpin"), "Unpin")
    assert(not session() and test.top() == view and reader.view.dimen.h == full)
    checkArticle(view, "Anchorage")
    assert(view._pin_button and not view._pin_buttons, "Word row not restored")
    test.shot("unpin")
    controls.tap(controls.header(view, "Pin"), "Pin again")
    view = active("Anchorage", false)
    panelShot("repin")
    controls.tapText("starts")
    controls.tapText("the")
    test.await("last rapid tap", function()
        return session() and session().text == "the" and session().view == test.top()
    end)
    assert(reader.highlight.selected_text.text == "the" and #test.requests == 9)
    panelShot("rapid")
    controls.tapText("Anchorage")
    view = active("Anchorage", false)
    local start_box = { x = 0, y = 0, w = screen:getWidth(), h = session().area.y }
    controls.swipe(start_box, "west")
    test.await("next book page", function() return reader.rolling.current_page ~= page end)
    assert(session() and session().view == view and not reader.highlight.selected_text)
    checkArticle(view, "Anchorage")
    test.shot("turned")
    controls.swipe(start_box, "east")
    test.await("previous book page", function() return reader.rolling.current_page == page end)
    assert(session().view == view and #test.requests == 10)
    controls.tapText("starts")
    controls.tap(controls.header(view, "Close pinned"), "Close pinned")
    test.await("first close during lookup", function() return not session() end)
    returned()
    assert(not reader.highlight.selected_text, "Pending word survived close")
    test.shot("return")
end

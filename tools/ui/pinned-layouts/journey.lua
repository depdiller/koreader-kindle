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
        assert(box.x == 0 and box.w == screen:getWidth() and box.y + box.h == screen:getHeight())
        assert(reader.view.dimen.h == full - state.reserve, "Panel and book disagree about height")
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
        if state.folded then
            assert(state.empty and not state.text and not state.selection and not hit.menu)
            assert(not state.view.results and not state.view[1].dock, "Stale controls after clear")
        end
        test.record("panel", stage, box.y, box.h, state.reserve, reader.rolling.current_page)
        test.shot(stage)
    end

    local function active(word, expanded)
        local panel = test.await("pinned " .. word, function()
            local current = session()
            if current and current.view and current.view == test.top() and current.view.lookupword == word
                    and current.expanded == expanded and not current.folded then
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
            assert(controls.header(view, "Pin"), "Show pin button did not expose Pin")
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
    local small = reader.view.dimen.h
    assert(small < full and small > screen:getHeight() / 2, "Unexpected reserved viewport")
    panelShot("pinned")

    local release = controls.hold("starts")
    assert(#test.requests == 2, "Hold started a lookup before release")
    checkArticle(session().view, "Anchorage")
    panelShot("hold")
    release()
    view = active("starts", false)
    assert(#test.requests == 3 and reader.view.dimen.h == small, "Lookup count or viewport changed")
    panelShot("second")

    controls.tap(controls.header(view, "Expand"), "Expand")
    view = active("starts", true)
    assert(reader.view.dimen.h == small, "Expanding reflowed the book")
    panelShot("expanded")
    controls.tap(controls.header(view, "Shrink"), "Shrink")
    active("starts", false)
    assert(reader.view.dimen.h == small, "Shrinking reflowed the book")
    panelShot("compact")

    controls.tapText("starts")
    test.await("empty header", function() return session() and session().folded end)
    assert(not reader.highlight.selected_text and reader.view.dimen.h > small)
    panelShot("folded")
    controls.tapText("starts")
    assert(session().folded and #test.requests == 3 and reader.rolling.current_page == page)
    panelShot("again")

    local reopen = controls.hold("Anchorage")
    assert(session().folded and #test.requests == 3, "Holding reopened the panel before release")
    reopen()
    view = active("Anchorage", false)
    assert(reader.view.dimen.h == small and #test.requests == 4)
    panelShot("reopen")
    test.transitions(test, session, active)
    view = active("Anchorage", false)
    controls.tap(controls.header(view, "Unpin"), "Unpin")
    assert(not session() and test.top() == view and reader.view.dimen.h == full)
    checkArticle(view, "Anchorage")
    test.shot("unpin")
    controls.tap(controls.header(view, "Pin"), "Pin again")
    view = active("Anchorage", false)
    panelShot("repin")
    controls.tap(controls.header(view, "Close pinned"), "Close pinned")
    returned()
    test.shot("return")
end

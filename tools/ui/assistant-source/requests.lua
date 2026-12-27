local controls = ...
local Device = controls.Device
local Dialogs = controls.Dialogs
local UIManager = controls.UIManager
local translate = controls.translate
local close = controls.close
local openSource = controls.openSource

return function(reader, output, replaceQuery, tap, checkSavedRetry)
    local actions = require("prompts/actions")
    local History = require("koassistant_message_history")
    local Builder = require("message_builder")
    local selection = "A coastal current moves past the reef."
    local nearby = "The almanac marks the route."
    local outgoing
    local restore = replaceQuery(function(messages, _, callback)
        outgoing = messages[#messages].content
        callback(true, "Answer from the local request fixture.")
    end)
    local function direct(action, text, features)
        features.auto_save_all_chats = false
        Dialogs.executeDirectAction(reader, action, text, { features = features }, reader.koassistant)
        UIManager:forceRePaint()
        return assert(_G.ActiveChatViewer or UIManager:getTopmostVisibleWidget())
    end

    local ok, err = xpcall(function()
        local content, sources = Builder.build{
            prompt = { prompt = "{surrounding_context}\nExplain." },
            context = "highlight",
            data = { highlighted_text = "reef", selection_source = "selection",
                surrounding_context = "Literal {highlighted_text} appears here." },
        }
        assert(content:find("Literal {highlighted_text} appears here.", 1, true))
        assert(content:find('Selected text:\n"reef"', 1, true) and #sources == 2)
        content, sources = Builder.build{
            prompt = { prompt = "Explain." }, context = "highlight",
            data = { highlighted_text = "reef", selection_source = "selection",
                surrounding_context = nearby, additional_input = nearby },
        }
        assert(content:find(nearby, 1, true) and #sources == 1 and sources[1].kind == "selection",
            "A question that repeats nearby text was mistaken for a book source")

        content, sources = Builder.build{
            prompt = { prompt = "{annotations_section}" }, context = "book",
            data = { annotations = nearby, _annotations_degraded = true },
        }
        assert(content:find(nearby, 1, true) and #sources == 1 and sources[1].kind == "highlights")

        for _, full_page in ipairs({ false, true }) do
            local owner = direct(actions.special.translate, selection, {
                is_full_page_translate = full_page, translate_hide_highlight_mode = "always_hide",
            })
            assert(outgoing:find(selection, 1, true) and not outgoing:find(nearby, 1, true))
            local panel = openSource(owner, tap, full_page and "Sent: page text" or "Sent: selected text only")
            assert(panel.text == translate(full_page and "Page text" or "Selected text") .. "\n" .. selection)
            if full_page then Device.screen:shot(output .. "/source-ai-translate-page.png") end
            close(owner)
            assert(not UIManager:isWidgetShown(panel))
        end

        local wiki = actions.getById("wiki")
        local cache = require("koassistant_action_cache")
        cache.clearWikiEntry(reader.document.file, "highlight", selection)
        local before_wiki = outgoing
        local first_wiki = direct(wiki, selection, {})
        assert(outgoing ~= before_wiki and outgoing:find(selection, 1, true))
        local first_panel = openSource(first_wiki, tap, "Sent: selected text only")
        local expected = first_panel.text
        close(first_wiki)
        outgoing = nil
        local cached_wiki = direct(wiki, selection, {})
        local cached_panel = openSource(cached_wiki, tap, "Sent: selected text only")
        assert(not outgoing and cached_panel.text == expected, "AI Wiki lost the source on cached reopen")
        close(cached_wiki)
        cache.clearWikiEntry(reader.document.file, "highlight", selection)

        local synthetic_sources
        Dialogs.executeActionForResult(wiki, "Almanac (X-Ray entity)", reader, { features = {
            _forced_surrounding_context = "AI-generated X-Ray description.",
        } }, reader.koassistant, nil, function(result, metadata)
            assert(result, metadata)
            synthetic_sources = metadata.sent_book_sources
        end)
        assert(outgoing:find("Almanac (X-Ray entity)", 1, true) and not synthetic_sources,
            "Wiki misidentified an X-Ray entity as selected book text")

        local long_original = ("An almanac describes the route over the reef.\n\n"):rep(80)
        local moved = direct(actions.special.translate, long_original, { translate_hide_highlight_mode = "always_hide" })
        -- Move the header close to the edge, independently of the answer toolbar height.
        local header = moved._titlebar.dimen
        moved.movable._moved_offset_y = Device.screen:getHeight() - header.y - 2 * header.h
        UIManager:setDirty(moved, "ui")
        UIManager:forceRePaint()
        local moved_panel = openSource(moved, tap, "Sent: selected text only", true)
        assert(moved_panel.scroll_text_w.htmlbox_widget.page_count > 1)
        close(moved)

        local bulk_text = ("Бухта под маяком. "):rep(1000)
        local bulk_history = History:new()
        bulk_history:addUserMessage(bulk_text, true, nil, {{ kind = "book", text = bulk_text }})
        local evidence = bulk_history:getBookSources()
        assert(#evidence == 1 and evidence[1].truncated and #evidence[1].text <= 16384)
        assert(require("util").fixUtf8(evidence[1].text) == evidence[1].text)
        local file = reader.document.file
        assert(cache.setSummaryCache(file, "Summary from the local fixture.", 1, {
            sent_book_sources = evidence, full_document = true,
        }))
        reader.koassistant:showCacheViewer{
            name = translate("Summary"), key = cache.SUMMARY_CACHE_KEY, data = assert(cache.getSummaryCache(file)),
        }
        local summary = UIManager:getTopmostVisibleWidget()
        local summary_panel = openSource(summary, tap, "Book text sent")
        assert(summary_panel.text:find(translate("Book text"), 1, true))
        assert(summary_panel.scroll_text_w.htmlbox_widget.page_count > 1)
        close(summary)
        assert(cache.clearArtifact(file, cache.SUMMARY_CACHE_KEY))

        local xray = require("json").encode{ type = "fiction", current_state = { summary = "A coastal fixture." } }
        assert(cache.setXrayCache(file, xray, 1, { sent_book_sources = evidence, full_document = true }))
        reader.koassistant:showCacheViewer{
            name = "X-Ray", key = cache.XRAY_CACHE_KEY, data = assert(cache.getXrayCache(file)),
        }
        UIManager:forceRePaint()
        local browser = require("koassistant_xray_browser")
        local menu = assert(browser.menu)
        assert(menu.item_table[1].text == translate("Book text sent") .. "  ›")
        local slot = menu.item_group[1].dimen
        tap(slot.x + math.floor(slot.w / 2), slot.y + math.floor(slot.h / 2))
        local xray_panel = assert(browser._source_viewer)
        assert(xray_panel.scroll_text_w.htmlbox_widget.page_count > 1)
        Device.screen:shot(output .. "/source-xray.png")
        close(xray_panel)
        assert(not browser._source_viewer and UIManager:getTopmostVisibleWidget() == menu)
        assert(not xray_panel.scroll_text_w.htmlbox_widget.document)
        menu.item_table[1].callback()
        xray_panel = assert(browser._source_viewer)
        close(menu)
        assert(not browser.menu and not browser._source_viewer and not UIManager:isWidgetShown(xray_panel))
        assert(cache.clearArtifact(file, cache.XRAY_CACHE_KEY))
        assert(cache.describeBookSource({ sent_book_sources = {}, source_mode = "summary" }) == translate("No book text sent"))

        local typed = direct(actions.getById("dictionary"), "typed-only", {
            _no_context_available = true, dictionary_context_mode = "sentence",
        })
        assert(typed.title == "Dict AI" and outgoing:find("typed-only", 1, true) and not typed._show_sent_book_text)
        close(typed)

        for _, include in ipairs({ false, true }) do
            local compose = Dialogs.showChatGPTDialog(reader, selection, { features = {
                auto_save_all_chats = false, auto_save_chats = false, _focused_composer = true,
                _compose_nearby_text = nearby, _compose_include_nearby = include,
            } }, nil, reader.koassistant)
            compose:setInputText("What is the author describing?", true)
            local schedule, submit = UIManager.scheduleIn
            UIManager.scheduleIn = function(self, delay, callback, ...)
                if delay == 0.1 then
                    submit = callback
                else
                    return schedule(self, delay, callback, ...)
                end
            end
            local ok_send, send_error = pcall(compose.button_table:getButtonById("send").callback)
            UIManager.scheduleIn = schedule
            assert(ok_send, send_error)
            assert(submit, "The composer did not schedule its request")()
            local owner = assert(_G.ActiveChatViewer)
            assert(outgoing:find(selection, 1, true) and (outgoing:find(nearby, 1, true) ~= nil) == include)
            local panel = openSource(owner, tap, include and "Sent: selected and nearby text" or "Sent: selected text only")
            assert(panel.text:find(selection, 1, true) and (panel.text:find(nearby, 1, true) ~= nil) == include)
            if include then
                Device.screen:shot(output .. "/source-ask-ai.png")
                owner.pin_callback(owner)
                UIManager:forceRePaint()
                local prompt = assert(owner._actions_menu)
                local button = assert(prompt.button_table:getButtonById("ok"))
                button.callback()
                local pins = require("koassistant_pinned_manager")
                local file = reader.document.file
                local pin = assert(pins.getPinnedForDocument(file)[1])
                assert(pin.sent_book_sources and #pin.sent_book_sources == 2)
                assert(pins.removePin(file, pin.id))
                if UIManager:getTopmostVisibleWidget() ~= owner then close(UIManager:getTopmostVisibleWidget()) end
            end

            local encoded = require("json").encode(owner._message_history:getMessages())
            local saved = History:fromSavedMessages(require("json").decode(encoded))
            local saved_viewer = require("koassistant_chatgptviewer"):new{
                title = "A saved chat", text = owner.text, original_history = saved,
            }
            close(owner)
            UIManager:show(saved_viewer)
            local saved_panel = openSource(saved_viewer, tap)
            assert(saved_panel.text == panel.text, "Restoring history lost the sent book text")
            close(saved_viewer)
            if include then checkSavedRetry(reader, saved, replaceQuery) end
        end
    end, debug.traceback)
    restore()
    assert(ok, err)
end

local controls = ...
local Device = controls.Device
local UIManager = controls.UIManager
local observe = controls.observe
local tapButton = controls.tapButton
local replaceQuery = controls.replaceQuery
local dir = controls.dir
local openMatchingCard = controls.openMatchingCard
local selectDefinition = controls.selectDefinition

local checkDefinitionFragments = dofile(dir .. "dictionary-and-explain.lua")
local checkTranslationCards = dofile(dir .. "translation-cards.lua")
local checkTranslationNotes = dofile(dir .. "translation-notes.lua")

return function(reader, point, output, single_card)
    local Dialogs = require("koassistant_dialogs")
    local Actions = require("prompts.actions")
    local quick, deep, translate = Actions.special.quick_define, Actions.special.deep, Actions.special.translate
    local wiki = Actions.highlight.wiki
    local plugin = reader.koassistant
    local service = plugin.action_service
    local original_actions = rawget(service, "getDictionaryPopupActionObjects")
    local original_languages = rawget(plugin, "getCombinedLanguages")
    local quote, nearby = "Unique reading term", "Distinct sentence surrounding the term."
    local book_selection
    if not single_card then
        reader.highlight:onHold(nil, { pos = point })
        book_selection = assert(reader.highlight.selected_text)
        reader.highlight:onClose()
    end
    local request, complete
    local restore = replaceQuery(function(messages, config, callback)
        assert(not complete, "Multiple replacement requests are in progress")
        request = { prompt = messages[#messages].content, features = config.features }
        complete = callback
        return { _streaming = true }
    end)
    local function respond(...)
        local callback = assert(complete, "The replacement did not start a provider request")
        complete = nil
        callback(...)
        UIManager:forceRePaint()
    end
    local function current(text)
        local viewer = assert(_G.ActiveChatViewer)
        assert(viewer.text:find(text, 1, true) and UIManager:isWidgetShown(viewer))
        return viewer
    end
    local function showMore(viewer)
        tapButton(assert(viewer.button_table:getButtonById("dictionary_actions")))
        return assert(viewer._actions_menu)
    end
    local function assertPending(owner, opts)
        assert(complete and _G.ActiveChatViewer == owner and UIManager:isWidgetShown(owner),
            opts.label .. " closed the current answer before completion")
        assert(request.prompt:find(quote, 1, true), "Replacement lost the selected passage")
        if opts.nearby ~= nil then
            assert(request.features.dictionary_context_mode == (opts.nearby and "paragraph" or "none")
                and (request.prompt:find(nearby, 1, true) ~= nil) == opts.nearby,
                "Replacement changed the current answer context")
        end
        if opts.language then
            assert(request.features.translation_language == opts.language
                and request.prompt:find(opts.language, 1, true), "Replacement requested the wrong translation language")
        end
    end
    local function tapLabel(menu, text)
        for _, row in ipairs(menu.buttontable.buttons_layout) do
            for _, button in ipairs(row) do
                if button.text == text then
                    tapButton(button)
                    return
                end
            end
        end
        error("Missing replacement option: " .. text)
    end

    local function openTranslationMenu(viewer)
        tapButton(viewer._titlebar.left_button)
        return assert(viewer._actions_menu)
    end

    local ok, err = xpcall(function()
        service.getDictionaryPopupActionObjects = function() return { quick, deep, wiki } end
        plugin.getCombinedLanguages = function() return { "English", "Russian" } end
        local notes = assert(package.loaded.vocab_notes)
        local session = {
            UIManager = UIManager,
            Device = Device,
            Dialogs = Dialogs,
            Actions = Actions,
            observe = observe,
            tapButton = tapButton,
            selectDefinition = selectDefinition,
            openMatchingCard = openMatchingCard,
            reader = reader,
            point = point,
            plugin = plugin,
            output = output,
            single_card = single_card,
            translate = translate,
            quote = quote,
            book_selection = book_selection,
            notes = notes,
            respond = respond,
            current = current,
            assertPending = assertPending,
            tapLabel = tapLabel,
            openTranslationMenu = openTranslationMenu,
        }
        checkDefinitionFragments(session)

        local config = { features = {
            dictionary_context = nearby, dictionary_context_mode = "paragraph", auto_save_all_chats = false,
        } }
        Dialogs.executeDirectAction(reader, quick, quote, config, plugin)
        respond(true, "Previous definition")
        local original = current("Previous definition")
        tapButton(assert(showMore(original):getButtonById("regenerate")))
        assert(original._actions_menu):onClose()
        UIManager:forceRePaint()
        tapButton(showMore(original):getButtonById("switch_action"))
        local switch = { label = "Switch Action", nearby = true }
        assertPending(original, switch)
        assert(request.features.dictionary_view and not request.features.compact_view,
            "Switch Action leaked the previous compact view into Deep Analysis")
        respond(false, nil, "Simulated connection error", nil, nil, "Incomplete analysis", false)
        local failed = UIManager:getTopmostVisibleWidget()
        assert(failed.text == "Simulated connection error\n\nIncomplete analysis" and current("Previous definition") == original)
        observe(output, "connection-failure", { message = failed.text, previous = original.text })
        Device.screen:shot(output .. "/ai-switch-action-failed.png")
        tapButton(failed.button_table:getButtonById("retry"))
        assertPending(original, switch)
        service.getDictionaryPopupActionObjects = function()
            return { quick, deep, Actions.special.dictionary, wiki }
        end
        respond(true, "Completed linguistic analysis")
        local updated = current("Completed linguistic analysis")
        assert(updated.dictionary_view and not updated.compact_view and not UIManager:isWidgetShown(original))
        selectDefinition(updated, "linguistic analysis")
        observe(output, "retried-answer", { answer = updated.text, old_visible = UIManager:isWidgetShown(original) == true })
        assert(updated._text_selection_popup:onClose())
        UIManager:forceRePaint()
        Device.screen:shot(output .. "/ai-switch-action-success.png")
        tapButton(showMore(updated):getButtonById("switch_action"))
        local chooser = assert(updated._actions_menu)
        assert(chooser.title == "Switch action")
        UIManager:forceRePaint()
        Device.screen:shot(output .. "/ai-dictionary-switch-action.png")
        tapLabel(chooser, "Quick Define")
        assertPending(updated, switch)
        UIManager:close(updated)
        respond(true, "Result after the answer was closed")
        assert(not _G.ActiveChatViewer and UIManager:getTopmostVisibleWidget() == reader,
            "A late result reopened the answer after closing")
        observe(output, "closed-chat", {
            viewer_active = _G.ActiveChatViewer ~= nil, returned_to_book = UIManager:getTopmostVisibleWidget() == reader,
        })

        checkTranslationCards(session)
        checkTranslationNotes(session)

        -- Built-in AI Wiki stays out of the compact chooser but uses the same direct-action entry point.
        assert(wiki.exclude_from_compact)
        Dialogs.executeDirectAction(reader, quick, quote, config, plugin)
        respond(true, "Answer beneath AI Wiki request")
        local prior = current("Answer beneath AI Wiki request")
        Dialogs.executeDirectAction(reader, wiki, quote, config, plugin, prior)
        assertPending(prior, { label = "AI Wiki" })
        respond(false, nil, "Wiki interrupted", nil, nil, "Partial encyclopedia entry", true)
        local stopped = UIManager:getTopmostVisibleWidget()
        assert(stopped.title == "Stopped · partial answer" and stopped.text == "Partial encyclopedia entry"
            and current("Answer beneath AI Wiki request") == prior)
        tapButton(stopped.button_table:getButtonById("retry"))
        assertPending(prior, { label = "AI Wiki" })
        respond(true, "Completed encyclopedia entry")
        local article = UIManager:getTopmostVisibleWidget()
        assert(article.simple_view and article.text:find("Completed encyclopedia entry", 1, true)
            and not UIManager:isWidgetShown(prior))
        UIManager:close(article)
        Dialogs.executeDirectAction(reader, quick, quote, config, plugin)
        respond(true, "Answer beneath cached AI Wiki")
        prior = current("Answer beneath cached AI Wiki")
        Dialogs.executeDirectAction(reader, wiki, quote, config, plugin, prior)
        article = UIManager:getTopmostVisibleWidget()
        assert(not complete and article.simple_view and article.text:find("Completed encyclopedia entry", 1, true)
            and not UIManager:isWidgetShown(prior), "Cached AI Wiki did not replace the answer directly")
        UIManager:close(article)
    end, debug.traceback)
    restore()
    service.getDictionaryPopupActionObjects = original_actions
    plugin.getCombinedLanguages = original_languages
    assert(ok, err)
end

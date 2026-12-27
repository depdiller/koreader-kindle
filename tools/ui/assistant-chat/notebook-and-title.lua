return function(session)
    local UIManager = session.UIManager
    local reader = session.reader
    local output = session.output
    local finish = session.finish
    local ReaderUI = session.ReaderUI
    local Notebook = session.Notebook
    local InputDialog = session.InputDialog
    local MultiConfirmBox = session.MultiConfirmBox
    local screen = session.screen
    local rotation = session.rotation
    local history = session.history
    local initial_chats = session.initial_chats
    local document_path = session.document_path
    local answer = session.answer
    local quote = session.quote
    local restoreStorage = session.restoreStorage
    local run = session.run
    local openAnswer = session.openAnswer
    local openSave = session.openSave
    local getTitleEditor = session.getTitleEditor
    local openHistory = session.openHistory
    local openNotebook = session.openNotebook
    local rotate = session.rotate
    local saveTitle = session.saveTitle
    local tapButton = session.tapButton

    run(function()
        openAnswer(false, function(viewer)
            local editor = openHistory(viewer)
            editor:setInputText("Title before rotation", true)
            editor:onShowKeyboard()
            editor._input_widget:moveCursorToCharPos(7)
            UIManager:forceRePaint()
            local keyboard = editor:isKeyboardVisible()
            rotate((rotation + 1) % 4, function(rotated)
                local recreated = getTitleEditor()
                assert(rotated ~= viewer and recreated ~= editor and recreated.title == "Save Chat"
                    and recreated:getInputText() == "Title before rotation"
                    and not UIManager:isWidgetShown(editor), "Rotation lost the chat title draft")
                local cursor_retained = recreated._input_widget.charpos == 7
                local keyboard_retained = recreated:isKeyboardVisible() == keyboard
                recreated:setInputText("Title edited after rotation", true)
                screen:shot(output .. "/chat-save-title-rotated.png")
                saveTitle(recreated)
                local chats = history:getChatsUnified(reader, document_path)
                assert(#chats == initial_chats + 1
                    and chats[1].title == "Title edited after rotation"
                    and chats[1].messages[#chats[1].messages].content == answer
                    and not UIManager:isWidgetShown(recreated),
                    "Save after rotation used the stale chat title editor")
                assert(cursor_retained and keyboard_retained, "Rotation reset the title cursor or keyboard")
                local notification = UIManager:getTopmostVisibleWidget()
                if notification ~= rotated then UIManager:close(notification) end
                tapButton(assert(openSave(rotated):getButtonById("save_chat")))
                local updated = assert(history:getChatById(document_path, chats[1].id))
                assert(updated.title == "Title edited after rotation"
                    and #history:getChatsUnified(reader, document_path) == initial_chats + 1,
                    "Saving an existing answer replaced its title or created a duplicate")
                UIManager:close(rotated)

                openAnswer(true, function(unsaved)
                    local cancelling = openHistory(unsaved)
                    cancelling:setInputText("Discard after rotation", true)
                    rotate(rotation, function(current)
                        local cancel_dialog = getTitleEditor()
                        assert(cancel_dialog ~= cancelling and cancel_dialog:getInputText() == "Discard after rotation")
                        tapButton(assert(cancel_dialog.button_table:getButtonById("close")))
                        assert(UIManager:getTopmostVisibleWidget() == current
                            and not UIManager:isWidgetShown(cancel_dialog)
                            and #history:getChatsUnified(reader, document_path) == initial_chats + 1,
                            "Close after rotation saved the title draft or left its editor open")

                        local other_book = {
                            document = { file = "/offline/other.epub", info = { has_pages = true, number_of_pages = 100 } },
                            view = { state = { page = 91 } },
                            toc = { getTocTitleByPage = function() return "Other book chapter" end },
                        }
                        local active_reader = ReaderUI.instance
                        ReaderUI.instance = other_book
                        local ok, result = pcall(openNotebook, current, "append_chat")
                        ReaderUI.instance = active_reader
                        assert(ok, result)
                        if result ~= current then UIManager:close(result) end
                        local document = assert(Notebook.read(document_path))
                        assert(document:find(answer, 1, true) and document:find(quote, 1, true)
                            and not document:find("Page 91", 1, true)
                            and not document:find("Other book chapter", 1, true),
                            "Notebook used page or chapter from another book")

                        local existing_editor = openHistory(current)
                        existing_editor:setInputText("Explicitly saved answer", true)
                        saveTitle(existing_editor)
                        local saved_id = assert(current.original_history.chat_id,
                            "Manual Save did not save an answer that skipped auto-save")
                        local explicitly_saved = assert(history:getChatById(document_path, saved_id))
                        assert(explicitly_saved.title == "Explicitly saved answer")
                        local saved_notification = UIManager:getTopmostVisibleWidget()
                        if saved_notification ~= current then UIManager:close(saved_notification) end

                        local notebook = openNotebook(current, "view_notebook")
                        assert(notebook.text and notebook.text:find(answer, 1, true),
                            "View Notebook did not show the persisted answer")
                        rotate((rotation + 1) % 4, function(with_notebook)
                            local open_notebook = assert(with_notebook._actions_menu)
                            assert(open_notebook ~= notebook and not UIManager:isWidgetShown(notebook)
                                and open_notebook.text:find(answer, 1, true),
                                "Rotation lost the open Notebook")
                            screen:shot(output .. "/chat-save-notebook.png")
                            UIManager:close(open_notebook)
                            assert(UIManager:getTopmostVisibleWidget() == with_notebook,
                                "Closing Notebook did not return to its answer")
                            local editing = openNotebook(with_notebook, "edit_notebook")
                            local draft = editing:getInputText() .. "\nUnconfirmed Notebook edit"
                            editing:setInputText(draft, true)
                            editing._input_widget:moveCursorToCharPos(8)
                            tapButton(assert(editing.button_table:getButtonById("close")))
                            local initial_confirmation = UIManager:getTopmostVisibleWidget()
                            assert(getmetatable(initial_confirmation) == MultiConfirmBox,
                                "Closing the dirty Notebook editor did not ask about unsaved edits")
                            rotate(rotation, function(with_editor)
                                local editor = assert(with_editor._actions_menu)
                                assert(editor ~= editing and not UIManager:isWidgetShown(editing)
                                    and getmetatable(editor) == InputDialog
                                    and editor:getInputText() == draft and editor._input_widget.charpos == 8
                                    and editor.button_table:getButtonById("save").enabled,
                                    "Rotation lost the unsaved Notebook edit, cursor, or Save state")
                                local confirmation = UIManager:getTopmostVisibleWidget()
                                assert(getmetatable(confirmation) == MultiConfirmBox
                                    and confirmation ~= initial_confirmation and not UIManager:isWidgetShown(initial_confirmation),
                                    "Rotation lost the unsaved changes confirmation")
                                screen:shot(output .. "/chat-save-notebook-editor-rotated.png")
                                UIManager:close(with_editor)
                                assert(not UIManager:isWidgetShown(editor) and not UIManager:isWidgetShown(confirmation)
                                    and not Notebook.read(document_path):find("Unconfirmed Notebook edit", 1, true),
                                    "Closing Chat left the Notebook editor open or saved its draft")

                                openAnswer(false, function(closing)
                                    local title_editor = openHistory(closing)
                                    UIManager:close(closing)
                                    assert(not UIManager:isWidgetShown(title_editor),
                                        "Closing Chat left its title editor open")
                                    G_reader_settings:saveSetting("chat_storage_version", 2)
                                    openAnswer(false, function(v2_answer)
                                        local v2_editor = openHistory(v2_answer)
                                        v2_editor:setInputText("DocSettings chat title", true)
                                        saveTitle(v2_editor)
                                        local id = assert(v2_answer.original_history.chat_id)
                                        local saved = assert(history:getChatByIdFromDocSettings(document_path, id))
                                        assert(saved.title == "DocSettings chat title"
                                            and saved.messages[#saved.messages].content == answer,
                                            "Chat History could not save to DocSettings")
                                        local v2_notification = UIManager:getTopmostVisibleWidget()
                                        if v2_notification ~= v2_answer then UIManager:close(v2_notification) end
                                        UIManager:close(v2_answer)
                                        restoreStorage()
                                        finish(true)
                                    end)
                                end)
                            end)
                        end)
                    end)
                end)
            end)
        end)
    end)
end

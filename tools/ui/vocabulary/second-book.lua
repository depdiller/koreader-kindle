local DataStorage = require("datastorage")
local Device = require("device")
local SQ3 = require("lua-ljsqlite3/init")
local UIManager = require("ui/uimanager")

local fixture, checkDictionaryEditing = ...
local baseline = fixture.baseline
local deleteCard = fixture.controls.deleteCard
local openDictionaryCard = fixture.lookup.openDictionaryCard
local waitForLookup = fixture.lookup.waitForLookup
local vocabularyRow = fixture.state.vocabularyRow

local function checkAmbiguousBookAliases(reader, notes)
    local db = SQ3.open(DataStorage:getSettingsDir() .. "/vocabulary_builder.sqlite3")
    db:exec([[
        INSERT INTO title (name) VALUES ('Second matching group fixture');
        INSERT INTO vocabulary (word, title_id, create_time, due_time, source)
            SELECT 'Second source fixture', t.id, v.create_time, v.due_time, v.source
            FROM vocabulary v JOIN title t ON t.name = 'Second matching group fixture'
            WHERE v.word = 'person';
    ]])
    local canonical = notes.getBookTitle(reader)
    local add = assert(notes.getCard("person"))
    add.id, add.word, add.book_title = nil, "Ambiguous source fixture", canonical
    assert(notes.addWord(add))
    assert(vocabularyRow(add.word)[2] == canonical and vocabularyRow("person")[2] == "Renamed source",
        "Adding a card preferred an arbitrary group among matching sources")
    db:exec([[DELETE FROM vocabulary WHERE word IN ('Ambiguous source fixture', 'Second source fixture');
        DELETE FROM title WHERE id NOT IN (SELECT title_id FROM vocabulary WHERE title_id IS NOT NULL);]])
    db:close()
end

local function checkSecondBookTitle(reader, finish, saved_definition, output)
    local path = reader.document.file .. "-same-title.txt"
    local file = assert(io.open(path, "w"))
    file:write("Reader and Choice appear by and large in this different book.\n")
    file:close()
    local title, authors = reader.doc_props.title, reader.doc_props.authors
    reader:switchDocument(path, true, function(second)
        local ok, err = xpcall(function()
            second.doc_props.title, second.doc_props.authors = title, authors
            local canonical = title .. " - " .. authors
            local document = second.document
            local start = document:getXPointer()
            local last = document:getNextVisibleWordEnd(start)
            local function lookupInBook(word)
                second.highlight.selected_text = { text = word, pos0 = start, pos1 = last }
                second.dictionary:onLookupWord(word, true, nil, second.highlight)
            end
            if saved_definition then
                second.doc_props.title = "Another book"
                second.dictionary:onLookupWord("reader", true)
                waitForLookup(second, nil, function(popup)
                    for index, result in ipairs(popup.results) do
                        if result.word == "reader" then
                            popup:changeDictionary(index)
                            break
                        end
                    end
                    assert(popup.lookupword == "reader", "The dictionary fixture did not return the lowercase headword")
                    local action = assert(popup.button_table:getButtonById("vocabulary"))
                    assert(action.text == "Add to Vocabulary" and popup._vocabulary_saved,
                        "Another book and a lowercase headword hid the existing card")
                    openDictionaryCard(popup)
                    local card = UIManager:getTopmostVisibleWidget()
                    assert(card.title == "Reader" and card.text:find(saved_definition, 1, true)
                        and not vocabularyRow("reader"), "Opening another spelling did not reuse the original card")
                    local notes = assert(package.loaded.vocab_notes)
                    local selection = { text = "Reader", pos0 = start, pos1 = last }
                    local unicode = notes.capture("Слово", "Unicode definition", second, selection)
                    assert(notes.addWord(unicode) and notes.hasWord("СЛОВО"))
                    assert(notes.addWord(notes.capture("СЛОВО", "Another definition", second, selection)))
                    assert(notes.getCard("СЛОВО").note == "Another definition"
                        and notes.getCard("Слово").note == unicode.note)
                    UIManager:forceRePaint()
                    deleteCard(card)
                    local confirmation = UIManager:getTopmostVisibleWidget()
                    confirmation.ok_callback()
                    assert(not vocabularyRow("Reader") and action.text == "Add to Vocabulary",
                        "Deleting via a different spelling did not remove the original card")
                    popup:onClose()
                    local expression = "by and large"
                    lookupInBook(expression)
                    waitForLookup(second, popup, function(found)
                        assert(found.lookupword == expression and found.results[found.dict_index].is_html)
                        local vocabulary = assert(found.button_table:getButtonById("vocabulary"))
                        assert(vocabulary.text == "Add to Vocabulary")
                        vocabulary.callback()
                        local saved = assert(notes.getCard("BY AND LARGE"))
                        assert(saved.word == expression and saved.note == "Mostly & generally.\nOn the whole."
                            and not notes.hasWord("by"), "Dictionary did not save the whole HTML expression as readable text")
                        openDictionaryCard(found)
                        local expression_card = UIManager:getTopmostVisibleWidget()
                        assert(expression_card.title == expression)
                        UIManager:forceRePaint()
                        Device.screen:shot(output .. "/dictionary-expression-card.png")
                        UIManager:close(expression_card)
                        found:onClose()
                        local unmatched = "Qzxvjkq"
                        second.dictionary:onLookupWord(unmatched, true)
                        waitForLookup(second, found, function(missing)
                            assert(missing.results[missing.dict_index].no_result)
                            local button = assert(missing.button_table:getButtonById("vocabulary"))
                            button.callback()
                            assert(not notes.hasWord(unmatched), "Dictionary saved a placeholder as an article")
                            missing:onClose()
                            if baseline then finish(true); return end
                            second.dictionary:onLookupWord("Choice", true)
                            waitForLookup(second, missing, function(multiple)
                                assert(#multiple.results == 2, "The editing fixture must have two results")
                                checkDictionaryEditing(multiple, output)
                                multiple:onClose()
                                finish(true)
                            end, finish)
                        end, finish)
                    end, finish)
                end, finish)
                return
            end
            local function addWord(word, expected_title, done)
                local previous = second.dictionary.dict_window
                lookupInBook(word)
                waitForLookup(second, previous, function(popup)
                    local action = assert(popup.button_table:getButtonById("vocabulary"))
                    assert(popup.lookupword == word and action.text == "Add to Vocabulary")
                    action.callback()
                    local saved = assert(vocabularyRow(word))
                    assert(saved[2] == expected_title and saved[7], "Unexpected source group: " .. tostring(saved[2]))
                    popup:onClose()
                    done()
                end, finish)
            end
            addWord("Reader", canonical, function()
                assert(vocabularyRow("person")[2] == "Renamed source", "Same metadata merged different books into one renamed group")
                local db = SQ3.open(DataStorage:getSettingsDir() .. "/vocabulary_builder.sqlite3")
                db:exec([[UPDATE title SET name = 'Legacy source fixture'
                    WHERE id = (SELECT title_id FROM vocabulary WHERE word = 'Reader');]])
                db:close()
                addWord("Choice", "Legacy source fixture", function()
                    assert(vocabularyRow("Reader")[2] == "Legacy source fixture"
                        and vocabularyRow("Choice")[2] == "Legacy source fixture",
                        "Adding a word did not reuse the verified book group")
                    finish(true)
                end)
            end)
        end, debug.traceback)
        if not ok then finish(false, err) end
    end)
end

return {
    checkAmbiguousBookAliases = checkAmbiguousBookAliases,
    checkSecondBookTitle = checkSecondBookTitle,
}

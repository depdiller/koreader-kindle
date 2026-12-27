local _ = require("gettext")
local Device = require("device")
local Size = require("ui/size")
local UIManager = require("ui/uimanager")

local fixture = ...
local waitForLookup = fixture.lookup.waitForLookup
local vocabularyRow = fixture.state.vocabularyRow
local checkDictionaryToolbar = fixture.toolbar.checkDictionaryToolbar

return function(reader, output, finish, selection)
    local previous_lang = _.current_lang
    assert(_.changeLang("ru"), "Missing Russian catalogue")
    -- These project-specific labels are absent from the upstream catalogue.
    _.translation["Add to Vocabulary"] = "Добавить это новое слово в Словарь изучения"
    _.translation["View card"] = "Посмотреть карточку"
    _.translation["In Vocabulary"] = "В словаре"
    _.translation["AI…"] = "ИИ…"
    local function restore(ok, err)
        _.changeLang(previous_lang)
        finish(ok, err)
    end
    reader.highlight.selected_text = { text = "Choice", pos0 = selection.pos0, pos1 = selection.pos1 }
    reader.dictionary:onLookupWord("Choice", true, nil, reader.highlight)
    waitForLookup(reader, nil, function(popup)
        assert(#popup.results == 2)
        popup:changeDictionary(2)
        UIManager:forceRePaint()
        local vocab, ai = checkDictionaryToolbar(popup, output, "multiple-ru")
        local toolbar = popup.button_table
        if #toolbar.buttons > 1 then
            assert(vocab.dimen.w == toolbar.width and vocab.dimen.y < ai.dimen.y,
                "A longer localized action did not get a dedicated row")
            local prev = toolbar:getButtonById("prev_dict").dimen
            local next = toolbar:getButtonById("next_dict").dimen
            assert(prev.y == ai.dimen.y and next.y == ai.dimen.y,
                "The extra row split the Dictionary navigation")
            assert(prev.x == vocab.dimen.x and next.x + next.w == vocab.dimen.x + vocab.dimen.w
                and math.abs(2 * (ai.dimen.x - vocab.dimen.x) + ai.dimen.w - vocab.dimen.w) <= 1,
                "Dictionary arrows should stay at the dock edges and AI should stay centered")
        end
        Device.screen:shot(output .. "/dictionary-navigation-ru.png")
        local original = vocab.dimen:copy()
        local active_definition = popup.results[popup.dict_index].definition
        vocab.callback()
        local saved = assert(vocabularyRow("Choice"), "The selected word was not saved")
        assert(saved[3] == active_definition, "Add to Vocabulary did not use the active Dictionary article")
        UIManager:forceRePaint()
        checkDictionaryToolbar(popup, output, "saved-ru", true)
        assert(popup._vocabulary_status.text == _("In Vocabulary") and vocab.dimen == original,
            "A localized saved label moved its Vocabulary button or failed to update the badge")
        Device.screen:shot(output .. "/dictionary-saved-ru.png")
        local heading = popup.lookup_word_text
        local paint_heading = heading.paintTo
        local heading_left, heading_y, word_right
        heading.paintTo = function(self, bb, x, y)
            heading_left, heading_y = x, y
            word_right = x + self:getSize().w
            return paint_heading(self, bb, x, y)
        end
        local long_word = ("Сверхдлинноеслово"):rep(15)
        local status = popup._vocabulary_status
        local paint_status = status.paintTo
        local status_left, status_right, status_y
        status.paintTo = function(self, bb, x, y)
            status_left = x
            status_right = x + self:getSize().w
            status_y = y
            return paint_status(self, bb, x, y)
        end
        heading:setText(long_word)
        UIManager:setDirty("all", "ui")
        UIManager:forceRePaint()
        local fitted, ellipsis = heading:getFittedText()
        local heading_right = assert(heading_left) + popup._vocabulary_word_width
        Device.screen:shot(output .. "/dictionary-long-saved-ru.png")
        local metrics = assert(io.open(output .. "/dictionary-long-saved-ru.tsv", "w"))
        local gap = assert(status_left) - word_right
        local chevron = popup._vocabulary_chevron
        local badge_right = chevron.dimen.x + chevron.dimen.w
        metrics:write("text_intact\tvisible_bytes\tellipsis\tbadge_right\theading_right\tgap\n")
        metrics:write(string.format("%s\t%d\t%s\t%d\t%d\t%d\n", tostring(heading.text == long_word), #fitted,
            tostring(ellipsis), badge_right, heading_right, gap))
        metrics:close()
        assert(heading.text == long_word and ellipsis and badge_right <= heading_right,
            "Long Russian heading hides the saved badge or overruns the dictionary controls")
        assert(gap == Device.screen:scaleByDPI(11), "Saved badge has the wrong gap before the label")
        local baseline = heading_y + heading:getBaseline()
        assert(status_y + status:getBaseline() == baseline, "The badge and lookup word need the same baseline")
        assert(chevron.dimen.x == status_right + Size.padding.small, "The badge needs a gap before its chevron")
        local chevron_bottom
        for y = chevron.dimen.y, chevron.dimen.y + chevron.dimen.h - 1 do
            for x = chevron.dimen.x, chevron.dimen.x + chevron.dimen.w - 1 do
                if Device.screen.bb:getPixel(x, y):getColor8().a < 185 then
                    chevron_bottom = y + 1
                    break
                end
            end
        end
        assert(chevron_bottom and math.abs(chevron_bottom - baseline) <= 1,
            "The bottom of the drawn chevron should align with the common baseline")
        popup:onClose()
        restore(true)
    end, restore)
end

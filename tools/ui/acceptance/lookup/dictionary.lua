local UI = require("ui/uimanager")
local BD = require("ui/bidi")
local Size = require("ui/size")
local gettext = require("gettext")

return function(controls)
    local top, gesture, press, ink = controls.top, controls.gesture, controls.press, controls.ink
    local toolbar, button, tapCorner = controls.toolbar, controls.button, controls.tapCorner

    local function htmlResult(word, long, dict)
        return {dict=dict or "Lexicon", word=word, is_html=true,
            definition=("<p>Reader opens the dictionary.</p>"):rep(long and 45 or 1)}
    end

    local function dictionaries(reader, probe, replace)
        local settings = reader.koassistant.settings
        local dictionary = reader.dictionary
        local function open(results)
            dictionary:showDict("running", results or {
                htmlResult("run", false), htmlResult("runs", true, "Second") })
            local popup = assert(dictionary.dict_window)
            assert(top() == popup and popup.lookupword == "run")
            return popup
        end
        local many = {"dictionary", "wiki", "quick_define", "dictionary_deep"}
        local function variant(font, actions, locale)
            -- An empty list alone gets repopulated by the default-action migration.
            local features = settings:readSetting("features") or {}
            features.enable_dictionary_hook = #actions > 0
            settings:saveSetting("features", features)
            settings:saveSetting("dictionary_popup_actions", actions)
            G_reader_settings:saveSetting("dict_font_size", font)
            local popup = open()
            local bar = popup.button_table
            assert(popup.dict_font_size == font and not button(popup,"prev_dict").enabled)
            assert(button(popup,"vocabulary").text == gettext("Add to Vocabulary"))
            assert(not not bar:getButtonById("koa_dictionary_more") == (#actions > 1), locale)
            assert(not not bar:getButtonById("koa_dictionary_dictionary") == (#actions == 1), locale)
            return popup, toolbar(bar)
        end
        local popup, marks = variant(16, {}, "disabled")
        probe("lookup.dictionary/single-saved-and-multiple-actions", "dictionary-disabled-small", marks)
        local prev, next = button(popup,"prev_dict"), button(popup,"next_dict")
        tapCorner(prev.dimen, false, false)
        assert(top() == popup and popup.dict_index == 1 and not prev.enabled)
        tapCorner(next.dimen, false, true)
        assert(top() == popup and popup.dict_index == 2 and prev.enabled and not next.enabled)
        tapCorner(next.dimen, true, true)
        assert(top() == popup and popup.dict_index == 2)
        -- KOReader's Geom:contains includes the first pixel of the divider to the right.
        press(prev.dimen, prev.dimen.w)
        assert(top() == popup and popup.dict_index == 1)
        popup:onClose()
        assert(not UI:isWidgetShown(popup) and not dictionary.dict_window)
        popup, marks = variant(24, {"dictionary"}, "direct")
        probe("lookup.dictionary/single-saved-and-multiple-actions", "dictionary-direct-large", marks)
        popup:onClose()
        -- Exercise every installed catalogue, rotating the independent size and
        -- action choices without assuming locale names or filesystem order.
        local lfs = require("libs/libkoreader-lfs")
        local locales = {}
        for lang in lfs.dir(gettext.dirname) do
            if lang:match("^%a") and lfs.attributes(gettext.dirname.."/"..lang.."/"..gettext.textdomain..".mo") then
                locales[#locales+1] = lang
            end
        end
        table.sort(locales)
        assert(#locales>0)
        local fonts, menus = {16,20,28}, {{},{"dictionary"},many}
        for i, lang in ipairs(locales) do
            assert(gettext.changeLang(lang),lang)
            BD.setup(lang)
            popup, marks = variant(fonts[(i-1)%3+1],menus[math.floor((i-1)/3)%3+1],lang)
            local label = "dictionary-language-"..lang:lower():gsub("_","-")
            probe("lookup.dictionary/single-saved-and-multiple-actions",label,marks)
            popup:onClose()
        end
        BD.setup("en")
        assert(gettext.changeLang("ru"))
        gettext.translation["Add to Vocabulary"] = "Добавить это новое слово в Словарь изучения"
        popup, marks = variant(28, many, "ru")
        assert(not button(popup,"vocabulary").label_widget:isTruncated())
        probe("lookup.dictionary/single-saved-and-multiple-actions", "dictionary-russian-wrap", marks)
        popup:onClose()
        gettext.changeLang("en")
        BD.setup("ar")
        popup, marks = variant(20, many, "ar")
        assert(BD.mirroredUILayout())
        probe("lookup.dictionary/single-saved-and-multiple-actions", "dictionary-mirrored-many", marks)
        local rect = popup.dict_frame[1][3][1][2].ges_events.TapIconButton[1].range
        local function edit(offset, hold)
            press(rect, offset, hold)
            local editor = assert(popup.input_dialog)
            assert(UI:isWidgetShown(editor) and editor:getInputText() == (hold and "run" or "running"),editor:getInputText())
            return editor
        end
        local editor = edit(0, true)
        probe("lookup.dictionary/pencil-and-count", "pencil-rtl-headword", editor:getInputText())
        editor:onCloseDialog()
        top()
        editor = edit(rect.w-1, false)
        probe("lookup.dictionary/pencil-and-count", "pencil-rtl-query", editor:getInputText())
        editor:onCloseDialog()
        top()
        local index = popup.dict_index
        gesture("tap", rect.x+rect.w+1, rect.y+math.floor(rect.h/2))
        assert(top()==popup and popup.dict_index==index and popup.input_dialog==editor)
        probe("lookup.dictionary/pencil-and-count", "pencil-rtl-count-edge", tostring(index))
        local trigger = button(popup,"koa_dictionary_more").dimen
        next = button(popup,"next_dict")
        assert(next.dimen.x + next.dimen.w + Size.line.medium == trigger.x)
        press(next.dimen, next.dimen.w)
        assert(top() == popup and popup.dict_index == 2)
        tapCorner(button(popup,"prev_dict").dimen, false, true)
        assert(popup.dict_index == 1)
        local function actionsMenu(right)
            tapCorner(trigger, right, right)
            local menu = assert(popup._assistant_actions_menu)
            assert(top() == menu and popup.menu_opened[menu] and popup.dict_index == 1)
            local count = 0
            for _, row in ipairs(menu.buttons) do
                for _, item in ipairs(row) do
                    count = count + 1
                    assert(item.id == "koa_dictionary_" .. many[count] and menu:getButtonById(item.id))
                end
            end
            assert(count == #many)
            return menu
        end
        local first = actionsMenu(false)
        gesture("tap", 0, 0)
        assert(top() == popup and not UI:isWidgetShown(first) and not popup._assistant_actions_menu
            and not popup.menu_opened[first])
        local reopened = actionsMenu(true)
        assert(first ~= reopened)
        UI:close(popup)
        assert(top() == reader and not UI:isWidgetShown(reopened) and not popup._assistant_actions_menu
            and not dictionary.dict_window)
        -- The closed RTL lookup has already repainted the reader. Restore its
        -- LTR footer before opening the next lookup, whose refresh is local.
        BD.setup("en")
        UI:setDirty(reader, "ui")
        UI:forceRePaint()
        local title = ("DictionaryName"):rep(6)
        local long = ("headword"):rep(9)
        popup = open({htmlResult("run",false,title), htmlResult(long,true,title),htmlResult("run",false,"Other")})
        press(popup.dict_title.left_button.dimen)
        local picker = top()
        local row = picker.buttontable.buttons_layout[2]
        assert(#row==2 and row[1].text==long and row[2].text==title and ink(row[2].dimen)>0)
        probe("lookup.dictionary/result-picker-and-ai-menu", "picker-long-columns", tostring(row[1].dimen.w))
        press(row[2].dimen)
        assert(top()==popup and popup.dict_index==2)
        press(popup.dict_title.left_button.dimen,nil,true)
        local grouped = top()
        assert(#grouped.buttons==2 and grouped.buttons[1][1].text==title)
        probe("lookup.dictionary/result-picker-and-ai-menu", "picker-long-grouped", tostring(#grouped.buttons))
        press(grouped:getButtonById("button1").dimen)
        local sub = top()
        assert(sub~=grouped and sub.buttons[2][1].text==long)
        probe("lookup.dictionary/result-picker-and-ai-menu", "picker-group-submenu", tostring(#sub.buttons))
        press(sub.buttontable.buttons_layout[1][1].dimen)
        assert(top()==popup and popup.dict_index==1)
        popup:onClose()

        -- Only the StarDict transport is replaced. LookupWord, owner callbacks,
        -- document layout, selection menu and article navigation are real.
        BD.setup("ar")
        replace(dictionary,"stardictLookup",function(self,word,_,_,boxes,link,close,context)
            assert(word=="Reader", word)
            self:showDict(word,{htmlResult(word,false),htmlResult(word,true,"Long")},boxes,link,close,context)
        end)
        popup = open()
        local function nested(parent)
            local html = parent.shw_widget.htmlbox_widget
            local page = html.document:openPage(html.page_number)
            local first = page:getPageText()[1][1]
            page:close()
            local x = html.dimen.x + math.floor((first.x0+first.x1)/2)
            local y = html.dimen.y + math.floor((first.y0+first.y1)/2)
            gesture("hold",x,y)
            gesture("hold_release",x,y)
            local menu = assert(parent._definition_popup,"HTML selection menu")
            local lookup = assert(menu:getButtonById("lookup_selection"))
            assert(top()==menu and html.highlight_text=="Reader", tostring(html.highlight_text))
            press(lookup.dimen,lookup.dimen.w-2)
            local child = top()
            assert(child~=parent and child.lookupword=="Reader" and child.is_html)
            return child
        end
        local child = nested(popup)
        probe("lookup.dictionary/html-and-nested-selection", "html-short-to-short", child.lookupword)
        press(button(child,"next_dict").dimen,1)
        assert(child.dict_index==2 and child.shw_widget.htmlbox_widget.document:getPages()>1)
        probe("lookup.dictionary/html-and-nested-selection", "html-short-to-long", tostring(child.dict_index))
        child:onClose()
        assert(top()==popup)
        press(button(popup,"next_dict").dimen,1)
        assert(popup.dict_index==2)
        child = nested(popup)
        probe("lookup.dictionary/html-and-nested-selection", "html-long-to-short", child.lookupword)
        press(button(child,"next_dict").dimen,1)
        assert(child.dict_index==2 and child.is_html)
        probe("lookup.dictionary/html-and-nested-selection", "html-long-to-long", tostring(child.dict_index))
        press(button(child,"prev_dict").dimen,button(child,"prev_dict").dimen.w-2)
        assert(child.dict_index==1)
        child:onClose()
        assert(top()==popup)
        popup:onClose()
        BD.setup("en")
    end

    return dictionaries
end

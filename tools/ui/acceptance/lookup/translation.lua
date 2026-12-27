local UI = require("ui/uimanager")
local Device = require("device")
local BD = require("ui/bidi")
local Reader = require("apps/reader/readerui")
local Translator = require("ui/translator")
local Trapper = require("ui/trapper")
local Network = require("ui/network/manager")
local gettext = require("gettext")
local Info = require("ui/widget/infomessage")

return function(controls, article, retryArticle)
    local top, gesture, press, toolbar = controls.top, controls.gesture, controls.press, controls.toolbar
    local button, tapCorner, await = controls.button, controls.tapCorner, controls.await

    local function translations(reader, point, probe, replace)
        local source, reply, status
        local function respond()
            if status=="wait" then coroutine.yield() end
            if status=="error" then return true, {} end
            if status=="cancel" then return false end
            return true, {{{reply, source}},nil,"en"}
        end
        replace(Trapper,"dismissableRunInSubprocess",respond)
        local function open(original, text, from_book)
            source, reply = original, text
            Translator:_showTranslation(original,true,"en","fr",from_book)
            local viewer = top()
            assert(viewer.context.translation==text)
            return viewer
        end
        local function selectText(viewer)
            local inner = viewer.scroll_text_w.text_widget
            local x,y = inner:_getXYForCharPos(2)
            x,y = inner.dimen.x+x+1,inner.dimen.y+y+3
            gesture("hold",x,y)
            gesture("hold_release",x,y)
            assert(viewer.selected_translation=="Fixture",tostring(viewer.selected_translation))
            assert(button(viewer,"cancel_selection"))
        end
        local copied
        replace(Device.input,"setClipboardText",function(s) copied=s end)
        local short = open("Reader","Fixture text.")
        assert(not short.original_truncated)
        local unselected = toolbar(short.button_table)
        probe("lookup.translation/result-dock-short-and-long","translate-short-ink",unselected)
        local function expectCopy(text)
            local notice = top()
            assert(copied == text and notice.text == "Copied to clipboard.")
            UI:close(notice)
            assert(top() == short and not short.child and not short.selected_translation)
            assert(toolbar(short.button_table) == unselected, "Copy changed the original dock")
        end
        tapCorner(button(short,"copy_translation").dimen, true, true)
        expectCopy("Fixture text.")
        selectText(short)
        assert(button(short,"save_definition"))
        local selected = toolbar(short.button_table)
        probe("lookup.translation/result-dock-short-and-long","translate-selected-ink",selected)
        tapCorner(button(short,"cancel_selection").dimen, false, false)
        assert(not short.selected_translation and toolbar(short.button_table) == unselected)
        selectText(short)
        assert(toolbar(short.button_table) == selected)
        tapCorner(button(short,"copy_selection").dimen, true, false)
        expectCopy("Fixture")
        local function openMenu()
            press(short.titlebar.left_button.dimen, 0)
            local menu = assert(short.child)
            assert(top() == menu and menu.buttons[1][1].text == "Copy original")
            return menu
        end
        local menu = openMenu()
        tapCorner(menu.buttontable.buttons_layout[1][1].dimen, false, true)
        expectCopy("Reader")
        assert(not UI:isWidgetShown(menu))
        local reopened = openMenu()
        assert(reopened ~= menu)
        short:onClose()
        assert(top() == reader and not short.child and not UI:isWidgetShown(reopened))
        local again = open("Reader","Fixture text.")
        assert(again ~= short and not again.child and not again.selected_translation)
        assert(toolbar(again.button_table) == unselected)
        tapCorner(again.titlebar.right_button.dimen, true, false)
        assert(top() == reader and not UI:isWidgetShown(again))
        BD.setup("ar")
        local original = ("Reader in the harbour. "):rep(70)
        local long = open(original,("Fixture passage. "):rep(90))
        assert(long.original_truncated and BD.mirroredUILayout())
        probe("lookup.translation/result-dock-short-and-long","translate-rtl-long",toolbar(long.button_table))
        selectText(long)
        assert(not long.button_table:getButtonById("save_definition"))
        probe("lookup.translation/result-dock-short-and-long","translate-rtl-selection",toolbar(long.button_table))
        tapCorner(button(long,"cancel_selection").dimen, true, true)
        assert(not long.selected_translation and button(long,"copy_translation"))
        long:onClose()
        BD.setup("en")
        assert(gettext.changeLang("ru"))
        gettext.translation["Copy translation"]="Копировать весь текст перевода в буфер обмена"
        gettext.translation["Save as definition"]="Сохранить выделенный фрагмент как определение"
        gettext.translation["Cancel selection"]="Отменить выделение фрагмента"
        local localized = open("Reader","Fixture passage.")
        probe("lookup.translation/result-dock-short-and-long","translate-long-labels",toolbar(localized.button_table))
        selectText(localized)
        probe("lookup.translation/result-dock-short-and-long","translate-wrapped-selection",toolbar(localized.button_table))
        tapCorner(button(localized,"cancel_selection").dimen, true, true)
        assert(not localized.selected_translation and button(localized,"copy_translation"))
        localized:onClose()
        gettext.changeLang("en")
        for _, word in ipairs({"two words","123!?"}) do
            local view=open(word,"Fixture passage.")
            selectText(view)
            local save=view.button_table:getButtonById("save_definition")
            if word=="123!?" then
                assert(not save)
                probe("lookup.translation/result-dock-short-and-long","translate-punctuation",tostring(save~=nil))
            else
                assert(save and view.context.word==word)
                probe("lookup.translation/result-dock-short-and-long","translate-nbsp",view.context.word)
            end
            view:onClose()
        end
        -- Keep relative review labels identical across the two independent homes.
        -- UI deadlines still run on the monotonic clock.
        local wall = os.time
        local instant = wall{year=2026,month=12,day=26,hour=12}
        replace(os,"time",function(date) return date and wall(date) or instant end)
        local first,sourceA=article(reader,point,"First article.")
        local old=assert(require("vocab_notes").getCards("Reader")[1])
        assert(old.source==sourceA and old.note=="First article." and top()==first and first._vocabulary_saved)
        probe("lookup.dictionary/single-saved-and-multiple-actions","dictionary-saved-first-book",old.note)
        first:onClose()
        reader.highlight:clear()
        local function hold()
            reader.highlight:onHold(nil,{pos=point})
            assert(reader.highlight.selected_text.text=="Reader")
            reader.highlight:onHoldRelease()
        end
        status="error"
        hold()
        Translator:showTranslation("Reader",true,"en","fr",true)
        local failure = top()
        assert(getmetatable(failure)==Info and failure.text=="Translation failed." and not reader.highlight.selected_text)
        probe("lookup.translation/copy-more-selection-and-handoff","translate-error-dialog",failure.text)
        UI:close(failure)
        status="cancel"
        Translator:_showTranslation("Reader",true,"en","fr",false)
        local cancelled=top()
        assert(getmetatable(cancelled)==Info and cancelled.text=="Translation interrupted.")
        probe("lookup.translation/copy-more-selection-and-handoff","translate-interrupted-dialog",cancelled.text)
        UI:close(cancelled)
        local deferred
        replace(Network,"willRerunWhenOnline",function(_,run) deferred=run return true end)
        hold()
        Translator:showTranslation("Reader",true,"en","fr",true)
        assert(deferred and not reader.highlight.selected_text and top()==reader)
        probe("lookup.translation/copy-more-selection-and-handoff","translate-wifi-detached",tostring(reader.highlight.selected_text==nil))
        -- Pause at the transport boundary after sending, then switch the actual Reader.
        hold()
        status,source,reply="wait","Reader","Stale text"
        local pending = coroutine.create(function()
            Translator:_showTranslation(source,true,"en","fr",true)
        end)
        assert(coroutine.resume(pending))
        assert(coroutine.status(pending)=="suspended")
        local workspace = assert(os.getenv("KINDLE_ACCEPT_PDF"):match("^(.+)/"))
        local path = workspace.."/LookupSecond.txt"
        local book=assert(io.open(path,"w"))
        book:write("Reader opens another book.\nSecond lookup source.")
        book:close()
        reader:switchDocument(path)
        await(function()
            local current=Reader.instance
            return current and current.document and current.document.file==path and top()==current
        end,"Second book")
        local second=Reader.instance
        assert(coroutine.resume(pending))
        assert(coroutine.status(pending)=="dead" and top()==second and second~=reader)
        probe("lookup.translation/copy-more-selection-and-handoff","translate-late-response",second.document.file:match("[^/]+$"))
        local requests=0
        replace(Trapper,"dismissableRunInSubprocess",function() requests=requests+1 return false end)
        deferred()
        assert(requests==0 and top()==second)
        probe("lookup.translation/copy-more-selection-and-handoff","translate-wifi-stale",tostring(requests))
        retryArticle(second,old,probe)
    end

    return translations
end

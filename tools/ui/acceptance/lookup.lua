local UI = require("ui/uimanager")
local Device = require("device")
local screen = Device.screen
local Event = require("ui/event")
local Geom = require("ui/geometry")
local BD = require("ui/bidi")
local time = require("ui/time")
local Reader = require("apps/reader/readerui")
local Translator = require("ui/translator")
local Trapper = require("ui/trapper")
local Network = require("ui/network/manager")
local Wiki = require("ui/wikipedia")
local BB = require("ffi/blitbuffer")
local Size = require("ui/size")
local gettext = require("gettext")
local Info = require("ui/widget/infomessage")
local Confirm = require("ui/widget/confirmbox")

local function top()
    UI:forceRePaint()
    return UI:getTopmostVisibleWidget()
end

local function gesture(name, x, y)
    UI:sendEvent(Event:new("Gesture", { ges = name, pos = Geom:new{x=x,y=y}, time=time.now() }))
    UI:forceRePaint()
end

local function press(box, offset, hold)
    local x, y = box.x + (offset or math.floor(box.w/2)), box.y + math.floor(box.h/2)
    if hold then
        gesture("hold", x, y)
        gesture("hold_release", x, y)
    else
        gesture("tap", x, y)
    end
end

local function ink(box)
    assert(box.x >= 0 and box.y >= 0 and box.x + box.w <= screen:getWidth()
        and box.y + box.h <= screen:getHeight(), "Offscreen control")
    local count = 0
    for y = box.y, box.y + box.h - 1 do
        for x = box.x, box.x + box.w - 1 do
            if screen.bb:getPixel(x,y):getColor8().a < 240 then count = count + 1 end
        end
    end
    return count
end

local function divider(x, y, w, h)
    for py = y, y + h - 1 do
        for px = x, x + w - 1 do
            assert(screen.bb:getPixel(px, py):getColor8().a == BB.COLOR_GRAY.a,
                "Broken dock separator at " .. px .. "," .. py)
        end
    end
end

local function toolbar(bar)
    local box = bar.dimen
    local sep, pad = Size.line.medium, Size.span.vertical_default
    local target = math.ceil(9.6 * (Device:getDeviceScreenDPI() or screen:getDPI()) / 25.4)
    assert(bar.zero_sep and bar.sep_width == sep and box.w == bar.width and #bar.buttons > 0)
    assert(box.x >= 0 and box.y >= 0 and box.x + box.w <= screen:getWidth()
        and box.y + box.h <= screen:getHeight(), "Offscreen dock")
    local y = box.y
    local measurements = {}
    -- TextViewer may prepend a titlebar focus target to buttons_layout on D-pad devices.
    for _, row in ipairs(bar.buttons) do
        assert(#row > 0, "Empty dock row")
        divider(box.x, y, box.w, sep)
        y = y + sep + pad
        -- A solitary icon retains its square target when wrapped labels occupy separate rows.
        local first = assert(bar:getButtonById(row[1].id)).dimen
        local width = #row == 1 and row[1].icon and target or box.w
        local left = box.x + math.floor((box.w - width) / 2)
        local x, height = left, first.h
        for j = 1, #row do
            local column = BD.mirroredUILayout() and #row + 1 - j or j
            local id = assert(row[column].id)
            local cell = assert(bar:getButtonById(id), id)
            local b = cell.dimen
            assert(cell.ges_events.TapSelectButton[1].range == b, "Wrong tap range: " .. id)
            assert(b.x == x and b.y == y and b.h == height,
                string.format("%s at %d,%d, expected %d,%d", id, b.x, b.y, x, y))
            assert(b.w >= target and b.h >= target, "Small dock button: " .. id .. " " .. b.w .. "x" .. b.h)
            local n = ink{x=b.x+3, y=b.y+3, w=b.w-6, h=b.h-6}
            assert(n > 0, "Blank command: " .. id)
            measurements[#measurements+1] = string.format("%s=%d,%d,%d,%d,%d", id, b.x, b.y, b.w, b.h, n)
            x = x + b.w
            if j < #row then
                divider(x, y, sep, height)
                x = x + sep
            end
        end
        assert(x == left + width, "Unexpected dock row width")
        y = y + height + pad
    end
    assert(y == box.y + box.h, "Unexpected dock height")
    return table.concat(measurements, "|")
end

local function button(view, id)
    return assert(view.button_table:getButtonById(id), id)
end

local function tapCorner(box, right, bottom)
    gesture("tap", box.x + (right and box.w - 1 or 0), box.y + (bottom and box.h - 1 or 0))
end

local function await(predicate, reason)
    local deadline = time.now() + time.s(8)
    while not predicate() do
        assert(time.now() < deadline, reason)
        coroutine.yield()
    end
end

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

local function wikipedia(reader, probe, replace)
    local lookup = reader.wikipedia
    lookup.wiki_languages = {"en","fr"}
    lookup.disable_history = true
    G_reader_settings:saveSetting("wikipedia_show_image",true)
    G_reader_settings:saveSetting("wikipedia_show_more_images",false)
    G_reader_settings:saveSetting("wikipedia_save_in_book_dir",false)
    -- ui_test.py runs in a fresh AppImage tree under TemporaryDirectory.
    -- A relative export directory keeps the confirmation text identical across runs.
    local export = "LookupExport"
    assert(require("libs/libkoreader-lfs").mkdir(export))
    G_reader_settings:saveSetting("wikipedia_save_dir",export)
    local fail
    replace(Wiki,"loadPage",function(_,word,lang,kind)
        if fail then error("offline failure") end
        local title = lang=="fr" and "Port" or "Harbour"
        if kind==3 then
            return {parse={pageid=1,revid=2,displaytitle=title,sections={},
                text={["*"]="<p>Offline harbour article</p>"}}}
        end
        local page = {title=title,index=0,extract=("Offline "..title.." article. "):rep(kind==1 and 8 or 65),
            thumbnail={width=54,height=48,source="fixture"}, pageimage="Harbour.png"}
        if kind==1 then page.length=2048 end
        return {query={pages={page}}}
    end)
    local add = Wiki.addImages
    replace(Wiki,"addImages",function(self,page,...)
        add(self,page,...)
        local image = assert(page.images[1])
        local bb = BB.new(image.width,image.height,BB.TYPE_BB8)
        bb:fill(BB.COLOR_BLACK)
        bb:paintRect(5,5,image.width-10,image.height-10,BB.COLOR_WHITE)
        bb:paintRect(10,10,image.width-20,math.floor(image.height/2),BB.COLOR_GRAY)
        image.bb = bb
    end)
    reader:handleEvent(Event:new("LookupWikipedia","harbour",true,nil,false,"en"))
    local intro = top()
    assert(intro.is_wiki and intro.lang=="en" and intro.stw_widget.text_widget.images[1].bb)
    probe("lookup.dictionary/wikipedia","wiki-image-offline",intro.images[1].title)
    press(button(intro,"search").dimen)
    local french = top()
    assert(french.lang=="fr" and french.lookupword=="Port")
    probe("lookup.dictionary/wikipedia","wiki-rotate-language",french.lang)
    press(button(french,"wikipedia").dimen)
    await(function() return top().is_wiki_fullpage end,"Full Wikipedia article")
    local full = top()
    assert(full.lookupword=="Port" and full.lang=="fr")
    press(button(full,"save").dimen)
    local confirm = top()
    assert(getmetatable(confirm)==Confirm and confirm.text:find("Port",1,true) and confirm.text:find("epub",1,true),tostring(confirm.text))
    probe("lookup.dictionary/wikipedia","wiki-epub-confirm",full.lookupword)
    UI:close(confirm)
    confirm.ok_callback()
    await(function() return getmetatable(top())==Confirm end,"EPUB creation")
    local saved = top()
    assert(saved.text:find("Article saved",1,true),saved.text)
    local file = assert(io.open(export.."/Port.FR.epub","rb"))
    local zip = file:read("*a")
    file:close()
    assert(zip:sub(1,2)=="PK" and zip:find("META-INF/container.xml",1,true) and zip:find("content.opf",1,true))
    probe("lookup.dictionary/wikipedia","wiki-exported-epub",zip:sub(1,2))
    UI:close(saved)
    while top().is_wiki do top():onClose() end
    fail=true
    reader:handleEvent(Event:new("LookupWikipedia","harbour",true,nil,false,"en"))
    local error_view = top()
    assert(error_view.results.no_result and error_view.definition:find("Failed searching Wikipedia",1,true))
    probe("lookup.dictionary/wikipedia","wiki-response-failure",error_view.definition:match("[^\n]+"))
    error_view:onClose()
end

local function article(reader, point, text)
    local dict = reader.dictionary
    reader.highlight:onHold(nil,{pos=point})
    assert(reader.highlight.selected_text.text=="Reader")
    local context=assert(dict:captureVocabularyLookup("Reader",reader.highlight))
    assert(context.entry.source)
    dict:showDict("Reader",{{dict="Lexicon",word="Reader",definition=text}},nil,nil,nil,context)
    local popup=top()
    assert(popup==dict.dict_window and popup.lookupword=="Reader")
    press(button(popup,"vocabulary").dimen)
    return popup,context.entry.source
end

local function retryArticle(reader, old, probe)
    local notes=require("vocab_notes")
    local SQ3=require("lua-ljsqlite3/init")
    local dbpath=require("datastorage"):getSettingsDir().."/vocabulary_builder.sqlite3"
    local function sql(statement)
        local db=SQ3.open(dbpath)
        local ok,err=pcall(db.execsql,db,statement)
        db:close()
        assert(ok,err)
    end
    local point
    for y=8,math.floor(screen:getHeight()/2),6 do
        for x=8,screen:getWidth()-8,8 do
            local sample=Geom:new{x=x,y=y}
            local page=reader.view:screenToPageTransform(sample)
            local hit=page and reader.document:getWordFromPosition(page,true)
            if hit and hit.word=="Reader" then point=sample break end
        end
        if point then break end
    end
    local popup,source=article(reader,assert(point,"Second book word"),"Second article.")
    local comparison=top()
    assert(source~=old.source and comparison.comparison and comparison.item.id==old.id)
    local replace=button(comparison,"replace_card")
    sql("CREATE TRIGGER reject_lookup BEFORE UPDATE ON vocabulary BEGIN SELECT RAISE(ABORT,'reject lookup'); END")
    local ok,err=pcall(press,replace.dimen)
    sql("DROP TRIGGER reject_lookup")
    assert(ok,err)
    local notice=top()
    assert(notice.text=="Unable to add to Vocabulary.",tostring(notice.text))
    local unchanged=assert(notes.getCardById(old.id))
    assert(unchanged.source==old.source and unchanged.note==old.note and unchanged.due_time==old.due_time)
    probe("lookup.dictionary/single-saved-and-multiple-actions","dictionary-update-failure",notice.text)
    UI:close(notice)
    assert(top()==comparison and UI:isWidgetShown(popup))
    press(replace.dimen)
    local updated=assert(notes.getCardById(old.id))
    assert(top()==popup and #notes.getCards("Reader")==1 and updated.note=="Second article."
        and updated.source==source and updated.definition_kind=="dictionary")
    probe("lookup.dictionary/single-saved-and-multiple-actions","dictionary-update-retry",updated.note)
    popup:onClose()
    reader.highlight:clear()
end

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

return function(reader, point, probe, finish)
    local restore = {}
    local function replace(object,key,value)
        local old=rawget(object,key)
        restore[#restore+1]=function() object[key]=old end
        object[key]=value
    end
    local thread=coroutine.create(function()
        replace(Network,"willRerunWhenOnline",function() return false end)
        dictionaries(reader,probe,replace)
        wikipedia(reader,probe,replace)
        translations(reader,point,probe,replace)
    end)
    local function step()
        local ok,err=coroutine.resume(thread)
        if ok and coroutine.status(thread)~="dead" then
            UI:scheduleIn(0.05,step)
            return
        end
        for i=#restore,1,-1 do restore[i]() end
        if not ok then finish(false,debug.traceback(thread,err)) else finish(true) end
    end
    step()
end

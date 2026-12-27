local UI = require("ui/uimanager")
local Device = require("device")
local screen = Device.screen
local Geom = require("ui/geometry")

return function(controls)
    local top, press, button = controls.top, controls.press, controls.button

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

    return article, retryArticle
end

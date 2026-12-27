local UI = require("ui/uimanager")
local Event = require("ui/event")
local Wiki = require("ui/wikipedia")
local BB = require("ffi/blitbuffer")
local Confirm = require("ui/widget/confirmbox")

return function(controls)
    local top, press, button, await = controls.top, controls.press, controls.button, controls.await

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

    return wikipedia
end

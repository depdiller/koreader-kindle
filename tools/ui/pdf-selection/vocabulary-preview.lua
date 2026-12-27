local Device = require("device")
local ReaderUI = require("apps/reader/readerui")
local UIManager = require("ui/uimanager")
local time = require("ui/time")

return function(filename, selection, output, finish)
    local reader = assert(ReaderUI.instance)
    reader:onClose()
    ReaderUI:doShowReader(filename)
    UIManager:forceRePaint()
    reader = assert(ReaderUI.instance)
    local notes = require("vocab_notes")
    local card = notes.capture("PDF source fixture", "A test definition", reader, selection)
    local position, available, range = notes.resolveSource(card, reader)
    assert(position == selection.pos0.page and range and range[2].page == selection.pos1.page,
        "Vocabulary did not retain the PDF selection coordinates")
    local previews = require("kindle_vocab_passage")
    local preview = previews.show(reader, reader, position, reader.document:getPageCount(), available, { range = range })
    local origin = reader.paging.current_page
    local deadline = time.now() + time.s(12)
    local function step()
        local pending = preview.requests and preview.requests.pending or preview.page_request
        if pending and time.now() < deadline then
            UIManager:scheduleIn(0.05, step)
            return
        end
        local ok, err = xpcall(function()
            local image = assert(not pending and preview.image, "PDF source page did not render")
            local gray = 0
            for y = 0, image:getHeight() - 1, 3 do
                for x = 0, image:getWidth() - 1, 3 do
                    local shade = image:getPixel(x, y):getColor8().a
                    if shade >= 140 and shade <= 210 then gray = gray + 1 end
                end
            end
            assert((gray > 30) == (preview.page ~= 2), "Wrong highlight on PDF source page " .. preview.page)
            UIManager:forceRePaint()
            Device.screen:shot(output .. "/pdf-vocabulary-source-" .. preview.page .. ".png")
            if preview.page < selection.pos1.page then
                preview:onNextPage()
                deadline = time.now() + time.s(12)
                UIManager:nextTick(step)
            else
                preview:onClose()
                assert(reader.paging.current_page == origin and #reader.annotation.annotations == 1,
                    "Vocabulary preview changed the reader or its original annotations")
                finish(true)
            end
        end, debug.traceback)
        if not ok then finish(false, err) end
    end
    step()
end

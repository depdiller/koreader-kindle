local util = require("util")
local Event = require("ui/event")

local Book = {}

function Book.context(highlight)
    return {
        rolling = not not highlight.ui.rolling,
        paging = not not highlight.ui.paging,
        defaults = highlight.view.highlight,
    }
end

function Book.extend(highlight, source)
    return highlight.ui.document:extendXPointersToSentenceSegment(source.pos0, source.pos1)
end

function Book.clean(text)
    return util.cleanupSelectedText(text)
end

function Book.chapter(highlight, position)
    return table.concat(highlight.ui.toc:getFullTocTitleByPage(position), " \u{25b8} ")
end

function Book.insert(highlight, item)
    local index = highlight.ui.annotation:addItem(item)
    highlight.view.footer:maybeUpdateFooter()
    return index
end

function Book.notify(highlight, item, index, modify_datetime)
    highlight.ui:handleEvent(Event:new("AnnotationsModified", {
        item, nb_highlights_added = 1, index_modified = index, modify_datetime = modify_datetime,
    }))
end

function Book.lookup(highlight, index, boxes)
    highlight:highlightFromHoldPos()
    if not highlight.selected_text then return end
    local dictionary = highlight.ui.dictionary
    -- An explicit Dictionary action stays local even if word gestures use AI.
    local lookup = dictionary._koassistant_original_onLookupWord or dictionary.onLookupWord
    lookup(dictionary, Book.clean(highlight.selected_text.text), false, boxes(highlight, index), highlight)
end

return Book

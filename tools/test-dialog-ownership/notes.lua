local Windows = require("kindle_dialog_ownership")

local fixture = ...
local addons = fixture.addons
local assertStack = fixture.assertStack
local core = fixture.core
local Event = fixture.Event
local identity = fixture.identity
local loadMethod = fixture.loadMethod
local logger = fixture.logger
local noop = fixture.noop
local UIManager = fixture.UIManager
local widget = fixture.widget

local function testNotes()
    local ReaderUI, ReaderBookmark, ReaderHighlight = {}, {}, {}
    local function new(class, opts)
        return setmetatable(widget(opts), { __index = class })
    end
    local InputDialog = { new = new, onShowKeyboard = noop, onCloseWidget = noop }
    function InputDialog:extend(opts) return new(self, opts) end
    function InputDialog:getInputText() return self.input end
    local Layout = {
        buttonHeight = function() return 30 end,
        selectionMenu = function(actions) return { actions }, 200 end,
        textSelection = function() return {} end,
        installWrappedLabels = noop,
    }
    local Device = {
        hasClipboard = function() return false end,
        screen = { getWidth = function() return 600 end, scaleBySize = function(_, value) return value end },
    }
    local installPopup
    local fixtures = {
        ["datastorage"] = { getDataDir = function() return addons end },
        ["logger"] = logger,
        ["ui/event"] = Event,
        ["ui/widget/buttondialog"] = { new = new, onCloseWidget = noop },
        ["ui/widget/confirmbox"] = {},
        ["ui/widget/infomessage"] = {},
        ["ui/widget/inputdialog"] = InputDialog,
        ["ui/widget/notification"] = {},
        ["ui/widget/textviewer"] = { extend = function(_, class) return class end },
        ["ui/size"] = { padding = {}, margin = {} },
        ["ui/uimanager"] = UIManager,
        ["ui/font"] = { getFace = noop },
        ["ui/widget/container/inputcontainer"] = { extend = function(_, class) return class end },
        ["apps/reader/modules/readerbookmark"] = ReaderBookmark,
        ["apps/reader/modules/readerhighlight"] = ReaderHighlight,
        ["apps/reader/readerui"] = ReaderUI,
        ["device"] = Device,
        ["gettext"] = identity,
        ["kindle_action_layout"] = Layout,
        ["kindle_book_passage"] = { close = noop, closeConfirmation = noop },
        ["kindle_dialog_ownership"] = Windows,
        ["koassistant_gettext"] = identity,
        ["koassistant_languages"] = {},
        ["koassistant_export"] = {
            fromHistory = identity,
            format = function() return "AI draft" end,
        },
        ["userpatch"] = { registerPatchPluginFunc = function(name, install)
            assert(name == "koassistant")
            installPopup = install
        end },
    }
    local env = fixture.assistant(fixtures, {}, addons)
    local ChatGPTViewer = env.require("koassistant_chatgptviewer")
    local bookmark_path = core .. "apps/reader/modules/readerbookmark.lua"
    loadMethod(bookmark_path, "ReaderBookmark", "setBookmarkNote",
        { ReaderBookmark = ReaderBookmark, UIManager = UIManager, InputDialog = InputDialog,
          Event = Event, _ = identity })
    loadMethod(core .. "apps/reader/modules/readerhighlight.lua", "ReaderHighlight", "editNote",
        { ReaderHighlight = ReaderHighlight, UIManager = UIManager })
    function ReaderBookmark:_getDialogHeader() return "Book" end
    function ReaderBookmark:removeItemByIndex(index)
        local annotations = self.ui.annotation.annotations
        table.remove(annotations, index)
    end
    function ReaderBookmark.getBookmarkType(annotation)
        return annotation.note and "note" or "highlight"
    end
    local patches = setmetatable({}, { __index = env })
    function patches.dofile(path)
        if fixture.source then path = path:gsub("/patches/kindlehf/", "/modules/kindlehf/") end
        return setfenv(assert(loadfile(path)), patches)()
    end
    patches.dofile(addons .. "/patches/25-editnote-margins.lua")
    patches.dofile(addons .. "/patches/23-koa-popup.lua")
    installPopup()
    local handler = assert(ChatGPTViewer.handleEvent)
    installPopup()
    assert(env.require("koassistant_chatgptviewer") == ChatGPTViewer and ChatGPTViewer.handleEvent == handler,
        "Creating a second instance reinstalled the selection hook")

    local function openBook()
        local annotations = {}
        local book = widget{ document = { file = "book.epub" }, annotation = { annotations = annotations } }
        ReaderUI.instance = book
        book.bookmark = new(ReaderBookmark, { ui = book })
        book.highlight = new(ReaderHighlight, {
            ui = book, view = { highlight = { note_mark = true } }, writePdfAnnotation = noop,
        })
        function book.highlight:saveBookNote()
            annotations[#annotations + 1] = { drawer = "none", text = "Passage" }
            return #annotations
        end
        UIManager:show(book)
        return book, annotations
    end

    local function openViewer(book, compact)
        local viewer = new(ChatGPTViewer, {
            selection_data = { pos0 = 1, pos1 = 2 },
            configuration = { document_path = book.document.file, features = { minimal_buttons = compact } },
            original_history = {},
            captureState = function() return { reopen = true } end,
        })
        UIManager:show(viewer)
        return viewer
    end

    local book, annotations = openBook()
    local quick_define = openViewer(book, true)
    local overlay = widget{ note_editor_owner = true }
    UIManager:show(overlay)
    quick_define:saveToNote()
    local note = UIManager:getTopmostVisibleWidget()
    assert(note.input == "AI draft" and note._kindle_dialog_owner == quick_define, "AI note lost its result owner")
    UIManager:close(quick_define)
    assertStack(book, overlay)
    assert(#annotations == 0, "temporary Quick Define note survived result close")
    UIManager:close(overlay)

    local answer = openViewer(book)
    local popup = ChatGPTViewer.buildTextSelectionPopup("Selected answer text", {
        owner = answer, ui = book, document_path = book.document.file, selection = answer.selection_data,
    })
    popup.buttons[1][1].callback()
    local selection_note = UIManager:getTopmostVisibleWidget()
    assert(selection_note.input == "Selected answer text" and selection_note._kindle_dialog_owner == answer)
    local recreated
    function UIManager:scheduleIn(_, callback) self.pending_resize = callback end
    function answer._recreate_func(state)
        assert(state.reopen)
        recreated = openViewer(book)
    end
    assert(answer:onScreenResize())
    assertStack(book)
    assert(#annotations == 0, "temporary selection note survived answer recreation")
    UIManager.pending_resize()
    recreated:saveToNote()
    local recreated_note = UIManager:getTopmostVisibleWidget()
    assert(recreated_note._kindle_dialog_owner == recreated)
    local remove = book.bookmark.removeItemByIndex
    function book.bookmark:removeItemByIndex() error("temporary annotation cleanup failed") end
    assert(not pcall(UIManager.close, UIManager, recreated))
    assertStack(book, recreated, recreated_note)
    assert(recreated_note.discard_draft and not Windows.isClosing(recreated_note))
    book.bookmark.removeItemByIndex = remove
    UIManager:close(recreated)
    assertStack(book)
    assert(#annotations == 0, "retry did not discard the temporary note")

    local translate = openViewer(book)
    translate.translate_view = true
    translate:saveToNote()
    local saved_note = UIManager:getTopmostVisibleWidget()
    assertStack(book, saved_note)
    assert(saved_note._kindle_dialog_owner == book, "translation note must belong to the book after closing translation")
    saved_note.buttons[1][3].callback()
    assertStack(book)
    assert(#annotations == 1 and annotations[1].note == "AI draft", "saved note was discarded on editor close")
    book.highlight:editNote(book.highlight:saveBookNote(), true, "Book draft")
    local book_note = UIManager:getTopmostVisibleWidget()
    assert(book_note._kindle_dialog_owner == book, "native note route lost its book owner")
    book_note.buttons[1][1].callback()
    assertStack(book)
    assert(#annotations == 1 and annotations[1].note == "AI draft", "cancel removed the wrong annotation")
    UIManager:close(book)
    assertStack()
    book, annotations = openBook()
    openViewer(book):saveToNote()
    assert(#annotations == 1, "new book did not receive its draft")
    UIManager:close(book)
    assertStack()
    assert(#annotations == 0, "closing the new book retained its draft")
    print("AI and native book-note editor ownership passed")
end

return testNotes

local session = ...
local Device = session.Device
local write = session.write
local read = session.read
local output = session.output
local book_title = session.book_title
local Browser = session.Browser
local Notebook = session.Notebook
local first_book = session.first_book
local question = session.question
local draft = session.draft
local record = session.record
local choose = session.choose
local dismiss = session.dismiss
local selectSession = session.selectSession
local exportMenu = session.exportMenu

return function(reader, viewer, reply)
    choose(reply, "Cancel")
    record("draft-reopened", draft)
    local notebook = assert(Notebook.getPath(first_book))
    assert(not Notebook.exists(first_book))
    viewer:getNotebookAction().callback()
    record("notebook-status", dismiss("Saved to notebook"))
    assert(Notebook.getPath(first_book) == notebook and read(notebook):find("End of the local answer.", 1, true))
    write(output .. "/standalone-notebook.md", read(notebook))
    Browser:closeAllDialogs()

    selectSession(reader, first_book)
    choose(exportMenu(), "Copy to Clipboard")
    record("clipboard-status", dismiss("Chat copied to clipboard"))
    local clipboard = assert(Device.input.getClipboardText())
    assert(clipboard:find(book_title, 1, true) and clipboard:find(question, 1, true))
    write(output .. "/standalone-history-clipboard.md", clipboard)
    return notebook, clipboard
end

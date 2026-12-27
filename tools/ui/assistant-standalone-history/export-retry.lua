local session = ...
local ConfirmBox = session.ConfirmBox
local top = session.top
local findButton = session.findButton
local read = session.read
local listFiles = session.listFiles
local assertStockProfile = session.assertStockProfile
local tap = session.tap
local retry_path = session.retry_path
local Browser = session.Browser
local first_book = session.first_book
local second_book = session.second_book
local id = session.id
local other_id = session.other_id
local history = session.history
local export_dir = session.export_dir
local filename = session.filename
local previous_path = session.previous_path
local record = session.record
local choose = session.choose
local dismiss = session.dismiss
local switchBook = session.switchBook
local selectSession = session.selectSession
local pickFolder = session.pickFolder

return function(reader, confirmation, clipboard, notebook)
    local rename, attempts, complete_staging = os.rename, 0, false
    os.rename = function(path, target)
        if path == retry_path .. ".koassistant-tmp" and target == retry_path then
            attempts = attempts + 1
            complete_staging = read(path) == clipboard
            return nil, "fixture export publish failure"
        end
        return rename(path, target)
    end
    local ok, err = pcall(choose, confirmation, "Choose")
    os.rename = rename
    assert(ok, err)
    assert(attempts == 1 and complete_staging and listFiles(export_dir) == filename)
    assert(read(previous_path) == "Existing standalone export\n")
    record("failed-write-attempts", attempts)
    record("failed-write-staged-content", complete_staging)
    record("failed-write-status", dismiss("Failed to save"))
    record("failed-write-files", listFiles(export_dir))
    assert(history:getChatById(first_book, id), "Failed export changed stored chat")
    Browser:closeAllDialogs()
    reader = switchBook(reader, second_book)
    assert(history:getChatById(second_book, other_id).title == "Other history"
        and not history:getChatById(second_book, id))
    record("switched-book", "Other Book")
    local _, retry_confirmation = pickFolder(reader)
    choose(retry_confirmation, "Choose")
    record("retry-status", dismiss("Saved to:"))
    assert(read(retry_path) == clipboard and read(previous_path) == "Existing standalone export\n")
    record("retry-files", listFiles(export_dir))

    selectSession(reader, first_book)
    choose(Browser.current_options_dialog, "Delete Chat")
    local confirm = assert(top())
    assert(getmetatable(confirm) == ConfirmBox and confirm.ok_text == "Delete")
    tap(findButton({ buttontable = confirm.movable[1][1][3] }, "Delete"))
    record("delete-status", dismiss("Chat deleted"))
    Browser:closeAllDialogs()
    reader = switchBook(reader, first_book)
    assert(not history:getChatById(first_book, id) and not history:getChatIndex()[first_book])
    assert(history:getChatById(second_book, other_id).title == "Other history"
        and read(retry_path) == clipboard and read(notebook):find("End of the local answer.", 1, true))
    record("deleted-session-reload", "missing")
    record("other-session-reload", history:getChatById(second_book, other_id).title)
    assertStockProfile()
    print("STANDALONE_HISTORY_EXPORT_OK")
end

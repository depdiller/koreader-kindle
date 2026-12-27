-- Run from the repository root with luajit tools/test-vocab-save-contract.lua.
local existing = { id = "old", word = "word", note = "old definition" }
local attempts, inserts, updates, closes, callbacks, notices = 0, 0, 0, 0, 0, 0
local fail_close, fail_write, comparison
local dialog = {}
package.loaded["ui/uimanager"] = {
    close = function(_, target)
        assert(target == dialog)
        closes = closes + 1
        if fail_close then error("close failed", 0) end
    end,
    show = function(_, notification)
        if notification.text == "Definition saved to Vocabulary." then notices = notices + 1 end
    end,
}
package.loaded["ui/widget/notification"] = { new = function(_, spec) return spec end }
package.loaded.gettext = function(text) return text end
package.loaded.logger = { warn = function() end }
for _, name in ipairs({
    "ui/widget/buttondialog", "ui/widget/textviewer", "ffi/util", "kindle_action_layout", "kindle_dialog_ownership",
}) do
    package.loaded[name] = {}
end
local active = true
package.loaded.kindle_dialog_ownership.isActive = function(view) return view == dialog and active end
package.loaded.vocab_notes = {
    getCards = function() return { existing } end,
    saveDefinition = function(entry, expected)
        attempts = attempts + 1
        assert(entry.word == existing.word and entry.note == "new definition")
        if fail_write then return nil, "busy" end
        if expected then
            assert(expected == existing and entry.id == existing.id)
            updates = updates + 1
        else
            assert(entry.id == nil)
            inserts = inserts + 1
        end
        return true, "saved"
    end,
}
package.loaded.vocab_compare = function(_, _, _, actions)
    comparison = actions
    return true
end
local root = arg[1] or "addons"
package.loaded.datastorage = { getDataDir = function() return root end }
local patch = assert(loadfile(root .. "/patches/20-vocab-selection.lua"))
-- In a source checkout module files have not yet been installed under patches/.
setfenv(patch, setmetatable({
    dofile = function(path)
        if not arg[1] then path = path:gsub("^addons/patches/kindlehf/", "addons/modules/kindlehf/") end
        return dofile(path)
    end,
}, { __index = _G }))()

local function openComparison()
    comparison = nil
    package.loaded.vocab_selection(existing.word, "new definition", nil, nil, {
        entry = { source = "book" },
        on_saved = function()
            assert(not fail_close)
            callbacks = callbacks + 1
        end,
    })
    return assert(comparison).save
end

local save = openComparison()
fail_close = true
local ok, err = pcall(save, nil, dialog)
assert(not ok and err == "close failed")
assert(inserts == 1 and closes == 1 and callbacks == 0 and notices == 0)
fail_close = false
save(nil, dialog)
save(nil, dialog)
save(existing, dialog)
assert(attempts == 1 and inserts == 1 and updates == 0)
assert(closes == 2 and callbacks == 1 and notices == 1)

-- A failed write is retryable. A new comparison can intentionally add the same definition.
save = openComparison()
fail_write = true
save(nil, dialog)
assert(attempts == 2 and inserts == 1 and closes == 2 and callbacks == 1)
fail_write = false
save(nil, dialog)
assert(attempts == 3 and inserts == 2 and closes == 3 and callbacks == 2 and notices == 2)

save = openComparison()
save(existing, dialog)
assert(attempts == 4 and updates == 1 and closes == 4 and callbacks == 3 and notices == 3)
save = openComparison()
active = false
save(existing, dialog)
save(nil, dialog)
active = true
package.loaded.vocab_compare = nil
package.loaded.vocab_selection(existing.word, "new definition", nil, nil, { entry = { source = "book" } })
assert(attempts == 4 and callbacks == 3 and closes == 4, "Hidden or unavailable comparison wrote a card")
print("Vocabulary save contract passed")

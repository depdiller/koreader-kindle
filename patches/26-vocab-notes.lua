local logger = require("logger")
logger.info("Applying vocab notes patch")

local DataStorage = require("datastorage")
local SQ3 = require("lua-ljsqlite3/init")
local UIManager = require("ui/uimanager")
local Notification = require("ui/widget/notification")
local Device = require("device")
local Screen = Device.screen
local Font = require("ui/font")
local Size = require("ui/size")
local TextBoxWidget = require("ui/widget/textboxwidget")
local VerticalSpan = require("ui/widget/verticalspan")
local userpatch = require("userpatch")
local _ = require("gettext")

local db_location = DataStorage:getSettingsDir() .. "/vocabulary_builder.sqlite3"

-- DB migration: add note column (idempotent, only if DB already exists)
local lfs = require("libs/libkoreader-lfs")
if lfs.attributes(db_location, "mode") == "file" then
    local ok, conn = pcall(SQ3.open, db_location)
    if ok then
        pcall(conn.exec, conn, "ALTER TABLE vocabulary ADD note TEXT;")
        pcall(conn.close, conn)
    end
end

-- Helper: get the DB module (handles different require cache keys)
local function getDB()
    return package.loaded["db"] or require("plugins/vocabbuilder.koplugin/db")
end

-- Standalone updateNote (works on any DB instance)
local function updateNote(word, note)
    local ok, c = pcall(SQ3.open, db_location)
    if not ok then return end
    local ok2, stmt = pcall(c.prepare, c, "UPDATE vocabulary SET note = ? WHERE word = ?;")
    if ok2 and stmt then
        pcall(function()
            stmt:bind(note, word)
            stmt:step()
            stmt:clearbind():reset()
        end)
        pcall(stmt.close, stmt)
    end
    pcall(c.close, c)
end

-- Standalone hasWord that includes note field
local function hasWordWithNote(word)
    local ok, c = pcall(SQ3.open, db_location)
    if not ok then return nil end
    local sql = [[SELECT title.name as book_title, create_time, due_time, prev_context, next_context, highlight, note
          FROM vocabulary INNER JOIN title ON title_id = title.id WHERE word = ?]]
    local ok2, stmt = pcall(c.prepare, c, sql)
    if not ok2 or not stmt then pcall(c.close, c); return nil end
    local result
    pcall(function()
        stmt:bind(word)
        result = stmt:step()
    end)
    pcall(stmt.close, stmt)
    pcall(c.close, c)
    if result then
        return {
            book_title = result[1],
            create_time = tonumber(result[2]),
            due_time = tonumber(result[3]),
            prev_context = result[4],
            next_context = result[5],
            highlight = result[6],
            note = result[7],
        }
    end
    return nil
end

-- Standalone insertOrUpdate with note support
local function insertOrUpdateWithNote(entry)
    local ok, c = pcall(SQ3.open, db_location)
    if not ok then return end
    pcall(function()
        local stmt1 = c:prepare("INSERT OR IGNORE INTO title (name) VALUES (?);")
        stmt1:bind(entry.book_title)
        stmt1:step()
        stmt1:clearbind():reset()
        stmt1:close()

        local stmt2 = c:prepare([[INSERT INTO vocabulary (word, title_id, create_time, due_time, review_time, prev_context, next_context, highlight, note)
                        VALUES (?, (SELECT id FROM title WHERE name = ?), ?, ?, ?, ?, ?, ?, ?)
                        ON CONFLICT(word) DO UPDATE SET title_id = excluded.title_id,
                        create_time = excluded.create_time,
                        review_count = MAX(review_count-1, 0),
                        streak_count = 0,
                        due_time = ?,
                        prev_context = ifnull(excluded.prev_context, prev_context),
                        next_context = ifnull(excluded.next_context, next_context),
                        highlight = ifnull(excluded.highlight, highlight),
                        note = ifnull(excluded.note, note);]])
        stmt2:bind(entry.word, entry.book_title, entry.time, entry.time+300, entry.time,
                  entry.prev_context, entry.next_context, entry.highlight, entry.note, entry.time+300)
        stmt2:step()
        stmt2:clearbind():reset()
        stmt2:close()
    end)
    pcall(c.close, c)
end

-- Export functions for use by other patches
local VocabNotes = {
    updateNote = updateNote,
    hasWord = hasWordWithNote,
    insertOrUpdate = insertOrUpdateWithNote,
}
package.loaded["vocab_notes"] = VocabNotes

-- Monkey-patch DB module after vocabbuilder plugin loads (to get the correct instance)
userpatch.registerPatchPluginFunc("vocabbuilder", function()
    local DB = package.loaded["db"]
    if not DB then
        logger.warn("Vocab notes: could not find DB module in package.loaded")
        return
    end

    DB.updateNote = function(self, word, note)
        updateNote(word, note)
    end

    local orig_hasWord = DB.hasWord
    DB.hasWord = function(self, word)
        return hasWordWithNote(word)
    end

    local orig_insertOrUpdate = DB.insertOrUpdate
    DB.insertOrUpdate = function(self, entry)
        if entry.note then
            insertOrUpdateWithNote(entry)
        else
            orig_insertOrUpdate(self, entry)
        end
    end

    local orig_select_items = DB._select_items
    DB._select_items = function(self, items, start_idx, reload_time, search_text)
        orig_select_items(self, items, start_idx, reload_time, search_text)
        local ok, c = pcall(SQ3.open, db_location)
        if not ok then return end
        local ok2, stmt = pcall(c.prepare, c, "SELECT note FROM vocabulary WHERE word = ?;")
        if not ok2 or not stmt then pcall(c.close, c); return end
        for i = start_idx, start_idx + 31 do
            local item = items[i]
            if item and item.word and not item.note then
                pcall(function()
                    stmt:bind(item.word)
                    local result = stmt:step()
                    if result then
                        item.note = result[1]
                    end
                    stmt:clearbind():reset()
                end)
            end
        end
        pcall(stmt.close, stmt)
        pcall(c.close, c)
    end

    logger.info("Vocab notes: DB patches applied to vocabbuilder instance")
end)

-- UI patch: inject note display into WordInfoDialog via UIManager:show hook.
-- WordInfoDialog is local to main.lua, so we detect it by its unique field signature.
local orig_uimanager_show = UIManager.show
function UIManager:show(widget, ...)
    if widget and widget.dates and widget.remove_callback
            and widget.vocabbuilder and widget.vocabbuilder.item then
        local item = widget.vocabbuilder.item
        if item.note and item.note ~= "" then
            pcall(function()
                local inner_vgroup = widget[1][1][1][1][1][1]
                local width = inner_vgroup[1]:getSize().w
                local note_widget = TextBoxWidget:new{
                    text = item.note,
                    width = width,
                    face = Font:getFace("cfont", 16),
                    alignment = "left",
                }
                local n = #inner_vgroup
                table.insert(inner_vgroup, n, VerticalSpan:new{width = Size.padding.default})
                table.insert(inner_vgroup, n+1, note_widget)
            end)
        end
    end
    return orig_uimanager_show(self, widget, ...)
end

logger.info("Vocab notes patch applied successfully")

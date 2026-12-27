-- Run from the repository root with luajit tools/test-kh1-assistant.lua.
package.path = "addons/plugins/koassistant.koplugin/?.lua;" .. package.path

local function testRequest()
    local Request = require("koassistant_request")
    local action = { id = "quick_define" }
    local selection = {}
    local base = { features = { compact_view = true, selection_data = selection, is_full_page_translate = true } }
    local shown = { features = { compact_view = true, dictionary_context = "first" } }
    Request.remember(shown, action, {}, {}, base)
    local same, selected = Request.rerun(shown)
    assert(selected == action and same.features.compact_view)
    assert(same.features._original_context == "first" and same.features._original_context_mode == "sentence")
    local other = Request.rerun(shown, { id = "explain" })
    assert(not other.features.compact_view and not other.features.is_full_page_translate)
    Request.setRequestNearby(other.features, "new", false)
    assert(other.features.dictionary_context_mode == "none" and other.features.dictionary_context == "")
    assert(shown.features._original_context == "first" and not base.features._original_context)
    local translation = Request.translation(base)
    assert(not translation.features.selection_data and translation.features._no_context_available)
    assert(base.features.selection_data == selection and base.features.compact_view)
    local function trim(text) return text:match("^%s*(.-)%s*$") end
    assert(not Request.hasNearbyText("a.b", " >>>a.b<<< ", trim))
    assert(Request.hasNearbyText("a.b", " >>>a.b<<< c", trim))
end

local function testSources()
    local Sources = require("koassistant_book_sources")
    local prefix = ("a"):rep(16383)
    local content = prefix .. "я"
    local ranges = Sources.ranges(content, {{ kind = "book", text = content }, { kind = "page", text = "absent" }})
    assert(#ranges == 1 and ranges[1].first == 1 and ranges[1].last == #content)
    ranges[2] = { kind = "page", first = 0, last = 1 }
    local message = { role = "user", content = content, book_sources = ranges }
    local messages = { message, message, { role = "assistant", content = "x",
        book_sources = {{ kind = "reply", first = 1, last = 1 }} } }
    local kinds = Sources.kinds(messages, "user")
    assert(kinds.book and not kinds.page and not kinds.reply)
    local preview = Sources.preview(messages, "user")
    assert(#preview == 1 and preview[1].text == prefix and preview[1].truncated)
end

local function testOwnership()
    local newAnswer = require("koassistant_answer")
    local history = {}
    local previous = { _message_history = history }
    local active, retried, failure, closed
    local windows = {
        active = function() return active end,
        shown = function() return false end,
        dismiss = function(window) closed = window end,
        failed = function(window, info) assert(window == active) failure = info end,
        partial = function(text, info) assert(text == "part") failure = info end,
    }
    local function retry(window) retried = window end
    local answer = newAnswer(previous, history, nil, nil, windows, retry)
    answer.start()
    assert(history._regenerating)
    active = { _message_history = history }
    local viewer, stale = answer.finish()
    assert(viewer == active and not stale and not history._regenerating)
    answer.failure(viewer, "timeout", "part", true)
    assert(not closed and failure.stopped and failure.partial == "part")
    failure.retry(viewer)
    assert(retried == active)
    answer.replace(viewer)
    assert(closed == viewer)
    active = { _message_history = {} }
    assert(select(2, answer.finish()))
    local first = newAnswer(nil, nil, function() return true end, {}, windows, retry)
    assert(select(2, first.finish()))
    first = newAnswer(nil, nil, function() return false end, nil, windows, retry)
    assert(select(2, first.finish()))
    first = newAnswer(nil, nil, function() return true end, nil, windows, retry)
    first.failure(nil, "network", "part")
    failure.retry(viewer)
    assert(retried == nil)
end

local function testStream()
    local Response = require("koassistant_stream_response")
    local stream = Response.new()
    assert(stream.parse("<th") == nil)
    local answer, reasoning = stream.parse("ink>trace</th")
    assert(answer == nil and reasoning == "trace")
    assert(stream.parse("ink> reply") == "reply")
    assert(stream.parse("<think>literal") == "<think>literal")
    local fragment = Response.new()
    assert(fragment.parse("<t") == nil)
    local text, has_answer = fragment.flush({}, {}, false)
    assert(text == "<t" and has_answer)
    assert(Response.providerError({ error = { code = 429 } }) == "429")
    assert(Response.partial("error", false, false) == nil)
    assert(Response.partial("text", true, false) == "text")
    assert(Response.partial("", true, true) == nil)
    local scheduled, attempts = nil, 0
    local process = {
        terminateSubProcess = function(pid) assert(pid == 7) attempts = attempts + 1 end,
        isSubProcessDone = function() return attempts == 2 end,
    }
    local scheduler = { scheduleIn = function(_, delay, cb) assert(delay == 0.1) scheduled = cb end }
    require("koassistant_child")(process, scheduler, 7, true)
    assert(scheduled and attempts == 1)
    local retry = scheduled
    scheduled = nil
    retry()
    assert(not scheduled and attempts == 2)
end

local function testRestore(failure)
    local restore = require("koassistant_restore_chats")
    local original = { a = "old" }
    local index = original
    local settings = {
        file = "settings",
        readSetting = function() return index end,
        saveSetting = function(_, key, saved) assert(key == "koassistant_chat_index") index = saved end,
    }
    local resets, writes, staged = 0, {}, {}
    local files = {
        exists = function(path) return path ~= "missing" end,
        suffix = function() return ".tmp" end,
        stage = function(path, suffix)
            assert(not staged[path] and suffix == ".tmp" and #writes == 0)
            if failure == "stage" and path == "b" then error("stage") end
            staged[path] = true
            return path
        end,
        finish = function(snapshot, discard)
            assert(#snapshot == (failure == "stage" and 2 or 5))
            assert(discard == (failure ~= "write"))
            if not discard then return "recovery error" end
        end,
    }
    local manager = {
        chatRestorePaths = function(_, path)
            return { path, "shared" }, function() resets = resets + 1 end
        end,
        restoreChats = function(_, path, chats, merge)
            assert(merge and staged["settings.old"] and chats[path])
            writes[#writes + 1] = path
            index[path] = "new"
            if failure == "write" and path == "b" then return false, "write" end
            return true
        end,
    }
    local all = { b = { chats = { b = true } }, a = { chats = { a = true } }, missing = { chats = {} } }
    local ok, err, missing, recovery = restore(manager, all, true, settings, files)
    assert(ok == (failure == nil) and #missing == 1 and missing[1] == "missing")
    if failure then assert(err:find(failure, 1, true)) end
    assert(table.concat(writes) == (failure == "stage" and "" or "ab"))
    if failure == "write" then
        assert(resets == 2 and index ~= original and index.a == "old" and not index.b)
        assert(recovery == "recovery error")
    else
        assert(resets == 0 and index == original and not recovery)
        assert(index.a == (failure and "old" or "new"))
    end
end

local function testHistory()
    local History = require("koassistant_history_rules")
    local answer, prompt = History.lastAnswer({
        { role = "user", content = "query" },
        { role = "user", content = "passage", is_context = true },
        { role = "assistant", content = "answer" },
        { role = "assistant", content = "" },
    })
    assert(answer == "answer" and prompt == "query")
    local found, id = History.findPin(answer, {{ id = 4, result = "answer\n" }})
    assert(found and id == 4 and not History.findPin("answer!", {{ result = "answer" }}))
    local tags = History.availableTags({"a"}, {"a", "b", "c", "d", "e", "f", "g"})
    assert(table.concat(tags) == "bcdef" and History.normalizeTag("  # sample ") == "sample")

    local function copy(t)
        local result = {}
        for k, v in pairs(t) do result[k] = v end
        return result
    end
    local function equal(a, b) return a.id == b.id and a.text == b.text end
    local stored, old = { a = { id = "a", text = "new" } }, {{ id = "a", text = "old" }}
    local merged = History.importLegacy(stored, old, copy, equal)
    local retry = History.importLegacy(merged, old, copy, equal)
    assert(not stored.a_v1_1 and old[1].id == "a")
    assert(retry.a == stored.a and retry.a_v1_1.text == "old" and not retry.a_v1_2)
end

testRequest()
testHistory()
testSources()
testOwnership()
testStream()
testRestore("stage")
testRestore("write")
testRestore()
print("KOAssistant request, history, source, answer, stream and restore contracts passed")

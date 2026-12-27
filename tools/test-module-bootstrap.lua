local install, scratch = arg[1], arg[2]
assert(install and scratch, "Usage: luajit tools/test-module-bootstrap.lua KOREADER_DIR FIXTURE_DIR")

local data = scratch
local root = data .. "/patches"
local files = {"299-neighbor.lua", "27-vocab-anki.lua", "kindlehf"}
local function load(name, value)
    package.preload[name] = function() return value end
end
local function noop() end
local warnings, notices, checked = {}, {}, false
local expect_ready = false
load("libs/libkoreader-lfs", {
    currentdir = function() return install end,
    attributes = function(path)
        if path == root or path == root .. "/kindlehf" then return "directory" end
        for _, name in ipairs(files) do
            if path == root .. "/" .. name then return "file" end
        end
    end,
    dir = function(path)
        assert(path == root)
        local index = 0
        return function()
            index = index + 1
            return files[index]
        end
    end,
})
load("logger", {info = noop, dbg = noop, warn = function(_, problem) table.insert(warnings, problem) end})
load("datastorage", {
    getDataDir = function() return data end,
    getSettingsDir = function() return data end,
})
load("device", {screen = {scaleBySize = function(_, value) return value end}})
load("util", {UTF8_CHAR_PATTERN = '[%z\1-\127\194-\253][\128-\191]*'})
load("ui/size", {line = {medium = 1}})
load("ui/widget/button", {extend = function(_, class) return class end})
load("ui/font", {getFace = function() return {} end})
load("ui/widget/textviewer", {extend = function(parent, class) return setmetatable(class, {__index = parent}) end})
local ui = {show = function(_, msg) table.insert(notices, msg.text) end}
local native_show = ui.show
load("ui/uimanager", ui)
load("ui/widget/infomessage", {new = function(_, msg) return msg end})
local loader = {createPluginInstance = function(_, plugin) return true, plugin end}
local original = loader.createPluginInstance
load("pluginloader", loader)

local real_require = require
function require(name)
    if name == "android" or package.preload[name] or package.loaded[name] then return real_require(name) end
    return {}
end
local native_dofile = dofile
function dofile(path)
    if path == root .. "/27-vocab-anki.lua" then
        return native_dofile(install .. "/patches/27-vocab-anki.lua")
    elseif path == root .. "/299-neighbor.lua" then
        if expect_ready then
            assert(loader.createPluginInstance ~= original and type(package.loaded.vocab_card) == "function")
            assert(package.loaded.vocab_compare == package.loaded.vocab_card, "Comparison must use the card viewer")
            assert(ui.show == native_show, "Vocabulary installed a window hook before plugin creation")
        else
            assert(loader.createPluginInstance == original and package.loaded.vocab_card == nil
                and package.loaded.vocab_compare == nil and ui.show == native_show)
        end
        checked = true
        return
    end
    return native_dofile(path)
end

local function verify(userpatch, problem)
    assert(#warnings == 1 and warnings[1]:find(problem, 1, true))
    assert(#notices == 1 and notices[1]:find("27-vocab-anki.lua", 1, true))
    assert(userpatch.execution_status["27-vocab-anki.lua"] == false)
    assert(userpatch.execution_status["299-neighbor.lua"] == true and checked)
    assert(userpatch.execution_status.kindlehf == nil)
end

load("sort", native_dofile(install .. "/frontend/sort.lua"))
local userpatch = native_dofile(install .. "/frontend/userpatch.lua")
load("userpatch", userpatch)
local function applyAndVerify(problem)
    warnings, notices, checked = {}, {}, false
    userpatch.applyPatches(userpatch.late)
    verify(userpatch, problem)
end

local function stage(name, contents, folder)
    local path = "/kindlehf/" .. (folder or "vocabulary") .. "/" .. name
    if not contents then
        local shipped = assert(io.open(install .. "/patches" .. path, "rb"))
        contents = shipped:read("*a")
        shipped:close()
    end
    local output = assert(io.open(root .. path, "wb"))
    output:write(contents)
    output:close()
end

local function verifyDependency(name, folder)
    applyAndVerify(name)
    local message = "injected load failure " .. name
    stage(name, 'error("' .. message .. '")', folder)
    applyAndVerify(message)
    stage(name, nil, folder)
end

applyAndVerify("sqlite.lua")
stage("sqlite.lua")
applyAndVerify("queries.lua")
stage("queries.lua", 'error("injected nested query load error")\n')
applyAndVerify("injected nested query load error")
stage("queries.lua")
applyAndVerify("writes.lua")
stage("writes.lua", 'error("injected nested write load error")\n')
applyAndVerify("injected nested write load error")
stage("writes.lua")
applyAndVerify("review.lua")
stage("review.lua", 'error("injected nested review load error")\n')
applyAndVerify("injected nested review load error")
stage("review.lua")
applyAndVerify("viewer.lua")
stage("viewer.lua", 'error("injected nested viewer load error")\n')
applyAndVerify("injected nested viewer load error")
stage("viewer.lua")
for _, name in ipairs({
    "viewer-layout.lua", "definition.lua", "comparison-scroll.lua",
    "comparison.lua", "card-quote.lua", "card-header.lua",
}) do
    verifyDependency(name)
end
applyAndVerify("words-row.lua")
stage("words-row.lua", 'error("injected nested Words row load error")\n')
applyAndVerify("injected nested Words row load error")
print("Packaged Vocabulary rejects a missing or failing module before activating hooks")
stage("words-row.lua")
for _, name in ipairs({ "presentation.lua", "words.lua" }) do
    applyAndVerify(name)
    stage(name)
end
verifyDependency("action-strip.lua", "ui")
for _, name in ipairs({
    "card-dialog.lua", "card-frame.lua", "card-session.lua", "review-panel.lua",
    "words-panel.lua", "window.lua", "panel.lua", "menu.lua", "session.lua",
    "words-commands.lua", "words-list.lua", "words-pager.lua", "window-events.lua",
}) do
    verifyDependency(name)
end
native_dofile(install .. "/patches/2-quote-style.lua")
warnings, notices, checked, expect_ready = {}, {}, false, true
userpatch.applyPatches(userpatch.late)
assert(checked and #warnings == 0 and #notices == 0, table.concat(warnings, "\n"))
assert(userpatch.execution_status["27-vocab-anki.lua"] and userpatch.execution_status["299-neighbor.lua"])
local _, other = loader:createPluginInstance{ name = "other" }
assert(other.name == "other" and ui.show == native_show)
local _, vocabulary = loader:createPluginInstance{ name = "vocabbuilder" }
local prepare = vocabulary.prepareVocabularyWidget
assert(type(prepare) == "function" and ui.show == native_show)
loader:createPluginInstance(vocabulary)
assert(vocabulary.prepareVocabularyWidget == prepare and ui.show == native_show,
    "Recreating Vocabulary replaced a window hook")
assert(not other.prepareVocabularyWidget)
local _, fresh = loader:createPluginInstance{ name = "vocabbuilder" }
assert(type(fresh.prepareVocabularyWidget) == "function" and ui.show == native_show)
print("Packaged Vocabulary installs its own hook once per class without replacing UIManager.show")

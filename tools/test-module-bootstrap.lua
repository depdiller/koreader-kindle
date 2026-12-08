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
load("ui/font", {getFace = function() return {} end})
load("ui/widget/textviewer", {extend = function(_, class) return class end})
load("ui/uimanager", {show = function(_, msg) table.insert(notices, msg.text) end})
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
        assert(loader.createPluginInstance == original and package.loaded.vocab_card == nil)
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

local function stage(name, contents)
    if not contents then
        local shipped = assert(io.open(install .. "/patches/kindlehf/vocabulary/" .. name, "rb"))
        contents = shipped:read("*a")
        shipped:close()
    end
    local output = assert(io.open(root .. "/kindlehf/vocabulary/" .. name, "wb"))
    output:write(contents)
    output:close()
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
applyAndVerify("words-row.lua")
stage("words-row.lua", 'error("injected nested Words row load error")\n')
applyAndVerify("injected nested Words row load error")
print("Packaged Vocabulary rejects a missing or failing module before activating hooks")

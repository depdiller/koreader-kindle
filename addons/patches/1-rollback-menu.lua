-- Match frontend/device.lua's Kindle probe without initialising Device before reader.lua.
if os.getenv("KOREADER_PROJECT_LOCKED") ~= "1" then return end
local home = "/mnt/us/koreader"
local lfs = require("libs/libkoreader-lfs")
if not lfs.attributes("/proc/usid") or lfs.currentdir() ~= home
        or require("datastorage"):getFullDataDir() ~= home then return end

-- Never run a linked or unrecorded installer. The helper also checks the kit
-- against this installation's v1 record before it publishes anything.
local status = os.execute([[
    script=kindlehf-rollback/install.sh
    [ ! -L /mnt/us ] && [ ! -L /mnt/us/koreader ] && [ ! -L kindlehf-rollback ] &&
        [ ! -L "$script" ] && [ -f "$script" ] || exit 1
    sum=$(sha256sum "$script") || exit 1
    for record in ../.koreader-project-installed-v1 ../KOReader-INSTALL.state; do
        if [ ! -L "$record" ] && [ -f "$record" ] &&
                grep -Fxq "${sum%% *}  koreader/$script" "$record"; then
            exec /bin/sh "$script" "${sum%% *}"
        fi
    done
    exit 1
]])
if status ~= 0 then
    require("logger").warn("KindleHF: rollback menu installation deferred")
end

local logger = require("logger")

local function parseVersion(versionString)
    -- Parse semantic version like "0.1.0-beta" or "1.0.0"
    if type(versionString) ~= "string" then
        logger.err("parseVersion: expected string, got " .. type(versionString))
        return nil
    end
    local major, minor, patch, prerelease = versionString:match("^(%d+)%.(%d+)%.(%d+)%-?(.*)$")
    if not major then
        return nil
    end

    return {
        major = tonumber(major),
        minor = tonumber(minor),
        patch = tonumber(patch),
        prerelease = prerelease ~= "" and prerelease or nil,
        original = versionString
    }
end

local function compareVersions(v1, v2)
    -- Returns: -1 if v1 < v2, 0 if v1 == v2, 1 if v1 > v2
    local ver1 = parseVersion(v1)
    local ver2 = parseVersion(v2)

    if not ver1 or not ver2 then
        return 0
    end

    -- Compare major.minor.patch
    if ver1.major ~= ver2.major then
        return ver1.major < ver2.major and -1 or 1
    end
    if ver1.minor ~= ver2.minor then
        return ver1.minor < ver2.minor and -1 or 1
    end
    if ver1.patch ~= ver2.patch then
        return ver1.patch < ver2.patch and -1 or 1
    end

    -- Handle prerelease versions
    -- No prerelease > prerelease (1.0.0 > 1.0.0-beta)
    if not ver1.prerelease and ver2.prerelease then
        return 1
    elseif ver1.prerelease and not ver2.prerelease then
        return -1
    elseif ver1.prerelease and ver2.prerelease then
        -- Compare prerelease strings (beta < rc < release)
        local prereleaseOrder = {
            alpha = 1,
            beta = 2,
            rc = 3,
            release = 4
        }

        local pre1Type = ver1.prerelease:match("^(%a+)")
        local pre2Type = ver2.prerelease:match("^(%a+)")

        local order1 = prereleaseOrder[pre1Type] or 0
        local order2 = prereleaseOrder[pre2Type] or 0

        if order1 ~= order2 then
            return order1 < order2 and -1 or 1
        end

        -- If same type, compare full strings
        return ver1.prerelease < ver2.prerelease and -1 or (ver1.prerelease > ver2.prerelease and 1 or 0)
    end

    return 0
end

-- Helper to extract version string from tag (handles v0.4.1, v.0.4.1, 0.4.1)
local function extractVersion(tag)
    if not tag then return nil end
    if type(tag) ~= "string" then
        logger.warn("extractVersion: expected string tag, got " .. type(tag))
        return nil
    end
    -- Remove common prefixes: "v", "v.", "V", "V."
    local version = tag:gsub("^[vV]%.?", "")
    return version
end

local function latest(releases, include_prereleases)
    local best, version
    for _, release in ipairs(releases) do
        if type(release) == "table" and not release.draft and (include_prereleases or not release.prerelease) then
            local tag = extractVersion(release.tag_name)
            if tag and parseVersion(tag) and (not best or compareVersions(tag, version) > 0) then
                best, version = release, tag
            end
        end
    end
    return best, version
end

local function info(current_version, latest_version, latest_release)
    -- Extract zip asset URL for auto-update
    local zip_url = nil
    if type(latest_release.assets) == "table" then
        for _idx, asset in ipairs(latest_release.assets) do
            if type(asset) == "table" and type(asset.name) == "string" and asset.name:match("%.zip$")
                and type(asset.browser_download_url) == "string" then
                zip_url = asset.browser_download_url
                break
            end
        end
    end

    -- New version available
    return {
        current_version = current_version,
        latest_version = latest_version,
        release_notes = latest_release.body or "No release notes available.",
        download_url = latest_release.html_url,
        is_prerelease = latest_release.prerelease or false,
        zip_url = zip_url,
    }
end

return { latest = latest, compare = compareVersions, info = info }

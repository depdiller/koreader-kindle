local ModelLists = require("koassistant_model_lists")

-- Helper: Mask API key for display (e.g., "sk-...abc123")
local function maskApiKey(key)
  if not key or key == "" then return "" end
  local len = #key
  if len <= 8 then
    return string.rep("*", len)
  end
  -- Show first 3 and last 4 characters
  return key:sub(1, 3) .. "..." .. key:sub(-4)
end

-- Helper: Check if a key value looks like a placeholder (not a real key)
local function isPlaceholderKey(key)
  if not key or key == "" then return true end
  -- Detect common placeholder patterns from apikeys.lua.sample
  local upper = key:upper()
  if upper:find("YOUR_") or upper:find("_HERE") or upper:find("API_KEY") then
    return true
  end
  -- Real API keys are typically at least 20 characters
  if #key < 20 then
    return true
  end
  return false
end

-- Helper: Check if apikeys.lua has a real (non-placeholder) key for provider
local function hasFileApiKey(provider)
  local success, apikeys = pcall(function() return require("apikeys") end)
  if not success or not apikeys or not apikeys[provider] then
    return false
  end
  return not isPlaceholderKey(apikeys[provider])
end

-- Helper: Check if user has any API keys configured (GUI or file), excluding a specific provider
local function hasAnyApiKeys(gui_keys, exclude_provider)
  -- Check GUI keys
  for provider, key in pairs(gui_keys or {}) do
    if provider ~= exclude_provider and key and key ~= "" then
      return true
    end
  end
  -- Check apikeys.lua file
  local builtin_providers = ModelLists.getAllProviders()
  for _idx, provider in ipairs(builtin_providers) do
    if provider ~= exclude_provider and hasFileApiKey(provider) then
      return true
    end
  end
  return false
end

return {
  maskApiKey = maskApiKey,
  hasFileApiKey = hasFileApiKey,
  hasAnyApiKeys = hasAnyApiKeys,
}

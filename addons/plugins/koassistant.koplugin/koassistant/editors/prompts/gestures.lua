local Gestures = {}

-- Check if an action is registered as a gesture
function Gestures:isGestureEnabled(prompt)
    if not self:isGestureCompatibleContext(prompt.context) then
        return false
    end
    local features = self.plugin.settings:readSetting("features") or {}
    local gesture_actions = features.gesture_actions or {}
    local key = prompt.context .. ":" .. prompt.id
    return gesture_actions[key] == true
end

-- Toggle gesture registration for an action
function Gestures:setGestureEnabled(prompt, enabled)
    if not self:isGestureCompatibleContext(prompt.context) then
        return
    end
    local features = self.plugin.settings:readSetting("features") or {}
    local gesture_actions = features.gesture_actions or {}
    local key = prompt.context .. ":" .. prompt.id
    if enabled then
        gesture_actions[key] = true
    else
        gesture_actions[key] = nil
    end
    features.gesture_actions = gesture_actions
    self.plugin.settings:saveSetting("features", features)
    self.plugin.settings:flush()
end

return Gestures

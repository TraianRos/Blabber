-- Blabber: chat channels and the rules for when each one can be used.
--
-- "Nearby" channels (say, yell, emote) are refused by the game while you are
-- dead or a ghost, and outside instances addons may only use them while a key
-- press or click is being handled. Group and guild channels have neither limit.
local _, ns = ...
local Call = ns.Call

ns.CHANNELS = {
    { key = "SAY", label = "Say", nearby = true },
    { key = "YELL", label = "Yell", nearby = true },
    { key = "EMOTE", label = "Emote (Name ...)", nearby = true },
    { key = "GROUP", label = "Group (whichever you are in)", group = true },
    { key = "PARTY", label = "Party", group = true },
    { key = "RAID", label = "Raid", group = true },
    { key = "INSTANCE_CHAT", label = "Instance group", group = true },
    { key = "GUILD", label = "Guild" },
    { key = "SELF", label = "Only me (not sent)" },
}
ns.CHANNEL_BY_KEY = {}
for _, channel in ipairs(ns.CHANNELS) do ns.CHANNEL_BY_KEY[channel.key] = channel end

local HOME, INSTANCE = LE_PARTY_CATEGORY_HOME or 1, LE_PARTY_CATEGORY_INSTANCE or 2

-- Reason why this event can never be announced in this channel, or nil.
function ns.ChannelProblem(def, key)
    local channel = ns.CHANNEL_BY_KEY[key]
    if def.dead and channel.nearby then return "impossible while dead" end
    if def.ungrouped and channel.group then return "you have no group then" end
    return nil
end

-- True when nothing the player does can carry a line for this event, so that
-- outside instances it depends on an unrelated key press or click.
function ns.NeedsKeyPress(def, key)
    if not ns.CHANNEL_BY_KEY[key].nearby or def.instance then return false end
    if ns.IsRefused(def.key) then return true end -- the game proved us wrong
    return (def.events or def.unitEvents) ~= nil and not def.press
end

-- The chat type to use at this moment, or nil and the reason why there is none.
function ns.ResolveChannel(key)
    local channel = ns.CHANNEL_BY_KEY[key]
    if channel.nearby then
        if Call(UnitIsDeadOrGhost, "player") then return nil, "you are dead" end
        return key
    elseif key == "GROUP" then
        if Call(IsInGroup, INSTANCE) then return "INSTANCE_CHAT" end
        if Call(IsInRaid, HOME) then return "RAID" end
        if Call(IsInGroup, HOME) then return "PARTY" end
        return nil, "you are not in a group"
    elseif key == "PARTY" then
        if Call(IsInGroup, HOME) then return key end
        return nil, "you are not in a party"
    elseif key == "RAID" then
        if Call(IsInRaid, HOME) then return key end
        return nil, "you are not in a raid"
    elseif key == "INSTANCE_CHAT" then
        if Call(IsInGroup, INSTANCE) then return key end
        return nil, "you are not in an instance group"
    elseif key == "GUILD" then
        if Call(IsInGuild) then return key end
        return nil, "you are not in a guild"
    end
    return key
end

-- Things the player should know about using this channel for this event.
-- Returns the text and whether it is serious ("error", "warning" or "info").
-- holdTime: milliseconds a line of this event may wait.
function ns.ChannelNote(def, key, holdTime)
    local channel = ns.CHANNEL_BY_KEY[key]
    local problem = ns.ChannelProblem(def, key)
    if problem then
        return "This event stays silent in this channel: " .. problem .. ". Choose another channel.", "error"
    end
    if key == "SELF" then return "Shown only in your own chat window.", "info" end
    if def.warn then return def.warn, "warning" end
    if channel.nearby and def.warnNearby then return def.warnNearby, "warning" end
    local _, reason = ns.ResolveChannel(key)
    if reason then return "Silent at the moment: " .. reason .. ".", "warning" end
    if ns.NeedsKeyPress(def, key) then
        if holdTime <= 0 then
            return "Does not come from a key press or click, and is not allowed to wait for one: silent outside instances.", "warning"
        end
        return string.format("Does not come from a key press or click: outside instances it is only said if you happen to press a key or click within %d ms.", holdTime), "warning"
    end
    if channel.nearby and type(def.press) == "string" then
        return "Usually said by your own key press or click. " .. def.press
            .. " It then waits for another one.", "info"
    end
    return "", "info"
end

-- Blabber 0.7.0
-- Says a random line when a configured game event happens.
--
-- Fire(event) -> filter -> global cooldown -> event cooldown -> chance roll
--             -> weighted phrase pick -> send now, or hold until the game allows it.
local ADDON, ns = ...
local Read, Call = ns.Read, ns.Call

local VERSION = "0.7.0"
local DB_VERSION = 2
local MAX_LOG = 100
local DEFAULT_GLOBAL_COOLDOWN = 5
local DEFAULT_CHANCE, DEFAULT_COOLDOWN = 50, 30
-- The game disconnects or mutes clients that flood the chat, and two Blabber users
-- reacting to each other could do so: always keep some distance between lines.
ns.MIN_GLOBAL_COOLDOWN = 1
ns.MAX_COOLDOWN = 86400
ns.MAX_HOLD_TIME = 1000 -- milliseconds, also the default
ns.MAX_WEIGHT = 1000

local db
local activeByKey = {}    -- event key -> list of enabled triggers
local activeByEvent = {}  -- game event -> list of catalogue entries
local lastFired = {}      -- trigger id -> GetTime() of its last line
local lastGlobal          -- GetTime() of the last line of any trigger
local rolledCorpses, rolledCount = {}, 0
local pending             -- { trigger, text, created, expires }: line waiting to be sent
local lastInput           -- GetTime() of the frame in which input was last handled
local blocked             -- set when the game refuses a chat message
local waitingPress        -- press reported before its input was noticed
local lastGather = {}     -- event key -> GetTime() of the last click on such a node or creature
local loading = true      -- a loading screen is shown; chat does not work yet

---------------------------------------------------------------------------
-- Saved settings
---------------------------------------------------------------------------

local function Clamp(value, default, minimum, maximum)
    value = tonumber(value)
    if not value or value ~= value then return default end
    return math.min(math.max(value, minimum), maximum)
end
ns.Clamp = Clamp

local function CopyPhrases(list)
    local copy = {}
    for i, text in ipairs(list or {}) do copy[i] = { text = text, weight = 1 } end
    return copy
end

local function NewTrigger(key, overrides)
    local def = ns.EVENT_BY_KEY[key]
    local trigger = {
        id = db.nextID, event = key, enabled = true, filter = "",
        chance = def.chance or DEFAULT_CHANCE, cooldown = def.cooldown or DEFAULT_COOLDOWN,
        holdTime = ns.MAX_HOLD_TIME,
        channel = def.channel or "SAY", phrases = CopyPhrases(def.phrases),
    }
    db.nextID = db.nextID + 1
    for k, v in pairs(overrides or {}) do trigger[k] = v end
    db.triggers[#db.triggers + 1] = trigger
    return trigger
end

-- Default triggers that did not exist from the start.
local LATER_DEFAULTS = { "mount", "dismount", "jump" }

-- Fills BlabberDB with the default triggers. Settings of versions before
-- 0.2 are passed in as "old" so that they carry over.
local function BuildDefaults(old)
    wipe(db)
    db.version, db.nextID, db.triggers, db.sent = DB_VERSION, 1, {}, {}
    db.learned, db.refused, db.badSources, db.log = {}, {}, {}, {}
    db.phraseUpdate = #ns.PHRASE_UPDATES
    db.enabled = old.enabled ~= false
    db.globalCooldown = DEFAULT_GLOBAL_COOLDOWN
    local function Add(key, enabledKey, chanceKey, cooldownKey, extra)
        local trigger = NewTrigger(key, extra)
        trigger.enabled = old[enabledKey] ~= false
        if chanceKey then trigger.chance = Clamp(old[chanceKey], trigger.chance, 0, 100) end
        if cooldownKey then trigger.cooldown = Clamp(old[cooldownKey], trigger.cooldown, 0, ns.MAX_COOLDOWN) end
    end
    Add("corpse", "corpses", "corpseChance")
    Add("mining", "mining", nil, "miningCooldown")
    Add("herb", "herbs", nil, "herbCooldown")
    Add("chest", "chests", nil, "chestCooldown")
    Add("skinning", "skinning", nil, "skinningCooldown")
    Add("emote", "lickSayEnabled", "lickChance", nil,
        { filter = "lick", phrases = CopyPhrases(ns.LICK_PHRASES) })
    for _, key in ipairs(LATER_DEFAULTS) do Add(key) end
end

-- Existing settings get these once, so that deleted ones stay deleted.
local function AddLaterDefaults()
    if db.laterDefaultsAdded then return end
    db.laterDefaultsAdded = true
    local present = {}
    for _, trigger in ipairs(db.triggers) do present[trigger.event] = true end
    for _, key in ipairs(LATER_DEFAULTS) do
        if not present[key] then NewTrigger(key) end
    end
end

-- Gives existing events the default phrases that came with newer versions, once.
local function AddNewPhrases()
    for i = Clamp(db.phraseUpdate, 0, 0, #ns.PHRASE_UPDATES) + 1, #ns.PHRASE_UPDATES do
        local update = ns.PHRASE_UPDATES[i]
        for _, trigger in ipairs(db.triggers) do
            if trigger.event == update.event then
                local present = {}
                for _, phrase in ipairs(trigger.phrases) do present[phrase.text] = true end
                for _, text in ipairs(update.phrases) do
                    if not present[text] then table.insert(trigger.phrases, { text = text, weight = 1 }) end
                end
            end
        end
    end
    db.phraseUpdate = #ns.PHRASE_UPDATES
end

-- Repairs anything missing or malformed, so the rest of the code can trust db.
local function Normalize()
    db.enabled = db.enabled ~= false
    db.mooMode = db.mooMode == true
    -- The name is historical: it hides the minimap icon at any time. Early versions
    -- turned it on by default, which is undone once.
    db.hideMinimapWhenDisabled = db.minimapVisibilityPreferenceInitialized ~= nil and db.hideMinimapWhenDisabled == true
    db.minimapVisibilityPreferenceInitialized = true
    db.globalCooldown = Clamp(db.globalCooldown, DEFAULT_GLOBAL_COOLDOWN, ns.MIN_GLOBAL_COOLDOWN, ns.MAX_COOLDOWN)
    db.holdTime = nil -- was a global setting in seconds before 0.4
    if type(db.sent) ~= "table" then db.sent = {} end
    if type(db.learned) ~= "table" then db.learned = {} end
    -- What the game refuses may change with a new version of it.
    -- Newer versions of Blabber may also send at better moments.
    local build = (GetBuildInfo and select(2, GetBuildInfo()) or "") .. "/" .. VERSION
    if type(db.log) ~= "table" then db.log = {} end
    if type(db.refused) ~= "table" or db.build ~= build then db.refused = {} end
    if type(db.badSources) ~= "table" or db.build ~= build then db.badSources = {} end
    db.build = build

    local triggers, usedIDs, highest = {}, {}, 0
    for _, trigger in pairs(type(db.triggers) == "table" and db.triggers or {}) do
        if type(trigger) == "table" and type(trigger.event) == "string" then
            triggers[#triggers + 1] = trigger
            if type(trigger.id) == "number" then highest = math.max(highest, trigger.id) end
        end
    end
    for _, trigger in ipairs(triggers) do
        if type(trigger.id) ~= "number" or usedIDs[trigger.id] then
            highest = highest + 1
            trigger.id = highest
        end
        usedIDs[trigger.id] = true
        trigger.enabled = trigger.enabled ~= false
        trigger.chance = Clamp(trigger.chance, DEFAULT_CHANCE, 0, 100)
        trigger.cooldown = Clamp(trigger.cooldown, DEFAULT_COOLDOWN, 0, ns.MAX_COOLDOWN)
        trigger.holdTime = Clamp(trigger.holdTime, ns.MAX_HOLD_TIME, 0, ns.MAX_HOLD_TIME)
        if type(trigger.filter) ~= "string" then trigger.filter = "" end
        if not ns.CHANNEL_BY_KEY[trigger.channel or ""] then
            local def = ns.EVENT_BY_KEY[trigger.event]
            trigger.channel = def and def.channel or "SAY"
        end
        local phrases = {}
        for _, phrase in ipairs(type(trigger.phrases) == "table" and trigger.phrases or {}) do
            if type(phrase) == "string" then phrase = { text = phrase } end
            if type(phrase) == "table" and type(phrase.text) == "string" then
                phrase.weight = Clamp(phrase.weight, 1, 0, ns.MAX_WEIGHT)
                phrases[#phrases + 1] = phrase
            end
        end
        trigger.phrases = phrases
    end
    db.triggers = triggers
    db.nextID = highest + 1
    AddNewPhrases()
    AddLaterDefaults()
end

local function LoadSettings()
    if type(BlabberDB) ~= "table" then BlabberDB = {} end
    db = BlabberDB
    ns.db = db
    if type(db.version) ~= "number" or db.version < DB_VERSION then
        local old = {}
        for k, v in pairs(db) do old[k] = v end
        BuildDefaults(old)
    end
    Normalize()

    -- Cooldowns survive /reload and relogging. GetTime() restarts with the
    -- client, so they are stored as wall clock time.
    local now, clock = GetTime(), time()
    local kept = {}
    for _, trigger in ipairs(db.triggers) do
        local sent = tonumber(db.sent[trigger.id])
        if sent and sent <= clock then
            kept[trigger.id] = sent
            lastFired[trigger.id] = now - (clock - sent)
        end
    end
    db.sent = kept
end

---------------------------------------------------------------------------
-- Phrases
---------------------------------------------------------------------------

local function Trim(text) return (text:gsub("^%s+", ""):gsub("%s+$", "")) end
ns.Trim = Trim

local function UsableWeight(phrase)
    if Trim(phrase.text) == "" then return 0 end
    return phrase.weight
end

function ns.TotalWeight(trigger)
    local total = 0
    for _, phrase in ipairs(trigger.phrases) do total = total + UsableWeight(phrase) end
    return total
end

-- Chance (0-100) that this phrase is the one picked when the trigger speaks.
function ns.PhraseShare(trigger, phrase)
    local total = ns.TotalWeight(trigger)
    return total > 0 and UsableWeight(phrase) / total * 100 or 0
end

function ns.PickPhrase(trigger)
    local phrases = db.mooMode and ns.MOO_PHRASES or trigger.phrases
    local total = 0
    for _, phrase in ipairs(phrases) do total = total + UsableWeight(phrase) end
    if total <= 0 then return nil end
    local roll, chosen = math.random() * total, nil
    for _, phrase in ipairs(phrases) do
        local weight = UsableWeight(phrase)
        if weight > 0 then
            chosen = Trim(phrase.text)
            if roll < weight then break end
            roll = roll - weight
        end
    end
    return chosen
end

---------------------------------------------------------------------------
-- Speaking
---------------------------------------------------------------------------

local function ChatLocked()
    return C_ChatInfo ~= nil and Call(C_ChatInfo.InChatMessagingLockdown) == true
end

-- Printed after "/blabber debug". The latest lines are also kept in the saved
-- settings, so that a problem can be looked into after it happened.
local lastLogged
local function Debug(...)
    local text = string.format(...)
    if ns.debug then print("|cff80c0ffBlabber debug:|r " .. text) end
    if db and text ~= lastLogged then
        lastLogged = text
        db.log[#db.log + 1] = date("%H:%M:%S ") .. text
        while #db.log > MAX_LOG do table.remove(db.log, 1) end
    end
end
ns.Debug = Debug

-- True after the game refused several lines in a row that were sent by the
-- player's own key press or click for this event.
function ns.IsRefused(key) return db ~= nil and (db.refused[key] or 0) >= 3 end

-- Whether a line can be sent right now. Outside instances the game only lets
-- addons use nearby channels while it is handling a key press or mouse click.
-- hardware: true when called at such a moment.
local function CanSend(chatType, hardware)
    if chatType == "SELF" then return true end
    if loading or ChatLocked() then return false end
    return not ns.CHANNEL_BY_KEY[chatType].nearby or hardware or Call(IsInInstance) == true
end

-- Returns false when the game refused the line; nothing is on cooldown then.
-- source: what the game was doing, for the log.
local function Send(trigger, text, chatType, source)
    if chatType == "SELF" then
        print("|cffffd100[Blabber]|r " .. text)
    else
        local send = C_ChatInfo and C_ChatInfo.SendChatMessage or SendChatMessage
        blocked = false
        local ok, err = false, "no chat function"
        if send then ok, err = pcall(send, text, chatType) end
        if not ok then blocked = tostring(Read(err)) end
        Debug("%s in %s during %s: %s", trigger.event, chatType, source or "event",
            blocked and "REFUSED by the game (" .. blocked .. ")" or "sent")
        if blocked then return false end
    end
    local now = GetTime()
    lastGlobal = now
    lastFired[trigger.id] = now
    db.sent[trigger.id] = time()
    return true
end

-- The game reports a refusal while SendChatMessage is still running. It also shows
-- "Interface action failed because of an AddOn", once per login and without a name.
-- The log therefore names the addon, whichever it is, once per function.
local reported = {}
local blockWatcher = CreateFrame("Frame")
blockWatcher:RegisterEvent("ADDON_ACTION_BLOCKED")
blockWatcher:RegisterEvent("ADDON_ACTION_FORBIDDEN")
blockWatcher:SetScript("OnEvent", function(_, event, addon, func)
    addon, func = tostring(Read(addon)), tostring(Read(func))
    if addon == ADDON then blocked = event .. " " .. func end
    if not reported[addon .. func] then
        reported[addon .. func] = true
        Debug("%s caused by %s: %s", event, addon, func)
    end
end)

local holder = CreateFrame("Frame", nil, UIParent)
holder:EnableKeyboard(false)

local function ClearPending()
    pending = nil
    holder:SetScript("OnUpdate", nil)
end

local function DeliverPending(hardware, source)
    if not pending or loading then return end -- the waiting time starts after loading
    local line = pending
    local chatType = ns.ResolveChannel(line.trigger.channel)
    if GetTime() >= line.expires or not (chatType or ns.EVENT_BY_KEY[line.trigger.event].settles) then
        ClearPending() -- too late, or for example died in the meantime
    elseif chatType and line.created ~= GetTime() and CanSend(chatType, hardware) then
        -- Not in the frame that created the line: the key press or click behind it may
        -- still be performing a protected action, during which the game refuses chat.
        -- A refused line keeps waiting for a better moment.
        if Send(line.trigger, line.text, chatType, source) then ClearPending() end
    end
end

local function Hold(trigger, text)
    local now = GetTime()
    pending = { trigger = trigger, text = text, created = now, expires = now + trigger.holdTime / 1000 }
    Debug("%s: waiting for a key press", trigger.event)
    -- Only runs while a line is waiting, which is a second at most.
    holder:SetScript("OnUpdate", function() DeliverPending(false) end)
end

-- Called while the game handles a key press or click, from as many places as
-- possible. Sources the game turns out not to accept are ignored from then on.
function ns.MarkInput(source)
    if not db or db.badSources[source] then return end
    lastInput = GetTime()
    local press = waitingPress
    waitingPress = nil
    if press and press.time == lastInput then ns.FirePress(press.key, press.subject, press.id) end
    if pending then
        blocked = false
        DeliverPending(true, source)
        -- Keys and clicks in the world are known to work; a refusal has another cause then.
        if blocked and source ~= "key down" and source ~= "world click" then db.badSources[source] = true end
    end
end

-- Key presses must be passed on to the game. That can only be set up outside
-- combat; until then held lines are delivered by mouse clicks alone.
local keyboardReady = false

-- What this key does, taking held modifier keys into account.
local function KeyAction(key)
    if type(key) ~= "string" or not GetBindingAction then return nil end
    local modifiers = (Call(IsAltKeyDown) and "ALT-" or "") .. (Call(IsControlKeyDown) and "CTRL-" or "")
        .. (Call(IsShiftKeyDown) and "SHIFT-" or "")
    local action = Call(GetBindingAction, modifiers .. key, true)
    if (action == nil or action == "") and modifiers ~= "" then action = Call(GetBindingAction, key, true) end
    return action
end

local MOVE_ACTIONS = { MOVEFORWARD = true, MOVEBACKWARD = true, STRAFELEFT = true, STRAFERIGHT = true, TOGGLEAUTORUN = true }

-- The game refuses chat during a jump or movement itself, but not during the key
-- press just before it. The jump is only noticed by OnJump when the key was not.
local lastJumpKey
local function OnKeyDown(_, key)
    ns.MarkInput("key down")
    local action = KeyAction(key)
    if MOVE_ACTIONS[action or ""] then
        ns.OnMoveKey()
    elseif action == "JUMP" then
        local now, last = GetTime(), lastJumpKey
        lastJumpKey = now
        -- Holding the key may repeat it.
        if not last or now - last > 0.15 then ns.Fire("jump", nil, "jump key") end
    end
end
local function OnJump()
    if lastJumpKey ~= GetTime() then ns.Fire("jump") end
end

local function SetUpKeyboard()
    if keyboardReady or InCombatLockdown() then return end
    holder:SetPropagateKeyboardInput(true)
    holder:SetScript("OnKeyDown", OnKeyDown)
    holder:SetScript("OnKeyUp", function() ns.MarkInput("key up") end)
    holder:EnableKeyboard(true)
    keyboardReady = true
end

-- Whether the game is handling a key press or click right now, as far as known.
local function HandlingInput()
    return lastInput == GetTime() or Call(GetMouseButtonClicked) ~= nil or Call(IsMouseButtonDown) == true
end

---------------------------------------------------------------------------
-- Triggers
---------------------------------------------------------------------------

local function PassesFilter(def, trigger, subject)
    if not def.filter or Trim(trigger.filter) == "" then return true end
    if type(subject) ~= "string" then return false end
    subject = subject:lower()
    local anyWord = false
    for word in trigger.filter:lower():gmatch("[^,]+") do
        word = Trim(word)
        if def.exact then word = word:gsub("^/", "") end
        if word ~= "" then
            anyWord = true
            if def.exact then
                if subject == word then return true end
            elseif subject:find(word, 1, true) then
                return true
            end
        end
    end
    return not anyWord
end

-- Returns true when the chance was rolled, whatever the outcome.
local function TryTrigger(def, trigger, hardware, source)
    local function Skip(reason)
        Debug("%s: skipped, %s", def.key, reason)
        return false
    end
    if ns.ChannelProblem(def, trigger.channel) then return Skip("impossible in " .. trigger.channel) end
    local chatType = ns.ResolveChannel(trigger.channel)
    if not chatType and not def.settles then return Skip("cannot use " .. trigger.channel .. " now") end
    -- Sending a message would end the AFK status.
    if chatType ~= "SELF" and not def.ignoreAFK and Call(UnitIsAFK, "player") then return Skip("AFK") end

    local now = GetTime()
    DeliverPending(hardware, source)
    if pending then
        -- The event following a press whose line was refused: wait from here on.
        if pending.trigger == trigger then pending.expires = now + trigger.holdTime / 1000 end
        return Skip("a line is waiting")
    end
    if lastGlobal and now - lastGlobal < db.globalCooldown then return Skip("global cooldown") end
    local last = lastFired[trigger.id]
    if last and now - last < trigger.cooldown then return Skip("cooldown") end
    local text = ns.PickPhrase(trigger)
    if not text then return Skip("no phrases") end

    if math.random() * 100 >= trigger.chance then
        Skip("chance")
        return true
    end
    if chatType and CanSend(chatType, hardware) then
        local sent = Send(trigger, text, chatType, source or type(hardware) == "string" and hardware or hardware and "press")
        if hardware then db.refused[def.key] = not sent and (db.refused[def.key] or 0) + 1 or nil end
        if sent then return true end
        if hardware then def.pressTime = nil end -- the event itself gets another try
    end
    if loading or trigger.holdTime > 0 then Hold(trigger, text) end
    return true
end

-- Whether this trigger is handled by the press (see FirePress) rather than by the
-- game event following it. Only nearby channels outside instances need that; for
-- all others the event is the more accurate moment.
local function UsesPress(trigger)
    return ns.CHANNEL_BY_KEY[trigger.channel].nearby and not Call(IsInInstance)
end

-- hardware: true, or the name of the input for the log, when called while the game
-- handles a key press or click.
-- subject: what the optional filter is compared with.
-- once: a value for which each trigger may roll only a single time.
-- id: tells apart several presses of one event, such as different spells.
function ns.Fire(key, subject, hardware, once, id)
    if not db or not db.enabled then return end
    local triggers = activeByKey[key]
    if not triggers then return end
    local def = ns.EVENT_BY_KEY[key]
    subject = Read(subject)
    local pressed = def.pressTime and def.pressID == id
        and GetTime() - def.pressTime < (def.pressWindow or 3)
    -- The client sends these events while it handles the key press or click.
    if def.client and lastInput == GetTime() then hardware = true end
    -- Refused before at this moment: wait for the next key press or click instead.
    if hardware and ns.IsRefused(key) then hardware = false end
    for _, trigger in ipairs(triggers) do
        local mark = once and (trigger.id .. ":" .. once)
        if not (mark and rolledCorpses[mark]) and not (pressed and UsesPress(trigger)) and PassesFilter(def, trigger, subject) then
            if TryTrigger(def, trigger, hardware) and mark then
                if rolledCount >= 500 then rolledCorpses, rolledCount = {}, 0 end
                rolledCorpses[mark] = true
                rolledCount = rolledCount + 1
            end
        end
    end
end

-- Called while the game handles the key press or click that causes an event,
-- before the event itself. The event is then ignored for the same triggers.
-- certain: the caller can only run while input is handled.
function ns.FirePress(key, subject, id, certain)
    local triggers = db and db.enabled and activeByKey[key]
    if not triggers or loading or ns.IsRefused(key) then return end
    local def, now = ns.EVENT_BY_KEY[key], GetTime()
    if not certain and not HandlingInput() then
        -- Either another addon did this, or the click is only noticed after it.
        waitingPress = { key = key, subject = subject, id = id, time = now }
        return
    end
    -- Repeated presses, such as hammering a spell, count once.
    if def.pressTime and def.pressID == id and now - def.pressTime < 1 then return end
    def.pressTime, def.pressID = now, id
    subject = Read(subject)
    for _, trigger in ipairs(triggers) do
        if UsesPress(trigger) and PassesFilter(def, trigger, subject) then TryTrigger(def, trigger, true, "press") end
    end
end

-- Called when the player starts to gather something, whether by a click or by the
-- interact key. A click on it was already handled by OnWorldMouseDown.
function ns.Gather(key, subject)
    local clicked = lastGather[key]
    lastGather[key] = nil
    local hardware = HandlingInput() and "gathering cast"
    if clicked and GetTime() - clicked < 5 then
        DeliverPending(hardware, "gathering cast") -- in case the click was refused
    else
        ns.Fire(key, subject, hardware)
    end
end

---------------------------------------------------------------------------
-- Game events
---------------------------------------------------------------------------

local function SyncState(def)
    if def.state then def.last = def.state() elseif def.sync then def:sync() end
end

local function Evaluate(def, event, ...)
    if def.state then
        local current, last = def.state(), def.last
        def.last = current
        return current ~= last and current == def.want, def.subject and def.subject()
    end
    if def.test then return def:test(event, ...) end
    return true
end

-- Replaces secret event arguments with nil.
local function Clean(count, value, ...)
    if count == 0 then return end
    return Read(value), Clean(count - 1, ...)
end

local function OnGameEvent(_, event, ...)
    local defs = activeByEvent[event]
    if defs then
        for _, def in ipairs(defs) do
            local pass, subject, id = Evaluate(def, event, Clean(select("#", ...), ...))
            if def.single and pass then
                pass = def.lastPass ~= GetTime()
                def.lastPass = GetTime()
            end
            if pass and (def.loading or not loading) then
                if def.learn then ns.LearnPress(def) end
                ns.Fire(def.key, subject, false, nil, id)
            end
        end
    end
end

local eventFrame = CreateFrame("Frame")
eventFrame:SetScript("OnEvent", OnGameEvent)
local unitFrame = CreateFrame("Frame")
unitFrame:SetScript("OnEvent", OnGameEvent)

local function EventExists(event)
    if C_EventUtils and C_EventUtils.IsEventValid then return C_EventUtils.IsEventValid(event) end
    return true
end

-- False when this game version lacks the events an entry relies on.
function ns.IsAvailable(def)
    for _, list in ipairs({ def.events or {}, def.unitEvents or {} }) do
        for _, event in ipairs(list) do
            if not EventExists(event) then return false end
        end
    end
    return true
end

-- Call after adding, removing, enabling or disabling triggers.
function ns.Refresh()
    if pending and not (db.enabled and pending.trigger.enabled) then ClearPending() end
    eventFrame:UnregisterAllEvents()
    unitFrame:UnregisterAllEvents()
    activeByKey, activeByEvent = {}, {}
    if not db.enabled then return end

    for _, trigger in ipairs(db.triggers) do
        local def = ns.EVENT_BY_KEY[trigger.event]
        if trigger.enabled and def and ns.IsAvailable(def) then
            if not activeByKey[def.key] then
                activeByKey[def.key] = {}
                SyncState(def)
                for _, event in ipairs(def.events or {}) do
                    activeByEvent[event] = activeByEvent[event] or {}
                    table.insert(activeByEvent[event], def)
                    eventFrame:RegisterEvent(event)
                end
                for _, event in ipairs(def.unitEvents or {}) do
                    activeByEvent[event] = activeByEvent[event] or {}
                    table.insert(activeByEvent[event], def)
                    unitFrame:RegisterUnitEvent(event, "player")
                end
            end
            table.insert(activeByKey[def.key], trigger)
        end
    end
end

function ns.AddTrigger(key)
    local trigger = NewTrigger(key)
    ns.Refresh()
    return trigger
end

function ns.RemoveTrigger(trigger)
    for i, other in ipairs(db.triggers) do
        if other == trigger then table.remove(db.triggers, i) break end
    end
    lastFired[trigger.id], db.sent[trigger.id] = nil, nil
    if pending and pending.trigger == trigger then ClearPending() end
    ns.Refresh()
end

function ns.ResetAll()
    ClearPending()
    BuildDefaults({})
    Normalize()
    lastFired, lastGlobal = {}, nil
    rolledCorpses, rolledCount = {}, 0
    ns.Refresh()
end

---------------------------------------------------------------------------
-- World clicks: corpses, gathering nodes and containers
---------------------------------------------------------------------------

-- Calls check(text, fontString) for each left tooltip line until it returns true.
local function AnyTooltipLine(check)
    if not GameTooltip or not Call(GameTooltip.IsShown, GameTooltip) then return false end
    for i = 1, Call(GameTooltip.NumLines, GameTooltip) or 0 do
        local line = _G["GameTooltipTextLeft" .. i]
        local text = line and Call(line.GetText, line)
        if type(text) == "string" and check(text, line) then return true end
    end
    return false
end

local function IsRed(line)
    local r, g, b = line:GetTextColor()
    r, g, b = Read(r), Read(g), Read(b)
    return r ~= nil and g ~= nil and b ~= nil and r > 0.9 and g < 0.2 and b < 0.2
end

local function CanSkinMouseover()
    local skinnable = (UNIT_SKINNABLE_LEATHER or "Skinnable"):lower()
    return AnyTooltipLine(function(text, line)
        return text:lower():find(skinnable, 1, true) ~= nil and not IsRed(line)
    end)
end

-- Nodes that need an unlearned or higher profession show it in red or as "Requires ...".
local function LacksProfession(profession)
    return AnyTooltipLine(function(text, line)
        text = text:lower()
        return text:find("requires " .. profession, 1, true) ~= nil
            or (text:find(profession, 1, true) ~= nil and IsRed(line))
    end)
end

local herbNames = {}
for _, name in ipairs(ns.HERB_NAMES) do herbNames[name:lower()] = true end

-- "Locked" is only red when the player cannot open it, for example by picking the lock.
local function IsLockedOut()
    return AnyTooltipLine(function(text, line)
        return text:lower():find("locked", 1, true) ~= nil and IsRed(line)
    end)
end

local CONTAINER_WORDS = { "chest", "barrel", "crate", "cache", "coffer", "container" }

local function ObjectKey(name)
    local lower = name:lower()
    if herbNames[lower] then return not LacksProfession("herbalism") and "herb" or nil end
    if lower:find("vein", 1, true) or lower:find("deposit", 1, true) then
        return not LacksProfession("mining") and "mining" or nil
    end
    for _, word in ipairs(CONTAINER_WORDS) do
        if lower:find(word, 1, true) then return not IsLockedOut() and "chest" or nil end
    end
    return nil
end

-- True for the names of chests, barrels and so on.
function ns.IsContainer(name) return type(name) == "string" and ObjectKey(name) == "chest" end

-- Name in the tooltip while the mouse is over an object rather than a creature.
function ns.WorldObjectName()
    local name
    AnyTooltipLine(function(text) name = Trim(text) return true end)
    return name
end

local function OnWorldMouseDown(_, button)
    ns.MarkInput("world click")
    if button ~= "LeftButton" and button ~= "RightButton" then return end
    if not db or not db.enabled then return end

    -- An unknown (secret) speed counts as moving, so that nothing is said by mistake.
    local speed = Call(GetUnitSpeed, "player")
    if not speed or speed > 0.01 then return end

    if Call(UnitExists, "mouseover") then
        -- A left click only selects a creature, it does not loot or skin it.
        local guid = Call(UnitGUID, "mouseover")
        if button ~= "RightButton" or not guid or not guid:match("^Creature%-")
            or not Call(UnitIsDead, "mouseover") or not UnitHasLootInteraction then return end
        local name = Call(UnitName, "mouseover")
        local lootable = Read(UnitHasLootInteraction("mouseover"))
        if lootable then
            ns.Fire("corpse", name, "world click", guid)
            ns.FirePress("loot_window", nil, nil, true)
        elseif CanSkinMouseover() then
            lastGather.skinning = GetTime()
            ns.Fire("skinning", name, "world click")
        end
        return
    end

    local name = ns.WorldObjectName()
    local key = name and ObjectKey(name)
    if key then
        lastGather[key] = GetTime()
        ns.Fire(key, name, "world click")
        if key == "chest" then ns.FirePress("loot_window", nil, nil, true) end
    end
end

---------------------------------------------------------------------------
-- Hooked functions
---------------------------------------------------------------------------

local lastEmote, lastEmoteTime
local function OnEmote(token)
    token = Read(token)
    if type(token) ~= "string" then return end
    -- DoEmote may be implemented with PerformEmote: count both calls as one.
    local now = GetTime()
    if token == lastEmote and now == lastEmoteTime then return end
    lastEmote, lastEmoteTime = token, now
    ns.Fire("emote", token, true)
end

local function InstallHooks()
    if WorldFrame then WorldFrame:HookScript("OnMouseDown", OnWorldMouseDown) end
    if C_ChatInfo and C_ChatInfo.PerformEmote then hooksecurefunc(C_ChatInfo, "PerformEmote", OnEmote) end
    if DoEmote then hooksecurefunc("DoEmote", OnEmote) end
    if JumpOrAscendStart then
        hooksecurefunc("JumpOrAscendStart", OnJump)
    end
    local function OnAbandon() ns.Fire("quest_abandon", nil, true) end
    if C_QuestLog and C_QuestLog.AbandonQuest then
        hooksecurefunc(C_QuestLog, "AbandonQuest", OnAbandon)
    elseif AbandonQuest then
        hooksecurefunc("AbandonQuest", OnAbandon)
    end
end

---------------------------------------------------------------------------
-- Startup
---------------------------------------------------------------------------

-- Saved settings only become available with ADDON_LOADED, after this file has run.
local loader = CreateFrame("Frame")
loader:RegisterEvent("ADDON_LOADED")
loader:RegisterEvent("PLAYER_LOGIN")
loader:RegisterEvent("PLAYER_ENTERING_WORLD")
loader:RegisterEvent("PLAYER_REGEN_ENABLED")
loader:RegisterEvent("LOADING_SCREEN_ENABLED")
loader:RegisterEvent("LOADING_SCREEN_DISABLED")

-- Loading screens can change mounts, mail, resting and so on without the player
-- doing anything, so the current state is taken over silently.
local function SyncAll()
    for key in pairs(activeByKey) do SyncState(ns.EVENT_BY_KEY[key]) end
end

local function FinishLoading()
    if not loading then return end
    loading = false
    SyncAll()
    if pending then pending.expires = GetTime() + pending.trigger.holdTime / 1000 end
end

loader:SetScript("OnEvent", function(self, event, name)
    if event == "ADDON_LOADED" then
        if name ~= ADDON then return end
        self:UnregisterEvent("ADDON_LOADED")
        LoadSettings()
        ns.CreateMinimapButton()
        InstallHooks()
        ns.InstallPressHooks()
    elseif event == "PLAYER_LOGIN" then
        ns.Refresh()
        SetUpKeyboard()
        print("Blabber " .. VERSION .. " loaded. Type /blabber or /blab to open settings.")
    elseif event == "PLAYER_REGEN_ENABLED" then
        SetUpKeyboard()
    elseif event == "PLAYER_ENTERING_WORLD" then
        -- Wait a frame so that triggers for this event still see the old state.
        C_Timer.After(0, SyncAll)
        C_Timer.After(15, FinishLoading) -- in case the event below never comes
    elseif event == "LOADING_SCREEN_ENABLED" then
        loading = true
    elseif event == "LOADING_SCREEN_DISABLED" then
        FinishLoading()
    end
end)

SLASH_BLABBER1 = "/blabber"
SLASH_BLABBER2 = "/blab"
SlashCmdList.BLABBER = function(message)
    if Trim(message or ""):lower() == "debug" then
        ns.debug = not ns.debug
        print("Blabber debug messages are now " .. (ns.debug and "on." or "off."))
    else
        ns.ToggleOptions()
    end
end

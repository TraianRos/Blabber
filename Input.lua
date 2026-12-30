-- Blabber: finds the key press or click behind an event.
--
-- Outside instances the game only accepts say, yell and emote from addons while it
-- handles input. Most events caused by the player arrive later, when the server has
-- answered. The functions hooked here run during the press itself instead. Which
-- function belongs to which button was taken from the game's own interface code.
local _, ns = ...
local Read, Call = ns.Read, ns.Call

-- Hooks container[name] if it exists; container may be nil for a missing API.
local function Hook(container, name, func)
    if container and type(container[name]) == "function" then hooksecurefunc(container, name, func) end
end

---------------------------------------------------------------------------
-- Learned presses: which spell is a mount, which NPC is a vendor, ...
---------------------------------------------------------------------------

local lastPress = {} -- kind ("spell" or "world") -> { id, time }

local function Remember(kind, id)
    lastPress[kind] = { id = kind .. ":" .. id, time = GetTime() }
    return ns.db.learned[kind .. ":" .. id]
end

-- Called when an event with "learn" happens: whatever was pressed before led to it.
function ns.LearnPress(def)
    local press = lastPress[def.learn]
    lastPress[def.learn] = nil
    if press and GetTime() - press.time < (def.pressWindow or 3) then
        ns.db.learned[press.id] = def.key
    end
end

---------------------------------------------------------------------------
-- Spells
---------------------------------------------------------------------------

-- Cast time in milliseconds, 0 for instant and channeled spells, nil if unknown.
local function CastTime(spellID)
    if C_Spell and C_Spell.GetSpellInfo then
        local info = Read(C_Spell.GetSpellInfo(spellID))
        return info and Read(info.castTime)
    end
    return GetSpellInfo and Read((select(4, GetSpellInfo(spellID))))
end

local function IsNamed(name, ...)
    for i = 1, select("#", ...) do
        if name == ns.SpellName((select(i, ...))) then return true end
    end
    return false
end

local function IsInactiveForm(spellID)
    for i = 1, Call(GetNumShapeshiftForms) or 0 do
        local _, active, _, formSpell = GetShapeshiftFormInfo(i)
        if Read(formSpell) == spellID then return not Read(active) end
    end
    return false
end

-- UNIT_SPELLCAST_SENT is sent by the client while it handles the key press. Casts
-- that start by themselves, such as the rest of a batch being crafted, send it too,
-- so FirePress has to check for input here.
-- Gathering is also a cast, with the node or creature as its target.
local function OnSpellSent(_, _, _, target, _, spellID)
    spellID, target = Read(spellID), Read(target)
    local name = spellID and ns.SpellName(spellID)
    if not name then return end
    if IsNamed(name, 8613) then ns.Gather("skinning", target) end
    if IsNamed(name, 2575) then ns.Gather("mining", target) end
    if IsNamed(name, 2366) then ns.Gather("herb", target) end
    -- Opening, Opening (without text), Pick Lock
    if IsNamed(name, 3365, 22810, 1804) and ns.IsContainer(target) then ns.Gather("chest", target) end
    local learned = Remember("spell", spellID)

    -- The event is also sent for targets out of range; such a cast fails.
    if C_Spell and C_Spell.IsSpellInRange and Call(C_Spell.IsSpellInRange, spellID, "target") == false then return end

    if learned == "mount" and not Call(IsMounted) then ns.FirePress("mount") end
    if IsNamed(name, 7620) then ns.FirePress("fishing") end
    if spellID == 8690 then ns.FirePress("hearthstone") end
    -- Stealth, Prowl, Shadowmeld, Vanish
    if IsNamed(name, 1784, 5215, 20580, 58984, 1856) and not Call(IsStealthed) then
        ns.FirePress("stealth")
    end
    if IsInactiveForm(spellID) then ns.FirePress("shapeshift") end

    local castTime = CastTime(spellID)
    if castTime == 0 then
        ns.FirePress("spell_cast", name, spellID)
    elseif castTime then
        ns.FirePress("spell_start", name, spellID)
    end
end

---------------------------------------------------------------------------
-- NPCs and objects
---------------------------------------------------------------------------

local attacking = false -- auto-attack is on

-- An NPC is identified by its kind, so one flight master teaches only that one.
local function NpcID(unit)
    local guid = Call(UnitGUID, unit)
    return guid and guid:match("^Creature%-[^-]*%-[^-]*%-[^-]*%-[^-]*%-([^-]+)")
end

-- What using this unit would do. Read when the button goes down, because the unit
-- under the mouse may be unknown while the button is held.
local function InspectUnit(unit)
    if Call(UnitIsDead, unit) then return {} end
    return {
        id = NpcID(unit), name = Call(UnitName, unit),
        hostile = Call(UnitCanAttack, "player", unit),
        -- Distances cannot be checked in combat. 3 is about 10 yards.
        near = not InCombatLockdown() and Call(CheckInteractDistance, unit, 3),
    }
end

local function UseUnit(info)
    if info.hostile then
        if info.near and not attacking then ns.FirePress("auto_attack", nil, nil, true) end
    elseif info.id then
        local key = Remember("world", "npc" .. info.id)
        if key and info.near then ns.FirePress(key, info.name, nil, true) end
    end
end

-- Looting with the interact key. Skinning is noticed by OnSpellSent.
local function UseCorpse(unit)
    local guid = Call(UnitGUID, unit)
    if guid and guid:match("^Creature%-") and Call(UnitHasLootInteraction, unit) and Call(GetUnitSpeed, "player") == 0 then
        ns.Fire("corpse", Call(UnitName, unit), "interact key", guid)
        ns.FirePress("loot_window", nil, nil, true)
    end
end

local rightClick -- what the right mouse button went down on
local function OnWorldButtonDown(_, button)
    if button ~= "RightButton" then return end
    if Call(UnitExists, "mouseover") then
        rightClick = { time = GetTime(), unit = InspectUnit("mouseover") }
    else
        rightClick = { time = GetTime(), object = ns.WorldObjectName() }
    end
end

local function OnWorldButtonUp(_, button)
    ns.MarkInput("world release")
    if button ~= "RightButton" then return end
    local click = rightClick
    rightClick = nil
    -- Holding the button turns the camera instead of using something.
    if not click or GetTime() - click.time > 0.3 then return end
    if click.unit then
        UseUnit(click.unit)
    elseif click.object then
        local key = Remember("world", "object" .. click.object)
        if key then ns.FirePress(key, nil, nil, true) end
    end
end

---------------------------------------------------------------------------
-- Hooks
---------------------------------------------------------------------------

-- Another addon may call these functions without any input, so FirePress is
-- used without "certain": it checks that a key press or click is being handled.
local function HookButtons()
    local quest = function() return Call(GetTitleText) end
    Hook(_G, "AcceptQuest", function() ns.FirePress("quest_accept", quest()) end)
    Hook(_G, "GetQuestReward", function() ns.FirePress("quest_turnin", quest()) end)
    Hook(_G, "CompleteQuest", function() ns.FirePress("quest_reward") end)
    Hook(C_GossipInfo, "SelectActiveQuest", function(questID)
        for _, info in ipairs(Call(C_GossipInfo.GetActiveQuests) or {}) do
            if Read(info.questID) == questID and Read(info.isComplete) then ns.FirePress("quest_reward") end
        end
    end)
    Hook(_G, "SelectActiveQuest", function(index)
        if GetActiveTitle and Read((select(2, GetActiveTitle(index)))) then ns.FirePress("quest_reward") end
    end)
    Hook(C_GossipInfo, "SelectOptionByIndex", function(index)
        local npcID = NpcID("npc")
        local key = npcID and index and Remember("world", "option" .. npcID .. "-" .. index)
        if key then ns.FirePress(key, Call(UnitName, "npc")) end
    end)

    Hook(_G, "TakeTaxiNode", function() ns.FirePress("taxi_start", nil, nil, true) end)
    Hook(_G, "BuyTrainerService", function(index)
        local cost = Call(GetTrainerServiceCost, index)
        if cost and cost > (Call(GetMoney) or 0) then return end
        ns.FirePress(Call(IsTradeskillTrainer) and "learn_recipe" or "learn_spell", Call(GetTrainerServiceInfo, index))
    end)
    Hook(C_TradeSkillUI, "CraftRecipe", function(recipeID)
        ns.FirePress("craft", ns.SpellName(recipeID))
    end)

    Hook(_G, "AcceptGroup", function() ns.FirePress("group_join") end)
    Hook(C_PartyInfo, "LeaveParty", function() ns.FirePress("group_leave") end)
    Hook(_G, "InitiateTrade", function(unit)
        -- 2 is trading distance.
        if not InCombatLockdown() and Call(CheckInteractDistance, unit, 2) then ns.FirePress("trade") end
    end)
    Hook(_G, "FollowUnit", function(unit)
        ns.FirePress("follow", unit and (Call(UnitName, unit) or unit))
    end)

    local function OnPetAttack()
        if Call(UnitExists, "pet") and Call(UnitCanAttack, "player", "target") then ns.FirePress("pet_attack") end
    end
    Hook(_G, "PetAttack", OnPetAttack)
    Hook(_G, "CastPetAction", function(slot)
        if Call(GetPetActionInfo, slot) == "PET_ACTION_ATTACK" then OnPetAttack() end
    end)

    Hook(_G, "Screenshot", function() ns.FirePress("screenshot") end)
    -- Macros also call this on foot. The hook runs after the dismount, so use the last known state.
    Hook(_G, "Dismount", function()
        if ns.EVENT_BY_KEY.dismount.last then ns.FirePress("dismount") end
    end)
    local function OnAttack()
        if not attacking and Call(UnitCanAttack, "player", "target") then ns.FirePress("auto_attack") end
    end
    Hook(_G, "StartAttack", OnAttack)
    Hook(_G, "AttackTarget", OnAttack)

    local function OnEquip(item)
        if not item or InCombatLockdown() or not C_Item or not Call(C_Item.IsEquippableItem, item) then return end
        if C_PlayerInfo and Call(C_PlayerInfo.CanUseItem, item) == false then return end
        ns.FirePress("equip")
    end
    Hook(C_Item, "EquipItemByName", function(item)
        OnEquip(C_Item.GetItemInfoInstant and Call(C_Item.GetItemInfoInstant, item))
    end)
    Hook(C_Container, "UseContainerItem", function(bag, slot)
        -- With a vendor, bank, mailbox or trade open, items are moved there instead.
        if Call(UnitExists, "npc") or (MailFrame and MailFrame:IsShown()) or (TradeFrame and TradeFrame:IsShown()) then return end
        OnEquip(Call(C_Container.GetContainerItemID, bag, slot))
    end)
end

-- These are only called by key bindings and mouse buttons.
local function HookMovement()
    local function OnMove()
        ns.MarkInput("binding")
        if Call(UnitIsAFK, "player") then ns.FirePress("afk", nil, nil, true) end
        local casting = UnitCastingInfo and Read((UnitCastingInfo("player")))
        if casting then ns.FirePress("interrupted", casting, nil, true) end
        if Call(GetUnitSpeed, "player") == 0 and not Call(UnitIsDeadOrGhost, "player") then
            ns.FirePress("move_start", nil, nil, true)
        end
    end
    for _, name in ipairs({ "MoveForwardStart", "MoveBackwardStart", "StrafeLeftStart", "StrafeRightStart",
        "MoveAndSteerStart", "ToggleAutoRun" }) do
        Hook(_G, name, OnMove)
    end

    -- Events the client sends during these are recognized by MarkInput.
    local function OnRelease() ns.MarkInput("binding release") end
    for _, name in ipairs({ "MoveForwardStop", "MoveBackwardStop", "StrafeLeftStop", "StrafeRightStop",
        "MoveAndSteerStop", "CameraOrSelectOrMoveStop", "TurnOrActionStop" }) do
        Hook(_G, name, OnRelease)
    end
    Hook(C_PlayerInteractionManager, "InteractUnit", function(unit)
        ns.MarkInput("binding")
        for _, token in ipairs({ unit, "softinteract", "target" }) do
            if Call(UnitExists, token) then
                if Call(UnitIsDead, token) then return UseCorpse(token) end
                return UseUnit(InspectUnit(token))
            end
        end
    end)
end

function ns.InstallPressHooks()
    HookButtons()
    HookMovement()

    local spells = CreateFrame("Frame")
    spells:RegisterUnitEvent("UNIT_SPELLCAST_SENT", "player")
    spells:SetScript("OnEvent", OnSpellSent)

    -- Clicks anywhere, including on windows and buttons.
    local mouse = CreateFrame("Frame")
    mouse:RegisterEvent("GLOBAL_MOUSE_DOWN")
    mouse:RegisterEvent("GLOBAL_MOUSE_UP")
    mouse:SetScript("OnEvent", function(_, event) ns.MarkInput(event) end)
    WorldFrame:HookScript("OnMouseDown", OnWorldButtonDown)
    WorldFrame:HookScript("OnMouseUp", OnWorldButtonUp)

    local combat = CreateFrame("Frame")
    combat:RegisterEvent("PLAYER_ENTER_COMBAT")
    combat:RegisterEvent("PLAYER_LEAVE_COMBAT")
    combat:SetScript("OnEvent", function(_, event) attacking = event == "PLAYER_ENTER_COMBAT" end)

    -- The item's name is only known when the game asks for confirmation.
    local doomed
    local items = CreateFrame("Frame")
    items:RegisterEvent("DELETE_ITEM_CONFIRM")
    items:SetScript("OnEvent", function(_, _, name) doomed = Read(name) end)
    Hook(_G, "DeleteCursorItem", function() ns.Fire("delete_item", doomed, true) end)
end

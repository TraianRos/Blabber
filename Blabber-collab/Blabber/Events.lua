-- Blabber: catalogue of everything a trigger can react to.
--
-- Entry fields:
--   key, category, label, desc   identity and texts for the options window
--   events / unitEvents          game events to listen to (unitEvents: player only)
--   test(def, event, ...)        returns pass, subject. Without a test, the event always passes
--   state(), want                alternative to test: passes when state() changes to want
--   sync(def)                    refreshes remembered state silently (login, loading screens)
--   filter                       label of the optional filter; it is compared with the subject
--   exact                        filter must equal the subject instead of being contained in it
--   chance, cooldown, phrases, channel   starting values for a newly added trigger
--   dead                         you are always dead or a ghost when this happens
--   ungrouped                    you are not in a group when this happens
--   warn, warnNearby             shown in the options for any / for nearby channels
--   settles                      the game may need a moment before the channel can be used
--   loading                      may happen during a loading screen; others are ignored then
--   press                        can be sent by the key press or click that causes it (see
--                                Input.lua): true, or a text saying when that is not possible
--   client                       the client itself sends the event while handling that input
--   pressWindow                  seconds in which the event may follow the press (default 3)
--   learn                        remember what was clicked or cast before this event
--   instance                     only happens in instances, where no key press is needed
--   single                       the game can send the event twice at once; count it once
-- Entries without events are fired from Blabber.lua (clicks and hooked functions),
-- while the game is still handling the key press or click that caused them.
local _, ns = ...

-- Many values are "secret" to addons on this client while in combat or in
-- instances: comparing, indexing or matching them raises an error. Read()
-- turns those into nil so the rest of the code can treat them as unknown.
local function Read(value)
    if type(issecretvalue) == "function" and issecretvalue(value) then return nil end
    return value
end
ns.Read = Read

-- Calls an API function that may not exist on every client build.
local function Call(func, ...)
    if type(func) ~= "function" then return nil end
    return Read((func(...)))
end
ns.Call = Call

local function SpellName(spellID)
    spellID = Read(spellID)
    if not spellID then return nil end
    if C_Spell and C_Spell.GetSpellName then return Call(C_Spell.GetSpellName, spellID) end
    return Call(GetSpellInfo, spellID)
end
ns.SpellName = SpellName

local function QuestTitle(questID)
    if not questID or not C_QuestLog then return nil end
    return Call(C_QuestLog.GetTitleForQuestID, questID)
end

-- Turns a localized format such as "You receive loot: %s." into a pattern.
local function FormatToPattern(text)
    text = text:gsub("%%%d*%$?s", "\1"):gsub("%%%d*%$?d", "\2")
    text = text:gsub("[%^%$%(%)%%%.%[%]%*%+%-%?]", "%%%0")
    text = text:gsub("\1", "(.+)"):gsub("\2", "%%d+")
    return "^" .. text .. "$"
end

local function MatchesFormat(text, ...)
    if type(text) ~= "string" then return nil end
    for i = 1, select("#", ...) do
        local fmt = _G[(select(i, ...))]
        if type(fmt) == "string" then
            local found = text:match(FormatToPattern(fmt))
            if found then return found end
        end
    end
    return nil
end

-- Returns name and quality of an item the player looted or was given.
local function LootedItem(message)
    if not MatchesFormat(message, "LOOT_ITEM_SELF_MULTIPLE", "LOOT_ITEM_SELF",
        "LOOT_ITEM_PUSHED_SELF_MULTIPLE", "LOOT_ITEM_PUSHED_SELF") then return nil end
    local item, name = message:match("|H(item:[^|]+)|h%[(.-)%]|h")
    if not item then return nil end
    local quality = C_Item and Call(C_Item.GetItemQualityByID, item)
    return name, quality
end

local function LootTest(minimum, maximum)
    return function(_, _, message)
        local name, quality = LootedItem(message)
        if not name then return false end
        if minimum and (not quality or quality < minimum or quality > maximum) then return false end
        return true, name
    end
end

local function FromOthers(_, _, message, ...)
    -- After the message, the sender's GUID is argument 12 of CHAT_MSG events.
    local guid = select(11, ...)
    if not message or not guid or guid == Call(UnitGUID, "player") then return false end
    return true, message
end

local function FirstArgument(_, _, value) return true, value end

local function TargetTest(check)
    return function()
        if not Call(UnitExists, "target") or not check() then return false end
        return true, Call(UnitName, "target")
    end
end

local function TargetClassification(...)
    local class = Call(UnitClassification, "target")
    for i = 1, select("#", ...) do
        if class == select(i, ...) then return true end
    end
    return false
end

-- For events that also fire without a change, such as when logging in.
-- The first known name is only remembered; leaving to a nameless area is ignored.
local function PlaceTest(getName)
    return function(def)
        local name, last = Call(_G[getName]), def.last
        if name == "" then name = nil end
        def.last = name or last
        return name ~= nil and last ~= nil and name ~= last, name
    end
end

local function PlaceSync(getName)
    return function(def)
        local name = Call(_G[getName])
        if def.last == nil and name ~= "" then def.last = name end
    end
end

local function ErrorTest(globalName)
    return function(_, _, _, message)
        return message ~= nil and message == _G[globalName]
    end
end

ns.CATEGORIES = {
    "Gathering & looting", "Combat", "Death", "Spells & movement", "Items",
    "Progress", "Quests", "Town", "Social", "World",
}

ns.EVENTS = {
    -- Gathering & looting -------------------------------------------------
    { key = "corpse", category = "Gathering & looting", label = "Loot a corpse",
      desc = "You right-click a lootable corpse or use the interact key on it. Rolls only once per corpse.",
      filter = "Creature name", chance = 33, cooldown = 0, phrases = ns.CORPSE_PHRASES },
    { key = "mining", category = "Gathering & looting", label = "Mine a vein or deposit",
      desc = "You click a mining node that you are able to mine.",
      filter = "Node name", chance = 100, cooldown = 20, phrases = ns.MINING_PHRASES },
    { key = "herb", category = "Gathering & looting", label = "Gather a herb",
      desc = "You click a herb that you are able to pick.",
      filter = "Herb name", chance = 100, cooldown = 20, phrases = ns.HERB_PHRASES },
    { key = "chest", category = "Gathering & looting", label = "Open a chest or container",
      desc = "You click a chest, barrel, crate, cache, coffer or container.",
      filter = "Object name", chance = 100, cooldown = 20, phrases = ns.CONTAINER_PHRASES },
    { key = "skinning", category = "Gathering & looting", label = "Skin a creature",
      desc = "You start skinning a creature, by click or with the interact key.",
      filter = "Creature name", chance = 100, cooldown = 20, phrases = ns.SKINNING_PHRASES },
    { key = "fishing", category = "Gathering & looting", label = "Cast a fishing line",
      press = true,
      desc = "You start fishing.", unitEvents = { "UNIT_SPELLCAST_CHANNEL_START" },
      test = function(_, _, _, _, spellID)
          local name = SpellName(spellID)
          return name ~= nil and name == SpellName(7620)
      end,
      phrases = { "Here, fishy fishy!", "Any minute now...", "This is the life." } },
    { key = "loot_window", category = "Gathering & looting", label = "Loot window opens",
      press = "Works for corpses and known containers.",
      desc = "Any loot window opens.", events = { "LOOT_OPENED" }, chance = 25,
      phrases = { "Ooh, what's this?", "Mine now!", "Let's have a look." } },
    { key = "loot_item", category = "Gathering & looting", label = "Receive an item (any)",
      desc = "You loot or are given an item. Use the filter to pick specific items.",
      events = { "CHAT_MSG_LOOT" }, filter = "Item name", chance = 20, test = LootTest(),
      phrases = { "Into the bag you go!", "I could use this.", "Finders keepers!" } },
    { key = "loot_poor", category = "Gathering & looting", label = "Receive a poor item",
      desc = "You receive a grey item.", events = { "CHAT_MSG_LOOT" }, filter = "Item name",
      chance = 20, test = LootTest(0, 0),
      phrases = { "Junk. Lovely.", "Someone will buy this, surely.", "Vendor food." } },
    { key = "loot_uncommon", category = "Gathering & looting", label = "Receive an uncommon item",
      desc = "You receive a green item.", events = { "CHAT_MSG_LOOT" }, filter = "Item name",
      test = LootTest(2, 2),
      phrases = { "Green is my colour!", "Not bad at all.", "That's an upgrade! Maybe." } },
    { key = "loot_rare", category = "Gathering & looting", label = "Receive a rare item",
      desc = "You receive a blue item.", events = { "CHAT_MSG_LOOT" }, filter = "Item name",
      chance = 100, test = LootTest(3, 3),
      phrases = { "Ooh, blue!", "Today is a good day!", "Now we're talking!" } },
    { key = "loot_epic", category = "Gathering & looting", label = "Receive an epic item",
      desc = "You receive an item of epic quality or better.", events = { "CHAT_MSG_LOOT" },
      filter = "Item name", chance = 100, cooldown = 0, test = LootTest(4, 99),
      phrases = { "EPIC!", "Is that... purple?!", "Nobody touch it, it's mine!" } },
    { key = "loot_money", category = "Gathering & looting", label = "Loot money",
      desc = "You loot coins.", events = { "CHAT_MSG_MONEY" }, chance = 20,
      phrases = { "Ka-ching!", "Every copper counts!", "One step closer to a mount." } },
    { key = "loot_roll", category = "Gathering & looting", label = "Group loot roll starts",
      single = true,
      desc = "A need or greed roll window appears.", events = { "START_LOOT_ROLL" },
      phrases = { "Come on, lucky dice!", "I need this. Emotionally.", "Big roll incoming!" } },
    { key = "loot_roll_won", category = "Gathering & looting", label = "Win a loot roll",
      desc = "You win a group loot roll.", events = { "LOOT_ITEM_ROLL_WON" }, chance = 100,
      phrases = { "Winner winner!", "The dice love me!", "Better luck next time, folks!" } },

    -- Combat --------------------------------------------------------------
    { key = "combat_enter", category = "Combat", label = "Enter combat",
      desc = "You enter combat.", events = { "PLAYER_REGEN_DISABLED" }, chance = 25, cooldown = 60,
      phrases = { "Have at you!", "You picked the wrong fight!", "Here we go!" } },
    { key = "combat_leave", category = "Combat", label = "Leave combat",
      desc = "You leave combat alive.", events = { "PLAYER_REGEN_ENABLED" }, chance = 25, cooldown = 60,
      test = function() return not Call(UnitIsDeadOrGhost, "player") end,
      phrases = { "Too easy!", "Is that all?", "Phew, that was close." } },
    { key = "kill", category = "Combat", label = "Land a killing blow",
      desc = "You or your pet land a killing blow. Not detectable inside most instances.",
      events = { "PARTY_KILL" }, filter = "Creature name (while targeted)", chance = 20,
      test = function(_, _, attacker, victim)
          if not attacker or (attacker ~= Call(UnitGUID, "player") and attacker ~= Call(UnitGUID, "pet")) then
              return false
          end
          if victim and victim == Call(UnitGUID, "target") then
              return true, Call(UnitName, "target")
          end
          return true
      end,
      phrases = { "And stay down!", "Next!", "Nothing personal." } },
    { key = "auto_attack", category = "Combat", label = "Start auto-attacking",
      press = "Not possible when the attack only starts once you are in range.", client = true,
      desc = "You start attacking in melee.", events = { "PLAYER_ENTER_COMBAT" }, chance = 15, cooldown = 60,
      phrases = { "Take that!", "Bonk!", "Hit first, think later!" } },
    { key = "pet_attack", category = "Combat", label = "Pet starts attacking",
      press = "Not possible when your pet attacks on its own.",
      desc = "Your pet attacks something.", events = { "PET_ATTACK_START" }, chance = 20, cooldown = 60,
      phrases = { "Get 'em!", "Sic 'em!", "Good boy, bite!" } },
    { key = "interrupted", category = "Combat", label = "Your cast is interrupted",
      press = "Only possible when you cancel the cast by moving, not when an enemy interrupts it.", client = true,
      desc = "One of your casts is interrupted, also by moving.",
      unitEvents = { "UNIT_SPELLCAST_INTERRUPTED" }, filter = "Spell name", chance = 25,
      test = function(def, _, _, castGUID, spellID)
          -- The game reports the same interrupted cast several times.
          if castGUID and castGUID == def.last then return false end
          def.last = castGUID
          return true, SpellName(spellID)
      end,
      phrases = { "Hey, I was casting that!", "Rude!", "Where was I?" } },
    { key = "loss_of_control", category = "Combat", label = "Lose control of your character",
      single = true,
      desc = "You are stunned, feared, rooted, silenced or similar.",
      unitEvents = { "LOSS_OF_CONTROL_ADDED" },
      phrases = { "I can't move!", "That's just unfair!", "Little help here?" } },
    { key = "boss_start", category = "Combat", label = "Boss fight starts",
      instance = true,
      channel = "SELF",
      warn = "The game blocks addon chat during boss fights, so this line is usually dropped. \"Only me\" always works.",
      desc = "A boss encounter begins.",
      events = { "ENCOUNTER_START" }, filter = "Boss name", chance = 100, cooldown = 60,
      test = function(_, _, _, name) return true, name end,
      phrases = { "This one looks big!", "Everybody ready? Too late!", "What could go wrong?" } },
    { key = "boss_kill", category = "Combat", label = "Boss defeated",
      instance = true,
      channel = "GROUP",
      desc = "A boss encounter ends in victory.", events = { "ENCOUNTER_END" }, filter = "Boss name",
      chance = 100, cooldown = 0,
      test = function(_, _, _, name, _, _, success) return success == 1 or success == true, name end,
      phrases = { "Down goes the big one!", "Loot time!", "All in a day's work!" } },
    { key = "boss_wipe", category = "Combat", label = "Boss fight lost",
      instance = true,
      channel = "GROUP",
      warnNearby = "You are usually dead when this happens, and the dead cannot use this channel.",
      desc = "A boss encounter ends without a kill.", events = { "ENCOUNTER_END" }, filter = "Boss name",
      chance = 100, cooldown = 60,
      test = function(_, _, _, name, _, _, success) return success == 0 or success == false, name end,
      phrases = { "We almost had it!", "Practice makes perfect.", "Whose idea was this?" } },

    -- Death ---------------------------------------------------------------
    { key = "death", category = "Death", label = "Die",
      dead = true, channel = "GROUP",
      desc = "You die.", events = { "PLAYER_DEAD" }, chance = 100,
      phrases = { "Tell my bags I love them...", "I meant to do that.", "Ow." } },
    { key = "release", category = "Death", label = "Release your spirit",
      dead = true, channel = "GROUP", loading = true,
      desc = "You release to the graveyard.", events = { "PLAYER_DEAD", "PLAYER_ALIVE" },
      sync = function(def) def.last = Call(UnitIsDead, "player") and not Call(UnitIsGhost, "player") end,
      test = function(def, event)
          if event == "PLAYER_DEAD" then def.last = true return false end
          local released = def.last and Call(UnitIsGhost, "player")
          def.last = false
          return released
      end,
      phrases = { "Time for a long walk.", "Boo!", "Now where did I leave my body?" } },
    { key = "resurrected", category = "Death", label = "Come back to life",
      settles = true, loading = true,
      desc = "You are resurrected or recover your corpse.",
      events = { "PLAYER_DEAD", "PLAYER_ALIVE", "PLAYER_UNGHOST" }, chance = 100,
      sync = function(def) def.last = Call(UnitIsDeadOrGhost, "player") end,
      test = function(def, event)
          if event == "PLAYER_DEAD" then def.last = true return false end
          if event == "PLAYER_ALIVE" and (not def.last or Call(UnitIsDeadOrGhost, "player")) then return false end
          def.last = false
          return true
      end,
      phrases = { "I'm back!", "Did you miss me?", "Let's never do that again." } },
    { key = "res_offer", category = "Death", label = "Someone offers to resurrect you",
      dead = true, channel = "GROUP",
      desc = "You receive a resurrection offer.", events = { "RESURRECT_REQUEST" }, filter = "Player name",
      chance = 100, test = FirstArgument,
      phrases = { "You're a lifesaver!", "Bless you!", "I owe you one!" } },

    -- Spells & movement ---------------------------------------------------
    { key = "spell_cast", category = "Spells & movement", label = "Cast a spell or ability",
      press = "Spells with a cast time finish on their own, so only instant and channeled ones are said directly.",
      desc = "You use a spell or ability. A filter is strongly recommended.",
      unitEvents = { "UNIT_SPELLCAST_SUCCEEDED" }, filter = "Spell name", chance = 10,
      test = function(_, _, _, _, spellID) return true, SpellName(spellID), spellID end,
      phrases = { "Behold!", "Ta-da!", "I've been practising that one." } },
    { key = "spell_start", category = "Spells & movement", label = "Begin casting a spell",
      press = true,
      desc = "You start a spell that has a cast time.", unitEvents = { "UNIT_SPELLCAST_START" },
      filter = "Spell name", chance = 10,
      test = function(_, _, _, _, spellID) return true, SpellName(spellID), spellID end,
      phrases = { "Wait for it...", "Abracadabra...", "Stand back!" } },
    { key = "hearthstone", category = "Spells & movement", label = "Use your Hearthstone",
      press = true,
      desc = "You start casting Hearthstone.", unitEvents = { "UNIT_SPELLCAST_START" }, chance = 100,
      test = function(_, _, _, _, spellID) return spellID == 8690 end,
      phrases = { "Home time!", "There's no place like home.", "My bed is calling." } },
    { key = "mount", category = "Spells & movement", label = "Mount up",
      press = "Said when you start summoning. Each mount is learned the first time you use it.", learn = "spell", pressWindow = 10,
      desc = "You get on a mount.", events = { "PLAYER_MOUNT_DISPLAY_CHANGED" },
      state = function() return Call(IsMounted) and true or false end, want = true,
      phrases = { "Giddy up!", "Onwards!", "My feet thank you." } },
    { key = "dismount", category = "Spells & movement", label = "Dismount",
      press = "Not possible when something else dismounts you.",
      desc = "You get off your mount.", events = { "PLAYER_MOUNT_DISPLAY_CHANGED" }, chance = 25,
      state = function() return Call(IsMounted) and true or false end, want = false,
      phrases = { "Good ride!", "Stay here. Or vanish, whatever.", "My poor backside." } },
    { key = "stealth", category = "Spells & movement", label = "Enter stealth",
      press = true,
      desc = "You enter stealth.", events = { "UPDATE_STEALTH" }, chance = 25,
      state = function() return Call(IsStealthed) and true or false end, want = true,
      phrases = { "You can't see me!", "Shh...", "I was never here." } },
    { key = "shapeshift", category = "Spells & movement", label = "Change form or stance",
      press = true,
      desc = "You switch to another form, stance or aura.", events = { "UPDATE_SHAPESHIFT_FORM" }, chance = 15,
      sync = function(def) def.last = Call(GetShapeshiftForm) end,
      test = function(def)
          local form, last = Call(GetShapeshiftForm), def.last
          def.last = form
          return form ~= nil and last ~= nil and form ~= last and form > 0
      end,
      phrases = { "New look!", "How do I look?", "Time for a change." } },
    { key = "jump", category = "Spells & movement", label = "Jump",
      desc = "You press the jump key.", chance = 5, cooldown = 60,
      phrases = { "Boing!", "Wheee!", "Hop!" } },
    { key = "move_start", category = "Spells & movement", label = "Start moving",
      press = true,
      desc = "You start moving.", events = { "PLAYER_STARTED_MOVING" }, chance = 5, cooldown = 120,
      phrases = { "Off we go!", "Adventure awaits!", "Left foot, right foot..." } },
    { key = "move_stop", category = "Spells & movement", label = "Stop moving",
      press = "Not possible when something else stops you.", client = true,
      desc = "You stop moving.", events = { "PLAYER_STOPPED_MOVING" }, chance = 5, cooldown = 120,
      phrases = { "Let's rest a moment.", "Are we there yet?", "Nice view." } },

    -- Items ---------------------------------------------------------------
    { key = "equip", category = "Items", label = "Equip an item",
      press = "Works when you right-click or equip an item, not when you drag it.",
      desc = "You put on a piece of equipment.", events = { "PLAYER_EQUIPMENT_CHANGED" },
      test = function(_, _, slot)
          return slot ~= nil and slot >= 1 and slot <= 19 and Call(GetInventoryItemID, "player", slot) ~= nil
      end,
      phrases = { "Fits like a glove!", "Fashion first!", "Does this match my boots?" } },
    { key = "broken", category = "Items", label = "Equipment breaks",
      desc = "A piece of your equipment reaches zero durability.", chance = 100, cooldown = 60,
      events = { "UPDATE_INVENTORY_DURABILITY" }, want = true,
      state = function()
          for slot = 1, 18 do
              if Call(GetInventoryItemDurability, slot) == 0 then return true end
          end
          return false
      end,
      phrases = { "That didn't sound good.", "I need a blacksmith!", "They don't make them like they used to." } },
    { key = "bags_full", category = "Items", label = "Inventory is full",
      desc = "You get the \"Inventory is full\" error.", events = { "UI_ERROR_MESSAGE" },
      chance = 100, cooldown = 60, test = ErrorTest("ERR_INV_FULL"),
      phrases = { "No more room!", "I need bigger bags.", "Why do I carry all this junk?" } },
    { key = "craft", category = "Items", label = "Craft an item",
      press = "Said when you start crafting. Further items of the same batch finish on their own.", pressWindow = 15,
      desc = "You create an item with a profession.", events = { "CHAT_MSG_LOOT" }, filter = "Item name",
      chance = 25,
      test = function(_, _, message)
          if not MatchesFormat(message, "LOOT_ITEM_CREATED_SELF_MULTIPLE", "LOOT_ITEM_CREATED_SELF") then
              return false
          end
          return true, message:match("|h%[(.-)%]|h")
      end,
      phrases = { "Handmade with love!", "A masterpiece!", "I made this!" } },
    { key = "delete_item", category = "Items", label = "Destroy an item",
      press = true,
      desc = "You confirm destroying an item.",
      filter = "Item name",
      phrases = { "Goodbye, old friend.", "I won't miss this.", "Are we sure about this?" } },

    -- Progress ------------------------------------------------------------
    { key = "level_up", category = "Progress", label = "Level up",
      desc = "You gain a level.", events = { "PLAYER_LEVEL_UP" }, chance = 100, cooldown = 0,
      phrases = { "Ding!", "I feel stronger already!", "Level up!" } },
    { key = "xp", category = "Progress", label = "Gain experience",
      desc = "You gain experience.", events = { "CHAT_MSG_COMBAT_XP_GAIN" }, chance = 5, cooldown = 120,
      phrases = { "I'm learning!", "Every bit helps.", "Closer to the next level!" } },
    { key = "skill_up", category = "Progress", label = "Skill increases",
      desc = "A weapon or profession skill improves.", events = { "CHAT_MSG_SKILL" }, filter = "Skill name",
      chance = 25, test = FirstArgument,
      phrases = { "I'm getting good at this!", "Practice pays off!", "Skills!" } },
    { key = "reputation", category = "Progress", label = "Reputation changes",
      desc = "Your standing with a faction changes.", events = { "CHAT_MSG_COMBAT_FACTION_CHANGE" },
      filter = "Faction name", chance = 10, cooldown = 60, test = FirstArgument,
      phrases = { "I think they like me!", "Making friends!", "Word gets around." } },
    { key = "honor", category = "Progress", label = "Gain honor",
      desc = "You gain honor.", events = { "CHAT_MSG_COMBAT_HONOR_GAIN" }, chance = 25,
      phrases = { "For glory!", "How honourable!", "Fair fight, I swear." } },
    { key = "achievement", category = "Progress", label = "Earn an achievement",
      desc = "You earn an achievement.", events = { "ACHIEVEMENT_EARNED" }, chance = 100,
      test = function(_, _, _, alreadyEarned) return not alreadyEarned end, -- by another character
      phrases = { "Achievement unlocked!", "Look at me go!", "One for the books!" } },
    { key = "learn_spell", category = "Progress", label = "Learn a spell",
      press = "Works at trainers.",
      desc = "You learn a new spell or ability.", events = { "LEARNED_SPELL_IN_SKILL_LINE" }, filter = "Spell name",
      test = function(_, _, spellID) return true, SpellName(spellID) end,
      phrases = { "I know a new trick!", "Can't wait to try this.", "Knowledge is power!" } },
    { key = "learn_recipe", category = "Progress", label = "Learn a recipe",
      press = "Works at trainers.",
      desc = "You learn a new profession recipe.", events = { "NEW_RECIPE_LEARNED" },
      phrases = { "So that's how it's made!", "A new recipe!", "Time to get crafting." } },

    -- Quests --------------------------------------------------------------
    { key = "quest_accept", category = "Quests", label = "Accept a quest",
      press = true,
      desc = "You accept a quest.", events = { "QUEST_ACCEPTED" }, filter = "Quest title",
      -- Some client versions send the quest log index before the quest ID.
      test = function(_, _, first, second) return true, QuestTitle(second or first) end,
      phrases = { "Consider it done!", "I'm on it!", "Sounds dangerous. I'm in!" } },
    { key = "quest_progress", category = "Quests", label = "Quest objective progress",
      desc = "You make progress on a quest objective.", events = { "QUEST_WATCH_UPDATE" }, filter = "Quest title",
      chance = 15, test = function(_, _, questID) return true, QuestTitle(questID) end,
      phrases = { "One more down!", "Getting there!", "How many more of these?" } },
    { key = "quest_reward", category = "Quests", label = "Quest reward window opens",
      press = "Works when you pick the finished quest from a list or press Continue.",
      desc = "You talk to an NPC to hand in a finished quest.", events = { "QUEST_COMPLETE" }, chance = 25,
      phrases = { "Payment time!", "All done, as promised.", "What do I get?" } },
    { key = "quest_turnin", category = "Quests", label = "Turn in a quest",
      press = true,
      desc = "You complete a quest.", events = { "QUEST_TURNED_IN" }, filter = "Quest title",
      test = function(_, _, questID) return true, QuestTitle(questID) end,
      phrases = { "Job done!", "Another satisfied customer!", "Pleasure doing business!" } },
    { key = "quest_abandon", category = "Quests", label = "Abandon a quest",
      desc = "You abandon a quest.",
      phrases = { "Not worth it.", "Someone else can do that.", "I have better things to do." } },

    -- Town ----------------------------------------------------------------
    { key = "merchant_open", category = "Town", label = "Talk to a vendor",
      press = "Each NPC or object is learned the first time you use it.", learn = "world",
      desc = "A vendor window opens.", events = { "MERCHANT_SHOW" }, chance = 25, cooldown = 60,
      phrases = { "What are you selling?", "I have some fine junk for you.", "Any discounts?" } },
    { key = "merchant_close", category = "Town", label = "Leave a vendor",
      press = "Not possible when the window closes because you walked away.", client = true,
      single = true,
      desc = "A vendor window closes.", events = { "MERCHANT_CLOSED" }, chance = 15, cooldown = 60,
      phrases = { "Pleasure doing business!", "Keep the change!", "Until next time!" } },
    { key = "bank", category = "Town", label = "Open the bank",
      press = "Each NPC or object is learned the first time you use it.", learn = "world",
      desc = "Your bank opens.", events = { "BANKFRAME_OPENED" }, chance = 25, cooldown = 60,
      phrases = { "Is my gold still there?", "One more thing for the hoard.", "Don't lose it." } },
    { key = "auction", category = "Town", label = "Open the auction house",
      press = "Each NPC or object is learned the first time you use it.", learn = "world",
      desc = "The auction house opens.", events = { "AUCTION_HOUSE_SHOW" }, chance = 25, cooldown = 60,
      phrases = { "Buy low, sell high!", "Who prices these things?", "Bargain time!" } },
    { key = "mailbox", category = "Town", label = "Open a mailbox",
      press = "Each NPC or object is learned the first time you use it.", learn = "world",
      desc = "A mailbox opens.", events = { "MAIL_SHOW" }, chance = 25, cooldown = 60,
      phrases = { "Any mail for me?", "Please, no bills.", "Fan mail, no doubt." } },
    { key = "new_mail", category = "Town", label = "New mail arrives",
      desc = "The new mail icon appears.", events = { "UPDATE_PENDING_MAIL" }, cooldown = 60,
      state = function() return Call(HasNewMail) and true or false end, want = true,
      phrases = { "You've got mail! Well, I have.", "Ooh, a letter!", "Someone remembered me!" } },
    { key = "trainer", category = "Town", label = "Talk to a trainer",
      press = "Each NPC or object is learned the first time you use it.", learn = "world",
      desc = "A trainer window opens.", events = { "TRAINER_SHOW" }, chance = 25, cooldown = 60,
      phrases = { "Teach me!", "How much?!", "I'm ready to learn." } },
    { key = "stable", category = "Town", label = "Visit a stable master",
      press = "Each NPC or object is learned the first time you use it.", learn = "world",
      desc = "The stable opens.", events = { "PET_STABLE_SHOW" }, chance = 25, cooldown = 60,
      phrases = { "Who's a good boy?", "Take good care of them!", "Smells like home." } },
    { key = "gossip", category = "Town", label = "Talk to an NPC",
      press = "Each NPC or object is learned the first time you use it.", learn = "world",
      desc = "An NPC conversation window opens.", events = { "GOSSIP_SHOW" }, filter = "NPC name",
      chance = 10, cooldown = 60, test = function() return true, Call(UnitName, "npc") end,
      phrases = { "Hello there!", "Nice weather, isn't it?", "Got a minute?" } },
    { key = "flight_map", category = "Town", label = "Open the flight map",
      press = "Each NPC or object is learned the first time you use it.", learn = "world",
      desc = "You talk to a flight master.", events = { "TAXIMAP_OPENED" }, chance = 25, cooldown = 60,
      phrases = { "Where to?", "One ticket, please!", "Is this thing safe?" } },
    { key = "rest_enter", category = "Town", label = "Enter a rest area",
      desc = "You enter an inn or city.", events = { "PLAYER_UPDATE_RESTING" }, chance = 25, cooldown = 120,
      state = function() return Call(IsResting) and true or false end, want = true,
      phrases = { "Ah, civilisation!", "A drink, please!", "Time to put my feet up." } },
    { key = "rest_leave", category = "Town", label = "Leave a rest area",
      desc = "You leave an inn or city.", events = { "PLAYER_UPDATE_RESTING" }, chance = 25, cooldown = 120,
      state = function() return Call(IsResting) and true or false end, want = false,
      phrases = { "Back on the road!", "Enough rest!", "Adventure time!" } },

    -- Social --------------------------------------------------------------
    { key = "emote", category = "Social", label = "Use an emote",
      desc = "You perform an emote. Filter by its main name, e.g. lick, dance, wave. Separate several with commas.",
      filter = "Emote name", exact = true, chance = 100, cooldown = 0,
      phrases = { "How's that?", "I meant that.", "Just expressing myself!" } },
    { key = "emote_seen", category = "Social", label = "Someone nearby emotes",
      desc = "You see another player's emote.", events = { "CHAT_MSG_TEXT_EMOTE" }, filter = "Emote text",
      chance = 20, cooldown = 60, test = FromOthers,
      phrases = { "Right back at you!", "How charming!", "I saw that!" } },
    { key = "heard_say", category = "Social", label = "Someone nearby says something",
      desc = "You hear another player /say something. A filter is recommended.", events = { "CHAT_MSG_SAY" },
      filter = "Text", chance = 10, cooldown = 120, test = FromOthers,
      phrases = { "Couldn't agree more.", "You don't say!", "Is that so?" } },
    { key = "whisper", category = "Social", label = "Receive a whisper",
      desc = "Another player whispers to you. The reaction is spoken aloud with /say.",
      events = { "CHAT_MSG_WHISPER" }, filter = "Text", chance = 20, cooldown = 120, test = FromOthers,
      phrases = { "I'm hearing voices again.", "Who's there?", "Secrets, secrets..." } },
    { key = "group_invite", category = "Social", label = "Get invited to a group",
      ungrouped = true,
      desc = "Someone invites you to a group.", events = { "PARTY_INVITE_REQUEST" }, filter = "Player name",
      test = FirstArgument, phrases = { "Popular today!", "You need my help?", "Friends!" } },
    { key = "group_join", category = "Social", label = "Join a group",
      press = "Not possible when someone accepts your invitation.",
      channel = "GROUP", settles = true, single = true,
      desc = "You join a group.", events = { "GROUP_JOINED" }, chance = 100,
      phrases = { "Hello everyone!", "The cavalry is here!", "Team!" } },
    { key = "group_leave", category = "Social", label = "Leave a group",
      press = "Not possible when you are removed.",
      ungrouped = true, single = true,
      desc = "You leave a group.", events = { "GROUP_LEFT" },
      phrases = { "It's been fun!", "Solo again.", "Farewell, friends!" } },
    { key = "member_join", category = "Social", label = "Someone joins your group",
      channel = "GROUP",
      desc = "Your group grows by at least one member.", events = { "GROUP_ROSTER_UPDATE" },
      sync = function(def) def.last = Call(GetNumGroupMembers) end,
      test = function(def)
          local count, last = Call(GetNumGroupMembers), def.last
          def.last = count
          return count ~= nil and last ~= nil and last > 0 and count > last
      end,
      phrases = { "Welcome aboard!", "The more the merrier!", "Fresh meat! I mean, welcome!" } },
    { key = "ready_check", category = "Social", label = "Ready check",
      channel = "GROUP",
      desc = "A ready check starts.", events = { "READY_CHECK" }, cooldown = 60,
      phrases = { "Born ready!", "Give me a second...", "Ready-ish!" } },
    { key = "summon", category = "Social", label = "Get summoned",
      desc = "You receive a summon.", events = { "CONFIRM_SUMMON" }, chance = 100,
      phrases = { "Beam me up!", "Free travel!", "Who dares summon me?" } },
    { key = "trade", category = "Social", label = "Trade window opens",
      press = "Works when you open the trade, not when the other player does.",
      desc = "You start trading with a player.", events = { "TRADE_SHOW" },
      phrases = { "Let's make a deal!", "What have you got?", "No refunds!" } },
    { key = "duel_request", category = "Social", label = "Get challenged to a duel",
      desc = "Someone challenges you to a duel.", events = { "DUEL_REQUESTED" }, filter = "Player name",
      chance = 100, test = FirstArgument,
      phrases = { "You dare?", "Prepare to lose!", "Are you sure about that?" } },
    { key = "duel_end", category = "Social", label = "Duel ends",
      desc = "A duel finishes, is declined or is cancelled.", events = { "DUEL_FINISHED" },
      phrases = { "Good fight!", "Best of three?", "I let you do that." } },
    { key = "follow", category = "Social", label = "Start following someone",
      press = true, client = true,
      desc = "You start following a player.", events = { "AUTOFOLLOW_BEGIN" }, filter = "Player name",
      test = FirstArgument, phrases = { "Lead the way!", "Right behind you!", "Don't walk off a cliff." } },

    -- World ---------------------------------------------------------------
    { key = "login", category = "World", label = "Log in",
      settles = true, loading = true,
      desc = "You enter the world with your character.", events = { "PLAYER_ENTERING_WORLD" }, chance = 100,
      test = function(_, _, isLogin) return isLogin == true end,
      phrases = { "Good to be back!", "Hello, world!", "Where was I?" } },
    { key = "instance", category = "World", label = "Enter an instance",
      instance = true,
      settles = true, loading = true,
      desc = "You enter a dungeon, raid or battleground.", events = { "PLAYER_ENTERING_WORLD" },
      filter = "Instance name", chance = 100,
      state = function() return Call(IsInInstance) and true or false end, want = true,
      subject = function() return Call(GetInstanceInfo) end,
      phrases = { "It's dark in here...", "Stick together!", "I smell treasure." } },
    { key = "zone", category = "World", label = "Enter a new zone",
      loading = true,
      desc = "You travel to another zone.", events = { "ZONE_CHANGED_NEW_AREA" }, filter = "Zone name",
      cooldown = 60, sync = PlaceSync("GetRealZoneText"), test = PlaceTest("GetRealZoneText"),
      phrases = { "A change of scenery!", "I've got a good feeling about this place.", "Are we lost?" } },
    { key = "subzone", category = "World", label = "Enter a new subzone",
      desc = "You enter a different area of a zone.", events = { "ZONE_CHANGED", "ZONE_CHANGED_INDOORS" },
      filter = "Subzone name", chance = 15, cooldown = 120,
      sync = PlaceSync("GetSubZoneText"), test = PlaceTest("GetSubZoneText"),
      phrases = { "What's this place?", "I could get used to this.", "Cosy!" } },
    { key = "discover", category = "World", label = "Discover a new area",
      desc = "You explore an area for the first time.", events = { "UI_INFO_MESSAGE" }, filter = "Area name",
      chance = 100,
      test = function(_, _, _, message)
          local area = MatchesFormat(message, "ERR_ZONE_EXPLORED_XP", "ERR_ZONE_EXPLORED")
          return area ~= nil, area
      end,
      phrases = { "Uncharted territory!", "I should draw a map.", "Never been here before!" } },
    { key = "taxi_start", category = "World", label = "Take off on a flight",
      press = true,
      desc = "You start a flight path.", events = { "PLAYER_CONTROL_LOST" }, chance = 100,
      test = function(def)
          -- The taxi state is only set a moment after control is lost.
          C_Timer.After(0.5, function()
              if Call(UnitOnTaxi, "player") then ns.Fire(def.key) end
          end)
          return false
      end,
      phrases = { "Up, up and away!", "Don't look down!", "I believe I can fly!" } },
    { key = "taxi_end", category = "World", label = "Land after a flight",
      desc = "A flight path ends.", events = { "PLAYER_CONTROL_LOST", "PLAYER_CONTROL_GAINED" }, chance = 100,
      sync = function(def) def.last = Call(UnitOnTaxi, "player") end,
      test = function(def, event)
          if event == "PLAYER_CONTROL_LOST" then
              C_Timer.After(0.5, function() def.last = Call(UnitOnTaxi, "player") end)
              return false
          end
          local landed = def.last
          def.last = false
          return landed
      end,
      phrases = { "Solid ground at last!", "I think I left my stomach up there.", "Smooth landing!" } },
    { key = "breath", category = "World", label = "Start holding your breath",
      desc = "The breath bar appears.", events = { "MIRROR_TIMER_START" }, cooldown = 60,
      test = function(_, _, timer) return timer == "BREATH" end,
      phrases = { "Blub blub!", "Hold your breath!", "I should have packed a snorkel." } },
    { key = "fatigue", category = "World", label = "Become fatigued at sea",
      desc = "The fatigue bar appears.", events = { "MIRROR_TIMER_START" }, chance = 100, cooldown = 60,
      test = function(_, _, timer) return timer == "EXHAUSTION" end,
      phrases = { "Too far, too far!", "Where's a boat when you need one?", "I regret this." } },
    { key = "target_any", category = "World", label = "Target something",
      press = "Not possible when the game changes your target on its own.", client = true,
      desc = "You select any target. Use the filter to react to specific names.",
      events = { "PLAYER_TARGET_CHANGED" }, filter = "Target name", chance = 5, cooldown = 60,
      test = TargetTest(function() return true end),
      phrases = { "I see you!", "Well, hello.", "What have we here?" } },
    { key = "target_player", category = "World", label = "Target another player",
      press = "Not possible when the game changes your target on its own.", client = true,
      desc = "You select another player.", events = { "PLAYER_TARGET_CHANGED" }, filter = "Player name",
      chance = 5, cooldown = 120,
      test = TargetTest(function()
          return Call(UnitIsPlayer, "target") and Call(UnitIsUnit, "target", "player") == false
      end),
      phrases = { "Nice outfit!", "Greetings, traveller!", "Do I know you?" } },
    { key = "target_elite", category = "World", label = "Target an elite or boss",
      press = "Not possible when the game changes your target on its own.", client = true,
      desc = "You select an elite enemy or world boss.", events = { "PLAYER_TARGET_CHANGED" },
      filter = "Target name", chance = 25, cooldown = 60,
      test = TargetTest(function() return TargetClassification("elite", "worldboss") end),
      phrases = { "That one looks tough.", "Maybe we should bring friends.", "I can take it. Probably." } },
    { key = "target_rare", category = "World", label = "Target a rare creature",
      press = "Not possible when the game changes your target on its own.", client = true,
      desc = "You select a rare or rare elite creature.", events = { "PLAYER_TARGET_CHANGED" },
      filter = "Target name", chance = 100, cooldown = 60,
      test = TargetTest(function() return TargetClassification("rare", "rareelite") end),
      phrases = { "Now that's rare!", "Jackpot!", "You don't see one of those every day!" } },
    { key = "afk", category = "World", label = "Return from being away",
      press = "Works when you return by moving.", ignoreAFK = true,
      desc = "Your AFK status ends.", events = { "PLAYER_FLAGS_CHANGED" }, chance = 100,
      state = function() return Call(UnitIsAFK, "player") and true or false end, want = false,
      phrases = { "I'm back!", "Did I miss anything?", "Just resting my eyes." } },
    { key = "screenshot", category = "World", label = "Take a screenshot",
      press = true,
      desc = "You take a screenshot.", events = { "SCREENSHOT_SUCCEEDED" },
      phrases = { "Say cheese!", "One for the album!", "Did you get my good side?" } },
}

ns.EVENT_BY_KEY = {}
for _, def in ipairs(ns.EVENTS) do ns.EVENT_BY_KEY[def.key] = def end

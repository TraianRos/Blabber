-- Blabber: options window. Left: configured events. Right: editor for the
-- selected event, or the list of events that can be added.
local _, ns = ...

local WIDTH, HEIGHT = 840, 640
local LIST_WIDTH, EDITOR_WIDTH = 250, 500
local ROW_HEIGHT = 24

local window
local selected          -- trigger shown in the editor
local adding = false    -- true while the event picker is shown
local RefreshAll        -- forward declaration

---------------------------------------------------------------------------
-- Widgets
---------------------------------------------------------------------------

local function Text(parent, template, text)
    local label = parent:CreateFontString(nil, "OVERLAY", template or "GameFontHighlightSmall")
    label:SetJustifyH("LEFT")
    if text then label:SetText(text) end
    return label
end

local function Tooltip(frame, title, body)
    frame:HookScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText(title, 1, 0.82, 0)
        GameTooltip:AddLine(body, 1, 1, 1, true)
        GameTooltip:Show()
    end)
    frame:HookScript("OnLeave", function() GameTooltip:Hide() end)
end

local function Button(parent, width, text, onClick)
    local button = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
    button:SetSize(width, 24)
    button:SetText(text)
    button:SetScript("OnClick", onClick)
    return button
end

local function CheckBox(parent, onChange)
    local box = CreateFrame("CheckButton", nil, parent, "UICheckButtonTemplate")
    box:SetSize(24, 24)
    box:SetScript("OnClick", function(self) onChange(self:GetChecked() and true or false) end)
    return box
end

local function TextBox(parent, width, onChange)
    local box = CreateFrame("EditBox", nil, parent, "InputBoxTemplate")
    box:SetSize(width, 20)
    box:SetAutoFocus(false)
    box:SetMaxBytes(256) -- chat messages hold up to 255 bytes
    box:SetScript("OnEnterPressed", box.ClearFocus)
    box:SetScript("OnEscapePressed", box.ClearFocus)
    box:SetScript("OnTextChanged", function(self, userInput)
        if userInput then onChange(self:GetText()) end
    end)
    return box
end

-- Valid numbers are saved while typing. Leaving the box shows the saved value.
local function NumberBox(parent, width, minimum, maximum, get, set)
    local box = TextBox(parent, width, function(text)
        local value = tonumber(text)
        if value then set(ns.Clamp(value, minimum, minimum, maximum)) end
    end)
    box:SetJustifyH("CENTER")
    function box:Load()
        local value = get()
        if value then
            self:SetText(tostring(value))
            self:SetCursorPosition(0)
        end
    end
    box:HookScript("OnEditFocusLost", box.Load)
    return box
end

local function ScrollList(parent, width)
    local scroll = CreateFrame("ScrollFrame", nil, parent, "UIPanelScrollFrameTemplate")
    local content = CreateFrame("Frame", nil, scroll)
    content:SetSize(width, 1)
    scroll:SetScrollChild(content)
    scroll.content, scroll.rows = content, {}

    -- Shows one row per entry, reusing rows made earlier.
    function scroll:Fill(count, create, update)
        for i = 1, math.max(count, #self.rows) do
            local row = self.rows[i]
            if i > count then
                row:Hide()
            else
                if not row then
                    row = create(content)
                    row:SetSize(width, ROW_HEIGHT)
                    row:SetPoint("TOPLEFT", content, "TOPLEFT", 0, -(i - 1) * ROW_HEIGHT)
                    self.rows[i] = row
                end
                update(row, i)
                row:Show()
            end
        end
        content:SetHeight(math.max(1, count * ROW_HEIGHT))
    end
    return scroll
end

-- Editing continues on the old trigger's data unless its boxes lose focus first.
local function ReleaseFocus()
    local focus = GetCurrentKeyBoardFocus and GetCurrentKeyBoardFocus()
    if focus and window.boxes[focus] then focus:ClearFocus() end
end

local function EventLabel(trigger)
    local def = ns.EVENT_BY_KEY[trigger.event]
    local label = def and def.label or ("Unknown: " .. trigger.event)
    if def and def.filter and ns.Trim(trigger.filter) ~= "" then
        label = label .. ": " .. trigger.filter
    end
    return label
end

local function Select(trigger)
    ReleaseFocus()
    selected, adding = trigger, false
    window.phrases:SetVerticalScroll(0)
    RefreshAll()
end

local KEY_MARK = "|cffffa040needs key|r"
local KEY_HELP = "This event does not come from a key press or click of yours. Outside instances the game then only allows say, yell and emote if you happen to press a key or click shortly afterwards. Group and guild channels do not need this."

local NOTE_COLORS = { error = "|cffff4d4d", warning = "|cffffa040", info = "|cff999999" }

-- Reason why a trigger can never speak, or nil.
local function TriggerProblem(trigger)
    local def = ns.EVENT_BY_KEY[trigger.event]
    if not def then return "This event is not known to this version of Blabber." end
    if not ns.IsAvailable(def) then return "Not available in this version of the game." end
    if ns.ChannelProblem(def, trigger.channel) then return (ns.ChannelNote(def, trigger.channel, trigger.holdTime)) end
    if ns.TotalWeight(trigger) <= 0 then return "It has no phrase with text and a weight above 0." end
    return nil
end

---------------------------------------------------------------------------
-- Left side: configured events
---------------------------------------------------------------------------

local function CreateTriggerRow(parent)
    local row = CreateFrame("Button", nil, parent)
    row:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
    row.selection = row:CreateTexture(nil, "BACKGROUND")
    row.selection:SetAllPoints()
    row.selection:SetColorTexture(1, 0.82, 0, 0.2)
    row.check = CheckBox(row, function(checked)
        row.trigger.enabled = checked
        ns.Refresh()
        RefreshAll()
    end)
    row.check:SetPoint("LEFT", 0, 0)
    row.label = Text(row, "GameFontHighlight")
    row.label:SetPoint("LEFT", row.check, "RIGHT", 4, 0)
    row.mark = Text(row, "GameFontHighlightSmall")
    row.mark:SetPoint("RIGHT", -4, 0)
    row.label:SetPoint("RIGHT", row.mark, "LEFT", -4, 0)
    row.label:SetWordWrap(false)
    row:SetScript("OnClick", function(self) Select(self.trigger) end)
    row:SetScript("OnEnter", function(self)
        local problem = TriggerProblem(self.trigger)
        if not problem and not self.needsKey then return end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        if problem then
            GameTooltip:SetText("This event cannot speak", 1, 0.3, 0.3)
        else
            GameTooltip:SetText("Needs a key press", 1, 0.63, 0.25)
        end
        GameTooltip:AddLine(problem or KEY_HELP, 1, 1, 1, true)
        GameTooltip:Show()
    end)
    row:SetScript("OnLeave", function() GameTooltip:Hide() end)
    return row
end

local function RefreshTriggers()
    local triggers = ns.db.triggers
    window.triggers:Fill(#triggers, CreateTriggerRow, function(row, i)
        local trigger = triggers[i]
        row.trigger = trigger
        row.check:SetChecked(trigger.enabled)
        row.label:SetText(EventLabel(trigger))
        local problem, def = TriggerProblem(trigger), ns.EVENT_BY_KEY[trigger.event]
        row.needsKey = not problem and ns.NeedsKeyPress(def, trigger.channel)
        row.mark:SetText(row.needsKey and KEY_MARK or "")
        row.selection:SetShown(trigger == selected and not adding)
        if problem then
            row.label:SetTextColor(1, 0.3, 0.3)
        elseif trigger.enabled and ns.db.enabled then
            row.label:SetTextColor(1, 1, 1)
        else
            row.label:SetTextColor(0.5, 0.5, 0.5)
        end
    end)
    window.noTriggers:SetShown(#triggers == 0)
end

---------------------------------------------------------------------------
-- Right side: editor
---------------------------------------------------------------------------

local function RefreshNote()
    local def = ns.EVENT_BY_KEY[selected.event]
    local text, severity = "", "info"
    if def then text, severity = ns.ChannelNote(def, selected.channel, selected.holdTime) end
    window.note:SetText(NOTE_COLORS[severity] .. text .. "|r")
    -- Lines sent directly by a click, and those only shown to you, never wait.
    local canWait = def ~= nil and (def.events or def.unitEvents) ~= nil and selected.channel ~= "SELF"
    for _, part in ipairs(window.holdParts) do part:SetShown(canWait) end
end

local function RefreshShares()
    for _, row in ipairs(window.phrases.rows) do
        if row:IsShown() then
            row.share:SetText(string.format("%.1f%%", ns.PhraseShare(selected, row.phrase)))
        end
    end
    local silent = ns.TotalWeight(selected) <= 0
    window.noPhrases:SetShown(silent)
    window.oddsHint:SetShown(not silent)
    RefreshTriggers()
end

local RefreshPhrases

local function CreatePhraseRow(parent)
    local row = CreateFrame("Frame", nil, parent)
    row.text = TextBox(row, 330, function(text)
        row.phrase.text = text
        RefreshShares()
    end)
    row.text:SetPoint("LEFT", 8, 0)
    row.weight = NumberBox(row, 45, 0, ns.MAX_WEIGHT,
        function() return row.phrase and row.phrase.weight end,
        function(value)
            row.phrase.weight = value
            RefreshShares()
        end)
    row.weight:SetPoint("LEFT", row.text, "RIGHT", 12, 0)
    row.share = Text(row, "GameFontHighlightSmall")
    row.share:SetPoint("LEFT", row.weight, "RIGHT", 8, 0)
    row.share:SetWidth(42)
    row.share:SetJustifyH("RIGHT")
    row.remove = Button(row, 22, "X", function()
        ReleaseFocus()
        for i, phrase in ipairs(selected.phrases) do
            if phrase == row.phrase then table.remove(selected.phrases, i) break end
        end
        RefreshPhrases()
    end)
    row.remove:SetHeight(20)
    row.remove:SetPoint("LEFT", row.share, "RIGHT", 8, 0)
    Tooltip(row.remove, "Remove phrase", "Deletes this phrase from the event.")
    window.boxes[row.text], window.boxes[row.weight] = true, true
    return row
end

RefreshPhrases = function()
    window.phrases:Fill(#selected.phrases, CreatePhraseRow, function(row, i)
        row.phrase = selected.phrases[i]
        row.text:SetText(row.phrase.text)
        row.text:SetCursorPosition(0)
        row.weight:Load()
    end)
    RefreshShares()
end

local function RefreshEditor()
    local def = ns.EVENT_BY_KEY[selected.event]
    window.eventTitle:SetText(def and def.label or selected.event)
    if not def then
        window.eventDesc:SetText("This event is not known to this version of Blabber.")
    elseif not ns.IsAvailable(def) then
        window.eventDesc:SetText("|cffff4d4dNot available in this version of the game.|r " .. def.desc)
    else
        window.eventDesc:SetText(def.desc)
    end
    window.chance:Load()
    window.cooldown:Load()
    window.holdTime:Load()
    window.channel:SetShown(def ~= nil)
    window.channelLabel:SetShown(def ~= nil)
    if def then window.channel:GenerateMenu() end
    RefreshNote()
    local hasFilter = def ~= nil and def.filter ~= nil
    window.filterLabel:SetShown(hasFilter)
    window.filter:SetShown(hasFilter)
    if hasFilter then
        window.filterLabel:SetText("Only for: " .. def.filter .. (def.exact and "" or " contains"))
        window.filter:SetText(selected.filter)
        window.filter:SetCursorPosition(0)
    end
    RefreshPhrases()
end

local function CreateEditor(parent)
    local editor = CreateFrame("Frame", nil, parent)

    window.eventTitle = Text(editor, "GameFontNormalLarge")
    window.eventTitle:SetPoint("TOPLEFT", 0, 0)
    window.eventDesc = Text(editor, "GameFontHighlightSmall")
    window.eventDesc:SetPoint("TOPLEFT", 0, -22)
    window.eventDesc:SetSize(EDITOR_WIDTH, 28)
    window.eventDesc:SetJustifyV("TOP")

    local chanceLabel = Text(editor, "GameFontNormal", "Chance to speak")
    chanceLabel:SetPoint("TOPLEFT", 0, -60)
    window.chance = NumberBox(editor, 50, 0, 100,
        function() return selected and selected.chance end,
        function(value) selected.chance = value end)
    window.chance:SetPoint("LEFT", chanceLabel, "RIGHT", 12, 0)
    Text(editor, "GameFontHighlight", "%"):SetPoint("LEFT", window.chance, "RIGHT", 4, 0)
    Tooltip(window.chance, "Chance to speak",
        "Rolled each time the event happens while it is not on cooldown. 100 always speaks, 0 never does. A failed roll does not start the cooldown.")

    local cooldownLabel = Text(editor, "GameFontNormal", "Cooldown")
    cooldownLabel:SetPoint("TOPLEFT", 250, -60)
    window.cooldown = NumberBox(editor, 60, 0, ns.MAX_COOLDOWN,
        function() return selected and selected.cooldown end,
        function(value) selected.cooldown = value end)
    window.cooldown:SetPoint("LEFT", cooldownLabel, "RIGHT", 12, 0)
    Text(editor, "GameFontHighlight", "seconds"):SetPoint("LEFT", window.cooldown, "RIGHT", 6, 0)
    Tooltip(window.cooldown, "Cooldown",
        "After speaking, this event stays silent for at least this long, whatever its chance.")

    window.channelLabel = Text(editor, "GameFontNormal", "Channel")
    window.channelLabel:SetPoint("TOPLEFT", 0, -92)
    window.channel = CreateFrame("DropdownButton", nil, editor, "WowStyle1DropdownTemplate")
    window.channel:SetPoint("LEFT", window.channelLabel, "RIGHT", 12, 0)
    window.channel:SetWidth(205)
    Tooltip(window.channel, "Channel",
        "For everyday use, it's recommended to keep this set to /say. Changing the channel is usually unnecessary unless you specifically want your messages sent somewhere else.")
    window.channel:SetupMenu(function(_, root)
        local def = selected and ns.EVENT_BY_KEY[selected.event]
        if not def then return end
        for _, channel in ipairs(ns.CHANNELS) do
            local problem = ns.ChannelProblem(def, channel.key)
            local radio = root:CreateRadio(
                channel.label .. (problem and " - " .. problem or ""),
                function() return selected ~= nil and selected.channel == channel.key end,
                function()
                    selected.channel = channel.key
                    RefreshNote()
                    RefreshTriggers()
                end)
            if problem then radio:SetEnabled(false) end
        end
    end)
    local holdLabel = Text(editor, "GameFontNormal", "Drop unsent after")
    holdLabel:SetPoint("TOPLEFT", 290, -92)
    window.holdTime = NumberBox(editor, 50, 0, ns.MAX_HOLD_TIME,
        function() return selected and selected.holdTime end,
        function(value)
            selected.holdTime = math.floor(value + 0.5)
            RefreshNote()
        end)
    window.holdTime:SetPoint("LEFT", holdLabel, "RIGHT", 12, 0)
    local holdUnit = Text(editor, "GameFontHighlight", "ms")
    holdUnit:SetPoint("LEFT", window.holdTime, "RIGHT", 6, 0)
    window.holdParts = { holdLabel, window.holdTime, holdUnit }
    Tooltip(window.holdTime, "Drop unsent line",
        "How long a line may wait when the game does not let it be sent at once: 0 to 1000 milliseconds. Outside instances, say, yell and emote wait for a key press or click. Any channel can be blocked briefly, for example right after a boss fight.")

    window.note = Text(editor, "GameFontHighlightSmall")
    window.note:SetPoint("TOPLEFT", 0, -112)
    window.note:SetSize(EDITOR_WIDTH, 26)

    window.filterLabel = Text(editor, "GameFontNormal")
    window.filterLabel:SetPoint("TOPLEFT", 0, -146)
    window.filter = TextBox(editor, 220, function(text)
        selected.filter = text
        RefreshTriggers()
    end)
    window.filter:SetPoint("LEFT", window.filterLabel, "RIGHT", 12, 0)
    Tooltip(window.filter, "Filter",
        "Optional. Leave empty to react every time. Separate alternatives with commas. Upper and lower case do not matter.")

    Text(editor, "GameFontNormal", "Phrases"):SetPoint("TOPLEFT", 4, -172)
    Text(editor, "GameFontNormal", "Weight"):SetPoint("TOPLEFT", 346, -172)
    Text(editor, "GameFontNormal", "Odds"):SetPoint("TOPLEFT", 412, -172)
    window.phrases = ScrollList(editor, 480)
    window.phrases:SetPoint("TOPLEFT", 0, -190)
    window.phrases:SetPoint("BOTTOMRIGHT", editor, "BOTTOMRIGHT", -26, 56)
    window.noPhrases = Text(editor, "GameFontHighlightSmall",
        "|cffff4d4dThis event stays silent: it needs a phrase with text and a weight above 0.|r")
    window.noPhrases:SetPoint("BOTTOMLEFT", 0, 34)
    window.oddsHint = Text(editor, "GameFontDisableSmall",
        "A phrase with weight 2 is picked twice as often as one with weight 1.")
    window.oddsHint:SetPoint("BOTTOMLEFT", 0, 34)

    Button(editor, 110, "Add phrase", function()
        ReleaseFocus()
        table.insert(selected.phrases, { text = "", weight = 1 })
        RefreshPhrases()
        window.phrases.rows[#selected.phrases].text:SetFocus()
        -- The scroll range is only updated on the next frame.
        C_Timer.After(0, function()
            window.phrases:SetVerticalScroll(window.phrases:GetVerticalScrollRange())
        end)
    end):SetPoint("BOTTOMLEFT", 0, 0)
    local preview = Button(editor, 110, "Preview", function()
        print("|cffffd100Blabber preview:|r " .. (ns.PickPhrase(selected) or "(nothing to say)"))
    end)
    preview:SetPoint("BOTTOMLEFT", 118, 0)
    Tooltip(preview, "Preview", "Picks a phrase using the odds above and shows it only to you.")
    Button(editor, 120, "Delete event", function()
        StaticPopup_Show("BLABBER_DELETE", EventLabel(selected), nil, selected)
    end):SetPoint("BOTTOMRIGHT", -4, 0)

    for _, box in ipairs({ window.chance, window.cooldown, window.holdTime, window.filter }) do window.boxes[box] = true end
    return editor
end

---------------------------------------------------------------------------
-- Right side: event picker
---------------------------------------------------------------------------

local function CreatePickerRow(parent)
    local row = CreateFrame("Button", nil, parent)
    row:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
    row.label = Text(row, "GameFontHighlight")
    row.label:SetPoint("LEFT", 6, 0)
    row.mark = Text(row, "GameFontHighlightSmall")
    row.mark:SetPoint("RIGHT", -8, 0)
    row:SetScript("OnClick", function(self)
        if self.def then Select(ns.AddTrigger(self.def.key)) end
    end)
    row:SetScript("OnEnter", function(self)
        if not self.def then return end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText(self.def.label, 1, 0.82, 0)
        GameTooltip:AddLine(self.def.desc, 1, 1, 1, true)
        if self.def.filter then
            GameTooltip:AddLine("Can be limited by: " .. self.def.filter, 0.6, 0.8, 1, true)
        end
        if self.needsKey then GameTooltip:AddLine(KEY_HELP, 1, 0.63, 0.25, true) end
        GameTooltip:Show()
    end)
    row:SetScript("OnLeave", function() GameTooltip:Hide() end)
    return row
end

local function RefreshPicker()
    local search = ns.Trim(window.search:GetText()):lower()
    local entries = {}
    for _, category in ipairs(ns.CATEGORIES) do
        local headerAdded = false
        for _, def in ipairs(ns.EVENTS) do
            local haystack = (def.label .. " " .. def.desc .. " " .. category):lower()
            if def.category == category and ns.IsAvailable(def) and haystack:find(search, 1, true) then
                if not headerAdded then
                    entries[#entries + 1] = category
                    headerAdded = true
                end
                entries[#entries + 1] = def
            end
        end
    end
    window.picks:Fill(#entries, CreatePickerRow, function(row, i)
        local entry = entries[i]
        row.def = type(entry) == "table" and entry or nil
        row:SetEnabled(row.def ~= nil)
        -- Dead players cannot use these channels at all, so a key press would not help.
        row.needsKey = row.def ~= nil and not row.def.dead and ns.NeedsKeyPress(row.def, "SAY")
        row.mark:SetText(row.needsKey and KEY_MARK or "")
        row.label:SetText(row.def and ("    " .. entry.label) or entry)
        if row.def then row.label:SetTextColor(1, 1, 1) else row.label:SetTextColor(1, 0.82, 0) end
    end)
end

local function CreatePicker(parent)
    local picker = CreateFrame("Frame", nil, parent)
    Text(picker, "GameFontNormalLarge", "Add an event"):SetPoint("TOPLEFT", 0, 0)
    local searchLabel = Text(picker, "GameFontNormal", "Search")
    searchLabel:SetPoint("TOPLEFT", 0, -30)
    window.search = TextBox(picker, 250, function()
        window.picks:SetVerticalScroll(0)
        RefreshPicker()
    end)
    window.search:SetPoint("LEFT", searchLabel, "RIGHT", 12, 0)
    window.boxes[window.search] = true
    window.picks = ScrollList(picker, 480)
    window.picks:SetPoint("TOPLEFT", 0, -58)
    window.picks:SetPoint("BOTTOMRIGHT", picker, "BOTTOMRIGHT", -26, 34)
    Button(picker, 110, "Cancel", function() Select(selected) end):SetPoint("BOTTOMLEFT", 0, 0)
    return picker
end

---------------------------------------------------------------------------
-- Window
---------------------------------------------------------------------------

RefreshAll = function()
    window.enabled:SetChecked(ns.db.enabled)
    window.globalCooldown:Load()
    RefreshTriggers()
    window.picker:SetShown(adding)
    window.editor:SetShown(not adding and selected ~= nil)
    window.nothing:SetShown(not adding and selected == nil)
    if adding then RefreshPicker() elseif selected then RefreshEditor() end
end

StaticPopupDialogs.BLABBER_DELETE = {
    text = "Delete the Blabber event \"%s\" and its phrases?",
    button1 = YES, button2 = NO, timeout = 0, whileDead = true, hideOnEscape = true,
    OnAccept = function(_, trigger)
        ReleaseFocus()
        ns.RemoveTrigger(trigger)
        if selected == trigger then selected = ns.db.triggers[1] end
        RefreshAll()
    end,
}

StaticPopupDialogs.BLABBER_RESET = {
    text = "Reset Blabber? All your events and phrases will be replaced with the defaults.",
    button1 = YES, button2 = NO, timeout = 0, whileDead = true, hideOnEscape = true,
    OnAccept = function()
        ReleaseFocus()
        ns.ResetAll()
        Select(ns.db.triggers[1])
    end,
}

local function CreateWindow()
    window = CreateFrame("Frame", "BlabberOptions", UIParent, "BackdropTemplate")
    window.boxes = {}
    window:Hide()
    window:SetSize(WIDTH, HEIGHT)
    window:SetPoint("CENTER")
    window:SetFrameStrata("HIGH")
    window:SetToplevel(true)
    window:SetClampedToScreen(true)
    window:EnableMouse(true)
    window:SetMovable(true)
    window:RegisterForDrag("LeftButton")
    window:SetScript("OnDragStart", window.StartMoving)
    window:SetScript("OnDragStop", window.StopMovingOrSizing)
    window:SetScript("OnMouseDown", ReleaseFocus)
    window:SetBackdrop({
        bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background-Dark",
        edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
        tile = true, tileSize = 32, edgeSize = 32,
        insets = { left = 11, right = 12, top = 12, bottom = 11 },
    })
    table.insert(UISpecialFrames, "BlabberOptions") -- closes with Escape

    local title = Text(window, "GameFontNormalLarge", "Blabber")
    -- Make the main window title more prominent than the default large font.
    local titleFont, _, titleFlags = title:GetFont()
    title:SetFont(titleFont, 22, titleFlags)
    -- The logo is a separate UIParent texture anchored above the window.
    -- This keeps it outside the dialog while allowing it to follow the window
    -- when the user drags the options panel.
    local logo = UIParent:CreateTexture(nil, "ARTWORK")
    logo:SetTexture(ns.db.mooMode
        and "Interface\\Icons\\Spell_Nature_Polymorph_Cow"
        or "Interface\\AddOns\\Blabber\\blabber_logo.tga")
    logo:SetSize(112, 112)
    logo:SetPoint("BOTTOM", window, "TOP", 0, 8)
    logo:SetDrawLayer("OVERLAY")
    window.logo = logo
    title:SetPoint("TOP", 0, -18)
    CreateFrame("Button", nil, window, "UIPanelCloseButton"):SetPoint("TOPRIGHT", -5, -5)

    window.enabled = CheckBox(window, function(checked)
        ns.db.enabled = checked
        ns.Refresh()
        RefreshTriggers()
        if ns.UpdateMinimapButtonVisibility then ns.UpdateMinimapButtonVisibility() end
    end)
    window.enabled:SetPoint("TOPLEFT", 20, -42)
    Text(window, "GameFontNormal", "Enable Blabber"):SetPoint("LEFT", window.enabled, "RIGHT", 4, 0)

    window.hideMinimapIcon = CheckBox(window, function(checked)
        ns.db.hideMinimapWhenDisabled = checked
        if ns.UpdateMinimapButtonVisibility then ns.UpdateMinimapButtonVisibility() end
    end)
    window.hideMinimapIcon:SetPoint("LEFT", window.enabled, "RIGHT", 112, 0)
    window.hideMinimapIcon:SetChecked(ns.db.hideMinimapWhenDisabled == true)
    Text(window, "GameFontNormal", "Hide minimap icon"):SetPoint("LEFT", window.hideMinimapIcon, "RIGHT", 4, 0)

    window.mooMode = CheckBox(window, function(checked)
        ns.db.mooMode = checked
        if checked then
            -- Pick one of the Moo sounds each time Moo mode is enabled.
            local mooSounds = { 1068080, 1068083, 1068084, 7466006, 1467 }
            local soundID = mooSounds[math.random(#mooSounds)]
            if soundID == 1467 then
                PlaySound(1467)
            else
                PlaySoundFile(soundID)
            end
        end
        if window.logo then
            window.logo:SetTexture(checked
                and "Interface\\Icons\\Spell_Nature_Polymorph_Cow"
                or "Interface\\AddOns\\Blabber\\blabber_logo.tga")
        end
    end)
    window.mooMode:SetPoint("LEFT", window.hideMinimapIcon, "RIGHT", 132, 0)
    window.mooMode:SetChecked(ns.db.mooMode == true)
    Text(window, "GameFontNormal", "Moo mode"):SetPoint("LEFT", window.mooMode, "RIGHT", 4, 0)
    Tooltip(window.mooMode, "Moo Mode",
        "What does this button do??")

    local globalLabel = Text(window, "GameFontNormal", "Global cooldown")
    globalLabel:SetPoint("TOPLEFT", 560, -48)
    window.globalCooldown = NumberBox(window, 50, ns.MIN_GLOBAL_COOLDOWN, ns.MAX_COOLDOWN,
        function() return ns.db.globalCooldown end,
        function(value) ns.db.globalCooldown = value end)
    window.globalCooldown:SetPoint("LEFT", globalLabel, "RIGHT", 12, 0)
    Text(window, "GameFontHighlight", "seconds"):SetPoint("LEFT", window.globalCooldown, "RIGHT", 6, 0)
    Tooltip(window.globalCooldown, "Global cooldown",
        "After any line, all events stay silent for at least this long. At least 1 second, to protect you from the game's chat flood limits.")

    window.boxes[window.globalCooldown] = true

    local divider = window:CreateTexture(nil, "ARTWORK")
    divider:SetColorTexture(0.65, 0.55, 0.32, 0.65)
    divider:SetSize(WIDTH - 44, 1)
    divider:SetPoint("TOP", 0, -74)

    window.triggers = ScrollList(window, LIST_WIDTH)
    window.triggers:SetPoint("TOPLEFT", 20, -84)
    window.triggers:SetPoint("BOTTOMRIGHT", window, "BOTTOMLEFT", 20 + LIST_WIDTH, 52)
    window.noTriggers = Text(window, "GameFontDisable", "No events yet.")
    window.noTriggers:SetPoint("TOPLEFT", 28, -92)

    Button(window, 120, "Add event", function()
        ReleaseFocus()
        adding = true
        window.search:SetText("")
        window.picks:SetVerticalScroll(0)
        RefreshAll()
    end):SetPoint("BOTTOMLEFT", 20, 20)
    Button(window, 120, "Reset all", function()
        StaticPopup_Show("BLABBER_RESET")
    end):SetPoint("BOTTOMLEFT", 148, 20)

    window.editor = CreateEditor(window)
    window.picker = CreatePicker(window)
    for _, panel in ipairs({ window.editor, window.picker }) do
        panel:SetPoint("TOPLEFT", 312, -88)
        panel:SetPoint("BOTTOMRIGHT", -20, 20)
    end
    window.nothing = Text(window, "GameFontDisable", "Select an event on the left, or add a new one.")
    window.nothing:SetPoint("TOPLEFT", 312, -92)

    window:SetScript("OnShow", function(self)
        self.logo:Show()
        if ns.db.mooMode then
            PlaySound(7930)
        end
        RefreshAll()
    end)
    window:SetScript("OnHide", function(self)
        self.logo:Hide()
        if ns.db.mooMode then
            PlaySound(7929)
        end
        ReleaseFocus()
    end)
    window.logo:Hide()
end

function ns.ToggleOptions()
    if not window then
        CreateWindow()
        selected = ns.db.triggers[1]
    end
    window:SetShown(not window:IsShown())
end


---------------------------------------------------------------------------
-- Minimap button
---------------------------------------------------------------------------

local minimapButton

local function MinimapShape()
    local shape = GetMinimapShape and GetMinimapShape() or "ROUND"
    return shape
end

local function MinimapCoordinates(angle)
    local width, height = Minimap:GetWidth(), Minimap:GetHeight()
    local radiusX, radiusY = width / 2 + 5, height / 2 + 5
    local radians = math.rad(angle)
    local x, y = math.cos(radians), math.sin(radians)

    -- Match the standard minimap button-ring behavior on square and corner-cut
    -- minimaps while respecting the actual minimap width and height.
    local shape = MinimapShape()
    local square = {
        ["SQUARE"] = true,
        ["CORNER-TOPLEFT"] = true, ["CORNER-TOPRIGHT"] = true,
        ["CORNER-BOTTOMLEFT"] = true, ["CORNER-BOTTOMRIGHT"] = true,
        ["SIDE-LEFT"] = true, ["SIDE-RIGHT"] = true,
        ["SIDE-TOP"] = true, ["SIDE-BOTTOM"] = true,
    }
    if square[shape] then
        local divisor = math.max(math.abs(x), math.abs(y), 0.001)
        x, y = x / divisor, y / divisor
    end

    return x * radiusX, y * radiusY
end

local function PositionMinimapButton()
    if not minimapButton or not Minimap then return end
    local angle = (ns.db and tonumber(ns.db.minimapPos)) or 135
    local x, y = MinimapCoordinates(angle)
    minimapButton:ClearAllPoints()
    minimapButton:SetPoint("CENTER", Minimap, "CENTER", x, y)
end

function ns.UpdateMinimapButtonVisibility()
    if not minimapButton then return end
    if ns.db and ns.db.hideMinimapWhenDisabled ~= false then
        minimapButton:Hide()
    else
        minimapButton:Show()
    end
end

function ns.CreateMinimapButton()
    if minimapButton or not Minimap then return end

    minimapButton = CreateFrame("Button", "BlabberMinimapButton", Minimap)
    minimapButton:SetSize(32, 32)
    minimapButton:SetFrameStrata("MEDIUM")
    minimapButton:SetFrameLevel(Minimap:GetFrameLevel() + 8)
    minimapButton:EnableMouse(true)
    minimapButton:RegisterForClicks("LeftButtonUp")
    minimapButton:RegisterForDrag("LeftButton")

    local icon = minimapButton:CreateTexture(nil, "ARTWORK")
    icon:SetAllPoints()
    icon:SetTexture("Interface\\AddOns\\Blabber\\blabber_icon.tga")
    minimapButton.icon = icon

    local highlight = minimapButton:CreateTexture(nil, "HIGHLIGHT")
    highlight:SetAllPoints()
    highlight:SetTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")
    highlight:SetBlendMode("ADD")

    minimapButton:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_LEFT")
        GameTooltip:AddLine("Blabber", 1, 0.82, 0)
        GameTooltip:AddLine("Left-click to open settings", 1, 1, 1)
        GameTooltip:AddLine("Drag to move around the minimap", 0.65, 0.85, 1)
        GameTooltip:Show()
    end)
    minimapButton:SetScript("OnLeave", function()
        GameTooltip:Hide()
    end)

    minimapButton:SetScript("OnDragStart", function(self)
        self.dragging = true
        self.moved = false
        self:SetScript("OnUpdate", function(button)
            local cx, cy = Minimap:GetCenter()
            local scale = Minimap:GetEffectiveScale()
            local mx, my = GetCursorPosition()
            mx, my = mx / scale, my / scale
            local angle = math.deg(math.atan2(my - cy, mx - cx))
            ns.db.minimapPos = angle
            button.moved = true
            PositionMinimapButton()
        end)
    end)
    minimapButton:SetScript("OnDragStop", function(self)
        self.dragging = false
        self:SetScript("OnUpdate", nil)
        if self.moved then
            self.justDragged = true
            C_Timer.After(0, function() self.justDragged = false end)
        end
    end)
    minimapButton:SetScript("OnClick", function(self)
        if self.justDragged then return end
        ns.ToggleOptions()
    end)

    PositionMinimapButton()
    ns.UpdateMinimapButtonVisibility()
end

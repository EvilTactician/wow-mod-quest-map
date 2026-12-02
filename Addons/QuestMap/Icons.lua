-- The quest icons (from DialogueUI, the rest from Questie; monthly is a recoloured one), and the
-- world map's quest giver pins and turn-in pins restyled with them.

local _, ns = ...

local PATH = "Interface\\AddOns\\QuestMap\\textures\\icons\\"
local band, bor = bit.band, bit.bor

-- A quest row's flags, as mod-quest-map sends them. Quests.lua uses the same bits.
local REPEATABLE, TRIVIAL, DAILY, WEEKLY, MONTHLY, EVENT, PVP, OBJECT = 1, 2, 4, 8, 16, 32, 64, 128
local DATA = QuestMapKinds or {}   -- quest id -> bits, for what the client and older servers don't say
local DUNGEON, RAID = 256, 512     -- bits only Quests.lua has

ns.DUNGEON_ICON = PATH .. "QuestTag-Dungeon"
ns.RAID_ICON = PATH .. "QuestTag-Raid"

-- Best first: a pin with several quests shows the first of these that any of them is.
ns.KINDS = {
    { key = "event",      file = "eventquest",       label = "Event or holiday" },
    { key = "normal",     file = "AvailableQuest",   label = "Normal" },
    { key = "object",     file = "available_object", label = "Starts at an object" },
    { key = "pvp",        file = "pvpquest",         label = "PvP" },
    { key = "weekly",     file = "WeeklyQuest",      label = "Weekly" },
    { key = "monthly",    file = "monthly",          label = "Monthly" },
    { key = "daily",      file = "DailyQuest",       label = "Daily" },
    { key = "repeatable", file = "RepeatableQuest",  label = "Repeatable" },
    { key = "low",        file = "available_gray",   label = "Low level" },
}
ns.TURN_IN = PATH .. "CompleteQuest"   -- for every kind
local rank, texture = {}, {}
for i, kind in ipairs(ns.KINDS) do
    kind.texture = PATH .. kind.file
    rank[kind.key], texture[kind.key] = i, kind.texture
end

ns.questFlags = {}         -- quest id -> flags, filled from the server's answers

local function kindOf(flags)
    if band(flags, EVENT) ~= 0 then return "event" end
    if band(flags, PVP) ~= 0 then return "pvp" end
    if band(flags, WEEKLY) ~= 0 then return "weekly" end
    if band(flags, MONTHLY) ~= 0 then return "monthly" end
    if band(flags, DAILY) ~= 0 then return "daily" end
    if band(flags, REPEATABLE) ~= 0 then return "repeatable" end
    if band(flags, TRIVIAL) ~= 0 then return "low" end
    if band(flags, OBJECT) ~= 0 then return "object" end
    return "normal"
end

-- A quest is one of ours (with flags) or one of DragonUI's (with repeatable and trivial).
local function questKind(quest)
    local flags = quest.flags or ns.questFlags[quest.id]
        or (quest.repeatable and REPEATABLE or 0) + (quest.trivial and TRIVIAL or 0)
    return kindOf(bor(flags, DATA[quest.id] or 0))
end

function ns.QuestIcon(quest)
    return texture[questKind(quest)]
end

-- What goes before the level of a dungeon or raid quest in a tooltip.
function ns.QuestTag(quest)
    local bits = DATA[quest.id] or 0
    local icon = band(bits, RAID) ~= 0 and ns.RAID_ICON or band(bits, DUNGEON) ~= 0 and ns.DUNGEON_ICON
    return icon and "|T" .. icon .. ":14:14|t " or ""
end

-- The icon for a list of quests, and its rank (lower is better).
function ns.PinIcon(quests)
    local best = "low"
    for _, quest in ipairs(quests) do
        local kind = questKind(quest)
        if rank[kind] < rank[best] then best = kind end
    end
    return texture[best], rank[best]
end

-- DragonUI's world map ------------------------------------------------------------------------

-- DragonUI uses its pins for other things too; only quest givers' have quests or givers.
local function isQuestPin(frame)
    return frame and frame.icon and (frame.quests or frame.givers) and true or false
end

local pins, heldPins, children = {}, {}, 0

-- DragonUI's quest giver pins, and the quest pins it draws itself when it holds Blizzard's back.
local function findPins(...)
    wipe(pins)
    wipe(heldPins)
    for i = 1, select("#", ...) do
        local child = select(i, ...)
        if child.icon and child.glow and child.count then pins[#pins + 1] = child end
        if child.duiStyle then heldPins[#heldPins + 1] = child end
    end
end

local quests = {}

local function pinQuests(pin)
    if pin.quests then return pin.quests end
    wipe(quests)
    for _, giver in ipairs(pin.givers) do
        for _, quest in ipairs(giver.shown) do quests[#quests + 1] = quest end
    end
    return quests
end

local dirty = true

-- Restyle every pin again, after a setting or the server's flags changed.
function ns.RefreshWorldIcons()
    dirty = true
end

-- Quest objective and turn-in pins -----------------------------------------------------------

-- The numbered circle fills two thirds of its textures, and the glow around a picked one is
-- 50 to their 32.
local CIRCLE_BOX, GLOW_BOX = 1.5, 1.5 * 50 / 32

-- Fades a button's own textures out or back in, leaving its glows and our icon alone.
local function fadeArt(button, alpha, ...)
    for i = 1, select("#", ...) do
        local region = select(i, ...)
        if region ~= button.qmIcon and region ~= button.selectionGlow and region ~= button.glow
            and region ~= button.duiFlashGlow and region:GetObjectType() == "Texture" then
            region:SetAlpha(alpha)
        end
    end
end

local function showTurnIn(button, size)
    local icon = button.qmIcon
    if not icon then
        icon = button:CreateTexture(nil, "OVERLAY")
        icon:SetPoint("CENTER", button, "CENTER", 0, 0)
        button.qmIcon = icon
    end
    fadeArt(button, 0, button:GetRegions())
    icon:SetTexture(ns.TURN_IN)
    size = size / button:GetEffectiveScale()
    icon:SetWidth(size)
    icon:SetHeight(size)
    icon:Show()
end

-- For a pooled button that stops being a turn-in.
local function hideTurnIn(button)
    if button.qmIcon and button.qmIcon:IsShown() then
        button.qmIcon:Hide()
        fadeArt(button, 1, button:GetRegions())
    end
end

local function isTurnIn(button)
    return button and button.type and button.type ~= QUEST_POI_NUMERIC
end

local function resize(texture, size)
    if texture then
        texture:ClearAllPoints()
        texture:SetPoint("CENTER", texture:GetParent(), "CENTER", 0, 0)
        texture:SetWidth(size)
        texture:SetHeight(size)
    end
end

-- Sizes a numbered circle's textures, not the button: its place on the map is an offset in its
-- own scale.
local function sizeNumber(button, size)
    local ring = button.normalTexture or button.ring
    if not ring or button.duiFlashTime then return end -- DragonUI sizes a flashing one
    local scale = button:GetEffectiveScale()
    local box = size * CIRCLE_BOX / scale
    -- DragonUI resets its own pins' number alone, so that is checked too.
    if math.abs(ring:GetWidth() - box) <= 0.1
        and (not button.icon or math.abs(button.icon:GetWidth() - box) <= 0.1) then return end
    resize(ring, box)
    resize(button.pushedTexture or button.ringPushed, box)
    resize(button.highlightTexture or button.ringHighlight, box)
    resize(button.number, box)
    -- DragonUI's own pins (a held map) draw the number as their icon.
    if button.icon then
        button.icon:SetWidth(box)
        button.icon:SetHeight(box)
    end
    local glow = button.selectionGlow or button.glow
    if glow then
        glow:SetWidth(size * GLOW_BOX / scale)
        glow:SetHeight(size * GLOW_BOX / scale)
    end
    -- Hovering and clicking cover the circle.
    local inset = (button:GetWidth() - size / scale) / 2
    button:SetHitRectInsets(inset, inset, inset, inset)
end

local function restylePOIs()
    -- The same size on screen as the quest giver pins.
    local map = DragonUI and DragonUI.WorldMap
    local unit = map and map.canvasScale and WorldMapButton:GetEffectiveScale() / map.canvasScale
        or UIParent:GetEffectiveScale()
    local size = ns.db.mapSize * unit

    -- Blizzard's pins, one for each quest in the map's list.
    for i = 1, WorldMapFrame.numQuests or 0 do
        local row = _G["WorldMapQuestFrame" .. i]
        local button = row and row.poiIcon
        if isTurnIn(button) then
            showTurnIn(button, size)
        elseif button then
            sizeNumber(button, size)
        end
    end
    -- Blizzard's twin of a picked pin.
    local swap = QUEST_POI_SWAP_BUTTONS and QUEST_POI_SWAP_BUTTONS.WorldMapPOIFrame
    local quest = swap and swap:IsShown() and swap.quest
    if quest and isTurnIn(quest.poiIcon) then
        showTurnIn(swap, size)
    elseif quest then
        hideTurnIn(swap)
        sizeNumber(swap, size)
    end

    for _, pin in ipairs(heldPins) do
        if pin.duiStyle == "complete" and pin.row then
            showTurnIn(pin, size)
        else
            hideTurnIn(pin)
            sizeNumber(pin, size)
        end
    end
end

-- DragonUI restyles its pins on every map update, putting back its own icon and size. This
-- runs each frame the map is open and changes those back.
local function restyle()
    local count = WorldMapButton:GetNumChildren()
    if count ~= children then
        children = count
        findPins(WorldMapButton:GetChildren())
    end
    local size = ns.db.mapSize
    for _, pin in ipairs(pins) do
        if pin:IsShown() and isQuestPin(pin) then
            local current = pin.icon:GetTexture()
            if dirty or not (current and current:lower():find("addons\\questmap\\", 1, true))
                or math.abs(pin:GetWidth() - size) > 0.1 then
                pin.icon:SetTexture((ns.PinIcon(pinQuests(pin))))
                pin.icon:SetTexCoord(0, 1, 0, 1)
                pin.icon:SetDesaturated(false)
                pin:SetSize(size, size)
            end
        end
    end
    dirty = false
    restylePOIs()
end

-- The icons in front of the quests in DragonUI's pin tooltips.
local DEFAULT_LINE = "^|TInterface\\GossipFrame\\%a+QuestIcon:14:14|t (.*)$"
local TOOLTIP_GIVERS = 8   -- DragonUI names this many givers of a shared pin

local function restyleTooltip(self)
    local pin = self:GetOwner()
    if not isQuestPin(pin) then return end
    local listed = {}
    if pin.quests then
        for _, quest in ipairs(pin.quests) do listed[#listed + 1] = quest end
    else
        for i = 1, math.min(#pin.givers, TOOLTIP_GIVERS) do
            for _, quest in ipairs(pin.givers[i].shown) do listed[#listed + 1] = quest end
        end
    end
    local index, changed = 0, false
    for i = 1, self:NumLines() do
        local line = _G[self:GetName() .. "TextLeft" .. i]
        local text = line and line:GetText()
        local rest = text and text:match(DEFAULT_LINE)
        if rest then
            index = index + 1
            if listed[index] then
                local quest = listed[index]
                line:SetText("|T" .. ns.QuestIcon(quest) .. ":14:14|t " .. ns.QuestTag(quest) .. rest)
                changed = true
            end
        end
    end
    if changed then self:Show() end -- resizes; no default lines are left, so this ends here
end

function ns.HookWorldMap()
    CreateFrame("Frame", nil, WorldMapButton):SetScript("OnUpdate", restyle)
    hooksecurefunc(GameTooltip, "Show", restyleTooltip)
end

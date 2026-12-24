-- On Use WTF: the gear you're wearing that has a "Use:" effect, one button each, with what the
-- effect does written beside it. Under them is a small button for each piece of gear in your
-- bags that has a "Use:" effect: a click wears it.
--
-- A click on a button or on its text uses the item, in a fight too. The game lets no gear but
-- weapons change in a fight, so the buttons are laid out between fights.
--
-- Its settings are on the plugin's own page in Daylight UI's options (Plugins > On Use WTF).
-- Built on Daylight UI's public API (DaylightUI/API.md): a module page, RegisterMover,
-- SaveMover, Skin, RegisterFade, Text, Rule, Light, Colors, Menu, GlowAround and GlowStyles.
-- Three things aren't spelled out in API.md: a dropdown row's `order`, what a module's
-- OnEnable is given, and RegisterFade's `cap` and `page`. Five more aren't in it at all and
-- could change with any Daylight UI update: `DaylightUI.ActionButtonLook`, which gives the
-- icons the action bar buttons' look, the `ActionButtonLookChanged` message (`DaylightUI.On`)
-- that says the player changed it, `DaylightUI.Fade.Hushed`, which says a scene has put the
-- action bars away, `DaylightUI.Fade.Card` with `DaylightUI.Fade.DEFAULT`, the "Opacity &
-- fade" card of Daylight UI's own pages and its defaults, and `DaylightUI.Movers.SetPin`,
-- which holds the bar by its top left corner so it grows down.
--
-- Copyright (C) 2026 Garreth Stonecrash
-- Licensed under the GNU General Public License v3.0 or later.

local NAME = "OnUseWTF"

local plugin = DaylightUI:RegisterPlugin(NAME, {
    needs = { 1, 25 },   -- a mover that can be saved again after the bar changes size
    color = "ffd11a",
    short = "On Use WTF",
    blurb = "The gear you're wearing that has a Use effect, and what each one does.",
})
if plugin.off then return end   -- Daylight UI is too old: it has already said so in chat

local API = DaylightUI.API
local me = API.For(NAME)

local GAP = 6        -- between rows, and between an icon and its text
local PAD = 10       -- inside the window's edge
local SLIM = 3       -- between the small buttons for bag gear
local GLOBAL = 1.5   -- a cooldown this short is the global one, not the item's own
local SMALL = 12     -- how tall Daylight UI makes a "small" text before the player's text scale
local HANG = 4       -- how far a slot's picture sticks out past its button's corner
local WINDOW = { window = true }
local NONE = {}

-- Gear with two places to go: the two slots, and what the menu that asks which calls them.
local TWO_SLOTS = {
    INVTYPE_FINGER = { 11, 12, "First ring slot", "Second ring slot" },
    INVTYPE_TRINKET = { 13, 14, "Top trinket slot", "Bottom trinket slot" },
    INVTYPE_WEAPON = { 16, 17, "Main hand", "Off hand" },
}

-- What the game calls each gear slot, first to last, to ask it for the slot's picture.
local SLOT_NAMES = {
    "HEADSLOT", "NECKSLOT", "SHOULDERSLOT", "SHIRTSLOT", "CHESTSLOT", "WAISTSLOT", "LEGSSLOT",
    "FEETSLOT", "WRISTSLOT", "HANDSSLOT", "FINGER0SLOT", "FINGER1SLOT", "TRINKET0SLOT",
    "TRINKET1SLOT", "BACKSLOT", "MAINHANDSLOT", "SECONDARYHANDSLOT", "RANGEDSLOT", "TABARDSLOT",
}

local holder, box, rule   -- the bar, the window behind it, the line over its bag gear
local tag                 -- the words "In bags" before that gear
local model               -- a text of Daylight UI's that is never shown, read for the player's font
local worn = {}           -- gear slot -> its button
local spare = {}          -- the small buttons for bag gear, in order
local fighting = false

-- Read from the settings at each layout, so a repaint looks nothing up.
local glowWhen, glowLook, colors, hideResting

-- Several calls in one frame run `fn` once, on the next.
local function soon(fn)
    local due
    return function()
        if due then return end
        due = true
        C_Timer.After(0, function()
            due = false
            fn()
        end)
    end
end

-- What's worn and carried right now ------------------------------------------------

local sought = {}     -- spell id -> true once its text has been asked for
local relayout        -- set further down: lays the bar out again whatever the scan says
local wornText = {}   -- gear slot -> what using it does
local finds = {}      -- bag gear with a Use effect, three values each: bag, slot, item id
local key = {}        -- reused to build the scan's answer

-- What using an item does, in the game's words, or nil when it has no Use effect. The game
-- names the spell an item casts when used; the text is that spell's. Until the game has the
-- text, the spell's name stands in. The bar is laid out again when an item or a text arrives.
local function useOf(id)
    if not C_Item.IsItemDataCachedByID(id) then
        Item:CreateFromItemID(id):ContinueOnItemLoad(relayout)
        return
    end
    local name, spell = C_Item.GetItemSpell(id)
    if not spell then return end
    if not sought[spell] then
        sought[spell] = true
        Spell:CreateFromSpellID(spell):ContinueOnSpellLoad(relayout)
    end
    local text = C_Spell.GetSpellDescription(spell)
    return text ~= "" and text or name
end

-- Fills wornText and finds. Returns one string that changes whenever what they hold does.
-- With "Gear in your bags" off the bags aren't read at all.
local function scan()
    wipe(key)
    wipe(finds)
    for slot = INVSLOT_FIRST_EQUIPPED, INVSLOT_LAST_EQUIPPED do
        local id = GetInventoryItemID("player", slot)
        wornText[slot] = id and useOf(id)
        if wornText[slot] then
            key[#key + 1] = slot
            key[#key + 1] = id
        end
    end
    for bag = 0, API.GetSetting(NAME, "bags") and NUM_TOTAL_EQUIPPED_BAG_SLOTS or -1 do
        for slot = 1, C_Container.GetContainerNumSlots(bag) do
            local id = C_Container.GetContainerItemID(bag, slot)
            if id and C_Item.IsEquippableItem(id) and useOf(id) then
                local n = #finds
                finds[n + 1], finds[n + 2], finds[n + 3] = bag, slot, id
            end
        end
    end
    return table.concat(key, " ") .. "|" .. table.concat(finds, " ")
end

-- Buttons ------------------------------------------------------------------------

-- A worn button's cooldown swipe, its text's color and its glow. Only what changed since its
-- last paint is touched. The cooldown is the slot's, not the item's: of two copies of one
-- item, each has its own.
local function paint(row)
    local start, duration, counts = GetInventoryItemCooldown("player", row.gear)
    if issecretvalue(start) or issecretvalue(duration) or issecretvalue(counts) then return end
    -- Now and then the game answers nothing at all; the button keeps its look until it does.
    if not start then return end
    local held = counts == 0 or counts == false   -- its effect is running: the cooldown starts after
    local cooling = not held and duration > GLOBAL
    if cooling then
        if row.start ~= start or row.duration ~= duration then
            row.start, row.duration = start, duration
            row.cooldown:SetCooldown(start, duration)
        end
    elseif row.start then
        row.start = nil
        row.cooldown:Clear()
    end
    local ready = not held and not cooling
    if ready ~= row.ready then
        row.ready = ready
        local color = colors[ready and "TEXT" or "OFF"]
        row.text:SetTextColor(color[1], color[2], color[3])
    end
    local lit = ready and (glowWhen == "always" or (glowWhen == "fight" and fighting))
    if lit ~= row.lit then
        row.lit = lit
        API.GlowAround(row.glow, lit, glowLook)
    end
end

local function paintAll()
    for _, row in pairs(worn) do
        if row:IsShown() then paint(row) end
    end
end
local askPaint = soon(paintAll)

-- The mouse over a button lights its icon and opens its tooltip; leaving undoes both.
local function enter(button)
    API.Light(button.light, true)
    GameTooltip_SetDefaultAnchor(GameTooltip, button)
    button:tip()
    GameTooltip:Show()
end
local function leave(button)
    API.Light(button.light, false)
    GameTooltip:Hide()
end

-- An icon filling `frame`, with the light the mouse turns on. `tip` fills the tooltip for the
-- button it is handed.
local function face(button, frame, tip)
    button.icon = frame:CreateTexture(nil, "ARTWORK")
    button.icon:SetAllPoints()
    button.light = frame:CreateTexture(nil, "OVERLAY")
    button.light:SetColorTexture(1, 1, 1, 0.2)
    button.light:SetBlendMode("ADD")
    button.light:SetAllPoints(button.icon)
    button.light:Hide()
    button.over, button.cools = { button.light }, NONE
    button.tip = tip
    button:SetScript("OnEnter", enter)
    button:SetScript("OnLeave", leave)
end

-- Sizes a button, puts it `x` across and `y` down from the bar's top left, and gives its icon
-- the look of Daylight UI's action bar buttons (Action bars > Button look): their border,
-- corners, shadow, shape and how much of the icon's edge is cut off. `frame` is what the icon
-- was made on. Without the action bars addon the icon is cut the usual way and has no border.
local function place(button, frame, size, x, y)
    button:SetSize(size, size)
    button:ClearAllPoints()
    button:SetPoint("TOPLEFT", holder, "TOPLEFT", x, -y)
    button:Show()

    local bars = DaylightUI.ActionButtonLook
    if not bars then
        button.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        return
    end
    local look = bars.Look()
    local px = bars.BorderPx(look)
    local opts = { borderPx = px }
    bars.StyleShellOpts(opts, look)
    local shell = API.Skin(frame, opts)

    local edge = math.min(size / 4, PixelUtil.ConvertPixelsToUI(px, frame:GetEffectiveScale()))
    button.icon:ClearAllPoints()
    button.icon:SetPoint("TOPLEFT", edge, -edge)
    button.icon:SetPoint("BOTTOMRIGHT", -edge, edge)
    button.icon:SetTexCoord(unpack(bars.CropOf(look)))

    local state = button.barLook or {}
    button.barLook = state
    state.back, state.rest = shell, bars.BorderOf(look)
    bars.Shape(state, frame, shell, button.icon, button.over, button.cools, look)
    bars.PaintBorder(state, state.rest or bars.NORMAL)
end

-- The button for one gear slot. It uses whatever is worn there.
local function wornRow(slot)
    local row = CreateFrame("Button", NAME .. "Slot" .. slot, holder, "SecureActionButtonTemplate")
    row:RegisterForClicks("LeftButtonUp")
    row:SetAttribute("useOnKeyDown", false)
    row:SetAttribute("type1", "item")
    row:SetAttribute("item1", tostring(slot))
    row.gear = slot

    -- Its parts sit on a plain frame of the button, so they can be repainted in a fight.
    local art = CreateFrame("Frame", nil, row)
    art:SetAllPoints()
    row.art = art
    face(row, art, function() GameTooltip:SetInventoryItem("player", slot) end)
    row.cooldown = CreateFrame("Cooldown", nil, art, "CooldownFrameTemplate")
    row.cooldown:SetAllPoints(row.icon)
    row.cooldown:SetScript("OnCooldownDone", function() paint(row) end)
    row.cools = { row.cooldown }
    row.text = API.Text(art, "small", "LEFT")
    row.text:SetPoint("LEFT", row, "RIGHT", GAP, 0)
    row.text:SetJustifyV("MIDDLE")
    row.text:SetWordWrap(true)
    row.glow = CreateFrame("Frame", nil, art)
    row.glow:SetAllPoints()
    row.glow:SetFrameLevel(row.cooldown:GetFrameLevel() + 1)

    -- Which slot this is: the picture the character window shows for the slot when it's
    -- empty, on the button's corner and over its cooldown swipe. The game's picture is dim,
    -- made to sit behind an item, so it's drawn twice, the second time as light, and gets a
    -- black edge to stand off the icon under it.
    local corner = CreateFrame("Frame", nil, art)
    corner:SetPoint("BOTTOMRIGHT", HANG, -HANG)
    corner:SetFrameLevel(row.glow:GetFrameLevel() + 1)
    local edge = corner:CreateTexture(nil, "BACKGROUND")
    edge:SetColorTexture(0, 0, 0)
    edge:SetPoint("TOPLEFT", -1, 1)
    edge:SetPoint("BOTTOMRIGHT", 1, -1)
    local picture = select(2, GetInventorySlotInfo(SLOT_NAMES[slot]))
    for _, layer in ipairs({ "ARTWORK", "OVERLAY" }) do
        local texture = corner:CreateTexture(nil, layer)
        texture:SetAllPoints()
        texture:SetTexture(picture)
        texture:SetBlendMode(layer == "OVERLAY" and "ADD" or "BLEND")
    end
    row.corner = corner
    return row
end

-- Wears a bag button's item. Gear with two slots asks which first, in Daylight UI's menu,
-- each slot with what it holds now; anything else goes where the game puts it.
local function wear(button)
    if InCombatLockdown() then return end
    local link, two = button.link, TWO_SLOTS[button.equipLoc]
    if not two then
        C_Item.EquipItemByName(link)
        return
    end
    GameTooltip:Hide()
    local rows = {}
    for i = 1, 2 do
        rows[i] = ("%s: %s"):format(two[i + 2], GetInventoryItemLink("player", two[i]) or "empty")
    end
    API.Menu(button, { 1, 2 }, rows, nil, function(i)
        if not InCombatLockdown() then C_Item.EquipItemByName(link, two[i]) end
    end)
end

-- A bag button's tooltip: the item, then what a click does.
local function bagTip(button)
    GameTooltip:SetBagItem(button.bag, button.slot)
    GameTooltip:AddLine(TWO_SLOTS[button.equipLoc] and "Click: pick the slot to wear it in." or "Click: wear it.", 1, 1, 1)
end

-- A small button for one piece of bag gear.
local function spareButton()
    local button = CreateFrame("Button", nil, holder)
    button:SetFrameLevel(holder:GetFrameLevel() + 2)   -- its border goes over the window's back
    face(button, button, bagTip)
    button:SetScript("OnClick", wear)
    return button
end

-- Layout -------------------------------------------------------------------------

local laidOut   -- the scan the bar was last laid out for; nil asks for a fresh layout
local sizedWide, sizedTall   -- the bar's size when Daylight UI was last told of it

-- Lays the bar out when what's worn or carried has changed. Never in a fight: the buttons
-- can't be moved, shown or hidden then, and no gear on them can change anyway. The end of
-- the fight lays it out.
local function layout()
    if InCombatLockdown() then return end
    -- The same items in the same places can still be other copies of them, with cooldowns of
    -- their own: the buttons stay as they are and only their cooldowns are read again.
    local now = scan()
    if now == laidOut then
        paintAll()
        return
    end
    laidOut = now

    local size, width = API.GetSetting(NAME, "icon"), API.GetSetting(NAME, "width")
    local showSlot = API.GetSetting(NAME, "slot")
    glowWhen = API.GetSetting(NAME, "glow")
    glowLook = { style = API.GetSetting(NAME, "style") }
    colors = API.Colors()
    hideResting = API.GetSetting(NAME, "rest")
    -- Daylight UI keeps the model in the player's font, outline and text scale; the buttons'
    -- texts take those from it, at the size picked here.
    local file, tall, flags = model:GetFont()
    tall = API.GetSetting(NAME, "text") * tall / SMALL

    local y = PAD
    local mark = math.max(14, math.floor(size * 0.6))   -- the slot's picture on a button's corner
    local drop = showSlot and HANG + 1 or 0             -- how far it and its edge reach below the button
    for slot = INVSLOT_FIRST_EQUIPPED, INVSLOT_LAST_EQUIPPED do
        local row = worn[slot]
        if wornText[slot] then
            if not row then
                row = wornRow(slot)
                worn[slot] = row
            end
            row.icon:SetTexture(GetInventoryItemTexture("player", slot))
            row.text:SetFont(file, tall, flags)
            row.text:SetWidth(width)
            row.text:SetText(wornText[slot])
            -- Icon or text, whichever is taller, takes the room; the other is centered on it.
            -- The slot's picture hangs below the icon, and the row makes room for that too.
            local high = math.max(size, row.text:GetStringHeight())
            local top = (high - size) / 2
            place(row, row.art, size, PAD, y + top)
            -- A click anywhere on the row uses the item: the button's own area reaches over its
            -- text, and as far up and down as the text does.
            row:SetHitRectInsets(0, -(GAP + width), -top, -top)
            row.corner:SetSize(mark, mark)
            row.corner:SetShown(showSlot)
            row.start, row.ready, row.lit = nil, nil, nil
            row.cooldown:Clear()
            y = y + math.max(high, top + size + drop) + GAP
        elseif row then
            row:Hide()
        end
    end

    -- Under them, below a line: the words "In bags", then a small button for each piece of
    -- bag gear. A full line of them starts another.
    local wide = PAD + size + GAP + width + PAD
    local small = math.floor(size * 0.6)
    local step = small + SLIM
    local count = #finds / 3
    local left = PAD + tag:GetStringWidth() + GAP
    local across = math.max(1, math.floor((wide - PAD - left + SLIM) / step))
    rule:SetShown(count > 0 and y > PAD)
    if rule:IsShown() then
        rule:ClearAllPoints()
        rule:SetPoint("TOPLEFT", box, "TOPLEFT", PAD, -y)
        rule:SetPoint("TOPRIGHT", box, "TOPRIGHT", -PAD, -y)
        y = y + GAP
    end
    tag:SetShown(count > 0)
    tag:SetTextColor(unpack(colors.LABEL))
    tag:SetPoint("LEFT", box, "TOPLEFT", PAD, -(y + small / 2))
    for i = 1, count do
        local button = spare[i]
        if not button then
            button = spareButton()
            spare[i] = button
        end
        local id = finds[i * 3]
        button.bag, button.slot = finds[i * 3 - 2], finds[i * 3 - 1]
        button.link = C_Container.GetContainerItemLink(button.bag, button.slot)
        button.equipLoc = select(4, C_Item.GetItemInfoInstant(id))
        button.icon:SetTexture(C_Item.GetItemIconByID(id))
        place(button, button, small, left + (i - 1) % across * step, y + math.floor((i - 1) / across) * step)
    end
    for i = count + 1, #spare do spare[i]:Hide() end
    if count > 0 then y = y + math.ceil(count / across) * step - SLIM + GAP end

    -- The window wraps all of it. With nothing to show it's put away.
    local any = y > PAD
    local high = any and y - GAP + PAD or size
    holder:SetSize(wide, high)
    box:SetShown(any)
    API.Skin(box, WINDOW)
    paintAll()

    -- The bar is held by its top left corner, so it grows down, until the player picks another
    -- point in unlock mode ("Anchor"). Daylight UI keeps a spot per profile, so it's told at
    -- each layout: a spot held by another point is saved again by this one, where the bar
    -- stands. Without the call the bar is held by its center once it has been moved.
    local pin = DaylightUI.Movers.SetPin
    if pin then pin("plugin." .. NAME .. ".bar", "TOPLEFT") end

    -- A new size is told to Daylight UI so its record of the spot keeps up.
    if wide ~= sizedWide or high ~= sizedTall then
        sizedWide, sizedTall = wide, high
        me.SaveMover("bar")
    end
end
local askLayout = soon(layout)

-- A changed setting or look, or an item or a spell's text arriving, needs the bar laid out
-- again whatever the scan says.
function relayout()
    laidOut = nil
    askLayout()
end

-- Settings -----------------------------------------------------------------------

local styles, styleOrder = {}, {}
for _, s in ipairs(API.GlowStyles()) do
    styles[s.key] = s.label
    styleOrder[#styleOrder + 1] = s.key
end

local function start()
    fighting = InCombatLockdown()

    holder = CreateFrame("Frame", NAME .. "Bar", UIParent)
    holder:SetFrameStrata("LOW")   -- under other bars, so one that opens across this one covers it
    holder:SetSize(1, 1)           -- until the first layout
    me.RegisterMover(holder, "bar", "On Use WTF", { "TOPLEFT", UIParent, "CENTER", -500, 40 }, { page = NAME .. ".main" })

    -- The window is a frame of its own behind the buttons, so it can be put away when there's
    -- nothing to show while the bar keeps its place.
    box = CreateFrame("Frame", nil, holder)
    box:SetAllPoints()
    box:Hide()
    rule = API.Rule(box)
    model = API.Text(box, "small")
    tag = API.Text(box, "small")
    tag:SetText("In bags")

    -- The bar fades the way the player set on its page ("Opacity & fade"), and shows while that
    -- page is open. Outside a fight two more things put it away, and the mouse or a target
    -- bring it back as that card says. One is a scene Daylight UI puts its action bars away
    -- for: the forge while you craft, the water while you fish, a campfire. The other is a
    -- rested place, an inn or a city, with "Hide while resting" on.
    local fading = { holder }
    me.RegisterFade({
        key = "bar",
        scope = NAME,
        path = "fade",
        page = NAME .. ".main",
        frames = function() return fading end,
        cap = function()
            if InCombatLockdown() then return end
            if DaylightUI.Fade.Hushed() or (hideResting and IsResting()) then return 0 end
        end,
    })

    FrameUtil.RegisterFrameForEvents(holder, {
        "PLAYER_ENTERING_WORLD", "PLAYER_EQUIPMENT_CHANGED", "BAG_UPDATE_DELAYED",
        "BAG_UPDATE_COOLDOWN", "SPELL_UPDATE_COOLDOWN", "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED",
    })
    holder:SetScript("OnEvent", function(_, event)
        if event == "BAG_UPDATE_COOLDOWN" or event == "SPELL_UPDATE_COOLDOWN" then
            askPaint()
        elseif event == "PLAYER_REGEN_DISABLED" or event == "PLAYER_REGEN_ENABLED" then
            -- Bag gear can't be worn in a fight, so its buttons lose their color for it.
            fighting = event == "PLAYER_REGEN_DISABLED"
            for _, button in ipairs(spare) do button.icon:SetDesaturated(fighting) end
            if fighting then paintAll() else layout() end
        else
            askLayout()
        end
    end)

    -- The fade's settings are Daylight UI's to follow; the rest change the bar.
    me.On("SettingChanged", function(scope, path)
        if scope == NAME and not tostring(path):find("^fade") then relayout() end
    end)
    me.On("StyleChanged", relayout)
    DaylightUI.On("ActionButtonLookChanged", relayout)
    askLayout()
end

local defaults = { glow = "fight", style = "circle", slot = true, bags = true, rest = false,
    icon = 32, text = 12, width = 220 }

-- When the bar shows: one switch of its own, on the "Opacity & fade" card Daylight UI's own
-- pages have, with that card's defaults. Neither is in API.md; without them the switch stands
-- alone.
local hides = { label = "When it hides", items = {
    { type = "toggle", key = "rest", label = "Hide while resting",
      desc = "Outside a fight the bar goes away in inns and cities. \"Show on mouseover\" and \"Show with a "
          .. "target\" still bring it back." },
} }
if DaylightUI.Fade.Card and DaylightUI.Fade.DEFAULT then
    defaults.fade = CopyTable(DaylightUI.Fade.DEFAULT)
    hides = DaylightUI.Fade.Card("fade.", hides.items, nil, "On Use WTF")
end

DaylightUI:RegisterModule(NAME, {
    plugin = NAME,
    label = "On Use WTF",
    defaults = defaults,
    options = { pages = { {
        id = "main",
        label = "On Use WTF",
        desc = "A button for each piece of gear you're wearing that has a Use effect, with what it does written "
            .. "beside it.",
        groups = {
            { label = "When an item is ready", items = {
                { type = "dropdown", key = "glow", label = "Glow round its button",
                  desc = "Glows need Motion effects on.",
                  values = { fight = "In a fight", always = "Always", never = "Never" },
                  order = { "fight", "always", "never" } },
                { type = "dropdown", key = "style", label = "Glow style", values = styles, order = styleOrder,
                  desc = "Every glow Daylight UI has, and any its other plugins add.",
                  disabled = function(get) return get("glow") == "never" end },
            } },
            { label = "What it shows", items = {
                { type = "toggle", key = "slot", label = "Slot picture",
                  desc = "A small picture on each button's corner of the slot its gear is worn in." },
                { type = "toggle", key = "bags", label = "Gear in your bags",
                  desc = "Under the buttons, a small button for each piece of gear in your bags that has a Use "
                      .. "effect. Click one to wear it." },
            } },
            { label = "Size", items = {
                { type = "slider", key = "icon", label = "Button size", min = 20, max = 64, step = 1, unit = "px" },
                { type = "slider", key = "text", label = "Text size", min = 9, max = 20, step = 1, unit = "px" },
                { type = "slider", key = "width", label = "Text width", min = 100, max = 400, step = 10, unit = "px",
                  desc = "How wide the text beside each button runs before it wraps." },
            } },
            hides,
            { label = "Where it sits", items = {
                { type = "text", label = "To move the bar, type /dui unlock and drag its handle. The bar gets "
                    .. "taller and shorter as gear comes and goes: its top stays where it is and it grows "
                    .. "down. To have it grow another way, left-click the handle, click Anchor and pick the "
                    .. "point that stays put: \"Bottom left\" makes it grow up. A right-click on the handle "
                    .. "puts the bar back where it started." },
            } },
        },
    } } },
    OnEnable = start,
})

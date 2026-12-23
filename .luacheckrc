-- luacheck settings: run `luacheck .` in this folder.
std = "lua51"
max_line_length = false

-- What the addon reads from the game and from Daylight UI. Add a name here when the code
-- starts using it.
read_globals = {
    "DaylightUI",
    "C_Container", "C_Item", "C_Spell", "C_Timer", "Item", "Spell", "FrameUtil", "PixelUtil",
    "CreateFrame", "UIParent", "GameTooltip", "GameTooltip_SetDefaultAnchor",
    "GetInventoryItemID", "GetInventoryItemCooldown", "GetInventoryItemLink", "GetInventoryItemTexture",
    "GetInventorySlotInfo", "INVSLOT_FIRST_EQUIPPED", "INVSLOT_LAST_EQUIPPED", "NUM_TOTAL_EQUIPPED_BAG_SLOTS",
    "InCombatLockdown", "IsResting", "issecretvalue", "wipe", "CopyTable",
}

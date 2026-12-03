-- The first time controller mode wakes on a character, one small card shows the six buttons that matter (A, B, X, Y,
-- the triggers, Start) and where the rest is (the Controller page of the Interface options). A on "Got it" or B closes
-- it; it does not come back on that character (WowPadCharDB.cardSeen). The Controller page's "Show the controller card"
-- opens it again any time (WP.ShowCard(true)).
--  * Never in combat: an open window takes the camera from the right stick. A wake in combat shows it when the fight is
--    over. Combat closing it (Core.lua hides every WowPad window at PLAYER_REGEN_DISABLED, with WP.closingForCombat set)
--    does not count as seen: it comes back after the fight.
--  * A normal WowPad window (WP.overlays): the gold box starts on "Got it" (Nav.lua), B closes it, the mouse works too.
--    The first 0.4 s after it appears A does nothing (Nav's rule for every new window), so the press that woke the pad
--    cannot close it unseen.
--    AFTER Nav.lua's wake guard looked for an open window (toc order), and B has no 0.4 s wait, so the waking B (sent by the
--    DLL 150 ms after the wake) closed it at once; Start's ring hides every overlay too. Now the first-run card stays at least
--    HOLD_S seconds: B, A / a click on its buttons and Start's ring leave it up meanwhile (F.holdUntil, WP.OverlayHeld in
--    Nav.lua and Radial.lua), and a hide before then does not count as seen (it comes back at the next wake). Combat and the
--    whole UI hidden still close it as before. A card opened from the Controller page (forced) has no hold.
--  * Pictures and words only: no binding, no keyboard, nothing saved but the "seen" mark. Button pictures in the chosen
--    style (Glyphs.lua), redrawn when the style changes.

local WP = WowPad

local ROWS = {
  { "A",       "Jump; in a window: choose" },
  { "B",       "Back: close a window, clear the target" },
  { "X",       "Talk, loot, open; attack an enemy" },
  { "Y",       "Target menu" },
  { "LT / RT", "Hold for more abilities" },
  { "Start",   "Main menu" },
}

local HOLD_S = 3
local F = CreateFrame("Frame", "WowPadCard", UIParent)
F:SetSize(420, 310)
F:SetPoint("CENTER", 0, 80)
F:SetFrameStrata("DIALOG")
F:EnableMouse(true)
F:SetBackdrop({
  bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
  edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
  tile = true, tileSize = 32, edgeSize = 32,
  insets = { left = 11, right = 12, top = 12, bottom = 11 },
})
F:Hide()
table.insert(WP.overlays, F)
WP.Card = F
F.ROWS = ROWS

local title = F:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
title:SetPoint("TOP", 0, -20)
title:SetText("Your controller")

F.lines = {}
for i, row in ipairs(ROWS) do
  local line = WP.NewKeyLine(F, "GameFontHighlight", 22)   -- icon and words level (redrawn on a style change)
  line:SetPoint("LEFT", F, "TOPLEFT", 40, -66 - (i - 1) * 30)
  line:SetParts({ { key = row[1], text = row[2] } }, 4)
  F.lines[i] = line
end

local foot = F:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
foot:SetPoint("BOTTOM", 0, 52)
foot:SetText("More: the Controller tab (Esc > Interface > AddOns > Controller).")
F.foot = foot

local close = CreateFrame("Button", "WowPadCardCloseButton", F, "UIPanelCloseButton")
close:SetPoint("TOPRIGHT", -6, -6)

local okay = CreateFrame("Button", "WowPadCardOkay", F, "UIPanelButtonTemplate")
okay:SetSize(130, 24)
okay:SetPoint("BOTTOMRIGHT", F, "BOTTOM", -8, 20)
local more = CreateFrame("Button", "WowPadCardSettings", F, "UIPanelButtonTemplate")
more:SetSize(150, 24)
more:SetPoint("BOTTOMLEFT", F, "BOTTOM", 8, 20)
more:SetText("Controller tab")
local function Labels() okay:SetText(WP.Text("{A} Got it", 16)) end
Labels()
table.insert(WP.styleHooks, Labels)
local function Held() return F.holdUntil ~= nil and GetTime() < F.holdUntil end
F.Held = Held
okay:SetScript("OnClick", function() if not Held() then F:Hide() end end)
close:SetScript("OnClick", function() if not Held() then F:Hide() end end)
more:SetScript("OnClick", function()
  if Held() then return end
  F:Hide()
  if WP.OpenOptions then WP.OpenOptions() end
end)

-- Shown once per character; again from the Controller page (force).
local pending, pendingForce = false, false
local function Seen() return type(WowPadCharDB) == "table" and WowPadCharDB.cardSeen == true end
local function InFight()
  if InCombatLockdown() then return true end
  return (UnitAffectingCombat and UnitAffectingCombat("player")) and true or false
end

function WP.ShowCard(force)
  if not force and Seen() then return false end
  if InFight() then
    pending, pendingForce = true, pendingForce or (force and true or false)
    return false
  end
  pending, pendingForce = false, false
  F.forced = force and true or false
  F.holdUntil = (not force) and (GetTime() + HOLD_S) or nil
  F.holdsStart = not force
  if not force and WP.Radial and WP.Radial:IsShown() and not InCombatLockdown() then WP.Radial:Hide() end
  F:Show()
  return true
end

F:SetScript("OnHide", function(self)
  -- hidden with the whole UI (a cinematic, Alt+Z): its own "shown" flag stays on and it comes back with the UI; not seen
  if self:IsShown() then return end
  if WP.closingForCombat or InCombatLockdown() then   -- closed by combat, not by the player: back after the fight
    pending, pendingForce = true, F.forced or false
    return
  end
  if Held() then return end
  if type(WowPadCharDB) ~= "table" then WowPadCharDB = {} end
  WowPadCharDB.cardSeen = true
end)

-- The first wake of controller mode on this character.
table.insert(WP.modeHooks, function(mode)
  if mode == "controller" and not Seen() and not F:IsShown() then WP.ShowCard(false) end
end)

local ev = CreateFrame("Frame")
ev:RegisterEvent("PLAYER_REGEN_ENABLED")
ev:SetScript("OnEvent", function()
  if not pending or F:IsShown() then return end
  if pendingForce then WP.ShowCard(true)
  elseif WP.mode == "controller" and not Seen() then WP.ShowCard(false)
  else pending = false end
end)

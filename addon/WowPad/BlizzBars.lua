-- BlizzBars.lua - hide Blizzard's bottom UI (like Bartender / Dominos).
--
-- Frames are re-parented to a hidden frame instead of :Hide()-ing them, so
-- Blizzard code that calls :Show() on them later (vehicle exit, level up,
-- stance change...) can't bring them back. The vehicle bar and the Leave
-- Vehicle button are left alone so vehicles keep working. Your keybinds for the hidden bars still work.
-- Only changed out of combat (the bars contain protected buttons).

local WP = WowPad

local hider = CreateFrame("Frame", "WowPadBlizzHider", UIParent)
hider:Hide()

-- Everything on the bottom of the screen plus the side bars.
local FRAMES = {
  "MainMenuBar",            -- main action bar, art, XP/rep bars, bag buttons, micro menu
  "MultiBarBottomLeft", "MultiBarBottomRight",
  "MultiBarLeft", "MultiBarRight",
  "ShapeshiftBarFrame",     -- stance / form bar
  "PetActionBarFrame",
  "PossessBarFrame",
  "BonusActionBarFrame",    -- warrior stances, druid forms, rogue stealth bar
}
-- Kept visible: vehicles without the full vehicle UI only have this button
-- to get out. It may belong to MainMenuBar, so it is moved to UIParent.
local LEAVE = "MainMenuBarVehicleLeaveButton"

local original = {}         -- frame -> original parent

-- Frames owned by CoAModernUI when active; WowPad stands down for these frames so both add-ons coexist cleanly.
local EXTERNAL_HUD_OWNED = { MainMenuBar = true, MultiBarBottomLeft = true, MultiBarBottomRight = true,
                       MultiBarLeft = true, MultiBarRight = true, BonusActionBarFrame = true,
                       ShapeshiftBarFrame = true, PetActionBarFrame = true, PossessBarFrame = true,
                       CastingBarFrame = true }   -- (the cast bar is not in FRAMES: ExtraBars.lua asks about it)
function WP.ExternalHudOwns(name)
  local F = _G.CoAModernUI
  return type(F) == "table" and F.ownsHUD == true and EXTERNAL_HUD_OWNED[name] == true
end

-- frames; moving them again could only fight it (or bring back Blizzard's Leave
-- Vehicle button next to the addon's own). Then "hide Blizzard bars" does nothing.
function WP.BarAddon()
  for _, a in ipairs({ "ElvUI", "Bartender4", "Dominos" }) do
    if IsAddOnLoaded(a) then return a end
  end
end

local function Apply(hide)
  if InCombatLockdown() then return false end
  if WP.BarAddon() then return true end
  for _, name in ipairs(FRAMES) do
    local f = _G[name]
    if f then
      if hide and not WP.ExternalHudOwns(name) then
        if not original[f] then original[f] = f:GetParent() end
        f:SetParent(hider)
      elseif original[f] then
        f:SetParent(original[f])
      end
    end
  end
  local leave = _G[LEAVE]
  if leave then
    if hide and not WP.ExternalHudOwns("MainMenuBar") then
      if not original[leave] then original[leave] = leave:GetParent() end
      leave:SetParent(UIParent)
    elseif original[leave] then
      leave:SetParent(original[leave])
    end
  end
  return true
end

function WP.ToggleBlizzBars()
  if InCombatLockdown() then WP.Print("Not in combat.") return end
  WowPadDB.hideBlizz = not WowPadDB.hideBlizz
  Apply(WowPadDB.hideBlizz)
  if WP.BarAddon() then WP.Print(WP.BarAddon() .. " manages the action bars; WowPad leaves them alone."); return end
  if WP.ExternalHudOwns("MainMenuBar") then WP.Print("CoAModernUI places the main bars: WowPad leaves those alone (it still hides the other Blizzard bars)."); end
  WP.Print("Blizzard bars and bottom art: " .. (WowPadDB.hideBlizz and "hidden" or "shown")
           .. (WowPadDB.hideBlizz and "" or " (a /reload tidies their positions)"))
end

-- load); it reads its saved « off » (and the character's files) a moment later and then stands down. The setup above ran inside that
-- apply waits for the end of the fight however long the fight lasts (3r's minute ran on in a fight longer than 60 s, and the strips of a
local settleWatch
local waited = 0
local function ExternalHudSettled()
  local F = _G.CoAModernUI
  local S = type(F) == "table" and F.Store
  if type(S) ~= "table" or type(S.Settled) ~= "function" then return nil end
  return S.Settled() == true
end
local function WatchSettle()
  waited = 0
  if not settleWatch then   -- made only when there is something to wait for
    settleWatch = CreateFrame("Frame", "WowPadBlizzSettleWatch")
    settleWatch:SetScript("OnUpdate", function(self, elapsed)
      waited = waited + elapsed
      local settled = ExternalHudSettled()
      if settled == nil or not WowPadDB.hideBlizz then self:Hide() return end
      if not settled then                       -- not yet: look again next frame, for a minute at most (3s: the minute only here)
        if waited > 60 then self:Hide() end
        return
      end
      if InCombatLockdown() then return end     -- settled, in a fight: pending until it ends, however long (3s)
      self:Hide()
      Apply(true)
    end)
  end
  settleWatch:Show()
end

table.insert(WP.setupHooks, function()
  if WowPadDB.hideBlizz == nil then WowPadDB.hideBlizz = true end
  if WowPadDB.hideBlizz then
    Apply(true)
    if not WP.BarAddon() and ExternalHudSettled() == false then WatchSettle() end
  end
end)

-- Selection and interaction each use a real hardware edge and a stock
-- secure action. The addon validates the unit before exposing INTERACTTARGET.
local WP = WowPad
local corpse, enemy, pressed, pending, armed, rejected
local lootNear, lootCounter = false, 0
local function LootNearCommand(command)
  lootCounter = lootCounter % 9999 + 1
  SendAddonMessage("AzerothCore", ("i%04d"):format(lootCounter) .. command, "WHISPER", UnitName("player"))
end
local CORPSE_SECONDS, ENEMY_SECONDS, INTERACT_SECONDS = 60, 2, 2

local function IsSet(value)
  return value and value ~= 0
end

local function UnitKind(unit)
  local guid = UnitGUID(unit)
  if not guid then return end
  local dead = IsSet(UnitIsDeadOrGhost(unit))
  if not dead and IsSet(UnitCanAttack("player", unit)) then return "attack", guid end
  if not IsSet(CheckInteractDistance(unit, 3)) or IsSet(UnitIsPlayer(unit)) or IsSet(UnitPlayerControlled(unit)) then return end
  if not (guid:match("^0[xX][fF]130") or guid:match("^Creature%-")) then return end
  if dead then
    if IsSet(UnitIsDead(unit)) and IsSet(UnitIsTappedByPlayer(unit)) then return "loot", guid end
  elseif (tonumber(UnitReaction("player", unit)) or 0) >= 4 then
    return "talk", guid
  end
end

local function ObjectHovered()
  local tip = GameTooltip
  return tip and tip:IsShown() and tip:GetOwner() == UIParent and not tip:GetUnit()
      and GameTooltipTextLeft1 and GameTooltipTextLeft1:GetText()
end

local function AllowsAttack()
  return not WowPadDB or WowPadDB.xAttack ~= false
end

local function Ready()
  return WP.header and WP.header:GetAttribute("ctx") == "action" and WP.mode == "controller"
     and WP.set == 0 and WP.UseInteractBinding() and not InCombatLockdown() and not WP.AnyWindowOpen()
     and GetUnitSpeed("player") == 0 and not IsSet(UnitIsDeadOrGhost("player"))
     and not SpellIsTargeting() and not GetCursorInfo() and not GetCurrentKeyBoardFocus()
end

local function Valid(wanted)
  if not wanted or not Ready() then return false end
  local kind, guid = UnitKind("target")
  if kind ~= wanted.kind or guid ~= wanted.guid then return false end
  if kind == "attack" and not AllowsAttack() then return false end
  local hover = UnitGUID("mouseover")
  if hover then return hover == guid and not WP.peeking end
  return not ObjectHovered()
end

local function SetArmed(wanted)
  armed = wanted
  if WP.header and not InCombatLockdown() then
    local state = wanted and 1 or 0
    if WP.header:GetAttribute("prox") ~= state then WP.header:SetAttribute("prox", state) end
  end
end

local function NearbyNPC()
  local data = WP.NearbyNPCData
  if not data or type(GetCurrentPlayerPosition) ~= "function" or GetLocale() ~= "enUS" then return end
  local x, y, z, map = GetCurrentPlayerPosition()
  local cells = data.maps[map]
  if not cells or type(x) ~= "number" or type(y) ~= "number" or type(z) ~= "number" then return end
  local gx, gy = math.floor(x / 32), math.floor(y / 32)
  local entry, closest, second = nil, 36, 36
  for ix = gx - 1, gx + 1 do
    for iy = gy - 1, gy + 1 do
      local rows = cells[ix .. ":" .. iy]
      if rows then
        for _, row in ipairs(rows) do
          local distance = (x - row[1]) ^ 2 + (y - row[2]) ^ 2 + (z - row[3]) ^ 2
          if distance < closest then
            entry, closest, second = row[4], distance, closest
          elseif distance < second then
            second = distance
          end
        end
      end
    end
  end
  if not entry or second < 36 and math.sqrt(second) - math.sqrt(closest) < .5 then return end
  local name = data.names[entry]
  if type(name) ~= "string" or name == "" or #name > 120 or name:find("[%c;%[%]]") then return end
  return entry, name
end

local function Entry(guid)
  local hex = guid and guid:match("^0[xX][fF]130(%x%x%x%x%x%x)%x%x%x%x%x%x$")
  if hex then return tonumber(hex, 16) end
  return guid and tonumber(guid:match("^Creature%-%d+%-%d+%-%d+%-%d+%-(%d+)%-"))
end

local function Selection()
  if not Ready() then return end
  local hover, original = UnitGUID("mouseover"), UnitGUID("target")
  if hover then
    if WP.peeking then return end -- the DLL already handles the aimed right-click
    local kind, guid = UnitKind("mouseover")
    if kind == "talk" or kind == "loot" or kind == "attack" and AllowsAttack() then
      return {kind = kind, guid = guid, original = original, macro = "/target [@mouseover,exists]"}
    end
    return
  end
  if ObjectHovered() then return end

  local restore = rejected
  rejected = nil
  if restore and original == restore.picked then
    return {macro = restore.original and "/targetlasttarget" or "/cleartarget"}
  end
  -- group count. With no body (or the server feature off) X goes on exactly as before.
  if lootNear then return {kind = "lootnear"} end
  local kind, guid = UnitKind("target")
  if kind == "talk" or kind == "loot" then return {kind = kind, guid = guid} end
  if kind == "attack" and enemy and original == enemy.guid and AllowsAttack() and GetTime() - enemy.at <= ENEMY_SECONDS then
    enemy = nil
    return {kind = "attack", guid = guid}
  end

  local previous = corpse
  corpse = nil
  if not original and previous and GetTime() - previous.at <= CORPSE_SECONDS then
    return {kind = "loot", guid = previous.guid, macro = "/targetlasttarget"}
  end
  local entry, name = NearbyNPC()
  if entry then
    return {kind = "talk", entry = entry, name = name, original = original, macro = "/targetexact " .. name}
  end
  -- attack the spider »). After NearbyNPC so the NPC you stand next to wins; never a player (no PvP pull).
  if kind == "attack" and AllowsAttack() and not IsSet(UnitIsPlayer("target"))
      and IsSet(CheckInteractDistance("target", 4)) then
    return {kind = "attack", guid = guid}
  end
  -- unit here (UnitKind rejects player-controlled units), so the pick was rejected and the next X flipped back:
  -- loss (lead, blind review P2-2): an NPC absent from NearbyNPC with no crosshair aim is no longer picked; every
  return
end

WP.setupHooks[#WP.setupHooks + 1] = function()
  local select = CreateFrame("Button", "WowPadProximitySelect", UIParent, "SecureActionButtonTemplate")
  select:RegisterForClicks("AnyDown", "AnyUp")
  select:SetAttribute("type", "macro")
  select:SetScript("PreClick", function(self, _, down)
    if InCombatLockdown() then return end
    if down == false then
      self:SetAttribute("macrotext", nil)
      return
    end
    if pressed then
      self:SetAttribute("macrotext", nil)
      return
    end
    pressed, pending = true, nil
    pending = Selection()
    if pending and pending.kind == "lootnear" then
      -- The stock addon command channel runs the player command « lootnear » without a chat line.
      pending = nil
      self:SetAttribute("macrotext", nil)
      LootNearCommand("lootnear")
      return
    end
    self:SetAttribute("macrotext", pending and pending.macro or nil)
  end)
  select:HookScript("PostClick", function(self, _, down)
    if InCombatLockdown() then return end
    if down == false then
      pressed = nil
      local wanted = pending
      pending = nil
      if Valid(wanted) then
        wanted.untilTime = GetTime() + INTERACT_SECONDS
        SetArmed(wanted)
      end
      return
    end
    if not self:GetAttribute("macrotext") or not pending or not pending.kind then return end
    local picked = UnitGUID("target")
    if pending.acquire or pending.entry and Entry(picked) == pending.entry and UnitName("target") == pending.name then
      pending.guid = picked
    end
    if not Valid(pending) then
      if picked and picked ~= pending.original then rejected = {picked = picked, original = pending.original} end
      pending = nil
    end
  end)
end

function WP.RecordProximityEnemy()
  local kind, guid = UnitKind("target")
  if kind == "attack" and Ready() then enemy = {guid = guid, at = GetTime()} else enemy = nil end
end

WorldFrame:HookScript("OnMouseDown", function(_, button)
  if button == "RightButton" and (UnitGUID("mouseover") or ObjectHovered()) then
    pending = nil
    if armed then SetArmed(nil) end
  end
end)

local monitor = CreateFrame("Frame")
for _, event in ipairs({"PLAYER_TARGET_CHANGED", "PLAYER_LEAVING_WORLD", "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED",
    "UPDATE_MOUSEOVER_UNIT", "UNIT_FACTION", "UNIT_FLAGS", "COMBAT_LOG_EVENT_UNFILTERED",
    "GOSSIP_SHOW", "MERCHANT_SHOW", "QUEST_GREETING", "QUEST_DETAIL", "LOOT_OPENED", "CHAT_MSG_ADDON",
    "PLAYER_ENTERING_WORLD"}) do
  monitor:RegisterEvent(event)
end
monitor:SetScript("OnUpdate", function()
  local now = GetTime()
  if enemy and (not Ready() or now - enemy.at > ENEMY_SECONDS) then enemy = nil end
  if armed and (now > armed.untilTime or not Valid(armed)) then SetArmed(nil) end
end)
monitor:SetScript("OnEvent", function(_, event, ...)
  if event == "CHAT_MSG_ADDON" then
    local prefix, message, channel, sender = ...
    if WP.LOOT_NEAR_PREFIX and prefix == WP.LOOT_NEAR_PREFIX and channel == "WHISPER" and sender == UnitName("player") then lootNear = message == "1" end
    return
  end
  if event == "PLAYER_ENTERING_WORLD" then
    -- After a login, a zone change or a reload this game forgets the flag: ask the server for it again (a realm
    lootNear = false
    LootNearCommand("lootnear state")
    return
  end
  if event == "COMBAT_LOG_EVENT_UNFILTERED" then
    local _, action, third, fourth, _, sixth, _, eighth = ...
    if not action and CombatLogGetCurrentEventInfo then
      _, action, third, fourth, _, sixth, _, eighth = CombatLogGetCurrentEventInfo()
    end
    local source, dest = third, sixth
    if type(third) == "boolean" then source, dest = fourth, eighth end
    if action == "PARTY_KILL" and source == UnitGUID("player") and dest and dest == UnitGUID("target") then
      corpse = {guid = dest, at = GetTime()}
    end
  elseif event == "PLAYER_TARGET_CHANGED" then
    local guid = UnitGUID("target")
    if corpse and guid and guid ~= corpse.guid then corpse = nil end
    if enemy and guid ~= enemy.guid then enemy = nil end
    if rejected and guid ~= rejected.picked then rejected = nil end
    if armed and not Valid(armed) then SetArmed(nil) end
  elseif event == "UNIT_FACTION" or event == "UNIT_FLAGS" or event == "UPDATE_MOUSEOVER_UNIT" then
    if armed and not Valid(armed) then SetArmed(nil) end
  else
    if event == "PLAYER_LEAVING_WORLD" then corpse = nil end
    enemy, pressed, pending, rejected = nil, nil, nil, nil
    SetArmed(nil)
  end
end)

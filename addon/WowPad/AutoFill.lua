-- from the character's own action bars, so nobody has to drag anything.
--
-- The owner, first real pad session: "I just don't know how to bind stuff there".
--  * First controller use on a character (per talent spec) whose pad bar is empty:
--    the pad slots are filled from the action bars in order, empty slots skipped,
--    each ability once. One chat line says so and where to edit.
--    PER CHARACTER (WowPadCharDB.autoPlace; the Controller page's box). A newly
--    learned ACTIVE ability goes to the first free pad slot (AF.ORDER) with one chat
--    line, ONLY when the game announced that very ability as learned (named
--    evidence, see "Newly learned abilities" below). Never a passive, a profession or
--    a mount; never over a filled slot; nothing is moved; a rank-up keeps its slot.
--    Default: ON for a character whose pad bar was empty when first seen AND who uses
--    (Before 3c: an ability the game had put on an action bar, under the account-wide
--    WowPadDB.autoFill; that path is gone.)
--  * Out of combat only (the pad slots are secure buttons); in combat it waits for
--    the end of combat.
--  * First-use fill off: Controller > Bars > "Fill from my action bars", or /wp fill
--    off (WowPadDB.autoFill, account-wide; since 3c it governs the first-use fill
--    only). /wp fill = fill the EMPTY pad slots now; /wp fill all = replace the whole
--    pad bar with the action bars' order.
--
-- Source order: the main bar as it shows now (ElvUI bar 1 / the Blizzard main bar:
-- its stance / form page first when it has one, then slots 1-12), then the other
-- shown bars (ElvUI bars 2-6 by their current page; without ElvUI: bottom left,
-- bottom right, right, right 2).
-- Pad order: the default cluster's D-pad (up, right, down, left; its A / B / X / Y
-- are fixed), then the LT set, the RT set and the LT+RT set, each with A, X, Y, B
-- first, then D-pad up, right, down, left. The utility ring's slot is skipped.
-- Pet abilities are skipped (the pad bar cannot hold them yet).

local WP = WowPad
local AF = {}
WP.AutoFill = AF

local ORDER = {}
for _, i in ipairs({ 1, 4, 2, 3 }) do ORDER[#ORDER + 1] = { 0, i } end
for set = 1, 3 do
  for _, i in ipairs({ 5, 7, 8, 6, 1, 4, 2, 3 }) do ORDER[#ORDER + 1] = { set, i } end
end
AF.ORDER = ORDER

local ELV_PAGES = { 1, 5, 6, 4, 3, 2 }   -- ElvUI 7.27 bar1..bar6 default pages (Modules/ActionBars/ActionBars.lua 42-77)
local BLIZZ_BARS = { { "MultiBarBottomLeft", 6 }, { "MultiBarBottomRight", 5 }, { "MultiBarRight", 3 }, { "MultiBarLeft", 4 } }

local function On() return not (WowPadDB and WowPadDB.autoFill == false) end
local function Say(msg) DEFAULT_CHAT_FRAME:AddMessage(msg) end

local function IsRingSlot(set, i)
  return WowPadDB and tonumber(WowPadDB.wpRingSlot) == set * 10 + i
end
local function PadSlots()
  local out = {}
  local Bar = WP.Bar
  for _, si in ipairs(ORDER) do
    if Bar and Bar.HasSlot and Bar.HasSlot(si[1], si[2]) and not IsRingSlot(si[1], si[2]) then out[#out + 1] = si end
  end
  return out
end

local function Same(a, b)
  if not (a and b) or a.kind ~= b.kind then return false end
  if a.kind == "spell" or a.kind == "macro" then return a.name == b.name end
  if a.kind == "item" then return a.id == b.id end
  return a.text == b.text
end

-- Action slots in source order (shown bars only, each page once).
function AF.SourceSlots()
  local out, seen = {}, {}
  local function page(pg)
    pg = tonumber(pg)
    if not pg or pg < 1 or pg > 10 or seen[pg] then return end
    seen[pg] = true
    for k = 1, 12 do out[#out + 1] = (pg - 1) * 12 + k end
  end
  local elv = IsAddOnLoaded and IsAddOnLoaded("ElvUI")
  local b1 = elv and rawget(_G, "ElvUI_Bar1")
  -- the main bar's current page (stance / form / stealth bar), then page 1
  if b1 and b1.GetAttribute then page(b1:GetAttribute("state-page")) end
  local bonus = GetBonusBarOffset and GetBonusBarOffset() or 0
  if bonus and bonus > 0 then page(6 + bonus) end
  page(1)
  if elv then
    for n = 2, 6 do
      local f = rawget(_G, "ElvUI_Bar" .. n)
      if f and f.IsVisible and f:IsVisible() then page(f:GetAttribute("state-page") or ELV_PAGES[n]) end
    end
  else
    for _, b in ipairs(BLIZZ_BARS) do
      local f = rawget(_G, b[1])
      if f and f.IsVisible and f:IsVisible() then page(b[2]) end
    end
  end
  return out
end

-- What the pad slot should hold for an action slot, or nil (empty, pet ability, unknown kind).
function AF.ActionData(slot)
  if not (HasAction and HasAction(slot)) then return nil end
  local kind, id, sub, spellID = GetActionInfo(slot)
  local tex = GetActionTexture and GetActionTexture(slot)
  if kind == "spell" then
    if sub == "pet" then return nil end
    local name = spellID and GetSpellInfo(spellID)
    if not name and id then
      -- 3.3.5: id = the spellbook index; some clients give the spell ID there instead
      local n = GetSpellName(id, BOOKTYPE_SPELL)
      if n and (not tex or GetSpellTexture(id, BOOKTYPE_SPELL) == tex) then name = n
      else name = GetSpellInfo(id) end
    end
    return name and { kind = "spell", name = name, icon = tex }
  elseif kind == "item" and id then
    return { kind = "item", id = id, icon = (GetItemIcon and GetItemIcon(id)) or tex }
  elseif kind == "macro" and id then
    local name, icon = GetMacroInfo(id)
    return name and { kind = "macro", name = name, icon = icon or tex }
  elseif kind == "companion" and id then
    local ok, _, _, cspell, icon = pcall(GetCompanionInfo, sub, id)
    local name = ok and cspell and GetSpellInfo(cspell)
    return name and { kind = "spell", name = name, icon = icon or tex }
  elseif kind == "equipmentset" and id then
    return { kind = "macrotext", text = "/equipset " .. id, icon = tex, label = id }
  end
  return nil
end

function AF.PadEmpty()
  local any = false
  for _, si in ipairs(PadSlots()) do
    any = true
    if WP.Bar.SlotData(si[1], si[2]) then return false end
  end
  return any
end

-- Fill the pad. replace = clear every pad slot first (/wp fill all). Returns how
-- many slots were set, or nil in combat / before the bar exists.
function AF.Fill(replace)
  if InCombatLockdown() then return nil end
  local pad = PadSlots()
  if #pad == 0 then return nil end
  local Bar = WP.Bar
  if replace then
    for _, si in ipairs(pad) do if Bar.SlotData(si[1], si[2]) then Bar.AssignSlot(si[1], si[2], nil) end end
  end
  local have = {}
  for _, si in ipairs(pad) do
    local d = Bar.SlotData(si[1], si[2])
    if d then have[#have + 1] = d end
  end
  local function onPad(d) for _, h in ipairs(have) do if Same(h, d) then return true end end return false end
  local n, k = 0, 1
  for _, slot in ipairs(AF.SourceSlots()) do
    local d = AF.ActionData(slot)
    if d and not onPad(d) then
      while pad[k] and Bar.SlotData(pad[k][1], pad[k][2]) do k = k + 1 end
      if not pad[k] then break end
      if Bar.AssignSlot(pad[k][1], pad[k][2], d) then n = n + 1; have[#have + 1] = d end
      k = k + 1
    end
  end
  return n
end

-- One ability into the next free pad slot. Returns true, set, i if placed; else false and why
function AF.Add(d)
  if not d then return false end
  if InCombatLockdown() then return false, "combat" end
  local Bar = WP.Bar
  local pad = PadSlots()
  if #pad == 0 then return false, "nobar" end
  local free
  for _, si in ipairs(pad) do
    local cur = Bar.SlotData(si[1], si[2])
    if cur and Same(cur, d) then return false, "already" end
    if not cur and not free then free = si end
  end
  if not free then return false, "full" end
  if Bar.AssignSlot(free[1], free[2], d) then return true, free[1], free[2] end
  return false
end

---------------------------------------------------------------------------
---------------------------------------------------------------------------
-- character with a filled pad stays OFF ». The player's own choice (the Controller page's box) wins and is kept for that
-- character (WowPadCharDB.autoPlace = true / false). The account-wide switch of before (WowPadDB.autoFill = false: "nothing
-- fills by itself") is MIGRATED: a character first seen while it was off starts OFF. The first look is kept: changing that
local function SlotsFilled()   -- anything in any specialization's pad bar
  local specs = WowPadCharDB and WowPadCharDB.specs
  if type(specs) ~= "table" then return false end
  for _, t in pairs(specs) do
    if type(t) == "table" and next(t) ~= nil then return true end
  end
  return false
end
-- The first look at this character ("empty", "filled", or "nofill": the first-use fill was switched off), taken once: at
-- login, and at the latest by AF.FirstUse before it fills anything, so a new character's empty bar is never read as filled
-- by our own fill.
function AF.FirstLook()
  if type(WowPadCharDB) ~= "table" then WowPadCharDB = {} end
  if WowPadCharDB.autoPlaceFirstLook == nil then
    local v = "empty"
    if SlotsFilled() then v = "filled" elseif WowPadDB and WowPadDB.autoFill == false then v = "nofill" end
    WowPadCharDB.autoPlaceFirstLook = v
  end
  return WowPadCharDB.autoPlaceFirstLook
end
function AF.AutoPlaceDefault()
  if AF.FirstLook() ~= "empty" then return false end
  return (WP.AutoPlaceDefault and WP.AutoPlaceDefault()) == true
end
function AF.AutoPlaceOn()
  if type(WowPadCharDB) == "table" and WowPadCharDB.autoPlace ~= nil then return WowPadCharDB.autoPlace == true end
  return AF.AutoPlaceDefault()
end
function AF.SetAutoPlace(on)
  AF.FirstLook()
  WowPadCharDB.autoPlace = on and true or false
end

-- What a newly learned spellbook entry puts on the pad: { kind = "spell", name, icon }, or nil, why. Never a passive
-- (3.3.5 IsPassiveSpell(index, book) gives 1; the CoA spellbook compares it with 1 too; this client's IsPassiveSpellID for
-- the spell id the game announced), never a profession (its rank text: Apprentice ... Grand Master, English client), never
-- a mount or a companion (3.3.5 keeps them in the companion lists: their spells are not "new abilities").
local PROFESSION_RANKS = { Apprentice = true, Journeyman = true, Expert = true, Artisan = true, Master = true,
                           ["Grand Master"] = true }
local function IsCompanion(name)
  if not (GetNumCompanions and GetCompanionInfo) then return false end
  for _, kind in ipairs({ "MOUNT", "CRITTER" }) do
    local okN, n = pcall(GetNumCompanions, kind)
    for i = 1, (okN and tonumber(n) or 0) do
      local okI, _, cname, spellID = pcall(GetCompanionInfo, kind, i)
      if okI and (cname == name or (spellID and GetSpellInfo(spellID) == name)) then return true end
    end
  end
  return false
end
function AF.Placeable(name, index, spellID)
  if not (name and index) then return nil, "not in the spellbook" end
  local p = IsPassiveSpell and IsPassiveSpell(index, BOOKTYPE_SPELL)
  if p == 1 or p == true then return nil, "passive" end
  if spellID and IsPassiveSpellID then
    local ok, pid = pcall(IsPassiveSpellID, spellID)
    if ok and (pid == 1 or pid == true) then return nil, "passive" end
  end
  local _, sub = GetSpellName(index, BOOKTYPE_SPELL)
  if sub and PROFESSION_RANKS[sub] then return nil, "profession" end
  if IsCompanion(name) then return nil, "mount" end
  return { kind = "spell", name = name, icon = GetSpellTexture and GetSpellTexture(index, BOOKTYPE_SPELL) or nil }
end

-- "LT + A", "D-pad Up", in the chosen button style's names
function AF.SlotName(set, i)
  local pre = ({ [0] = "", "LT + ", "RT + ", "LT+RT + " })[set] or ""
  local s = pre .. ((WP.SLOT_LABELS and WP.SLOT_LABELS[i]) or "?")
  return (WP.KeysPlain and WP.KeysPlain(s)) or s
end

---------------------------------------------------------------------------
-- First controller use
---------------------------------------------------------------------------
local tried = {}           -- per spec, this session
AF.pendingFill = false
local function Spec() return GetActiveTalentGroup and GetActiveTalentGroup() or 1 end
local function Done()
  WowPadCharDB = WowPadCharDB or {}
  WowPadCharDB.autoFilled = WowPadCharDB.autoFilled or {}
  return WowPadCharDB.autoFilled
end

function AF.FirstUse()
  AF.FirstLook()
  if not On() or WP.mode ~= "controller" then return end
  local spec = Spec()
  if Done()[spec] or tried[spec] then return end
  if InCombatLockdown() then AF.pendingFill = true; return end
  if not (WP.Bar and WP.Bar.HasSlot) or #PadSlots() == 0 then return end   -- bar not built yet: next switch
  tried[spec] = true
  if not AF.PadEmpty() then Done()[spec] = true; return end   -- someone set it up already: never touched
  local n = AF.Fill(false)
  if n and n > 0 then
    Done()[spec] = true
    Say("Controller bar filled from your action bar. Edit: the gamepad button on the minimap.")
  end
end
table.insert(WP.modeHooks, function(mode) if mode == "controller" then AF.FirstUse() end end)

---------------------------------------------------------------------------
---------------------------------------------------------------------------
-- 1. A spellbook name that was not in the book at the last look is NEW. A new name is placed only when the game announced
--    THAT name as learned within AF.EVIDENCE_S seconds of it appearing (before or after). Nothing else confirms a name:
--    not a count of events, not the size of a change, not an action bar. A new name with no announcement is taken as it is
--    (a book that filled late after login, a loadout, a specialization: never placed).
-- 2. The announcements that NAME an ability (each read in this client's own files, glue-study/ex/Interface/):
--    a. CHARACTER_ADVANCEMENT_LEARN_RESULT(success, result, entryID, rank) with success true
--       (AddOns/Ascension_CharacterAdvancement/CharacterAdvancement.lua 75 / 2778: the arguments; 2783: the entry by
--       C_CharacterAdvancement.GetEntryByInternalID(entryID); FrameXML/CharacterAdvancement/CATalentBaseMixin.lua 74: one
--       spell id per rank, entry.Spells[rank]);
--    b. CHARACTER_ADVANCEMENT_UPDATE_ENTRIES_RESULT(success, result, traversalResult, entryID, rank) with success true and an
--       entry id (CharacterAdvancement.lua 79 / 2849; Ascension_CoATalents/CoATreeViewMixin.lua 138 reads only success);
--    c. WILDCARD_ENTRY_LEARNED(internalID, newRank, preRollRank) (AddOns/Ascension_WildCard/WildCard.lua 330; a
--       preRollRank means the entry was known: a rank-up, 350);
--    d. the learn REQUESTS, hooked after the call (C_CharacterAdvancement is a table of functions: FrameXML calls through
--       it): LearnID(internalID) (FrameXML/Util/CharacterAdvancementUtil.lua 156), and AddByEntryID(entryID) followed by
--       ApplyPendingBuild() (AddOns/Ascension_CharacterAdvancement/Templates/CASpellButton.lua 864-869: a click on a CoA
--       ability adds it to the pending build, then applies it); RemoveByEntryID / ClearPendingBuild / CancelPendingBuild
--       drop a pending entry. A request confirms a name only if that name then appears NEW in the book (rule 1);
--    e. the game's chat line CHAT_MSG_SYSTEM « You have learned a new spell / ability: [x] » (ERR_LEARN_SPELL_S /
--       ERR_LEARN_ABILITY_S; this client matches them itself in FrameXML/Util/WildCardUtil.lua 178-186 on CHAT_MSG_SYSTEM).
-- 3. LEARNED_SPELL_IN_TAB names nothing on this client: its only argument is the TAB number
--    (FrameXML/Ascension_Spellbook/Ascension_Spellbook.lua 687-696: `local tabID = ...`, `GetSpellTabInfo(tabID)`). It and
--    SPELLS_CHANGED only make the add-on look at the book (1.5 s later); they confirm nothing. (Build 2x read the argument
--    as a spell id: wrong on this client.)
-- 4. Rank-ups: a name already in the book is never new (the slot casts by name: the new rank is used at once). An
--    announcement of rank > 1 (a, b, d) or with a preRollRank (c) whose previous rank's spell has ANOTHER name that is or was in
--    the book is a RANK-UP: never a new placement; if the previous rank left the book, every pad slot that held it takes the new
--    one IN PLACE (the only slot this feature ever rewrites; nothing else moves). Any other announcement (the same name, a
--    previous rank never known, none readable) follows rule 1: placed if the name is new, dropped if it was in the book.
-- 5. Placement: the switch on; active only (AF.Placeable); the first free slot of AF.ORDER; never over a filled slot; never
--    twice; one chat line. Full: one line per spell per session. In a fight: queued, done after the fight (one line then),
--    only if the specialization and the switch are what they were, and the ability is still in the book.
-- 6. Writes: the pad's own slot data through WP.Bar.AssignSlot (out of combat), nothing else.
AF.EVIDENCE_S = 10
AF.SCAN_S = 1.5
AF.fullSaid = {}   -- "the pad is full" said once per spell per session
local book, scanIn, rebase = nil, nil, false
local undecided = {}   -- new name -> time it appeared (waits AF.EVIDENCE_S for its announcement)
local heard = {}       -- announced name -> { t = time, how = source, id = spell id, prev = previous rank's name }
local gone = {}        -- name -> time it left the book (a rank-up that changes the name)
local pending = {}     -- CoA entry id -> rank, added to the pending build (AddByEntryID), not applied yet
AF.queue = {}          -- placements waiting for the end of a fight { kind = "new" | "inplace", spec, ... }
AF.heard, AF.undecided = heard, undecided   -- (read by the tests and /wp debug)

local function Debug(msg) if WowPadDB and WowPadDB.debug then WP.Print(msg) end end
local function Look(delay)
  if not book then return end
  scanIn = math.min(scanIn or 999, delay or AF.SCAN_S)
  if AF.frame then AF.frame:Show() end
end

local function BookNames()
  local names, i = {}, 1
  while true do
    local n = GetSpellName(i, BOOKTYPE_SPELL)
    if not n then break end
    names[n] = i
    i = i + 1
    if i > 2000 then break end
  end
  return names
end
AF.BookNames = BookNames

local function StripRank(name)
  if type(name) ~= "string" then return nil end
  name = name:gsub("%s*%(Rank %d+%)%s*$", "")
  return name ~= "" and name or nil
end
local function SpellName(id)
  if not (id and GetSpellInfo) then return nil end
  local ok, n = pcall(GetSpellInfo, id)
  return ok and type(n) == "string" and n or nil
end
-- One announcement. prev = the previous rank's spell name when the game says it is a rank-up (rule 4).
function AF.Hear(name, how, id, prev)
  name = StripRank(name)
  if not name then return end
  heard[name] = { t = GetTime(), how = how, id = id, prev = StripRank(prev) }
  Debug(("Learned (announced by %s): %s"):format(how, name))
  Look()
end
-- A CoA entry (C_CharacterAdvancement.GetEntryByInternalID): its spell for that rank and its name. rankUp = the previous rank
-- (Wild Card's preRollRank), false = surely not a rank-up, nil = rank - 1 when rank > 1. The previous rank's name only makes it a
-- rank-up when that name is or was in the book (AF.Scan, rule 4).
function AF.HearEntry(entryID, rank, how, rankUp)
  local CA = rawget(_G, "C_CharacterAdvancement")
  if not (entryID and type(CA) == "table" and type(CA.GetEntryByInternalID) == "function") then return end
  local ok, entry = pcall(CA.GetEntryByInternalID, entryID)
  if not (ok and type(entry) == "table") then return end
  local spells = type(entry.Spells) == "table" and entry.Spells or {}
  local r = tonumber(rank) or 1
  local id = spells[math.max(r, 1)] or spells[1]
  local prevRank
  if rankUp == false then prevRank = nil
  elseif rankUp then prevRank = tonumber(rankUp)
  elseif r > 1 then prevRank = r - 1 end
  local prev = prevRank and prevRank >= 1 and SpellName(spells[prevRank]) or nil
  local name = SpellName(id) or entry.Name
  AF.Hear(name, how, id, prev)
  if type(entry.Name) == "string" and StripRank(entry.Name) ~= StripRank(name) then AF.Hear(entry.Name, how, id, prev) end
end

-- rule 2e: the game's own chat line. The patterns come from the client's strings (any language), built once.
local learnPatterns
local function LearnPatterns()
  if learnPatterns then return learnPatterns end
  learnPatterns = {}
  for _, key in ipairs({ "ERR_LEARN_SPELL_S", "ERR_LEARN_ABILITY_S" }) do
    local s = rawget(_G, key)
    if type(s) == "string" and s:find("%s", 1, true) then
      local p = s:gsub("([%^%$%(%)%.%[%]%*%+%-%?])", "%%%1"):gsub("%%s", "(.+)")
      learnPatterns[#learnPatterns + 1] = "^" .. p .. "$"
    end
  end
  return learnPatterns
end
function AF.HearChat(msg)
  if type(msg) ~= "string" then return end
  for _, p in ipairs(LearnPatterns()) do
    local what = msg:match(p)
    if what then
      local id = tonumber(what:match("|Hspell:(%d+)"))
      local name = SpellName(id) or what:match("%[(.-)%]") or what:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
      AF.Hear(name, "chat", id)
      return
    end
  end
end

-- rule 2d: the CoA learn requests, hooked after the call (each hook only if the function exists; nothing is changed in
-- what the call does).
local function HookRequests()
  local CA = rawget(_G, "C_CharacterAdvancement")
  if type(CA) ~= "table" or AF.hookedCA then return end
  AF.hookedCA = true
  local function H(fname, fn) if type(CA[fname]) == "function" then pcall(hooksecurefunc, CA, fname, fn) end end
  H("LearnID", function(id) AF.HearEntry(id, nil, "a learn request") end)
  H("AddByEntryID", function(id)
    if not id then return end
    local r
    if type(CA.GetPendingRankByEntryID) == "function" then
      local ok, pr = pcall(CA.GetPendingRankByEntryID, id)
      if ok then r = tonumber(pr) end
    end
    pending[id] = r or pending[id] or 1
  end)
  H("RemoveByEntryID", function(id) if id then pending[id] = nil end end)
  H("ClearPendingBuild", function() wipe(pending) end)
  H("CancelPendingBuild", function() wipe(pending) end)
  H("ApplyPendingBuild", function()
    for id, r in pairs(pending) do AF.HearEntry(id, r, "the applied build") end
    wipe(pending)
  end)
end
AF.HookRequests = HookRequests

local function Line(set, i, name, after)
  Say(("New on the controller bar: %s (%s)%s."):format(name, AF.SlotName(set, i), after and ", after the fight" or ""))
end
local function FullLine(name)
  if AF.fullSaid[name] then return end
  AF.fullSaid[name] = true
  Say(("The controller bar is full: %s was not placed. Y on it in the spellbook puts it where you choose."):format(name))
end

-- A new ability (rule 5). after = done from the after-the-fight queue.
local function PlaceNew(name, index, id, after)
  local d, why = AF.Placeable(name, index, id)
  if not d then Debug(("Not put on the controller bar (%s): %s"):format(why, name)); return end
  if InCombatLockdown() then
    AF.queue[#AF.queue + 1] = { kind = "new", name = name, id = id, spec = Spec() }
    return
  end
  local placed, set, i = AF.Add(d)
  if placed then Line(set, i, name, after)
  elseif set == "nobar" then AF.queue[#AF.queue + 1] = { kind = "new", name = name, id = id, spec = Spec() }
  elseif set == "full" then FullLine(name) end
end
-- A rank-up whose name changed (rule 4): every slot holding the previous rank takes the new one, in place.
local function ReplaceInPlace(old, new, index, after)
  if InCombatLockdown() then
    AF.queue[#AF.queue + 1] = { kind = "inplace", old = old, name = new, spec = Spec() }
    return
  end
  local Bar = WP.Bar
  for _, si in ipairs(PadSlots()) do
    local cur = Bar.SlotData(si[1], si[2])
    if cur and cur.kind == "spell" and cur.name == old then
      local d = { kind = "spell", name = new, icon = (GetSpellTexture and GetSpellTexture(index, BOOKTYPE_SPELL)) or cur.icon }
      if Bar.AssignSlot(si[1], si[2], d) then
        Say(("Controller bar: %s replaces %s on %s%s."):format(new, old, AF.SlotName(si[1], si[2]),
            after and ", after the fight" or ""))
      end
    end
  end
end
local function OnPad(name)
  local Bar = WP.Bar
  for _, si in ipairs(PadSlots()) do
    local cur = Bar.SlotData(si[1], si[2])
    if cur and cur.kind == "spell" and cur.name == name then return true end
  end
  return false
end

-- The after-the-fight queue (rule 5): each entry only if nothing it depends on changed.
function AF.RunQueue()
  if InCombatLockdown() or #AF.queue == 0 then return end
  local q = AF.queue
  AF.queue = {}
  local now = BookNames()
  for _, e in ipairs(q) do
    if e.spec ~= Spec() then
      Debug(("Not put on the controller bar: the specialization changed (%s)"):format(e.name))
    elseif not AF.AutoPlaceOn() then
      Debug(("Not put on the controller bar: the switch is off now (%s)"):format(e.name))
    elseif not now[e.name] then
      Debug(("Not put on the controller bar: no longer in the spellbook (%s)"):format(e.name))
    elseif e.kind == "inplace" then
      if not now[e.old] then ReplaceInPlace(e.old, e.name, now[e.name], true) end
    else
      PlaceNew(e.name, now[e.name], e.id, true)
    end
  end
end

local function Expired(t0, t) return t - t0 > AF.EVIDENCE_S end
function AF.Scan()
  local t = GetTime()
  local now = BookNames()
  if not book or rebase then
    book, rebase = now, false
    wipe(undecided); wipe(heard); wipe(gone)
    return 0
  end
  for n in pairs(now) do if not book[n] and not undecided[n] then undecided[n] = t end end
  for n in pairs(book) do if not now[n] then gone[n] = t end end
  book = now
  local news, swaps = {}, {}
  for n, ev in pairs(heard) do
    local prevKnown = ev.prev and ev.prev ~= n and (now[ev.prev] or (gone[ev.prev] and not Expired(gone[ev.prev], t)))
    if Expired(ev.t, t) then
      heard[n] = nil
    elseif prevKnown then
      -- rule 4: a rank-up. Never a new placement; in place when the name changed and the previous rank left the book.
      if now[n] then
        if prevKnown and not now[ev.prev] then swaps[#swaps + 1] = { old = ev.prev, new = n } end
        heard[n], undecided[n] = nil, nil
      end
    elseif undecided[n] then
      news[#news + 1] = { name = n, id = ev.id }          -- rule 1: new AND announced
      heard[n], undecided[n] = nil, nil
    elseif now[n] then
      heard[n] = nil                                      -- announced, but not new (a rank-up told by chat, a relearn)
    end
  end
  for n, t0 in pairs(undecided) do
    if Expired(t0, t) then
      undecided[n] = nil
      Debug(("New in the spellbook with no learn announced: %s (taken as it is)"):format(n))
    end
  end
  for n, t0 in pairs(gone) do if Expired(t0, t) then gone[n] = nil end end
  if next(undecided) or next(heard) then Look(AF.EVIDENCE_S + 0.1) end   -- the expiry look
  local on = AF.AutoPlaceOn()
  if on then
    table.sort(news, function(a, b) return (now[a.name] or 0) < (now[b.name] or 0) end)   -- spellbook order
    for _, s in ipairs(swaps) do if OnPad(s.old) then ReplaceInPlace(s.old, s.new, now[s.new]) end end
    for _, e in ipairs(news) do PlaceNew(e.name, now[e.name], e.id) end
  elseif #news > 0 then
    Debug("New abilities not put on the controller bar: the switch is off for this character")
  end
  AF.RunQueue()
  return #news
end

local ev = CreateFrame("Frame")
AF.frame = ev
for _, e in ipairs({ "PLAYER_LOGIN", "PLAYER_ENTERING_WORLD", "LEARNED_SPELL_IN_TAB", "SPELLS_CHANGED",
                     "PLAYER_REGEN_ENABLED", "ACTIVE_TALENT_GROUP_CHANGED", "CHAT_MSG_SYSTEM",
                     "CHARACTER_ADVANCEMENT_LEARN_RESULT", "CHARACTER_ADVANCEMENT_UPDATE_ENTRIES_RESULT",
                     "WILDCARD_ENTRY_LEARNED" }) do
  pcall(ev.RegisterEvent, ev, e)   -- (an event this client does not know is skipped)
end
local function Yes(v) return v == true or v == 1 end
ev:SetScript("OnEvent", function(self, event, a1, a2, a3, a4, a5)
  if event == "PLAYER_LOGIN" then
    AF.FirstLook()
    HookRequests()
  elseif event == "PLAYER_ENTERING_WORLD" then
    if not book then book = BookNames() end          -- the baseline: what the character knows at login
    HookRequests()
  elseif event == "PLAYER_REGEN_ENABLED" then
    if AF.pendingFill then AF.pendingFill = false; AF.FirstUse() end
    if #AF.queue > 0 then Look(0.5) end
  elseif event == "ACTIVE_TALENT_GROUP_CHANGED" then
    -- the other spec's spells are not "new": take the book as it is then
    rebase = true; Look(1.5)
    if WP.mode == "controller" then AF.FirstUse() end
  elseif event == "CHAT_MSG_SYSTEM" then
    AF.HearChat(a1)
  elseif event == "CHARACTER_ADVANCEMENT_LEARN_RESULT" then
    if Yes(a1) then AF.HearEntry(a3, a4, "Character Advancement") end
  elseif event == "CHARACTER_ADVANCEMENT_UPDATE_ENTRIES_RESULT" then
    if Yes(a1) and a4 then AF.HearEntry(a4, a5, "Character Advancement") end
  elseif event == "WILDCARD_ENTRY_LEARNED" then
    local pre = tonumber(a3)
    AF.HearEntry(a1, a2, "Wild Card", (pre and pre > 0) and pre or false)   -- no preRollRank: a new entry (WildCard.lua 350)
  else
    Look()                                           -- LEARNED_SPELL_IN_TAB, SPELLS_CHANGED: look; they confirm nothing
  end
end)
ev:SetScript("OnUpdate", function(self, elapsed)
  if not scanIn then self:Hide(); return end
  scanIn = scanIn - elapsed
  if scanIn > 0 then return end
  scanIn = nil
  self:Hide()
  AF.Scan()
end)
ev:Hide()

---------------------------------------------------------------------------
-- /wp fill [all | on | off]
---------------------------------------------------------------------------
function AF.Command(arg)
  arg = (arg or ""):lower()
  if arg == "off" or arg == "on" then
    WowPadDB.autoFill = arg == "on"
    WP.Print("Fill an empty controller bar from the action bars at first use: " .. arg)
    return
  end
  if InCombatLockdown() then WP.Print("Leave combat first."); return end
  local n = AF.Fill(arg == "all")
  if not n then WP.Print("The controller bar is not ready yet."); return end
  WP.Print(("Controller bar: %d slot(s) filled from your action bars%s."):format(n,
           arg == "all" and " (whole bar replaced)" or " (empty slots only; /wp fill all replaces everything)"))
end

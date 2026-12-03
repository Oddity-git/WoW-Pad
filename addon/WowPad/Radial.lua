-- Radial.lua - the Start button's main menu wheel (fixed position and size).
--
-- 8 wedges per page, LB/RB change page, D-pad or right-stick pointer selects,
-- A opens, B or Start closes. Every wedge is a secure button that runs a
-- macro (or, for entries with a click field, clicks a named button), so
-- opening panels doesn't taint the UI. Out of combat only (showing a frame
-- full of secure buttons is blocked in combat). Also provides the wheel art
-- shared with the utility ring (WP.BuildWheelArt).

local WP = WowPad

local PAGES = {
  {
    { "Character",  "Interface\\Icons\\INV_Helmet_25",          open = "CHARACTER" },
    { "Bags",       "Interface\\Icons\\INV_Misc_Bag_08",        open = "BAGS" },
    { "Spellbook",  "Interface\\Icons\\INV_Misc_Book_09",       open = "SPELLBOOK" },
    { "Talents",    "Interface\\Icons\\Ability_Marksmanship",   open = "TALENTS" },
    { "Game Menu",  "Interface\\Icons\\INV_Misc_Gear_01",       macro = "/run WowPad.ToggleGameMenu()" },
    { "World Map",  "Interface\\Icons\\INV_Misc_Map_01",        open = "MAP" },
    { "Social",     "Interface\\Icons\\INV_Letter_15",          open = "SOCIAL" },
    { "Quest Log",  "Interface\\Icons\\INV_Misc_Note_01",       open = "QUESTLOG" },
  },
  {
    { "Achievements",   "Interface\\Icons\\Achievement_General",    open = "ACHIEVEMENTS" },
    { "Dungeon Finder", "Interface\\Icons\\INV_Misc_GroupNeedMore",    open = "LFD" },
    { "PvP",            "Interface\\Icons\\INV_BannerPVP_02",          open = "PVP" },
    { "Guild",          "Interface\\Icons\\INV_Shirt_GuildTabard_01",  open = "GUILD" },
    { "Controller",     "Interface\\Icons\\INV_Misc_QuestionMark",     macro = "/run WowPad.ShowInfo()" },
    { "Calendar",       "Interface\\Icons\\INV_Misc_PocketWatch_01",
      macro = "/run if not IsAddOnLoaded('Blizzard_Calendar') then LoadAddOn('Blizzard_Calendar') end Calendar_Toggle()" },
    { "Macros",         "Interface\\Icons\\INV_Misc_Note_06",          macro = "/macro" },
    { "Chat",           "Interface\\Icons\\Spell_Holy_PrayerOfSpirit", macro = "/run ChatFrame_OpenChat('')" },
  },
  {
    { "Edit Bar",       "Interface\\Icons\\Trade_Engineering",          macro = "/run WowPad.ToggleEdit()" },
    { "Blizzard Bars",  "Interface\\Icons\\INV_Misc_EngGizmos_01",       macro = "/run WowPad.ToggleBlizzBars()" },
    { "Crosshair",      "Interface\\Icons\\Ability_Hunter_SniperShot",       macro = "/run WowPad.ToggleCrosshair()" },
    { "Bar Visibility", "Interface\\Icons\\Spell_Shadow_DetectInvisibility", macro = "/run WowPad.Bar.ToggleAlways()" },
  },
  -- The mount wedge: secure /dismount when mounted on the ground (never in flight), else WP.PadMount below. It starts a cast
  -- rather than opening a window; Nav's « A at once on the wheel » exemption still holds for it: no buy, sell, accept, send,
  -- spend, delete or bind, and the wheel always opens on page 1, so it takes an LB first.
  {
    [2] = { "Mount",        "Interface\\Icons\\Ability_Mount_RidingHorse", macro = "/dismount [mounted,noflying]\n/run WowPad.PadMount()" },
  },
}
local PAGE_TITLES = { "Main Menu", "Social & Tools", "Controller", "Quick Actions" }

-- Plugin API: allow external add-ons to register custom Start-wheel wedges or pages cleanly.
function WP.RegisterRadialWedge(pageIndex, slot, entry)
  if type(pageIndex) ~= "number" or pageIndex < 1 or pageIndex > (#PAGES + 1) or math.floor(pageIndex) ~= pageIndex then return false end
  if type(slot) ~= "number" or slot < 1 or slot > 8 or math.floor(slot) ~= slot or type(entry) ~= "table" then return false end
  PAGES[pageIndex] = PAGES[pageIndex] or {}
  if not PAGE_TITLES[pageIndex] then PAGE_TITLES[pageIndex] = "Page " .. pageIndex end
  PAGES[pageIndex][slot] = entry
  return true
end
function WP.RegisterRadialPage(title, entries)
  local idx = #PAGES + 1
  PAGES[idx] = type(entries) == "table" and entries or {}
  PAGE_TITLES[idx] = type(title) == "string" and title or ("Page " .. idx)
  return idx
end

-- Mount helper: summons the character's preferred mount (WowPadCharDB.padMount) or a random usable mount.
-- Mounts that fail in the current zone (e.g. a flying mount in a ground-only zone) are skipped until all fail.
local mountState = { seen = false, failed = {}, pending = nil }
WP.mountState = mountState
local function MountZone() return (GetRealZoneText and GetRealZoneText()) or "?" end
local function MountSpell(index)
  local _, _, spellID = GetCompanionInfo("MOUNT", index)
  return spellID
end
function WP.PadMount()
  if IsFlying and IsFlying() then WP.Print("Land first."); return nil end
  if IsMounted and IsMounted() then return nil end
  local n = GetNumCompanions and tonumber(GetNumCompanions("MOUNT")) or 0
  if n < 1 then
    WP.Print(mountState.seen and "You have no mount yet." or "Mounts are still loading, try again.")
    return nil
  end
  local zone = MountZone()
  local failed = mountState.failed[zone] or {}
  local choices, saved = {}, WowPadCharDB and WowPadCharDB.padMount
  for i = 1, n do
    local spell = MountSpell(i)
    if not failed[spell] then
      if spell and spell == saved then choices = { i }; break end
      choices[#choices + 1] = i
    end
  end
  if #choices == 0 then
    mountState.failed[zone] = nil
    for i = 1, n do choices[i] = i end
  end
  local index = choices[math.random(#choices)]
  mountState.pending = { spell = MountSpell(index), zone = zone, at = GetTime() }
  CallCompanion("MOUNT", index)
  return index
end
function WP.PadMountEvent(event, unit)
  if event == "COMPANION_UPDATE" then mountState.seen = true end
  local p = mountState.pending
  if not p then return end
  if GetTime() - p.at > 10 then mountState.pending = nil; return end
  if (event == "UNIT_AURA" or event == "COMPANION_UPDATE") and IsMounted and IsMounted() then
    WowPadCharDB = WowPadCharDB or {}
    WowPadCharDB.padMount = p.spell
    mountState.pending = nil
  elseif ((event == "UNIT_SPELLCAST_FAILED" or event == "UNIT_SPELLCAST_INTERRUPTED") and unit == "player")
      or (event == "UI_ERROR_MESSAGE" and GetTime() - p.at < 2) then
    mountState.failed[p.zone] = mountState.failed[p.zone] or {}
    if p.spell then mountState.failed[p.zone][p.spell] = true end
    if WowPadCharDB and WowPadCharDB.padMount == p.spell then WowPadCharDB.padMount = nil end
    mountState.pending = nil
  end
end
local mountEvents = CreateFrame("Frame")
for _, e in ipairs({ "COMPANION_UPDATE", "UNIT_AURA", "UNIT_SPELLCAST_FAILED", "UNIT_SPELLCAST_INTERRUPTED",
                         "UI_ERROR_MESSAGE" }) do
  mountEvents:RegisterEvent(e)
end
mountEvents:SetScript("OnEvent", function(_, event, unit) WP.PadMountEvent(event, unit) end)
-- (SharedXML/EscapeMenu.xml; its micro button shows / hides it with ShowUIPanel / HideUIPanel); there is no `GameMenuFrame`,
-- so the old wedge macro raised « attempt to index global 'GameMenuFrame' (a nil value) ». The frame is looked up when the
-- wedge is pressed: EscapeMenu, else the stock GameMenuFrame, else the game's ToggleGameMenu() (the Escape key's whole cascade:
-- it closes a popup / window or clears the target before it shows the menu, so it is the last resort). Never indexes a nil.
-- Returns what it used (nil when the client has none of them).
function WP.GameMenuFrame()
  local f = _G.EscapeMenu or _G.GameMenuFrame
  if type(f) == "table" and f.IsShown then return f end
  return nil
end
function WP.ToggleGameMenu()
  local f = WP.GameMenuFrame()
  if f then
    if f:IsShown() then HideUIPanel(f) else ShowUIPanel(f) end
    return f:GetName()
  end
  if type(_G.ToggleGameMenu) == "function" then _G.ToggleGameMenu(); return "ToggleGameMenu" end
  return nil
end

-- its own "Character Advancement" window, frame Collections, key N, and the stock
-- ToggleTalentFrame() opens nothing). When A opens an entry, the ways below are
-- tried in order until a window really opens or closes (checked at once and
-- again 0.2 s later):
--   1. the binding command on the game's default key for it (N, P, C ...), as the
--      client itself defines it, when it looks like a window toggle;
--   2. the stock binding commands (RunBinding, unprotected bindings only);
--   3. the stock toggle function;
--   4. a window frame the client is known to use for it (ShowUIPanel / Hide).
-- The way that worked is remembered for the session. If none does, the entry is
-- greyed and A prints why (never silent). /wp menu prints what each entry would run.
local OPENERS = {
  CHARACTER    = { key = "C", cmds = { "TOGGLECHARACTER0" }, frames = { "CharacterFrame" },
                   fn = function() ToggleCharacter("PaperDollFrame") end },
  BAGS         = { key = "B", cmds = { "OPENALLBAGS", "TOGGLEBACKPACK" }, bags = true,
                   fn = function() OpenAllBags() end },
  SPELLBOOK    = { key = "P", cmds = { "TOGGLESPELLBOOK" }, frames = { "AscensionSpellbookFrame", "SpellBookFrame" },
                   fn = function() ToggleSpellBook(BOOKTYPE_SPELL) end },
  TALENTS      = { key = "N", cmds = { "TOGGLETALENTS" }, frames = { "Collections", "PlayerTalentFrame" },
                   fn = function() ToggleTalentFrame() end },
  MAP          = { key = "M", cmds = { "TOGGLEWORLDMAP" }, frames = { "WorldMapFrame" },
                   fn = function() ToggleFrame(WorldMapFrame) end },
  SOCIAL       = { key = "O", cmds = { "TOGGLESOCIAL" }, frames = { "FriendsFrame" },
                   fn = function() ToggleFriendsFrame() end },
  QUESTLOG     = { key = "L", cmds = { "TOGGLEQUESTLOG" }, frames = { "QuestLogFrame" },
                   fn = function() ToggleFrame(QuestLogFrame) end },
  ACHIEVEMENTS = { key = "Y", cmds = { "TOGGLEACHIEVEMENT" }, frames = { "AchievementFrame" },
                   fn = function() ToggleAchievementFrame() end },
  LFD          = { key = "I", cmds = { "TOGGLELFGPARENT" }, frames = { "LFDParentFrame" },
                   fn = function() ToggleLFDParentFrame() end },
  PVP          = { key = "H", cmds = { "TOGGLECHARACTER4" }, frames = { "PVPParentFrame", "PVPFrame" },
                   fn = function() TogglePVPFrame() end },
  GUILD        = { cmds = { "TOGGLEGUILDTAB" }, frames = { "FriendsFrame" },
                   fn = function() ToggleFriendsFrame(3) end },
}
WP.RADIAL_OPENERS = OPENERS

-- Binding commands that are never a window toggle (movement, casting, camera,
-- sound / UI switches...): a default key bound to one of these is skipped.
local NOT_A_WINDOW = {
  TOGGLEAUTORUN = true, TOGGLERUN = true, TOGGLESHEATH = true, TOGGLEUI = true, TOGGLESOUND = true,
  TOGGLEMUSIC = true, TOGGLEFPS = true, TOGGLEACTIONBARLOCK = true, TOGGLEAUTOSELFCAST = true,
  TOGGLESELFMUTE = true, TOGGLEMINIMAP = true, TOGGLEMINIMAPROTATION = true, TOGGLEWORLDMAPSIZE = true,
  TOGGLECHANNELPULLOUT = true, TOGGLEBATTLEFIELDMINIMAP = true, TOGGLESTATS = true, SCREENSHOT = true,
}
local function LooksLikeToggle(cmd, own)
  if type(cmd) ~= "string" or cmd == "" or NOT_A_WINDOW[cmd] then return false end
  if own[cmd] then return true end
  if (WP.IsActionBarCommand and WP.IsActionBarCommand(cmd)) or cmd:find("^CLICK ") then return false end
  if cmd:find("^MOVE") or cmd:find("^STRAFE") or cmd:find("^TURN") or cmd:find("^PITCH") or cmd:find("^CAMERA")
     or cmd:find("^TARGET") or cmd:find("^INTERACT") or cmd:find("^JUMP") or cmd:find("^SIT") then return false end
  -- Another entry's stock command on this key would open the wrong window.
  for _, o in pairs(OPENERS) do
    for _, c in ipairs(o.cmds) do if c == cmd then return false end end
  end
  return cmd:find("TOGGLE") or cmd:find("OPEN") or cmd:find("SHOW") or cmd:find("FRAME") or cmd:find("WINDOW")
      or cmd:find("PANEL") or cmd:find("TALENT") or cmd:find("ADVANCEMENT") or cmd:find("COLLECTION") or false
end

-- The ways to try for one entry, as { label, function }.
local function Ways(id)
  local o = OPENERS[id]
  local list = {}
  if not o then return list end
  local own, done = {}, {}
  for _, c in ipairs(o.cmds) do own[c] = true end
  local function cmdWay(cmd)
    if done[cmd] then return end
    done[cmd] = true
    list[#list + 1] = { "binding " .. cmd, function() RunBinding(cmd) end }
  end
  if o.key and GetBindingAction then
    local cmd = GetBindingAction(o.key)
    if LooksLikeToggle(cmd, own) then cmdWay(cmd) end
  end
  for _, c in ipairs(o.cmds) do
    if WP.HasBindingCommand and WP.HasBindingCommand(c) then cmdWay(c) end
  end
  if o.fn then list[#list + 1] = { "stock function", o.fn } end
  for _, n in ipairs(o.frames or {}) do
    list[#list + 1] = { "frame " .. n, function(t)
      local f = _G[n]
      if type(f) ~= "table" or not f.IsShown then error("no frame " .. n) end
      -- Close it only if it was open before A (a slow earlier way may have just opened it).
      if not f:IsShown() then ShowUIPanel(f)
      elseif not t or ("," .. (t.start or "") .. ","):find("," .. n .. ",", 1, true) then HideUIPanel(f) end
    end }
  end
  return list
end

-- What is open: UI panels, special (Esc-closable) frames, bags, the entry's own
-- frames. WowPad's own frames (the wheel itself) don't count.
local function Snapshot(o)
  local s = {}
  local function add(f)
    if type(f) == "table" and f.IsShown and f:IsShown() then
      local n = f.GetName and f:GetName()
      if not (n and n:find("^WowPad")) then s[#s + 1] = n or tostring(f) end
    end
  end
  if GetUIPanel then
    for _, side in ipairs({ "left", "center", "right", "doublewide", "fullscreen" }) do add(GetUIPanel(side)) end
  end
  for _, n in ipairs(UISpecialFrames) do add(_G[n]) end
  for i = 1, NUM_CONTAINER_FRAMES or 13 do add(_G["ContainerFrame" .. i]) end
  for _, n in ipairs(o and o.frames or {}) do add(_G[n]) end
  for _, n in ipairs(WP.EXTRA_WINDOWS or {}) do add(_G[n]) end
  table.sort(s)
  return table.concat(s, ",")
end

local worked, broken = {}, {}     -- id -> way label that worked / true when nothing did
local trial                       -- the attempt in progress
local trialFrame = CreateFrame("Frame")
trialFrame:Hide()

local function Finish(ok)
  local t = trial
  trial = nil
  trialFrame:Hide()
  if not t then return end
  if ok then
    worked[t.id] = t.ways[t.i][1]
    broken[t.id] = nil
  else
    broken[t.id] = true
    WP.Print(("%s: this game has no window WowPad can open for it (tried %d ways; /wp menu lists them)."):format(
      t.label or t.id, #t.ways))
  end
end

local function TryNext()
  local t = trial
  while t and t.i < #t.ways do
    if InCombatLockdown() then Finish(false) return end
    t.i = t.i + 1
    local before = Snapshot(t.o)
    local okCall = pcall(t.ways[t.i][2], t)
    if okCall then
      if Snapshot(t.o) ~= before then Finish(true) return end
      -- Some windows open a frame later (data from the server, load on demand): wait a little.
      t.before, t.wait = before, 0.2
      trialFrame:Show()
      return
    end
  end
  Finish(false)
end

trialFrame:SetScript("OnUpdate", function(self, elapsed)
  local t = trial
  if not t then self:Hide() return end
  t.wait = t.wait - elapsed
  if t.wait > 0 then return end
  self:Hide()
  if Snapshot(t.o) ~= t.before then Finish(true) else TryNext() end
end)

-- Called by the wedge macro (/run WowPad.RadialOpen("TALENTS")).
function WP.RadialOpen(id, label)
  if InCombatLockdown() then return end
  if trial then return end                 -- one attempt at a time
  local ways = Ways(id)
  -- The way that worked before goes first.
  if worked[id] then
    for i, w in ipairs(ways) do
      if w[1] == worked[id] then table.remove(ways, i); table.insert(ways, 1, w); break end
    end
  end
  trial = { id = id, o = OPENERS[id], ways = ways, i = 0, label = label, start = Snapshot(OPENERS[id]) }
  TryNext()
end

function WP.RadialBroken(id) return broken[id] == true end

-- /wp menu: what each entry would try, in order (and what worked).
function WP.RadialInfo()
  local ids = {}
  for id in pairs(OPENERS) do ids[#ids + 1] = id end
  table.sort(ids)
  for _, id in ipairs(ids) do
    local o, names = OPENERS[id], {}
    for _, w in ipairs(Ways(id)) do names[#names + 1] = w[1] end
    WP.Print(("%s key %s=%s: %s%s%s"):format(id, tostring(o.key or "-"),
      tostring(o.key and GetBindingAction(o.key) or "-"), table.concat(names, " > "),
      worked[id] and (" | worked: " .. worked[id]) or "", broken[id] and " | NOTHING OPENED" or ""))
  end
end

local RADIUS, WEDGE = 128, 36     -- [COA-UI-4]: generous room under icon so gold focus ring never clips label
local WHEEL = 400                 -- wheel diameter
local TEX = "Interface\\AddOns\\WowPad\\Textures\\"

local R = CreateFrame("Frame", "WowPadRadial", UIParent)
R:SetSize(420, 470)
R:SetPoint("CENTER", UIParent, "CENTER", 380, 30)
R:SetFrameStrata("DIALOG")
R:EnableMouse(true)
R:Hide()
WP.Radial = R
table.insert(WP.overlays, R)

-- « WHEEL closed (controller state released) » and the wheel stayed on the screen, because nothing told this file). Hide it if it
-- is shown: never a toggle (a wheel already closed stays closed), nothing in a fight (the wheel holds secure buttons; Core.lua
-- closes it at every fight's start anyway).
-- WowPadStart's PostClick when IT opened the wheel (below), and cleared at every hide and every other opening (R.Toggle from a macro, a key
-- binding, /wp edit's R:Show): a wheel opened any other way is never closed by an owed close or one of its bounded resends.
R.byPadStart = false   -- (cleared in R's own OnHide below: a SetScript there would drop a hook set here)
local wheelClose = CreateFrame("Button", "WowPadWheelClose", UIParent)
wheelClose:RegisterForClicks("AnyDown")
wheelClose:SetScript("OnClick", function()
  if not R:IsShown() or InCombatLockdown() then return end
  if not R.byPadStart then return end
  -- let go of: the close, which a mouse session's unplug now queues and delivers at the next wake, leaves it (and its mover) alone. The
  -- same holds for a Start-opened wheel when the editing began after it: the editing shows the mover box, whoever opened the wheel.
  if (WP.Bar and WP.Bar.editing) or (R.mover and R.mover.IsShown and R.mover:IsShown()) then return end
  R:Hide()
  if WowPadDB and WowPadDB.debug and WP.Print then WP.Print("Wheel closed: the controller let go of it (unplugged).") end
end)

-- Edit bar layout: the wheel shows with a mover box (drag to move, mouse
-- wheel to resize; Snap.lua). Saved in WowPadDB.movers.radial.
WP.MakeMover(R, "radial", "Main menu")
local shownForEdit = false
function WP.RadialSetEditing(on)
  if InCombatLockdown() then return end
  if on then
    if not R:IsShown() then R.byPadStart = false; R:Show(); shownForEdit = true end
    R.mover:Show()
  else
    R.mover:Hide()
    if shownForEdit then R:Hide(); shownForEdit = false end
  end
end
table.insert(WP.setupHooks, function() WP.ApplyMoverPos(R) end)

-- Wheel art (WowPad's own, scripts/make_radial_art.py): translucent wedges,
-- bronze frame. One quarter frame and two wedge shapes, turned into place in
-- 90 degree steps with SetTexCoord.
local ROT = {
  [0] = { 0, 0, 0, 1, 1, 0, 1, 1 },
  [1] = { 0, 1, 1, 1, 0, 0, 1, 0 },   -- 90 degrees clockwise
  [2] = { 1, 1, 1, 0, 0, 1, 0, 0 },
  [3] = { 1, 0, 0, 0, 1, 1, 0, 1 },
}
local function Turn(tex, k) tex:SetTexCoord(unpack(ROT[k % 4])) end

-- Shared wheel art: also used by the utility ring (ActionBar.lua). Returns
-- the hub frame and a Highlight(index or nil) function (1 = top, clockwise).
-- [COA-UI-4]: Warm Obsidian Dark Flat RPG wheel tiles + gold selection glow.
local FILL, FILL_SEL, GLOW = { 0.08, 0.095, 0.125, 0.90 }, { 0.16, 0.20, 0.27, 0.96 }, { 0.90, 0.72, 0.29, 0.85 }
function WP.BuildWheelArt(parent, size)
  local hub = CreateFrame("Frame", nil, parent)
  hub:SetSize(size, size)
  hub:SetFrameLevel(parent:GetFrameLevel())   -- under the wedge buttons
  local fills, glows = {}, {}
  for i = 1, 8 do                       -- 1 = top, clockwise
    local k, shape = math.floor((i - 1) / 2), (i % 2 == 1) and "0" or "45"
    local f = hub:CreateTexture(nil, "BACKGROUND")
    f:SetTexture(TEX .. "radial_wedge" .. shape)
    f:SetAllPoints()
    Turn(f, k)
    f:SetVertexColor(unpack(FILL))
    fills[i] = f
    local g = hub:CreateTexture(nil, "BORDER")
    g:SetTexture(TEX .. "radial_glow" .. shape)
    g:SetAllPoints()
    g:SetBlendMode("ADD")
    Turn(g, k)
    g:SetVertexColor(unpack(GLOW))
    g:Hide()
    glows[i] = g
  end
  for _, spot in ipairs({ { "TOPRIGHT", 0 }, { "BOTTOMRIGHT", 1 }, { "BOTTOMLEFT", 2 }, { "TOPLEFT", 3 } }) do
    local t = hub:CreateTexture(nil, "ARTWORK")
    t:SetTexture(TEX .. "radial_frame")
    t:SetSize(size / 2, size / 2)
    t:SetPoint(spot[1])
    Turn(t, spot[2])
  end
  local selected
  local function Highlight(idx)
    if idx == selected then return end
    if selected then fills[selected]:SetVertexColor(unpack(FILL)); glows[selected]:Hide() end
    selected = idx
    if idx then fills[idx]:SetVertexColor(unpack(FILL_SEL)); glows[idx]:Show() end
  end
  return hub, Highlight, fills
end

local hub, Highlight, wheelFills = WP.BuildWheelArt(R, WHEEL)
hub:SetPoint("CENTER", 0, 10)

local title = R:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
title:SetPoint("TOP", 0, 0)
title:SetText("Main Menu")
-- LB  o o o  RB   (current page in gold)
local pageBar = CreateFrame("Frame", nil, R)
pageBar:SetSize(10, 14)
pageBar:SetPoint("TOP", title, "BOTTOM", 0, -6)
local dots = {}
local lbText = pageBar:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
local rbText = pageBar:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
WP.KeyText(lbText, "LB"); WP.KeyText(rbText, "RB")
local function LayoutDots(n)
  local gap = 14
  pageBar:SetWidth(n * gap)
  for i = 1, n do
    local d = dots[i]
    if not d then
      d = pageBar:CreateTexture(nil, "OVERLAY")
      d:SetTexture(TEX .. "dot")   -- white, so the colour below shows (disc is dark)
      d:SetSize(9, 9)
      dots[i] = d
    end
    d:ClearAllPoints()
    d:SetPoint("CENTER", pageBar, "LEFT", (i - 0.5) * gap, 0)
  end
  lbText:SetPoint("RIGHT", pageBar, "LEFT", -6, 0)
  rbText:SetPoint("LEFT", pageBar, "RIGHT", 6, 0)
end
local hint = WP.NewKeyLine(R, "GameFontHighlightSmall", 18)   -- icons level with the words (Glyphs.lua)
hint:SetPoint("BOTTOM", 0, 2)
hint:SetParts({ { key = "A", text = "open" }, { key = "B", text = "close" }, { key = "LB/RB", text = "page" } }, 10)

local wedges, page = {}, 1

function R.Page(step)
  if InCombatLockdown() then return end
  page = (page - 1 + step) % #PAGES + 1
  title:SetText(PAGE_TITLES[page] or "Main Menu")
  local entries = PAGES[page]
  for i, w in ipairs(wedges) do
    local e = entries[i]
    if wheelFills and wheelFills[i] then wheelFills[i]:SetAlpha(e and 1 or 0.16) end
    if e then
      w.icon:SetTexture(e[2])
      w.label:SetText(e[1])
      if e.click then
        w:SetAttribute("type", "click")
        w:SetAttribute("clickbutton", _G[e.click])
        w:SetAttribute("macrotext", nil)
      else
        w:SetAttribute("type", "macro")
        w:SetAttribute("macrotext", e.open and ("/run WowPad.RadialOpen(%q, %q)"):format(e.open, e[1]) or e.macro)
        w:SetAttribute("clickbutton", nil)
      end
      local dead = e.open and WP.RadialBroken(e.open)
      w.icon:SetDesaturated(dead and true or false)
      w.icon:SetVertexColor(dead and 0.5 or 1, dead and 0.5 or 1, dead and 0.5 or 1)
      w.label:SetTextColor(dead and 0.5 or 1, dead and 0.5 or 1, dead and 0.5 or 1)
      w:Show()
    else
      w:Hide()
    end
  end
  LayoutDots(#PAGES)
  for i, d in ipairs(dots) do
    if i == page then d:SetVertexColor(1, 0.82, 0.2, 1); d:SetSize(11, 11)
    else d:SetVertexColor(0.55, 0.55, 0.55, 0.8); d:SetSize(8, 8) end
  end
  if WP.Nav then WP.Nav.Select(nil) end
end

function R.Toggle()
  if InCombatLockdown() then
    WP.Print("The main menu isn't available in combat yet.")
    return
  end
  if R:IsShown() then R:Hide() return end
  page = 1
  R.Page(0)
  R.byPadStart = false
  R:Show()
end

table.insert(WP.setupHooks, function()
  for i = 1, 8 do
    local angle = math.rad(90 - (i - 1) * 45)
    local w = CreateFrame("Button", "WowPadRadialWedge" .. i, R, "SecureActionButtonTemplate")
    w:SetSize(WEDGE, WEDGE)
    w:SetPoint("CENTER", R, "CENTER", math.cos(angle) * RADIUS, math.sin(angle) * RADIUS + 18)
    w:RegisterForClicks("AnyUp") -- one toggle per click (Nav A uses :Click())
    w.icon = w:CreateTexture(nil, "ARTWORK")
    w.icon:SetAllPoints()
    w.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    w.label = w:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    w.label:SetFont(STANDARD_TEXT_FONT, 11, "OUTLINE")
    w.label:SetPoint("TOP", w, "BOTTOM", 0, -10)
    w.index = i
    w:HookScript("OnClick", function() if not InCombatLockdown() then R:Hide() end end)
    wedges[i] = w
  end
  R.Page(0)
end)

-- bags icon and quest log, its in diagonal ». Why the diagonals failed: the DLL
-- sent no direction for this wheel, only pointer motion (right stick -> relative
-- mouse moves, clamped to the window), and this code read the direction of that
-- motion. Picking Character (straight up) drives the pointer to the top edge and
-- leaves it there; the next up-right push then moves it only to the right along
-- the edge (up is clamped away), so Bags (up-right) turned into Spellbook (right)
-- and Quest Log (up-left) into Social (left). Holding a diagonal more than about
-- 0.6 s did the same from the middle of the screen. Now:
--     set while the wheel is shown) and sends the stick's ANGLE as 8 sectors of
--     45 degrees with hysteresis (RING_DIR_n, the utility ring's signals; routed
--     here by WP.RingDirSignal). The pointer does not move, so no edge.
--  2. Older DLL / mouse: the motion reading stays, with the same 8 sectors and
--     hysteresis, a travel threshold relative to the screen height, and samples
--     taken while the pointer sits on a screen edge ignored (they are clamped).
--     the wheel opened (see 2. below), controller mode only.
--     "the wheel is open" (mapper.cpp WheelPath) and looks at the cursor on the
--     screen, not only at SetCursor calls; the wheel cursor is still set here.
--  3. D-pad: two buttons together (within DPAD_COMBO_S) = the diagonal wedge; up /
--     down alone = top / bottom wedge; left / right alone step round the ring
--     (anticlockwise / clockwise), so every wedge is reachable with the D-pad alone.
-- A opens, B closes: unchanged (Nav.lua).
local SECTOR, HYST = 45, 8                -- degrees: sector width, extra margin to leave the current one
WP.RADIAL_HYST = HYST
-- Wedge (1 = up, clockwise) for a direction in degrees (0 = right, 90 = up), keeping
-- `cur` while the direction is within 22.5 + HYST degrees of its centre.
function WP.RadialSector(deg, cur)
  local idx = math.floor(((90 - deg) % 360 + SECTOR / 2) / SECTOR) % 8 + 1
  if cur and cur >= 1 and cur <= 8 then
    local centre = 90 - (cur - 1) * SECTOR
    local d = math.abs(((deg - centre) + 180) % 360 - 180)
    if d <= SECTOR / 2 + HYST then return cur end
  end
  return idx
end

local function CurIndex()
  local cur = WP.Nav and WP.Nav.cur
  return cur and cur.index and wedges[cur.index] == cur and cur.index or nil
end
-- Select wedge i; a wedge with no entry on this page (page 3 has 4) is skipped:
-- the nearest shown wedge round the ring is taken (clockwise first on a tie) when
-- `near` is set, else nothing changes.
function R.SelectIndex(i, near)
  if not (WP.Nav and i) then return false end
  local w = wedges[i]
  if w and w:IsShown() then WP.Nav.Select(w); return true end
  if not near then return false end
  for step = 1, 4 do
    for _, j in ipairs({ (i - 1 + step) % 8 + 1, (i - 1 - step) % 8 + 1 }) do
      local o = wedges[j]
      if o and o:IsShown() then WP.Nav.Select(o); return true end
    end
  end
  return false
end
-- One step round the ring over the shown wedges (+1 clockwise, -1 anticlockwise).
function R.Step(dir)
  local i = CurIndex()
  if not i then return false end
  for n = 1, 8 do
    local j = (i - 1 + dir * n) % 8 + 1
    local w = wedges[j]
    if w and w:IsShown() then WP.Nav.Select(w); return true end
  end
  return false
end

-- 1. DLL wedge signal (RING_DIR_n while the wheel is shown); 0 = stick back in
-- the middle: the selection stays.
R.dllDirAt = nil
function R.SelectDir(n)
  n = tonumber(n)
  if not n or not R:IsShown() then return false end
  R.dllDirAt = GetTime()
  R.dllSeen = true
  if n < 1 or n > 8 then return false end
  return R.SelectIndex(n, false)
end
-- Core.lua's header hook calls this for every RING_DIR_n: the wheel while it is
-- shown, else the utility ring as before.
function WP.RingDirSignal(value)
  if R:IsShown() then return R.SelectDir(value) end
  if WP.Ring and WP.Ring.Highlight then WP.Ring.Highlight(value) end
  return false
end

-- 3. D-pad (Nav.lua's Nav.Move calls this while the wheel is the focused window).
local DPAD_COMBO_S = 0.15                 -- two D-pad presses this close = one diagonal
WP.RADIAL_DPAD_COMBO_S = DPAD_COMBO_S
local lastPad                             -- { dx, dy, t } of the last D-pad press
function R.Dpad(dx, dy)
  local now = GetTime()
  local p = lastPad
  if p and now - p.t <= DPAD_COMBO_S and p.dx * dx + p.dy * dy == 0 then
    lastPad = nil                         -- the second button of a diagonal
    local sx, sy = p.dx + dx, p.dy + dy
    local deg = math.deg(math.atan2(sy, sx))
    return R.SelectIndex(WP.RadialSector(deg, nil), false)
  end
  lastPad = { dx = dx, dy = dy, t = now }
  if dy > 0 then return R.SelectIndex(1, true) end
  if dy < 0 then return R.SelectIndex(5, true) end
  if CurIndex() then return R.Step(dx > 0 and 1 or -1) end
  return R.SelectIndex(dx > 0 and 3 or 7, true)
end

-- The DLL's wheel cursor: a tiny green block, recognised by its look (cursorhide.h
-- CursorHide_IsWheelMark). Set while the wheel is shown in controller mode, at
-- most every WHEEL_CURSOR_EVERY s (the game keeps re-setting its own); the DLL
-- counts it as "wheel open" for 250 ms after the last one.
WP.WHEEL_CURSOR = "Interface\\AddOns\\WowPad\\Textures\\wheelcursor"
local WHEEL_CURSOR_EVERY = 0.05
local cursorAcc, cursorMine = 1, false
local function KeepWheelCursor(elapsed)
  cursorAcc = cursorAcc + (elapsed or 0)
  if cursorAcc < WHEEL_CURSOR_EVERY then return end
  cursorAcc = 0
  local want = WP.mode == "controller" and not (SpellIsTargeting and SpellIsTargeting())
  if want then
    SetCursor(WP.WHEEL_CURSOR); cursorMine = true
  elseif cursorMine then
    cursorMine = false
    ResetCursor()
  end
end

-- 2. Pointer reading (an older DLL, or a wheel the DLL did not see open).
-- the last 0.1 s of motion: the anchor is where the pointer was when the wheel
-- opened, and it moves to wherever the pointer has stood still for ANCHOR_REST_S
-- (the stick let go). So each push is read as a whole, from where it started.
-- Hold a direction to highlight that wedge; it stays selected on release.
-- Why: the 2j motion reading needed 0.5 % of the screen height of travel inside
-- 0.1 s, which an 8 frames-per-second client gives in one or two samples, and it
-- gave Character, right gave Character, down after Talents gave Talents). Under
-- ANCHOR_DEAD_H of the screen height from the anchor: no change (a 0.3 tilt).
-- Left as it is: a pointer already pinned on an edge cannot show the part of a
-- push that goes into the edge (up-right at the top edge reads as right): only
-- wedge comes from the stick's angle, wherever the pointer is). Controller mode only: with a mouse you point at the
-- wedges themselves. Not once the DLL has sent a wedge signal while the wheel is
-- shown (until it hides): DLL 2k's Start path moves the pointer as well.
local ANCHOR_DEAD_H, ANCHOR_REST_S, ANCHOR_STILL = 0.04, 0.25, 1   -- part of the height; s; cursor units per update
WP.RADIAL_ANCHOR_DEAD_H, WP.RADIAL_ANCHOR_REST_S = ANCHOR_DEAD_H, ANCHOR_REST_S
local anchorX, anchorY                    -- cursor units (GetCursorPosition), set at the first update
local lastX, lastY, stillSince
R:SetScript("OnShow", function() anchorX, anchorY, stillSince = nil, nil, nil; R.dllSeen = false; lastPad = nil; cursorAcc = 1 end)
R:SetScript("OnHide", function()
  R.byPadStart = false
  Highlight(nil)
  lastPad = nil
  if cursorMine then
    cursorMine = false
    if not (SpellIsTargeting and SpellIsTargeting()) then ResetCursor() end
  end
end)
R:SetScript("OnUpdate", function(_, elapsed)
  Highlight(CurIndex())
  KeepWheelCursor(elapsed)
  local x, y = GetCursorPosition()
  local now = GetTime()
  if not anchorX then anchorX, anchorY, lastX, lastY, stillSince = x, y, x, y, now; return end
  if math.abs(x - lastX) < ANCHOR_STILL and math.abs(y - lastY) < ANCHOR_STILL then
    if stillSince and now - stillSince >= ANCHOR_REST_S then anchorX, anchorY = x, y end
  else
    stillSince = now
  end
  lastX, lastY = x, y
  if WP.mode ~= "controller" then return end
  if R.dllSeen then return end   -- the DLL's angle path is running (DLL 2k moves the pointer too on its Start path)
  local s = UIParent:GetEffectiveScale()
  local H = UIParent:GetHeight() * s
  local dx, dy = x - anchorX, y - anchorY
  local dead = ANCHOR_DEAD_H * H
  if dx * dx + dy * dy < dead * dead then return end
  local deg = math.deg(math.atan2(dy, dx))          -- 0 = right, 90 = up
  local idx = WP.RadialSector(deg, CurIndex())
  if idx ~= CurIndex() then R.SelectIndex(idx, false) end
end)

-- Start = Esc + menu: a secure macro closes open windows (untainted), then
-- the wheel opens. If the wheel was already open, Start just closes it.
table.insert(WP.setupHooks, function()
  local start = CreateFrame("Button", "WowPadStart", UIParent, "SecureActionButtonTemplate")
  start:RegisterForClicks("AnyDown")
  start:SetAttribute("type", "macro")
  start:SetAttribute("macrotext", "/run CloseAllWindows() CloseDropDownMenus()")
  local wasOpen, kbSend, cardHold
  local function CardHolds()
    for _, o in ipairs(WP.overlays) do
      if o ~= R and o.holdsStart and o:IsShown() then return true end
    end
    return false
  end
  start:SetScript("PreClick", function(self)
    wasOpen = R:IsShown()
    -- first-run card holds Start, as the keyboard's case below. Out of combat ONLY (both): a secure button's attribute cannot
    -- change in combat, and the card is never up in a fight (Core.lua closes every overlay at PLAYER_REGEN_DISABLED, Card.lua
    -- shows it after the fight). Out of combat the type is put back first if an earlier press left it off (self-heal).
    local free = not InCombatLockdown()
    -- BLOCKER 2): it no longer SENDS the line: the DLL sends Start at its release, and an unplug's release is a release (the draft
    -- went out through ChatEdit_SendText). Sending is a deliberate press: Back + A, or A on the keyboard's Send key.
    kbSend = WP.Keyboard and WP.Keyboard:IsShown() and free
    cardHold = (not kbSend) and free and CardHolds()
    if kbSend or cardHold then self:SetAttribute("type", nil)
    elseif free and self:GetAttribute("type") ~= "macro" then self:SetAttribute("type", "macro") end
  end)
  start:SetScript("PostClick", function(self)
    if kbSend then
      kbSend = false
      if not InCombatLockdown() then self:SetAttribute("type", "macro") end
      return
    end
    -- later Start does not close the card (marking it seen) while it is up
    if cardHold then
      cardHold = false
      if not InCombatLockdown() then self:SetAttribute("type", "macro") end
      return
    end
    if CardHolds() then return end
    for _, o in ipairs(WP.overlays) do
      if o ~= R and o:IsShown() and not InCombatLockdown() and not (WP.OverlayHeld and WP.OverlayHeld(o)) then o:Hide() end
    end
    if InCombatLockdown() then return end
    -- change at once, so nothing is lost; the other pages' own Cancel runs). It is not a window CloseAllWindows reaches on this client.
    local io = _G.InterfaceOptionsFrame
    if io and io.IsShown and io:IsShown() then
      local cancel = _G.InterfaceOptionsFrameCancel
      if cancel and cancel.Click then cancel:Click() else io:Hide() end
    end
    if wasOpen then R:Hide() else R.Toggle(); R.byPadStart = R:IsShown() end
  end)
end)

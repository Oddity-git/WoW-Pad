-- Nav.lua - menu navigation with the D-pad (out of combat, window open).
--
--  * "Roots" are open windows: our overlays, dropdowns, popups, loot, Blizzard
--    panels, bags. The highest-priority visible root has focus; LB/RB cycle.
--  * "Nodes" are visible, mouse-enabled, enabled Buttons / CheckButtons /
--    EditBoxes inside the focused root. The D-pad moves to the nearest node in
--    that direction. The pointer (right stick) also selects whatever it hovers.
--  * A / X click the selected node through secure buttons (type "click"), so
--    protected things like using a bag item or selling to a vendor work.
--    B presses the window's own close button the same way.
--  * Y: tap = preview, hold = compare. L3 in bags: item actions. LB/RB:
--    tabs of the window (no tabs: switch window); or page the main menu /
--    setup window / keyboard. LT/RT press: switch window.

local WP = WowPad
local Nav = { roots = {}, nodes = {}, nodeSet = {} }
WP.Nav = Nav

local function Enabled(f)
  if not f.IsEnabled then return true end
  local v = f:IsEnabled()
  return v ~= nil and v ~= false and v ~= 0
end
Nav.Enabled = Enabled


local NODE_TYPES = { Button = true, CheckButton = true, EditBox = true }

--  * A / X do nothing for FRESH_S seconds after a new window or popup appears;
--  * a popup starts on its second button (Cancel / Decline / No) when it shows one;
--  * HOLD_POPUPS: popups where no button is a safe "cancel" (the death popup:
--    Release Spirit, Use Soulstone and Last Checkpoint all move the character):
--    A must be held HOLD_S seconds (the click happens on release); X and B do nothing there.
--    release"): every hold (A on a hold popup or a paying button, X selling / storing at a vendor, bank, mail, trade,
--    auction) now acts WHILE STILL HELD, when the DLL's hold fire comes (Signals.lua HOLD_FIRE, 0.65 s after the press by
--    the DLL's clock): WowPadNavHoldFire checks the hold again and pays at once. The release only disarms: it pays nothing.
local FRESH_S, HOLD_S = 0.4, 0.6
-- frame that handles the key. At a low frame rate (8 fps in the test client, a
-- stall of a few hundred ms on a slow laptop) the key-down is handled up to one
-- frame AFTER the real press, so a real 0.8 s hold could measure about 0.55 s.
-- The release therefore also counts the longest frame seen while A was held (the
-- part of the hold the clock could not see), at most HOLD_SLACK_MAX. A tap (0.2 s)
-- still never reaches HOLD_S.
local HOLD_SLACK_MAX = 0.25
local HOLD_POPUPS = { DEATH = { Button1 = true, Button2 = true, Button3 = true } }
Nav.freshUntil = 0
Nav.frameDt = 0
function Nav.Fresh() return GetTime() < (Nav.freshUntil or 0) end
function Nav.MarkFresh() Nav.freshUntil = GetTime() + FRESH_S end
-- back to controller mode now reaches the game (the DLL sends it WakeSettleMs after
-- the mode signal, so A jumps and the sticks move at once in the world). With a
-- window or popup open that first press must still do nothing (a child grabbing the
-- pad must not click, close or step anything): every menu button ignores presses for
-- WAKE_S after such a switch. Set from the mode hook below.
local WAKE_S = 0.5
Nav.wakeUntil = 0
function Nav.Waking() return GetTime() < (Nav.wakeUntil or 0) end
-- its mode again (F6 twice) before any pad press made 10 s or more after its last announcement (mapper.cpp
-- kModeResendMs, the self-heal after a /reload); the header then sets "controller" again and this hook ran again,
-- so with a window open that press did nothing: the vendor gossip line "needed a hold", B and the D-pad "missed".
local wakeMode = WP.mode   -- the mode this guard saw last
table.insert(WP.modeHooks, function(mode)
  local was = wakeMode
  wakeMode = mode
  if mode == "controller" and was ~= "controller" and not InCombatLockdown() and WP.AnyWindowOpen and WP.AnyWindowOpen() then
    Nav.wakeUntil = GetTime() + WAKE_S
  end
end)
local function WakeSkip(what)
  if not Nav.Waking() then return false end
  if WowPadDB and WowPadDB.debug then WP.Print(what .. " ignored: the pad just took over (first press only switches)") end
  return true
end
Nav.WakeSkip = WakeSkip
-- The popup frame a node belongs to and the node's suffix ("Button1"...).
local function PopupOf(n)
  local p = n and n.GetParent and n:GetParent()
  local pn = p and p.GetName and p:GetName()
  local nn = n and n.GetName and n:GetName()
  if not (pn and nn and pn:find("^StaticPopup%d$")) then return nil end
  return p, nn:sub(#pn + 1)
end
-- give something away for good at once (no question of their own first) need the same A hold as the death
-- popup (held HOLD_S, the click happens on the release, on the same button); X does nothing on them.
local HOLD_NODES = {
  MerchantRepairAllButton = true, MerchantGuildBankRepairButton = true, MerchantRepairItemButton = true,
  ClassTrainerTrainButton = true, SendMailMailButton = true, TradeFrameTradeButton = true,
  AuctionsCreateAuctionButton = true, BrowseBidButton = true, BrowseBuyoutButton = true,
  BidBidButton = true, BidBuyoutButton = true, BarberShopFrameOkayButton = true,
  -- MerchantFrameSellJunkFrame: its OnClick sets the autoSellJunk setting AND sells every grey item at once,
  -- MerchantFrame_AutoSellJunkItems): one A sold every grey on 2z8. Now it needs the A hold like every paying button.
  MerchantFrameSellJunkFrameAutoSellCheck = true,
}
local HOLD_NODE_PATTERNS = { "^TaxiButton%d+$" }   -- a flight costs gold and starts at once
Nav.HOLD_NODES, Nav.HOLD_NODE_PATTERNS = HOLD_NODES, HOLD_NODE_PATTERNS
function Nav.NeedsHold(n)
  local p, suffix = PopupOf(n)
  if p then
    local rule = HOLD_POPUPS[p.which or ""]
    return rule ~= nil and rule[suffix] == true
  end
  local name = n and n.GetName and n:GetName()
  if name then
    if HOLD_NODES[name] then return true end
    for _, pat in ipairs(HOLD_NODE_PATTERNS) do if name:find(pat) then return true end end
  end
  -- repair mode (the vendor's hammer): a click on an item repairs it, and that costs gold
  if InRepairMode and InRepairMode() and n and (Nav.BagSlot(n) or (name and name:find("^Character%a+Slot$"))) then
    return true
  end
  return false
end

-- it, stores it, attaches it to a letter or puts it in a trade / auction slot. There X must be HELD
-- (HOLD_S, like the death popup); at the release the item is checked again (same slot, same item, same
-- count, the same window still open, nothing on the cursor) and only then used. A tap does nothing.
Nav.TRADE_WINDOWS = { "MerchantFrame", "BankFrame", "GuildBankFrame", "MailFrame", "TradeFrame", "AuctionFrame" }
function Nav.TradeWindow()
  for _, name in ipairs(Nav.TRADE_WINDOWS) do
    local f = _G[name]
    if type(f) == "table" and f.IsShown and f:IsShown() then return name end
  end
  return nil
end
local X_VERB = { MerchantFrame = "Sell", BankFrame = "Store", GuildBankFrame = "Store", MailFrame = "Attach",
                 TradeFrame = "Trade", AuctionFrame = "Auction" }
Nav.X_VERB = X_VERB
-- the hold's window check: a window closed and opened again during a hold is another INSTANCE (its OnShow is
-- counted), so the hold pays for nothing.
Nav.SHIELD_WINDOWS = { "MerchantFrame", "BankFrame", "GuildBankFrame", "MailFrame", "OpenMailFrame", "TradeFrame",
  "AuctionFrame", "ClassTrainerFrame", "TaxiFrame", "BarberShopFrame", "TabardFrame", "GuildRegistrarFrame",
  "PetStableFrame", "HeirloomStore", "RPGItemStore", "CoAClassBundleStore" }
Nav.windowGen = {}
local watched = setmetatable({}, { __mode = "k" })
local function WatchWindow(f, name)
  if watched[f] or not f.HookScript then return end
  watched[f] = true
  f:HookScript("OnShow", function() Nav.windowGen[name] = (Nav.windowGen[name] or 0) + 1 end)
end
-- "MerchantFrame#2,..." : the transaction windows shown now, each with its instance number.
function Nav.WindowInstances()
  local out = {}
  for _, name in ipairs(Nav.SHIELD_WINDOWS) do
    local f = _G[name]
    if type(f) == "table" and f.IsShown and f:IsShown() then
      WatchWindow(f, name)
      out[#out + 1] = name .. "#" .. (Nav.windowGen[name] or 0)
    end
  end
  return table.concat(out, ",")
end

-- release; any difference = nothing happens. nil = it cannot be read on this client (a function missing): the
-- hold then pays for nothing either (fail closed). Values only, never sent or written anywhere.
local function Join(t, n)
  local s = {}
  for i = 1, n do s[i] = tostring(t[i]) end
  return table.concat(s, "\31")
end
local function J(...) return Join({ ... }, select("#", ...)) end
local function Need(...)
  for i = 1, select("#", ...) do if type(_G[(select(i, ...))]) ~= "function" then return false end end
  return true
end
local function Txt(name) local f = _G[name]; return (type(f) == "table" and f.GetText and f:GetText()) or "" end
local function Checked(name) local f = _G[name]; return (type(f) == "table" and f.GetChecked and f:GetChecked()) and 1 or 0 end
local function Copper(name)
  local f = _G[name]
  if type(f) ~= "table" then return "-" end
  return MoneyInputFrame_GetCopper(f)
end
-- items with the same name and count can differ); no link for an occupied slot = cannot be read = nil (fail closed).
local function Occupied(name, link) return name ~= nil and link == nil end
local function RepairCost()
  if not Need("GetRepairAllCost") then return nil end
  return J(GetRepairAllCost())
end
local function AuctionPick(kind, bidBox)
  if not Need("GetSelectedAuctionItem", "GetAuctionItemInfo", "GetAuctionItemLink", "MoneyInputFrame_GetCopper") then return nil end   -- 2n: + the link
  local i = GetSelectedAuctionItem(kind)
  local link = i and GetAuctionItemLink(kind, i) or nil
  if i and link == nil then return nil end
  return J(kind, i, J(GetAuctionItemInfo(kind, i or 0)), link, Copper(bidBox))
end
local PAYLOAD = {
  MerchantRepairAllButton = RepairCost,
  MerchantGuildBankRepairButton = RepairCost,
  MerchantRepairItemButton = function() return "repair mode" end,   -- turns the hammer on; pays nothing itself
  -- hold that turns it OFF sells nothing, so a bag update during it (a grey item's details loading) no longer keeps it on. The
  -- box's own state is in the payload in BOTH directions: changed during the hold (a mouse click) = another payload = nothing.
  MerchantFrameSellJunkFrameAutoSellCheck = function()
    local b = _G.MerchantFrameSellJunkFrameAutoSellCheck
    if not (b and b.GetChecked) then return nil end
    if b:GetChecked() then return J(1, "turns it off") end
    local junk = WP.Junk
    if not (junk and junk.List and junk.Signature) then return nil end
    return J(0, junk.Signature((junk.List(true))))
  end,
  ClassTrainerTrainButton = function()
    if not Need("GetTrainerSelectionIndex", "GetTrainerServiceInfo", "GetTrainerServiceCost") then return nil end
    local i = GetTrainerSelectionIndex()
    return J(i, J(GetTrainerServiceInfo(i or 0)), J(GetTrainerServiceCost(i or 0)))
  end,
  SendMailMailButton = function()
    if not Need("GetSendMailItem", "GetSendMailItemLink", "GetSendMailPrice", "MoneyInputFrame_GetCopper") then return nil end
    local t = { Txt("SendMailNameEditBox"), Txt("SendMailSubjectEditBox"), Copper("SendMailMoney"),
                Checked("SendMailSendMoneyButton"), Checked("SendMailCODButton"), GetSendMailPrice() }
    for i = 1, ATTACHMENTS_MAX_SEND or 12 do
      local name, _, count = GetSendMailItem(i)
      local link = GetSendMailItemLink(i)
      if Occupied(name, link) then return nil end
      t[#t + 1] = J(name, count, link)
    end
    return Join(t, 6 + (ATTACHMENTS_MAX_SEND or 12))
  end,
  TradeFrameTradeButton = function()
    -- item swapped during the hold (another enchant, another item) is seen only through its link
    if not Need("GetPlayerTradeMoney", "GetTargetTradeMoney", "GetTradePlayerItemInfo", "GetTradeTargetItemInfo",
                "GetTradePlayerItemLink", "GetTradeTargetItemLink") then return nil end
    local t = { Txt("TradeFrameRecipientNameText"), GetPlayerTradeMoney(), GetTargetTradeMoney() }
    for i = 1, MAX_TRADE_ITEMS or 7 do
      local pn, _, pc = GetTradePlayerItemInfo(i)
      local tn, _, tc = GetTradeTargetItemInfo(i)
      local pl, tl = GetTradePlayerItemLink(i), GetTradeTargetItemLink(i)
      if Occupied(pn, pl) or Occupied(tn, tl) then return nil end
      t[#t + 1] = J(pn, pc, pl, tn, tc, tl)
    end
    return Join(t, 3 + (MAX_TRADE_ITEMS or 7))
  end,
  AuctionsCreateAuctionButton = function()
    if not Need("GetAuctionSellItemInfo", "MoneyInputFrame_GetCopper") then return nil end
    return J(J(GetAuctionSellItemInfo()), Copper("StartPrice"), Copper("BuyoutPrice"), Txt("AuctionsStackSizeEntry"),
             Txt("AuctionsNumStacksEntry"), AuctionFrameAuctions and AuctionFrameAuctions.duration)
  end,
  BrowseBidButton    = function() return AuctionPick("list", "BrowseBidPrice") end,
  BrowseBuyoutButton = function() return AuctionPick("list", "BrowseBidPrice") end,
  BidBidButton       = function() return AuctionPick("bidder", "BidBidPrice") end,
  BidBuyoutButton    = function() return AuctionPick("bidder", "BidBidPrice") end,
  BarberShopFrameOkayButton = function()
    -- looked the same), and it must read the hair style (category 1, every race has one)
    if not Need("GetBarberShopTotalCost", "GetBarberShopStyleInfo") then return nil end
    local t = { GetBarberShopTotalCost() }
    for c = 1, 4 do
      local first = GetBarberShopStyleInfo(c)
      if c == 1 and first == nil then return nil end
      t[c + 1] = J(GetBarberShopStyleInfo(c))
    end
    return Join(t, 5)
  end,
}
local function TaxiPayload(n)
  if not Need("TaxiNodeName", "TaxiNodeCost") then return nil end
  local i = n:GetID()
  return J(i, TaxiNodeName(i), TaxiNodeCost(i))
end
local function RepairSlotPayload(n)   -- repair mode: a click on an item repairs it
  local bag, slot = Nav.BagSlot(n)
  if bag then
    if not Need("GetContainerItemLink", "GetContainerItemDurability") then return nil end
    return J("bag", bag, slot, GetContainerItemLink(bag, slot), GetContainerItemDurability(bag, slot))
  end
  if not Need("GetInventoryItemLink", "GetInventoryItemDurability") then return nil end
  local id = n:GetID()
  return J("worn", id, GetInventoryItemLink("player", id), GetInventoryItemDurability(id))
end
function Nav.Payload(n)
  if not n then return nil end
  local base = Nav.WindowInstances()
  local p, suffix = PopupOf(n)
  if p then return J(base, p:GetName(), p.which, tostring(p.data), suffix, n.GetText and n:GetText()) end
  local name = n.GetName and n:GetName() or ""
  local f = PAYLOAD[name]
  if not f and name:find("^TaxiButton%d+$") then f = TaxiPayload end
  if not f and InRepairMode and InRepairMode() then f = RepairSlotPayload end
  local v = ""
  if f then
    local ok, r = pcall(f, n)
    if not ok or r == nil then return nil end
    v = r
  end
  return J(base, name, v)
end

Nav.xhold = nil
-- (A or X) and the press it was armed on. Nav.press = the latest A / X key DOWN the add-on saw (btn, seq); Nav.down.A /
-- Nav.down.X = that button's open down (its seq; nil once its key-up was seen). EVERY A / X key edge (down or up, either
-- button, in combat too: table writes only, before anything else in the button's PreClick) first drops any armed hold;
-- a down then arms at most one hold, on that press. So a hold can only ever belong to the latest press, and an old tap
-- whose key-up was lost is dropped by the next A or X edge. The hold fire pays only that hold (Nav.ArmedHold).
Nav.press, Nav.down, Nav.downAt = { seq = 0 }, {}, {}
function Nav.KeyEdge(btn, down)
  Nav.hold, Nav.xhold = nil, nil
  if down then
    Nav.press.seq = Nav.press.seq + 1
    Nav.press.btn = btn
    Nav.down[btn], Nav.downAt[btn] = Nav.press.seq, GetTime()
  else
    Nav.down[btn] = nil
  end
end
-- An open down of the OTHER button is a doubt only while the DLL could still be firing for it: its last fire comes 2.05 s
-- after its press (650 ms + 4 x 350 ms, mapper.cpp); OTHER_FIRE_S adds a margin. Older = a key-up the add-on missed (a
-- window that closed while it was held, a focus loss): it no longer blocks the other button's holds.
local OTHER_FIRE_S = 2.5
function Nav.OpenDown(btn) return Nav.down[btn] ~= nil and GetTime() - (Nav.downAt[btn] or 0) < OTHER_FIRE_S end
function Nav.DropHolds() Nav.hold, Nav.xhold = nil, nil end
function Nav.StartXHold(n, bag, slot)
  local _, count = GetContainerItemInfo(bag, slot)
  Nav.xhold = { node = n, bag = bag, slot = slot, link = GetContainerItemLink(bag, slot), count = count,
                window = Nav.TradeWindow(), t = GetTime(), slack = Nav.frameDt or 0,
                inst = Nav.WindowInstances(),
                btn = "X", seq = Nav.down.X }
end
-- At the release: true, bag, slot when the held item may be used now.
function Nav.XHoldReady(h)
  if not h or h.node ~= Nav.cur or not (h.node.IsVisible and h.node:IsVisible()) then return false, "another button" end
  local long, held = Nav.HoldFireAgeOk(h)
  if not long then return false, ("held %.2f s, needs %.2f s"):format(held, HOLD_S - FIRE_SKEW) end
  local bag, slot = Nav.BagSlot(h.node)
  if bag ~= h.bag or slot ~= h.slot then return false, "the slot changed" end
  local _, count = GetContainerItemInfo(bag, slot)
  if not h.link or GetContainerItemLink(bag, slot) ~= h.link or count ~= h.count then return false, "the item changed" end
  if Nav.TradeWindow() ~= h.window then return false, "the window changed" end
  if Nav.WindowInstances() ~= h.inst then return false, "a window was closed or opened during the hold" end
  if CursorHasItem and CursorHasItem() then return false, "something is on the cursor" end
  return true, bag, slot
end
function Nav.StartHold(n)
  local p = PopupOf(n)
  Nav.hold = { node = n, t = GetTime(), slack = Nav.frameDt or 0, popup = p, which = p and p.which,
               payload = Nav.Payload(n), btn = "A", seq = Nav.down.A }
end
function Nav.HoldPaysSame(h)
  if not h or h.payload == nil then return false, "what this button pays for cannot be read here" end
  if Nav.Payload(h.node) ~= h.payload then return false, "what this button pays for changed during the hold" end
  return true
end
function Nav.HoldLongEnough(h)
  local held = GetTime() - h.t
  local slack = math.min(h.slack or 0, HOLD_SLACK_MAX)
  return held + slack >= HOLD_S, held
end

-- the pad press, then every 0.35 s while still held, at most 5 times; mapper.cpp UpdateHoldFire). The add-on's own clock
-- (GetTime: the frame that handled the key, plus the slack of HOLD_SLACK_MAX as before) only checks that the fire can belong
-- to this hold: at least HOLD_S - FIRE_SKEW (a frame of difference between the two clocks), at most HOLD_STALE_S (a key-up
-- that never came). The checks of what is paid for (same button, item, payload, window instance) are the same as before.
-- 0.65 / 1.0 / 1.35 s after the press, cover a stalled down frame; a later fire belongs to no deliberate hold).
local FIRE_SKEW, HOLD_STALE_S = 0.15, 1.5
Nav.FIRE_SKEW, Nav.HOLD_STALE_S, Nav.HOLD_S = FIRE_SKEW, HOLD_STALE_S, HOLD_S
function Nav.HoldAge(h) return GetTime() - h.t + math.min(h.slack or 0, HOLD_SLACK_MAX) end
function Nav.HoldFireAgeOk(h)
  local age = Nav.HoldAge(h)
  return age >= HOLD_S - FIRE_SKEW and age <= HOLD_STALE_S, age
end
-- is held, and stops a button's fires once the other is pressed (mapper.cpp UpdateButtons), so the button held at a fire
-- is the one pressed LAST. The fire pays only a hold armed on that latest press (its button and its seq), whose key-up
-- was not seen, while the other button has no open down. Any doubt (both armed, another press since, the other button
-- down) = nothing. 2q took "the one armed first", which let an X hold pay an old A tap whose key-up was lost.
function Nav.ArmedHold()
  local h, xh = Nav.hold, Nav.xhold
  if h and xh then return nil end
  local held, kind = h or xh, h and "A" or "X"
  if not held then return nil end
  local p, other = Nav.press, kind == "A" and "X" or "A"
  if held.btn ~= kind or p.btn ~= kind or held.seq == nil or held.seq ~= p.seq or Nav.down[kind] ~= p.seq then return nil end
  if Nav.OpenDown(other) then return nil end
  return held, kind
end
-- What the fire does now: "macro", text (X: /use bag slot) | "click", button (A) | nil, why. A hold that pays (or is
-- found stale or wrong) is disarmed; one the add-on's clock finds too young stays armed for the next fire.
function Nav.HoldFire()
  local h, kind = Nav.ArmedHold()
  if not h then
    local any = Nav.hold or Nav.xhold
    Nav.DropHolds()
    return nil, any and "the hold armed is not the latest A / X press still held" or "no hold armed"
  end
  local ok, age = Nav.HoldFireAgeOk(h)
  if not ok then
    if age > HOLD_STALE_S then if kind == "X" then Nav.xhold = nil else Nav.hold = nil end end
    return nil, ("held %.2f s by the add-on's clock"):format(age)
  end
  if kind == "X" then
    Nav.xhold = nil
    local ready, bag, slot = Nav.XHoldReady(h)
    if not ready then return nil, bag end
    Nav.paidAt = GetTime()
    return "macro", ("/use %d %d"):format(bag, slot)
  end
  Nav.hold = nil
  if not (h.node == Nav.cur and h.node.IsVisible and h.node:IsVisible() and Enabled(h.node)) then
    return nil, "another button"
  end
  local same, why = Nav.HoldPaysSame(h)
  if not same then return nil, why, true end
  Nav.paidAt = GetTime()
  return "click", h.node
end

---------------------------------------------------------------------------
-- Roots
---------------------------------------------------------------------------
local function CollectRoots()
  local roots, seen = {}, {}
  local function add(f)
    if f and f ~= NPEDialog and not seen[f] and f.IsVisible and f:IsVisible() and not WP.Cloaked(f) then
      seen[f] = true; roots[#roots + 1] = f
    end
  end
  for _, o in ipairs(WP.overlays) do add(o) end
  for level = (UIDROPDOWNMENU_MAXLEVELS or 2), 1, -1 do add(_G["DropDownList" .. level]) end
  for i = 1, STATICPOPUP_NUMDIALOGS or 4 do add(_G["StaticPopup" .. i]) end
  for _, f in ipairs(WP.PopupRoots()) do add(f) end   -- dungeon ready, loot rolls
  add(LootFrame)
  for _, name in ipairs(WP.EXTRA_WINDOWS) do add(_G[name]) end
  if GetUIPanel then
    for _, side in ipairs({ "center", "left", "right", "doublewide", "fullscreen" }) do add(GetUIPanel(side)) end
  end
  add(WorldMapFrame)
  -- All open bags act as one window, represented by the first visible one.
  for i = 1, NUM_CONTAINER_FRAMES or 13 do
    local f = _G["ContainerFrame" .. i]
    if f and f:IsVisible() then add(f); break end
  end
  for _, name in ipairs(WP.BAG_WINDOWS) do add(_G[name]) end
  for _, f in ipairs(WP.AutoWindows()) do add(f) end   -- other addons' windows
  for _, name in ipairs(UISpecialFrames) do
    local f = WP.AsFrame(_G[name])
    local n = f and f:GetName()
    if f and not (n and n:find("^ContainerFrame")) then add(f) end
  end
  if #roots == 0 and NPEDialog then roots[1] = WP.TutorialPopupRoot() end
  return roots
end

-- Child button of a root by global name, else by its label text (in case a
-- client names it differently).
local function FindButton(root, suffix, text)
  local b = _G[(root:GetName() or "") .. suffix]
  if b then return b end
  if not text then return nil end
  for _, c in ipairs({ root:GetChildren() }) do
    if c.GetText and c:GetText() == text then return c end
  end
end

---------------------------------------------------------------------------
-- Nodes
---------------------------------------------------------------------------
-- Auction house rows (Browse / Bid / Auctions tabs): only the item icon is a
-- stop; clicking it selects its row, and the whole-row buttons would double
-- every step of the D-pad.
local function AuctionRow(f)
  local n = f:GetName()
  if not n then return false end
  for _, p in ipairs({ "^BrowseButton%d+$", "^BidButton%d+$", "^AuctionsButton%d+$" }) do
    if n:find(p) then return _G[n .. "Item"] ~= nil end
  end
  return false
end

-- Never stops: money displays (their gold / silver / copper buttons only pick
-- up coins) and the auction house's bid amount boxes (filled in for you when
-- you pick a listing).
-- f.vendorGraysButton, unnamed, OnClick B.VendorGrayCheck): one A sold every grey item at a vendor (or, away from one, offered
-- to DESTROY them in ElvUI's own popup) on 2z8. The pad's way to sell greys is the held A on the client's own « Auto sell junk » box
local ELV_GREY_HOLDERS = { "ElvUI_ContainerFrame", "ElvUI_BankContainerFrame" }
function Nav.IsElvGreyButton(f)
  for _, name in ipairs(ELV_GREY_HOLDERS) do
    local c = rawget(_G, name)
    if type(c) == "table" and f ~= nil and rawget(c, "vendorGraysButton") == f then return true end
  end
  return false
end
local function Skipped(f)
  if Nav.IsElvGreyButton(f) then return true end
  local n = f:GetName()
  if not n then return false end
  return n:find("MoneyFrameGoldButton$") or n:find("MoneyFrameSilverButton$")
      or n:find("MoneyFrameCopperButton$") or n:find("^BrowseBidPrice") ~= nil
end

local function Usable(f)
  local t = f:GetObjectType()
  if not NODE_TYPES[t] or not f:IsMouseEnabled() then return false end
  if AuctionRow(f) or Skipped(f) then return false end
  if t ~= "EditBox" and not Enabled(f) then return false end
  local w, h = f:GetWidth(), f:GetHeight()
  return w and h and w >= 6 and h >= 6
end

-- Screen rect of a frame (left, bottom, right, top) in screen pixels.
local function Rect(f)
  local l, b, w, h = f:GetRect()
  if not l then return nil end
  local s = f:GetEffectiveScale()
  return l * s, b * s, (l + w) * s, (b + h) * s
end

local function CenterIn(n, sf)
  local l, b, w, h = n:GetRect()
  local L, B, R, T = Rect(sf)
  if not l or not L then return false end
  local s = n:GetEffectiveScale()
  local x, y = (l + w / 2) * s, (b + h / 2) * s
  return x >= L - 2 and x <= R + 2 and y >= B - 2 and y <= T + 2
end

-- Nodes, plus the visible scroll frames (lists) found on the way. Nodes
-- inside a real scroll frame that are scrolled out of view are skipped.
local function Collect(frame, out, depth, scrolls, clip)
  if depth > 14 then return end
  local kids = { frame:GetChildren() }
  for _, c in ipairs(kids) do
    if c:IsVisible() then
      if Usable(c) and not (clip and not CenterIn(c, clip)) then out[#out + 1] = c end
      local isScroll = c.GetObjectType and c:GetObjectType() == "ScrollFrame"
      if isScroll and scrolls then scrolls[#scrolls + 1] = c end
      -- A scroll bar sits beside its list: keep its arrow buttons selectable.
      local isBar = c.GetObjectType and c:GetObjectType() == "Slider"
      Collect(c, out, depth + 1, scrolls, isScroll and c or (not isBar and clip) or nil)
    end
  end
end

local function IsBags(root)
  local n = root and root:GetName()
  return n and n:find("^ContainerFrame") ~= nil
end

-- Side panels other addons keep as separate frames next to a window (so they
-- aren't its children): navigated as part of that window. New Era's
-- profession tabs sit beside both its profession windows.
local ATTACHED = {
  NE_ProfessionsBookFrame     = { "NE_ProfessionsTabs" },
  NE_ProfessionsCraftingFrame = { "NE_ProfessionsTabs" },
}

-- The frames a root stands for (all open bags for the bags root).
-- Immersion's main frame has no size of its own: its talk box and option list
-- are what you see (used for the selection box and the hint bar).
local function ImmersionParts(root)
  local list = { root.TalkBox }
  local t = root.TitleButtons
  if t and t:IsVisible() and (t.GetNumActive and t:GetNumActive() or 0) > 0 then list[#list + 1] = t end
  return list
end

local function RootFrames(root)
  local extra = ATTACHED[root:GetName() or ""]
  if extra then
    local list = { root }
    for _, n in ipairs(extra) do
      local f = _G[n]
      if f and f:IsVisible() then list[#list + 1] = f end
    end
    return list
  end
  if not IsBags(root) then return { root } end
  local list = {}
  for i = 1, NUM_CONTAINER_FRAMES or 13 do
    local f = _G["ContainerFrame" .. i]
    if f and f:IsVisible() then list[#list + 1] = f end
  end
  return list
end

local function Center(f)
  local l, b, w, h = f:GetRect()
  if not l then return nil end
  local s = f:GetEffectiveScale()
  return (l + w / 2) * s, (b + h / 2) * s
end

-- Top-left-most node: highest first, then leftmost.
-- top right, so it was often first: in the Reagent Bank the box landed on it).
local function DefaultNode(nodes)
  local best, bx, by, close
  for _, n in ipairs(nodes) do
    local x, y = Center(n)
    if x and WP.IsCloseButton and WP.IsCloseButton(n) then
      close = close or n
    elseif x and (not best or y > by + 4 or (math.abs(y - by) <= 4 and x < bx)) then best, bx, by = n, x, y end
  end
  return best or close
end

-- Nearest node from cur in direction (dx, dy), favouring nodes straight ahead.
local function Pick(cur, nodes, dx, dy)
  local cx, cy = Center(cur)
  if not cx then return nil end
  local best, bestScore
  for _, n in ipairs(nodes) do
    if n ~= cur then
      local x, y = Center(n)
      if x then
        local vx, vy = x - cx, y - cy
        local primary = vx * dx + vy * dy
        if primary > 2 then
          local secondary = math.abs(vx * dy - vy * dx)
          local score = primary + secondary * 2.5
          if not bestScore or score < bestScore then best, bestScore = n, score end
        end
      end
    end
  end
  return best
end

---------------------------------------------------------------------------
-- Highlight + tooltip
---------------------------------------------------------------------------
-- Selection box and window outline: the game's tooltip border (rounded
-- corners), tinted gold / blue.
local ROUNDED = "Interface\\Tooltips\\UI-Tooltip-Border"
-- sides, so it shows on any background (gold talent rings, the Reagent Bank's
-- bronze skin, dark lists). Sizes are in screen pixels (from the resolution and
-- the UI scale), so it is as thick on a 720p laptop as on a large screen.
-- Strata TOOLTIP: above every window and every child of the selected widget,
-- whatever strata / frame level a client or add-on gives its windows (CoA's
-- Collections window is defined inside the client: not readable).
local hl = CreateFrame("Frame", "WowPadNavHighlight", UIParent)
hl:SetFrameStrata("TOOLTIP")
hl:SetFrameLevel(1)
hl:Hide()
local WHITE = "Interface\\Buttons\\WHITE8X8"
local GOLD_PX, DARK_PX, GAP_PX = 3, 2, 2      -- gold line, dark outline (outside and inside), gap to the widget
local hlParts = {}
local function Edge(layer, r, g, b, a)
  local list = {}
  for i = 1, 4 do
    local t = hl:CreateTexture(nil, layer)
    t:SetTexture(WHITE)
    t:SetVertexColor(r, g, b, a)
    list[i] = t
  end
  return list
end
hlParts.dark = Edge("ARTWORK", 0, 0, 0, 0.9)
hlParts.gold = Edge("OVERLAY", 1, 0.82, 0.1, 1)
-- Four bars making a hollow box `inset` units inside hl's edges, `w` units thick.
local function PlaceBox(list, inset, w)
  local top, bottom, left, right = list[1], list[2], list[3], list[4]
  for _, t in ipairs(list) do t:ClearAllPoints() end
  top:SetPoint("TOPLEFT", inset, -inset);        top:SetPoint("TOPRIGHT", -inset, -inset);        top:SetHeight(w)
  bottom:SetPoint("BOTTOMLEFT", inset, inset);   bottom:SetPoint("BOTTOMRIGHT", -inset, inset);   bottom:SetHeight(w)
  left:SetPoint("TOPLEFT", inset, -inset);       left:SetPoint("BOTTOMLEFT", inset, inset);       left:SetWidth(w)
  right:SetPoint("TOPRIGHT", -inset, -inset);    right:SetPoint("BOTTOMRIGHT", -inset, inset);    right:SetWidth(w)
end
-- UIParent units per screen pixel.
local function PixelUnit()
  local h = tonumber((GetCVar and GetCVar("gxResolution") or ""):match("%d+x(%d+)"))
  local s = UIParent:GetEffectiveScale()
  if not h or h <= 0 or not s or s <= 0 then return 1 end
  return 768 / h / s
end
local function LayoutHighlight(node)
  local u = PixelUnit()
  local outer = (DARK_PX * 2 + GOLD_PX + GAP_PX) * u      -- box reaches this far outside the widget
  PlaceBox(hlParts.dark, 0, (DARK_PX * 2 + GOLD_PX) * u)  -- dark band: outline, gold drawn on top, outline
  PlaceBox(hlParts.gold, DARK_PX * u, GOLD_PX * u)
  hl:ClearAllPoints()
  -- Offsets are in hl's own units (= UIParent's), whatever the node's scale.
  hl:SetPoint("TOPLEFT", node, "TOPLEFT", -outer, outer)
  hl:SetPoint("BOTTOMRIGHT", node, "BOTTOMRIGHT", outer, -outer)
end

local function CallScript(f, script)
  local fn = f and f:GetScript(script)
  if not fn then return end
  -- Old-style handlers (DialogUI) read the global `this` instead of self.
  local old = this
  this = f
  pcall(fn, f)
  this = old
end

-- The tooltip a button's OnEnter filled: GameTooltip, or an addon's own
-- (DialogUI shows quest rewards on DialogueUITooltip).
local TIPS = { "GameTooltip", "DialogueUITooltip" }
local function OwnedTip(n)
  for _, name in ipairs(TIPS) do
    local t = _G[name]
    if n and t and t:IsShown() and t:IsOwned(n) then return t end
  end
end

-- Is this button part of a bag window? Default bags, the bank, and bag
-- addons (Bagnon, Combuctor, ArkInventory, AdiBags...) by their frame names.
local function InBags(n)
  local f, depth = n, 0
  while f and depth < 8 do
    local name = f.GetName and f:GetName()
    if name then
      local l = name:lower()
      if l:find("container") or l:find("bag") or l:find("inventory") or l:find("^bankframe")
         or l:find("combuctor") then return true end
    end
    f, depth = f.GetParent and f:GetParent(), depth + 1
  end
  return false
end
Nav.InBags = InBags

-- The item on the selected button: bag slots directly, anything else (vendor,
-- loot, quest rewards, character...) from the tooltip its OnEnter showed.
-- Returns link, and bag, slot when the item is in your bags.
function Nav.FocusedItem()
  local n = Nav.cur
  if not n then return end
  local link
  local tip = OwnedTip(n)
  if tip then
    local _, l = tip:GetItem()
    link = l
  end
  if not InBags(n) then return link end
  -- bag = the button's GetBag() (Bagnon) or its parent's ID (default bags,
  -- and Bagnon's per-bag holders); slot = the button's ID. Checked against
  -- what's really in that slot.
  local p = n.GetParent and n:GetParent()
  local bag = (type(n.GetBag) == "function" and n:GetBag()) or (p and p.GetID and p:GetID())
  local slot = n.GetID and n:GetID()
  if bag and slot then
    local bl = GetContainerItemLink(bag, slot)
    if bl and (not link or bl == link) then return bl, bag, slot end
  end
  -- Otherwise find the tooltip's item in the bags.
  if link then
    for b = 0, NUM_BAG_SLOTS or 4 do
      for sl = 1, GetContainerNumSlots(b) or 0 do
        if GetContainerItemLink(b, sl) == link then return link, b, sl end
      end
    end
  end
  return link
end

-- button, not a bank / keyring slot of an unknown layout), or nil.
--   ElvUI 7.27: the button carries .bagID / .slotID (Modules/Bags/Bags.lua 788-789);
--   Bagnon style: :GetBag(), slot = :GetID(); default bags: ContainerFrame<n>Item<m>,
--   bag = its parent's ID. Checked against the bag's real size.
function Nav.BagSlot(n)
  if not (n and n.GetObjectType and InBags(n)) then return nil end
  local t = n:GetObjectType()
  if t ~= "Button" and t ~= "CheckButton" then return nil end
  local bag, slot
  if type(n.bagID) == "number" and type(n.slotID) == "number" then
    bag, slot = n.bagID, n.slotID
  elseif type(n.GetBag) == "function" then
    bag, slot = n:GetBag(), n:GetID()
  elseif (n:GetName() or ""):find("^ContainerFrame%d+Item%d+$") then
    local p = n:GetParent()
    bag, slot = p and p:GetID(), n:GetID()
  end
  if type(bag) ~= "number" or type(slot) ~= "number" or slot < 1 then return nil end
  local num = GetContainerNumSlots(bag)
  if not num or slot > num then return nil end
  return bag, slot
end

-- directly: pick the item up, or put / swap / stack the cursor's item into that
-- slot (PickupContainerItem, not protected; ElvUI's own sorting calls it the same
-- way). Probes 10 and 11: the secure "click" path (clickbutton:Click("LeftButton"),
-- SecureTemplates.lua 453-459) reached the button (PreClick ran) but nothing came
-- onto the cursor on ElvUI's bag buttons. Returns false (= use the click path)
-- where the bag button's own code must run: a spell waiting for an item (enchant,
-- scroll: UseContainerItem is protected), or money / a vendor item on the cursor.
function Nav.LeftClickBagSlot(bag, slot)
  if SpellCanTargetItem and SpellCanTargetItem() then return false end
  local kind = GetCursorInfo and GetCursorInfo()
  if kind == "money" or kind == "guildbankmoney" or kind == "merchant" then return false end
  local _, _, locked = GetContainerItemInfo(bag, slot)
  if not locked then PickupContainerItem(bag, slot) end
  if StackSplitFrame and StackSplitFrame:IsShown() then StackSplitFrame:Hide() end
  if WowPadDB.debug then
    WP.Print(("A: bag %d slot %d -> cursor %s"):format(bag, slot, (CursorHasItem and CursorHasItem()) and "holds an item" or "empty"))
  end
  return true
end

-- /wp navinfo (debug / troubleshooting aid): what the selection is, for bug reports.
function Nav.Info()
  local n = Nav.cur
  local p = n and n.GetParent and n:GetParent()
  local link, bag, slot = Nav.FocusedItem()
  WP.Print(("selected=%s id=%s parent=%s pid=%s link=%s bag=%s slot=%s ctx=%s set=%s"):format(
    tostring(n and n:GetName()), tostring(n and n.GetID and n:GetID()),
    tostring(p and p:GetName()), tostring(p and p.GetID and p:GetID()),
    tostring(link), tostring(bag), tostring(slot), tostring(WP.ctx), tostring(WP.set)))
  local key = WP.KEY and WP.KEY.L3
  if key and WP.Paged then local _, data = WP.Paged(key); key = data or key end
  if key then WP.Print(("L3 key %s -> %s"):format(key, tostring(GetBindingAction(key, true)))) end
end

-- Left/right click on the world map at WoW's pointer, like the mouse would.
function Nav.MapClick(button)
  local ok, err = pcall(function()
    if button == "RightButton" then
      if WorldMapZoomOutButton_OnClick then WorldMapZoomOutButton_OnClick(WorldMapZoomOutButton)
      elseif ZoomOut then ZoomOut() end
    elseif WorldMapButton_OnClick and WorldMapButton then
      WorldMapButton_OnClick(WorldMapButton, "LeftButton")
    elseif WorldMapButton and ProcessMapClick then
      local x, y = GetCursorPosition()
      local s = WorldMapButton:GetEffectiveScale()
      x, y = x / s, y / s
      local l, b, w, h = WorldMapButton:GetLeft(), WorldMapButton:GetBottom(), WorldMapButton:GetWidth(), WorldMapButton:GetHeight()
      ProcessMapClick((x - l) / w, (b + h - y) / h)
      if WorldMapFrame_Update then WorldMapFrame_Update() end
    end
  end)
  if WowPadDB.debug or not ok then
    WP.Print(("map %s click: %s (continent %s, zone %s)"):format(tostring(button), ok and "ok" or ("error: " .. tostring(err)),
      tostring(GetCurrentMapContinent()), tostring(GetCurrentMapZone())))
  end
end

local function Dressable(link)
  if not link then return false end
  if IsDressableItem then return IsDressableItem(link) and true or false end
  local loc = select(9, GetItemInfo(link))
  return loc ~= nil and loc ~= "" and loc ~= "INVTYPE_BAG" and loc ~= "INVTYPE_QUIVER"
end
Nav.Dressable = Dressable

-- Y tap: preview in the dressing room.
function Nav.Preview()
  local link = Nav.FocusedItem()
  if Dressable(link) then DressUpItemLink(link) end
end

-- Destroy the selected bag item, after a confirmation (Cancel is preselected).
-- Used by the L3 item-actions window (or directly by L3 if that isn't loaded).
StaticPopupDialogs.WOWPAD_DESTROY = {
  text = "Destroy %s?",
  button1 = DELETE or "Destroy",
  button2 = CANCEL or "Cancel",
  OnAccept = function(self, d)
    if not d or GetContainerItemLink(d.bag, d.slot) ~= d.link then
      WP.Print("That item moved; nothing was destroyed.")
      return
    end
    ClearCursor()
    PickupContainerItem(d.bag, d.slot)
    if CursorHasItem() then DeleteCursorItem() end
  end,
  timeout = 0, whileDead = 1, hideOnEscape = 1, showAlert = 1,
}
function Nav.Destroy(link, bag, slot)
  if InCombatLockdown() then return end
  if not link then link, bag, slot = Nav.FocusedItem() end
  if not (link and bag) then return end
  local _, count = GetContainerItemInfo(bag, slot)
  local what = link .. ((count and count > 1) and (" x" .. count) or "")
  StaticPopup_Show("WOWPAD_DESTROY", what, nil, { bag = bag, slot = slot, link = link })
end

-- it stays shown: start it again on its safe button and wait FRESH_S.
function Nav.PopupShown(f)
  -- death popup with the same buttons): keep the selection and an A hold going.
  local h = Nav.hold
  if h and h.popup == f and h.which == f.which and HOLD_POPUPS[f.which or ""] then return end
  Nav.memory[f] = nil
  Nav.hold = nil
  Nav.MarkFresh()
  if Nav.root == f then Nav.Select(nil) end
end
-- reward, a chain's next offer) is not a new top window, so the saved focus and the stale guard carried over: a mashed A
-- went from Continue to Complete Quest unguarded, and the offer reached from the greeting list kept the title's spot.
function Nav.QuestPageShown()
  local f = _G.QuestFrame
  if not f then return end
  Nav.memory[f] = nil
  Nav.MarkFresh()
  if Nav.root == f then Nav.Select(nil) end
end
for _, name in ipairs({ "QuestFrameGreetingPanel", "QuestFrameDetailPanel", "QuestFrameProgressPanel", "QuestFrameRewardPanel" }) do
  local panel = _G[name]
  if panel and panel.HookScript then panel:HookScript("OnShow", Nav.QuestPageShown) end
end
-- (QuestInfo.lua: acceptButton:Disable(), Enable() when the fade ends or is skipped), so on the offer's first refresh Accept
-- was no node and the pick fell to Decline. When Accept turns on and the box is on Decline or nowhere, it moves to Accept,
-- and the fresh-window guard is armed again so an A mashed during the fade still does nothing.
function Nav.QuestAcceptEnabled()
  local f, accept = _G.QuestFrame, _G.QuestFrameAcceptButton
  if not (f and accept and accept:IsVisible()) or Nav.root ~= f then return end
  if Nav.cur and Nav.cur ~= _G.QuestFrameDeclineButton then return end
  Nav.memory[f] = nil
  Nav.MarkFresh()
  Nav.Select(nil)
end
if _G.QuestFrameAcceptButton then hooksecurefunc(_G.QuestFrameAcceptButton, "Enable", Nav.QuestAcceptEnabled) end
hooksecurefunc("StaticPopup_Show", function(which)
  for i = 1, STATICPOPUP_NUMDIALOGS or 4 do
    local f = _G["StaticPopup" .. i]
    if f and f:IsShown() and f.which == which then Nav.PopupShown(f) end
  end
end)

-- see the popup rule above); Yes does what a right click on the item does
-- (the game's own token / high-price questions still follow).
StaticPopupDialogs.WOWPAD_BUY = {
  text = "Buy %s for %s?",
  button1 = YES or "Yes",
  button2 = NO or "No",
  OnAccept = function(self, d)
    if not (d and MerchantFrame and MerchantFrame:IsShown() and MerchantFrame.selectedTab == 1
            and d.button:IsVisible() and d.button:GetID() == d.index and GetMerchantItemLink(d.index) == d.link) then
      WP.Print("The vendor list changed; nothing was bought.")
      return
    end
    MerchantItemButton_OnClick(d.button, "RightButton")
  end,
  timeout = 0, whileDead = 1, hideOnEscape = 1,
}
function Nav.ConfirmBuy(btn)
  local index = btn:GetID()
  local link = index and GetMerchantItemLink(index)
  if not link then return end
  local _, _, price, quantity, _, _, extendedCost = GetMerchantItemInfo(index)
  local what = link .. ((quantity and quantity > 1) and (" x" .. quantity) or "")
  local cost
  if price and price > 0 then
    cost = GetCoinTextureString and GetCoinTextureString(price) or (tostring(price) .. " copper")
  end
  if extendedCost then cost = (cost and (cost .. " and ") or "") .. "tokens or points" end
  StaticPopup_Show("WOWPAD_BUY", what, cost or "nothing", { button = btn, index = index, link = link })
end

StaticPopupDialogs.WOWPAD_BUYBACK = {
  text = "Buy back %s for %s?",
  button1 = YES or "Yes",
  button2 = NO or "No",
  OnAccept = function(self, d)
    if not (d and MerchantFrame and MerchantFrame:IsShown() and MerchantFrame.selectedTab == d.tab
            and d.button:IsVisible() and d.button:GetID() == d.index and GetBuybackItemLink(d.index) == d.link) then
      WP.Print("The buyback list changed; nothing was bought back.")
      return
    end
    BuybackItem(d.index)
  end,
  timeout = 0, whileDead = 1, hideOnEscape = 1,
}
-- btn: a buyback item button (tab 2: MerchantItem<i>ItemButton, its ID is the buyback index) or the tab 1
-- buyback slot (MerchantBuyBackItemItemButton: the last item sold).
function Nav.ConfirmBuyback(btn)
  local tab = MerchantFrame and MerchantFrame.selectedTab
  local index = btn:GetID()
  if (btn:GetName() or "") == "MerchantBuyBackItemItemButton" then index = GetNumBuybackItems and GetNumBuybackItems() or 0 end
  local link = index and index > 0 and GetBuybackItemLink(index)
  if not link then return end
  local _, _, price, quantity = GetBuybackItemInfo(index)
  local what = link .. ((quantity and quantity > 1) and (" x" .. quantity) or "")
  local cost = (price and price > 0) and (GetCoinTextureString and GetCoinTextureString(price) or (tostring(price) .. " copper")) or "nothing"
  StaticPopup_Show("WOWPAD_BUYBACK", what, cost, { button = btn, index = index, link = link, tab = tab })
end

function Nav.MerchantKind(n)
  local name = n and n.GetName and n:GetName() or ""
  if not (MerchantFrame and MerchantFrame:IsShown()) then return nil end
  if name == "MerchantBuyBackItemItemButton" then return "buyback" end
  if name:find("^MerchantItem%d+ItemButton$") then
    if MerchantFrame.selectedTab == 1 then return "buy" end
    if MerchantFrame.selectedTab == 2 then return "buyback" end
  end
  return nil
end

-- Item comparison (like holding Shift): shown while Y is held in a menu.
Nav.comparing = false
local function ShowCompare()
  local tip = OwnedTip(Nav.cur) or GameTooltip
  if Nav.comparing and tip:IsShown() and GameTooltip_ShowCompareItem then
    pcall(GameTooltip_ShowCompareItem, tip, 1)
  end
end
local function HideCompare()
  for i = 1, 3 do
    local t = _G["ShoppingTooltip" .. i]
    if t then t:Hide() end
  end
end
-- Blizzard's item buttons rebuild their tooltip several times a second while
-- hovered, which dropped our comparison (flicker). Re-add it every time an
-- item lands on the tooltip, in the same frame.
GameTooltip:HookScript("OnTooltipSetItem", function(self)
  if Nav.comparing and GameTooltip_ShowCompareItem then pcall(GameTooltip_ShowCompareItem, self, 1) end
end)

-- Selection memory while a window stays open: per window, the last selected
-- node and where it was (so a vanished node, e.g. a sold item, is replaced by
-- its nearest neighbour instead of jumping back to the top-left).
Nav.memory = {}
function Nav.Select(node)
  if node == Nav.cur then return end
  if Nav.cur then CallScript(Nav.cur, "OnLeave") end
  Nav.cur = node
  if node and Nav.root then
    local x, y = Center(node)
    Nav.memory[Nav.root] = { node = node, x = x, y = y }
  end
  if node then
    LayoutHighlight(node)
    hl:Show()
    CallScript(node, "OnEnter")
    ShowCompare()
  else
    hl:Hide()
  end
end
-- again, never on a remembered first button. The memory above kept a popup's node while the mouse / keyboard had the game,
-- and the first Nav loop after the wake put the gold box back on it: a "Yes" chosen with the D-pad before the typing (the
-- vendor purchase question WOWPAD_BUY, or any other confirmation) was what the next A accepted. On every real change of mode
-- (desktop <-> controller; not the DLL's re-announcement of the same mode, 2o), the memory of every popup (StaticPopupN) is
-- dropped and a selection on a popup is let go: the next Nav loop picks the popup's start button as if it had just appeared
-- (Button2 = Cancel / No when it shows one). Other windows keep their memory (the bags resume on the same item). The wake
-- guard above (2h, put back in 2u) still holds the waking press itself.
local popupMode = WP.mode   -- the mode this rule saw last
table.insert(WP.modeHooks, function(mode)
  local was = popupMode
  popupMode = mode
  if mode == was then return end
  for r in pairs(Nav.memory) do
    local rn = r.GetName and r:GetName()
    if rn and rn:find("^StaticPopup%d$") then Nav.memory[r] = nil end
  end
  if Nav.cur and PopupOf(Nav.cur) then Nav.Select(nil) end
end)

---------------------------------------------------------------------------
-- Focus outline + button hints (which window has focus, what LB/RB does)
---------------------------------------------------------------------------
local focus = CreateFrame("Frame", "WowPadNavFocus", UIParent)
focus:SetFrameStrata("FULLSCREEN_DIALOG")
focus:SetBackdrop({ edgeFile = ROUNDED, edgeSize = 20 })
focus:SetBackdropBorderColor(0.35, 0.7, 1, 0.7)
focus:Hide()

local hints = CreateFrame("Frame", "WowPadNavHints", UIParent)
hints:SetFrameStrata("FULLSCREEN_DIALOG")
hints:SetHeight(28)
hints:SetClampedToScreen(true)
hints:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8",
                    edgeFile = "Interface\\Buttons\\WHITE8X8",
                    tile = false, edgeSize = 1,
                    insets = { left = 1, right = 1, top = 1, bottom = 1 } })
hints:SetBackdropColor(0.071, 0.078, 0.094, 0.94)
hints:SetBackdropBorderColor(0.212, 0.251, 0.329, 1)
hints:Hide()
-- The hint line is laid out piece by piece (WP.NewKeyLine, Glyphs.lua) so
-- icons and words line up in every window. hintText keeps the whole line as
-- text (hidden; read by the tests and /wp navinfo).
local hintText = hints:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
hintText:Hide()
local HINT_PAD, HINT_GAP = 10, 4   -- gap between hints: about one space
local hintLine = WP.NewKeyLine(hints, "GameFontHighlightSmall", 18)
hintLine:SetPoint("LEFT", hints, "LEFT", HINT_PAD, 0)
local function LayoutHints(parts)
  hints:SetWidth(hintLine:SetParts(parts, HINT_GAP) + 2 * HINT_PAD)
end

-- pad drives in a window, besides the hint bar under it: A on the gold box (the selected control: what A acts on), B on the
-- button B clicks (Nav.CloseButtonOf: none on the death popup, where B does nothing), LB / RB on the tabs they open
-- (Nav.TabNeighbour). Pictures only (no mouse, no keyboard), in the chosen button style (Glyphs.lua, WP.styleHooks);
-- WowPadDB.buttonPrompts = false (/wp prompts) turns them and the crosshair's X prompt off. The B / LB / RB badges are
-- children of the hint bar: they show and hide with it.
local function Badge(parent)
  local f = CreateFrame("Frame", nil, parent)
  f:SetFrameStrata("TOOLTIP")
  f:SetFrameLevel(5)
  f:SetSize(18, 18)
  f.bg = f:CreateTexture(nil, "ARTWORK")
  f.bg:SetTexture("Interface\\Buttons\\WHITE8X8")
  f.bg:SetVertexColor(0, 0, 0, 0.75)
  f.bg:SetAllPoints()
  f.tex = f:CreateTexture(nil, "OVERLAY")
  f.tex:SetAllPoints()
  f.text = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  f.text:SetPoint("CENTER")
  f:Hide()
  return f
end
local badgeA = hl:CreateTexture(nil, "OVERLAY")
badgeA:SetPoint("CENTER", hl, "TOPLEFT", 0, 0)
badgeA:SetSize(18, 18)
badgeA:Hide()
local badgeB, badgeLB, badgeRB = Badge(hints), Badge(hints), Badge(hints)
-- box's top right (A sits at its top left): the owner's « as long as we show the keybind » (choice 6)
local badgeP = Badge(hl)
Nav.badges = { A = badgeA, B = badgeB, LB = badgeLB, RB = badgeRB, P = badgeP }
function Nav.PromptsOn() return not (WowPadDB and WowPadDB.buttonPrompts == false) end
local function GlyphBadge(f, key)
  local tex = WP.KeyTexture(key)
  if tex then
    f.tex:SetTexture(tex); f.tex:Show(); f.text:SetText(""); f.bg:Hide(); f:SetWidth((key == "LB" or key == "RB") and 27 or 18)
  else
    f.tex:Hide()
    if key == "LB/RB" and WP.ButtonStyle() == "xbox" then f.bg:Hide() else f.bg:Show() end
    f.text:SetText(WP.Keys(key, 18))
    f:SetWidth(math.max(18, (f.text.GetStringWidth and f.text:GetStringWidth() or 12) + 6))
  end
end
Nav.GlyphBadge = GlyphBadge
function Nav.UpdateBadges(root)
  local on = Nav.PromptsOn() and root ~= nil and root ~= WP.Keyboard and root ~= WP.Radial
  if on and WP.FaceTexture then badgeA:SetTexture(WP.FaceTexture("A")); badgeA:Show() else badgeA:Hide() end
  local b = on and Nav.CloseButtonOf(root) or nil
  if b and b ~= Nav.cur and b.IsVisible and b:IsVisible() then
    GlyphBadge(badgeB, "B")
    badgeB:ClearAllPoints(); badgeB:SetPoint("CENTER", b, "TOPRIGHT", 0, 0); badgeB:Show()
  else
    badgeB:Hide()
  end
  local tl = on and Nav.TabNeighbour(-1) or nil
  local tr = on and Nav.TabNeighbour(1) or nil
  -- Vertical tabs place LB/RB cleanly on the outer left edge of their target tab (never inside the tab above!).
  -- Horizontal tabs add a 4px gap so LB/RB never clips the top border of Game / AddOns tabs.
  local tabs = on and Nav.Tabs(root) or {}
  local verticalTabs = #tabs >= 2 and math.abs((tabs[1]:GetLeft() or 0) - (tabs[2]:GetLeft() or 0)) <= 4
  local function Place(f, t, key)
    if t and t.IsVisible and t:IsVisible() then
      GlyphBadge(f, key)
      f:ClearAllPoints()
      if verticalTabs then
        f:SetPoint("RIGHT", t, "LEFT", -4, 0)
      else
        f:SetPoint("BOTTOM", t, "TOP", 0, 8)
      end
      f:Show()
    else
      f:Hide()
    end
  end
  if tl and tl == tr then Place(badgeLB, tl, "LB/RB"); badgeRB:Hide()
  else Place(badgeLB, tl, "LB"); Place(badgeRB, tr, "RB") end
  local pk = on and WP.Picker and WP.Picker.HintFor and WP.Picker.HintFor(Nav.cur, root) or nil
  if pk and hl:IsShown() then
    GlyphBadge(badgeP, pk)
    badgeP:ClearAllPoints(); badgeP:SetPoint("CENTER", hl, "TOPRIGHT", 0, 0); badgeP:Show()
  else
    badgeP:Hide()
  end
end
local holdBar = hl:CreateTexture(nil, "OVERLAY")
holdBar:SetTexture("Interface\\Buttons\\WHITE8X8")
holdBar:Hide()
Nav.holdBar = holdBar
function Nav.UpdateHoldBar()
  local now = GetTime()
  local u = 1
  local h = Nav.ArmedHold()
  local paid = Nav.paidAt and now - Nav.paidAt < 0.35
  if not hl:IsShown() or not (paid or (h and h.node == Nav.cur)) then holdBar:Hide(); return end
  local frac = paid and 1 or math.max(0, math.min(Nav.HoldAge(h) / HOLD_S, 1))
  local w = math.max(1, ((hl:GetWidth() or 0) - 4 * u) * frac)
  holdBar:ClearAllPoints()
  holdBar:SetPoint("BOTTOMLEFT", hl, "BOTTOMLEFT", 2 * u, 2 * u)
  holdBar:SetHeight(4 * u)
  holdBar:SetWidth(w)
  if paid then holdBar:SetVertexColor(0.3, 1, 0.3, 1) else holdBar:SetVertexColor(1, 0.82, 0.1, 1) end
  holdBar:Show()
  Nav.holdFrac = frac
end
table.insert(WP.styleHooks or {}, function() if Nav.root then Nav.UpdateBadges(Nav.root) end end)

local FRIENDLY = {
  MerchantFrame = "Vendor", CharacterFrame = "Character", SpellBookFrame = "Spellbook",
  PlayerTalentFrame = "Talents", QuestLogFrame = "Quest Log", WorldMapFrame = "Map",
  FriendsFrame = "Social", GossipFrame = "Gossip", QuestFrame = "Quest", LootFrame = "Loot",
  BankFrame = "Bank", MailFrame = "Mail", TradeFrame = "Trade", AuctionFrame = "Auction House",
  ClassTrainerFrame = "Trainer", TaxiFrame = "Flight Map", GameMenuFrame = "Game Menu", EscapeMenu = "Game Menu",
  DressUpFrame = "Preview", WowPadRadial = "Main Menu", WowPadUnitMenuFrame = "Target Menu",
  WowPadInfo = "Controller Map", WowPadItemActions = "Item", WowPadFirstTime = "Setup",
  WowPadKeyboard = "Keyboard", DGossipFrame = "Gossip", DQuestFrame = "Quest", ImmersionFrame = "Dialog", OpenMailFrame = "Letter",
  WowPadCard = "Controller card", InterfaceOptionsFrame = "Interface",
  WowPadPadPicker = "Put on pad", AscensionSpellbookFrame = "Spellbook",
}
local function WindowName(f)
  local n = f and f:GetName()
  if not n then return "window" end
  if n:find("^ContainerFrame") then return "Bags" end
  if n:find("^Bagnon") then return n:lower():find("bank") and "Bank" or "Bags" end
  if n:find("^AdiBagsContainer") then return f.isBank and "Bank" or "Bags" end
  if n:find("^StaticPopup") then return "Popup" end
  if n:find("^GroupLootFrame") then return "Loot Roll" end
  if n == "LFDDungeonReadyDialog" then return "Dungeon" end
  if n:find("^DropDownList") then return "Menu" end
  return FRIENDLY[n] or (n:gsub("Frame$", ""))
end

local K = "|cffffd100%s|r %s"
-- One hint: the button(s) in the chosen style (icons / names), then what it does.
local function H(key, text) return { key = key, text = text } end
function Nav.UpdateHints()
  local root = Nav.root
  if not root then focus:Hide(); hints:Hide(); return end
  if root == WP.Radial then focus:Hide(); hints:Hide(); return end -- wheel has its own hints

  local parts
  if root == WorldMapFrame then
    local onPin = Nav.byDpad and Nav.cur and Nav.cur ~= WorldMapButton
    parts = { H("A", onPin and "Select" or "Zoom In"), H("X", onPin and "Right-click" or "Zoom Out"),
              H("D-pad", "Pins"),
              H("B", (GetCurrentMapContinent() or 0) > 0 and "Back" or "Close") }
  elseif root == MerchantFrame then
    -- Vendor: always show what X/Y do, so you know before hovering anything.
    parts = { H("A", "Buy (asks first)"), H("X", "Buy (asks first)"), H("Y", "Preview, hold: Compare"),
              H("B", "Close") }
    if Nav.cur and Nav.cur == _G.MerchantFrameSellJunkFrameAutoSellCheck then
      local on = Nav.cur.GetChecked and Nav.cur:GetChecked()
      parts[1] = H("A", on and "turn off Auto sell junk" or "turn on Auto sell junk (every vendor)")   -- "Hold: " is put before it below
    end
  elseif root:GetName() == "WowPadPadPicker" and WP.Picker and WP.Picker.Hints then
    parts = {}
    for _, p in ipairs(WP.Picker.Hints()) do parts[#parts + 1] = H(p.key, p.text) end
  elseif InBags(root) then
    -- Bags (default, bank, bag addons): X/Y/L3 always listed.
    local trade = Nav.TradeWindow()
    local holding = CursorHasItem and CursorHasItem()
    parts = { H("A", holding and "Put down" or "Pick up"), H("X", trade and ("Hold: " .. X_VERB[trade]) or "Use"),
              H("Y", "Preview, hold: Compare"), H("B", "Close") }
    if WP.ItemMenuHasActions and WP.ItemMenuHasActions() then table.insert(parts, 4, H("L3", "Item actions")) end
  elseif root == WP.Keyboard then
    if WP.Keyboard.IsField() then
      parts = { H("A", "Type"), H("X", "Capital"), H("Y", "Space"),
                H("B", "Delete (empty: close)"), H("Back+A", "Done") }
    else
      parts = { H("A", "Type"), H("X", "Capital"), H("Y", "Space"), H("B", "Delete"),
                H("LB/RB", "Channel"), H("Back+A", "Send") }
    end
  elseif root == NPEDialog then
    local okay, close = WP.TutorialPopupButtons(root)
    parts = {}
    if okay then parts[#parts + 1] = H("A", "Select") end
    if close then parts[#parts + 1] = H("B", "Close") end
  elseif root == LFDDungeonReadyDialog then
    parts = { H("A", "Select"), H("B", "Leave Queue") }
  elseif (root:GetName() or ""):find("^StaticPopup%d$") and HOLD_POPUPS[root.which or ""] then
    parts = { H("A", "Hold: Select"), H("D-pad", "Choose") }
  elseif (root:GetName() or ""):find("^GroupLootFrame%d") then
    parts = { H("A", "Roll"), H("Y", "Preview, hold: Compare"), H("B", "Pass") }
  elseif root:GetName() == "ImmersionFrame" then
    if Nav.cur and Nav.cur == root.TalkBox then
      parts = { H("A", "Continue / Accept"), H("X", "Skip / repeat text"), H("B", "Close") }
    else
      parts = { H("A", "Select"), H("B", "Close") }
    end
  elseif root == QuestLogFrame then
    parts = { H("A", "Select"), H("X", "Track / untrack"), H("B", "Close") }
  elseif root:GetName() == "InterfaceOptionsFrame" then
    local box = Nav.cur and Nav.cur.GetObjectType and Nav.cur:GetObjectType() == "CheckButton"
    parts = { H("A", box and "Change" or "Select"), H("B", "Close") }
  else
    -- Everything else: only what applies everywhere.
    parts = { H("A", "Select"), H("B", "Close") }
  end
  local pk, pt
  if WP.Picker and WP.Picker.HintFor then pk, pt = WP.Picker.HintFor(Nav.cur, root) end
  if pk then
    local at = #parts + 1
    for i, p in ipairs(parts) do if p.key == "B" then at = i; break end end
    table.insert(parts, at, H(pk, pt))
  end
  if Nav.cur and not (root:GetName() or ""):find("^StaticPopup%d$") and Nav.NeedsHold(Nav.cur) then
    for _, p in ipairs(parts) do if p.key == "A" then p.text = "Hold: " .. p.text end end
  end
  -- mouse): B first puts it back, the next B closes. Say so.
  if root ~= WP.Keyboard and GetCursorInfo and GetCursorInfo() then
    for _, p in ipairs(parts) do if p.key == "B" then p.text = "Put back" end end
  end
  if root ~= WorldMapFrame and root ~= WP.Keyboard and WP.WindowPointerWanted and WP.WindowPointerWanted() then
    parts[#parts + 1] = H("R-stick", "Point")
  end
  if #Nav.Tabs(root) > 1 then parts[#parts + 1] = H("LB/RB", "Tabs") end
  if Nav.SpellSection(root, 1) then
    parts[#parts + 1] = H("LT/RT", "Spell sections")
  elseif #Nav.roots > 1 then
    parts[#parts + 1] = H("LT/RT", "Swap window")
  end
  local flat = {}
  for i, p in ipairs(parts) do flat[i] = K:format(WP.Keys(p.key), p.text) end
  LayoutHints(parts)
  hintText:SetText(table.concat(flat, "     "))

  -- Bounding box of the focused window (all bags together), in UIParent units.
  local uiScale = UIParent:GetEffectiveScale()
  local L, B, R, T
  local parts = (root:GetName() == "ImmersionFrame" and root.TalkBox) and ImmersionParts(root) or RootFrames(root)
  for _, f in ipairs(parts) do
    local l, b, w, h = f:GetRect()
    if l then
      -- Blizzard panels are bigger than their artwork; trim the transparent
      -- padding they declare as hit-rect insets.
      local il, ir, it, ib = 0, 0, 0, 0
      if f.GetHitRectInsets then il, ir, it, ib = f:GetHitRectInsets() end
      l, b, w, h = l + il, b + ib, w - il - ir, h - it - ib
      local k = f:GetEffectiveScale() / uiScale
      l, b, w, h = l * k, b * k, w * k, h * k
      L = L and math.min(L, l) or l
      B = B and math.min(B, b) or b
      R = R and math.max(R, l + w) or l + w
      T = T and math.max(T, b + h) or b + h
    end
  end
  if not L then focus:Hide(); hints:Hide(); return end

  hints:ClearAllPoints()
  -- [COA-UI-4]: Never collide with the bottom WowPad action crossbar OR top-center Waypoint strip!
  -- When a modal window extends near the bottom (B < 185 UI units), right-align the hint bar cleanly
  -- above the window's top-right edge (open space clear of Waypoint/status at center and Minimap on right).
  local uiH = UIParent:GetHeight() or 768
  if B < 185 and (T + 38) < uiH then
    hints:SetPoint("BOTTOMRIGHT", UIParent, "BOTTOMLEFT", R, T + 6)
  else
    hints:SetPoint("TOP", UIParent, "BOTTOMLEFT", (L + R) / 2, B - 6)
  end
  hints:Show()
  Nav.UpdateBadges(root)

  if #Nav.roots > 1 then
    focus:ClearAllPoints()
    focus:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", L - 6, T + 6)
    focus:SetPoint("BOTTOMRIGHT", UIParent, "BOTTOMLEFT", R + 6, B - 6)
    focus:Show()
  else
    focus:Hide()
  end
end

---------------------------------------------------------------------------
-- Update loop
---------------------------------------------------------------------------
local elapsedAcc, lastTop, lastMX, lastMY = 0, nil, 0, 0

local function Active()
  return WP.mode == "controller" and WP.ctx == "menu" and WP.set == 0 and not InCombatLockdown()
end
Nav.IsActive = Active

-- Some addon windows (DialogUI) keep invisible, clickable buttons around
-- (unused option slots, helper buttons). In those windows, only buttons that
-- show something (text or a visible picture) count as stops.
local SHOWS_ONLY = { DGossipFrame = true, DQuestFrame = true }
local function ShowsSomething(b)
  if b.GetText then
    local t = b:GetText()
    if t and t ~= "" then return true end
  end
  if b:GetObjectType() == "EditBox" then return true end
  for _, r in ipairs({ b:GetRegions() }) do
    if r:IsShown() and (r.GetAlpha == nil or r:GetAlpha() > 0.05) then
      local layer = r.GetDrawLayer and r:GetDrawLayer()
      if layer ~= "HIGHLIGHT" then
        if r:GetObjectType() == "Texture" and r:GetTexture() then return true end
        if r:GetObjectType() == "FontString" and (r:GetText() or "") ~= "" then return true end
      end
    end
  end
  return false
end

-- EVERY key in 3.3.5 (no key propagation), so the pad's signal keys never reach
-- WowPad's bindings and the pad goes dead in that window. General fix:
--  * controller mode: their keyboard is kept off (their own EnableKeyboard(true)
--    calls are remembered, not applied); desktop mode gives it back;
--  * the "controller mode" signal itself, swallowed by such a window opened in
--    desktop mode, is caught from its OnKeyDown and applied here.
-- Protected frames and WowPad's own frames are never touched.
local grabs = setmetatable({}, { __mode = "k" })   -- frame -> { orig = method, want = bool }

local function Combo(key)
  local m = ""
  if IsAltKeyDown() then m = m .. "ALT-" end
  if IsControlKeyDown() then m = m .. "CTRL-" end
  if IsShiftKeyDown() then m = m .. "SHIFT-" end
  return m .. tostring(key)
end
WP.KeyCombo = Combo

-- closure on a Blizzard frame would taint Blizzard code that calls it, e.g.
-- WorldMapFrame). hooksecurefunc runs the game's own method first, untouched and
-- secure, then our hook, which only switches the keyboard off again in
-- controller mode. g.orig is the raw widget method from the frame's metatable,
-- so our own calls never re-enter the hook.
local function RawEnableKeyboard(f)
  local mt = getmetatable(f)
  local idx = type(mt) == "table" and rawget(mt, "__index")
  local m = type(idx) == "table" and rawget(idx, "EnableKeyboard")
  if type(m) == "function" then return m end
  return f.EnableKeyboard
end

local function MapPageHeld()
  local h = WP.header
  return h and (h:GetAttribute("pa") == 1 or h:GetAttribute("pb") == 1)
end

local function Guard(f)
  if grabs[f] then return grabs[f] end
  local n = f.GetName and f:GetName()
  if f == WorldMapFrame or (n and n:find("^WowPad")) or (f.IsProtected and f:IsProtected()) then return nil end
  if not (f.EnableKeyboard and f.IsKeyboardEnabled) then return nil end
  local g = { orig = RawEnableKeyboard(f), want = f:IsKeyboardEnabled() and true or false }
  grabs[f] = g
  hooksecurefunc(f, "EnableKeyboard", function(self, on)
    g.want = on and true or false
    if on and WP.mode == "controller" then g.orig(self, false) end
  end)
  -- up that reached a keyboard-holding frame, seen on the death popup and "Resurrect now?", and the pad's wake was not heard
  -- there): the wake is F6 alone (WP.WAKE_KEY, page A: its key-down switches to controller mode, as the header's binding
  -- does). F6 while F7 (page B) is held, at most 1 s, is the DLL's "desktop" (F7 + F6): not a wake.
  local pageB
  f:HookScript("OnKeyDown", function(self, key)
    if key == WP.PAGE_KEYS[2] then pageB = GetTime(); return end
    if key ~= WP.WAKE_KEY or (pageB and GetTime() - pageB <= 1) then return end
    g.orig(self, false)                    -- let the pad's next keys through at once
    if WP.header and not InCombatLockdown() then WP.header:SetAttribute("mode", "controller") end
  end)
  f:HookScript("OnKeyUp", function(_, key) if key == WP.PAGE_KEYS[2] then pageB = nil end end)
  return g
end

local function ReleaseKeyboardGrabs(roots)
  for _, f in ipairs(roots) do
    if f.IsKeyboardEnabled and f:IsKeyboardEnabled() then
      local g = Guard(f)
      if g and WP.mode == "controller" then g.orig(f, false) end
    end
  end
  if WP.mode ~= "controller" then return end
  for f, g in pairs(grabs) do
    if f:IsKeyboardEnabled() then g.orig(f, false) end
  end
end
Nav.ReleaseKeyboardGrabs = ReleaseKeyboardGrabs

-- The stock fullscreen map is protected on this client. Its keyboard grab
-- changes only out of combat, separately from the generic window guard.
table.insert(WP.setupHooks, function()
  local map = WorldMapFrame
  if not (map and map.EnableKeyboard and map.IsKeyboardEnabled) then return end
  local raw = RawEnableKeyboard(map)
  local function EnabledKeyboard()
    local value = map:IsKeyboardEnabled()
    return value == true or value == 1
  end
  local requested, refused = EnabledKeyboard(), nil
  local function ApplyKeyboard(want)
    if InCombatLockdown() then return false end
    if EnabledKeyboard() == want then return true end
    if refused == want then return false end
    local ok = pcall(raw, map, want)
    if not ok or EnabledKeyboard() ~= want then
      -- Leave stock map input in place. Its own Back/map toggle still closes.
      refused = want
      Nav.mapKeyboardGuard = want and "restore-refused" or "release-refused"
      return false
    end
    refused = nil
    Nav.mapKeyboardGuard = want and "restored" or "released"
    return true
  end
  local function Sync()
    if InCombatLockdown() then return end
    local padOwnsKeys = map:IsShown() and (WP.mode == "controller" or MapPageHeld())
    ApplyKeyboard(requested and not padOwnsKeys)
    local capture = map:IsShown() and EnabledKeyboard() and 1 or 0
    if WP.header:GetAttribute("mapcapture") ~= capture then WP.header:SetAttribute("mapcapture", capture) end
  end
  hooksecurefunc(map, "EnableKeyboard", function(_, want)
    want = want == true or want == 1
    if requested ~= want then refused = nil end
    requested = want
    Sync()
  end)
  -- Short Back opens during F7; OnShow must finish before F7 up reaches WoW.
  map:HookScript("OnShow", function() refused = nil; Sync() end)
  map:HookScript("OnHide", Sync)
  local pageBAt
  map:HookScript("OnKeyDown", function(_, key)
    if key == WP.PAGE_KEYS[2] then pageBAt = GetTime(); return end
    if key ~= WP.WAKE_KEY or (pageBAt and GetTime() - pageBAt <= 1) then return end
    if WP.mode == "desktop" and ApplyKeyboard(false) then WP.header:SetAttribute("mode", "controller") end
  end)
  map:HookScript("OnKeyUp", function(_, key) if key == WP.PAGE_KEYS[2] then pageBAt = nil end end)
  WP.header:HookScript("OnAttributeChanged", function(_, name, value)
    -- F7 + F6 switches to desktop before F7 itself is released.
    if WP.mode == "desktop" and value == 0 and (name == "pa" or name == "pb") and map:IsShown() then Sync() end
  end)
  table.insert(WP.modeHooks, Sync)
  local combat = CreateFrame("Frame")
  combat:RegisterEvent("PLAYER_REGEN_ENABLED")
  combat:SetScript("OnEvent", Sync)
  Sync()
end)

table.insert(WP.modeHooks, function(mode)
  for f, g in pairs(grabs) do
    if mode == "controller" then g.orig(f, false)
    elseif g.want and f:IsShown() then g.orig(f, true) end
  end
end)

-- of the quest greeting list are buttons inside a scroll frame's scroll child; on this client the walk above never
-- reached them (only the scroll arrows and Goodbye were stops: why is not proven by reading, the scroll child is
-- not listed as a child, or its rectangle is not in screen units). They are added here BY NAME, every shown one
-- with a label, whatever the walk found. None of them pays (options open a vendor, a quest, a binding question).
local LIST_BUTTONS = {
  GossipFrame = { "GossipTitleButton%d", "NUMGOSSIPBUTTONS", 40 },
  QuestFrame  = { "QuestTitleButton%d", "MAX_NUM_QUESTS", 32 },
}
Nav.LIST_BUTTONS = LIST_BUTTONS
local function AddListButtons(root, nodes)
  local spec = LIST_BUTTONS[root:GetName() or ""]
  if not spec then return end
  local have = {}
  for _, n in ipairs(nodes) do have[n] = true end
  local max = tonumber(_G[spec[2]]) or spec[3]
  for i = 1, max do
    local b = _G[spec[1]:format(i)]
    if type(b) == "table" and b.IsVisible and b:IsVisible() and not have[b] and Usable(b)
       and b.GetText and (b:GetText() or "") ~= "" then
      nodes[#nodes + 1] = b
    end
  end
end

-- is a rig check, TEST-PLAN 3a.4): AscensionSpellbookFrame's 12 spell / pet buttons ($parentSpellButton<i> of Content.Spells /
-- Content.PetSpells, Ascension_Spellbook.xml 551-620 / 663 / 725). Only shown, enabled ones (an empty one is disabled: Clear()).
local NAMED_NODES = {
  AscensionSpellbookFrame = { "AscensionSpellbookFrameContentSpellsSpellButton%d", "AscensionSpellbookFrameContentPetSpellsSpellButton%d" },
  -- that reward choice; none of them pays or accepts anything.
  QuestFrame = { "QuestInfoItem%d", "QuestRewardItem%d" },
}
Nav.NAMED_NODES = NAMED_NODES
-- Start on a spell that can actually go on the controller bar.
local function FirstBookSpell(root, nodeSet)
  local specs = NAMED_NODES[root:GetName()]
  local first
  for _, fmt in ipairs(specs or {}) do
    for i = 1, 12 do
      local b = _G[fmt:format(i)]
      if b and nodeSet[b] and rawget(b, "spell") then
        first = first or b
        if b.bookType ~= "pet" and not b.isPassive then return b end
      end
    end
  end
  return first
end

local function AddNamedNodes(root, nodes)
  local specs = NAMED_NODES[root:GetName() or ""]
  if not specs then return end
  local have = {}
  for _, n in ipairs(nodes) do have[n] = true end
  for _, fmt in ipairs(specs) do
    for i = 1, 12 do
      local b = _G[fmt:format(i)]
      if type(b) == "table" and b.IsVisible and b:IsVisible() and not have[b] and Usable(b) then
        nodes[#nodes + 1] = b
        have[b] = true
      end
    end
  end
end

local function CollectNodes(root)
  local nodes, scrolls = {}, {}
  if root and root == NPEDialog then
    nodes[1] = WP.TutorialPopupButtons(root)
  elseif root then
    for _, f in ipairs(RootFrames(root)) do Collect(f, nodes, 0, scrolls) end
    AddListButtons(root, nodes)
    AddNamedNodes(root, nodes)
    if SHOWS_ONLY[root:GetName() or ""] then
      local kept = {}
      for _, n in ipairs(nodes) do if ShowsSomething(n) then kept[#kept + 1] = n end end
      nodes = kept
    end
  end
  Nav.nodes, Nav.nodeSet, Nav.scrolls = nodes, {}, scrolls
  for _, n in ipairs(nodes) do Nav.nodeSet[n] = true end
  return nodes
end

local function RootOfFrame(f)
  local owner = {}
  for _, r in ipairs(Nav.roots) do
    for _, part in ipairs(RootFrames(r)) do owner[part] = r end
  end
  local depth = 0
  while f and depth < 16 do
    if owner[f] then return owner[f] end
    f, depth = f.GetParent and f:GetParent(), depth + 1
  end
end
Nav.RootOfFrame = RootOfFrame

local function PinnedRoot(root)
  local n = root and root.GetName and root:GetName() or ""
  return root == WP.Keyboard or n:find("^StaticPopup%d$") ~= nil or n:find("^GroupLootFrame%d") ~= nil
         or n == "NPEDialog" or n == "LFDDungeonReadyDialog" or n == "WowPadItemActions"
         or n == "WowPadPadPicker"
end

function Nav.Refresh()
  Nav.roots = CollectRoots()
  ReleaseKeyboardGrabs(Nav.roots)
  local open = {}
  for _, r in ipairs(Nav.roots) do open[r] = true end
  for r in pairs(Nav.memory) do if not open[r] then Nav.memory[r] = nil end end
  local top = Nav.roots[1]
  -- Back from a pause (trigger released, combat over): same window as before,
  -- unless a new one opened on top meanwhile.
  local resume = Nav.resume
  Nav.resume = nil
  if resume and open[resume.root] and resume.top == top then Nav.root, lastTop = resume.root, top end
  local stillOpen = false
  for _, r in ipairs(Nav.roots) do if r == Nav.root then stillOpen = true end end
  if top ~= lastTop or not stillOpen then
    Nav.root = top                       -- new window on top grabs focus
    Nav.MarkFresh()
    -- Start on the window's default button, not wherever the hidden pointer
    -- happens to be (the crosshair spot).
    Nav.byDpad = true
    Nav.Select(nil)
    lastMX, lastMY = GetCursorPosition()
  end
  lastTop = top

  local nodes = CollectNodes(Nav.root)

  -- Follow the pointer when it moves onto a node.
  local mx, my = GetCursorPosition()
  -- (Not on the radial: it selects by stick direction instead.)
  if Nav.root ~= WP.Radial and math.abs(mx - lastMX) + math.abs(my - lastMY) > 2 then
    Nav.byDpad = false   -- the stick moved the pointer: the map cursor follows it again
    local mf = GetMouseFocus()
    if mf and mf == Nav.shield and Nav.NodeAt then mf = Nav.NodeAt(mx, my) end
    -- the character sheet): that window takes the focus, like a mouse would, so the
    -- gold box and A always act where the pointer is. Never away from a popup or
    -- the on-screen keyboard (their answer comes first).
    if mf and not Nav.nodeSet[mf] and not PinnedRoot(Nav.root) then
      local r = RootOfFrame(mf)
      if r and r ~= Nav.root and r ~= WP.Radial then
        Nav.Select(nil)
        Nav.root = r
        nodes = CollectNodes(r)
      end
    end
    if mf and Nav.nodeSet[mf] then Nav.Select(mf) end
  end
  lastMX, lastMY = mx, my

  if not Nav.cur or not Nav.nodeSet[Nav.cur] then
    -- Back to where this window was: the same node, else the nearest one.
    local mem = Nav.root and Nav.memory[Nav.root]
    if mem then
      local pick = Nav.nodeSet[mem.node] and mem.node
      if not pick and mem.x then
        local bd
        for _, n in ipairs(nodes) do
          local x, y = Center(n)
          if x then
            local d = (x - mem.x) ^ 2 + (y - mem.y) ^ 2
            if not bd or d < bd then pick, bd = n, d end
          end
        end
      end
      if pick then Nav.Select(pick); Nav.UpdateHints(); return end
    end
    local pref
    local rn = Nav.root and Nav.root:GetName()
    if rn and rn:find("^StaticPopup%d$") then pref = { _G[rn .. "Button2"] }
    elseif rn == "AscensionSpellbookFrame" then pref = { FirstBookSpell(Nav.root, Nav.nodeSet) }
    elseif rn == "WowPadItemActions" then pref = { WowPadItemActionsCancel }
    elseif rn == "WowPadPadPicker" then pref = { WP.Picker and WP.Picker.Pref and WP.Picker.Pref() }
    elseif rn == "WowPadFirstTime" then pref = { WowPadFirstTimeNext }
    elseif rn == "WowPadCard" then pref = { _G.WowPadCardOkay }
    elseif rn == "WowPadKeyboard" then pref = { WP.Keyboard.firstKey }
    elseif rn == "DGossipFrame" then pref = { _G.DGossipTitleButton1 }
    elseif rn == "GossipFrame" then pref = { _G.GossipTitleButton1 }
    elseif rn == "QuestFrame" then
      -- pick fell to DefaultNode = Decline and A turned the quest down. As on DQuestFrame: Accept / Continue / Complete Quest;
      -- a reward page with 2+ item choices starts on the first choice (Complete Quest refuses until one is picked). Every
      -- page counts as a new window (QuestPageShown below): saved focus dropped, the fresh-window guard armed again.
      local choices = QuestFrameRewardPanel and QuestFrameRewardPanel:IsVisible() and GetNumQuestChoices
        and (tonumber(GetNumQuestChoices()) or 0) or 0
      pref = { _G.QuestTitleButton1 }
      if choices > 1 then pref[#pref + 1] = _G.QuestInfoItem1; pref[#pref + 1] = _G.QuestRewardItem1 end
      for _, b in ipairs({ _G.QuestFrameAcceptButton, _G.QuestFrameCompleteButton, _G.QuestFrameCompleteQuestButton }) do
        pref[#pref + 1] = b
      end
    elseif rn == "OpenMailFrame" then    -- the attachment, else the money, else Reply
      pref = { _G.OpenMailAttachmentButton1, _G.OpenMailMoneyButton, _G.OpenMailLetterButton, _G.OpenMailReplyButton }
    elseif rn == "ImmersionFrame" then   -- first option, else the talk box (continue / accept)
      local t = Nav.root.TitleButtons
      pref = { t and t.Buttons and t.Buttons[1], Nav.root.TalkBox }
    elseif rn == "DQuestFrame" then
      pref = { _G.DQuestFrameAcceptButton, _G.DQuestFrameCompleteButton, _G.DQuestFrameCompleteQuestButton }
    elseif rn == "LFDDungeonReadyDialog" then pref = { FindButton(Nav.root, "EnterDungeonButton", ENTER_DUNGEON) }
    elseif rn and rn:find("^GroupLootFrame%d") then
      -- Need if allowed, else Greed (disabled buttons aren't nodes).
      pref = { _G[rn .. "RollButton"], _G[rn .. "GreedButton"], _G[rn .. "DisenchantButton"] }
    end
    local pick
    for _, p in ipairs(pref or {}) do
      if p and Nav.nodeSet[p] then pick = p; break end
    end
    Nav.Select(pick or DefaultNode(nodes))
  end
  Nav.UpdateHints()
end

---------------------------------------------------------------------------
---------------------------------------------------------------------------
-- The DLL clicks RAW in three places: pointer mode (R3; RT = left click, LT = right click, at WoW's pointer), X
-- at rest (a right click at the crosshair) and a ground spell placed with A (a left click). A raw right click on
-- a bag item with a vendor open sells it at once; a raw click on Train, Repair, Send, Trade, Buyout, a flight
-- path or the barber's Okay pays at once; a raw click on a popup's first button accepts it (Release Spirit
-- too). None of Nav's holds, questions or checks happen. So while one of Nav.SHIELD_WINDOWS or any popup is
-- shown AND the pad may click (controller mode, pointer mode, or the pad state saved at a /reload until the DLL
-- tells it again), a plain frame covers the whole screen above every window: a raw click lands on it and does
-- NOTHING but make the button under the pointer Nav's choice; the pad's own A / X then act on it, through the
-- holds, questions and checks. In desktop mode (the person's real mouse) the shield is down. A plain frame
-- (not secure): it shows and hides in combat too, and it can never click anything itself.
local shield = CreateFrame("Frame", "WowPadClickShield", UIParent)
shield:SetFrameStrata("TOOLTIP")
shield:SetFrameLevel(120)
shield:SetAllPoints(UIParent)
shield:EnableMouse(true)
shield:Hide()
Nav.shield = shield

-- The shown, usable button under the screen point x, y (GetCursorPosition units), and its window: the first
-- window in Nav's priority order that has one there; the smallest button wins (one inside another).
local function NodesOf(r)   -- the nodes of a window, leaving Nav's own lists as they are
  if r == Nav.root and Nav.nodes then return Nav.nodes end
  local a, b, c = Nav.nodes, Nav.nodeSet, Nav.scrolls
  local list = CollectNodes(r)
  Nav.nodes, Nav.nodeSet, Nav.scrolls = a, b, c
  return list
end
function Nav.NodeAt(x, y)
  local roots = (#Nav.roots > 0) and Nav.roots or CollectRoots()
  for _, r in ipairs(roots) do
    local best, area
    for _, n in ipairs(NodesOf(r)) do
      local l, b, R, T = Rect(n)
      if l and x >= l and x <= R and y >= b and y <= T then
        local a = (R - l) * (T - b)
        if not area or a < area then best, area = n, a end
      end
    end
    if best then return best, r end
  end
  return nil
end

-- Does a popup or a transaction window show now? (its name, or nil)
function Nav.ShieldWindow()
  for _, name in ipairs(Nav.SHIELD_WINDOWS) do
    local f = _G[name]
    if type(f) == "table" and f.IsShown and f:IsShown() then return name end
  end
  for i = 1, STATICPOPUP_NUMDIALOGS or 4 do
    local p = _G["StaticPopup" .. i]
    if p and p:IsShown() then return p:GetName() end
  end
  return nil
end
-- May the pad click raw now? (the add-on's view of the DLL's mode; WP.padRestored: below, after a /reload)
-- (or a typed character) says OFF. 2m-2z5 read WP.pointer == true, a flag that the add-on's own switch to desktop (the chat box's
-- Core.lua is not loaded, the offline worlds that run Nav.lua alone: WP.pointer then.)
function Nav.PadMayClick()
  local s = WP.pointerState
  if s == nil then s = (WP.pointer == true) and "on" or "off" end
  return WP.mode == "controller" or WP.pointer == true or s ~= "off" or WP.padRestored == true
end
function Nav.UpdateShield()
  if WP.padRestored and GetTime() > (Nav.padRestoredUntil or 0) then WP.padRestored = nil end
  local on = Nav.PadMayClick() and Nav.ShieldWindow() ~= nil
  if on and not shield:IsShown() then
    shield:Show()
    if WowPadDB and WowPadDB.debug then WP.Print("Click shield up: " .. tostring(Nav.ShieldWindow())) end
  elseif not on and shield:IsShown() then
    shield:Hide()
  end
end
WP.UpdateShield = Nav.UpdateShield
table.insert(WP.modeHooks, function() WP.padRestored = nil; Nav.UpdateShield() end)   -- the DLL told us its mode

-- next frame: a raw click the game handles after the window appeared, even in the same frame, lands on the
-- shield. Every transaction window and popup that exists is hooked at load, after every add-on load (the trainer,
-- auction, barber and guild bank windows load on demand: ADDON_LOADED comes before they are first shown) and,
-- as a safety net, on every frame. Hooked once each (HookScript: the window's own script runs first, untouched).
local shieldHooked = setmetatable({}, { __mode = "k" })
local function ShieldOnShow() Nav.UpdateShield() end
function Nav.HookShieldWindows()
  local function hook(f)
    if type(f) == "table" and not shieldHooked[f] and f.HookScript then
      shieldHooked[f] = true
      f:HookScript("OnShow", ShieldOnShow)
    end
  end
  for _, name in ipairs(Nav.SHIELD_WINDOWS) do hook(_G[name]) end
  for i = 1, STATICPOPUP_NUMDIALOGS or 4 do hook(_G["StaticPopup" .. i]) end
end
Nav.HookShieldWindows()

-- A /reload starts the add-on in desktop mode while the DLL may still be in controller / pointer mode (it tells
-- the add-on again on its next mode change, on a pad press 10 s after it last did, and in pointer mode on a
-- trigger press). Until it does, the shield follows the pad state saved at the reload: saved at most 20 s
-- before this load (a /reload; a logout and a new login take longer), used at most 60 s. WowPad's own settings.
-- UNCONFIRMED): a record at most RELOAD_S old (a /reload; 120 s, not 20: a slow /reload must not be taken for a new login)
-- carries the DLL's last word: ON / UNCONFIRMED -> UNCONFIRMED, OFF -> OFF. No such record (a new login, through the login and
-- character screens, where the DLL leaves pointer mode): OFF, the one exception of the rule. The saved "pointer" is true unless
-- the state was OFF (UNCONFIRMED is saved as true).
-- in the record as "how": the game's own logout / quit functions called out of a fight (the game menu's Log Out / Exit Game,
-- /logout, /camp, /quit: Logout, Quit, ForceQuit) or its camping / quitting countdown (PLAYER_CAMPING, PLAYER_QUITING), not
-- (2z8: no longer « cancelled since by LOGOUT_CANCEL », see below) followed by no reload request (/reload's ConsoleExec("reloadui"), ReloadUI), and at most
-- LEAVE_S old at PLAYER_LOGOUT. A "logout" record is a new login at the next PLAYER_LOGIN whatever its age (the character
-- screens reset the DLL: rule 4's exception). Without that evidence (a /reload, but also a disconnect or a closed window) the
-- record is read as 2z6 did: a /reload if at most RELOAD_S old (UNCONFIRMED / OFF carried), else a new login. A misread can
-- only go to the safe side (a logout read as a /reload: UNCONFIRMED, the shield waits for a typed character or a DLL signal).
-- resting in an inn: Logout, LOGOUT_CANCEL, PLAYER_LOGOUT), so LOGOUT_CANCEL no longer erases anything: the LATEST request
-- decides (a reload request after a logout request, e.g. a cancelled countdown then /reload, is a reload). Three tiers at
-- PLAYER_LOGOUT, saved as "by": "reload" (a fresh reload request: ReloadUI, ConsoleExec("reloadui")), "logout" (a fresh logout
-- request or countdown), "none" (neither: read by age as 2z6 did). A reload with no evidence (ElvUI calls its own saved copy of
-- ReloadUI: StaticPopups.lua, /rl) stays on the safe side (UNCONFIRMED). A record "by" a reload request is a /reload whatever
-- its age (a slow /reload is no new login). "cancel": seconds since the last LOGOUT_CANCEL (rig evidence only).
local LEAVE_S = 30   -- (the camping countdown is 20 s)
Nav.LEAVE_S = LEAVE_S
local function Leaving(how) Nav.leaving = how and { how = how, at = GetTime() } or nil end
local function LoggingOut()
  if InCombatLockdown() or (UnitAffectingCombat and UnitAffectingCombat("player")) then return end   -- refused in a fight
  Leaving("logout")
end
if type(hooksecurefunc) == "function" then
  if type(Logout) == "function" then hooksecurefunc("Logout", LoggingOut) end
  if type(Quit) == "function" then hooksecurefunc("Quit", LoggingOut) end
  if type(ForceQuit) == "function" then hooksecurefunc("ForceQuit", function() Leaving("logout") end) end
  if type(ReloadUI) == "function" then hooksecurefunc("ReloadUI", function() Leaving("reload") end) end
  if type(ConsoleExec) == "function" then
    hooksecurefunc("ConsoleExec", function(cmd)
      if type(cmd) == "string" and cmd:lower():find("reloadui", 1, true) then Leaving("reload") end
    end)
  end
end
local padEv = CreateFrame("Frame")
padEv:RegisterEvent("PLAYER_LOGOUT")
padEv:RegisterEvent("PLAYER_LOGIN")
padEv:RegisterEvent("ADDON_LOADED")
padEv:RegisterEvent("PLAYER_CAMPING")
padEv:RegisterEvent("PLAYER_QUITING")
padEv:RegisterEvent("LOGOUT_CANCEL")
local RELOAD_S = 120
Nav.RELOAD_S = RELOAD_S
padEv:SetScript("OnEvent", function(_, event)
  if event == "ADDON_LOADED" then Nav.HookShieldWindows(); return end
  if event == "PLAYER_CAMPING" or event == "PLAYER_QUITING" then Leaving("logout"); return end
  if event == "LOGOUT_CANCEL" then Nav.cancelAt = GetTime(); return end
  if event == "PLAYER_LOGOUT" then
    WowPadCharDB = WowPadCharDB or {}
    local ptr = WP.pointer == true or (WP.pointerState ~= nil and WP.pointerState ~= "off")
    local l = Nav.leaving
    local fresh = l and GetTime() - l.at <= LEAVE_S
    local how = (fresh and l.how == "logout") and "logout" or "reload"
    local by = fresh and l.how or "none"
    local cancel = Nav.cancelAt and math.floor(GetTime() - Nav.cancelAt + 0.5) or nil
    WowPadCharDB.padAtReload = { mode = WP.mode, pointer = ptr, at = time(), how = how, by = by, cancel = cancel }
    return
  end
  if event ~= "PLAYER_LOGIN" then return end
  local s = WowPadCharDB and WowPadCharDB.padAtReload
  if WowPadCharDB then WowPadCharDB.padAtReload = nil end
  local reload = type(s) == "table" and type(s.at) == "number" and s.how ~= "logout"
                 and (time() - s.at <= RELOAD_S or s.by == "reload")
  if reload and time() - s.at <= 20 and (s.mode == "controller" or s.pointer) then
    WP.padRestored = true
    Nav.padRestoredUntil = GetTime() + 60
  end
  if WP.SetPointer then
    if reload and s.pointer then WP.SetPointer("unconfirmed", "a /reload in pointer mode (the DLL's last word was ON)")
    elseif reload then WP.SetPointer("off", "a /reload: the DLL's last word was OFF")
    else WP.SetPointer("off", "a new login (the DLL leaves pointer mode on the character screens)") end   -- (2z7: a "logout" record too)
  end
end)

-- A raw click on the shield: nothing happens, except that the button under the pointer becomes the choice.
local shieldSaidAt = -100
local function ShieldClick(_, button)
  local x, y = GetCursorPosition()
  local n, r = Nav.NodeAt(x, y)
  Nav.shieldClicks = (Nav.shieldClicks or 0) + 1
  if n and not InCombatLockdown() then
    if r ~= Nav.root then Nav.Select(nil); Nav.root = r end
    Nav.byDpad = true
    Nav.Select(n)
    Nav.UpdateHints()
  end
  if GetTime() - shieldSaidAt > 3 then
    shieldSaidAt = GetTime()
    if UIErrorsFrame and UIErrorsFrame.AddMessage then
      UIErrorsFrame:AddMessage("Pointer clicks do nothing here: use A / X (hold where it pays).", 1, 0.82, 0)
    end
  end
  if WowPadDB and WowPadDB.debug then
    WP.Print(("Click shield: %s click caught (%s selected)"):format(tostring(button), tostring(n and n:GetName())))
  end
end
shield:SetScript("OnMouseDown", ShieldClick)

local nf = CreateFrame("Frame")
local hadRoots = false
nf:SetScript("OnUpdate", function(_, elapsed)
  -- frame in which A went down counts (the first update after the press: its
  -- elapsed covers the moment of the real press); a stall later in the hold does
  -- not shorten what GetTime() measures, so it adds nothing.
  Nav.frameDt = elapsed
  -- forces the action context then, so A / X's key-up goes to Jump / interact and never reaches Nav), a mode or a context
  -- change drops it at once
  if (Nav.hold or Nav.xhold) and not Active() then Nav.DropHolds() end
  local h = Nav.hold
  if h and not h.seen then
    h.seen = true
    if elapsed > (h.slack or 0) then h.slack = elapsed end
  end
  local xh = Nav.xhold
  if xh and not xh.seen then
    xh.seen = true
    if elapsed > (xh.slack or 0) then xh.slack = elapsed end
  end
  Nav.UpdateHoldBar()
  Nav.HookShieldWindows()
  Nav.UpdateShield()
  elapsedAcc = elapsedAcc + elapsed
  if elapsedAcc < 0.1 then return end
  elapsedAcc = 0
  local anyRoot
  if Active() then
    Nav.Refresh()
    anyRoot = #Nav.roots > 0
  else
    -- that grab the keyboard, so the pad can still switch to controller mode there.
    local r = CollectRoots()
    ReleaseKeyboardGrabs(r)
    anyRoot = #r > 0
  end
  -- last window closes, so it can never be dropped on the world (Destroy popup).
  if hadRoots and not anyRoot and WP.mode == "controller" and CursorHasItem and CursorHasItem() then
    ClearCursor()
  end
  hadRoots = anyRoot
  if Active() then
  elseif Nav.cur or hl:IsShown() or hints:IsShown() then
    -- Paused (trigger held, combat...): keep memory of windows still open.
    for r in pairs(Nav.memory) do if not r:IsVisible() then Nav.memory[r] = nil end end
    -- Remember which window had focus (a trigger press may just have swapped it).
    if Nav.root then Nav.resume = { root = Nav.root, top = lastTop } end
    Nav.Select(nil)
    Nav.root, lastTop = nil, nil
    Nav.UpdateHints()
  end
end)

-- The scroll bar of a list (Blizzard names it <scrollframe>ScrollBar).
local function ScrollBarOf(sf)
  local n = sf:GetName()
  local bar = (n and _G[n .. "ScrollBar"]) or sf.ScrollBar
  if not bar then
    for _, c in ipairs({ sf:GetChildren() }) do
      if c.GetObjectType and c:GetObjectType() == "Slider" then bar = c; break end
    end
  end
  if bar and bar:IsVisible() and bar.GetValue then return bar end
end

-- D-pad up/down at the edge of a list: scroll the list one row instead of
-- leaving it (auction house, professions, quest log...). Returns true if it did.
-- The list the selected row belongs to, as (scroll bar, inList(node)):
--  1. a scroll frame the row sits inside (most lists), or
--  2. Blizzard's "faux" lists (auction house): the rows sit beside their scroll
--     frame, so take the nearest scroll bar to the row's right, at its height.
-- Only when the D-pad would otherwise leave the list (nxt isn't in it).
local function ListOf(cur, nxt)
  for _, sf in ipairs(Nav.scrolls) do
    if CenterIn(cur, sf) and not (nxt and CenterIn(nxt, sf)) then
      local bar = ScrollBarOf(sf)
      if bar then return bar, function(n) return CenterIn(n, sf) end end
    end
  end
  local x, y = Center(cur)
  if not x then return nil end
  -- The row's right end (an auction icon: its whole row) must sit right next
  -- to the bar, so a list without a scroll bar of its own (the auction
  -- categories) never scrolls the list beside it.
  local row = cur.GetParent and cur:GetParent()
  local _, _, rowRight = Rect((row and AuctionRow(row)) and row or cur)
  if not rowRight then return nil end
  local best, bestD, bestRect
  for _, sf in ipairs(Nav.scrolls) do
    local bar = ScrollBarOf(sf)
    local L, B, R, T
    if bar then L, B, R, T = Rect(bar) end
    if L and y >= B - 2 and y <= T + 2 and L >= x and L - rowRight <= 40
       and (not bestD or L - x < bestD) then
      best, bestD, bestRect = bar, L - x, { L, B, T }
    end
  end
  if not best then return nil end
  local L, B, T = bestRect[1], bestRect[2], bestRect[3]
  local function inList(n)
    local nx, ny = Center(n)
    return nx and nx < L and ny >= B - 2 and ny <= T + 2
  end
  if nxt and inList(nxt) then return nil end
  return best, inList
end

-- D-pad up/down at the edge of a list: scroll the list one row instead of
-- leaving it (auction house, professions, quest log...). Returns true if it did.
local function TryScroll(cur, nxt, dy)
  if dy == 0 or not Nav.scrolls then return false end
  local bar, inList = ListOf(cur, nxt)
  if not bar then return false end
  local lo, hi = bar:GetMinMaxValues()
  local v = bar:GetValue()
  -- One row: an auction icon steps by its row's height (the list counts rows).
  local row = cur.GetParent and cur:GetParent()
  local step = math.max(((row and AuctionRow(row)) and row:GetHeight()) or cur:GetHeight() or 16, 8)
  local nv = v - dy * step               -- D-pad down (dy = -1) = scroll down
  nv = math.max(lo, math.min(hi, nv))
  if math.abs(nv - v) <= 0.5 then return false end
  local x, y = Center(cur)
  bar:SetValue(nv)
  -- Stay on the same screen row: same button for Blizzard's row lists, the
  -- next item for lists that really move.
  Nav.Refresh()
  local best, bd
  for _, n in ipairs(Nav.nodes) do
    local nx, ny = Center(n)
    if nx and inList(n) then
      local d = (nx - x) ^ 2 + (ny - y) ^ 2
      if not bd or d < bd then best, bd = n, d end
    end
  end
  if best then
    if best == Nav.cur then CallScript(best, "OnLeave"); Nav.cur = nil end
    Nav.Select(best)                    -- re-select: refreshes the tooltip
  end
  return true
end

function Nav.Move(dx, dy)
  if not Active() then return end
  if WakeSkip("D-pad") then return end
  if WP.Radial and Nav.root == WP.Radial and WP.Radial:IsShown() and WP.Radial.Dpad then
    Nav.byDpad = true
    WP.Radial.Dpad(dx, dy)
    return
  end
  Nav.Refresh()
  local nxt = Nav.cur and Pick(Nav.cur, Nav.nodes, dx, dy)
  if Nav.cur and TryScroll(Nav.cur, nxt, dy) then Nav.byDpad = true; return end
  if nxt then Nav.Select(nxt); Nav.byDpad = true end
end

-- Bottom tabs use LB/RB. The Ascension book has a second, vertical set of
-- school buttons that is present only on the Spells page.
function Nav.SpellSection(root, step)
  if not root or root ~= _G.AscensionSpellbookFrame then return end
  local side = root.SideBar
  if not side or not side:IsVisible() or not side.Tabs then return end
  local tabs = side.Tabs
  for current, tab in ipairs(tabs) do
    if tab == root.selectedSideTab then
      for offset = 1, #tabs - 1 do
        local other = tabs[(current - 1 + step * offset) % #tabs + 1]
        if other.HasInfo and other:IsVisible() and Enabled(other) then return other end
      end
      return
    end
  end
end

function Nav.CycleRoot(step)
  if #Nav.roots < 2 then return end
  local idx = 1
  for i, r in ipairs(Nav.roots) do if r == Nav.root then idx = i end end
  idx = (idx - 1 + step) % #Nav.roots + 1
  Nav.root = Nav.roots[idx]
  Nav.Select(nil)
  Nav.Refresh()
end

-- Tab buttons along the bottom of a window (Character, Social, Spellbook,
-- Talents, Auction House...), left to right. Hidden tabs (Pet without a pet)
-- are left out.
local SIDE_TABS = { SpellBookFrame = "SpellBookSkillLineTab%d" }   -- spell schools
-- sheet is AscensionCharacterFrame, whose tabs come from the client's TabSystemMixin: unnamed CheckButtons in root.tabs
-- (SharedXML/TabSystem: the open one is root.currentTab, checked and disabled), not "<name>Tab<i>" Buttons. Any window with
-- such a tab system is read from it first.
local function SystemTabs(root)
  local list = {}
  if type(root) ~= "table" then return list end
  -- [COA-UI-4]: Prefer explicit visual tab order when provided (e.g. CustomHubWindow grouped sidebar).
  if type(root.tabVisualOrder) == "table" then
    for _, t in ipairs(root.tabVisualOrder) do
      if type(t) == "table" and t.GetObjectType and t.IsVisible and t:IsVisible() then
        local ot = t:GetObjectType()
        if ot == "CheckButton" or ot == "Button" then list[#list + 1] = t end
      end
    end
    if #list > 0 then return list end
  end
  if type(root.tabs) ~= "table" then return list end
  for _, t in ipairs(root.tabs) do
    if type(t) == "table" and t.GetObjectType and t.IsVisible and t:IsVisible() then
      local ot = t:GetObjectType()
      if ot == "CheckButton" or ot == "Button" then list[#list + 1] = t end
    end
  end
  table.sort(list, function(a, b)
    local al = math.floor((a:GetLeft() or 0) / 8 + 0.5)
    local bl = math.floor((b:GetLeft() or 0) / 8 + 0.5)
    if al ~= bl then return al < bl end
    return (a:GetTop() or 0) > (b:GetTop() or 0)
  end)
  return list
end
function Nav.Tabs(root)
  local list = SystemTabs(root)
  if #list > 1 then return list end
  local name = root and root.GetName and root:GetName()
  list = {}
  if not name then return list end
  -- Side tabs first where a window has them (top to bottom).
  local side = SIDE_TABS[name]
  if side then
    for i = 1, 12 do
      local t = _G[side:format(i)]
      if type(t) ~= "table" or not t.IsVisible then break end
      if t:IsVisible() then list[#list + 1] = t end
    end
    if #list > 1 then
      table.sort(list, function(a, b) return (a:GetTop() or 0) > (b:GetTop() or 0) end)
      return list
    end
    list = {}
  end
  for _, fmt in ipairs({ "%sTab%d", "%sTabButton%d" }) do
    for i = 1, 12 do
      local t = _G[fmt:format(name, i)]
      if type(t) ~= "table" or not t.GetObjectType then break end
      if t:GetObjectType() == "Button" and t:IsVisible() then list[#list + 1] = t end
    end
    if #list > 0 then break end
  end
  table.sort(list, function(a, b) return (a:GetLeft() or 0) < (b:GetLeft() or 0) end)
  return list
end

-- LB/RB in a window: the tab to click next (the open tab is the window's
-- selectedTab, else the disabled one), skipping tabs that can't be clicked,
-- wrapping around. In a window without tabs: the next open window instead
-- (returns nil), like LT/RT.
function Nav.NextTab(step)
  local t, none = Nav.TabNeighbour(step)
  if none then Nav.CycleRoot(step); return nil end
  return t
end
function Nav.TabNeighbour(step)
  local root = Nav.root
  local tabs = Nav.Tabs(root)
  local cur
  if root and root.currentTab then
    for i, t in ipairs(tabs) do if t == root.currentTab then cur = i end end
  end
  if not cur and root and root.selectedTab then
    local want = (root:GetName() or "") .. "Tab" .. root.selectedTab
    for i, t in ipairs(tabs) do if t:GetName() == want then cur = i end end
  end
  if not cur then   -- side tabs are check buttons: the open one is checked
    for i, t in ipairs(tabs) do if t.GetChecked and t:GetChecked() then cur = i; break end end
  end
  if not cur then
    for i, t in ipairs(tabs) do if not Enabled(t) then cur = i; break end end
  end
  if #tabs < 2 or not cur then return nil, true end
  local i = cur
  for _ = 1, #tabs do
    i = (i + step - 1) % #tabs + 1
    if i == cur then return nil end
    if Enabled(tabs[i]) then return tabs[i] end
  end
end

-- Quest log, X: track / untrack the quest on the selected row (or, off the
-- list, the quest shown on the right). Same as the log's Track button.
function Nav.TrackQuest(n)
  local idx
  local nm = n and n.GetName and n:GetName() or ""
  if n and n.GetID and (nm:find("^QuestLogScrollFrameButton%d") or nm:find("^QuestLogTitle%d")) then
    idx = n:GetID()
  end
  if not idx or idx < 1 then idx = GetQuestLogSelection() end
  if not idx or idx < 1 then return end
  local title, _, _, _, isHeader = GetQuestLogTitle(idx)
  if not title or isHeader then return end
  if SelectQuestLogEntry then SelectQuestLogEntry(idx) end
  if IsQuestWatched(idx) then
    RemoveQuestWatch(idx)
  else
    local max = MAX_WATCHABLE_QUESTS or 25
    if GetNumQuestWatches() >= max then
      if UIErrorsFrame and QUEST_WATCH_TOO_MANY then
        UIErrorsFrame:AddMessage(QUEST_WATCH_TOO_MANY:format(max), 1, 0.1, 0.1, 1)
      end
      return
    end
    AddQuestWatch(idx)
  end
  if WatchFrame_Update then WatchFrame_Update() end
  if QuestLog_Update then QuestLog_Update() end
end

-- What B should press. Closes our own windows / dropdowns directly.
function Nav.CloseButtonOf(root)
  if root and root == _G.CustomHubWindow and root.journey and root.close and root.close:IsVisible() then
    return root.close
  end
  if root and root == NPEDialog then
    local _, close = WP.TutorialPopupButtons(root)
    return close, true
  end
  local name = root and root:GetName()
  -- World map: B backs out a level (zone > continent > world), then closes.
  if root and root == WorldMapFrame then
    local z = WorldMapZoomOutButton
    if z and z:IsVisible() and Enabled(z) and (GetCurrentMapContinent() or 0) > 0 then return z end
  end
  if name then
    -- DialogUI quest window: B = Goodbye / Decline / Cancel, whichever shows.
    if name == "DQuestFrame" then
      for _, n in ipairs({ "DQuestFrameGoodbyeButton", "DQuestFrameGreetingGoodbyeButton",
                           "DQuestFrameDeclineButton", "DQuestFrameCancelButton" }) do
        local b = _G[n]
        if b and b:IsVisible() then return b end
      end
    end
    -- Immersion: B = its close button (in the talk box).
    if name == "ImmersionFrame" then
      local mf = root.TalkBox and root.TalkBox.MainFrame
      local cb = mf and rawget(mf, "CloseButton")
      if cb and cb:IsVisible() then return cb end
    end
    -- Dungeon ready: B = Leave Queue. Loot roll: B = Pass.
    local special = (name == "LFDDungeonReadyDialog" and FindButton(root, "LeaveButton", LEAVE_QUEUE))
                 or (name:find("^GroupLootFrame%d") and _G[name .. "PassButton"])
    if special and special:IsVisible() then return special end
    if name:find("^StaticPopup%d") then
      -- (its Button2 releases too when there is no soulstone): B does nothing.
      if HOLD_POPUPS[root.which or ""] then return nil, true end
      local b2 = _G[name .. "Button2"]
      if b2 and b2:IsVisible() then return b2 end
      local b1 = _G[name .. "Button1"]
      if b1 and b1:IsVisible() then return b1 end
    end
    -- Named <window>CloseButton, else the window's .CloseButton field (New
    -- Era and modern templates leave it unnamed), else a child named *CloseButton.
    local close = _G[name .. "CloseButton"]
    if not (close and close:IsVisible()) then
      local cb = rawget(root, "CloseButton")
      if type(cb) == "table" and cb.IsVisible and cb:IsVisible() then close = cb end
    end
    if not (close and close:IsVisible()) then
      close = nil
      for _, c in ipairs({ root:GetChildren() }) do
        local n = c:GetName()
        if n and n:find("CloseButton$") and c:IsVisible() then close = c; break end
      end
    end
    if not close then close = WP.FindCloseButton(root) end   -- the window's X
    if close then return close end
    -- Esc menu: B = Return to Game. Options windows: B = Cancel.
    local cancel = (name == "GameMenuFrame" and _G.GameMenuButtonContinue)
                or _G[name .. "Cancel"] or _G[name .. "CancelButton"]
    if not (cancel and cancel:IsVisible()) then
      cancel = nil
      for _, c in ipairs({ root:GetChildren() }) do
        local n = c:GetName()
        if n and (n:find("Cancel$") or n:find("CancelButton$")) and c:IsVisible()
           and c:GetObjectType() == "Button" then cancel = c; break end
      end
    end
    if cancel then return cancel end
  end
  return nil
end

function WP.OverlayHeld(o) return o ~= nil and o.holdUntil ~= nil and GetTime() < o.holdUntil end
function Nav.BackTarget()
  -- Keyboard: B deletes a letter (on an empty line it closes).
  if WP.Keyboard and WP.Keyboard:IsShown() then return WP.Keyboard.deleteKey end
  -- first, the next B closes; the hint bar says "B Put back" meanwhile (probe 11:
  -- with an item on the cursor B did not close the bags). ClearCursor returns a
  -- bag item to its slot.
  if GetCursorInfo and GetCursorInfo() then
    ClearCursor()
    if WowPadDB.debug then WP.Print("B: put back what was on the cursor") end
    return nil
  end
  -- shown but cannot be seen (hidden parent, alpha 0, off screen: CollectRoots
  -- skips it, so it is not the focused window) is tidied away in passing and the
  -- same press goes on to the window the player sees. Before, hiding it was the
  -- whole press: a B that seemed to do nothing.
  local tidied = false
  for _, o in ipairs(WP.overlays) do
    if o:IsShown() and WP.OverlayHeld(o) and o:IsVisible() then return nil end
    if o:IsShown() then
      if o:IsVisible() and not WP.Cloaked(o) then o:Hide(); return nil end
      o:Hide(); tidied = true
    end
  end
  if DropDownList1 and DropDownList1:IsShown() then
    local seen = DropDownList1:IsVisible() and not WP.Cloaked(DropDownList1)
    CloseDropDownMenus()
    if seen then return nil end
    tidied = true
  end
  if tidied and WowPadDB.debug then WP.Print("B: closed an unseen menu on the way") end
  local root = Nav.root
  local name = root and root:GetName()
  local target, stop = Nav.CloseButtonOf(root)
  if target then return target end
  if stop then return nil end
  if name and name:find("^ContainerFrame") then CloseAllBags() end
  -- UISpecialFrames): B closes it the same way. Out of combat, insecure frames only.
  if root and not InCombatLockdown() and not (root.IsProtected and root:IsProtected()) then
    for _, n in ipairs(UISpecialFrames) do
      if WP.AsFrame(_G[n]) == root then root:Hide(); return nil end
    end
  end
  return nil
end

---------------------------------------------------------------------------
-- Buttons the header binds in menu context
---------------------------------------------------------------------------
local IB = WP.InsecureButton
IB("WowPadNavUp",    function() Nav.Move(0, 1) end)
IB("WowPadNavDown",  function() Nav.Move(0, -1) end)
IB("WowPadNavLeft",  function() Nav.Move(-1, 0) end)
IB("WowPadNavRight", function() Nav.Move(1, 0) end)
do
  local cmp = CreateFrame("Button", "WowPadNavCompare", UIParent)
  cmp:RegisterForClicks("AnyDown", "AnyUp")   -- key down = start, key up = stop
  -- Y: tap = preview (dressing room), hold = compare (starts after a moment).
  local HOLD = 0.25
  local heldFor
  cmp:SetScript("OnUpdate", function(self, e)
    if not heldFor then return end
    heldFor = heldFor + e
    if heldFor >= HOLD and not Nav.comparing then
      Nav.comparing = true
      if Nav.cur then CallScript(Nav.cur, "OnEnter") end -- rebuild tooltip, then compare
      ShowCompare()
    end
  end)
  cmp:SetScript("OnClick", function(_, _, down)
    if WP.Keyboard and WP.Keyboard:IsShown() then   -- keyboard: Y = space
      if down ~= false and Active() and not WakeSkip("Y") then WP.Keyboard.Space() end
      return
    end
    if down ~= false then
      if WakeSkip("Y") then heldFor = nil; return end
      heldFor = nil
      if Active() and WP.Picker and WP.Picker.YDown and WP.Picker.YDown() then return end
      heldFor = 0
    else
      if heldFor == nil then return end
      local wasCompare = Nav.comparing
      heldFor = nil
      Nav.comparing = false
      HideCompare()
      if not wasCompare and Active() then Nav.Preview() end
    end
  end)
end
IB("WowPadNavDestroy", function()
  if WowPadDB.debug then WP.Print("L3 in menu: item actions") end
  if not Active() then return end
  if WakeSkip("L3") then return end
  -- Destroy / Disenchant, both off in this copy: review S7) keeps L3 where it has something in it
  if WP.ItemMenuHasActions and WP.ItemMenuHasActions() then
    if WP.OpenItemActions then WP.OpenItemActions() end
  elseif WP.Picker and WP.Picker.FromBag then
    WP.Picker.FromBag()
  end
end)
-- LB/RB: pages of the main menu / setup window (channel on the keyboard),
-- else the window's tabs, else switch windows.
local function Paged() return (WP.Radial and WP.Radial:IsShown() and WP.Radial)
                           or (WP.FirstTime and WP.FirstTime:IsShown() and WP.FirstTime)
                           or (WP.Keyboard and WP.Keyboard:IsShown() and WP.Keyboard) end

table.insert(WP.setupHooks, function()
  -- A / X: secure click on the selected node (left / right button).
  local function Clicker(name, holdable)
    local b = CreateFrame("Button", name, UIParent, "SecureActionButtonTemplate")
    if holdable then b:RegisterForClicks("AnyDown", "AnyUp") else b:RegisterForClicks("AnyDown") end
    b:SetAttribute("type", "click")
    b:SetScript("PreClick", function(self, button, down)
      -- edge drops whatever hold is armed (2q returned here in combat, so A's key-up in a fight left its hold armed)
      local wasA, wasX = Nav.hold, Nav.xhold
      Nav.KeyEdge(button == "RightButton" and "X" or "A", down ~= false)
      if InCombatLockdown() then return end
      self:SetAttribute("clickbutton", nil)
      if self:GetAttribute("type") ~= "click" then self:SetAttribute("type", "click") end
      if down == false and button == "RightButton" then
        -- (the sale happens WHILE X is held, at the DLL's hold fire: WowPadNavHoldFire); a release pays nothing.
        local xh = wasX
        if xh and WowPadDB.debug then WP.Print(("X let go after %.2f s: nothing (a hold sells while held)"):format(GetTime() - xh.t)) end
        return
      end
      if down == false then
        local h = wasA
        if h and WowPadDB.debug then WP.Print(("A let go after %.2f s: nothing (a hold acts while held)"):format(GetTime() - h.t)) end
        return
      end
      if Active() then Nav.Refresh() end   -- see a window that opened since the last 0.1 s tick
      if WakeSkip(button == "RightButton" and "X" or "A") then return end
      if button == "RightButton" and Nav.root and Nav.root == NPEDialog then return end
      local n = Nav.cur
      -- never last HOLD_S, and a child who saw the popup and holds A at once is not
      -- ignored (probe 11 F4: one 0.8 s hold did nothing).
      if n and Nav.NeedsHold(n) then
        if button == "LeftButton" then Nav.StartHold(n) end
        return
      end
      -- window's default button (a purchase question, a quest accept). The main menu wheel is exempt for A: every wedge only opens or
      -- closes a window or switches one of WowPad's own display toggles (Radial.lua PAGES: no buy, sell, accept, send, spend, delete or
      -- bind), so an A 0.15 s after Start's release opens the wedge instead of being eaten. X on the wheel and every other window keep the guard.
      local wheelA = button == "LeftButton" and WP.Radial ~= nil and Nav.root == WP.Radial and WP.Radial:IsShown()
      if Nav.Fresh() and not wheelA then
        if WowPadDB.debug then WP.Print("A / X ignored: a window just opened") end
        return
      end
      -- down, see Nav.LeftClickBagSlot); X = right click as the secure "/use bag slot"
      -- (UseContainerItem: use, equip, sell at a vendor, store at the bank), so
      -- neither depends on the bag button's own click handler.
      local bag, slot = Nav.BagSlot(n)
      if bag then
        if button == "LeftButton" then
          if Nav.LeftClickBagSlot(bag, slot) then Nav.UpdateHints(); return end
        elseif bag >= 0 and Nav.TradeWindow() then
          if GetContainerItemLink(bag, slot) then Nav.StartXHold(n, bag, slot) end
          return
        elseif bag >= 0 then
          self:SetAttribute("type", "macro")
          self:SetAttribute("macrotext", ("/use %d %d"):format(bag, slot))
          return
        end
      end
      -- then bought it with no question); buying back (A or X) asks too; and with an item on the cursor
      -- A on the vendor's items does nothing (dropping it there would sell it: selling = hold X in the bags).
      local mk = Nav.MerchantKind(n)
      if mk and CursorHasItem and CursorHasItem() then
        if WowPadDB.debug then WP.Print("A / X on the vendor with an item on the cursor: nothing (hold X in the bags to sell)") end
        return
      end
      if mk == "buy" then Nav.ConfirmBuy(n); return end
      if mk == "buyback" then Nav.ConfirmBuyback(n); return end
      -- World map: A/X act on the map itself at the cursor (left = zoom in,
      -- right = zoom out), unless the D-pad put the cursor on a pin/button.
      -- Done here directly (the map isn't protected), not via a click.
      if Nav.root == WorldMapFrame and not (Nav.byDpad and n and n ~= WorldMapButton) then
        Nav.MapClick(button)
        self:SetAttribute("clickbutton", nil)
        return
      end
      -- Quest log: X tracks / untracks the quest (selecting its row first).
      if button == "RightButton" and QuestLogFrame and Nav.root == QuestLogFrame then
        Nav.TrackQuest(n)
        self:SetAttribute("clickbutton", nil)
        return
      end
      -- Text field: the on-screen keyboard types into it (option off: focus it).
      if n and n:GetObjectType() == "EditBox" then
        if not (WP.OpenKeyboardFor and WP.OpenKeyboardFor(n)) then n:SetFocus() end
        n = nil
      end
      self:SetAttribute("clickbutton", n)
    end)
    return b
  end
  Clicker("WowPadNavA", true)
  Clicker("WowPadNavX", true)

  -- "click" with no clickbutton. PreClick arms it for this one click (the hold that pays, checked again now); PostClick
  -- makes it inert again. In combat PreClick changes nothing (attributes cannot change), so it stays inert there.
  local fire = CreateFrame("Button", "WowPadNavHoldFire", UIParent, "SecureActionButtonTemplate")
  fire:RegisterForClicks("AnyDown")
  fire:SetAttribute("type", "click")
  fire:SetScript("PreClick", function(self)
    if InCombatLockdown() then return end
    self:SetAttribute("type", "click")
    self:SetAttribute("clickbutton", nil)
    self:SetAttribute("macrotext", nil)
    -- no Nav.Refresh here (A's and X's key downs refresh): a refresh could move the selection back onto the armed button
    -- (its default) after the player moved away; a window or popup that opened during the hold changes the payload's
    -- window instances (Nav.Payload, XHoldReady) and pays nothing anyway
    local what, a, loud = Nav.HoldFire()
    if what == "macro" then
      self:SetAttribute("type", "macro")
      self:SetAttribute("macrotext", a)
    elseif what == "click" then
      self:SetAttribute("clickbutton", a)
    elseif loud then
      WP.Print("Nothing done: " .. tostring(a) .. ".")
    elseif WowPadDB.debug then
      WP.Print("Hold fire: nothing (" .. tostring(a) .. ")")
    end
  end)
  fire:SetScript("PostClick", function(self)
    if InCombatLockdown() then return end
    self:SetAttribute("type", "click")
    self:SetAttribute("clickbutton", nil)
    self:SetAttribute("macrotext", nil)
  end)

  -- LB / RB: secure click on the next tab (tab buttons open Blizzard panels,
  -- so they're clicked the way the mouse would).
  local function Pager(name, step)
    local b = CreateFrame("Button", name, UIParent, "SecureActionButtonTemplate")
    b:RegisterForClicks("AnyDown")
    b:SetAttribute("type", "click")
    b:SetScript("PreClick", function(self)
      if WakeSkip("LB / RB") then
        if not InCombatLockdown() then self:SetAttribute("clickbutton", nil) end
        return
      end
      local p = Paged()
      if p then p.Page(step) end
      if InCombatLockdown() then return end
      self:SetAttribute("clickbutton", (not p) and Nav.NextTab(step) or nil)
    end)
    b:SetScript("PostClick", function(self)
      if InCombatLockdown() or not self:GetAttribute("clickbutton") then return end
      self:SetAttribute("clickbutton", nil)
      Nav.Select(nil)   -- new tab: start on its default button
      Nav.Refresh()
    end)
  end
  Pager("WowPadNavPrev", -1)
  Pager("WowPadNavNext", 1)

  -- LT / RT with a window open: swap window (LT = previous, RT = next), on
  -- the press. (The header doesn't switch sets while a window is open.)
  if Nav.trigHooked then return end
  Nav.trigHooked = true
  local function Press(step)
    -- an ON for a trigger the header already has on is that repeat (PreClick runs before the header changes): no swap
    local attr = step < 0 and "lt" or "rt"
    if WP.header and WP.header:GetAttribute(attr) == 1 then return end
    if WP.ctx ~= "menu" or WP.set ~= 0 or InCombatLockdown() or WakeSkip("LT / RT") then return end
    local section = Nav.SpellSection(Nav.root, step)
    if not section then Nav.CycleRoot(step); return end
    local book = Nav.root
    section:Click()
    Nav.Refresh()
    if Nav.root == book then
      local spell = FirstBookSpell(book, Nav.nodeSet)
      Nav.Select(spell or section)
      Nav.UpdateHints()
    end
  end
  WowPadTrigLOn:HookScript("PreClick", function() Press(-1) end)
  WowPadTrigROn:HookScript("PreClick", function() Press(1) end)

  -- B: secure click on the window's close / cancel button.
  local back = CreateFrame("Button", "WowPadNavB", UIParent, "SecureActionButtonTemplate")
  back:RegisterForClicks("AnyDown")
  back:SetAttribute("type", "click")
  -- B is never delayed (no 0.4 s wait: closing is always safe).
  back:SetScript("PreClick", function(self)
    if InCombatLockdown() then return end
    -- (a popup or window that opened since the last 0.1 s tick), not on the one
    -- the loop saw before.
    if Active() then Nav.Refresh() end
    if WakeSkip("B") then self:SetAttribute("clickbutton", nil); return end
    local t = Nav.BackTarget()
    self:SetAttribute("clickbutton", t)
    if WowPadDB.debug then
      WP.Print(("B: window %s -> %s"):format(tostring(Nav.root and Nav.root:GetName()),
        tostring(t and (t:GetName() or (t.GetText and t:GetText()) or "unnamed button"))))
    end
  end)
end)

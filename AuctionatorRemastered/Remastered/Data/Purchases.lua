-- Observe buyout requests and the server's accepted-bid message.
-- No extra auction queries, purchases, bids, or mail actions are issued.
local function ledger()
    if type(AUCTIONATOR_PURCHASES) ~= "table" then AUCTIONATOR_PURCHASES = {} end
    local key = GetRealmName().."_"..UnitFactionGroup("player")
    if not AUCTIONATOR_PURCHASES[key] then AUCTIONATOR_PURCHASES[key] = {since = time(), records = {}} end
    return AUCTIONATOR_PURCHASES[key]
end
local pending = {}
local visitID,visitActive,visitItems = 0,false,{}
local updateVisitUI = function() end
local function startVisit()
    if visitActive then return end
    visitID=visitID+1;visitActive=true;visitItems={}
end
function Atr_GetVisitPurchases(itemName)
    local record=visitItems[itemName]
    return record and record.quantity or 0,record and record.spent or 0
end
local function expire()
    while pending[1] and pending[1].expires < time() do table.remove(pending, 1) end
end
hooksecurefunc("PlaceAuctionBid", function(kind, index, amount)
    expire()
    if not visitActive and AuctionFrame and AuctionFrame:IsShown() then startVisit() end
    local candidate = {expires = time() + 30,visit=visitActive and visitID or nil}
    -- Track non-buyout bid requests too, to consume their acknowledgements
    -- without accidentally attributing them to a later buyout.
    if kind == "list" then
        local name, _, count, _, _, _, _, _, buyout, _, _, seller = GetAuctionItemInfo(kind, index)
        if name and count and count > 0 and buyout and buyout > 0 and amount == buyout then
            local ok,link
            if GetAuctionItemLink then ok,link=pcall(GetAuctionItemLink,kind,index) end
            if not ok then link=nil end
            local identity=AuctionatorRemastered.Models.ItemIdentity
            candidate.record = {
                name = name, link=link, itemKey=identity and identity.Parse(link), when = time(), stackSize = count, stackPrice = buyout,
                stacks = 1, character = UnitName("player"), seller = seller,
            }
        end
    end
    pending[#pending + 1] = candidate
end)
local function charKey() return GetRealmName().."/"..UnitName("player") end
local function pendingBoughtStore()
    if type(AUCTIONATOR_BROWSER_SETTINGS) ~= "table" then AUCTIONATOR_BROWSER_SETTINGS = {} end
    if type(AUCTIONATOR_BROWSER_SETTINGS.shoppingBought) ~= "table" then
        AUCTIONATOR_BROWSER_SETTINGS.shoppingBought = {}
    end
    local key = charKey()
    if type(AUCTIONATOR_BROWSER_SETTINGS.shoppingBought[key]) ~= "table" then
        AUCTIONATOR_BROWSER_SETTINGS.shoppingBought[key] = {}
    end
    return AUCTIONATOR_BROWSER_SETTINGS.shoppingBought[key]
end
function Atr_GetPendingBought(itemName)
    if type(itemName) ~= "string" then return 0 end
    local value = tonumber(pendingBoughtStore()[itemName])
    return value and value > 0 and value or 0
end
function Atr_GetAllPendingBought()
    local copy = {}
    for name, value in pairs(pendingBoughtStore()) do
        if type(value) == "number" and value > 0 then copy[name] = value end
    end
    return copy
end
local function snapshotBags()
    local counts = {}
    for bag = 0, (NUM_BAG_SLOTS or 4) do
        for slot = 1, (GetContainerNumSlots(bag) or 0) do
            local link = GetContainerItemLink(bag, slot)
            if link then
                local name = GetItemInfo(link) or link:match("|h%[(.-)%]|h")
                local _, count = GetContainerItemInfo(bag, slot)
                if name and type(count) == "number" and count > 0 then
                    counts[name] = (counts[name] or 0) + count
                end
            end
        end
    end
    return counts
end
local function notifyShoppingBuy()
    if AuctionatorRemastered.ShoppingBuy and AuctionatorRemastered.ShoppingBuy.Refresh then
        AuctionatorRemastered.ShoppingBuy.Refresh()
    end
end
local mailOpen, mailBagSnapshot = false, nil
local function reconcileInbox()
    if not mailOpen or not GetInboxNumItems or not GetInboxItem then return end
    local numItems, totalItems = GetInboxNumItems()
    if not numItems or not totalItems or numItems ~= totalItems then return end
    local inboxCounts = {}
    local maxAttach = ATTACHMENTS_MAX_RECEIVE or 12
    for i = 1, numItems do
        for attach = 1, maxAttach do
            local name, _, count = GetInboxItem(i, attach)
            if name and type(count) == "number" and count > 0 then
                inboxCounts[name] = (inboxCounts[name] or 0) + count
            end
        end
    end
    local store = pendingBoughtStore()
    local changed = false
    for name, value in pairs(store) do
        local inMail = inboxCounts[name] or 0
        if type(value) ~= "number" or value <= 0 then
            store[name] = nil
        elseif value > inMail then
            store[name] = inMail > 0 and inMail or nil
            changed = true
        end
    end
    if changed then notifyShoppingBuy() end
end
local function reconcileMailBags()
    if not mailOpen then return end
    local nowBags = snapshotBags()
    if mailBagSnapshot then
        local store = pendingBoughtStore()
        local changed = false
        for name, value in pairs(store) do
            if type(value) == "number" and value > 0 then
                local delta = (nowBags[name] or 0) - (mailBagSnapshot[name] or 0)
                if delta > 0 then
                    local nextVal = value - delta
                    store[name] = nextVal > 0 and nextVal or nil
                    changed = true
                end
            end
        end
        if changed then notifyShoppingBuy() end
    end
    mailBagSnapshot = nowBags
end

local events = CreateFrame("Frame")
events:RegisterEvent("CHAT_MSG_SYSTEM")
events:RegisterEvent("UI_ERROR_MESSAGE")
events:RegisterEvent("ADDON_ACTION_BLOCKED")
events:RegisterEvent("ADDON_ACTION_FORBIDDEN")
events:RegisterEvent("AUCTION_HOUSE_SHOW")
events:RegisterEvent("AUCTION_HOUSE_CLOSED")
events:RegisterEvent("MAIL_SHOW")
events:RegisterEvent("MAIL_CLOSED")
events:RegisterEvent("MAIL_INBOX_UPDATE")
events:RegisterEvent("BAG_UPDATE")
events:SetScript("OnEvent", function(self, event, message, action)
    expire()
    if event=="MAIL_SHOW" then mailOpen=true;mailBagSnapshot=snapshotBags();reconcileInbox();return end
    if event=="MAIL_CLOSED" then mailOpen=false;mailBagSnapshot=nil;return end
    if event=="MAIL_INBOX_UPDATE" then if mailOpen then reconcileInbox() end;return end
    if event=="BAG_UPDATE" then if mailOpen then reconcileMailBags() end;return end
    if event=="ADDON_ACTION_BLOCKED" or event=="ADDON_ACTION_FORBIDDEN" then
        if (type(message)=="string" and message:find("AuctionatorRemastered",1,true)) or
            (type(action)=="string" and action:find("PlaceAuctionBid",1,true)) then pending={} end
        return
    end
    if event=="AUCTION_HOUSE_SHOW" then startVisit();updateVisitUI();return end
    if event=="AUCTION_HOUSE_CLOSED" then visitActive=false;updateVisitUI();return end
    if event == "UI_ERROR_MESSAGE" then
        -- Conservative: do not report uncertain requests as completed buys.
        pending = {}
        return
    end
    if message ~= ERR_AUCTION_BID_PLACED or not ERR_AUCTION_BID_PLACED then return end
    local request = table.remove(pending, 1)
    if not request or not request.record then return end
    local log = ledger()
    log.records[#log.records + 1] = request.record
    local record = request.record
    local boughtQty = record.stackSize * record.stacks
    local store = pendingBoughtStore()
    store[record.name] = (tonumber(store[record.name]) or 0) + boughtQty
    if visitActive and request.visit==visitID then
        local sum=visitItems[record.name] or {quantity=0,spent=0}
        sum.quantity=sum.quantity+boughtQty
        sum.spent=sum.spent+record.stackPrice*record.stacks
        visitItems[record.name]=sum
    end
    while #log.records > 5000 or (#log.records > 0 and log.records[1].when < time() - 180 * 86400) do
        table.remove(log.records, 1)
    end
    local pane = Atr_GetCurrentPane()
    if pane then pane.sortedHist = nil; pane.UINeedsUpdate = true end
    updateVisitUI()
    notifyShoppingBuy()
end)

-- Separate visit-wide counters: the original buy progress still describes only
-- the currently selected purchase batch. Never infer bought units from that UI.
local popupItem,visitCount,visitSpent,headerCount
local function currentItem()
    local pane=Atr_GetCurrentPane()
    return pane and pane.activeScan and pane.activeScan.itemName
end
local function quantityText(name)
    local quantity,spent=Atr_GetVisitPurchases(name)
    local _,_,_,_,_,_,_,stackSize=GetItemInfo(name)
    local text=quantity..(quantity==1 and " item" or " items")
    if type(stackSize)=="number" and stackSize>1 and quantity>=stackSize then
        local stacks=math.floor(quantity/stackSize)
        local remainder=quantity%stackSize
        text=stacks..(stacks==1 and " stack" or " stacks")..
            (remainder>0 and " + "..remainder or "").." ("..quantity.." items)"
    end
    return "|cff66ccffThis visit:|r "..text,spent
end
updateVisitUI=function()
    if visitCount and visitSpent then
        if visitActive and popupItem and Atr_Buy_Confirm_Frame:IsShown() then
            local text,spent=quantityText(popupItem)
            visitCount:SetText(text)
            visitSpent:SetText("Spent on this item: "..(spent==0 and "0c" or gAtrZC.priceToMoneyString(spent)))
            visitCount:Show();visitSpent:Show()
        else visitCount:Hide();visitSpent:Hide() end
    end
    if not headerCount and Atr_Main_Panel and Atr_Recommend_Text then
        headerCount=Atr_Main_Panel:CreateFontString(nil,"OVERLAY","GameFontHighlightSmall")
        headerCount:SetPoint("TOPLEFT",Atr_Recommend_Text,"BOTTOMLEFT",0,-5)
        headerCount:SetWidth(260);headerCount:SetJustifyH("LEFT")
    end
    if headerCount then
        local name=currentItem()
        local pane=Atr_GetCurrentPane()
        local scan=pane and pane.activeScan
        if visitActive and name and scan.whenScanned and scan.whenScanned>0
            and Atr_Main_Panel:IsShown() and Atr_IsTabSelected(3) and not Atr_ShowingSearchSummary() then
            headerCount:SetText((quantityText(name)));headerCount:Show()
        else headerCount:Hide() end
    end
end
Atr_Buy_Confirm_Frame:HookScript("OnShow",function(self)
    if not visitActive and AuctionFrame and AuctionFrame:IsShown() then startVisit() end
    popupItem=currentItem()
    -- Preserve the original content area's size; reserve a new strip underneath
    -- it for the visit total, above the existing bottom-anchored action buttons.
    self:SetHeight(230)
    for _,part in ipairs({Atr_Buy_Part1,Atr_Buy_Part2}) do
        part:ClearAllPoints();part:SetPoint("TOPLEFT",self,"TOPLEFT",0,0)
        part:SetPoint("BOTTOMRIGHT",self,"BOTTOMRIGHT",0,90)
    end
    if not visitCount then
        visitCount=self:CreateFontString(nil,"OVERLAY","GameFontHighlightSmall")
        visitCount:SetPoint("TOPLEFT",self,"TOPLEFT",30,-127);visitCount:SetWidth(330);visitCount:SetJustifyH("LEFT")
        visitSpent=self:CreateFontString(nil,"OVERLAY","GameFontHighlightSmall")
        visitSpent:SetPoint("TOPLEFT",self,"TOPLEFT",30,-145);visitSpent:SetWidth(330);visitSpent:SetJustifyH("LEFT")
    end
    self.atrVisitCount,self.atrVisitSpent=visitCount,visitSpent
    if Atr_StyleBuyConfirmDialog then Atr_StyleBuyConfirmDialog() end
    updateVisitUI()
end)
AuctionatorRemastered.Legacy.Hook("Atr_Buy1_Onclick",function()
    if Atr_Buy_Confirm_Frame:IsShown() then popupItem=currentItem();updateVisitUI() end
end)
AuctionatorRemastered.Legacy.Hook("Atr_UpdateUI",updateVisitUI)

function Atr_BuildPurchaseRows(itemName)
    local rows = {}
    for _, record in ipairs(ledger().records) do
        if record.name == itemName then
            rows[#rows + 1] = {
                when = record.when, itemPrice = record.stackPrice / record.stackSize,
                stackSize = record.stackSize, stacks = record.stacks,
                quantity = record.stackSize * record.stacks,
                total = record.stackPrice * record.stacks,
                character = record.character, seller = record.seller,
                yours = true, type = "hx", ownLedger = true, purchase = true,
                status = "Bought", whenText = date("%Y-%m-%d %H:%M:%S", record.when),
            }
        end
    end
    table.sort(rows, function(a,b) return a.when > b.when end)
    return rows
end

AuctionatorRemastered.Legacy.Hook("Atr_Init", function()
    ledger()
    local fourth, third = Atr_ListTabsTab4, Atr_ListTabsTab3
    if not fourth or not third then return end
    fourth:SetText("My Purchases")
    -- Keep the same TabButtonTemplate styling as the existing tabs.
    -- HandleButton turned this into an ordinary rectangular button.
    local order = {Atr_ListTabsTab3, Atr_ListTabsTab4, Atr_ListTabsTab2, Atr_ListTabsTab1}
    for i, tab in ipairs(order) do
        tab:SetWidth(tab:GetFontString():GetStringWidth() + 28)
        tab:ClearAllPoints()
        if i == 1 then
            tab:SetPoint("BOTTOMRIGHT", Atr_ListTabs, "BOTTOMRIGHT", -8, 0)
        else
            tab:SetPoint("RIGHT", order[i - 1], "LEFT", -3, 0)
        end
    end
end)

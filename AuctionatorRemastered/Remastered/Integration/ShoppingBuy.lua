-- Direct exact-quantity "Buy Need" button and Shopping Planner status display
-- on the Buy tab. Uses BuyOptimizer for lowest-cost exact stack combinations
-- and BuyBatch's multi-step plan execution for safe click-per-buyout purchasing.
local R = AuctionatorRemastered

local statusLabel, buyNeedButton
local currentInfo, currentPlan

local function getActiveBuyScan()
    if not Atr_Main_Panel or not Atr_Main_Panel:IsShown() then return nil end
    if not Atr_IsTabSelected or not Atr_IsTabSelected(3) then return nil end
    if Atr_ShowingSearchSummary and Atr_ShowingSearchSummary() then return nil end
    local pane = Atr_GetCurrentPane and Atr_GetCurrentPane()
    local scan = pane and pane.activeScan
    if not scan or type(scan.itemName) ~= "string" or scan.itemName == "" then return nil end
    if not scan.whenScanned or scan.whenScanned <= 0 then return nil end
    if Atr_Recommend_Text and not Atr_Recommend_Text:IsShown() then return nil end
    return scan
end

local function computePlan(scan, info)
    if not scan or not info or info.need <= 0 then return nil end
    if not scan.itemLink or type(scan.sortedData) ~= "table" or #scan.sortedData == 0 then return nil end
    if not R.Models or not R.Models.BuyOptimizer then return nil end
    return R.Models.BuyOptimizer.Plan(scan.sortedData, info.need)
end

local function showTooltip(self)
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:AddLine("Buy Need", 1, 0.82, 0)
    if not currentInfo then
        GameTooltip:AddLine("Select an item on the Buy tab to purchase the exact Need quantity from your Shopping Planner.", 0.8, 0.8, 0.8, true)
        GameTooltip:Show()
        return
    end
    if currentInfo.listName then
        GameTooltip:AddLine("List: " .. currentInfo.listName, 0.75, 0.75, 0.75)
    end
    GameTooltip:AddLine(string.format("Want: %d  |  Owned: %d  |  Bought: %d", currentInfo.want, currentInfo.owned, currentInfo.bought), 1, 1, 1)
    if currentInfo.need > 0 then
        GameTooltip:AddLine("Need: " .. currentInfo.need, 1, 0.82, 0)
        if currentPlan and currentPlan.ok then
            local summary = R.Models.BuyOptimizer.FormatPlanSummary(currentPlan)
            local aucWord = currentPlan.totalAuctions == 1 and "auction" or "auctions"
            GameTooltip:AddLine("Optimal plan: " .. summary, 1, 1, 1, true)
            GameTooltip:AddLine("Total cost: " .. gAtrZC.priceToMoneyString(currentPlan.totalCost) .. " (" .. currentPlan.totalAuctions .. " " .. aucWord .. ")", 1, 1, 1)
            GameTooltip:AddLine("Click to purchase the exact Need quantity.", 0.4, 1, 0.4)
        elseif currentPlan and currentPlan.reason == "insufficient" then
            GameTooltip:AddLine(string.format("Not enough on AH (%d available, need %d).", currentPlan.available or 0, currentInfo.need), 1, 0.4, 0.4, true)
        elseif currentPlan and currentPlan.reason == "no_exact_combination" then
            GameTooltip:AddLine(string.format("No exact stack combination on AH matches %d items.", currentInfo.need), 1, 0.4, 0.4, true)
        else
            GameTooltip:AddLine("No buyout listings available for this item.", 0.8, 0.8, 0.8, true)
        end
    elseif currentInfo.want > 0 then
        GameTooltip:AddLine("Need: 0 (target met)", 0.4, 1, 0.4)
    else
        GameTooltip:AddLine("Set a Want quantity in the Shopping Planner.", 0.8, 0.8, 0.8, true)
    end
    GameTooltip:Show()
end

local function onBuyNeedClick()
    local scan = getActiveBuyScan()
    if not scan then return end
    local info = Atr_GetShoppingPlannerItemInfo and Atr_GetShoppingPlannerItemInfo(scan.itemName)
    if not info or info.need <= 0 then return end
    local plan = computePlan(scan, info)
    if plan and plan.ok then
        if R.BuyBatch and R.BuyBatch.StartPlan then
            R.BuyBatch.StartPlan(scan, plan)
        end
    elseif plan and Atr_Error_Display then
        if plan.reason == "insufficient" then
            Atr_Error_Display(string.format("Not enough items on the Auction House to buy %d (only %d available).", info.need, plan.available or 0))
        else
            Atr_Error_Display(string.format("No exact stack combination on the Auction House matches %d items.", info.need))
        end
    end
end

local function ensureUI()
    if not Atr_Main_Panel or not Atr_Recommend_Text or not Atr_Buy1_Button then return false end
    if not statusLabel then
        statusLabel = Atr_Main_Panel:CreateFontString("Atr_ShoppingBuyStatus_Text", "OVERLAY", "GameFontHighlightSmall")
        statusLabel:SetPoint("TOPLEFT", Atr_Recommend_Text, "BOTTOMLEFT", 0, -21)
        statusLabel:SetWidth(320)
        statusLabel:SetJustifyH("LEFT")
        statusLabel:Hide()
    end
    if not buyNeedButton then
        buyNeedButton = CreateFrame("Button", "Atr_BuyNeed_Button", Atr_Main_Panel, "UIPanelButtonTemplate")
        buyNeedButton:SetSize(110, 22)
        buyNeedButton:SetPoint("RIGHT", Atr_Buy1_Button, "LEFT", -4, 0)
        buyNeedButton:SetText("Buy Need")
        buyNeedButton:Disable()
        buyNeedButton:Hide()
        buyNeedButton:SetScript("OnClick", onBuyNeedClick)
        buyNeedButton:SetScript("OnEnter", showTooltip)
        buyNeedButton:SetScript("OnLeave", function() GameTooltip:Hide() end)
        if R.UI and R.UI.ElvUI then
            if R.UI.ElvUI.SkinButtons then R.UI.ElvUI.SkinButtons() end
            if R.UI.ElvUI.FixLayout then R.UI.ElvUI.FixLayout() end
        end
    end
    return true
end

local function refresh()
    if not ensureUI() then return end
    local onBuyTab = Atr_Main_Panel:IsShown() and Atr_IsTabSelected and Atr_IsTabSelected(3)
    if not onBuyTab then
        statusLabel:Hide()
        buyNeedButton:Hide()
        currentInfo = nil
        currentPlan = nil
        return
    end
    buyNeedButton:Show()
    local scan = getActiveBuyScan()
    if not scan then
        statusLabel:Hide()
        currentInfo = nil
        currentPlan = nil
        buyNeedButton:SetText("Buy Need")
        buyNeedButton:Disable()
        return
    end
    local info = Atr_GetShoppingPlannerItemInfo and Atr_GetShoppingPlannerItemInfo(scan.itemName)
    currentInfo = info
    if info and (info.onList or info.owned > 0 or info.bought > 0) then
        local boughtText = info.bought > 0 and ("|cff66d9ff" .. info.bought .. "|r") or "|cffaaaaaa0|r"
        local needText
        if info.need > 0 then
            needText = "|cffffd100" .. info.need .. "|r"
        elseif info.want > 0 then
            needText = "|cff66ff660|r"
        else
            needText = "|cffaaaaaa0|r"
        end
        statusLabel:SetText(string.format("|cffccccccOwned:|r |cffffffff%d|r   |cffccccccBought:|r %s   |cffccccccNeed:|r %s", info.owned, boughtText, needText))
        statusLabel:Show()
    else
        statusLabel:Hide()
    end
    currentPlan = computePlan(scan, info)
    if info and info.need > 0 then
        buyNeedButton:SetText("Buy Need (" .. info.need .. ")")
        if currentPlan and currentPlan.ok and (not R.BuyBatch or not R.BuyBatch.Active()) then
            buyNeedButton:Enable()
        else
            buyNeedButton:Disable()
        end
    else
        buyNeedButton:SetText("Buy Need")
        buyNeedButton:Disable()
    end
    if GameTooltip:IsOwned(buyNeedButton) then
        showTooltip(buyNeedButton)
    end
end

R.ShoppingBuy = {
    Refresh = refresh,
}

for _, fn in ipairs({
    "Atr_UpdateUI",
    "Atr_ShowCurrentAuctions",
    "Atr_ShowSearchSummary",
    "Atr_ShowHistory",
    "Atr_AuctionFrameTab_OnClick",
    "Atr_HighlightEntry",
    "Atr_NotifyShoppingListsChanged",
    "AuctionatorSubtractFromScan",
}) do
    if R.Legacy and R.Legacy.Hook then
        R.Legacy.Hook(fn, refresh)
    end
end

local events = CreateFrame("Frame")
for _, event in ipairs({ "BAG_UPDATE", "BANKFRAME_CLOSED", "MAIL_INBOX_UPDATE", "AUCTION_HOUSE_SHOW" }) do
    events:RegisterEvent(event)
end
events:SetScript("OnEvent", function()
    if Atr_Main_Panel and Atr_Main_Panel:IsShown() then
        refresh()
    end
end)

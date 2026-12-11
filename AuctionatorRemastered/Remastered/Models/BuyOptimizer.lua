-- Exact-quantity minimum-cost auction planner.
-- Pure Lua model: selects a multiset of available auctions whose stack sizes
-- sum to the exact target quantity at the lowest possible total copper cost
-- (tie-breaking on fewest auctions/clicks).
local Optimizer = {}
AuctionatorRemastered.Models.BuyOptimizer = Optimizer

local DP_EXACT_LIMIT = 2000

local function gcd(a, b)
    while b ~= 0 do
        a, b = b, a % b
    end
    return a
end

local function solveExactDP(rows, target)
    local byStack = {}
    local stackSizes = {}
    for idx, row in ipairs(rows) do
        local s = row.stackSize
        if s >= 1 and s <= target and row.usableCount > 0 then
            if not byStack[s] then
                byStack[s] = {}
                stackSizes[#stackSizes + 1] = s
            end
            byStack[s][#byStack[s] + 1] = { idx = idx, row = row }
        end
    end
    table.sort(stackSizes)

    local bundles = {}
    for _, s in ipairs(stackSizes) do
        local group = byStack[s]
        table.sort(group, function(a, b)
            return a.row.buyoutPrice < b.row.buyoutPrice
        end)
        local cap = math.floor(target / s)
        local used = 0
        for _, item in ipairs(group) do
            local take = math.min(item.row.usableCount, cap - used)
            if take <= 0 then break end
            used = used + take
            local k = 1
            local rem = take
            while rem > 0 do
                local c = math.min(k, rem)
                bundles[#bundles + 1] = {
                    rowIdx = item.idx,
                    count = c,
                    qty = c * s,
                    cost = c * item.row.buyoutPrice,
                }
                rem = rem - c
                k = k * 2
            end
        end
    end

    local dpCost = { [0] = 0 }
    local dpClicks = { [0] = 0 }
    local dpChain = {}
    local maxReach = 0

    for _, b in ipairs(bundles) do
        local bQty, bCost, bCount, bRowIdx = b.qty, b.cost, b.count, b.rowIdx
        local hi = math.min(target, maxReach + bQty)
        for q = hi, bQty, -1 do
            local prevCost = dpCost[q - bQty]
            if prevCost then
                local newCost = prevCost + bCost
                local newClicks = dpClicks[q - bQty] + bCount
                local curCost = dpCost[q]
                if not curCost or newCost < curCost or (newCost == curCost and newClicks < dpClicks[q]) then
                    dpCost[q] = newCost
                    dpClicks[q] = newClicks
                    dpChain[q] = { prev = dpChain[q - bQty], rowIdx = bRowIdx, count = bCount }
                end
            end
        end
        maxReach = hi
    end

    if not dpCost[target] then return nil end

    local chosen = {}
    local node = dpChain[target]
    while node do
        chosen[node.rowIdx] = (chosen[node.rowIdx] or 0) + node.count
        node = node.prev
    end
    return chosen, dpCost[target], dpClicks[target]
end

function Optimizer.Plan(sortedData, targetQuantity)
    local target = tonumber(targetQuantity)
    if not target or target ~= math.floor(target) or target <= 0 then
        return { ok = false, reason = "invalid", available = 0, target = target or 0 }
    end
    if type(sortedData) ~= "table" or #sortedData == 0 then
        return { ok = false, reason = "insufficient", available = 0, target = target }
    end

    local eligible = {}
    local totalAvailable = 0
    local usableAvailable = 0
    local stackGcd = 0
    local maxStack = 0

    for _, row in ipairs(sortedData) do
        local rowType = row.type == nil or row.type == "n"
        local stackSize = tonumber(row.stackSize)
        local buyoutPrice = tonumber(row.buyoutPrice)
        local count = tonumber(row.count)
        if rowType and not row.yours and not row.altname
            and stackSize and stackSize >= 1 and stackSize == math.floor(stackSize)
            and buyoutPrice and buyoutPrice > 0
            and count and count >= 1 and count == math.floor(count) then
            totalAvailable = totalAvailable + stackSize * count
            if stackSize <= target then
                usableAvailable = usableAvailable + stackSize * count
                stackGcd = stackGcd == 0 and stackSize or gcd(stackGcd, stackSize)
                if stackSize > maxStack then maxStack = stackSize end
                eligible[#eligible + 1] = {
                    stackSize = stackSize,
                    buyoutPrice = buyoutPrice,
                    itemPrice = buyoutPrice / stackSize,
                    count = count,
                    usableCount = count,
                    minpage = row.minpage,
                    seller = (not row.multipleSellers) and row.sellerName or nil,
                }
            end
        end
    end

    if totalAvailable < target then
        return { ok = false, reason = "insufficient", available = totalAvailable, target = target }
    end
    if usableAvailable < target or stackGcd == 0 or (target % stackGcd ~= 0) then
        return { ok = false, reason = "no_exact_combination", available = totalAvailable, target = target }
    end

    local chosen = {}
    local totalCost = 0
    local totalAuctions = 0
    local remaining = target

    -- For very large targets, greedily peel cheapest per-item stacks down to a
    -- safe tail buffer so exact DP stays fast in WoW's frame budget.
    if remaining > DP_EXACT_LIMIT then
        local order = {}
        for idx, row in ipairs(eligible) do order[#order + 1] = idx end
        table.sort(order, function(a, b)
            local ra, rb = eligible[a], eligible[b]
            if ra.itemPrice ~= rb.itemPrice then return ra.itemPrice < rb.itemPrice end
            return ra.stackSize > rb.stackSize
        end)
        local tailLimit = math.max(500, maxStack * 25)
        for _, idx in ipairs(order) do
            local row = eligible[idx]
            if remaining - row.stackSize >= tailLimit then
                local maxTake = math.floor((remaining - tailLimit) / row.stackSize)
                local take = math.min(row.usableCount, maxTake)
                if take > 0 then
                    row.usableCount = row.usableCount - take
                    chosen[idx] = (chosen[idx] or 0) + take
                    remaining = remaining - take * row.stackSize
                    totalCost = totalCost + take * row.buyoutPrice
                    totalAuctions = totalAuctions + take
                end
            end
            if remaining <= tailLimit then break end
        end
    end

    if remaining > 0 then
        local dpChosen, dpCost, dpClicks = solveExactDP(eligible, remaining)
        if not dpChosen then
            return { ok = false, reason = "no_exact_combination", available = totalAvailable, target = target }
        end
        for idx, count in pairs(dpChosen) do
            chosen[idx] = (chosen[idx] or 0) + count
        end
        totalCost = totalCost + dpCost
        totalAuctions = totalAuctions + dpClicks
    end

    local steps = {}
    for idx, count in pairs(chosen) do
        local row = eligible[idx]
        steps[#steps + 1] = {
            stack = row.stackSize,
            price = row.buyoutPrice,
            count = count,
            seller = row.seller,
            minpage = row.minpage,
            itemPrice = row.itemPrice,
        }
    end
    -- Buy cheapest per-item listings first; tie-break by larger stacks.
    table.sort(steps, function(a, b)
        if a.itemPrice ~= b.itemPrice then return a.itemPrice < b.itemPrice end
        if a.stack ~= b.stack then return a.stack > b.stack end
        return a.price < b.price
    end)

    return {
        ok = true,
        target = target,
        totalCost = totalCost,
        totalItems = target,
        totalAuctions = totalAuctions,
        steps = steps,
    }
end

function Optimizer.FormatPlanSummary(plan)
    if not plan or not plan.ok or not plan.steps then return "" end
    local parts = {}
    for _, step in ipairs(plan.steps) do
        parts[#parts + 1] = step.count .. "x" .. step.stack
    end
    return table.concat(parts, " + ")
end

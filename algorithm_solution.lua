--[[
整数表示问题 + 最短算术表达式

运行环境：Lua 5.3 或更高版本（需要 math.type、math.maxinteger、//）

输入格式（控制台先输入常数个数 m，再输入 m 个常数，最后输入目标数 N，读满后自动结束）：
    m
    a1 a2 ... am
    N

含义：
    m         正整数常数的个数
    a1..am    可选用的 m 个正整数常数
    N         目标非负整数

程序输出：
    1. Frobenius 最大不可表示数；若不存在有限答案，输出 -1
    2. 从 0 得到 N 的最少操作数
    3. 一条达到最少操作数的完整表达式

允许的正向操作（每次操作代价均为 1）：
    x + a
    x - a       结果必须非负
    x * a
    x / a       必须整除

所有状态均为非负整数。输入常数与 N 在 Lua 整数范围内；中间状态、
Frobenius 距离等超出 64 位范围时自动使用高精度整数精确计算。
]]

local MAXINT = math.maxinteger

-- ---------------------------------------------------------------------------
-- 高精度非负整数
-- 小值直接用 Lua 整数；大于 MAXINT 时用 base=1e7 的 limb 数组表示。
-- ---------------------------------------------------------------------------

local BASE = 10000000
local MAX_LIMBS = {}

do
    local n = MAXINT
    while n > 0 do
        MAX_LIMBS[#MAX_LIMBS + 1] = n % BASE
        n = n // BASE
    end
end

local function limbsFromInt(n)
    local l = {}
    while n > 0 do
        l[#l + 1] = n % BASE
        n = n // BASE
    end
    return l
end

local function trimLimbs(l)
    local n = #l
    while n > 0 and l[n] == 0 do
        l[n] = nil
        n = n - 1
    end
    return l
end

local function cmpLimbs(a, b)
    local na, nb = #a, #b
    if na ~= nb then
        return na < nb and -1 or 1
    end
    for i = na, 1, -1 do
        local x, y = a[i], b[i]
        if x ~= y then
            return x < y and -1 or 1
        end
    end
    return 0
end

local function addLimbs(a, b)
    local n = #a > #b and #a or #b
    local res = {}
    local carry = 0
    for i = 1, n do
        local s = (a[i] or 0) + (b[i] or 0) + carry
        if s >= BASE then
            res[i] = s - BASE
            carry = 1
        else
            res[i] = s
            carry = 0
        end
    end
    if carry > 0 then
        res[n + 1] = carry
    end
    return res
end

local function subLimbs(a, b)
    local res = {}
    local borrow = 0
    for i = 1, #a do
        local cur = a[i] - (b[i] or 0) - borrow
        if cur < 0 then
            cur = cur + BASE
            borrow = 1
        else
            borrow = 0
        end
        res[i] = cur
    end
    return trimLimbs(res)
end

local function mulLimbs(a, b)
    if #a == 0 or #b == 0 then
        return {}
    end
    local res = {}
    for i = 1, #a do
        local ai = a[i]
        local carry = 0
        for j = 1, #b do
            local idx = i + j - 1
            local cur = (res[idx] or 0) + ai * b[j] + carry
            res[idx] = cur % BASE
            carry = cur // BASE
        end
        local idx = i + #b
        while carry > 0 do
            local cur = (res[idx] or 0) + carry
            res[idx] = cur % BASE
            carry = cur // BASE
            idx = idx + 1
        end
    end
    return trimLimbs(res)
end

local function trySmall(l)
    local n = #l
    if n == 0 then
        return 0
    end
    if n > #MAX_LIMBS then
        return nil
    end
    if cmpLimbs(l, MAX_LIMBS) > 0 then
        return nil
    end
    local x = 0
    for i = n, 1, -1 do
        x = x * BASE + l[i]
    end
    return x
end

local function makeValue(l)
    trimLimbs(l)
    local small = trySmall(l)
    if small then
        return small
    end
    local key = "B" .. table.concat(l, ",")
    return { limbs = l, key = key }
end

local function valueKey(v)
    if type(v) == "number" then
        return v
    end
    return v.key
end

local function cmpValue(x, y)
    if type(x) == "number" then
        if type(y) == "number" then
            if x == y then
                return 0
            end
            return x < y and -1 or 1
        end
        return -1
    end
    if type(y) == "number" then
        return 1
    end
    return cmpLimbs(x.limbs, y.limbs)
end

local function valueToString(v)
    if type(v) == "number" then
        return tostring(v)
    end
    if v.str ~= nil then
        return v.str
    end
    local l = v.limbs
    local chunks = { tostring(l[#l]) }
    for i = #l - 1, 1, -1 do
        chunks[#chunks + 1] = string.format("%07d", l[i])
    end
    v.str = table.concat(chunks)
    return v.str
end

local function addValueConst(v, a, aLimbs)
    if type(v) == "number" then
        if v <= MAXINT - a then
            return v + a
        end
        return makeValue(addLimbs(limbsFromInt(v), aLimbs))
    end
    return makeValue(addLimbs(v.limbs, aLimbs))
end

local function subValueConst(v, a, aLimbs)
    if type(v) == "number" then
        return v - a
    end
    return makeValue(subLimbs(v.limbs, aLimbs))
end

local function mulValueConst(v, a, aLimbs)
    if a == 1 then
        return v
    end
    if type(v) == "number" then
        if v <= MAXINT // a then
            return v * a
        end
        return makeValue(mulLimbs(limbsFromInt(v), aLimbs))
    end
    return makeValue(mulLimbs(v.limbs, aLimbs))
end

local function curLimbs(rem, d)
    local l = { d }
    local r = rem
    while r > 0 do
        l[#l + 1] = r % BASE
        r = r // BASE
    end
    return trimLimbs(l)
end

local function divmodBigConst(l, a, aLimbs)
    if a == 1 then
        return l, 0
    end
    local q = {}
    local rem = 0
    for i = #l, 1, -1 do
        local d = l[i]
        local qd
        if rem == 0 then
            qd = d // a
        else
            qd = math.floor(((rem + 0.0) * BASE + d) / a)
        end
        if qd < 0 then
            qd = 0
        elseif qd >= BASE then
            qd = BASE - 1
        end
        local prod = mulLimbs(aLimbs, { qd })
        local cur = curLimbs(rem, d)
        while cmpLimbs(prod, cur) > 0 do
            qd = qd - 1
            prod = mulLimbs(aLimbs, { qd })
        end
        while true do
            local nextProd = addLimbs(prod, aLimbs)
            if cmpLimbs(nextProd, cur) <= 0 then
                qd = qd + 1
                prod = nextProd
            else
                break
            end
        end
        q[i] = qd
        rem = trySmall(subLimbs(cur, prod))
    end
    return trimLimbs(q), rem
end

local function divValueConst(v, a, aLimbs)
    if type(v) == "number" then
        if v % a == 0 then
            return v // a
        end
        return nil
    end
    local ql, rem = divmodBigConst(v.limbs, a, aLimbs)
    if rem == 0 then
        return makeValue(ql)
    end
    return nil
end

local function constLimbsList(A)
    local L = {}
    for i = 1, #A do
        L[i] = limbsFromInt(A[i])
    end
    return L
end

-- ---------------------------------------------------------------------------
-- 通用工具
-- ---------------------------------------------------------------------------

local function gcd(a, b)
    while b ~= 0 do
        a, b = b, a % b
    end
    return a
end

local function gcdAll(A)
    local g = A[1]
    for i = 2, #A do
        g = gcd(g, A[i])
    end
    return g
end

local function heapPush(heap, item, less)
    local i = #heap + 1
    while i > 1 do
        local p = i // 2
        if not less(item, heap[p]) then
            break
        end
        heap[i] = heap[p]
        i = p
    end
    heap[i] = item
end

local function heapPop(heap, less)
    local n = #heap
    if n == 0 then
        return nil
    end

    local root = heap[1]
    local last = heap[n]
    heap[n] = nil
    n = n - 1

    if n > 0 then
        local i = 1
        while true do
            local left = i * 2
            if left > n then
                break
            end

            local child = left
            local right = left + 1
            if right <= n and less(heap[right], heap[left]) then
                child = right
            end

            if not less(heap[child], last) then
                break
            end

            heap[i] = heap[child]
            i = child
        end
        heap[i] = last
    end

    return root
end

-- ---------------------------------------------------------------------------
-- Part I：Frobenius 最大不可表示数
-- 余数图 + Dijkstra；采用重复入堆和过期项跳过。
-- ---------------------------------------------------------------------------

local function frobenius(A)
    local m = A[1] -- A 已升序排序

    if m == 1 or gcdAll(A) ~= 1 then
        return -1
    end

    local ALimbs = constLimbsList(A)
    local dist = {}
    local heap = {}

    local function less(x, y)
        local c = cmpValue(x.d, y.d)
        if c ~= 0 then
            return c < 0
        end
        return x.r < y.r
    end

    dist[0] = 0
    heapPush(heap, { r = 0, d = 0 }, less)

    while #heap > 0 do
        local item = heapPop(heap, less)
        local r, d = item.r, item.d

        -- 跳过重复入堆产生的过期记录。
        if dist[r] == d then
            for i = 1, #A do
                local a = A[i]
                local am = a % m
                if am ~= 0 then
                    local nr
                    if r >= m - am then
                        nr = r - (m - am)
                    else
                        nr = r + am
                    end

                    local nd = addValueConst(d, a, ALimbs[i])
                    local old = dist[nr]
                    if old == nil or cmpValue(nd, old) < 0 then
                        dist[nr] = nd
                        heapPush(heap, { r = nr, d = nd }, less)
                    end
                end
            end
        end
    end

    local answer = nil
    for r = 1, m - 1 do
        local d = dist[r]
        if d == nil then
            error("Frobenius 计算失败：余数图不可达")
        end
        local candidate = subValueConst(d, m, ALimbs[1])
        if answer == nil or cmpValue(candidate, answer) > 0 then
            answer = candidate
        end
    end

    return answer
end

-- ---------------------------------------------------------------------------
-- Part II：最短算术表达式
-- 反向建图 + A*。
-- ---------------------------------------------------------------------------

-- h1(x)：从 0 到 x 至少需要多少步。
-- 每一步产生的最大值至多按 Amax 倍增长，因此 x <= Amax^k。
local function makeGrowthHeuristic(Amax)
    if Amax == 1 then
        return function(x)
            return x
        end
    end

    return function(x)
        if x == 0 then
            return 0
        end
        if x == 1 then
            return 1
        end

        local k = 0
        local p = 1
        while p < x do
            k = k + 1
            if p > MAXINT // Amax then
                -- p*Amax 已超过 MAXINT，而 x 不会超过 MAXINT。
                return k
            end
            p = p * Amax
        end
        if k < 1 then
            return 1
        end
        return k
    end
end

-- 构造从 0 出发两步内可达的正整数集合。
-- q<=80 时启用，避免 O(q^2) 预处理在大输入时造成额外负担。
local function makeTwoStepSet(A, ALimbs)
    local oneStep = {}
    for _, a in ipairs(A) do
        oneStep[a] = true
    end

    if #A > 80 then
        return oneStep, nil
    end

    local twoStep = {}
    local function markSmall(x)
        if x > 0 then
            twoStep[x] = true
        end
    end
    local function markBig(l)
        local v = makeValue(l)
        if type(v) == "number" then
            markSmall(v)
        else
            twoStep[v.key] = true
        end
    end

    for i = 1, #A do
        local a = A[i]
        local aL = ALimbs[i]
        for j = 1, #A do
            local b = A[j]
            local bL = ALimbs[j]

            -- a+b
            if a <= MAXINT - b then
                markSmall(a + b)
            else
                markBig(addLimbs(aL, bL))
            end

            -- a-b，结果必须非负；0 不需要放入集合。
            if a > b then
                markSmall(a - b)
            end

            -- a*b
            if a <= MAXINT // b then
                markSmall(a * b)
            else
                markBig(mulLimbs(aL, bL))
            end

            -- a/b，必须整除。
            if a % b == 0 then
                markSmall(a // b)
            end
        end
    end

    return oneStep, twoStep
end

local function makeExpression(ops)
    local parts = { "0" }
    local leftParens = 0
    local topPrec = 3

    for i = 1, #ops do
        local op = ops[i]
        local prec = (op.symbol == "*" or op.symbol == "/") and 2 or 1
        if prec == 2 and topPrec < 2 then
            leftParens = leftParens + 1
            parts[#parts + 1] = ")"
        end
        parts[#parts + 1] = op.symbol
        parts[#parts + 1] = tostring(op.value)
        topPrec = prec
    end

    return string.rep("(", leftParens) .. table.concat(parts)
end

local function fallbackExpression(A, N, hasOne)
    if hasOne then
        -- N 次 +1，操作数为 N。
        local expr = string.rep("(", N) .. "0" .. string.rep("+1)", N)
        return N, expr
    end

    -- 选任意 a：先做 N 次 +a 得到 Na，再精确除以 a 得到 N。
    -- 这是 N+1 步的通用可行方案。
    local a = A[1]
    local expr = string.rep("(", N + 1)
        .. "0"
        .. string.rep("+" .. tostring(a) .. ")", N)
        .. "/" .. tostring(a) .. ")"
    return N + 1, expr
end

-- 前向 BFS 表：distF[x] 为从 0 到 x（所有中间值不超过 cap）的最少步数。
local FORWARD_CAP = 1000000
local MAX_POPS = 80000
local MAX_STATES = 400000

local function makeForwardTable(A, cap)
    local distF = { [0] = 0 }
    local queue = { 0 }
    local head = 1
    while head <= #queue do
        local x = queue[head]
        head = head + 1
        local d = distF[x] + 1
        for i = 1, #A do
            local a = A[i]
            -- a 超过 cap 时加减乘都不会落在表内，且可能整数溢出。
            if a <= cap then
                local y = x + a
                if y <= cap and distF[y] == nil then
                    distF[y] = d
                    queue[#queue + 1] = y
                end
                if x >= a then
                    y = x - a
                    if distF[y] == nil then
                        distF[y] = d
                        queue[#queue + 1] = y
                    end
                end
            end
            if a > 1 and x % a == 0 then
                local y = x // a
                if distF[y] == nil then
                    distF[y] = d
                    queue[#queue + 1] = y
                end
            end
            if x > 0 and a <= cap // x then
                local y = x * a
                if distF[y] == nil then
                    distF[y] = d
                    queue[#queue + 1] = y
                end
            end
        end
    end
    return distF
end

-- 按前向表回溯出 0 -> target 的正向操作序列。
local function forwardPathFromTable(distF, A, target, cap)
    local total = distF[target]
    if total == nil then
        return nil
    end
    local back = {}
    local cur = target
    while cur ~= 0 do
        local d = distF[cur]
        local picked = nil
        for i = 1, #A do
            local a = A[i]
            if cur >= a and distF[cur - a] == d - 1 then
                picked = { symbol = "+", value = a }
                cur = cur - a
                break
            end
            if cur <= cap - a and distF[cur + a] == d - 1 then
                picked = { symbol = "-", value = a }
                cur = cur + a
                break
            end
            if a > 1 and cur % a == 0 and distF[cur // a] == d - 1 then
                picked = { symbol = "*", value = a }
                cur = cur // a
                break
            end
            if cur > 0 and a <= cap // cur and distF[cur * a] == d - 1 then
                picked = { symbol = "/", value = a }
                cur = cur * a
                break
            end
        end
        if picked == nil then
            return nil
        end
        back[#back + 1] = picked
        if #back > total then
            return nil
        end
    end

    local ops = {}
    for i = #back, 1, -1 do
        ops[#ops + 1] = back[i]
    end
    return ops
end

-- 小数（余数）的加减表示：只使用 +a 与 -a。
local function makeDigitTable(A)
    local U = A[#A]
    local cap
    if U <= 2500000 then
        cap = 4 * U + 8
    else
        cap = 10000000
    end

    local distD = { [0] = 0 }
    local queue = { 0 }
    local head = 1
    while head <= #queue do
        local x = queue[head]
        head = head + 1
        local d = distD[x] + 1
        for i = 1, #A do
            local a = A[i]
            if a <= cap then
                local y = x + a
                if y <= cap and distD[y] == nil then
                    distD[y] = d
                    queue[#queue + 1] = y
                end
                if x >= a then
                    y = x - a
                    if distD[y] == nil then
                        distD[y] = d
                        queue[#queue + 1] = y
                    end
                end
            end
        end
    end

    return distD, cap
end

-- 用“除以常数 + 小余数”的递归分解构造合法表达式，得到与 N 的对数同阶的步数上界。
local function buildByRadix(A, N, distD, digitCap)
    if A[#A] <= 1 then
        return nil, nil
    end

    local function digitOps(r)
        local total = distD[r]
        if total == nil then
            return nil
        end
        local back = {}
        local cur = r
        while cur ~= 0 do
            local d = distD[cur]
            local picked = nil
            for i = 1, #A do
                local a = A[i]
                if a <= digitCap then
                    if cur >= a and distD[cur - a] == d - 1 then
                        picked = { symbol = "+", value = a }
                        cur = cur - a
                        break
                    end
                    if cur + a <= digitCap and distD[cur + a] == d - 1 then
                        picked = { symbol = "-", value = a }
                        cur = cur + a
                        break
                    end
                end
            end
            if picked == nil then
                return nil
            end
            back[#back + 1] = picked
        end

        local ops = {}
        for i = #back, 1, -1 do
            ops[#ops + 1] = back[i]
        end
        return ops
    end

    local memoCost = {}
    local memoOps = {}
    local building = {}
    local nodes = 0

    local function build(x)
        if x == 0 then
            return 0, {}
        end
        local cached = memoCost[x]
        if cached ~= nil then
            return cached, memoOps[x]
        end
        if building[x] then
            return nil, nil
        end
        nodes = nodes + 1
        if nodes > 200000 then
            return nil, nil
        end
        building[x] = true

        local bestCost, bestOps = nil, nil
        for i = 1, #A do
            if A[i] == x then
                bestCost, bestOps = 1, { { symbol = "+", value = x } }
                break
            end
        end

        if bestCost == nil and x < A[1] then
            local ops = digitOps(x)
            if ops ~= nil then
                bestCost, bestOps = #ops, ops
            end
        end

        if bestCost == nil then
            for i = 1, #A do
                local a = A[i]
                if a > 1 then
                    local q = x // a
                    local cands = {
                        { q = q, neg = false, r = x - q * a },
                        { q = q + 1, neg = true, r = (q + 1) * a - x },
                    }
                    for k = 1, 2 do
                        local cand = cands[k]
                        if cand.q < x then
                            local subCost, subOps = build(cand.q)
                            local rOps = digitOps(cand.r)
                            if subCost ~= nil and rOps ~= nil then
                                local cost = subCost + 1 + #rOps
                                if bestCost == nil or cost < bestCost then
                                    local ops = {}
                                    for j = 1, #subOps do
                                        ops[#ops + 1] = subOps[j]
                                    end
                                    ops[#ops + 1] = { symbol = "*", value = a }
                                    for j = 1, #rOps do
                                        local op = rOps[j]
                                        if cand.neg then
                                            if op.symbol == "+" then
                                                ops[#ops + 1] = { symbol = "-", value = op.value }
                                            else
                                                ops[#ops + 1] = { symbol = "+", value = op.value }
                                            end
                                        else
                                            ops[#ops + 1] = op
                                        end
                                    end
                                    bestCost, bestOps = cost, ops
                                end
                            end
                        end
                    end
                end
            end
        end

        building[x] = nil
        memoCost[x] = bestCost
        memoOps[x] = bestOps
        return bestCost, bestOps
    end

    return build(N)
end

local function shortestExpression(A, N)
    if N == 0 then
        return 0, "0", true, 0
    end

    local contains = {}
    local hasOne = false
    for _, a in ipairs(A) do
        contains[a] = true
        if a == 1 then
            hasOne = true
        end
    end

    if contains[N] then
        return 1, "(0+" .. tostring(N) .. ")", true, 1
    end

    if A[#A] == 1 then
        local c, e = fallbackExpression(A, N, true)
        return c, e, true, c
    end

    local Amax = A[#A]
    local ALimbs = constLimbsList(A)
    local h1Small = makeGrowthHeuristic(Amax)
    local oneStep, twoStep = makeTwoStepSet(A, ALimbs)

    -- 前向 BFS 表：小值直接给出可行解，并作为反向搜索的汇合目标。
    local cap = FORWARD_CAP
    local distF = makeForwardTable(A, cap)

    local distD, digitCap = makeDigitTable(A)
    local radixCost, radixOps = buildByRadix(A, N, distD, digitCap)

    local fallbackCost = hasOne and N or (N + 1)
    local bestCost, bestOps = fallbackCost, nil
    if radixCost ~= nil and radixCost < bestCost then
        bestCost, bestOps = radixCost, radixOps
    end

    local meetValue, meetG = nil, nil
    local function consider(v, g)
        local d = distF[v]
        if d == nil then
            return
        end
        local total = g + d
        if total < bestCost then
            bestCost = total
            bestOps = nil
            meetValue = v
            meetG = g
        end
    end

    if distF[N] ~= nil then
        consider(N, 0)
    end

    if bestCost > 1000000 then
        error(string.format("表达式过长（至少 %d 步），请检查常数与目标数", bestCost))
    end

    -- 大 N 时分搜索值域做投影：反向状态超过 N*M^2 后几乎不可能更优，
    -- 剪掉它们既控制大整数运算开销，也避免内存膨胀。小 N 保持精确搜索。
    local popLimit = MAX_POPS
    local stateLimit = MAX_STATES
    local magCap = nil
    if N > FORWARD_CAP then
        if N <= 1000000000000 then
            popLimit = 400000
        elseif N <= 1000000000000000 then
            popLimit = 200000
        else
            popLimit = 100000
        end
        stateLimit = popLimit * 2
        local lastLimbs = ALimbs[#A]
        magCap = mulValueConst(mulValueConst(N, Amax, lastLimbs), Amax, lastLimbs)
    end

    local MLimbs = ALimbs[#A]
    local powM = { limbsFromInt(1) }
    local function ensurePow(k)
        while #powM <= k do
            powM[#powM + 1] = mulLimbs(powM[#powM], MLimbs)
        end
    end

    local function h1Big(l)
        local top = l[#l]
        local logx = math.log(top) + (#l - 1) * math.log(BASE)
        local k = math.floor(logx / math.log(Amax))
        if k < 1 then
            k = 1
        end
        ensurePow(k + 1)
        while cmpLimbs(powM[k], l) < 0 do
            k = k + 1
            ensurePow(k)
        end
        while k > 1 and cmpLimbs(powM[k - 1], l) >= 0 do
            k = k - 1
        end
        return k
    end

    local function heuristic(v)
        if type(v) == "number" then
            local h = h1Small(v)
            if twoStep ~= nil then
                local h2
                if v == 0 then
                    h2 = 0
                elseif oneStep[v] then
                    h2 = 1
                elseif twoStep[v] then
                    h2 = 2
                else
                    h2 = 3
                end
                if h2 > h then
                    h = h2
                end
            end
            return h
        end

        local h = h1Big(v.limbs)
        if twoStep ~= nil then
            local h2 = twoStep[v.key] and 2 or 3
            if h2 > h then
                h = h2
            end
        end
        return h
    end

    local best = {}
    local parent = {}
    local parentOp = {}
    local heap = {}

    local function less(x, y)
        if x.f ~= y.f then
            return x.f < y.f
        end
        if x.g ~= y.g then
            return x.g > y.g
        end
        local tx, ty = type(x.k), type(y.k)
        if tx ~= ty then
            return tx < ty
        end
        return x.k < y.k
    end

    local stateCount = 0
    local overCap = false
    local function relax(v, ng, fromKey, symbol, opValue)
        if ng >= bestCost then
            return
        end
        if stateCount > stateLimit then
            overCap = true
            return
        end
        if magCap ~= nil and cmpValue(v, magCap) > 0 then
            overCap = true
            return
        end

        local h = heuristic(v)
        if h >= bestCost - ng then
            return
        end

        local k = valueKey(v)
        local old = best[k]
        if old == nil or ng < old then
            if old == nil then
                stateCount = stateCount + 1
            end
            best[k] = ng
            parent[k] = fromKey
            parentOp[k] = { symbol = symbol, value = opValue }
            heapPush(heap, { x = v, k = k, g = ng, f = ng + h }, less)
        end
    end

    local startH = heuristic(N)
    if startH < bestCost then
        best[N] = 0
        heapPush(heap, { x = N, k = N, g = 0, f = startH }, less)
    end

    -- 反向 A*：目标是 0，或任何已由前向 BFS 求出精确距离的小值（汇合）。
    local pops = 0
    local proven = false
    local extended = false
    while #heap > 0 do
        local item = heapPop(heap, less)
        if item.f >= bestCost then
            proven = true
            break
        end

        pops = pops + 1
        if pops > popLimit then
            -- 下界已很接近当前最好解时，追加预算以尽量给出“已证明最优”的结论。
            local bound = #heap > 0 and heap[1].f or bestCost
            if not extended and bestCost - bound <= 3 and popLimit < 1000000 then
                popLimit = popLimit * 3
                extended = true
            else
                break
            end
        end

        local u, g, uk = item.x, item.g, item.k
        if best[uk] == g then
            if type(u) == "number" then
                consider(u, g)
            end

            local ng = g + 1
            if ng < bestCost then
                for i = 1, #A do
                    local a = A[i]
                    local aL = ALimbs[i]

                    -- 逆向 u -> u-a：撤销正向 +a。
                    if type(u) == "number" then
                        if u >= a then
                            relax(u - a, ng, uk, "+", a)
                        end
                    else
                        relax(subValueConst(u, a, aL), ng, uk, "+", a)
                    end

                    -- 逆向 u -> u+a：撤销正向 -a。
                    relax(addValueConst(u, a, aL), ng, uk, "-", a)

                    -- 逆向 u -> u/a：撤销正向 *a，要求整除。
                    local v = divValueConst(u, a, aL)
                    if v ~= nil then
                        relax(v, ng, uk, "*", a)
                    end

                    -- 逆向 u -> u*a：撤销正向 /a。
                    relax(mulValueConst(u, a, aL), ng, uk, "/", a)
                end
            end
        end
    end

    if #heap == 0 and not overCap then
        proven = true
    end

    -- 堆顶是剩余状态中最小的 f，可作为最优步数的下界。
    local lowerBound = nil
    if #heap > 0 then
        lowerBound = heap[1].f
    end
    if proven then
        lowerBound = bestCost
    end

    -- 优先使用汇合解：前向表路径 + 反向父链。
    if meetValue ~= nil and meetG + distF[meetValue] == bestCost then
        local ops = forwardPathFromTable(distF, A, meetValue, cap)
        if ops ~= nil and #ops == distF[meetValue] then
            local state = meetValue
            local guard = 0
            local ok = true
            while state ~= N do
                local op = parentOp[state]
                local p = parent[state]
                if op == nil or p == nil then
                    ok = false
                    break
                end
                ops[#ops + 1] = op
                state = p
                guard = guard + 1
                if guard > bestCost then
                    ok = false
                    break
                end
            end
            if ok and #ops == bestCost then
                return bestCost, makeExpression(ops), proven, lowerBound
            end
        end
    end

    if bestOps ~= nil and #bestOps == bestCost then
        return bestCost, makeExpression(bestOps), proven, lowerBound
    end

    if bestCost > 100000 then
        error(string.format("表达式过长（至少 %d 步），请检查常数与目标数", bestCost))
    end

    local c, e = fallbackExpression(A, N, hasOne)
    return c, e, true, c
end

-- ---------------------------------------------------------------------------
-- 输入输出
-- ---------------------------------------------------------------------------

local function parseNumberLine(line)
    local values = {}
    for token in line:gmatch("%S+") do
        local value = tonumber(token)
        if value == nil or math.type(value) ~= "integer" then
            error("输入必须全部是 Lua 5.3+ 可精确表示的整数：" .. token)
        end
        values[#values + 1] = value
    end
    return values
end

local function readNumberLine()
    while true do
        local line = io.read("*l")
        if line == nil then
            return nil
        end
        if line:match("%S") then
            return parseNumberLine(line)
        end
    end
end

local function parseInput()
    local values = {}
    local function ensure(count, message)
        while #values < count do
            local more = readNumberLine()
            if more == nil then
                error(message)
            end
            for _, value in ipairs(more) do
                values[#values + 1] = value
            end
        end
    end

    ensure(1, "输入不能为空：请依次输入 m、m 个常数和目标数 N")
    local m = values[1]
    if m <= 0 then
        error("常数个数 m 必须大于 0")
    end

    ensure(m + 2, string.format("输入不足：声明 m=%d，需要 m 个常数和目标数 N", m))
    if #values ~= m + 2 then
        error(string.format("输入个数不匹配：声明 m=%d，应输入 %d 个整数，实际输入 %d 个", m, m + 2, #values))
    end

    local rawA = {}
    for i = 2, m + 1 do
        rawA[#rawA + 1] = values[i]
    end
    local N = values[m + 2]

    if N < 0 then
        error("N 必须是非负整数")
    end
    if N > MAXINT - 1 then
        error("为保证 N+1 的可行上界可精确表示，要求 N <= math.maxinteger-1")
    end

    for i = 1, #rawA do
        if rawA[i] <= 0 then
            error("所有可用常数必须是正整数")
        end
    end

    table.sort(rawA)
    local A = {}
    for _, a in ipairs(rawA) do
        if A[#A] ~= a then
            A[#A + 1] = a
        end
    end

    return A, N
end

local function main()
    local A, N = parseInput()

    local f = frobenius(A)
    local steps, expression, proven, lowerBound = shortestExpression(A, N)

    io.write("Frobenius: ", valueToString(f), "\n")
    io.write("Minimum operations: ", tostring(steps), "\n")
    io.write("Expression: ", expression, "\n")
    if not proven then
        local boundText = "下界未知"
        if lowerBound ~= nil then
            boundText = "下界 " .. tostring(lowerBound) .. " 步"
        end
        io.stderr:write(string.format(
            "WARN: 搜索达到预算上限,当前最好 %d 步,%s,未证明最优。\n",
            steps, boundText))
    end
end

local ok, err = pcall(main)
if not ok then
    io.stderr:write("ERROR: ", tostring(err), "\n")
    os.exit(1)
end

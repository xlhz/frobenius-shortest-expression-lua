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
local CHECKPOINT_FILE = "search_checkpoint.txt"
local ANSWER_FILE = "answer.txt"

local function splitTabs(line)
    local out = {}
    local start = 1
    while true do
        local p = line:find("\t", start, true)
        if p == nil then
            out[#out + 1] = line:sub(start)
            return out
        end
        out[#out + 1] = line:sub(start, p - 1)
        start = p + 1
    end
end

local function parseFracKey(k)
    local raw = k
    local neg = false
    if k:sub(1, 1) == "-" then
        neg = true
        k = k:sub(2)
    end
    local slash = k:find("/", 1, true)
    if slash == nil then
        return nil
    end
    local numPart = k:sub(1, slash - 1)
    local denPart = k:sub(slash + 1)
    local num = {}
    if numPart ~= "0" then
        for tok in numPart:gmatch("%d+") do
            num[#num + 1] = tonumber(tok)
        end
        if #num == 0 then
            return nil
        end
    end
    local den = {}
    for tok in denPart:gmatch("%d+") do
        den[#den + 1] = tonumber(tok)
    end
    if #den == 0 then
        return nil
    end
    if #num == 0 then
        neg = false
    end
    return { neg = neg, num = num, den = den, key = raw }
end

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

local function shortestExpression(A, N, fText)
    local function writeAnswer(cost, expr)
        if expr == nil then
            return
        end
        local tmp = ANSWER_FILE .. ".tmp"
        local fh = io.open(tmp, "wb")
        if fh == nil then
            return
        end
        fh:write("Frobenius: ", tostring(fText), "\n")
        fh:write("Minimum operations: ", tostring(cost), "\n")
        fh:write("Expression: ", expr, "\n")
        fh:close()
        if not os.rename(tmp, ANSWER_FILE) then
            os.remove(ANSWER_FILE)
            os.rename(tmp, ANSWER_FILE)
        end
    end

    local function emit(cost, expr)
        io.write("Minimum operations: ", tostring(cost), "\n")
        io.write("Expression: ", expr, "\n")
        io.flush()
        writeAnswer(cost, expr)
    end

    os.remove(ANSWER_FILE)

    if N == 0 then
        emit(0, "0")
        return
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
        emit(1, "(0+" .. tostring(N) .. ")")
        return
    end

    if A[#A] == 1 then
        local c, e = fallbackExpression(A, N, true)
        emit(c, e)
        return
    end

    local Amax = A[#A]
    local ALimbs = constLimbsList(A)
    local MLimbs = ALimbs[#A]

    -- -----------------------------------------------------------------------
    -- 有理数状态: 值 = (neg ? -1 : 1) * num / den, num、den 为非负 limb 数组,
    -- 空数组表示 0, den 恒 >= 1, 并尽量约分。
    -- -----------------------------------------------------------------------

    local function signedAdd(negA, a, negB, b)
        if negA == negB then
            return negA, addLimbs(a, b)
        end
        local c = cmpLimbs(a, b)
        if c == 0 then
            return false, {}
        end
        if c > 0 then
            return negA, subLimbs(a, b)
        end
        return negB, subLimbs(b, a)
    end

    local function reduce(neg, num, den)
        trimLimbs(num)
        trimLimbs(den)
        if #num == 0 then
            return { neg = false, num = {}, den = { 1 } }
        end
        if #den == 0 then
            den = { 1 }
        end
        -- 分母只由常数相乘得到, 因此用常数因式约分即可覆盖绝大多数情况。
        local round = 0
        local changed = true
        while changed and round < 20 do
            changed = false
            round = round + 1
            for i = 1, #A do
                local a = A[i]
                if a > 1 then
                    local aL = ALimbs[i]
                    local qd, rd = divmodBigConst(den, a, aL)
                    if rd == 0 then
                        local qn, rn = divmodBigConst(num, a, aL)
                        if rn == 0 then
                            den = qd
                            num = qn
                            changed = true
                            if #num == 0 then
                                return { neg = false, num = {}, den = { 1 } }
                            end
                            if #den == 0 then
                                den = { 1 }
                            end
                        end
                    end
                end
            end
        end
        return { neg = neg, num = num, den = den }
    end

    local function fracKey(f)
        local k = f.key
        if k ~= nil then
            return k
        end
        local numKey = #f.num == 0 and "0" or table.concat(f.num, ",")
        k = (f.neg and "-" or "") .. numKey .. "/" .. table.concat(f.den, ",")
        f.key = k
        return k
    end

    -- u ± a = (num ± a*den) / den
    local function addConst(f, sign, a, aL)
        local ad = mulLimbs(f.den, aL)
        local neg, num = signedAdd(f.neg, f.num, sign < 0, ad)
        return reduce(neg, num, f.den)
    end

    -- (num/den) * a
    local function mulConst(f, a, aL)
        local qd, rd = divmodBigConst(f.den, a, aL)
        if rd == 0 then
            return reduce(f.neg, f.num, qd)
        end
        return reduce(f.neg, mulLimbs(f.num, aL), f.den)
    end

    -- (num/den) / a; 整数阶段要求整除, 有理数阶段总是允许
    local allowFrac = false
    local function divConst(f, a, aL)
        if #f.num == 0 then
            return f
        end
        local qn, rn = divmodBigConst(f.num, a, aL)
        if rn == 0 then
            return reduce(f.neg, qn, f.den)
        end
        if not allowFrac then
            return nil
        end
        return reduce(f.neg, f.num, mulLimbs(f.den, aL))
    end

    local minLimbs = limbsFromInt(1)
    local start = reduce(false, limbsFromInt(N), minLimbs)
    local nKey = fracKey(start)

    -- -----------------------------------------------------------------------
    -- 上界与前向表
    -- -----------------------------------------------------------------------

    local cap = FORWARD_CAP
    local distF = makeForwardTable(A, cap)
    local distD, digitCap = makeDigitTable(A)
    local radixCost, radixOps = buildByRadix(A, N, distD, digitCap)

    local fallbackCost = hasOne and N or (N + 1)
    local bestCost, bestOps = fallbackCost, nil
    if fallbackCost <= 1000000 then
        bestOps = {}
        if hasOne then
            for i = 1, N do
                bestOps[i] = { symbol = "+", value = 1 }
            end
        else
            local a = A[1]
            for i = 1, N do
                bestOps[i] = { symbol = "+", value = a }
            end
            bestOps[N + 1] = { symbol = "/", value = a }
        end
    end
    if radixCost ~= nil and radixCost < bestCost then
        bestCost, bestOps = radixCost, radixOps
    end

    local meetKey, meetValue, meetG = nil, nil, nil
    local parent, parentOp = {}, {}
    local best, heap = {}, {}

    local function asSmallInt(f)
        if f.neg or #f.den ~= 1 or f.den[1] ~= 1 then
            return nil
        end
        return trySmall(f.num)
    end

    local function consider(f, g)
        local v = asSmallInt(f)
        if v == nil then
            return
        end
        local d = distF[v]
        if d == nil then
            return
        end
        local total = g + d
        if total < bestCost then
            bestCost = total
            bestOps = nil
            meetKey = fracKey(f)
            meetValue = v
            meetG = g
        end
    end

    consider(start, 0)

    if bestCost > 1000000 then
        error(string.format("表达式过长(至少 %d 步), 请检查常数与目标数", bestCost))
    end

    local powM = { minLimbs }
    local function ensurePow(k)
        while #powM <= k do
            powM[#powM + 1] = mulLimbs(powM[#powM], MLimbs)
        end
    end

    -- 下界: |x| <= Amax^k, 即 |num| <= Amax^k * den
    local function heuristic(f)
        if #f.num == 0 then
            return 0
        end
        local k = 1
        ensurePow(k)
        while cmpLimbs(f.num, mulLimbs(powM[k], f.den)) > 0 do
            k = k + 1
            if k >= bestCost then
                return k
            end
            ensurePow(k)
        end
        return k
    end

    local function less(x, y)
        if x.f ~= y.f then
            return x.f < y.f
        end
        if x.g ~= y.g then
            return x.g > y.g
        end
        return x.k < y.k
    end

    local function relax(v, ng, fromKey, symbol, opValue)
        if v == nil or ng >= bestCost then
            return
        end

        local h = heuristic(v)
        if ng + h >= bestCost then
            return
        end

        local k = fracKey(v)
        local old = best[k]
        if old == nil or ng < old then
            best[k] = ng
            parent[k] = fromKey
            parentOp[k] = { symbol = symbol, value = opValue }
            heapPush(heap, { x = v, k = k, g = ng, f = ng + h }, less)
        end
    end

    -- -----------------------------------------------------------------------
    -- 结果渲染与周期输出
    -- -----------------------------------------------------------------------

    local function assemble()
        if meetValue ~= nil and meetG + distF[meetValue] == bestCost then
            local fwd = forwardPathFromTable(distF, A, meetValue, cap)
            if fwd ~= nil and #fwd == distF[meetValue] then
                local ops = {}
                for i = 1, #fwd do
                    ops[#ops + 1] = fwd[i]
                end
                local state = meetKey
                local guard = 0
                while state ~= nKey do
                    local op = parentOp[state]
                    local p = parent[state]
                    if op == nil or p == nil then
                        return nil
                    end
                    ops[#ops + 1] = op
                    state = p
                    guard = guard + 1
                    if guard > bestCost then
                        return nil
                    end
                end
                if #ops == bestCost then
                    return ops
                end
            end
        end
        if bestOps ~= nil and #bestOps == bestCost then
            return bestOps
        end
        return nil
    end

    local function render()
        local ops = assemble()
        if ops == nil then
            return nil
        end
        return makeExpression(ops)
    end

    local clock0 = os.clock()
    local nextReport = 1.0
    local reportedCost = nil
    local REPORT_INTERVAL = 10.0
    local PHASE1_POPS = 300000

    local function stamp()
        return string.format("%.1f", os.clock() - clock0)
    end

    -- 首次输出用标准三行格式, 之后每次带上时间戳与是否改进。
    local function report(isFinal, finalTag)
        local expr = render()
        if reportedCost == nil then
            if expr ~= nil then
                io.write("Minimum operations: ", tostring(bestCost), "\n")
                io.write("Expression: ", expr, "\n")
                reportedCost = bestCost
            end
            if isFinal then
                io.write(finalTag, tostring(bestCost), " 步\n")
            end
        elseif isFinal then
            local improved = bestCost < reportedCost
            io.write(finalTag, tostring(bestCost), " 步", improved and " (改进)" or "", "\n")
            if improved and expr ~= nil then
                io.write("Expression: ", expr, "\n")
            end
            reportedCost = bestCost
        elseif bestCost < reportedCost then
            io.write(string.format("[t=%ss] Minimum operations: %d (改进)\n", stamp(), bestCost))
            if expr ~= nil then
                io.write("Expression: ", expr, "\n")
            end
            reportedCost = bestCost
        else
            io.write(string.format("[t=%ss] 仍未改进: %d 步\n", stamp(), bestCost))
        end
        io.flush()
        writeAnswer(bestCost, expr)
    end

    -- -----------------------------------------------------------------------
    -- 断点续传: 周期保存, 启动时自动恢复
    -- -----------------------------------------------------------------------

    local pops = 0

    local function loadCheckpoint()
        local fh = io.open(CHECKPOINT_FILE, "rb")
        if fh == nil then
            return nil
        end
        local function nextLine()
            local line = fh:read("*l")
            if line ~= nil then
                line = line:gsub("\r$", "")
            end
            return line
        end
        local function fail(reason)
            fh:close()
            io.stderr:write("检查点无效, 已忽略: ", reason, "\n")
            io.stderr:flush()
            return nil
        end

        if nextLine() ~= "v2" then
            return fail("版本不是 v2")
        end
        local headLine = nextLine()
        if headLine == nil then
            return fail("头部不完整")
        end
        local hf = splitTabs(headLine)
        if hf[1] ~= "A" then
            return fail("头部格式错误")
        end
        local m = tonumber(hf[2])
        if m ~= #A or #hf ~= 2 + m then
            return fail("常数个数不匹配")
        end
        for i = 1, m do
            if tonumber(hf[2 + i]) ~= A[i] then
                return fail("常数内容不匹配")
            end
        end

        local metaLine = nextLine()
        if metaLine == nil then
            return fail("meta 行缺失")
        end
        local mf = splitTabs(metaLine)
        if mf[1] ~= "meta" or #mf < 8 then
            return fail("meta 行格式错误")
        end
        local savedCost = tonumber(mf[2])
        local savedFrac = mf[3] == "1"
        local savedPops = tonumber(mf[4])
        local opsCount = tonumber(mf[5])
        local savedMeetKey = mf[6] ~= "" and mf[6] or nil
        local savedMeetValue = mf[7] ~= "" and tonumber(mf[7]) or nil
        local savedMeetG = mf[8] ~= "" and tonumber(mf[8]) or nil
        if savedCost == nil or savedPops == nil or opsCount == nil or opsCount < 0 then
            return fail("meta 数值无效")
        end

        local savedOps = nil
        if opsCount > 0 then
            savedOps = {}
            for i = 1, opsCount do
                local opLine = nextLine()
                if opLine == nil then
                    return fail("操作序列不完整")
                end
                local of = splitTabs(opLine)
                if #of < 2 then
                    return fail("操作序列格式错误")
                end
                local v = tonumber(of[2])
                if of[1] == "" or v == nil then
                    return fail("操作数值无效")
                end
                savedOps[i] = { symbol = of[1], value = v }
            end
        end

        local bestLine = nextLine()
        if bestLine == nil then
            return fail("缺少状态段")
        end
        local bf = splitTabs(bestLine)
        if bf[1] ~= "best" then
            return fail("状态段格式错误")
        end
        local bcount = tonumber(bf[2])
        if bcount == nil or bcount < 0 then
            return fail("状态数无效")
        end
        local rbest, rparent, rparentOp = {}, {}, {}
        io.stderr:write(string.format("正在读取检查点: 状态 %d ...\n", bcount))
        io.stderr:flush()
        local nextMsg = os.clock() + 1
        for i = 1, bcount do
            local line = nextLine()
            if line == nil then
                return fail("状态段不完整(可能上次保存时被中断或磁盘写满)")
            end
            local f = splitTabs(line)
            if #f < 5 then
                return fail("状态行格式错误")
            end
            local k = f[1]
            local g = tonumber(f[2])
            if k == "" or g == nil then
                return fail("状态键/步数无效")
            end
            rbest[k] = g
            if f[3] ~= "" then
                rparent[k] = f[3]
            end
            if f[4] ~= "" and f[5] ~= "" then
                local v = tonumber(f[5])
                if v == nil then
                    return fail("状态操作数值无效")
                end
                rparentOp[k] = { symbol = f[4], value = v }
            end
            if os.clock() >= nextMsg then
                io.stderr:write(string.format("  状态 %d / %d\n", i, bcount))
                io.stderr:flush()
                nextMsg = os.clock() + 1
            end
        end

        local heapLine = nextLine()
        if heapLine == nil then
            return fail("缺少堆段(可能上次保存时被中断或磁盘写满)")
        end
        local hhf = splitTabs(heapLine)
        if hhf[1] ~= "heap" then
            return fail("堆段格式错误")
        end
        local hcount = tonumber(hhf[2])
        if hcount == nil or hcount < 0 then
            return fail("堆大小无效")
        end

        local oldCost = bestCost
        bestCost = savedCost
        local rheap = {}
        io.stderr:write(string.format("正在读取检查点: 堆 %d ...\n", hcount))
        io.stderr:flush()
        nextMsg = os.clock() + 1
        for i = 1, hcount do
            local line = nextLine()
            if line == nil then
                bestCost = oldCost
                return fail("堆段不完整(可能上次保存时被中断或磁盘写满)")
            end
            local f = splitTabs(line)
            local k = f[1]
            local g = tonumber(f[2] or "")
            local fv = tonumber(f[3] or "")
            if k == nil or k == "" or g == nil or fv == nil then
                bestCost = oldCost
                return fail("堆行格式错误")
            end
            rheap[i] = { k = k, g = g, f = fv }
            if os.clock() >= nextMsg then
                io.stderr:write(string.format("  堆 %d / %d\n", i, hcount))
                io.stderr:flush()
                nextMsg = os.clock() + 1
            end
        end
        fh:close()

        bestOps = savedOps
        best = rbest
        parent = rparent
        parentOp = rparentOp
        heap = rheap
        allowFrac = savedFrac
        pops = savedPops
        meetKey = savedMeetKey
        meetValue = savedMeetValue
        meetG = savedMeetG
        io.stderr:write(string.format("已从检查点恢复: 状态 %d, 当前最好 %d 步\n", bcount, bestCost))
        return true
    end

    local function saveCheckpoint()
        local tmp = CHECKPOINT_FILE .. ".tmp"
        local fh, openErr = io.open(tmp, "wb")
        if fh == nil then
            io.stderr:write("保存检查点失败, 已保留旧检查点: ", tostring(openErr), "\n")
            io.stderr:flush()
            return
        end
        local t0 = os.clock()
        local werr = nil
        local function w(...)
            if werr ~= nil then
                return
            end
            local ok, err = fh:write(...)
            if ok == nil then
                werr = err or "write failed"
            end
        end

        w("v2\n")
        local head = { "A", tostring(#A) }
        for i = 1, #A do
            head[#head + 1] = tostring(A[i])
        end
        w(table.concat(head, "\t"), "\n")

        local opCount = bestOps ~= nil and #bestOps or 0
        local meta = {
            "meta",
            tostring(bestCost),
            allowFrac and "1" or "0",
            tostring(pops),
            tostring(opCount),
            meetKey or "",
            meetValue ~= nil and tostring(meetValue) or "",
            meetG ~= nil and tostring(meetG) or "",
        }
        w(table.concat(meta, "\t"), "\n")
        if bestOps ~= nil then
            for i = 1, #bestOps do
                local op = bestOps[i]
                w(op.symbol, "\t", tostring(op.value), "\n")
            end
        end

        local count = 0
        for _ in pairs(best) do
            count = count + 1
        end
        w("best\t", tostring(count), "\n")
        for k, g in pairs(best) do
            if werr ~= nil then
                break
            end
            local op = parentOp[k]
            w(k, "\t", tostring(g), "\t", parent[k] or "", "\t",
                op ~= nil and op.symbol or "", "\t",
                op ~= nil and tostring(op.value) or "", "\n")
        end
        w("heap\t", tostring(#heap), "\n")
        for i = 1, #heap do
            if werr ~= nil then
                break
            end
            local item = heap[i]
            w(item.k, "\t", tostring(item.g), "\t", tostring(item.f), "\n")
        end
        local closed, closeErr = fh:close()
        if werr ~= nil or not closed then
            os.remove(tmp)
            io.stderr:write("保存检查点失败(磁盘空间不足?), 已保留旧检查点: ", tostring(werr or closeErr), "\n")
            io.stderr:flush()
            return
        end

        if not os.rename(tmp, CHECKPOINT_FILE) then
            local bak = CHECKPOINT_FILE .. ".prev"
            os.remove(bak)
            local hadOld = os.rename(CHECKPOINT_FILE, bak)
            if not os.rename(tmp, CHECKPOINT_FILE) then
                if hadOld then
                    os.rename(bak, CHECKPOINT_FILE)
                end
                os.remove(tmp)
                io.stderr:write("保存检查点失败, 已保留旧检查点\n")
                io.stderr:flush()
                return
            end
            if hadOld then
                os.remove(bak)
            end
        end
        local dt = os.clock() - t0
        if dt >= 1 then
            io.stderr:write(string.format("已保存检查点: 状态 %d, 耗时 %.1fs\n", count, dt))
            io.stderr:flush()
        end
    end

    -- -----------------------------------------------------------------------
    -- 反向 A*: 允许分数与负数中间值
    -- -----------------------------------------------------------------------

    local restored = loadCheckpoint()
    local startH = heuristic(start)
    if not restored and nKey ~= nil and startH < bestCost then
        best[nKey] = 0
        heapPush(heap, { x = start, k = nKey, g = 0, f = startH }, less)
    end
    writeAnswer(bestCost, render())

    while #heap > 0 do
        local item = heapPop(heap, less)
        if item.f >= bestCost then
            break
        end

        pops = pops + 1
        if not allowFrac and pops >= PHASE1_POPS then
            -- 整数阶段先给出较紧上界, 之后放开分数与负数继续搜索。
            local ops1 = assemble()
            if ops1 ~= nil then
                bestOps = ops1
            end
            meetKey, meetValue, meetG = nil, nil, nil
            allowFrac = true
            if #heap == 0 then
                best = {}
                parent = {}
                parentOp = {}
                heap = {}
                best[nKey] = 0
                heapPush(heap, { x = start, k = nKey, g = 0, f = startH }, less)
            end
        end
        if pops % 16 == 0 then
            local t = os.clock() - clock0
            if t >= nextReport then
                report(false)
                local saveStart = os.clock()
                saveCheckpoint()
                local saveTime = os.clock() - saveStart
                local wait = REPORT_INTERVAL
                if saveTime * 10 > wait then
                    wait = saveTime * 10
                end
                nextReport = (os.clock() - clock0) + wait
            end
        end

        local u, g, uk = item.x, item.g, item.k
        if u == nil then
            u = parseFracKey(uk)
            item.x = u
        end
        if u ~= nil and best[uk] == g then
            consider(u, g)

            local ng = g + 1
            if ng < bestCost then
                for i = 1, #A do
                    local a = A[i]
                    local aL = ALimbs[i]

                    -- 逆向 u -> u-a: 撤销正向 +a
                    relax(addConst(u, -1, a, aL), ng, uk, "+", a)
                    -- 逆向 u -> u+a: 撤销正向 -a
                    relax(addConst(u, 1, a, aL), ng, uk, "-", a)
                    -- 逆向 u -> u/a: 撤销正向 *a
                    relax(divConst(u, a, aL), ng, uk, "*", a)
                    -- 逆向 u -> u*a: 撤销正向 /a
                    relax(mulConst(u, a, aL), ng, uk, "/", a)
                end
            end
        end
    end

    local ops = assemble()
    if ops ~= nil then
        report(true, string.format("[t=%ss] 已证明最优: ", stamp()))
        os.remove(CHECKPOINT_FILE)
        return
    end

    if bestCost > 100000 then
        error(string.format("表达式过长(至少 %d 步), 请检查常数与目标数", bestCost))
    end

    local c, e = fallbackExpression(A, N, hasOne)
    emit(c, e)
    os.remove(CHECKPOINT_FILE)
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
    local fText = valueToString(f)
    io.write("Frobenius: ", fText, "\n")
    io.flush()

    -- 搜索过程自己负责输出: 首个结果立即打印, 之后每 10 秒打印最新结果。
    shortestExpression(A, N, fText)
end

local ok, err = pcall(main)
if not ok then
    io.stderr:write("ERROR: ", tostring(err), "\n")
    os.exit(1)
end

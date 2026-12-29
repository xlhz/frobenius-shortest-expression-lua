--[[
整数表示问题 + 最短算术表达式

运行环境：Lua 5.3 或更高版本（需要 math.type、math.maxinteger、//）

输入格式（控制台依次输入三个常数与 N，共 4 个整数，自动结束；也兼容旧的 q N 格式）：
    a1 a2 a3
    N

含义：
    a1 a2 a3  可选用的三个正整数常数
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

local function shortestExpression(A, N)
    if N == 0 then
        return 0, "0"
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
        return 1, "(0+" .. tostring(N) .. ")"
    end

    if A[#A] == 1 then
        return fallbackExpression(A, N, true)
    end

    local upperBound = hasOne and N or (N + 1)
    local Amax = A[#A]
    local ALimbs = constLimbsList(A)
    local h1Small = makeGrowthHeuristic(Amax)
    local oneStep, twoStep = makeTwoStepSet(A, ALimbs)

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

    local function relax(v, ng, fromKey, symbol, opValue)
        if ng >= upperBound then
            return
        end

        local h = heuristic(v)
        if h >= upperBound - ng then
            return
        end

        local k = valueKey(v)
        local old = best[k]
        if old == nil or ng < old then
            best[k] = ng
            parent[k] = fromKey
            parentOp[k] = { symbol = symbol, value = opValue }
            heapPush(heap, { x = v, k = k, g = ng, f = ng + h }, less)
        end
    end

    local startH = heuristic(N)
    if startH < upperBound then
        best[N] = 0
        heapPush(heap, { x = N, k = N, g = 0, f = startH }, less)
    end

    local optimalCost = nil

    while #heap > 0 do
        local item = heapPop(heap, less)
        local u, g, uk = item.x, item.g, item.k

        if best[uk] == g then
            if type(u) == "number" and u == 0 then
                optimalCost = g
                break
            end

            local ng = g + 1
            if ng < upperBound then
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

    if optimalCost == nil then
        return fallbackExpression(A, N, hasOne)
    end

    -- 由 goal=0 沿 parent 链恢复正向操作序列：0 -> ... -> N。
    local ops = {}
    local state = 0
    local guard = 0
    while state ~= N do
        local op = parentOp[state]
        local p = parent[state]
        if op == nil or p == nil then
            error("表达式恢复失败：父节点记录不完整")
        end
        ops[#ops + 1] = op
        state = p
        guard = guard + 1
        if guard > optimalCost then
            error("表达式恢复失败：父节点链存在环")
        end
    end

    if #ops ~= optimalCost then
        error("表达式恢复失败：恢复的操作数与最短距离不一致")
    end

    return optimalCost, makeExpression(ops)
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
    local first = readNumberLine()
    if first == nil then
        error("输入不能为空：请依次输入三个常数和目标数 N")
    end

    local rawA, N
    if #first == 2 then
        -- 兼容旧格式：第一行 q N，随后 q 个常数。
        local q = first[1]
        N = first[2]
        if q <= 0 then
            error("q 必须大于 0")
        end
        rawA = {}
        while #rawA < q do
            local more = readNumberLine()
            if more == nil then
                error(string.format("输入常数数量不足：声明 q=%d，实际读取 %d 个", q, #rawA))
            end
            for _, value in ipairs(more) do
                rawA[#rawA + 1] = value
            end
        end
        if #rawA ~= q then
            error(string.format("输入常数数量不匹配：声明 q=%d，实际读取 %d 个", q, #rawA))
        end
    else
        -- 新格式：依次输入三个常数与 N，共 4 个整数，输入后自动结束。
        local values = first
        while #values < 4 do
            local more = readNumberLine()
            if more == nil then
                error("输入不足：请依次输入三个常数和目标数 N")
            end
            for _, value in ipairs(more) do
                values[#values + 1] = value
            end
        end
        if #values ~= 4 then
            error("输入格式应为：三个常数 + 目标数 N（共 4 个整数）")
        end
        rawA = { values[1], values[2], values[3] }
        N = values[4]
    end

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
    local steps, expression = shortestExpression(A, N)

    io.write("Frobenius: ", valueToString(f), "\n")
    io.write("Minimum operations: ", tostring(steps), "\n")
    io.write("Expression: ", expression, "\n")
end

local ok, err = pcall(main)
if not ok then
    io.stderr:write("ERROR: ", tostring(err), "\n")
    os.exit(1)
end

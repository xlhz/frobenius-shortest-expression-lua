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
local PROGRESS_ON = false
local PROGRESS_START = 0
local PROGRESS_LAST = 0
local PROGRESS_CALLS = 0

local function progressBegin()
    PROGRESS_ON = true
    PROGRESS_START = os.clock()
    PROGRESS_LAST = PROGRESS_START
    PROGRESS_CALLS = 0
end

local function progressEnd()
    PROGRESS_ON = false
end

local function progressTick(msg)
    if not PROGRESS_ON then
        return
    end
    local now = os.clock()
    if now - PROGRESS_LAST >= 2.0 then
        PROGRESS_LAST = now
        io.stderr:write(string.format("[%6.1fs] %s\n", now - PROGRESS_START, msg))
        io.stderr:flush()
    end
end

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

local function mulLimbsSchoolbook(a, b)
    local res = {}
    for i = 1, #a do
        if PROGRESS_ON and (i % 8192 == 0) then
            progressTick("大整数乘法进行中")
        end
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

local KARATSUBA_THRESHOLD = 32

local function mulLimbs(a, b)
    local na, nb = #a, #b
    if na == 0 or nb == 0 then
        return {}
    end
    if PROGRESS_ON then
        PROGRESS_CALLS = PROGRESS_CALLS + 1
        if PROGRESS_CALLS % 4096 == 0 then
            progressTick(string.format("大整数乘法进行中(长度 %d×%d)", na, nb))
        end
    end
    if na < KARATSUBA_THRESHOLD or nb < KARATSUBA_THRESHOLD
        or na > nb * 2 or nb > na * 2 then
        return mulLimbsSchoolbook(a, b)
    end
    local m = (na >= nb and na or nb) // 2
    local a0, a1, b0, b1
    if na <= m then
        a0, a1 = a, {}
    else
        a0 = table.move(a, 1, m, 1, {})
        a1 = table.move(a, m + 1, na, 1, {})
    end
    if nb <= m then
        b0, b1 = b, {}
    else
        b0 = table.move(b, 1, m, 1, {})
        b1 = table.move(b, m + 1, nb, 1, {})
    end
    local z0 = mulLimbs(a0, b0)
    local z2 = mulLimbs(a1, b1)
    local s1 = addLimbs(a0, a1)
    local s2 = addLimbs(b0, b1)
    local z1 = mulLimbs(s1, s2)
    z1 = subLimbs(z1, z0)
    z1 = subLimbs(z1, z2)

    local res = {}
    local function addShift(arr, shift)
        local i = 1
        local n = #arr
        local carry = 0
        while i <= n or carry > 0 do
            local idx = shift + i
            local sum = (res[idx] or 0) + (arr[i] or 0) + carry
            if sum >= BASE then
                res[idx] = sum - BASE
                carry = 1
            else
                res[idx] = sum
                carry = 0
            end
            i = i + 1
        end
    end
    addShift(z0, 0)
    addShift(z1, m)
    addShift(z2, 2 * m)
    return trimLimbs(res)
end

local function limbsToMachine(l)
    if #l == 0 then
        return 0
    end
    if #l == 1 then
        return l[1]
    end
    if #l == 2 then
        return l[2] * BASE + l[1]
    end
    return nil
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
    if a <= (MAXINT - (BASE - 1)) // BASE then
        local q = {}
        local rem = 0
        for i = #l, 1, -1 do
            local cur = rem * BASE + l[i]
            local qd = cur // a
            q[i] = qd
            rem = cur - qd * a
        end
        return trimLimbs(q), rem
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

local function limbsFromDecimal(s)
    local l = {}
    local i = #s
    while i > 0 do
        local j = i - 6
        if j < 1 then
            j = 1
        end
        l[#l + 1] = tonumber(s:sub(j, i))
        i = j - 1
    end
    return trimLimbs(l)
end

local function limbsToDecimal(l)
    if #l == 0 then
        return "0"
    end
    local chunks = { tostring(l[#l]) }
    for i = #l - 1, 1, -1 do
        chunks[#chunks + 1] = string.format("%07d", l[i])
    end
    return table.concat(chunks)
end

-- 大整数带余除法: a = q * b + r, 0 <= r < b, b > 0
local function divmodLimbs(a, b)
    local c = cmpLimbs(a, b)
    if c < 0 then
        return {}, a
    end
    if c == 0 then
        return { 1 }, {}
    end
    local sa = trySmall(a)
    local sb = trySmall(b)
    if sa ~= nil and sb ~= nil then
        return limbsFromInt(sa // sb), limbsFromInt(sa % sb)
    end
    if #b == 1 then
        local q, rem = divmodBigConst(a, b[1], b)
        return q, rem == 0 and {} or limbsFromInt(rem)
    end

    local nb = #b
    local topB = b[nb] + (nb >= 2 and b[nb - 1] / BASE or 0)
    local q = {}
    local rem = {}
    for i = #a, 1, -1 do
        local cur = { a[i] }
        for j = 1, #rem do
            cur[j + 1] = rem[j]
        end
        trimLimbs(cur)
        if cmpLimbs(cur, b) < 0 then
            rem = cur
            q[i] = 0
        else
            local nc = #cur
            local topC
            if nc > nb then
                topC = cur[nc] * BASE + (cur[nc - 1] or 0)
                    + (cur[nc - 2] or 0) / BASE
            else
                topC = cur[nc] + (cur[nc - 1] or 0) / BASE
                    + (cur[nc - 2] or 0) / (BASE * BASE)
            end
            local qd = math.floor(topC / topB)
            if qd < 0 then
                qd = 0
            elseif qd >= BASE then
                qd = BASE - 1
            end
            local prod = mulLimbs(b, { qd })
            while qd > 0 and cmpLimbs(prod, cur) > 0 do
                qd = qd - 1
                prod = subLimbs(prod, b)
            end
            while true do
                local nextProd = addLimbs(prod, b)
                if cmpLimbs(nextProd, cur) <= 0 then
                    qd = qd + 1
                    prod = nextProd
                else
                    break
                end
            end
            q[i] = qd
            rem = subLimbs(cur, prod)
        end
    end
    return trimLimbs(q), trimLimbs(rem)
end

local function gcdLimbs(a, b)
    trimLimbs(a)
    trimLimbs(b)
    local sa = trySmall(a)
    local sb = trySmall(b)
    if sa ~= nil and sb ~= nil then
        local x, y = sa, sb
        while y ~= 0 do
            x, y = y, x % y
        end
        return limbsFromInt(x)
    end
    while #b > 0 do
        local q, r = divmodLimbs(a, b)
        a, b = b, r
    end
    return a
end

local function powLimbs(base, exp)
    if exp == 0 then
        return { 1 }
    end
    if #base == 0 then
        return {}
    end
    local res = { 1 }
    local cur = base
    local e = exp
    local totalBits, step = 0, 0
    if PROGRESS_ON then
        local t = exp
        while t > 0 do
            totalBits = totalBits + 1
            t = t // 2
        end
    end
    while e > 0 do
        step = step + 1
        if e % 2 == 1 then
            res = mulLimbs(res, cur)
        end
        e = e // 2
        if e > 0 then
            cur = mulLimbs(cur, cur)
        end
        if PROGRESS_ON then
            io.stderr:write(string.format(
                "[%6.1fs] 幂计算 %d/%d 步完成, 当前结果约 %d 组 limbs\n",
                os.clock() - PROGRESS_START, step, totalBits, #res))
            io.stderr:flush()
        end
    end
    return res
end

local function bigModSmall(l, m)
    local s = trySmall(l)
    if s ~= nil then
        return s % m
    end
    local q, rem = divmodBigConst(l, m, limbsFromInt(m))
    return rem
end

-- ---------------------------------------------------------------------------
-- 精确有理数: {neg, num=limb数组, den=limb数组}, den 恒 >= 1 且约分
-- ---------------------------------------------------------------------------

local function signedAddLimbs(negA, a, negB, b)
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

local function isOneLimbs(l)
    return #l == 1 and l[1] == 1
end

local function gcdInt(a, b)
    while b ~= 0 do
        a, b = b, a % b
    end
    return a
end

local function normalizeRat(neg, num, den)
    trimLimbs(num)
    trimLimbs(den)
    if #num == 0 then
        return { neg = false, num = {}, den = { 1 } }
    end
    if #den == 0 then
        den = { 1 }
    end
    local si = trySmall(num)
    local sj = trySmall(den)
    if si ~= nil and sj ~= nil then
        local x, y = si, sj
        while y ~= 0 do
            x, y = y, x % y
        end
        if x > 1 then
            si = si // x
            sj = sj // x
        end
        return { neg = neg, num = limbsFromInt(si), den = limbsFromInt(sj) }
    end
    local g = gcdLimbs(num, den)
    if not (#g == 1 and g[1] == 1) then
        local q1 = divmodLimbs(num, g)
        local q2 = divmodLimbs(den, g)
        num, den = q1, q2
    end
    return { neg = neg, num = num, den = den }
end

local function ratKey(f)
    local num, den = f.num, f.den
    if #num == 1 and #den == 1 then
        return (f.neg and "-" or "") .. num[1] .. "/" .. den[1]
    end
    local numKey = #num == 0 and "0" or table.concat(num, ",")
    return (f.neg and "-" or "") .. numKey .. "/" .. table.concat(den, ",")
end

local function ratIsZero(f)
    return #f.num == 0
end

local function ratCmp(a, b)
    if ratIsZero(a) then
        if ratIsZero(b) then
            return 0
        end
        return b.neg and 1 or -1
    end
    if ratIsZero(b) then
        return a.neg and -1 or 1
    end
    if a.neg ~= b.neg then
        return a.neg and -1 or 1
    end
    local c = cmpLimbs(mulLimbs(a.num, b.den), mulLimbs(b.num, a.den))
    if a.neg then
        return -c
    end
    return c
end

local function ratEquals(a, b)
    return ratCmp(a, b) == 0
end

local function ratNeg(a)
    if ratIsZero(a) then
        return a
    end
    return { neg = not a.neg, num = a.num, den = a.den }
end

local function ratAdd(a, b)
    local an = mulLimbs(a.num, b.den)
    local bn = mulLimbs(b.num, a.den)
    local den = mulLimbs(a.den, b.den)
    local neg, num = signedAddLimbs(a.neg, an, b.neg, bn)
    return normalizeRat(neg, num, den)
end

local function ratSub(a, b)
    return ratAdd(a, ratNeg(b))
end

local function ratMul(a, b)
    if ratIsZero(a) or ratIsZero(b) then
        return { neg = false, num = {}, den = { 1 } }
    end
    local neg = a.neg ~= b.neg
    local num = mulLimbs(a.num, b.num)
    local den = mulLimbs(a.den, b.den)
    return normalizeRat(neg, num, den)
end

local function ratDiv(a, b)
    if ratIsZero(b) then
        error("表达式中出现除以 0")
    end
    if ratIsZero(a) then
        return { neg = false, num = {}, den = { 1 } }
    end
    local neg = a.neg ~= b.neg
    local num = mulLimbs(a.num, b.den)
    local den = mulLimbs(a.den, b.num)
    return normalizeRat(neg, num, den)
end

local function ratInverse(a)
    return ratDiv({ neg = false, num = { 1 }, den = { 1 } }, a)
end

local function ratToString(a)
    local num = limbsToDecimal(a.num)
    local den = limbsToDecimal(a.den)
    if a.neg and #a.num > 0 then
        num = "-" .. num
    end
    if #a.den == 1 and a.den[1] == 1 then
        return num
    end
    return num .. "/" .. den
end

local MAX_POW_DIGITS = 1200000
local HUGE_CONFIRMED = {}
local PY_POW_MIN_DIGITS = 20000

local function confirmHuge(warning, key)
    key = key or "pow"
    if HUGE_CONFIRMED[key] then
        return true
    end
    io.stderr:write("警告: ", warning, "\n")
    io.stderr:write("输入 y 确认继续, 其他任意输入取消: ")
    io.stderr:flush()
    local line = io.read("*l")
    if line ~= nil and line:lower():match("^%s*y") then
        HUGE_CONFIRMED[key] = true
        return true
    end
    io.stdout:flush()
    io.stderr:write("已取消.\n")
    io.stderr:flush()
    os.exit(0)
end

local function findPyHelper()
    local a0 = (arg and arg[0]) or ""
    local dir = a0:match("^(.*[\\/])") or ""
    local cands = {}
    if dir ~= "" then
        cands[#cands + 1] = dir .. "bigpow.py"
    end
    cands[#cands + 1] = "bigpow.py"
    for _, p in ipairs(cands) do
        local f = io.open(p, "rb")
        if f then
            f:close()
            return p
        end
    end
    return nil
end

local function pythonPower(numLimbs, denLimbs, expStr)
    if type(io.popen) ~= "function" then
        return nil
    end
    local helper = findPyHelper()
    if not helper then
        return nil
    end
    local numStr = limbsToDecimal(numLimbs)
    local denStr = (#denLimbs == 1 and denLimbs[1] == 1) and "1" or limbsToDecimal(denLimbs)
    local inPath = os.tmpname()
    local outPath = os.tmpname()
    local fh = io.open(inPath, "wb")
    if not fh then
        return nil
    end
    fh:write(numStr, "\n", denStr, "\n", expStr, "\n")
    fh:close()
    local numRes, denRes
    for _, py in ipairs({ "python", "python3" }) do
        local cmd = string.format('%s "%s" "%s" "%s"', py, helper, inPath, outPath)
        local okp, pf = pcall(io.popen, cmd, "r")
        if okp and pf then
            pf:read("*a")
            pf:close()
            local rf = io.open(outPath, "rb")
            if rf then
                local out = rf:read("*a")
                rf:close()
                if out and #out > 0 then
                    local nl = out:find("\n", 1, true)
                    if nl then
                        local ns = out:sub(1, nl - 1)
                        local rest = out:sub(nl + 1)
                        local nl2 = rest:find("\n", 1, true)
                        local ds = nl2 and rest:sub(1, nl2 - 1) or rest
                        if #ns > 0 and #ds > 0 then
                            numRes = limbsFromDecimal(ns)
                            denRes = limbsFromDecimal(ds)
                            break
                        end
                    end
                end
            end
        end
    end
    os.remove(inPath)
    os.remove(outPath)
    if not numRes then
        return nil
    end
    return numRes, denRes
end

local function powLimbsBigExp(base, expLimbs)
    local e = { table.unpack(expLimbs) }
    local res = { 1 }
    local cur = base
    local step = 0
    while #e > 0 do
        step = step + 1
        local bit = e[1] % 2
        if bit == 1 then
            res = mulLimbs(res, cur)
        end
        e = divmodBigConst(e, 2, { 2 })
        if #e > 0 then
            cur = mulLimbs(cur, cur)
        end
        if PROGRESS_ON and (step <= 16 or step % 64 == 0) then
            io.stderr:write(string.format(
                "[%6.1fs] 幂计算第 %d 位完成, 当前结果约 %d 组 limbs\n",
                os.clock() - PROGRESS_START, step, #res))
            io.stderr:flush()
        end
    end
    return res
end

local function limbsLog10(l)
    if #l == 0 then
        return nil
    end
    local n = #l
    local v = l[n]
    if n >= 2 then
        v = v + l[n - 1] / BASE
    end
    if n >= 3 then
        v = v + l[n - 2] / (BASE * BASE)
    end
    return (n - 1) * 7 + math.log(v, 10)
end

local function limbDigitsCount(l)
    if #l == 0 then
        return 1
    end
    return (#l - 1) * 7 + #tostring(l[#l])
end

local function pow10Limbs(e)
    local q, r = e // 7, e % 7
    local l = {}
    for i = 1, q do
        l[i] = 0
    end
    l[q + 1] = 10 ^ r
    return l
end

local function powCompareSmall(base, n, target)
    local p = 1
    for _ = 1, n do
        if base > target // p then
            return 1
        end
        p = p * base
    end
    if p == target then
        return 0
    end
    return p < target and -1 or 1
end

local function nthRootSmall(a, n)
    if n > 63 then
        return nil
    end
    local g = math.floor(a ^ (1.0 / n))
    if g < 1 then
        g = 1
    end
    local c = powCompareSmall(g, n, a)
    while c > 0 do
        g = g - 1
        c = powCompareSmall(g, n, a)
    end
    while true do
        local nc = powCompareSmall(g + 1, n, a)
        if nc <= 0 then
            g = g + 1
            c = nc
        else
            break
        end
    end
    if c == 0 then
        return g
    end
    return nil
end

local function smallExactRoot(cur, n)
    if cur < 2 or n < 2 then
        return nil
    end
    local r = math.floor(cur ^ (1.0 / n))
    for cand = r - 1, r + 2 do
        if cand >= 2 and powCompareSmall(cand, n, cur) == 0 then
            return cand
        end
    end
    return nil
end

local function comparePowLimbs(base, n, target)
    local res = { 1 }
    local cur = base
    local e = n
    while e > 0 do
        if e % 2 == 1 then
            res = mulLimbs(res, cur)
            if cmpLimbs(res, target) > 0 then
                return 1
            end
        end
        e = e // 2
        if e > 0 then
            cur = mulLimbs(cur, cur)
            if cmpLimbs(cur, target) > 0 then
                return 1
            end
        end
    end
    return cmpLimbs(res, target)
end

local nthFilterMods = { 64, 63, 65, 11, 13, 17 }
local nthFilterCache = {}

local function nthPassFilter(a, n)
    local cache = nthFilterCache[n]
    if cache == nil then
        cache = {}
        for mi = 1, #nthFilterMods do
            local m = nthFilterMods[mi]
            local set = {}
            for r = 0, m - 1 do
                local v, b, e = 1, r % m, n
                while e > 0 do
                    if e % 2 == 1 then
                        v = (v * b) % m
                    end
                    b = (b * b) % m
                    e = e // 2
                end
                set[v] = true
            end
            cache[mi] = { m = m, set = set }
        end
        nthFilterCache[n] = cache
    end
    for mi = 1, #cache do
        local it = cache[mi]
        if not it.set[bigModSmall(a, it.m)] then
            return false
        end
    end
    return true
end

local function nthRootExact(a, n)
    if #a == 0 then
        return {}
    end
    if #a == 1 and a[1] == 1 then
        return { 1 }
    end
    local sa = trySmall(a)
    if sa ~= nil then
        local r = nthRootSmall(sa, n)
        if r == nil then
            return nil
        end
        return limbsFromInt(r)
    end
    if n > 4 * limbDigitsCount(a) then
        return nil
    end
    if not nthPassFilter(a, n) then
        return nil
    end
    local logA = limbsLog10(a)
    local logR = logA / n
    local digitsR = math.floor(logR) + 1
    if digitsR <= 14 then
        local intPart = math.floor(logR)
        local g = math.floor(10 ^ (logR - intPart) * 10 ^ intPart)
        for delta = -4, 4 do
            local cand = g + delta
            if cand >= 2 and comparePowLimbs(limbsFromInt(cand), n, a) == 0 then
                return limbsFromInt(cand)
            end
        end
        return nil
    end
    local r = pow10Limbs(math.ceil(logR))
    local rn1 = limbsFromInt(n - 1)
    for _ = 1, 300 do
        local q = divmodLimbs(a, powLimbs(r, n - 1))
        local nr = addLimbs(mulLimbs(rn1, r), q)
        local qn = divmodLimbs(nr, limbsFromInt(n))
        if cmpLimbs(qn, r) >= 0 then
            break
        end
        r = qn
    end
    if comparePowLimbs(r, n, a) == 0 then
        return r
    end
    for adj = 1, 3 do
        local cand = subLimbs(r, limbsFromInt(adj))
        if #cand == 0 then
            break
        end
        if comparePowLimbs(cand, n, a) == 0 then
            return cand
        end
    end
    return nil
end

local function ratPow(base, expRat)
    if #expRat.den ~= 1 or expRat.den[1] ~= 1 then
        error("指数必须是整数")
    end
    if #expRat.num == 0 then
        if ratIsZero(base) then
            error("0 的 0 次幂无定义")
        end
        return { neg = false, num = { 1 }, den = { 1 } }
    end
    if ratIsZero(base) then
        if expRat.neg then
            error("0 不能取负指数")
        end
        return { neg = false, num = {}, den = { 1 } }
    end
    if expRat.neg then
        base = ratInverse(base)
    end
    local isNegExp = expRat.neg
    local expMagnitude = expRat.num
    if cmpLimbs(base.num, base.den) == 0 then
        local odd = expMagnitude[1] % 2 == 1
        local neg = base.neg and odd
        return { neg = neg, num = { 1 }, den = { 1 } }
    end
    local lnum = limbsLog10(base.num) or 0
    local lden = limbsLog10(base.den) or 0
    local baseLog = lnum > lden and lnum or lden
    local e = trySmall(expMagnitude)
    if e == nil then
        local extra = findPyHelper() and ", 将优先调用 Python 加速" or ""
        confirmHuge("指数为超大整数, 幂结果位数不可估量, 继续可能耗尽内存/时间" .. extra, "pow")
        local t0 = os.clock()
        local numPy, denPy = pythonPower(base.num, base.den, limbsToDecimal(expMagnitude))
        if numPy then
            local neg = base.neg and (expMagnitude[1] % 2 == 1)
            io.stderr:write(string.format("Python 加速完成, 耗时 %.2fs\n", os.clock() - t0))
            io.stderr:flush()
            return { neg = neg, num = numPy, den = denPy }
        end
        progressBegin()
        io.stderr:write("开始计算超大指数幂(每 2 秒心跳, 每 64 位报告一次进度)...\n")
        io.stderr:flush()
        local num = powLimbsBigExp(base.num, expMagnitude)
        local den = (#base.den == 1 and base.den[1] == 1)
            and { 1 } or powLimbsBigExp(base.den, expMagnitude)
        progressEnd()
        io.stderr:write(string.format("幂计算完成, 总耗时 %.1fs\n", os.clock() - PROGRESS_START))
        io.stderr:flush()
        local neg = base.neg and (expMagnitude[1] % 2 == 1)
        return normalizeRat(neg, num, den)
    end
    local estDigits = e * baseLog
    local isBig = estDigits > MAX_POW_DIGITS
    if isBig then
        local extra = findPyHelper() and ", 将优先调用 Python 加速" or ""
        confirmHuge(string.format(
            "幂运算结果约 %d 位十进制数(超过保护上限 %d 位), 继续可能耗时很长/占用大量内存%s",
            math.floor(estDigits) + 1, MAX_POW_DIGITS, extra), "pow")
    end
    if estDigits >= PY_POW_MIN_DIGITS then
        local t0 = os.clock()
        local numPy, denPy = pythonPower(base.num, base.den, tostring(e))
        if numPy then
            local neg = base.neg and (e % 2 == 1)
            io.stderr:write(string.format("Python 加速完成, 耗时 %.2fs\n", os.clock() - t0))
            io.stderr:flush()
            return { neg = neg, num = numPy, den = denPy }
        end
    end
    if isBig then
        progressBegin()
        io.stderr:write(string.format(
            "开始计算幂: 预计结果约 %d 位, 指数二进制约 %d 步(每 2 秒心跳)...\n",
            math.floor(estDigits) + 1, math.floor(math.log(e, 2)) + 1))
        io.stderr:flush()
    end
    local num = powLimbs(base.num, e)
    local den = (#base.den == 1 and base.den[1] == 1) and { 1 } or powLimbs(base.den, e)
    if isBig then
        progressEnd()
        io.stderr:write(string.format("幂计算完成, 总耗时 %.1fs\n", os.clock() - PROGRESS_START))
        io.stderr:flush()
    end
    local neg = base.neg and (e % 2 == 1)
    return normalizeRat(neg, num, den)
end

-- 支持 + - * / ^ 与括号、一元负号的精确有理数表达式求值。
local function evalExpression(token)
    local pos = 1
    local len = #token
    local function err(msg)
        error("表达式无效: " .. token .. " (" .. msg .. ")")
    end
    local parseExpr, parseTerm, parseUnary, parsePower, parsePrimary

    parsePrimary = function()
        if pos > len then
            err("表达式不完整")
        end
        local c = token:sub(pos, pos)
        if c == "(" then
            pos = pos + 1
            local v = parseExpr()
            if pos > len or token:sub(pos, pos) ~= ")" then
                err("缺少右括号")
            end
            pos = pos + 1
            return v
        end
        local start = pos
        while pos <= len and token:sub(pos, pos):match("%d") do
            pos = pos + 1
        end
        if pos == start then
            err("无法识别的字符 '" .. c .. "'")
        end
        return normalizeRat(false, limbsFromDecimal(token:sub(start, pos - 1)), { 1 })
    end

    parsePower = function()
        local v = parsePrimary()
        if pos <= len and token:sub(pos, pos) == "^" then
            pos = pos + 1
            local e = parseUnary()
            v = ratPow(v, e)
        end
        return v
    end

    parseUnary = function()
        if pos <= len then
            local c = token:sub(pos, pos)
            if c == "-" then
                pos = pos + 1
                return ratNeg(parseUnary())
            elseif c == "+" then
                pos = pos + 1
                return parseUnary()
            end
        end
        return parsePower()
    end

    parseTerm = function()
        local v = parseUnary()
        while pos <= len do
            local c = token:sub(pos, pos)
            if c == "*" then
                pos = pos + 1
                v = ratMul(v, parseUnary())
            elseif c == "/" then
                pos = pos + 1
                v = ratDiv(v, parseUnary())
            else
                break
            end
        end
        return v
    end

    parseExpr = function()
        local v = parseTerm()
        while pos <= len do
            local c = token:sub(pos, pos)
            if c == "+" then
                pos = pos + 1
                v = ratAdd(v, parseTerm())
            elseif c == "-" then
                pos = pos + 1
                v = ratSub(v, parseTerm())
            else
                break
            end
        end
        return v
    end

    local v = parseExpr()
    if pos <= len then
        err("无法识别的字符 '" .. token:sub(pos, pos) .. "'")
    end
    return v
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

local function valueToLimbs(v)
    if type(v) == "number" then
        return limbsFromInt(v)
    end
    return v.limbs
end

local function addValueLimbs(v, bLimbs)
    if type(v) == "number" then
        local s = trySmall(bLimbs)
        if s ~= nil and v <= MAXINT - s then
            return v + s
        end
        return makeValue(addLimbs(limbsFromInt(v), bLimbs))
    end
    return makeValue(addLimbs(v.limbs, bLimbs))
end

local function subValueLimbs(v, bLimbs)
    if type(v) == "number" then
        local s = trySmall(bLimbs)
        if s ~= nil and v >= s then
            return v - s
        end
        return makeValue(subLimbs(limbsFromInt(v), bLimbs))
    end
    return makeValue(subLimbs(v.limbs, bLimbs))
end

local FROBENIUS_CAP = 1000000

-- 有理数常数的 Frobenius: 通分到整数半群, 求最大的不可表示非负整数; 无有限答案输出 -1。
local function frobenius(A)
    local L = { 1 }
    for i = 1, #A do
        local den = A[i].den
        local g = gcdLimbs(L, den)
        local q = divmodLimbs(L, g)
        L = mulLimbs(q, den)
    end

    local P = {}
    for i = 1, #A do
        local mult = divmodLimbs(L, A[i].den)
        P[i] = mulLimbs(A[i].num, mult)
    end

    local g = P[1]
    for i = 2, #P do
        g = gcdLimbs(g, P[i])
    end
    local d = gcdLimbs(g, L)
    if cmpLimbs(d, g) ~= 0 then
        return -1
    end

    local L2 = divmodLimbs(L, g)
    local Q = {}
    for i = 1, #P do
        Q[i] = divmodLimbs(P[i], g)
    end

    local qmin = Q[1]
    for i = 2, #Q do
        if cmpLimbs(Q[i], qmin) < 0 then
            qmin = Q[i]
        end
    end
    if #qmin == 1 and qmin[1] == 1 then
        return -1
    end
    local m0 = trySmall(qmin)
    if m0 == nil or m0 > FROBENIUS_CAP then
        io.stderr:write("Frobenius 余数图规模过大(最小通分常数超过上限), 已跳过并输出 -1\n")
        io.stderr:flush()
        return -1
    end

    local residue = {}
    for i = 1, #Q do
        residue[i] = bigModSmall(Q[i], m0)
    end

    local dist = { [0] = 0 }
    local heap = {}
    local function less(x, y)
        local c = cmpValue(x.d, y.d)
        if c ~= 0 then
            return c < 0
        end
        return x.r < y.r
    end
    heapPush(heap, { r = 0, d = 0 }, less)

    while #heap > 0 do
        local item = heapPop(heap, less)
        local r, dVal = item.r, item.d
        if dist[r] == dVal then
            for i = 1, #Q do
                local am = residue[i]
                if am ~= 0 then
                    local nr
                    if r >= m0 - am then
                        nr = r - (m0 - am)
                    else
                        nr = r + am
                    end
                    local nd = addValueLimbs(dVal, Q[i])
                    local old = dist[nr]
                    if old == nil or cmpValue(nd, old) < 0 then
                        dist[nr] = nd
                        heapPush(heap, { r = nr, d = nd }, less)
                    end
                end
            end
        end
    end

    if #L2 == 1 and L2[1] == 1 then
        local maxD = nil
        for r = 1, m0 - 1 do
            local dv = dist[r]
            if dv == nil then
                return -1
            end
            if maxD == nil or cmpValue(dv, maxD) > 0 then
                maxD = dv
            end
        end
        if maxD == nil then
            return -1
        end
        return subValueLimbs(maxD, limbsFromInt(m0))
    end

    local r0 = bigModSmall(L2, m0)
    local qcache = {}
    local bestX = nil
    for c = 0, m0 - 1 do
        local r = (r0 * c) % m0
        local dv = dist[r]
        if dv ~= nil and not (type(dv) == "number" and dv == 0) then
            local q = qcache[r]
            if q == nil then
                local dl = valueToLimbs(dv)
                if #dl == 0 then
                    q = {}
                else
                    local dm1 = subLimbs(dl, { 1 })
                    q = divmodLimbs(dm1, L2)
                end
                qcache[r] = q
            end
            if #q > 0 then
                local cand = nil
                local qs = trySmall(q)
                if qs ~= nil then
                    if qs >= c then
                        cand = limbsFromInt(qs - ((qs - c) % m0))
                    end
                elseif #q > 1 or (q[1] or 0) >= c then
                    local diff = subLimbs(q, limbsFromInt(c))
                    local rem = bigModSmall(diff, m0)
                    cand = subLimbs(q, limbsFromInt(rem))
                end
                if cand ~= nil and #cand > 0 then
                    if bestX == nil or cmpLimbs(cand, bestX) > 0 then
                        bestX = cand
                    end
                end
            end
        end
    end
    if bestX == nil then
        return -1
    end
    return makeValue(bestX)
end

-- ---------------------------------------------------------------------------
-- Part II：最短算术表达式
-- 反向建图 + A*。
-- ---------------------------------------------------------------------------

local function makeExpression(ops, tokens)
    local parts = { "0" }
    local leftParens = 0
    local topPrec = 3

    for i = 1, #ops do
        local op = ops[i]
        local prec = (op.symbol == "*" or op.symbol == "/") and 2
            or (op.symbol == "^" and 3 or 1)
        local needParen = prec > topPrec
        if i > 1 and prec == 3 and topPrec == 3 then
            needParen = true
        end
        if needParen then
            leftParens = leftParens + 1
            parts[#parts + 1] = ")"
        end
        parts[#parts + 1] = op.symbol
        parts[#parts + 1] = tokens[op.cidx]
        topPrec = prec
    end

    return string.rep("(", leftParens) .. table.concat(parts)
end

local function fallbackOps(A, N, hasOne, oneIdx)
    if #N.den ~= 1 or N.den[1] ~= 1 then
        return nil, nil
    end
    local mag = trySmall(N.num)
    if mag == nil or mag > 1000000 then
        return nil, nil
    end
    local cidx = hasOne and oneIdx or 1
    local isOneConst = hasOne and #A[oneIdx].num == 1 and A[oneIdx].num[1] == 1
        and #A[oneIdx].den == 1 and A[oneIdx].den[1] == 1
    local ops = {}
    local sym = N.neg and "-" or "+"
    if isOneConst then
        for i = 1, mag do
            ops[i] = { symbol = sym, cidx = cidx }
        end
        return mag, ops
    end
    for i = 1, mag do
        ops[i] = { symbol = sym, cidx = cidx }
    end
    ops[mag + 1] = { symbol = "/", cidx = cidx }
    return mag + 1, ops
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

local function makeForwardTable(consts, cap)
    local avals = {}
    local seenA = {}
    for i = 1, #consts do
        local a = consts[i].val
        if a <= cap and not seenA[a] then
            seenA[a] = true
            avals[#avals + 1] = a
        end
    end
    local na = #avals
    local distF = { [0] = 0 }
    local queue = { 0 }
    local head, tail = 1, 1
    while head <= tail do
        local x = queue[head]
        head = head + 1
        local d = distF[x] + 1
        local lim = x > 0 and (cap // x) or 0
        for i = 1, na do
            local a = avals[i]
            local y = x + a
            if y <= cap and distF[y] == nil then
                distF[y] = d
                tail = tail + 1
                queue[tail] = y
            end
            if x >= a then
                y = x - a
                if distF[y] == nil then
                    distF[y] = d
                    tail = tail + 1
                    queue[tail] = y
                end
            end
            if x > 0 then
                if a > 1 and x % a == 0 then
                    y = x // a
                    if distF[y] == nil then
                        distF[y] = d
                        tail = tail + 1
                        queue[tail] = y
                    end
                end
                if a <= lim then
                    y = x * a
                    if distF[y] == nil then
                        distF[y] = d
                        tail = tail + 1
                        queue[tail] = y
                    end
                end
                if x > 1 and a >= 2 and a <= 20 then
                    local p = x
                    local ok = true
                    for _ = 2, a do
                        if p > cap // x then
                            ok = false
                            break
                        end
                        p = p * x
                    end
                    if ok and distF[p] == nil then
                        distF[p] = d
                        tail = tail + 1
                        queue[tail] = p
                    end
                end
            end
        end
    end
    return distF
end

-- 按前向表回溯出 0 -> target 的正向操作序列。
local function forwardPathFromTable(distF, consts, target, cap)
    local total = distF[target]
    if total == nil then
        return nil
    end
    local back = {}
    local cur = target
    while cur ~= 0 do
        local d = distF[cur]
        local picked = nil
        for i = 1, #consts do
            local a = consts[i].val
            local cidx = consts[i].cidx
            if cur >= a and distF[cur - a] == d - 1 then
                picked = { symbol = "+", cidx = cidx }
                cur = cur - a
                break
            end
            if cur <= cap - a and distF[cur + a] == d - 1 then
                picked = { symbol = "-", cidx = cidx }
                cur = cur + a
                break
            end
            if a > 1 and cur % a == 0 and distF[cur // a] == d - 1 then
                picked = { symbol = "*", cidx = cidx }
                cur = cur // a
                break
            end
            if cur > 0 and a <= cap // cur and distF[cur * a] == d - 1 then
                picked = { symbol = "/", cidx = cidx }
                cur = cur * a
                break
            end
            if a >= 2 and a <= 20 and cur >= 2 then
                local r = smallExactRoot(cur, a)
                if r ~= nil and distF[r] == d - 1 then
                    picked = { symbol = "^", cidx = cidx }
                    cur = r
                    break
                end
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
local function makeDigitTable(consts)
    local U = consts[#consts].val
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
        for i = 1, #consts do
            local a = consts[i].val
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
-- N 为大整数 limb 数组(非负); digitConsts 为可用于基数分解与余数构造的正整数常数。
local function buildByRadix(digitConsts, A, Nlimbs, distD, digitCap)
    local function digitOps(r)
        if r == 0 then
            return {}
        end
        local total = distD[r]
        if total == nil then
            return nil
        end
        local back = {}
        local cur = r
        while cur ~= 0 do
            local d = distD[cur]
            local picked = nil
            for i = 1, #digitConsts do
                local a = digitConsts[i].val
                local cidx = digitConsts[i].cidx
                if a <= digitCap then
                    if cur >= a and distD[cur - a] == d - 1 then
                        picked = { symbol = "+", cidx = cidx }
                        cur = cur - a
                        break
                    end
                    if cur + a <= digitCap and distD[cur + a] == d - 1 then
                        picked = { symbol = "-", cidx = cidx }
                        cur = cur + a
                        break
                    end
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

    local memoCost = {}
    local memoOps = {}
    local building = {}
    local nodes = 0

    local function build(xl)
        if #xl == 0 then
            return 0, {}
        end
        local key = table.concat(xl, ",")
        local cached = memoCost[key]
        if cached ~= nil then
            return cached, memoOps[key]
        end
        if building[key] then
            return nil, nil
        end
        nodes = nodes + 1
        if nodes > 200000 then
            return nil, nil
        end
        building[key] = true

        local bestCost, bestOps = nil, nil
        for i = 1, #A do
            local e = A[i]
            if #e.den == 1 and e.den[1] == 1 and cmpLimbs(e.num, xl) == 0 then
                bestCost, bestOps = 1, { { symbol = "+", cidx = i } }
                break
            end
        end

        local xs = trySmall(xl)
        if bestCost == nil and xs ~= nil and xs <= digitCap then
            local ops = digitOps(xs)
            if ops ~= nil then
                bestCost, bestOps = #ops, ops
            end
        end

        if bestCost == nil then
            for bi = 1, #digitConsts do
                local base = digitConsts[bi]
                local b = base.val
                if b > 1 then
                    local qs1, rs1, qs2, rs2
                    local ql1, ql2
                    if xs ~= nil then
                        qs1 = xs // b
                        rs1 = xs - qs1 * b
                        qs2 = qs1 + 1
                        rs2 = b - rs1
                    else
                        local ql, rem = divmodBigConst(xl, b, limbsFromInt(b))
                        ql1 = ql
                        rs1 = rem
                        ql2 = addLimbs(ql, { 1 })
                        rs2 = b - rem
                    end
                    for cand = 1, 2 do
                        local qs, ql, r, negRem
                        if cand == 1 then
                            qs, ql, r, negRem = qs1, ql1, rs1, false
                        else
                            qs, ql, r, negRem = qs2, ql2, rs2, true
                        end
                        local lessX
                        if qs ~= nil then
                            lessX = qs < xs
                        else
                            lessX = cmpLimbs(ql, xl) < 0
                        end
                        if lessX and r <= digitCap then
                            local subCost, subOps
                            if qs ~= nil then
                                if qs == 0 then
                                    subCost, subOps = 0, {}
                                else
                                    subCost, subOps = build(limbsFromInt(qs))
                                end
                            else
                                subCost, subOps = build(ql)
                            end
                            local rOps = digitOps(r)
                            if subCost ~= nil and rOps ~= nil then
                                local cost = subCost + 1 + #rOps
                                if bestCost == nil or cost < bestCost then
                                    local ops = {}
                                    for j = 1, #subOps do
                                        ops[#ops + 1] = subOps[j]
                                    end
                                    ops[#ops + 1] = { symbol = "*", cidx = base.cidx }
                                    for j = 1, #rOps do
                                        local op = rOps[j]
                                        if negRem then
                                            ops[#ops + 1] = {
                                                symbol = (op.symbol == "+" and "-" or "+"),
                                                cidx = op.cidx,
                                            }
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

        building[key] = nil
        memoCost[key] = bestCost
        memoOps[key] = bestOps
        return bestCost, bestOps
    end

    return build(Nlimbs)
end

local function shortestExpression(A, N, fText)
    local tokens = {}
    for i = 1, #A do
        local e = A[i]
        tokens[i] = e.isExpr and ("[" .. e.text .. "]") or e.text
    end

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

    local function logAbs(f)
        local ln = limbsLog10(f.num)
        if ln == nil then
            return nil
        end
        local ld = limbsLog10(f.den) or 0
        return ln - ld
    end
    local MAX_PRACTICAL_STEPS = 20000

    if N.lazyHuge then
        local logN = N.digits - 1
        local cmaxLog, maxMLog = 0, 0
        for i = 1, #A do
            local lg = logAbs(A[i]) or 0
            if lg > cmaxLog then
                cmaxLog = lg
            end
            local ml = math.abs(lg)
            if ml > maxMLog then
                maxMLog = ml
            end
        end
        local lb = 0
        if maxMLog >= 0.30102 and logN > cmaxLog then
            lb = math.floor((logN - cmaxLog) / maxMLog)
        end
        if lb > MAX_PRACTICAL_STEPS then
            confirmHuge(string.format(
                "目标约 %d 位十进制数, 搜索步数下界约 %d 步(超过保护上限 %d 步), 继续可能耗时极长",
                N.digits, lb, MAX_PRACTICAL_STEPS), "search")
        end
        error(string.format("目标数值过大(约 %d 位十进制数), 无法继续搜索", N.digits))
    end

    if ratIsZero(N) then
        emit(0, "0")
        return
    end

    local hasOne, oneIdx = false, nil
    local equalIdx = nil
    for i = 1, #A do
        local e = A[i]
        if e.isOne and not hasOne then
            hasOne = true
            oneIdx = i
        end
        if equalIdx == nil and ratEquals(e, N) then
            equalIdx = i
        end
    end

    if equalIdx ~= nil then
        emit(1, "(0+" .. tokens[equalIdx] .. ")")
        return
    end

    do
        local logN = logAbs(N)
        if logN ~= nil and logN > 0 then
            local cmaxLog, maxMLog = 0, 0
            for i = 1, #A do
                local lg = logAbs(A[i]) or 0
                if lg > cmaxLog then
                    cmaxLog = lg
                end
                local ml = math.abs(lg)
                if ml > maxMLog then
                    maxMLog = ml
                end
            end
            if maxMLog >= 0.30102 and logN > cmaxLog then
                local lb = math.floor((logN - cmaxLog) / maxMLog)
                if lb > MAX_PRACTICAL_STEPS then
                    confirmHuge(string.format(
                        "目标搜索步数下界约 %d 步(超过保护上限 %d 步), 继续搜索可能耗时极长",
                        lb, MAX_PRACTICAL_STEPS), "search")
                end
            end
        end
    end

    if #A == 1 and A[1].isOne then
        local c, ops = fallbackOps(A, N, true, 1)
        if c ~= nil then
            emit(c, makeExpression(ops, tokens))
            return
        end
        if #N.den ~= 1 or N.den[1] ~= 1 then
            error("无解: 仅用常数 1 只能得到整数")
        end
        error("表达式过长(超过 1000000 步)")
    end

    -- 分母素因子必要条件: 目标约分分母的素因子必须都出现在常数乘积中。
    do
        local reach = { 1 }
        for i = 1, #A do
            reach = mulLimbs(reach, A[i].num)
            reach = mulLimbs(reach, A[i].den)
        end
        local d = { table.unpack(N.den) }
        local guard = 0
        while not (#d == 1 and d[1] == 1) do
            local g = gcdLimbs(d, reach)
            if #g == 1 and g[1] == 1 then
                error("无解: 目标分母含无法由常数生成的素因子")
            end
            d = divmodLimbs(d, g)
            guard = guard + 1
            if guard > 4096 then
                break
            end
        end
        if not (#d == 1 and d[1] == 1) then
            error("无解: 目标分母含无法由常数生成的素因子")
        end
    end

    local targetLog = logAbs(N)
    local targetDigits = targetLog ~= nil and math.max(1, math.floor(targetLog) + 1) or 1
    local bigInit = targetDigits > 20000 or (#N.num + #N.den > 2000)
    local initT0 = os.clock()
    local function initMsg(msg)
        if bigInit then
            io.stderr:write(string.format("[初始化 %.2fs] %s\n", os.clock() - initT0, msg))
            io.stderr:flush()
        end
    end
    if bigInit then
        initMsg(string.format("超大目标(约 %d 位), 开始构建前向表; 搜索空间极大, 后续每 2 秒输出运算心跳",
            targetDigits))
    end

    local forwardConsts = {}
    local digitConsts = {}
    for i = 1, #A do
        local e = A[i]
        if e.isInteger then
            local v = trySmall(e.num)
            if v ~= nil then
                if v <= FORWARD_CAP then
                    forwardConsts[#forwardConsts + 1] = { val = v, cidx = i }
                end
                if v <= 2500000 then
                    digitConsts[#digitConsts + 1] = { val = v, cidx = i }
                end
            end
        end
    end

    local distF = makeForwardTable(forwardConsts, FORWARD_CAP)
    local distD, digitCap = { [0] = 0 }, 0
    if #digitConsts > 0 then
        distD, digitCap = makeDigitTable(digitConsts)
    end
    initMsg("前向表与数字表就绪, 计算初始上界与缩放搜索")

    local start = N
    local nKey = ratKey(start)

    -- -----------------------------------------------------------------------
    -- 有理数状态: 值 = (neg ? -1 : 1) * num / den, num、den 为非负 limb 数组,
    -- 空数组表示 0, den 恒 >= 1 且约分。
    -- -----------------------------------------------------------------------

    local function fracKey(f)
        local k = f.key
        if k ~= nil then
            return k
        end
        k = ratKey(f)
        f.key = k
        return k
    end

    local function addConst(f, sign, c)
        if #c.den == 1 and c.den[1] == 1 then
            if #f.den == 1 and f.den[1] == 1 and c.smallInt ~= nil
                and c.smallInt <= 1000000000000000 then
                local v = limbsToMachine(f.num)
                if v ~= nil then
                    if f.neg then
                        v = -v
                    end
                    local rv = sign < 0 and (v - c.smallInt) or (v + c.smallInt)
                    if rv == 0 then
                        return { neg = false, num = {}, den = { 1 } }
                    end
                    return {
                        neg = rv < 0,
                        num = limbsFromInt(rv < 0 and -rv or rv),
                        den = f.den,
                    }
                end
            end
            local cnd = mulLimbs(c.num, f.den)
            local neg, num = signedAddLimbs(f.neg, f.num, sign < 0, cnd)
            if #num == 0 then
                return { neg = false, num = {}, den = { 1 } }
            end
            return { neg = neg, num = num, den = f.den }
        end
        local g = gcdLimbs(f.den, c.den)
        local fd, cd = f.den, c.den
        if not isOneLimbs(g) then
            fd = divmodLimbs(fd, g)
            cd = divmodLimbs(cd, g)
        end
        local fnd = mulLimbs(f.num, cd)
        local cnd = mulLimbs(c.num, fd)
        local den = mulLimbs(fd, c.den)
        local neg, num = signedAddLimbs(f.neg, fnd, sign < 0, cnd)
        return normalizeRat(neg, num, den)
    end

    local function mulConst(f, c)
        if #f.num == 0 then
            return f
        end
        local neg = f.neg ~= c.neg
        if #c.den == 1 and c.den[1] == 1 then
            if c.smallInt ~= nil then
                if c.smallInt == 1 then
                    return f
                end
                if #f.den == 1 and f.den[1] == 1 then
                    local v = limbsToMachine(f.num)
                    if v ~= nil and v <= MAXINT // c.smallInt then
                        local rv = v * c.smallInt
                        return {
                            neg = neg,
                            num = limbsFromInt(rv),
                            den = f.den,
                        }
                    end
                end
                local g = gcdInt(c.smallInt, bigModSmall(f.den, c.smallInt))
                if g == 1 then
                    return { neg = neg, num = mulLimbs(f.num, c.num), den = f.den }
                end
                local qden = divmodBigConst(f.den, g, limbsFromInt(g))
                return {
                    neg = neg,
                    num = mulLimbs(f.num, limbsFromInt(c.smallInt // g)),
                    den = qden,
                }
            end
            local g = gcdLimbs(f.den, c.num)
            if isOneLimbs(g) then
                return { neg = neg, num = mulLimbs(f.num, c.num), den = f.den }
            end
            return {
                neg = neg,
                num = mulLimbs(f.num, divmodLimbs(c.num, g)),
                den = divmodLimbs(f.den, g),
            }
        end
        local g1 = gcdLimbs(f.num, c.den)
        local g2 = gcdLimbs(f.den, c.num)
        local a, b, cn, cd = f.num, f.den, c.num, c.den
        if not isOneLimbs(g1) then
            a = divmodLimbs(a, g1)
            cd = divmodLimbs(cd, g1)
        end
        if not isOneLimbs(g2) then
            b = divmodLimbs(b, g2)
            cn = divmodLimbs(cn, g2)
        end
        return { neg = neg, num = mulLimbs(a, cn), den = mulLimbs(b, cd) }
    end

    local integerMode = true
    for i = 1, #A do
        if not A[i].isInteger then
            integerMode = false
            break
        end
    end
    if #N.den ~= 1 or N.den[1] ~= 1 then
        integerMode = false
    end

    -- (num/den) / c; 整数阶段要求整除, 有理数阶段总是允许
    local allowFrac = not integerMode
    local function divConst(f, c)
        if #f.num == 0 then
            return f
        end
        local neg = f.neg ~= c.neg
        if not allowFrac then
            if #f.den ~= 1 or f.den[1] ~= 1
                or #c.den ~= 1 or c.den[1] ~= 1 then
                return nil
            end
            if c.smallInt ~= nil then
                local v = limbsToMachine(f.num)
                if v ~= nil then
                    if v % c.smallInt ~= 0 then
                        return nil
                    end
                    return { neg = neg, num = limbsFromInt(v // c.smallInt), den = { 1 } }
                end
            end
            local q
            if c.smallInt ~= nil then
                local ql, remInt = divmodBigConst(f.num, c.smallInt, c.num)
                if remInt ~= 0 then
                    return nil
                end
                q = ql
            else
                local rem
                q, rem = divmodLimbs(f.num, c.num)
                if #rem ~= 0 then
                    return nil
                end
            end
            return { neg = neg, num = q, den = { 1 } }
        end
        if ratIsZero(c) then
            return nil
        end
        if #c.den == 1 and c.den[1] == 1 then
            local fdenOne = #f.den == 1 and f.den[1] == 1
            if c.smallInt ~= nil then
                local g = gcdInt(c.smallInt, bigModSmall(f.num, c.smallInt))
                if g == 1 then
                    return {
                        neg = neg,
                        num = f.num,
                        den = fdenOne and c.num or mulLimbs(f.den, c.num),
                    }
                end
                return {
                    neg = neg,
                    num = divmodBigConst(f.num, g, limbsFromInt(g)),
                    den = fdenOne and limbsFromInt(c.smallInt // g)
                        or mulLimbs(f.den, limbsFromInt(c.smallInt // g)),
                }
            end
            local gg = gcdLimbs(f.num, c.num)
            if isOneLimbs(gg) then
                return {
                    neg = neg,
                    num = f.num,
                    den = fdenOne and c.num or mulLimbs(f.den, c.num),
                }
            end
            local cdiv = divmodLimbs(c.num, gg)
            return {
                neg = neg,
                num = divmodLimbs(f.num, gg),
                den = fdenOne and cdiv or mulLimbs(f.den, cdiv),
            }
        end
        local g1 = gcdLimbs(f.num, c.num)
        local g2 = gcdLimbs(f.den, c.den)
        local a, b, cn, cd = f.num, f.den, c.num, c.den
        if not isOneLimbs(g1) then
            a = divmodLimbs(a, g1)
            cn = divmodLimbs(cn, g1)
        end
        if not isOneLimbs(g2) then
            b = divmodLimbs(b, g2)
            cd = divmodLimbs(cd, g2)
        end
        return { neg = neg, num = mulLimbs(a, cd), den = mulLimbs(b, cn) }
    end

    -- -----------------------------------------------------------------------
    -- 初始上界
    -- -----------------------------------------------------------------------

    local cap = FORWARD_CAP
    local bestCost = math.huge
    local bestOps = nil
    local meetKey, meetValue, meetG = nil, nil, nil
    local parent, parentOp = {}, {}
    local best = {}
    local buckets = {}
    local bucketMin = nil
    local heapCount = 0
    local stateCount = 0
    local pops = 0
    local seqCounter = 0

    local function queuePush(item)
        local f = item.f
        local b = buckets[f]
        if b == nil then
            b = {}
            buckets[f] = b
        end
        b[#b + 1] = item
        heapCount = heapCount + 1
        if bucketMin == nil or f < bucketMin then
            bucketMin = f
        end
    end

    local function queuePop()
        if heapCount == 0 then
            return nil
        end
        local m = bucketMin
        local b = buckets[m]
        while b == nil do
            buckets[m] = nil
            m = m + 1
            b = buckets[m]
        end
        local n = #b
        local item = b[n]
        b[n] = nil
        heapCount = heapCount - 1
        if n == 1 then
            buckets[m] = nil
        end
        bucketMin = m
        return item
    end

    local function queueClear()
        buckets = {}
        bucketMin = nil
        heapCount = 0
    end

    if not N.neg and #N.den == 1 and N.den[1] == 1 then
        local v = trySmall(N.num)
        if v ~= nil and distF[v] ~= nil then
            local ops = forwardPathFromTable(distF, forwardConsts, v, cap)
            if ops ~= nil then
                bestCost = distF[v]
                bestOps = ops
            end
        end
        if #digitConsts > 0 then
            local rc, rops = buildByRadix(digitConsts, A, N.num, distD, digitCap)
            if rc ~= nil and rc < bestCost then
                bestCost, bestOps = rc, rops
            end
        end
    end

    do
        local fc, fops = fallbackOps(A, N, hasOne, oneIdx)
        if fc ~= nil and fc < bestCost then
            bestCost, bestOps = fc, fops
        end
    end

    -- 从目标用乘法/除法缩放搜索, 尝试落入前向表的小整数, 得到初始上界。
    if #start.num + #start.den <= 20000 then
    do
        local inverted = { ["+"] = "-", ["-"] = "+", ["*"] = "/", ["/"] = "*" }
        local visited = { [nKey] = true }
        local queue = { { f = start, depth = 0, ops = {} } }
        local head = 1
        local expansions = 0
        local maxDepth = 4
        while head <= #queue do
            local cur = queue[head]
            head = head + 1
            local f = cur.f
            if not f.neg and #f.num > 0 and #f.den == 1 and f.den[1] == 1 then
                local v = trySmall(f.num)
                if v ~= nil and distF[v] ~= nil then
                    local total = cur.depth + distF[v]
                    if total < bestCost then
                        local buildOps = forwardPathFromTable(distF, forwardConsts, v, cap)
                        if buildOps ~= nil then
                            local ops = {}
                            for j = 1, #buildOps do
                                ops[#ops + 1] = buildOps[j]
                            end
                            for j = #cur.ops, 1, -1 do
                                local op = cur.ops[j]
                                ops[#ops + 1] = { symbol = inverted[op.symbol], cidx = op.cidx }
                            end
                            if #ops == total then
                                bestCost, bestOps = total, ops
                            end
                        end
                    end
                end
            end
            if cur.depth < maxDepth and expansions < 40000 then
                expansions = expansions + 1
                for i = 1, #A do
                    local c = A[i]
                    for k = 1, 2 do
                        local nf, sym
                        if k == 1 then
                            nf = mulConst(f, c)
                            sym = "*"
                        else
                            if #f.num == 0 then
                                nf = f
                            else
                                nf = normalizeRat(f.neg ~= c.neg,
                                    mulLimbs(f.num, c.den), mulLimbs(f.den, c.num))
                            end
                            sym = "/"
                        end
                        if nf ~= nil then
                            local nk = ratKey(nf)
                            if not visited[nk] then
                                visited[nk] = true
                                local nops = {}
                                for j = 1, #cur.ops do
                                    nops[j] = cur.ops[j]
                                end
                                nops[#nops + 1] = { symbol = sym, cidx = i }
                                queue[#queue + 1] = {
                                    f = nf,
                                    depth = cur.depth + 1,
                                    ops = nops,
                                }
                            end
                        end
                    end
                end
            end
        end
    end
    end

    local function consider(f, g)
        if #f.den ~= 1 or f.den[1] ~= 1 then
            return
        end
        local v = trySmall(f.num)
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
    initMsg(string.format("初始上界计算完成 (当前最好 %s 步), 准备启发式",
        tostring(bestCost)))

    if bestCost ~= math.huge and bestCost > 1000000 then
        error(string.format("表达式过长(至少 %d 步), 请检查常数与目标数", bestCost))
    end

    -- 容许启发: 每步 |x| <= |x| * M + cmax 的累积上界。
    local cmax = A[#A]
    local M = nil
    for i = 1, #A do
        local c = A[i]
        local inv = normalizeRat(false, c.den, c.num)
        local cand = ratCmp(c, inv) >= 0 and c or inv
        if M == nil or ratCmp(cand, M) > 0 then
            M = cand
        end
    end
    local expLimit = math.max(64, 4 * targetDigits)
    local hasExpOp, expValMax, expHuge = false, nil, false
    for i = 1, #A do
        local e = A[i]
        if e.isInteger and e.smallInt ~= nil
            and e.smallInt > 1 and e.smallInt <= expLimit then
            hasExpOp = true
            if expValMax == nil or e.smallInt > expValMax then
                expValMax = e.smallInt
            end
        end
    end
    local oneVal = { neg = false, num = { 1 }, den = { 1 } }
    local useLogFormula = ratCmp(M, oneVal) > 0
    local logM = logAbs(M)
    local logCmax = logAbs(cmax)
    local logMminus1 = useLogFormula and logAbs(ratSub(M, oneVal)) or nil
    local EXACT_H_MAX = 1024
    local logBound, logBoundMax = {}, 0
    local LOG_SLACK = 1e-7
    local function ensureLogBound(k)
        while logBoundMax < k do
            local i = logBoundMax + 1
            local val
            if i == 1 then
                val = logCmax
            else
                local p = logBound[i - 1]
                local t1 = p + logM
                local t2 = math.max(p, logCmax) + 0.3010299956639812
                local t3 = 0
                if p > 0 then
                    if expHuge then
                        t3 = 1e300
                    else
                        local prod = p * expValMax
                        t3 = prod > 1e300 and 1e300 or prod
                    end
                end
                val = math.max(t1, t2, t3)
            end
            logBound[i] = val + LOG_SLACK
            logBoundMax = i
        end
    end
    local bound = { [0] = { neg = false, num = {}, den = { 1 } } }
    local boundLog = {}
    local maxBound = 0
    local function ensureBound(k)
        while maxBound < k do
            maxBound = maxBound + 1
            local prev = bound[maxBound - 1]
            local byMul = ratMul(prev, M)
            local byAdd = ratAdd(prev, cmax)
            local b = ratCmp(byMul, byAdd) >= 0 and byMul or byAdd
            bound[maxBound] = b
            boundLog[maxBound] = logAbs(b)
        end
    end
    local function boundGE(f, k)
        local b = bound[k]
        return cmpLimbs(mulLimbs(f.num, b.den), mulLimbs(b.num, f.den)) <= 0
    end
    local function heuristic(f)
        if #f.num == 0 then
            return 0
        end
        local lf = logAbs(f)
        if hasExpOp then
            local function leLog(k)
                ensureLogBound(k)
                return lf <= logBound[k] + 1e-9
            end
            local hi = 1
            while not leLog(hi) do
                if bestCost ~= math.huge and hi >= bestCost then
                    return bestCost
                end
                hi = hi * 2
            end
            if hi == 1 then
                return 1
            end
            local lo, right = 1, hi
            while lo < right do
                local mid = (lo + right) // 2
                if leLog(mid) then
                    right = mid
                else
                    lo = mid + 1
                end
            end
            return lo
        end
        if useLogFormula then
            local x = (lf - logCmax + logMminus1) / logM
            if x > EXACT_H_MAX then
                local k = math.floor(x - 1e-6)
                if k < 1 then
                    k = 1
                end
                if bestCost ~= math.huge and k >= bestCost then
                    return bestCost
                end
                return k
            end
        end
        ensureBound(1)
        local function le(k)
            local diff = lf - boundLog[k]
            if diff < -1e-7 then
                return true
            end
            if diff > 1e-7 then
                return false
            end
            return boundGE(f, k)
        end
        local hi = 1
        while not le(hi) do
            if bestCost ~= math.huge and hi >= bestCost then
                return bestCost
            end
            hi = hi * 2
            ensureBound(hi)
        end
        if hi == 1 then
            return 1
        end
        local lo, right = 1, hi
        while lo < right do
            local mid = (lo + right) // 2
            if le(mid) then
                right = mid
            else
                lo = mid + 1
            end
        end
        return lo
    end

    local function growthCutLog(k)
        if hasExpOp then
            ensureLogBound(k)
            return logBound[k]
        end
        ensureBound(k)
        return boundLog[k]
    end

    local function relax(v, ng, fromKey, symbol, cidx)
        if v == nil or ng >= bestCost then
            return
        end

        local h = heuristic(v)
        if ng + h >= bestCost then
            return
        end
        local k = fracKey(v)
        local old = best[k]
        if old ~= nil and ng >= old then
            return
        end
        if old == nil then
            stateCount = stateCount + 1
        end
        best[k] = ng
        parent[k] = fromKey
        parentOp[k] = { symbol = symbol, cidx = cidx }
        seqCounter = seqCounter + 1
        queuePush({ x = v, k = k, g = ng, f = ng + h, seq = seqCounter })
    end

    -- -----------------------------------------------------------------------
    -- 结果渲染与周期输出
    -- -----------------------------------------------------------------------

    local function assemble()
        if meetValue ~= nil and meetG + distF[meetValue] == bestCost then
            local fwd = forwardPathFromTable(distF, forwardConsts, meetValue, cap)
            if fwd ~= nil and #fwd == distF[meetValue] then
                local ops = {}
                local negMeet = meetKey:sub(1, 1) == "-"
                for i = 1, #fwd do
                    local op = fwd[i]
                    if negMeet and (op.symbol == "+" or op.symbol == "-") then
                        ops[#ops + 1] = {
                            symbol = op.symbol == "+" and "-" or "+",
                            cidx = op.cidx,
                        }
                    else
                        ops[#ops + 1] = op
                    end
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
        return makeExpression(ops, tokens)
    end

    local clock0 = os.clock()
    local nextReport = 1.0
    local reportedCost = nil
    local REPORT_BASE = 10.0
    local PHASE1_POPS = 300000

    local function limbsDigits(l)
        if #l == 0 then
            return 1
        end
        return (#l - 1) * 7 + #tostring(l[#l])
    end
    local digitCount = math.max(limbsDigits(N.num), limbsDigits(N.den))
    for i = 1, #A do
        digitCount = math.max(digitCount, limbsDigits(A[i].num), limbsDigits(A[i].den))
    end

    local function stamp()
        return string.format("%.1f", os.clock() - clock0)
    end

    local function adaptiveWait(saveTime)
        local wDigits = REPORT_BASE * math.max(1, digitCount / 10)
        local wStates = REPORT_BASE * math.max(1, math.floor(math.log(stateCount + 1, 10)))
        local wSave = math.max(REPORT_BASE, saveTime * 10)
        return math.max(wDigits, wStates, wSave)
    end

    local nextSave = adaptiveWait(0)

    -- 首次输出用标准三行格式, 之后每次带上时间戳与是否改进。
    local function report(isFinal, finalTag)
        local expr = render()
        if reportedCost == nil then
            if expr ~= nil then
                io.write("Minimum operations: ", tostring(bestCost), "\n")
                io.write("Expression: ", expr, "\n")
                reportedCost = bestCost
            elseif bestCost == math.huge then
                io.write(string.format("[t=%ss] 搜索中... 状态 %d, 待扩展 %d, 已扩展 %d\n",
                    stamp(), stateCount, heapCount, pops))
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
            io.write(string.format("[t=%ss] Minimum operations: %d (改进, 状态 %d, 待扩展 %d, 已扩展 %d)\n",
                stamp(), bestCost, stateCount, heapCount, pops))
            if expr ~= nil then
                io.write("Expression: ", expr, "\n")
            end
            reportedCost = bestCost
        elseif bestCost == math.huge then
            io.write(string.format("[t=%ss] 搜索中... 状态 %d, 待扩展 %d, 已扩展 %d\n",
                stamp(), stateCount, heapCount, pops))
        else
            io.write(string.format("[t=%ss] 仍未改进: %d 步 (状态 %d, 待扩展 %d, 已扩展 %d)\n",
                stamp(), bestCost, stateCount, heapCount, pops))
        end
        io.flush()
        writeAnswer(bestCost, expr)
    end

    -- -----------------------------------------------------------------------
    -- 断点续传: 周期保存, 启动时自动恢复
    -- -----------------------------------------------------------------------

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

        local version = nextLine()
        if version ~= "v4" then
            return fail("版本不是 v4(搜索规则已加入幂运算, 旧检查点失效)")
        end
        local isV3 = true
        local opLookup = {}
        for i = 1, #A do
            opLookup[A[i].text] = i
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
            if hf[2 + i] ~= A[i].text then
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
        local savedCost
        if mf[2] == "inf" then
            savedCost = math.huge
        else
            savedCost = tonumber(mf[2])
        end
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
                if of[1] == "" then
                    return fail("操作格式错误")
                end
                local cidx
                if isV3 then
                    cidx = tonumber(of[2])
                else
                    cidx = opLookup[of[2]]
                end
                if cidx == nil or cidx < 1 or cidx > #A or cidx % 1 ~= 0 then
                    return fail("操作常数无效")
                end
                savedOps[i] = { symbol = of[1], cidx = cidx }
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
                local cidx
                if isV3 then
                    cidx = tonumber(f[5])
                else
                    cidx = opLookup[f[5]]
                end
                if cidx == nil or cidx < 1 or cidx > #A or cidx % 1 ~= 0 then
                    return fail("状态操作常数无效")
                end
                rparentOp[k] = { symbol = f[4], cidx = cidx }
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
            rheap[i] = { k = k, g = g, f = fv, seq = i }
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
        queueClear()
        for i = 1, #rheap do
            queuePush(rheap[i])
        end
        stateCount = bcount
        allowFrac = savedFrac
        pops = savedPops
        seqCounter = hcount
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

        w("v4\n")
        local head = { "A", tostring(#A) }
        for i = 1, #A do
            head[#head + 1] = A[i].text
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
                w(op.symbol, "\t", tostring(op.cidx), "\n")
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
                op ~= nil and tostring(op.cidx) or "", "\n")
        end
        w("heap\t", tostring(heapCount), "\n")
        for _, b in pairs(buckets) do
            for j = 1, #b do
                if werr ~= nil then
                    break
                end
                local item = b[j]
                w(item.k, "\t", tostring(item.g), "\t", tostring(item.f), "\n")
            end
            if werr ~= nil then
                break
            end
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

    local seenOps = {}
    local searchOps = {}
    for i = 1, #A do
        local c = A[i]
        local ck = ratKey(c)
        if not seenOps[ck] then
            seenOps[ck] = true
            local canExp = c.isInteger and c.smallInt ~= nil
                and c.smallInt > 1 and c.smallInt <= expLimit
            local expVal, expHuge, expParity = nil, false, 0
            if canExp then
                expParity = c.num[1] % 2
                expVal = c.smallInt
            end
            searchOps[#searchOps + 1] = {
                c = c,
                cidx = i,
                logc = logAbs(c),
                canExp = canExp,
                expVal = expVal,
                expHuge = expHuge,
                expParity = expParity,
            }
        end
    end

    local function rootConst(f, op)
        if #f.num == 0 then
            return nil
        end
        local absOne = #f.num == 1 and f.num[1] == 1
            and #f.den == 1 and f.den[1] == 1
        if op.expVal == nil then
            if not absOne then
                return nil
            end
            if not f.neg or op.expParity == 1 then
                return f
            end
            return nil
        end
        local n = op.expVal
        if f.neg and n % 2 == 0 then
            return nil
        end
        if absOne then
            return f
        end
        if n > 4 * math.max(limbDigitsCount(f.num), limbDigitsCount(f.den)) then
            return nil
        end
        local rn = nthRootExact(f.num, n)
        if rn == nil then
            return nil
        end
        local rd = nthRootExact(f.den, n)
        if rd == nil then
            return nil
        end
        return { neg = f.neg, num = rn, den = rd }
    end

    local restored = loadCheckpoint()
    initMsg("计算起点启发值")
    local startH = heuristic(start)
    if not restored and nKey ~= nil and startH < bestCost then
        best[nKey] = 0
        stateCount = stateCount + 1
        seqCounter = seqCounter + 1
        queuePush({ x = start, k = nKey, g = 0, f = startH, seq = seqCounter })
    end
    writeAnswer(bestCost, render())
    if bigInit then
        initMsg(string.format("初始化完成, 起点启发 h=%s, 待扩展 %d, 开始 A* 搜索",
            tostring(startH), heapCount))
        progressBegin()
    end
    local lastBigMsg = os.clock()

    while heapCount > 0 do
        local item = queuePop()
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
            if heapCount == 0 then
                best = {}
                parent = {}
                parentOp = {}
                queueClear()
                best[nKey] = 0
                stateCount = 1
                seqCounter = seqCounter + 1
                queuePush({ x = start, k = nKey, g = 0, f = startH, seq = seqCounter })
            end
        end
        if pops % 16 == 0 then
            local t = os.clock() - clock0
            if t >= nextReport then
                report(false)
                nextReport = (os.clock() - clock0) + 10.0
            end
            if t >= nextSave then
                local saveStart = os.clock()
                saveCheckpoint()
                local saveTime = os.clock() - saveStart
                nextSave = (os.clock() - clock0) + adaptiveWait(saveTime)
            end
        end

        local u, g, uk = item.x, item.g, item.k
        if u == nil then
            u = parseFracKey(uk)
            item.x = u
        end
        if u ~= nil and best[uk] == g then
            consider(u, g)
            if bigInit then
                local now = os.clock()
                if pops == 1 or now - lastBigMsg >= 1.0 then
                    lastBigMsg = now
                    io.stderr:write(string.format(
                        "[搜索 %.1fs] 扩展第 %d 步: 状态约 %d limbs, g=%d, f=%.0f, 待扩展 %d\n",
                        now - clock0, pops, #u.num + #u.den, g, item.f, heapCount))
                    io.stderr:flush()
                end
            end

            local ng = g + 1
            if ng < bestCost then
                local budget = bestCost - ng
                local logU = logAbs(u)
                local cutLog = nil
                if bestCost ~= math.huge and budget >= 2 and logU ~= nil then
                    if hasExpOp then
                        if budget - 1 <= 1000000 then
                            cutLog = growthCutLog(budget - 1)
                        end
                    elseif budget - 1 <= EXACT_H_MAX then
                        cutLog = growthCutLog(budget - 1)
                    end
                end
                local absU = nil
                if #u.den == 1 and u.den[1] == 1 then
                    absU = limbsToMachine(u.num)
                end
                for oi = 1, #searchOps do
                    local op = searchOps[oi]
                    local c = op.c
                    local i = op.cidx
                    local skipAdd = false
                    if cutLog ~= nil and logU ~= nil then
                        if absU ~= nil and c.smallInt ~= nil then
                            local diff = absU - c.smallInt
                            if diff < 0 then
                                diff = -diff
                            end
                            if diff > 0 and math.log(diff, 10) > cutLog + 1e-7 then
                                skipAdd = true
                            end
                        elseif (logU - op.logc >= 2.0)
                            and (logU - 0.02 > cutLog + 1e-7) then
                            skipAdd = true
                        end
                    end
                    if not skipAdd then
                        -- 逆向 u -> u-c: 撤销正向 +c
                        relax(addConst(u, -1, c), ng, uk, "+", i)
                        -- 逆向 u -> u+c: 撤销正向 -c
                        relax(addConst(u, 1, c), ng, uk, "-", i)
                    end
                    if not c.isOne then
                        -- 逆向 u -> u/c: 撤销正向 *c
                        if not (cutLog ~= nil and logU ~= nil
                            and logU - op.logc > cutLog + 1e-7) then
                            relax(divConst(u, c), ng, uk, "*", i)
                        end
                        -- 逆向 u -> u*c: 撤销正向 /c
                        if not (cutLog ~= nil and logU ~= nil
                            and logU + op.logc > cutLog + 1e-7) then
                            relax(mulConst(u, c), ng, uk, "/", i)
                        end
                    end
                    if op.canExp and #u.num > 0 then
                        local okRoot = true
                        if cutLog ~= nil and logU ~= nil then
                            local childLog = 0
                            if op.expVal ~= nil then
                                childLog = logU / op.expVal
                            end
                            if childLog > cutLog + 1e-7 then
                                okRoot = false
                            end
                        end
                        if okRoot then
                            -- 逆向求幂根: 撤销正向 x^c
                            relax(rootConst(u, op), ng, uk, "^", i)
                        end
                    end
                end
            end
        end
    end

    if bigInit then
        progressEnd()
    end
    local ops = assemble()
    if ops ~= nil then
        report(true, string.format("[t=%ss] 已证明最优: ", stamp()))
        os.remove(CHECKPOINT_FILE)
        return
    end

    if ops == nil then
        local fc, fops = fallbackOps(A, N, hasOne, oneIdx)
        if fc ~= nil and fops ~= nil then
            emit(fc, makeExpression(fops, tokens))
            os.remove(CHECKPOINT_FILE)
            return
        end
        error("无解: 搜索空间已耗尽")
    end
    report(true, string.format("[t=%ss] 已证明最优: ", stamp()))
    os.remove(CHECKPOINT_FILE)
end

-- ---------------------------------------------------------------------------
-- 输入输出
-- ---------------------------------------------------------------------------

local function parseInput()
    local tokensIn = {}
    local function ensure(count, message)
        while #tokensIn < count do
            local line = io.read("*l")
            if line == nil then
                error(message)
            end
            for tok in line:gmatch("%S+") do
                tokensIn[#tokensIn + 1] = tok
            end
        end
    end

    ensure(1, "输入不能为空：请依次输入 m、m 个常数和目标数 N")
    local mTok = tokensIn[1]
    if not mTok:match("^%d+$") then
        error("常数个数 m 必须是正整数: " .. mTok)
    end
    local m = tonumber(mTok)
    if m == nil or m <= 0 then
        error("常数个数 m 必须大于 0")
    end

    ensure(m + 2, string.format("输入不足：声明 m=%d，需要 m 个常数和目标数 N", m))
    if #tokensIn ~= m + 2 then
        error(string.format("输入个数不匹配：声明 m=%d，应输入 %d 项，实际输入 %d 项",
            m, m + 2, #tokensIn))
    end

    local evalCache = {}
    local function getVal(tok)
        local cached = evalCache[tok]
        if cached ~= nil then
            return true, cached
        end
        local ok, val = pcall(evalExpression, tok)
        if ok then
            evalCache[tok] = val
        end
        return ok, val
    end

    local raw = {}
    for i = 1, m do
        local tok = tokensIn[1 + i]
        local isExpr = not tok:match("^%d+$")
        local okEval, val = getVal(tok)
        if not okEval then
            if type(val) == "table" and val.pow_too_large then
                error(string.format("常数 '%s' 数值过大: 约 %d 位十进制数, 超过上限 %d 位",
                    tok, val.digits, val.limit))
            end
            error("常数 '" .. tok .. "' 求值失败: " .. tostring(val))
        end
        if ratIsZero(val) or val.neg then
            error("常数 '" .. tok .. "' 必须是正有理数")
        end
        local text
        if isExpr then
            text = tok
        else
            text = limbsToDecimal(val.num)
        end
        raw[#raw + 1] = { rat = val, text = text, isExpr = isExpr, order = #raw + 1 }
    end

    local nTok = tokensIn[m + 2]
    local okN, Nval = getVal(nTok)
    if not okN then
        if type(Nval) == "table" and Nval.pow_too_large then
            Nval = { lazyHuge = true, digits = Nval.digits, text = nTok }
        else
            error("目标 N '" .. nTok .. "' 求值失败: " .. tostring(Nval))
        end
    end

    table.sort(raw, function(x, y)
        local c = ratCmp(x.rat, y.rat)
        if c ~= 0 then
            return c < 0
        end
        return x.order < y.order
    end)

    local A = {}
    for _, item in ipairs(raw) do
        local v = item.rat
        if #A == 0 or not ratEquals(A[#A], v) then
            local e = {
                neg = false,
                num = v.num,
                den = v.den,
                text = item.text,
                isExpr = item.isExpr,
            }
            e.isInteger = (#e.den == 1 and e.den[1] == 1)
            if e.isInteger then
                e.smallInt = trySmall(e.num)
            end
            e.isOne = (#e.num == 1 and e.num[1] == 1 and #e.den == 1 and e.den[1] == 1)
            A[#A + 1] = e
        end
    end

    return A, Nval
end

local function main()
    local A, N = parseInput()

    local f = frobenius(A)
    local fText = valueToString(f)
    io.write("Frobenius: ", fText, "\n")
    io.flush()

    -- 搜索过程自己负责输出: 首个结果立即打印, 之后按数量级自适应间隔打印最新结果。
    shortestExpression(A, N, fText)
end

local ok, err = pcall(main)
if not ok then
    io.stderr:write("ERROR: ", tostring(err), "\n")
    os.exit(1)
end

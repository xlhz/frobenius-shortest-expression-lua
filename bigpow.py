import decimal
import math
import sys
import time

try:
    sys.set_int_max_str_digits(0)
except Exception:
    pass


def estimate_precision(base_s, exp):
    if base_s == "1":
        return 1
    n = len(base_s)
    if n <= 15:
        lg = math.log10(int(base_s))
    else:
        lead = int(base_s[:16])
        lg = (n - 16) + math.log10(lead / 10.0 ** 15)
    return int(math.ceil(exp * lg)) + 30


def decimal_pow_str(base_s, exp, label, min_prec=0):
    if base_s == "1" or exp == 0:
        return "1"
    prec = max(estimate_precision(base_s, exp), min_prec)
    t0 = time.time()
    with decimal.localcontext() as ctx:
        ctx.prec = prec
        ctx.Emax = decimal.MAX_EMAX
        ctx.Emin = decimal.MIN_EMIN
        base = decimal.Decimal(base_s)
        res = base ** exp
        t1 = time.time()
        s = format(res, "f")
        t2 = time.time()
    if len(s) >= prec:
        print(f"[py] {label}: 精度不足, 重算 prec={prec * 2}", file=sys.stderr, flush=True)
        return decimal_pow_str(base_s, exp, label, prec * 2 + 10)
    print(
        f"[py] {label}: libmpdec/NTT 幂 {t1 - t0:.2f}s, 十进制 {t2 - t1:.2f}s, 约 {len(s)} 位",
        file=sys.stderr,
        flush=True,
    )
    return s


def main():
    if len(sys.argv) < 3:
        print("usage: bigpow.py <in> <out>", file=sys.stderr)
        return 2
    in_path, out_path = sys.argv[1], sys.argv[2]
    with open(in_path, "r", encoding="utf-8") as f:
        lines = f.read().splitlines()
    if len(lines) < 3:
        return 2
    num_s, den_s, exp_s = lines[0], lines[1], lines[2]
    exp = int(exp_s)
    t0 = time.time()
    print(
        f"[py] 开始幂计算: 底数约 {len(num_s)} 位, 指数约 {len(exp_s)} 位, 使用 decimal NTT 算法",
        file=sys.stderr,
        flush=True,
    )
    num_res = decimal_pow_str(num_s, exp, "分子")
    if den_s == "1":
        den_res = "1"
    else:
        den_res = decimal_pow_str(den_s, exp, "分母")
    with open(out_path, "w", encoding="utf-8") as f:
        f.write(num_res)
        f.write("\n")
        f.write(den_res)
        f.write("\n")
    print(f"[py] 总耗时 {time.time() - t0:.2f}s", file=sys.stderr, flush=True)
    return 0


if __name__ == "__main__":
    sys.exit(main())

import os
import sys
import time
import multiprocessing

try:
    sys.set_int_max_str_digits(0)
except Exception:
    pass


def _pow_part(task):
    base, exp = task
    return pow(base, exp)


def _use_gmpy2():
    try:
        import gmpy2
        return gmpy2.mpz
    except Exception:
        return None


def big_pow(base, exp, label):
    mpz = _use_gmpy2()
    if mpz is not None:
        print(f"[py] {label}: 使用 gmpy2/GMP 原生加速", file=sys.stderr, flush=True)
        return int(mpz(base) ** exp)
    envk = os.environ.get("BIGPOW_WORKERS", "1")
    try:
        workers = int(envk)
    except Exception:
        workers = 1
    if workers > 1 and exp > 100000:
        k = min(workers, 8)
        q, r = divmod(exp, k)
        exps = [q + (1 if i < r else 0) for i in range(k)]
        print(f"[py] {label}: 使用 {k} 进程并行分段 + CPython 原生大整数", file=sys.stderr, flush=True)
        try:
            ctx = multiprocessing.get_context("spawn")
            with ctx.Pool(processes=k) as pool:
                parts = pool.map(_pow_part, [(base, ei) for ei in exps])
            while len(parts) > 1:
                nxt = []
                i = 0
                while i < len(parts):
                    if i + 1 < len(parts):
                        nxt.append(parts[i] * parts[i + 1])
                    else:
                        nxt.append(parts[i])
                    i += 2
                parts = nxt
            return parts[0]
        except Exception as e:
            print(f"[py] {label}: 并行失败, 回退单进程: {e}", file=sys.stderr, flush=True)
    return pow(base, exp)


def main():
    if len(sys.argv) < 3:
        print("usage: bigpow.py <in> <out>", file=sys.stderr)
        return 2
    in_path, out_path = sys.argv[1], sys.argv[2]
    with open(in_path, "r", encoding="utf-8") as f:
        lines = f.read().splitlines()
    if len(lines) < 3:
        return 2
    num = int(lines[0])
    den = int(lines[1])
    exp = int(lines[2])
    t0 = time.time()
    print(f"[py] 开始幂计算: 底数约 {len(lines[0])} 位, 指数约 {len(lines[2])} 位", file=sys.stderr, flush=True)
    num_res = big_pow(num, exp, "分子")
    if den == 1:
        den_res = 1
    else:
        den_res = big_pow(den, exp, "分母")
    t1 = time.time()
    print(f"[py] 幂计算完成 {t1 - t0:.2f}s, 转为十进制...", file=sys.stderr, flush=True)
    num_s = str(num_res)
    den_s = str(den_res)
    t2 = time.time()
    with open(out_path, "w", encoding="utf-8") as f:
        f.write(num_s)
        f.write("\n")
        f.write(den_s)
        f.write("\n")
    print(f"[py] 十进制写出完成 {t2 - t1:.2f}s, 总耗时 {t2 - t0:.2f}s", file=sys.stderr, flush=True)
    return 0


if __name__ == "__main__":
    sys.exit(main())

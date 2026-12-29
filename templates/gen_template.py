# ランダムな入力を1件出力する。使い方: stress（1件だけ見るなら python3 gen.py 1）
import random
import sys

random.seed(int(sys.argv[1]))

# 値は小さくする（愚直解が一瞬で終わり、食い違ったときに手で追える大きさ）
n = random.randint(1, 5)
A = [random.randint(1, 10) for _ in range(n)]

print(n)
print(*A)

# --- よく使う形（必要なものを使う） ---
# 文字列:         S = "".join(random.choice("ab") for _ in range(n))
# 順列:           P = random.sample(range(1, n + 1), n)
# 重複なしで k 個: B = sorted(random.sample(range(1, 11), k))
# 区間 l <= r:    l, r = sorted(random.choices(range(1, n + 1), k=2))
# グリッド:       for _ in range(h): print("".join(random.choice(".#") for _ in range(w)))
# 木:             for v in range(2, n + 1): print(random.randint(1, v - 1), v)
# 単純グラフ:     E = [(i, j) for i in range(1, n + 1) for j in range(i + 1, n + 1)]
#                 m = random.randint(0, len(E))
#                 print(n, m)
#                 for a, b in random.sample(E, m): print(a, b)

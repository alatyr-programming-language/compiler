## #1992, #2207, docs/ir.md §7.2 slice 8: module values of a floating-point type, in functions the shared IR
## builds on x86_64: literals, negated ones, integer literals, brands, immutable and `mut`. Each check returns
## its own code; 42 when all hold.
F := brand(f64)
S := brand(f32)
Pair := struct { k : u64, m : i64 }

PI : f64 = 3.25
UNIT := 0.1
NEG : f64 = -2.5
NEGZ : f64 = -0.0
TENTH : f32 = 0.1
THREE : f64 = 3
X : F = F(1.5)
XS : S = S(0.1)
K := 7
C := Pair(k = 5, m = 9)

mut Y : F = F(2.5)
mut YS : S = S(0.1)
mut A := 40.0
mut B : f64 = 3
mut D : f32 = 0.1
mut E : f64 = -1.5
mut G : f32 = 0.000000000000000000000000000000000000000000001

bump := fn(by : f64) { A = A + by }
scale := fn(in out v : f64) { v = v * 2.0 }

main := fn() -> u64 {
  if PI != 3.25 or bitcast(u64, UNIT) != 4591870180066957722 { return 1 }
  if NEG != 0.0 - 2.5 or bitcast(u64, NEGZ) != 9223372036854775808 { return 2 }
  if bitcast(u32, TENTH) != 1036831949 or THREE != 3.0 { return 3 }
  if f64(X) != 1.5 or bitcast(u32, f32(XS)) != 1036831949 { return 4 }
  if f64(Y) != 2.5 or bitcast(u32, f32(YS)) != 1036831949 { return 5 }
  Y = F(3.5)
  YS = S(0.25)
  if f64(Y) != 3.5 or f32(YS) != 0.25 { return 6 }
  bump(2.0)
  A += 0.5
  if A != 42.5 { return 7 }
  if B != 3.0 { return 8 }
  B = B / 2.0
  if B != 1.5 { return 9 }
  if bitcast(u32, D) != 1036831949 { return 10 }
  ## Rounded at `f32`: 0.1 + 0.2.
  D = D + 0.2
  if bitcast(u32, D) != 1050253722 { return 11 }
  if E != 0.0 - 1.5 { return 12 }
  scale(E)
  if E != 0.0 - 3.0 { return 13 }
  ## The smallest subnormal `f32`.
  if bitcast(u32, G) != 1 { return 14 }
  k : f64 = K
  c : f32 = C.m
  if k != 7.0 or c != 9.0 { return 15 }
  42
}
## expect(x86_64): run 42

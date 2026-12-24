## resolve overloads by the COMPLETE signature, not a first-argument heuristic.
## Two same-name overloads share their first parameter type (u64) and differ only in the SECOND
## (A vs B). The old first-argument mangling collided both to `__u64`, so the assembler rejected the
## duplicate symbol; the full-signature suffix (`__u64_A` / `__u64_B`) keeps them distinct, and the
## call resolves to the right one by matching every inferable argument type. `B` is an enum, and an enum
## literal has its type (Functions §1.4): untyped, it matched both members and the build stopped at the
## linker (#2134). An alias `C` of `B` names the same type, in a literal and in a member's parameter.
A := struct { v : u64 }
B := enum { V(u64), None }
C := B
f := fn(x : u64, a : A) -> u64 { return x + a.v + 100 }
f := fn(x : u64, b : B) -> u64 { match b { V(v) => { return x + v + 200 }; None => { return 0 } } }
g := fn(c : C) -> u64 { match c { V(v) => { return v }; None => { return 0 } } }
g := fn(a : A) -> u64 { return a.v + 100 }
main := fn() -> u64 {
  a := A(v = 1)
  b := B.V(2)
  if f(10, B.V(2)) != 212 { return 1 }
  if f(10, A(v = 1)) != 111 { return 2 }
  if f(10, C.V(2)) != 212 { return 3 }
  if g(B.V(3)) != 3 or g(a) != 101 { return 4 }
  ## f(10,a) = 111, f(10,b) = 212 → 212 - 111 - 59 = 42 (no under/overflow: the checked `+` guard,
  ## I11 / CG-8, would trap the old `111 - 212 + 143` which added 143 to an underflowed u64).
  return f(10, b) - f(10, a) - 59
}
## expect: run 42

## Issue #2360 — Memory §5.8: a deferred action MUST NOT change the computed result of the function. A
## result of three to seven words travels in registers that a deferred call overwrites: `d` calls
## `seven`, whose own result fills every one of them. `tail` returns three words from a tail expression;
## `deep` returns seven by `return` from a nested block, with a deferred block and two calls pending in
## two scopes. Failure-first: the parent answers 1. `D` counts the actions (1 + 4), so a dropped or a
## repeated one answers 100 + D.
mut D : u64 = 0
S3 := struct { a : u64, b : u64, c : u64 }
S7 := struct { a : u64, b : u64, c : u64, d : u64, e : u64, f : u64, g : u64 }

seven := fn(k : u64) -> S7 { S7(a = k, b = k + 1, c = k + 2, d = k + 3, e = k + 4, f = k + 5, g = k + 6) }
d := fn() { s := seven(90) ; D = D + 1 }

tail := fn(k : u64) -> S3 {
  defer d()
  S3(a = k, b = k + 1, c = k + 2)
}

deep := fn(k : u64) -> S7 {
  defer d()
  if k > 0 {
    defer d()
    defer { d() ; d() }
    return seven(k)
  }
  return seven(0)
}

is3 := fn(s : S3) -> bool { s.a == 5 and s.b == 6 and s.c == 7 }
is7 := fn(s : S7) -> bool { s.a == 5 and s.b == 6 and s.c == 7 and s.d == 8 and s.e == 9 and s.f == 10 and s.g == 11 }

main := fn() -> u64 {
  x := tail(5)
  if not is3(x) { return 1 }
  y := deep(5)
  if not is7(y) { return 2 }
  if D != 5 { return 100 + D }
  42
}
## expect: run 42

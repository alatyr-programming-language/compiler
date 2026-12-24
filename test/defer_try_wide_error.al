## Issue #2360 — Memory §5.8, Control Flow §9.3: the failure `?` propagates is the result of the function,
## and it is computed before the deferred actions run. `Err(S3)` is four words, in registers that `d`
## overwrites through the seven-word result of `seven`; `prop` leaves by `?` with one action pending in
## the nested block and one in the body. Failure-first: the parent answers 2. `D` counts the actions, so
## a dropped or a repeated one answers 100 + D.
mut D : u64 = 0
S3 := struct { a : u64, b : u64, c : u64 }
S7 := struct { a : u64, b : u64, c : u64, d : u64, e : u64, f : u64, g : u64 }

seven := fn(k : u64) -> S7 { S7(a = k, b = k + 1, c = k + 2, d = k + 3, e = k + 4, f = k + 5, g = k + 6) }
d := fn() { s := seven(90) ; D = D + 1 }

fail := fn(k : u64) -> Result(u64, S3) {
  e := S3(a = k, b = k + 1, c = k + 2)
  return Result(u64, S3).Err(e)
}
is3 := fn(s : S3) -> bool { s.a == 5 and s.b == 6 and s.c == 7 }

prop := fn(k : u64) -> Result(u64, S3) {
  defer d()
  if k > 0 {
    defer d()
    v := fail(k)?
    return Result(u64, S3).Ok(v)
  }
  return Result(u64, S3).Ok(0)
}

main := fn() -> u64 {
  r := prop(5)
  mut seen : u64 = 0
  match r {
    Ok(v) => { return 1 }
    Err(e) => { if not is3(e) { return 2 } ; seen = 1 }
  }
  if seen != 1 { return 3 }
  if D != 2 { return 100 + D }
  42
}
## expect: run 42

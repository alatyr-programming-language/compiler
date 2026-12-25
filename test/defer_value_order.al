## DEFER (Control Flow §9.3) — the EXIT VALUE is computed BEFORE the cleanups run. A `defer` that
## mutates state the exit expression reads must not change what the fn hands back: the value is
## evaluated, THEN the pending actions drain, THEN the (already-computed) value is returned. Covers
## both exit spellings — a TAIL expression (`tailform`) and an explicit `return` (`retform`), the
## latter from a nested block with cleanups pending in two scopes.
## `tailform` yields A+1 with A still 0 -> 1, and only then sets A = 9; `retform(2)` yields B+2 with B
## still 0 -> 2, and only then adds 2 and 3 to B. `A*4 + B + r1.a + r2.a` = 36 + 5 + 1 + 2 = 44. Were the
## drain to run FIRST, r1.a would be 10 and r2.a 7 -> 58; were the cleanups DROPPED, A and B would stay
## 0 -> 3. The answer stays < 126 (the WASM sweep's WASI `proc_exit` accepts only [0,126)).
## Issue #2360 — Memory §5.8: the results are three and seven words wide, and travel in registers that a
## deferred call overwrites: each cleanup calls `fill`, whose own result takes every one of them. The parent
## answers 1: `r1.c` came back as the cleanup's own word.
mut A : u64 = 0
mut B : u64 = 0
S3 := struct { a : u64, b : u64, c : u64 }
S7 := struct { a : u64, b : u64, c : u64, d : u64, e : u64, f : u64, g : u64 }
fill := fn(k : u64) -> S7 { S7(a = k, b = k + 1, c = k + 2, d = k + 3, e = k + 4, f = k + 5, g = k + 6) }
seta := fn() { s := fill(90) ; A = 9 }
addb := fn(n : u64) { s := fill(80) ; B = B + n }

tailform := fn() -> S3 {
  defer seta()
  S3(a = A + 1, b = A + 2, c = A + 3)
}

retform := fn(x : u64) -> S7 {
  defer addb(2)
  if x > 0 {
    defer { addb(1) ; addb(2) }
    return fill(B + x)
  }
  return fill(0)
}

is3 := fn(s : S3) -> bool { s.b == 2 and s.c == 3 }
is7 := fn(s : S7) -> bool { s.b == 3 and s.c == 4 and s.d == 5 and s.e == 6 and s.f == 7 and s.g == 8 }

main := fn() -> u64 {
  r1 := tailform()
  r2 := retform(2)
  if not is3(r1) { return 1 }
  if not is7(r2) { return 2 }
  return A * 4 + B + r1.a + r2.a
}
## expect: run 44

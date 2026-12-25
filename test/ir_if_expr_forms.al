## #2289: `if` expressions built from the shared IR (Control Flow §4).
##   * statement position with value-less branches (`note`), nested in an `else if` chain;
##   * a value the position types: a result, an annotation, an argument (`sel`, `both`, `arg`);
##   * a struct and an enum value, returned and passed (`pt`, `opt`, `some`). A `str` one, and
##     a branch that diverges, are in `test/ir_if_str.al`.
## `T` counts the calls of `tick`: the condition and one branch are evaluated, once each.
Pt := struct { x : u64, y : u64 }
E := enum { Lo, Hi(u64), Pair(u64, u64) }

mut T : u64 = 0
tick := fn(v : u64) -> u64 { T = T + 1 ; v }
mut P : u64 = 0
put := fn(v : u64) { P = P * 10 + v }

note := fn(n : u64) {
  if n == 1 { put(1) } else if n == 2 { put(2) } else { put(3) }
}
sel := fn(a : bool, b : bool) -> bool { if a { b } else { false } }
both := fn(a : bool, n : i32) -> i32 {
  k : i32 = if a { n } else { 0 - 1 }
  k * 2
}
take8 := fn(b : u8) -> u64 { u64(b) }
arg := fn(a : bool) -> u64 { take8(if a { 200 } else { 3 }) }

pt := fn(n : u64) -> Pt { if n > 3 { Pt(x = n, y = tick(1)) } else { Pt(x = tick(2), y = n) } }
area := fn(p : Pt) -> u64 { p.x * p.y }
opt := fn(n : u64) -> E { if n == 0 { E.Lo } else if n < 5 { E.Hi(n) } else { E.Pair(n, 2) } }
val := fn(e : E) -> u64 { match e { Lo => { return 1 }; Hi(v) => { return v * 10 }; Pair(a, b) => { return a * b } } }
some := fn(c : bool) -> Option(u64) { if c { Option(u64).Some(6) } else { Option(u64).None } }
got := fn(o : Option(u64)) -> u64 { match o { Some(v) => { return v }; None => { return 99 } } }

main := fn() -> u64 {
  note(1)
  note(2)
  note(5)
  if P != 123 { return 1 }
  if not sel(true, true) or sel(true, false) or sel(false, true) { return 2 }
  if both(true, 0 - 4) != 0 - 8 or both(false, 9) != 0 - 2 { return 3 }
  if arg(true) != 200 or arg(false) != 3 { return 4 }
  if area(pt(5)) != 5 or T != 1 { return 5 }
  if area(pt(3)) != 6 or T != 2 { return 6 }
  if val(opt(0)) != 1 or val(opt(4)) != 40 or val(opt(8)) != 16 { return 7 }
  if got(some(true)) != 6 or got(some(false)) != 99 { return 9 }
  42
}
## expect: run 42

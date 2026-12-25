## e2e (an AGGREGATE — struct or tuple — returned via a `match` expression). `emit_struct_value` has
## no `Match` arm, so `return match n { … => P(…) }` / a trailing `match n { … => (a,b) }` delivered
## {0} (a silent miscompile). A `Stmt::Return` whose value is a `match` and whose fn returns a
## struct/tuple now routes through `emit_return_value` (dispatch the scrutinee, deliver each arm's
## aggregate via the register-return convention). Restricted to the aggregate case — enum/scalar/str
## `return match` keep their existing paths (emit_gas has a Match arm). Exercises a struct via
## `return match`, a tuple via `return match`, and a tuple via a TRAILING match (no `return`).
Pair := struct { a : u64, b : u64 }
## #2051 — a `match` with a payload literal is the function's result through the branches of a tail `if`
## (`pick_s`) and the arms of a returned `match` (`name`) as well: refused at first, as if the function used
## the value itself.
pick_s := fn(n : u64, o : Option(u64)) -> Pair {
  if n < 10 { return match n { 0 => Pair(a = 1, b = 1); _ => Pair(a = 30, b = 2) } }
  if n == 10 {
    match o { Some(1) => Pair(a = 10, b = 11); Some(2) => Pair(a = 20, b = 21); _ => Pair(a = 30, b = 31) }
  } else {
    Pair(a = 40, b = 41)
  }
}
pick_t := fn(n : u64) -> (u64, u64) { return match n { 0 => (1, 1); _ => (6, 2) } }
pick_tr := fn(n : u64) -> (u64, u64) { match n { 0 => (0, 0); _ => (1, 1) } }
name := fn(n : u64, o : Option(u64)) -> str {   ## str via return-match
  return match n {
    0 => "zero"
    7 => match o { Some(1) => "bb"; _ => "ccc" }
    _ => "other"
  }
}
Opt := enum { Some(u64), None }
wrap := fn(n : u64) -> Opt { return match n { 0 => Opt.None; _ => Opt.Some(4) } }   ## enum via return-match
main := fn() -> u64 {
  one := Option(u64).Some(1)
  two := Option(u64).Some(2)
  non := Option(u64).None
  p1 := pick_s(10, one)
  p2 := pick_s(10, two)
  p3 := pick_s(10, non)
  p4 := pick_s(11, one)
  if p1.a != 10 or p1.b != 11 { return 91 }
  if p2.a != 20 or p2.b != 21 { return 92 }
  if p3.a != 30 or p3.b != 31 { return 93 }
  if p4.a != 40 or p4.b != 41 { return 94 }
  n1 := name(7, one)
  n2 := name(7, two)
  n3 := name(7, non)
  if n1.len != 2 or n2.len != 3 or n3.len != 3 { return 95 }
  s := pick_s(5, non)       ## Pair(30, 2)
  t := pick_t(5)            ## (6, 2)
  r := pick_tr(5)           ## (1, 1)
  nm := name(5, non)        ## "other" (len 5)
  e := wrap(5)              ## Opt.Some(4)
  ev := match e { Opt::Some(x) => x; Opt::None => 0 }   ## 4
  s.a + s.b + t.0 + t.1 + r.0 + r.1 + nm.len - 5 + ev - 4   ## 32 + 8 + 2 + 5 - 5 + 4 - 4 = 42
}
## expect: run 42

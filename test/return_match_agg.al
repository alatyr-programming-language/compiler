## e2e (an AGGREGATE — struct or tuple — returned via a `match` expression). `emit_struct_value` has
## no `Match` arm, so `return match n { … => P(…) }` / a trailing `match n { … => (a,b) }` delivered
## {0} (a silent miscompile). A `Stmt::Return` whose value is a `match` and whose fn returns a
## struct/tuple now routes through `emit_return_value` (dispatch the scrutinee, deliver each arm's
## aggregate via the register-return convention). Restricted to the aggregate case — enum/scalar/str
## `return match` keep their existing paths (emit_gas has a Match arm). Exercises a struct via
## `return match`, a tuple via `return match`, and a tuple via a TRAILING match (no `return`).
Pair := struct { a : u64, b : u64 }
pick_s := fn(n : u64) -> Pair { return match n { 0 => Pair(a = 1, b = 1); _ => Pair(a = 30, b = 2) } }
pick_t := fn(n : u64) -> (u64, u64) { return match n { 0 => (1, 1); _ => (6, 2) } }
pick_tr := fn(n : u64) -> (u64, u64) { match n { 0 => (0, 0); _ => (1, 1) } }
name := fn(n : u64) -> str { return match n { 0 => "zero"; _ => "other" } }   ## str via return-match
Opt := enum { Some(u64), None }
wrap := fn(n : u64) -> Opt { return match n { 0 => Opt.None; _ => Opt.Some(4) } }   ## enum via return-match
## #2051 — a `match` with a payload literal is the function's result through the branches of a tail `if` and
## the arms of a returned `match` as well: refused at first, as if the function used the value itself.
in_if := fn(o : Option(u64), c : bool) -> Pair {
  if c {
    match o { Some(1) => Pair(a = 10, b = 11); Some(2) => Pair(a = 20, b = 21); _ => Pair(a = 30, b = 31) }
  } else {
    Pair(a = 40, b = 41)
  }
}
in_arm := fn(o : Option(u64), c : Option(u64)) -> str {
  return match c {
    None => "a"
    Some(7) => match o { Some(1) => "bb"; _ => "ccc" }
    _ => "dddd"
  }
}
bad := fn(p : Pair, want : u64) -> u64 { if p.a == want and p.b == want + 1 { 0 } else { 1 } }
off := fn(got : u64, want : u64) -> u64 { if got == want { 0 } else { 1 } }
nested := fn() -> u64 {
  one := Option(u64).Some(1)
  two := Option(u64).Some(2)
  sev := Option(u64).Some(7)
  non := Option(u64).None
  mut e : u64 = bad(in_if(one, true), 10) + bad(in_if(two, true), 20) + bad(in_if(sev, true), 30)
  e += bad(in_if(non, true), 30) + bad(in_if(one, false), 40)
  e += off(in_arm(one, non).len, 1) + off(in_arm(one, sev).len, 2) + off(in_arm(two, sev).len, 3)
  e += off(in_arm(non, sev).len, 3) + off(in_arm(one, one).len, 4)
  e
}
main := fn() -> u64 {
  if nested() != 0 { return 90 + nested() }
  s := pick_s(5)            ## Pair(30, 2)
  t := pick_t(5)            ## (6, 2)
  r := pick_tr(5)           ## (1, 1)
  nm := name(5)             ## "other" (len 5)
  e := wrap(5)              ## Opt.Some(4)
  ev := match e { Opt::Some(x) => x; Opt::None => 0 }   ## 4
  s.a + s.b + t.0 + t.1 + r.0 + r.1 + nm.len - 5 + ev - 4   ## 32 + 8 + 2 + 5 - 5 + 4 - 4 = 42
}
## expect: run 42

## #2288: two enum payload shapes built from the shared IR: a `str` (its `{ptr, len}` pair, Types §7),
## and a struct or an enum in a NON-generic enum.
##
## `next` counts its calls: a payload is evaluated once. Each check answers its own code. `scripts/e2e.sh`
## also runs this file with some functions left on the legacy emitter (`ir_cross`).
K := enum { KA, KB, KC }
Pt := struct { x : u64, y : u64 }
N := struct { id : u64, on : bool }
R := enum { RWords(u64), RNo(K), RPt(Pt), RN(N), RPair(u64, u64), RNone }
S := enum { SName(str), SCode(i32), SNone }

mut CALLS : u64 = 0
next := fn(v : u64) -> u64 { CALLS = CALLS + 1 ; v }

name_of := fn(n : u64) -> Option(str) {
  if n == 1 { return Option(str).Some("one") }
  if n == 2 { return Option(str).Some("") }
  Option(str).None
}
len_of := fn(o : Option(str)) -> u64 {
  match o { Some(s) => { return u64(s.len) }; None => { return 99 } }
}
is_one := fn(o : Option(str)) -> bool {
  match o { Some(s) => { return s == "one" }; None => { return false } }
}
sname := fn(n : u64) -> S {
  if n == 0 { return S.SNone }
  if n == 1 { return S.SCode(0 - 7) }
  S.SName("name")
}
sval := fn(s : S) -> i64 {
  match s { SName(t) => { return i64(t.len) }; SCode(c) => { return i64(c) }; SNone => { return 50 } }
}
mk := fn(n : u64) -> R {
  if n == 0 { return R.RWords(3) }
  if n == 1 { return R.RNo(K.KC) }
  if n == 2 { return R.RPt(Pt(x = 5, y = 6)) }
  if n == 3 { return R.RN(N(id = 8, on = true)) }
  if n == 4 { return R.RPair(1, 2) }
  R.RNone
}
kval := fn(k : K) -> u64 { match k { KA => { return 10 }; KB => { return 20 }; KC => { return 30 } } }
rval := fn(r : R) -> u64 {
  match r {
    RWords(w) => { return w }
    RNo(k) => { return kval(k) }
    RPt(p) => { return p.x * 10 + p.y }
    RN(n) => { if n.on { return n.id + 100 } ; return n.id }
    RPair(a, b) => { return a * 1000 + b }
    RNone => { return 77 }
  }
}
once := fn() -> u64 {
  r := R.RPt(Pt(x = next(2), y = next(3)))
  rval(r) + CALLS * 100
}
main := fn() -> u64 {
  if len_of(name_of(1)) != 3 or len_of(name_of(2)) != 0 or len_of(name_of(3)) != 99 { return 1 }
  if not is_one(name_of(1)) or is_one(name_of(2)) { return 2 }
  if sval(sname(0)) != 50 or sval(sname(1)) != 0 - 7 or sval(sname(2)) != 4 { return 3 }
  if rval(mk(0)) != 3 or rval(mk(1)) != 30 or rval(mk(2)) != 56 { return 4 }
  if rval(mk(3)) != 108 or rval(mk(4)) != 1002 or rval(mk(5)) != 77 { return 5 }
  if once() != 223 { return 9 }
  42
}
## expect: run 42

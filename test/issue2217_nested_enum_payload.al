## #2217 (Overview §6): an enum or a struct that is the payload of another enum keeps ALL its words
## when the outer value is returned, forwarded, copied or passed as an argument. The aarch64 and
## riscv64 emitters delivered the payload's first word only, so the inner match bound the
## discriminant, and counted one word for a payload named by a type argument (`Result(u64, Er)`).
## Each check adds its own bit; 63 means all six hold, and the program answers 42.
## expect: run 42
Er := enum { A, B(u64), Other(i32) }
Pt := struct { a : u64, b : u64 }
Wrap := enum { N, H(Er) }
Box := enum { E, P(Pt) }

mk := fn(x : u64) -> Er {
  if x == 0 { return Er.A }
  Er.B(x)
}
pt := fn(x : u64) -> Pt { Pt(a = 12, b = x) }

rk := fn(x : u64) -> Result(u64, Er) {
  if x == 0 { return Result(u64, Er).Ok(9) }
  Result(u64, Er).Err(mk(x))
}
from_param := fn(q : Er) -> Result(u64, Er) { Result(u64, Er).Err(q) }
forward := fn(x : u64) -> Result(u64, Er) { return rk(x) }
wk := fn(x : u64) -> Wrap { Wrap.H(mk(x)) }
bk := fn(x : u64) -> Box { Box.P(pt(x)) }
bparam := fn(q : Pt) -> Box { Box.P(q) }

read := fn(s : Result(u64, Er)) -> u64 {
  match s {
    Result::Ok(v) => { return v }
    Result::Err(e) => { match e { A => { return 6 }; B(x) => { return x + 12 }; _ => { return 7 } } }
  }
}
wread := fn(s : Wrap) -> u64 {
  match s { N => { return 5 }; H(e) => { match e { A => { return 6 }; B(x) => { return x + 12 }; _ => { return 7 } } } }
}
bread := fn(s : Box) -> u64 {
  match s { E => { return 5 }; P(p) => { return p.a + p.b } }
}

main := fn() -> u64 {
  mut ok : u64 = 0
  ## The locals around `s` show that its slot is as wide as its value.
  before : u64 = 11
  s := rk(30)
  after : u64 = 22
  copy := s
  if read(s) == 42 and read(copy) == 42 and before + after == 33 { ok += 1 }
  if read(forward(30)) == 42 and read(rk(0)) == 9 { ok += 2 }
  if read(from_param(mk(30))) == 42 { ok += 4 }
  if read(Result(u64, Er).Err(mk(30))) == 42 { ok += 8 }
  if wread(wk(30)) == 42 and wread(Wrap.H(mk(30))) == 42 { ok += 16 }
  q := pt(30)
  if bread(bk(30)) == 42 and bread(bparam(q)) == 42 and bread(Box.P(q)) == 42 and bread(Box.P(pt(30))) == 42 { ok += 32 }
  if ok == 63 { return 42 }
  ok
}

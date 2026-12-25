Leaf := struct { b : u64, a : u64 }
Ev := enum { B(u64), A(u64) }
pub leaf := fn() -> u64 { inner::rd(inner::mk()) }
pub event := fn() -> u64 { inner::ev(Ev.A(12)) }
module inner
pub mk := fn() -> Leaf { Leaf(a = 2, b = 11) }
pub rd := fn(x : Leaf) -> u64 { x.b }
pub ev := fn(e : Ev) -> u64 {
  match e {
    Ev::A(v) => { return v }
    Ev::B(v) => { return v + 50 }
  }
}
## Compiled alone (the corpus walk), this module file is a program with no entry declaration,
## which is a Codegen-stage diagnostic before the linker (Manifest §3.2, TOOL-12).
## expect: reject

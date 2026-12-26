## #1992: an enum result of three to seven words crosses between IR-built and legacy functions on x86_64
## in legacy's register convention (`fn_returns_enum`: the tag in %rax, payload word `i` in the `i + 1`th
## of %rdx, %rcx, %r8, %r9, %r10, %r11), in each direction. `lk`, `lm` and `lw` hold a float local, which
## keeps them on the legacy emitter; every other function is IR-built. Payloads: a struct of
## two enums (the `Option(IbKS)` shape of the compiler's own IR builder), a three-word struct, a
## two-component variant, a six-word struct (seven words, the most the registers take), and an
## eight-word enum, which crosses through the hidden result pointer (#2192): `mk_7` is IR-built, and
## the legacy `lw` calls it. aarch64, riscv64 and wasm leave these functions to their legacy emitters,
## which build no aggregate payload value and trap: listed under #1191 in scripts/known-deviations.tsv.
Kd := enum { KA, KB, KC }
Sg := enum { SN, SS, SU }
K2 := struct { ty : Kd, sg : Sg }
P3 := struct { a : u64, b : u64, c : u64 }
P6 := struct { a : u64, b : u64, c : u64, d : u64, e : u64, f : u64 }
P7 := struct { a : u64, b : u64, c : u64, d : u64, e : u64, f : u64, g : u64 }
Two := enum { Pair(u64, u64), One(u64), Zero }
kd_n := fn(k : Kd) -> u64 { match k { KA => { 1 }; KB => { 2 }; KC => { 3 } } }
sg_n := fn(s : Sg) -> u64 { match s { SN => { 10 }; SS => { 20 }; SU => { 30 } } }
## three words: the tag and a struct of two enums
mk_k := fn(b : u64) -> Option(K2) {
  if b == 0 { return Option(K2).None }
  if b == 1 { return Option(K2).Some(K2(ty = Kd.KB, sg = Sg.SU)) }
  Option(K2).Some(K2(ty = Kd.KC, sg = Sg.SS))
}
## four words
mk_p := fn(v : u64) -> Option(P3) { Option(P3).Some(P3(a = v, b = v + 1, c = v + 2)) }
## three words: a two-component variant
mk_t := fn(v : u64) -> Two {
  if v == 0 { return Two.Zero }
  if v == 1 { return Two.One(7) }
  Two.Pair(v, v * 2)
}
## seven words
mk_6 := fn(v : u64) -> Option(P6) { Option(P6).Some(P6(a = v, b = v + 1, c = v + 2, d = v + 3, e = v + 4, f = v + 5)) }
## eight words: the hidden result pointer, which the selector takes since #2192
mk_7 := fn(v : u64) -> Option(P7) { Option(P7).Some(P7(a = v, b = v, c = v, d = v, e = v, f = v, g = v + 1)) }
## forwards a wide enum result unchanged
fwd_p := fn(v : u64) -> Option(P3) { mk_p(v + 100) }
## legacy callees
lk := fn(b : u64) -> Option(K2) {
  z : f64 = 1.0
  if b == 0 { return Option(K2).None }
  Option(K2).Some(K2(ty = Kd.KA, sg = Sg.SU))
}
lm := fn(v : u64) -> Option(P3) {
  z : f64 = 1.0
  Option(P3).Some(P3(a = v, b = 2 * v, c = 3 * v))
}
score_k := fn(o : Option(K2)) -> u64 {
  match o { Some(k) => { kd_n(k.ty) + sg_n(k.sg) }; None => { 0 } }
}
score_p := fn(o : Option(P3)) -> u64 {
  match o { Some(p) => { p.a + 10 * p.b + 100 * p.c }; None => { 0 } }
}
score_t := fn(t : Two) -> u64 {
  match t { Pair(a, b) => { a + 10 * b }; One(a) => { a }; Zero => { 99 } }
}
## an IR-built caller of IR-built and legacy callees
ci := fn() -> u64 {
  if score_k(mk_k(0)) != 0 or score_k(mk_k(1)) != 32 or score_k(mk_k(2)) != 23 { return 1 }
  if score_p(mk_p(1)) != 1 + 20 + 300 { return 2 }
  if score_t(mk_t(0)) != 99 or score_t(mk_t(1)) != 7 or score_t(mk_t(3)) != 63 { return 4 }
  o6 := mk_6(1)
  match o6 { Some(q6) => { if q6.a != 1 or q6.c != 3 or q6.f != 6 { return 5 } }; None => { return 5 } }
  if score_k(lk(1)) != 31 or score_k(lk(0)) != 0 { return 7 }
  if score_p(lm(2)) != 2 + 40 + 600 { return 8 }
  if score_p(fwd_p(0)) != 100 + 1010 + 10200 { return 9 }
  0
}
## a legacy caller of IR-built callees
lw := fn() -> u64 {
  z : f64 = 2.0
  if score_k(mk_k(1)) != 32 or score_k(mk_k(2)) != 23 { return 1 }
  op := mk_p(5)
  match op { Some(w3) => { if w3.a != 5 or w3.b != 6 or w3.c != 7 { return 2 } }; None => { return 2 } }
  ot := mk_t(4)
  match ot { Pair(a, b) => { if a != 4 or b != 8 { return 3 } }; One(a) => { return 3 }; Zero => { return 3 } }
  o16 := mk_6(10)
  match o16 { Some(w6) => { if w6.a != 10 or w6.e != 14 or w6.f != 15 { return 4 } }; None => { return 4 } }
  o7 := mk_7(4)
  match o7 { Some(q7) => { if q7.a != 4 or q7.g != 5 { return 5 } }; None => { return 5 } }
  0
}
main := fn() -> u64 {
  r1 := ci()
  if r1 != 0 { return r1 }
  r2 := lw()
  if r2 != 0 { return 20 + r2 }
  42
}
## expect: run 42
## The `ir_cross` row in scripts/e2e.sh keeps the legacy side legacy once the shared IR builds a float local.

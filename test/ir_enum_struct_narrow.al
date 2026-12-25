## #2268: an enum whose struct payload has fields narrower than a word, built from the shared IR.
## `O` gives each field a word of its own (Types §6.1); `F` is one `i32`, as `std::io::File` is. The
## payload crosses a call in whole words, so each narrow field is written as the canonical word a legacy
## reader loads: a signed one sign-extended, a `bool` over a zeroed word.
##
## `?` propagates both variants (`relay`, `ferr`). Negative values show a word that was not extended; each
## check answers its own code. `scripts/e2e.sh` also runs this file with some functions left on the legacy
## emitter (`ir_cross`), so a value written by one emitter is read by the other, both ways.
O := struct { id : u64, on : bool }
F := struct { fd : i32 }
B := struct { k : u8 }
E := enum { Bad, Code(u64) }

mk_o := fn(n : u64, b : bool) -> Option(O) {
  if n == 0 { return Option(O).None }
  Option(O).Some(O(id = n, on = b))
}
mk_f := fn(n : i32) -> Result(F, E) {
  if n == 0 { return Result(F, E).Err(E.Code(7)) }
  Result(F, E).Ok(F(fd = n))
}
wrap_f := fn(f : F) -> Option(F) { Option(F).Some(f) }
ferr := fn(n : u64) -> Result(u64, F) {
  if n > 5 { return Result(u64, F).Ok(n) }
  Result(u64, F).Err(F(fd = 0 - 9))
}
rd_o := fn(o : Option(O)) -> u64 {
  match o {
    Some(x) => { if x.on { return x.id + 100 } ; return x.id }
    None => { return 1 }
  }
}
rd_f := fn(r : Result(F, E)) -> i64 {
  match r { Ok(f) => { return i64(f.fd) }; Err(e) => { return 77 } }
}
relay := fn(n : i32) -> Result(i64, E) {
  f := mk_f(n)?
  Result(i64, E).Ok(i64(f.fd) - 1)
}
relay_err := fn(n : u64) -> Result(bool, F) {
  v := ferr(n)?
  Result(bool, F).Ok(v == 6)
}
mk_b := fn(k : u8) -> Option(B) { Option(B).Some(B(k = k)) }

main := fn() -> u64 {
  if rd_o(mk_o(5, true)) != 105 or rd_o(mk_o(5, false)) != 5 or rd_o(mk_o(0, true)) != 1 { return 1 }
  match mk_b(250) { Some(b) => { if u64(b.k) != 250 { return 2 } }; None => { return 3 } }
  if rd_f(mk_f(0 - 3)) != 0 - 3 or rd_f(mk_f(0)) != 77 { return 4 }
  match relay(0 - 2) { Ok(v) => { if v != 0 - 3 { return 6 } }; Err(e) => { return 7 } }
  match relay(0) { Ok(v) => { return 8 }; Err(e) => { match e { Bad => { return 9 }; Code(c) => { if c != 7 { return 10 } } } } }
  match relay_err(6) { Ok(v) => { if not v { return 11 } }; Err(f) => { return 12 } }
  match relay_err(1) { Ok(v) => { return 13 }; Err(f) => { if f.fd != 0 - 9 { return 14 } } }
  match wrap_f(F(fd = 0 - 11)) { Some(f) => { if f.fd != 0 - 11 { return 15 } }; None => { return 16 } }
  42
}
## expect: run 42

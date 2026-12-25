## #1992: a generic instance that returns a generic enum of three to seven words (`Result(T, E)` with a
## payload of its own) is emitted from the shared IR on x86_64, on both sides of the call. The result
## crosses in the registers of any enum result (the tag, then the payload words).
##   * `three`: an error with a payload, both variants of it, and the success;
##   * `seven`: the tag and six payload words, the most that cross in registers;
##   * `from_legacy`: the instance `fl[u64]` stays on `emit_fn` (a float local), its caller does not;
##   * `to_legacy`: the caller stays on `emit_fn`, the instance does not.
## spec: Comptime §3.4; Types §5; Functions §2.4
E2 := enum { Plain, Code(i32) }
S6 := struct { a : u64, b : u64, c : u64, d : u64, e : u64, f : u64 }

fail := fn(T : type, e : i32) -> Result(T, E2) {
  if e == 1 { return Result(T, E2).Err(E2.Plain) }
  Result(T, E2).Err(E2.Code(e))
}
wide := fn(T : type, k : u64) -> Result(T, S6) {
  Result(T, S6).Err(S6(a = k, b = k + 1, c = k + 2, d = k + 3, e = k + 4, f = k + 5))
}
fl := fn(T : type, e : i32) -> Result(T, E2) {
  half : f64 = 0.5
  if half < 1.0 { return Result(T, E2).Err(E2.Code(e + 1)) }
  Result(T, E2).Err(E2.Plain)
}

pick := fn(r : i64) -> Result(u64, E2) {
  if r < 0 { return fail(u64, i32(0 - r)) }
  Result(u64, E2).Ok(u64(r))
}
read := fn(r : Result(u64, E2)) -> u64 {
  match r {
    Result::Ok(v) => { v }
    Result::Err(x) => { match x { E2::Plain => { 100 } E2::Code(k) => { 200 + u64(k) } } }
  }
}
three := fn() -> u64 {
  if read(pick(5)) != 5 { return 1 }
  if read(pick(-7)) != 207 { return 2 }
  if read(pick(-1)) != 100 { return 3 }
  0
}
seven := fn() -> u64 {
  match wide(u64, 10) {
    Result::Ok(v) => { 4 }
    Result::Err(s) => { if s.a == 10 and s.b == 11 and s.c == 12 and s.d == 13 and s.e == 14 and s.f == 15 { 0 } else { 5 } }
  }
}
from_legacy := fn() -> u64 {
  r := fl(u64, 7)
  if read(r) != 208 { return 6 }
  0
}
to_legacy := fn() -> u64 {
  half : f64 = 0.5
  r := fail(u64, 9)
  if half > 1.0 or read(r) != 209 { return 7 }
  0
}

main := fn() -> u64 {
  mut r := three()
  if r == 0 { r = seven() }
  if r == 0 { r = from_legacy() }
  if r == 0 { r = to_legacy() }
  if r == 0 { 42 } else { r }
}
## expect: run 42

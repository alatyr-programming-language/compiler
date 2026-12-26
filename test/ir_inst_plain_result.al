## A generic whose result is a struct or enum that names no type parameter (#1994), in the shared IR: every
## instance returns that one type, in registers and through a hidden pointer.
Fail := enum { Zero, Big(u64) }
Tally := struct { n : u64, sum : u64, last : u64, bytes : u64 }
check := fn(T : type, v : T, top : u64) -> Result(u64, Fail) {
  w := u64(v)
  if w == 0 { return Result(u64, Fail).Err(Fail.Zero) }
  if w > top { return Result(u64, Fail).Err(Fail.Big(w - top)) }
  Result(u64, Fail).Ok(w)
}
tally := fn(T : type, a : T, b : T) -> Tally {
  Tally(n = 2, sum = u64(a) + u64(b), last = u64(b), bytes = size(T))
}
read := fn(r : Result(u64, Fail)) -> u64 {
  match r {
    Ok(v) => { return v }
    Err(e) => { match e { Zero => { return 100 }; Big(k) => { return 1000 + k } } }
  }
}
main := fn() -> u64 {
  a : u8 = 20
  b : u32 = 70000
  z : u16 = 0
  if read(check(u8, a, 50)) != 20 { return 1 }
  if read(check(u32, b, 69995)) != 1005 { return 2 }
  if read(check(u16, z, 50)) != 100 { return 3 }
  t := tally(u32, b, 5)
  if t.n != 2 or t.sum != 70005 or t.last != 5 or t.bytes != 4 { return 4 }
  s := tally(u8, a, a)
  if s.sum != 40 or s.bytes != 1 { return 5 }
  42
}
## expect: run 42

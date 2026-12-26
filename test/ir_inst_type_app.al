## #1994 (Functions §4.3, Types §6): in an instance, a type application over a type parameter means the
## applied type at the written argument. The shared IR refused every instance that spelled one.
##   * `slot_of`: a generic struct in the result, in a literal and in an enum payload;
##   * `read_slot`: a generic struct parameter;
##   * `flip`: the type parameters applied in the other order than the generic declares them.
##   * `std`'s `allocate`: a `Result(Handle(T), AllocError)` through an `in out` arena.
Slot := fn(T : type) -> type { return struct { at : usize } }
Why := enum { Full, Odd(u64) }
P := struct { x : u64, y : u64 }

slot_of := fn(in out next : usize, T : type, want : usize) -> Result(Slot(T), Why) {
  if want == 0 {
    odd := Result(Slot(T), Why).Err(Why.Odd(7))
    return odd
  }
  if next + want > 32 { return Result(Slot(T), Why).Err(Why.Full) }
  s := Slot(T)(at = next)
  next = next + want
  Result(Slot(T), Why).Ok(s)
}
read_slot := fn(T : type, s : Slot(T), v : T) -> usize { s.at }
flip := fn(T : type, E : type, bad : bool, t : T, e : E) -> Result(E, T) {
  if bad { return Result(E, T).Err(t) }
  Result(E, T).Ok(e)
}

taken := fn() -> usize {
  mut next : usize = 5
  a := slot_of(next, u32, 6)
  b := slot_of(next, P, 9)
  mut r : usize = next
  match a { Ok(s) => { r = r + read_slot(u32, s, 1) }; Err(w) => { return 100 } }
  match b { Ok(s) => { r = r + s.at }; Err(w) => { return 101 } }
  r
}
refused := fn() -> u64 {
  mut next : usize = 30
  a := slot_of(next, u32, 0)
  b := slot_of(next, u32, 3)
  mut r : u64 = 0
  match a { Ok(s) => { return 100 }; Err(w) => { match w { Full => { return 101 }; Odd(n) => { r = n } } } }
  match b { Ok(s) => { return 102 }; Err(w) => { match w { Full => { r = r + 1 }; Odd(n) => { return 103 } } } }
  r
}
flipped := fn() -> u64 {
  a := flip(u8, u64, true, 2, 300)
  b := flip(u8, u64, false, 2, 1)
  mut r : u64 = 0
  match a { Ok(e) => { return 100 }; Err(t) => { r = u64(t) } }
  match b { Ok(e) => { r = r + e }; Err(t) => { return 101 } }
  r
}

## 36 + 8 + 3 - 5
main := fn() -> u64 { u64(taken()) + refused() + flipped() - 5 }
## expect: run 42

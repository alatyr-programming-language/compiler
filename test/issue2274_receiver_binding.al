## #2274 (Types §4.5, MOD-3): the receiver passed by the address of its own place is a `match` binding of a
## struct payload, or an enum local. The shared IR refused both; `issue2274_receiver_autoref.al` has the
## struct local, the field and the pointer.
H := struct { b : u64, c : u64 }
E := enum { Off, On(u64) }

total := fn(h : ptr(H)) -> u64 { deref(h).b + deref(h).c }
on_level := fn(e : ptr(E)) -> u64 { match deref(e) { E::Off => { 0 }; E::On(n) => { n } } }
mk := fn(n : u64) -> Result(H, u64) {
  if n == 0 { return Result(H, u64).Err(1) }
  Result(H, u64).Ok(H(b = n, c = 1))
}

arm := fn() -> u64 {
  r := mk(30)
  match r {
    Result::Ok(h) => { return h.total() }
    Result::Err(e) => { return e }
  }
}

## 31 + 11
main := fn() -> u64 {
  e := E.On(11)
  arm() + e.on_level()
}
## expect: run 42

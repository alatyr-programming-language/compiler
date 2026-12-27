## #2570 — a primitive type's name that nothing binds is not a value in a lambda's body.
## A control: main answers the same before #2570.
main := fn() -> u64 {
  f := fn(x : u64) -> u64 {
    mut s : u64 = 0
    for i in 0..u8 { s += 1 }
    s + x
  }
  f(41)
}
## expect: reject "unbound name"

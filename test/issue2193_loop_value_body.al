## expect: run 42
## #2193: a generic instance used only in the body of a value loop, or only in its `break` value, is
## emitted. Each was an undefined reference at link.

idg := fn(T : type, v : T) -> T { v }
main := fn() -> u64 {
  mut acc : u64 = 0
  x : u64 = loop {
    acc = idg(u64, 21)
    break acc
  }
  y : u8 = loop { break idg(u8, 21) }
  if y != 21 { return 1 }
  x + acc
}

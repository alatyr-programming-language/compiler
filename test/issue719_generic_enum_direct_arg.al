## #719: a generic call's enum result passed directly as an argument.
C := enum { R, G, B }
pass := fn(T : type, v : T) -> T { v }
val := fn(c : C) -> u64 { match c { R => { return 1 }; G => { return 2 }; B => { return 3 } } return 0 }
main := fn() -> u64 {
  return val(pass(C, C.B)) + 39
}
## expect: run 42

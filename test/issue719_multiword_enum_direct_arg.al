## #719: a generic enum result passed directly as an argument, with a multi-word payload in one
## variant. issue719_generic_enum_direct_arg.al holds the single-word shape. 25 + 14 + 3 = 42.
C := enum { R(u64, u64), G(u64), B }
pass := fn(T : type, v : T) -> T { v }
val := fn(c : C) -> u64 {
  match c { R(a, b) => { return a * 2 + b }; G(a) => { return a }; B => { return 3 } }
  return 0
}
main := fn() -> u64 { val(pass(C, C.R(10, 5))) + val(pass(C, C.G(14))) + val(pass(C, C.B)) }
## expect: run 42

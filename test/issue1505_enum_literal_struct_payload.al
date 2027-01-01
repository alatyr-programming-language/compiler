## Issue #1505 / Control Flow §5.1, §5.3 — an enum literal passed as an argument carries its struct
## payload, so the first matching arm runs and reads the payload's own fields.
##
## On wasm the literal stored its payload through `$__tmp`, which the nested struct literal had moved:
## the callee got the struct's address, read a field as the discriminant and ran no arm. The program
## answered the value `r` was initialised with, without a diagnostic. Payload fields are now written
## in place after the discriminant. wasm still has no field read of a payload binding and traps on it
## (134), a known deviation. The exit code is the number of the first failing case.
S := struct { k : u64, m : u64 }
E := enum { A(S), B(u64), C }
f := fn(o : Option(S)) -> u64 {
  mut r : u64 = 0
  match o { Some(c) => { r = c.k * 10 + c.m } ; None => { r = 1 } }
  r
}
g := fn(o : E) -> u64 {
  match o { A(c) => { return c.k + c.m } ; B(x) => { return x } ; C => { return 5 } }
}
main := fn() -> u64 {
  if f(Option(S).Some(S(k = 7, m = 4))) != 74 { return 1 }
  if f(Option(S).Some(S(m = 3, k = 2))) != 23 { return 2 }
  if f(Option(S).None) != 1 { return 3 }
  if g(E.A(S(k = 30, m = 1))) != 31 { return 4 }
  if g(E.B(9)) != 9 { return 5 }
  if g(E.C) != 5 { return 6 }
  42
}
## expect: run 42

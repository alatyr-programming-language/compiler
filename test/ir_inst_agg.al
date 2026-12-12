## #1994 slice 3 (docs/ir.md §7.2 slice 6): a generic instance whose type argument is a struct or enum
## name is built by the shared IR when each parameter and the result is either that type parameter
## exactly (an aggregate, passed as the address of a caller-owned copy and returned in the result
## registers, as for a plain function) or a scalar; an IR-built caller calls it the same way.
##   * `pick(u64, S2)`: the result is the SECOND type parameter at a two-word struct (#1585: the
##     legacy callee and caller both carried word 0 only, so `v.b` was wrong and `bound` answered 12);
##   * `pick(u64, E)`: the same at a two-word enum with a payload;
##   * `id(S3)`: a three-word struct through one type parameter;
##   * `fst(S2)`: two aggregate parameters, the second returned;
##   * `via(S3)`: its body spells `T` (`id(T, x)`), so it stays legacy and calls the IR-built `id(S3)`.
## Each row is its own function, so one the IR does not take leaves the others measured. A dropped or
## swapped word answers its own code; 42 when all hold.
S2 := struct { a : u64, b : u64 }
S3 := struct { a : u64, b : u64, c : u64 }
E := enum { U, A(u64) }
pick := fn(A : type, B : type, a : A, b : B) -> B { b }
id := fn(T : type, x : T) -> T { x }
fst := fn(T : type, x : T, y : T) -> T { y }
via := fn(T : type, x : T) -> T { id(T, x) }
bound := fn() -> u64 {
  v := pick(u64, S2, 1, S2(a = 4, b = 2))
  if v.a * 10 + v.b != 42 { return 12 }
  0
}
code := fn(w : E) -> u64 {
  match w {
    U => { 13 }
    A(n) => { if n == 5 { 0 } else { 14 } }
  }
}
tagged := fn() -> u64 { code(pick(u64, E, 1, E.A(5))) }
three := fn() -> u64 {
  s := id(S3, S3(a = 1, b = 2, c = 3))
  if s.a + s.b + s.c != 6 { return 15 }
  if s.c != 3 { return 16 }
  0
}
second := fn() -> u64 {
  t := fst(S2, S2(a = 9, b = 9), S2(a = 3, b = 7))
  if t.a != 3 { return 17 }
  if t.b != 7 { return 18 }
  0
}
legacy := fn() -> u64 {
  u := via(S3, S3(a = 5, b = 6, c = 7))
  if u.c != 7 { return 19 }
  if u.a + u.b != 11 { return 20 }
  0
}
main := fn() -> u64 {
  r := bound() + tagged() + three() + second() + legacy()
  if r != 0 { return r }
  42
}
## expect: run 42

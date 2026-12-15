## #1994 slice 4 (docs/ir.md §7.2 slice 6): a generic instance whose signature APPLIES a generic enum to
## its type parameters (`Option(T)`, `Result(T, E)`) is built by the shared IR when every type argument is
## a built-in scalar name, not a pointer and not a float. The builder reads the spelling with each type
## parameter replaced by its argument (`Option(u8)`), so the parameter is that enum, passed as the address
## of a caller-owned copy, and such a result returns in the result registers, as for a plain function.
##   * `first_or(u8)`, `first_or(i32)`, `first_or(i64)`: an `Option(T)` parameter matched, its payload
##     read at the argument's width and signedness (a `u8` 200, an `i32` -5, an `i64` -9);
##   * `pass(u64)`: an `Option(T)` parameter returned as an `Option(T)` result;
##   * `is_ok(u16, u8)`, `ok_or(u16, u8)`: a `Result(T, E)` parameter over two type parameters;
##   * `mk(i64)`: `Option(T).Some(x)` is built into the instance's result type, `Option(i64)`, as an
##     enum literal is in a plain function (the literal's head names the same enum);
##   * `mkv(i64)`: its body spells `T` (`y : T`), so it stays legacy, and IR-built `main` receives its
##     `Option(i64)` result;
##   * `via(u8)`: its body spells `T` too, so it stays legacy, and passes an `Option(u8)` to the
##     IR-built `first_or(u8)`.
## Each check answers its own code; 42 when all hold.
## expect: run 42
first_or := fn(T : type, o : Option(T), d : T) -> T {
  match o { Some(v) => { v }; None => { d } }
}
pass := fn(T : type, o : Option(T)) -> Option(T) { o }
is_ok := fn(T : type, E : type, r : Result(T, E)) -> bool {
  match r { Ok(v) => { true }; Err(e) => { false } }
}
ok_or := fn(T : type, E : type, r : Result(T, E), d : T) -> T {
  match r { Ok(v) => { v }; Err(e) => { d } }
}
mk := fn(T : type, x : T) -> Option(T) { Option(T).Some(x) }
mkv := fn(T : type, x : T) -> Option(T) {
  y : T = x
  Option(T).Some(y)
}
via := fn(T : type, x : T) -> T {
  o := Option(T).Some(x)
  first_or(T, o, x)
}
main := fn() -> u64 {
  a : Option(u8) = Option(u8).Some(200)
  if first_or(u8, a, 1) != 200 { return 1 }
  b : Option(i32) = Option(i32).None
  if first_or(i32, b, -5) != -5 { return 2 }
  c := pass(u64, Option(u64).Some(77))
  match c { Some(v) => { if v != 77 { return 3 } }; None => { return 4 } }
  r : Result(u16, u8) = Result(u16, u8).Ok(65535)
  if not is_ok(u16, u8, r) { return 5 }
  if ok_or(u16, u8, r, 3) != 65535 { return 6 }
  e : Result(u16, u8) = Result(u16, u8).Err(9)
  if is_ok(u16, u8, e) { return 7 }
  if ok_or(u16, u8, e, 3) != 3 { return 8 }
  m := mk(i64, -9)
  if first_or(i64, m, 0) != -9 { return 9 }
  if via(u8, 9) != 9 { return 10 }
  n := mkv(i64, -3)
  if first_or(i64, n, 0) != -3 { return 11 }
  42
}

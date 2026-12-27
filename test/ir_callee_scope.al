## expect: run 42
## #1992: calls the shared IR resolves in a scope other than the plain name's. A method form is `f(x, …)`
## (Grammar §3.4), so with several modules declaring the name it means the one this module binds; a type or
## its alias before `::` names the module that declares the type, and a re-export the module it leads to.
##   * `methods`: by value, `in out`, through a pointer, a field of the same name, on a call's result;
##   * `heads`: `Option` and `Result`, an alias, and a function of this module with the callee's name;
##   * `facade`: a library module behind a `pub` alias.
module cs_other
pub math := std::math
get := fn(w : u64) -> u64 { w + 100 }
put := fn(in out w : u64, k : u64) { w = k + 100 }
read := fn(p : ptr(u64)) -> u64 { deref(p) + 100 }

module ir_callee_scope
Opt := Option
S := struct { read : u64, b : u64 }
get := fn(x : u64, k : u64) -> u64 { x * 10 + k }
put := fn(in out w : u64, k : u64) { w = k }
read := fn(p : ptr(S)) -> u64 { deref(p).b }
is_ok := fn(x : u64) -> bool { x == 1 }
bump := fn(in out n : u64) -> u64 { n = n + 1  n }
methods := fn(k : u64) -> u64 {
  mut x : u64 = 1
  x.put(k)
  if x != k { return 1 }
  s := S(read = 7, b = 9)
  if s.read() != 9 or s.read != 7 { return 2 }
  mut n : u64 = 3
  if bump(n).get(bump(n)) != 45 { return 3 }
  0
}
heads := fn(o : Option(u64), r : Result(u64, u64)) -> u64 {
  if not Result::is_ok(u64, u64, r) or is_ok(2) { return 4 }
  if Option::is_none(u64, o) { return 5 }
  Opt::unwrap(u64, o) + Result::unwrap(u64, u64, r)
}
facade := fn(x : f64) -> f64 { cs_other::math::floor(x) }
main := fn() -> u64 {
  m := methods(5)
  if m != 0 { return m }
  if facade(7.9) != 7.0 { return 6 }
  heads(Option(u64).Some(40), Result(u64, u64).Ok(2))
}

## Epic #1992, #1994 — a generic instance at `str` (`Vec(str)`, `Option(str)`, a `T` parameter). A `str` is a
## `{ptr, len}` pair and travels as a plain function's `str` does. `Vec`'s growth copies the live elements, so
## the third push reads the first two back from a moved buffer.
## `check_ir_took` pins which instances the shared IR builds.
##
## Parent (x86_64): the same answer from the legacy emitter; no instance at `str` was built.
## expect: run 42
lens := fn(T : type, x : T, n : u64) -> u64 {
  return n + u64(size(T))
}
same := fn(T : type, x : T) -> T { x }

keep := fn(T : type, x : T, p : ptr(mut T)) -> usize {
  deref(p) = x
  return size(T)
}
main := fn() -> u64 {
  mut m := std::os::arena(65536).expect("arena")
  mut ar := m.region()
  mut v := alloc::vec::with_capacity(str, ptr(ar), 2)
  a := v.push("forty").expect("push")
  b := v.push("two").expect("push")
  c := v.push("!").expect("push")
  if v.len != 3 or c != 3 { return 1 }
  if alloc::vec::at(str, ptr(v), 0) != "forty" { return 2 }
  if alloc::vec::at(str, ptr(v), 1) != "two" { return 3 }
  if alloc::vec::at(str, ptr(v), 2) != "!" { return 4 }
  mut s : str = "short"
  if keep(str, "a longer text", ptr(s)) != 16 { return 5 }
  if s != "a longer text" or s.len != 13 { return 6 }
  if lens(str, s, 26) != 42 { return 7 }
  t := same(str, s)
  if t != s or t.len != 13 { return 8 }
  return 42
}

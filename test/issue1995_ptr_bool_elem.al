## #1995: `ptr(a[i])` of a `bool` element read by a function the legacy emitter builds (a float local). That
## reader takes more than the element's byte, so the caller must lay the array out as it does (Memory §4.1):
## built by the shared IR, `a[0]` read its neighbour too, and `false` answered `true`.
rl := fn(p : ptr(bool)) -> bool {
  x : f64 = 1.0
  if x > 2.0 { return false }
  deref(p)
}
main := fn() -> u64 {
  a : [bool; 2] = [false, true]
  if rl(ptr(a[0])) { return 1 }
  if not rl(ptr(a[1])) { return 2 }
  42
}
## expect: run 42

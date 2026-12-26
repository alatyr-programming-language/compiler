## e2e / #1706 — the issue's own program: a read through `ptr(g)` of an immutable module scalar.
g : u64 = 2
main := fn() -> u8 {
  p := ptr(g)
  u8(deref(p) + 40)
}
## expect: run 42

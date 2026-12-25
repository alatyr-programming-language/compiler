## Issue #2276 / Type System §4.5, §9.4 — `Box(u8)` is not `Box(u64)`: its address does not fit a
## `ptr(Box(u64))` slot.
Box := fn(T : type) -> type { struct { v : T, w : u64 } }
sum := fn(b : ptr(Box(u64))) -> u64 { deref(b).v + deref(b).w }
f := fn(b : Box(u8)) -> u64 {
  b.sum()
}
main := fn() -> u64 { f(Box(u8)(v = 40, w = 2)) }
## expect: reject "type mismatch" "at line 6"

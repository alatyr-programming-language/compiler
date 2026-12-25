## #1798: `deref(b.p)` read whole, where `b` is a by-value parameter of a program's generic struct
## instance and `p` its `ptr(T)` field. Memory §4.3: a whole read through `deref` copies the pointee, so
## the answer is 4 + 2 + 36. The instance `Box(S)` is laid out through its type argument (Types §5/§6:
## two 8-byte words, `p` at byte 0, `k` at byte 8); `main` crosses it by value from legacy code (a
## floating-point local, which the shared IR does not build, keeps `main` on the legacy emitter).
S := struct { a : u64, b : u64 }
Box := fn(T : type) -> type { struct { p : ptr(T), k : u64 } }
generic_field := fn(b : Box(S)) -> u64 {
  v := deref(b.p)
  v.a + v.b + b.k
}
main := fn() -> u64 {
  f : f64 = 1.5
  if f > 2.0 { return 99 }
  mut s := S(a = 4, b = 2)
  b := Box(S)(p = ptr(s), k = 36)
  generic_field(b)
}
## expect: run 42
## The `ir_cross` row in scripts/e2e.sh keeps the legacy side legacy once the shared IR builds a float local.

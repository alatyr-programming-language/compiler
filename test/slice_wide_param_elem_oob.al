## #1181 — an index into a `Slice(Slice(u64))` parameter is checked against the view's length (Types §7):
## `xs` holds no element, so `xs[1]` traps before anything is read through its pointer. x86_64 refused the
## program until its functions were built from the shared IR (#1992).
f := fn(xs : Slice(Slice(u64))) -> u64 {
  u64(xs[1].len) * 10 + u64(xs[0].len)
}

main := fn() -> u64 {
  f(Slice(Slice(u64))(ptr = unchecked bitcast(ptr(Slice(u64)), 8), len = 0))
}
## expect: trap

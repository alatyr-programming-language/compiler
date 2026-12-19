## e2e / issue #1712 — an `in out` / `out` scalar parameter denotes the caller's place (Functions §2.3).
##
## The first function below must write the caller's local `v`; the second hands its own `in out`
## parameter on to the first (the caller's address it already holds); the third writes an `out`
## parameter. On wasm the legacy emitter passed the VALUE of `v`, so the write was lost (12 where 42 was
## due), and since #1694 the legacy callee traps at the write instead (run/134). The shared IR passes the
## address of the caller's place; wasm now selects such a function from the IR whenever every caller of
## it is selected there too, so both ends of the call agree (`ir::ap_set_place`). x86_64, aarch64 and
## riscv64 answered 42. The plan finds callers by the functions' names in the source text, so these
## names occur nowhere else (not in this comment, not in `lib/`).
## `v` goes 12 → 42, `w` goes 1 → 31 → 61, and `z` is set to 3. The program answers `v`, 42, only
## when every write landed; each miss owns its own code from 100 up.
add_thirty := fn(in out x : u64) { x = x + 30 }
add_thirty_twice := fn(in out y : u64) {
  add_thirty(y)
  add_thirty(y)
}
set_three := fn(out r : u64) { r = 3 }

main := fn() -> u64 {
  mut v : u64 = 12
  add_thirty(v)
  if v != 42 { return 100 }
  mut w : u64 = 1
  add_thirty_twice(w)
  if w != 61 { return 101 }
  mut z : u64 = 0
  set_three(z)
  if z != 3 { return 102 }
  v
}
## expect: run 42

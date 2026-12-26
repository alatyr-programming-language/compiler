## e2e / issue #441 (control) — an AGGREGATE bitcast target is no machine word (Types §4.4).
##
## Issue #441's fix makes a preserved POINTER target the machine-word identity on aarch64 and riscv64. The
## parser preserves a third non-scalar shape — a bare USER TYPE name, `bitcast(B, a)` — which is not one
## machine word: `emit_a64_expr` / `emit_rv_expr` deliver one word, so those legacy emitters fail loud on it.
## Since #1992 the shared IR builds it on every target, and every target answers 42.
##
## 42 means the reinterpretation held; a miss owns 30, never a sum or a product.
Src := struct { x : u64, y : u64 }
Dst := struct { p : u64, q : u64 }

main := fn() -> u64 {
  a := Src(x = 42, y = 3)
  b := bitcast(Dst, a)
  if b.p != 42 { return 30 }
  return 42
}

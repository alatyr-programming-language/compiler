## e2e / issue #1991 — a module-level const read resolves in the module whose TEXT spells it.
##
## `m::X` names `m`'s `X` and a bare `X` names THIS module's `X` (Modules §2/§3), so `X * 4` is 32
## and not the 28 that `m`'s 7 gives: the program answers 45, of which 32 come from this module's own
## `X : u64 = m::X + 1`. The aarch64, riscv64 and wasm emitters named a module-level global by its
## BARE source identifier and addressed that label for every read; this module's `X` has no cell of
## its own (a `Bin` initializer is not a scalar literal, so the twins' `.data` loop skips it), so the
## read reached `m`'s cell and the program answered 41 (#1991; the same shape at 1 for 2 in
## `issue926_const_qualified_same_name_ok.al`). x86_64 folds the const's VALUE into the use
## (`lower::const_rhs` → `module_const_value` → `global_ref_candidate`, module-aware) and answered 45
## all along; the fix gives the three twins that one answer, in `lower_layout::const_ref_int_value`.
##
## `shadowed` is the CONTROL that keeps the fold honest: a local that binds the same name outranks the
## module const at the read, so it answers 6 on every backend and on the parent too — a fold that
## fired on the whole shape would take this row red with it. The fold fires only where two modules
## spell the name, so a unique-named const keeps the cell it addresses today (#1189/#1204 own the
## const-to-const fold of a unique name). NON-VACUOUS: measured on omen with the seed 0.8.13 at the
## parent `ca5252d7`, aarch64 / riscv64 / wasm answer 41 and x86_64 answers 45; on the parent the
## aarch64 read of `X` emits `adrp x0, X` + `ldr x0, [x0]`, which is `m`'s cell.
module m
pub X : u64 = 7

module issue1991_qualified_const_same_name_fold
X : u64 = m::X + 1

shadowed := fn() -> u64 {
  mut X : u64 = 3
  return X * 2
}

main := fn() -> u64 {
  mut a : u64 = X * 4
  mut b : u64 = m::X
  mut c : u64 = shadowed()
  return a + b + c
}
## expect: run 45

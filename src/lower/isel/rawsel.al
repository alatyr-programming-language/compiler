## selfhost::lower::isel::rawsel — raw machine instructions in the x86_64 selector (#1992, `ir::rawins`).
##
## A child of `lower::isel` (Modules §3): it reaches the `sx_*` helpers by bare name.

## One instruction, by the one writer the legacy emitter uses.
pub sxr_raw := fn(in out sb : rt::StrBuf, x : SxX, ip : ptr(mut ir::IrInst), a : rt::Arena) -> bool {
  lower_asm::emit_raw_text(ir::rawins::raw_node(ip), sb, x.src, a)
  true
}
## An `@abi(naked)` function after its label: its instructions and nothing else (Functions §6.4).
pub sxr_naked := fn(in out sb : rt::StrBuf, x : SxX, a : rt::Arena) -> bool {
  sx_put(sb, ":\n")
  mut i : usize = 0
  while i < ir::fn_ninst(x.f) {
    ip := ir::fn_inst(x.f, i)
    if not ir::rawins::op_is_raw(ir::i_op(ip)) { return false }
    if not sxr_raw(sb, x, ip, a) { return false }
    i = i + 1
  }
  true
}

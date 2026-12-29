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
## Whether the function writes an instruction of its own. Which registers it names only its text says.
pub sxr_any := fn(x : SxX) -> bool {
  mut i : usize = 0
  while i < ir::fn_ninst(x.f) {
    if ir::rawins::op_is_raw(ir::i_op(ir::fn_inst(x.f, i))) { return true }
    i = i + 1
  }
  false
}
## The bytes `sxr_keep` needs at the bottom of the frame: five words, rounded to the frame's 16.
pub SXR_KEEP : i64 = 48
## Save or restore the callee-saved registers (ABI appendix §4.1) that an instruction of the source may
## change: all five, as `emit_fn` does (#794). `low` is the bytes from %rbp down to the frame's bottom.
pub sxr_keep := fn(in out sb : rt::StrBuf, low : i64, save : bool) {
  for k in 0..5 {
    r := ir_phys_name(ir_csreg_id(usize(k)))
    sx_put(sb, "  movq ")
    if save { sx_put(sb, r); sx_put(sb, ", ") }
    sx_int(sb, 8 * i64(k) - low)
    sx_put(sb, "(%rbp)")
    if not save { sx_put(sb, ", "); sx_put(sb, r) }
    sx_put(sb, "\n")
  }
}

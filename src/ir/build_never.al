## selfhost::ir::build_never — functions that never return (#1992).
##
## `Never` is the type of a computation that yields no value because control does not come back (Stdlib
## appendix §3.7), and a call of a function of that type diverges the block it stands in (Control Flow §3,
## §9). In the IR such a function has no result and holds no `ret`, and a call of one is followed by
## `trap never`, the terminator the verifier wants there (V7). The trap is dead code while the callee keeps
## its type. A callee that came back all the same (an `exit` a kernel filter refuses) stops there instead of
## running into the code laid out after the call.
## (A child module of `ir`, like `fglobal`; the hooks stand in `src/ir/build.al`.)

## Is the type spelled `[s, s+n)` the built-in `Never`? A type the program declares under that name is not.
pub never_named := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize) -> bool {
  if n != 5 or str_at((src + s), 5) != "Never" { return false }
  lower_layout::struct_decl_of(decls, src, s, n) < 0 and lower_layout::enum_decl_of(decls, src, s, n) < 0
    and lower_layout::brand_underlying(decls, src, s, n).n == 0
}
## Does function `d` never return?
pub decl_never := fn(decls : ptr(rt::Vec), src : ptr(u8), d : Decl) -> bool {
  d.is_fn and never_named(decls, src, d.ret_ts, d.ret_tl)
}
## End the block after the call at source offset `span` of a function that never returns. The caller marks
## the block terminated.
pub never_end := fn(f : ptr(mut IrFn), in out a : rt::Arena, span : usize) {
  mut it := inst0(Op.OpTrap)
  it.tk = TrapKind.TkNever
  set_span(it, span)
  i := emit(f, a, it)
}
## Does `f` hold a `ret`? A function of type `Never` may not: the builder gives one to a body it sees
## falling through, or to a `return`, and refuses the function then (`ib_build_body`).
pub fn_returns := fn(f : ptr(mut IrFn)) -> bool {
  mut i : usize = 0
  while i < fn_ninst(f) {
    match i_op(fn_inst(f, i)) {
      OpRet => { return true }
      ## wildcard-ok: asks for ONE op among all of `Op`; a new op is not a `ret`
      _ => {}
    }
    i = i + 1
  }
  false
}

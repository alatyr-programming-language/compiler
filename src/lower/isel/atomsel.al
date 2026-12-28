## selfhost::lower::isel::atomsel — `atomic` in the x86_64 selector (#1992, `ir::atomics`).
##
## Every access has the width of its type. An aligned load is atomic by itself; `xchg` with memory and every
## instruction under `lock` are full barriers, and so is `mfence`, so each one is `seq_cst`.
## A child of `lower::isel` (Modules §3): it reaches the `sx_*` helpers by bare name.
(AtK) := ir::atomics

## The instruction suffix of a `ty` access, and the name of `r` at that width.
sxa_suffix := fn(ty : ir::Kty) -> Option(str) {
  match ty {
    KI8 => { Option(str).Some("b") }; KI16 => { Option(str).Some("w") }; KI32 => { Option(str).Some("l") }
    KI64 | KPtr => { Option(str).Some("q") }
    KBool | KF32 | KF64 | KNone => { Option(str).None }
  }
}
sxa_reg := fn(r : SxR, ty : ir::Kty) -> str {
  match ty {
    KI8 => { sx_rb(r) }; KI16 => { sx_rw(r) }; KI32 => { sx_rd(r) }
    KI64 | KPtr | KBool | KF32 | KF64 | KNone => { sx_rq(r) }
  }
}
## `  <op><suffix> <r at ty>, (%rcx)` — the one memory form of the ops below.
sxa_mem := fn(in out sb : rt::StrBuf, op : str, sf : str, r : SxR, ty : ir::Kty) {
  sx_put(sb, "  "); sx_put(sb, op); sx_put(sb, sf); sx_put(sb, " "); sx_put(sb, sxa_reg(r, ty)); sx_put(sb, ", (%rcx)\n")
}
## `fetch_and`, `fetch_or`, `fetch_xor`: x86_64 has none that returns the old value, so a compare-and-swap is
## repeated until no other thread wrote in between. The operand is in %rsi; the old value is left in %rax.
sxa_loop := fn(in out sb : rt::StrBuf, op : str, sf : str, ty : ir::Kty) {
  sx_put(sb, "  mov"); sx_put(sb, sf); sx_put(sb, " (%rcx), "); sx_put(sb, sxa_reg(SxR.XrAx, ty))
  sx_put(sb, "\n1:\n  movq %rax, %rdx\n  "); sx_put(sb, op); sx_put(sb, "q %rsi, %rdx\n")
  sxa_mem(sb, "lock cmpxchg", sf, SxR.XrDx, ty)
  sx_put(sb, "  jne 1b\n")
}
## Value `j` of the op into `r`.
sxa_arg := fn(in out sb : rt::StrBuf, x : SxX, ip : ptr(mut ir::IrInst), r : SxR, j : usize) {
  sx_ldv(sb, r, sx_slot(ir::pool_get(x.f, ir::i_pool(ip) + j)))
}
pub sxa_atomic := fn(in out sb : rt::StrBuf, x : SxX, ip : ptr(mut ir::IrInst)) -> bool {
  k : AtK = ir::atomics::i_at(ip)
  if ir::atomics::at_is_fence(k) { sx_put(sb, "  mfence\n"); return true }
  ty : ir::Kty = ir::i_ty(ip)
  so : Option(str) = sxa_suffix(ty)
  mut sf : str = ""
  match so { Some(s) => { sf = s }; None => { return false } }
  if not sx_lda(sb, SxR.XrCx, ip) { return false }
  match k {
    AtLoad => { return sx_load(sb, x, ip) }
    AtStore => { sxa_arg(sb, x, ip, SxR.XrAx, 0); sxa_mem(sb, "xchg", sf, SxR.XrAx, ty); return true }
    AtSwap => { sxa_arg(sb, x, ip, SxR.XrAx, 0); sxa_mem(sb, "xchg", sf, SxR.XrAx, ty) }
    AtAdd => { sxa_arg(sb, x, ip, SxR.XrAx, 0); sxa_mem(sb, "lock xadd", sf, SxR.XrAx, ty) }
    AtSub => { sxa_arg(sb, x, ip, SxR.XrAx, 0); sx_put(sb, "  negq %rax\n"); sxa_mem(sb, "lock xadd", sf, SxR.XrAx, ty) }
    AtAnd => { sxa_arg(sb, x, ip, SxR.XrSi, 0); sxa_loop(sb, "and", sf, ty) }
    AtOr => { sxa_arg(sb, x, ip, SxR.XrSi, 0); sxa_loop(sb, "or", sf, ty) }
    AtXor => { sxa_arg(sb, x, ip, SxR.XrSi, 0); sxa_loop(sb, "xor", sf, ty) }
    AtCas => { sxa_arg(sb, x, ip, SxR.XrAx, 0); sxa_arg(sb, x, ip, SxR.XrDx, 1); sxa_mem(sb, "lock cmpxchg", sf, SxR.XrDx, ty) }
    AtFence | AtNone => { return false }
  }
  sg : ir::Sgn = ir::i_sg(ip)
  if not sx_canon(sb, SxR.XrAx, ty, sg) { return false }
  sx_strax(sb, ip)
}

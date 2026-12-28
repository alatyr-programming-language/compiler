## selfhost::aarch64::isel — the AArch64 instruction selector over the shared IR (`docs/ir.md` §6,
## `docs/ir-slice-1.md` §4, slice 1c).
##
## A function the IR builder BUILT and the verifier accepted is emitted from its IR here instead of by
## `emit_a64_fn`; every other function keeps its legacy emission (owner decision D7). The selector is
## target text only: it never reads the AST. Every width and signedness decision it makes is read from
## the IR value's attributes (§3.8) — the instruction's `ty`/`sg` (a width op's `sg` is its source's) and the destination
## vreg's recorded type — never re-derived.
##
## Frame slots first (§6): vreg `k` lives in the 8-byte slot `[x29, #16 + 8k]`. Each instruction
## loads its operands into scratch registers (x9, x10), computes into x11 (x12 a temporary) and stores
## the full 64-bit result: canonical form is the builder's job (V3), and `ext`/`fit` are the only width
## instructions this file emits for an operation. A trap is `brk #0` with `// trap <kind> <file>:<line>:<col>`.
##
## The convention is the target's existing one for the scalar class (`docs/ir-slice-1.md` §3):
## arguments in x0..x7, the result in x0, the legacy label (`a64_emit_fn_label`), so an IR-built and a
## legacy-emitted function call each other. Both ends of a call re-canonicalize a narrow value from its
## IR type (a parameter at entry, a result after the `bl`), because a legacy peer does not promise it.
##
## Frame objects (slice 3a: struct locals and aggregate temporaries, `docs/ir.md` §3.3) follow the vreg
## slots, each at its alignment (`ir::frame_place`); an address operand `$k` is `x29 + <its offset>`.
## `load`/`store` take the width from the IR type, `copy`/`zero` move whole words when the size is a
## multiple of 8 and bytes otherwise.
##
## The ninth and later argument words of a call travel on the stack: each in its own eight bytes, the
## ninth at the callee's entry `sp`, the caller releasing them after the call (AAPCS64's slots for an
## integer class, ABI appendix §4.4). Only between two IR-built functions (`SaPeer.SpIr`): a legacy peer's
## classes and slots are its own.
##
## A selector may REFUSE a function (an op it does not select, more than 8 parameters beside a legacy
## peer, a frame past the addressing range); the caller then rewinds the output and emits the function
## the legacy way, or reports it (`aarch64::irprog`).
(Decl) := ast

## What one function is selected against: the IR, the program its symbols index, the source, the
## declaration list, a per-program function number for local labels, the function's own name span
## (the location of a trap that carries none), the region stack (opener instruction indices), and the
## placement of the frame objects (`ir::frame_place`: one byte offset from x29 per object, then the end).
## `peer` says which emitter the function's callers and callees come from; `inst` is the function's index
## in mono's list when it is a generic instance.
SaX := struct { peer : SaPeer, inst : Option(usize), f : ptr(mut ir::IrFn), p : ir::IrProg, src : ptr(u8), decls : ptr(rt::Vec), fid : usize, fspan : usize, stk : ptr(mut ir::WBuf), fobj : ptr(mut ir::WBuf) }

## What the other end of a call may be. `SpMixed`: a legacy-emitted function (`emit_a64_program`), so a
## shape the two emitters pass or lay out differently is refused. `SpIr`: an IR-built function only
## (`aarch64::irprog`, #2188), so both ends follow the IR's convention and those refusals do not apply.
SaPeer := enum { SpMixed, SpIr }
sa_mixed := fn(x : SaX) -> bool { match x.peer { SpMixed => { true }; SpIr => { false } } }

## The number of the next function this selector emits, for its `.Lir<n>_<k>` labels.
mut SA_FN : usize = 0

sa_put := fn(in out sb : rt::StrBuf, s : str) { k := rt::push_str(sb, s) }

## Whether the text is for Mach-O and Apple's `as` (`Machine.Macos`, #2206) and not for ELF and GNU `as`.
## Only `aarch64::irprog` sets it, for the one program it emits. The two differ in the prefix of a symbol,
## the spelling of a local label and of a page address, the read-only section and system calls.
mut SA_MACHO : bool = false
pub sa_set_macho := fn(on : bool) { SA_MACHO = on }
pub sa_macho := fn() -> bool { SA_MACHO }
## What a symbol starts with: Mach-O spells the C name `f` as `_f`, and `libSystem`'s names follow it.
pub sa_sym_pre := fn(in out sb : rt::StrBuf) { if SA_MACHO { sa_put(sb, "_") } }
## What the label of a module global starts with. Under Mach-O it holds a `.`, which no C name has: a global
## keeps its bare name, and `exit` or `write` would take the place of `libSystem`'s function.
pub sa_glob_pre := fn(in out sb : rt::StrBuf) { if SA_MACHO { sa_put(sb, "_g.") } }
## What an assembler-local label starts with.
sa_loc_pre := fn(in out sb : rt::StrBuf) { if SA_MACHO { sa_put(sb, "Lir") } else { sa_put(sb, ".Lir") } }
## The two halves of an address, around the label each names: `adrp x11, <l>`, then the low 12 bits.
sa_page_lo := fn(in out sb : rt::StrBuf) {
  if SA_MACHO { sa_put(sb, "@PAGE\n  add x11, x11, ") } else { sa_put(sb, "\n  add x11, x11, :lo12:") }
}
sa_page_end := fn(in out sb : rt::StrBuf) { if SA_MACHO { sa_put(sb, "@PAGEOFF\n") } else { sa_put(sb, "\n") } }
sa_int := fn(in out sb : rt::StrBuf, n : i64) { k := rt::push_int(sb, n) }
sa_u := fn(in out sb : rt::StrBuf, n : usize) { k := rt::push_int(sb, i64(n)) }

## The frame byte offset of vreg `v`'s slot.
sa_off := fn(v : usize) -> i64 { 16 + i64(v) * 8 }
## The most vregs a frame may hold: `ldr x, [x29, #imm]` addresses at most 32760 bytes.
SA_MAX_VREGS : usize = 4000
## The largest frame the prologue's `mov x9, #<frame>` encodes (a 16-bit immediate).
SA_MAX_FRAME : i64 = 65520
## How many argument words travel in registers, x0..x7.
SA_REG_ARGS : usize = 8

## `  ldr <reg>, [x29, #<slot of v>]` / `  str …`.
sa_ldv := fn(in out sb : rt::StrBuf, reg : str, v : usize) {
  sa_put(sb, "  ldr "); sa_put(sb, reg); sa_put(sb, ", [x29, #"); sa_int(sb, sa_off(v)); sa_put(sb, "]\n")
}
sa_stv := fn(in out sb : rt::StrBuf, reg : str, v : usize) {
  sa_put(sb, "  str "); sa_put(sb, reg); sa_put(sb, ", [x29, #"); sa_int(sb, sa_off(v)); sa_put(sb, "]\n")
}
## Load an operand (a vreg or an immediate) into `reg`. Any other operand kind is not a value here.
sa_ld := fn(in out sb : rt::StrBuf, reg : str, k : ir::OpndK, v : i64) -> bool {
  match k {
    OkVReg => { sa_ldv(sb, reg, usize(v)); true }
    OkImm => { sa_put(sb, "  ldr "); sa_put(sb, reg); sa_put(sb, ", ="); sa_int(sb, v); sa_put(sb, "\n"); true }
    OkNone | OkFrame | OkSym | OkFn | OkLabel | OkLit => { false }
  }
}
sa_lda := fn(in out sb : rt::StrBuf, reg : str, ip : ptr(mut ir::IrInst)) -> bool { sa_ld(sb, reg, ir::i_ak(ip), ir::i_av(ip)) }
sa_ldb := fn(in out sb : rt::StrBuf, reg : str, ip : ptr(mut ir::IrInst)) -> bool { sa_ld(sb, reg, ir::i_bk(ip), ir::i_bv(ip)) }
## The destination vreg of `ip`, if it defines one.
sa_dst := fn(ip : ptr(mut ir::IrInst)) -> Option(usize) {
  match ir::i_dk(ip) {
    OkVReg => { Option(usize).Some(usize(ir::i_dv(ip))) }
    OkNone | OkImm | OkFrame | OkSym | OkFn | OkLabel | OkLit => { Option(usize).None }
  }
}
## Store x11 into `ip`'s destination.
sa_st11 := fn(in out sb : rt::StrBuf, ip : ptr(mut ir::IrInst)) -> bool {
  dv : Option(usize) = sa_dst(ip)
  match dv { Some(d) => { sa_stv(sb, "x11", d); true }; None => { false } }
}

## `.Lir<fn>_<k>` — the one label family of a selected function. A region opener at instruction `k`
## names its label by `k`: a `block`'s end, a `loop`'s head, an `if`'s false arm, an `else`'s join.
sa_lbl := fn(in out sb : rt::StrBuf, x : SaX, k : usize) { sa_loc_pre(sb); sa_u(sb, x.fid); sa_put(sb, "_"); sa_u(sb, k) }
sa_def_lbl := fn(in out sb : rt::StrBuf, x : SaX, k : usize) { sa_lbl(sb, x, k); sa_put(sb, ":\n") }
sa_ret_lbl := fn(in out sb : rt::StrBuf, x : SaX) { sa_loc_pre(sb); sa_u(sb, x.fid); sa_put(sb, "_ret") }
## `.Lir<fn>_s<k>` — the label of the function's `str` literal `k` (#1576).
sa_lit_lbl := fn(in out sb : rt::StrBuf, x : SaX, k : usize) { sa_loc_pre(sb); sa_u(sb, x.fid); sa_put(sb, "_s"); sa_u(sb, k) }
## The function's `str` literals, each its bytes under `sa_lit_lbl` in `.rodata` (see `lower::isel`'s
## `sx_lits`).
sa_lits := fn(in out sb : rt::StrBuf, x : SaX) {
  n := ir::prog_nlits(x.p)
  if n == 0 { return }
  if SA_MACHO { sa_put(sb, "  .pushsection __TEXT,__const\n") } else { sa_put(sb, "  .pushsection .rodata\n") }
  mut k : usize = 0
  while k < n {
    sa_lit_lbl(sb, x, k)
    sa_put(sb, ":\n")
    ir::put_lit_data(sb, x.p, k)
    k = k + 1
  }
  sa_put(sb, "  .popsection\n")
}

## `  brk #0 // trap <kind> <file>:<line>:<col>` (§3.6).
sa_trap := fn(in out sb : rt::StrBuf, x : SaX, tk : ir::TrapKind, ip : ptr(mut ir::IrInst)) {
  tn := ir::trap_name(tk)
  sa_put(sb, "  brk #0 // trap ")
  sa_put(sb, tn)
  sa_put(sb, " ")
  ir::put_inst_loc(sb, x.src, ip, x.fspan)
  sa_put(sb, "\n")
}

## `rd ← canonical(rs)` at type `ty` with signedness `sg` (§3.2): a narrow integer is sign- or
## zero-extended from its width, a 64-bit value, a `bool` and a pointer are already their word.
sa_canon := fn(in out sb : rt::StrBuf, xd : str, wd : str, xs : str, ws : str, ty : ir::Kty, sg : ir::Sgn) -> bool {
  match ty {
    KI8 => { sa_narrow(sb, xd, wd, ws, sg, "  sxtb ", "  uxtb ") }
    KI16 => { sa_narrow(sb, xd, wd, ws, sg, "  sxth ", "  uxth ") }
    KI32 => { sa_narrow(sb, xd, wd, ws, sg, "  sxtw ", "  mov ") }
    KI64 | KBool | KPtr => { sa_put(sb, "  mov "); sa_put(sb, xd); sa_put(sb, ", "); sa_put(sb, xs); sa_put(sb, "\n"); true }
    KF32 | KF64 | KNone => { false }
  }
}
## A narrow extension: `<sext> xd, ws` for a signed type, `<zext> wd, ws` (which clears the upper word)
## for an unsigned one. A narrow integer always carries a signedness.
sa_narrow := fn(in out sb : rt::StrBuf, xd : str, wd : str, ws : str, sg : ir::Sgn, sext : str, zext : str) -> bool {
  match sg {
    SgS => { sa_put(sb, sext); sa_put(sb, xd); sa_put(sb, ", "); sa_put(sb, ws); sa_put(sb, "\n"); true }
    SgU => { sa_put(sb, zext); sa_put(sb, wd); sa_put(sb, ", "); sa_put(sb, ws); sa_put(sb, "\n"); true }
    SgNone => { false }
  }
}
## Canonicalize slot `v` in place, from its recorded type (a parameter at entry, a call's result).
sa_canon_slot := fn(in out sb : rt::StrBuf, x : SaX, v : usize, reg_x : str, reg_w : str) -> bool {
  ty : ir::Kty = ir::vreg_ty(x.f, v)
  sg : ir::Sgn = ir::vreg_sg(x.f, v)
  if not ir::kty_is_narrow(ty) { return true }
  sa_ldv(sb, reg_x, v)
  if not sa_canon(sb, reg_x, reg_w, reg_x, reg_w, ty, sg) { return false }
  sa_stv(sb, reg_x, v)
  true
}

## How a comparison's operands are read: as signed or unsigned integers, or as floats after `fcmp`.
pub A64Cmp := enum { CkSigned, CkUnsigned, CkFloat }
## The AArch64 condition code of a comparison predicate — the one table, read by the selector and by
## the legacy `a64_cond`/`a64_ucond`/`a64_fcond`. An unsigned ordering uses the carry conditions, so
## `0 < u64::MAX` reads true. After `fcmp` the ordered predicates read false on an unordered result
## (C=1, V=1), `ne` true.
pub a64_cc_code := fn(c : ir::Cc, k : A64Cmp) -> Option(str) {
  match c {
    CcEq => { Option(str).Some("eq") }
    CcNe => { Option(str).Some("ne") }
    CcLt => { match k { CkSigned => { Option(str).Some("lt") }; CkUnsigned => { Option(str).Some("lo") }; CkFloat => { Option(str).Some("mi") } } }
    CcLe => { match k { CkSigned => { Option(str).Some("le") }; CkUnsigned => { Option(str).Some("ls") }; CkFloat => { Option(str).Some("ls") } } }
    CcGt => { match k { CkSigned => { Option(str).Some("gt") }; CkUnsigned => { Option(str).Some("hi") }; CkFloat => { Option(str).Some("gt") } } }
    CcGe => { match k { CkSigned => { Option(str).Some("ge") }; CkUnsigned => { Option(str).Some("hs") }; CkFloat => { Option(str).Some("ge") } } }
    CcNone => { Option(str).None }
  }
}
## How an integer `cmp` reads its operands: its spelled signedness. Equality spells none and reads
## the words either way; an ordering without one is not a comparison this selector selects.
sa_cmp_kind := fn(c : ir::Cc, sg : ir::Sgn) -> Option(A64Cmp) {
  match sg {
    SgS => { Option(A64Cmp).Some(A64Cmp.CkSigned) }
    SgU => { Option(A64Cmp).Some(A64Cmp.CkUnsigned) }
    SgNone => {
      match c {
        CcEq | CcNe => { Option(A64Cmp).Some(A64Cmp.CkSigned) }
        CcLt | CcLe | CcGt | CcGe | CcNone => { Option(A64Cmp).None }
      }
    }
  }
}

## ── the operations ──

sa_const := fn(in out sb : rt::StrBuf, ip : ptr(mut ir::IrInst)) -> bool {
  if not sa_lda(sb, "x11", ip) { return false }
  sa_st11(sb, ip)
}
sa_mov := fn(in out sb : rt::StrBuf, ip : ptr(mut ir::IrInst)) -> bool {
  if not sa_lda(sb, "x11", ip) { return false }
  sa_st11(sb, ip)
}
## `+ - *` at 64 bits. `chk` traps `overflow` on the operation's own signedness: `adds`/`subs` set V
## for a signed and C for an unsigned overflow; a product overflows when its high word is not the
## sign (signed) or zero (unsigned) extension of its low word.
sa_arith := fn(in out sb : rt::StrBuf, x : SaX, ip : ptr(mut ir::IrInst), o : ir::Op) -> bool {
  if not ir::kty_eq(ir::i_ty(ip), ir::Kty.KI64) { return false }
  if not sa_lda(sb, "x9", ip) or not sa_ldb(sb, "x10", ip) { return false }
  md : ir::Mode = ir::i_md(ip)
  if not ir::mode_is_chk(md) {
    match o {
      OpAdd => { sa_put(sb, "  add x11, x9, x10\n") }
      OpSub => { sa_put(sb, "  sub x11, x9, x10\n") }
      OpMul | OpConst | OpFConst | OpAddrSym | OpAddrFrame | OpFnAddr | OpMov | OpDiv | OpRem | OpAnd | OpOr | OpXor
        | OpNot | OpNeg | OpShl | OpShr | OpRotl | OpRotr | OpExt | OpFit | OpTrunc | OpCmp | OpFCmp | OpFAdd | OpFSub
        | OpFMul | OpFDiv | OpFNeg | OpIToF | OpFToI | OpFExt | OpFDemote | OpBits | OpLoad | OpStore | OpBSwap | OpCopy
        | OpZero | OpGep | OpBound | OpCall | OpCallInd | OpCallC | OpSyscall | OpRaw | OpAtomic | OpBlock | OpLoop | OpIf | OpElse | OpUnch
        | OpEnd | OpBr | OpBrIf | OpSwitch | OpRet | OpTrap | OpTrapIf => { sa_put(sb, "  mul x11, x9, x10\n") }
    }
    return sa_st11(sb, ip)
  }
  sg : ir::Sgn = ir::i_sg(ip)
  signed := ir::sgn_eq(sg, ir::Sgn.SgS)
  match o {
    OpAdd => { sa_put(sb, "  adds x11, x9, x10\n"); if signed { sa_put(sb, "  b.vc 1f\n") } else { sa_put(sb, "  b.cc 1f\n") } }
    OpSub => { sa_put(sb, "  subs x11, x9, x10\n"); if signed { sa_put(sb, "  b.vc 1f\n") } else { sa_put(sb, "  b.cs 1f\n") } }
    OpMul | OpConst | OpFConst | OpAddrSym | OpAddrFrame | OpFnAddr | OpMov | OpDiv | OpRem | OpAnd | OpOr | OpXor
      | OpNot | OpNeg | OpShl | OpShr | OpRotl | OpRotr | OpExt | OpFit | OpTrunc | OpCmp | OpFCmp | OpFAdd | OpFSub
      | OpFMul | OpFDiv | OpFNeg | OpIToF | OpFToI | OpFExt | OpFDemote | OpBits | OpLoad | OpStore | OpBSwap | OpCopy
      | OpZero | OpGep | OpBound | OpCall | OpCallInd | OpCallC | OpSyscall | OpRaw | OpAtomic | OpBlock | OpLoop | OpIf | OpElse | OpUnch
      | OpEnd | OpBr | OpBrIf | OpSwitch | OpRet | OpTrap | OpTrapIf => {
      sa_put(sb, "  mul x11, x9, x10\n")
      if signed { sa_put(sb, "  smulh x12, x9, x10\n  cmp x12, x11, asr #63\n  b.eq 1f\n") }
      else { sa_put(sb, "  umulh x12, x9, x10\n  cbz x12, 1f\n") }
    }
  }
  sa_trap(sb, x, ir::TrapKind.TkOverflow, ip)
  sa_put(sb, "1:\n")
  sa_st11(sb, ip)
}
## `/ %` at 64 bits. `chk` traps `div_zero` on a zero divisor and, signed, `div_overflow` on
## `MIN / -1` (§4); the builder states both checks before the op as well, and the op keeps its own
## meaning regardless. A `rem` of `MIN` by `-1` is `0` and no trap (Concurrency §6.1, #1398): `sdiv`
## answers `MIN` there and never faults, and `msub` turns that into `MIN - MIN * -1`, which wraps to `0`.
## Any other mode is the hardware division (`hw`, owner decision D1: AArch64's
## `sdiv`/`udiv` answer 0 for a zero divisor and `MIN` for `MIN / -1`, as the legacy emitter does).
sa_div := fn(in out sb : rt::StrBuf, x : SaX, ip : ptr(mut ir::IrInst), o : ir::Op) -> bool {
  if not ir::kty_eq(ir::i_ty(ip), ir::Kty.KI64) { return false }
  if not sa_lda(sb, "x9", ip) or not sa_ldb(sb, "x10", ip) { return false }
  sg : ir::Sgn = ir::i_sg(ip)
  mut signed := false
  match sg { SgS => { signed = true }; SgU => {}; SgNone => { return false } }
  if ir::mode_is_chk(ir::i_md(ip)) {
    sa_put(sb, "  cbnz x10, 1f\n")
    sa_trap(sb, x, ir::TrapKind.TkDivZero, ip)
    sa_put(sb, "1:\n")
    if signed and ir::op_is_div(o) {
      sa_put(sb, "  cmn x10, #1\n  b.ne 1f\n  mov x12, #1\n  lsl x12, x12, #63\n  cmp x9, x12\n  b.ne 1f\n")
      sa_trap(sb, x, ir::TrapKind.TkDivOverflow, ip)
      sa_put(sb, "1:\n")
    }
  }
  if signed { sa_put(sb, "  sdiv x11, x9, x10\n") } else { sa_put(sb, "  udiv x11, x9, x10\n") }
  match o {
    OpRem => { sa_put(sb, "  msub x11, x11, x10, x9\n") }
    OpDiv | OpConst | OpFConst | OpAddrSym | OpAddrFrame | OpFnAddr | OpMov | OpAdd | OpSub | OpMul | OpAnd | OpOr | OpXor
      | OpNot | OpNeg | OpShl | OpShr | OpRotl | OpRotr | OpExt | OpFit | OpTrunc | OpCmp | OpFCmp | OpFAdd | OpFSub
      | OpFMul | OpFDiv | OpFNeg | OpIToF | OpFToI | OpFExt | OpFDemote | OpBits | OpLoad | OpStore | OpBSwap | OpCopy
      | OpZero | OpGep | OpBound | OpCall | OpCallInd | OpCallC | OpSyscall | OpRaw | OpAtomic | OpBlock | OpLoop | OpIf | OpElse | OpUnch
      | OpEnd | OpBr | OpBrIf | OpSwitch | OpRet | OpTrap | OpTrapIf => {}
  }
  sa_st11(sb, ip)
}
## `& | ^` on canonical operands, at any integer width or `bool` (canonical-preserving, V3).
sa_bits := fn(in out sb : rt::StrBuf, ip : ptr(mut ir::IrInst), mn : str) -> bool {
  if not sa_lda(sb, "x9", ip) or not sa_ldb(sb, "x10", ip) { return false }
  sa_put(sb, mn)
  sa_put(sb, " x11, x9, x10\n")
  sa_st11(sb, ip)
}
## `shl`/`shr` at 64 bits. `chk` traps `shift_range` on a count ≥ 64; otherwise (`hw`, or a `wrap` the
## builder proved in range) the register shift. `shr` is arithmetic on a signed value, logical on an
## unsigned one — the op's spelled signedness.
sa_shift := fn(in out sb : rt::StrBuf, x : SaX, ip : ptr(mut ir::IrInst), o : ir::Op) -> bool {
  if not ir::kty_eq(ir::i_ty(ip), ir::Kty.KI64) { return false }
  if not sa_lda(sb, "x9", ip) or not sa_ldb(sb, "x10", ip) { return false }
  if ir::mode_is_chk(ir::i_md(ip)) {
    sa_put(sb, "  cmp x10, #64\n  b.lo 1f\n")
    sa_trap(sb, x, ir::TrapKind.TkShiftRange, ip)
    sa_put(sb, "1:\n")
  }
  match o {
    OpShl => { sa_put(sb, "  lsl x11, x9, x10\n") }
    OpShr | OpConst | OpFConst | OpAddrSym | OpAddrFrame | OpFnAddr | OpMov | OpAdd | OpSub | OpMul | OpDiv | OpRem | OpAnd
      | OpOr | OpXor | OpNot | OpNeg | OpRotl | OpRotr | OpExt | OpFit | OpTrunc | OpCmp | OpFCmp | OpFAdd | OpFSub
      | OpFMul | OpFDiv | OpFNeg | OpIToF | OpFToI | OpFExt | OpFDemote | OpBits | OpLoad | OpStore | OpBSwap | OpCopy
      | OpZero | OpGep | OpBound | OpCall | OpCallInd | OpCallC | OpSyscall | OpRaw | OpAtomic | OpBlock | OpLoop | OpIf | OpElse | OpUnch
      | OpEnd | OpBr | OpBrIf | OpSwitch | OpRet | OpTrap | OpTrapIf => {
      sg : ir::Sgn = ir::i_sg(ip)
      match sg {
        SgS => { sa_put(sb, "  asr x11, x9, x10\n") }
        SgU => { sa_put(sb, "  lsr x11, x9, x10\n") }
        SgNone => { return false }
      }
    }
  }
  sa_st11(sb, ip)
}
## `rotl`/`rotr` at 64 bits (the builder spells a narrow rotation with shifts): `ror`, and `rotl n` as
## `ror (-n)` (the count is taken mod 64).
sa_rot := fn(in out sb : rt::StrBuf, ip : ptr(mut ir::IrInst), o : ir::Op) -> bool {
  if not ir::kty_eq(ir::i_ty(ip), ir::Kty.KI64) { return false }
  if not sa_lda(sb, "x9", ip) or not sa_ldb(sb, "x10", ip) { return false }
  match o {
    OpRotr => { sa_put(sb, "  ror x11, x9, x10\n") }
    OpRotl | OpConst | OpFConst | OpAddrSym | OpAddrFrame | OpFnAddr | OpMov | OpAdd | OpSub | OpMul | OpDiv | OpRem | OpAnd
      | OpOr | OpXor | OpNot | OpNeg | OpShl | OpShr | OpExt | OpFit | OpTrunc | OpCmp | OpFCmp | OpFAdd | OpFSub
      | OpFMul | OpFDiv | OpFNeg | OpIToF | OpFToI | OpFExt | OpFDemote | OpBits | OpLoad | OpStore | OpBSwap | OpCopy
      | OpZero | OpGep | OpBound | OpCall | OpCallInd | OpCallC | OpSyscall | OpRaw | OpAtomic | OpBlock | OpLoop | OpIf | OpElse | OpUnch
      | OpEnd | OpBr | OpBrIf | OpSwitch | OpRet | OpTrap | OpTrapIf => { sa_put(sb, "  neg x12, x10\n  ror x11, x9, x12\n") }
  }
  sa_st11(sb, ip)
}
## `ext T <- F`: wrap or widen to the DESTINATION's type and signedness (§3.4). The source is
## canonical, so its word is its value; the destination's recorded type decides the extension.
sa_ext := fn(in out sb : rt::StrBuf, x : SaX, ip : ptr(mut ir::IrInst)) -> bool {
  dv : Option(usize) = sa_dst(ip)
  match dv {
    Some(d) => {
      if not sa_lda(sb, "x9", ip) { return false }
      ty : ir::Kty = ir::i_ty(ip)
      sg : ir::Sgn = ir::vreg_sg(x.f, d)
      if not ir::kty_is_int(ty) { return false }
      if not sa_canon(sb, "x11", "w11", "x9", "w9", ty, sg) { return false }
      sa_stv(sb, "x11", d)
      true
    }
    None => { false }
  }
}
## `fit T <- F`: the checked narrow. The value fits when its canonical form at the destination type is
## the same word AND, when the two signednesses differ, the source is not negative as read by its own
## (signed source) or does not exceed the signed range (unsigned source) — both are "bit 63 clear".
## Otherwise it traps with the op's kind (`narrow`, or `div_overflow` for a narrowed quotient).
sa_fit := fn(in out sb : rt::StrBuf, x : SaX, ip : ptr(mut ir::IrInst)) -> bool {
  dv : Option(usize) = sa_dst(ip)
  match dv {
    Some(d) => {
      if not sa_lda(sb, "x9", ip) { return false }
      ty : ir::Kty = ir::i_ty(ip)
      sg : ir::Sgn = ir::vreg_sg(x.f, d)
      ## A width op spells its SOURCE's signedness (V4); the destination's is its vreg's.
      fsg : ir::Sgn = ir::i_sg(ip)
      if not ir::kty_is_int(ty) { return false }
      if not sa_canon(sb, "x11", "w11", "x9", "w9", ty, sg) { return false }
      sa_put(sb, "  cmp x11, x9\n  b.ne 2f\n")
      if not ir::sgn_eq(sg, fsg) { sa_put(sb, "  tbnz x9, #63, 2f\n") }
      sa_put(sb, "  b 1f\n2:\n")
      sa_trap(sb, x, ir::i_tk(ip), ip)
      sa_put(sb, "1:\n")
      sa_stv(sb, "x11", d)
      true
    }
    None => { false }
  }
}
## `cmp` → `bool`: the predicate's condition at the op's spelled signedness.
sa_cmp := fn(in out sb : rt::StrBuf, ip : ptr(mut ir::IrInst)) -> bool {
  cc : ir::Cc = ir::i_cc(ip)
  sg : ir::Sgn = ir::i_sg(ip)
  ko : Option(A64Cmp) = sa_cmp_kind(cc, sg)
  mut co : Option(str) = Option(str).None
  match ko { Some(k) => { co = a64_cc_code(cc, k) }; None => {} }
  match co {
    Some(c) => {
      if not sa_lda(sb, "x9", ip) or not sa_ldb(sb, "x10", ip) { return false }
      sa_put(sb, "  cmp x9, x10\n  cset x11, ")
      sa_put(sb, c)
      sa_put(sb, "\n")
      sa_st11(sb, ip)
    }
    None => { false }
  }
}
## The declaration a symbol operand names.
sa_sym_decl := fn(x : SaX, ip : ptr(mut ir::IrInst)) -> Option(ptr(Decl)) {
  match ir::i_ak(ip) {
    OkSym => {
      di := ir::sym_decl(x.p, ir::SymId(usize(ir::i_av(ip))))
      Option(ptr(Decl)).Some(lower_ctx::decl_get(x.decls, di))
    }
    OkNone | OkVReg | OkImm | OkFrame | OkFn | OkLabel | OkLit => { Option(ptr(Decl)).None }
  }
}
## `addr @g` of a module scalar: the address of the `.quad` cell `emit_a64_program` gives it, under
## the target's existing global naming (its bare name). A symbol without such a cell is refused.
##
## `addr @str<k>` of a `str` literal (#1576): the address of its bytes, which `sa_lits` emits after the
## function under `sa_lit_lbl`.
sa_addr := fn(in out sb : rt::StrBuf, x : SaX, ip : ptr(mut ir::IrInst)) -> bool {
  if ir::opndk_is_lit(ir::i_ak(ip)) {
    k := usize(ir::i_av(ip))
    sa_put(sb, "  adrp x11, ")
    sa_lit_lbl(sb, x, k)
    sa_page_lo(sb)
    sa_lit_lbl(sb, x, k)
    sa_page_end(sb)
    return sa_st11(sb, ip)
  }
  gdo : Option(ptr(Decl)) = sa_sym_decl(x, ip)
  match gdo {
    Some(gq) => {
      g : Decl = deref(gq)
      ## Slice 3c: a global whose data cells the emitter lays out as a run of one-word cells
      ## (`global_word_array_cells`) is addressable too — `addr @G` names the FIRST cell, and the
      ## `load`/`store` below adds `i * 8`. The gate is the same proof as for a scalar cell: the
      ## emitter, not the IR, decides the layout, so the address is the label the legacy path uses.
      ## #1639: so is a struct global laid out one word per field (`global_word_struct_cells`).
      has_cell := lower_layout::global_has_scalar_cell(g) or lower_layout::global_word_array_cells(g) > 0
        or lower_layout::global_word_struct_cells(g) > 0
      if not has_cell { return false }
      sa_put(sb, "  adrp x11, ")
      sa_glob_pre(sb)
      lower_layout::push_decl_global_label(sb, x.decls, x.src, g)
      sa_page_lo(sb)
      sa_glob_pre(sb)
      lower_layout::push_decl_global_label(sb, x.decls, x.src, g)
      sa_page_end(sb)
      sa_st11(sb, ip)
    }
    None => { false }
  }
}
## The byte offset of frame object `k` from x29.
sa_fobj_off := fn(x : SaX, k : usize) -> i64 { i64(ir::wb_get(x.fobj, k)) }
## An ADDRESS operand into `reg`: a `ptr` vreg's value, or a frame object's address `x29 + off`.
sa_base := fn(in out sb : rt::StrBuf, x : SaX, reg : str, k : ir::OpndK, v : i64) -> bool {
  match k {
    OkVReg => { sa_ldv(sb, reg, usize(v)); true }
    OkFrame => {
      sa_put(sb, "  ldr "); sa_put(sb, reg); sa_put(sb, ", ="); sa_int(sb, sa_fobj_off(x, usize(v)))
      sa_put(sb, "\n  add "); sa_put(sb, reg); sa_put(sb, ", x29, "); sa_put(sb, reg); sa_put(sb, "\n")
      true
    }
    OkNone | OkImm | OkSym | OkFn | OkLabel | OkLit => { false }
  }
}
## The memory operand `[x9, #off]` of a `width`-byte access whose base is in x9: the offset folded
## into x9 first when the unsigned scaled form cannot encode it.
sa_mem_off := fn(in out sb : rt::StrBuf, off : i64, width : u64) -> i64 {
  if off >= 0 and off <= 4095 and off % i64(width) == 0 { return off }
  sa_put(sb, "  ldr x12, ="); sa_int(sb, off); sa_put(sb, "\n  add x9, x9, x12\n")
  0
}
## `load T [a + off]`: the width from `T`, the extension from its spelled signedness.
sa_load := fn(in out sb : rt::StrBuf, x : SaX, ip : ptr(mut ir::IrInst)) -> bool {
  if not sa_base(sb, x, "x9", ir::i_ak(ip), ir::i_av(ip)) { return false }
  ty : ir::Kty = ir::i_ty(ip)
  sg : ir::Sgn = ir::i_sg(ip)
  mut mn : str = ""
  match ty {
    KI8 => { match sg { SgS => { mn = "  ldrsb x11" }; SgU => { mn = "  ldrb w11" }; SgNone => { return false } } }
    KI16 => { match sg { SgS => { mn = "  ldrsh x11" }; SgU => { mn = "  ldrh w11" }; SgNone => { return false } } }
    KI32 => { match sg { SgS => { mn = "  ldrsw x11" }; SgU => { mn = "  ldr w11" }; SgNone => { return false } } }
    KI64 | KPtr => { mn = "  ldr x11" }
    KBool => { mn = "  ldrb w11" }
    KF32 | KF64 | KNone => { return false }
  }
  off := sa_mem_off(sb, ir::i_off(ip), ir::kty_bytes(ty))
  sa_put(sb, mn)
  sa_put(sb, ", [x9, #")
  sa_int(sb, off)
  sa_put(sb, "]\n")
  sa_st11(sb, ip)
}
## `store T [a + off], v`: the value's low `T`-width bytes.
sa_store := fn(in out sb : rt::StrBuf, x : SaX, ip : ptr(mut ir::IrInst)) -> bool {
  if not sa_base(sb, x, "x9", ir::i_ak(ip), ir::i_av(ip)) { return false }
  if not sa_ldb(sb, "x10", ip) { return false }
  ty : ir::Kty = ir::i_ty(ip)
  mut mn : str = ""
  match ty {
    KI8 | KBool => { mn = "  strb w10" }
    KI16 => { mn = "  strh w10" }
    KI32 => { mn = "  str w10" }
    KI64 | KPtr => { mn = "  str x10" }
    KF32 | KF64 | KNone => { return false }
  }
  off := sa_mem_off(sb, ir::i_off(ip), ir::kty_bytes(ty))
  sa_put(sb, mn)
  sa_put(sb, ", [x9, #")
  sa_int(sb, off)
  sa_put(sb, "]\n")
  true
}
## `gep a, i, stride` (slice 3c): `a + i * stride`, no check (§3.4) — the stride is the op's offset.
sa_gep := fn(in out sb : rt::StrBuf, ip : ptr(mut ir::IrInst)) -> bool {
  if not sa_lda(sb, "x9", ip) or not sa_ldb(sb, "x10", ip) { return false }
  sa_put(sb, "  ldr x12, ="); sa_int(sb, ir::i_off(ip)); sa_put(sb, "\n  madd x11, x10, x12, x9\n")
  sa_st11(sb, ip)
}
## `bound i, n` (slice 3c): trap with the op's kind (`bounds`) unless `i < n`, read unsigned.
sa_bound := fn(in out sb : rt::StrBuf, x : SaX, ip : ptr(mut ir::IrInst)) -> bool {
  if not sa_lda(sb, "x9", ip) or not sa_ldb(sb, "x10", ip) { return false }
  sa_put(sb, "  cmp x9, x10\n  b.lo 1f\n")
  sa_trap(sb, x, ir::i_tk(ip), ip)
  sa_put(sb, "1:\n")
  true
}
## `addr $k`: the frame object's address.
sa_addr_frame := fn(in out sb : rt::StrBuf, x : SaX, ip : ptr(mut ir::IrInst)) -> bool {
  if not sa_base(sb, x, "x11", ir::i_ak(ip), ir::i_av(ip)) { return false }
  sa_st11(sb, ip)
}
## `copy dst, src, n` (x9 ← dst, x10 ← src) and `zero dst, n` (x9 ← dst): a counted loop over 8-byte
## words when `n` is a multiple of 8, over bytes otherwise. Nothing for `n == 0`.
sa_mem := fn(in out sb : rt::StrBuf, x : SaX, ip : ptr(mut ir::IrInst), copy : bool) -> bool {
  n := ir::i_n(ip)
  if not sa_base(sb, x, "x9", ir::i_ak(ip), ir::i_av(ip)) { return false }
  if copy { if not sa_base(sb, x, "x10", ir::i_bk(ip), ir::i_bv(ip)) { return false } }
  if n == 0 { return true }
  words := n % 8 == 0
  mut cnt : usize = n
  if words { cnt = n / 8 }
  sa_put(sb, "  ldr x12, ="); sa_u(sb, cnt); sa_put(sb, "\n1:\n")
  if copy {
    if words { sa_put(sb, "  ldr x11, [x10], #8\n  str x11, [x9], #8\n") } else { sa_put(sb, "  ldrb w11, [x10], #1\n  strb w11, [x9], #1\n") }
  } else {
    if words { sa_put(sb, "  str xzr, [x9], #8\n") } else { sa_put(sb, "  strb wzr, [x9], #1\n") }
  }
  sa_put(sb, "  subs x12, x12, #1\n  b.ne 1b\n")
  true
}
## The argument run of call or syscall `ip` into x0, x1, … (the one register mapping both share).
sa_args := fn(in out sb : rt::StrBuf, x : SaX, ip : ptr(mut ir::IrInst)) { sa_args_n(sb, x, ip, ir::i_n(ip)) }
## The first `cnt` argument words of the call `ip`, as `sa_args` loads them.
sa_args_n := fn(in out sb : rt::StrBuf, x : SaX, ip : ptr(mut ir::IrInst), cnt : usize) {
  mut n := cnt
  if n > SA_REG_ARGS { n = SA_REG_ARGS }
  mut j : usize = 0
  while j < n {
    av := ir::pool_get(x.f, ir::i_pool(ip) + j)
    sa_put(sb, "  ldr x")
    sa_u(sb, j)
    sa_put(sb, ", [x29, #")
    sa_int(sb, sa_off(av))
    sa_put(sb, "]\n")
    j = j + 1
  }
}
## The stack bytes the arguments (or parameters) past the register ones take, `sp`'s 16-byte alignment
## included.
sa_stack_bytes := fn(n : usize) -> usize {
  if n <= SA_REG_ARGS { return 0 }
  k := n - SA_REG_ARGS
  (k + k % 2) * 8
}
## Whether `n` argument words may be passed: eight registers beside a legacy peer; otherwise as many
## stack slots as `sub sp, sp, #imm` encodes in its 12 bits.
sa_nargs_ok := fn(x : SaX, n : usize) -> bool {
  if n <= SA_REG_ARGS { return true }
  not sa_mixed(x) and sa_stack_bytes(n) <= 4080
}
## Store the arguments past the register ones into the slots below `sp`, which moves down over them.
sa_stack_args := fn(in out sb : rt::StrBuf, x : SaX, ip : ptr(mut ir::IrInst)) {
  n := ir::i_n(ip)
  if n <= SA_REG_ARGS { return }
  sa_put(sb, "  sub sp, sp, #")
  sa_u(sb, sa_stack_bytes(n))
  sa_put(sb, "\n")
  mut j := SA_REG_ARGS
  while j < n {
    sa_ldv(sb, "x9", ir::pool_get(x.f, ir::i_pool(ip) + j))
    sa_put(sb, "  str x9, [sp, #")
    sa_u(sb, (j - SA_REG_ARGS) * 8)
    sa_put(sb, "]\n")
    j = j + 1
  }
}
## A direct call: the arguments in x0..x7, `bl` the callee's legacy label, the result from x0,
## re-canonicalized from the destination's type. x8 carries the address of a wide result (`sa_wide_dst`).
sa_call := fn(in out sb : rt::StrBuf, x : SaX, ip : ptr(mut ir::IrInst), a : rt::Arena) -> bool {
  n := ir::i_n(ip)
  if not sa_nargs_ok(x, n) { return false }
  ## IR-40 (#1786): beside a legacy peer a generic instance is declined. The legacy emitter spells an
  ## instance's label inline at its definition and its call site, and records the instance only at a call
  ## site of its own, so naming it here would be a second copy of that mangling (#1804). With no legacy
  ## peer the program's instances are mono's, under x86_64's label.
  if ir::opnd_is_inst_sym(x.p, ir::i_ak(ip), ir::i_av(ip)) {
    if sa_mixed(x) { return false }
    return sa_call_inst(sb, x, ip, n, a)
  }
  cdo : Option(ptr(Decl)) = sa_sym_decl(x, ip)
  match cdo {
    Some(cdq) => {
      cd : Decl = deref(cdq)
      if not cd.is_fn or cd.name_len == 0 { return false }
      ## A view result (legacy returns its address, the IR its two words) or a narrow-element view (legacy
      ## steps it by the word) or a `str` (legacy builds none) or a niche-folded option (legacy passes
      ## the unfolded tag and payload words): `ir::ret_is_view`, `ir::sig_pins_legacy` (#1622, #1576).
      if sa_mixed(x) and (ir::ret_is_view(x.src, cd) or ir::sig_pins_legacy(x.decls, x.src, cd)) { return false }
      sa_stack_args(sb, x, ip)
      sa_args(sb, x, ip)
      if not sa_wide_dst(sb, x, ip) { return false }
      sa_put(sb, "  bl ")
      sa_sym_pre(sb)
      if sa_mixed(x) { a64_emit_fn_label(sb, x.src, cd) } else { sa_fn_label(sb, x.decls, x.src, cd, a) }
      sa_put(sb, "\n")
      sa_call_end(sb, x, ip, n)
    }
    None => { false }
  }
}
## The call of a generic instance. `x86_inst_label_ok` admits the ones whose definition mono's list makes
## certain, on any target: it holds the instance, no `when` guard drops it, and its label is the bare one.
sa_call_inst := fn(in out sb : rt::StrBuf, x : SaX, ip : ptr(mut ir::IrInst), n : usize, a : rt::Arena) -> bool {
  s := ir::SymId(usize(ir::i_av(ip)))
  gi := ir::sym_decl(x.p, s)
  to : Option(ir::IrTArgs) = ir::sym_targs(x.p, s)
  match to {
    Some(t) => {
      if not lower::x86_inst_label_ok(x.decls, x.src, gi, t.ts, t.tl, t.ts2, t.tl2, t.ts3, t.tl3, false, a) { return false }
      d : Decl = deref(lower_ctx::decl_get(x.decls, gi))
      sa_stack_args(sb, x, ip)
      sa_args(sb, x, ip)
      if not sa_wide_dst(sb, x, ip) { return false }
      sa_put(sb, "  bl ")
      sa_sym_pre(sb)
      sa_inst_label(sb, x.src, d, t)
      sa_put(sb, "\n")
      sa_call_end(sb, x, ip, n)
    }
    None => { false }
  }
}
## Instance `ii` of mono's list, and its type arguments.
pub sa_inst_at := fn(ii : usize) -> lower_layout::Inst {
  io : Option(ptr(mut lower_layout::IVec)) = lower::mono_insts_opt()
  v := match io { Some(l) => { l }; None => { panic("selfhost: aarch64-ir — an instance was queued and mono has no list") } }
  lower_layout::ivec_at(v, ii)
}
pub sa_inst_targs := fn(ii : usize) -> ir::IrTArgs {
  n : lower_layout::Inst = sa_inst_at(ii)
  ir::IrTArgs(ts = n.ts, tl = n.tl, ts2 = n.ts2, tl2 = n.tl2, ts3 = n.ts3, tl3 = n.tl3)
}
## The label of plain function `d` in a program with no legacy function. A member of an overload set carries
## its signature, as on x86_64: the call names the member the builder chose, and the legacy emitter's bare
## label is the same for all of them.
pub sa_fn_label := fn(in out sb : rt::StrBuf, decls : ptr(rt::Vec), src : ptr(u8), d : Decl, a : rt::Arena) {
  a64_emit_fn_label(sb, src, d)
  lower::emit_overload_def_suffix(sb, decls, src, d, a)
}
## The label of generic `d`'s instance at `t`, the one x86_64 defines and calls it under.
pub sa_inst_label := fn(in out sb : rt::StrBuf, src : ptr(u8), d : Decl, t : ir::IrTArgs) {
  lower::emit_generic_label(sb, src, d.mod_start, d.mod_len, d.name_start, d.name_len, t.ts, t.tl, t.ts2, t.tl2, t.ts3, t.tl3)
}
## A C variadic's rest: Linux passes it as the named arguments, in registers; Apple's variant puts each
## argument of it into its own eight-byte stack slot, and none into a register (ABI appendix §4.4).
sa_c_named := fn(src : ptr(u8), d : Decl, n : usize) -> usize {
  mut np : usize = 0
  mut pp := d.params_head
  loop {
    match pp {
      Some(pq) => {
        pm := deref(param_p(pq))
        if lower_attrs::type_is_variadic_rest(src, pm.ts, pm.tl) { return np }
        np = np + 1
        pp = pm.next
      }
      None => { return n }
    }
  }
  n
}
sa_c_rest := fn(in out sb : rt::StrBuf, x : SaX, ip : ptr(mut ir::IrInst), named : usize) {
  mut j := named
  while j < ir::i_n(ip) {
    sa_ldv(sb, "x9", ir::pool_get(x.f, ir::i_pool(ip) + j))
    sa_put(sb, "  str x9, [sp, #")
    sa_u(sb, (j - named) * 8)
    sa_put(sb, "]\n")
    j = j + 1
  }
}
## `%r = call_c sym(args…)` — a C function by AAPCS64 (ABI appendix §4.4): integer-class words in x0..x7, the
## result in x0. A slot is canonical, so a narrow argument leaves extended to its word, more than Linux's
## variant asks for and what Apple's asks. The callee promises nothing above its result's width: a narrow
## integer is extended again by `sa_call_end`, a `bool` is its low byte.
sa_call_c := fn(in out sb : rt::StrBuf, x : SaX, ip : ptr(mut ir::IrInst)) -> bool {
  n := ir::i_n(ip)
  if n > SA_REG_ARGS or ir::opndk_is_frame(ir::i_dk(ip)) { return false }
  mut wj : usize = 0
  while wj < n {
    if not ir::call_c_ty_ok(ir::vreg_ty(x.f, ir::pool_get(x.f, ir::i_pool(ip) + wj))) { return false }
    wj = wj + 1
  }
  cdo : Option(ptr(Decl)) = sa_sym_decl(x, ip)
  match cdo {
    Some(dq) => {
      d : Decl = deref(dq)
      ex := lower::extern_symbol(x.src, d.name_start, d.name_len)
      if ex.n == 0 { return false }
      named := sa_c_named(x.src, d, n)
      mut room : usize = 0
      if SA_MACHO { room = (n - named + (n - named) % 2) * 8 }
      if room > 0 {
        sa_put(sb, "  sub sp, sp, #"); sa_u(sb, room); sa_put(sb, "\n")
        sa_c_rest(sb, x, ip, named)
        sa_args_n(sb, x, ip, named)
      } else {
        sa_args(sb, x, ip)
      }
      sa_put(sb, "  bl ")
      sa_sym_pre(sb)
      sa_put(sb, str_at((x.src + ex.s), ex.n))
      sa_put(sb, "\n")
      if room > 0 { sa_put(sb, "  add sp, sp, #"); sa_u(sb, room); sa_put(sb, "\n") }
      dv : Option(usize) = sa_dst(ip)
      match dv { Some(v) => { if ir::kty_is_bool(ir::vreg_ty(x.f, v)) { sa_put(sb, "  and w0, w0, #0xff\n") } }; None => {} }
      sa_call_end(sb, x, ip, n)
    }
    None => { false }
  }
}
## After the `bl` of a call with `n` argument words: the stack slots released, the result received.
sa_call_end := fn(in out sb : rt::StrBuf, x : SaX, ip : ptr(mut ir::IrInst), n : usize) -> bool {
  if n > SA_REG_ARGS { sa_put(sb, "  add sp, sp, #"); sa_u(sb, sa_stack_bytes(n)); sa_put(sb, "\n") }
  ## Slice 3d: an aggregate result arrives in x0 (and x1) and is stored into its frame object.
  if ir::opndk_is_frame(ir::i_dk(ip)) { return sa_agg_res(sb, x, ip) }
  dv : Option(usize) = sa_dst(ip)
  match dv {
    Some(d) => {
      sa_stv(sb, "x0", d)
      sa_canon_slot(sb, x, d, "x9", "w9")
    }
    None => { true }
  }
}
## The aggregate result words that travel in registers, x0..x7: this compiler's own convention between its
## functions. Between IR-built functions a longer result is written through the address the caller passes in
## x8, the register ABI appendix §4.4 names for an indirect result (#2194).
SA_REG_RES : usize = 8
## Whether a result of `words` words needs x8 between IR-built functions.
pub sa_res_wide := fn(words : usize) -> bool { words > SA_REG_RES }
sa_wide := fn(x : SaX, words : usize) -> bool { sa_res_wide(words) and not sa_mixed(x) }
## Before the `bl` of call `ip`: x8 = the frame object that receives a wide result. The builder gives every
## call of an aggregate-returning function such an object, of the result's own size, also when the program
## discards the result.
sa_wide_dst := fn(in out sb : rt::StrBuf, x : SaX, ip : ptr(mut ir::IrInst)) -> bool {
  if not ir::opndk_is_frame(ir::i_dk(ip)) { return true }
  if not sa_wide(x, ir::frame_bytes(x.f, usize(ir::i_dv(ip))) / 8) { return true }
  sa_base(sb, x, "x8", ir::i_dk(ip), ir::i_dv(ip))
}
## The slot past the vregs' that keeps a wide-result function's x8 from its entry to its `ret`.
sa_wide_slot := fn(x : SaX) -> usize { ir::fn_nvregs(x.f) }
## Slice 3d: the words of a call's aggregate result — x0, x1, … — into the frame object that receives
## it: the legacy emitters' convention for a struct of up to two words and (slice 4b) an enum of up to
## eight, tag first.
sa_agg_res := fn(in out sb : rt::StrBuf, x : SaX, ip : ptr(mut ir::IrInst)) -> bool {
  nb := ir::frame_bytes(x.f, usize(ir::i_dv(ip)))
  if nb == 0 or nb % 8 != 0 { return false }
  ## The callee wrote a wide result through x8 (`sa_wide_dst`).
  if sa_wide(x, nb / 8) { return true }
  if nb > SA_REG_RES * 8 { return false }
  if not sa_base(sb, x, "x9", ir::i_dk(ip), ir::i_dv(ip)) { return false }
  mut k : usize = 0
  while k * 8 < nb {
    sa_put(sb, "  str x")
    sa_u(sb, k)
    sa_put(sb, ", [x9, #")
    sa_u(sb, k * 8)
    sa_put(sb, "]\n")
    k = k + 1
  }
  true
}
## Slice 3d: `ret %p` of an aggregate result — its words, read through the address, into x0, x1, …, or
## through the x8 of the entry when it is wide.
sa_agg_ret := fn(in out sb : rt::StrBuf, x : SaX, ip : ptr(mut ir::IrInst)) -> bool {
  w := ir::fn_ret_words(x.f)
  if w == 0 or (w > SA_REG_RES and sa_mixed(x)) { return false }
  if not sa_base(sb, x, "x9", ir::i_ak(ip), ir::i_av(ip)) { return false }
  if sa_wide(x, w) {
    sa_ldv(sb, "x10", sa_wide_slot(x))
    sa_put(sb, "  ldr x12, ="); sa_u(sb, w)
    sa_put(sb, "\n1:\n  ldr x11, [x9], #8\n  str x11, [x10], #8\n  subs x12, x12, #1\n  b.ne 1b\n")
    return true
  }
  mut k : usize = 0
  while k < w {
    sa_put(sb, "  ldr x")
    sa_u(sb, k)
    sa_put(sb, ", [x9, #")
    sa_u(sb, k * 8)
    sa_put(sb, "]\n")
    k = k + 1
  }
  true
}
## `%d = bswap T %a` (slice 3e, `@endian(big)`): the low `T`-width bytes reversed (`rev`/`rev16`; one
## byte is itself), then canonical at `T`.
sa_bswap := fn(in out sb : rt::StrBuf, ip : ptr(mut ir::IrInst)) -> bool {
  if not sa_lda(sb, "x9", ip) { return false }
  ty : ir::Kty = ir::i_ty(ip)
  nb := ir::kty_bytes(ty)
  if nb != 1 and nb != 2 and nb != 4 and nb != 8 { return false }
  if nb == 8 { sa_put(sb, "  rev x9, x9\n") }
  if nb == 4 { sa_put(sb, "  rev w9, w9\n") }
  if nb == 2 { sa_put(sb, "  rev16 w9, w9\n") }
  if not sa_canon(sb, "x11", "w11", "x9", "w9", ty, ir::i_sg(ip)) { return false }
  sa_st11(sb, ip)
}
## The `write(2, msg, len)` and `exit(1)` of a `panic` (`ir::i_panic_call`), at AArch64's own numbers, 64 and 93;
## on macOS the `libSystem` functions of those names.
sa_panic_call := fn(in out sb : rt::StrBuf, x : SaX, ip : ptr(mut ir::IrInst)) -> bool {
  sa_args(sb, x, ip)
  if SA_MACHO {
    if ir::i_n(ip) == 1 { sa_put(sb, "  bl _exit\n") } else { sa_put(sb, "  bl _write\n") }
    return true
  }
  if ir::i_n(ip) == 1 { sa_put(sb, "  mov x8, #93\n  svc #0\n") } else { sa_put(sb, "  mov x8, #64\n  svc #0\n") }
  true
}
## `%r = syscall %nr(args…)` (ABI §5): the Linux AArch64 system-call convention — the number in x8,
## up to six arguments in x0..x5, `svc #0`, the result in x0 (re-canonicalized from the destination's
## type, as a call's is). macOS has no such call (ABI §5), so there its declaration is refused.
sa_syscall := fn(in out sb : rt::StrBuf, x : SaX, ip : ptr(mut ir::IrInst)) -> bool {
  if ir::i_panic_call(ip) { return sa_panic_call(sb, x, ip) }
  if SA_MACHO { return false }
  n := ir::i_n(ip)
  if n > 6 { return false }
  if not sa_lda(sb, "x8", ip) { return false }
  sa_args(sb, x, ip)
  sa_put(sb, "  svc #0\n")
  dv : Option(usize) = sa_dst(ip)
  match dv {
    Some(d) => {
      sa_stv(sb, "x0", d)
      sa_canon_slot(sb, x, d, "x9", "w9")
    }
    None => { true }
  }
}

## ── regions ──

stk_push := fn(x : SaX, in out a : rt::Arena, k : usize) { q := ir::wb_push(x.stk, a, k) }
## The innermost open region's opener index.
stk_top := fn(x : SaX) -> Option(usize) {
  n := ir::wb_len(x.stk)
  if n == 0 { return Option(usize).None }
  Option(usize).Some(ir::wb_get(x.stk, n - 1))
}
stk_set_top := fn(x : SaX, k : usize) -> bool { ir::wb_set_top(x.stk, k) }
stk_pop := fn(x : SaX) -> bool { ir::wb_pop(x.stk) }
## The open `block`/`loop` whose IR label is `l`, by its opener index.
stk_find := fn(x : SaX, l : usize) -> Option(usize) {
  mut n := ir::wb_len(x.stk)
  while n > 0 {
    k := ir::wb_get(x.stk, n - 1)
    kp := ir::fn_inst(x.f, k)
    o : ir::Op = ir::i_op(kp)
    match o {
      OpBlock | OpLoop => { if ir::i_lbl(kp) == l { return Option(usize).Some(k) } }
      OpIf | OpElse | OpUnch | OpConst | OpFConst | OpAddrSym | OpAddrFrame | OpFnAddr | OpMov | OpAdd | OpSub | OpMul
        | OpDiv | OpRem | OpAnd | OpOr | OpXor | OpNot | OpNeg | OpShl | OpShr | OpRotl | OpRotr | OpExt | OpFit | OpTrunc
        | OpCmp | OpFCmp | OpFAdd | OpFSub | OpFMul | OpFDiv | OpFNeg | OpIToF | OpFToI | OpFExt | OpFDemote | OpBits
        | OpLoad | OpStore | OpBSwap | OpCopy | OpZero | OpGep | OpBound | OpCall | OpCallInd | OpCallC | OpSyscall | OpRaw | OpAtomic
        | OpEnd | OpBr | OpBrIf | OpSwitch | OpRet | OpTrap | OpTrapIf => {}
    }
    n = n - 1
  }
  Option(usize).None
}
## `br L` / `br_if c L`: a `block`'s label is its end, a `loop`'s its head — both named by the opener.
sa_br := fn(in out sb : rt::StrBuf, x : SaX, ip : ptr(mut ir::IrInst), cond : bool) -> bool {
  to : Option(usize) = stk_find(x, ir::i_lbl(ip))
  match to {
    Some(k) => {
      if cond {
        if not sa_lda(sb, "x9", ip) { return false }
        sa_put(sb, "  cbz x9, 1f\n  b ")
        sa_lbl(sb, x, k)
        sa_put(sb, "\n1:\n")
        return true
      }
      sa_put(sb, "  b ")
      sa_lbl(sb, x, k)
      sa_put(sb, "\n")
      true
    }
    None => { false }
  }
}
## `end`: a `block` defines its end label, an `if` with no `else` its false arm, an `else` its join; a
## `loop` falls out (its head was defined at the opener) and `unchecked` emits nothing.
sa_end := fn(in out sb : rt::StrBuf, x : SaX) -> bool {
  to : Option(usize) = stk_top(x)
  match to {
    Some(k) => {
      kp := ir::fn_inst(x.f, k)
      o : ir::Op = ir::i_op(kp)
      match o {
        OpBlock | OpIf | OpElse => { sa_def_lbl(sb, x, k) }
        OpLoop | OpUnch | OpConst | OpFConst | OpAddrSym | OpAddrFrame | OpFnAddr | OpMov | OpAdd | OpSub | OpMul | OpDiv
          | OpRem | OpAnd | OpOr | OpXor | OpNot | OpNeg | OpShl | OpShr | OpRotl | OpRotr | OpExt | OpFit | OpTrunc | OpCmp
          | OpFCmp | OpFAdd | OpFSub | OpFMul | OpFDiv | OpFNeg | OpIToF | OpFToI | OpFExt | OpFDemote | OpBits | OpLoad
          | OpStore | OpBSwap | OpCopy | OpZero | OpGep | OpBound | OpCall | OpCallInd | OpCallC | OpSyscall | OpRaw | OpAtomic | OpEnd | OpBr
          | OpBrIf | OpSwitch | OpRet | OpTrap | OpTrapIf => {}
      }
      stk_pop(x)
    }
    None => { false }
  }
}

## One instruction. Answers false when the selector does not select it (the function then falls back).
sa_inst := fn(in out sb : rt::StrBuf, x : SaX, in out a : rt::Arena, i : usize) -> bool {
  ip := ir::fn_inst(x.f, i)
  o : ir::Op = ir::i_op(ip)
  match o {
    OpConst => { sa_const(sb, ip) }
    OpMov => { sa_mov(sb, ip) }
    OpAdd | OpSub | OpMul => { sa_arith(sb, x, ip, o) }
    OpDiv | OpRem => { sa_div(sb, x, ip, o) }
    OpAnd => { sa_bits(sb, ip, "  and") }
    OpOr => { sa_bits(sb, ip, "  orr") }
    OpXor => { sa_bits(sb, ip, "  eor") }
    OpShl | OpShr => { sa_shift(sb, x, ip, o) }
    OpRotl | OpRotr => { sa_rot(sb, ip, o) }
    OpExt => { sa_ext(sb, x, ip) }
    ## `bits` between a pointer and a register-width integer (Memory §4.5, ABI §6: one register class):
    ## the word is unchanged, so the crossing is the move `Mov` already makes. A float on either side is
    ## slice 8's and this selector emits no float instruction, so the function falls back.
    OpBits => {
      if ir::kty_is_float(ir::i_ty(ip)) or ir::kty_is_float(ir::i_from(ip)) { return false }
      sa_mov(sb, ip)
    }
    OpFit => { sa_fit(sb, x, ip) }
    OpCmp => { sa_cmp(sb, ip) }
    OpAddrSym => { sa_addr(sb, x, ip) }
    OpLoad => { sa_load(sb, x, ip) }
    OpStore => { sa_store(sb, x, ip) }
    OpAddrFrame => { sa_addr_frame(sb, x, ip) }
    OpCopy => { sa_mem(sb, x, ip, true) }
    OpZero => { sa_mem(sb, x, ip, false) }
    OpGep => { sa_gep(sb, ip) }
    OpBound => { sa_bound(sb, x, ip) }
    OpCall => { sa_call(sb, x, ip, a) }
    OpCallC => { sa_call_c(sb, x, ip) }
    OpSyscall => { sa_syscall(sb, x, ip) }
    OpBlock | OpUnch => { stk_push(x, a, i); true }
    OpLoop => { stk_push(x, a, i); sa_def_lbl(sb, x, i); true }
    OpIf => {
      if not sa_lda(sb, "x9", ip) { return false }
      sa_put(sb, "  cbnz x9, 1f\n  b ")
      sa_lbl(sb, x, i)
      sa_put(sb, "\n1:\n")
      stk_push(x, a, i)
      true
    }
    OpElse => {
      to : Option(usize) = stk_top(x)
      match to {
        Some(k) => {
          sa_put(sb, "  b ")
          sa_lbl(sb, x, i)
          sa_put(sb, "\n")
          sa_def_lbl(sb, x, k)
          stk_set_top(x, i)
        }
        None => { false }
      }
    }
    OpEnd => { sa_end(sb, x) }
    OpBr => { sa_br(sb, x, ip, false) }
    OpBrIf => { sa_br(sb, x, ip, true) }
    OpRet => {
      ## Slice 3d: an aggregate result's words go to the result registers instead of a value.
      agg := ir::fn_ret_words(x.f) > 0
      if agg { if not sa_agg_ret(sb, x, ip) { return false } }
      if not agg {
        match ir::i_ak(ip) {
          OkVReg => { sa_ldv(sb, "x0", usize(ir::i_av(ip))) }
          OkNone => {}
          OkImm | OkFrame | OkSym | OkFn | OkLabel | OkLit => { return false }
        }
      }
      sa_put(sb, "  b ")
      sa_ret_lbl(sb, x)
      sa_put(sb, "\n")
      true
    }
    OpBSwap => { sa_bswap(sb, ip) }
    OpTrap => { sa_trap(sb, x, ir::i_tk(ip), ip); true }
    OpTrapIf => {
      if not sa_lda(sb, "x9", ip) { return false }
      sa_put(sb, "  cbz x9, 1f\n")
      sa_trap(sb, x, ir::i_tk(ip), ip)
      sa_put(sb, "1:\n")
      true
    }
    OpFConst | OpFnAddr | OpNot | OpNeg | OpTrunc | OpFCmp | OpFAdd | OpFSub | OpFMul | OpFDiv | OpFNeg
      | OpIToF | OpFToI | OpFExt | OpFDemote | OpCallInd
      | OpCallC | OpRaw | OpAtomic | OpSwitch => { false }
  }
}

## How many instructions `sa_fn` had begun when it returned: a refusal is at the last of them, or at the
## function's signature or frame when it began none.
mut SA_BEGUN : usize = 0

## Select function `f` (declaration `d`) into `sb`. Answers false — with `sb` possibly partly
## written; the caller rewinds it — when the function is refused.
sa_fn := fn(in out sb : rt::StrBuf, x : SaX, d : Decl, in out a : rt::Arena) -> bool {
  ## A view result (legacy callers expect its address, the IR returns its two words) or a narrow-element
  ## view (legacy steps it by the word) or a `str` (legacy builds none) or a niche-folded option
  ## (legacy passes and returns the unfolded tag and payload words): `ir::ret_is_view`,
  ## `ir::sig_pins_legacy` (#1622, #1576). An enum with a folded `Option(ptr(T))` component: this
  ## target's legacy emitter does not lay it out as the IR does (`ir::fn_folded_comp`, #1723).
  ## A whole aggregate read through `deref`: this target's legacy emitter stores such a pointee as one
  ## word, so an IR-built reader would see a half-written value (`ir::fn_deref_whole`, #1727).
  ## IR-39 (#1786): a struct with an array or aggregate field reached through a pointer or as a parameter
  ## is proved against x86_64's legacy layout only (`ir::fn_agg_field`).
  ## #2000: a BYTE-tier struct parameter received as the caller's §6.1 image: this target's legacy
  ## callers do not always pass that image (`ir::fn_byte_param`).
  ## None of these holds when no peer is legacy (`SaPeer`).
  SA_BEGUN = 0
  if sa_mixed(x) and (ir::ret_is_view(x.src, d) or ir::sig_pins_legacy(x.decls, x.src, d) or ir::fn_folded_comp(x.f) or ir::fn_deref_whole(x.f) or ir::fn_agg_field(x.f) or ir::fn_byte_param(x.f)) { return false }
  nv := ir::fn_nvregs(x.f)
  np := ir::fn_nparams(x.f)
  if not sa_nargs_ok(x, np) or nv > SA_MAX_VREGS { return false }
  ## The vreg slots, then the frame objects (`x.fobj`'s last word is their end), rounded to 16.
  mut frame : i64 = i64(ir::wb_get(x.fobj, ir::wb_len(x.fobj) - 1))
  if frame % 16 != 0 { frame = frame + (16 - frame % 16) }
  if frame > SA_MAX_FRAME { return false }
  ## The last stack parameter is read at `[x29, #imm]`, which addresses at most 32760 bytes.
  if np > SA_REG_ARGS and frame + i64(sa_stack_bytes(np)) > 32760 { return false }
  sa_put(sb, "// ir: selected from the shared IR\n")
  io : Option(usize) = x.inst
  match io {
    Some(ii) => { sa_sym_pre(sb); sa_inst_label(sb, x.src, d, sa_inst_targs(ii)) }
    None => {
      emit_a64_export(sb, x.src, d.name_start, d.name_len)
      sa_sym_pre(sb)
      if sa_mixed(x) { a64_emit_fn_label(sb, x.src, d) } else { sa_fn_label(sb, x.decls, x.src, d, a) }
    }
  }
  sa_put(sb, ":\n")
  if frame <= 504 { sa_put(sb, "  stp x29, x30, [sp, #-"); sa_int(sb, frame); sa_put(sb, "]!\n") }
  else { sa_put(sb, "  mov x9, #"); sa_int(sb, frame); sa_put(sb, "\n  sub sp, sp, x9\n  stp x29, x30, [sp]\n") }
  sa_put(sb, "  mov x29, sp\n")
  if sa_wide(x, ir::fn_ret_words(x.f)) { sa_stv(sb, "x8", sa_wide_slot(x)) }
  mut pi : usize = 0
  while pi < np and pi < SA_REG_ARGS {
    sa_put(sb, "  str x")
    sa_u(sb, pi)
    sa_put(sb, ", [x29, #")
    sa_int(sb, sa_off(pi))
    sa_put(sb, "]\n")
    pi = pi + 1
  }
  ## The stack parameters lie above the saved frame, where the caller stored them.
  while pi < np {
    sa_put(sb, "  ldr x9, [x29, #")
    sa_int(sb, frame + i64((pi - SA_REG_ARGS) * 8))
    sa_put(sb, "]\n")
    sa_stv(sb, "x9", pi)
    pi = pi + 1
  }
  pi = 0
  while pi < np {
    if not sa_canon_slot(sb, x, pi, "x9", "w9") { return false }
    pi = pi + 1
  }
  ni := ir::fn_ninst(x.f)
  mut i : usize = 0
  while i < ni {
    SA_BEGUN = i + 1
    if not sa_inst(sb, x, a, i) { return false }
    i = i + 1
  }
  if ir::wb_len(x.stk) != 0 { return false }
  sa_ret_lbl(sb, x)
  sa_put(sb, ":\n  mov sp, x29\n")
  if frame <= 504 { sa_put(sb, "  ldp x29, x30, [sp], #"); sa_int(sb, frame); sa_put(sb, "\n") }
  else { sa_put(sb, "  ldp x29, x30, [sp]\n  mov x9, #"); sa_int(sb, frame); sa_put(sb, "\n  add sp, sp, x9\n") }
  sa_put(sb, "  ret\n")
  sa_lits(sb, x)
  true
}

## The hook in `emit_a64_program`'s declaration loop: emit declaration `di` from the shared IR when
## the builder builds it, the verifier accepts it and this selector selects every op. Answers whether
## it did; on false nothing was written and the caller emits the declaration the legacy way.
pub a64_isel_try := fn(decls : ptr(rt::Vec), di : usize, in out sb : rt::StrBuf, src : ptr(u8), a : rt::Arena) -> bool {
  mut ia := a
  p := ir::prog_new(ia)
  si : ir::SelIn = ir::select_input(p, decls, src, di, ia)
  match si {
    SiBuilt(f) => { sa_sel(f, p, decls, di, sb, src, ia, SaPeer.SpMixed, Option(usize).None) }
    SiLegacy => { false }
  }
}
## Select the built function `f` of declaration `di`; on false `sb` is as it was.
sa_sel := fn(f : ptr(mut ir::IrFn), p : ir::IrProg, decls : ptr(rt::Vec), di : usize, in out sb : rt::StrBuf, src : ptr(u8), in out a : rt::Arena, peer : SaPeer, inst : Option(usize)) -> bool {
  SA_BEGUN = 0   ## a refusal below reads the count of this function, not of the one before it
  if ir::fn_has_float(f) { return false }
  d : Decl = deref(lower_ctx::decl_get(decls, di))
  ## One slot more than the vregs when the result is wide (`sa_wide_slot`); beside a legacy peer it never is.
  mut slots := ir::fn_nvregs(f)
  match peer {
    SpIr => { if sa_res_wide(ir::fn_ret_words(f)) { slots = slots + 1 } }
    SpMixed => {}
  }
  fo := ir::frame_place(f, a, 16 + slots * 8)
  x := SaX(peer = peer, inst = inst, f = f, p = p, src = src, decls = decls, fid = SA_FN, fspan = d.name_start, stk = ir::wb_new(a, 16), fobj = fo)
  mark := sb.len
  if sa_fn(sb, x, d, a) {
    SA_FN = SA_FN + 1
    return true
  }
  sb.len = mark
  false
}

## What `a64_isel_ir` answered for one declaration.
pub A64Sel := enum {
  AsSelected(usize),  ## its code is in the output, and its aggregate result has this many words
  AsUnbuilt,          ## the builder refused it, and `why` says what and where, or the verifier did
  AsRefused(usize)    ## built, but this selector refused it, at this source offset
}
## Emit declaration `di` as a function of a program with no legacy function (`SaPeer.SpIr`); a generic one
## as instance `inst` of mono's list (sema's `InstId`). `p` is a fresh program the caller made in `a`; its symbols are what the
## function references.
pub a64_isel_ir := fn(p : ir::IrProg, decls : ptr(rt::Vec), di : usize, inst : Option(usize), in out sb : rt::StrBuf, src : ptr(u8), in out a : rt::Arena, in out why : ir::BuildWhy) -> A64Sel {
  mut si := ir::SelIn.SiLegacy
  match inst {
    Some(ii) => { si = ir::select_input_inst_why(p, decls, src, di, ii, sa_inst_targs(ii), a, why) }
    None => { si = ir::select_input_why(p, decls, src, di, a, why) }
  }
  match si {
    SiBuilt(f) => {
      if sa_sel(f, p, decls, di, sb, src, a, SaPeer.SpIr, inst) { return A64Sel.AsSelected(ir::fn_ret_words(f)) }
      d : Decl = deref(lower_ctx::decl_get(decls, di))
      mut at : usize = d.name_start
      if SA_BEGUN != 0 {
        ip := ir::fn_inst(f, SA_BEGUN - 1)
        if ir::i_has_span(ip) { at = ir::i_span(ip) }
      }
      A64Sel.AsRefused(at)
    }
    SiLegacy => { A64Sel.AsUnbuilt }
  }
}

## The fixed-array parameter boundary (`ir::ap_plan_begin`, #1641's review), run once per program before
## the declaration loop: a function with a fixed-array parameter is IR-built only when every function
## that may call it is selected here (the aarch64 legacy caller passes some arrays by the value of their
## first word, and its array copies are wrong: #1626). Each caller is tried with this selector and
## rewound. The tables come from `a`, which the program loop then allocates past.
pub a64_isel_plan := fn(decls : ptr(rt::Vec), in out sb : rt::StrBuf, src : ptr(u8), in out a : rt::Arena) {
  if not ir::ap_plan_begin(decls, src, a) { return }
  mut first := true
  while ir::ap_round(first) {
    first = false
    mut k : usize = 0
    while k < ir::ap_edges() {
      ro : Option(usize) = ir::ap_next_trial(k)
      match ro {
        Some(r) => {
          fn0 := SA_FN
          mark := sb.len
          ok := a64_isel_try(decls, r, sb, src, a)
          sb.len = mark
          SA_FN = fn0
          ir::ap_trial_result(k, ok)
        }
        None => {}
      }
      k = k + 1
    }
  }
}

## selfhost::lower::isel — the x86_64 instruction selector over the shared IR (`docs/ir.md` §6,
## `docs/ir-slice-1.md` §4, slice 1d). Since the slice-9 flip (`docs/ir.md` §7.4, #980) it is the
## DEFAULT x86 emission; `alatyr x86-legacy` bypasses it and `alatyr x86-ir` spells it out (owner
## decision D5, Codegen §3.1: a verb, never an environment switch).
##
## A function the IR builder BUILT and the verifier accepted is emitted from its IR here instead of by
## `emit_fn`; every other function keeps its legacy emission (owner decision D7). The selector is
## target text only: it never reads the AST. Every width and signedness decision it makes is read from
## the IR value's attributes (§3.8) — the instruction's `ty`/`sg` (a width op's `sg` is its source's)
## and the destination vreg's recorded type — never re-derived.
##
## Frame slots first (§6): vreg `k` lives in the 8-byte slot `-8(k+1)(%rbp)`. Each instruction loads
## its operands into %rax and %rcx, computes into %rax (%rdx a temporary) and stores the full
## 64-bit result: canonical form is the builder's job (V3), and `ext`/`fit` are the only width
## instructions this file emits for an operation. Only caller-saved registers are touched, so a legacy
## caller's %rbx/%r12..%r15 survive. A trap is `ud2` — the legacy emitter's trap, so the exit status
## agrees — with `# trap <kind> <file>:<line>:<col>`.
##
## The convention is the legacy x86 one for the scalar class (`docs/ir-slice-1.md` §3): arguments in
## %rdi, %rsi, %rdx, %rcx, %r8, %r9 (a float in %xmm0.., `sx_arg`), the result in %rax (a float in %xmm0), the legacy mangled label (`emit_mangled_def`),
## so an IR-built and a legacy-emitted function call each other. Both ends of a call re-canonicalize a
## narrow value from its IR type (a parameter at entry, a result after the `call`), because a legacy
## peer does not promise it.
##
## Frame objects (slice 3a, `docs/ir.md` §3.3) sit below the vreg slots, each at its alignment; an
## address operand `$k` is `leaq <its offset>(%rbp)`. `load`/`store` take the width from the IR type,
## `copy`/`zero` are `rep movsb`/`rep stosb` (%rdi, %rsi, %rcx are caller-saved).
##
## A selector may REFUSE a function (an op it does not select, a declaration whose label the legacy
## emitter spells specially); the caller then rewinds the output and emits the function the legacy way.
##
## The file shares its stem with the three twins' selectors (#871: same-stem child modules share one
## namespace), so every name here carries the `sx_`/`Sx`/`x86_` prefix, as theirs carry their own.
(Decl) := ast

## What one function is selected against: the IR, the program its symbols index, the source, the
## declaration list, a per-program function number for local labels, the function's own name span
## (the location of a trap that carries none), the region stack (opener instruction indices), and the
## frame objects: their placement (`ir::frame_place` from 0: one offset per object, then the end) and
## `ftop`, the bytes the frame reserves below %rbp (the vreg slots and then the objects, each rounded
## to 16) — object `k` lives at `-ftop + off_k(%rbp)`. `sret` (#1813) is the frame offset of the slot
## that holds the hidden result pointer of a function legacy returns through it (`sx_sret_words`):
## `-(ftop + 8)(%rbp)`, in sixteen bytes reserved below the objects; none for any other function.
SxX := struct { f : ptr(mut ir::IrFn), p : ir::IrProg, src : ptr(u8), decls : ptr(rt::Vec), fid : usize, fspan : usize, stk : ptr(mut ir::WBuf), fobj : ptr(mut ir::WBuf), ftop : i64, sret : Option(i64) }

## The number of the next function this selector emits, for its `.Lxir<n>_<k>` labels.
mut SX_FN : usize = 0

sx_put := fn(in out sb : rt::StrBuf, s : str) { k := rt::push_str(sb, s) }
sx_int := fn(in out sb : rt::StrBuf, n : i64) { k := rt::push_int(sb, n) }
sx_u := fn(in out sb : rt::StrBuf, n : usize) { k := rt::push_int(sb, i64(n)) }

## The registers this selector names, and their spellings at each width it reads or writes. Only
## caller-saved registers: the scratch pair, %rdx (`idivq`/`mulq`), and the argument registers.
SxR := enum { XrAx, XrCx, XrDx, XrDi, XrSi, XrR8, XrR9 }
## The SSE registers a float crosses a call in: argument register `i`, or the scratch one.
SxF := enum { FxArg(usize), FxTmp }
sx_rq := fn(r : SxR) -> str {
  match r { XrAx => { "%rax" }; XrCx => { "%rcx" }; XrDx => { "%rdx" }; XrDi => { "%rdi" }; XrSi => { "%rsi" }; XrR8 => { "%r8" }; XrR9 => { "%r9" } }
}
sx_rd := fn(r : SxR) -> str {
  match r { XrAx => { "%eax" }; XrCx => { "%ecx" }; XrDx => { "%edx" }; XrDi => { "%edi" }; XrSi => { "%esi" }; XrR8 => { "%r8d" }; XrR9 => { "%r9d" } }
}
sx_rw := fn(r : SxR) -> str {
  match r { XrAx => { "%ax" }; XrCx => { "%cx" }; XrDx => { "%dx" }; XrDi => { "%di" }; XrSi => { "%si" }; XrR8 => { "%r8w" }; XrR9 => { "%r9w" } }
}
sx_rb := fn(r : SxR) -> str {
  match r { XrAx => { "%al" }; XrCx => { "%cl" }; XrDx => { "%dl" }; XrDi => { "%dil" }; XrSi => { "%sil" }; XrR8 => { "%r8b" }; XrR9 => { "%r9b" } }
}
## The integer argument registers of the legacy convention, by position (six; a seventh argument
## travels on the stack, #2125: a parameter is read from there, `sx_stack_param_off`, and a call pushes
## it, `sx_push_stack_args`).
sx_argreg := fn(i : usize) -> Option(SxR) {
  if i == 0 { return Option(SxR).Some(SxR.XrDi) }
  if i == 1 { return Option(SxR).Some(SxR.XrSi) }
  if i == 2 { return Option(SxR).Some(SxR.XrDx) }
  if i == 3 { return Option(SxR).Some(SxR.XrCx) }
  if i == 4 { return Option(SxR).Some(SxR.XrR8) }
  if i == 5 { return Option(SxR).Some(SxR.XrR9) }
  Option(SxR).None
}
SX_MAX_ARGS : usize = 6
## #2125 slice 3: how many arguments ride registers — six, or five when the hidden result pointer
## takes %rdi (`h`): ABI appendix §3.2, "the address is the first integer argument" under System V, so
## the stack starts one argument earlier. Legacy's `reg_cap` (`emit_call_args`, `emit_fn`) is the same.
sx_reg_cap := fn(h : bool) -> usize { if h { return SX_MAX_ARGS - 1 }; SX_MAX_ARGS }
## #2125: the frame offset of parameter `i` (`i >= sx_reg_cap(h)`) — FN-10, ABI appendix §2 and §4.1
## (SysV): the caller pushes the arguments past the register ones, the first of them at the lowest
## address, so above the return address and the saved %rbp it sits at `16(%rbp)` and each later one
## eight bytes higher. The legacy parameter spill reads the same words (`emit_fn`'s stack-arg tier).
sx_stack_param_off := fn(i : usize, h : bool) -> i64 { 16 + i64(i - sx_reg_cap(h)) * 8 }

## A frame slot of the selected function: slot `k` holds IR vreg `k` (frame slots first, §6).
SxSlot := brand(usize)
## The slot of the vreg an operand or a pool entry names.
sx_slot := fn(v : usize) -> SxSlot { SxSlot(v) }
## The frame byte offset of slot `v` (negative, below %rbp).
sx_off := fn(v : SxSlot) -> i64 { 0 - (i64(usize(v)) + 1) * 8 }
## `  movq -off(%rbp), <reg>` / `  movq <reg>, -off(%rbp)`.
sx_ldv := fn(in out sb : rt::StrBuf, r : SxR, v : SxSlot) {
  sx_put(sb, "  movq "); sx_int(sb, sx_off(v)); sx_put(sb, "(%rbp), "); sx_put(sb, sx_rq(r)); sx_put(sb, "\n")
}
sx_stv := fn(in out sb : rt::StrBuf, r : SxR, v : SxSlot) {
  sx_put(sb, "  movq "); sx_put(sb, sx_rq(r)); sx_put(sb, ", "); sx_int(sb, sx_off(v)); sx_put(sb, "(%rbp)\n")
}
## Whether `v` is encodable as a sign-extended 32-bit immediate.
sx_imm32 := fn(v : i64) -> bool { v >= 0 - 2147483648 and v <= 2147483647 }
## Load an operand (a vreg or an immediate) into `reg`. Any other operand kind is not a value here.
sx_ld := fn(in out sb : rt::StrBuf, r : SxR, k : ir::OpndK, v : i64) -> bool {
  match k {
    OkVReg => { sx_ldv(sb, r, sx_slot(usize(v))); true }
    OkImm => {
      if sx_imm32(v) { sx_put(sb, "  movq $") } else { sx_put(sb, "  movabsq $") }
      sx_int(sb, v); sx_put(sb, ", "); sx_put(sb, sx_rq(r)); sx_put(sb, "\n")
      true
    }
    OkNone | OkFrame | OkSym | OkFn | OkLabel | OkLit => { false }
  }
}
sx_lda := fn(in out sb : rt::StrBuf, r : SxR, ip : ptr(mut ir::IrInst)) -> bool { sx_ld(sb, r, ir::i_ak(ip), ir::i_av(ip)) }
sx_ldb := fn(in out sb : rt::StrBuf, r : SxR, ip : ptr(mut ir::IrInst)) -> bool { sx_ld(sb, r, ir::i_bk(ip), ir::i_bv(ip)) }
## Both operands: `a` into %rax, `b` into %rcx.
sx_ld2 := fn(in out sb : rt::StrBuf, ip : ptr(mut ir::IrInst)) -> bool { sx_lda(sb, SxR.XrAx, ip) and sx_ldb(sb, SxR.XrCx, ip) }
## The imm32 value operand `b` DENOTES, if it denotes one: an `OkImm` directly, or the single `const`
## instruction that defines the vreg. The builder lowers a literal to `const` + vreg + spill, so by the
## time an `add` reaches here its literal right operand is usually a vreg — but the value it holds is
## still written in the IR (`%1 = const.u i64 2147483647`), and reading it is consuming an IR fact, not
## re-deriving one (§3.8: every width and signedness decision is read from the value's attributes).
## Refused unless the vreg has EXACTLY one definition, so a re-bound slot can never fold a stale value,
## and refused for a parameter vreg, which `sx_fn`'s prologue defines with no instruction: a `mut`
## parameter assigned one literal would otherwise count one definition and fold that literal over a
## use that reads the argument. The value equals what `sx_ld` would load: `movq $v` sign-extends the
## same imm32 the folded instruction does, so the operation sees the identical 64-bit word.
## The scan is linear and the selector only reaches scalar-leaf functions, so it costs nothing worth
## naming; a table would need indexed writes `ir.al`'s WBuf does not offer.
sx_bimm := fn(x : SxX, ip : ptr(mut ir::IrInst)) -> Option(i64) {
  bv : i64 = ir::i_bv(ip)
  match ir::i_bk(ip) {
    OkImm => {
      if sx_imm32(bv) { return Option(i64).Some(bv) }
      Option(i64).None
    }
    OkVReg => {
      v : usize = usize(bv)
      if v < ir::fn_nparams(x.f) { return Option(i64).None }
      mut defs : usize = 0
      mut got : Option(i64) = Option(i64).None
      ni := ir::fn_ninst(x.f)
      mut i : usize = 0
      while i < ni {
        q := ir::fn_inst(x.f, i)
        if sx_defines(q, v) {
          defs = defs + 1
          if sx_op_is_const(ir::i_op(q)) and sx_bk_is_imm(ir::i_ak(q)) and sx_imm32(ir::i_av(q)) {
            got = Option(i64).Some(ir::i_av(q))
          }
        }
        i = i + 1
      }
      if defs == 1 { return got }
      Option(i64).None
    }
    OkNone | OkFrame | OkSym | OkFn | OkLabel | OkLit => { Option(i64).None }
  }
}
## Whether `q` writes vreg `v`.
sx_defines := fn(q : ptr(mut ir::IrInst), v : usize) -> bool {
  match ir::i_dk(q) {
    OkVReg => { usize(ir::i_dv(q)) == v }
    OkNone | OkImm | OkFrame | OkSym | OkFn | OkLabel | OkLit => { false }
  }
}
sx_bk_is_imm := fn(k : ir::OpndK) -> bool {
  match k { OkImm => { true }; OkNone | OkVReg | OkFrame | OkSym | OkFn | OkLabel | OkLit => { false } }
}
sx_op_is_const := fn(o : ir::Op) -> bool {
  match o {
    OpConst => { true }
    OpFConst | OpAddrSym | OpAddrFrame | OpFnAddr | OpMov | OpAdd | OpSub | OpMul | OpDiv | OpRem | OpAnd | OpOr
      | OpXor | OpNot | OpNeg | OpShl | OpShr | OpRotl | OpRotr | OpExt | OpFit | OpTrunc | OpCmp | OpFCmp | OpFAdd
      | OpFSub | OpFMul | OpFDiv | OpFNeg | OpIToF | OpFToI | OpFExt | OpFDemote | OpBits | OpLoad | OpStore | OpBSwap
      | OpCopy | OpZero | OpGep | OpBound | OpCall | OpCallInd | OpCallC | OpSyscall | OpBlock | OpLoop | OpIf | OpElse
      | OpUnch | OpEnd | OpBr | OpBrIf | OpSwitch | OpRet | OpTrap | OpTrapIf => { false }
  }
}
## `mn %b, %rax` — the shape shared by `addq`/`subq`/`andq`/`orq`/`xorq`/`cmpq`/signed `imulq`: the
## literal rides the instruction when it fits imm32, and %rcx is loaded only when it does not. Loading
## %rax first is what makes the fold free: nothing else touches %rcx on the folded path.
sx_alu := fn(in out sb : rt::StrBuf, x : SxX, ip : ptr(mut ir::IrInst), mn : str) -> bool {
  if not sx_lda(sb, SxR.XrAx, ip) { return false }
  match sx_bimm(x, ip) {
    Some(v) => { sx_put(sb, "  "); sx_put(sb, mn); sx_put(sb, " $"); sx_int(sb, v); sx_put(sb, ", %rax\n") }
    None => {
      if not sx_ldb(sb, SxR.XrCx, ip) { return false }
      sx_put(sb, "  "); sx_put(sb, mn); sx_put(sb, " %rcx, %rax\n")
    }
  }
  true
}
## The destination vreg of `ip`, if it defines one.
sx_dst := fn(ip : ptr(mut ir::IrInst)) -> Option(SxSlot) {
  match ir::i_dk(ip) {
    OkVReg => { Option(SxSlot).Some(sx_slot(usize(ir::i_dv(ip)))) }
    OkNone | OkImm | OkFrame | OkSym | OkFn | OkLabel | OkLit => { Option(SxSlot).None }
  }
}
## Store %rax into `ip`'s destination.
sx_strax := fn(in out sb : rt::StrBuf, ip : ptr(mut ir::IrInst)) -> bool {
  dv : Option(SxSlot) = sx_dst(ip)
  match dv { Some(d) => { sx_stv(sb, SxR.XrAx, d); true }; None => { false } }
}

## The index of a region-opening instruction (`block`, `loop`, `if`, `else`, `unchecked`) within its
## function: the identity of the region, and of the one label it owns.
SxAt := brand(usize)
## `.Lxir<fn>_<k>` — the one label family of a selected function. A region opener at instruction `k`
## names its label by `k`: a `block`'s end, a `loop`'s head, an `if`'s false arm, an `else`'s join.
sx_lbl := fn(in out sb : rt::StrBuf, x : SxX, k : SxAt) { sx_put(sb, ".Lxir"); sx_u(sb, x.fid); sx_put(sb, "_"); sx_u(sb, usize(k)) }
sx_def_lbl := fn(in out sb : rt::StrBuf, x : SxX, k : SxAt) { sx_lbl(sb, x, k); sx_put(sb, ":\n") }
sx_ret_lbl := fn(in out sb : rt::StrBuf, x : SxX) { sx_put(sb, ".Lxir"); sx_u(sb, x.fid); sx_put(sb, "_ret") }
## `.Lxir<fn>_s<k>` — the label of the function's `str` literal `k` (#1576).
sx_lit_lbl := fn(in out sb : rt::StrBuf, x : SxX, k : usize) { sx_put(sb, ".Lxir"); sx_u(sb, x.fid); sx_put(sb, "_s"); sx_u(sb, k) }
## The function's `str` literals, each its bytes under `sx_lit_lbl` in `.rodata` (read-only: a `str`'s
## bytes are `[u8]`, not `[mut u8]`, Stdlib appendix §3.6).
sx_lits := fn(in out sb : rt::StrBuf, x : SxX) {
  n := ir::prog_nlits(x.p)
  if n == 0 { return }
  sx_put(sb, "  .pushsection .rodata\n")
  mut k : usize = 0
  while k < n {
    sx_lit_lbl(sb, x, k)
    sx_put(sb, ":\n")
    ir::put_lit_data(sb, x.p, k)
    k = k + 1
  }
  sx_put(sb, "  .popsection\n")
}

## `  ud2 # trap <kind> <file>:<line>:<col>` (§3.6).
sx_trap := fn(in out sb : rt::StrBuf, x : SxX, tk : ir::TrapKind, ip : ptr(mut ir::IrInst)) {
  tn := ir::trap_name(tk)
  sx_put(sb, "  ud2 # trap ")
  sx_put(sb, tn)
  sx_put(sb, " ")
  ir::put_inst_loc(sb, x.src, ip, x.fspan)
  sx_put(sb, "\n")
}
## `  <jcc> 1f`, the trap, `1:` — a trap taken when the condition `jcc` names is FALSE.
sx_trap_unless := fn(in out sb : rt::StrBuf, x : SxX, jcc : str, tk : ir::TrapKind, ip : ptr(mut ir::IrInst)) {
  sx_put(sb, "  "); sx_put(sb, jcc); sx_put(sb, " 1f\n")
  sx_trap(sb, x, tk, ip)
  sx_put(sb, "1:\n")
}

## `r ← canonical(r)` at type `ty` with signedness `sg` (§3.2): a narrow integer is sign- or
## zero-extended from its width; a 64-bit value, a `bool` and a pointer are already their word.
sx_canon := fn(in out sb : rt::StrBuf, r : SxR, ty : ir::Kty, sg : ir::Sgn) -> bool {
  q := sx_rq(r)
  dw := sx_rd(r)
  w := sx_rw(r)
  b := sx_rb(r)
  match ty {
    KI8 => { sx_narrow(sb, sg, "  movsbq ", b, q, "  movzbl ", b, dw) }
    KI16 => { sx_narrow(sb, sg, "  movswq ", w, q, "  movzwl ", w, dw) }
    KI32 => { sx_narrow(sb, sg, "  movslq ", dw, q, "  movl ", dw, dw) }
    KI64 | KBool | KPtr => { true }
    ## An `f64` is its word; an `f32` is its encoding in the low half and zeros above, as every op that
    ## writes one leaves it.
    KF32 | KF64 => { true }
    KNone => { false }
  }
}
## A narrow extension: `<sext> src, dst` for a signed type, `<zext> src, dst` (a 32-bit write clears
## the upper word) for an unsigned one. A narrow integer always carries a signedness.
sx_narrow := fn(in out sb : rt::StrBuf, sg : ir::Sgn, sext : str, ss : str, sd : str, zext : str, zs : str, zd : str) -> bool {
  match sg {
    SgS => { sx_put(sb, sext); sx_put(sb, ss); sx_put(sb, ", "); sx_put(sb, sd); sx_put(sb, "\n"); true }
    SgU => { sx_put(sb, zext); sx_put(sb, zs); sx_put(sb, ", "); sx_put(sb, zd); sx_put(sb, "\n"); true }
    SgNone => { false }
  }
}
## Canonicalize slot `v` in place, from its recorded type (a parameter at entry, a call's result).
sx_canon_slot := fn(in out sb : rt::StrBuf, x : SxX, v : SxSlot) -> bool {
  ty : ir::Kty = ir::vreg_ty(x.f, usize(v))
  sg : ir::Sgn = ir::vreg_sg(x.f, usize(v))
  if not ir::kty_is_narrow(ty) { return true }
  sx_ldv(sb, SxR.XrAx, v)
  if not sx_canon(sb, SxR.XrAx, ty, sg) { return false }
  sx_stv(sb, SxR.XrAx, v)
  true
}

## The `setcc` suffix of an integer comparison predicate, read at the op's spelled signedness. An
## unsigned ordering uses the carry conditions, so `0 < u64::MAX` reads true. Equality spells no
## signedness and reads the words either way; an ordering without one is not selected here.
sx_cc_code := fn(c : ir::Cc, sg : ir::Sgn) -> Option(str) {
  match c {
    CcEq => { Option(str).Some("e") }
    CcNe => { Option(str).Some("ne") }
    CcLt => { match sg { SgS => { Option(str).Some("l") }; SgU => { Option(str).Some("b") }; SgNone => { Option(str).None } } }
    CcLe => { match sg { SgS => { Option(str).Some("le") }; SgU => { Option(str).Some("be") }; SgNone => { Option(str).None } } }
    CcGt => { match sg { SgS => { Option(str).Some("g") }; SgU => { Option(str).Some("a") }; SgNone => { Option(str).None } } }
    CcGe => { match sg { SgS => { Option(str).Some("ge") }; SgU => { Option(str).Some("ae") }; SgNone => { Option(str).None } } }
    CcNone => { Option(str).None }
  }
}

## ── the operations ──

## The three ring operations, the two division results, the two shifts, the two rotations.
SxArith := enum { XaAdd, XaSub, XaMul }
SxDivK := enum { XdQuot, XdRem }
SxShift := enum { XsShl, XsShr }
SxRot := enum { XrRotl, XrRotr }

## `const` / `mov`: the operand's word into the destination.
sx_move := fn(in out sb : rt::StrBuf, ip : ptr(mut ir::IrInst)) -> bool {
  if not sx_lda(sb, SxR.XrAx, ip) { return false }
  sx_strax(sb, ip)
}
## `+ - *` at 64 bits. `chk` traps `overflow` on the operation's own signedness: a signed overflow sets
## OF, an unsigned `add`/`sub` sets CF; an unsigned product overflows when its high word (`mulq`'s
## %rdx, which sets CF and OF) is not zero.
sx_arith := fn(in out sb : rt::StrBuf, x : SxX, ip : ptr(mut ir::IrInst), o : SxArith) -> bool {
  if not ir::kty_eq(ir::i_ty(ip), ir::Kty.KI64) { return false }
  if not ir::mode_is_chk(ir::i_md(ip)) {
    match o {
      XaAdd => { if not sx_alu(sb, x, ip, "addq") { return false } }
      XaSub => { if not sx_alu(sb, x, ip, "subq") { return false } }
      XaMul => { if not sx_alu(sb, x, ip, "imulq") { return false } }
    }
    return sx_strax(sb, ip)
  }
  sg : ir::Sgn = ir::i_sg(ip)
  match sg {
    SgS => {
      match o {
        XaAdd => { if not sx_alu(sb, x, ip, "addq") { return false } }
        XaSub => { if not sx_alu(sb, x, ip, "subq") { return false } }
        XaMul => { if not sx_alu(sb, x, ip, "imulq") { return false } }
      }
      sx_trap_unless(sb, x, "jno", ir::TrapKind.TkOverflow, ip)
    }
    SgU => {
      match o {
        XaAdd => { if not sx_alu(sb, x, ip, "addq") { return false } }
        XaSub => { if not sx_alu(sb, x, ip, "subq") { return false } }
        ## NO fold here, and this is the one place the rule is not a style choice: `mulq` has no
        ## immediate form at all — it reads %rdx:%rax and sets CF/OF from the HIGH WORD, which is
        ## exactly what the trap below reads. Folding would change what the instruction computes.
        XaMul => { if not sx_ld2(sb, ip) { return false } sx_put(sb, "  mulq %rcx\n") }
      }
      sx_trap_unless(sb, x, "jnc", ir::TrapKind.TkOverflow, ip)
    }
    SgNone => { return false }
  }
  sx_strax(sb, ip)
}
## `/ %` at 64 bits. `chk` traps `div_zero` on a zero divisor and, signed, `div_overflow` on
## `MIN / -1` (§4); the builder states both checks before the op as well, and the op keeps its own
## meaning regardless. A checked signed `rem` by `-1` is `0` with no trap and no `idivq` (Concurrency
## §6.1, #1398). Any other mode is the hardware division (`hw`, owner decision D1: x86's
## `idivq`/`divq` fault — SIGFPE — on a zero divisor and on `MIN / -1`, as the legacy emitter's do).
sx_div := fn(in out sb : rt::StrBuf, x : SxX, ip : ptr(mut ir::IrInst), o : SxDivK) -> bool {
  if not ir::kty_eq(ir::i_ty(ip), ir::Kty.KI64) { return false }
  if not sx_ld2(sb, ip) { return false }
  sg : ir::Sgn = ir::i_sg(ip)
  mut signed := false
  match sg { SgS => { signed = true }; SgU => {}; SgNone => { return false } }
  chk := ir::mode_is_chk(ir::i_md(ip))
  mut rem := false
  match o { XdQuot => {}; XdRem => { rem = true } }
  if chk {
    sx_put(sb, "  testq %rcx, %rcx\n")
    sx_trap_unless(sb, x, "jnz", ir::TrapKind.TkDivZero, ip)
    if signed and not rem {
      sx_put(sb, "  cmpq $-1, %rcx\n  jne 1f\n  movabsq $-9223372036854775808, %rdx\n  cmpq %rdx, %rax\n")
      sx_trap_unless(sb, x, "jne", ir::TrapKind.TkDivOverflow, ip)
    }
  }
  if chk and signed and rem {
    ## A checked `rem` by `-1` is `0` for every dividend, `MIN` included (Concurrency §6.1, #1398). The
    ## `idivq` would fault (#DE) on `MIN`, so the `-1` divisor skips it with a zero remainder.
    sx_put(sb, "  xorl %edx, %edx\n  cmpq $-1, %rcx\n  je 1f\n  cqto\n  idivq %rcx\n1:\n")
  } else if signed { sx_put(sb, "  cqto\n  idivq %rcx\n") } else { sx_put(sb, "  xorl %edx, %edx\n  divq %rcx\n") }
  if rem { sx_put(sb, "  movq %rdx, %rax\n") }
  sx_strax(sb, ip)
}
## `& | ^` on canonical operands, at any integer width or `bool` (canonical-preserving, V3).
sx_bits := fn(in out sb : rt::StrBuf, x : SxX, ip : ptr(mut ir::IrInst), mn : str) -> bool {
  if not sx_alu(sb, x, ip, mn) { return false }
  sx_strax(sb, ip)
}
## `shl`/`shr` at 64 bits. `chk` traps `shift_range` on a count ≥ 64; otherwise (`hw`, or a `wrap` the
## builder proved in range) the register shift. `shr` is arithmetic on a signed value, logical on an
## unsigned one — the op's spelled signedness.
sx_shift := fn(in out sb : rt::StrBuf, x : SxX, ip : ptr(mut ir::IrInst), o : SxShift) -> bool {
  if not ir::kty_eq(ir::i_ty(ip), ir::Kty.KI64) { return false }
  if not sx_ld2(sb, ip) { return false }
  if ir::mode_is_chk(ir::i_md(ip)) {
    sx_put(sb, "  cmpq $64, %rcx\n")
    sx_trap_unless(sb, x, "jb", ir::TrapKind.TkShiftRange, ip)
  }
  match o {
    XsShl => { sx_put(sb, "  shlq %cl, %rax\n") }
    XsShr => {
      sg : ir::Sgn = ir::i_sg(ip)
      match sg {
        SgS => { sx_put(sb, "  sarq %cl, %rax\n") }
        SgU => { sx_put(sb, "  shrq %cl, %rax\n") }
        SgNone => { return false }
      }
    }
  }
  sx_strax(sb, ip)
}
## `rotl`/`rotr` at 64 bits (the builder spells a narrow rotation with shifts); the count is taken
## mod 64 by the instruction.
sx_rot := fn(in out sb : rt::StrBuf, ip : ptr(mut ir::IrInst), o : SxRot) -> bool {
  if not ir::kty_eq(ir::i_ty(ip), ir::Kty.KI64) { return false }
  if not sx_ld2(sb, ip) { return false }
  match o {
    XrRotl => { sx_put(sb, "  rolq %cl, %rax\n") }
    XrRotr => { sx_put(sb, "  rorq %cl, %rax\n") }
  }
  sx_strax(sb, ip)
}
## `ext T <- F`: wrap or widen to the DESTINATION's type and signedness (§3.4). The source is
## canonical, so its word is its value; the destination's recorded type decides the extension.
sx_ext := fn(in out sb : rt::StrBuf, x : SxX, ip : ptr(mut ir::IrInst)) -> bool {
  dv : Option(SxSlot) = sx_dst(ip)
  match dv {
    Some(d) => {
      if not sx_lda(sb, SxR.XrAx, ip) { return false }
      ty : ir::Kty = ir::i_ty(ip)
      sg : ir::Sgn = ir::vreg_sg(x.f, usize(d))
      if not ir::kty_is_int(ty) { return false }
      if not sx_canon(sb, SxR.XrAx, ty, sg) { return false }
      sx_stv(sb, SxR.XrAx, d)
      true
    }
    None => { false }
  }
}
## `fit T <- F`: the checked narrow. The value fits when its canonical form at the destination type is
## the same word AND, when the two signednesses differ, the source is not negative as read by its own
## (signed source) or does not exceed the signed range (unsigned source) — both are "bit 63 clear".
## Otherwise it traps with the op's kind (`narrow`, or `div_overflow` for a narrowed quotient).
sx_fit := fn(in out sb : rt::StrBuf, x : SxX, ip : ptr(mut ir::IrInst)) -> bool {
  dv : Option(SxSlot) = sx_dst(ip)
  match dv {
    Some(d) => {
      if not sx_lda(sb, SxR.XrAx, ip) { return false }
      ty : ir::Kty = ir::i_ty(ip)
      sg : ir::Sgn = ir::vreg_sg(x.f, usize(d))
      ## A width op spells its SOURCE's signedness (V4); the destination's is its vreg's.
      fsg : ir::Sgn = ir::i_sg(ip)
      if not ir::kty_is_int(ty) { return false }
      sx_put(sb, "  movq %rax, %rcx\n")
      if not sx_canon(sb, SxR.XrCx, ty, sg) { return false }
      sx_put(sb, "  cmpq %rax, %rcx\n  jne 2f\n")
      if not ir::sgn_eq(sg, fsg) { sx_put(sb, "  testq %rax, %rax\n  js 2f\n") }
      sx_put(sb, "  jmp 1f\n2:\n")
      sx_trap(sb, x, ir::i_tk(ip), ip)
      sx_put(sb, "1:\n")
      sx_stv(sb, SxR.XrCx, d)
      true
    }
    None => { false }
  }
}
## `cmp` → `bool`: the predicate's condition at the op's spelled signedness.
sx_cmp := fn(in out sb : rt::StrBuf, x : SxX, ip : ptr(mut ir::IrInst)) -> bool {
  co : Option(str) = sx_cc_code(ir::i_cc(ip), ir::i_sg(ip))
  match co {
    Some(c) => {
      if not sx_alu(sb, x, ip, "cmpq") { return false }
      sx_put(sb, "  set")
      sx_put(sb, c)
      sx_put(sb, " %al\n  movzbl %al, %eax\n")
      sx_strax(sb, ip)
    }
    None => { false }
  }
}
## ── floating point (docs/ir.md §7.2, slice 8) ──
## A float vreg's slot holds the value's encoding: an `f64` in the whole word, an `f32` in the low half
## with the upper half zero. Operations go through %xmm0 at the value's own format, so an `f32` is
## rounded once, at `f32`. SSE keeps subnormals and rounds to nearest, ties to even (Concurrency §7).

## Load the float vreg operand `(k, v)` of type `ty` into `reg`.
sx_fld := fn(in out sb : rt::StrBuf, reg : str, ty : ir::Kty, k : ir::OpndK, v : i64) -> bool {
  match k {
    OkVReg => {
      sx_put(sb, sx_fmn(ty, "  movsd ", "  movss "))
      sx_int(sb, sx_off(sx_slot(usize(v))))
      sx_put(sb, "(%rbp), ")
      sx_put(sb, reg)
      sx_put(sb, "\n")
      true
    }
    OkNone | OkImm | OkFrame | OkSym | OkFn | OkLabel | OkLit => { false }
  }
}
## The spelling for `ty`: `d` for `f64`, `s` for `f32`.
sx_fmn := fn(ty : ir::Kty, d : str, s : str) -> str { if ir::kty_eq(ty, ir::Kty.KF32) { return s }; d }
## Store %xmm0, a value of float type `ty`, into `ip`'s destination, an `f32` with its upper half zero.
sx_fst := fn(in out sb : rt::StrBuf, ip : ptr(mut ir::IrInst), ty : ir::Kty) -> bool {
  sx_put(sb, sx_fmn(ty, "  movq %xmm0, %rax\n", "  movd %xmm0, %eax\n"))
  sx_strax(sb, ip)
}
## `fadd`, `fsub`, `fmul`, `fdiv`: `mn` is the instruction without its format suffix.
sx_fbin := fn(in out sb : rt::StrBuf, ip : ptr(mut ir::IrInst), mn : str) -> bool {
  ty : ir::Kty = ir::i_ty(ip)
  if not sx_fld(sb, "%xmm0", ty, ir::i_ak(ip), ir::i_av(ip)) { return false }
  if not sx_fld(sb, "%xmm1", ty, ir::i_bk(ip), ir::i_bv(ip)) { return false }
  sx_put(sb, "  ")
  sx_put(sb, mn)
  sx_put(sb, sx_fmn(ty, "sd", "ss"))
  sx_put(sb, " %xmm1, %xmm0\n")
  sx_fst(sb, ip, ty)
}
## `fext` (exact) and `fdemote` (rounded to nearest, ties to even): from `ip`'s source format to its own.
sx_fcvt := fn(in out sb : rt::StrBuf, ip : ptr(mut ir::IrInst)) -> bool {
  from : ir::Kty = ir::i_from(ip)
  if not sx_fld(sb, "%xmm0", from, ir::i_ak(ip), ir::i_av(ip)) { return false }
  sx_put(sb, sx_fmn(from, "  cvtsd2ss %xmm0, %xmm0\n", "  cvtss2sd %xmm0, %xmm0\n"))
  sx_fst(sb, ip, ir::i_ty(ip))
}
## `bits`: the operand's word, canonical at the destination: zeros above an `f32`, the extension of a narrow
## integer (a narrow one arises only against an `f32`).
sx_reinterpret := fn(in out sb : rt::StrBuf, x : SxX, ip : ptr(mut ir::IrInst)) -> bool {
  ty : ir::Kty = ir::i_ty(ip)
  if ir::kty_eq(ty, ir::Kty.KF32) {
    if not sx_lda(sb, SxR.XrAx, ip) { return false }
    sx_put(sb, "  movl %eax, %eax\n")
    return sx_strax(sb, ip)
  }
  if ir::kty_is_narrow(ty) { return sx_ext(sb, x, ip) }
  sx_move(sb, ip)
}
## `itof`: the canonical 64-bit word of the source converted at the destination's format, rounded once.
## `cvtsi2sd` reads a signed word, so a `u64` at or above 2^63 is halved first with its lowest bit kept
## sticky, which leaves the rounding what it was, and the result doubled.
sx_itof := fn(in out sb : rt::StrBuf, ip : ptr(mut ir::IrInst)) -> bool {
  ty : ir::Kty = ir::i_ty(ip)
  if not sx_lda(sb, SxR.XrAx, ip) { return false }
  cv := sx_fmn(ty, "  cvtsi2sdq %rax, %xmm0\n", "  cvtsi2ssq %rax, %xmm0\n")
  wide := ir::kty_eq(ir::i_from(ip), ir::Kty.KI64) and ir::sgn_eq(ir::i_sg(ip), ir::Sgn.SgU)
  if wide { sx_put(sb, "  testq %rax, %rax\n  js 1f\n") }
  sx_put(sb, cv)
  if wide {
    sx_put(sb, "  jmp 2f\n1:\n  movq %rax, %rcx\n  shrq $1, %rax\n  andl $1, %ecx\n  orq %rcx, %rax\n")
    sx_put(sb, cv)
    sx_put(sb, sx_fmn(ty, "  addsd %xmm0, %xmm0\n2:\n", "  addss %xmm0, %xmm0\n2:\n"))
  }
  sx_fst(sb, ip, ty)
}
## `ftoi` to a 64-bit integer, toward zero. An `f32` widens first, exactly, so one pair of `f64` bounds
## serves both formats. The checked form traps on a NaN and outside the range; a `u64` at or above 2^63
## converts its distance above 2^63.
sx_ftoi := fn(in out sb : rt::StrBuf, x : SxX, ip : ptr(mut ir::IrInst)) -> bool {
  if not ir::kty_eq(ir::i_ty(ip), ir::Kty.KI64) { return false }
  from : ir::Kty = ir::i_from(ip)
  if not sx_fld(sb, "%xmm0", from, ir::i_ak(ip), ir::i_av(ip)) { return false }
  sx_put(sb, sx_fmn(from, "", "  cvtss2sd %xmm0, %xmm0\n"))
  signed := ir::sgn_eq(ir::i_sg(ip), ir::Sgn.SgS)
  if ir::mode_is_chk(ir::i_md(ip)) {
    mut name := "u64"
    if signed { name = "i64" }
    b := lower_layout::f2i_bounds(name)
    sx_f2i_bound(sb, b.lo)
    sx_put(sb, "  ucomisd %xmm1, %xmm0\n")
    ## `ja` is false for an unordered pair, so the first bound refuses a NaN as well.
    sx_trap_unless(sb, x, "ja", ir::i_tk(ip), ip)
    sx_f2i_bound(sb, b.hi)
    sx_put(sb, "  ucomisd %xmm0, %xmm1\n")
    sx_trap_unless(sb, x, "ja", ir::i_tk(ip), ip)
  }
  if signed { sx_put(sb, "  cvttsd2siq %xmm0, %rax\n"); return sx_strax(sb, ip) }
  sx_f2i_bound(sb, "0x43e0000000000000")
  sx_put(sb, "  ucomisd %xmm1, %xmm0\n  jae 1f\n  cvttsd2siq %xmm0, %rax\n  jmp 2f\n1:\n")
  sx_put(sb, "  subsd %xmm1, %xmm0\n  cvttsd2siq %xmm0, %rax\n  btcq $63, %rax\n2:\n")
  sx_strax(sb, ip)
}
## The `f64` with encoding `bits` into %xmm1.
sx_f2i_bound := fn(in out sb : rt::StrBuf, bits : str) {
  sx_put(sb, "  movabsq $"); sx_put(sb, bits); sx_put(sb, ", %rcx\n  movq %rcx, %xmm1\n")
}
## `fneg`: the sign bit flipped, whatever the value (a zero or a NaN included).
sx_fneg := fn(in out sb : rt::StrBuf, ip : ptr(mut ir::IrInst)) -> bool {
  if not sx_lda(sb, SxR.XrAx, ip) { return false }
  sx_put(sb, sx_fmn(ir::i_ty(ip), "  btcq $63, %rax\n", "  btcl $31, %eax\n"))
  sx_strax(sb, ip)
}
## `fcmp`: `ucomis` leaves CF, ZF and PF set for an unordered pair, so `>` and `>=` read `seta`/`setae`,
## `<` and `<=` compare the operands the other way round, and the equalities ask PF too: with a NaN
## every relation is false and `!=` true (Concurrency §7.5).
sx_fcmp := fn(in out sb : rt::StrBuf, ip : ptr(mut ir::IrInst)) -> bool {
  ty : ir::Kty = ir::i_ty(ip)
  if not sx_fld(sb, "%xmm0", ty, ir::i_ak(ip), ir::i_av(ip)) { return false }
  if not sx_fld(sb, "%xmm1", ty, ir::i_bk(ip), ir::i_bv(ip)) { return false }
  ab := sx_fmn(ty, "  ucomisd %xmm1, %xmm0\n", "  ucomiss %xmm1, %xmm0\n")
  ba := sx_fmn(ty, "  ucomisd %xmm0, %xmm1\n", "  ucomiss %xmm0, %xmm1\n")
  match ir::i_cc(ip) {
    CcEq => { sx_put(sb, ab); sx_put(sb, "  sete %al\n  setnp %cl\n  andb %cl, %al\n") }
    CcNe => { sx_put(sb, ab); sx_put(sb, "  setne %al\n  setp %cl\n  orb %cl, %al\n") }
    CcGt => { sx_put(sb, ab); sx_put(sb, "  seta %al\n") }
    CcGe => { sx_put(sb, ab); sx_put(sb, "  setae %al\n") }
    CcLt => { sx_put(sb, ba); sx_put(sb, "  seta %al\n") }
    CcLe => { sx_put(sb, ba); sx_put(sb, "  setae %al\n") }
    CcNone => { return false }
  }
  sx_put(sb, "  movzbl %al, %eax\n")
  sx_strax(sb, ip)
}
## The index of the declaration a symbol operand names.
sx_sym_di := fn(x : SxX, ip : ptr(mut ir::IrInst)) -> Option(u64) {
  match ir::i_ak(ip) {
    OkSym => { Option(u64).Some(u64(ir::sym_decl(x.p, ir::SymId(usize(ir::i_av(ip)))))) }
    OkNone | OkVReg | OkImm | OkFrame | OkFn | OkLabel | OkLit => { Option(u64).None }
  }
}
## The declaration a symbol operand names.
sx_sym_decl := fn(x : SxX, ip : ptr(mut ir::IrInst)) -> Option(ptr(Decl)) {
  dio : Option(u64) = sx_sym_di(x, ip)
  match dio {
    Some(di) => {
      Option(ptr(Decl)).Some(lower_ctx::decl_get(x.decls, usize(di)))
    }
    None => { Option(ptr(Decl)).None }
  }
}
## `addr @g` of a module scalar: the address of the `.data` cell `emit_program` gives it, under the
## legacy global naming (`emit_mangled_def`, as `emit_global_label` spells it). A symbol without such a
## cell is refused.
##
## `addr @str<k>` of a `str` literal (#1576): the address of its bytes, which `sx_lits` emits after
## the function under `sx_lit_lbl`.
##
## #1706: an immutable scalar or struct global is inlined where it is read, so it has a cell only where its
## address is taken: one read-only cell for the program (`emit_ro_global_cell`). #1992: a constant whose
## initializer that cell cannot hold is read from one the function writes for itself (`sx_const_cell`); the
## builder takes no `ptr()` of such a constant (`ib_global_addressable`), so no address of it is seen.
sx_addr := fn(in out sb : rt::StrBuf, x : SxX, ip : ptr(mut ir::IrInst), i : usize, a : rt::Arena) -> bool {
  if ir::opndk_is_lit(ir::i_ak(ip)) {
    sx_put(sb, "  leaq ")
    sx_lit_lbl(sb, x, usize(ir::i_av(ip)))
    sx_put(sb, "(%rip), %rax\n")
    return sx_strax(sb, ip)
  }
  gdo : Option(ptr(Decl)) = sx_sym_decl(x, ip)
  match gdo {
    Some(gq) => {
      g : Decl = deref(gq)
      ## A module value whose type mentions an `f32` is laid out by the legacy data emitter, a word each;
      ## only a plain `f32` cell is read as that. A float constant without storage has no word here.
      fc := sx_float_cell(x, g)
      if fc and not global_needs_storage(x.src, g) { return false }
      if not fc and ir::f32cell::f32_in_decl(x.decls, x.src, g) { return false }
      if g.kind == lower_layout::DECL_KIND_VALUE and not g.is_fn and not global_needs_storage(x.src, g) and not global_has_ro_cell(x.src, g) {
        return sx_const_cell(sb, x, ip, i, g, a)
      }
      ## #1960: a folded `Option(ptr(T))` global is one word at its label too (the data emitter's `global_folded_span` arm).
      ## #1639: a struct global laid out as a run of one-word cells (`global_word_struct_cells`) is
      ## addressable too: `addr @G` names its first cell, and a field access adds the field's `8 * i`.
      ## #1992: so is an array global laid out so (`global_word_array_cells`, the builder's own test in
      ## `ib_global_cells_decl`): the legacy data emitter writes one `.quad` per element at the label, and
      ## the builder's `gep` steps 8 bytes, as the aarch64 and riscv64 selectors already take it.
      has_cell := lower_layout::global_has_scalar_cell(g) or lower_layout::global_has_folded_ptr_cell(g, x.src)
        or lower_layout::global_word_struct_cells(g) > 0 or lower_layout::global_word_array_cells(g) > 0
        or lower_layout::global_folded_array_cells(g, x.src) > 0 or lower_layout::global_has_brand_cell(x.decls, x.src, g)
        or fc
      ## A read-only cell also holds a computed word (`Q : u64 = 1000 / 7`), when its value is certain.
      if not has_cell and (global_needs_storage(x.src, g) or not sx_const_known(x, g, a)) { return false }
      if not global_needs_storage(x.src, g) and not emit_ro_global_cell(sb, x.decls, x.src, g, a) { return false }
      sx_put(sb, "  leaq ")
      emit_mangled_def(sb, x.src, g.mod_start, g.mod_len, g.name_start, g.name_len)
      sx_put(sb, "(%rip), %rax\n")
      sx_strax(sb, ip)
    }
    None => { false }
  }
}
## Is `g` a float constant's module value, whose cell the data emitter writes as one `f64` word?
sx_float_cell := fn(x : SxX, g : Decl) -> bool {
  fg : ir::fglobal::FGlobal = ir::fglobal::fglobal_of(x.decls, x.src, g)
  ir::fglobal::fglobal_is(fg)
}
## `addr @g` of a module constant `emit_program` gives no cell: its value (`x86_const_value`) in `.rodata`,
## under `.Lxir<fn>_c<i>` for the instruction `i` that names it. A narrow read takes the word's low bytes,
## which are the value at that width.
sx_const_cell := fn(in out sb : rt::StrBuf, x : SxX, ip : ptr(mut ir::IrInst), i : usize, g : Decl, a : rt::Arena) -> bool {
  vo : Option(i64) = x86_const_value(x.decls, x.src, g, a, 0)
  match vo {
    Some(v) => {
      sx_put(sb, "  .pushsection .rodata\n  .balign 8\n")
      sx_const_lbl(sb, x, i)
      ## Two halves, low first: `sx_int` of the least i64 would negate it.
      ## unchecked-ok: the word's bit pattern, read unsigned to split it; every i64 has one.
      u := unchecked bitcast(usize, v)
      sx_put(sb, ":\n  .long "); sx_u(sb, u % 4294967296); sx_put(sb, ", "); sx_u(sb, u / 4294967296); sx_put(sb, "\n  .popsection\n  leaq ")
      sx_const_lbl(sb, x, i)
      sx_put(sb, "(%rip), %rax\n")
      sx_strax(sb, ip)
    }
    None => { false }
  }
}
## Does the compiler know the word constant `g` holds?
sx_const_known := fn(x : SxX, g : Decl, a : rt::Arena) -> bool {
  vo : Option(i64) = x86_const_value(x.decls, x.src, g, a, 0)
  match vo { Some(v) => { true }; None => { false } }
}
sx_const_lbl := fn(in out sb : rt::StrBuf, x : SxX, i : usize) { sx_put(sb, ".Lxir"); sx_u(sb, x.fid); sx_put(sb, "_c"); sx_u(sb, i) }
## An ADDRESS operand into `r`: a `ptr` vreg's value, or a frame object's address.
sx_base := fn(in out sb : rt::StrBuf, x : SxX, r : SxR, k : ir::OpndK, v : i64) -> bool {
  match k {
    OkVReg => { sx_ldv(sb, r, sx_slot(usize(v))); true }
    OkFrame => {
      sx_put(sb, "  leaq "); sx_int(sb, i64(ir::wb_get(x.fobj, usize(v))) - x.ftop); sx_put(sb, "(%rbp), "); sx_put(sb, sx_rq(r)); sx_put(sb, "\n")
      true
    }
    OkNone | OkImm | OkSym | OkFn | OkLabel | OkLit => { false }
  }
}
## `store T [a + off], v`: the value's low `T`-width bytes (base in %rax, value in %rcx).
sx_store := fn(in out sb : rt::StrBuf, x : SxX, ip : ptr(mut ir::IrInst)) -> bool {
  off := ir::i_off(ip)
  if not sx_imm32(off) { return false }
  if not sx_base(sb, x, SxR.XrAx, ir::i_ak(ip), ir::i_av(ip)) { return false }
  if not sx_ldb(sb, SxR.XrCx, ip) { return false }
  ty : ir::Kty = ir::i_ty(ip)
  mut mn : str = ""
  match ty {
    KI8 | KBool => { mn = "  movb %cl, " }
    KI16 => { mn = "  movw %cx, " }
    KI32 | KF32 => { mn = "  movl %ecx, " }
    KI64 | KPtr | KF64 => { mn = "  movq %rcx, " }
    KNone => { return false }
  }
  sx_put(sb, mn)
  sx_int(sb, off)
  sx_put(sb, "(%rax)\n")
  true
}
## `gep a, i, stride` (slice 3c): `a + i * stride`, no check (§3.4) — the stride is the op's offset.
sx_gep := fn(in out sb : rt::StrBuf, ip : ptr(mut ir::IrInst)) -> bool {
  st := ir::i_off(ip)
  if not sx_imm32(st) { return false }
  if not sx_ld2(sb, ip) { return false }
  sx_put(sb, "  imulq $"); sx_int(sb, st); sx_put(sb, ", %rcx, %rcx\n  addq %rcx, %rax\n")
  sx_strax(sb, ip)
}
## `bound i, n` (slice 3c): trap with the op's kind (`bounds`) unless `i < n`, read unsigned.
sx_bound := fn(in out sb : rt::StrBuf, x : SxX, ip : ptr(mut ir::IrInst)) -> bool {
  if not sx_ld2(sb, ip) { return false }
  sx_put(sb, "  cmpq %rcx, %rax\n")
  sx_trap_unless(sb, x, "jb", ir::i_tk(ip), ip)
  true
}
## `addr $k`.
sx_addr_frame := fn(in out sb : rt::StrBuf, x : SxX, ip : ptr(mut ir::IrInst)) -> bool {
  if not sx_base(sb, x, SxR.XrAx, ir::i_ak(ip), ir::i_av(ip)) { return false }
  sx_strax(sb, ip)
}
## `copy dst, src, n` = `rep movsb`; `zero dst, n` = `rep stosb` of %al = 0.
sx_mem := fn(in out sb : rt::StrBuf, x : SxX, ip : ptr(mut ir::IrInst), copy : bool) -> bool {
  if not sx_base(sb, x, SxR.XrDi, ir::i_ak(ip), ir::i_av(ip)) { return false }
  if copy { if not sx_base(sb, x, SxR.XrSi, ir::i_bk(ip), ir::i_bv(ip)) { return false } }
  sx_put(sb, "  movq $"); sx_u(sb, ir::i_n(ip)); sx_put(sb, ", %rcx\n")
  if copy { sx_put(sb, "  rep movsb\n") } else { sx_put(sb, "  xorl %eax, %eax\n  rep stosb\n") }
  true
}
## `load T [a + off]`: the width from `T`, the extension from its spelled signedness.
sx_load := fn(in out sb : rt::StrBuf, x : SxX, ip : ptr(mut ir::IrInst)) -> bool {
  off := ir::i_off(ip)
  if not sx_imm32(off) { return false }
  if not sx_base(sb, x, SxR.XrAx, ir::i_ak(ip), ir::i_av(ip)) { return false }
  ty : ir::Kty = ir::i_ty(ip)
  sg : ir::Sgn = ir::i_sg(ip)
  mut mn : str = ""
  mut dst : str = "%rax"
  match ty {
    KI8 => { match sg { SgS => { mn = "  movsbq " }; SgU => { mn = "  movzbq " }; SgNone => { return false } } }
    KI16 => { match sg { SgS => { mn = "  movswq " }; SgU => { mn = "  movzwq " }; SgNone => { return false } } }
    KI32 => { match sg { SgS => { mn = "  movslq " }; SgU => { mn = "  movl "; dst = "%eax" }; SgNone => { return false } } }
    KI64 | KPtr | KF64 => { mn = "  movq " }
    KBool => { mn = "  movzbq " }
    ## A single's four bytes, the slot's upper half zero, as every op leaves it.
    KF32 => { mn = "  movl "; dst = "%eax" }
    KNone => { return false }
  }
  sx_put(sb, mn)
  sx_int(sb, off)
  sx_put(sb, "(%rax), ")
  sx_put(sb, dst)
  sx_put(sb, "\n")
  sx_strax(sb, ip)
}
## A direct call: the arguments in the six argument registers, `call` the callee's legacy label, the
## result from %rax, re-canonicalized from the destination's type. A callee whose label the legacy
## emitter spells with a suffix is refused (`x86_call_label`).
## `%d = bswap T %a` (slice 3e, `@endian(big)`): the low `T`-width bytes reversed (`bswapq`, `bswapl`,
## `rolw $8`; one byte is itself), then canonical at `T`.
sx_bswap := fn(in out sb : rt::StrBuf, ip : ptr(mut ir::IrInst)) -> bool {
  if not sx_lda(sb, SxR.XrAx, ip) { return false }
  ty : ir::Kty = ir::i_ty(ip)
  nb := ir::kty_bytes(ty)
  if nb != 1 and nb != 2 and nb != 4 and nb != 8 { return false }
  if nb == 8 { sx_put(sb, "  bswapq %rax\n") }
  if nb == 4 { sx_put(sb, "  bswapl %eax\n") }
  if nb == 2 { sx_put(sb, "  rolw $8, %ax\n") }
  if not sx_canon(sb, SxR.XrAx, ty, ir::i_sg(ip)) { return false }
  sx_strax(sb, ip)
}
## Word `k` of an aggregate result's register set: x86_64's legacy order (`emit_retreg`), which returns
## a struct of one to seven words in %rax, %rdx, %rcx, %r8, %r9, %r10, %r11 (`fn_returns_struct`).
sx_retreg := fn(k : usize) -> str {
  if k == 0 { return "%rax" }
  if k == 1 { return "%rdx" }
  if k == 2 { return "%rcx" }
  if k == 3 { return "%r8" }
  if k == 4 { return "%r9" }
  if k == 5 { return "%r10" }
  "%r11"
}
## The most words an aggregate result crosses in registers, legacy x86_64's register set `sx_retreg`: seven
## for a struct (IR-41, #1786: legacy `fn_returns_struct`; a struct of eight words or more is legacy's
## sret, `sx_sret_res` / `sx_sret_ret`), seven for an enum (#1992: legacy `fn_returns_enum` returns the tag
## in %rax and payload word `i` in `emit_retreg(i + 1)`, the words of the IR's enum layout in order; one of
## eight words or more is legacy's enum sret, the struct one's convention),
## and two for a view, its `{ptr, len}` pair. `rs`/`rn` is the result's type span.
sx_agg_max_words := fn(x : SxX, rs : usize, rn : usize) -> usize {
  ## An instance's result is spelled with its type arguments (`Option(S)`): the declaration is its head's.
  bn := lower_layout::base_type_name(x.src, rs, rn)
  if rn != 0 and struct_decl_of(x.decls, x.src, bn.s, bn.n) >= 0 { return 7 }
  if rn != 0 and enum_decl_of(x.decls, x.src, bn.s, bn.n) >= 0 { return 7 }
  ## A tuple's or a fixed array's words: legacy returns up to seven components of a tuple in the same
  ## registers (`fn_returns_tuple`) and a byte array of up to 16 bytes in the first two.
  if ir::run_ret_words(x.decls, x.src, rs, rn) != 0 { return 7 }
  2
}
## The register that holds the address of an aggregate result's `w` words while they move: %rcx for
## one or two (what this selector has always emitted), %rsi past that, where %rcx carries word 2.
sx_agg_base := fn(w : usize) -> SxR { if w <= 2 { return SxR.XrCx }; SxR.XrSi }
## Slice 3d: a call's aggregate result — %rax, %rdx, … (`sx_retreg`) — into its frame object.
sx_agg_res := fn(in out sb : rt::StrBuf, x : SxX, ip : ptr(mut ir::IrInst), cd : Decl) -> bool {
  nb := ir::frame_bytes(x.f, usize(ir::i_dv(ip)))
  if nb == 0 or nb % 8 != 0 or nb / 8 > sx_agg_max_words(x, cd.ret_ts, cd.ret_tl) { return false }
  sx_agg_store(sb, x, ip, nb)
}
## The `nb` bytes of a register result, word by word into the frame object the call defines.
sx_agg_store := fn(in out sb : rt::StrBuf, x : SxX, ip : ptr(mut ir::IrInst), nb : usize) -> bool {
  br : SxR = sx_agg_base(nb / 8)
  if not sx_base(sb, x, br, ir::i_dk(ip), ir::i_dv(ip)) { return false }
  mut k : usize = 0
  while k * 8 < nb {
    sx_put(sb, "  movq ")
    sx_put(sb, sx_retreg(k))
    sx_put(sb, ", ")
    if k != 0 { sx_int(sb, i64(k * 8)) }
    sx_put(sb, "(")
    sx_put(sb, sx_rq(br))
    sx_put(sb, ")\n")
    k = k + 1
  }
  true
}
## Slice 3d: `ret %p` of an aggregate result — its words, read through the address, into %rax, %rdx, …
## (`sx_retreg`). `d` is the function being selected.
sx_agg_ret := fn(in out sb : rt::StrBuf, x : SxX, ip : ptr(mut ir::IrInst), d : Decl) -> bool {
  w := ir::fn_ret_words(x.f)
  if w == 0 or w > sx_agg_max_words(x, d.ret_ts, d.ret_tl) { return false }
  br : SxR = sx_agg_base(w)
  if not sx_base(sb, x, br, ir::i_ak(ip), ir::i_av(ip)) { return false }
  mut k : usize = 0
  while k < w {
    sx_put(sb, "  movq ")
    if k != 0 { sx_int(sb, i64(k * 8)) }
    sx_put(sb, "(")
    sx_put(sb, sx_rq(br))
    sx_put(sb, "), ")
    sx_put(sb, sx_retreg(k))
    sx_put(sb, "\n")
    k = k + 1
  }
  true
}
## #1813: legacy x86_64's sret convention, for a struct or enum result of eight words or more
## (`sx_sret_words`, the one place that decides it on both sides of a call). The caller passes the
## address of word 0 of the receiving object in %rdi and the arguments from %rsi on, five in registers
## and the rest on the stack (`emit_call_args`: `sc_shift`, `reg_cap`; `sx_reg_cap`); the callee saves
## %rdi, writes word `k` at `8k` through it (`emit_struct_to_sret`, `emit_enum_to_sret`) and returns the pointer in %rax,
## which no caller reads.
sx_sret := fn(x : SxX, d : Decl, a : rt::Arena) -> bool {
  match sx_sret_words(x.decls, x.src, d, a) { Some(w) => { true }; None => { false } }
}
## The words of `d`'s result as legacy counts them, when legacy returns it through the hidden pointer:
## a struct's (`fn_returns_sret`), or an enum's tag and widest payload (`fn_returns_enum_sret`). Both
## sides of a call hold the IR's own count to this one, so neither writes past the other's object.
##
## An `@abi(c)` definition returns every struct over sixteen bytes so (System V class MEMORY, FN-9), the
## same pointer in %rdi and back in %rax; its narrower structs cross in registers (`sx_agg_ret`).
sx_sret_words := fn(decls : ptr(rt::Vec), src : ptr(u8), d : Decl, a : rt::Arena) -> Option(usize) {
  if sx_is_c(src, d) {
    if struct_decl_of(decls, src, d.ret_ts, d.ret_tl) < 0 { return Option(usize).None }
    w := struct_words(decls, src, d.ret_ts, d.ret_tl, a)
    if w > 2 { return Option(usize).Some(w) }
    return Option(usize).None
  }
  if fn_returns_sret(d, decls, src, a) { return Option(usize).Some(struct_words(decls, src, d.ret_ts, d.ret_tl, a)) }
  if fn_returns_enum_sret(d, decls, src, a) { return Option(usize).Some(1 + enum_type_payload_words(decls, src, d.ret_ts, d.ret_tl, a)) }
  ## A tuple of eight components or more takes legacy's pointer too (`fn_returns_tuple_sret`). An array that
  ## wide follows it: legacy refuses to CALL such a function, and one it emits itself is never called from
  ## here (`sx_ar_held`), so no other convention exists.
  rw := ir::run_ret_words(decls, src, d.ret_ts, d.ret_tl)
  if rw >= 8 { return Option(usize).Some(rw) }
  Option(usize).None
}
## #1992: the words an INSTANCE returns through the hidden pointer; `gd` is its generic declaration and
## `d` the same with the instance's result (`ir::inst_result_decl`). `emit_fn` and the legacy call site
## (`gen_ret_sret_span`) take the pointer for `-> T` of the FIRST type parameter at a struct of eight words
## or more. An enum at `-> T` crosses no such pointer there (#1324), so it has none here, and neither does a
## wide result of a later type parameter. The builder builds no instance with another aggregate result yet.
sx_inst_sret := fn(decls : ptr(rt::Vec), src : ptr(u8), gd : Decl, d : Decl, a : rt::Arena) -> Option(usize) {
  if not fn_returns_sret(d, decls, src, a) { return Option(usize).None }
  mut pp := gd.params_head
  loop {
    match pp {
      Some(pq) => {
        pm := deref(ast::param_p(pq))
        if str_at((src + pm.ts), pm.tl) == "type" {
          if lower_ctx::streq(src, gd.ret_ts, gd.ret_tl, pm.ns, pm.nl) { return sx_sret_words(decls, src, d, a) }
          return Option(usize).None
        }
        pp = pm.next
      }
      None => { break }
    }
  }
  Option(usize).None
}
## The argument register of argument `j` of a call, one register later when the hidden result pointer
## takes %rdi (`h`).
sx_argreg_h := fn(j : usize, h : bool) -> Option(SxR) {
  if h { return sx_argreg(j + 1) }
  sx_argreg(j)
}
## #1813: the receiving side of an sret call — the address of the frame object that receives the result,
## into %rdi, after the arguments are in their registers. The object holds exactly the words the callee
## writes (`sx_sret_words`), or the call is declined.
sx_sret_res := fn(in out sb : rt::StrBuf, x : SxX, ip : ptr(mut ir::IrInst), cd : Decl, a : rt::Arena) -> bool {
  if not ir::opndk_is_frame(ir::i_dk(ip)) { return false }
  nb := ir::frame_bytes(x.f, usize(ir::i_dv(ip)))
  match sx_sret_words(x.decls, x.src, cd, a) { Some(w) => { if nb != 8 * w { return false } }; None => { return false } }
  sx_base(sb, x, SxR.XrDi, ir::i_dk(ip), ir::i_dv(ip))
}
## #1813: `ret %p` of a function legacy returns through the hidden pointer — its `w` words, read through
## `%p`, written at `8k` through the pointer saved at entry, which then goes back in %rax.
sx_sret_ret := fn(in out sb : rt::StrBuf, x : SxX, ip : ptr(mut ir::IrInst), so : i64) -> bool {
  w := ir::fn_ret_words(x.f)
  if w == 0 { return false }
  if not sx_base(sb, x, SxR.XrSi, ir::i_ak(ip), ir::i_av(ip)) { return false }
  sx_put(sb, "  movq "); sx_int(sb, so); sx_put(sb, "(%rbp), %rdi\n")
  mut k : usize = 0
  while k < w {
    sx_put(sb, "  movq ")
    if k != 0 { sx_int(sb, i64(k * 8)) }
    sx_put(sb, "(%rsi), %rcx\n  movq %rcx, ")
    if k != 0 { sx_int(sb, i64(k * 8)) }
    sx_put(sb, "(%rdi)\n")
    k = k + 1
  }
  sx_put(sb, "  movq %rdi, %rax\n")
  true
}
## #2125 slice 2: the words a call pushes below its register arguments — those of `n` arguments past
## the `cap` register ones (`sx_reg_cap`), and one pad word when their count is odd — FN-10, ABI
## appendix §2 and §4.1 (SysV, `stack_align` 16). The frame keeps %rsp on a 16-byte boundary in the
## body (`ftop` is rounded to 16), so an even word count leaves it there at the `call`. Legacy
## `emit_call_args` pushes the same words (`nstack_args_shift`, `align_pad_shift`), so the callee reads
## them where `sx_stack_param_off` and the legacy parameter spill do.
sx_stack_words := fn(n : usize, cap : usize) -> usize {
  if n <= cap { return 0 }
  ns := n - cap
  ns + ns % 2
}
## #2125 slice 2: push arguments `n-1` down to the first past the `cap` register ones of the call at
## `ip`, that one last (at the lowest address, `16(%rbp)` in the callee), after the pad word when their
## count is odd.
sx_push_stack_args := fn(in out sb : rt::StrBuf, x : SxX, ip : ptr(mut ir::IrInst), n : usize, cap : usize) {
  if (n - cap) % 2 != 0 { sx_put(sb, "  subq $8, %rsp\n") }
  mut j := n
  while j > cap {
    j = j - 1
    av := sx_slot(ir::pool_get(x.f, ir::i_pool(ip) + j))
    if ir::kty_eq(ir::vreg_ty(x.f, usize(av)), ir::Kty.KF32) {
      sx_iout(sb, x, av, SxR.XrAx)
      sx_put(sb, "  pushq %rax\n")
    } else {
      sx_put(sb, "  pushq "); sx_int(sb, sx_off(av)); sx_put(sb, "(%rbp)\n")
    }
  }
}
## `fn_addr @f`: the address of the label `f`'s one body has, a plain function's or a lifted lambda's (no name:
## its label is made of the place it is written at), as the legacy emitter takes it.
sx_fn_addr := fn(in out sb : rt::StrBuf, x : SxX, ip : ptr(mut ir::IrInst)) -> bool {
  gdo : Option(ptr(Decl)) = sx_sym_decl(x, ip)
  match gdo {
    Some(gq) => {
      d : Decl = deref(gq)
      if not d.is_fn or d.is_generic { return false }
      if d.name_len != 0 and not x86_plain_label(x.decls, x.src, d) { return false }
      sx_put(sb, "  leaq ")
      emit_mangled_def(sb, x.src, d.mod_start, d.mod_len, d.name_start, d.name_len)
      sx_put(sb, "(%rip), %rax\n")
      sx_strax(sb, ip)
    }
    None => { false }
  }
}
## `call_ind`: a direct call's convention through a code address, loaded last: `%rax` carries no argument.
## A result of more than seven words, which takes the hidden pointer, is not built (`ib_fn_call`).
sx_call_ind := fn(in out sb : rt::StrBuf, x : SxX, ip : ptr(mut ir::IrInst)) -> bool {
  n := ir::i_n(ip)
  cap := sx_reg_cap(false)
  mut nb : usize = 0
  if ir::opndk_is_frame(ir::i_dk(ip)) {
    nb = ir::frame_bytes(x.f, usize(ir::i_dv(ip)))
    if nb == 0 or nb % 8 != 0 or nb > 56 { return false }
  }
  if n > cap { sx_push_stack_args(sb, x, ip, n, cap) }
  mut j : usize = 0
  while j < n and j < cap {
    av := sx_slot(ir::pool_get(x.f, ir::i_pool(ip) + j))
    ro : Option(SxR) = sx_argreg_h(j, false)
    match ro { Some(r) => { sx_ldv(sb, r, av) }; None => { return false } }
    j = j + 1
  }
  if not sx_lda(sb, SxR.XrAx, ip) { return false }
  sx_put(sb, "  call *%rax\n")
  sw := sx_stack_words(n, cap)
  if sw != 0 { sx_put(sb, "  addq $"); sx_u(sb, sw * 8); sx_put(sb, ", %rsp\n") }
  if nb != 0 { return sx_agg_store(sb, x, ip, nb) }
  dv : Option(SxSlot) = sx_dst(ip)
  match dv { Some(d) => { sx_stv(sb, SxR.XrAx, d); return sx_canon_slot(sb, x, d) }; None => {} }
  true
}
## ── a float across a call (docs/ir.md §3.7) ──
## The legacy convention, which both ends keep while `emit_fn` exists (#1992). A by-value parameter
## declared as `f64` or `f32` travels in %xmm0.., counted apart from the integer registers and not moved
## by a hidden result pointer; a result declared so comes back in %xmm0 (`param_is_float_sse`,
## `fn_returns_float`: the DECLARED spelling). A float under any other spelling (a brand, an alias, a type
## parameter bound to a float) takes the integer register of its position. Whether an argument is passed
## on the stack depends on its position alone (`sx_reg_cap`). The legacy emitter carries an `f32` as the
## `f64` of the same value, so an `f32` is widened as it leaves and narrowed as it arrives. Both steps are
## exact; a signalling NaN is quieted.

## Whether value parameter `i` of `cd`, its erased type parameters not counted, travels in an SSE register.
sx_param_sse := fn(x : SxX, cd : Decl, i : usize) -> bool {
  mut pp := cd.params_head
  mut k : usize = 0
  loop {
    match pp {
      Some(pq) => {
        pm := deref(param_p(pq))
        is_ty := str_at((x.src + pm.ts), pm.tl) == "type"
        if not is_ty {
          if k == i { return param_is_float_sse(pm, x.src) }
          k = k + 1
        }
        pp = pm.next
      }
      None => { break }
    }
  }
  false
}
## How many of `cd`'s value parameters before `i` travel in SSE registers.
sx_sse_before := fn(x : SxX, cd : Decl, i : usize) -> usize {
  mut n : usize = 0
  mut k : usize = 0
  while k < i {
    if sx_param_sse(x, cd, k) { n = n + 1 }
    k = k + 1
  }
  n
}
## Load vreg `v` into `reg` (an SSE register) in the form that crosses a call: an `f32` widened.
sx_fout := fn(in out sb : rt::StrBuf, x : SxX, v : SxSlot, reg : SxF) {
  f32 := ir::kty_eq(ir::vreg_ty(x.f, usize(v)), ir::Kty.KF32)
  if f32 { sx_put(sb, "  cvtss2sd ") } else { sx_put(sb, "  movsd ") }
  sx_int(sb, sx_off(v))
  sx_put(sb, "(%rbp), ")
  match reg { FxArg(i) => { emit_xmmreg(sb, i) }; FxTmp => { sx_put(sb, "%xmm15") } }
  sx_put(sb, "\n")
}
## Load vreg `v` into the integer register `r` in the form that crosses a call. %xmm15 carries no argument.
sx_iout := fn(in out sb : rt::StrBuf, x : SxX, v : SxSlot, r : SxR) {
  if ir::kty_eq(ir::vreg_ty(x.f, usize(v)), ir::Kty.KF32) {
    sx_fout(sb, x, v, SxF.FxTmp)
    sx_put(sb, "  movq %xmm15, ")
    sx_put(sb, sx_rq(r))
    sx_put(sb, "\n")
    return
  }
  sx_ldv(sb, r, v)
}
## The value in slot `v` arrived from a call's other end: narrow an `f32`, canonicalize a narrow integer.
sx_arrived := fn(in out sb : rt::StrBuf, x : SxX, v : SxSlot) -> bool {
  if ir::kty_eq(ir::vreg_ty(x.f, usize(v)), ir::Kty.KF32) {
    sx_put(sb, "  cvtsd2ss ")
    sx_int(sb, sx_off(v))
    sx_put(sb, "(%rbp), %xmm15\n  movd %xmm15, %eax\n")
    sx_stv(sb, SxR.XrAx, v)
    return true
  }
  sx_canon_slot(sb, x, v)
}
## Put register argument `j` of a call of `cd`, vreg `v`, where the callee reads it.
sx_arg := fn(in out sb : rt::StrBuf, x : SxX, cd : Decl, j : usize, srt : bool, v : SxSlot) -> bool {
  nf := sx_sse_before(x, cd, j)
  if sx_param_sse(x, cd, j) {
    sx_fout(sb, x, v, SxF.FxArg(nf))
    return true
  }
  ro : Option(SxR) = sx_argreg_h(j - nf, srt)
  match ro { Some(r) => { sx_iout(sb, x, v, r); true }; None => { false } }
}
## Store parameter `i` of `d` from where the caller put it into its slot, as it arrived (`sx_arrived`).
sx_param_spill := fn(in out sb : rt::StrBuf, x : SxX, d : Decl, i : usize, srt : bool) -> bool {
  if i >= sx_reg_cap(srt) {
    ## #2125 slices 1 and 3: a parameter past the register ones arrived on the stack, which starts
    ## one parameter earlier under the hidden result pointer (`sx_stack_param_off`).
    sx_put(sb, "  movq "); sx_int(sb, sx_stack_param_off(i, srt)); sx_put(sb, "(%rbp), %rax\n")
    sx_stv(sb, SxR.XrAx, sx_slot(i))
    return true
  }
  nf := sx_sse_before(x, d, i)
  if sx_param_sse(x, d, i) {
    sx_put(sb, "  movq ")
    emit_xmmreg(sb, nf)
    sx_put(sb, ", ")
    sx_int(sb, sx_off(sx_slot(i)))
    sx_put(sb, "(%rbp)\n")
    return true
  }
  ro : Option(SxR) = sx_argreg_h(i - nf, srt)
  match ro { Some(r) => { sx_stv(sb, r, sx_slot(i)); true }; None => { false } }
}
sx_call := fn(in out sb : rt::StrBuf, x : SxX, ip : ptr(mut ir::IrInst), a : rt::Arena) -> bool {
  n := ir::i_n(ip)
  cio : Option(u64) = sx_sym_di(x, ip)
  match cio {
    Some(ci) => {
      mut cd : Decl = deref(lower_ctx::decl_get(x.decls, usize(ci)))
      ## IR-40 (#1786): a generic instance is called at the label `emit_program` defines it under
      ## (`emit_generic_label`, the one mangling its definition and every legacy call site use), and
      ## only when that definition is certain (`x86_inst_label_ok`); a plain callee at its bare label.
      ito : Option(ir::IrTArgs) = ir::sym_targs(x.p, ir::SymId(usize(ir::i_av(ip))))
      mut inst := false
      mut t := ir::IrTArgs(ts = 0, tl = 0, ts2 = 0, tl2 = 0, ts3 = 0, tl3 = 0)
      match ito {
        Some(w) => {
          if not x86_inst_label_ok(x.decls, x.src, usize(ci), w.ts, w.tl, w.ts2, w.tl2, w.ts3, w.tl3, false) { return false }
          inst = true
          t = w
          ## #1994 slice 3: a `-> T` result at a struct or enum argument is received at that
          ## argument's word count (`sx_agg_res`).
          mut ca := a
          cd = ir::inst_result_decl(x.decls, x.src, usize(ci), w, ca)
        }
        None => {
          if sx_is_c(x.src, cd) { return sx_c_call(sb, x, ip, i64(ci), cd, a) }
          if not x86_call_label(x.decls, x.src, cd) { return false }
        }
      }
      ## #1622: a callee with a narrow-element view in its signature is called only at its IR-built
      ## copy, and only when the plan emits one (`x86_isel_plan`); its legacy label is never named here.
      ## An instance has its own table (`SX_NVI`, #2537).
      mut nvi := false
      if inst { match sx_nvi_of(x.src, cd, t) { SnNone => {}; SnCopy => { nvi = true }; SnHeld => { return false } } }
      if inst and ir::f32cell::inst_f32_cell(x.decls, x.src, cd, t) { return false }
      nvw := not inst and sx_own_copy(x.decls, x.src, cd)
      if nvw and not sx_nv_in(usize(ci)) { return false }
      if not inst and sx_ar_held(usize(ci)) { return false }
      ## #1813: an instance has its own rule (`sx_inst_sret`): a wide enum at `-> T` keeps the register
      ## ceiling below (#1324).
      mut srt := false
      if inst {
        gd : Decl = deref(lower_ctx::decl_get(x.decls, usize(ci)))
        match sx_inst_sret(x.decls, x.src, gd, cd, a) { Some(w) => { srt = true }; None => {} }
      } else { srt = sx_sret(x, cd, a) }
      ## #2125 slices 2 and 3: past the register ones (six, five under the hidden result pointer,
      ## `sx_reg_cap`), arguments are pushed (`sx_push_stack_args`).
      cap := sx_reg_cap(srt)
      if n > cap { sx_push_stack_args(sb, x, ip, n, cap) }
      mut j : usize = 0
      while j < n and j < cap {
        av := sx_slot(ir::pool_get(x.f, ir::i_pool(ip) + j))
        if not sx_arg(sb, x, cd, j, srt, av) { return false }
        j = j + 1
      }
      if srt { if not sx_sret_res(sb, x, ip, cd, a) { return false } }
      sx_put(sb, "  call ")
      if inst { emit_generic_label(sb, x.src, cd.mod_start, cd.mod_len, cd.name_start, cd.name_len, t.ts, t.tl, t.ts2, t.tl2, t.ts3, t.tl3); if nvi { sx_put(sb, ".irv") } }
      else if nvw { sx_nv_label(sb, x.src, cd) } else { emit_mangled_def(sb, x.src, cd.mod_start, cd.mod_len, cd.name_start, cd.name_len) }
      sx_put(sb, "\n")
      ## #2125 slice 2: the caller takes back the words it pushed (SysV); `addq` leaves the result
      ## registers alone.
      sw := sx_stack_words(n, cap)
      if sw != 0 { sx_put(sb, "  addq $"); sx_u(sb, sw * 8); sx_put(sb, ", %rsp\n") }
      ## #1813: the callee wrote an sret result into the frame object already.
      if srt { return true }
      ## Slice 3d: an aggregate result arrives in %rax, %rdx, … — x86_64's legacy convention for a
      ## struct of up to seven words (IR-41) — and is stored into its frame object.
      if ir::opndk_is_frame(ir::i_dk(ip)) { return sx_agg_res(sb, x, ip, cd) }
      dv : Option(SxSlot) = sx_dst(ip)
      match dv {
        Some(d) => {
          if fn_returns_float(cd, x.src) { sx_put(sb, "  movq %xmm0, %rax\n") }
          sx_stv(sb, SxR.XrAx, d)
          return sx_arrived(sb, x, d)
        }
        None => {}
      }
      true
    }
    None => { false }
  }
}
## ── an `@abi(c)` definition and its call (System V AMD64, FN-9; #1992) ──
##
## The parameters arrive where a C caller puts them, not where the internal convention does: a struct of
## up to sixteen bytes by value in the next registers, one to a word, a wider one by value in
## the caller's stack area, and a scalar the registers no longer hold there too. `abi_c_arg_disp` is the
## one place that decides it, for `emit_fn` and here. The body reads a struct parameter through its
## address, so a struct from registers is stored below the frame first, and one from the stack is read
## where it lies: that copy belongs to the callee.
sx_is_c := fn(src : ptr(u8), d : Decl) -> bool {
  d.name_len != 0 and not d.is_generic and callee_is_abi_c(src, d.name_start, d.name_len)
}
## The declaration index of the function being selected, which the `abi_c_*` queries take.
sx_c_idx := fn(x : SxX, d : Decl) -> Option(i64) {
  cnt := rt::vec_len(deref(x.decls))
  mut i : usize = 0
  while i < cnt {
    if deref(lower_ctx::decl_get(x.decls, i)).name_start == d.name_start { return Option(i64).Some(i64(i)) }
    i = i + 1
  }
  Option(i64).None
}
## Whether this selector places a struct at the type span `s`/`n` in an `@abi(c)` signature: its eightbytes
## are integers. One holding a float stays with `emit_fn`, as the builder has no float yet, and so does the
## two-`u8` struct, whose two bytes share one eightbyte, and one that holds an `f32` anywhere (`f32cell`). The words of a struct over sixteen bytes lie in
## memory whatever they hold.
sx_c_struct := fn(x : SxX, s : usize, n : usize, a : rt::Arena) -> bool {
  if struct_decl_of(x.decls, x.src, s, n) < 0 or lower_layout::std_struct_is_u8_pair(x.decls, x.src, s, n) { return false }
  w := struct_words(x.decls, x.src, s, n, a)
  if w > 2 { return true }
  mut e : usize = 0
  while e < w {
    if abi_c_eightbyte_is_sse(x.decls, x.src, a, s, n, e) { return false }
    e = e + 1
  }
  true
}
## Whether this selector places every parameter and the result of `d`: scalars that are not floats, and the
## structs `sx_c_struct` admits; `agg` says that the result is an aggregate. A `str`, an enum and a `...`
## rest stay with `emit_fn`.
sx_c_takes := fn(x : SxX, d : Decl, ci : i64, np : usize, agg : bool, a : rt::Arena) -> bool {
  if d.arity != np or lower_attrs::decl_is_variadic(d, x.src, a) or ir::sig_has_fixed_array(d) { return false }
  if abi_c_has_alien_place(x.decls, x.src, d, a) { return false }
  ## The C convention is placed here for integers only, and an `f32` in memory has the legacy layout there.
  if fn_returns_float(d, x.src) or ir::f32cell::sig_f32_cell(x.decls, x.src, d) { return false }
  mut j : usize = 0
  while j < np {
    ts := abi_c_param_tyspan(x.decls, x.src, ci, j)
    if abi_c_param_is_agg(x.decls, x.src, ci, j) {
      if not sx_c_struct(x, ts.s, ts.n, a) { return false }
    } else if callee_param_is_float(x.decls, x.src, a, ci, j) { return false }
    j = j + 1
  }
  if agg { return sx_c_struct(x, d.ret_ts, d.ret_tl, a) }
  true
}
## The words of the structs that arrive in registers: the space `sx_c_params` stores them in.
sx_c_pool := fn(x : SxX, ci : i64, np : usize, a : rt::Arena, h : usize) -> usize {
  mut w : usize = 0
  mut j : usize = 0
  while j < np {
    if abi_c_param_is_agg(x.decls, x.src, ci, j) and not abi_c_arg_disp(x.decls, x.src, a, ci, j, h).on_stack {
      w = w + abi_c_param_words(x.decls, x.src, a, ci, j)
    }
    j = j + 1
  }
  w
}
## Every parameter into its slot (`sx_fn_body` canonicalizes a narrow one after this, which a C caller
## leaves with undefined high bits). `h` is 1 under a hidden result pointer, `lo` the offset of the first
## free word below the frame's own.
sx_c_params := fn(in out sb : rt::StrBuf, x : SxX, ci : i64, np : usize, a : rt::Arena, h : usize, lo : i64) {
  mut at := lo
  mut j : usize = 0
  while j < np {
    p := abi_c_arg_disp(x.decls, x.src, a, ci, j, h)
    stk := 16 + 8 * i64(p.swoff)
    if abi_c_param_is_agg(x.decls, x.src, ci, j) {
      mut from := stk
      if not p.on_stack {
        w := abi_c_param_words(x.decls, x.src, a, ci, j)
        mut e : usize = 0
        while e < w {
          sx_put(sb, "  movq "); emit_argreg(sb, p.ibase + e); sx_put(sb, ", "); sx_int(sb, at + 8 * i64(e)); sx_put(sb, "(%rbp)\n")
          e = e + 1
        }
        from = at
        at = at + 8 * i64(w)
      }
      sx_put(sb, "  leaq "); sx_int(sb, from); sx_put(sb, "(%rbp), %rax\n")
      sx_stv(sb, SxR.XrAx, sx_slot(j))
    } else if p.on_stack {
      sx_put(sb, "  movq "); sx_int(sb, stk); sx_put(sb, "(%rbp), %rax\n")
      sx_stv(sb, SxR.XrAx, sx_slot(j))
    } else {
      sx_put(sb, "  movq "); emit_argreg(sb, p.ibase); sx_put(sb, ", "); sx_int(sb, sx_off(sx_slot(j))); sx_put(sb, "(%rbp)\n")
    }
    j = j + 1
  }
}
## A call of an `@abi(c)` function with a body: every argument from its slot to the place
## `abi_c_arg_disp` gives it. A struct argument's slot holds its address, and its words are copied, so the
## callee's copy is its own. The words of the stack area are reserved at once, an even count of them, so
## %rsp keeps its 16-byte boundary at the `call` (`sx_stack_words`). A struct result of one or two words
## comes back in %rax:%rdx, a wider one through the hidden pointer; the high bits of a narrow scalar one
## are undefined.
##
## A narrow-element view needs no check here (`ir::sig_has_narrow_view`): the callee is always `emit_fn`'s, which
## reads a parameter `Slice(u16)` at the element's own stride (`xs[i]`, `for x in xs`), the stride of an array this
## caller built. It is the legacy caller that lays the array out one word per element.
sx_c_call := fn(in out sb : rt::StrBuf, x : SxX, ip : ptr(mut ir::IrInst), ci : i64, d : Decl, a : rt::Arena) -> bool {
  n := ir::i_n(ip)
  agg := ir::opndk_is_frame(ir::i_dk(ip))
  if not x86_def_label(x.src, d) or not sx_c_takes(x, d, ci, n, agg, a) { return false }
  ## A struct result nobody receives has no address to pass.
  if not agg and d.ret_tl != 0 and struct_decl_of(x.decls, x.src, d.ret_ts, d.ret_tl) >= 0 { return false }
  rw := if agg { struct_words(x.decls, x.src, d.ret_ts, d.ret_tl, a) } else { 0 }
  if agg and ir::frame_bytes(x.f, usize(ir::i_dv(ip))) != 8 * rw { return false }
  h : usize = if rw > 2 { 1 } else { 0 }
  mut area : usize = 0
  mut j : usize = 0
  while j < n {
    p := abi_c_arg_disp(x.decls, x.src, a, ci, j, h)
    if p.on_stack { area = p.swoff + abi_c_param_words(x.decls, x.src, a, ci, j) }
    j = j + 1
  }
  area = area + area % 2
  if area != 0 { sx_put(sb, "  subq $"); sx_u(sb, area * 8); sx_put(sb, ", %rsp\n") }
  j = 0
  while j < n {
    p := abi_c_arg_disp(x.decls, x.src, a, ci, j, h)
    st := abi_c_param_is_agg(x.decls, x.src, ci, j)
    w := if st { abi_c_param_words(x.decls, x.src, a, ci, j) } else { 1 }
    sx_ldv(sb, SxR.XrAx, sx_slot(ir::pool_get(x.f, ir::i_pool(ip) + j)))
    mut e : usize = 0
    while e < w {
      sx_put(sb, "  movq ")
      if st { sx_u(sb, e * 8); sx_put(sb, "(%rax), ") } else { sx_put(sb, "%rax, ") }
      if not p.on_stack { emit_argreg(sb, p.ibase + e) } else {
        if st { sx_put(sb, "%r10\n  movq %r10, ") }
        sx_u(sb, (p.swoff + e) * 8)
        sx_put(sb, "(%rsp)")
      }
      sx_put(sb, "\n")
      e = e + 1
    }
    j = j + 1
  }
  if h != 0 and not sx_base(sb, x, SxR.XrDi, ir::i_dk(ip), ir::i_dv(ip)) { return false }
  sx_put(sb, "  call ")
  emit_mangled_def(sb, x.src, d.mod_start, d.mod_len, d.name_start, d.name_len)
  sx_put(sb, "\n")
  if area != 0 { sx_put(sb, "  addq $"); sx_u(sb, area * 8); sx_put(sb, ", %rsp\n") }
  if h != 0 { return true }
  if agg { return sx_agg_res(sb, x, ip, d) }
  dv : Option(SxSlot) = sx_dst(ip)
  match dv {
    Some(v) => {
      sx_stv(sb, SxR.XrAx, v)
      sx_canon_slot(sb, x, v)
    }
    None => { true }
  }
}

## The label a selected function is defined under. `SlPlain`: the legacy mangled label of a plain
## function. `SlNarrow`: the IR-built copy of a function whose signature holds a narrow-element view,
## under `sx_nv_label` (no export alias: a foreign caller reaches the legacy one). `SlInst`: the generic
## instance at the written type arguments passed beside it (`ir::IrTArgs`), under `emit_generic_label`
## (#1994). `SlInstNarrow`: the IR-built copy of an instance whose signature holds a narrow-element view,
## under that label and `.irv` (#2537).
SxLbl := enum { SlPlain, SlNarrow, SlInst, SlInstNarrow }

## No type arguments: the `IrTArgs` a plain function or a narrow-view copy is selected with.
sx_no_targs := fn() -> ir::IrTArgs { ir::IrTArgs(ts = 0, tl = 0, ts2 = 0, tl2 = 0, ts3 = 0, tl3 = 0) }

## Whether `d` may be defined under label `lk`. An instance's label was admitted by
## `x86_inst_label_ok` before it was built (`x86_isel_try_inst`); an export alias stays legacy.
sx_label_ok := fn(x : SxX, d : Decl, lk : SxLbl) -> bool {
  match lk {
    SlInst | SlInstNarrow => { export_name(x.src, d.name_start, d.name_len).n == 0 }
    ## #1992: a member of an overload set too, under its suffixed label (`emit_overload_def_suffix`).
    SlPlain => { x86_def_label(x.src, d) }
    SlNarrow => { x86_plain_label(x.decls, x.src, d) }
  }
}

## `%r = syscall %nr(args…)` (ABI §5): the Linux x86_64 system-call convention — the number in %rax,
## up to six arguments in %rdi, %rsi, %rdx, %r10, %r8, %r9, `syscall`, the result in %rax. Argument
## position 3 uses %r10 (not %rcx — the `syscall` instruction clobbers %rcx and %r11).
sx_syscall := fn(in out sb : rt::StrBuf, x : SxX, ip : ptr(mut ir::IrInst)) -> bool {
  n := ir::i_n(ip)
  if n > 6 { return false }
  if not sx_lda(sb, SxR.XrAx, ip) { return false }
  mut j : usize = 0
  while j < n {
    av := sx_slot(ir::pool_get(x.f, ir::i_pool(ip) + j))
    if j == 0 { sx_ldv(sb, SxR.XrDi, av) }
    else if j == 1 { sx_ldv(sb, SxR.XrSi, av) }
    else if j == 2 { sx_ldv(sb, SxR.XrDx, av) }
    else if j == 3 {
      sx_put(sb, "  movq "); sx_int(sb, sx_off(av)); sx_put(sb, "(%rbp), %r10\n")
    }
    else if j == 4 { sx_ldv(sb, SxR.XrR8, av) }
    else { sx_ldv(sb, SxR.XrR9, av) }
    j = j + 1
  }
  sx_put(sb, "  syscall\n")
  dv : Option(SxSlot) = sx_dst(ip)
  match dv {
    Some(d) => {
      sx_stv(sb, SxR.XrAx, d)
      sx_canon_slot(sb, x, d)
    }
    None => { true }
  }
}

## ── regions ──

## The region an opener instruction opens, and what an `end` does for it.
SxRegion := enum { XgBlock, XgLoop, XgIf, XgElse, XgUnch }
## The region instruction `k` opens, if it opens one.
sx_region := fn(x : SxX, k : SxAt) -> Option(SxRegion) {
  o : ir::Op = ir::i_op(ir::fn_inst(x.f, usize(k)))
  match o {
    OpBlock => { Option(SxRegion).Some(SxRegion.XgBlock) }
    OpLoop => { Option(SxRegion).Some(SxRegion.XgLoop) }
    OpIf => { Option(SxRegion).Some(SxRegion.XgIf) }
    OpElse => { Option(SxRegion).Some(SxRegion.XgElse) }
    OpUnch => { Option(SxRegion).Some(SxRegion.XgUnch) }
    OpConst | OpFConst | OpAddrSym | OpAddrFrame | OpFnAddr | OpMov | OpAdd | OpSub | OpMul | OpDiv | OpRem
      | OpAnd | OpOr | OpXor | OpNot | OpNeg | OpShl | OpShr | OpRotl | OpRotr | OpExt | OpFit | OpTrunc | OpCmp
      | OpFCmp | OpFAdd | OpFSub | OpFMul | OpFDiv | OpFNeg | OpIToF | OpFToI | OpFExt | OpFDemote | OpBits
      | OpLoad | OpStore | OpBSwap | OpCopy | OpZero | OpGep | OpBound | OpCall | OpCallInd | OpCallC | OpSyscall
      | OpEnd | OpBr | OpBrIf | OpSwitch | OpRet | OpTrap | OpTrapIf => { Option(SxRegion).None }
  }
}
sx_stk_push := fn(x : SxX, in out a : rt::Arena, k : SxAt) { q := ir::wb_push(x.stk, a, usize(k)) }
## The innermost open region's opener.
sx_stk_top := fn(x : SxX) -> Option(SxAt) {
  n := ir::wb_len(x.stk)
  if n == 0 { return Option(SxAt).None }
  Option(SxAt).Some(SxAt(ir::wb_get(x.stk, n - 1)))
}
## The open `block`/`loop` whose IR label is `l`, by its opener index.
sx_stk_find := fn(x : SxX, l : usize) -> Option(SxAt) {
  mut n := ir::wb_len(x.stk)
  while n > 0 {
    k := SxAt(ir::wb_get(x.stk, n - 1))
    ro : Option(SxRegion) = sx_region(x, k)
    match ro {
      Some(r) => {
        match r {
          XgBlock | XgLoop => { if ir::i_lbl(ir::fn_inst(x.f, usize(k))) == l { return Option(SxAt).Some(k) } }
          XgIf | XgElse | XgUnch => {}
        }
      }
      None => {}
    }
    n = n - 1
  }
  Option(SxAt).None
}
## `br L` / `br_if c L`: a `block`'s label is its end, a `loop`'s its head — both named by the opener.
sx_br := fn(in out sb : rt::StrBuf, x : SxX, ip : ptr(mut ir::IrInst), cond : bool) -> bool {
  to : Option(SxAt) = sx_stk_find(x, ir::i_lbl(ip))
  match to {
    Some(k) => {
      if cond {
        if not sx_lda(sb, SxR.XrAx, ip) { return false }
        sx_put(sb, "  testq %rax, %rax\n  jnz ")
      } else {
        sx_put(sb, "  jmp ")
      }
      sx_lbl(sb, x, k)
      sx_put(sb, "\n")
      true
    }
    None => { false }
  }
}
## `end`: a `block` defines its end label, an `if` with no `else` its false arm, an `else` its join; a
## `loop` falls out (its head was defined at the opener) and `unchecked` emits nothing.
sx_end := fn(in out sb : rt::StrBuf, x : SxX) -> bool {
  to : Option(SxAt) = sx_stk_top(x)
  match to {
    Some(k) => {
      ro : Option(SxRegion) = sx_region(x, k)
      match ro {
        Some(r) => {
          match r {
            XgBlock | XgIf | XgElse => { sx_def_lbl(sb, x, k) }
            XgLoop | XgUnch => {}
          }
        }
        None => { return false }
      }
      ir::wb_pop(x.stk)
    }
    None => { false }
  }
}

## One instruction of function `d`. Answers false when the selector does not select it (the function then
## falls back).
sx_inst := fn(in out sb : rt::StrBuf, x : SxX, in out a : rt::Arena, i : usize, d : Decl) -> bool {
  ip := ir::fn_inst(x.f, i)
  o : ir::Op = ir::i_op(ip)
  match o {
    OpConst | OpFConst | OpMov => { sx_move(sb, ip) }
    OpFAdd => { sx_fbin(sb, ip, "add") }
    OpFSub => { sx_fbin(sb, ip, "sub") }
    OpFMul => { sx_fbin(sb, ip, "mul") }
    OpFDiv => { sx_fbin(sb, ip, "div") }
    OpFNeg => { sx_fneg(sb, ip) }
    OpFCmp => { sx_fcmp(sb, ip) }
    OpFExt | OpFDemote => { sx_fcvt(sb, ip) }
    OpIToF => { sx_itof(sb, ip) }
    OpFToI => { sx_ftoi(sb, x, ip) }
    OpAdd => { sx_arith(sb, x, ip, SxArith.XaAdd) }
    OpSub => { sx_arith(sb, x, ip, SxArith.XaSub) }
    OpMul => { sx_arith(sb, x, ip, SxArith.XaMul) }
    OpDiv => { sx_div(sb, x, ip, SxDivK.XdQuot) }
    OpRem => { sx_div(sb, x, ip, SxDivK.XdRem) }
    OpAnd => { sx_bits(sb, x, ip, "andq") }
    OpOr => { sx_bits(sb, x, ip, "orq") }
    OpXor => { sx_bits(sb, x, ip, "xorq") }
    OpShl => { sx_shift(sb, x, ip, SxShift.XsShl) }
    OpShr => { sx_shift(sb, x, ip, SxShift.XsShr) }
    OpRotl => { sx_rot(sb, ip, SxRot.XrRotl) }
    OpRotr => { sx_rot(sb, ip, SxRot.XrRotr) }
    OpExt => { sx_ext(sb, x, ip) }
    OpFit => { sx_fit(sb, x, ip) }
    ## `bits` between a pointer or a float and an integer of its width (Memory §4.5, Types §4.4): the word
    ## is unchanged but for the bits above a 32-bit value.
    OpBits => { sx_reinterpret(sb, x, ip) }
    OpCmp => { sx_cmp(sb, x, ip) }
    OpAddrSym => { sx_addr(sb, x, ip, i, a) }
    OpLoad => { sx_load(sb, x, ip) }
    OpStore => { sx_store(sb, x, ip) }
    OpAddrFrame => { sx_addr_frame(sb, x, ip) }
    OpCopy => { sx_mem(sb, x, ip, true) }
    OpZero => { sx_mem(sb, x, ip, false) }
    OpGep => { sx_gep(sb, ip) }
    OpBound => { sx_bound(sb, x, ip) }
    OpCall => { sx_call(sb, x, ip, a) }
    OpBlock | OpUnch => { sx_stk_push(x, a, SxAt(i)); true }
    OpLoop => { sx_stk_push(x, a, SxAt(i)); sx_def_lbl(sb, x, SxAt(i)); true }
    OpIf => {
      if not sx_lda(sb, SxR.XrAx, ip) { return false }
      sx_put(sb, "  testq %rax, %rax\n  jz ")
      sx_lbl(sb, x, SxAt(i))
      sx_put(sb, "\n")
      sx_stk_push(x, a, SxAt(i))
      true
    }
    OpElse => {
      to : Option(SxAt) = sx_stk_top(x)
      match to {
        Some(k) => {
          sx_put(sb, "  jmp ")
          sx_lbl(sb, x, SxAt(i))
          sx_put(sb, "\n")
          sx_def_lbl(sb, x, k)
          ir::wb_set_top(x.stk, i)
        }
        None => { false }
      }
    }
    OpEnd => { sx_end(sb, x) }
    OpBr => { sx_br(sb, x, ip, false) }
    OpBrIf => { sx_br(sb, x, ip, true) }
    OpRet => {
      ## Slice 3d: an aggregate result's words go to the result registers instead of a value.
      ## #1813: or through the hidden result pointer, when the function has one.
      agg := ir::fn_ret_words(x.f) > 0
      if agg {
        sro : Option(i64) = x.sret
        match sro {
          Some(so) => { if not sx_sret_ret(sb, x, ip, so) { return false } }
          None => { if not sx_agg_ret(sb, x, ip, d) { return false } }
        }
      }
      if not agg {
        match ir::i_ak(ip) {
          OkVReg => {
            rv := sx_slot(usize(ir::i_av(ip)))
            if fn_returns_float(d, x.src) { sx_fout(sb, x, rv, SxF.FxArg(0)) } else { sx_iout(sb, x, rv, SxR.XrAx) }
          }
          OkNone => {}
          OkImm | OkFrame | OkSym | OkFn | OkLabel | OkLit => { return false }
        }
      }
      sx_put(sb, "  jmp ")
      sx_ret_lbl(sb, x)
      sx_put(sb, "\n")
      true
    }
    OpBSwap => { sx_bswap(sb, ip) }
    OpTrap => { sx_trap(sb, x, ir::i_tk(ip), ip); true }
    OpTrapIf => {
      if not sx_lda(sb, SxR.XrAx, ip) { return false }
      sx_put(sb, "  testq %rax, %rax\n")
      sx_trap_unless(sb, x, "jz", ir::i_tk(ip), ip)
      true
    }
    OpSyscall => { sx_syscall(sb, x, ip) }
    OpFnAddr => { sx_fn_addr(sb, x, ip) }
    OpCallInd => { sx_call_ind(sb, x, ip) }
    OpNot | OpNeg | OpTrunc | OpCallC | OpSwitch => { false }
  }
}

## Select function `f` (declaration `d`) into `sb`. Answers false — with `sb` possibly partly
## written; the caller rewinds it — when the function is refused. The labels are the ones `emit_fn`
## writes for a plain function: an `@export` alias, the mangled label, `.globl` where the legacy
## emitter makes it global. A `_start` (the process entry, not a function) is left to `emit_fn`.
## The label `sx_fn` defines (`SxLbl`; `t` the written type arguments of an `SlInst`).
sx_fn := fn(in out sb : rt::StrBuf, x : SxX, d : Decl, in out a : rt::Arena, lk : SxLbl, t : ir::IrTArgs) -> bool {
  nv := ir::fn_nvregs(x.f)
  np := ir::fn_nparams(x.f)
  if not sx_label_ok(x, d, lk) { return false }
  if sx_is_entry(x.src, d) { return false }
  ## #1813: sixteen bytes below the objects for the hidden result pointer's slot (`SxX.sret`).
  mut frame := x.ftop
  sro : Option(i64) = x.sret
  match sro { Some(so) => { frame = x.ftop + 16 }; None => {} }
  sx_put(sb, "# ir: selected from the shared IR\n")
  match lk {
    SlNarrow => {
      if mangled_symbol_is_global(x.src, d) {
        sx_put(sb, ".globl ")
        sx_nv_label(sb, x.src, d)
        sx_put(sb, "\n")
      }
      sx_nv_label(sb, x.src, d)
    }
    SlInst => { sx_fn_inst_label(sb, x, d, a, t, "") }
    SlInstNarrow => { sx_fn_inst_label(sb, x, d, a, t, ".irv") }
    SlPlain => { sx_fn_plain_label(sb, x, d, a) }
  }
  sx_fn_body(sb, x, d, a, np, frame)
}

## The labels of the instance of `d` at `t`, each ending in `tail`.
## #1994 slice 5: a member of a generic overload set carries its per-signature suffix (#472), the
## label `emit_fn` defines and every legacy call site names, from the same `Decl`; a no-op otherwise.
sx_fn_inst_label := fn(in out sb : rt::StrBuf, x : SxX, d : Decl, in out a : rt::Arena, t : ir::IrTArgs, tail : str) {
  if mangled_symbol_is_global(x.src, d) {
    sx_put(sb, ".globl ")
    emit_generic_label(sb, x.src, d.mod_start, d.mod_len, d.name_start, d.name_len, t.ts, t.tl, t.ts2, t.tl2, t.ts3, t.tl3)
    emit_generic_sig_suffix(sb, x.decls, x.src, d, a)
    sx_put(sb, tail)
    sx_put(sb, "\n")
  }
  emit_generic_label(sb, x.src, d.mod_start, d.mod_len, d.name_start, d.name_len, t.ts, t.tl, t.ts2, t.tl2, t.ts3, t.tl3)
  emit_generic_sig_suffix(sb, x.decls, x.src, d, a)
  sx_put(sb, tail)
}

## The labels `emit_fn` writes for a plain function: an `@export` alias, `.globl` where the legacy
## emitter makes it global, the mangled label, and a member of an overload set's signature suffix.
sx_fn_plain_label := fn(in out sb : rt::StrBuf, x : SxX, d : Decl, a : rt::Arena) {
  exn := export_name(x.src, d.name_start, d.name_len)
  if exn.n != 0 and entry_export_moved(d.mod_start, d.mod_len, d.name_start, d.name_len) == false {
    sx_put(sb, ".global ")
    sx_put(sb, str_at(x.src + exn.s, exn.n))
    sx_put(sb, "\n")
    sx_put(sb, str_at(x.src + exn.s, exn.n))
    sx_put(sb, ":\n")
  }
  if mangled_symbol_is_global(x.src, d) {
    sx_put(sb, ".globl ")
    emit_mangled_def(sb, x.src, d.mod_start, d.mod_len, d.name_start, d.name_len)
    emit_overload_def_suffix(sb, x.decls, x.src, d, a)
    sx_put(sb, "\n")
  }
  emit_mangled_def(sb, x.src, d.mod_start, d.mod_len, d.name_start, d.name_len)
  emit_overload_def_suffix(sb, x.decls, x.src, d, a)
}

## The function after its label: frame, parameters, instructions, the shared return and its literals.
## `frame` is `x.ftop` plus the sixteen bytes of the hidden result pointer's slot when it has one
## (`sx_fn`); `np` is the parameter count, read there too.
sx_fn_body := fn(in out sb : rt::StrBuf, x : SxX, d : Decl, in out a : rt::Arena, np : usize, frame : i64) -> bool {
  sx_put(sb, ":\n  pushq %rbp\n  movq %rsp, %rbp\n")
  sro : Option(i64) = x.sret
  ## An `@abi(c)` definition stores the structs it receives in registers below its frame.
  mut cio : Option(i64) = Option(i64).None
  mut cw : usize = 0
  mut ch : usize = 0
  match sro { Some(so) => { ch = 1 }; None => {} }
  if sx_is_c(x.src, d) {
    cio = sx_c_idx(x, d)
    match cio {
      Some(ci) => {
        ## The body's store of a scalar or enum place is a whole word, which a C caller's narrow one does not hold.
        if abi_c_has_narrow_place(x.decls, x.src, d) or not sx_c_takes(x, d, ci, np, ir::fn_ret_words(x.f) != 0, a) { return false }
        cw = sx_c_pool(x, ci, np, a, ch)
        cw = cw + cw % 2
      }
      None => { return false }
    }
  }
  full := frame + 8 * i64(cw)
  if full != 0 { sx_put(sb, "  subq $"); sx_int(sb, full); sx_put(sb, ", %rsp\n") }
  ## #1813: the hidden result pointer arrives in %rdi and the parameters from %rsi on (`sx_sret`).
  mut srt := false
  match sro {
    Some(so) => {
      srt = true
      sx_put(sb, "  movq %rdi, "); sx_int(sb, so); sx_put(sb, "(%rbp)\n")
    }
    None => {}
  }
  mut pi : usize = 0
  match cio {
    Some(ci) => { sx_c_params(sb, x, ci, np, a, ch, 0 - full); pi = np }
    None => {}
  }
  while pi < np {
    if not sx_param_spill(sb, x, d, pi, srt) { return false }
    pi = pi + 1
  }
  pi = 0
  while pi < np {
    if not sx_arrived(sb, x, sx_slot(pi)) { return false }
    pi = pi + 1
  }
  ni := ir::fn_ninst(x.f)
  mut i : usize = 0
  while i < ni {
    if not sx_inst(sb, x, a, i, d) { return false }
    i = i + 1
  }
  if ir::wb_len(x.stk) != 0 { return false }
  sx_ret_lbl(sb, x)
  sx_put(sb, ":\n  movq %rbp, %rsp\n  popq %rbp\n  ret\n")
  sx_lits(sb, x)
  true
}

## The hook in `emit_program`'s declaration loop, reached whenever IR selection is on (the default since
## the slice-9 flip; `alatyr x86-legacy` clears it, `lower::clear_x86_ir_select`): emit declaration `di` from the shared IR when the builder builds it, the verifier accepts it and this selector selects
## every op. Answers `XeIr` when it did; otherwise nothing was written, the answer says why (#1993), and
## the caller emits the declaration the legacy way.
##
## A function whose signature holds a narrow-element view or an `f32` in memory (`sx_own_copy`) always answers
## `XeNarrowView` here: its own label stays legacy for its legacy callers. When the plan admits it
## (`x86_isel_plan`), its IR-built copy is written first, under `sx_nv_label`, for its IR-built callers. A
## function without a legacy caller (`sx_sole_plan`) has only that copy and answers `XeIrNarrowCopy`.
x86_isel_try := fn(decls : ptr(rt::Vec), di : usize, in out sb : rt::StrBuf, src : ptr(u8), a : rt::Arena) -> X86Emit {
  d : Decl = deref(lower_ctx::decl_get(decls, di))
  if d.is_fn and sx_own_copy(decls, src, d) {
    if sx_nv_in(di) {
      nvsel : X86Emit = sx_sel(decls, di, sb, src, a, SxLbl.SlNarrow)
      if not x86fn_selected(nvsel) { panic("selfhost: x86 isel — the plan admitted an IR-built copy (#1622) the selector then refused") }
      if sx_sole_in(di) { return X86Emit.XeIrNarrowCopy }
      x86fn_row(X86Emit.XeIrNarrowCopy, src, d, "", "", "")
    }
    return X86Emit.XeNarrowView
  }
  sx_sel(decls, di, sb, src, a, SxLbl.SlPlain)
}

## #1994, `docs/ir.md` §7.2 slice 6: the hook in `emit_program`'s instance loop. Emit instance `ii` of
## mono's list — generic declaration `gi` at the written type arguments `t` — from the shared IR under
## its legacy instance label, when that label is a plain one (`x86_inst_label_ok`), its signature holds
## no narrow-element view, and the builder, the verifier and this selector all take it. Answers
## whether it did; on false nothing was written and the caller emits the instance the legacy way.
##
## #2537: an instance whose signature holds a narrow-element view (`SX_NVI`) has the plan of a plain one: its
## IR-built copy is written first, under the instance label and `.irv`, and it is the only body when the
## generic has no legacy caller (`XeIrNarrowCopy`). Else the answer is `XeInstance`, and the caller writes the
## legacy body beside it.
pub x86_isel_try_inst := fn(decls : ptr(rt::Vec), gi : usize, ii : usize, t : ir::IrTArgs, in out sb : rt::StrBuf, src : ptr(u8), a : rt::Arena) -> X86Emit {
  match sx_nvi_in(ii) {
    SnNone => { if sx_inst_sel(decls, gi, ii, t, sb, src, a, SxLbl.SlInst) { return X86Emit.XeIr } }
    SnHeld => {}
    SnCopy => {
      if not sx_inst_sel(decls, gi, ii, t, sb, src, a, SxLbl.SlInstNarrow) { panic("selfhost: x86 isel — the plan admitted an instance's IR-built copy (#2537) the selector then refused") }
      if sx_sole_in(gi) { return X86Emit.XeIrNarrowCopy }
      d : Decl = deref(lower_ctx::decl_get(decls, gi))
      x86fn_row(X86Emit.XeIrNarrowCopy, src, d, str_at((src + t.ts), t.tl), str_at((src + t.ts2), t.tl2), str_at((src + t.ts3), t.tl3))
    }
  }
  X86Emit.XeInstance
}
## Is `lk` the label of an instance's IR-built copy?
sx_lbl_inst_copy := fn(lk : SxLbl) -> bool { match lk { SlInstNarrow => { true }; SlInst | SlPlain | SlNarrow => { false } } }
## Build, verify and select instance `ii` into `sb` under label `lk` (`SlInst` or `SlInstNarrow`).
sx_inst_sel := fn(decls : ptr(rt::Vec), gi : usize, ii : usize, t : ir::IrTArgs, in out sb : rt::StrBuf, src : ptr(u8), a : rt::Arena, lk : SxLbl) -> bool {
  ## Slice 5: a member of a generic overload set too (`allow_overload`), defined under its suffixed
  ## label (`sx_fn`); a call site may not name it, so `sx_call` asks with `allow_overload = false`.
  if not x86_inst_label_ok(decls, src, gi, t.ts, t.tl, t.ts2, t.tl2, t.ts3, t.tl3, true) { return false }
  mut ia := a
  ## #1994 slice 3: a `-> T` result at a struct or enum argument is selected at that argument's
  ## convention, through the hidden result pointer where legacy uses one (`sx_inst_sret`); a wide result
  ## legacy returns without it (#1324) keeps the instance legacy.
  d : Decl = ir::inst_result_decl(decls, src, gi, t, ia)
  if ir::sig_has_narrow_view(decls, src, d) and not sx_lbl_inst_copy(lk) or ir::f32cell::inst_f32_cell(decls, src, d, t) { return false }
  match sx_sret_words(decls, src, d, ia) {
    Some(w) => {
      gd : Decl = deref(lower_ctx::decl_get(decls, gi))
      match sx_inst_sret(decls, src, gd, d, ia) { Some(v) => {}; None => { return false } }
    }
    None => {}
  }
  p := ir::prog_new(ia)
  si : ir::SelIn = ir::select_input_inst(p, decls, src, gi, ii, t, ia)
  x86fn_selected(sx_sel_in(decls, d, p, si, sb, src, ia, lk, t))
}
## The path of declaration `di` in `emit_program`'s loop: `x86_isel_try` when IR selection is on
## (`ir_on`, `X86_IR_SELECT`), else `XeIrOff` (`alatyr x86-legacy`). Not `XeIr`: emit it with `emit_fn`.
pub x86_emit_path := fn(decls : ptr(rt::Vec), di : usize, in out sb : rt::StrBuf, src : ptr(u8), a : rt::Arena, ir_on : bool) -> X86Emit {
  if not ir_on { return X86Emit.XeIrOff }
  x86_isel_try(decls, di, sb, src, a)
}
## The process entry `_start`, which this selector leaves to `emit_fn`.
sx_is_entry := fn(src : ptr(u8), d : Decl) -> bool { str_at((src + d.name_start), d.name_len) == "_start" }

## ── #1993: which path emitted each x86_64 function definition, and why ──
## One census row per definition, on fd 96 (`ir::x86fn_emit`; nothing is written unless the harness
## opened it, and no emitted byte depends on it). `emit_program` writes the row at each of `emit_fn`'s
## callers and after each selection; `scripts/ir_census.sh` counts the rows per set and cause, and the
## full gate holds the legacy count with a ratchet (epic #1992, criterion 2: the count must reach 0).
pub X86Emit := enum {
  XeIr,                 ## selected from the shared IR under the function's own label
  XeIrNarrowCopy,       ## the IR-built copy of a narrow-view function, under `sx_nv_label` (#1622)
  XeUnbuilt,            ## legacy: the builder did not build it (`NotYet`, a sema gap, or held)
  XeSelector,           ## legacy: built, but this selector refused an op, the arity or the label
  XeNarrowView,         ## legacy: its signature holds a narrow-element view, so its own label stays legacy
  XeEntry,              ## legacy: `_start`, the process entry, which the selector leaves to `emit_fn`
  XeIrOff,              ## legacy: IR selection is off (`alatyr x86-legacy`)
  XeInstance,           ## legacy: a generic instance body the shared IR did not take (#1994 takes scalar ones)
  XeUncheckedInstance,  ## legacy: an UNCHECKED instance (Comptime §7.5, CT-11)
  XeTest                ## legacy: a `@test` body in the TOOL-5 test artifact
}
## Whether the function was emitted from the shared IR (else `emit_fn` emits it).
pub x86fn_selected := fn(k : X86Emit) -> bool {
  match k {
    XeIr | XeIrNarrowCopy => { true }
    XeUnbuilt | XeSelector | XeNarrowView | XeEntry | XeIrOff | XeInstance | XeUncheckedInstance | XeTest => { false }
  }
}
## The two words of a row: the path and the cause.
x86fn_path_name := fn(k : X86Emit) -> str {
  if x86fn_selected(k) { return "ir" }
  "legacy"
}
x86fn_cause_name := fn(k : X86Emit) -> str {
  match k {
    XeIr => { "plain" }
    XeIrNarrowCopy => { "narrow-copy" }
    XeUnbuilt => { "unbuilt" }
    XeSelector => { "selector" }
    XeNarrowView => { "narrow-view" }
    XeEntry => { "entry" }
    XeIrOff => { "ir-off" }
    XeInstance => { "instance" }
    XeUncheckedInstance => { "unchecked-instance" }
    XeTest => { "test" }
  }
}
## One row: `t1`..`t3` are a generic instance's type-argument spellings, empty when absent.
pub x86fn_row := fn(k : X86Emit, src : ptr(u8), d : Decl, t1 : str, t2 : str, t3 : str) {
  if not ir::x86fn_open() { return }
  ir::x86fn_emit(x86fn_path_name(k), x86fn_cause_name(k), src, d, t1, t2, t3)
}
## The trailer of one program emission (`ir::x86fn_end`).
pub x86fn_done := fn() { ir::x86fn_end() }

## #1622, the narrow-view boundary on x86_64. The IR lays an array of a narrow element at the element's
## own stride (Types §6.4) and steps a view over it so; the legacy emitter keeps one word per element,
## and its readers of a narrow view disagree among themselves (`s[i]` steps the element, a re-slice of a
## view parameter steps the word: #1651's review, B1). So a narrow-element view never crosses between
## an IR-built and a legacy-emitted function, as an argument or as a result:
##   - a function whose signature holds one keeps its legacy emission under its own label, which every
##     legacy caller (and any foreign one) names, exactly as with the IR off;
##   - its IR-built copy is emitted under `sx_nv_label`, which only an IR-built caller names;
##   - when no legacy function can call it, the copy is the only emission (`sx_sole_plan`, #1992);
##   - an IR-built caller of such a function is refused (it falls back to legacy) unless that copy
##     exists, so a view an IR-built function makes reaches only IR-built code.
## Which copies exist is a greatest fixpoint: start from every such function, drop each whose copy the
## selector refuses (a callee of its own without a copy refuses it), and repeat until nothing drops.
## A program without such a function reserves nothing, and its output is unchanged.
##
## Word `i` of the table is 1 when declaration `i` has an IR-built copy.
mut SX_NV : Option(ptr(mut ir::WBuf)) = Option(ptr(mut ir::WBuf)).None
## The legacy copies of the functions that have an IR-built one, by declaration: the span `[lo, hi)` of the
## copy in the output (`hi` is 0 until it is emitted), whether it is dropped (1), and where the float
## operation it was dropped for is; `held` is the two words `ir::float_copy_begin` fills. The legacy emitter cannot emit some float operations (`ir::float_as_int_refuse`),
## and a copy that holds one is no error while no code names it: its text is blanked and
## `x86_legacy_copies_end` refuses the operation when a name is left.
SxLeg := struct { lo : ptr(mut ir::WBuf), hi : ptr(mut ir::WBuf), dropped : ptr(mut ir::WBuf), at : ptr(mut ir::WBuf), held : ptr(mut ir::WBuf) }
mut SX_LEG : Option(ptr(mut SxLeg)) = Option(ptr(mut SxLeg)).None
## Whether declaration `di` has an IR-built copy.
sx_nv_in := fn(di : usize) -> bool {
  match SX_NV { Some(w) => { ir::wb_get(w, di) == 1 }; None => { false } }
}
## #2537: the same for mono's instances, by their position in its list: word `i` is 0 when the signature of
## instance `i` holds no narrow-element view, 1 while it has an IR-built copy, and 2 once it has none. A word
## only ever goes from 1 to 2. `None` when no instance has such a signature: the builder then refuses one
## (`ir::set_inst_narrow`), and nothing is reserved.
mut SX_NVI : Option(ptr(mut ir::WBuf)) = Option(ptr(mut ir::WBuf)).None
SxNvi := enum { SnNone, SnCopy, SnHeld }
sx_nvi_in := fn(ii : usize) -> SxNvi {
  match SX_NVI {
    Some(w) => {
      v := ir::wb_get(w, ii)
      if v == 0 { return SxNvi.SnNone }
      if v == 1 { return SxNvi.SnCopy }
      SxNvi.SnHeld
    }
    None => { SxNvi.SnNone }
  }
}
## The same for the instance a call names: generic `d` at the written type arguments `t`.
sx_nvi_of := fn(src : ptr(u8), d : Decl, t : ir::IrTArgs) -> SxNvi {
  match SX_NVI { Some(w) => {}; None => { return SxNvi.SnNone } }
  io : Option(usize) = mono_inst_index(src, d.name_start, t.ts, t.tl, t.ts2, t.tl2, t.ts3, t.tl3)
  match io { Some(i) => { sx_nvi_in(i) }; None => { SxNvi.SnHeld } }
}
sx_inst_targs := fn(e : lower_layout::Inst) -> ir::IrTArgs { ir::IrTArgs(ts = e.ts, tl = e.tl, ts2 = e.ts2, tl2 = e.tl2, ts3 = e.ts3, tl3 = e.tl3) }
## Set up `SX_NVI`: every instance with such a signature starts with a copy, but for a member of an overload
## set or another whose label a call may not name (`x86_inst_label_ok`). Answers whether there is one.
sx_nvi_begin := fn(decls : ptr(rt::Vec), src : ptr(u8), in out m : rt::Arena) -> bool {
  ino : Option(ptr(mut lower_layout::IVec)) = mono_insts_opt()
  match ino {
    Some(hp) => {
      n := ivec_len(hp)
      mut i : usize = 0
      while i < n {
        e : lower_layout::Inst = ivec_at(hp, i)
        t := sx_inst_targs(e)
        mut s : rt::Arena = m
        if ir::inst_has_narrow_view(decls, src, e.gi, t, s) {
          mut v : usize = 2
          if x86_inst_label_ok(decls, src, e.gi, t.ts, t.tl, t.ts2, t.tl2, t.ts3, t.tl3, false) { v = 1 }
          mut none := false
          match SX_NVI { Some(w0) => {}; None => { none = true } }
          if none { SX_NVI = Option(ptr(mut ir::WBuf)).Some(sx_words0(m, n)) }
          match SX_NVI { Some(w) => { k := ir::wb_set(w, i, v) }; None => {} }
        }
        i = i + 1
      }
    }
    None => {}
  }
  match SX_NVI { Some(w) => { ir::set_inst_narrow(true); true }; None => { false } }
}
## One round over the instances' copies: hold each the selector refuses. Answers whether it held one.
sx_nvi_round := fn(decls : ptr(rt::Vec), in out sb : rt::StrBuf, src : ptr(u8), mar : ptr(mut rt::Arena)) -> bool {
  mut any := false
  match SX_NVI {
    Some(w) => {
      mut i : usize = 0
      while i < ir::wb_len(w) {
        if ir::wb_get(w, i) == 1 {
          if not sx_inst_trial(decls, i, sb, src, mar, SxLbl.SlInstNarrow) {
            q := ir::wb_set(w, i, 2)
            any = true
          }
        }
        i = i + 1
      }
    }
    None => {}
  }
  any
}
## Whether the selector takes instance `i` of mono's list under label `lk`; the trial is rewound.
sx_inst_trial := fn(decls : ptr(rt::Vec), i : usize, in out sb : rt::StrBuf, src : ptr(u8), mar : ptr(mut rt::Arena), lk : SxLbl) -> bool {
  sa : rt::Arena = deref(mar)
  fn0 := SX_FN
  mark := sb.len
  e : lower_layout::Inst = ivec_at(mono_insts("lower: an instance tried before collect_program"), i)
  ok := sx_inst_sel(decls, e.gi, i, sx_inst_targs(e), sb, src, sa, lk)
  sb.len = mark
  SX_FN = fn0
  ok
}
## Whether every instance of generic `gi` is emitted from the shared IR, if only as a copy of its own. An
## `@inline` generic is expanded into its callers, a variadic one at each call, and a `@convert` has
## unchecked instances mono's list does not hold, so none of them counts.
sx_insts_ok := fn(decls : ptr(rt::Vec), gi : usize, in out sb : rt::StrBuf, src : ptr(u8), mar : ptr(mut rt::Arena)) -> bool {
  d : Decl = deref(lower_ctx::decl_get(decls, gi))
  if lower_attrs::fn_is_inline(src, d.name_start, d.name_len) or lower_attrs::decl_is_variadic(d, src, deref(mar)) or fn_is_convert(src, d.name_start, d.name_len) { return false }
  hp := mono_insts("lower: a generic caller tried before collect_program")
  mut i : usize = 0
  while i < ivec_len(hp) {
    e : lower_layout::Inst = ivec_at(hp, i)
    if e.gi == gi {
      match sx_nvi_in(i) {
        SnNone => { if not sx_inst_trial(decls, i, sb, src, mar, SxLbl.SlInst) { return false } }
        SnCopy => {}
        SnHeld => { return false }
      }
    }
    i = i + 1
  }
  true
}
## Does a call to `d` need an IR-built callee: its signature holds a narrow-element view, or carries a place
## that holds an `f32` (#1992), which the legacy emitter stores as the `f64` of its value (`ir::f32cell`)?
sx_own_copy := fn(decls : ptr(rt::Vec), src : ptr(u8), d : Decl) -> bool {
  ir::sig_has_narrow_view(decls, src, d) or ir::f32cell::sig_f32_cell(decls, src, d)
}
## The label of a function's IR-built copy: its mangled label and `.irv`, a suffix no Alatyr name spells.
sx_nv_label := fn(in out sb : rt::StrBuf, src : ptr(u8), d : Decl) {
  emit_mangled_def(sb, src, d.mod_start, d.mod_len, d.name_start, d.name_len)
  sx_put(sb, ".irv")
}
## Whether declaration `i` may have an IR-built copy: a function under the plain label convention whose
## signature holds a narrow-element view.
sx_nv_cand := fn(decls : ptr(rt::Vec), src : ptr(u8), i : usize) -> bool {
  d : Decl = deref(lower_ctx::decl_get(decls, i))
  x86_plain_label(decls, src, d) and sx_own_copy(decls, src, d)
}
## #1992: a fixed-array result has no convention in the legacy emitter, but for the bytes of a `[u8; N]` up to 16:
## it refuses the call, and emits the called function without a word about its result. So a function with such a
## result is called from here only when it is IR-built itself. Word `i` is 1 while declaration `i` is such a
## function assumed so, and 2 once the selector refused it, or a call it makes: `x86_isel_plan`'s fixpoint.
mut SX_AR : Option(ptr(mut ir::WBuf)) = Option(ptr(mut ir::WBuf)).None
sx_ar_held := fn(di : usize) -> bool {
  match SX_AR { Some(w) => { ir::wb_get(w, di) == 2 }; None => { false } }
}
sx_ar_cand := fn(decls : ptr(rt::Vec), src : ptr(u8), i : usize) -> bool {
  d : Decl = deref(lower_ctx::decl_get(decls, i))
  if not d.is_fn or d.is_generic or d.ret_tl == 0 { return false }
  if fixed_array_return_span(src, d.ret_ts, d.ret_tl).n == 0 or ir::run_ret_words(decls, src, d.ret_ts, d.ret_tl) == 0 { return false }
  fixed_array_byte_return_len_span(src, d.ret_ts, d.ret_tl) < 1 and not sx_own_copy(decls, src, d)
}
## The words of the fixed-array result that the IR-built function `di` writes through its caller's hidden pointer,
## else 0: a legacy call that discards the result must still give it one.
pub x86_array_ptr_words := fn(decls : ptr(rt::Vec), src : ptr(u8), di : i64) -> usize {
  if di < 0 { return 0 }
  match SX_AR {
    Some(w) => {
      if ir::wb_get(w, usize(di)) != 1 { return 0 }
      d : Decl = deref(lower_ctx::decl_get(decls, usize(di)))
      n := ir::run_ret_words(decls, src, d.ret_ts, d.ret_tl)
      if n <= 7 { 0 } else { n }
    }
    None => { 0 }
  }
}
## Whether the selector takes declaration `i` under label `lk`; the trial is rewound.
sx_trial := fn(decls : ptr(rt::Vec), i : usize, in out sb : rt::StrBuf, src : ptr(u8), mar : ptr(mut rt::Arena), lk : SxLbl) -> bool {
  sa : rt::Arena = deref(mar)
  fn0 := SX_FN
  mark := sb.len
  how : X86Emit = sx_sel(decls, i, sb, src, sa, lk)
  sb.len = mark
  SX_FN = fn0
  x86fn_selected(how)
}
## One round over the array results: hold each the selector refuses. Answers whether it held one.
sx_ar_round := fn(decls : ptr(rt::Vec), in out sb : rt::StrBuf, src : ptr(u8), mar : ptr(mut rt::Arena)) -> bool {
  mut any := false
  match SX_AR {
    Some(w) => {
      mut i : usize = 0
      while i < ir::wb_len(w) {
        if ir::wb_get(w, i) == 1 {
          if not sx_trial(decls, i, sb, src, mar, SxLbl.SlPlain) {
            q := ir::wb_set(w, i, 2)
            any = true
          }
        }
        i = i + 1
      }
    }
    None => {}
  }
  any
}
## Plan the copies (see `SX_NV`), once per program before `emit_program`'s declaration loop. The table is
## reserved from `mar`, below the loop's scratch high-water mark; each trial selection runs in a scratch
## copy of `mar` above it and is rewound from `sb`.
pub x86_isel_plan := fn(decls : ptr(rt::Vec), in out sb : rt::StrBuf, src : ptr(u8), mar : ptr(mut rt::Arena), rb : usize) {
  SX_AR = Option(ptr(mut ir::WBuf)).None
  cnt := rt::vec_len(deref(decls))
  mut ars := false
  mut i : usize = 0
  while i < cnt and not ars {
    ars = sx_ar_cand(decls, src, i)
    i = i + 1
  }
  if ars {
    mut m : rt::Arena = deref(mar)
    w := sx_words0(m, cnt)
    i = 0
    while i < cnt {
      if sx_ar_cand(decls, src, i) { k := ir::wb_set(w, i, 1) }
      i = i + 1
    }
    mar.off = m.off
    SX_AR = Option(ptr(mut ir::WBuf)).Some(w)
  }
  ## A function held for its array result sends its callers to legacy, which the two plans in the pass counted as
  ## selected: they are made again until nothing more is held.
  while sx_isel_pass(decls, sb, src, mar, rb) {}
}
## One pass of `x86_isel_plan`. Answers whether it held an array result, and so must be made again.
sx_isel_pass := fn(decls : ptr(rt::Vec), in out sb : rt::StrBuf, src : ptr(u8), mar : ptr(mut rt::Arena), rb : usize) -> bool {
  SX_NV = Option(ptr(mut ir::WBuf)).None
  SX_NVI = Option(ptr(mut ir::WBuf)).None
  ir::set_inst_narrow(false)
  SX_LEG = Option(ptr(mut SxLeg)).None
  SX_SOLE = Option(ptr(mut ir::WBuf)).None
  ## The fixed-array parameter boundary first (#1641's review): the copies below are tried against it.
  sx_ap_plan(decls, sb, src, mar)
  cnt := rt::vec_len(deref(decls))
  mut any := false
  mut i : usize = 0
  while i < cnt and not any {
    any = sx_nv_cand(decls, src, i)
    i = i + 1
  }
  mut m : rt::Arena = deref(mar)
  insts := sx_nvi_begin(decls, src, m)
  if not any and not insts { return sx_ar_round(decls, sb, src, mar) }
  w := ir::wb_new(m, cnt)
  i = 0
  while i < cnt {
    mut v : usize = 0
    if sx_nv_cand(decls, src, i) { v = 1 }
    k := ir::wb_push(w, m, v)
    i = i + 1
  }
  leg := sx_leg_new(m, cnt)
  mar.off = m.off
  SX_LEG = Option(ptr(mut SxLeg)).Some(leg)
  SX_NV = Option(ptr(mut ir::WBuf)).Some(w)
  mut changed := true
  while changed {
    changed = false
    i = 0
    while i < cnt {
      if ir::wb_get(w, i) == 1 {
        if not sx_trial(decls, i, sb, src, mar, SxLbl.SlNarrow) {
          q := ir::wb_set(w, i, 0)
          changed = true
        }
      }
      i = i + 1
    }
    if sx_nvi_round(decls, sb, src, mar) { changed = true }
  }
  if sx_ar_round(decls, sb, src, mar) { return true }
  sx_sole_plan(decls, sb, src, mar, w, rb)
  false
}

## #1992: word `i` is 1 when declaration `i` is emitted only as its IR-built copy, because every function
## that may call it is selected here too. No legacy body is written then. A greatest fixpoint like the
## copies' own, over the callers the text and the tree show (`ir::ap_callers`): a caller whose signature
## holds a narrow view counts when it is itself in the table, since its legacy emission calls legacy labels,
## and one the program does not reach (`rb`) is not emitted at all. A library's API function always keeps its
## legacy body: a foreign object names its label (Modules §6.4, `library_root_held`).
## A caller nobody saw would name a label that does not exist: the link fails, and no view crosses.
##
## #2537: a generic with an instance that has a copy stands in the table too, and its word speaks for all of
## its copies. A generic caller counts when every instance of it is selected (`sx_insts_ok`) and none of its
## copies has a legacy body beside it. A program without such an instance plans as before: its generic callers
## hold what they call.
mut SX_SOLE : Option(ptr(mut ir::WBuf)) = Option(ptr(mut ir::WBuf)).None
sx_sole_in := fn(di : usize) -> bool {
  match SX_SOLE { Some(w) => { ir::wb_get(w, di) == 1 }; None => { false } }
}
sx_sole_plan := fn(decls : ptr(rt::Vec), in out sb : rt::StrBuf, src : ptr(u8), mar : ptr(mut rt::Arena), nv : ptr(mut ir::WBuf), rb : usize) {
  cnt := ir::wb_len(nv)
  mut m : rt::Arena = deref(mar)
  w := ir::wb_new(m, cnt)
  ## The answer for each caller tried: 0 not yet, 1 selected, 2 refused.
  tried := ir::wb_new(m, cnt)
  mut i : usize = 0
  while i < cnt {
    d : Decl = deref(lower_ctx::decl_get(decls, i))
    mut v := ir::wb_get(nv, i)
    if v == 1 { if lower_attrs::decl_is_variadic(d, src, m) or library_root_held(src, d) { v = 0 } }
    k1 := ir::wb_push(w, m, v)
    k2 := ir::wb_push(tried, m, 0)
    i = i + 1
  }
  mut gen := false
  match SX_NVI {
    Some(nvi) => {
      gen = true
      hp := mono_insts("lower: an instance planned before collect_program")
      i = 0
      while i < ir::wb_len(nvi) {
        ei : lower_layout::Inst = ivec_at(hp, i)
        if ir::wb_get(nvi, i) == 1 and ir::wb_get(w, ei.gi) == 0 {
          gd : Decl = deref(lower_ctx::decl_get(decls, ei.gi))
          mut v : usize = 1
          if lower_attrs::decl_is_variadic(gd, src, m) or library_root_held(src, gd) { v = 2 }
          q0 := ir::wb_set(w, ei.gi, v)
        }
        i = i + 1
      }
    }
    None => {}
  }
  e := ir::wb_new(m, 16)
  ir::ap_callers(decls, src, m, w, e, gen)
  mar.off = m.off
  mut changed := true
  while changed {
    changed = false
    mut k : usize = 0
    while k < ir::wb_len(e) {
      g := ir::wb_get(e, k)
      c := ir::wb_get(e, k + 1)
      cd : Decl = deref(lower_ctx::decl_get(decls, c))
      ## The instances of a generic are emitted whether or not the program reaches the declaration (`rb`).
      mut asks := rb_get(rb, c) == 1 and ir::wb_get(w, c) != 1
      if cd.is_generic { asks = true }
      if asks and ir::wb_get(w, g) == 1 {
        if ir::wb_get(tried, c) == 0 {
          mut v : usize = 2
          if cd.is_generic {
            if sx_insts_ok(decls, c, sb, src, mar) { v = 1 }
          } else if sx_caller_ok(decls, c, sb, src, mar) { v = 1 }
          q1 := ir::wb_set(tried, c, v)
        }
        if ir::wb_get(tried, c) == 2 or cd.is_generic and ir::wb_get(w, c) == 2 {
          q2 := ir::wb_set(w, g, 2)
          changed = true
        }
      }
      k = k + 2
    }
  }
  SX_SOLE = Option(ptr(mut ir::WBuf)).Some(w)
}

## Whether `emit_program`'s loop will emit declaration `r` from the shared IR under its own label, and only
## there, so that every call it makes comes from IR-built code (see `sx_ap_plan`). The trial is rewound.
sx_caller_ok := fn(decls : ptr(rt::Vec), r : usize, in out sb : rt::StrBuf, src : ptr(u8), mar : ptr(mut rt::Arena)) -> bool {
  d : Decl = deref(lower_ctx::decl_get(decls, r))
  if sx_own_copy(decls, src, d) or lower_attrs::decl_is_variadic(d, src, deref(mar)) { return false }
  if lower_attrs::fn_is_inline(src, d.name_start, d.name_len) { return false }
  sx_trial(decls, r, sb, src, mar, SxLbl.SlPlain)
}

## `cnt` zero words.
sx_words0 := fn(in out m : rt::Arena, cnt : usize) -> ptr(mut ir::WBuf) {
  w := ir::wb_new(m, cnt)
  mut i : usize = 0
  while i < cnt {
    k := ir::wb_push(w, m, 0)
    i = i + 1
  }
  w
}
sx_leg_new := fn(in out m : rt::Arena, cnt : usize) -> ptr(mut SxLeg) {
  lo := sx_words0(m, cnt)
  hi := sx_words0(m, cnt)
  dropped := sx_words0(m, cnt)
  at := sx_words0(m, cnt)
  held := sx_words0(m, 2)
  ## unchecked-ok: a fresh 40-byte arena block is exactly one `SxLeg` record of five pointers.
  p : ptr(mut SxLeg) = unchecked bitcast(ptr(mut SxLeg), rt::bump(m, 40))
  deref(p) = SxLeg(lo = lo, hi = hi, dropped = dropped, at = at, held = held)
  p
}
## Whether the legacy emission of declaration `di` is a copy only this program's own code can name: the
## function has an IR-built copy, and neither an `@export` alias nor a library's symbol shows it outside.
sx_leg_private := fn(di : usize, src : ptr(u8), d : Decl, library : bool) -> bool {
  sx_nv_in(di) and not library and not sx_is_entry(src, d) and export_name(src, d.name_start, d.name_len).n == 0
}
## Before `emit_fn` emits declaration `di`: hold the float refusals of a private legacy copy.
pub x86_legacy_copy_begin := fn(di : usize, src : ptr(u8), d : Decl, library : bool) {
  lg : Option(ptr(mut SxLeg)) = SX_LEG
  match lg {
    Some(g) => {
      l : SxLeg = deref(g)
      a := ir::wb_set(l.held, 1, 0)
      if sx_leg_private(di, src, d, library) { ir::float_copy_begin(l.held, d.name_start) }
    }
    None => {}
  }
}
## After it: record the copy's span `[lo, sb.len)`, and blank it if a refusal was held.
pub x86_legacy_copy_end := fn(di : usize, in out sb : rt::StrBuf, lo : usize) {
  ir::float_copy_end()
  if not sx_nv_in(di) { return }
  lg : Option(ptr(mut SxLeg)) = SX_LEG
  match lg {
    Some(g) => {
      l : SxLeg = deref(g)
      a := ir::wb_set(l.lo, di, lo)
      b := ir::wb_set(l.hi, di, sb.len)
      if ir::wb_get(l.held, 1) == 1 { sx_leg_drop(l, sb, di, ir::wb_get(l.held, 0)) }
    }
    None => {}
  }
}
## Blank legacy copy `di`, which holds, or calls a copy that holds, the refused float operation at `at`.
sx_leg_drop := fn(l : SxLeg, in out sb : rt::StrBuf, di : usize, at : usize) {
  a := ir::wb_set(l.dropped, di, 1)
  b := ir::wb_set(l.at, di, at)
  mut i := ir::wb_get(l.lo, di)
  hi := ir::wb_get(l.hi, di)
  while i < hi {
    rt::sb_blank(sb, i)
    i = i + 1
  }
}
## The legacy copy whose span holds output offset `pos`, unless it is dropped already or shown outside.
sx_leg_at := fn(l : SxLeg, decls : ptr(rt::Vec), src : ptr(u8), pos : usize, library : bool) -> Option(usize) {
  cnt := ir::wb_len(l.lo)
  mut i : usize = 0
  while i < cnt {
    if pos >= ir::wb_get(l.lo, i) and pos < ir::wb_get(l.hi, i) {
      d : Decl = deref(lower_ctx::decl_get(decls, i))
      if sx_leg_private(i, src, d, library) { return Option(usize).Some(i) }
      return Option(usize).None
    }
    i = i + 1
  }
  Option(usize).None
}
## A byte that continues an assembler symbol.
sx_symbol_byte := fn(b : u8) -> bool {
  (b >= 97 and b <= 122) or (b >= 65 and b <= 90) or (b >= 48 and b <= 57) or b == 95 or b == 46 or b == 36
}
## The first place in `sb` from `from` on that names the symbol `sb[lab, lab + n)`: a whole symbol, on a line
## with no quote before it (a string's own text names nothing). The search stops at `lab`.
sx_named_at := fn(in out sb : rt::StrBuf, lab : usize, n : usize, from : usize) -> Option(usize) {
  first := rt::sb_at(sb, lab)
  mut quoted := false
  mut i := from
  while i + n <= lab {
    b := rt::sb_at(sb, i)
    if b == 10 { quoted = false }
    if b == 34 { quoted = true }
    if b == first and not quoted {
      mut k : usize = 1
      while k < n and rt::sb_at(sb, i + k) == rt::sb_at(sb, lab + k) { k = k + 1 }
      mut whole := k == n
      if whole and i != 0 and sx_symbol_byte(rt::sb_at(sb, i - 1)) { whole = false }
      if whole and i + n < lab and sx_symbol_byte(rt::sb_at(sb, i + n)) { whole = false }
      if whole { return Option(usize).Some(i) }
    }
    i = i + 1
  }
  Option(usize).None
}
## At the end of the program: every dropped legacy copy must have no name left. A name inside another
## private legacy copy drops that one too, since it may have no caller either; a name anywhere else is
## code that runs the refused operation, so the refusal is made there, at the operation.
pub x86_legacy_copies_end := fn(decls : ptr(rt::Vec), in out sb : rt::StrBuf, src : ptr(u8), library : bool) {
  ir::set_inst_narrow(false)
  lg : Option(ptr(mut SxLeg)) = SX_LEG
  match lg {
    Some(g) => {
      l : SxLeg = deref(g)
      cnt := ir::wb_len(l.lo)
      mut more := true
      while more {
        more = false
        mut i : usize = 0
        while i < cnt {
          if ir::wb_get(l.dropped, i) == 1 {
            if sx_leg_unname(l, decls, sb, src, i, library) { more = true }
          }
          i = i + 1
        }
      }
    }
    None => {}
  }
}
## Drop every private legacy copy that names dropped copy `di`; refuse at any other name. Answers whether
## it dropped one. The label searched for is written after the output and rewound.
sx_leg_unname := fn(l : SxLeg, decls : ptr(rt::Vec), in out sb : rt::StrBuf, src : ptr(u8), di : usize, library : bool) -> bool {
  d : Decl = deref(lower_ctx::decl_get(decls, di))
  at := ir::wb_get(l.at, di)
  lab := sb.len
  emit_mangled_def(sb, src, d.mod_start, d.mod_len, d.name_start, d.name_len)
  n := sb.len - lab
  mut any := false
  mut from : usize = 0
  mut going := true
  while going {
    hit : Option(usize) = sx_named_at(sb, lab, n, from)
    match hit {
      Some(p) => {
        own : Option(usize) = sx_leg_at(l, decls, src, p, library)
        match own {
          Some(o) => { sx_leg_drop(l, sb, o, at); any = true }
          None => { ir::float_refuse_at(Option(usize).Some(at), src) }
        }
        from = p
      }
      None => { going = false }
    }
  }
  sb.len = lab
  any
}

## The fixed-array parameter boundary on x86_64 (`ir::ap_plan_begin`, #1641's review): a function with a
## fixed-array parameter is IR-built only when every function that may call it is selected here. A
## caller is tried exactly as `emit_program`'s loop treats it: a narrow-view signature or a variadic
## function keeps its legacy emission under its own label, so it counts as a legacy caller. An `@inline`
## caller counts as one too (#1662): x86's legacy emitter expands its body into each legacy function that
## calls it (`lower::inline_callee_idx`), so its call to the callee runs inside callers the plan never
## relates to the callee, and the source text does not say which of them are legacy. The tables
## are reserved from `mar` like `SX_NV`'s; each trial runs in a scratch copy above them and is rewound.
sx_ap_plan := fn(decls : ptr(rt::Vec), in out sb : rt::StrBuf, src : ptr(u8), mar : ptr(mut rt::Arena)) {
  mut m : rt::Arena = deref(mar)
  more := ir::ap_plan_begin(decls, src, m)
  mar.off = m.off
  if not more { return }
  mut first := true
  while ir::ap_round(first) {
    first = false
    mut k : usize = 0
    while k < ir::ap_edges() {
      ro : Option(usize) = ir::ap_next_trial(k)
      match ro {
        Some(r) => {
          ir::ap_trial_result(k, sx_caller_ok(decls, r, sb, src, mar))
        }
        None => {}
      }
      k = k + 1
    }
  }
}

## Build, verify and select declaration `di` into `sb` under label `lk` (see `SxLbl`).
## Answers `XeIr` when it did; otherwise nothing was written, and the answer is why (#1993).
sx_sel := fn(decls : ptr(rt::Vec), di : usize, in out sb : rt::StrBuf, src : ptr(u8), a : rt::Arena, lk : SxLbl) -> X86Emit {
  mut ia := a
  p := ir::prog_new(ia)
  si : ir::SelIn = ir::select_input(p, decls, src, di, ia)
  d : Decl = deref(lower_ctx::decl_get(decls, di))
  sx_sel_in(decls, d, p, si, sb, src, ia, lk, sx_no_targs())
}

## Select the built and verified function `si` of declaration `d` into `sb` under label `lk` (`t`: see
## `sx_fn`).
## Answers `XeIr` when it did; otherwise nothing was written, and the answer is why (#1993).
sx_sel_in := fn(decls : ptr(rt::Vec), d : Decl, p : ir::IrProg, si : ir::SelIn, in out sb : rt::StrBuf, src : ptr(u8), in out ia : rt::Arena, lk : SxLbl, t : ir::IrTArgs) -> X86Emit {
  match si {
    SiBuilt(f) => {
      fo := ir::frame_place(f, ia, 0)
      mut vb : i64 = i64(ir::fn_nvregs(f)) * 8
      if vb % 16 != 0 { vb = vb + 8 }
      mut ob : i64 = i64(ir::wb_get(fo, ir::wb_len(fo) - 1))
      if ob % 16 != 0 { ob = ob + (16 - ob % 16) }
      ## #1813: a struct or enum result legacy returns through the hidden pointer (`sx_sret_words`). A
      ## count that differs from the IR's finds no convention here: `sx_agg_ret` refuses that many words.
      mut so : Option(i64) = Option(i64).None
      match sx_sret_words(decls, src, d, ia) {
        Some(w) => { if ir::fn_ret_words(f) == w { so = Option(i64).Some(0 - (vb + ob + 8)) } }
        None => {}
      }
      x := SxX(f = f, p = p, src = src, decls = decls, fid = SX_FN, fspan = d.name_start, stk = ir::wb_new(ia, 16), fobj = fo, ftop = vb + ob, sret = so)
      mark := sb.len
      if sx_fn(sb, x, d, ia, lk, t) {
        SX_FN = SX_FN + 1
        return X86Emit.XeIr
      }
      sb.len = mark
      if sx_is_entry(src, d) { return X86Emit.XeEntry }
      X86Emit.XeSelector
    }
    SiLegacy => { X86Emit.XeUnbuilt }
  }
}

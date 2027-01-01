## selfhost::ir — the shared intermediate representation (`docs/ir.md` §3), slice 0a: INERT.
##
## One semantic lowering for four backends. This module holds the IR's data model, its printer, its
## verifier (`docs/ir.md` §5, rules V1–V10) and the builder's entry point. In slice 0a nothing is
## lowered through it: the builder answers `NotYet(construct, span)` for every function, every target
## keeps its legacy emitter, and no byte of any emitted program depends on this file. The only surfaces
## are the dev verb `alatyr ir` (D5: a CLI verb listed in `alatyr help`, never an environment switch)
## and its `--self-test`, which builds IR functions by hand, prints them, and plants one violation per
## verifier rule to prove each rule refuses what it names.
##
## Design rules this file keeps (and each later slice must keep):
##   * IR types are KERNEL types only (§3.2): `i8 i16 i32 i64 bool ptr f32 f64`. Brands, aliases,
##     generic parameters and aggregates never become an IR value; the enum `Kty` has no variant for
##     them, so V2 holds by construction and the verifier only refuses the "no type" marker.
##   * Signedness is an attribute of the VALUE (§3.8): every vreg records `s`/`u`, and every
##     signedness-dependent op spells it; V4 checks the two agree. There is no "unknown" default.
##   * Control flow is STRUCTURED (§3.5): `block`/`loop`/`if`/`unchecked` regions are opened by an op
##     and closed by `end`; `br L` leaves `block L` or restarts `loop L`.
##   * Storage is ARENA-BACKED and GROWS (no fixed capacities, unlike `src/lower/leaf_ir.al`'s 64/32/16):
##     every list is a `WBuf` that doubles into a fresh block of the arena it is handed.
##
## Strict forms (`.agents/skills/alatyr-lane/strict_forms.md`): kinds are enums decided by exhaustive
## `match`; absence is a variant (`OkNone`, `KNone`, `SgNone`, …), never a reserved number; the
## `usize` <-> pointer crossings are confined to the four accessors of the storage band, each with its
## reason.
(Arg, Arm, Decl, Expr, Param, Stmt) := ast
## The slice-1 builder, a child module (`src/ir/build.al`), imported by bare name.
(build_one, BuildOut, BuildWhy, NyWhy, nywhy_is_gap, nywhy_name, ast_op_cc) := build
## The bits of a floating-point literal (`src/ir/fdec.al`), for the builder and `.rodata`, and its self-test cases.
(fd_bits, fd_int_bits, fd_num_bits, fd_self_test) := fdec
## A module value of a float type (`src/ir/fglobal.al`): its format, its constant's bits, its data cell.
(FGlobal, fglobal_of, fglobal_is, fglobal_is_double, fglobal_bits, fglobal_cell) := fglobal
## Which types put an `f32` in memory (`src/ir/f32cell.al`); the selectors name that module themselves.
(f32_cells_plan, f32_in_type, fc_is_float) := f32cell
## Functions that never return (`src/ir/build_never.al`), for the builder.
(decl_never, fn_returns, never_end, never_named) := build_never
## The golden builds `ir --self-test` runs (`src/ir/golden.al`).
(golden_run) := golden
arg_p := ast::arg_p
arg_at := ast::arg_at
stmt_p := ast::stmt_p

## ───────────────────────────── kinds ─────────────────────────────

## The kernel type of an IR value. `KNone` is "no value" (a `store`, a `br`, a void call): it is a
## variant so that absence is explicit, and the verifier refuses it as a vreg's type (V2).
pub Kty := enum { KI8, KI16, KI32, KI64, KBool, KPtr, KF32, KF64, KNone }

## Signedness, on a value and on every op whose meaning depends on it (§3.2, §3.8).
pub Sgn := enum { SgS, SgU, SgNone }

## The arithmetic MODE (§3.4): where the checked/unchecked decision lives.
pub Mode := enum { MdWrap, MdChk, MdHw, MdNone }

## A comparison predicate.
pub Cc := enum { CcEq, CcNe, CcLt, CcLe, CcGt, CcGe, CcNone }

## The kind a trap names (§3.6). `TkNone` is "this op does not trap".
pub TrapKind := enum { TkOverflow, TkDivZero, TkDivOverflow, TkShiftRange, TkNarrow, TkBounds, TkMatchNoArm, TkUnwrap, TkRequire, TkPanic, TkNever, TkNone }

## An operand's kind. `OkFn` names a function of the same IR program by its index (a call V8 can
## check); `OkSym` names a symbol outside the program (a legacy-emitted function, a global); `OkLit`
## names a `str` literal's read-only bytes by its index in the program's literal table (`prog_lit`), the
## `addr @rodata` of `docs/ir.md` §4 (#1576).
pub OpndK := enum { OkNone, OkVReg, OkImm, OkFrame, OkSym, OkFn, OkLabel, OkLit }

## The operations (§3.4). Regions: `block`, `loop`, `if`, `unchecked` open one, `else` separates an
## `if`'s arms, `end` closes the innermost. `mov` assigns a vreg from another (vregs are variables,
## not SSA: §3.3).
pub Op := enum {
  OpConst, OpFConst, OpAddrSym, OpAddrFrame, OpFnAddr, OpMov,
  OpAdd, OpSub, OpMul, OpDiv, OpRem, OpAnd, OpOr, OpXor, OpNot, OpNeg, OpShl, OpShr, OpRotl, OpRotr,
  OpExt, OpFit, OpTrunc,
  OpCmp, OpFCmp,
  OpFAdd, OpFSub, OpFMul, OpFDiv, OpFNeg, OpIToF, OpFToI, OpFExt, OpFDemote, OpBits,
  OpLoad, OpStore, OpBSwap, OpCopy, OpZero,
  OpGep, OpBound,
  OpCall, OpCallInd, OpCallC, OpSyscall,
  OpBlock, OpLoop, OpIf, OpElse, OpUnch, OpEnd, OpBr, OpBrIf, OpSwitch, OpRet, OpTrap, OpTrapIf,
}

## A verifier rule (§5).
pub VRule := enum { V1, V2, V3, V4, V5, V6, V7, V8, V9, V10, VOk }

## ───────────────────────────── kind helpers (one exhaustive `match` each) ─────────────────────────────

## An injective small code per kind, used ONLY to compare two kinds for equality (`kty_code(a) ==
## kty_code(b)`) — never to recover a variant from a number.
kty_code := fn(k : Kty) -> u64 {
  match k { KI8 => { 1 }; KI16 => { 2 }; KI32 => { 3 }; KI64 => { 4 }; KBool => { 5 }; KPtr => { 6 }; KF32 => { 7 }; KF64 => { 8 }; KNone => { 9 } }
}
sgn_code := fn(s : Sgn) -> u64 {
  match s { SgS => { 1 }; SgU => { 2 }; SgNone => { 3 } }
}
pub kty_eq := fn(a : Kty, b : Kty) -> bool { kty_code(a) == kty_code(b) }
pub sgn_eq := fn(a : Sgn, b : Sgn) -> bool { sgn_code(a) == sgn_code(b) }

pub kty_name := fn(k : Kty) -> str {
  match k { KI8 => { "i8" }; KI16 => { "i16" }; KI32 => { "i32" }; KI64 => { "i64" }; KBool => { "bool" }; KPtr => { "ptr" }; KF32 => { "f32" }; KF64 => { "f64" }; KNone => { "void" } }
}
## The byte width a value of the kind occupies in memory (V6: always one of 1, 2, 4, 8). `KNone` has
## none; 0 is its width, and V2/V1 refuse it before a width is ever asked of it.
pub kty_bytes := fn(k : Kty) -> u64 {
  match k { KI8 => { 1 }; KI16 => { 2 }; KI32 => { 4 }; KI64 => { 8 }; KBool => { 1 }; KPtr => { 8 }; KF32 => { 4 }; KF64 => { 8 }; KNone => { 0 } }
}
pub kty_is_int := fn(k : Kty) -> bool {
  match k { KI8 | KI16 | KI32 | KI64 => { true }; KBool | KPtr | KF32 | KF64 | KNone => { false } }
}
## A NARROW integer: canonical form is a sign- or zero-extension from its width (§3.2, V3).
pub kty_is_narrow := fn(k : Kty) -> bool {
  match k { KI8 | KI16 | KI32 => { true }; KI64 | KBool | KPtr | KF32 | KF64 | KNone => { false } }
}
pub kty_is_float := fn(k : Kty) -> bool {
  match k { KF32 | KF64 => { true }; KI8 | KI16 | KI32 | KI64 | KBool | KPtr | KNone => { false } }
}
pub kty_is_none := fn(k : Kty) -> bool {
  match k { KNone => { true }; KI8 | KI16 | KI32 | KI64 | KBool | KPtr | KF32 | KF64 => { false } }
}
pub kty_is_bool := fn(k : Kty) -> bool {
  match k { KBool => { true }; KI8 | KI16 | KI32 | KI64 | KPtr | KF32 | KF64 | KNone => { false } }
}
pub kty_is_ptr := fn(k : Kty) -> bool {
  match k { KPtr => { true }; KI8 | KI16 | KI32 | KI64 | KBool | KF32 | KF64 | KNone => { false } }
}
## Is the kind a sign-carrying integer? Only integers carry `s`/`u`; every other kind carries `SgNone`.
sgn_is_none := fn(s : Sgn) -> bool {
  match s { SgNone => { true }; SgS | SgU => { false } }
}
sgn_name := fn(s : Sgn) -> str {
  match s { SgS => { "s" }; SgU => { "u" }; SgNone => { "" } }
}
mode_name := fn(m : Mode) -> str {
  match m { MdWrap => { "wrap" }; MdChk => { "chk" }; MdHw => { "hw" }; MdNone => { "" } }
}
mode_is_none := fn(m : Mode) -> bool {
  match m { MdNone => { true }; MdWrap | MdChk | MdHw => { false } }
}
pub mode_is_chk := fn(m : Mode) -> bool {
  match m { MdChk => { true }; MdWrap | MdHw | MdNone => { false } }
}
## Is `o` the quotient `div`? Of the two dividing ops only it owes the signed `MIN / -1` check: a `rem`
## of `MIN` by `-1` is `0` (Concurrency §6.1, #1398).
pub op_is_div := fn(o : Op) -> bool {
  match o {
    OpDiv => { true }
    OpConst | OpFConst | OpAddrSym | OpAddrFrame | OpFnAddr | OpMov | OpAdd | OpSub | OpMul | OpRem | OpAnd | OpOr
      | OpXor | OpNot | OpNeg | OpShl | OpShr | OpRotl | OpRotr | OpExt | OpFit | OpTrunc | OpCmp | OpFCmp | OpFAdd
      | OpFSub | OpFMul | OpFDiv | OpFNeg | OpIToF | OpFToI | OpFExt | OpFDemote | OpBits | OpLoad | OpStore | OpBSwap
      | OpCopy | OpZero | OpGep | OpBound | OpCall | OpCallInd | OpCallC | OpSyscall | OpBlock | OpLoop | OpIf | OpElse
      | OpUnch | OpEnd | OpBr | OpBrIf | OpSwitch | OpRet | OpTrap | OpTrapIf => { false }
  }
}
## Does `o` read or write memory at its `a` operand, a `load` or a `store`?
pub op_is_access := fn(o : Op) -> bool {
  match o {
    OpLoad | OpStore => { true }
    OpConst | OpFConst | OpAddrSym | OpAddrFrame | OpFnAddr | OpMov | OpAdd | OpSub | OpMul | OpDiv | OpRem | OpAnd
      | OpOr | OpXor | OpNot | OpNeg | OpShl | OpShr | OpRotl | OpRotr | OpExt | OpFit | OpTrunc | OpCmp | OpFCmp
      | OpFAdd | OpFSub | OpFMul | OpFDiv | OpFNeg | OpIToF | OpFToI | OpFExt | OpFDemote | OpBits | OpBSwap
      | OpCopy | OpZero | OpGep | OpBound | OpCall | OpCallInd | OpCallC | OpSyscall | OpBlock | OpLoop | OpIf | OpElse
      | OpUnch | OpEnd | OpBr | OpBrIf | OpSwitch | OpRet | OpTrap | OpTrapIf => { false }
  }
}
mode_is_hw := fn(m : Mode) -> bool {
  match m { MdHw => { true }; MdWrap | MdChk | MdNone => { false } }
}
mode_is_wrap := fn(m : Mode) -> bool {
  match m { MdWrap => { true }; MdChk | MdHw | MdNone => { false } }
}
## A predicate prints as its operator (`cmp.<.s`), so the IR text reads like the source it came from.
cc_name := fn(c : Cc) -> str {
  match c { CcEq => { "==" }; CcNe => { "!=" }; CcLt => { "<" }; CcLe => { "<=" }; CcGt => { ">" }; CcGe => { ">=" }; CcNone => { "?" } }
}
## An ORDERING predicate depends on signedness; equality does not (§3.4 `cmp … ·s/u`).
cc_is_ordering := fn(c : Cc) -> bool {
  match c { CcLt | CcLe | CcGt | CcGe => { true }; CcEq | CcNe | CcNone => { false } }
}
cc_is_none := fn(c : Cc) -> bool {
  match c { CcNone => { true }; CcEq | CcNe | CcLt | CcLe | CcGt | CcGe => { false } }
}
pub trap_name := fn(t : TrapKind) -> str {
  match t {
    TkOverflow => { "overflow" }; TkDivZero => { "div_zero" }; TkDivOverflow => { "div_overflow" }
    TkShiftRange => { "shift_range" }; TkNarrow => { "narrow" }; TkBounds => { "bounds" }
    TkMatchNoArm => { "match_no_arm" }; TkUnwrap => { "unwrap" }; TkRequire => { "require" }
    TkPanic => { "panic" }; TkNever => { "never" }; TkNone => { "" }
  }
}
trap_is_none := fn(t : TrapKind) -> bool {
  match t {
    TkNone => { true }
    TkOverflow | TkDivZero | TkDivOverflow | TkShiftRange | TkNarrow | TkBounds | TkMatchNoArm | TkUnwrap | TkRequire | TkPanic | TkNever => { false }
  }
}
## Whether this `syscall` is one of the two a `panic` makes: it carries the panic's trap kind. Its number
## operand is x86_64's (`write` with three arguments, `exit` with one), so another target's selector supplies
## its own; a `syscall` the program wrote carries no kind, and its number is the program's.
pub i_panic_call := fn(ip : ptr(mut IrInst)) -> bool { not trap_is_none(i_tk(ip)) }
pub vrule_name := fn(r : VRule) -> str {
  match r { V1 => { "V1" }; V2 => { "V2" }; V3 => { "V3" }; V4 => { "V4" }; V5 => { "V5" }; V6 => { "V6" }; V7 => { "V7" }; V8 => { "V8" }; V9 => { "V9" }; V10 => { "V10" }; VOk => { "ok" } }
}
vrule_code := fn(r : VRule) -> u64 {
  match r { V1 => { 1 }; V2 => { 2 }; V3 => { 3 }; V4 => { 4 }; V5 => { 5 }; V6 => { 6 }; V7 => { 7 }; V8 => { 8 }; V9 => { 9 }; V10 => { 10 }; VOk => { 0 } }
}
pub vrule_is_ok := fn(r : VRule) -> bool {
  match r { VOk => { true }; V1 | V2 | V3 | V4 | V5 | V6 | V7 | V8 | V9 | V10 => { false } }
}
opndk_is_vreg := fn(k : OpndK) -> bool {
  match k { OkVReg => { true }; OkNone | OkImm | OkFrame | OkSym | OkFn | OkLabel | OkLit => { false } }
}
opndk_is_none := fn(k : OpndK) -> bool {
  match k { OkNone => { true }; OkVReg | OkImm | OkFrame | OkSym | OkFn | OkLabel | OkLit => { false } }
}
pub opndk_is_frame := fn(k : OpndK) -> bool {
  match k { OkFrame => { true }; OkNone | OkVReg | OkImm | OkSym | OkFn | OkLabel | OkLit => { false } }
}
opndk_is_fn := fn(k : OpndK) -> bool {
  match k { OkFn => { true }; OkNone | OkVReg | OkImm | OkFrame | OkSym | OkLabel | OkLit => { false } }
}

opndk_is_sym := fn(k : OpndK) -> bool {
  match k { OkSym => { true }; OkNone | OkVReg | OkImm | OkFrame | OkFn | OkLabel | OkLit => { false } }
}

## The textual mnemonic of an op.
pub op_name := fn(o : Op) -> str {
  match o {
    OpConst => { "const" }; OpFConst => { "fconst" }; OpAddrSym => { "addr" }; OpAddrFrame => { "addr" }
    OpFnAddr => { "fnaddr" }; OpMov => { "mov" }
    OpAdd => { "add" }; OpSub => { "sub" }; OpMul => { "mul" }; OpDiv => { "div" }; OpRem => { "rem" }
    OpAnd => { "and" }; OpOr => { "or" }; OpXor => { "xor" }; OpNot => { "not" }; OpNeg => { "neg" }
    OpShl => { "shl" }; OpShr => { "shr" }; OpRotl => { "rotl" }; OpRotr => { "rotr" }
    OpExt => { "ext" }; OpFit => { "fit" }; OpTrunc => { "trunc" }
    OpCmp => { "cmp" }; OpFCmp => { "fcmp" }
    OpFAdd => { "fadd" }; OpFSub => { "fsub" }; OpFMul => { "fmul" }; OpFDiv => { "fdiv" }; OpFNeg => { "fneg" }
    OpIToF => { "itof" }; OpFToI => { "ftoi" }; OpFExt => { "fext" }; OpFDemote => { "fdemote" }; OpBits => { "bits" }
    OpLoad => { "load" }; OpStore => { "store" }; OpBSwap => { "bswap" }; OpCopy => { "copy" }; OpZero => { "zero" }
    OpGep => { "gep" }; OpBound => { "bound" }
    OpCall => { "call" }; OpCallInd => { "call_ind" }; OpCallC => { "call_c" }; OpSyscall => { "syscall" }
    OpBlock => { "block" }; OpLoop => { "loop" }; OpIf => { "if" }; OpElse => { "else" }; OpUnch => { "unchecked" }
    OpEnd => { "end" }; OpBr => { "br" }; OpBrIf => { "br_if" }; OpSwitch => { "switch" }; OpRet => { "ret" }
    OpTrap => { "trap" }; OpTrapIf => { "trap_if" }
  }
}

## The CLASS of an op, which is what the verifier and the printer decide on. One exhaustive `match`
## classifies every op once; each rule then matches on the class instead of re-listing forty ops.
pub OpClass := enum {
  ClConst,     ## const, fconst: dst ← immediate
  ClAddr,      ## addr @sym, addr $k, fnaddr: dst ptr
  ClMov,       ## dst ← a, same type
  ClIntBin,    ## add sub mul div rem and or xor shl shr rotl rotr: dst ← a op b, integer
  ClIntUn,     ## not neg: dst ← op a, integer
  ClWidth,     ## ext fit: dst:ty ← a:from, integer
  ClTrunc,     ## trunc: dst bool ← a integer
  ClCmp,       ## cmp: dst bool ← a cc b
  ClFCmp,      ## fcmp: dst bool ← a cc b, float
  ClFBin,      ## fadd fsub fmul fdiv
  ClFUn,       ## fneg
  ClConv,      ## itof ftoi fext fdemote bits: dst:ty ← a:from
  ClLoad,      ## load
  ClStore,     ## store
  ClBSwap,     ## bswap
  ClMem,       ## copy zero
  ClGep,       ## gep
  ClBound,     ## bound (traps)
  ClCall,      ## call call_ind call_c syscall
  ClOpen,      ## block loop if unchecked
  ClElse,      ## else
  ClEnd,       ## end
  ClBr,        ## br br_if
  ClSwitch,    ## switch
  ClRet,       ## ret
  ClTrap,      ## trap trap_if
}
pub op_class := fn(o : Op) -> OpClass {
  match o {
    OpConst | OpFConst => { OpClass.ClConst }
    OpAddrSym | OpAddrFrame | OpFnAddr => { OpClass.ClAddr }
    OpMov => { OpClass.ClMov }
    OpAdd | OpSub | OpMul | OpDiv | OpRem | OpAnd | OpOr | OpXor | OpShl | OpShr | OpRotl | OpRotr => { OpClass.ClIntBin }
    OpNot | OpNeg => { OpClass.ClIntUn }
    OpExt | OpFit => { OpClass.ClWidth }
    OpTrunc => { OpClass.ClTrunc }
    OpCmp => { OpClass.ClCmp }
    OpFCmp => { OpClass.ClFCmp }
    OpFAdd | OpFSub | OpFMul | OpFDiv => { OpClass.ClFBin }
    OpFNeg => { OpClass.ClFUn }
    OpIToF | OpFToI | OpFExt | OpFDemote | OpBits => { OpClass.ClConv }
    OpLoad => { OpClass.ClLoad }
    OpStore => { OpClass.ClStore }
    OpBSwap => { OpClass.ClBSwap }
    OpCopy | OpZero => { OpClass.ClMem }
    OpGep => { OpClass.ClGep }
    OpBound => { OpClass.ClBound }
    OpCall | OpCallInd | OpCallC | OpSyscall => { OpClass.ClCall }
    OpBlock | OpLoop | OpIf | OpUnch => { OpClass.ClOpen }
    OpElse => { OpClass.ClElse }
    OpEnd => { OpClass.ClEnd }
    OpBr | OpBrIf => { OpClass.ClBr }
    OpSwitch => { OpClass.ClSwitch }
    OpRet => { OpClass.ClRet }
    OpTrap | OpTrapIf => { OpClass.ClTrap }
  }
}

## Does the op's meaning depend on signedness (§3.2: "Division, remainder, right shift, ordering
## compares, overflow checks, extension and int↔float conversion each spell `s` or `u`")? The compare
## and the checked-arithmetic cases also depend on the instruction's predicate/mode and are decided by
## the verifier beside this answer.
op_needs_sign := fn(o : Op) -> bool {
  match o {
    OpDiv | OpRem | OpShr | OpExt | OpFit | OpIToF | OpFToI => { true }
    OpConst | OpFConst | OpAddrSym | OpAddrFrame | OpFnAddr | OpMov | OpAdd | OpSub | OpMul | OpAnd | OpOr | OpXor
      | OpNot | OpNeg | OpShl | OpRotl | OpRotr | OpTrunc | OpCmp | OpFCmp | OpFAdd | OpFSub | OpFMul | OpFDiv
      | OpFNeg | OpFExt | OpFDemote | OpBits | OpLoad | OpStore | OpBSwap | OpCopy | OpZero | OpGep | OpBound
      | OpCall | OpCallInd | OpCallC | OpSyscall | OpBlock | OpLoop | OpIf | OpElse | OpUnch | OpEnd | OpBr
      | OpBrIf | OpSwitch | OpRet | OpTrap | OpTrapIf => { false }
  }
}
## Arithmetic whose OVERFLOW is the op's business: the ops a mode applies to (§3.4).
op_has_mode := fn(o : Op) -> bool {
  match o {
    OpAdd | OpSub | OpMul | OpDiv | OpRem | OpNeg | OpShl | OpShr | OpFToI => { true }
    OpConst | OpFConst | OpAddrSym | OpAddrFrame | OpFnAddr | OpMov | OpAnd | OpOr | OpXor | OpNot | OpRotl
      | OpRotr | OpExt | OpFit | OpTrunc | OpCmp | OpFCmp | OpFAdd | OpFSub | OpFMul | OpFDiv | OpFNeg | OpIToF
      | OpFExt | OpFDemote | OpBits | OpLoad | OpStore | OpBSwap | OpCopy | OpZero | OpGep | OpBound | OpCall
      | OpCallInd | OpCallC | OpSyscall | OpBlock | OpLoop | OpIf | OpElse | OpUnch | OpEnd | OpBr | OpBrIf
      | OpSwitch | OpRet | OpTrap | OpTrapIf => { false }
  }
}
## V3 — the ops whose result is canonical for a narrow type by construction: bitwise ops over canonical
## operands, a `load` (its extension comes from the type's sign), an in-range `const`, and the width
## ops themselves. A `call` result is canonical by the convention every selector keeps, and a `mov`
## copies a canonical value. `bswap T` (slice 3e) reverses the low `T`-width bytes and every selector
## canonicalizes its result at `T` — that is the op's definition; so does `bits`, an `f32` read as a narrow
## integer. Everything else that produces a narrow
## type must go through `ext`/`fit`.
op_keeps_canonical := fn(o : Op) -> bool {
  match o {
    OpAnd | OpOr | OpXor | OpLoad | OpConst | OpExt | OpFit | OpMov | OpCall | OpCallInd | OpCallC | OpBSwap | OpBits => { true }
    OpFConst | OpAddrSym | OpAddrFrame | OpFnAddr | OpAdd | OpSub | OpMul | OpDiv | OpRem | OpNot | OpNeg | OpShl
      | OpShr | OpRotl | OpRotr | OpTrunc | OpCmp | OpFCmp | OpFAdd | OpFSub | OpFMul | OpFDiv | OpFNeg | OpIToF
      | OpFToI | OpFExt | OpFDemote | OpStore | OpCopy | OpZero | OpGep | OpBound | OpSyscall
      | OpBlock | OpLoop | OpIf | OpElse | OpUnch | OpEnd | OpBr | OpBrIf | OpSwitch | OpRet | OpTrap | OpTrapIf => { false }
  }
}
## A TERMINATOR ends a sequence: nothing may follow it before the region's `else`/`end` (V7). A `switch`
## always transfers control (its `default` is mandatory), so it terminates too.
op_is_terminator := fn(o : Op) -> bool {
  match o {
    OpBr | OpRet | OpTrap | OpSwitch => { true }
    OpConst | OpFConst | OpAddrSym | OpAddrFrame | OpFnAddr | OpMov | OpAdd | OpSub | OpMul | OpDiv | OpRem
      | OpAnd | OpOr | OpXor | OpNot | OpNeg | OpShl | OpShr | OpRotl | OpRotr | OpExt | OpFit | OpTrunc | OpCmp
      | OpFCmp | OpFAdd | OpFSub | OpFMul | OpFDiv | OpFNeg | OpIToF | OpFToI | OpFExt | OpFDemote | OpBits
      | OpLoad | OpStore | OpBSwap | OpCopy | OpZero | OpGep | OpBound | OpCall | OpCallInd | OpCallC | OpSyscall
      | OpBlock | OpLoop | OpIf | OpElse | OpUnch | OpEnd | OpBrIf | OpTrapIf => { false }
  }
}
## The call of an `@extern` declaration, by the target's C ABI.
op_is_call_c := fn(o : Op) -> bool {
  match o {
    OpCallC => { true }
    OpConst | OpFConst | OpAddrSym | OpAddrFrame | OpFnAddr | OpMov | OpAdd | OpSub | OpMul | OpDiv | OpRem
      | OpAnd | OpOr | OpXor | OpNot | OpNeg | OpShl | OpShr | OpRotl | OpRotr | OpExt | OpFit | OpTrunc | OpCmp
      | OpFCmp | OpFAdd | OpFSub | OpFMul | OpFDiv | OpFNeg | OpIToF | OpFToI | OpFExt | OpFDemote | OpBits
      | OpLoad | OpStore | OpBSwap | OpCopy | OpZero | OpGep | OpBound | OpCall | OpCallInd | OpSyscall | OpBlock
      | OpLoop | OpIf | OpElse | OpUnch | OpEnd | OpBr | OpBrIf | OpSwitch | OpRet | OpTrap | OpTrapIf => { false }
  }
}
## The region an opening op creates.
pub RegionK := enum { RkBlock, RkLoop, RkIf, RkUnch, RkNone }
op_region := fn(o : Op) -> RegionK {
  match o {
    OpBlock => { RegionK.RkBlock }; OpLoop => { RegionK.RkLoop }; OpIf => { RegionK.RkIf }; OpUnch => { RegionK.RkUnch }
    OpConst | OpFConst | OpAddrSym | OpAddrFrame | OpFnAddr | OpMov | OpAdd | OpSub | OpMul | OpDiv | OpRem
      | OpAnd | OpOr | OpXor | OpNot | OpNeg | OpShl | OpShr | OpRotl | OpRotr | OpExt | OpFit | OpTrunc | OpCmp
      | OpFCmp | OpFAdd | OpFSub | OpFMul | OpFDiv | OpFNeg | OpIToF | OpFToI | OpFExt | OpFDemote | OpBits
      | OpLoad | OpStore | OpBSwap | OpCopy | OpZero | OpGep | OpBound | OpCall | OpCallInd | OpCallC | OpSyscall
      | OpElse | OpEnd | OpBr | OpBrIf | OpSwitch | OpRet | OpTrap | OpTrapIf => { RegionK.RkNone }
  }
}
region_has_label := fn(r : RegionK) -> bool {
  match r { RkBlock | RkLoop => { true }; RkIf | RkUnch | RkNone => { false } }
}
region_is_if := fn(r : RegionK) -> bool {
  match r { RkIf => { true }; RkBlock | RkLoop | RkUnch | RkNone => { false } }
}
region_is_loop := fn(r : RegionK) -> bool {
  match r { RkLoop => { true }; RkBlock | RkIf | RkUnch | RkNone => { false } }
}
region_is_unch := fn(r : RegionK) -> bool {
  match r { RkUnch => { true }; RkBlock | RkLoop | RkIf | RkNone => { false } }
}
region_code := fn(r : RegionK) -> u64 {
  match r { RkBlock => { 1 }; RkLoop => { 2 }; RkIf => { 3 }; RkUnch => { 4 }; RkNone => { 5 } }
}


## ───────────────────────────── handles ─────────────────────────────

## Every handle the IR hands out is a BRAND of the arena index it is (Types §4.2): a vreg, a label, a
## frame object and a function of the program cannot be passed for one another without a visible
## conversion.
pub VRegId := brand(usize)
pub LabelId := brand(usize)
pub FrameId := brand(usize)
pub FnId := brand(usize)
pub SymId := brand(usize)
## A byte offset inside a memory object (a field's place, `docs/ir.md` §3.2) — never a word count or a
## slot index (#167: a word offset used as a byte offset). It becomes an instruction's `off` only
## through `byte_off_imm`.
pub ByteOff := brand(usize)
pub byte_off_imm := fn(o : ByteOff) -> i64 { i64(usize(o)) }
## A monomorphization instance's identity, as sema interns it (docs/ir-slice-1.md §8.2). It is the
## record table's SECOND key word: a generic body's node has one record per instance, and the
## instance is named by this brand, not by the node's address. `None` (the generic pass, or a
## non-generic body) is the one non-instance key word. There is no reserved id 0 and no sentinel:
## the stored word is `usize(id) + 1`, and 0 means "not an instance".
pub InstId := brand(usize)
## A comptime-for ITERATION's identity (docs/ir-slice-1.md §8.4, step e4). Inside one instance a node of
## a `comptime for` body has a different type per iteration (`v.(f)`, `f.type`, a pack element), so the
## record table's THIRD key word names the iteration path: the iteration `k` of the loop statement at an
## address, reached from a parent path (an enclosing iteration, or none), and — for a pack — the call
## whose trailing arguments the loop walks (each call site expands the body again), named by its first
## pack argument's node. Interned by content
## (`iter_intern`); `None` is "not inside an iteration". The stored word is `usize(id) + 1`, as for
## `InstId`: there is no reserved id and no sentinel.
pub IterId := brand(usize)

## ───────────────────────────── storage: a growing word buffer ─────────────────────────────

## A list of words that GROWS: when full it doubles into a fresh block of the arena it is handed and
## copies itself (the old block is simply abandoned — arenas are reclaimed at process exit). There is
## no capacity a program can exceed short of the arena itself, which panics loudly (`rt::bump`).
pub WBuf := struct { data : ptr(mut u8), len : usize, cap : usize }

## The `usize` <-> pointer crossings of this module live in this band and in the record accessors below.
## unchecked-ok: `rt::bump` returns the fresh block's address as a usize (the arena's handle currency); this is that block.
bump_ptr := fn(in out a : rt::Arena, n : usize) -> ptr(mut u8) { unchecked bitcast(ptr(mut u8), rt::bump(a, n)) }
## The address of word `i` of a block. Pointer arithmetic on a `ptr(mut u8)` is unchecked by type.
word_at := fn(d : ptr(mut u8), i : usize) -> ptr(mut usize) {
  ## unchecked-ok: every WBuf block is 8-byte-aligned arena memory of `cap` words, and every caller passes `i < cap`.
  unchecked bitcast(ptr(mut usize), d + i * 8)
}
## unchecked-ok: a record pointer is stored in a WBuf word; this is the only way in, and each `*_ptr` accessor below the only way out.
ptr_word := fn(p : ptr(mut u8)) -> usize { unchecked bitcast(usize, p) }

pub wb_new := fn(in out a : rt::Arena, cap : usize) -> ptr(mut WBuf) {
  hp := bump_ptr(a, 24)
  ## unchecked-ok: a fresh 24-byte arena block is exactly one `WBuf` record.
  w : ptr(mut WBuf) = unchecked bitcast(ptr(mut WBuf), hp)
  mut c := cap
  if c == 0 { c = 8 }
  d := bump_ptr(a, c * 8)
  nw := WBuf(data = d, len = 0, cap = c)
  deref(w) = nw
  w
}
pub wb_len := fn(w : ptr(mut WBuf)) -> usize { wv : WBuf = deref(w); wv.len }
pub wb_get := fn(w : ptr(mut WBuf), i : usize) -> usize {
  wv : WBuf = deref(w)
  if i >= wv.len { panic("selfhost: ir — WBuf read past its length") }
  deref(word_at(wv.data, i))
}
## Append `x`, doubling the block when it is full. Returns the new element's index.
pub wb_push := fn(w : ptr(mut WBuf), in out a : rt::Arena, x : usize) -> usize {
  wv : WBuf = deref(w)
  n := wv.len
  mut d := wv.data
  if n >= wv.cap {
    nc := wv.cap * 2
    nd := bump_ptr(a, nc * 8)
    mut k : usize = 0
    while k < n {
      deref(word_at(nd, k)) = deref(word_at(d, k))
      k = k + 1
    }
    d = nd
    deref(w).data = nd
    deref(w).cap = nc
  }
  deref(word_at(d, n)) = x
  deref(w).len = n + 1
  n
}

## Drop the last element (a selector's region stack). Answers false on an empty buffer.
pub wb_pop := fn(w : ptr(mut WBuf)) -> bool {
  n := wb_len(w)
  if n == 0 { return false }
  deref(w).len = n - 1
  true
}
## Replace element `i`. Answers false when `i` is past the length.
pub wb_set := fn(w : ptr(mut WBuf), i : usize, x : usize) -> bool {
  wv : WBuf = deref(w)
  if i >= wv.len { return false }
  deref(word_at(wv.data, i)) = x
  true
}
## Replace the last element. Answers false on an empty buffer.
pub wb_set_top := fn(w : ptr(mut WBuf), x : usize) -> bool {
  wv : WBuf = deref(w)
  if wv.len == 0 { return false }
  deref(word_at(wv.data, wv.len - 1)) = x
  true
}

## ───────────────────────────── the IR records ─────────────────────────────
##
## Every record is read back by COPYING it into an annotated local first (`it : IrInst = deref(ip)`), and
## every enum field is read from that local by a one-line accessor whose call is then the `match`
## scrutinee. That is not style: reading an enum-typed field straight through a pointer
## (`deref(p).op`) answers the wrong variant or SIGSEGVs on x86_64 today, on `main` and on the frozen
## seed alike (#792). For the same reason no record carries an `Option(u64)` field (measured to read a
## neighbouring word, #792) or a payload-carrying enum field (reads 0, #792): an absent span is
## `has_span = false`, an absent operand is the kind `OkNone`. Convert both when #792 is fixed and the
## seed is promoted.

## One vreg's declared type (V1: "every vreg has one IR type"). Signedness lives on the value (§3.8).
pub VInfo := struct { ty : Kty, sg : Sgn }

## One frame object (§3.3): per-function memory with a size and an alignment.
pub Frame := struct { size : usize, align : usize }

## An operand, as a value handed to the instruction builders: its kind and its payload word.
##
## Throughout this file a call whose result is an enum, an `Option` or a struct is bound to an annotated
## local before it is passed on, and a call never receives two such results as arguments: the x86_64
## lowering reserves too small an aggregate-argument pool for a call with two enum-valued call
## arguments and aborts the build ("aggregate-value call-arg temp pool overflow"; measured on the seed
## with `put_ty(sb, fn_ret_ty(f), fn_ret_sg(f))`, the #772 family).
pub Opnd := struct { k : OpndK, v : i64 }

## One instruction. Operands are (kind, value) pairs; an absent operand is `OkNone`. `ty`/`sg` are the
## type the op works at (the result type, the stored value's type for `store`, the operand type for
## `cmp`); `from`/`fsg` are the source type of a width or conversion op. `pool`/`n` address a run of the
## function's operand pool (call arguments; `switch` key/label pairs). `lbl` is a region's or a
## branch's label; `off` a memory offset or a `gep` stride. `has_span`/`span` locate the construct that
## owns the op (V9). `proven` marks a `wrap` op the builder proved cannot overflow (a range `for` step
## after its bound test, §4) — the one way a `wrap` op may appear outside an `unchecked` region (V10).
pub IrInst := struct {
  op : Op, ty : Kty, sg : Sgn, md : Mode, cc : Cc, tk : TrapKind,
  dk : OpndK, dv : i64,
  ak : OpndK, av : i64,
  bk : OpndK, bv : i64,
  from : Kty, fsg : Sgn,
  off : i64, n : usize, pool : usize, lbl : usize,
  has_span : bool, span : usize, proven : bool,
}

## One function. Parameters are vregs `%0 .. %(nparams-1)`. `name_p`/`name_n` name it; `has_ret` with
## `ret_ty`/`ret_sg` is its result. `vregs`, `frames` and `insts` hold record pointers; `pool` holds
## plain words (vreg ids, switch keys, label ids).
pub IrFn := struct {
  name_p : ptr(u8), name_n : usize,
  nparams : usize, has_ret : bool, ret_ty : Kty, ret_sg : Sgn,
  ## Slice 3d: `ret_words` > 0 is an AGGREGATE result of that many words (`ret_ty` is then `ptr`): `ret`
  ## carries the ADDRESS of the value and each selector returns its words in the target's result
  ## registers — the convention every legacy emitter uses for a struct result of up to two words.
  ret_words : usize,
  vregs : ptr(mut WBuf), frames : ptr(mut WBuf), insts : ptr(mut WBuf), pool : ptr(mut WBuf),
  nlabels : usize,
  ## #1723: the builder laid out an enum with a niche-folded `Option(ptr(T))` component (`fn_folded_comp`).
  folded_comp : bool,
  ## #1723: the builder read an aggregate whole through `deref(p)` (`fn_deref_whole`).
  deref_whole : bool,
  ## IR-39 (#1786): the builder reached a struct with an array or aggregate field through a pointer or
  ## as a parameter (`fn_agg_field`).
  agg_field : bool,
  ## #1992: whether the function steps a run of struct, enum or view elements, and whether a view of such a
  ## run enters or leaves it (`build::views`); both together make it `agg_field`.
  view_step : bool, view_cross : bool,
  ## #1992: the builder laid out a type that holds an `f32` (`fn_has_float`).
  f32_cell : bool,
  ## #1962: the builder bound a scalar `out` / `in out` parameter to the caller's address
  ## (`fn_place_scalar`), or passed a scalar place's address to such a parameter of a callee
  ## (`ir__build::ib_scalar_place_arg`); the legacy wasm caller and callee pass the value instead (#1692).
  place_scalar : bool,
  ## #2000: the builder received a BYTE-tier struct parameter by copying the caller's §6.1 image
  ## (`fn_byte_param`).
  byte_param : bool,
  ## #1992: whether the function holds an array or a view of slices of scalars or of `str`, and whether an address
  ## of something wider than a scalar leaves it (`fn_slice_escapes`).
  slice_run : bool, place_out : bool,
  ## #2531: a generic instance calls a function value that answers a struct or an enum (`fn_ind_agg`).
  ind_agg : bool,
}

## A program: its functions, in order (an `OkFn` operand is an index into `fns`), and the symbols its
## `OkSym` operands name — a function or a global outside the program, identified by its declaration.
## `syms` holds three words per symbol: the declaration's index, its name's address and its length.
## `lits` holds three words per `str` literal an `OkLit` operand names: the address of its DECODED bytes
## (the builder decodes the source escapes once, `lower_layout::str_lit_byte`), their count, and the
## parser's label of the literal.
## `isyms` holds eight words per symbol that names a GENERIC INSTANCE (IR-40, #1786): the symbol's id,
## the source the spans below are offsets into, and the (start, length) of its first three type
## arguments as the call wrote them (a length 0 where the callee has fewer). A selector names the instance
## by the mangling its legacy emitter defines it under, or declines the call (`sym_targs`).
pub IrProg := struct { fns : ptr(mut WBuf), syms : ptr(mut WBuf), lits : ptr(mut WBuf), isyms : ptr(mut WBuf) }
## The written type arguments of a generic instance symbol, as spans into the program source.
pub IrTArgs := struct { ts : usize, tl : usize, ts2 : usize, tl2 : usize, ts3 : usize, tl3 : usize }

## ── the way back out of a WBuf word: one accessor per record type ──
## unchecked-ok: `fn_ptr` reads back a word `prog_add` pushed from a `ptr(mut IrFn)`.
fn_ptr := fn(w : usize) -> ptr(mut IrFn) { unchecked bitcast(ptr(mut IrFn), w) }
## unchecked-ok: `inst_ptr` reads back a word `emit` pushed from a `ptr(mut IrInst)`.
inst_ptr := fn(w : usize) -> ptr(mut IrInst) { unchecked bitcast(ptr(mut IrInst), w) }
## unchecked-ok: `vinfo_ptr` reads back a word `new_vreg` pushed from a `ptr(mut VInfo)`.
vinfo_ptr := fn(w : usize) -> ptr(mut VInfo) { unchecked bitcast(ptr(mut VInfo), w) }
## unchecked-ok: `frame_ptr` reads back a word `new_frame` pushed from a `ptr(mut Frame)`.
frame_ptr := fn(w : usize) -> ptr(mut Frame) { unchecked bitcast(ptr(mut Frame), w) }

pub prog_new := fn(in out a : rt::Arena) -> IrProg {
  fw := wb_new(a, 8)
  sw := wb_new(a, 24)
  lw := wb_new(a, 8)
  iw := wb_new(a, 8)
  IrProg(fns = fw, syms = sw, lits = lw, isyms = iw)
}
## A `str` literal whose `n` decoded bytes sit at `b`, as the operand `addr` names it by (#1576).
## `lbl` is the parser's label of the literal, unique in the program (the wasm selector places the bytes
## by it, where the legacy emitter places a print literal's).
pub prog_lit := fn(p : IrProg, in out a : rt::Arena, b : ptr(u8), n : usize, lbl : usize) -> Opnd {
  k := wb_len(p.lits) / 3
  ## unchecked-ok: a literal's byte address is kept as its WBuf word; `lit_bytes` is the only way back.
  k1 := wb_push(p.lits, a, unchecked bitcast(usize, b))
  k2 := wb_push(p.lits, a, n)
  k3 := wb_push(p.lits, a, lbl)
  Opnd(k = OpndK.OkLit, v = i64(k))
}
## The decoded bytes of literal `k` (an `OkLit` operand's value), for a selector to emit.
pub lit_bytes := fn(p : IrProg, k : usize) -> str {
  ## unchecked-ok: the word `prog_lit` stored from the literal's byte address.
  bq : ptr(u8) = unchecked bitcast(ptr(u8), wb_get(p.lits, k * 3))
  str_at(bq, wb_get(p.lits, k * 3 + 1))
}
## The parser's label of literal `k`.
pub lit_label := fn(p : IrProg, k : usize) -> usize { wb_get(p.lits, k * 3 + 2) }
pub prog_nlits := fn(p : IrProg) -> usize { wb_len(p.lits) / 3 }
## Literal `k`'s bytes as assembler `.byte` lines, sixteen to a line (the three assembly selectors' one
## spelling of a literal's data; its label and section are theirs).
pub put_lit_data := fn(in out sb : rt::StrBuf, p : IrProg, k : usize) {
  s := lit_bytes(p, k)
  bs := bytes(s)
  mut i : usize = 0
  while i < s.len {
    if i % 16 == 0 { put(sb, "  .byte ") } else { put(sb, ", ") }
    put_u(sb, usize(bs[i]))
    if i % 16 == 15 or i + 1 == s.len { put(sb, "\n") }
    i = i + 1
  }
}
pub opndk_is_lit := fn(k : OpndK) -> bool {
  match k { OkLit => { true }; OkNone | OkVReg | OkImm | OkFrame | OkSym | OkFn | OkLabel => { false } }
}
## The symbol of declaration `decl` named `[name_p, name_p+name_n)`, added on first use.
pub prog_sym := fn(p : IrProg, in out a : rt::Arena, decl : usize, name_p : ptr(u8), name_n : usize) -> SymId {
  n := wb_len(p.syms) / 3
  mut i : usize = 0
  while i < n {
    if wb_get(p.syms, i * 3) == decl and not sym_is_inst(p, i) { return SymId(i) }
    i = i + 1
  }
  prog_sym_add(p, a, decl, name_p, name_n)
}
prog_sym_add := fn(p : IrProg, in out a : rt::Arena, decl : usize, name_p : ptr(u8), name_n : usize) -> SymId {
  n := wb_len(p.syms) / 3
  k1 := wb_push(p.syms, a, decl)
  ## unchecked-ok: a symbol's name address is kept as its WBuf word; `sym_name` is the only way back.
  k2 := wb_push(p.syms, a, unchecked bitcast(usize, name_p))
  k3 := wb_push(p.syms, a, name_n)
  SymId(n)
}
## The symbol of the instance of generic declaration `decl` at the written type arguments `t` (spans
## into `src`), added on first use (IR-40, #1786). It never shares a symbol with `prog_sym`'s plain one.
pub prog_inst_sym := fn(p : IrProg, in out a : rt::Arena, decl : usize, name_p : ptr(u8), name_n : usize, src : ptr(u8), t : IrTArgs) -> SymId {
  k := wb_len(p.isyms) / 8
  mut j : usize = 0
  while j < k {
    b := j * 8
    s := wb_get(p.isyms, b)
    same1 := wb_get(p.isyms, b + 2) == t.ts and wb_get(p.isyms, b + 3) == t.tl
    same2 := wb_get(p.isyms, b + 4) == t.ts2 and wb_get(p.isyms, b + 5) == t.tl2
    same3 := wb_get(p.isyms, b + 6) == t.ts3 and wb_get(p.isyms, b + 7) == t.tl3
    if wb_get(p.syms, s * 3) == decl and same1 and same2 and same3 { return SymId(s) }
    j = j + 1
  }
  sid := prog_sym_add(p, a, decl, name_p, name_n)
  k0 := wb_push(p.isyms, a, usize(sid))
  ## unchecked-ok: the source address is kept as its WBuf word; `sym_put_targs` is the only way back.
  k1 := wb_push(p.isyms, a, unchecked bitcast(usize, src))
  k2 := wb_push(p.isyms, a, t.ts)
  k3 := wb_push(p.isyms, a, t.tl)
  k4 := wb_push(p.isyms, a, t.ts2)
  k5 := wb_push(p.isyms, a, t.tl2)
  k6 := wb_push(p.isyms, a, t.ts3)
  k7 := wb_push(p.isyms, a, t.tl3)
  sid
}
## Whether symbol `s` names a generic instance.
sym_is_inst := fn(p : IrProg, s : usize) -> bool {
  k := wb_len(p.isyms) / 8
  mut j : usize = 0
  while j < k {
    if wb_get(p.isyms, j * 8) == s { return true }
    j = j + 1
  }
  false
}
## Whether operand `(k, v)` is a symbol that names a generic instance: the question a selector asks before
## it names a call's callee by its declaration's plain label (IR-40, #1786).
pub opnd_is_inst_sym := fn(p : IrProg, k : OpndK, v : i64) -> bool {
  match k { OkSym => { sym_is_inst(p, usize(v)) }; OkNone | OkVReg | OkImm | OkFrame | OkFn | OkLabel | OkLit => { false } }
}
## The written type arguments of symbol `s` when it names a generic instance; `None` for a plain one.
## Every selector asks this before it names a call's callee by its declaration alone.
pub sym_targs := fn(p : IrProg, s : SymId) -> Option(IrTArgs) {
  k := wb_len(p.isyms) / 8
  mut j : usize = 0
  while j < k {
    b := j * 8
    if wb_get(p.isyms, b) == usize(s) {
      return Option(IrTArgs).Some(IrTArgs(ts = wb_get(p.isyms, b + 2), tl = wb_get(p.isyms, b + 3), ts2 = wb_get(p.isyms, b + 4), tl2 = wb_get(p.isyms, b + 5), ts3 = wb_get(p.isyms, b + 6), tl3 = wb_get(p.isyms, b + 7)))
    }
    j = j + 1
  }
  Option(IrTArgs).None
}
## The printer's spelling of an instance symbol's type arguments: `(T1, T2)` after its name.
sym_put_targs := fn(in out sb : rt::StrBuf, p : IrProg, s : usize) {
  k := wb_len(p.isyms) / 8
  mut j : usize = 0
  while j < k {
    b := j * 8
    if wb_get(p.isyms, b) == s {
      ## unchecked-ok: the word `prog_inst_sym` stored from the source address.
      src : ptr(u8) = unchecked bitcast(ptr(u8), wb_get(p.isyms, b + 1))
      put(sb, "(")
      put(sb, str_at((src + wb_get(p.isyms, b + 2)), wb_get(p.isyms, b + 3)))
      if wb_get(p.isyms, b + 5) != 0 { put(sb, ", "); put(sb, str_at((src + wb_get(p.isyms, b + 4)), wb_get(p.isyms, b + 5))) }
      if wb_get(p.isyms, b + 7) != 0 { put(sb, ", "); put(sb, str_at((src + wb_get(p.isyms, b + 6)), wb_get(p.isyms, b + 7))) }
      put(sb, ")")
      return
    }
    j = j + 1
  }
}
pub prog_nsyms := fn(p : IrProg) -> usize { wb_len(p.syms) / 3 }
## The declaration index a symbol names.
pub sym_decl := fn(p : IrProg, s : SymId) -> usize { wb_get(p.syms, usize(s) * 3) }
sym_name := fn(p : IrProg, s : SymId) -> str {
  ## unchecked-ok: the word `prog_sym` stored from the symbol's name address.
  np : ptr(u8) = unchecked bitcast(ptr(u8), wb_get(p.syms, usize(s) * 3 + 1))
  str_at(np, wb_get(p.syms, usize(s) * 3 + 2))
}
pub prog_len := fn(p : IrProg) -> usize { wb_len(p.fns) }
pub prog_fn := fn(p : IrProg, i : FnId) -> ptr(mut IrFn) { fn_ptr(wb_get(p.fns, usize(i))) }

## A new function; the caller then declares its parameters with `new_param`, in order.
pub fn_new := fn(in out a : rt::Arena, name_p : ptr(u8), name_n : usize, has_ret : bool, ret_ty : Kty, ret_sg : Sgn) -> ptr(mut IrFn) {
  hp := bump_ptr(a, size(IrFn))
  ## unchecked-ok: a fresh arena block of `size(IrFn)` bytes is exactly one `IrFn` record.
  f : ptr(mut IrFn) = unchecked bitcast(ptr(mut IrFn), hp)
  vw := wb_new(a, 16)
  fw := wb_new(a, 4)
  iw := wb_new(a, 32)
  pw := wb_new(a, 8)
  nf := IrFn(name_p = name_p, name_n = name_n, nparams = 0, has_ret = has_ret, ret_ty = ret_ty, ret_sg = ret_sg,
             ret_words = 0, vregs = vw, frames = fw, insts = iw, pool = pw, nlabels = 0, folded_comp = false,
             deref_whole = false, agg_field = false, view_step = false, view_cross = false, f32_cell = false, place_scalar = false, byte_param = false, slice_run = false, place_out = false, ind_agg = false)
  deref(f) = nf
  f
}
pub prog_add := fn(p : IrProg, in out a : rt::Arena, f : ptr(mut IrFn)) -> FnId {
  ## unchecked-ok: the IrFn record pointer is stored as its address word; `fn_ptr` reads it back.
  FnId(wb_push(p.fns, a, ptr_word(unchecked bitcast(ptr(mut u8), f))))
}
## Record reads, one copy-then-read each (#792, see the band comment above).
pub fn_nparams := fn(f : ptr(mut IrFn)) -> usize { fv : IrFn = deref(f); fv.nparams }
pub fn_has_ret := fn(f : ptr(mut IrFn)) -> bool { fv : IrFn = deref(f); fv.has_ret }
pub fn_ret_ty := fn(f : ptr(mut IrFn)) -> Kty { fv : IrFn = deref(f); fv.ret_ty }
pub fn_ret_sg := fn(f : ptr(mut IrFn)) -> Sgn { fv : IrFn = deref(f); fv.ret_sg }
## Whether `f` holds a floating-point value, a parameter, a call's result and its own result included. The
## aarch64, riscv64 and wasm selectors select no float op, and their conventions for a float are not
## modelled, so they leave such a function to the legacy emitter.
pub fn_has_float := fn(f : ptr(mut IrFn)) -> bool {
  fv : IrFn = deref(f)
  if fv.f32_cell { return true }
  if fn_has_ret(f) and kty_is_float(fn_ret_ty(f)) { return true }
  n := fn_nvregs(f)
  mut v : usize = 0
  while v < n {
    if kty_is_float(vreg_ty(f, v)) { return true }
    v = v + 1
  }
  false
}
## Mark `f` as laying out an `f32` in memory, which no legacy emitter stores as the IR does (`f32cell`).
pub fn_set_f32_cell := fn(f : ptr(mut IrFn)) { deref(f).f32_cell = true }
pub fn_ret_words := fn(f : ptr(mut IrFn)) -> usize { fv : IrFn = deref(f); fv.ret_words }
## Mark `f`'s result an aggregate of `n` words (slice 3d); its `ret_ty` must be `ptr`.
pub fn_set_ret_words := fn(f : ptr(mut IrFn), n : usize) { deref(f).ret_words = n }
## #1723: whether `f` lays out an enum with a niche-folded `Option(ptr(T))` component, as one pointer word
## in its payload slot (Types §6.2). x86_64's legacy emitter lays such a component out the same way
## (#852). The aarch64, riscv64 and wasm legacy emitters do not: a node one of them built, read by an
## IR-built `match` on the same target, crashed where the parent trapped (measured). Their selectors
## therefore leave such a function to the legacy emitter.
pub fn_folded_comp := fn(f : ptr(mut IrFn)) -> bool { fv : IrFn = deref(f); fv.folded_comp }
pub fn_set_folded_comp := fn(f : ptr(mut IrFn)) { deref(f).folded_comp = true }
## #1723: whether `f` reads an aggregate whole through `deref(p)`. The aarch64 and riscv64 legacy
## emitters store `deref(dst) = <aggregate>` as ONE word (#1727). An IR-built reader of such a pointee then
## answered a wrong value (`test/issue790_enum_copy_through_deref.al`: 2 where 42 was due, measured; the
## legacy reader trapped). Those two selectors therefore leave such a function to the legacy emitter.
pub fn_deref_whole := fn(f : ptr(mut IrFn)) -> bool { fv : IrFn = deref(f); fv.deref_whole }
pub fn_set_deref_whole := fn(f : ptr(mut IrFn)) { deref(f).deref_whole = true }
## IR-39 (#1786): whether `f` reaches a struct with an array or aggregate field (an enum, a nested
## struct, a fixed array) through a pointer or as a by-value parameter. The shared layout of such a
## struct is the WORD-tier image `lower_layout::field_byte_place` answers, proved against x86_64's legacy
## readers and writers (`docs/ir.md` §3.7). The aarch64, riscv64 and wasm legacy emitters were not proved
## to share it (they trap at a field access through a pointer, IR-37, or write an aggregate pointee as one
## word, #1727), so their selectors leave such a function to the legacy emitter.
pub fn_agg_field := fn(f : ptr(mut IrFn)) -> bool { fv : IrFn = deref(f); fv.agg_field }
pub fn_set_agg_field := fn(f : ptr(mut IrFn)) { deref(f).agg_field = true }
## Puts the mark back to `on`: a layout query asks for a type's layout and builds no value of it.
pub fn_put_agg_field := fn(f : ptr(mut IrFn), on : bool) { deref(f).agg_field = on }
pub fn_set_view_step := fn(f : ptr(mut IrFn)) { deref(f).view_step = true; fv : IrFn = deref(f); if fv.view_cross { fn_set_agg_field(f) } }
pub fn_set_view_cross := fn(f : ptr(mut IrFn)) { deref(f).view_cross = true; fv : IrFn = deref(f); if fv.view_step { fn_set_agg_field(f) } }
pub fn_place_scalar := fn(f : ptr(mut IrFn)) -> bool { fv : IrFn = deref(f); fv.place_scalar }
pub fn_set_place_scalar := fn(f : ptr(mut IrFn)) { deref(f).place_scalar = true }
## #2000: whether `f` receives a BYTE-tier struct parameter as the address of the caller's §6.1 image
## (Types §6.1), copied into a local. x86_64's legacy callers pass that image (measured). The aarch64,
## riscv64 and wasm legacy callers do not always: a struct literal argument is written a word per field
## (#2018), and a narrow-scalar BYTE-tier struct keeps its historical word carrier, which their legacy
## callees fence with a trap (#169). Their selectors therefore leave such a function to the legacy emitter.
pub fn_byte_param := fn(f : ptr(mut IrFn)) -> bool { fv : IrFn = deref(f); fv.byte_param }
pub fn_set_byte_param := fn(f : ptr(mut IrFn)) { deref(f).byte_param = true }
## #1992: whether a slice of scalars or of `str` that `f` reads out of an array or a view may be written through an
## address `f` lets out. x86_64's legacy emitter refuses the array itself, and its selector leaves `f` to that refusal.
pub fn_slice_escapes := fn(f : ptr(mut IrFn)) -> bool { fv : IrFn = deref(f); fv.slice_run and fv.place_out }
pub fn_slice_run := fn(f : ptr(mut IrFn)) -> bool { fv : IrFn = deref(f); fv.slice_run }
pub fn_set_slice_run := fn(f : ptr(mut IrFn)) { deref(f).slice_run = true }
pub fn_set_place_out := fn(f : ptr(mut IrFn)) { deref(f).place_out = true }
## #2531: whether `f`, a generic instance, calls a function value that answers a struct or an enum. x86_64's legacy
## emitter calls a function named like the value there, so the program does not link (`lower::isel`'s `sx_ind_held`).
pub fn_ind_agg := fn(f : ptr(mut IrFn)) -> bool { fv : IrFn = deref(f); fv.ind_agg }
pub fn_set_ind_agg := fn(f : ptr(mut IrFn)) { deref(f).ind_agg = true }
fn_nlabels := fn(f : ptr(mut IrFn)) -> usize { fv : IrFn = deref(f); fv.nlabels }
fn_vregs := fn(f : ptr(mut IrFn)) -> ptr(mut WBuf) { fv : IrFn = deref(f); fv.vregs }
fn_frames := fn(f : ptr(mut IrFn)) -> ptr(mut WBuf) { fv : IrFn = deref(f); fv.frames }
fn_insts := fn(f : ptr(mut IrFn)) -> ptr(mut WBuf) { fv : IrFn = deref(f); fv.insts }
fn_pool := fn(f : ptr(mut IrFn)) -> ptr(mut WBuf) { fv : IrFn = deref(f); fv.pool }
pub irfn_name := fn(f : ptr(mut IrFn)) -> str { fv : IrFn = deref(f); str_at(fv.name_p, fv.name_n) }

## Declare a new vreg of type `ty`/`sg` and return its handle.
pub new_vreg := fn(f : ptr(mut IrFn), in out a : rt::Arena, ty : Kty, sg : Sgn) -> VRegId {
  hp := bump_ptr(a, size(VInfo))
  ## unchecked-ok: a fresh arena block of `size(VInfo)` bytes is exactly one `VInfo` record.
  v : ptr(mut VInfo) = unchecked bitcast(ptr(mut VInfo), hp)
  nv := VInfo(ty = ty, sg = sg)
  deref(v) = nv
  VRegId(wb_push(fn_vregs(f), a, ptr_word(hp)))
}
## Declare the next parameter (a vreg) of type `ty`/`sg`. Parameters come first: vreg `i` is param `i`.
pub new_param := fn(f : ptr(mut IrFn), in out a : rt::Arena, ty : Kty, sg : Sgn) -> VRegId {
  id := new_vreg(f, a, ty, sg)
  deref(f).nparams = fn_nparams(f) + 1
  id
}
pub new_frame := fn(f : ptr(mut IrFn), in out a : rt::Arena, sz : usize, al : usize) -> FrameId {
  hp := bump_ptr(a, size(Frame))
  ## unchecked-ok: a fresh arena block of `size(Frame)` bytes is exactly one `Frame` record.
  fr : ptr(mut Frame) = unchecked bitcast(ptr(mut Frame), hp)
  nfr := Frame(size = sz, align = al)
  deref(fr) = nfr
  FrameId(wb_push(fn_frames(f), a, ptr_word(hp)))
}
## Frame-object placement for a selector whose frame keeps `base` bytes before its first object (the
## register twins' vreg slots): object `k` at the next multiple of its alignment, in order. Answers one
## word per object (its byte offset from the frame base) and a last word, the end of the last object.
## Placement is the selector's (spec `90-codegen.md` §3.3); one function keeps the two register twins
## from placing differently.
pub frame_place := fn(f : ptr(mut IrFn), in out a : rt::Arena, base : usize) -> ptr(mut WBuf) {
  n := fn_nframes(f)
  w := wb_new(a, n + 1)
  mut cur := base
  mut k : usize = 0
  while k < n {
    al := frame_align_of(f, k)
    if al > 1 and cur % al != 0 { cur = cur + (al - cur % al) }
    q := wb_push(w, a, cur)
    cur = cur + frame_bytes(f, k)
    k = k + 1
  }
  q2 := wb_push(w, a, cur)
  w
}
pub new_label := fn(f : ptr(mut IrFn)) -> LabelId {
  l := fn_nlabels(f)
  deref(f).nlabels = l + 1
  LabelId(l)
}
pub pool_push := fn(f : ptr(mut IrFn), in out a : rt::Arena, x : usize) -> usize { wb_push(fn_pool(f), a, x) }
pub pool_get := fn(f : ptr(mut IrFn), i : usize) -> usize { wb_get(fn_pool(f), i) }
pool_len := fn(f : ptr(mut IrFn)) -> usize { wb_len(fn_pool(f)) }

pub fn_ninst := fn(f : ptr(mut IrFn)) -> usize { wb_len(fn_insts(f)) }
pub fn_inst := fn(f : ptr(mut IrFn), i : usize) -> ptr(mut IrInst) { inst_ptr(wb_get(fn_insts(f), i)) }
pub fn_nvregs := fn(f : ptr(mut IrFn)) -> usize { wb_len(fn_vregs(f)) }
pub fn_nframes := fn(f : ptr(mut IrFn)) -> usize { wb_len(fn_frames(f)) }
pub vreg_ty := fn(f : ptr(mut IrFn), v : usize) -> Kty { vi : VInfo = deref(vinfo_ptr(wb_get(fn_vregs(f), v))); vi.ty }
pub vreg_sg := fn(f : ptr(mut IrFn), v : usize) -> Sgn { vi : VInfo = deref(vinfo_ptr(wb_get(fn_vregs(f), v))); vi.sg }
pub frame_bytes := fn(f : ptr(mut IrFn), k : usize) -> usize { fr : Frame = deref(frame_ptr(wb_get(fn_frames(f), k))); fr.size }
pub frame_align_of := fn(f : ptr(mut IrFn), k : usize) -> usize { fr : Frame = deref(frame_ptr(wb_get(fn_frames(f), k))); fr.align }

## Instruction field reads (#792: copy first, then read; the call is what a `match` scrutinizes).
pub i_op := fn(ip : ptr(mut IrInst)) -> Op { it : IrInst = deref(ip); it.op }
pub i_ty := fn(ip : ptr(mut IrInst)) -> Kty { it : IrInst = deref(ip); it.ty }
pub i_sg := fn(ip : ptr(mut IrInst)) -> Sgn { it : IrInst = deref(ip); it.sg }
pub i_md := fn(ip : ptr(mut IrInst)) -> Mode { it : IrInst = deref(ip); it.md }
pub i_cc := fn(ip : ptr(mut IrInst)) -> Cc { it : IrInst = deref(ip); it.cc }
pub i_tk := fn(ip : ptr(mut IrInst)) -> TrapKind { it : IrInst = deref(ip); it.tk }
pub i_from := fn(ip : ptr(mut IrInst)) -> Kty { it : IrInst = deref(ip); it.from }
pub i_fsg := fn(ip : ptr(mut IrInst)) -> Sgn { it : IrInst = deref(ip); it.fsg }
pub i_dk := fn(ip : ptr(mut IrInst)) -> OpndK { it : IrInst = deref(ip); it.dk }
pub i_ak := fn(ip : ptr(mut IrInst)) -> OpndK { it : IrInst = deref(ip); it.ak }
pub i_bk := fn(ip : ptr(mut IrInst)) -> OpndK { it : IrInst = deref(ip); it.bk }
pub i_dv := fn(ip : ptr(mut IrInst)) -> i64 { it : IrInst = deref(ip); it.dv }
pub i_av := fn(ip : ptr(mut IrInst)) -> i64 { it : IrInst = deref(ip); it.av }
pub i_bv := fn(ip : ptr(mut IrInst)) -> i64 { it : IrInst = deref(ip); it.bv }
pub i_off := fn(ip : ptr(mut IrInst)) -> i64 { it : IrInst = deref(ip); it.off }
pub i_n := fn(ip : ptr(mut IrInst)) -> usize { it : IrInst = deref(ip); it.n }
pub i_pool := fn(ip : ptr(mut IrInst)) -> usize { it : IrInst = deref(ip); it.pool }
pub i_lbl := fn(ip : ptr(mut IrInst)) -> usize { it : IrInst = deref(ip); it.lbl }
pub i_has_span := fn(ip : ptr(mut IrInst)) -> bool { it : IrInst = deref(ip); it.has_span }
pub i_span := fn(ip : ptr(mut IrInst)) -> usize { it : IrInst = deref(ip); it.span }
i_proven := fn(ip : ptr(mut IrInst)) -> bool { it : IrInst = deref(ip); it.proven }

## ── operands and the instruction builder ──
pub o_none := fn() -> Opnd { Opnd(k = OpndK.OkNone, v = 0) }
pub o_vreg := fn(v : VRegId) -> Opnd { Opnd(k = OpndK.OkVReg, v = i64(usize(v))) }
pub o_imm := fn(x : i64) -> Opnd { Opnd(k = OpndK.OkImm, v = x) }
pub o_frame := fn(k : FrameId) -> Opnd { Opnd(k = OpndK.OkFrame, v = i64(usize(k))) }
pub o_sym := fn(id : SymId) -> Opnd { Opnd(k = OpndK.OkSym, v = i64(usize(id))) }
pub o_fn := fn(i : FnId) -> Opnd { Opnd(k = OpndK.OkFn, v = i64(usize(i))) }

## A blank instruction of op `o`: every operand absent, every attribute `…None`.
pub inst0 := fn(o : Op) -> IrInst {
  IrInst(op = o, ty = Kty.KNone, sg = Sgn.SgNone, md = Mode.MdNone, cc = Cc.CcNone, tk = TrapKind.TkNone,
       dk = OpndK.OkNone, dv = 0, ak = OpndK.OkNone, av = 0, bk = OpndK.OkNone, bv = 0,
       from = Kty.KNone, fsg = Sgn.SgNone, off = 0, n = 0, pool = 0, lbl = 0,
       has_span = false, span = 0, proven = false)
}
pub set_dst := fn(in out it : IrInst, v : VRegId) { it.dk = OpndK.OkVReg; it.dv = i64(usize(v)) }
## A `call`'s aggregate result is received in frame object `k` (slice 3d): the selector stores the
## result registers' words into it after the call.
pub set_dst_frame := fn(in out it : IrInst, k : FrameId) { it.dk = OpndK.OkFrame; it.dv = i64(usize(k)) }
pub set_a := fn(in out it : IrInst, o : Opnd) { it.ak = o.k; it.av = o.v }
pub set_b := fn(in out it : IrInst, o : Opnd) { it.bk = o.k; it.bv = o.v }
pub set_span := fn(in out it : IrInst, s : usize) { it.has_span = true; it.span = s }
## Append an instruction to `f`; returns its index.
pub emit := fn(f : ptr(mut IrFn), in out a : rt::Arena, it : IrInst) -> usize {
  hp := bump_ptr(a, size(IrInst))
  ## unchecked-ok: a fresh arena block of `size(IrInst)` bytes is exactly one `Inst` record.
  ip : ptr(mut IrInst) = unchecked bitcast(ptr(mut IrInst), hp)
  deref(ip) = it
  wb_push(fn_insts(f), a, ptr_word(hp))
}

## ───────────────────────────── the printer ─────────────────────────────
##
## One line per instruction, indented by region depth. The text is for people and fixtures; nothing
## parses it back. Examples:
##   %2 = add.chk.s i64 %0, %1  @17
##   %5 = ext.s i64 <- i8 %4
##   %6 = cmp.<.u i64 %0, 10
##   store i32 [$0 + 4], %6
##   trap_if %7 div_zero  @40
##   block L0 {  …  }   loop L1 {  …  }   if %3 {  …  } else {  …  }   unchecked {  …  }
push_str := rt::push_str
push_int := rt::push_int

put := fn(in out sb : rt::StrBuf, s : str) { k := push_str(sb, s) }
put_u := fn(in out sb : rt::StrBuf, n : usize) { k := push_int(sb, i64(n)) }
put_i := fn(in out sb : rt::StrBuf, n : i64) { k := push_int(sb, n) }
## Each str-returning call is bound to a local before it is pushed: an inline str-returning call as a
## str argument can lose its length in the lean lower (the note at `cli::run_cli`'s emit modes).
put_kty := fn(in out sb : rt::StrBuf, k : Kty) { s := kty_name(k); put(sb, s) }
put_sgn := fn(in out sb : rt::StrBuf, g : Sgn) { s := sgn_name(g); put(sb, s) }
put_mode := fn(in out sb : rt::StrBuf, m : Mode) { s := mode_name(m); put(sb, s) }
put_cc := fn(in out sb : rt::StrBuf, c : Cc) { s := cc_name(c); put(sb, s) }
put_trap := fn(in out sb : rt::StrBuf, t : TrapKind) { s := trap_name(t); put(sb, s) }
put_op := fn(in out sb : rt::StrBuf, o : Op) { s := op_name(o); put(sb, s) }
put_fn_name := fn(in out sb : rt::StrBuf, f : ptr(mut IrFn)) { s := irfn_name(f); put(sb, s) }
put_rule := fn(in out sb : rt::StrBuf, r : VRule) { s := vrule_name(r); put(sb, s) }
pub put_construct := fn(in out sb : rt::StrBuf, c : Construct) { s := construct_name(c); put(sb, s) }
put_indent := fn(in out sb : rt::StrBuf, depth : usize) {
  mut d : usize = 0
  while d <= depth { put(sb, "  "); d = d + 1 }
}
## `i64 s`, `i8 u`, `bool`, `ptr` — a type with its signedness when it has one.
put_ty := fn(in out sb : rt::StrBuf, t : Kty, s : Sgn) {
  put_kty(sb, t)
  if not sgn_is_none(s) { put(sb, " "); put_sgn(sb, s) }
}
## A function operand: the callee's name when the program holds it, else its index.
put_fn_opnd := fn(in out sb : rt::StrBuf, p : IrProg, v : i64) {
  held := v >= 0 and usize(v) < prog_len(p)
  if held {
    put(sb, "@")
    put_fn_name(sb, prog_fn(p, FnId(usize(v))))
    return
  }
  put(sb, "@f")
  put_i(sb, v)
}
## A symbol operand: `@<name>` when the program holds it, else its index.
put_sym_opnd := fn(in out sb : rt::StrBuf, p : IrProg, v : i64) {
  if v >= 0 and usize(v) < prog_nsyms(p) {
    nm := sym_name(p, SymId(usize(v)))
    put(sb, "@")
    put(sb, nm)
    sym_put_targs(sb, p, usize(v))
    return
  }
  put(sb, "@s")
  put_i(sb, v)
}
## An operand.
put_opnd := fn(in out sb : rt::StrBuf, p : IrProg, k : OpndK, v : i64) {
  match k {
    OkNone => { put(sb, "_") }
    OkVReg => { put(sb, "%"); put_i(sb, v) }
    OkImm => { put_i(sb, v) }
    OkFrame => { put(sb, "$"); put_i(sb, v) }
    OkSym => { put_sym_opnd(sb, p, v) }
    OkFn => { put_fn_opnd(sb, p, v) }
    OkLabel => { put(sb, "L"); put_i(sb, v) }
    OkLit => { put(sb, "@str"); put_i(sb, v) }
  }
}
put_a := fn(in out sb : rt::StrBuf, p : IrProg, ip : ptr(mut IrInst)) { put_opnd(sb, p, i_ak(ip), i_av(ip)) }
put_b := fn(in out sb : rt::StrBuf, p : IrProg, ip : ptr(mut IrInst)) { put_opnd(sb, p, i_bk(ip), i_bv(ip)) }
## `%d = ` when the instruction defines a vreg.
put_def := fn(in out sb : rt::StrBuf, p : IrProg, ip : ptr(mut IrInst)) {
  if not opndk_is_none(i_dk(ip)) { put_opnd(sb, p, i_dk(ip), i_dv(ip)); put(sb, " = ") }
}
## `.chk`, `.s`, … — the attributes an op spells, in a fixed order: predicate, mode, signedness.
put_attrs := fn(in out sb : rt::StrBuf, ip : ptr(mut IrInst)) {
  if not cc_is_none(i_cc(ip)) { put(sb, "."); put_cc(sb, i_cc(ip)) }
  if not mode_is_none(i_md(ip)) { put(sb, "."); put_mode(sb, i_md(ip)) }
  if not sgn_is_none(i_sg(ip)) { put(sb, "."); put_sgn(sb, i_sg(ip)) }
}
## `[a + off]` — a memory operand.
put_mem := fn(in out sb : rt::StrBuf, p : IrProg, ip : ptr(mut IrInst)) {
  put(sb, "[")
  put_a(sb, p, ip)
  put(sb, " + ")
  put_i(sb, i_off(ip))
  put(sb, "]")
}
## The call argument run `(%x, %y)` from the operand pool.
put_args := fn(in out sb : rt::StrBuf, f : ptr(mut IrFn), ip : ptr(mut IrInst)) {
  put(sb, "(")
  mut j : usize = 0
  n := i_n(ip)
  base := i_pool(ip)
  while j < n {
    if j != 0 { put(sb, ", ") }
    put(sb, "%")
    put_u(sb, pool_get(f, base + j))
    j = j + 1
  }
  put(sb, ")")
}
## The trailing location and trap kind.
put_tail := fn(in out sb : rt::StrBuf, ip : ptr(mut IrInst)) {
  if i_proven(ip) { put(sb, "  !proven") }
  if i_has_span(ip) { put(sb, "  @"); put_u(sb, i_span(ip)) }
  put(sb, "\n")
}

## A region opener. Its own function: a variant `match` nested in another `match`'s arm is a form the
## frozen seed miscompiles (strict_forms.md §8).
put_open := fn(in out sb : rt::StrBuf, p : IrProg, ip : ptr(mut IrInst), r : RegionK) {
  put_op(sb, i_op(ip))
  match r {
    RkBlock | RkLoop => { put(sb, " L"); put_u(sb, i_lbl(ip)) }
    RkIf => { put(sb, " "); put_a(sb, p, ip) }
    RkUnch | RkNone => {}
  }
  put(sb, " {")
}
## Does a line of this class close a region before it prints (`else`, `end`), and open one after it
## prints (`block`, `loop`, `if`, `unchecked`, `else`)?
class_dedents := fn(c : OpClass) -> bool {
  match c {
    ClElse | ClEnd => { true }
    ClConst | ClAddr | ClMov | ClIntBin | ClIntUn | ClWidth | ClTrunc | ClCmp | ClFCmp | ClFBin | ClFUn | ClConv
      | ClLoad | ClStore | ClBSwap | ClMem | ClGep | ClBound | ClCall | ClOpen | ClBr | ClSwitch | ClRet | ClTrap => { false }
  }
}
class_opens := fn(c : OpClass) -> bool {
  match c {
    ClOpen | ClElse => { true }
    ClEnd | ClConst | ClAddr | ClMov | ClIntBin | ClIntUn | ClWidth | ClTrunc | ClCmp | ClFCmp | ClFBin | ClFUn
      | ClConv | ClLoad | ClStore | ClBSwap | ClMem | ClGep | ClBound | ClCall | ClBr | ClSwitch | ClRet | ClTrap => { false }
  }
}

## The body of one instruction line (after the indent), by class.
put_inst := fn(in out sb : rt::StrBuf, p : IrProg, f : ptr(mut IrFn), ip : ptr(mut IrInst)) {
  o : Op = i_op(ip)
  match op_class(o) {
    ClConst | ClMov | ClIntBin | ClIntUn | ClFBin | ClFUn | ClBSwap | ClCmp | ClFCmp => {
      put_def(sb, p, ip)
      put_op(sb, o)
      put_attrs(sb, ip)
      put(sb, " ")
      put_kty(sb, i_ty(ip))
      put(sb, " ")
      put_a(sb, p, ip)
      if not opndk_is_none(i_bk(ip)) { put(sb, ", "); put_b(sb, p, ip) }
      if not trap_is_none(i_tk(ip)) { put(sb, " "); put_trap(sb, i_tk(ip)) }
    }
    ClAddr => { put_def(sb, p, ip); put_op(sb, o); put(sb, " "); put_a(sb, p, ip) }
    ClWidth | ClTrunc | ClConv => {
      put_def(sb, p, ip)
      put_op(sb, o)
      put_attrs(sb, ip)
      put(sb, " ")
      put_kty(sb, i_ty(ip))
      put(sb, " <- ")
      put_kty(sb, i_from(ip))
      put(sb, " ")
      put_a(sb, p, ip)
      if not trap_is_none(i_tk(ip)) { put(sb, " "); put_trap(sb, i_tk(ip)) }
    }
    ClLoad => { put_def(sb, p, ip); put(sb, "load"); put_attrs(sb, ip); put(sb, " "); put_kty(sb, i_ty(ip)); put(sb, " "); put_mem(sb, p, ip) }
    ClStore => { put(sb, "store "); put_kty(sb, i_ty(ip)); put(sb, " "); put_mem(sb, p, ip); put(sb, ", "); put_b(sb, p, ip) }
    ClMem => {
      put_op(sb, o)
      put(sb, " ")
      put_a(sb, p, ip)
      if not opndk_is_none(i_bk(ip)) { put(sb, ", "); put_b(sb, p, ip) }
      put(sb, ", ")
      put_u(sb, i_n(ip))
    }
    ClGep => { put_def(sb, p, ip); put(sb, "gep "); put_a(sb, p, ip); put(sb, ", "); put_b(sb, p, ip); put(sb, ", "); put_i(sb, i_off(ip)) }
    ClBound => { put(sb, "bound "); put_a(sb, p, ip); put(sb, ", "); put_b(sb, p, ip); put(sb, " "); put_trap(sb, i_tk(ip)) }
    ClCall => { put_def(sb, p, ip); put_op(sb, o); put(sb, " "); put_a(sb, p, ip); put_args(sb, f, ip) }
    ClOpen => { put_open(sb, p, ip, op_region(o)) }
    ClElse => { put(sb, "} else {") }
    ClEnd => { put(sb, "}") }
    ClBr => {
      put_op(sb, o)
      if not opndk_is_none(i_ak(ip)) { put(sb, " "); put_a(sb, p, ip) }
      put(sb, " L")
      put_u(sb, i_lbl(ip))
    }
    ClSwitch => {
      put(sb, "switch ")
      put_a(sb, p, ip)
      put(sb, " [")
      mut j : usize = 0
      while j < i_n(ip) {
        if j != 0 { put(sb, ", ") }
        put_u(sb, pool_get(f, i_pool(ip) + j * 2))
        put(sb, " -> L")
        put_u(sb, pool_get(f, i_pool(ip) + j * 2 + 1))
        j = j + 1
      }
      put(sb, "] default L")
      put_u(sb, i_lbl(ip))
    }
    ClRet => { put(sb, "ret"); if not opndk_is_none(i_ak(ip)) { put(sb, " "); put_a(sb, p, ip) } }
    ClTrap => {
      put_op(sb, o)
      if not opndk_is_none(i_ak(ip)) { put(sb, " "); put_a(sb, p, ip) }
      put(sb, " ")
      put_trap(sb, i_tk(ip))
    }
  }
}

## Print one function: its signature, its frame objects, then its instructions.
pub print_fn := fn(in out sb : rt::StrBuf, p : IrProg, f : ptr(mut IrFn)) {
  put(sb, "fn ")
  put_fn_name(sb, f)
  put(sb, "(")
  mut i : usize = 0
  np := fn_nparams(f)
  while i < np {
    if i != 0 { put(sb, ", ") }
    put(sb, "%")
    put_u(sb, i)
    put(sb, " : ")
    pvt : Kty = vreg_ty(f, i)
    pvs : Sgn = vreg_sg(f, i)
    put_ty(sb, pvt, pvs)
    i = i + 1
  }
  put(sb, ")")
  if fn_has_ret(f) {
    rty : Kty = fn_ret_ty(f)
    rsg : Sgn = fn_ret_sg(f)
    put(sb, " -> ")
    rw := fn_ret_words(f)
    if rw > 0 { put(sb, "agg "); put_u(sb, rw * 8) }
    if rw == 0 { put_ty(sb, rty, rsg) }
  }
  put(sb, " {\n")
  mut k : usize = 0
  while k < fn_nframes(f) {
    put(sb, "  $")
    put_u(sb, k)
    put(sb, " : frame ")
    put_u(sb, frame_bytes(f, k))
    put(sb, " align ")
    put_u(sb, frame_align_of(f, k))
    put(sb, "\n")
    k = k + 1
  }
  mut depth : usize = 0
  mut j : usize = 0
  n := fn_ninst(f)
  while j < n {
    ip := fn_inst(f, j)
    if class_dedents(op_class(i_op(ip))) and depth > 0 { depth = depth - 1 }
    put_indent(sb, depth)
    put_inst(sb, p, f, ip)
    put_tail(sb, ip)
    if class_opens(op_class(i_op(ip))) { depth = depth + 1 }
    j = j + 1
  }
  put(sb, "}\n")
}

## ───────────────────────────── the verifier (docs/ir.md §5) ─────────────────────────────
##
## `verify_fn` answers the FIRST rule a function breaks (`VOk` when it breaks none) and leaves the index
## of the offending instruction in `V_AT` (the instruction count for a rule broken at the end of the
## body). A failure is a located internal error, never emitted code: `report_verify` prints
## `alatyr: internal: IR verify <rule> in <function> at inst <n>`.
##
## What each rule checks here:
##   V1 types            every defined vreg has the op's result type; every operand has the type its op
##                        takes; an op that yields no value defines none; a moded op carries a mode.
##   V2 kernel only      every vreg's type is a kernel type (`KNone` is refused), an integer vreg carries
##                        `s`/`u`, and a non-integer vreg carries none.
##   V3 canonical narrow an op producing a narrow integer is one of the canonical-preserving ops, and a
##                        narrow `const` is in range for its width and sign.
##   V4 signedness       a signedness-dependent op spells `s`/`u` and it agrees with its operands; integer
##                        arithmetic never mixes signedness (only `ext`/`fit`/`bits` change it).
##   V5 definite assign  every vreg read is assigned on every path reaching it (structured forward flow).
##   V6 memory           a frame object named by an access exists and the access lies inside it.
##   V7 control          `br` targets an enclosing `block`/`loop`; labels are unique; nothing follows a
##                        terminator; regions nest; a function with a result returns or traps on every path.
##   V8 calls            a call of a function of this program matches its arity, parameter types and result.
##   V9 traps            every `trap`, `trap_if`, `bound`, `fit` and `chk` op names a kind and a span.
##   V10 checked scope   no `chk` op inside `unchecked`; `hw` only inside it; `wrap` only inside it or proven.
mut V_AT : usize = 0

## ── operand checks ──
vreg_in := fn(f : ptr(mut IrFn), v : i64) -> bool { v >= 0 and usize(v) < fn_nvregs(f) }
## A VALUE operand of type `ty`: a vreg of that type, or an immediate of an integer, bool or pointer type.
val_ok := fn(f : ptr(mut IrFn), k : OpndK, v : i64, ty : Kty) -> bool {
  match k {
    OkVReg => { vreg_in(f, v) and kty_eq(vreg_ty(f, usize(v)), ty) }
    OkImm => { kty_is_int(ty) or kty_is_bool(ty) or kty_is_ptr(ty) }
    OkNone | OkFrame | OkSym | OkFn | OkLabel | OkLit => { false }
  }
}
## An ADDRESS operand: a `ptr` vreg, a frame object, a symbol, or a literal's bytes.
addr_ok := fn(f : ptr(mut IrFn), k : OpndK, v : i64) -> bool {
  match k {
    OkVReg => { vreg_in(f, v) and kty_is_ptr(vreg_ty(f, usize(v))) }
    OkFrame => { v >= 0 and usize(v) < fn_nframes(f) }
    OkSym => { true }
    OkLit => { v >= 0 }
    OkNone | OkImm | OkFn | OkLabel => { false }
  }
}
## The signedness an operand contributes: a vreg's own; an immediate adopts `dflt` (the op's).
opnd_sg := fn(f : ptr(mut IrFn), k : OpndK, v : i64, dflt : Sgn) -> Sgn {
  if opndk_is_vreg(k) and vreg_in(f, v) { return vreg_sg(f, usize(v)) }
  dflt
}
dst_ok := fn(f : ptr(mut IrFn), ip : ptr(mut IrInst), ty : Kty) -> bool {
  opndk_is_vreg(i_dk(ip)) and vreg_in(f, i_dv(ip)) and kty_eq(vreg_ty(f, usize(i_dv(ip))), ty)
}
no_dst := fn(ip : ptr(mut IrInst)) -> bool { opndk_is_none(i_dk(ip)) }
a_val := fn(f : ptr(mut IrFn), ip : ptr(mut IrInst), ty : Kty) -> bool { val_ok(f, i_ak(ip), i_av(ip), ty) }
b_val := fn(f : ptr(mut IrFn), ip : ptr(mut IrInst), ty : Kty) -> bool { val_ok(f, i_bk(ip), i_bv(ip), ty) }
## The result vreg's signedness.
dst_sg := fn(f : ptr(mut IrFn), ip : ptr(mut IrInst)) -> Sgn {
  k : OpndK = i_dk(ip)
  none : Sgn = Sgn.SgNone
  opnd_sg(f, k, i_dv(ip), none)
}
is_shift := fn(o : Op) -> bool {
  match o {
    OpShl | OpShr | OpRotl | OpRotr => { true }
    OpConst | OpFConst | OpAddrSym | OpAddrFrame | OpFnAddr | OpMov | OpAdd | OpSub | OpMul | OpDiv | OpRem | OpAnd
      | OpOr | OpXor | OpNot | OpNeg | OpExt | OpFit | OpTrunc | OpCmp | OpFCmp | OpFAdd | OpFSub | OpFMul | OpFDiv
      | OpFNeg | OpIToF | OpFToI | OpFExt | OpFDemote | OpBits | OpLoad | OpStore | OpBSwap | OpCopy | OpZero | OpGep
      | OpBound | OpCall | OpCallInd | OpCallC | OpSyscall | OpBlock | OpLoop | OpIf | OpElse | OpUnch | OpEnd | OpBr
      | OpBrIf | OpSwitch | OpRet | OpTrap | OpTrapIf => { false }
  }
}
rule_if := fn(bad : bool, r : VRule) -> VRule {
  if bad { return r }
  VRule.VOk
}

## ── V1: per-class operand and result types ──
## `copy` (two addresses), as against `zero` (one).
op_is_copy := fn(o : Op) -> bool {
  match o {
    OpCopy => { true }
    OpConst | OpFConst | OpAddrSym | OpAddrFrame | OpFnAddr | OpMov | OpAdd | OpSub | OpMul | OpDiv
      | OpRem | OpAnd | OpOr | OpXor | OpNot | OpNeg | OpShl | OpShr | OpRotl | OpRotr | OpExt
      | OpFit | OpTrunc | OpCmp | OpFCmp | OpFAdd | OpFSub | OpFMul | OpFDiv | OpFNeg | OpIToF
      | OpFToI | OpFExt | OpFDemote | OpBits | OpLoad | OpStore | OpBSwap | OpZero | OpGep | OpBound
      | OpCall | OpCallInd | OpCallC | OpSyscall | OpBlock | OpLoop | OpIf | OpElse | OpUnch | OpEnd
      | OpBr | OpBrIf | OpSwitch | OpRet | OpTrap | OpTrapIf => { false }
  }
}
## `br_if` (a condition), as against `br`.
op_is_brif := fn(o : Op) -> bool {
  match o {
    OpBrIf => { true }
    OpConst | OpFConst | OpAddrSym | OpAddrFrame | OpFnAddr | OpMov | OpAdd | OpSub | OpMul | OpDiv
      | OpRem | OpAnd | OpOr | OpXor | OpNot | OpNeg | OpShl | OpShr | OpRotl | OpRotr | OpExt
      | OpFit | OpTrunc | OpCmp | OpFCmp | OpFAdd | OpFSub | OpFMul | OpFDiv | OpFNeg | OpIToF
      | OpFToI | OpFExt | OpFDemote | OpBits | OpLoad | OpStore | OpBSwap | OpCopy | OpZero | OpGep
      | OpBound | OpCall | OpCallInd | OpCallC | OpSyscall | OpBlock | OpLoop | OpIf | OpElse
      | OpUnch | OpEnd | OpBr | OpSwitch | OpRet | OpTrap | OpTrapIf => { false }
  }
}
## `trap_if` (a condition), as against `trap`.
op_is_trapif := fn(o : Op) -> bool {
  match o {
    OpTrapIf => { true }
    OpConst | OpFConst | OpAddrSym | OpAddrFrame | OpFnAddr | OpMov | OpAdd | OpSub | OpMul | OpDiv
      | OpRem | OpAnd | OpOr | OpXor | OpNot | OpNeg | OpShl | OpShr | OpRotl | OpRotr | OpExt
      | OpFit | OpTrunc | OpCmp | OpFCmp | OpFAdd | OpFSub | OpFMul | OpFDiv | OpFNeg | OpIToF
      | OpFToI | OpFExt | OpFDemote | OpBits | OpLoad | OpStore | OpBSwap | OpCopy | OpZero | OpGep
      | OpBound | OpCall | OpCallInd | OpCallC | OpSyscall | OpBlock | OpLoop | OpIf | OpElse
      | OpUnch | OpEnd | OpBr | OpBrIf | OpSwitch | OpRet | OpTrap => { false }
  }
}
v1_conv := fn(f : ptr(mut IrFn), ip : ptr(mut IrInst)) -> bool {
  t : Kty = i_ty(ip)
  s : Kty = i_from(ip)
  if not dst_ok(f, ip, t) or not a_val(f, ip, s) { return false }
  match i_op(ip) {
    OpIToF => { kty_is_int(s) and kty_is_float(t) }
    OpFToI => { kty_is_float(s) and kty_is_int(t) }
    OpFExt => { kty_eq(s, Kty.KF32) and kty_eq(t, Kty.KF64) }
    OpFDemote => { kty_eq(s, Kty.KF64) and kty_eq(t, Kty.KF32) }
    OpBits => {
      ## A reinterpret crosses between two classes at ONE width (Types §4.2's `reinterpret` row):
      ## int↔float, or the integer↔pointer crossing of Memory §4.5 — "in either direction", with the
      ## same mechanics (Types §4.4). A float against a pointer is refused: the specification does not
      ## decide it (spec #169). Two kinds of one class need no reinterpret at all (`ext` re-signs an
      ## integer, `Mov` carries a pointer).
      kty_bytes(s) == kty_bytes(t)
        and (kty_is_float(s) != kty_is_float(t) or kty_is_ptr(s) != kty_is_ptr(t))
        and not (kty_is_float(s) and kty_is_ptr(t))
        and not (kty_is_ptr(s) and kty_is_float(t))
    }
    OpConst | OpFConst | OpAddrSym | OpAddrFrame | OpFnAddr | OpMov | OpAdd | OpSub | OpMul | OpDiv | OpRem | OpAnd
      | OpOr | OpXor | OpNot | OpNeg | OpShl | OpShr | OpRotl | OpRotr | OpExt | OpFit | OpTrunc | OpCmp | OpFCmp
      | OpFAdd | OpFSub | OpFMul | OpFDiv | OpFNeg | OpLoad | OpStore | OpBSwap | OpCopy | OpZero | OpGep | OpBound
      | OpCall | OpCallInd | OpCallC | OpSyscall | OpBlock | OpLoop | OpIf | OpElse | OpUnch | OpEnd | OpBr | OpBrIf
      | OpSwitch | OpRet | OpTrap | OpTrapIf => { false }
  }
}
## `call_ind` goes through a code address: a `ptr` vreg. The other calls name their callee (V8).
v1_call := fn(f : ptr(mut IrFn), ip : ptr(mut IrInst)) -> bool {
  match i_op(ip) {
    OpCallInd => { opndk_is_vreg(i_ak(ip)) and addr_ok(f, i_ak(ip), i_av(ip)) }
    OpConst | OpFConst | OpAddrSym | OpAddrFrame | OpFnAddr | OpMov | OpAdd | OpSub | OpMul | OpDiv | OpRem | OpAnd
      | OpOr | OpXor | OpNot | OpNeg | OpShl | OpShr | OpRotl | OpRotr | OpExt | OpFit | OpTrunc | OpCmp | OpFCmp
      | OpFAdd | OpFSub | OpFMul | OpFDiv | OpFNeg | OpIToF | OpFToI | OpFExt | OpFDemote | OpBits | OpLoad | OpStore
      | OpBSwap | OpCopy | OpZero | OpGep | OpBound | OpCall | OpCallC | OpSyscall | OpBlock | OpLoop | OpIf | OpElse
      | OpUnch | OpEnd | OpBr | OpBrIf | OpSwitch | OpRet | OpTrap | OpTrapIf => { true }
  }
}
v1_addr := fn(f : ptr(mut IrFn), ip : ptr(mut IrInst)) -> bool {
  if not dst_ok(f, ip, Kty.KPtr) { return false }
  match i_op(ip) {
    OpAddrFrame => { opndk_is_frame(i_ak(ip)) and addr_ok(f, i_ak(ip), i_av(ip)) }
    OpAddrSym => { addr_ok(f, i_ak(ip), i_av(ip)) and not opndk_is_vreg(i_ak(ip)) }
    OpFnAddr => { opndk_is_fn(i_ak(ip)) or addr_ok(f, i_ak(ip), i_av(ip)) }
    OpConst | OpFConst | OpMov | OpAdd | OpSub | OpMul | OpDiv | OpRem | OpAnd | OpOr | OpXor | OpNot | OpNeg | OpShl
      | OpShr | OpRotl | OpRotr | OpExt | OpFit | OpTrunc | OpCmp | OpFCmp | OpFAdd | OpFSub | OpFMul | OpFDiv | OpFNeg
      | OpIToF | OpFToI | OpFExt | OpFDemote | OpBits | OpLoad | OpStore | OpBSwap | OpCopy | OpZero | OpGep | OpBound
      | OpCall | OpCallInd | OpCallC | OpSyscall | OpBlock | OpLoop | OpIf | OpElse | OpUnch | OpEnd | OpBr | OpBrIf
      | OpSwitch | OpRet | OpTrap | OpTrapIf => { false }
  }
}
## A moded op must spell a mode; any other op must not.
v1_mode := fn(ip : ptr(mut IrInst)) -> bool {
  m : Mode = i_md(ip)
  has := mode_is_wrap(m) or mode_is_chk(m) or mode_is_hw(m)
  has == op_has_mode(i_op(ip))
}
v1_class := fn(f : ptr(mut IrFn), ip : ptr(mut IrInst), c : OpClass) -> bool {
  t : Kty = i_ty(ip)
  match c {
    ClConst => {
      if kty_is_float(t) { return dst_ok(f, ip, t) and opndk_is_none(i_bk(ip)) }
      dst_ok(f, ip, t) and val_ok(f, i_ak(ip), i_av(ip), t) and not opndk_is_vreg(i_ak(ip))
    }
    ClAddr => { v1_addr(f, ip) }
    ClMov => { dst_ok(f, ip, t) and a_val(f, ip, t) and not kty_is_none(t) }
    ClIntBin => {
      if is_shift(i_op(ip)) { return kty_is_int(t) and dst_ok(f, ip, t) and a_val(f, ip, t) and b_val(f, ip, Kty.KI64) }
      kty_is_int(t) and dst_ok(f, ip, t) and a_val(f, ip, t) and b_val(f, ip, t)
    }
    ClIntUn => { kty_is_int(t) and dst_ok(f, ip, t) and a_val(f, ip, t) }
    ClWidth => { kty_is_int(t) and kty_is_int(i_from(ip)) and dst_ok(f, ip, t) and a_val(f, ip, i_from(ip)) }
    ClTrunc => { kty_is_bool(t) and kty_is_int(i_from(ip)) and dst_ok(f, ip, t) and a_val(f, ip, i_from(ip)) }
    ClCmp => {
      scalar := kty_is_int(t) or kty_is_bool(t) or kty_is_ptr(t)
      scalar and not cc_is_none(i_cc(ip)) and dst_ok(f, ip, Kty.KBool) and a_val(f, ip, t) and b_val(f, ip, t)
    }
    ClFCmp => { kty_is_float(t) and not cc_is_none(i_cc(ip)) and dst_ok(f, ip, Kty.KBool) and a_val(f, ip, t) and b_val(f, ip, t) }
    ClFBin => { kty_is_float(t) and dst_ok(f, ip, t) and a_val(f, ip, t) and b_val(f, ip, t) }
    ClFUn => { kty_is_float(t) and dst_ok(f, ip, t) and a_val(f, ip, t) }
    ClConv => { v1_conv(f, ip) }
    ClLoad => { not kty_is_none(t) and dst_ok(f, ip, t) and addr_ok(f, i_ak(ip), i_av(ip)) }
    ClStore => { not kty_is_none(t) and no_dst(ip) and addr_ok(f, i_ak(ip), i_av(ip)) and b_val(f, ip, t) }
    ClBSwap => { kty_is_int(t) and dst_ok(f, ip, t) and a_val(f, ip, t) }
    ClMem => {
      if not no_dst(ip) or not addr_ok(f, i_ak(ip), i_av(ip)) { return false }
      if op_is_copy(i_op(ip)) { return addr_ok(f, i_bk(ip), i_bv(ip)) }
      opndk_is_none(i_bk(ip))
    }
    ClGep => { dst_ok(f, ip, Kty.KPtr) and a_val(f, ip, Kty.KPtr) and b_val(f, ip, Kty.KI64) }
    ClBound => { no_dst(ip) and a_val(f, ip, Kty.KI64) and b_val(f, ip, Kty.KI64) }
    ClCall => { v1_call(f, ip) }
    ClOpen => {
      if not no_dst(ip) { return false }
      if region_is_if(op_region(i_op(ip))) { return a_val(f, ip, Kty.KBool) }
      opndk_is_none(i_ak(ip))
    }
    ClElse | ClEnd => { no_dst(ip) and opndk_is_none(i_ak(ip)) }
    ClBr => {
      if not no_dst(ip) { return false }
      if op_is_brif(i_op(ip)) { return a_val(f, ip, Kty.KBool) }
      opndk_is_none(i_ak(ip))
    }
    ClSwitch => { no_dst(ip) and opndk_is_vreg(i_ak(ip)) and vreg_in(f, i_av(ip)) and kty_is_int(vreg_ty(f, usize(i_av(ip)))) }
    ClRet => {
      if not no_dst(ip) { return false }
      if fn_has_ret(f) { return a_val(f, ip, fn_ret_ty(f)) }
      opndk_is_none(i_ak(ip))
    }
    ClTrap => {
      if not no_dst(ip) { return false }
      if op_is_trapif(i_op(ip)) { return a_val(f, ip, Kty.KBool) }
      opndk_is_none(i_ak(ip))
    }
  }
}

## ── V3: canonical narrow form ──
## The inclusive range a narrow `const` of `bytes` width and signedness `s` may hold.
const_fits := fn(x : i64, bytes : u64, s : Sgn) -> bool {
  if bytes >= 8 { return true }
  bits : u64 = bytes * 8
  span : i64 = i64(shl(u64(1), bits))
  match s {
    SgS => { half : i64 = span / 2; x >= 0 - half and x < half }
    SgU | SgNone => { x >= 0 and x < span }
  }
}
v3_inst := fn(f : ptr(mut IrFn), ip : ptr(mut IrInst)) -> bool {
  if not opndk_is_vreg(i_dk(ip)) or not vreg_in(f, i_dv(ip)) { return true }
  t : Kty = vreg_ty(f, usize(i_dv(ip)))
  if not kty_is_narrow(t) { return true }
  if not op_keeps_canonical(i_op(ip)) { return false }
  match op_class(i_op(ip)) {
    ClConst => { const_fits(i_av(ip), kty_bytes(t), vreg_sg(f, usize(i_dv(ip)))) }
    ClAddr | ClMov | ClIntBin | ClIntUn | ClWidth | ClTrunc | ClCmp | ClFCmp | ClFBin | ClFUn | ClConv | ClLoad
      | ClStore | ClBSwap | ClMem | ClGep | ClBound | ClCall | ClOpen | ClElse | ClEnd | ClBr | ClSwitch | ClRet
      | ClTrap => { true }
  }
}

## ── V4: signedness ──
sg_known := fn(s : Sgn) -> bool { not sgn_is_none(s) }
## An op that needs a sign spells one, and it is `want`.
sg_spelled := fn(ip : ptr(mut IrInst), want : Sgn) -> bool { sg_known(i_sg(ip)) and sgn_eq(i_sg(ip), want) }
## An immediate operand has no signedness of its own: it takes the one `dflt` names (the result's for
## arithmetic, the other operand's for a compare, the spelled one for a width or conversion op).
a_sgd := fn(f : ptr(mut IrFn), ip : ptr(mut IrInst), dflt : Sgn) -> Sgn { k : OpndK = i_ak(ip); opnd_sg(f, k, i_av(ip), dflt) }
b_sgd := fn(f : ptr(mut IrFn), ip : ptr(mut IrInst), dflt : Sgn) -> Sgn { k : OpndK = i_bk(ip); opnd_sg(f, k, i_bv(ip), dflt) }
v4_intbin := fn(f : ptr(mut IrFn), ip : ptr(mut IrInst)) -> bool {
  sd : Sgn = dst_sg(f, ip)
  if not sgn_eq(a_sgd(f, ip, sd), sd) { return false }
  if not is_shift(i_op(ip)) and not sgn_eq(b_sgd(f, ip, sd), sd) { return false }
  if op_needs_sign(i_op(ip)) or mode_is_chk(i_md(ip)) { return sg_spelled(ip, sd) }
  true
}
## The signedness a compare works at: its first vreg operand's.
cmp_sg := fn(f : ptr(mut IrFn), ip : ptr(mut IrInst)) -> Sgn {
  if opndk_is_vreg(i_ak(ip)) { return a_sgd(f, ip, i_sg(ip)) }
  b_sgd(f, ip, i_sg(ip))
}
v4_class := fn(f : ptr(mut IrFn), ip : ptr(mut IrInst), c : OpClass) -> bool {
  match c {
    ClIntBin => { v4_intbin(f, ip) }
    ClIntUn => {
      sd : Sgn = dst_sg(f, ip)
      if not sgn_eq(a_sgd(f, ip, sd), sd) { return false }
      if mode_is_chk(i_md(ip)) { return sg_spelled(ip, sd) }
      true
    }
    ClMov | ClBSwap => { sd2 : Sgn = dst_sg(f, ip); sgn_eq(a_sgd(f, ip, sd2), sd2) }
    ClConst => {
      if kty_is_int(i_ty(ip)) { return sg_spelled(ip, dst_sg(f, ip)) }
      sgn_is_none(i_sg(ip))
    }
    ClLoad => {
      if kty_is_int(i_ty(ip)) { return sg_spelled(ip, dst_sg(f, ip)) }
      sgn_is_none(i_sg(ip))
    }
    ClWidth => { sg_spelled(ip, a_sgd(f, ip, i_sg(ip))) }
    ClCmp => {
      if not kty_is_int(i_ty(ip)) { return sgn_is_none(i_sg(ip)) }
      sc : Sgn = cmp_sg(f, ip)
      if not sgn_eq(a_sgd(f, ip, sc), sc) or not sgn_eq(b_sgd(f, ip, sc), sc) { return false }
      if cc_is_ordering(i_cc(ip)) { return sg_spelled(ip, sc) }
      sgn_is_none(i_sg(ip)) or sgn_eq(i_sg(ip), sc)
    }
    ClConv => { v4_conv(f, ip) }
    ClAddr | ClTrunc | ClFCmp | ClFBin | ClFUn | ClStore | ClMem | ClGep | ClBound | ClCall | ClOpen | ClElse | ClEnd
      | ClBr | ClSwitch | ClRet | ClTrap => { true }
  }
}
v4_conv := fn(f : ptr(mut IrFn), ip : ptr(mut IrInst)) -> bool {
  match i_op(ip) {
    OpIToF => { sg_spelled(ip, a_sgd(f, ip, i_sg(ip))) }
    OpFToI => { sg_spelled(ip, dst_sg(f, ip)) }
    OpFExt | OpFDemote | OpBits | OpConst | OpFConst | OpAddrSym | OpAddrFrame | OpFnAddr | OpMov | OpAdd | OpSub
      | OpMul | OpDiv | OpRem | OpAnd | OpOr | OpXor | OpNot | OpNeg | OpShl | OpShr | OpRotl | OpRotr | OpExt | OpFit
      | OpTrunc | OpCmp | OpFCmp | OpFAdd | OpFSub | OpFMul | OpFDiv | OpFNeg | OpLoad | OpStore | OpBSwap | OpCopy
      | OpZero | OpGep | OpBound | OpCall | OpCallInd | OpCallC | OpSyscall | OpBlock | OpLoop | OpIf | OpElse | OpUnch
      | OpEnd | OpBr | OpBrIf | OpSwitch | OpRet | OpTrap | OpTrapIf => { true }
  }
}

## ── V6: memory ──
## A frame-object access `[ $k + off ]` of `width` bytes lies inside object `k`.
frame_access_ok := fn(f : ptr(mut IrFn), k : OpndK, v : i64, off : i64, width : u64) -> bool {
  if not opndk_is_frame(k) { return true }
  if v < 0 or usize(v) >= fn_nframes(f) { return false }
  if off < 0 { return false }
  u64(off) + width <= u64(frame_bytes(f, usize(v)))
}
v6_class := fn(f : ptr(mut IrFn), ip : ptr(mut IrInst), c : OpClass) -> bool {
  match c {
    ClLoad | ClStore => {
      w : u64 = kty_bytes(i_ty(ip))
      wok := w == 1 or w == 2 or w == 4 or w == 8
      wok and frame_access_ok(f, i_ak(ip), i_av(ip), i_off(ip), w)
    }
    ClMem => {
      n : u64 = u64(i_n(ip))
      frame_access_ok(f, i_ak(ip), i_av(ip), 0, n) and frame_access_ok(f, i_bk(ip), i_bv(ip), 0, n)
    }
    ClAddr => { frame_access_ok(f, i_ak(ip), i_av(ip), 0, 0) }
    ClConst | ClMov | ClIntBin | ClIntUn | ClWidth | ClTrunc | ClCmp | ClFCmp | ClFBin | ClFUn | ClConv | ClBSwap
      | ClGep | ClBound | ClCall | ClOpen | ClElse | ClEnd | ClBr | ClSwitch | ClRet | ClTrap => { true }
  }
}

## ── V8: calls ──
## Argument `j`'s vreg of the call `ip` (from the operand pool).
call_arg := fn(f : ptr(mut IrFn), ip : ptr(mut IrInst), j : usize) -> usize { pool_get(f, i_pool(ip) + j) }
v8_args_are_vregs := fn(f : ptr(mut IrFn), ip : ptr(mut IrInst)) -> bool {
  if i_pool(ip) + i_n(ip) > pool_len(f) { return false }
  mut j : usize = 0
  while j < i_n(ip) {
    if call_arg(f, ip, j) >= fn_nvregs(f) { return false }
    j = j + 1
  }
  true
}
## The most arguments of a `call_c`: every target passes them in registers, or refuses the call.
pub call_c_max := fn() -> usize { 8 }
## Whether a value of type `t` may cross a `call_c`: one integer-class word.
pub call_c_ty_ok := fn(t : Kty) -> bool { kty_is_int(t) or kty_is_bool(t) or kty_is_ptr(t) }
## A `call_c` names a symbol, never an IR function (which has this compiler's convention, not C's), and its
## argument and result vregs carry the declaration's own types, so a selector reads each width from them.
v8_call_c := fn(f : ptr(mut IrFn), ip : ptr(mut IrInst)) -> bool {
  if not opndk_is_sym(i_ak(ip)) or i_n(ip) > call_c_max() { return false }
  mut j : usize = 0
  while j < i_n(ip) {
    if not call_c_ty_ok(vreg_ty(f, call_arg(f, ip, j))) { return false }
    j = j + 1
  }
  if no_dst(ip) { return true }
  opndk_is_vreg(i_dk(ip)) and vreg_in(f, i_dv(ip)) and call_c_ty_ok(vreg_ty(f, usize(i_dv(ip))))
}
v8_call := fn(p : IrProg, f : ptr(mut IrFn), ip : ptr(mut IrInst)) -> bool {
  if not v8_args_are_vregs(f, ip) { return false }
  if op_is_call_c(i_op(ip)) { return v8_call_c(f, ip) }
  if not opndk_is_fn(i_ak(ip)) { return true }
  ci := i_av(ip)
  if ci < 0 or usize(ci) >= prog_len(p) { return false }
  g := prog_fn(p, FnId(usize(ci)))
  if i_n(ip) != fn_nparams(g) { return false }
  mut j : usize = 0
  while j < i_n(ip) {
    av := call_arg(f, ip, j)
    at : Kty = vreg_ty(f, av)
    pt : Kty = vreg_ty(g, j)
    asg : Sgn = vreg_sg(f, av)
    psg : Sgn = vreg_sg(g, j)
    if not kty_eq(at, pt) or not sgn_eq(asg, psg) { return false }
    j = j + 1
  }
  if fn_has_ret(g) {
    gsg : Sgn = fn_ret_sg(g)
    dsg : Sgn = dst_sg(f, ip)
    return dst_ok(f, ip, fn_ret_ty(g)) and sgn_eq(dsg, gsg)
  }
  no_dst(ip)
}

## ── V9: traps are located ──
v9_needs := fn(ip : ptr(mut IrInst)) -> bool {
  if mode_is_chk(i_md(ip)) { return true }
  match i_op(ip) {
    OpTrap | OpTrapIf | OpBound | OpFit => { true }
    OpConst | OpFConst | OpAddrSym | OpAddrFrame | OpFnAddr | OpMov | OpAdd | OpSub | OpMul | OpDiv | OpRem | OpAnd
      | OpOr | OpXor | OpNot | OpNeg | OpShl | OpShr | OpRotl | OpRotr | OpExt | OpTrunc | OpCmp | OpFCmp | OpFAdd
      | OpFSub | OpFMul | OpFDiv | OpFNeg | OpIToF | OpFToI | OpFExt | OpFDemote | OpBits | OpLoad | OpStore | OpBSwap
      | OpCopy | OpZero | OpGep | OpCall | OpCallInd | OpCallC | OpSyscall | OpBlock | OpLoop | OpIf | OpElse | OpUnch
      | OpEnd | OpBr | OpBrIf | OpSwitch | OpRet => { false }
  }
}
v9_inst := fn(ip : ptr(mut IrInst)) -> bool {
  if not v9_needs(ip) { return true }
  not trap_is_none(i_tk(ip)) and i_has_span(ip)
}

## ── V10: checked scope ──
v10_inst := fn(ip : ptr(mut IrInst), unch : bool) -> bool {
  if not op_has_mode(i_op(ip)) { return true }
  m : Mode = i_md(ip)
  if mode_is_chk(m) { return not unch }
  if mode_is_hw(m) { return unch }
  if mode_is_wrap(m) { return unch or i_proven(ip) }
  true
}

## Whether an instruction is a checked operation, which V10 keeps out of an `unchecked` region.
pub inst_is_checked := fn(ip : ptr(mut IrInst)) -> bool { op_has_mode(i_op(ip)) and mode_is_chk(i_md(ip)) }

## Every per-instruction rule, in rule order. `unch` is whether the instruction sits in an `unchecked`
## region (V10 needs the structure, which `verify_fn` tracks).
check_inst := fn(p : IrProg, f : ptr(mut IrFn), ip : ptr(mut IrInst), unch : bool) -> VRule {
  c : OpClass = op_class(i_op(ip))
  if not v1_mode(ip) { return VRule.V1 }
  if not v1_class(f, ip, c) { return VRule.V1 }
  if not v3_inst(f, ip) { return VRule.V3 }
  if not v4_class(f, ip, c) { return VRule.V4 }
  if not v6_class(f, ip, c) { return VRule.V6 }
  if class_is_call(c) and not v8_call(p, f, ip) { return VRule.V8 }
  if not v9_inst(ip) { return VRule.V9 }
  if not v10_inst(ip, unch) { return VRule.V10 }
  VRule.VOk
}
class_is_call := fn(c : OpClass) -> bool {
  match c {
    ClCall => { true }
    ClConst | ClAddr | ClMov | ClIntBin | ClIntUn | ClWidth | ClTrunc | ClCmp | ClFCmp | ClFBin | ClFUn | ClConv
      | ClLoad | ClStore | ClBSwap | ClMem | ClGep | ClBound | ClOpen | ClElse | ClEnd | ClBr | ClSwitch | ClRet | ClTrap => { false }
  }
}

## ── V2: every vreg's type is a kernel type with the signedness its kind carries ──
v2_fn := fn(f : ptr(mut IrFn)) -> bool {
  mut v : usize = 0
  n := fn_nvregs(f)
  while v < n {
    t : Kty = vreg_ty(f, v)
    if kty_is_none(t) { return false }
    if kty_is_int(t) == sgn_is_none(vreg_sg(f, v)) { return false }
    v = v + 1
  }
  if fn_has_ret(f) {
    rt0 : Kty = fn_ret_ty(f)
    if kty_is_none(rt0) or kty_is_int(rt0) == sgn_is_none(fn_ret_sg(f)) { return false }
  }
  true
}

## ── the structural walk: V5 (definite assignment), V7 (control) and the `unchecked` scope for V10 ──
##
## Definite assignment is a structured forward dataflow over one bit per vreg (a word per vreg, in a
## block of the verifier's arena). `reach` is whether the current point is reachable; at an
## unreachable point nothing is checked (the set there is "everything"). A region records what it
## needs on a stack of `RFrame`s:
##   block  — the meet of the states at every `br` to it (its exits);
##   loop   — nothing: `br` restarts it, and falling off its end continues after it (wasm's rule);
##   if     — the state at its entry (the else-arm starts from it) and, after `else`, the then-arm's end;
##   unchecked — nothing but the scope flag.
## The meet of two states is the intersection of their sets when both are reachable, the reachable
## one's set otherwise.
RFrame := struct {
  rk : RegionK, lbl : usize, unch : bool,
  entry : ptr(mut u8), entry_reach : bool,
  other : ptr(mut u8), other_reach : bool, seen_else : bool,
}
## unchecked-ok: `rframe_ptr` reads back a word `verify_fn` pushed from a `ptr(mut RFrame)`.
rframe_ptr := fn(w : usize) -> ptr(mut RFrame) { unchecked bitcast(ptr(mut RFrame), w) }
rf_rk := fn(fp : ptr(mut RFrame)) -> RegionK { fr : RFrame = deref(fp); fr.rk }
rf_lbl := fn(fp : ptr(mut RFrame)) -> usize { fr : RFrame = deref(fp); fr.lbl }
rf_unch := fn(fp : ptr(mut RFrame)) -> bool { fr : RFrame = deref(fp); fr.unch }
rf_entry := fn(fp : ptr(mut RFrame)) -> ptr(mut u8) { fr : RFrame = deref(fp); fr.entry }
rf_entry_reach := fn(fp : ptr(mut RFrame)) -> bool { fr : RFrame = deref(fp); fr.entry_reach }
rf_other := fn(fp : ptr(mut RFrame)) -> ptr(mut u8) { fr : RFrame = deref(fp); fr.other }
rf_other_reach := fn(fp : ptr(mut RFrame)) -> bool { fr : RFrame = deref(fp); fr.other_reach }
rf_seen_else := fn(fp : ptr(mut RFrame)) -> bool { fr : RFrame = deref(fp); fr.seen_else }

## One definite-assignment set: `n` words, all clear.
vda_new := fn(in out a : rt::Arena, n : usize) -> ptr(mut u8) {
  mut w := n
  if w == 0 { w = 1 }
  d := bump_ptr(a, w * 8)
  mut i : usize = 0
  while i < w { deref(word_at(d, i)) = 0; i = i + 1 }
  d
}
vda_has := fn(d : ptr(mut u8), i : usize) -> bool { deref(word_at(d, i)) != 0 }
vda_set := fn(d : ptr(mut u8), i : usize) { deref(word_at(d, i)) = 1 }
vda_copy := fn(in out a : rt::Arena, s : ptr(mut u8), n : usize) -> ptr(mut u8) {
  d := vda_new(a, n)
  mut i : usize = 0
  while i < n { deref(word_at(d, i)) = deref(word_at(s, i)); i = i + 1 }
  d
}
## `into &= other`, in place.
vda_meet := fn(into : ptr(mut u8), other : ptr(mut u8), n : usize) {
  mut i : usize = 0
  while i < n {
    if deref(word_at(other, i)) == 0 { deref(word_at(into, i)) = 0 }
    i = i + 1
  }
}

## Is operand (k, v) — when it is a vreg — assigned in `cur`?
read_ok := fn(k : OpndK, v : i64, cs : ptr(mut u8)) -> bool {
  if not opndk_is_vreg(k) { return true }
  vda_has(cs, usize(v))
}
## V5 — every vreg the instruction READS is assigned: `a` and `b`, a call's or a switch's pool run.
reads_ok := fn(f : ptr(mut IrFn), ip : ptr(mut IrInst), cs : ptr(mut u8)) -> bool {
  if not read_ok(i_ak(ip), i_av(ip), cs) or not read_ok(i_bk(ip), i_bv(ip), cs) { return false }
  if class_is_call(op_class(i_op(ip))) {
    mut j : usize = 0
    while j < i_n(ip) {
      if not vda_has(cs, call_arg(f, ip, j)) { return false }
      j = j + 1
    }
  }
  true
}

## The innermost open region labelled `l`, searched outward — `br`'s target (V7).
find_label := fn(stack : ptr(mut WBuf), l : usize) -> Option(u64) {
  mut i := wb_len(stack)
  while i > 0 {
    i = i - 1
    fp := rframe_ptr(wb_get(stack, i))
    if region_has_label(rf_rk(fp)) and rf_lbl(fp) == l { return Option(u64).Some(u64(i)) }
  }
  Option(u64).None
}
## A `br` (or a `switch` arm) to label `l` from state (state, reach): a block records the state as one
## of its exits. Answers whether the target is an enclosing labelled region.
branch_to := fn(stack : ptr(mut WBuf), in out a : rt::Arena, l : usize, cs : ptr(mut u8), reach : bool, n : usize) -> bool {
  hit : Option(u64) = find_label(stack, l)
  match hit {
    Some(i) => {
      fp := rframe_ptr(wb_get(stack, usize(i)))
      if reach and not region_is_loop(rf_rk(fp)) {
        if rf_other_reach(fp) { vda_meet(rf_other(fp), cs, n) } else {
          cp := vda_copy(a, cs, n)
          deref(fp).other = cp
          deref(fp).other_reach = true
        }
      }
      true
    }
    None => { false }
  }
}

## The per-function verification. Answers the first broken rule, `VOk` when none is.
pub verify_fn := fn(p : IrProg, f : ptr(mut IrFn), in out a : rt::Arena) -> VRule {
  V_AT = 0
  if not v2_fn(f) { return VRule.V2 }
  nv := fn_nvregs(f)
  ni := fn_ninst(f)
  nl := fn_nlabels(f)
  mut cs := vda_new(a, nv)
  mut pi : usize = 0
  while pi < fn_nparams(f) { vda_set(cs, pi); pi = pi + 1 }
  mut reach := true
  mut after_term := false
  seen := vda_new(a, nl)
  stack := wb_new(a, 8)
  mut i : usize = 0
  while i < ni {
    V_AT = i
    ip := fn_inst(f, i)
    o : Op = i_op(ip)
    c : OpClass = op_class(o)
    mut unch := false
    if wb_len(stack) > 0 { unch = rf_unch(rframe_ptr(wb_get(stack, wb_len(stack) - 1))) }
    ## V7 — nothing follows a terminator in a sequence.
    if after_term and not class_dedents(c) { return VRule.V7 }
    after_term = op_is_terminator(o)
    r := check_inst(p, f, ip, unch)
    if not vrule_is_ok(r) { return r }
    ## V5 — reads before the region/branch bookkeeping (an `if`'s condition is read at its entry).
    if reach and not reads_ok(f, ip, cs) { return VRule.V5 }
    if class_is_open(c) {
      rk : RegionK = op_region(o)
      if region_has_label(rk) {
        l := i_lbl(ip)
        if l >= nl or vda_has(seen, l) { return VRule.V7 }
        vda_set(seen, l)
      }
      ep := vda_copy(a, cs, nv)
      hp := bump_ptr(a, size(RFrame))
      ## unchecked-ok: a fresh arena block of `size(RFrame)` bytes is exactly one `RFrame` record.
      fp : ptr(mut RFrame) = unchecked bitcast(ptr(mut RFrame), hp)
      nf := RFrame(rk = rk, lbl = i_lbl(ip), unch = unch or region_is_unch(rk), entry = ep, entry_reach = reach,
                   other = ep, other_reach = false, seen_else = false)
      deref(fp) = nf
      k := wb_push(stack, a, ptr_word(hp))
    } else if class_is_else(c) {
      if wb_len(stack) == 0 { return VRule.V7 }
      fp := rframe_ptr(wb_get(stack, wb_len(stack) - 1))
      if not region_is_if(rf_rk(fp)) or rf_seen_else(fp) { return VRule.V7 }
      deref(fp).other = cs
      deref(fp).other_reach = reach
      deref(fp).seen_else = true
      cs = vda_copy(a, rf_entry(fp), nv)
      reach = rf_entry_reach(fp)
    } else if class_is_end(c) {
      if wb_len(stack) == 0 { return VRule.V7 }
      fp := rframe_ptr(wb_get(stack, wb_len(stack) - 1))
      deref(stack).len = wb_len(stack) - 1
      rk2 : RegionK = rf_rk(fp)
      ## The state the region's end meets with the fall-through: an `if` without `else` meets its entry,
      ## an `if` with one meets the then-arm's end, a block meets its exits; a loop and `unchecked` none.
      mut mo := rf_other(fp)
      mut mr := rf_other_reach(fp)
      if region_is_if(rk2) and not rf_seen_else(fp) { mo = rf_entry(fp); mr = rf_entry_reach(fp) }
      if region_is_loop(rk2) or region_is_unch(rk2) { mr = false }
      if mr {
        if reach { vda_meet(cs, mo, nv) } else { cs = vda_copy(a, mo, nv); reach = true }
      }
    } else if class_is_br(c) {
      if not branch_to(stack, a, i_lbl(ip), cs, reach, nv) { return VRule.V7 }
      if op_is_terminator(o) { reach = false }
    } else if class_is_switch(c) {
      mut j : usize = 0
      while j < i_n(ip) {
        if not branch_to(stack, a, pool_get(f, i_pool(ip) + j * 2 + 1), cs, reach, nv) { return VRule.V7 }
        j = j + 1
      }
      if not branch_to(stack, a, i_lbl(ip), cs, reach, nv) { return VRule.V7 }
      reach = false
    } else if op_is_terminator(o) {
      reach = false
    } else if opndk_is_vreg(i_dk(ip)) {
      vda_set(cs, usize(i_dv(ip)))
    }
    i = i + 1
  }
  V_AT = ni
  if wb_len(stack) != 0 { return VRule.V7 }
  if fn_has_ret(f) and reach { return VRule.V7 }
  VRule.VOk
}
class_is_open := fn(c : OpClass) -> bool {
  match c {
    ClOpen => { true }
    ClConst | ClAddr | ClMov | ClIntBin | ClIntUn | ClWidth | ClTrunc | ClCmp | ClFCmp | ClFBin | ClFUn | ClConv
      | ClLoad | ClStore | ClBSwap | ClMem | ClGep | ClBound | ClCall | ClElse | ClEnd | ClBr | ClSwitch | ClRet | ClTrap => { false }
  }
}
class_is_else := fn(c : OpClass) -> bool {
  match c {
    ClElse => { true }
    ClConst | ClAddr | ClMov | ClIntBin | ClIntUn | ClWidth | ClTrunc | ClCmp | ClFCmp | ClFBin | ClFUn | ClConv
      | ClLoad | ClStore | ClBSwap | ClMem | ClGep | ClBound | ClCall | ClOpen | ClEnd | ClBr | ClSwitch | ClRet | ClTrap => { false }
  }
}
class_is_end := fn(c : OpClass) -> bool {
  match c {
    ClEnd => { true }
    ClConst | ClAddr | ClMov | ClIntBin | ClIntUn | ClWidth | ClTrunc | ClCmp | ClFCmp | ClFBin | ClFUn | ClConv
      | ClLoad | ClStore | ClBSwap | ClMem | ClGep | ClBound | ClCall | ClOpen | ClElse | ClBr | ClSwitch | ClRet | ClTrap => { false }
  }
}
class_is_br := fn(c : OpClass) -> bool {
  match c {
    ClBr => { true }
    ClConst | ClAddr | ClMov | ClIntBin | ClIntUn | ClWidth | ClTrunc | ClCmp | ClFCmp | ClFBin | ClFUn | ClConv
      | ClLoad | ClStore | ClBSwap | ClMem | ClGep | ClBound | ClCall | ClOpen | ClElse | ClEnd | ClSwitch | ClRet | ClTrap => { false }
  }
}
class_is_switch := fn(c : OpClass) -> bool {
  match c {
    ClSwitch => { true }
    ClConst | ClAddr | ClMov | ClIntBin | ClIntUn | ClWidth | ClTrunc | ClCmp | ClFCmp | ClFBin | ClFUn | ClConv
      | ClLoad | ClStore | ClBSwap | ClMem | ClGep | ClBound | ClCall | ClOpen | ClElse | ClEnd | ClBr | ClRet | ClTrap => { false }
  }
}

## Verify every function of a program; print a located internal error for the first failure of each.
## Answers the number of functions that failed.
pub verify_prog := fn(p : IrProg, in out a : rt::Arena, in out sb : rt::StrBuf) -> usize {
  mut bad : usize = 0
  mut i : usize = 0
  while i < prog_len(p) {
    f := prog_fn(p, FnId(i))
    r := verify_fn(p, f, a)
    if not vrule_is_ok(r) {
      put(sb, "alatyr: internal: IR verify ")
      put_rule(sb, r)
      put(sb, " in ")
      put_fn_name(sb, f)
      put(sb, " at inst ")
      put_u(sb, V_AT)
      put(sb, "\n")
      bad = bad + 1
    }
    i = i + 1
  }
  bad
}

## ───────────────────────────── the builder's refusals ─────────────────────────────
##
## The builder (`ir::build`, slice 1: `docs/ir-slice-1.md` §2) is the one place a language construct
## becomes IR (§3.1). For a function it cannot build it answers `NotYet(construct, span)` naming the
## first construct outside its subset, and the target keeps its legacy emitter (§7.1 rule 1,
## function-level fallback per D7). The construct names are the AST's own variant names, so a later
## slice claims its reasons exactly (`scripts/ir_census.sh` ranks them).

## The construct a `NotYet` names.
pub Construct := enum {
  CGeneric, CEmpty, CSignature, CBodyless,
  ## #1994 (docs/ir.md §7.2, slice 6 for x86): a generic INSTANCE outside the slice the builder takes,
  ## by cause (`ir::build`'s `build_inst`). An instance the x86 selector's label check declines
  ## (`x86_inst_label_ok`) is never built, so it has no construct here.
  CInstTArg, CInstSig, CInstSpell,
  ## The signature family (#683, `docs/ir-slice-3.md` §12): `CSignature` was ONE label for every
  ## refused parameter and result shape, so the census could not say which shape dominates and a slice
  ## could be cut for 12 paths. Each arm below is the shape the builder actually met; `CSignature`
  ## stays as the label of a refusal no shape was found for, so an unclassified refusal is visible
  ## rather than folded into a family.
  ## The aggregate-result family (#1033): one arm per cause `ir::build`'s `ib_agg_ret` refuses, so the
  ## census ranks the causes instead of one label that named width for all of them.
  CSigResultEmpty, CSigResultLevered, CSigResultUnresolved, CSigResultGeneric,
  CSigResultArrayField, CSigResultNarrowField, CSigResultBrandField, CSigResultFloatField, CSigResultAggField,
  CSigResultView, CSigResultArray, CSigResultScalarAlias, CSigResultFloat, CSigResultFnType, CSigResultNever,
  CSigResultEnumInstance, CSigResultEnum, CSigResultTuple,
  ## IR-41 (#1786): a WORD-tier struct result whose fields the convention now takes, refused where the
  ## IR's layout and the legacy emitters' could part (`ib_agg_ret_struct`).
  CSigResultSlots, CSigResultChildLayout, CSigResultEnumField,
  CSigParamMode, CSigParamTaken, CSigParamLevered, CSigParamNestedField,
  ## IR-39 (#1786): the child kinds a struct parameter's nested field is still refused for, by name.
  CSigParamNestedNarrow, CSigParamNestedFolded, CSigParamNestedEnumAgg,
  CSigParamPadded, CSigParamUnresolved, CSigParamFloat, CSigSyscall,
  SAssign, SWhile, SFieldAssign, SReturn, SIf, SMatch, SFor, SDerefAssign, SIndexAssign, SIndexFieldAssign,
  SFieldPathAssign, SLoop, SBreak, SContinue, SExprStmt, SCompIf, SCompFor, SCompMatch, SCompForRange,
  SUnchecked, SAllocWith,
  ## The call family: one arm per cause a call is refused for (`ir::build`'s `ib_callee` and the call
  ## builders), so the census ranks the causes. `ECall` stays the label of a refusal at a call that no
  ## cause was found for, so an unclassified one shows up as a row of its own.
  ECallGeneric, ECallOverload, ECallBuiltin, ECallFnValue, ECallQualified, ECallMethod, ECallTypeName,
  ECallUnresolved, ECallArity, ECallManyArgs, ECallExtern, ECallResult, ECallResultAgg, ECallAggValue,
  ECallArgMode, ECallArgType, ECallConvert, ECallCast, ECallBrand, ECallRequire, ECallLayoutQ, ECallAggPos, ECallDefer, ECallUnbound, ECallStrAtAddr, ECallPanic,
  ## IR-40 (#1786): a generic callee's instance is called only with every type argument written and
  ## an instance signature in the scalar convention; each other case is refused by its own cause.
  ECallGenericImplicit, ECallGenericTArg, ECallGenericSig, ECallGenericLegacy,
  ## The assignment family: one arm per cause an `x = e` / `x := e` / `mut x : T` statement is refused for
  ## (`ir::build`'s `ib_bs_assign` and the declaration and store builders it hands to), as for calls.
  ## `SAssign` stays the label of an assignment refused for a cause with no arm of its own.
  SAssignTakenNarrow, SAssignArrInf, SAssignRefParam, SAssignRefAlias, SAssignView, SAssignStr, SAssignArrParam,
  SAssignGlobal, SAssignUnbound, SAssignArrLit, SAssignAggNamed, SAssignAggInfer, SAssignAggBound,
  SAssignAgArr, SAssignUninit, SAssignViewElem, SAssignFloat, SAssignNoKernel, SAssignInitCall,
  SAssignInitName, SAssignInitPlace, SAssignInitLit, SAssignInitTry, SAssignInitBranch,
  ENum, EBoolLit, EVar, EBin, EIf, EMatch, ECall, EStructLit, EField, EEnumLit, EAddrOf, EDeref,
  ## The `deref` family (#1723): `EDeref` stays the label of a refusal no cause was found for.
  EDerefPointee, EDerefUnlaid, EDerefTier, EDerefLevered, EDerefNested, EDerefNarrow, EDerefForeign,
  ## Address arithmetic (IR-36): `EBin` stays the label of a refusal no cause was found for.
  EBinPtrOp, EBinPtrOffset, EBinViewEq,
  ## IR-39 (#1786): the child kinds a pointee's nested field is still refused for, by name.
  EDerefNestedNarrow, EDerefNestedFolded, EDerefNestedEnumAgg,
  EStrLit, EArrayLit, EIndex, ETry, EFloatLit, ESlice, ECompField, EUnchecked, ELambda, EFnRef, EBitcast, ELoop,
}
pub construct_name := fn(c : Construct) -> str {
  match c {
    CGeneric => { "generic function (needs a mono instance)" }; CEmpty => { "empty body" }
    CInstTArg => { "generic instance: a type argument that is not a built-in scalar or pointer name, nor a struct or enum name" }
    CInstSig => { "generic instance: a parameter or result outside the scalar convention" }
    CInstSpell => { "generic instance: the body spells a type parameter or holds a comptime/lambda construct" }
    CSignature => { "signature (a parameter or result that is not a kernel scalar)" }
    CSigResultEmpty => { "signature: aggregate result with no fields" }
    CSigResultLevered => { "signature: byte-layout (@packed/@offset/@endian or narrow-tier) struct result" }
    CSigResultUnresolved => { "signature: result type names nothing the builder resolves here" }
    CSigResultGeneric => { "signature: generic struct result" }
    CSigResultArrayField => { "signature: struct result with a fixed-array field" }
    CSigResultNarrowField => { "signature: struct result with a sub-word scalar field" }
    CSigResultBrandField => { "signature: struct result with a brand or alias field the builder does not follow" }
    CSigResultFloatField => { "signature: struct result with a floating-point field" }
    CSigResultAggField => { "signature: struct result with a field whose type is not a scalar" }
    CSigResultSlots => { "signature: struct result whose fields are not laid out word after word" }
    CSigResultChildLayout => { "signature: struct result with a struct field not stored word by word" }
    CSigResultEnumField => { "signature: struct result with an enum field that is generic or folded or holds an aggregate" }
    CSigResultView => { "signature: view result the builder cannot type" }
    CSigResultArray => { "signature: fixed-array result" }
    CSigResultScalarAlias => { "signature: result is a scalar through a type alias the builder does not follow" }
    CSigResultFloat => { "signature: floating-point result" }
    CSigResultFnType => { "signature: function-type result" }
    CSigResultNever => { "signature: Never result" }
    CSigResultEnumInstance => { "signature: generic enum instance result the builder cannot lay out" }
    CSigResultEnum => { "signature: enum result the builder cannot lay out" }
    CSigResultTuple => { "signature: tuple result" }
    CSigParamMode => { "signature: parameter with a mode (in/out/by-ref)" }
    CSigParamTaken => { "signature: address-taken aggregate parameter" }
    CSigParamLevered => { "signature: @packed/@offset/@endian (byte-layout) struct parameter" }
    CSigParamNestedField => { "signature: struct parameter with an array or aggregate field" }
    CSigParamNestedNarrow => { "signature: struct parameter with an aggregate field and a signed or nested sub-word scalar" }
    CSigParamNestedFolded => { "signature: struct parameter with a niche-folded Option(ptr) field" }
    CSigParamNestedEnumAgg => { "signature: struct parameter with an enum field holding an aggregate payload" }
    CSigParamPadded => { "signature: padded struct parameter" }
    CSigParamUnresolved => { "signature: parameter type names no struct or enum resolvable here" }
    CSigParamFloat => { "signature: floating-point parameter" }
    CSigSyscall => { "signature: a syscall declaration the builder cannot tramp" }
    CBodyless => { "a declaration with no body (an `@extern` import: slice 2's `call_c`)" }
    SAssign => { "stmt Assign" }; SWhile => { "stmt While" }; SFieldAssign => { "stmt FieldAssign" }
    SReturn => { "stmt Return" }; SIf => { "stmt If" }; SMatch => { "stmt Match" }; SFor => { "stmt For" }
    SDerefAssign => { "stmt DerefAssign" }; SIndexAssign => { "stmt IndexAssign" }
    SIndexFieldAssign => { "stmt IndexFieldAssign" }; SFieldPathAssign => { "stmt FieldPathAssign" }
    SLoop => { "stmt Loop" }; SBreak => { "stmt Break" }; SContinue => { "stmt Continue" }
    SExprStmt => { "stmt ExprStmt" }; SCompIf => { "stmt CompIf" }; SCompFor => { "stmt CompFor" }
    SCompMatch => { "stmt CompMatch" }; SCompForRange => { "stmt CompForRange" }
    SUnchecked => { "stmt Unchecked" }; SAllocWith => { "stmt AllocWith" }
    ENum => { "expr Num" }; EBoolLit => { "expr BoolLit" }; EVar => { "expr Var" }; EBin => { "expr Bin" }
    EIf => { "expr If" }; EMatch => { "expr Match" }; ECall => { "expr Call" }; EStructLit => { "expr StructLit" }
    EField => { "expr Field" }; EEnumLit => { "expr EnumLit" }; EAddrOf => { "expr AddrOf" }
    EDeref => { "expr Deref" }
    EDerefPointee => { "expr Deref: pointee type neither spelled by the operand's declaration nor recorded by sema" }
    EDerefUnlaid => { "expr Deref: pointee aggregate the builder does not lay out" }
    EDerefTier => { "expr Deref: struct pointee not laid out one word per field" }
    EDerefLevered => { "expr Deref: @packed struct pointee" }
    EDerefNested => { "expr Deref: struct pointee with an array or aggregate field" }
    EDerefNarrow => { "expr Deref: scalar narrower than a word through a pointer" }
    EDerefNestedNarrow => { "expr Deref: struct pointee with a sub-word scalar in a nested aggregate field" }
    EDerefNestedFolded => { "expr Deref: struct pointee with a niche-folded Option(ptr) field" }
    EDerefNestedEnumAgg => { "expr Deref: struct pointee with an enum field holding an aggregate payload" }
    EDerefForeign => { "expr Deref: pointee type written in another module and not proven to be the same type in this module" }
    EBinPtrOp => { "expr Bin: pointer arithmetic other than `p + n`" }
    EBinPtrOffset => { "expr Bin: pointer offset that is not an unsigned integer" }
    EBinViewEq => { "expr Bin: equality of views other than `str`" }
    EStrLit => { "expr StrLit" }; EArrayLit => { "expr ArrayLit" }
    EIndex => { "expr Index" }; ETry => { "expr Try" }; EFloatLit => { "expr FloatLit" }; ESlice => { "expr Slice" }
    ECompField => { "expr CompField" }; EUnchecked => { "expr Unchecked" }; ELambda => { "expr Lambda" }
    EFnRef => { "expr FnRef" }; EBitcast => { "expr Bitcast" }; ELoop => { "expr Loop" }
    ECallGeneric => { "call: generic callee (needs a mono instance)" }
    ECallOverload => { "call: several functions of that name (an overload set)" }
    ECallBuiltin => { "call: built-in or intrinsic callee" }
    ECallFnValue => { "call: callee is a value rather than a function declaration" }
    ECallQualified => { "call: qualified callee that resolves to no function here" }
    ECallMethod => { "call: method form whose callee resolves to no function here" }
    ECallTypeName => { "call: callee names a type" }
    ECallUnresolved => { "call: callee resolves to no declaration" }
    ECallArity => { "call: argument count differs from the callee's parameter count" }
    ECallManyArgs => { "call: more than thirty-two arguments" }
    ECallExtern => { "call: extern callee (slice 2's call_c)" }
    ECallResult => { "call: callee result is neither a kernel scalar nor a register-returned aggregate" }
    ECallResultAgg => { "call: aggregate result of a type the builder does not lay out" }
    ECallAggValue => { "call: aggregate result where a scalar is due" }
    ECallArgMode => { "call: argument to an out/in out parameter that is not a place the builder passes" }
    ECallArgType => { "call: argument to a parameter whose type or mode the convention does not pass" }
    ECallConvert => { "call: @convert inside unchecked or of a generic conversion" }
    ECallCast => { "call: scalar conversion to or from a non-integer or with other than one argument" }
    ECallBrand => { "call: brand or required-type construction the builder does not build" }
    ECallRequire => { "call: @require predicate the builder does not call" }
    ECallLayoutQ => { "call: size/align of a bound value or a type the builder does not lay out" }
    ECallAggPos => { "call: in aggregate position with no aggregate result the builder receives" }
    ECallDefer => { "call: defer marker (the deferred-exit drain is not built)" }
    ECallStrAtAddr => { "call: `str_at` at an integer address (an integer-to-pointer crossing)" }
    ECallUnbound => { "call: bare name neither the calling module nor an ancestor declares or imports, declared in several modules" }
    ECallPanic => { "call: panic(msg) — message text not carried through the IR; falls back to legacy" }
    ECallGenericImplicit => { "call: generic callee whose type arguments are inferred rather than written" }
    ECallGenericTArg => { "call: generic callee with a type argument that is not a written type" }
    ECallGenericSig => { "call: generic callee whose instance has a parameter or result outside the scalar convention" }
    ECallGenericLegacy => { "call: generic callee whose instance the legacy instance pass binds to another declaration" }
    SAssignTakenNarrow => { "assign: address-taken local of a scalar narrower than a word" }
    SAssignArrInf => { "assign: whole value into an unannotated array local" }
    SAssignRefParam => { "assign: whole value into an out/in out parameter of a type the builder does not lay out" }
    SAssignRefAlias => { "assign: whole value into an out/in out parameter that an in parameter may alias" }
    SAssignView => { "assign: re-pointing a view local" }
    SAssignStr => { "assign: re-pointing a str local" }
    SAssignArrParam => { "assign: whole value into an array parameter" }
    SAssignGlobal => { "assign: module binding with no one-word scalar cell the builder stores" }
    SAssignUnbound => { "assign: name bound to nothing the builder tracks" }
    SAssignArrLit => { "declaration: array literal whose element type the builder does not lay out" }
    SAssignAggNamed => { "declaration: annotated aggregate type the builder does not lay out" }
    SAssignAggInfer => { "declaration: initializer of no aggregate type the builder lays out" }
    SAssignAggBound => { "assign: aggregate local of a type the builder does not lay out" }
    SAssignAgArr => { "declaration or assign: array of an element type the builder does not lay out" }
    SAssignUninit => { "declaration: uninitialized local of a type the builder does not lay out" }
    SAssignViewElem => { "declaration: view of an element type the builder does not lay out" }
    SAssignFloat => { "declaration: floating-point local" }
    SAssignNoKernel => { "declaration: local of a type that is no kernel scalar" }
    SAssignInitCall => { "declaration: call result of an aggregate type the builder does not lay out" }
    SAssignInitName => { "declaration: copy of a name holding no aggregate the builder lays out" }
    SAssignInitPlace => { "declaration: copy out of a field or element or pointee the builder does not type" }
    SAssignInitLit => { "declaration: struct or enum literal of a type the builder does not lay out" }
    SAssignInitTry => { "declaration: `?` of an aggregate payload" }
    SAssignInitBranch => { "declaration: aggregate value of an if or match" }
  }
}

## The AST marks an absent optional child with a null pointer. This predicate is the only place this module
## spells that null. It cannot yet be written as a `match` over `Option(ptr(T))`: matching such a parameter
## or local and dereferencing its payload SIGSEGVs on x86_64 today, on `main` and on the frozen seed (#789).
## null-ok: blocked by #789 — Decl.value, Stmt::Return's and Stmt::Break's value are null when absent.
pub expr_present := fn(e : ptr(Expr)) -> bool { unchecked bitcast(usize, e) != 0 }

## A source offset, unless it names no source position (a span a desugar synthesized, #523).
real_span := fn(s0 : usize) -> Option(u64) {
  s := ast::source_name_at(s0)
  if ast::span_is_synthetic(s) { return Option(u64).None }
  Option(u64).Some(u64(s))
}
## The leftmost source offset of an expression, when it has one.
pub expr_span := fn(e : ptr(Expr)) -> Option(u64) {
  match deref(e) {
    Expr::Num(v, s, n) => { if n == 0 { return Option(u64).None }; real_span(s) }
    Expr::BoolLit(v) => { Option(u64).None }
    Expr::Var(s, n) => { real_span(s) }
    Expr::Bin(op, l, r) => { expr_span(l) }
    Expr::If(c, t, x) => { expr_span(c) }
    Expr::Match(sc, ah) => { expr_span(sc) }
    Expr::Call(cs, cl, na, ah) => { real_span(cs) }
    Expr::StructLit(ss, sl, nf, fh) => { real_span(ss) }
    Expr::Field(b, fs, fl) => { expr_span(b) }
    Expr::EnumLit(es, el, vs, vl, np, ph) => { real_span(es) }
    Expr::AddrOf(p) => { expr_span(p) }
    Expr::Deref(p) => { expr_span(p) }
    Expr::StrLit(s, n, lbl, ps, pn) => { real_span(s) }
    Expr::ArrayLit(n, eh) => { Option(u64).None }
    Expr::Index(b, i) => { expr_span(b) }
    Expr::Try(inner) => { expr_span(inner) }
    Expr::FloatLit(s, n) => { real_span(s) }
    Expr::Slice(b, lo, hi) => { expr_span(b) }
    Expr::CompField(b, i) => { expr_span(b) }
    Expr::Unchecked(inner) => { expr_span(inner) }
    Expr::Lambda(fnpos, ph, rts, rtl, bh, value) => { real_span(fnpos) }
    Expr::FnRef(fnpos, fs, fl) => { real_span(fnpos) }
    Expr::Bitcast(inner, ts, tl) => { real_span(ts) }
    Expr::Loop(b) => { Option(u64).None }
  }
}
pub expr_construct := fn(e : ptr(Expr)) -> Construct {
  match deref(e) {
    Expr::Num => { Construct.ENum }; Expr::BoolLit => { Construct.EBoolLit }; Expr::Var => { Construct.EVar }
    Expr::Bin => { Construct.EBin }; Expr::If => { Construct.EIf }; Expr::Match => { Construct.EMatch }
    Expr::Call => { Construct.ECall }; Expr::StructLit => { Construct.EStructLit }; Expr::Field => { Construct.EField }
    Expr::EnumLit => { Construct.EEnumLit }; Expr::AddrOf => { Construct.EAddrOf }; Expr::Deref => { Construct.EDeref }
    Expr::StrLit => { Construct.EStrLit }; Expr::ArrayLit => { Construct.EArrayLit }; Expr::Index => { Construct.EIndex }
    Expr::Try => { Construct.ETry }; Expr::FloatLit => { Construct.EFloatLit }; Expr::Slice => { Construct.ESlice }
    Expr::CompField => { Construct.ECompField }; Expr::Unchecked => { Construct.EUnchecked }
    Expr::Lambda => { Construct.ELambda }; Expr::FnRef => { Construct.EFnRef }; Expr::Bitcast => { Construct.EBitcast }
    Expr::Loop => { Construct.ELoop }
  }
}
## The statement at `h` (a non-null link).
stmt_construct := fn(h : ptr(mut Stmt)) -> Construct {
  st := deref(stmt_p(Stmt, h))
  match st {
    Stmt::Assign => { Construct.SAssign }; Stmt::While => { Construct.SWhile }
    Stmt::FieldAssign => { Construct.SFieldAssign }; Stmt::Return => { Construct.SReturn }
    Stmt::If => { Construct.SIf }; Stmt::Match => { Construct.SMatch }; Stmt::For => { Construct.SFor }
    Stmt::DerefAssign => { Construct.SDerefAssign }; Stmt::IndexAssign => { Construct.SIndexAssign }
    Stmt::IndexFieldAssign => { Construct.SIndexFieldAssign }; Stmt::FieldPathAssign => { Construct.SFieldPathAssign }
    Stmt::Loop => { Construct.SLoop }; Stmt::Break => { Construct.SBreak }; Stmt::Continue => { Construct.SContinue }
    Stmt::ExprStmt => { Construct.SExprStmt }; Stmt::CompIf => { Construct.SCompIf }; Stmt::CompFor => { Construct.SCompFor }
    Stmt::CompMatch => { Construct.SCompMatch }; Stmt::CompForRange => { Construct.SCompForRange }
    Stmt::Unchecked => { Construct.SUnchecked }; Stmt::AllocWith => { Construct.SAllocWith }
  }
}
## The leftmost source offset of the statement at `h`, when it has one.
stmt_span := fn(h : ptr(mut Stmt)) -> Option(u64) {
  st := deref(stmt_p(Stmt, h))
  match st {
    Stmt::Assign(ns, nl, v, nx) => { real_span(ns) }
    Stmt::While(c, b, nx) => { expr_span(c) }
    Stmt::FieldAssign(bns, bnl, fns, fnl, fv, nx) => { real_span(bns) }
    Stmt::Return(rv, nx) => { opt_expr_span(rv) }
    Stmt::If(c, th, el, nx) => { expr_span(c) }
    Stmt::Match(sc, ah, nx) => { expr_span(sc) }
    Stmt::For(fns, fnl, lo, hi, b, nx) => { real_span(fns) }
    Stmt::DerefAssign(p, v, nx) => { expr_span(p) }
    Stmt::IndexAssign(b, i, v, nx) => { expr_span(b) }
    Stmt::IndexFieldAssign(b, i, fs, fl, v, nx) => { expr_span(b) }
    Stmt::FieldPathAssign(pl, pv, nx) => { expr_span(pl) }
    Stmt::Loop(b, nx) => { Option(u64).None }
    Stmt::Break(bv, bd, nx) => { opt_expr_span(bv) }
    Stmt::Continue(cd, nx) => { Option(u64).None }
    Stmt::ExprStmt(e, nx) => { expr_span(e) }
    Stmt::CompIf(c, th, el, nx) => { expr_span(c) }
    Stmt::CompFor(vs, vl, iv, b, nx) => { real_span(vs) }
    Stmt::CompMatch(sc, ah, nx) => { expr_span(sc) }
    Stmt::CompForRange(vs, vl, lo, hi, b, nx) => { real_span(vs) }
    Stmt::Unchecked(b, nx) => { Option(u64).None }
    Stmt::AllocWith(ae, b, nx) => { expr_span(ae) }
  }
}
opt_expr_span := fn(e : ptr(Expr)) -> Option(u64) {
  if expr_present(e) { return expr_span(e) }
  Option(u64).None
}

## ───────────────────────────── the `alatyr ir <file>` report ─────────────────────────────
##
## One line per function that reaches the builder, in declaration order, then a summary:
##   fn <module>::<name> NotYet(<construct>, <file>:<line>:<col>)
##   ir: functions=<n> built=<b> notyet=<n-b>
## `scripts/ir_census.sh` reads exactly these lines. The module tables are the front end's own: the
## newline-split source paths and, per module, its offset and length in the shared source buffer.

## The module whose source holds offset `off`, by index.
module_of := fn(off : usize, offs : ptr(rt::Vec), lens : ptr(rt::Vec)) -> Option(u64) {
  n := rt::vec_len(deref(offs))
  mut k : usize = 0
  while k < n {
    so := rt::vec_get(deref(offs), k)
    if off >= so and off < so + rt::vec_get(deref(lens), k) { return Option(u64).Some(u64(k)) }
    k = k + 1
  }
  Option(u64).None
}
## The last location `put_loc` counted to: the module's first byte, the offset, and its line and column.
## A program's traps are written mostly in source order, so the next count resumes there instead of at the
## module's first byte, or counts back from there when the trap is a little earlier.
mut PL_SO : usize = 0
mut PL_OFF : usize = 0
mut PL_LINE : usize = 0
mut PL_COL : usize = 0
mut PL_SRC : usize = 0
## `<file>:<line>:<col>` of offset `off`, counting from its module's first byte.
put_loc := fn(in out sb : rt::StrBuf, src : ptr(u8), off : usize, paths : ptr(rt::Vec), offs : ptr(rt::Vec), lens : ptr(rt::Vec)) {
  mo : Option(u64) = module_of(off, offs, lens)
  match mo {
    Some(k) => {
      ku := usize(k)
      pth := rt::svec_str_get(deref(paths), ku)
      put(sb, pth)
      so := rt::vec_get(deref(offs), ku)
      mut line : usize = 1
      mut col : usize = 1
      mut q := so
      ## unchecked-ok: the source buffer's address, only compared
      sa := unchecked bitcast(usize, src)
      if PL_LINE != 0 and PL_SRC == sa and PL_SO == so {
        if PL_OFF <= off { q = PL_OFF; line = PL_LINE; col = PL_COL }
        else if PL_OFF - off < off - so {
          ## A little before the last one: count the lines back, then the column from the line's first byte.
          line = PL_LINE
          mut b := PL_OFF
          while b > off {
            b = b - 1
            if str_at((src + b), 1) == "\n" { line = line - 1 }
          }
          while b > so and str_at((src + b - 1), 1) != "\n" { b = b - 1 }
          q = b
        }
      }
      while q < off {
        if str_at((src + q), 1) == "\n" { line = line + 1; col = 1 } else { col = col + 1 }
        q = q + 1
      }
      PL_SRC = sa
      PL_SO = so
      PL_OFF = off
      PL_LINE = line
      PL_COL = col
      put(sb, ":")
      put_u(sb, line)
      put(sb, ":")
      put_u(sb, col)
    }
    None => { put(sb, "<no source>") }
  }
}

## Run the builder over every function declaration of `decls` and print the report: a built function's
## verified IR, else its `NotYet`. The verifier runs on EVERY built function (§5). One it refuses is a
## located internal error, never printed as if it were sound: its report line is `VerifyFailed(<rule> at
## inst <n>)`, `alatyr: internal: IR verify <rule> in <function> at <file>:<line>:<col>` goes to stderr,
## and it is counted in `IR_VERIFY_FAILED`, which makes the `ir` verb exit 70 (an internal error).
## Answers the number of verifier refusals.
pub report_program := fn(decls : ptr(rt::Vec), in out sb : rt::StrBuf, src : ptr(u8), paths : ptr(rt::Vec), offs : ptr(rt::Vec), lens : ptr(rt::Vec), in out ba : rt::Arena) -> usize {
  p := prog_new(ba)
  mut eb := rt::strbuf(ba, 65536)
  cnt := rt::vec_len(deref(decls))
  mut nfn : usize = 0
  mut nbuilt : usize = 0
  mut ngap : usize = 0
  mut nbad : usize = 0
  ## The fixed-array parameter plan (`ap_plan_begin`): its target-independent holds are reported beside a
  ## function's verdict; its per-target fixpoint needs a selector, so this verb does not run it.
  f32_cells_plan(decls, src, ba)
  plan := ap_plan_init(decls, src, ba, offs, lens)
  mut i : usize = 0
  while i < cnt {
    ## unchecked-ok: `decls` holds Decl record addresses (the parser's `rt::Vec` of handles).
    dp : ptr(Decl) = unchecked bitcast(ptr(Decl), rt::vec_get(deref(decls), i))
    d : Decl = deref(dp)
    if d.is_fn and d.name_len != 0 {
      ap_report_note(sb, src, i, d)
      mut why := BuildWhy(c = Construct.CEmpty, w = NyWhy.NwOutside, span = u64(d.name_start))
      out : BuildOut = build_one(p, decls, src, i, ba, why)
      put(sb, "fn ")
      put_qual_name(sb, src, d)
      match out {
        Built(fid) => {
          f := prog_fn(p, fid)
          r : VRule = verify_fn(p, f, ba)
          if vrule_is_ok(r) {
            put(sb, " Built\n")
            print_fn(sb, p, f)
            nbuilt = nbuilt + 1
          } else {
            put(sb, " VerifyFailed(")
            put_rule(sb, r)
            put(sb, " at inst ")
            put_u(sb, V_AT)
            put(sb, ")\n")
            report_verify_failure(eb, p, f, r, src, d, paths, offs, lens)
            nbad = nbad + 1
          }
        }
        Refused => {
          wc : Construct = why.c
          ww : NyWhy = why.w
          put(sb, " NotYet(")
          if nywhy_is_gap(ww) {
            ngap = ngap + 1
            wn := nywhy_name(ww)
            put(sb, wn)
            put(sb, ": ")
          }
          put_construct(sb, wc)
          put(sb, ", ")
          put_loc(sb, src, usize(why.span), paths, offs, lens)
          put(sb, ")\n")
        }
      }
      nfn = nfn + 1
    }
    i = i + 1
  }
  put(sb, "ir: functions=")
  put_u(sb, nfn)
  put(sb, " built=")
  put_u(sb, nbuilt)
  put(sb, " notyet=")
  put_u(sb, nfn - nbuilt - nbad)
  put(sb, " sema_gaps=")
  put_u(sb, ngap)
  put(sb, " verify_failed=")
  put_u(sb, nbad)
  put(sb, "\n")
  if eb.len != 0 { elen : usize = eb.len; ew := rt::sb_flush(eb, 2) }
  IR_VERIFY_FAILED = IR_VERIFY_FAILED + nbad
  AP_ON = false
  nbad
}
## #1641's second review, N2: a function with a fixed-array parameter is selected on a target only under
## the plan, so its report line is preceded by what the plan says, which `Built` alone would hide.
ap_report_note := fn(in out sb : rt::StrBuf, src : ptr(u8), di : usize, d : Decl) {
  if not sig_has_fixed_array(d) { return }
  mut seen := false
  match AP_TREE { Some(t) => { seen = wb_get(t, di) == 1 }; None => {} }
  put(sb, "## ")
  put_qual_name(sb, src, d)
  mut held := false
  match AP_ST {
    Some(w) => { if wb_get(w, di) == 2 { held = true } }
    None => {}
  }
  if held {
    put(sb, ": held to legacy on every target (a caller the plan cannot see; ir::ap_plan_begin)\n")
  } else {
    put(sb, ": IR-selected on a target only when every caller is (per-target fixpoint, not run here)\n")
  }
  ## #1675: the walk found the call in a declaration the text cannot name — a `__hoflam<N>` clone, a
  ## lifted lambda. The verdict above is unchanged; this says who else calls it.
  if seen {
    put(sb, "## ")
    put_qual_name(sb, src, d)
    put(sb, ": the tree names a caller the text does not (a driver clone or lifted lambda; ir::ap_walk)\n")
  }
}
## How many built functions the verifier refused in this process (the `ir` verb exits 70 when any did).
mut IR_VERIFY_FAILED : usize = 0
pub verify_failures := fn() -> usize { IR_VERIFY_FAILED }
## `<module>::<name>` of a declaration, or `<name>` in the default module.
pub put_qual_name := fn(in out sb : rt::StrBuf, src : ptr(u8), d : Decl) {
  if d.mod_len != 0 { mnm := str_at((src + d.mod_start), d.mod_len); put(sb, mnm); put(sb, "::") }
  fnm := str_at((src + d.name_start), d.name_len)
  put(sb, fnm)
}
## The located internal error for a verifier refusal (§5): the rule, the function, and the source of
## the offending instruction (the function's name when that instruction carries no span).
report_verify_failure := fn(in out eb : rt::StrBuf, p : IrProg, f : ptr(mut IrFn), r : VRule, src : ptr(u8), d : Decl, paths : ptr(rt::Vec), offs : ptr(rt::Vec), lens : ptr(rt::Vec)) {
  mut at : usize = d.name_start
  if V_AT < fn_ninst(f) {
    ip := fn_inst(f, V_AT)
    if i_has_span(ip) { at = i_span(ip) }
  }
  put(eb, "alatyr: internal: IR verify ")
  put_rule(eb, r)
  put(eb, " in ")
  put_qual_name(eb, src, d)
  put(eb, " at ")
  put_loc(eb, src, at, paths, offs, lens)
  put(eb, "\n")
}

## ───────────────────────────── the selectors' hook (`docs/ir-slice-1.md` §4) ─────────────────────────────
##
## The three twins' program loops hand every function declaration to `select_input` before their
## legacy emitter. It answers `SiBuilt(f)` for a function the builder BUILT and the verifier accepted,
## and `SiLegacy` for a builder `NotYet` (the function keeps its legacy emission, owner decision D7).
## A verifier refusal is never a silent fallback (§5): it prints the located internal error, counts it
## in `IR_VERIFY_FAILED` (the twin verb then exits 70 instead of printing what it emitted), and answers
## `SiLegacy` so the emission loop can finish.
pub SelIn := enum { SiBuilt(ptr(mut IrFn)), SiLegacy }
## The predicate of an AST comparison operator byte (`CcNone` for any other byte), for the legacy
## emitters that share a selector's condition table instead of keeping their own.
pub cc_of_ast_op := fn(op : u8) -> Cc { ast_op_cc(op) }

## The front end's module tables, for the `<file>:<line>:<col>` a selector writes beside each trap it
## emits (§3.6) and for the verifier's located error. The twins' driver path sets them before the
## emitters run; a path that never does prints `<no source>`.
mut IR_SM_PATHS : Option(ptr(rt::Vec)) = Option.None
mut IR_SM_OFFS : Option(ptr(rt::Vec)) = Option.None
mut IR_SM_LENS : Option(ptr(rt::Vec)) = Option.None
pub set_source_map := fn(paths : ptr(rt::Vec), offs : ptr(rt::Vec), lens : ptr(rt::Vec)) {
  IR_SM_PATHS = Option(ptr(rt::Vec)).Some(paths)
  IR_SM_OFFS = Option(ptr(rt::Vec)).Some(offs)
  IR_SM_LENS = Option(ptr(rt::Vec)).Some(lens)
}
## `<file>:<line>:<col>` of source offset `off`, through the module tables `set_source_map` recorded.
pub put_src_loc := fn(in out sb : rt::StrBuf, src : ptr(u8), off : usize) {
  pso : Option(ptr(rt::Vec)) = IR_SM_PATHS
  oso : Option(ptr(rt::Vec)) = IR_SM_OFFS
  lso : Option(ptr(rt::Vec)) = IR_SM_LENS
  match pso {
    Some(paths) => {
      match oso {
        Some(offs) => {
          match lso {
            Some(lens) => { put_loc(sb, src, off, paths, offs, lens); return }
            None => {}
          }
        }
        None => {}
      }
    }
    None => {}
  }
  put(sb, "<no source>")
}
## The source location of instruction `ip`: its span when it carries one, else `fallback` (the owning
## function's name).
pub put_inst_loc := fn(in out sb : rt::StrBuf, src : ptr(u8), ip : ptr(mut IrInst), fallback : usize) {
  mut at : usize = fallback
  if i_has_span(ip) { at = i_span(ip) }
  put_src_loc(sb, src, at)
}

## The linker symbol of function declaration `d` on the register twins: `<module>__<name>`, or the bare
## name in the root module (the label `aarch64`'s legacy emitter always gave a function). It is the one
## spelling: the definition and every call site of the same declaration print it, so they cannot drift
## (`docs/ir.md` §3.7). A bodyless `@abi(syscall)` trampoline is named by it on aarch64 AND riscv64
## (`docs/ir-slice-2.md`), because the same call can be declared in two modules (`std::io` and
## `std::fmt` both declare `sys_write`).
## The linker symbol for a declaration NAME, with every non-identifier byte replaced. Modules §6.1
## requires the symbol to be **a valid C identifier**; Grammar §2.2's exception makes an operator glyph
## the declaration's NAME (`& := fn(…)`), and GAS then reads `mod__&:` as a mnemonic — which is why
## aarch64 and riscv64 failed to assemble every program that overloads an operator (#475, the ASM rows
## in docs/ir.md §2.3). ONE table, used by every emitter that writes a function symbol — the definition
## label and the call target go through it, so they cannot drift apart (the private-copy pattern
## criterion 2 removes: riscv64 wrote the raw name span at two sites before this).
## Multi-char glyphs fall out of the per-byte table: `==` → `_eq_eq`, `<=` → `_lt_eq`. An unmapped
## byte becomes `_h<decimal>`, so the mapping is total and no glyph can reach the assembler raw.
## Rename a spelling HERE, in one place, if the ABI ever wants a different one.
pub put_symbol_name := fn(in out sb : rt::StrBuf, src : ptr(u8), s : usize, n : usize) {
  mut k : usize = 0
  while k < n {
    c := str_at((src + s + k), 1)
    b := bytes(c)[0]
    ## A valid C-identifier byte passes through UNCHANGED. This is the overwhelmingly common case and
    ## the rule that keeps `main` from becoming `_h109_h97_h105_h110`: without it the table renamed
    ## every letter and no call site could resolve its callee (found by running the operator corpus,
    ## where riscv64's `_start` then failed to LINK against `main`).
    if (b >= 48 and b <= 57) or (b >= 65 and b <= 90) or (b >= 97 and b <= 122) or b == 95 { rt::push_str(sb, c) }
    else if c == "+" { rt::push_str(sb, "_plus") }
    else if c == "-" { rt::push_str(sb, "_minus") }
    else if c == "*" { rt::push_str(sb, "_star") }
    else if c == "/" { rt::push_str(sb, "_slash") }
    else if c == "%" { rt::push_str(sb, "_percent") }
    else if c == "&" { rt::push_str(sb, "_amp") }
    else if c == "|" { rt::push_str(sb, "_pipe") }
    else if c == "^" { rt::push_str(sb, "_caret") }
    else if c == "<" { rt::push_str(sb, "_lt") }
    else if c == ">" { rt::push_str(sb, "_gt") }
    else if c == "=" { rt::push_str(sb, "_eq") }
    else if c == "!" { rt::push_str(sb, "_bang") }
    else if c == "~" { rt::push_str(sb, "_tilde") }
    else if c == "?" { rt::push_str(sb, "_q") }
    else if c == "@" { rt::push_str(sb, "_at") }
    else if c == "." { rt::push_str(sb, "_") }
    else if c == ":" { rt::push_str(sb, "__") }
    else { rt::push_str(sb, "_h"); rt::push_int(sb, i64(b)) }
    k += 1
  }
}

pub put_fn_symbol := fn(in out sb : rt::StrBuf, src : ptr(u8), d : Decl) {
  if not lower::is_root_mod(d.mod_start, d.mod_len) {
    if d.mod_len == 0 { put(sb, "main") } else { mn := str_at((src + d.mod_start), d.mod_len); put(sb, mn) }
    put(sb, "__")
  }
  ## The name goes through the ONE symbol table above, not verbatim: an operator-glyph name would
  ## otherwise reach the assembler raw (#475).
  put_symbol_name(sb, src, d.name_start, d.name_len)
}

## Whether `d` returns a view (`str`, `[T]`, `Slice(T)`) — the result the twins' legacy emitters hand
## back as the ADDRESS of the pair in x0/a0, where the IR's twin convention returns the pair's two words
## in x0/x1 or a0/a1 (#1622). x86 legacy and IR agree on rax/rdx, and wasm both ways returns an address,
## so only the twins' selectors ask: they leave a function returning a view, and a function calling one,
## to the legacy emitter, which keeps both ends of every such call on one convention.
pub ret_is_view := fn(src : ptr(u8), d : Decl) -> bool {
  rt := lower_layout::sig_type_span(src, d.ret_ts, d.ret_tl)
  lower_layout::is_view_type(src, rt.s, rt.n) or lower_layout::view_elem_span(src, rt.s, rt.n).n != 0
}

## Whether the view type spelled `[ts, ts+tl)` (a signature's head span included) has an element whose
## IR stride is not the 8-byte word: the element's own size (Types §6.4) is what the IR steps, while
## every legacy emitter keeps such an array one word per element, and the aarch64, riscv64 and wasm ones
## step a `Slice(T)` by the word (measured, #1622). Any other type answers false; a `str`, whose legacy
## x86_64 bytes sit at stride 1 as the IR's do, is `sig_pins_legacy`'s.
view_is_narrow := fn(src : ptr(u8), ts : usize, tl : usize) -> bool {
  if tl == 0 { return false }
  tw := lower_layout::sig_type_span(src, ts, tl)
  el := lower_layout::view_elem_span(src, tw.s, tw.n)
  el.n != 0 and lower_layout::scalar_byte_size(src, el.s, el.n) != 8
}
## Whether `[ts, ts+tl)` is an instance of a generic enum that holds a narrow-element view by one of its type
## arguments (`Option(Slice(u8))`, `Result(Option(Slice(u8)), E)`), or a pointer to one (#2358): the view in
## the payload is read at an element stride like any other, so the rule below covers it.
enum_holds_narrow_view := fn(decls : ptr(rt::Vec), src : ptr(u8), ts : usize, tl : usize, depth : usize) -> bool {
  if tl == 0 or depth > 8 { return false }
  tw := lower_layout::sig_type_span(src, ts, tl)
  mut s := tw.s
  mut n := tw.n
  if n > 4 and str_at((src + s), 4) == "mut " { s = s + 4; n = n - 4 }
  bn := lower_layout::base_type_name(src, s, n)
  if bn.n == 3 and str_at((src + bn.s), 3) == "ptr" {
    pt := lower_layout::typearg_at(src, bn.s, bn.n, 0)
    return enum_holds_narrow_view(decls, src, pt.s, pt.n, depth + 1)
  }
  if lower_layout::enum_decl_of(decls, src, bn.s, bn.n) < 0 { return false }
  mut k : usize = 0
  loop {
    ta := lower_layout::typearg_at(src, bn.s, bn.n, k)
    if ta.n == 0 { return false }
    if view_is_narrow(src, ta.s, ta.n) or enum_holds_narrow_view(decls, src, ta.s, ta.n, depth + 1) { return true }
    k = k + 1
  }
  false
}
## Whether `d`'s signature carries a narrow-element view (`view_is_narrow`) as a parameter or the result:
## a call across it would hand one side's element stride to the other. The aarch64, riscv64 and wasm
## selectors leave such a function, and a call to one, to the legacy emitter (#1622). x86_64 asks too:
## its legacy emitter agrees with the IR on some readers of a narrow view (`s[i]`, `for x in s` on the
## parameter itself) but not on others (a re-slice `s[lo..hi]` of a view parameter steps the word,
## measured on #1651), so no such view crosses between an IR-built and a legacy-emitted function. The
## function keeps its legacy emission under its own label, and an IR-built copy of it, under a label only
## IR-built callers name, is emitted when the whole IR-built side closes (`lower::isel`'s `x86_isel_plan`).
pub sig_has_narrow_view := fn(decls : ptr(rt::Vec), src : ptr(u8), d : Decl) -> bool {
  if view_is_narrow(src, d.ret_ts, d.ret_tl) or enum_holds_narrow_view(decls, src, d.ret_ts, d.ret_tl, 0) { return true }
  mut pp := d.params_head
  loop {
    match pp {
      Some(pq) => {
        pm := deref(ast::param_p(pq))
        if view_is_narrow(src, pm.ts, pm.tl) or enum_holds_narrow_view(decls, src, pm.ts, pm.tl, 0) { return true }
        pp = pm.next
      }
      None => { break }
    }
  }
  false
}
## Whether `[ts, ts+tl)` names a NICHE-FOLDED aggregate — today a folded `Option(ptr(T))` (#1576):
## the layout says so (Types §6.2, Memory §4.2), and any other type answers false.
span_is_folded_option := fn(src : ptr(u8), ts : usize, tl : usize) -> bool {
  if tl == 0 { return false }
  tw := lower_layout::sig_type_span(src, ts, tl)
  lower_layout::is_niche_folded(src, tw.s, tw.n)
}
## Whether `[ts, ts+tl)` names an instance of a generic ENUM with a type argument that is a struct or an
## enum (`Option(P)`, `Result(u64, E)`, `Option(Option(u64))`) — the instances whose payload holds an
## aggregate sub-object the IR builder lays out by `lower_layout::agg_words` (#1033). The aarch64 and
## riscv64 legacy emitters size such an enum by its variants' ARITY (`1 + enum_max_arity`: two words
## for `Option(P)` where the layout has three, measured: an IR-built `Option(P)` result read back by a
## legacy caller lost its last word, wrong value 1 on both), and the legacy wasm emitter trapped on the
## same crossing (measured, 134). Any type argument of that kind answers true, whether or not a
## one-component variant carries it: an over-approximation that keeps more functions legacy, never one
## fewer. Any other type answers false. An instance with more type arguments than the walk reads
## answers true, for the same reason. The names resolve in the naming module PUBLISHED by the caller;
## for a signature that is the declaring function's own module (`sig_pins_legacy`), never the module of
## a function that calls it.
span_is_enum_inst_agg := fn(decls : ptr(rt::Vec), src : ptr(u8), ts : usize, tl : usize) -> bool {
  if tl == 0 { return false }
  tw := lower_layout::sig_type_span(src, ts, tl)
  bn := lower_layout::base_type_name(src, tw.s, tw.n)
  ## A signature keeps the instance's HEAD span (`Option`); its `(…)` arguments follow it in `src`.
  if lower_layout::qualified_enum_decl_of(decls, src, bn.s, bn.n) < 0 { return false }
  mut k : usize = 0
  while k < 8 {
    ta := lower_layout::typearg_at(src, bn.s, bn.n, k)
    if ta.n == 0 { return false }
    tb := lower_layout::base_type_name(src, ta.s, ta.n)
    if lower_layout::struct_decl_of(decls, src, tb.s, tb.n) >= 0 or lower_layout::qualified_enum_decl_of(decls, src, tb.s, tb.n) >= 0 { return true }
    k = k + 1
  }
  ## #1731's review, N1: a ninth argument was not read, so "false" here would under-approximate.
  lower_layout::typearg_at(src, bn.s, bn.n, k).n != 0
}

## Whether `d`'s signature keeps it, and every call to it, to the legacy emitter on aarch64, riscv64 and
## wasm: a narrow-element view (`sig_has_narrow_view`), a `str` (#1576), or a niche-folded option
## (`span_is_folded_option`, #1576). Those legacy emitters build no `str` value at all (each `str`
## expression is a trapping stub, measured), so the convention they would hand one across is unmeasured,
## and no `str` crosses there. A folded option is ONE word whose tag and payload share it — the caller
## passes that word, the callee reads it from there (Types §6.2, Memory §4.2) — while those legacy
## emitters read an aggregate parameter's payload at `[#8]`, the second word of the UNFOLDED tag and
## payload pair (`src/aarch64.al`'s `isaggparam`, and its riscv64 and wasm counterparts): a folded word
## has nothing at byte 8. So the two shapes never meet there — the function and every call to it stay
## legacy, and on those three targets the folded-option fixtures emit byte for byte what they emitted
## before (measured, `ir: selected` count 0 on each). A folded option that NO signature mentions — a
## local read with `match` — is not pinned and is IR-built there, which is where this slice moves a
## value on the twins (measured 133 to 42 on aarch64 and riscv64, 134 to 42 on wasm, #1576). x86_64
## does not ask: its legacy emitter, as the IR does, passes a `str` parameter as one word (the address
## of its `{ptr, len}` pair) and returns a `str` as the pair in two words over bytes at stride 1, and
## passes such a folded option as one word and returns it as one word in rax, measured right in both
## directions on the default and the `x86-legacy` plans (#1576).
## A parameter past the six argument registers never crosses: `lower::isel` refuses a call or a function
## that would pass one. A generic enum instance with an aggregate payload (`span_is_enum_inst_agg`,
## #1033) is pinned the same way, for the same reason: those legacy emitters lay it out differently. Such
## an instance that no signature mentions — a local built and matched in one function — is not pinned.
## The selectors ask this about a CALLEE too, from the caller's module, so `d`'s type names are resolved
## in `d`'s own module (`lower_layout::enter_decl_module`), as Modules §3 resolves them where they are
## written: from `main`, a payload `Error` that `wide` declares while another module declares one too is
## nameable from neither, and resolving it there refused a valid program as ambiguous (#1731's review, B1).
pub sig_pins_legacy := fn(decls : ptr(rt::Vec), src : ptr(u8), d : Decl) -> bool {
  sv := lower_layout::enter_decl_module(d.mod_start, d.mod_len)
  r := sig_pins_legacy_here(decls, src, d)
  lower_layout::leave_decl_module(sv)
  r
}
## `sig_pins_legacy`'s answer, with `d`'s own module published as the naming module.
sig_pins_legacy_here := fn(decls : ptr(rt::Vec), src : ptr(u8), d : Decl) -> bool {
  if sig_has_narrow_view(decls, src, d) or type_is_str(src, d.ret_ts, d.ret_tl) { return true }
  if span_is_folded_option(src, d.ret_ts, d.ret_tl) or span_is_enum_inst_agg(decls, src, d.ret_ts, d.ret_tl) { return true }
  mut pp := d.params_head
  loop {
    match pp {
      Some(pq) => {
        pm := deref(ast::param_p(pq))
        if type_is_str(src, pm.ts, pm.tl) or span_is_folded_option(src, pm.ts, pm.tl) { return true }
        if span_is_enum_inst_agg(decls, src, pm.ts, pm.tl) { return true }
        pp = pm.next
      }
      None => { break }
    }
  }
  false
}
## Whether `[ts, ts+tl)` spells `str`.
type_is_str := fn(src : ptr(u8), ts : usize, tl : usize) -> bool { tl == 3 and str_at((src + ts), 3) == "str" }

## ── the fixed-array parameter boundary (#1626; #1641's review, B1 and B2) ──
##
## An IR-built function takes a fixed-array parameter `xs : [T; N]` as the ADDRESS of the caller's array
## (`build`'s `ib_arr_param_of`). Legacy callers do not all pass one: the aarch64 and riscv64 legacy
## emitters pass a field `s.arr`, `o.inner.arr` or an element `m[1]` by the value of its first word, and
## their (and wasm's) legacy array copies are wrong (#1626). On those targets the legacy callee is a
## fail-loud stub (#1194), so the old pairing trapped; an IR-built callee instead ran on the bad pointer
## or the bad copy (SIGSEGV, or a wrong value). So on EVERY target a function with a fixed-array
## parameter is IR-built only when every function that may call it is IR-built on that target; otherwise
## it keeps its legacy emission, exactly as before #1641. An IR-built caller of a legacy one is the
## pairing that existed before #1641, and is unchanged.
##
## "May call it" is decided from the source text, an over-approximation: every occurrence of the
## function's name as an identifier outside a comment in any source file belongs to the declaration
## whose name starts last before it in that file, and that declaration is a caller. A function whose name
## occurs outside every declaration, in a declaration that is not a plain non-generic function (a global,
## an import list, a test, a generic whose instances are legacy-emitted), or that is `@export`ed, is held
## to legacy at once.
##
## The text shows only calls the AUTHOR wrote. A call the compiler makes without the callee's name at the
## call site has no occurrence, so each such route holds its callee at once (#1641's second review, B1):
##   * a SYNTHESIZED name (`ap_synth_name`): the driver rewrites `w[i]`, `w[i] = v` and `w[lo..hi]` to
##     `at`, `index_set` and `index_range`, a `for` over an iterator to `next`/`unwrap`/`Some`/`None`;
##     sema picks a user `iter` for `for`; the parser emits `alloc_into` and the `__defer*` markers; the
##     comparison route calls `eq`/`lt`; `print` lowers through `print_one*`; the emitters pick `main`,
##     `_start`, `sort` and `display` by their literal names. `scripts/ir_ap_names_check.sh`
##     fails when one of those helpers gains a name this list lacks;
##   * a `@convert` function, which `T(v)` reaches by its signature (Types §4.6);
##   * a declaration whose name lies outside every source file: the driver's `__hoflam<N>` clone, whose
##     only call site the driver renamed to it.
## Two callers sit where the text puts some OTHER declaration (#1662):
##   * a `__hoflam<N>` clone's body is a copy of its original `H`'s, spans and all, so a call inside it
##     is attributed to `H`. A callee called from an `H` that has a clone (`ap_clone_owners`) is held at
##     once. Today this only restates what the fixpoint finds anyway (the builder refuses every
##     fn-typed parameter, so `H` is legacy); the hold keeps the rule sound the day those build. The
##     tree walk does not replace it: `ap_walk` walks the clone too, so the clone joins the fixpoint as
##     a caller in its own right beside the `H` the text names (#1675);
##   * x86's legacy emitter expands an `@inline` callee's body into each legacy function calling it
##     (`lower::inline_callee_idx`; the builder substitutes only bodies without a call). So x86's
##     selector (`sx_ap_plan`) counts an `@inline` caller as a legacy one; the other targets' legacy
##     emitters call an `@inline` function like any other.
## The scan also holds the function at any occurrence that is not a direct call (the name not followed by
## `(`): a function VALUE (`f := rd`, `h(rd)`, a field or global holding it) is called indirectly from
## wherever the value travels, which the text does not show. Today the builder refuses every way to form
## one (`FnRef`, a `Var` naming a function), so the maker stays legacy anyway; this hold keeps the rule
## sound the day it builds them (#1641's second review, N1).
## The rest is a greatest fixpoint each selector runs before its declaration loop (`x86_isel_plan`,
## `a64_isel_plan`, `rv_isel_plan`, `wat_isel_plan`): try every remaining caller with the selector itself
## and hold the callee when one is refused, until nothing changes. A program without such a function
## reserves nothing. Until a plan has run, `select_input` holds every such function (fail-closed).
##
## Word `i` of `AP_ST`: 0 not a fixed-array-parameter function, 1 admitted, 2 held to legacy.
mut AP_ON : bool = false
mut AP_ST : Option(ptr(mut WBuf)) = Option(ptr(mut WBuf)).None
## (callee, caller) declaration pairs; and per declaration, this round's selector answer (0 untried,
## 1 selected, 2 refused).
mut AP_EDGE : Option(ptr(mut WBuf)) = Option(ptr(mut WBuf)).None
mut AP_MEMO : Option(ptr(mut WBuf)) = Option(ptr(mut WBuf)).None
## Word `i` is 1 when the tree gave declaration `i` a caller whose name lies outside every source file —
## a `__hoflam<N>` clone or a lifted lambda, which the text attributes to some other declaration (#1675).
## `ap_report_note` says so beside the verdict, because `Built` alone would hide who calls it.
mut AP_TREE : Option(ptr(mut WBuf)) = Option(ptr(mut WBuf)).None
mut AP_MOVED : bool = false

## Whether `d` has a fixed-array parameter `xs : [T; N]` or a tuple one (`ast::param_is_array`).
pub sig_has_fixed_array := fn(d : Decl) -> bool {
  mut pp := d.params_head
  loop {
    match pp {
      Some(pq) => {
        pm := deref(ast::param_p(pq))
        if ast::param_is_array(pm) { return true }
        pp = pm.next
      }
      None => { break }
    }
  }
  false
}
## Whether `src[s .. s+n]` is a name the compiler calls without writing it at the call site (the band
## comment above). `scripts/ir_ap_names_check.sh` holds this list against the helpers that synthesize.
pub ap_synth_name := fn(src : ptr(u8), s : usize, n : usize) -> bool {
  nm := str_at((src + s), n)
  nm == "at" or nm == "index_set" or nm == "index_range" or nm == "iter" or nm == "next" or nm == "unwrap"
    or nm == "Some" or nm == "None" or nm == "eq" or nm == "lt" or nm == "alloc_into" or nm == "isize"
    or ap_defer_marker(src, s, n) or nm == "print" or nm == "print_one"
    or nm == "print_one_int" or nm == "print_one_float" or nm == "main" or nm == "_start" or nm == "sort"
    or nm == "display" or nm == "print_uint"
}
## Whether `src[s .. s+n]` is one of the parser's `defer` marker calls (`parser.al`'s defer desugar): a
## statement, not a callee. Part of `ap_synth_name`'s list, and the builder's `ECallDefer` cause.
ap_defer_marker := fn(src : ptr(u8), s : usize, n : usize) -> bool {
  nm := str_at((src + s), n)
  nm == "__defer" or nm == "__deferblk" or nm == "__deferblkend"
}
## Whether the identifier ending at `q` is called directly: the next byte in `[q, hi)` past blanks is `(`.
ap_called_at := fn(src : ptr(u8), q : usize, hi : usize) -> bool {
  mut k := q
  while k < hi {
    c := str_at((src + k), 1)
    if c == "(" { return true }
    if c != " " and c != "\t" and c != "\n" and c != "\r" { return false }
    k = k + 1
  }
  false
}
## #1712: on wasm alone, a function with a SCALAR `out` / `in out` parameter is a candidate too. The IR
## takes such a parameter as the caller's address (`build`'s `ib_scalar_place_arg`), the legacy wasm
## emitter as its value and has no scalar place to pass (#1692), so the two ends of such a call must
## come from one emitter: the callee is IR-built only when every caller is (the plan), and an IR-built
## caller does not call a held callee (`place_held`, asked by `sw_call`). The other targets' legacy
## emitters pass the address as the IR does, so `wat_isel_plan` alone turns this on.
mut AP_PLACE : bool = false
pub ap_set_place := fn(on : bool) { AP_PLACE = on }
## Whether `d` has a scalar `out` / `in out` parameter (`lower_layout::param_place_scalar`).
sig_has_place_scalar := fn(decls : ptr(rt::Vec), src : ptr(u8), d : Decl) -> bool {
  mut pp := d.params_head
  loop {
    match pp {
      Some(pq) => {
        pm := deref(ast::param_p(pq))
        if lower_layout::param_place_scalar(pm, src, decls) and not ast::param_is_array(pm) { return true }
        pp = pm.next
      }
      None => { break }
    }
  }
  false
}
## Whether the plan decides `d`: a fixed-array parameter function, or (#1712, wasm) a scalar place one.
ap_cand := fn(decls : ptr(rt::Vec), src : ptr(u8), d : Decl) -> bool {
  if not d.is_fn { return false }
  if sig_has_fixed_array(d) { return true }
  AP_PLACE and sig_has_place_scalar(decls, src, d)
}
## #1712: whether a call to `di` from an IR-built function must be refused, because `di` takes a scalar
## place and the plan keeps it legacy (which takes the value).
pub place_held := fn(decls : ptr(rt::Vec), src : ptr(u8), di : usize) -> bool {
  d : Decl = deref(lower_ctx::decl_get(decls, di))
  if not AP_PLACE or not d.is_fn or not sig_has_place_scalar(decls, src, d) { return false }
  ap_held(decls, src, di, d)
}
## #2188: whether the program being emitted has no legacy function at all (`aarch64::irprog`). Both ends of
## every call are then IR-built, so the plan has nothing to hold.
mut AP_ALL_IR : bool = false
pub ap_set_all_ir := fn(on : bool) { AP_ALL_IR = on }
pub ap_all_ir := fn() -> bool { AP_ALL_IR }
## Whether the plan holds declaration `di` (with `d` its declaration) to its legacy emission.
ap_held := fn(decls : ptr(rt::Vec), src : ptr(u8), di : usize, d : Decl) -> bool {
  if AP_ALL_IR { return false }
  if not ap_cand(decls, src, d) { return false }
  if not AP_ON { return true }
  match AP_ST { Some(w) => { wb_get(w, di) == 2 }; None => { true } }
}
ap_hold := fn(w : ptr(mut WBuf), di : usize) {
  if wb_get(w, di) == 1 {
    q := wb_set(w, di, 2)
    AP_MOVED = true
  }
}
## The declaration whose name starts last at or before `p` within `[lo, p]`, if any.
ap_owner := fn(decls : ptr(rt::Vec), lo : usize, p : usize) -> Option(usize) {
  mut best : Option(usize) = Option(usize).None
  mut bs : usize = 0
  cnt := rt::vec_len(deref(decls))
  mut i : usize = 0
  while i < cnt {
    dd : Decl = deref(lower_ctx::decl_get(decls, i))
    ns := dd.name_start
    if ns >= lo and ns <= p and ns >= bs {
      best = Option(usize).Some(i)
      bs = ns
    }
    i = i + 1
  }
  best
}
## Record an occurrence of candidate `g`'s name at `p` (in the file starting at `lo`).
## `call` says whether the occurrence is a direct call (`ap_called_at`); any other occurrence holds `g`.
## `ho` marks the declarations a `__hoflam<N>` clone was cut from (`ap_clone_owners`).
ap_occur := fn(decls : ptr(rt::Vec), w : ptr(mut WBuf), e : ptr(mut WBuf), ho : ptr(mut WBuf), in out a : rt::Arena, g : usize, lo : usize, p : usize, call : bool) {
  gd : Decl = deref(lower_ctx::decl_get(decls, g))
  if p == gd.name_start { return }
  if not call {
    ap_hold(w, g)
    return
  }
  ro : Option(usize) = ap_owner(decls, lo, p)
  match ro {
    Some(r) => {
      rd : Decl = deref(lower_ctx::decl_get(decls, r))
      if not rd.is_fn or rd.is_generic or rd.kind != lower_layout::DECL_KIND_FN {
        ap_hold(w, g)
        return
      }
      ## The occurrence is also a call from every clone of `r`, which the text attributes to `r` (#1662).
      if wb_get(ho, r) == 1 {
        ap_hold(w, g)
        return
      }
      n := wb_len(e)
      if n >= 2 {
        if wb_get(e, n - 2) == g and wb_get(e, n - 1) == r { return }
      }
      q1 := wb_push(e, a, g)
      q2 := wb_push(e, a, r)
    }
    None => { ap_hold(w, g) }
  }
}
## Start the plan for one program (see the band comment). Answers whether any caller is left to try;
## the tables come from `a`, which the caller keeps past them.
pub ap_plan_begin := fn(decls : ptr(rt::Vec), src : ptr(u8), in out a : rt::Arena) -> bool {
  f32_cells_plan(decls, src, a)
  oso : Option(ptr(rt::Vec)) = IR_SM_OFFS
  lso : Option(ptr(rt::Vec)) = IR_SM_LENS
  match oso {
    Some(offs) => {
      match lso {
        Some(lens) => { return ap_plan_init(decls, src, a, offs, lens) }
        None => {}
      }
    }
    None => {}
  }
  ## No source map: no caller can be seen, so every candidate stays legacy (`ap_held` with no table).
  AP_ON = true
  AP_ST = Option(ptr(mut WBuf)).None
  AP_EDGE = Option(ptr(mut WBuf)).None
  AP_MEMO = Option(ptr(mut WBuf)).None
  AP_TREE = Option(ptr(mut WBuf)).None
  false
}
## `ap_plan_begin` over the source map `offs`/`lens` (the `ir` verb passes its own).
ap_plan_init := fn(decls : ptr(rt::Vec), src : ptr(u8), in out a : rt::Arena, offs : ptr(rt::Vec), lens : ptr(rt::Vec)) -> bool {
  AP_ON = true
  AP_ST = Option(ptr(mut WBuf)).None
  AP_EDGE = Option(ptr(mut WBuf)).None
  AP_MEMO = Option(ptr(mut WBuf)).None
  AP_TREE = Option(ptr(mut WBuf)).None
  cnt := rt::vec_len(deref(decls))
  mut any := false
  mut i : usize = 0
  while i < cnt and not any {
    d : Decl = deref(lower_ctx::decl_get(decls, i))
    any = ap_cand(decls, src, d)
    i = i + 1
  }
  if not any { return false }
  w := wb_new(a, cnt)
  m := wb_new(a, cnt)
  t := wb_new(a, cnt)
  cands := wb_new(a, 8)
  i = 0
  while i < cnt {
    d : Decl = deref(lower_ctx::decl_get(decls, i))
    mut v : usize = 0
    if ap_cand(decls, src, d) {
      v = 1
      if ap_unseen(src, d) { v = 2 } else { q := wb_push(cands, a, i) }
    }
    k1 := wb_push(w, a, v)
    k2 := wb_push(m, a, 0)
    k3 := wb_push(t, a, 0)
    i = i + 1
  }
  AP_ST = Option(ptr(mut WBuf)).Some(w)
  AP_MEMO = Option(ptr(mut WBuf)).Some(m)
  AP_TREE = Option(ptr(mut WBuf)).Some(t)
  e := wb_new(a, 16)
  AP_EDGE = Option(ptr(mut WBuf)).Some(e)
  nc := wb_len(cands)
  if nc == 0 { return false }
  ap_scan(decls, src, w, e, a, cands, offs, lens)
  ap_walk(decls, w, e, cands, src, a)
  wb_len(e) > 0
}
## Whether `d` may have a caller the scans below do not see. An `@export`ed function has foreign callers; a
## name that is not an identifier (an operator glyph) is called through a spelling the text does not show;
## a synthesized name or a `@convert` is called where its name is not written (the band comment).
ap_unseen := fn(src : ptr(u8), d : Decl) -> bool {
  if d.name_len == 0 or not lower_layout::ll_ident_byte(src, d.name_start) { return true }
  lower::export_name(src, d.name_start, d.name_len).n != 0 or ap_synth_name(src, d.name_start, d.name_len)
    or lower::fn_is_convert(src, d.name_start, d.name_len)
}
## #1992: the callers of the declarations `w` marks 1, for a plan of the selector's own: pairs (callee,
## caller) in `e`, found as the plan above finds its own. A candidate with a caller no pair can name is set
## to 2, and so is every candidate when there is no source map to find callers with.
pub ap_callers := fn(decls : ptr(rt::Vec), src : ptr(u8), in out a : rt::Arena, w : ptr(mut WBuf), e : ptr(mut WBuf)) {
  cands := wb_new(a, 8)
  mut i : usize = 0
  while i < wb_len(w) {
    if wb_get(w, i) == 1 {
      if ap_unseen(src, deref(lower_ctx::decl_get(decls, i))) { ap_hold(w, i) } else { q := wb_push(cands, a, i) }
    }
    i = i + 1
  }
  mut mapped := false
  oso : Option(ptr(rt::Vec)) = IR_SM_OFFS
  lso : Option(ptr(rt::Vec)) = IR_SM_LENS
  match oso {
    Some(offs) => {
      match lso {
        Some(lens) => {
          mapped = true
          ap_scan(decls, src, w, e, a, cands, offs, lens)
        }
        None => {}
      }
    }
    None => {}
  }
  if not mapped {
    i = 0
    while i < wb_len(cands) {
      ap_hold(w, wb_get(cands, i))
      i = i + 1
    }
    return
  }
  ## `AP_TREE` reports on the plan above, not on this one.
  tree : Option(ptr(mut WBuf)) = AP_TREE
  AP_TREE = Option(ptr(mut WBuf)).None
  ap_walk(decls, w, e, cands, src, a)
  AP_TREE = tree
}
## #2531: the declarations that may reach `root` by a call at any depth, by the source text alone: word `i` of
## `seen` is 3 for each, and 4 for `root` itself unless it may reach itself. A declaration holds every identifier
## between its name and the next declaration's, and a name stands for every declaration spelled so, so the answer
## holds too many and not too few. A function the driver made (its name is in no file) is always one. False: some
## caller is not written in the text, and nothing is known.
pub text_reaching := fn(decls : ptr(rt::Vec), src : ptr(u8), in out a : rt::Arena, root : usize, seen : ptr(mut WBuf)) -> bool {
  oso : Option(ptr(rt::Vec)) = IR_SM_OFFS
  lso : Option(ptr(rt::Vec)) = IR_SM_LENS
  match oso {
    Some(offs) => {
      match lso {
        Some(lens) => { return tr_walk(decls, src, a, root, seen, offs, lens) }
        None => {}
      }
    }
    None => {}
  }
  false
}
tr_walk := fn(decls : ptr(rt::Vec), src : ptr(u8), in out a : rt::Arena, root : usize, seen : ptr(mut WBuf), offs : ptr(rt::Vec), lens : ptr(rt::Vec)) -> bool {
  cnt := rt::vec_len(deref(decls))
  mut i : usize = 0
  while i < cnt {
    d : Decl = deref(lower_ctx::decl_get(decls, i))
    mo : Option(u64) = module_of(d.name_start, offs, lens)
    match mo { Some(_k) => {}; None => { if i == root { return false }; if d.is_fn { q0 := wb_set(seen, i, 3) } } }
    i = i + 1
  }
  ## The names to look for; each is followed once.
  names := wb_new(a, 8)
  q1 := wb_set(seen, root, 4)
  q2 := wb_push(names, a, root)
  mut from : usize = 0
  while from < wb_len(names) {
    to := wb_len(names)
    i = from
    while i < to {
      if tr_unseen(src, deref(lower_ctx::decl_get(decls, wb_get(names, i)))) { return false }
      i = i + 1
    }
    mut f : usize = 0
    while f < rt::vec_len(deref(offs)) {
      tr_file(decls, src, a, seen, names, from, to, rt::vec_get(deref(offs), f), rt::vec_get(deref(lens), f))
      f = f + 1
    }
    from = to
  }
  true
}
## Whether `d` may be called where its name is not written (`ap_unseen`); `main` and `_start` are called by no
## function of the program.
tr_unseen := fn(src : ptr(u8), d : Decl) -> bool {
  if not d.is_fn { return false }
  nm := str_at((src + d.name_start), d.name_len)
  if d.name_len == 0 or nm == "main" or nm == "_start" { return false }
  if not lower_layout::ll_ident_byte(src, d.name_start) { return true }
  ap_synth_name(src, d.name_start, d.name_len) or lower::fn_is_convert(src, d.name_start, d.name_len)
}
## One file of `tr_walk`: each identifier spelled as one of `names[from, to)` marks the declaration it stands in.
tr_file := fn(decls : ptr(rt::Vec), src : ptr(u8), in out a : rt::Arena, seen : ptr(mut WBuf), names : ptr(mut WBuf), from : usize, to : usize, lo : usize, n : usize) {
  hi := lo + n
  mut p := lo
  mut lit := lo
  while p < hi {
    b := str_at((src + p), 1)
    if p >= lit and b == "#" {
      p = ap_line_end(src, p, hi)
    } else if p >= lit and (b == "\"" or b == "'") {
      lit = ap_lit_end(src, p, hi)
      p = p + 1
    } else if lower_layout::ll_ident_byte(src, p) {
      mut q := p
      while q < hi and lower_layout::ll_ident_byte(src, q) { q = q + 1 }
      mut c := from
      while c < to {
        gd : Decl = deref(lower_ctx::decl_get(decls, wb_get(names, c)))
        if p != gd.name_start and lower_ctx::streq(src, gd.name_start, gd.name_len, p, q - p) { tr_mark(decls, a, seen, names, lo, p) }
        c = c + 1
      }
      p = q
    } else {
      p = p + 1
    }
  }
}
## Mark the declaration that holds `p`, and around a lambda (a declaration without a name) the named one too.
tr_mark := fn(decls : ptr(rt::Vec), in out a : rt::Arena, seen : ptr(mut WBuf), names : ptr(mut WBuf), lo : usize, p : usize) {
  mut at := p
  mut going := true
  while going {
    going = false
    ro : Option(usize) = ap_owner(decls, lo, at)
    match ro {
      Some(r) => {
        if wb_get(seen, r) == 0 { q1 := wb_push(names, a, r) }
        q2 := wb_set(seen, r, 3)
        rd : Decl = deref(lower_ctx::decl_get(decls, r))
        if rd.name_len == 0 and rd.name_start > lo {
          at = rd.name_start - 1
          going = true
        }
      }
      None => {}
    }
  }
}
## The end of the string or character literal that opens at `p` (Grammar §2.4), or `hi`: `lexrt::lex_rt`'s
## rule, a backslash taking the next byte with it.
ap_lit_end := fn(src : ptr(u8), p : usize, hi : usize) -> usize {
  close := str_at((src + p), 1)
  mut q := p + 1
  while q < hi {
    c := str_at((src + q), 1)
    if c == close { return q + 1 }
    if c == "\\" { q = q + 2 } else { q = q + 1 }
  }
  hi
}
## The end of the line `p` is on: where a `#` comment stops (Grammar §2.5).
ap_line_end := fn(src : ptr(u8), p : usize, hi : usize) -> usize {
  mut q := p
  while q < hi and str_at((src + q), 1) != "\n" { q = q + 1 }
  q
}
## Every identifier occurrence of a candidate's name in the source files `offs`/`lens` (`ap_occur`), a
## comment's words left out: they call nothing, and a name there once held the function to its legacy
## emission (#1565). A literal's words still count, which only holds more; `lit` is the end of the last
## one, so a `#` inside it opens no comment.
ap_scan := fn(decls : ptr(rt::Vec), src : ptr(u8), w : ptr(mut WBuf), e : ptr(mut WBuf), in out a : rt::Arena, cands : ptr(mut WBuf), offs : ptr(rt::Vec), lens : ptr(rt::Vec)) {
  nc := wb_len(cands)
  ## A name outside every source file is the driver's (a `__hoflam<N>` clone): its call site was renamed.
  mut c0 : usize = 0
  while c0 < nc {
    g0 := wb_get(cands, c0)
    gd0 : Decl = deref(lower_ctx::decl_get(decls, g0))
    mo : Option(u64) = module_of(gd0.name_start, offs, lens)
    match mo { Some(_k) => {}; None => { ap_hold(w, g0) } }
    c0 = c0 + 1
  }
  ho := ap_clone_owners(decls, a, offs, lens)
  nf := rt::vec_len(deref(offs))
  mut f : usize = 0
  while f < nf {
    lo := rt::vec_get(deref(offs), f)
    hi := lo + rt::vec_get(deref(lens), f)
    mut p := lo
    mut lit := lo
    while p < hi {
      b := str_at((src + p), 1)
      if p >= lit and b == "#" {
        p = ap_line_end(src, p, hi)
      } else if p >= lit and (b == "\"" or b == "'") {
        lit = ap_lit_end(src, p, hi)
        p = p + 1
      } else if lower_layout::ll_ident_byte(src, p) {
        mut q := p
        while q < hi and lower_layout::ll_ident_byte(src, q) { q = q + 1 }
        mut c : usize = 0
        while c < nc {
          g := wb_get(cands, c)
          gd : Decl = deref(lower_ctx::decl_get(decls, g))
          if lower_ctx::streq(src, gd.name_start, gd.name_len, p, q - p) { ap_occur(decls, w, e, ho, a, g, lo, p, ap_called_at(src, q, hi)) }
          c = c + 1
        }
        p = q
      } else {
        p = p + 1
      }
    }
    f = f + 1
  }
}
## Word `i` is 1 when declaration `i` is the original of a `__hoflam<N>` clone (#1662). A clone's name
## lies outside every source file, but its parameters are copies of the original's, spans and all
## (`parser::clone_params`), so the declaration owning its first parameter's span is the original. A
## clone whose original cannot be found that way (no parameter, or a span outside every file) marks
## every declaration: the plan then holds each callee that has a caller at all (fail-closed).
ap_clone_owners := fn(decls : ptr(rt::Vec), in out a : rt::Arena, offs : ptr(rt::Vec), lens : ptr(rt::Vec)) -> ptr(mut WBuf) {
  cnt := rt::vec_len(deref(decls))
  ho := wb_new(a, cnt)
  mut i : usize = 0
  while i < cnt {
    k := wb_push(ho, a, 0)
    i = i + 1
  }
  mut lost := false
  i = 0
  while i < cnt {
    d : Decl = deref(lower_ctx::decl_get(decls, i))
    dm : Option(u64) = module_of(d.name_start, offs, lens)
    match dm {
      Some(_k) => {}
      None => {
        if d.is_fn and d.name_len != 0 {
          mut found := false
          match d.params_head {
            Some(pq) => {
              ps := deref(ast::param_p(pq)).ns
              pmo : Option(u64) = module_of(ps, offs, lens)
              match pmo {
                Some(f) => {
                  ro : Option(usize) = ap_owner(decls, rt::vec_get(deref(offs), usize(f)), ps)
                  match ro {
                    Some(r) => {
                      q := wb_set(ho, r, 1)
                      found = true
                    }
                    None => {}
                  }
                }
                None => {}
              }
            }
            None => {}
          }
          if not found { lost = true }
        }
      }
    }
    i = i + 1
  }
  if lost {
    i = 0
    while i < cnt {
      q := wb_set(ho, i, 1)
      i = i + 1
    }
  }
  ho
}
## ── the caller edges from the tree (#1675) ──
##
## `ap_scan` finds the callers from the SOURCE TEXT: an identifier occurrence belongs to the declaration
## whose name starts last before it. That answers for a call the author wrote, and not for one the driver
## makes in the tree: a `__hoflam<N>` clone's body is a copy of its original `H`'s, spans and all, so
## every call inside it is attributed to `H`, and a lifted lambda's body leaves its enclosing function
## while its calls stay attributed there. The tree the emitters actually see answers both, because each
## declaration owns its own nodes: a call is an edge from the declaration that carries it, and a name
## that is not called is a function value in that declaration's hands. `ap_walk` walks every
## declaration's post-rewrite tree (after `driver`'s index, iterator and lambda rewrites, which is the
## tree `select_input` builds from) and adds those edges. It never removes one: where the text sees a
## caller the tree does not, the plan keeps it, and where the text holds a callee the tree cannot
## explain, the plan keeps the hold. What the tree answers today is the clone's own call — the reason
## `ap_clone_owners` marks `H` and holds every callee it sees, whatever the selector would say.
## The name `[ns, ns+nl)` in declaration `di`'s tree names candidate `g`: a direct call (`call`) is the
## edge (g, di) when `di` is a plain non-generic function the selector can try; a name not called, and
## a call from a declaration the selector will not try, hold `g` (the same rules as `ap_occur`).
ap_tree_occur := fn(decls : ptr(rt::Vec), w : ptr(mut WBuf), e : ptr(mut WBuf), g : usize, di : usize, call : bool, in out a : rt::Arena) {
  if di == g { return }
  if not call {
    ap_hold(w, g)
    return
  }
  gd : Decl = deref(lower_ctx::decl_get(decls, di))
  if not gd.is_fn or gd.is_generic or gd.kind != lower_layout::DECL_KIND_FN {
    ap_hold(w, g)
    return
  }
  n := wb_len(e)
  if n >= 2 {
    if wb_get(e, n - 2) == g and wb_get(e, n - 1) == di { return }
  }
  q1 := wb_push(e, a, g)
  q2 := wb_push(e, a, di)
  ## When the carrier has no written name the text can attribute this call to, the driver made it: a
  ## lifted lambda carries `name_len` 0 with its `name_start` at the `fn` keyword, and a `__hoflam<N>`
  ## clone's name lies outside every source file. The plan now knows who calls it, and says so beside
  ## the verdict (#1675).
  mut hidden := gd.name_len == 0
  if not hidden {
    oso : Option(ptr(rt::Vec)) = IR_SM_OFFS
    lso : Option(ptr(rt::Vec)) = IR_SM_LENS
    match oso {
      Some(offs) => {
        match lso {
          Some(lens) => {
            mo : Option(u64) = module_of(gd.name_start, offs, lens)
            match mo { Some(_k) => {}; None => { hidden = true } }
          }
          None => {}
        }
      }
      None => {}
    }
  }
  if hidden {
    match AP_TREE { Some(tt) => { q := wb_set(tt, g, 1) }; None => {} }
  }
}
## Every candidate the name `[ns, ns+nl)` names, in declaration `di`'s tree (`ap_tree_occur`).
ap_tree_name := fn(decls : ptr(rt::Vec), w : ptr(mut WBuf), e : ptr(mut WBuf), cands : ptr(mut WBuf), src : ptr(u8), di : usize, ns : usize, nl : usize, call : bool, in out a : rt::Arena) {
  if nl == 0 { return }
  mut c : usize = 0
  while c < wb_len(cands) {
    g := wb_get(cands, c)
    gd : Decl = deref(lower_ctx::decl_get(decls, g))
    if lower_ctx::streq(src, gd.name_start, gd.name_len, ns, nl) { ap_tree_occur(decls, w, e, g, di, call, a) }
    c = c + 1
  }
}
## `ap_walk_expr` over an argument (or element / field-initializer / payload) list.
ap_walk_args := fn(decls : ptr(rt::Vec), w : ptr(mut WBuf), e : ptr(mut WBuf), cands : ptr(mut WBuf), src : ptr(u8), di : usize, ah : Option(ptr(mut Arg)), in out a : rt::Arena) {
  mut g : Option(ptr(mut Arg)) = ah
  loop {
    match g {
      Some(gq) => { ga := deref(arg_p(gq)); ap_walk_expr(decls, w, e, cands, src, di, ga.e, a); g = ga.next }
      None => { break }
    }
  }
}
## `ap_walk_expr` across a `match` arm list: each arm's statements and its value.
ap_walk_arms := fn(decls : ptr(rt::Vec), w : ptr(mut WBuf), e : ptr(mut WBuf), cands : ptr(mut WBuf), src : ptr(u8), di : usize, ah : Option(ptr(mut Arm)), in out a : rt::Arena) {
  mut arm : Option(ptr(mut Arm)) = ah
  loop {
    match arm {
      Some(armq) => {
        am := deref(ast::arm_p(armq))
        ap_walk_stmts(decls, w, e, cands, src, di, am.body_stmts, a)
        ap_walk_expr(decls, w, e, cands, src, di, am.body, a)
        arm = am.next
      }
      None => { break }
    }
  }
}
## Every call of a candidate inside expression `p`, in declaration `di` (#1675). A `Call` names its
## callee and is a call; a `Var` of that name is a function value, which holds the callee. The struct,
## enum and array literal heads carry values, not callees; `FnRef` names nothing readable — the
## declaration it points at is a lifted lambda, whose synthesized name `ap_scan` already holds.
ap_walk_expr := fn(decls : ptr(rt::Vec), w : ptr(mut WBuf), e : ptr(mut WBuf), cands : ptr(mut WBuf), src : ptr(u8), di : usize, p : ptr(Expr), in out a : rt::Arena) {
  if not expr_present(p) { return }
  match deref(p) {
    Expr::Num | Expr::BoolLit | Expr::StrLit | Expr::FloatLit | Expr::FnRef => {}
    Expr::Var(ns, nl) => { ap_tree_name(decls, w, e, cands, src, di, ns, nl, false, a) }
    Expr::Bin(op, l, r) => { ap_walk_expr(decls, w, e, cands, src, di, l, a); ap_walk_expr(decls, w, e, cands, src, di, r, a) }
    Expr::If(c, t, f) => { ap_walk_expr(decls, w, e, cands, src, di, c, a); ap_walk_expr(decls, w, e, cands, src, di, t, a); ap_walk_expr(decls, w, e, cands, src, di, f, a) }
    Expr::Match(sc, ah) => { ap_walk_expr(decls, w, e, cands, src, di, sc, a); ap_walk_arms(decls, w, e, cands, src, di, ah, a) }
    Expr::Call(cs, cl, nn, ah) => { ap_tree_name(decls, w, e, cands, src, di, cs, cl, true, a); ap_walk_args(decls, w, e, cands, src, di, ah, a) }
    Expr::StructLit(ss, sl, nf, fh) => { ap_walk_args(decls, w, e, cands, src, di, fh, a) }
    Expr::EnumLit(es, el, vs, vl, np, ph) => { ap_walk_args(decls, w, e, cands, src, di, ph, a) }
    Expr::ArrayLit(n, eh) => { ap_walk_args(decls, w, e, cands, src, di, eh, a) }
    Expr::Field(b, fs, fl) => { ap_walk_expr(decls, w, e, cands, src, di, b, a) }
    Expr::AddrOf(p0) => { ap_walk_expr(decls, w, e, cands, src, di, p0, a) }
    Expr::Deref(p0) => { ap_walk_expr(decls, w, e, cands, src, di, p0, a) }
    Expr::Index(b, ix) => { ap_walk_expr(decls, w, e, cands, src, di, b, a); ap_walk_expr(decls, w, e, cands, src, di, ix, a) }
    Expr::Slice(b, lo, hi) => { ap_walk_expr(decls, w, e, cands, src, di, b, a); ap_walk_expr(decls, w, e, cands, src, di, lo, a); ap_walk_expr(decls, w, e, cands, src, di, hi, a) }
    Expr::CompField(b, ix) => { ap_walk_expr(decls, w, e, cands, src, di, b, a); ap_walk_expr(decls, w, e, cands, src, di, ix, a) }
    Expr::Try(inner) => { ap_walk_expr(decls, w, e, cands, src, di, inner, a) }
    Expr::Unchecked(inner) => { ap_walk_expr(decls, w, e, cands, src, di, inner, a) }
    Expr::Bitcast(inner, ts, tl) => { ap_walk_expr(decls, w, e, cands, src, di, inner, a) }
    Expr::Lambda(fnpos, ph, rts, rtl, bh, value) => { ap_walk_stmts(decls, w, e, cands, src, di, bh, a); ap_walk_expr(decls, w, e, cands, src, di, value, a) }
    Expr::Loop(lb) => { ap_walk_stmts(decls, w, e, cands, src, di, lb, a) }
  }
}
## `ap_walk_expr` over a statement list: the same children each emitter walks, so a call the emitter
## reaches is an edge the plan sees (`driver`'s `d_idxop_stmts` is the shape this mirrors).
ap_walk_stmts := fn(decls : ptr(rt::Vec), w : ptr(mut WBuf), e : ptr(mut WBuf), cands : ptr(mut WBuf), src : ptr(u8), di : usize, head : Option(ptr(mut Stmt)), in out a : rt::Arena) {
  mut s : Option(ptr(mut Stmt)) = head
  loop {
    match s {
      Some(sq) => {
        st := deref(stmt_p(Stmt, sq))
        match st {
          Stmt::Assign(ns, nl, v, nx) => { ap_walk_expr(decls, w, e, cands, src, di, v, a) }
          Stmt::While(c, b, nx) => { ap_walk_expr(decls, w, e, cands, src, di, c, a); ap_walk_stmts(decls, w, e, cands, src, di, b, a) }
          Stmt::FieldAssign(bns, bnl, fns, fnl, fv, nx) => { ap_walk_expr(decls, w, e, cands, src, di, fv, a) }
          Stmt::Return(rv, nx) => { ap_walk_expr(decls, w, e, cands, src, di, rv, a) }
          Stmt::If(c, th, el, nx) => { ap_walk_expr(decls, w, e, cands, src, di, c, a); ap_walk_stmts(decls, w, e, cands, src, di, th, a); ap_walk_stmts(decls, w, e, cands, src, di, el, a) }
          Stmt::Match(sc, ah, nx) => { ap_walk_expr(decls, w, e, cands, src, di, sc, a); ap_walk_arms(decls, w, e, cands, src, di, ah, a) }
          Stmt::For(fns, fnl, lo, hi, b, nx) => { ap_walk_expr(decls, w, e, cands, src, di, lo, a); ap_walk_expr(decls, w, e, cands, src, di, hi, a); ap_walk_stmts(decls, w, e, cands, src, di, b, a) }
          Stmt::DerefAssign(p0, v, nx) => { ap_walk_expr(decls, w, e, cands, src, di, p0, a); ap_walk_expr(decls, w, e, cands, src, di, v, a) }
          Stmt::IndexAssign(b, ix, v, nx) => { ap_walk_expr(decls, w, e, cands, src, di, b, a); ap_walk_expr(decls, w, e, cands, src, di, ix, a); ap_walk_expr(decls, w, e, cands, src, di, v, a) }
          Stmt::IndexFieldAssign(b, ix, fs, fl, v, nx) => { ap_walk_expr(decls, w, e, cands, src, di, b, a); ap_walk_expr(decls, w, e, cands, src, di, ix, a); ap_walk_expr(decls, w, e, cands, src, di, v, a) }
          Stmt::FieldPathAssign(pl, fpv, nx) => { ap_walk_expr(decls, w, e, cands, src, di, pl, a); ap_walk_expr(decls, w, e, cands, src, di, fpv, a) }
          Stmt::Loop(lb, nx) => { ap_walk_stmts(decls, w, e, cands, src, di, lb, a) }
          Stmt::Break(bv, bl, nx) => { ap_walk_expr(decls, w, e, cands, src, di, bv, a) }
          Stmt::Continue => {}
          Stmt::ExprStmt(x, nx) => { ap_walk_expr(decls, w, e, cands, src, di, x, a) }
          Stmt::CompIf(c, th, el, nx) => { ap_walk_expr(decls, w, e, cands, src, di, c, a); ap_walk_stmts(decls, w, e, cands, src, di, th, a); ap_walk_stmts(decls, w, e, cands, src, di, el, a) }
          Stmt::CompFor(vs, vl, iv, cb, nx) => { ap_walk_stmts(decls, w, e, cands, src, di, cb, a) }
          Stmt::CompMatch(sc, ah, nx) => { ap_walk_expr(decls, w, e, cands, src, di, sc, a); ap_walk_arms(decls, w, e, cands, src, di, ah, a) }
          Stmt::CompForRange(vs, vl, lo, hi, rb, nx) => { ap_walk_expr(decls, w, e, cands, src, di, lo, a); ap_walk_expr(decls, w, e, cands, src, di, hi, a); ap_walk_stmts(decls, w, e, cands, src, di, rb, a) }
          Stmt::Unchecked(ub, nx) => { ap_walk_stmts(decls, w, e, cands, src, di, ub, a) }
          Stmt::AllocWith(ae, ab, nx) => { ap_walk_expr(decls, w, e, cands, src, di, ae, a); ap_walk_stmts(decls, w, e, cands, src, di, ab, a) }
        }
        s = ast::stmt_next(sq)
      }
      None => { break }
    }
  }
}
## The tree walk of every function declaration (#1675): the callers the emitters see, each attributed to
## the declaration that carries the call. A `__hoflam<N>` clone is one of those callers in its own right,
## and being one lifts nothing: the hold on its original stays live a few lines above, where `ap_occur`
## answers `ap_hold(w, g)` for a callee called from a declaration `ap_clone_owners` marked (#1662). So
## the walk ADDS the clone's own edges — the calls the text scan cannot attribute to the declaration that
## makes them — and REMOVES none: a callee held by its original stays held.
ap_walk := fn(decls : ptr(rt::Vec), w : ptr(mut WBuf), e : ptr(mut WBuf), cands : ptr(mut WBuf), src : ptr(u8), in out a : rt::Arena) {
  cnt := rt::vec_len(deref(decls))
  mut i : usize = 0
  while i < cnt {
    d : Decl = deref(lower_ctx::decl_get(decls, i))
    if d.is_fn {
      ap_walk_stmts(decls, w, e, cands, src, i, d.body_stmts, a)
      ap_walk_expr(decls, w, e, cands, src, i, d.value, a)
    }
    i = i + 1
  }
}
## Start a round of the fixpoint: answers true while the previous round held a callee (and for the
## first round), forgetting every selector answer, which a newly held callee may change.
pub ap_round := fn(first : bool) -> bool {
  if not first and not AP_MOVED { return false }
  AP_MOVED = false
  match AP_MEMO {
    Some(m) => {
      mut i : usize = 0
      while i < wb_len(m) {
        q := wb_set(m, i, 0)
        i = i + 1
      }
    }
    None => {}
  }
  true
}
pub ap_edges := fn() -> usize { match AP_EDGE { Some(e) => { wb_len(e) / 2 }; None => { 0 } } }
## The caller of pair `k` the selector has to try, when its callee is still admitted and that caller has
## not been tried this round; a caller already refused holds the callee here.
pub ap_next_trial := fn(k : usize) -> Option(usize) {
  match AP_ST {
    Some(w) => {
      match AP_EDGE {
        Some(e) => {
          match AP_MEMO {
            Some(m) => {
              g := wb_get(e, 2 * k)
              r := wb_get(e, 2 * k + 1)
              if wb_get(w, g) != 1 { return Option(usize).None }
              if wb_get(w, r) == 2 {
                ap_hold(w, g)
                return Option(usize).None
              }
              mv := wb_get(m, r)
              if mv == 2 { ap_hold(w, g) }
              if mv == 0 { return Option(usize).Some(r) }
            }
            None => {}
          }
        }
        None => {}
      }
    }
    None => {}
  }
  Option(usize).None
}
## The selector's answer for the caller of pair `k`: selected, or refused (which holds the callee).
pub ap_trial_result := fn(k : usize, ok : bool) {
  match AP_EDGE {
    Some(e) => {
      r := wb_get(e, 2 * k + 1)
      mut v : usize = 2
      if ok { v = 1 }
      match AP_MEMO {
        Some(m) => { q := wb_set(m, r, v) }
        None => {}
      }
      if not ok {
        match AP_ST {
          Some(w) => { ap_hold(w, wb_get(e, 2 * k)) }
          None => {}
        }
      }
    }
    None => {}
  }
}

## Build declaration `di` of `decls` and verify it, for a selector.
pub select_input := fn(p : IrProg, decls : ptr(rt::Vec), src : ptr(u8), di : usize, in out a : rt::Arena) -> SelIn {
  mut why := BuildWhy(c = Construct.CEmpty, w = NyWhy.NwOutside, span = 0)
  select_input_why(p, decls, src, di, a, why)
}
## `select_input`, answering in `why` what the builder refused and where (#2188: a caller with no legacy
## emitter behind it reports the refusal instead of falling back).
pub select_input_why := fn(p : IrProg, decls : ptr(rt::Vec), src : ptr(u8), di : usize, in out a : rt::Arena, in out why : BuildWhy) -> SelIn {
  ## unchecked-ok: `decls` holds Decl record addresses (the parser's `rt::Vec` of handles).
  dp : ptr(Decl) = unchecked bitcast(ptr(Decl), rt::vec_get(deref(decls), di))
  d : Decl = deref(dp)
  if not d.is_fn or d.name_len == 0 { return SelIn.SiLegacy }
  ## A fixed-array parameter function a legacy caller may reach stays legacy (the band comment above).
  if ap_held(decls, src, di, d) { x86why_note(src, d, no_targs(), "held: a legacy caller may pass its fixed-array parameter"); return SelIn.SiLegacy }
  why.span = u64(d.name_start)
  ## #1781: the builder reads the tree sema typed, with each identity-class `bitcast` the emit entry
  ## erased put back for the build; the legacy lowerers read the erased one again after it.
  ast::bitcast_identity_unerase()
  out : BuildOut = build_one(p, decls, src, di, a, why)
  ast::bitcast_identity_reerase()
  x86why_refusal(src, d, no_targs(), out, why)
  sel_verified(p, src, d, out, a)
}
## #1994: the selector's input for mono's instance `ii` of generic function `gi` at the written type
## arguments `t`, built by `build_inst` (in the instance's record context) and verified as any function.
## The instance's label and convention are the selector's to check; `SiLegacy` keeps the legacy body.
pub select_input_inst := fn(p : IrProg, decls : ptr(rt::Vec), src : ptr(u8), gi : usize, ii : usize, t : IrTArgs, in out a : rt::Arena) -> SelIn {
  mut why := BuildWhy(c = Construct.CEmpty, w = NyWhy.NwOutside, span = 0)
  select_input_inst_why(p, decls, src, gi, ii, t, a, why)
}
## `select_input_inst`, answering in `why` what the builder refused and where, as `select_input_why`.
pub select_input_inst_why := fn(p : IrProg, decls : ptr(rt::Vec), src : ptr(u8), gi : usize, ii : usize, t : IrTArgs, in out a : rt::Arena, in out why : BuildWhy) -> SelIn {
  ## unchecked-ok: `decls` holds Decl record addresses (the parser's `rt::Vec` of handles).
  dp : ptr(Decl) = unchecked bitcast(ptr(Decl), rt::vec_get(deref(decls), gi))
  d : Decl = deref(dp)
  why.span = u64(d.name_start)
  ## #1781, as in `select_input`: the build reads the unerased tree, the legacy lowerers the erased one.
  ast::bitcast_identity_unerase()
  out : BuildOut = build_inst(p, decls, src, gi, ii, t, a, why)
  ast::bitcast_identity_reerase()
  x86why_refusal(src, d, t, out, why)
  sel_verified(p, src, d, out, a)
}
## #1994 slice 3: generic `gi` as its instance at `t` presents its result to a selector (`build`'s
## `inst_sig_decl`): a `-> T` at a struct or enum argument reads as that argument.
pub inst_result_decl := fn(decls : ptr(rt::Vec), src : ptr(u8), gi : usize, t : IrTArgs, in out a : rt::Arena) -> Decl {
  inst_sig_decl(decls, src, gi, t, a)
}
## #1994 slice 10: the result type of a call of generic `gi` with its written type arguments put in
## (`build`'s `call_ret_spelled`), for mono's collector.
pub inst_call_ret := fn(decls : ptr(rt::Vec), src : ptr(u8), gi : usize, na : usize, ah : Option(ptr(mut Arg)), in out a : rt::Arena) -> Option(lower_ctx::CSpan) {
  call_ret_spelled(decls, src, gi, na, ah, a)
}
## A built function the verifier accepts goes to the selector; a verifier refusal is a located internal
## error on stderr (docs/ir.md §5) and the function stays legacy, as does a refused one.
sel_verified := fn(p : IrProg, src : ptr(u8), d : Decl, out : BuildOut, in out a : rt::Arena) -> SelIn {
  match out {
    Built(fid) => {
      f := prog_fn(p, fid)
      r : VRule = verify_fn(p, f, a)
      if vrule_is_ok(r) { return SelIn.SiBuilt(f) }
      mut eb := rt::strbuf(a, 4096)
      put(eb, "alatyr: internal: IR verify ")
      put_rule(eb, r)
      put(eb, " in ")
      put_qual_name(eb, src, d)
      put(eb, " at ")
      mut at : usize = d.name_start
      if V_AT < fn_ninst(f) {
        vip := fn_inst(f, V_AT)
        if i_has_span(vip) { at = i_span(vip) }
      }
      put_src_loc(eb, src, at)
      put(eb, "\n")
      IR_VERIFY_FAILED = IR_VERIFY_FAILED + 1
      ew := rt::sb_flush(eb, 2)
      if ew < 0 { panic("selfhost: ir — the IR verifier's located error could not be written to stderr") }
      SelIn.SiLegacy
    }
    Refused => { SelIn.SiLegacy }
  }
}

## ───────────────────────────── the self-test (`alatyr ir --self-test`) ─────────────────────────────
##
## Builds a small program by hand, verifies it (it must pass), prints it (the text must equal the golden
## copy below), then builds one PLANTED function per verifier rule — each broken in exactly one way —
## and requires the verifier to refuse each with exactly the rule it plants. A verifier nobody has seen
## refuse anything is decoration; this is the proof each rule is live. Exit status = failures.

## An instruction of op `o` at type `ty`/`sg` in mode `md`.
st_mk := fn(o : Op, ty : Kty, sg : Sgn, md : Mode) -> IrInst {
  mut it := inst0(o)
  it.ty = ty
  it.sg = sg
  it.md = md
  it
}
## `%d = <o>.<md>.<sg> ty x, y`, optionally trapping with kind `tk` at `span`.
e_bin := fn(f : ptr(mut IrFn), in out a : rt::Arena, o : Op, md : Mode, sg : Sgn, ty : Kty, d : VRegId, x : Opnd, y : Opnd) -> usize {
  mut it := st_mk(o, ty, sg, md)
  set_dst(it, d)
  set_a(it, x)
  set_b(it, y)
  emit(f, a, it)
}
## …the same with a trap kind and a span (a `chk` op, V9).
e_binc := fn(f : ptr(mut IrFn), in out a : rt::Arena, o : Op, sg : Sgn, ty : Kty, d : VRegId, x : Opnd, y : Opnd, tk : TrapKind, span : usize) -> usize {
  mut it := st_mk(o, ty, sg, Mode.MdChk)
  set_dst(it, d)
  set_a(it, x)
  set_b(it, y)
  it.tk = tk
  set_span(it, span)
  emit(f, a, it)
}
e_const := fn(f : ptr(mut IrFn), in out a : rt::Arena, ty : Kty, sg : Sgn, d : VRegId, x : i64) -> usize {
  mut it := st_mk(Op.OpConst, ty, sg, Mode.MdNone)
  set_dst(it, d)
  ox1 := o_imm(x)
  set_a(it, ox1)
  emit(f, a, it)
}
## `%d = fconst T bits`: `bits` is the value's encoding, an `f32`'s in the low word (docs/ir.md §3.4).
e_fconst := fn(f : ptr(mut IrFn), in out a : rt::Arena, ty : Kty, d : VRegId, bits : i64) -> usize {
  mut it := st_mk(Op.OpFConst, ty, Sgn.SgNone, Mode.MdNone)
  set_dst(it, d)
  ox := o_imm(bits)
  set_a(it, ox)
  emit(f, a, it)
}
e_cmp := fn(f : ptr(mut IrFn), in out a : rt::Arena, c : Cc, sg : Sgn, ty : Kty, d : VRegId, x : Opnd, y : Opnd) -> usize {
  mut it := st_mk(Op.OpCmp, ty, sg, Mode.MdNone)
  it.cc = c
  set_dst(it, d)
  set_a(it, x)
  set_b(it, y)
  emit(f, a, it)
}
e_width := fn(f : ptr(mut IrFn), in out a : rt::Arena, o : Op, sg : Sgn, ty : Kty, from : Kty, d : VRegId, x : VRegId) -> usize {
  mut it := st_mk(o, ty, sg, Mode.MdNone)
  it.from = from
  set_dst(it, d)
  ox2 := o_vreg(x)
  set_a(it, ox2)
  emit(f, a, it)
}
## A region opener (`block`/`loop` with label `l`, or `unchecked`).
e_open := fn(f : ptr(mut IrFn), in out a : rt::Arena, o : Op, l : LabelId) -> usize {
  mut it := inst0(o)
  it.lbl = usize(l)
  emit(f, a, it)
}
e_if := fn(f : ptr(mut IrFn), in out a : rt::Arena, c : VRegId) -> usize {
  mut it := inst0(Op.OpIf)
  ox3 := o_vreg(c)
  set_a(it, ox3)
  emit(f, a, it)
}
e_plain := fn(f : ptr(mut IrFn), in out a : rt::Arena, o : Op) -> usize {
  it := inst0(o)
  emit(f, a, it)
}
e_br := fn(f : ptr(mut IrFn), in out a : rt::Arena, o : Op, c : Opnd, l : LabelId) -> usize {
  mut it := inst0(o)
  set_a(it, c)
  it.lbl = usize(l)
  emit(f, a, it)
}
e_ret := fn(f : ptr(mut IrFn), in out a : rt::Arena, x : Opnd) -> usize {
  mut it := inst0(Op.OpRet)
  set_a(it, x)
  emit(f, a, it)
}
e_trap_if := fn(f : ptr(mut IrFn), in out a : rt::Arena, c : VRegId, tk : TrapKind, span : usize, located : bool) -> usize {
  mut it := inst0(Op.OpTrapIf)
  ox4 := o_vreg(c)
  set_a(it, ox4)
  it.tk = tk
  if located { set_span(it, span) }
  emit(f, a, it)
}
e_mem := fn(f : ptr(mut IrFn), in out a : rt::Arena, o : Op, ty : Kty, sg : Sgn, d : Opnd, adr : Opnd, off : i64, val : Opnd) -> usize {
  mut it := st_mk(o, ty, sg, Mode.MdNone)
  if opndk_is_vreg(d.k) { it.dk = d.k; it.dv = d.v }
  set_a(it, adr)
  set_b(it, val)
  it.off = off
  emit(f, a, it)
}
## `%d = call callee(args…)`, the arguments pushed onto the pool first.
e_call2 := fn(f : ptr(mut IrFn), in out a : rt::Arena, callee : Opnd, d : VRegId, x : VRegId, y : VRegId) -> usize {
  mut it := inst0(Op.OpCall)
  set_dst(it, d)
  set_a(it, callee)
  it.pool = pool_push(f, a, usize(x))
  k := pool_push(f, a, usize(y))
  it.n = 2
  emit(f, a, it)
}
e_call1 := fn(f : ptr(mut IrFn), in out a : rt::Arena, callee : Opnd, d : VRegId, x : VRegId) -> usize {
  mut it := inst0(Op.OpCall)
  set_dst(it, d)
  set_a(it, callee)
  it.pool = pool_push(f, a, usize(x))
  it.n = 1
  emit(f, a, it)
}

## The two well-formed functions every run builds: `add2` and `tour` (which calls `add2`).
st_add2 := fn(p : IrProg, in out a : rt::Arena) -> ptr(mut IrFn) {
  nm := "add2"
  f := fn_new(a, nm.ptr, nm.len, true, Kty.KI64, Sgn.SgS)
  x := new_param(f, a, Kty.KI64, Sgn.SgS)
  y := new_param(f, a, Kty.KI64, Sgn.SgS)
  r := new_vreg(f, a, Kty.KI64, Sgn.SgS)
  ox5 := o_vreg(x)
  ox6 := o_vreg(y)
  k1 := e_binc(f, a, Op.OpAdd, Sgn.SgS, Kty.KI64, r, ox5, ox6, TrapKind.TkOverflow, 11)
  ox7 := o_vreg(r)
  k2 := e_ret(f, a, ox7)
  fi := prog_add(p, a, f)
  f
}
st_tour := fn(p : IrProg, in out a : rt::Arena) -> ptr(mut IrFn) {
  nm := "tour"
  f := fn_new(a, nm.ptr, nm.len, true, Kty.KI64, Sgn.SgS)
  x := new_param(f, a, Kty.KI64, Sgn.SgS)
  b := new_param(f, a, Kty.KI8, Sgn.SgU)
  fr := new_frame(f, a, 16, 8)
  seven := new_vreg(f, a, Kty.KI64, Sgn.SgS)
  lt := new_vreg(f, a, Kty.KBool, Sgn.SgNone)
  r := new_vreg(f, a, Kty.KI64, Sgn.SgS)
  z := new_vreg(f, a, Kty.KBool, Sgn.SgNone)
  q := new_vreg(f, a, Kty.KI64, Sgn.SgS)
  ge := new_vreg(f, a, Kty.KBool, Sgn.SgNone)
  wide := new_vreg(f, a, Kty.KI64, Sgn.SgS)
  sum := new_vreg(f, a, Kty.KI64, Sgn.SgS)
  nar := new_vreg(f, a, Kty.KI8, Sgn.SgS)
  back := new_vreg(f, a, Kty.KI8, Sgn.SgS)
  again := new_vreg(f, a, Kty.KI64, Sgn.SgS)
  res := new_vreg(f, a, Kty.KI64, Sgn.SgS)
  l0 := new_label(f)
  l1 := new_label(f)
  l2 := new_label(f)
  l3 := new_label(f)
  k0 := e_const(f, a, Kty.KI64, Sgn.SgS, seven, 7)
  ox8 := o_vreg(x)
  ox9 := o_vreg(seven)
  k1 := e_cmp(f, a, Cc.CcLt, Sgn.SgS, Kty.KI64, lt, ox8, ox9)
  k2 := e_if(f, a, lt)
  ox10 := o_vreg(x)
  ox11 := o_none()
  k3 := e_bin(f, a, Op.OpMov, Mode.MdNone, Sgn.SgNone, Kty.KI64, r, ox10, ox11)
  k4 := e_plain(f, a, Op.OpElse)
  ox12 := o_vreg(x)
  ox13 := o_vreg(seven)
  k5 := e_binc(f, a, Op.OpSub, Sgn.SgS, Kty.KI64, r, ox12, ox13, TrapKind.TkOverflow, 21)
  k6 := e_plain(f, a, Op.OpEnd)
  ox14 := o_vreg(seven)
  ox15 := o_imm(0)
  k7 := e_cmp(f, a, Cc.CcEq, Sgn.SgNone, Kty.KI64, z, ox14, ox15)
  k8 := e_trap_if(f, a, z, TrapKind.TkDivZero, 30, true)
  ox16 := o_vreg(r)
  ox17 := o_vreg(seven)
  k9 := e_binc(f, a, Op.OpDiv, Sgn.SgS, Kty.KI64, q, ox16, ox17, TrapKind.TkDivZero, 30)
  k10 := e_open(f, a, Op.OpBlock, l0)
  k11 := e_open(f, a, Op.OpLoop, l1)
  ox18 := o_vreg(q)
  ox19 := o_imm(100)
  k12 := e_cmp(f, a, Cc.CcGe, Sgn.SgS, Kty.KI64, ge, ox18, ox19)
  ox20 := o_vreg(ge)
  k13 := e_br(f, a, Op.OpBrIf, ox20, l0)
  mut step := st_mk(Op.OpAdd, Kty.KI64, Sgn.SgNone, Mode.MdWrap)
  set_dst(step, q)
  ox21 := o_vreg(q)
  set_a(step, ox21)
  ox22 := o_imm(1)
  set_b(step, ox22)
  step.proven = true
  k14 := emit(f, a, step)
  ox23 := o_none()
  k15 := e_br(f, a, Op.OpBr, ox23, l1)
  k16 := e_plain(f, a, Op.OpEnd)
  k17 := e_plain(f, a, Op.OpEnd)
  k18 := e_open(f, a, Op.OpUnch, LabelId(0))
  k19 := e_width(f, a, Op.OpExt, Sgn.SgU, Kty.KI64, Kty.KI8, wide, b)
  ox24 := o_vreg(wide)
  ox25 := o_vreg(wide)
  k20 := e_bin(f, a, Op.OpAdd, Mode.MdWrap, Sgn.SgNone, Kty.KI64, sum, ox24, ox25)
  k21 := e_width(f, a, Op.OpExt, Sgn.SgS, Kty.KI8, Kty.KI64, nar, sum)
  k22 := e_plain(f, a, Op.OpEnd)
  ox26 := o_none()
  ox27 := o_frame(fr)
  ox28 := o_vreg(nar)
  k23 := e_mem(f, a, Op.OpStore, Kty.KI8, Sgn.SgNone, ox26, ox27, 4, ox28)
  ox29 := o_vreg(back)
  ox30 := o_frame(fr)
  ox31 := o_none()
  k24 := e_mem(f, a, Op.OpLoad, Kty.KI8, Sgn.SgS, ox29, ox30, 4, ox31)
  k25 := e_width(f, a, Op.OpExt, Sgn.SgS, Kty.KI64, Kty.KI8, again, back)
  ox32 := o_fn(FnId(0))
  k26 := e_call2(f, a, ox32, res, q, again)
  k27 := e_open(f, a, Op.OpBlock, l2)
  k28 := e_open(f, a, Op.OpBlock, l3)
  mut sw := inst0(Op.OpSwitch)
  ox33 := o_vreg(res)
  set_a(sw, ox33)
  sw.pool = pool_push(f, a, 0)
  k29 := pool_push(f, a, usize(l3))
  sw.n = 1
  sw.lbl = usize(l2)
  k30 := emit(f, a, sw)
  k31 := e_plain(f, a, Op.OpEnd)
  k32 := e_const(f, a, Kty.KI64, Sgn.SgS, res, 1)
  k33 := e_plain(f, a, Op.OpEnd)
  ox34 := o_vreg(res)
  k34 := e_ret(f, a, ox34)
  fi := prog_add(p, a, f)
  f
}

## The golden text of the two well-formed functions. A change to the printer changes this string in the
## same commit, on purpose.
st_golden := fn() -> str {
  "fn add2(%0 : i64 s, %1 : i64 s) -> i64 s {\n  %2 = add.chk.s i64 %0, %1 overflow  @11\n  ret %2\n}\nfn tour(%0 : i64 s, %1 : i8 u) -> i64 s {\n  $0 : frame 16 align 8\n  %2 = const.s i64 7\n  %3 = cmp.<.s i64 %0, %2\n  if %3 {\n    %4 = mov i64 %0\n  } else {\n    %4 = sub.chk.s i64 %0, %2 overflow  @21\n  }\n  %5 = cmp.== i64 %2, 0\n  trap_if %5 div_zero  @30\n  %6 = div.chk.s i64 %4, %2 div_zero  @30\n  block L0 {\n    loop L1 {\n      %7 = cmp.>=.s i64 %6, 100\n      br_if %7 L0\n      %6 = add.wrap i64 %6, 1  !proven\n      br L1\n    }\n  }\n  unchecked {\n    %8 = ext.u i64 <- i8 %1\n    %9 = add.wrap i64 %8, %8\n    %10 = ext.s i8 <- i64 %9\n  }\n  store i8 [$0 + 4], %10\n  %11 = load.s i8 [$0 + 4]\n  %12 = ext.s i64 <- i8 %11\n  %13 = call @add2(%6, %12)\n  block L2 {\n    block L3 {\n      switch %13 [0 -> L3] default L2\n    }\n    %13 = const.s i64 1\n  }\n  ret %13\n}\n"
}

## One planted function: a single broken instruction in an otherwise well-formed body. `which` selects
## the plant (`st_want` names the rule it breaks); `st_plant` answers what the verifier said.
st_plant := fn(p : IrProg, in out a : rt::Arena, which : usize) -> VRule {
  nm := "planted"
  f := fn_new(a, nm.ptr, nm.len, true, Kty.KI64, Sgn.SgS)
  x := new_param(f, a, Kty.KI64, Sgn.SgS)
  y := new_param(f, a, Kty.KI64, Sgn.SgS)
  r := new_vreg(f, a, Kty.KI64, Sgn.SgS)
  if which == 0 {
    ## V1 — the result vreg is an i32, the op works at i64.
    w32 := new_vreg(f, a, Kty.KI32, Sgn.SgS)
    ox35 := o_vreg(x)
    ox36 := o_vreg(y)
    k := e_binc(f, a, Op.OpAdd, Sgn.SgS, Kty.KI64, w32, ox35, ox36, TrapKind.TkOverflow, 5)
  } else if which == 1 {
    ## V2 — a vreg of no kernel type.
    nv := new_vreg(f, a, Kty.KNone, Sgn.SgNone)
  } else if which == 2 {
    ## V3 — wrapping arithmetic producing a narrow type without `ext`/`fit`.
    n1 := new_vreg(f, a, Kty.KI8, Sgn.SgS)
    n2 := new_vreg(f, a, Kty.KI8, Sgn.SgS)
    k1 := e_const(f, a, Kty.KI8, Sgn.SgS, n1, 5)
    ox37 := o_vreg(n1)
    ox38 := o_vreg(n1)
    k2 := e_binc(f, a, Op.OpAdd, Sgn.SgS, Kty.KI8, n2, ox37, ox38, TrapKind.TkOverflow, 5)
  } else if which == 3 {
    ## V4 — an UNSIGNED divide over signed operands (#764's shape, spelled).
    ox39 := o_vreg(x)
    ox40 := o_vreg(y)
    k := e_binc(f, a, Op.OpDiv, Sgn.SgU, Kty.KI64, r, ox39, ox40, TrapKind.TkDivZero, 5)
  } else if which == 4 {
    ## V5 — a vreg read before any path assigns it.
    u := new_vreg(f, a, Kty.KI64, Sgn.SgS)
    ox41 := o_vreg(x)
    ox42 := o_vreg(u)
    k := e_binc(f, a, Op.OpAdd, Sgn.SgS, Kty.KI64, r, ox41, ox42, TrapKind.TkOverflow, 5)
  } else if which == 5 {
    ## V5 — assigned on the then-arm only of an `if` with no `else`, then read after it.
    c := new_vreg(f, a, Kty.KBool, Sgn.SgNone)
    u := new_vreg(f, a, Kty.KI64, Sgn.SgS)
    ox43 := o_vreg(x)
    ox44 := o_vreg(y)
    k1 := e_cmp(f, a, Cc.CcLt, Sgn.SgS, Kty.KI64, c, ox43, ox44)
    k2 := e_if(f, a, c)
    k3 := e_const(f, a, Kty.KI64, Sgn.SgS, u, 1)
    k4 := e_plain(f, a, Op.OpEnd)
    ox45 := o_vreg(x)
    ox46 := o_vreg(u)
    k5 := e_binc(f, a, Op.OpAdd, Sgn.SgS, Kty.KI64, r, ox45, ox46, TrapKind.TkOverflow, 5)
  } else if which == 6 {
    ## V6 — an 8-byte store at offset 12 of a 16-byte frame object.
    fr := new_frame(f, a, 16, 8)
    ox47 := o_none()
    ox48 := o_frame(fr)
    ox49 := o_vreg(x)
    k := e_mem(f, a, Op.OpStore, Kty.KI64, Sgn.SgNone, ox47, ox48, 12, ox49)
  } else if which == 7 {
    ## V7 — a `br` to a label no enclosing region carries.
    l := new_label(f)
    ox50 := o_none()
    k := e_br(f, a, Op.OpBr, ox50, l)
  } else if which == 8 {
    ## V7 — an instruction after a terminator in the same sequence.
    ox51 := o_vreg(x)
    k1 := e_ret(f, a, ox51)
    k2 := e_const(f, a, Kty.KI64, Sgn.SgS, r, 1)
  } else if which == 9 {
    ## V7 — a function with a result that falls off its end.
    k := e_const(f, a, Kty.KI64, Sgn.SgS, r, 1)
  } else if which == 10 {
    ## V8 — `add2` called with one argument.
    ox52 := o_fn(FnId(0))
    k := e_call1(f, a, ox52, r, x)
  } else if which == 11 {
    ## V9 — a `trap_if` with no source span.
    c := new_vreg(f, a, Kty.KBool, Sgn.SgNone)
    ox53 := o_vreg(x)
    ox54 := o_imm(0)
    k1 := e_cmp(f, a, Cc.CcEq, Sgn.SgNone, Kty.KI64, c, ox53, ox54)
    k2 := e_trap_if(f, a, c, TrapKind.TkDivZero, 0, false)
  } else if which == 12 {
    ## V10 — a `chk` op inside an `unchecked` region.
    k1 := e_open(f, a, Op.OpUnch, LabelId(0))
    ox55 := o_vreg(x)
    ox56 := o_vreg(y)
    k2 := e_binc(f, a, Op.OpAdd, Sgn.SgS, Kty.KI64, r, ox55, ox56, TrapKind.TkOverflow, 5)
    k3 := e_plain(f, a, Op.OpEnd)
  } else if which == 14 {
    ## V8 — a `call_c` of an IR function, which has no C convention.
    mut cc := inst0(Op.OpCallC)
    set_dst(cc, r)
    ox60 := o_fn(FnId(0))
    set_a(cc, ox60)
    cc.pool = pool_push(f, a, usize(x))
    k1 := pool_push(f, a, usize(y))
    cc.n = 2
    k2 := emit(f, a, cc)
  } else if which == 15 {
    ## V8 — a `call_c` with a float argument, which the integer registers do not carry.
    fv := new_vreg(f, a, Kty.KF64, Sgn.SgNone)
    ox61 := o_none()
    mut fc := inst0(Op.OpFConst)
    fc.ty = Kty.KF64
    set_dst(fc, fv)
    k1 := emit(f, a, fc)
    mut cf := inst0(Op.OpCallC)
    set_dst(cf, r)
    ox62 := o_sym(SymId(0))
    set_a(cf, ox62)
    cf.pool = pool_push(f, a, usize(fv))
    cf.n = 1
    k2 := emit(f, a, cf)
  } else {
    ## V10 — a `wrap` op outside any `unchecked` region, not proven.
    ox57 := o_vreg(x)
    ox58 := o_vreg(y)
    k := e_bin(f, a, Op.OpAdd, Mode.MdWrap, Sgn.SgNone, Kty.KI64, r, ox57, ox58)
  }
  ox59 := o_vreg(x)
  if which != 9 { kr := e_ret(f, a, ox59) }
  fi := prog_add(p, a, f)
  verify_fn(p, f, a)
}
## The rule plant `which` breaks.
st_want := fn(which : usize) -> VRule {
  if which == 0 { return VRule.V1 }
  if which == 1 { return VRule.V2 }
  if which == 2 { return VRule.V3 }
  if which == 3 { return VRule.V4 }
  if which == 4 or which == 5 { return VRule.V5 }
  if which == 6 { return VRule.V6 }
  if which == 7 or which == 8 or which == 9 { return VRule.V7 }
  if which == 10 or which == 14 or which == 15 { return VRule.V8 }
  if which == 11 { return VRule.V9 }
  VRule.V10
}
st_plants := fn() -> usize { 16 }

st_line := fn(in out sb : rt::StrBuf, ok : bool, what : str) {
  if ok { put(sb, "ok   ") } else { put(sb, "FAIL ") }
  put(sb, what)
  put(sb, "\n")
}

pub self_test := fn(in out ca : rt::Arena) -> usize {
  mut a := rt::Arena(base = ca.base, off = 0, cap = 0)
  rt::arena_init(a, 67108864)
  ## Room for a failing golden's whole report, printed beside its verdict.
  mut sb := rt::strbuf(a, 4194304)
  mut fails : usize = 0
  ## Storage: a WBuf grows past any initial capacity and keeps every word.
  w := wb_new(a, 2)
  mut i : usize = 0
  while i < 5000 { k := wb_push(w, a, i * 3); i = i + 1 }
  mut good := wb_len(w) == 5000
  i = 0
  while i < 5000 and good { if wb_get(w, i) != i * 3 { good = false }; i = i + 1 }
  st_line(sb, good, "storage: a WBuf grown from 2 to 5000 words keeps every word")
  if not good { fails = fails + 1 }
  ## The well-formed program verifies and prints its golden text.
  p := prog_new(a)
  f1 := st_add2(p, a)
  f2 := st_tour(p, a)
  bad := verify_prog(p, a, sb)
  st_line(sb, bad == 0, "verify: the well-formed program (add2, tour) passes every rule")
  if bad != 0 { fails = fails + 1 }
  mut pb := rt::strbuf(a, 16384)
  print_fn(pb, p, f1)
  print_fn(pb, p, f2)
  printed := str_at(pb.data, pb.len)
  golden := st_golden()
  pok := printed == golden
  st_line(sb, pok, "print: the printed program equals the golden text")
  if not pok { fails = fails + 1; put(sb, printed) }
  ## Every rule refuses its plant, with exactly that rule.
  mut w2 : usize = 0
  while w2 < st_plants() {
    got : VRule = st_plant(p, a, w2)
    want : VRule = st_want(w2)
    pgood := vrule_code(got) == vrule_code(want)
    if pgood { put(sb, "ok   planted #") } else { put(sb, "FAIL planted #") }
    put_u(sb, w2)
    put(sb, " (a ")
    put_rule(sb, want)
    put(sb, " violation): the verifier answered ")
    put_rule(sb, got)
    put(sb, "\n")
    if not pgood { fails = fails + 1 }
    w2 = w2 + 1
  }
  ## The golden builds: real programs through the `ir` verb's whole pipeline (`ir::golden`).
  mut ngold : usize = 0
  gfails := golden_run(sb, a, ngold)
  fails = fails + gfails
  ## The bits of floating-point literals, against exact values (`ir::fdec`).
  mut nlit : usize = 0
  lfails := fd_self_test(sb, a, nlit)
  fails = fails + lfails
  put(sb, "ir self-test: ")
  put_u(sb, st_plants() + 3 + ngold + nlit - fails)
  put(sb, " passed, ")
  put_u(sb, fails)
  put(sb, " failed\n")
  outlen : usize = sb.len
  wr := rt::sb_flush(sb, 1)
  if wr != isize(outlen) { fails = fails + 1 }
  fails
}

## ───────────────────────────── the sema side table (docs/ir.md §3.8, owner decision D6) ─────────────────────────────
##
## Sema is the single source of types (D6). While it checks a program it records, for every expression
## node it types, the VALUE type the expression has — class, width and signedness — keyed by the node's
## address. The IR builder will copy it onto the IR value (§3.8 step 2) instead of re-deriving it from
## the expression's shape; in slice 0a only the census reads it.
##
## Recording is ON for every check: the checker's verdict reads it (the mixed-signedness refusal,
## docs/ir.md §3.8 item 9), so a verdict never depends on whether a consumer asked for records.
## `sty_enable` stays the consumers' explicit request and is idempotent. The table lives in its own
## anonymous mappings, never in a compile arena, because the compiler's own output must not move with
## the table (the #529 bitcast table's rule). It GROWS: the key/value
## arrays rehash into a mapping twice the size at half load, and the records come from chunks that are
## never moved, so a record's address stays valid for the whole run.

## The class of a recorded value type. `VcAbsent` is "sema never typed this node"; `VcUnknown` is
## "sema typed it and could not name a kernel type" — a sema gap to close, never a default (§3.8.4);
## `VcLit` is an integer literal (or a literal-only expression) whose type comes from its context and
## no context has given it one.
pub VCls := enum { VcAbsent, VcUnknown, VcLit, VcInt, VcBool, VcPtr, VcFloat, VcAgg }
pub VTy := struct { cls : VCls, bytes : u64, sg : Sgn }
vcls_code := fn(c : VCls) -> u64 {
  match c { VcAbsent => { 0 }; VcUnknown => { 1 }; VcLit => { 2 }; VcInt => { 3 }; VcBool => { 4 }; VcPtr => { 5 }; VcFloat => { 6 }; VcAgg => { 7 } }
}
pub vcls_is_int := fn(c : VCls) -> bool {
  match c { VcInt => { true }; VcAbsent | VcUnknown | VcLit | VcBool | VcPtr | VcFloat | VcAgg => { false } }
}
pub vcls_is_lit := fn(c : VCls) -> bool {
  match c { VcLit => { true }; VcAbsent | VcUnknown | VcInt | VcBool | VcPtr | VcFloat | VcAgg => { false } }
}
pub vty_unknown := fn() -> VTy { VTy(cls = VCls.VcUnknown, bytes = 0, sg = Sgn.SgNone) }
pub vty_lit := fn() -> VTy { VTy(cls = VCls.VcLit, bytes = 0, sg = Sgn.SgNone) }
pub vty_bool := fn() -> VTy { VTy(cls = VCls.VcBool, bytes = 1, sg = Sgn.SgNone) }
pub vty_int := fn(bytes : u64, sg : Sgn) -> VTy { VTy(cls = VCls.VcInt, bytes = bytes, sg = sg) }
## Do two recorded types have one class, width and sign?
pub vty_same := fn(x : VTy, y : VTy) -> bool { vcls_code(x.cls) == vcls_code(y.cls) and x.bytes == y.bytes and sgn_eq(x.sg, y.sg) }
## The recorded type's class, read through a copy (#792).
pub vty_cls := fn(t : VTy) -> VCls { t.cls }

## The four record spaces of the one table (#1108). A node's VTy and its spelling are keyed by the
## node's address, a binding's VTy and its spelling by its declaration's name offset — and that offset is
## a `src`-relative handle, which for a desugar-synthesized name (`ast::span_is_synthetic`) wraps
## modularly and may carry ANY bit pattern. So the space is a key word of its own, compared and hashed
## like the instance and iteration words, never a bit OR-ed into a key that can already hold it: the old
## `ns | 1<<63` binding key and its `| 1<<62` spelling key were the same word for such an offset, and a
## binding's spelling overwrote its VTy.
StySpace := enum { SsNode, SsNodeSpell, SsBind, SsBindSpell }
## The space's key word, as stored in `STY_SPACES`.
sty_space_word := fn(sp : StySpace) -> usize {
  match sp { SsNode => { 0 }; SsNodeSpell => { 1 }; SsBind => { 2 }; SsBindSpell => { 3 } }
}

mut STY_ON : bool = true
mut STY_SPACES : usize = 0  ## address of the record-space key word array (`sty_space_word`)
mut STY_KEYS : usize = 0    ## address of the key array (node addresses, binding name offsets)
mut STY_INSTS : usize = 0   ## address of the second key word array (the instance id + 1; 0 = not an instance)
mut STY_ITERS : usize = 0   ## address of the third key word array (the iteration id + 1; 0 = not in an iteration)
mut STY_USED : usize = 0    ## address of the occupancy array (1 = the slot holds a key)
mut STY_VALS : usize = 0    ## address of the value array (record addresses)
mut STY_CAP : usize = 0     ## slots, a power of two
mut STY_N : usize = 0       ## occupied slots
mut STY_RB : usize = 0      ## the current record chunk
mut STY_ROFF : usize = 0
mut STY_RCAP : usize = 0

## Turn recording on. Idempotent.
pub sty_enable := fn() { STY_ON = true }
## Forget every record. A binding's record is keyed by its name's offset in the source buffer, and the check
## before an emission reads the program into a buffer of its own: a later walk over another buffer would meet
## the types of other names at its offsets. The next record maps a fresh table.
pub sty_forget := fn() {
  STY_CAP = 0
  STY_N = 0
}
pub sty_on := fn() -> bool { not STY_PAUSED and (STY_ON or sign_open()) }
## #2193 — a walk that types an expression only for a verdict, outside the scope the expression stands in
## (sema's `break`-value consistency pass), writes no record: the record is the scoped walk's to make.
## `sty_pause` answers the state to hand back to `sty_resume`, so pauses nest.
mut STY_PAUSED : bool = false
pub sty_pause := fn() -> bool { was := STY_PAUSED; STY_PAUSED = true; was }
pub sty_resume := fn(was : bool) { STY_PAUSED = was }
pub sty_len := fn() -> usize { STY_N }

## A fresh zeroed anonymous mapping of `bytes` bytes (`mmap` answers zero-filled pages).
sty_map := fn(bytes : usize) -> usize {
  fdm1 := 0 - 1
  r := rt::sys_mmap(9, 0, bytes, 3, 34, fdm1, 0)
  if r < 0 { panic("selfhost: ir — sema type table mapping failed (mmap)") }
  ## unchecked-ok: `mmap` answered a non-negative address; it is the mapping's base.
  unchecked bitcast(usize, r)
}
## The address of word `i` of the mapping at `base`.
sty_word := fn(base : usize, i : usize) -> ptr(mut usize) {
  ## unchecked-ok: `base` is an 8-byte-aligned mapping of at least `i + 1` words (every caller bounds `i`).
  unchecked bitcast(ptr(mut usize), base + i * 8)
}
## The slot a key hashes to: multiplicative hashing of the node address (nodes are 8-byte aligned).
## The second key word (the instance id + 1, or 0) is mixed in with a different odd constant so that
## the same node under two instances lands in different slots (docs/ir-slice-1.md §8.2). The third key
## word (the iteration id + 1, or 0) is mixed in the same way with a third constant (§8.4, step e4), and
## the record-space word (#1108) with a fourth.
sty_home := fn(sw : usize, k : usize, iw : usize, tw : usize, cap : usize) -> usize {
  ## unchecked-ok: a hash is modular by intent; the products' overflow is the mixing, not an error.
  mut h : usize = unchecked { shr(k, 3) * 2654435761 }
  ## unchecked-ok: modular hash mixing of the record-space word, as below.
  h = unchecked { h + sw * 668265263 }
  ## A hash is modular by intent; adding the second key word's product is the mixing, and a wrap
  ## still leaves a valid slot index for the `% cap` below.
  ## unchecked-ok: modular hash mixing, as above — the overflow is the point, not an error.
  h = unchecked { h + iw * 2246822519 }
  ## unchecked-ok: modular hash mixing of the third key word, as above.
  h = unchecked { h + tw * 3266489917 }
  shr(h, 8) % cap
}
## Is slot `i` of the occupancy array at `used` taken? Occupancy is its own array, so no key value is
## reserved to mean "free".
sty_taken := fn(used : usize, i : usize) -> bool { deref(sty_word(used, i)) == 1 }
## Insert or overwrite `(sw, k, iw, tw) -> v` in the arrays at (spaces, keys, insts, iters, vals, used)
## of `cap` slots, WITHOUT growing. Answers whether a new slot was taken.
sty_place := fn(spaces : usize, keys : usize, insts : usize, iters : usize, vals : usize, used : usize, cap : usize, sw : usize, k : usize, iw : usize, tw : usize, v : usize) -> bool {
  mut i := sty_home(sw, k, iw, tw, cap)
  mut probes : usize = 0
  while probes < cap {
    if not sty_taken(used, i) {
      deref(sty_word(spaces, i)) = sw
      deref(sty_word(keys, i)) = k
      deref(sty_word(insts, i)) = iw
      deref(sty_word(iters, i)) = tw
      deref(sty_word(vals, i)) = v
      deref(sty_word(used, i)) = 1
      return true
    }
    if deref(sty_word(spaces, i)) == sw and deref(sty_word(keys, i)) == k and deref(sty_word(insts, i)) == iw and deref(sty_word(iters, i)) == tw { deref(sty_word(vals, i)) = v; return false }
    i = (i + 1) % cap
    probes = probes + 1
  }
  panic("selfhost: ir — sema type table full (rehash missed)")
  false
}
## Double the table (or create it) and reinsert every entry.
sty_grow := fn() {
  mut nc : usize = STY_CAP * 2
  if nc == 0 { nc = 65536 }
  ns := sty_map(nc * 8)
  nk := sty_map(nc * 8)
  ni := sty_map(nc * 8)
  nt := sty_map(nc * 8)
  nv := sty_map(nc * 8)
  nu := sty_map(nc * 8)
  mut i : usize = 0
  while i < STY_CAP {
    if sty_taken(STY_USED, i) { fresh := sty_place(ns, nk, ni, nt, nv, nu, nc, deref(sty_word(STY_SPACES, i)), deref(sty_word(STY_KEYS, i)), deref(sty_word(STY_INSTS, i)), deref(sty_word(STY_ITERS, i)), deref(sty_word(STY_VALS, i))) }
    i = i + 1
  }
  STY_SPACES = ns
  STY_KEYS = nk
  STY_INSTS = ni
  STY_ITERS = nt
  STY_VALS = nv
  STY_USED = nu
  STY_CAP = nc
}
## A new record slot from the current chunk (a fresh chunk when it is spent), large enough for either
## record kind the table holds: a `VTy` or a `TySpell`.
sty_record := fn() -> usize {
  mut rs : usize = size(VTy)
  sp : usize = size(TySpell)
  if sp > rs { rs = sp }
  if STY_ROFF + rs > STY_RCAP {
    STY_RCAP = 1048576
    STY_RB = sty_map(STY_RCAP)
    STY_ROFF = 0
  }
  p := STY_RB + STY_ROFF
  STY_ROFF = STY_ROFF + rs
  p
}
## Record (or re-record) the value type of the node at `e` (the generic pass / non-generic bodies:
## the `None` instance case, docs/ir-slice-1.md §8.2).
pub sty_put := fn(e : ptr(Expr), t : VTy) {
  ## unchecked-ok: the node's address is the table key; nothing reads it back as a pointer.
  k := unchecked bitcast(usize, e)
  sty_put_key(StySpace.SsNode, k, 0, 0, t)
}
## Record (or re-record) the value type of the node at `e` in the context (`inst`, `iter`): `Some(id)`
## for a monomorphization instance's body (`None` for the generic pass or a non-generic body), and the
## comptime-for iteration path inside it (`None` outside any unrolled iteration). Each key word is the
## id plus one, so the one "absent" word is 0 (docs/ir-slice-1.md §8.2, §8.4).
pub sty_put_at := fn(e : ptr(Expr), inst : Option(InstId), iter : Option(IterId), t : VTy) {
  ## unchecked-ok: the node's address is the table key; nothing reads it back as a pointer.
  k := unchecked bitcast(usize, e)
  sty_put_key(StySpace.SsNode, k, sty_inst_word(inst), sty_iter_word(iter), t)
}
## The second key word for an instance: `usize(id) + 1`, or 0 for `None`.
sty_inst_word := fn(opt : Option(InstId)) -> usize {
  match opt { Some(id) => { usize(id) + 1 }; None => { 0 } }
}
## The third key word for an iteration path: `usize(id) + 1`, or 0 for `None`.
sty_iter_word := fn(opt : Option(IterId)) -> usize {
  match opt { Some(id) => { usize(id) + 1 }; None => { 0 } }
}
## docs/ir-slice-1.md §2 — the value type of a BINDING, keyed by its declaration's name offset: an
## unannotated local's type is known only where it is declared, and each use of it reads it here. The
## binding spaces (`SsBind`, `SsBindSpell`) keep binding keys and node keys apart in the one growing
## table, whatever bits the offset carries (#1108).
pub sty_bind_put := fn(ns : usize, t : VTy) { sty_put_key(StySpace.SsBind, ns, 0, 0, t) }
pub sty_bind_get := fn(ns : usize) -> VTy { sty_get_key(StySpace.SsBind, ns, 0, 0) }
## The binding record in the context (`inst`, `iter`) (a generic body's local, checked per instance;
## a `comptime for` variable, bound per iteration).
pub sty_bind_put_at := fn(ns : usize, inst : Option(InstId), iter : Option(IterId), t : VTy) { sty_put_key(StySpace.SsBind, ns, sty_inst_word(inst), sty_iter_word(iter), t) }
pub sty_bind_get_at := fn(ns : usize, inst : Option(InstId), iter : Option(IterId)) -> VTy { sty_get_key(StySpace.SsBind, ns, sty_inst_word(inst), sty_iter_word(iter)) }
sty_put_key := fn(sp : StySpace, k : usize, iw : usize, tw : usize, t : VTy) {
  if STY_PAUSED { return }
  if STY_N * 2 >= STY_CAP { sty_grow() }
  ## An existing record is overwritten in place, so a context that refines a literal reaches every
  ## reader of the node.
  ex := sty_find(sp, k, iw, tw)
  match ex {
    Some(rw) => {
      ## unchecked-ok: every value word is a record address `sty_record` handed out.
      rp : ptr(mut VTy) = unchecked bitcast(ptr(mut VTy), usize(rw))
      deref(rp) = t
    }
    None => {
      ra := sty_record()
      ## unchecked-ok: `sty_record` answered a fresh slot of a live mapping, at least `size(VTy)` bytes.
      rp2 : ptr(mut VTy) = unchecked bitcast(ptr(mut VTy), ra)
      deref(rp2) = t
      if sty_place(STY_SPACES, STY_KEYS, STY_INSTS, STY_ITERS, STY_VALS, STY_USED, STY_CAP, sty_space_word(sp), k, iw, tw, ra) { STY_N = STY_N + 1 }
    }
  }
}
## The record address stored for key `(sp, k, iw, tw)`, if any.
sty_find := fn(sp : StySpace, k : usize, iw : usize, tw : usize) -> Option(u64) {
  if STY_CAP == 0 { return Option(u64).None }
  sw := sty_space_word(sp)
  mut i := sty_home(sw, k, iw, tw, STY_CAP)
  mut probes : usize = 0
  while probes < STY_CAP {
    if not sty_taken(STY_USED, i) { return Option(u64).None }
    if deref(sty_word(STY_SPACES, i)) == sw and deref(sty_word(STY_KEYS, i)) == k and deref(sty_word(STY_INSTS, i)) == iw and deref(sty_word(STY_ITERS, i)) == tw { return Option(u64).Some(u64(deref(sty_word(STY_VALS, i)))) }
    i = (i + 1) % STY_CAP
    probes = probes + 1
  }
  Option(u64).None
}
## The value type recorded for the node at `e` (`VcAbsent` when sema never typed it) — the generic
## pass / non-generic bodies (`None` instance).
pub sty_get := fn(e : ptr(Expr)) -> VTy {
  ## unchecked-ok: the node's address is the table key.
  k := unchecked bitcast(usize, e)
  sty_get_key(StySpace.SsNode, k, 0, 0)
}
## The value type recorded for the node at `e` in the context (`inst`, `iter`). No context falls back
## to another: a node with no record in exactly this context is `VcAbsent` (§3.8.4, never a default).
pub sty_get_at := fn(e : ptr(Expr), inst : Option(InstId), iter : Option(IterId)) -> VTy {
  ## unchecked-ok: the node's address is the table key.
  k := unchecked bitcast(usize, e)
  sty_get_key(StySpace.SsNode, k, sty_inst_word(inst), sty_iter_word(iter))
}
sty_get_key := fn(sp : StySpace, k : usize, iw : usize, tw : usize) -> VTy {
  ex := sty_find(sp, k, iw, tw)
  match ex {
    Some(rw) => {
      ## unchecked-ok: every value word is a record address `sty_record` handed out.
      rp : ptr(mut VTy) = unchecked bitcast(ptr(mut VTy), usize(rw))
      t : VTy = deref(rp)
      return t
    }
    None => {}
  }
  VTy(cls = VCls.VcAbsent, bytes = 0, sg = Sgn.SgNone)
}
## docs/ir.md §3.8 item 8 — the SPELLING of the type sema resolved for a node or a binding: the source
## span `[s, s+n)` of the declaration text that names it (a parameter's or a field's annotation, a
## callee's `-> R`, a pointer's pointee inside `ptr(…)`), `n == 0` when sema resolved none. It is the
## recorder's own companion: a value type (`VTy`) is enough to emit a scalar, but reaching the scalar a
## field, a `deref` or an element holds needs the aggregate or pointer it is read from, and only its
## spelling names that. The builder reads it in one place: the pointee of a `deref` whose operand's
## declaration spells none (`ir::build::ib_deref_recorded`, IR-38). Same table, own record space
## (`StySpace`, #1108), so a spelling key meets neither a node key nor a binding key whatever bits its
## word carries. `SfBytesView` marks the
## one type a builtin produces that no declaration spells: a byte view — `str`, which is `[u8]` (Types
## §7) — answered by `str_at`/`bytes` or a string literal; `s`/`n` are then 0.
## `SfArrayOf` marks an array whose ELEMENT is spelled `[s, s+n)`: an unannotated `[e0, e1, …]` has no text
## naming its own type.
##
## A spelling is read in a scope. With `ed == 0` it is the scope of the declaration being checked (its
## own type parameters are the instance's, never resolved here). With `ed != 0` the text belongs to the
## generic declaration `decls[ed - 1]` — a generic callee's `-> R`, a generic struct's field, an enum's
## payload — and a name of one of ITS type parameters is bound by the instance at hand: the `( … )`
## group at `he`, after the head (a struct instance `Map(K, V)`, or a call's explicit argument
## list, in parameter order), or, for a call whose type arguments are omitted, the arguments of the
## call node `call` matched against the parameter types. `he` is where that head ends. That is substitution of a declaration's own
## parameter, never a type read off an expression's shape.
## What a spelling names before its wrappers: the type its text spells (`SfText`), the byte view `str`
## no declaration spells (`SfBytesView`), or the native signed integer an unannotated literal defaults
## to (`SfI64`, Types §9.1; `SfCharLit` where that literal is a `char`), or the byte a byte view holds (`SfU8`), or the type of the tuple literal at the
## node `call`, whose components differ and are each spelled on their own (`SfTupleLit`, Types §6.1) — these
## have no text.
pub SpellForm := enum { SfText, SfBytesView, SfI64, SfCharLit, SfU8, SfTupleLit }
## `layers` wraps that type, outermost first in base 4 from the low digit: 1 a pointer to it (`ptr(x)`
## of a value of that type), 2 an array of it (`[e0, e1, …]`), 3 a view of it (`a[lo..hi]` of such an
## array). None has text of its own.
pub TySpell := struct { s : usize, n : usize, form : SpellForm, layers : u64, ed : usize, he : usize, call : Option(ptr(Expr)) }
## Is `sp` exactly the byte view (no wrapper)?
pub spell_bytes_view := fn(sp : TySpell) -> bool { f : SpellForm = sp.form; match f { SfBytesView => { sp.layers == 0 }; SfText | SfI64 | SfCharLit | SfU8 | SfTupleLit => { false } } }
## Is `sp`'s outermost wrapper an array, or a pointer?
pub spell_array := fn(sp : TySpell) -> bool { sp.layers % 4 == 2 }
pub spell_ptr_layer := fn(sp : TySpell) -> bool { sp.layers % 4 == 1 }
pub spell_view_layer := fn(sp : TySpell) -> bool { sp.layers % 4 == 3 }
## Is `sp` a type written in the source, with no wrapper around it?
pub spell_is_text := fn(sp : TySpell) -> bool { f : SpellForm = sp.form; match f { SfText => { sp.n != 0 and sp.layers == 0 }; SfBytesView | SfI64 | SfCharLit | SfU8 | SfTupleLit => { false } } }
## Is `sp` the native signed integer of an unannotated literal (no wrapper)? A `char` literal is held as one.
pub spell_i64 := fn(sp : TySpell) -> bool { f : SpellForm = sp.form; match f { SfI64 | SfCharLit => { sp.layers == 0 }; SfText | SfBytesView | SfU8 | SfTupleLit => { false } } }
pub spell_char_lit := fn(sp : TySpell) -> bool { f : SpellForm = sp.form; match f { SfCharLit => { sp.layers == 0 }; SfText | SfBytesView | SfI64 | SfU8 | SfTupleLit => { false } } }
pub spell_u8 := fn(sp : TySpell) -> bool { f : SpellForm = sp.form; match f { SfU8 => { sp.layers == 0 }; SfText | SfBytesView | SfI64 | SfCharLit | SfTupleLit => { false } } }
pub spell_tuple_lit := fn(sp : TySpell) -> bool { f : SpellForm = sp.form; match f { SfTupleLit => { sp.layers == 0 }; SfText | SfBytesView | SfI64 | SfCharLit | SfU8 => { false } } }
pub sty_spell_put := fn(e : ptr(Expr), t : TySpell) {
  ## unchecked-ok: the node's address is the table key; nothing reads it back as a pointer.
  k := unchecked bitcast(usize, e)
  sty_spell_put_key(StySpace.SsNodeSpell, k, 0, 0, t)
}
pub sty_spell_get := fn(e : ptr(Expr)) -> TySpell {
  ## unchecked-ok: the node's address is the table key.
  k := unchecked bitcast(usize, e)
  sty_spell_get_key(StySpace.SsNodeSpell, k, 0, 0)
}
## The spelling record in the context (`inst`, `iter`) (a generic body's node, checked per instance;
## a `comptime for` body's node, checked per iteration).
pub sty_spell_put_at := fn(e : ptr(Expr), inst : Option(InstId), iter : Option(IterId), t : TySpell) {
  ## unchecked-ok: the node's address is the table key; nothing reads it back as a pointer.
  k := unchecked bitcast(usize, e)
  sty_spell_put_key(StySpace.SsNodeSpell, k, sty_inst_word(inst), sty_iter_word(iter), t)
}
pub sty_spell_get_at := fn(e : ptr(Expr), inst : Option(InstId), iter : Option(IterId)) -> TySpell {
  ## unchecked-ok: the node's address is the table key.
  k := unchecked bitcast(usize, e)
  sty_spell_get_key(StySpace.SsNodeSpell, k, sty_inst_word(inst), sty_iter_word(iter))
}
pub sty_bind_spell_put := fn(ns : usize, t : TySpell) { sty_spell_put_key(StySpace.SsBindSpell, ns, 0, 0, t) }
pub sty_bind_spell_get := fn(ns : usize) -> TySpell { sty_spell_get_key(StySpace.SsBindSpell, ns, 0, 0) }
pub sty_bind_spell_put_at := fn(ns : usize, inst : Option(InstId), iter : Option(IterId), t : TySpell) { sty_spell_put_key(StySpace.SsBindSpell, ns, sty_inst_word(inst), sty_iter_word(iter), t) }
pub sty_bind_spell_get_at := fn(ns : usize, inst : Option(InstId), iter : Option(IterId)) -> TySpell { sty_spell_get_key(StySpace.SsBindSpell, ns, sty_inst_word(inst), sty_iter_word(iter)) }
sty_spell_put_key := fn(sp : StySpace, k : usize, iw : usize, tw : usize, t : TySpell) {
  if STY_PAUSED { return }
  if STY_N * 2 >= STY_CAP { sty_grow() }
  ex := sty_find(sp, k, iw, tw)
  match ex {
    Some(rw) => {
      ## unchecked-ok: every value word under a spelling key is a record address `sty_record` handed out.
      rp : ptr(mut TySpell) = unchecked bitcast(ptr(mut TySpell), usize(rw))
      deref(rp) = t
    }
    None => {
      ra := sty_record()
      ## unchecked-ok: `sty_record` answered a fresh slot of a live mapping, at least `size(TySpell)` bytes.
      rp2 : ptr(mut TySpell) = unchecked bitcast(ptr(mut TySpell), ra)
      deref(rp2) = t
      if sty_place(STY_SPACES, STY_KEYS, STY_INSTS, STY_ITERS, STY_VALS, STY_USED, STY_CAP, sty_space_word(sp), k, iw, tw, ra) { STY_N = STY_N + 1 }
    }
  }
}
sty_spell_get_key := fn(sp : StySpace, k : usize, iw : usize, tw : usize) -> TySpell {
  ex := sty_find(sp, k, iw, tw)
  match ex {
    Some(rw) => {
      ## unchecked-ok: every value word under a spelling key is a record address `sty_record` handed out.
      rp : ptr(mut TySpell) = unchecked bitcast(ptr(mut TySpell), usize(rw))
      t : TySpell = deref(rp)
      return t
    }
    None => {}
  }
  TySpell(s = 0, n = 0, form = SpellForm.SfText, layers = 0, ed = 0, he = 0, call = Option(ptr(Expr)).None)
}

## ───────────────────────────── the record context (docs/ir-slice-1.md §8.3–§8.4, steps e2–e4) ─────────────────────────────
##
## A record is written (sema) and asked for (a consumer) in a CONTEXT: the monomorphization instance
## whose body is being checked or emitted, and the comptime-for iteration path inside it. Both sides
## walk the one tree (nothing is cloned), so both keep the context the same way, on this stack:
## - an instance's body pushes `rec_enter_inst(id)` (sema's per-instance walk; x86's instance loop);
## - each unrolled iteration of a `comptime for` over a type's members or over a pack pushes
##   `rec_enter_iter(loop, site, k)`, which keeps the instance and extends the path (a range
##   `comptime for` binds a plain integer, the same type in every iteration, and pushes nothing);
## - a body expanded at a call site whose records do not depend on the caller (an `@inline` callee)
##   pushes `rec_enter_plain()`;
## and each push is popped by `rec_leave()` on the way out. A stack, not a saved-and-restored
## `Option` global: assigning a saved enum value to a mutable global is refused by the lowering (#934).
##
## The iteration identity is interned by content (`iter_intern`): (the parent path, the loop
## statement's address, the call site for a pack — its first pack argument's node, `None` for a member
## loop —, the iteration ordinal). Both sides enumerate the same members in the same order, so the same content names the
## same iteration. Storage is anonymous mappings (`sty_map`), as for the record table: the compiler's
## output must not move with them.
mut REC_INSTS : usize = 0   ## mapping: each frame's instance word (`InstId` + 1, 0 = none)
mut REC_ITERS : usize = 0   ## mapping: each frame's iteration word (`IterId` + 1, 0 = none)
mut REC_SP : usize = 0      ## frames on the stack
mut REC_CAP : usize = 0     ## frames the mappings hold
## Room for one more frame.
rec_reserve := fn() {
  if REC_SP < REC_CAP { return }
  mut nc : usize = REC_CAP * 2
  if nc == 0 { nc = 256 }
  ni := sty_map(nc * 8)
  nt := sty_map(nc * 8)
  mut i : usize = 0
  while i < REC_SP {
    deref(sty_word(ni, i)) = deref(sty_word(REC_INSTS, i))
    deref(sty_word(nt, i)) = deref(sty_word(REC_ITERS, i))
    i = i + 1
  }
  REC_INSTS = ni
  REC_ITERS = nt
  REC_CAP = nc
}
rec_push_words := fn(iw : usize, tw : usize) {
  rec_reserve()
  deref(sty_word(REC_INSTS, REC_SP)) = iw
  deref(sty_word(REC_ITERS, REC_SP)) = tw
  REC_SP = REC_SP + 1
}
## The current frame's words; outside every frame both are 0 (no instance, no iteration). The depth is
## copied into a local before `- 1`: the checker folds a `mut` global's initializer (0) as its value and
## refuses `REC_SP - 1` as a comptime overflow (#935).
rec_inst_word := fn() -> usize {
  sp : usize = REC_SP
  if sp == 0 { return 0 }
  deref(sty_word(REC_INSTS, sp - 1))
}
rec_iter_word := fn() -> usize {
  sp : usize = REC_SP
  if sp == 0 { return 0 }
  deref(sty_word(REC_ITERS, sp - 1))
}
## Enter instance `id`'s body (no iteration yet).
pub rec_enter_inst := fn(id : InstId) { rec_push_words(usize(id) + 1, 0) }
## Enter a body whose records carry no context (an `@inline` callee expanded at a call site).
pub rec_enter_plain := fn() { rec_push_words(0, 0) }
## Enter an explicit context (sema re-entering a call site's context to expand a pack there).
pub rec_enter_at := fn(inst : Option(InstId), iter : Option(IterId)) { rec_push_words(sty_inst_word(inst), sty_iter_word(iter)) }
## Enter iteration `k` of the loop statement `lp` (a pack's loop also names its call `site`, by the
## call's first pack argument): the instance is kept, the path extended.
pub rec_enter_iter := fn(lp : ptr(mut Stmt), site : Option(ptr(mut Arg)), k : usize) {
  it := iter_intern(rec_iter(), lp, site, k)
  rec_push_words(rec_inst_word(), usize(it) + 1)
}
## Leave the innermost frame. An unbalanced leave is a compiler bug, and it is loud.
pub rec_leave := fn() {
  sp : usize = REC_SP
  if sp == 0 { panic("selfhost: ir — record context: leave without a matching enter") }
  ## through a local, as above (#935)
  REC_SP = sp - 1
}
pub rec_depth := fn() -> usize { REC_SP }
## The current instance and iteration path.
pub rec_inst := fn() -> Option(InstId) {
  w := rec_inst_word()
  if w == 0 { return Option(InstId).None }
  Option(InstId).Some(InstId(w - 1))
}
pub rec_iter := fn() -> Option(IterId) {
  w := rec_iter_word()
  if w == 0 { return Option(IterId).None }
  Option(IterId).Some(IterId(w - 1))
}
## The records in the CURRENT context: what sema writes while it checks a body (its context is on the
## stack), and what a consumer reads while it emits one.
pub sty_put_cur := fn(e : ptr(Expr), t : VTy) {
  ## unchecked-ok: the node's address is the table key; nothing reads it back as a pointer.
  k := unchecked bitcast(usize, e)
  sty_put_key(StySpace.SsNode, k, rec_inst_word(), rec_iter_word(), t)
}
pub sty_get_cur := fn(e : ptr(Expr)) -> VTy {
  ## unchecked-ok: the node's address is the table key.
  k := unchecked bitcast(usize, e)
  sty_get_key(StySpace.SsNode, k, rec_inst_word(), rec_iter_word())
}
## docs/ir-slice-1.md §8.3 (e3), docs/ir.md §3.8 — THE answer to "which signedness does this integer
## value carry", read from sema's record in the CURRENT context (instance + iteration). x86's legacy
## signedness queries ask it instead of recognising the operand's shape (#764/#766/#608), so one
## decision answers every backend. An integer record carries its own signedness; a literal-only value no
## context typed is the native SIGNED integer (Types §9.1, Declarations §3.4 — the spec's rule, not a
## default picked here); a bool/pointer/aggregate is not an integer. A float is not one either, and the
## emitter that asks is about to emit an integer instruction for it: it stops, located (`float_as_int_stop`).
## A node with no record, or one
## sema could not type, has NO answer: that is a sema gap to close at its root (D6), never a default, so
## asking for it stops the compilation and names the node.
pub ValSg := enum { VsSigned, VsUnsigned, VsNotInt }
val_sg_of := fn(e : ptr(Expr), t : VTy, src : ptr(u8)) -> ValSg {
  c : VCls = t.cls
  match c {
    VcInt => {
      s : Sgn = t.sg
      match s { SgS => { return ValSg.VsSigned }; SgU => { return ValSg.VsUnsigned }; SgNone => {} }
    }
    VcLit => { return ValSg.VsSigned }
    VcBool | VcPtr | VcAgg => { return ValSg.VsNotInt }
    VcFloat => { float_as_int_stop(e, src) }
    VcAbsent | VcUnknown => { val_sg_gap(e, t, src) }
  }
  ValSg.VsNotInt
}
## The stop for a value no record answers, located at the node (the verifier's located-error form), so
## the gap is found at its root (docs/ir.md §3.8: "each is a sema gap to close, never a default").
val_sg_gap := fn(e : ptr(Expr), t : VTy, src : ptr(u8)) {
  mut eb := sign_buf()
  put(eb, "alatyr: internal: e3 — sema recorded no integer type (record ")
  put_rec(eb, t)
  put(eb, ") for a value whose signedness x86 must decide")
  ## the spelling sema kept for the node, so the gap's root (resolution or recording) is visible
  dsp : TySpell = sty_spell_get_cur(e)
  put(eb, " [spell n=")
  put_u(eb, dsp.n)
  put(eb, " layers=")
  put_u(eb, usize(dsp.layers))
  if dsp.n != 0 { put(eb, " text="); put(eb, str_at((src + dsp.s), dsp.n)) }
  put(eb, "]")
  sp : Option(u64) = expr_span(e)
  match sp { Some(s) => { put(eb, " at "); put_src_loc(eb, src, usize(s)) }; None => {} }
  put(eb, "\n")
  ew := rt::sb_flush(eb, 2)
  if ew < 0 { panic("selfhost: ir — the e3 located error could not be written to stderr") }
  panic("selfhost: e3 — a signedness decision met a value with no sema record (a sema gap; docs/ir-slice-1.md §8.3)")
}
## The x86-legacy emitter recognises a float operand by its shape (`lower::is_float_expr`): a local, a
## literal, a call, a field or an element of a local. Any other shape it would take for an integer and
## compute on the bits. Each place that is about to asks here first: sema's record knows a float in every
## shape, and one that got this far is refused at its source line, never computed.
pub float_as_int_refuse := fn(e : ptr(Expr), src : ptr(u8)) {
  t : VTy = sty_get_cur(e)
  c : VCls = t.cls
  match c {
    VcFloat => { float_as_int_stop(e, src) }
    VcAbsent | VcUnknown | VcLit | VcInt | VcBool | VcPtr | VcAgg => {}
  }
}
##
## The legacy copy of a function that has an IR-built one (`isel::SX_NV`) may have no caller at all. While
## it is emitted the refusal is held in `FLOAT_COPY`, two words: where the first one is (the function's
## name when the expression has no place), and whether there was one (1). `isel::x86_legacy_copies_end`
## makes it when something still names the copy.
mut FLOAT_COPY : Option(ptr(mut WBuf)) = Option(ptr(mut WBuf)).None
## Hold the refusals of the legacy copy whose name is at `at` in the two words of `w`, until `float_copy_end`.
pub float_copy_begin := fn(w : ptr(mut WBuf), at : usize) {
  a := wb_set(w, 0, at)
  b := wb_set(w, 1, 0)
  FLOAT_COPY = Option(ptr(mut WBuf)).Some(w)
}
pub float_copy_end := fn() { FLOAT_COPY = Option(ptr(mut WBuf)).None }
float_as_int_stop := fn(e : ptr(Expr), src : ptr(u8)) {
  sp : Option(u64) = expr_span(e)
  fc : Option(ptr(mut WBuf)) = FLOAT_COPY
  match fc {
    Some(w) => {
      if wb_get(w, 1) == 0 {
        match sp { Some(s) => { a := wb_set(w, 0, usize(s)) }; None => {} }
        b := wb_set(w, 1, 1)
      }
      return
    }
    None => {}
  }
  match sp { Some(s) => { float_refuse_at(Option(usize).Some(usize(s)), src) }; None => { float_refuse_at(Option(usize).None, src) } }
}
## The refusal itself, at source offset `at`.
pub float_refuse_at := fn(at : Option(usize), src : ptr(u8)) {
  mut eb := sign_buf()
  put(eb, "alatyr: the x86-legacy emitter does not read this expression as a floating-point value")
  match at { Some(s) => { put(eb, " at "); put_src_loc(eb, src, s) }; None => {} }
  put(eb, "\n")
  ew := rt::sb_flush(eb, 2)
  if ew < 0 { panic("selfhost: ir — the located refusal of a floating-point operand could not be written to stderr") }
  panic("selfhost: a floating-point operand of this shape is not supported in a function the shared IR does not build; bind it to a local first (`x : f64 = …`)")
}
pub val_sg_cur := fn(e : ptr(Expr), src : ptr(u8)) -> ValSg { val_sg_of(e, sty_get_cur(e), src) }
## An operator over (`l`, `r`): the signedness of its first INTEGER operand (sema refuses an operator
## whose two integer operands disagree, §3.8 item 9, so the first is the pair's); two literal-only
## operands are the native signed integer; otherwise each side is asked in turn, so a gap stops at the
## side that has it and two non-integers are not an integer operation.
pub pair_sg_cur := fn(l : ptr(Expr), r : ptr(Expr), src : ptr(u8)) -> ValSg {
  lt : VTy = sty_get_cur(l)
  rt0 : VTy = sty_get_cur(r)
  lc : VCls = lt.cls
  rc : VCls = rt0.cls
  if vcls_is_int(lc) { return val_sg_of(l, lt, src) }
  if vcls_is_int(rc) { return val_sg_of(r, rt0, src) }
  if vcls_is_lit(lc) and vcls_is_lit(rc) { return ValSg.VsSigned }
  if vcls_is_lit(lc) { return val_sg_of(r, rt0, src) }
  if vcls_is_lit(rc) { return val_sg_of(l, lt, src) }
  lv : ValSg = val_sg_of(l, lt, src)
  match lv { VsSigned | VsUnsigned => { return lv }; VsNotInt => {} }
  val_sg_of(r, rt0, src)
}
## An ARITHMETIC operator node `be` over (`l`, `r`) — `+ - *` (its overflow guard) and `/ %`: the
## type sema recorded for the OPERATOR itself, which carries its context (`S : u64 = 9223372036854775807
## + 1` is a `u64` addition although both operands are literals); without an integer record of its own
## the pair answers (`pair_sg_cur`). The shared IR builder types an integer operator the same way
## (`ib_int_ty` of the node).
pub arith_sg_cur := fn(be : ptr(Expr), l : ptr(Expr), r : ptr(Expr), src : ptr(u8)) -> ValSg {
  t : VTy = sty_get_cur(be)
  c : VCls = t.cls
  if vcls_is_int(c) { return val_sg_of(be, t, src) }
  pair_sg_cur(l, r, src)
}
pub vs_signed := fn(v : ValSg) -> bool { match v { VsSigned => { true }; VsUnsigned | VsNotInt => { false } } }
## The twins' `arith_sg_cur` (#964): the same record, but a value no record answers is `VsNotInt`
## instead of the e3 stop. x86 owns the record-CONTEXT stack (`rec_enter_inst`, §8.3) and stops at a gap
## it truly cannot answer; the twins do not push those contexts yet, so at a node they never entered an
## absent record is not a sema gap — stopping there turned a running program into a compile failure
## (`inline_stmt_body`, `issue532_wasm_mul_family`, measured). The caller keeps its shape verdict when
## this answers `VsNotInt`, so the twin gets the record where one exists and today's bytes where it does
## not. The literals rule mirrors `val_sg_of`: two literals are the native signed integer.
pub arith_sg_soft := fn(be : ptr(Expr), l : ptr(Expr), r : ptr(Expr), src : ptr(u8)) -> ValSg {
  tb : VTy = sty_get_cur(be)
  match tb.cls {
    VcInt => { match tb.sg { SgS => { return ValSg.VsSigned }; SgU => { return ValSg.VsUnsigned }; SgNone => {} } }
    VcLit => { return ValSg.VsSigned }
    VcBool | VcPtr | VcFloat | VcAgg => { return ValSg.VsNotInt }
    VcAbsent | VcUnknown => {}
  }
  tl : VTy = sty_get_cur(l)
  match tl.cls {
    VcInt => { match tl.sg { SgS => { return ValSg.VsSigned }; SgU => { return ValSg.VsUnsigned }; SgNone => {} } }
    VcLit => { return ValSg.VsSigned }
    VcBool | VcPtr | VcFloat | VcAgg | VcAbsent | VcUnknown => {}
  }
  tr : VTy = sty_get_cur(r)
  match tr.cls {
    VcInt => { match tr.sg { SgS => { return ValSg.VsSigned }; SgU => { return ValSg.VsUnsigned }; SgNone => {} } }
    VcLit => { return ValSg.VsSigned }
    VcBool | VcPtr | VcFloat | VcAgg | VcAbsent | VcUnknown => {}
  }
  ValSg.VsNotInt
}
## THE ONE PLACE (#1049, #633) that decides when a checked `+ - *` whose LEFT operand is an integer `0`
## carries no overflow member, so its guard is omitted. Every emitter asks this and keeps no copy: the
## shared IR builder (`ib_bx_arith`), x86_64's text, routed and register paths (through
## `lower_layout::zero_left_guard_skip`), and the three twins.
##
## A `0` on the left is three different facts, and only these are safe:
##   * `0 + x` and `0 * x` — the result IS `x` / zero; nothing can overflow.
##   * the unary negation `-x` over an UNSIGNED operand — the parser builds it as `0 - x` and records
##     its zero (`ast::neg_zero_is`, #1154). §6.5 makes the unsigned negation's value `2^N - x`, a
##     representable value, and §6.3 says "an unsigned negation … has no overflow member". No guard.
## And these are NOT safe:
##   * a WRITTEN `0 - x` over an unsigned operand, or one whose zero the compiler made: a binary
##     unsigned subtraction, which §6.5 borrow-checks, so `0 - 1` traps (#1154);
##   * `0 - x` over a SIGNED operand, negation or written: a member of the checked-overflow set by name
##     (Concurrency §6.1: "unary `−` (negating the minimum value)"), so the guard stays at every width
##     and traps exactly when `x` is the type's minimum.
## `signed` is the OPERATION's signedness as the caller read it from sema's record (§6.5), never a shape.
##
## Before #1049 every emitter skipped on `0` alone, and the parser additionally wrapped every `-x` in an
## `unchecked` the source never wrote (§6.6), so `-MIN` wrapped silently on all four targets and the
## operand of a negation (`-(a * b)`) lost its own guards.
##
## The three checked operations a zero LEFT operand can meet; the builder maps its `AstBin`, the
## byte-holding emitters their AST operator byte (`lower_layout::zero_left_guard_skip`).
pub ZeroLeftOp := enum { ZlAdd, ZlSub, ZlMul }
pub zero_left_no_overflow := fn(o : ZeroLeftOp, l : ptr(Expr), signed : bool) -> bool {
  mut z := false
  match deref(l) {
    Expr::Num(v, s, n) => { z = v == 0 }
    Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit
      | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit
      | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked
      | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => {}
  }
  if not z { return false }
  match o {
    ZlSub => { not signed and ast::neg_zero_is(l) }
    ZlAdd | ZlMul => { true }
  }
}
## #943 — the record answers only where it NAMES an integer type with a spelled sign. A folded literal
## (`VcLit`) carries no sign of its own — spec §6.5 says the TYPE gives it one — so this returns
## `VsNotInt` there and the caller keeps its shape verdict. x86 cannot use `arith_sg_soft` directly for
## `+ - *`: its literals rule answers signed for a folded literal, and `Q : u64 = 4294967295 *
## 4294967295` then took `imulq` + `jno` and trapped on a product that fits `u64` exactly (measured on
## omen against `accept_comptime_unchecked_wrap.al`, which ran 42 on main and 132 under that rule).
pub arith_sg_typed := fn(be : ptr(Expr)) -> ValSg {
  t : VTy = sty_get_cur(be)
  if vcls_is_int(t.cls) {
    match t.sg { SgS => { return ValSg.VsSigned }; SgU => { return ValSg.VsUnsigned }; SgNone => {} }
  }
  ValSg.VsNotInt
}
## The twins' `pair_sg_cur` (#966): the same record walk, `VsNotInt` where no record answers instead of
## the e3 stop — see `arith_sg_soft` for why the twins cannot stop here. x86_64's `is_unsigned_cmp` ends
## by asking THIS record; the twins' `*_cmp_unsigned` asked only their shape query and never reached it,
## so `1 > unchecked(u64 - u64)` — a literal against an `Unchecked` node, which the shape query proves
## nothing about — took the signed default and read a value above 2^63 as negative (#966 pg8).
pub pair_sg_soft := fn(l : ptr(Expr), r : ptr(Expr), src : ptr(u8)) -> ValSg {
  lt : VTy = sty_get_cur(l)
  rt0 : VTy = sty_get_cur(r)
  lc : VCls = lt.cls
  rc : VCls = rt0.cls
  if vcls_is_int(lc) { match lt.sg { SgS => { return ValSg.VsSigned }; SgU => { return ValSg.VsUnsigned }; SgNone => {} } }
  if vcls_is_int(rc) { match rt0.sg { SgS => { return ValSg.VsSigned }; SgU => { return ValSg.VsUnsigned }; SgNone => {} } }
  if vcls_is_lit(lc) and vcls_is_lit(rc) { return ValSg.VsSigned }
  if vcls_is_lit(lc) { match rt0.sg { SgS => { return ValSg.VsSigned }; SgU => { return ValSg.VsUnsigned }; SgNone => {} } }
  if vcls_is_lit(rc) { match lt.sg { SgS => { return ValSg.VsSigned }; SgU => { return ValSg.VsUnsigned }; SgNone => {} } }
  ## Neither side is an integer or a literal: `val_sg_of` answers `VsNotInt` for bool/ptr/float/aggregate
  ## and stops only on absent/unknown, so the signedness is read from an INTEGER class alone.
  if vcls_is_int(lc) { return ValSg.VsNotInt }
  if vcls_is_int(rc) { return ValSg.VsNotInt }
  ValSg.VsNotInt
}
pub vs_unsigned := fn(v : ValSg) -> bool { match v { VsUnsigned => { true }; VsSigned | VsNotInt => { false } } }
pub sty_bind_put_cur := fn(ns : usize, t : VTy) { sty_put_key(StySpace.SsBind, ns, rec_inst_word(), rec_iter_word(), t) }
## A BINDING's records are written in the context it is declared in, and a use reads them there. A
## binding declared outside an unrolled loop (a parameter, a local before the loop) is the same binding
## in every iteration, so a lookup that finds nothing at the current iteration path continues at the
## path's parent, and so on up to the frame with no iteration — lexical scope, not a fallback to another
## answer: a binding declared INSIDE the body is re-recorded at each iteration and found first. The
## instance word is kept: a binding is never read across instances.
sty_bind_find_cur := fn(sp : StySpace, ns : usize) -> Option(u64) {
  iw := rec_inst_word()
  mut tw := rec_iter_word()
  loop {
    r := sty_find(sp, ns, iw, tw)
    match r { Some(x) => { return Option(u64).Some(x) }; None => {} }
    if tw == 0 { return Option(u64).None }
    tw = iter_parent_word(tw)
  }
  Option(u64).None
}
pub sty_bind_get_cur := fn(ns : usize) -> VTy {
  ex := sty_bind_find_cur(StySpace.SsBind, ns)
  match ex {
    Some(rw) => {
      ## unchecked-ok: every value word is a record address `sty_record` handed out.
      rp : ptr(mut VTy) = unchecked bitcast(ptr(mut VTy), usize(rw))
      t : VTy = deref(rp)
      return t
    }
    None => {}
  }
  VTy(cls = VCls.VcAbsent, bytes = 0, sg = Sgn.SgNone)
}
pub sty_spell_put_cur := fn(e : ptr(Expr), t : TySpell) {
  ## unchecked-ok: the node's address is the table key; nothing reads it back as a pointer.
  k := unchecked bitcast(usize, e)
  sty_spell_put_key(StySpace.SsNodeSpell, k, rec_inst_word(), rec_iter_word(), t)
}
pub sty_spell_get_cur := fn(e : ptr(Expr)) -> TySpell {
  ## unchecked-ok: the node's address is the table key.
  k := unchecked bitcast(usize, e)
  sty_spell_get_key(StySpace.SsNodeSpell, k, rec_inst_word(), rec_iter_word())
}
pub sty_bind_spell_put_cur := fn(ns : usize, t : TySpell) { sty_spell_put_key(StySpace.SsBindSpell, ns, rec_inst_word(), rec_iter_word(), t) }
## A binding's spelling, read in its declaration's context (as `sty_bind_get_cur`).
pub sty_bind_spell_get_cur := fn(ns : usize) -> TySpell {
  ex := sty_bind_find_cur(StySpace.SsBindSpell, ns)
  match ex {
    Some(rw) => {
      ## unchecked-ok: every value word under a spelling key is a record address `sty_record` handed out.
      rp : ptr(mut TySpell) = unchecked bitcast(ptr(mut TySpell), usize(rw))
      t : TySpell = deref(rp)
      return t
    }
    None => {}
  }
  TySpell(s = 0, n = 0, form = SpellForm.SfText, layers = 0, ed = 0, he = 0, call = Option(ptr(Expr)).None)
}

## The interned iterations: entry `i` is `IterId(i)`.
mut ITER_PAR : usize = 0    ## mapping: the parent path's word (`IterId` + 1, 0 = none)
mut ITER_LOOP : usize = 0   ## mapping: the loop statement's address
mut ITER_SITE : usize = 0   ## mapping: the pack call's first pack argument's address (0 = a member loop, no site)
mut ITER_K : usize = 0      ## mapping: the iteration ordinal
mut ITER_N : usize = 0
mut ITER_CAP : usize = 0
iter_reserve := fn() {
  if ITER_N < ITER_CAP { return }
  mut nc : usize = ITER_CAP * 2
  if nc == 0 { nc = 1024 }
  np := sty_map(nc * 8)
  nlp := sty_map(nc * 8)
  ns := sty_map(nc * 8)
  nk := sty_map(nc * 8)
  mut i : usize = 0
  while i < ITER_N {
    deref(sty_word(np, i)) = deref(sty_word(ITER_PAR, i))
    deref(sty_word(nlp, i)) = deref(sty_word(ITER_LOOP, i))
    deref(sty_word(ns, i)) = deref(sty_word(ITER_SITE, i))
    deref(sty_word(nk, i)) = deref(sty_word(ITER_K, i))
    i = i + 1
  }
  ITER_PAR = np
  ITER_LOOP = nlp
  ITER_SITE = ns
  ITER_K = nk
  ITER_CAP = nc
}
## The id of iteration `k` of loop `lp` (at call `site` for a pack) under the path `parent`, interned:
## the same content always answers the same id. The newest entries are searched first (an unrolled
## loop interns its iterations one after another).
pub iter_intern := fn(parent : Option(IterId), lp : ptr(mut Stmt), site : Option(ptr(mut Arg)), k : usize) -> IterId {
  pw := sty_iter_word(parent)
  ## unchecked-ok: the loop statement's address is an identity key; nothing reads it back as a pointer.
  lw := unchecked bitcast(usize, lp)
  ## unchecked-ok: the argument node's address is an identity key; a real node address is never 0 (niche).
  sw : usize = match site { Some(c) => { unchecked bitcast(usize, c) }; None => { 0 } }
  mut i := ITER_N
  while i > 0 {
    i = i - 1
    if deref(sty_word(ITER_LOOP, i)) == lw and deref(sty_word(ITER_K, i)) == k and deref(sty_word(ITER_PAR, i)) == pw and deref(sty_word(ITER_SITE, i)) == sw { return IterId(i) }
  }
  iter_reserve()
  deref(sty_word(ITER_PAR, ITER_N)) = pw
  deref(sty_word(ITER_LOOP, ITER_N)) = lw
  deref(sty_word(ITER_SITE, ITER_N)) = sw
  deref(sty_word(ITER_K, ITER_N)) = k
  id := IterId(ITER_N)
  ITER_N = ITER_N + 1
  id
}
pub iter_count := fn() -> usize { ITER_N }

## ── pack expansions (docs/ir-slice-1.md §8.4, step e4) ──
## A comptime-variadic call is expanded at its call site: the callee's body is emitted inline, in the
## CALLER's record context (`lower::emit_variadic_body`), and its `comptime for v in <pack>` unrolls once
## per trailing argument, each element with its own argument's type (Functions §7.1). Sema meets the call
## while it checks the caller, and can re-check the callee for that call only after the caller's walk is
## over, so it notes the expansion here — the callee's declaration index, the call's first pack argument
## (the iteration's site) and the caller's context — and walks the notes afterwards
## (`sema::sema_pack_walk`). A note made twice is kept once. Mappings, as above.
pub PackExp := struct { di : usize, site : ptr(mut Arg), inst : Option(InstId), iter : Option(IterId) }
mut PACK_DI : usize = 0     ## mapping: the callee's declaration index
mut PACK_SITE : usize = 0   ## mapping: the first pack argument's address
mut PACK_IW : usize = 0     ## mapping: the caller's instance word
mut PACK_TW : usize = 0     ## mapping: the caller's iteration word
mut PACK_N : usize = 0
mut PACK_CAP : usize = 0
pack_reserve := fn() {
  if PACK_N < PACK_CAP { return }
  mut nc : usize = PACK_CAP * 2
  if nc == 0 { nc = 256 }
  nd := sty_map(nc * 8)
  ns := sty_map(nc * 8)
  ni := sty_map(nc * 8)
  nt := sty_map(nc * 8)
  mut i : usize = 0
  while i < PACK_N {
    deref(sty_word(nd, i)) = deref(sty_word(PACK_DI, i))
    deref(sty_word(ns, i)) = deref(sty_word(PACK_SITE, i))
    deref(sty_word(ni, i)) = deref(sty_word(PACK_IW, i))
    deref(sty_word(nt, i)) = deref(sty_word(PACK_TW, i))
    i = i + 1
  }
  PACK_DI = nd
  PACK_SITE = ns
  PACK_IW = ni
  PACK_TW = nt
  PACK_CAP = nc
}
## Note the expansion of callee `di` at the call whose first pack argument is `site`, in the current
## record context.
pub pack_note := fn(di : usize, site : ptr(mut Arg)) {
  ## unchecked-ok: the argument node's address is an identity key; `pack_at` hands it back as the same node.
  sw := unchecked bitcast(usize, site)
  iw := rec_inst_word()
  tw := rec_iter_word()
  mut i : usize = 0
  while i < PACK_N {
    if deref(sty_word(PACK_SITE, i)) == sw and deref(sty_word(PACK_DI, i)) == di and deref(sty_word(PACK_IW, i)) == iw and deref(sty_word(PACK_TW, i)) == tw { return }
    i = i + 1
  }
  pack_reserve()
  deref(sty_word(PACK_DI, PACK_N)) = di
  deref(sty_word(PACK_SITE, PACK_N)) = sw
  deref(sty_word(PACK_IW, PACK_N)) = iw
  deref(sty_word(PACK_TW, PACK_N)) = tw
  PACK_N = PACK_N + 1
}
pub pack_count := fn() -> usize { PACK_N }
pub pack_at := fn(i : usize) -> PackExp {
  iw := deref(sty_word(PACK_IW, i))
  tw := deref(sty_word(PACK_TW, i))
  mut inst : Option(InstId) = Option(InstId).None
  if iw != 0 { inst = Option(InstId).Some(InstId(iw - 1)) }
  mut iter : Option(IterId) = Option(IterId).None
  if tw != 0 { iter = Option(IterId).Some(IterId(tw - 1)) }
  ## unchecked-ok: every site word was stored by `pack_note` from a `ptr(mut Arg)`.
  site := unchecked bitcast(ptr(mut Arg), deref(sty_word(PACK_SITE, i)))
  PackExp(di = deref(sty_word(PACK_DI, i)), site = site, inst = inst, iter = iter)
}
## Forget the notes (a later check in the same process starts clean).
pub pack_reset := fn() { PACK_N = 0 }
## The parent path's word of the iteration whose word is `tw` (`tw` names an interned iteration, so it
## is at least 1).
iter_parent_word := fn(tw : usize) -> usize { deref(sty_word(ITER_PAR, tw - 1)) }

## ───────────────────────────── the signedness differential census (docs/ir.md §3.8.5) ─────────────────────────────
##
## For every `/`, `%`, ordering compare and `shr` the compiler meets, each LEGACY emitter writes the
## signedness it chose, and sema writes the signedness its recorded operand types imply. A disagreement
## is a #764-class wrong value found mechanically. The channel is file descriptor 97, the convention of
## the #299 (fd 99) and #529 (fd 98) census instruments: it is open only when the harness opens it
## (`alatyr <verb> <file> 97>rows`), an ordinary run writes nothing, and no emitted byte depends on it.
##
## A row is keyed by SOURCE TEXT, not by address, because sema and a twin's emitter run over two
## different parses of the same files:
##   #sign <who> <op-byte> <lcol> <rcol> <answer> |<the source line>
## `who` is `sema`, `x86_64`, `aarch64`, `riscv64` or `wasm`; `lcol`/`rcol` are the 1-based columns of the
## operands' leftmost tokens on that line (`?` when an operand has no source position); `answer` is `s`
## or `u`, and for sema also `lit` (literal-only, no context typed it) or `?` (sema could not type it).
mut SIGN_PROBED : bool = false
mut SIGN_OPEN : bool = false
sign_fd := fn() -> usize { 97 }
pub sign_open := fn() -> bool {
  if not SIGN_PROBED {
    SIGN_PROBED = true
    SIGN_OPEN = rt::sys_write(1, sign_fd(), 0, 0) == 0
  }
  SIGN_OPEN
}
## Is `op` one of the signedness-dependent binary operators the census follows?
pub sign_op_followed := fn(op : u8) -> bool { op == 19 or op == 29 or op == 24 or op == 25 or op == 26 or op == 27 }
## Is `op` `+` or `-`, the two operators pointer arithmetic is written with (Memory §4.5, MEM-17)?
pub op_is_additive := fn(op : u8) -> bool { op == 16 or op == 17 }
## Is `op` the remainder `%`?
pub op_is_rem := fn(op : u8) -> bool { op == 29 }
## The start of the line holding offset `off`.
line_start := fn(src : ptr(u8), off : usize) -> usize {
  mut p := off
  while p > 0 and str_at((src + p - 1), 1) != "\n" { p = p - 1 }
  p
}
## `<col>` of an expression's leftmost token (1-based, relative to `ls`), or `?`.
put_col := fn(in out sb : rt::StrBuf, e : ptr(Expr), src : ptr(u8)) {
  sp : Option(u64) = expr_span(e)
  match sp {
    Some(s) => {
      su := usize(s)
      put_u(sb, su - line_start(src, su) + 1)
    }
    None => { put(sb, "?") }
  }
}
## The leftmost source offset of the pair: the left operand's, else the right's.
pair_span := fn(l : ptr(Expr), r : ptr(Expr)) -> Option(u64) {
  sl : Option(u64) = expr_span(l)
  match sl { Some(s) => { return Option(u64).Some(s) }; None => {} }
  expr_span(r)
}
## The source line holding the pair (` |`, the line, a newline).
put_line := fn(in out sb : rt::StrBuf, l : ptr(Expr), r : ptr(Expr), src : ptr(u8)) {
  put_line_at(sb, pair_span(l, r), src)
}
## The source line holding offset `sp` (` |`, the line, a newline); just ` |` and the newline without one.
put_line_at := fn(in out sb : rt::StrBuf, sp : Option(u64), src : ptr(u8)) {
  put(sb, " |")
  match sp {
    Some(s) => {
      su := usize(s)
      ls := line_start(src, su)
      mut le := su
      end := ast::src_extent()
      while le < end and str_at((src + le), 1) != "\n" { le = le + 1 }
      ln := str_at((src + ls), le - ls)
      put(sb, ln)
    }
    None => {}
  }
  put(sb, "\n")
}
## The one row buffer: a 64 KiB mapping made on the first row and reused (a row is written whole).
mut SIGN_BUF : usize = 0
mut SIGN_BUF_MAPPED : bool = false
sign_buf := fn() -> rt::StrBuf {
  if not SIGN_BUF_MAPPED { SIGN_BUF = sty_map(65536); SIGN_BUF_MAPPED = true }
  ## unchecked-ok: `SIGN_BUF` is the address of a live 64 KiB mapping made just above.
  d : ptr(mut u8) = unchecked bitcast(ptr(mut u8), SIGN_BUF)
  rt::StrBuf(data = d, len = 0, cap = 65536)
}
## Write one census row to fd 97.
sign_emit := fn(who : str, op : u8, l : ptr(Expr), r : ptr(Expr), src : ptr(u8), answer : str) {
  mut sb := sign_buf()
  put(sb, "#sign ")
  put(sb, who)
  put(sb, " ")
  ## The AST operator byte (`0` for the `shr` builtin): `scripts/sign_census.sh` names it, so this
  ## file keeps no second copy of the operator-spelling table (`lower::op_symbol`).
  put_u(sb, usize(op))
  put(sb, " ")
  put_col(sb, l, src)
  put(sb, " ")
  put_col(sb, r, src)
  put(sb, " ")
  put(sb, answer)
  put_line(sb, l, r, src)
  rowlen : usize = sb.len
  w := rt::sb_flush(sb, sign_fd())
  if w != isize(rowlen) { SIGN_LOST = SIGN_LOST + 1 }
}
## Rows a short or failed write lost (a census whose channel can go quiet must say so).
mut SIGN_LOST : usize = 0
## A legacy emitter's decision: `signed` is what it chose for the operation over (`l`, `r`).
pub sign_row := fn(who : str, op : u8, l : ptr(Expr), r : ptr(Expr), src : ptr(u8), signed : bool) {
  if not sign_open() { return }
  if signed { sign_emit(who, op, l, r, src, "s") } else { sign_emit(who, op, l, r, src, "u") }
}

## ───────────────────────────── the x86_64 emission census (#1993) ─────────────────────────────
##
## For every function DEFINITION the x86_64 backend emits, one row saying which path emitted it and why,
## and one trailer per program emission:
##   #x86fn <path> <cause> <file>:<line>:<col> <module>::<name>[<T1>;<T2>;<T3>]
##   #x86fn-end rows=<n> lost=<n> legacy=<n> unpaired=<n>
## `legacy` counts the entries into `emit_fn` itself (#2013, `x86fn_legacy_entry`), whatever its caller
## wrote, so the census can require it to equal the `legacy` rows: a caller that writes no row (an
## alias, a second call on a line, a caller in another module) makes the two disagree. `unpaired` counts
## the `legacy` rows not followed by an entry and the entries not preceded by one, so the census can
## require it to be 0: an extra row and a rowless call cannot cancel out in the totals.
## `<path>` is `ir` (the shared-IR selector, `src/lower/isel.al`) or `legacy` (`emit_fn`); the causes are
## named by `isel::x86fn_cause_name`; the bracket is a generic instance's type arguments. The channel is
## file descriptor 96, the convention of the #299, #529 and §3.8.5 instruments (fds 99, 98, 97): it is
## open only when the harness opens it (`alatyr <verb> <file> 96>rows`), an ordinary run writes nothing,
## and no emitted byte depends on it, so the census owes no promotion. `scripts/ir_census.sh` reads it.
mut X86FN_PROBED : bool = false
mut X86FN_OPEN : bool = false
mut X86FN_ROWS : usize = 0
mut X86FN_LOST : usize = 0
mut X86FN_LEGACY : usize = 0
## Pairing: a `legacy` row waits for the `emit_fn` entry its caller makes next. A row no entry follows,
## or an entry no row precedes, is `unpaired`, so a rowless call cannot cancel out an entryless row.
mut X86FN_PENDING : bool = false
mut X86FN_UNPAIRED : usize = 0
x86fn_fd := fn() -> usize { 96 }
pub x86fn_open := fn() -> bool {
  if not X86FN_PROBED {
    X86FN_PROBED = true
    X86FN_OPEN = rt::sys_write(1, x86fn_fd(), 0, 0) == 0
  }
  X86FN_OPEN
}
## Write one row through the row buffer the signedness census uses (each row is written whole).
x86fn_flush := fn(in out sb : rt::StrBuf) {
  rowlen : usize = sb.len
  w := rt::sb_flush(sb, x86fn_fd())
  if w != isize(rowlen) { X86FN_LOST = X86FN_LOST + 1 }
}
## One function definition: `t1`..`t3` are a generic instance's type arguments, empty when absent.
pub x86fn_emit := fn(path : str, cause : str, src : ptr(u8), d : Decl, t1 : str, t2 : str, t3 : str) {
  if not x86fn_open() { return }
  mut sb := sign_buf()
  put(sb, "#x86fn ")
  put(sb, path)
  put(sb, " ")
  put(sb, cause)
  put(sb, " ")
  put_src_loc(sb, src, d.name_start)
  put(sb, " ")
  put_qual_name(sb, src, d)
  if t1.len != 0 {
    put(sb, "[")
    put(sb, t1)
    if t2.len != 0 { put(sb, ";"); put(sb, t2) }
    if t3.len != 0 { put(sb, ";"); put(sb, t3) }
    put(sb, "]")
  }
  put(sb, "\n")
  X86FN_ROWS = X86FN_ROWS + 1
  if X86FN_PENDING { X86FN_UNPAIRED = X86FN_UNPAIRED + 1 }
  X86FN_PENDING = path == "legacy"
  x86fn_flush(sb)
}
## The trailer of one program emission: a run whose channel went quiet or lost a row says so, so the
## census can refuse it instead of reading a missing row as a function that was never emitted.
pub x86fn_end := fn() {
  if not x86fn_open() { return }
  mut sb := sign_buf()
  put(sb, "#x86fn-end rows=")
  put_u(sb, X86FN_ROWS)
  put(sb, " lost=")
  put_u(sb, X86FN_LOST)
  put(sb, " legacy=")
  put_u(sb, X86FN_LEGACY)
  put(sb, " unpaired=")
  if X86FN_PENDING { put_u(sb, X86FN_UNPAIRED + 1) } else { put_u(sb, X86FN_UNPAIRED) }
  put(sb, "\n")
  x86fn_flush(sb)
}
## One entry into `emit_fn` (its first statement). Counted only while the channel is open; nothing else
## reads it, so no emitted byte depends on it.
pub x86fn_legacy_entry := fn() {
  if not x86fn_open() { return }
  X86FN_LEGACY = X86FN_LEGACY + 1
  if X86FN_PENDING { X86FN_PENDING = false } else { X86FN_UNPAIRED = X86FN_UNPAIRED + 1 }
}
## Why the shared IR did not take a function, as the x86_64 emission itself met it (#1992): `alatyr ir` runs
## another front half without the library modules beside the file, so its verdict may name another cause.
##   #x86why <file>:<line>:<col> <module>::<name>[<T1>;<T2>;<T3>] | <cause>[ @ <file>:<line>:<col>]
## The channel is fd 95, on the terms of the one above; it is apart because the census accepts only its own
## rows there. A function the planning passes try more than once has a row for each try.
mut X86WHY_PROBED : bool = false
mut X86WHY_OPEN : bool = false
x86why_fd := fn() -> usize { 95 }
pub x86why_open := fn() -> bool {
  if not X86WHY_PROBED {
    X86WHY_PROBED = true
    X86WHY_OPEN = rt::sys_write(1, x86why_fd(), 0, 0) == 0
  }
  X86WHY_OPEN
}
## A row the open channel does not take whole would read as "nothing stopped this function".
x86why_flush := fn(in out sb : rt::StrBuf) {
  rowlen : usize = sb.len
  w := rt::sb_flush(sb, x86why_fd())
  if w != isize(rowlen) { panic("selfhost: ir — a row of the fd 95 channel could not be written") }
}
no_targs := fn() -> IrTArgs { IrTArgs(ts = 0, tl = 0, ts2 = 0, tl2 = 0, ts3 = 0, tl3 = 0) }
x86why_head := fn(in out sb : rt::StrBuf, src : ptr(u8), d : Decl, t : IrTArgs) {
  put(sb, "#x86why ")
  put_src_loc(sb, src, d.name_start)
  put(sb, " ")
  put_qual_name(sb, src, d)
  if t.tl != 0 {
    put(sb, "[")
    put(sb, str_at((src + t.ts), t.tl))
    if t.tl2 != 0 { put(sb, ";"); put(sb, str_at((src + t.ts2), t.tl2)) }
    if t.tl3 != 0 { put(sb, ";"); put(sb, str_at((src + t.ts3), t.tl3)) }
    put(sb, "]")
  }
  put(sb, " | ")
}
## The builder's refusal `why` of `d`, if it refused.
x86why_refusal := fn(src : ptr(u8), d : Decl, t : IrTArgs, out : BuildOut, why : BuildWhy) {
  if not x86why_open() { return }
  match out {
    Built(f) => {}
    Refused => {
      mut sb := sign_buf()
      x86why_head(sb, src, d, t)
      ww : NyWhy = why.w
      if nywhy_is_gap(ww) { put(sb, nywhy_name(ww)); put(sb, ": ") }
      wc : Construct = why.c
      put_construct(sb, wc)
      put(sb, " @ ")
      put_src_loc(sb, src, usize(why.span))
      put(sb, "\n")
      x86why_flush(sb)
    }
  }
}
## A refusal made outside the builder: a plan's, or the selector's.
pub x86why_note := fn(src : ptr(u8), d : Decl, t : IrTArgs, cause : str) {
  if not x86why_open() { return }
  mut sb := sign_buf()
  x86why_head(sb, src, d, t)
  put(sb, cause)
  put(sb, "\n")
  x86why_flush(sb)
}
## A refusal of the selector at instruction `at` of the built `f`, or outside its instructions (`None`).
pub x86why_sel := fn(p : IrProg, f : ptr(mut IrFn), src : ptr(u8), d : Decl, t : IrTArgs, at : Option(usize)) {
  if not x86why_open() { return }
  mut sb := sign_buf()
  x86why_head(sb, src, d, t)
  put(sb, "selector: ")
  match at {
    Some(i) => {
      ip := fn_inst(f, i)
      put_op(sb, i_op(ip))
      if op_is_call(i_op(ip)) { put(sb, " "); put_a(sb, p, ip) }
      put(sb, " @ ")
      put_inst_loc(sb, src, ip, d.name_start)
    }
    None => { put(sb, "label, parameters or frame") }
  }
  put(sb, "\n")
  x86why_flush(sb)
}
op_is_call := fn(o : Op) -> bool { op_name(o) == "call" }
## docs/ir-slice-1.md §8.4 (e4) — the RECORDS a consumer can read at one of x86's legacy signedness
## decisions, in the context the emitter is in (the record-context stack above): for each operand, the
## record with no context, in the current instance alone, and in the current instance and iteration
## path. The third column is what a consumer that asks with the whole context reads (e3); a `U` or `A`
## there is the residue no record answers. One row per decision, written beside the `#sign` row:
##   #signrec <op-byte> <lcol> <rcol> <l>,<r> <l>,<r> <l>,<r> |<the source line>
## Each record is one letter, an integer's with its signedness: `A` absent, `U` unknown, `L` a literal
## no context typed, `Is`/`Iu` an integer, `B` bool, `P` pointer, `F` float, `G` aggregate.
put_rec := fn(in out sb : rt::StrBuf, t : VTy) {
  c : VCls = t.cls
  match c {
    VcAbsent => { put(sb, "A") }
    VcUnknown => { put(sb, "U") }
    VcLit => { put(sb, "L") }
    VcInt => { put(sb, "I"); put(sb, sgn_name(t.sg)) }
    VcBool => { put(sb, "B") }
    VcPtr => { put(sb, "P") }
    VcFloat => { put(sb, "F") }
    VcAgg => { put(sb, "G") }
  }
}
put_rec_pair := fn(in out sb : rt::StrBuf, kl : usize, kr : usize, iw : usize, tw : usize) {
  put(sb, " ")
  put_rec(sb, sty_get_key(StySpace.SsNode, kl, iw, tw))
  put(sb, ",")
  put_rec(sb, sty_get_key(StySpace.SsNode, kr, iw, tw))
}
pub sign_rec_row := fn(op : u8, l : ptr(Expr), r : ptr(Expr), src : ptr(u8)) {
  if not sign_open() { return }
  ## unchecked-ok: the operands' node addresses are the table keys.
  kl := unchecked bitcast(usize, l)
  ## unchecked-ok: as above.
  kr := unchecked bitcast(usize, r)
  mut sb := sign_buf()
  put(sb, "#signrec ")
  put_u(sb, usize(op))
  put(sb, " ")
  put_col(sb, l, src)
  put(sb, " ")
  put_col(sb, r, src)
  put_rec_pair(sb, kl, kr, 0, 0)
  put_rec_pair(sb, kl, kr, rec_inst_word(), 0)
  put_rec_pair(sb, kl, kr, rec_inst_word(), rec_iter_word())
  put_line(sb, l, r, src)
  rowlen : usize = sb.len
  w := rt::sb_flush(sb, sign_fd())
  if w != isize(rowlen) { SIGN_LOST = SIGN_LOST + 1 }
}

## docs/ir.md §3.8.6 — what sema's RECORD pass over a library declaration found that a check of the
## same body as user code would refuse. The verdict stays TRUST (a library body never refuses the
## program), so this row is the only place the finding surfaces; it is never dropped.
##   #semalib refused <module>::<decl> |<the declaration's line>   check_decl refused the body
##   #semalib head <module>::<decl> |<the line of the head>        a `::` head in it resolves to nothing (#580)
pub LibFinding := enum { LfRefused, LfHead }
pub sign_lib_row := fn(what : LibFinding, ms : usize, ml : usize, ns : usize, nl : usize, at : usize, src : ptr(u8)) {
  if not sign_open() { return }
  mut sb := sign_buf()
  match what { LfRefused => { put(sb, "#semalib refused ") }; LfHead => { put(sb, "#semalib head ") } }
  put(sb, str_at((src + ms), ml))
  put(sb, "::")
  put(sb, str_at((src + ns), nl))
  put_line_at(sb, Option(u64).Some(u64(at)), src)
  rowlen : usize = sb.len
  w := rt::sb_flush(sb, sign_fd())
  if w != isize(rowlen) { SIGN_LOST = SIGN_LOST + 1 }
}
## docs/ir.md §3.8.7 — code whose records-only walk (`sema::sema_ct_record`: a `comptime if`/`match`/
## `for` condition or body, or a generic call's argument written where an implicit type parameter
## sits) the checker refused. The verdict does not move (the checker does not check that code yet), so
## this row is where the finding surfaces:
##   #semact refused |<the line of the walked condition, loop variable or argument>
pub sign_ct_row := fn(at : Option(u64), src : ptr(u8)) {
  if not sign_open() { return }
  mut sb := sign_buf()
  put(sb, "#semact refused")
  put_line_at(sb, at, src)
  rowlen : usize = sb.len
  w := rt::sb_flush(sb, sign_fd())
  if w != isize(rowlen) { SIGN_LOST = SIGN_LOST + 1 }
}

## docs/ir-slice-1.md §8.6 (e2) — a refusal the instance walk found while RECORDING (verdicts
## reported, not raised): the generic body and the instance it was reached through, with the refusal's
## raw `CheckErr` code and its decoded span. The program's verdict does not move in the probe phase,
## so this row is where the finding surfaces:
##   #semainst refused <module>::<fn> code=<raw CheckErr> |<the line the refusal locates>
pub sign_inst_row := fn(ms : usize, ml : usize, ns : usize, nl : usize, code : usize, at : usize, src : ptr(u8)) {
  if not sign_open() { return }
  mut sb := sign_buf()
  put(sb, "#semainst refused ")
  put(sb, str_at((src + ms), ml))
  put(sb, "::")
  put(sb, str_at((src + ns), nl))
  put(sb, " code=")
  put_u(sb, code)
  put_line_at(sb, Option(u64).Some(u64(at)), src)
  rowlen : usize = sb.len
  w := rt::sb_flush(sb, sign_fd())
  if w != isize(rowlen) { SIGN_LOST = SIGN_LOST + 1 }
}

## Sema's answer for a site: the signedness of the first operand whose recorded type is an integer.
sema_answer := fn(l : ptr(Expr), r : ptr(Expr)) -> str {
  lt : VTy = sty_get(l)
  rt0 : VTy = sty_get(r)
  lc : VCls = vty_cls(lt)
  rc : VCls = vty_cls(rt0)
  ls : Sgn = lt.sg
  rs : Sgn = rt0.sg
  if vcls_is_int(lc) { return sgn_name(ls) }
  if vcls_is_int(rc) { return sgn_name(rs) }
  if vcls_is_lit(lc) and vcls_is_lit(rc) { return "lit" }
  "?"
}
## The followed sites sema met, recorded while it checks so the rows are written only once every
## context has refined its literals (`sign_flush_sema`, on `check_program`'s accepting exit).
mut SITES : usize = 0     ## address of a site-array mapping (node addresses)
mut SITES_N : usize = 0
mut SITES_CAP : usize = 0
pub sign_site := fn(e : ptr(Expr)) {
  if not sign_open() { return }
  if SITES_N >= SITES_CAP {
    mut nc := SITES_CAP * 2
    if nc == 0 { nc = 65536 }
    nb := sty_map(nc * 8)
    mut i : usize = 0
    while i < SITES_N { deref(sty_word(nb, i)) = deref(sty_word(SITES, i)); i = i + 1 }
    SITES = nb
    SITES_CAP = nc
  }
  ## unchecked-ok: the node's address is stored as a word; `site_expr` reads it back.
  deref(sty_word(SITES, SITES_N)) = unchecked bitcast(usize, e)
  SITES_N = SITES_N + 1
}
## unchecked-ok: every site word was stored by `sign_site` from a `ptr(Expr)`.
site_expr := fn(i : usize) -> ptr(Expr) { unchecked bitcast(ptr(Expr), deref(sty_word(SITES, i))) }
## One sema row for the site at `e` (a followed `Bin`, or a `shr(x, n)` call).
sign_sema_row := fn(e : ptr(Expr), src : ptr(u8)) {
  match deref(e) {
    Expr::Bin(op, l, r) => { ans := sema_answer(l, r); sign_emit("sema", op, l, r, src, ans) }
    Expr::Call(cs, cl, na, ah) => {
      if na == 2 {
        a0 := deref(arg_at(ah, "argument list ended early"))
        a1 := deref(arg_at(a0.next, "argument list ended early"))
        ans2 := sema_answer(a0.e, a1.e)
        sign_emit("sema", 0, a0.e, a1.e, src, ans2)
      }
    }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::If | Expr::Match | Expr::StructLit | Expr::Field | Expr::EnumLit
      | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try | Expr::FloatLit
      | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => {}
  }
}
## Write every recorded sema site, then forget them (a later check in the same process starts clean).
pub sign_flush_sema := fn(src : ptr(u8)) {
  if not sign_open() { return }
  mut i : usize = 0
  while i < SITES_N { sign_sema_row(site_expr(i), src); i = i + 1 }
  SITES_N = 0
}
pub vty_u := fn(bytes : u64) -> VTy { VTy(cls = VCls.VcInt, bytes = bytes, sg = Sgn.SgU) }
pub vty_s := fn(bytes : u64) -> VTy { VTy(cls = VCls.VcInt, bytes = bytes, sg = Sgn.SgS) }
pub vty_ptr := fn() -> VTy { VTy(cls = VCls.VcPtr, bytes = 8, sg = Sgn.SgNone) }
pub vty_float := fn(bytes : u64) -> VTy { VTy(cls = VCls.VcFloat, bytes = bytes, sg = Sgn.SgNone) }
## An aggregate value (a struct, an enum, an array, a `str`, a tuple): never an IR value (§3.2).
pub vty_agg := fn() -> VTy { VTy(cls = VCls.VcAgg, bytes = 0, sg = Sgn.SgNone) }
## Has sema named a kernel type here (not absent, not unknown, not a literal still awaiting context)?
vcls_known := fn(c : VCls) -> bool {
  match c { VcInt | VcBool | VcPtr | VcFloat | VcAgg => { true }; VcAbsent | VcUnknown | VcLit => { false } }
}
## `v` in the canonical form of `t` (docs/ir.md §3.2), as the builder writes a literal (`build::vty_canon`).
pub vty_word := fn(v : i64, t : VTy) -> Option(i64) { build::vty_canon(v, t) }
## The words a tuple or fixed-array result `[s, s+n)` crosses a call in, else 0 (`build::tuples`).
pub run_ret_words := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize) -> usize {
  build::tuples::ib_run_words(decls, src, s, n)
}
## Is `t` the type `bool`?
pub vty_is_bool := fn(t : VTy) -> bool {
  c : VCls = t.cls
  match c { VcBool => { true }; VcAbsent | VcUnknown | VcLit | VcInt | VcPtr | VcFloat | VcAgg => { false } }
}
pub vty_known := fn(t : VTy) -> bool { c : VCls = t.cls; vcls_known(c) }
pub vty_is_int := fn(t : VTy) -> bool { c : VCls = t.cls; vcls_is_int(c) }
## Is `t` a floating-point record?
pub vty_is_float := fn(t : VTy) -> bool {
  c : VCls = t.cls
  match c { VcFloat => { true }; VcAbsent | VcUnknown | VcLit | VcInt | VcBool | VcPtr | VcAgg => { false } }
}
## Is `t` a pointer record? Sema's MEM-17 typing and the builder's `p + n` ask it (#2055).
pub vty_is_ptr := fn(t : VTy) -> bool {
  c : VCls = t.cls
  match c { VcPtr => { true }; VcAbsent | VcUnknown | VcLit | VcInt | VcBool | VcFloat | VcAgg => { false } }
}
## Did nothing record the node (as against a walk that typed it and answered `VcUnknown`)?
pub vty_is_absent := fn(t : VTy) -> bool {
  c : VCls = t.cls
  match c { VcAbsent => { true }; VcUnknown | VcLit | VcInt | VcBool | VcPtr | VcFloat | VcAgg => { false } }
}
pub vty_is_lit := fn(t : VTy) -> bool { c : VCls = t.cls; vcls_is_lit(c) }
## Do two integer records have one signedness?
pub vty_same_sign := fn(a : VTy, b : VTy) -> bool {
  sa : Sgn = a.sg
  sb : Sgn = b.sg
  match sa {
    SgS => { match sb { SgS => { true }; SgU | SgNone => { false } } }
    SgU => { match sb { SgU => { true }; SgS | SgNone => { false } } }
    SgNone => { match sb { SgNone => { true }; SgS | SgU => { false } } }
  }
}

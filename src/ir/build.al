## selfhost::ir::build — the IR builder for slice 1's scalar subset (`docs/ir-slice-1.md` §2).
##
## The one place a function's scalar constructs become IR (`docs/ir.md` §3.1). Every value's kernel type
## and signedness come from sema's side table (`ir::sty_get`, owner decision D6): the builder never
## infers a type from an expression's shape. An expression sema left untyped is a `NotYet` that names
## sema's gap (`NyWhy`), never a default (§3.8.4), so the census counts each gap instead of hiding it.
## Anything outside the subset answers `NotYet(construct, span)` naming the first construct it could not
## build, and the function falls back to its target's legacy emitter (§7.1 rules 1–2). In slice 1b
## nothing consumes a built function except `alatyr ir`, which verifies and prints it; the selectors
## arrive in 1c.
##
## This is a child module of `ir` (Modules §3): it reaches `ir.al`'s private helpers — the instruction
## emitters `e_*`, the record readers, `put*` — by bare name through the ancestor chain.
##
## Absence is a variant here, never a reserved value: an expression builder answers `Option(VRegId)`
## (`None` once the function is refused), a call answers `CallOut`, and every handle is a brand
## (`VRegId`, `LabelId`, `SymId`, `FnId`).
(Arg, Arm, Bind, Decl, Expr, FieldDecl, Param, Stmt) := ast
arg_p := ast::arg_p
arg_at := ast::arg_at
arg_any := ast::arg_any
stmt_p := ast::stmt_p
stmt_any := ast::stmt_any
stmt_next := ast::stmt_next
param_p := ast::param_p
streq := lower_ctx::streq
(co_call_held, ib_callee_of) := callee
(xc_on, xc_sysv) := externc
## Raw machine instructions (`src/ir/build/raw.al`).
(raw_naked_body, raw_stmt) := raw
(lq_bytes) := layoutq
(ta_omitted) := targs
## Array places below a name: fields of places, elements' fields (`src/ir/build/deep.al`).
(ib_bs_agarr_copy_decl, ib_agarr_field_at, ib_agarr_field_ty, ib_agarr_pure_field, ib_arr_pure_field, ib_deep_agarr, ib_deep_agarr_ty, ib_deep_arr, ib_place_steps, ib_roots_global) := deep
## Views of structs, enums and views; view fields; array parameters of such elements (`src/ir/build/views.al`).
(ib_view_ty_el, ib_vel_mem, ib_pair_inner, ib_mark_st_slice_run, ib_mark_view, ib_cross_view, ib_call_view, IbVF, ib_vf_el, ib_view_fld, ib_view_fty, ib_view_fld_crosses, ib_view_fld_of, ib_view_fld_value, ib_ref_view_value, ib_st_view_el, ib_is_st_view, ib_st_view_value, ib_st_elem_view_value, ib_bs_view_fld_store, ib_view_expr_el, ib_view_el, ib_pair_elem, ib_pair_elem_value, ib_view_agg_place, ib_view_agg_type, ib_place_in_view, ib_agarr_param_of) := views
## Whether a callee passes a view on as the address of its elements (`src/ir/build/handon.al`).
(ib_wants_elems) := handon
## Raw unions (`src/ir/build/unions.al`).
(ib_union_named, ib_st_is_union, ib_union_lit_into, ib_union_store_ok) := unions
## Tuples and fixed arrays across a call, and unannotated literals (`src/ir/build/tuples.al`).
(ib_run_words, ib_run_st, ib_run_call_ty, ib_run_call, ib_tup_value, ib_ret_run, ib_param_tuple, ib_lit_type, ib_lit_inst) := tuples
## Function values and calls through them (`src/ir/build/fnval.al`).
(IbFnV, ib_spells_fn, ib_fn_value, ib_bs_fn_decl, ib_fn_callee, ib_fn_result_agg, ib_fn_call, ib_fn_expr_call, ib_fn_expr_result_agg) := fnval
## Aggregates out of `bitcast` (`src/ir/build/aggval.al`).
(ib_bitcast_agg, ib_agg_bitcast) := aggval
## The slice variadic `...T` (`src/ir/build/variadic.al`).
(ib_rest_param, ib_rest_bind, ib_rest_arg) := variadic

## A kernel type with its signedness: what a value of the subset is.
IbKS := struct { ty : Kty, sg : Sgn }

## What `build_one` answered for one function: the built function's id in the program, or a refusal
## whose construct, class and span are in the caller's `BuildWhy`.
pub BuildOut := enum { Built(FnId), Refused }

## Why a function was refused. `NwOutside`: the construct is outside slice 1's subset (a later slice
## claims it). The other four are SEMA GAPS (D6): the builder needed a type sema did not record —
## `NwAbsent` sema never typed the node (a desugared node, a path sema does not visit), `NwUnknown` sema
## visited it and could not type it, `NwLit` a literal no context gave a type, `NwDisagree` sema typed
## two values that must agree (an operator's operands, a call's result and its callee) differently.
pub NyWhy := enum { NwOutside, NwAbsent, NwUnknown, NwLit, NwDisagree }
pub nywhy_is_gap := fn(w : NyWhy) -> bool {
  match w { NwOutside => { false }; NwAbsent | NwUnknown | NwLit | NwDisagree => { true } }
}
pub nywhy_name := fn(w : NyWhy) -> str {
  match w {
    NwOutside => { "outside the subset" }; NwAbsent => { "sema-gap absent" }; NwUnknown => { "sema-gap unknown" }
    NwLit => { "sema-gap literal" }; NwDisagree => { "sema-gap disagree" }
  }
}
## The refusal `build_one` reports: the construct, why it was refused, and where.
pub BuildWhy := struct { c : Construct, w : NyWhy, span : u64 }

## The binary operators of the AST, decoded ONCE from its operator byte (`ib_bin_of`) so every decision
## below is an exhaustive `match` on a named kind, never a literal comparison.
AstBin := enum { BAdd, BSub, BMul, BDiv, BRem, BBand, BBor, BBxor, BEq, BNe, BLt, BGt, BLe, BGe, BAnd, BOr, BNot }
## The AST's operator bytes are the lexer's token kinds (`src/lexrt.al` header, `src/parser.al`'s
## `and`/`or`/`not` at 40/41/42). This is the only place they are compared.
ib_bin_of := fn(op : u8) -> Option(AstBin) {
  if op == 16 { return Option(AstBin).Some(AstBin.BAdd) }
  if op == 17 { return Option(AstBin).Some(AstBin.BSub) }
  if op == 18 { return Option(AstBin).Some(AstBin.BMul) }
  if op == 19 { return Option(AstBin).Some(AstBin.BDiv) }
  if op == 29 { return Option(AstBin).Some(AstBin.BRem) }
  if op == 34 { return Option(AstBin).Some(AstBin.BBand) }
  if op == 35 { return Option(AstBin).Some(AstBin.BBor) }
  if op == 36 { return Option(AstBin).Some(AstBin.BBxor) }
  if op == 20 { return Option(AstBin).Some(AstBin.BEq) }
  if op == 28 { return Option(AstBin).Some(AstBin.BNe) }
  if op == 24 { return Option(AstBin).Some(AstBin.BLt) }
  if op == 25 { return Option(AstBin).Some(AstBin.BGt) }
  if op == 26 { return Option(AstBin).Some(AstBin.BLe) }
  if op == 27 { return Option(AstBin).Some(AstBin.BGe) }
  if op == 40 { return Option(AstBin).Some(AstBin.BAnd) }
  if op == 41 { return Option(AstBin).Some(AstBin.BOr) }
  if op == 42 { return Option(AstBin).Some(AstBin.BNot) }
  Option(AstBin).None
}
## The comparison predicate of an operator, if it is a comparison.
ib_bin_cc := fn(b : AstBin) -> Cc {
  match b {
    BEq => { Cc.CcEq }; BNe => { Cc.CcNe }; BLt => { Cc.CcLt }; BGt => { Cc.CcGt }; BLe => { Cc.CcLe }; BGe => { Cc.CcGe }
    BAdd | BSub | BMul | BDiv | BRem | BBand | BBor | BBxor | BAnd | BOr | BNot => { Cc.CcNone }
  }
}
## The predicate of the AST operator byte `op`, or `CcNone` when it is not a comparison: the one
## decoding of a comparison operator, for a legacy emitter that still holds the byte (the AArch64
## condition tables, `aarch64::isel`).
pub ast_op_cc := fn(op : u8) -> Cc {
  bo : Option(AstBin) = ib_bin_of(op)
  match bo { Some(b) => { ib_bin_cc(b) }; None => { Cc.CcNone } }
}
## The integer IR op of an arithmetic or bitwise operator (`OpMov` for the others, which never reach it).
ib_bin_op := fn(b : AstBin) -> Op {
  match b {
    BAdd => { Op.OpAdd }; BSub => { Op.OpSub }; BMul => { Op.OpMul }; BDiv => { Op.OpDiv }; BRem => { Op.OpRem }
    BBand => { Op.OpAnd }; BBor => { Op.OpOr }; BBxor => { Op.OpXor }
    BEq | BNe | BLt | BGt | BLe | BGe | BAnd | BOr | BNot => { Op.OpMov }
  }
}
## The shape of operator: short-circuit logic, comparison, arithmetic (with a mode), or bitwise.
AstBinK := enum { BkLogic, BkCmp, BkArith, BkBits }
ib_bin_kind := fn(b : AstBin) -> AstBinK {
  match b {
    BAnd | BOr | BNot => { AstBinK.BkLogic }
    BEq | BNe | BLt | BGt | BLe | BGe => { AstBinK.BkCmp }
    BAdd | BSub | BMul | BDiv | BRem => { AstBinK.BkArith }
    BBand | BBor | BBxor => { AstBinK.BkBits }
  }
}
## Does the operator divide (and so owe the zero check, §4)?
ib_bin_divides := fn(b : AstBin) -> bool {
  match b {
    BDiv | BRem => { true }
    BAdd | BSub | BMul | BBand | BBor | BBxor | BEq | BNe | BLt | BGt | BLe | BGe | BAnd | BOr | BNot => { false }
  }
}
## Does the operator owe the signed `MIN / -1` check? Only the quotient: `MIN % -1` is `0`, which is
## representable, so it is not in the checked-overflow set (Concurrency §6.1, #1398). `rem·s·chk` itself
## yields `0` for a `-1` divisor without dividing (docs/ir.md §3.4).
ib_bin_div_overflows := fn(b : AstBin) -> bool {
  match b {
    BDiv => { true }
    BRem | BAdd | BSub | BMul | BBand | BBor | BBxor | BEq | BNe | BLt | BGt | BLe | BGe | BAnd | BOr | BNot => { false }
  }
}

## The shift and rotate operation-functions (Types §2.2, OP-6), by the callee's name.
ShiftK := enum { SkShl, SkShr, SkRotl, SkRotr }
ib_shift_of := fn(nm : str) -> Option(ShiftK) {
  if nm == "shl" { return Option(ShiftK).Some(ShiftK.SkShl) }
  if nm == "shr" { return Option(ShiftK).Some(ShiftK.SkShr) }
  if nm == "rotl" { return Option(ShiftK).Some(ShiftK.SkRotl) }
  if nm == "rotr" { return Option(ShiftK).Some(ShiftK.SkRotr) }
  Option(ShiftK).None
}
ib_shift_op := fn(s : ShiftK) -> Op {
  match s { SkShl => { Op.OpShl }; SkShr => { Op.OpShr }; SkRotl => { Op.OpRotl }; SkRotr => { Op.OpRotr } }
}
ib_shift_is_rot := fn(s : ShiftK) -> bool {
  match s { SkRotl | SkRotr => { true }; SkShl | SkShr => { false } }
}

## What a call answered: its result value, no value (a function with no result), or a refusal.
## `CoAgg`: an aggregate result, received in a fresh frame object (slice 3d).
CallOut := enum { CoValue(VRegId), CoVoid, CoRefused, CoAgg(FrameId) }

## The builder's state for ONE function. Bindings and the loop stack are growing word buffers (no fixed
## capacity, docs/ir.md §7.2 slice 0a). `term` is whether the statement sequence being built has
## already transferred control (a `ret`/`br`/`trap`): a statement after one is unreachable and is
## dropped, because V7 refuses anything after a terminator. A refusal records the first construct that
## could not be built, why, and its span; every builder returns early once `failed` is set.
## The loop stack is parallel buffers: each loop's exit label, its continue label, what its `break`s
## deliver (`lkind`, an `IB_LRES_*` code: nothing, a scalar in the vreg `lres`, or an aggregate or a view
## in the frame object `lres`, its declaration in `lsd` and its type name span in `lts`/`ltn`; `ib_loop_push`
## writes them and `ib_loop_res` alone reads them back into `IbLoopRes`), and whether a `break` reached it
## (`lbroken`, 0/1: a loop no `break` leaves never falls through).
## The binding table is parallel buffers too: each binding's name and what it is bound to, told apart
## by three small codes, 0 meaning "not this" — a scalar in a vreg (`bvregs`, with the type span it
## was declared with in `bts`/`btn`, 0/0 when it has none), a struct local (`bagg` 1: its frame object
## in `bvregs`, its struct declaration in `bsd`, its type name span in `bts`/`btn`, slice 3a), a struct
## held by reference (`bagg` 2: its address vreg in `bvregs`, slice 3d), an address-taken
## scalar local (`bmem` 1: its frame object in `bvregs`, its declaration's name offset in `bsd`, the key
## of sema's binding record, slice 3b), a fixed array local (`barr` 1: its frame object in
## `bvregs`, its `[T; N]` annotation span in `bts`/`btn`, slice 3c), a slice view local (`barr` 2:
## its `{ptr, len}` frame object in `bvregs`, its element type span in `bts`/`btn`, #1576), an
## unannotated fixed array local (`barr` 3, #1622) or a fixed-array parameter (`barr` 4: its address
## vreg in `bvregs`, its length in `bsd`, its element type span in `bts`/`btn`, #1626). `ib_bind_*`
## write the codes and `ib_lookup` alone reads them back into `IbBind`. `taken` holds the name spans `ptr(x)` takes in the function
## (`ib_scan_taken`), two words each; `ptaken` likewise the names passed as the place argument of a
## scalar `out` / `in out` parameter (`ib_scan_place_args`).
IbB := struct {
  f : ptr(mut IrFn), p : IrProg,
  src : ptr(u8), decls : ptr(rt::Vec), mod_s : usize, mod_n : usize,
  bnames : ptr(mut WBuf), blens : ptr(mut WBuf), bvregs : ptr(mut WBuf),
  bagg : ptr(mut WBuf), bmem : ptr(mut WBuf), barr : ptr(mut WBuf), bsd : ptr(mut WBuf), bts : ptr(mut WBuf), btn : ptr(mut WBuf),
  taken : ptr(mut WBuf), ptaken : ptr(mut WBuf),
  lexit : ptr(mut WBuf), lcont : ptr(mut WBuf), lbroken : ptr(mut WBuf),
  lkind : ptr(mut WBuf), lres : ptr(mut WBuf), lsd : ptr(mut WBuf), lts : ptr(mut WBuf), ltn : ptr(mut WBuf),
  unch : bool, term : bool,
  failed : bool, fail_c : Construct, fail_w : NyWhy, fail_s : u64,
  span0 : u64,
  ## Slice 3d: the declared spelling of an aggregate RESULT (`rn == 0`: a scalar result or none).
  rs : usize, rn : usize,
  ## The declaration being built — the function a `T(v)` inside it must not re-select as its own
  ## conversion (Types §4.6 Termination, `lower::convert_callee_excl`).
  di : usize,
  ## #1994: the type parameters of the generic whose instance is being built, and the spellings already
  ## written out for it (`ib_sp`). `None` for a plain function.
  gen : Option(ptr(IbGenSub)), syn : ptr(mut WBuf),
  ## #1994: the comptime names a selected `comptime match` arm binds, innermost last (`ib_ct_push`).
  ct : ptr(mut WBuf),
  ## The statements copied with those names written out: (copy, original) pairs (`ib_ct_stmt`).
  ctl : ptr(mut WBuf),
  ## How many `@inline` instances this body is substituted inside (`ib_inline_inst`); 0 for the function
  ## itself. A substituted body does not own the function's `ret`.
  inl : usize,
  ## Slice 26: the view a generic's instance returns is taken as the library's two-word struct, not as a view;
  ## and whether one was taken as a view (`build_one`, `build_inst`).
  vr_struct : bool, vr_seen : bool,
}

## Record reads, copy-then-read (#792: an enum or bool field read straight through `deref(p)` is wrong
## on x86_64 today). Writes copy the whole record back for the same reason.
ib_b_f := fn(bp : ptr(mut IbB)) -> ptr(mut IrFn) { bv : IbB = deref(bp); bv.f }
ib_b_p := fn(bp : ptr(mut IbB)) -> IrProg { bv : IbB = deref(bp); bv.p }
ib_b_src := fn(bp : ptr(mut IbB)) -> ptr(u8) { bv : IbB = deref(bp); bv.src }
ib_b_decls := fn(bp : ptr(mut IbB)) -> ptr(rt::Vec) { bv : IbB = deref(bp); bv.decls }
ib_b_failed := fn(bp : ptr(mut IbB)) -> bool { bv : IbB = deref(bp); bv.failed }
ib_b_unch := fn(bp : ptr(mut IbB)) -> bool { bv : IbB = deref(bp); bv.unch }
ib_b_di := fn(bp : ptr(mut IbB)) -> usize { bv : IbB = deref(bp); bv.di }
ib_b_term := fn(bp : ptr(mut IbB)) -> bool { bv : IbB = deref(bp); bv.term }
ib_b_set_unch := fn(bp : ptr(mut IbB), u : bool) { mut bv : IbB = deref(bp); bv.unch = u; deref(bp) = bv }
ib_b_saw_vr := fn(bp : ptr(mut IbB)) { mut bv : IbB = deref(bp); bv.vr_seen = true; deref(bp) = bv }
ib_b_set_term := fn(bp : ptr(mut IbB), t : bool) { mut bv : IbB = deref(bp); bv.term = t; deref(bp) = bv }

## Refuse the function at construct `c` for reason `w` (spanned `s`, else the function's name). The
## first refusal wins.
ib_refuse := fn(bp : ptr(mut IbB), c : Construct, w : NyWhy, s : Option(u64)) {
  mut bv : IbB = deref(bp)
  if bv.failed { return }
  bv.failed = true
  bv.fail_c = c
  bv.fail_w = w
  bv.fail_s = bv.span0
  match s { Some(x) => { bv.fail_s = x }; None => {} }
  deref(bp) = bv
}
ib_refuse_expr := fn(bp : ptr(mut IbB), e : ptr(Expr), w : NyWhy) {
  c : Construct = expr_construct(e)
  sp : Option(u64) = expr_span(e)
  ib_refuse(bp, c, w, sp)
}
ib_refuse_stmt := fn(bp : ptr(mut IbB), h : ptr(mut Stmt), w : NyWhy) {
  c : Construct = stmt_construct(h)
  sp : Option(u64) = stmt_span(h)
  ib_refuse(bp, c, w, sp)
}
## Refuse the assignment statement `h` for cause `c` (one of the `SAssign…` arms), so the census ranks
## why assignments and declarations are refused instead of one `stmt Assign` label.
ib_refuse_assign := fn(bp : ptr(mut IbB), h : ptr(mut Stmt), c : Construct) {
  sp : Option(u64) = stmt_span(h)
  ib_refuse(bp, c, NyWhy.NwOutside, sp)
}
## A refused expression, as an expression builder's answer.
ib_no := fn(bp : ptr(mut IbB), e : ptr(Expr), w : NyWhy) -> Option(VRegId) {
  ib_refuse_expr(bp, e, w)
  Option(VRegId).None
}
## The same, as an aggregate builder's answer.
ib_no_obj := fn(bp : ptr(mut IbB), e : ptr(Expr), w : NyWhy) -> Option(IbObj) {
  ib_refuse_expr(bp, e, w)
  Option(IbObj).None
}
## Is `e` a call?
ib_is_call := fn(e : ptr(Expr)) -> bool {
  match deref(e) {
    Expr::Call(cs, cl, na, ah) => { true }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::StructLit | Expr::Field
      | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try
      | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef
      | Expr::Bitcast | Expr::Loop => { false }
  }
}
## Refuse at `e` for reason `w`, naming the call cause `c` when `e` is a call (`e`'s own construct
## otherwise), so the census ranks why calls are refused instead of one `expr Call` label.
ib_refuse_call := fn(bp : ptr(mut IbB), e : ptr(Expr), w : NyWhy, c : Construct) {
  if not ib_is_call(e) { ib_refuse_expr(bp, e, w); return }
  sp : Option(u64) = expr_span(e)
  ib_refuse(bp, c, w, sp)
}
## A call refused for cause `c`, as an expression builder's answer.
ib_no_call := fn(bp : ptr(mut IbB), e : ptr(Expr), c : Construct) -> Option(VRegId) {
  ib_refuse_call(bp, e, NyWhy.NwOutside, c)
  Option(VRegId).None
}
## The source offset a checked op carries (V9): its expression's, else the function's name.
ib_span_of := fn(bp : ptr(mut IbB), e : ptr(Expr)) -> usize {
  sp : Option(u64) = expr_span(e)
  bv : IbB = deref(bp)
  match sp { Some(x) => { return usize(x) }; None => {} }
  usize(bv.span0)
}

## ── kernel types (sema's record → IR type) ──

## The kernel type of an integer of `bytes` width and sign `s`, if it is one.
ib_int_ks := fn(bytes : u64, s : Sgn) -> Option(IbKS) {
  if bytes == 1 { return Option(IbKS).Some(IbKS(ty = Kty.KI8, sg = s)) }
  if bytes == 2 { return Option(IbKS).Some(IbKS(ty = Kty.KI16, sg = s)) }
  if bytes == 4 { return Option(IbKS).Some(IbKS(ty = Kty.KI32, sg = s)) }
  if bytes == 8 { return Option(IbKS).Some(IbKS(ty = Kty.KI64, sg = s)) }
  Option(IbKS).None
}
## The kernel type of a recorded value type, when the builder builds values of it: integers and `bool`
## (slice 1), and a pointer as the one-word address it is (slice 2: a pointer crosses a call, a return
## and a binding like any scalar; dereferencing one is a place, slice 3).
ib_vty_ks := fn(t : VTy) -> Option(IbKS) {
  c : VCls = t.cls
  match c {
    VcInt => { ib_int_ks(t.bytes, t.sg) }
    VcBool => { Option(IbKS).Some(IbKS(ty = Kty.KBool, sg = Sgn.SgNone)) }
    VcPtr => { Option(IbKS).Some(IbKS(ty = Kty.KPtr, sg = Sgn.SgNone)) }
    VcFloat => {
      if t.bytes == 4 { return Option(IbKS).Some(IbKS(ty = Kty.KF32, sg = Sgn.SgNone)) }
      if t.bytes == 8 { return Option(IbKS).Some(IbKS(ty = Kty.KF64, sg = Sgn.SgNone)) }
      Option(IbKS).None
    }
    VcAbsent | VcUnknown | VcLit | VcAgg => { Option(IbKS).None }
  }
}
## Why a recorded value type gives no kernel type: a sema gap for the untyped classes, otherwise a type
## the builder does not build yet (a float, an aggregate, an integer wider than 64 bits).
ib_vty_why := fn(t : VTy) -> NyWhy {
  c : VCls = t.cls
  match c {
    VcAbsent => { NyWhy.NwAbsent }; VcUnknown => { NyWhy.NwUnknown }; VcLit => { NyWhy.NwLit }
    VcInt | VcBool | VcPtr | VcFloat | VcAgg => { NyWhy.NwOutside }
  }
}
## The kernel type sema recorded for `e`. Without one the function is refused at `e`, naming sema's gap
## (D6: never a default).
ib_ty := fn(bp : ptr(mut IbB), e : ptr(Expr)) -> Option(IbKS) {
  t : VTy = sty_get_cur(e)
  ko : Option(IbKS) = ib_vty_ks(t)
  match ko { Some(k) => { return ko }; None => {} }
  w : NyWhy = ib_vty_why(t)
  ib_refuse_expr(bp, e, w)
  Option(IbKS).None
}
## The kernel type sema recorded for the binding declared at name offset `ns` (statement `h`).
ib_bind_ty := fn(bp : ptr(mut IbB), h : ptr(mut Stmt), ns : usize) -> Option(IbKS) {
  t : VTy = sty_bind_get_cur(ns)
  ko : Option(IbKS) = ib_vty_ks(t)
  match ko { Some(k) => { return ko }; None => {} }
  w : NyWhy = ib_vty_why(t)
  ib_refuse_stmt(bp, h, w)
  Option(IbKS).None
}
## `ib_bind_ty` for a declaration `h`: a type sema recorded but the builder does not build is refused
## with its assignment cause (a float, or another non-kernel type); a sema gap stays a sema gap, as
## `ib_vty_why` and `nywhy_is_gap` decide it.
ib_decl_ty := fn(bp : ptr(mut IbB), h : ptr(mut Stmt), ns : usize) -> Option(IbKS) {
  t : VTy = sty_bind_get_cur(ns)
  ko : Option(IbKS) = ib_vty_ks(t)
  match ko { Some(k) => { return ko }; None => {} }
  w : NyWhy = ib_vty_why(t)
  if nywhy_is_gap(w) {
    ib_refuse_stmt(bp, h, w)
    return Option(IbKS).None
  }
  c : VCls = t.cls
  match c {
    VcFloat => { ib_refuse_assign(bp, h, Construct.SAssignFloat) }
    VcInt | VcBool | VcPtr | VcAgg | VcAbsent | VcUnknown | VcLit => { ib_refuse_assign(bp, h, Construct.SAssignNoKernel) }
  }
  Option(IbKS).None
}
## The kernel type a declared type NAME `[s, s+n)` denotes, by sema's one table of scalar names.
ib_name_ks := fn(src : ptr(u8), s : usize, n : usize) -> Option(IbKS) {
  t : VTy = sema::sema_vty_scalar(src, s, n)
  ib_vty_ks(t)
}
## The kernel type of a declared type in a signature (slice 5a): a scalar name, or a brand / required
## type over one (`Id := brand(u64)`, `NonZero := @require(p) u64`), or a type alias to either
## (`CheckErr := usize`), which has its underlying type's exact representation (Types §4.4, §8.1;
## Modules §4.1: a type alias is erased) — the value is the underlying value. A chain of brands is
## followed to a bounded depth; a plain alias falls through to `sema_vty_name`, which resolves alias
## and brand chains in one pass.
ib_type_ks := fn(decls : ptr(rt::Vec), src : ptr(u8), s0 : usize, n0 : usize) -> Option(IbKS) {
  ## A function type is one code address (Memory §6.1).
  if ib_spells_fn(src, s0, n0) { return Option(IbKS).Some(IbKS(ty = Kty.KPtr, sg = Sgn.SgNone)) }
  mut s := s0
  mut n := n0
  mut depth : usize = 0
  while depth < 8 {
    ko : Option(IbKS) = ib_name_ks(src, s, n)
    match ko { Some(k) => { return ko }; None => {} }
    bu := lower_layout::brand_underlying(decls, src, s, n)
    if bu.n == 0 {
      ## Not a brand. A type alias (`CheckErr := usize`) whose target is a kernel scalar, or a
      ## brand chain over one, is resolved by `sema_vty_name` (#1864 part 4).
      vt : VTy = sema::sema_vty_name(src, s, n, decls)
      return ib_vty_ks(vt)
    }
    s = bu.s
    n = bu.n
    depth = depth + 1
  }
  Option(IbKS).None
}
## The kernel scalar an element spelled `[s, s+n)` is: a scalar's name, or a brand of a whole word or a
## function type (`ib_type_ks`). A narrower brand keeps the refusal, and so does a
## brand of a float: only `f64` and `f32` by name are elements.
ib_elem_ks := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize) -> Option(IbKS) {
  no : Option(IbKS) = ib_name_ks(src, s, n)
  match no { Some(k) => { return no }; None => {} }
  if fc_is_float(decls, src, s, n) { return Option(IbKS).None }
  to : Option(IbKS) = ib_type_ks(decls, src, s, n)
  match to { Some(k) => { if kty_bytes(k.ty) == 8 { return to } }; None => {} }
  Option(IbKS).None
}
## The three spellings of a byte whose arrays are packed by every x86_64 emitter (#795).
ib_spells_byte := fn(src : ptr(u8), s : usize, n : usize) -> bool {
  nm := str_at((src + s), n)
  nm == "u8" or nm == "i8" or nm == "bits8"
}
ib_vreg_ks := fn(f : ptr(mut IrFn), v : VRegId) -> IbKS {
  t : Kty = vreg_ty(f, usize(v))
  s : Sgn = vreg_sg(f, usize(v))
  IbKS(ty = t, sg = s)
}
ib_ks_eq := fn(x : IbKS, y : IbKS) -> bool { kty_eq(x.ty, y.ty) and sgn_eq(x.sg, y.sg) }
ib_ks_i64 := fn(s : Sgn) -> IbKS { IbKS(ty = Kty.KI64, sg = s) }
ib_bool_ks := fn() -> IbKS { IbKS(ty = Kty.KBool, sg = Sgn.SgNone) }
ib_ks_bits := fn(k : IbKS) -> u64 { kty_bytes(k.ty) * 8 }

## ── small emitters over the builder ──

ib_fresh := fn(bp : ptr(mut IbB), in out a : rt::Arena, k : IbKS) -> VRegId { new_vreg(ib_b_f(bp), a, k.ty, k.sg) }
ib_mov := fn(bp : ptr(mut IbB), in out a : rt::Arena, d : VRegId, x : VRegId) {
  k : IbKS = ib_vreg_ks(ib_b_f(bp), d)
  ox := o_vreg(x)
  on := o_none()
  i := e_bin(ib_b_f(bp), a, Op.OpMov, Mode.MdNone, Sgn.SgNone, k.ty, d, ox, on)
}
ib_konst := fn(bp : ptr(mut IbB), in out a : rt::Arena, k : IbKS, x : i64) -> VRegId {
  d := ib_fresh(bp, a, k)
  i := e_const(ib_b_f(bp), a, k.ty, k.sg, d, x)
  d
}
ib_open_if := fn(bp : ptr(mut IbB), in out a : rt::Arena, c : VRegId) { i := e_if(ib_b_f(bp), a, c) }
ib_plain := fn(bp : ptr(mut IbB), in out a : rt::Arena, o : Op) { i := e_plain(ib_b_f(bp), a, o) }
ib_br := fn(bp : ptr(mut IbB), in out a : rt::Arena, l : LabelId) { on := o_none(); i := e_br(ib_b_f(bp), a, Op.OpBr, on, l) }
## `%d = <o>.<md>.<sg> i64 x, y`, marked proven (V10: a `wrap` the builder proved cannot overflow).
ib_proven := fn(bp : ptr(mut IbB), in out a : rt::Arena, o : Op, k : IbKS, x : VRegId, y : Opnd) -> VRegId {
  d := ib_fresh(bp, a, k)
  mut it := st_mk(o, k.ty, k.sg, Mode.MdNone)
  if op_has_mode(o) { it.md = Mode.MdWrap; it.proven = true }
  set_dst(it, d)
  ox := o_vreg(x)
  set_a(it, ox)
  set_b(it, y)
  i := emit(ib_b_f(bp), a, it)
  d
}
## Widen (or re-sign) `x` to `to` with `ext` — the only way a value changes width or signedness (V4).
ib_ext_to := fn(bp : ptr(mut IbB), in out a : rt::Arena, x : VRegId, to : IbKS) -> VRegId {
  from : IbKS = ib_vreg_ks(ib_b_f(bp), x)
  if ib_ks_eq(from, to) { return x }
  d := ib_fresh(bp, a, to)
  i := e_width(ib_b_f(bp), a, Op.OpExt, from.sg, to.ty, from.ty, d, x)
  d
}
## The value `x` at the type `to` sema gave its position (a binding, an argument, a result, a `break`
## or an arm value). An integer narrower than `to` that sema accepted there loses no value: it is
## widened by `ext` (same signedness, or unsigned into signed). Same-width integers that differ only
## in signedness are re-signed through `ext` (the bits are the same).  Any other mismatch is sema's
## two records disagreeing, and the function is refused at `at`.
ib_coerce := fn(bp : ptr(mut IbB), in out a : rt::Arena, x : VRegId, to : IbKS, at : ptr(Expr)) -> Option(VRegId) {
  from : IbKS = ib_vreg_ks(ib_b_f(bp), x)
  if ib_ks_eq(from, to) { return Option(VRegId).Some(x) }
  if kty_is_int(from.ty) and kty_is_int(to.ty) {
    widens := kty_bytes(from.ty) < kty_bytes(to.ty)
      and (sgn_eq(from.sg, to.sg) or sgn_eq(from.sg, Sgn.SgU))
    ## Same width, different sign: re-sign (the bits are identical at the same width).
    resigns := kty_eq(from.ty, to.ty)
    if widens or resigns { w := ib_ext_to(bp, a, x, to); return Option(VRegId).Some(w) }
  }
  ## `f32` into `f64` holds every value (Types §4.2, the widening class).
  if kty_eq(from.ty, Kty.KF32) and kty_eq(to.ty, Kty.KF64) {
    wd := ib_fresh(bp, a, to)
    i := e_width(ib_b_f(bp), a, Op.OpFExt, Sgn.SgNone, to.ty, from.ty, wd, x)
    return Option(VRegId).Some(wd)
  }
  ib_no(bp, at, NyWhy.NwDisagree)
}
## Narrow the 64-bit `x` to `to`: `fit` (traps `tk` when it does not fit) in a checked scope, `ext`
## (wraps) inside `unchecked` (§3.2 canonical form; V3).
ib_narrow_to := fn(bp : ptr(mut IbB), in out a : rt::Arena, x : VRegId, to : IbKS, tk : TrapKind, span : usize) -> VRegId {
  from : IbKS = ib_vreg_ks(ib_b_f(bp), x)
  if ib_ks_eq(from, to) { return x }
  if ib_b_unch(bp) { return ib_wrap_to(bp, a, x, to) }
  d := ib_fresh(bp, a, to)
  mut it := st_mk(Op.OpFit, to.ty, from.sg, Mode.MdNone)
  it.from = from.ty
  set_dst(it, d)
  ox := o_vreg(x)
  set_a(it, ox)
  it.tk = tk
  set_span(it, span)
  i2 := emit(ib_b_f(bp), a, it)
  d
}
## Wrap the 64-bit `x` to `to` with `ext`, in any scope: for an operation whose result keeps only the
## type's low bits by definition (a shift, a rotation, a bitwise op), never an overflow.
ib_wrap_to := fn(bp : ptr(mut IbB), in out a : rt::Arena, x : VRegId, to : IbKS) -> VRegId {
  from : IbKS = ib_vreg_ks(ib_b_f(bp), x)
  if ib_ks_eq(from, to) { return x }
  d := ib_fresh(bp, a, to)
  i := e_width(ib_b_f(bp), a, Op.OpExt, from.sg, to.ty, from.ty, d, x)
  d
}

## ── bindings (one vreg per binding; shadowing never shares one, §3.3) ──

## What a name is bound to: a scalar's vreg with the type span it was declared with (0/0 when none:
## a pointer's pointee is read from it, slice 3b); a struct local's frame object with its struct
## declaration and type name span (slice 3a); an address-taken scalar local's frame object with its
## declaration's name offset (sema's binding record, slice 3b); a fixed array local's frame object
## with its `[T; N]` annotation span (slice 3c); or nothing.
## `BdRef`: a struct VALUE held by reference — an aggregate parameter, whose address the caller passed
## (docs/ir.md §3.7: the address of a caller-owned copy; slice 3d). Its fields are places through that
## pointer, exactly like `deref(p).f`; the value itself is never read or written whole here.
## `BdArrI`: an UNANNOTATED fixed array local (`t := [u8(1), u8(2)]`, #1622) — its frame object, its
## length `N` and the element type span its literal's conversions spell (it has no `[T; N]` span).
## `BdArrRef`: a fixed-array PARAMETER `xs : [T; N]` (#1626): the `ptr` vreg holding the address the
## caller passed, the length `N`, and the element type span `T` (`ast::Param` keeps only those two).
## `BdMemRef`: a scalar `out` / `in out` PARAMETER (#1962): the `ptr` vreg holding the address of the
## caller's place, and the parameter's name offset (sema's record of its type, as for `BdMem`). The name
## IS that place (Functions §2.1, §4.1): every read is a `load` through the pointer and every write a
## `store` through it, at the moment the source makes it, so a write is the caller's at once and a write
## the place takes through another name (a second parameter, a module global) is seen by the next read
## (Memory §5.7). No copy is kept in a vreg.
IbBind := enum { BdNone, BdVal(VRegId, usize, usize), BdAgg(FrameId, usize, usize, usize), BdMem(FrameId, usize), BdArr(FrameId, usize, usize), BdRef(VRegId, usize, usize, usize), BdView(FrameId, usize, usize), BdArrI(FrameId, usize, usize, usize), BdArrRef(VRegId, usize, usize, usize), BdStr(FrameId), BdMemRef(VRegId, usize) }

## The `barr` codes (`IbB`): written by `ib_bind_*` and read back by `ib_lookup` only; 0 is "not an array".
IB_BARR_ARR : usize = 1
IB_BARR_VIEW : usize = 2
IB_BARR_ARR_INF : usize = 3
IB_BARR_ARR_REF : usize = 4
IB_BARR_STR : usize = 5
## The `bmem` codes (`IbB`): written by `ib_bind_mem` / `ib_bind_mem_ref` and read back by `ib_lookup`
## only; 0 is "not in memory".
IB_BMEM_FRAME : usize = 1
IB_BMEM_REF : usize = 2

ib_bind_push := fn(bp : ptr(mut IbB), in out a : rt::Arena, s : usize, n : usize, w : usize, agg : usize, mem : usize, arr : usize, sd : usize, ts : usize, tn : usize) {
  bv : IbB = deref(bp)
  k1 := wb_push(bv.bnames, a, s)
  k2 := wb_push(bv.blens, a, n)
  k3 := wb_push(bv.bvregs, a, w)
  k4 := wb_push(bv.bagg, a, agg)
  k8 := wb_push(bv.bmem, a, mem)
  k9 := wb_push(bv.barr, a, arr)
  k5 := wb_push(bv.bsd, a, sd)
  k6 := wb_push(bv.bts, a, ts)
  k7 := wb_push(bv.btn, a, tn)
}
ib_bind := fn(bp : ptr(mut IbB), in out a : rt::Arena, s : usize, n : usize, v : VRegId) {
  ib_bind_push(bp, a, s, n, usize(v), 0, 0, 0, 0, 0, 0)
}
## Bind `[s, s+n)` to the vreg `v` of a scalar declared with the type spelled `[ts, ts+tn)`.
ib_bind_typed := fn(bp : ptr(mut IbB), in out a : rt::Arena, s : usize, n : usize, v : VRegId, ts : usize, tn : usize) {
  ib_bind_push(bp, a, s, n, usize(v), 0, 0, 0, 0, ts, tn)
}
## Bind `[s, s+n)` to `v` when no annotation spells the binding's type: a pattern binding (`Some(p)`) or
## `p := e`. A POINTER keeps the type sema recorded for the binding (`sty_bind_spell_get_cur`, D6), when
## that text means the same declarations here (`ib_spell_here`), so a place through it (`deref(p).f`,
## `deref(p) = v`) is the one an annotated `p : ptr(T)` gives; inside an instance, as the instance reads it
## (`ib_sp`). Any other value stays untyped.
ib_bind_recorded := fn(bp : ptr(mut IbB), in out a : rt::Arena, s : usize, n : usize, v : VRegId) {
  if kty_is_ptr(vreg_ty(ib_b_f(bp), usize(v))) {
    rp : IbRecPt = ib_spell_here(bp, ir::sty_bind_spell_get_cur(s))
    match rp {
      RpType(rs) => {
        wo : Option(IbSpan) = ib_sp(bp, a, rs.s, rs.n)
        match wo { Some(w) => { ib_bind_typed(bp, a, s, n, v, w.s, w.n); return }; None => {} }
      }
      RpForeign => {}
      RpNone => {}
    }
  }
  ib_bind(bp, a, s, n, v)
}
## Bind `[s, s+n)` to the struct value whose address is in the `ptr` vreg `v` (an aggregate parameter,
## slice 3d), of struct type `st`.
ib_bind_ref := fn(bp : ptr(mut IbB), in out a : rt::Arena, s : usize, n : usize, v : VRegId, st : IbSt) {
  ib_bind_push(bp, a, s, n, usize(v), 2, 0, 0, st.di, st.s, st.n)
}
## Bind `[s, s+n)` to the struct local in frame object `fr`, of struct type `st`.
ib_bind_agg := fn(bp : ptr(mut IbB), in out a : rt::Arena, s : usize, n : usize, fr : FrameId, st : IbSt) {
  ib_bind_push(bp, a, s, n, usize(fr), 1, 0, 0, st.di, st.s, st.n)
}
## Bind `[s, s+n)` (declared at name offset `ns`) to the address-taken scalar in frame object `fr`.
ib_bind_mem := fn(bp : ptr(mut IbB), in out a : rt::Arena, s : usize, n : usize, fr : FrameId, ns : usize) {
  ib_bind_push(bp, a, s, n, usize(fr), 0, IB_BMEM_FRAME, 0, ns, 0, 0)
}
## Bind `[s, s+n)` (declared at name offset `ns`) to the caller's scalar place whose address is in the
## `ptr` vreg `v` (a scalar `out` / `in out` parameter, #1962).
ib_bind_mem_ref := fn(bp : ptr(mut IbB), in out a : rt::Arena, s : usize, n : usize, v : VRegId, ns : usize) {
  ib_bind_push(bp, a, s, n, usize(v), 0, IB_BMEM_REF, 0, ns, 0, 0)
}
## Bind `[s, s+n)` to the fixed array local in frame object `fr`, annotated `[ts, ts+tn)`.
ib_bind_arr := fn(bp : ptr(mut IbB), in out a : rt::Arena, s : usize, n : usize, fr : FrameId, ts : usize, tn : usize) {
  ib_bind_push(bp, a, s, n, usize(fr), 0, 0, IB_BARR_ARR, 0, ts, tn)
}
## Bind `[s, s+n)` to the slice view local in frame object `fr`, of element type `[es, es+en)` (#1576).
ib_bind_view := fn(bp : ptr(mut IbB), in out a : rt::Arena, s : usize, n : usize, fr : FrameId, es : usize, en : usize) {
  ib_bind_push(bp, a, s, n, usize(fr), 0, 0, IB_BARR_VIEW, 0, es, en)
}
## Bind `[s, s+n)` to the `str` view local in frame object `fr` (#1576): a view of `u8` (Types §7).
ib_bind_str := fn(bp : ptr(mut IbB), in out a : rt::Arena, s : usize, n : usize, fr : FrameId) {
  ib_bind_push(bp, a, s, n, usize(fr), 0, 0, IB_BARR_STR, 0, 0, 0)
}
## Bind `[s, s+n)` to the UNANNOTATED fixed array local in frame object `fr` (#1622): `len` elements of
## the kernel scalar spelled `[es, es+en)`, the type its literal's conversions name (`ib_arr_lit_elem`).
ib_bind_arr_inf := fn(bp : ptr(mut IbB), in out a : rt::Arena, s : usize, n : usize, fr : FrameId, len : usize, es : usize, en : usize) {
  ib_bind_push(bp, a, s, n, usize(fr), 0, 0, IB_BARR_ARR_INF, len, es, en)
}
## Bind `[s, s+n)` to the fixed-array parameter whose address is in the `ptr` vreg `v`: `len` elements
## of the type spelled `[es, es+en)`.
ib_bind_arr_ref := fn(bp : ptr(mut IbB), in out a : rt::Arena, s : usize, n : usize, v : VRegId, len : usize, es : usize, en : usize) {
  ib_bind_push(bp, a, s, n, usize(v), 0, 0, IB_BARR_ARR_REF, len, es, en)
}
## The innermost binding of the name `[s, s+n)`.
ib_lookup := fn(bp : ptr(mut IbB), s : usize, n : usize) -> IbBind {
  bv : IbB = deref(bp)
  mut i := wb_len(bv.bnames)
  while i > 0 {
    i = i - 1
    if wb_get(bv.blens, i) == n and streq(bv.src, wb_get(bv.bnames, i), n, s, n) {
      w := wb_get(bv.bvregs, i)
      if wb_get(bv.bagg, i) == 1 { return IbBind.BdAgg(FrameId(w), wb_get(bv.bsd, i), wb_get(bv.bts, i), wb_get(bv.btn, i)) }
      if wb_get(bv.bagg, i) == 2 { return IbBind.BdRef(VRegId(w), wb_get(bv.bsd, i), wb_get(bv.bts, i), wb_get(bv.btn, i)) }
      if wb_get(bv.bmem, i) == IB_BMEM_FRAME { return IbBind.BdMem(FrameId(w), wb_get(bv.bsd, i)) }
      if wb_get(bv.bmem, i) == IB_BMEM_REF { return IbBind.BdMemRef(VRegId(w), wb_get(bv.bsd, i)) }
      if wb_get(bv.barr, i) == IB_BARR_ARR { return IbBind.BdArr(FrameId(w), wb_get(bv.bts, i), wb_get(bv.btn, i)) }
      if wb_get(bv.barr, i) == IB_BARR_ARR_INF { return IbBind.BdArrI(FrameId(w), wb_get(bv.bsd, i), wb_get(bv.bts, i), wb_get(bv.btn, i)) }
      if wb_get(bv.barr, i) == IB_BARR_VIEW { return IbBind.BdView(FrameId(w), wb_get(bv.bts, i), wb_get(bv.btn, i)) }
      if wb_get(bv.barr, i) == IB_BARR_STR { return IbBind.BdStr(FrameId(w)) }
      if wb_get(bv.barr, i) == IB_BARR_ARR_REF { return IbBind.BdArrRef(VRegId(w), wb_get(bv.bsd, i), wb_get(bv.bts, i), wb_get(bv.btn, i)) }
      return IbBind.BdVal(VRegId(w), wb_get(bv.bts, i), wb_get(bv.btn, i))
    }
  }
  IbBind.BdNone
}
## Drop the bindings made since the scope that recorded `mark` opened.
ib_wb_cut := fn(w : ptr(mut WBuf), n : usize) { if n < wb_len(w) { deref(w).len = n } }
ib_scope_mark := fn(bp : ptr(mut IbB)) -> usize { bv : IbB = deref(bp); wb_len(bv.bnames) }
ib_scope_drop := fn(bp : ptr(mut IbB), mark : usize) {
  bv : IbB = deref(bp)
  ib_wb_cut(bv.bnames, mark)
  ib_wb_cut(bv.blens, mark)
  ib_wb_cut(bv.bvregs, mark)
  ib_wb_cut(bv.bagg, mark)
  ib_wb_cut(bv.bmem, mark)
  ib_wb_cut(bv.barr, mark)
  ib_wb_cut(bv.bsd, mark)
  ib_wb_cut(bv.bts, mark)
  ib_wb_cut(bv.btn, mark)
}

## ── the loop stack ──

## What the `break`s of a loop deliver (Control Flow §7.2): nothing (a statement loop), a scalar into a
## vreg, or — written whole by each `break` before it leaves — an aggregate into a frame object (its
## declaration and type name span, as `BdAgg`), or a view's `{ptr, len}` pair into one (its element's
## name span, as `BdView`; `LrStr` a `str`).
IbLoopRes := enum { LrNone, LrVal(VRegId), LrAgg(FrameId, usize, usize, usize), LrView(FrameId, usize, usize), LrStr(FrameId) }
IB_LRES_NONE : usize = 0
IB_LRES_VAL : usize = 1
IB_LRES_AGG : usize = 2
IB_LRES_VIEW : usize = 3
IB_LRES_STR : usize = 4
ib_loop_push := fn(bp : ptr(mut IbB), in out a : rt::Arena, exit : LabelId, cont : LabelId, res : IbLoopRes) {
  bv : IbB = deref(bp)
  k1 := wb_push(bv.lexit, a, usize(exit))
  k2 := wb_push(bv.lcont, a, usize(cont))
  k3 := wb_push(bv.lbroken, a, 0)
  match res {
    LrNone => { ib_loop_push_res(bp, a, IB_LRES_NONE, 0, 0, 0, 0) }
    LrVal(r) => { ib_loop_push_res(bp, a, IB_LRES_VAL, usize(r), 0, 0, 0) }
    LrAgg(fr, sd, ts, tn) => { ib_loop_push_res(bp, a, IB_LRES_AGG, usize(fr), sd, ts, tn) }
    LrView(vf, es, en) => { ib_loop_push_res(bp, a, IB_LRES_VIEW, usize(vf), 0, es, en) }
    LrStr(sf) => { ib_loop_push_res(bp, a, IB_LRES_STR, usize(sf), 0, 0, 0) }
  }
}
ib_loop_push_res := fn(bp : ptr(mut IbB), in out a : rt::Arena, kind : usize, r : usize, sd : usize, ts : usize, tn : usize) {
  bv : IbB = deref(bp)
  k1 := wb_push(bv.lkind, a, kind)
  k2 := wb_push(bv.lres, a, r)
  k3 := wb_push(bv.lsd, a, sd)
  k4 := wb_push(bv.lts, a, ts)
  k5 := wb_push(bv.ltn, a, tn)
}
## Pop the innermost loop; answers whether a `break` left it.
ib_loop_pop := fn(bp : ptr(mut IbB)) -> bool {
  bv : IbB = deref(bp)
  n := wb_len(bv.lexit) - 1
  broken := wb_get(bv.lbroken, n) == 1
  ib_wb_cut(bv.lexit, n)
  ib_wb_cut(bv.lcont, n)
  ib_wb_cut(bv.lkind, n)
  ib_wb_cut(bv.lres, n)
  ib_wb_cut(bv.lsd, n)
  ib_wb_cut(bv.lts, n)
  ib_wb_cut(bv.ltn, n)
  ib_wb_cut(bv.lbroken, n)
  broken
}
## The loop `depth` levels out (0 = innermost) — its index in the stack, when it exists.
ib_loop_at := fn(bp : ptr(mut IbB), depth : usize) -> Option(u64) {
  bv : IbB = deref(bp)
  n := wb_len(bv.lexit)
  if depth >= n { return Option(u64).None }
  Option(u64).Some(u64(n - 1 - depth))
}
## What the `break`s of loop `ix` deliver.
ib_loop_res := fn(bp : ptr(mut IbB), ix : usize) -> IbLoopRes {
  bv : IbB = deref(bp)
  k := wb_get(bv.lkind, ix)
  r := wb_get(bv.lres, ix)
  if k == IB_LRES_VAL { return IbLoopRes.LrVal(VRegId(r)) }
  if k == IB_LRES_AGG { return IbLoopRes.LrAgg(FrameId(r), wb_get(bv.lsd, ix), wb_get(bv.lts, ix), wb_get(bv.ltn, ix)) }
  if k == IB_LRES_VIEW { return IbLoopRes.LrView(FrameId(r), wb_get(bv.lts, ix), wb_get(bv.ltn, ix)) }
  if k == IB_LRES_STR { return IbLoopRes.LrStr(FrameId(r)) }
  IbLoopRes.LrNone
}
ib_loop_exit := fn(bp : ptr(mut IbB), ix : usize) -> LabelId { bv : IbB = deref(bp); LabelId(wb_get(bv.lexit, ix)) }
ib_loop_cont := fn(bp : ptr(mut IbB), ix : usize) -> LabelId { bv : IbB = deref(bp); LabelId(wb_get(bv.lcont, ix)) }
ib_loop_mark_broken := fn(bp : ptr(mut IbB), in out a : rt::Arena, ix : usize) {
  bv : IbB = deref(bp)
  w : WBuf = deref(bv.lbroken)
  deref(word_at(w.data, ix)) = 1
}

## ── expressions ──

## Build `e` and answer the vreg holding its value; `None` once the function is refused.
ib_bx := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr)) -> Option(VRegId) {
  if ib_b_failed(bp) { return Option(VRegId).None }
  match deref(e) {
    Expr::Num(v, s, n) => { return ib_bx_num(bp, a, e, v) }
    Expr::BoolLit(v) => { bk := ib_konst(bp, a, ib_bool_ks(), v); return Option(VRegId).Some(bk) }
    Expr::Var(s, n) => { return ib_bx_var(bp, a, e, s, n) }
    Expr::Bin(op, l, r) => { return ib_bx_bin(bp, a, e, op, l, r) }
    Expr::If(c, t, x) => { return ib_bx_if(bp, a, e, c, t, x) }
    Expr::Unchecked(inner) => {
      ou := ib_b_unch(bp)
      it := inst0(Op.OpUnch)
      k := emit(ib_b_f(bp), a, it)
      ib_b_set_unch(bp, true)
      v : Option(VRegId) = ib_bx(bp, a, inner)
      ib_b_set_unch(bp, ou)
      ib_plain(bp, a, Op.OpEnd)
      return v
    }
    Expr::Call(cs, cl, na, ah) => { return ib_bx_callv(bp, a, e, cs, cl, na, ah) }
    Expr::Loop(body) => { return ib_bx_value_loop(bp, a, e, body) }
    Expr::Bitcast(inner, ts, tl) => { return ib_bx_bitcast(bp, a, e, inner, ts, tl) }
    Expr::Field(b, fs, fl) => { return ib_bx_field(bp, a, e, b, fs, fl) }
    Expr::Index(b, ix) => { return ib_bx_index(bp, a, e, b, ix) }
    Expr::Deref(pe) => { return ib_bx_deref(bp, a, e, pe) }
    Expr::AddrOf(pl) => { return ib_bx_addr_of(bp, a, e, pl) }
    Expr::Match(scr, arms) => { return ib_bx_match(bp, a, e, scr, arms) }
    Expr::Try(inner) => { return ib_bx_try(bp, a, e, inner) }
    Expr::FloatLit(s, n) => { return ib_bx_float_lit(bp, a, e, s, n) }
    Expr::StructLit | Expr::EnumLit | Expr::StrLit
      | Expr::ArrayLit | Expr::Slice | Expr::CompField | Expr::Lambda
      | Expr::FnRef => { ib_refuse_expr(bp, e, NyWhy.NwOutside) }
  }
  Option(VRegId).None
}

## `B(v)` for a brand or required type `B` over the scalar `U` (slice 5a, Types §4.4 / §8.1): `v` at `U`
## (assignable to the immediate underlying type — a value of another brand is not), then, for
## `B := @require(pred) U`, the explicit gate: `pred(v)` is called and a false answer traps `require`.
## The value is `v` itself — a brand has its underlying type's exact representation. A brand over a
## brand, or a predicate that is not one `U` parameter returning `bool`, stays `NotYet`.
ib_bx_brand_ctor := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), cs : usize, cl : usize, us : usize, un : usize, ah : Option(ptr(mut Arg))) -> Option(VRegId) {
  bv : IbB = deref(bp)
  uko : Option(IbKS) = ib_name_ks(bv.src, us, un)
  mut uk : IbKS = IbKS(ty = Kty.KNone, sg = Sgn.SgNone)
  match uko { Some(k) => { uk = k }; None => { return ib_no_call(bp, e, Construct.ECallBrand) } }
  ke := ib_ty(bp, e)?
  if not ib_ks_eq(ke, uk) {
    ## Same width, sign only: re-sign the brand's underlying to match sema.
    if not (kty_eq(ke.ty, uk.ty) and kty_is_int(ke.ty)) { return ib_no(bp, e, NyWhy.NwDisagree) }
    uk = ke
  }
  mut ae : Option(ptr(Expr)) = Option(ptr(Expr)).None
  match ah { Some(gq) => { ga := deref(arg_p(gq)); ae = Option(ptr(Expr)).Some(ga.e) }; None => {} }
  match ae {
    Some(x) => {
      v := ib_value_at(bp, a, x, uk)?
      ps := lower_layout::require_pred(bv.decls, bv.src, cs, cl)
      if ps.n == 0 { return Option(VRegId).Some(v) }
      ## §8.1: an `unchecked` grant REMOVES the check at the site. Under `unchecked` the gate is not
      ## emitted AT ALL — neither the trap nor the predicate call, since a removed check must not still
      ## run its predicate (a predicate is not promised pure). The mode is the builder's `unch` flag,
      ## set by the `Expr::Unchecked` arm of `ib_bx` above, so this reads the same mode the arithmetic
      ## guards already read — which is what S-B1/CG-13 means by "the guard is a property of the
      ## checked operation (op + operand type + mode)". Before this the gate was emitted unconditionally
      ## and `unchecked { NonZero(0) }` trapped `require` on aarch64, riscv64 and wasm while x86_64
      ## answered 42 (#1007).
      if ib_b_unch(bp) { return Option(VRegId).Some(v) }
      if not ib_require_gate(bp, a, e, ps.s, ps.n, v, uk) { return Option(VRegId).None }
      return Option(VRegId).Some(v)
    }
    None => {}
  }
  ib_no_call(bp, e, Construct.ECallBrand)
}
## The `@require` gate on `v`: `%ok = call pred(v)`, `trap_if not %ok require`. The predicate must be
## the one non-generic function of that name, of one immediate parameter of `v`'s type, returning `bool`.
ib_require_gate := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), ps : usize, pn : usize, v : VRegId, uk : IbKS) -> bool {
  bv : IbB = deref(bp)
  pdo : Option(u64) = ib_callee_decl(bp, a, ps, pn)
  match pdo {
    Some(pdi) => {
      d : Decl = deref(ib_decl_ptr(bv.decls, usize(pdi)))
      rko : Option(IbKS) = ib_name_ks(bv.src, d.ret_ts, d.ret_tl)
      mut rok := false
      match rko { Some(rk) => { rok = kty_is_bool(rk.ty) }; None => {} }
      if d.arity != 1 or not rok or lower::extern_symbol(bv.src, d.name_start, d.name_len).n != 0 { ib_refuse_call(bp, e, NyWhy.NwOutside, Construct.ECallRequire); return false }
      mut pok := false
      match d.params_head {
        Some(pq) => {
          pm := deref(param_p(pq))
          pko : Option(IbKS) = ib_name_ks(bv.src, pm.ts, pm.tl)
          match pko { Some(pk) => { pok = pm.pmode == 0 and ib_ks_eq(pk, uk) }; None => {} }
        }
        None => {}
      }
      if not pok { ib_refuse_call(bp, e, NyWhy.NwOutside, Construct.ECallRequire); return false }
      f := ib_b_f(bp)
      mut it := inst0(Op.OpCall)
      dnm := str_at((bv.src + d.name_start), d.name_len)
      sym := prog_sym(ib_b_p(bp), a, usize(pdi), dnm.ptr, dnm.len)
      ocallee := o_sym(sym)
      set_a(it, ocallee)
      slot := pool_push(f, a, usize(v))
      it.pool = slot
      it.n = 1
      ok := ib_fresh(bp, a, ib_bool_ks())
      set_dst(it, ok)
      i1 := emit(f, a, it)
      bad := ib_eq_const(bp, a, ok, 0)
      i2 := e_trap_if(f, a, bad, TrapKind.TkRequire, ib_span_of(bp, e), true)
      return true
    }
    None => {}
  }
  ib_refuse_call(bp, e, NyWhy.NwOutside, Construct.ECallRequire)
  false
}
## A call in value position: it must have a result.
ib_bx_callv := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), cs : usize, cl : usize, na : usize, ah : Option(ptr(mut Arg))) -> Option(VRegId) {
  co : CallOut = ib_call(bp, a, e, cs, cl, na, ah)
  match co {
    CoValue(v) => { Option(VRegId).Some(v) }
    CoVoid => {
      ## A noreturn call (`panic`) sets `term`; the value is dead and no live code reads it (D2).
      if ib_b_term(bp) { Option(VRegId).None } else { ib_no(bp, e, NyWhy.NwDisagree) }
    }
    CoRefused => { Option(VRegId).None }
    CoAgg(rf) => { ib_no_call(bp, e, Construct.ECallAggValue) }
  }
}

## A literal takes the type its context gave it (sema's record). One no context typed is refused
## (§3.8.4: never a default). A source literal is never negative; a negative one is a parser desugar
## (`~x` is `x ^ -1`) and takes its canonical form at the type. A source literal the type cannot hold
## is refused as a sema gap rather than wrapped (it can only arise inside a literal-only expression
## `ib_lit_fold` could not fold, or a bitwise one whose value its type cannot hold, `ib_bx_bits`).
ib_bx_num := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), v : i64) -> Option(VRegId) {
  k := ib_ty(bp, e)?
  if kty_is_float(k.ty) { return ib_float_int(bp, a, e, k) }
  cv := ib_canon(v, k)
  if v >= 0 and cv != v { return ib_no(bp, e, NyWhy.NwLit) }
  d := ib_konst(bp, a, k, cv)
  Option(VRegId).Some(d)
}

## The exact value of a literal-only integer constant expression, when it and every step of it fit
## `i64` (a comptime number is exact, Types §2.3; a value this cannot represent is not folded, and its
## literals are then built at their own types, where `ib_bx_num` refuses one that does not fit). Every
## step gives the answer of the SIGNED run-time operator, whatever the context type (Comptime §1.1,
## CT-16): an unsigned context does not make `0 - 8` in `a : u64 = (0 - 8) & 255` an unsigned
## subtraction, so the tree folds to 248 instead of being built at `u64`, where `0 - 8` traps (#2058).
ib_lit_fold := fn(bp : ptr(mut IbB), e : ptr(Expr)) -> Option(i64) { ib_lit_fold_in(bp, e, false) }
## `in_tree` is whether `e` is an operand of an enclosing folded step. Only there is a negative `Num`
## folded: a written `-N` (its span opens with the `-`, #602) and the `~x` desugar's all-ones word
## (`x ^ -1`, no span) are exact negative numbers. A negative `Num` spelled in digits is a literal above
## `i64`'s range carried as its `u64` pattern (`ib_u64_pattern_lit`), which this exact fold cannot
## represent, so it is never folded. A bare negative `Num` at the top is left to `ib_bx_num` and its
## callers, which give it its type as before; `ib_value_at`, whose position types it, passes `true`.
ib_lit_fold_in := fn(bp : ptr(mut IbB), e : ptr(Expr), in_tree : bool) -> Option(i64) {
  match deref(e) {
    Expr::Num(v, s, n) => {
      if v >= 0 { return Option(i64).Some(v) }
      if not in_tree { return Option(i64).None }
      if n == 0 { return Option(i64).Some(v) }
      c := bytes(str_at((ib_b_src(bp) + s), 1))[0]
      if c == 45 { return Option(i64).Some(v) }
      Option(i64).None
    }
    Expr::Bin(op, l, r) => {
      bo : Option(AstBin) = ib_bin_of(op)
      match bo {
        Some(b) => {
          lo : Option(i64) = ib_lit_fold_in(bp, l, true)
          ro : Option(i64) = ib_lit_fold_in(bp, r, true)
          match lo {
            Some(x) => { match ro { Some(y) => { ib_lit_step(b, x, y) }; None => { Option(i64).None } } }
            None => { Option(i64).None }
          }
        }
        None => { Option(i64).None }
      }
    }
    ## `unchecked` does not change the VALUE, only the guard around it — the same reading sema's shape
    ## rule takes (`sema_vty_shape`: `Unchecked(inner) => child(inner)`) and `sema_vty_push` follows.
    ## Without this arm a literal-only expression inside `unchecked` never folds: in a struct-literal
    ## field position (`S(k1 = unchecked (10 | 0))`) the fold returned None, the walk descended into the
    ## block and asked each `Num` its OWN type — which is `VcLit`, no context having reached it — and the
    ## function was refused as `sema-gap literal` and fell back to the legacy emitter, which carries its
    ## own silent wrong value (#967; progen seeds 2074802946 and 2074803225, #966).
    Expr::Unchecked(inner) => { ib_lit_fold_in(bp, inner, in_tree) }
    Expr::BoolLit | Expr::Var | Expr::If | Expr::Match | Expr::StructLit | Expr::Field | Expr::EnumLit | Expr::AddrOf
      | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice
      | Expr::CompField | Expr::Lambda | Expr::FnRef | Expr::Call | Expr::Bitcast | Expr::Loop => { Option(i64).None }
  }
}
## The bit pattern of a SOURCE literal above `i64`'s range: a `Num` whose word is negative and whose
## span is the literal's digits. The parser's other negative `Num`s are told apart by their spans — a
## folded `-N` spans its `-`, the `~x` desugar's all-ones word spans nothing — and answer `None`.
ib_u64_pattern_lit := fn(bp : ptr(mut IbB), e : ptr(Expr)) -> Option(i64) {
  match deref(e) {
    Expr::Num(v, s, n) => {
      if v >= 0 or n == 0 { return Option(i64).None }
      c := bytes(str_at((ib_b_src(bp) + s), 1))[0]
      if c >= 48 and c <= 57 { return Option(i64).Some(v) }
    }
    Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::StructLit | Expr::Field | Expr::EnumLit
      | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try | Expr::FloatLit
      | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Call | Expr::Bitcast
      | Expr::Loop => {}
  }
  Option(i64).None
}
## The value of an integer literal node that `i64` holds; `None` for one above it, whose word reads negative.
ib_num_signed := fn(bp : ptr(mut IbB), e : ptr(Expr)) -> Option(i64) {
  po : Option(i64) = ib_u64_pattern_lit(bp, e)
  match po { Some(x) => { Option(i64).None }; None => { ib_num_value(e) } }
}
## One exact arithmetic or bitwise step over `i64`, when the result fits; any other operator is not
## folded.
IB_I64_MAX : i64 = 9223372036854775807
IB_I64_MIN : i64 = 0 - 9223372036854775807 - 1
IB_MUL_SAFE : i64 = 3037000499
ib_lit_step := fn(b : AstBin, x : i64, y : i64) -> Option(i64) {
  match b {
    BAdd => {
      if (y > 0 and x > IB_I64_MAX - y) or (y < 0 and x < IB_I64_MIN - y) { return Option(i64).None }
      Option(i64).Some(x + y)
    }
    BSub => {
      if (y < 0 and x > IB_I64_MAX + y) or (y > 0 and x < IB_I64_MIN + y) { return Option(i64).None }
      Option(i64).Some(x - y)
    }
    BMul => {
      ## Both factors within ±floor(sqrt(2^63 - 1)): the product cannot overflow. Larger ones are not folded.
      if x > IB_MUL_SAFE or x < 0 - IB_MUL_SAFE or y > IB_MUL_SAFE or y < 0 - IB_MUL_SAFE { return Option(i64).None }
      Option(i64).Some(x * y)
    }
    ## `/` truncates toward zero and `%` takes the dividend's sign: the signed run-time operators, which
    ## `i64`'s own `/` and `%` are (Comptime §1.1, CT-16: `-7 / 2` is -3, `-7 % 2` is -1, `7 / -2` is -3).
    ## A zero divisor has no exact result and is not folded: the operation is built as written, and its
    ## comptime diagnostic is sema's (CT-12). `MIN / -1` is 2^63, which `i64` cannot represent, so it is
    ## not folded either; `MIN % -1` is exactly 0, answered without the division that would trap.
    BDiv => {
      if y == 0 or (x == IB_I64_MIN and y == 0 - 1) { return Option(i64).None }
      Option(i64).Some(x / y)
    }
    BRem => {
      if y == 0 { return Option(i64).None }
      if y == 0 - 1 { return Option(i64).Some(0) }
      Option(i64).Some(x % y)
    }
    ## Bitwise over two constants is EXACT in i64 — no overflow is possible, so no guard is needed; each
    ## caller decides whether its type holds the result (`ib_fold_fits`). `i64`'s two's complement is the
    ## unbounded two's complement for every value it holds, so a negative operand folds as CT-16 reads
    ## it (`-8 & 255` is 248, `~7` = `7 ^ -1` is -8, `-1 ^ 5` is -6). They were not folded, so
    ## `unchecked (10 | 0)` in a struct-literal field never folded and the function fell back to legacy
    ## (#966 pg5; see `ib_lit_fold`'s `Unchecked` arm).
    BBand => { Option(i64).Some(x & y) }
    BBor => { Option(i64).Some(x | y) }
    BBxor => { Option(i64).Some(x ^ y) }
    BEq | BNe | BLt | BGt | BLe | BGe | BAnd | BOr | BNot => { Option(i64).None }
  }
}
## Does type `k` hold the exact value `v` of a FOLDED literal-only expression? A negative `v` fits only
## a signed `k`, at 64 bits too. Not `ib_lit_fits`, which asks it of a `match` arm's literal and takes
## any 64-bit pattern (a `u64` literal above `i64`'s range is carried negative).
ib_fold_fits := fn(v : i64, k : IbKS) -> bool {
  ib_canon(v, k) == v and (v >= 0 or sgn_eq(k.sg, Sgn.SgS))
}
## The folded value `v` of the literal-only `+ - *` expression `e` as a constant of sema's type for `e`.
## In a checked scope a value the type cannot hold is refused (sema accepts only one that fits, so this
## is a gap); inside `unchecked` it wraps to the type's width. That wrap is not conforming: Comptime §1.1
## makes such a result a compile error, which sema does not report yet (#1627). It stays until then,
## because refusing here sends the function to a fallback that stores the value unwrapped, outside its
## type's range (#1612). The bitwise fold does not wrap (`ib_bx_bits`).
ib_lit_const := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), v : i64) -> Option(VRegId) {
  k := ib_int_ty(bp, e)?
  cv := ib_canon(v, k)
  if not ib_fold_fits(v, k) and not ib_b_unch(bp) { return ib_no(bp, e, NyWhy.NwLit) }
  d := ib_konst(bp, a, k, cv)
  Option(VRegId).Some(d)
}
## A literal's value in the canonical form of its type (§3.2): sign-extended from the width if signed,
## zero-extended if not. Sema refuses a source literal its type cannot hold, so this changes only the
## parser's own desugars — `~x` is `x ^ -1`, and at `u8` the `-1` is the all-ones byte 255.
ib_canon := fn(v : i64, k : IbKS) -> i64 {
  bytes : u64 = kty_bytes(k.ty)
  if bytes >= 8 or not kty_is_int(k.ty) { return v }
  bits : u64 = bytes * 8
  mask : u64 = shl(u64(1), bits) - 1
  ## unchecked-ok: the literal's 64 bits reinterpreted unsigned to mask them to the type's width.
  low : u64 = unchecked bitcast(u64, v) & mask
  if sgn_eq(k.sg, Sgn.SgS) {
    half : u64 = shl(u64(1), bits - 1)
    ## unchecked-ok: `low < 2^bits <= 2^32`, so the subtraction is exact; it sign-extends the narrow value.
    if low >= half { r : i64 = unchecked (i64(low) - i64(shl(u64(1), bits))); return r }
  }
  i64(low)
}

## The canonical word of `v` at the value type `t`, for a selector that evaluates a constant itself. None
## for a type that is not a kernel scalar.
pub vty_canon := fn(v : i64, t : VTy) -> Option(i64) {
  k := ib_vty_ks(t)?
  Option(i64).Some(ib_canon(v, k))
}

## A name: the innermost local binding, else a module constant or immutable global. Its type is sema's
## record of this use, and it must be the binding's own (both are sema's).
ib_bx_var := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), s : usize, n : usize) -> Option(VRegId) {
  ## A name whose span IS a module value's own name span was resolved by the front half (`m::NAME`,
  ## `driver::d_qual_var`): it is that value, never a local spelled the same.
  idv : Option(u64) = ib_decl_named_at(ib_b_decls(bp), ib_b_src(bp), s, n, false)
  match idv { Some(x) => { return ib_bx_global_at(bp, a, e, usize(x)) }; None => {} }
  found : IbBind = ib_lookup(bp, s, n)
  match found {
    BdVal(r, rts, rtn) => { return ib_bx_local(bp, a, e, r) }
    ## A struct local is memory, never an IR value (§3.2): only a field read, a copy or an aggregate
    ## position reads it.
    BdAgg(fr, sd, ts, tn) => { return ib_no(bp, e, NyWhy.NwOutside) }
    BdMem(mf, mns) => { return ib_bx_mem_read(bp, a, e, o_frame(mf), mns) }
    ## #1962: a scalar `out` / `in out` parameter is the caller's place: read it there, now.
    BdMemRef(mrv, mrn) => { return ib_bx_mem_read(bp, a, e, o_vreg(mrv), mrn) }
    ## A fixed array local is memory too: only an index, `.len` or a copy reads it (slice 3c).
    BdArr(af, ats, atn) => { return ib_no(bp, e, NyWhy.NwOutside) }
    BdArrI(xf, xn, xes, xen) => { return ib_no(bp, e, NyWhy.NwOutside) }
    BdRef(rv, rsd, rts, rtn) => { return ib_no(bp, e, NyWhy.NwOutside) }
    ## A slice view local is memory too: only an index, `.len` or a copy reads it (#1576).
    BdView(wf, wes, wen) => { return ib_no(bp, e, NyWhy.NwOutside) }
    BdStr(sf) => { return ib_no(bp, e, NyWhy.NwOutside) }
    BdArrRef(qv, qn, qes, qel) => { return ib_no(bp, e, NyWhy.NwOutside) }
    BdNone => {}
  }
  ib_bx_global(bp, a, e, s, n)
}
## A local scalar variable read.  Sema's type `k` for the USE may differ from the vreg's type (from
## the DECLARATION) when sema re-signs a value at context — e.g. a `u64` parameter used in a signed
## comparison.  When only the signedness differs at the same width, re-sign through `ext` (a copy that
## changes the annotation; the bits are the same).  Any other mismatch is a real disagreement (D6).
ib_bx_local := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), r : VRegId) -> Option(VRegId) {
  k := ib_ty(bp, e)?
  vk : IbKS = ib_vreg_ks(ib_b_f(bp), r)
  if ib_ks_eq(vk, k) { return Option(VRegId).Some(r) }
  ## Same kernel type, different signedness: the value is the same bits; re-sign it.
  if kty_eq(vk.ty, k.ty) and kty_is_int(vk.ty) {
    rs := ib_ext_to(bp, a, r, k)
    return Option(VRegId).Some(rs)
  }
  ib_no(bp, e, NyWhy.NwDisagree)
}
## The one value declaration named `[s, s+n)`: the declaration whose own name span it IS (the twins'
## front half rewrites a resolved `m::NAME` to its target's name span, `driver::d_qual_expr`), else the
## one in the function's own module, else the only one in the program. None when there is none or the
## name is ambiguous.
ib_global_decl := fn(bp : ptr(mut IbB), s : usize, n : usize) -> Option(u64) {
  bv : IbB = deref(bp)
  idn : Option(u64) = ib_decl_named_at(bv.decls, bv.src, s, n, false)
  match idn { Some(x) => { return idn }; None => {} }
  cnt := rt::vec_len(deref(bv.decls))
  mut own : Option(u64) = Option(u64).None
  mut any : Option(u64) = Option(u64).None
  mut nown : usize = 0
  mut nany : usize = 0
  th := lower_layout::lni_hash(bv.src, s, n)
  mut jc := lower_layout::lni_lo(bv.decls, cnt, th)
  jce := lower_layout::lni_hi(bv.decls, cnt, th)
  while jc < jce {
    i := lower_layout::lni_at(bv.decls, cnt, jc)
    d : Decl = deref(ib_decl_ptr(bv.decls, i))
    if not d.is_fn and d.name_len == n and streq(bv.src, d.name_start, d.name_len, s, n) {
      nany = nany + 1
      any = Option(u64).Some(u64(i))
      if d.mod_len == bv.mod_n and streq(bv.src, d.mod_start, d.mod_len, bv.mod_s, bv.mod_n) {
        nown = nown + 1
        own = Option(u64).Some(u64(i))
      }
    }
    jc = jc + 1
  }
  ## AMBIGUITY REFUSES, and it is the span that is ambiguous, not the name. `Expr::Var` keeps only
  ## the LAST segment of a qualified path (`parser.al:2163` "retain the LAST segment as the Var span"),
  ## so after parsing, `geo::G` and a bare `G` are the SAME span. The front half knows this and refuses
  ## to rewrite a path whose value name is carried by more than one module value (`d_qual_var`:
  ## `if d_value_name_count(vs, vl, decls, src) != 1 { return }`, measured on this very fixture as
  ## `G + geo::G` answering 2 where 42 is due). The builder must refuse on exactly the same ground:
  ## with two modules declaring `G`, `nown == 1` picks the CURRENT module's, which is right for a bare
  ## `G` and silently wrong for `geo::G` — measured: `test/package/module_global_shadow` answered 82
  ## (41 + 41) where the ancestor's 1 was due. Refusing falls the function back to the legacy emitter
  ## (D7), which resolves the path and answers 42.
  ## #2037: the head is not lost, though. The one resolver the twins' data labels and #1991's fold use
  ## (`lower_layout::const_ref_decl`) reads it back from the source before the span (`type_path_head`)
  ## and answers a path by its module and a bare name by the function's own module (Modules §2, §3).
  ## It answers only when exactly one declaration fits; anything else still refuses here.
  if nany >= 2 {
    bnm := lower_layout::ModSpan(s = bv.mod_s, l = bv.mod_n)
    ri := lower_layout::const_ref_decl(bv.decls, bv.src, s, n, bnm, true)
    if ri < 0 { return Option(u64).None }
    return Option(u64).Some(u64(ri))
  }
  if nown == 1 { return own }
  if nown == 0 and nany == 1 { return any }
  Option(u64).None
}
## A module constant or immutable global read (§2): `const` when its initializer is a literal, else the
## address of its symbol and a `load` at sema's type (the selector names the symbol by its target's
## existing global naming). A mutable global is a place (slice 3).
ib_bx_global := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), s : usize, n : usize) -> Option(VRegId) {
  gd : Option(u64) = ib_global_decl(bp, s, n)
  match gd {
    Some(x) => { return ib_bx_global_at(bp, a, e, usize(x)) }
    None => {}
  }
  ib_no(bp, e, NyWhy.NwOutside)
}
## Whether module value `d` is a one-word scalar cell its symbol names: a literal's, or (#1960) a brand
## constructor's over a literal, which only x86_64 lays down (the other selectors refuse its `addr @G`), or a
## float constant's (`fglobal_of`), likewise.
ib_global_cell := fn(bp : ptr(mut IbB), d : Decl) -> bool {
  if lower_layout::global_has_scalar_cell(d) or lower_layout::global_has_brand_cell(ib_b_decls(bp), ib_b_src(bp), d) { return true }
  g : FGlobal = fglobal_of(ib_b_decls(bp), ib_b_src(bp), d)
  fglobal_is(g)
}
## A read of the module value `d` of a float type (`fglobal_of` answered `g`): an immutable one is its
## constant, a `mut` one its cell's `f64`, narrowed for an `f32` (exact: the cell holds an `f32`'s value).
ib_bx_float_global := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), di : usize, d : Decl, g : FGlobal) -> Option(VRegId) {
  double := fglobal_is_double(g)
  k := ib_ty(bp, e)?
  if not kty_is_float(k.ty) or kty_eq(k.ty, Kty.KF64) != double { return ib_no(bp, e, NyWhy.NwDisagree) }
  if not ast::local_is_mut(ib_b_src(bp), d.name_start) {
    bits : Option(i64) = fglobal_bits(a, ib_b_decls(bp), ib_b_src(bp), d.value, double)
    return ib_fconst(bp, a, e, k, bits)
  }
  pa := ib_global_addr(bp, a, di, d)
  w := ib_fresh(bp, a, ib_ks_f64())
  ow := o_vreg(w)
  opa := o_vreg(pa)
  on := o_none()
  i1 := e_mem(ib_b_f(bp), a, Op.OpLoad, Kty.KF64, Sgn.SgNone, ow, opa, 0, on)
  if double { return Option(VRegId).Some(w) }
  dv := ib_fresh(bp, a, k)
  i2 := e_width(ib_b_f(bp), a, Op.OpFDemote, Sgn.SgNone, k.ty, Kty.KF64, dv, w)
  Option(VRegId).Some(dv)
}
## `G = v` of such a `mut` value: the whole cell, an `f32` widened to the `f64` of its value.
ib_store_float_global := fn(bp : ptr(mut IbB), in out a : rt::Arena, di : usize, d : Decl, g : FGlobal, v : ptr(Expr)) {
  double := fglobal_is_double(g)
  wk : IbKS = ib_ks_f64()
  mut k : IbKS = wk
  if not double { k = IbKS(ty = Kty.KF32, sg = Sgn.SgNone) }
  vo : Option(VRegId) = ib_value_ctx(bp, a, v, k)
  match vo {
    Some(x) => {
      mut w : VRegId = x
      if not double {
        w = ib_fresh(bp, a, wk)
        i1 := e_width(ib_b_f(bp), a, Op.OpFExt, Sgn.SgNone, wk.ty, k.ty, w, x)
      }
      pa := ib_global_addr(bp, a, di, d)
      opa := o_vreg(pa)
      ib_store_at(bp, a, opa, ib_word_fld(wk), w)
    }
    None => {}
  }
}
ib_ks_f64 := fn() -> IbKS { IbKS(ty = Kty.KF64, sg = Sgn.SgNone) }
ib_bx_global_at := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), di : usize) -> Option(VRegId) {
  src := ib_b_src(bp)
  d : Decl = deref(ib_decl_ptr(ib_b_decls(bp), di))
  mutable := ast::local_is_mut(src, d.name_start)
  ## A mutable module scalar is a place (slice 3b): read from its one-word cell, never folded.
  if (mutable and not ib_global_cell(bp, d)) or ast::binding_is_comptime(src, d.name_start) or not expr_present(d.value) {
    return ib_no(bp, e, NyWhy.NwOutside)
  }
  g : FGlobal = fglobal_of(ib_b_decls(bp), src, d)
  if fglobal_is(g) { return ib_bx_float_global(bp, a, e, di, d, g) }
  k := ib_ty(bp, e)?
  ## A float value `fglobal_of` does not evaluate (`Y : f64 = X`): its cell or word is not known to hold its bits.
  if kty_is_float(k.ty) { return ib_no(bp, e, NyWhy.NwOutside) }
  mut lit : Option(i64) = ib_num_value(d.value)
  ## #1960: a brand constructor over a literal is that literal's word.
  match lower_layout::brand_ctor_value(ib_b_decls(bp), src, d.value) { Some(bv) => { lit = ib_num_value(bv) }; None => {} }
  match lit {
    Some(v) => { if not mutable { d := ib_konst(bp, a, k, ib_canon(v, k)); return Option(VRegId).Some(d) } }
    ## Epic #1992: a constant expression over literals (`MIN : i64 = 0 - 9223372036854775807 - 1`) is its
    ## exact value (Comptime §1.1, CT-16), folded as in a body (`ib_lit_fold`). x86_64 lays down no cell
    ## for an immutable scalar, so a `load` of it could not be selected.
    None => {
      if not mutable and kty_is_int(k.ty) {
        xv : Option(i64) = ib_lit_fold(bp, d.value)
        match xv { Some(x) => { if ib_fold_fits(x, k) { return Option(VRegId).Some(ib_konst(bp, a, k, ib_canon(x, k))) } }; None => {} }
      }
    }
  }
  f := ib_b_f(bp)
  pa := ib_global_addr(bp, a, di, d)
  dv := ib_fresh(bp, a, k)
  od := o_vreg(dv)
  opa := o_vreg(pa)
  on := o_none()
  i2 := e_mem(f, a, Op.OpLoad, k.ty, k.sg, od, opa, 0, on)
  Option(VRegId).Some(dv)
}

ib_bx_bin := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), op : u8, l : ptr(Expr), r : ptr(Expr)) -> Option(VRegId) {
  bo : Option(AstBin) = ib_bin_of(op)
  match bo {
    Some(b) => { return ib_bx_binop(bp, a, e, b, l, r) }
    None => {}
  }
  ib_no(bp, e, NyWhy.NwOutside)
}
ib_bx_binop := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), b : AstBin, l : ptr(Expr), r : ptr(Expr)) -> Option(VRegId) {
  bk : AstBinK = ib_bin_kind(b)
  match bk {
    BkLogic => { ib_bx_logic(bp, a, b, l, r) }
    BkCmp => { ib_bx_cmp(bp, a, e, b, l, r) }
    BkArith => { ib_bx_arith(bp, a, e, b, l, r) }
    BkBits => { ib_bx_bits(bp, a, e, b, l, r) }
  }
}

## `and`, `or`, `not`: regions over a `bool` vreg — short-circuit by construction (#777). `not x` is
## `Bin(not, x, _)`: the right operand is the parser's placeholder and is never built.
ib_bx_logic := fn(bp : ptr(mut IbB), in out a : rt::Arena, b : AstBin, l : ptr(Expr), r : ptr(Expr)) -> Option(VRegId) {
  res := ib_fresh(bp, a, ib_bool_ks())
  lv := ib_bool_operand(bp, a, l)?
  ib_open_if(bp, a, lv)
  lk : AstLogic = ib_logic_of(b)
  ## `a and b`: b when a, else false. `a or b`: true when a, else b. `not a`: false when a, else true.
  if ib_logic_is_and(lk) {
    if not ib_logic_right(bp, a, r, res) { return Option(VRegId).None }
  } else {
    t1 := ib_konst(bp, a, ib_bool_ks(), ib_logic_then(lk))
    ib_mov(bp, a, res, t1)
  }
  ib_plain(bp, a, Op.OpElse)
  if ib_logic_is_or(lk) {
    if not ib_logic_right(bp, a, r, res) { return Option(VRegId).None }
  } else {
    f1 := ib_konst(bp, a, ib_bool_ks(), ib_logic_else(lk))
    ib_mov(bp, a, res, f1)
  }
  ib_plain(bp, a, Op.OpEnd)
  Option(VRegId).Some(res)
}
## The right operand of `and` / `or`, moved into `res` in its own branch. One that diverges
## (`c or panic(…)`) assigns nothing: the other branch still falls through, so the operator does too.
## Answers false when the operand is refused.
ib_logic_right := fn(bp : ptr(mut IbB), in out a : rt::Arena, r : ptr(Expr), res : VRegId) -> bool {
  vo : Option(VRegId) = ib_bool_operand(bp, a, r)
  match vo { Some(v) => { ib_mov(bp, a, res, v) }; None => { if not ib_branch_ok(bp, false) { return false } } }
  ib_b_set_term(bp, false)
  true
}
## The three short-circuit operators.
AstLogic := enum { LAnd, LOr, LNot }
ib_logic_of := fn(b : AstBin) -> AstLogic {
  match b {
    BAnd => { AstLogic.LAnd }; BOr => { AstLogic.LOr }
    BNot | BAdd | BSub | BMul | BDiv | BRem | BBand | BBor | BBxor | BEq | BNe | BLt | BGt | BLe | BGe => { AstLogic.LNot }
  }
}
ib_logic_is_and := fn(k : AstLogic) -> bool { match k { LAnd => { true }; LOr | LNot => { false } } }
ib_logic_is_or := fn(k : AstLogic) -> bool { match k { LOr => { true }; LAnd | LNot => { false } } }
## The constant an arm assigns when it does not evaluate the right operand.
ib_logic_then := fn(k : AstLogic) -> i64 { match k { LOr => { 1 }; LAnd | LNot => { 0 } } }
ib_logic_else := fn(k : AstLogic) -> i64 { match k { LNot => { 1 }; LAnd | LOr => { 0 } } }
## An operand that must be a `bool`.
ib_bool_operand := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr)) -> Option(VRegId) {
  v := ib_bx(bp, a, e)?
  if not kty_is_bool(vreg_ty(ib_b_f(bp), usize(v))) { return ib_no(bp, e, NyWhy.NwDisagree) }
  Option(VRegId).Some(v)
}

## A comparison. Both operands carry sema's types and must agree; the predicate's `s`/`u` is theirs.
## When one operand is VcLit (an untyped literal), the typed operand is built first and its type is
## used as context for the VcLit one (#1946).
ib_bx_cmp := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), b : AstBin, l : ptr(Expr), r : ptr(Expr)) -> Option(VRegId) {
  cc : Cc = ib_bin_cc(b)
  ## IR-36: an equality over views compares content, not words.
  if ib_bin_is_eqne(b) and (ib_is_view_expr(bp, a, l) or ib_is_view_expr(bp, a, r)) { return ib_bx_str_eq(bp, a, e, b, l, r) }
  if cc_is_ordering(cc) and (ib_is_view_expr(bp, a, l) or ib_is_view_expr(bp, a, r)) { return ib_bx_str_order(bp, a, e, cc, l, r) }
  if ib_is_float(l) or ib_is_float(r) { return ib_bx_fcmp(bp, a, e, cc, l, r) }
  lt : VTy = sty_get_cur(l)
  rt2 : VTy = sty_get_cur(r)
  mut lv : VRegId = VRegId(0)
  mut rv : VRegId = VRegId(0)
  if vty_is_lit(lt) and not vty_is_lit(rt2) {
    ## Right typed, left VcLit: build right first, use its type as context for left.
    rv = ib_bx(bp, a, r)?
    rk0 : IbKS = ib_vreg_ks(ib_b_f(bp), rv)
    lv = ib_value_at(bp, a, l, rk0)?
  } else if vty_is_lit(rt2) and not vty_is_lit(lt) {
    ## Left typed, right VcLit: build left first, use its type as context for right.
    lv = ib_bx(bp, a, l)?
    lk0 : IbKS = ib_vreg_ks(ib_b_f(bp), lv)
    rv = ib_value_at(bp, a, r, lk0)?
  } else {
    lv = ib_bx(bp, a, l)?
    rv = ib_bx(bp, a, r)?
  }
  lk : IbKS = ib_vreg_ks(ib_b_f(bp), lv)
  rk : IbKS = ib_vreg_ks(ib_b_f(bp), rv)
  if not ib_ks_eq(lk, rk) { return ib_no(bp, e, NyWhy.NwDisagree) }
  if kty_is_bool(lk.ty) and cc_is_ordering(cc) { return ib_no(bp, e, NyWhy.NwOutside) }
  d := ib_fresh(bp, a, ib_bool_ks())
  ol := o_vreg(lv)
  orr := o_vreg(rv)
  mut csg : Sgn = lk.sg
  if not cc_is_ordering(cc) or kty_is_bool(lk.ty) { csg = Sgn.SgNone }
  i := e_cmp(ib_b_f(bp), a, cc, csg, lk.ty, d, ol, orr)
  Option(VRegId).Some(d)
}

## Two values, built in source order.
IbPair := struct { l : VRegId, r : VRegId }
## An integer operator `e`: the integer result type sema recorded for `e`, then its operands built at
## that type — so a VcLit literal operand (sema left it untyped) is built at the expression's declared
## type instead of refusing (#1946). Both operands must agree with the result type.
## (Flat, not `k : IbKS`: an `Option` of a struct holding a struct crashes the GAS dump path, #912.)
IbIntOp := struct { ty : Kty, sg : Sgn, l : VRegId, r : VRegId }
ib_int_operands := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), l : ptr(Expr), r : ptr(Expr)) -> Option(IbIntOp) {
  k := ib_int_ty(bp, e)?
  lv := ib_value_at(bp, a, l, k)?
  rv := ib_value_at(bp, a, r, k)?
  f := ib_b_f(bp)
  if not ib_ks_eq(ib_vreg_ks(f, lv), k) or not ib_ks_eq(ib_vreg_ks(f, rv), k) {
    ib_refuse_expr(bp, e, NyWhy.NwDisagree)
    return Option(IbIntOp).None
  }
  Option(IbIntOp).Some(IbIntOp(ty = k.ty, sg = k.sg, l = lv, r = rv))
}
## The integer result type sema recorded for an operator expression `e`. Pointer arithmetic is a place
## computation (`gep`, slice 3), outside the subset; any other non-integer is sema's records disagreeing.
ib_int_ty := fn(bp : ptr(mut IbB), e : ptr(Expr)) -> Option(IbKS) {
  k := ib_ty(bp, e)?
  if kty_is_ptr(k.ty) {
    ib_refuse_expr(bp, e, NyWhy.NwOutside)
    return Option(IbKS).None
  }
  if not kty_is_int(k.ty) {
    ib_refuse_expr(bp, e, NyWhy.NwDisagree)
    return Option(IbKS).None
  }
  Option(IbKS).Some(k)
}

## Refuse at `e` for cause `c`, as an expression builder's answer.
ib_no_at := fn(bp : ptr(mut IbB), e : ptr(Expr), c : Construct) -> Option(VRegId) {
  sp : Option(u64) = expr_span(e)
  ib_refuse(bp, c, NyWhy.NwOutside, sp)
  Option(VRegId).None
}
ib_bin_is_add := fn(b : AstBin) -> bool {
  match b {
    BAdd => { true }
    BSub | BMul | BDiv | BRem | BBand | BBor | BBxor | BEq | BNe | BLt | BGt | BLe | BGe | BAnd | BOr | BNot => { false }
  }
}
ib_bin_is_sub := fn(b : AstBin) -> bool {
  match b {
    BSub => { true }
    BAdd | BMul | BDiv | BRem | BBand | BBor | BBxor | BEq | BNe | BLt | BGt | BLe | BGe | BAnd | BOr | BNot => { false }
  }
}
## Is the operator `e` address arithmetic — an operand a pointer, or itself address arithmetic? Asked of
## the operands, not of `e`'s own record: the checker types `p + n` as an integer (the `usize`/`ptr` seam
## of #529), so sema records the sum at `usize`, and `src + p + 1` is `(src + p) + 1`. Asking emits
## nothing.
ib_is_ptr_arith := fn(e : ptr(Expr)) -> bool {
  match deref(e) {
    Expr::Bin(op, l, r) => {
      if vty_is_ptr(sty_get_cur(e)) or vty_is_ptr(sty_get_cur(l)) or vty_is_ptr(sty_get_cur(r)) { return true }
      bo : Option(AstBin) = ib_bin_of(op)
      match bo {
        Some(b) => {
          k : AstBinK = ib_bin_kind(b)
          match k { BkArith => { return ib_is_ptr_arith(l) }; BkLogic | BkCmp | BkBits => {} }
        }
        None => {}
      }
    }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::If | Expr::Match | Expr::Call | Expr::StructLit | Expr::Field
      | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try
      | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef
      | Expr::Bitcast | Expr::Loop => {}
  }
  false
}
## IR-36, MEM-17 (Memory §4.5, #2055): `p + n` and `p - n` for `p : ptr(T)` and `n` an unsigned integer
## are the address `n` bytes past / before `p`, whatever `T` is — `gep p, n, 1` (add) or `gep p, (0-n), 1`
## (sub). Pointer arithmetic is address arithmetic: an overflow is the ISA's answer, so no guard is owed
## in any scope, and the legacy lowering emits none either (a plain address add or sub, in bytes). An
## integer on the left (`n + p`), two pointers (`p - q`) and a signed `n` are ill-formed, and the checker
## refuses them; they stay refused here too.
ib_bx_ptr_add := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), b : AstBin, l : ptr(Expr), r : ptr(Expr)) -> Option(VRegId) {
  if vty_is_ptr(sty_get_cur(r)) { return ib_no_at(bp, e, Construct.EBinPtrOp) }
  if not ib_bin_is_add(b) and not ib_bin_is_sub(b) { return ib_no_at(bp, e, Construct.EBinPtrOp) }
  pv := ib_bx(bp, a, l)?
  f := ib_b_f(bp)
  if not kty_is_ptr(vreg_ty(f, usize(pv))) { return ib_no(bp, l, NyWhy.NwDisagree) }
  ## A literal offset takes `usize` from its position; any other is built at its own type and must be an
  ## unsigned integer, widened to the address width.
  mut no : Option(VRegId) = Option(VRegId).None
  if vty_is_lit(sty_get_cur(r)) { no = ib_value_ctx(bp, a, r, ib_ks_i64(Sgn.SgU)) } else { no = ib_bx(bp, a, r) }
  mut nv0 : VRegId = VRegId(0)
  match no { Some(x) => { nv0 = x }; None => { return Option(VRegId).None } }
  nk : IbKS = ib_vreg_ks(f, nv0)
  if not kty_is_int(nk.ty) or not sgn_eq(nk.sg, Sgn.SgU) { return ib_no_at(bp, r, Construct.EBinPtrOffset) }
  nv := ib_ext_to(bp, a, nv0, ib_ks_i64(Sgn.SgU))
  ## p - n: negate the offset; pointer arithmetic wraps (Memory §4.5).
  mut nv_gep := nv
  if ib_bin_is_sub(b) {
    z0 := ib_konst(bp, a, ib_ks_i64(Sgn.SgU), 0)
    oz := o_vreg(nv)
    nv_gep = ib_proven(bp, a, Op.OpSub, ib_ks_i64(Sgn.SgU), z0, oz)
  }
  q := ib_gep(bp, a, pv, nv_gep, 1)
  Option(VRegId).Some(q)
}

## Integer arithmetic. The result type is sema's record of `e`. A 64-bit op is emitted at its type; a
## narrow one widens its operands, operates at 64 bits, and narrows back (`fit` checked / `ext`
## wrapping, V3). Checked `+ - *` trap `overflow`; `/` and `%` trap `div_zero`, and `/` traps `div_overflow`
## for a signed `MIN / -1` (§4); a checked `MIN % -1` is `0` (Concurrency §6.1). Inside `unchecked`,
## `+ - *` wrap and `/ %` are the hardware op (D1, CG-7).
ib_bx_arith := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), b : AstBin, l : ptr(Expr), r : ptr(Expr)) -> Option(VRegId) {
  ## IR-36: an operator over a pointer is address arithmetic, not an integer operation.
  if ib_is_ptr_arith(e) { return ib_bx_ptr_add(bp, a, e, b, l, r) }
  if ib_is_float(e) { return ib_bx_farith(bp, a, e, b, l, r) }
  ## A literal-only `+ - *` is a comptime number (Types §2.3): its exact value takes the type the
  ## context gave the expression, never each literal's. `a : i8 = 0 - 128` is -128, although sema types
  ## the literal `128` at `i8` too, where it does not fit.
  fo : Option(i64) = ib_lit_fold(bp, e)
  match fo {
    Some(v) => { return ib_lit_const(bp, a, e, v) }
    None => {}
  }
  pr := ib_int_operands(bp, a, e, l, r)?
  k := IbKS(ty = pr.ty, sg = pr.sg)
  io : Op = ib_bin_op(b)
  divides := ib_bin_divides(b)
  wk := ib_ks_i64(k.sg)
  lv := ib_ext_to(bp, a, pr.l, wk)
  rv := ib_ext_to(bp, a, pr.r, wk)
  sp := ib_span_of(bp, e)
  f := ib_b_f(bp)
  unch := ib_b_unch(bp)
  ## #1049 — a zero-left operation the one decision (`zero_left_no_overflow`) finds has no overflow
  ## member — above all an UNSIGNED negation `-a`, whose value `2^N - a` is representable (§6.5) — is
  ## emitted in the `wrap` operation MODE and narrowed by wrapping. That is CC-9's prescribed spelling
  ## ("an operation mode or a distinct IR operation"); the parser no longer hands the builder an
  ## `unchecked` scope the source never wrote. Only a sign sema names unsigned takes it: a signed or
  ## unnamed one keeps the checked form, so `-MIN` traps.
  nomember := (not unch) and ib_zero_left_no_member(b, l, not sgn_eq(k.sg, Sgn.SgU))
  if divides and not unch {
    z := ib_fresh(bp, a, ib_bool_ks())
    orv := o_vreg(rv)
    oz := o_imm(0)
    i1 := e_cmp(f, a, Cc.CcEq, Sgn.SgNone, Kty.KI64, z, orv, oz)
    i2 := e_trap_if(f, a, z, TrapKind.TkDivZero, sp, true)
    if sgn_eq(k.sg, Sgn.SgS) and kty_eq(k.ty, Kty.KI64) and ib_bin_div_overflows(b) {
      ## `MIN / -1` overflows only at the full width: a narrow quotient is narrowed (and checked) below.
      m1 := ib_fresh(bp, a, ib_bool_ks())
      m2 := ib_fresh(bp, a, ib_bool_ks())
      olv := o_vreg(lv)
      omin := o_imm(0 - 9223372036854775807 - 1)
      i3 := e_cmp(f, a, Cc.CcEq, Sgn.SgNone, Kty.KI64, m1, olv, omin)
      orv2 := o_vreg(rv)
      oneg := o_imm(0 - 1)
      i4 := e_cmp(f, a, Cc.CcEq, Sgn.SgNone, Kty.KI64, m2, orv2, oneg)
      both := ib_fresh(bp, a, ib_bool_ks())
      ib_open_if(bp, a, m1)
      ib_mov(bp, a, both, m2)
      ib_plain(bp, a, Op.OpElse)
      fz := ib_konst(bp, a, ib_bool_ks(), 0)
      ib_mov(bp, a, both, fz)
      ib_plain(bp, a, Op.OpEnd)
      i5 := e_trap_if(f, a, both, TrapKind.TkDivOverflow, sp, true)
    }
  }
  if nomember {
    ## Outside `unchecked` a `wrap` op is legal only where the builder proved the operation has no
    ## overflow member (V10), and that proof is the zero-left decision just made: `0 + x` and `0 * x`
    ## cannot overflow, and an unsigned `0 - x` is defined as `2^N - x` (§6.5). So it is marked proven.
    ## A bare `wrap` here was refused by the verifier (V10) on every IR target as soon as a checked
    ## function held a zero-left `0 + d` (`accept_block_scoped_signed_local::bin_inferred_sum`).
    orp := o_vreg(rv)
    pd := ib_proven(bp, a, io, wk, lv, orp)
    w := ib_wrap_to(bp, a, pd, k)
    return Option(VRegId).Some(w)
  }
  d := ib_fresh(bp, a, wk)
  ol := o_vreg(lv)
  orr := o_vreg(rv)
  mut tk := TrapKind.TkOverflow
  if divides { tk = TrapKind.TkDivZero }
  if unch {
    mut md := Mode.MdWrap
    if divides { md = Mode.MdHw }
    i6 := e_bin(f, a, io, md, wk.sg, Kty.KI64, d, ol, orr)
  } else {
    i7 := e_binc(f, a, io, wk.sg, Kty.KI64, d, ol, orr, tk, sp)
  }
  ## A narrow quotient that does not fit is `MIN / -1` at the narrow width: a division overflow.
  mut ntk := TrapKind.TkOverflow
  if divides { ntk = TrapKind.TkDivOverflow }
  nd := ib_narrow_to(bp, a, d, k, ntk, sp)
  Option(VRegId).Some(nd)
}
## The builder's question to the one zero-left decision (`ir::zero_left_no_overflow`, #1049).
ib_zero_left_no_member := fn(b : AstBin, l : ptr(Expr), signed : bool) -> bool {
  match b {
    BAdd => { zero_left_no_overflow(ZeroLeftOp.ZlAdd, l, signed) }
    BSub => { zero_left_no_overflow(ZeroLeftOp.ZlSub, l, signed) }
    BMul => { zero_left_no_overflow(ZeroLeftOp.ZlMul, l, signed) }
    BDiv | BRem | BBand | BBor | BBxor | BEq | BNe | BLt | BGt | BLe | BGe | BAnd | BOr | BNot => { false }
  }
}

## Bitwise `& | ^` on canonical operands is canonical at any width (V3), so it is emitted at its type.
## A literal-only one is a comptime number (Types §2.3) folded exactly: without this, `a : u64 = 40 & 2`
## was built as a runtime `and` and x86_64 selected `andq $2` (#1611). Unlike `ib_lit_const` it never
## wraps, inside `unchecked` too (Comptime §1.1): a value the type cannot hold is not folded, and the
## expression is built as written by the code below, which is what ran before this fold existed: an
## operand outside the type's range (`256 | 1` at `u8`), or a negative result at an unsigned type
## (`~0` at `u8` is -1 under CT-16). Sema should reject both (#1627). A negative operand folds with
## CT-16's answer (`ib_lit_step`), so `(0 - 1) & 255` at `u8` is 255 (#2058).
ib_bx_bits := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), b : AstBin, l : ptr(Expr), r : ptr(Expr)) -> Option(VRegId) {
  fo : Option(i64) = ib_lit_fold(bp, e)
  match fo {
    Some(v) => {
      fk := ib_int_ty(bp, e)?
      if ib_fold_fits(v, fk) { fd := ib_konst(bp, a, fk, v); return Option(VRegId).Some(fd) }
    }
    None => {}
  }
  pr := ib_int_operands(bp, a, e, l, r)?
  k := IbKS(ty = pr.ty, sg = pr.sg)
  d := ib_fresh(bp, a, k)
  ol := o_vreg(pr.l)
  orr := o_vreg(pr.r)
  io : Op = ib_bin_op(b)
  i := e_bin(ib_b_f(bp), a, io, Mode.MdNone, Sgn.SgNone, k.ty, d, ol, orr)
  Option(VRegId).Some(d)
}

## ── floating point (docs/ir.md §7.2, slice 8) ──
## A float is a value of `f32` or `f64` in a vreg of that kernel type. Its operations are IEEE-754 at the
## operands' own format, each rounded to nearest, ties to even, and none traps (Concurrency §7).

## Did sema record `e` as a floating-point value?
ib_is_float := fn(e : ptr(Expr)) -> bool {
  t : VTy = sty_get_cur(e)
  c : VCls = t.cls
  match c { VcFloat => { true }; VcAbsent | VcUnknown | VcLit | VcInt | VcBool | VcPtr | VcAgg => { false } }
}
## A constant of the float type `k` with encoding `bits`; `None`, refused at `e` as a literal its type
## cannot hold, when there is none (Types §9.1).
ib_fconst := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), k : IbKS, bits : Option(i64)) -> Option(VRegId) {
  match bits {
    Some(x) => {
      d := ib_fresh(bp, a, k)
      i := e_fconst(ib_b_f(bp), a, k.ty, d, x)
      Option(VRegId).Some(d)
    }
    None => { ib_no(bp, e, NyWhy.NwLit) }
  }
}
## A floating-point literal at the type sema recorded, rounded once from its text (`fdec`).
ib_bx_float_lit := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), s : usize, n : usize) -> Option(VRegId) {
  k := ib_ty(bp, e)?
  if not kty_is_float(k.ty) { return ib_no(bp, e, NyWhy.NwDisagree) }
  bits : Option(i64) = fd_bits(a, str_at((ib_b_src(bp) + s), n), kty_eq(k.ty, Kty.KF64))
  ib_fconst(bp, a, e, k, bits)
}
## An integer literal, or an expression of integer literals only, at the float type `k`: the integer's
## exact value, which `k` must hold exactly (Types §9.1). Two answers the specification leaves open are
## not built (Comptime §1.1, spec#87): a quotient or remainder (`7 / 2` is 3 or 3.5), and a zero written
## with an operator (`-0` is +0.0 or -0.0).
ib_float_int := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), k : IbKS) -> Option(VRegId) {
  vo : Option(i64) = ib_lit_fold_in(bp, e, true)
  match vo {
    Some(v) => {
      if ib_int_lit_divides(e) or (v == 0 and not ib_is_plain_zero(bp, e)) { return ib_no(bp, e, NyWhy.NwOutside) }
      bits : Option(i64) = fd_int_bits(a, v, kty_eq(k.ty, Kty.KF64))
      ib_fconst(bp, a, e, k, bits)
    }
    None => { ib_no(bp, e, NyWhy.NwLit) }
  }
}
## Does the integer-literal expression `e` hold a `/` or a `%`?
ib_int_lit_divides := fn(e : ptr(Expr)) -> bool {
  match deref(e) {
    Expr::Bin(op, l, r) => {
      bo : Option(AstBin) = ib_bin_of(op)
      match bo { Some(b) => { if ib_bin_divides(b) { return true } }; None => {} }
      ib_int_lit_divides(l) or ib_int_lit_divides(r)
    }
    Expr::Unchecked(inner) => { ib_int_lit_divides(inner) }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::If | Expr::Match | Expr::Call | Expr::StructLit | Expr::Field
      | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try
      | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Lambda | Expr::FnRef | Expr::Bitcast
      | Expr::Loop => { false }
  }
}
## Is `e` a zero written as one literal with no `-`, or the zero the compiler wrote (it has no span)?
ib_is_plain_zero := fn(bp : ptr(mut IbB), e : ptr(Expr)) -> bool {
  match deref(e) {
    Expr::Num(v, s, n) => { n == 0 or bytes(str_at((ib_b_src(bp) + s), 1))[0] != 45 }
    Expr::Unchecked(inner) => { ib_is_plain_zero(bp, inner) }
    Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit | Expr::Field
      | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try
      | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Lambda | Expr::FnRef | Expr::Bitcast
      | Expr::Loop => { false }
  }
}
## The IR op of a floating-point `+ - * /`; `None` for every other operator (`%` is defined on integers
## only, Concurrency §7.8).
ib_fbin_op := fn(b : AstBin) -> Option(Op) {
  match b {
    BAdd => { Option(Op).Some(Op.OpFAdd) }
    BSub => { Option(Op).Some(Op.OpFSub) }
    BMul => { Option(Op).Some(Op.OpFMul) }
    BDiv => { Option(Op).Some(Op.OpFDiv) }
    BRem | BBand | BBor | BBxor | BEq | BNe | BLt | BGt | BLe | BGe | BAnd | BOr | BNot => { Option(Op).None }
  }
}
## `+ - * /` over floats, one IEEE operation at `e`'s format and no guard (Concurrency §7.4). `-x`, which
## the parser writes `0 - x` with a marked zero (#1154), is the sign flip `fneg`: `0.0 - x` would answer
## +0.0 for `x` = +0.0. An expression of literals is built as written too: Comptime §1.1 evaluates it one
## operation at a time in the same format, so the run-time operations give its value.
ib_bx_farith := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), b : AstBin, l : ptr(Expr), r : ptr(Expr)) -> Option(VRegId) {
  k := ib_ty(bp, e)?
  fo : Option(i64) = ib_lit_fold(bp, e)
  match fo { Some(v) => { return ib_float_int(bp, a, e, k) }; None => {} }
  oo : Option(Op) = ib_fbin_op(b)
  mut o := Op.OpFSub
  match oo { Some(x) => { o = x }; None => { return ib_no(bp, e, NyWhy.NwOutside) } }
  if ib_bin_is_sub(b) and ast::neg_zero_is(l) {
    nv := ib_value_at(bp, a, r, k)?
    nd := ib_fresh(bp, a, k)
    ox := o_vreg(nv)
    on := o_none()
    i1 := e_bin(ib_b_f(bp), a, Op.OpFNeg, Mode.MdNone, Sgn.SgNone, k.ty, nd, ox, on)
    return Option(VRegId).Some(nd)
  }
  lv := ib_value_at(bp, a, l, k)?
  rv := ib_value_at(bp, a, r, k)?
  d := ib_fresh(bp, a, k)
  ol := o_vreg(lv)
  orr := o_vreg(rv)
  i2 := e_bin(ib_b_f(bp), a, o, Mode.MdNone, Sgn.SgNone, k.ty, d, ol, orr)
  Option(VRegId).Some(d)
}
## `f32(x)` / `f64(x)` (Types §4.2, the widening and numeric classes): an integer of any width rounds once
## to the nearest value of `to`, an `f32` widens exactly. An `f64` into `f32` is refused: Types §4.2's
## narrowing traps out of range, Concurrency §7.4's overflow answers an infinity, and the specification
## does not say which one the conversion is.
ib_bx_to_float := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), to : IbKS, x : ptr(Expr)) -> Option(VRegId) {
  lk : VTy = sty_get_cur(x)
  if vty_is_lit(lk) { return ib_float_int(bp, a, x, to) }
  xv := ib_bx(bp, a, x)?
  from : IbKS = ib_vreg_ks(ib_b_f(bp), xv)
  if kty_eq(from.ty, to.ty) { return Option(VRegId).Some(xv) }
  if kty_eq(from.ty, Kty.KF32) { return ib_coerce(bp, a, xv, to, e) }
  if not kty_is_int(from.ty) { return ib_no_call(bp, e, Construct.ECallCast) }
  d := ib_fresh(bp, a, to)
  i := e_width(ib_b_f(bp), a, Op.OpIToF, from.sg, to.ty, from.ty, d, xv)
  Option(VRegId).Some(d)
}
## The float `x` converted to the integer type `to` (Concurrency §7.7): toward zero, a NaN or a value out
## of range trapping in checked code and hardware-defined under `unchecked`. `ftoi` answers 64 bits; a
## narrower type takes the signed answer, which holds all of its values, and then the checked narrowing.
ib_float_to_int := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), x : VRegId, to : IbKS) -> Option(VRegId) {
  from : IbKS = ib_vreg_ks(ib_b_f(bp), x)
  sp := ib_span_of(bp, e)
  mut k : IbKS = ib_ks_i64(Sgn.SgS)
  if kty_bytes(to.ty) == 8 { k = to }
  d := ib_fresh(bp, a, k)
  mut it := st_mk(Op.OpFToI, k.ty, k.sg, Mode.MdChk)
  if ib_b_unch(bp) { it.md = Mode.MdHw } else { it.tk = TrapKind.TkNarrow }
  it.from = from.ty
  set_dst(it, d)
  ox := o_vreg(x)
  set_a(it, ox)
  set_span(it, sp)
  i := emit(ib_b_f(bp), a, it)
  nw := ib_narrow_to(bp, a, d, to, TrapKind.TkNarrow, sp)
  Option(VRegId).Some(nw)
}
## A comparison of floats: `fcmp` at the operands' one format, unordered with a NaN (Concurrency §7.5).
ib_bx_fcmp := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), cc : Cc, l : ptr(Expr), r : ptr(Expr)) -> Option(VRegId) {
  mut at := r
  if ib_is_float(l) { at = l }
  k := ib_ty(bp, at)?
  lv := ib_value_at(bp, a, l, k)?
  rv := ib_value_at(bp, a, r, k)?
  d := ib_fresh(bp, a, ib_bool_ks())
  mut it := st_mk(Op.OpFCmp, k.ty, Sgn.SgNone, Mode.MdNone)
  it.cc = cc
  set_dst(it, d)
  ol := o_vreg(lv)
  orr := o_vreg(rv)
  set_a(it, ol)
  set_b(it, orr)
  i := emit(ib_b_f(bp), a, it)
  Option(VRegId).Some(d)
}

## A value `if`: one result vreg, assigned in each arm.
ib_bx_if := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), c : ptr(Expr), t : ptr(Expr), x : ptr(Expr)) -> Option(VRegId) {
  k := ib_ty(bp, e)?
  ib_bx_if_at(bp, a, c, t, x, k)
}
## The same at type `k`: the `if`'s own recorded type, or the one its position gives it (`ib_value_at`).
ib_bx_if_at := fn(bp : ptr(mut IbB), in out a : rt::Arena, c : ptr(Expr), t : ptr(Expr), x : ptr(Expr), k : IbKS) -> Option(VRegId) {
  res := ib_fresh(bp, a, k)
  cv := ib_bool_operand(bp, a, c)?
  ib_open_if(bp, a, cv)
  ## The `if`'s OWN recorded type is the CONTEXT of its branches (#966, D6: sema is the single source).
  ## Building a branch with `ib_bx` asked that branch its own type, so a bare literal branch (`else { 1000 }`)
  ## answered `VcLit` — no context having reached it — and the whole function was refused as
  ## `sema-gap literal` and fell back to a legacy emitter, which on the twins builds an aggregate literal in
  ## argument position into the SAME frame slot as the nested call's own aggregate and delivers a clobbered
  ## word (#973: `g8(1, 1, S2(k1 = 1, …, k3 = g3(S2(k1 = p15.k3, …), …)))` returned `p15.k3`, a silent
  ## wrong value on aarch64 and riscv64 where x86_64 and the model answer 1). `ib_value_ctx` folds a
  ## literal at `k` and otherwise builds it and coerces, so nothing else about the branch changes.
  ##
  ## A branch may diverge (`else { panic(…) }`): its build answers no value with `term` set and nothing
  ## refused (`ib_bx_callv`, D2). It assigns nothing, and the region is still closed: returning on the
  ## missing value left the `if` without its `else`/`end`, which V7 refused in the enclosing sequence
  ## (`lower::emit_byte_array_return_value`'s `Expr::Num` arm). The value is live only after a branch
  ## that falls through; when both diverge, so does the `if`, and it answers no value with `term` set.
  ib_b_set_term(bp, false)
  if not ib_bx_if_branch(bp, a, t, k, res) { return Option(VRegId).None }
  tt := ib_b_term(bp)
  ib_plain(bp, a, Op.OpElse)
  ib_b_set_term(bp, false)
  if not ib_bx_if_branch(bp, a, x, k, res) { return Option(VRegId).None }
  et := ib_b_term(bp)
  ib_plain(bp, a, Op.OpEnd)
  ib_b_set_term(bp, tt and et)
  if tt and et { return Option(VRegId).None }
  Option(VRegId).Some(res)
}
## One branch of a value `if`: its value moved into `res`, or nothing when it diverges (`term` set, no
## refusal). Answers false when the branch was refused, so the `if` is too.
ib_bx_if_branch := fn(bp : ptr(mut IbB), in out a : rt::Arena, b : ptr(Expr), k : IbKS, res : VRegId) -> bool {
  vo : Option(VRegId) = ib_value_ctx(bp, a, b, k)
  match vo {
    Some(v0) => {
      co : Option(VRegId) = ib_coerce(bp, a, v0, k, b)
      match co {
        Some(v) => { ib_mov(bp, a, res, v); true }
        None => { false }
      }
    }
    None => { ib_b_term(bp) and not ib_b_failed(bp) }
  }
}

## A value `loop { … break v … }`: the result vreg is assigned at each `break v`.
ib_bx_value_loop := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), body : Option(ptr(mut Stmt))) -> Option(VRegId) {
  k := ib_ty(bp, e)?
  res := ib_fresh(bp, a, k)
  ib_bs_loop(bp, a, body, IbLoopRes.LrVal(res))
  if ib_b_failed(bp) { return Option(VRegId).None }
  Option(VRegId).Some(res)
}

## #2245 — a value loop of an aggregate type `st` (Control Flow §7.2: the loop's value is the `break`'s, of
## whatever type): each `break v` leaves `v` whole in one result object, which is the loop's value.
ib_agg_loop := fn(bp : ptr(mut IbB), in out a : rt::Arena, body : Option(ptr(mut Stmt)), st : IbSt) -> FrameId {
  fr := ib_new_obj(bp, a, st)
  ib_bs_loop(bp, a, body, IbLoopRes.LrAgg(fr, st.di, st.s, st.n))
  fr
}
## The aggregate type of the value loop `e`: the one sema recorded for its `break` values. Asking emits
## nothing.
ib_loop_agg_type := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr)) -> Option(IbSt) {
  sp : TySpell = sty_spell_get_cur(e)
  if not spell_is_text(sp) { return Option(IbSt).None }
  ib_agg_named(bp, a, sp.s, sp.n)
}
## The element layout of the value loop `e` when its value is a view, by sema's record of its `break`
## values; `None` for any other loop. Asking emits nothing.
ib_loop_view_el := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr)) -> Option(IbVEl) {
  sp : TySpell = sty_spell_get_cur(e)
  if spell_bytes_view(sp) { return Option(IbVEl).Some(ib_str_el()) }
  if not spell_is_text(sp) { return Option(IbVEl).None }
  ib_view_ty_el(bp, a, sp.s, sp.n)
}
## A value loop of a view type: each `break v` leaves `v`'s `{ptr, len}` pair in one result object.
ib_view_loop := fn(bp : ptr(mut IbB), in out a : rt::Arena, body : Option(ptr(mut Stmt)), el : IbVEl) -> FrameId {
  fr := ib_new_obj(bp, a, ib_view_st())
  if el.utf8 { ib_bs_loop(bp, a, body, IbLoopRes.LrStr(fr)) } else { ib_bs_loop(bp, a, body, IbLoopRes.LrView(fr, el.es, el.en)) }
  fr
}

## `bitcast(T, x)` — the **reinterpret** class of Types §4.2 and §4.4: "same-size bit reinterpretation", bits
## unchanged, cost zero, always explicit. Two crossings are built, each at the width the two types share.
## Between integers of one width the value is re-signed: `ext` at the same width (§4, `bitcast`
## scalar↔scalar). Between a pointer and a register-width integer — **in either direction**, the crossing
## Memory §4.5 confines to an `unchecked` grant while Types §4.4 says its mechanics "still apply" — the
## word is carried unchanged by `bits`: ABI §6 gives `ptr(T)` and a `usize`-width integer one register
## class, so the crossing is the move itself and no instruction converts it. A float on either side (the
## `bits` cases slice 8 owns, no selector emitting one yet), a width that differs, a pointer crossing
## outside an `unchecked` grant, and a target the builder gives no kernel type stay refused, located at
## the `bitcast`.
ib_bx_bitcast := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), inner : ptr(Expr), ts : usize, tl : usize) -> Option(VRegId) {
  tsp : Option(IbSpan) = ib_sp(bp, a, ts, tl)
  mut to : Option(IbKS) = Option(IbKS).None
  match tsp { Some(t) => { to = ib_name_ks(ib_b_src(bp), t.s, t.n) }; None => {} }
  match to { Some(tk) => {}; None => { return ib_no(bp, e, NyWhy.NwOutside) } }
  xv := ib_bx(bp, a, inner)?
  k := ib_ty(bp, e)?
  match to { Some(tk2) => { if not ib_ks_eq(tk2, k) { return ib_no(bp, e, NyWhy.NwDisagree) } }; None => {} }
  from : IbKS = ib_vreg_ks(ib_b_f(bp), xv)
  ## Equal bit-width is the class's own condition (Types §4.4); no width here is ever adjusted.
  if kty_bytes(from.ty) != kty_bytes(k.ty) { return ib_no(bp, e, NyWhy.NwOutside) }
  ## Exactly one side a pointer: the integer↔pointer crossing of Memory §4.5, one word unchanged. The
  ## other side must be an INTEGER — a float is `bits` for slice 8 (and the specification does not
  ## decide a float against a pointer). Its width is already the pointer's own, `kty_bytes(KPtr)`, by
  ## the equal-width test above, so a narrow integer (not the pointer's register class, ABI §6) never
  ## reaches here.
  if kty_is_ptr(from.ty) != kty_is_ptr(k.ty) {
    mut other : Kty = k.ty
    if kty_is_ptr(k.ty) { other = from.ty }
    if not kty_is_int(other) { return ib_no(bp, e, NyWhy.NwOutside) }
    ## Memory §4.5: "Outside such a grant they are ill-formed." `check` does not refuse the ungranted
    ## form yet (#1780), so the builder holds the line itself and never builds the crossing outside an
    ## `unchecked` expression or block — the mode its `Unchecked` arms set.
    if not ib_b_unch(bp) { return ib_no(bp, e, NyWhy.NwOutside) }
    bd := ib_fresh(bp, a, k)
    i3 := e_width(ib_b_f(bp), a, Op.OpBits, k.sg, k.ty, from.ty, bd, xv)
    return Option(VRegId).Some(bd)
  }
  ## ptr-to-ptr: `bitcast(ptr(mut T), p)` — same representation, the cast is a type annotation with no
  ## code (ABI §6: all pointers are one register class).
  if kty_is_ptr(from.ty) and kty_is_ptr(k.ty) { return Option(VRegId).Some(xv) }
  ## A float against an integer of its width: the bits unchanged (Types §4.4), whatever they encode.
  if kty_is_float(from.ty) and kty_eq(from.ty, k.ty) { return Option(VRegId).Some(xv) }
  if kty_is_float(from.ty) != kty_is_float(k.ty) and (kty_is_int(from.ty) or kty_is_int(k.ty)) {
    fd := ib_fresh(bp, a, k)
    i4 := e_width(ib_b_f(bp), a, Op.OpBits, k.sg, k.ty, from.ty, fd, xv)
    return Option(VRegId).Some(fd)
  }
  if not kty_is_int(from.ty) or not kty_is_int(k.ty) { return ib_no(bp, e, NyWhy.NwOutside) }
  rs := ib_ext_to(bp, a, xv, k)
  Option(VRegId).Some(rs)
}

## ── calls ──

## A call: a width conversion when the callee names a scalar type (`u8(x)`, `i64(x)`), a shift or
## rotation operation-function, else a direct call to the one non-generic function of that name whose
## parameters and result are all kernel scalars.
ib_call := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), cs : usize, cl : usize, na : usize, ah : Option(ptr(mut Arg))) -> CallOut {
  src := ib_b_src(bp)
  ## A name bound here to a function value is what the call means, before any function of that name
  ## (Declarations §6.1).
  fvo : Option(IbFnV) = ib_fn_callee(bp, cs, cl)
  match fvo { Some(cv) => { return ib_fn_call(bp, a, e, cv, na, ah) }; None => {} }
  if cl != 0 and ast::ecallee_is(cs) { return ib_fn_expr_call(bp, a, e, na, ah) }
  ## Types §4.6 step (2) before the scalar-name arm: sema reads `char` as the kernel `u32`
  ## (`sema_vty_scalar`), so `char(n)` would otherwise be built as a narrow to `u32` and never reach
  ## `to_char` — "So `char(n)` … runs that conversion" (l.341, TYP-14). A builtin name answers -1 here
  ## (`conv_kind`), so only a brand that sema also reads as a scalar name can be routed. Every other
  ## brand is asked the same question by the same helper, so it is asked once, here.
  bu := lower_layout::brand_underlying(ib_b_decls(bp), src, cs, cl)
  if bu.n != 0 and na == 1 and not ib_fn_meant(bp, cs, cl) {
    cvs : Option(CallOut) = ib_call_brand_convert(bp, a, e, cs, cl, na, ah)
    match cvs { Some(co) => { return co }; None => {} }
  }
  tk : Option(IbKS) = ib_name_ks(src, cs, cl)
  match tk {
    Some(to) => { cv : Option(VRegId) = ib_bx_conv(bp, a, e, to, na, ah); return ib_call_out(cv) }
    None => {}
  }
  ## Slice 5a: `B(v)` of a brand or a required type — the contract construction of Types §8.1 (no
  ## conversion matched above: `ib_call_brand_convert`).
  if bu.n != 0 and na == 1 and not ib_fn_meant(bp, cs, cl) {
    bcv : Option(VRegId) = ib_bx_brand_ctor(bp, a, e, cs, cl, bu.s, bu.n, ah)
    return ib_call_out(bcv)
  }
  ## #1434 — the one predicate every name-keyed site asks (`lower_layout::intrinsic_callee`): a callee that
  ## resolves to a fn the program wrote answers no spelling, so neither arm below claims it.
  nm := lower_layout::intrinsic_callee(ib_b_decls(bp), src, cs, cl)
  so : Option(ShiftK) = ib_shift_of(nm)
  match so {
    ## #1434 — a callee that resolves to a declaration the program wrote is a call to THAT declaration
    ## (`nm` above answers no spelling for it; Grammar §2.3: `shl`/`shr` are not keywords; Declarations
    ## §6.1: the inner name wins). Answered by the name alone, `shl := fn(a, b)` called `shl(10, 2)`
    ## became a hardware `shlq` on the operand: 40 + 32 = **72** where 42 was due, with no diagnostic
    ## (measured on native x86_64; `shr` the same, 34). `rotl`/`rotr` reach `ib_call_user`
    ## because `ib_bx_shift` refuses them, which is why only the two shifts were hijacked.
    Some(sk) => { if na == 2 { sv : Option(VRegId) = ib_bx_shift(bp, a, e, sk, ah); return ib_call_out(sv) } }
    None => {}
  }
  lo : Option(LayoutQ) = ib_layout_q_of(nm)
  match lo {
    Some(q) => {
      if na == 1 {
        ## The answer is a constant: laying out a union for it marks nothing (`ib_union_named`).
        was := fn_agg_field(ib_b_f(bp))
        lv : Option(VRegId) = ib_bx_layout_q(bp, a, e, q, ah)
        fn_put_agg_field(ib_b_f(bp), was)
        return ib_call_out(lv)
      }
    }
    None => {}
  }
  ## `panic(msg)` — the divergent builtin recognised by name (`ib_bx_panic`).
  if nm == "panic" { return ib_bx_panic(bp, a, e, na, ah) }
  ## #2240: the built-in `str_eq(x, y)` is `x == y` of two `str` views (Stdlib appendix §3.6): one content
  ## comparison, `ib_bx_str_eq`. A `str_eq` the program declares is a call to it (`nm`, #1434).
  if nm == "str_eq" and na == 2 {
    x0 := deref(arg_at(ah, "argument list ended early"))
    x1 := deref(arg_at(x0.next, "argument list ended early"))
    qv : Option(VRegId) = ib_bx_str_eq(bp, a, e, AstBin.BEq, x0.e, x1.e)
    return ib_call_out(qv)
  }
  ## `forget(v)` discharges the obligation to consume `v` and runs nothing (Memory §5.9). The checker has
  ## done its part, and naming a variable or its field has no effect, so no instruction is left. An
  ## argument that may have an effect stays refused.
  if nm == "forget" and na == 1 and ib_arg0_pure(ah) { return CallOut.CoVoid }
  ib_call_user(bp, a, e, cs, cl, na, ah)
}
## Is the first argument a place that evaluating leaves no trace of (`ib_place_pure`)?
ib_arg0_pure := fn(ah : Option(ptr(mut Arg))) -> bool {
  match ah {
    Some(ap) => { av := deref(arg_p(ap)); ib_place_pure(av.e) }
    None => { false }
  }
}
ib_call_out := fn(v : Option(VRegId)) -> CallOut {
  match v { Some(x) => { CallOut.CoValue(x) }; None => { CallOut.CoRefused } }
}
## `panic(msg)` (Stdlib appendix §1.1: `panic(in msg : str) -> Never`, hosted = stderr + exit): two system
## calls, `write(2, ptr, len)` then `exit(1)`, as the legacy emitter makes. A literal's decoded bytes enter
## the program's literal table (`prog_lit` -> `OpAddrSym`) and its length is a constant (`ib_strlit_addr`
## refuses a literal whose bytes cannot be decoded). #2240: any other message is a `str` value, whose
## pointer and length are read from its view (`ib_str_words`); one that is no `str` the builder
## makes is refused, and the legacy emitter prints it (#1949). The call diverges: `term` is set, and
## `ib_bx_callv` returns `CoVoid` with the value dead (D2).
ib_bx_panic := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), na : usize, ah : Option(ptr(mut Arg))) -> CallOut {
  if na == 1 {
    match ah {
      Some(ap) => {
        a0 := deref(arg_p(ap))
        ae : ptr(Expr) = a0.e
        match deref(ae) {
          Expr::StrLit(ss, sl, lbl, ps, pn) => {
            po : Option(VRegId) = ib_strlit_addr(bp, a, ss, sl, lbl)
            match po { Some(pa) => { return ib_panic_abort(bp, a, e, pa, Option(VRegId).None, sl) }; None => {} }
          }
          Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::StructLit
            | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::ArrayLit | Expr::Index
            | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked
            | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop | Expr::Call => {
            wo : Option(IbStrW) = ib_str_words(bp, a, e, ae, Option(IbVEl).Some(ib_str_el()))
            match wo { Some(w) => { return ib_panic_abort(bp, a, e, w.p, Option(VRegId).Some(w.n), 0) }; None => { return CallOut.CoRefused } }
          }
        }
      }
      None => {}
    }
  }
  ib_refuse_call(bp, e, NyWhy.NwOutside, Construct.ECallBuiltin)
  CallOut.CoRefused
}
## After the call `e` of a function that never returns: the block ends there (`never_end`).
ib_never_end := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr)) {
  never_end(ib_b_f(bp), a, ib_span_of(bp, e))
  ib_b_set_term(bp, true)
}
## Is `e` a call that never returns: of `panic`, or of a function of type `Never`? Then it is built (or
## refused) here, for a position whose value is no vreg, and there is no value to go on with.
ib_diverging_call := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr)) -> bool {
  match deref(e) {
    Expr::Call(cs, cl, na, ah) => {
      mut never := lower_layout::intrinsic_callee(ib_b_decls(bp), ib_b_src(bp), cs, cl) == "panic"
      if not never {
        ce : IbCallee = ib_callee(bp, a, cs, cl)
        match ce {
          CeFn(i) => { never = decl_never(ib_b_decls(bp), ib_b_src(bp), deref(ib_decl_ptr(ib_b_decls(bp), usize(i)))) }
          CeGen(i) => { never = decl_never(ib_b_decls(bp), ib_b_src(bp), deref(ib_decl_ptr(ib_b_decls(bp), usize(i)))) }
          CeNo(c) => {}
        }
      }
      if never { co : CallOut = ib_call(bp, a, e, cs, cl, na, ah) }
      return never
    }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::StructLit | Expr::Field
      | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try
      | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef
      | Expr::Bitcast | Expr::Loop => {}
  }
  false
}
## May the build go on after a branch that answered `ok`: it left a value, or it diverged?
ib_branch_ok := fn(bp : ptr(mut IbB), ok : bool) -> bool { ok or (ib_b_term(bp) and not ib_b_failed(bp)) }
## The abort of `panic`: `write(2, pa, len)`, then `exit(1)`. The length is `lno`, or the constant `sl` of a
## literal message.
ib_panic_abort := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), pa : VRegId, lno : Option(VRegId), sl : usize) -> CallOut {
  f := ib_b_f(bp)
  ## `write(2, ptr, len)`: syscall 1 on x86_64 (rax=1, rdi=2, rsi=ptr, rdx=len).
  nr_w := ib_konst(bp, a, ib_ks_i64(Sgn.SgU), 1)
  fd := ib_konst(bp, a, ib_ks_i64(Sgn.SgU), 2)
  mut ln : VRegId = fd
  match lno { Some(l) => { ln = l }; None => { ln = ib_konst(bp, a, ib_ks_i64(Sgn.SgU), i64(sl)) } }
  mut wt := inst0(Op.OpSyscall)
  wt.tk = TrapKind.TkPanic
  set_a(wt, o_vreg(nr_w))
  s0 := pool_push(f, a, usize(fd))
  wt.pool = s0
  s1 := pool_push(f, a, usize(pa))
  s2 := pool_push(f, a, usize(ln))
  wt.n = 3
  i1 := emit(f, a, wt)
  ## `exit(1)`: syscall 60 on x86_64 (rax=60, rdi=1).
  nr_e := ib_konst(bp, a, ib_ks_i64(Sgn.SgU), 60)
  ec := ib_konst(bp, a, ib_ks_i64(Sgn.SgU), 1)
  mut et := inst0(Op.OpSyscall)
  et.tk = TrapKind.TkPanic
  set_a(et, o_vreg(nr_e))
  s3 := pool_push(f, a, usize(ec))
  et.pool = s3
  et.n = 1
  i2 := emit(f, a, et)
  ## The exit syscall never returns, but the verifier needs a terminator to
  ## close the sequence (V7). An OpTrap after the exit is dead code.
  mut tt := inst0(Op.OpTrap)
  tt.tk = TrapKind.TkPanic
  set_span(tt, ib_span_of(bp, e))
  i3 := emit(f, a, tt)
  ib_b_set_term(bp, true)
  CallOut.CoVoid
}

## `B(v)` for a brand `B` with an in-scope `@convert` to it: Types §4.6 dispatch step (2) — "An in-scope
## `@convert` therefore precedes the brand crossing to a branded target … where a conversion matches,
## the site denotes the conversion" (TYP-14). `None` = no conversion matches (or it is the function being
## built, §4.6 Termination), so the caller takes the brand crossing. Which conversion is the legacy
## lower's own answer, `lower::convert_callee_excl` (#364), so the two paths cannot select differently.
##
## In a checked scope the site is an ordinary `call` of the conversion. Inside `unchecked` it must run the
## conversion's UNCHECKED instance (Comptime §7.5, CT-11: a function reading `verify.checked` "is
## instantiated per the verification mode of each call site"), and an IR symbol names a declaration, not
## a mode instance of one; a plain `call` here would run the checked guard where the site wants none. So
## that site refuses the function, located at the call, and it keeps its target's legacy emission (D7):
## x86_64 calls the unchecked instance there, the twins are #1517's rows. A generic conversion is not
## built here either.
ib_call_brand_convert := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), cs : usize, cl : usize, na : usize, ah : Option(ptr(mut Arg))) -> Option(CallOut) {
  decls := ib_b_decls(bp)
  ## The operand is asked too (#1518): a conversion is selected by its parameter as well as its target.
  mut op : Option(ptr(Expr)) = Option(ptr(Expr)).None
  if na == 1 {
    match ah { Some(gq) => { ga := deref(arg_p(gq)); op = Option(ptr(Expr)).Some(ga.e) }; None => {} }
  }
  ci := lower::convert_callee_excl(decls, ib_b_src(bp), cs, cl, op, Option(usize).Some(ib_b_di(bp)))
  if ci < 0 { return Option(CallOut).None }
  cd : Decl = deref(ib_decl_ptr(decls, usize(ci)))
  if ib_b_unch(bp) or cd.is_generic {
    ib_refuse_call(bp, e, NyWhy.NwOutside, Construct.ECallConvert)
    return Option(CallOut).Some(CallOut.CoRefused)
  }
  Option(CallOut).Some(ib_call_decl(bp, a, e, usize(ci), na, ah))
}

## `T(x)` for a kernel integer or `bool` `T`. A literal argument is the constant at `T`, wrapped to its
## width inside `unchecked` (Types §9.2, CG-7; sema refuses one that does not fit in a checked scope).
## An integer is widened, or narrowed by `fit` (`narrow` trap) — `ext` inside `unchecked` (§4). A `bool`
## becomes 0 or 1.
ib_bx_conv := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), to : IbKS, na : usize, ah : Option(ptr(mut Arg))) -> Option(VRegId) {
  if na != 1 { return ib_no_call(bp, e, Construct.ECallCast) }
  a0 := deref(arg_at(ah, "argument list ended early"))
  if kty_is_float(to.ty) { return ib_bx_to_float(bp, a, e, to, a0.e) }
  if not kty_is_int(to.ty) { return ib_no_call(bp, e, Construct.ECallCast) }
  lk : VTy = sty_get_cur(a0.e)
  if vty_is_lit(lk) {
    nv : Option(i64) = ib_num_value(a0.e)
    match nv { Some(lv) => { c := ib_konst(bp, a, to, ib_canon(lv, to)); return Option(VRegId).Some(c) }; None => {} }
  }
  xv := ib_bx(bp, a, a0.e)?
  from : IbKS = ib_vreg_ks(ib_b_f(bp), xv)
  if kty_is_bool(from.ty) {
    res := ib_fresh(bp, a, to)
    ib_open_if(bp, a, xv)
    one := ib_konst(bp, a, to, 1)
    ib_mov(bp, a, res, one)
    ib_plain(bp, a, Op.OpElse)
    zero := ib_konst(bp, a, to, 0)
    ib_mov(bp, a, res, zero)
    ib_plain(bp, a, Op.OpEnd)
    return Option(VRegId).Some(res)
  }
  if kty_is_float(from.ty) { return ib_float_to_int(bp, a, e, xv, to) }
  if not kty_is_int(from.ty) { return ib_no_call(bp, e, Construct.ECallCast) }
  w := ib_ext_to(bp, a, xv, ib_ks_i64(from.sg))
  sp := ib_span_of(bp, e)
  nw := ib_narrow_to(bp, a, w, to, TrapKind.TkNarrow, sp)
  Option(VRegId).Some(nw)
}

## `shl/shr/rotl/rotr(v, n)` (Types §2.2, §3.2; OP-6). The value's type is sema's record of the call
## (its first operand's); the count is an integer, taken at 64 bits. A shift traps `shift_range` when
## `n >= N`, N the TYPE's width (a checked guard, Concurrency §6.1); inside `unchecked` it is the
## hardware shift (§6.2). `shr` is arithmetic on a signed type, logical on an unsigned one. A rotation
## is total (count mod N). A narrow type shifts at 64 bits and wraps back to its width (V3).
ib_bx_shift := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), sk : ShiftK, ah : Option(ptr(mut Arg))) -> Option(VRegId) {
  a0 := deref(arg_at(ah, "argument list ended early"))
  a1 := deref(arg_at(a0.next, "argument list ended early"))
  xv0 := ib_bx(bp, a, a0.e)?
  nv0 := ib_bx(bp, a, a1.e)?
  k := ib_int_ty(bp, e)?
  xv := ib_coerce(bp, a, xv0, k, a0.e)?
  nk : IbKS = ib_vreg_ks(ib_b_f(bp), nv0)
  if not kty_is_int(nk.ty) { return ib_no(bp, a1.e, NyWhy.NwDisagree) }
  nv := ib_ext_to(bp, a, nv0, ib_ks_i64(nk.sg))
  sp := ib_span_of(bp, e)
  if ib_shift_is_rot(sk) { rr := ib_rotate(bp, a, sk, k, xv, nv); return Option(VRegId).Some(rr) }
  f := ib_b_f(bp)
  io : Op = ib_shift_op(sk)
  if kty_eq(k.ty, Kty.KI64) {
    d := ib_fresh(bp, a, k)
    ox := o_vreg(xv)
    on := o_vreg(nv)
    if ib_b_unch(bp) { i1 := e_bin(f, a, io, Mode.MdHw, k.sg, k.ty, d, ox, on) }
    else { i2 := e_binc(f, a, io, k.sg, k.ty, d, ox, on, TrapKind.TkShiftRange, sp) }
    return Option(VRegId).Some(d)
  }
  wx := ib_ext_to(bp, a, xv, ib_ks_i64(k.sg))
  r := ib_shift_wide(bp, a, io, k, wx, nv, sp)
  wr := ib_wrap_to(bp, a, r, k)
  Option(VRegId).Some(wr)
}
## The 64-bit shift of a narrow `k` value `wx` (already widened) by `n`. Inside `unchecked` it is the
## hardware shift. Otherwise the guard is the TYPE's width, so the 64-bit shift after it is proven in
## range.
ib_shift_wide := fn(bp : ptr(mut IbB), in out a : rt::Arena, io : Op, k : IbKS, wx : VRegId, n : VRegId, sp : usize) -> VRegId {
  f := ib_b_f(bp)
  wk := ib_ks_i64(k.sg)
  if ib_b_unch(bp) {
    r := ib_fresh(bp, a, wk)
    ox := o_vreg(wx)
    on := o_vreg(n)
    i1 := e_bin(f, a, io, Mode.MdHw, wk.sg, wk.ty, r, ox, on)
    return r
  }
  over := ib_fresh(bp, a, ib_bool_ks())
  onv := o_vreg(n)
  onw := o_imm(i64(ib_ks_bits(k)))
  i2 := e_cmp(f, a, Cc.CcGe, Sgn.SgU, Kty.KI64, over, onv, onw)
  i3 := e_trap_if(f, a, over, TrapKind.TkShiftRange, sp, true)
  on2 := o_vreg(n)
  ib_proven(bp, a, io, wk, wx, on2)
}
## A rotation of `x : k` by the 64-bit count `n`. At 64 bits it is the `rotl`/`rotr` op. A narrow type
## rotates its N low bits: with `z` the value's bits zero-extended and `c = n mod N`,
## `rotl = (z << c) | (z >> (N - c))` (and the mirror for `rotr`), every shift proven in range because
## `c < N <= 32`; the result wraps back to the type (V3).
ib_rotate := fn(bp : ptr(mut IbB), in out a : rt::Arena, sk : ShiftK, k : IbKS, x : VRegId, n : VRegId) -> VRegId {
  f := ib_b_f(bp)
  if kty_eq(k.ty, Kty.KI64) {
    d := ib_fresh(bp, a, k)
    ox := o_vreg(x)
    on := o_vreg(n)
    io : Op = ib_shift_op(sk)
    i0 := e_bin(f, a, io, Mode.MdNone, Sgn.SgNone, k.ty, d, ox, on)
    return d
  }
  uk := ib_ks_i64(Sgn.SgU)
  bits := ib_ks_bits(k)
  wx := ib_ext_to(bp, a, x, ib_ks_i64(k.sg))
  ux := ib_ext_to(bp, a, wx, uk)
  z := ib_fresh(bp, a, uk)
  oux := o_vreg(ux)
  omask := o_imm(i64(shl(u64(1), bits) - 1))
  i1 := e_bin(f, a, Op.OpAnd, Mode.MdNone, Sgn.SgNone, Kty.KI64, z, oux, omask)
  un := ib_ext_to(bp, a, n, uk)
  c := ib_fresh(bp, a, uk)
  oun := o_vreg(un)
  ocm := o_imm(i64(bits - 1))
  i2 := e_bin(f, a, Op.OpAnd, Mode.MdNone, Sgn.SgNone, Kty.KI64, c, oun, ocm)
  nn := ib_konst(bp, a, uk, i64(bits))
  oc := o_vreg(c)
  rest := ib_proven(bp, a, Op.OpSub, uk, nn, oc)
  mut first : Op = Op.OpShl
  mut second : Op = Op.OpShr
  match sk {
    SkRotr => { first = Op.OpShr; second = Op.OpShl }
    SkRotl | SkShl | SkShr => {}
  }
  oc2 := o_vreg(c)
  lo := ib_proven(bp, a, first, uk, z, oc2)
  orest := o_vreg(rest)
  hi := ib_proven(bp, a, second, uk, z, orest)
  both := ib_fresh(bp, a, uk)
  olo := o_vreg(lo)
  ohi := o_vreg(hi)
  i3 := e_bin(f, a, Op.OpOr, Mode.MdNone, Sgn.SgNone, Kty.KI64, both, olo, ohi)
  sx := ib_ext_to(bp, a, both, ib_ks_i64(k.sg))
  ib_wrap_to(bp, a, sx, k)
}

## A direct call to a user function. Each argument takes its parameter's declared type (widened by
## `ib_coerce` when sema accepted a narrower integer); the result is sema's record of the call, and it
## must be the callee's declared result.
ib_call_user := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), cs : usize, cl : usize, na : usize, ah : Option(ptr(mut Arg))) -> CallOut {
  tpo : Option(IbTpl) = ib_print_tpl(bp, a, cs, cl, na)
  match tpo { Some(tp) => { return ib_print(bp, a, e, tp, ah) }; None => {} }
  ce : IbCallee = ib_callee_of(bp, a, cs, cl, na, ah)
  if not co_call_held(bp, a, ce, cs, cl, ah) { return ib_call_out(ib_no_call(bp, e, Construct.ECallOverload)) }
  match ce { CeFn(x) => { return ib_call_decl(bp, a, e, usize(x), na, ah) }; CeGen(g) => {}; CeNo(c) => {} }
  fo : Option(IbFull) = ib_omitted(bp, a, cs, cl, na, ah)
  match fo { Some(fc) => { return ib_call_full(bp, a, e, cs, cl, fc) }; None => {} }
  if ib_may_be_lib_call(bp, ce, na) {
    lo : IbLibCall = ib_lib_overload(bp, a, cs, cl, na, ah)
    match lo {
      LcPlain(li) => { return ib_call_decl(bp, a, e, li, na, ah) }
      LcGen(lc) => { return ib_call_generic(bp, a, e, cs, cl, lc.di, lc.na, Option(ptr(mut Arg)).Some(lc.ah)) }
      LcCmp(b) => {
        vo : Option(VRegId) = ib_bx_cmp(bp, a, e, b, ib_arg_expr(ah, 0), ib_arg_expr(ah, 1))
        match vo { Some(v) => { return CallOut.CoValue(v) }; None => { return CallOut.CoRefused } }
      }
      LcNone => {}
    }
  }
  match ce {
    CeGen(g2) => {
      to : Option(IbFull) = ta_omitted(bp, a, usize(g2), na, ah)
      match to { Some(tc) => { return ib_call_full(bp, a, e, cs, cl, tc) }; None => {} }
      return ib_call_generic(bp, a, e, cs, cl, usize(g2), na, ah)
    }
    CeNo(c2) => { ib_refuse_call(bp, e, NyWhy.NwOutside, c2) }
    CeFn(x2) => {}
  }
  CallOut.CoRefused
}
## Whether a call that resolved to `ce` is one `ib_lib_overload` decides: nothing on the calling module's
## chain binds its bare name, or it is a generic whose type argument the call leaves out.
ib_may_be_lib_call := fn(bp : ptr(mut IbB), ce : IbCallee, na : usize) -> bool {
  match ce {
    CeGen(g) => {
      d : Decl = deref(ib_decl_ptr(ib_b_decls(bp), usize(g)))
      na < d.arity
    }
    ## wildcard-ok: asks for ONE refusal cause among all of `Construct`; a new cause is not an unbound name
    CeNo(c) => { match c { ECallUnbound => { true }; _ => { false } } }
    CeFn(x) => { false }
  }
}
## The library functions a `print("…{}…", args…)` call is built from: `std::io::print`, which writes one
## `str`, and the generic `std::fmt::print_one`, which renders one value.
IbTpl := struct { wr : usize, one : usize }
## Is the call `[cs, cs+cl)` one of `std::fmt::print` (Functions §7.1)? Asked of the predicate the legacy
## expansion asks (`lower::variadic_print_target`), after the name, which almost every call fails.
ib_print_tpl := fn(bp : ptr(mut IbB), in out a : rt::Arena, cs : usize, cl : usize, na : usize) -> Option(IbTpl) {
  none := Option(IbTpl).None
  src := ib_b_src(bp)
  nm : IbSpan = ib_last_segment(src, cs, cl)
  if str_at((src + nm.s), nm.n) != "print" or ib_name_local(bp, cs, cl) { return none }
  decls := ib_b_decls(bp)
  bv : IbB = deref(bp)
  vi : i64 = lower::variadic_print_target(decls, src, cs, cl, na, bv.mod_s, bv.mod_n, a)
  if vi < 0 or not ib_decl_named(decls, src, usize(vi), "std__fmt", "print") { return none }
  wo : Option(usize) = ib_decl_of_mod(decls, src, "std__io", "print")
  oo : Option(usize) = ib_decl_of_mod(decls, src, "std__fmt", "print_one")
  match wo {
    Some(w) => { match oo { Some(o) => { return Option(IbTpl).Some(IbTpl(wr = w, one = o)) }; None => {} } }
    None => {}
  }
  none
}
ib_decl_named := fn(decls : ptr(rt::Vec), src : ptr(u8), i : usize, md : str, nm : str) -> bool {
  d : Decl = deref(ib_decl_ptr(decls, i))
  d.is_fn and str_at((src + d.name_start), d.name_len) == nm and str_at((src + d.mod_start), d.mod_len) == md
}
## The one function `nm` that module `md` declares.
ib_decl_of_mod := fn(decls : ptr(rt::Vec), src : ptr(u8), md : str, nm : str) -> Option(usize) {
  cnt := rt::vec_len(deref(decls))
  mut r := Option(usize).None
  mut i : usize = 0
  while i < cnt {
    if ib_decl_named(decls, src, i, md, nm) {
      match r { Some(x) => { return Option(usize).None }; None => { r = Option(usize).Some(i) } }
    }
    i = i + 1
  }
  r
}
## `print("a {} b", x)` in statement position (Functions §7.1, Stdlib appendix §2.7): the template's literal
## runs and its arguments are written in order, each by one library call. `{{` and `}}` are a brace each. A
## brace that comes from an escape (`\x7b`) is text. Anything but a literal template whose holes are as many
## as the arguments is refused, and so is an argument whose type sema did not record (`ib_print_hole`).
ib_print := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), t : IbTpl, ah : Option(ptr(mut Arg))) -> CallOut {
  src := ib_b_src(bp)
  f0 := deref(arg_at(ah, "argument list ended early"))
  match deref(f0.e) {
    Expr::StrLit(ss, sl, lbl, ps, pn) => {
      if pn != 0 { ib_refuse_call(bp, e, NyWhy.NwOutside, Construct.ECallArity); return CallOut.CoRefused }
      bo : Option(VRegId) = ib_strlit_addr(bp, a, ss, sl, lbl)
      match bo {
        Some(base) => {
          mut args : Option(ptr(mut Arg)) = f0.next
          ## `i` counts the literal's source bytes, `n` the bytes they stand for, `from` where the run began.
          mut i : usize = 0
          mut n : usize = 0
          mut from : usize = 0
          while n < sl {
            lb : lower_layout::LitByte = lower_layout::str_lit_byte(src, ss, i)
            mut two := ""
            if lb.w == 1 and n + 1 < sl { two = str_at((src + ss + i), 2) }
            if two == "{{" or two == "}}" {
              if not ib_print_run(bp, a, t, base, from, n + 1 - from) { return CallOut.CoRefused }
              i = i + 2
              n = n + 2
              from = n
            } else if two == "{}" {
              if not ib_print_run(bp, a, t, base, from, n - from) { return CallOut.CoRefused }
              match args {
                Some(gq) => {
                  g := deref(arg_p(gq))
                  if not ib_print_hole(bp, a, t, g.e) { return CallOut.CoRefused }
                  args = g.next
                }
                None => { ib_refuse_call(bp, e, NyWhy.NwOutside, Construct.ECallArity); return CallOut.CoRefused }
              }
              i = i + 2
              n = n + 2
              from = n
            } else {
              i = i + lb.w
              n = n + 1
            }
          }
          match args { Some(gx) => { ib_refuse_call(bp, e, NyWhy.NwOutside, Construct.ECallArity); return CallOut.CoRefused }; None => {} }
          if not ib_print_run(bp, a, t, base, from, n - from) { return CallOut.CoRefused }
          return CallOut.CoVoid
        }
        None => {}
      }
    }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit
      | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::ArrayLit | Expr::Index | Expr::Try
      | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef
      | Expr::Bitcast | Expr::Loop => {}
  }
  ib_refuse_expr(bp, f0.e, NyWhy.NwOutside)
  CallOut.CoRefused
}
## Write the `n` bytes at `base + from`, a run of the template; an empty run makes no call.
ib_print_run := fn(bp : ptr(mut IbB), in out a : rt::Arena, t : IbTpl, base : VRegId, from : usize, n : usize) -> bool {
  if n == 0 { return true }
  fr := ib_new_obj(bp, a, ib_view_st())
  at := ib_konst(bp, a, ib_ks_i64(Sgn.SgU), i64(from))
  pv := ib_gep(bp, a, base, at, 1)
  ib_store_field(bp, a, fr, ib_view_ptr_fld(), pv)
  lv := ib_konst(bp, a, ib_ks_i64(Sgn.SgU), i64(n))
  ib_store_field(bp, a, fr, ib_view_len_fld(), lv)
  d : Decl = deref(ib_decl_ptr(ib_b_decls(bp), t.wr))
  rk : Option(IbKS) = ib_type_ks(ib_b_decls(bp), ib_b_src(bp), d.ret_ts, d.ret_tl)
  match rk {
    Some(kr) => {
      dnm := str_at((ib_b_src(bp) + d.name_start), d.name_len)
      f := ib_b_f(bp)
      av := ib_addr_obj(bp, a, fr)
      mut it := inst0(Op.OpCall)
      sym := prog_sym(ib_b_p(bp), a, t.wr, dnm.ptr, dnm.len)
      ocallee := o_sym(sym)
      set_a(it, ocallee)
      it.pool = pool_push(f, a, usize(av))
      it.n = 1
      rv := ib_fresh(bp, a, kr)
      set_dst(it, rv)
      i0 := emit(f, a, it)
      true
    }
    None => { false }
  }
}
## How the argument of a hole is written: a `str` as it is, a value whose type is spelled by `print_one(T, x)`,
## and an integer whose type has no spelling by the function of its signedness, which writes the same digits.
IbHole := enum { HoStr, HoType(IbSpan), HoInt, HoUint, HoNone }
## Render the argument `x` of a hole. The type is sema's record of `x`, never read off its shape; an
## unconstrained integer literal is the native signed integer (Types §9.1). A type that decides no renderer is
## refused, and so is a brand over `str`, `char` or `bool`, which none matches (#2418).
ib_print_hole := fn(bp : ptr(mut IbB), in out a : rt::Arena, t : IbTpl, x : ptr(Expr)) -> bool {
  decls := ib_b_decls(bp)
  src := ib_b_src(bp)
  h : IbHole = ib_hole_of(decls, src, x)
  mut di : Option(usize) = Option(usize).None
  mut rest : Option(ptr(mut Arg)) = Option(ptr(mut Arg)).Some(parser::gnode(ptr(a), Arg(e = x, next = Option(ptr(mut Arg)).None)))
  match h {
    HoStr => { di = Option(usize).Some(t.wr) }
    HoType(ts) => {
      di = Option(usize).Some(t.one)
      rest = Option(ptr(mut Arg)).Some(parser::gnode(ptr(a), Arg(e = parser::newnode(ptr(a), Expr.Var(ts.s, ts.n)), next = rest)))
    }
    HoInt => { di = ib_decl_of_mod(decls, src, "std__fmt", "print_one_int") }
    HoUint => { di = ib_decl_of_mod(decls, src, "std__io", "print_uint") }
    HoNone => {}
  }
  mut co := CallOut.CoRefused
  match di {
    Some(i) => {
      d : Decl = deref(ib_decl_ptr(decls, i))
      c := parser::newnode(ptr(a), Expr.Call(d.name_start, d.name_len, d.arity, rest))
      ## Each of them is declared `-> isize`; the result is dropped.
      sty_put_cur(c, vty_s(8))
      if d.is_generic { co = ib_call_generic(bp, a, c, d.name_start, d.name_len, i, d.arity, rest) }
      else { co = ib_call_decl(bp, a, c, i, d.arity, rest) }
      if ib_b_failed(bp) { return false }
    }
    None => {}
  }
  match co { CoValue(v) => { true }; CoVoid | CoAgg | CoRefused => { ib_refuse_expr(bp, x, NyWhy.NwOutside); false } }
}
ib_hole_of := fn(decls : ptr(rt::Vec), src : ptr(u8), x : ptr(Expr)) -> IbHole {
  sp : TySpell = sty_spell_get_cur(x)
  if spell_bytes_view(sp) { return IbHole.HoStr }
  if spell_is_text(sp) {
    if str_at((src + sp.s), sp.n) == "str" { return IbHole.HoStr }
    if lower::hole_brand_no_render(decls, src, sp.s, sp.n) { return IbHole.HoNone }
    return IbHole.HoType(IbSpan(s = sp.s, n = sp.n))
  }
  if spell_char_lit(sp) { return IbHole.HoNone }
  if spell_i64(sp) { return IbHole.HoInt }
  if sp.layers != 0 { return IbHole.HoNone }
  mut arith := false
  match deref(x) {
    ## A `char` literal and a folded constant are both a number without source digits, which the node does not
    ## tell apart; only a negative one is no `char`.
    Expr::Num(v, ns, nl) => { if nl == 0 and v >= 0 { return IbHole.HoNone }; return IbHole.HoInt }
    Expr::Bin(op, l, r) => { arith = true }
    Expr::BoolLit | Expr::Var | Expr::If | Expr::Match | Expr::Call | Expr::StructLit | Expr::Field | Expr::EnumLit
      | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try | Expr::FloatLit
      | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => {}
  }
  vt : VTy = sty_get_cur(x)
  match vt.cls {
    VcBool => { return ib_hole_builtin(decls, src, "base__bool", "bool") }
    VcLit => { return IbHole.HoInt }
    VcInt => {
      if sgn_eq(vt.sg, Sgn.SgS) { return IbHole.HoInt }
      if vt.bytes == 8 { return IbHole.HoUint }
      ## Four unsigned bytes may be a `char`, except as the result of arithmetic.
      if vt.bytes != 4 or arith { return IbHole.HoInt }
    }
    VcAbsent | VcUnknown | VcPtr | VcFloat | VcAgg => {}
  }
  IbHole.HoNone
}
## The library's declaration of a builtin type, whose name spells it.
ib_hole_builtin := fn(decls : ptr(rt::Vec), src : ptr(u8), md : str, nm : str) -> IbHole {
  cnt := rt::vec_len(deref(decls))
  mut i : usize = 0
  while i < cnt {
    d : Decl = deref(ib_decl_ptr(decls, i))
    if not d.is_fn and str_at((src + d.name_start), d.name_len) == nm and str_at((src + d.mod_start), d.mod_len) == md {
      return IbHole.HoType(IbSpan(s = d.name_start, n = d.name_len))
    }
    i = i + 1
  }
  IbHole.HoNone
}
## A call to a generic with its type arguments left out (Functions §2.4), written out in full: the
## declaration it names, and the argument list with each inferred type argument at its parameter's place.
IbFull := struct { di : usize, na : usize, ah : ptr(mut Arg) }
ib_call_full := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), cs : usize, cl : usize, fc : IbFull) -> CallOut {
  ## The legacy instance pass reads the call as written, where any function of the name may fit.
  if ib_nongen_namesake_fits(ib_b_decls(bp), ib_b_src(bp), deref(ib_decl_ptr(ib_b_decls(bp), fc.di)), Option(usize).None, true) {
    ib_refuse_call(bp, e, NyWhy.NwOutside, Construct.ECallGenericLegacy)
    return CallOut.CoRefused
  }
  ib_call_generic(bp, a, e, cs, cl, fc.di, fc.na, Option(ptr(mut Arg)).Some(fc.ah))
}
## What a bare call of a name that the library gives to one generic and to concrete functions (`hash(T, v)`
## and `hash(s : str)`, `eq(T, a, b)` and `eq(a : ptr(String), …)`) means (`ib_lib_overload`). `LcCmp`: the
## operator the call stands for, at a built-in scalar (Stdlib appendix §2.6: `a == b` and `eq(a, b)` are one).
IbLibCall := enum { LcNone, LcPlain(usize), LcGen(IbFull), LcCmp(AstBin) }
## The bare call `[cs, cs+cl)(ah)` (`ib_may_be_lib_call`) of a name that only library modules declare: once as
## a generic of one type parameter, and otherwise concrete. Written with its type argument it is the generic, when no concrete function takes as
## many arguments. Written without, the declared type of an argument whose parameter is spelled as the type
## parameter decides (Functions §2.4): the concrete function that takes it, else the generic at that type.
## An argument whose type is not known at its binding, or that a concrete function may take under another
## name of its type, is `LcNone`.
ib_lib_overload := fn(bp : ptr(mut IbB), in out a : rt::Arena, cs : usize, cl : usize, na : usize, ah : Option(ptr(mut Arg))) -> IbLibCall {
  if na == 0 or cs != 0 and str_at((ib_b_src(bp) + cs - 1), 1) == "." { return IbLibCall.LcNone }
  decls := ib_b_decls(bp)
  src := ib_b_src(bp)
  mut gi : Option(usize) = Option(usize).None
  mut rival := false
  cnt := rt::vec_len(deref(decls))
  th := lower_layout::lni_hash(src, cs, cl)
  je := lower_layout::lni_hi(decls, cnt, th)
  mut j := lower_layout::lni_lo(decls, cnt, th)
  while j < je {
    i := lower_layout::lni_at(decls, cnt, j)
    j = j + 1
    d : Decl = deref(ib_decl_ptr(decls, i))
    if d.name_len != cl or not streq(src, d.name_start, d.name_len, cs, cl) { continue }
    if d.kind != lower_layout::DECL_KIND_FN or not lower_layout::module_in_stdlib(d.mod_start, d.mod_len) { return IbLibCall.LcNone }
    if d.is_generic {
      match gi { Some(g0) => { return IbLibCall.LcNone }; None => { gi = Option(usize).Some(i) } }
    } else if d.arity == na { rival = true }
  }
  g : usize = match gi { Some(x) => { x }; None => { return IbLibCall.LcNone } }
  gd : Decl = deref(ib_decl_ptr(decls, g))
  if lower::tparam_count(decls, i64(g), src, a) != 1 { return IbLibCall.LcNone }
  if na == gd.arity {
    if rival { return IbLibCall.LcNone }
    return IbLibCall.LcGen(IbFull(di = g, na = na, ah = arg_at(ah, "argument list ended early")))
  }
  if na + 1 != gd.arity { return IbLibCall.LcNone }
  ib_lib_overload_at(bp, a, cs, cl, na, g, ib_tparam_arg_type(bp, a, g, ah), ah)
}
## The declared type of the first argument of a call that leaves the one type argument of the generic `g`
## out, among those whose parameter is spelled as the type parameter and whose binding declares a type.
ib_tparam_arg_type := fn(bp : ptr(mut IbB), in out a : rt::Arena, g : usize, ah : Option(ptr(mut Arg))) -> IbDeclTy {
  decls := ib_b_decls(bp)
  src := ib_b_src(bp)
  gd : Decl = deref(ib_decl_ptr(decls, g))
  tp : IbTps = ib_tps(decls, src, g, a)
  no := IrTArgs(ts = 0, tl = 0, ts2 = 0, tl2 = 0, ts3 = 0, tl3 = 0)
  gn : IbGenSub = ib_gen_names(src, gd, tp.i1, tp.i2, tp.i3, no)
  mut pp := gd.params_head
  mut ga : Option(ptr(mut Arg)) = ah
  mut k : usize = 0
  loop {
    match pp {
      Some(pq) => {
        pm := deref(param_p(pq))
        if k != tp.i1 {
          match ga {
            Some(gq) => {
              av := deref(arg_p(gq))
              if streq(src, pm.ts, pm.tl, gn.ns, gn.nl) {
                dt : IbDeclTy = ib_declared_type(bp, a, av.e)
                match dt { DtNone => {}; DtStr => { return dt }; DtSpan(x) => { return dt } }
              }
              ga = av.next
            }
            None => { break }
          }
        }
        k = k + 1
        pp = pm.next
      }
      None => { break }
    }
  }
  IbDeclTy.DtNone
}
## `ib_lib_overload` for the call of `na` arguments that leaves the type argument of the generic `g` out:
## `ty` is the type its argument is declared.
ib_lib_overload_at := fn(bp : ptr(mut IbB), in out a : rt::Arena, cs : usize, cl : usize, na : usize, g : usize, ty : IbDeclTy, ah : Option(ptr(mut Arg))) -> IbLibCall {
  decls := ib_b_decls(bp)
  src := ib_b_src(bp)
  mut ts := IbSpan(s = 0, n = 0)
  mut is_str := false
  mut is_ptr := false
  mut scalar := false
  mut named := false
  mut agg := false
  match ty {
    DtNone => { return IbLibCall.LcNone }
    DtStr => { is_str = true }
    DtSpan(x) => {
      ts = x
      is_str = ib_spells_str(src, x.s, x.n)
      ## A name that is neither a kernel scalar nor a declared aggregate may be a concrete parameter's type.
      ko : Option(IbKS) = ib_type_ks(decls, src, x.s, x.n)
      ## The kind is read through an alias, so `P := ptr(String)` is a pointer too.
      match ko { Some(k) => { is_ptr = kty_is_ptr(k.ty); scalar = not is_ptr }; None => { agg = ib_targ_agg(decls, src, x.s, x.n) or ib_targ_app(decls, src, x.s, x.n) } }
      named = ib_scalar_name(src, x.s, x.n)
      if not is_str and not is_ptr and not scalar and not agg { return IbLibCall.LcNone }
    }
  }
  no := IbTps(n = 0, i1 = na, i2 = na, i3 = na)
  cnt := rt::vec_len(deref(decls))
  th := lower_layout::lni_hash(src, cs, cl)
  je := lower_layout::lni_hi(decls, cnt, th)
  mut j := lower_layout::lni_lo(decls, cnt, th)
  while j < je {
    i := lower_layout::lni_at(decls, cnt, j)
    j = j + 1
    d : Decl = deref(ib_decl_ptr(decls, i))
    if d.is_generic or d.arity != na or d.name_len != cl or not streq(src, d.name_start, d.name_len, cs, cl) { continue }
    cp : IbSpan = ib_first_value_type(src, d, no)
    ## Three kinds of concrete parameter are told apart here: `str`, a built-in scalar by its name, and a
    ## pointer from anything but a pointer whose pointee may be the same.
    if ib_spells_str(src, cp.s, cp.n) {
      if is_str { return IbLibCall.LcPlain(i) }
    } else if ib_spells_ptr(src, cp.s, cp.n) {
      if is_ptr and not ib_ptr_differs(bp, cp, ts) { return IbLibCall.LcNone }
    } else if ib_scalar_name(src, cp.s, cp.n) {
      if scalar and not named { return IbLibCall.LcNone }
      if named and streq(src, cp.s, cp.n, ts.s, ts.n) { return ib_lib_cmp(src, d) }
    } else { return IbLibCall.LcNone }
  }
  if ts.n == 0 { ts = ib_own_str_targ(bp) }
  if ts.n == 0 { return IbLibCall.LcNone }
  t := IrTArgs(ts = ts.s, tl = ts.n, ts2 = 0, tl2 = 0, ts3 = 0, tl3 = 0)
  if not ib_targs_plain(decls, src, g, t, a) { return IbLibCall.LcNone }
  IbLibCall.LcGen(ib_full_args(decls, src, g, t, ah, a))
}
## Whether the pointer type `[c]` of a library function's parameter points at a struct and the pointer type
## `[t]` of an argument surely at another type: a built-in scalar, or another struct or enum. An alias
## (`String := strbuf::StrBuf`) is read as the type it names, and each name is the only type of its name.
ib_ptr_differs := fn(bp : ptr(mut IbB), c : IbSpan, t : IbSpan) -> bool {
  decls := ib_b_decls(bp)
  src := ib_b_src(bp)
  co : Option(IbSpan) = ib_pointee(bp, c.s, c.n)
  to : Option(IbSpan) = ib_pointee(bp, t.s, t.n)
  cn : IbSpan = match co { Some(x) => { x }; None => { return false } }
  tn : IbSpan = match to { Some(y) => { y }; None => { return false } }
  cp := lower_layout::targ_unalias(decls, src, cn.s, cn.n)
  tp := lower_layout::targ_unalias(decls, src, tn.s, tn.n)
  sc := lower_layout::struct_decl_of(decls, src, cp.s, cp.n)
  if sc < 0 or not ib_type_name_unique(decls, src, cp.s, cp.n) { return false }
  if ib_scalar_name(src, tp.s, tp.n) { return true }
  ib_targ_agg(decls, src, tp.s, tp.n) and ib_type_name_unique(decls, src, tp.s, tp.n) and lower_layout::struct_decl_of(decls, src, tp.s, tp.n) != sc
}
## The type argument of the instance being built that is spelled `str`, or an empty span: a `str` binding
## keeps no spelling of its type, and an instance is named by one.
ib_own_str_targ := fn(bp : ptr(mut IbB)) -> IbSpan {
  bv : IbB = deref(bp)
  no := IbSpan(s = 0, n = 0)
  t : IrTArgs = match bv.gen { Some(gp) => { deref(gp).t }; None => { return no } }
  if ib_spells_str(bv.src, t.ts, t.tl) { return IbSpan(s = t.ts, n = t.tl) }
  if ib_spells_str(bv.src, t.ts2, t.tl2) { return IbSpan(s = t.ts2, n = t.tl2) }
  if ib_spells_str(bv.src, t.ts3, t.tl3) { return IbSpan(s = t.ts3, n = t.tl3) }
  no
}
## Is `[s, s+n)` a built-in scalar's own name?
ib_scalar_name := fn(src : ptr(u8), s : usize, n : usize) -> bool {
  t := str_at((src + s), n)
  if t == "f64" or t == "f32" { return true }
  ko : Option(IbKS) = ib_name_ks(src, s, n)
  match ko { Some(k) => { not kty_is_ptr(k.ty) }; None => { false } }
}
## The comparison that the scalar overload `d` of `base::cmp` is, or `LcNone` for any other function.
ib_lib_cmp := fn(src : ptr(u8), d : Decl) -> IbLibCall {
  if str_at((src + d.mod_start), d.mod_len) != "base__cmp" { return IbLibCall.LcNone }
  nm := str_at((src + d.name_start), d.name_len)
  if nm == "eq" { return IbLibCall.LcCmp(AstBin.BEq) }
  if nm == "lt" { return IbLibCall.LcCmp(AstBin.BLt) }
  IbLibCall.LcNone
}
## The type a name's binding declares: a `str` view, a written type, or none that is known.
IbDeclTy := enum { DtNone, DtStr, DtSpan(IbSpan) }
ib_declared_type := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr)) -> IbDeclTy {
  match deref(e) {
    Expr::Var(s, n) => {
      if ib_names_global(bp, s, n) { return IbDeclTy.DtNone }
      b : IbBind = ib_lookup(bp, s, n)
      match b {
        BdVal(v, ts, tn) => { return if tn != 0 { IbDeclTy.DtSpan(IbSpan(s = ts, n = tn)) } else { IbDeclTy.DtNone } }
        BdStr(fr) => { return IbDeclTy.DtStr }
        BdAgg(af, asd, ats, atn) => { return IbDeclTy.DtSpan(ib_type_span_full(ib_b_src(bp), ats, atn)) }
        BdRef(rv, rsd, rts, rtn) => { return IbDeclTy.DtSpan(ib_type_span_full(ib_b_src(bp), rts, rtn)) }
        BdMem(mf, mns) => {}
        BdMemRef(mv, mrn) => {}
        BdArr(rf, rs, rn) => {}
        BdArrI(xf, xn, xes, xen) => {}
        BdArrRef(qv, qn, qes, qel) => {}
        BdView(wf, wes, wen) => {}
        BdNone => {}
      }
    }
    Expr::Num | Expr::BoolLit | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit | Expr::Field
      | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try
      | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef
      | Expr::Bitcast | Expr::Loop => {}
  }
  IbDeclTy.DtNone
}
## The full form of the call `[cs, cs+cl)(ah)` when it leaves out every type argument of a generic and the
## first value argument's type decides them all: that parameter is declared `G(T, …)` and the argument is an
## instance of the same `G`. A method form (`o.unwrap()`) is the same call (Modules §2). Every generic of that
## name with the right number of parameters is tried, and exactly one must match the argument's type; none,
## or two, is `None` and the call is refused as before. A name the function binds itself is no such call.
ib_omitted := fn(bp : ptr(mut IbB), in out a : rt::Arena, cs : usize, cl : usize, na : usize, ah : Option(ptr(mut Arg))) -> Option(IbFull) {
  none := Option(IbFull).None
  if na == 0 { return none }
  decls := ib_b_decls(bp)
  src := ib_b_src(bp)
  if ib_name_local(bp, cs, cl) and not ib_after_dot(src, cs) { return none }
  bn : IbSpan = ib_last_segment(src, cs, cl)
  cnt := rt::vec_len(deref(decls))
  th := lower_layout::lni_hash(src, bn.s, bn.n)
  je := lower_layout::lni_hi(decls, cnt, th)
  hd := deref(arg_at(ah, "argument list ended early"))
  mut rs := IbSpan(s = 0, n = 0)
  mut asked := false
  mut hits : usize = 0
  mut hit : usize = 0
  mut t := IrTArgs(ts = 0, tl = 0, ts2 = 0, tl2 = 0, ts3 = 0, tl3 = 0)
  mut j := lower_layout::lni_lo(decls, cnt, th)
  while j < je {
    i := lower_layout::lni_at(decls, cnt, j)
    d : Decl = deref(ib_decl_ptr(decls, i))
    if d.is_fn and d.is_generic and d.name_len == bn.n and streq(src, d.name_start, d.name_len, bn.s, bn.n) and d.arity > na {
      ntp := lower::tparam_count(decls, i64(i), src, a)
      if ntp <= 3 and d.arity == na + ntp {
        ## The argument's type is asked once, and only for a call some generic could answer.
        if not asked {
          asked = true
          sto : Option(IbSt) = ib_agg_type_of(bp, a, hd.e)
          match sto { Some(st) => { rs = ib_type_span_full(src, st.s, st.n) }; None => { return none } }
        }
        ti : IrTArgs = ib_infer_targs(decls, src, i, rs, a)
        if ti.tl != 0 {
          hits = hits + 1
          hit = i
          t = ti
        }
      }
    }
    j = j + 1
  }
  if hits != 1 or not ib_targs_plain(decls, src, hit, t, a) { return none }
  Option(IbFull).Some(ib_full_args(decls, src, hit, t, ah, a))
}
## Whether each inferred argument in `t` still means the same inside generic `gi`: none spells the name of
## one of its type parameters (a user type `E` given to `Result(T, E)`), and none names a struct or an enum
## that two modules declare, which the generic's own module would resolve on its own.
ib_targs_plain := fn(decls : ptr(rt::Vec), src : ptr(u8), gi : usize, t : IrTArgs, in out a : rt::Arena) -> bool {
  d : Decl = deref(ib_decl_ptr(decls, gi))
  tp : IbTps = ib_tps(decls, src, gi, a)
  g : IbGenSub = ib_gen_names(src, d, tp.i1, tp.i2, tp.i3, t)
  ib_targ_plain(decls, src, g, t.ts, t.tl) and ib_targ_plain(decls, src, g, t.ts2, t.tl2) and ib_targ_plain(decls, src, g, t.ts3, t.tl3)
}
ib_targ_plain := fn(decls : ptr(rt::Vec), src : ptr(u8), g : IbGenSub, s : usize, n : usize) -> bool {
  if ib_names_tparam(src, g, s, n) { return false }
  mut i : usize = 0
  while i < n {
    mut w : usize = 0
    while i + w < n and lower_layout::ll_ident_byte(src, s + i + w) { w = w + 1 }
    if w != 0 and ib_type_name_count(decls, src, s + i, w) > 1 { return false }
    i = i + w + 1
  }
  true
}
## The last `::` segment of a callee's span.
ib_last_segment := fn(src : ptr(u8), s : usize, n : usize) -> IbSpan {
  mut ts := s
  mut tn := n
  mut i : usize = 0
  while i + 1 < n {
    if str_at((src + s + i), 2) == "::" {
      ts = s + i + 2
      tn = n - i - 2
    }
    i = i + 1
  }
  IbSpan(s = ts, n = tn)
}
## The type arguments of generic `gi` that make its first value parameter's type the instance `[rs]`: the
## parameter is spelled `G(…)` over a type `G` declared once in the program, `rs` is an instance of that `G`,
## each type parameter among the parameter's arguments takes the argument at its place (the same one each
## time), and any other argument is spelled the same. `tl` is 0 when the types do not match so, or a type
## parameter is left without an argument.
ib_infer_targs := fn(decls : ptr(rt::Vec), src : ptr(u8), gi : usize, rs : IbSpan, in out a : rt::Arena) -> IrTArgs {
  no := IrTArgs(ts = 0, tl = 0, ts2 = 0, tl2 = 0, ts3 = 0, tl3 = 0)
  mut t := no
  d : Decl = deref(ib_decl_ptr(decls, gi))
  tp : IbTps = ib_tps(decls, src, gi, a)
  g : IbGenSub = ib_gen_names(src, d, tp.i1, tp.i2, tp.i3, no)
  ps : IbSpan = ib_first_value_type(src, d, tp)
  if ps.n == 0 { return no }
  pb := lower_layout::base_type_name(src, ps.s, ps.n)
  rb := lower_layout::base_type_name(src, rs.s, rs.n)
  if pb.n == ps.n or rb.n == rs.n { return no }
  pl : IbSpan = ib_last_segment(src, pb.s, pb.n)
  rl : IbSpan = ib_last_segment(src, rb.s, rb.n)
  if not streq(src, pl.s, pl.n, rl.s, rl.n) or not ib_type_name_unique(decls, src, pl.s, pl.n) { return no }
  mut k : usize = 0
  loop {
    pa := lower_layout::typearg_at(src, pb.s, pb.n, k)
    ra := lower_layout::typearg_at(src, rb.s, rb.n, k)
    if pa.n == 0 or ra.n == 0 {
      if pa.n != 0 or ra.n != 0 { return no }
      break
    }
    if streq(src, pa.s, pa.n, g.ns, g.nl) {
      if t.tl != 0 and not streq(src, t.ts, t.tl, ra.s, ra.n) { return no }
      t.ts = ra.s
      t.tl = ra.n
    } else if g.nl2 != 0 and streq(src, pa.s, pa.n, g.ns2, g.nl2) {
      if t.tl2 != 0 and not streq(src, t.ts2, t.tl2, ra.s, ra.n) { return no }
      t.ts2 = ra.s
      t.tl2 = ra.n
    } else if g.nl3 != 0 and streq(src, pa.s, pa.n, g.ns3, g.nl3) {
      if t.tl3 != 0 and not streq(src, t.ts3, t.tl3, ra.s, ra.n) { return no }
      t.ts3 = ra.s
      t.tl3 = ra.n
    } else {
      if not streq(src, pa.s, pa.n, ra.s, ra.n) { return no }
    }
    k = k + 1
  }
  if t.tl == 0 or (tp.n >= 2 and t.tl2 == 0) or (tp.n >= 3 and t.tl3 == 0) { return no }
  t
}
## The declared type of generic `d`'s first parameter that is no type parameter, as it is spelled.
ib_first_value_type := fn(src : ptr(u8), d : Decl, tp : IbTps) -> IbSpan {
  mut pp := d.params_head
  mut k : usize = 0
  loop {
    match pp {
      Some(pq) => {
        pm := deref(param_p(pq))
        if k != tp.i1 and k != tp.i2 and k != tp.i3 { return ib_type_span_full(src, pm.ts, pm.tl) }
        k = k + 1
        pp = pm.next
      }
      None => { break }
    }
  }
  IbSpan(s = 0, n = 0)
}
## The argument list `ah` of a call to generic `gi` with the type arguments `t` put in at their parameters'
## places. The value arguments are the call's own expressions, so each is still evaluated once, in order.
ib_full_args := fn(decls : ptr(rt::Vec), src : ptr(u8), gi : usize, t : IrTArgs, ah : Option(ptr(mut Arg)), in out a : rt::Arena) -> IbFull {
  d : Decl = deref(ib_decl_ptr(decls, gi))
  tp : IbTps = ib_tps(decls, src, gi, a)
  ## Built from the last argument back, as a list of `Arg` needs its tail first.
  mut rest : Option(ptr(mut Arg)) = Option(ptr(mut Arg)).None
  mut k : usize = d.arity
  while k > 0 {
    k = k - 1
    mut x : ptr(Expr) = ib_arg_expr(ah, 0)
    if k == tp.i1 { x = parser::newnode(ptr(a), Expr.Var(t.ts, t.tl)) }
    else if k == tp.i2 { x = parser::newnode(ptr(a), Expr.Var(t.ts2, t.tl2)) }
    else if k == tp.i3 { x = parser::newnode(ptr(a), Expr.Var(t.ts3, t.tl3)) }
    else { x = ib_arg_expr(ah, ib_value_pos(k, tp)) }
    rest = Option(ptr(mut Arg)).Some(parser::gnode(ptr(a), Arg(e = x, next = rest)))
  }
  IbFull(di = gi, na = d.arity, ah = arg_at(rest, "argument list ended early"))
}
## The position among the value arguments of parameter `k`, which is no type parameter.
ib_value_pos := fn(k : usize, tp : IbTps) -> usize {
  mut v := k
  if tp.i1 < k { v = v - 1 }
  if tp.n >= 2 and tp.i2 < k { v = v - 1 }
  if tp.n >= 3 and tp.i3 < k { v = v - 1 }
  v
}
## The expression of argument `i`.
ib_arg_expr := fn(ah : Option(ptr(mut Arg)), i : usize) -> ptr(Expr) {
  mut q := arg_at(ah, "argument list ended early")
  mut k : usize = 0
  while k < i {
    x := deref(arg_p(q))
    q = arg_at(x.next, "argument list ended early")
    k = k + 1
  }
  z := deref(arg_p(q))
  z.e
}
## Whether every type in `d`'s signature means, from the module being built, the declaration it means in
## `d`'s own module (`lower_layout::type_span_resolves_alike`, four levels of type arguments deep).
ib_sig_resolves_here := fn(bp : ptr(mut IbB), d : Decl) -> bool {
  decls := ib_b_decls(bp)
  src := ib_b_src(bp)
  if not lower_layout::type_span_resolves_alike(decls, src, d.ret_ts, d.ret_tl, d.mod_start, d.mod_len, 4) { return false }
  mut pp := d.params_head
  loop {
    match pp {
      Some(pq) => {
        pm := deref(param_p(pq))
        if not lower_layout::type_span_resolves_alike(decls, src, pm.ts, pm.tl, d.mod_start, d.mod_len, 4) { return false }
        pp = pm.next
      }
      None => { break }
    }
  }
  true
}
## The next position from `p` on that is neither whitespace nor in a `##` comment.
ib_attr_skip := fn(src : ptr(u8), p0 : usize) -> usize {
  mut p := p0
  loop {
    c := str_at((src + p), 1)
    if c == " " or c == "\n" or c == "\t" or c == "\r" { p = p + 1 }
    else if str_at((src + p), 2) == "##" { while str_at((src + p), 1) != "\n" { p = p + 1 } }
    else { return p }
  }
  p
}
## The position just past attribute `want` in the run of attributes before a value, which starts at `p0`.
pub ib_attr_find := fn(src : ptr(u8), p0 : usize, want : str) -> Option(usize) {
  mut p := ib_attr_skip(src, p0)
  while str_at((src + p), 1) == "@" {
    p = ib_attr_skip(src, p + 1)
    ws := p
    while lower_layout::ll_ident_byte(src, p) { p = p + 1 }
    if str_at((src + ws), p - ws) == want { return Option(usize).Some(p) }
    p = ib_attr_skip(src, p)
    if str_at((src + p), 1) == "(" {
      p = p + 1
      mut depth := 1
      while depth > 0 {
        c := str_at((src + p), 1)
        if c == "\"" {
          p = p + 1
          while str_at((src + p), 1) != "\"" { p = p + 1 }
        } else if c == "(" { depth = depth + 1 }
        else if c == ")" { depth = depth - 1 }
        p = p + 1
      }
    }
    p = ib_attr_skip(src, p)
  }
  Option(usize).None
}
## The attribute `want` of the value bound to the name `[name_s, name_s+name_l)`, as `ib_attr_find` answers.
pub ib_value_attr := fn(src : ptr(u8), name_s : usize, name_l : usize, want : str) -> Option(usize) {
  p := ib_attr_skip(src, name_s + name_l)
  if str_at((src + p), 2) != ":=" { return Option(usize).None }
  ib_attr_find(src, p + 2, want)
}
## Is the calling convention of the fn named at `[name_s, name_s+name_l)` C's on aarch64 (Functions §6.2): no
## `@abi` in its attribute run, or `@abi(c)` or `@abi(aapcs64)`? Another selector, a user-defined `Abi` value
## among them, names other registers, and so may one of those two names that the program declares itself. The
## parser keeps no selector, so it is read from the source.
ib_abi_is_aapcs64 := fn(decls : ptr(rt::Vec), src : ptr(u8), name_s : usize, name_l : usize) -> bool {
  ao : Option(usize) = ib_value_attr(src, name_s, name_l, "abi")
  match ao {
    None => { true }
    Some(q) => {
      mut p := ib_attr_skip(src, q)
      if str_at((src + p), 1) != "(" { return false }
      s := ib_attr_skip(src, p + 1)
      p = s
      while lower_layout::ll_ident_byte(src, p) { p = p + 1 }
      sel := str_at((src + s), p - s)
      if sel != "c" and sel != "aapcs64" { return false }
      n : IbNamed = ib_named_values(decls, src, sel)
      n.hits == 0 and str_at((src + ib_attr_skip(src, p)), 1) == ")"
    }
  }
}
## How many declarations of the program, functions aside, have the bare name `nm`, and the last of them.
IbNamed := struct { hits : usize, last : usize }
ib_named_values := fn(decls : ptr(rt::Vec), src : ptr(u8), nm : str) -> IbNamed {
  mut r := IbNamed(hits = 0, last = 0)
  cnt := rt::vec_len(deref(decls))
  mut i : usize = 0
  while i < cnt {
    d : Decl = deref(lower_ctx::decl_get(decls, i))
    if not d.is_fn and d.name_len == nm.len and str_at((src + d.name_start), d.name_len) == nm { r.hits = r.hits + 1; r.last = i }
    i = i + 1
  }
  r
}
## Does the type `[s, s+n)` of a C signature mean one thing in the whole program: a scalar's own name, a
## pointer, or a brand or alias whose name, and every name down to its scalar, is declared once?
## `ib_type_ks` asks a name with no regard for the module it is written in, and a struct `Id` here beside an
## `Id := u64` elsewhere must not be passed as a word.
ib_callc_ty_one := fn(decls : ptr(rt::Vec), src : ptr(u8), s0 : usize, n0 : usize) -> bool {
  mut s := s0
  mut n := n0
  mut depth : usize = 0
  while depth < 8 {
    ko : Option(IbKS) = ib_name_ks(src, s, n)
    match ko { Some(k) => { return true }; None => {} }
    if n > 4 and str_at((src + s), 4) == "ptr(" { return true }
    mut b := n
    while b > 0 and lower_layout::ll_ident_byte(src, s + b - 1) { b = b - 1 }
    r : IbNamed = ib_named_values(decls, src, str_at((src + s + b), n - b))
    if r.hits != 1 { return false }
    d : Decl = deref(lower_ctx::decl_get(decls, r.last))
    if d.kind != lower_layout::DECL_KIND_VALUE { return false }
    if d.arity == 1 and d.ret_tl != 0 { s = d.ret_ts; n = d.ret_tl }
    else if d.alias_tl != 0 { s = d.alias_ts; n = d.alias_tl }
    else { return false }
    depth = depth + 1
  }
  false
}
## What `call_c` carries of an `@extern` declaration, and what C may call of an `@export`ed function (its body
## reads its parameters and returns its result by the same rule): C's convention, no generic, at most
## `call_c_max` parameters, each one integer-class word passed by value (no float, aggregate or `out`
## parameter), and such a result or none. A C variadic's rest (`args : ...`, Functions §7.3) has no type to
## judge here: each argument it takes is judged at the call. The instruction keeps the declaration's types on
## its argument and result vregs, so a selector applies its target's C ABI and decides who extends a narrow
## integer.
pub ib_callc_sig_ok := fn(decls : ptr(rt::Vec), src : ptr(u8), d : Decl) -> bool {
  if d.is_generic or d.arity > call_c_max() { return false }
  if not ib_abi_is_aapcs64(decls, src, d.name_start, d.name_len) { return false }
  if d.ret_tl != 0 and not ib_callc_ty_ok(decls, src, d.ret_ts, d.ret_tl) { return false }
  mut pp := d.params_head
  loop {
    match pp {
      Some(pq) => {
        pm := deref(param_p(pq))
        rest := lower_attrs::type_is_variadic_rest(src, pm.ts, pm.tl)
        if not rest and (pm.pmode != 0 or not ib_callc_ty_ok(decls, src, pm.ts, pm.tl)) { return false }
        pp = pm.next
      }
      None => { break }
    }
  }
  true
}
ib_callc_ty_ok := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize) -> bool {
  if not ib_callc_ty_one(decls, src, s, n) { return false }
  ko : Option(IbKS) = ib_type_ks(decls, src, s, n)
  match ko { Some(k) => { call_c_ty_ok(k.ty) }; None => { false } }
}
## Whether the call of the `@extern` declaration `d` is built for a program with no legacy function
## (`aarch64-ir`, #2208). x86_64's own rule is `xc_on`.
ib_callc_on := fn(decls : ptr(rt::Vec), src : ptr(u8), d : Decl) -> bool {
  ap_all_ir() and ib_callc_sig_ok(decls, src, d)
}
## An argument the rest of a C variadic takes: at its own type, and an untyped integer literal at the
## target's native signed integer. Its slot is canonical, so C's default promotion to `int` is already done.
ib_callc_rest_arg := fn(bp : ptr(mut IbB), in out a : rt::Arena, ae : ptr(Expr)) -> Option(VRegId) {
  mut k : IbKS = ib_ks_i64(Sgn.SgS)
  if not vty_is_lit(sty_get_cur(ae)) { k = ib_ty(bp, ae)? }
  if not call_c_ty_ok(k.ty) and not (xc_sysv() and kty_is_float(k.ty)) { return ib_no(bp, ae, NyWhy.NwOutside) }
  ib_value_at(bp, a, ae, k)
}
## The most value arguments the builder passes in one call.
IB_MAX_ARGS : usize = 32
ib_call_decl := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), di : usize, na : usize, ah : Option(ptr(mut Arg))) -> CallOut {
  src := ib_b_src(bp)
  d : Decl = deref(ib_decl_ptr(ib_b_decls(bp), di))
  ## Only an Alatyr function with a body is called through the Alatyr convention; an extern is a
  ## `call_c`. More than `IB_MAX_ARGS` value arguments are outside the builder's subset;
  ## each selector has its own limit (x86_64 passes the words past its registers on the stack,
  ## #2125; aarch64 and riscv64 decline a call past their registers, and the twin stays legacy).
  ## A slice variadic takes any number of arguments past its fixed parameters (Functions §7.2).
  rest : Option(Param) = ib_rest_param(d)
  mut varia := false
  match rest { Some(rp) => { varia = true }; None => {} }
  ext := lower::extern_symbol(src, d.name_start, d.name_len).n != 0
  va := ext and lower_attrs::decl_is_variadic(d, src, a)
  if d.arity != na and (not varia and not va or na + 1 < d.arity) { ib_refuse_call(bp, e, NyWhy.NwOutside, Construct.ECallArity); return CallOut.CoRefused }
  if d.arity > IB_MAX_ARGS or na > IB_MAX_ARGS and not varia or va and na > call_c_max() and not xc_sysv() { ib_refuse_call(bp, e, NyWhy.NwOutside, Construct.ECallManyArgs); return CallOut.CoRefused }
  if ext and not ib_callc_on(ib_b_decls(bp), src, d) and not xc_on(bp, a, d) {
    ib_refuse_call(bp, e, NyWhy.NwOutside, Construct.ECallExtern)
    return CallOut.CoRefused
  }
  ## The callee's result and parameter types are resolved below, and the payloads bound out of them in
  ## the caller's arms, from the CALLER's module, while they are written in the callee's. A callee from
  ## another module whose signature names a struct or enum that does not mean the same declaration from
  ## here, or that is ambiguous from here, is not called from the IR: the caller stays legacy, rather
  ## than resolve another module's `Error` or reject a valid program as ambiguous (#1731's review, B1).
  ## A variadic's rest is no type to resolve; `ib_callc_sig_ok` and `xc_on` ask about the others.
  if not va and not ib_sig_resolves_here(bp, d) {
    ib_refuse_expr(bp, e, NyWhy.NwOutside)
    return CallOut.CoRefused
  }
  ## The result first: a callee whose result is not a kernel scalar is outside the subset, and sema's
  ## record of the call must be that result.
  mut res : Option(IbKS) = Option(IbKS).None
  ## Slice 3d: a one- or two-word struct result is received in a fresh frame object.
  mut agg : Option(IbSt) = Option(IbSt).None
  never := decl_never(ib_b_decls(bp), src, d)
  if d.ret_tl != 0 and not never {
    mut agg_ret := false
    mut rfc := false
    aro : IbAggRet = ib_agg_ret(ib_b_decls(bp), src, d.ret_ts, d.ret_tl, a, rfc)
    ib_note_folded(bp, rfc)
    match aro { ArWords(w) => { agg_ret = true }; ArNo(c) => {} }
    ## #1622: a view result is received in a fresh `{ptr, len}` object, whatever its elements.
    vro : Option(IbVEl) = ib_view_ty_el(bp, a, d.ret_ts, d.ret_tl)
    match vro { Some(vr) => { agg_ret = true; ib_call_view(bp, vr) }; None => {} }
    if agg_ret {
      rnw : usize = ib_run_words(ib_b_decls(bp), src, d.ret_ts, d.ret_tl)
      if rnw != 0 {
        agg = Option(IbSt).Some(ib_run_st(rnw))
        fn_set_agg_field(ib_b_f(bp))
      } else {
        match vro { Some(vr) => { agg = Option(IbSt).Some(ib_view_st()) }; None => { agg = ib_agg_named(bp, a, d.ret_ts, d.ret_tl) } }
      }
      match agg { Some(st) => {}; None => { ib_refuse_call(bp, e, NyWhy.NwOutside, Construct.ECallResultAgg); return CallOut.CoRefused } }
    } else {
      res = ib_call_result(bp, e, d)
      if ib_b_failed(bp) { return CallOut.CoRefused }
    }
  }
  ## The argument vregs are built first, then pushed onto the pool as one run.
  args := wb_new(a, 8)
  mut pp := d.params_head
  mut g : Option(ptr(mut Arg)) = ah
  loop {
    match g {
      Some(gq) => {
        ga := deref(arg_p(gq))
        ## An argument with no parameter left is a call sema would not accept; the builder refuses it
        ## rather than read past the list.
        match pp {
          Some(pq) => {
            pm := deref(param_p(pq))
            ## The slice variadic is the last parameter: its arguments are all that is left (below).
            if pm.pmode == 3 { break }
            c_rest := va and lower_attrs::type_is_variadic_rest(src, pm.ts, pm.tl)
            mut avo : Option(VRegId) = Option(VRegId).None
            if c_rest { avo = ib_callc_rest_arg(bp, a, ga.e) } else { avo = ib_arg(bp, a, e, d, pm, ga.e) }
            match avo { Some(av) => { k1 := wb_push(args, a, usize(av)) }; None => { return CallOut.CoRefused } }
            ## C's rest is the last parameter and takes every argument left.
            if not c_rest { pp = pm.next }
          }
          None => { return CallOut.CoRefused }
        }
        g = ga.next
      }
      None => { break }
    }
  }
  match rest {
    Some(rp) => {
      rvo : Option(VRegId) = ib_rest_arg(bp, a, e, rp, na + 1 - d.arity, g)
      match rvo { Some(rv0) => { k2 := wb_push(args, a, usize(rv0)) }; None => { return CallOut.CoRefused } }
    }
    None => {}
  }
  ## #1074: an `@inline` callee is substituted, never called (Codegen §3.5 item 3; Declarations §2.3
  ## classes the marker Semantic). Substituting here, before any target sees the call, is what keeps the
  ## rule in one place: no backend can emit a `call` the IR does not contain.
  match agg {
    Some(ist) => {}
    None => {
      if lower_attrs::fn_is_inline(src, d.name_start, d.name_len) {
        sub : Option(CallOut) = ib_inline_subst(bp, a, d, args, res)
        match sub { Some(co) => { return co }; None => {} }
      }
    }
  }
  f := ib_b_f(bp)
  mut op := Op.OpCall
  if ext { op = Op.OpCallC }
  mut it := inst0(op)
  dnm := str_at((src + d.name_start), d.name_len)
  sym := prog_sym(ib_b_p(bp), a, di, dnm.ptr, dnm.len)
  ocallee := o_sym(sym)
  set_a(it, ocallee)
  mut j : usize = 0
  while j < wb_len(args) {
    slot := pool_push(f, a, wb_get(args, j))
    if j == 0 { it.pool = slot }
    j = j + 1
  }
  it.n = wb_len(args)
  match agg {
    Some(rst) => {
      rf := ib_new_obj(bp, a, rst)
      set_dst_frame(it, rf)
      ia := emit(f, a, it)
      return CallOut.CoAgg(rf)
    }
    None => {}
  }
  match res {
    Some(kr) => {
      rv := ib_fresh(bp, a, kr)
      set_dst(it, rv)
      i := emit(f, a, it)
      return CallOut.CoValue(rv)
    }
    None => {}
  }
  i0 := emit(f, a, it)
  if never { ib_never_end(bp, a, e) }
  CallOut.CoVoid
}
## IR-40 (#1786): a call to generic function `di`, built as a call to its INSTANCE. The builder does not
## build the instance (a generic body stays `CGeneric`); it calls the one its target's legacy emitter
## defines. So the call names a symbol that carries the instance's written type arguments
## (`ir::prog_inst_sym`), and each selector either names it by its own legacy mangling, after checking
## that the instance is one its emitter defines, or declines the call, which keeps the caller legacy.
## The function is built only when the instance is fully determined by the call's own text and its
## signature is in the scalar convention:
## - every type parameter is passed explicitly (`decl_at(Decl, h)`), so the instance is the written
##   type arguments and nothing is inferred (Functions §2.4 lets the arguments be omitted; that call is
##   refused, `ECallGenericImplicit`); at most three of them, the most the legacy monomorphisers carry;
## - each written type argument is a type the call spells (`lower::type_arg_full_at`, the span the
##   legacy emitter mangles), not a local or parameter of the caller (`ECallGenericTArg`);
## - each value parameter and the result is, with the type parameters replaced by the written arguments,
##   a kernel scalar or a pointer, passed by value (`ECallGenericSig`). A pointer to a
##   type parameter is a pointer whatever the argument (`ptr(T)`); any other spelling that names a type
##   parameter (`Option(T)`, `[T; 4]`) is refused, and so is a signature type of another module that
##   does not resolve alike from here (#1731's rule, as `ib_sig_resolves_here`);
## - the callee is not a member of an overload set, an extern, or behind a `when` guard that does not fold to
##   true; an `@inline` one is substituted (`ib_inline_inst`).
## The value arguments are passed in order with the type arguments left out, as the legacy caller erases
## them. The result is checked against sema's record of the call, which substitutes the instance's
## arguments (docs/ir.md §3.8 item 8).
ib_call_generic := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), cs : usize, cl : usize, di : usize, na : usize, ah : Option(ptr(mut Arg))) -> CallOut {
  src := ib_b_src(bp)
  decls := ib_b_decls(bp)
  d : Decl = deref(ib_decl_ptr(decls, di))
  ntp := lower::tparam_count(decls, i64(di), src, a)
  if ntp == 0 or not lower_layout::gen_tparam_count_supported(i64(ntp)) { ib_refuse_call(bp, e, NyWhy.NwOutside, Construct.ECallGeneric); return CallOut.CoRefused }
  if lower_layout::generic_overload_set_count(decls, src, d.name_start, d.name_len, d.mod_start, d.mod_len) > 1 {
    ib_refuse_call(bp, e, NyWhy.NwOutside, Construct.ECallOverload)
    return CallOut.CoRefused
  }
  ## An instance has no C symbol: `ib_callc_sig_ok` refuses every generic extern.
  if lower::extern_symbol(src, d.name_start, d.name_len).n != 0 and not ib_callc_on(decls, src, d) { ib_refuse_call(bp, e, NyWhy.NwOutside, Construct.ECallExtern); return CallOut.CoRefused }
  ## The legacy emitter routes a generic call to a non-generic function of the same name when the
  ## arguments fit it (`lower::nongen_type_match`), a choice made from the argument's shape; the IR call
  ## would name the generic's instance instead. Such a namesake, in any module, refuses the call when it
  ## takes as many arguments as the call writes, or when it stands beside the callee in one module, which
  ## a qualified call reads as the function meant (`lower::generic_decl_of`).
  if ib_nongen_namesake_fits(decls, src, d, Option(usize).Some(na), ib_span_is_qualified(src, cs, cl)) { ib_refuse_call(bp, e, NyWhy.NwOutside, Construct.ECallGenericLegacy); return CallOut.CoRefused }
  if na != d.arity { ib_refuse_call(bp, e, NyWhy.NwOutside, Construct.ECallGenericImplicit); return CallOut.CoRefused }
  if na - ntp > IB_MAX_ARGS { ib_refuse_call(bp, e, NyWhy.NwOutside, Construct.ECallManyArgs); return CallOut.CoRefused }
  ## The instance a target defines is the one its legacy instance pass collected, and that pass binds a
  ## bare generic call by the LAST declaration of the name (`lower::generic_decl_of`), not by the calling
  ## module's scope. Where the two disagree (`decl_at` declared in five modules) the instance of `di` may
  ## not exist, so the call is refused: one instance symbol, never a second definition of a guess.
  bv : IbB = deref(bp)
  lgi : i64 = lower::generic_decl_of(decls, src, cs, cl, bv.mod_s, bv.mod_n, na, ah, a)
  if lgi != i64(di) { ib_refuse_call(bp, e, NyWhy.NwOutside, Construct.ECallGenericLegacy); return CallOut.CoRefused }
  tp : IbTps = ib_tps(decls, src, di, a)
  g : IbGenSub = ib_call_inst(bp, a, di, ah)
  t := g.t
  i1 := tp.i1
  i2 := tp.i2
  i3 := tp.i3
  if not ib_targ_written(bp, t.ts, t.tl) or (ntp >= 2 and not ib_targ_written(bp, t.ts2, t.tl2)) or (ntp >= 3 and not ib_targ_written(bp, t.ts3, t.tl3)) {
    ib_refuse_call(bp, e, NyWhy.NwOutside, Construct.ECallGenericTArg)
    return CallOut.CoRefused
  }
  ## The guard fold stops the compiler at `Option(bool)`, whose niche has no layout yet, so such a call is
  ## refused before it: a target that compiled the program still does.
  if expr_present(d.when_cond) and (lower_layout::is_bool_niche_pending(src, t.ts, t.tl) or lower_layout::is_bool_niche_pending(src, t.ts2, t.tl2) or lower_layout::is_bool_niche_pending(src, t.ts3, t.tl3)) {
    ib_refuse_call(bp, e, NyWhy.NwOutside, Construct.ECallGeneric)
    return CallOut.CoRefused
  }
  ## A `when` guard that does not fold to true leaves it open whether the instance exists (CT-4).
  ## So does one that compares a size the fold gets wrong (`lower::ir_guard_admits`).
  if expr_present(d.when_cond) and not lower::ir_guard_admits(d, decls, src, t.ts, t.tl, t.ts2, t.tl2, t.ts3, t.tl3, a) { ib_refuse_call(bp, e, NyWhy.NwOutside, Construct.ECallGeneric); return CallOut.CoRefused }
  ## The result first, as for a plain call.
  mut res : Option(IbKS) = Option(IbKS).None
  ## Slice 3 of #1994: a `-> T` result at a struct or enum argument is received in a fresh frame object,
  ## as a plain callee's aggregate result (`ib_call_decl`).
  mut agg : Option(IbSt) = Option(IbSt).None
  never := decl_never(decls, src, d)
  if d.ret_tl != 0 and not never {
    rko : Option(IbKS) = ib_gen_ks(bp, d, g, d.ret_ts, d.ret_tl)
    match rko {
      Some(kr) => {
        res = ib_call_result_is(bp, e, kr)
        if ib_b_failed(bp) { return CallOut.CoRefused }
      }
      None => {
        agg = ib_gen_agg_ret(bp, a, d, g)
        match agg { Some(rst) => {}; None => { ib_refuse_call(bp, e, NyWhy.NwOutside, Construct.ECallGenericSig); return CallOut.CoRefused } }
      }
    }
  }
  args := wb_new(a, 8)
  mut pp := d.params_head
  mut ga : Option(ptr(mut Arg)) = ah
  mut k : usize = 0
  loop {
    match pp {
      Some(pq) => {
        pm := deref(param_p(pq))
        match ga {
          Some(gq) => {
            av := deref(arg_p(gq))
            if k != i1 and k != i2 and k != i3 {
              if pm.pmode != 0 and not ast::param_by_place(pm) or ast::param_is_array(pm) { ib_refuse_call(bp, e, NyWhy.NwOutside, Construct.ECallGenericSig); return CallOut.CoRefused }
              ## #2358: an instance that takes an enum holding a narrow view, by value or behind a pointer, is
              ## emitted by the legacy path, so no such view goes to one (`ir::sig_has_narrow_view`).
              if enum_holds_narrow_view(decls, src, pm.ts, pm.tl, 0) { ib_refuse_call(bp, e, NyWhy.NwOutside, Construct.ECallGenericSig); return CallOut.CoRefused }
              wko : Option(IbKS) = ib_gen_ks(bp, d, g, pm.ts, pm.tl)
              match wko {
                Some(want) => {
                  mut vo : Option(VRegId) = Option(VRegId).None
                  if pm.pmode == 0 {
                    ## A method's value receiver of a `ptr(X)` parameter goes by the address of its place, at the
                    ## type the instance gives `X` (`ib_recv_ref`).
                    if wb_len(args) == 0 and ib_reads_as_receiver(src, cs, av.e) { vo = ib_recv_ref_at(bp, a, ib_inst_pointee(bp, a, g, d, pm), av.e, want) }
                    match vo { Some(v0) => {}; None => { if ib_b_failed(bp) { return CallOut.CoRefused }; vo = ib_value_at(bp, a, av.e, want) } }
                  } else {
                    ## An `out` / `in out` scalar takes the caller's place, at the type the instance gives it.
                    if ib_param_takes_place(bp, a, di, ah, pm) { vo = ib_scalar_place_arg(bp, a, av.e, want) }
                    match vo { Some(v0) => {}; None => { if not ib_b_failed(bp) { ib_refuse_call(bp, e, NyWhy.NwOutside, Construct.ECallArgMode) }; return CallOut.CoRefused } }
                  }
                  match vo { Some(v) => { k1 := wb_push(args, a, usize(v)) }; None => { return CallOut.CoRefused } }
                }
                None => {
                  ## Slice 3: a `T` parameter at a struct or enum argument takes the address of a
                  ## caller-owned copy (`ib_arg`), the instance's convention (`ib_build_inst`).
                  pao : Option(IbSpan) = ib_inst_agg_arg(decls, src, g, d.mod_start, d.mod_len, pm.ts, pm.tl, a)
                  match pao {
                    Some(pa) => {
                      if pm.pmode != 0 and ib_pair_local(bp, av.e) and ib_names_pair(bp, a, pa) and ib_wants_elems(bp, a, d, pa.s, pa.n) { ib_refuse_call(bp, e, NyWhy.NwOutside, Construct.ECallArgMode); return CallOut.CoRefused }
                      mut ps : Param = pm
                      ps.ts = pa.s
                      ps.tl = pa.n
                      ## the legacy instance reads a local view of `str`s from its pair, as it does a struct's address
                      mut ao : Option(VRegId) = if pm.pmode != 0 { ib_str_view_arg(bp, a, pa, av.e) } else { Option(VRegId).None }
                      match ao { Some(sa) => {}; None => { ao = ib_arg(bp, a, e, d, ps, av.e) } }
                      match ao { Some(v) => { k2 := wb_push(args, a, usize(v)) }; None => { return CallOut.CoRefused } }
                    }
                    None => {
                      ## A struct or enum that names no type parameter is the same in every instance: a plain
                      ## function's argument (`ib_arg`), when its name means the same from the caller's module.
                      if ib_names_tparam(src, g, pm.ts, pm.tl) or view_is_narrow(src, pm.ts, pm.tl) or not ib_gen_ty_alike(bp, d, pm) { ib_refuse_call(bp, e, NyWhy.NwOutside, Construct.ECallGenericSig); return CallOut.CoRefused }
                      no : Option(VRegId) = ib_arg(bp, a, e, d, pm, av.e)
                      match no { Some(v) => { k3 := wb_push(args, a, usize(v)) }; None => { return CallOut.CoRefused } }
                    }
                  }
                }
              }
            }
            ga = av.next
          }
          None => { return CallOut.CoRefused }
        }
        k = k + 1
        pp = pm.next
      }
      None => { break }
    }
  }
  if lower_attrs::fn_is_inline(src, d.name_start, d.name_len) { return ib_inline_inst(bp, a, e, di, g, args, res, agg) }
  f := ib_b_f(bp)
  mut it := inst0(Op.OpCall)
  dnm := str_at((src + d.name_start), d.name_len)
  sym := prog_inst_sym(ib_b_p(bp), a, di, dnm.ptr, dnm.len, src, t)
  ocallee := o_sym(sym)
  set_a(it, ocallee)
  mut j : usize = 0
  while j < wb_len(args) {
    slot := pool_push(f, a, wb_get(args, j))
    if j == 0 { it.pool = slot }
    j = j + 1
  }
  it.n = wb_len(args)
  match agg {
    Some(rst) => {
      rf := ib_new_obj(bp, a, rst)
      set_dst_frame(it, rf)
      ia := emit(f, a, it)
      return CallOut.CoAgg(rf)
    }
    None => {}
  }
  match res {
    Some(kr) => {
      rv := ib_fresh(bp, a, kr)
      set_dst(it, rv)
      i := emit(f, a, it)
      return CallOut.CoValue(rv)
    }
    None => {}
  }
  i0 := emit(f, a, it)
  if never { ib_never_end(bp, a, e) }
  CallOut.CoVoid
}
## The most `@inline` instances substituted one inside another. The marker on a recursive function is
## ill-formed (Codegen §3.5 item 3), so this only bounds a body the check let through.
IB_INLINE_MAX : usize = 8
## Codegen §3.5 item 3: the instance `g` of the `@inline` generic `di` is substituted at the call `e`, never
## called. `args` holds the value arguments, built left to right at the parameters' types, so each is
## evaluated once and before the body, as for a call; `res` / `agg` is the call's result, as a plain call's.
##
## The body is built into the caller's function by a builder state of its own (`ib_b_new`): its names, loops,
## module and type parameters are the callee's, so it cannot see or shadow a local of the caller. Its
## records are the instance's (`rec_enter_inst`). Refused, with the caller:
## - a parameter that is not a kernel scalar or a pointer passed by value;
## - a `return` or a `?` anywhere but as the last statement (`IbB.inl`): the caller's `ret` is not its own;
## - a checked operation at a call site inside the caller's `unchecked` region: the body is checked there
##   too, and the IR has no checked region inside an unchecked one (V10).
ib_inline_inst := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), di : usize, g0 : IbGenSub, args : ptr(mut WBuf), res : Option(IbKS), agg : Option(IbSt)) -> CallOut {
  bv : IbB = deref(bp)
  src := bv.src
  decls := bv.decls
  d : Decl = deref(ib_decl_ptr(decls, di))
  g := g0
  t := g.t
  tp : IbTps = ib_tps(decls, src, di, a)
  mut ok := bv.inl < IB_INLINE_MAX and ib_inst_targ_ok(decls, src, t.ts, t.tl)
  if tp.n >= 2 and not ib_inst_targ_ok(decls, src, t.ts2, t.tl2) { ok = false }
  if tp.n >= 3 and not ib_inst_targ_ok(decls, src, t.ts3, t.tl3) { ok = false }
  if ok and (ib_inst_spells_stmts(src, g, d.body_stmts) or (expr_present(d.value) and ib_inst_spells(src, g, d.value))) { ok = false }
  io : Option(usize) = lower::mono_inst_index(src, d.name_start, t.ts, t.tl, t.ts2, t.tl2, t.ts3, t.tl3)
  mut ii : usize = 0
  match io { Some(x) => { ii = x }; None => { ok = false } }
  if not ok { ib_refuse_call(bp, e, NyWhy.NwOutside, Construct.ECallGeneric); return CallOut.CoRefused }
  mut cb : IbB = ib_b_new(bv.f, bv.p, src, decls, d, di, a)
  cb.gen = Option(ptr(IbGenSub)).Some(ptr(g))
  cb.inl = bv.inl + 1
  cb.vr_struct = bv.vr_struct
  cp := ptr(mut cb)
  was_on := lower_layout::type_ref_mod_on()
  was_s := lower_layout::type_ref_mod_s()
  was_l := lower_layout::type_ref_mod_l()
  lower_layout::set_type_ref_module(d.mod_start, d.mod_len, lower::root_mod_s(), lower::root_mod_l())
  rec_enter_inst(InstId(ii))
  i0 := fn_ninst(bv.f)
  mut out : CallOut = CallOut.CoRefused
  if ib_inline_bind(cp, a, d, tp, g, args) { out = ib_inline_run(cp, a, d, res, agg) }
  rec_leave()
  if was_on { lower_layout::set_type_ref_module(was_s, was_l, lower::root_mod_s(), lower::root_mod_l()) } else { lower_layout::clear_type_ref_module() }
  fb : IbB = deref(cp)
  if fb.vr_seen { ib_b_saw_vr(bp) }
  if fb.failed { ib_refuse(bp, fb.fail_c, fb.fail_w, Option(u64).Some(fb.fail_s)); return CallOut.CoRefused }
  match out { CoRefused => { ib_refuse_call(bp, e, NyWhy.NwOutside, Construct.ECallGeneric) }; CoValue(v) => {}; CoVoid => {}; CoAgg(fr) => {} }
  if bv.unch and ib_has_checked_op(bv.f, i0) { ib_refuse_call(bp, e, NyWhy.NwOutside, Construct.ECallGeneric); return CallOut.CoRefused }
  out
}
## Bind the value parameters of the substituted `d` to the argument vregs, at the types the instance gives
## them, as `ib_build_inst` binds an instance's own. False when one is outside the convention.
ib_inline_bind := fn(bp : ptr(mut IbB), in out a : rt::Arena, d : Decl, tp : IbTps, g : IbGenSub, args : ptr(mut WBuf)) -> bool {
  bv : IbB = deref(bp)
  ib_scan_stmts(bp, a, d.body_stmts)
  ib_scan_opt(bp, a, d.value)
  mut pp := d.params_head
  mut k : usize = 0
  mut j : usize = 0
  loop {
    match pp {
      Some(pq) => {
        pm := deref(param_p(pq))
        if k != tp.i1 and k != tp.i2 and k != tp.i3 {
          if pm.pmode != 0 or ast::param_is_array(pm) { return false }
          pto : Option(IbInstTy) = ib_inst_ty(bv.decls, bv.src, g, pm.ts, pm.tl)
          match pto {
            Some(pt) => {
              mut bs := IbSpan(s = pt.s, n = pt.n)
              if ib_spells_ptr(bv.src, pm.ts, pm.tl) {
                psp : Option(IbSpan) = ib_sp(bp, a, pm.ts, pm.tl)
                match psp { Some(ps0) => { bs = ps0 }; None => { return false } }
              }
              pv := VRegId(wb_get(args, j))
              if ib_is_taken(bp, pm.ns, pm.nl) {
                if not ib_ks_word(pt.k) { return false }
                ib_mem_local(bp, a, pm.ns, pm.nl, pm.ns, pv)
              } else {
                ib_bind_typed(bp, a, pm.ns, pm.nl, pv, bs.s, bs.n)
              }
            }
            None => { return false }
          }
          j = j + 1
        }
        k = k + 1
        pp = pm.next
      }
      None => { break }
    }
  }
  true
}
## Build the body of the substituted `d` and answer its value: the statements, then its tail or the value of
## a `return` written last.
ib_inline_run := fn(bp : ptr(mut IbB), in out a : rt::Arena, d : Decl, res : Option(IbKS), agg : Option(IbSt)) -> CallOut {
  mut val : Option(ptr(Expr)) = Option(ptr(Expr)).None
  if expr_present(d.value) and not lower_layout::ex_is_no_tail(d.value) { val = Option(ptr(Expr)).Some(d.value) }
  mut h : Option(ptr(mut Stmt)) = d.body_stmts
  loop {
    match h {
      Some(hq) => {
        if ib_b_failed(bp) or ib_b_term(bp) { return CallOut.CoRefused }
        nx := stmt_next(hq)
        ro : Option(ptr(Expr)) = ib_return_value(hq)
        mut last := false
        match ro { Some(rv) => { if not stmt_any(nx) { val = ro; last = true } }; None => {} }
        if not last { ib_bs_one(bp, a, hq) }
        h = nx
      }
      None => { break }
    }
  }
  if ib_b_failed(bp) or ib_b_term(bp) { return CallOut.CoRefused }
  match val {
    Some(be) => {
      match res {
        Some(kr) => {
          vo : Option(VRegId) = ib_value_at(bp, a, be, kr)
          match vo { Some(v) => { return CallOut.CoValue(v) }; None => { return CallOut.CoRefused } }
        }
        None => {}
      }
      match agg {
        Some(st) => {
          ## Slice 20: a `str` result (`ib_view_st` names no type), in an object the caller may keep.
          if st.n == 0 {
            wo : Option(IbVObj) = ib_view_owned(bp, a, be, Option(IbVEl).Some(ib_str_el()))
            match wo { Some(w) => { return CallOut.CoAgg(w.fr) }; None => { return CallOut.CoRefused } }
          }
          oo : Option(IbObj) = ib_agg(bp, a, be, st)
          match oo { Some(o) => { return CallOut.CoAgg(o.fr) }; None => { return CallOut.CoRefused } }
        }
        None => {}
      }
      ib_bs_expr(bp, a, be)
      if ib_b_failed(bp) or ib_b_term(bp) { return CallOut.CoRefused }
      return CallOut.CoVoid
    }
    None => {}
  }
  match res { Some(kr) => { return CallOut.CoRefused }; None => {} }
  match agg { Some(st) => { return CallOut.CoRefused }; None => {} }
  CallOut.CoVoid
}
## The value the statement `h` returns, when it is a `return` with one.
ib_return_value := fn(h : ptr(mut Stmt)) -> Option(ptr(Expr)) {
  st := deref(stmt_p(Stmt, h))
  match st {
    Stmt::Return(rv, nx) => { if expr_present(rv) and not lower_layout::ex_is_no_tail(rv) { return Option(ptr(Expr)).Some(rv) } }
    Stmt::Assign | Stmt::ExprStmt | Stmt::If | Stmt::While | Stmt::Loop | Stmt::For | Stmt::Break | Stmt::Continue
      | Stmt::Unchecked | Stmt::FieldAssign | Stmt::DerefAssign | Stmt::FieldPathAssign | Stmt::IndexAssign
      | Stmt::Match | Stmt::IndexFieldAssign | Stmt::CompIf | Stmt::CompFor | Stmt::CompMatch | Stmt::CompForRange
      | Stmt::AllocWith => {}
  }
  Option(ptr(Expr)).None
}
## Whether an instruction of `f` from the `from`-th on is a checked operation (V10).
ib_has_checked_op := fn(f : ptr(mut IrFn), from : usize) -> bool {
  mut i := from
  while i < fn_ninst(f) {
    if inst_is_checked(fn_inst(f, i)) { return true }
    i = i + 1
  }
  false
}
## The instance a call of generic `di` with arguments `ah` names: the written type arguments at the
## positions of its first three `: type` parameters (`ib_tps`), each substituting that parameter's name.
## In an instance, an argument that is one of its own type parameters (`inner(T, v)`) is what that parameter
## is bound to; one that only names it (`inner(Option(T), v)`) is left empty, which refuses the call.
ib_call_inst := fn(bp : ptr(mut IbB), in out a : rt::Arena, di : usize, ah : Option(ptr(mut Arg))) -> IbGenSub {
  mut c : IbGenSub = ib_written_inst(ib_b_decls(bp), ib_b_src(bp), di, ah, a)
  bv : IbB = deref(bp)
  match bv.gen {
    Some(gp) => {
      g : IbGenSub = deref(gp)
      s1 : IbSpan = ib_own_targ(bv.src, g, c.t.ts, c.t.tl)
      s2 : IbSpan = ib_own_targ(bv.src, g, c.t.ts2, c.t.tl2)
      s3 : IbSpan = ib_own_targ(bv.src, g, c.t.ts3, c.t.tl3)
      c.t = IrTArgs(ts = s1.s, tl = s1.n, ts2 = s2.s, tl2 = s2.n, ts3 = s3.s, tl3 = s3.n)
    }
    None => {}
  }
  c
}
## The type argument `[s, s+n)` written in the body of instance `g`, as the instance reads it: a type
## parameter's own argument, itself when it names none, and the empty span for any other spelling.
ib_own_targ := fn(src : ptr(u8), g : IbGenSub, s : usize, n : usize) -> IbSpan {
  po : Option(IbSpan) = ib_tparam_arg(src, g, s, n)
  match po { Some(w) => { return w }; None => {} }
  if n != 0 and ib_names_tparam(src, g, s, n) { return IbSpan(s = 0, n = 0) }
  IbSpan(s = s, n = n)
}
ib_written_inst := fn(decls : ptr(rt::Vec), src : ptr(u8), di : usize, ah : Option(ptr(mut Arg)), in out a : rt::Arena) -> IbGenSub {
  d : Decl = deref(ib_decl_ptr(decls, di))
  tp : IbTps = ib_tps(decls, src, di, a)
  mut t := IrTArgs(ts = 0, tl = 0, ts2 = 0, tl2 = 0, ts3 = 0, tl3 = 0)
  t1 := lower::type_arg_full_at(ah, tp.i1, decls, src, a)
  t.ts = t1.s
  t.tl = t1.n
  if tp.n >= 2 {
    t2 := lower::type_arg_full_at(ah, tp.i2, decls, src, a)
    t.ts2 = t2.s
    t.tl2 = t2.n
  }
  if tp.n >= 3 {
    t3 := lower::type_arg_full_at(ah, tp.i3, decls, src, a)
    t.ts3 = t3.s
    t.tl3 = t3.n
  }
  ib_gen_names(src, d, tp.i1, tp.i2, tp.i3, t)
}
## The type parameters of generic `gi`: how many (`lower::tparam_count`), and the positions of the first
## three among its parameters, `arity` standing for one it does not have.
IbTps := struct { n : usize, i1 : usize, i2 : usize, i3 : usize }
ib_tps := fn(decls : ptr(rt::Vec), src : ptr(u8), gi : usize, in out a : rt::Arena) -> IbTps {
  d : Decl = deref(ib_decl_ptr(decls, gi))
  na := d.arity
  ntp := lower::tparam_count(decls, i64(gi), src, a)
  i1 := lower::tparam_idx(decls, i64(gi), src, a)
  i2 := if ntp >= 2 { lower::tparam_idx2(decls, i64(gi), src, a) } else { na }
  i3 := if ntp >= 3 { lower::tparam_idx3(decls, i64(gi), src, a) } else { na }
  IbTps(n = ntp, i1 = i1, i2 = i2, i3 = i3)
}
## Slice 3 of #1994: the struct or enum a call of generic `di` returns, when its result is spelled exactly
## as a type parameter whose written argument names one (`ib_inst_agg_arg`); asking emits nothing.
ib_gen_call_agg_type := fn(bp : ptr(mut IbB), in out a : rt::Arena, di : usize, na : usize, ah : Option(ptr(mut Arg))) -> Option(IbSt) {
  d : Decl = deref(ib_decl_ptr(ib_b_decls(bp), di))
  if d.ret_tl == 0 or na != d.arity { return Option(IbSt).None }
  g : IbGenSub = ib_call_inst(bp, a, di, ah)
  rao : Option(IbSpan) = ib_inst_ret_arg(ib_b_decls(bp), ib_b_src(bp), g, d, a)
  match rao { Some(ra) => { return ib_agg_named(bp, a, ra.s, ra.n) }; None => {} }
  Option(IbSt).None
}
## Slice 3 of #1994: the aggregate a call receives from instance `d` at `g`, when `d`'s result is spelled
## exactly as a type parameter whose written argument is a struct or enum in the result convention
## (`ib_agg_ret`, as `ib_build_inst` defines the instance). `None` otherwise: the call is refused.
ib_gen_agg_ret := fn(bp : ptr(mut IbB), in out a : rt::Arena, d : Decl, g : IbGenSub) -> Option(IbSt) {
  decls := ib_b_decls(bp)
  src := ib_b_src(bp)
  rao : Option(IbSpan) = ib_inst_ret_arg(decls, src, g, d, a)
  match rao {
    Some(ra) => {
      if ib_targ_str(decls, src, ra.s, ra.n) { return Option(IbSt).Some(ib_view_st()) }
      vro : Option(IbVEl) = ib_gen_ret_view(bp, a, ra)
      match vro { Some(vr) => { ib_mark_view(bp, vr); return Option(IbSt).Some(ib_view_st()) }; None => {} }
      mut rfc := false
      aro : IbAggRet = ib_agg_ret(decls, src, ra.s, ra.n, a, rfc)
      ib_note_folded(bp, rfc)
      match aro { ArWords(w) => { return ib_agg_named(bp, a, ra.s, ra.n) }; ArNo(c) => {} }
    }
    None => {}
  }
  Option(IbSt).None
}
## Whether a non-generic function or syscall declaration named like the generic `g` takes `na` arguments
## (`None`: any number), or, for a qualified call (`qual`), stands in the module of `g`.
ib_nongen_namesake_fits := fn(decls : ptr(rt::Vec), src : ptr(u8), g : Decl, na : Option(usize), qual : bool) -> bool {
  cnt := rt::vec_len(deref(decls))
  th := lower_layout::lni_hash(src, g.name_start, g.name_len)
  mut jc := lower_layout::lni_lo(decls, cnt, th)
  jce := lower_layout::lni_hi(decls, cnt, th)
  while jc < jce {
    d : Decl = deref(ib_decl_ptr(decls, lower_layout::lni_at(decls, cnt, jc)))
    named := streq(src, d.name_start, d.name_len, g.name_start, g.name_len)
    if named and not d.is_generic and (d.kind == lower_layout::DECL_KIND_FN or d.kind == lower_layout::DECL_KIND_SYSCALL) {
      mut fits := true
      match na { Some(n) => { fits = d.arity == n }; None => {} }
      if fits or qual and streq(src, d.mod_start, d.mod_len, g.mod_start, g.mod_len) { return true }
    }
    jc = jc + 1
  }
  false
}
## A written type argument `[s, s+n)`: a span the call spells, not a name the caller binds.
ib_targ_written := fn(bp : ptr(mut IbB), s : usize, n : usize) -> bool {
  if n == 0 { return false }
  not ib_name_local(bp, s, n)
}
## The names of a generic declaration's (first three) type parameters, each with the written argument
## that replaces it in the instance.
IbGenSub := struct { ns : usize, nl : usize, ns2 : usize, nl2 : usize, ns3 : usize, nl3 : usize, t : IrTArgs }
ib_gen_names := fn(src : ptr(u8), d : Decl, i1 : usize, i2 : usize, i3 : usize, t : IrTArgs) -> IbGenSub {
  mut g := IbGenSub(ns = 0, nl = 0, ns2 = 0, nl2 = 0, ns3 = 0, nl3 = 0, t = t)
  mut pp := d.params_head
  mut k : usize = 0
  loop {
    match pp {
      Some(pq) => {
        pm := deref(param_p(pq))
        if k == i1 { g.ns = pm.ns; g.nl = pm.nl }
        if k == i2 { g.ns2 = pm.ns; g.nl2 = pm.nl }
        if k == i3 { g.ns3 = pm.ns; g.nl3 = pm.nl }
        k = k + 1
        pp = pm.next
      }
      None => { break }
    }
  }
  g
}
## Does the type of parameter `pm` of generic `d` mean the same declaration from the caller's module?
ib_gen_ty_alike := fn(bp : ptr(mut IbB), d : Decl, pm : Param) -> bool {
  bv : IbB = deref(bp)
  if d.mod_len == bv.mod_n and streq(bv.src, d.mod_start, d.mod_len, bv.mod_s, bv.mod_n) { return true }
  lower_layout::type_span_resolves_alike(bv.decls, bv.src, pm.ts, pm.tl, d.mod_start, d.mod_len, 4)
}
## The kernel type of the instance's spelling `[s, s+n)` from generic declaration `d`: a bare type
## parameter is its written argument (resolved here, where the call wrote it); a pointer is a pointer
## whatever its pointee names; any other spelling must name no type parameter, and from another module
## must resolve alike from here. `None` is outside the scalar convention.
ib_gen_ks := fn(bp : ptr(mut IbB), d : Decl, g : IbGenSub, s : usize, n : usize) -> Option(IbKS) {
  decls := ib_b_decls(bp)
  src := ib_b_src(bp)
  mut ws := s
  mut wn := n
  wo : Option(IbSpan) = ib_tparam_arg(src, g, s, n)
  match wo {
    Some(w) => { ws = w.s; wn = w.n }
    None => {
      bn := lower_layout::base_type_name(src, s, n)
      is_ptr := bn.n == 3 and str_at((src + bn.s), 3) == "ptr"
      if not is_ptr {
        if ib_names_tparam(src, g, s, n) { return Option(IbKS).None }
        bv : IbB = deref(bp)
        same_mod := d.mod_len == bv.mod_n and streq(src, d.mod_start, d.mod_len, bv.mod_s, bv.mod_n)
        if not same_mod and not lower_layout::type_span_resolves_alike(decls, src, s, n, d.mod_start, d.mod_len, 4) { return Option(IbKS).None }
      }
    }
  }
  ib_type_ks(decls, src, ws, wn)
}
## Whether the type spelling `[s, s+n)` names `[ns, ns+nl)` as a whole identifier.
ib_span_names := fn(src : ptr(u8), s : usize, n : usize, ns : usize, nl : usize) -> bool {
  if nl == 0 or nl > n { return false }
  mut i : usize = 0
  while i + nl <= n {
    before_ok := i == 0 or not lower_layout::ll_ident_byte(src, s + i - 1)
    after_ok := i + nl == n or not lower_layout::ll_ident_byte(src, s + i + nl)
    if before_ok and after_ok and streq(src, s + i, nl, ns, nl) { return true }
    i = i + 1
  }
  false
}
## #1074, step 1 of the sequencing recorded on the issue: substitute the `@inline` callee `d` at this call
## site. `args` holds the argument vregs, already built left to right at each parameter's declared type, so
## each argument is evaluated exactly once and before the body, as for a call. `res` is the call's result.
## `None` when this is not a shape the step substitutes: the call is then built as before, so no function
## the builder built before is refused now. The shape: a non-generic callee with a kernel result and
## kernel by-value parameters, whose body is ONE expression (a tail, or a lone `return e`) made only of
## literals, its own parameters, operators and `unchecked` (`ib_inline_expr_ok`). Such a body has no
## binding, no control transfer and no name but a parameter, so it cannot reach the caller's locals or
## return from the caller. It is built at the callee's own lexical mode (checked unless it writes
## `unchecked`). A call site inside the caller's `unchecked` region is not substituted: a checked body there
## is not expressible in the IR (V10 refuses a checked op in an unchecked region), so it stays a call.
ib_inline_subst := fn(bp : ptr(mut IbB), in out a : rt::Arena, d : Decl, args : ptr(mut WBuf), res : Option(IbKS)) -> Option(CallOut) {
  if d.is_generic or ib_b_unch(bp) { return Option(CallOut).None }
  mut kr : IbKS = IbKS(ty = Kty.KNone, sg = Sgn.SgNone)
  match res { Some(k) => { kr = k }; None => { return Option(CallOut).None } }
  bo : Option(ptr(Expr)) = ib_inline_body(d)
  match bo {
    Some(be) => {
      if not ib_inline_params_ok(bp, d) or not ib_inline_expr_ok(bp, d, be) { return Option(CallOut).None }
      mark := ib_scope_mark(bp)
      mut pp := d.params_head
      mut j : usize = 0
      loop {
        match pp {
          Some(pq) => {
            pm := deref(param_p(pq))
            ib_bind_typed(bp, a, pm.ns, pm.nl, VRegId(wb_get(args, j)), pm.ts, pm.tl)
            j = j + 1
            pp = pm.next
          }
          None => { break }
        }
      }
      vo : Option(VRegId) = ib_bx(bp, a, be)
      ib_scope_drop(bp, mark)
      match vo {
        Some(v) => {
          cv : Option(VRegId) = ib_coerce(bp, a, v, kr, be)
          return Option(CallOut).Some(ib_call_out(cv))
        }
        None => { return Option(CallOut).Some(CallOut.CoRefused) }
      }
    }
    None => {}
  }
  Option(CallOut).None
}
## The one expression an `@inline` body consists of: its tail with no statement before it, or the value of
## a lone `return`.
ib_inline_body := fn(d : Decl) -> Option(ptr(Expr)) {
  has_tail := expr_present(d.value) and not lower_layout::ex_is_no_tail(d.value)
  match d.body_stmts {
    None => {
      if has_tail { return Option(ptr(Expr)).Some(d.value) }
      Option(ptr(Expr)).None
    }
    Some(h) => {
      if has_tail { return Option(ptr(Expr)).None }
      st := deref(stmt_p(Stmt, h))
      match st {
        Stmt::Return(rv, nx) => {
          match nx { Some(n2) => { return Option(ptr(Expr)).None }; None => {} }
          if expr_present(rv) { return Option(ptr(Expr)).Some(rv) }
          Option(ptr(Expr)).None
        }
        Stmt::Assign | Stmt::ExprStmt | Stmt::If | Stmt::While | Stmt::Loop | Stmt::For | Stmt::Break | Stmt::Continue
          | Stmt::Unchecked | Stmt::FieldAssign | Stmt::DerefAssign | Stmt::FieldPathAssign | Stmt::IndexAssign
          | Stmt::Match | Stmt::IndexFieldAssign | Stmt::CompIf | Stmt::CompFor | Stmt::CompMatch | Stmt::CompForRange
          | Stmt::AllocWith => { Option(ptr(Expr)).None }
      }
    }
  }
}
## Every parameter of `d` is a by-value kernel scalar whose address the body cannot take.
ib_inline_params_ok := fn(bp : ptr(mut IbB), d : Decl) -> bool {
  mut pp := d.params_head
  loop {
    match pp {
      Some(pq) => {
        pm := deref(param_p(pq))
        if pm.pmode != 0 { return false }
        pk : Option(IbKS) = ib_type_ks(ib_b_decls(bp), ib_b_src(bp), pm.ts, pm.tl)
        match pk { Some(k) => {}; None => { return false } }
        pp = pm.next
      }
      None => { break }
    }
  }
  true
}
## Whether `e`, in the body of `@inline` callee `d`, is built from literals, `d`'s own parameters, the
## operators and `unchecked` alone, each node carrying a kernel type sema recorded (what `ib_bx` builds it
## from, so an expression this accepts is not refused for a missing type).
ib_inline_expr_ok := fn(bp : ptr(mut IbB), d : Decl, e : ptr(Expr)) -> bool {
  t : VTy = sty_get_cur(e)
  ko : Option(IbKS) = ib_vty_ks(t)
  match ko { Some(k) => {}; None => { return false } }
  match deref(e) {
    Expr::Num(v, s, n) => { true }
    Expr::BoolLit(v) => { true }
    Expr::Var(s, n) => { ib_is_param_of(ib_b_src(bp), d, s, n) }
    Expr::Bin(op, l, r) => {
      bo : Option(AstBin) = ib_bin_of(op)
      match bo {
        ## `not x` is `Bin(not, x, _)`: the right operand is the parser's placeholder.
        Some(b) => {
          match b {
            BNot => { ib_inline_expr_ok(bp, d, l) }
            BAdd | BSub | BMul | BDiv | BRem | BBand | BBor | BBxor | BEq | BNe | BLt | BGt | BLe | BGe | BAnd | BOr => {
              ib_inline_expr_ok(bp, d, l) and ib_inline_expr_ok(bp, d, r)
            }
          }
        }
        None => { false }
      }
    }
    Expr::Unchecked(inner) => { ib_inline_expr_ok(bp, d, inner) }
    Expr::If | Expr::Match | Expr::Call | Expr::StructLit | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref
      | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField
      | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => { false }
  }
}
## #1632: does `b` name an `out` / `in out` array-shaped parameter of the function being built — the
## caller's place, written in place (`ast::param_array_by_place`)?
ib_arr_param_by_place := fn(bp : ptr(mut IbB), b : ptr(Expr)) -> bool {
  bv : IbB = deref(bp)
  vs := lower_layout::ex_var_ns(b)
  vn := lower_layout::ex_var_nl(b)
  if vn == 0 { return false }
  d : Decl = deref(ib_decl_ptr(bv.decls, bv.di))
  mut pp := d.params_head
  loop {
    match pp {
      Some(pq) => {
        pm := deref(param_p(pq))
        if pm.nl == vn and streq(bv.src, pm.ns, vn, vs, vn) { return ast::param_array_by_place(pm) }
        pp = pm.next
      }
      None => { break }
    }
  }
  false
}
## Whether the name `[s, s+n)` is one of `d`'s parameters.
ib_is_param_of := fn(src : ptr(u8), d : Decl, s : usize, n : usize) -> bool {
  mut pp := d.params_head
  loop {
    match pp {
      Some(pq) => {
        pm := deref(param_p(pq))
        if pm.nl == n and streq(src, pm.ns, n, s, n) { return true }
        pp = pm.next
      }
      None => { break }
    }
  }
  false
}
## The kernel result of callee `d`, which must be sema's record of the call `e`.
ib_call_result := fn(bp : ptr(mut IbB), e : ptr(Expr), d : Decl) -> Option(IbKS) {
  rk : Option(IbKS) = ib_type_ks(ib_b_decls(bp), ib_b_src(bp), d.ret_ts, d.ret_tl)
  match rk {
    Some(kr) => { return ib_call_result_is(bp, e, kr) }
    None => {}
  }
  ib_refuse_call(bp, e, NyWhy.NwOutside, Construct.ECallResult)
  Option(IbKS).None
}
ib_call_result_is := fn(bp : ptr(mut IbB), e : ptr(Expr), kr : IbKS) -> Option(IbKS) {
  ke := ib_ty(bp, e)?
  if ib_ks_eq(ke, kr) { return Option(IbKS).Some(kr) }
  ib_refuse_expr(bp, e, NyWhy.NwDisagree)
  Option(IbKS).None
}
## One argument `ae` of the call `e`, at its parameter `pm`'s declared kernel type.
ib_arg := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), cd : Decl, pm : Param, ae : ptr(Expr)) -> Option(VRegId) {
  pk : Option(IbKS) = ib_type_ks(ib_b_decls(bp), ib_b_src(bp), pm.ts, pm.tl)
  match pk {
    Some(want) => {
      ## A generic callee's parameter type names no scalar here (#1731's review, N4): a call to an instance
      ## asks the substituted type itself (`ib_gen_ks`, IR-40).
      if cd.is_generic { ib_refuse_expr(bp, ae, NyWhy.NwOutside); return Option(VRegId).None }
      if pm.pmode == 0 {
        ro : Option(VRegId) = ib_recv_ref(bp, a, e, pm, ae, want)
        match ro { Some(rv) => { return ro }; None => { if ib_b_failed(bp) { return ro } } }
        return ib_value_at(bp, a, ae, want)
      }
      ## #1626: a fixed-array parameter takes an address, the callee's convention (`ib_build_one`).
      ## #1632: which one is the parameter's direction (Functions §4.1, docs/ir.md §3.7). An `out` /
      ## `in out` one takes the caller's place itself: the array local, parameter or field. An `in`
      ## one takes a CALLER-OWNED COPY — a literal's fresh object as it is, anything else copied into
      ## a fresh object first — so the callee never sees memory the caller, or an alias the callee
      ## writes through, goes on to change.
      apo : Option(IbArr) = ib_arr_param_of(bp, a, pm)
      match apo {
        Some(ar) => {
          so : Option(IbArrAt) = ib_arr_value(bp, a, ae, ar)
          match so {
            Some(sp) => {
              if ar.stride < 8 { fn_set_agg_field(ib_b_f(bp)) }
              if ast::param_array_by_place(pm) or lower_layout::ex_is_array_lit(ae) { return Option(VRegId).Some(ib_arr_addr(bp, a, sp)) }
              cf := new_frame(ib_b_f(bp), a, ib_arr_bytes(ar), ar.stride)
              os := ib_arr_src(bp, a, sp)
              ib_copy_into(bp, a, cf, os, ib_arr_bytes(ar))
              return Option(VRegId).Some(ib_addr_obj(bp, a, cf))
            }
            None => { return Option(VRegId).None }
          }
        }
        None => {}
      }
      ## A scalar `out` / `in out` parameter takes the address of the caller's place (`ib_scalar_place_arg`).
      if lower_layout::param_place_scalar(pm, ib_b_src(bp), ib_b_decls(bp)) and not ast::param_is_array(pm) {
        spo : Option(VRegId) = ib_scalar_place_arg(bp, a, ae, want)
        match spo { Some(sp) => { return spo }; None => { if ib_b_failed(bp) { return spo } } }
      }
    }
    None => {
      ## An array of structs, enums or views goes as one of kernel scalars does (above).
      if ast::param_is_array(pm) {
        gro : Option(IbAgArr) = ib_agarr_param_of(bp, a, pm)
        match gro { Some(gr) => { return ib_agarr_arg(bp, a, ae, gr, ast::param_array_by_place(pm)) }; None => {} }
        if ast::param_array_by_place(pm) { return ib_no_call(bp, e, Construct.ECallArgMode) }
        return ib_no_call(bp, e, Construct.ECallArgType)
      }
      ## #1026: an `out` / `in out` aggregate parameter is bound by a PLACE argument and passed the
      ## address of that place itself, never a copy (Functions §2.3, §4.1): a struct or enum local, a
      ## field of one, a place through a pointer (`deref(q)`), or an aggregate parameter passed on by
      ## reference (`ib_by_place_arg`). Anything else is refused below, never copied.
      if ast::param_by_place(pm) {
        ## A view LOCAL of structs, enums or views is its pair, which the parameter reads and writes as the
        ## library's struct (`ib_view_param`).
        vpo : Option(IbView) = ib_view_place(bp, a, ae)
        match vpo {
          Some(vp) => {
            vel := ib_view_el(vp)
            wpo : Option(IbVEl) = ib_view_ty_el(bp, a, pm.ts, pm.tl)
            match wpo {
              Some(wel) => {
                ## the callee may hand the parameter on as the address of the elements (`handon`): the call stays with
                ## the legacy emitter
                if ib_pair_local(bp, ae) and ib_vel_by_ref(ib_b_src(bp), wel) and ib_wants_elems(bp, a, cd, pm.ts, pm.tl) { return ib_no_call(bp, e, Construct.ECallArgMode) }
                if ib_vel_same(vel, wel) and ib_vel_by_ref(ib_b_src(bp), wel) { ib_cross_view(bp, vel); return Option(VRegId).Some(ib_addr_obj(bp, a, vp.fr)) }
                ## the callee is a legacy one that keeps the parameter's new pair to itself: its caller stays legacy too
                if ib_vel_legacy_copy(ib_b_src(bp), wel) { return ib_no_call(bp, e, Construct.ECallArgMode) }
              }
              None => {}
            }
          }
          None => {}
        }
        pso : Option(IbSt) = ib_agg_named(bp, a, pm.ts, pm.tl)
        match pso {
          Some(pst) => {
            if ib_st_is_enum(bp, pst) or ib_byte_ref_ok(bp, a, pst) or ib_struct_param_ok(bp, a, pst, IbNk.NkUnsigned) {
              fn_set_place_out(ib_b_f(bp))
              plo : Option(IbPlace) = ib_by_place_arg(bp, a, ae)
              match plo {
                Some(pl) => { if pl.di == pst.di { return Option(VRegId).Some(ib_place_ptr(bp, a, pl)) } }
                None => {}
              }
            }
          }
          None => {}
        }
      }
      ## Slice 3d: an aggregate argument is passed as the address of a CALLER-OWNED COPY (docs/ir.md
      ## §3.7): a fresh literal's own object, else a fresh object the value is copied into, so the callee
      ## never sees memory the caller goes on to change. WORD tier only (Q4), as the callee requires.
      if pm.pmode == 0 {
        ## #1622: a view argument likewise — the address of a caller-owned `{ptr, len}` pair, the
        ## convention every legacy emitter uses for a `Slice(T)` argument (measured on x86_64, aarch64,
        ## riscv64 and wasm: the callee reads `ptr` at byte 0 and `len` at byte 8 through it).
        pvo : Option(IbVEl) = ib_view_ty_el(bp, a, pm.ts, pm.tl)
        match pvo {
          Some(pel) => {
            ib_cross_view(bp, pel)
            wo : Option(IbVObj) = ib_view_owned(bp, a, ae, Option(IbVEl).Some(pel))
            match wo { Some(w) => { return Option(VRegId).Some(ib_addr_obj(bp, a, w.fr)) }; None => { return Option(VRegId).None } }
          }
          None => {}
        }
        sto : Option(IbSt) = ib_agg_named(bp, a, pm.ts, pm.tl)
        match sto {
          Some(st) => {
            ## #2000: a BYTE-tier struct goes the same way, as the address of a caller-owned §6.1 image —
            ## what x86_64's legacy callee reads and `ib_byte_param` copies. The twins' legacy callees do
            ## not always read that image, so their selectors decline the caller (`ir::fn_byte_param`).
            byte := not ib_st_is_enum(bp, st) and ib_deref_byte_whole(bp, a, st)
            if byte { fn_set_byte_param(ib_b_f(bp)) }
            slots := not byte and not ib_st_is_enum(bp, st) and not ib_struct_word(bp, a, st)
            if not slots or ib_struct_param_ok(bp, a, st, IbNk.NkAny) {
              oo : Option(IbObj) = ib_agg(bp, a, ae, st)
              match oo {
                Some(o) => {
                  ## #2002: the callee may be a legacy one, which loads each narrow field's whole word.
                  if slots {
                    pf := ib_new_obj(bp, a, st)
                    ib_copy_obj(bp, a, pf, o.fr, st.size)
                    ib_ret_canon(bp, a, pf, st, 0)
                    return Option(VRegId).Some(ib_addr_obj(bp, a, pf))
                  }
                  if o.fresh { return Option(VRegId).Some(ib_addr_obj(bp, a, o.fr)) }
                  cf := ib_new_obj(bp, a, st)
                  ib_copy_obj(bp, a, cf, o.fr, st.size)
                  return Option(VRegId).Some(ib_addr_obj(bp, a, cf))
                }
                None => { return Option(VRegId).None }
              }
            }
          }
          None => {}
        }
      }
    }
  }
  ## Refused: an `out` / `in out` parameter whose argument is not a place passed here, else a parameter
  ## the convention does not pass — its type, or its mode (an `in` array, a `...T` rest).
  if ast::param_by_place(pm) or ast::param_array_by_place(pm) { return ib_no_call(bp, e, Construct.ECallArgMode) }
  ib_no_call(bp, e, Construct.ECallArgType)
}
## The argument `ae` for an array parameter of layout `r`: the caller's own array for an `out` / `in out` one
## (`place`), else a caller-owned copy (Functions §4.1).
ib_agarr_arg := fn(bp : ptr(mut IbB), in out a : rt::Arena, ae : ptr(Expr), r : IbAgArr, place : bool) -> Option(VRegId) {
  fn_set_agg_field(ib_b_f(bp))
  if place {
    apo : Option(IbAgAt) = ib_deep_agarr(bp, a, ae)
    match apo {
      Some(ap) => { if ib_agarr_same(ib_agarr_layout(ap), r) and ib_agarr_writable(bp, a, ae, ap) { return Option(VRegId).Some(ib_agarr_addr(bp, a, ap)) } }
      None => {}
    }
    if not ib_b_failed(bp) { ib_refuse_expr(bp, ae, NyWhy.NwOutside) }
    return Option(VRegId).None
  }
  vo : Option(FrameId) = ib_agarr_value(bp, a, ae, r)
  match vo { Some(vf) => { return Option(VRegId).Some(ib_addr_obj(bp, a, vf)) }; None => {} }
  Option(VRegId).None
}
## #2274: a method's receiver `r.m(…)` where `m` takes `ptr([mut] R)` and `r` is a value `R` is passed by
## the address of its own place (Types §4.5, auto-ref), so the method's writes reach the caller. None when
## `ae` is no receiver, the parameter is no pointer to an aggregate, or `ae` names no place of type `R`: a
## pointer receiver is the exact match and goes as the value it is. A layout the legacy readers of the
## pointee do not share is no such place either (`ptr(r)` has the same limit, `ib_bx_addr_of`).
ib_recv_ref := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), pm : Param, ae : ptr(Expr), want : IbKS) -> Option(VRegId) {
  if not ib_is_receiver(ib_b_src(bp), e, ae) { return Option(VRegId).None }
  ib_recv_ref_at(bp, a, ib_pointee(bp, pm.ts, pm.tl), ae, want)
}
## Is `ae`, the first value argument of the call whose name is at `cs`, written before a `.`? A call that
## names its type arguments keeps its name where the source has it, after the `.`; sema gives a call that
## omits them a name of its own, so there the receiver's own end is followed by the `.`.
ib_reads_as_receiver := fn(src : ptr(u8), cs : usize, ae : ptr(Expr)) -> bool {
  if ib_after_dot(src, cs) { return true }
  match deref(ae) {
    Expr::Var(s, n) => { str_at((src + s + n), 1) == "." }
    Expr::Field(fb, fs, fl) => { str_at((src + fs + fl), 1) == "." }
    Expr::Num | Expr::BoolLit | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit | Expr::EnumLit
      | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try | Expr::FloatLit
      | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => { false }
  }
}
## The pointee `X` of a generic's `ptr(X)` parameter `pm` of `d`, at the type arguments `g`; as written when it
## names no type parameter and means the same in every module.
ib_inst_pointee := fn(bp : ptr(mut IbB), in out a : rt::Arena, g : IbGenSub, d : Decl, pm : Param) -> Option(IbSpan) {
  none := Option(IbSpan).None
  decls := ib_b_decls(bp)
  src := ib_b_src(bp)
  ps : IbSpan = ib_pointee(bp, pm.ts, pm.tl)?
  if ib_names_tparam(src, g, ps.s, ps.n) { return ib_inst_agg_arg(decls, src, g, d.mod_start, d.mod_len, ps.s, ps.n, a) }
  if not ib_targ_everywhere(decls, src, ps.s, ps.n) { return none }
  Option(IbSpan).Some(ps)
}
## `ib_recv_ref` at the pointee `po` of the parameter.
ib_recv_ref_at := fn(bp : ptr(mut IbB), in out a : rt::Arena, po : Option(IbSpan), ae : ptr(Expr), want : IbKS) -> Option(VRegId) {
  none := Option(VRegId).None
  if not kty_is_ptr(want.ty) { return none }
  match po {
    Some(ps) => {
      sto : Option(IbSt) = ib_agg_named(bp, a, ps.s, ps.n)
      match sto {
        Some(st) => {
          if not ib_st_is_enum(bp, st) and not ib_struct_word(bp, a, st) { return none }
          fn_set_place_out(ib_b_f(bp))
          plo : Option(IbPlace) = ib_by_place_arg(bp, a, ae)
          match plo {
            Some(pl) => { if pl.di == st.di { return Option(VRegId).Some(ib_place_ptr(bp, a, pl)) } }
            None => {}
          }
        }
        None => {}
      }
    }
    None => {}
  }
  none
}
## Is `ae` the receiver of the method call `e`, spelled `ae.m(…)`? The parser keeps the call as `m(ae, …)`
## with the callee's own span, which a `.` precedes only in the method spelling.
ib_is_receiver := fn(src : ptr(u8), e : ptr(Expr), ae : ptr(Expr)) -> bool {
  match deref(e) {
    Expr::Call(cs, cl, na, ah) => {
      if not ib_after_dot(src, cs) { return false }
      match ah {
        Some(hq) => { hd := deref(arg_p(hq)); hd.e == ae }
        None => { false }
      }
    }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::StructLit | Expr::Field
      | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try
      | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast
      | Expr::Loop => { false }
  }
}
## The place an `out` / `in out` aggregate argument `ae` names: a struct or enum local, a by-reference
## parameter passed on, `deref(q)`, or a field of one of those. A bare POINTER name is not a place of the
## parameter's type (Functions §2.3: "a mutable place of the matching type"; the one-level auto-deref of
## Types §4.5 belongs to a receiver, a field and an index, not to a plain argument), so it answers None
## and the call is refused rather than silently dereferenced (#1026 review N2; the checker's acceptance is
## #1635). A UFCS receiver `q.m()`, where that auto-deref is due, is refused too: the legacy path takes it.
ib_by_place_arg := fn(bp : ptr(mut IbB), in out a : rt::Arena, ae : ptr(Expr)) -> Option(IbPlace) {
  match deref(ae) {
    Expr::Var(s, n) => {
      bd : IbBind = ib_lookup(bp, s, n)
      match bd {
        BdAgg(fr, sd, ts, tn) => { return ib_place_name(bp, a, s, n) }
        BdRef(rv, rsd, rts, rtn) => { return ib_place_name(bp, a, s, n) }
        BdVal(v, vts, vtn) => {}
        BdMem(mf, mns) => {}
        BdMemRef(mrv, mrn) => {}
        BdArr(af, ats, atn) => {}
        BdView(wf, wes, wen) => {}
        BdStr(sf) => {}
        BdArrI(xf, xes, xen, xw) => {}
        BdArrRef(qv, qn, qes, qel) => {}
        ## #1639: a module-global `mut` struct (`ib_global_place`).
        BdNone => { return ib_place_name(bp, a, s, n) }
      }
    }
    Expr::Deref(pe) => { return ib_place_of(bp, a, ae) }
    Expr::Field(fb, ffs, ffl) => { return ib_place_of(bp, a, ae) }
    Expr::Num | Expr::BoolLit | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit
      | Expr::EnumLit | Expr::AddrOf | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try
      | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast
      | Expr::Loop => {}
  }
  Option(IbPlace).None
}
## The address of the caller's place an argument `ae` names for a scalar `out` / `in out` parameter of
## kernel type `want` — the place itself, never a copy (Functions §2.1, §2.3: read and written in place;
## §4.1: passed by reference to it). Every callee, legacy or IR-built (`BdMemRef`, #1962), reads and
## writes such a place as one WHOLE WORD (docs/ir.md §3.7), so only a place that is a whole word of its
## own is passed:
## - a local in a frame object (`ib_scan_place_args` put it there; `ib_mem_local` keeps its word canonical);
## - a scalar `out` / `in out` parameter passed on: the caller's address it already holds;
## - a mutable module scalar's one-word cell (`ib_global_cell`);
## - a one-word field of a WORD-tier struct place, every field of which is an 8-byte slot (`ib_place_of`);
## - a one-word element of a word array (`ib_arr_place`, stride 8); the index is evaluated and checked here.
## Anything else answers None and the call is refused (`ECallArgMode`): a narrow field or element (the
## callee's whole-word store would overwrite its neighbours), a place through `deref(p)`, a register
## local. The legacy wasm callee takes the VALUE of a scalar place (#1692), so the function is marked
## (`fn_place_scalar`); wasm selects it only when the plan admits both ends (`ir::ap_set_place`, #1712).
ib_scalar_place_arg := fn(bp : ptr(mut IbB), in out a : rt::Arena, ae : ptr(Expr), want : IbKS) -> Option(VRegId) {
  mut r : Option(VRegId) = Option(VRegId).None
  match deref(ae) {
    Expr::Var(s, n) => {
      ## As `ib_bx_var` resolves a name: a module value's own name span, else a local, else a global.
      mut gd : Option(u64) = ib_decl_named_at(ib_b_decls(bp), ib_b_src(bp), s, n, false)
      match gd {
        Some(x) => {}
        None => {
          bd : IbBind = ib_lookup(bp, s, n)
          match bd {
            BdMem(mf, mns) => {
              bk : Option(IbKS) = ib_mem_ks(mns)
              match bk { Some(k) => { if ib_ks_eq(k, want) { r = Option(VRegId).Some(ib_addr_obj(bp, a, mf)) } }; None => {} }
            }
            BdMemRef(mrv, mrn) => {
              bk : Option(IbKS) = ib_mem_ks(mrn)
              match bk { Some(k) => { if ib_ks_eq(k, want) { r = Option(VRegId).Some(mrv) } }; None => {} }
            }
            BdNone => { gd = ib_global_decl(bp, s, n) }
            BdVal | BdAgg | BdArr | BdArrI | BdRef | BdView | BdStr | BdArrRef => {}
          }
        }
      }
      match gd {
        Some(x) => {
          di := usize(x)
          src := ib_b_src(bp)
          d : Decl = deref(ib_decl_ptr(ib_b_decls(bp), di))
          ## The cell of an `f32` module value holds an `f64` (`fglobal`), so it is no `f32` place.
          if ast::local_is_mut(src, d.name_start) and ib_global_cell(bp, d) and not ast::binding_is_comptime(src, d.name_start) and not kty_eq(want.ty, Kty.KF32) {
            r = Option(VRegId).Some(ib_global_addr(bp, a, di, d))
          }
        }
        None => {}
      }
    }
    Expr::Field(fb, fs, fl) => {
      if ib_ks_cell(want) {
        plo : Option(IbPlace) = ib_place_of(bp, a, fb)
        match plo {
          Some(pl) => {
            sto : Option(IbSt) = ib_place_st(bp, a, pl)
            match sto {
              Some(st) => {
                fo : Option(IbFld) = ib_field(bp, a, st, fs, fl)
                match fo {
                  Some(fld) => {
                    if ib_struct_word(bp, a, st) and not fld.be and ib_ks_eq(IbKS(ty = fld.ty, sg = fld.sg), want) {
                      base := ib_place_ptr(bp, a, pl)
                      fo2 := usize(fld.off)
                      if fo2 == 0 { r = Option(VRegId).Some(base) } else {
                        o := ib_ptr_plus(bp, a, base, fo2)
                        r = Option(VRegId).Some(VRegId(usize(o.v)))
                      }
                    }
                  }
                  None => {}
                }
              }
              None => {}
            }
          }
          None => {}
        }
      }
    }
    Expr::Index(xb, xi) => {
      if ib_ks_cell(want) {
        apo : Option(IbArrAt) = ib_arr_place(bp, a, xb)
        match apo {
          Some(ap) => {
            if ap.stride == usize(kty_bytes(want.ty)) and ib_ks_eq(ib_arr_at_ks(ap), want) {
              x : IbIx = ib_arr_index(bp, a, ap, xi)
              eo : Option(IbElem) = ib_arr_elem(bp, a, ae, ap, x)
              match eo {
                Some(el) => {
                  base : VRegId = if opndk_is_frame(el.bk) { ib_addr_obj(bp, a, FrameId(usize(el.bv))) } else { VRegId(usize(el.bv)) }
                  eoff := usize(el.off)
                  if eoff == 0 { r = Option(VRegId).Some(base) } else {
                    o := ib_ptr_plus(bp, a, base, eoff)
                    r = Option(VRegId).Some(VRegId(usize(o.v)))
                  }
                }
                None => { return Option(VRegId).None }
              }
            }
          }
          None => {}
        }
      }
    }
    Expr::Num | Expr::BoolLit | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit
      | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Try
      | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast
      | Expr::Loop => {}
  }
  match r { Some(v) => { fn_set_place_scalar(ib_b_f(bp)) }; None => {} }
  r
}
## The address of place `pl`, as a `ptr` vreg.
ib_place_ptr := fn(bp : ptr(mut IbB), in out a : rt::Arena, pl : IbPlace) -> VRegId {
  base : VRegId = if opndk_is_frame(pl.bk) { ib_addr_obj(bp, a, FrameId(usize(pl.bv))) } else { VRegId(usize(pl.bv)) }
  if pl.off == 0 { return base }
  o := ib_ptr_plus(bp, a, base, pl.off)
  VRegId(usize(o.v))
}
## The value of an integer literal node.
ib_num_value := fn(e : ptr(Expr)) -> Option(i64) {
  match deref(e) {
    Expr::Num(v, s, n) => { Option(i64).Some(v) }
    Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit | Expr::Field
      | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try
      | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef
      | Expr::Bitcast | Expr::Loop => { Option(i64).None }
  }
}
## unchecked-ok: `decls` holds Decl record addresses (the parser's `rt::Vec` of handles).
ib_decl_ptr := fn(decls : ptr(rt::Vec), i : usize) -> ptr(Decl) { unchecked bitcast(ptr(Decl), rt::vec_get(deref(decls), i)) }
## The declaration whose own name span is exactly `[s, s+n)` — a function when `want_fn`, else a value —
## the identity a call or a name carries once the front half resolved it (`driver::d_qual_expr`).
ib_decl_named_at := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize, want_fn : bool) -> Option(u64) {
  if n == 0 { return Option(u64).None }
  cnt := rt::vec_len(deref(decls))
  ## The same span is the same text, so the declaration sits in that text's bucket of the name index.
  th := lower_layout::lni_hash(src, s, n)
  mut j := lower_layout::lni_lo(decls, cnt, th)
  je := lower_layout::lni_hi(decls, cnt, th)
  while j < je {
    i := lower_layout::lni_at(decls, cnt, j)
    d : Decl = deref(ib_decl_ptr(decls, i))
    if d.name_start == s and d.name_len == n and d.is_fn == want_fn { return Option(u64).Some(u64(i)) }
    j = j + 1
  }
  Option(u64).None
}
## The function a call to `[cs, cs+cl)` names: the declaration the call's span IS (resolved by the front
## half), else the ONE non-generic function declaration of that name, else the one the calling module's
## scope binds when several modules declare it (`ib_callee_bare`); none when there is no such function or
## the module's own binding is an overload set (the mangling's, `docs/ir-slice-2.md`, refused here).
ib_callee_decl := fn(bp : ptr(mut IbB), in out a : rt::Arena, cs : usize, cl : usize) -> Option(u64) {
  ce : IbCallee = ib_callee(bp, a, cs, cl)
  match ce { CeFn(x) => { Option(u64).Some(x) }; CeGen(g) => { Option(u64).None }; CeNo(c) => { Option(u64).None } }
}
## What a callee span resolves to: the declaration a direct call is built against, the generic
## declaration whose instance it calls (`ib_call_generic`, IR-40), or why there is none.
IbCallee := enum { CeFn(u64), CeGen(u64), CeNo(Construct) }
ib_callee := fn(bp : ptr(mut IbB), in out a : rt::Arena, cs : usize, cl : usize) -> IbCallee {
  decls := ib_b_decls(bp)
  src := ib_b_src(bp)
  idc : Option(u64) = ib_decl_named_at(decls, src, cs, cl, true)
  match idc {
    Some(x) => {
      dx : Decl = deref(ib_decl_ptr(decls, usize(x)))
      if dx.is_generic { return IbCallee.CeGen(x) }
      return IbCallee.CeFn(x)
    }
    None => {}
  }
  cnt := rt::vec_len(deref(decls))
  mut found : Option(u64) = Option(u64).None
  mut gfound : u64 = 0
  mut hits : usize = 0
  th := lower_layout::lni_hash(src, cs, cl)
  mut j := lower_layout::lni_lo(decls, cnt, th)
  je := lower_layout::lni_hi(decls, cnt, th)
  while j < je {
    i := lower_layout::lni_at(decls, cnt, j)
    d : Decl = deref(ib_decl_ptr(decls, i))
    if d.is_fn and d.name_len == cl and streq(src, d.name_start, d.name_len, cs, cl) {
      hits = hits + 1
      if d.is_generic { gfound = u64(i) } else { found = Option(u64).Some(u64(i)) }
    }
    j = j + 1
  }
  if hits > 1 { return ib_callee_bare(bp, a, cs, cl) }
  if hits == 1 {
    ## #2292: the one function of that name is not what the name means where a nearer module binds it to
    ## something else (Declarations §6.1). The method form `x.f()` is not asked.
    bv : IbB = deref(bp)
    mut only : u64 = gfound
    match found { Some(x) => { only = x }; None => {} }
    if not ib_after_dot(src, cs) and lower::callee_shadowed(decls, src, cs, cl, bv.mod_s, bv.mod_n, i64(only)) { return IbCallee.CeNo(Construct.ECallUnbound) }
    match found { Some(x) => { return IbCallee.CeFn(x) }; None => { return IbCallee.CeGen(gfound) } }
  }
  qo : Option(IbCallee) = ib_callee_qual(bp, a, cs, cl)
  match qo { Some(q) => { return q }; None => {} }
  IbCallee.CeNo(ib_callee_none_why(bp, cs, cl))
}
## Whether the name at `cs` is written after a `.`, as a method is (`x.f()`); the end of a range is not
## (`0..f(x)`, #2382).
ib_after_dot := fn(src : ptr(u8), cs : usize) -> bool {
  if cs == 0 or str_at((src + cs - 1), 1) != "." { return false }
  cs == 1 or str_at((src + cs - 2), 1) != "."
}
## Whether the callee span `[cs, cs+cl)` is a module path (`m::f`, `a::b::f`).
ib_span_is_qualified := fn(src : ptr(u8), cs : usize, cl : usize) -> bool {
  mut i : usize = 0
  while i + 1 < cl {
    if str_at((src + cs + i), 2) == "::" { return true }
    i = i + 1
  }
  false
}
## A qualified callee `m::f` that the front half did not rewrite to a declaration's name span (x86, the
## self-build, `alatyr ir --modules`, and a twin build whose declaration set `driver::d_resolve_and_prune`
## cut down to the entry module) (#1744, `docs/ir.md` §3.7 "one mangling"). The function is the one
## x86's own call emission binds the path to: `lower::resolve_callee_idx`, the resolver
## `lower::emit_mangled_call` and the call's parameter-mode queries use, and the selectors name it
## through their usual symbol path (`ir::put_symbol_name` / `put_fn_symbol`). The builder runs no
## resolver of its own and looks up no function by its string. The answer is taken only when the
## declaration belongs to a module the head names (`lower::qual_callee_in_head`): the resolver's
## fallbacks answer an unmatched head with a same-named function of ANOTHER module, and on a cut-down set
## `b::f` would call the entry module's `f` where the legacy emitter traps (review of PR #1748, B1).
## A head that is no module is followed one hop (`lower::qual_callee_by_hop`): a re-export, or a type.
## `None` covers four cases: the span is not a module path, it is a method (UFCS) form (#1366), nothing
## resolves, or what resolves is not in the head's module. The caller names the cause in each case
## (`ECallQualified` for the last two). A resolved callee is still refused, by name, when its identity is
## not one symbol the builder may call:
## - a generic one, which needs a mono instance;
## - a member of an overload set, whose symbol carries the per-signature suffix (Q3 of
##   `docs/ir-slice-2.md`).
## A callee from another module needs no refusal of its own: every type name its signature reaches is
## resolved in the module whose text spells it (`lower_layout::spelling_module_at`, #1734, #1737).
ib_callee_qual := fn(bp : ptr(mut IbB), in out a : rt::Arena, cs : usize, cl : usize) -> Option(IbCallee) {
  bv : IbB = deref(bp)
  src := bv.src
  if not ib_span_is_qualified(src, cs, cl) { return Option(IbCallee).None }
  if ib_after_dot(src, cs) { return Option(IbCallee).None }
  ri : i64 = lower::resolve_callee_idx(bv.decls, src, cs, cl, bv.mod_s, bv.mod_n)
  if lower::qual_callee_in_head(bv.decls, src, cs, cl, bv.mod_s, bv.mod_n, ri) { return ib_callee_at(bp, a, ri) }
  hi : i64 = lower::qual_callee_by_hop(bv.decls, src, cs, cl, bv.mod_s, bv.mod_n)
  if hi < 0 { return Option(IbCallee).None }
  ho : Option(IbCallee) = ib_callee_at(bp, a, hi)
  ## An overload set is picked from by the resolver's own answer (`ib_callee_of`), which is not this one.
  match ho { Some(c) => { match c { CeNo(w) => { return Option(IbCallee).None }; CeFn(x) => {}; CeGen(g) => {} } }; None => {} }
  ho
}
## A bare callee `f` whose name more than one module declares (#1772). A module scope binds a name once
## (Modules §5, Declarations §6.2), and an overload set is bindings in ONE scope (Functions §1.4), so
## `streq` declared in five modules is five unrelated functions: the call means the one the calling
## module's own scope binds — its own declaration, or the declaration its import binding names
## (`f := M::f`, `(f, g) := M`; Modules §4.1, §4.1.1) — else the one its nearest ancestor binds (§3,
## #2292). The function is the one x86's call emission binds the name to (`lower::resolve_callee_idx`, as
## for a qualified callee), taken only when `lower::bare_callee_own` confirms that binding: the resolver's
## last step answers a name nothing in scope binds with the first-declared function, which is a guess
## here, refused as `ECallUnbound`. A method form `x.f(…)` is `f(x, …)` whatever its receiver (Grammar §3.4),
## so it means the same function; one the module does not bind is refused as `ECallMethod`. A name the function
## itself binds (a local or parameter shadows the module's, Declarations §6.1) is refused by its own cause.
ib_callee_bare := fn(bp : ptr(mut IbB), in out a : rt::Arena, cs : usize, cl : usize) -> IbCallee {
  bv : IbB = deref(bp)
  src := bv.src
  if ib_name_local(bp, cs, cl) { return IbCallee.CeNo(Construct.ECallFnValue) }
  ri : i64 = lower::resolve_callee_idx(bv.decls, src, cs, cl, bv.mod_s, bv.mod_n)
  if not lower::bare_callee_own(bv.decls, src, cs, cl, bv.mod_s, bv.mod_n, ri) {
    ## `parts.len()` names a built-in of the receiver's type, or a library function its type selects.
    if ib_after_dot(src, cs) { return IbCallee.CeNo(Construct.ECallMethod) }
    return IbCallee.CeNo(Construct.ECallUnbound)
  }
  co : Option(IbCallee) = ib_callee_at(bp, a, ri)
  match co { Some(c) => { c }; None => { IbCallee.CeNo(Construct.ECallUnbound) } }
}
## The callee a resolver answered with the declaration `ri`, unless its identity is not one symbol the
## builder may call (the two cases listed at `ib_callee_qual`).
ib_callee_at := fn(bp : ptr(mut IbB), in out a : rt::Arena, ri : i64) -> Option(IbCallee) {
  bv : IbB = deref(bp)
  src := bv.src
  d : Decl = deref(ib_decl_ptr(bv.decls, usize(ri)))
  if not d.is_fn { return Option(IbCallee).None }
  if d.is_generic { return Option(IbCallee).Some(IbCallee.CeGen(u64(ri))) }
  if lower::overload_set_count(bv.decls, src, d.name_start, d.name_len, d.mod_start, d.mod_len) > 1 {
    return Option(IbCallee).Some(IbCallee.CeNo(Construct.ECallOverload))
  }
  Option(IbCallee).Some(IbCallee.CeFn(u64(ri)))
}
## Whether `[cs, cs+cl)` names a binding of the function being built — a local or a parameter — which
## shadows a module-level name (Declarations §6.1).
ib_name_local := fn(bp : ptr(mut IbB), cs : usize, cl : usize) -> bool {
  bv : IbB = deref(bp)
  bd : IbBind = ib_lookup(bp, cs, cl)
  mut bound : bool = true
  match bd {
    BdNone => { bound = false }
    BdVal(v, vts, vtn) => {}
    BdAgg(fr, sd, ts, tn) => {}
    BdMem(mf, mns) => {}
    BdMemRef(mrv, mrn) => {}
    BdArr(af, ats, atn) => {}
    BdRef(rv, rsd, rts, rtn) => {}
    BdView(wf, wes, wen) => {}
    BdArrI(xf, xn, xes, xen) => {}
    BdArrRef(qv, qn, qes, qel) => {}
    BdStr(sf) => {}
  }
  if bound { return true }
  d : Decl = deref(ib_decl_ptr(bv.decls, bv.di))
  ib_is_param_of(bv.src, d, cs, cl)
}
## Why no function declaration has the name `[cs, cs+cl)`: a built-in (`sema::is_builtin_callee`, the
## checker's one list), a value bound in the function or a module value (a fn value or a closure), a
## qualified path or a method (UFCS) form the front half left unresolved, a type's name, or nothing.
ib_callee_none_why := fn(bp : ptr(mut IbB), cs : usize, cl : usize) -> Construct {
  bv : IbB = deref(bp)
  src := bv.src
  if sema::is_builtin_callee(src, cs, cl) { return Construct.ECallBuiltin }
  ## `defer e` / `defer { … }` reach the builder as the parser's marker calls (`__defer(e)`,
  ## `__deferblk()`, `__deferblkend()`, `parser.al`'s defer desugar): a statement, not a callee.
  if ap_defer_marker(src, cs, cl) { return Construct.ECallDefer }
  if ib_name_local(bp, cs, cl) { return Construct.ECallFnValue }
  if ib_span_is_qualified(src, cs, cl) { return Construct.ECallQualified }
  if ib_after_dot(src, cs) { return Construct.ECallMethod }
  cnt := rt::vec_len(deref(bv.decls))
  th := lower_layout::lni_hash(src, cs, cl)
  mut nj := lower_layout::lni_lo(bv.decls, cnt, th)
  nje := lower_layout::lni_hi(bv.decls, cnt, th)
  while nj < nje {
    j := lower_layout::lni_at(bv.decls, cnt, nj)
    dj : Decl = deref(ib_decl_ptr(bv.decls, j))
    if not dj.is_fn and dj.name_len == cl and streq(src, dj.name_start, dj.name_len, cs, cl) {
      if dj.kind == lower_layout::DECL_KIND_VALUE { return Construct.ECallFnValue }
      return Construct.ECallTypeName
    }
    nj = nj + 1
  }
  Construct.ECallUnresolved
}

## ── aggregates (slice 3a, `docs/ir-slice-3.md` §1) ──
##
## A struct local is a FRAME OBJECT (`docs/ir.md` §3.3), never an IR value (§3.2): a struct literal is
## built field by field into a fresh object, a field read is a `load` and a field write a `store` at the
## field's byte offset, and a whole-struct assignment is a `copy`. The layout comes from `lower_layout`
## once, here (`field_byte_place`, `layout_type_size_bytes`); the IR carries only byte offsets and
## widths. In 3a an aggregate never crosses a call (a struct parameter or result is still
## `NotYet(signature)`), so the layout is internal to one function.
##
## Sema records an aggregate as `VcAgg` with no type name (`docs/ir-slice-3.md` §3.4), so the struct
## TYPE is taken from the declaration the expression names: a binding's annotation, a struct literal's
## name, the struct local a name is bound to. Every scalar the builder reads out of a struct is still
## sema's: a field read takes sema's record of it (a gap when sema left it untyped) and that record
## must be the field's declared type, else the function is refused (`NwDisagree`). That is what types
## a signed field's division signed (#765).
##
## 3a builds a WORD- or BYTE-tier struct (`lower_layout::layout_kind`) whose every field is a kernel
## scalar and that carries no layout attribute (`@packed`, `@align`, `@offset`, `@endian` are slice
## 3e); any other struct is `NotYet(outside)`.

## A struct type the builder lays out: its declaration's index, the name span it was named by (the
## span `lower_layout` resolves), its byte size and its alignment (the values `size(T)`/`align(T)`
## answer).
IbSt := struct { di : usize, s : usize, n : usize, size : usize, align : usize }
## A field of a struct: its byte offset in the object and its kernel type.
## `be`: the field is `@endian(big)` (slice 3e) — its bytes are stored most-significant first, so a load is
## followed and a store preceded by `bswap` at the field's width.
IbFld := struct { off : ByteOff, ty : Kty, sg : Sgn, be : bool }
## An aggregate value in memory: its frame object, and whether the builder made that object for this
## value alone (a literal's fresh object may be bound directly; a local's must be copied).
IbObj := struct { fr : FrameId, fresh : bool }

## Is a recorded value type an aggregate?
ib_vty_is_agg := fn(t : VTy) -> bool {
  c : VCls = t.cls
  match c { VcAgg => { true }; VcAbsent | VcUnknown | VcLit | VcInt | VcBool | VcPtr | VcFloat => { false } }
}

## The struct type named `[s, s+n)`, when the builder lays it out (see the band comment).
ib_struct_named := fn(bp : ptr(mut IbB), in out a : rt::Arena, s0 : usize, n0 : usize) -> Option(IbSt) {
  bv : IbB = deref(bp)
  sp : IbSpan = ib_sp(bp, a, s0, n0)?
  s := sp.s
  n := sp.n
  mut sdi := lower_layout::struct_decl_of(bv.decls, bv.src, s, n)
  ## #1798: an instance spelled whole (`Box(S)`) is resolved by its head.
  if sdi < 0 {
    bn := lower_layout::base_type_name(bv.src, s, n)
    ## A raw union is laid out as a struct whose fields all lie at offset 0 (`unions.al`).
    if bn.n == n { return ib_union_named(bp, a, s, n) }
    sdi = lower_layout::struct_decl_of(bv.decls, bv.src, bn.s, bn.n)
    if sdi < 0 { return Option(IbSt).None }
    gd : Decl = deref(ib_decl_ptr(bv.decls, usize(sdi)))
    if not gd.is_generic { return Option(IbSt).None }
  }
  d : Decl = deref(ib_decl_ptr(bv.decls, usize(sdi)))
  if d.is_generic {
    full : IbSpan = ib_type_span_full(bv.src, s, n)
    isz := ib_struct_inst_size(bv.decls, bv.src, a, usize(sdi), full.s, full.n)
    if isz == 0 { return Option(IbSt).None }
    return Option(IbSt).Some(IbSt(di = usize(sdi), s = full.s, n = full.n, size = isz, align = 8))
  }
  lk := lower_layout::layout_kind(bv.decls, bv.src, s, n, a)
  ## Slice 3e: a `@packed` struct is laid out byte-exactly by `lower_layout::field_byte_place` (the one
  ## answer for every tier), `@offset` and `@endian` fields included. It stays a LOCAL value: every place
  ## through a pointer and every call crossing requires the WORD tier (`ib_struct_word`, Q4).
  packed := lower_layout::layout_kind_is_packed(lk)
  ## #1758: a LEVERED struct — `@packed`, or the BYTE tier — is laid out byte-exactly, LOCAL only.
  lev := packed or lower_layout::layout_kind_is_byte(lk)
  ## A raised `@align` is answered by the BYTE tier's own single source: `standard_struct_align` reads
  ## the attribute itself (`if sa >= 1 { mx = usize(sa) }`) and the alignment below comes from that call,
  ## so refusing every `@align` struct refused what the one answer already gave. A WORD-tier struct keeps
  ## the fixed 8 below and would silently disagree with a raised alignment, and a `@packed` struct takes
  ## `al = 1`; both still refuse. The kinds are exclusive (`k == 1` packed, `k == 2` byte), so this cannot
  ## let a packed struct through. Refs #980.
  if lower_layout::struct_align_attr(bv.decls, bv.src, s, n) >= 1 and not lower_layout::layout_kind_is_byte(lk) {
    return Option(IbSt).None
  }
  mut f := d.fields_head
  mut nf : usize = 0
  loop {
    match f {
      Some(fq) => {
        fd := deref(ast::fld_p(fq))
        ko : Option(IbKS) = ib_field_ks(bv.decls, bv.src, fd.ts, fd.tl)
        match ko {
          Some(k) => { if fd.wsize != 1 { return Option(IbSt).None } }
          None => {
            ## Slice 3c: an array field of 8-byte kernel scalars (`ib_arr_field`); #1758: of bytes in a
            ## levered struct (`ib_arr_field_ty`).
            ro : Option(IbArr) = ib_arr_field_ty(bp, a, lev, fd.ts, fd.tl)
            match ro {
              Some(r) => { if fd.wsize != r.n { return Option(IbSt).None } }
              None => {
                ## Slice 3n: a field of a struct or enum type the builder lays out is a sub-object at the
                ## field's place (`ib_field_agg`); not inside a `@packed` struct.
                if packed { return Option(IbSt).None }
                ## Epic #1992: in a WORD-tier struct, a run of niche-folded `Option(ptr(T))` cells, one
                ## pointer word each (`ib_folded_arr_len`, Types §6.2).
                mut cells := false
                if not lev {
                  flo : Option(u64) = ib_folded_arr_len(bp, a, fd.ts, fd.tl)
                  match flo { Some(fln) => { cells = true }; None => {} }
                }
                fsp : IbSpan = ib_type_span_full(bv.src, fd.ts, fd.tl)
                ## An array of structs or enums, in a WORD-tier struct (`ib_agarr_field_ty`).
                mut agf := cells
                if not agf and not lev {
                  gro : Option(IbAgArr) = ib_agarr_field_ty(bp, a, fd.ts, fd.tl, fd.wsize)
                  match gro { Some(gr) => { agf = true }; None => {} }
                }
                ## #2001: a view field (`str`, `Slice(T)`) is its `{ptr, len}` pair at the field's place
                ## (`ib_view_fld`).
                if not agf and not lev {
                  vfo : Option(IbVEl) = ib_view_fty(bp, a, fd.ts, fd.tl)
                  match vfo { Some(vfe) => { agf = true }; None => {} }
                }
                if not agf {
                  if ib_member_elems(bv.decls, bv.src, a, fsp.s, fsp.n, false) { return Option(IbSt).None }
                  so : Option(IbSt) = ib_agg_named(bp, a, fsp.s, fsp.n)
                  match so { Some(sub) => {}; None => { return Option(IbSt).None } }
                }
                ## #1758: inside a BYTE-tier struct the field's slot is the child's §6.1 size, while the
                ## builder lays a WORD-tier child out a word per field: the two coincide only for a
                ## WORD-GRANULAR struct child (`lower_layout::std_struct_is_word_granular`, CLAYOUT S3),
                ## so any other child (an enum, a narrower field) keeps the refusal.
                if lev and not lower_layout::std_struct_is_word_granular(bv.decls, bv.src, fsp.s, fsp.n, a) { return Option(IbSt).None }
              }
            }
          }
        }
        if lower_layout::field_align_attr(bv.src, fd.ns) >= 0 { return Option(IbSt).None }
        if not packed and (lower_layout::field_offset_attr(bv.src, fd.ns) >= 0 or lower_layout::field_endian_attr(bv.src, fd.ns) >= 0) { return Option(IbSt).None }
        nf = nf + 1
        f = fd.next
      }
      None => { break }
    }
  }
  if nf == 0 { return Option(IbSt).None }
  sz := lower_layout::layout_type_size_bytes(bv.decls, bv.src, s, n, a)
  if sz == 0 { return Option(IbSt).None }
  ## The struct's alignment as `align(T)` answers it: the §6.1 alignment in the BYTE tier, one machine
  ## word in the WORD tier.
  mut al : usize = 8
  if lower_layout::layout_kind_is_byte(lk) { al = lower_layout::standard_struct_align(bv.decls, bv.src, s, n, a) }
  if packed { al = 1 }
  Option(IbSt).Some(IbSt(di = usize(sdi), s = s, n = n, size = sz, align = al))
}
## #1798: the size of instance `[s, s+n)` (spelled whole) of the generic struct declared at `di` (`Box(S)`,
## `Pair(u64)`), or 0 when the builder does not lay it out; `ib_struct_named` makes the `IbSt`. Types
## §5/§6 lay a monomorphised struct out exactly as the concrete struct with each type parameter replaced
## by its argument, so every field is typed through the instance (`ib_fld_span`). This slice takes the
## shape where that layout and the one `lower_layout` gives the instance (the legacy emitters' image)
## are one image whatever tier names it: every field, substituted, is an 8-byte integer or pointer kernel
## scalar with no layout attribute, at byte `8 * i`, and the instance is exactly its fields' words.
## A bare generic name (`Box`) names no instance and lays out nothing. Any other instance — a narrower,
## `bool`, float, array or aggregate field, an attribute — stays refused where it was asked. The answer is a
## size, not an `Option(IbSt)`, so that this function stays one the x86 selector takes. In the word tier
## a one-word field follows the words before it, so field `i` is at byte `8 * i`; the instance's size,
## checked against its fields' words, confirms the image without a per-field place.
ib_struct_inst_size := fn(decls : ptr(rt::Vec), src : ptr(u8), in out a : rt::Arena, di : usize, s : usize, n : usize) -> usize {
  bn := lower_layout::base_type_name(src, s, n)
  if bn.n == n { return 0 }
  lk := lower_layout::layout_kind(decls, src, s, n, a)
  if lower_layout::layout_kind_is_packed(lk) or lower_layout::layout_kind_is_byte(lk) { return 0 }
  if lower_layout::struct_align_attr(decls, src, s, n) >= 1 { return 0 }
  st0 := IbSt(di = di, s = s, n = n, size = 0, align = 8)
  d : Decl = deref(ib_decl_ptr(decls, di))
  mut f := d.fields_head
  mut nf : usize = 0
  loop {
    match f {
      Some(fq) => {
        fd := deref(ast::fld_p(fq))
        if fd.wsize != 1 { return 0 }
        if lower_layout::field_align_attr(src, fd.ns) >= 0 or lower_layout::field_offset_attr(src, fd.ns) >= 0
          or lower_layout::field_endian_attr(src, fd.ns) >= 0 { return 0 }
        sp : IbSpan = ib_fld_span_in(decls, src, a, st0, fq)
        t : VTy = sema::sema_vty_scalar(src, sp.s, sp.n)
        c : VCls = t.cls
        match c {
          VcInt => { if t.bytes != 8 { return 0 } }
          VcPtr => {}
          VcAbsent | VcUnknown | VcLit | VcBool | VcFloat | VcAgg => { return 0 }
        }
        nf = nf + 1
        f = fd.next
      }
      None => { break }
    }
  }
  if nf == 0 { return 0 }
  sz := lower_layout::layout_type_size_bytes(decls, src, s, n, a)
  if sz != 8 * nf { return 0 }
  sz
}
## #1798: the type span field `fq` of struct `st` has in `st`: its declared span, or — when `st` is an
## instance of a generic struct and the field's type is one of its type parameters — the instance's type
## argument at that parameter's position (the substitution `ib_variant_comp_span_in` makes for a generic
## enum's component). An empty span when the instance spells no argument there. Asking emits nothing.
ib_fld_span := fn(bp : ptr(mut IbB), in out a : rt::Arena, st : IbSt, fq : ptr(mut FieldDecl)) -> IbSpan {
  bv : IbB = deref(bp)
  ib_fld_span_in(bv.decls, bv.src, a, st, fq)
}
ib_fld_span_in := fn(decls : ptr(rt::Vec), src : ptr(u8), in out a : rt::Arena, st : IbSt, fq : ptr(mut FieldDecl)) -> IbSpan {
  fd := deref(ast::fld_p(fq))
  d : Decl = deref(ib_decl_ptr(decls, st.di))
  if d.is_generic {
    pos := lower_layout::param_pos(decls, st.di, src, fd.ts, fd.tl, a)
    if pos >= 0 {
      bn := lower_layout::base_type_name(src, st.s, st.n)
      ta := lower_layout::typearg_at(src, bn.s, bn.n, usize(pos))
      return IbSpan(s = ta.s, n = ta.n)
    }
  }
  IbSpan(s = fd.ts, n = fd.tl)
}
## The struct type of a struct local bound with declaration `sd` and type span `[ts, ts+tn)`.
ib_struct_bound := fn(bp : ptr(mut IbB), in out a : rt::Arena, sd : usize, ts : usize, tn : usize) -> Option(IbSt) {
  so : Option(IbSt) = ib_struct_named(bp, a, ts, tn)
  match so { Some(st) => { if st.di == sd { return so } }; None => {} }
  Option(IbSt).None
}
## Does struct `st` have a field narrower than its slot (padding the literal must not leave undefined)?
## An array field counts its elements' bytes.
ib_struct_padded := fn(bp : ptr(mut IbB), in out a : rt::Arena, st : IbSt) -> bool {
  bv : IbB = deref(bp)
  d : Decl = deref(ib_decl_ptr(bv.decls, st.di))
  lev := ib_st_levered(bp, a, st)
  mut f := d.fields_head
  mut w : usize = 0
  loop {
    match f {
      Some(fq) => {
        fd := deref(ast::fld_p(fq))
        fks : IbSpan = ib_fld_span(bp, a, st, fq)
        ko : Option(IbKS) = ib_field_ks(bv.decls, bv.src, fks.s, fks.n)
        match ko {
          Some(k) => { w = w + usize(kty_bytes(k.ty)) }
          None => {
            ro : Option(IbArr) = ib_arr_field_ty(bp, a, lev, fd.ts, fd.tl)
            match ro { Some(r) => { w = w + ib_arr_bytes(r) }; None => { return true } }
          }
        }
        f = fd.next
      }
      None => { break }
    }
  }
  w != st.size
}
## Is every field of struct `st` one kernel scalar (no array field)?
ib_struct_scalar_fields := fn(bp : ptr(mut IbB), in out a : rt::Arena, st : IbSt) -> bool {
  bv : IbB = deref(bp)
  d : Decl = deref(ib_decl_ptr(bv.decls, st.di))
  mut f := d.fields_head
  loop {
    match f {
      Some(fq) => {
        fd := deref(ast::fld_p(fq))
        fks : IbSpan = ib_fld_span(bp, a, st, fq)
        ko : Option(IbKS) = ib_field_ks(bv.decls, bv.src, fks.s, fks.n)
        match ko { Some(k) => {}; None => { return false } }
        f = fd.next
      }
      None => { break }
    }
  }
  true
}
## Does struct `st`, all of whose fields are scalars, have a float field?
ib_struct_has_float := fn(bp : ptr(mut IbB), in out a : rt::Arena, st : IbSt) -> bool {
  d : Decl = deref(ib_decl_ptr(ib_b_decls(bp), st.di))
  mut f := d.fields_head
  loop {
    match f {
      Some(fq) => {
        fks : IbSpan = ib_fld_span(bp, a, st, fq)
        ko : Option(IbKS) = ib_field_ks(ib_b_decls(bp), ib_b_src(bp), fks.s, fks.n)
        match ko { Some(k) => { if kty_is_float(k.ty) { return true } }; None => {} }
        fd := deref(ast::fld_p(fq))
        f = fd.next
      }
      None => { break }
    }
  }
  false
}
## Field `[fs, fs+fl)` of struct `st`: its declared kernel type and its byte place.
ib_field := fn(bp : ptr(mut IbB), in out a : rt::Arena, st : IbSt, fs : usize, fl : usize) -> Option(IbFld) {
  bv : IbB = deref(bp)
  d : Decl = deref(ib_decl_ptr(bv.decls, st.di))
  mut f := d.fields_head
  loop {
    match f {
      Some(fq) => {
        fd := deref(ast::fld_p(fq))
        if fd.nl == fl and streq(bv.src, fd.ns, fd.nl, fs, fl) {
          fks : IbSpan = ib_fld_span(bp, a, st, fq)
          ko : Option(IbKS) = ib_field_ks(bv.decls, bv.src, fks.s, fks.n)
          match ko {
            Some(k) => {
              fp := lower_layout::field_byte_place(bv.decls, bv.src, st.s, st.n, fs, fl, a)
              if not fp.addressable or fp.off < 0 { return Option(IbFld).None }
              ## V6 holds the access inside the object; this keeps a place past it out of the IR.
              if usize(fp.off) + usize(kty_bytes(k.ty)) > st.size { return Option(IbFld).None }
              be := lower_layout::field_endian_attr(bv.src, fd.ns) == 1
              ## `bswap` is an integer op: a float field in the other byte order is not built.
              if be and kty_is_float(k.ty) { return Option(IbFld).None }
              return Option(IbFld).Some(IbFld(off = ByteOff(usize(fp.off)), ty = k.ty, sg = k.sg, be = be))
            }
            None => { return Option(IbFld).None }
          }
        }
        f = fd.next
      }
      None => { break }
    }
  }
  Option(IbFld).None
}

## A fresh frame object for one value of struct `st` (§3.3: one object per value, never a pool).
ib_new_obj := fn(bp : ptr(mut IbB), in out a : rt::Arena, st : IbSt) -> FrameId { new_frame(ib_b_f(bp), a, st.size, st.align) }
ib_store_field := fn(bp : ptr(mut IbB), in out a : rt::Arena, fr : FrameId, fd : IbFld, v : VRegId) {
  ofr := o_frame(fr)
  ib_store_at(bp, a, ofr, fd, v)
}
ib_load_field := fn(bp : ptr(mut IbB), in out a : rt::Arena, fr : FrameId, fd : IbFld) -> VRegId {
  ofr := o_frame(fr)
  ib_load_at(bp, a, ofr, fd)
}
## `store T [base + off], v` / `%d = load T [base + off]` — `base` a frame object or a `ptr` vreg, the
## place's offset and kernel type in `fd`.
ib_store_at := fn(bp : ptr(mut IbB), in out a : rt::Arena, base : Opnd, fd : IbFld, v0 : VRegId) {
  on := o_none()
  mut v := v0
  if fd.be { v = ib_bswap(bp, a, v0, fd) }
  ov := o_vreg(v)
  i := e_mem(ib_b_f(bp), a, Op.OpStore, fd.ty, Sgn.SgNone, on, base, byte_off_imm(fd.off), ov)
}
ib_load_at := fn(bp : ptr(mut IbB), in out a : rt::Arena, base : Opnd, fd : IbFld) -> VRegId {
  d := ib_fresh(bp, a, IbKS(ty = fd.ty, sg = fd.sg))
  od := o_vreg(d)
  on := o_none()
  i := e_mem(ib_b_f(bp), a, Op.OpLoad, fd.ty, fd.sg, od, base, byte_off_imm(fd.off), on)
  if fd.be { return ib_bswap(bp, a, d, fd) }
  d
}
## `%d = bswap T %v`: the low `T`-width bytes of `v` reversed, `d` canonical at `T` (slice 3e).
ib_bswap := fn(bp : ptr(mut IbB), in out a : rt::Arena, v : VRegId, fd : IbFld) -> VRegId {
  d := ib_fresh(bp, a, IbKS(ty = fd.ty, sg = fd.sg))
  mut it := inst0(Op.OpBSwap)
  it.ty = fd.ty
  it.sg = fd.sg
  set_dst(it, d)
  ov := o_vreg(v)
  set_a(it, ov)
  i := emit(ib_b_f(bp), a, it)
  d
}
## `copy $dst, $src, n` — a whole struct value.
ib_copy_obj := fn(bp : ptr(mut IbB), in out a : rt::Arena, dst : FrameId, src : FrameId, n : usize) {
  os := o_frame(src)
  ib_copy_into(bp, a, dst, os, n)
}
## `copy $dst, <src>, n` from any address operand: a frame object, or a `ptr` vreg holding the address
## of a struct value held by reference (an aggregate parameter, slice 3d).
ib_copy_into := fn(bp : ptr(mut IbB), in out a : rt::Arena, dst : FrameId, src : Opnd, n : usize) {
  mut it := inst0(Op.OpCopy)
  od := o_frame(dst)
  set_a(it, od)
  set_b(it, src)
  it.n = n
  i := emit(ib_b_f(bp), a, it)
}
## `copy %p, $src, n`: the object `src` to where the pointer `p` points.
ib_copy_to_vreg := fn(bp : ptr(mut IbB), in out a : rt::Arena, p : VRegId, src : FrameId, n : usize) {
  mut it := inst0(Op.OpCopy)
  opv := o_vreg(p)
  set_a(it, opv)
  osrc := o_frame(src)
  set_b(it, osrc)
  it.n = n
  i := emit(ib_b_f(bp), a, it)
}
## `zero $k, n`.
ib_zero_obj := fn(bp : ptr(mut IbB), in out a : rt::Arena, fr : FrameId, n : usize) {
  mut it := inst0(Op.OpZero)
  ofr := o_frame(fr)
  set_a(it, ofr)
  it.n = n
  i := emit(ib_b_f(bp), a, it)
}

## The struct type an aggregate expression names by its own declaration: a struct literal's name, or
## the struct local a name is bound to. Anything else is `None` (sema does not record it, §3.4).
ib_agg_type_of := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr)) -> Option(IbSt) {
  match deref(e) {
    Expr::StructLit(ss, sl, nf, fh) => { return ib_struct_named(bp, a, ss, sl) }
    Expr::Var(s, n) => {
      ## #1960: a folded `Option(ptr(T))` global names the enum its annotation declares.
      fg : Option(u64) = ib_folded_global(bp, s, n)
      match fg {
        Some(x) => {
          fd : Decl = deref(ib_decl_ptr(ib_b_decls(bp), usize(x)))
          flt := ast::local_type_span(ib_b_src(bp), fd.name_start, fd.name_len)
          return ib_agg_named(bp, a, flt.s, flt.n)
        }
        None => {}
      }
      ## #1639: a `mut` struct global the IR addresses as a place names its struct.
      ## #1837: or an immutable one initialized by a literal, which the IR builds where it is read.
      if ib_names_global(bp, s, n) { return ib_global_struct(bp, a, ib_decl_named_at(ib_b_decls(bp), ib_b_src(bp), s, n, false), IbGRead.GrWhole) }
      b : IbBind = ib_lookup(bp, s, n)
      match b {
        BdAgg(fr, sd, ts, tn) => { return ib_agg_bound(bp, a, sd, ts, tn) }
        BdVal(v, vts, vtn) => {}
        BdMem(mf, mns) => {}
        BdMemRef(mrv, mrn) => {}
        BdArr(af, ats, atn) => {}
        BdArrI(xf, xn, xes, xen) => {}
        BdArrRef(qv, qn, qes, qel) => {}
        BdRef(rv, rsd, rts, rtn) => { return ib_agg_bound(bp, a, rsd, rts, rtn) }
        BdView(wf, wes, wen) => {}
        BdStr(sf) => {}
        BdNone => { return ib_global_struct(bp, a, ib_global_decl(bp, s, n), IbGRead.GrWhole) }
      }
    }
    Expr::Call(cs, cl, na, ah) => {
      ## Slice 3d: the callee's declared struct result (slice 4b: or enum result).
      ## #1994 slice 3: a generic callee's `-> T` at a struct or enum argument names that type.
      ## A call through a function value has the result its signature declares (`fnval`).
      fvo : Option(IbFnV) = ib_fn_callee(bp, cs, cl)
      match fvo { Some(cv) => { return ib_fn_result_agg(bp, a, cv) }; None => {} }
      if cl != 0 and ast::ecallee_is(cs) { return ib_fn_expr_result_agg(bp, a, ah) }
      ce : IbCallee = ib_callee_of(bp, a, cs, cl, na, ah)
      match ce {
        CeFn(di) => {
          d : Decl = deref(ib_decl_ptr(ib_b_decls(bp), usize(di)))
          if d.ret_tl != 0 { return ib_agg_named(bp, a, d.ret_ts, d.ret_tl) }
        }
        CeGen(g) => {}
        CeNo(c) => {}
      }
      fo : Option(IbFull) = ib_omitted(bp, a, cs, cl, na, ah)
      match fo { Some(gc) => { return ib_gen_call_agg_type(bp, a, gc.di, gc.na, Option(ptr(mut Arg)).Some(gc.ah)) }; None => {} }
      match ce {
        CeGen(g2) => {
          to : Option(IbFull) = ta_omitted(bp, a, usize(g2), na, ah)
          match to { Some(tc) => { return ib_gen_call_agg_type(bp, a, tc.di, tc.na, Option(ptr(mut Arg)).Some(tc.ah)) }; None => {} }
          return ib_gen_call_agg_type(bp, a, usize(g2), na, ah)
        }
        CeFn(d2) => {}
        CeNo(c2) => {}
      }
    }
    ## Slice 4a: an enum literal names its enum; a generic one names no instance, so only an annotation types it.
    Expr::EnumLit(es, el, vs, vl, np, ph) => { return ib_agg_named(bp, a, es, el) }
    ## Slice 3n: `o.inner` — the sub-object's type, for a place rooted at a name (asking emits nothing).
    Expr::Field(fb, ffs, ffl) => {
      if ib_place_pure(fb) {
        plo : Option(IbPlace) = ib_place_of(bp, a, e)
        match plo { Some(pl) => { return ib_agg_bound(bp, a, pl.di, pl.s, pl.n) }; None => {} }
      }
      if ib_place_derefs(fb) { return ib_deref_field_type(bp, a, fb, ffs, ffl) }
      if ib_place_has_index(fb) {
        fbo : Option(IbSt) = ib_agg_type_of(bp, a, fb)
        match fbo {
          Some(fbt) => {
            if ib_st_is_enum(bp, fbt) { return Option(IbSt).None }
            fso : Option(IbSub) = ib_field_agg(bp, a, fbt, ffs, ffl)
            match fso { Some(fsb) => { return Option(IbSt).Some(ib_sub_st(fsb)) }; None => {} }
          }
          None => {}
        }
      }
    }
    ## #1723: `deref(p)` — the pointee its operand's declaration spells, else the one sema recorded (IR-38).
    Expr::Deref(pe) => { return ib_deref_agg_type(bp, a, e, pe) }
    ## #1856: `unchecked v` has `v`'s type.
    Expr::Unchecked(inner) => { return ib_agg_type_of(bp, a, inner) }
    ## #1705: `xs[i]` of an aggregate-element array local — its element type (asking emits nothing).
    Expr::Index(gb, gix) => {
      gpo : Option(IbAgArr) = ib_deep_agarr_ty(bp, a, gb)
      match gpo { Some(gp) => { if ib_ek_pair(gp.ek) { return Option(IbSt).None }; return Option(IbSt).Some(ib_agarr_el(gp)) }; None => {} }
      gvo : Option(IbSt) = ib_view_agg_type(bp, a, gb)
      match gvo { Some(gv) => { return gvo }; None => {} }
      fco : Option(IbFcAt) = ib_fcells(bp, a, gb)
      match fco { Some(fc) => { return Option(IbSt).Some(ib_fcat_el(fc)) }; None => {} }
      tso : Option(IbTupSel) = ib_tup_sel(bp, a, gb, gix)
      match tso { Some(sel) => { tc : IbTupC = sel.c; return ib_agg_named(bp, a, tc.s, tc.n) }; None => {} }
    }
    ## #2289: an `if`'s branches have one type; the first branch that names it answers.
    Expr::If(ic, it, ix) => {
      ito : Option(IbSt) = ib_agg_type_of(bp, a, it)
      match ito { Some(st) => { return ito }; None => { return ib_agg_type_of(bp, a, ix) } }
    }
    ## `x?` — the success payload of its operand's type.
    Expr::Try(ti) => {
      tpo : Option(IbSub) = ib_try_payload_sub(bp, a, ti)
      match tpo { Some(tp) => { return ib_agg_named(bp, a, tp.s, tp.n) }; None => {} }
    }
    Expr::Bitcast(bi, bts, btl) => { return ib_bitcast_agg(bp, a, bi, bts, btl) }
    Expr::Num | Expr::BoolLit | Expr::Bin | Expr::Match
      | Expr::AddrOf | Expr::StrLit | Expr::ArrayLit | Expr::FloatLit
      | Expr::Slice | Expr::CompField | Expr::Lambda | Expr::FnRef => {}
    ## #2245 — a value loop has its `break` values' type.
    Expr::Loop(lb) => { return ib_loop_agg_type(bp, a, e) }
  }
  Option(IbSt).None
}
## #1723: the pointee type `deref(pe)` reads, as its operand's declaration spells it: a pointer name
## declared `ptr(T)`, a call to a concrete function declared `-> ptr(T)`, or `bitcast(ptr(T), x)`. A
## binding with no spelled type (an inferred local, a payload binding) answers `None`. Asking emits
## nothing.
## The declared type span of field `[fs, fs+fl)` in the struct named `[s, s+n)`. Reads the
## declaration only; it emits nothing. For `ib_deref_pointee`: when a struct local's field is a pointer,
## this is the span `ib_pointee` extracts the pointee from.
ib_field_decl_type_span := fn(bp : ptr(mut IbB), s : usize, n : usize, fs : usize, fl : usize) -> Option(IbSpan) {
  bv : IbB = deref(bp)
  sdi := lower_layout::struct_decl_of(bv.decls, bv.src, s, n)
  if sdi < 0 { return Option(IbSpan).None }
  d : Decl = deref(ib_decl_ptr(bv.decls, usize(sdi)))
  mut f := d.fields_head
  loop {
    match f {
      Some(fq) => {
        fd := deref(ast::fld_p(fq))
        if fd.nl == fl and streq(bv.src, fd.ns, fd.nl, fs, fl) {
          if fd.tl == 0 { return Option(IbSpan).None }
          return Option(IbSpan).Some(IbSpan(s = fd.ts, n = fd.tl))
        }
        f = fd.next
      }
      None => { break }
    }
  }
  Option(IbSpan).None
}
ib_deref_pointee := fn(bp : ptr(mut IbB), in out a : rt::Arena, pe : ptr(Expr)) -> Option(IbSpan) {
  match deref(pe) {
    Expr::Var(s, n) => {
      if ib_names_global(bp, s, n) { return Option(IbSpan).None }
      bd : IbBind = ib_lookup(bp, s, n)
      match bd {
        BdVal(v, vts, vtn) => { return ib_pointee(bp, vts, vtn) }
        BdAgg(fr, sd, ts, tn) => {}
        BdMem(mf, mns) => {}
        BdMemRef(mrv, mrn) => {}
        BdArr(af, ats, atn) => {}
        BdArrI(xf, xn, xes, xen) => {}
        BdArrRef(qv, qn, qes, qel) => {}
        BdRef(rv, rsd, rts, rtn) => {}
        BdView(wf, wes, wen) => {}
        BdStr(sf) => {}
        BdNone => {}
      }
    }
    Expr::Call(cs, cl, na, ah) => {
      ci : Option(u64) = ib_ptr_callee(bp, a, cs, cl, na, ah)
      match ci {
        Some(di) => {
          d : Decl = deref(ib_decl_ptr(ib_b_decls(bp), usize(di)))
          po : Option(IbSpan) = ib_pointee(bp, d.ret_ts, d.ret_tl)
          match po { Some(ps) => { if ib_callee_pointee_foreign(bp, d, ps) { return Option(IbSpan).None } }; None => {} }
          return po
        }
        None => { return ib_gen_ret_pointee(bp, a, cs, cl, na, ah) }
      }
    }
    Expr::Unchecked(inner) => { return ib_deref_pointee(bp, a, inner) }
    Expr::Bitcast(inner, ts, tl) => {
      tsp : Option(IbSpan) = ib_sp(bp, a, ts, tl)
      match tsp { Some(t) => { return ib_pointee(bp, t.s, t.n) }; None => {} }
    }
    Expr::Field(b, fs, fl) => {
      ## A struct local's or parameter's pointer field: the field's declared type in the struct definition
      ## names the pointee (`ib_field_decl_type_span`). Handles `sb.data + i` where `sb : StrBuf` and
      ## `.data : ptr(mut u8)`. Asking reads declarations only; it emits nothing.
      ## A view's `.ptr` points at its element, which the view's own type spells (a `str`'s and a `[u8]`'s
      ## spell none, and keep sema's record).
      if fl == 3 and str_at((ib_b_src(bp) + fs), 3) == "ptr" {
        elo : Option(IbVEl) = ib_view_expr_el(bp, a, b)
        match elo { Some(el) => { if el.en != 0 { return Option(IbSpan).Some(IbSpan(s = el.es, n = el.en)) } }; None => {} }
      }
      match deref(b) {
        Expr::Var(vs, vn) => {
          if not ib_names_global(bp, vs, vn) {
            bd : IbBind = ib_lookup(bp, vs, vn)
            mut sts : usize = 0
            mut stn : usize = 0
            match bd {
              BdAgg(fr, sd, ts, tn) => { sts = ts; stn = tn }
              BdRef(rv, rsd, rts, rtn) => { sts = rts; stn = rtn }
              BdVal(v, vts, vtn) => {}
              BdMem(mf, mns) => {}
              BdMemRef(mrv, mrn) => {}
              BdArr(af, ats, atn) => {}
              BdArrI(xf, xn, xes, xen) => {}
              BdArrRef(qv, qn, qes, qel) => {}
              BdView(wf, wes, wen) => {}
              BdStr(sf) => {}
              BdNone => {}
            }
            if stn != 0 {
              fts : Option(IbSpan) = ib_field_decl_type_span(bp, sts, stn, fs, fl)
              match fts {
                Some(ft) => {
                  pto : Option(IbSpan) = ib_pointee(bp, ft.s, ft.n)
                  match pto {
                    Some(pt) => {
                      ## The type span is from the struct's declaration module; check that the pointee
                      ## resolves to the same declaration from here (EDerefForeign, #1797 / IR-38).
                      bv2 : IbB = deref(bp)
                      sdi2 := lower_layout::struct_decl_of(bv2.decls, bv2.src, sts, stn)
                      if sdi2 >= 0 {
                        sd2 : Decl = deref(ib_decl_ptr(bv2.decls, usize(sdi2)))
                        if lower_layout::type_span_resolves_alike(bv2.decls, bv2.src, pt.s, pt.n, sd2.mod_start, sd2.mod_len, 4) { return pto }
                      }
                    }
                    None => {}
                  }
                }
                None => {}
              }
            }
          }
        }
        Expr::Num | Expr::BoolLit | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit | Expr::Field
          | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try
          | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef
          | Expr::Bitcast | Expr::Loop => {}
      }
    }
    Expr::Num | Expr::BoolLit | Expr::Bin | Expr::If | Expr::Match | Expr::StructLit
      | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try
      | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Lambda | Expr::FnRef | Expr::Loop => {}
  }
  Option(IbSpan).None
}
## The pointee of the pointer a call of a generic answers, when the call writes its type arguments: the type
## argument its `-> ptr(mut K)` names, or a type that names none (`-> ptr(mut u64)`). Only a spelling that
## means the same in every module is answered.
ib_gen_ret_pointee := fn(bp : ptr(mut IbB), in out a : rt::Arena, cs : usize, cl : usize, na : usize, ah : Option(ptr(mut Arg))) -> Option(IbSpan) {
  none := Option(IbSpan).None
  decls := ib_b_decls(bp)
  src := ib_b_src(bp)
  ce : IbCallee = ib_callee(bp, a, cs, cl)
  match ce {
    CeGen(gi) => {
      d : Decl = deref(ib_decl_ptr(decls, usize(gi)))
      if na != d.arity { return none }
      ps : IbSpan = ib_pointee(bp, d.ret_ts, d.ret_tl)?
      g : IbGenSub = ib_call_inst(bp, a, usize(gi), ah)
      mut w := ps
      wo : Option(IbSpan) = ib_tparam_arg(src, g, ps.s, ps.n)
      match wo { Some(x) => { w = x }; None => { if ib_names_tparam(src, g, ps.s, ps.n) { return none } } }
      if w.n == 0 or not ib_targ_everywhere(decls, src, w.s, w.n) { return none }
      return Option(IbSpan).Some(w)
    }
    CeFn(x) => {}
    CeNo(c) => {}
  }
  none
}
## The concrete function a call to `[cs, cs+cl)` names when its declaration spells a result type: a
## generic callee's `ptr(T)` names its own parameter, not the instance's type, so it answers `None`.
ib_ptr_callee := fn(bp : ptr(mut IbB), in out a : rt::Arena, cs : usize, cl : usize, na : usize, ah : Option(ptr(mut Arg))) -> Option(u64) {
  ce : IbCallee = ib_callee_of(bp, a, cs, cl, na, ah)
  match ce {
    CeFn(di) => {
      d : Decl = deref(ib_decl_ptr(ib_b_decls(bp), usize(di)))
      if d.ret_tl != 0 and not d.is_generic { return Option(u64).Some(di) }
    }
    CeGen(g) => {}
    CeNo(c) => {}
  }
  Option(u64).None
}
## #1725 review: is `deref(pe)` a call whose callee is declared in ANOTHER module (reached through an
## import alias, `get := m::get`, Modules §4.1) with a pointee that is not proven to be the same type here
## (`ib_callee_pointee_foreign`)? Asking emits nothing.
ib_deref_foreign := fn(bp : ptr(mut IbB), in out a : rt::Arena, pe : ptr(Expr)) -> bool {
  match deref(pe) {
    Expr::Call(cs, cl, na, ah) => {
      ci : Option(u64) = ib_ptr_callee(bp, a, cs, cl, na, ah)
      match ci {
        Some(di) => {
          d : Decl = deref(ib_decl_ptr(ib_b_decls(bp), usize(di)))
          po : Option(IbSpan) = ib_pointee(bp, d.ret_ts, d.ret_tl)
          match po { Some(ps) => { return ib_callee_pointee_foreign(bp, d, ps) }; None => {} }
        }
        None => {}
      }
    }
    Expr::Unchecked(inner) => { return ib_deref_foreign(bp, a, inner) }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::StructLit | Expr::Field
      | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try
      | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => {}
  }
  false
}
## #1725 review: callee `d`'s declared pointee `ps` is spelled in `d`'s own module (Modules §3), but the
## builder resolves every type name from the module being built (`build_one`), and each later layout query
## (`variant_disc`, `enum_layout_words`, `field_byte_place`) re-resolves the same span from there. So when
## `d` is declared in another module, the pointee is taken only when it is PROVEN to denote one type from
## both: every struct and enum name in it, type arguments included, resolves to the same declaration from
## each module, and none is ambiguous here (`lower_layout::type_span_resolves_alike`, the check #1731's
## `ib_sig_resolves_here` makes of a called signature, so one rule decides both). Measured without
## this: a root `E` (`S`) of the same name was laid out in place of `m::E` (`m::S`), and `deref(get(q))`
## answered 1 (2) where 42 was due.
ib_callee_pointee_foreign := fn(bp : ptr(mut IbB), d : Decl, ps : IbSpan) -> bool {
  bv : IbB = deref(bp)
  not lower_layout::type_span_resolves_alike(bv.decls, bv.src, ps.s, ps.n, d.mod_start, d.mod_len, 4)
}
## IR-38 (#1786 cause 4): what sema recorded as the type `deref(pe)` reads, for the `deref` node `de`.
## `RpType`: the pointee, proven to name one type here. `RpForeign`: a pointee written in another module
## whose names are not proven to mean the same declarations here. `RpNone`: no record to take.
IbRecPt := enum { RpType(IbSpan), RpForeign, RpNone }
## The record is the spelling sema keeps for the `deref` node itself (docs/ir.md §3.8 item 8): the
## pointee inside its operand's recorded type, with a bare type parameter of a generic declaration
## replaced by what the instance at hand binds it to (`sema_spell_pointee`). It is taken only as a bare
## text spelling (no wrapper, no builtin form) that leaves no type parameter of its generic declaration
## unbound. The builder lays the text out from the module being built, so it is taken only when every
## struct and enum name in it means the same declaration from the module that wrote it
## (`type_span_resolves_alike`, the rule `ib_callee_pointee_foreign` applies to a callee's `-> ptr(T)`).
## A node with no record, or one in no module the file table names, is `RpNone`: never a guess (D6).
## Asking emits nothing.
ib_deref_recorded := fn(bp : ptr(mut IbB), de : ptr(Expr)) -> IbRecPt {
  sp : TySpell = sty_spell_get_cur(de)
  ib_spell_here(bp, sp)
}
## The type the recorded spelling `sp` names, as one the module being built may lay out (the rule above).
ib_spell_here := fn(bp : ptr(mut IbB), sp : TySpell) -> IbRecPt {
  bv : IbB = deref(bp)
  f : SpellForm = sp.form
  match f { SfText => {}; SfBytesView | SfI64 | SfCharLit | SfU8 | SfTupleLit => { return IbRecPt.RpNone } }
  if sp.n == 0 or sp.layers != 0 or ast::span_is_synthetic(sp.s) { return IbRecPt.RpNone }
  if sema::sema_spell_unbound(sp, bv.src) { return IbRecPt.RpNone }
  wm : sema::SpanMod = sema::sema_span_module(bv.decls, bv.src, sp.s)
  if not wm.found { return IbRecPt.RpNone }
  if not lower_layout::type_span_resolves_alike(bv.decls, bv.src, sp.s, sp.n, wm.s, wm.n, 4) { return IbRecPt.RpForeign }
  IbRecPt.RpType(IbSpan(s = sp.s, n = sp.n))
}
## The pointee `deref(pe)` reads (`de` the `deref` node): the one its operand's declaration spells
## (`ib_deref_pointee`), else the one sema recorded (`ib_deref_recorded`). Asking emits nothing.
ib_deref_pointee_of := fn(bp : ptr(mut IbB), in out a : rt::Arena, de : ptr(Expr), pe : ptr(Expr)) -> Option(IbSpan) {
  po : Option(IbSpan) = ib_deref_pointee(bp, a, pe)
  match po { Some(ps) => { return po }; None => {} }
  if ib_deref_foreign(bp, a, pe) { return Option(IbSpan).None }
  rp : IbRecPt = ib_deref_recorded(bp, de)
  match rp {
    RpType(rs) => { return Option(IbSpan).Some(rs) }
    RpForeign => {}
    RpNone => {}
  }
  Option(IbSpan).None
}
## The pointee a STORE through the pointer `pe` writes: the one its declaration spells
## (`ib_deref_pointee`), else the one inside the type sema recorded for `pe` itself
## (`sema::sema_ptr_pointee`) — a statement `deref(pe) = v` has no `deref` node to carry a record. Asking
## emits nothing.
ib_store_pointee := fn(bp : ptr(mut IbB), in out a : rt::Arena, pe : ptr(Expr)) -> Option(IbSpan) {
  po : Option(IbSpan) = ib_deref_pointee(bp, a, pe)
  match po { Some(ps) => { return po }; None => {} }
  if ib_deref_foreign(bp, a, pe) { return Option(IbSpan).None }
  sp : TySpell = sema::sema_ptr_pointee(pe, ib_b_src(bp))
  rp : IbRecPt = ib_spell_here(bp, sp)
  match rp {
    RpType(rs) => { return Option(IbSpan).Some(rs) }
    RpForeign => {}
    RpNone => {}
  }
  Option(IbSpan).None
}
## #1723: the aggregate type `deref(pe)` reads whole — its pointee (`ib_deref_pointee_of`), when that is an
## enum the builder lays out or a WORD-tier struct (the only struct a place through a pointer may be, see
## "places"). Asking emits nothing.
ib_deref_agg_type := fn(bp : ptr(mut IbB), in out a : rt::Arena, de : ptr(Expr), pe : ptr(Expr)) -> Option(IbSt) {
  po : Option(IbSpan) = ib_deref_pointee_of(bp, a, de, pe)
  match po {
    Some(ps) => {
      sto : Option(IbSt) = ib_agg_named(bp, a, ps.s, ps.n)
      match sto {
        Some(st) => { if ib_st_is_enum(bp, st) or ib_deref_byte_whole(bp, a, st) or ib_struct_ptr_ok(bp, a, st) { return sto } }
        None => {}
      }
    }
    None => {}
  }
  Option(IbSt).None
}
## #1998: may struct `st` be read WHOLE through `deref(p)` though no place through a pointer reaches it? A
## BYTE-tier struct (`lower_layout::layout_kind`) may: the read is a copy of its `size` bytes into a fresh
## object, and every offset the builder then reads the object at is `lower_layout::field_byte_place`, the
## §6.1 offset (Types §6.1) every legacy reader of such a pointee uses (`deref(p).f`), so the copy is the
## legacy whole read (`movq` word by word into a §6.1 local) cut to the object. A field through the
## pointer is read and written at the same offsets (`ib_struct_ptr_why`). A
## `@packed` pointee stays refused (`EDerefLevered`): no legacy whole read of one was measured.
ib_deref_byte_whole := fn(bp : ptr(mut IbB), in out a : rt::Arena, st : IbSt) -> bool {
  bv : IbB = deref(bp)
  lk := lower_layout::layout_kind(bv.decls, bv.src, st.s, st.n, a)
  lower_layout::layout_kind_is_byte(lk)
}
## Epic #1992: may BYTE-tier struct `st` cross a call BY PLACE — an `out` / `in out` parameter, or the
## address `ptr(x)` of a local or of such a parameter? The callee reads and writes the caller's own place
## (Functions §2.1, §2.3), whose bytes are the §6.1 image: measured on x86_64's legacy emitter, whose
## caller passes the address of its local laid out at the `field_byte_place` offsets and whose callee
## reads and writes the fields there, at their widths. The twins are not measured, so asking marks the
## function `fn_byte_param` and their selectors keep it legacy, as for a by-value one (#2000).
ib_byte_ref_ok := fn(bp : ptr(mut IbB), in out a : rt::Arena, st : IbSt) -> bool {
  if ib_st_is_enum(bp, st) or not ib_deref_byte_whole(bp, a, st) { return false }
  fn_set_byte_param(ib_b_f(bp))
  true
}
## #1723: why `deref(pe)` read whole is not built — the construct a refusal names — or `EDeref` when it
## can be: neither spelled nor recorded (`EDerefPointee`), names no aggregate the builder lays out
## (`EDerefUnlaid`), is a struct no pointer may reach (`ib_struct_ptr_why`: `EDerefLevered`,
## `EDerefNested`, `EDerefTier`), or is a pointee written in another module and not proven to be the
## same type here (`EDerefForeign`).
ib_deref_why := fn(bp : ptr(mut IbB), in out a : rt::Arena, de : ptr(Expr), pe : ptr(Expr)) -> Construct {
  po : Option(IbSpan) = ib_deref_pointee_of(bp, a, de, pe)
  match po {
    Some(ps) => {
      sto : Option(IbSt) = ib_agg_named(bp, a, ps.s, ps.n)
      match sto {
        Some(st) => {
          if ib_st_is_enum(bp, st) or ib_deref_byte_whole(bp, a, st) { return Construct.EDeref }
          wo : Option(Construct) = ib_struct_ptr_why(bp, a, st)
          match wo { Some(wc) => { return wc }; None => { return Construct.EDeref } }
        }
        None => { return Construct.EDerefUnlaid }
      }
    }
    None => {}
  }
  if ib_deref_foreign(bp, a, pe) { return Construct.EDerefForeign }
  rp : IbRecPt = ib_deref_recorded(bp, de)
  match rp {
    RpForeign => { return Construct.EDerefForeign }
    RpType(rs) => {}
    RpNone => {}
  }
  Construct.EDerefPointee
}
## Refuse the aggregate expression `e` for reason `w`: a `deref` under the cause `ib_deref_why` names
## (#1723), any other expression under its own construct.
ib_refuse_agg := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), w : NyWhy) {
  match deref(e) {
    Expr::Deref(pe) => {
      c : Construct = ib_deref_why(bp, a, e, pe)
      sp : Option(u64) = expr_span(e)
      ib_refuse(bp, c, w, sp)
      return
    }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit
      | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try
      | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef
      | Expr::Bitcast | Expr::Loop => {}
  }
  ib_refuse_expr(bp, e, w)
}
## Does the name `[s, s+n)` resolve to a module value by span identity (`m::NAME` after the front half)?
ib_names_global := fn(bp : ptr(mut IbB), s : usize, n : usize) -> bool {
  g : Option(u64) = ib_decl_named_at(ib_b_decls(bp), ib_b_src(bp), s, n, false)
  match g { Some(x) => { true }; None => { false } }
}
## #1960: the module value a name reads whole when it is a `mut` global of a niche-folded type
## (`mut G : Option(ptr(T)) = Option.None`, `lower_layout::global_has_folded_ptr_cell`), else None.
## Resolved in `ib_bx_var`'s order: a span that IS a module value's own name span is that value; else a
## local binding of the name shadows every global; else the module value by name (`ib_global_decl`,
## which refuses an ambiguous one).
ib_folded_global := fn(bp : ptr(mut IbB), s : usize, n : usize) -> Option(u64) {
  mut gd : Option(u64) = ib_decl_named_at(ib_b_decls(bp), ib_b_src(bp), s, n, false)
  match gd {
    Some(x) => {}
    None => {
      b : IbBind = ib_lookup(bp, s, n)
      match b {
        BdNone => { gd = ib_global_decl(bp, s, n) }
        BdVal | BdAgg | BdMem | BdArr | BdArrI | BdRef | BdView | BdStr | BdArrRef | BdMemRef => { return Option(u64).None }
      }
    }
  }
  match gd {
    Some(x) => {
      d : Decl = deref(ib_decl_ptr(ib_b_decls(bp), usize(x)))
      if lower_layout::global_has_folded_ptr_cell(d, ib_b_src(bp)) { return gd }
    }
    None => {}
  }
  Option(u64).None
}
## #1960: global `di` (`ib_folded_global`) read whole — a fresh object copied from `addr @G`, as a
## by-reference parameter's value is (`BdRef`), so no local aliases the global's cell. The cell is ONE
## word (Types §6.2); a layout that says otherwise is a disagreement, never a wider copy.
ib_folded_global_read := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), di : usize, st : IbSt) -> Option(IbObj) {
  if st.size != 8 {
    ib_refuse_expr(bp, e, NyWhy.NwDisagree)
    return Option(IbObj).None
  }
  d : Decl = deref(ib_decl_ptr(ib_b_decls(bp), di))
  cfr := ib_new_obj(bp, a, st)
  pa := ib_global_addr(bp, a, di, d)
  opa := o_vreg(pa)
  ib_copy_into(bp, a, cfr, opa, st.size)
  Option(IbObj).Some(IbObj(fr = cfr, fresh = true))
}

## The aggregate value `e` of struct type `st`, in memory. A view where the library's struct `Slice(T)` is due (a
## tuple's component, a store into an `out` / `in out` view) is its own pair, the struct's two words.
ib_agg := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), st : IbSt) -> Option(IbObj) {
  if ib_b_failed(bp) { return Option(IbObj).None }
  elo : Option(IbVEl) = ib_st_view_el(bp, a, st.s, st.n)
  match elo {
    Some(el) => {
      if ib_is_view_expr(bp, a, e) {
        wo : Option(IbVObj) = ib_view_value(bp, a, e, Option(IbVEl).Some(el))
        match wo { Some(w) => { ib_cross_view(bp, el); return Option(IbObj).Some(IbObj(fr = w.fr, fresh = w.fresh)) }; None => { return Option(IbObj).None } }
      }
    }
    None => {}
  }
  ib_agg_own(bp, a, e, st)
}
## The aggregate value `e` as a struct or enum. Sema must have recorded `e` as an aggregate.
ib_agg_own := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), st : IbSt) -> Option(IbObj) {
  if ib_b_failed(bp) { return Option(IbObj).None }
  ## #1856: `unchecked v` is `v` built in an `unchecked` region, as `ib_bx` builds a scalar one.
  ino : Option(ptr(Expr)) = ib_unch_inner(e)
  match ino {
    Some(inner) => {
      ou := ib_b_unch(bp)
      ib_plain(bp, a, Op.OpUnch)
      ib_b_set_unch(bp, true)
      uo : Option(IbObj) = ib_agg(bp, a, inner, st)
      ib_b_set_unch(bp, ou)
      ib_plain(bp, a, Op.OpEnd)
      return uo
    }
    None => {}
  }
  ifo : Option(IbIfE) = ib_if_parts(e)
  match ifo { Some(ip) => { return ib_agg_if(bp, a, ip, st) }; None => {} }
  if ib_diverging_call(bp, a, e) { return Option(IbObj).None }
  t : VTy = sty_get_cur(e)
  if not ib_vty_is_agg(t) {
    mut w : NyWhy = ib_vty_why(t)
    if not nywhy_is_gap(w) { w = NyWhy.NwDisagree }
    ib_refuse_expr(bp, e, w)
    return Option(IbObj).None
  }
  ## Slice 4a: an enum literal is built at the type its position gives it (an instance, for a generic
  ## enum), provided it names that enum.
  if ib_is_enum_lit(e) { return ib_agg_enum_lit(bp, a, e, st) }
  et : Option(IbSt) = ib_agg_type_of(bp, a, e)
  match et {
    Some(x) => {
      if x.di != st.di {
        ib_refuse_expr(bp, e, NyWhy.NwDisagree)
        return Option(IbObj).None
      }
    }
    None => {
      ## #1723: a `deref(p)` names the `deref`'s own cause (`ib_refuse_agg`); anything else is a call
      ## in aggregate position, named by `ib_agg_call_why`.
      if ib_is_deref(e) { ib_refuse_agg(bp, a, e, NyWhy.NwOutside) } else { ib_refuse_call(bp, e, NyWhy.NwOutside, ib_agg_call_why(bp, a, e)) }
      return Option(IbObj).None
    }
  }
  match deref(e) {
    Expr::StructLit(ss, sl, nf, fh) => { return ib_agg_lit(bp, a, e, st, nf, fh) }
    Expr::Deref(pe) => {
      ## #1723: the pointee read whole (Memory §4.3) — a fresh object copied from the address, as a
      ## by-reference parameter's value is: the pointee's memory is never aliased by a local.
      pvo : Option(VRegId) = ib_bx(bp, a, pe)
      match pvo {
        Some(pv) => {
          if not kty_is_ptr(vreg_ty(ib_b_f(bp), usize(pv))) {
            ib_refuse_expr(bp, e, NyWhy.NwDisagree)
            return Option(IbObj).None
          }
          cfr := ib_new_obj(bp, a, st)
          opv := o_vreg(pv)
          ib_copy_into(bp, a, cfr, opv, st.size)
          ## Two legacy emitters store such a pointee as one word (#1727): `ir::fn_deref_whole`.
          fn_set_deref_whole(ib_b_f(bp))
          return Option(IbObj).Some(IbObj(fr = cfr, fresh = true))
        }
        None => { return Option(IbObj).None }
      }
    }
    Expr::Var(s, n) => {
      fg : Option(u64) = ib_folded_global(bp, s, n)
      match fg { Some(x) => { return ib_folded_global_read(bp, a, e, usize(x), st) }; None => {} }
      b : IbBind = ib_lookup(bp, s, n)
      match b {
        BdAgg(fr, sd, ts, tn) => { return Option(IbObj).Some(IbObj(fr = fr, fresh = false)) }
        BdVal(v, vts, vtn) => {}
        BdMem(mf, mns) => {}
        BdMemRef(mrv, mrn) => {}
        BdArr(af, ats, atn) => {}
        BdArrI(xf, xn, xes, xen) => {}
        BdArrRef(qv, qn, qes, qel) => {}
        BdRef(rv, rsd, rts, rtn) => {
          ## The value a parameter holds by reference, read whole: a fresh object copied from its address
          ## (a value of the caller's memory is never aliased by a local or passed on uncopied).
          cfr := ib_new_obj(bp, a, st)
          orv := o_vreg(rv)
          ib_copy_into(bp, a, cfr, orv, st.size)
          return Option(IbObj).Some(IbObj(fr = cfr, fresh = true))
        }
        BdView(wf, wes, wen) => {}
        BdStr(sf) => {}
        BdNone => {
          ## #1639: a `mut` struct global read whole — a fresh object copied from its place (a snapshot:
          ## a later write to the global does not reach it).
          gpo : Option(IbPlace) = ib_place_name(bp, a, s, n)
          match gpo {
            Some(gpl) => {
              gfr := ib_new_obj(bp, a, st)
              gsrc := ib_place_base(gpl)
              ib_copy_into(bp, a, gfr, gsrc, st.size)
              return Option(IbObj).Some(IbObj(fr = gfr, fresh = true))
            }
            None => {}
          }
          ## #1837: an immutable struct global read whole — its literal built into a fresh object.
          mut lgd : Option(u64) = ib_decl_named_at(ib_b_decls(bp), ib_b_src(bp), s, n, false)
          match lgd { Some(lx) => {}; None => { lgd = ib_global_decl(bp, s, n) } }
          lso : Option(IbSt) = ib_global_struct(bp, a, lgd, IbGRead.GrLit)
          match lso {
            Some(lst) => {
              match lgd {
                Some(ly) => {
                  ld : Decl = deref(ib_decl_ptr(ib_b_decls(bp), usize(ly)))
                  lnf := usize(lower_layout::global_word_struct_cells(ld))
                  return ib_agg_lit(bp, a, ld.value, st, lnf, ib_struct_lit_args(ld.value))
                }
                None => {}
              }
            }
            None => {}
          }
        }
      }
    }
    Expr::Call(cs, cl, na, ah) => {
      ## Slice 3d: a call's aggregate result, received in a fresh frame object.
      co : CallOut = ib_call(bp, a, e, cs, cl, na, ah)
      match co {
        CoAgg(rf) => { return Option(IbObj).Some(IbObj(fr = rf, fresh = true)) }
        CoRefused => { return Option(IbObj).None }
        CoValue(v) => {}
        CoVoid => {}
      }
    }
    Expr::Field(fb, ffs, ffl) => {
      ## Slice 3n: a sub-object read whole — copied out of its place into a fresh object.
      if ib_place_pure(fb) or ib_place_steps(fb) {
        plo : Option(IbPlace) = ib_place_of(bp, a, e)
        match plo {
          Some(pl) => {
            cfr := ib_new_obj(bp, a, st)
            src := ib_place_addr(bp, a, pl)
            ocf := o_frame(cfr)
            mut it := inst0(Op.OpCopy)
            set_a(it, ocf)
            set_b(it, src)
            it.n = st.size
            k := emit(ib_b_f(bp), a, it)
            return Option(IbObj).Some(IbObj(fr = cfr, fresh = true))
          }
          None => { if ib_b_failed(bp) { return Option(IbObj).None } }
        }
      }
    }
    ## #1705: an element of an aggregate-element array read whole — the index checked, the element copied
    ## out of its place into a fresh object.
    Expr::Index(gb, gix) => {
      eplo : Option(IbPlace) = ib_agarr_index_place(bp, a, e, gb, gix)
      match eplo {
        Some(epl) => {
          efr := ib_new_obj(bp, a, st)
          esrc := ib_place_addr(bp, a, epl)
          oef := o_frame(efr)
          mut eit := inst0(Op.OpCopy)
          set_a(eit, oef)
          set_b(eit, esrc)
          eit.n = st.size
          ek := emit(ib_b_f(bp), a, eit)
          return Option(IbObj).Some(IbObj(fr = efr, fresh = true))
        }
        None => { return Option(IbObj).None }
      }
    }
    Expr::Try(ti) => { return ib_agg_try(bp, a, e, ti, st) }
    Expr::Bitcast(bi, bts, btl) => { return ib_agg_bitcast(bp, a, bi, st) }
    Expr::Num | Expr::BoolLit | Expr::Bin | Expr::If | Expr::Match | Expr::EnumLit
      | Expr::AddrOf | Expr::StrLit | Expr::ArrayLit | Expr::FloatLit
      | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef => {}
    Expr::Loop(lb) => {
      lf := ib_agg_loop(bp, a, lb, st)
      if ib_b_failed(bp) { return Option(IbObj).None }
      return Option(IbObj).Some(IbObj(fr = lf, fresh = true))
    }
  }
  ib_refuse_call(bp, e, NyWhy.NwOutside, Construct.ECallAggPos)
  Option(IbObj).None
}
## Why a call in aggregate position has no aggregate type: its callee's own cause when it resolves to no
## function, else a result the builder does not receive as an aggregate.
ib_agg_call_why := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr)) -> Construct {
  match deref(e) {
    Expr::Call(cs, cl, na, ah) => {
      ce : IbCallee = ib_callee_of(bp, a, cs, cl, na, ah)
      match ce { CeFn(x) => { Construct.ECallAggPos }; CeGen(g) => { Construct.ECallGenericSig }; CeNo(c) => { c } }
    }
    Expr::Var | Expr::StructLit | Expr::Num | Expr::BoolLit | Expr::Bin | Expr::If | Expr::Match | Expr::EnumLit
      | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Field
      | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => {
      Construct.ECallAggPos
    }
  }
}
## Is the place expression `b` rooted at a name through field steps only (so resolving it emits nothing)?
ib_place_pure := fn(b : ptr(Expr)) -> bool {
  match deref(b) {
    Expr::Var(s, n) => { true }
    Expr::Field(fb, fs, fl) => { ib_place_pure(fb) }
    Expr::Num | Expr::BoolLit | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit | Expr::EnumLit
      | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try | Expr::FloatLit
      | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => { false }
  }
}
## #2238: is the place expression `b` rooted at a `deref`, through field steps only (`deref(q)`,
## `deref(q).a`)? Its type is asked without emitting (`ib_deref_field_type`); resolving it evaluates the
## pointer, so the place is resolved once.
ib_place_derefs := fn(b : ptr(Expr)) -> bool {
  match deref(b) {
    Expr::Deref(pe) => { true }
    Expr::Field(fb, fs, fl) => { ib_place_derefs(fb) }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit
      | Expr::EnumLit | Expr::AddrOf | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try | Expr::FloatLit
      | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => { false }
  }
}
## Does the place expression `b` step through an index (`xs[i].f`, `xs[i].inner`)?
ib_place_has_index := fn(b : ptr(Expr)) -> bool {
  match deref(b) {
    Expr::Index(ib, ix) => { true }
    Expr::Field(fb, fs, fl) => { ib_place_has_index(fb) }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit
      | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Try | Expr::FloatLit
      | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => { false }
  }
}
## The address operand of place `pl` (its base advanced by the place's offset).
ib_place_addr := fn(bp : ptr(mut IbB), in out a : rt::Arena, pl : IbPlace) -> Opnd {
  if opndk_is_frame(pl.bk) { return ib_frame_at(bp, a, FrameId(usize(pl.bv)), pl.off) }
  ib_ptr_plus(bp, a, VRegId(usize(pl.bv)), pl.off)
}
## A struct literal `S(f0 = e0, …)` into a fresh object. The parser hands the initializers over in the
## struct's DECLARATION order (TYP-8), and they are evaluated and stored in that order; a literal that
## does not initialize every field is outside 3a. A struct with padding is zeroed first, so no byte of
## the object is undefined.
ib_agg_lit := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), st : IbSt, nf : usize, fh : Option(ptr(mut Arg))) -> Option(IbObj) {
  fr := ib_new_obj(bp, a, st)
  if ib_struct_padded(bp, a, st) or nf < ib_struct_nfields(bp, st) { ib_zero_obj(bp, a, fr, st.size) }
  if not ib_agg_lit_into(bp, a, e, st, fh, fr, 0) { return Option(IbObj).None }
  Option(IbObj).Some(IbObj(fr = fr, fresh = true))
}
## The number of fields struct `st` declares.
ib_struct_nfields := fn(bp : ptr(mut IbB), st : IbSt) -> usize {
  d : Decl = deref(ib_decl_ptr(ib_b_decls(bp), st.di))
  mut nfd : usize = 0
  mut cf := d.fields_head
  loop { match cf { Some(cq) => { cfd := deref(ast::fld_p(cq)); nfd = nfd + 1; cf = cfd.next }; None => { break } } }
  nfd
}
## The fields of struct literal `e` (type `st`) stored into object `fr` at byte offset `boff` — 0 for the
## literal's own object, a field's place for a nested literal (slice 3n), which the outermost object's
## zeroing already covers (`ib_struct_padded` counts a nested field as padding).
## Slice 3e: a literal of a `@packed` struct may leave TRAILING `@offset` fields unwritten — aliases of
## bytes an earlier field writes (the parser emits the written fields as a declaration-order prefix and
## refuses a gap); the object was zeroed, so no byte is undefined.
ib_agg_lit_into := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), st : IbSt, fh : Option(ptr(mut Arg)), fr : FrameId, boff : usize) -> bool {
  bv : IbB = deref(bp)
  d : Decl = deref(ib_decl_ptr(bv.decls, st.di))
  mut f := d.fields_head
  mut g : Option(ptr(mut Arg)) = fh
  loop {
    match f {
      Some(fq) => {
        fd := deref(ast::fld_p(fq))
        match g {
          Some(gq) => {
            ga := deref(arg_p(gq))
            flo : Option(IbFld) = ib_field(bp, a, st, fd.ns, fd.nl)
            match flo {
              Some(fld0) => {
                fld := ib_fld_plus(fld0, boff)
                vo : Option(VRegId) = ib_value_ctx(bp, a, ga.e, IbKS(ty = fld.ty, sg = fld.sg))
                match vo { Some(v) => { ib_store_field(bp, a, fr, fld, v) }; None => { return false } }
              }
              None => {
                ## Slice 3c: an array field takes an array literal, stored element by element, or (#1819)
                ## any array value of its layout, copied.
                afo : Option(IbArrAt) = ib_arr_field(bp, a, o_frame(fr), st, fd.ns, fd.nl)
                match afo {
                  Some(ap0) => {
                    ap := IbArrAt(bk = ap0.bk, bv = ap0.bv, off = ByteOff(usize(ap0.off) + boff), n = ap0.n, ty = ap0.ty, sg = ap0.sg, stride = ap0.stride)
                    if not ib_arr_into(bp, a, ga.e, ap) { return false }
                  }
                  None => {
                    ## #2001: a view field, its pair stored at its place. Asked first: `Slice(T)` is the
                    ## library's struct too, and a view value is no struct (`ib_agg`).
                    yo : Option(IbVF) = ib_view_fld(bp, a, st, fd.ns, fd.nl)
                    mut sbo : Option(IbSub) = Option(IbSub).None
                    match yo { Some(yf) => {}; None => { sbo = ib_field_agg(bp, a, st, fd.ns, fd.nl) } }
                    ## Slice 3n: a struct or enum field, built at its place.
                    match sbo {
                      Some(sb) => { if not ib_agg_into(bp, a, ga.e, ib_sub_st(sb), fr, boff + sb.off) { return false } }
                      None => {
                        match yo {
                          Some(yf) => { if not ib_view_pair_into(bp, a, ga.e, Option(IbVEl).Some(ib_vf_el(yf)), fr, boff + yf.off) { return false } }
                          None => {
                            ## An array of structs or enums, built at its place.
                            agr : Option(IbAgArr) = ib_agarr_field_ty(bp, a, fd.ts, fd.tl, fd.wsize)
                            fp := lower_layout::field_byte_place(bv.decls, bv.src, st.s, st.n, fd.ns, fd.nl, a)
                            match agr {
                              Some(ar) => {
                                if not fp.addressable or fp.off < 0 { ib_refuse_expr(bp, e, NyWhy.NwOutside); return false }
                                if not ib_agarr_into(bp, a, ga.e, ar, fr, boff + usize(fp.off)) { return false }
                              }
                              None => { if not ib_cells_into(bp, a, e, ga.e, st, fd, fr, boff) { return false } }
                            }
                          }
                        }
                      }
                    }
                  }
                }
              }
            }
            g = ga.next
          }
          None => {
            if lower_layout::field_offset_attr(bv.src, fd.ns) < 0 { ib_refuse_expr(bp, e, NyWhy.NwOutside); return false }
          }
        }
        f = fd.next
      }
      None => { break }
    }
  }
  match g { Some(gx) => { ib_refuse_expr(bp, e, NyWhy.NwOutside); return false }; None => {} }
  true
}
## Epic #1992: field `fd` of struct `st`, a run of niche-folded `Option(ptr(T))` cells
## (`ib_folded_arr_len`), stored from the array literal `v` into object `fr`, the struct at byte `boff`:
## each element in its own pointer word, left to right. In a fill `[v; N]` every element is one node, so
## it is built once per cell only when it has no effect: a bare `Option.None` (`ib_none_lit`). `e` is the
## struct literal a refusal names.
ib_cells_into := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), v : ptr(Expr), st : IbSt, fd : ast::FieldDecl, fr : FrameId, boff : usize) -> bool {
  bv : IbB = deref(bp)
  no : Option(u64) = ib_folded_arr_len(bp, a, fd.ts, fd.tl)
  mut n : usize = 0
  match no { Some(x) => { n = usize(x) }; None => { ib_refuse_expr(bp, e, NyWhy.NwOutside); return false } }
  fp := lower_layout::field_byte_place(bv.decls, bv.src, st.s, st.n, fd.ns, fd.nl, a)
  es := lower_layout::arr_field_elem_span(bv.src, fd.ts, fd.tl)
  esp : IbSpan = ib_type_span_full(bv.src, es.s, es.n)
  so : Option(IbSt) = ib_agg_named(bp, a, esp.s, esp.n)
  match so {
    Some(el) => {
      match deref(v) {
        Expr::ArrayLit(nel, eh) => {
          if nel != n or not fp.addressable or fp.off < 0 { ib_refuse_expr(bp, v, NyWhy.NwOutside); return false }
          mut g : Option(ptr(mut Arg)) = eh
          mut prev : Option(ptr(Expr)) = Option(ptr(Expr)).None
          mut i : usize = 0
          loop {
            match g {
              Some(gq) => {
                ga := deref(arg_p(gq))
                match prev { Some(pe) => { if pe == ga.e and not ib_none_lit(bp, ga.e) { ib_refuse_expr(bp, v, NyWhy.NwOutside); return false } }; None => {} }
                if not ib_agg_into(bp, a, ga.e, el, fr, boff + usize(fp.off) + 8 * i) { return false }
                prev = Option(ptr(Expr)).Some(ga.e)
                i = i + 1
                g = ga.next
              }
              None => { break }
            }
          }
          if i == n { return true }
        }
        Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit
          | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::Index | Expr::Try
          | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast
          | Expr::Loop => {}
      }
    }
    None => {}
  }
  ib_refuse_expr(bp, v, NyWhy.NwOutside)
  false
}
## Is `e` an enum literal without a payload (`Option.None`)?
ib_none_lit := fn(bp : ptr(mut IbB), e : ptr(Expr)) -> bool {
  match deref(e) {
    Expr::EnumLit(es, el, vs, vl, np, ph) => { np == 0 }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit
      | Expr::Field | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try
      | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast
      | Expr::Loop => { false }
  }
}
## `fd` moved `off` bytes further into its object.
ib_fld_plus := fn(fd : IbFld, off : usize) -> IbFld { IbFld(off = ByteOff(usize(fd.off) + off), ty = fd.ty, sg = fd.sg, be = fd.be) }

## ── nested aggregate fields (slice 3n, `docs/ir-slice-4.md` §4) ──
##
## A field whose type is a struct or an enum the builder lays out is a SUB-OBJECT at the field's byte
## place (`lower_layout::field_byte_place`, the one answer every tier gives): a literal for it is built in
## place, a field read through it is a place one level deeper (`ib_place_of` on `o.inner`), and a whole
## read or write of it is a `copy` of its bytes. A struct holding one crosses a call or a pointer only
## when its whole image is the WORD-tier one x86_64's legacy emitter shares (`ib_struct_image_why`,
## IR-39); otherwise the sub-object's layout stays internal to one function.

## A sub-object: its byte offset in the enclosing object and its own type (flat, for the seed, #912).
IbSub := struct { off : usize, di : usize, s : usize, n : usize, size : usize }
ib_sub_st := fn(sb : IbSub) -> IbSt { IbSt(di = sb.di, s = sb.s, n = sb.n, size = sb.size, align = 8) }
## Field `[fs, fs+fl)` of struct `st` when it is a struct or enum sub-object.
ib_field_agg := fn(bp : ptr(mut IbB), in out a : rt::Arena, st : IbSt, fs : usize, fl : usize) -> Option(IbSub) {
  bv : IbB = deref(bp)
  d : Decl = deref(ib_decl_ptr(bv.decls, st.di))
  mut f := d.fields_head
  loop {
    match f {
      Some(fq) => {
        fd := deref(ast::fld_p(fq))
        if fd.nl == fl and streq(bv.src, fd.ns, fd.nl, fs, fl) {
          ko : Option(IbKS) = ib_field_ks(bv.decls, bv.src, fd.ts, fd.tl)
          match ko { Some(k) => { return Option(IbSub).None }; None => {} }
          fsp : IbSpan = ib_type_span_full(bv.src, fd.ts, fd.tl)
          so : Option(IbSt) = ib_agg_named(bp, a, fsp.s, fsp.n)
          match so {
            Some(sub) => {
              fp := lower_layout::field_byte_place(bv.decls, bv.src, st.s, st.n, fs, fl, a)
              if not fp.addressable or fp.off < 0 { return Option(IbSub).None }
              if usize(fp.off) + sub.size > st.size { return Option(IbSub).None }
              return Option(IbSub).Some(IbSub(off = usize(fp.off), di = sub.di, s = sub.s, n = sub.n, size = sub.size))
            }
            None => { return Option(IbSub).None }
          }
        }
        f = fd.next
      }
      None => { break }
    }
  }
  Option(IbSub).None
}
## The value `e` of aggregate type `st` built into object `fr` at byte offset `off`: a struct or enum
## literal in place, any other value built (or found) first and copied in.
ib_agg_into := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), st : IbSt, fr : FrameId, off : usize) -> bool {
  if ib_is_enum_lit(e) and ib_st_is_enum(bp, st) { return ib_agg_enum_lit_into(bp, a, e, st, fr, off) }
  if ib_is_enum_lit(e) and ib_st_is_union(bp, st) { return ib_union_lit_into(bp, a, e, st, fr, off) }
  sl : Option(IbSpan) = ib_struct_lit_name(e)
  match sl {
    Some(nm) => {
      so : Option(IbSt) = ib_struct_named(bp, a, nm.s, nm.n)
      match so {
        Some(lst) => {
          if lst.di == st.di { return ib_agg_lit_into(bp, a, e, st, ib_struct_lit_args(e), fr, off) }
        }
        None => {}
      }
      ib_refuse_expr(bp, e, NyWhy.NwOutside)
      return false
    }
    None => {}
  }
  oo : Option(IbObj) = ib_agg(bp, a, e, st)
  match oo {
    Some(o) => {
      dst := ib_frame_at(bp, a, fr, off)
      osrc := o_frame(o.fr)
      mut it := inst0(Op.OpCopy)
      set_a(it, dst)
      set_b(it, osrc)
      it.n = st.size
      i := emit(ib_b_f(bp), a, it)
      return true
    }
    None => {}
  }
  false
}
## The address operand of byte `off` of frame object `fr`: the object itself at 0, else a `ptr` to it
## advanced by `off` (`gep`).
ib_frame_at := fn(bp : ptr(mut IbB), in out a : rt::Arena, fr : FrameId, off : usize) -> Opnd {
  if off == 0 { return o_frame(fr) }
  base := ib_addr_obj(bp, a, fr)
  ib_ptr_plus(bp, a, base, off)
}
## `p + off` for the `ptr` vreg `p`.
ib_ptr_plus := fn(bp : ptr(mut IbB), in out a : rt::Arena, p : VRegId, off : usize) -> Opnd {
  if off == 0 { return o_vreg(p) }
  one := ib_konst(bp, a, ib_ks_i64(Sgn.SgU), 1)
  q := ib_fresh(bp, a, IbKS(ty = Kty.KPtr, sg = Sgn.SgNone))
  mut gi := inst0(Op.OpGep)
  gi.ty = Kty.KPtr
  set_dst(gi, q)
  ob := o_vreg(p)
  oi := o_vreg(one)
  set_a(gi, ob)
  set_b(gi, oi)
  gi.off = i64(off)
  k := emit(ib_b_f(bp), a, gi)
  o_vreg(q)
}
## The name a struct literal spells, and its initializers.
ib_struct_lit_name := fn(e : ptr(Expr)) -> Option(IbSpan) {
  match deref(e) {
    Expr::StructLit(ss, sl, nf, fh) => { Option(IbSpan).Some(IbSpan(s = ss, n = sl)) }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::Field
      | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try
      | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef
      | Expr::Bitcast | Expr::Loop => { Option(IbSpan).None }
  }
}
ib_struct_lit_args := fn(e : ptr(Expr)) -> Option(ptr(mut Arg)) {
  match deref(e) {
    Expr::StructLit(ss, sl, nf, fh) => { fh }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::Field
      | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try
      | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef
      | Expr::Bitcast | Expr::Loop => { Option(ptr(mut Arg)).None }
  }
}

## The number of components of the tuple type at `ts` and the type each has, when all have the same one
## (Types §6.1): such a tuple lies in storage exactly as an array of that many elements, each component
## at its own index. A tuple of different component types answers `None`.
ib_tuple_uniform := fn(src : ptr(u8), ts : usize) -> Option(IbTupU) {
  e0 := lower_layout::typearg_at(src, ts, 0, 0)
  mut n : usize = 1
  loop {
    c := lower_layout::typearg_at(src, ts, 0, n)
    if c.n == 0 { break }
    if c.n != e0.n or not streq(src, c.s, c.n, e0.s, e0.n) { return Option(IbTupU).None }
    n = n + 1
  }
  if e0.n == 0 or n < 2 { return Option(IbTupU).None }
  Option(IbTupU).Some(IbTupU(n = n, s = e0.s, sn = e0.n))
}
IbTupU := struct { n : usize, s : usize, sn : usize }
## ── tuples of different component types (Epic #1992) ──
##
## Such a local is a FRAME OBJECT laid out as Types §6.1 says: the components in order, each at its natural
## alignment, a struct or enum component at the size the builder gives it. The layout stays inside the
## function: such a tuple has no address taken here and crosses a call only as the words of 64-bit scalars
## (`tuples.al`), so no legacy reader meets a layout of its own. It is
## bound as an aggregate whose declaration index is `IB_TUP_DI`, which no declaration has, so every site
## that asks for its struct or enum answers "none" and refuses.
IB_TUP_DI : usize = 4611686018427387904
ib_bind_tup := fn(bp : ptr(mut IbB), in out a : rt::Arena, s : usize, n : usize, fr : FrameId, ts : usize) {
  ib_bind_push(bp, a, s, n, usize(fr), 1, 0, 0, IB_TUP_DI, ts, 1)
}
## Does `[s, s+n)` spell a tuple type?
ib_tup_spelled := fn(src : ptr(u8), s : usize, n : usize) -> bool { n != 0 and str_at((src + s), 1) == "(" }
## A tuple's component count and byte size.
IbTupL := struct { n : usize, size : usize }
## Component `k` of a tuple: its byte offset, its written type and, for a scalar one (`sc`), the kernel type.
IbTupC := struct { off : usize, s : usize, n : usize, size : usize, sc : bool, ty : Kty, sg : Sgn }
ib_tup_ks := fn(c : IbTupC) -> IbKS { IbKS(ty = c.ty, sg = c.sg) }
## The type spelled `[s, s+n)` as a component placed at the first fitting offset from `from`; `None` for a
## type the builder does not lay out (a float, an array, a `str`).
ib_tup_place := fn(bp : ptr(mut IbB), in out a : rt::Arena, from : usize, s : usize, n : usize) -> Option(IbTupC) {
  if ib_tup_spelled(ib_b_src(bp), s, n) {
    lo : Option(IbTupL) = ib_tup_layout(bp, a, s)
    match lo {
      Some(l) => { return Option(IbTupC).Some(IbTupC(off = (from + 7) / 8 * 8, s = s, n = n, size = l.size, sc = false, ty = Kty.KNone, sg = Sgn.SgNone)) }
      None => { return Option(IbTupC).None }
    }
  }
  ko : Option(IbKS) = ib_field_ks(ib_b_decls(bp), ib_b_src(bp), s, n)
  match ko {
    Some(k) => {
      w := usize(kty_bytes(k.ty))
      return Option(IbTupC).Some(IbTupC(off = (from + w - 1) / w * w, s = s, n = n, size = w, sc = true, ty = k.ty, sg = k.sg))
    }
    None => {}
  }
  so : Option(IbSt) = ib_agg_named(bp, a, s, n)
  match so {
    Some(st) => {
      if st.align > 8 { return Option(IbTupC).None }
      return Option(IbTupC).Some(IbTupC(off = (from + 7) / 8 * 8, s = s, n = n, size = st.size, sc = false, ty = Kty.KNone, sg = Sgn.SgNone))
    }
    None => {}
  }
  Option(IbTupC).None
}
## Component `k` of the tuple type at `ts`.
ib_tup_comp := fn(bp : ptr(mut IbB), in out a : rt::Arena, ts : usize, k : usize) -> Option(IbTupC) {
  mut off : usize = 0
  mut i : usize = 0
  loop {
    c := lower_layout::typearg_at(ib_b_src(bp), ts, 0, i)
    if c.n == 0 { break }
    co : Option(IbTupC) = ib_tup_place(bp, a, off, c.s, c.n)
    match co {
      Some(cc) => { if i == k { return co }; off = cc.off + cc.size }
      None => { break }
    }
    i = i + 1
  }
  Option(IbTupC).None
}
## The layout of the tuple type at `ts`, when the builder lays out every component.
ib_tup_layout := fn(bp : ptr(mut IbB), in out a : rt::Arena, ts : usize) -> Option(IbTupL) {
  mut n : usize = 0
  loop {
    c := lower_layout::typearg_at(ib_b_src(bp), ts, 0, n)
    if c.n == 0 { break }
    n = n + 1
  }
  if n < 2 { return Option(IbTupL).None }
  lo : Option(IbTupC) = ib_tup_comp(bp, a, ts, n - 1)
  match lo {
    Some(l) => { Option(IbTupL).Some(IbTupL(n = n, size = (l.off + l.size + 7) / 8 * 8)) }
    None => { Option(IbTupL).None }
  }
}
## A tuple local, or a tuple component of one (`t.1` in `t.1.0`): its object, where its type is written and
## its byte offset there.
IbTupAt := struct { fr : FrameId, ts : usize, off : usize }
ib_tup_local := fn(bp : ptr(mut IbB), in out a : rt::Arena, b : ptr(Expr)) -> Option(IbTupAt) {
  match deref(b) {
    Expr::Var(s, n) => {
      if ib_names_global(bp, s, n) { return Option(IbTupAt).None }
      bd : IbBind = ib_lookup(bp, s, n)
      match bd {
        BdAgg(fr, sd, ts, tn) => { if sd == IB_TUP_DI { return Option(IbTupAt).Some(IbTupAt(fr = fr, ts = ts, off = 0)) } }
        BdVal | BdMem | BdMemRef | BdArr | BdArrI | BdArrRef | BdRef | BdView | BdStr | BdNone => {}
      }
    }
    Expr::Index(gb, gix) => {
      so : Option(IbTupSel) = ib_tup_sel(bp, a, gb, gix)
      match so {
        Some(sel) => {
          c : IbTupC = sel.c
          if not c.sc and ib_tup_spelled(ib_b_src(bp), c.s, c.n) { return Option(IbTupAt).Some(IbTupAt(fr = sel.fr, ts = c.s, off = c.off)) }
        }
        None => {}
      }
    }
    Expr::Num | Expr::BoolLit | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit | Expr::Field
      | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Try
      | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast
      | Expr::Loop => {}
  }
  Option(IbTupAt).None
}
## Component `ix` (always a literal) of the tuple local `b`, and that local's object.
IbTupSel := struct { fr : FrameId, c : IbTupC }
ib_tup_sel := fn(bp : ptr(mut IbB), in out a : rt::Arena, b : ptr(Expr), ix : ptr(Expr)) -> Option(IbTupSel) {
  to : Option(IbTupAt) = ib_tup_local(bp, a, b)
  match to {
    Some(t) => {
      mut k : usize = 0
      match deref(ix) {
        Expr::Num(v, s, n) => { if v < 0 { return Option(IbTupSel).None }; k = usize(v) }
        Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit | Expr::Field
          | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try
          | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast
          | Expr::Loop => { return Option(IbTupSel).None }
      }
      co : Option(IbTupC) = ib_tup_comp(bp, a, t.ts, k)
      match co { Some(c0) => { mut c : IbTupC = c0; c.off = c.off + t.off; return Option(IbTupSel).Some(IbTupSel(fr = t.fr, c = c)) }; None => {} }
    }
    None => {}
  }
  Option(IbTupSel).None
}
## The value `e` stored as component `c` of the tuple in object `fr`.
ib_tup_store := fn(bp : ptr(mut IbB), in out a : rt::Arena, fr : FrameId, c : IbTupC, e : ptr(Expr)) -> bool {
  if c.sc {
    vo : Option(VRegId) = ib_value_ctx(bp, a, e, ib_tup_ks(c))
    match vo { Some(v) => { ib_store_at(bp, a, o_frame(fr), IbFld(off = ByteOff(c.off), ty = c.ty, sg = c.sg, be = false), v); return true }; None => { return false } }
  }
  if ib_tup_spelled(ib_b_src(bp), c.s, c.n) {
    lo : Option(IbTupL) = ib_tup_layout(bp, a, c.s)
    match lo { Some(l) => { return ib_tup_lit_into(bp, a, fr, c.off, e, c.s, l.n) }; None => {} }
    ib_refuse_expr(bp, e, NyWhy.NwOutside)
    return false
  }
  so : Option(IbSt) = ib_agg_named(bp, a, c.s, c.n)
  match so { Some(st) => { return ib_agg_into(bp, a, e, st, fr, c.off) }; None => {} }
  ib_refuse_expr(bp, e, NyWhy.NwOutside)
  false
}
## The tuple literal `(e0, e1, …)` built into a fresh object, zeroed first so no padding byte is undefined.
ib_tup_lit := fn(bp : ptr(mut IbB), in out a : rt::Arena, v : ptr(Expr), ts : usize, l : IbTupL) -> Option(FrameId) {
  fr := new_frame(ib_b_f(bp), a, l.size, 8)
  ib_zero_obj(bp, a, fr, l.size)
  if ib_tup_lit_into(bp, a, fr, 0, v, ts, l.n) { return Option(FrameId).Some(fr) }
  Option(FrameId).None
}
## The literal `v` of the tuple type at `ts`, of `n` components, stored `base` bytes into object `fr`.
ib_tup_lit_into := fn(bp : ptr(mut IbB), in out a : rt::Arena, fr : FrameId, base : usize, v : ptr(Expr), ts : usize, n : usize) -> bool {
  match deref(v) {
    Expr::ArrayLit(nel, eh) => {
      if nel != n { ib_refuse_expr(bp, v, NyWhy.NwOutside); return false }
      mut g : Option(ptr(mut Arg)) = eh
      mut i : usize = 0
      loop {
        match g {
          Some(gq) => {
            ga := deref(arg_p(gq))
            co : Option(IbTupC) = ib_tup_comp(bp, a, ts, i)
            match co {
              Some(c0) => {
                mut c : IbTupC = c0
                c.off = c.off + base
                if not ib_tup_store(bp, a, fr, c, ga.e) { return false }
              }
              None => { ib_refuse_expr(bp, v, NyWhy.NwOutside); return false }
            }
            i = i + 1
            g = ga.next
          }
          None => { break }
        }
      }
      return true
    }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit
      | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::Index | Expr::Try
      | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast
      | Expr::Loop => {}
  }
  ib_refuse_expr(bp, v, NyWhy.NwOutside)
  false
}
## `t.N = v` of a scalar component of a tuple local; answers whether it is one. A struct or enum component
## is not written here (#2417).
ib_bs_tup_assign := fn(bp : ptr(mut IbB), in out a : rt::Arena, b : ptr(Expr), ix : ptr(Expr), v : ptr(Expr)) -> bool {
  so : Option(IbTupSel) = ib_tup_sel(bp, a, b, ix)
  match so {
    Some(sel) => {
      c : IbTupC = sel.c
      if c.sc { ok := ib_tup_store(bp, a, sel.fr, c, v); return true }
    }
    None => {}
  }
  false
}
## The place of a struct or enum component of type `st`, `off` bytes into the tuple in object `fr`.
ib_tup_agg_place := fn(fr : FrameId, off : usize, st : IbSt) -> IbPlace {
  IbPlace(bk = OpndK.OkFrame, bv = i64(usize(fr)), di = st.di, s = st.s, n = st.n, off = off)
}
## `t : (T, T, …) = (e0, e1, …)` — a local of a tuple type whose components have one type, bound as the
## array local it lies in storage as; `t.N` is that array's element `N`. A tuple of
## different component types is `ib_tup_layout`'s object.
ib_bs_tuple_decl := fn(bp : ptr(mut IbB), in out a : rt::Arena, h : ptr(mut Stmt), ns : usize, nl : usize, ts : usize, v : ptr(Expr)) {
  uo : Option(IbTupU) = ib_tuple_uniform(ib_b_src(bp), ts)
  match uo {
    Some(u) => {
      ro : Option(IbArr) = ib_arr_inf_of(bp, a, u.n, u.s, u.sn)
      match ro {
        Some(r) => {
          if lower_layout::ex_is_array_lit(v) {
            lo : Option(IbArrAt) = ib_arr_value(bp, a, v, r)
            match lo { Some(l) => { ib_bind_arr_inf(bp, a, ns, nl, FrameId(usize(l.bv)), u.n, u.s, u.sn) }; None => {} }
            return
          }
          ## A call's result, another tuple local, a `match`: copied, for a local shares nobody's memory.
          vo : Option(IbArrAt) = ib_arr_value(bp, a, v, r)
          match vo {
            Some(vp) => {
              nfr := new_frame(ib_b_f(bp), a, ib_arr_bytes(r), r.stride)
              vos := ib_arr_src(bp, a, vp)
              ib_copy_into(bp, a, nfr, vos, ib_arr_bytes(r))
              ib_bind_arr_inf(bp, a, ns, nl, nfr, u.n, u.s, u.sn)
            }
            None => {}
          }
          return
        }
        None => {
          go : Option(IbAgArr) = ib_agarr_of(bp, a, u.n, u.s, u.sn)
          match go {
            Some(gr) => {
              if lower_layout::ex_is_array_lit(v) {
                fo : Option(FrameId) = ib_agarr_value(bp, a, v, gr)
                match fo { Some(f) => { ib_bind_arr_inf(bp, a, ns, nl, f, u.n, u.s, u.sn) }; None => {} }
                return
              }
            }
            None => {}
          }
        }
      }
    }
    None => {}
  }
  lo : Option(IbTupL) = ib_tup_layout(bp, a, ts)
  match lo {
    Some(l) => {
      fro : Option(FrameId) = ib_tup_value(bp, a, v, ts, l)
      match fro { Some(fr) => { ib_bind_tup(bp, a, ns, nl, fr, ts) }; None => {} }
      return
    }
    None => {}
  }
  ib_refuse_assign(bp, h, Construct.SAssignAggNamed)
}
## Is `e` a `str` literal?
ib_is_str_lit := fn(e : ptr(Expr)) -> bool {
  match deref(e) {
    Expr::StrLit(ss, sl, lbl, ps, pn) => { true }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit
      | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::ArrayLit | Expr::Index | Expr::Try
      | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast
      | Expr::Loop => { false }
  }
}
## ── reads of module constants (epic #1992) ──

## The `str` literal a constant struct's field holds (`app.version` of a package manifest, TOOL-15).
ib_const_str_field := fn(bp : ptr(mut IbB), b : ptr(Expr), fs : usize, fl : usize) -> Option(ptr(Expr)) {
  vo : Option(ptr(Expr)) = ib_const_field(bp, b, fs, fl)
  match vo { Some(v) => { if ib_is_str_lit(v) { return vo } }; None => {} }
  Option(ptr(Expr)).None
}
## The number literal a constant struct's field holds, in the kernel integer type `k` of the read.
ib_const_num_field := fn(bp : ptr(mut IbB), b : ptr(Expr), fs : usize, fl : usize, k : IbKS) -> Option(i64) {
  vo : Option(ptr(Expr)) = ib_const_field(bp, b, fs, fl)
  match vo {
    Some(v) => {
      no : Option(i64) = ib_num_value(v)
      match no { Some(n) => { if kty_is_int(k.ty) and ib_fold_fits(n, k) { return no } }; None => {} }
    }
    None => {}
  }
  Option(i64).None
}
## The initializer of the immutable module value that `b` names. The value is that expression's (Comptime
## §1.1). `None` when `b` names something else; a local binding of the name shadows every global.
ib_const_init := fn(bp : ptr(mut IbB), b : ptr(Expr)) -> Option(ptr(Expr)) {
  vs := lower_layout::ex_var_ns(b)
  vn := lower_layout::ex_var_nl(b)
  if vn == 0 { return Option(ptr(Expr)).None }
  src := ib_b_src(bp)
  mut gd : Option(u64) = ib_decl_named_at(ib_b_decls(bp), src, vs, vn, false)
  match gd {
    Some(x0) => {}
    None => {
      bd : IbBind = ib_lookup(bp, vs, vn)
      match bd {
        BdNone => { gd = ib_global_decl(bp, vs, vn) }
        BdVal | BdAgg | BdMem | BdArr | BdArrI | BdRef | BdView | BdStr | BdArrRef | BdMemRef => { return Option(ptr(Expr)).None }
      }
    }
  }
  x := gd?
  d : Decl = deref(ib_decl_ptr(ib_b_decls(bp), usize(x)))
  if d.is_fn or ast::local_is_mut(src, d.name_start) or not expr_present(d.value) { return Option(ptr(Expr)).None }
  Option(ptr(Expr)).Some(d.value)
}
## The `str` literal an immutable module value is (`NAME := "x"`, read as `NAME` or `m::NAME`).
ib_const_str := fn(bp : ptr(mut IbB), b : ptr(Expr)) -> Option(ptr(Expr)) {
  vo : Option(ptr(Expr)) = ib_const_init(bp, b)
  match vo { Some(v) => { if ib_is_str_lit(v) { return vo } }; None => {} }
  Option(ptr(Expr)).None
}
## The expression that gives field `f` of a constant struct its value: `b.f` where `b` names an immutable
## module value whose initializer is a struct literal. The constant is its initializer's value (Comptime
## §1.1), so the read is that expression's. `None` for anything else.
ib_const_field := fn(bp : ptr(mut IbB), b : ptr(Expr), fs : usize, fl : usize) -> Option(ptr(Expr)) {
  iv : Option(ptr(Expr)) = ib_const_init(bp, b)
  v := iv?
  if not lower_ctx::expr_is_struct_lit(v) { return Option(ptr(Expr)).None }
  src := ib_b_src(bp)
  ## The literal gives its fields in declaration order (sema's canonical form).
  sdi := lower_layout::struct_decl_of(ib_b_decls(bp), src, lower_ctx::expr_struct_lit_ns(v), lower_ctx::expr_struct_lit_nl(v))
  if sdi < 0 { return Option(ptr(Expr)).None }
  sd : Decl = deref(ib_decl_ptr(ib_b_decls(bp), usize(sdi)))
  mut fd : Option(ptr(mut ast::FieldDecl)) = sd.fields_head
  mut g : Option(ptr(mut Arg)) = ib_struct_lit_args(v)
  loop {
    match fd {
      Some(fq) => {
        f := deref(ast::fld_p(fq))
        match g {
          Some(gq) => {
            ga := deref(arg_p(gq))
            if streq(src, f.ns, f.nl, fs, fl) {
              return Option(ptr(Expr)).Some(ga.e)
            }
            g = ga.next
          }
          None => { break }
        }
        fd = f.next
      }
      None => { break }
    }
  }
  Option(ptr(Expr)).None
}

## `s := e` / `s : S = e` for a struct local: the struct type is the annotation's, else the one the
## initializer names. A fresh literal's object becomes the local's; any other value is copied into a
## fresh object of its own (a local never shares another's memory).
ib_bs_agg_decl := fn(bp : ptr(mut IbB), in out a : rt::Arena, h : ptr(mut Stmt), ns : usize, nl : usize, v : ptr(Expr)) {
  src := ib_b_src(bp)
  lts := ast::local_type_span(src, ns, nl)
  ## Slice 3c: a fixed array local — annotated `[T; N]`, or `xs := ys` of an array local `ys`.
  if lts.n != 0 {
    ## `s : [T] = …` is a view (Types §7), whose `[` opens no fixed array: the view path below takes it.
    if lower_layout::view_elem_span(src, lts.s, lts.n).n == 0 and lower_layout::arr_field_elem_span(src, lts.s, lts.n).n != 0 { ib_bs_arr_decl(bp, a, h, ns, nl, lts.s, lts.n, v); return }
    if str_at((src + lts.s), 1) == "(" { ib_bs_tuple_decl(bp, a, h, ns, nl, lts.s, v); return }
  } else {
    match deref(v) {
      Expr::Var(vs, vn) => {
        ao : Option(IbSpan) = ib_arr_local(bp, vs, vn)
        match ao { Some(sp) => { ib_bs_arr_decl(bp, a, h, ns, nl, sp.s, sp.n, v); return }; None => {} }
      }
      ## #1819: `t := deref(p)` of a pointer to an array.
      Expr::Deref(pe) => {
        po : Option(IbSpan) = ib_deref_pointee_of(bp, a, v, pe)
        match po {
          Some(pte) => { if lower_layout::arr_field_elem_span(src, pte.s, pte.n).n != 0 { ib_bs_arr_decl(bp, a, h, ns, nl, pte.s, pte.n, v); return } }
          None => {}
        }
      }
      ## #1622: `t := [T(x0), …]` — an array local whose element type the literal spells, laid out at
      ## `T`'s own stride like an annotated one (Types §6.4).
      Expr::ArrayLit(nel, eh) => {
        elo : Option(IbSpan) = ib_arr_lit_elem(bp, v)
        match elo {
          Some(esp) => {
            ro : Option(IbArr) = ib_arr_inf_of(bp, a, nel, esp.s, esp.n)
            match ro {
              Some(r) => {
                ## A literal's value is a fresh frame object of its own (`ib_arr_value`).
                lso : Option(IbArrAt) = ib_arr_value(bp, a, v, r)
                match lso { Some(lsp) => { ib_bind_arr_inf(bp, a, ns, nl, FrameId(usize(lsp.bv)), nel, esp.s, esp.n) }; None => {} }
                return
              }
              None => {}
            }
          }
          None => {}
        }
        ## `xs := [1, 2, 3]`, `t := (1, 2)` — every element is the native signed integer (Types §9.1), which
        ## no text spells: the binding's element span is empty.
        if ib_arr_lit_i64(v) {
          ilo : Option(IbArr) = ib_arr_inf_of(bp, a, nel, 0, 0)
          match ilo {
            Some(ir0) => {
              iso : Option(IbArrAt) = ib_arr_value(bp, a, v, ir0)
              match iso { Some(isp) => { ib_bind_arr_inf(bp, a, ns, nl, FrameId(usize(isp.bv)), nel, 0, 0) }; None => {} }
              return
            }
            None => {}
          }
        }
        ## #1705: `t := [P(…), P(…)]` — every element names one struct (or enum) the builder lays out.
        gso : Option(IbSpan) = ib_agarr_lit_elem(bp, a, v)
        match gso {
          Some(gsp) => {
            gro : Option(IbAgArr) = ib_agarr_of(bp, a, nel, gsp.s, gsp.n)
            match gro {
              Some(gr) => {
                gfo : Option(FrameId) = ib_agarr_value(bp, a, v, gr)
                match gfo { Some(gf) => { ib_bind_arr_inf(bp, a, ns, nl, gf, nel, gsp.s, gsp.n) }; None => {} }
                return
              }
              None => {}
            }
          }
          None => {}
        }
        ## `[false, false]`, `["a", "b"]`, `(2, Color.G(38))`: the type its elements have, spelled for it.
        lto : Option(IbSpan) = ib_lit_type(bp, a, v)
        match lto { Some(lt) => { ib_bs_tuple_decl(bp, a, h, ns, nl, lt.s, v); return }; None => {} }
        ib_refuse_assign(bp, h, Construct.SAssignArrLit)
        return
      }
      Expr::Call(ccs, ccl, cna, cah) => {
        cty : IbSpan = ib_run_call_ty(bp, a, v)
        if cty.n != 0 {
          if ib_tup_spelled(src, cty.s, cty.n) { ib_bs_tuple_decl(bp, a, h, ns, nl, cty.s, v) } else { ib_bs_arr_decl(bp, a, h, ns, nl, cty.s, cty.n, v) }
          return
        }
      }
      Expr::Num | Expr::BoolLit | Expr::Bin | Expr::If | Expr::Match | Expr::StructLit | Expr::Field
        | Expr::EnumLit | Expr::AddrOf | Expr::StrLit | Expr::Index | Expr::Try
        | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast
        | Expr::Loop => {}
    }
  }
  ## #1576: a slice view local (`[T]` / `Slice(T)`, or a range slice / copy of one).
  if ib_bs_view_decl(bp, a, h, ns, nl, IbSpan(s = lts.s, n = lts.n), v) { return }
  if lts.n == 0 and ib_bs_agarr_copy_decl(bp, a, ns, nl, v) { return }
  ## #2183 is deliberately limited to a declaration initializer. Other aggregate positions keep
  ## their existing refusal (notably #752 for an inline multi-word `?` argument).
  mut sto : Option(IbSt) = Option(IbSt).None
  mut try_inner : Option(ptr(Expr)) = Option(ptr(Expr)).None
  mut payload_st : Option(IbSt) = Option(IbSt).None
  match deref(v) {
    Expr::Try(inner) => {
      pso : Option(IbSub) = ib_try_payload_sub(bp, a, inner)
      match pso {
        Some(ps) => {
          try_inner = Option(ptr(Expr)).Some(inner)
          payload_st = Option(IbSt).Some(ib_sub_st(ps))
        }
        None => {}
      }
    }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit | Expr::Field
      | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index
      | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast
      | Expr::Loop => {}
  }
  if lts.n != 0 { sto = ib_agg_named(bp, a, lts.s, lts.n) } else {
    match payload_st {
      Some(st) => { sto = Option(IbSt).Some(st) }
      None => {
        sto = ib_agg_type_of(bp, a, v)
        ## `o := Option.Some(x)`: the instance the payload's type names.
        mut open := false
        match sto { Some(st) => {}; None => { open = true } }
        if open { sto = ib_lit_inst(bp, a, v) }
      }
    }
  }
  match sto {
    Some(st) => {
      mut oo : Option(IbObj) = Option(IbObj).None
      match try_inner {
        Some(inner) => { oo = ib_agg_try(bp, a, v, inner, st) }
        None => { oo = ib_agg(bp, a, v, st) }
      }
      match oo {
        Some(o) => {
          if o.fresh { ib_bind_agg(bp, a, ns, nl, o.fr, st); return }
          fr := ib_new_obj(bp, a, st)
          ib_copy_obj(bp, a, fr, o.fr, st.size)
          ib_bind_agg(bp, a, ns, nl, fr, st)
        }
        None => {}
      }
    }
    None => {
      ## #1723: `v := deref(p)` names the `deref`'s own cause, not the declaration's.
      if lts.n == 0 and ib_is_deref(v) { ib_refuse_agg(bp, a, v, NyWhy.NwOutside); return }
      if lts.n != 0 { ib_refuse_assign(bp, h, Construct.SAssignAggNamed) } else { ib_refuse_assign(bp, h, ib_decl_init_why(bp, a, v)) }
    }
  }
}
## Is `e` a `deref(p)`?
ib_is_deref := fn(e : ptr(Expr)) -> bool {
  match deref(e) {
    Expr::Deref(pe) => { true }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit
      | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try
      | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef
      | Expr::Bitcast | Expr::Loop => { false }
  }
}
## #1633: `p = v` into an `out` / `in out` struct or enum parameter, whose address `rv` the caller passed
## (its own place, Functions §2.1, §2.3, §4.1): the value in its own object first (a literal reading `p`
## itself sees the old value, as `ib_bs_agg_assign`), then copied whole into the caller's place.
ib_bs_ref_assign := fn(bp : ptr(mut IbB), in out a : rt::Arena, h : ptr(mut Stmt), rv : VRegId, sd : usize, ts : usize, tn : usize, v : ptr(Expr)) {
  sto : Option(IbSt) = ib_agg_bound(bp, a, sd, ts, tn)
  match sto {
    Some(st) => {
      if ib_in_param_may_hold(bp, a, st.di, ts, tn) { ib_refuse_assign(bp, h, Construct.SAssignRefAlias); return }
      oo : Option(IbObj) = ib_agg(bp, a, v, st)
      match oo {
        Some(o) => {
          pl := IbPlace(bk = OpndK.OkVReg, bv = i64(usize(rv)), di = sd, s = ts, n = tn, off = 0)
          ib_copy_to_place(bp, a, pl, o.fr, st.size)
        }
        None => {}
      }
    }
    None => { ib_refuse_assign(bp, h, Construct.SAssignRefParam) }
  }
}
## #1760's review: every legacy caller passes an `in` aggregate argument as its own place rather than a
## copy (#1637), so with `inc := fn(in out p : P, x : P)` a legacy `inc(s, s)` lets the whole store through
## `p` show through `x`, a silent wrong value where Functions §4.1 makes `x` a copy. A callee cannot know
## whether its caller is legacy, so the whole store is not built while the function being built takes an
## `in` or by-value parameter (or array of them) that may share storage with the target, in either
## direction: its type may hold the target's type `pdi` (that type itself, or one with a field or a variant
## component that may hold it: `x` passed `s` or `t.pp`), or the target's type `[ps, ps+pn)` may hold the
## parameter's struct or enum type (`x` passed `q.inner`). The function then reaches a legacy emitter,
## which refuses it at its entry (`lower_layout::refuse_inout_agg_whole_assign`), located. The guard goes
## when every legacy caller copies an `in` aggregate (#1637).
ib_in_param_may_hold := fn(bp : ptr(mut IbB), in out a : rt::Arena, pdi : usize, ps : usize, pn : usize) -> bool {
  bv : IbB = deref(bp)
  d : Decl = deref(ib_decl_ptr(bv.decls, bv.di))
  mut pp := d.params_head
  loop {
    match pp {
      Some(pq) => {
        pm := deref(param_p(pq))
        ## `ts`/`tl` is the type of a plain parameter and the element type of an array-shaped one.
        if not ast::param_by_place(pm) and not ast::param_array_by_place(pm) {
          if ib_span_may_hold(bp, a, pm.ts, pm.tl, pdi, 8) { return true }
          ## The reverse: `x` a part of the target. Any other type of `x` answered above (a scalar,
          ## a pointer or a view holds nothing; an unresolved type may).
          xo : Option(IbSt) = ib_agg_named(bp, a, pm.ts, pm.tl)
          match xo {
            Some(xt) => { if ib_span_may_hold(bp, a, ps, pn, xt.di, 8) { return true } }
            None => {}
          }
        }
        pp = pm.next
      }
      None => { break }
    }
  }
  false
}
## May a value of the type spelled `[s, s+n)` hold a value of the aggregate type `pdi` by value? A scalar,
## a pointer and a view hold none (a pointer or a view refers to the place, so a write through `p` shows
## through it by the language's own meaning). A struct or an enum holds it when it is that type or a field
## or a variant component may hold it. Any type the walk cannot resolve, and a nesting deeper than `depth`,
## answer that it may: the guard refuses rather than guess.
ib_span_may_hold := fn(bp : ptr(mut IbB), in out a : rt::Arena, s : usize, n : usize, pdi : usize, depth : usize) -> bool {
  bv : IbB = deref(bp)
  ko : Option(IbKS) = ib_type_ks(bv.decls, bv.src, s, n)
  match ko { Some(k) => { return false }; None => {} }
  vo : Option(IbVEl) = ib_view_ty_el(bp, a, s, n)
  match vo { Some(ve) => { return false }; None => {} }
  if depth == 0 { return true }
  so : Option(IbSt) = ib_struct_named(bp, a, s, n)
  match so {
    Some(st) => {
      if st.di == pdi { return true }
      return ib_struct_may_hold(bp, a, st, pdi, depth - 1)
    }
    None => {}
  }
  mut fc := false
  eo : Option(IbSt) = ib_enum_named_in(bv.decls, bv.src, a, s, n, fc)
  match eo {
    Some(et) => {
      if et.di == pdi { return true }
      return ib_enum_may_hold(bp, a, et, pdi, depth - 1)
    }
    None => {}
  }
  true
}
ib_struct_may_hold := fn(bp : ptr(mut IbB), in out a : rt::Arena, st : IbSt, pdi : usize, depth : usize) -> bool {
  bv : IbB = deref(bp)
  d : Decl = deref(ib_decl_ptr(bv.decls, st.di))
  mut f := d.fields_head
  loop {
    match f {
      Some(fq) => {
        fd := deref(ast::fld_p(fq))
        fsp : IbSpan = ib_type_span_full(bv.src, fd.ts, fd.tl)
        if ib_span_may_hold(bp, a, fsp.s, fsp.n, pdi, depth) { return true }
        f = fd.next
      }
      None => { break }
    }
  }
  false
}
ib_enum_may_hold := fn(bp : ptr(mut IbB), in out a : rt::Arena, et : IbSt, pdi : usize, depth : usize) -> bool {
  bv : IbB = deref(bp)
  ## A niche-folded `Option(ptr(T))` holds one pointer word (Types §6.2).
  if lower_layout::is_niche_folded(bv.src, et.s, et.n) { return false }
  d : Decl = deref(ib_decl_ptr(bv.decls, et.di))
  mut f := d.fields_head
  loop {
    match f {
      Some(vq) => {
        vd := deref(ast::fld_p(vq))
        mut i : usize = 0
        while i < vd.arity {
          spo : Option(IbSpan) = ib_variant_comp_span_in(bv.decls, bv.src, a, et, vq, i)
          match spo {
            Some(sp) => { if ib_span_may_hold(bp, a, sp.s, sp.n, pdi, depth) { return true } }
            None => { return true }
          }
          i = i + 1
        }
        f = vd.next
      }
      None => { break }
    }
  }
  false
}
## Why an unannotated aggregate declaration's initializer `v` names no type the builder lays out
## (`ib_agg_type_of` answered `None`), by the initializer's shape: a call (its callee's own cause when it
## resolves to no function, `ib_callee`), a name, a place, a literal, a `?`, an `if` / `match`.
## It takes the walk's arena because `ib_callee` resolves a qualified callee through
## `lower::resolve_callee_idx`, which reads the declaration vector (#1744).
ib_decl_init_why := fn(bp : ptr(mut IbB), in out a : rt::Arena, v : ptr(Expr)) -> Construct {
  match deref(v) {
    Expr::Call(cs, cl, na, ah) => {
      ce : IbCallee = ib_callee_of(bp, a, cs, cl, na, ah)
      match ce { CeFn(x) => { Construct.SAssignInitCall }; CeGen(g) => { Construct.ECallGenericSig }; CeNo(c) => { c } }
    }
    Expr::Var(s, n) => { Construct.SAssignInitName }
    Expr::Field | Expr::Index | Expr::Deref => { Construct.SAssignInitPlace }
    Expr::StructLit | Expr::EnumLit => { Construct.SAssignInitLit }
    Expr::Try => { Construct.SAssignInitTry }
    Expr::If | Expr::Match => { Construct.SAssignInitBranch }
    Expr::Num | Expr::BoolLit | Expr::Bin | Expr::AddrOf | Expr::StrLit | Expr::ArrayLit | Expr::FloatLit
      | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => {
      Construct.SAssignAggInfer
    }
  }
}
## `s = e` into the struct local in object `fr`: the value is built in its own object first (a literal
## reading `s` itself sees the old value), then copied.
ib_bs_agg_assign := fn(bp : ptr(mut IbB), in out a : rt::Arena, h : ptr(mut Stmt), fr : FrameId, sd : usize, ts : usize, tn : usize, v : ptr(Expr)) {
  sto : Option(IbSt) = ib_agg_bound(bp, a, sd, ts, tn)
  match sto {
    Some(st) => {
      oo : Option(IbObj) = ib_agg(bp, a, v, st)
      match oo { Some(o) => { ib_copy_obj(bp, a, fr, o.fr, st.size) }; None => {} }
    }
    None => { ib_refuse_assign(bp, h, Construct.SAssignAggBound) }
  }
}
## ── enums and `match` (slice 4a, `docs/ir-slice-4.md`) ──
##
## An enum local is a FRAME OBJECT in the one layout every backend shares (`lower_layout::enum_layout`):
## an 8-byte tag at byte 0 holding the variant's discriminant (`lower_layout::variant_index`, explicit
## pins included), then the payload, one 8-byte word per component, from byte 8. 4a builds an enum
## whose every variant component is a kernel scalar and that is neither a union nor niche-folded
## (`Option(ptr(T))` is one word); a generic enum only through an instance span (`Option(u64)`, an
## annotation's). In 4a an enum never crosses a call or a pointer — an enum parameter, result,
## argument or `ptr(e)` stays `NotYet` (`ib_struct_bound`, which those paths ask, answers structs only)
## — so the layout is internal to one function; it is the shared one, so 4b's crossings need no other.
##
## `match` evaluates its scrutinee once and tests the arms top to bottom (Control Flow §5.3) as a chain
## of `if … else`: an integer literal arm compares for equality, a range arm `lo..hi` / `lo..=hi` tests
## both bounds at the scrutinee's signedness, a variant arm compares the tag; `_` takes the rest. When no
## arm is `_`, the chain ends in `trap match_no_arm` (D2: unreachable for a well-typed program). A
## payload binding is a `load` of its component from the matched object, in the arm's own scope.

## The enum type named `[s, s+n)`, when 4a builds it (see the band comment).
ib_enum_named := fn(bp : ptr(mut IbB), in out a : rt::Arena, s : usize, n : usize) -> Option(IbSt) {
  bv : IbB = deref(bp)
  mut fc := false
  sp : IbSpan = ib_sp(bp, a, s, n)?
  r : Option(IbSt) = ib_enum_named_in(bv.decls, bv.src, a, sp.s, sp.n, fc)
  ib_note_folded(bp, fc)
  r
}
## #1723: record on the function being built that it laid out an enum with a niche-folded component
## (`ir::fn_folded_comp`), when `fc` says the layout just asked did.
ib_note_folded := fn(bp : ptr(mut IbB), fc : bool) {
  if fc { fn_set_folded_comp(ib_b_f(bp)) }
}
## The same, from the declarations and source alone (a function's result type is asked before its
## builder exists). `fc` is set when the layout takes a niche-folded component (#1723).
ib_enum_named_in := fn(decls : ptr(rt::Vec), src : ptr(u8), in out a : rt::Arena, s0 : usize, n0 : usize, in out fc : bool) -> Option(IbSt) {
  full : IbSpan = ib_type_span_full(src, s0, n0)
  s := full.s
  n := full.n
  bn := lower_layout::base_type_name(src, s, n)
  edi := lower_layout::enum_decl_of(decls, src, bn.s, bn.n)
  if edi < 0 { return Option(IbSt).None }
  d : Decl = deref(ib_decl_ptr(decls, usize(edi)))
  if d.kind != lower_layout::DECL_KIND_ENUM { return Option(IbSt).None }
  if lower_layout::is_union_decl(decls, src, bn.s, bn.n) { return Option(IbSt).None }
  if lower_layout::is_bool_niche_pending(src, s, n) { return Option(IbSt).None }
  ## #1576 (IR-19): a NICHE-FOLDED `Option(ptr(T))` is exactly ONE pointer word (Types §6.2/§8,
  ## Memory §4.2) — no discriminant: `None` is the payload's null pattern (0), `Some(p)` is the
  ## pointer itself, so the tag test is `word == 0` and the payload IS that word. The builder models
  ## it as a one-word object whose tag load (`ib_tag_fld`, byte 0 as a word) is also its payload
  ## load; `ib_folded_shape` checks the shape that claim rests on before it is taken.
  if lower_layout::is_niche_folded(src, s, n) { return ib_folded_shape(decls, src, a, usize(edi), s, n) }
  ## A generic enum is laid out only by an instance: `Option` alone names no payload type.
  if d.is_generic and bn.n == n { return Option(IbSt).None }
  st0 := IbSt(di = usize(edi), s = s, n = n, size = 0, align = 8)
  mut mx : usize = 0
  mut nv : usize = 0
  mut f := d.fields_head
  loop {
    match f {
      Some(fq) => {
        fd := deref(ast::fld_p(fq))
        ## The variant's payload words: one per scalar component, or an aggregate component's own.
        mut vw : usize = 0
        mut i : usize = 0
        while i < fd.arity {
          ko : Option(IbKS) = ib_variant_comp_in(decls, src, a, st0, fq, i)
          match ko {
            Some(k) => { vw = vw + 1 }
            None => {
              ago : Option(IbCompAgg) = ib_variant_agg_in(decls, src, a, st0, fq, i)
              match ago {
                Some(ag) => {
                  ## #1723: a folded `Option(ptr(T))` taken as an aggregate component is still one the
                  ## twins' legacy emitters lay out differently (`ir::fn_folded_comp`).
                  ## #2288: so is a view one, and any aggregate component of a NON-generic enum: their
                  ## images are measured against x86_64's legacy emitter only.
                  if lower_layout::is_niche_folded(src, ag.s, ag.n) or ib_view_pay(decls, src, a, ag.s, ag.n) or not d.is_generic { fc = true }
                  vw = vw + ag.size / 8
                }
                None => {
                  ## #1723: or a folded `Option(ptr(T))` — one pointer word in its slot (Types §6.2).
                  fo : Option(IbSt) = ib_variant_comp_folded_in(decls, src, a, st0, fq, i, fc)
                  match fo { Some(fst) => { vw = vw + 1 }; None => { return Option(IbSt).None } }
                }
              }
            }
          }
          i = i + 1
        }
        if vw > mx { mx = vw }
        nv = nv + 1
        f = fd.next
      }
      None => { break }
    }
  }
  if nv == 0 { return Option(IbSt).None }
  ## The shared layout must be exactly the tag word plus the payload words of the widest variant.
  w := lower_layout::enum_layout_words(decls, src, s, n, a)
  if w != 1 + mx { return Option(IbSt).None }
  ## #1731's review, N2: a scalar component is placed at `ib_comp_fld`'s fixed offsets and the tag at
  ## `ib_tag_fld`'s, while an aggregate one is placed at the layout's `payload_offset`
  ## (`ib_variant_agg_in`). They agree only while the layout puts the tag at byte 0 and the payload at
  ## byte 8, so that is checked here, once, for every enum the builder takes: a layout that ever moves
  ## either one leaves the type refused (its census cause), never built at offsets the layout disowns.
  el := lower_layout::enum_layout(decls, src, s, n, a)
  if el.is_union or el.tag_offset != 0 or el.payload_offset != ib_comp_fld_off(0) { return Option(IbSt).None }
  Option(IbSt).Some(IbSt(di = usize(edi), s = s, n = n, size = w * 8, align = 8))
}
## Is `st` a niche-folded enum (`ib_folded_shape`): one word, no discriminant?
ib_st_is_folded := fn(bp : ptr(mut IbB), st : IbSt) -> bool {
  lower_layout::is_niche_folded(ib_b_src(bp), st.s, st.n)
}
## The folded shape's payload field: the whole word at byte 0, which IS the pointer (Types §6.2).
ib_folded_comp_fld := fn() -> IbFld { IbFld(off = ByteOff(0), ty = Kty.KPtr, sg = Sgn.SgNone, be = false) }
## The one-word layout of a niche-folded `Option(ptr(T))`, taken ONLY for the shape that claim rests
## on (Types §6.2/§8, Memory §4.2): exactly two variants, one with NO components — the absent case, whose
## word is the payload's null pattern — and the other with exactly one, IN EITHER ORDER, and
## `lower_layout`'s own byte size of the instance — the size every emitter sizes the slot by — exactly one
## pointer word. Any other shape answers `None` and stays refused where it was asked (`CSigParamUnresolved`,
## `CSigResultEnumInstance`): the builder never guesses a folded layout.
## Types §6.2 folds the single extra variant into the niche whatever its position, so the variants are
## told apart by their MEANING (their arity), never by their discriminant (#1711): the compiler's own
## `ast::Option` declares `Some` first. Every variant's discriminant must still resolve (#1687): a
## variant `variant_disc` cannot place is a shape the builder does not claim to know.
ib_folded_shape := fn(decls : ptr(rt::Vec), src : ptr(u8), in out a : rt::Arena, di : usize, s : usize, n : usize) -> Option(IbSt) {
  if lower_layout::layout_type_size_bytes(decls, src, s, n, a) != 8 { return Option(IbSt).None }
  d : Decl = deref(ib_decl_ptr(decls, di))
  mut nv : usize = 0
  mut nullary : usize = 0
  mut single : usize = 0
  mut f := d.fields_head
  loop {
    match f {
      Some(fq) => {
        fd := deref(ast::fld_p(fq))
        tgo : Option(i64) = lower_layout::variant_disc(decls, src, s, n, fd.ns, fd.nl, a)
        match tgo { Some(t) => {}; None => { return Option(IbSt).None } }
        if fd.arity == 0 { nullary = nullary + 1 }
        if fd.arity == 1 { single = single + 1 }
        nv = nv + 1
        f = fd.next
      }
      None => { break }
    }
  }
  if nv != 2 or nullary != 1 or single != 1 { return Option(IbSt).None }
  Option(IbSt).Some(IbSt(di = di, s = s, n = n, size = 8, align = 8))
}
## THE folded tag test (#1711): is the one word `w` of a niche-folded enum (`ib_folded_shape`) the
## variant `vq`? By the variant's meaning, never its number (Types §6.2): the nullary variant is the
## null pattern, `w == 0`; the payload variant is `w != 0`. Every test of a folded object's variant — a
## `match` arm, the `?` operator — goes through here and never compares `w` with `variant_disc`.
ib_folded_is := fn(bp : ptr(mut IbB), in out a : rt::Arena, w : VRegId, vq : ptr(mut FieldDecl)) -> VRegId {
  fd := deref(ast::fld_p(vq))
  if fd.arity == 0 { return ib_eq_const(bp, a, w, 0) }
  ib_ord_const(bp, a, Cc.CcNe, w, 0)
}
## Is `st` an enum type (`ib_enum_named`), not a struct?
ib_st_is_enum := fn(bp : ptr(mut IbB), st : IbSt) -> bool {
  d : Decl = deref(ib_decl_ptr(ib_b_decls(bp), st.di))
  d.kind == lower_layout::DECL_KIND_ENUM and not lower_layout::is_union_decl(ib_b_decls(bp), ib_b_src(bp), st.s, st.n)
}
## The kernel type of component `i` of variant `vq` of enum `st`: read from the variant's own `( … )`
## group (the parser keeps only a payload's head token), through the instance's type argument when the
## component is a type parameter of a generic enum.
ib_variant_comp := fn(bp : ptr(mut IbB), in out a : rt::Arena, st : IbSt, vq : ptr(mut FieldDecl), i : usize) -> Option(IbKS) {
  bv : IbB = deref(bp)
  ib_variant_comp_in(bv.decls, bv.src, a, st, vq, i)
}
ib_variant_comp_in := fn(decls : ptr(rt::Vec), src : ptr(u8), in out a : rt::Arena, st : IbSt, vq : ptr(mut FieldDecl), i : usize) -> Option(IbKS) {
  fd := deref(ast::fld_p(vq))
  if i >= fd.arity { return Option(IbKS).None }
  ## #1576 (IR-19): in the folded shape the payload IS the one word, and it is a pointer by the
  ## instance's own type argument (`is_niche_folded` reads it from there, Types §6.2) — the declared
  ## component is the type-PARAMETER `T`, which names no type on its own.
  if lower_layout::is_niche_folded(src, st.s, st.n) { return Option(IbKS).Some(IbKS(ty = Kty.KPtr, sg = Sgn.SgNone)) }
  spo : Option(IbSpan) = ib_variant_comp_span_in(decls, src, a, st, vq, i)
  match spo {
    ## Its width and signedness are sema's answer for the type name (`sema_vty_name`): a scalar, or a
    ## brand, required type or alias over one (Types §5.4, §8.1), which has that scalar's representation.
    Some(sp) => { return ib_vty_ks(sema::sema_vty_name(src, sp.s, sp.n, decls)) }
    None => {}
  }
  Option(IbKS).None
}
## #1723: component `i` of variant `vq` of enum `st` when it is itself a niche-folded `Option(ptr(T))`:
## the one pointer word its slot holds (Types §6.2), as the folded one-word object `ib_folded_shape`
## admits. A folded `st`'s own payload is the kernel `ptr` above, never this.
ib_variant_comp_folded := fn(bp : ptr(mut IbB), in out a : rt::Arena, st : IbSt, vq : ptr(mut FieldDecl), i : usize) -> Option(IbSt) {
  bv : IbB = deref(bp)
  mut fc := false
  r : Option(IbSt) = ib_variant_comp_folded_in(bv.decls, bv.src, a, st, vq, i, fc)
  ib_note_folded(bp, fc)
  r
}
## The same, from the declarations and source alone; `fc` is set when a folded component is laid out,
## and the function being built records it (`ib_note_folded`, `ir::fn_folded_comp`).
ib_variant_comp_folded_in := fn(decls : ptr(rt::Vec), src : ptr(u8), in out a : rt::Arena, st : IbSt, vq : ptr(mut FieldDecl), i : usize, in out fc : bool) -> Option(IbSt) {
  fd := deref(ast::fld_p(vq))
  if i >= fd.arity { return Option(IbSt).None }
  if lower_layout::is_niche_folded(src, st.s, st.n) { return Option(IbSt).None }
  so : Option(IbSpan) = ib_variant_comp_span_in(decls, src, a, st, vq, i)
  match so {
    Some(sp) => {
      if not lower_layout::is_niche_folded(src, sp.s, sp.n) { return Option(IbSt).None }
      fo : Option(IbSt) = ib_enum_named_in(decls, src, a, sp.s, sp.n, fc)
      match fo {
        Some(fst) => {
          if fst.size == 8 {
            fc = true
            return fo
          }
        }
        None => {}
      }
    }
    None => {}
  }
  Option(IbSt).None
}
## The type span of component `i` of variant `vq` of enum `st`, as written in the variant's `( … )`
## group, or the instance's type argument when it names a type parameter of a generic enum.
ib_variant_comp_span_in := fn(decls : ptr(rt::Vec), src : ptr(u8), in out a : rt::Arena, st : IbSt, vq : ptr(mut FieldDecl), i : usize) -> Option(IbSpan) {
  fd := deref(ast::fld_p(vq))
  if i >= fd.arity { return Option(IbSpan).None }
  end := ast::src_extent()
  mut op := fd.ns + fd.nl
  while op < end and str_at((src + op), 1) != "(" { op = op + 1 }
  if op >= end { return Option(IbSpan).None }
  comp := lower_layout::typearg_at(src, op, 0, i)
  if comp.n == 0 { return Option(IbSpan).None }
  mut ts := comp.s
  mut tl := comp.n
  d : Decl = deref(ib_decl_ptr(decls, st.di))
  if d.is_generic {
    pos := lower_layout::param_pos(decls, st.di, src, ts, tl, a)
    if pos >= 0 {
      bn := lower_layout::base_type_name(src, st.s, st.n)
      ta := lower_layout::typearg_at(src, bn.s, bn.n, usize(pos))
      if ta.n == 0 { return Option(IbSpan).None }
      ts = ta.s
      tl = ta.n
    }
  }
  Option(IbSpan).Some(IbSpan(s = ts, n = tl))
}
## ── aggregate payload components of an enum (#1033 step 2, #2288) ──
##
## `Option(S)`, `Result(u64, E)`, `Option(Result(u64, E))`: the variant's ONE component is a struct or
## an enum, held in place in the payload as a SUB-OBJECT. Where it sits and how many bytes it takes are
## the layout's answers, never the builder's (Types §6.2): the payload offset `lower_layout::enum_layout`
## gives, and the words `lower_layout::agg_words` sizes the component by — the count `enum_inst_words`
## sizes the instance's payload with. A NON-generic enum's payload is sized by `enum_max_arity_of_decl`,
## which may size a component differently (a qualified type name, an array); such an enum is refused by
## `ib_enum_named_in`, whose words must equal the layout's, and by the containment test below (#2288).
## A `str` component is its two-word `{ptr, len}` pair (Types §7), and so is any other view the builder
## lays out (#2358); it is no sub-object with fields, so `ib_variant_view` answers for it, never `ib_variant_sub`. A component of a several-component variant
## (the layout gives each one word), a view of any other element, and a type the layout does not resolve to a struct
## or an enum are not this shape.

## An aggregate component's place in the payload and its type span (flat, for the seed, #912).
IbCompAgg := struct { off : usize, s : usize, n : usize, size : usize }
ib_variant_agg_in := fn(decls : ptr(rt::Vec), src : ptr(u8), in out a : rt::Arena, st : IbSt, vq : ptr(mut FieldDecl), i : usize) -> Option(IbCompAgg) {
  fd := deref(ast::fld_p(vq))
  if fd.arity != 1 or i != 0 { return Option(IbCompAgg).None }
  d : Decl = deref(ib_decl_ptr(decls, st.di))
  if lower_layout::is_niche_folded(src, st.s, st.n) { return Option(IbCompAgg).None }
  spo : Option(IbSpan) = ib_variant_comp_span_in(decls, src, a, st, vq, 0)
  match spo {
    Some(sp) => {
      full : IbSpan = ib_type_span_full(src, sp.s, sp.n)
      if ib_view_pay(decls, src, a, full.s, full.n) {
        ## A signature shows a narrow view only as a type argument (`ir::enum_holds_narrow_view`), so an enum
        ## that spells one in its own declaration stays refused: it would cross to legacy code unseen.
        if view_is_narrow(src, full.s, full.n) and not enum_holds_narrow_view(decls, src, st.s, st.n, 0) { return Option(IbCompAgg).None }
        sel := lower_layout::enum_layout(decls, src, st.s, st.n, a)
        if sel.is_union or sel.payload_offset + 16 > sel.size { return Option(IbCompAgg).None }
        return Option(IbCompAgg).Some(IbCompAgg(off = sel.payload_offset, s = full.s, n = full.n, size = 16))
      }
      if lower_layout::is_view_type(src, full.s, full.n) or lower_layout::view_elem_span(src, full.s, full.n).n != 0 { return Option(IbCompAgg).None }
      bn := lower_layout::base_type_name(src, full.s, full.n)
      ## A struct component must be one the layout writes word by word (`layout_struct_is_word_stored`):
      ## the only child whose image every backend constructs alike. Or a struct of one integer narrower
      ## than a word (#2268, `ib_struct_one_narrow`): its slot is that one integer's word. Or an instance of
      ## a generic struct that is whole words (`ib_struct_inst_words`).
      if lower_layout::struct_decl_of(decls, src, bn.s, bn.n) >= 0 {
        if not lower_layout::layout_struct_is_word_stored(decls, src, full.s, full.n, a) and not ib_struct_one_narrow(decls, src, a, full.s, full.n)
          and not ib_struct_inst_words(decls, src, a, full.s, full.n) { return Option(IbCompAgg).None }
      } else if lower_layout::qualified_enum_decl_of(decls, src, bn.s, bn.n) < 0 { return Option(IbCompAgg).None }
      words := lower_layout::agg_words(decls, src, full.s, full.n, a)
      el := lower_layout::enum_layout(decls, src, st.s, st.n, a)
      if words == 0 or el.is_union or el.payload_offset + words * 8 > el.size { return Option(IbCompAgg).None }
      return Option(IbCompAgg).Some(IbCompAgg(off = el.payload_offset, s = full.s, n = full.n, size = words * 8))
    }
    None => {}
  }
  Option(IbCompAgg).None
}
## #2288, #2358: whether the payload type `[s, s+n)` is a view the builder lays out: the `{ptr, len}` pair
## of Types §7, held in the payload's two words.
ib_view_pay := fn(decls : ptr(rt::Vec), src : ptr(u8), in out a : rt::Arena, s : usize, n : usize) -> bool {
  eo : Option(IbVEl) = ib_view_type_elem(decls, src, a, s, n)
  match eo { Some(el) => { not ib_member_elems(decls, src, a, s, n, true) }; None => { false } }
}
## Is `[ts, ts+tn)` a view of pointers, or of another scalar no kernel type names, in a package that names an alias
## of a view? As a field or a payload such a view does not hold its pair: the legacy emitter stores the first two
## ELEMENTS of a local one there and hands on their address (`emit_view_member_store` in `src/lower.al`), so a
## struct or enum with one stays legacy on both sides (#2519). A payload (`pay`) that views `ptr(T)` holds its pair here.
pub ib_member_elems := fn(decls : ptr(rt::Vec), src : ptr(u8), in out a : rt::Arena, ts : usize, tn : usize, pay : bool) -> bool {
  u := lower_layout::targ_unalias(decls, src, ts, tn)
  eo : Option(IbVEl) = ib_view_type_elem(decls, src, a, u.s, u.n)
  match eo {
    Some(el) => {
      match el.ek {
        IbEK.EkScalar => { (ib_vel_by_ref(src, el) or not pay and lower_layout::ptr_target_pointee_n(src, el.es, el.en) != 0) and lower::package_names_view_alias(decls, src) }
        IbEK.EkAgg | IbEK.EkPair => { false }
      }
    }
    None => { false }
  }
}
## Component `i` of variant `vq` of enum `st` when it is such a view: the place of its pair.
ib_variant_view := fn(bp : ptr(mut IbB), in out a : rt::Arena, st : IbSt, vq : ptr(mut FieldDecl), i : usize) -> Option(IbCompAgg) {
  bv : IbB = deref(bp)
  ago : Option(IbCompAgg) = ib_variant_agg_in(bv.decls, bv.src, a, st, vq, i)
  match ago {
    Some(ag) => { if ib_view_pay(bv.decls, bv.src, a, ag.s, ag.n) { return ago } }
    None => {}
  }
  Option(IbCompAgg).None
}
## The `str` value `e` stored as the pair at byte `off` of object `fr` (a `str` field of a struct).
ib_str_comp_into := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), fr : FrameId, off : usize) -> bool {
  ib_view_pair_into(bp, a, e, Option(IbVEl).Some(ib_str_el()), fr, off)
}
## The view value `e` stored as the payload pair `vw` (`ib_variant_view`) of an enum at byte `boff` of object `fr`.
ib_view_comp_into := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), vw : IbCompAgg, fr : FrameId, boff : usize) -> bool {
  eo : Option(IbVEl) = ib_view_type_elem(ib_b_decls(bp), ib_b_src(bp), a, vw.s, vw.n)
  ib_view_pair_into(bp, a, e, eo, fr, boff + vw.off)
}
## A view the function did not make of an array of its own (`ib_cross_view`).
ib_cross_got := fn(bp : ptr(mut IbB), got : Option(IbVObj)) { match got { Some(w) => { ib_cross_view(bp, ib_vobj_el(w)) }; None => {} } }
## The view value `e`, of elements `eo`, stored as a `{ptr, len}` pair at byte `off` of object `fr`.
ib_view_pair_into := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), eo : Option(IbVEl), fr : FrameId, off : usize) -> bool {
  wo : Option(IbVObj) = ib_view_value(bp, a, e, eo)
  match wo {
    Some(w) => {
      ib_cross_view(bp, ib_vobj_el(w))
      dst := ib_frame_at(bp, a, fr, off)
      mut ci := inst0(Op.OpCopy)
      set_a(ci, dst)
      set_b(ci, o_frame(w.fr))
      ci.n = 16
      k := emit(ib_b_f(bp), a, ci)
      true
    }
    None => { false }
  }
}
## Whether `[s, s+n)` applies a generic struct whose instance is whole one-word scalars (`Handle(u8)`,
## `ib_struct_inst_size`): it crosses calls as those words, as a plain struct of them does.
ib_struct_inst_words := fn(decls : ptr(rt::Vec), src : ptr(u8), in out a : rt::Arena, s : usize, n : usize) -> bool {
  bn := lower_layout::base_type_name(src, s, n)
  if bn.n >= n { return false }
  di := lower_layout::struct_decl_of(decls, src, bn.s, bn.n)
  di >= 0 and ib_struct_inst_size(decls, src, a, usize(di), s, n) != 0
}
## #2268: is `[s, s+n)` a struct of exactly ONE field, a kernel integer narrower than a word, with no
## layout attribute (`std::io::File` is `struct { fd : i32 }`)? Its §6.1 image is that integer's bytes
## at offset 0 (Types §6.1), and as an enum's payload it takes one whole word (`agg_words`), which a
## legacy reader loads whole: so the builder writes the word canonical (`ib_sub_canon`).
ib_struct_one_narrow := fn(decls : ptr(rt::Vec), src : ptr(u8), in out a : rt::Arena, s : usize, n : usize) -> bool {
  sdi := lower_layout::struct_decl_of(decls, src, s, n)
  if sdi < 0 { return false }
  d : Decl = deref(ib_decl_ptr(decls, usize(sdi)))
  if d.is_generic or lower_layout::layout_kind_is_packed(lower_layout::layout_kind(decls, src, s, n, a)) { return false }
  match d.fields_head {
    Some(fq) => {
      fd := deref(ast::fld_p(fq))
      match fd.next { Some(nx) => { return false }; None => {} }
      if fd.wsize != 1 or ib_span_is_fixed_array(src, fd.ts, fd.tl) { return false }
      if lower_layout::field_offset_attr(src, fd.ns) >= 0 or lower_layout::field_endian_attr(src, fd.ns) >= 0 { return false }
      ko : Option(IbKS) = ib_field_ks(decls, src, fd.ts, fd.tl)
      match ko {
        Some(k) => {
          return kty_is_narrow(k.ty) and u64(lower_layout::layout_type_size_bytes(decls, src, s, n, a)) == kty_bytes(k.ty)
        }
        None => {}
      }
    }
    None => {}
  }
  false
}
## #2268: may the padded struct `sub` be an enum's payload of `size` bytes? Yes when a struct RESULT of
## that type crosses a call as exactly those words, each field in a word of its own
## (`ib_agg_ret_struct`), or when it is one narrow integer (`ib_struct_one_narrow`). A struct whose
## fields share a word is not: a canonical word at one field would overwrite the next.
ib_sub_slots := fn(bp : ptr(mut IbB), in out a : rt::Arena, sub : IbSt, size : usize) -> bool {
  bv : IbB = deref(bp)
  if ib_struct_one_narrow(bv.decls, bv.src, a, sub.s, sub.n) { return size == 8 }
  if lower_layout::layout_kind_is_byte(lower_layout::layout_kind(bv.decls, bv.src, sub.s, sub.n, a)) { return false }
  ## #2001: a `str` or a generic enum's instance is measured as a field of a RESULT, not of a payload.
  if ib_ret_only_field(bv.decls, bv.src, a, sub.s, sub.n) { return false }
  mut fc := false
  ro : IbAggRet = ib_agg_ret_struct(bv.decls, bv.src, sub.s, sub.n, a, fc)
  match ro {
    ArWords(w) => {
      ib_note_folded(bp, fc)
      8 * w == size
    }
    ArNo(c) => { false }
  }
}
## #2268: the struct payload `sb` just written into object `fr` at byte `off`, its narrow fields rewritten
## as the canonical words a legacy reader loads whole (`ib_ret_canon`; Types §6.2 leaves the bytes above
## a narrow value as padding). A payload with no narrow field, or an enum one, needs nothing.
ib_sub_canon := fn(bp : ptr(mut IbB), in out a : rt::Arena, fr : FrameId, sb : IbSub, off : usize) {
  sst := ib_sub_st(sb)
  if ib_st_is_enum(bp, sst) or ib_struct_word(bp, a, sst) { return }
  ib_ret_canon(bp, a, fr, sst, off)
}
## The aggregate component as a sub-object the builder lays out (`ib_agg_named`): it must fit the words
## the layout gives it, and a struct must be in the WORD tier — the layout every legacy reader shares
## (Q4) — because the enum crosses calls whole and its payload's fields are read and written in place.
## #2268: or a struct with narrow fields, each the one value of its word (`ib_sub_slots`), written
## canonical (`ib_sub_canon`).
ib_variant_sub := fn(bp : ptr(mut IbB), in out a : rt::Arena, st : IbSt, vq : ptr(mut FieldDecl), i : usize) -> Option(IbSub) {
  bv : IbB = deref(bp)
  ago : Option(IbCompAgg) = ib_variant_agg_in(bv.decls, bv.src, a, st, vq, i)
  match ago {
    Some(ag) => {
      if ib_view_pay(bv.decls, bv.src, a, ag.s, ag.n) { return Option(IbSub).None }
      so : Option(IbSt) = ib_agg_named(bp, a, ag.s, ag.n)
      match so {
        Some(sub) => {
          if sub.size > ag.size { return Option(IbSub).None }
          if not ib_st_is_enum(bp, sub) and not ib_struct_word(bp, a, sub) and not ib_sub_slots(bp, a, sub, ag.size) { return Option(IbSub).None }
          ib_note_folded(bp, lower_layout::is_niche_folded(bv.src, ag.s, ag.n))
          return Option(IbSub).Some(IbSub(off = ag.off, di = sub.di, s = sub.s, n = sub.n, size = sub.size))
        }
        None => {}
      }
    }
    None => {}
  }
  Option(IbSub).None
}
## Has struct `[s, s+n)`, at any depth, a field only the result convention takes (`ib_ret_field_words`):
## a `str`, or a generic enum's instance that is not niche-folded?
ib_ret_only_field := fn(decls : ptr(rt::Vec), src : ptr(u8), in out a : rt::Arena, s : usize, n : usize) -> bool {
  di := lower_layout::struct_decl_of(decls, src, s, n)
  if di < 0 { return false }
  d : Decl = deref(ib_decl_ptr(decls, usize(di)))
  mut f := d.fields_head
  loop {
    match f {
      Some(fq) => {
        fd := deref(ast::fld_p(fq))
        full : IbSpan = ib_type_span_full(src, fd.ts, fd.tl)
        if ib_spells_str(src, full.s, full.n) { return true }
        bn := lower_layout::base_type_name(src, full.s, full.n)
        ei := lower_layout::enum_decl_of(decls, src, bn.s, bn.n)
        if ei >= 0 and not lower_layout::is_niche_folded(src, full.s, full.n) {
          ed : Decl = deref(ib_decl_ptr(decls, usize(ei)))
          if ed.is_generic { return true }
        }
        if ib_ret_only_field(decls, src, a, full.s, full.n) { return true }
        f = fd.next
      }
      None => { break }
    }
  }
  false
}
## Do two aggregate components name ONE type — one declaration, spelled alike (an instance's type
## arguments included), at one size? Two spellings of one type (`io::IoError`, `IoError`) answer false,
## which keeps the site refused, never passed through as the wrong type's bytes.
ib_sub_same_type := fn(bp : ptr(mut IbB), x : IbSub, y : IbSub) -> bool {
  x.di == y.di and x.size == y.size and x.n == y.n and streq(ib_b_src(bp), x.s, x.n, y.s, y.n)
}
## The variant of enum `st` named `[vs, vs+vl)`.
ib_variant_of := fn(bp : ptr(mut IbB), st : IbSt, vs : usize, vl : usize) -> Option(ptr(mut FieldDecl)) {
  bv : IbB = deref(bp)
  d : Decl = deref(ib_decl_ptr(bv.decls, st.di))
  mut f := d.fields_head
  loop {
    match f {
      Some(fq) => {
        fd := deref(ast::fld_p(fq))
        if fd.nl == vl and streq(bv.src, fd.ns, fd.nl, vs, vl) { return Option(ptr(mut FieldDecl)).Some(fq) }
        f = fd.next
      }
      None => { break }
    }
  }
  Option(ptr(mut FieldDecl)).None
}
## The place of the tag, and of payload component `i` at kernel type `k`.
ib_tag_fld := fn() -> IbFld { IbFld(off = ByteOff(0), ty = Kty.KI64, sg = Sgn.SgS, be = false) }
ib_comp_fld := fn(i : usize, k : IbKS) -> IbFld { IbFld(off = ByteOff(ib_comp_fld_off(i)), ty = k.ty, sg = k.sg, be = false) }
## The byte offset of scalar payload component `i`: the payload starts at byte 8, one word per component
## (`ib_enum_named_in` checks the layout agrees).
ib_comp_fld_off := fn(i : usize) -> usize { 8 + 8 * i }
## Write scalar payload component `v` at its place `fd` (`ib_comp_fld`) as the WHOLE word its slot is in
## the tag-word-plus-one-word-per-component layout `ib_enum_named_in` accepts. The bytes above a narrow
## integer are padding (Types §6.2), but the legacy emitters read the slot whole as a canonical word, so
## the builder writes the canonical value, sign-extended if signed, never only its low bytes: a
## `store i32` left `-12345` reading as `4294954951` in a legacy caller (#1726).
ib_store_comp := fn(bp : ptr(mut IbB), in out a : rt::Arena, fr : FrameId, fd : IbFld, v : VRegId) {
  if kty_is_narrow(fd.ty) {
    w := ib_ext_to(bp, a, v, IbKS(ty = Kty.KI64, sg = fd.sg))
    ib_store_field(bp, a, fr, IbFld(off = fd.off, ty = Kty.KI64, sg = fd.sg, be = false), w)
    return
  }
  ib_store_field(bp, a, fr, fd, v)
}
## The enum type of a binding of declaration `sd` and type span `[ts, ts+tn)`.
ib_enum_bound := fn(bp : ptr(mut IbB), in out a : rt::Arena, sd : usize, ts : usize, tn : usize) -> Option(IbSt) {
  eo : Option(IbSt) = ib_enum_named(bp, a, ts, tn)
  match eo { Some(st) => { if st.di == sd { return eo } }; None => {} }
  Option(IbSt).None
}
## The aggregate type of a local bound with declaration `sd` and type span `[ts, ts+tn)`: a struct
## (slice 3a) or an enum (4a).
ib_agg_bound := fn(bp : ptr(mut IbB), in out a : rt::Arena, sd : usize, ts : usize, tn : usize) -> Option(IbSt) {
  so : Option(IbSt) = ib_struct_bound(bp, a, sd, ts, tn)
  match so { Some(st) => { return so }; None => {} }
  ib_enum_bound(bp, a, sd, ts, tn)
}
## #1994: the type spelling `[s, s+n)` of the body being built, as the instance reads it: with every type
## parameter it names replaced by its written argument (`ib_syn_spelling`), each spelling written once per
## instance. A plain function's spelling, and one that names no type parameter, is itself. `None`: an
## argument the replacement does not take, so the type is not laid out and the instance is refused.
ib_sp := fn(bp : ptr(mut IbB), in out a : rt::Arena, s : usize, n : usize) -> Option(IbSpan) {
  bv : IbB = deref(bp)
  mut g := IbGenSub(ns = 0, nl = 0, ns2 = 0, nl2 = 0, ns3 = 0, nl3 = 0, t = IrTArgs(ts = 0, tl = 0, ts2 = 0, tl2 = 0, ts3 = 0, tl3 = 0))
  match bv.gen { Some(gp) => { g = deref(gp) }; None => { return Option(IbSpan).Some(IbSpan(s = s, n = n)) } }
  full : IbSpan = ib_type_span_full(bv.src, s, n)
  if not ib_names_tparam(bv.src, g, full.s, full.n) { return Option(IbSpan).Some(IbSpan(s = s, n = n)) }
  mut k : usize = 0
  while k + 3 < wb_len(bv.syn) {
    if wb_get(bv.syn, k) == full.s and wb_get(bv.syn, k + 1) == full.n {
      return Option(IbSpan).Some(IbSpan(s = wb_get(bv.syn, k + 2), n = wb_get(bv.syn, k + 3)))
    }
    k = k + 4
  }
  ## A type declared under a type parameter's name: the spelling may be another declaration's (a field's
  ## type), where it means that type, so neither reading is assumed.
  if ib_type_name_count(bv.decls, bv.src, g.ns, g.nl) != 0 or g.nl2 != 0 and ib_type_name_count(bv.decls, bv.src, g.ns2, g.nl2) != 0
    or g.nl3 != 0 and ib_type_name_count(bv.decls, bv.src, g.ns3, g.nl3) != 0 { return Option(IbSpan).None }
  w : IbSpan = ib_syn_spelling(bv.decls, bv.src, g, full.s, full.n, a)?
  k0 := wb_push(bv.syn, a, full.s)
  k1 := wb_push(bv.syn, a, full.n)
  k2 := wb_push(bv.syn, a, w.s)
  k3 := wb_push(bv.syn, a, w.n)
  Option(IbSpan).Some(w)
}
## The aggregate type a declared type name `[s, s+n)` denotes: a struct, else an enum.
ib_agg_named := fn(bp : ptr(mut IbB), in out a : rt::Arena, s : usize, n : usize) -> Option(IbSt) {
  if f32_in_type(ib_b_src(bp), s, n) { fn_set_f32_cell(ib_b_f(bp)) }
  so : Option(IbSt) = ib_struct_named(bp, a, s, n)
  match so { Some(st) => { return so }; None => {} }
  ib_enum_named(bp, a, s, n)
}
## `E.V(e0, …)` into a fresh object of enum type `st`: zeroed, the tag stored, then each component in
## order at its kernel type.
ib_enum_lit := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), st : IbSt, vs : usize, vl : usize, np : usize, ph : Option(ptr(mut Arg))) -> Option(IbObj) {
  vo : Option(ptr(mut FieldDecl)) = ib_variant_of(bp, st, vs, vl)
  match vo {
    Some(vq) => { return ib_enum_lit_of(bp, a, e, st, vq, vs, vl, np, ph) }
    None => {}
  }
  ib_refuse_expr(bp, e, NyWhy.NwOutside)
  Option(IbObj).None
}
ib_enum_lit_of := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), st : IbSt, vq : ptr(mut FieldDecl), vs : usize, vl : usize, np : usize, ph : Option(ptr(mut Arg))) -> Option(IbObj) {
  fr := ib_new_obj(bp, a, st)
  ib_zero_obj(bp, a, fr, st.size)
  if not ib_enum_lit_into(bp, a, e, st, vq, vs, vl, np, ph, fr, 0) { return Option(IbObj).None }
  Option(IbObj).Some(IbObj(fr = fr, fresh = true))
}
## The tag and the components of enum literal `e` stored into object `fr` at byte offset `boff` (an
## already zeroed object: a narrower variant leaves the rest of the payload zero). In the NICHE-FOLDED
## shape (#1576 IR-19) there is no tag word to write: the absent variant IS the null pattern, so `None`
## stores 0 into the one word and `Some(p)` stores the pointer `p` into that SAME word (Types §6.2).
ib_enum_lit_into := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), st : IbSt, vq : ptr(mut FieldDecl), vs : usize, vl : usize, np : usize, ph : Option(ptr(mut Arg)), fr : FrameId, boff : usize) -> bool {
  bv : IbB = deref(bp)
  vfd := deref(ast::fld_p(vq))
  if np != vfd.arity { ib_refuse_expr(bp, e, NyWhy.NwOutside); return false }
  tgo : Option(i64) = lower_layout::variant_disc(bv.decls, bv.src, st.s, st.n, vs, vl, a)
  mut tag : i64 = 0
  match tgo { Some(t) => { tag = t }; None => { ib_refuse_expr(bp, e, NyWhy.NwOutside); return false } }
  mut folded := false
  if lower_layout::is_niche_folded(bv.src, st.s, st.n) { folded = true }
  if not folded {
    tv := ib_konst(bp, a, ib_ks_i64(Sgn.SgS), tag)
    ib_store_field(bp, a, fr, ib_fld_plus(ib_tag_fld(), boff), tv)
  }
  ## The folded absent variant has no component to write, and its word is the null pattern: it is
  ## WRITTEN, never assumed — the place may hold the pointer a previous `Some` left there. The store
  ## is the one-word word-0 store the ordinary path already makes for a discriminant of 0.
  if folded and np == 0 {
    zn := ib_konst(bp, a, ib_ks_i64(Sgn.SgS), 0)
    ib_store_field(bp, a, fr, ib_fld_plus(ib_tag_fld(), boff), zn)
  }
  mut g : Option(ptr(mut Arg)) = ph
  mut i : usize = 0
  loop {
    match g {
      Some(gq) => {
        ga := deref(arg_p(gq))
        ko : Option(IbKS) = ib_variant_comp(bp, a, st, vq, i)
        match ko {
          Some(k) => {
            vo : Option(VRegId) = ib_value_ctx(bp, a, ga.e, k)
            mut fld : IbFld = ib_comp_fld(i, k)
            if folded { fld = ib_folded_comp_fld() }
            match vo { Some(v) => { ib_store_comp(bp, a, fr, ib_fld_plus(fld, boff), v) }; None => { return false } }
          }
          None => {
            ## An aggregate component (`ib_variant_sub`) is built in place, at its payload offset.
            sbo : Option(IbSub) = ib_variant_sub(bp, a, st, vq, i)
            match sbo {
              Some(sb) => {
                if not ib_agg_into(bp, a, ga.e, ib_sub_st(sb), fr, boff + sb.off) { return false }
                ib_sub_canon(bp, a, fr, sb, boff + sb.off)
              }
              None => {
                ## #1723: a folded `Option(ptr(T))` component is built in its one-word slot like any `Option`
                ## value (`ib_agg_into`): its literal in place, any other value copied in.
                ## #2288: or a view, its `{ptr, len}` pair.
                fo : Option(IbSt) = ib_variant_comp_folded(bp, a, st, vq, i)
                match fo {
                  Some(fst) => {
                    cf : IbFld = ib_comp_fld(i, IbKS(ty = Kty.KPtr, sg = Sgn.SgNone))
                    if not ib_agg_into(bp, a, ga.e, fst, fr, boff + usize(cf.off)) { return false }
                  }
                  None => {
                    po : Option(IbCompAgg) = ib_variant_view(bp, a, st, vq, i)
                    match po {
                      Some(x) => { if not ib_view_comp_into(bp, a, ga.e, x, fr, boff) { return false } }
                      None => { ib_refuse_expr(bp, e, NyWhy.NwOutside); return false }
                    }
                  }
                }
              }
            }
          }
        }
        i = i + 1
        g = ga.next
      }
      None => { break }
    }
  }
  true
}
## Enum literal `e` of enum type `st` built into object `fr` at byte offset `off` (slice 3n).
ib_agg_enum_lit_into := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), st : IbSt, fr : FrameId, off : usize) -> bool {
  match deref(e) {
    Expr::EnumLit(es, el, vs, vl, np, ph) => {
      bv : IbB = deref(bp)
      bn := lower_layout::base_type_name(bv.src, es, el)
      edi := lower_layout::enum_decl_of(bv.decls, bv.src, bn.s, bn.n)
      if edi >= 0 and usize(edi) == st.di {
        vo : Option(ptr(mut FieldDecl)) = ib_variant_of(bp, st, vs, vl)
        match vo { Some(vq) => { return ib_enum_lit_into(bp, a, e, st, vq, vs, vl, np, ph, fr, off) }; None => {} }
      }
    }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit
      | Expr::Field | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try
      | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef
      | Expr::Bitcast | Expr::Loop => {}
  }
  ib_refuse_expr(bp, e, NyWhy.NwOutside)
  false
}
## A `match` arm the builder lowers: an integer or variant literal (kind 0), `_` (1), a range (5, 6). A
## value `match` takes each arm's value from its expression (a block arm is outside 4a).
## What an arm of a `match` yields: nothing (its statements), the function's result (its own tail), a
## scalar assigned to the match's result vreg, a `str` whose pair is stored where that vreg points, a value
## returned as the function's result, or an array stored at a given place.
IbMd := enum { MdStmt, MdTail, MdValue, MdView, MdRet, MdArr }
## Is each arm a value (one expression, no statements)?
ib_md_value := fn(md : IbMd) -> bool { match md { MdStmt | MdTail => { false }; MdValue | MdView | MdRet | MdArr => { true } } }
ib_arms_ok := fn(bp : ptr(mut IbB), scr : ptr(Expr), arms : Option(ptr(mut Arm)), md : IbMd) -> bool {
  mut g : Option(ptr(mut Arm)) = arms
  mut n : usize = 0
  loop {
    match g {
      Some(gq) => {
        arm := deref(ast::arm_p(gq))
        if arm.wild != 0 and arm.wild != 1 and arm.wild != 5 and arm.wild != 6 { ib_refuse_expr(bp, scr, NyWhy.NwOutside); return false }
        if ib_md_value(md) and stmt_any(arm.body_stmts) { ib_refuse_expr(bp, scr, NyWhy.NwOutside); return false }
        n = n + 1
        g = arm.next
      }
      None => { break }
    }
  }
  if n == 0 { ib_refuse_expr(bp, scr, NyWhy.NwOutside); return false }
  true
}
## Does the literal `x` denote a value of kernel type `k` (a `bool` is 0 or 1; a 64-bit type takes any
## pattern, the parser's for a `u64` literal above `i64`'s range included)?
ib_lit_fits := fn(k : IbKS, x : i64) -> bool {
  if kty_is_bool(k.ty) { return x == 0 or x == 1 }
  nb := kty_bytes(k.ty)
  if nb >= 8 { return true }
  mut span : i64 = 4294967296
  if nb == 1 { span = 256 }
  if nb == 2 { span = 65536 }
  if sgn_eq(k.sg, Sgn.SgS) { return x >= 0 - span / 2 and x < span / 2 }
  x >= 0 and x < span
}
## `v == x` for the constant `x` at `v`'s own type.
ib_eq_const := fn(bp : ptr(mut IbB), in out a : rt::Arena, v : VRegId, x : i64) -> VRegId {
  k : IbKS = ib_vreg_ks(ib_b_f(bp), v)
  c := ib_konst(bp, a, k, x)
  d := ib_fresh(bp, a, ib_bool_ks())
  ov := o_vreg(v)
  oc := o_vreg(c)
  i := e_cmp(ib_b_f(bp), a, Cc.CcEq, Sgn.SgNone, k.ty, d, ov, oc)
  d
}
## `v <cc> x` (an ordering at `v`'s signedness) for the constant `x` at `v`'s type.
ib_ord_const := fn(bp : ptr(mut IbB), in out a : rt::Arena, cc : Cc, v : VRegId, x : i64) -> VRegId {
  k : IbKS = ib_vreg_ks(ib_b_f(bp), v)
  c := ib_konst(bp, a, k, x)
  d := ib_fresh(bp, a, ib_bool_ks())
  ov := o_vreg(v)
  oc := o_vreg(c)
  i := e_cmp(ib_b_f(bp), a, cc, k.sg, k.ty, d, ov, oc)
  d
}
## The condition arm `arm` tests: on the scrutinee value `sv`, or on the tag `sv` of an enum `eo`.
ib_arm_cond := fn(bp : ptr(mut IbB), in out a : rt::Arena, scr : ptr(Expr), arm : Arm, sv : VRegId, eo : Option(IbSt)) -> Option(VRegId) {
  sk : IbKS = ib_vreg_ks(ib_b_f(bp), sv)
  match eo {
    Some(st) => {
      if arm.wild != 0 or arm.vl == 0 { return ib_no(bp, scr, NyWhy.NwOutside) }
      bv : IbB = deref(bp)
      ## Folded (#1576 IR-19): `sv` is the one word and there is no tag to match against (Types
      ## §6.2); the arm's variant is tested by its meaning (`ib_folded_is`, #1711).
      if lower_layout::is_niche_folded(bv.src, st.s, st.n) {
        vo : Option(ptr(mut FieldDecl)) = ib_variant_of(bp, st, arm.vs, arm.vl)
        match vo {
          Some(vq) => { return Option(VRegId).Some(ib_folded_is(bp, a, sv, vq)) }
          None => {}
        }
        return ib_no(bp, scr, NyWhy.NwOutside)
      }
      tgo : Option(i64) = lower_layout::variant_disc(bv.decls, bv.src, st.s, st.n, arm.vs, arm.vl, a)
      match tgo { Some(tag) => { return Option(VRegId).Some(ib_eq_const(bp, a, sv, tag)) }; None => {} }
      return ib_no(bp, scr, NyWhy.NwOutside)
    }
    None => {}
  }
  if arm.vl != 0 { return ib_no(bp, scr, NyWhy.NwOutside) }
  if arm.wild == 0 {
    if not ib_lit_fits(sk, arm.lit) { return ib_no(bp, scr, NyWhy.NwOutside) }
    return Option(VRegId).Some(ib_eq_const(bp, a, sv, arm.lit))
  }
  ## A range arm (Control Flow §5.4): `lo <= x < hi` or `lo <= x <= hi`, at the scrutinee's signedness.
  if not kty_is_int(sk.ty) or not ib_lit_fits(sk, arm.lit) or not ib_lit_fits(sk, arm.hi) { return ib_no(bp, scr, NyWhy.NwOutside) }
  c1 := ib_ord_const(bp, a, Cc.CcGe, sv, arm.lit)
  mut cc2 : Cc = Cc.CcLt
  if arm.wild == 6 { cc2 = Cc.CcLe }
  c2 := ib_ord_const(bp, a, cc2, sv, arm.hi)
  both := ib_fresh(bp, a, ib_bool_ks())
  ib_open_if(bp, a, c1)
  ib_mov(bp, a, both, c2)
  ib_plain(bp, a, Op.OpElse)
  fz := ib_konst(bp, a, ib_bool_ks(), 0)
  ib_mov(bp, a, both, fz)
  ib_plain(bp, a, Op.OpEnd)
  Option(VRegId).Some(both)
}
## Bind arm `arm`'s payload names to the components of the matched variant in object `fr`: each a load
## at its component's kernel type. A binding list must name every component (or none).
ib_arm_binds := fn(bp : ptr(mut IbB), in out a : rt::Arena, arm : Arm, st : IbSt, fr : FrameId) -> bool {
  vo : Option(ptr(mut FieldDecl)) = ib_variant_of(bp, st, arm.vs, arm.vl)
  match vo {
    Some(vq) => {
      vfd := deref(ast::fld_p(vq))
      mut b : Option(ptr(mut Bind)) = arm.binds_head
      mut i : usize = 0
      loop {
        match b {
          Some(bq) => {
            if i >= vfd.arity { return false }
            ko : Option(IbKS) = ib_variant_comp(bp, a, st, vq, i)
            match ko {
              Some(k) => {
                ofr := o_frame(fr)
                mut fld : IbFld = ib_comp_fld(i, k)
                ## Folded: the bound payload IS the word at byte 0 (#1576 IR-19, Types §6.2).
                if ib_st_is_folded(bp, st) { fld = ib_folded_comp_fld() }
                v := ib_load_at(bp, a, ofr, fld)
                ib_bind_recorded(bp, a, ast::bnd_ns(bq), ast::bnd_nl(bq), v)
              }
              None => {
                ## An aggregate component (`ib_variant_sub`) is taken at the match as a scalar one is
                ## loaded there: its bytes are copied out of the payload into an object of its own, so a
                ## later write to the scrutinee's place cannot reach the binding.
                sbo : Option(IbSub) = ib_variant_sub(bp, a, st, vq, i)
                match sbo {
                  Some(sb) => {
                    sst := ib_sub_st(sb)
                    cfr := ib_new_obj(bp, a, sst)
                    pay := ib_frame_at(bp, a, fr, sb.off)
                    ib_copy_into(bp, a, cfr, pay, sb.size)
                    ib_bind_agg(bp, a, ast::bnd_ns(bq), ast::bnd_nl(bq), cfr, sst)
                  }
                  None => {
                    ## #1723: a folded `Option(ptr(T))` component is bound as an `Option` value of its own —
                    ## its one word copied out of the slot into a one-word object (Types §6.2).
                    fo : Option(IbSt) = ib_variant_comp_folded(bp, a, st, vq, i)
                    match fo {
                      Some(fst) => {
                        ofr2 := o_frame(fr)
                        w := ib_load_at(bp, a, ofr2, ib_comp_fld(i, IbKS(ty = Kty.KPtr, sg = Sgn.SgNone)))
                        cfr2 := ib_new_obj(bp, a, fst)
                        ib_store_field(bp, a, cfr2, ib_folded_comp_fld(), w)
                        ib_bind_agg(bp, a, ast::bnd_ns(bq), ast::bnd_nl(bq), cfr2, fst)
                      }
                      None => {
                        ## #2288, #2358: a view component is bound as a view local over its own copy of the pair.
                        po : Option(IbCompAgg) = ib_variant_view(bp, a, st, vq, i)
                        match po {
                          Some(x) => {
                            vfr := ib_new_obj(bp, a, ib_view_st())
                            vpay := ib_frame_at(bp, a, fr, x.off)
                            ib_copy_into(bp, a, vfr, vpay, 16)
                            veo : Option(IbVEl) = ib_view_type_elem(ib_b_decls(bp), ib_b_src(bp), a, x.s, x.n)
                            match veo { Some(vel) => { ib_cross_view(bp, vel); ib_bind_view_el(bp, a, ast::bnd_ns(bq), ast::bnd_nl(bq), vfr, vel) }; None => { return false } }
                          }
                          None => { return false }
                        }
                      }
                    }
                  }
                }
              }
            }
            i = i + 1
            b = ast::bnd_next(bq)
          }
          None => { break }
        }
      }
      i == 0 or i == vfd.arity
    }
    None => { false }
  }
}
## One arm's body in a scope of its own: its bindings, then what `md` says it yields (`IbMd`): a value goes
## into `res`, or to the array place `dst`.
ib_arm_body := fn(bp : ptr(mut IbB), in out a : rt::Arena, scr : ptr(Expr), arm : Arm, md : IbMd, res : Option(VRegId), rk : IbKS, eo : Option(IbSt), fro : Option(FrameId), dst : Option(IbArrAt)) {
  mark := ib_scope_mark(bp)
  match eo {
    Some(st) => {
      match fro {
        Some(fr) => { if not ib_arm_binds(bp, a, arm, st, fr) { ib_refuse_expr(bp, scr, NyWhy.NwOutside) } }
        None => { ib_refuse_expr(bp, scr, NyWhy.NwOutside) }
      }
    }
    None => {}
  }
  if not ib_b_failed(bp) {
    match md {
      MdValue => {
        vo : Option(VRegId) = ib_bx(bp, a, arm.body)
        match vo {
          Some(v0) => {
            co : Option(VRegId) = ib_coerce(bp, a, v0, rk, arm.body)
            match co { Some(v) => { match res { Some(r) => { ib_mov(bp, a, r, v) }; None => {} } }; None => {} }
          }
          None => {}
        }
      }
      MdView => {
        wo : Option(IbVObj) = ib_view_value(bp, a, arm.body, Option(IbVEl).Some(ib_str_el()))
        match wo { Some(w) => { match res { Some(wr) => { ib_copy_to_vreg(bp, a, wr, w.fr, 16) }; None => {} } }; None => {} }
      }
      MdRet => { ib_ret_expr(bp, a, arm.body) }
      MdArr => { match dst { Some(dp) => { ok := ib_arr_into(bp, a, arm.body, dp) }; None => { ib_refuse_expr(bp, scr, NyWhy.NwOutside) } } }
      MdTail => { ib_bs_tail(bp, a, arm.body_stmts) }
      MdStmt => { ib_bs(bp, a, arm.body_stmts) }
    }
  }
  ib_scope_drop(bp, mark)
}
## The arm chain over scrutinee value (or tag) `sv`: `if c0 { … } else { if c1 { … } else { … } }`,
## `_` as the last `else`, else `trap match_no_arm` there (D2).
ib_match_chain := fn(bp : ptr(mut IbB), in out a : rt::Arena, scr : ptr(Expr), arms : Option(ptr(mut Arm)), md : IbMd, res : Option(VRegId), rk : IbKS, sv : VRegId, eo : Option(IbSt), fro : Option(FrameId), dst : Option(IbArrAt)) {
  mut opened : usize = 0
  mut all_term := true
  mut ended := false
  mut g : Option(ptr(mut Arm)) = arms
  loop {
    match g {
      Some(gq) => {
        arm := deref(ast::arm_p(gq))
        if arm.wild == 1 {
          ib_b_set_term(bp, false)
          ib_arm_body(bp, a, scr, arm, md, res, rk, Option(IbSt).None, Option(FrameId).None, dst)
          if not ib_b_term(bp) { all_term = false }
          ended = true
          break
        }
        co : Option(VRegId) = ib_arm_cond(bp, a, scr, arm, sv, eo)
        match co { Some(c) => { ib_open_if(bp, a, c) }; None => { return } }
        opened = opened + 1
        ib_b_set_term(bp, false)
        ib_arm_body(bp, a, scr, arm, md, res, rk, eo, fro, dst)
        if ib_b_failed(bp) { return }
        if not ib_b_term(bp) { all_term = false }
        ib_plain(bp, a, Op.OpElse)
        ib_b_set_term(bp, false)
        g = arm.next
      }
      None => { break }
    }
  }
  if ib_b_failed(bp) { return }
  if not ended {
    mut it := inst0(Op.OpTrap)
    it.tk = TrapKind.TkMatchNoArm
    set_span(it, ib_span_of(bp, scr))
    k := emit(ib_b_f(bp), a, it)
  }
  mut j : usize = 0
  while j < opened { ib_plain(bp, a, Op.OpEnd); j = j + 1 }
  ib_b_set_term(bp, all_term)
}
## `match scr { … }`: the scrutinee once — an enum value in memory (its tag loaded), or an integer or
## `bool` value — then the arm chain.
ib_match := fn(bp : ptr(mut IbB), in out a : rt::Arena, scr : ptr(Expr), arms : Option(ptr(mut Arm)), md : IbMd, res : Option(VRegId), rk : IbKS, dst : Option(IbArrAt)) {
  if not ib_arms_ok(bp, scr, arms, md) { return }
  t : VTy = sty_get_cur(scr)
  if ib_vty_is_agg(t) {
    sto : Option(IbSt) = ib_agg_type_of(bp, a, scr)
    match sto {
      Some(st) => {
        if not ib_st_is_enum(bp, st) { ib_refuse_expr(bp, scr, NyWhy.NwOutside); return }
        oo : Option(IbObj) = ib_agg(bp, a, scr, st)
        match oo {
          Some(o) => {
            ofr := o_frame(o.fr)
            tag := ib_load_at(bp, a, ofr, ib_tag_fld())
            ib_match_chain(bp, a, scr, arms, md, res, rk, tag, Option(IbSt).Some(st), Option(FrameId).Some(o.fr), dst)
          }
          None => {}
        }
      }
      None => { ib_refuse_agg(bp, a, scr, NyWhy.NwOutside) }
    }
    return
  }
  so : Option(VRegId) = ib_bx(bp, a, scr)
  match so {
    Some(sv) => {
      sk : IbKS = ib_vreg_ks(ib_b_f(bp), sv)
      if not kty_is_int(sk.ty) and not kty_is_bool(sk.ty) { ib_refuse_expr(bp, scr, NyWhy.NwOutside); return }
      ib_match_chain(bp, a, scr, arms, md, res, rk, sv, Option(IbSt).None, Option(FrameId).None, dst)
    }
    None => {}
  }
}
## A statement `match` (in tail position when `tail`: each arm's own tail is returned).
ib_bs_match := fn(bp : ptr(mut IbB), in out a : rt::Arena, scr : ptr(Expr), arms : Option(ptr(mut Arm)), tail : bool) {
  mut md : IbMd = IbMd.MdStmt
  if tail { md = IbMd.MdTail }
  ib_match(bp, a, scr, arms, md, Option(VRegId).None, ib_bool_ks(), Option(IbArrAt).None)
}
## A value `match`: one result vreg, assigned in each arm.
ib_bx_match := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), scr : ptr(Expr), arms : Option(ptr(mut Arm))) -> Option(VRegId) {
  k := ib_ty(bp, e)?
  res := ib_fresh(bp, a, k)
  ib_match(bp, a, scr, arms, IbMd.MdValue, Option(VRegId).Some(res), k, Option(IbArrAt).None)
  if ib_b_failed(bp) or ib_b_term(bp) { return Option(VRegId).None }
  Option(VRegId).Some(res)
}
## `e` (an enum literal) as the value of enum type `st`.
ib_agg_enum_lit := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), st : IbSt) -> Option(IbObj) {
  match deref(e) {
    Expr::EnumLit(es, el, vs, vl, np, ph) => {
      if ib_st_is_enum(bp, st) {
        bv : IbB = deref(bp)
        bn := lower_layout::base_type_name(bv.src, es, el)
        edi := lower_layout::enum_decl_of(bv.decls, bv.src, bn.s, bn.n)
        if edi >= 0 and usize(edi) == st.di { return ib_enum_lit(bp, a, e, st, vs, vl, np, ph) }
      }
      if ib_st_is_union(bp, st) {
        ufr := ib_new_obj(bp, a, st)
        if ib_union_lit_into(bp, a, e, st, ufr, 0) { return Option(IbObj).Some(IbObj(fr = ufr, fresh = true)) }
        return Option(IbObj).None
      }
    }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit
      | Expr::Field | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try
      | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef
      | Expr::Bitcast | Expr::Loop => {}
  }
  ib_refuse_expr(bp, e, NyWhy.NwOutside)
  Option(IbObj).None
}
## Is `e` an enum literal?
ib_is_enum_lit := fn(e : ptr(Expr)) -> bool {
  match deref(e) {
    Expr::EnumLit(es, el, vs, vl, np, ph) => { true }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit
      | Expr::Field | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try
      | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef
      | Expr::Bitcast | Expr::Loop => { false }
  }
}

## ── `?` (slice 4c, `docs/ir-slice-4.md` §3) ──
##
## `x?` on an `Option` or a `Result` (Control Flow §8.2): on success (`Some v` / `Ok v`) its value is
## `v`; on failure (`None` / `Err e`) the function returns that failure, wrapped in its own result type.
## The success and failure variants are the `Option` / `Result` declaration's (`Some`/`None`,
## `Ok`/`Err`), resolved to their discriminants by `variant_index`, never read off the operand. 4c builds
## the forms that need no conversion: the enclosing result is an `Option` for an `Option` operand, or a
## `Result` whose error component is the operand's own; a declared `OutErr` conversion, a user tryable
## and a function with `defer`s are outside 4c.

## 1 for an `Option`, 2 for a `Result`, 0 for any other enum.
ib_try_kind := fn(bp : ptr(mut IbB), st : IbSt) -> u8 {
  bv : IbB = deref(bp)
  d : Decl = deref(ib_decl_ptr(bv.decls, st.di))
  nm := str_at((bv.src + d.name_start), d.name_len)
  if nm == "Option" { return 1 }
  if nm == "Result" { return 2 }
  0
}
## The variant of enum `st` whose name is `nm`.
ib_variant_named := fn(bp : ptr(mut IbB), st : IbSt, nm : str) -> Option(ptr(mut FieldDecl)) {
  bv : IbB = deref(bp)
  d : Decl = deref(ib_decl_ptr(bv.decls, st.di))
  mut f := d.fields_head
  loop {
    match f {
      Some(fq) => {
        fd := deref(ast::fld_p(fq))
        if str_at((bv.src + fd.ns), fd.nl) == nm { return Option(ptr(mut FieldDecl)).Some(fq) }
        f = fd.next
      }
      None => { break }
    }
  }
  Option(ptr(mut FieldDecl)).None
}
## The discriminant of variant `vq` of enum `st`.
ib_variant_disc := fn(bp : ptr(mut IbB), in out a : rt::Arena, st : IbSt, vq : ptr(mut FieldDecl)) -> Option(i64) {
  bv : IbB = deref(bp)
  fd := deref(ast::fld_p(vq))
  lower_layout::variant_disc(bv.decls, bv.src, st.s, st.n, fd.ns, fd.nl, a)
}
ib_bx_try := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), inner : ptr(Expr)) -> Option(VRegId) {
  k := ib_ty(bp, e)?
  oo : Option(IbObj) = ib_try_split(bp, a, e, inner, k, false)
  match oo {
    Some(o) => {
      ## The success payload is the value of `x?`: component 0, or the one word of a niche-folded operand.
      sto : Option(IbSt) = ib_agg_type_of(bp, a, inner)
      mut pf : IbFld = ib_comp_fld(0, k)
      match sto { Some(st) => { if ib_st_is_folded(bp, st) { pf = ib_folded_comp_fld() } }; None => {} }
      base := o_frame(o.fr)
      v := ib_load_at(bp, a, base, pf)
      return Option(VRegId).Some(v)
    }
    None => {}
  }
  Option(VRegId).None
}
## #2183: `x?` whose success payload is the aggregate `st` — the operand's `Some` / `Ok` component 0 as
## a sub-object (`ib_try_payload_sub`), so its type is the enum declaration's, never a spelling's. On
## success it is copied out of the operand's object into a fresh one; the failure path is the scalar
## form's (`ib_try_split`).
ib_agg_try := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), inner : ptr(Expr), st : IbSt) -> Option(IbObj) {
  pso : Option(IbSub) = ib_try_payload_sub(bp, a, inner)
  match pso {
    Some(ps) => {
      dst : IbSub = IbSub(off = 0, di = st.di, s = st.s, n = st.n, size = st.size)
      if not ib_sub_same_type(bp, ps, dst) {
        ib_refuse_expr(bp, e, NyWhy.NwDisagree)
        return Option(IbObj).None
      }
      none : IbKS = IbKS(ty = Kty.KNone, sg = Sgn.SgNone)
      o := ib_try_split(bp, a, e, inner, none, true)?
      cfr := ib_new_obj(bp, a, st)
      psrc := ib_frame_at(bp, a, o.fr, ps.off)
      mut ci := inst0(Op.OpCopy)
      set_a(ci, o_frame(cfr))
      set_b(ci, psrc)
      ci.n = st.size
      k2 := emit(ib_b_f(bp), a, ci)
      return Option(IbObj).Some(IbObj(fr = cfr, fresh = true))
    }
    None => {}
  }
  ib_refuse_expr(bp, e, NyWhy.NwOutside)
  Option(IbObj).None
}
## #2183: the success payload of the `Option` / `Result` operand `inner` as an aggregate sub-object: the
## `Some` / `Ok` variant's component 0 (`ib_variant_sub`). None for a scalar payload, a niche-folded
## operand (its payload is one pointer word) or any other operand. Asking emits nothing.
ib_try_payload_sub := fn(bp : ptr(mut IbB), in out a : rt::Arena, inner : ptr(Expr)) -> Option(IbSub) {
  sto : Option(IbSt) = ib_agg_type_of(bp, a, inner)
  match sto {
    Some(st) => {
      if not ib_st_is_enum(bp, st) or ib_st_is_folded(bp, st) { return Option(IbSub).None }
      tk := ib_try_kind(bp, st)
      if tk == 0 { return Option(IbSub).None }
      mut sn : str = "Some"
      if tk == 2 { sn = "Ok" }
      so : Option(ptr(mut FieldDecl)) = ib_variant_named(bp, st, sn)
      match so { Some(sq) => { return ib_variant_sub(bp, a, st, sq, 0) }; None => {} }
    }
    None => {}
  }
  Option(IbSub).None
}
## `x?`'s operand `inner` built and split (Control Flow §8.2): on failure the function returns its own
## `None` / `Err`; the answer is the operand's object, read on the success path that follows. `agg` says
## the caller has proved the success payload an aggregate sub-object (`ib_agg_try`); otherwise it must be
## a scalar component of sema's type `k`.
ib_try_split := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), inner : ptr(Expr), k : IbKS, agg : bool) -> Option(IbObj) {
  bv : IbB = deref(bp)
  if bv.rn != 0 {
    sto : Option(IbSt) = ib_agg_type_of(bp, a, inner)
    rto : Option(IbSt) = ib_enum_named(bp, a, bv.rs, bv.rn)
    match sto {
      Some(st) => {
        match rto {
          Some(rt) => { return ib_try_on(bp, a, e, inner, st, rt, k, agg) }
          None => {}
        }
      }
      None => {}
    }
  }
  ib_refuse_expr(bp, e, NyWhy.NwOutside)
  Option(IbObj).None
}
ib_try_on := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), inner : ptr(Expr), st : IbSt, rt : IbSt, k : IbKS, agg : bool) -> Option(IbObj) {
  tk := ib_try_kind(bp, st)
  if ib_st_is_enum(bp, st) and tk != 0 and ib_try_kind(bp, rt) == tk {
    mut sn : str = "Some"
    mut fnm : str = "None"
    if tk == 2 { sn = "Ok"; fnm = "Err" }
    so : Option(ptr(mut FieldDecl)) = ib_variant_named(bp, st, sn)
    fo : Option(ptr(mut FieldDecl)) = ib_variant_named(bp, st, fnm)
    ro : Option(ptr(mut FieldDecl)) = ib_variant_named(bp, rt, fnm)
    match so {
      Some(sq) => {
        match fo {
          Some(fq) => {
            match ro {
              Some(rq) => { return ib_try_build(bp, a, e, inner, st, rt, tk, k, agg, sq, fq, rq) }
              None => {}
            }
          }
          None => {}
        }
      }
      None => {}
    }
  }
  ib_refuse_expr(bp, e, NyWhy.NwOutside)
  Option(IbObj).None
}
ib_try_build := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), inner : ptr(Expr), st : IbSt, rt : IbSt, tk : u8, k : IbKS, agg : bool, sq : ptr(mut FieldDecl), fq : ptr(mut FieldDecl), rq : ptr(mut FieldDecl)) -> Option(IbObj) {
  ## `?` returns from the function that writes it, which a substituted body is not.
  bv0 : IbB = deref(bp)
  if bv0.inl != 0 { return ib_no_obj(bp, e, NyWhy.NwOutside) }
  so : Option(i64) = ib_variant_disc(bp, a, st, sq)
  ro : Option(i64) = ib_variant_disc(bp, a, rt, rq)
  mut sidx : i64 = 0
  mut ridx : i64 = 0
  match so { Some(x) => { sidx = x }; None => { return ib_no_obj(bp, e, NyWhy.NwOutside) } }
  match ro { Some(x) => { ridx = x }; None => { return ib_no_obj(bp, e, NyWhy.NwOutside) } }
  ## The success payload is the value of `x?`: sema's type of it must be the component's (an aggregate
  ## one is `ib_agg_try`'s to prove).
  if not agg {
    pko : Option(IbKS) = ib_variant_comp(bp, a, st, sq, 0)
    match pko { Some(pk) => { if not ib_ks_eq(pk, k) { return ib_no_obj(bp, e, NyWhy.NwDisagree) } }; None => { return ib_no_obj(bp, e, NyWhy.NwOutside) } }
  }
  ## A `Result`'s error passes through unconverted only when both error components are one type.
  mut ek : IbKS = IbKS(ty = Kty.KNone, sg = Sgn.SgNone)
  ## An aggregate error component (`ib_variant_sub`) passes through as its bytes, from its payload place
  ## in the operand to its payload place in the result; `eb` is its byte size, 0 for a scalar one.
  mut eb : usize = 0
  mut eoff : usize = 0
  mut roff : usize = 0
  if tk == 2 {
    eko : Option(IbKS) = ib_variant_comp(bp, a, st, fq, 0)
    rko : Option(IbKS) = ib_variant_comp(bp, a, rt, rq, 0)
    match eko {
      Some(x) => {
        ek = x
        match rko { Some(y) => { if not ib_ks_eq(ek, y) { return ib_no_obj(bp, e, NyWhy.NwOutside) } }; None => { return ib_no_obj(bp, e, NyWhy.NwOutside) } }
      }
      None => {
        eso : Option(IbSub) = ib_variant_sub(bp, a, st, fq, 0)
        rso : Option(IbSub) = ib_variant_sub(bp, a, rt, rq, 0)
        match eso {
          Some(es) => {
            match rso {
              Some(rs) => {
                if not ib_sub_same_type(bp, es, rs) { return ib_no_obj(bp, e, NyWhy.NwOutside) }
                ## The payload's whole words: a narrow error struct (#2268) is canonical in the operand,
                ## and the bytes above it are copied with it.
                eb = (es.size + 7) / 8 * 8
                eoff = es.off
                roff = rs.off
              }
              None => { return ib_no_obj(bp, e, NyWhy.NwOutside) }
            }
          }
          None => { return ib_no_obj(bp, e, NyWhy.NwOutside) }
        }
      }
    }
  }
  ## A niche-folded operand or result (#1711, Types §6.2) has no tag word: its success test is the
  ## variant's meaning (`ib_folded_is`), its payload the one word, and its absent result the null
  ## pattern the zeroed object already holds — no discriminant is stored into it.
  sfold := ib_st_is_folded(bp, st)
  rfold := ib_st_is_folded(bp, rt)
  o := ib_agg(bp, a, inner, st)?
  base := o_frame(o.fr)
  tag := ib_load_at(bp, a, base, ib_tag_fld())
  mut c : VRegId = tag
  if sfold { c = ib_folded_is(bp, a, tag, sq) } else { c = ib_eq_const(bp, a, tag, sidx) }
  ib_open_if(bp, a, c)
  ib_plain(bp, a, Op.OpElse)
  rf := ib_new_obj(bp, a, rt)
  ib_zero_obj(bp, a, rf, rt.size)
  if not rfold {
    tv := ib_konst(bp, a, ib_ks_i64(Sgn.SgS), ridx)
    ib_store_field(bp, a, rf, ib_tag_fld(), tv)
  }
  if tk == 2 and eb == 0 {
    base2 := o_frame(o.fr)
    ev := ib_load_at(bp, a, base2, ib_comp_fld(0, ek))
    ib_store_comp(bp, a, rf, ib_comp_fld(0, ek), ev)
  }
  if tk == 2 and eb != 0 {
    epl := ib_frame_at(bp, a, o.fr, eoff)
    rpl := ib_frame_at(bp, a, rf, roff)
    mut ci := inst0(Op.OpCopy)
    set_a(ci, rpl)
    set_b(ci, epl)
    ci.n = eb
    k2 := emit(ib_b_f(bp), a, ci)
  }
  av := ib_addr_obj(bp, a, rf)
  oav := o_vreg(av)
  ri := e_ret(ib_b_f(bp), a, oav)
  ib_plain(bp, a, Op.OpEnd)
  ib_b_set_term(bp, false)
  Option(IbObj).Some(o)
}

## ── places (slice 3b, `docs/ir-slice-3.md` §6) ──
##
## A field is read or written at a PLACE: a base address — a struct local's frame object, or a `ptr`
## vreg whose declared type is `ptr(S)` / `ptr(mut S)` — and the struct type there. Through a pointer
## the memory may have been written, or may be read, by a legacy-emitted function, so the IR must use
## the layout the twin's legacy emitter uses for that type (`docs/ir.md` §3.7, rule 7.1.1). That
## agreement is PROVED for the WORD tier with 8-byte scalar fields — every model places field `i`
## at byte `8 * i` and moves the whole word (`test/ir_ptr_agree.al` writes in each and reads in the
## other) — and, since IR-37, for the WORD tier with narrow scalar fields, one word each
## (`ib_struct_ptr_why`), and for the BYTE tier at the §6.1 offsets; a `@packed` struct is `NotYet` there. A struct local's
## own fields (slice 3a) never cross, so any tier 3a builds is fine there.
## Likewise an address-taken scalar local must be an 8-byte kernel type. A scalar READ through `deref(p)`
## may be narrower (#1995, `ib_bx_deref`), and so may a STORE that leaves right the word a legacy reader
## loads whole (#549, `ib_ks_store_narrow`).

## A place: its base operand's kind and payload, and the struct type there. Flat — the base is not an
## `Opnd` field — because an `Option` of a struct holding a struct crashes the frozen seed's build (the
## note at `IbIntOp`, #912).
IbPlace := struct { bk : OpndK, bv : i64, di : usize, s : usize, n : usize, off : usize }
ib_place_base := fn(pl : IbPlace) -> Opnd { Opnd(k = pl.bk, v = pl.bv) }
## The struct type `pl` names.
ib_place_st := fn(bp : ptr(mut IbB), in out a : rt::Arena, pl : IbPlace) -> Option(IbSt) { ib_struct_bound(bp, a, pl.di, pl.s, pl.n) }

## The type a binding of a pointer declared `[ts, ts+tn)` points at, when it spells one.
ib_pointee := fn(bp : ptr(mut IbB), ts : usize, tn : usize) -> Option(IbSpan) {
  if tn == 0 { return Option(IbSpan).None }
  src := ib_b_src(bp)
  full : IbSpan = ib_ptr_type_span(src, ts, tn)
  ps := lower_layout::ptr_target_pointee_s(src, full.s, full.n)
  pn := lower_layout::ptr_target_pointee_n(src, full.s, full.n)
  if pn == 0 { return Option(IbSpan).None }
  Option(IbSpan).Some(IbSpan(s = ps, n = pn))
}
## A source span `[s, s+n)`.
IbSpan := struct { s : usize, n : usize }
## The whole `ptr( … )` type a declared type span starts: a parameter's annotation span covers only
## the `ptr` head (the parser records the head), so the `( … )` group after it is found by bracket
## depth, within the published source extent. Any other span is answered unchanged.
ib_ptr_type_span := fn(src : ptr(u8), ts : usize, tn : usize) -> IbSpan {
  end := ast::src_extent()
  if tn < 3 or ts + 3 > end or str_at((src + ts), 3) != "ptr" { return IbSpan(s = ts, n = tn) }
  mut p := ts + 3
  while p < end and str_at((src + p), 1) == " " { p = p + 1 }
  if p >= end or str_at((src + p), 1) != "(" { return IbSpan(s = ts, n = tn) }
  mut depth : usize = 0
  while p < end {
    c := str_at((src + p), 1)
    if c == "(" { depth = depth + 1 }
    if c == ")" {
      depth = depth - 1
      if depth == 0 { return IbSpan(s = ts, n = p + 1 - ts) }
    }
    if c == "\n" or c == "=" or c == "{" { return IbSpan(s = ts, n = tn) }
    p = p + 1
  }
  IbSpan(s = ts, n = tn)
}

## A declared type span widened to its whole `Name( … )` instance: a parameter's or result's span may
## cover only the head token (`Option` of `Option(u64)`), so the `( … )` group right after it is taken by
## bracket depth, within the published source extent. A span that already ends its group, or that no
## `(` follows, is answered unchanged.
ib_type_span_full := fn(src : ptr(u8), ts : usize, tn : usize) -> IbSpan {
  end := ast::src_extent()
  if tn == 0 or ts + tn > end { return IbSpan(s = ts, n = tn) }
  if str_at((src + ts + tn - 1), 1) == ")" { return IbSpan(s = ts, n = tn) }
  mut p := ts + tn
  while p < end and str_at((src + p), 1) == " " { p = p + 1 }
  if p >= end or str_at((src + p), 1) != "(" { return IbSpan(s = ts, n = tn) }
  mut depth : usize = 0
  while p < end {
    c := str_at((src + p), 1)
    if c == "(" { depth = depth + 1 }
    if c == ")" {
      depth = depth - 1
      if depth == 0 { return IbSpan(s = ts, n = p + 1 - ts) }
    }
    if c == "\n" or c == "=" or c == "{" { return IbSpan(s = ts, n = tn) }
    p = p + 1
  }
  IbSpan(s = ts, n = tn)
}
## The place a struct named `[s, s+n)` occupies: a struct local's object, the struct a pointer
## local or parameter (declared `ptr(S)`) points at — one word per field through a pointer (see above) —
## or a module-global `mut` struct (`ib_global_place`). Resolved in `ib_bx_var`'s order: a span that IS a
## module value's own name span is that value; else a local binding; else the module value by name.
ib_place_name := fn(bp : ptr(mut IbB), in out a : rt::Arena, s : usize, n : usize) -> Option(IbPlace) {
  if ib_names_global(bp, s, n) { return ib_global_place(bp, a, ib_decl_named_at(ib_b_decls(bp), ib_b_src(bp), s, n, false)) }
  bd : IbBind = ib_lookup(bp, s, n)
  match bd {
    BdAgg(fr, sd, ts, tn) => { return Option(IbPlace).Some(IbPlace(bk = OpndK.OkFrame, bv = i64(usize(fr)), di = sd, s = ts, n = tn, off = 0)) }
    BdVal(v, vts, vtn) => {
      if not kty_is_ptr(vreg_ty(ib_b_f(bp), usize(v))) { return Option(IbPlace).None }
      po : Option(IbSpan) = ib_pointee(bp, vts, vtn)
      match po {
        Some(ps) => {
          sto : Option(IbSt) = ib_struct_named(bp, a, ps.s, ps.n)
          match sto {
            Some(st) => {
              if not ib_struct_ptr_ok(bp, a, st) { return Option(IbPlace).None }
              return Option(IbPlace).Some(IbPlace(bk = OpndK.OkVReg, bv = i64(usize(v)), di = st.di, s = st.s, n = st.n, off = 0))
            }
            None => {}
          }
        }
        None => {}
      }
    }
    BdMem(mf, mns) => {}
    BdMemRef(mrv, mrn) => {}
    BdArr(af, ats, atn) => {}
    BdArrI(xf, xn, xes, xen) => {}
    BdArrRef(qv, qn, qes, qel) => {}
    BdRef(rv, rsd, rts, rtn) => { return Option(IbPlace).Some(IbPlace(bk = OpndK.OkVReg, bv = i64(usize(rv)), di = rsd, s = rts, n = rtn, off = 0)) }
    BdView(wf, wes, wen) => {}
    BdStr(sf) => {}
    BdNone => { return ib_global_place(bp, a, ib_global_decl(bp, s, n)) }
  }
  Option(IbPlace).None
}
## Which module struct values `ib_global_struct` answers for: a `mut` one the IR addresses as a place
## (#1639), an immutable one the IR reads whole from its literal (#1837), or either; `GrAddr` asks for one,
## `mut` or not, whose address `ptr(G)` gives (#1995), under the `mut` one's layout test.
IbGRead := enum { GrPlace, GrLit, GrWhole, GrAddr }
## The struct type of module value `gd` read as `rd`. Anything else answers None and the function falls
## back (D7). Asking emits nothing. The type is the global's annotation, else its struct-literal
## initializer's.
##
## #1639, a `mut` struct global (Memory §1.6: a variable reference is a place): its cells are laid down by
## the target's data emitter, one word per field of a struct literal of foldable words
## (`global_word_struct_cells`), and legacy-emitted functions read and write them at those words. So only
## a struct whose layout IS that word image qualifies: the test a struct reached through a pointer passes
## (`ib_struct_ptr_ok`), with scalar fields only (a nested struct's image is not proved for the data
## emitters), one cell per field, each field in a word of its own (`ib_struct_word_slots`), or on x86_64
## the type's §6.1 image, which its data emitter lays down where `lower_layout::global_byte_image` says so
## (the twins' emitters do not, and keep such a function legacy: `ir::fn_byte_param`).
##
## #1837, an IMMUTABLE struct global whose initializer is a struct literal of foldable words: x86_64 lays
## down no storage for it (`global_needs_storage`; the legacy emitter inlines its literal), so it is no
## place: the IR reads it whole by building that literal into a fresh object where it is read, as
## `ib_bx_global_at` folds a module constant's literal into a `const`. Its fields name nothing, so building
## them in the reading function resolves no name in the wrong module. Both readings live here, in one
## function, because the x86 selector does not yet take an `Option(IbSt)` result: a second such function
## would be one more legacy function (#1992).
ib_global_struct := fn(bp : ptr(mut IbB), in out a : rt::Arena, gd : Option(u64), rd : IbGRead) -> Option(IbSt) {
  match gd {
    Some(x) => {
      src := ib_b_src(bp)
      d : Decl = deref(ib_decl_ptr(ib_b_decls(bp), usize(x)))
      if ast::binding_is_comptime(src, d.name_start) { return Option(IbSt).None }
      lts := ast::local_type_span(src, d.name_start, d.name_len)
      mut lit := not ast::local_is_mut(src, d.name_start)
      match rd { GrAddr => { lit = false }; GrPlace | GrLit | GrWhole => {} }
      if lit {
        match rd { GrPlace => { return Option(IbSt).None }; GrLit | GrWhole | GrAddr => {} }
        if not expr_present(d.value) or not lower_ctx::expr_is_struct_lit(d.value) { return Option(IbSt).None }
        if lower_layout::global_word_struct_cells(d) <= 0 { return Option(IbSt).None }
        if lts.n != 0 { return ib_struct_named(bp, a, lts.s, lts.n) }
        return ib_struct_named(bp, a, lower_ctx::expr_struct_lit_ns(d.value), lower_ctx::expr_struct_lit_nl(d.value))
      }
      match rd { GrLit => { return Option(IbSt).None }; GrPlace | GrWhole | GrAddr => {} }
      mut ts : usize = lts.s
      mut tn : usize = lts.n
      if tn == 0 and expr_present(d.value) and lower_ctx::expr_is_struct_lit(d.value) {
        ts = lower_ctx::expr_struct_lit_ns(d.value)
        tn = lower_ctx::expr_struct_lit_nl(d.value)
      }
      if tn == 0 { return Option(IbSt).None }
      sto : Option(IbSt) = ib_struct_named(bp, a, ts, tn)
      match sto {
        Some(st) => {
          ## A field has a word of its own, or the global holds the type's §6.1 image (#1992).
          if not ib_struct_scalar_fields(bp, a, st) or not ib_struct_ptr_ok(bp, a, st) { return Option(IbSt).None }
          if not ib_struct_word_slots(bp, a, st) and not lower_layout::struct_is_byte_image(ib_b_decls(bp), src, st.s, st.n, a) { return Option(IbSt).None }
          ## A float field's cell holds the word of an integer literal, not the float it converts to.
          if ib_struct_has_float(bp, a, st) { return Option(IbSt).None }
          if lower_layout::global_word_struct_cells(d) != i64(ib_struct_nfields(bp, st)) { return Option(IbSt).None }
          return sto
        }
        None => {}
      }
    }
    None => {}
  }
  Option(IbSt).None
}
## #1639: the place a `mut` struct global (`ib_global_struct`) occupies — its symbol's address, `addr @G`.
ib_global_place := fn(bp : ptr(mut IbB), in out a : rt::Arena, gd : Option(u64)) -> Option(IbPlace) {
  sto : Option(IbSt) = ib_global_struct(bp, a, gd, IbGRead.GrPlace)
  match sto {
    Some(st) => {
      match gd {
        Some(x) => {
          di := usize(x)
          d : Decl = deref(ib_decl_ptr(ib_b_decls(bp), di))
          ga := ib_global_addr(bp, a, di, d)
          return Option(IbPlace).Some(IbPlace(bk = OpndK.OkVReg, bv = i64(usize(ga)), di = st.di, s = st.s, n = st.n, off = 0))
        }
        None => {}
      }
    }
    None => {}
  }
  Option(IbPlace).None
}
## #2238: the struct type `deref(pe)` (`de` the `deref` node) is a place of: its pointee
## (`ib_deref_pointee_of`), when a place through a pointer may reach it (`ib_struct_ptr_ok`). Asking
## emits nothing.
ib_deref_place_type := fn(bp : ptr(mut IbB), in out a : rt::Arena, de : ptr(Expr), pe : ptr(Expr)) -> Option(IbSt) {
  po : Option(IbSpan) = ib_deref_pointee_of(bp, a, de, pe)
  match po {
    Some(ps) => {
      sto : Option(IbSt) = ib_struct_named(bp, a, ps.s, ps.n)
      match sto { Some(st) => { if ib_struct_ptr_ok(bp, a, st) { return sto } }; None => {} }
    }
    None => {}
  }
  Option(IbSt).None
}
## #2238: the place `deref(pe)` denotes (Memory §1.6 "Dereference") when `pe` is a value-expression: the
## pointer is evaluated once, here, and only after its type is known to be a place's, so a `None` answer
## has emitted nothing unless the build has failed.
ib_deref_place := fn(bp : ptr(mut IbB), in out a : rt::Arena, de : ptr(Expr), pe : ptr(Expr)) -> Option(IbPlace) {
  sto : Option(IbSt) = ib_deref_place_type(bp, a, de, pe)
  match sto {
    Some(st) => {
      pvo : Option(VRegId) = ib_bx(bp, a, pe)
      match pvo {
        Some(pv) => {
          if kty_is_ptr(vreg_ty(ib_b_f(bp), usize(pv))) {
            return Option(IbPlace).Some(IbPlace(bk = OpndK.OkVReg, bv = i64(usize(pv)), di = st.di, s = st.s, n = st.n, off = 0))
          }
          ib_refuse_expr(bp, de, NyWhy.NwDisagree)
        }
        None => {}
      }
    }
    None => {}
  }
  Option(IbPlace).None
}
## #2238: the sub-object type of field `[fs, fs+fl)` of `b`, for a base rooted at a `deref`
## (`ib_place_derefs`): `deref(q).next`, `deref(q).a.b`. Asking emits nothing.
ib_deref_field_type := fn(bp : ptr(mut IbB), in out a : rt::Arena, b : ptr(Expr), fs : usize, fl : usize) -> Option(IbSt) {
  mut bo : Option(IbSt) = Option(IbSt).None
  match deref(b) {
    Expr::Deref(pe) => { bo = ib_deref_place_type(bp, a, b, pe) }
    Expr::Field(fb, ffs, ffl) => { bo = ib_deref_field_type(bp, a, fb, ffs, ffl) }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit
      | Expr::EnumLit | Expr::AddrOf | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try
      | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast
      | Expr::Loop => {}
  }
  match bo {
    Some(st) => {
      sbo : Option(IbSub) = ib_field_agg(bp, a, st, fs, fl)
      match sbo { Some(sb) => { return Option(IbSt).Some(ib_sub_st(sb)) }; None => {} }
    }
    None => {}
  }
  Option(IbSt).None
}
## The place a field base expression denotes: a name (`s.f`, `p.f` through a pointer) or `deref(p)` of
## a pointer (`deref(p).f`), a name or a value-expression (`ib_deref_place`).
ib_place_of := fn(bp : ptr(mut IbB), in out a : rt::Arena, b : ptr(Expr)) -> Option(IbPlace) {
  match deref(b) {
    Expr::Var(s, n) => { return ib_place_name(bp, a, s, n) }
    Expr::Deref(pe) => {
      match deref(pe) {
        Expr::Var(ps, pn) => {
          bd : IbBind = ib_lookup(bp, ps, pn)
          match bd {
            BdVal(v, vts, vtn) => {
              npl : Option(IbPlace) = ib_place_name(bp, a, ps, pn)
              match npl { Some(np) => { return npl }; None => { return ib_deref_place(bp, a, b, pe) } }
            }
            BdAgg(fr, sd, ts, tn) => {}
            BdMem(mf, mns) => {}
            BdMemRef(mrv, mrn) => {}
            BdArr(af, ats, atn) => {}
            BdArrI(xf, xn, xes, xen) => {}
            BdArrRef(qv, qn, qes, qel) => {}
            BdRef(rv, rsd, rts, rtn) => {}
            BdView(wf, wes, wen) => {}
            BdStr(sf) => {}
            BdNone => {}
          }
        }
        ## #2238: the pointer is a value-expression (`deref(v.arena)`, `deref(next(q))`), built here once.
        Expr::Field | Expr::Call | Expr::Deref | Expr::Unchecked | Expr::Bitcast => { return ib_deref_place(bp, a, b, pe) }
        Expr::Num | Expr::BoolLit | Expr::Bin | Expr::If | Expr::Match | Expr::StructLit
          | Expr::EnumLit | Expr::AddrOf | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try
          | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Lambda | Expr::FnRef | Expr::Loop => {}
      }
    }
    Expr::Call | Expr::Try => {
      ## Slice 3d: `mk(…).f`, `mk(…)?.f` — the aggregate result in a fresh frame object, read in place.
      sto : Option(IbSt) = ib_agg_type_of(bp, a, b)
      match sto {
        Some(st) => {
          oo : Option(IbObj) = ib_agg(bp, a, b, st)
          match oo {
            Some(o) => { return Option(IbPlace).Some(IbPlace(bk = OpndK.OkFrame, bv = i64(usize(o.fr)), di = st.di, s = st.s, n = st.n, off = 0)) }
            None => {}
          }
        }
        None => {}
      }
    }
    Expr::Field(fb, ffs, ffl) => {
      ## Slice 3n: `o.inner` — a struct sub-object, one place deeper (only inside a frame object: a struct
      ## reached through a pointer has scalar fields only, `ib_struct_ptr_why`, so it holds no sub-object).
      plo : Option(IbPlace) = ib_place_of(bp, a, fb)
      match plo {
        Some(pl) => {
          sto : Option(IbSt) = ib_place_st(bp, a, pl)
          match sto {
            Some(st) => {
              sbo : Option(IbSub) = ib_field_agg(bp, a, st, ffs, ffl)
              match sbo {
                Some(sb) => { return Option(IbPlace).Some(IbPlace(bk = pl.bk, bv = pl.bv, di = sb.di, s = sb.s, n = sb.n, off = pl.off + sb.off)) }
                None => {}
              }
            }
            None => {}
          }
        }
        ## `p.inner` through a pointer name to a struct not laid out whole: an aggregate in its word prefix.
        None => { return ib_prefix_agg(bp, a, lower_layout::ex_var_ns(fb), lower_layout::ex_var_nl(fb), ffs, ffl) }
      }
    }
    ## #1705: `xs[i]` of an aggregate-element array local — the element, a place (Memory §1.6). The index
    ## is evaluated (and checked) here, once.
    Expr::Index(gb, gix) => { return ib_agarr_index_place(bp, a, b, gb, gix) }
    Expr::Num | Expr::BoolLit | Expr::Bin | Expr::If | Expr::Match | Expr::StructLit
      | Expr::EnumLit | Expr::AddrOf | Expr::StrLit | Expr::ArrayLit | Expr::FloatLit
      | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => {}
  }
  Option(IbPlace).None
}
## Is struct `st` in the WORD tier — every field one 8-byte word, the layout every emitter shares?
ib_struct_word := fn(bp : ptr(mut IbB), in out a : rt::Arena, st : IbSt) -> bool {
  wo : Option(Construct) = ib_struct_word_why(bp, a, st)
  match wo { None => { true }; Some(wc) => { false } }
}

## #2002: may struct `st` cross a call as a parameter? The WORD tier may, and so may a struct of scalar
## fields each in a word of its own, some narrower than the word (`struct { bytes : u64, signed : bool }`):
## x86_64's legacy callee loads such a field's whole word, so a by-value copy is made canonical first
## (`ib_ret_canon`), and a field written through a by-reference one (`nk` `NkUnsigned`) must be unsigned or
## a `bool`, whose own-width store leaves the word canonical (`ib_struct_word_why`, IR-39). The twins'
## legacy emitters are not measured for the crossing: `ir::fn_agg_field` keeps both its sides legacy there.
ib_struct_param_why := fn(bp : ptr(mut IbB), in out a : rt::Arena, st : IbSt, nk : IbNk) -> Option(Construct) {
  wo : Option(Construct) = ib_struct_word_why(bp, a, st)
  match wo { None => { return wo }; Some(wc) => {} }
  bv : IbB = deref(bp)
  lk := lower_layout::layout_kind(bv.decls, bv.src, st.s, st.n, a)
  if lower_layout::layout_kind_is_packed(lk) or lower_layout::layout_kind_is_byte(lk) { return wo }
  if not ib_struct_scalar_fields(bp, a, st) { return wo }
  io : Option(Construct) = ib_struct_image_why(bp, a, st, nk, true)
  match io { None => { fn_set_agg_field(ib_b_f(bp)); return io }; Some(ic) => {} }
  wo
}
ib_struct_param_ok := fn(bp : ptr(mut IbB), in out a : rt::Arena, st : IbSt, nk : IbNk) -> bool {
  wo : Option(Construct) = ib_struct_param_why(bp, a, st, nk)
  match wo { None => { true }; Some(wc) => { false } }
}

## Why the struct is NOT in the WORD tier, named — the shape `scripts/ir_census.sh` ranks (#683,
## `docs/ir-slice-3.md` §12). `ib_struct_word` is its own predicate answer, so no caller changes; the
## three refusals below were invisible under one `CSignature` label.
ib_struct_word_why := fn(bp : ptr(mut IbB), in out a : rt::Arena, st : IbSt) -> Option(Construct) {
  bv : IbB = deref(bp)
  lk := lower_layout::layout_kind(bv.decls, bv.src, st.s, st.n, a)
  ## A levered struct (`@packed`, or the byte tier `@offset`/`@endian` put it in) is laid out
  ## byte-exactly for a LOCAL value only; every place through a pointer and every call crossing needs
  ## the word layout the legacy readers share (Q4).
  if lower_layout::layout_kind_is_packed(lk) or lower_layout::layout_kind_is_byte(lk) {
    return Option(Construct).Some(Construct.CSigParamLevered)
  }
  ## A struct that holds an `f32` never crosses to a legacy function (`ir::f32cell::sig_f32_cell`): both sides copy
  ## its `size` bytes, so neither padding nor a nested field's image is anyone else's to agree on.
  if f32_in_type(bv.src, st.s, st.n) { return Option(Construct).None }
  ## IR-39 (#1786): an array or nested-aggregate field crosses when every child is in the WORD-tier image
  ## (`ib_struct_image_why`). A narrow field of an IR-built object is written at its own width into a word
  ## whose upper bytes are zero (the object was zeroed, or copied from a legacy canonical word), and a
  ## legacy reader loads the whole word: that is the canonical word only for an UNSIGNED narrow field or a
  ## `bool`, so a signed one keeps the struct from crossing, and so does any narrow field nested deeper.
  if not ib_struct_scalar_fields(bp, a, st) {
    io : Option(Construct) = ib_struct_image_why(bp, a, st, IbNk.NkUnsigned, true)
    match io { Some(ic) => { return io }; None => {} }
    fn_set_agg_field(ib_b_f(bp))
    return io
  }
  ## Padding: the literal would leave bytes undefined, and the caller's words are not the callee's.
  if ib_struct_padded(bp, a, st) { return Option(Construct).Some(Construct.CSigParamPadded) }
  Option(Construct).None
}

## IR-37 (#1786): may struct `st` be reached through a pointer — read in place, written in place, or
## copied whole by `deref(p)`? The WORD tier may (above), and so may a struct whose fields are narrower
## scalars when the layout gives each one a word of its own: `lower_layout::field_byte_place` answers
## field `i` at byte `8 * i` and the size is a word per field. Measured on the legacy emitters at
## `6d3b6386` (`deref(p).f` and `p.f`, read and write, every integer width and `bool`): x86_64 and
## aarch64 move the field's whole word at byte `8 * i`, which is why a store through a pointer writes
## the canonical word (`ib_store_slot`); riscv64 and wasm trap at every such access, so nothing they
## write can disagree. A BYTE-tier struct may too (epic #1992): its pointee is its §6.1 image, which
## x86_64's legacy readers, both spellings, and its `deref(p).f = v` take at `field_byte_place`'s offset
## and the field's width; the IR writes `p.f = v` there as well, where the spec puts the field, so a
## store it builds and the legacy one agree (#1790). The twins trap at such an
## access, so the function is marked `fn_byte_param` and they keep it legacy. Refused, by name: a
## `@packed` struct, of which no legacy access through a pointer was measured. IR-39 (#1786): a struct with an array or aggregate field is reached through a pointer when its
## image is proved (`ib_struct_image_why`), and refused under the cause that image names otherwise.
ib_struct_ptr_why := fn(bp : ptr(mut IbB), in out a : rt::Arena, st : IbSt) -> Option(Construct) {
  wo : Option(Construct) = ib_struct_word_why(bp, a, st)
  match wo { None => { return wo }; Some(wc) => {} }
  bv : IbB = deref(bp)
  lk := lower_layout::layout_kind(bv.decls, bv.src, st.s, st.n, a)
  if lower_layout::layout_kind_is_packed(lk) { return Option(Construct).Some(Construct.EDerefLevered) }
  ## Epic #1992: a BYTE-tier struct, field by field at its Types §6.1 offset and width (above).
  if lower_layout::layout_kind_is_byte(lk) {
    fn_set_byte_param(ib_b_f(bp))
    return Option(Construct).None
  }
  ## IR-39 (#1786): a struct with an array or aggregate field, when its WORD-tier image is proved
  ## (`ib_struct_image_why`); its own scalar fields may be narrower than their words, as above.
  if not ib_struct_scalar_fields(bp, a, st) {
    io : Option(Construct) = ib_struct_image_why(bp, a, st, IbNk.NkAny, false)
    match io { Some(ic) => { return io }; None => {} }
    fn_set_agg_field(ib_b_f(bp))
    return io
  }
  if not ib_struct_word_slots(bp, a, st) { return Option(Construct).Some(Construct.EDerefTier) }
  Option(Construct).None
}
## Does `ib_struct_ptr_why` find no cause? Asked at every field read through a pointer, and the proof walks
## the struct's layout once per field, so the answer is kept per declaration and asking module (an instance
## of a generic struct is a type of its own and is proved each time). A kept answer leaves the same mark on
## the function: the BYTE tier's, or the one for a proved array or aggregate field.
IbPtrAns := enum { PaNo, PaNoByte, PaWord, PaAgg, PaByte }
mut _spo_d : [usize; 1024] = [0; 1024]
mut _spo_m : [usize; 1024] = [0; 1024]
mut _spo_a : [usize; 1024] = [0; 1024]
mut _spo_vd : usize = 0
mut _spo_vn : usize = 0
ib_struct_ptr_ok := fn(bp : ptr(mut IbB), in out a : rt::Arena, st : IbSt) -> bool {
  bv : IbB = deref(bp)
  d : Decl = deref(ib_decl_ptr(bv.decls, st.di))
  if d.is_generic {
    go : Option(Construct) = ib_struct_ptr_why(bp, a, st)
    match go { None => { return true }; Some(gc) => { return false } }
  }
  cnt := rt::vec_len(deref(bv.decls))
  ## unchecked-ok: the vector's block address, kept as a key and never read through.
  vd := unchecked bitcast(usize, deref(bv.decls).data)
  if _spo_vd != vd or _spo_vn != cnt {
    mut i : usize = 0
    while i < 1024 { _spo_d[i] = 0; i = i + 1 }
    _spo_vd = vd
    _spo_vn = cnt
  }
  h := (st.di + bv.mod_s * 31) % 1024
  if _spo_d[h] != st.di + 1 or _spo_m[h] != bv.mod_s {
    wo : Option(Construct) = ib_struct_ptr_why(bp, a, st)
    byte := ib_deref_byte_whole(bp, a, st)
    mut r := IbPtrAns.PaNo
    match wo {
      None => { r = if byte { IbPtrAns.PaByte } else if ib_struct_scalar_fields(bp, a, st) { IbPtrAns.PaWord } else { IbPtrAns.PaAgg } }
      Some(wc) => { if byte { r = IbPtrAns.PaNoByte } }
    }
    ## A proof that met a run of slices marked the function (`fn_set_slice_run`), a mark no kept answer leaves.
    _spo_d[h] = if fn_slice_run(ib_b_f(bp)) { 0 } else { st.di + 1 }
    _spo_m[h] = bv.mod_s
    _spo_a[h] = ib_ptr_ans_code(r)
  }
  match ib_ptr_ans(_spo_a[h]) {
    PaNo => { false }
    PaNoByte => { fn_set_byte_param(ib_b_f(bp)); false }
    PaWord => { true }
    PaAgg => { fn_set_agg_field(ib_b_f(bp)); true }
    PaByte => { fn_set_byte_param(ib_b_f(bp)); true }
  }
}
ib_ptr_ans_code := fn(r : IbPtrAns) -> usize { match r { PaNo => { 0 }; PaNoByte => { 1 }; PaWord => { 2 }; PaAgg => { 3 }; PaByte => { 4 } } }
ib_ptr_ans := fn(c : usize) -> IbPtrAns {
  if c == 1 { return IbPtrAns.PaNoByte }
  if c == 2 { return IbPtrAns.PaWord }
  if c == 3 { return IbPtrAns.PaAgg }
  if c == 4 { return IbPtrAns.PaByte }
  IbPtrAns.PaNo
}
## Does the layout give every field of struct `st` a word of its own — field `i` at byte `8 * i`, and
## the struct a word per field? Asked of a struct with scalar fields only.
ib_struct_word_slots := fn(bp : ptr(mut IbB), in out a : rt::Arena, st : IbSt) -> bool {
  bv : IbB = deref(bp)
  d : Decl = deref(ib_decl_ptr(bv.decls, st.di))
  mut f := d.fields_head
  mut i : usize = 0
  loop {
    match f {
      Some(fq) => {
        fd := deref(ast::fld_p(fq))
        fp := lower_layout::field_byte_place(bv.decls, bv.src, st.s, st.n, fd.ns, fd.nl, a)
        if not fp.addressable or fp.off != i64(8 * i) { return false }
        i = i + 1
        f = fd.next
      }
      None => { break }
    }
  }
  i != 0 and st.size == 8 * i
}
## IR-39 (#1786): which scalars narrower than a word `ib_struct_image_why` admits at the level it checks:
## none (a nested struct), an unsigned one or a `bool` (a crossing parameter), or any (through a pointer).
IbNk := enum { NkNone, NkUnsigned, NkAny }
## Does `nk` admit a narrow scalar field of signedness `sg`?
ib_nk_admits := fn(nk : IbNk, sg : Sgn) -> bool {
  match nk {
    IbNk.NkNone => { false }
    IbNk.NkUnsigned => { not sgn_eq(sg, Sgn.SgS) }
    IbNk.NkAny => { true }
  }
}
## IR-39 (#1786): the cause `ib_struct_image_why` refuses a struct for: its image is not the WORD-tier
## one, a sub-word scalar sits where `IbNk` does not admit it, a niche-folded field is not one word, or an
## enum field holds an aggregate or folded component.
IbImgNo := enum { InImage, InNarrow, InFolded, InEnumAgg }
## IR-39 (#1786): is the WORD-tier image of struct `st` — the one `lower_layout::field_byte_place` and
## `field_words` give, which x86_64's legacy emitter reads and writes — the image the builder lays out?
## Field `i` must sit at byte `8 * w`, where `w` is the words of the fields before it, and the struct must
## be exactly its fields' words. A child is taken only in a kind proved against x86_64's legacy readers
## and writers (offset, size, word image; measured by `test/ir39_*.al`):
##   - a kernel scalar: one word. Narrower than a word only at the top level, as `nk` admits: never in
##     a nested struct, an unsigned one or a `bool` in a crossing parameter (see `ib_struct_word_why`),
##     any through a pointer (every write of it there is `ib_store_slot`'s canonical word);
##   - a niche-folded `Option(ptr(T))`: one pointer word (Types §6.2, Memory §4.2), the shape
##     `ib_folded_shape` admits; x86_64's legacy literal writes it since #1688's fix;
##   - a fixed array of 8-byte kernel scalars (`ib_arr_of`): a word per element;
##   - an enum the builder lays out (`ib_enum_named_in`: the tag word, then one word per scalar
##     component, every component written as its canonical word by `ib_store_comp`), whose components are
##     scalars — `1 + enum_inst_words` words, legacy x86_64's `field_words`;
##   - a struct whose own image passes this test with no sub-word scalar: `struct_words` words.
## Refused, by name: a sub-word scalar inside a nested aggregate, or a signed one at the top level of a
## crossing parameter (an IR-built literal stores it at its own width; #1792 is x86_64's legacy literal
## dropping an all-narrow child), and an enum whose payload holds an aggregate or a folded component.
## `pm` picks the parameter family of labels instead of the `deref` one.
ib_struct_image_why := fn(bp : ptr(mut IbB), in out a : rt::Arena, st : IbSt, nk : IbNk, pm : bool) -> Option(Construct) {
  bv : IbB = deref(bp)
  d : Decl = deref(ib_decl_ptr(bv.decls, st.di))
  mut f := d.fields_head
  mut w : usize = 0
  loop {
    match f {
      Some(fq) => {
        fd := deref(ast::fld_p(fq))
        fp := lower_layout::field_byte_place(bv.decls, bv.src, st.s, st.n, fd.ns, fd.nl, a)
        if not fp.addressable or fp.off != i64(8 * w) { return ib_image_no(pm, IbImgNo.InImage) }
        fks : IbSpan = ib_fld_span(bp, a, st, fq)
        ko : Option(IbKS) = ib_field_ks(bv.decls, bv.src, fks.s, fks.n)
        match ko {
          Some(k) => {
            if kty_bytes(k.ty) != 8 {
              if not ib_nk_admits(nk, k.sg) { return ib_image_no(pm, IbImgNo.InNarrow) }
            }
            w = w + 1
          }
          None => {
            ro : Option(IbArr) = ib_arr_of(bp, a, fd.ts, fd.tl, true)
            match ro {
              Some(r) => {
                if fd.wsize != r.n { return ib_image_no(pm, IbImgNo.InImage) }
                w = w + r.n
              }
              None => {
                ## A run of niche-folded cells is as many pointer words, as in the word prefix (`ib_prefix_at`).
                no : Option(u64) = ib_folded_arr_len(bp, a, fd.ts, fd.tl)
                match no {
                  Some(nn) => { w = w + usize(nn) }
                  None => {
                    ## An array of structs or enums: element `i` at word `i * stride / 8`, each one an image the
                    ## rule admits as a child.
                    mut cts : usize = fd.ts
                    mut ctl : usize = fd.tl
                    mut cn : usize = 1
                    gro : Option(IbAgArr) = ib_agarr_field_ty(bp, a, fd.ts, fd.tl, fd.wsize)
                    match gro { Some(gr) => { cts = gr.s; ctl = gr.sn; cn = gr.n }; None => {} }
                    mut cw : usize = 0
                    ## A view is its pair of words, over a run whose stride the legacy readers share.
                    if ib_view_fld_crosses(bp, a, cts, ctl) { cw = 2 } else {
                      co : Option(Construct) = ib_agg_child_why(bp, a, cts, ctl, pm, cw)
                      match co { Some(cc) => { return co }; None => {} }
                    }
                    w = w + cn * cw
                  }
                }
              }
            }
          }
        }
        f = fd.next
      }
      None => { break }
    }
  }
  if w == 0 or st.size != 8 * w { return ib_image_no(pm, IbImgNo.InImage) }
  Option(Construct).None
}
## IR-39 (#1786): a field of the aggregate type spelled `[ts, ts+tl)` — neither a kernel scalar nor a
## fixed array — as `ib_struct_image_why` admits it: a niche-folded `Option(ptr(T))` of one word, an enum
## of scalar components (`1 + enum_inst_words` words), or a struct whose own image passes with no
## sub-word scalar. Adds its words to `w`, or answers the cause (labelled by `pm`). Shared by the image
## rule and the word-prefix rule (`ib_prefix_field`), so the two prove a child the same way.
ib_agg_child_why := fn(bp : ptr(mut IbB), in out a : rt::Arena, ts : usize, tl : usize, pm : bool, in out w : usize) -> Option(Construct) {
  bv : IbB = deref(bp)
  fsp : IbSpan = ib_type_span_full(bv.src, ts, tl)
  if ib_member_elems(bv.decls, bv.src, a, fsp.s, fsp.n, false) { return ib_image_no(pm, IbImgNo.InImage) }
  so : Option(IbSt) = ib_agg_named(bp, a, fsp.s, fsp.n)
  match so {
    Some(sub) => {
      if ib_st_is_enum(bp, sub) {
        if ib_st_is_folded(bp, sub) {
          if sub.size != 8 { return ib_image_no(pm, IbImgNo.InFolded) }
        } else {
          if not ib_enum_scalar_comps(bp, a, sub) { return ib_image_no(pm, IbImgNo.InEnumAgg) }
          if sub.size != 8 * (1 + lower_layout::enum_inst_words(bv.decls, bv.src, fsp.s, fsp.n, a)) { return ib_image_no(pm, IbImgNo.InImage) }
        }
      } else {
        if ib_st_levered(bp, a, sub) { return ib_image_no(pm, IbImgNo.InImage) }
        co : Option(Construct) = ib_struct_image_why(bp, a, sub, IbNk.NkNone, pm)
        match co { Some(cc) => { return co }; None => {} }
      }
      if sub.size % 8 != 0 { return ib_image_no(pm, IbImgNo.InImage) }
      w = w + sub.size / 8
      return Option(Construct).None
    }
    None => {}
  }
  ib_image_no(pm, IbImgNo.InImage)
}
## The label of refusal `why`: the parameter family when `pm`, the `deref` one otherwise.
ib_image_no := fn(pm : bool, why : IbImgNo) -> Option(Construct) {
  if pm {
    match why {
      IbImgNo.InImage => { return Option(Construct).Some(Construct.CSigParamNestedField) }
      IbImgNo.InNarrow => { return Option(Construct).Some(Construct.CSigParamNestedNarrow) }
      IbImgNo.InFolded => { return Option(Construct).Some(Construct.CSigParamNestedFolded) }
      IbImgNo.InEnumAgg => { return Option(Construct).Some(Construct.CSigParamNestedEnumAgg) }
    }
  }
  match why {
    IbImgNo.InImage => { Option(Construct).Some(Construct.EDerefNested) }
    IbImgNo.InNarrow => { Option(Construct).Some(Construct.EDerefNestedNarrow) }
    IbImgNo.InFolded => { Option(Construct).Some(Construct.EDerefNestedFolded) }
    IbImgNo.InEnumAgg => { Option(Construct).Some(Construct.EDerefNestedEnumAgg) }
  }
}
## Is every payload component of enum `st` a kernel scalar (`ib_variant_comp`), at the fixed word place
## `ib_comp_fld` gives it — no aggregate and no folded component?
ib_enum_scalar_comps := fn(bp : ptr(mut IbB), in out a : rt::Arena, st : IbSt) -> bool {
  bv : IbB = deref(bp)
  d : Decl = deref(ib_decl_ptr(bv.decls, st.di))
  mut f := d.fields_head
  loop {
    match f {
      Some(fq) => {
        fd := deref(ast::fld_p(fq))
        mut i : usize = 0
        while i < fd.arity {
          ko : Option(IbKS) = ib_variant_comp(bp, a, st, fq, i)
          match ko { Some(k) => {}; None => { return false } }
          i = i + 1
        }
        f = fd.next
      }
      None => { break }
    }
  }
  true
}
## Store `v` at field place `fd` of a struct reached through a pointer (`ib_struct_ptr_why`): a narrow
## field as the canonical WORD its slot is, sign-extended if signed (`ib_store_comp`'s rule, #1726),
## and a `bool` as a zeroed word with its low byte set (the four targets are little-endian), because
## the legacy readers load the slot whole. Any other field is stored at its own width.
ib_store_slot := fn(bp : ptr(mut IbB), in out a : rt::Arena, base : Opnd, fd : IbFld, v : VRegId) {
  if kty_is_narrow(fd.ty) and not fd.be {
    w := ib_ext_to(bp, a, v, IbKS(ty = Kty.KI64, sg = fd.sg))
    ib_store_at(bp, a, base, IbFld(off = fd.off, ty = Kty.KI64, sg = fd.sg, be = false), w)
    return
  }
  if kty_is_bool(fd.ty) and not fd.be {
    z := ib_konst(bp, a, IbKS(ty = Kty.KI64, sg = Sgn.SgU), 0)
    ib_store_at(bp, a, base, IbFld(off = fd.off, ty = Kty.KI64, sg = Sgn.SgU, be = false), z)
  }
  ib_store_at(bp, a, base, fd, v)
}

## `s.f = v` / `p.f = v` (FieldAssign): a `store` at the field's place, the value at its declared type.
ib_bs_field_assign := fn(bp : ptr(mut IbB), in out a : rt::Arena, h : ptr(mut Stmt), bns : usize, bnl : usize, fns : usize, fnl : usize, fv : ptr(Expr)) {
  if ib_bs_view_word_store(bp, a, h, bns, bnl, fns, fnl, fv) { return }
  plo : Option(IbPlace) = ib_place_name(bp, a, bns, bnl)
  match plo {
    Some(pl) => {}
    None => { if ib_bs_prefix_store(bp, a, bns, bnl, fns, fnl, fv) { return } }
  }
  ib_bs_store_field(bp, a, h, plo, fns, fnl, fv)
}
## `q.len = v` / `q.ptr = v` of a view local: a store of that word of its own pair (Types §7), the value at
## the word's type. Answers whether the name is a view (built, or refused at the statement).
ib_bs_view_word_store := fn(bp : ptr(mut IbB), in out a : rt::Arena, h : ptr(mut Stmt), bns : usize, bnl : usize, fns : usize, fnl : usize, fv : ptr(Expr)) -> bool {
  if ib_names_global(bp, bns, bnl) { return false }
  mut fr : FrameId = FrameId(0)
  mut wide := true
  bd : IbBind = ib_lookup(bp, bns, bnl)
  match bd {
    BdView(wf, wes, wen) => {
      fr = wf
      wide = false
      if wen != 0 {
        elo : Option(IbVEl) = ib_view_elem(bp, a, wes, wen)
        match elo { Some(el) => { ib_cross_view(bp, el); wide = ib_view_agreed(el) }; None => {} }
      }
    }
    BdStr(sf) => { fr = sf }
    BdVal(v, vts, vtn) => { return false }
    BdAgg(af, sd, ts, tn) => { return false }
    BdMem(mf, mns) => { return false }
    BdMemRef(mrv, mrn) => { return false }
    BdArr(xf, ats, atn) => { return false }
    BdArrI(yf, xn, xes, xen) => { return false }
    BdArrRef(qv, qn, qes, qel) => { return false }
    BdRef(rv, rsd, rts, rtn) => { return false }
    BdNone => { return false }
  }
  fnm := str_at((ib_b_src(bp) + fns), fnl)
  mut fld := ib_view_len_fld()
  if fnm == "ptr" { fld = ib_view_ptr_fld() } else { if fnm != "len" { ib_refuse_stmt(bp, h, NyWhy.NwOutside); return true } }
  ## A narrow run's pointer stays with the emitter that laid the run out (`ib_bx_view_field`).
  if fnm == "ptr" and not wide { ib_refuse_stmt(bp, h, NyWhy.NwOutside); return true }
  vo : Option(VRegId) = ib_value_ctx(bp, a, fv, IbKS(ty = fld.ty, sg = fld.sg))
  match vo { Some(v) => { ib_store_field(bp, a, fr, fld, v) }; None => {} }
  true
}
## Epic #1992: `p.f = v` through a pointer NAME to a struct not laid out whole (`ib_place_name` took no
## place), when `f` is in the struct's WORD PREFIX (`ib_prefix_field`) — the store half of #1863 (a).
## The value is built at the field's type, then stored as the field's whole word (`ib_store_slot`: the
## prefix gives each field a word of its own, which the legacy readers load whole). Like the read, it
## is proved against x86_64's legacy layout only, so the function is marked `fn_agg_field`. Answers
## whether it handled the statement (built, or refused while building the value).
ib_bs_prefix_store := fn(bp : ptr(mut IbB), in out a : rt::Arena, bns : usize, bnl : usize, fns : usize, fnl : usize, fv : ptr(Expr)) -> bool {
  pao : Option(IbPtrAt) = ib_ptr_name_at(bp, bns, bnl)
  match pao {
    Some(pa) => {
      fo : Option(IbFld) = ib_prefix_field(bp, a, pa.s, pa.n, fns, fnl)
      match fo {
        Some(fld) => {
          fn_set_agg_field(ib_b_f(bp))
          vo : Option(VRegId) = ib_value_ctx(bp, a, fv, IbKS(ty = fld.ty, sg = fld.sg))
          match vo { Some(v) => { ib_store_slot(bp, a, o_vreg(pa.v), fld, v) }; None => {} }
          return true
        }
        None => {}
      }
      ## An aggregate field of the prefix: the value built in its own object (it may read the field), then
      ## copied into its place.
      apo : Option(IbPlace) = ib_prefix_agg(bp, a, bns, bnl, fns, fnl)
      match apo {
        Some(apl) => {
          asto : Option(IbSt) = ib_agg_bound(bp, a, apl.di, apl.s, apl.n)
          match asto {
            Some(st) => {
              oo : Option(IbObj) = ib_agg(bp, a, fv, st)
              match oo { Some(o) => { ib_copy_to_place(bp, a, apl, o.fr, st.size) }; None => {} }
              return true
            }
            None => {}
          }
        }
        None => {}
      }
    }
    None => {}
  }
  false
}
## `<place>.f = v` (FieldPathAssign) where the place is `deref(p)` or a name; deeper paths are outside.
ib_bs_field_path_assign := fn(bp : ptr(mut IbB), in out a : rt::Arena, h : ptr(mut Stmt), pl : ptr(Expr), pv : ptr(Expr)) {
  match deref(pl) {
    Expr::Field(b, fs, fl) => {
      ## `xs[i].inner.f = v` (the parser records `xs[i].f = v` as `IndexFieldAssign`): the place first, each
      ## index checked at its own site, then the value (Memory §1.6 "Store", OP-13). Not through a view.
      if ib_place_in_view(bp, a, b) { ib_refuse_stmt(bp, h, NyWhy.NwOutside); return }
      plo : Option(IbPlace) = ib_place_of(bp, a, b)
      match plo {
        Some(pl) => {}
        None => { if ib_b_failed(bp) or ib_bs_deref_prefix_store(bp, a, h, b, fs, fl, pv) { return } }
      }
      ib_bs_store_field(bp, a, h, plo, fs, fl, pv)
      return
    }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit
      | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try
      | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast
      | Expr::Loop => {}
  }
  ib_refuse_stmt(bp, h, NyWhy.NwOutside)
}
## `deref(pe).f = v` when no place reaches the pointee whole: the `ib_bs_prefix_store` rule for a pointer
## expression, whose pointee is `ib_deref_pointee_of`. The pointer is evaluated first, once, then the
## value, as through a place. Answers whether it handled the statement.
ib_bs_deref_prefix_store := fn(bp : ptr(mut IbB), in out a : rt::Arena, h : ptr(mut Stmt), b : ptr(Expr), fs : usize, fl : usize, fv : ptr(Expr)) -> bool {
  match deref(b) {
    Expr::Deref(pe) => {
      po : Option(IbSpan) = ib_deref_pointee_of(bp, a, b, pe)
      match po {
        Some(ps) => {
          fo : Option(IbFld) = ib_prefix_field(bp, a, ps.s, ps.n, fs, fl)
          match fo {
            Some(fld) => {
              pvo : Option(VRegId) = ib_deref_assign_ptr(bp, a, h, pe)
              match pvo {
                Some(pv) => {
                  fn_set_agg_field(ib_b_f(bp))
                  vo : Option(VRegId) = ib_value_ctx(bp, a, fv, IbKS(ty = fld.ty, sg = fld.sg))
                  match vo { Some(v) => { ib_store_slot(bp, a, o_vreg(pv), fld, v) }; None => {} }
                }
                None => {}
              }
              return true
            }
            None => {}
          }
        }
        None => {}
      }
    }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit | Expr::Field
      | Expr::EnumLit | Expr::AddrOf | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try
      | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast
      | Expr::Loop => {}
  }
  false
}
ib_bs_store_field := fn(bp : ptr(mut IbB), in out a : rt::Arena, h : ptr(mut Stmt), plo : Option(IbPlace), fs : usize, fl : usize, fv : ptr(Expr)) {
  match plo {
    Some(pl) => {
      sto : Option(IbSt) = ib_place_st(bp, a, pl)
      match sto {
        Some(st) => {
          if not ib_union_store_ok(bp, a, st, fs, fl) { ib_refuse_stmt(bp, h, NyWhy.NwOutside); return }
          flo : Option(IbFld) = ib_field(bp, a, st, fs, fl)
          match flo {
            Some(fld) => {
              vo : Option(VRegId) = ib_value_ctx(bp, a, fv, IbKS(ty = fld.ty, sg = fld.sg))
              ## IR-37: through a pointer, a narrow field is written as its whole word (`ib_store_slot`).
              match vo {
                Some(v) => {
                  pb := ib_place_base(pl)
                  ## A field that shares its word with its neighbours (Types §6.1) is written at its own width: in
                  ## a struct whose layout does not give every field a word of its own.
                  own := opndk_is_frame(pl.bk) or (ib_st_levered(bp, a, st) and not ib_struct_word_slots(bp, a, st))
                  if own { ib_store_at(bp, a, pb, ib_fld_plus(fld, pl.off), v) } else { ib_store_slot(bp, a, pb, ib_fld_plus(fld, pl.off), v) }
                }
                None => {}
              }
              return
            }
            None => {}
          }
          ## A view field before a struct one: `Slice(T)` is the library's struct too.
          if ib_bs_view_fld_store(bp, a, pl, st, fs, fl, fv) { return }
          ## Slice 3n: `o.inner = v` — the value built in its own object first (it may read `o`, #909),
          ## then copied into the sub-object's place.
          sbo : Option(IbSub) = ib_field_agg(bp, a, st, fs, fl)
          match sbo {
            Some(sb) => {
              sst := ib_sub_st(sb)
              oo : Option(IbObj) = ib_agg(bp, a, fv, sst)
              match oo {
                Some(o) => {
                  dpl := IbPlace(bk = pl.bk, bv = pl.bv, di = sb.di, s = sb.s, n = sb.n, off = pl.off + sb.off)
                  dst := ib_place_addr(bp, a, dpl)
                  osrc := o_frame(o.fr)
                  mut it := inst0(Op.OpCopy)
                  set_a(it, dst)
                  set_b(it, osrc)
                  it.n = sst.size
                  k := emit(ib_b_f(bp), a, it)
                }
                None => {}
              }
              return
            }
            None => {}
          }
          ## #1819: `s.arr = v`, an array field of a local — the value in memory of its own first (it may
          ## read `s`), then copied into the field's place.
          if opndk_is_frame(pl.bk) {
            afo : Option(IbArrAt) = ib_arr_field(bp, a, ib_place_base(pl), st, fs, fl)
            match afo { Some(ap0) => { ib_bs_arr_field(bp, a, ap0, pl.off, fv); return }; None => {} }
          }
          if ib_bs_agarr_field_store(bp, a, pl, st, fs, fl, fv) { return }
        }
        None => {}
      }
    }
    None => {}
  }
  if not ib_b_failed(bp) { ib_refuse_stmt(bp, h, NyWhy.NwOutside) }
}
ib_bs_arr_field := fn(bp : ptr(mut IbB), in out a : rt::Arena, ap0 : IbArrAt, off : usize, fv : ptr(Expr)) {
  dst := IbArrAt(bk = ap0.bk, bv = ap0.bv, off = ByteOff(usize(ap0.off) + off), n = ap0.n, ty = ap0.ty, sg = ap0.sg, stride = ap0.stride)
  r : IbArr = ib_arr_layout(dst)
  so : Option(IbArrAt) = ib_arr_value(bp, a, fv, r)
  match so {
    Some(sp) => {
      os := ib_arr_src(bp, a, sp)
      od := ib_arr_src(bp, a, dst)
      mut it := inst0(Op.OpCopy)
      set_a(it, od)
      set_b(it, os)
      it.n = ib_arr_bytes(r)
      i := emit(ib_b_f(bp), a, it)
    }
    None => {}
  }
}
## `s.f`, `p.f`, `deref(p).f`: a `load` at the field's place, at its declared type, which must be sema's
## record of the read (#765: the field's signedness is the value's from here on).
ib_bx_field := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), b : ptr(Expr), fs : usize, fl : usize) -> Option(VRegId) {
  ## `xs.len` / `r.u.len` of an array the builder lays out is its comptime length `N` (Types §6.4,
  ## slice 3c). x86_64 answers 0 for the field form (#936); the IR answers the spec's value, as it does
  ## for #909.
  vwo : Option(IbView) = ib_view_place(bp, a, b)
  match vwo { Some(vw) => { return ib_bx_view_field(bp, a, e, vw, fs, fl) }; None => {} }
  ## #2001: `r.name.len`, `xs[i].v.len` of a view field or element of any element type: the pair copied
  ## out, then its word. So is `NAME.len` of a `str` module constant (#2457).
  so : Option(ptr(Expr)) = ib_const_str(bp, b)
  mut own := false
  match so { Some(sl) => { own = true }; None => { own = ib_is_step(b) and ib_is_view_expr(bp, a, b) } }
  if own {
    wo : Option(IbVObj) = ib_view_value(bp, a, b, Option(IbVEl).None)
    match wo { Some(w) => { return ib_bx_view_field(bp, a, e, ib_view_at(w.fr, ib_vobj_el(w)), fs, fl) }; None => { return Option(VRegId).None } }
  }
  apo : Option(IbArrAt) = ib_arr_place(bp, a, b)
  match apo {
    Some(ap) => {
      if fl == 3 and str_at((ib_b_src(bp) + fs), 3) == "len" { return ib_bx_arr_len(bp, a, e, ap) }
      return ib_no(bp, e, NyWhy.NwOutside)
    }
    None => {}
  }
  ## #1705: `xs.len` of an aggregate-element array local, its comptime `N` too.
  gpo : Option(IbAgAt) = ib_agarr_place(bp, a, b)
  match gpo {
    Some(gp) => {
      if fl == 3 and str_at((ib_b_src(bp) + fs), 3) == "len" {
        k := ib_ty(bp, e)?
        if not kty_is_int(k.ty) { return ib_no(bp, e, NyWhy.NwDisagree) }
        d := ib_konst(bp, a, k, i64(gp.n))
        return Option(VRegId).Some(d)
      }
      return ib_no(bp, e, NyWhy.NwOutside)
    }
    None => {}
  }
  ## A number field of a constant struct: its literal.
  mut ck : IbKS = IbKS(ty = Kty.KNone, sg = Sgn.SgNone)
  cko : Option(IbKS) = ib_vty_ks(sty_get_cur(e))
  match cko { Some(k0) => { ck = k0 }; None => {} }
  cno : Option(i64) = ib_const_num_field(bp, b, fs, fl, ck)
  match cno { Some(cn) => { cd := ib_konst(bp, a, ck, ib_canon(cn, ck)); return Option(VRegId).Some(cd) }; None => {} }
  plo : Option(IbPlace) = ib_place_of(bp, a, b)
  match plo {
    Some(pl) => {
      sto : Option(IbSt) = ib_place_st(bp, a, pl)
      match sto {
        Some(st) => {
          fo : Option(IbFld) = ib_field(bp, a, st, fs, fl)
          match fo {
            Some(fld) => {
              k := ib_ty(bp, e)?
              fk := IbKS(ty = fld.ty, sg = fld.sg)
              if not ib_ks_eq(k, fk) {
                ## Same width, sign only: load at the field's type, then re-sign.
                if not (kty_eq(k.ty, fk.ty) and kty_is_int(k.ty)) { return ib_no(bp, e, NyWhy.NwDisagree) }
              }
              pb := ib_place_base(pl)
              mut lv := ib_load_at(bp, a, pb, ib_fld_plus(fld, pl.off))
              if not ib_ks_eq(k, fk) { lv = ib_ext_to(bp, a, lv, k) }
              return Option(VRegId).Some(lv)
            }
            None => {}
          }
        }
        None => {}
      }
      return ib_no(bp, e, NyWhy.NwOutside)
    }
    None => {}
  }
  ib_bx_ptr_field(bp, a, e, b, fs, fl)
}

## A pointer the builder holds in a vreg, and the span of the type it points at.
IbPtrAt := struct { v : VRegId, s : usize, n : usize }
## The pointer NAME `[s, s+n)`, a local or parameter declared `ptr(T)`, and its `T`.
ib_ptr_name_at := fn(bp : ptr(mut IbB), s : usize, n : usize) -> Option(IbPtrAt) {
  if ib_names_global(bp, s, n) { return Option(IbPtrAt).None }
  bd : IbBind = ib_lookup(bp, s, n)
  match bd {
    BdVal(v, vts, vtn) => {
      if not kty_is_ptr(vreg_ty(ib_b_f(bp), usize(v))) { return Option(IbPtrAt).None }
      po : Option(IbSpan) = ib_pointee(bp, vts, vtn)
      match po { Some(ps) => { return Option(IbPtrAt).Some(IbPtrAt(v = v, s = ps.s, n = ps.n)) }; None => {} }
    }
    BdAgg(fr, sd, ts, tn) => {}
    BdMem(mf, mns) => {}
    BdMemRef(mrv, mrn) => {}
    BdArr(af, ats, atn) => {}
    BdArrI(xf, xn, xes, xen) => {}
    BdArrRef(qv, qn, qes, qel) => {}
    BdRef(rv, rsd, rts, rtn) => {}
    BdView(wf, wes, wen) => {}
    BdStr(sf) => {}
    BdNone => {}
  }
  Option(IbPtrAt).None
}
## #1863: `p.f`, `deref(p).f` and `deref(g(…)).f` — a scalar field of a struct behind a pointer, where
## `ib_place_of` took no place. Two causes are lifted:
##   (a) the struct is not laid out whole through a pointer (`ib_struct_named` or `ib_struct_ptr_why`
##       refuses it: an array of non-word elements, an unproven aggregate child), but the field is in
##       its WORD PREFIX (`ib_prefix_field`);
##   (c) the pointer is the result of a direct call whose declared result is `ptr(S)`: the call is
##       built once, then the field is read under the same rules as through a pointer name.
## The prefix rule is proved against x86_64's legacy layout (`lower_layout::field_byte_place`), as
## IR-39's image is, so the function is marked `fn_agg_field` and the twins keep it legacy.
ib_bx_ptr_field := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), b : ptr(Expr), fs : usize, fl : usize) -> Option(VRegId) {
  mut pa : IbPtrAt = IbPtrAt(v = VRegId(0), s = 0, n = 0)
  mut have : bool = false
  ## The two arms' locals have distinct names: same-named locals of different `Option(struct)` types in
  ## sibling scopes are miscompiled (#1886, seed-forms row `sibling_option_locals`).
  match deref(b) {
    Expr::Var(s, n) => {
      npo : Option(IbPtrAt) = ib_ptr_name_at(bp, s, n)
      match npo { Some(p) => { pa = p; have = true }; None => {} }
    }
    Expr::Deref(pe) => {
      ## The pointee as `deref` reads it whole (#1723, #1725): spelled by a pointer name's or a concrete
      ## callee's declaration, or recorded by sema; a foreign callee's unproven pointee is `None`. The
      ## pointer is built once, after the pointee is known.
      dpo : Option(IbSpan) = ib_deref_pointee_of(bp, a, b, pe)
      match dpo {
        Some(ps) => {
          pv := ib_bx(bp, a, pe)?
          if not kty_is_ptr(vreg_ty(ib_b_f(bp), usize(pv))) { return ib_no(bp, e, NyWhy.NwDisagree) }
          pa = IbPtrAt(v = pv, s = ps.s, n = ps.n)
          have = true
        }
        None => {}
      }
    }
    Expr::Num | Expr::BoolLit | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit | Expr::Field
      | Expr::EnumLit | Expr::AddrOf | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try
      | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast
      | Expr::Loop => {}
  }
  if not have { return ib_no(bp, e, NyWhy.NwOutside) }
  mut fo : Option(IbFld) = Option(IbFld).None
  sto : Option(IbSt) = ib_struct_named(bp, a, pa.s, pa.n)
  match sto {
    Some(st) => { if ib_struct_ptr_ok(bp, a, st) { fo = ib_field(bp, a, st, fs, fl) } }
    None => {}
  }
  mut whole : bool = false
  match fo { Some(f0) => { whole = true }; None => {} }
  if not whole {
    fo = ib_prefix_field(bp, a, pa.s, pa.n, fs, fl)
    match fo { Some(f1) => { fn_set_agg_field(ib_b_f(bp)) }; None => {} }
  }
  match fo {
    Some(fld) => {
      k := ib_ty(bp, e)?
      fk := IbKS(ty = fld.ty, sg = fld.sg)
      if not ib_ks_eq(k, fk) {
        if not (kty_eq(k.ty, fk.ty) and kty_is_int(k.ty)) { return ib_no(bp, e, NyWhy.NwDisagree) }
      }
      opv := o_vreg(pa.v)
      mut lv := ib_load_at(bp, a, opv, fld)
      if not ib_ks_eq(k, fk) { lv = ib_ext_to(bp, a, lv, k) }
      return Option(VRegId).Some(lv)
    }
    None => {}
  }
  ib_no(bp, e, NyWhy.NwOutside)
}
## #1863 (a): scalar field `[fs, fs+fl)` of the struct named `[s, s+n)` behind a pointer, by the WORD
## PREFIX rule. The struct need not be laid out whole: the field must come before every child whose
## layout the builder has not proved. Each field up to and including it is a one-word kernel scalar
## (or a brand or alias over one, not an `f32`: `ib_field_ks`), a fixed array of 8-byte kernel scalars
## (`ib_arr_of`) or — before it, epic #1992 — an array of niche-folded `Option(ptr(T))`
## (`ib_folded_arr_len`) or an aggregate child IR-39's image rule proves (`ib_agg_child_why`), carries no
## layout attribute, and sits at byte `8 * w`, `w` the words before it, in
## `lower_layout::field_byte_place` — the place x86_64's legacy
## emitter reads and writes (`ib_struct_image_why`). Such a field has that offset whatever the children
## after it turn out to be (Types §6.1: declaration order). A levered (`@packed`, BYTE-tier), `@align`
## or generic struct is refused. A narrow field is read at its own width at the start of its word, as
## through any pointer (`ib_struct_ptr_why`, IR-37).
ib_prefix_field := fn(bp : ptr(mut IbB), in out a : rt::Arena, s : usize, n : usize, fs : usize, fl : usize) -> Option(IbFld) {
  bv : IbB = deref(bp)
  xo : Option(IbPfx) = ib_prefix_at(bp, a, s, n, fs, fl)
  match xo {
    Some(x) => {
      ko : Option(IbKS) = ib_field_ks(bv.decls, bv.src, x.ts, x.tl)
      match ko {
        Some(k) => { if x.ws == 1 { return Option(IbFld).Some(IbFld(off = ByteOff(8 * x.w), ty = k.ty, sg = k.sg, be = false)) } }
        None => {}
      }
    }
    None => {}
  }
  Option(IbFld).None
}
## A fixed-array field `[fs, fs+fl)` of 8-byte kernel scalars in the word prefix (above) of the struct
## named `[s, s+n)`, reached through the pointer `v`: element `i` at byte `8 * (w + i)`. The function is
## marked `fn_agg_field`, as for a scalar field of the prefix.
ib_prefix_arr := fn(bp : ptr(mut IbB), in out a : rt::Arena, v : VRegId, s : usize, n : usize, fs : usize, fl : usize) -> Option(IbArrAt) {
  xo : Option(IbPfx) = ib_prefix_at(bp, a, s, n, fs, fl)
  match xo {
    Some(x) => {
      ro : Option(IbArr) = ib_arr_of(bp, a, x.ts, x.tl, true)
      match ro {
        Some(r) => {
          if x.ws == r.n {
            fn_set_agg_field(ib_b_f(bp))
            return Option(IbArrAt).Some(ib_arr_at_base(o_vreg(v), ByteOff(8 * x.w), r))
          }
        }
        None => {}
      }
    }
    None => {}
  }
  Option(IbArrAt).None
}
## The place of an aggregate field `[fs, fs+fl)` in the word prefix (above) of the struct the pointer name
## `[s, s+n)` points at, when the image rule proves the field itself (`ib_agg_child_why`): a niche-folded
## `Option(ptr(T))`, an enum of scalar components, a word-image struct. Emits nothing; the function is
## marked `fn_agg_field`, as for a scalar field of the prefix.
ib_prefix_agg := fn(bp : ptr(mut IbB), in out a : rt::Arena, s : usize, n : usize, fs : usize, fl : usize) -> Option(IbPlace) {
  if n == 0 { return Option(IbPlace).None }
  pao : Option(IbPtrAt) = ib_ptr_name_at(bp, s, n)
  match pao {
    Some(pa) => {
      xo : Option(IbPfx) = ib_prefix_at(bp, a, pa.s, pa.n, fs, fl)
      match xo {
        Some(x) => {
          mut w : usize = 0
          co : Option(Construct) = ib_agg_child_why(bp, a, x.ts, x.tl, false, w)
          match co { Some(cc) => { return Option(IbPlace).None }; None => {} }
          fsp : IbSpan = ib_type_span_full(ib_b_src(bp), x.ts, x.tl)
          so : Option(IbSt) = ib_agg_named(bp, a, fsp.s, fsp.n)
          match so {
            Some(st) => {
              fn_set_agg_field(ib_b_f(bp))
              return Option(IbPlace).Some(IbPlace(bk = OpndK.OkVReg, bv = i64(usize(pa.v)), di = st.di, s = st.s, n = st.n, off = 8 * x.w))
            }
            None => {}
          }
        }
        None => {}
      }
    }
    None => {}
  }
  Option(IbPlace).None
}
## A field of a struct's word prefix: the words before it, its declared type span, and its word count as
## the parser recorded it.
IbPfx := struct { w : usize, ts : usize, tl : usize, ws : usize }
## The walk of the word-prefix rule: field `[fs, fs+fl)` when every field before it is proved and it sits
## at the word they leave. What the field itself is, the caller checks.
ib_prefix_at := fn(bp : ptr(mut IbB), in out a : rt::Arena, s : usize, n : usize, fs : usize, fl : usize) -> Option(IbPfx) {
  bv : IbB = deref(bp)
  sdi := lower_layout::struct_decl_of(bv.decls, bv.src, s, n)
  if sdi < 0 { return Option(IbPfx).None }
  d : Decl = deref(ib_decl_ptr(bv.decls, usize(sdi)))
  if d.is_generic { return Option(IbPfx).None }
  lk := lower_layout::layout_kind(bv.decls, bv.src, s, n, a)
  if lower_layout::layout_kind_is_packed(lk) or lower_layout::layout_kind_is_byte(lk) { return Option(IbPfx).None }
  if lower_layout::struct_align_attr(bv.decls, bv.src, s, n) >= 1 { return Option(IbPfx).None }
  mut f := d.fields_head
  mut w : usize = 0
  loop {
    match f {
      Some(fq) => {
        fd := deref(ast::fld_p(fq))
        if lower_layout::field_align_attr(bv.src, fd.ns) >= 0 or lower_layout::field_offset_attr(bv.src, fd.ns) >= 0
          or lower_layout::field_endian_attr(bv.src, fd.ns) >= 0 { return Option(IbPfx).None }
        fp := lower_layout::field_byte_place(bv.decls, bv.src, s, n, fd.ns, fd.nl, a)
        if not fp.addressable or fp.off != i64(8 * w) { return Option(IbPfx).None }
        if fd.nl == fl and streq(bv.src, fd.ns, fd.nl, fs, fl) {
          return Option(IbPfx).Some(IbPfx(w = w, ts = fd.ts, tl = fd.tl, ws = fd.wsize))
        }
        ko : Option(IbKS) = ib_field_ks(bv.decls, bv.src, fd.ts, fd.tl)
        match ko {
          Some(k) => {
            if fd.wsize != 1 { return Option(IbPfx).None }
            w = w + 1
          }
          None => {
            ro : Option(IbArr) = ib_arr_of(bp, a, fd.ts, fd.tl, true)
            match ro {
              Some(r) => {
                if fd.wsize != r.n { return Option(IbPfx).None }
                w = w + r.n
              }
              ## An aggregate child the image rule proves (a niche-folded `Option(ptr(T))`, an enum of
              ## scalar components, a word-image struct): its words, and the next field's `8 * w` check
              ## holds the count against `field_byte_place`.
              ## Or an array of niche-folded `Option(ptr(T))`, one pointer word per element.
              None => {
                no : Option(u64) = ib_folded_arr_len(bp, a, fd.ts, fd.tl)
                match no {
                  ## Not held by `wsize`: the parser records 0 ("evaluate at layout") for an element type
                  ## longer than one token. The next field's `8 * w` check holds the count instead.
                  Some(nn) => { w = w + usize(nn) }
                  None => {
                    co : Option(Construct) = ib_agg_child_why(bp, a, fd.ts, fd.tl, false, w)
                    match co { Some(cc) => { return Option(IbPfx).None }; None => {} }
                  }
                }
              }
            }
          }
        }
        f = fd.next
      }
      None => { break }
    }
  }
  Option(IbPfx).None
}
## The kernel type of a declared field type: a scalar name, or a brand or alias over one (`ib_type_ks`;
## `rt::WTab := brand(usize)` is one word).
ib_field_ks := fn(decls : ptr(rt::Vec), src : ptr(u8), ts : usize, tl : usize) -> Option(IbKS) {
  ## A scalar name answers at once; only another name pays for the declaration scans below.
  ko : Option(IbKS) = ib_name_ks(src, ts, tl)
  match ko { Some(k) => { return ko }; None => {} }
  ib_type_ks(decls, src, ts, tl)
}
## The `N` of an array FIELD `[Option(ptr(T)); N]` whose element is niche-folded to one pointer word
## (Types §6.2, Memory §4.2): `N` words. Only stepped over, never indexed, so the word count is all the
## prefix rule needs, and the next field's `field_byte_place` check holds it.
ib_folded_arr_len := fn(bp : ptr(mut IbB), in out a : rt::Arena, ts : usize, tn : usize) -> Option(u64) {
  bv : IbB = deref(bp)
  if tn == 0 { return Option(u64).None }
  if lower_layout::array_type_has_array_element(bv.src, ts, tn) { return Option(u64).None }
  es := lower_layout::arr_field_elem_span(bv.src, ts, tn)
  if es.n == 0 { return Option(u64).None }
  esp : IbSpan = ib_type_span_full(bv.src, es.s, es.n)
  so : Option(IbSt) = ib_agg_named(bp, a, esp.s, esp.n)
  match so {
    Some(sub) => {
      if not ib_st_is_enum(bp, sub) or not ib_st_is_folded(bp, sub) or sub.size != 8 { return Option(u64).None }
    }
    None => { return Option(u64).None }
  }
  no : Option(u64) = lower_layout::arr_type_lit_len(bv.src, ts, tn)
  match no { Some(x) => { if x == 0 { return Option(u64).None } }; None => {} }
  no
}

## `T[i]` of a module-global fixed array whose cells the target's data emitter already lays out as a
## run of one-word cells (`lower_layout::global_word_array_cells`): `addr @G` + a `load T` at `i * 8`.
## Slice 3c (`docs/ir-slice-3.md` §1 item 3), and the reason it is the element signedness of #707:
## the element's kernel type and signedness come from sema's record of THIS node (`ib_ty(e)`, D6), so
## `U[0] < U[1]` over `[u64; 2]` compares UNSIGNED — the legacy emitters answered it signed because
## their shape scan sees an index over a global and has no annotation to read there.
##
## The narrowness is the proof, not caution:
##  • the base must be a global whose initializer is ALL integer literals — that is exactly the shape
##    `emit_a64_global_cells` writes as `.quad v0 .quad v1 …`, so the stride is 8 by construction of
##    the emitter and NOT by the declared element width (`[u32; 3]` also emits three `.quad`s, measured;
##    taking `layout_elem_stride_bytes` here would read byte 4 of an 8-byte cell — Q4's disagreement);
##  • the element's recorded width must be 8, so the load's own width equals the cell's width;
##  • a literal index must be inside the cell count, so nothing is read out of the run and no bounds trap
##    is invented; a runtime index is checked by `bound i, N` first (#1865, docs/ir-slice-3.md §1 item 3).
## Anything else answers `NotYet` and the function falls back to its target's legacy emitter (D7).
## wasm selects it too: `addr @G` is the linear-memory base its legacy data emitter gave `G`
## (`agg_global_base`, handed to the selector by `wat.al`), where the same run lies one word per cell.
ib_bx_index_global := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), b : ptr(Expr), ix : ptr(Expr)) -> Option(VRegId) {
  gd : Option(u64) = ib_global_cells_decl(bp, b)
  mut di : usize = 0
  mut ok := false
  match gd { Some(x) => { di = usize(x); ok = true } None => {} }
  if not ok { return ib_no(bp, e, NyWhy.NwOutside) }
  d : Decl = deref(ib_decl_ptr(ib_b_decls(bp), di))
  cells := lower_layout::global_word_array_cells(d)
  io : Option(i64) = ib_num_value(ix)
  mut iv : i64 = 0
  mut iok := false
  match io { Some(v) => { iv = v; iok = true } None => {} }
  ## A literal index INSIDE the run: nothing is read out of it, so no `bound` is owed (§1 item 3) and no
  ## out-of-bounds address can be formed. A literal outside it is refused (x86_64 owns that case, as for
  ## an array local, `ib_index_below`).
  if iok and (iv < 0 or iv >= cells) { return ib_no(bp, e, NyWhy.NwOutside) }
  k := ib_ty(bp, e)?
  ## An 8-byte scalar element: the cell is one word, so the load's width must be it. Or a `bool`, whose cell
  ## holds the whole word 0 or 1: its low byte (every target is little-endian).
  if not ib_ks_word(k) and not kty_is_bool(k.ty) { return ib_no(bp, e, NyWhy.NwOutside) }
  ## The declared element type must agree with sema's record of this node — the same check
  ## `ib_bx_field` makes against the field's declared type.
  ek : Option(IbKS) = ib_global_cell_ks(bp, d)
  mut dk : IbKS = IbKS(ty = Kty.KNone, sg = Sgn.SgNone)
  mut eok := false
  match ek { Some(x) => { dk = x; eok = true } None => {} }
  if not eok { return ib_no(bp, e, NyWhy.NwOutside) }
  if not ib_ks_eq(k, dk) {
    if not (kty_eq(k.ty, dk.ty) and kty_is_int(k.ty)) { return ib_no(bp, e, NyWhy.NwDisagree) }
  }
  if not iok {
    ## #1865: a runtime index — §1 item 3's `bound`. The index is evaluated first (an unsigned value,
    ## `ib_index`), then checked against the run's `cells` in a checked scope (Types §6.4, CG-13: the
    ## built-in index guard; omitted inside `unchecked`) before any address is formed, then `gep`'d at
    ## the cell's 8 bytes from `addr @G`. `cells` is the declared `N`: the parser expands `[v; N]` into
    ## `N` elements, so a repeat initializer is the same run of `N` cells the literal index reads.
    rix : IbIx = ib_index(bp, a, ix)
    match rix {
      IxVal(xv) => {
        ga := ib_global_addr(bp, a, di, d)
        q := ib_checked_gep(bp, a, e, IbSeq.SqRef(ga, usize(cells)), xv, 8)
        oq := o_vreg(q)
        rv := ib_load_at(bp, a, oq, IbFld(off = ByteOff(0), ty = k.ty, sg = k.sg, be = false))
        return Option(VRegId).Some(rv)
      }
      ## `ib_num_value` answered no literal, so `ib_index` cannot answer one either.
      IxLit(xl) => { return ib_no(bp, e, NyWhy.NwOutside) }
      IxRefused => { return Option(VRegId).None }
    }
  }
  pa := ib_global_addr(bp, a, di, d)
  opa := o_vreg(pa)
  ofd := IbFld(off = ByteOff(usize(iv) * 8), ty = k.ty, sg = k.sg, be = false)
  lv := ib_load_at(bp, a, opa, ofd)
  Option(VRegId).Some(lv)
}
## The declaration of the module-global run of one-word cells the name `b` reads
## (`lower_layout::global_word_array_cells` > 0), else `None`. The one answer `ib_bx_index_global` reads
## and `ib_bs_index_global` writes. The same ambiguity refusal as `ib_global_decl`: a qualified path and
## a bare name share the Var span, so two globals of one name cannot be told apart here.
ib_global_cells_decl := fn(bp : ptr(mut IbB), b : ptr(Expr)) -> Option(u64) {
  bs : usize = lower_layout::ex_var_ns(b)
  bn : usize = lower_layout::ex_var_nl(b)
  if bn == 0 { return Option(u64).None }
  gd : Option(u64) = ib_global_decl(bp, bs, bn)
  match gd {
    Some(x) => {
      d : Decl = deref(ib_decl_ptr(ib_b_decls(bp), usize(x)))
      if lower_layout::global_word_array_cells(d) > 0 { return gd }
    }
    None => {}
  }
  Option(u64).None
}
## The kernel type the element of such a global `d` is declared with (`[T; N]`'s `T`).
ib_global_cell_ks := fn(bp : ptr(mut IbB), d : Decl) -> Option(IbKS) {
  src := ib_b_src(bp)
  lts := ast::local_type_span(src, d.name_start, d.name_len)
  es := lower_layout::arr_field_elem_span(src, lts.s, lts.n)
  if es.n == 0 { return Option(IbKS).None }
  ko : Option(IbKS) = ib_name_ks(src, es.s, es.n)
  ## A float element's cell holds the word of an integer literal, not the float it converts to.
  match ko { Some(k) => { if kty_is_float(k.ty) { return Option(IbKS).None } }; None => {} }
  ko
}
## `G[i] = v` into a module-global run of one-word cells, the place `ib_bx_index_global` reads (#2056).
## The order is OP-10's (Types §6.4): the index, then the value at the declared element type, then the
## bound check against the run's `N` (in a checked scope only) and the `store`. A literal index outside
## the run is refused, as for the read. Answers false when `b` is no such global (nothing emitted).
ib_bs_index_global := fn(bp : ptr(mut IbB), in out a : rt::Arena, h : ptr(mut Stmt), b : ptr(Expr), ix : ptr(Expr), v : ptr(Expr)) -> bool {
  gd : Option(u64) = ib_global_cells_decl(bp, b)
  match gd {
    Some(x) => {
      di := usize(x)
      d : Decl = deref(ib_decl_ptr(ib_b_decls(bp), di))
      cells := usize(lower_layout::global_word_array_cells(d))
      eko : Option(IbKS) = ib_global_cell_ks(bp, d)
      match eko {
        Some(ek) => {
          if ib_ks_word(ek) or kty_is_bool(ek.ty) {
            ix0 : IbIx = ib_index_below(bp, a, cells, ix)
            match ix0 { IxRefused => { return true }; IxLit(i) => {}; IxVal(iv) => {} }
            vo : Option(VRegId) = ib_value_ctx(bp, a, v, ek)
            match vo {
              Some(vv) => {
                ga := ib_global_addr(bp, a, di, d)
                match ix0 {
                  IxLit(i) => {
                    oga := o_vreg(ga)
                    ib_store_slot(bp, a, oga, IbFld(off = ByteOff(i * 8), ty = ek.ty, sg = ek.sg, be = false), vv)
                  }
                  IxVal(iv) => {
                    q := ib_checked_gep(bp, a, ix, IbSeq.SqRef(ga, cells), iv, 8)
                    oq := o_vreg(q)
                    ib_store_slot(bp, a, oq, ib_word_fld(ek), vv)
                  }
                  IxRefused => {}
                }
              }
              None => {}
            }
            return true
          }
        }
        None => {}
      }
      ib_refuse_stmt(bp, h, NyWhy.NwOutside)
      return true
    }
    None => {}
  }
  false
}

## ── fixed arrays (slice 3c, `docs/ir-slice-3.md` §7) ──
##
## A fixed array `[T; N]` of one kernel scalar `T` is memory, never an IR value (§3.2): a local array
## is its own frame object of `N * stride` bytes, an array FIELD a run inside its struct local's
## object. Element `i` is at `base + i * stride` (Types §6.4), and an index is checked: in a checked
## scope `bound i, N` traps before any address is formed; inside `unchecked` the check is omitted (the
## verification mode, Types §6.4). The element's kernel type and signedness are sema's record of the
## `Index` node (D6), checked against the declared element type, so `r.u[0] < r.u[1]` over `[u64; 2]`
## compares unsigned (#707).
##
## Why the layout is the IR's own here (Q4, rule 7.1.1): a local array never meets legacy code in this
## slice — passing one to a call is an aggregate argument (3d: refused by the call), `ptr(xs)` is built
## only at a 1- or 8-byte stride, not of `bool` (`ib_arr_read_agreed`, #1995), a slice `xs[a..b]` follows the view
## rules below, and an array is never returned (`signature`). So the stride is the spec's,
## `lower_layout::layout_elem_stride_bytes` — for a kernel scalar its own width. An array FIELD lives in
## a struct whose layout `lower_layout` decides (the struct's `size(T)` must stay x86_64's), so only an
## 8-byte element is admitted there: every tier then places element `i` of the field at `8 i` past
## the field's `field_byte_place`, the one stride all models agree on.

## A fixed array the builder lays out: `n` elements of the kernel scalar `ty`/`sg`, `stride` bytes apart.
IbArr := struct { n : usize, ty : Kty, sg : Sgn, stride : usize }

## The array type spelled `[ts, ts+tn)`, when the builder lays it out: `[T; N]` with a literal `N > 0`
## and a kernel scalar `T` (no nested array, no aggregate element). `word` asks for an 8-byte element
## (an array field, see the band comment).
ib_arr_of := fn(bp : ptr(mut IbB), in out a : rt::Arena, ts : usize, tn : usize, word : bool) -> Option(IbArr) {
  bv : IbB = deref(bp)
  if tn == 0 { return Option(IbArr).None }
  if lower_layout::array_type_has_array_element(bv.src, ts, tn) { return Option(IbArr).None }
  es := lower_layout::arr_field_elem_span(bv.src, ts, tn)
  if es.n == 0 { return Option(IbArr).None }
  ko : Option(IbKS) = ib_elem_ks(bv.decls, bv.src, es.s, es.n)
  mut k : IbKS = IbKS(ty = Kty.KNone, sg = Sgn.SgNone)
  match ko { Some(x) => { k = x }; None => { return Option(IbArr).None } }
  if word and kty_bytes(k.ty) != 8 { return Option(IbArr).None }
  no : Option(u64) = lower_layout::arr_type_lit_len(bv.src, ts, tn)
  mut n : usize = 0
  match no { Some(x) => { n = usize(x) }; None => { return Option(IbArr).None } }
  if n == 0 { return Option(IbArr).None }
  stride := lower_layout::layout_elem_stride_bytes(bv.decls, bv.src, es.s, es.n, a)
  ## A kernel scalar's stride is its own width (Types §6.4); any other answer is a layout this builder
  ## does not model, so the array is refused rather than guessed.
  if stride != usize(kty_bytes(k.ty)) { return Option(IbArr).None }
  if kty_eq(k.ty, Kty.KF32) { fn_set_f32_cell(ib_b_f(bp)) }
  Option(IbArr).Some(IbArr(n = n, ty = k.ty, sg = k.sg, stride = stride))
}
## Is struct `st` LEVERED — `@packed`, or in the BYTE tier (`lower_layout::layout_kind`)? Such a struct
## is laid out byte-exactly by `field_byte_place` and stays a LOCAL value (`ib_struct_word_why`).
ib_st_levered := fn(bp : ptr(mut IbB), in out a : rt::Arena, st : IbSt) -> bool {
  bv : IbB = deref(bp)
  lk := lower_layout::layout_kind(bv.decls, bv.src, st.s, st.n, a)
  lower_layout::layout_kind_is_packed(lk) or lower_layout::layout_kind_is_byte(lk)
}
## The array FIELD type spelled `[ts, ts+tn)`, when the builder lays it out: 8-byte elements in any
## struct (the stride every model agrees on, see the band comment), and — #1758 — 1-byte elements in a
## LEVERED struct (`lev`). There the layout is the byte one every reader of a levered struct uses: a
## `[u8|i8|bits8; N]` field is a blob of `N` bytes at stride 1 (`lower_layout::field_byte_size`, Types
## §6.4), the very field that puts a struct in the BYTE tier; and a levered struct never crosses a call
## or a pointer, so no legacy reader meets the IR's bytes. A wider narrow element stays refused: a packed
## struct lays it out as a word-model blob (`field_byte_size`).
ib_arr_field_ty := fn(bp : ptr(mut IbB), in out a : rt::Arena, lev : bool, ts : usize, tn : usize) -> Option(IbArr) {
  wo : Option(IbArr) = ib_arr_of(bp, a, ts, tn, true)
  match wo { Some(w) => { return wo }; None => {} }
  if not lev { return Option(IbArr).None }
  ro : Option(IbArr) = ib_arr_of(bp, a, ts, tn, false)
  match ro { Some(r) => { if r.stride == 1 { return ro } }; None => {} }
  Option(IbArr).None
}
## The layout of an UNANNOTATED array local (`BdArrI`): `n` elements of the kernel scalar spelled
## `[es, es+en)`, at its own stride (Types §6.4) — the same element rule as `ib_arr_of`.
ib_arr_inf_of := fn(bp : ptr(mut IbB), in out a : rt::Arena, n : usize, es : usize, en : usize) -> Option(IbArr) {
  if n == 0 { return Option(IbArr).None }
  ## An element no text spells is the native signed integer (`ib_arr_lit_i64`).
  if en == 0 { return Option(IbArr).Some(IbArr(n = n, ty = Kty.KI64, sg = Sgn.SgS, stride = 8)) }
  elo : Option(IbVEl) = ib_view_elem(bp, a, es, en)
  match elo { Some(el) => { if not ib_ek_eq(el.ek, IbEK.EkScalar) { return Option(IbArr).None }; return Option(IbArr).Some(IbArr(n = n, ty = el.ty, sg = el.sg, stride = el.stride)) }; None => {} }
  Option(IbArr).None
}
## Is every element of the array or tuple literal `v` an `i64` by its own type?
ib_arr_lit_i64 := fn(v : ptr(Expr)) -> bool {
  match deref(v) {
    Expr::ArrayLit(nel, eh) => {
      mut g : Option(ptr(mut Arg)) = eh
      mut cnt : usize = 0
      loop {
        match g {
          Some(gq) => {
            ga := deref(arg_p(gq))
            ko : Option(IbKS) = ib_vty_ks(sty_get_cur(ga.e))
            match ko { Some(k) => { if not ib_ks_eq(k, ib_ks_i64(Sgn.SgS)) { return false } }; None => { return false } }
            cnt = cnt + 1
            g = ga.next
          }
          None => { break }
        }
      }
      cnt != 0 and cnt == nel
    }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit | Expr::Field
      | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::Index | Expr::Try | Expr::FloatLit
      | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => { false }
  }
}
## The element type an unannotated array literal `[T(x0), T(x1), …]` spells: `T`, the scalar every
## element converts to, when sema recorded each element at that type. Any other literal answers `None`
## (its element type is not spelled in the source, and the builder never infers one of its own).
ib_arr_lit_elem := fn(bp : ptr(mut IbB), v : ptr(Expr)) -> Option(IbSpan) {
  src := ib_b_src(bp)
  match deref(v) {
    Expr::ArrayLit(nel, eh) => {
      mut sp : IbSpan = IbSpan(s = 0, n = 0)
      mut k : IbKS = IbKS(ty = Kty.KNone, sg = Sgn.SgNone)
      mut g : Option(ptr(mut Arg)) = eh
      mut cnt : usize = 0
      loop {
        match g {
          Some(gq) => {
            ga := deref(arg_p(gq))
            gx : ptr(Expr) = ga.e
            if cnt == 0 {
              match deref(gx) {
                Expr::Call(cs, cl, na, ah) => {
                  ko : Option(IbKS) = ib_name_ks(src, cs, cl)
                  match ko { Some(k0) => { k = k0; sp = IbSpan(s = cs, n = cl) }; None => { return Option(IbSpan).None } }
                }
                Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::StructLit | Expr::Field
                  | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try
                  | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef
                  | Expr::Bitcast | Expr::Loop => { return Option(IbSpan).None }
              }
            }
            eko : Option(IbKS) = ib_vty_ks(sty_get_cur(gx))
            match eko { Some(ek) => { if not ib_ks_eq(ek, k) { return Option(IbSpan).None } }; None => { return Option(IbSpan).None } }
            cnt = cnt + 1
            g = ga.next
          }
          None => { break }
        }
      }
      if cnt == 0 or cnt != nel { return Option(IbSpan).None }
      return Option(IbSpan).Some(sp)
    }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit | Expr::Field
      | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::Index | Expr::Try | Expr::FloatLit
      | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => {}
  }
  Option(IbSpan).None
}
## The element type span of the array local an expression names: an annotated one's `T`, or an
## unannotated one's (`BdArrI`).
ib_arr_elem_span := fn(bp : ptr(mut IbB), b : ptr(Expr)) -> Option(IbSpan) {
  vs := lower_layout::ex_var_ns(b)
  vn := lower_layout::ex_var_nl(b)
  if vn == 0 or ib_names_global(bp, vs, vn) { return Option(IbSpan).None }
  ao : Option(IbSpan) = ib_arr_local(bp, vs, vn)
  match ao {
    Some(sp) => {
      es := lower_layout::arr_field_elem_span(ib_b_src(bp), sp.s, sp.n)
      return Option(IbSpan).Some(IbSpan(s = es.s, n = es.n))
    }
    None => {}
  }
  bd : IbBind = ib_lookup(bp, vs, vn)
  match bd {
    BdArrI(xf, xn, xes, xen) => { if xen != 0 { return Option(IbSpan).Some(IbSpan(s = xes, n = xen)) } }
    ## Not an array parameter's: a range view over one is not built (`ib_view_range`).
    BdArrRef(qv, qn, qes, qel) => {}
    BdArr(af, ats, atn) => {}
    BdRef(rv, rsd, rts, rtn) => {}
    BdView(wf, wes, wen) => {}
    BdStr(sf) => {}
    BdNone => {}
    BdVal(v, vts, vtn) => {}
    BdAgg(fr, sd, ts, tn) => {}
    BdMem(mf, mns) => {}
    BdMemRef(mrv, mrn) => {}
  }
  Option(IbSpan).None
}
## Two array layouts describe the same type of value (a copy between them is a whole-object copy).
ib_arr_same := fn(x : IbArr, y : IbArr) -> bool { x.n == y.n and x.stride == y.stride and kty_eq(x.ty, y.ty) and sgn_eq(x.sg, y.sg) }
## The bytes an array of layout `r` occupies.
ib_arr_bytes := fn(r : IbArr) -> usize { r.n * r.stride }

## Where an array lives: its base — a frame object, or a `ptr` vreg holding the address of an array
## parameter (#1626) — the byte offset of element 0 there, and its
## layout. Flat (no `IbArr` or `Opnd` field) because an `Option` of a struct holding a struct crashes the
## frozen seed's build (the note at `IbIntOp`, #912).
IbArrAt := struct { bk : OpndK, bv : i64, off : ByteOff, n : usize, ty : Kty, sg : Sgn, stride : usize }
ib_arr_at := fn(fr : FrameId, off : ByteOff, r : IbArr) -> IbArrAt { IbArrAt(bk = OpndK.OkFrame, bv = i64(usize(fr)), off = off, n = r.n, ty = r.ty, sg = r.sg, stride = r.stride) }
ib_arr_at_base := fn(base : Opnd, off : ByteOff, r : IbArr) -> IbArrAt { IbArrAt(bk = base.k, bv = base.v, off = off, n = r.n, ty = r.ty, sg = r.sg, stride = r.stride) }
ib_arr_base := fn(ap : IbArrAt) -> Opnd { Opnd(k = ap.bk, v = ap.bv) }
## The layout `ap` describes.
ib_arr_layout := fn(ap : IbArrAt) -> IbArr { IbArr(n = ap.n, ty = ap.ty, sg = ap.sg, stride = ap.stride) }
## The address of `ap`'s element 0, as a `ptr` vreg.
ib_arr_addr := fn(bp : ptr(mut IbB), in out a : rt::Arena, ap : IbArrAt) -> VRegId {
  base : VRegId = if opndk_is_frame(ap.bk) { ib_addr_obj(bp, a, FrameId(usize(ap.bv))) } else { VRegId(usize(ap.bv)) }
  if usize(ap.off) == 0 { return base }
  o := ib_ptr_plus(bp, a, base, usize(ap.off))
  VRegId(usize(o.v))
}
## `ap`'s bytes as a copy source: the frame object itself when the array is the whole object (the form
## every array-local copy has always used), else its address.
ib_arr_src := fn(bp : ptr(mut IbB), in out a : rt::Arena, ap : IbArrAt) -> Opnd {
  if opndk_is_frame(ap.bk) and usize(ap.off) == 0 { return ib_arr_base(ap) }
  av := ib_arr_addr(bp, a, ap)
  o_vreg(av)
}
## The layout of a fixed-array PARAMETER `xs : [T; N]` of either direction (`ast::param_is_array`): `N`
## is the literal length the parser kept in `pps` (0 when there is none, and for a tuple parameter, which
## shares the representation), `T` the element span `ts`/`tl`. Only an 8-byte kernel scalar element: the
## one stride every legacy emitter's array layout agrees on (as for an array field, see the band
## comment), so a legacy caller's array and an IR-built callee's reads agree.
ib_arr_param_of := fn(bp : ptr(mut IbB), in out a : rt::Arena, pm : Param) -> Option(IbArr) {
  if not ast::param_is_array(pm) { return Option(IbArr).None }
  if pm.pps == 0 {
    ## A tuple of one type of 64-bit scalar lies as an array of it (`ib_tuple_uniform`) and arrives as one.
    tsp : IbSpan = ib_param_tuple(ib_b_src(bp), pm)
    if tsp.n == 0 { return Option(IbArr).None }
    uo : Option(IbTupU) = ib_tuple_uniform(ib_b_src(bp), tsp.s)
    match uo {
      Some(u) => {
        ro : Option(IbArr) = ib_arr_ref_of(bp, a, u.n, u.s, u.sn)
        match ro { Some(r) => { if r.stride == 8 { fn_set_agg_field(ib_b_f(bp)); return ro } }; None => {} }
      }
      None => {}
    }
    return Option(IbArr).None
  }
  ib_arr_ref_of(bp, a, pm.pps, pm.ts, pm.tl)
}
## `n` elements of the scalar spelled `[es, es+en)`, at its own stride: a word, or a byte spelled `u8`, `i8` or
## `bits8`, the elements every x86_64 emitter packs one to a byte (#795). A byte array crosses in the word
## its address is, but the twins' legacy frames hold it differently, so both sides stay legacy there
## (`fn_set_agg_field`, set where one crosses).
ib_arr_ref_of := fn(bp : ptr(mut IbB), in out a : rt::Arena, n : usize, es : usize, en : usize) -> Option(IbArr) {
  bv : IbB = deref(bp)
  if n == 0 or en == 0 { return Option(IbArr).None }
  ko : Option(IbKS) = ib_elem_ks(bv.decls, bv.src, es, en)
  match ko {
    Some(k) => {
      stride := lower_layout::layout_elem_stride_bytes(bv.decls, bv.src, es, en, a)
      if stride != usize(kty_bytes(k.ty)) or (stride != 8 and not ib_spells_byte(bv.src, es, en)) { return Option(IbArr).None }
      return Option(IbArr).Some(IbArr(n = n, ty = k.ty, sg = k.sg, stride = stride))
    }
    None => {}
  }
  Option(IbArr).None
}
ib_arr_at_ks := fn(ap : IbArrAt) -> IbKS { IbKS(ty = ap.ty, sg = ap.sg) }

## The array local bound to `[s, s+n)`, with its annotation span, when there is one.
ib_arr_local := fn(bp : ptr(mut IbB), s : usize, n : usize) -> Option(IbSpan) {
  if ib_names_global(bp, s, n) { return Option(IbSpan).None }
  bd : IbBind = ib_lookup(bp, s, n)
  match bd {
    BdArr(af, ats, atn) => { return Option(IbSpan).Some(IbSpan(s = ats, n = atn)) }
    ## An unannotated array has no `[T; N]` span to answer (`ib_arr_elem_span` gives its element's).
    BdArrI(xf, xn, xes, xen) => {}
    BdArrRef(qv, qn, qes, qel) => {}
    BdRef(rv, rsd, rts, rtn) => {}
    BdView(wf, wes, wen) => {}
    BdStr(sf) => {}
    BdNone => {}
    BdVal(v, vts, vtn) => {}
    BdAgg(fr, sd, ts, tn) => {}
    BdMem(mf, mns) => {}
    BdMemRef(mrv, mrn) => {}
  }
  Option(IbSpan).None
}

## The array an index base denotes: a fixed array local (`xs[i]`), an array parameter (#1626), or an
## array field of a struct local (`r.u[i]`). Answers `None` without refusing; the caller decides.
ib_arr_place := fn(bp : ptr(mut IbB), in out a : rt::Arena, b : ptr(Expr)) -> Option(IbArrAt) {
  match deref(b) {
    Expr::Var(s, n) => {
      if ib_names_global(bp, s, n) { return Option(IbArrAt).None }
      bd : IbBind = ib_lookup(bp, s, n)
      match bd {
        BdArr(af, ats, atn) => {
          ro : Option(IbArr) = ib_arr_of(bp, a, ats, atn, false)
          match ro { Some(r) => { return Option(IbArrAt).Some(ib_arr_at(af, ByteOff(0), r)) }; None => {} }
        }
        BdArrI(xf, xn, xes, xen) => {
          xo : Option(IbArr) = ib_arr_inf_of(bp, a, xn, xes, xen)
          match xo { Some(xr) => { return Option(IbArrAt).Some(ib_arr_at(xf, ByteOff(0), xr)) }; None => {} }
        }
        BdArrRef(qv, qn, qes, qel) => {
          qo : Option(IbArr) = ib_arr_ref_of(bp, a, qn, qes, qel)
          match qo { Some(r) => { return Option(IbArrAt).Some(ib_arr_at_base(o_vreg(qv), ByteOff(0), r)) }; None => {} }
        }
        BdRef(rv, rsd, rts, rtn) => {}
        BdView(wf, wes, wen) => {}
        BdStr(sf) => {}
        BdNone => {}
        BdVal(v, vts, vtn) => {}
        BdAgg(fr, sd, ts, tn) => {}
        BdMem(mf, mns) => {}
        BdMemRef(mrv, mrn) => {}
      }
    }
    Expr::Field(fb, fs, fl) => {
      match deref(fb) {
        Expr::Var(s, n) => {
          if ib_names_global(bp, s, n) { return Option(IbArrAt).None }
          bd : IbBind = ib_lookup(bp, s, n)
          match bd {
            BdAgg(fr, sd, ts, tn) => {
              sto : Option(IbSt) = ib_struct_bound(bp, a, sd, ts, tn)
              match sto { Some(st) => { return ib_arr_field(bp, a, o_frame(fr), st, fs, fl) }; None => {} }
            }
            BdRef(rv, rsd, rts, rtn) => { return ib_arr_pure_field(bp, a, fb, fs, fl) }
            BdView(wf, wes, wen) => {}
            BdStr(sf) => {}
            BdNone => {}
            ## `p.xs[i]` through a pointer name: an array in the pointee's word prefix (`ib_prefix_arr`).
            BdVal(v, vts, vtn) => {
              pao : Option(IbPtrAt) = ib_ptr_name_at(bp, s, n)
              match pao { Some(pa) => { return ib_prefix_arr(bp, a, pa.v, pa.s, pa.n, fs, fl) }; None => {} }
            }
            BdMem(mf, mns) => {}
            BdMemRef(mrv, mrn) => {}
            BdArr(af, ats, atn) => {}
            BdArrI(xf, xn, xes, xen) => {}
            BdArrRef(qv, qn, qes, qel) => {}
          }
        }
        ## `o.a.xs`: one place deeper (`deep.al`).
        Expr::Field(ob, os, ol) => { return ib_arr_pure_field(bp, a, fb, fs, fl) }
        Expr::Num | Expr::BoolLit | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit
          | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try
          | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast
          | Expr::Loop => {}
      }
    }
    Expr::Num | Expr::BoolLit | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit | Expr::EnumLit
      | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try | Expr::FloatLit
      | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => {}
  }
  Option(IbArrAt).None
}
## The array field `[fs, fs+fl)` of struct `st` at `base` (its frame object, or a `ptr` vreg to it): an
## `[T; N]` field of 8-byte kernel scalars whose length the parser recorded (`wsize`), at its
## `lower_layout::field_byte_place`.
ib_arr_field := fn(bp : ptr(mut IbB), in out a : rt::Arena, base : Opnd, st : IbSt, fs : usize, fl : usize) -> Option(IbArrAt) {
  bv : IbB = deref(bp)
  d : Decl = deref(ib_decl_ptr(bv.decls, st.di))
  mut f := d.fields_head
  loop {
    match f {
      Some(fq) => {
        fd := deref(ast::fld_p(fq))
        if fd.nl == fl and streq(bv.src, fd.ns, fd.nl, fs, fl) {
          ro : Option(IbArr) = ib_arr_field_ty(bp, a, ib_st_levered(bp, a, st), fd.ts, fd.tl)
          match ro {
            Some(r) => {
              if fd.wsize != r.n { return Option(IbArrAt).None }
              fp := lower_layout::field_byte_place(bv.decls, bv.src, st.s, st.n, fs, fl, a)
              if not fp.addressable or fp.off < 0 { return Option(IbArrAt).None }
              ## V6 holds a constant-offset access inside the object; this keeps a field past it out.
              if usize(fp.off) + ib_arr_bytes(r) > st.size { return Option(IbArrAt).None }
              return Option(IbArrAt).Some(ib_arr_at_base(base, ByteOff(usize(fp.off)), r))
            }
            None => { return Option(IbArrAt).None }
          }
        }
        f = fd.next
      }
      None => { break }
    }
  }
  Option(IbArrAt).None
}

## The array place `b` is: a name's or a name's field's (`ib_arr_place`), else one below an index or a `deref`,
## whose base is evaluated here, once (`ib_deep_arr`).
ib_arr_place_deep := fn(bp : ptr(mut IbB), in out a : rt::Arena, b : ptr(Expr)) -> Option(IbArrAt) {
  apo : Option(IbArrAt) = ib_arr_place(bp, a, b)
  match apo { Some(ap) => { return apo }; None => {} }
  ib_deep_arr(bp, a, b)
}
## An evaluated index: a non-negative literal (for an array, one inside it, folded into the offset —
## no `bound` is owed for an index proved in range), a `u64` value to check, or a refusal.
IbIx := enum { IxLit(usize), IxVal(VRegId), IxRefused }
## Evaluate index `ix` of an array or a view: a non-negative literal, or a value, which must be an
## unsigned integer (widened to 64 bits), the index type sema accepts (a signed index is refused,
## never reinterpreted). A negative literal is refused.
ib_index := fn(bp : ptr(mut IbB), in out a : rt::Arena, ix : ptr(Expr)) -> IbIx {
  io : Option(i64) = ib_num_value(ix)
  match io {
    Some(v) => {
      if v < 0 { ib_refuse_expr(bp, ix, NyWhy.NwOutside); return IbIx.IxRefused }
      return IbIx.IxLit(usize(v))
    }
    None => {}
  }
  vo : Option(VRegId) = ib_bx(bp, a, ix)
  match vo {
    Some(iv) => {
      ik : IbKS = ib_vreg_ks(ib_b_f(bp), iv)
      if not kty_is_int(ik.ty) or not sgn_eq(ik.sg, Sgn.SgU) { ib_refuse_expr(bp, ix, NyWhy.NwOutside); return IbIx.IxRefused }
      wv := ib_ext_to(bp, a, iv, ib_ks_i64(Sgn.SgU))
      return IbIx.IxVal(wv)
    }
    None => {}
  }
  IbIx.IxRefused
}
## Evaluate index `ix` of `ap` (`ib_index`). A literal outside the array is refused (x86_64 owns that
## case today).
ib_arr_index := fn(bp : ptr(mut IbB), in out a : rt::Arena, ap : IbArrAt, ix : ptr(Expr)) -> IbIx { ib_index_below(bp, a, ap.n, ix) }
## Evaluate index `ix` of an array of `n` elements, scalar or aggregate (#1705).
ib_index_below := fn(bp : ptr(mut IbB), in out a : rt::Arena, n : usize, ix : ptr(Expr)) -> IbIx {
  x : IbIx = ib_index(bp, a, ix)
  match x {
    IxLit(i) => { if i >= n { ib_refuse_expr(bp, ix, NyWhy.NwOutside); return IbIx.IxRefused } }
    IxVal(iv) => {}
    IxRefused => {}
  }
  x
}
## Where a checked element's length and base come from: an array object's comptime length `N` and its
## address, an array parameter's `N` and the `ptr` vreg holding the caller's address (#1626), or a view
## object's runtime `len` and `ptr` words (#1576).
IbSeq := enum { SqArr(FrameId, usize), SqRef(VRegId, usize), SqView(FrameId) }
## The address of element `iv` (a `u64`) of `sq`, `stride` bytes apart: `bound iv, len` in a checked
## scope only (`at` locates the trap; Types §6.4), then `gep` from the base.
ib_checked_gep := fn(bp : ptr(mut IbB), in out a : rt::Arena, at : ptr(Expr), sq : IbSeq, iv : VRegId, stride : usize) -> VRegId {
  if not ib_b_unch(bp) {
    mut nv : VRegId = VRegId(0)
    match sq {
      SqArr(af, n) => { nv = ib_konst(bp, a, ib_ks_i64(Sgn.SgU), i64(n)) }
      SqRef(rv, rn) => { nv = ib_konst(bp, a, ib_ks_i64(Sgn.SgU), i64(rn)) }
      SqView(wf) => { nv = ib_load_field(bp, a, wf, ib_view_len_fld()) }
    }
    mut bi := inst0(Op.OpBound)
    oi := o_vreg(iv)
    on := o_vreg(nv)
    set_a(bi, oi)
    set_b(bi, on)
    bi.tk = TrapKind.TkBounds
    set_span(bi, ib_span_of(bp, at))
    k1 := emit(ib_b_f(bp), a, bi)
  }
  mut base : VRegId = VRegId(0)
  match sq {
    SqArr(af, n) => { base = ib_addr_obj(bp, a, af) }
    SqRef(rv, rn) => { base = rv }
    SqView(wf) => { base = ib_load_field(bp, a, wf, ib_view_ptr_fld()) }
  }
  ib_gep(bp, a, base, iv, stride)
}
## `%q = gep base, iv, stride` — the address of element `iv` (a `u64`) of the run at `base`, unchecked.
ib_gep := fn(bp : ptr(mut IbB), in out a : rt::Arena, base : VRegId, iv : VRegId, stride : usize) -> VRegId {
  q := ib_fresh(bp, a, IbKS(ty = Kty.KPtr, sg = Sgn.SgNone))
  mut gi := inst0(Op.OpGep)
  gi.ty = Kty.KPtr
  set_dst(gi, q)
  ob := o_vreg(base)
  oi2 := o_vreg(iv)
  set_a(gi, ob)
  set_b(gi, oi2)
  gi.off = i64(stride)
  k2 := emit(ib_b_f(bp), a, gi)
  q
}
## An element's place: a base operand (the frame object, or a `ptr` vreg) and the byte offset there.
## Flat for the frozen seed (#912).
IbElem := struct { bk : OpndK, bv : i64, off : ByteOff }
ib_elem_base := fn(el : IbElem) -> Opnd { Opnd(k = el.bk, v = el.bv) }
## The place of element `x` of `ap` (`at` locates the `bound` trap). A literal index is `[$k + off +
## i * stride]`; a value is checked (`bound i, N`, in a checked scope only) and `gep`'d from the
## object's address.
ib_arr_elem := fn(bp : ptr(mut IbB), in out a : rt::Arena, at : ptr(Expr), ap : IbArrAt, x : IbIx) -> Option(IbElem) {
  match x {
    IxLit(i) => {
      return Option(IbElem).Some(IbElem(bk = ap.bk, bv = ap.bv, off = ByteOff(usize(ap.off) + i * ap.stride)))
    }
    IxVal(iv) => {
      ## The base is the array's frame object, or the `ptr` vreg an array parameter's address is in.
      mut sq : IbSeq = IbSeq.SqRef(VRegId(usize(ap.bv)), ap.n)
      if opndk_is_frame(ap.bk) { sq = IbSeq.SqArr(FrameId(usize(ap.bv)), ap.n) }
      q := ib_checked_gep(bp, a, at, sq, iv, ap.stride)
      return Option(IbElem).Some(IbElem(bk = OpndK.OkVReg, bv = i64(usize(q)), off = ap.off))
    }
    IxRefused => {}
  }
  Option(IbElem).None
}
## `%p = addr $k` — a frame object's address as a `ptr` value.
ib_addr_obj := fn(bp : ptr(mut IbB), in out a : rt::Arena, fr : FrameId) -> VRegId {
  d := ib_fresh(bp, a, IbKS(ty = Kty.KPtr, sg = Sgn.SgNone))
  mut it := inst0(Op.OpAddrFrame)
  it.ty = Kty.KPtr
  set_dst(it, d)
  ofr := o_frame(fr)
  set_a(it, ofr)
  i := emit(ib_b_f(bp), a, it)
  d
}

## `E[i]`: an element of an array local or field (above), a view local, the `[u8]` view `bytes(x)`
## (#1865, `ib_bx_bytes_index`), else a module-global word array (3c's first tier, `ib_bx_index_global`).
ib_bx_index := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), b : ptr(Expr), ix : ptr(Expr)) -> Option(VRegId) {
  apo : Option(IbArrAt) = ib_arr_place_deep(bp, a, b)
  if ib_b_failed(bp) { return Option(VRegId).None }
  match apo {
    Some(ap) => {
      k := ib_ty(bp, e)?
      if not ib_ks_eq(k, ib_arr_at_ks(ap)) { return ib_no(bp, e, NyWhy.NwDisagree) }
      x : IbIx = ib_arr_index(bp, a, ap, ix)
      eo : Option(IbElem) = ib_arr_elem(bp, a, e, ap, x)
      match eo {
        Some(el) => {
          eb := ib_elem_base(el)
          lv := ib_load_at(bp, a, eb, IbFld(off = el.off, ty = ap.ty, sg = ap.sg, be = false))
          return Option(VRegId).Some(lv)
        }
        None => { return Option(VRegId).None }
      }
    }
    None => {}
  }
  vwo : Option(IbView) = ib_view_place(bp, a, b)
  match vwo { Some(vw) => { return ib_bx_view_index(bp, a, e, vw, ix) }; None => {} }
  ## `s.items[i]`, `vs[i][j]`: the view's pair first, then the index.
  if ib_is_step(b) and ib_is_view_expr(bp, a, b) {
    svo : Option(IbVObj) = ib_view_value(bp, a, b, Option(IbVEl).None)
    match svo { Some(sv) => { return ib_bx_view_index(bp, a, e, ib_view_at(sv.fr, ib_vobj_el(sv)), ix) }; None => { return Option(VRegId).None } }
  }
  bao : Option(ptr(Expr)) = ib_bytes_arg(bp, b)
  match bao { Some(bx) => { return ib_bx_bytes_index(bp, a, e, bx, ix) }; None => {} }
  tso : Option(IbTupSel) = ib_tup_sel(bp, a, b, ix)
  match tso {
    Some(sel) => {
      c : IbTupC = sel.c
      if not c.sc { return ib_no(bp, e, NyWhy.NwOutside) }
      tk := ib_ty(bp, e)?
      if not ib_ks_eq(tk, ib_tup_ks(c)) { return ib_no(bp, e, NyWhy.NwDisagree) }
      tv := ib_load_at(bp, a, o_frame(sel.fr), IbFld(off = ByteOff(c.off), ty = c.ty, sg = c.sg, be = false))
      return Option(VRegId).Some(tv)
    }
    None => {}
  }
  ib_bx_index_global(bp, a, e, b, ix)
}
## Is `b` a field or an element of something?
ib_is_step := fn(b : ptr(Expr)) -> bool {
  match deref(b) {
    Expr::Field(fb, fs, fl) => { true }
    Expr::Index(xb, xi) => { true }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit
      | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Try
      | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast
      | Expr::Loop => { false }
  }
}
## The argument `x` of `bytes(x)` when `b` is the built-in `bytes` (the predicate every name-keyed site
## asks, `lower_layout::intrinsic_callee`, #1434: a program's own `bytes` is a call to it); else `None`.
ib_bytes_arg := fn(bp : ptr(mut IbB), b : ptr(Expr)) -> Option(ptr(Expr)) {
  match deref(b) {
    Expr::Call(cs, cl, na, ah) => {
      if na == 1 and lower_layout::intrinsic_callee(ib_b_decls(bp), ib_b_src(bp), cs, cl) == "bytes" {
        a0 := deref(arg_at(ah, "argument list ended early"))
        return Option(ptr(Expr)).Some(a0.e)
      }
    }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::StructLit | Expr::Field
      | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try
      | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast
      | Expr::Loop => {}
  }
  Option(ptr(Expr)).None
}
## #1865: `bytes(x)[i]` — byte `i` of the `[u8]` view of the `str` `x` (Stdlib appendix §3.6, `bytes(in
## self) -> [u8]`). The view is `x`'s own `{ptr, len}` pair (Types §7: `str` and `[u8]` are both the
## two-word view), so `x` is built as the `str` view it is (a local, a parameter, a literal, a call,
## `str_at(p, n)`), and the read is `ib_bx_view_index`'s over that pair at the `u8` element: `bound i,
## len` in a checked scope (Types §6.4; Stdlib appendix §3.5), and no code-point guard — that guard is a
## `str` index's (§3.6), and a `[u8]` index reads any byte. An `x` that is not a `str` is refused at `x`
## (`ib_view_value`'s `want`), as is one the builder builds no view of. Only the index form is built: a
## `bytes(x)` bound, passed or returned is #1861's.
ib_bx_bytes_index := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), x : ptr(Expr), ix : ptr(Expr)) -> Option(VRegId) {
  ## Matched rather than `?`: the object is wider than the seed's `?` payload (#752).
  wo : Option(IbVObj) = ib_view_value(bp, a, x, Option(IbVEl).Some(ib_str_el()))
  match wo {
    Some(w) => {
      el := IbVEl(ty = Kty.KI8, sg = Sgn.SgU, stride = 1, es = 0, en = 0, utf8 = false, ek = IbEK.EkScalar, di = 0)
      return ib_bx_view_index(bp, a, e, ib_view_at(w.fr, el), ix)
    }
    None => {}
  }
  Option(VRegId).None
}

## ── slice views (#1576 step 1) ──
##
## A `Slice(T)` / `[T]` local holds the two-word pair itself (Types §7, the views paragraph: pointer +
## length, 16 bytes on a 64-bit target, aligned as a pointer), laid out as the library struct Stdlib
## appendix §3.5 declares — `struct { ptr : ptr(T), len : usize }` — so `ptr` at byte 0 and `len` at
## byte 8 (Types §6.1: declaration order). Like an array local it is a frame object (§3.2), never an IR
## value.
##
## Why the layout and the element stride are the IR's own here (Q4, rule 7.1.1): element `i` of a view
## sits at `ptr + i * stride`, `stride` being the element's own (Types §6.4). A view crosses a call
## (#1622) as the address of a caller-owned copy of its pair (a parameter), and comes back in two words
## (a result: rax/rdx on x86_64, the convention its legacy emitter uses too; the twins' legacy emitters
## return the pair's ADDRESS instead, so their selectors leave any function returning a view, or calling
## one, to legacy — `ir::ret_is_view`). A WORD-sized element crosses to and from legacy code freely: every
## legacy emitter lays it out and steps it the same way. A NARROW element never crosses between an
## IR-built and a legacy-emitted function, on any target (`ir::sig_has_narrow_view`): every legacy
## emitter keeps a narrow array one 8-byte cell per element (`emit_arr_slice_pair`), and its readers of a
## narrow view disagree among themselves — on x86_64 `s[i]` and `for x in s` on a view parameter step the
## element's own size, while a re-slice `s[lo..hi]` of one steps the word (#1651's review, B1). The
## aarch64, riscv64 and wasm selectors leave every such signature to legacy; x86_64 keeps the function's
## legacy emission for legacy callers and adds an IR-built copy that only IR-built callers name
## (`lower::isel`'s `x86_isel_plan`). A view a legacy function cuts from its own narrow array stays
## word-spaced (#1559).
##
## Built here: a local initialised by `xs[lo..hi]` of a fixed array local `xs` with LITERAL bounds
## `0 <= lo <= hi <= N` — proved in range, so no sub-slice check is owed (Stdlib appendix §3.5:
## sub-slicing is bounds-checked; a runtime bound is refused, not built unchecked) — or by a copy of
## another view local, a view parameter, or a call returning a view; the range may cut an inferred
## scalar array literal local too (`ib_bind_arr_inf`). Read: `for x in s`, and `s[i]`, checked against
## the runtime `len` word by `bound` in a checked scope and unchecked inside `unchecked` (Types §6.4),
## and `s.len`. A `str` (#1576) is the view of `u8` its literal, parameter, argument or result gives:
## its literal's bytes are addressed in the program's literal table (`ib_view_strlit`), its index guards
## a code-point boundary too, and a `for` over it is not built.

## A view's element layout: its kernel type, stride and spelled element type `[es, es+en)`; `utf8` when
## the view is a `str` (a view of `u8`, Types §7, with no spelled element: `es`/`en` are 0), whose index
## guards a code-point boundary too (Stdlib appendix §3.6).
## `ek` is what an element is: a kernel scalar, a pair (a view of its own, `stride` 16), or a struct or enum
## declared at `di` (`src/ir/build/views.al`); `di` of a pair is 0 for `str`, else 1 plus the stride inside.
IbEK := enum { EkScalar, EkPair, EkAgg }
ib_ek_pair := fn(ek : IbEK) -> bool { ib_ek_eq(ek, IbEK.EkPair) }
IbVEl := struct { ty : Kty, sg : Sgn, stride : usize, es : usize, en : usize, utf8 : bool, ek : IbEK, di : usize }
## A view's frame object and its element layout (flat for the frozen seed, #912). It has no length
## field: a view's length is its runtime `len` word.
IbView := struct { fr : FrameId, ty : Kty, sg : Sgn, stride : usize, es : usize, en : usize, utf8 : bool, ek : IbEK, di : usize }
ib_view_at := fn(fr : FrameId, el : IbVEl) -> IbView { IbView(fr = fr, ty = el.ty, sg = el.sg, stride = el.stride, es = el.es, en = el.en, utf8 = el.utf8, ek = el.ek, di = el.di) }
## The element layout of a `str`: bytes, unsigned, at stride 1 (Types §7: a `str` is a view of `u8`).
ib_str_el := fn() -> IbVEl { IbVEl(ty = Kty.KI8, sg = Sgn.SgU, stride = 1, es = 0, en = 0, utf8 = true, ek = IbEK.EkScalar, di = 0) }
## #1861: the element layout of the `[u8]` that `bytes(s)` answers — bytes, unsigned, at stride 1, with
## no spelled element (`es`/`en` are 0, as a `str`'s) and no UTF-8 invariant. A view local bound to one
## keeps `en` 0, which no spelled element has (`ib_view_elem_in` refuses an empty span), and
## `ib_view_place` reads it back as this layout.
ib_bytes_el := fn() -> IbVEl { IbVEl(ty = Kty.KI8, sg = Sgn.SgU, stride = 1, es = 0, en = 0, utf8 = false, ek = IbEK.EkScalar, di = 0) }
## Whether `[ts, ts+tn)` spells `str`.
ib_spells_str := fn(src : ptr(u8), ts : usize, tn : usize) -> bool { tn == 3 and str_at((src + ts), 3) == "str" }
ib_view_st := fn() -> IbSt { IbSt(di = 0, s = 0, n = 0, size = 16, align = 8) }
ib_view_ptr_fld := fn() -> IbFld { IbFld(off = ByteOff(0), ty = Kty.KPtr, sg = Sgn.SgNone, be = false) }
ib_view_len_fld := fn() -> IbFld { IbFld(off = ByteOff(8), ty = Kty.KI64, sg = Sgn.SgU, be = false) }

## The element type spelled inside a view annotation `[T]` or `Slice(T)` (`lower_layout`'s one answer);
## `None` for any other type.
ib_view_elem_span := fn(src : ptr(u8), ts : usize, tn : usize) -> Option(IbSpan) {
  sp := lower_layout::view_elem_span(src, ts, tn)
  if sp.n == 0 { return Option(IbSpan).None }
  Option(IbSpan).Some(IbSpan(s = sp.s, n = sp.n))
}
## The element layout of a view of `[es, es+en)`: a kernel scalar whose stride is its own width (the
## same narrowness as `ib_arr_of`; `[mut T]` and an aggregate element are not built).
ib_view_elem := fn(bp : ptr(mut IbB), in out a : rt::Arena, es : usize, en : usize) -> Option(IbVEl) {
  bv : IbB = deref(bp)
  so : Option(IbVEl) = ib_view_elem_in(bv.decls, bv.src, a, es, en)
  match so { Some(el) => { return so }; None => {} }
  ib_vel_mem(bp, a, es, en)
}
ib_view_elem_in := fn(decls : ptr(rt::Vec), src : ptr(u8), in out a : rt::Arena, es : usize, en : usize) -> Option(IbVEl) {
  if en == 0 { return Option(IbVEl).None }
  ## A view of `str`: each element is a two-word pair, read as a view of its own (`views.al`'s `ib_pair_elem_value`), so it
  ## has no kernel type.
  if ib_spells_str(src, es, en) {
    return Option(IbVEl).Some(IbVEl(ty = Kty.KNone, sg = Sgn.SgNone, stride = 16, es = es, en = en, utf8 = false, ek = IbEK.EkPair, di = 0))
  }
  ko : Option(IbKS) = ib_elem_ks(decls, src, es, en)
  mut k : IbKS = IbKS(ty = Kty.KNone, sg = Sgn.SgNone)
  match ko { Some(x) => { k = x }; None => { return Option(IbVEl).None } }
  stride := lower_layout::layout_elem_stride_bytes(decls, src, es, en, a)
  if stride != usize(kty_bytes(k.ty)) { return Option(IbVEl).None }
  Option(IbVEl).Some(IbVEl(ty = k.ty, sg = k.sg, stride = stride, es = es, en = en, utf8 = false, ek = IbEK.EkScalar, di = 0))
}
## The element layout of the view TYPE spelled `[ts, ts+tn)` (a parameter's, a result's or an
## annotation's), when the builder builds that view (#1622); `None` for any other type.
ib_view_type_elem := fn(decls : ptr(rt::Vec), src : ptr(u8), in out a : rt::Arena, ts : usize, tn : usize) -> Option(IbVEl) {
  if tn == 0 { return Option(IbVEl).None }
  if ib_spells_str(src, ts, tn) { return Option(IbVEl).Some(ib_str_el()) }
  ## A signature's span is the type's head (`Slice`); `sig_type_span` restores the whole spelling.
  tw := lower_layout::sig_type_span(src, ts, tn)
  sp := lower_layout::view_elem_span(src, tw.s, tw.n)
  if sp.n == 0 { return Option(IbVEl).None }
  ib_view_elem_in(decls, src, a, sp.s, sp.n)
}
## Is `e` a view local bound as a pair of its own, not as the library's struct `Slice(T)`? `ib_by_place_arg` names no
## place for such a one.
ib_pair_local := fn(bp : ptr(mut IbB), e : ptr(Expr)) -> bool {
  match deref(e) {
    Expr::Var(s, n) => {
      if ib_names_global(bp, s, n) { return false }
      bd : IbBind = ib_lookup(bp, s, n)
      match bd {
        BdView(wf, wes, wen) => { true }
        BdStr(sf) => { true }
        BdAgg(fr, sd, ts, tn) => { false }
        BdArr(af, ats, atn) => { false }
        BdArrI(xf, xn, xes, xen) => { false }
        BdArrRef(qv, qn, qes, qel) => { false }
        BdRef(rv, rsd, rts, rtn) => { false }
        BdVal(v, vts, vtn) => { false }
        BdMem(mf, mns) => { false }
        BdMemRef(mrv, mrn) => { false }
        BdNone => { false }
      }
    }
    Expr::Num | Expr::BoolLit | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit | Expr::Field
      | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try
      | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast
      | Expr::Loop => { false }
  }
}
## The address of the local view of `str`s `e` for an `out` / `in out` parameter bound to the type argument `t`.
ib_str_view_arg := fn(bp : ptr(mut IbB), in out a : rt::Arena, t : IbSpan, e : ptr(Expr)) -> Option(VRegId) {
  if not ib_pair_local(bp, e) { return Option(VRegId).None }
  wo : Option(IbView) = ib_view_place(bp, a, e)
  to : Option(IbVEl) = ib_view_ty_el(bp, a, t.s, t.n)
  match wo {
    Some(w) => {
      match to {
        Some(el) => {
          if el.utf8 or el.en != 3 or not ib_vel_same(ib_view_el(w), el) or not ib_spells_str(ib_b_src(bp), el.es, el.en) { return Option(VRegId).None }
          ib_cross_view(bp, el)
          return Option(VRegId).Some(ib_addr_obj(bp, a, w.fr))
        }
        None => {}
      }
    }
    None => {}
  }
  Option(VRegId).None
}
## The view local an index or field base names (`s[i]`, `s.len`). Answers `None` without refusing.
ib_view_place := fn(bp : ptr(mut IbB), in out a : rt::Arena, b : ptr(Expr)) -> Option(IbView) {
  match deref(b) {
    Expr::Var(s, n) => {
      if ib_names_global(bp, s, n) { return Option(IbView).None }
      bd : IbBind = ib_lookup(bp, s, n)
      match bd {
        BdView(wf, wes, wen) => {
          if wen == 0 { return Option(IbView).Some(ib_view_at(wf, ib_bytes_el())) }
          elo : Option(IbVEl) = ib_view_elem(bp, a, wes, wen)
          match elo { Some(el) => { return Option(IbView).Some(ib_view_at(wf, el)) }; None => {} }
        }
        BdStr(sf) => { return Option(IbView).Some(ib_view_at(sf, ib_str_el())) }
        BdArr(af, ats, atn) => {}
        BdArrI(xf, xn, xes, xen) => {}
        BdArrRef(qv, qn, qes, qel) => {}
        BdRef(rv, rsd, rts, rtn) => {}
        BdNone => {}
        BdVal(v, vts, vtn) => {}
        ## A local of the library's struct `Slice(T)` is the same pair.
        BdAgg(fr, sd, ts, tn) => {
          seo : Option(IbVEl) = ib_st_view_el(bp, a, ts, tn)
          match seo { Some(el) => { return Option(IbView).Some(ib_view_at(fr, el)) }; None => {} }
        }
        BdMem(mf, mns) => {}
        BdMemRef(mrv, mrn) => {}
      }
    }
    Expr::Num | Expr::BoolLit | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit | Expr::Field
      | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try
      | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast
      | Expr::Loop => {}
  }
  Option(IbView).None
}

## A view VALUE in memory (#1622): the frame object holding its `{ptr, len}` pair, whether the builder
## made that object for this value alone (a range's or a call result's fresh object may be bound or
## passed directly; a local's must be copied), and its element layout. Flat for the frozen seed (#912).
IbVObj := struct { fr : FrameId, fresh : bool, ty : Kty, sg : Sgn, stride : usize, es : usize, en : usize, utf8 : bool, ek : IbEK, di : usize }
ib_vobj := fn(fr : FrameId, fresh : bool, el : IbVEl) -> IbVObj { IbVObj(fr = fr, fresh = fresh, ty = el.ty, sg = el.sg, stride = el.stride, es = el.es, en = el.en, utf8 = el.utf8, ek = el.ek, di = el.di) }
## Two element layouts describe the same view type (a view of one may stand where the other is due); a
## `str` is not a `[u8]` (Types §7: its bytes carry the UTF-8 invariant).
ib_vel_same := fn(x : IbVEl, y : IbVEl) -> bool { kty_eq(x.ty, y.ty) and sgn_eq(x.sg, y.sg) and x.stride == y.stride and x.utf8 == y.utf8 and ib_ek_eq(x.ek, y.ek) and x.di == y.di }
ib_ek_eq := fn(x : IbEK, y : IbEK) -> bool {
  match x {
    IbEK.EkScalar => { match y { IbEK.EkScalar => { true }; IbEK.EkPair | IbEK.EkAgg => { false } } }
    IbEK.EkPair => { match y { IbEK.EkPair => { true }; IbEK.EkScalar | IbEK.EkAgg => { false } } }
    IbEK.EkAgg => { match y { IbEK.EkAgg => { true }; IbEK.EkScalar | IbEK.EkPair => { false } } }
  }
}
## Is the element a pair of its own: a `str` (`ib_view_elem_in`) or another view (`ib_vel_mem`)?
ib_vel_pair := fn(x : IbVEl) -> bool { ib_ek_pair(x.ek) }
## Is the element a struct or an enum?
ib_vel_agg := fn(x : IbVEl) -> bool { ib_ek_eq(x.ek, IbEK.EkAgg) }
## Is an `out` / `in out` view of `el` passed as the library's struct: elements that are structs, enums, views, or
## scalars no kernel type names (a brand, a function value)?
ib_vel_by_ref := fn(src : ptr(u8), el : IbVEl) -> bool {
  match el.ek {
    IbEK.EkAgg => { true }
    IbEK.EkPair => { el.di != 0 }
    IbEK.EkScalar => {
      if el.utf8 or el.en == 0 { return false }
      ko : Option(IbKS) = ib_name_ks(src, el.es, el.en)
      match ko { Some(k) => { false }; None => { true } }
    }
  }
}
## Does x86_64's legacy emitter bind an `out` / `in out` view of `el` as a copy of the pair (`known_scalar_slice` in
## `src/lower.al`), so that no caller sees it change?
ib_vel_legacy_copy := fn(src : ptr(u8), el : IbVEl) -> bool {
  if el.utf8 or el.en == 0 { return false }
  w := str_at((src + el.es), el.en)
  w == "str" or w == "u64" or w == "usize" or w == "i64" or w == "isize" or w == "f64"
}
ib_vobj_el := fn(w : IbVObj) -> IbVEl { IbVEl(ty = w.ty, sg = w.sg, stride = w.stride, es = w.es, en = w.en, utf8 = w.utf8, ek = w.ek, di = w.di) }
## Bind `[ns, ns+nl)` to the view in frame object `fr` of element layout `el`: a `str`, or a slice.
ib_bind_view_el := fn(bp : ptr(mut IbB), in out a : rt::Arena, ns : usize, nl : usize, fr : FrameId, el : IbVEl) {
  if el.utf8 { ib_bind_str(bp, a, ns, nl, fr) } else { ib_bind_view(bp, a, ns, nl, fr, el.es, el.en) }
}

## The element layout of the view the call `[cs, cs+cl)(ah)` returns, when the builder builds that result: a
## plain callee's declared one, or the `str` or view a generic's instance returns (slices 20 and 26).
ib_call_view_el := fn(bp : ptr(mut IbB), in out a : rt::Arena, cs : usize, cl : usize, na : usize, ah : Option(ptr(mut Arg))) -> Option(IbVEl) {
  ce : IbCallee = ib_callee_of(bp, a, cs, cl, na, ah)
  match ce {
    CeFn(di) => {
      d : Decl = deref(ib_decl_ptr(ib_b_decls(bp), usize(di)))
      return ib_view_ty_el(bp, a, d.ret_ts, d.ret_tl)
    }
    CeGen(g) => {}
    CeNo(c) => {}
  }
  fo : Option(IbFull) = ib_omitted(bp, a, cs, cl, na, ah)
  match fo { Some(fc) => { return ib_gen_view_el(bp, a, fc.di, fc.na, Option(ptr(mut Arg)).Some(fc.ah)) }; None => {} }
  match ce { CeGen(g2) => { return ib_gen_view_el(bp, a, usize(g2), na, ah) }; CeFn(d2) => {}; CeNo(c2) => {} }
  Option(IbVEl).None
}
## The element layout of the view `ra` a generic's instance returns to this body, which takes it as a view unless it
## is being built with such results as the library's struct (`vr_struct`).
ib_gen_ret_view := fn(bp : ptr(mut IbB), in out a : rt::Arena, ra : IbSpan) -> Option(IbVEl) {
  bv : IbB = deref(bp)
  if bv.vr_struct { return Option(IbVEl).None }
  eo : Option(IbVEl) = ib_inst_ret_view_el(bp, a, ra.s, ra.n)
  match eo { Some(e) => { ib_b_saw_vr(bp) }; None => {} }
  eo
}
## The element layout of the `str` or view the call of generic `di` returns, if it returns one; asking emits
## nothing.
ib_gen_view_el := fn(bp : ptr(mut IbB), in out a : rt::Arena, di : usize, na : usize, ah : Option(ptr(mut Arg))) -> Option(IbVEl) {
  d : Decl = deref(ib_decl_ptr(ib_b_decls(bp), di))
  if d.ret_tl == 0 or na != d.arity { return Option(IbVEl).None }
  g : IbGenSub = ib_call_inst(bp, a, di, ah)
  rao : Option(IbSpan) = ib_inst_ret_arg(ib_b_decls(bp), ib_b_src(bp), g, d, a)
  match rao { Some(ra) => { if ib_targ_str(ib_b_decls(bp), ib_b_src(bp), ra.s, ra.n) { return Option(IbVEl).Some(ib_str_el()) }; return ib_gen_ret_view(bp, a, ra) }; None => {} }
  Option(IbVEl).None
}
## Is `deref(pe)`, the expression `e`, a `str`? Asking emits nothing.
ib_deref_is_str := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), pe : ptr(Expr)) -> bool {
  po : Option(IbSpan) = ib_deref_pointee_of(bp, a, e, pe)
  match po { Some(ps) => { ib_targ_str(ib_b_decls(bp), ib_b_src(bp), ps.s, ps.n) }; None => { false } }
}
## Slice 20: `deref(pe)` of a `str` pointee, read whole into a fresh pair, as an aggregate one is (#1723).
ib_view_deref := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), pe : ptr(Expr)) -> Option(IbVObj) {
  pvo : Option(VRegId) = ib_bx(bp, a, pe)
  match pvo {
    Some(pv) => {
      if not kty_is_ptr(vreg_ty(ib_b_f(bp), usize(pv))) { ib_refuse_expr(bp, e, NyWhy.NwDisagree); return Option(IbVObj).None }
      fr := ib_new_obj(bp, a, ib_view_st())
      opv := o_vreg(pv)
      ib_copy_into(bp, a, fr, opv, 16)
      fn_set_deref_whole(ib_b_f(bp))
      Option(IbVObj).Some(ib_vobj(fr, true, ib_str_el()))
    }
    None => { Option(IbVObj).None }
  }
}
## Does some arm of the chain `arms` have a value that is a view by its form (`ib_is_view_expr`)?
ib_arms_view := fn(bp : ptr(mut IbB), in out a : rt::Arena, arms : Option(ptr(mut Arm))) -> bool {
  mut g : Option(ptr(mut Arm)) = arms
  loop {
    match g {
      Some(gq) => {
        arm := deref(ast::arm_p(gq))
        if not stmt_any(arm.body_stmts) and expr_present(arm.body) and ib_is_view_expr(bp, a, arm.body) { return true }
        g = arm.next
      }
      None => { break }
    }
  }
  false
}
## Is `e` a view by its form — a range slice, a name bound to a view, or a call whose callee's declared
## result is a view the builder builds — so the view paths own it? Asking emits nothing.
ib_is_view_expr := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr)) -> bool {
  match deref(e) {
    Expr::Slice(sb, lo, hi) => { true }
    Expr::Var(s, n) => {
      vo : Option(IbVEl) = ib_view_expr_el(bp, a, e)
      match vo {
        Some(v) => { true }
        None => {
          co : Option(ptr(Expr)) = ib_const_str(bp, e)
          match co { Some(cl) => { true }; None => { false } }
        }
      }
    }
    Expr::Call(cs, cl, na, ah) => {
      if ib_is_str_at(bp, cs, cl) or ib_is_bytes(bp, cs, cl) { return true }
      vo : Option(IbVEl) = ib_call_view_el(bp, a, cs, cl, na, ah)
      match vo { Some(v) => { true }; None => { false } }
    }
    Expr::StrLit(ss, sl, lbl, ps, pn) => { true }
    Expr::If(ic, it, ix) => { ib_is_view_expr(bp, a, it) or ib_is_view_expr(bp, a, ix) }
    Expr::StructLit(ls, ll, lnf, lfh) => {
      lo : Option(IbVEl) = ib_view_lit_el(bp, a, ls, ll, lnf)
      match lo { Some(l) => { true }; None => { false } }
    }
    Expr::Match(ms, marms) => { ib_arms_view(bp, a, marms) }
    ## IR-36: `unchecked str_at(p, n)` — the view its operand is.
    Expr::Unchecked(inner) => { ib_is_view_expr(bp, a, inner) }
    Expr::Field(fb, ffs, ffl) => {
      co : Option(ptr(Expr)) = ib_const_str_field(bp, fb, ffs, ffl)
      match co { Some(cl) => { return true }; None => {} }
      xo : Option(IbVF) = ib_view_fld_of(bp, a, fb, ffs, ffl)
      match xo { Some(x) => { true }; None => { ib_is_st_view(bp, a, e) } }
    }
    Expr::Index(xb, xi) => {
      peo : Option(IbVEl) = ib_pair_elem(bp, a, xb)
      match peo { Some(pe) => { true }; None => { ib_is_st_view(bp, a, e) } }
    }
    Expr::Bitcast(inner, ts, tl) => {
      bo : Option(IbVEl) = ib_view_bytes_el(bp, a, ts, tl)
      match bo { Some(l) => { ib_is_view_expr(bp, a, inner) }; None => { false } }
    }
    Expr::Deref(pe) => { ib_deref_is_str(bp, a, e, pe) or ib_is_st_view(bp, a, e) }
    Expr::Try(ti) => { ib_is_st_view(bp, a, e) }
    Expr::Num | Expr::BoolLit | Expr::Bin
      | Expr::EnumLit | Expr::AddrOf | Expr::ArrayLit
      | Expr::FloatLit | Expr::CompField | Expr::Lambda | Expr::FnRef => { false }
    Expr::Loop(lb) => {
      lo : Option(IbVEl) = ib_loop_view_el(bp, a, e)
      match lo { Some(l) => { true }; None => { false } }
    }
  }
}

## #1758 (IR-33): `Slice(T)(ptr = p, len = n)` — a view built from its two words. Stdlib appendix §3.5
## declares the slice as the library pair `Slice := fn(T : type) -> type { struct { ptr : ptr(T), len :
## usize } }`, so the literal IS the view's `{ptr, len}` pair (`ptr` at byte 0, `len` at byte 8, Types
## §6.1 declaration order) — the layout every view local already has here. Taken only when the literal's
## type is the view `lower_layout::view_elem_span` reads off `Slice(…)` AND the struct the name resolves
## to declares exactly that pair, in that order, with both fields written: a program declaring its own
## `Slice` of another shape keeps its refusal. The element must be one the builder builds a view of.
ib_view_lit_el := fn(bp : ptr(mut IbB), in out a : rt::Arena, ls : usize, ll : usize, nf : usize) -> Option(IbVEl) {
  if nf != 2 { return Option(IbVEl).None }
  bv : IbB = deref(bp)
  src := bv.src
  lsp : IbSpan = ib_sp(bp, a, ls, ll)?
  full : IbSpan = ib_type_span_full(src, lsp.s, lsp.n)
  es := lower_layout::view_elem_span(src, full.s, full.n)
  if es.n == 0 or str_at((src + full.s), 6) != "Slice(" { return Option(IbVEl).None }
  if not ib_slice_is_pair(bp, full.s, full.n) { return Option(IbVEl).None }
  ib_view_elem(bp, a, es.s, es.n)
}
## Does the `Slice` that `[s, s+n)` spells declare exactly `ptr : ptr(…)` then `len : usize`, as the library's does?
ib_slice_is_pair := fn(bp : ptr(mut IbB), s : usize, n : usize) -> bool {
  src := ib_b_src(bp)
  bn := lower_layout::base_type_name(src, s, n)
  sdi := lower_layout::struct_decl_of(ib_b_decls(bp), src, bn.s, bn.n)
  if sdi < 0 { return false }
  d : Decl = deref(ib_decl_ptr(ib_b_decls(bp), usize(sdi)))
  if not d.is_generic { return false }
  ## Exactly `ptr : ptr(…)` then `len : usize`.
  mut f := d.fields_head
  mut k : usize = 0
  loop {
    match f {
      Some(fq) => {
        fd := deref(ast::fld_p(fq))
        ## A field's type span is its head (`ptr`); `ib_ptr_type_span` restores the `( … )` group.
        pts : IbSpan = ib_ptr_type_span(src, fd.ts, fd.tl)
        if k == 0 and not (fd.nl == 3 and str_at((src + fd.ns), 3) == "ptr" and pts.n > 4 and str_at((src + pts.s), 4) == "ptr(") { return false }
        if k == 1 and not (fd.nl == 3 and str_at((src + fd.ns), 3) == "len" and fd.tl == 5 and str_at((src + fd.ts), 5) == "usize") { return false }
        if k > 1 { return false }
        k = k + 1
        f = fd.next
      }
      None => { break }
    }
  }
  k == 2
}
## The view literal `e` (`ib_view_lit_el`) into a fresh `{ptr, len}` object: the pointer, then the
## length, each built at its field's kernel type and stored in source order of the declaration (the
## parser hands the written fields over in declaration order).
ib_view_lit := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), ls : usize, ll : usize, nf : usize, fh : Option(ptr(mut Arg))) -> Option(IbVObj) {
  elo : Option(IbVEl) = ib_view_lit_el(bp, a, ls, ll, nf)
  match elo {
    Some(el) => {
      match fh {
        Some(pq) => {
          pa := deref(arg_p(pq))
          match pa.next {
            Some(lq) => {
              la := deref(arg_p(lq))
              mut pvo : Option(VRegId) = Option(VRegId).None
              if ib_is_addr_of_index(pa.e) { pvo = ib_view_lit_elem_ptr(bp, a, pa.e, el) } else { pvo = ib_value_ctx(bp, a, pa.e, IbKS(ty = Kty.KPtr, sg = Sgn.SgNone)) }
              match pvo {
                Some(pv) => {
                  lvo : Option(VRegId) = ib_value_ctx(bp, a, la.e, ib_ks_i64(Sgn.SgU))
                  match lvo {
                    Some(lv) => {
                      fr := ib_new_obj(bp, a, ib_view_st())
                      ib_store_field(bp, a, fr, ib_view_ptr_fld(), pv)
                      ib_store_field(bp, a, fr, ib_view_len_fld(), lv)
                      return Option(IbVObj).Some(ib_vobj(fr, true, el))
                    }
                    None => {}
                  }
                }
                None => {}
              }
            }
            None => {}
          }
        }
        None => {}
      }
    }
    None => {}
  }
  Option(IbVObj).None
}

## The view value `e`, at the element layout `want` its position gives it (an annotation, a parameter,
## a result) when it gives one. Built (a range, a call), or the view local it names. A refusal is
## located at `e` and answers `None`.
##
## A range is built over a whole fixed array local — annotated, or unannotated with a spelled element
## (`BdArrI`) — of any kernel-scalar element, at that element's own stride (Types §6.4), with LITERAL
## bounds `0 <= lo <= hi <= N`: proved in range, so no sub-slice check is owed (Stdlib appendix §3.5:
## sub-slicing is bounds-checked). Any other bound, and a range of a view local, is checked (`ib_sub_view`).
ib_view_value := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), want : Option(IbVEl)) -> Option(IbVObj) {
  if ib_b_failed(bp) or ib_diverging_call(bp, a, e) { return Option(IbVObj).None }
  mut got : Option(IbVObj) = Option(IbVObj).None
  match deref(e) {
    Expr::Slice(sb, lo, hi) => {
      got = ib_view_range(bp, a, e, sb, lo, hi, want)
      match got { Some(gw) => { ib_mark_view(bp, ib_vobj_el(gw)) }; None => {} }
    }
    Expr::Var(s, n) => {
      wo : Option(IbView) = ib_view_place(bp, a, e)
      match wo {
        Some(w) => { got = Option(IbVObj).Some(IbVObj(fr = w.fr, fresh = false, ty = w.ty, sg = w.sg, stride = w.stride, es = w.es, en = w.en, utf8 = w.utf8, ek = w.ek, di = w.di)) }
        None => {
          co : Option(ptr(Expr)) = ib_const_str(bp, e)
          match co { Some(cl) => { got = ib_view_value(bp, a, cl, want) }; None => { got = ib_ref_view_value(bp, a, e) } }
        }
      }
    }
    Expr::Call(cs, cl, na, ah) => {
      if ib_is_str_at(bp, cs, cl) { got = ib_view_str_at(bp, a, e, na, ah) } else if ib_is_bytes(bp, cs, cl) { got = ib_view_bytes(bp, a, e, na, ah) } else {
        vo : Option(IbVEl) = ib_call_view_el(bp, a, cs, cl, na, ah)
        match vo {
          Some(vel) => {
            co : CallOut = ib_call(bp, a, e, cs, cl, na, ah)
            match co {
              CoAgg(rf) => { got = Option(IbVObj).Some(ib_vobj(rf, true, vel)) }
              CoRefused => { return Option(IbVObj).None }
              CoValue(cv) => {}
              CoVoid => {}
            }
          }
          None => {}
        }
      }
    }
    Expr::StrLit(ss, sl, lbl, ps, pn) => { got = ib_view_strlit(bp, a, ss, sl, lbl) }
    Expr::StructLit(ls, ll, lnf, lfh) => { got = ib_view_lit(bp, a, e, ls, ll, lnf, lfh); ib_cross_got(bp, got) }
    ## #2001: the view field of a struct place, its pair copied out.
    Expr::Field(fb, ffs, ffl) => {
      co : Option(ptr(Expr)) = ib_const_str_field(bp, fb, ffs, ffl)
      match co {
        Some(cl) => { got = ib_view_value(bp, a, cl, want) }
        None => { got = ib_view_fld_value(bp, a, fb, ffs, ffl); ib_cross_got(bp, got) }
      }
    }
    Expr::If(ic, it, ix) => { got = ib_view_if(bp, a, IbIfE(c = ic, t = it, x = ix), want) }
    ## IR-36: `unchecked <view>` (`unchecked str_at(p, n)`) — its operand's view, built inside the
    ## `unchecked` region, as `ib_bx` builds a scalar operand.
    Expr::Unchecked(inner) => {
      ou := ib_b_unch(bp)
      it := inst0(Op.OpUnch)
      k := emit(ib_b_f(bp), a, it)
      ib_b_set_unch(bp, true)
      got = ib_view_value(bp, a, inner, want)
      ib_b_set_unch(bp, ou)
      ib_plain(bp, a, Op.OpEnd)
    }
    Expr::Match(ms, marms) => { got = ib_view_match(bp, a, ms, marms) }
    Expr::Index(xb, xi) => {
      got = ib_pair_elem_value(bp, a, e, xb, xi)
      ib_cross_got(bp, got)
      if not ib_b_failed(bp) { match got { Some(gw) => {}; None => { got = ib_st_elem_view_value(bp, a, e, xb) } } }
    }
    Expr::Bitcast(inner, ts, tl) => { got = ib_view_bitcast(bp, a, inner, ts, tl) }
    Expr::Deref(pe) => { if ib_deref_is_str(bp, a, e, pe) { got = ib_view_deref(bp, a, e, pe) } }
    Expr::Num | Expr::BoolLit | Expr::Bin
      | Expr::EnumLit | Expr::AddrOf | Expr::ArrayLit | Expr::Try
      | Expr::FloatLit | Expr::CompField | Expr::Lambda | Expr::FnRef => {}
    Expr::Loop(lb) => {
      mut elo : Option(IbVEl) = want
      match want { Some(w) => {}; None => { elo = ib_loop_view_el(bp, a, e) } }
      match elo {
        ## a `[u8]` with no spelled element (`ib_bytes_el`) is not carried
        Some(lel) => { if lel.utf8 or lel.en != 0 { got = Option(IbVObj).Some(ib_vobj(ib_view_loop(bp, a, lb, lel), true, lel)) } }
        None => {}
      }
    }
  }
  if ib_b_failed(bp) or ib_b_term(bp) { return Option(IbVObj).None }
  match got { Some(gw) => {}; None => { got = ib_st_view_value(bp, a, e) } }
  if ib_b_failed(bp) or ib_b_term(bp) { return Option(IbVObj).None }
  match got {
    Some(gw) => {
      match want {
        Some(wl) => { if not ib_vel_same(wl, ib_vobj_el(gw)) { ib_refuse_expr(bp, e, NyWhy.NwDisagree); return Option(IbVObj).None } }
        None => {}
      }
      return got
    }
    None => {}
  }
  ib_refuse_expr(bp, e, NyWhy.NwOutside)
  Option(IbVObj).None
}
## `bitcast([ts, ts+tl), inner)` between a `str` and a view of bytes (Memory §4.5): the two hold one
## `{ptr, len}` pair over the same bytes (Types §7), so the value is the operand's pair at the other
## element layout. `None` for any other target or operand.
ib_view_bitcast := fn(bp : ptr(mut IbB), in out a : rt::Arena, inner : ptr(Expr), ts : usize, tl : usize) -> Option(IbVObj) {
  eo : Option(IbVEl) = ib_view_bytes_el(bp, a, ts, tl)
  match eo {
    Some(el) => {
      if ib_is_view_expr(bp, a, inner) {
        wo : Option(IbVObj) = ib_view_value(bp, a, inner, Option(IbVEl).None)
        match wo { Some(w) => { if ib_vel_bytes(ib_vobj_el(w)) { return Option(IbVObj).Some(ib_vobj(w.fr, w.fresh, el)) } }; None => {} }
      }
    }
    None => {}
  }
  Option(IbVObj).None
}
## Is the element an unsigned byte, a `str`'s or a `[u8]`'s?
ib_vel_bytes := fn(x : IbVEl) -> bool { x.stride == 1 and kty_eq(x.ty, Kty.KI8) and sgn_eq(x.sg, Sgn.SgU) }
## The element layout of the view type spelled `[ts, ts+tl)` when it is a `str` or a view of `u8`.
ib_view_bytes_el := fn(bp : ptr(mut IbB), in out a : rt::Arena, ts : usize, tl : usize) -> Option(IbVEl) {
  eo : Option(IbVEl) = ib_view_type_elem(ib_b_decls(bp), ib_b_src(bp), a, ts, tl)
  match eo { Some(el) => { if ib_vel_bytes(el) { return eo } }; None => {} }
  Option(IbVEl).None
}
## The two-word pair at address `q`, in an object of its own.
ib_pair_at := fn(bp : ptr(mut IbB), in out a : rt::Arena, q : VRegId) -> FrameId {
  fr := ib_new_obj(bp, a, ib_view_st())
  oq := o_vreg(q)
  ib_copy_into(bp, a, fr, oq, 16)
  fr
}
## A `str` literal (#1576): its decoded bytes enter the program's literal table (`prog_lit`), and the
## view is that entry's address and its byte length in a fresh object — docs/ir.md §4's `addr @rodata`
## plus a length. An `embed(path)` literal (label residue at or above `parser::embed_label_base`) is not
## built: its bytes are not the source's. Nor is a literal with a simple escape Grammar §2.4 does not
## list, `\u{H…}` among them (#1676): the parser decodes it as the byte after the backslash, so building
## it would turn the twins' StrLit trap (#1184) into that wrong length. The refusal, located at the
## literal by `ib_view_value`, is lifted when the parser decodes `\u{…}` per Grammar §2.4 and refuses
## the escapes §2.4 does not list.
ib_view_strlit := fn(bp : ptr(mut IbB), in out a : rt::Arena, ss : usize, sl : usize, lbl : usize) -> Option(IbVObj) {
  po : Option(VRegId) = ib_strlit_addr(bp, a, ss, sl, lbl)
  match po {
    Some(pa) => {
      fr := ib_new_obj(bp, a, ib_view_st())
      ib_store_field(bp, a, fr, ib_view_ptr_fld(), pa)
      lv := ib_konst(bp, a, ib_ks_i64(Sgn.SgU), i64(sl))
      ib_store_field(bp, a, fr, ib_view_len_fld(), lv)
      return Option(IbVObj).Some(ib_vobj(fr, true, ib_str_el()))
    }
    None => {}
  }
  Option(IbVObj).None
}
## The address of a `str` literal's entry in the program's literal table, or `None` for a literal
## `ib_view_strlit` builds no view of (see there). The caller refuses.
ib_strlit_addr := fn(bp : ptr(mut IbB), in out a : rt::Arena, ss : usize, sl : usize, lbl : usize) -> Option(VRegId) {
  if lbl % 1000000 >= parser::embed_label_base { return Option(VRegId).None }
  src := ib_b_src(bp)
  ## `sb_byte` stores a word per byte, so the buffer keeps 8 bytes of slack past the last one.
  mut sb := rt::strbuf(a, sl + 8)
  mut i : usize = 0
  mut n : usize = 0
  while n < sl {
    lb : lower_layout::LitByte = lower_layout::str_lit_byte(src, ss, i)
    if lb.w == 2 and not lower_layout::str_lit_esc_listed(src, ss, i) { return Option(VRegId).None }
    k := rt::push_byte(sb, lb.b)
    i = i + lb.w
    n = n + 1
  }
  lo := prog_lit(ib_b_p(bp), a, rt::strbuf_base(sb), sl, lbl)
  pa := ib_fresh(bp, a, IbKS(ty = Kty.KPtr, sg = Sgn.SgNone))
  mut ai := inst0(Op.OpAddrSym)
  ai.ty = Kty.KPtr
  set_dst(ai, pa)
  set_a(ai, lo)
  i1 := emit(ib_b_f(bp), a, ai)
  Option(VRegId).Some(pa)
}
## IR-36: is `[cs, cs+cl)` the built-in `str_at` — the one predicate every name-keyed site asks
## (`lower_layout::intrinsic_callee`, #1434), so a program's own `str_at` is a call to that declaration
## here exactly as in the legacy lowering (`lower::is_strat_call`)?
ib_is_str_at := fn(bp : ptr(mut IbB), cs : usize, cl : usize) -> bool {
  lower_layout::intrinsic_callee(ib_b_decls(bp), ib_b_src(bp), cs, cl) == "str_at"
}
## IR-36: `str_at(p, n)` (Stdlib appendix §3.6) — the `str` view of the `n` bytes at `p`, no copy: `p`
## and `n`, evaluated left to right, stored as the `{ptr, len}` pair of a fresh view object, which is the
## pair the legacy lowering pushes (`lower::emit_strat_pair`). The appendix declares `in p : usize`;
## src/ passes a `ptr(u8)`, which `check` accepts there (#529), and only that pointer form is built. A
## `usize` address is an integer-to-pointer crossing (Memory §4.5) the builder does not build, so it is
## refused under its own cause. The `unchecked` the call requires is sema's to
## enforce; a built call inside one is in the `unchecked` region its `Unchecked` node opens.
ib_view_str_at := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), na : usize, ah : Option(ptr(mut Arg))) -> Option(IbVObj) {
  if na != 2 { ib_refuse_call(bp, e, NyWhy.NwOutside, Construct.ECallArity); return Option(IbVObj).None }
  a0 := deref(arg_at(ah, "argument list ended early"))
  a1 := deref(arg_at(a0.next, "argument list ended early"))
  ## #2293: a literal address (`str_at(0, 0)`, the empty view) takes the parameter's type, `in p : usize`.
  mut pvo : Option(VRegId) = Option(VRegId).None
  if vty_is_lit(sty_get_cur(a0.e)) { pvo = ib_value_ctx(bp, a, a0.e, ib_ks_i64(Sgn.SgU)) } else { pvo = ib_bx(bp, a, a0.e) }
  match pvo {
    Some(pv) => {
      ## The address must be a pointer or a pointer-width integer (the `usize` address form of
      ## Stdlib appendix §3.6, common at `str_at(src + off, n)` where `src` is `usize` --
      ## an integer-to-pointer crossing).
      pao : Option(VRegId) = ib_str_at_addr(bp, a, e, pv)
      match pao {
        Some(pa) => {
          lvo : Option(VRegId) = ib_value_ctx(bp, a, a1.e, ib_ks_i64(Sgn.SgU))
          match lvo {
            Some(lv) => {
              fr := ib_new_obj(bp, a, ib_view_st())
              ib_store_field(bp, a, fr, ib_view_ptr_fld(), pa)
              ib_store_field(bp, a, fr, ib_view_len_fld(), lv)
              return Option(IbVObj).Some(ib_vobj(fr, true, ib_str_el()))
            }
            None => {}
          }
        }
        None => {}
      }
    }
    None => {}
  }
  Option(IbVObj).None
}
## `str_at`'s first argument as a KPtr vreg: a pointer passes through; a pointer-width integer
## (the `usize` address the stdlib appendix declares) is cast via `bits` (Memory §4.5).
## A narrower integer or a non-integer is refused at `ECallStrAtAddr`.
ib_str_at_addr := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), pv : VRegId) -> Option(VRegId) {
  f := ib_b_f(bp)
  ty : Kty = vreg_ty(f, usize(pv))
  if kty_is_ptr(ty) { return Option(VRegId).Some(pv) }
  if not kty_is_int(ty) or kty_bytes(ty) != kty_bytes(Kty.KPtr) {
    ib_refuse_call(bp, e, NyWhy.NwOutside, Construct.ECallStrAtAddr)
    return Option(VRegId).None
  }
  pk := IbKS(ty = Kty.KPtr, sg = Sgn.SgNone)
  ppv := ib_fresh(bp, a, pk)
  i0 := e_width(f, a, Op.OpBits, Sgn.SgNone, Kty.KPtr, ty, ppv, pv)
  Option(VRegId).Some(ppv)
}
## #1861: is `[cs, cs+cl)` the built-in `bytes` — asked through the one name-keyed predicate
## (`lower_layout::intrinsic_callee`, #1434), so a program's own `bytes` stays a call to that declaration?
ib_is_bytes := fn(bp : ptr(mut IbB), cs : usize, cl : usize) -> bool {
  lower_layout::intrinsic_callee(ib_b_decls(bp), ib_b_src(bp), cs, cl) == "bytes"
}
## #1861: `bytes(s)` (Stdlib appendix §3.6, `bytes(in self) -> [u8]`) — the `[u8]` view of the same
## `{ptr, len}` pair as the `str` `s` (Types §7: a `str` is a view of UTF-8 bytes), no copy of the bytes.
## The operand is built as a `str` view and only its element layout changes (`ib_bytes_el`): the object
## is the operand's own, so a view local's object is shared exactly as naming the local shares it, and a
## binding copies it when it is not fresh (`ib_view_owned`). An operand that is not a `str` is refused
## (`ib_view_value`'s `want`), as is any other arity.
ib_view_bytes := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), na : usize, ah : Option(ptr(mut Arg))) -> Option(IbVObj) {
  if na != 1 { ib_refuse_call(bp, e, NyWhy.NwOutside, Construct.ECallArity); return Option(IbVObj).None }
  a0 := deref(arg_at(ah, "argument list ended early"))
  wo : Option(IbVObj) = ib_view_value(bp, a, a0.e, Option(IbVEl).Some(ib_str_el()))
  match wo {
    Some(w) => { return Option(IbVObj).Some(ib_vobj(w.fr, w.fresh, ib_bytes_el())) }
    None => {}
  }
  Option(IbVObj).None
}
## One operand of a `str` equality as the two words the compare reads: its address and its byte length.
IbStrW := struct { p : VRegId, n : VRegId }
## The operand `x` of the equality `e`, as its two words, read when it is built, before the other
## operand is. A literal gives them directly — its table address and its length — with no view object
## between: a name-table test (`t == "u8" or t == "u16" or …`) is the compiler's most frequent `str`
## equality, and an object cost each literal a store and a load per word at every compare. Any other
## operand is the view `ib_view_value` builds at `want`; a view of anything but `str` is refused at `e`.
ib_str_words := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), x : ptr(Expr), want : Option(IbVEl)) -> Option(IbStrW) {
  if ib_b_failed(bp) { return Option(IbStrW).None }
  match deref(x) {
    Expr::StrLit(ss, sl, lbl, ps, pn) => {
      po : Option(VRegId) = ib_strlit_addr(bp, a, ss, sl, lbl)
      match po {
        Some(pv) => {
          nv := ib_konst(bp, a, ib_ks_i64(Sgn.SgU), i64(sl))
          return Option(IbStrW).Some(IbStrW(p = pv, n = nv))
        }
        None => { ib_refuse_expr(bp, x, NyWhy.NwOutside); return Option(IbStrW).None }
      }
    }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit
      | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::ArrayLit | Expr::Index | Expr::Try
      | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef
      | Expr::Bitcast | Expr::Loop => {}
  }
  wo : Option(IbVObj) = ib_view_value(bp, a, x, want)
  match wo {
    Some(w) => {
      if not w.utf8 { k := ib_no_at(bp, e, Construct.EBinViewEq); return Option(IbStrW).None }
      nv := ib_load_field(bp, a, w.fr, ib_view_len_fld())
      pv := ib_load_field(bp, a, w.fr, ib_view_ptr_fld())
      return Option(IbStrW).Some(IbStrW(p = pv, n = nv))
    }
    None => {}
  }
  Option(IbStrW).None
}
## IR-36: `a == b` / `a != b` of two `str` views is by content (Stdlib appendix §3.6, STD-4): equal byte
## length and equal bytes, the rule `lib/base/str.al`'s `str_eq` and the legacy byte loop
## (`lower::emit_str_eq_core`) implement. Both operands are evaluated, left then right, then:
##   r = (la == lb); if r { i = 0; block X { loop T { if i >= la { br X }
##     if load u8 [gep pa, i, 1] != load u8 [gep pb, i, 1] { r = false; br X }; i = i + 1; br T } } }
## `i < la` holds at each read, and `la` is both lengths, so the reads are in both views and `i + 1`
## cannot overflow (a proven `wrap`, V10). A view of anything but `str` (`[u8]` included) is refused.
ib_bx_str_eq := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), b : AstBin, l : ptr(Expr), r : ptr(Expr)) -> Option(VRegId) {
  lo : Option(IbStrW) = ib_str_words(bp, a, e, l, Option(IbVEl).None)
  mut lw : IbStrW = IbStrW(p = VRegId(0), n = VRegId(0))
  match lo { Some(x) => { lw = x }; None => { return Option(VRegId).None } }
  ro : Option(IbStrW) = ib_str_words(bp, a, e, r, Option(IbVEl).Some(ib_str_el()))
  mut rw : IbStrW = lw
  match ro { Some(y) => { rw = y }; None => { return Option(VRegId).None } }
  f := ib_b_f(bp)
  u := ib_ks_i64(Sgn.SgU)
  la := lw.n
  lb := rw.n
  pa := lw.p
  pb := rw.p
  res := ib_fresh(bp, a, ib_bool_ks())
  ola := o_vreg(la)
  olb := o_vreg(lb)
  i1 := e_cmp(f, a, Cc.CcEq, Sgn.SgNone, Kty.KI64, res, ola, olb)
  ib_open_if(bp, a, res)
  iv := ib_konst(bp, a, u, 0)
  lx := new_label(f)
  lt := new_label(f)
  i2 := e_open(f, a, Op.OpBlock, lx)
  i3 := e_open(f, a, Op.OpLoop, lt)
  done := ib_fresh(bp, a, ib_bool_ks())
  oi := o_vreg(iv)
  ola2 := o_vreg(la)
  i4 := e_cmp(f, a, Cc.CcGe, Sgn.SgU, Kty.KI64, done, oi, ola2)
  odone := o_vreg(done)
  i5 := e_br(f, a, Op.OpBrIf, odone, lx)
  byte := IbFld(off = ByteOff(0), ty = Kty.KI8, sg = Sgn.SgU, be = false)
  qa := ib_gep(bp, a, pa, iv, 1)
  oqa := o_vreg(qa)
  xa := ib_load_at(bp, a, oqa, byte)
  qb := ib_gep(bp, a, pb, iv, 1)
  oqb := o_vreg(qb)
  xb := ib_load_at(bp, a, oqb, byte)
  diff := ib_fresh(bp, a, ib_bool_ks())
  oxa := o_vreg(xa)
  oxb := o_vreg(xb)
  i6 := e_cmp(f, a, Cc.CcNe, Sgn.SgNone, Kty.KI8, diff, oxa, oxb)
  ib_open_if(bp, a, diff)
  no := ib_konst(bp, a, ib_bool_ks(), 0)
  ib_mov(bp, a, res, no)
  ib_br(bp, a, lx)
  ib_plain(bp, a, Op.OpElse)
  ib_plain(bp, a, Op.OpEnd)
  one := o_imm(1)
  step := ib_proven(bp, a, Op.OpAdd, u, iv, one)
  ib_mov(bp, a, iv, step)
  ib_br(bp, a, lt)
  ib_plain(bp, a, Op.OpEnd)
  ib_plain(bp, a, Op.OpEnd)
  ib_plain(bp, a, Op.OpElse)
  ib_plain(bp, a, Op.OpEnd)
  if ib_bin_is_eq(b) { return Option(VRegId).Some(res) }
  ## `!=` is the negation of the same content test.
  neg := ib_fresh(bp, a, ib_bool_ks())
  ib_open_if(bp, a, res)
  t0 := ib_konst(bp, a, ib_bool_ks(), 0)
  ib_mov(bp, a, neg, t0)
  ib_plain(bp, a, Op.OpElse)
  t1 := ib_konst(bp, a, ib_bool_ks(), 1)
  ib_mov(bp, a, neg, t1)
  ib_plain(bp, a, Op.OpEnd)
  Option(VRegId).Some(neg)
}
## `a < b`, `<=`, `>`, `>=` of two `str` views (Stdlib appendix §2.6 `Ord`, §3.6): lexicographic over the
## bytes, each compared unsigned; where one is a prefix of the other, the shorter is the lesser. Both
## operands are evaluated, left then right, then the two words the predicate compares are chosen: the
## lengths, unless a byte differs, and then those bytes:
##   ca = la; cb = lb; i = 0
##   block X { loop T { if i >= la { br X }; if i >= lb { br X }
##     if load u8 [gep pa, i, 1] != load u8 [gep pb, i, 1] { ca = that; cb = that; br X }; i = i + 1; br T } }
##   ca <cc> cb, unsigned
## Both guards hold at each read, so the reads are in the views and `i + 1` cannot overflow (V10). A view
## of anything but `str` is refused.
ib_bx_str_order := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), cc : Cc, l : ptr(Expr), r : ptr(Expr)) -> Option(VRegId) {
  lo : Option(IbStrW) = ib_str_words(bp, a, e, l, Option(IbVEl).None)
  mut lw : IbStrW = IbStrW(p = VRegId(0), n = VRegId(0))
  match lo { Some(x) => { lw = x }; None => { return Option(VRegId).None } }
  ro : Option(IbStrW) = ib_str_words(bp, a, e, r, Option(IbVEl).Some(ib_str_el()))
  mut rw : IbStrW = lw
  match ro { Some(y) => { rw = y }; None => { return Option(VRegId).None } }
  f := ib_b_f(bp)
  u := ib_ks_i64(Sgn.SgU)
  ca := ib_fresh(bp, a, u)
  cb := ib_fresh(bp, a, u)
  ib_mov(bp, a, ca, lw.n)
  ib_mov(bp, a, cb, rw.n)
  iv := ib_konst(bp, a, u, 0)
  lx := new_label(f)
  lt := new_label(f)
  i1 := e_open(f, a, Op.OpBlock, lx)
  i2 := e_open(f, a, Op.OpLoop, lt)
  ib_str_order_guard(bp, a, iv, lw.n, lx)
  ib_str_order_guard(bp, a, iv, rw.n, lx)
  byte := IbFld(off = ByteOff(0), ty = Kty.KI8, sg = Sgn.SgU, be = false)
  qa := ib_gep(bp, a, lw.p, iv, 1)
  xa := ib_load_at(bp, a, o_vreg(qa), byte)
  qb := ib_gep(bp, a, rw.p, iv, 1)
  xb := ib_load_at(bp, a, o_vreg(qb), byte)
  diff := ib_fresh(bp, a, ib_bool_ks())
  i3 := e_cmp(f, a, Cc.CcNe, Sgn.SgNone, Kty.KI8, diff, o_vreg(xa), o_vreg(xb))
  ib_open_if(bp, a, diff)
  wa := ib_ext_to(bp, a, xa, u)
  wb := ib_ext_to(bp, a, xb, u)
  ib_mov(bp, a, ca, wa)
  ib_mov(bp, a, cb, wb)
  ib_br(bp, a, lx)
  ib_plain(bp, a, Op.OpElse)
  ib_plain(bp, a, Op.OpEnd)
  step := ib_proven(bp, a, Op.OpAdd, u, iv, o_imm(1))
  ib_mov(bp, a, iv, step)
  ib_br(bp, a, lt)
  ib_plain(bp, a, Op.OpEnd)
  ib_plain(bp, a, Op.OpEnd)
  res := ib_fresh(bp, a, ib_bool_ks())
  i4 := e_cmp(f, a, cc, Sgn.SgU, Kty.KI64, res, o_vreg(ca), o_vreg(cb))
  Option(VRegId).Some(res)
}
## `if i >= n { br X }` of the loop above.
ib_str_order_guard := fn(bp : ptr(mut IbB), in out a : rt::Arena, iv : VRegId, n : VRegId, lx : LabelId) {
  f := ib_b_f(bp)
  done := ib_fresh(bp, a, ib_bool_ks())
  i1 := e_cmp(f, a, Cc.CcGe, Sgn.SgU, Kty.KI64, done, o_vreg(iv), o_vreg(n))
  i2 := e_br(f, a, Op.OpBrIf, o_vreg(done), lx)
}
ib_bin_is_eq := fn(b : AstBin) -> bool {
  match b {
    BEq => { true }
    BNe | BAdd | BSub | BMul | BDiv | BRem | BBand | BBor | BBxor | BLt | BGt | BLe | BGe | BAnd | BOr | BNot => { false }
  }
}
ib_bin_is_eqne := fn(b : AstBin) -> bool {
  match b {
    BEq | BNe => { true }
    BAdd | BSub | BMul | BDiv | BRem | BBand | BBor | BBxor | BLt | BGt | BLe | BGe | BAnd | BOr | BNot => { false }
  }
}

## The view `{base + lo * stride, hi - lo}` of the run of `n` elements at `base` (#2359). Its bounds are values of
## the run's index type, evaluated in order; outside `unchecked`, `hi > n` and `lo > hi` trap (Stdlib
## appendix §3.5), located at `e`.
ib_sub_view := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), base : VRegId, n : VRegId, lo : ptr(Expr), hi : ptr(Expr), el : IbVEl) -> Option(IbVObj) {
  lv : VRegId = ib_bound_value(bp, a, lo)?
  hv : VRegId = ib_bound_value(bp, a, hi)?
  if not ib_b_unch(bp) {
    ib_trap_gt(bp, a, e, hv, n)
    ib_trap_gt(bp, a, e, lv, hv)
  }
  fr := ib_new_obj(bp, a, ib_view_st())
  pv := ib_gep(bp, a, base, lv, el.stride)
  ib_store_field(bp, a, fr, ib_view_ptr_fld(), pv)
  olv := o_vreg(lv)
  dv := ib_proven(bp, a, Op.OpSub, ib_ks_i64(Sgn.SgU), hv, olv)
  ib_store_field(bp, a, fr, ib_view_len_fld(), dv)
  Option(IbVObj).Some(ib_vobj(fr, true, el))
}
## A slice bound as a `u64`.
ib_bound_value := fn(bp : ptr(mut IbB), in out a : rt::Arena, x : ptr(Expr)) -> Option(VRegId) {
  ix : IbIx = ib_index(bp, a, x)
  match ix {
    IxLit(i) => { Option(VRegId).Some(ib_konst(bp, a, ib_ks_i64(Sgn.SgU), i64(i))) }
    IxVal(v) => { Option(VRegId).Some(v) }
    IxRefused => { Option(VRegId).None }
  }
}
## Trap `bounds` at `e` when the `u64` `x` is above `y`.
ib_trap_gt := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), x : VRegId, y : VRegId) {
  f := ib_b_f(bp)
  c := ib_fresh(bp, a, ib_bool_ks())
  ox := o_vreg(x)
  oy := o_vreg(y)
  i1 := e_cmp(f, a, Cc.CcGt, Sgn.SgU, Kty.KI64, c, ox, oy)
  i2 := e_trap_if(f, a, c, TrapKind.TkBounds, ib_span_of(bp, e), true)
}
## `v[lo..hi]` over the view local `v` names (#2359). Not over a `str`, whose bounds must lie on code-point
## boundaries (Stdlib appendix §3.6).
ib_view_of_view := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), w : IbView, lo : ptr(Expr), hi : ptr(Expr)) -> Option(IbVObj) {
  if w.utf8 { return Option(IbVObj).None }
  base := ib_load_field(bp, a, w.fr, ib_view_ptr_fld())
  n := ib_load_field(bp, a, w.fr, ib_view_len_fld())
  ib_sub_view(bp, a, e, base, n, lo, hi, ib_view_el(w))
}
## `ps[lo..hi]` of an array local of structs, enums or views: the bounds checked against its length (Stdlib
## appendix §3.5), a literal pair in range not again. Not over an array parameter, as below.
ib_view_of_agarr := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), gp : IbAgAt, lo : ptr(Expr), hi : ptr(Expr)) -> Option(IbVObj) {
  if not opndk_is_frame(gp.bk) { return Option(IbVObj).None }
  elo : Option(IbVEl) = ib_view_elem(bp, a, gp.s, gp.sn)
  match elo {
    Some(el) => {
      if el.stride != gp.stride { return Option(IbVObj).None }
      ## the twins' legacy emitters read a view of `str`s or of a brand's words wrongly through a pointer, a field or
      ## a payload, and trap where the array is made (#1992): the function that would hand them one stays theirs
      if not ib_vel_agg(el) { fn_set_agg_field(ib_b_f(bp)) }
      base := ib_agarr_addr(bp, a, gp)
      nv := ib_konst(bp, a, ib_ks_i64(Sgn.SgU), i64(gp.n))
      return ib_sub_view(bp, a, e, base, nv, lo, hi, el)
    }
    None => {}
  }
  Option(IbVObj).None
}
## The array a pointer NAME `b` points at, its pointee type spelled `ps`, when its stride is one every writer
## of the pointee agrees on (`ib_arr_read_agreed`). The read of the name emits nothing.
ib_ptr_arr_at := fn(bp : ptr(mut IbB), in out a : rt::Arena, b : ptr(Expr), ps : IbSpan) -> Option(IbArrAt) {
  ro : Option(IbArr) = ib_arr_of(bp, a, ps.s, ps.n, false)
  if not ib_arr_read_agreed(ro) { return Option(IbArrAt).None }
  r := ro?
  bd : IbBind = ib_lookup(bp, lower_layout::ex_var_ns(b), lower_layout::ex_var_nl(b))
  match bd {
    BdVal(v, vts, vtn) => { return Option(IbArrAt).Some(ib_arr_at_base(o_vreg(v), ByteOff(0), r)) }
    BdAgg(fr, sd, ts, tn) => {}
    BdMem(mf, mns) => {}
    BdMemRef(mrv, mrn) => {}
    BdArr(af, ats, atn) => {}
    BdArrI(xf, xn, xes, xen) => {}
    BdArrRef(qv, qn, qes, qel) => {}
    BdRef(rv, rsd, rts, rtn) => {}
    BdView(wf, wes, wen) => {}
    BdStr(sf) => {}
    BdNone => {}
  }
  Option(IbArrAt).None
}
## The name a range's base `b` is taken through: `p` of `deref(p)[lo..hi]`, which is `p[lo..hi]` (Types §6.4),
## else `b` itself.
ib_range_name := fn(b : ptr(Expr)) -> ptr(Expr) {
  match deref(b) {
    Expr::Deref(pe) => { if lower_layout::ex_var_nl(pe) != 0 { return pe } }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit | Expr::Field
      | Expr::EnumLit | Expr::AddrOf | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try
      | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast
      | Expr::Loop => {}
  }
  b
}
## `xs[lo..hi]` over a whole array local, or the pointee of a pointer name (#1835), into a fresh view
## object (see `ib_view_value`).
ib_view_range := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), rb : ptr(Expr), lo : ptr(Expr), hi : ptr(Expr), want : Option(IbVEl)) -> Option(IbVObj) {
  ## Only a whole array local: a field's run lives in a struct `lower_layout` lays out.
  sb := ib_range_name(rb)
  if lower_layout::ex_var_nl(sb) == 0 { return Option(IbVObj).None }
  vwo : Option(IbView) = ib_view_place(bp, a, sb)
  match vwo { Some(vwb) => { return ib_view_of_view(bp, a, e, vwb, lo, hi) }; None => {} }
  rvo : Option(IbVObj) = ib_ref_view_value(bp, a, sb)
  match rvo { Some(rv) => { return ib_view_of_view(bp, a, e, ib_view_at(rv.fr, ib_vobj_el(rv)), lo, hi) }; None => {} }
  gpo : Option(IbAgAt) = ib_agarr_place(bp, a, sb)
  match gpo { Some(gp) => { return ib_view_of_agarr(bp, a, e, gp, lo, hi) }; None => {} }
  mut apo : Option(IbArrAt) = ib_arr_place(bp, a, sb)
  ## Not over an array parameter (#1626): a view of one is not built yet (a view's writes would need
  ## the parameter's direction, which the AST keeps since #1632, carried into the view).
  match apo { Some(pp) => { if not opndk_is_frame(pp.bk) { return Option(IbVObj).None } }; None => {} }
  ## #1835: `p[lo..hi]` of a pointer to an array is the pointee's range (Types §6.4, one auto-deref).
  mut ptn : IbSpan = IbSpan(s = 0, n = 0)
  match apo {
    Some(pp) => {}
    None => {
      pto : Option(IbSpan) = ib_deref_pointee(bp, a, sb)
      match pto { Some(ps) => { ptn = ps; apo = ib_ptr_arr_at(bp, a, sb, ps) }; None => {} }
    }
  }
  match apo {
    Some(ap) => {
      lov : Option(i64) = ib_num_value(lo)
      hiv : Option(i64) = ib_num_value(hi)
      mut lits := false
      mut inr := false
      mut l : i64 = 0
      mut u : i64 = 0
      match lov {
        Some(lx) => { match hiv { Some(hy) => { lits = true; l = lx; u = hy; inr = lx >= 0 and hy >= lx and usize(hy) <= ap.n }; None => {} } }
        None => {}
      }
      if lits and not inr { return Option(IbVObj).None }
      ## The element type: the position's when it gives one (checked against the array's below), else
      ## the array local's own.
      mut elo : Option(IbVEl) = want
      match want {
        Some(w0) => {}
        None => {
          mut eso : Option(IbSpan) = ib_arr_elem_span(bp, sb)
          if ptn.n != 0 { pes := lower_layout::arr_field_elem_span(ib_b_src(bp), ptn.s, ptn.n); eso = Option(IbSpan).Some(IbSpan(s = pes.s, n = pes.n)) }
          match eso { Some(sp) => { elo = ib_view_elem(bp, a, sp.s, sp.n) }; None => {} }
        }
      }
      match elo {
        Some(vw) => {
          if not kty_eq(vw.ty, ap.ty) or not sgn_eq(vw.sg, ap.sg) or vw.stride != ap.stride { ib_refuse_expr(bp, e, NyWhy.NwDisagree); return Option(IbVObj).None }
          if ib_vel_by_ref(ib_b_src(bp), vw) { fn_set_agg_field(ib_b_f(bp)) }   ## as in `ib_view_of_agarr`
          if not lits {
            run : VRegId = if opndk_is_frame(ap.bk) { ib_addr_obj(bp, a, FrameId(usize(ap.bv))) } else { VRegId(usize(ap.bv)) }
            rp := ib_ptr_plus(bp, a, run, usize(ap.off))
            nv := ib_konst(bp, a, ib_ks_i64(Sgn.SgU), i64(ap.n))
            return ib_sub_view(bp, a, e, VRegId(usize(rp.v)), nv, lo, hi, vw)
          }
          ## Decided: only now is the view's frame object allocated.
          fr := ib_new_obj(bp, a, ib_view_st())
          base : VRegId = if opndk_is_frame(ap.bk) { ib_addr_obj(bp, a, FrameId(usize(ap.bv))) } else { VRegId(usize(ap.bv)) }
          po := ib_ptr_plus(bp, a, base, usize(ap.off) + usize(l) * ap.stride)
          ## `ib_ptr_plus` answers a vreg operand (the base itself at offset 0, else a `gep`).
          pv := VRegId(usize(po.v))
          ib_store_field(bp, a, fr, ib_view_ptr_fld(), pv)
          lv := ib_konst(bp, a, ib_ks_i64(Sgn.SgU), u - l)
          ib_store_field(bp, a, fr, ib_view_len_fld(), lv)
          return Option(IbVObj).Some(ib_vobj(fr, true, vw))
        }
        None => {}
      }
    }
    None => {}
  }
  Option(IbVObj).None
}
## Is `e` the address of an element, `ptr(b[k])`?
ib_is_addr_of_index := fn(e : ptr(Expr)) -> bool {
  match deref(e) {
    Expr::AddrOf(pl) => {
      match deref(pl) {
        Expr::Index(xb, xi) => { true }
        Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit
          | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Try
          | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast
          | Expr::Loop => { false }
      }
    }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit
      | Expr::Field | Expr::EnumLit | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try
      | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast
      | Expr::Loop => { false }
  }
}
## `ptr(b[k])` as a view literal's `ptr` (`ib_view_lit`): the address of element `k` of a whole array
## local `b` held in a frame object, with a LITERAL `k` in `0 <= k < N` (so the place `b[k]` is proved in
## range and owes no check), and the array's element laid out exactly as the view's (`el`: kernel type,
## signedness, stride). That is the address `b[k..]` would start at (`ib_view_range`), so the view it
## starts is one the builder already builds, under the same rules: a view of an IR-laid-out array never
## crosses to a legacy-emitted function at a narrow stride (`ir::sig_has_narrow_view`). `ptr(b[k])`
## anywhere else is not built (`ib_bx_addr_of`: an IR array's address handed to legacy code, Q4).
ib_view_lit_elem_ptr := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), el : IbVEl) -> Option(VRegId) {
  match deref(e) {
    Expr::AddrOf(pl) => {
      match deref(pl) {
        Expr::Index(xb, xi) => {
          k := ib_ty(bp, e)?
          if not kty_is_ptr(k.ty) { return ib_no(bp, e, NyWhy.NwDisagree) }
          if lower_layout::ex_var_nl(xb) == 0 { return ib_no(bp, e, NyWhy.NwOutside) }
          apo : Option(IbArrAt) = ib_arr_place(bp, a, xb)
          match apo {
            Some(ap) => {
              if not opndk_is_frame(ap.bk) { return ib_no(bp, e, NyWhy.NwOutside) }
              if not kty_eq(el.ty, ap.ty) or not sgn_eq(el.sg, ap.sg) or el.stride != ap.stride { return ib_no(bp, e, NyWhy.NwDisagree) }
              kvo : Option(i64) = ib_num_value(xi)
              match kvo {
                Some(kv) => {
                  if kv < 0 or usize(kv) >= ap.n { return ib_no(bp, e, NyWhy.NwOutside) }
                  base := ib_addr_obj(bp, a, FrameId(usize(ap.bv)))
                  po := ib_ptr_plus(bp, a, base, usize(ap.off) + usize(kv) * ap.stride)
                  ## `ib_ptr_plus` answers a vreg operand (the base itself at offset 0, else a `gep`).
                  return Option(VRegId).Some(VRegId(usize(po.v)))
                }
                None => {}
              }
            }
            None => {}
          }
        }
        Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit
          | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Try
          | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast
          | Expr::Loop => {}
      }
    }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit
      | Expr::Field | Expr::EnumLit | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try
      | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast
      | Expr::Loop => {}
  }
  ib_no(bp, e, NyWhy.NwOutside)
}
## The view value `e` in an object of its own: a fresh one as it is, anything else copied (a local never
## shares another's memory, and an argument is a caller-owned copy, docs/ir.md §3.7).
ib_view_owned := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), want : Option(IbVEl)) -> Option(IbVObj) {
  ## Matched rather than `?`: the object is wider than the seed's `?` payload (#752).
  wo : Option(IbVObj) = ib_view_value(bp, a, e, want)
  match wo {
    Some(w) => {
      if w.fresh { return wo }
      fr := ib_new_obj(bp, a, ib_view_st())
      ib_copy_obj(bp, a, fr, w.fr, 16)
      return Option(IbVObj).Some(ib_vobj(fr, true, ib_vobj_el(w)))
    }
    None => {}
  }
  Option(IbVObj).None
}

## A view local's declaration. Answers false when `[ns, ns+nl)` is not a view (the caller goes on to
## the struct path); true when it is one — built, or refused at the statement.
ib_bs_view_decl := fn(bp : ptr(mut IbB), in out a : rt::Arena, h : ptr(mut Stmt), ns : usize, nl : usize, lts : IbSpan, v : ptr(Expr)) -> bool {
  src := ib_b_src(bp)
  ## `want`: the annotation's element layout; `None` for an unannotated local. An annotation that names
  ## no view is not this path's (the caller goes on to the struct path).
  mut want : Option(IbVEl) = Option(IbVEl).None
  if lts.n != 0 {
    if lower_layout::view_elem_span(src, lts.s, lts.n).n == 0 and not ib_spells_str(src, lts.s, lts.n) { return false }
    want = ib_view_ty_el(bp, a, lts.s, lts.n)
    match want { Some(w0) => {}; None => { ib_refuse_assign(bp, h, Construct.SAssignViewElem); return true } }
  } else {
    ## A value held as the library's struct is bound as one: that local is a view and a place both.
    if not ib_is_view_expr(bp, a, v) or ib_is_st_view(bp, a, v) { return false }
  }
  wo : Option(IbVObj) = ib_view_owned(bp, a, v, want)
  match wo { Some(w) => { ib_bind_view_el(bp, a, ns, nl, w.fr, ib_vobj_el(w)) }; None => {} }
  true
}

## `mn = "ldrsb x11"` — re-pointing a `str` local: the new value is evaluated as a view expression (a
## string literal, a `str_at(p, n)`, or another `str` name) and its `{ptr, len}` pair is copied into
## the existing frame object `sf`. The object was allocated at the declaration; only its contents change.
ib_bs_str_assign := fn(bp : ptr(mut IbB), in out a : rt::Arena, h : ptr(mut Stmt), sf : FrameId, v : ptr(Expr)) {
  wo : Option(IbVObj) = ib_view_value(bp, a, v, Option(IbVEl).Some(ib_str_el()))
  match wo {
    Some(w) => { ib_copy_obj(bp, a, sf, w.fr, 16) }
    None => { ib_refuse_assign(bp, h, Construct.SAssignStr) }
  }
}

## `s[i]` of a view local: `bound i, len` (checked scope only), then a `load T` at `ptr + i * stride`.
ib_bx_view_index := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), vw : IbView, ix : ptr(Expr)) -> Option(VRegId) {
  if not ib_ek_eq(vw.ek, IbEK.EkScalar) { return ib_no(bp, e, NyWhy.NwOutside) }
  k := ib_ty(bp, e)?
  if not ib_ks_eq(k, IbKS(ty = vw.ty, sg = vw.sg)) { return ib_no(bp, e, NyWhy.NwDisagree) }
  ## A view's length is a runtime word, so even a literal index is checked: it becomes a value.
  mut iv : VRegId = VRegId(0)
  x : IbIx = ib_index(bp, a, ix)
  match x {
    IxLit(i) => { iv = ib_konst(bp, a, ib_ks_i64(Sgn.SgU), i64(i)) }
    IxVal(v0) => { iv = v0 }
    IxRefused => { return Option(VRegId).None }
  }
  q := ib_checked_gep(bp, a, e, IbSeq.SqView(vw.fr), iv, vw.stride)
  oq := o_vreg(q)
  lv := ib_load_at(bp, a, oq, IbFld(off = ByteOff(0), ty = vw.ty, sg = vw.sg, be = false))
  ## A `str` index's bounds guard also requires byte `i` to begin a code point, `(b & 0xC0) != 0x80`
  ## (Stdlib appendix §3.6, OP-9; #1550): the same guard, so the same trap kind at the same site, and
  ## `unchecked` drops it whole.
  if vw.utf8 and not ib_b_unch(bp) {
    f := ib_b_f(bp)
    wv := ib_ext_to(bp, a, lv, ib_ks_i64(Sgn.SgU))
    oc := o_imm(192)
    hv := ib_proven(bp, a, Op.OpAnd, ib_ks_i64(Sgn.SgU), wv, oc)
    cv := ib_fresh(bp, a, ib_bool_ks())
    oh := o_vreg(hv)
    ok80 := o_imm(128)
    i1 := e_cmp(f, a, Cc.CcEq, Sgn.SgNone, Kty.KI64, cv, oh, ok80)
    i2 := e_trap_if(f, a, cv, TrapKind.TkBounds, ib_span_of(bp, e), true)
  }
  Option(VRegId).Some(lv)
}

## Does every emitter step a run of `el` alike: bytes (`str`, `u8`, `i8`), or elements of whole words? Not `bool`,
## `u16` and `u32` (`ib_view_fty`).
ib_view_agreed := fn(el : IbVEl) -> bool { el.utf8 or el.stride >= 8 or kty_eq(el.ty, Kty.KI8) }
## `s.len`, `s.ptr` of a view local: a `load` of that word, at sema's type of the read.
ib_bx_view_field := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), vw : IbView, fs : usize, fl : usize) -> Option(VRegId) {
  src := ib_b_src(bp)
  k := ib_ty(bp, e)?
  if fl == 3 and str_at((src + fs), 3) == "len" {
    ## Sema may have recorded the other sign of the same word (`x.v.len` of a by-reference parameter).
    if not kty_eq(k.ty, Kty.KI64) { return ib_no(bp, e, NyWhy.NwDisagree) }
    lv := ib_load_field(bp, a, vw.fr, ib_view_len_fld())
    if ib_ks_eq(k, ib_ks_i64(Sgn.SgU)) { return Option(VRegId).Some(lv) }
    return Option(VRegId).Some(ib_ext_to(bp, a, lv, k))
  }
  ## `.ptr` is the pair's pointer word whatever the element is. Only the element's STRIDE can differ
  ## between the emitters (#1734); the `.ptr` of a run they step differently (`ib_view_agreed`) stays refused:
  ## code reached by that pointer may step it by the other stride.
  if fl == 3 and str_at((src + fs), 3) == "ptr" and ib_view_agreed(ib_view_el(vw)) {
    if not kty_is_ptr(k.ty) { return ib_no(bp, e, NyWhy.NwDisagree) }
    ib_cross_view(bp, ib_view_el(vw))
    return Option(VRegId).Some(ib_load_field(bp, a, vw.fr, ib_view_ptr_fld()))
  }
  ib_no(bp, e, NyWhy.NwOutside)
}
## `E[i] = v` (IndexAssign) into an array local or field. The order is the spec's: `a[i] = v` is
## `index_set(a, i, v)` (Types §4.5), whose arguments are evaluated left to right (Functions §5.4) —
## the index, then the value — and whose bound check is the callee's, after both.
ib_bs_index_assign := fn(bp : ptr(mut IbB), in out a : rt::Arena, h : ptr(mut Stmt), b : ptr(Expr), ix : ptr(Expr), v : ptr(Expr)) {
  if ib_place_in_view(bp, a, b) { ib_refuse_stmt(bp, h, NyWhy.NwOutside); return }
  apo : Option(IbArrAt) = ib_arr_place_deep(bp, a, b)
  if ib_b_failed(bp) { return }
  match apo {
    Some(ap) => {
      ## #1626/#1632: an array behind a `ptr` base is an array PARAMETER. An `out` / `in out` one is
      ## the caller's place (Functions §2.1), and the write goes through the pointer to it. An `in` one
      ## is an immutable binding sema refuses to write (Memory §3.4); should one reach here anyway, the
      ## write is refused rather than built into the copy.
      ## An array FIELD behind a `ptr` base was reached through a pointer (`ib_prefix_arr`): `p.xs[i] = v`
      ## writes the pointee, which sema admits for a `ptr(mut T)` only.
      if not opndk_is_frame(ap.bk) and lower_layout::ex_var_nl(b) != 0 and not ib_arr_param_by_place(bp, b) { ib_refuse_stmt(bp, h, NyWhy.NwOutside); return }
      x : IbIx = ib_arr_index(bp, a, ap, ix)
      match x { IxRefused => { return }; IxLit(i) => {}; IxVal(iv) => {} }
      vo : Option(VRegId) = ib_value_ctx(bp, a, v, ib_arr_at_ks(ap))
      match vo {
        Some(vv) => {
          eo : Option(IbElem) = ib_arr_elem(bp, a, ix, ap, x)
          match eo {
            Some(el) => { eb := ib_elem_base(el); ib_store_at(bp, a, eb, IbFld(off = el.off, ty = ap.ty, sg = ap.sg, be = false), vv) }
            None => {}
          }
        }
        None => {}
      }
      return
    }
    None => {}
  }
  if ib_bs_agarr_index_assign(bp, a, b, ix, v) { return }
  if ib_bs_fcell_assign(bp, a, b, ix, v) { return }
  if ib_bs_tup_assign(bp, a, b, ix, v) { return }
  if ib_bs_index_global(bp, a, h, b, ix, v) { return }
  ib_refuse_stmt(bp, h, NyWhy.NwOutside)
}

## May one node be evaluated once per element of a fill `[v; N]`? The parser desugars the fill to N
## references to ONE node and the legacy emitters evaluate it per element; for a literal-only `v`
## (no side effect) that is the same as evaluating it once, so the question needs no decision here.
ib_fill_pure := fn(bp : ptr(mut IbB), e : ptr(Expr)) -> bool {
  match deref(e) {
    Expr::Num(v, s, n) => { return true }
    Expr::BoolLit(v) => { return true }
    Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit | Expr::Field | Expr::EnumLit
      | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try | Expr::FloatLit
      | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => {}
  }
  lf : Option(i64) = ib_lit_fold(bp, e)
  match lf { Some(x) => { true }; None => { false } }
}
## An array literal `[e0, …]` (or a fill `[v; N]`) stored element by element into the array at `ap`,
## each element evaluated left to right at the element type. Its count must be the declared `N`
## (`check` does not refuse a shorter literal today, measured: `a : [u64; 3] = [1, 2]` checks).
ib_arr_lit := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), ap : IbArrAt) -> bool {
  match deref(e) {
    Expr::ArrayLit(nel, eh) => {
      if nel != ap.n { ib_refuse_expr(bp, e, NyWhy.NwOutside); return false }
      k : IbKS = ib_arr_at_ks(ap)
      ofr := ib_arr_base(ap)
      mut g : Option(ptr(mut Arg)) = eh
      mut prev : Option(ptr(Expr)) = Option(ptr(Expr)).None
      mut i : usize = 0
      loop {
        match g {
          Some(gq) => {
            ga := deref(arg_p(gq))
            match prev { Some(pe) => { if pe == ga.e and not ib_fill_pure(bp, ga.e) { ib_refuse_expr(bp, e, NyWhy.NwOutside); return false } }; None => {} }
            vo : Option(VRegId) = ib_value_ctx(bp, a, ga.e, k)
            match vo {
              Some(vv) => { ib_store_at(bp, a, ofr, IbFld(off = ByteOff(usize(ap.off) + i * ap.stride), ty = k.ty, sg = k.sg, be = false), vv) }
              None => { return false }
            }
            prev = Option(ptr(Expr)).Some(ga.e)
            i = i + 1
            g = ga.next
          }
          None => { break }
        }
      }
      if i != ap.n { ib_refuse_expr(bp, e, NyWhy.NwOutside); return false }
      return true
    }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit
      | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::Index | Expr::Try
      | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast
      | Expr::Loop => {}
  }
  ib_refuse_expr(bp, e, NyWhy.NwOutside)
  false
}
## The value `v` of array layout `r`, where it lives: a literal is built into a fresh object; an array
## local, an array parameter or an array field of a struct local (`s.arr`), each #1626, of the same
## layout is its own place (the caller copies it, or passes its address), and so is the pointee of a
## `deref(p)` (#1819). An `if` or `match` (#1855) copies the taken arm's value into a fresh object, and
## `unchecked v` (#1856) is `v` built in an `unchecked` region.
ib_arr_value := fn(bp : ptr(mut IbB), in out a : rt::Arena, v : ptr(Expr), r : IbArr) -> Option(IbArrAt) {
  if ib_diverging_call(bp, a, v) { return Option(IbArrAt).None }
  match deref(v) {
    Expr::ArrayLit(nel, eh) => {
      fr := new_frame(ib_b_f(bp), a, ib_arr_bytes(r), r.stride)
      if ib_arr_lit(bp, a, v, ib_arr_at(fr, ByteOff(0), r)) { return Option(IbArrAt).Some(ib_arr_at(fr, ByteOff(0), r)) }
      return Option(IbArrAt).None
    }
    Expr::Var | Expr::Field => {
      apo : Option(IbArrAt) = ib_arr_place(bp, a, v)
      match apo { Some(ap) => { if ib_arr_same(ib_arr_layout(ap), r) { return apo } }; None => {} }
      if ib_reads_global(bp, v) {
        go : Option(IbArrAt) = ib_arr_global(bp, a, v, r)
        match go { Some(gp) => { return go }; None => {} }
      }
    }
    Expr::Deref(pe) => { return ib_arr_deref(bp, a, v, pe, r) }
    Expr::Call(cs, cl, na, ah) => { return ib_run_call(bp, a, v, r) }
    Expr::If(ic, it, ix) => { return ib_arr_if(bp, a, ic, it, ix, r) }
    Expr::Match(scr, arms) => {
      dst := ib_arr_at(new_frame(ib_b_f(bp), a, ib_arr_bytes(r), r.stride), ByteOff(0), r)
      ib_match(bp, a, scr, arms, IbMd.MdArr, Option(VRegId).None, ib_bool_ks(), Option(IbArrAt).Some(dst))
      if ib_b_failed(bp) or ib_b_term(bp) { return Option(IbArrAt).None }
      return Option(IbArrAt).Some(dst)
    }
    Expr::Unchecked(inner) => {
      ou := ib_b_unch(bp)
      ib_plain(bp, a, Op.OpUnch)
      ib_b_set_unch(bp, true)
      uo : Option(IbArrAt) = ib_arr_value(bp, a, inner, r)
      ib_b_set_unch(bp, ou)
      ib_plain(bp, a, Op.OpEnd)
      return uo
    }
    Expr::Num | Expr::BoolLit | Expr::Bin | Expr::StructLit | Expr::EnumLit | Expr::AddrOf | Expr::StrLit
      | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Lambda | Expr::FnRef
      | Expr::Bitcast | Expr::Loop => {}
  }
  ib_refuse_expr(bp, v, NyWhy.NwOutside)
  Option(IbArrAt).None
}
## Module global `v` as a value of array layout `r` (#1660): its static storage (Memory §2.3), one word per
## element, when it has exactly `r`'s elements. `None` emits nothing.
ib_arr_global := fn(bp : ptr(mut IbB), in out a : rt::Arena, v : ptr(Expr), r : IbArr) -> Option(IbArrAt) {
  gd : Option(u64) = ib_global_cells_decl(bp, v)
  match gd {
    Some(x) => {
      di := usize(x)
      d : Decl = deref(ib_decl_ptr(ib_b_decls(bp), di))
      if not ib_global_addressable(bp, a, di) or usize(lower_layout::global_word_array_cells(d)) != r.n { return Option(IbArrAt).None }
      if r.stride != 8 or not ib_ks_word(IbKS(ty = r.ty, sg = r.sg)) or kty_is_float(r.ty) { return Option(IbArrAt).None }
      eko : Option(IbKS) = ib_global_cell_ks(bp, d)
      match eko { Some(ek) => { if not kty_eq(ek.ty, r.ty) { return Option(IbArrAt).None } }; None => {} }
      ga := ib_global_addr(bp, a, di, d)
      return Option(IbArrAt).Some(ib_arr_at_base(o_vreg(ga), ByteOff(0), r))
    }
    None => {}
  }
  Option(IbArrAt).None
}
## `deref(pe)` of a pointer to an array of layout `r` (Memory §4.3): the pointee, element `i` at `i * stride`
## (Types §6.4), when that is a stride every writer of the pointee agrees on (`ib_arr_read_agreed`).
ib_arr_deref := fn(bp : ptr(mut IbB), in out a : rt::Arena, v : ptr(Expr), pe : ptr(Expr), r : IbArr) -> Option(IbArrAt) {
  po : Option(IbSpan) = ib_deref_pointee_of(bp, a, v, pe)
  match po {
    Some(ps) => {
      ro : Option(IbArr) = ib_arr_of(bp, a, ps.s, ps.n, false)
      mut same := false
      match ro { Some(pr) => { same = ib_arr_same(pr, r) }; None => {} }
      if same and ib_arr_read_agreed(ro) {
        pvo : Option(VRegId) = ib_bx(bp, a, pe)
        match pvo {
          Some(pv) => {
            if kty_is_ptr(vreg_ty(ib_b_f(bp), usize(pv))) {
              ## Two legacy emitters store such a pointee as one word (#1727): `ir::fn_deref_whole`.
              fn_set_deref_whole(ib_b_f(bp))
              return Option(IbArrAt).Some(ib_arr_at_base(o_vreg(pv), ByteOff(0), r))
            }
            ib_refuse_expr(bp, v, NyWhy.NwDisagree)
          }
          None => {}
        }
        return Option(IbArrAt).None
      }
    }
    None => {}
  }
  ib_refuse_expr(bp, v, NyWhy.NwOutside)
  Option(IbArrAt).None
}
## A value `if` of an array: the taken branch's value, copied into a fresh object.
ib_arr_if := fn(bp : ptr(mut IbB), in out a : rt::Arena, c : ptr(Expr), t : ptr(Expr), x : ptr(Expr), r : IbArr) -> Option(IbArrAt) {
  cv := ib_bool_operand(bp, a, c)?
  dst := ib_arr_at(new_frame(ib_b_f(bp), a, ib_arr_bytes(r), r.stride), ByteOff(0), r)
  ib_open_if(bp, a, cv)
  if not ib_branch_ok(bp, ib_arr_into(bp, a, t, dst)) { return Option(IbArrAt).None }
  tt := ib_b_term(bp)
  ib_plain(bp, a, Op.OpElse)
  ib_b_set_term(bp, false)
  if not ib_branch_ok(bp, ib_arr_into(bp, a, x, dst)) { return Option(IbArrAt).None }
  et := ib_b_term(bp)
  ib_plain(bp, a, Op.OpEnd)
  ib_b_set_term(bp, tt and et)
  if tt and et { return Option(IbArrAt).None }
  Option(IbArrAt).Some(dst)
}
## Store the array value `v` at the place `dst`, of its layout: a literal element by element, any other
## value copied whole once it is evaluated.
ib_arr_into := fn(bp : ptr(mut IbB), in out a : rt::Arena, v : ptr(Expr), dst : IbArrAt) -> bool {
  if lower_layout::ex_is_array_lit(v) { return ib_arr_lit(bp, a, v, dst) }
  r : IbArr = ib_arr_layout(dst)
  so : Option(IbArrAt) = ib_arr_value(bp, a, v, r)
  match so {
    Some(sp) => {
      os := ib_arr_src(bp, a, sp)
      od := ib_arr_src(bp, a, dst)
      mut it := inst0(Op.OpCopy)
      set_a(it, od)
      set_b(it, os)
      it.n = ib_arr_bytes(r)
      i := emit(ib_b_f(bp), a, it)
      true
    }
    None => { false }
  }
}
## `xs : [T; N] = v` (the annotation `[ts, ts+tn)`), or `xs := ys` (the annotation of the array local
## `ys`): a fresh object of its own (a local never shares another's memory), bound after its
## initializer is built, so the initializer still sees an outer `xs`.
ib_bs_arr_decl := fn(bp : ptr(mut IbB), in out a : rt::Arena, h : ptr(mut Stmt), ns : usize, nl : usize, ts : usize, tn : usize, v : ptr(Expr)) {
  ro : Option(IbArr) = ib_arr_of(bp, a, ts, tn, false)
  match ro {
    Some(r) => {
      so : Option(IbArrAt) = ib_arr_value(bp, a, v, r)
      match so {
        Some(sp) => {
          match deref(v) {
            Expr::ArrayLit(nel, eh) => { ib_bind_arr(bp, a, ns, nl, FrameId(usize(sp.bv)), ts, tn); return }
            Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit
              | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::Index | Expr::Try
              | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef
              | Expr::Bitcast | Expr::Loop => {}
          }
          fr := new_frame(ib_b_f(bp), a, ib_arr_bytes(r), r.stride)
          os := ib_arr_src(bp, a, sp)
          ib_copy_into(bp, a, fr, os, ib_arr_bytes(r))
          ib_bind_arr(bp, a, ns, nl, fr, ts, tn)
        }
        None => {}
      }
    }
    ## #1705: an array of struct or enum elements.
    None => { ib_bs_agarr_decl(bp, a, h, ns, nl, ts, tn, v) }
  }
}
## `ys := xs` (#1665) of an array whose type no annotation here spells, an array parameter or an unannotated
## local: a fresh object of its own, copied. Answers false, with nothing emitted, for any other name.
ib_bs_arr_copy_inf := fn(bp : ptr(mut IbB), in out a : rt::Arena, ns : usize, nl : usize, v : ptr(Expr), vs : usize, vn : usize) -> bool {
  if vn == 0 or ib_names_global(bp, vs, vn) { return false }
  mut es : usize = 0
  mut en : usize = 0
  bd : IbBind = ib_lookup(bp, vs, vn)
  match bd {
    BdArrI(xf, xn, xes, xen) => { es = xes; en = xen }
    BdArrRef(qv, qn, qes, qel) => { es = qes; en = qel }
    BdArr(af, ats, atn) => {}
    BdRef(rv, rsd, rts, rtn) => {}
    BdView(wf, wes, wen) => {}
    BdStr(sf) => {}
    BdNone => {}
    BdVal(w, vts, vtn) => {}
    BdAgg(fr, sd, ts, tn) => {}
    BdMem(mf, mns) => {}
    BdMemRef(mrv, mrn) => {}
  }
  if en == 0 { return false }
  apo : Option(IbArrAt) = ib_arr_place(bp, a, v)
  match apo {
    Some(ap) => {
      r : IbArr = ib_arr_layout(ap)
      fr := new_frame(ib_b_f(bp), a, ib_arr_bytes(r), r.stride)
      os := ib_arr_src(bp, a, ap)
      ib_copy_into(bp, a, fr, os, ib_arr_bytes(r))
      ib_bind_arr_inf(bp, a, ns, nl, fr, r.n, es, en)
      true
    }
    None => { false }
  }
}
## `xs = v` into the array local in object `fr`: the value in its own object first (a literal reading
## `xs` itself sees the old elements), then copied.
ib_bs_arr_assign := fn(bp : ptr(mut IbB), in out a : rt::Arena, h : ptr(mut Stmt), fr : FrameId, ts : usize, tn : usize, v : ptr(Expr)) {
  ro : Option(IbArr) = ib_arr_of(bp, a, ts, tn, false)
  match ro {
    Some(r) => {
      so : Option(IbArrAt) = ib_arr_value(bp, a, v, r)
      match so { Some(sp) => { os := ib_arr_src(bp, a, sp); ib_copy_into(bp, a, fr, os, ib_arr_bytes(r)) }; None => {} }
    }
    ## #1705: an array of struct or enum elements.
    None => { ib_bs_agarr_assign(bp, a, h, fr, ts, tn, v) }
  }
}
## `xs.len` of an array the builder lays out: the comptime `N` (Types §6.4), at sema's type of the read.
ib_bx_arr_len := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), ap : IbArrAt) -> Option(VRegId) {
  k := ib_ty(bp, e)?
  if not kty_is_int(k.ty) { return ib_no(bp, e, NyWhy.NwDisagree) }
  d := ib_konst(bp, a, k, i64(ap.n))
  Option(VRegId).Some(d)
}

## ── fixed arrays of aggregate elements (#1705) ──
##
## An array local `[P; N]` whose element `P` is a struct or enum the builder lays out (`ib_agg_named`) is
## one frame object of `N * stride` bytes, element `i` a sub-object at byte `i * stride` (Types §6.4: the
## element's size rounded up to its alignment). Size and alignment are the element's `IbSt`, the same
## `lower_layout` answer (`standard_struct_*`, `enum_layout`) every object of that type gets, so an element
## and a standalone value of `P` never disagree. The stride is NOT asked of
## `lower_layout::layout_elem_stride_bytes`: it answers 0 or 8 for an enum element (#1709). The array is
## built only where `size` is already a multiple of the alignment, so element `i + 1` begins where element
## `i` ends and a whole-element copy of `size` bytes covers exactly one element.
##
## The same run may be a local, a struct's field at any depth (`h.ps[i].x`, `deep.al`) or an array
## parameter (`views.al`), and its elements may be `str` pairs; `IbAgAt` says where it lives and every use
## below asks only that. Built: the declaration (annotated, by an array literal or a copy of another such
## array; unannotated, by a literal whose elements all name the element type), `xs = v`, `xs[i] = v`,
## `xs[i].f` and its store, the element read whole, `xs.len`, a view of a range, and `for`. An index is
## evaluated and checked exactly as a scalar array's (`ib_index_below`, `ib_checked_gep`).

## An aggregate-element array the builder lays out: `n` elements of the struct or enum `di` (named
## `[s, s+sn)`) of `size` bytes and alignment `align`, `stride` bytes apart. Flat for the frozen seed (#912).
## `ek` is what an element is, as for a view (`IbVEl`): a pair is a view of its own (`[str; N]`), and `di` names nothing.
IbAgArr := struct { n : usize, di : usize, s : usize, sn : usize, size : usize, align : usize, stride : usize, ek : IbEK }
## Where one lives: a base (a frame object, or a `ptr` vreg) and the byte offset of element 0 there.
IbAgAt := struct { bk : OpndK, bv : i64, off : usize, n : usize, di : usize, s : usize, sn : usize, size : usize, align : usize, stride : usize, ek : IbEK }
ib_agarr_at := fn(fr : FrameId, r : IbAgArr) -> IbAgAt { ib_agarr_at_base(OpndK.OkFrame, i64(usize(fr)), 0, r) }
ib_agarr_at_base := fn(bk : OpndK, bv : i64, off : usize, r : IbAgArr) -> IbAgAt {
  IbAgAt(bk = bk, bv = bv, off = off, n = r.n, di = r.di, s = r.s, sn = r.sn, size = r.size, align = r.align, stride = r.stride, ek = r.ek)
}
## The address of `ap`'s element 0, as a `ptr` vreg.
ib_agarr_addr := fn(bp : ptr(mut IbB), in out a : rt::Arena, ap : IbAgAt) -> VRegId {
  base : VRegId = if opndk_is_frame(ap.bk) { ib_addr_obj(bp, a, FrameId(usize(ap.bv))) } else { VRegId(usize(ap.bv)) }
  o := ib_ptr_plus(bp, a, base, ap.off)
  VRegId(usize(o.v))
}
## `ap` as a place, its element 0's (`ib_place_addr` gives the address of the whole run).
ib_agarr_run := fn(ap : IbAgAt) -> IbPlace { IbPlace(bk = ap.bk, bv = ap.bv, di = ap.di, s = ap.s, n = ap.sn, off = ap.off) }
ib_agarr_layout := fn(ap : IbAgAt) -> IbAgArr { IbAgArr(n = ap.n, di = ap.di, s = ap.s, sn = ap.sn, size = ap.size, align = ap.align, stride = ap.stride, ek = ap.ek) }
## The element type of `ap`.
ib_agarr_el := fn(r : IbAgArr) -> IbSt { IbSt(di = r.di, s = r.s, n = r.sn, size = r.size, align = r.align) }
ib_agat_el := fn(ap : IbAgAt) -> IbSt { IbSt(di = ap.di, s = ap.s, n = ap.sn, size = ap.size, align = ap.align) }
ib_agarr_bytes := fn(r : IbAgArr) -> usize { r.n * r.stride }
## Two layouts describe the same array type (a copy between them is a whole-object copy).
ib_agarr_same := fn(x : IbAgArr, y : IbAgArr) -> bool { x.n == y.n and x.di == y.di and x.stride == y.stride and x.size == y.size and ib_ek_pair(x.ek) == ib_ek_pair(y.ek) }
## May an element of `ap`, the array `b` names, be written? An array parameter's only when it is `out` /
## `in out` (sema refuses the other; the builder never writes the copy), and never one in a view's element.
ib_agarr_writable := fn(bp : ptr(mut IbB), in out a : rt::Arena, b : ptr(Expr), ap : IbAgAt) -> bool {
  if opndk_is_frame(ap.bk) { return true }
  if lower_layout::ex_var_nl(b) != 0 { return ib_arr_param_by_place(bp, b) }
  not ib_place_in_view(bp, a, b)
}
## `s.items = v` of an array of structs or enums: the value in its own object first (it may read `s`), then
## copied into the field. Answers whether the field is one (built, or refused while building the value).
ib_bs_agarr_field_store := fn(bp : ptr(mut IbB), in out a : rt::Arena, pl : IbPlace, st : IbSt, fs : usize, fl : usize, fv : ptr(Expr)) -> bool {
  apo : Option(IbAgAt) = ib_agarr_field_at(bp, a, pl, fs, fl)
  match apo {
    Some(ap) => {
      r : IbAgArr = ib_agarr_layout(ap)
      vo : Option(FrameId) = ib_agarr_value(bp, a, fv, r)
      match vo { Some(vf) => { ib_copy_to_place(bp, a, ib_agarr_run(ap), vf, ib_agarr_bytes(r)) }; None => {} }
      return true
    }
    None => {}
  }
  false
}
## A fresh frame object for one array of layout `r`.
ib_agarr_obj := fn(bp : ptr(mut IbB), in out a : rt::Arena, r : IbAgArr) -> FrameId { new_frame(ib_b_f(bp), a, ib_agarr_bytes(r), r.align) }

## `n` elements of the struct or enum type spelled `[es, es+en)`, when the builder lays it out (above).
ib_agarr_of := fn(bp : ptr(mut IbB), in out a : rt::Arena, n : usize, es : usize, en : usize) -> Option(IbAgArr) {
  if n == 0 or en == 0 { return Option(IbAgArr).None }
  bv : IbB = deref(bp)
  fsp : IbSpan = ib_type_span_full(bv.src, es, en)
  if ib_spells_str(bv.src, fsp.s, fsp.n) {
    return Option(IbAgArr).Some(IbAgArr(n = n, di = 0, s = fsp.s, sn = fsp.n, size = 16, align = 8, stride = 16, ek = IbEK.EkPair))
  }
  so : Option(IbSt) = ib_agg_named(bp, a, fsp.s, fsp.n)
  match so {
    Some(st) => {
      sz : usize = st.size
      al : usize = st.align
      if al == 0 or sz == 0 { return Option(IbAgArr).None }
      ## A levered struct (`@packed`, or a field `@offset`/`@align`/`@endian`, or a struct `@align`) is
      ## out of scope (#1705): its legacy fail-loud refusal stays. A plain struct of narrow fields (the
      ## byte tier with no lever) is built: its field places are `lower_layout`'s, as for a local value.
      if not ib_st_is_enum(bp, st) {
        if lower_layout::is_packed(bv.decls, bv.src, st.s, st.n) or lower_layout::struct_has_layout_lever(bv.decls, bv.src, st.s, st.n) {
          return Option(IbAgArr).None
        }
      }
      stride : usize = lower_layout::round_up_to(sz, al)
      if stride != sz { return Option(IbAgArr).None }
      ib_mark_st_slice_run(bp, a, st.s, st.n)
      return Option(IbAgArr).Some(IbAgArr(n = n, di = st.di, s = st.s, sn = st.n, size = sz, align = al, stride = stride, ek = IbEK.EkAgg))
    }
    None => {}
  }
  Option(IbAgArr).None
}
## The aggregate-element array TYPE spelled `[ts, ts+tn)`: `[P; N]` with a literal `N > 0` (no nested array).
ib_agarr_ty := fn(bp : ptr(mut IbB), in out a : rt::Arena, ts : usize, tn : usize) -> Option(IbAgArr) {
  src := ib_b_src(bp)
  if tn == 0 or lower_layout::array_type_has_array_element(src, ts, tn) { return Option(IbAgArr).None }
  es := lower_layout::arr_field_elem_span(src, ts, tn)
  if es.n == 0 { return Option(IbAgArr).None }
  no : Option(u64) = lower_layout::arr_type_lit_len(src, ts, tn)
  match no { Some(x) => { return ib_agarr_of(bp, a, usize(x), es.s, es.n) }; None => {} }
  Option(IbAgArr).None
}
## The aggregate-element array local the name `b` denotes, annotated (`BdArr`) or not (`BdArrI`). Asking
## emits nothing and refuses nothing.
ib_agarr_place := fn(bp : ptr(mut IbB), in out a : rt::Arena, b : ptr(Expr)) -> Option(IbAgAt) {
  vs := lower_layout::ex_var_ns(b)
  vn := lower_layout::ex_var_nl(b)
  ## An array field of a place rooted at a name (`deep.al`).
  if vn == 0 { return ib_agarr_pure_field(bp, a, b) }
  if ib_names_global(bp, vs, vn) { return Option(IbAgAt).None }
  bd : IbBind = ib_lookup(bp, vs, vn)
  match bd {
    BdArr(af, ats, atn) => {
      ro : Option(IbAgArr) = ib_agarr_ty(bp, a, ats, atn)
      match ro { Some(r) => { return Option(IbAgAt).Some(ib_agarr_at(af, r)) }; None => {} }
    }
    BdArrI(xf, xn, xes, xen) => {
      xo : Option(IbAgArr) = ib_agarr_of(bp, a, xn, xes, xen)
      match xo { Some(xr) => { return Option(IbAgAt).Some(ib_agarr_at(xf, xr)) }; None => {} }
    }
    BdArrRef(qv, qn, qes, qel) => {
      qo : Option(IbAgArr) = ib_agarr_of(bp, a, qn, qes, qel)
      match qo { Some(qr) => { return Option(IbAgAt).Some(ib_agarr_at_base(OpndK.OkVReg, i64(usize(qv)), 0, qr)) }; None => {} }
    }
    BdRef(rv, rsd, rts, rtn) => {}
    BdView(wf, wes, wen) => {}
    BdStr(sf) => {}
    BdNone => {}
    BdVal(v, vts, vtn) => {}
    BdAgg(fr, sd, ts, tn) => {}
    BdMem(mf, mns) => {}
    BdMemRef(mrv, mrn) => {}
  }
  Option(IbAgAt).None
}
## The place of element `x` of `ap` (`at` locates the `bound` trap): a literal index is `[$k + i * stride]`;
## a value is checked (`bound i, N`, in a checked scope only) and `gep`'d from the object's address.
ib_agarr_elem := fn(bp : ptr(mut IbB), in out a : rt::Arena, at : ptr(Expr), ap : IbAgAt, x : IbIx) -> Option(IbPlace) {
  match x {
    IxLit(i) => {
      return Option(IbPlace).Some(IbPlace(bk = ap.bk, bv = ap.bv, di = ap.di, s = ap.s, n = ap.sn, off = ap.off + i * ap.stride))
    }
    IxVal(iv) => {
      mut sq : IbSeq = IbSeq.SqRef(VRegId(usize(ap.bv)), ap.n)
      if opndk_is_frame(ap.bk) { sq = IbSeq.SqArr(FrameId(usize(ap.bv)), ap.n) }
      q := ib_checked_gep(bp, a, at, sq, iv, ap.stride)
      return Option(IbPlace).Some(IbPlace(bk = OpndK.OkVReg, bv = i64(usize(q)), di = ap.di, s = ap.s, n = ap.sn, off = ap.off))
    }
    IxRefused => {}
  }
  Option(IbPlace).None
}
## `xs[i]` of an aggregate-element array local `gb`: the index evaluated, then the element's place.
## `None` when `gb` is not one (nothing emitted) or the index is refused.
ib_agarr_index_place := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), gb : ptr(Expr), gix : ptr(Expr)) -> Option(IbPlace) {
  gpo : Option(IbAgAt) = ib_deep_agarr(bp, a, gb)
  match gpo {
    Some(gp) => {
      if ib_ek_pair(gp.ek) { return Option(IbPlace).None }
      x : IbIx = ib_index_below(bp, a, gp.n, gix)
      return ib_agarr_elem(bp, a, e, gp, x)
    }
    None => { if ib_b_failed(bp) { return Option(IbPlace).None } }
  }
  ## An element of a view of structs or enums.
  vpo : Option(IbPlace) = ib_view_agg_place(bp, a, e, gb, gix)
  match vpo { Some(vp) => { return vpo }; None => { if ib_b_failed(bp) { return Option(IbPlace).None } } }
  ## A struct or enum component of a tuple local.
  tso : Option(IbTupSel) = ib_tup_sel(bp, a, gb, gix)
  match tso {
    Some(sel) => {
      tc : IbTupC = sel.c
      sto : Option(IbSt) = ib_agg_named(bp, a, tc.s, tc.n)
      match sto { Some(st) => { return Option(IbPlace).Some(ib_tup_agg_place(sel.fr, tc.off, st)) }; None => {} }
    }
    None => {}
  }
  fco : Option(IbFcAt) = ib_fcells(bp, a, gb)
  match fco {
    Some(fc) => {
      fx : IbIx = ib_index_below(bp, a, fc.n, gix)
      return ib_fcell_elem(bp, a, e, fc, fx)
    }
    None => {}
  }
  Option(IbPlace).None
}
## A run of niche-folded cells (`[Option(ptr(T)); N]`, one pointer word per element, Types §6.2) that is no
## object of this function (epic #1992): a `mut` module global whose data the emitter lays down as one word per
## element (`lower_layout::global_folded_array_cells`), or an array field in the word prefix of the struct
## a pointer name points at (`ib_prefix_at`). `bk` tells the two apart: `v` is the global's declaration
## index, or the pointer's vreg; element 0 is `off` bytes past it. Flat for the frozen seed (#912).
IbFcB := enum { FbGlobal, FbPtr }
IbFcAt := struct { bk : IbFcB, v : usize, off : usize, n : usize, di : usize, s : usize, sn : usize }
ib_fcat_el := fn(fc : IbFcAt) -> IbSt { IbSt(di = fc.di, s = fc.s, n = fc.sn, size = 8, align = 8) }
## The folded cells the index base `b` names. Asking emits nothing and refuses nothing. The twins do not
## lay such cells out as these words, so a function that reads them is marked for them.
ib_fcells := fn(bp : ptr(mut IbB), in out a : rt::Arena, b : ptr(Expr)) -> Option(IbFcAt) {
  match deref(b) {
    Expr::Var(s, n) => {
      src := ib_b_src(bp)
      mut gd : Option(u64) = ib_decl_named_at(ib_b_decls(bp), src, s, n, false)
      ## `ib_folded_global`'s order: a local binding of the name shadows every global.
      match gd {
        Some(x0) => {}
        None => {
          bd : IbBind = ib_lookup(bp, s, n)
          match bd {
            BdNone => { gd = ib_global_decl(bp, s, n) }
            BdVal | BdAgg | BdMem | BdArr | BdArrI | BdRef | BdView | BdStr | BdArrRef | BdMemRef => { return Option(IbFcAt).None }
          }
        }
      }
      match gd {
        Some(x) => {
          d : Decl = deref(ib_decl_ptr(ib_b_decls(bp), usize(x)))
          cells := lower_layout::global_folded_array_cells(d, src)
          if cells <= 0 { return Option(IbFcAt).None }
          lts := ast::local_type_span(src, d.name_start, d.name_len)
          return ib_fcells_of(bp, a, IbFcB.FbGlobal, usize(x), 0, usize(cells), lts.s, lts.n)
        }
        None => {}
      }
    }
    Expr::Field(fb, fs, fl) => {
      vs := lower_layout::ex_var_ns(fb)
      vn := lower_layout::ex_var_nl(fb)
      if vn == 0 { return Option(IbFcAt).None }
      pao : Option(IbPtrAt) = ib_ptr_name_at(bp, vs, vn)
      match pao {
        Some(pa) => {
          xo : Option(IbPfx) = ib_prefix_at(bp, a, pa.s, pa.n, fs, fl)
          match xo {
            Some(px) => {
              no : Option(u64) = ib_folded_arr_len(bp, a, px.ts, px.tl)
              match no {
                Some(nn) => { return ib_fcells_of(bp, a, IbFcB.FbPtr, usize(pa.v), 8 * px.w, usize(nn), px.ts, px.tl) }
                None => {}
              }
            }
            None => {}
          }
        }
        None => {}
      }
    }
    Expr::Num | Expr::BoolLit | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit | Expr::EnumLit
      | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try | Expr::FloatLit
      | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => {}
  }
  Option(IbFcAt).None
}
## `n` folded cells of the array type spelled `[ts, ts+tn)`, when its declared length is `n` too.
ib_fcells_of := fn(bp : ptr(mut IbB), in out a : rt::Arena, bk : IbFcB, v : usize, off : usize, n : usize, ts : usize, tn : usize) -> Option(IbFcAt) {
  lo : Option(u64) = ib_folded_arr_len(bp, a, ts, tn)
  match lo { Some(ln) => { if usize(ln) != n { return Option(IbFcAt).None } }; None => { return Option(IbFcAt).None } }
  src := ib_b_src(bp)
  es := lower_layout::arr_field_elem_span(src, ts, tn)
  esp : IbSpan = ib_type_span_full(src, es.s, es.n)
  so : Option(IbSt) = ib_agg_named(bp, a, esp.s, esp.n)
  match so {
    Some(st) => { return Option(IbFcAt).Some(IbFcAt(bk = bk, v = v, off = off, n = n, di = st.di, s = st.s, sn = st.n)) }
    None => {}
  }
  Option(IbFcAt).None
}
## The place of cell `x` of `fc` (`at` locates the `bound` trap), as `ib_agarr_elem` for a local array.
ib_fcell_elem := fn(bp : ptr(mut IbB), in out a : rt::Arena, at : ptr(Expr), fc : IbFcAt, x : IbIx) -> Option(IbPlace) {
  match x { IxRefused => { return Option(IbPlace).None }; IxLit(i0) => {}; IxVal(v0) => {} }
  fn_set_agg_field(ib_b_f(bp))
  mut base : VRegId = VRegId(fc.v)
  bk : IbFcB = fc.bk
  match bk {
    IbFcB.FbGlobal => { base = ib_global_addr(bp, a, fc.v, deref(ib_decl_ptr(ib_b_decls(bp), fc.v))) }
    IbFcB.FbPtr => {}
  }
  match x {
    IxLit(i) => {
      return Option(IbPlace).Some(IbPlace(bk = OpndK.OkVReg, bv = i64(usize(base)), di = fc.di, s = fc.s, n = fc.sn, off = fc.off + i * 8))
    }
    IxVal(iv) => {
      q := ib_checked_gep(bp, a, at, IbSeq.SqRef(base, fc.n), iv, 8)
      return Option(IbPlace).Some(IbPlace(bk = OpndK.OkVReg, bv = i64(usize(q)), di = fc.di, s = fc.s, n = fc.sn, off = fc.off))
    }
    IxRefused => {}
  }
  Option(IbPlace).None
}
## `G[i] = v` / `p.xs[i] = v` of a folded cell, in `ib_bs_agarr_index_assign`'s order. Answers false when `b`
## names no such cells (nothing emitted).
ib_bs_fcell_assign := fn(bp : ptr(mut IbB), in out a : rt::Arena, b : ptr(Expr), ix : ptr(Expr), v : ptr(Expr)) -> bool {
  fco : Option(IbFcAt) = ib_fcells(bp, a, b)
  match fco {
    Some(fc) => {
      x : IbIx = ib_index_below(bp, a, fc.n, ix)
      match x { IxRefused => { return true }; IxLit(i) => {}; IxVal(iv) => {} }
      oo : Option(IbObj) = ib_agg(bp, a, v, ib_fcat_el(fc))
      match oo {
        Some(o) => {
          plo : Option(IbPlace) = ib_fcell_elem(bp, a, ix, fc, x)
          match plo { Some(pl) => { ib_copy_to_place(bp, a, pl, o.fr, 8) }; None => {} }
        }
        None => {}
      }
      return true
    }
    None => {}
  }
  false
}
## `copy <place>, $src, n` — a whole aggregate value stored at a place.
ib_copy_to_place := fn(bp : ptr(mut IbB), in out a : rt::Arena, pl : IbPlace, src : FrameId, n : usize) {
  dst := ib_place_addr(bp, a, pl)
  osrc := o_frame(src)
  mut it := inst0(Op.OpCopy)
  set_a(it, dst)
  set_b(it, osrc)
  it.n = n
  k := emit(ib_b_f(bp), a, it)
}
## An array literal `[e0, …]` of layout `r` built element by element at byte `off` of object `fr`, left to
## right, each at the element type and in place (`ib_agg_into`). The object is zeroed first when an
## element could leave a byte undefined — an enum, a padded struct (`ib_agg_lit`'s rule); an array field's
## object already is (`in_field`: `ib_struct_padded` counts such a field as padding). A fill `[v; N]` (one node referenced
## N times) is refused: building it per element would evaluate `v` N times.
ib_agarr_lit := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), r : IbAgArr, fr : FrameId, off : usize, in_field : bool) -> bool {
  match deref(e) {
    Expr::ArrayLit(nel, eh) => {
      if nel != r.n { ib_refuse_expr(bp, e, NyWhy.NwOutside); return false }
      st : IbSt = ib_agarr_el(r)
      if not in_field and not ib_ek_pair(r.ek) and (ib_st_is_enum(bp, st) or ib_struct_padded(bp, a, st)) { ib_zero_obj(bp, a, fr, ib_agarr_bytes(r)) }
      mut g : Option(ptr(mut Arg)) = eh
      mut prev : Option(ptr(Expr)) = Option(ptr(Expr)).None
      mut i : usize = 0
      loop {
        match g {
          Some(gq) => {
            ga := deref(arg_p(gq))
            match prev { Some(pe) => { if pe == ga.e { ib_refuse_expr(bp, e, NyWhy.NwOutside); return false } }; None => {} }
            if not ib_agarr_elem_into(bp, a, ga.e, r, fr, off + i * r.stride) { return false }
            prev = Option(ptr(Expr)).Some(ga.e)
            i = i + 1
            g = ga.next
          }
          None => { break }
        }
      }
      if i != r.n { ib_refuse_expr(bp, e, NyWhy.NwOutside); return false }
      return true
    }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit
      | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::Index | Expr::Try
      | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast
      | Expr::Loop => {}
  }
  ib_refuse_expr(bp, e, NyWhy.NwOutside)
  false
}
## The value `v` of layout `r` built into the array field at byte `off` of object `fr`: a literal in place,
## another array of that layout copied from its own fresh object (it may read the enclosing object).
ib_agarr_into := fn(bp : ptr(mut IbB), in out a : rt::Arena, v : ptr(Expr), r : IbAgArr, fr : FrameId, off : usize) -> bool {
  if ib_is_arr_lit(v) { return ib_agarr_lit(bp, a, v, r, fr, off, true) }
  vo : Option(FrameId) = ib_agarr_value(bp, a, v, r)
  match vo {
    Some(vf) => {
      ib_copy_to_place(bp, a, IbPlace(bk = OpndK.OkFrame, bv = i64(usize(fr)), di = r.di, s = r.s, n = r.sn, off = off), vf, ib_agarr_bytes(r))
      return true
    }
    None => {}
  }
  false
}
## The value `v` of one element of such an array, in an object of its own or the one that holds it.
ib_agarr_elem_value := fn(bp : ptr(mut IbB), in out a : rt::Arena, v : ptr(Expr), r : IbAgArr) -> Option(FrameId) {
  if ib_ek_pair(r.ek) {
    wo : Option(IbVObj) = ib_view_value(bp, a, v, ib_pair_inner(bp, a, r.s, r.sn))
    match wo { Some(w) => { ib_cross_view(bp, ib_vobj_el(w)); return Option(FrameId).Some(w.fr) }; None => { return Option(FrameId).None } }
  }
  oo : Option(IbObj) = ib_agg(bp, a, v, ib_agarr_el(r))
  match oo { Some(o) => { return Option(FrameId).Some(o.fr) }; None => {} }
  Option(FrameId).None
}
## The value `e` of one element of such an array, built at byte `off` of object `fr`.
ib_agarr_elem_into := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), r : IbAgArr, fr : FrameId, off : usize) -> bool {
  if ib_ek_pair(r.ek) { return ib_view_pair_into(bp, a, e, ib_pair_inner(bp, a, r.s, r.sn), fr, off) }
  ib_agg_into(bp, a, e, ib_agarr_el(r), fr, off)
}
ib_is_arr_lit := fn(v : ptr(Expr)) -> bool {
  match deref(v) {
    Expr::ArrayLit(nel, eh) => { true }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit | Expr::Field
      | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::Index | Expr::Try | Expr::FloatLit
      | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => { false }
  }
}
## The value `v` of layout `r` in a FRESH object of its own: a literal built into it, an array local of the
## same layout copied into it (a local never shares another's memory, and a literal reading the array it
## is assigned to sees the old elements).
ib_agarr_value := fn(bp : ptr(mut IbB), in out a : rt::Arena, v : ptr(Expr), r : IbAgArr) -> Option(FrameId) {
  match deref(v) {
    Expr::ArrayLit(nel, eh) => {
      fr := ib_agarr_obj(bp, a, r)
      if ib_agarr_lit(bp, a, v, r, fr, 0, false) { return Option(FrameId).Some(fr) }
      return Option(FrameId).None
    }
    ## A local's, a parameter's or a field's array, or one at a deeper place (`ib_deep_agarr`).
    Expr::Var | Expr::Field => {
      apo : Option(IbAgAt) = ib_deep_agarr(bp, a, v)
      match apo {
        Some(ap) => {
          if ib_agarr_same(ib_agarr_layout(ap), r) {
            fr2 := ib_agarr_obj(bp, a, r)
            src2 := ib_place_addr(bp, a, ib_agarr_run(ap))
            ib_copy_into(bp, a, fr2, src2, ib_agarr_bytes(r))
            return Option(FrameId).Some(fr2)
          }
        }
        None => {}
      }
    }
    Expr::Num | Expr::BoolLit | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit
      | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::Index | Expr::Try | Expr::FloatLit
      | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => {}
  }
  if not ib_b_failed(bp) { ib_refuse_expr(bp, v, NyWhy.NwOutside) }
  Option(FrameId).None
}
## The element type an unannotated array literal spells when every element is a struct literal of one
## struct, or an enum literal of one enum, the builder lays out: the first element's type name. `None` for
## any other literal (the builder never infers an element type of its own).
ib_agarr_lit_elem := fn(bp : ptr(mut IbB), in out a : rt::Arena, v : ptr(Expr)) -> Option(IbSpan) {
  match deref(v) {
    Expr::ArrayLit(nel, eh) => {
      mut sp : IbSpan = IbSpan(s = 0, n = 0)
      mut di : usize = 0
      mut g : Option(ptr(mut Arg)) = eh
      mut cnt : usize = 0
      loop {
        match g {
          Some(gq) => {
            ga := deref(arg_p(gq))
            mut eso : Option(IbSt) = Option(IbSt).None
            mut nsp : IbSpan = IbSpan(s = 0, n = 0)
            ge : ptr(Expr) = ga.e
            match deref(ge) {
              Expr::StructLit(ss, sl, nf, fh) => { eso = ib_struct_named(bp, a, ss, sl); nsp = ib_sp(bp, a, ss, sl)? }
              Expr::EnumLit(es, el, vs, vl, np, ph) => { eso = ib_enum_named(bp, a, es, el); nsp = ib_sp(bp, a, es, el)? }
              Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::Field
                | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try | Expr::FloatLit
                | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast
                | Expr::Loop => { return Option(IbSpan).None }
            }
            match eso {
              Some(est) => {
                if cnt == 0 { di = est.di; sp = nsp } else { if est.di != di { return Option(IbSpan).None } }
              }
              None => { return Option(IbSpan).None }
            }
            cnt = cnt + 1
            g = ga.next
          }
          None => { break }
        }
      }
      if cnt == 0 or cnt != nel { return Option(IbSpan).None }
      return Option(IbSpan).Some(sp)
    }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit | Expr::Field
      | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::Index | Expr::Try | Expr::FloatLit
      | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => {}
  }
  Option(IbSpan).None
}
## `xs : [P; N] = v`, or `xs := ys` of such an array local (the caller's `ib_bs_arr_decl` when `ib_arr_of`
## answers `None`): the value in a fresh object of its own, bound after it is built (so the initializer
## still sees an outer `xs`).
ib_bs_agarr_decl := fn(bp : ptr(mut IbB), in out a : rt::Arena, h : ptr(mut Stmt), ns : usize, nl : usize, ts : usize, tn : usize, v : ptr(Expr)) {
  ro : Option(IbAgArr) = ib_agarr_ty(bp, a, ts, tn)
  match ro {
    Some(r) => {
      fro : Option(FrameId) = ib_agarr_value(bp, a, v, r)
      match fro { Some(fr) => { ib_bind_arr(bp, a, ns, nl, fr, ts, tn) }; None => {} }
    }
    None => { ib_refuse_assign(bp, h, Construct.SAssignAgArr) }
  }
}
## `xs = v` into the aggregate-element array local in object `fr`, annotated `[ts, ts+tn)`: the value in
## its own object first, then copied.
ib_bs_agarr_assign := fn(bp : ptr(mut IbB), in out a : rt::Arena, h : ptr(mut Stmt), fr : FrameId, ts : usize, tn : usize, v : ptr(Expr)) {
  ro : Option(IbAgArr) = ib_agarr_ty(bp, a, ts, tn)
  match ro {
    Some(r) => {
      fro : Option(FrameId) = ib_agarr_value(bp, a, v, r)
      match fro { Some(sf) => { ib_copy_obj(bp, a, fr, sf, ib_agarr_bytes(r)) }; None => {} }
    }
    None => { ib_refuse_assign(bp, h, Construct.SAssignAgArr) }
  }
}
## `xs[i] = v` into an aggregate-element array local, in `ib_bs_index_assign`'s order: the index, then the
## value in its own object (it may read `xs`), then the checked element place, and a copy into it.
## Answers false when `b` is not such an array (nothing emitted).
ib_bs_agarr_index_assign := fn(bp : ptr(mut IbB), in out a : rt::Arena, b : ptr(Expr), ix : ptr(Expr), v : ptr(Expr)) -> bool {
  gpo : Option(IbAgAt) = ib_deep_agarr(bp, a, b)
  match gpo {
    Some(gp) => {
      if not ib_agarr_writable(bp, a, b, gp) { ib_refuse_expr(bp, b, NyWhy.NwOutside); return true }
      x : IbIx = ib_index_below(bp, a, gp.n, ix)
      match x { IxRefused => { return true }; IxLit(i) => {}; IxVal(iv) => {} }
      sfo : Option(FrameId) = ib_agarr_elem_value(bp, a, v, ib_agarr_layout(gp))
      match sfo {
        Some(sf) => {
          plo : Option(IbPlace) = ib_agarr_elem(bp, a, ix, gp, x)
          match plo { Some(pl) => { ib_copy_to_place(bp, a, pl, sf, gp.size) }; None => {} }
        }
        None => {}
      }
      return true
    }
    None => { return ib_b_failed(bp) }
  }
  false
}
## `xs[i].f = v`, `f` a scalar, struct or enum field of a struct element (`ib_bs_store_field`), in OP-13's order (Memory §1.6 "Store", #2056):
## the place first — the index and its check at its own site (CG-13), so `xs[10].f = f()` traps before
## `f()` runs — then the value at the field's declared type, then the `store`. (The element's own check
## after the value is OP-10's, for a whole element `xs[i] = v` only.) Answers false when `b` is not an
## aggregate-element array local (nothing emitted).
ib_bs_agarr_field_assign := fn(bp : ptr(mut IbB), in out a : rt::Arena, h : ptr(mut Stmt), b : ptr(Expr), ix : ptr(Expr), fs : usize, fl : usize, fv : ptr(Expr)) -> bool {
  gpo : Option(IbAgAt) = ib_deep_agarr(bp, a, b)
  match gpo {
    Some(gp) => {
      if not ib_agarr_writable(bp, a, b, gp) { ib_refuse_expr(bp, b, NyWhy.NwOutside); return true }
      x : IbIx = ib_index_below(bp, a, gp.n, ix)
      match x { IxRefused => { return true }; IxLit(i) => {}; IxVal(iv) => {} }
      plo : Option(IbPlace) = ib_agarr_elem(bp, a, ix, gp, x)
      ib_bs_store_field(bp, a, h, plo, fs, fl, fv)
      return true
    }
    None => { return ib_b_failed(bp) }
  }
  false
}
## `mut x : T` with no initializer, of an aggregate type — a struct or enum the builder lays out, or a
## fixed array of kernel scalars or of those: its frame object, bound, and NO store (Declarations §4, §5:
## "no store is emitted until the definite assignment"; Types §9.4: no zeroing). Sema's definite
## assignment orders a write before every read. Any other aggregate (a view, a `str`) is refused.
ib_bs_uninit_decl := fn(bp : ptr(mut IbB), in out a : rt::Arena, h : ptr(mut Stmt), ns : usize, nl : usize) {
  src := ib_b_src(bp)
  lts := ast::local_type_span(src, ns, nl)
  if lts.n != 0 {
    if lower_layout::arr_field_elem_span(src, lts.s, lts.n).n != 0 {
      ro : Option(IbArr) = ib_arr_of(bp, a, lts.s, lts.n, false)
      match ro {
        Some(r) => {
          fr := new_frame(ib_b_f(bp), a, ib_arr_bytes(r), r.stride)
          ib_bind_arr(bp, a, ns, nl, fr, lts.s, lts.n)
          return
        }
        None => {}
      }
      go : Option(IbAgArr) = ib_agarr_ty(bp, a, lts.s, lts.n)
      match go {
        Some(gr) => {
          gf := ib_agarr_obj(bp, a, gr)
          ib_bind_arr(bp, a, ns, nl, gf, lts.s, lts.n)
          return
        }
        None => {}
      }
    } else {
      if lower_layout::view_elem_span(src, lts.s, lts.n).n == 0 and not ib_spells_str(src, lts.s, lts.n) {
        so : Option(IbSt) = ib_agg_named(bp, a, lts.s, lts.n)
        match so {
          Some(st) => {
            sf := ib_new_obj(bp, a, st)
            ib_bind_agg(bp, a, ns, nl, sf, st)
            return
          }
          None => {}
        }
      }
    }
  }
  ib_refuse_assign(bp, h, Construct.SAssignUninit)
}

## A one-word kernel scalar (8 bytes): what a pointer or an address-taken local may move (see above).
ib_ks_word := fn(k : IbKS) -> bool { kty_bytes(k.ty) == 8 }
## A scalar whose place holds exactly the value: a word, or an `f32`'s four bytes. An `f32` place is never
## shared with a legacy-emitted function (`f32cell`), so no reader expects a whole word there.
ib_ks_cell := fn(k : IbKS) -> bool { ib_ks_word(k) or kty_eq(k.ty, Kty.KF32) }
## A kernel integer or `bool` narrower than a word: what a `deref(p)` READ may load at its own width.
ib_ks_narrow_int := fn(k : IbKS) -> bool {
  match k.ty {
    KI8 | KI16 | KI32 | KBool => { true }
    KI64 | KPtr | KF32 | KF64 | KNone => { false }
  }
}
## May a scalar local of type `k` whose address is taken live in its one-word frame object? A word scalar
## may. A narrow one is stored there as the canonical word (`ib_mem_local`) and read at its own width, so a
## store through the pointer, at that width or as the whole word, is read back either way. A reader of the
## WHOLE word is only a callee that takes the local as a scalar `out` / `in out` place (`place`, #1962): a
## narrow store leaves an unsigned value or a `bool` canonical there, and may leave a signed one without
## its sign, so a signed narrow local that is both is refused. `bitsN` has no sign and is too; an `f32` place holds the value itself.
ib_ks_taken_ok := fn(k : IbKS, place : bool) -> bool {
  if ib_ks_cell(k) { return true }
  if not ib_ks_narrow_int(k) { return false }
  if kty_is_bool(k.ty) { return true }
  match k.sg { SgU => { true }; SgS => { not place }; SgNone => { false } }
}
## The place-free field of a whole scalar at an address: offset 0, type `k`.
ib_word_fld := fn(k : IbKS) -> IbFld { IbFld(off = ByteOff(0), ty = k.ty, sg = k.sg, be = false) }

## `deref(p)` of a scalar: a `load` at sema's type of the read. A narrower one (#1995) is a `load` of
## the place's low bytes at that width: every target is little-endian, and every legacy writer through a
## pointer leaves the value in those bytes, whether it stores them alone or the canonical word. The
## STORE is `ib_bs_deref_assign`, the "places" band.
ib_bx_deref := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), pe : ptr(Expr)) -> Option(VRegId) {
  pv := ib_bx(bp, a, pe)?
  if not kty_is_ptr(vreg_ty(ib_b_f(bp), usize(pv))) { return ib_no(bp, e, NyWhy.NwDisagree) }
  k := ib_ty(bp, e)?
  if not ib_ks_cell(k) and not ib_ks_narrow_int(k) {
    sp : Option(u64) = expr_span(e)
    ib_refuse(bp, Construct.EDerefNarrow, NyWhy.NwOutside, sp)
    return Option(VRegId).None
  }
  opv := o_vreg(pv)
  lv := ib_load_at(bp, a, opv, ib_word_fld(k))
  Option(VRegId).Some(lv)
}
## A kernel integer or `bool` narrower than a word that a STORE through a pointer may write at its own width
## (#549). The bytes above it stay as they are. A legacy reader of a narrow local loads its whole word, which
## is right while those bytes are zero, as they are for an unsigned value and a `bool`. Above a signed one they
## repeat the old sign, so that store is refused.
ib_ks_store_narrow := fn(k : IbKS) -> bool {
  if not ib_ks_narrow_int(k) { return false }
  match k.sg { SgU | SgNone => { true }; SgS => { false } }
}
## `deref(p) = v` (OP-13, Memory §1.6 "Store"; #2056): the place first — the pointer operand `pe`, any
## operand whose pointee is spelled or recorded (`ib_store_pointee`: a pointer name, a call, a field, a
## `bitcast`, under `unchecked`) — then the value, then the store. So `deref(pl()) = rv()` runs `pl`
## before `rv`. A kernel scalar pointee is a `store` at its own width (`ib_ks_store_narrow`). An aggregate pointee a place through a
## pointer may be — an enum, or a struct `ib_struct_ptr_ok` admits, the rule a whole `deref(p)` read
## takes (`ib_deref_agg_type`) — is built in its own object first, since it may read the pointee
## (`deref(p) = P(a = p.b, b = p.a)`, #952), then copied into the place.
ib_bs_deref_assign := fn(bp : ptr(mut IbB), in out a : rt::Arena, h : ptr(mut Stmt), pe : ptr(Expr), dv : ptr(Expr)) {
  po : Option(IbSpan) = ib_store_pointee(bp, a, pe)
  match po {
    Some(ps) => {
      ko : Option(IbKS) = ib_name_ks(ib_b_src(bp), ps.s, ps.n)
      match ko {
        Some(k) => {
          if ib_ks_cell(k) or ib_ks_store_narrow(k) {
            pvo : Option(VRegId) = ib_deref_assign_ptr(bp, a, h, pe)
            match pvo {
              Some(pv) => {
                vo : Option(VRegId) = ib_value_ctx(bp, a, dv, k)
                match vo { Some(v) => { opv := o_vreg(pv); ib_store_at(bp, a, opv, ib_word_fld(k), v) }; None => {} }
              }
              None => {}
            }
            return
          }
        }
        None => {
          ## Slice 20: a `str` pointee is the pair of words a `str` local is (Types §7).
          if ib_targ_str(ib_b_decls(bp), ib_b_src(bp), ps.s, ps.n) {
            spo : Option(VRegId) = ib_deref_assign_ptr(bp, a, h, pe)
            match spo {
              Some(sp) => {
                swo : Option(IbVObj) = ib_view_value(bp, a, dv, Option(IbVEl).Some(ib_str_el()))
                match swo {
                  Some(sw) => {
                    spl := IbPlace(bk = OpndK.OkVReg, bv = i64(usize(sp)), di = 0, s = 0, n = 0, off = 0)
                    ib_copy_to_place(bp, a, spl, sw.fr, 16)
                    fn_set_deref_whole(ib_b_f(bp))
                  }
                  None => {}
                }
              }
              None => {}
            }
            return
          }
          sto : Option(IbSt) = ib_agg_named(bp, a, ps.s, ps.n)
          match sto {
            Some(st) => {
              ## A BYTE-tier struct is its §6.1 image (Types §6.1): all `st.size` bytes of it move, as the
              ## whole read `deref(p)` takes them (`ib_deref_agg_type`).
              if ib_st_is_enum(bp, st) or ib_deref_byte_whole(bp, a, st) or ib_struct_ptr_ok(bp, a, st) {
                pvo : Option(VRegId) = ib_deref_assign_ptr(bp, a, h, pe)
                match pvo {
                  Some(pv) => {
                    oo : Option(IbObj) = ib_agg(bp, a, dv, st)
                    match oo {
                      Some(o) => {
                        pl := IbPlace(bk = OpndK.OkVReg, bv = i64(usize(pv)), di = st.di, s = st.s, n = st.n, off = 0)
                        ib_copy_to_place(bp, a, pl, o.fr, st.size)
                        ## Two legacy emitters store such a pointee as one word (#1727): `ir::fn_deref_whole`.
                        fn_set_deref_whole(ib_b_f(bp))
                      }
                      None => {}
                    }
                  }
                  None => {}
                }
                return
              }
            }
            None => {}
          }
        }
      }
    }
    None => {}
  }
  ib_refuse_stmt(bp, h, NyWhy.NwOutside)
}
## The pointer operand of `deref(pe) = v`, evaluated: a `ptr` value, else the statement is refused.
ib_deref_assign_ptr := fn(bp : ptr(mut IbB), in out a : rt::Arena, h : ptr(mut Stmt), pe : ptr(Expr)) -> Option(VRegId) {
  po : Option(VRegId) = ib_bx(bp, a, pe)
  match po {
    Some(pv) => {
      if kty_is_ptr(vreg_ty(ib_b_f(bp), usize(pv))) { return po }
      ib_refuse_stmt(bp, h, NyWhy.NwDisagree)
    }
    None => {}
  }
  Option(VRegId).None
}
## `ptr(x)`: the address of a local in memory — a WORD- or BYTE-tier struct local's object, an address-taken
## scalar local's (`ib_scan_taken` made it one), or a whole array local's (#1995). Sema's record of the
## expression must be a pointer.
ib_bx_addr_of := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), pl : ptr(Expr)) -> Option(VRegId) {
  fn_set_place_out(ib_b_f(bp))
  match deref(pl) {
    Expr::Var(s, n) => {
      if ib_names_global(bp, s, n) { return ib_addr_global(bp, a, e, s, n) }
      bd : IbBind = ib_lookup(bp, s, n)
      match bd {
        BdAgg(fr, sd, ts, tn) => {
          sto : Option(IbSt) = ib_struct_bound(bp, a, sd, ts, tn)
          match sto {
            Some(st) => { if ib_byte_ref_ok(bp, a, st) or ib_struct_word(bp, a, st) { return ib_addr_frame(bp, a, e, fr) } }
            None => {}
          }
        }
        BdMem(mf, mns) => { return ib_addr_frame(bp, a, e, mf) }
        ## `ptr(x)` of a scalar `out` / `in out` parameter: the builder refuses such a parameter at the
        ## signature (`CSigParamTaken`), so this arm is reached by no built function.
        BdMemRef(mrv, mrn) => {}
        ## `ptr(xs)` of a whole array local (#1995): its frame object's address, when the element
        ## stride is one every reader agrees on (`ib_arr_addr_agreed`).
        BdArr(af, ats, atn) => {
          ro : Option(IbArr) = ib_arr_of(bp, a, ats, atn, false)
          if ib_arr_addr_agreed(ro) { return ib_addr_frame(bp, a, e, af) }
        }
        BdArrI(xf, xn, xes, xen) => {
          xo : Option(IbArr) = ib_arr_inf_of(bp, a, xn, xes, xen)
          if ib_arr_addr_agreed(xo) { return ib_addr_frame(bp, a, e, xf) }
        }
        ## `ptr(xs)` of an array parameter: the address it arrived as (8-byte elements only,
        ## `ib_arr_param_of`). For `out` / `in out` that is the caller's place (Functions §2.1); an `in` one
        ## is immutable, so the pointer is a `ptr(T)` and reads the memory `xs[i]` reads.
        BdArrRef(qv, qn, qes, qel) => {
          qk := ib_ty(bp, e)?
          if not kty_is_ptr(qk.ty) { return ib_no(bp, e, NyWhy.NwDisagree) }
          return Option(VRegId).Some(qv)
        }
        BdVal(v, vts, vtn) => {}
        ## #2239: `ptr(p)` of an `out` / `in out` struct parameter — the caller's place (Functions §2.1),
        ## whose address the parameter arrived as. An `in` one whose address is taken is a local
        ## (`ib_agg_param`), so it is `BdAgg` above.
        BdRef(rv, rsd, rts, rtn) => {
          rso : Option(IbSt) = ib_struct_bound(bp, a, rsd, rts, rtn)
          match rso {
            Some(rst) => {
              if ib_byte_ref_ok(bp, a, rst) or ib_struct_word(bp, a, rst) {
                rk := ib_ty(bp, e)?
                if not kty_is_ptr(rk.ty) { return ib_no(bp, e, NyWhy.NwDisagree) }
                return Option(VRegId).Some(rv)
              }
            }
            None => {}
          }
        }
        ## A slice local is the same pair, so its address is a `ptr(Slice(T))`; not one whose
        ## run the reader behind the pointer may step by another stride (`ib_view_agreed`). The twins
        ## decline the function as for a `str`, but for a view of structs, enums or views, which their legacy
        ## emitters take as the library's struct.
        BdView(wf, wes, wen) => {
          if wen != 0 {
            weo : Option(IbVEl) = ib_view_elem(bp, a, wes, wen)
            match weo {
              Some(we) => {
                if ib_view_agreed(we) {
                  ib_cross_view(bp, we)
                  if not ib_vel_agg(we) and we.di == 0 { fn_set_deref_whole(ib_b_f(bp)) }
                  return ib_addr_frame(bp, a, e, wf)
                }
              }
              None => {}
            }
          }
        }
        ## Slice 20: a `str` local is its pair of words (Types §7), so its address is a `ptr(str)`. The twins
        ## decline the function with a whole `str` pointee, as `ib_view_deref`'s does.
        BdStr(sf) => { fn_set_deref_whole(ib_b_f(bp)); return ib_addr_frame(bp, a, e, sf) }
        BdNone => { return ib_addr_global(bp, a, e, s, n) }
      }
    }
    Expr::Index(xb, xi) => { return ib_addr_elem(bp, a, e, pl, xb, xi) }
    Expr::Field(fb, fs, fl) => { return ib_addr_field(bp, a, e, pl, fb, fs, fl) }
    Expr::Num | Expr::BoolLit | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit
      | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Try
      | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast
      | Expr::Loop => {}
  }
  ib_no(bp, e, NyWhy.NwOutside)
}
## `ptr(xs[i])` (Memory §4.1): the place the load `xs[i]` reads, under the same bound check (Types §6.4) —
## a scalar element of an array local, parameter or field, or of a module global's word array; or a whole
## element that is a WORD-tier struct (#1705). The array's stride must be one every reader steps by
## (`ib_elem_addr_agreed`), because a pointer to an element is also how a run of them is handed over.
ib_addr_elem := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), pl : ptr(Expr), xb : ptr(Expr), xi : ptr(Expr)) -> Option(VRegId) {
  k := ib_ty(bp, e)?
  if not kty_is_ptr(k.ty) { return ib_no(bp, e, NyWhy.NwDisagree) }
  if ib_reads_global(bp, xb) {
    gd : Option(u64) = ib_global_cells_decl(bp, xb)
    match gd { Some(x) => { return ib_addr_elem_global(bp, a, e, pl, usize(x), xi) }; None => {} }
  }
  apo : Option(IbArrAt) = ib_arr_place(bp, a, xb)
  match apo {
    Some(ap) => {
      if not ib_elem_addr_agreed(ap) or (ap.stride != 8 and ib_addr_writes(bp, pl)) { return ib_no(bp, e, NyWhy.NwOutside) }
      x : IbIx = ib_arr_index(bp, a, ap, xi)
      eo : Option(IbElem) = ib_arr_elem(bp, a, pl, ap, x)
      match eo {
        Some(el) => { return Option(VRegId).Some(ib_place_ptr(bp, a, IbPlace(bk = el.bk, bv = el.bv, di = 0, s = 0, n = 0, off = usize(el.off)))) }
        None => { return Option(VRegId).None }
      }
    }
    None => {}
  }
  ib_addr_struct(bp, a, e, pl)
}
## May the address of place `pl` be written through: is it spelled `ptr(mut …)`? The AST drops the marker,
## so it is read as `sema::sema_addr_of_mut_immutable_span` reads it; a place with no root name counts as
## written. A legacy store through a pointer moved a whole word before #2488 (#549), over the neighbours of
## a narrower element, so `ptr(mut bs[i])` of one is refused; that is not measured again since.
ib_addr_writes := fn(bp : ptr(mut IbB), pl : ptr(Expr)) -> bool {
  root := sema::sema_place_root_var(pl)
  if root.n == 0 or not ast::is_source_name(root.s) { return true }
  ast::local_is_mut(ib_b_src(bp), root.s)
}
## Whether `b` is a name that denotes a module value here: its span is one's own, or no binding of this
## function has the name (Modules §3, #1565).
ib_reads_global := fn(bp : ptr(mut IbB), b : ptr(Expr)) -> bool {
  s := lower_layout::ex_var_ns(b)
  n := lower_layout::ex_var_nl(b)
  if n == 0 { return false }
  if ib_names_global(bp, s, n) { return true }
  bd : IbBind = ib_lookup(bp, s, n)
  match bd {
    BdNone => { true }
    BdVal(v, vts, vtn) => { false }
    BdAgg(fr, sd, ts, tn) => { false }
    BdMem(mf, mns) => { false }
    BdMemRef(mrv, mrn) => { false }
    BdArr(af, ats, atn) => { false }
    BdArrI(xf, xn, xes, xen) => { false }
    BdArrRef(qv, qn, qes, qel) => { false }
    BdRef(rv, rsd, rts, rtn) => { false }
    BdView(wf, wes, wen) => { false }
    BdStr(sf) => { false }
  }
}
## `ptr(G[i])` of module global `di`, a word array: `addr @G`, `bound i, N` for a runtime index, `gep`.
ib_addr_elem_global := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), pl : ptr(Expr), di : usize, xi : ptr(Expr)) -> Option(VRegId) {
  if not ib_global_addressable(bp, a, di) { return ib_no(bp, e, NyWhy.NwOutside) }
  d : Decl = deref(ib_decl_ptr(ib_b_decls(bp), di))
  cells := usize(lower_layout::global_word_array_cells(d))
  ix : IbIx = ib_index_below(bp, a, cells, xi)
  match ix {
    IxLit(i) => {
      ga := ib_global_addr(bp, a, di, d)
      return Option(VRegId).Some(ib_place_ptr(bp, a, IbPlace(bk = OpndK.OkVReg, bv = i64(usize(ga)), di = 0, s = 0, n = 0, off = i * 8)))
    }
    IxVal(iv) => {
      gv := ib_global_addr(bp, a, di, d)
      return Option(VRegId).Some(ib_checked_gep(bp, a, pl, IbSeq.SqRef(gv, cells), iv, 8))
    }
    IxRefused => {}
  }
  Option(VRegId).None
}
## `ptr(s.f)` (Memory §4.1): the place the load `s.f` reads, `s` any struct place (`ib_place_of`). A
## scalar field must be one 8-byte word in the native order: a legacy reader takes a narrower one's whole
## slot (#549), and no plain pointer reads the other byte order. An array field needs an agreed stride, a
## struct field the WORD tier.
ib_addr_field := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), pl : ptr(Expr), fb : ptr(Expr), fs : usize, fl : usize) -> Option(VRegId) {
  k := ib_ty(bp, e)?
  if not kty_is_ptr(k.ty) { return ib_no(bp, e, NyWhy.NwDisagree) }
  apo : Option(IbArrAt) = ib_arr_place(bp, a, pl)
  match apo {
    Some(ap) => {
      if not ib_elem_agreed(ap.stride, ap.ty) { return ib_no(bp, e, NyWhy.NwOutside) }
      return Option(VRegId).Some(ib_place_ptr(bp, a, IbPlace(bk = ap.bk, bv = ap.bv, di = 0, s = 0, n = 0, off = usize(ap.off))))
    }
    None => {}
  }
  so : Option(IbPlace) = ib_place_of(bp, a, fb)
  match so {
    Some(sp) => {
      sto : Option(IbSt) = ib_place_st(bp, a, sp)
      match sto {
        Some(st) => {
          sbo : Option(IbSub) = ib_field_agg(bp, a, st, fs, fl)
          match sbo {
            Some(sb) => {
              if not ib_struct_word(bp, a, ib_sub_st(sb)) { return ib_no(bp, e, NyWhy.NwOutside) }
              return Option(VRegId).Some(ib_place_ptr(bp, a, IbPlace(bk = sp.bk, bv = sp.bv, di = sb.di, s = sb.s, n = sb.n, off = sp.off + sb.off)))
            }
            None => {}
          }
          fo : Option(IbFld) = ib_field(bp, a, st, fs, fl)
          match fo {
            Some(fd) => {
              if fd.be or not ib_ks_word(IbKS(ty = fd.ty, sg = fd.sg)) { return ib_no(bp, e, NyWhy.NwOutside) }
              return Option(VRegId).Some(ib_place_ptr(bp, a, IbPlace(bk = sp.bk, bv = sp.bv, di = sp.di, s = sp.s, n = sp.n, off = sp.off + usize(fd.off))))
            }
            None => {}
          }
        }
        None => {}
      }
    }
    None => {}
  }
  ib_no(bp, e, NyWhy.NwOutside)
}
## The address of the WORD-tier struct at place `pl`, whose `ptr` node is `e`.
ib_addr_struct := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), pl : ptr(Expr)) -> Option(VRegId) {
  po : Option(IbPlace) = ib_place_of(bp, a, pl)
  match po {
    Some(p) => {
      sto : Option(IbSt) = ib_place_st(bp, a, p)
      match sto { Some(st) => { if ib_struct_word(bp, a, st) { return Option(VRegId).Some(ib_place_ptr(bp, a, p)) } }; None => {} }
    }
    None => {}
  }
  ib_no(bp, e, NyWhy.NwOutside)
}
## `ptr(G)` of a module global (#1995, #1706): `addr @G`, its static storage (Memory §2.3), so every
## `ptr(G)` in the program is one address. Only a global whose data cells are the layout a reader through
## the pointer uses is admitted; any other falls back (D7).
ib_addr_global := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), s : usize, n : usize) -> Option(VRegId) {
  gd : Option(u64) = ib_global_decl(bp, s, n)
  match gd {
    Some(x) => {
      di := usize(x)
      if ib_global_addressable(bp, a, di) {
        k := ib_ty(bp, e)?
        if not kty_is_ptr(k.ty) { return ib_no(bp, e, NyWhy.NwDisagree) }
        d : Decl = deref(ib_decl_ptr(ib_b_decls(bp), di))
        ga := ib_global_addr(bp, a, di, d)
        return Option(VRegId).Some(ga)
      }
    }
    None => {}
  }
  ib_no(bp, e, NyWhy.NwOutside)
}
## Do module value `di`'s data cells hold its declared type at the layout a pointer to it is read by? A
## scalar: one word, whose low bytes are a narrower value (`ib_bx_deref`). An array: one word per element,
## so an 8-byte element only (Types §6.4). A struct: `ib_global_struct`'s word image. Asking emits nothing.
ib_global_addressable := fn(bp : ptr(mut IbB), in out a : rt::Arena, di : usize) -> bool {
  src := ib_b_src(bp)
  d : Decl = deref(ib_decl_ptr(ib_b_decls(bp), di))
  if ast::binding_is_comptime(src, d.name_start) or not expr_present(d.value) { return false }
  ## The cell of an `f32` holds an `f64`, and that of a float constant may hold its integer literal's word.
  if fglobal_is(fglobal_of(ib_b_decls(bp), src, d)) or f32_in_decl(ib_b_decls(bp), src, d) { return false }
  if lower_layout::global_word_array_cells(d) > 0 {
    ## An array of integer literals with no annotation has the default integer element (Types §3.2), one word.
    ## One of `bool` or `char` literals has a one-byte element, which its cells do not lay out.
    lt := ast::local_type_span(src, d.name_start, d.name_len)
    if lt.n == 0 { return ib_lit_is_int(expr_arr_elem0(d.value)) }
    eko : Option(IbKS) = ib_global_cell_ks(bp, d)
    match eko { Some(ek) => { return ib_ks_word(ek) }; None => { return false } }
  }
  if ib_global_cell(bp, d) {
    ## x86_64 gives an immutable global one cell for the program only over a foldable word (`global_has_ro_cell`).
    if not ast::local_is_mut(src, d.name_start) and not lower_layout::ex_is_foldable_word(d.value) { return false }
    lts := ast::local_type_span(src, d.name_start, d.name_len)
    if lts.n == 0 or lower_layout::global_has_brand_cell(ib_b_decls(bp), src, d) { return true }
    ko : Option(IbKS) = ib_name_ks(src, lts.s, lts.n)
    match ko { Some(k) => { return not kty_is_float(k.ty) }; None => { return false } }
  }
  sto : Option(IbSt) = ib_global_struct(bp, a, Option(u64).Some(u64(di)), IbGRead.GrAddr)
  match sto { Some(st) => { true }; None => { false } }
}
## The first element of the array literal `v`, or `v` itself when it is none or is empty.
expr_arr_elem0 := fn(v : ptr(Expr)) -> ptr(Expr) {
  match lower_layout::ex_array_lit_ehead(v) { Some(gq) => { (deref(arg_p(gq))).e }; None => { v } }
}
## Is the literal word `e` an INTEGER one: an integer literal, or arithmetic over one? A `char` literal is a
## `Num` without a source span (`parser::char_lit_val`).
ib_lit_is_int := fn(e : ptr(Expr)) -> bool {
  match deref(e) {
    Expr::Num(v, s, n) => { n != 0 }
    Expr::Bin(op, l, r) => { ib_lit_is_int(l) or ib_lit_is_int(r) }
    Expr::BoolLit | Expr::Var | Expr::If | Expr::Match | Expr::Call | Expr::StructLit | Expr::Field
      | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index
      | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda
      | Expr::FnRef | Expr::Bitcast | Expr::Loop => { false }
  }
}
## May the address of an IR-laid-out array local `ro` leave the function (#1995, Q4)? Element `i` is at
## `base + i * stride` (Types §6.4). A legacy-emitted reader of the pointee meets it only through
## `deref(p)` whole (#1809) or a raw pointer, and both read a 1-byte or an 8-byte element at that same
## stride; a 2- or 4-byte element's legacy copy is refused (#1559). So exactly those two strides are
## admitted, and any other array stays refused (the function falls back), never guessed.
ib_arr_addr_agreed := fn(ro : Option(IbArr)) -> bool {
  match ro {
    Some(r) => { ib_stride_agreed(r.stride) }
    None => { false }
  }
}
## May this function READ the pointee of array type `ro` while a legacy body may have laid it out? As
## `ib_arr_addr_agreed`, and not a `bool` array, whose elements a legacy body lays out one per word.
ib_arr_read_agreed := fn(ro : Option(IbArr)) -> bool {
  match ro {
    Some(r) => { ib_arr_addr_agreed(ro) and not kty_is_bool(r.ty) }
    None => { false }
  }
}
## The element strides the emitters step an integer array by (`ib_arr_addr_agreed`).
ib_stride_agreed := fn(stride : usize) -> bool { stride == 1 or stride == 8 }
## The same for an array element or field whose address leaves, and for one read through a pointer: not of
## `bool` (`ib_arr_read_agreed`).
ib_elem_agreed := fn(stride : usize, ty : Kty) -> bool { ib_stride_agreed(stride) and not kty_is_bool(ty) }
## May the address of ONE element leave: as `ib_elem_agreed`, and not a signed byte's, which a legacy
## `deref(p)` does not extend by its sign.
ib_elem_addr_agreed := fn(ap : IbArrAt) -> bool {
  mut ok := ib_elem_agreed(ap.stride, ap.ty)
  if ok and ap.stride == 1 {
    match ap.sg { SgS => { ok = false }; SgU | SgNone => {} }
  }
  ok
}
ib_addr_frame := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), fr : FrameId) -> Option(VRegId) {
  k := ib_ty(bp, e)?
  if not kty_is_ptr(k.ty) { return ib_no(bp, e, NyWhy.NwDisagree) }
  d := ib_fresh(bp, a, k)
  mut it := inst0(Op.OpAddrFrame)
  it.ty = Kty.KPtr
  set_dst(it, d)
  ofr := o_frame(fr)
  set_a(it, ofr)
  i := emit(ib_b_f(bp), a, it)
  Option(VRegId).Some(d)
}

## ── address-taken scalar locals (slice 3b) ──
##
## A local whose address `ptr(x)` is taken anywhere in the function lives in a frame object (§3.3), so
## the pointer and the name see one memory. `ib_scan_taken` collects those names before the body is
## built — by NAME, so a shadowing local of the same name is put in memory too (correct, only slower).
## The scan walks the constructs the builder builds (`match` arms and enum literals since slice 4a); a
## `ptr(x)` hidden in one it does not is never reached either, because the builder refuses that construct first, and `ptr(x)` of a
## local the scan missed is refused (`ib_bx_addr_of`), never a wrong address.

## Was `ptr([s, s+n))` seen by the scan?
ib_is_taken := fn(bp : ptr(mut IbB), s : usize, n : usize) -> bool {
  bv : IbB = deref(bp)
  ib_names_in(bv.src, bv.taken, s, n)
}
## Was `[s, s+n)` passed as the place argument of a scalar `out` / `in out` parameter (the scan below)?
ib_is_place_taken := fn(bp : ptr(mut IbB), s : usize, n : usize) -> bool {
  bv : IbB = deref(bp)
  ib_names_in(bv.src, bv.ptaken, s, n)
}
## Does the list of name spans `ws` (two words each, start and length) hold the name `[s, s+n)`?
ib_names_in := fn(src : ptr(u8), ws : ptr(mut WBuf), s : usize, n : usize) -> bool {
  mut i : usize = 0
  while i + 1 < wb_len(ws) {
    if wb_get(ws, i + 1) == n and streq(src, wb_get(ws, i), n, s, n) { return true }
    i = i + 2
  }
  false
}
## The declaration a call's scalar place arguments are judged by: a plain callee, or a generic one (#1994).
ib_place_callee := fn(bp : ptr(mut IbB), in out a : rt::Arena, cs : usize, cl : usize, na : usize, ah : Option(ptr(mut Arg))) -> Option(u64) {
  ce : IbCallee = ib_callee_of(bp, a, cs, cl, na, ah)
  match ce { CeFn(x) => { Option(u64).Some(x) }; CeGen(g) => { Option(u64).Some(g) }; CeNo(c) => { Option(u64).None } }
}
## Whether parameter `pm` of declaration `di` takes the place of a scalar argument. One spelled exactly as a
## type parameter is judged at the type the call `ah` writes for it (#1994).
ib_param_takes_place := fn(bp : ptr(mut IbB), in out a : rt::Arena, di : usize, ah : Option(ptr(mut Arg)), pm : Param) -> bool {
  src := ib_b_src(bp)
  decls := ib_b_decls(bp)
  d : Decl = deref(ib_decl_ptr(decls, di))
  if not d.is_generic or pm.pmode == 0 { return lower_layout::param_place_scalar(pm, src, decls) }
  g : IbGenSub = ib_call_inst(bp, a, di, ah)
  mut pt : Param = pm
  wo : Option(IbSpan) = ib_tparam_arg(src, g, pm.ts, pm.tl)
  match wo { Some(w) => { pt.ts = w.s; pt.tl = w.n }; None => {} }
  lower_layout::param_place_scalar(pt, src, decls)
}
## The names a call to `[cs, cs+cl)` passes, bare, to a scalar `out` / `in out` parameter: such a local's
## address is passed (`ib_scalar_place_arg`), so it lives in a frame object as an address-taken one does.
## The callee is resolved as the call resolves it (`ib_callee_decl`); one that does not resolve marks
## nothing, and the call is then refused before any argument is passed.
ib_scan_place_args := fn(bp : ptr(mut IbB), in out a : rt::Arena, cs : usize, cl : usize, na : usize, ah : Option(ptr(mut Arg))) {
  dio : Option(u64) = ib_place_callee(bp, a, cs, cl, na, ah)
  match dio {
    Some(di) => {
      bv : IbB = deref(bp)
      d : Decl = deref(ib_decl_ptr(bv.decls, usize(di)))
      mut pp := d.params_head
      mut g : Option(ptr(mut Arg)) = ah
      loop {
        match g {
          Some(gq) => {
            ga := deref(arg_p(gq))
            match pp {
              Some(pq) => {
                pm := deref(param_p(pq))
                if ib_param_takes_place(bp, a, usize(di), ah, pm) and not ast::param_is_array(pm) {
                  match deref(ga.e) {
                    Expr::Var(s, n) => {
                      k1 := wb_push(bv.ptaken, a, s)
                      k2 := wb_push(bv.ptaken, a, n)
                    }
                    Expr::Num | Expr::BoolLit | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit | Expr::Field
                      | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try
                      | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast
                      | Expr::Loop => {}
                  }
                }
                pp = pm.next
              }
              None => { return }
            }
            g = ga.next
          }
          None => { return }
        }
      }
    }
    None => {}
  }
}
ib_scan_stmts := fn(bp : ptr(mut IbB), in out a : rt::Arena, head : Option(ptr(mut Stmt))) {
  mut h : Option(ptr(mut Stmt)) = head
  loop {
    match h {
      Some(hq) => { ib_scan_stmt(bp, a, hq); h = stmt_next(hq) }
      None => { break }
    }
  }
}
ib_scan_opt := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr)) { if expr_present(e) { ib_scan_expr(bp, a, e) } }
ib_scan_stmt := fn(bp : ptr(mut IbB), in out a : rt::Arena, h : ptr(mut Stmt)) {
  st := deref(stmt_p(Stmt, h))
  match st {
    Stmt::Assign(ns, nl, v, nx) => { ib_scan_expr(bp, a, v) }
    Stmt::While(c, b, nx) => { ib_scan_expr(bp, a, c); ib_scan_stmts(bp, a, b) }
    Stmt::FieldAssign(bns, bnl, fns, fnl, fv, nx) => { ib_scan_expr(bp, a, fv) }
    Stmt::Return(rv, nx) => { ib_scan_opt(bp, a, rv) }
    Stmt::If(c, th, el, nx) => { ib_scan_expr(bp, a, c); ib_scan_stmts(bp, a, th); ib_scan_stmts(bp, a, el) }
    Stmt::For(fns, fnl, lo, hi, b, nx) => { ib_scan_expr(bp, a, lo); ib_scan_opt(bp, a, hi); ib_scan_stmts(bp, a, b) }
    Stmt::DerefAssign(p, v, nx) => { ib_scan_expr(bp, a, p); ib_scan_expr(bp, a, v) }
    Stmt::FieldPathAssign(pl, pv, nx) => { ib_scan_expr(bp, a, pl); ib_scan_expr(bp, a, pv) }
    Stmt::Loop(b, nx) => { ib_scan_stmts(bp, a, b) }
    Stmt::Break(bv, bd, nx) => { ib_scan_opt(bp, a, bv) }
    Stmt::ExprStmt(e, nx) => { ib_scan_expr(bp, a, e) }
    Stmt::Unchecked(b, nx) => { ib_scan_stmts(bp, a, b) }
    Stmt::IndexAssign(ib, ix, iv, nx) => { ib_scan_expr(bp, a, ib); ib_scan_expr(bp, a, ix); ib_scan_expr(bp, a, iv) }
    Stmt::Match(scr, arms, nx) => { ib_scan_expr(bp, a, scr); ib_scan_arms(bp, a, arms) }
    Stmt::IndexFieldAssign(fb, fix, ffs, ffl, fv, nx) => { ib_scan_expr(bp, a, fb); ib_scan_expr(bp, a, fix); ib_scan_expr(bp, a, fv) }
    ## Constructs the builder refuses before it reaches anything inside them (see the band comment).
    Stmt::Continue | Stmt::AllocWith => {}
    Stmt::CompForRange(rvs, rvl, rlo, rhi, rb, nx) => { ib_scan_stmts(bp, a, rb) }
    Stmt::CompFor(cvs, cvl, civ, cb, nx) => { ib_scan_stmts(bp, a, cb) }
    ## Which branch or arm a comptime statement selects is asked when it is built; every one is scanned.
    Stmt::CompIf(c, th, el, nx) => { ib_scan_stmts(bp, a, th); ib_scan_stmts(bp, a, el) }
    Stmt::CompMatch(csc, carms, nx) => { ib_scan_arms(bp, a, carms) }
  }
}
ib_scan_arms := fn(bp : ptr(mut IbB), in out a : rt::Arena, arms : Option(ptr(mut Arm))) {
  mut g : Option(ptr(mut Arm)) = arms
  loop {
    match g {
      Some(gq) => {
        arm := deref(ast::arm_p(gq))
        ib_scan_stmts(bp, a, arm.body_stmts)
        if not stmt_any(arm.body_stmts) { ib_scan_opt(bp, a, arm.body) }
        g = arm.next
      }
      None => { break }
    }
  }
}
ib_scan_args := fn(bp : ptr(mut IbB), in out a : rt::Arena, ah : Option(ptr(mut Arg))) {
  mut g : Option(ptr(mut Arg)) = ah
  loop {
    match g {
      Some(gq) => { ga := deref(arg_p(gq)); ib_scan_expr(bp, a, ga.e); g = ga.next }
      None => { break }
    }
  }
}
ib_scan_expr := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr)) {
  match deref(e) {
    Expr::AddrOf(pl) => {
      match deref(pl) {
        Expr::Var(s, n) => {
          bv : IbB = deref(bp)
          k1 := wb_push(bv.taken, a, s)
          k2 := wb_push(bv.taken, a, n)
        }
        Expr::Num | Expr::BoolLit | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit | Expr::Field
          | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try
          | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast
          | Expr::Loop => { ib_scan_expr(bp, a, pl) }
      }
    }
    Expr::Bin(op, l, r) => { ib_scan_expr(bp, a, l); ib_scan_expr(bp, a, r) }
    Expr::If(c, t, x) => { ib_scan_expr(bp, a, c); ib_scan_expr(bp, a, t); ib_scan_expr(bp, a, x) }
    Expr::Call(cs, cl, na, ah) => { ib_scan_place_args(bp, a, cs, cl, na, ah); ib_scan_args(bp, a, ah) }
    Expr::StructLit(ss, sl, nf, fh) => { ib_scan_args(bp, a, fh) }
    Expr::Field(b, fs, fl) => { ib_scan_expr(bp, a, b) }
    Expr::Deref(p) => { ib_scan_expr(bp, a, p) }
    Expr::Unchecked(inner) => { ib_scan_expr(bp, a, inner) }
    Expr::Bitcast(inner, ts, tl) => { ib_scan_expr(bp, a, inner) }
    Expr::Loop(b) => { ib_scan_stmts(bp, a, b) }
    Expr::Index(ib, ix) => { ib_scan_expr(bp, a, ib); ib_scan_expr(bp, a, ix) }
    Expr::ArrayLit(nel, eh) => { ib_scan_args(bp, a, eh) }
    Expr::Match(scr, arms) => { ib_scan_expr(bp, a, scr); ib_scan_arms(bp, a, arms) }
    Expr::EnumLit(es, el, vs, vl, np, ph) => { ib_scan_args(bp, a, ph) }
    Expr::Try(tp) => { ib_scan_expr(bp, a, tp) }
    Expr::CompField(cb, ci) => { ib_scan_expr(bp, a, cb) }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::StrLit
      | Expr::FloatLit | Expr::Slice | Expr::Lambda | Expr::FnRef => {}
  }
}

## A fresh one-word frame object holding `v`, for the address-taken local `[s, s+n)` declared at `ns`.
## A narrow value (a scalar place argument's local) is stored as the canonical word (`ib_store_slot`);
## a word scalar is stored as itself.
ib_mem_local := fn(bp : ptr(mut IbB), in out a : rt::Arena, s : usize, n : usize, ns : usize, v : VRegId) {
  fr := new_frame(ib_b_f(bp), a, 8, 8)
  k : IbKS = ib_vreg_ks(ib_b_f(bp), v)
  ofr := o_frame(fr)
  ib_store_slot(bp, a, ofr, ib_word_fld(k), v)
  ib_bind_mem(bp, a, s, n, fr, ns)
}
## The kernel type of the address-taken local declared at `ns`: sema's record of the binding.
ib_mem_ks := fn(ns : usize) -> Option(IbKS) {
  t : VTy = sty_bind_get_cur(ns)
  ib_vty_ks(t)
}
## A read of a scalar in memory — an address-taken local (`base` its frame object) or a scalar `out` /
## `in out` parameter (`base` the `ptr` vreg holding the caller's address, #1962): a `load` at sema's type
## of the read, which must be the binding's. The load is at the type's own width, the low bytes of the
## place's word on every target (all four are little-endian).
ib_bx_mem_read := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), base : Opnd, ns : usize) -> Option(VRegId) {
  k := ib_ty(bp, e)?
  bk : Option(IbKS) = ib_mem_ks(ns)
  match bk {
    Some(b) => {
      if not ib_ks_eq(k, b) { return ib_no(bp, e, NyWhy.NwDisagree) }
      lv := ib_load_at(bp, a, base, ib_word_fld(k))
      return Option(VRegId).Some(lv)
    }
    None => {}
  }
  ib_no(bp, e, NyWhy.NwDisagree)
}
## `x = v` into a scalar in memory (`base` as for `ib_bx_mem_read`): a `store` of the place's whole word
## (`ib_store_slot`). A scalar `out` / `in out` parameter's place belongs to the caller, and every legacy
## reader of it loads the whole word (docs/ir.md §3.7), so a narrow integer is extended to it and a
## `bool` stored into a zeroed one (#1962). An address-taken local is stored the same way.
ib_bs_mem_assign := fn(bp : ptr(mut IbB), in out a : rt::Arena, h : ptr(mut Stmt), base : Opnd, ns : usize, v : ptr(Expr)) {
  bk : Option(IbKS) = ib_mem_ks(ns)
  match bk {
    Some(k) => {
      vo : Option(VRegId) = ib_value_at(bp, a, v, k)
      match vo { Some(x) => { ib_store_slot(bp, a, base, ib_word_fld(k), x) }; None => {} }
    }
    None => { ib_refuse_stmt(bp, h, NyWhy.NwDisagree) }
  }
}

## ── mutable module scalars (slice 3b) ──
##
## A mutable module scalar is a place: `addr @G` and a `load` at sema's type of the read
## (`ib_bx_global_at`), or a `store` of the WHOLE one-word cell each target gives it
## (`global_has_scalar_cell`: `.quad` on aarch64/riscv64, an `i64` wasm global) — the value widened to
## 64 bits first, so a legacy reader of the word sees the canonical value whatever width it loads.
##
## The kernel type of an untyped module global's initializer: Num -> i64 signed, BoolLit -> bool.
## `global_has_scalar_cell` already checks that the value IS one of these two; here we give it a type.
## This mirrors `sema_vty_global`'s fallback for declarations with no type annotation (Types §2.3).
ib_global_init_ks := fn(d : Decl) -> Option(IbKS) {
  vp : ptr(Expr) = d.value
  match deref(vp) {
    Expr::Num(x, s, n) => { Option(IbKS).Some(IbKS(ty = Kty.KI64, sg = Sgn.SgS)) }
    Expr::BoolLit(x) => { Option(IbKS).Some(IbKS(ty = Kty.KBool, sg = Sgn.SgNone)) }
    Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit | Expr::Field
      | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index
      | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda
      | Expr::FnRef | Expr::Bitcast | Expr::Loop => { Option(IbKS).None }
  }
}
ib_bs_global_assign := fn(bp : ptr(mut IbB), in out a : rt::Arena, h : ptr(mut Stmt), ns : usize, nl : usize, v : ptr(Expr)) {
  gd : Option(u64) = ib_global_decl(bp, ns, nl)
  match gd {
    Some(x) => {
      di := usize(x)
      src := ib_b_src(bp)
      d : Decl = deref(ib_decl_ptr(ib_b_decls(bp), di))
      if lower_layout::global_has_folded_ptr_cell(d, src) { ib_store_folded_global(bp, a, h, di, d, v); return }
      fg : FGlobal = fglobal_of(ib_b_decls(bp), src, d)
      if fglobal_is(fg) and ast::local_is_mut(src, d.name_start) { ib_store_float_global(bp, a, di, d, fg, v); return }
      if ast::local_is_mut(src, d.name_start) and ib_global_cell(bp, d) {
        lts := ast::local_type_span(src, d.name_start, d.name_len)
        ## `ib_field_ks`: a brand or alias over a kernel integer is that integer, and over an `f64` that float.
        mut ko : Option(IbKS) = Option(IbKS).None
        if lts.n != 0 { ko = ib_field_ks(ib_b_decls(bp), src, lts.s, lts.n) }
        ## When the declaration has no type annotation (`mut X := 0`), `local_type_span` returns an
        ## empty span and `ib_name_ks` gives None.  Fall back to the declaration's initializer expression,
        ## which `global_has_scalar_cell` already constrains to Num or BoolLit.
        match ko { Some(k) => {}; None => { ko = ib_global_init_ks(d) } }
        match ko {
          Some(k) => { ib_store_global(bp, a, di, d, k, v); return }
          None => {}
        }
      }
      ib_refuse_assign(bp, h, Construct.SAssignGlobal)
    }
    None => { ib_refuse_assign(bp, h, Construct.SAssignUnbound) }
  }
}
## #1960: `G = v` of a `mut` global of a niche-folded type (`ib_folded_global`), the write beside
## `ib_folded_global_read`: `v` is built as an object of the annotated type, then its ONE word (Types
## §6.2) is copied to `addr @G`. The value is complete before the store, so `G = next(G)` reads the old one.
ib_store_folded_global := fn(bp : ptr(mut IbB), in out a : rt::Arena, h : ptr(mut Stmt), di : usize, d : Decl, v : ptr(Expr)) {
  lts := ast::local_type_span(ib_b_src(bp), d.name_start, d.name_len)
  sto : Option(IbSt) = ib_agg_named(bp, a, lts.s, lts.n)
  match sto {
    Some(st) => {
      if st.size != 8 { ib_refuse_assign(bp, h, Construct.SAssignGlobal); return }
      vo : Option(IbObj) = ib_agg(bp, a, v, st)
      match vo {
        Some(o) => {
          pa := ib_global_addr(bp, a, di, d)
          mut it := inst0(Op.OpCopy)
          opa := o_vreg(pa)
          ofr := o_frame(o.fr)
          set_a(it, opa)
          set_b(it, ofr)
          it.n = st.size
          i := emit(ib_b_f(bp), a, it)
        }
        None => {}
      }
    }
    None => { ib_refuse_assign(bp, h, Construct.SAssignGlobal) }
  }
}
ib_store_global := fn(bp : ptr(mut IbB), in out a : rt::Arena, di : usize, d : Decl, k : IbKS, v : ptr(Expr)) {
  vo : Option(VRegId) = ib_value_ctx(bp, a, v, k)
  match vo {
    Some(x) => {
      mut w : VRegId = x
      mut wk : IbKS = k
      if kty_is_int(k.ty) { wk = ib_ks_i64(k.sg); w = ib_ext_to(bp, a, x, wk) }
      pa := ib_global_addr(bp, a, di, d)
      opa := o_vreg(pa)
      ib_store_at(bp, a, opa, ib_word_fld(wk), w)
    }
    None => {}
  }
}
## `%p = addr @G` of module value declaration `di`.
ib_global_addr := fn(bp : ptr(mut IbB), in out a : rt::Arena, di : usize, d : Decl) -> VRegId {
  src := ib_b_src(bp)
  dnm := str_at((src + d.name_start), d.name_len)
  sym := prog_sym(ib_b_p(bp), a, di, dnm.ptr, dnm.len)
  pa := ib_fresh(bp, a, IbKS(ty = Kty.KPtr, sg = Sgn.SgNone))
  mut ai := inst0(Op.OpAddrSym)
  ai.ty = Kty.KPtr
  set_dst(ai, pa)
  osym := o_sym(sym)
  set_a(ai, osym)
  i1 := emit(ib_b_f(bp), a, ai)
  pa
}

## Build `e` at a known context type `k`.  Since #1946 `ib_value_at` carries the VcLit handling
## this function once held; retained as an alias so callers that document "context type" keep the name.
ib_value_ctx := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), k : IbKS) -> Option(VRegId) {
  ib_value_at(bp, a, e, k)
}

## The layout queries `size(T)` and `align(T)` (Types §6), folded to a `const` (§4).
LayoutQ := enum { LqSize, LqAlign }
ib_layout_q_of := fn(nm : str) -> Option(LayoutQ) {
  if nm == "size" { return Option(LayoutQ).Some(LayoutQ.LqSize) }
  if nm == "align" { return Option(LayoutQ).Some(LayoutQ.LqAlign) }
  Option(LayoutQ).None
}
## Is there a function declaration named `[cs, cs+cl)` (a user `size`/`align` is not the builtin)?
ib_fn_named := fn(bp : ptr(mut IbB), cs : usize, cl : usize) -> bool {
  bv : IbB = deref(bp)
  cnt := rt::vec_len(deref(bv.decls))
  th := lower_layout::lni_hash(bv.src, cs, cl)
  mut jc := lower_layout::lni_lo(bv.decls, cnt, th)
  jce := lower_layout::lni_hi(bv.decls, cnt, th)
  while jc < jce {
    i := lower_layout::lni_at(bv.decls, cnt, jc)
    d : Decl = deref(ib_decl_ptr(bv.decls, i))
    if d.is_fn and d.name_len == cl and streq(bv.src, d.name_start, d.name_len, cs, cl) { return true }
    jc = jc + 1
  }
  false
}
## Does the callee name of a brand mean a function where it is written? One is named so, the name resolves to
## it, and no nearer binding gives the name to the brand (Declarations §6.1, #2382).
ib_fn_meant := fn(bp : ptr(mut IbB), cs : usize, cl : usize) -> bool {
  if not ib_fn_named(bp, cs, cl) { return false }
  bv : IbB = deref(bp)
  ri : i64 = lower::resolve_callee_idx(bv.decls, bv.src, cs, cl, bv.mod_s, bv.mod_n)
  ib_after_dot(bv.src, cs) or ri >= 0 and not lower::callee_shadowed(bv.decls, bv.src, cs, cl, bv.mod_s, bv.mod_n, ri)
}
## `size(T)` / `align(T)` of a type NAME: a kernel scalar by the target-independent scalar table
## (`lower_layout::type_byte_size` / `type_byte_align`, the answer x86_64's fold gives), or a struct
## 3a lays out (its layout's size; a WORD-tier struct is 8-aligned), or an enum the builder lays out
## (#1994). The operands `ir::build::layoutq` lists are answered there; any other is refused. The result is sema's record of the call.
ib_bx_layout_q := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), q : LayoutQ, ah : Option(ptr(mut Arg))) -> Option(VRegId) {
  a0 := deref(arg_at(ah, "argument list ended early"))
  ae : ptr(Expr) = a0.e
  oth : Option(usize) = lq_bytes(bp, a, ae, q)
  match oth {
    Some(b) => {
      ok := ib_int_ty(bp, e)?
      oc := ib_konst(bp, a, ok, i64(b))
      return Option(VRegId).Some(oc)
    }
    None => {}
  }
  match deref(ae) {
    Expr::Var(s, n) => {
      bd : IbBind = ib_lookup(bp, s, n)
      match bd { BdNone => {}; BdRef(rv, rsd, rts, rtn) => { return ib_no_call(bp, e, Construct.ECallLayoutQ) }; BdVal(v, vts, vtn) => { return ib_no_call(bp, e, Construct.ECallLayoutQ) }; BdAgg(fr, sd, ts, tn) => { return ib_no_call(bp, e, Construct.ECallLayoutQ) }; BdMem(mf, mns) => { return ib_no_call(bp, e, Construct.ECallLayoutQ) }; BdMemRef(mrv, mrn) => { return ib_no_call(bp, e, Construct.ECallLayoutQ) }; BdArr(af, ats, atn) => { return ib_no_call(bp, e, Construct.ECallLayoutQ) }; BdView(wf, wes, wen) => { return ib_no_call(bp, e, Construct.ECallLayoutQ) }; BdStr(sf) => { return ib_no_call(bp, e, Construct.ECallLayoutQ) }; BdArrI(xf, xn, xes, xen) => { return ib_no_call(bp, e, Construct.ECallLayoutQ) }; BdArrRef(qv, qn, qes, qel) => { return ib_no_call(bp, e, Construct.ECallLayoutQ) } }
      src := ib_b_src(bp)
      mut bytes : usize = 0
      ## `size(T)` in an instance asks for the argument `T` is bound to (#1994).
      wo : Option(IbSpan) = ib_sp(bp, a, s, n)
      mut w := IbSpan(s = s, n = n)
      match wo { Some(w0) => { w = w0 }; None => { return ib_no_call(bp, e, Construct.ECallLayoutQ) } }
      ko : Option(IbKS) = ib_name_ks(src, w.s, w.n)
      match ko {
        Some(k) => {
          match q {
            LqSize => { bytes = lower_layout::type_byte_size(src, w.s, w.n) }
            LqAlign => { bytes = lower_layout::type_byte_align(src, w.s, w.n) }
          }
        }
        None => {
          mut sto : Option(IbSt) = Option(IbSt).None
          ## Slice 20: a `str` is a pair of two words (Types §7).
          if ib_targ_str(ib_b_decls(bp), src, w.s, w.n) { sto = Option(IbSt).Some(ib_view_st()) } else { sto = ib_agg_named(bp, a, s, n) }
          match sto {
            Some(st) => { match q { LqSize => { bytes = st.size }; LqAlign => { bytes = st.align } } }
            None => { return ib_no_call(bp, e, Construct.ECallLayoutQ) }
          }
        }
      }
      k := ib_int_ty(bp, e)?
      c := ib_konst(bp, a, k, i64(bytes))
      return Option(VRegId).Some(c)
    }
    Expr::Num | Expr::BoolLit | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit | Expr::Field
      | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try
      | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast
      | Expr::Loop => {}
  }
  ib_no_call(bp, e, Construct.ECallLayoutQ)
}

## ── statements ──

## Build the statement list at `h` in a scope of its own.
ib_bs_block := fn(bp : ptr(mut IbB), in out a : rt::Arena, h : Option(ptr(mut Stmt))) {
  mark := ib_scope_mark(bp)
  ib_bs(bp, a, h)
  ib_scope_drop(bp, mark)
}

ib_bs := fn(bp : ptr(mut IbB), in out a : rt::Arena, head : Option(ptr(mut Stmt))) {
  mut h : Option(ptr(mut Stmt)) = head
  loop {
    match h {
      Some(hq) => {
        if ib_b_failed(bp) { break }
        ## A statement after a terminator is unreachable: dropped, never built (V7).
        if not ib_b_term(bp) { ib_bs_one(bp, a, hq) }
        h = stmt_next(hq)
      }
      None => { break }
    }
  }
}
## A function with a result whose body produces it as the value of its LAST statement (a trailing
## expression, or an `if`/`unchecked` block whose own last statement does): that statement is built in
## tail position, and each value it yields is returned.
ib_bs_tail := fn(bp : ptr(mut IbB), in out a : rt::Arena, head : Option(ptr(mut Stmt))) {
  mut h : Option(ptr(mut Stmt)) = head
  loop {
    match h {
      Some(hq) => {
        if ib_b_failed(bp) { break }
        nx := stmt_next(hq)
        if not ib_b_term(bp) {
          if stmt_any(nx) { ib_bs_one(bp, a, hq) } else { ib_bs_last(bp, a, hq) }
        }
        h = nx
      }
      None => { break }
    }
  }
}
ib_bs_tail_block := fn(bp : ptr(mut IbB), in out a : rt::Arena, h : Option(ptr(mut Stmt))) {
  mark := ib_scope_mark(bp)
  ib_bs_tail(bp, a, h)
  ib_scope_drop(bp, mark)
}
## Return the value of `e` as the function's result: a scalar at its declared type, or — for an aggregate
## result (slice 3d) — the value built in (or copied into) a fresh frame object, whose ADDRESS `ret`
## carries; the selector returns its words in the result registers.
ib_ret_expr := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr)) {
  bv : IbB = deref(bp)
  if bv.inl != 0 { ib_refuse(bp, Construct.SReturn, NyWhy.NwOutside, expr_span(e)); return }
  if bv.rn != 0 {
    if ib_ret_branches(bp, a, e) { return }
    if ib_ret_run(bp, a, e) { return }
    ## #1622: a view result — the pair built in (or held by) a frame object, whose address `ret` carries.
    rvo : Option(IbVEl) = ib_view_ty_el(bp, a, bv.rs, bv.rn)
    match rvo {
      Some(rel) => {
        wo : Option(IbVObj) = ib_view_value(bp, a, e, Option(IbVEl).Some(rel))
        match wo {
          Some(w) => {
            av0 := ib_addr_obj(bp, a, w.fr)
            oav0 := o_vreg(av0)
            i0 := e_ret(ib_b_f(bp), a, oav0)
            ib_b_set_term(bp, true)
          }
          None => {}
        }
        return
      }
      None => {}
    }
    sto : Option(IbSt) = ib_agg_named(bp, a, bv.rs, bv.rn)
    match sto {
      Some(st) => {
        oo : Option(IbObj) = ib_agg(bp, a, e, st)
        match oo {
          Some(o) => {
            if not ib_st_is_enum(bp, st) { ib_ret_canon(bp, a, o.fr, st, 0) }
            av := ib_addr_obj(bp, a, o.fr)
            f := ib_b_f(bp)
            oav := o_vreg(av)
            i := e_ret(f, a, oav)
            ib_b_set_term(bp, true)
          }
          None => {}
        }
      }
      None => { ib_refuse_expr(bp, e, NyWhy.NwOutside) }
    }
    return
  }
  ## Use the function's return type as context, so a VcLit return expression (e.g. `return 0`) is
  ## built at the known type instead of refused (#1946).
  rk := IbKS(ty = fn_ret_ty(ib_b_f(bp)), sg = fn_ret_sg(ib_b_f(bp)))
  vo : Option(VRegId) = ib_value_at(bp, a, e, rk)
  match vo { Some(v) => { ib_ret_value(bp, a, v, e) }; None => {} }
}
## #2315: an aggregate or view result that is the value of a `match` or an `if`, or a branch of one that
## diverges (`panic(…)`, or a function of type `Never`). Such a value has no vreg to meet in, so each branch returns its own (Control
## Flow §3: the value is the taken branch's), as the same `match` written as the last statement does.
## Answers false, with nothing built, for any other expression.
ib_ret_branches := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr)) -> bool {
  match deref(e) {
    Expr::Match(scr, arms) => { ib_match(bp, a, scr, arms, IbMd.MdRet, Option(VRegId).None, ib_bool_ks(), Option(IbArrAt).None); return true }
    Expr::If(c, t, x) => { ib_ret_if(bp, a, c, t, x); return true }
    Expr::Call => { return ib_diverging_call(bp, a, e) }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::StructLit | Expr::Field | Expr::EnumLit
      | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try | Expr::FloatLit
      | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast
      | Expr::Loop => {}
  }
  false
}
## `if c { t } else { x }` as an aggregate or view result: each branch returns its own value.
ib_ret_if := fn(bp : ptr(mut IbB), in out a : rt::Arena, c : ptr(Expr), t : ptr(Expr), x : ptr(Expr)) {
  co : Option(VRegId) = ib_bool_operand(bp, a, c)
  match co {
    Some(cv) => {
      ib_open_if(bp, a, cv)
      ib_b_set_term(bp, false)
      ib_ret_expr(bp, a, t)
      if ib_b_failed(bp) { return }
      ib_plain(bp, a, Op.OpElse)
      ib_b_set_term(bp, false)
      ib_ret_expr(bp, a, x)
      if ib_b_failed(bp) { return }
      ib_plain(bp, a, Op.OpEnd)
      ib_b_set_term(bp, true)
    }
    None => {}
  }
}
## What the result convention says of an aggregate result type `[s, s+n)`: the word count it is
## returned in (a view, an enum, or a WORD-tier struct of one to eight word scalars, the register set),
## or the one construct that names why it cannot be (#1033: each refusal below is its own cause, so the
## census ranks causes rather than one label that blamed width for all of them). `fc` is set when an
## enum result's layout takes a niche-folded component (#1723).
IbAggRet := enum { ArWords(usize), ArNo(Construct) }
## Whether the type `[s, s+n)` is spelled as a view, not a fixed array (Types §7).
ib_spells_view := fn(src : ptr(u8), s : usize, n : usize) -> bool {
  vw := lower_layout::sig_type_span(src, s, n)
  lower_layout::view_elem_span(src, vw.s, vw.n).n != 0 and not ib_span_is_fixed_array(src, s, n)
}
ib_agg_ret := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize, in out a : rt::Arena, in out fc : bool) -> IbAggRet {
  ## #1622: a `Slice(T)` / `[T]` result is its two-word `{ptr, len}` pair (Types §7), returned like a
  ## two-word struct: x86_64's legacy emitter returns it in %rax/%rdx (measured), wasm's as the address
  ## of a block (the 4c convention). The register twins' legacy emitters return the pair's ADDRESS in
  ## x0/a0 instead, so their selectors refuse a view result on either side of a call (`ir::ret_is_view`).
  ## Agreeing on where the pair travels is not agreeing on its elements: a narrow-element view never
  ## crosses to legacy code at all (`ir::sig_has_narrow_view`).
  vo : Option(IbVEl) = ib_view_type_elem(decls, src, a, s, n)
  match vo { Some(ve) => { return IbAggRet.ArWords(2) }; None => {} }
  vw := lower_layout::sig_type_span(src, s, n)
  if lower_layout::is_view_type(src, vw.s, vw.n) or lower_layout::view_elem_span(src, vw.s, vw.n).n != 0 {
    ## The parser records a `[T; N]` result by its `[` head alone, which the view test above reads as a
    ## bare `[T]`; a fixed array is not a view (Types §7), so it is named for what it is.
    if ib_span_is_fixed_array(src, s, n) {
      aw : usize = ib_run_words(decls, src, s, n)
      if aw != 0 { return IbAggRet.ArWords(aw) }
      return IbAggRet.ArNo(Construct.CSigResultArray)
    }
    return IbAggRet.ArNo(Construct.CSigResultView)
  }
  ## Slice 4b: an enum result is its layout's words, tag first. No ceiling, as for a struct's (#1813,
  ## `ib_agg_ret_struct`): each selector maps the words onto its target's convention or declines. The
  ## twins return up to eight in registers (measured: aarch64 x0..x7, riscv64 a0..a7) and decline more,
  ## wasm too; x86_64 returns seven in registers and more through legacy's hidden pointer
  ## (`sx_sret_words`).
  eo : Option(IbSt) = ib_enum_named_in(decls, src, a, s, n, fc)
  match eo {
    Some(est) => {
      ## `ib_enum_named_in` answers a size of one word per tag and widest-variant component, or the
      ## one folded word, so `ew` is never 0; the `== 0` only keeps the bound the convention always had.
      ew := est.size / 8
      if ew == 0 { return IbAggRet.ArNo(Construct.CSigResultEmpty) }
      return IbAggRet.ArWords(ew)
    }
    None => {
      ## A result that names an enum the register tier above refused, or a tuple, is resolvable: it
      ## is refused for its own reason, never as "unresolved" (#1033).
      full : IbSpan = ib_type_span_full(src, s, n)
      if lower::type_span_is_tuple(src, full.s, full.n) {
        tw : usize = ib_run_words(decls, src, s, n)
        if tw != 0 { return IbAggRet.ArWords(tw) }
        return IbAggRet.ArNo(Construct.CSigResultTuple)
      }
      bn := lower_layout::base_type_name(src, full.s, full.n)
      edi := lower_layout::enum_decl_of(decls, src, bn.s, bn.n)
      if edi >= 0 {
        ed : Decl = deref(ib_decl_ptr(decls, usize(edi)))
        if ed.is_generic { return IbAggRet.ArNo(Construct.CSigResultEnumInstance) }
        return IbAggRet.ArNo(Construct.CSigResultEnum)
      }
    }
  }
  ib_agg_ret_struct(decls, src, s, n, a, fc)
}
## `ib_agg_ret`'s answer for a result `[s, s+n)` that is no view, enum or tuple: a struct's words, or the
## cause; also asked of a struct FIELD of a result (`ib_ret_field_words`). `fc` is set when a field, at
## any depth, is a niche-folded `Option(ptr(T))` (#1963).
ib_agg_ret_struct := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize, in out a : rt::Arena, in out fc : bool) -> IbAggRet {
  lk := lower_layout::layout_kind(decls, src, s, n, a)
  if lower_layout::layout_kind_is_packed(lk) { return IbAggRet.ArNo(Construct.CSigResultLevered) }
  mut sdi := lower_layout::struct_decl_of(decls, src, s, n)
  ## An instance spelled whole (`Handle(u32)`) is resolved by its head, as `ib_struct_named` does.
  if sdi < 0 {
    bn := lower_layout::base_type_name(src, s, n)
    if bn.n != n { sdi = lower_layout::struct_decl_of(decls, src, bn.s, bn.n) }
    if sdi >= 0 {
      gd : Decl = deref(ib_decl_ptr(decls, usize(sdi)))
      if not gd.is_generic { sdi = 0 - 1 }
    }
  }
  if sdi < 0 { return IbAggRet.ArNo(ib_agg_ret_nonstruct(decls, src, s, n)) }
  d : Decl = deref(ib_decl_ptr(decls, usize(sdi)))
  if d.is_generic {
    ## #1994: an instance of one-word scalars (`Handle(T)`) is returned as its words, as a plain struct of
    ## them is; any other instance stays refused.
    full : IbSpan = ib_type_span_full(src, s, n)
    isz := ib_struct_inst_size(decls, src, a, usize(sdi), full.s, full.n)
    if isz != 0 { return IbAggRet.ArWords(isz / 8) }
    return IbAggRet.ArNo(Construct.CSigResultGeneric)
  }
  ## #1814: a BYTE-tier struct of kernel integer scalars whose fields share words (`sema::Local`: two `u8`
  ## in one word) is returned as the words of its §6.1 image, `struct_words` of them: the count x86_64's
  ## legacy callee loads from its own image into `%rax`.. (`fn_returns_struct`, `emit_retreg`) and its
  ## legacy caller stores, word k at byte 8k, into a local it then reads at the §6.1 offsets. The image
  ## must be exactly those words. The twins' legacy emitters are not measured for this crossing, so `fc`
  ## is set and their selectors keep every function on either side of it legacy (as for #1963).
  if lower_layout::layout_kind_is_byte(lk) and ib_byte_scalars_shared(decls, src, s, n, d, a) {
    sw := lower_layout::struct_words(decls, src, s, n, a)
    if sw == 0 { return IbAggRet.ArNo(Construct.CSigResultEmpty) }
    if lower_layout::layout_type_size_bytes(decls, src, s, n, a) != 8 * sw { return IbAggRet.ArNo(Construct.CSigResultSlots) }
    fc = true
    return IbAggRet.ArWords(sw)
  }
  ## IR-41 (#1786): the WORD-tier struct's words, field by field (`ib_ret_field_words`). Each field
  ## starts at the word the words before it end on (`field_byte_place`, the one layout answer), and the
  ## struct is exactly those words in both models: the IR's size (`layout_type_size_bytes`, what
  ## `ib_struct_named` allocates) and the legacy emitters' register count (`struct_words`, what x86_64's
  ## `fn_returns_struct` and aarch64's `a64_ret_struct_words` return in). A result whose two models
  ## disagree anywhere is refused rather than crossed.
  mut nf : usize = 0
  mut cw : usize = 0
  mut f := d.fields_head
  loop {
    match f {
      Some(fq) => {
        fd := deref(ast::fld_p(fq))
        fo : IbAggRet = ib_ret_field_words(decls, src, fd, a, fc)
        match fo { ArWords(w) => {}; ArNo(c) => { return fo } }
        fp := lower_layout::field_byte_place(decls, src, s, n, fd.ns, fd.nl, a)
        if not fp.addressable or fp.off != i64(8 * cw) { return IbAggRet.ArNo(Construct.CSigResultSlots) }
        match fo { ArWords(w) => { cw = cw + w }; ArNo(c) => {} }
        nf = nf + 1
        f = fd.next
      }
      None => { break }
    }
  }
  ## No ceiling on the words (#1813): the IR result is the address of the words and `ret_words` their
  ## count, whatever their number, and each selector maps it onto its target's convention or declines.
  ## The register-return set is aarch64 x0..x7 and riscv64 a0..a7 (`sa_agg_ret` / `sr_agg_ret`: `if
  ## w == 0 or w > 8`), whose selectors decline a wider struct until its sret convention is measured;
  ## x86_64's legacy register set holds seven (`fn_returns_struct`, `sx_agg_ret`), and from eight words
  ## its selector takes legacy's hidden-pointer convention (`sx_sret`).
  if nf == 0 { return IbAggRet.ArNo(Construct.CSigResultEmpty) }
  if lower_layout::struct_words(decls, src, s, n, a) != cw { return IbAggRet.ArNo(Construct.CSigResultSlots) }
  if lower_layout::layout_type_size_bytes(decls, src, s, n, a) != 8 * cw { return IbAggRet.ArNo(Construct.CSigResultSlots) }
  IbAggRet.ArWords(cw)
}
## #1814: is struct `d` (spelled `[s, s+n)`) made only of kernel integer scalars, with some field not
## starting at the word its index names — two or more of them sharing a word? Such a struct is crossed as
## its §6.1 image's words (`ib_agg_ret_struct`) and never rewritten word by word (`ib_ret_canon`): a
## whole-word store at one field's offset would overwrite the next. An `f32` field counts as one: a struct
## that holds one crosses between IR-built functions only (`f32cell`).
ib_byte_scalars_shared := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize, d : Decl, in out a : rt::Arena) -> bool {
  mut f := d.fields_head
  mut i : usize = 0
  mut shared := false
  loop {
    match f {
      Some(fq) => {
        fd := deref(ast::fld_p(fq))
        ko : Option(IbKS) = ib_field_ks(decls, src, fd.ts, fd.tl)
        match ko { Some(k) => {}; None => { return false } }
        if fd.wsize != 1 or ib_span_is_fixed_array(src, fd.ts, fd.tl) { return false }
        fp := lower_layout::field_byte_place(decls, src, s, n, fd.ns, fd.nl, a)
        if not fp.addressable { return false }
        if fp.off != i64(8 * i) { shared = true }
        i = i + 1
        f = fd.next
      }
      None => { break }
    }
  }
  shared
}
## IR-41 (#1786): the words field `fd` of a WORD-tier struct result takes in the result convention, or
## why it keeps the result out (`ib_agg_fld_why`). A kernel scalar takes one word — a narrower one too:
## the WORD tier gives it a word of its own, the legacy emitters move that whole word (IR-37's
## measurement), and an IR-built function returns it canonical (`ib_ret_canon`). A fixed array of 8-byte
## kernel scalars takes its length in words, at the stride every model agrees on (`ib_arr_of`). A struct
## takes its own words when the layout stores it word by word (`layout_struct_is_word_stored`: the
## WORD-GRANULAR child x86_64 and the twins build alike) and its own fields qualify. An enum takes its
## tag and payload words when it is a plain, unfolded enum whose every component is a kernel scalar: the
## shape whose size the layout (`agg_words`) and the twins' legacy emitters (`1 + enum_max_arity`) agree on.
## #1963: a niche-folded `Option(ptr(T))` takes one word, the pointer itself, `None` the null word (Types
## §6.2, Memory §4.2), as `ib_folded_shape` lays it out and x86_64's legacy literal writes it since #1688.
## The aarch64, riscv64 and wasm legacy emitters do not (#1724), so it sets `fc` (`ir::fn_folded_comp`)
## and their selectors keep every function on either side of the crossing legacy.
ib_ret_field_words := fn(decls : ptr(rt::Vec), src : ptr(u8), fd : ast::FieldDecl, in out a : rt::Arena, in out fc : bool) -> IbAggRet {
  ko : Option(IbKS) = ib_field_ks(decls, src, fd.ts, fd.tl)
  match ko { Some(k) => { if fd.wsize == 1 and not ib_span_is_fixed_array(src, fd.ts, fd.tl) { return IbAggRet.ArWords(1) } }; None => {} }
  if fd.wsize != 1 or ib_span_is_fixed_array(src, fd.ts, fd.tl) {
    if lower_layout::array_type_has_array_element(src, fd.ts, fd.tl) { return IbAggRet.ArNo(Construct.CSigResultArrayField) }
    es := lower_layout::arr_field_elem_span(src, fd.ts, fd.tl)
    if es.n == 0 or fd.wsize == 0 { return IbAggRet.ArNo(Construct.CSigResultArrayField) }
    eo : Option(IbKS) = ib_name_ks(src, es.s, es.n)
    match eo { Some(ek) => { if ib_ks_word(ek) { return IbAggRet.ArWords(fd.wsize) } }; None => {} }
    return IbAggRet.ArNo(Construct.CSigResultArrayField)
  }
  full : IbSpan = ib_type_span_full(src, fd.ts, fd.tl)
  ## #2001: a `str` field is its `{ptr, len}` pair, two words (Types §7), measured on x86_64 only.
  if ib_spells_str(src, full.s, full.n) { fc = true; return IbAggRet.ArWords(2) }
  sdi := lower_layout::struct_decl_of(decls, src, full.s, full.n)
  if sdi >= 0 {
    if not lower_layout::layout_struct_is_word_stored(decls, src, full.s, full.n, a) { return IbAggRet.ArNo(Construct.CSigResultChildLayout) }
    sub : IbAggRet = ib_agg_ret_struct(decls, src, full.s, full.n, a, fc)
    return sub
  }
  mut efc := false
  eo2 : Option(IbSt) = ib_enum_named_in(decls, src, a, fd.ts, fd.tl, efc)
  match eo2 {
    Some(est) => {
      if efc or ib_enum_has_agg_comp(decls, src, a, est) { return IbAggRet.ArNo(Construct.CSigResultEnumField) }
      if lower_layout::is_niche_folded(src, est.s, est.n) {
        if est.size != 8 { return IbAggRet.ArNo(Construct.CSigResultEnumField) }
        fc = true
        return IbAggRet.ArWords(1)
      }
      ed : Decl = deref(ib_decl_ptr(decls, est.di))
      ## #2001: a generic instance of scalar components (`Option(usize)`) is its tag and payload words
      ## too; the layout's word count is checked by the caller, the twins are not measured.
      if ed.is_generic { fc = true }
      if est.size == 0 or est.size % 8 != 0 { return IbAggRet.ArNo(Construct.CSigResultEnumField) }
      return IbAggRet.ArWords(est.size / 8)
    }
    None => {}
  }
  fw : Option(Construct) = ib_agg_fld_why(decls, src, fd)
  match fw { Some(fwc) => { IbAggRet.ArNo(fwc) }; None => { IbAggRet.ArWords(1) } }
}
## IR-41 (#1786): rewrite every narrower-than-a-word scalar field of the struct `st` held in object `fr`
## at byte `off` — and of each struct field in it, recursively — as the canonical WORD its slot is
## (`ib_store_slot`: sign-extended if signed, a `bool` over a zeroed word), just before the object's
## words are returned. Inside one function the builder stores such a field at its own width, which leaves
## the bytes above it as they were; the legacy readers of a returned struct load each slot whole
## (measured for x86_64 and aarch64 on IR-37), so the words must be the ones they would have written. An
## enum field needs nothing: its components are written whole already (`ib_store_comp`, #1726).
ib_ret_canon := fn(bp : ptr(mut IbB), in out a : rt::Arena, fr : FrameId, st : IbSt, off : usize) {
  bv : IbB = deref(bp)
  d : Decl = deref(ib_decl_ptr(bv.decls, st.di))
  ## #1814: a BYTE-tier struct whose fields share words is returned as its image, read at the §6.1
  ## offsets on the other side; a canonical word here would overwrite the field after it.
  lk := lower_layout::layout_kind(bv.decls, bv.src, st.s, st.n, a)
  if lower_layout::layout_kind_is_byte(lk) and ib_byte_scalars_shared(bv.decls, bv.src, st.s, st.n, d, a) { return }
  mut f := d.fields_head
  loop {
    match f {
      Some(fq) => {
        fd := deref(ast::fld_p(fq))
        ko : Option(IbKS) = ib_field_ks(bv.decls, bv.src, fd.ts, fd.tl)
        match ko {
          Some(k) => {
            if fd.wsize == 1 and (kty_is_narrow(k.ty) or kty_is_bool(k.ty)) {
              flo : Option(IbFld) = ib_field(bp, a, st, fd.ns, fd.nl)
              match flo {
                Some(fl) => {
                  at := ib_fld_plus(fl, off)
                  v := ib_load_field(bp, a, fr, at)
                  ofr := o_frame(fr)
                  ib_store_slot(bp, a, ofr, at, v)
                }
                ## A word left non-canonical would be a wrong value in a legacy reader: refuse.
                None => { ib_refuse(bp, Construct.CSigResultSlots, NyWhy.NwOutside, Option(u64).None) }
              }
            }
          }
          None => {
            fsp : IbSpan = ib_type_span_full(bv.src, fd.ts, fd.tl)
            if lower_layout::struct_decl_of(bv.decls, bv.src, fsp.s, fsp.n) >= 0 {
              so : Option(IbSt) = ib_agg_named(bp, a, fsp.s, fsp.n)
              fp := lower_layout::field_byte_place(bv.decls, bv.src, st.s, st.n, fd.ns, fd.nl, a)
              match so {
                Some(sub) => {
                  if not fp.addressable or fp.off < 0 { ib_refuse(bp, Construct.CSigResultSlots, NyWhy.NwOutside, Option(u64).None); return }
                  ib_ret_canon(bp, a, fr, sub, off + usize(fp.off))
                }
                None => { ib_refuse(bp, Construct.CSigResultSlots, NyWhy.NwOutside, Option(u64).None) }
              }
            }
          }
        }
        f = fd.next
      }
      None => { break }
    }
  }
}
## Does enum `est` have a variant component that is not a kernel scalar (`ib_variant_comp_in`)?
ib_enum_has_agg_comp := fn(decls : ptr(rt::Vec), src : ptr(u8), in out a : rt::Arena, est : IbSt) -> bool {
  d : Decl = deref(ib_decl_ptr(decls, est.di))
  mut f := d.fields_head
  loop {
    match f {
      Some(fq) => {
        fd := deref(ast::fld_p(fq))
        mut i : usize = 0
        while i < fd.arity {
          ko : Option(IbKS) = ib_variant_comp_in(decls, src, a, est, fq, i)
          match ko { Some(k) => {}; None => { return true } }
          i = i + 1
        }
        f = fd.next
      }
      None => { break }
    }
  }
  false
}
## Is the type spelled at `[s, s+n)` (or by its `[` head there) a fixed array `[T; N]`, not a view `[T]`?
ib_span_is_fixed_array := fn(src : ptr(u8), s : usize, n : usize) -> bool {
  fs := lower::fixed_array_return_span(src, s, n)
  fs.n != 0 and not lower_layout::is_view_type(src, fs.s, fs.n)
}
## Why a result `[s, s+n)` that names no struct, enum, tuple or view the convention takes is refused
## (#1033). The kernel scalar table (`ib_type_ks`) has already said no, so a scalar here is reached only
## through a type alias, which the builder does not follow yet; a float, a function type and `Never` are
## named as themselves. Only what names nothing resolvable from here stays "unresolved".
ib_agg_ret_nonstruct := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize) -> Construct {
  if ib_span_is_fixed_array(src, s, n) { return Construct.CSigResultArray }
  full : IbSpan = ib_type_span_full(src, s, n)
  if sema::sema_ty_span_is_fn(src, full.s, full.n) { return Construct.CSigResultFnType }
  bn := lower_layout::base_type_name(src, full.s, full.n)
  if bn.n == 5 and str_at((src + bn.s), 5) == "Never" { return Construct.CSigResultNever }
  vt : VTy = sema::sema_vty_name(src, full.s, full.n, decls)
  c : VCls = vt.cls
  match c {
    VcInt | VcBool | VcPtr => {
      ko : Option(IbKS) = ib_vty_ks(vt)
      match ko { Some(k) => { return Construct.CSigResultScalarAlias }; None => {} }
    }
    VcFloat => { return Construct.CSigResultFloat }
    VcAbsent | VcUnknown | VcLit | VcAgg => {}
  }
  Construct.CSigResultUnresolved
}
## Why the field typed `[ts, ts+tl)` (`wsize` words, `ast::FieldDecl`) keeps a struct result out of the
## register convention, or `None` when it is a one-word scalar the convention takes. The `None` test is
## the convention's own (a one-word field whose type name is a word scalar); every other answer only
## names the cause (#1033): a fixed array, a sub-word scalar, a brand or alias of a scalar (the field
## test reads scalar names, not `ib_type_ks`'s brand follow), a float, or a type that is no scalar at all.
ib_agg_fld_why := fn(decls : ptr(rt::Vec), src : ptr(u8), fd : ast::FieldDecl) -> Option(Construct) {
  ko : Option(IbKS) = ib_field_ks(decls, src, fd.ts, fd.tl)
  match ko { Some(k) => { if fd.wsize == 1 and ib_ks_word(k) { return Option(Construct).None } }; None => {} }
  ## `wsize` counts words only for an array field (`[T; N]` is N, a computed length 0).
  if fd.wsize != 1 or ib_span_is_fixed_array(src, fd.ts, fd.tl) { return Option(Construct).Some(Construct.CSigResultArrayField) }
  ## A float first: `lib/base/num.al` declares `f64 := brand(bits64)`, which `ib_type_ks` would follow.
  vt : VTy = sema::sema_vty_name(src, fd.ts, fd.tl, decls)
  c : VCls = vt.cls
  match c {
    VcFloat => { return Option(Construct).Some(Construct.CSigResultFloatField) }
    VcInt | VcBool | VcPtr | VcAbsent | VcUnknown | VcLit | VcAgg => {}
  }
  bo : Option(IbKS) = ib_type_ks(decls, src, fd.ts, fd.tl)
  match bo {
    Some(k) => {
      if not ib_ks_word(k) { return Option(Construct).Some(Construct.CSigResultNarrowField) }
      return Option(Construct).Some(Construct.CSigResultBrandField)
    }
    None => {}
  }
  match c {
    VcInt | VcBool | VcPtr => { return Option(Construct).Some(Construct.CSigResultBrandField) }
    VcFloat | VcAbsent | VcUnknown | VcLit | VcAgg => {}
  }
  Option(Construct).Some(Construct.CSigResultAggField)
}
## Return `v` as the function's result, at its declared type.
ib_ret_value := fn(bp : ptr(mut IbB), in out a : rt::Arena, v : VRegId, at : ptr(Expr)) {
  f := ib_b_f(bp)
  want := IbKS(ty = fn_ret_ty(f), sg = fn_ret_sg(f))
  wo : Option(VRegId) = ib_coerce(bp, a, v, want, at)
  match wo {
    Some(w) => { ow := o_vreg(w); i := e_ret(f, a, ow); ib_b_set_term(bp, true) }
    None => {}
  }
}
ib_bs_last := fn(bp : ptr(mut IbB), in out a : rt::Arena, h : ptr(mut Stmt)) {
  st := deref(stmt_p(Stmt, h))
  match st {
    Stmt::ExprStmt(e, nx) => { ib_bs_tail_expr(bp, a, e) }
    Stmt::If(c, th, el, nx) => {
      if stmt_any(el) { ib_bs_tail_if(bp, a, c, th, el) } else { ib_bs_one(bp, a, h) }
    }
    Stmt::Unchecked(b, nx) => {
      ou := ib_b_unch(bp)
      it := inst0(Op.OpUnch)
      k := emit(ib_b_f(bp), a, it)
      ib_b_set_unch(bp, true)
      ib_bs_tail_block(bp, a, b)
      ib_b_set_unch(bp, ou)
      ib_plain(bp, a, Op.OpEnd)
    }
    Stmt::Match(scr, arms, mx) => { ib_bs_match(bp, a, scr, arms, true) }
    Stmt::CompIf(c, th, el, nx) => { ib_bs_comp_if(bp, a, h, c, th, el, true) }
    Stmt::CompMatch(csc, carms, nx) => { ib_bs_comp_match(bp, a, h, csc, carms, true) }
    Stmt::Assign | Stmt::While | Stmt::FieldAssign | Stmt::Return | Stmt::For | Stmt::DerefAssign
      | Stmt::IndexAssign | Stmt::IndexFieldAssign | Stmt::FieldPathAssign | Stmt::Loop | Stmt::Break | Stmt::Continue
      | Stmt::CompFor | Stmt::CompForRange | Stmt::AllocWith => { ib_bs_one(bp, a, h) }
  }
}
## The tail expression's value is the result.
ib_bs_tail_expr := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr)) { ib_ret_expr(bp, a, e) }
## A tail `if … else …`: each arm's own tail is returned.
ib_bs_tail_if := fn(bp : ptr(mut IbB), in out a : rt::Arena, c : ptr(Expr), th : Option(ptr(mut Stmt)), el : Option(ptr(mut Stmt))) {
  co : Option(VRegId) = ib_bool_operand(bp, a, c)
  match co {
    Some(cv) => {
      ib_open_if(bp, a, cv)
      ib_b_set_term(bp, false)
      ib_bs_tail_block(bp, a, th)
      tt := ib_b_term(bp)
      ib_plain(bp, a, Op.OpElse)
      ib_b_set_term(bp, false)
      ib_bs_tail_block(bp, a, el)
      et := ib_b_term(bp)
      ib_plain(bp, a, Op.OpEnd)
      ib_b_set_term(bp, tt and et)
    }
    None => {}
  }
}

ib_bs_one := fn(bp : ptr(mut IbB), in out a : rt::Arena, h : ptr(mut Stmt)) {
  st := deref(stmt_p(Stmt, h))
  match st {
    Stmt::Assign(ns, nl, v, nx) => { ib_bs_assign(bp, a, h, ns, nl, v) }
    Stmt::ExprStmt(e, nx) => { ib_bs_expr(bp, a, e) }
    Stmt::Return(rv, nx) => { ib_bs_return(bp, a, rv) }
    Stmt::If(c, th, el, nx) => { ib_bs_if(bp, a, c, th, el) }
    Stmt::While(c, b, nx) => { ib_bs_while(bp, a, c, b) }
    Stmt::Loop(b, nx) => { ib_bs_loop(bp, a, b, IbLoopRes.LrNone) }
    Stmt::For(fns, fnl, lo, hi, b, nx) => { ib_bs_for(bp, a, h, fns, fnl, lo, hi, b) }
    Stmt::Break(bv, bd, nx) => { ib_bs_break(bp, a, h, bv, bd) }
    Stmt::Continue(cd, nx) => { ib_bs_continue(bp, a, h, cd) }
    Stmt::Unchecked(b, nx) => {
      ou := ib_b_unch(bp)
      it := inst0(Op.OpUnch)
      k := emit(ib_b_f(bp), a, it)
      ib_b_set_unch(bp, true)
      ib_bs_block(bp, a, b)
      ib_b_set_unch(bp, ou)
      ## A terminator inside the region ends it; nothing more is emitted before its `end`.
      ib_plain(bp, a, Op.OpEnd)
    }
    Stmt::FieldAssign(bns, bnl, fns, fnl, fv, nx) => { ib_bs_field_assign(bp, a, h, bns, bnl, fns, fnl, fv) }
    Stmt::DerefAssign(pe, dv, nx) => { ib_bs_deref_assign(bp, a, h, pe, dv) }
    Stmt::FieldPathAssign(pl, pv, nx) => { ib_bs_field_path_assign(bp, a, h, pl, pv) }
    Stmt::IndexAssign(ib, ix, iv, nx) => { ib_bs_index_assign(bp, a, h, ib, ix, iv) }
    Stmt::Match(scr, arms, nx) => { ib_bs_match(bp, a, scr, arms, false) }
    Stmt::IndexFieldAssign(fb, fix, ffs, ffl, fv, nx) => {
      ## #1705: `xs[i].f = v` of an aggregate-element array local; any other base stays outside.
      if not ib_bs_agarr_field_assign(bp, a, h, fb, fix, ffs, ffl, fv) { ib_refuse_stmt(bp, h, NyWhy.NwOutside) }
    }
    Stmt::CompIf(c, th, el, nx) => { ib_bs_comp_if(bp, a, h, c, th, el, false) }
    Stmt::CompMatch(csc, carms, nx) => { ib_bs_comp_match(bp, a, h, csc, carms, false) }
    Stmt::CompFor(cvs, cvl, civ, cb, nx) => { ib_bs_comp_for(bp, a, h, cvs, cvl, civ, cb) }
    Stmt::CompForRange(rvs, rvl, rlo, rhi, rb, nx) => { ib_bs_comp_range(bp, a, h, rvs, rvl, rlo, rhi, rb) }
    Stmt::AllocWith => { ib_refuse_stmt(bp, h, NyWhy.NwOutside) }
  }
}

## ── comptime statements (#1994, Comptime §8) ──
##
## A `comptime if` and a `comptime match` select one statement list at compile time and only that list is
## built, in a scope of its own; nothing of the others reaches the IR. What selects it is asked of the
## evaluator the emitters use (`lower::comptime_type_kind`, `lower::comptime_scalar_num_kind`), and only a
## selection that is certain is built: a condition, scrutinee or arm outside the forms below refuses the
## function.
##
## A selected arm's pattern names are comptime values, held in `ct` as (name, what it is, the type span it
## reads): the underlying type of a `Brand` is a type, the kind of a `Scalar` is asked by a nested
## `comptime match k`, and any other one has no use the builder follows. The variable of a `comptime for`
## over a type's members is such a name too (`CtMember`), with the member's name span beside its type, and
## so is the variable of one over a range (`CtValue`), with its value's 64-bit pattern in the type's place.
IbCt := enum { CtType, CtKind, CtOpaque, CtMember, CtValue }
ib_ct_code := fn(c : IbCt) -> usize { match c { CtType => { 0 }; CtKind => { 1 }; CtOpaque => { 2 }; CtMember => { 3 }; CtValue => { 4 } } }
IB_CT_WORDS : usize = 7
ib_ct_push := fn(bp : ptr(mut IbB), in out a : rt::Arena, ns : usize, nl : usize, c : IbCt, t : IbSpan, m : IbSpan) {
  bv : IbB = deref(bp)
  k0 := wb_push(bv.ct, a, ns)
  k1 := wb_push(bv.ct, a, nl)
  k2 := wb_push(bv.ct, a, ib_ct_code(c))
  k3 := wb_push(bv.ct, a, t.s)
  k4 := wb_push(bv.ct, a, t.n)
  k5 := wb_push(bv.ct, a, m.s)
  k6 := wb_push(bv.ct, a, m.n)
}
## The type span the comptime name `[s, s+n)` reads, when the innermost entry of that name is a `c`.
ib_ct_find := fn(bp : ptr(mut IbB), s : usize, n : usize, c : IbCt) -> Option(IbSpan) { ib_ct_entry(bp, s, n, c, 3) }
## The span at word `w` of that entry: 3 the type, 5 the member's name.
ib_ct_entry := fn(bp : ptr(mut IbB), s : usize, n : usize, c : IbCt, w : usize) -> Option(IbSpan) {
  bv : IbB = deref(bp)
  mut i : usize = wb_len(bv.ct)
  while i >= IB_CT_WORDS {
    i = i - IB_CT_WORDS
    if wb_get(bv.ct, i + 1) == n and streq(bv.src, wb_get(bv.ct, i), n, s, n) {
      if wb_get(bv.ct, i + 2) != ib_ct_code(c) { return Option(IbSpan).None }
      return Option(IbSpan).Some(IbSpan(s = wb_get(bv.ct, i + w), n = wb_get(bv.ct, i + w + 1)))
    }
  }
  Option(IbSpan).None
}
## The type `typeinfo(X)` asks about, `X` a name: a comptime name's type, a type parameter's argument, or
## itself. A struct, enum or brand is taken only where its name means the same in every module, since the
## argument was written in another one. `None` for any other scrutinee.
ib_ct_typeinfo := fn(bp : ptr(mut IbB), in out a : rt::Arena, sc : ptr(Expr)) -> Option(IbSpan) {
  ## Rewritten first, so `typeinfo(f.type)` asks about the member the loop is at.
  x := lower::typeinfo_arg_name(ib_ct_sub(bp, a, sc), ib_b_src(bp), a)
  ib_ct_type(bp, IbSpan(s = x.s, n = x.n))
}
## The type the name `x` stands for in a comptime query, as `ib_ct_typeinfo` says.
ib_ct_type := fn(bp : ptr(mut IbB), x : IbSpan) -> Option(IbSpan) {
  if x.n == 0 { return Option(IbSpan).None }
  src := ib_b_src(bp)
  mut w := x
  co : Option(IbSpan) = ib_ct_find(bp, x.s, x.n, IbCt.CtType)
  match co {
    Some(c) => { w = c }
    None => {
      bv : IbB = deref(bp)
      match bv.gen {
        Some(gp) => {
          po : Option(IbSpan) = ib_tparam_arg(src, deref(gp), x.s, x.n)
          match po { Some(p) => { w = p }; None => {} }
        }
        None => {}
      }
    }
  }
  decls := ib_b_decls(bp)
  nm := str_at((src + w.s), w.n)
  if nm == "str" or nm == "f32" or nm == "f64" { return Option(IbSpan).Some(w) }
  ko : Option(IbKS) = ib_name_ks(src, w.s, w.n)
  match ko { Some(k) => { return Option(IbSpan).Some(w) }; None => {} }
  bn := lower_layout::base_type_name(src, w.s, w.n)
  if bn.n == 0 or ib_name_decl_count(decls, src, bn.s, bn.n) != 1 { return Option(IbSpan).None }
  ## The evaluator answers "scalar" for a name it knows nothing else about, an alias included.
  if lower::comptime_type_kind(w.s, w.n, decls, src) <= 0 { return Option(IbSpan).None }
  Option(IbSpan).Some(w)
}
## How many declarations of any kind are named `[s, s+n)`'s last `::` segment.
ib_name_decl_count := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize) -> usize {
  mut ts := s
  mut tn := n
  mut i : usize = 0
  while i + 1 < n {
    if str_at((src + s + i), 2) == "::" { ts = s + i + 2; tn = n - i - 2 }
    i = i + 1
  }
  cnt := rt::vec_len(deref(decls))
  th := lower_layout::lni_hash(src, ts, tn)
  mut hits : usize = 0
  mut jc := lower_layout::lni_lo(decls, cnt, th)
  jce := lower_layout::lni_hi(decls, cnt, th)
  while jc < jce {
    d : Decl = deref(ib_decl_ptr(decls, lower_layout::lni_at(decls, cnt, jc)))
    if d.name_len == tn and streq(src, d.name_start, d.name_len, ts, tn) { hits = hits + 1 }
    jc = jc + 1
  }
  hits
}
## Build statement list `b` in a scope of its own; `tail`: its last statement's value is the result.
ib_bs_selected := fn(bp : ptr(mut IbB), in out a : rt::Arena, b0 : Option(ptr(mut Stmt)), tail : bool) {
  bv : IbB = deref(bp)
  mut b := b0
  if wb_len(bv.ct) != 0 { b = ib_ct_sub_stmts(bp, a, b0) }
  ## What the precheck of an instance left to the selection (`ib_inst_spells_stmt`).
  match bv.gen {
    Some(gp) => { if ib_inst_spells_stmts(bv.src, deref(gp), b) { ib_refuse(bp, Construct.CInstSpell, NyWhy.NwOutside, Option(u64).None); return } }
    None => {}
  }
  ## A comptime name still used after that is a comptime value the builder does not substitute.
  mut i : usize = 0
  while i < wb_len(bv.ct) {
    g := IbGenSub(ns = wb_get(bv.ct, i), nl = wb_get(bv.ct, i + 1), ns2 = 0, nl2 = 0, ns3 = 0, nl3 = 0, t = IrTArgs(ts = 0, tl = 0, ts2 = 0, tl2 = 0, ts3 = 0, tl3 = 0))
    ## A range's variable is bound to a value as well, so an ordinary use of it is built.
    if wb_get(bv.ct, i + 2) != ib_ct_code(IbCt.CtValue) and ib_inst_spells_stmts(bv.src, g, b) { ib_refuse(bp, Construct.SCompMatch, NyWhy.NwOutside, Option(u64).None); return }
    i = i + IB_CT_WORDS
  }
  if tail { ib_bs_tail_block(bp, a, b) } else { ib_bs_block(bp, a, b) }
}
ib_bs_comp_if := fn(bp : ptr(mut IbB), in out a : rt::Arena, h : ptr(mut Stmt), c : ptr(Expr), th : Option(ptr(mut Stmt)), el : Option(ptr(mut Stmt)), tail : bool) {
  mut sel : Option(bool) = Option(bool).None
  if ib_is_verify_checked(ib_b_src(bp), c) { if not ib_in_convert(bp) { sel = Option(bool).Some(not ib_b_unch(bp)) } } else { sel = ib_ct_cond(bp, a, c) }
  match sel {
    Some(yes) => { if yes { ib_bs_selected(bp, a, th, tail) } else { ib_bs_selected(bp, a, el, tail) } }
    None => { ib_refuse_stmt(bp, h, NyWhy.NwOutside) }
  }
}
## A `comptime if` condition the builder folds: a kind test `match typeinfo(X) { <Kind>(_) => true; _ =>
## false }` (either polarity), and `not`, `and`, `or` over such tests.
ib_ct_cond := fn(bp : ptr(mut IbB), in out a : rt::Arena, c : ptr(Expr)) -> Option(bool) {
  match deref(c) {
    Expr::Bin(op, l, r) => {
      bo : Option(AstBin) = ib_bin_of(op)
      match bo {
        Some(b) => {
          match b {
            BNot => { lv := ib_ct_cond(bp, a, l)?; return Option(bool).Some(not lv) }
            BAnd => { lv := ib_ct_cond(bp, a, l)?; rv := ib_ct_cond(bp, a, r)?; return Option(bool).Some(lv and rv) }
            BOr => { lv := ib_ct_cond(bp, a, l)?; rv := ib_ct_cond(bp, a, r)?; return Option(bool).Some(lv or rv) }
            BAdd | BSub | BMul | BDiv | BRem | BBand | BBor | BBxor | BEq | BNe | BLt | BGt | BLe | BGe => {}
          }
        }
        None => {}
      }
    }
    Expr::Match(sc, arms) => {
      ## Not `?`: the legacy emitter reads a niche-folded option there as a tag and a payload (#2366).
      so : Option(ptr(mut Arm)) = ib_ct_select(bp, a, sc, arms)
      match so {
        Some(am) => {
          arm := deref(ast::arm_p(am))
          return ib_ct_bool_lit(arm.body)
        }
        None => {}
      }
    }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::If | Expr::Call | Expr::StructLit | Expr::Field
      | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try
      | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef
      | Expr::Bitcast | Expr::Loop => {}
  }
  Option(bool).None
}
ib_ct_bool_lit := fn(e : ptr(Expr)) -> Option(bool) {
  match deref(e) {
    Expr::BoolLit(v) => { Option(bool).Some(v != 0) }
    Expr::Num | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit | Expr::Field
      | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try
      | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef
      | Expr::Bitcast | Expr::Loop => { Option(bool).None }
  }
}
## The arm a `comptime match` over `sc` selects: the first whose pattern names the kind of `typeinfo(X)`'s
## type (Stdlib appendix §4.1), or the numeric kind of a `Scalar`'s bound kind, else the `_` arm. `None` when
## the scrutinee is neither, an arm's pattern is no such name, or no arm is selected.
ib_ct_select := fn(bp : ptr(mut IbB), in out a : rt::Arena, sc : ptr(Expr), arms : Option(ptr(mut Arm))) -> Option(ptr(mut Arm)) {
  src := ib_b_src(bp)
  vn := lower_ctx::var_name_span(sc)
  is_kind := vn.n != 0
  mut have : i64 = 0
  if is_kind {
    k : IbSpan = ib_ct_find(bp, vn.s, vn.n, IbCt.CtKind)?
    have = lower::comptime_scalar_num_kind(k.s, k.n, src)
  } else {
    t : IbSpan = ib_ct_typeinfo(bp, a, sc)?
    have = lower::comptime_type_kind(t.s, t.n, ib_b_decls(bp), src)
    if have < 0 { return Option(ptr(mut Arm)).None }
  }
  mut q : Option(ptr(mut Arm)) = arms
  loop {
    match q {
      Some(aq) => {
        arm := deref(ast::arm_p(aq))
        if arm.wild == 1 { return Option(ptr(mut Arm)).Some(aq) }
        if arm.wild != 0 or arm.vl == 0 { break }
        if is_kind {
          want := lower_layout::ct_num_kind_of_name(src, arm.vs, arm.vl)
          ## `Uint` and `Bits`, which the evaluator does not tell apart.
          if want < 0 and have == 0 { break }
          if want == have { return Option(ptr(mut Arm)).Some(aq) }
        } else {
          want := sema::sema_comptime_kind_of_name(src, arm.vs, arm.vl)
          if want < 0 { break }
          if want == have { return Option(ptr(mut Arm)).Some(aq) }
        }
        q = arm.next
      }
      None => { break }
    }
  }
  Option(ptr(mut Arm)).None
}
ib_bs_comp_match := fn(bp : ptr(mut IbB), in out a : rt::Arena, h : ptr(mut Stmt), sc : ptr(Expr), arms : Option(ptr(mut Arm)), tail : bool) {
  so : Option(ptr(mut Arm)) = ib_ct_select(bp, a, sc, arms)
  match so {
    Some(aq) => {
      arm := deref(ast::arm_p(aq))
      ctv : IbB = deref(bp)
      mark := wb_len(ctv.ct)
      if arm.wild == 0 and not ib_ct_bind(bp, a, sc, arm.vs, arm.vl) { ib_refuse_stmt(bp, h, NyWhy.NwOutside); return }
      ib_bs_selected(bp, a, arm.body_stmts, tail)
      ib_wb_cut(ctv.ct, mark)
    }
    None => { ib_refuse_stmt(bp, h, NyWhy.NwOutside) }
  }
}
## Bind the pattern names of the selected arm `[vs, vs+vl)` of a match over `typeinfo(X)`. The parser keeps
## no binder of a comptime arm (`Stmt::CompMatch`), so they are read from the pattern as written: `(`, then
## names separated by commas, then `)`. False when the pattern is written any other way.
ib_ct_bind := fn(bp : ptr(mut IbB), in out a : rt::Arena, sc : ptr(Expr), vs : usize, vl : usize) -> bool {
  if ast::span_is_synthetic(vs) { return false }
  src := ib_b_src(bp)
  mut t := IbSpan(s = 0, n = 0)
  to : Option(IbSpan) = ib_ct_typeinfo(bp, a, sc)
  match to { Some(t0) => { t = t0 }; None => {} }
  nm := str_at((src + vs), vl)
  mut i := ib_ct_blanks(src, vs + vl)
  if str_at((src + i), 1) != "(" { return true }
  mut k : usize = 0
  loop {
    i = ib_ct_blanks(src, i + 1)
    ns := i
    while lower_layout::ll_ident_byte(src, i) { i = i + 1 }
    if i == ns { return false }
    if str_at((src + ns), i - ns) != "_" {
      mut c : IbCt = IbCt.CtOpaque
      mut w := t
      if nm == "Scalar" and k == 1 { c = IbCt.CtKind }
      if nm == "Brand" and k == 0 {
        u := lower_layout::brand_underlying(ib_b_decls(bp), src, t.s, t.n)
        c = IbCt.CtType
        w = IbSpan(s = u.s, n = u.n)
      }
      ib_ct_push(bp, a, ns, i - ns, c, w, IbSpan(s = 0, n = 0))
    }
    k = k + 1
    i = ib_ct_blanks(src, i)
    if str_at((src + i), 1) == ")" { return true }
    if str_at((src + i), 1) != "," { return false }
  }
  false
}
ib_ct_blanks := fn(src : ptr(u8), i0 : usize) -> usize {
  mut i := i0
  while str_at((src + i), 1) == " " { i = i + 1 }
  i
}
## `comptime for f in typeinfo(X).fields` over a struct declared without type parameters, and `.variants` over
## an enum: the body is built once per member, in declaration order, in a scope and a record context of its
## own (`ir::rec_enter_iter`, the ordinal sema recorded the body under). A scalar has no members, so its body
## is built zero times. Any other iterated type refuses the function.
ib_bs_comp_for := fn(bp : ptr(mut IbB), in out a : rt::Arena, h : ptr(mut Stmt), cvs : usize, cvl : usize, civ : u8, cb : Option(ptr(mut Stmt))) {
  decls := ib_b_decls(bp)
  src := ib_b_src(bp)
  ia := lower_layout::compfor_iter_arg(src, cvs, cvl)
  to : Option(IbSpan) = ib_ct_type(bp, IbSpan(s = ia.s, n = ia.n))
  mut di : i64 = -1
  match to {
    Some(t) => {
      k := lower::comptime_type_kind(t.s, t.n, decls, src)
      if k == 0 { return }
      if k == 2 and civ == 0 { di = lower_layout::struct_decl_of(decls, src, t.s, t.n) }
      if k == 3 and civ != 0 { di = lower_layout::enum_decl_of(decls, src, t.s, t.n) }
    }
    None => {}
  }
  if di < 0 { ib_refuse_stmt(bp, h, NyWhy.NwOutside); return }
  d : Decl = deref(ib_decl_ptr(decls, usize(di)))
  if d.is_generic { ib_refuse_stmt(bp, h, NyWhy.NwOutside); return }
  lp : ptr(mut Stmt) = ib_ct_loop(bp, h)
  bv : IbB = deref(bp)
  mark := wb_len(bv.ct)
  mut fd := d.fields_head
  mut k : usize = 0
  loop {
    match fd {
      Some(fdq) => {
        if ib_b_failed(bp) or ib_b_term(bp) { break }
        fdd := deref(ast::fld_p(fdq))
        ## A variant's payload is no type the body can name here.
        mut t := IbSpan(s = 0, n = 0)
        if civ == 0 { t = ib_type_span_full(src, fdd.ts, fdd.tl) }
        if t.n != 0 and not ib_targ_everywhere(decls, src, t.s, t.n) { t = IbSpan(s = 0, n = 0) }
        ib_ct_push(bp, a, cvs, cvl, IbCt.CtMember, t, IbSpan(s = fdd.ns, n = fdd.nl))
        ir::rec_enter_iter(lp, Option(ptr(mut Arg)).None, k)
        ib_bs_selected(bp, a, cb, false)
        ir::rec_leave()
        ib_wb_cut(bv.ct, mark)
        k = k + 1
        fd = fdd.next
      }
      None => { break }
    }
  }
}
## The most copies a `comptime for` over a range is built as; a longer one stays with the target's own emission.
IB_CT_COPIES : u64 = 1024
## `comptime for i in lo .. hi` (Comptime §8.3): the body is built once per value, in a scope of its own, with
## `i` bound to that value as a constant of its recorded type. So arithmetic on `i` keeps the checks a run-time
## value has, and only a comptime use (a nested range's bound) reads the value itself. The bounds are the
## emitters' shared fold (`lower_layout::comp_range_bound`) over the operands `ib_ct_bound` lets through. A
## pack (no `hi`) is not built.
ib_bs_comp_range := fn(bp : ptr(mut IbB), in out a : rt::Arena, h : ptr(mut Stmt), vs : usize, vl : usize, lo : ptr(Expr), hi : ptr(Expr), body : Option(ptr(mut Stmt))) {
  if not expr_present(hi) { ib_refuse_stmt(bp, h, NyWhy.NwOutside); return }
  x : Option(i64) = ib_ct_bound(bp, a, lo)
  y : Option(i64) = ib_ct_bound(bp, a, hi)
  if not lower_layout::opt_i64_is_some(x) or not lower_layout::opt_i64_is_some(y) { ib_refuse_stmt(bp, h, NyWhy.NwOutside); return }
  first := lower_layout::opt_i64_or(x, 0)
  cnt := lower_layout::ct_range_count(first, lower_layout::opt_i64_or(y, 0), lower_layout::ct_range_w(lo, hi))
  if cnt == 0 { return }
  if cnt > IB_CT_COPIES { ib_refuse_stmt(bp, h, NyWhy.NwOutside); return }
  ko : Option(IbKS) = ib_bind_ty(bp, h, vs)
  match ko { Some(k) => { ib_bs_comp_copies(bp, a, vs, vl, k, first, cnt, body) }; None => {} }
}
ib_bs_comp_copies := fn(bp : ptr(mut IbB), in out a : rt::Arena, vs : usize, vl : usize, k : IbKS, first : i64, cnt : u64, body : Option(ptr(mut Stmt))) {
  bv : IbB = deref(bp)
  mark := wb_len(bv.ct)
  mut v := first
  mut i : u64 = 0
  while i < cnt {
    if ib_b_failed(bp) or ib_b_term(bp) { break }
    sm := ib_scope_mark(bp)
    ib_bind(bp, a, vs, vl, ib_konst(bp, a, k, ib_canon(v, k)))
    ## unchecked-ok: the value's bit pattern, read back by `ib_ct_vals` alone.
    ib_ct_push(bp, a, vs, vl, IbCt.CtValue, IbSpan(s = unchecked bitcast(usize, v), n = 0), IbSpan(s = 0, n = 0))
    ib_bs_selected(bp, a, body, false)
    ib_wb_cut(bv.ct, mark)
    ib_scope_drop(bp, sm)
    ## unchecked-ok: the next value's pattern; a `u64` range crossing 2^63 passes i64 MAX here.
    v = unchecked (v + 1)
    i = i + 1
  }
}
## The value of a range's bound, when the shared fold reads each of its operands as sema does.
ib_ct_bound := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr)) -> Option(i64) {
  if not ib_ct_bound_ok(bp, a, e, 0) { return Option(i64).None }
  x := ib_ct_vals(bp, a, e)
  bv : IbB = deref(bp)
  mut g := IbGenSub(ns = 0, nl = 0, ns2 = 0, nl2 = 0, ns3 = 0, nl3 = 0, t = IrTArgs(ts = 0, tl = 0, ts2 = 0, tl2 = 0, ts3 = 0, tl3 = 0))
  match bv.gen { Some(gp) => { g = deref(gp) }; None => {} }
  lower_layout::comp_range_bound(x, bv.decls, bv.src, g.ns, g.nl, g.t.ts, g.t.tl, g.ns2, g.nl2, g.t.ts2, g.t.tl2, g.ns3, g.nl3, g.t.ts3, g.t.tl3)
}
## Whether `e` is made of literals, enclosing range variables, module constants that are the only
## declaration of their name, and the member count of a type `ib_ct_type` answers for. `hops` counts the
## constants on the way to `e`.
ib_ct_bound_ok := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), hops : usize) -> bool {
  match deref(e) {
    Expr::Num => { true }
    Expr::Unchecked(x) => { ib_ct_bound_ok(bp, a, x, hops) }
    Expr::Bin(op, l, r) => { ib_ct_bound_ok(bp, a, l, hops) and ib_ct_bound_ok(bp, a, r, hops) }
    Expr::Var(s, n) => {
      if hops == 0 {
        vo : Option(IbSpan) = ib_ct_find(bp, s, n, IbCt.CtValue)
        match vo { Some(v) => { return true }; None => {} }
      }
      ib_ct_const_ok(bp, a, s, n, hops)
    }
    Expr::Field(b, fs, fl) => {
      ## `typeinfo(X).n`, or `.len` of its member list.
      x := lower::typeinfo_arg_name(ib_ct_owner(b), ib_b_src(bp), a)
      if x.n == 0 { return false }
      ## The fold reads the argument from the source, where a comptime name still stands.
      bv : IbB = deref(bp)
      mut i : usize = 0
      while i < wb_len(bv.ct) {
        if wb_get(bv.ct, i + 1) == x.n and streq(bv.src, wb_get(bv.ct, i), x.n, x.s, x.n) { return false }
        i = i + IB_CT_WORDS
      }
      to : Option(IbSpan) = ib_ct_type(bp, IbSpan(s = x.s, n = x.n))
      match to { Some(t) => { true }; None => { false } }
    }
    Expr::BoolLit | Expr::StrLit | Expr::FloatLit | Expr::If | Expr::Match | Expr::Call | Expr::StructLit | Expr::EnumLit
      | Expr::AddrOf | Expr::Deref | Expr::ArrayLit | Expr::Index | Expr::Try | Expr::Slice | Expr::CompField | Expr::Lambda
      | Expr::FnRef | Expr::Bitcast | Expr::Loop => { false }
  }
}
## `b` of a field `b.<name>`, else `e` itself.
ib_ct_owner := fn(e : ptr(Expr)) -> ptr(Expr) {
  match deref(e) {
    Expr::Field(b, fs, fl) => { b }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::StrLit | Expr::FloatLit | Expr::If | Expr::Match | Expr::Call
      | Expr::StructLit | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::ArrayLit | Expr::Index | Expr::Try | Expr::Slice
      | Expr::CompField | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop | Expr::Unchecked => { e }
  }
}
## Whether `[s, s+n)` names one module constant, whose own value is such an expression too.
ib_ct_const_ok := fn(bp : ptr(mut IbB), in out a : rt::Arena, s : usize, n : usize, hops : usize) -> bool {
  if hops >= IB_CT_HOPS or ib_bound(bp, s, n) { return false }
  decls := ib_b_decls(bp)
  src := ib_b_src(bp)
  mut at : Option(usize) = Option(usize).None
  mut i : usize = 0
  while i < rt::vec_len(deref(decls)) {
    d : Decl = deref(ib_decl_ptr(decls, i))
    if streq(src, d.name_start, d.name_len, s, n) {
      match at { Some(j) => { return false }; None => {} }
      at = Option(usize).Some(i)
    }
    i = i + 1
  }
  match at {
    Some(j) => {
      d : Decl = deref(ib_decl_ptr(decls, j))
      if d.kind != lower_layout::DECL_KIND_VALUE or d.is_fn or not expr_present(d.value) { return false }
      ib_ct_bound_ok(bp, a, d.value, hops + 1)
    }
    None => { false }
  }
}
IB_CT_HOPS : usize = 16
## Whether a local or a parameter is named `[s, s+n)` here.
ib_bound := fn(bp : ptr(mut IbB), s : usize, n : usize) -> bool {
  match ib_lookup(bp, s, n) {
    BdNone => { false }
    BdVal | BdAgg | BdMem | BdArr | BdRef | BdView | BdArrI | BdArrRef | BdStr | BdMemRef => { true }
  }
}
## `e` with each enclosing range variable replaced by its value, for the fold alone.
ib_ct_vals := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr)) -> ptr(Expr) {
  match deref(e) {
    Expr::Var(s, n) => {
      vo : Option(IbSpan) = ib_ct_find(bp, s, n, IbCt.CtValue)
      ## unchecked-ok: the bit pattern `ib_bs_comp_copies` pushed.
      match vo { Some(v) => { return ib_ct_node(a, e, Expr.Num(unchecked bitcast(i64, v.s), 0, 0)) }; None => {} }
    }
    Expr::Unchecked(x) => { y := ib_ct_vals(bp, a, x); if y != x { return ib_ct_node(a, e, Expr.Unchecked(y)) } }
    Expr::Bin(op, l, r) => {
      x := ib_ct_vals(bp, a, l)
      y := ib_ct_vals(bp, a, r)
      if x != l or y != r { return ib_ct_node(a, e, Expr.Bin(op, x, y)) }
    }
    Expr::Num | Expr::BoolLit | Expr::StrLit | Expr::FloatLit | Expr::If | Expr::Match | Expr::Call | Expr::StructLit | Expr::EnumLit
      | Expr::AddrOf | Expr::Deref | Expr::ArrayLit | Expr::Index | Expr::Try | Expr::Slice | Expr::CompField | Expr::Lambda
      | Expr::FnRef | Expr::Bitcast | Expr::Loop | Expr::Field => {}
  }
  e
}
## The statement the parser made for the loop `h`: `h`, or the one `ib_ct_sub_stmt` copied it from, whose
## address sema's records of its iterations are kept under.
ib_ct_loop := fn(bp : ptr(mut IbB), h : ptr(mut Stmt)) -> ptr(mut Stmt) {
  bv : IbB = deref(bp)
  mut p := h
  mut i : usize = wb_len(bv.ctl)
  while i > 0 {
    i = i - 2
    ## unchecked-ok: the two words `ib_ct_sub_stmt` pushed from live statement nodes.
    cp : ptr(mut Stmt) = unchecked bitcast(ptr(mut Stmt), wb_get(bv.ctl, i))
    ## unchecked-ok: the second word of that pair
    if cp == p { p = unchecked bitcast(ptr(mut Stmt), wb_get(bv.ctl, i + 1)) }
  }
  p
}
## ── the comptime names written out ──
##
## A statement list built under comptime names is first rewritten with what they stand for, so everything
## after it builds an ordinary body: a type name becomes the type, `f.name` the member's name as a literal,
## `f.type` its type, and `v.(f)` the plain `v.<name>` (Comptime §5.4). Only the nodes on the way to such a
## use are copied, and a copy keeps the records sema wrote for the original in the current context. The
## list inside a nested comptime statement is left as it is: it is rewritten when it is selected.
ib_ct_node := fn(in out a : rt::Arena, e : ptr(Expr), x : Expr) -> ptr(Expr) {
  p := parser::newnode(ptr(a), x)
  t : VTy = sty_get_cur(e)
  sty_put_cur(p, t)
  sp : ir::TySpell = ir::sty_spell_get_cur(e)
  ir::sty_spell_put_cur(p, sp)
  p
}
ib_ct_sub_opt := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr)) -> ptr(Expr) { if expr_present(e) { ib_ct_sub(bp, a, e) } else { e } }
ib_ct_sub := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr)) -> ptr(Expr) {
  match deref(e) {
    Expr::Var(s, n) => {
      co : Option(IbSpan) = ib_ct_find(bp, s, n, IbCt.CtType)
      match co { Some(t) => { if ib_targ_everywhere(ib_b_decls(bp), ib_b_src(bp), t.s, t.n) { return ib_ct_node(a, e, Expr.Var(t.s, t.n)) } }; None => {} }
    }
    Expr::Field(b, fs, fl) => {
      vn := lower_ctx::var_name_span(b)
      if vn.n != 0 {
        mo : Option(IbSpan) = ib_ct_entry(bp, vn.s, vn.n, IbCt.CtMember, 5)
        match mo {
          Some(m) => {
            what := str_at((ib_b_src(bp) + fs), fl)
            ## The literal has no label of its own, which only the wasm emitter would ask for, and it builds
            ## no instance.
            if what == "name" and ib_in_inst(bp) { return ib_ct_node(a, e, Expr.StrLit(m.s, m.n, 0, 0, 0)) }
            if what == "type" {
              to : Option(IbSpan) = ib_ct_entry(bp, vn.s, vn.n, IbCt.CtMember, 3)
              match to { Some(t) => { if t.n != 0 { return ib_ct_node(a, e, Expr.Var(t.s, t.n)) } }; None => {} }
            }
            return e
          }
          None => {}
        }
      }
      x := ib_ct_sub(bp, a, b)
      if x != b { return ib_ct_node(a, e, Expr.Field(x, fs, fl)) }
    }
    Expr::CompField(b, i) => {
      vn := lower_ctx::var_name_span(i)
      if vn.n != 0 {
        mo : Option(IbSpan) = ib_ct_entry(bp, vn.s, vn.n, IbCt.CtMember, 5)
        match mo { Some(m) => { x := ib_ct_sub(bp, a, b); return ib_ct_node(a, e, Expr.Field(x, m.s, m.n)) }; None => {} }
      }
    }
    Expr::Bin(op, l, r) => {
      x := ib_ct_sub(bp, a, l)
      y := ib_ct_sub(bp, a, r)
      ## A negation is a subtraction from a recorded zero (#1154), which holds no name and so is not copied.
      if x != l or y != r { return ib_ct_node(a, e, Expr.Bin(op, x, y)) }
    }
    Expr::If(c, t, x) => {
      c1 := ib_ct_sub(bp, a, c)
      t1 := ib_ct_sub(bp, a, t)
      x1 := ib_ct_sub_opt(bp, a, x)
      if c1 != c or t1 != t or x1 != x { return ib_ct_node(a, e, Expr.If(c1, t1, x1)) }
    }
    Expr::Match(sc, arms) => {
      s1 := ib_ct_sub(bp, a, sc)
      ar : Option(ptr(mut Arm)) = ib_ct_sub_arms(bp, a, arms)
      if s1 != sc or not ib_ct_same_arms(ar, arms) { return ib_ct_node(a, e, Expr.Match(s1, ar)) }
    }
    Expr::Call(cs, cl, na, ah) => {
      g : Option(ptr(mut Arg)) = ib_ct_sub_args(bp, a, ah)
      if not ib_ct_same_args(g, ah) { return ib_ct_node(a, e, Expr.Call(cs, cl, na, g)) }
    }
    Expr::StructLit(ss, sl, nf, fh) => {
      g : Option(ptr(mut Arg)) = ib_ct_sub_args(bp, a, fh)
      if not ib_ct_same_args(g, fh) { return ib_ct_node(a, e, Expr.StructLit(ss, sl, nf, g)) }
    }
    Expr::EnumLit(es, el, vs, vl, np, ph) => {
      g : Option(ptr(mut Arg)) = ib_ct_sub_args(bp, a, ph)
      if not ib_ct_same_args(g, ph) { return ib_ct_node(a, e, Expr.EnumLit(es, el, vs, vl, np, g)) }
    }
    Expr::ArrayLit(nel, eh) => {
      g : Option(ptr(mut Arg)) = ib_ct_sub_args(bp, a, eh)
      if not ib_ct_same_args(g, eh) { return ib_ct_node(a, e, Expr.ArrayLit(nel, g)) }
    }
    Expr::AddrOf(x) => { y := ib_ct_sub(bp, a, x); if y != x { return ib_ct_node(a, e, Expr.AddrOf(y)) } }
    Expr::Deref(x) => { y := ib_ct_sub(bp, a, x); if y != x { return ib_ct_node(a, e, Expr.Deref(y)) } }
    Expr::Try(x) => { y := ib_ct_sub(bp, a, x); if y != x { return ib_ct_node(a, e, Expr.Try(y)) } }
    Expr::Unchecked(x) => { y := ib_ct_sub(bp, a, x); if y != x { return ib_ct_node(a, e, Expr.Unchecked(y)) } }
    Expr::Bitcast(x, ts, tl) => { y := ib_ct_sub(bp, a, x); if y != x { return ib_ct_node(a, e, Expr.Bitcast(y, ts, tl)) } }
    Expr::Index(b, ix) => {
      x := ib_ct_sub(bp, a, b)
      y := ib_ct_sub(bp, a, ix)
      if x != b or y != ix { return ib_ct_node(a, e, Expr.Index(x, y)) }
    }
    Expr::Slice(b, lo, hi) => {
      x := ib_ct_sub(bp, a, b)
      y := ib_ct_sub_opt(bp, a, lo)
      z := ib_ct_sub_opt(bp, a, hi)
      if x != b or y != lo or z != hi { return ib_ct_node(a, e, Expr.Slice(x, y, z)) }
    }
    ## A `loop` and a function value holding a comptime name are refused with the name still in them.
    Expr::Num | Expr::BoolLit | Expr::StrLit | Expr::FloatLit | Expr::Lambda | Expr::FnRef | Expr::Loop => {}
  }
  e
}
ib_ct_same_args := fn(x : Option(ptr(mut Arg)), y : Option(ptr(mut Arg))) -> bool {
  match x {
    Some(xp) => { match y { Some(yp) => { return xp == yp }; None => { return false } } }
    None => { return not arg_any(y) }
  }
}
ib_ct_sub_args := fn(bp : ptr(mut IbB), in out a : rt::Arena, ah : Option(ptr(mut Arg))) -> Option(ptr(mut Arg)) {
  match ah {
    Some(gq) => {
      g := deref(arg_p(gq))
      x := ib_ct_sub(bp, a, g.e)
      nx : Option(ptr(mut Arg)) = ib_ct_sub_args(bp, a, g.next)
      if x == g.e and ib_ct_same_args(nx, g.next) { return ah }
      Option(ptr(mut Arg)).Some(parser::gnode(ptr(a), Arg(e = x, next = nx)))
    }
    None => { ah }
  }
}
ib_ct_same_arms := fn(x : Option(ptr(mut Arm)), y : Option(ptr(mut Arm))) -> bool {
  match x {
    Some(xp) => { match y { Some(yp) => { return xp == yp }; None => { return false } } }
    None => { return not ast::arm_any(y) }
  }
}
ib_ct_sub_arms := fn(bp : ptr(mut IbB), in out a : rt::Arena, arms : Option(ptr(mut Arm))) -> Option(ptr(mut Arm)) {
  match arms {
    Some(mq) => {
      m := deref(ast::arm_p(mq))
      nx : Option(ptr(mut Arm)) = ib_ct_sub_arms(bp, a, m.next)
      bs : Option(ptr(mut Stmt)) = ib_ct_sub_stmts(bp, a, m.body_stmts)
      ## An arm with a statement body has a dummy expression.
      x := if stmt_any(m.body_stmts) { m.body } else { ib_ct_sub_opt(bp, a, m.body) }
      if x == m.body and ib_ct_same_stmts(bs, m.body_stmts) and ib_ct_same_arms(nx, m.next) { return arms }
      Option(ptr(mut Arm)).Some(parser::anode(ptr(a), Arm(wild = m.wild, lit = m.lit, body = x, next = nx, vs = m.vs, vl = m.vl, binds_head = m.binds_head, body_stmts = bs, hi = m.hi, braced = m.braced)))
    }
    None => { arms }
  }
}
ib_ct_same_stmts := fn(x : Option(ptr(mut Stmt)), y : Option(ptr(mut Stmt))) -> bool {
  match x {
    Some(xp) => { match y { Some(yp) => { return xp == yp }; None => { return false } } }
    None => { return not stmt_any(y) }
  }
}
ib_ct_sub_stmts := fn(bp : ptr(mut IbB), in out a : rt::Arena, b : Option(ptr(mut Stmt))) -> Option(ptr(mut Stmt)) {
  match b {
    Some(hq) => {
      n0 : Option(ptr(mut Stmt)) = stmt_next(hq)
      n1 : Option(ptr(mut Stmt)) = ib_ct_sub_stmts(bp, a, n0)
      h1 := ib_ct_sub_stmt(bp, a, hq, n1, not ib_ct_same_stmts(n0, n1))
      if h1 == hq { return b }
      Option(ptr(mut Stmt)).Some(h1)
    }
    None => { b }
  }
}
## Statement `h` rewritten, `nx` after it; `h` itself when nothing in it changed and `moved` is false.
ib_ct_sub_stmt := fn(bp : ptr(mut IbB), in out a : rt::Arena, h : ptr(mut Stmt), nx : Option(ptr(mut Stmt)), moved : bool) -> ptr(mut Stmt) {
  st := deref(stmt_p(Stmt, h))
  match st {
    Stmt::Assign(ns, nl, v, n0) => { x := ib_ct_sub(bp, a, v); if moved or x != v { return ib_ct_stmt(bp, a, h, Stmt.Assign(ns, nl, x, nx)) } }
    Stmt::While(c, b, n0) => {
      x := ib_ct_sub(bp, a, c)
      y : Option(ptr(mut Stmt)) = ib_ct_sub_stmts(bp, a, b)
      if moved or x != c or not ib_ct_same_stmts(y, b) { return ib_ct_stmt(bp, a, h, Stmt.While(x, y, nx)) }
    }
    Stmt::FieldAssign(bns, bnl, fns, fnl, v, n0) => { x := ib_ct_sub(bp, a, v); if moved or x != v { return ib_ct_stmt(bp, a, h, Stmt.FieldAssign(bns, bnl, fns, fnl, x, nx)) } }
    Stmt::Return(v, n0) => { x := ib_ct_sub_opt(bp, a, v); if moved or x != v { return ib_ct_stmt(bp, a, h, Stmt.Return(x, nx)) } }
    Stmt::If(c, th, el, n0) => {
      x := ib_ct_sub(bp, a, c)
      y : Option(ptr(mut Stmt)) = ib_ct_sub_stmts(bp, a, th)
      z : Option(ptr(mut Stmt)) = ib_ct_sub_stmts(bp, a, el)
      if moved or x != c or not ib_ct_same_stmts(y, th) or not ib_ct_same_stmts(z, el) { return ib_ct_stmt(bp, a, h, Stmt.If(x, y, z, nx)) }
    }
    Stmt::Match(sc, arms, n0) => {
      x := ib_ct_sub(bp, a, sc)
      y : Option(ptr(mut Arm)) = ib_ct_sub_arms(bp, a, arms)
      if moved or x != sc or not ib_ct_same_arms(y, arms) { return ib_ct_stmt(bp, a, h, Stmt.Match(x, y, nx)) }
    }
    Stmt::For(fns, fnl, lo, hi, b, n0) => {
      x := ib_ct_sub_opt(bp, a, lo)
      y := ib_ct_sub_opt(bp, a, hi)
      z : Option(ptr(mut Stmt)) = ib_ct_sub_stmts(bp, a, b)
      if moved or x != lo or y != hi or not ib_ct_same_stmts(z, b) { return ib_ct_stmt(bp, a, h, Stmt.For(fns, fnl, x, y, z, nx)) }
    }
    Stmt::DerefAssign(p, v, n0) => {
      x := ib_ct_sub(bp, a, p)
      y := ib_ct_sub(bp, a, v)
      if moved or x != p or y != v { return ib_ct_stmt(bp, a, h, Stmt.DerefAssign(x, y, nx)) }
    }
    Stmt::IndexAssign(b, ix, v, n0) => {
      x := ib_ct_sub(bp, a, b)
      y := ib_ct_sub(bp, a, ix)
      z := ib_ct_sub(bp, a, v)
      if moved or x != b or y != ix or z != v { return ib_ct_stmt(bp, a, h, Stmt.IndexAssign(x, y, z, nx)) }
    }
    Stmt::IndexFieldAssign(b, ix, fs, fl, v, n0) => {
      x := ib_ct_sub(bp, a, b)
      y := ib_ct_sub(bp, a, ix)
      z := ib_ct_sub(bp, a, v)
      if moved or x != b or y != ix or z != v { return ib_ct_stmt(bp, a, h, Stmt.IndexFieldAssign(x, y, fs, fl, z, nx)) }
    }
    Stmt::FieldPathAssign(pl, v, n0) => {
      x := ib_ct_sub(bp, a, pl)
      y := ib_ct_sub(bp, a, v)
      if moved or x != pl or y != v { return ib_ct_stmt(bp, a, h, Stmt.FieldPathAssign(x, y, nx)) }
    }
    Stmt::Loop(b, n0) => { y : Option(ptr(mut Stmt)) = ib_ct_sub_stmts(bp, a, b); if moved or not ib_ct_same_stmts(y, b) { return ib_ct_stmt(bp, a, h, Stmt.Loop(y, nx)) } }
    Stmt::Break(v, d, n0) => { x := ib_ct_sub_opt(bp, a, v); if moved or x != v { return ib_ct_stmt(bp, a, h, Stmt.Break(x, d, nx)) } }
    Stmt::Continue(d, n0) => { if moved { return ib_ct_stmt(bp, a, h, Stmt.Continue(d, nx)) } }
    Stmt::ExprStmt(e, n0) => { x := ib_ct_sub(bp, a, e); if moved or x != e { return ib_ct_stmt(bp, a, h, Stmt.ExprStmt(x, nx)) } }
    Stmt::Unchecked(b, n0) => { y : Option(ptr(mut Stmt)) = ib_ct_sub_stmts(bp, a, b); if moved or not ib_ct_same_stmts(y, b) { return ib_ct_stmt(bp, a, h, Stmt.Unchecked(y, nx)) } }
    Stmt::CompIf(c, th, el, n0) => { if moved { return ib_ct_stmt(bp, a, h, Stmt.CompIf(c, th, el, nx)) } }
    Stmt::CompFor(vs, vl, iv, b, n0) => { if moved { return ib_ct_stmt(bp, a, h, Stmt.CompFor(vs, vl, iv, b, nx)) } }
    Stmt::CompMatch(sc, arms, n0) => { if moved { return ib_ct_stmt(bp, a, h, Stmt.CompMatch(sc, arms, nx)) } }
    Stmt::CompForRange(vs, vl, lo, hi, b, n0) => { if moved { return ib_ct_stmt(bp, a, h, Stmt.CompForRange(vs, vl, lo, hi, b, nx)) } }
    Stmt::AllocWith(e, b, n0) => { if moved { return ib_ct_stmt(bp, a, h, Stmt.AllocWith(e, b, nx)) } }
  }
  h
}
## The copy `x` of statement `h`, remembered for `ib_ct_loop`.
ib_ct_stmt := fn(bp : ptr(mut IbB), in out a : rt::Arena, h : ptr(mut Stmt), x : Stmt) -> ptr(mut Stmt) {
  p := parser::snode(ptr(a), x)
  bv : IbB = deref(bp)
  ## unchecked-ok: two live statement nodes kept as words, read back by `ib_ct_loop` alone.
  k0 := wb_push(bv.ctl, a, unchecked bitcast(usize, p))
  ## unchecked-ok: the second word of that pair
  k1 := wb_push(bv.ctl, a, unchecked bitcast(usize, h))
  p
}
ib_in_inst := fn(bp : ptr(mut IbB)) -> bool {
  bv : IbB = deref(bp)
  match bv.gen { Some(gp) => { true }; None => { false } }
}
## Whether the function being built is a `@convert` one. Its UNCHECKED instance has callers
## (`ib_call_brand_convert`), and a target with only one copy of the function would give them the checked
## answer, so a conversion that reads `verify.checked` stays with its target's own emission (#364).
ib_in_convert := fn(bp : ptr(mut IbB)) -> bool {
  d : Decl = deref(ib_decl_ptr(ib_b_decls(bp), ib_b_di(bp)))
  lower::fn_is_convert(ib_b_src(bp), d.name_start, d.name_len)
}
## Whether `e` is the comptime fact `verify.checked` (Comptime §7.5, CT-11). In a body it reads the lexical
## mode, which is the builder's own (`ib_b_unch`); the UNCHECKED instance of a function that reads it is
## never asked of the builder (`x86_isel_try` leaves it to `emit_fn`).
ib_is_verify_checked := fn(src : ptr(u8), e : ptr(Expr)) -> bool {
  match deref(e) {
    Expr::Field(b, fs, fl) => {
      vn := lower_ctx::var_name_span(b)
      vn.n != 0 and str_at((src + vn.s), vn.n) == "verify" and str_at((src + fs), fl) == "checked"
    }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit
      | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try
      | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef
      | Expr::Bitcast | Expr::Loop => { false }
  }
}
## `continue [name]`: restart the target loop (a range `for` leaves its body block, so its step runs).
ib_bs_continue := fn(bp : ptr(mut IbB), in out a : rt::Arena, h : ptr(mut Stmt), depth : usize) {
  lo : Option(u64) = ib_loop_at(bp, depth)
  match lo {
    Some(ix) => { ib_br(bp, a, ib_loop_cont(bp, usize(ix))); ib_b_set_term(bp, true) }
    None => { ib_refuse_stmt(bp, h, NyWhy.NwOutside) }
  }
}
## An expression statement: its value, if any, is discarded; a call may have none.
ib_bs_expr := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr)) {
  match deref(e) {
    Expr::Call(cs, cl, na, ah) => { if not raw_stmt(bp, a, e, cs, cl) { co : CallOut = ib_call(bp, a, e, cs, cl, na, ah) } }
    ## #2289: in statement position the branches may be value-less (Control Flow §4): each is a statement,
    ## its value discarded. Sema may still record a type for the `if`: the one of the branch that has a
    ## value (`if c { f() } else { g() }`, `g` with a result), so the record does not decide.
    Expr::If(c, t, x) => { ib_bs_if_expr(bp, a, c, t, x) }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::Match | Expr::StructLit | Expr::Field
      | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try
      | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef
      | Expr::Bitcast | Expr::Loop => { v : Option(VRegId) = ib_bx(bp, a, e) }
  }
}

## `if c { t } else { x }` with no value: each branch is built as a statement.
ib_bs_if_expr := fn(bp : ptr(mut IbB), in out a : rt::Arena, c : ptr(Expr), t : ptr(Expr), x : ptr(Expr)) {
  co : Option(VRegId) = ib_bool_operand(bp, a, c)
  match co {
    Some(cv) => {
      ib_open_if(bp, a, cv)
      ib_b_set_term(bp, false)
      ib_bs_expr(bp, a, t)
      tt := ib_b_term(bp)
      ib_plain(bp, a, Op.OpElse)
      ib_b_set_term(bp, false)
      ib_bs_expr(bp, a, x)
      et := ib_b_term(bp)
      ib_plain(bp, a, Op.OpEnd)
      ib_b_set_term(bp, tt and et)
    }
    None => {}
  }
}

## The pointer type the initializer `e` writes itself: a `bitcast` to one, bare or under `unchecked`.
ib_init_ptr_span := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr)) -> Option(IbSpan) {
  match deref(e) {
    Expr::Unchecked(inner) => { return ib_init_ptr_span(bp, a, inner) }
    Expr::Bitcast(inner, ts, tl) => {
      if ib_spells_ptr(ib_b_src(bp), ts, tl) { return ib_sp(bp, a, ts, tl) }
    }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit | Expr::Field
      | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try
      | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Lambda | Expr::FnRef | Expr::Loop => {}
  }
  Option(IbSpan).None
}
## `x := e` / `x : T = e` binds a new vreg at the binding's type (sema's record of the declaration);
## `x = e` assigns the innermost binding of `x`.
ib_bs_assign := fn(bp : ptr(mut IbB), in out a : rt::Arena, h : ptr(mut Stmt), ns : usize, nl : usize, v : ptr(Expr)) {
  src := ib_b_src(bp)
  ## #1705: `mut x : T` of an aggregate type (the parser's zero sentinel is no initializer); a scalar one
  ## keeps its vreg path below, where the sentinel is a value no read can observe (Types §9.4).
  if ast::local_is_uninit(src, ns, nl) and ib_vty_is_agg(sty_bind_get_cur(ns)) { ib_bs_uninit_decl(bp, a, h, ns, nl); return }
  if ast::assign_is_decl(src, ns, nl) {
    ## #1665: `ys := xs` of an array parameter, whose copy sema records no type for.
    if ast::local_type_span(src, ns, nl).n == 0 and ib_bs_arr_copy_inf(bp, a, ns, nl, v, lower_layout::ex_var_ns(v), lower_layout::ex_var_nl(v)) { return }
    if ib_bs_fn_decl(bp, a, h, ns, nl, v) { return }
    if ib_b_failed(bp) { return }
    if ib_vty_is_agg(sty_bind_get_cur(ns)) { ib_bs_agg_decl(bp, a, h, ns, nl, v); return }
    nvo : Option(VRegId) = ib_decl_value(bp, a, h, ns, v)
    match nvo {
      Some(nv) => {
        if ib_is_taken(bp, ns, nl) {
          ## An address-taken local lives in memory, a word scalar or a narrow one (see "places").
          if not ib_ks_taken_ok(ib_vreg_ks(ib_b_f(bp), nv), ib_is_place_taken(bp, ns, nl)) { ib_refuse_assign(bp, h, Construct.SAssignTakenNarrow); return }
          ib_mem_local(bp, a, ns, nl, ns, nv)
          return
        }
        ## A local passed as a scalar `out` / `in out` place argument lives in memory too, at any scalar
        ## width: its one word is kept canonical (`ib_mem_local`, `ib_bs_mem_assign`), as the callee's
        ## whole-word reads and writes of a scalar place require (#1962).
        if ib_is_place_taken(bp, ns, nl) {
          ib_mem_local(bp, a, ns, nl, ns, nv)
          return
        }
        lts := ast::local_type_span(src, ns, nl)
        ## `p := bitcast(ptr(mut T), x)`: the pointer type the initializer writes is the local's.
        if lts.n == 0 {
          bco : Option(IbSpan) = ib_init_ptr_span(bp, a, v)
          match bco { Some(bc) => { ib_bind_typed(bp, a, ns, nl, nv, bc.s, bc.n) }; None => { ib_bind_recorded(bp, a, ns, nl, nv) } }
        } else { ib_bind_typed(bp, a, ns, nl, nv, lts.s, lts.n) }
      }
      None => {}
    }
    return
  }
  found : IbBind = ib_lookup(bp, ns, nl)
  match found {
    BdVal(dv, dts, dtn) => { ib_assign_to(bp, a, dv, v) }
    BdAgg(fr, sd, ts, tn) => { ib_bs_agg_assign(bp, a, h, fr, sd, ts, tn, v) }
    BdMem(mf, mns) => { ib_bs_mem_assign(bp, a, h, o_frame(mf), mns, v) }
    BdMemRef(mrv, mrn) => { ib_bs_mem_assign(bp, a, h, o_vreg(mrv), mrn, v) }
    BdArr(af, ats, atn) => { ib_bs_arr_assign(bp, a, h, af, ats, atn, v) }
    ## Re-assigning an unannotated array local is not built yet (#1622 builds it at its declaration).
    BdArrI(xf, xn, xes, xen) => { ib_refuse_assign(bp, h, Construct.SAssignArrInf) }
    BdRef(rv, rsd, rts, rtn) => { ib_bs_ref_assign(bp, a, h, rv, rsd, rts, rtn, v) }
    ## Re-pointing a view local, whatever its element: the new value is built first, at the local's element
    ## layout, then its `{ptr, len}` is copied into the local's own object, so `q = q[1..3]` reads the old pair.
    ## A legacy emitter must not be left this statement in a generic instance: it ranges `q` at a byte's stride.
    BdView(wf, wes, wen) => {
      elo : Option(IbVEl) = if wen == 0 { Option(IbVEl).Some(ib_bytes_el()) } else { ib_view_elem(bp, a, wes, wen) }
      mut done := false
      match elo {
        Some(el) => {
          wo : Option(IbVObj) = ib_view_value(bp, a, v, elo)
          match wo { Some(w) => { ib_copy_obj(bp, a, wf, w.fr, 16); done = true }; None => {} }
        }
        None => {}
      }
      if not done and not ib_b_failed(bp) and not ib_b_term(bp) { ib_refuse_assign(bp, h, Construct.SAssignView) }
    }
    ## Re-pointing a `str` local: evaluate the new value as a view, then copy its `{ptr, len}` into the
    ## existing frame object — the same 16 bytes `ib_view_owned` copies for a fresh declaration.
    BdStr(sf) => { ib_bs_str_assign(bp, a, h, sf, v) }
    ## A whole `xs = v` into an array parameter is not built (only element writes go through it).
    BdArrRef(qv, qn, qes, qel) => { ib_refuse_assign(bp, h, Construct.SAssignArrParam) }
    BdNone => { ib_bs_global_assign(bp, a, h, ns, nl, v) }
  }
}
## A declaration's fresh vreg, holding its initializer at the binding's type.  The binding type is
## resolved FIRST so that an untyped literal initializer (`x := 0`, VcLit) is built at the declared
## type through `ib_value_at`'s context-type path (#1946).
ib_decl_value := fn(bp : ptr(mut IbB), in out a : rt::Arena, h : ptr(mut Stmt), ns : usize, v : ptr(Expr)) -> Option(VRegId) {
  bk := ib_decl_ty(bp, h, ns)?
  cv := ib_value_at(bp, a, v, bk)?
  nv := ib_fresh(bp, a, bk)
  ib_mov(bp, a, nv, cv)
  Option(VRegId).Some(nv)
}
## `x = e` into the binding `dv`, at its type.
ib_assign_to := fn(bp : ptr(mut IbB), in out a : rt::Arena, dv : VRegId, v : ptr(Expr)) {
  dk : IbKS = ib_vreg_ks(ib_b_f(bp), dv)
  co : Option(VRegId) = ib_value_at(bp, a, v, dk)
  match co { Some(cv) => { ib_mov(bp, a, dv, cv) }; None => {} }
}
## Build `e` and take it at the type `k` its position gives it (`ib_coerce`).  When `e` is a literal
## or literal-only expression whose own type sema left unrecorded (`VcLit`), `k` acts as the context
## type: the fold emits the value at `k` directly instead of refusing the function (#1946).
ib_value_at := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), k : IbKS) -> Option(VRegId) {
  t : VTy = sty_get_cur(e)
  ## #2293: the same for a literal-only value sema recorded nothing for, and for a written `-N`, one
  ## negative `Num` (`in_tree`, `ib_lit_fold_in`). A value outside `k` is refused.
  if ib_vty_untyped(t) and kty_is_int(k.ty) {
    ## A source literal above `i64`'s range is carried as its 64-bit pattern (`parser::int_at`, #881):
    ## its value is that pattern read as a `u64`, which only a `u64` position holds.
    po : Option(i64) = ib_u64_pattern_lit(bp, e)
    match po {
      Some(pv) => {
        if not ib_ks_eq(k, ib_ks_i64(Sgn.SgU)) { return ib_no(bp, e, NyWhy.NwLit) }
        pd := ib_konst(bp, a, k, pv)
        return Option(VRegId).Some(pd)
      }
      None => {}
    }
    fo : Option(i64) = ib_lit_fold_in(bp, e, true)
    match fo {
      Some(v) => {
        if not ib_fold_fits(v, k) and not ib_b_unch(bp) { return ib_no(bp, e, NyWhy.NwLit) }
        cv := ib_canon(v, k)
        d := ib_konst(bp, a, k, cv)
        return Option(VRegId).Some(d)
      }
      None => {}
    }
  }
  ## A floating-point literal-only value takes the float type of its position (Types §9.1). Sema gave it the
  ## default `f64` where it sees no context: a payload `Shape.Circle(2.0)`, a member at a type argument.
  if kty_is_float(k.ty) and sema::sema_vty_float_lit(e) {
    fb : u64 = if kty_eq(k.ty, Kty.KF64) { 8 } else { 4 }
    sema::sema_vty_push(e, vty_float(fb))
  }
  ## An integer literal in a floating-point position (Types §9.1).
  if vty_is_lit(t) and kty_is_float(k.ty) {
    ffo : Option(i64) = ib_lit_fold_in(bp, e, true)
    match ffo { Some(fv) => { return ib_float_int(bp, a, e, k) }; None => {} }
  }
  ## So is a name of a module constant, or of its struct's field, whose value is one (#574).
  if kty_is_float(k.ty) and not vty_is_lit(t) {
    cio : Option(i64) = ib_const_int(bp, e)
    match cio { Some(ci) => { cbits : Option(i64) = fd_int_bits(a, ci, kty_eq(k.ty, Kty.KF64)); return ib_fconst(bp, a, e, k, cbits) }; None => {} }
  }
  ## A literal `0` in a pointer position (Types §3.1: the null pointer constant). sema_vty_ctx does
  ## not push VcPtr (doing so exposes latent overload-resolution bugs as disagrees, #1954), so a null
  ## literal in a struct field, call argument, or annotated binding still carries VcLit; the builder
  ## knows the kernel type is KPtr from its own context, so it folds the literal here.
  if vty_is_lit(t) and kty_is_ptr(k.ty) {
    pfo : Option(i64) = ib_lit_fold(bp, e)
    match pfo {
      Some(pv) => {
        if pv != 0 { return ib_no(bp, e, NyWhy.NwLit) }
        pd := ib_konst(bp, a, k, 0)
        return Option(VRegId).Some(pd)
      }
      None => {}
    }
  }
  ## #2289: an `if` sema recorded no type for takes its position's (Control Flow §4: its branches have one
  ## compatible type, the one the position reads). Each branch is built at `k`, and a value that is not
  ## one of `k` is refused there (`ib_coerce`).
  if not kty_eq(k.ty, Kty.KNone) and ib_vty_untyped(t) {
    io : Option(IbIfE) = ib_if_parts(e)
    match io { Some(p) => { return ib_bx_if_at(bp, a, p.c, p.t, p.x, k) }; None => {} }
  }
  ## A function value: sema records no type for a code address.
  if kty_is_ptr(k.ty) and ib_vty_untyped(t) {
    fvo : Option(IbFnV) = ib_fn_value(bp, a, e)
    match fvo { Some(x) => { return Option(VRegId).Some(x.v) }; None => {} }
  }
  v := ib_bx(bp, a, e)?
  ib_coerce(bp, a, v, k, e)
}
## The integer literal the immutable module value `K` (`e` is `K`) or its struct literal's field (`K.f`)
## holds, else None. The name resolves as `ib_bx_var` resolves it: a local of that name shadows the module's.
ib_const_int := fn(bp : ptr(mut IbB), e : ptr(Expr)) -> Option(i64) {
  match deref(e) {
    Expr::Var(s, n) => {
      gdo : Option(u64) = ib_const_decl(bp, s, n)
      match gdo {
        Some(x) => { d : Decl = deref(ib_decl_ptr(ib_b_decls(bp), usize(x))); ib_num_signed(bp, d.value) }
        None => { Option(i64).None }
      }
    }
    Expr::Field(b, fs, fl) => { ib_const_int_field(bp, b, fs, fl) }
    Expr::Num | Expr::BoolLit | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit | Expr::EnumLit
      | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try | Expr::FloatLit
      | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast
      | Expr::Loop => { Option(i64).None }
  }
}
## The immutable module value the name `[s, s+n)` reads, else None.
ib_const_decl := fn(bp : ptr(mut IbB), s : usize, n : usize) -> Option(u64) {
  mut gd : Option(u64) = ib_decl_named_at(ib_b_decls(bp), ib_b_src(bp), s, n, false)
  match gd {
    Some(x) => {}
    None => {
      b : IbBind = ib_lookup(bp, s, n)
      match b {
        BdNone => { gd = ib_global_decl(bp, s, n) }
        BdVal | BdAgg | BdMem | BdArr | BdArrI | BdRef | BdView | BdStr | BdArrRef | BdMemRef => {}
      }
    }
  }
  match gd {
    Some(x) => {
      d : Decl = deref(ib_decl_ptr(ib_b_decls(bp), usize(x)))
      if ast::local_is_mut(ib_b_src(bp), d.name_start) or not expr_present(d.value) { return Option(u64).None }
    }
    None => {}
  }
  gd
}
## The integer literal field `[fs, fs+fl)` of the module struct constant `b` names holds, else None. A
## struct literal's arguments stand in declaration order (`ib_agg_lit`), so the two lists are walked together.
ib_const_int_field := fn(bp : ptr(mut IbB), b : ptr(Expr), fs : usize, fl : usize) -> Option(i64) {
  mut gd : Option(u64) = Option(u64).None
  match deref(b) {
    Expr::Var(s, n) => { gd = ib_const_decl(bp, s, n) }
    Expr::Num | Expr::BoolLit | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit | Expr::Field
      | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try
      | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef
      | Expr::Bitcast | Expr::Loop => {}
  }
  mut value : Option(i64) = Option(i64).None
  match gd {
    Some(x) => {
      src := ib_b_src(bp)
      d : Decl = deref(ib_decl_ptr(ib_b_decls(bp), usize(x)))
      if not lower_ctx::expr_is_struct_lit(d.value) { return value }
      sdi := lower_layout::struct_decl_of(ib_b_decls(bp), src, lower_ctx::expr_struct_lit_ns(d.value), lower_ctx::expr_struct_lit_nl(d.value))
      if sdi < 0 { return value }
      sd : Decl = deref(ib_decl_ptr(ib_b_decls(bp), usize(sdi)))
      mut f := sd.fields_head
      mut g : Option(ptr(mut Arg)) = ib_struct_lit_args(d.value)
      loop {
        match f {
          Some(fq) => {
            fd := deref(ast::fld_p(fq))
            match g {
              Some(gq) => {
                ga := deref(arg_p(gq))
                if lower_ctx::streq(src, fd.ns, fd.nl, fs, fl) { value = ib_num_signed(bp, ga.e) }
                g = ga.next
              }
              None => { break }
            }
            f = fd.next
          }
          None => { break }
        }
      }
    }
    None => {}
  }
  value
}
## Did sema leave an expression's type unrecorded, or record only that it is a literal no context typed?
ib_vty_untyped := fn(t : VTy) -> bool {
  c : VCls = t.cls
  match c {
    VcAbsent | VcUnknown | VcLit => { true }
    VcInt | VcBool | VcPtr | VcFloat | VcAgg => { false }
  }
}
## The parts of an `if` EXPRESSION, whose branches are one expression each; `None` for any other.
IbIfE := struct { c : ptr(Expr), t : ptr(Expr), x : ptr(Expr) }
ib_if_parts := fn(e : ptr(Expr)) -> Option(IbIfE) {
  match deref(e) {
    Expr::If(c, t, x) => { Option(IbIfE).Some(IbIfE(c = c, t = t, x = x)) }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::Match | Expr::Call | Expr::StructLit | Expr::Field
      | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try
      | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef
      | Expr::Bitcast | Expr::Loop => { Option(IbIfE).None }
  }
}
## #2289: an `if` expression whose value is a struct or an enum of type `st` (Control Flow §4): one
## zeroed object, filled by the branch taken (`ib_agg_into`). A branch that diverges fills nothing, and one
## that answers no such value is refused where it stands.
## The operand of `unchecked v`.
ib_unch_inner := fn(e : ptr(Expr)) -> Option(ptr(Expr)) {
  match deref(e) {
    Expr::Unchecked(inner) => { Option(ptr(Expr)).Some(inner) }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit | Expr::Field
      | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try
      | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Lambda | Expr::FnRef | Expr::Bitcast
      | Expr::Loop => { Option(ptr(Expr)).None }
  }
}
ib_agg_if := fn(bp : ptr(mut IbB), in out a : rt::Arena, p : IbIfE, st : IbSt) -> Option(IbObj) {
  fr := ib_new_obj(bp, a, st)
  ib_zero_obj(bp, a, fr, st.size)
  cv := ib_bool_operand(bp, a, p.c)
  match cv {
    Some(c) => {
      ib_open_if(bp, a, c)
      if not ib_branch_ok(bp, ib_agg_into(bp, a, p.t, st, fr, 0)) { return Option(IbObj).None }
      tt := ib_b_term(bp)
      ib_plain(bp, a, Op.OpElse)
      ib_b_set_term(bp, false)
      if not ib_branch_ok(bp, ib_agg_into(bp, a, p.x, st, fr, 0)) { return Option(IbObj).None }
      et := ib_b_term(bp)
      ib_plain(bp, a, Op.OpEnd)
      ib_b_set_term(bp, tt and et)
      if tt and et { return Option(IbObj).None }
      return Option(IbObj).Some(IbObj(fr = fr, fresh = true))
    }
    None => {}
  }
  Option(IbObj).None
}
## `match scr { … }` as a view value: the matched arm's `{ptr, len}` pair stored in one object, whose
## address the arms are given as the match's result (Control Flow §5: the value of a `match` is that of
## the arm taken). Every arm is a `str` (`IbMd.MdView`); an arm that is another view is refused there.
ib_view_match := fn(bp : ptr(mut IbB), in out a : rt::Arena, scr : ptr(Expr), arms : Option(ptr(mut Arm))) -> Option(IbVObj) {
  fr := ib_new_obj(bp, a, ib_view_st())
  ib_zero_obj(bp, a, fr, 16)
  at := ib_addr_obj(bp, a, fr)
  ib_match(bp, a, scr, arms, IbMd.MdView, Option(VRegId).Some(at), ib_bool_ks(), Option(IbArrAt).None)
  if ib_b_failed(bp) or ib_b_term(bp) { return Option(IbVObj).None }
  Option(IbVObj).Some(ib_vobj(fr, true, ib_str_el()))
}
## #2289: an `if` expression whose value is a view (Types §7): one `{ptr, len}` object, filled by the
## branch taken. Both branches must be views of one element layout; one that diverges fills nothing.
ib_view_if := fn(bp : ptr(mut IbB), in out a : rt::Arena, p : IbIfE, want : Option(IbVEl)) -> Option(IbVObj) {
  fr := ib_new_obj(bp, a, ib_view_st())
  ib_zero_obj(bp, a, fr, 16)
  cv := ib_bool_operand(bp, a, p.c)
  match cv {
    Some(c) => {
      ib_open_if(bp, a, c)
      mut el : Option(IbVEl) = want
      wt : Option(IbVObj) = ib_view_value(bp, a, p.t, want)
      match wt { Some(v1) => { ib_copy_obj(bp, a, fr, v1.fr, 16); el = Option(IbVEl).Some(ib_vobj_el(v1)) }; None => {} }
      if ib_b_failed(bp) { return Option(IbVObj).None }
      tt := ib_b_term(bp)
      ib_plain(bp, a, Op.OpElse)
      ib_b_set_term(bp, false)
      wx : Option(IbVObj) = ib_view_value(bp, a, p.x, el)
      match wx { Some(v2) => { ib_copy_obj(bp, a, fr, v2.fr, 16); el = Option(IbVEl).Some(ib_vobj_el(v2)) }; None => {} }
      if ib_b_failed(bp) { return Option(IbVObj).None }
      et := ib_b_term(bp)
      ib_plain(bp, a, Op.OpEnd)
      ib_b_set_term(bp, tt and et)
      if tt and et { return Option(IbVObj).None }
      match el { Some(ve) => { return Option(IbVObj).Some(ib_vobj(fr, true, ve)) }; None => {} }
    }
    None => {}
  }
  Option(IbVObj).None
}

ib_bs_return := fn(bp : ptr(mut IbB), in out a : rt::Arena, rv : ptr(Expr)) {
  f := ib_b_f(bp)
  bv : IbB = deref(bp)
  if bv.inl != 0 { ib_refuse(bp, Construct.SReturn, NyWhy.NwOutside, Option(u64).None); return }
  if expr_present(rv) and not lower_layout::ex_is_no_tail(rv) {
    ib_ret_expr(bp, a, rv)
    return
  }
  on := o_none()
  i2 := e_ret(f, a, on)
  ib_b_set_term(bp, true)
}

ib_bs_if := fn(bp : ptr(mut IbB), in out a : rt::Arena, c : ptr(Expr), th : Option(ptr(mut Stmt)), el : Option(ptr(mut Stmt))) {
  co : Option(VRegId) = ib_bool_operand(bp, a, c)
  match co { Some(cv) => { ib_bs_if_on(bp, a, cv, th, el) }; None => {} }
}
ib_bs_if_on := fn(bp : ptr(mut IbB), in out a : rt::Arena, cv : VRegId, th : Option(ptr(mut Stmt)), el : Option(ptr(mut Stmt))) {
  ib_open_if(bp, a, cv)
  ib_b_set_term(bp, false)
  ib_bs_block(bp, a, th)
  tt := ib_b_term(bp)
  ib_plain(bp, a, Op.OpElse)
  ib_b_set_term(bp, false)
  ib_bs_block(bp, a, el)
  et := ib_b_term(bp)
  ib_plain(bp, a, Op.OpEnd)
  ib_b_set_term(bp, tt and et and stmt_any(el))
}

## `while c { body }` = `block X { loop T { if c {} else { br X }; body; br T } }`. `continue` restarts T.
ib_bs_while := fn(bp : ptr(mut IbB), in out a : rt::Arena, c : ptr(Expr), body : Option(ptr(mut Stmt))) {
  f := ib_b_f(bp)
  lx := new_label(f)
  lt := new_label(f)
  i1 := e_open(f, a, Op.OpBlock, lx)
  i2 := e_open(f, a, Op.OpLoop, lt)
  co : Option(VRegId) = ib_bool_operand(bp, a, c)
  match co {
    Some(cv) => { ib_bs_while_on(bp, a, cv, lx, lt, body) }
    ## A condition that diverges ends the first turn, and nothing after the loop is reached.
    None => { if ib_branch_ok(bp, false) { ib_plain(bp, a, Op.OpEnd); ib_plain(bp, a, Op.OpEnd) } }
  }
}
ib_bs_while_on := fn(bp : ptr(mut IbB), in out a : rt::Arena, cv : VRegId, lx : LabelId, lt : LabelId, body : Option(ptr(mut Stmt))) {
  ib_open_if(bp, a, cv)
  ib_plain(bp, a, Op.OpElse)
  ib_br(bp, a, lx)
  ib_plain(bp, a, Op.OpEnd)
  ib_loop_push(bp, a, lx, lt, IbLoopRes.LrNone)
  ib_b_set_term(bp, false)
  ib_bs_block(bp, a, body)
  broken := ib_loop_pop(bp)
  if not ib_b_term(bp) { ib_br(bp, a, lt) }
  ib_plain(bp, a, Op.OpEnd)
  ib_plain(bp, a, Op.OpEnd)
  ib_b_set_term(bp, false)
}

## `loop { body }` = `block X { loop T { body; br T } }`; a value loop carries its result's place. A loop no
## `break` leaves never falls through, so what follows it is unreachable.
ib_bs_loop := fn(bp : ptr(mut IbB), in out a : rt::Arena, body : Option(ptr(mut Stmt)), res : IbLoopRes) {
  f := ib_b_f(bp)
  lx := new_label(f)
  lt := new_label(f)
  i1 := e_open(f, a, Op.OpBlock, lx)
  i2 := e_open(f, a, Op.OpLoop, lt)
  ib_loop_push(bp, a, lx, lt, res)
  ib_b_set_term(bp, false)
  ib_bs_block(bp, a, body)
  broken := ib_loop_pop(bp)
  if not ib_b_term(bp) { ib_br(bp, a, lt) }
  ib_plain(bp, a, Op.OpEnd)
  ib_plain(bp, a, Op.OpEnd)
  ib_b_set_term(bp, not broken)
}

## A range `for i in lo..hi { body }`:
##   i = lo; end = hi; block X { loop T { if i >= end { br X }; block C { body }; i = add wrap proven 1; br T } }
## `continue` leaves C, so the step still runs. An iterable `for` (no `hi`) is a `for` over a view
## (`ib_bs_for_view`), and a narrow induction variable is not built yet.
ib_bs_for := fn(bp : ptr(mut IbB), in out a : rt::Arena, h : ptr(mut Stmt), ns : usize, nl : usize, lo : ptr(Expr), hi : ptr(Expr), body : Option(ptr(mut Stmt))) {
  if not expr_present(hi) { ib_bs_for_view(bp, a, h, ns, nl, lo, body); return }
  bo : Option(IbPair) = ib_for_bounds(bp, a, h, ns, lo, hi)
  match bo { Some(pr) => { ib_bs_for_on(bp, a, ns, nl, pr, body, Option(IbForEl).None) }; None => {} }
}
## #1622: `for x in v` over a view `v` (a view local or parameter, a range, a call's view result) visits
## its elements in order (Control Flow §4; Types §6.4: element `i` at `ptr + i × stride`):
##   w = v; p = load w.ptr; n = load w.len; i = 0
##   block X { loop T { if i >= n { br X }; block C { x = load T [gep p, i, stride]; body }; i = i + 1; br T } }
## The view is evaluated once and both its words are read before the loop, so a store to a view local's words
## in the body does not reach it. `i < n` holds at the read, so it owes no `bound`.
ib_bs_for_view := fn(bp : ptr(mut IbB), in out a : rt::Arena, h : ptr(mut Stmt), ns : usize, nl : usize, it : ptr(Expr), body : Option(ptr(mut Stmt))) {
  if not ib_is_view_expr(bp, a, it) { ib_bs_for_arr(bp, a, h, ns, nl, it, body); return }
  wo : Option(IbVObj) = ib_view_value(bp, a, it, Option(IbVEl).None)
  ## A `for` over a `str` is not built: what it visits (bytes or code points) is not this slice's.
  match wo {
    Some(w) => { if w.utf8 { ib_refuse_stmt(bp, h, NyWhy.NwOutside); return }; ib_bs_for_view_on(bp, a, h, ns, nl, w, body) }
    None => {}
  }
}
ib_bs_for_view_on := fn(bp : ptr(mut IbB), in out a : rt::Arena, h : ptr(mut Stmt), ns : usize, nl : usize, w : IbVObj, body : Option(ptr(mut Stmt))) {
  scalar := ib_ek_eq(w.ek, IbEK.EkScalar)
  ib_mark_view(bp, ib_vobj_el(w))
  if scalar and not ib_for_el_ty(bp, h, ns, IbKS(ty = w.ty, sg = w.sg)) { return }
  pv := ib_load_field(bp, a, w.fr, ib_view_ptr_fld())
  nv := ib_load_field(bp, a, w.fr, ib_view_len_fld())
  if not scalar {
    ib_bs_for_run(bp, a, ns, nl, nv, ib_for_mem_el(bp, a, pv, IbSt(di = w.di, s = w.es, n = w.en, size = w.stride, align = 8), w.ek), body)
    return
  }
  ib_bs_for_run(bp, a, ns, nl, nv, ib_for_el(pv, w.ty, w.sg, w.stride), body)
}
## Whether the element binding's type, sema's record of `x`, is the element type `k` of what the `for`
## visits; refuses the statement when it is not.
ib_for_el_ty := fn(bp : ptr(mut IbB), h : ptr(mut Stmt), ns : usize, k : IbKS) -> bool {
  xko : Option(IbKS) = ib_bind_ty(bp, h, ns)
  match xko {
    Some(xk) => { if ib_ks_eq(xk, k) { return true }; ib_refuse_stmt(bp, h, NyWhy.NwDisagree) }
    None => {}
  }
  false
}
## The loop over the `n` elements `el` describes, from index 0.
ib_bs_for_run := fn(bp : ptr(mut IbB), in out a : rt::Arena, ns : usize, nl : usize, n : VRegId, el : IbForEl, body : Option(ptr(mut Stmt))) {
  k := ib_ks_i64(Sgn.SgU)
  zv := ib_konst(bp, a, k, 0)
  iv := ib_fresh(bp, a, k)
  ib_mov(bp, a, iv, zv)
  ib_bs_for_on(bp, a, ns, nl, IbPair(l = iv, r = n), body, Option(IbForEl).Some(el))
}
## `for x in xs` over a fixed array the builder lays out: a local, an array parameter, an array field.
## The loop is the view's, from the array's own address and its comptime length. The array is not copied:
## `iter` borrows its receiver (Control Flow §6; Stdlib appendix §2.4). `x` is a copy of the element, a
## struct or enum one in one object the function reuses for every step.
ib_bs_for_arr := fn(bp : ptr(mut IbB), in out a : rt::Arena, h : ptr(mut Stmt), ns : usize, nl : usize, it : ptr(Expr), body : Option(ptr(mut Stmt))) {
  apo : Option(IbArrAt) = ib_arr_place(bp, a, it)
  match apo {
    Some(ap) => {
      if not ib_for_el_ty(bp, h, ns, ib_arr_at_ks(ap)) { return }
      p := ib_arr_addr(bp, a, ap)
      n := ib_konst(bp, a, ib_ks_i64(Sgn.SgU), i64(ap.n))
      ib_bs_for_run(bp, a, ns, nl, n, ib_for_el(p, ap.ty, ap.sg, ap.stride), body)
      return
    }
    None => {}
  }
  gpo : Option(IbAgAt) = ib_agarr_place(bp, a, it)
  match gpo {
    Some(gp) => {
      p := ib_agarr_addr(bp, a, gp)
      n := ib_konst(bp, a, ib_ks_i64(Sgn.SgU), i64(gp.n))
      ib_bs_for_run(bp, a, ns, nl, n, ib_for_mem_el(bp, a, p, ib_agat_el(gp), gp.ek), body)
      return
    }
    None => {}
  }
  ib_refuse_stmt(bp, h, NyWhy.NwOutside)
}
## The induction variable, holding `lo`, and the end, holding `hi`, both at the binding's type.
ib_for_bounds := fn(bp : ptr(mut IbB), in out a : rt::Arena, h : ptr(mut Stmt), ns : usize, lo : ptr(Expr), hi : ptr(Expr)) -> Option(IbPair) {
  k := ib_bind_ty(bp, h, ns)?
  if not kty_eq(k.ty, Kty.KI64) {
    ib_refuse_stmt(bp, h, NyWhy.NwOutside)
    return Option(IbPair).None
  }
  lv := ib_value_at(bp, a, lo, k)?
  ev := ib_value_at(bp, a, hi, k)?
  iv := ib_fresh(bp, a, k)
  ib_mov(bp, a, iv, lv)
  endv := ib_fresh(bp, a, k)
  ib_mov(bp, a, endv, ev)
  Option(IbPair).Some(IbPair(l = iv, r = endv))
}
## The element a `for` over a view or an array binds (#1622): element `i` of the run at `p`, `stride` bytes
## apart. A scalar one is loaded at `ty`; one of struct or enum type (`size != 0`, the type flat, #912) is
## copied into the object `fr`.
## A pair element (`ek`) is bound as the view `[s, s+n)` spells.
IbForEl := struct { p : VRegId, ty : Kty, sg : Sgn, stride : usize, fr : FrameId, di : usize, s : usize, n : usize, size : usize, align : usize, ek : IbEK }
ib_for_el := fn(p : VRegId, ty : Kty, sg : Sgn, stride : usize) -> IbForEl {
  IbForEl(p = p, ty = ty, sg = sg, stride = stride, fr = FrameId(0), di = 0, s = 0, n = 0, size = 0, align = 0, ek = IbEK.EkScalar)
}
## The element of a run of structs or enums of type `st`, or of views (`ek` a pair, `st` spelling the view).
ib_for_mem_el := fn(bp : ptr(mut IbB), in out a : rt::Arena, p : VRegId, st : IbSt, ek : IbEK) -> IbForEl {
  mut el := ib_for_el(p, Kty.KNone, Sgn.SgNone, st.size)
  el.s = st.s
  el.n = st.n
  el.ek = ek
  if not ib_ek_pair(ek) {
    el.fr = ib_new_obj(bp, a, st)
    el.di = st.di
    el.size = st.size
    el.align = st.align
  }
  el
}
## The loop of a range `for` (`el` None: `ns` is bound to the induction variable) or of a `for` over a
## view or an array (`el`: `ns` is bound to the element the induction variable indexes).
ib_bs_for_on := fn(bp : ptr(mut IbB), in out a : rt::Arena, ns : usize, nl : usize, pr : IbPair, body : Option(ptr(mut Stmt)), el : Option(IbForEl)) {
  f := ib_b_f(bp)
  iv := pr.l
  endv := pr.r
  k : IbKS = ib_vreg_ks(f, iv)
  lx := new_label(f)
  lt := new_label(f)
  lc := new_label(f)
  i1 := e_open(f, a, Op.OpBlock, lx)
  i2 := e_open(f, a, Op.OpLoop, lt)
  ge := ib_fresh(bp, a, ib_bool_ks())
  oi := o_vreg(iv)
  oe := o_vreg(endv)
  i3 := e_cmp(f, a, Cc.CcGe, k.sg, k.ty, ge, oi, oe)
  oge := o_vreg(ge)
  i4 := e_br(f, a, Op.OpBrIf, oge, lx)
  i5 := e_open(f, a, Op.OpBlock, lc)
  mark := ib_scope_mark(bp)
  match el {
    Some(fe) => {
      q := ib_gep(bp, a, fe.p, iv, fe.stride)
      oq := o_vreg(q)
      if fe.size != 0 {
        ib_copy_into(bp, a, fe.fr, oq, fe.size)
        ib_bind_agg(bp, a, ns, nl, fe.fr, IbSt(di = fe.di, s = fe.s, n = fe.n, size = fe.size, align = fe.align))
      } else if ib_ek_pair(fe.ek) {
        ieo : Option(IbVEl) = ib_pair_inner(bp, a, fe.s, fe.n)
        match ieo { Some(ie) => { ib_cross_view(bp, ie); ib_bind_view_el(bp, a, ns, nl, ib_pair_at(bp, a, q), ie) }; None => {} }
      } else {
        xv := ib_load_at(bp, a, oq, IbFld(off = ByteOff(0), ty = fe.ty, sg = fe.sg, be = false))
        ib_bind(bp, a, ns, nl, xv)
      }
    }
    None => { ib_bind(bp, a, ns, nl, iv) }
  }
  ib_loop_push(bp, a, lx, lc, IbLoopRes.LrNone)
  ib_b_set_term(bp, false)
  ib_bs_block(bp, a, body)
  broken := ib_loop_pop(bp)
  ib_scope_drop(bp, mark)
  ib_plain(bp, a, Op.OpEnd)
  ## After the bound test `i < end`, so `i + 1` cannot overflow: a proven `wrap` (V10).
  one := o_imm(1)
  step := ib_proven(bp, a, Op.OpAdd, k, iv, one)
  ib_mov(bp, a, iv, step)
  ib_br(bp, a, lt)
  ib_plain(bp, a, Op.OpEnd)
  ib_plain(bp, a, Op.OpEnd)
  ib_b_set_term(bp, false)
}

## `break [name] [v]`: assign the target loop's result vreg (a value loop), then leave it.
ib_bs_break := fn(bp : ptr(mut IbB), in out a : rt::Arena, h : ptr(mut Stmt), bv : ptr(Expr), depth : usize) {
  lo : Option(u64) = ib_loop_at(bp, depth)
  match lo {
    Some(x) => { ib_bs_break_to(bp, a, h, bv, usize(x)) }
    None => { ib_refuse_stmt(bp, h, NyWhy.NwOutside) }
  }
}
## A `break`'s view value, copied whole into the loop's result object `fr`.
ib_bs_break_view := fn(bp : ptr(mut IbB), in out a : rt::Arena, fr : FrameId, el : IbVEl, bv : ptr(Expr)) {
  wo : Option(IbVObj) = ib_view_value(bp, a, bv, Option(IbVEl).Some(el))
  match wo { Some(w) => { ib_copy_obj(bp, a, fr, w.fr, 16) }; None => {} }
}
## `break` to loop `ix`: a value loop owes a value, any other loop none.
ib_bs_break_to := fn(bp : ptr(mut IbB), in out a : rt::Arena, h : ptr(mut Stmt), bv : ptr(Expr), ix : usize) {
  res : IbLoopRes = ib_loop_res(bp, ix)
  mut owes := true
  match res { LrNone => { owes = false }; LrVal | LrAgg | LrView | LrStr => {} }
  if owes != expr_present(bv) { ib_refuse_stmt(bp, h, NyWhy.NwOutside); return }
  ## `break if c { x } else { y }` of a value kept in an object is `if c { break x } else { break y }`: a
  ## scalar `if` has its own join, an object is filled on the branch that is taken.
  match res {
    LrAgg | LrView | LrStr => {
      match deref(bv) {
        Expr::If(c, th, el) => { ib_bs_break_if(bp, a, h, c, th, el, ix); return }
        Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::Match | Expr::Call | Expr::StructLit
          | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit
          | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked
          | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => {}
      }
    }
    LrNone | LrVal => {}
  }
  match res {
    LrNone => {}
    LrVal(rd) => { ib_assign_to(bp, a, rd, bv) }
    ## The value is built in its own object first: it may read the result an earlier turn left.
    LrAgg(fr, sd, ts, tn) => {
      match deref(bv) {
        Expr::Unchecked(inner) => {
          ou := ib_b_unch(bp)
          it := inst0(Op.OpUnch)
          k := emit(ib_b_f(bp), a, it)
          ib_b_set_unch(bp, true)
          ib_bs_agg_assign(bp, a, h, fr, sd, ts, tn, inner)
          ib_b_set_unch(bp, ou)
          ib_plain(bp, a, Op.OpEnd)
        }
        Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call
          | Expr::StructLit | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit
          | Expr::ArrayLit | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField
          | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => {
          ib_bs_agg_assign(bp, a, h, fr, sd, ts, tn, bv)
        }
      }
    }
    LrView(vf, es, en) => {
      elo : Option(IbVEl) = ib_view_elem(bp, a, es, en)
      match elo { Some(el) => { ib_bs_break_view(bp, a, vf, el, bv) }; None => { ib_refuse_stmt(bp, h, NyWhy.NwOutside) } }
    }
    LrStr(sf) => { ib_bs_break_view(bp, a, sf, ib_str_el(), bv) }
  }
  ## A value that diverges never reaches the loop's exit.
  if ib_b_failed(bp) or ib_b_term(bp) { return }
  ib_loop_mark_broken(bp, a, ix)
  ib_br(bp, a, ib_loop_exit(bp, ix))
  ib_b_set_term(bp, true)
}

ib_bs_break_if := fn(bp : ptr(mut IbB), in out a : rt::Arena, h : ptr(mut Stmt), c : ptr(Expr), th : ptr(Expr), el : ptr(Expr), ix : usize) {
  co : Option(VRegId) = ib_bool_operand(bp, a, c)
  match co {
    Some(cv) => {
      ib_open_if(bp, a, cv)
      ib_b_set_term(bp, false)
      ib_bs_break_to(bp, a, h, th, ix)
      ib_plain(bp, a, Op.OpElse)
      ib_b_set_term(bp, false)
      ib_bs_break_to(bp, a, h, el, ix)
      ib_plain(bp, a, Op.OpEnd)
      ib_b_set_term(bp, true)
    }
    None => {}
  }
}

## ── functions ──

## Build the function declaration `di` of `decls` into `p`. `Built(id)` when every construct is in the
## subset; `Refused`, with the construct, the reason and the span in `why`, otherwise.
##
## A type name in the function resolves from the function's own module (Modules §3), as x86_64's emit
## loop publishes it (`lower_layout::set_type_ref_module`): published for the build and restored after,
## so a legacy emitter that runs next sees what it saw before.
pub build_one := fn(p : IrProg, decls : ptr(rt::Vec), src : ptr(u8), di : usize, in out a : rt::Arena, in out why : BuildWhy) -> BuildOut {
  d : Decl = deref(ib_decl_ptr(decls, di))
  was_on := lower_layout::type_ref_mod_on()
  was_s := lower_layout::type_ref_mod_s()
  was_l := lower_layout::type_ref_mod_l()
  lower_layout::set_type_ref_module(d.mod_start, d.mod_len, lower::root_mod_s(), lower::root_mod_l())
  ## A body that needs the view a generic returned as the library's struct is built with it taken as one (`build_inst`).
  mut viewed := false
  mut out : BuildOut = ib_build_one(p, decls, src, di, false, viewed, a, why)
  match out {
    Refused => { if viewed { out = ib_build_one(p, decls, src, di, true, viewed, a, why) } }
    Built(f) => {}
  }
  if was_on { lower_layout::set_type_ref_module(was_s, was_l, lower::root_mod_s(), lower::root_mod_l()) } else { lower_layout::clear_type_ref_module() }
  out
}
## The function, the view a generic returns to it taken as the library's struct when `as_struct`, else as a view;
## `viewed` answers whether one was taken as a view.
ib_build_one := fn(p : IrProg, decls : ptr(rt::Vec), src : ptr(u8), di : usize, as_struct : bool, in out viewed : bool, in out a : rt::Arena, in out why : BuildWhy) -> BuildOut {
  dp := ib_decl_ptr(decls, di)
  d : Decl = deref(dp)
  why.span = u64(d.name_start)
  why.w = NyWhy.NwOutside
  ## The fallback: a refusal that reached no shape below reports `CSignature`, so an unclassified
  ## signature refusal shows up in the census as a row of its own instead of hiding inside a family.
  ## Every refusal site in this function names its shape, so the census's `CSignature` count is the
  ## measure of how much of the signature mass is still unexplained (it must stay 0).
  why.c = Construct.CSignature
  if d.is_generic { why.c = Construct.CGeneric; return BuildOut.Refused }
  if d.is_fn and d.kind == lower_layout::DECL_KIND_SYSCALL { return ib_build_syscall(p, decls, src, d, a, why) }
  if not d.is_fn or lower::extern_symbol(src, d.name_start, d.name_len).n != 0 { why.c = Construct.CBodyless; return BuildOut.Refused }
  if lower_asm::fn_is_naked(src, d.name_start, d.name_len) { return ib_build_naked(p, decls, src, d, di, a, why) }
  mut has_ret := false
  mut rk := IbKS(ty = Kty.KNone, sg = Sgn.SgNone)
  ## A function that never returns has no result (`src/ir/build_never.al`).
  owes := d.ret_tl != 0 and not decl_never(decls, src, d)
  if owes {
    rko : Option(IbKS) = ib_type_ks(decls, src, d.ret_ts, d.ret_tl)
    match rko { Some(kk) => { rk = kk; has_ret = true }; None => {} }
  }
  fnm := str_at((src + d.name_start), d.name_len)
  ## Slice 2: an aggregate RESULT of ONE TO EIGHT words (`ib_agg_ret`) is returned in the result
  ## registers, the convention every legacy emitter shares; the function's IR result is the `ptr` to the
  ## value and `ret_words` tells the selector to return the words.
  mut rwords : usize = 0
  mut sig_fc := false
  mut view_ret := false
  if owes and not has_ret {
    rr : IbAggRet = ib_agg_ret(decls, src, d.ret_ts, d.ret_tl, a, sig_fc)
    ## A view of structs, enums or views is its pair too; its element is asked for once the builder exists.
    match rr { ArWords(w) => { rwords = w }; ArNo(c) => { why.c = c; view_ret = ib_spells_view(src, d.ret_ts, d.ret_tl); if not view_ret { return BuildOut.Refused }; rwords = 2 } }
    has_ret = true
    rk = IbKS(ty = Kty.KPtr, sg = Sgn.SgNone)
  }
  f := fn_new(a, fnm.ptr, fnm.len, has_ret, rk.ty, rk.sg)
  if rwords > 0 { fn_set_ret_words(f, rwords) }
  if sig_fc { fn_set_folded_comp(f) }
  if rwords > 0 { if ib_run_words(decls, src, d.ret_ts, d.ret_tl) != 0 { fn_set_agg_field(f) } }
  mut bb : IbB = ib_b_new(f, p, src, decls, d, di, a)
  if rwords > 0 { bb.rs = d.ret_ts; bb.rn = d.ret_tl }
  bb.vr_struct = as_struct
  bp := ptr(mut bb)
  if view_ret {
    vto : Option(IbVEl) = ib_view_ty_el(bp, a, d.ret_ts, d.ret_tl)
    match vto { Some(vt) => { ib_call_view(bp, vt) }; None => { return BuildOut.Refused } }
  }
  ## The names `ptr(x)` takes, before any binding is made (an address-taken local lives in memory).
  ib_scan_stmts(bp, a, d.body_stmts)
  ib_scan_opt(bp, a, d.value)
  mut pp := d.params_head
  loop {
    match pp {
      Some(pq) => {
        pm := deref(param_p(pq))
        mut pk : Option(IbKS) = ib_type_ks(decls, src, pm.ts, pm.tl)
        if pm.pmode == 3 { pk = Option(IbKS).None }
        match pk {
          Some(kk) => {
            ## #1626: a fixed-array parameter `xs : [T; N]` (`ts`/`tl` the element `T`) arrives as an
            ## ADDRESS, whatever its direction: for `in`, of the caller-owned copy; for `out` / `in out`,
            ## of the caller's array (Functions §4.1, #1632; `ib_arg` makes the copy). The callee's side
            ## is the same pointer either way, so a legacy caller (which passes its array's address and
            ## makes no copy, the #1637 class) and an IR-built callee agree on the convention; element
            ## reads, and element writes through an `out` / `in out` one (`ib_bs_index_assign`), go
            ## through that pointer. They agree on x86_64 only: the aarch64 and riscv64 legacy callers
            ## pass a field or an element by its first word, and the twins' legacy array copies are
            ## wrong (#1641's review), so no function with such a parameter is selected while a legacy
            ## caller may reach it (`ir::ap_plan_begin`).
            if ast::param_is_array(pm) {
              apo : Option(IbArr) = ib_arr_param_of(bp, a, pm)
              match apo {
                Some(ar) => {
                  ## `ptr(xs)` is the address `xs` arrives as (#1995), at a stride every reader agrees on.
                  if ib_is_taken(bp, pm.ns, pm.nl) and not ib_stride_agreed(ar.stride) { why.c = Construct.CSigParamTaken; return BuildOut.Refused }
                  if ar.stride < 8 { fn_set_agg_field(f) }
                  av := new_param(f, a, Kty.KPtr, Sgn.SgNone)
                  ib_bind_arr_ref(bp, a, pm.ns, pm.nl, av, ar.n, pm.ts, pm.tl)
                }
                None => { why.c = Construct.CSigParamMode; return BuildOut.Refused }
              }
            } else if lower_layout::param_place_scalar(pm, src, decls) {
              ## #1962: a scalar `out` / `in out` parameter denotes the CALLER's place, read and written in
              ## place (Functions §2.1, §2.3), passed by reference to it (§4.1). It arrives as that place's
              ## address — the convention every legacy caller uses (`lower::emit_out_scalar_arg`, the twins'
              ## `*_emit_out_scalar_arg`) — and is bound as memory (`BdMemRef`): each read a `load` and
              ## each write a `store` through it when the source makes it, never a copy written back at
              ## exit, since another name may reach the same place meanwhile (Memory §5.7). The legacy wasm
              ## caller passes the value instead (#1692), so the function is marked and wasm keeps it
              ## legacy (`fn_place_scalar`). Its address taken (`ptr(x)`) stays refused.
              ## An `f32` place never meets a legacy caller (`f32cell`).
              if ib_is_taken(bp, pm.ns, pm.nl) { why.c = Construct.CSigParamTaken; return BuildOut.Refused }
              rv := new_param(f, a, Kty.KPtr, Sgn.SgNone)
              ib_bind_mem_ref(bp, a, pm.ns, pm.nl, rv, pm.ns)
              fn_set_place_scalar(f)
            } else {
              if pm.pmode != 0 { why.c = Construct.CSigParamMode; return BuildOut.Refused }
              pv := new_param(f, a, kk.ty, kk.sg)
              if ib_is_taken(bp, pm.ns, pm.nl) {
                if not ib_ks_cell(kk) { why.c = Construct.EAddrOf; return BuildOut.Refused }
                ib_mem_local(bp, a, pm.ns, pm.nl, pm.ns, pv)
              } else {
                ib_bind_typed(bp, a, pm.ns, pm.nl, pv, pm.ts, pm.tl)
              }
            }
          }
          None => {
            ## Slice 3d: an aggregate parameter arrives as the ADDRESS of a caller-owned copy (docs/ir.md
            ## §3.7) — the convention every legacy emitter already uses for a struct argument (measured:
            ## x86_64 `leaq`, aarch64/riscv64 the object's address in the argument register, wasm its
            ## linear-memory address), so a legacy caller and an IR-built callee agree. Only the WORD tier
            ## (the layout every legacy reader shares, Q4). One whose address is taken is copied into a
            ## local first (#2239, `ib_agg_param`).
            ## Slice 4b: an enum parameter likewise — every legacy emitter passes an enum by the address of
            ## its {tag, payload…} words (measured), the layout `ib_enum_named` builds.
            ## #1026: an `out` / `in out` aggregate parameter denotes the CALLER's place by reference
            ## (Functions §2.1, §4.1) — the same address an `in` aggregate arrives as, so it binds the same
            ## way, and a field write goes through it to that place. A whole `p = v` stays refused (the
            ## assignment's `BdRef` arm). An array-shaped (`ast::param_is_array`) or a slice-variadic (3)
            ## parameter is not this shape and stays refused (`ib_agg_param`).
            ## #1622: a `Slice(T)` / `[T]` parameter likewise arrives as the address of the caller's
            ## `{ptr, len}` pair; it is copied into a view object of its own and bound as a view local,
            ## so an index, `.len`, `for`, passing it on and returning it read it as any view.
            mut pvo : Option(IbVEl) = Option(IbVEl).None
            if not ast::param_is_array(pm) and pm.pmode != 3 { pvo = ib_view_ty_el(bp, a, pm.ts, pm.tl) }
            mut pc : Option(Construct) = Option(Construct).None
            match pvo {
              Some(pel) => { pc = ib_view_param(bp, a, pm, pel) }
              None => { if pm.pmode == 3 { pc = ib_rest_bind(bp, a, pm) } else { pc = ib_agg_param(bp, a, pm) } }
            }
            match pc { Some(c) => { why.c = c; return BuildOut.Refused }; None => {} }
          }
        }
        pp = pm.next
      }
      None => { break }
    }
  }
  out : BuildOut = ib_build_body(bp, a, p, f, d, has_ret, why)
  eb : IbB = deref(bp)
  if eb.vr_seen { viewed = true }
  out
}
## An `@abi(naked)` function: raw instructions alone, no parameter, no result (`ir::rawins`).
ib_build_naked := fn(p : IrProg, decls : ptr(rt::Vec), src : ptr(u8), d : Decl, di : usize, in out a : rt::Arena, in out why : BuildWhy) -> BuildOut {
  fnm := str_at((src + d.name_start), d.name_len)
  f := fn_new(a, fnm.ptr, fnm.len, false, Kty.KNone, Sgn.SgNone)
  mut bb : IbB = ib_b_new(f, p, src, decls, d, di, a)
  if not raw_naked_body(ptr(mut bb), a, d) { why.c = Construct.ECallBuiltin; return BuildOut.Refused }
  fid := prog_add(p, a, f)
  BuildOut.Built(fid)
}
## A fresh builder for the body of declaration `d` (index `di`) into function `f`.
ib_b_new := fn(f : ptr(mut IrFn), p : IrProg, src : ptr(u8), decls : ptr(rt::Vec), d : Decl, di : usize, in out a : rt::Arena) -> IbB {
  IbB(f = f, p = p, src = src, decls = decls, mod_s = d.mod_start, mod_n = d.mod_len,
      bnames = wb_new(a, 16), blens = wb_new(a, 16), bvregs = wb_new(a, 16),
      bagg = wb_new(a, 16), bmem = wb_new(a, 16), barr = wb_new(a, 16), bsd = wb_new(a, 16), bts = wb_new(a, 16), btn = wb_new(a, 16),
      taken = wb_new(a, 8), ptaken = wb_new(a, 8),
      lexit = wb_new(a, 8), lcont = wb_new(a, 8), lbroken = wb_new(a, 8),
      lkind = wb_new(a, 8), lres = wb_new(a, 8), lsd = wb_new(a, 8), lts = wb_new(a, 8), ltn = wb_new(a, 8),
      unch = false, term = false, failed = false, fail_c = Construct.CEmpty, fail_w = NyWhy.NwOutside,
      fail_s = u64(d.name_start), span0 = u64(d.name_start), rs = 0, rn = 0, di = di,
      gen = Option(ptr(IbGenSub)).None, syn = wb_new(a, 8), ct = wb_new(a, 8), ctl = wb_new(a, 8), inl = 0, vr_struct = false, vr_seen = false)
}
## The body of `d` into `f`, its parameters already bound in `bp`: the statements, the tail and the
## return, then `f` joins `p`. Shared by a plain function (`ib_build_one`) and a generic instance
## (`ib_build_inst`).
ib_build_body := fn(bp : ptr(mut IbB), in out a : rt::Arena, p : IrProg, f : ptr(mut IrFn), d : Decl, has_ret : bool, in out why : BuildWhy) -> BuildOut {
  has_tail := expr_present(d.value) and not lower_layout::ex_is_no_tail(d.value)
  if has_ret and not has_tail { ib_bs_tail(bp, a, d.body_stmts) } else { ib_bs(bp, a, d.body_stmts) }
  if not ib_b_failed(bp) and not ib_b_term(bp) {
    if has_tail {
      if has_ret { ib_ret_expr(bp, a, d.value) }
      if not has_ret {
        ## A function with no result whose body ends in an expression (`bump(p, by)`, a call of a void
        ## function): the expression is a statement, then the function returns. Building it as a VALUE
        ## refused a void call (no value to take), which left such a function to a legacy emitter that
        ## drops the call on wasm (#946).
        ib_bs_expr(bp, a, d.value)
        if not ib_b_failed(bp) and not ib_b_term(bp) { on := o_none(); i2 := e_ret(f, a, on) }
      }
    } else {
      ## A body that neither returns nor yields its declared result on every path is not one the builder
      ## understands (sema accepted it, so a form is missing here): refused, never given a made-up exit.
      if has_ret { ib_refuse(bp, Construct.SReturn, NyWhy.NwOutside, Option(u64).None) } else { on2 := o_none(); i3 := e_ret(f, a, on2) }
    }
  }
  ## A body of type `Never` that the builder sees coming back: refused, never given an exit of its own.
  if decl_never(ib_b_decls(bp), ib_b_src(bp), d) and fn_returns(f) { ib_refuse(bp, Construct.SReturn, NyWhy.NwOutside, Option(u64).None) }
  if rawins::raw_beside_fn(f) { ib_refuse(bp, Construct.ECallBuiltin, NyWhy.NwOutside, Option(u64).None) }
  fb : IbB = deref(bp)
  if fb.failed { why.c = fb.fail_c; why.w = fb.fail_w; why.span = fb.fail_s; return BuildOut.Refused }
  fid := prog_add(p, a, f)
  BuildOut.Built(fid)
}

## ── generic instances (#1994, docs/ir.md §7.2 slice 6 for x86) ──
##
## Build the INSTANCE `ii` of generic function `gi` at the written type arguments `t` (mono's `Inst`,
## whose list index is sema's `InstId`, docs/ir-slice-1.md §8.3). The body is the generic's own tree,
## not a copy: every value type in it is sema's record for that node in the instance's context, which
## sema wrote when it re-checked the body with the type parameters bound (§8.3, e2), so the record
## context is entered for the build and left after it. A node sema left untyped there is a sema gap,
## counted and never defaulted (D6). The type parameters are erased: they take no IR parameter, as
## the legacy caller passes none (Comptime §3.4).
##
## Slices 1 and 2 build an instance only when nothing in it needs a type spelling read under the
## substitution beyond the signature:
## - it has one, two or three type parameters (slice 2 took two and three once sema bound each to its
##   own argument, #2005; four or more are refused before this, `gen_tparam_count_supported`);
## - every written type argument is a kernel scalar or a pointer spelled by its built-in name
##   (`ib_name_ks`), not a brand or an alias (`CInstTArg`): such a name means the same in
##   every module, so the instance's module reads it as the caller wrote it. Slice 3 also takes the
##   name of a non-generic struct or enum, resolved from the module that wrote it (`ib_targ_agg`);
## - each value parameter and the result is spelled either exactly as a type parameter (the written
##   argument) or with no type parameter in it, by value, a kernel scalar (`CInstSig`);
##   since slice 3, one spelled exactly as a type parameter at a struct or enum argument is that
##   aggregate, in a plain function's convention (`ib_inst_agg_arg`);
## - the body spells no type parameter and holds no construct that carries a type spelling the
##   builder would have to substitute: a lambda, a comptime field or a comptime statement
##   (`CInstSpell`, `ib_inst_spells`).
pub build_inst := fn(p : IrProg, decls : ptr(rt::Vec), src : ptr(u8), gi : usize, ii : usize, t : IrTArgs, in out a : rt::Arena, in out why : BuildWhy) -> BuildOut {
  d : Decl = deref(ib_decl_ptr(decls, gi))
  was_on := lower_layout::type_ref_mod_on()
  was_s := lower_layout::type_ref_mod_s()
  was_l := lower_layout::type_ref_mod_l()
  lower_layout::set_type_ref_module(d.mod_start, d.mod_len, lower::root_mod_s(), lower::root_mod_l())
  rec_enter_inst(InstId(ii))
  ## A `Slice(T)` parameter, and the view another generic returns, is a view (slice 26); a body that needs one as
  ## the library's struct, its two words, is built with both taken as that struct, so no form the struct takes is
  ## left to the legacy emitter.
  mut viewed := false
  mut out : BuildOut = ib_build_inst(p, decls, src, gi, t, false, viewed, a, why)
  match out {
    Refused => { if viewed { out = ib_build_inst(p, decls, src, gi, t, true, viewed, a, why) } }
    Built(f) => {}
  }
  rec_leave()
  if was_on { lower_layout::set_type_ref_module(was_s, was_l, lower::root_mod_s(), lower::root_mod_l()) } else { lower_layout::clear_type_ref_module() }
  out
}
## The instance, its `Slice(T)` parameters and the views it receives from generics taken as the library's struct when
## `as_struct`, else as views; `viewed` answers whether one was taken as a view.
ib_build_inst := fn(p : IrProg, decls : ptr(rt::Vec), src : ptr(u8), gi : usize, t : IrTArgs, as_struct : bool, in out viewed : bool, in out a : rt::Arena, in out why : BuildWhy) -> BuildOut {
  d : Decl = deref(ib_decl_ptr(decls, gi))
  why.span = u64(d.name_start)
  why.w = NyWhy.NwOutside
  why.c = Construct.CGeneric
  if not d.is_fn or not d.is_generic or d.kind != lower_layout::DECL_KIND_FN or d.name_len == 0 { return BuildOut.Refused }
  if lower::extern_symbol(src, d.name_start, d.name_len).n != 0 { why.c = Construct.CBodyless; return BuildOut.Refused }
  tp : IbTps = ib_tps(decls, src, gi, a)
  ntp := tp.n
  why.c = Construct.CInstTArg
  if ntp == 0 or not lower_layout::gen_tparam_count_supported(i64(ntp)) { return BuildOut.Refused }
  i1 := tp.i1
  i2 := tp.i2
  i3 := tp.i3
  if not ib_inst_targ_ok(decls, src, t.ts, t.tl) { return BuildOut.Refused }
  if ntp >= 2 and not ib_inst_targ_ok(decls, src, t.ts2, t.tl2) { return BuildOut.Refused }
  if ntp >= 3 and not ib_inst_targ_ok(decls, src, t.ts3, t.tl3) { return BuildOut.Refused }
  g := ib_gen_names(src, d, i1, i2, i3, t)
  why.c = Construct.CInstSpell
  if ib_inst_spells_stmts(src, g, d.body_stmts) or (expr_present(d.value) and ib_inst_spells(src, g, d.value)) { return BuildOut.Refused }
  why.c = Construct.CInstSig
  mut has_ret := false
  mut rk := IbKS(ty = Kty.KNone, sg = Sgn.SgNone)
  ## Slice 3: a result spelled exactly as a type parameter whose argument is a struct or enum is
  ## returned in the result registers, as a plain function's aggregate result (`ib_build_one`).
  mut rwords : usize = 0
  mut rsp := IbSpan(s = 0, n = 0)
  mut view_ret := false
  mut sig_fc := false
  if d.ret_tl != 0 and not decl_never(decls, src, d) {
    rso : Option(IbInstTy) = ib_inst_ty(decls, src, g, d.ret_ts, d.ret_tl)
    match rso {
      Some(rt0) => { rk = rt0.k; has_ret = true }
      None => {
        rao : Option(IbSpan) = ib_inst_ret_arg(decls, src, g, d, a)
        ## A pointer is one word whatever it points at (`ib_gen_ks` answers the caller the same).
        if ib_spells_ptr(src, d.ret_ts, d.ret_tl) {
          has_ret = true
          rk = IbKS(ty = Kty.KPtr, sg = Sgn.SgNone)
        } else { match rao {
          Some(ra) => {
            rr : IbAggRet = ib_agg_ret(decls, src, ra.s, ra.n, a, sig_fc)
            ## Slice 26: a view whose elements are structs or views is its pair too (`ib_build_one`).
            match rr { ArWords(w) => { rwords = w }; ArNo(c) => { view_ret = ib_spells_view(src, ra.s, ra.n); if not view_ret { return BuildOut.Refused }; rwords = 2 } }
            rsp = ra
            has_ret = true
            rk = IbKS(ty = Kty.KPtr, sg = Sgn.SgNone)
          }
          None => { return BuildOut.Refused }
        } }
      }
    }
  }
  fnm := str_at((src + d.name_start), d.name_len)
  f := fn_new(a, fnm.ptr, fnm.len, has_ret, rk.ty, rk.sg)
  if rwords > 0 { fn_set_ret_words(f, rwords) }
  if sig_fc { fn_set_folded_comp(f) }
  mut bb : IbB = ib_b_new(f, p, src, decls, d, gi, a)
  if rwords > 0 { bb.rs = rsp.s; bb.rn = rsp.n }
  bb.vr_struct = as_struct
  bb.gen = Option(ptr(IbGenSub)).Some(ptr(g))
  bp := ptr(mut bb)
  if view_ret {
    vto : Option(IbVEl) = ib_inst_ret_view_el(bp, a, rsp.s, rsp.n)
    match vto { Some(vt) => { ib_mark_view(bp, vt) }; None => { return BuildOut.Refused } }
  }
  ib_scan_stmts(bp, a, d.body_stmts)
  ib_scan_opt(bp, a, d.value)
  mut pp := d.params_head
  mut k : usize = 0
  loop {
    match pp {
      Some(pq) => {
        pm := deref(param_p(pq))
        if k != i1 and k != i2 and k != i3 {
          ## A fixed array (`ast::param_is_array`), whose `ts`/`tl` spell only its element and would read as
          ## a scalar here, and a slice-variadic are outside the instances built so far. An `out` / `in out`
          ## parameter takes a plain function's convention, at the type the instance gives it.
          if pm.pmode != 0 and not ast::param_by_place(pm) or ast::param_is_array(pm) { return BuildOut.Refused }
          pto : Option(IbInstTy) = ib_inst_ty(decls, src, g, pm.ts, pm.tl)
          match pto {
            Some(pt) => {
              if pm.pmode != 0 {
                ## The caller's place by its address (`ib_build_one`, #1962).
                if ib_is_taken(bp, pm.ns, pm.nl) { why.c = Construct.CSigParamTaken; return BuildOut.Refused }
                rv := new_param(f, a, Kty.KPtr, Sgn.SgNone)
                ib_bind_mem_ref(bp, a, pm.ns, pm.nl, rv, pm.ns)
                fn_set_place_scalar(f)
                k = k + 1
                pp = pm.next
                continue
              }
              ## A pointer is bound at the pointee the instance reads (`ib_sp`), so `deref` finds it.
              mut bs := IbSpan(s = pt.s, n = pt.n)
              if ib_spells_ptr(src, pm.ts, pm.tl) {
                psp : Option(IbSpan) = ib_sp(bp, a, pm.ts, pm.tl)
                match psp { Some(ps0) => { bs = ps0 }; None => { return BuildOut.Refused } }
              }
              pv := new_param(f, a, pt.k.ty, pt.k.sg)
              if ib_is_taken(bp, pm.ns, pm.nl) {
                if not ib_ks_cell(pt.k) { why.c = Construct.EAddrOf; return BuildOut.Refused }
                ib_mem_local(bp, a, pm.ns, pm.nl, pm.ns, pv)
              } else {
                ib_bind_typed(bp, a, pm.ns, pm.nl, pv, bs.s, bs.n)
              }
            }
            None => {
              ## Slice 3: a parameter spelled exactly as a type parameter whose argument is a struct or
              ## enum arrives as the address of a caller-owned copy, as a plain function's aggregate
              ## parameter does (`ib_agg_param`), bound at the written argument.
              pao : Option(IbSpan) = ib_inst_agg_arg(decls, src, g, d.mod_start, d.mod_len, pm.ts, pm.tl, a)
              match pao {
                Some(pa) => {
                  if pm.pmode != 0 and ib_inst_view_legacy(bp, a, d, pa) { why.c = Construct.ECallArgMode; return BuildOut.Refused }
                  mut ps : Param = pm
                  ps.ts = pa.s
                  ps.tl = pa.n
                  ## Slice 20: at `str` it is the view a plain function's `str` parameter is, and slice 26: so is
                  ## a `Slice(T)`. One whose address is taken, or the caller's own place, stays the pair's struct.
                  mut pvo : Option(IbVEl) = Option(IbVEl).None
                  if ib_targ_str(decls, src, pa.s, pa.n) { pvo = Option(IbVEl).Some(ib_str_el()) }
                  else if pm.pmode == 0 and not as_struct and not ib_is_taken(bp, pm.ns, pm.nl) {
                    pvo = ib_view_ty_el(bp, a, pa.s, pa.n)
                    match pvo { Some(vel) => { viewed = true }; None => {} }
                  }
                  mut pco : Option(Construct) = Option(Construct).None
                  match pvo { Some(pel) => { pco = ib_view_param(bp, a, ps, pel) }; None => { pco = ib_agg_param(bp, a, ps) } }
                  match pco { Some(pc) => { why.c = pc; return BuildOut.Refused }; None => {} }
                }
                None => {
                  ## Slice 5: a parameter whose spelling names no type parameter is the same in every
                  ## instance, so a struct or enum one arrives as a plain function's aggregate parameter
                  ## does (`ib_agg_param`, resolved in the generic's module, where it is written). Every
                  ## member of a generic overload set in the corpus takes one: the value parameters are
                  ## what tells the members apart (#472). A fixed array (`ast::param_is_array`, whose
                  ## spelling is only its element) and anything spelling a type parameter stay refused.
                  ## A view (`str`, `[]T`) arrives as a plain function's view parameter does (`ib_view_param`).
                  if ast::param_is_array(pm) or ib_names_tparam(src, g, pm.ts, pm.tl) { return BuildOut.Refused }
                  pvw : Option(IbVEl) = ib_view_type_elem(decls, src, a, pm.ts, pm.tl)
                  mut pno : Option(Construct) = Option(Construct).None
                  match pvw { Some(vw) => { pno = ib_view_param(bp, a, pm, vw) }; None => { pno = ib_agg_param(bp, a, pm) } }
                  match pno { Some(pc) => { why.c = pc; return BuildOut.Refused }; None => {} }
                }
              }
            }
          }
        }
        k = k + 1
        pp = pm.next
      }
      None => { break }
    }
  }
  out : BuildOut = ib_build_body(bp, a, p, f, d, has_ret, why)
  eb : IbB = deref(bp)
  if eb.vr_seen { viewed = true }
  out
}
## Whether the type spelling `[s, s+n)` is a pointer's.
ib_spells_ptr := fn(src : ptr(u8), s : usize, n : usize) -> bool {
  bn := lower_layout::base_type_name(src, s, n)
  bn.n == 3 and str_at((src + bn.s), 3) == "ptr"
}
## Whether the written type argument `[s, s+n)` is one the builder takes: a kernel scalar or a pointer by
## its built-in name (slice 1), or the name of a struct or enum (slice 3, `ib_targ_agg`).
ib_inst_targ_ok := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize) -> bool {
  if n == 0 { return false }
  ko : Option(IbKS) = ib_name_ks(src, s, n)
  match ko { Some(k) => { true }; None => { ib_targ_agg(decls, src, s, n) or ib_targ_app(decls, src, s, n) or ib_targ_str(decls, src, s, n) } }
}
## Slice 3: whether the written type argument `[s, s+n)` is a bare, possibly qualified, name (no type
## application, array, tuple or view) of a non-generic struct or enum. The declaration is resolved from the
## module that wrote the span (`lower_layout::type_naming_at`, #1734), not the generic's, so the instance
## reads the type the caller named. A brand and an alias of a scalar are not one.
ib_targ_agg := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize) -> bool {
  mut i : usize = 0
  while i < n {
    if not lower_layout::ll_ident_byte(src, s + i) and str_at((src + s + i), 1) != ":" { return false }
    i = i + 1
  }
  sdi := lower_layout::struct_decl_of(decls, src, s, n)
  if sdi >= 0 {
    sd : Decl = deref(ib_decl_ptr(decls, usize(sdi)))
    return not sd.is_generic
  }
  edi := lower_layout::enum_decl_of(decls, src, s, n)
  if edi >= 0 {
    ed : Decl = deref(ib_decl_ptr(decls, usize(edi)))
    return not ed.is_generic
  }
  false
}
## Does the instance of `d` with an `out` / `in out` parameter of the type argument `t` stay with the legacy emitter? It
## does for a view whose caller gives the address of the elements where the instance built here would read a pair
## (#2519), and for every view of scalars, whose legacy caller gives either.
ib_inst_view_legacy := fn(bp : ptr(mut IbB), in out a : rt::Arena, d : Decl, t : IbSpan) -> bool {
  vo : Option(IbVEl) = ib_view_ty_el(bp, a, t.s, t.n)
  match vo {
    Some(v) => { not ib_vel_by_ref(ib_b_src(bp), v) or ib_wants_elems(bp, a, d, t.s, t.n) }
    None => { false }
  }
}
## Is the type argument `t` a view?
ib_names_pair := fn(bp : ptr(mut IbB), in out a : rt::Arena, t : IbSpan) -> bool {
  vo : Option(IbVEl) = ib_view_ty_el(bp, a, t.s, t.n)
  match vo { Some(v) => { true }; None => { false } }
}
## Slice 20: whether the written type argument `[s, s+n)` is the built-in `str`: a `{ptr, len}` pair of two
## words, with the same layout and the same convention on both sides of a call to legacy code.
ib_targ_str := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize) -> bool {
  ib_spells_str(src, s, n) and lower_layout::struct_decl_of(decls, src, s, n) < 0 and lower_layout::enum_decl_of(decls, src, s, n) < 0
}
## Slice 10: whether the written type argument `[s, s+n)` applies a generic struct or enum to types that
## mean the same in every module (`Handle(u8)`): the base and every argument are the only type of their
## name, or a built-in scalar, or such an application again. An enum stays out that holds a
## narrow view (#2358): its instances are emitted by the legacy path.
ib_targ_app := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize) -> bool {
  bn := lower_layout::base_type_name(src, s, n)
  if bn.n == 0 or bn.n >= n or not ib_type_name_unique(decls, src, bn.s, bn.n) { return false }
  mut di := lower_layout::enum_decl_of(decls, src, bn.s, bn.n)
  if di < 0 { di = lower_layout::struct_decl_of(decls, src, bn.s, bn.n) }
  if di < 0 { return false }
  d : Decl = deref(ib_decl_ptr(decls, usize(di)))
  if not d.is_generic or enum_holds_narrow_view(decls, src, s, n, 0) { return false }
  mut k : usize = 0
  loop {
    x := lower_layout::typearg_at(src, bn.s, bn.n, k)
    if x.n == 0 { break }
    if not ib_targ_everywhere(decls, src, x.s, x.n) { return false }
    k = k + 1
  }
  k > 0
}
## Whether the type argument `[s, s+n)` is a type that means the same in every module: a pointer does when
## its pointee does.
ib_targ_everywhere := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize) -> bool {
  if ib_targ_scalar(src, s, n) or ib_targ_str(decls, src, s, n) { return true }
  if ib_targ_agg(decls, src, s, n) { return ib_type_name_unique(decls, src, s, n) }
  if ib_spells_ptr(src, s, n) {
    ps := lower_layout::ptr_target_pointee_s(src, s, n)
    pn := lower_layout::ptr_target_pointee_n(src, s, n)
    return pn != 0 and ib_targ_everywhere(decls, src, ps, pn)
  }
  ib_targ_app(decls, src, s, n)
}
## Slice 3: the written argument an instance's signature spelling `[s0, s0+n0)` stands for, when the
## spelling is exactly one of `g`'s type parameters and that argument is a struct or enum name
## (`ib_targ_agg`). `None` for any other spelling but the one below: those stay with `ib_inst_ty`.
##
## Slice 4 (#1994): or the spelling the type takes when it applies a generic enum or struct to `g`'s type
## parameters (`Option(T)`, `Result(T, E)`, `Handle(T)`), each replaced by its written argument. The text exists nowhere in the
## source, so it is written into the IB_SYN arena (`ib_syn_strbuf`) and answered as a span rebased on `src`
## (`unchecked (addr - src)`, which every reader wraps back with `src + s`), as `parser::synth_hof_name`
## writes a synthesized name; the layout then reads it as it reads a written `Option(u64)`. It is answered
## only when
## - every type parameter it names is bound to a built-in scalar name, not a pointer
##   (`ib_targ_scalar`): such a name means the same in every module, as slice 1 says of its arguments;
##   or to a non-generic struct or enum (`ib_targ_agg`) that is the only type of its name among the
##   declarations, which means the same in every module too;
## - the base names a generic enum or struct, the only enum and the only type of that name among the declarations
##   (`ib_type_name_unique`), so every module that resolves it, a selector's included, reaches the same
##   declaration; and the whole spelling resolves alike from the published module and from module
##   `[ms, ms+ml)`, where the generic writes it (`lower_layout::type_span_resolves_alike`, the call side's
##   check).
## A niche-folded `Option(ptr(T))` (Types §6.2) is one: its one-word layout is a plain function's (`ib_folded_shape`).
## `None` otherwise, and the instance or the call stays refused.
ib_inst_agg_arg := fn(decls : ptr(rt::Vec), src : ptr(u8), g : IbGenSub, ms : usize, ml : usize, s0 : usize, n0 : usize, in out a : rt::Arena) -> Option(IbSpan) {
  wo : Option(IbSpan) = ib_tparam_arg(src, g, s0, n0)
  match wo {
    Some(w) => {
      if ib_targ_agg(decls, src, w.s, w.n) or ib_targ_app(decls, src, w.s, w.n) or ib_targ_str(decls, src, w.s, w.n) { return wo }
      return Option(IbSpan).None
    }
    None => {}
  }
  ## A signature's span may stop at the base name; its `(…)` follows in the source.
  full : IbSpan = ib_type_span_full(src, s0, n0)
  s := full.s
  n := full.n
  if not ib_names_tparam(src, g, s, n) { return Option(IbSpan).None }
  bn := lower_layout::base_type_name(src, s, n)
  if bn.n == n or ib_names_tparam(src, g, bn.s, bn.n) { return Option(IbSpan).None }
  w : IbSpan = ib_syn_spelling(decls, src, g, s, n, a)?
  wbn := lower_layout::base_type_name(src, w.s, w.n)
  if not ib_type_name_unique(decls, src, wbn.s, wbn.n) { return Option(IbSpan).None }
  mut gdi := lower_layout::enum_decl_of(decls, src, wbn.s, wbn.n)
  if gdi < 0 { gdi = lower_layout::struct_decl_of(decls, src, wbn.s, wbn.n) }
  if gdi < 0 { return Option(IbSpan).None }
  ed : Decl = deref(ib_decl_ptr(decls, usize(gdi)))
  if not ed.is_generic or ed.kind != lower_layout::DECL_KIND_ENUM and ed.kind != lower_layout::DECL_KIND_STRUCT { return Option(IbSpan).None }
  ## `Slice(T)` at a narrow element: the instance is emitted by the legacy path, which steps its view by
  ## the word, and this side by the element (`view_is_narrow`).
  if view_is_narrow(src, w.s, w.n) or enum_holds_narrow_view(decls, src, w.s, w.n, 0) { return Option(IbSpan).None }
  if not lower_layout::type_span_resolves_alike(decls, src, w.s, w.n, ms, ml, 4) { return Option(IbSpan).None }
  Option(IbSpan).Some(w)
}
## The struct or enum instance `g` of generic `d` returns: `ib_inst_agg_arg`'s answer, or `d`'s result as
## written when it names no type parameter and means the same in every module (`Result(usize, AllocError)`).
ib_inst_ret_arg := fn(decls : ptr(rt::Vec), src : ptr(u8), g : IbGenSub, d : Decl, in out a : rt::Arena) -> Option(IbSpan) {
  full : IbSpan = ib_type_span_full(src, d.ret_ts, d.ret_tl)
  if ib_names_tparam(src, g, full.s, full.n) { return ib_inst_agg_arg(decls, src, g, d.mod_start, d.mod_len, d.ret_ts, d.ret_tl, a) }
  if ib_targ_scalar(src, full.s, full.n) or not ib_targ_everywhere(decls, src, full.s, full.n) { return Option(IbSpan).None }
  Option(IbSpan).Some(full)
}
## The spelling `[s, s+n)` with each type parameter of `g` in it replaced by its written argument, in the
## IB_SYN arena, as a span rebased on `src`. `None` when an argument it names is neither a built-in scalar
## name (`ib_targ_scalar`) nor a non-generic struct or enum that is the only type of its name.
ib_syn_spelling := fn(decls : ptr(rt::Vec), src : ptr(u8), g : IbGenSub, s : usize, n : usize, in out a : rt::Arena) -> Option(IbSpan) {
  mut maxw : usize = g.t.tl
  if g.t.tl2 > maxw { maxw = g.t.tl2 }
  if g.t.tl3 > maxw { maxw = g.t.tl3 }
  ## Two leading spaces: a reader looking left of the span for a `::` qualifier (`type_path_head` reads
  ## the two bytes before it) then reads them, not a neighbouring buffer's bytes nor, for the arena's
  ## first buffer, the unmapped byte below it. `sb_byte` keeps 8 bytes of slack past the last one.
  mut sb := ib_syn_strbuf(a, 2 + n * (maxw + 1) + 8)
  k0 := rt::push_str(sb, "  ")
  mut wn : usize = 0
  mut i : usize = 0
  while i < n {
    starts := lower_layout::ll_ident_byte(src, s + i) and (i == 0 or not lower_layout::ll_ident_byte(src, s + i - 1))
    if starts {
      mut j : usize = i
      while j < n and lower_layout::ll_ident_byte(src, s + j) { j = j + 1 }
      po : Option(IbSpan) = ib_tparam_arg(src, g, s + i, j - i)
      match po {
        Some(pw) => {
          if not ib_targ_everywhere(decls, src, pw.s, pw.n) { return Option(IbSpan).None }
          wn = wn + ib_push_bare(sb, src, pw.s, pw.n)
        }
        None => {
          k2 := rt::push_str(sb, str_at((src + s + i), j - i))
          wn = wn + (j - i)
        }
      }
      i = j
    } else {
      k3 := rt::push_str(sb, str_at((src + s + i), 1))
      wn = wn + 1
      i = i + 1
    }
  }
  ## unchecked-ok: the synthesized spelling's address read as an integer to rebase it on `src`.
  wabs := unchecked bitcast(usize, rt::strbuf_base(sb))
  wabs1 := wabs + 2
  ## unchecked-ok: `src` read as an integer, the base the synthesized spelling is rebased on.
  sabs := unchecked bitcast(usize, src)
  ## unchecked-ok: #1994 — modular difference of two addresses into the process-lifetime IB_SYN arena, as `parser::synth_hof_name` rebases its name; every consumer wraps it back with `src + s`.
  ws := unchecked (wabs1 - sabs)
  Option(IbSpan).Some(IbSpan(s = ws, n = wn))
}
## Slice 4: the arena the synthesized spellings live in, for the rest of the process. A caller's arena will
## not do: a selector asks for an instance's result spelling through a copy of its arena (`lower::isel`'s
## `sx_call`, `mut ca := a`) and goes on allocating from the original, which would write over the text
## while the declaration still points at it. Mapped on first use (`rt::arena_init`; the pages are
## touched only as they fill), and an overflow traps (`rt::bump`), never overruns.
mut IB_SYN_ON : bool = false
mut IB_SYN_BASE : usize = 0
mut IB_SYN_OFF : usize = 0
IB_SYN_CAP : usize = 67108864
## Append the type `[s, s+n)` with each name's `::` qualifier left out, and answer the bytes written. A
## qualifier is read from the module that wrote it (`io::IoError` in `std::os`), and the synthesized spelling
## is read from another. Every name in it is the only type of that name (`ib_targ_everywhere`), so the bare
## one is the same type.
ib_push_bare := fn(in out sb : rt::StrBuf, src : ptr(u8), s : usize, n : usize) -> usize {
  mut wn : usize = 0
  mut i : usize = 0
  while i < n {
    mut j := i
    while j < n and lower_layout::ll_ident_byte(src, s + j) { j = j + 1 }
    if j > i and j + 1 < n and str_at((src + s + j), 2) == "::" { i = j + 2; continue }
    if j == i { j = i + 1 }
    k := rt::push_str(sb, str_at((src + s + i), j - i))
    wn = wn + (j - i)
    i = j
  }
  wn
}
ib_syn_strbuf := fn(a : rt::Arena, cap : usize) -> rt::StrBuf {
  ## `a` is only the shape `arena_init` fills; nothing is reserved from it.
  mut sa := a
  if IB_SYN_ON {
    ## unchecked-ok: the base address `arena_init` mapped, kept as a word between calls.
    sa.base = unchecked bitcast(ptr(mut u8), IB_SYN_BASE)
    sa.off = IB_SYN_OFF
    sa.cap = IB_SYN_CAP
  } else {
    rt::arena_init(sa, IB_SYN_CAP)
    ## unchecked-ok: the mapped base kept as a word, read back as a pointer above.
    IB_SYN_BASE = unchecked bitcast(usize, sa.base)
    IB_SYN_ON = true
  }
  sb := rt::strbuf(sa, cap)
  IB_SYN_OFF = sa.off
  sb
}
## Slice 4: whether the written type argument `[s, s+n)` is a built-in integer, float or `bool` name, and
## not a pointer, so it can stand in a synthesized spelling read from any module. It asks sema's one table
## of scalar names (`sema_vty_scalar`, the table `ib_name_ks` reads) for the class, as it
## does: a call answering `Option(IbKS)` keeps a function off x86_64's selector.
ib_targ_scalar := fn(src : ptr(u8), s : usize, n : usize) -> bool {
  t : VTy = sema::sema_vty_scalar(src, s, n)
  c : VCls = t.cls
  match c { VcInt | VcBool | VcFloat => { true }; VcAbsent | VcUnknown | VcLit | VcPtr | VcAgg => { false } }
}
## Slice 4: whether the bare type name `[s, s+n)` (its last `::` segment) is declared exactly once among
## `decls`, as a struct or as an enum.
ib_type_name_unique := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize) -> bool { ib_type_name_count(decls, src, s, n) == 1 }
## How many structs and enums among `decls` are declared as `[s, s+n)`'s last `::` segment.
ib_type_name_count := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize) -> usize {
  mut ts := s
  mut tn := n
  mut i : usize = 0
  while i + 1 < n {
    if str_at((src + s + i), 2) == "::" { ts = s + i + 2; tn = n - i - 2 }
    i = i + 1
  }
  cnt := rt::vec_len(deref(decls))
  mut hits : usize = 0
  th := lower_layout::lni_hash(src, ts, tn)
  mut jc := lower_layout::lni_lo(decls, cnt, th)
  jce := lower_layout::lni_hi(decls, cnt, th)
  while jc < jce {
    k := lower_layout::lni_at(decls, cnt, jc)
    d : Decl = deref(ib_decl_ptr(decls, k))
    if d.name_len == tn and streq(src, d.name_start, d.name_len, ts, tn) {
      if d.kind == lower_layout::DECL_KIND_ENUM or d.kind == lower_layout::DECL_KIND_STRUCT { hits = hits + 1 }
    }
    jc = jc + 1
  }
  hits
}
## Slice 3: generic declaration `gi` as its instance at `t` presents its result to a target's selector: a
## result spelled exactly as a type parameter whose argument is a struct or enum (`ib_inst_agg_arg`) is
## answered at that written argument, so the result convention (the register count, legacy's hidden
## result pointer) is decided for the type the instance returns. Every other field is `gi`'s own.
pub inst_sig_decl := fn(decls : ptr(rt::Vec), src : ptr(u8), gi : usize, t : IrTArgs, in out a : rt::Arena) -> Decl {
  mut d : Decl = deref(ib_decl_ptr(decls, gi))
  if d.ret_tl == 0 { return d }
  tp : IbTps = ib_tps(decls, src, gi, a)
  g := ib_gen_names(src, d, tp.i1, tp.i2, tp.i3, t)
  rao : Option(IbSpan) = ib_inst_agg_arg(decls, src, g, d.mod_start, d.mod_len, d.ret_ts, d.ret_tl, a)
  match rao { Some(ra) => { d.ret_ts = ra.s; d.ret_tl = ra.n }; None => {} }
  d
}
## Slice 10: the result type of a call of generic `gi` that writes every type argument, with those arguments
## put in (`allocate(u8, …)` answers `Result(Handle(u8), AllocError)`), for mono's collector: a receiver of
## that type then names the same instance the builder's call does. `None` when the call leaves an argument
## out or the result does not mean the same in every module (`ib_inst_agg_arg`).
pub call_ret_spelled := fn(decls : ptr(rt::Vec), src : ptr(u8), gi : usize, na : usize, ah : Option(ptr(mut Arg)), in out a : rt::Arena) -> Option(lower_ctx::CSpan) {
  d : Decl = deref(ib_decl_ptr(decls, gi))
  if not d.is_generic or d.ret_tl == 0 or na != d.arity { return Option(lower_ctx::CSpan).None }
  ntp := lower::tparam_count(decls, i64(gi), src, a)
  if ntp == 0 or ntp > 3 { return Option(lower_ctx::CSpan).None }
  g : IbGenSub = ib_written_inst(decls, src, gi, ah, a)
  if g.t.tl == 0 { return Option(lower_ctx::CSpan).None }
  rao : Option(IbSpan) = ib_inst_agg_arg(decls, src, g, d.mod_start, d.mod_len, d.ret_ts, d.ret_tl, a)
  match rao {
    Some(ra) => { Option(lower_ctx::CSpan).Some(lower_ctx::CSpan(s = ra.s, n = ra.n)) }
    None => { Option(lower_ctx::CSpan).None }
  }
}
## The written argument of the type parameter of `g` the spelling `[s, s+n)` is exactly, if it is one.
ib_tparam_arg := fn(src : ptr(u8), g : IbGenSub, s : usize, n : usize) -> Option(IbSpan) {
  if g.nl != 0 and streq(src, s, n, g.ns, g.nl) { return Option(IbSpan).Some(IbSpan(s = g.t.ts, n = g.t.tl)) }
  if g.nl2 != 0 and streq(src, s, n, g.ns2, g.nl2) { return Option(IbSpan).Some(IbSpan(s = g.t.ts2, n = g.t.tl2)) }
  if g.nl3 != 0 and streq(src, s, n, g.ns3, g.nl3) { return Option(IbSpan).Some(IbSpan(s = g.t.ts3, n = g.t.tl3)) }
  Option(IbSpan).None
}
## A signature type of an instance: its kernel type and the spelling the parameter is bound with.
IbInstTy := struct { k : IbKS, s : usize, n : usize }
## The signature spelling `[s, s+n)` of generic `d` in the instance `g`: exactly a type parameter is
## its written argument; a spelling with no type parameter in it is itself; any other spelling
## (`ptr(T)`, `Option(T)`) is outside slice 1. `None` also for a non-scalar. The call side's
## twin is `ib_gen_ks`, which also passes `ptr(T)` (a pointer whatever its pointee) and a spelling from
## another module: inside the instance a `ptr(T)` binding would carry an unsubstituted pointee spelling,
## and the body is built in the generic's own module, so slice 1 is stricter here by design.
ib_inst_ty := fn(decls : ptr(rt::Vec), src : ptr(u8), g : IbGenSub, s : usize, n : usize) -> Option(IbInstTy) {
  mut ws := s
  mut wn := n
  wo : Option(IbSpan) = ib_tparam_arg(src, g, s, n)
  match wo {
    Some(w) => { ws = w.s; wn = w.n }
    None => { if ib_names_tparam(src, g, s, n) { return Option(IbInstTy).None } }
  }
  ko : Option(IbKS) = ib_type_ks(decls, src, ws, wn)
  match ko {
    Some(k) => { Option(IbInstTy).Some(IbInstTy(k = k, s = ws, n = wn)) }
    None => { Option(IbInstTy).None }
  }
}
## Whether the spelling `[s, s+n)` names one of `g`'s type parameters as a whole identifier.
ib_names_tparam := fn(src : ptr(u8), g : IbGenSub, s : usize, n : usize) -> bool {
  ib_span_names(src, s, n, g.ns, g.nl) or ib_span_names(src, s, n, g.ns2, g.nl2) or ib_span_names(src, s, n, g.ns3, g.nl3)
}
## Whether the statements spell a type parameter of `g`, or hold a construct whose type spelling the
## builder would have to substitute (see `build_inst`). The walk visits every statement and expression
## variant, so a new one is a check error here.
ib_inst_spells_stmts := fn(src : ptr(u8), g : IbGenSub, head : Option(ptr(mut Stmt))) -> bool {
  mut h : Option(ptr(mut Stmt)) = head
  loop {
    match h {
      Some(hq) => {
        if ib_inst_spells_stmt(src, g, hq) { return true }
        h = stmt_next(hq)
      }
      None => { break }
    }
  }
  false
}
ib_inst_spells_opt := fn(src : ptr(u8), g : IbGenSub, e : ptr(Expr)) -> bool { expr_present(e) and ib_inst_spells(src, g, e) }
ib_inst_spells_stmt := fn(src : ptr(u8), g : IbGenSub, h : ptr(mut Stmt)) -> bool {
  st := deref(stmt_p(Stmt, h))
  match st {
    Stmt::Assign(ns, nl, v, nx) => {
      lt := ast::local_type_span(src, ns, nl)
      if lt.n != 0 and ib_names_tparam(src, g, lt.s, lt.n) { return true }
      ib_inst_spells(src, g, v)
    }
    Stmt::While(c, b, nx) => { ib_inst_spells(src, g, c) or ib_inst_spells_stmts(src, g, b) }
    Stmt::FieldAssign(bns, bnl, fns, fnl, fv, nx) => { ib_inst_spells(src, g, fv) }
    Stmt::Return(rv, nx) => { ib_inst_spells_opt(src, g, rv) }
    Stmt::If(c, th, el, nx) => { ib_inst_spells(src, g, c) or ib_inst_spells_stmts(src, g, th) or ib_inst_spells_stmts(src, g, el) }
    Stmt::For(fns, fnl, lo, hi, b, nx) => { ib_inst_spells(src, g, lo) or ib_inst_spells_opt(src, g, hi) or ib_inst_spells_stmts(src, g, b) }
    Stmt::DerefAssign(dp, v, nx) => { ib_inst_spells(src, g, dp) or ib_inst_spells(src, g, v) }
    Stmt::FieldPathAssign(pl, pv, nx) => { ib_inst_spells(src, g, pl) or ib_inst_spells(src, g, pv) }
    Stmt::Loop(b, nx) => { ib_inst_spells_stmts(src, g, b) }
    Stmt::Break(bv, bd, nx) => { ib_inst_spells_opt(src, g, bv) }
    Stmt::Continue(cd, nx) => { false }
    Stmt::ExprStmt(e, nx) => { ib_inst_spells(src, g, e) }
    Stmt::Unchecked(b, nx) => { ib_inst_spells_stmts(src, g, b) }
    Stmt::IndexAssign(ib, ix, iv, nx) => { ib_inst_spells(src, g, ib) or ib_inst_spells(src, g, ix) or ib_inst_spells(src, g, iv) }
    Stmt::Match(scr, arms, nx) => { ib_inst_spells(src, g, scr) or ib_inst_spells_arms(src, g, arms) }
    Stmt::IndexFieldAssign(fb, fix, ffs, ffl, fv, nx) => { ib_inst_spells(src, g, fb) or ib_inst_spells(src, g, fix) or ib_inst_spells(src, g, fv) }
    ## The list a comptime statement selects is asked when it is built (`ib_bs_selected`).
    Stmt::CompIf | Stmt::CompMatch | Stmt::CompFor | Stmt::CompForRange => { false }
    Stmt::AllocWith => { true }
  }
}
ib_inst_spells_arms := fn(src : ptr(u8), g : IbGenSub, arms : Option(ptr(mut Arm))) -> bool {
  mut q : Option(ptr(mut Arm)) = arms
  loop {
    match q {
      Some(gq) => {
        arm := deref(ast::arm_p(gq))
        if arm.vl != 0 and ib_names_tparam(src, g, arm.vs, arm.vl) { return true }
        if ib_inst_spells_stmts(src, g, arm.body_stmts) or ib_inst_spells_opt(src, g, arm.body) { return true }
        q = arm.next
      }
      None => { break }
    }
  }
  false
}
ib_inst_spells_args := fn(src : ptr(u8), g : IbGenSub, ah : Option(ptr(mut Arg))) -> bool {
  mut q : Option(ptr(mut Arg)) = ah
  loop {
    match q {
      Some(gq) => {
        ga := deref(arg_p(gq))
        if ib_inst_spells(src, g, ga.e) { return true }
        q = ga.next
      }
      None => { break }
    }
  }
  false
}
## The same over a call's arguments, where a bare type parameter is a type argument: the call (`ib_call_inst`)
## or the `size` / `align` query (`ib_bx_layout_q`) reads it as the instance does.
ib_inst_spells_call_args := fn(src : ptr(u8), g : IbGenSub, ah : Option(ptr(mut Arg))) -> bool {
  mut q : Option(ptr(mut Arg)) = ah
  loop {
    match q {
      Some(gq) => {
        ga := deref(arg_p(gq))
        vn := lower_ctx::var_name_span(ga.e)
        own : Option(IbSpan) = ib_tparam_arg(src, g, vn.s, vn.n)
        mut is_targ := false
        match own { Some(w) => { is_targ = w.n != 0 }; None => {} }
        if not is_targ and ib_inst_spells(src, g, ga.e) { return true }
        q = ga.next
      }
      None => { break }
    }
  }
  false
}
ib_inst_spells := fn(src : ptr(u8), g : IbGenSub, e : ptr(Expr)) -> bool {
  match deref(e) {
    Expr::Var(s, n) => { ib_names_tparam(src, g, s, n) }
    Expr::Call(cs, cl, na, ah) => { ib_names_tparam(src, g, cs, cl) or ib_inst_spells_call_args(src, g, ah) }
    Expr::StructLit(ss, sl, nf, fh) => { ib_inst_spells_args(src, g, fh) }
    Expr::EnumLit(es, el, vs, vl, np, ph) => { ib_inst_spells_args(src, g, ph) }
    Expr::Bitcast(inner, ts, tl) => { ib_inst_spells(src, g, inner) }
    Expr::FnRef(fs, fl, fx) => { ib_names_tparam(src, g, fs, fl) }
    Expr::Bin(op, l, r) => { ib_inst_spells(src, g, l) or ib_inst_spells(src, g, r) }
    Expr::If(c, th, el) => { ib_inst_spells(src, g, c) or ib_inst_spells_opt(src, g, th) or ib_inst_spells_opt(src, g, el) }
    Expr::Match(scr, arms) => { ib_inst_spells(src, g, scr) or ib_inst_spells_arms(src, g, arms) }
    Expr::Field(b, fs, fl) => { ib_inst_spells(src, g, b) }
    Expr::AddrOf(pl) => { ib_inst_spells(src, g, pl) }
    Expr::Deref(pl) => { ib_inst_spells(src, g, pl) }
    Expr::ArrayLit(nel, eh) => { ib_inst_spells_args(src, g, eh) }
    Expr::Index(ib, ix) => { ib_inst_spells(src, g, ib) or ib_inst_spells(src, g, ix) }
    Expr::Try(tp) => { ib_inst_spells(src, g, tp) }
    Expr::Slice(sb, lo, hi) => { ib_inst_spells(src, g, sb) or ib_inst_spells_opt(src, g, lo) or ib_inst_spells_opt(src, g, hi) }
    Expr::Unchecked(inner) => { ib_inst_spells(src, g, inner) }
    Expr::Loop(b) => { ib_inst_spells_stmts(src, g, b) }
    Expr::Num | Expr::BoolLit | Expr::StrLit | Expr::FloatLit => { false }
    Expr::CompField | Expr::Lambda => { true }
  }
}

## Bind the fixed-array parameter `pm` of struct, enum or `str` elements (`ib_agarr_param_of`): it arrives as an
## address, as an array of kernel scalars does (`ib_build_one`, #1626).
ib_agarr_param := fn(bp : ptr(mut IbB), in out a : rt::Arena, pm : Param) -> Option(Construct) {
  ro : Option(IbAgArr) = ib_agarr_param_of(bp, a, pm)
  match ro {
    Some(r) => {
      if ib_is_taken(bp, pm.ns, pm.nl) { return Option(Construct).Some(Construct.CSigParamTaken) }
      fn_set_agg_field(ib_b_f(bp))
      av := new_param(ib_b_f(bp), a, Kty.KPtr, Sgn.SgNone)
      ib_bind_arr_ref(bp, a, pm.ns, pm.nl, av, r.n, r.s, r.sn)
      return Option(Construct).None
    }
    None => {}
  }
  Option(Construct).Some(Construct.CSigParamMode)
}
## Slice 3d / 4b: bind the struct or enum parameter `pm` held by reference (see `ib_build_one`). Answers
## the construct that refuses it, if one does.
ib_agg_param := fn(bp : ptr(mut IbB), in out a : rt::Arena, pm : Param) -> Option(Construct) {
  if ast::param_is_array(pm) { return ib_agarr_param(bp, a, pm) }
  sto : Option(IbSt) = ib_agg_named(bp, a, pm.ts, pm.tl)
  match sto {
    Some(st) => {
      if pm.pmode != 0 and not ast::param_by_place(pm) { return Option(Construct).Some(Construct.CSigParamMode) }
      taken := ib_is_taken(bp, pm.ns, pm.nl)
      ## `ptr(p)` of an enum parameter is not built, nor of an enum local (`ib_bx_addr_of`).
      if taken and ib_st_is_enum(bp, st) { return Option(Construct).Some(Construct.CSigParamTaken) }
      if not ib_st_is_enum(bp, st) {
        if pm.pmode == 0 and ib_deref_byte_whole(bp, a, st) {
          ib_byte_param(bp, a, pm, st)
          return Option(Construct).None
        }
        mut nk : IbNk = IbNk.NkAny
        if ast::param_by_place(pm) { nk = IbNk.NkUnsigned }
        if not (ast::param_by_place(pm) and ib_byte_ref_ok(bp, a, st)) {
          wo : Option(Construct) = ib_struct_param_why(bp, a, st, nk)
          match wo { Some(wc) => { return wo }; None => {} }
        }
      }
      rv := new_param(ib_b_f(bp), a, Kty.KPtr, Sgn.SgNone)
      ## #2239: an `in` parameter whose address is taken is a value of the callee's own (Functions §4.1),
      ## so it is copied into a local object, whose address `ptr(p)` is: a legacy caller may pass its
      ## own local's address (#1637), which the callee must not hand on. An `out` / `in out` one denotes
      ## the caller's place (§2.1), so `ptr(p)` is the address that arrived (`ib_bx_addr_of`).
      if taken and not ast::param_by_place(pm) {
        fr := ib_new_obj(bp, a, st)
        orv := o_vreg(rv)
        ib_copy_into(bp, a, fr, orv, st.size)
        ib_bind_agg(bp, a, pm.ns, pm.nl, fr, st)
        return Option(Construct).None
      }
      ib_bind_ref(bp, a, pm.ns, pm.nl, rv, st)
    }
    None => { return Option(Construct).Some(Construct.CSigParamUnresolved) }
  }
  Option(Construct).None
}
## #2000: bind the immutable BYTE-tier struct parameter `pm` of type `st` (`lower_layout::layout_kind` =
## byte). It arrives as the address of the caller's §6.1 image (Types §6.1) — measured on the legacy
## x86_64 caller: `leaq` of its own local laid out at the `field_byte_place` offsets, the image the
## x86_64 legacy callee reads through that address at the same offsets. The twins' legacy callers do not
## always pass it, so their selectors decline the function (`ir::fn_byte_param`). The image is copied
## into a local object of `st.size` (`layout_type_size_bytes`) bytes and bound as a local value, which
## the builder already reads at the §6.1 offsets (#1758), so the callee owns its value (Functions: by
## value). An `out` / `in out` one is bound by reference (`ib_byte_ref_ok`); a `@packed` one keeps its
## refusal (`ib_struct_word_why`).
ib_byte_param := fn(bp : ptr(mut IbB), in out a : rt::Arena, pm : Param, st : IbSt) {
  rv := new_param(ib_b_f(bp), a, Kty.KPtr, Sgn.SgNone)
  fr := ib_new_obj(bp, a, st)
  orv := o_vreg(rv)
  ib_copy_into(bp, a, fr, orv, st.size)
  ib_bind_agg(bp, a, pm.ns, pm.nl, fr, st)
  fn_set_byte_param(ib_b_f(bp))
}
## #1622: bind the view parameter `pm` (element layout `el`): it arrives as the address of the caller's
## `{ptr, len}` pair, which is copied into a view object of its own and bound as a view local, whose
## address `ptr(s)` is (`ib_bx_addr_of`). An `out` / `in out` view of `ib_vel_by_ref` elements is held by reference
## like any struct (`lib/base/slice.al` declares the pair). Answers the construct that refuses it, if one
## does.
ib_view_param := fn(bp : ptr(mut IbB), in out a : rt::Arena, pm : Param, el : IbVEl) -> Option(Construct) {
  if pm.pmode != 0 {
    if ib_vel_by_ref(ib_b_src(bp), el) { return ib_agg_param(bp, a, pm) }
    return Option(Construct).Some(Construct.CSigParamMode)
  }
  if ib_is_taken(bp, pm.ns, pm.nl) and (el.utf8 or not ib_view_agreed(el)) { return Option(Construct).Some(Construct.CSigParamTaken) }
  vp := new_param(ib_b_f(bp), a, Kty.KPtr, Sgn.SgNone)
  vfr := ib_new_obj(bp, a, ib_view_st())
  ovp := o_vreg(vp)
  ib_copy_into(bp, a, vfr, ovp, 16)
  ib_cross_view(bp, el)
  ib_bind_view_el(bp, a, pm.ns, pm.nl, vfr, el)
  Option(Construct).None
}

## A bodyless `@abi(syscall)` declaration `name := @abi(syscall) fn(num, a1, …) -> R` (ABI §5): the
## TRAMPOLINE from the Alatyr call convention to the system-call convention. Its first parameter is
## the call's number, which the library supplies per target (owner decision D3, `std::sysno`); the
## rest are the call's arguments. Built as one op:
##   fn name(%0 : num, %1 …) -> R { %r = syscall %0(%1, …); ret %r }
## so each selector spells the target's trap instruction and registers once (`docs/ir.md` §3.7), and
## a caller — IR-built or legacy — calls the trampoline's label like any function. Every parameter and
## the result must be a one-word kernel scalar. A call that does not return (`-> Never`, Stdlib §4.2) ends in
## `trap never` instead of a `ret`.
ib_build_syscall := fn(p : IrProg, decls : ptr(rt::Vec), src : ptr(u8), d : Decl, in out a : rt::Arena, in out why : BuildWhy) -> BuildOut {
  ## Every refusal below is the syscall's SIGNATURE (a parameter or result that is not a one-word
  ## kernel scalar, a mode, or a non-integer call number) — named as its own class so the census does
  ## not fold it into the aggregate-signature mass.
  why.c = Construct.CSigSyscall
  mut has_ret := false
  mut rk := IbKS(ty = Kty.KNone, sg = Sgn.SgNone)
  never := decl_never(decls, src, d)
  if d.ret_tl != 0 and not never {
    rko : Option(IbKS) = ib_name_ks(src, d.ret_ts, d.ret_tl)
    match rko { Some(kk) => { rk = kk; has_ret = true }; None => { return BuildOut.Refused } }
    if kty_is_float(rk.ty) { return BuildOut.Refused }
  }
  if d.arity == 0 { return BuildOut.Refused }
  fnm := str_at((src + d.name_start), d.name_len)
  f := fn_new(a, fnm.ptr, fnm.len, has_ret, rk.ty, rk.sg)
  mut pp := d.params_head
  mut first := true
  loop {
    match pp {
      Some(pq) => {
        pm := deref(param_p(pq))
        pk : Option(IbKS) = ib_name_ks(src, pm.ts, pm.tl)
        match pk {
          Some(kk) => {
            ## The kernel takes integer registers only: a float is no system-call argument.
            if pm.pmode != 0 or kty_is_float(kk.ty) { return BuildOut.Refused }
            ## The number is an integer; an argument is any one-word scalar.
            if first and not kty_is_int(kk.ty) { return BuildOut.Refused }
            pv := new_param(f, a, kk.ty, kk.sg)
          }
          None => { return BuildOut.Refused }
        }
        first = false
        pp = pm.next
      }
      None => { break }
    }
  }
  np := fn_nparams(f)
  mut it := inst0(Op.OpSyscall)
  onr := o_vreg(VRegId(0))
  set_a(it, onr)
  mut j : usize = 1
  while j < np {
    slot := pool_push(f, a, j)
    if j == 1 { it.pool = slot }
    j = j + 1
  }
  it.n = np - 1
  if has_ret {
    rv := new_vreg(f, a, rk.ty, rk.sg)
    set_dst(it, rv)
    k1 := emit(f, a, it)
    orv := o_vreg(rv)
    k2 := e_ret(f, a, orv)
  } else {
    k3 := emit(f, a, it)
    if never { never_end(f, a, d.name_start) } else { on := o_none(); k4 := e_ret(f, a, on) }
  }
  fid := prog_add(p, a, f)
  BuildOut.Built(fid)
}

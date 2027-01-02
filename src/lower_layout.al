## selfhost::lower_layout — pure decl-layout queries for the lowering pass.
##
## Extracted from `lower.al` (which had grown past 3000 lines): these functions read the
## `Decl` vector + source bytes and return **scalar** layout facts — a struct/enum's decl
## index, field/variant indices, word sizes/offsets, payload arity. They touch no codegen
## state (`LCtx`/`StrBuf`/`SlotEntry`), so they factor out cleanly and `lower.al` calls them
## by the qualified path `lower_layout::<fn>` (Modules §4.1). This split also exercises the
## self-host cross-module surface (a sibling submodule of the `selfhost` package root,
## reached by `::`), the same machinery `driver` uses for `lexer`/`parser`/`lower`.
vec := alloc::vec
(Arg, Arm, Bind, Decl, Expr, FieldDecl, Param, Stmt) := ast
(bnd_ns, bnd_nl, bnd_next, bind_count, bind_same) := ast
stmt_p := ast::stmt_p
arm_p := ast::arm_p
(int_lit_err, dec_val) := lexrt
fld_p := ast::fld_p
param_p := ast::param_p
param_any := ast::param_any
arg_p := ast::arg_p
arg_at := ast::arg_at
arg_any := ast::arg_any

## Do two source spans denote the same name (content equality), mirroring nameres/sema.
## (Duplicated from `lower.al` — a 4-line leaf so the module is self-contained; cross-module
## constant churn is avoided.)
## docs/ir.md §3.8.5 — the signedness census hook (`ir::sign_row`), under one name `lower` and its
## children share.
pub ir_sign_row := fn(who : str, op : u8, l : ptr(Expr), r : ptr(Expr), src : ptr(u8), signed : bool) { ir::sign_row(who, op, l, r, src, signed) }
pub ir_sign_open := fn() -> bool { ir::sign_open() }
## docs/ir-slice-1.md §8.3 (e3) — x86's legacy signedness queries read sema's record in the current
## record context through these (`ir::val_sg_cur` / `ir::pair_sg_cur` are the one decision).
pub ir_val_signed := fn(e : ptr(Expr), src : ptr(u8)) -> bool { ir::vs_signed(ir::val_sg_cur(e, src)) }
pub ir_val_unsigned := fn(e : ptr(Expr), src : ptr(u8)) -> bool { ir::vs_unsigned(ir::val_sg_cur(e, src)) }
pub ir_pair_unsigned := fn(l : ptr(Expr), r : ptr(Expr), src : ptr(u8)) -> bool { ir::vs_unsigned(ir::pair_sg_cur(l, r, src)) }
## No operand of the integer operation `be` over (`l`, `r`), nor its result, is a float (`ir::float_as_int_refuse`).
pub ir_refuse_float_op := fn(be : ptr(Expr), l : ptr(Expr), r : ptr(Expr), src : ptr(u8)) {
  ## The right one first: `-x` is `0 - x`, and that zero has no source line.
  ir::float_as_int_refuse(r, src)
  ir::float_as_int_refuse(l, src)
  ir::float_as_int_refuse(be, src)
}
pub ir_arith_signed := fn(be : ptr(Expr), l : ptr(Expr), r : ptr(Expr), src : ptr(u8)) -> bool { ir::vs_signed(ir::arith_sg_cur(be, l, r, src)) }
## #964 — the twins' entry point: the same record, `VsNotInt` where no record answers instead of the e3
## stop (see `ir::arith_sg_soft`). The caller keeps its shape verdict there.
pub ir_arith_sg_soft := fn(be : ptr(Expr), l : ptr(Expr), r : ptr(Expr), src : ptr(u8)) -> ir::ValSg { ir::arith_sg_soft(be, l, r, src) }
## #943 — the record decides `+ - *` where it NAMES an integer type, and `keep` (the shape verdict)
## survives everywhere else: a folded literal has no sign of its own (§6.5), and the ~15 shapes #943
## lists are still untyped. Written once so x86's three guard sites cannot each invent their own. It asks
## `ir::arith_sg_typed`, NOT `arith_sg_soft`: the soft record's literals rule answers signed for a folded
## literal, which would take `imulq`+`jno` on `Q : u64 = 4294967295 * 4294967295` and trap a product
## that fits `u64` exactly (measured). Spec §6.5: the guard follows the operand TYPE, and a
## subexpression's spelling — a negation included — is not its type.
pub ir_arith_signed_or := fn(be : ptr(Expr), keep : bool) -> bool {
  sg := ir::arith_sg_typed(be)
  if ir::vs_signed(sg) { return true }
  if ir::vs_unsigned(sg) { return false }
  keep
}
## #1272 — the NARROW integer type (`u8 u16 u32 i8 i16 i32`) sema recorded for the operation `be`;
## `None` for a native width, a literal-only operation, or a node sema left untyped. x86 asks it where
## neither operand's source spelling names a width: a global const operand has no slot, so
## `unchecked (A * A)` with `A : i32` computed at 64 bits and was never wrapped (or, checked, never
## guarded) at its type's width.
pub ir_arith_narrow := fn(be : ptr(Expr)) -> Option(str) {
  t : ir::VTy = ir::sty_get_cur(be)
  if not ir::vty_is_int(t) { return Option(str).None }
  g : ir::Sgn = t.sg
  sg := ir::sgn_eq(g, ir::Sgn.SgS)
  if sg and t.bytes == 1 { return Option(str).Some("i8") }
  if sg and t.bytes == 2 { return Option(str).Some("i16") }
  if sg and t.bytes == 4 { return Option(str).Some("i32") }
  if sg { return Option(str).None }
  if t.bytes == 1 { return Option(str).Some("u8") }
  if t.bytes == 2 { return Option(str).Some("u16") }
  if t.bytes == 4 { return Option(str).Some("u32") }
  Option(str).None
}
## The bytes of the sub-word integer or `bool` a record names, 0 for every other type. A `deref` in a legacy
## emitter moves that many: an address may be of an element or a field laid out at its own width (Types §6.4,
## §3.1), where a whole word takes, or overwrites, the neighbours.
pub vty_sub_word := fn(t : ir::VTy) -> usize {
  if (ir::vty_is_int(t) or ir::vty_same(t, ir::vty_bool())) and t.bytes < 8 { return usize(t.bytes) }
  0
}
## The bytes of a place read (`x`, `x.f`, `x[i]`) of a signed sub-word integer, 0 for every other expression.
## The legacy emitters keep such a value sign-extended in a word; a store through its address writes its own
## bytes alone, so a read extends it again. A variable no `ptr(…)` names is read as it is: a value outside its
## type's range stays one a guard sees (Comptime §1.1, #1627).
pub place_sext_bytes := fn(e : ptr(Expr), src : ptr(u8)) -> usize {
  t : ir::VTy = ir::sty_get_cur(e)
  g : ir::Sgn = t.sg
  if vty_sub_word(t) == 0 or not ir::sgn_eq(g, ir::Sgn.SgS) { return 0 }
  match deref(e) {
    Expr::Var(s, n) => { if var_addr_taken(src, s, n) { return vty_sub_word(t) } }
    Expr::Field | Expr::Index => { return vty_sub_word(t) }
    Expr::Num | Expr::BoolLit | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit
      | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Unchecked
      | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Lambda
      | Expr::FnRef | Expr::Bitcast | Expr::Loop => {}
  }
  0
}
## Does the source around the read `[s, s+n)`, up to a `}` in the first column on each side (a whole function,
## or more), write `ptr(name` or `ptr(mut name`? A longer name or a comment may answer yes: a needless
## extension changes no value in its type's range.
var_addr_taken := fn(src : ptr(u8), s : usize, n : usize) -> bool {
  end := ast::src_extent()
  if n == 0 or s >= end or n > end - s { return false }
  mut p := s
  while p > 0 and not lower_ctx::slice_scan_has(src, end, p, "\n}") { p -= 1 }
  p += 1
  while p < end and not lower_ctx::slice_scan_has(src, end, p, "\n}") {
    if lower_ctx::slice_scan_has(src, end, p, "ptr(") {
      mut q := p + 4
      while lower_ctx::slice_scan_ws(src, end, q) { q += 1 }
      if lower_ctx::slice_scan_has(src, end, q, "mut ") { q += 4 }
      while lower_ctx::slice_scan_ws(src, end, q) { q += 1 }
      if lower_ctx::slice_scan_has(src, end, q, str_at((src + s), n)) { return true }
    }
    p += 1
  }
  false
}
## #966 — the twins' comparison signedness: the same pair record x86_64's `is_unsigned_cmp` ends with,
## `VsNotInt` where no record answers (see `ir::pair_sg_soft`). The caller keeps its shape verdict there.
pub ir_pair_sg_soft := fn(l : ptr(Expr), r : ptr(Expr), src : ptr(u8)) -> ir::ValSg { ir::pair_sg_soft(l, r, src) }
## docs/ir-slice-1.md §8.4 (e4) — the record context the x86 emitter keeps while it emits (`ir::rec_*`),
## and the census row of the records it can read at a signedness decision (`ir::sign_rec_row`).
pub ir_sign_rec_row := fn(op : u8, l : ptr(Expr), r : ptr(Expr), src : ptr(u8)) { ir::sign_rec_row(op, l, r, src) }
pub ir_rec_enter_inst := fn(i : usize) { ir::rec_enter_inst(ir::InstId(i)) }
pub ir_rec_enter_plain := fn() { ir::rec_enter_plain() }
pub ir_rec_enter_iter := fn(lp : ptr(mut Stmt), site : Option(ptr(mut Arg)), k : usize) { ir::rec_enter_iter(lp, site, k) }
pub ir_rec_leave := fn() { ir::rec_leave() }
streq := fn(src : ptr(u8), a_s : usize, a_n : usize, b_s : usize, b_n : usize) -> bool {
  ## PERF: length-first fast reject — most scan comparisons are against a different-length name, and this
  ## skips constructing both str views + the byte compare. Byte-neutral.
  if a_n != b_n { return false }
  ## `src + a_s` is POINTER arithmetic (`a_s`/`b_s` may be a REBASED handle for a comptime-synthesized
  ## name), so route through `rt::addr` — address arithmetic, not a checked integer `+` (I11 / CG-8).
  wa := str_at((src + a_s), a_n)
  wb := str_at((src + b_s), b_n)
  wa == wb
}

## Find the first top-level declaration assignment for local `[ns,nl)` in a statement list.
## Every non-declaring statement advances through its `next` link; this is deliberately FLAT —
## callers that need nested-scope discovery use their own recursive slot/handle walkers. Keeping
## this one `Stmt` dispatch here prevents backend-local type recovery from growing five subtly
## different variant lists (notably, `IndexAssign` must not hide a declaration that follows it).
pub local_decl_assign := fn(head : Option(ptr(mut Stmt)), src : ptr(u8), ns : usize, nl : usize) -> Option(ptr(mut Stmt)) {
  mut s : Option(ptr(mut Stmt)) = head
  mut r : Option(ptr(mut Stmt)) = Option.None
  mut done := false
  loop {
    match s {
      Some(sq) => {
        if not ((not done)) { break }
        st := deref(stmt_p(Stmt, sq))
    match st {
      Stmt::Assign(ans, anl, v, nx) => {
            if streq(src, ans, anl, ns, nl) { r = Option.Some(sq) ; done = true }
        s = nx
      }
      Stmt::While(c, b, nx) => { s = nx }
      Stmt::FieldAssign(bns, bnl, fns, fnl, fv, nx) => { s = nx }
      Stmt::Return(rv, nx) => { s = nx }
      Stmt::If(c, th, el, nx) => { s = nx }
      Stmt::Match(c, ah, nx) => { s = nx }
      Stmt::For(fns, fnl, flo, fhi, fb, nx) => { s = nx }
      Stmt::DerefAssign(dpe, dval, nx) => { s = nx }
      Stmt::IndexAssign(iab, iai, iav, nx) => { s = nx }
      Stmt::IndexFieldAssign(ifb, ifi, iffs, iffl, ifv, nx) => { s = nx }
      Stmt::FieldPathAssign(fpp, fpv, nx) => { s = nx }
      Stmt::Loop(lb, nx) => { s = nx }
      Stmt::Break(bv, bd, nx) => { s = nx }
      Stmt::Continue(cd, nx) => { s = nx }
      Stmt::ExprStmt(e, nx) => { s = nx }
      Stmt::CompIf(cc, th, el, nx) => { s = nx }
      Stmt::CompFor(cvs, cvl, cisv, cb, nx) => { s = nx }
      Stmt::CompMatch(cm, ah, nx) => { s = nx }
      Stmt::CompForRange(rvs, rvl, rlo, rhi, rb, nx) => { s = nx }
      Stmt::Unchecked(ub, nx) => { s = nx }
      Stmt::AllocWith(aa, ab, nx) => { s = nx }
    }
  }
      None => { break }
    }
  }
  r
}

## #1633 — a whole-value assignment `p = v` to an `out` / `in out` STRUCT or ENUM parameter. No legacy
## emitter writes it back to the caller's place: aarch64, riscv64 and wasm answered the caller's old value
## (2 where 42 is due), and x86_64 refused it only by accident (`require_reservation`'s slot-width
## check). The shared IR builds the store (`ir::build`'s `ib_bs_ref_assign`), so a function holding one
## reaches a legacy emitter only when the IR does not select it for another reason, and each legacy
## emitter calls `refuse_inout_agg_whole_assign` at its entry: one located refusal, never a wrong value
## (I11). The IR also leaves the store unbuilt beside an `in` parameter that may alias the target (#1637,
## `ir::build`'s `ib_in_param_may_hold`), so the message never advises storing the fields one by one:
## on that shape every legacy caller lets those stores show through the `in` parameter, a wrong value
## (#1760's review, probe p10: 120 for 42 on all four backends). The match is by NAME, so a same-named
## local or match binding that shadows the parameter is refused too: a refusal of a valid program, not a
## wrong value.
## A parameter whose type is a type parameter (`in out p : T`) names no struct or enum here.
pub refuse_inout_agg_whole_assign := fn(d : Decl, src : ptr(u8), decls : ptr(rt::Vec)) {
  if not wa_any_agg_param(d.params_head, src, decls) { return }
  mut at : Option(usize) = wa_stmts(d.body_stmts, d.params_head, src, decls)
  match at {
    Some(o) => {}
    None => { if ir::expr_present(d.value) { at = wa_expr(d.value, d.params_head, src, decls) } }
  }
  match at {
    Some(o) => {
      ll_show_src_line(src, o)
      panic("selfhost: a whole-value assignment to an `out` / `in out` struct or enum parameter is not lowered by the legacy emitter this function reached (the source line above; `alatyr ir <file>` says why the shared IR did not build it): it is refused rather than answer the caller's old value. When the function also takes an `in` parameter that may alias this one, storing the fields one by one is no workaround: a legacy caller passes an `in` aggregate as its own place, not a copy, so the stores show through it (#1637).")
    }
    None => {}
  }
}
## Does the list hold an `out` / `in out` parameter of a struct or enum type?
wa_any_agg_param := fn(ph : Option(ptr(mut Param)), src : ptr(u8), decls : ptr(rt::Vec)) -> bool {
  mut p := ph
  loop {
    match p {
      Some(pq) => {
        pm := deref(param_p(pq))
        if wa_agg_by_place(pm, src, decls) { return true }
        p = pm.next
      }
      None => { break }
    }
  }
  false
}
wa_agg_by_place := fn(pm : Param, src : ptr(u8), decls : ptr(rt::Vec)) -> bool {
  ast::param_by_place(pm) and (struct_decl_of(decls, src, pm.ts, pm.tl) >= 0 or enum_decl_of(decls, src, pm.ts, pm.tl) >= 0)
}
## #1962: is `pm` a SCALAR `out` / `in out` parameter, which every legacy emitter passes as the address
## of the caller's whole-word place (Functions §2.1, §4.1)? Not a struct, an enum, a `str`, or a pointer
## to a struct or an enum: those travel in their own by-reference representation, so `out` / `in out`
## adds no second level of indirection to them (`lower::callee_out_scalar`, `aarch64::
## a64_param_is_out_scalar`, `riscv64::rv_param_out_scalar` and `wat::wat_param_out_scalar` ask the
## same question of the same spelling). The IR builder asks it here.
pub param_place_scalar := fn(pm : Param, src : ptr(u8), decls : ptr(rt::Vec)) -> bool {
  if not ast::param_by_place(pm) { return false }
  if struct_decl_of(decls, src, pm.ts, pm.tl) >= 0 or enum_decl_of(decls, src, pm.ts, pm.tl) >= 0 { return false }
  if str_at((src + pm.ts), pm.tl) == "str" { return false }
  if str_at((src + pm.ts), pm.tl) == "ptr" and (struct_decl_of(decls, src, pm.pps, pm.ppl) >= 0 or enum_decl_of(decls, src, pm.pps, pm.ppl) >= 0) { return false }
  true
}
## Is `[s, s+n)` the name of such a parameter?
wa_names_agg_param := fn(ph : Option(ptr(mut Param)), src : ptr(u8), decls : ptr(rt::Vec), s : usize, n : usize) -> bool {
  mut p := ph
  loop {
    match p {
      Some(pq) => {
        pm := deref(param_p(pq))
        if streq(src, pm.ns, pm.nl, s, n) { return wa_agg_by_place(pm, src, decls) }
        p = pm.next
      }
      None => { break }
    }
  }
  false
}
## The name offset of the first such assignment in statement list `h`, nested lists and the statement
## lists inside expressions included.
wa_stmts := fn(h : Option(ptr(mut Stmt)), ph : Option(ptr(mut Param)), src : ptr(u8), decls : ptr(rt::Vec)) -> Option(usize) {
  mut s : Option(ptr(mut Stmt)) = h
  loop {
    match s {
      Some(sq) => {
        r : Option(usize) = wa_stmt(sq, ph, src, decls)
        match r {
          Some(o) => { return r }
          None => {}
        }
        s = ast::stmt_next(sq)
      }
      None => { break }
    }
  }
  Option(usize).None
}
## The first of two answers that is present.
wa_or := fn(x : Option(usize), y : Option(usize)) -> Option(usize) {
  match x {
    Some(o) => { x }
    None => { y }
  }
}
wa_opt := fn(e : ptr(Expr), ph : Option(ptr(mut Param)), src : ptr(u8), decls : ptr(rt::Vec)) -> Option(usize) {
  if ir::expr_present(e) { return wa_expr(e, ph, src, decls) }
  Option(usize).None
}
wa_stmt := fn(h : ptr(mut Stmt), ph : Option(ptr(mut Param)), src : ptr(u8), decls : ptr(rt::Vec)) -> Option(usize) {
  st := deref(stmt_p(Stmt, h))
  match st {
    Stmt::Assign(ns, nl, v, nx) => {
      if ast::assign_is_reassign(src, ns, nl) and wa_names_agg_param(ph, src, decls, ns, nl) { return Option(usize).Some(ns) }
      return wa_expr(v, ph, src, decls)
    }
    Stmt::While(c, b, nx) => { return wa_or(wa_expr(c, ph, src, decls), wa_stmts(b, ph, src, decls)) }
    Stmt::FieldAssign(bns, bnl, fns, fnl, fv, nx) => { return wa_expr(fv, ph, src, decls) }
    Stmt::Return(rv, nx) => { return wa_opt(rv, ph, src, decls) }
    Stmt::If(c, th, el, nx) => { return wa_or(wa_expr(c, ph, src, decls), wa_or(wa_stmts(th, ph, src, decls), wa_stmts(el, ph, src, decls))) }
    Stmt::Match(c, ah, nx) => { return wa_or(wa_expr(c, ph, src, decls), wa_arms(ah, ph, src, decls)) }
    Stmt::For(fns, fnl, flo, fhi, fb, nx) => { return wa_or(wa_expr(flo, ph, src, decls), wa_or(wa_opt(fhi, ph, src, decls), wa_stmts(fb, ph, src, decls))) }
    Stmt::DerefAssign(dpe, dval, nx) => { return wa_or(wa_expr(dpe, ph, src, decls), wa_expr(dval, ph, src, decls)) }
    Stmt::IndexAssign(iab, iai, iav, nx) => { return wa_or(wa_expr(iab, ph, src, decls), wa_or(wa_expr(iai, ph, src, decls), wa_expr(iav, ph, src, decls))) }
    Stmt::IndexFieldAssign(ifb, ifi, iffs, iffl, ifv, nx) => { return wa_or(wa_expr(ifb, ph, src, decls), wa_or(wa_expr(ifi, ph, src, decls), wa_expr(ifv, ph, src, decls))) }
    Stmt::FieldPathAssign(fpp, fpv, nx) => { return wa_or(wa_expr(fpp, ph, src, decls), wa_expr(fpv, ph, src, decls)) }
    Stmt::Loop(lb, nx) => { return wa_stmts(lb, ph, src, decls) }
    Stmt::Break(bv, bd, nx) => { return wa_opt(bv, ph, src, decls) }
    Stmt::Continue(cd, nx) => {}
    Stmt::ExprStmt(e, nx) => { return wa_expr(e, ph, src, decls) }
    Stmt::CompIf(cc, th, el, nx) => { return wa_or(wa_stmts(th, ph, src, decls), wa_stmts(el, ph, src, decls)) }
    Stmt::CompFor(cvs, cvl, cisv, cb, nx) => { return wa_stmts(cb, ph, src, decls) }
    Stmt::CompMatch(cm, ah, nx) => { return wa_arms(ah, ph, src, decls) }
    Stmt::CompForRange(rvs, rvl, rlo, rhi, rb, nx) => { return wa_stmts(rb, ph, src, decls) }
    Stmt::Unchecked(ub, nx) => { return wa_stmts(ub, ph, src, decls) }
    Stmt::AllocWith(aa, ab, nx) => { return wa_or(wa_expr(aa, ph, src, decls), wa_stmts(ab, ph, src, decls)) }
  }
  Option(usize).None
}
wa_arms := fn(h : Option(ptr(mut Arm)), ph : Option(ptr(mut Param)), src : ptr(u8), decls : ptr(rt::Vec)) -> Option(usize) {
  mut g : Option(ptr(mut Arm)) = h
  loop {
    match g {
      Some(gq) => {
        arm := deref(arm_p(gq))
        mut r : Option(usize) = wa_stmts(arm.body_stmts, ph, src, decls)
        if not ast::stmt_any(arm.body_stmts) { r = wa_opt(arm.body, ph, src, decls) }
        match r {
          Some(o) => { return r }
          None => {}
        }
        g = arm.next
      }
      None => { break }
    }
  }
  Option(usize).None
}
wa_args := fn(h : Option(ptr(mut Arg)), ph : Option(ptr(mut Param)), src : ptr(u8), decls : ptr(rt::Vec)) -> Option(usize) {
  mut g : Option(ptr(mut Arg)) = h
  loop {
    match g {
      Some(gq) => {
        ga := deref(arg_p(gq))
        r : Option(usize) = wa_expr(ga.e, ph, src, decls)
        match r {
          Some(o) => { return r }
          None => {}
        }
        g = ga.next
      }
      None => { break }
    }
  }
  Option(usize).None
}
wa_expr := fn(e : ptr(Expr), ph : Option(ptr(mut Param)), src : ptr(u8), decls : ptr(rt::Vec)) -> Option(usize) {
  match deref(e) {
    Expr::Bin(op, l, r) => { return wa_or(wa_expr(l, ph, src, decls), wa_expr(r, ph, src, decls)) }
    Expr::If(c, t, f) => { return wa_or(wa_expr(c, ph, src, decls), wa_or(wa_expr(t, ph, src, decls), wa_expr(f, ph, src, decls))) }
    Expr::Match(c, ah) => { return wa_or(wa_expr(c, ph, src, decls), wa_arms(ah, ph, src, decls)) }
    Expr::Call(cs, cl, na, ah) => { return wa_args(ah, ph, src, decls) }
    Expr::StructLit(ss, sl, nf, fh) => { return wa_args(fh, ph, src, decls) }
    Expr::EnumLit(es, el, vs, vl, np, eh) => { return wa_args(eh, ph, src, decls) }
    Expr::ArrayLit(nel, ah) => { return wa_args(ah, ph, src, decls) }
    Expr::Field(b, fs, fl) => { return wa_expr(b, ph, src, decls) }
    Expr::AddrOf(p) => { return wa_expr(p, ph, src, decls) }
    Expr::Deref(p) => { return wa_expr(p, ph, src, decls) }
    Expr::Index(b, i) => { return wa_or(wa_expr(b, ph, src, decls), wa_expr(i, ph, src, decls)) }
    Expr::Try(p) => { return wa_expr(p, ph, src, decls) }
    Expr::Slice(b, lo, hi) => { return wa_or(wa_expr(b, ph, src, decls), wa_or(wa_opt(lo, ph, src, decls), wa_opt(hi, ph, src, decls))) }
    Expr::Unchecked(p) => { return wa_expr(p, ph, src, decls) }
    Expr::Bitcast(p, ts, tl) => { return wa_expr(p, ph, src, decls) }
    Expr::Loop(lb) => { return wa_stmts(lb, ph, src, decls) }
    ## A lambda's body is its own function, but it may name the parameter it captures, so it is walked.
    Expr::Lambda(lk, lph, lrs, lrl, lb, lv) => { return wa_or(wa_stmts(lb, ph, src, decls), wa_opt(lv, ph, src, decls)) }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::StrLit | Expr::FloatLit | Expr::CompField | Expr::FnRef => {}
  }
  Option(usize).None
}

## A typed pointer to the `Decl` record at rt-arena address `h` (the decls handle = the
## down-growing top-of-block slot `dnode` returns). Mirrors `lower::decl_at` (a 1-line leaf
## duplicated so this module is self-contained, like `streq` above). The decls vector now holds
## rt HANDLES (addresses), not inline `Decl`s, so a lookup maps an index through `rt::vec_get`
## to its handle, then `deref(decl_at(...))` copies the record in.
decl_at := fn(T : type, h : usize) -> ptr(T) { return unchecked bitcast(ptr(T), h) }
## a direct typed accessor for decl `i` (encapsulates the usize-handle recovery).
decl_get := fn(decls : ptr(rt::Vec), i : usize) -> ptr(Decl) { hh := rt::vec_get(deref(decls), i) ; return decl_at(Decl, hh) }
## A typed pointer to the AST node at arena OFFSET `h` (lean replacement for `get`; mirrors
## `parser::node_ptr`). Used to read `FieldDecl`s when walking a struct/enum's field list.
node_ptr := fn(T : type, a : rt::Arena, h : usize) -> ptr(mut T) {
  base_int := unchecked bitcast(usize, a.base)
  return unchecked bitcast(ptr(mut T), base_int + h)
}

## Shared logical enum/union layout contract for the current word-granular representation. Byte
## offsets are intentional: ordinary enums place the tag at 0 and payload at 8; raw unions overlap
## their payload at 0. `tag_size` is the current storage slot width (8); @repr tag-width and
## variant-level byte layout are deliberately not inferred here yet. No storage direction is stored:
## frame, global, and ABI copies use these logical offsets with their own traversal direction.
EnumLayout := struct {
  tag_offset : usize, tag_size : usize, tag_align : usize,
  payload_offset : usize, payload_size : usize, payload_align : usize,
  payload_words : usize, size : usize, align : usize, is_union : bool,
}

pub enum_layout := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize, a : rt::Arena) -> EnumLayout {
  ebn := base_type_name(src, s, n)
  if enum_decl_of(decls, src, ebn.s, ebn.n) < 0 {
    return EnumLayout(tag_offset = 0, tag_size = 0, tag_align = 0, payload_offset = 0, payload_size = 0, payload_align = 0, payload_words = 0, size = 0, align = 0, is_union = false)
  }
  if is_union_decl(decls, src, ebn.s, ebn.n) {
    pw := union_words(decls, src, ebn.s, ebn.n, a)
    return EnumLayout(tag_offset = 0, tag_size = 0, tag_align = 1, payload_offset = 0, payload_size = pw * 8, payload_align = 8, payload_words = pw, size = pw * 8, align = 8, is_union = true)
  }
  pw := enum_inst_words(decls, src, s, n, a)
  EnumLayout(tag_offset = 0, tag_size = 8, tag_align = 8, payload_offset = 8, payload_size = pw * 8, payload_align = 8, payload_words = pw, size = (1 + pw) * 8, align = 8, is_union = false)
}

pub enum_layout_words := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize, a : rt::Arena) -> usize {
  l := enum_layout(decls, src, s, n, a)
  if l.size == 0 { return 0 }
  l.size / 8
}

## Strip a `mod::` qualifier from a TYPE-name span `[s, s+n)` → the bare type name span. A
## cross-module qualified type reference (`m0::P`, the shape `main` uses to construct a struct
## defined in another module) must resolve to the decl by its TAIL name `P` (mirroring nameres +
## `lower::generic_decl_of`). Returns `[s, s+n)` unchanged when unqualified. The tail starts
## after the LAST `::` of the path (`std::io::File` -> `File`, the separator `type_path_head` ends the head
## at); the path ends at the `(` of its type arguments, whose own paths are not this name's.
LSpan := struct { s : usize, n : usize }

pub name_tail := fn(src : ptr(u8), s : usize, n : usize) -> LSpan {
  mut i : usize = 0
  mut cp := -1
  while i < n {
    ## `src + s + i` is POINTER arithmetic: `s` may be a REBASED handle (`s = name_ptr - src`) for a
    ## comptime-SYNTHESIZED type name, so `src + s` modularly reconstructs `name_ptr`. Route through
    ## `rt::addr` (address arithmetic), not a checked integer `+` (I11 / CG-8).
    c := str_at(((src + s) + i), 1)
    if c == "(" and cp >= 0 { i = n }
    ## a lone `:` at the end, of a parameter that is no declaration (`$T : type`), is no path
    else if c == ":" and i + 1 < n { cp = i64(i); i = i + 2 }
    else { i = i + 1 }
  }
  if cp >= 0 {
    hl := usize(cp)
    return LSpan(s = (s + hl + 2), n = n - hl - 2)
  }
  LSpan(s = s, n = n)
}

## The module head of a qualified TYPE path (`a::b::T` -> `a::b`), or 0/0 for a bare type.
## Kept separate from `name_tail` so declaration lookup can enforce nominal module identity instead
## of using a same-tail declaration from whichever module happened to be scanned last. `p_factor`
## stores a qualified VALUE path as only its tail (`Var(T)`); when such a span reaches a type-shaped
## consumer, recover the head from the adjacent source `::` exactly as the global-reference resolver
## does. This keeps `codec::Error` nominal without rejecting the legal generic-call form.
pub type_path_head := fn(src : ptr(u8), s : usize, n : usize) -> LSpan {
  mut i : usize = 0
  mut cp := -1
  while i + 1 < n {
    if str_at(((src + s) + i), 2) == "::" { cp = i64(i); i = i + 2 } else { i = i + 1 }
  }
  if cp >= 0 { return LSpan(s = s, n = usize(cp)) }
  if s < 2 or str_at((src + s - 2), 2) != "::" { return LSpan(s = 0, n = 0) }
  he := s - 2
  mut p := he
  mut scanning := true
  while scanning {
    mut q := p
    while q > 0 and ll_ident_byte(src, q - 1) { q = q - 1 }
    if q == p { return LSpan(s = 0, n = 0) }
    p = q
    if p >= 2 and str_at((src + p - 2), 2) == "::" { p = p - 2 }
    else { scanning = false }
  }
  LSpan(s = p, n = he - p)
}

## Compare a source module path (`a::b`) with the parser's declaration module (`a__b`). Both
## separators are two bytes; ordinary identifier bytes must match exactly. This is the lower-layout
## twin of lower::mod_seg_eq, local here to keep the dependency edge lower -> lower_layout acyclic.
pub type_module_eq := fn(src : ptr(u8), ds : usize, dn : usize, qs : usize, qn : usize) -> bool {
  if dn != qn { return false }
  mut i : usize = 0
  while i < dn {
    dc := str_at((src + ds + i), 1)
    qc := str_at((src + qs + i), 1)
    if dc != qc {
      dsep := dc == "_" or dc == ":"
      qsep := qc == "_" or qc == ":"
      if not (dsep and qsep) { return false }
    }
    i += 1
  }
  true
}

## ---------------------------------------------------------------------------------------------
## Modules §3 for a BARE TYPE NAME (TYPE-ANCESTOR) — the type-shaped twin of `lower`'s
## `callee_mod_rank`. `struct_decl_of`/`enum_decl_of` used to take NO naming module at all and
## settle same-named candidates by declaration order (the LAST one won — the opposite tie-break of
## the callee fallback, which was FIRST-wins). Measured before this: with `Box := struct { a, b }` in
## a later-sorting SIBLING and `Box := struct { a }` in the ANCESTOR, a child's `Box.size() + 34`
## returned 50 instead of 42 — it sized the sibling's struct, which §3 makes unnameable from there.
##
## The naming module is PUBLISHED here rather than threaded through ~140 call sites, exactly as
## `lower::set_global_ref_module` publishes it for a module GLOBAL: every consumer of a type name
## (the x86 lower, the three other backends, the check pass) already establishes a per-function
## module identity, so one publisher per emit loop covers every type query underneath it. Not set
## (an early pass with no active module) ⇒ rank -1 everywhere ⇒ the historical answer, unchanged.
mut TRM_S : usize = 0
mut TRM_L : usize = 0
mut TRM_SET : bool = false
## The ANONYMOUS PACKAGE ROOT's module span, published with the naming module so the rank below can
## give the root rank 0 (below every named ancestor) — the `lower::is_root_mod` fact, which lives in
## `lower` and cannot be imported back into this base module.
mut TRM_RS : usize = 0
mut TRM_RL : usize = 0
pub set_type_ref_module := fn(s : usize, l : usize, rs : usize, rl : usize) {
  TRM_S = s ; TRM_L = l ; TRM_SET = true ; TRM_RS = rs ; TRM_RL = rl
}
pub clear_type_ref_module := fn() { TRM_SET = false }
## The root span alone, published by `lower::set_root_module` and `sema::set_root_module`: since #1734
## a query is ranked from its spelling module even in a pass that never publishes a lowering module,
## and the root must rank 0 there too.
pub set_type_root := fn(rs : usize, rl : usize) { TRM_RS = rs ; TRM_RL = rl }
## Read the published pair. `lower`'s `@convert` scope rank needs it because that resolution runs BOTH
## from `emit_fn` and from the DCE mark walk, and only this pair is published in both.
pub type_ref_mod_on := fn() -> bool { TRM_SET }
pub type_ref_mod_s := fn() -> usize { TRM_S }
pub type_ref_mod_l := fn() -> usize { TRM_L }
## The published naming module, saved across a query asked from ANOTHER module (`enter_decl_module`).
pub TrmSaved := struct { s : usize, l : usize, on : bool }
## Publish module `[ms, ms+ml)` — a declaration's own `mod_start`/`mod_len` — as the naming module for a
## query about a type name WRITTEN IN that declaration, and hand back the caller's for
## `leave_decl_module`. The discipline `max_enum_arity_all` keeps for a whole-program pass, for one
## declaration: a selector deciding a CALL asks about the callee's signature, whose bare names §3
## resolves in the callee's module. Asked from the caller's module instead, a name declared in two
## modules is unnameable there, and the resolver's ambiguity reject fires on a valid program (#1731).
pub enter_decl_module := fn(ms : usize, ml : usize) -> TrmSaved {
  sv := TrmSaved(s = TRM_S, l = TRM_L, on = TRM_SET)
  TRM_S = ms ; TRM_L = ml ; TRM_SET = true
  sv
}
pub leave_decl_module := fn(sv : TrmSaved) { TRM_S = sv.s ; TRM_L = sv.l ; TRM_SET = sv.on }

## #987 — the AMBIENT stdlib's module name spans, published by the driver for the files under the stdlib
## root the resolver loads from (`driver::d_path_is_ambient_lib`, the classifier `check`'s trust shares):
## a `(mod_start, mod_len)` word-pair table of `n` words. A declaration is the standard library's when
## its own pair is in it — an identity, not a spelling, so a package's `src/alloc__vec.al` (also
## `alloc__vec`, Modules §6.6) is not. Unpublished (`n == 0`) answers false: whatever asks it fails closed.
mut STDLIB_MODS_P : usize = 0
mut STDLIB_MODS_N : usize = 0
pub set_stdlib_modules := fn(p : usize, n : usize) { STDLIB_MODS_P = p ; STDLIB_MODS_N = n }
pub module_in_stdlib := fn(ms : usize, ml : usize) -> bool {
  module_pair_in(STDLIB_MODS_P, STDLIB_MODS_N, ms, ml)
}
## Is the module `[ms, ms+ml)` one of the base prelude's (Stdlib §1)?
module_is_prelude := fn(src : ptr(u8), ms : usize, ml : usize) -> bool {
  ml > 6 and str_at((src + ms), 6) == "base__" and module_in_stdlib(ms, ml)
}
## Does module `[ms, ms+ml)` answer the type name written at `s` as the prelude's own declaration, when no
## module of the chain has one? Only for a BARE name: the parser may have dropped the head of a path, and
## `geo::Option` is then `geo`'s, not the prelude's.
pub type_prelude_answers := fn(src : ptr(u8), s : usize, ms : usize, ml : usize) -> bool {
  if STDLIB_MODS_N == 0 or s < 2 or ast::span_is_synthetic(s) { return false }
  str_at((src + s - 2), 2) != "::" and module_is_prelude(src, ms, ml)
}

## Does the candidate module `[as_, al)` match the naming module `[ms, ml)` outright — a full
## segment-aware match, OR the naming module equalling the candidate's LAST SEGMENT (a BARE lib
## reference: module `strbuf` reaching `alloc__strbuf`'s own declarations)? This is the type twin of
## `lower::mod_head_matches`, INCLUDING that last-segment leniency, which is PRESERVED DELIBERATELY:
## the tree leans on it for every `m := path` binding, and narrowing it is its own decision.
pub type_mod_head_matches := fn(src : ptr(u8), as_ : usize, al : usize, ms : usize, ml : usize) -> bool {
  if type_module_eq(src, as_, al, ms, ml) { return true }
  mut ls : usize = 0
  mut k : usize = 0
  while k + 1 < al {
    ca := str_at((src + as_ + k), 1)
    cb := str_at((src + as_ + k + 1), 1)
    if (ca == "_" and cb == "_") or (ca == ":" and cb == ":") { ls = k + 2 }
    k = k + 1
  }
  if ls == 0 { return false }
  streq(src, as_ + ls, al - ls, ms, ml)
}

## The §3 ANCESTOR rank of a candidate module `[ms, ml)` seen from the naming module `[cs, cl)`: an
## ancestor is a SEGMENT-ALIGNED PREFIX of the naming path, and the rank is the ancestor's own path
## LENGTH — which grows with depth, so the chain is ordered farthest-to-nearest and no two ancestors
## can tie. The anonymous package root ranks 0, below every named module. -1 = not on the chain (a
## sibling, a descendant, an unrelated module), which §3 makes unnameable without a path.
type_anc_rank_from := fn(src : ptr(u8), ms : usize, ml : usize, cs : usize, cl : usize) -> i64 {
  if ml == cl and type_module_eq(src, ms, ml, cs, cl) { return i64(ml) }
  if TRM_RL != 0 and ml == TRM_RL and ms == TRM_RS {
    ## a package's root is no ancestor of a stdlib module, as `sema::sema_mod_anc_rank` has it
    if module_in_stdlib(cs, cl) { return -1 }
    return 0
  }
  if ml == 0 { return -1 }
  if ml + 2 >= cl { return -1 }
  sep := str_at((src + cs + ml), 2)
  if sep != "__" and sep != "::" { return -1 }
  if type_module_eq(src, ms, ml, cs, ml) == false { return -1 }
  i64(ml)
}

## The rank of a candidate TYPE declaration's module `[as_, al)` as seen from the naming module
## `[ms, ml)`: the §3 chain nearest first, moved up by one (the root is 1, the module itself `ml + 1`), so
## that 0 is free for what is no §3 scope and yields to all of it: the last-segment lib-path match, and
## for a stdlib module's own text the prelude (`base::result` writes `Option` and means `base::option`'s,
## whatever the program declares). -1 = §3 makes it unnameable from there. `lower::callee_mod_rank` is
## the same scale. The ONE ranking rule: struct, enum, union, alias, brand and `@require` reach
## it through `type_mod_rank_in` below, and the PARSER's struct field-order table calls it directly
## with `pc.mod_s`/`pc.mod_l`, the module being parsed.
pub type_mod_rank_from := fn(src : ptr(u8), as_ : usize, al : usize, ms : usize, ml : usize) -> i64 {
  r := type_anc_rank_from(src, as_, al, ms, ml)
  if r >= 0 { return r + 1 }
  if type_mod_head_matches(src, as_, al, ms, ml) { return 0 }
  if module_in_stdlib(ms, ml) and module_is_prelude(src, as_, al) { return 0 }
  -1
}

## ---------------------------------------------------------------------------------------------
## #1734 — Modules §3, Types §4.1: a bare type NAME is resolved in the module whose TEXT spells it.
## Every span the resolvers here are asked about is an offset into the driver's ONE concatenated
## buffer, so the span itself says which module wrote it. The published module above (TRM) is the
## module of the function being LOWERED, which is the right answer only for a name that function's own
## module spelled. A callee's signature (`mk := m::mk`, then `v := mk()` — `-> S` is `m`'s text), a
## foreign struct's field types and an enum's payload types are spans of ANOTHER module, and resolving
## them under the caller's module gave the caller's same-named `S` its layout: a wrong field offset, a
## wrong value (measured on x86_64 before this, due 42: 87 through an alias, 215 through a qualified
## call, 0 for a foreign struct's field, #1737; the twins answered 23 for the qualified call).
##
## The driver publishes its file table here: per file, the module IDENTITY span it stamps on that
## file's declarations, and the file's extent in the buffer. A span inside a file is named by that
## file's module; a span outside every file (a compiler-synthesized one, an early pass with no table,
## or a buffer this table was not published for) falls back to the published module, unchanged.
## `TSM_SEP` is the module TREE beside it (#1808): the ascending buffer offsets of every `__` the driver
## wrote to join two path segments of an identity (`driver::push_module_name`). A `__` the table does
## not list is part of a segment's own name (Modules §6.6).
mut TSM_SRC : Option(ptr(u8)) = Option.None
mut TSM_MS : Option(ptr(rt::Vec)) = Option.None
mut TSM_ML : Option(ptr(rt::Vec)) = Option.None
mut TSM_SO : Option(ptr(rt::Vec)) = Option.None
mut TSM_SL : Option(ptr(rt::Vec)) = Option.None
mut TSM_SEP : Option(ptr(rt::Vec)) = Option.None
pub set_spelling_modules := fn(src : ptr(u8), ms : ptr(rt::Vec), ml : ptr(rt::Vec), so : ptr(rt::Vec), sl : ptr(rt::Vec), seps : ptr(rt::Vec)) {
  TSM_SRC = Option(ptr(u8)).Some(src)
  TSM_MS = Option(ptr(rt::Vec)).Some(ms)
  TSM_ML = Option(ptr(rt::Vec)).Some(ml)
  TSM_SO = Option(ptr(rt::Vec)).Some(so)
  TSM_SL = Option(ptr(rt::Vec)).Some(sl)
  TSM_SEP = Option(ptr(rt::Vec)).Some(seps)
  ## the provenance table describes the buffer published before this one; the driver publishes this one's next
  TRUSTED_SET = false
  TSM_LINE_N = 0
  QTP_LIVE = false
}
## The `module <name>` lines the parser met in this table's buffer (`note_module_line`), two words each, the
## name's offset and length, ascending by offset. A declaration below such a line carries that name as its
## module (`parser::parse_program`), so a name written there is resolved from it (#1839).
mut TSM_LINE_BASE : rt::WTab = rt::WTab(0)
mut TSM_LINE_CAP : rt::Words = rt::Words(0)
mut TSM_LINE_N : usize = 0
## Record the `module` line whose name is `[s, s+n)`. A second parse of the file finds it recorded.
pub note_module_line := fn(src : ptr(u8), s : usize, n : usize) {
  srco : Option(ptr(u8)) = TSM_SRC
  match srco { Some(ps) => { if ps != src { return } }; None => { return } }
  k := module_lines_below(s)
  if module_line_at(k, s) { return }
  mut lb := TSM_LINE_BASE
  mut lc := TSM_LINE_CAP
  rt::wtab_reserve(lb, lc, rt::wtab_words(TSM_LINE_N, 2), rt::wtab_words(TSM_LINE_N + 1, 2))
  TSM_LINE_BASE = lb
  TSM_LINE_CAP = lc
  mut i : usize = TSM_LINE_N
  while i > k {
    rt::wtab_set(lb, rt::wtab_at(i, 2, 0), rt::wtab_get(lb, rt::wtab_at(i - 1, 2, 0)))
    rt::wtab_set(lb, rt::wtab_at(i, 2, 1), rt::wtab_get(lb, rt::wtab_at(i - 1, 2, 1)))
    i -= 1
  }
  rt::wtab_set(lb, rt::wtab_at(k, 2, 0), s)
  rt::wtab_set(lb, rt::wtab_at(k, 2, 1), n)
  TSM_LINE_N = TSM_LINE_N + 1
}
## How many recorded `module` lines have their name below offset `off`.
module_lines_below := fn(off : usize) -> usize {
  mut lo : usize = 0
  mut hi : usize = TSM_LINE_N
  while lo < hi {
    mid : usize = lo + (hi - lo) / 2
    if rt::wtab_get(TSM_LINE_BASE, rt::wtab_at(mid, 2, 0)) < off { lo = mid + 1 } else { hi = mid }
  }
  lo
}
## Whether the `k`-th recorded `module` line has its name at offset `s`.
module_line_at := fn(k : usize, s : usize) -> bool {
  k < TSM_LINE_N and rt::wtab_get(TSM_LINE_BASE, rt::wtab_at(k, 2, 0)) == s
}
## A single-source pipeline has one module, so the published module already answers every name.
pub clear_spelling_modules := fn() {
  TSM_SRC = Option(ptr(u8)).None
  TSM_MS = Option(ptr(rt::Vec)).None
  TSM_ML = Option(ptr(rt::Vec)).None
  TSM_SO = Option(ptr(rt::Vec)).None
  TSM_SL = Option(ptr(rt::Vec)).None
  TSM_SEP = Option(ptr(rt::Vec)).None
}

## #2285 — the modules of the published buffer that are NOT this package's own: the standard library's
## (`set_stdlib_modules`) and the dependencies', as `(mod_start, mod_len)` word pairs told apart by where each
## file is (`driver::d_module_spans`). A module's spelling cannot tell: the package's own `src/m/i.al` is `m__i`,
## spelled like `alloc__vec`. Not published (an in-memory build), the spelling is all there is.
mut TRUSTED_SET := false
mut TRUSTED_P : usize = 0
mut TRUSTED_N : usize = 0
pub set_trusted_modules := fn(p : usize, n : usize) { TRUSTED_P = p ; TRUSTED_N = n ; TRUSTED_SET = true }
## Is the pair `(ms, ml)` one of the `n` words at `p`?
module_pair_in := fn(p : usize, n : usize, ms : usize, ml : usize) -> bool {
  ## unchecked-ok: the driver publishes the table as an arena address word, the shape of `sema_module_is_lib`'s
  tbl := unchecked bitcast(ptr(mut u8), p)
  mut i : usize = 0
  while i + 1 < n {
    if rt::rec_get(tbl, i) == ms and rt::rec_get(tbl, i + 1) == ml { return true }
    i += 2
  }
  false
}
## Is the module `[ms, ms+ml)` the ambient standard library's?
pub module_is_ambient := fn(src : ptr(u8), ms : usize, ml : usize) -> bool {
  if not TRUSTED_SET { return module_spelled_ambient(src, ms, ml) }
  module_in_stdlib(ms, ml)
}
## May a call written in module `nmod` mean a declaration of module `[ms, ms+ml)` that has a prelude name? The
## library's own declarations are the prelude's, which the intrinsic lowers. Text of the library names
## nothing of the program, and text of a dependency nothing of the package that uses it (Modules §8). A
## module that is neither the call's own nor an ancestor of it does not bind the name there, so the prelude's
## function answers alone (Declarations §6.1): `shl` declared in `m` says nothing about `shl(10, 2)` in `main`.
prelude_name_reaches := fn(src : ptr(u8), ms : usize, ml : usize, nmod : Option(ModSpan)) -> bool {
  if module_is_ambient(src, ms, ml) { return false }
  match nmod {
    Some(m) => {
      if module_is_ambient(src, m.s, m.l) { return false }
      if type_anc_rank_from(src, ms, ml, m.s, m.l) < 0 { return false }
      not TRUSTED_SET or not module_pair_in(TRUSTED_P, TRUSTED_N, m.s, m.l) or module_pair_in(TRUSTED_P, TRUSTED_N, ms, ml)
    }
    None => { true }
  }
}

## The naming module of one type query, a module identity span `[s, s+l)`. A query has none (`None`)
## only when no table and no lowering module are published: the historical unranked answer.
pub ModSpan := struct { s : usize, l : usize }
## The published (lowering) module.
type_naming_published := fn() -> Option(ModSpan) {
  if TRM_SET { return Option(ModSpan).Some(ModSpan(s = TRM_S, l = TRM_L)) }
  Option(ModSpan).None
}

## Whether a resolver cache line keyed `(ctx, ms, ml)` was filled under the naming module `nm`. The
## cache arrays are flat words, so a line stores `ctx = true` and the span for `Some`, `ctx = false`
## for `None`; this is the one place that reads that key back.
naming_hit := fn(src : ptr(u8), nm : Option(ModSpan), ctx : bool, ms : usize, ml : usize) -> bool {
  match nm {
    Some(m) => { return ctx and ml == m.l and streq(src, ms, ml, m.s, m.l) }
    None => { return ctx == false }
  }
}

## The index `spelling_file` answered last, a place to look first.
mut SPELL_LAST : usize = 0
## The file index whose extent holds offset `off` in the published table: the last file starting at
## or before `off` (files are appended in order, so their offsets ascend), if `off` is inside it.
spelling_file := fn(so : ptr(rt::Vec), sl : ptr(rt::Vec), off : usize) -> Option(u64) {
  n := rt::vec_len(deref(so))
  ## Most questions are about the file the last one was about. The files are disjoint, so a hit is the answer.
  last := SPELL_LAST
  if last < n {
    at := rt::vec_get(deref(so), last)
    if at <= off and off < at + rt::vec_get(deref(sl), last) { return Option(u64).Some(u64(last)) }
  }
  mut lo : usize = 0
  mut hi : usize = n
  while lo < hi {
    mid := lo + (hi - lo) / 2
    if rt::vec_get(deref(so), mid) <= off { lo = mid + 1 } else { hi = mid }
  }
  if lo == 0 { return Option(u64).None }
  k := lo - 1
  if off < rt::vec_get(deref(so), k) + rt::vec_get(deref(sl), k) {
    SPELL_LAST = k
    return Option(u64).Some(u64(k))
  }
  Option(u64).None
}

## The index of the published file whose TEXT holds offset `s` of `src`: `None` for a synthetic span,
## an offset outside every file, a buffer the table was not published for, or no table. The one lookup
## behind `spelling_module_at` and `spelling_line_at`. #1914: a caller the x86 IR selector must take asks
## this and `spelling_module_of`, because the selector refuses a call returning an `Option(ModSpan)`.
pub spelling_file_at := fn(src : ptr(u8), s : usize) -> Option(u64) {
  none := Option(u64).None
  if ast::span_is_synthetic(s) { return none }
  srco : Option(ptr(u8)) = TSM_SRC
  soo : Option(ptr(rt::Vec)) = TSM_SO
  slo : Option(ptr(rt::Vec)) = TSM_SL
  match srco { Some(ps) => { if ps != src { return none } }; None => { return none } }
  match soo {
    Some(so) => {
      match slo {
        Some(sl) => { return spelling_file(so, sl, s) }
        None => {}
      }
    }
    None => {}
  }
  none
}
## How many files the table published for buffer `src` holds: 0 for another buffer or no table.
pub spelling_file_count := fn(src : ptr(u8)) -> usize {
  srco : Option(ptr(u8)) = TSM_SRC
  match srco { Some(ps) => { if ps != src { return 0 } }; None => { return 0 } }
  soo : Option(ptr(rt::Vec)) = TSM_SO
  match soo { Some(so) => { rt::vec_len(deref(so)) }; None => { 0 } }
}
## The module identity span of published file `k`, an index `spelling_file_at` answered (the table
## publishes the module and the file columns together, `set_spelling_modules`).
pub spelling_module_of := fn(k : u64) -> ModSpan {
  mso : Option(ptr(rt::Vec)) = TSM_MS
  mlo : Option(ptr(rt::Vec)) = TSM_ML
  mut r := ModSpan(s = 0, l = 0)
  match mso {
    Some(ms) => {
      match mlo {
        Some(ml) => { r = ModSpan(s = rt::vec_get(deref(ms), usize(k)), l = rt::vec_get(deref(ml), usize(k))) }
        None => { panic("lower_layout: spelling_module_of — a file index with no published module table") }
      }
    }
    None => { panic("lower_layout: spelling_module_of — a file index with no published module table") }
  }
  r
}
## The offset just past published file `k`.
pub spelling_file_end := fn(k : u64) -> usize {
  slo : Option(ptr(rt::Vec)) = TSM_SL
  match slo {
    Some(sl) => { return spelling_file_start(k) + rt::vec_get(deref(sl), usize(k)) }
    None => { panic("lower_layout: spelling_file_end — a file index with no published module table") }
  }
  0
}
## The offset published file `k` starts at.
pub spelling_file_start := fn(k : u64) -> usize {
  soo : Option(ptr(rt::Vec)) = TSM_SO
  match soo {
    Some(so) => { return rt::vec_get(deref(so), usize(k)) }
    None => { panic("lower_layout: spelling_file_start — a file index with no published module table") }
  }
  0
}
## The module offset `s` is written in, within the file that starts at `fs` and holds module `m`: the name
## on the nearest `module <name>` line above `s`, else `m`.
module_line_above := fn(fs : usize, s : usize, m : ModSpan) -> ModSpan {
  k := module_lines_below(s)
  if k == 0 { return m }
  ls := rt::wtab_get(TSM_LINE_BASE, rt::wtab_at(k - 1, 2, 0))
  if ls < fs { return m }
  ModSpan(s = ls, l = rt::wtab_get(TSM_LINE_BASE, rt::wtab_at(k - 1, 2, 1)))
}
## The module of the file whose `module` line has its name at `ms`; None when `ms` is no such name. It is the
## parent of the module the line opens, so a name declared above the line is still found below it.
module_line_file := fn(src : ptr(u8), ms : usize) -> Option(ModSpan) {
  none := Option(ModSpan).None
  if not module_line_at(module_lines_below(ms), ms) { return none }
  fo : Option(u64) = spelling_file_at(src, ms)
  match fo {
    Some(k) => { return Option(ModSpan).Some(spelling_module_of(k)) }
    None => { return none }
  }
}
## The module whose TEXT holds offset `s` of `src`, read off the published file table: `None` exactly
## when `spelling_file_at` is. The one answer to "which module wrote this span", read by
## `type_naming_at` below and by sema's `sema_span_module`.
pub spelling_module_at := fn(src : ptr(u8), s : usize) -> Option(ModSpan) {
  fo : Option(u64) = spelling_file_at(src, s)
  match fo {
    Some(k) => {
      fm : ModSpan = spelling_module_of(k)
      m : ModSpan = module_line_above(spelling_file_start(k), s, fm)
      return Option(ModSpan).Some(m)
    }
    None => {}
  }
  Option(ModSpan).None
}
## #1914 — the 1-based line of offset `s` within the file whose text holds it, read off the same published
## table as `spelling_module_at`; 0 when that answers `None` (no table, a synthetic span, another buffer).
## For a driver pass that refuses a construct before sema runs and has no other way to locate it.
pub spelling_line_at := fn(src : ptr(u8), s : usize) -> u64 {
  fo : Option(u64) = spelling_file_at(src, s)
  mut r : u64 = 0
  match fo {
    Some(k) => {
      soo : Option(ptr(rt::Vec)) = TSM_SO
      match soo {
        Some(so) => {
          mut p : usize = rt::vec_get(deref(so), usize(k))
          r = 1
          while p < s {
            if str_at((src + p), 1) == "\n" { r += 1 }
            p += 1
          }
        }
        None => {}
      }
    }
    None => {}
  }
  r
}

## The naming module for a type name spelled at offset `s` of `src`: the module whose text holds it,
## else the published one. ONE answer, read by every ranked resolver below.
pub type_naming_at := fn(src : ptr(u8), s : usize) -> Option(ModSpan) {
  sm := spelling_module_at(src, s)
  match sm {
    Some(m) => { return Option(ModSpan).Some(m) }
    None => { return type_naming_published() }
  }
}

## `type_mod_rank_from` against one query's naming module (`type_naming_at`'s answer); -1 for every
## candidate when there is none, which keeps the historical unranked answer.
pub type_mod_rank_in := fn(src : ptr(u8), as_ : usize, al : usize, nm : Option(ModSpan)) -> i64 {
  match nm {
    Some(m) => { return type_mod_rank_from(src, as_, al, m.s, m.l) }
    None => { return -1 }
  }
}

## The rank of an alias- or brand-shaped candidate declared in module `[ms, ms+ml)`: `type_decl_ranked`'s
## rule (1) above the §3 chain, so a QUALIFIED spelling (`m::A`, head `qh`) names its module outright.
## Without it the alias loops ranked by the spelling module alone, and `m::A` written in the root resolved
## to the root's own `A` (a non-generic read of `m`'s struct with the root's layout, #1808).
alias_cand_rank := fn(src : ptr(u8), ms : usize, ml : usize, nmod : Option(ModSpan), qh : LSpan) -> i64 {
  if qh.n != 0 and type_module_eq(src, ms, ml, qh.s, qh.n) { return 1099511627776 }
  type_mod_rank_in(src, ms, ml, nmod)
}

## Write the SOURCE LINE containing byte offset `off` to stderr, then a span / a literal — the
## located-diagnostic trio `lower` has (`lower_show_src_line` / `vis_show_span` / `vis_show_str`),
## duplicated here because this base module cannot import `lower` back (the cycle `lower_ctx.al`
## exists to avoid). A type-name ambiguity is rejected AT THE RESOLVER, so it cannot be bypassed by
## a consumer that forgot to ask.
pub ll_show_src_line := fn(src : ptr(u8), off0 : usize) {
  ## #987 — a name a later pass synthesized for a source call shows that call's line (`ast::span_origin`)
  off := ast::span_origin(off0)
  ## Issue #523 — the same refusal `lower::ctfold::lower_show_src_line` makes, for the same reason and
  ## with the same marker line: a span a parse-time desugar SYNTHESIZED is not a source position
  ## (`ast::span_is_synthetic`), so `src + off` re-forms an AST-arena address and there is no source
  ## line to show. This helper is a DELIBERATE duplicate of lower's (this base module cannot import
  ## `lower` back), so the fact it recovers has to be guarded in both copies; both keep exactly one
  ## `sys_write`, so neither module's reviewed duplicate-decision count moves.
  mut wbase := 0
  mut wn := 0
  if ast::span_is_synthetic(off) {
    m := "<a compiler-synthesized construct: no source line>\n"
    wbase = unchecked bitcast(usize, m.ptr)
    wn = m.len
  } else {
    mut lo : usize = 0
    if off > 4096 { lo = off - 4096 }
    mut s := off
    while s > lo and str_at((src + (s - 1)), 1) != "\n" { s = s - 1 }
    hi := off + 4096
    mut e := off
    while e < hi and str_at((src + e), 1) != "\n" { e = e + 1 }
    mut n := e - s
    if e < hi { n = n + 1 }
    wbase = unchecked bitcast(usize, rt::addr(src, s))
    wn = n
  }
  w := rt::sys_write(1, 2, wbase, wn)
}
pub ll_show_span := fn(src : ptr(u8), s : usize, n : usize) {
  w := rt::sys_write(1, 2, unchecked bitcast(usize, rt::addr(src, s)), n)
}
pub ll_show_str := fn(m : str) {
  w := rt::sys_write(1, 2, unchecked bitcast(usize, m.ptr), m.len)
}

## The LOCATED reject for a bare type name that names a declaration in MORE THAN ONE module and none
## of them on this module's §3 chain. Picking one by declaration order is what produced the measured
## wrong LAYOUT (a sibling's struct sized instead of the ancestor's), so the ambiguity is rejected
## rather than guessed — Types §4.1: a named declaration is NOMINAL, its identity is the declaration.
reject_type_ambiguous := fn(src : ptr(u8), s : usize, n : usize, what : str, nmod : ModSpan) {
  ll_show_src_line(src, s)
  ll_show_str("selfhost: the bare type name `")
  ll_show_span(src, s, n)
  ll_show_str("` on the source line above names a ")
  ll_show_str(what)
  ll_show_str(" declared in MORE THAN ONE module, and Modules §3 lets module `")
  ll_show_span(src, nmod.s, nmod.l)
  ll_show_str("` name none of them.\n")
  panic("selfhost: Modules §3 — a bare type name resolves in the naming module and then UP its ancestor chain, nearest first; a sibling's, a descendant's or an unrelated module's declaration is reachable only through a path, and only when it is `pub`. Types §4.1 makes a named declaration NOMINAL, so picking the first or the last declaration in declaration order would give this reference a DIFFERENT type's layout (a silent wrong size, offset or variant tag): qualify the type with the module path it means.")
}

## Resolve ONE existing module-alias binding (`ser := std::serialize`) used as the head of a

## qualified type path. Different declarations of the same short alias may coexist only when they
## name the same module; conflicting targets are ambiguous and stay unresolved. The returned RHS is
## consumed as a literal module path, never followed again, so alias-of-alias remains unsupported.
pub qualified_module_alias := fn(decls : ptr(rt::Vec), src : ptr(u8), hs : usize, hn : usize) -> LSpan {
  if type_path_head(src, hs, hn).n != 0 { return LSpan(s = 0, n = 0) }
  cnt := rt::vec_len(deref(decls))
  mut rs := 0
  mut rn := 0
  mut ambiguous := false
  th := _fnv_name(src, hs, hn)
  mut jc := lni_lo(decls, cnt, th)
  jce := lni_hi(decls, cnt, th)
  while jc < jce {
    i := lni_at(decls, cnt, jc)
    d := deref(decl_get(decls, i))
    if d.kind == 0 and d.arity == 0 and streq(src, d.name_start, d.name_len, hs, hn) {
      ## #1751: the target is a recorded path (`ser := std::serialize`) or a single module name
      ## (`g := geo`), which the parser keeps as the value `Var` rather than a recorded path.
      mut ts := d.ret_ts
      mut tn := d.ret_tl
      if tn == 0 {
        vsp := at_var_span(d.value)
        ts = vsp.s
        tn = vsp.n
      }
      if tn != 0 {
        if rn == 0 { rs = ts; rn = tn }
        else if not streq(src, rs, rn, ts, tn) { ambiguous = true }
      }
    }
    jc = jc + 1
  }
  if ambiguous { return LSpan(s = 0, n = 0) }
  LSpan(s = rs, n = rn)
}

## PERF: a direct-mapped name-text → decl-index CACHE for the struct/enum decl lookups (the profile's
## hottest scans — O(n_decls) per call, called O(n_fields·n_accesses) times during emit). 1024 buckets,
## keyed by the NAME TEXT (a cheap length+first+last-byte hash; a full streq confirms on hit, so a
## collision just rescans). `src` and the naming module remain in each entry; a declaration-vector
## backing address/count switch invalidates both tables before lookup, so a fresh compile or a pruned
## vector cannot read a stale index. Byte-neutral
## (returns the same index the linear scan would). Uses mut-global ARRAYS (`[0; 1024]` repeat-init —
## verified to work; no-init/containers do not). Bucket empty ⇔ stored name-len 0 (a real name has n>0).
_NCB := 512
pub _name_hash := fn(src : ptr(u8), s : usize, n : usize) -> usize {
  if n == 0 { return 0 }
  bs := bytes(str_at((src + s), n))
  h := unchecked { n * 131 + usize(bs[0]) * 7 + usize(bs[n - 1]) }
  h & 511
}
## RE-KEYED BY THE NAMING MODULE (TYPE-ANCESTOR). The answer now depends on WHO is asking, so a
## bucket keyed by the name text alone would hand one module's answer to another — the exact shape
## `lower::module_const_value` already guards against with its `_mcv_ms`/`_mcv_ml`/`_mcv_ctx` triple,
## copied here. The memoization itself is PRESERVED: these are the profile's hottest scans (O(n_decls)
## per call, O(n_fields x n_accesses) calls per emit), and a linear rescan per query would be a real
## regression on the ~3.5 s `check`. Within one function the naming module is constant, so the hit
## rate is unchanged; only a module SWITCH invalidates the entries of names declared elsewhere.
## SPLIT BY WHETHER A LOWERING MODULE IS PUBLISHED (#1700): the upper 512 buckets hold the answers given
## with one (`layout_bucket`). Without one (sema's `check`) `type_decl_ranked` gives a provisional answer
## for a name several modules declare: it does not follow a projection `(S) := a`. Handed to the lowerer,
## that answer named another module's `S`.
mut _sdc_s : [usize; 1024] = [0; 1024]
mut _sdc_n : [usize; 1024] = [0; 1024]
mut _sdc_src : [usize; 1024] = [0; 1024]
mut _sdc_i : [i64; 1024] = [0; 1024]
mut _sdc_ms : [usize; 1024] = [0; 1024]
mut _sdc_ml : [usize; 1024] = [0; 1024]
mut _sdc_ctx : [bool; 1024] = [false; 1024]
mut _edc_s : [usize; 1024] = [0; 1024]
mut _edc_n : [usize; 1024] = [0; 1024]
mut _edc_src : [usize; 1024] = [0; 1024]
mut _edc_i : [i64; 1024] = [0; 1024]
mut _edc_ms : [usize; 1024] = [0; 1024]
mut _edc_ml : [usize; 1024] = [0; 1024]
mut _edc_ctx : [bool; 1024] = [false; 1024]
## The bucket of a type name in the two tables above, in the half of the question being asked.
layout_bucket := fn(src : ptr(u8), s : usize, n : usize) -> usize {
  h := _name_hash(src, s, n)
  if TRM_SET { return h + 512 }
  h
}

## The two direct-mapped memo tables above answer different kinds, but both answers are indices into
## ONE declaration vector. A vector replacement therefore invalidates BOTH tables as one generation;
## clearing only the stored name lengths is enough to make every old bucket miss. The 1024-word clear is
## paid once per vector switch, while repeated lookups on the same vector keep their O(1) hit path. This
## is deliberately one shared invalidation decision, not a second pair of per-entry vector-key tables.
mut _layout_cache_d : usize = 0
mut _layout_cache_dc : usize = 0
layout_cache_use := fn(decls : ptr(rt::Vec), cnt : usize) {
  dkey := unchecked bitcast(usize, deref(decls).data)
  if _layout_cache_d == dkey and _layout_cache_dc == cnt { return }
  mut i : usize = 0
  while i < 1024 {
    _sdc_n[i] = 0
    _edc_n[i] = 0
    i += 1
  }
  _layout_cache_d = dkey
  _layout_cache_dc = cnt
}

## PERF (name→decl INDEX, perf 2026-08-15): the type-lookup caches above answer a REPEATED lookup O(1),
## but every distinct name still pays one full O(decls) scan — and `brand_underlying` / `alias_rhs` /
## `require_pred` have no cache at all (`brand_underlying` alone was 4.1% of self-build flat time, plus
## its share of `decl_get`/`vec_get`). `LNI` is this module's own copy of the lower's `DNI`: a bucketed
## (CSR) map from a decl-NAME hash to the decl indices carrying it, built once alongside the lower's.
## `LNI_B` holds `LNI_NB + 1` bucket boundaries, `LNI_L` the `LNI_N` decl indices grouped by bucket and
## kept in INCREASING order within a bucket, so a candidate walk visits the same decls in the same ORDER
## as the full scan (last-match resolution unchanged). `streq` stays the ARBITER — the index only NARROWS
## the candidate set, so a bucket collision costs a wasted candidate and nothing else. When the index is
## not live (`LNI_N != cnt` or its declaration-vector backing address differs) the cursors degrade to
## `[0, cnt)` and `lni_at` is the identity: the original full scan. The module keeps its OWN hash +
## arrays (rather than importing the lower's) because the import edge runs lower → lower_layout, and a
## stale/foreign hash would be a correctness hazard.
mut LNH : usize = 0
mut LNI_B : usize = 0
mut LNI_L : usize = 0
mut LNI_NB : usize = 0
mut LNI_N : usize = 0
mut LNI_D : usize = 0
## FNV-1a of the name text — the STRONG hash the index buckets on (the type-lookup caches above keep
## their own cheap length+first+last-byte hash, which is far too weak to bucket a whole decl table).
_fnv_name := fn(src : ptr(u8), s : usize, n : usize) -> usize {
  w := str_at((src + s), n)
  mut h : usize = 1469598103934665603
  mut i : usize = 0
  while i < n {
    unchecked { h = (h ^ usize(bytes(w)[i])) * 1099511628211 }
    i = i + 1
  }
  h
}
## The hash of a name's text as the index buckets it, for a cursor walk outside this module.
pub lni_hash := fn(src : ptr(u8), s : usize, n : usize) -> usize { _fnv_name(src, s, n) }
lni_live := fn(decls : ptr(rt::Vec), cnt : usize) -> bool {
LNI_B != 0 and LNI_N == cnt and LNI_D == unchecked bitcast(usize, deref(decls).data)
}
pub lni_lo := fn(decls : ptr(rt::Vec), cnt : usize, th : usize) -> usize {
if lni_live(decls, cnt) == false { return 0 }
rt::rec_get(unchecked bitcast(ptr(mut u8), LNI_B), th & (LNI_NB - 1))
}
pub lni_hi := fn(decls : ptr(rt::Vec), cnt : usize, th : usize) -> usize {
if lni_live(decls, cnt) == false { return cnt }
rt::rec_get(unchecked bitcast(ptr(mut u8), LNI_B), (th & (LNI_NB - 1)) + 1)
}
pub lni_at := fn(decls : ptr(rt::Vec), cnt : usize, j : usize) -> usize {
if lni_live(decls, cnt) == false { return j }
rt::rec_get(unchecked bitcast(ptr(mut u8), LNI_L), j)
}
## true → decl `i` CANNOT carry the target name hash `th` (a bucket collision, or a stale/absent index),
## so the caller may skip it without `decl_get`/`streq`. Conservative: false whenever the index is not
## live, so a real candidate is never hidden.
lni_skip := fn(decls : ptr(rt::Vec), cnt : usize, i : usize, th : usize) -> bool {
if lni_live(decls, cnt) == false { return false }
rt::rec_get(unchecked bitcast(ptr(mut u8), LNH), i) != th
}
## Build `LNH` + the `LNI` buckets over `decls`. Called from `lower::decl_index::build_decl_name_hash` (once per
## `emit_program`, after lambda lifting finalizes `decls`) so both indexes cover the same decl vector, and
## from `sema::check_program` for the check alone.
pub build_layout_name_index := fn(decls : ptr(rt::Vec), src : ptr(u8), in out mar : rt::Arena) {
  cnt := rt::vec_len(deref(decls))
  base := rt::bump(mar, cnt * 8 + 8)
  mut i : usize = 0
  while i < cnt {
    d := deref(decl_get(decls, i))
    rt::rec_set(unchecked bitcast(ptr(mut u8), base), i, _fnv_name(src, d.name_start, d.name_len))
    i = i + 1
  }
  mut nb : usize = 64
  while nb < cnt * 2 { nb = nb * 2 }
  bb := rt::bump(mar, nb * 8 + 16)
  cur := rt::bump(mar, nb * 8 + 16)
  lb := rt::bump(mar, cnt * 8 + 8)
  mut b : usize = 0
  while b < nb + 1 {
    rt::rec_set(unchecked bitcast(ptr(mut u8), bb), b, 0)
    rt::rec_set(unchecked bitcast(ptr(mut u8), cur), b, 0)
    b = b + 1
  }
  i = 0
  while i < cnt {
    h := rt::rec_get(unchecked bitcast(ptr(mut u8), base), i) & (nb - 1)
    rt::rec_set(unchecked bitcast(ptr(mut u8), bb), h + 1, rt::rec_get(unchecked bitcast(ptr(mut u8), bb), h + 1) + 1)
    i = i + 1
  }
  b = 1
  while b < nb + 1 {
    rt::rec_set(unchecked bitcast(ptr(mut u8), bb), b, rt::rec_get(unchecked bitcast(ptr(mut u8), bb), b) + rt::rec_get(unchecked bitcast(ptr(mut u8), bb), b - 1))
    b = b + 1
  }
  i = 0
  while i < cnt {
    h := rt::rec_get(unchecked bitcast(ptr(mut u8), base), i) & (nb - 1)
    p := rt::rec_get(unchecked bitcast(ptr(mut u8), bb), h) + rt::rec_get(unchecked bitcast(ptr(mut u8), cur), h)
    rt::rec_set(unchecked bitcast(ptr(mut u8), lb), p, i)
    rt::rec_set(unchecked bitcast(ptr(mut u8), cur), h, rt::rec_get(unchecked bitcast(ptr(mut u8), cur), h) + 1)
    i = i + 1
  }
  LNH = base
LNI_B = bb
LNI_L = lb
LNI_NB = nb
LNI_N = cnt
LNI_D = unchecked bitcast(usize, deref(decls).data)
  build_projection_index(decls, src)
}
## THE NAMES A PROJECTION LISTS (#1839). A projection `(A, B) := M` is one nameless declaration whose names exist
## only in its text, so asking whether a module lists a name read the text of every projection, for every
## enclosing scope of every type lookup: about half the time of a self-build. This index, live exactly when
## `LNI` is, maps a listed name to its projections: `PNI_H` holds per bucket an entry number plus one, `PNI_E`
## three words per entry: the next entry of the bucket plus one, the name's hash, the projection's index.
mut PNI_H : rt::WTab = rt::WTab(0)
mut PNI_HC : rt::Words = rt::Words(0)
mut PNI_E : rt::WTab = rt::WTab(0)
mut PNI_EC : rt::Words = rt::Words(0)
mut PNI_NB : usize = 0
## Whether `d` is the parser's nameless marker of a projection, its `ret` span the verbatim text.
is_projection := fn(d : Decl) -> bool {
  d.kind == DECL_KIND_VALUE and d.name_len == 0 and not d.is_fn and d.arity == 0 and d.ret_tl != 0
}
build_projection_index := fn(decls : ptr(rt::Vec), src : ptr(u8)) {
  cnt := rt::vec_len(deref(decls))
  mut names : usize = 0
  for i in 0..cnt {
    d := deref(decl_get(decls, i))
    if is_projection(d) { names += projection_names(src, d, i, 0, false) }
  }
  mut nb : usize = 64
  while nb < names * 2 { nb = nb * 2 }
  mut hb := PNI_H
  mut hc := PNI_HC
  rt::wtab_reserve(hb, hc, rt::wtab_words(0, 1), rt::wtab_words(nb, 1))
  PNI_H = hb
  PNI_HC = hc
  mut eb := PNI_E
  mut ec := PNI_EC
  rt::wtab_reserve(eb, ec, rt::wtab_words(0, 3), rt::wtab_words(names + 1, 3))
  PNI_E = eb
  PNI_EC = ec
  PNI_NB = nb
  for b in 0..nb { rt::wtab_set(PNI_H, rt::wtab_at(b, 1, 0), 0) }
  ## last declaration first, each entry put at the front of its bucket: a walk meets them in order
  mut at : usize = 0
  mut j : usize = cnt
  while j > 0 {
    j -= 1
    d := deref(decl_get(decls, j))
    if is_projection(d) { at += projection_names(src, d, j, at, true) }
  }
}
## How many names the projection `d`, declaration `i`, lists; with `put`, each is entered from entry `at` on.
projection_names := fn(src : ptr(u8), d : Decl, i : usize, at : usize, put : bool) -> usize {
  pl : Option(ast::ProjList) = ast::proj_list(src, d.ret_ts, d.ret_tl)
  mut n : usize = 0
  match pl {
    Some(l) => {
      mut m := ast::proj_name_next(src, l.le, l.ls)
      while m.n != 0 {
        if put { projection_put(at + n, _fnv_name(src, m.s, m.n), i) }
        n += 1
        m = ast::proj_name_next(src, l.le, m.s + m.n)
      }
    }
    None => {}
  }
  n
}
projection_put := fn(e : usize, th : usize, i : usize) {
  b := rt::wtab_at(th & (PNI_NB - 1), 1, 0)
  rt::wtab_set(PNI_E, rt::wtab_at(e, 3, 0), rt::wtab_get(PNI_H, b))
  rt::wtab_set(PNI_E, rt::wtab_at(e, 3, 1), th)
  rt::wtab_set(PNI_E, rt::wtab_at(e, 3, 2), i)
  rt::wtab_set(PNI_H, b, e + 1)
}
## Forget the index: every cursor covers all declarations again until the next build.
pub drop_layout_name_index := fn() { LNI_B = 0 }

## ---- the shared RANKED selector ----------------------------------------------------------------
## The declaration of kind `k` (2 = struct, 3 = enum OR raw union) whose TYPE tail-name matches, as
## seen from the module that SPELLS the name (`type_naming_at`, #1734). Preference order, applied
## once for every type-shaped query so struct, enum, union, alias, brand and `@require` cannot
## disagree with one another:
##
##   (1) a QUALIFIED spelling names its module outright (Modules §2), its head resolved scope by scope
##       from the spelling module (`qualified_decl_near`, #2216), then read as a whole path —
##       nominal identity beats every rank, and it is what keeps `rt::Arena` off `base::alloc`'s same-named struct;
##   (2) the §3 chain — this module, then its ancestors NEAREST-first (`type_mod_rank_in`), which
##       puts the last-segment lib-path head match below the chain;
##   (3) no naming module published (an early pass) OR the name has exactly ONE declaration in the
##       whole program: the historical answer stands. Both are PRESERVED DELIBERATELY — the second is
##       the unique-declaration leniency the tree leans on for every ambient prelude type;
##   (4) a qualified head that is a one-level module ALIAS (`strbuf := rt` -> `strbuf::StrBuf`) — taken
##       right after (1), since the alias is erased (#1751);
##   (5) the naming module SAID which module it means (Modules §4.1.1: `(A, B) := M`, `T := M::T`);
##   (6) otherwise the reference is genuinely unanswerable -> LOCATED REJECT, never "pick one".
type_decl_ranked := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize, k : usize, what : str) -> i64 {
  cnt := rt::vec_len(deref(decls))
  nm := name_tail(src, s, n)
  qh := type_path_head(src, s, n)
  ## #1734: ranked from the module that SPELLS the name, not the one being lowered.
  nmod := type_naming_at(src, s)
  mut res := 0 - 1
  mut hits := 0
  mut best := 0 - 1
  mut besti := 0 - 1
  mut qi := 0 - 1
  mut prel := 0 - 1
  mut anypub := false
  th := _fnv_name(src, nm.s, nm.n)
  mut jc := lni_lo(decls, cnt, th)
  jce := lni_hi(decls, cnt, th)
  mut i := 0
  while jc < jce {
    i = lni_at(decls, cnt, jc)
    jc = jc + 1
    if lni_skip(decls, cnt, i, th) == false {
      d := deref(decl_get(decls, i))
      if usize(d.kind) == k and streq(src, d.name_start, d.name_len, nm.s, nm.n) {
        res = i64(i)
        hits = hits + 1
        r := type_mod_rank_in(src, d.mod_start, d.mod_len, nmod)
        if r > best { best = r ; besti = i64(i) }
        if qh.n == 0 and r < 0 and type_prelude_answers(src, s, d.mod_start, d.mod_len) { prel = i64(i) }
        if qh.n != 0 and type_module_eq(src, d.mod_start, d.mod_len, qh.s, qh.n) { qi = i64(i) }
        if lower_attrs::decl_is_pub(src, d.name_start) { anypub = true }
      }
    }
  }
  if qh.n != 0 {
    hi := qualified_decl_near(decls, src, s, nm, qh, u8(k), u8(k))
    if hi >= 0 { return hi }
  }
  if qi >= 0 { return qi }
  ## (1b) #1751 — a qualified head that is a module ALIAS (`g := geo`, then `g::S`) names the aliased
  ## module just as outright (Modules §4.1, §4.2: an alias is erased), so it is followed beside (1),
  ## above the §3 rank and whether or not a lowering module is published. It used to be followed only
  ## late, with a lowering module published and the name declared twice; sema's `check` never got
  ## there and answered the LAST same-named declaration, so `g::S(…)` took a later module's `S` layout
  ## on every backend.
  if qh.n != 0 {
    ah := qualified_module_alias(decls, src, qh.s, qh.n)
    if ah.n != 0 {
      ai := type_decl_in_module(decls, src, nm.s, nm.n, k, ah.s, ah.n)
      if ai >= 0 { return ai }
    }
    ## #1851: a type argument the compiler spelled (`lower::push_targ_spelled`) carries the module that
    ## declares it. When that module's own declaration is of another kind (a brand `k::Id` beside a struct
    ## `m::Id`), the name is not the other module's type.
    if not spelled_in_file(src, s) {
      td := targ_decl_by_name(decls, src, s, n)
      if td >= 0 and usize(deref(decl_get(decls, usize(td))).kind) != k { return 0 - 1 }
    }
  }
  if besti >= 0 { return besti }
  ## #1851: a brand the spelling module can name IS what the bare name means there (Modules §3), so the one
  ## struct or enum of that name in a module it cannot name must not answer for it below.
  if qh.n == 0 and brand_named_here(decls, src, s, n, nmod) { return 0 - 1 }
  ## The name is the program's own type of ANOTHER kind, so no declaration of this kind answers it.
  own : Option(usize) = own_over_prelude(decls, src, s, n)
  match own {
    Some(oi) => {
      if usize(deref(decl_get(decls, oi)).kind) != k { return 0 - 1 }
      return i64(oi)
    }
    None => {}
  }
  ## No lowering module published (sema's `check`, an early pass): the historical answer, so the
  ## checker's own located diagnostic speaks rather than this layout reject. Ranking above still
  ## used the spelling module (#1734).
  if TRM_SET == false { return res }
  mut nmod_s := ModSpan(s = 0, l = 0)
  match nmod {
    Some(m) => { nmod_s = m }
    None => { return res }
  }
  if hits <= 1 { return res }
  bi := binding_type_idx(decls, src, nm.s, nm.n, k)
  if bi >= 0 { return bi }
  ## (5b) The base prelude is available everywhere (Stdlib §1): a bare `Option` that nothing on the chain
  ## declares or binds is the prelude's, not that of an unrelated module.
  if prel >= 0 { return prel }
  ## (6) At least one candidate is `pub`. §3 makes a `pub` declaration reachable from anywhere
  ## THROUGH A PATH, so a reference that reaches here MAY be a legitimate qualified one whose head
  ## was lost before the query: the parser keeps only the last segment of a qualified VALUE path, and
  ## `qualified_enum_decl_of`s own header records that carrying the head through every qualified
  ## annotation is a broader namespace migration than this lane. Rejecting here would refuse
  ## `Result(usize, codec::Error)` in a program that ALSO declares a `pub Error` elsewhere — a legal
  ## program (e2e `qualified_generic_package`, measured 42 before and 1 after a hard reject). So the
  ## historical tail-only answer stands and `scripts/type_module_check.sh` REPORTS the pair instead.
  if anypub { return res }
  ## (7) Every candidate is NON-`pub`: §3 makes each one unnameable from here in ANY spelling, so no
  ## path could have meant it and no head can have been lost. The reference is unanswerable.
  reject_type_ambiguous(src, s, n, what, nmod_s)
  0 - 1
}

## The kind-`k` declaration of tail name `[ns, nl)` in a NAMED module `[hs, hl)`, or -1. Used by the
## qualified-alias and binding fallbacks above; module comparison is segment-aware plus the same
## last-segment lib-path leniency, so a bound short head still reaches the mangled module.
type_decl_in_module := fn(decls : ptr(rt::Vec), src : ptr(u8), ns : usize, nl : usize, k : usize, hs : usize, hl : usize) -> i64 {
  if nl == 0 { return 0 - 1 }
  if hl == 0 { return 0 - 1 }
  cnt := rt::vec_len(deref(decls))
  th := _fnv_name(src, ns, nl)
  mut res := 0 - 1
  mut jc := lni_lo(decls, cnt, th)
  jce := lni_hi(decls, cnt, th)
  mut i := 0
  while jc < jce {
    i = lni_at(decls, cnt, jc)
    jc = jc + 1
    if lni_skip(decls, cnt, i, th) == false {
      d := deref(decl_get(decls, i))
      if usize(d.kind) == k and streq(src, d.name_start, d.name_len, ns, nl)
         and type_mod_head_matches(src, d.mod_start, d.mod_len, hs, hl) { res = i64(i) }
    }
  }
  res
}
## The first offset at or after `from` that is not a space.
pub ll_skip_blanks := fn(src : ptr(u8), from : usize) -> usize {
  mut p := from
  while str_at((src + p), 1) == " " { p += 1 }
  p
}

## Is byte `i` an identifier byte? (the projection-list scan below needs it)
pub ll_ident_byte := fn(src : ptr(u8), i : usize) -> bool {
  b := bytes(str_at((src + i), 1))[0]
  (b >= 48 and b <= 57) or (b >= 65 and b <= 90) or (b >= 97 and b <= 122) or b == 95
}

## The module-path HEAD a listed member projection `(A, B, ...) := M` (the verbatim span `[rs, rl)`)
## gives the name `[ns, nl)`, or 0/0 when the list does not contain it. The type twin of
## `lower::projection_head_for`, local here to keep the lower -> lower_layout edge acyclic.
ll_projection_head_for := fn(src : ptr(u8), rs : usize, rl : usize, ns : usize, nl : usize) -> LSpan {
  h := ast::proj_head_of(src, rs, rl, ns, nl)
  LSpan(s = h.s, n = h.n)
}

## Modules §4.1/§4.1.1 — the declaration a BINDING in the PUBLISHED naming module gives the bare type
## name `[ns, nl)`, or -1. Two spellings bind a NAME: a listed member projection `(A, B, ...) := M`
## (the parser's nameless kind-0 marker whose `ret` span is the verbatim source) and a single alias
## `T := M::T` (a named kind-0 decl whose `ret` span is the qualified RHS path). This is what makes
## `lower_layout`'s `(Decl, Expr, FieldDecl, Param) := ast` mean `ast`'s declarations rather than a
## declaration-order lottery. Consulted ONLY after the §3 ranking found nothing AND the name is
## declared in more than one module, i.e. only on the path that used to guess.
binding_type_idx := fn(decls : ptr(rt::Vec), src : ptr(u8), ns : usize, nl : usize, k : usize) -> i64 {
  if nl == 0 { return 0 - 1 }
  ## #1734: the binding is looked up in the module that spells `[ns, ns+nl)`.
  mut nmod := ModSpan(s = 0, l = 0)
  nmo := type_naming_at(src, ns)
  match nmo {
    Some(m) => { nmod = m }
    None => { return 0 - 1 }
  }
  if nmod.l == 0 { return 0 - 1 }
  cnt := rt::vec_len(deref(decls))
  mut hs := 0
  mut hl := 0
  mut ts := ns
  mut tl := nl
  mut i : usize = 0
  while i < cnt {
    d := deref(decl_get(decls, i))
    if d.is_fn == false and d.kind == 0 and d.arity == 0 and d.ret_tl != 0
       and type_module_eq(src, d.mod_start, d.mod_len, nmod.s, nmod.l) {
      if d.name_len == 0 {
        pr := ll_projection_head_for(src, d.ret_ts, d.ret_tl, ns, nl)
        if pr.n != 0 { hs = pr.s; hl = pr.n; ts = ns; tl = nl }
      } else {
        if streq(src, d.name_start, d.name_len, ns, nl) {
          qhh := type_path_head(src, d.ret_ts, d.ret_tl)
          if qhh.n != 0 {
            rt2 := name_tail(src, d.ret_ts, d.ret_tl)
            hs = qhh.s; hl = qhh.n; ts = rt2.s; tl = rt2.n
          }
        }
      }
    }
    i += 1
  }
  if hl == 0 { return 0 - 1 }
  type_decl_in_module(decls, src, ts, tl, k, hs, hl)
}

## A bare ENUM reference is unsafe when more than one same-named nominal enum exists and none is
## reachable from the naming module's §3 chain. `type_decl_ranked` historically keeps the last
## public candidate for a qualified generic annotation whose head was lost by the parser; that
## compatibility fallback is not safe for a VARIANT lookup, because an absent variant becomes -1
## and is emitted as a real discriminant. Keep the broad resolver unchanged, but make this seam
## fail-loud before `variant_index` can turn the ambiguity into a value. A module-qualified span,
## an in-scope candidate, a §4.1 binding or the prelude's own declaration (`type_decl_ranked`'s 5b) is
## already enough identity and stays accepted.
enum_ref_ambiguous := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize) -> bool {
  type_ref_ambiguous(decls, src, s, n, DECL_KIND_ENUM)
}
## The same question for a declaration of kind `k` (`DECL_KIND_STRUCT` or `DECL_KIND_ENUM`): true for
## every bare reference `type_decl_ranked` would reject, and for the public ones it answers by
## declaration order, so asking first never reaches the reject.
type_ref_ambiguous := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize, k : u8) -> bool {
  if type_path_head(src, s, n).n != 0 { return false }
  if TRM_SET == false { return false }
  nmod := type_naming_at(src, s)
  nm := name_tail(src, s, n)
  cnt := rt::vec_len(deref(decls))
  th := _fnv_name(src, nm.s, nm.n)
  mut hits := 0
  mut best := 0 - 1
  mut prelude_has := false
  mut j := lni_lo(decls, cnt, th)
  je := lni_hi(decls, cnt, th)
  while j < je {
    i := lni_at(decls, cnt, j)
    j = j + 1
    if lni_skip(decls, cnt, i, th) == false {
      d := deref(decl_get(decls, i))
      if d.kind == k and streq(src, d.name_start, d.name_len, nm.s, nm.n) {
        hits = hits + 1
        r := type_mod_rank_in(src, d.mod_start, d.mod_len, nmod)
        if r > best { best = r }
        if r < 0 and type_prelude_answers(src, s, d.mod_start, d.mod_len) { prelude_has = true }
      }
    }
  }
  if hits <= 1 or best >= 0 or prelude_has { return false }
  if type_name_bound(decls, src, s, n) { return false }   ## an alias or a projection names it (#1839)
  binding_type_idx(decls, src, nm.s, nm.n, usize(k)) < 0
}

## Whether every struct and enum name in the type span `[s, s+n)` — its base name and, to `depth` levels,
## the names in its type arguments — means the SAME declaration from the published naming module as from
## module `[ms, ms+ml)`, where the span is written. The shared-IR builder asks this of a callee's
## signature before an IR-built call: it resolves the callee's result and parameter types, and the
## payloads it binds out of them, from the CALLER's module, and Modules §3 answers a bare name where it
## is written. A name that is ambiguous from here answers false without resolving it, because resolving
## it rejects (`type_decl_ranked`), and so does a name the two modules resolve to two declarations: in
## either case the caller is not built, rather than built against another module's type (#1731's
## review, B1). The same module, or no published module, answers true: nothing to compare.
pub type_span_resolves_alike := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize, ms : usize, ml : usize, depth : usize) -> bool {
  if n == 0 or TRM_SET == false { return true }
  if ml == TRM_L and type_module_eq(src, ms, ml, TRM_S, TRM_L) { return true }
  ## `ptr(mut P)`'s argument is spelled `mut P`: the name is `P`.
  if n > 4 and str_at((src + s), 4) == "mut " { return type_span_resolves_alike(decls, src, s + 4, n - 4, ms, ml, depth) }
  bn := base_type_name(src, s, n)
  if type_ref_ambiguous(decls, src, bn.s, bn.n, DECL_KIND_STRUCT) or type_ref_ambiguous(decls, src, bn.s, bn.n, DECL_KIND_ENUM) { return false }
  hs := struct_decl_of(decls, src, bn.s, bn.n)
  he := qualified_enum_decl_of(decls, src, bn.s, bn.n)
  sv := enter_decl_module(ms, ml)
  ts := struct_decl_of(decls, src, bn.s, bn.n)
  te := qualified_enum_decl_of(decls, src, bn.s, bn.n)
  leave_decl_module(sv)
  if hs != ts or he != te { return false }
  if depth == 0 { return typearg_at(src, bn.s, bn.n, 0).n == 0 }
  mut k : usize = 0
  loop {
    ta := typearg_at(src, bn.s, bn.n, k)
    if ta.n == 0 { break }
    if not type_span_resolves_alike(decls, src, ta.s, ta.n, ms, ml, depth - 1) { return false }
    k = k + 1
  }
  true
}

## Whether two spans of one text carry the same module-path head (`type_path_head`, which reads a
## qualifier the parser left only in the adjacent source). The resolver caches below key a line on the
## span's text and naming module; without the head, the tail `Node` of `m::Node` and a bare `Node` in
## the same module shared a line, so the first answer (`m`'s struct) was every later one's, and the
## root's struct was read with `m`'s layout (#1808, a wrong value).
same_path_head := fn(src : ptr(u8), as_ : usize, an : usize, bs : usize, bn : usize) -> bool {
  if as_ == bs and an == bn { return true }
  ha := type_path_head(src, as_, an)
  hb := type_path_head(src, bs, bn)
  if ha.n != hb.n { return false }
  ha.n == 0 or streq(src, ha.s, ha.n, hb.s, hb.n)
}

## Find the kind-2 (struct) `Decl` whose TYPE name matches `[s, s+n)` (by tail name, so a
## qualified `mod::P` resolves to struct `P`); returns its index in the decl vector, or -1 if
## none. Used to resolve a struct local's layout (field list). Candidates are ordered by
## `type_decl_ranked` (Modules §3), so a SIBLING's same-named struct can no longer win by sorting
## last in declaration order.
pub struct_decl_of := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize) -> i64 {
  ## unchecked-ok: the cache keys on the source's address, compared and stored as a word.
  srcw := unchecked bitcast(usize, src)
  h := layout_bucket(src, s, n)
  cnt := rt::vec_len(deref(decls))
  layout_cache_use(decls, cnt)
  ## #1734: the cache is keyed by the naming module of THIS span, which is what the answer depends on.
  nmod := type_naming_at(src, s)
  if _sdc_n[h] == n and _sdc_src[h] == srcw and naming_hit(src, nmod, _sdc_ctx[h], _sdc_ms[h], _sdc_ml[h])
     and streq(src, _sdc_s[h], _sdc_n[h], s, n) and same_path_head(src, _sdc_s[h], _sdc_n[h], s, n) { return _sdc_i[h] }
  tn : TypeName = type_name_of(decls, src, s, n)
  mut res := 0 - 1
  match tn {
    TypeName::Decl(i) => { res = decl_index_of_kind(decls, i, DECL_KIND_STRUCT) }
    TypeName::Path(ps, pn) => { res = struct_decl_by_rank(decls, src, ps, pn) }
    TypeName::Free => { res = struct_decl_by_rank(decls, src, s, n) }
  }
  _sdc_s[h] = s; _sdc_n[h] = n; _sdc_src[h] = srcw; _sdc_i[h] = res
  match nmod {
    Some(m) => { _sdc_ms[h] = m.s; _sdc_ml[h] = m.l; _sdc_ctx[h] = true }
    None => { _sdc_ms[h] = 0; _sdc_ml[h] = 0; _sdc_ctx[h] = false }
  }
  res
}
## The struct a name means that no module of its §3 chain binds (an ambient prelude name, a library path),
## and in a pass with no naming module: the ranked struct of the name, else the target of an alias of it.
struct_decl_by_rank := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize) -> i64 {
  cnt := rt::vec_len(deref(decls))
  nmod := type_naming_at(src, s)
  nm := name_tail(src, s, n)
  sqh := type_path_head(src, s, n)
  mut res := type_decl_ranked(decls, src, s, n, 2, "struct")
  mut alias_ts := 0
  mut alias_tl := 0
  mut a_best := 0 - 1
  th := _fnv_name(src, nm.s, nm.n)
  mut jc := lni_lo(decls, cnt, th)
  jce := lni_hi(decls, cnt, th)
  mut i := 0
  while jc < jce {
    i = lni_at(decls, cnt, jc)
    jc = jc + 1
    if lni_skip(decls, cnt, i, th) == false {
    d := deref(decl_get(decls, i))
    ## a TYPE ALIAS (kind 0 with a recorded RHS path, `String := strbuf::StrBuf`) — remember its
    ## target so an unmatched name can be followed to the aliased struct (one level, below). The
    ## alias declarations are ranked by the SAME §3 rule as the struct itself: an ancestor's alias
    ## shadows an unrelated module's same-named one instead of losing to declaration order.
    if d.kind == 0 and d.ret_tl != 0 and streq(src, d.name_start, d.name_len, nm.s, nm.n) {
      ar := alias_cand_rank(src, d.mod_start, d.mod_len, nmod, sqh)
      if ar >= a_best { a_best = ar; alias_ts = d.ret_ts; alias_tl = d.ret_tl }
    }
    ## a GENERIC-INSTANCE type alias (TYP-10 slice C, `u128 := uint(128)`, Types §7) — the same
    ## one-level follow, keyed on the parser-recorded alias span: its BASE HEAD names the aliased
    ## generic struct (`uint`). (`alias_rhs` below recovers the FULL span, value args included.)
    if d.kind == 0 and d.alias_tl != 0 and streq(src, d.name_start, d.name_len, nm.s, nm.n) {
      ar2 := alias_cand_rank(src, d.mod_start, d.mod_len, nmod, sqh)
      if ar2 >= a_best {
        abh := base_type_name(src, d.alias_ts, d.alias_tl)
        a_best = ar2; alias_ts = abh.s; alias_tl = abh.n
      }
    }
    }
  }
  ## no direct struct of this name, but the name is a type alias -> resolve its RHS (tail name).
  if res < 0 and alias_tl != 0 { res = type_decl_ranked(decls, src, alias_ts, alias_tl, 2, "struct") }
  res
}

## Whether the name `[s, s+n)` resolves to a generic struct or enum.
names_generic_type := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize) -> bool {
  si := struct_decl_of(decls, src, s, n)
  if si >= 0 {
    sd := deref(decl_get(decls, usize(si)))
    if sd.is_generic { return true }
  }
  ei := enum_decl_of(decls, src, s, n)
  if ei < 0 { return false }
  ed := deref(decl_get(decls, usize(ei)))
  ed.is_generic
}

## The GENERIC-INSTANCE span a TYPE-ALIAS name `[s, s+n)` stands for (TYP-10 slice C, Types §7:
## `u128 ≡ uint(128)`), or `[s, s+n)` UNCHANGED when the name is not such an alias. The parser
## records the RHS span of a `Name := ident(…)` value decl in `alias_ts`/`alias_tl`; this resolver
## fires ONLY when the RHS's base head resolves to a GENERIC struct type-function — so the span a
## plain `x := f(1)` global also records is inert (its head is no struct). Unlike `struct_decl_of`'s
## one-level follow (which yields the aliased DECL), this returns the alias's FULL source span —
## `uint(128)` — so a comptime VALUE argument is recoverable from it by `typearg_at` (a bare
## use-site `u128` carries no `(128)`). Consulted at every point a comptime-value-generic instance
## span is consumed: `ct_arr_len` (layout) and the lower's generic-operator route (operand head +
## comptime binding). One level only — an alias-of-alias is out of scope.
pub alias_rhs := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize) -> LSpan {
  bo : Option(u64) = type_name_decl(decls, src, s, n)
  match bo {
    Some(bi) => {
      bd := deref(decl_get(decls, usize(bi)))
      if bd.kind == DECL_KIND_VALUE and bd.arity == 0 and bd.alias_tl != 0 {
        gh := base_type_name(src, bd.alias_ts, bd.alias_tl)
        if names_generic_type(decls, src, gh.s, gh.n) { return LSpan(s = bd.alias_ts, n = bd.alias_tl) }
      }
      return LSpan(s = s, n = n)
    }
    None => {}
  }
  cnt := rt::vec_len(deref(decls))
  nm := name_tail(src, s, n)
  nmod := type_naming_at(src, s)
  rqh := type_path_head(src, s, n)
  mut rs := s
  mut rn := n
  ## Modules §3: the alias declarations of one name are ranked, so an unrelated module's same-named
  ## generic alias cannot supply the RHS by sorting last. `>=` keeps the last of EQUAL-rank
  ## candidates, which is the historical last-wins answer whenever no naming module is published.
  mut a_best := 0 - 1
  th := _fnv_name(src, nm.s, nm.n)
  mut jc := lni_lo(decls, cnt, th)
  jce := lni_hi(decls, cnt, th)
  mut i := 0
  while jc < jce {
    i = lni_at(decls, cnt, jc)
    jc = jc + 1
    d := deref(decl_get(decls, i))
    if d.kind == 0 and d.alias_tl != 0 and streq(src, d.name_start, d.name_len, nm.s, nm.n)
       and alias_cand_rank(src, d.mod_start, d.mod_len, nmod, rqh) >= a_best {
      a_best = alias_cand_rank(src, d.mod_start, d.mod_len, nmod, rqh)
      bh := base_type_name(src, d.alias_ts, d.alias_tl)
      ## A generic enum alias keeps the full RHS just like a generic struct alias. Without this,
      ## `R := Result(u64, E)` loses the comptime arguments at every bare `R` use site.
      if names_generic_type(decls, src, bh.s, bh.n) { rs = d.alias_ts; rn = d.alias_tl }
    }
    i += 1
  }
  LSpan(s = rs, n = rn)
}

## Resolve a NOMINAL BRAND name `[s, s+n)` (`Id := brand(U)`, parsed as a kind-0 decl MARKED by
## `arity == 1`, its underlying type span in ret_ts/ret_tl) to its underlying type span `U`.
## Returns `{0, 0}` if the name is not a brand. So the lower can peel `Id(v)` construction and a
## scalar conversion `u64(id)` to the underlying — the brand is a compile-time nominal wrapper with
## the underlying's exact runtime representation. Resolved by tail name (a qualified
## `mod::Id` still finds the brand decl).
pub brand_underlying := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize) -> LSpan {
  t : TypeName = type_name_at(decls, src, s, n, false)
  match t {
    TypeName::Decl(i) => {
      bd := deref(decl_get(decls, i))
      if bd.kind == DECL_KIND_VALUE and bd.arity == 1 { return LSpan(s = bd.ret_ts, n = bd.ret_tl) }
      return LSpan(s = 0, n = 0)
    }
    ## an alias of a library's type: its path is ranked; an alias of a builtin is no brand
    TypeName::Path(ps, pn) => {
      if type_path_head(src, ps, pn).n == 0 { return LSpan(s = 0, n = 0) }
      return brand_by_rank(decls, src, ps, pn)
    }
    TypeName::Free => { return brand_by_rank(decls, src, s, n) }
  }
}
## The underlying type of the best-ranked brand a name no module of its chain binds can mean.
brand_by_rank := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize) -> LSpan {
  cnt := rt::vec_len(deref(decls))
  nm := name_tail(src, s, n)
  bqh := type_path_head(src, s, n)
  nmod := type_naming_at(src, s)
  mut best := 0 - 1
  mut found := false
  mut rs := 0
  mut rn := 0
  th := _fnv_name(src, nm.s, nm.n)
  mut jc := lni_lo(decls, cnt, th)
  jce := lni_hi(decls, cnt, th)
  mut i := 0
  while jc < jce {
    i = lni_at(decls, cnt, jc)
    jc = jc + 1
    if lni_skip(decls, cnt, i, th) == false {
      d := deref(decl_get(decls, i))
      ## Modules §3: rank the candidates instead of taking the FIRST in declaration order. A brand
      ## is a nominal wrapper, so an unrelated module's same-named brand must not supply
      ## the underlying type. `>=` keeps the last of equal-rank candidates, i.e. the historical
      ## answer (the FIRST match) whenever no naming module is published (every rank -1).
      if d.kind == 0 and d.arity == 1 and d.ret_tl != 0 and streq(src, d.name_start, d.name_len, nm.s, nm.n) {
        r := alias_cand_rank(src, d.mod_start, d.mod_len, nmod, bqh)
        if r > best or found == false { best = r; found = true; rs = d.ret_ts; rn = d.ret_tl }
      }
    }
  }
  if found { return LSpan(s = rs, n = rn) }
  LSpan(s = 0, n = 0)
}

## Count the fields of a struct (length of its arena-linked `FieldDecl` list).
pub struct_nfields := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize, a : rt::Arena) -> usize {
  di := struct_decl_of(decls, src, s, n)
  if di < 0 { return 0 }
  d := deref(decl_at(Decl, rt::vec_get(deref(decls), usize(di))))
  mut f := d.fields_head
  mut cnt : usize = 0
  loop {
    match f {
      Some(fq) => {
        fd := deref(fld_p(fq))
        cnt += 1
        f = fd.next
      }
      None => { break }
    }
  }
  cnt
}

## Resolve a field NAME span to its declaration-order index within struct `[s, s+n)`
## (0-based; -1 if not found). The byte offset of the field is `index * 8` (the word-sized
## layout simplification), so `p.f` lives at slot `base_off + index`.
pub field_index := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize, fs : usize, fl : usize, a : rt::Arena) -> i64 {
  di := struct_decl_of(decls, src, s, n)
  if di < 0 { return -1 }
  d := deref(decl_at(Decl, rt::vec_get(deref(decls), usize(di))))
  mut f := d.fields_head
  mut idx := 0
  mut res := -1
  loop {
    match f {
      Some(fq) => {
        fd := deref(fld_p(fq))
        if streq(src, fd.ns, fd.nl, fs, fl) { res = idx }
        idx += 1
        f = fd.next
      }
      None => { break }
    }
  }
  res
}

## Is `[s, s+n)` the prelude's `Slice`, `{ptr, len}`? A program may declare a struct of its own under that name.
pub is_view_struct := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize) -> bool {
  if str_at((src + s), n) != "Slice" { return false }
  di := struct_decl_of(decls, src, s, n)
  if di < 0 { return false }
  d := deref(decl_at(Decl, rt::vec_get(deref(decls), usize(di))))
  match d.fields_head {
    Some(fq) => {
      fd := deref(fld_p(fq))
      if str_at((src + fd.ns), fd.nl) != "ptr" or fd.tl < 4 or str_at((src + fd.ts), 4) != "ptr(" { return false }
      match fd.next {
        Some(lq) => {
          ld := deref(fld_p(lq))
          last := match ld.next { Some(_n) => { false }; None => { true } }
          last and str_at((src + ld.ns), ld.nl) == "len"
        }
        None => { false }
      }
    }
    None => { false }
  }
}

## The declarations of the program being lowered, for a question asked where only the source is at hand.
mut LAYOUT_DECLS : Option(ptr(rt::Vec)) = Option.None
pub layout_decls_publish := fn(decls : ptr(rt::Vec)) { LAYOUT_DECLS = Option(ptr(rt::Vec)).Some(decls) }
## The same for a while: `layout_decls_back` publishes again what was published before.
mut LAYOUT_DECLS_WAS : Option(ptr(rt::Vec)) = Option.None
pub layout_decls_lend := fn(decls : ptr(rt::Vec)) {
  now := LAYOUT_DECLS
  LAYOUT_DECLS_WAS = now
  layout_decls_publish(decls)
}
pub layout_decls_back := fn() {
  was := LAYOUT_DECLS_WAS
  LAYOUT_DECLS = was
}
## Whether the `Slice` spelled at `s` is a struct the program declares itself, not the prelude's view.
pub own_slice_struct := fn(src : ptr(u8), s : usize) -> bool {
  match LAYOUT_DECLS {
    Some(dp) => { struct_decl_of(dp, src, s, 5) >= 0 and not is_view_struct(dp, src, s, 5) }
    None => { false }
  }
}

## STRUCT-WITH-ARRAY-FIELD tier — the total SIZE IN WORDS of struct `[s, s+n)` (the sum of
## every field's `wsize`: 1 for a scalar field, N for a `[T; N]` array field). This is the
## number of contiguous frame words a struct value occupies (replacing the old `nfields`
## sizing, which assumed every field was one word). A scalar-only struct sums to `nfields` —
## byte-identical to the old layout.
## The true word-width of a field with declared type `[ts, ts+tl)` and parser `wsize`. A scalar is 1
## and an array field keeps its `wsize` (= the element count), but a STRUCT-TYPED field occupies its
## struct's FULL word count — the parser defaults its `wsize` to 1 (it cannot size a struct at parse
## time), so resolve it here (recursively, so `o : O { i : I, … }` lays `I` out by `struct_words(I)`).
## A `str` field is a 2-word `{ptr, len}` value (Memory §3.5), so it occupies 2 words — the field
## offsets of later fields shift accordingly and `s.field.len` reads the len at `offset + 1`.
## The ELEMENT-TYPE span of an ARRAY field type `[T; N]` — the text between the opening `[` and the
## `;` (or the closing `]` for the `[]` form), trimmed of surrounding spaces (`[Cell; 3]` → `Cell`).
## `{0,0}` when the span is not an array type (no leading `[`). The layout dual of `lower::array_elem_span`
## (duplicated here so `lower_layout` stays self-contained — a leaf like `streq`/`decl_at`). Drives the
## `[T; N]` field-width fold in `field_words`/`field_word_offset` below.
pub arr_field_elem_span := fn(src : ptr(u8), ts : usize, tl : usize) -> LSpan {
  if tl < 2 { return LSpan(s = 0, n = 0) }
  if str_at((src + ts), 1) != "[" { return LSpan(s = 0, n = 0) }
  mut ee := ts + 1
  while ee < ts + tl and str_at((src + ee), 1) != ";" and str_at((src + ee), 1) != "]" { ee = ee + 1 }
  span_trim(src, ts + 1, ee)
}
## `[s, e)` without its leading and trailing spaces.
span_trim := fn(src : ptr(u8), s : usize, e : usize) -> LSpan {
  mut b := s
  while b < e and str_at((src + b), 1) == " " { b = b + 1 }
  mut t := e
  while t > b and str_at((src + t - 1), 1) == " " { t = t - 1 }
  LSpan(s = b, n = t - b)
}

## ─── docs/ir-slice-1.md §8.4 (e4): the `comptime for` header and array-length scans ──────────
## Moved here verbatim (from `lower.al` and `lower/ctfold.al`) so the x86 lowering, which unrolls a
## `comptime for` over a type's members, and sema, which records each of those iterations, read the
## header and the member count with ONE decision: the same content must name the same iteration.

## Skip spaces/newlines/tabs from `p0`, bounded by `lim` (`lower::fnty_skip_ws`'s 6-line leaf, kept
## here so the module stays self-contained, as `streq` is).
cf_skip_ws := fn(src : ptr(u8), p0 : usize, lim : usize) -> usize {
  mut p := p0
  mut done := false
  while p < lim and done == false {
    c := str_at((src + p), 1)
    if c == " " or c == "\n" or c == "\t" or c == "\r" { p = p + 1 } else { done = true }
  }
  p
}

## The end offset of the balanced TYPE text starting at `p0` — the `)` that closes the enclosing
## `typeinfo(`, or a top-level `,`; trailing whitespace trimmed. `p0` itself when no terminator is
## found inside `lim`. Keeps a nested spelling (`ptr(T)`, `Vec(u64)`, `[T; 4]`) whole, exactly as
## `cx.it` holds one.
pub comptime_arg_end := fn(src : ptr(u8), p0 : usize, lim : usize) -> usize {
  mut p := p0
  mut d := 0
  mut r := p0
  mut done := false
  while p < lim and done == false {
    c := str_at((src + p), 1)
    if c == "(" or c == "[" { d = d + 1 ; p = p + 1 }
    else if c == "]" { if d > 0 { d = d - 1 } ; p = p + 1 }
    else if c == ")" { if d == 0 { r = p ; done = true } else { d = d - 1 ; p = p + 1 } }
    else if c == "," { if d == 0 { r = p ; done = true } else { p = p + 1 } }
    else { p = p + 1 }
  }
  if done == false { return p0 }
  mut e := r
  mut trim := true
  while e > p0 and trim {
    c2 := str_at((src + (e - 1)), 1)
    if c2 == " " or c2 == "\n" or c2 == "\t" or c2 == "\r" { e = e - 1 } else { trim = false }
  }
  e
}

## The `typeinfo(X)` ARGUMENT type text of a `comptime for <v> in typeinfo(X).fields/.variants/…`
## header, recovered by a SOURCE-SCAN forward from the loop-var name span `[vs, vs+vl)`. The `CompFor`
## AST node keeps only the loop-var span, the fields/variants flag, the body and `next` (the seed's
## AST-node word budget), so the ITERATED TYPE is otherwise LOST — the same recovery discipline as
## `fnty_ret_span` and the enum discriminant pins. 0/0 when the header does not spell
## `in typeinfo(<type>)`.
pub compfor_iter_arg := fn(src : ptr(u8), vs : usize, vl : usize) -> LSpan {
  lim := vs + vl + 512
  mut p := cf_skip_ws(src, vs + vl, lim)
  if str_at((src + p), 2) != "in" { return LSpan(s = 0, n = 0) }
  p = cf_skip_ws(src, p + 2, lim)
  if str_at((src + p), 8) != "typeinfo" { return LSpan(s = 0, n = 0) }
  p = cf_skip_ws(src, p + 8, lim)
  if str_at((src + p), 1) != "(" { return LSpan(s = 0, n = 0) }
  p = cf_skip_ws(src, p + 1, lim)
  e := comptime_arg_end(src, p, lim)
  if e <= p { return LSpan(s = 0, n = 0) }
  LSpan(s = p, n = e - p)
}

## The element COUNT `N` of an array type `[T; N]` spelled at `[ts, ts+tl)`: the decimal literal after
## its last `;` (leading spaces skipped). `None` when the span has no `;` or no literal there (`[T]`, a
## computed `[T; N / 64]`, a non-array) — absence is a variant, never a reserved 0 (`[T; 0]` answers
## `Some(0)`). `parse_arr_len` (below) and the IR builder both read it here.
pub arr_type_lit_len := fn(src : ptr(u8), ts : usize, tl : usize) -> Option(u64) {
  ## Read via `bytes(str)[i]` (a Slice(u8) byte view) — NOT `deref(bitcast(ptr(u8), ...))`, which the
  ## lean lower reads as a WORD (the bitcast target type is discarded), so `;` (byte 59) was missed.
  bs := bytes(str_at((src + ts), tl))
  mut i : usize = 0
  mut sp : usize = 0
  mut found := false
  while i < tl {
    if bs[i] == 59 { sp = i + 1; found = true }
    i += 1
  }
  if found == false { return Option(u64).None }
  mut j := sp
  mut n : u64 = 0
  mut any := false
  mut going := true
  while going and j < tl {
    b := bs[j]
    if b >= 48 and b <= 57 { n = n * 10 + u64(b - 48); any = true; j = j + 1 }
    else if b == 32 and any == false { j = j + 1 }
    else { going = false }
  }
  if not any { return Option(u64).None }
  Option(u64).Some(n)
}

## `parse_arr_len` — the historical 0-for-absent answer over `arr_type_lit_len`, for the callers that
## test `> 0` (x86's `lower`, re-bound there, and sema since e4). The one reading is `arr_type_lit_len`.
pub parse_arr_len := fn(src : ptr(u8), ts : usize, tl : usize) -> usize {
  no : Option(u64) = arr_type_lit_len(src, ts, tl)
  match no { Some(n) => { usize(n) }; None => { 0 } }
}

## A direct nested fixed-array type (`[[T; N]; M]`) starts with an opening bracket for its element
## type after the outer bracket's whitespace. The ordinary `arr_field_elem_span` helper intentionally
## stops at the first semicolon and therefore cannot distinguish this shape: on a nested type that
## semicolon belongs to the inner array. Keep this predicate narrow and source-only; it is the common
## correct-or-trap boundary for every backend until nested array-field addressing has one layout model.
pub array_type_has_array_element := fn(src : ptr(u8), ts : usize, tl : usize) -> bool {
  if tl < 3 { return false }
  mut p := ts
  end := ts + tl
  while p < end {
    c := bytes(str_at((src + p), 1))[0]
    if c != 32 and c != 10 and c != 9 and c != 13 { break }
    p += 1
  }
  if p >= end or str_at((src + p), 1) != "[" { return false }
  p += 1
  while p < end {
    c := bytes(str_at((src + p), 1))[0]
    if c != 32 and c != 10 and c != 9 and c != 13 { break }
    p += 1
  }
  p < end and str_at((src + p), 1) == "["
}

## The explicitly byte-sized scalar element types accepted by the packed-field byte layout.
## Keep this local to the layout module: the ordinary word-model layout still treats byte arrays
## as word arrays until its own slice is proven.
pub layout_byte_type_eek := fn(src : ptr(u8), ts : usize, tl : usize) -> u8 {
  if tl == 2 and str_at((src + ts), 2) == "u8" { return 8 }
  if tl == 2 and str_at((src + ts), 2) == "i8" { return 10 }
  if tl == 5 and str_at((src + ts), 5) == "bits8" { return 11 }
  0
}

## The scalar widths admitted by the first ordinary §6.1 byte-layout slice.  Keep the admission list
## closed: `scalar_byte_size` intentionally returns 8 for unresolved/brand names, but treating such a
## name as a known byte-layout field would make a later semantic error observable as a layout change.
## A struct enters this slice only when EVERY field is a known direct scalar and at least one is narrow;
## word-only structs retain the word model.
pub std_direct_scalar_byte_width := fn(src : ptr(u8), ts : usize, tl : usize) -> usize {
  sw := scalar_width::subword_bytes(src, ts, tl)
  if sw != 0 { return sw }
  if tl == 2 and str_at((src + ts), 2) == "u64" { return 8 }
  if tl == 2 and str_at((src + ts), 2) == "i64" { return 8 }
  if tl == 5 and str_at((src + ts), 5) == "usize" { return 8 }
  if tl == 5 and str_at((src + ts), 5) == "isize" { return 8 }
  if tl == 4 and str_at((src + ts), 4) == "f64" { return 8 }
  if tl == 5 and str_at((src + ts), 5) == "bits64" { return 8 }
  if tl >= 3 and str_at((src + ts), 3) == "ptr" {
    c := str_at((src + ts + 3), 1)
    if c == "(" or c == " " or c == "\n" or c == "\t" or c == "\r" { return 8 }
  }
  if tl >= 2 and str_at((src + ts), 2) == "fn" {
    c := str_at((src + ts + 2), 1)
    if c == "(" or c == " " or c == "\n" or c == "\t" or c == "\r" { return 8 }
  }
  0
}

## STANDARD BYTE LAYOUT TIER — the first shared implementation of Types §6.1/§6.4 for an
## ordinary struct that contains either an explicitly byte-typed fixed array or only supported scalar
## fields (with at least one sub-word leaf), closing the scalar branch over nested ordinary structs.
## The historical lowering reserves whole words and is still the default for every type that does not
## reach this predicate; this tier is therefore opt-in by representation, not a second interpretation
## of existing values.
##
## The helpers deliberately live here, beside `field_words`/`field_word_offset`, so local slots,
## aggregate parameters, globals, and ABI sizing can consume one layout vocabulary.  The consumer
## slice handles scalar fields, recursively supported nested structs, plus `[u8|i8|bits8; N]` fields.
## Unsupported aggregate consumers still fail-loud until their byte-copy/ABI paths are wired to the
## same offsets.
pub std_struct_has_direct_byte_layout := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize, a : rt::Arena) -> bool {
  di := struct_decl_of(decls, src, s, n)
  if di < 0 { return false }
  d := deref(decl_at(Decl, rt::vec_get(deref(decls), usize(di))))
  mut f := d.fields_head
  mut found_array := false
  mut found_subword := false
  mut scalar_only := true
  loop {
    match f {
      Some(fq) => {
        fd := deref(fld_p(fq))
        eff := subst_field_ty(decls, src, s, n, fd.ts, fd.tl, a)
        es := arr_field_elem_span(src, eff.s, eff.n)
        if es.n != 0 {
          ## Preserve the established direct-byte-array admission exactly.  A later non-byte field
          ## remains the existing fail-loud boundary in its consumer; this predicate must not turn an
          ## already-supported byte-array shape into a different classification while widening the
          ## scalar-only branch below.
          if layout_byte_type_eek(src, es.s, es.n) != 0 { found_array = true }
          else { scalar_only = false }
        } else {
          ew := eff_field_wsize(decls, src, s, n, fd.ts, fd.tl, fd.wsize, a)
          sbn := base_type_name(src, eff.s, eff.n)
          mut nested_byte := false
          if ew == 1 and struct_decl_of(decls, src, sbn.s, sbn.n) >= 0 and not is_packed(decls, src, eff.s, eff.n) and not is_union_decl(decls, src, eff.s, eff.n) {
            ## Close the scalar tier under a nested direct-scalar child.  Without this, S4 makes
            ## `Small` byte-laid out while `Deep { inner : Small }` remains word-laid out, so the
            ## parent writer and the standalone child copy speak different representations.
            nested_byte = std_struct_has_direct_byte_layout(decls, src, eff.s, eff.n, a)
          }
          if nested_byte { found_subword = true }
          else {
            sw := std_direct_scalar_byte_width(src, eff.s, eff.n)
            if ew != 1 or sw == 0 { scalar_only = false }
            else if sw < 8 { found_subword = true }
          }
        }
        f = fd.next
      }
      None => { break }
    }
  }
  if found_array { return true }
  scalar_only and found_subword
}

## Exact two-byte scalar shape shared by the C and native ABI classifiers. This is only the field
## shape; callers still decide whether the surrounding layout is the standard byte tier and whether
## a plain (non-generic) declaration is required. Keeping the shape here prevents the three native
## emitters from drifting away from the already-landed C ABI seam.
pub std_struct_is_u8_pair := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize) -> bool {
  di := struct_decl_of(decls, src, s, n)
  if di < 0 { return false }
  d := deref(decl_at(Decl, rt::vec_get(deref(decls), usize(di))))
  mut f := d.fields_head
  mut nf := 0
  mut ok := true
  loop {
    match f {
      Some(fq) => {
        fd := deref(fld_p(fq))
        if str_at((src + fd.ts), fd.tl) != "u8" { ok = false }
        nf += 1
        f = fd.next
      }
      None => { break }
    }
  }
  ok and nf == 2
}

std_type_has_byte_layout := fn(decls : ptr(rt::Vec), src : ptr(u8), ts : usize, tl : usize, wsize : usize, a : rt::Arena) -> bool {
  es := arr_field_elem_span(src, ts, tl)
  if es.n != 0 and layout_byte_type_eek(src, es.s, es.n) != 0 { return true }
  if wsize == 1 {
    sbn := base_type_name(src, ts, tl)
    if struct_decl_of(decls, src, sbn.s, sbn.n) >= 0 { return std_struct_has_byte_layout(decls, src, ts, tl, a) }
  }
  false
}

pub std_struct_has_byte_layout := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize, a : rt::Arena) -> bool {
  di := struct_decl_of(decls, src, s, n)
  if di < 0 { return false }
  d := deref(decl_at(Decl, rt::vec_get(deref(decls), usize(di))))
  mut f := d.fields_head
  mut found := false
  loop {
    match f {
      Some(fq) => {
        fd := deref(fld_p(fq))
        eff := subst_field_ty(decls, src, s, n, fd.ts, fd.tl, a)
        ew := eff_field_wsize(decls, src, s, n, fd.ts, fd.tl, fd.wsize, a)
        if std_type_has_byte_layout(decls, src, eff.s, eff.n, ew, a) { found = true }
        f = fd.next
      }
      None => { break }
    }
  }
  found
}

## ─── THE LAYOUT ORACLE (spec Types §6.1/§8) ───────────────────────────────────────────────────────
## `layout_kind` is the SINGLE decision of which representation an aggregate type uses. The same
## three-way ladder used to be spelled out at every consumer — `typeinfo(T).fields[i].offset` in all
## four emitters (`lower`/`aarch64`/`riscv64`/`wat`), the `size(T)`/`align(T)` comptime folds, the
## slot-reservation query `struct_words`, and the interface layout hash — so a tier decision could
## drift between them silently. They now all ask HERE.
##
## Precedence is the VALUE paths' precedence, and it is normative for every consumer:
##   1 PACKED — `@packed` (§8): a byte cursor plus the `@offset`/`@align`/`@endian` field levers.
##   2 BYTE   — the standard byte-precise §6.1 tier (declaration order, natural alignment, standard
##              padding). Currently GATED on the struct carrying a direct `[u8|i8|bits8; N]` field:
##              including recursively supported direct-scalar children. Unsupported aggregate shapes
##              remain outside the predicate and keep their existing fail-loud fences.
##   3 WORD   — the historical word-granular model (one machine word per field). This is the tier
##              that spec §6.1 says must go away; widening the byte tier is a change to THIS
##              function alone (CLAYOUT S4), which is the point of the oracle.
## A non-struct name (scalar, unknown, enum, union) answers WORD — callers keep their own
## enum/union/scalar arms, exactly as before.
pub layout_kind := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize, a : rt::Arena) -> usize {
  if is_packed(decls, src, s, n) { return 1 }
  if std_struct_has_direct_byte_layout(decls, src, s, n, a) { return 2 }
  3
}
## Readers for a `layout_kind` code, so no call site spells the tier numbers.
pub layout_kind_is_packed := fn(k : usize) -> bool { k == 1 }
pub layout_kind_is_byte := fn(k : usize) -> bool { k == 2 }

## THE FIELD PLACE — one answer to "where does this field start", so no call site picks a tier itself.
## It is `layout_kind` applied to a field: PACKED and BYTE answer their own §6.1 byte offsets, WORD
## answers the historical word offset converted to bytes. Every tier function returns -1 for a field it
## cannot place; `addressable` carries that as its own field rather than as a magic number, so a caller
## cannot mistake "no offset here" for offset 0 — the fail-loud contract `layout_field_offset_bytes`
## states and `lower/assign.al` already keeps at its two call sites. `off` is meaningless when
## `addressable` is false and is fixed at 0 so a caller that ignores the flag fails loudly at 0 rather
## than silently at -1 * 8.
FieldPlace := struct { off : i64, addressable : bool }

pub field_byte_place := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize, fs : usize, fl : usize, a : rt::Arena) -> FieldPlace {
  lk := layout_kind(decls, src, s, n, a)
  mut off : i64 = 0 - 1
  if layout_kind_is_packed(lk) { off = packed_field_byte_offset(decls, src, s, n, fs, fl, a) }
  else {
    if layout_kind_is_byte(lk) { off = standard_field_byte_offset(decls, src, s, n, fs, fl, a) }
    else {
      fwo := field_word_offset(decls, src, s, n, fs, fl, a)
      if fwo >= 0 { off = fwo * 8 }
    }
  }
  if off < 0 { return FieldPlace(off = 0, addressable = false) }
  FieldPlace(off = off, addressable = true)
}

## #1992: ONE HOP of a field path (`t.s.f`) on x86_64, in bytes. A BYTE-tier struct nested in a word-tier one
## is always WRITTEN as its Types §6.1 image, in a field as many words long as that image, so its fields are
## read and stored at their byte offsets; every other struct keeps a word per field. `inbyte` says an outer
## hop is already in byte form; what lies inside an image is part of it. `byte` answers the same for this hop,
## and the leaf of a `byte` hop takes a load or store of its own width. The answer is a property of the
## types alone, whatever the path starts at. `ok = false` means the struct has no such field, or no place
## for it.
pub PathHop := struct { ok : bool, off : i64, byte : bool }
pub path_hop := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize, inbyte : bool, fs : usize, fl : usize, a : rt::Arena) -> PathHop {
  byte := inbyte or struct_is_byte_image(decls, src, s, n, a)
  mut off : i64 = 0 - 1
  if byte { off = layout_field_offset_bytes(decls, src, s, n, fs, fl, a) }
  else {
    w := field_word_offset(decls, src, s, n, fs, fl, a)
    if w >= 0 { off = w * 8 }
  }
  PathHop(ok = off >= 0, off = off, byte = byte)
}

## ─── THE PER-HOP HALF OF THE ORACLE ──────────────────────────────────────────────────────────────
## `layout_kind` decides the tier of ONE type. A field PATH (`o.inner.tail`) walks a CHAIN of types,
## and each link must be read in ITS OWN tier, because each tier is written by a different emitter:
##   BYTE   → the §6.1 byte offsets, which is exactly what `emit_standard_assign` writes;
##   WORD   → §6.1 byte offsets when the type is in the byte-precise whole-value writer's domain
##            (`std_struct_is_byte_writable`, CLAYOUT S3(b)); otherwise the historical
##            `field_word_offset * 8`, which is what `emit_struct_assign`'s word loop writes (it
##            accumulates `field_words`, the same sum `field_word_offset` computes), and which is
##            answerable only for a WORD-GRANULAR type, where the two models coincide;
##   PACKED → no answer: `@packed` has its own byte cursor (`packed_field_byte_offset`) and its own
##            emitter, so a standard-layout consumer must never claim one.
## Reading a link at offsets nobody WROTE it at is the defect this function exists to prevent. Under
## S3(a) that made every non-word-granular WORD-tier child unanswerable: `struct { a : u16, b : u16 }`
## nested in a byte-layout struct was WRITTEN at child words 0/1 (bytes 0 and 8) by x86_64 while its
## §6.1 offsets are 0 and 2, so the two agreed only for a child every one of whose fields is 8 bytes
## wide and 8-aligned. S3(b) removed the cause rather than the check: `std_struct_is_byte_writable`
## names the children the ONE byte-precise whole-value writer builds on all four backends, and those
## are answered at their §6.1 offsets. -1 still means "this slice has no addressable offset here",
## and every caller must keep the fail-loud contract rather than substitute a word offset.
pub layout_field_offset_bytes := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize, fs : usize, fl : usize, a : rt::Arena) -> i64 {
  di := struct_decl_of(decls, src, s, n)
  if di < 0 { return -1 }
  lk := layout_kind(decls, src, s, n, a)
  if layout_kind_is_packed(lk) { return -1 }
  if layout_kind_is_byte(lk) { return standard_field_byte_offset(decls, src, s, n, fs, fl, a) }
  ## A WORD-tier child has an offset a byte-layout consumer may use exactly when what WROTE it and
  ## what READS it agree, and there are now two independent ways that holds.
  ##   (1) WORD-GRANULAR — the two models coincide, and then `standard_field_byte_offset` IS
  ##       `field_word_offset * 8`, which is why one expression serves both tiers.
  ##   (2) CLAYOUT S3(b) — BYTE-WRITABLE: the ONE byte-precise whole-value writer is now what every
  ##       backend uses for a nested child (x86's `emit_standard_assign` recursion, aarch64/riscv64/
  ##       wat's `*_std_store_struct`), so a child in its domain is WRITTEN at its §6.1 offsets on all
  ##       four and is therefore READ at them.
  ## The two are not competing answers: a child that is BOTH returns the SAME number either way, by
  ## the definition of word-granular. What still has NO answer is a child neither covers — one carrying
  ## a `str`, an enum, a union, a tuple or a non-byte array — because there the byte-precise writer has
  ## no store and the word constructor's image is not the §6.1 image.
  if std_struct_is_word_granular(decls, src, s, n, a) { return standard_field_byte_offset(decls, src, s, n, fs, fl, a) }
  if not std_struct_is_byte_writable(decls, src, s, n, a) { return -1 }
  standard_field_byte_offset(decls, src, s, n, fs, fl, a)
}

## ─── THE ONE BYTE-PRECISE WHOLE-VALUE WRITER'S DOMAIN (CLAYOUT S3(b)) ──────────────────────────
## Can the byte-precise whole-value writer materialize a value of this struct type at an ARBITRARY
## byte offset? That writer is one algorithm with four spellings — `emit_standard_assign`'s recursion
## on x86_64 and `a64_std_store_struct` / `rv_std_store_struct` / `wat_std_store_struct` on the three
## cross backends — and all four take every offset from `standard_field_byte_offset`, so this
## predicate is the SINGLE definition of what they can express. Its answer is what makes the four
## memory images identical, which is what `layout_field_offset_bytes` then relies on to hand every
## reader the same offsets.
##
## The domain is exactly the stores the four writers have: a SCALAR field (a sized `movb|movw|movl|
## movq` / `strb|strh|str` / `i32.store8…` at its §6.1 offset), an explicitly byte-typed fixed ARRAY
## field of statically known length (element-wise byte stores), and a nested STRUCT field that is
## itself in the domain (the recursion). Everything else is OUT, and out means the caller keeps its
## fail-loud fence rather than substituting a word offset (I11):
##   `@packed`      — its own byte cursor and its own emitter (`emit_packed_assign`);
##   a `str` / `[T]` view field, an enum field, a union field — multi-word values with their own
##                    delivery convention, and none of the four writers stores one;
##   a tuple field, a NON-byte array field — no byte-precise element store exists yet (audit S3(c));
##   a field whose array length is not statically known — `standard_type_byte_size` panics on it.
## NOTE the deliberate overlap with `std_struct_is_word_granular`: a child of all-`u64` fields is in
## BOTH, and that is safe precisely because the two models coincide there (the audit §5 staging
## principle). A child carrying a `[u64; 3]` field is word-granular but NOT in this domain, so it
## keeps the word constructor on x86_64 and stays a trap on the three cross backends — unchanged.
pub std_struct_is_byte_writable := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize, a : rt::Arena) -> bool {
  di := struct_decl_of(decls, src, s, n)
  if di < 0 { return false }
  if is_packed(decls, src, s, n) { return false }
  if is_union_decl(decls, src, s, n) { return false }
  d := deref(decl_at(Decl, rt::vec_get(deref(decls), usize(di))))
  mut f := d.fields_head
  mut ok := true
  loop {
    match f {
      Some(fq) => {
        fd := deref(fld_p(fq))
        eff := subst_field_ty(decls, src, s, n, fd.ts, fd.tl, a)
        ew := eff_field_wsize(decls, src, s, n, fd.ts, fd.tl, fd.wsize, a)
        aes := arr_field_elem_span(src, eff.s, eff.n)
        if aes.n != 0 {
          ## An ARRAY field is in the domain only as an explicitly byte-typed one of statically known
          ## length: that is the single array shape all four writers store element-by-element.
          if layout_byte_type_eek(src, aes.s, aes.n) == 0 { ok = false }
          if ew == 0 { ok = false }
        } else {
          sbn := base_type_name(src, eff.s, eff.n)
          if ew != 1 { ok = false }                                        ## a multi-word non-array field
          else if is_union_decl(decls, src, sbn.s, sbn.n) { ok = false }
          else if struct_decl_of(decls, src, sbn.s, sbn.n) >= 0 {
            if not std_struct_is_byte_writable(decls, src, eff.s, eff.n, a) { ok = false }
          }
          else if enum_decl_of(decls, src, sbn.s, sbn.n) >= 0 { ok = false }
          else if is_view_type(src, eff.s, eff.n) { ok = false }
          else if str_at((src + eff.s), 1) == "(" { ok = false }            ## a TUPLE field
          else if standard_type_byte_size(decls, src, eff.s, eff.n, ew, a) != scalar_byte_size(src, eff.s, eff.n) { ok = false }
        }
        ## Every field must also HAVE a §6.1 offset — the writer stores at that number and nowhere else.
        if standard_field_byte_offset(decls, src, s, n, fd.ns, fd.nl, a) < 0 { ok = false }
        f = fd.next
      }
      None => { break }
    }
  }
  ok
}

## ─── THE ONE BYTE-PRECISE WHOLE-VALUE COPIER (CLAYOUT S3(c)) ───────────────────────────────────
## S3(b) gave the four backends ONE byte-precise whole-value WRITER; this is its mirror on the READ
## side, and it exists for the same reason. `copy := o.inner` binds a nested child of a byte-layout
## root to a STANDALONE local, and the two sides of that copy speak different layouts:
##   the SOURCE is the child's §6.1 byte image inside the root (what the one writer wrote, and what
##     `layout_field_offset_bytes` hands every reader);
##   the DESTINATION is a fresh local of the child's own type, read in the tier `layout_kind` gives
##     THAT type on its own — §6.1 bytes when it is BYTE, one machine word per field when it is WORD.
## A whole-WORD copy is therefore right only when the two coincide (`std_struct_is_word_granular`,
## the audit §5 staging principle). For `struct { a : u16, b : u16 }` they do not: the source holds
## `b` at byte 2 and the destination reads it at word 1 = byte 8, so the word copy delivered `a` twice
## and 0 — measured exit 1 on a64/rv64/wasm with S3(b)'s writer in and the fence out, where the base
## had TRAPPED. That is why S3(b) had to fence it (I11) and why this is S3(c).
##
## `std_copy_kind` is the SINGLE decision of how such a copy is expressed, asked by all four backends
## so none of them invents a fifth way to compute an offset:
##   0 OUT   — no byte-precise copy exists for this type; the caller keeps its fail-loud fence.
##   1 IMAGE — the destination's own tier is BYTE, so it is read at exactly the source's §6.1 offsets:
##             copy `standard_struct_bytes` bytes VERBATIM. (`struct { lead : u16, raw : [u8;2],
##             tail : u16 }` — a child that carries its own byte array is always this case, because a
##             direct byte-typed array field is what `layout_kind` calls BYTE.)
##   2 GATHER — the destination's own tier is WORD, so every field is read at `field_word_offset * 8`:
##             move each SCALAR LEAF from its §6.1 source byte to its destination WORD, sign- or
##             zero-extended from the field's own width. The plan below is that leaf list.
## The domain is the WRITER's domain (`std_struct_is_byte_writable`) intersected with "the destination
## has word offsets all the way down", so a child carrying a `str`, an enum, a union, a tuple or a
## non-byte array is OUT, and out means the caller traps rather than substituting a word offset.
pub std_copy_kind := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize, a : rt::Arena) -> usize {
  di := struct_decl_of(decls, src, s, n)
  if di < 0 { return 0 }
  if is_packed(decls, src, s, n) { return 0 }
  if is_union_decl(decls, src, s, n) { return 0 }
  if not std_struct_is_byte_writable(decls, src, s, n, a) { return 0 }
  if layout_kind_is_byte(layout_kind(decls, src, s, n, a)) { return 1 }
  if std_copy_dest_word_ok(decls, src, s, n, a) { return 2 }
  0
}

## The GATHER destination's precondition: every field of this WORD-tier struct has a word offset, and
## every nested struct field is itself WORD-tier with the same property — so `field_word_offset` names
## a real destination slot for each scalar leaf. A nested BYTE-tier field would be read at §6.1 offsets
## INSIDE a word-offset parent, which no writer produces; that shape stays OUT (kind 0) rather than
## being copied to a place nobody reads.
pub std_copy_dest_word_ok := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize, a : rt::Arena) -> bool {
  di := struct_decl_of(decls, src, s, n)
  if di < 0 { return false }
  if is_packed(decls, src, s, n) { return false }
  if layout_kind_is_byte(layout_kind(decls, src, s, n, a)) { return false }
  d := deref(decl_at(Decl, rt::vec_get(deref(decls), usize(di))))
  mut f := d.fields_head
  mut ok := true
  loop {
    match f {
      Some(fq) => {
        fd := deref(fld_p(fq))
        eff := subst_field_ty(decls, src, s, n, fd.ts, fd.tl, a)
        bo := standard_field_byte_offset(decls, src, s, n, fd.ns, fd.nl, a)
        wo := field_word_offset(decls, src, s, n, fd.ns, fd.nl, a)
        if bo < 0 { ok = false }
        if wo < 0 { ok = false }
        aes := arr_field_elem_span(src, eff.s, eff.n)
        mut nested := false
        if aes.n == 0 {
          sbn := base_type_name(src, eff.s, eff.n)
          if struct_decl_of(decls, src, sbn.s, sbn.n) >= 0 { nested = true }
        }
        ## An ARRAY field cannot reach here: a byte-typed one makes the struct BYTE-tier (rejected above)
        ## and any other kind is outside the writer's domain. Refuse it explicitly all the same, so this
        ## predicate stays sound on its own rather than by a caller's ordering.
        if aes.n != 0 { ok = false }
        if nested and not std_copy_dest_word_ok(decls, src, eff.s, eff.n, a) { ok = false }
        if not nested and aes.n == 0 {
          sz := scalar_byte_size(src, eff.s, eff.n)
          if sz != 1 and sz != 2 and sz != 4 and sz != 8 { ok = false }
        }
        f = fd.next
      }
      None => { break }
    }
  }
  ok
}

## The number of bytes an IMAGE copy (`std_copy_kind` 1) moves: the child's own §6.1 size, which is
## exactly what its destination local is read at.
pub std_copy_image_bytes := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize, a : rt::Arena) -> usize {
  standard_struct_bytes(decls, src, s, n, a)
}

## ONE STEP of the GATHER plan (`std_copy_kind` 2): move `sz` bytes from the source's §6.1 byte offset
## `sbo` (relative to the child's own start) into the destination's WORD `dwo` (relative to the
## destination local's word 0), sign-extending iff `signed`. `found` is false past the end of the plan.
## `seen` is the running leaf count — it is what lets one recursive walk answer both "how many steps"
## and "what is step i" without a second traversal, and without an `in out` accumulator threaded
## through a recursion.
## `[ts, ts+tl)` is the leaf's type.
LCopyStep := struct { found : bool, seen : usize, sbo : i64, dwo : i64, sz : usize, signed : bool, ts : usize, tl : usize }

## The recursive walk. `want` is the step index to report (a NEGATIVE `want` reports none, which is how
## `layout_copy_nsteps` counts). `sbias` is the accumulated §6.1 byte offset of this struct inside the
## copy's source, `dbias` the accumulated WORD offset of the matching place inside the destination —
## the two layouts walked side by side, each read from the query that OWNS it
## (`standard_field_byte_offset` and `field_word_offset`), which is the whole point of doing this once.
_copy_walk := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize, sbias : i64, dbias : i64, want : i64, seen0 : usize, a : rt::Arena) -> LCopyStep {
  mut r := LCopyStep(found = false, seen = seen0, sbo = 0, dwo = 0, sz = 0, signed = false, ts = 0, tl = 0)
  di := struct_decl_of(decls, src, s, n)
  if di < 0 { return r }
  d := deref(decl_at(Decl, rt::vec_get(deref(decls), usize(di))))
  mut f := d.fields_head
  loop {
    match f {
      Some(fq) => {
        fd := deref(fld_p(fq))
        eff := subst_field_ty(decls, src, s, n, fd.ts, fd.tl, a)
        bo := standard_field_byte_offset(decls, src, s, n, fd.ns, fd.nl, a)
        wo := field_word_offset(decls, src, s, n, fd.ns, fd.nl, a)
        aes := arr_field_elem_span(src, eff.s, eff.n)
        mut nested := false
        if aes.n == 0 {
          sbn := base_type_name(src, eff.s, eff.n)
          if struct_decl_of(decls, src, sbn.s, sbn.n) >= 0 { nested = true }
        }
        if nested {
          sub := _copy_walk(decls, src, eff.s, eff.n, sbias + bo, dbias + wo, want, r.seen, a)
          mut take := false
          if sub.found and (not r.found) { take = true }
          if take { r = LCopyStep(found = true, seen = sub.seen, sbo = sub.sbo, dwo = sub.dwo, sz = sub.sz, signed = sub.signed, ts = sub.ts, tl = sub.tl) }
          if not take { r = LCopyStep(found = r.found, seen = sub.seen, sbo = r.sbo, dwo = r.dwo, sz = r.sz, signed = r.signed, ts = r.ts, tl = r.tl) }
        }
        if not nested {
          mut hit := false
          if (not r.found) and i64(r.seen) == want { hit = true }
          if hit { r = LCopyStep(found = true, seen = r.seen + 1, sbo = sbias + bo, dwo = dbias + wo, sz = scalar_byte_size(src, eff.s, eff.n), signed = eff.n != 0 and str_at((src + eff.s), 1) == "i", ts = eff.s, tl = eff.n) }
          if not hit { r = LCopyStep(found = r.found, seen = r.seen + 1, sbo = r.sbo, dwo = r.dwo, sz = r.sz, signed = r.signed, ts = r.ts, tl = r.tl) }
        }
        f = fd.next
      }
      None => { break }
    }
  }
  r
}

## How many scalar leaves a GATHER copy of this type moves.
pub layout_copy_nsteps := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize, a : rt::Arena) -> usize {
  _copy_walk(decls, src, s, n, 0, 0, 0 - 1, 0, a).seen
}

## Step `want` of the GATHER plan (0-based). `found` false means `want` is past the end.
pub layout_copy_step := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize, want : i64, a : rt::Arena) -> LCopyStep {
  _copy_walk(decls, src, s, n, 0, 0, want, 0, a)
}

## ─── THE ARRAY-ELEMENT TIER (CLAYOUT S3(d)) ────────────────────────────────────────────────────
## `layout_elem_stride_bytes` is THE element stride, and it is spec Types §6.4 read literally:
## *"arrays are contiguous, stride = size rounded to align, element i at base + i*stride"*. Every
## backend's element addressing must multiply the index by THIS number and nothing else — that is the
## whole point of putting it here rather than spelling `struct_words * 8` at each site again.
##
## It agrees with the historical `struct_words * 8` for exactly the types where the two layouts
## coincide (the audit §5 staging principle: a struct whose every field is 8 bytes wide and 8-aligned),
## which is why routing a WORD-granular element through it is byte-identical. It DISAGREES the moment
## the element's §6.1 size is not a multiple of 8: `struct { data : [u8;3], inner : { lead : u16,
## raw : [u8;2], tail : u16 } }` is 10 bytes with alignment 2 → stride 10, where `struct_words * 8`
## says 16 and every element past the first lands 6 bytes into the padding.
pub layout_elem_stride_bytes := fn(decls : ptr(rt::Vec), src : ptr(u8), ts : usize, tl : usize, a : rt::Arena) -> usize {
  round_up_to(standard_type_byte_size(decls, src, ts, tl, 1, a), standard_type_byte_align(decls, src, ts, tl, 1, a))
}

## The ARRAY-ELEMENT tier's DOMAIN — the single predicate that decides whether an array of this element
## type is addressed byte-precisely (§6.1 offsets, §6.4 stride) instead of word-granularly. It is the
## intersection of the two decisions that already exist, because the element tier is nothing more than
## those two applied at `base + i*stride`:
##   * the element must BE a byte-tier struct (`layout_kind` = BYTE): that is what makes its
##     construction go through the ONE byte-precise whole-value writer (S3(b)) rather than the
##     word-per-field constructor, and what makes a whole-element copy an IMAGE copy (S3(c) kind 1);
##   * the element must be IN that writer's domain (`std_struct_is_byte_writable`), so every leaf it
##     contains is stored at a `standard_field_byte_offset` some reader can name.
## Everything else answers false and keeps its fence: a `@packed` element (its own byte cursor and its
## own emitter), a WORD-tier element (unchanged, byte-identical), and a byte-tier element carrying a
## `str`, an enum, a union, a tuple or a non-byte array (no byte-precise store exists for it).
pub std_array_elem_byte_tier := fn(decls : ptr(rt::Vec), src : ptr(u8), ts : usize, tl : usize, a : rt::Arena) -> bool {
  bn := base_type_name(src, ts, tl)
  if struct_decl_of(decls, src, bn.s, bn.n) < 0 { return false }
  if is_packed(decls, src, bn.s, bn.n) { return false }
  if is_union_decl(decls, src, bn.s, bn.n) { return false }
  if not layout_kind_is_byte(layout_kind(decls, src, bn.s, bn.n, a)) { return false }
  if not std_struct_is_byte_writable(decls, src, ts, tl, a) { return false }
  true
}

## The frame/linear-memory reservation for one ARRAY ELEMENT. `SlotEntry.estride` and the three
## cross-backend scanners are denominated in WORDS, while Types §6.4 addresses a byte-tier element at
## its real byte stride. Reserve enough words for the byte image (never less than its ceil-to-word
## footprint), but keep the old `struct_words` answer for every other element kind. The reservation is
## deliberately separate from `layout_elem_stride_bytes`: an unaligned 10-byte element reserves 2 words
## per slot while the next element still starts 10 bytes after the previous one.
pub array_elem_word_reservation := fn(decls : ptr(rt::Vec), src : ptr(u8), ts : usize, tl : usize, a : rt::Arena) -> usize {
  if std_array_elem_byte_tier(decls, src, ts, tl, a) {
    return round_up_to(layout_elem_stride_bytes(decls, src, ts, tl, a), 8) / 8
  }
  struct_words(decls, src, ts, tl, a)
}

## ─── THE ONE "WHICH WRITER MATERIALIZES THIS ARRAY LITERAL?" DECISION (CLAYOUT S4) ──────────────
## An array literal is written by exactly one of two constructors, and picking the wrong one is how a
## byte-tier element ends up READ at offsets nobody WROTE it at. The test each site used to spell for
## itself is "is the first element a `StructLit`, and is its type in `std_array_elem_byte_tier`"; it
## now lives HERE, once, and answers the ELEMENT TYPE span so the caller takes its stride from
## `layout_elem_stride_bytes` and its slot reservation from `array_elem_word_reservation` — the same
## two oracles every READER of that element already asks.
##
## The reason it had to move: the three cross-backend PAYLOAD writers (`emit_a64_store_payload_at`
## and its riscv64/wat twins) never asked the question at all, so an array FIELD inside a struct
## literal — `S(items = [P(a=1,b=2), P(a=3,b=4)])` — was materialized one machine WORD per field while
## every reader of `s.items[i].f` resolved it through the byte tier. That is #263's remaining
## cross-backend half: `s.items[1].a = 9` landed correctly and destroyed `s.items[1].b`, silently, on
## aarch64, riscv64 and wasm alike.
##
## `{0,0}` means "not this tier" and is not a failure: the caller keeps its historical word-granular
## writer and every fence it already has. A MIXED literal (a later element that is not a struct
## literal) is still the caller's business — each one already emits its own located fail-loud there,
## because only the caller knows how to spell a trap.
pub array_lit_byte_elem := fn(decls : ptr(rt::Vec), src : ptr(u8), v : ptr(Expr), a : rt::Arena) -> LSpan {
  mut r := LSpan(s = 0, n = 0)
  if not ex_is_array_lit(v) { return r }
  eh := ex_array_lit_ehead(v)
  if not arg_any(eh) { return r }
  a0 := deref(arg_at(eh, "argument list ended early"))
  ens := ex_struct_lit_ns(a0.e)
  enl := ex_struct_lit_nl(a0.e)
  if enl == 0 { return r }
  if not std_array_elem_byte_tier(decls, src, ens, enl, a) { return r }
  r = LSpan(s = ens, n = enl)
  r
}

## ─── THE ARRAY-ELEMENT FENCE (CLAYOUT S3(c)) ───────────────────────────────────────────────────
## An ARRAY whose element is a standard byte-layout struct has no byte-precise tier yet: the element
## STRIDE is `struct_words * 8` while the element is written and read by two different models, so
## `xs[i]` and `xs[i].f` name places nothing wrote. On x86_64 that is already fenced twice
## (`arr_elem_info` for the array-literal form, `resolve_idx_field_place` for the field place). The
## three cross backends had NO such fence and were measured WRONG, not trapping:
##   `[Elem; 2]` with `Elem = struct { data : [u8;8], inner : struct { a : u16, b : u16 } }`,
##   `xs[0].inner.b` → exit 1 on aarch64, riscv64 AND wasm (x86_64: a located reject), because each
##   element is written one machine WORD per field (ten words = 80 bytes) into a 24-byte stride, so
##   element 1's write walks over element 0's fields.
## That is the one I11 violation this family had left — a wrong value where the forbidden outcome is
## exactly a wrong value — so the three cross backends refuse it here, at the ONE query each of them
## funnels every array element width through. Giving the array-element tier a byte-precise stride and
## place resolver is the next slice; a trap is acceptable until then, a wrong value never.
pub require_no_byte_layout_array_elem := fn(decls : ptr(rt::Vec), src : ptr(u8), ts : usize, tl : usize, a : rt::Arena) {
  bn := base_type_name(src, ts, tl)
  if struct_decl_of(decls, src, bn.s, bn.n) < 0 { return }
  if is_packed(decls, src, bn.s, bn.n) {
    panic("selfhost: an array whose element is a @packed struct is not supported by the word-granular array tier; byte-precise element stride and packed field offsets are a deferred slice; rejected rather than silently miscompiled")
  }
  if std_struct_has_byte_layout(decls, src, ts, tl, a) {
    panic("selfhost: an array whose ELEMENT is a standard byte-layout struct (one carrying a `[u8|i8|bits8; N]` field, directly or through a nested struct) has no byte-precise element tier on this backend — the element is written at its §6.1 byte offsets while the array addresses it at `struct_words * 8`, so `xs[i]` and `xs[i].field` name bytes nothing wrote (measured: exit 1 on aarch64/riscv64/wasm before this fence). Rejected rather than silently miscompiled; bind the element's scalar fields through a non-array local instead.")
  }
}

## Does this struct declare a field whose type is an AGGREGATE — a struct, an enum/union, or a `str`
## view — as opposed to a scalar or an explicitly byte-typed fixed array? The standard-byte tier's
## PARAMETER path is byte-aware for the scalar and byte-array fields (that is what
## `test/standard_byte_array_field.al` locks: `sum := fn(s : S)` over `struct { data : [u8;4],
## tail : u16 }` reads both correctly through the by-reference param), but a nested AGGREGATE field of
## a by-ref param is resolved with `field_word_offset`, which counts the byte array as N WORDS. This
## predicate is the exact line between the two, so the fence rejects only what is broken.
pub std_struct_has_aggregate_field := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize, a : rt::Arena) -> bool {
  di := struct_decl_of(decls, src, s, n)
  if di < 0 { return false }
  d := deref(decl_at(Decl, rt::vec_get(deref(decls), usize(di))))
  mut f := d.fields_head
  mut found := false
  loop {
    match f {
      Some(fq) => {
        fd := deref(fld_p(fq))
        eff := subst_field_ty(decls, src, s, n, fd.ts, fd.tl, a)
        es := arr_field_elem_span(src, eff.s, eff.n)
        if es.n == 0 {
          sbn := base_type_name(src, eff.s, eff.n)
          if struct_decl_of(decls, src, sbn.s, sbn.n) >= 0 { found = true }
          if enum_decl_of(decls, src, sbn.s, sbn.n) >= 0 { found = true }
          if str_at((src + eff.s), eff.n) == "str" { found = true }
        }
        f = fd.next
      }
      None => { break }
    }
  }
  found
}

## Does this struct's §6.1 BYTE layout land every field at exactly the word-model position — field at
## `field_word_offset * 8`, total size `struct_words * 8` — recursively through its struct fields?
## This is the audit's staging principle made checkable: "for a struct whose every field is 8 bytes
## wide and 8-aligned, the word offsets already ARE the C offsets". Such a child can be written by the
## word constructor and read at §6.1 offsets, or vice versa, with the same result on all four
## backends; anything else is written by one emitter and read by another. `@packed` (its own byte
## cursor), the BYTE tier itself, and a word-tier struct carrying a byte-layout aggregate all answer
## false — each needs its own consumer, not this one.
pub std_struct_is_word_granular := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize, a : rt::Arena) -> bool {
  di := struct_decl_of(decls, src, s, n)
  if di < 0 { return false }
  if is_packed(decls, src, s, n) { return false }
  if std_struct_has_byte_layout(decls, src, s, n, a) { return false }
  d := deref(decl_at(Decl, rt::vec_get(deref(decls), usize(di))))
  ## PASS 1 — a field whose array length is not statically known has no standard byte size at all
  ## (`standard_type_byte_size` panics on `wsize == 0`), so answer false BEFORE any query runs.
  mut f0 := d.fields_head
  mut sized := true
  loop {
    match f0 {
      Some(f0q) => {
        fd0 := deref(fld_p(f0q))
        eff0 := subst_field_ty(decls, src, s, n, fd0.ts, fd0.tl, a)
        ew0 := eff_field_wsize(decls, src, s, n, fd0.ts, fd0.tl, fd0.wsize, a)
        aes0 := arr_field_elem_span(src, eff0.s, eff0.n)
        if ew0 == 0 and aes0.n != 0 { sized = false }
        f0 = fd0.next
      }
      None => { break }
    }
  }
  if not sized { return false }
  ## PASS 2 — every field's two offsets must coincide, and a struct-typed field must itself qualify.
  mut f := d.fields_head
  mut ok := true
  loop {
    match f {
      Some(fq) => {
        fd := deref(fld_p(fq))
        eff := subst_field_ty(decls, src, s, n, fd.ts, fd.tl, a)
        ew := eff_field_wsize(decls, src, s, n, fd.ts, fd.tl, fd.wsize, a)
        bo := standard_field_byte_offset(decls, src, s, n, fd.ns, fd.nl, a)
        wo := field_word_offset(decls, src, s, n, fd.ns, fd.nl, a)
        if bo < 0 or wo < 0 { ok = false }
        if bo != wo * 8 { ok = false }
        sbn := base_type_name(src, eff.s, eff.n)
        if ew == 1 and struct_decl_of(decls, src, sbn.s, sbn.n) >= 0 {
          if not std_struct_is_word_granular(decls, src, eff.s, eff.n, a) { ok = false }
        }
        f = fd.next
      }
      None => { break }
    }
  }
  if standard_struct_bytes(decls, src, s, n, a) != struct_words(decls, src, s, n, a) * 8 { ok = false }
  ok
}

## Is this struct WRITTEN by `emit_struct_assign`'s WORD loop (one machine word per `field_words`)?
## That is the only child representation a containing byte-layout struct can construct in S3(a): the
## outer places such a child at a byte offset that is always a multiple of 8 (its
## `standard_type_byte_align` is 8) and then addresses the child's fields as words. A `@packed`
## child, a BYTE-tier child, and a word-tier child that contains a byte-layout aggregate each need a
## different writer, so they stay fail-loud until their own consumer lands.
pub layout_struct_is_word_stored := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize, a : rt::Arena) -> bool {
  di := struct_decl_of(decls, src, s, n)
  if di < 0 { return false }
  lk := layout_kind(decls, src, s, n, a)
  if layout_kind_is_packed(lk) { return false }
  if layout_kind_is_byte(lk) { return false }
  if std_struct_has_byte_layout(decls, src, s, n, a) { return false }
  ## WORD-GRANULAR is the load-bearing half: x86 writes such a child with `emit_struct_assign` (word
  ## per field) and the three cross backends write it with their own byte-precise recursion, so only a
  ## child whose two images COINCIDE can be constructed identically on all four.
  std_struct_is_word_granular(decls, src, s, n, a)
}

## The natural ALIGNMENT of a type in the standard byte-layout tier.  Native scalar widths use the
## matching byte alignment; ordinary word-model aggregates stay word-aligned.  An explicit `@align`
## on a field is applied by the struct cursor, not in this type query.
pub standard_type_byte_align := fn(decls : ptr(rt::Vec), src : ptr(u8), ts : usize, tl : usize, wsize : usize, a : rt::Arena) -> usize {
  es := arr_field_elem_span(src, ts, tl)
  if es.n != 0 {
    if layout_byte_type_eek(src, es.s, es.n) != 0 { return 1 }
    if wsize == 0 { panic("selfhost: a computed array length has no standard byte layout in this slice") }
    return standard_type_byte_align(decls, src, es.s, es.n, 1, a)
  }
  if wsize == 1 {
    sbn := base_type_name(src, ts, tl)
    if struct_decl_of(decls, src, sbn.s, sbn.n) >= 0 {
      if layout_kind_is_byte(layout_kind(decls, src, ts, tl, a)) { return standard_struct_align(decls, src, ts, tl, a) }
      return 8
    }
    if enum_decl_of(decls, src, ts, tl) >= 0 {
      el := enum_layout(decls, src, ts, tl, a)
      return el.align
    }
    if str_at((src + ts), tl) == "str" { return 8 }
  }
  scalar_byte_size(src, ts, tl)
}

## The SIZE of a type in bytes for the same tier. Arrays use the normative stride rule (size rounded
  ## up to alignment), byte arrays consequently have stride 1, and a WORD-tier aggregate retains its
  ## established word size until that aggregate itself opts into the standard byte tier.
pub standard_type_byte_size := fn(decls : ptr(rt::Vec), src : ptr(u8), ts : usize, tl : usize, wsize : usize, a : rt::Arena) -> usize {
  es := arr_field_elem_span(src, ts, tl)
  if es.n != 0 {
    if wsize == 0 { panic("selfhost: a computed array length has no standard byte layout in this slice") }
    stride := round_up_to(standard_type_byte_size(decls, src, es.s, es.n, 1, a), standard_type_byte_align(decls, src, es.s, es.n, 1, a))
    return wsize * stride
  }
  if wsize == 1 {
    sbn := base_type_name(src, ts, tl)
    if struct_decl_of(decls, src, sbn.s, sbn.n) >= 0 {
      if layout_kind_is_byte(layout_kind(decls, src, ts, tl, a)) { return standard_struct_bytes(decls, src, ts, tl, a) }
      return struct_words(decls, src, ts, tl, a) * 8
    }
    if enum_decl_of(decls, src, ts, tl) >= 0 {
      ## seed form `call_sret_field_return` (scripts/seed_forms.tsv, #2030): the result is bound first.
      el := enum_layout(decls, src, ts, tl, a)
      return el.size
    }
    if str_at((src + ts), tl) == "str" { return 16 }
  }
  scalar_byte_size(src, ts, tl)
}

## The leftmost source position of a tuple type-expression element. Keep this as a separate helper:
## the self-host seed has a known nested-match lowering scar, while the mono path's equivalent helper
## is deliberately a single match.
pub layout_tuple_first_start := fn(e : ptr(Expr)) -> usize {
  match deref(e) {
    Expr::Var(s, n) => { s }
    Expr::Call(cs, cl, na, ah) => { cs }
    Expr::Num | Expr::BoolLit | Expr::Bin | Expr::If | Expr::Match | Expr::StructLit | Expr::Field
      | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index
      | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda
      | Expr::FnRef | Expr::Bitcast | Expr::Loop => { 0 }
  }
}

## Recover the source span of a tuple type argument. The parser represents `(T0, T1, …)` as an
## `ArrayLit`, so the AST carries the elements but not the opening/closing delimiters. This is the
## layout-side twin of lower's mono recovery; keeping it here lets sema collect the same concrete type
## span for a `when size(T)` guard without importing the emitter.
pub tuple_typearg_span := fn(e : ptr(Expr), src : ptr(u8)) -> LSpan {
  if unchecked bitcast(usize, e) == 0 { return LSpan(s = 0, n = 0) }
  match deref(e) {
    Expr::ArrayLit(nel, ehead) => {
      if nel == 0 or not arg_any(ehead) { return LSpan(s = 0, n = 0) }
      e0 := deref(arg_at(ehead, "argument list ended early")).e
      s0 := layout_tuple_first_start(e0)
      if s0 == 0 { return LSpan(s = 0, n = 0) }
      mut op := s0
      mut back := true
      while back and op > 0 {
        op -= 1
        c := str_at((src + op), 1)
        if c == "(" { back = false }
        else if c == "[" { return LSpan(s = 0, n = 0) }
      }
      if back { return LSpan(s = 0, n = 0) }
      mut depth := 0
      mut i := op
      mut cl := op
      mut fwd := true
      while fwd {
        c := str_at((src + i), 1)
        if c == "(" { depth += 1 }
        else if c == ")" {
          depth -= 1
          if depth == 0 { cl = i ; fwd = false }
        }
        i += 1
      }
      if fwd { return LSpan(s = 0, n = 0) }
      LSpan(s = op, n = cl - op + 1)
    }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call
      | Expr::StructLit | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit
      | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked
      | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => { LSpan(s = 0, n = 0) }
  }
}

## The byte size of a tuple type span. Components are laid out in declaration order with natural
## alignment and tail padding, exactly Types §6.1. `standard_type_*` already preserves the established
## word size for aggregate components, so this is byte-precise for the S2 mixed scalar shape while
## remaining neutral for the existing all-word tuple forms.
pub tuple_type_size_bytes := fn(decls : ptr(rt::Vec), src : ptr(u8), ts : usize, tl : usize, a : rt::Arena) -> usize {
  if tl == 0 or str_at((src + ts), 1) != "(" { return 0 }
  mut off : usize = 0
  mut al : usize = 1
  mut i := 0
  mut scanning := true
  while scanning {
    cs := typearg_at(src, ts, 0, usize(i))
    if cs.n == 0 { scanning = false } else {
      ca := standard_type_byte_align(decls, src, cs.s, cs.n, 1, a)
      if ca > al { al = ca }
      off = round_up_to(off, ca)
      off += standard_type_byte_size(decls, src, cs.s, cs.n, 1, a)
      i += 1
    }
  }
  round_up_to(off, al)
}

## The single byte-size ladder used by both the lower's `when` fold and sema's located mirror. The
## layout tier is selected before converting to words: a packed/standard-byte struct reports its exact
## byte size, while the historical word tier retains its rounded word size. Tuple type arguments use
## the same standard product calculator. Unknown names retain the scalar fallback for the lower's
## conservative fold; sema gates that fallback on a known concrete type.
pub layout_type_size_bytes := fn(decls : ptr(rt::Vec), src : ptr(u8), ts : usize, tl : usize, a : rt::Arena) -> usize {
  if tl != 0 and str_at((src + ts), 1) == "(" { return tuple_type_size_bytes(decls, src, ts, tl, a) }
  if is_niche_folded(src, ts, tl) { return 8 }
  sbn := base_type_name(src, ts, tl)
  sdi := struct_decl_of(decls, src, sbn.s, sbn.n)
  if sdi >= 0 {
    lk := layout_kind(decls, src, ts, tl, a)
    if layout_kind_is_packed(lk) { return packed_struct_bytes(decls, src, ts, tl, a) }
    if layout_kind_is_byte(lk) { return standard_struct_bytes(decls, src, ts, tl, a) }
    sw := struct_words(decls, src, ts, tl, a)
    if sw == 0 { return 0 }
    mut bytes := sw * 8
    sa := struct_align_attr(decls, src, ts, tl)
    if sa >= 1 { bytes = round_up_to(bytes, usize(sa)) }
    return bytes
  }
  if is_union_decl(decls, src, ts, tl) { return union_words(decls, src, ts, tl, a) * 8 }
  if enum_decl_of(decls, src, sbn.s, sbn.n) >= 0 {
    ## seed form `call_sret_field_return` (scripts/seed_forms.tsv, #2030): the result is bound first.
    el := enum_layout(decls, src, ts, tl, a)
    return el.size
  }
  type_byte_size(src, ts, tl)
}

## The standard byte offset of a field and the total byte size/alignment of the containing struct.
## Declaration order and padding are exactly Types §6.1.  Unknown fields return -1; all callers must
## keep the existing fail-loud contract rather than falling back to a word offset.
pub standard_struct_align := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize, a : rt::Arena) -> usize {
  di := struct_decl_of(decls, src, s, n)
  if di < 0 { return 1 }
  d := deref(decl_at(Decl, rt::vec_get(deref(decls), usize(di))))
  mut f := d.fields_head
  mut mx : usize = 1
  sa := struct_align_attr(decls, src, s, n)
  if sa >= 1 { mx = usize(sa) }
  loop {
    match f {
      Some(fq) => {
        fd := deref(fld_p(fq))
        eff := subst_field_ty(decls, src, s, n, fd.ts, fd.tl, a)
        ew := eff_field_wsize(decls, src, s, n, fd.ts, fd.tl, fd.wsize, a)
        mut fa := standard_type_byte_align(decls, src, eff.s, eff.n, ew, a)
        ea := field_align_attr(src, fd.ns)
        if ea >= 1 and usize(ea) > fa { fa = usize(ea) }
        if fa > mx { mx = fa }
        f = fd.next
      }
      None => { break }
    }
  }
  mx
}

pub standard_field_byte_offset := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize, fs : usize, fl : usize, a : rt::Arena) -> i64 {
  di := struct_decl_of(decls, src, s, n)
  if di < 0 { return -1 }
  d := deref(decl_at(Decl, rt::vec_get(deref(decls), usize(di))))
  mut f := d.fields_head
  mut off : usize = 0
  mut res : i64 = -1
  loop {
    match f {
      Some(fq) => {
        fd := deref(fld_p(fq))
        eff := subst_field_ty(decls, src, s, n, fd.ts, fd.tl, a)
        ew := eff_field_wsize(decls, src, s, n, fd.ts, fd.tl, fd.wsize, a)
        mut fa := standard_type_byte_align(decls, src, eff.s, eff.n, ew, a)
        ea := field_align_attr(src, fd.ns)
        if ea >= 1 and usize(ea) > fa { fa = usize(ea) }
        off = round_up_to(off, fa)
        if streq(src, fd.ns, fd.nl, fs, fl) { res = i64(off) }
        off += standard_type_byte_size(decls, src, eff.s, eff.n, ew, a)
        f = fd.next
      }
      None => { break }
    }
  }
  res
}

pub standard_struct_bytes := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize, a : rt::Arena) -> usize {
  di := struct_decl_of(decls, src, s, n)
  if di < 0 { return 0 }
  d := deref(decl_at(Decl, rt::vec_get(deref(decls), usize(di))))
  mut f := d.fields_head
  mut off : usize = 0
  loop {
    match f {
      Some(fq) => {
        fd := deref(fld_p(fq))
        eff := subst_field_ty(decls, src, s, n, fd.ts, fd.tl, a)
        ew := eff_field_wsize(decls, src, s, n, fd.ts, fd.tl, fd.wsize, a)
        mut fa := standard_type_byte_align(decls, src, eff.s, eff.n, ew, a)
        ea := field_align_attr(src, fd.ns)
        if ea >= 1 and usize(ea) > fa { fa = usize(ea) }
        off = round_up_to(off, fa)
        off += standard_type_byte_size(decls, src, eff.s, eff.n, ew, a)
        f = fd.next
      }
      None => { break }
    }
  }
  round_up_to(off, standard_struct_align(decls, src, s, n, a))
}

pub field_words := fn(decls : ptr(rt::Vec), src : ptr(u8), ts : usize, tl : usize, wsize : usize, a : rt::Arena) -> usize {
  if wsize == 1 {
    ## STRIP any `(…)` type-args for the struct-decl LOOKUP (a generic-struct field type
    ## `Slice(u8)` streqs the WHOLE name and would miss the `Slice` decl, so a 2-word field would
    ## size as 1 → the next field overwrites it, a silent struct-with-generic-struct-field
    ## miscompile), but pass the FULL span `[ts,tl)` on to `struct_words` so it can recover the
    ## instance's type-args (`subst_field_ty`) when sizing.
    sbn := base_type_name(src, ts, tl)
    if struct_decl_of(decls, src, sbn.s, sbn.n) >= 0 { return struct_words(decls, src, ts, tl, a) }
    ## an ENUM-typed field occupies `1 (discriminant) + max payload arity` words — the parser defaults
    ## its `wsize` to 1, which would let the NEXT field overwrite the enum's payload (a silent
    ## struct-with-enum-field miscompile). Count it like an enum local/element slot.
    ## #792 — a GENERIC enum instance field (`span : Option(u64)`, `r : Result(u64, E)`) is looked up by
    ## its BASE name, as the struct branch above already is: the full parenthesized span names no decl,
    ## so the field was sized as ONE scalar word while its constructor stores `[disc, payload]` — the
    ## next field's store then overwrote the payload, and every read of the field returned that next
    ## field as the payload. The niche-folded `Option(ptr(T))` is exactly pointer-width (Types §6.2/§8),
    ## and `is_niche_folded` is the one place that decides it, so it keeps its single word.
    if is_niche_folded(src, ts, tl) { return 1 }
    gebn := base_type_name(src, ts, tl)
    if enum_decl_of(decls, src, gebn.s, gebn.n) >= 0 {
      ## RAW UNION fields overlap at offset 0 and reserve only the maximum member width, with no
      ## discriminant word. A union is represented by the existing kind-3 decl shape, so this
      ## distinction must happen before the ordinary enum `1 + payload` sizing or a following
      ## struct field would be displaced by one word.
      if is_union_decl(decls, src, ts, tl) { return union_words(decls, src, ts, tl, a) }
      return 1 + enum_inst_words(decls, src, ts, tl, a)
    }
    if str_at((src + ts), tl) == "str" { return 2 }
  }
  ## ARRAY field `[T; N]` (`wsize` = N, the element COUNT — the parser's fixed-array width, or the
  ## comptime-folded `eff_field_wsize` for `[T; <expr>]`; a `[T; 1]` array keeps `wsize == 1` and so
  ## reaches here after the scalar/struct/enum/str probes above miss its bracketed span). Each element
  ## occupies `field_words(T, 1)` words — 1 for a scalar/word element (byte-identical to the old `N`
  ## sizing), `struct_words(T)` for a STRUCT element, `1 + arity` for an ENUM element, 2 for a `str`.
  ## So the field's true word width is `N * per_element_words`; the old code returned bare `N`, which
  ## UNDER-reserved a `[Struct; N]` field's frame block so element stores overran into adjacent slots /
  ## the saved `%rbp` (a SIGILL / silent miscompile — Types §9.4). A non-array span (a tuple `(…)`, or a
  ## scalar with `wsize == 1`) has no leading `[` → `es.n == 0` → `wsize` unchanged (fixpoint-neutral).
  es := arr_field_elem_span(src, ts, tl)
  if es.n != 0 { return wsize * field_words(decls, src, es.s, es.n, 1, a) }
  wsize
}
## TWO QUESTIONS, TWO NAMES (#1056). This answers: does field `[fs,fl)` occupy ONE WORD in the
## layout? It is the query a PLACE needs — the offset arithmetic that lets a scalar field of a struct
## which ALSO has an aggregate field (`s.n` where `S = { c : Col, n : u64 }`) read at its layout word
## offset. Panic-free even for a comptime-value-param type-fn (`uint(N)`), unlike a fresh layout
## resolve.
##
## It is NOT the question "is this field a scalar VALUE", and it must never be used as that answer:
## a nested struct, an enum with no payload, a `[T; 1]` or a one-word tuple occupies ONE WORD while
## its value representation is still an aggregate address, so `== 1` admits reading a pointer as an
## integer. The value question is `field_is_scalar` below, and it is asked once for all four backends.
## The two were one function until #1056 measured that every call site's own comment asks for a
## SCALAR ("a one-word `ldr` at its offset would silently read only its word 0", `src/aarch64.al:4891`)
## while this body could only exclude MULTI-word aggregates — a one-word nested aggregate passed it.
##
## This was two functions, `a64_field_is_scalar` (`src/aarch64.al`) and `rv_field_is_scalar`
## (`src/riscv64.al`), compared over their full bodies: **zero differing lines** once the `a64_`/`rv_`
## prefixes are normalized. One copy now; each emitter keeps its local name as an alias, so no call site
## moved and no emitted byte can differ (#1027, criterion 2). `struct_all_scalar` cannot join this file
## for the same reason it is still duplicated: its body calls `field_type_span`, which is `pub` in
## `lower.al`, and `lower.al` imports this module — hoisting it would make the graph circular.
pub field_occupies_one_word := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize, fs : usize, fl : usize, a : rt::Arena) -> bool {
  di := struct_decl_of(decls, src, s, n)
  if di < 0 { return false }
  d := deref(decl_at(Decl, rt::vec_get(deref(decls), usize(di))))
  mut f := d.fields_head
  mut r := false
  loop {
    match f {
      Some(fq) => {
        fd := deref(fld_p(fq))
        if streq(src, fd.ns, fd.nl, fs, fl) and field_words(decls, src, fd.ts, fd.tl, fd.wsize, a) == 1 { r = true }
        f = fd.next
      }
      None => { break }
    }
  }
  r
}

## Is field `[fs,fl)` of struct `[s,n)` a SCALAR VALUE? THE answer, asked ONCE for all four backends
## (#1056, criterion 2). It resolves the field's TYPE and asks whether that type is an aggregate — it
## does NOT ask about words, because the two questions have different answers: a nested struct, an enum
## with no payload, a `[T; 1]` or a one-word tuple occupies ONE WORD while its value representation is
## still an aggregate address, and loading that word as an integer is a silent wrong value. wasm asked
## this of its own private `wat_field_is_scalar` since #99 for exactly that reason; the twins asked
## `field_occupies_one_word` instead, whose own call sites describe the intent as "THIS FIELD must be
## SCALAR … a one-word `ldr` at its offset would silently read only its word 0" (`src/aarch64.al:4891`)
## — an intent that body could only half enforce, since it excludes multi-word aggregates and admits
## one-word ones. Measured on `main` (`#1056`): no backend returns a wrong value today, because an
## upstream guard (the unsupported nested-`StructLit`) traps first; the weak answer is LATENT, and this
## commit makes it unrepresentable rather than waiting for a shape that reaches it first.
##
## The resolution mirrors `lower.al::field_type_span` step for step — the RAW UNION member types as its
## payload, and a type-PARAM field of a generic INSTANCE substitutes to the instance's type-arg — using
## this file's own `is_union_decl` / `union_member_ty` / `subst_field_ty`, so no import of `lower.al`
## is needed and the module graph stays acyclic. An unresolved field type is `false`: no answer, no
## scalar.
pub field_is_scalar := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize, fs : usize, fl : usize, a : rt::Arena) -> bool {
  if is_union_decl(decls, src, s, n) {
    umt := union_member_ty(decls, src, s, n, fs, fl)
    if umt.n == 0 { return false }
    return not std_ty_aggregate(umt.s, umt.n, decls, src)
  }
  di := struct_decl_of(decls, src, s, n)
  if di < 0 { return false }
  d := deref(decl_at(Decl, rt::vec_get(deref(decls), usize(di))))
  mut f := d.fields_head
  mut r := false
  loop {
    match f {
      Some(fq) => {
        fd := deref(fld_p(fq))
        if streq(src, fd.ns, fd.nl, fs, fl) {
          eff := subst_field_ty(decls, src, s, n, fd.ts, fd.tl, a)
          if eff.n != 0 and not std_ty_aggregate(eff.s, eff.n, decls, src) { r = true }
        }
        f = fd.next
      }
      None => { break }
    }
  }
  r
}

pub struct_words := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize, a : rt::Arena) -> usize {
  ## STRIP `(…)` type-args for the struct-decl LOOKUP so a parenthesized generic-struct instance
  ## span (`Slice(u8)`) resolves its `Slice` decl; the FULL span `[s,s+n)` is kept below for the
  ## per-field `subst_field_ty`/`eff_field_wsize` reads (they re-read the `(…)` args to substitute
  ## an aggregate type-arg into a type-param field).
  sbn := base_type_name(src, s, n)
  di := struct_decl_of(decls, src, sbn.s, sbn.n)
  if di < 0 { return 0 }
  ## THE ORACLE decides the tier once for this whole function (`layout_kind`). A BYTE-tier struct's
  ## reservation must cover its exact byte image, including the scalar shape admitted by CLAYOUT S4
  ## and its recursively supported nested children. A remaining plain struct that only contains an
  ## unsupported byte-layout aggregate is rejected below until all of its consumers share the offsets.
  lk := layout_kind(decls, src, s, n, a)
  if layout_kind_is_byte(lk) {
    return (standard_struct_bytes(decls, src, s, n, a) + 7) / 8
  }
  if not layout_kind_is_packed(lk) and std_struct_has_byte_layout(decls, src, s, n, a) {
    panic("selfhost: a plain struct containing a byte-layout aggregate field is not yet supported by all aggregate consumers — bind the inner value separately or use @packed")
  }
  d := deref(decl_at(Decl, rt::vec_get(deref(decls), usize(di))))
  mut f := d.fields_head
  mut tot : usize = 0
  loop {
    match f {
      Some(fq) => {
        fd := deref(fld_p(fq))
        ## NESTED-GENERIC: a type-PARAM field of a generic INSTANCE (`v : T` in `Box(Pair(u64))`) is sized
        ## as the instance's type-arg (`Pair` → 2 words); gated to aggregate type-args, so a scalar-arg
        ## instance (`Box(u64)`) sizes byte-identically to the un-substituted param `T` (1 word).
        ## COMPTIME-VALUE-GENERIC: a `[T; <expr>]` field (parser `wsize` 0) folds its length against the
        ## instance's comptime-value bindings (`uint(192)` → `[u64; 3]` = 3 words).
        eff := subst_field_ty(decls, src, s, n, fd.ts, fd.tl, a)
        ## SOUNDNESS (I11 / Types §9.4): the current field/index consumers have one word-model stride for
        ## an inline array field, but an element that is itself an array needs a second independent index
        ## and its own nested stride. Before this fence `s.data[i][j]` compiled and the second index fell
        ## through to slot 0, yielding a clean wrong value; the assignment spelling could also disappear in
        ## the parser before lowering. Reject the whole containing struct here, before any backend reserves
        ## or materializes its image, so x86_64 and all cross backends share the same safe boundary.
        if array_type_has_array_element(src, eff.s, eff.n) {
          ll_show_src_line(src, fd.ts)
          panic("selfhost: a fixed-array field whose element is another fixed array is not supported yet — nested array-field addressing is not implemented; rejected rather than silently miscompiled")
        }
        ## The default struct layout is still word-granular. An explicitly byte-typed array field would
        ## therefore be accepted but laid out at an element stride of 8, while Types §6.4 requires stride
        ## 1 for `[u8|i8|bits8; N]`. Keep the correct-or-trap invariant until the shared byte-layout path
        ## exists: `@packed` fields already have a separate byte emitter and remain supported here.
        ## `ew` (the effective field WORD size) is bound BEFORE the fences below: the second fence reads it,
        ## and `:=` locals are function-scoped, so binding it after the read made that fence consult an unset
        ## slot on the first iteration and the PREVIOUS field's `wsize` afterwards. The fence is redundant
        ## today (the `layout_kind` gate above catches the same shape first) but it must be correct before
        ## that gate widens (CLAYOUT S4).
        ew := eff_field_wsize(decls, src, s, n, fd.ts, fd.tl, fd.wsize, a)
        if not layout_kind_is_packed(lk) {
          aes := arr_field_elem_span(src, eff.s, eff.n)
          if aes.n != 0 and layout_byte_type_eek(src, aes.s, aes.n) != 0 { panic("selfhost: a plain struct with a byte fixed-array field is not yet supported by the word-granular aggregate layout; use @packed or wait for the shared byte-layout implementation") }
          if std_type_has_byte_layout(decls, src, eff.s, eff.n, ew, a) { panic("selfhost: a plain struct containing a byte-layout aggregate field is not yet supported by all aggregate consumers — bind the inner value separately or use @packed") }
        }
        tot += field_words(decls, src, eff.s, eff.n, ew, a)
        f = fd.next
      }
      None => { break }
    }
  }
  ## §8 `@packed`: the SLOT reservation (this WORD count) must cover the byte-precise layout — an
  ## `@offset(N)` field can push the highest byte END past the field-count words, so reserve at least
  ## `ceil(packed_bytes/8)` words (else a large-offset packed local would store past its frame block).
  ## Gated on `is_packed` → NEUTRAL for the whole word-layout corpus; for an offset-free packed struct
  ## `tot` (one word per scalar field) already dominates, so this only grows genuinely sparse layouts.
  if layout_kind_is_packed(lk) {
    pw := (packed_struct_bytes(decls, src, s, n, a) + 7) / 8
    if pw > tot { tot = pw }
  }
  tot
}

## STRUCT-WITH-ARRAY-FIELD tier — the CUMULATIVE word offset of field `[fs, fs+fl)` within
## struct `[s, s+n)`: the sum of the `wsize`s of every field declared BEFORE it (-1 if not
## found). So field `f` lives at slot `base_off + field_word_offset` (byte
## `-(base_off + offset + 1) * 8(%rbp)`). For a scalar-only struct each prior field is one
## word, so this equals the declaration index — the pre-existing word-sized layout, identical.
## A struct `{ buf : [u64; 8], len : u64 }` puts `buf` at word 0 and `len` at word 8.
pub field_word_offset := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize, fs : usize, fl : usize, a : rt::Arena) -> i64 {
  ## RAW UNION (spec Types §6.3): every member starts at offset 0 (untagged overlap), so a member read
  ## `u.m` resolves to word 0 for ANY member `m`. Gated on `is_union_decl` → an enum/struct is untouched
  ## (byte-identical, fixpoint-neutral). Returns 0 when `m` is a real member, else -1 (unknown member).
  if is_union_decl(decls, src, s, n) {
    if union_member_ty(decls, src, s, n, fs, fl).n != 0 { return 0 }
    return -1
  }
  ## STRIP `(…)` type-args for the struct-decl LOOKUP so a parenthesized generic-struct instance
  ## span (`Slice(u8)`) resolves its `Slice` decl (else field offsets come back -1 and a nested
  ## `h.s.len` reads the wrong slot); FULL span `[s,s+n)` kept for the per-field subst reads.
  sbn := base_type_name(src, s, n)
  di := struct_decl_of(decls, src, sbn.s, sbn.n)
  if di < 0 { return -1 }
  d := deref(decl_at(Decl, rt::vec_get(deref(decls), usize(di))))
  mut f := d.fields_head
  mut off : usize = 0
  mut res := -1
  loop {
    match f {
      Some(fq) => {
        fd := deref(fld_p(fq))
        if streq(src, fd.ns, fd.nl, fs, fl) { res = i64(off) }
        ## NESTED-GENERIC: advance by the substituted field width (a `Pair`-typed param field is 2 words),
        ## so a later field's offset — and the READ side that funnels through here — stays consistent with
        ## `struct_words`. Gated to aggregate type-args (scalar-arg instances are byte-identical).
        ## COMPTIME-VALUE-GENERIC: a `[T; <expr>]` field advances by its folded length (see `struct_words`).
        eff := subst_field_ty(decls, src, s, n, fd.ts, fd.tl, a)
        ew := eff_field_wsize(decls, src, s, n, fd.ts, fd.tl, fd.wsize, a)
        off += field_words(decls, src, eff.s, eff.n, ew, a)
        f = fd.next
      }
      None => { break }
    }
  }
  res
}

## Is field `[fs,fl)` of struct type `[s,s+n)` a FLOAT (`f64`/`f32`)? The native backends' float
## detectors call this (the shared dual of `lower::field_type_span`). False if struct/field unknown.
pub field_type_is_float := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize, fs : usize, fl : usize, a : rt::Arena) -> bool {
  di := struct_decl_of(decls, src, s, n)
  if di < 0 { return false }
  d := deref(decl_at(Decl, rt::vec_get(deref(decls), usize(di))))
  mut f := d.fields_head
  mut r := false
  loop {
    match f {
      Some(fq) => {
        fd := deref(fld_p(fq))
        if streq(src, fd.ns, fd.nl, fs, fl) { if fd.tl != 0 { tn := str_at((src + fd.ts), fd.tl) ; if tn == "f64" { r = true } ; if tn == "f32" { r = true } } }
        f = fd.next
      }
      None => { break }
    }
  }
  r
}

## §8 BYTE-PRECISE LAYOUT — the `@packed` lever (spec Types §8). The default layout is the word-sized
## model (I6): every field ≥1 whole word, `struct_words`/`field_word_offset` above. A struct carrying
## the `@packed` attribute overrides that with a BYTE-precise layout: fields at their natural byte
## offsets, alignment 1, NO padding, size = sum of the field byte sizes. These siblings compute that
## byte layout; they fire ONLY for an attributed struct (see `is_packed`), so an un-attributed struct
## keeps the word-sized path BYTE-IDENTICALLY — the change is fixpoint-neutral (`src/`+`lib/` declare no
## `@packed` struct) and full-e2e-safe (the whole existing corpus is unchanged).
##
## Is the struct named `[s, s+n)` declared `@packed`? Resolve its decl (by tail name), then SOURCE-SCAN
## forward from the DECL's own name over `:=` + whitespace for the `@packed` marker — a VALUE-position
## prefix attribute (`Name := @packed struct {…}`, the spec's `@align(N) T` prefix surface). Mirrors the
## `lower::extern_symbol` source-scan discipline: the parser consumes+discards `@packed`, so the lower
## recovers it here (no `Decl` field — AST-neutral, so the fixpoint stays stable). Scanning from the
## resolved DECL name (not the use-site span) means a use anywhere (`size(P)`, a slot's stored type span)
## resolves the attribute correctly. False for every non-packed / unresolved type.
pub is_packed := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize) -> bool {
  di := struct_decl_of(decls, src, s, n)
  if di < 0 { return false }
  d := deref(decl_at(Decl, rt::vec_get(deref(decls), usize(di))))
  ## the DECLARATION-PREFIX spelling `@packed Pk := struct {…}` (Declarations §2.3 / Grammar §3.2) is
  ## the same declaration as the value-position one and gets the same layout — it used to be parsed
  ## and then silently discarded (a `@packed` struct laid out unpacked, with no diagnostic).
  if _decl_prefix_attr(src, d.name_start, "packed").s != 0 { return true }
  mut p := d.name_start + d.name_len
  while str_at((src + p), 1) == " " or str_at((src + p), 1) == "\n" or str_at((src + p), 1) == "\t" or str_at((src + p), 1) == "\r" { p = p + 1 }
  if str_at((src + p), 2) != ":=" { return false }
  p = p + 2
  while str_at((src + p), 1) == " " or str_at((src + p), 1) == "\n" or str_at((src + p), 1) == "\t" or str_at((src + p), 1) == "\r" { p = p + 1 }
  if str_at((src + p), 7) != "@packed" { return false }
  ## boundary: `@packed` must be a whole attribute (the next byte is whitespace before `struct`), not the
  ## prefix of a longer ident — mirrors `extern_symbol`'s whole-attribute check.
  bc := str_at((src + p + 7), 1)
  if bc == " " or bc == "\n" or bc == "\t" or bc == "\r" { return true }
  false
}

## §8.1 `@require(pred) T` VALIDITY CONTRACT — the PREDICATE span of a require-typed alias `[s, s+n)`.
## A require type is recorded (parser) as a BRAND-SHAPED decl (kind 0, arity 1, ret_ts/ret_tl = the
## underlying scalar T) so `Name(v)` resolves/converts to T; the `@require(pred)` marker text stays in
## `src`. This SOURCE-SCAN (the `is_packed`/`enum_repr_ty` discipline — no AST field) finds that decl
## by tail name, walks its RHS `:= @require( <pred> )`, and returns the balanced inner `<pred>` span
## (whitespace-trimmed) — for a NAMED-fn predicate the bare fn ident. Returns `{0,0}` when the type
## carries no require contract (a plain brand / any other decl / a malformed RHS), so the construction-
## site check is DORMANT for every non-require type — the self-host build (no `@require` in src/lib)
## stays byte-identical (the TOOL-1 fixpoint holds). The parser guarantees the `( … )` is balanced, so
## the scan terminates at the matching `)`.
## The best-ranked (Modules §3) declaration of the UNARY type-wrapper shape a brand and an
## `@require` contract share (kind 0, `arity == 1`, an underlying type in `ret_ts/ret_tl`), or -1.
## Extracted so `require_pred`'s single-pass source scan can SKIP the candidates §3 makes unnameable
## without being restructured: it had taken the FIRST match, which is why a decoy `Nz := @require(bad)
## u64` sorting BEFORE the ancestor's ran the WRONG predicate (measured: a trap instead of 42).
unary_type_decl_ranked := fn(decls : ptr(rt::Vec), src : ptr(u8), ns : usize, nl : usize) -> i64 {
  cnt := rt::vec_len(deref(decls))
  nmod := type_naming_at(src, ns)
  mut best := 0 - 1
  mut besti := 0 - 1
  th := _fnv_name(src, ns, nl)
  mut jc := lni_lo(decls, cnt, th)
  jce := lni_hi(decls, cnt, th)
  mut i := 0
  while jc < jce {
    i = lni_at(decls, cnt, jc)
    jc = jc + 1
    if lni_skip(decls, cnt, i, th) == false {
      d := deref(decl_get(decls, i))
      if d.kind == 0 and d.arity == 1 and d.ret_tl != 0 and streq(src, d.name_start, d.name_len, ns, nl) {
        r := type_mod_rank_in(src, d.mod_start, d.mod_len, nmod)
        if r >= 0 and r > best { best = r; besti = i64(i) }
      }
    }
  }
  besti
}

pub require_pred := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize) -> LSpan {
  cnt := rt::vec_len(deref(decls))
  nm := name_tail(src, s, n)
  ## -1 = no candidate is nameable from here (or no naming module is published) -> every candidate
  ## stays admissible and the historical first-match answer is preserved.
  win := unary_type_decl_ranked(decls, src, nm.s, nm.n)
  th := _fnv_name(src, nm.s, nm.n)
  mut jc := lni_lo(decls, cnt, th)
  jce := lni_hi(decls, cnt, th)
  mut i := 0
  while jc < jce {
    i = lni_at(decls, cnt, jc)
    jc = jc + 1
    d := deref(decl_get(decls, i))
    if d.kind == 0 and d.arity == 1 and d.ret_tl != 0 and streq(src, d.name_start, d.name_len, nm.s, nm.n)
       and (win < 0 or i64(i) == win) {
      mut p := d.name_start + d.name_len
      while str_at((src + p), 1) == " " or str_at((src + p), 1) == "\n" or str_at((src + p), 1) == "\t" or str_at((src + p), 1) == "\r" { p = p + 1 }
      if str_at((src + p), 2) != ":=" { return LSpan(s = 0, n = 0) }
      p = p + 2
      while str_at((src + p), 1) == " " or str_at((src + p), 1) == "\n" or str_at((src + p), 1) == "\t" or str_at((src + p), 1) == "\r" { p = p + 1 }
      ## Both normative surfaces are accepted: `@require(pred) T` and `T.require(pred)`.
      ## The parser has already recorded the underlying type in `ret_ts/ret_tl`; for the UFCS form,
      ## verify that the source's receiver is that same bare type so an ordinary `value.require(...)`
      ## binding can never acquire a validity contract by accident.
      if str_at((src + p), 8) == "@require" {
        p = p + 8
      } else {
        bs := p
        while str_at((src + p), 1) != " " and str_at((src + p), 1) != "\n" and str_at((src + p), 1) != "\t" and str_at((src + p), 1) != "\r" and str_at((src + p), 1) != "." { p = p + 1 }
        be := p
        while str_at((src + p), 1) == " " or str_at((src + p), 1) == "\n" or str_at((src + p), 1) == "\t" or str_at((src + p), 1) == "\r" { p = p + 1 }
        if str_at((src + p), 1) != "." { return LSpan(s = 0, n = 0) }
        p = p + 1
        while str_at((src + p), 1) == " " or str_at((src + p), 1) == "\n" or str_at((src + p), 1) == "\t" or str_at((src + p), 1) == "\r" { p = p + 1 }
        if str_at((src + p), 7) != "require" or not streq(src, d.ret_ts, d.ret_tl, bs, be - bs) { return LSpan(s = 0, n = 0) }
        p = p + 7
      }
      while str_at((src + p), 1) == " " or str_at((src + p), 1) == "\n" or str_at((src + p), 1) == "\t" or str_at((src + p), 1) == "\r" { p = p + 1 }
      if str_at((src + p), 1) != "(" { return LSpan(s = 0, n = 0) }
      p = p + 1
      mut depth := 1
      ps := p
      while depth != 0 {
        c := str_at((src + p), 1)
        if c == "(" { depth = depth + 1 }
        else if c == ")" { depth = depth - 1 }
        if depth != 0 { p = p + 1 }
      }
      mut a0 := ps
      mut b0 := p
      while a0 < b0 and (str_at((src + a0), 1) == " " or str_at((src + a0), 1) == "\n" or str_at((src + a0), 1) == "\t" or str_at((src + a0), 1) == "\r") { a0 = a0 + 1 }
      while b0 > a0 and (str_at((src + (b0 - 1)), 1) == " " or str_at((src + (b0 - 1)), 1) == "\n" or str_at((src + (b0 - 1)), 1) == "\t" or str_at((src + (b0 - 1)), 1) == "\r") { b0 = b0 - 1 }
      return LSpan(s = a0, n = b0 - a0)
    }
    i += 1
  }
  LSpan(s = 0, n = 0)
}

## The BYTE size of a SCALAR field type `[ts, ts+tl)` for the packed layout (spec §8 / the machine
## model). The canonical sub-word rows live in `scalar_width`; this wrapper retains the public query's
## established 8-byte answer for word-sized, aggregate, and unresolved names. A `@packed` struct in
## this increment carries SCALAR fields only; a non-scalar field would size as 8 here (the word default).
pub scalar_byte_size := fn(src : ptr(u8), ts : usize, tl : usize) -> usize {
  w := scalar_width::subword_bytes(src, ts, tl)
  if w != 0 { return w }
  8
}

## ─── The scalar TYPE-NAME decisions, shared by every backend ───────────────
##
## `src/aarch64.al`, `src/riscv64.al` and `src/wat.al` each carried its own private copy of the six
## predicates below, byte-for-byte identical in all three. They answer ONE question each — "is this
## type name signed / unsigned / float / narrow / an integer conversion", and "does this byte end a
## type token" — and none of them has a target-dependent answer: the language decides them, not the
## machine. Three copies of a glyph list is the exact shape that produced the `op=` defect (three
## source scans listing different operator subsets rejected a valid program AND accepted a write to
## an immutable binding), and the same shape is live here today: `src_ann_float` on aarch64 and wat
## scanned with an INLINE stop set while riscv64 routed through `tok_stop`, so the three disagreed
## about where a type token ends. One home, one answer.
##
## The x86_64 lower keeps its own fourth copies (`src/lower.al`) — a different lane owns that file,
## so routing it here is a follow-up, not this change.

## Does byte `c` TERMINATE a type token in an annotation scan? The whitespace/assignment/statement
## separators plus the two closers that end a parenthesised or argument-list type.
pub ann_tok_stop := fn(c : str) -> bool {
  c == " " or c == "=" or c == "\n" or c == "\t" or c == "" or c == ";" or c == "," or c == ")"
}

## Is the type name `[ts, ts+tl)` a SIGNED integer? (Types §4 — the `i*` family plus `isize`.)
pub scalar_name_is_signed := fn(src : ptr(u8), ts : usize, tl : usize) -> bool {
  tx := str_at((src + ts), tl)
  tx == "i8" or tx == "i16" or tx == "i32" or tx == "i64" or tx == "isize"
}

## Is the type name `[ts, ts+tl)` an UNSIGNED integer? (The `u*` family plus `usize`.)
pub scalar_name_is_unsigned := fn(src : ptr(u8), ts : usize, tl : usize) -> bool {
  tx := str_at((src + ts), tl)
  tx == "u8" or tx == "u16" or tx == "u32" or tx == "u64" or tx == "usize"
}

## Is the type name `[ts, ts+tl)` a FLOAT? An EMPTY span is not a float — a failed annotation scan
## returns `tl == 0` and must not be read as `f64`.
pub scalar_name_is_float := fn(src : ptr(u8), ts : usize, tl : usize) -> bool {
  if tl == 0 { return false }
  nm := str_at((src + ts), tl)
  nm == "f64" or nm == "f32"
}

## The SUB-WORD integer name in `[ts, ts+tl)`, or `""` when the type is word-width (or not an
## integer). The caller uses the returned name to pick its own narrowing instruction, so the NAME is
## shared and the encoding stays per-target.
pub scalar_name_narrow := fn(src : ptr(u8), ts : usize, tl : usize) -> str {
  tx := str_at((src + ts), tl)
  if tx == "u8" or tx == "u16" or tx == "u32" or tx == "i8" or tx == "i16" or tx == "i32" { return tx }
  ""
}

## Is `name` one of the integer CONVERSION built-ins (`u8(x)` … `isize(x)`)? A call to one of these
## is a width/signedness cast, not a user function call.
pub scalar_name_is_int_conv := fn(name : str) -> bool {
  name == "u8" or name == "u16" or name == "u32" or name == "u64" or name == "usize" or name == "i8" or name == "i16" or name == "i32" or name == "i64" or name == "isize"
}

## Is the `bitcast` TARGET text `[ts, ts+tl)` a bare, representation-significant NARROW SCALAR?
## Types §3.4 makes a bitcast the identity on the block and §4.4 requires equal bit-width, so a
## narrow destination must present exactly the TARGET type's machine word rather than inherit the
## source's sign-extension bits. A complete `ptr(...)` target is deliberately NOT this shape: the
## pointer VALUE stays a word identity and only its POINTEE width reaches a deref load/store.
##
## All four emitters (`src/lower.al`, `src/aarch64.al`, `src/riscv64.al`, `src/wat.al`) carried a
## byte-identical private copy of this predicate and of the narrow-name dispatch below — the `op=`
## shape again, and the one decision the four must never disagree about, because a backend that
## answers "no" here silently emits the un-normalized word. One home, one answer.
pub bitcast_target_is_narrow_scalar := fn(src : ptr(u8), ts : usize, tl : usize) -> bool {
  if tl >= 4 and str_at((src + ts), 4) == "ptr(" { return false }
  scalar_width::subword_bytes(src, ts, tl) != 0
}

## The narrow bitcast target's byte width (1 / 2 / 4) keyed by NAME, or 0 when `name` is not a narrow
## target. `scalar_width::subword_bytes` answers the same question for a source SPAN; the emitters
## already hold the name text, so this is its name-keyed dual and lives in the same home. `bitsN`,
## `bool`, `char` and `f32` are raw bit-pattern targets and are sized here for exactly that reason.
pub bitcast_narrow_bytes := fn(name : str) -> usize {
  if name == "u8" or name == "i8" or name == "bits8" or name == "bool" { return 1 }
  if name == "u16" or name == "i16" or name == "bits16" { return 2 }
  if name == "u32" or name == "i32" or name == "bits32" or name == "char" or name == "f32" { return 4 }
  0
}

## Does the narrow bitcast target `name` present a SIGNED integer? Only the `iN` types do; every
## other narrow target (`uN`, `bitsN`, `bool`, `char`, `f32`) is a raw low-N-byte pattern whose
## destination word is the ZERO-extension — which is byte-for-byte what each backend's own unsigned
## narrowing conversion already emits, so the emitters keep only their two encodings, not a list.
pub bitcast_narrow_is_signed := fn(name : str) -> bool {
  name == "i8" or name == "i16" or name == "i32"
}

## The MINIMUM value of a SIGNED narrow integer name — `i8` → -128, `i16` → -32768,
## `i32` → -2147483648 — and 0 for every other name (a native width, an unsigned `uN`, a `bitsN`,
## or an unresolved type).
##
## Concurrency §6.1 puts `MIN / -1` in the checked-overflow set at EVERY signed width, and each
## backend's division guard compared the dividend against the 64-bit `INT64_MIN` alone. A narrow
## dividend can never equal that, so `(-128 : i8) / (-1 : i8)` produced 128 — a value outside `i8`
## living in an `i8` binding, on all four backends (#606). The bound the guard needs is the
## OPERAND's own minimum, and WHICH NUMBER that is, is one language-level decision the four
## emitters must never disagree about; the ENCODING of the comparison stays per-target. The zero
## answer is what selects each backend's unchanged native-width arm, so a `u64`/`i64` divide keeps
## its previous bytes exactly.
##
## `%` deliberately has no caller here: `MIN % -1` is 0, representable at every width, and the
## remainder is not a member of the checked-overflow set.
## The open interval (lo, hi) of f64 values whose truncation toward zero fits the integer `name`, as
## f64 bit patterns. Each bound is the first value OUTSIDE: `lo` is MIN - 1 (for i64 the next f64
## below -2^63, since -2^63 - 1 is not an f64), `hi` is MAX + 1. The patterns come from an exact f64
## encoder; `test/accept_f2i_range_edges.al` and the `trap_f2i_*` fixtures probe both sides. One table
## for every backend (#1374): x86_64 `emit_f2i`, aarch64 `a64_emit_f2i_guard`, riscv64
## `rv_emit_f2i_guard`, wasm `wat_f2i_pre`.
pub F2iBounds := struct { lo : str, hi : str }
pub f2i_bounds := fn(name : str) -> F2iBounds {
  if name == "i8" { return F2iBounds(lo = "0xc060200000000000", hi = "0x4060000000000000") }
  if name == "i16" { return F2iBounds(lo = "0xc0e0002000000000", hi = "0x40e0000000000000") }
  if name == "i32" { return F2iBounds(lo = "0xc1e0000000200000", hi = "0x41e0000000000000") }
  if name == "u8" { return F2iBounds(lo = "0xbff0000000000000", hi = "0x4070000000000000") }
  if name == "u16" { return F2iBounds(lo = "0xbff0000000000000", hi = "0x40f0000000000000") }
  if name == "u32" { return F2iBounds(lo = "0xbff0000000000000", hi = "0x41f0000000000000") }
  if name == "u64" or name == "usize" { return F2iBounds(lo = "0xbff0000000000000", hi = "0x43f0000000000000") }
  ## i64 / isize
  F2iBounds(lo = "0xc3e0000000000001", hi = "0x43e0000000000000")
}

pub narrow_signed_min := fn(name : str) -> i64 {
  if name == "i8" { return 0 - 128 }
  if name == "i16" { return 0 - 32768 }
  if name == "i32" { return 0 - 2147483648 }
  0
}

## Is byte `[p]` a blank inside a TYPE text? Bounded by the caller's `[ts, ts+tl)` extent.
pub type_text_blank := fn(src : ptr(u8), p : usize) -> bool {
  c := str_at((src + p), 1)
  c == " " or c == "\n" or c == "\t" or c == "\r"
}

## The POINTEE text of a pointer TYPE text `ptr( [mut] T )` occupying exactly `[ts, ts+tl)`, or a
## zero length when the text is not that shape. Every read is bounded by `tl` — the caller's own
## extent — so this never scans past the type it was handed.
##
## Tolerant of the token spacing the grammar permits (`ptr (mut u8)`, `ptr( mut u8 )`, `ptr( u8 )`):
## the pointer bitcast target now reaches the lowerers as the VERBATIM source text rather than a
## pre-extracted pointee token, so a fixed `ptr(` + `mut ` prefix test would resolve the canonical
## spelling and silently fall back to a word-sized `deref` on the spaced ones — the same 7-byte
## over-read this whole mechanism exists to prevent. One home for the parse: `src/wat.al` and the
## `src/lower.al` deref-width/signedness readers all ask here.
ptr_target_pointee := fn(src : ptr(u8), ts : usize, tl : usize) -> LSpan {
  if tl < 6 { return LSpan(s = 0, n = 0) }
  e := ts + tl
  if str_at((src + ts), 3) != "ptr" { return LSpan(s = 0, n = 0) }
  mut p := ts + 3
  while p < e and type_text_blank(src, p) { p = p + 1 }
  if p >= e or str_at((src + p), 1) != "(" { return LSpan(s = 0, n = 0) }
  p = p + 1
  mut q := e
  while q > p and type_text_blank(src, q - 1) { q = q - 1 }
  if q <= p or str_at((src + (q - 1)), 1) != ")" { return LSpan(s = 0, n = 0) }
  q = q - 1
  while p < q and type_text_blank(src, p) { p = p + 1 }
  while q > p and type_text_blank(src, q - 1) { q = q - 1 }
  ## an optional `mut` marker, separated from the pointee by at least one blank
  if q - p > 4 and str_at((src + p), 3) == "mut" and type_text_blank(src, p + 3) {
    p = p + 3
    while p < q and type_text_blank(src, p) { p = p + 1 }
  }
  if q <= p { return LSpan(s = 0, n = 0) }
  LSpan(s = p, n = q - p)
}

## The pointee START and LENGTH of `ptr_target_pointee`, handed back as plain words. A cross-module
## STRUCT return truncates in the aarch64/wat emit contexts under the frozen seed (the `typearg_at`
## landmine recorded in `src/aarch64.al`), so the shared query publishes two scalars and the private
## helper above keeps the single parse.
pub ptr_target_pointee_s := fn(src : ptr(u8), ts : usize, tl : usize) -> usize {
  ptr_target_pointee(src, ts, tl).s
}
pub ptr_target_pointee_n := fn(src : ptr(u8), ts : usize, tl : usize) -> usize {
  ptr_target_pointee(src, ts, tl).n
}

## #768 / #858 — the slot kind a match payload binding takes when it POINTS at `[ps, ps+pn)`: 7
## (pointer-to-struct) over a declared struct, 6 (pointer-to-enum) over a declared enum — the kinds an
## annotated `p : ptr(S)` / `p : ptr(E)` local gets, so `deref(p).f`, `n := deref(p)` and
## `match deref(p)` resolve the pointee. 0 for no pointee or any other one: the binding stays the
## scalar word it was.
pub pointee_agg_kind := fn(decls : ptr(rt::Vec), src : ptr(u8), ps : usize, pn : usize) -> u8 {
  if pn == 0 { return 0 }
  if struct_decl_of(decls, src, ps, pn) >= 0 { return 7 }
  if enum_decl_of(decls, src, ps, pn) >= 0 { return 6 }
  0
}

## #808 — the word width of one ENUM element `[es, es+en)` of an array, a slice or a tuple: ONE word for a
## NICHE-FOLDED `Option(ptr(T))` (Types §6.2/§8 — pointer-width in every position, so `[Option(ptr(T)); N]`
## is N words), else the discriminant plus the widest payload. Every element-stride decision asks this.
pub enum_elem_words := fn(decls : ptr(rt::Vec), src : ptr(u8), es : usize, en : usize, a : rt::Arena) -> usize {
  if is_niche_folded(src, es, en) { return 1 }
  1 + enum_inst_words(decls, src, es, en, a)
}

## Is the preserved bitcast TARGET a complete pointer type (`ptr( [mut] T )`)? The parser preserves an
## `Expr::Bitcast` in exactly four shapes: a `ptr(<sub-word scalar>)` target (kept for the pointee
## width a `deref` must move), a bare narrow scalar target (kept for the destination word's
## representation), a bare USER aggregate name (kept so a local bound from it resolves its fields),
## and a `ptr(<user type>)` target (kept so such a local is a pointer-to-struct). This predicate
## separates the two POINTER shapes from the aggregate one, and it is the second decision the
## emitters must never disagree about: a POINTER value is one machine word, so the node lowers to its
## inner value unchanged (Types §4.4 — a bitcast is the identity on the bits), whereas an aggregate
## target is not a single word and has no scalar-position lowering on the non-x86 backends.
##
## The parse is `ptr_target_pointee`'s, so every spelling the grammar admits answers the same —
## `ptr(u8)`, `ptr( mut u8 )` and `ptr (mut u8)` are all pointers. A fixed `"ptr("` prefix test (which
## is all `bitcast_target_is_narrow_scalar` needs, because it only has to answer "not a narrow
## scalar") would call `ptr (mut u8)` an aggregate and send a pointer to the aggregate fence.
pub bitcast_target_is_pointer := fn(src : ptr(u8), ts : usize, tl : usize) -> bool {
  ptr_target_pointee_n(src, ts, tl) != 0
}

## ─── The POINTEE WIDTH a `deref` through a bitcast-made pointer must move ───
##
## Issue #441 — the two halves of this are ONE decision and must land together. Making a pointer
## `bitcast` the machine-word identity on aarch64/riscv64 (above) hands those backends a pointer they
## previously refused, and their `deref` load/store moves a full WORD unconditionally. For a
## `ptr(<sub-word scalar>)` target — the very shape the parser preserves the node for — that is a
## 7-byte OVER-READ on a load and a 7-byte neighbour CLOBBER on a store: a wrong value where there
## had been a trap, which I11 forbids. Measured before this existed: `test/scalar_width_matrix.al`
## went 133 → 1 on both backends.
##
## The two backends use this width for OPPOSITE decisions. The LOAD narrows: reading the right number
## of bytes cannot corrupt anything, and it is what makes those probes answer. The STORE REFUSES (a
## located trap in each emitter) because a narrow store makes the destination's byte image observable
## at sub-word granularity, and neither backend lays out a `@repr(T)` enum tag to spec yet — measured,
## a narrow store took `test/repr_tag_store.al` to 20 where x86_64 answers 42. Same width, two
## verdicts, one home for the number.
##
## `src/lower.al` answers the same question for x86_64 through `deref_pointee_bytes` /
## `deref_pointee_signed`, but its recovery hangs off `LCtx` slots the other backends do not have.
## What those backends DO have is the AST plus `local_decl_assign`, and that is enough for the two
## shapes a pointer bitcast produces: the node as the direct `deref` operand, and a local bound from
## it. Anything else answers 8 / unsigned — the pre-existing word move, byte-for-byte — so this
## narrows ONLY code the pointer identity above newly made reachable.
##
## The two queries publish plain scalars rather than a span: a cross-module STRUCT return truncates in
## the aarch64/wat emit contexts under the frozen seed (the `typearg_at` landmine `ptr_target_pointee_s`
## already exists for).

## The `:=` RHS value of the local named `[ns, nl)` among `head`'s TOP-LEVEL statements, or null. A
## local declared inside a nested block is not found, which answers "unknown" and keeps the word move.
local_assign_value := fn(head : Option(ptr(mut Stmt)), src : ptr(u8), ns : usize, nl : usize) -> ptr(Expr) {
  d : Option(ptr(mut Stmt)) = local_decl_assign(head, src, ns, nl)
  mut r := unchecked bitcast(ptr(Expr), 0)
  match d {
    Some(dq) => {
      st := deref(stmt_p(Stmt, dq))
    match st {
      Stmt::Assign(ans, anl, v, nx) => { r = v }
      Stmt::While | Stmt::FieldAssign | Stmt::Return | Stmt::If | Stmt::Match | Stmt::For
        | Stmt::DerefAssign | Stmt::IndexAssign | Stmt::IndexFieldAssign | Stmt::FieldPathAssign
        | Stmt::Loop | Stmt::Break | Stmt::Continue | Stmt::ExprStmt | Stmt::CompIf | Stmt::CompFor
        | Stmt::CompMatch | Stmt::CompForRange | Stmt::Unchecked | Stmt::AllocWith => {}
    }
  }
    None => {}
  }
  r
}

## The POINTER target span of a preserved `bitcast` reached DIRECTLY from `p` (seeing through an
## `unchecked` wrapper). A non-pointer preserved target (a bare narrow scalar, a user aggregate name)
## answers zero: only a pointer target carries a pointee width.
bitcast_ptr_target_here := fn(p : ptr(Expr), src : ptr(u8)) -> LSpan {
  mut r := LSpan(s = 0, n = 0)
  match deref(p) {
    Expr::Unchecked(inner) => { r = bitcast_ptr_target_here(inner, src) }
    Expr::Bitcast(inner, ts, tl) => {
      if ptr_target_pointee_n(src, ts, tl) != 0 { r = LSpan(s = ts, n = tl) }
    }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call
      | Expr::StructLit | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit
      | Expr::ArrayLit | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField
      | Expr::Lambda | Expr::FnRef | Expr::Loop => {}
  }
  r
}

## The same span, also seeing through a LOCAL bound from such a bitcast (`p8 := bitcast(ptr(bits8), a)`
## then `deref(p8)`). The local's RHS is resolved by `bitcast_ptr_target_here`, NOT by this function,
## so a `q := p` chain terminates after one hop instead of walking bindings recursively.
bitcast_ptr_target_of := fn(p : ptr(Expr), head : Option(ptr(mut Stmt)), src : ptr(u8)) -> LSpan {
  direct := bitcast_ptr_target_here(p, src)
  if direct.n != 0 { return direct }
  mut vs : usize = 0
  mut vn : usize = 0
  match deref(p) {
    Expr::Var(s, n) => { vs = s ; vn = n }
    Expr::Num | Expr::BoolLit | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit
      | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit
      | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked
      | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => {}
  }
  if vn == 0 { return LSpan(s = 0, n = 0) }
  v := local_assign_value(head, src, vs, vn)
  if unchecked bitcast(usize, v) == 0 { return LSpan(s = 0, n = 0) }
  bitcast_ptr_target_here(v, src)
}

## The pointee BYTE WIDTH (1 / 2 / 4 / 8) a `deref` LOAD/STORE through pointer expression `p` must
## move. 8 whenever the pointee is word-sized, an aggregate, or unrecoverable — the unchanged word move.
pub deref_bitcast_pointee_bytes := fn(p : ptr(Expr), head : Option(ptr(mut Stmt)), src : ptr(u8)) -> usize {
  t := bitcast_ptr_target_of(p, head, src)
  if t.n == 0 { return 8 }
  ps := ptr_target_pointee_s(src, t.s, t.n)
  pn := ptr_target_pointee_n(src, t.s, t.n)
  if pn == 0 { return 8 }
  scalar_byte_size(src, ps, pn)
}

## Does that pointee present a SIGNED integer? Only the `iN` family; every other narrow pointee
## (`uN`, `bitsN`, `bool`, `char`, `f32`) is a raw low-N-byte pattern whose word is the zero-extension.
pub deref_bitcast_pointee_signed := fn(p : ptr(Expr), head : Option(ptr(mut Stmt)), src : ptr(u8)) -> bool {
  t := bitcast_ptr_target_of(p, head, src)
  if t.n == 0 { return false }
  ps := ptr_target_pointee_s(src, t.s, t.n)
  pn := ptr_target_pointee_n(src, t.s, t.n)
  if pn == 0 { return false }
  scalar_name_is_signed(src, ps, pn)
}

## ─── The ANNOTATION SOURCE SCAN, shared by every backend ───────────────────
##
## One scan, three questions. Given a position just past a NAME in the source (a local binding's
## name, a global decl's name), each of these skips blanks, requires a `:`, refuses `:=` (an
## INFERRED binding carries no annotation), then reads the type token up to `ann_tok_stop` and asks
## its own predicate of it. The three backends each carried its own copy of all three — nine copies
## of one scan — and they were byte-for-byte identical, which is exactly why they must stop being
## nine: the `op=` defect was three copies of a source scan that had drifted apart.
##
## The scan is a RECOVERY, not the parser: the annotation is read back out of the source because
## `Stmt::Assign` does not carry it. Its answers are one-directional — a failed scan returns
## "unknown" (false / ""), never a wrong type — so a caller that misses an annotation falls back to
## the conservative default rather than to a wrong width.

## The shared prefix: skip blanks, require `:`, refuse `:=`, and return the type token's span.
## `n == 0` means "no annotation here" and every caller must read it that way.
ann_scan_span := fn(src : ptr(u8), pos : usize) -> LSpan {
  mut i := pos
  mut go := true
  while go { if str_at((src + i), 1) == " " { i = i + 1 } else { go = false } }
  if str_at((src + i), 1) != ":" { return LSpan(s = 0, n = 0) }
  i = i + 1
  go = true
  while go { if str_at((src + i), 1) == " " { i = i + 1 } else { go = false } }
  if str_at((src + i), 1) == "=" { return LSpan(s = 0, n = 0) }   ## `:=` — inferred, no annotation
  tstart := i
  go = true
  while go { if ann_tok_stop(str_at((src + i), 1)) { go = false } else { i = i + 1 } }
  LSpan(s = tstart, n = i - tstart)
}

## Is the annotation at `pos` a SIGNED integer type?
pub ann_scan_signed := fn(src : ptr(u8), pos : usize) -> bool {
  sp := ann_scan_span(src, pos)
  if sp.n == 0 { return false }
  scalar_name_is_signed(src, sp.s, sp.n)
}

## Is the annotation at `pos` an UNSIGNED integer type?
pub ann_scan_unsigned := fn(src : ptr(u8), pos : usize) -> bool {
  sp := ann_scan_span(src, pos)
  if sp.n == 0 { return false }
  scalar_name_is_unsigned(src, sp.s, sp.n)
}

## Is the annotation at `pos` a FLOAT type?
##
## THE ONE MEMBER OF THIS FAMILY THAT HAD DRIFTED. `aarch64` and `wat` scanned the type token with
## an INLINE stop set (`" "`, `"="`, `"\n"`, `""`) while `riscv64` routed through `tok_stop`, which
## also stops at `"\t"`, `";"`, `","` and `")"`. So the three answered differently for the same
## source: `x :\tf64\t= 1.0` yields the token `f64\t` on aarch64/wat (NOT a float -> the value is
## handled as an integer, a normal exit with a wrong value) and `f64` on riscv64. aarch64 also
## omitted the `:=` guard the other two had; that one was harmless, because `"="` is in its inline
## stop set too, so the token came back empty and empty is not a float.
##
## Unified onto `ann_scan_span` — the stop set that all three backends ALREADY used for the signed,
## unsigned and narrow scans of the very same annotation. The alternative (making riscv64 match the
## other two) would have taken the answer that is wrong on a tab.
pub ann_scan_float := fn(src : ptr(u8), pos : usize) -> bool {
  sp := ann_scan_span(src, pos)
  if sp.n == 0 { return false }
  scalar_name_is_float(src, sp.s, sp.n)
}

## The SUB-WORD integer name in the annotation at `pos`, or `""`.
pub ann_scan_narrow := fn(src : ptr(u8), pos : usize) -> str {
  sp := ann_scan_span(src, pos)
  if sp.n == 0 { return "" }
  scalar_name_narrow(src, sp.s, sp.n)
}

## ─── The narrow width of an operand on the three emit twins (#683) ────────────────────────────
##
## x86_64 types an operand through `expr_type_span`; the three emit twins answer the one question
## their narrow-width arithmetic needs — "is this operand a sub-word integer, and which?" — from the
## source, and each used to answer it from a param or a local's OWN annotation only. Two operands
## carry their width nowhere else than in an ARRAY's declaration, and both were answered "native":
##
##   * an index read `xs[i]` over a local `xs : [u8; N]` — `xs[0] + xs[1]` with 200 + 100 overflowed
##     u8 on x86_64 (checked trap) and answered 300 on aarch64 / riscv64 / wasm;
##   * an UNANNOTATED local bound to one, `x := xs[i]`, whose type IS the element type — `x + 100`
##     the same.
##
## Both are decided here once, for all three twins, rather than in three private copies.
##
## The SUB-WORD integer ELEMENT name of a read `xs[i]` whose base is a flat local annotated with a
## fixed array `[uN; K]` / `[iN; K]`, or "". Any other base (a param, a global, a field, an
## unannotated array literal) answers "" — the native default the twins already had.
pub index_read_narrow := fn(e : ptr(Expr), head : Option(ptr(mut Stmt)), src : ptr(u8)) -> str {
  if not ex_is_index(e) { return "" }
  b := ex_index_base(e)
  bn := ex_var_nl(b)
  if bn == 0 { return "" }
  d : Option(ptr(mut Stmt)) = local_decl_assign(head, src, ex_var_ns(b), bn)
  mut r := ""
  match d {
    Some(dq) => {
      st := deref(stmt_p(Stmt, dq))
    match st {
      Stmt::Assign(ans, anl, v, nx) => {
        sp := ann_scan_span(src, ans + anl)
        if sp.n != 0 {
          es := arr_field_elem_span(src, sp.s, sp.n)
          if es.n != 0 { r = scalar_name_narrow(src, es.s, es.n) }
        }
      }
      Stmt::While | Stmt::FieldAssign | Stmt::Return | Stmt::If | Stmt::Match | Stmt::For
        | Stmt::DerefAssign | Stmt::IndexAssign | Stmt::IndexFieldAssign | Stmt::FieldPathAssign
        | Stmt::Loop | Stmt::Break | Stmt::Continue | Stmt::ExprStmt | Stmt::CompIf | Stmt::CompFor
        | Stmt::CompMatch | Stmt::CompForRange | Stmt::Unchecked | Stmt::AllocWith => {}
    }
  }
    None => {}
  }
  r
}

## The SUB-WORD integer name of the flat local `[ns, nl)`: its annotation's (`x : u8 = …`), else —
## for an UNANNOTATED binding of an index read, `x := xs[i]` — the element's. "" otherwise.
pub local_narrow := fn(head : Option(ptr(mut Stmt)), src : ptr(u8), ns : usize, nl : usize) -> str {
  d : Option(ptr(mut Stmt)) = local_decl_assign(head, src, ns, nl)
  mut r := ""
  match d {
    Some(dq) => {
      st := deref(stmt_p(Stmt, dq))
    match st {
      Stmt::Assign(ans, anl, v, nx) => {
        r = ann_scan_narrow(src, ans + anl)
        if r == "" and ann_scan_span(src, ans + anl).n == 0 { r = index_read_narrow(v, head, src) }
      }
      Stmt::While | Stmt::FieldAssign | Stmt::Return | Stmt::If | Stmt::Match | Stmt::For
        | Stmt::DerefAssign | Stmt::IndexAssign | Stmt::IndexFieldAssign | Stmt::FieldPathAssign
        | Stmt::Loop | Stmt::Break | Stmt::Continue | Stmt::ExprStmt | Stmt::CompIf | Stmt::CompFor
        | Stmt::CompMatch | Stmt::CompForRange | Stmt::Unchecked | Stmt::AllocWith => {}
    }
  }
    None => {}
  }
  r
}

## Narrow type name of operand `e` (param `: uN`, local `: uN`, or an `uN(x)` conversion), or "".
## THE ONE COPY. This was three byte-identical copies — `a64_operand_narrow` (src/aarch64.al),
## `rv_operand_narrow` (src/riscv64.al), `wat_operand_narrow` (src/wat.al) — whose every arm already
## delegated here (`local_narrow`, `index_read_narrow`, `scalar_name_narrow`) and which read no backend
## state at all: not a `*_SUB_*` instance span, not a `*_CHK` scope, not a frame. Same signature in all
## three, diff empty after prefix normalisation. docs/ir.md §2.4 row 1 lists it as a quadruplicated
## decision and §7.2 defers deleting it to slice 3, but the census never needed deferring this part:
## nothing here waits for the front half to be shared, so it goes now. The `a` arena parameter is gone
## because no arm used it — the twins' copies carried it only to pass it to their `*_local_narrow`
## wrapper, which forwarded it to `local_narrow`, which does not take it.
pub operand_narrow := fn(e : ptr(Expr), params_head : Option(ptr(mut Param)), body_head : Option(ptr(mut Stmt)), src : ptr(u8)) -> str {
  mut r := ""
  match deref(e) {
    Expr::Var(s, n) => {
      mut p := params_head
      loop { match p { Some(pq) => { pm := deref(param_p(pq)) ; if streq(src, pm.ns, pm.nl, s, n) { nn := scalar_name_narrow(src, pm.ts, pm.tl) ; if nn != "" { r = nn } } ; p = pm.next }; None => { break } } }
      if r == "" { r = local_narrow(body_head, src, s, n) }
    }
    Expr::Call(cs, cl, na, ah) => { r = scalar_name_narrow(src, cs, cl) }
    ## `xs[i]` over a local `[uN; K]`: the element's width (#683 — was the native default).
    Expr::Index(ib, ii) => { r = index_read_narrow(e, body_head, src) }
    Expr::Num | Expr::BoolLit | Expr::Bin | Expr::If | Expr::Match | Expr::StructLit | Expr::Field
      | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit
      | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda
      | Expr::FnRef | Expr::Bitcast | Expr::Loop => {}
  }
  r
}

## THE SIGNEDNESS PROOF BAND — ONE COPY. These six were three byte-identical copies each
## (`a64_*` in src/aarch64.al, `rv_*` in src/riscv64.al, `wat_*` in src/wat.al): diff empty after
## prefix normalisation, no backend global read anywhere in the family (no `*_SUB_*` instance span, no
## `*_CHK` scope, no frame), identical signatures. docs/ir.md §2.4 row 1 lists them as quadruplicated and
## §7.2 defers the row to slice 3; the deferral belongs to `*_operand_unsigned`, which DOES read the
## twelve instance-substitution globals, not to this family — every primitive it calls is already shared
## (`local_decl_assign`, `ann_scan_signed`, `param_ann_signed`, `ex_is_num_lit`,
## `local_ann_native_signed_deep`, `call_value_signed`, and `arg_expr_at` from `lower_ctx`, reached by
## the package's unqualified cross-module resolution). 270 lines of definition become 90.
##
## EVERY PROOF HERE IS ONE-DIRECTIONAL. The band answers "is this operand PROVABLY signed?": each arm
## sets `true` only on a proof (a `: i64`/`: isize` annotation, a `shr`/arith RHS whose result type is
## signed, a call whose declared return is signed), and every shape it does not recognise falls through to
## `false` — the pre-existing default, which is the unsigned guard. So a miss never invents a signedness
## and never flips a comparison that was already right; it leaves the latent default in place, which is
## the direction that keeps the compiler's own `isize` comparisons working (§2.4's drift column,
## #764/#765/#766). The `dep` cap answers "not proven" for the same reason: the default, never a guess.

pub local_ann_signed := fn(head : Option(ptr(mut Stmt)), src : ptr(u8), ns : usize, nl : usize, a : rt::Arena) -> bool {
  d : Option(ptr(mut Stmt)) = local_decl_assign(head, src, ns, nl)
  mut r := false
  match d {
    Some(dq) => {
      st := deref(stmt_p(Stmt, dq))
      match st {
        Stmt::Assign(ans, anl, v, nx) => { if ann_scan_signed(src, ans + anl) { r = true } }
        ## #544 stage 1 — enumerated once #680/#660 made this `match` checked: a new variant is refused here.
        Stmt::While | Stmt::FieldAssign | Stmt::Return | Stmt::If | Stmt::Match | Stmt::For
          | Stmt::DerefAssign | Stmt::IndexAssign | Stmt::IndexFieldAssign | Stmt::FieldPathAssign
          | Stmt::Loop | Stmt::Break | Stmt::Continue | Stmt::ExprStmt | Stmt::CompIf | Stmt::CompFor
          | Stmt::CompMatch | Stmt::CompForRange | Stmt::Unchecked | Stmt::AllocWith => {}
      }
    }
    None => {}
  }
  r
}

## THE UNSIGNED MIRROR OF `local_ann_signed`, and the same story: three byte-identical copies
## (`a64_local_ann_unsigned`, `rv_local_ann_unsigned`, `wat_local_ann_unsigned`) that read no backend
## state and call only shared primitives (`local_decl_assign`, `ann_scan_unsigned`). It is the one family
## in docs/ir.md §2.4 that lifts today by `scripts/copy_lift.py`'s closure test — its neighbours all reach
## a backend-local function (`*_local_arrty_span`, *_operand_unsigned`) or read the instance globals, so
## they stay until those move. Same one-directional rule: it answers true only on a PROVEN unsigned
## annotation, and an unrecognised statement falls through to false, the pre-existing default.
pub local_ann_unsigned := fn(head : Option(ptr(mut Stmt)), src : ptr(u8), ns : usize, nl : usize, a : rt::Arena) -> bool {
  d : Option(ptr(mut Stmt)) = local_decl_assign(head, src, ns, nl)
  mut r := false
  match d {
    Some(dq) => {
      st := deref(stmt_p(Stmt, dq))
      match st {
        Stmt::Assign(ans, anl, v, nx) => { if ann_scan_unsigned(src, ans + anl) { r = true } }
        ## #544 stage 1 — enumerated once #680/#660 made this `match` checked: a new variant is refused here.
        Stmt::While | Stmt::FieldAssign | Stmt::Return | Stmt::If | Stmt::Match | Stmt::For
          | Stmt::DerefAssign | Stmt::IndexAssign | Stmt::IndexFieldAssign | Stmt::FieldPathAssign
          | Stmt::Loop | Stmt::Break | Stmt::Continue | Stmt::ExprStmt | Stmt::CompIf | Stmt::CompFor
          | Stmt::CompMatch | Stmt::CompForRange | Stmt::Unchecked | Stmt::AllocWith => {}
      }
    }
    None => {}
  }
  r
}

pub local_rhs := fn(head : Option(ptr(mut Stmt)), src : ptr(u8), ns : usize, nl : usize, a : rt::Arena) -> ptr(Expr) {
  d : Option(ptr(mut Stmt)) = local_decl_assign(head, src, ns, nl)
  mut r := unchecked bitcast(ptr(Expr), 0)
  match d {
    Some(dq) => {
      st := deref(stmt_p(Stmt, dq))
      match st {
        Stmt::Assign(ans, anl, v, nx) => { r = v }
        ## #544 stage 1 — enumerated once #680/#660 made this `match` checked: a new variant is refused here.
        Stmt::While | Stmt::FieldAssign | Stmt::Return | Stmt::If | Stmt::Match | Stmt::For
          | Stmt::DerefAssign | Stmt::IndexAssign | Stmt::IndexFieldAssign | Stmt::FieldPathAssign
          | Stmt::Loop | Stmt::Break | Stmt::Continue | Stmt::ExprStmt | Stmt::CompIf | Stmt::CompFor
          | Stmt::CompMatch | Stmt::CompForRange | Stmt::Unchecked | Stmt::AllocWith => {}
      }
    }
    None => {}
  }
  r
}

pub shift_call_signed := fn(v : ptr(Expr), params_head : Option(ptr(mut Param)), body_head : Option(ptr(mut Stmt)), decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena, dep : i64) -> bool {
  mut r := false
  match deref(v) {
    Expr::Call(cs, cl, na, ah) => {
      cn := intrinsic_callee(decls, src, cs, cl)
      if cn == "shl" or cn == "shr" or cn == "rotl" or cn == "rotr" { if operand_signed_dep(arg_expr_at(ah, 0, a), params_head, body_head, decls, src, a, dep) { r = true } }
    }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::StructLit
      | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit
      | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked
      | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => {}
  }
  r
}

pub bin_init_signed := fn(v : ptr(Expr), params_head : Option(ptr(mut Param)), body_head : Option(ptr(mut Stmt)), decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena, dep : i64) -> bool {
  mut r := false
  match deref(v) {
    Expr::Bin(op, bl, br) => {
      if op == 16 or op == 17 or op == 18 or op == 19 or op == 29 or op == 34 or op == 35 or op == 36 {
        sl := operand_signed_dep(bl, params_head, body_head, decls, src, a, dep)
        sr := operand_signed_dep(br, params_head, body_head, decls, src, a, dep)
        if sl and sr { r = true }
        if sl and ex_is_num_lit(br) { r = true }
        if sr and ex_is_num_lit(bl) { r = true }
      }
    }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::If | Expr::Match | Expr::Call | Expr::StructLit
      | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit
      | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked
      | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => {}
  }
  r
}

pub operand_signed := fn(e : ptr(Expr), params_head : Option(ptr(mut Param)), body_head : Option(ptr(mut Stmt)), decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena) -> bool {
  operand_signed_dep(e, params_head, body_head, decls, src, a, 0)
}

## `dep` BOUNDS the binding-chain walk, and the bound is load-bearing rather than defensive: the twins'
## `:=` locals are function-scoped, `local_rhs` resolves a name to its FIRST flat `Stmt::Assign` — which
## for a name declared inside a nested block is a later plain `=` — and two such names can each be
## re-assigned from the other (`if c { mut a := 0 ; mut b := 0 } ; a = b + 1 ; b = a + 1`). Without the
## cap that pair walks forever. Exhausting it answers "not proven", which is the pre-existing unsigned
## default and never a wrong type. Same shape and same cap as the backends' `*_is_float_local`, which
## stay backend-local because they take `decls` and answer float questions.
pub operand_signed_dep := fn(e : ptr(Expr), params_head : Option(ptr(mut Param)), body_head : Option(ptr(mut Stmt)), decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena, dep : i64) -> bool {
  if dep > 24 { return false }
  mut r := false
  match deref(e) {
    Expr::Var(s, n) => {
      if param_ann_signed(params_head, src, s, n, a) { r = true }
      if local_ann_signed(body_head, src, s, n, a) { r = true }
      ## #651 — the scan above is FLAT (`local_decl_assign` walks only the top-level statement list), so
      ## `mut m : i64 = neg()` written inside an `if`/`while`/`match` arm was invisible and `m + 1` took
      ## the unsigned guard while `m < hi` beside it stayed signed. One NAME is one slot in these
      ## backends, so a name annotated `i64`/`isize` anywhere in the function is that type everywhere —
      ## the same value model #646/#652 settled for the x86 slot map. The deep scan declines narrow and
      ## unsigned annotations for #652's two recorded reasons.
      if r == false { if local_ann_native_signed_deep(body_head, src, s, n, 0) { r = true } }
      ## un-annotated `b := shr(<signed>, n)` — recover the signed result type from the shift RHS.
      if r == false { rhs := local_rhs(body_head, src, s, n, a); if unchecked bitcast(usize, rhs) != 0 { if shift_call_signed(rhs, params_head, body_head, decls, src, a, dep + 1) { r = true } } }
      ## un-annotated `d := m - 1` — recover the signed result type from the ARITHMETIC RHS (#651).
      if r == false { rhs := local_rhs(body_head, src, s, n, a); if unchecked bitcast(usize, rhs) != 0 { if bin_init_signed(rhs, params_head, body_head, decls, src, a, dep + 1) { r = true } } }
    }
    Expr::Call(cs, cl, na, ah) => { if call_value_signed(src, cs, cl) { r = true } }
    ## An ARITHMETIC `Bin` used DIRECTLY as an operand (`(a - b) + c`) carries its operands' type by
    ## the same rule as a `Bin`-inferred binding — the two halves of `0 + d + p` (#651).
    Expr::Bin(bop, obl, obr) => { if bin_init_signed(e, params_head, body_head, decls, src, a, dep + 1) { r = true } }
    Expr::Num | Expr::BoolLit | Expr::If | Expr::Match | Expr::StructLit | Expr::Field
      | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index
      | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda
      | Expr::FnRef | Expr::Bitcast | Expr::Loop => {}
  }
  r
}

## The bit width a shift's OPERAND bounds its count by (Concurrency §6.1: "a shift amount ≥ the
## width" traps): 8/16/32 for the sub-word name `nw` `operand_narrow` answered, else 64.
pub shift_width_bits := fn(nw : str) -> i64 {
  w := bitcast_narrow_bytes(nw)
  if nw == "" or w == 0 { return 64 }
  i64(w) * 8
}

## Is parameter `idx` of the parameter list `params` (a callee's `params_head`, as the emit twins carry
## it) declared as a named STRUCT or ENUM — i.e. passed BY REFERENCE? An `xs[i]` argument to such a
## parameter must hand over the ELEMENT's address, not its first word (#683: aarch64 and riscv64 passed
## word 0 of `ps[0]` as the pointer and the callee dereferenced 1 — SIGSEGV).
pub callee_param_is_aggregate := fn(decls : ptr(rt::Vec), src : ptr(u8), params : Option(ptr(mut Param)), idx : i64) -> bool {
  mut p := params
  mut i := 0
  loop {
    match p {
      Some(pq) => {
        pm := deref(param_p(pq))
        if i == idx {
          bn := base_type_name(src, pm.ts, pm.tl)
          if bn.n == 0 { return false }
          return struct_decl_of(decls, src, bn.s, bn.n) >= 0 or enum_decl_of(decls, src, bn.s, bn.n) >= 0
        }
        i += 1
        p = pm.next
      }
      None => { break }
    }
  }
  false
}

## ─── The NESTED-BLOCK annotation scan (#651) ──────────────────────────────
##
## `local_decl_assign` above is deliberately FLAT, and every backend-local type recovery built on it
## inherits that: a local declared INSIDE an `if`/`while`/`match`/`loop` arm is never found, so the
## question falls to the caller's default. For the three non-x86 SIGNEDNESS scans that default is
## UNSIGNED, and it is a wrong answer rather than a missing one: `mut m : i64 = neg()` written one
## block deep took the unsigned CARRY guard on `m + 1` while `m < hi` beside it kept the SIGNED
## comparison, and at m = -1 the two disagreed and the guard trapped a program the language defines
## (Types §3.2 — "the operand's interpretation picks the intrinsic exactly as it does for `+` and
## `<`"; Concurrency §6.1 — the trap belongs to an operation that OVERFLOWS, and `-1 + 1` does not
## overflow `i64`).
##
## This scan descends. It is deliberately NOT a second `local_decl_assign`: widening THAT would move
## array-ness, float-ness, narrow width, place types and lambda binding all at once. It answers one
## question, and it answers it the way `param_ann_signed` answers its own — STICKY-TRUE over every
## declaration of the name, at any depth. That is the same value model the three backends already
## have: `:=` locals are function-scoped here and one NAME is one slot, so two declarations of `k`
## are one variable, and #646/#652 settled on x86 that such a name is signed everywhere.
##
## It inherits #652's two refusals verbatim, because opening either of them here would re-open a
## question that lane deliberately closed:
##
##   * a NARROW annotation (`i8`/`i16`/`i32`) is declined — it also carries the §4 value model
##     (truncation and the per-width trap), which the backends recover through a SEPARATE flat
##     `*_local_narrow` scan; making the signedness deep while the width stays flat would produce a
##     64-bit signed op on a value that owes a narrow wrap.
##   * a native UNSIGNED annotation is declined — that direction moves an ordering comparison off
##     the signed default, which is #546's question and was measured 2026-07-24 to break
##     self-reproduction.
##
## So the only thing it can do is move an operand from the UNSIGNED default to SIGNED at a site whose
## source states `i64`/`isize`. `dep` bounds the descent; a `Stmt` tree deeper than 64 blocks answers
## "unknown", which is the pre-existing default and never a wrong type.

## Is the annotation at `pos` a NATIVE-WIDTH signed integer (`i64` / `isize`)? The narrow signed
## family answers FALSE here on purpose — see the refusals above. Spelled exactly like
## `lower::slot_adopt_native_int_type`'s own test, which is the x86 dual of this decision.
pub ann_scan_native_signed := fn(src : ptr(u8), pos : usize) -> bool {
  sp := ann_scan_span(src, pos)
  if sp.n == 0 { return false }
  tn := str_at((src + sp.s), sp.n)
  tn == "i64" or tn == "isize"
}

## Does ANY declaration of the local `[ns, nl)` in the statement TREE rooted at `head` — nested
## blocks included — annotate it `i64`/`isize`? Sticky-true; false means "not proven", never "no".
pub local_ann_native_signed_deep := fn(head : Option(ptr(mut Stmt)), src : ptr(u8), ns : usize, nl : usize, dep : i64) -> bool {
  if dep > 64 { return false }
  mut s : Option(ptr(mut Stmt)) = head
  mut r := false
  loop {
    match s {
      Some(sq) => {
        st := deref(stmt_p(Stmt, sq))
    match st {
      Stmt::Assign(ans, anl, v, nx) => {
        if streq(src, ans, anl, ns, nl) { if ann_scan_native_signed(src, ans + anl) { r = true } }
        s = nx
      }
      Stmt::While(c, b, nx) => { if local_ann_native_signed_deep(b, src, ns, nl, dep + 1) { r = true } ; s = nx }
      Stmt::Loop(lb, nx) => { if local_ann_native_signed_deep(lb, src, ns, nl, dep + 1) { r = true } ; s = nx }
      Stmt::Unchecked(ub, nx) => { if local_ann_native_signed_deep(ub, src, ns, nl, dep + 1) { r = true } ; s = nx }
      Stmt::AllocWith(aa, ab, nx) => { if local_ann_native_signed_deep(ab, src, ns, nl, dep + 1) { r = true } ; s = nx }
      Stmt::If(c, th, el, nx) => {
        if local_ann_native_signed_deep(th, src, ns, nl, dep + 1) { r = true }
        if local_ann_native_signed_deep(el, src, ns, nl, dep + 1) { r = true }
        s = nx
      }
      Stmt::For(fns, fnl, flo, fhi, fb, nx) => { if local_ann_native_signed_deep(fb, src, ns, nl, dep + 1) { r = true } ; s = nx }
      Stmt::Match(c, ah, nx) => {
        mut arm : Option(ptr(mut Arm)) = ah
        loop {
          match arm {
            Some(armq) => {
              am := deref(arm_p(armq))
              if local_ann_native_signed_deep(am.body_stmts, src, ns, nl, dep + 1) { r = true }
              arm = am.next
            }
            None => { break }
          }
        }
        s = nx
      }
      Stmt::CompIf(cc, ct, ce, nx) => {
        if local_ann_native_signed_deep(ct, src, ns, nl, dep + 1) { r = true }
        if local_ann_native_signed_deep(ce, src, ns, nl, dep + 1) { r = true }
        s = nx
      }
      Stmt::CompFor(cvs, cvl, cisv, cb, nx) => { if local_ann_native_signed_deep(cb, src, ns, nl, dep + 1) { r = true } ; s = nx }
      Stmt::CompForRange(rvs, rvl, rlo, rhi, rb, nx) => { if local_ann_native_signed_deep(rb, src, ns, nl, dep + 1) { r = true } ; s = nx }
      Stmt::CompMatch(cm, ah, nx) => {
        mut car : Option(ptr(mut Arm)) = ah
        loop {
          match car {
            Some(carq) => {
              cam := deref(arm_p(carq))
              if local_ann_native_signed_deep(cam.body_stmts, src, ns, nl, dep + 1) { r = true }
              car = cam.next
            }
            None => { break }
          }
        }
        s = nx
      }
      Stmt::FieldAssign(bns, bnl, fns, fnl, fv, nx) => { s = nx }
      Stmt::Return(rv, nx) => { s = nx }
      Stmt::DerefAssign(dpe, dval, nx) => { s = nx }
      Stmt::IndexAssign(iab, iai, iav, nx) => { s = nx }
      Stmt::IndexFieldAssign(ifb, ifi, iffs, iffl, ifv, nx) => { s = nx }
      Stmt::FieldPathAssign(fpp, fpv, nx) => { s = nx }
      Stmt::Break(bv, bd, nx) => { s = nx }
      Stmt::Continue(cd, nx) => { s = nx }
      Stmt::ExprStmt(e, nx) => { s = nx }
    }
  }
      None => { break }
    }
  }
  r
}

## ─── The NAMED-PARAMETER annotation lookup, shared by every backend ────────
##
## "Walk the parameter list, match on the DECLARED name, ask one predicate of the declared type."
## Three questions, three backends, twelve identical copies. The predicate is the only part that
## differed, so the walk is shared and the question stays a one-line call — the same treatment as
## `ann_scan_span`.
##
## The walk deliberately does NOT stop at the first match, and the result is STICKY-true: if any
## parameter with this name has the queried type, the answer is yes. That is the behaviour all twelve
## copies had, and it is preserved verbatim rather than "improved" into a first-match lookup, because
## a first-match lookup would answer differently for a shadowed name.

## Is the parameter named `[ns, ns+nl)` declared with a SIGNED integer type?
pub param_ann_signed := fn(params_head : Option(ptr(mut Param)), src : ptr(u8), ns : usize, nl : usize, a : rt::Arena) -> bool {
  mut p := params_head
  mut r := false
  loop {
    match p {
      Some(pq) => {
        pm := deref(param_p(pq))
        if streq(src, pm.ns, pm.nl, ns, nl) { if scalar_name_is_signed(src, pm.ts, pm.tl) { r = true } }
        p = pm.next
      }
      None => { break }
    }
  }
  r
}

## Is the parameter named `[ns, ns+nl)` declared with an UNSIGNED integer type?
pub param_ann_unsigned := fn(params_head : Option(ptr(mut Param)), src : ptr(u8), ns : usize, nl : usize, a : rt::Arena) -> bool {
  mut p := params_head
  mut r := false
  loop {
    match p {
      Some(pq) => {
        pm := deref(param_p(pq))
        if streq(src, pm.ns, pm.nl, ns, nl) { if scalar_name_is_unsigned(src, pm.ts, pm.tl) { r = true } }
        p = pm.next
      }
      None => { break }
    }
  }
  r
}

## #918 — the same question, answered for a MONOMORIZED INSTANCE of a generic fn. Inside a generic
## body a parameter spells its type as the type-parameter (`a : T`), so `param_ann_unsigned` above
## cannot prove unsignedness and the caller falls back to the always-SIGNED condition — `lt(u64, 1,
## -1)` then ordered `1 < huge` as `1 < -1`, FALSE, a valid binary, a normal exit, a wrong value on
## aarch64/riscv64/wasm (x86_64 escaped it only because `lower::bind_param` substitutes the instance
## type into the param span, so its own scan sees `u64`).
##
## The substitution is the one each backend ALREADY applies for size and struct resolution —
## `a64_param_struct_ns` (aarch64.al:540), its riscv64/wasm twins — applied here to the signedness
## question. `gps/gpl` is the generic's type-parameter NAME, `its/itl` the instance's concrete type
## spelled at the call site; three pairs for up to three type-params, exactly as the size path takes
## them. Outside instance mode (`gpl == 0`) every arm is inert and the answer is `param_ann_unsigned`
## verbatim, so no non-generic site changes. ONE-DIRECTIONAL like the shape proofs it joins: it can
## only prove a param unsigned that the spelling could not, never flip a signed one.
pub param_ann_unsigned_inst := fn(params_head : Option(ptr(mut Param)), src : ptr(u8), ns : usize, nl : usize, a : rt::Arena, gps : usize, gpl : usize, its : usize, itl : usize, gps2 : usize, gpl2 : usize, its2 : usize, itl2 : usize, gps3 : usize, gpl3 : usize, its3 : usize, itl3 : usize) -> bool {
  mut p := params_head
  mut r := false
  loop {
    match p {
      Some(pq) => {
        pm := deref(param_p(pq))
        if streq(src, pm.ns, pm.nl, ns, nl) {
          mut ets := pm.ts
          mut etl := pm.tl
          if gpl != 0 and itl != 0 { if streq(src, pm.ts, pm.tl, gps, gpl) { ets = its ; etl = itl } }
          if gpl2 != 0 and itl2 != 0 { if streq(src, pm.ts, pm.tl, gps2, gpl2) { ets = its2 ; etl = itl2 } }
          if gpl3 != 0 and itl3 != 0 { if streq(src, pm.ts, pm.tl, gps3, gpl3) { ets = its3 ; etl = itl3 } }
          if scalar_name_is_unsigned(src, ets, etl) { r = true }
        }
        p = pm.next
      }
      None => { break }
    }
  }
  r
}

## Is the parameter named `[ns, ns+nl)` declared with a FLOAT type?
pub named_param_is_float := fn(params_head : Option(ptr(mut Param)), src : ptr(u8), ns : usize, nl : usize, a : rt::Arena) -> bool {
  mut p := params_head
  mut r := false
  loop {
    match p {
      Some(pq) => {
        pm := deref(param_p(pq))
        if streq(src, pm.ns, pm.nl, ns, nl) { if scalar_name_is_float(src, pm.ts, pm.tl) { r = true } }
        p = pm.next
      }
      None => { break }
    }
  }
  r
}

## Does the function named `[cs, cs+cl)` RETURN a float? Scans the decl vector by name (the backends
## resolve a callee by name, not by index — `lower`'s same-named helper takes an index instead, which
## is why this one is spelled differently). Sticky-true, like the three above.
pub callee_ret_is_float := fn(decls : ptr(rt::Vec), src : ptr(u8), cs : usize, cl : usize) -> bool {
  cnt := rt::vec_len(deref(decls))
  mut i : usize = 0
  mut r := false
  while i < cnt {
    d := deref(decl_at(Decl, rt::vec_get(deref(decls), i)))
    if d.is_fn and d.name_len != 0 { if streq(src, d.name_start, d.name_len, cs, cl) { if scalar_name_is_float(src, d.ret_ts, d.ret_tl) { r = true } } }
    i += 1
  }
  r
}

## ─── The `{}` HOLE's static type where NO annotation names it (#457) ────────
##
## Three source facts the non-x86 `{}`-hole renderers need and their operand oracle cannot supply.
## They are shared here rather than copied into `aarch64`/`riscv64`/`wat` because they are pure
## language decisions — the same three facts x86_64 already recovers in `lower::emit_variadic_print`
## through `expr_type_span` + `variadic_hole_type_span` + the §7.1 default. Each is PROOF-ONLY: it
## says "yes, signed" or "no evidence", never "unsigned", so a caller layering it on top of its own
## oracle can only move a hole unsigned -> signed and never the reverse.
##
## They are deliberately NOT reachable from `*_operand_signed`: that predicate is what `/`, `%` and
## `shr` route on, and widening it moves arithmetic selection on three backends (measured: one extra
## `Expr::Index` arm turned `arr[0] / 2` from `udiv` into `sdiv` and `shr(arr[0], 1)` from `lsr` into
## `asr`). Rendering gets its own layer; the arithmetic oracle is untouched.

## Is the declared RETURN type of the fn named `[cs, cs+cl)` a SIGNED integer? The twin of
## `callee_ret_is_float` above, and sticky-true across same-named declarations for the same reason:
## the answer must not depend on declaration order. x86_64 reads the same fact via
## `lower::call_ret_ty_span`.
## Issue #725 — the signedness of a CALL used as an operand, for the three non-x86 emitters. Their
## operand oracles answered only the integer CONVERSION names (`i64(x)`, `u8(x)`), so a call to an
## ordinary function returning `i64` was divided and compared as unsigned, and one returning `u64` was
## compared as signed: `f() / 9` for a negative `f()` answered the unsigned quotient on aarch64, riscv64
## and wasm, and `f() > big` for `big : u64 = 2^64 - 5` answered true. x86_64 asks the callee's declared
## result, and now so do they. The emitters publish the program's `decls` here on entry
## (`set_call_signedness_decls`), because their oracles carry no `decls` parameter.
mut CALL_SIGNEDNESS_DECLS : usize = 0
pub set_call_signedness_decls := fn(decls : ptr(rt::Vec)) {
  CALL_SIGNEDNESS_DECLS = unchecked bitcast(usize, decls)
}
pub call_value_signed := fn(src : ptr(u8), cs : usize, cl : usize) -> bool {
  cn := str_at((src + cs), cl)
  if cn == "i8" or cn == "i16" or cn == "i32" or cn == "i64" or cn == "isize" { return true }
  if CALL_SIGNEDNESS_DECLS == 0 { return false }
  callee_ret_is_signed(unchecked bitcast(ptr(rt::Vec), CALL_SIGNEDNESS_DECLS), src, cs, cl)
}
pub call_value_unsigned := fn(src : ptr(u8), cs : usize, cl : usize) -> bool {
  cn := str_at((src + cs), cl)
  if cn == "u8" or cn == "u16" or cn == "u32" or cn == "u64" or cn == "usize" { return true }
  if CALL_SIGNEDNESS_DECLS == 0 { return false }
  callee_ret_is_unsigned(unchecked bitcast(ptr(rt::Vec), CALL_SIGNEDNESS_DECLS), src, cs, cl)
}
## The unsigned twin of `callee_ret_is_signed`.
pub callee_ret_is_unsigned := fn(decls : ptr(rt::Vec), src : ptr(u8), cs : usize, cl : usize) -> bool {
  cnt := rt::vec_len(deref(decls))
  mut i : usize = 0
  mut r := false
  while i < cnt {
    d := deref(decl_at(Decl, rt::vec_get(deref(decls), i)))
    if d.is_fn and d.name_len != 0 { if streq(src, d.name_start, d.name_len, cs, cl) { if scalar_name_is_unsigned(src, d.ret_ts, d.ret_tl) { r = true } } }
    i += 1
  }
  r
}
pub callee_ret_is_signed := fn(decls : ptr(rt::Vec), src : ptr(u8), cs : usize, cl : usize) -> bool {
  cnt := rt::vec_len(deref(decls))
  mut i : usize = 0
  mut r := false
  while i < cnt {
    d := deref(decl_at(Decl, rt::vec_get(deref(decls), i)))
    if d.is_fn and d.name_len != 0 { if streq(src, d.name_start, d.name_len, cs, cl) { if scalar_name_is_signed(src, d.ret_ts, d.ret_tl) { r = true } } }
    i += 1
  }
  r
}

## Is the ELEMENT type of the ARRAY type span `[T; N]` a SIGNED integer? An `arr[i]` hole carries no
## annotation of its own, so the element type of the base local's DECLARED array type is the only
## place its signedness is written — the same span `lower::variadic_hole_type_span` reads for the
## `print_one__T` instance on x86_64. `false` for a non-array span, a non-scalar element, or `{0,0}`.
pub arrty_elem_signed := fn(src : ptr(u8), ts : usize, tl : usize) -> bool {
  es := arr_field_elem_span(src, ts, tl)
  if es.n == 0 { return false }
  scalar_name_is_signed(src, es.s, es.n)
}
## The UNSIGNED twin of the above, and deliberately its own predicate rather than a negation:
## `not arrty_elem_signed(…)` is ALSO true for a non-array span, a non-scalar element and `{0,0}`,
## and this family only ever moves an operand signed -> unsigned on PROOF, never on the absence of
## one. Keeping the two separate is what preserves the conservative character the comparison
## predicates depend on.
pub arrty_elem_unsigned := fn(src : ptr(u8), ts : usize, tl : usize) -> bool {
  es := arr_field_elem_span(src, ts, tl)
  if es.n == 0 { return false }
  scalar_name_is_unsigned(src, es.s, es.n)
}

## An INTEGER-LITERAL leaf for `lit_arith_i64` below: a `Num`, an arithmetic combination of them, or
## either inside an `unchecked` scope (a VERIFICATION mode, never a type). Unary minus is the plain
## `Bin(17, Num(0), x)` since #1049. Comparisons are excluded: they yield `bool`,
## not an operand type. Structural on the AST tree, so it terminates without a depth cap.
lit_arith_leaf := fn(e : ptr(Expr)) -> bool {
  mut r := false
  match deref(e) {
    Expr::Num(nv, nrs, nrn) => { r = true }
    Expr::Unchecked(inner) => { r = lit_arith_leaf(inner) }
    Expr::Bin(op, bl, br) => {
      if op == 16 or op == 17 or op == 18 or op == 19 or op == 29 {
        if lit_arith_leaf(bl) and lit_arith_leaf(br) { r = true }
      }
    }
    Expr::BoolLit | Expr::Var | Expr::If | Expr::Match | Expr::Call | Expr::StructLit | Expr::Field
      | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index
      | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Lambda | Expr::FnRef
      | Expr::Bitcast | Expr::Loop => {}
  }
  r
}

## Is `e` an ARITHMETIC EXPRESSION over integer literals (`0 - 4`, `-5`, `0 - 9223372036854775807 - 1`)?
## Nothing in such an expression carries a type, so Functions §7.1's DEFAULT numeric type `i64` IS its
## static type and Stdlib appendix §2 then requires the leading `-`. x86_64 routes exactly this shape
## to the non-generic `print_one_int`, whose parameter is that `i64`.
##
## A BARE literal is deliberately NOT this shape — only an arithmetic EXPRESSION is. That keeps the
## predicate to the operand class #457 names and leaves a bare `print("{}", 18446744073709551615)`
## rendering the bytes it already renders on these backends.
## Since #602 a written NEGATIVE literal is ONE `Num` — see `parser::p_factor`. Its payload alone
## cannot be told from a written non-negative literal at or above 2^63 (`-1` and
## `18446744073709551615` are the same 64 bits), so the discriminator is the node's RAW SPAN, which
## the normalisation extends to include the `-`. A zero-length span is a synthetic `Num` the parser
## built itself and carries no source text, so it answers no before the byte is read.
##
## This is the ONE place the question is decided; `sema` imports this predicate rather than
## re-deriving it, so the two passes cannot drift on what "written negative" means.
pub lit_num_written_neg := fn(e : ptr(Expr), src : ptr(u8)) -> bool {
  mut rs : usize = 0
  mut rn : usize = 0
  match deref(e) { Expr::Num(v, s, n) => { rs = s ; rn = n } Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => {} }
  if rn == 0 { return false }
  str_at((src + rs), 1) == "-"
}

## A bare written NEGATIVE literal IS this shape, and a bare non-negative one still is not (#602).
## The exception is not a widening of the operand class: Stdlib appendix §2 requires the leading `-`
## for a negative two's-complement value, and before the normalisation this same `-4` arrived here
## as `Unchecked(Bin(17, Num(0), Num(4)))` and was already accepted through the `Unchecked` arm
## below. Dropping the wrapper without this line would have re-broken exactly what #457/#486 fixed —
## measured: `print("neg {}\n", -4)` rendered `neg 18446744073709551612` on all three non-x86
## backends, 6 corpus rows across `test/print_hole_unary_minus.al` and
## `test/print_hole_signed_shapes.al`.
pub lit_arith_i64 := fn(e : ptr(Expr), src : ptr(u8)) -> bool {
  if lit_num_written_neg(e, src) { return true }
  mut r := false
  match deref(e) {
    Expr::Unchecked(inner) => { r = lit_arith_i64(inner, src) }
    Expr::Bin(op, bl, br) => {
      if op == 16 or op == 17 or op == 18 or op == 19 or op == 29 {
        if lit_arith_leaf(bl) and lit_arith_leaf(br) { r = true }
      }
    }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::If | Expr::Match | Expr::Call | Expr::StructLit
      | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit
      | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Lambda
      | Expr::FnRef | Expr::Bitcast | Expr::Loop => {}
  }
  r
}

## ─── The TYPE-CLASSIFICATION tables, shared by every backend ────────────────
##
## Seven questions about what KIND of thing a type name denotes, each answered identically by all
## three backends and each a pure language decision — the comptime `TypeInfo` kind codes, the
## numeric-kind codes, "is this an aggregate", "is this a plain struct", "is this a scalar". 21
## copies become 7. The kind CODES are a wire format shared with the x86_64 lower and with
## `comptime`, so a copy that drifts by one integer is a silently wrong `TypeInfo` answer, not a
## build failure — which is exactly why they must not be copies.
##
## Named `ct_*` (matching this module's existing `ct_bind_push`/`ct_bound_value`) rather than
## `comptime_*`, and `ty_is_scalar` rather than `type_is_scalar`, because `lower`, `lower/ctfold` and
## `lower/mono` already declare those spellings. Two same-named declarations in sibling modules turn
## a BARE call somewhere else in the tree from "unique, therefore lenient" into something else; a
## distinct name removes that whole question.

## The comptime `TypeInfo.kind` code for the VARIANT NAME `[vs, vs+vl)` (`Struct` -> 2, `Enum` -> 3,
## `Array` -> 5, `Scalar` -> 0, `Brand` -> 6, `Tuple` -> 7), or -1 when the name is not one of them.
pub ct_kind_of_name := fn(src : ptr(u8), vs : usize, vl : usize) -> i64 {
  nm := str_at((src + vs), vl)
  if nm == "Struct" { return 2 }
  if nm == "Enum" { return 3 }
  if nm == "Array" { return 5 }
  if nm == "Scalar" { return 0 }
  if nm == "Brand" { return 6 }
  if nm == "Tuple" { return 7 }
  return 0 - 1
}

## The comptime NUMERIC-kind code for the variant name `[vs, vs+vl)` (`Bool` -> 1, `Char` -> 2,
## `Int` -> 3, `Float` -> 4), or -1.
pub ct_num_kind_of_name := fn(src : ptr(u8), vs : usize, vl : usize) -> i64 {
  nm := str_at((src + vs), vl)
  if nm == "Bool" { return 1 }
  if nm == "Char" { return 2 }
  if nm == "Int" { return 3 }
  if nm == "Float" { return 4 }
  return 0 - 1
}

## The comptime NUMERIC-kind code of the SCALAR type named `[its, its+itl)`: `bool` -> 1,
## `char` -> 2, a signed integer -> 3, a float -> 4, anything else (including the empty span) -> 0.
pub ct_scalar_num_kind := fn(its : usize, itl : usize, src : ptr(u8)) -> i64 {
  if itl == 0 { return 0 }
  nm := str_at((src + its), itl)
  if nm == "bool" { return 1 }
  if nm == "char" { return 2 }
  if nm == "i8" or nm == "i16" or nm == "i32" or nm == "i64" or nm == "isize" { return 3 }
  if nm == "f32" or nm == "f64" { return 4 }
  return 0
}

## The comptime `TypeInfo.kind` code of the TYPE TEXT `[its, its+itl)`: a leading `[` is an array
## (5), a leading `(` a tuple (7), a declared struct 2, a declared enum 3, anything else scalar (0);
## an empty span is -1 ("unknown"), never 0.
pub ct_type_kind := fn(its : usize, itl : usize, decls : ptr(rt::Vec), src : ptr(u8)) -> i64 {
  if itl == 0 { return 0 - 1 }
  if str_at((src + its), 1) == "[" { return 5 }
  if str_at((src + its), 1) == "(" { return 7 }
  bn := base_type_name(src, its, itl)
  if struct_decl_of(decls, src, bn.s, bn.n) >= 0 { return 2 }
  if enum_decl_of(decls, src, bn.s, bn.n) >= 0 { return 3 }
  return 0
}

## Is the type text `[ts, ts+tl)` an AGGREGATE — an array, a tuple, `str`, or a declared struct/enum?
pub std_ty_aggregate := fn(ts : usize, tl : usize, decls : ptr(rt::Vec), src : ptr(u8)) -> bool {
  if tl == 0 { return false }
  if str_at((src + ts), 1) == "[" or str_at((src + ts), 1) == "(" or str_at((src + ts), tl) == "str" { return true }
  bn := base_type_name(src, ts, tl)
  struct_decl_of(decls, src, bn.s, bn.n) >= 0 or enum_decl_of(decls, src, bn.s, bn.n) >= 0
}

## Is `[s, s+n)` a struct declared with NO type parameters (a "plain" struct — not a generic one)?
pub struct_plain := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize) -> bool {
  di := struct_decl_of(decls, src, s, n)
  if di < 0 { return false }
  d := deref(decl_at(Decl, rt::vec_get(deref(decls), usize(di))))
  not param_any(d.params_head)
}

## The bounded native-ABI shape admitted by #169: a plain standard-byte struct with exactly two direct
## `u8` fields. Wider, nested, generic, packed, and otherwise unsupported byte layouts stay outside this
## predicate so their existing fail-loud boundary remains intact on every native backend.
pub std_struct_is_native_u8_pair := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize, a : rt::Arena) -> bool {
  if not struct_plain(decls, src, s, n) { return false }
  if not layout_kind_is_byte(layout_kind(decls, src, s, n, a)) { return false }
  std_struct_is_u8_pair(decls, src, s, n)
}

## Is `[ts, ts+tl)` a SCALAR type — i.e. NOT a declared enum, NOT a declared struct, and not `str`?
## Note this is deliberately a NEGATIVE test: an unresolved name answers "scalar". An EMPTY span is
## not scalar, so a failed span recovery does not become a word-sized answer by accident.
pub ty_is_scalar := fn(ts : usize, tl : usize, decls : ptr(rt::Vec), src : ptr(u8)) -> bool {
  if tl == 0 { return false }
  if enum_decl_of(decls, src, ts, tl) >= 0 { return false }
  if struct_decl_of(decls, src, ts, tl) >= 0 { return false }
  if str_at((src + ts), tl) == "str" { return false }
  true
}

## ─── The GENERIC / TUPLE-PARAMETER probes and the Expr shape tests ──────────
##
## The last block of decisions the three backends held in triplicate with byte-identical bodies:
## how many type parameters a decl has and where they are, whether a generic call is one this
## increment supports, where a tuple parameter's type text opens, how many elements an array type
## declares, and six one-line probes of an `Expr`'s shape. None is target-dependent.
##
## `decl_*` / `ex_*` / `arg_list_count` / `param_tuple_open_at` rather than the backends' own
## spellings: `tparam_count`, `param_tuple_open`, `expr_is_int_lit`, `expr_is_zero` and `argc` are
## already declared in `lower`, `lower/mono`, `lower/leaf_ir`, `cli` or `lib/std/process`, and a second
## declaration of one of those names would change what a BARE call elsewhere in the tree resolves
## against. `ex_is_index`/`ex_is_field` also avoid `parser`'s `expr_is_index`/`expr_is_field`.

## How many of `d`'s parameters are `: type` (compile-time type parameters), anywhere in the list.
pub decl_tparam_count := fn(d : Decl, src : ptr(u8)) -> i64 {
  mut p := d.params_head
  mut n := 0
  loop { match p { Some(pq) => { pm := deref(param_p(pq)) ; if str_at((src + pm.ts), pm.tl) == "type" { n = n + 1 } ; p = pm.next }; None => { break } } }
  i64(n)
}

## The position of the FIRST `: type` parameter in `d`'s list, or -1 when there is none.
pub decl_tparam_pos := fn(d : Decl, src : ptr(u8)) -> i64 {
  mut p := d.params_head
  mut idx := 0
  mut r := 0 - 1
  loop { match p { Some(pq) => { pm := deref(param_p(pq)) ; if r < 0 and str_at((src + pm.ts), pm.tl) == "type" { r = i64(idx) } ; idx = idx + 1 ; p = pm.next }; None => { break } } }
  r
}

## How many `: type` parameters `d` declares BEFORE its first value parameter. Equal to
## `decl_tparam_count` exactly when every type parameter leads — which is the shape the generic call
## path supports; a `type` parameter after a value parameter makes the two disagree.
pub decl_leading_tparam_run := fn(d : Decl, src : ptr(u8)) -> i64 {
  mut p := d.params_head
  mut n := 0
  mut go := true
  loop {
    match p {
      Some(pq) => {
        if not (go) { break }
        pm := deref(param_p(pq))
        if str_at((src + pm.ts), pm.tl) == "type" { n = n + 1 } else { go = false }
        p = pm.next
      }
      None => { break }
    }
  }
  i64(n)
}

## The decl index of the GENERIC function named `[cs, cs+cl)`, or -1. Last match wins, as in all
## three copies this replaces.
pub generic_gi := fn(decls : ptr(rt::Vec), src : ptr(u8), cs : usize, cl : usize) -> i64 {
  cnt := rt::vec_len(deref(decls))
  mut i : usize = 0
  mut r := 0 - 1
  while i < cnt { d := deref(decl_get(decls, i)) ; if d.kind == 1 and d.is_generic and streq(src, d.name_start, d.name_len, cs, cl) { r = i64(i) } ; i = i + 1 }
  r
}

## Count GENERIC fn (kind 1) decls named (ns,nl) in module (ms,ml) — the generic twin of
## `lower::overload_set_count`. `>= 2` is a GENERIC OVERLOAD SET: two declarations that overload
## resolution keeps apart but whose instance label `<module>__<fn>__<typetag>`, built from the TYPE
## ARGUMENTS ALONE, is identical — one linker symbol for both, which Modules §6.7 forbids (#472).
## One copy, here, because BOTH consumers need the same answer for opposite reasons: the x86 lower
## uses it to SELECT and MANGLE such a set correctly, and `gen_call_ok` below uses it to keep the
## three cross backends OFF it. `src/` and `lib/` hold exactly one such set (`alloc::hashmap`'s
## `iter`) and `src/` never calls it, so every self-host call answers < 2.
pub generic_overload_set_count := fn(decls : ptr(rt::Vec), src : ptr(u8), ns : usize, nl : usize, ms : usize, ml : usize) -> usize {
  cnt := rt::vec_len(deref(decls))
  mut c : usize = 0
  mut i : usize = 0
  while i < cnt {
    d := deref(decl_get(decls, i))
    if d.kind == 1 and d.is_generic and streq(src, d.name_start, d.name_len, ns, nl) and streq(src, d.mod_start, d.mod_len, ms, ml) {
      c = c + 1
    }
    i = i + 1
  }
  c
}

## Is a call to the generic named `[cs, cs+cl)` one the cross backends can lower? 1 to 3 type
## parameters, and with more than one they must ALL lead. This is a SHAPE FENCE, not a target
## capability: the three backends agreed on it exactly, so it is the language-level limit of the
## current generic-instance path and belongs in one place.
##
## A GENERIC OVERLOAD SET is outside that limit (#472). These three backends resolve a generic callee
## with `generic_gi` — name only, LAST match wins, no module, no arity, no signature — and label the
## instance `<fn>__<tag>` with no signature either, so they can neither select nor separate two
## overloads of one generic name. Measured on the parent: aarch64 and riscv64 emitted both bodies
## under one label and the assembler refused the file, while wasm emitted ONE body, called it from
## both sites and exited 0 with the WRONG value. AGENTS.md draws the line exactly there — a trap is
## acceptable, a wrong value is not — so the set is fenced out and each backend takes its own
## fail-loud path instead. The x86_64 lower, which does select and mangle by signature, is unaffected.
## How many comptime `: type` parameters the MONOMORPHIZATION machinery can carry. Three, and the
## number is a property of the machinery rather than of any one target: `LCtx`'s `gp`/`gp2`/`gp3`
## parameter bindings, the instance record's `ts`/`ts2`/`ts3` type-arg columns, `lower`'s
## `tparam_idx`/`tparam_idx2`/`tparam_idx3`, `emit_generic_label`'s three type tags and
## `emit_call_args`'s three erase positions all stop at the third. So the number lives here once and
## both users read it: `gen_call_ok` below fences the three cross backends with it, and `lower`'s two
## generic-call emission sites REFUSE with it.
##
## Why that refusal exists (#476). Measured on `2abfe57`, a call to a four-type-parameter generic was
## the one shape x86_64 neither lowered nor refused: it erased three of the four leading type
## arguments, passed the fourth type NAME as a value argument -- an unwritten frame slot, so `0` --
## and shifted every real value argument one place down, while the instance label kept only three
## tags. `pick4(u64, u64, u64, u64, 42)` answered `0`: a clean compile and a wrong value. The three
## cross backends already refused the same shape loudly through `gen_call_ok` below, so the reference
## backend was the only wrong one, and the refusal makes all four agree. `src/`, `lib/` and all 1917
## `test/` fixtures declare ZERO generics above three type parameters -- the measured price.
pub gen_tparam_count_supported := fn(cnt : i64) -> bool { cnt <= 3 }

pub gen_call_ok := fn(decls : ptr(rt::Vec), src : ptr(u8), cs : usize, cl : usize) -> bool {
  gi := generic_gi(decls, src, cs, cl)
  if gi < 0 { return false }
  gd := deref(decl_get(decls, usize(gi)))
  if generic_overload_set_count(decls, src, gd.name_start, gd.name_len, gd.mod_start, gd.mod_len) >= 2 { return false }
  cnt := decl_tparam_count(gd, src)
  lead := decl_leading_tparam_run(gd, src)
  if cnt < 1 { return false }
  if not gen_tparam_count_supported(cnt) { return false }
  if cnt == 1 { return true }
  cnt == lead
}

## The offset of the `(` that opens the TUPLE type of the parameter declared at `[ns, ns+nl)`, none
## when the annotation is absent, inferred, or not a tuple. The offset of a name the driver made is no `i64`.
pub param_tuple_open_at := fn(src : ptr(u8), ns : usize, nl : usize) -> Option(usize) {
  mut i := ns + nl
  mut go := true
  while go { if str_at((src + i), 1) == " " { i = i + 1 } else { go = false } }
  if str_at((src + i), 1) != ":" { return Option.None }
  i = i + 1
  go = true
  while go { if str_at((src + i), 1) == " " { i = i + 1 } else { go = false } }
  if str_at((src + i), 1) == "(" { return Option.Some(i) }
  Option.None
}
## Is the type of the parameter declared at `[ns, ns+nl)` written as a tuple?
pub param_is_tuple := fn(src : ptr(u8), ns : usize, nl : usize) -> bool {
  at : Option(usize) = param_tuple_open_at(src, ns, nl)
  match at { Some(_o) => { true }; None => { false } }
}

## How many elements the tuple type of the parameter named `[ns, ns+nl)` has, PROVIDED every element
## is a scalar; 0 otherwise (no such parameter, not a tuple, or any struct/enum element).
pub param_tuple_allscalar_n := fn(params_head : Option(ptr(mut Param)), src : ptr(u8), ns : usize, nl : usize, decls : ptr(rt::Vec), a : rt::Arena) -> i64 {
  ## Match the param by name and scan from its DECLARATION span (`pm.ns/pm.nl`) — the usage-site
  ## `ns/nl` is followed by `.N`, not by the `: (…)` type text.
  mut p := params_head
  mut res := 0
  loop {
    match p {
      Some(pq) => {
        pm := deref(param_p(pq))
        if streq(src, pm.ns, pm.nl, ns, nl) {
          at : Option(usize) = param_tuple_open_at(src, pm.ns, pm.nl)
          match at { None => {}; Some(open) => {
            mut k := 0
            mut allscalar := true
            mut go := true
            while go {
              cs := typearg_at(src, open, 0, usize(k))
              if cs.n == 0 { go = false } else {
                bn := base_type_name(src, cs.s, cs.n)
                if struct_decl_of(decls, src, bn.s, bn.n) >= 0 { allscalar = false }
                if enum_decl_of(decls, src, bn.s, bn.n) >= 0 { allscalar = false }
                k = k + 1
              }
            }
            if allscalar { res = k }
          } }
        }
        p = pm.next
      }
      None => { break }
    }
  }
  res
}

## The offset of the `;` that separates element type from length in the ARRAY type `[T; N]` spelled
## at `[ts, ts+tl)`, or 0 when there is none. Depth-aware, so the `;` inside a nested `[…]`/`(…)`
## does not win.
pub arrty_semi := fn(src : ptr(u8), ts : usize, tl : usize) -> usize {
  if tl < 4 { return 0 }
  if str_at((src + ts), 1) != "[" { return 0 }
  mut p := ts + 1
  lim := ts + tl
  mut depth := 0
  mut res : usize = 0
  while p < lim and res == 0 {
    c := str_at((src + p), 1)
    if c == "(" or c == "[" { depth = depth + 1 }
    if c == ")" or c == "]" { if depth > 0 { depth = depth - 1 } }
    if depth == 0 and c == ";" { res = p } else { p = p + 1 }
  }
  res
}

## How many arguments a call's argument list holds.
pub arg_list_count := fn(args_head : Option(ptr(mut Arg)), a : rt::Arena) -> i64 {
  mut g : Option(ptr(mut Arg)) = args_head
  mut n := 0
  loop { match g { Some(gq) => { ga := deref(arg_p(gq)) ; n = n + 1 ; g = ga.next }; None => { break } } }
  n
}

## The six `Expr` SHAPE probes. Each was three identical one-liners.
pub ex_is_index := fn(e : ptr(Expr)) -> bool {
  mut r := false
  match deref(e) { Expr::Index(ib, ii) => { r = true } Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => {} }
  r
}
pub ex_index_base := fn(e : ptr(Expr)) -> ptr(Expr) {
  mut r : ptr(Expr) = unchecked bitcast(ptr(Expr), 0)
  match deref(e) { Expr::Index(ib, ii) => { r = ib } Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => {} }
  r
}
pub ex_index_idx := fn(e : ptr(Expr)) -> ptr(Expr) {
  mut r : ptr(Expr) = unchecked bitcast(ptr(Expr), 0)
  match deref(e) { Expr::Index(ib, ii) => { r = ii } Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => {} }
  r
}
pub ex_is_field := fn(e : ptr(Expr)) -> bool {
  mut r := false
  match deref(e) { Expr::Field(fb, ffs, ffl) => { r = true } Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => {} }
  r
}
pub ex_is_num_lit := fn(e : ptr(Expr)) -> bool {
  mut r := false
  match deref(e) { Expr::Num(v, s, n) => { r = true } Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => {} }
  r
}
pub ex_is_zero_lit := fn(e : ptr(Expr)) -> bool {
  mut r := false
  match deref(e) { Expr::Num(v, s, n) => { if v == 0 { r = true } } Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => {} }
  r
}
## May a checked `op` with this LEFT operand omit its overflow guard? The emitters' entry point to the
## one decision, `ir::zero_left_no_overflow` (#1049) — read its comment; this keeps no copy.
pub zero_left_guard_skip := fn(op : i64, l : ptr(Expr), signed : bool) -> bool {
  if op == 16 { return ir::zero_left_no_overflow(ir::ZeroLeftOp.ZlAdd, l, signed) }
  if op == 17 { return ir::zero_left_no_overflow(ir::ZeroLeftOp.ZlSub, l, signed) }
  if op == 18 { return ir::zero_left_no_overflow(ir::ZeroLeftOp.ZlMul, l, signed) }
  false
}

## ─── The Expr ACCESSORS and the two byte tables ─────────────────────────────
##
## The last identical triplicates, and the ones a NAME-based duplicate scan misses entirely: these
## carry a different STEM in each backend (`a64_var_ns` / `rv_var_ns` / `expr_var_ns`,
## `a64_is_alit` / `rv_is_alit` / `is_array_lit`), so only a body comparison finds them. Each is a
## one-shape projection out of an `Expr` variant, or a fixed byte table, and none has a
## target-dependent answer. 51 definitions become 17.
##
## They are spelled `ex_*` for the projections so a reader can see at a glance that the argument is
## an `Expr` and the result is a field of ONE variant, with the documented default when the shape
## does not match (0 / a null pointer / false) rather than a trap: every caller tests the default.

## #2031: does `e`, an argument of a call, read the local named by the span — the local itself, or a field
## or an element of it? The twins pass such an aggregate by its own address.
arg_reads_local := fn(e : ptr(Expr), src : ptr(u8), ns : usize, nl : usize) -> bool {
  match deref(e) {
    Expr::Var(vs, vl) => { streq(src, vs, vl, ns, nl) }
    Expr::Field(base, _fs, _fl) => { arg_reads_local(base, src, ns, nl) }
    Expr::Index(base, _idx) => { arg_reads_local(base, src, ns, nl) }
    Expr::Num | Expr::BoolLit | Expr::Bin | Expr::Call | Expr::If | Expr::Match | Expr::StructLit
      | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Try
      | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef
      | Expr::Bitcast | Expr::Loop => { false }
  }
}
## #2031: does the call `v` take the local named by the span as an argument (`w = f(w)`)? A wide result
## written straight into `w` would overwrite the words the callee still reads, so the twins stage it.
pub call_reads_local := fn(v : ptr(Expr), src : ptr(u8), ns : usize, nl : usize) -> bool {
  mut g : Option(ptr(mut Arg)) = ex_call_argh(v)
  loop {
    match g {
      Some(gq) => {
        ga := deref(arg_p(gq))
        if arg_reads_local(ga.e, src, ns, nl) { return true }
        g = ga.next
      }
      None => { break }
    }
  }
  false
}

pub ex_var_ns := fn(e : ptr(Expr)) -> usize {
  mut r : usize = 0
  match deref(e) { Expr::Var(vs, vn) => { r = vs } Expr::Num | Expr::BoolLit | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => {} }
  r
}
pub ex_var_nl := fn(e : ptr(Expr)) -> usize {
  mut r : usize = 0
  match deref(e) { Expr::Var(vs, vn) => { r = vn } Expr::Num | Expr::BoolLit | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => {} }
  r
}
pub ex_call_argh := fn(e : ptr(Expr)) -> Option(ptr(mut Arg)) { mut r : Option(ptr(mut Arg)) = Option.None ; match deref(e) { Expr::Call(cs, cl, n, ah) => { r = ah } Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::StructLit | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => {} } ; r }
pub ex_struct_lit_args := fn(v : ptr(Expr)) -> Option(ptr(mut Arg)) {
  mut r : Option(ptr(mut Arg)) = Option.None
  match deref(v) { Expr::StructLit(ss, sn, nf, ah) => { r = ah } Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => {} }
  r
}
## The struct NAME span of a `StructLit`, else length 0. Two single-assignment accessors rather than
## one struct-returning matcher: that is this module's idiom everywhere, and the frozen seed's
## documented struct-return scar makes a multi-assignment match arm the wrong thing to introduce here.
pub ex_struct_lit_ns := fn(v : ptr(Expr)) -> usize {
  mut r : usize = 0
  match deref(v) { Expr::StructLit(ss, sn, nf, ah) => { r = ss } Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => {} }
  r
}
pub ex_struct_lit_nl := fn(v : ptr(Expr)) -> usize {
  mut r : usize = 0
  match deref(v) { Expr::StructLit(ss, sn, nf, ah) => { r = sn } Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => {} }
  r
}
pub ex_enum_lit_args := fn(v : ptr(Expr)) -> Option(ptr(mut Arg)) {
  mut r : Option(ptr(mut Arg)) = Option.None
  match deref(v) { Expr::EnumLit(es, en, vs, vn, nf, ah) => { r = ah } Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit | Expr::Field | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => {} }
  r
}
pub ex_is_array_lit := fn(v : ptr(Expr)) -> bool {
  mut r := false
  match deref(v) { Expr::ArrayLit(al_n, al_e) => { r = true } Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => {} }
  r
}
pub ex_array_lit_ehead := fn(v : ptr(Expr)) -> Option(ptr(mut Arg)) {
  mut r : Option(ptr(mut Arg)) = Option.None
  match deref(v) { Expr::ArrayLit(al_n, al_e) => { r = al_e } Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => {} }
  r
}
pub ex_is_slice := fn(v : ptr(Expr)) -> bool {
  mut r := false
  match deref(v) { Expr::Slice(sb, slo, shi) => { r = true } Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try | Expr::FloatLit | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => {} }
  r
}
pub ex_slice_base := fn(v : ptr(Expr)) -> ptr(Expr) {
  mut r : ptr(Expr) = unchecked bitcast(ptr(Expr), 0)
  match deref(v) { Expr::Slice(sb, slo, shi) => { r = sb } Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try | Expr::FloatLit | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => {} }
  r
}
pub ex_slice_lo := fn(v : ptr(Expr)) -> ptr(Expr) {
  mut r : ptr(Expr) = unchecked bitcast(ptr(Expr), 0)
  match deref(v) { Expr::Slice(sb, slo, shi) => { r = slo } Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try | Expr::FloatLit | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => {} }
  r
}
pub ex_slice_hi := fn(v : ptr(Expr)) -> ptr(Expr) {
  mut r : ptr(Expr) = unchecked bitcast(ptr(Expr), 0)
  match deref(v) { Expr::Slice(sb, slo, shi) => { r = shi } Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try | Expr::FloatLit | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => {} }
  r
}
## `Decl.kind` of a module VALUE declaration (a global or a constant). The parser's kind is still an
## integer; this names the one value the shared-IR selectors ask about until it becomes an enum.
pub DECL_KIND_VALUE : u8 = 0
## `Decl.kind` of a function declaration, named for the same reason.
pub DECL_KIND_FN : u8 = 1
## `Decl.kind` of a struct and an enum declaration, named for sema's record pass (docs/ir.md §3.8) for
## the same reason.
pub DECL_KIND_STRUCT : u8 = 2
pub DECL_KIND_ENUM : u8 = 3

## #1434 — THE one question every name-keyed intrinsic site asks: does the callee `[cs, cs+cl)` resolve
## to a function declaration the PROGRAM wrote? If it does, the call is a call to that declaration and no
## intrinsic of the same spelling may claim it. Grammar §2.3 makes these names prelude identifiers or
## ordinary identifiers, never keywords, and Declarations §6.1 lets a declaration shadow an outer name. The
## lowering, sema, the IR builder and the twin emitters each matched the callee TEXT instead, so a program
## declaring `size`/`len`/`str_eq`/… had its calls hijacked: the x86_64 legacy emitter read argument
## positions the call does not have (SIGSEGV, exit 139) or answered the intrinsic's value (#1406 `sub`,
## #1434 `shl`/`shr`, then the rest of this list).
##
## Asked AFTER the spelling test, so a callee not spelled like one of these intrinsics answers exactly as
## before and costs one comparison chain. The spelling set is the set the sites below key on; a name
## missing from it keeps its old behaviour, never a new one.
##
## The ambient standard library declares `len`, `expect`, `bytes`, `str_at` and `str_eq` itself, and the
## intrinsic has always taken precedence over those declarations. So a declaration in an ambient-library
## module does not count, and a call written in one never means the program's (`prelude_name_reaches`): an
## UNDECLARED call keeps its exact old lowering. The driver publishes which modules those are on every
## path (`set_stdlib_modules`, `set_trusted_modules`), so the package's own nested module (`m__i`) is not taken for one (#2285).
pub intrinsic_spelling := fn(src : ptr(u8), cs : usize, cl : usize) -> bool {
  nm := str_at((src + cs), cl)
  nm == "shl" or nm == "shr" or nm == "rotl" or nm == "rotr"
    or nm == "size" or nm == "align" or nm == "len" or nm == "sub" or nm == "expect"
    or nm == "str_at" or nm == "str_eq" or nm == "byte_at" or nm == "bytes"
    or nm == "panic" or nm == "forget" or nm == "bitcast" or nm == "fence"
}
pub callee_is_program_fn := fn(decls : ptr(rt::Vec), src : ptr(u8), cs : usize, cl : usize) -> bool {
  if not intrinsic_spelling(src, cs, cl) { return false }
  ## The `LNI` name index narrows the walk to the decls carrying this name's hash (the full scan when it
  ## is not live); `streq` stays the arbiter.
  cnt := rt::vec_len(deref(decls))
  th := _fnv_name(src, cs, cl)
  mut j := lni_lo(decls, cnt, th)
  je := lni_hi(decls, cnt, th)
  while j < je {
    i := lni_at(decls, cnt, j)
    if not lni_skip(decls, cnt, i, th) {
      if decl_is_program_fn_named(decl_get(decls, i), src, cs, cl) { return true }
    }
    j += 1
  }
  al : Option(usize) = program_fn_alias(decls, src, cs, cl)
  match al { Some(_i) => { true } None => { false } }
}
## #2285 / Declarations §6.1, Modules §4.1 — the alias of a function (`shl := m::f`, `shl := f`) that the
## bare callee `[cs, cs+cl)` names: declared in the module whose text holds the call, or in its nearest
## ancestor that has one. An alias of a function joins the prelude name's overload set as a function
## declaration does, so the call reaches the declared function and never the intrinsic. Asked only for an
## intrinsic's spelling. A `mut` binding is a variable, and a binding of any other value is not a function
## (the spec leaves its meeting with the prelude open, spec#173): neither is answered. The answer is the
## binding that names the function itself, the last of the chain where the alias names another alias.
pub program_fn_alias := fn(decls : ptr(rt::Vec), src : ptr(u8), cs : usize, cl : usize) -> Option(usize) {
  mut r : Option(usize) = Option.None
  mut best : i64 = -1
  nmod := type_naming_at(src, cs)
  cnt := rt::vec_len(deref(decls))
  th := _fnv_name(src, cs, cl)
  mut j := lni_lo(decls, cnt, th)
  je := lni_hi(decls, cnt, th)
  while j < je {
    i := lni_at(decls, cnt, j)
    if not lni_skip(decls, cnt, i, th) and decl_may_alias(decls, src, i, cs, cl) {
      d := deref(decl_get(decls, i))
      rk := type_mod_rank_in(src, d.mod_start, d.mod_len, nmod)
      if rk > best and prelude_name_reaches(src, d.mod_start, d.mod_len, nmod) {
        en : Option(usize) = fn_alias_end(decls, src, i)
        match en {
          Some(_e) => { best = rk ; r = en }
          None => {}
        }
      }
    }
    j += 1
  }
  r
}
## Is declaration `i` an immutable value binding of the name `[cs, cs+cl)`, the shape an alias has?
decl_may_alias := fn(decls : ptr(rt::Vec), src : ptr(u8), i : usize, cs : usize, cl : usize) -> bool {
  d := deref(decl_get(decls, i))
  d.is_fn == false and d.kind == DECL_KIND_VALUE and d.arity == 0 and streq(src, d.name_start, d.name_len, cs, cl)
    and not ast::local_is_mut(src, d.name_start)
}
## The binding that names a function directly, starting at the value binding `ai` and following a binding that
## names another alias (`shl := n::g` over `pub g := m::f`, Modules §4.3); `None` when the chain ends in no
## function. A chain longer than `FN_ALIAS_CHAIN` links is a cycle or not followed.
FN_ALIAS_CHAIN : usize = 16
fn_alias_end := fn(decls : ptr(rt::Vec), src : ptr(u8), ai : usize) -> Option(usize) {
  mut cur := ai
  mut left := FN_ALIAS_CHAIN
  while left > 0 {
    tg := fn_alias_path(decls, cur)
    if tg.n == 0 { return Option(usize).None }
    nm := name_tail(src, tg.s, tg.n)
    mut next : Option(usize) = Option.None
    mut best : i64 = -1
    cnt := rt::vec_len(deref(decls))
    th := _fnv_name(src, nm.s, nm.n)
    mut j := lni_lo(decls, cnt, th)
    je := lni_hi(decls, cnt, th)
    while j < je {
      i := lni_at(decls, cnt, j)
      if not lni_skip(decls, cnt, i, th) {
        if fn_alias_names(decls, src, cur, i) { return Option(usize).Some(cur) }
        if i != cur and decl_may_alias(decls, src, i, nm.s, nm.n) {
          rk := alias_target_rank(decls, src, cur, i)
          if rk > best { best = rk ; next = Option(usize).Some(i) }
        }
      }
      j += 1
    }
    match next {
      Some(ni) => { cur = ni }
      None => { return Option(usize).None }
    }
    left -= 1
  }
  Option(usize).None
}
## The right-hand side of the value binding `ai` when it is a path or a bare name, else 0/0. The parser
## records a path as the binding's `ret` span and a bare name as its value.
fn_alias_path := fn(decls : ptr(rt::Vec), ai : usize) -> LSpan {
  d := deref(decl_get(decls, ai))
  if d.ret_tl != 0 { return LSpan(s = d.ret_ts, n = d.ret_tl) }
  ## null-ok: Decl.value — a declaration with no initializer carries a null value (ast.al; not an Option).
  if unchecked bitcast(usize, d.value) == 0 { return LSpan(s = 0, n = 0) }
  at_var_span(d.value)
}
## Is declaration `fi` a function the binding `ai` names itself (`program_fn_alias`'s answer)?
pub fn_alias_names := fn(decls : ptr(rt::Vec), src : ptr(u8), ai : usize, fi : usize) -> bool {
  d := deref(decl_get(decls, fi))
  if d.kind != DECL_KIND_FN { return false }
  tg := fn_alias_path(decls, ai)
  if tg.n == 0 { return false }
  nm := name_tail(src, tg.s, tg.n)
  if not streq(src, d.name_start, d.name_len, nm.s, nm.n) { return false }
  ad := deref(decl_get(decls, ai))
  ## the library's own function under its own name is the prelude's, which the intrinsic lowers
  if module_is_ambient(src, d.mod_start, d.mod_len) and streq(src, ad.name_start, ad.name_len, nm.s, nm.n) { return false }
  alias_target_rank(decls, src, ai, fi) >= 0
}
## How the module of declaration `ti` answers the right-hand side of the binding `ai`; -1 when it does not. A
## bare name means the binding's own module or an ancestor of it, the nearest first. A path `m::i::g` means the
## module `m::i` read from the package root or from a module whose text the binding is in (Modules §1, §3),
## its first segment possibly a module alias (`x := m`, `x::i::g`).
alias_target_rank := fn(decls : ptr(rt::Vec), src : ptr(u8), ai : usize, ti : usize) -> i64 {
  d := deref(decl_get(decls, ti))
  ad := deref(decl_get(decls, ai))
  tg := fn_alias_path(decls, ai)
  hd := type_path_head(src, tg.s, tg.n)
  if hd.n == 0 { return type_mod_rank_from(src, d.mod_start, d.mod_len, ad.mod_start, ad.mod_len) }
  if module_answers_path(src, d.mod_start, d.mod_len, hd, LSpan(s = hd.s, n = 0), ad.mod_start, ad.mod_len) { return 0 }
  mut fs : usize = 0
  while fs + 1 < hd.n and str_at((src + hd.s + fs), 2) != "::" { fs += 1 }
  if fs + 1 >= hd.n { fs = hd.n }
  mh := qualified_module_alias(decls, src, hd.s, fs)
  if mh.n != 0 and module_answers_path(src, d.mod_start, d.mod_len, mh, LSpan(s = hd.s + fs, n = hd.n - fs), ad.mod_start, ad.mod_len) { return 0 }
  -1
}
## Is the module `[ds, ds+dn)` the one the path `a` followed by `b` (either may be empty) spells in the text of
## module `[ms, ms+ml)`: that path from the root, or under an ancestor of the text's module?
module_answers_path := fn(src : ptr(u8), ds : usize, dn : usize, a : LSpan, b : LSpan, ms : usize, ml : usize) -> bool {
  pn := a.n + b.n
  if dn < pn { return false }
  pl := dn - pn
  if not type_module_eq(src, ds + pl, a.n, a.s, a.n) or not type_module_eq(src, ds + pl + a.n, b.n, b.s, b.n) { return false }
  if pl == 0 { return true }
  if pl < 3 { return false }
  sep := str_at((src + ds + pl - 2), 2)
  if sep != "__" and sep != "::" { return false }
  type_anc_rank_from(src, ds, pl - 2, ms, ml) >= 0
}
## Is `d` a fn the PROGRAM wrote that the callee `[cs, cs+cl)` may mean (`prelude_name_reaches`): an
## ambient-library module's declaration does not count. The one per-declaration test `callee_is_program_fn` asks, and the walk
## sema's #1719 refusal makes over the same declarations asks it too.
pub decl_is_program_fn_named := fn(dp : ptr(Decl), src : ptr(u8), cs : usize, cl : usize) -> bool {
  d := deref(dp)
  d.kind == DECL_KIND_FN and streq(src, d.name_start, d.name_len, cs, cl) and prelude_name_reaches(src, d.mod_start, d.mod_len, type_naming_at(src, cs))
}
## #1718 — the modules that make `nm` (`bitcast`) a program name: each declares a fn of that name, or an alias
## of one (`bitcast := m::f`, #2285). The driver collects them between its two parse passes, so the parser can
## leave a call of the program's `bitcast` an ordinary call (Declarations §6.1: the declaration joins the
## name's overload set; Grammar §2.3: `bitcast` is a prelude identifier, not a keyword). Per declaration
## two words, the module's span: only that module and the modules under it name the declaration
## (`parses_program_bitcast`). `out` holds `2 * vec_len(decls)` words.
pub collect_program_fn := fn(decls : ptr(rt::Vec), src : ptr(u8), nm : str, in out out : rt::Vec) {
  cnt := rt::vec_len(deref(decls))
  mut i : usize = 0
  while i < cnt {
    d := deref(decl_get(decls, i))
    if str_at((src + d.name_start), d.name_len) == nm and not module_is_ambient(src, d.mod_start, d.mod_len) {
      mut listed := d.kind == DECL_KIND_FN
      if not listed and decl_may_alias(decls, src, i, d.name_start, d.name_len) {
        en : Option(usize) = fn_alias_end(decls, src, i)
        match en { Some(_e) => { listed = true } None => {} }
      }
      if listed {
        rt::vec_push(out, d.mod_start)
        rt::vec_push(out, d.mod_len)
      }
    }
    i += 1
  }
}
## May `bitcast` in the text of module `[ms, ms+ml)` mean a declaration `collect_program_fn` listed?
pub parses_program_bitcast := fn(tbl : ptr(rt::Vec), src : ptr(u8), ms : usize, ml : usize) -> bool {
  nmod := Option(ModSpan).Some(ModSpan(s = ms, l = ml))
  cnt := rt::vec_len(deref(tbl))
  mut i : usize = 0
  while i + 1 < cnt {
    if prelude_name_reaches(src, rt::vec_get(deref(tbl), i), rt::vec_get(deref(tbl), i + 1), nmod) { return true }
    i += 2
  }
  false
}
## The spelling an intrinsic arm may match: the callee's text, or the empty str when the callee resolves
## to a declaration the program wrote (`callee_is_program_fn`), so that no name-keyed arm matches it.
pub intrinsic_callee := fn(decls : ptr(rt::Vec), src : ptr(u8), cs : usize, cl : usize) -> str {
  if callee_is_program_fn(decls, src, cs, cl) { return str_at(src, 0) }
  str_at((src + cs), cl)
}
## Is the module `[ms, ms+ml)` spelled like an ambient-library module (`dir__stem`)? Moved here from
## sema's `is_lib_module`, which now names this one, so the spelling test has one home.
pub module_spelled_ambient := fn(src : ptr(u8), ms : usize, ml : usize) -> bool {
  if ml < 2 { return false }
  mut i : usize = 0
  while i + 1 < ml {
    if str_at((src + ms + i), 2) == "__" { return true }
    i += 1
  }
  false
}
## `Decl.kind` of a bodyless `@abi(syscall)` declaration (the parser's kind 4): a trampoline from the
## target's call convention to its system-call convention, built by the shared IR (`docs/ir-slice-2.md`).
pub DECL_KIND_SYSCALL : u8 = 4
## A `@test("…") fn() { … }` item: emitted only into the test artifact (TOOL-5).
pub DECL_KIND_TEST : u8 = 5
## Does module declaration `d` own the one-word scalar data cell each twin emits for a scalar global —
## `<name>: .quad <init>` on aarch64/riscv64, `(global $<name> (mut i64) …)` on wasm? The twins'
## `emit_*_program` data loops emit exactly these; an IR selector addresses a global (`addr @g`) only
## through such a cell.
pub global_has_scalar_cell := fn(d : Decl) -> bool {
  d.is_fn == false and d.kind == DECL_KIND_VALUE and d.arity == 0 and d.name_len != 0 and ex_value_is_scalar(d.value)
}
## The value a brand constructor call `B(v)` wraps, `v`: a brand has its underlying type's exact
## representation (Types §4.4), so `v`'s word is the call's word. None for any other expression, for a
## call that is not one argument, and for a `@require` type, whose construction runs a predicate (§8.1).
pub brand_ctor_value := fn(decls : ptr(rt::Vec), src : ptr(u8), v : ptr(Expr)) -> Option(ptr(Expr)) {
  match deref(v) {
    Expr::Call(cs, cl, n, ah) => {
      if n != 1 or brand_underlying(decls, src, cs, cl).n == 0 or require_pred(decls, src, cs, cl).n != 0 { return Option(ptr(Expr)).None }
      match ah {
        Some(gq) => {
          ga := deref(ast::arg_p(gq))
          Option(ptr(Expr)).Some(ga.e)
        }
        None => { Option(ptr(Expr)).None }
      }
    }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::StructLit | Expr::Field
      | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index
      | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda
      | Expr::FnRef | Expr::Bitcast | Expr::Loop => { Option(ptr(Expr)).None }
  }
}
## #1960: is module declaration `d` a `mut` global initialized by a brand constructor over a literal
## (`mut T : rt::WTab = rt::WTab(0)`)? x86_64's data emitter gives it the one word a scalar global has,
## holding that literal (`lower::global_init_value`). aarch64, riscv64 and wasm give it no cell
## (`global_has_scalar_cell` is their test), so only x86_64's selector addresses it.
pub global_has_brand_cell := fn(decls : ptr(rt::Vec), src : ptr(u8), d : Decl) -> bool {
  if d.is_fn or d.kind != DECL_KIND_VALUE or d.arity != 0 or d.name_len == 0 { return false }
  if not ast::local_is_mut(src, d.name_start) { return false }
  match brand_ctor_value(decls, src, d.value) { Some(v) => { ex_value_is_scalar(v) }; None => { false } }
}
## Is module declaration `d` a `mut` global DECLARED with a niche-folded type
## (`mut G : Option(ptr(T)) = Option.None`, #823)? Types §6.2 makes such a type exactly pointer-width,
## `None` the all-zero word, so its one data cell is that word. x86_64's data emitter, its legacy reads
## and stores (`lower::global_folded_span`) and the shared IR's whole-object read (#1960) all ask this.
## The annotation decides: the initializer's bare `Option.None` names no type argument.
## aarch64, riscv64 and wasm do NOT lay such a global out as this one word yet (#1961), so their
## selectors never address it; only x86_64's does.
pub global_has_folded_ptr_cell := fn(d : Decl, src : ptr(u8)) -> bool {
  if d.is_fn or d.kind != DECL_KIND_VALUE or d.arity != 0 or d.name_len == 0 { return false }
  if not ast::local_is_mut(src, d.name_start) { return false }
  lt := ast::local_type_span(src, d.name_start, d.name_len)
  lt.n != 0 and is_niche_folded(src, lt.s, lt.n)
}
## Does module declaration `d` own a RUN of one-word cells — a fixed array whose initializer is all
## integer literals? `emit_a64_global_cells` / its riscv64 peer emit `<name>: .quad v0 .quad v1 …`,
## ONE `.quad` PER ELEMENT whatever the element's declared width (measured on `main`: `[u64; 2]`,
## `[u32; 3]` and `[i8; 3]` all come out as three `.quad`s), and the legacy read is `[x2, x0, lsl #3]`
## — base + index × 8. So the stride of such a global is 8 BY CONSTRUCTION of the data emitter, and an
## IR `addr @g` + `load T [ptr + i*8]` lands on the same byte the legacy emitter reads. Answers the
## number of cells, or -1 when `d` is not such a run (the caller refuses, never guesses a stride).
## The declared element width is checked by the CALLER against this count: only an 8-byte scalar element
## makes the load's own width equal the cell's, which is the tier whose layout is PROVED equal (Q4).
pub global_word_array_cells := fn(d : Decl) -> i64 {
  if d.is_fn or d.kind != DECL_KIND_VALUE or d.arity != 0 or d.name_len == 0 { return 0 - 1 }
  if not ex_is_array_lit(d.value) { return 0 - 1 }
  mut n : usize = 0
  mut ag : Option(ptr(mut Arg)) = ex_array_lit_ehead(d.value)
  loop {
    match ag {
      Some(aq) => {
        aa := deref(arg_p(aq))
        if not ex_is_foldable_word(aa.e) { return 0 - 1 }
        n = n + 1
        ag = aa.next
      }
      None => { break }
    }
  }
  if n == 0 { return 0 - 1 }
  i64(n)
}
## Is `e` the bare literal `Option.None`, the all-zero word of a niche-folded cell?
ex_is_none_lit := fn(e : ptr(Expr), src : ptr(u8)) -> bool {
  match deref(e) {
    Expr::EnumLit(es, el, vs, vl, np, ph) => { np == 0 and str_at((src + es), el) == "Option" and str_at((src + vs), vl) == "None" }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit | Expr::Field
      | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try | Expr::FloatLit
      | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => { false }
  }
}
## Does module declaration `d` own a RUN of niche-folded cells: a `mut` global declared
## `[Option(ptr(T)); N]` whose every initializer element is `Option.None`? x86_64's data emitter writes one
## `.quad 0` per element, and its legacy `G[i]` reads and stores the whole word at `G + 8 * i` (Types
## §6.2: `None` is the all-zero word). Answers the number of cells, or -1. The twins do not lay the elements
## out so, and only x86_64's selector addresses such a global.
pub global_folded_array_cells := fn(d : Decl, src : ptr(u8)) -> i64 {
  if d.is_fn or d.kind != DECL_KIND_VALUE or d.arity != 0 or d.name_len == 0 { return 0 - 1 }
  if not ast::local_is_mut(src, d.name_start) or not ex_is_array_lit(d.value) { return 0 - 1 }
  lt := ast::local_type_span(src, d.name_start, d.name_len)
  if lt.n == 0 or array_type_has_array_element(src, lt.s, lt.n) { return 0 - 1 }
  es := arr_field_elem_span(src, lt.s, lt.n)
  if es.n == 0 or not is_niche_folded(src, es.s, es.n) { return 0 - 1 }
  mut n : i64 = 0
  mut ag : Option(ptr(mut Arg)) = ex_array_lit_ehead(d.value)
  loop {
    match ag {
      Some(aq) => {
        aa := deref(arg_p(aq))
        if not ex_is_none_lit(aa.e, src) { return 0 - 1 }
        n = n + 1
        ag = aa.next
      }
      None => { break }
    }
  }
  if n == 0 { return 0 - 1 }
  n
}
## #1639: does module declaration `d` own a RUN of one-word cells laid down by a struct literal — a
## struct global whose every field initializer is a foldable word (`ex_is_foldable_word`)? The data
## emitters walk the literal's fields in declaration order and write ONE `.quad` per such field
## (`lower::emit_global_data_cells`, `aarch64::emit_a64_global_cells`, `riscv64::emit_rv_global_cells`),
## and wasm one 8-byte cell (`emit_wat_agg_cells`), so field `i` is at byte `8 * i` on every target, by
## construction of the emitter. Answers the number of cells, or -1 when `d` is not such a run. Only a
## struct whose own layout puts field `i` at `8 * i` may be addressed so; the IR builder checks that
## (`ib_global_place`), and every selector admits `addr @G` of such a global.
pub global_word_struct_cells := fn(d : Decl) -> i64 {
  if d.is_fn or d.kind != DECL_KIND_VALUE or d.arity != 0 or d.name_len == 0 { return 0 - 1 }
  mut n : usize = 0
  mut fg : Option(ptr(mut Arg)) = ex_struct_lit_args(d.value)
  loop {
    match fg {
      Some(fq) => {
        fa := deref(arg_p(fq))
        if not ex_is_foldable_word(fa.e) { return 0 - 1 }
        n = n + 1
        fg = fa.next
      }
      None => { break }
    }
  }
  if n == 0 { return 0 - 1 }
  i64(n)
}
## #1992: is a value of struct `[s, s+n)` its Types §6.1 image on x86_64 wherever it lies: a local, a
## parameter, a field, an array element, an enum payload, a module global's cells? A property of the type
## alone, so a pointer never has to say which place it names (`path_hop` answers from the same test).
pub struct_is_byte_image := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize, a : rt::Arena) -> bool {
  layout_kind_is_byte(layout_kind(decls, src, s, n, a)) and std_struct_is_byte_writable(decls, src, s, n, a)
}
## Is `v` a compile-time SCALAR literal (a number or a bool), and what is its value? The two are
## separate because a value of 0 is indistinguishable from "not a literal" in the second answer.
pub ex_value_is_scalar := fn(v : ptr(Expr)) -> bool {
  mut r := false
  match deref(v) {
    Expr::Num(x, s, n) => { r = true }
    Expr::BoolLit(x) => { r = true }
    Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit | Expr::Field
      | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index
      | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda
      | Expr::FnRef | Expr::Bitcast | Expr::Loop => {}
  }
  r
}
## Is `e` an initializer the twins and x86_64 fold to the SAME word? Structurally: a number, a bool,
## or a `Bin` over the arithmetic ops (`16 + 17 - 18 * 19 / 29 %`, the parser's own kinds) whose two
## sides are themselves foldable. This is exactly the domain where `ex_value_init` (twins) and
## `lower.al::global_init_value` (x86_64) agree, so a cell of this shape holds one value in every
## backend and the IR may name it.
## `Expr::Var` is REFUSED on purpose: x86_64 resolves a name through `module_const_value` and the
## twins answer 0, so a `Var` cell is a live disagreement (the rest of #923), not a folded word.
## Measured: no integer global in the corpus is initialised from a bare name, so refusing it costs
## nothing today and turns this predicate into the place that must change when #923's `Var` half lands.
pub ex_is_foldable_word := fn(e : ptr(Expr)) -> bool {
  mut r := false
  match deref(e) {
    Expr::Num | Expr::BoolLit => { r = true }
    Expr::Bin(op, l, rr) => {
      if op == 16 or op == 17 or op == 18 or op == 19 or op == 29 {
        if ex_is_foldable_word(l) and ex_is_foldable_word(rr) { r = true }
      }
    }
    Expr::Var | Expr::If | Expr::Match | Expr::Call | Expr::StructLit | Expr::Field
      | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index
      | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda
      | Expr::FnRef | Expr::Bitcast | Expr::Loop => {}
  }
  r
}
## The bound on `ex_value_fold`'s chase of a `Var` that names another const. x86's own chase in
## `global_init_value` is UNBOUNDED and SEGFAULTS on `A := A + 1` (#926, rc 139 measured 3/3);
## copying that is not "matching x86", it is crashing. Measured: 0 self-referential consts in the
## corpus, and the only `CONST := CONST` spellings are 4 type ALIASES, which the resolver below does
## not chase at all — so 16 is far above any real program and still turns a cycle into a decline.
pub EX_VALUE_DEPTH := 16
## The twins' comptime value of an initializer expression — ONE leaf, the exact twin of
## `lower.al::global_init_value`, including its `Expr::Var` arm (#923's remaining half, #682).
## It used to answer 0 for `Var`, so `B := A + 1` folded to `0 + 1`: the twins laid down 1 where
## x86_64, resolving the name through `module_const_value` and RECURSING, laid down 4. Measured on
## `a02baeb`: `comptime for i in 0 .. B` iterated 4 times on x86_64 and 0 times on aarch64/riscv64.
## The signature now carries `decls`/`src` for that resolution — all 14 call sites already have both
## in scope (measured: every `emit_*_program`, `emit_*_global_cells` and `*_comp_range_bound` takes
## them), so this adds no plumbing, it removes the reason the arm was missing.
## Resolution is `const_module_decl_value`, this file's own resolver, deliberately EXACTLY x86's set:
## a `mut` global is excluded (runtime `.data`, not a constant), only a bare `Var` names one, and an
## unresolved name yields 0 — the SAME decline x86's `global_init_value` yields. It is kept identical
## rather than made loud on purpose: a `brk` where x86 answers 0 would turn a wrong value into a new
## TRAP path and RAISE `scripts/xbackend_diff.baseline`, which #922 now refuses. The loud repair for
## the shapes that have no refusal channel (`.data`, where `emit_*_program` returns nothing) is the
## `check`-time diagnostic #926 asks for, not a guess made here.
pub ex_value_init := fn(v : ptr(Expr), decls : ptr(rt::Vec), src : ptr(u8)) -> i64 {
  ex_value_fold(v, decls, src, 0)
}
## The chase. `depth` counts const-to-const hops only; the tree walk does not consume it beyond the
## one frame, so a literal `0 - 1` at any nesting still folds exactly as before.
pub ex_value_fold := fn(v : ptr(Expr), decls : ptr(rt::Vec), src : ptr(u8), depth : i64) -> i64 {
  mut r := 0
  if depth > EX_VALUE_DEPTH { return 0 }
  match deref(v) {
    Expr::Num(x, s, n) => { r = i64(x) }
    Expr::BoolLit(x) => { r = i64(x) }
    Expr::Var(vs, vn) => {
      mut cv := const_module_decl_value(decls, src, vs, vn)
      ## #1991 — under `const_ref_int_value` ONLY: resolve the name in the module whose TEXT spells it
      ## (Modules §2/§3), so another module's same-named `X` cannot answer for this one. Outside that
      ## fold the historical last-wins resolver answers, byte-for-byte as it does today — the `.data`
      ## cell loop runs outside any function and must not read a published module it never set.
      if CRM_STRICT {
        crm := ModSpan(s = CRM_S, l = CRM_L)
        di := const_ref_decl(decls, src, vs, vn, crm, CRM_SET)
        if di >= 0 { cv = deref(decl_get(decls, usize(di))).value }
      }
      ## null-ok: `const_module_decl_value` spells "no such const" as a null ptr(Expr) — the same
      ## null-link convention `const_struct_field_value` uses two functions below; compared against 0
      ## to ask "did it resolve", nothing is dereferenced on the null path.
      if unchecked bitcast(usize, cv) != 0 { r = ex_value_fold(cv, decls, src, depth + 1) } ## null-ok: the resolver's null ptr means "no such const"; guarded, never dereferenced.
    }
    Expr::Bin(op, l, rr) => {
      lv := ex_value_fold(l, decls, src, depth + 1)
      rv := ex_value_fold(rr, decls, src, depth + 1)
      ## unchecked-ok: comptime fold of a global initializer; the wrap is two's complement and is
      ## the value x86_64's `global_init_value` already stores in the same `.quad`.
      if op == 16 { r = unchecked (lv + rv) } ## unchecked-ok: same fold, `+`.
      if op == 17 { r = unchecked (lv - rv) } ## unchecked-ok: same fold, `-` (`0 - 1` = MAX).
      if op == 18 { r = unchecked (lv * rv) } ## unchecked-ok: same fold, `*`.
      if op == 19 { r = unchecked (lv / rv) } ## unchecked-ok: same fold, `/`; a zero divisor is
        ## refused by sema before this runs (`reject_comptime_unchecked_div_zero`).
      if op == 29 { r = unchecked (lv % rv) } ## unchecked-ok: same fold, `%`; same refusal.
    }
    Expr::If | Expr::Match | Expr::Call | Expr::StructLit | Expr::Field
      | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index
      | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda
      | Expr::FnRef | Expr::Bitcast | Expr::Loop => {}
  }
  r
}
## The COMPARISON binary operators (`== < <= > >= !=`) — the set that yields `bool` rather than the
## operand type, which is why the signedness proof in `operand_unsigned` excludes them.
pub ex_is_cmp_op := fn(op : u8) -> bool { op == 20 or op == 24 or op == 25 or op == 26 or op == 27 or op == 28 }
## The synthetic "no tail expression" marker the backends encode as `Expr::Num(-1)` with an empty span.
## MAY expression `e` read the local named `[xs, xs+xl)`? An OVER-approximation, the safe polarity for
## its one use: building a struct literal straight into a local is sound only when the literal cannot
## read that local (#909, `p = P(a = p.b, b = p.a)` overwrote `p.a` before `b`'s initializer read it).
## The forms whose operands are walked here answer exactly; every other form (`match`, a value `loop`,
## a lambda) answers TRUE — a needless copy, never a wrong value (on a byte-layout array, a loud
## refusal; so the walk covers every form whose operands are plain expressions). One
## read it does not see: a CALLEE reading the local through a pointer that escaped earlier (`ptr(p)`
## stored elsewhere); only the call's own arguments are walked. (sema's `expr_mentions_var` is the
## opposite, an under-approximation, for a check that must not over-reject.)
pub expr_may_read_var := fn(e : ptr(Expr), src : ptr(u8), xs : usize, xl : usize) -> bool {
  match deref(e) {
    Expr::Var(s, n) => { streq(src, s, n, xs, xl) }
    Expr::Num | Expr::BoolLit | Expr::StrLit | Expr::FloatLit | Expr::FnRef => { false }
    Expr::Bin(op, l, r) => { expr_may_read_var(l, src, xs, xl) or expr_may_read_var(r, src, xs, xl) }
    Expr::If(c, t, f) => { expr_may_read_var(c, src, xs, xl) or expr_may_read_var(t, src, xs, xl) or expr_may_read_var(f, src, xs, xl) }
    Expr::Field(b, fs, fl) => { expr_may_read_var(b, src, xs, xl) }
    Expr::Deref(p) => { expr_may_read_var(p, src, xs, xl) }
    Expr::AddrOf(p) => { expr_may_read_var(p, src, xs, xl) }
    Expr::Unchecked(p) => { expr_may_read_var(p, src, xs, xl) }
    Expr::Index(b, i) => { expr_may_read_var(b, src, xs, xl) or expr_may_read_var(i, src, xs, xl) }
    Expr::Call(cs, cl, na, ah) => { args_may_read_var(ah, src, xs, xl) }
    Expr::StructLit(ns, nl, nf, fh) => { args_may_read_var(fh, src, xs, xl) }
    Expr::ArrayLit(nel, eh) => { args_may_read_var(eh, src, xs, xl) }
    Expr::EnumLit(es, el, vs, vl, np, ph) => { args_may_read_var(ph, src, xs, xl) }
    Expr::Try(p) => { expr_may_read_var(p, src, xs, xl) }
    Expr::Bitcast(p, ts, tl) => { expr_may_read_var(p, src, xs, xl) }
    Expr::Slice(b, lo, hi) => { expr_may_read_var(b, src, xs, xl) or expr_may_read_var(lo, src, xs, xl) or expr_may_read_var(hi, src, xs, xl) }
    Expr::CompField(b, f) => { expr_may_read_var(b, src, xs, xl) or expr_may_read_var(f, src, xs, xl) }
    Expr::Match | Expr::Lambda | Expr::Loop => { true }
  }
}
## #909, precisely: built in place, a struct literal writes its fields in declaration order and a
## word-layout array literal its elements in order, so an initializer AFTER the first can see a word an
## earlier one overwrote — and so can the first one's own parts when it is itself a literal that is
## stored piece by piece (a nested struct, array or enum literal; a nested @packed or byte-layout
## struct also zeroes its words first). May any of those read the local `[xs, xs+xl)`? A scalar or
## call first initializer is evaluated whole before its store, which is sound. Not a struct or array
## literal: the whole expression is asked. Callers pass only writers that store in that order; the
## zero-first writers ask `expr_may_read_var` instead.
pub lit_tail_may_read_var := fn(e : ptr(Expr), src : ptr(u8), xs : usize, xl : usize) -> bool {
  mut h : Option(ptr(mut Arg)) = Option.None
  match deref(e) {
    Expr::StructLit(ns, nl, nf, fh) => { h = fh }
    Expr::ArrayLit(nel, eh) => { h = eh }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::Field
      | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::Index | Expr::Try
      | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef
      | Expr::Bitcast | Expr::Loop => { return expr_may_read_var(e, src, xs, xl) }
  }
  match h {
    Some(fq) => {
      f0 := deref(arg_p(fq))
      if args_may_read_var(f0.next, src, xs, xl) { return true }
      if is_piecewise_lit(f0.e) { return expr_may_read_var(f0.e, src, xs, xl) }
      false
    }
    None => { false }
  }
}
## Is `e` a literal its writer stores piece by piece (so its own parts can read what it already wrote)?
is_piecewise_lit := fn(e : ptr(Expr)) -> bool {
  match deref(e) {
    Expr::StructLit | Expr::ArrayLit | Expr::EnumLit => { true }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::Field
      | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice
      | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => { false }
  }
}
args_may_read_var := fn(h : Option(ptr(mut Arg)), src : ptr(u8), xs : usize, xl : usize) -> bool {
  mut g : Option(ptr(mut Arg)) = h
  loop {
    match g {
      Some(gq) => {
        ga := deref(arg_p(gq))
        if expr_may_read_var(ga.e, src, xs, xl) { return true }
        g = ga.next
      }
      None => { break }
    }
  }
  false
}
pub ex_is_no_tail := fn(e : ptr(Expr)) -> bool {
  mut r := false
  match deref(e) { Expr::Num(v, s, n) => { if v == 0 - 1 and n == 0 { r = true } } Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => {} }
  r
}
## The byte an escape sequence `\<c>` denotes; an unknown escape is the byte itself.
pub str_esc_byte := fn(c : u8) -> u8 {
  if c == 110 { return 10 }
  if c == 116 { return 9 }
  if c == 114 { return 13 }
  if c == 48 { return 0 }
  if c == 92 { return 92 }
  if c == 34 { return 34 }
  return c
}
## One decoded byte of a `str` literal and the source bytes it took: a plain byte (1), a simple escape
## `\<c>` (2, `str_esc_byte`), or `\xHH` (4) — the decoding `parser::scan_string` accepted. That
## decoding follows Grammar §2.4 only where `str_lit_esc_listed` holds (#1676). Flat for the frozen
## seed (#912).
pub LitByte := struct { b : u8, w : usize }
## The byte at raw offset `i` of the literal whose raw inner bytes start at `src + ss`.
pub str_lit_byte := fn(src : ptr(u8), ss : usize, i : usize) -> LitByte {
  c := bytes(str_at((src + ss + i), 1))[0]
  if c != 92 { return LitByte(b = c, w = 1) }
  e := bytes(str_at((src + ss + i + 1), 1))[0]
  if e != 120 { return LitByte(b = str_esc_byte(e), w = 2) }
  mut v : u8 = 0
  mut k : usize = 2
  while k < 4 {
    h := bytes(str_at((src + ss + i + k), 1))[0]
    mut d : u8 = 0
    if h >= 48 and h <= 57 { d = h - 48 } else if h >= 65 and h <= 70 { d = h - 55 } else if h >= 97 and h <= 102 { d = h - 87 }
    v = v * 16 + d
    k = k + 1
  }
  LitByte(b = v, w = 4)
}
## Whether the escape `\<c>` at raw offset `i` (a backslash) is one of the simple escapes Grammar §2.4
## lists: `\n \t \r \0 \\ \' \"`, the ones `str_esc_byte` decodes right. Any other `\<c>` is the byte
## `c` to `parser::scan_string`: `\u{E9}` becomes the letter `u` and four plain bytes instead of the
## code point, and an escape §2.4 does not list (`\q`) is accepted instead of refused (#1676).
pub str_lit_esc_listed := fn(src : ptr(u8), ss : usize, i : usize) -> bool {
  e := bytes(str_at((src + ss + i + 1), 1))[0]
  e == 110 or e == 116 or e == 114 or e == 48 or e == 92 or e == 39 or e == 34
}
## The value of a decimal digit, or -1 when the byte is not one.
pub dec_digit_val := fn(c : str) -> i64 {
  if c == "0" { return 0 }
  if c == "1" { return 1 }
  if c == "2" { return 2 }
  if c == "3" { return 3 }
  if c == "4" { return 4 }
  if c == "5" { return 5 }
  if c == "6" { return 6 }
  if c == "7" { return 7 }
  if c == "8" { return 8 }
  if c == "9" { return 9 }
  return 0 - 1
}
## The position of the destructuring binding named `[ns, ns+nl)` in `bind_head`, or -1.
pub bind_list_index := fn(bind_head : Option(ptr(mut Bind)), src : ptr(u8), ns : usize, nl : usize, a : rt::Arena) -> i64 {
  mut b := bind_head
  mut idx := 0
  loop {
    match b {
      Some(bq) => {
        if streq(src, bnd_ns(bq), bnd_nl(bq), ns, nl) { return i64(idx) }
        idx += 1
        b = bnd_next(bq)
      }
      None => { break }
    }
  }
  return -1
}

## ─── The `when` ARCH GUARD, shared shape with the target part left per-target ────────────────────
##
## Tooling §2.7's `when target.arch == Arch.<name>` guard. All three backends folded it with a
## BYTE-IDENTICAL 32-line recursive evaluator (`==`, `!=`, `not`, `and`, `or` over `Arch.<name>`),
## then rewrote every guarded-out decl into an inert one with a byte-identical 18-line pass. The ONLY
## thing that differed was the arch NAME each compared against — which is genuinely per-target.
##
## So the shape moves and the target part stays a parameter: `arch` is passed in, and each backend
## keeps its own `target_arch()`. A shared function that picked one target's arch for all three would
## be exactly the defect this extraction exists to prevent.
##
## NOTE, not fixed here: those three `target_arch()` answers are `"aarch64"`, `"riscv64"` and
## `"<none>"` — and each backend's `target.arch` FOLD still reports `x86_64` (
## `ARCH-IDENTITY`). Passing the name in makes that inconsistency a one-line difference between the
## three call sites instead of something buried in three copies of an evaluator.

## The `Arch.<name>` right-hand side of a guard comparison, or 0/0 when `e` is not one.
pub arch_rhs_span := fn(e : ptr(Expr), src : ptr(u8)) -> LSpan { facet_rhs_span(e, src, "Arch") }
## The `<base>.<name>` right-hand side of a guard comparison (`Os.linux` for `base` `Os`), or 0/0.
facet_rhs_span := fn(e : ptr(Expr), src : ptr(u8), base : str) -> LSpan {
  mut r := LSpan(s = 0, n = 0)
  match deref(e) {
    Expr::Field(b, fs, fl) => {
      if ex_var_nl(b) != 0 and str_at((src + ex_var_ns(b)), ex_var_nl(b)) == base { r = LSpan(s = fs, n = fl) }
    }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call
      | Expr::StructLit | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit
      | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked
      | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => {}
  }
  r
}

## Fold a `when` condition against the arch name `arch` and the operating-system name `os` (Tooling §2.7,
## #2212): 1 = the decl is KEPT, 0 = guarded out, -1 = not foldable (also "kept", by every caller's reading). Ops: 20 `==`, 28 `!=`, 42 `not`,
## 40 `and`, 41 `or`.
pub target_guard_fold := fn(cond : ptr(Expr), src : ptr(u8), arch : str, os : str) -> i64 {
  mut r := 0 - 1
  match deref(cond) {
    Expr::Bin(op, l, rr) => {
      mut an := arch_rhs_span(rr, src)
      mut want := arch
      if an.n == 0 { an = facet_rhs_span(rr, src, "Os"); want = os }
      if an.n != 0 {
        eq := str_at((src + an.s), an.n) == want
        if op == 20 { if eq { r = 1 } else { r = 0 } }
        if op == 28 { if eq { r = 0 } else { r = 1 } }
      }
      if an.n == 0 and op == 42 {
        lv := target_guard_fold(l, src, arch, os)
        if lv == 1 { r = 0 }
        if lv == 0 { r = 1 }
      }
      if an.n == 0 and op == 40 {
        lv := target_guard_fold(l, src, arch, os)
        rv := target_guard_fold(rr, src, arch, os)
        if lv == 0 or rv == 0 { r = 0 }
        if lv == 1 and rv == 1 { r = 1 }
      }
      if an.n == 0 and op == 41 {
        lv := target_guard_fold(l, src, arch, os)
        rv := target_guard_fold(rr, src, arch, os)
        if lv == 1 or rv == 1 { r = 1 }
        if lv == 0 and rv == 0 { r = 0 }
      }
    }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::If | Expr::Match | Expr::Call | Expr::StructLit
      | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit
      | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked
      | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => {}
  }
  r
}

## Apply every decl's `when` guard for the arch `arch` and the operating system `os`: a decl that folds
## to 0 is REWRITTEN in place into an inert record (`name_len = 0`, no params, no body), which is how the backends make it
## invisible to name lookup without moving the vector.
pub apply_when_guards := fn(decls : ptr(rt::Vec), src : ptr(u8), arch : str, os : str) {
  cnt := rt::vec_len(deref(decls))
  mut i : usize = 0
  while i < cnt {
    dg := deref(decl_get(decls, i))
    if unchecked bitcast(usize, dg.when_cond) != 0 {
      if target_guard_fold(dg.when_cond, src, arch, os) == 0 {
        gh := rt::vec_get(deref(decls), i)
        gdp : ptr(mut Decl) = unchecked bitcast(ptr(mut Decl), gh)
        deref(gdp) = Decl(name_start = dg.name_start, name_len = 0, value = dg.value,
          is_fn = false, kind = 0, arity = 0, is_generic = false, params_head = Option.None,
          body_stmts = Option.None, fields_head = Option.None, ret_ts = 0, ret_tl = 0,
          mod_start = dg.mod_start, mod_len = dg.mod_len, when_cond = unchecked bitcast(ptr(Expr), 0), alias_ts = 0, alias_tl = 0)
      }
    }
    i += 1
  }
}

## Is `[ts, ts+tl)` a §7 VIEW type — `str`, or a bare slice `[T]` (NO `; N`, which would make it a
## fixed array)? Spec Types §7 is explicit: "a `[T]` or `str` binding, field, parameter, return value
## or array element holds the **two-word pair itself** (pointer + length — 16 bytes on a 64-bit
## target, aligned as a pointer), and `[T].size()` / `str.size()` report **that pair**". So a view has
## the same size WHEREVER it appears, and 8 (the pointer alone) is never one of its answers.
pub is_view_type := fn(src : ptr(u8), ts : usize, tl : usize) -> bool {
  if tl == 0 { return false }
  if str_at((src + ts), tl) == "str" { return true }
  ## a bare slice `[T]`: an opening `[` with NO `;` inside the span (`[u8; 4]` is a fixed array).
  if str_at((src + ts), 1) != "[" { return false }
  mut i := ts + 1
  while i < ts + tl {
    if str_at((src + i), 1) == ";" { return false }
    i = i + 1
  }
  true
}
## A signature's type as spelled. The parser records a parameter's or a result's type by its HEAD
## (`Slice` of `Slice(T)`, as `fn_returns_slice` reads it); this extends a `Slice` head across the
## balanced `(…)` that follows it in `src`, so `view_elem_span` sees the element (#1622). Any other span,
## a whole one included, comes back unchanged.
pub sig_type_span := fn(src : ptr(u8), ts : usize, tl : usize) -> LSpan {
  if tl != 5 or str_at((src + ts), 5) != "Slice" { return LSpan(s = ts, n = tl) }
  mut i := ts + tl
  while str_at((src + i), 1) == " " { i = i + 1 }
  if str_at((src + i), 1) != "(" { return LSpan(s = ts, n = tl) }
  mut depth : usize = 0
  loop {
    c := str_at((src + i), 1)
    if c == "(" { depth = depth + 1 }
    else if c == ")" {
      depth = depth - 1
      if depth == 0 { return LSpan(s = ts, n = i + 1 - ts) }
    }
    else if c == "\n" or c == "{" or c == "=" { return LSpan(s = ts, n = tl) }
    i = i + 1
  }
  LSpan(s = ts, n = tl)
}
## The element type written in a slice view annotation, `[T]` or `Slice(T)`, trimmed of spaces.
## `{0,0}` for any other type, `str` included: its element is not spelled (#1576), and a struct of the program's
## own that is named `Slice` (`own_slice_struct`).
pub view_elem_span := fn(src : ptr(u8), ts : usize, tl : usize) -> LSpan {
  if tl > 2 and str_at((src + ts + tl - 1), 1) == "]" and is_view_type(src, ts, tl) { return arr_field_elem_span(src, ts, tl) }
  if tl > 7 and str_at((src + ts), 6) == "Slice(" and str_at((src + ts + tl - 1), 1) == ")" {
    if own_slice_struct(src, ts) { return LSpan(s = 0, n = 0) }
    return span_trim(src, ts + 6, ts + tl - 1)
  }
  LSpan(s = 0, n = 0)
}

## The BYTE SIZE of a TYPE spelled `[ts, ts+tl)` — the scalar widths PLUS the §7 view pair (16).
##
## This is the query every `size(T)`-shaped fold wants; `scalar_byte_size` above is deliberately NOT
## it. That one is also the MACHINE OPERAND WIDTH the packed/standard byte emitters feed to
## `emit_packed_load`/`emit_packed_store`/`movb|movw|movl|movq`, where 1/2/4/8 are the only legal
## answers — 16 is not a mov width. Keeping the two apart is what lets the view pair be honest here
## without handing an impossible width to a byte emitter.
pub type_byte_size := fn(src : ptr(u8), ts : usize, tl : usize) -> usize {
  if is_view_type(src, ts, tl) { return 16 }
  scalar_byte_size(src, ts, tl)
}

## The natural ALIGNMENT of a TYPE spelled `[ts, ts+tl)` — the scalar widths, and POINTER alignment
## for a §7 view ("aligned as a pointer"): a `str`/`[T]` is 16 bytes but 8-ALIGNED, so its alignment
## is NOT its size and `scalar_byte_size` cannot answer both.
pub type_byte_align := fn(src : ptr(u8), ts : usize, tl : usize) -> usize {
  if is_view_type(src, ts, tl) { return 8 }
  scalar_byte_size(src, ts, tl)
}

## The bare-`Var` name span of an expression (`{0,0}` for any other node) — the element check of
## `array_type_lit`.
at_var_span := fn(e : ptr(Expr)) -> LSpan {
  match deref(e) {
    Expr::Var(s, n) => { LSpan(s = s, n = n) }
    Expr::Num | Expr::BoolLit | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit
      | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit
      | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked
      | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => { LSpan(s = 0, n = 0) }
  }
}

## Is `[s, s+n)` a KNOWN TYPE name — a scalar/str width spelling (the built-in names) or a declared
## struct/enum/union type? Drives `array_type_lit`'s "this is a TYPE literal, not a value array" gate
## (a value array `[x, x]` of locals must NOT fold as `[T; N]`). CACHE-FREE on purpose: it scans the
## decls directly and NEVER calls the memoizing `struct_decl_of`/`enum_decl_of` — a CHECK-side call
## (sema-on-build) would populate those name caches BEFORE `emit_program`'s when-guard neutering, and
## the emit's later lookup would read the STALE pre-drop index → a silent wrong layout (found via
## when_guard_struct: a when-guarded duplicate `Cfg` folded `Cfg.size()` to 0 instead of 16).
pub type_name_known := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize) -> bool {
  if n == 0 { return false }
  t := str_at((src + s), n)
  if t == "u8" or t == "i8" or t == "u16" or t == "i16" or t == "u32" or t == "i32"
      or t == "u64" or t == "i64" or t == "usize" or t == "isize"
      or t == "f32" or t == "f64" or t == "bool" or t == "char" or t == "str" { return true }
  cnt := rt::vec_len(deref(decls))
  nm := name_tail(src, s, n)
  th := _fnv_name(src, s, n)
  mut jc := lni_lo(decls, cnt, th)
  jce := lni_hi(decls, cnt, th)
  while jc < jce {
    i := lni_at(decls, cnt, jc)
    d := deref(decl_get(decls, i))
    ## kind 2 = struct, kind 3 = enum OR union (a union is a kind-3 decl too).
    if (d.kind == 2 or d.kind == 3) and streq(src, d.name_start, d.name_len, s, n) { return true }
    ## Follow one ordinary alias hop to a direct aggregate declaration. The bounded follow is
    ## intentional: alias chains are outside this slice and must not be guessed here.
    if d.kind == 0 and streq(src, d.name_start, d.name_len, s, n) {
      mut ats := 0
      mut atl := 0
      if d.ret_tl != 0 { ats = d.ret_ts; atl = d.ret_tl }
      else if d.alias_tl != 0 {
        abh := base_type_name(src, d.alias_ts, d.alias_tl)
        ats = abh.s; atl = abh.n
      }
      if atl != 0 {
        at := name_tail(src, ats, atl)
        ath := _fnv_name(src, at.s, at.n)
        mut j := lni_lo(decls, cnt, ath)
        je := lni_hi(decls, cnt, ath)
        while j < je {
          td := deref(decl_get(decls, lni_at(decls, cnt, j)))
          if (td.kind == 2 or td.kind == 3) and streq(src, td.name_start, td.name_len, at.s, at.n) { return true }
          j += 1
        }
      }
    }
    jc = jc + 1
  }
  false
}

## The ARRAY-TYPE literal shape of an expression: an `ArrayLit` whose elements are ALL the same bare
## Var naming a KNOWN TYPE — the `[T; N]` fill form and the `[T, T, …, T]` comma form — or an EMPTY
## `[]` / `[T; 0]` literal. Returns the element count (>= 0) and, for count >= 1, fills `es`/`en` with
## the element TYPE-NAME span (left untouched for the empty form, whose size is 0 regardless); -1 = NOT
## an array-type literal (a value array with non-type or mixed elements). Drives the comptime
## `size([T; N])` fold (Types §6.4) in both `lower` and `sema`. SCALAR return + in-out spans — no
## aggregate return (the bootstrap seed mis-lowers a multi-word struct return in this hot path).
pub array_type_lit := fn(e : ptr(Expr), decls : ptr(rt::Vec), src : ptr(u8), in out es : usize, in out en : usize) -> i64 {
  mut r : i64 = 0 - 1
  match deref(e) {
    Expr::ArrayLit(nel, ah) => {
      if nel == 0 {
        r = 0
      } else {
        first := deref(arg_at(ah, "argument list ended early"))
        ev := at_var_span(first.e)
        if ev.n != 0 and type_name_known(decls, src, ev.s, ev.n) {
          mut cnt : i64 = 0
          mut same := true
          mut g : Option(ptr(mut Arg)) = ah
          loop {
            match g {
              Some(gq) => {
                ga := deref(arg_p(gq))
                gv := at_var_span(ga.e)
                if gv.n != ev.n or not streq(src, gv.s, gv.n, ev.s, ev.n) { same = false }
                cnt += 1
                g = ga.next
              }
              None => { break }
            }
          }
          if same { r = cnt; es = ev.s; en = ev.n }
        }
      }
    }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call
      | Expr::StructLit | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit
      | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked
      | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => {}
  }
  r
}

## Is source byte `src[i]` ASCII whitespace? Small leaf for the backward attribute scan below.
_ws1 := fn(src : ptr(u8), i : usize) -> bool {
  w := str_at((src + i), 1)
  w == " " or w == "\n" or w == "\t" or w == "\r"
}
## Is source byte `src[i]` an ASCII letter (an ident char for the attribute keyword)?
_alpha1 := fn(src : ptr(u8), i : usize) -> bool {
  c := bytes(str_at((src + i), 1))[0]
  (c >= 97 and c <= 122) or (c >= 65 and c <= 90)
}

## Is source byte `src[i]` a character the integer lexer keeps inside a literal token?
_lit_char := fn(src : ptr(u8), i : usize) -> bool {
  c := bytes(str_at((src + i), 1))[0]
  (c >= 48 and c <= 57) or _alpha1(src, i) or c == 95
}

## ─── The identity-ERASED `bitcast` TARGET, recovered from the SOURCE (#546) ───
##
## `src/parser.al` identity-erases a WORD-SIZED bare scalar `bitcast` target: `bitcast(i64, off)`
## builds NO node at all and hands the lowerers `off` itself, so the AST the four emitters see
## records the author's declared interpretation NOWHERE. Types §4.2 makes `bitcast` the REINTERPRET
## conversion — same bits, `T` decides the reading — and a relational operator is exactly the
## construct that reads it. So `unchecked bitcast(i64, off) < 0` over a `usize` `off` was lowered
## UNSIGNED (`setb` / `b.lo` / `sltu` / `i64.lt_u`) and answered FALSE for EVERY value: a valid
## program, a clean build, a normal exit, and a REFUSAL PREDICATE THAT NEVER REFUSES. `src/ast.al`'s
## `span_high_bit` carries the `shr(off, 63) == 1` workaround that this recovery is the answer to.
##
## There was no `Expr::Bitcast` arm to add. MEASURED: the operand the four `*_cmp_unsigned`
## predicates receive for that spelling is `Bin(<, Unchecked(Var:off), Num(0))` on ALL FOUR
## backends — the cast is GONE, not mis-handled — so the target has to be read where the parser left
## it, in the source text around the operand's own span. `src/wat.al` already established exactly
## this reverse scan for its value-break admission fence (`wat_erased_bitcast_at`); it lives HERE
## now, one home for one decision, and answers the richer question (WHICH target) that the fence's
## yes/no is a special case of. The four backends then ask their OWN unchanged unsignedness question
## about the result, the shape `const_denoted_value` uses for the module-constant resolution.

## Any line-comment marker before `p` on `p`'s own source line, else `p`. Returning the hash position
## preserves all code before it, including a comma or opening delimiter; callers resume their own scan
## there.
_comment_back := fn(src : ptr(u8), p : usize) -> usize {
  mut line := p
  while line > 0 and str_at((src + line - 1), 1) != "\n" { line = line - 1 }
  mut i := line
  while i < p {
    if str_at((src + i), 1) == "#" { return i }
    i = i + 1
  }
  p
}

## Move backwards over whitespace and any `#`/`##` line comments between an expression leaf and its
## enclosing delimiter. Once a comment marker is found, resume immediately before the hash so code
## before an inline comment stays visible to the comma/delimiter scan.
_gap_back := fn(src : ptr(u8), p : usize) -> usize {
  mut r := p
  mut searching := true
  while searching {
    while r > 0 and _ws1(src, r - 1) { r = r - 1 }
    comment := _comment_back(src, r)
    if comment != r {
      r = comment
    } else {
      searching = false
    }
  }
  r
}

## The TARGET-TYPE span of the identity-erased `bitcast(T, <arg>)` whose second argument begins at
## `pos`, or `{0, 0}` when `pos` does not begin such an argument. From that leaf, walk BACKWARD
## through the second-argument comma and the BALANCED first argument, and require the enclosing
## callee to be exactly `bitcast` — a 7-character ident compare, so `mybitcast(i64, u)` declines.
## `s` is never 0 on a hit (a `bitcast(` head cannot begin at source offset 0), so `s != 0` IS the
## found flag and a `{s, 0}` result reports a malformed empty target as FOUND, exactly as the
## yes/no fence answered before this returned a span.
_erased_bitcast_target := fn(src : ptr(u8), pos : usize) -> LSpan {
  if pos == 0 { return LSpan(s = 0, n = 0) }
  mut p := pos
  mut moving := true
  while moving {
    p = _gap_back(src, p)
    mut punct := true
    while punct {
      punct = false
      while p > 0 and (str_at((src + p - 1), 1) == "(" or str_at((src + p - 1), 1) == "+" or str_at((src + p - 1), 1) == "-") {
        p = p - 1
        punct = true
      }
      if punct { p = _gap_back(src, p) }
    }
    mut end := p
    mut start := end
    while start > 0 and _lit_char(src, start - 1) { start = start - 1 }
    if end > start and str_at((src + start), end - start) == "unchecked" { p = start } else { moving = false }
  }
  if p == 0 or str_at((src + p - 1), 1) != "," { return LSpan(s = 0, n = 0) }
  comma := p - 1
  mut q := comma
  mut depth := 0
  mut open : usize = 0
  mut found := false
  while q > 0 and not found {
    comment := _comment_back(src, q)
    if comment != q {
      q = comment
    } else {
      c := str_at((src + q - 1), 1)
      if c == ")" or c == "]" { depth = depth + 1 }
      if c == "(" or c == "[" {
        if depth > 0 { depth = depth - 1 } else { open = q - 1 ; found = true }
      }
      q = q - 1
    }
  }
  if not found { return LSpan(s = 0, n = 0) }
  mut ne := open
  while ne > 0 and _ws1(src, ne - 1) { ne = ne - 1 }
  mut ns := ne
  while ns > 0 and _lit_char(src, ns - 1) { ns = ns - 1 }
  if ne - ns != 7 { return LSpan(s = 0, n = 0) }
  if str_at((src + ns), 7) != "bitcast" { return LSpan(s = 0, n = 0) }
  mut ts := open + 1
  mut te := comma
  while te > ts and _ws1(src, te - 1) { te = te - 1 }
  while ts < te and _ws1(src, ts) { ts = ts + 1 }
  LSpan(s = ts, n = te - ts)
}

## The yes/no form `src/wat.al`'s bounded value-break admission asks: is this leaf the second
## argument of an identity-erased `bitcast`? Unchanged answer, one home.
pub erased_bitcast_at := fn(src : ptr(u8), pos : usize) -> bool {
  _erased_bitcast_target(src, pos).s != 0
}

## What an identity-erased `bitcast` says about a RELATIONAL operand's signedness: `1` SIGNED,
## `2` UNSIGNED, `0` nothing at all. The four `*_cmp_unsigned` predicates read it; nothing else does,
## so `/`, `%`, `shr` and the `{}` hole keep the exact operand classification they have today.
##
## The shape gate is EXACT IN BOTH DIRECTIONS, because a source scan that fires one character too
## far changes an unrelated comparison:
##   • the operand node must be a bare `Expr::Var`, optionally under the `unchecked` VERIFICATION
##     scope the four predicates already peel. A name has ONE span, so BOTH ends of its text are
##     known — which no other operand shape gives this scan.
##   • the next non-blank byte after that name must be the `)` that closes the `bitcast`. Without
##     that forward half `bitcast(i64, x < y)` — where the target reinterprets the comparison's
##     BOOL result and says nothing about `x` — would have answered "`x` is `i64`" for the inner
##     comparison's own operand.
## Every other inner shape (`bitcast(i64, f(x))`, `bitcast(i64, a + b)`, `bitcast(i64, s.f)`) lowers
## exactly as it does today: a MISS leaves the always-signed default plus whatever the existing
## scans prove, the same conservative direction the whole family has. The blank skip is BUDGETED so
## the forward half cannot walk off the end of a source buffer.
pub cmp_operand_bitcast_kind := fn(e : ptr(Expr), src : ptr(u8)) -> i64 {
  mut r : i64 = 0
  match deref(e) {
    Expr::Unchecked(inner) => { r = cmp_operand_bitcast_kind(inner, src) }
    Expr::Var(s, n) => {
      mut q := s + n
      mut budget := 64
      while budget > 0 and _ws1(src, q) { q = q + 1 ; budget = budget - 1 }
      if str_at((src + q), 1) == ")" {
        sp := _erased_bitcast_target(src, s)
        if sp.n != 0 {
          if scalar_name_is_signed(src, sp.s, sp.n) { r = 1 }
          if scalar_name_is_unsigned(src, sp.s, sp.n) { r = 2 }
        }
      }
    }
    ## NOT a bare name, so this scan has no second end to prove the operand IS the whole erased
    ## argument. Listed rather than left to `_ =>` so a later `Expr` variant cannot join the
    ## "declined" answer silently (the `const_scalar_lit` idiom).
    Expr::Num | Expr::BoolLit | Expr::FloatLit | Expr::Bin | Expr::If | Expr::Match
      | Expr::Call | Expr::StructLit | Expr::EnumLit | Expr::AddrOf | Expr::Deref
      | Expr::StrLit | Expr::ArrayLit | Expr::Field | Expr::Index | Expr::Try
      | Expr::Slice | Expr::CompField | Expr::Lambda | Expr::FnRef | Expr::Bitcast
      | Expr::Loop => {}
  }
  r
}

## §8 field-attribute CHAIN walker — the shared backward scan for the per-field layout levers
## `@offset(N)` / `@align(N)` / `@endian(big|little)` (spec Types §8). From the field NAME at source
## index `ns`, walk BACKWARD over the field's PREFIX CHAIN of adjacent `@ident(arg)` attributes and
## return the ARGUMENT span `[open+1, close-1]` of the one named `want`, or `{0,0}` if `want` is not
## in the chain. Each link is `@ ident ( paren-free-arg )`; the walk SKIPS a non-`want` attribute and
## continues, so a field carrying BOTH `@endian(big)` AND `@offset(N)` (in EITHER order) reports both —
## the former single-adjacent scanners found only the attribute IMMEDIATELY before the name and missed
## the other. Stops (→ `{0,0}`) at the first token that is not an `@ident(arg)` link (a `,`/`{`/`}`
## separator, or a preceding aggregate field's `)` whose ident is not one of ours / lacks the `@`), so
## it reads THIS field's own prefix only (the parser restricts field attrs to offset/align/endian, all
## paren-free-arg, so the inner scan-back-to-`(` is exact). AST-neutral — the marker text is in `src`.
_field_attr_arg := fn(src : ptr(u8), ns : usize, want : str) -> LSpan {
  if ns == 0 { return LSpan(s = 0, n = 0) }
  mut p := ns - 1
  mut go := true
  mut rs := 0
  mut rn := 0
  while go {
    while p > 0 and _ws1(src, p) { p = p - 1 }
    ## a chain link closes with ')'; anything else ends the chain (no more attributes)
    if str_at((src + p), 1) != ")" { go = false }
    else {
      close := p
      while p > 0 and str_at((src + p), 1) != "(" { p = p - 1 }
      if str_at((src + p), 1) != "(" { go = false }
      else {
        open := p
        if open == 0 { go = false }
        else {
          mut e := open - 1
          while e > 0 and _ws1(src, e) { e = e - 1 }
          if _alpha1(src, e) == false { go = false }
          else {
            mut b := e
            while b > 0 and _alpha1(src, b) { b = b - 1 }
            mut istart := b
            if _alpha1(src, b) == false { istart = b + 1 }
            ilen := (e - istart) + 1
            ## the `@` sigil must immediately precede the ident, else this is not an attribute link
            if istart == 0 or str_at((src + (istart - 1)), 1) != "@" { go = false }
            else if str_at((src + istart), ilen) == want {
              rs = open + 1
              rn = (close - open) - 1
              go = false
            }
            ## a non-`want` attribute — skip it and continue at the char before its `@` (index istart-2)
            else if istart < 2 { go = false }
            else { p = istart - 2 }
          }
        }
      }
    }
  }
  LSpan(s = rs, n = rn)
}

## DECLARATION-PREFIX attribute chain — the sibling of `_field_attr_arg` for the OTHER position a
## layout attribute may be written in. Declarations §2.3: "a declaration MAY carry … `@`-attributes …
## always in prefix position (the attribute precedes what it modifies)", and Grammar §3.2 spells it
## `declaration ::= { modifier } binding` with `modifier ::= "pub" | "mut" | "comptime" | attribute`.
## So `@packed Pk := struct {…}` is the same declaration as `Pk := @packed struct {…}` and must get
## the same layout — before this the prefix spelling was ACCEPTED and the declared layout thrown away
## without a word (a `@packed` struct silently laid out as 24 bytes instead of 7).
##
## From the DECL NAME at source index `ns`, walk BACKWARD over bare modifiers (`pub`, `mut`, or
## `comptime`) and then over the chain of adjacent `@ident` / `@ident(args)` links, and report the one
## named `want`:
##   `s` = the ARGUMENT start (`(`+1) — or the attribute name's own start when it is bare, so `s`
##         is NEVER 0 for a hit and `s == 0` is exactly "not in the chain";
##   `n` = the argument length (0 for a bare attribute like `@packed`).
## The chain walk means a STACKED prefix (`@packed` then `@align(8)`) reports both, mirroring the
## field-level walker. It stops at the first token that is not an `@ident[(…)]` link, so a preceding
## declaration's tail (`}`, `)`, a bare ident) ends it and it never reads past this declaration's own
## prefix. AST-neutral, like every scan in this file: the parser consumes the marker and leaves the
## text in `src`.
_decl_prefix_attr := fn(src : ptr(u8), ns : usize, want : str) -> LSpan {
  if ns == 0 { return LSpan(s = 0, n = 0) }
  mut p := ns - 1
  while p > 0 and _ws1(src, p) { p = p - 1 }
  ## Any bare declaration modifier may sit between the attribute chain and the name. The grammar
  ## makes modifier order free (`{ modifier } binding`), so stopping at `mut`/`comptime` would make
  ## a legal `@packed mut P := struct { … }` silently lose its layout exactly like the old prefix
  ## bug. Require a token boundary before each keyword so an identifier such as `computime` is not
  ## mistaken for a modifier by this source scan.
  mut mods := true
  while mods {
    mods = false
    while p > 0 and _ws1(src, p) { p = p - 1 }
    if p >= 2 and str_at((src + (p - 2)), 3) == "pub" and (p < 3 or not _alpha1(src, p - 3)) {
      p = p - 3
      mods = true
    } else if p >= 2 and str_at((src + (p - 2)), 3) == "mut" and (p < 3 or not _alpha1(src, p - 3)) {
      p = p - 3
      mods = true
    } else if p >= 7 and str_at((src + (p - 7)), 8) == "comptime" and (p < 8 or not _alpha1(src, p - 8)) {
      p = p - 8
      mods = true
    }
  }
  mut go := true
  mut rs := 0
  mut rn := 0
  while go {
    while p > 0 and _ws1(src, p) { p = p - 1 }
    mut e := p
    mut astart := 0
    mut alen := 0
    ## an optional argument list `( … )` — walk back to its `(`
    if str_at((src + e), 1) == ")" {
      close := e
      while e > 0 and str_at((src + e), 1) != "(" { e = e - 1 }
      if str_at((src + e), 1) != "(" { return LSpan(s = 0, n = 0) }
      if e == 0 { return LSpan(s = 0, n = 0) }
      astart = e + 1
      alen = (close - e) - 1
      e = e - 1
      while e > 0 and _ws1(src, e) { e = e - 1 }
    }
    if _alpha1(src, e) == false { go = false }
    else {
      mut b := e
      while b > 0 and _alpha1(src, b) { b = b - 1 }
      mut istart := b
      if _alpha1(src, b) == false { istart = b + 1 }
      ilen := (e - istart) + 1
      ## the `@` sigil must immediately precede the ident, else this is not an attribute link
      if istart == 0 { go = false }
      else if str_at((src + (istart - 1)), 1) != "@" { go = false }
      else if str_at((src + istart), ilen) == want {
        if alen == 0 { rs = istart } else { rs = astart }
        rn = alen
        go = false
      }
      ## a non-`want` attribute — skip it and continue at the char before its `@`
      else if istart < 2 { go = false }
      else { p = istart - 2 }
    }
  }
  LSpan(s = rs, n = rn)
}

## Trim an attribute ARGUMENT span down to its first whitespace-free token — `@repr( u8 )` -> `u8`.
## The forward `:=`-position scans build their span that way already; the backward chain walker
## returns the raw `( … )` interior, so this brings the two spellings to the same answer.
_attr_arg_token := fn(src : ptr(u8), sp : LSpan) -> LSpan {
  if sp.n == 0 { return LSpan(s = 0, n = 0) }
  mut p := sp.s
  end := sp.s + sp.n
  while p < end and _ws1(src, p) { p = p + 1 }
  ts := p
  while p < end and _ws1(src, p) == false { p = p + 1 }
  if p == ts { return LSpan(s = 0, n = 0) }
  LSpan(s = ts, n = p - ts)
}

## Parse the DECIMAL argument of a `@offset(N)`/`@align(N)` link found by `_field_attr_arg` — the arg
## span `[s, n)`. Returns N (≥0) or -1 for absent / non-digit content. Shared by both numeric levers.
_attr_decimal := fn(src : ptr(u8), sp : LSpan) -> i64 {
  if sp.n == 0 { return -1 }
  mut val : usize = 0
  mut k := sp.s
  mut end := sp.s + sp.n
  while k < end {
    c := bytes(str_at((src + k), 1))[0]
    if c < 48 or c > 57 { return -1 }
    val = val * 10 + usize(c - 48)
    k = k + 1
  }
  i64(val)
}

## Does struct `[s, s+n)` carry a field-level layout lever — `@offset`, `@align` or `@endian` on any
## field — or a struct-level `@align`? The legacy twin emitters reproduce a plain `@packed` image across a
## by-value boundary but not these levers (#710's parameter half, `packed_attr_param`), so their ABI
## fence traps on such a struct.
pub struct_has_layout_lever := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize) -> bool {
  if struct_align_attr(decls, src, s, n) >= 1 { return true }
  di := struct_decl_of(decls, src, s, n)
  if di < 0 { return false }
  d := deref(decl_at(Decl, rt::vec_get(deref(decls), usize(di))))
  mut f := d.fields_head
  loop {
    match f {
      Some(fq) => {
        fd := deref(fld_p(fq))
        if field_offset_attr(src, fd.ns) >= 0 or field_align_attr(src, fd.ns) >= 0 or field_endian_attr(src, fd.ns) >= 0 { return true }
        f = fd.next
      }
      None => { break }
    }
  }
  false
}

## §8 `@offset(N)` — the explicit-byte-offset lever (spec Types §8; MMIO / register maps). The field
## whose NAME starts at source index `ns` carries an explicit offset iff its prefix chain includes
## `@offset(N)` (N decimal); found via `_field_attr_arg` so it is seen EVEN behind another attribute
## (`@endian(big) @offset(0) v`). Returns N (≥0) or -1 for "no explicit offset". AST-neutral (the parser
## consumed+discarded the marker, the text stays in `src`).
pub field_offset_attr := fn(src : ptr(u8), ns : usize) -> i64 {
  _attr_decimal(src, _field_attr_arg(src, ns, "offset"))
}

## §8 `@align(N)` — the raise-alignment lever (spec Types §8: raise a field's alignment ABOVE natural).
## Found via `_field_attr_arg`, so it is seen even behind another attribute in the chain. Returns N (≥1)
## or -1 for "no explicit alignment". Placement rounds the running byte cursor UP to a multiple of N
## before the field (`packed_field_byte_offset`/`emit_packed_assign`); the struct size rounds up to the
## max field alignment (`packed_struct_align`).
pub field_align_attr := fn(src : ptr(u8), ns : usize) -> i64 {
  _attr_decimal(src, _field_attr_arg(src, ns, "align"))
}

## §8 `@endian(big)` / `@endian(little)` — the per-field endianness lever (spec Types §8; wire formats).
## Found via `_field_attr_arg`, so it is seen even behind another attribute in the chain (`@offset(0)
## @endian(big) v` — the case the former single-adjacent scan missed). The argument is an `Endian` IDENT
## (`big`/`little`), not digits. Returns 1 (big — byte-reversed store/load), 0 (little — native, no swap),
## or -1 for "no explicit endianness" (also native).
pub field_endian_attr := fn(src : ptr(u8), ns : usize) -> i64 {
  sp := _field_attr_arg(src, ns, "endian")
  if sp.n == 0 { return -1 }
  arg := str_at((src + sp.s), sp.n)
  if arg == "big" { return 1 }
  if arg == "little" { return 0 }
  -1
}

## The endianness of field `[fs, fs+fl)` within `@packed` struct `[s, s+n)`: 1 = big (byte-reversed),
## 0/-1 = little/native. Walks the struct's `FieldDecl` list to find the field's declaration-site name
## span, then reads its `@endian(...)` marker via `field_endian_attr` — the READ side (`p.f`) only has the
## USE-site field name, so this resolves the decl-site `fd.ns` the scanner needs (mirrors the walk in
## `packed_field_byte_offset`). -1 if the field/struct is unknown.
pub packed_field_endian := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize, fs : usize, fl : usize) -> i64 {
  di := struct_decl_of(decls, src, s, n)
  if di < 0 { return -1 }
  d := deref(decl_at(Decl, rt::vec_get(deref(decls), usize(di))))
  mut f := d.fields_head
  mut res := -1
  loop {
    match f {
      Some(fq) => {
        fd := deref(fld_p(fq))
        if streq(src, fd.ns, fd.nl, fs, fl) { res = field_endian_attr(src, fd.ns) }
        f = fd.next
      }
      None => { break }
    }
  }
  res
}

## Round `x` UP to the next multiple of `n` (`n ≤ 1` is a no-op). The §8 alignment primitive shared by
## the packed byte-layout: an `@align(N)` field rounds the running cursor to a multiple of N; the packed
## struct size rounds up to the struct alignment.
pub round_up_to := fn(x : usize, n : usize) -> usize {
  if n <= 1 { return x }
  r := x % n
  if r == 0 { return x }
  x + (n - r)
}

## §8 STRUCT-LEVEL `@align(N) struct { … }` — the struct's OWN alignment lever (spec Types §8: "raise
## alignment above the natural alignment"; §6.1: "the struct's size is rounded up to its alignment").
## SOURCE-SCANS the struct decl's `:= @align(<N>) struct` VALUE-position prefix (the parser consumes+
## discards it, leaving the text in `src`) — exactly the `enum_repr_ty`/`is_packed` discipline, so no
## `Decl` field grows and the fixpoint holds. Returns N (≥1) or -1 when the struct carries no struct-level
## `@align` (so the whole no-`@align` corpus keeps size == words*8 / alignment 8 BYTE-IDENTICALLY →
## fixpoint-neutral). DISTINCT from the FIELD-level `@align` (`field_align_attr`, a backward scan from a
## field name): this scans FORWARD from the DECL name over `:= @align(` like `is_packed` scans for
## `@packed`. A `@packed struct` (prefix `@packed`, not `@align`) does not match → the two are separate.
pub struct_align_attr := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize) -> i64 {
  di := struct_decl_of(decls, src, s, n)
  if di < 0 { return -1 }
  d := deref(decl_at(Decl, rt::vec_get(deref(decls), usize(di))))
  ## the DECLARATION-PREFIX spelling `@align(16) S := struct {…}` — same declaration, same lever
  ## (Declarations §2.3); it used to be consumed and dropped, leaving the natural alignment.
  pfa := _attr_arg_token(src, _decl_prefix_attr(src, d.name_start, "align"))
  if pfa.n != 0 { return _attr_decimal(src, pfa) }
  mut p := d.name_start + d.name_len
  while str_at((src + p), 1) == " " or str_at((src + p), 1) == "\n" or str_at((src + p), 1) == "\t" or str_at((src + p), 1) == "\r" { p = p + 1 }
  if str_at((src + p), 2) != ":=" { return -1 }
  p = p + 2
  while str_at((src + p), 1) == " " or str_at((src + p), 1) == "\n" or str_at((src + p), 1) == "\t" or str_at((src + p), 1) == "\r" { p = p + 1 }
  if str_at((src + p), 6) != "@align" { return -1 }
  p = p + 6
  while str_at((src + p), 1) == " " or str_at((src + p), 1) == "\n" or str_at((src + p), 1) == "\t" or str_at((src + p), 1) == "\r" { p = p + 1 }
  if str_at((src + p), 1) != "(" { return -1 }
  p = p + 1
  while str_at((src + p), 1) == " " { p = p + 1 }
  mut val : usize = 0
  mut any := false
  mut go := true
  while go {
    c := bytes(str_at((src + p), 1))[0]
    if c >= 48 and c <= 57 { val = val * 10 + usize(c - 48); any = true; p = p + 1 }
    else { go = false }
  }
  if any == false { return -1 }
  if val == 0 { return -1 }
  i64(val)
}

## The alignment of `@packed` struct `[s, s+n)` — the MAX of its fields' `@align(N)` (spec §8: the
## struct's alignment is the max of its fields' alignments), floored at 1 (a plain packed struct is
## alignment 1, so a struct with no `@align` field keeps size == `packed_struct_bytes` byte-identically).
pub packed_struct_align := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize) -> usize {
  di := struct_decl_of(decls, src, s, n)
  if di < 0 { return 1 }
  d := deref(decl_at(Decl, rt::vec_get(deref(decls), usize(di))))
  mut f := d.fields_head
  mut mx : usize = 1
  loop {
    match f {
      Some(fq) => {
        fd := deref(fld_p(fq))
        ea := field_align_attr(src, fd.ns)
        if ea >= 1 and usize(ea) > mx { mx = usize(ea) }
        f = fd.next
      }
      None => { break }
    }
  }
  mx
}

## §8 the packed BYTE size of a struct field of declared type `[ts,tl)` (parser `wsize`). A SCALAR is
## `scalar_byte_size`; a `str` is 16 (a 2-word {ptr,len}); a nested STRUCT is its full byte size (a
## nested `@packed` struct → `packed_struct_bytes`, else the word-model `struct_words*8`); an ENUM is
## `(1 + enum_inst_words)*8`; an ARRAY / tuple field (`wsize > 1`) is `wsize*8` (a word-model element
## blob). An AGGREGATE field keeps its natural 8-byte alignment inside the packed struct (the store reuses
## the word-model emitters via a byte→slot translation, `emit_packed_assign`), so a packed struct that
## would place one at an UNALIGNED byte offset fails LOUD there rather than emit an unaligned multi-word
## copy (deferred). A SCALAR field returns exactly `scalar_byte_size` → the pre-existing scalar-only packed
## layout is BYTE-IDENTICAL (fixpoint-neutral). Mutually recursive with `packed_struct_bytes` for a nested
## packed struct field (terminates: type defs are a finite DAG; self-reference is only through `ptr`, a
## scalar 1-word field).
pub field_byte_size := fn(decls : ptr(rt::Vec), src : ptr(u8), ts : usize, tl : usize, wsize : usize, a : rt::Arena) -> usize {
  ## TYP-10 slice A: a computed-length `[T; <expr>]` field (the `wsize == 0` sentinel) has no
  ## byte size on the packed path — folding it needs the INSTANCE reference, which this
  ## signature does not carry; fail LOUD rather than lay out 0 bytes (a wrong-layout miscompile).
  if wsize == 0 { panic("selfhost: a computed `[T; <expr>]` array length (comptime value parameter) is not supported in a @packed struct in this slice") }
  ## An explicit byte array is a byte blob in a packed struct, including the N == 1 case where the
  ## parser's wsize is indistinguishable from a scalar without inspecting the declared type span.
  es := arr_field_elem_span(src, ts, tl)
  if es.n != 0 and layout_byte_type_eek(src, es.s, es.n) != 0 { return wsize }
  if wsize == 1 {
    if str_at((src + ts), tl) == "str" { return 16 }
    if struct_decl_of(decls, src, ts, tl) >= 0 {
      if is_packed(decls, src, ts, tl) { return packed_struct_bytes(decls, src, ts, tl, a) }
      return struct_words(decls, src, ts, tl, a) * 8
    }
    if enum_decl_of(decls, src, ts, tl) >= 0 {
      ## Packed structs use the same union overlap width as the word-layout path. The union's
      ## member bytes are still emitted by the word-model aggregate store at an 8-byte boundary.
      if is_union_decl(decls, src, ts, tl) { return union_words(decls, src, ts, tl, a) * 8 }
      return (1 + enum_inst_words(decls, src, ts, tl, a)) * 8
    }
    return scalar_byte_size(src, ts, tl)
  }
  wsize * 8
}

## Is field type `[ts,tl)` (parser `wsize`) a multi-word AGGREGATE (str / struct / enum / array / tuple)
## inside a packed struct — stored via the word-model emitters at an 8-aligned offset, not a scalar sized
## load/store? Drives `emit_packed_assign`'s dispatch + its 8-alignment enforcement. A scalar (incl. a
## `bitsN`/brand name unknown to the decl tables) is false → the scalar byte path, byte-identical.
pub is_packed_aggregate := fn(decls : ptr(rt::Vec), src : ptr(u8), ts : usize, tl : usize, wsize : usize) -> bool {
  if wsize > 1 { return true }
  if str_at((src + ts), tl) == "str" { return true }
  if struct_decl_of(decls, src, ts, tl) >= 0 { return true }
  if enum_decl_of(decls, src, ts, tl) >= 0 { return true }
  false
}

## The BYTE offset of field `[fs, fs+fl)` within `@packed` struct `[s, s+n)`. Fields pack with no
## padding (alignment 1) at a RUNNING byte cursor; a field carrying `@offset(N)` (spec §8) sits at N
## instead and the cursor CONTINUES after it (overlap is allowed, union-like / unchecked-flavored).
## -1 if the field/struct is unknown. The packed dual of `field_word_offset`. An AGGREGATE field advances
## the cursor by its FULL byte size (`field_byte_size` — a `str` is 16, a nested struct its bytes, …), so
## a scalar field placed AFTER it reads the right byte (the former `scalar_byte_size` assumed 8, which
## truncated a str/struct field and mis-placed everything after it).
pub packed_field_byte_offset := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize, fs : usize, fl : usize, a : rt::Arena) -> i64 {
  di := struct_decl_of(decls, src, s, n)
  if di < 0 { return -1 }
  d := deref(decl_at(Decl, rt::vec_get(deref(decls), usize(di))))
  mut f := d.fields_head
  mut off : usize = 0
  mut res := -1
  loop {
    match f {
      Some(fq) => {
        fd := deref(fld_p(fq))
        eo := field_offset_attr(src, fd.ns)
        ea := field_align_attr(src, fd.ns)            ## §8 @align(N) on this field, or -1
        mut cur := off
        ## `@align(N)` raises the cursor to a multiple of N; an explicit `@offset(N)` (absolute) overrides.
        if ea >= 1 { cur = round_up_to(cur, usize(ea)) }
        if eo >= 0 { cur = usize(eo) }
        if streq(src, fd.ns, fd.nl, fs, fl) { res = i64(cur) }
        off = cur + field_byte_size(decls, src, fd.ts, fd.tl, fd.wsize, a)
        f = fd.next
      }
      None => { break }
    }
  }
  res
}

## The total BYTE size of `@packed` struct `[s, s+n)` — the highest field END (offset + byte size)
## across all fields (spec §8: no trailing pad; an `@offset(N)` field extends the size to cover N + its
## width). For an offset-free packed struct this equals the sum of the field byte sizes. Drives
## `T.size()` for a packed type; the packed dual of `struct_words`*8. An AGGREGATE field ends at its FULL
## byte size (`field_byte_size`).
pub packed_struct_bytes := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize, a : rt::Arena) -> usize {
  di := struct_decl_of(decls, src, s, n)
  if di < 0 { return 0 }
  d := deref(decl_at(Decl, rt::vec_get(deref(decls), usize(di))))
  mut f := d.fields_head
  mut off : usize = 0
  mut maxend : usize = 0
  loop {
    match f {
      Some(fq) => {
        fd := deref(fld_p(fq))
        eo := field_offset_attr(src, fd.ns)
        ea := field_align_attr(src, fd.ns)            ## §8 @align(N) on this field, or -1
        mut cur := off
        if ea >= 1 { cur = round_up_to(cur, usize(ea)) }
        if eo >= 0 { cur = usize(eo) }
        endb := cur + field_byte_size(decls, src, fd.ts, fd.tl, fd.wsize, a)
        if endb > maxend { maxend = endb }
        off = endb
        f = fd.next
      }
      None => { break }
    }
  }
  ## §8: the struct size rounds up to the struct's alignment (max field alignment). A plain packed
  ## struct is alignment 1 → no rounding → byte-identical to the pre-`@align` behavior.
  round_up_to(maxend, packed_struct_align(decls, src, s, n))
}

## Find the kind-3 (enum) `Decl` whose TYPE name matches `[s, s+n)` (by tail name, so a
## qualified `mod::E` resolves to enum `E`); returns its index in the decl vector, or -1 if none.
## Used to resolve an enum local's layout (variant list).
## Candidates are ordered by `type_decl_ranked` (Modules §3), the SAME rule `struct_decl_of` uses —
## an enum resolver that disagreed with the struct resolver about which module a name means would be
## a second, independent lottery (a raw `union` parses to a kind-3 decl too, so this covers it).
pub enum_decl_of := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize) -> i64 {
  ## unchecked-ok: the cache keys on the source's address, compared and stored as a word.
  srcw := unchecked bitcast(usize, src)
  h := layout_bucket(src, s, n)
  cnt := rt::vec_len(deref(decls))
  layout_cache_use(decls, cnt)
  ## #1734: keyed by the naming module of THIS span, as `struct_decl_of` is.
  nmod := type_naming_at(src, s)
  if _edc_n[h] == n and _edc_src[h] == srcw and naming_hit(src, nmod, _edc_ctx[h], _edc_ms[h], _edc_ml[h])
     and streq(src, _edc_s[h], _edc_n[h], s, n) and same_path_head(src, _edc_s[h], _edc_n[h], s, n) { return _edc_i[h] }
  tn : TypeName = type_name_of(decls, src, s, n)
  mut res := 0 - 1
  match tn {
    TypeName::Decl(i) => { res = decl_index_of_kind(decls, i, DECL_KIND_ENUM) }
    TypeName::Path(ps, pn) => { res = enum_decl_by_rank(decls, src, ps, pn) }
    TypeName::Free => { res = enum_decl_by_rank(decls, src, s, n) }
  }
  _edc_s[h] = s; _edc_n[h] = n; _edc_src[h] = srcw; _edc_i[h] = res
  match nmod {
    Some(m) => { _edc_ms[h] = m.s; _edc_ml[h] = m.l; _edc_ctx[h] = true }
    None => { _edc_ms[h] = 0; _edc_ml[h] = 0; _edc_ctx[h] = false }
  }
  res
}
## `struct_decl_by_rank` for an enum or a union.
enum_decl_by_rank := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize) -> i64 {
  cnt := rt::vec_len(deref(decls))
  nmod := type_naming_at(src, s)
  nm := name_tail(src, s, n)
  eqh := type_path_head(src, s, n)
  mut res := type_decl_ranked(decls, src, s, n, 3, "enum or union")
  mut alias_ts := 0
  mut alias_tl := 0
  mut a_best := 0 - 1
  th := _fnv_name(src, nm.s, nm.n)
  mut jc := lni_lo(decls, cnt, th)
  jce := lni_hi(decls, cnt, th)
  while jc < jce {
    i := lni_at(decls, cnt, jc)
    jc = jc + 1
    if lni_skip(decls, cnt, i, th) == false {
      d := deref(decl_get(decls, i))
      if d.kind == 0 and streq(src, d.name_start, d.name_len, nm.s, nm.n) {
        ar := alias_cand_rank(src, d.mod_start, d.mod_len, nmod, eqh)
        if ar >= a_best {
          if d.ret_tl != 0 { a_best = ar; alias_ts = d.ret_ts; alias_tl = d.ret_tl }
          else if d.alias_tl != 0 {
            abh := base_type_name(src, d.alias_ts, d.alias_tl)
            a_best = ar; alias_ts = abh.s; alias_tl = abh.n
          }
        }
      }
    }
  }
  ## Follow exactly one type-alias hop. The resolved declaration is still the nominal target;
  ## generic callers recover the full RHS through alias_rhs below.
  if res < 0 and alias_tl != 0 { res = type_decl_ranked(decls, src, alias_ts, alias_tl, 3, "enum or union") }
  res
}

## The discriminant of the SUCCESS variant of a tryable enum span `[s,n)` for the `?` operator
## (Control-Flow §8.2 — success is `Some` (Option) / `Ok` (Result); failure `None`/`Err` early-returns
## the enclosing fn). The SHIPPED stdlib Option is `enum { None, Some(T) }` (Some = variant 1) while the
## compiler-INTERNAL Option (ast.al) is `enum { Some(T), None }` (Some = variant 0), and Result is
## `enum { Ok(T), Err(E) }` (Ok = variant 0) in BOTH — so `?` MUST resolve the success discriminant by
## variant NAME, never assume variant 0. (Assuming 0 mis-tested a stdlib `Some(x)` as failure and
## propagated the whole enum verbatim, so a later `Option.Some(<expr>)` in the same fn was discarded.)
## Returns 0 when the type is unresolved or is neither Some- nor Ok-bearing — and the self-host source's
## Option is Some=0 / Result is Ok=0, so every `?` in src/ resolves to 0 and the self-build stays
## byte-identical / fixpoint-neutral.
##
## ONE copy (#683, criterion 2). It lived twice: `lower.al` (x86_64) and `wat_try_success_disc` in
## `wat.al`, 23 lines each, byte-identical apart from the function name. Identical text in two modules is
## not proof of one decision — the old x86 copy resolved `base_type_name` to `lower.al`'s own `CSpan`
## version while wasm's resolved to this module's `LSpan` one — so the copies were checked callee by
## callee, not by diff: both versions scan for `(` and return the span up to it, both carry `.s`/`.n`,
## and only those two fields are read here, so the two copies computed the same number by the same route.
## `enum_decl_of`, `fld_p`, `str_at` and `decl_at` all resolve to the same definitions from either side
## (`enum_decl_of` is defined HERE), which is why this module, not `lower.al`, is where it belongs: the
## wasm copy already reached every callee through it.
pub try_success_disc := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize, a : rt::Arena) -> i64 {
  ebn := base_type_name(src, s, n)
  di := enum_decl_of(decls, src, ebn.s, ebn.n)
  if di < 0 { return 0 }
  d := deref(decl_at(Decl, rt::vec_get(deref(decls), usize(di))))
  mut f := d.fields_head
  mut idx := 0
  mut res := 0
  loop {
    match f {
      Some(fq) => {
        fd := deref(fld_p(fq))
        nm := str_at((src + fd.ns), fd.nl)
        if nm == "Some" { res = idx }
        if nm == "Ok" { res = idx }
        idx += 1
        f = fd.next
      }
      None => { break }
    }
  }
  res
}

## The declaration `nm` of a kind in `[klo, khi]` (`DECL_KIND_*`) in the module the path head `qh` names
## where it is spelled at `s`, else -1. The head resolves scope by scope outwards (`qm_resolve`): in
## `geo::os`, `kinds::Er` is the alias `kinds` of `geo::os` if there is one, else the `Er` of its child
## `kinds`, else of `geo::kinds`, the package root last (Modules §3; Declarations §5, #2216). No cache.
qualified_decl_near := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, nm : LSpan, qh : LSpan, klo : u8, khi : u8) -> i64 {
  cnt := rt::vec_len(deref(decls))
  th := _fnv_name(src, nm.s, nm.n)
  jce := lni_hi(decls, cnt, th)
  ## The scope walk reads the module tree at every step, so it runs only when it can choose: with one
  ## candidate, declared in the module `qh` spells in full, every order of the scopes answers it.
  mut hits : usize = 0
  mut whole : i64 = -1
  mut jc := lni_lo(decls, cnt, th)
  while jc < jce {
    i := lni_at(decls, cnt, jc)
    jc = jc + 1
    d := deref(decl_get(decls, i))
    if d.kind >= klo and d.kind <= khi and streq(src, d.name_start, d.name_len, nm.s, nm.n) {
      hits += 1
      if type_module_eq(src, d.mod_start, d.mod_len, qh.s, qh.n) { whole = i64(i) }
    }
  }
  if hits == 0 or hits == 1 and whole >= 0 { return whole }
  nmod := type_naming_at(src, s)
  mut q := QualMod.Unbound
  match nmod {
    Some(m) => { q = qm_resolve(decls, src, m.s, m.l, qh, 0) }
    None => {}
  }
  mut ms : usize = 0
  mut ml : usize = 0
  mut path := false
  match q {
    QualMod::Module(a, b) => { ms = a; ml = b }
    QualMod::Text(a, b) => { ms = a; ml = b; path = true }
    QualMod::Unbound => { return 0 - 1 }
    QualMod::Unresolved => { return 0 - 1 }
  }
  jc = lni_lo(decls, cnt, th)
  while jc < jce {
    i := lni_at(decls, cnt, jc)
    jc = jc + 1
    d := deref(decl_get(decls, i))
    if d.kind >= klo and d.kind <= khi and streq(src, d.name_start, d.name_len, nm.s, nm.n) {
      if path and type_module_eq(src, d.mod_start, d.mod_len, ms, ml) { return i64(i) }
      if not path and qm_same_mod(src, d.mod_start, d.mod_len, ms, ml) { return i64(i) }
    }
  }
  0 - 1
}

## The program's own type or type alias that the name `[s, s+n)` means where it is written, when the base
## prelude declares a type of that name too; `None` when the prelude does not, or when nothing of the
## program's answers. A path means the module it names (Modules §2), a bare name the nearest declaration on
## the writer's chain (Modules §3); the prelude comes after both, whatever KIND of type either is. A resolver
## that looks for one kind would otherwise find no struct `Option` in `zed::Option` and take the prelude's
## enum. An alias of another module's type (`Option := zed::Option`) is followed to it.
pub own_over_prelude := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize) -> Option(usize) {
  own_over_prelude_in(decls, src, s, n, 0)
}
own_over_prelude_in := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize, depth : usize) -> Option(usize) {
  none := Option(usize).None
  if STDLIB_MODS_N == 0 or n == 0 or depth > 4 or ast::span_is_synthetic(s) { return none }
  cnt := rt::vec_len(deref(decls))
  nm := name_tail(src, s, n)
  th := _fnv_name(src, nm.s, nm.n)
  jce := lni_hi(decls, cnt, th)
  mut prelude_has := false
  mut hits : usize = 0
  mut jc := lni_lo(decls, cnt, th)
  while jc < jce {
    i := lni_at(decls, cnt, jc)
    jc += 1
    if not lni_skip(decls, cnt, i, th) {
      d := deref(decl_get(decls, i))
      if not d.is_fn and streq(src, d.name_start, d.name_len, nm.s, nm.n) {
        if module_is_prelude(src, d.mod_start, d.mod_len) { prelude_has = true } else { hits += 1 }
      }
    }
  }
  if not prelude_has or hits == 0 { return none }
  mut best : i64 = 0
  mut found : Option(usize) = none
  qh := type_path_head(src, s, n)
  if qh.n != 0 {
    mut qi := qualified_decl_near(decls, src, s, nm, qh, DECL_KIND_STRUCT, DECL_KIND_ENUM)
    if qi < 0 { qi = qualified_decl_near(decls, src, s, nm, qh, DECL_KIND_VALUE, DECL_KIND_VALUE) }
    if qi >= 0 { found = Option(usize).Some(usize(qi)) }
  } else {
    ## what the writing module itself binds the name to: `Option := zed::Option`, `(Option, …) := zed`
    mut bi := binding_type_idx(decls, src, nm.s, nm.n, usize(DECL_KIND_STRUCT))
    if bi < 0 { bi = binding_type_idx(decls, src, nm.s, nm.n, usize(DECL_KIND_ENUM)) }
    if bi >= 0 {
      bd := deref(decl_get(decls, usize(bi)))
      if module_is_prelude(src, bd.mod_start, bd.mod_len) { return none }
      return Option(usize).Some(usize(bi))
    }
    nmod := type_naming_at(src, s)
    jc = lni_lo(decls, cnt, th)
    while jc < jce {
      i := lni_at(decls, cnt, jc)
      jc += 1
      if not lni_skip(decls, cnt, i, th) {
        d := deref(decl_get(decls, i))
        if not d.is_fn and streq(src, d.name_start, d.name_len, nm.s, nm.n) {
          r := type_mod_rank_in(src, d.mod_start, d.mod_len, nmod)
          if r > best {
            best = r
            found = Option(usize).Some(i)
          }
        }
      }
    }
  }
  match found {
    Some(i) => {
      d := deref(decl_get(decls, i))
      if module_is_prelude(src, d.mod_start, d.mod_len) { return none }
      if d.kind == DECL_KIND_VALUE and d.arity == 0 {
        ## the alias's right-hand side: a plain name or path, or the head of a type application
        mut rs := d.ret_ts
        mut rl := d.ret_tl
        if rl == 0 and d.alias_tl != 0 {
          bh := base_type_name(src, d.alias_ts, d.alias_tl)
          rs = bh.s
          rl = bh.n
        }
        if rl != 0 {
          to : Option(usize) = own_over_prelude_in(decls, src, rs, rl, depth + 1)
          match to {
            Some(ti) => { return to }
            None => {}
          }
          ## a type the prelude has no name for, or the prelude's own under the program's name
          rq := type_path_head(src, rs, rl)
          if rq.n != 0 {
            ti := qualified_decl_near(decls, src, rs, name_tail(src, rs, rl), rq, DECL_KIND_STRUCT, DECL_KIND_ENUM)
            if ti < 0 { return none }
            td := deref(decl_get(decls, usize(ti)))
            if module_is_prelude(src, td.mod_start, td.mod_len) { return none }
            return Option(usize).Some(usize(ti))
          }
        }
      }
      return found
    }
    None => { return none }
  }
}

## Module-exact enum lookup for a qualified generic TYPE ARGUMENT. This is intentionally separate
## from the legacy tail-only `enum_decl_of`: changing every qualified annotation in the self-host
## tree is a broader namespace migration. The generic substitution path calls this helper only for
## the concrete argument span recovered by `typearg_at`, so `Result(usize, codec::Error)` keeps the
## declaration identity and layout of codec::Error even when another module declares `Error`.
pub qualified_enum_decl_of := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize) -> i64 {
  qh := type_path_head(src, s, n)
  if qh.n == 0 { return enum_decl_of(decls, src, s, n) }
  nm := name_tail(src, s, n)
  hi := qualified_decl_near(decls, src, s, nm, qh, DECL_KIND_ENUM, DECL_KIND_ENUM)
  if hi >= 0 { return hi }
  cnt := rt::vec_len(deref(decls))
  th := _fnv_name(src, nm.s, nm.n)
  je := lni_hi(decls, cnt, th)
  mut j := lni_lo(decls, cnt, th)
  while j < je {
    i := lni_at(decls, cnt, j)
    d := deref(decl_get(decls, i))
    if d.kind == 3 and streq(src, d.name_start, d.name_len, nm.s, nm.n)
       and type_module_eq(src, d.mod_start, d.mod_len, qh.s, qh.n) { return i64(i) }
    j += 1
  }
  ## Preserve the language's existing one-level renamed-module form (`ser::SerError`). Direct module
  ## identity above has priority; only an otherwise-unresolved short head is expanded once.
  ah := qualified_module_alias(decls, src, qh.s, qh.n)
  if ah.n != 0 {
    j = lni_lo(decls, cnt, th)
    while j < je {
      i := lni_at(decls, cnt, j)
      d := deref(decl_get(decls, i))
      if d.kind == 3 and streq(src, d.name_start, d.name_len, nm.s, nm.n)
         and type_module_eq(src, d.mod_start, d.mod_len, ah.s, ah.n) { return i64(i) }
      j += 1
    }
  }
  -1
}

## Check-side counterpart of the resolver above; cache-free so sema cannot seed an emit-time lookup
## cache before when-guard filtering. Struct/union declarations are admitted as known qualified type
## values too; this slice changes enum payload layout only, while unsupported consumers stay fail-loud.
pub qualified_type_name_known := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize) -> bool {
  qh := type_path_head(src, s, n)
  if qh.n == 0 { return type_name_known(decls, src, s, n) }
  qualified_type_decl(decls, src, s, n) >= 0
}

## The index of the struct/enum declaration a PATH-QUALIFIED type spelling (`ast::Expr`, or through a
## module alias `strbuf::StrBuf`) names, else -1; -1 as well for an unqualified spelling. One answer for
## `qualified_type_name_known` and for `sema::resolve_ty` (#697), which before this resolved every
## qualified annotation to nothing.
pub qualified_type_decl := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize) -> i64 {
  qh := type_path_head(src, s, n)
  if qh.n == 0 { return -1 }
  nm := name_tail(src, s, n)
  hi := qualified_decl_near(decls, src, s, nm, qh, DECL_KIND_STRUCT, DECL_KIND_ENUM)
  if hi >= 0 { return hi }
  cnt := rt::vec_len(deref(decls))
  th := _fnv_name(src, nm.s, nm.n)
  je := lni_hi(decls, cnt, th)
  mut j := lni_lo(decls, cnt, th)
  while j < je {
    i := lni_at(decls, cnt, j)
    d := deref(decl_get(decls, i))
    if (d.kind == 2 or d.kind == 3) and streq(src, d.name_start, d.name_len, nm.s, nm.n)
       and type_module_eq(src, d.mod_start, d.mod_len, qh.s, qh.n) { return i64(i) }
    j += 1
  }
  ah := qualified_module_alias(decls, src, qh.s, qh.n)
  if ah.n != 0 {
    j = lni_lo(decls, cnt, th)
    while j < je {
      i := lni_at(decls, cnt, j)
      d := deref(decl_get(decls, i))
      if (d.kind == 2 or d.kind == 3) and streq(src, d.name_start, d.name_len, nm.s, nm.n)
         and type_module_eq(src, d.mod_start, d.mod_len, ah.s, ah.n) { return i64(i) }
      j += 1
    }
  }
  -1
}

## RAW UNION discrimination (spec Types §6.3). A `union { m(T), … }` parses into the SAME kind-3
## variant-shaped decl as an `enum` (parser: no new AST kind), so `enum_decl_of` resolves BOTH. This
## SOURCE-SCANS the decl's own `:= union` prefix to tell a union from an enum — AST-neutral, exactly the
## `is_packed`/`enum_repr_ty` discipline (the parser recorded no flag; the keyword text stays in `src`,
## so the lower recovers it here → no `Decl` field grows and the fixpoint holds). Scans from the resolved
## DECL name so a USE anywhere (`u.m`, `size(U)`, a slot's stored type span) classifies correctly. FALSE
## for every enum/struct/unresolved type → the whole existing corpus is byte-identical (fixpoint-neutral).
pub is_union_decl := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize) -> bool {
  di := enum_decl_of(decls, src, s, n)
  if di < 0 { return false }
  d := deref(decl_at(Decl, rt::vec_get(deref(decls), usize(di))))
  mut p := d.name_start + d.name_len
  while str_at((src + p), 1) == " " or str_at((src + p), 1) == "\n" or str_at((src + p), 1) == "\t" or str_at((src + p), 1) == "\r" { p = p + 1 }
  if str_at((src + p), 2) != ":=" { return false }
  p = p + 2
  while str_at((src + p), 1) == " " or str_at((src + p), 1) == "\n" or str_at((src + p), 1) == "\t" or str_at((src + p), 1) == "\r" { p = p + 1 }
  ## skip an optional value-position prefix attribute (`@owning`/`@packed`) — not v1 for a union, but
  ## harmless to tolerate; the `union` keyword must follow. src/+lib declare none → dormant.
  if str_at((src + p), 6) != "union " and str_at((src + p), 6) != "union{" and str_at((src + p), 6) != "union\n" and str_at((src + p), 6) != "union\t" { return false }
  true
}

## A raw union member's PAYLOAD TYPE span — its variant's single payload type (`m(T)` → `T`). A union
## member's type IS its variant's single payload type (§6.3; multi-payload is additive). `{0,0}` if the
## type is not a union or `m` is not a member. Reused by `field_word_offset`/`field_type_span` so a read
## `u.m` types + sizes as `T`. (A nullary/payloadless member → `{0,0}` → treated as unknown; §6.3's core
## is single-payload members.)
pub union_member_ty := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize, fs : usize, fl : usize) -> LSpan {
  di := enum_decl_of(decls, src, s, n)
  if di < 0 { return LSpan(s = 0, n = 0) }
  d := deref(decl_at(Decl, rt::vec_get(deref(decls), usize(di))))
  mut f := d.fields_head
  mut rs := 0
  mut rn := 0
  loop {
    match f {
      Some(fq) => {
        fd := deref(fld_p(fq))
        if streq(src, fd.ns, fd.nl, fs, fl) { rs = fd.ts; rn = fd.tl }
        f = fd.next
      }
      None => { break }
    }
  }
  LSpan(s = rs, n = rn)
}

## The word SIZE of a raw union (spec Types §6.3): the MAX member payload word count (members overlap at
## offset 0, so size = the widest member, with NO discriminant word — contrast an enum's `1 + max_arity`).
## `enum_max_arity` already computes the max payload words over the variants (scalar/str/struct/enum
## payloads sized truly); a union drops the `+1`. Floored at 1 (a union always occupies ≥ one word).
pub union_words := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize, a : rt::Arena) -> usize {
  mx := enum_max_arity(decls, src, s, n, a)
  if mx < 1 { return 1 }
  mx
}

## §8 `@repr(T)` — the enum-tag representation lever (spec Types §8). An enum declared
## `Name := @repr(T) enum {…}` pins its discriminant (tag) to the integer type `T` (`uN`/`iN`/`bitsN`),
## overriding the §6.2 word-sized default. This SOURCE-SCANS the enum decl's own `:= @repr(<T>) enum`
## prefix and returns T's span — AST-neutral, exactly the `is_packed` discipline (the parser consumes+
## discards the marker; the lower recovers it here, so no `Decl` field grows and the fixpoint holds).
## `{0,0}` when the enum carries no `@repr` (so the whole no-`@repr` corpus keeps the word-sized tag
## BYTE-IDENTICALLY → fixpoint-neutral). Scans from the resolved DECL name so a use anywhere resolves it.
pub enum_repr_ty := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize) -> LSpan {
  di := enum_decl_of(decls, src, s, n)
  if di < 0 { return LSpan(s = 0, n = 0) }
  d := deref(decl_at(Decl, rt::vec_get(deref(decls), usize(di))))
  ## the DECLARATION-PREFIX spelling `@repr(u8) E := enum {…}` — same declaration, same tag type
  ## (Declarations §2.3); it used to be consumed and dropped, so the tag silently stayed word-wide
  ## and the §8 representability check never ran on it.
  pfr := _attr_arg_token(src, _decl_prefix_attr(src, d.name_start, "repr"))
  if pfr.n != 0 { return pfr }
  mut p := d.name_start + d.name_len
  while str_at((src + p), 1) == " " or str_at((src + p), 1) == "\n" or str_at((src + p), 1) == "\t" or str_at((src + p), 1) == "\r" { p = p + 1 }
  if str_at((src + p), 2) != ":=" { return LSpan(s = 0, n = 0) }
  p = p + 2
  while str_at((src + p), 1) == " " or str_at((src + p), 1) == "\n" or str_at((src + p), 1) == "\t" or str_at((src + p), 1) == "\r" { p = p + 1 }
  if str_at((src + p), 5) != "@repr" { return LSpan(s = 0, n = 0) }
  p = p + 5
  while str_at((src + p), 1) == " " or str_at((src + p), 1) == "\n" or str_at((src + p), 1) == "\t" or str_at((src + p), 1) == "\r" { p = p + 1 }
  if str_at((src + p), 1) != "(" { return LSpan(s = 0, n = 0) }
  p = p + 1
  while str_at((src + p), 1) == " " { p = p + 1 }
  ts := p
  while str_at((src + p), 1) != ")" and str_at((src + p), 1) != " " and str_at((src + p), 1) != "\n" and p < (ts + 64) { p = p + 1 }
  LSpan(s = ts, n = p - ts)
}

## The keyword that makes the declaration named `[ns, ns+nl)` a type, through a generic's `fn(…) -> type {`.
## `None` when an attribute that may change the layout (Types §8) stands before the name or the keyword, or
## the text up to the keyword is not plain: a comment, or no such keyword.
pub TypeKw := enum { TkStruct, TkEnum, TkUnion }
pub plain_type_kw := fn(src : ptr(u8), ns : usize, nl : usize) -> Option(TypeKw) {
  none := Option(TypeKw).None
  if _decl_prefix_attr(src, ns, "align").s != 0 or _decl_prefix_attr(src, ns, "packed").s != 0 { return none }
  if _decl_prefix_attr(src, ns, "repr").s != 0 or _decl_prefix_attr(src, ns, "niche").s != 0 { return none }
  end := ast::src_extent()
  mut p := ns + nl
  while p < end {
    c := str_at((src + p), 1)
    if c == "#" or c == ";" { return none }
    mut w : usize = 0
    at := p
    if c == "@" { p = p + 1 }
    while p + w < end and ll_ident_byte(src, p + w) { w = w + 1 }
    word := str_at((src + p), w)
    if c == "@" and word != "owning" { return none }
    if c != "@" and word == "struct" { return Option(TypeKw).Some(TypeKw.TkStruct) }
    if c != "@" and word == "enum" { return Option(TypeKw).Some(TypeKw.TkEnum) }
    if c != "@" and word == "union" { return Option(TypeKw).Some(TypeKw.TkUnion) }
    p = p + w
    if p == at { p = p + 1 }
  }
  none
}
## Does the variant named `[ns, ns+nl)` pin its discriminant (`V(T) = N`, Types §6.2)?
pub variant_is_pinned := fn(src : ptr(u8), ns : usize, nl : usize) -> bool {
  po : Option(u64) = variant_pin(src, ns, nl)
  match po { Some(v) => { true }; None => { false } }
}
## The length of `[E; N]` when `N` is written as decimal digits and nothing else; `arr_type_lit_len` reads
## the leading digits of `4 * 2` as 4.
pub array_len_exact := fn(src : ptr(u8), s : usize, n : usize) -> Option(usize) {
  l := targ_arr_len(src, s, n)
  if l.n == 0 or l.n > 15 { return Option(usize).None }
  b := bytes(str_at((src + l.s), l.n))
  mut v : usize = 0
  mut i : usize = 0
  while i < l.n {
    d := b[i]
    if d < 48 or d > 57 { return Option(usize).None }
    v = v * 10 + usize(d - 48)
    i = i + 1
  }
  Option(usize).Some(v)
}
## A field's type as spelled: the parser records `Slice(T)` by its head, and this extends a head across the
## balanced `( … )` after it on the line. Any other span comes back unchanged.
pub applied_type_span := fn(src : ptr(u8), ts : usize, tl : usize) -> LSpan {
  same := LSpan(s = ts, n = tl)
  end := ast::src_extent()
  if tl == 0 or ts + tl > end or not ll_ident_byte(src, ts + tl - 1) { return same }
  mut p := ts + tl
  while p < end and str_at((src + p), 1) == " " { p = p + 1 }
  if p >= end or str_at((src + p), 1) != "(" { return same }
  mut depth : usize = 0
  while p < end {
    c := str_at((src + p), 1)
    if c == "(" { depth = depth + 1 }
    if c == ")" {
      depth = depth - 1
      if depth == 0 { return LSpan(s = ts, n = p + 1 - ts) }
    }
    p = p + 1
  }
  same
}

## Classify a `@repr(T)` tag type `[ts, ts+tl)` for the match-dispatch LOAD width (spec §8: "the tag
## is emitted as T's width … each discriminant encoded in T"). Returns a small code:
##   0 = word (`u64`/`i64`/`usize`/`bits64`/unknown) — load `movq` (the default, byte-identical);
##   1 = i8 (movsbl)   2 = u8 (movzbl)   3 = i16 (movswl)  4 = u16 (movzwl)
##   5 = i32 (movslq)  6 = u32 (movl)
## Widths < a word sign/zero-extend on load per T's signedness; ≥64-bit types are word-sized (code 0).
pub repr_tag_code := fn(src : ptr(u8), ts : usize, tl : usize) -> usize {
  if tl == 0 { return 0 }
  t := str_at((src + ts), tl)
  if t == "i8" { return 1 }
  if t == "u8" { return 2 }
  if t == "i16" { return 3 }
  if t == "u16" { return 4 }
  if t == "i32" { return 5 }
  if t == "u32" { return 6 }
  0
}

## Is `[ts, ts+tl)` a valid `@repr(T)` tag type — an integer type `uN`/`iN`/`usize` or a `bitsN`
## brand (spec §8: "T is an integer type")? A non-integer T (`bool`/`char`/`f32`/`f64`/`str`/a
## struct/enum) is rejected by the build-time representability check. Accepts the native + narrow
## widths the model knows; a `bitsN` brand name (`bits8`…`bits64`) also passes.
pub repr_ty_is_integer := fn(src : ptr(u8), ts : usize, tl : usize) -> bool {
  if tl == 0 { return false }
  t := str_at((src + ts), tl)
  if t == "u8" or t == "i8" or t == "u16" or t == "i16" or t == "u32" or t == "i32" { return true }
  if t == "u64" or t == "i64" or t == "usize" { return true }
  if t == "bits8" or t == "bits16" or t == "bits32" or t == "bits64" { return true }
  false
}

## The largest discriminant a `@repr(T)` tag type `[ts, ts+tl)` represents (spec §8). A discriminant is
## never negative (Grammar §3.3), so a signed `T` holds up to its own maximum. An empty span (no `@repr`)
## answers the widest tag, 2^64-1.
pub repr_ty_max := fn(src : ptr(u8), ts : usize, tl : usize) -> u64 {
  if tl == 0 { return 18446744073709551615 }
  t := str_at((src + ts), tl)
  if t == "i8" { return 127 }
  if t == "u8" or t == "bits8" { return 255 }
  if t == "i16" { return 32767 }
  if t == "u16" or t == "bits16" { return 65535 }
  if t == "i32" { return 2147483647 }
  if t == "u32" or t == "bits32" { return 4294967295 }
  if t == "i64" { return 9223372036854775807 }
  18446744073709551615
}

## The max payload WORD count over an enum's variants — the number of payload words in the enum's
## fixed layout (size = (1 + max_words) * 8 bytes). A variant with N>1 payload fields is sized N
## (each field word-sized — the parser only captures the FIRST payload type span, so a multi-field
## variant is assumed scalar-fielded, as `Bin(u8, usize, usize)` = 3). A SINGLE-payload variant is
## sized by its payload's TRUE word count: a STRUCT payload → `struct_words` (`Ok(Ty)`, Ty=3 words),
## an ENUM payload → `1 + enum_max_arity` recursively (`Err(CheckErr)`, CheckErr=3). This fixes the
## former field-COUNT sizing that truncated a multi-word aggregate payload to one word (crashing
## `check`/sema when the truncated `Ty` was passed by-reference). Recursion terminates: a
## self-referential enum recurses only through `ptr(E)` (a 1-word pointer, not a struct/enum decl
## match), never inline. Changes the layout of `src/`'s own aggregate-payload enums, so the frozen
## seed is rebuilt in lockstep (bumped `seed/VERSION`).
pub enum_max_arity := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize, a : rt::Arena) -> usize {
  di := enum_decl_of(decls, src, s, n)
  if di < 0 { return 0 }
  d := deref(decl_at(Decl, rt::vec_get(deref(decls), usize(di))))
  mut f := d.fields_head
  mut mx : usize = 0
  loop {
    match f {
      Some(fq) => {
        fd := deref(fld_p(fq))
        mut pw := fd.arity
        if fd.arity == 1 {
          if struct_decl_of(decls, src, fd.ts, fd.tl) >= 0 {
            pw = struct_words(decls, src, fd.ts, fd.tl, a)
          } else if enum_decl_of(decls, src, fd.ts, fd.tl) >= 0 {
            pw = 1 + enum_inst_words(decls, src, fd.ts, fd.tl, a)
          } else if str_at((src + fd.ts), fd.tl) == "str" {
            pw = 2                                   ## a `str` payload is a 2-word {ptr, len}
          }
        }
        if pw > mx { mx = pw }
        f = fd.next
      }
      None => { break }
    }
  }
  mx
}

## The same payload-width fold when the caller has ALREADY resolved the enum declaration identity.
## This avoids throwing a qualified generic argument back through the legacy tail-only name lookup:
## `codec::Error` must keep `codec`'s declaration even when another module also declares `Error`.
## Payload members retain the established resolver here; widening nested/alias forms is explicitly
## outside this slice.
enum_max_arity_of_decl := fn(decls : ptr(rt::Vec), src : ptr(u8), di : usize, a : rt::Arena) -> usize {
  d := deref(decl_at(Decl, rt::vec_get(deref(decls), di)))
  mut f := d.fields_head
  mut mx : usize = 0
  loop {
    match f {
      Some(fq) => {
        fd := deref(fld_p(fq))
        mut pw := fd.arity
        if fd.arity == 1 {
          if struct_decl_of(decls, src, fd.ts, fd.tl) >= 0 {
            pw = struct_words(decls, src, fd.ts, fd.tl, a)
          } else if enum_decl_of(decls, src, fd.ts, fd.tl) >= 0 {
            pw = 1 + enum_inst_words(decls, src, fd.ts, fd.tl, a)
          } else if str_at((src + fd.ts), fd.tl) == "str" {
            pw = 2
          }
        }
        if pw > mx { mx = pw }
        f = fd.next
      }
      None => { break }
    }
  }
  mx
}

## #852 — the declared type of payload component `k` (0-based) of variant `[vs, vs+vn)` of the enum whose
## head span is `[es, es+en)`, when it is a NICHE-FOLDED `Option(ptr(T))`, else 0/0. A folded component is
## ONE payload word, so a construction stores its one folded word (not a two-word enum) and a match
## binding over it is typed as the folded Option (`match q { Some(r) => … }` inside the arm).
pub payload_folded_ty := fn(decls : ptr(rt::Vec), src : ptr(u8), es : usize, en : usize, vs : usize, vn : usize, k : usize, a : rt::Arena) -> LSpan {
  z := LSpan(s = 0, n = 0)
  if k == 0 {
    pt := variant_payload_type(decls, src, es, en, vs, vn, a)
    if is_niche_folded(src, pt.s, pt.n) { return pt }
  }
  tup := variant_payload_span(decls, src, es, en, vs, vn, a)
  if tup.n == 0 or str_at((src + tup.s), 1) != "(" { return z }
  ct := typearg_at(src, tup.s, 0, k)
  if is_niche_folded(src, ct.s, ct.n) { return ct }
  ## A component may be the enum's own type parameter (`A(u64, T)`): its argument decides.
  hd := base_type_name(src, es, en)
  di := enum_decl_of(decls, src, hd.s, hd.n)
  if di < 0 or ct.n == 0 { return z }
  pos := param_pos(decls, usize(di), src, ct.s, ct.n, a)
  if pos < 0 { return z }
  ta := typearg_at(src, hd.s, hd.n, usize(pos))
  if is_niche_folded(src, ta.s, ta.n) { return ta }
  z
}

## The word size of a bare TYPE-name span `[s, s+n)`: a struct → its `struct_words`, an enum →
## `1 + enum_max_arity` (disc + widest payload), else a scalar/pointer/unresolved → 1. The leaf
## sizer used by `enum_inst_words` when a generic variant's payload is a concrete type-arg.
pub agg_words := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize, a : rt::Arena) -> usize {
  ## A generic struct INSTANCE (`Slice(u8)`, `Pair(T)`, …) carries type arguments in the
  ## source span, while decl lookup is by its base head. Looking up the full span directly
  ## misclassified the instance as a scalar, so `Option(Slice(u8))` reserved one payload
  ## word even though the view is `{ptr,len}`. Keep the full span for `struct_words`, which
  ## substitutes the instance arguments after the base lookup.
  sbn := base_type_name(src, s, n)
  if struct_decl_of(decls, src, sbn.s, sbn.n) >= 0 { return struct_words(decls, src, s, n, a) }
  ## STRIP any `(…)` type-args for the enum-decl lookup (a nested type-arg `Option(u64)` streqs the
  ## WHOLE name and would miss the `Option` decl), but size the INSTANCE (`enum_inst_words`, full
  ## span) so a substituted aggregate payload is counted — not `enum_max_arity` (the param-generic
  ## sizer). Mutual recursion agg_words↔enum_inst_words terminates for non-recursive types.
  ## #852 — a niche-folded `Option(ptr(T))` is one word in every position, a payload included.
  if is_niche_folded(src, s, n) { return 1 }
  ebn := base_type_name(src, s, n)
  if qualified_enum_decl_of(decls, src, ebn.s, ebn.n) >= 0 { return 1 + enum_inst_words(decls, src, s, n, a) }
  if str_at((src + s), n) == "str" { return 2 }   ## a `str` value is a 2-word {ptr, len}
  1
}

## Is `name` a builtin scalar type a conversion `name(x)` can name (`lower::conv_kind`)? `bool` and `char` have
## no conversion: `char(x)` calls a function of that name.
pub scalar_type_name := fn(name : str) -> bool {
  name == "u8" or name == "u16" or name == "u32" or name == "u64" or name == "usize" or name == "i8" or name == "i16"
    or name == "i32" or name == "i64" or name == "isize" or name == "f32" or name == "f64"
}
## The `idx`-th (0-based) TOP-LEVEL type-argument span of a generic-type reference whose HEAD name
## span is `[hs, hs+hn)` — read by RE-PARSING the source text immediately after the head. A generic
## instance `Result(Ty, CheckErr)` keeps the head span `Result` (6 bytes); the `(Ty, CheckErr)` list
## is intact in `src` right after it (the parser did not fold the args into the span). So this reads
## `src[hs+hn]`: if `(`, it scans comma-separated args at paren depth 0 (a nested `G(A,B)` arg stays
## one top-level arg), trims surrounding spaces, and returns the `idx`-th. `{0,0}` if absent. This
## lets the lower recover an instantiation's type-args without new AST fields (Decl/SlotEntry growth).
##
## Such a scalar takes no type arguments, so the `( … )` after one is the operand of a conversion:
## the type of `u64(x)` is spelled by the callee name of that very call (#2418).
pub typearg_at := fn(src : ptr(u8), hs : usize, hn : usize, idx : usize) -> LSpan {
  if hn != 0 and scalar_type_name(str_at((src + hs), hn)) { return LSpan(s = 0, n = 0) }
  ## `hs` may be a REBASED handle for a comptime-synthesized generic head, so every `src + off` here is
  ## POINTER arithmetic — route through `rt::addr` (I11 / CG-8), not a checked integer `+`.
  mut p := (hs + hn)
  if str_at((src + p), 1) != "(" { return LSpan(s = 0, n = 0) }
  p += 1
  mut depth := 0
  mut ai : usize = 0
  mut start := p
  ## accumulate the result span as SCALARS (`rs`/`rn`), NOT a `mut res : LSpan` reassigned inside
  ## the loop — a struct-local reassigned in a loop is a known lean-lower miscompile (the P1a `Token`
  ## landmine: the write silently doesn't take), which made a ≥2-char type-arg span read back wrong
  ## and mis-bound the match payload as a scalar (the check/sema crash). Build the `LSpan` at return.
  mut rs := 0
  mut rn := 0
  mut go := true
  while go {
    c := str_at((src + p), 1)
    mut boundary := false
    mut ended := false
    if c == "(" { depth = depth + 1 }
    else if c == ")" {
      if depth == 0 { boundary = true; ended = true } else { depth = depth - 1 }
    } else if c == "," and depth == 0 { boundary = true }
    if boundary {
      if ai == idx {
        ## trim leading + trailing spaces of [start, p)
        mut ts := start
        while ts < p and str_at((src + ts), 1) == " " { ts = ts + 1 }
        mut te := p
        while te > ts and str_at((src + te - 1), 1) == " " { te = te - 1 }
        rs = ts
        rn = te - ts
        go = false
      }
      ai += 1
      start = p + 1
    }
    if ended { go = false }
    p += 1
  }
  LSpan(s = rs, n = rn)
}

## Find the position (0-based) of the type-PARAMETER named `[ts, ts+tl)` in the generic decl at
## index `di`'s `params_head` (a desugared `Result := fn(T,E)->type{…}` keeps its params `[T,E]`),
## so a variant payload of type `T` maps to instantiation type-arg 0. -1 if the name is not a param
## (a concrete payload type). Walks the `Param` list comparing each param's NAME span.
pub param_pos := fn(decls : ptr(rt::Vec), di : usize, src : ptr(u8), ts : usize, tl : usize, a : rt::Arena) -> i64 {
  d := deref(decl_at(Decl, rt::vec_get(deref(decls), di)))
  mut p := d.params_head
  mut i := 0
  mut res := -1
  loop {
    match p {
      Some(pq) => {
        pm := deref(param_p(pq))
        if streq(src, pm.ns, pm.nl, ts, tl) { res = i }
        i += 1
        p = pm.next
      }
      None => { break }
    }
  }
  res
}

## The BASE type-NAME span of a possibly-parenthesized type reference `[s, s+n)` — the head up to
## the FIRST top-level `(` (a generic-instance `Pair(u64)` → `Pair`; `Box(Pair(u64))` → `Box`; a
## bare `u64` unchanged). The stripped head STILL points at the same source offset, so `typearg_at`
## on it re-reads the `(…)` type-args that follow in `src` (the proven bare-span recovery). Used so
## a generic-instance type-arg resolves to its base decl WITHOUT a global strip in `struct_decl_of`.
pub base_type_name := fn(src : ptr(u8), s : usize, n : usize) -> LSpan {
  mut i : usize = 0
  while i < n {
    if str_at(((src + s) + i), 1) == "(" { return LSpan(s = s, n = i) }
    i += 1
  }
  LSpan(s = s, n = n)
}

## ───────────────────────── the identity of a generic instance's type argument ─────────────────────────
##
## #1808, #1810 — Comptime §3.2 gives each distinct comptime-argument set its own instance and §3.4 makes
## identical ones share one. Mono keyed an instance on the type argument's TEXT, which is wrong both
## ways: `Node` written in the root and `Node` written in module `m` are two types under one text (one
## instance, one label `m__at__Node`, and the root's struct read with `m`'s layout: a wrong value), and
## `ptr(u64)` and `ptr( u64 )` are one type under two texts (two definitions of one label). The answer
## below is the type's identity: a named struct, enum or union is its DECLARATION, resolved from the
## module whose text spells it (`type_naming_at`, #1734); everything else is its text with insignificant
## blanks dropped; type arguments, tuple components and an array's element compare by the same rule.
## `lower::add_inst` dedups with `targ_same`, and `lower::emit_type_arg_tag` spells the declaring module
## of each declaration `targ_decl` answers, so two arguments are one instance exactly when they have one
## label.

## `[s, s+n)` without its leading and trailing blanks.
pub targ_trim := fn(src : ptr(u8), s : usize, n : usize) -> LSpan {
  mut b := s
  mut e := s + n
  while b < e and type_text_blank(src, b) { b = b + 1 }
  while e > b and type_text_blank(src, e - 1) { e = e - 1 }
  LSpan(s = b, n = e - b)
}

## Whether `[s, s+n)` (trimmed) is `mut T`, the argument text of a `ptr(mut T)`.
pub targ_is_mut := fn(src : ptr(u8), s : usize, n : usize) -> bool {
  n > 4 and str_at((src + s), 3) == "mut" and type_text_blank(src, s + 3)
}

## Whether offset `s` lies in a module's text in the published file table (`spelling_module_at`).
pub spelled_in_file := fn(src : ptr(u8), s : usize) -> bool {
  sm := spelling_module_at(src, s)
  match sm {
    Some(m) => { return true }
    None => { return false }
  }
}

## The last path segment of `[s, s+n)`: `a::b::T` → `T`.
targ_tail := fn(src : ptr(u8), s : usize, n : usize) -> LSpan {
  mut t : usize = 0
  mut i : usize = 0
  while i + 1 < n {
    if str_at((src + s + i), 2) == "::" {
      t = i + 2
      i = i + 2
    } else {
      i = i + 1
    }
  }
  LSpan(s = s + t, n = n - t)
}

## The struct, enum, union or brand declaration the type head `[s, s+n)` NAMES, or the alias declaration
## whose right-hand side is not followed, else -1. The declaration must carry the head's own name, so an
## alias `targ_alias_rhs` follows answers -1 here: it is followed to what it names BEFORE this is asked
## (`targ_unalias`, Declarations §1.3), not merged into one declaration by it.
## A head in a module's text resolves from that module. A SYNTHESIZED head (a type text the compiler built
## by substitution, such as the inferred type of `y := vec::new(Pair, …)`, or a type argument inside an
## instance) names no module, so it resolves by name alone (`targ_decl_by_name`): without that, one type
## had two labels, the module-spelled one at the instance's definition and the text one at such a call
## (`alloc__vec__free__Pair` called, `…__free__<root>__Pair` defined: a link failure).
pub targ_decl := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize) -> i64 {
  if n == 0 { return 0 - 1 }
  if not spelled_in_file(src, s) { return targ_decl_by_name(decls, src, s, n) }
  di := targ_decl_named(decls, src, s, n)
  ## Asked only when a declaration answers, so a name that names none pays no scan (`targ_is_tparam`).
  if di >= 0 and targ_is_tparam(decls, src, s, n) { return 0 - 1 }
  di
}

## `targ_decl`'s answer for a head spelled in a module's text, before a type parameter shadows it.
targ_decl_named := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize) -> i64 {
  tl := targ_tail(src, s, n)
  si := struct_decl_of(decls, src, s, n)
  if si >= 0 {
    sd := deref(decl_get(decls, usize(si)))
    if streq(src, sd.name_start, sd.name_len, tl.s, tl.n) { return si }
  }
  ei := qualified_enum_decl_of(decls, src, s, n)
  if ei >= 0 {
    ed := deref(decl_get(decls, usize(ei)))
    if streq(src, ed.name_start, ed.name_len, tl.s, tl.n) { return ei }
  }
  ## A brand is its own nominal type (Types §4.1, §5.4): `Id := brand(Node)` in the root and in `m` are
  ## two types, whatever they brand, so the brand's declaration is the identity.
  ## An alias whose right-hand side `targ_alias_rhs` does not follow (a tuple `(Node, u64)`, an array
  ## `[Node; 2]`, a type function whose declaration this program does not load) is identified by its own
  ## declaration too, never by its text: `P` in the root and `P` in `m` are two declarations that may name
  ## two types, and one instance for both is a wrong layout (#1808). An alias that does name the same type
  ## as another spelling then gets one more instance than §3.4 asks for, which costs code, not a value.
  ki := targ_kind0_decl(decls, src, s, n)
  if ki >= 0 {
    kd := deref(decl_get(decls, usize(ki)))
    if kd.arity == 1 { return ki }
    fw := targ_alias_rhs(decls, src, s, n)
    if fw.s == s and fw.n == n { return ki }
  }
  0 - 1
}

## Whether the bare name `[s, s+n)` is a type parameter (`T : type`) of the declaration it is spelled in
## (the one with the greatest `name_start` not after `s`). A parameter shadows a module-level declaration
## of its name within that declaration (Declarations §6.1), so it is not resolved to one: `T` in
## `inner(T, h)` within `outer := fn(T : type, …)` beside a module-level `T := u8` is `outer`'s parameter,
## which the instance's substitution replaces. Resolved as the alias, `inner` was registered at `u8`, the
## call named `…__inner__u64`, and the link failed (#1808). One scan of the declarations finds the
## enclosing one; the callers ask only when a module-level declaration of the name answers.
targ_is_tparam := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize) -> bool {
  tl := targ_tail(src, s, n)
  if tl.s != s or n == 0 { return false }
  cnt := rt::vec_len(deref(decls))
  mut enc : Option(usize) = Option.None
  mut lo : usize = 0
  mut i : usize = 0
  while i < cnt {
    d := deref(decl_get(decls, i))
    if d.name_start <= s and d.name_start >= lo {
      enc = Option(usize).Some(i)
      lo = d.name_start
    }
    i += 1
  }
  mut pq : Option(ptr(mut Param)) = Option.None
  match enc {
    Some(ei) => {
      ed := deref(decl_get(decls, ei))
      pq = ed.params_head
    }
    None => { return false }
  }
  loop {
    match pq {
      Some(pqq) => {
        pm := deref(param_p(pqq))
        if str_at((src + pm.ts), pm.tl) == "type" and streq(src, pm.ns, pm.nl, s, n) { return true }
        pq = pm.next
      }
      None => { break }
    }
  }
  false
}

## The best-ranked (Modules §3) value declaration (kind 0) named by the head `[s, s+n)`, from the module
## that spells it, else -1. Its right-hand side may be recorded as a path in `ret_ts/ret_tl`
## (`A := m::Node`, arity 0; `Id := brand(U)`, arity 1), as a one-token or call-shaped right-hand side in
## `alias_ts/alias_tl` (`A := Node`, `u128 := uint(128)`, `P := m::Box(u8)`), or not at all. Every
## same-named declaration competes, recorded or not: a module's own `P` must answer for `P` spelled
## there even when only another module's `P` has a recorded right-hand side (#1808). Ranked as
## `brand_underlying`, but only a declaration the spelling module can name competes (`kind0_visible`):
## `pub u64 := u8` in a sibling module `z` is not `m`'s `u64` (Modules §3), so `rd(u64, h)` written in
## `m` is the prelude's `u64`, not an instance at `u8` (#1808, a one-byte read).
## A QUALIFIED head first resolves its qualifier to the module it names (`qm_resolve`); the declaration is
## then that module's own. Only a qualifier no scope binds is ranked by its text (`targ_cand_rank`), and
## only with no spelling module at all is a module alias found by name alone (`qualified_module_alias`).
targ_kind0_decl := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize) -> i64 {
  kqh := type_path_head(src, s, n)
  if kqh.n != 0 {
    nmod := type_naming_at(src, s)
    match nmod {
      Some(m) => {
        qm := qm_resolve(decls, src, m.s, m.l, kqh, 0)
        match qm {
          QualMod::Module(ms, ml) => { return targ_kind0_at(decls, src, s, n, ms, ml) }
          QualMod::Text(ts, tn) => { return targ_kind0_in(decls, src, s, n, LSpan(s = ts, n = tn)) }
          QualMod::Unbound => { return targ_kind0_in(decls, src, s, n, kqh) }
          QualMod::Unresolved => { return 0 - 1 }
        }
      }
      None => {}
    }
  }
  ki := targ_kind0_in(decls, src, s, n, kqh)
  if ki >= 0 or kqh.n == 0 { return ki }
  ## A qualifier that is a module alias (`ser := std::serialize`, then `ser::T`) names the module it binds.
  ah := qualified_module_alias(decls, src, kqh.s, kqh.n)
  if ah.n == 0 { return ki }
  targ_kind0_in(decls, src, s, n, ah)
}

## The value declaration named by the head's last segment in the module `[ms, ms+ml)` itself, else -1.
targ_kind0_at := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize, ms : usize, ml : usize) -> i64 {
  nm := targ_tail(src, s, n)
  di := qm_decl_in(decls, src, ms, ml, nm)
  match di {
    Some(i) => { return i64(i) }
    None => { return 0 - 1 }
  }
}

## ---------------------------------------------------------------------------------------------
## #1808 — the module a QUALIFIED type head's qualifier names. Its first segment resolves the way a bare
## name resolves (Declarations §5, §6.1; Modules §3): scope by scope, from the spelling module up through
## its ancestors to the package root, and the FIRST scope that binds the name wins. A scope binds a name
## by a declaration of that name (a module alias `k := z` or `k := zz::a`, Modules §4.1) or by a child
## module of that name (Modules §5 counts both as naming the scope, and both at once is a clash). An
## alias's right-hand side is the declaring scope's text, so it resolves from that scope (Declarations
## §1.3). The remaining segments then navigate down (Modules §2, §4.2). Before this, the qualifier was
## ranked as a module path first and the spelling module's own binding was asked only when no module
## matched at all: `k := z` in `m` lost to the root's child `k`, or to any module whose last segment is
## `k` (`type_mod_head_matches`' leniency), and `rd(k::C, h)` was registered at that module's `C`.
##   Module(s, l)  the module identity span the qualifier names
##   Text(s, n)    an alias whose right-hand side no scope binds (a library path): ranked by that text
##   Unbound       no scope binds the first segment: the qualifier is ranked by its own text
##   Unresolved    a scope binds it, but the path names no module: no declaration answers
QualMod := enum { Module(usize, usize), Text(usize, usize), Unbound, Unresolved }

## Whether the module span `[ms, ms+ml)` is the anonymous package root (`type_anc_rank_from`'s test).
qm_is_root := fn(ms : usize, ml : usize) -> bool { ms == TRM_RS and ml == TRM_RL }

## Whether the declaration module `[ds, ds+dl)` is the module `[ms, ms+ml)`. With a published module tree the
## two identities must be the same PATH, not only the same text (`qm_same_path`): `p_/q.al` and the directory
## `p/_q/` both spell `p___q`, and `p::_q` does not declare what `p_::q` declares (Modules §1, §6.6, #1808).
qm_same_mod := fn(src : ptr(u8), ds : usize, dl : usize, ms : usize, ml : usize) -> bool {
  if qm_is_root(ms, ml) { return qm_is_root(ds, dl) }
  if qm_is_root(ds, dl) { return false }
  if dl != ml { return false }
  t := qm_tree(src)
  match t {
    Some(tr) => { return qm_same_path(src, tr.sv, ds, ms, ml) }
    None => { return type_module_eq(src, ds, dl, ms, ml) }
  }
}

## Whether the identity spans `[as_, as_+l)` and `[bs, bs+l)` name the same module path: equal text, and a
## path separator at the same offset of each. A separator is a `__` the tree records (`TSM_SEP`) or a `::`
## (an inline module's, or a qualifier's); any other `__` is part of a segment's own name. A directory-only
## span anchored on a child file's identity carries that file's separators, so it compares the same way.
qm_same_path := fn(src : ptr(u8), sv : ptr(rt::Vec), as_ : usize, bs : usize, l : usize) -> bool {
  if not type_module_eq(src, as_, l, bs, l) { return false }
  mut i : usize = 0
  while i + 1 < l {
    if qm_path_sep(src, sv, as_ + i) != qm_path_sep(src, sv, bs + i) { return false }
    i += 1
  }
  true
}

## Whether the two bytes at buffer offset `off` are a path separator of the module tree (`qm_same_path`).
qm_path_sep := fn(src : ptr(u8), sv : ptr(rt::Vec), off : usize) -> bool {
  str_at((src + off), 2) == "::" or qm_sep_at(sv, off)
}

## The first segment of the path `[s, s+n)`: `a::b::c` -> `a`.
qm_first_seg := fn(src : ptr(u8), s : usize, n : usize) -> LSpan {
  mut i : usize = 0
  while i + 1 < n {
    if str_at((src + s + i), 2) == "::" { return LSpan(s = s, n = i) }
    i = i + 1
  }
  LSpan(s = s, n = n)
}

## The path `p` after its first segment `g`: `a::b::c` -> `b::c`, `a` -> empty.
qm_rest := fn(p : LSpan, g : LSpan) -> LSpan {
  if g.n + 2 > p.n { return LSpan(s = 0, n = 0) }
  LSpan(s = p.s + g.n + 2, n = p.n - g.n - 2)
}

## Whether `[s, s+n)` is a path of identifiers (`z`, `zz::a`), the only right-hand side that can name a module.
pub qm_path_shaped := fn(src : ptr(u8), s : usize, n : usize) -> bool {
  if n == 0 { return false }
  mut i : usize = 0
  while i < n {
    if not ll_ident_byte(src, s + i) and str_at((src + s + i), 1) != ":" { return false }
    i += 1
  }
  true
}

## The parent of the module `[ms, ms+ml)` (Modules §1), the root for a top-level module. An inline module's
## identity ends in `::name`, which no file's identity carries, so its parent is the text before the last
## `::`. A file module's parent, or a directory's, comes from the module tree (`qm_tree_parent`), never from
## a split on `__` (Modules §6.6): `p___q` is `p_/q.al` or `p/_q.al`, and `a__b` is `a/b.al` or the single
## file `a__b.al`. Guessing at the text gave each a parent it does not have, so the walk skipped the real
## parent's bindings, or asked a phantom `a` for its children and took the top-level `a__k` for `a::k` (#1808).
## A module opened by a `module` line has its file's module as parent (`module_line_file`).
qm_parent := fn(src : ptr(u8), ms : usize, ml : usize) -> ModSpan {
  mut j : usize = ml
  while j > 2 {
    if str_at((src + ms + j - 2), 2) == "::" { return ModSpan(s = ms, l = j - 2) }
    j = j - 1
  }
  lf : Option(ModSpan) = module_line_file(src, ms)
  match lf { Some(f) => { return f }; None => {} }
  qm_tree_parent(src, ms, ml)
}

## The published file table and its module tree (`TSM_SEP`), when they were published for `src`.
QmTree := struct { mv : ptr(rt::Vec), lv : ptr(rt::Vec), sv : ptr(rt::Vec) }
qm_tree := fn(src : ptr(u8)) -> Option(QmTree) {
  none := Option(QmTree).None
  srco : Option(ptr(u8)) = TSM_SRC
  mso : Option(ptr(rt::Vec)) = TSM_MS
  mlo : Option(ptr(rt::Vec)) = TSM_ML
  svo : Option(ptr(rt::Vec)) = TSM_SEP
  match srco { Some(ps) => { if ps != src { return none } }; None => { return none } }
  match mso {
    Some(mv) => {
      match mlo {
        Some(lv) => {
          match svo {
            Some(sv) => { return Option(QmTree).Some(QmTree(mv = mv, lv = lv, sv = sv)) }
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

## How many of the tree's separators sit at offsets below `off`.
qm_seps_below := fn(sv : ptr(rt::Vec), off : usize) -> usize {
  mut lo : usize = 0
  mut hi : usize = rt::vec_len(deref(sv))
  while lo < hi {
    mid : usize = lo + (hi - lo) / 2
    if rt::vec_get(deref(sv), mid) < off { lo = mid + 1 } else { hi = mid }
  }
  lo
}

## Whether the `__` at buffer offset `off` joins two path segments, rather than being part of a name.
qm_sep_at := fn(sv : ptr(rt::Vec), off : usize) -> bool {
  i := qm_seps_below(sv, off)
  i < rt::vec_len(deref(sv)) and rt::vec_get(deref(sv), i) == off
}

## The parents `qm_tree_scan` found, `QTP_CAP` slots of four words: the module's offset plus one (0 is an empty
## slot), its length, and the parent's offset and length, length 0 for the root. A module whose slot another
## one holds replaces it. `set_spelling_modules` publishes a new tree and empties the table.
QTP_CAP : usize = 1024
mut QTP_BASE : rt::WTab = rt::WTab(0)
mut QTP_WORDS : rt::Words = rt::Words(0)
mut QTP_LIVE : bool = false
## Every enclosing scope of every type lookup asks for a parent, and the scan reads the whole file table (#1839).
qm_tree_parent := fn(src : ptr(u8), ms : usize, ml : usize) -> ModSpan {
  root := ModSpan(s = TRM_RS, l = TRM_RL)
  t := qm_tree(src)
  match t {
    Some(tr) => {
      if not QTP_LIVE {
        mut qb := QTP_BASE
        mut qw := QTP_WORDS
        rt::wtab_reserve(qb, qw, rt::wtab_words(0, 4), rt::wtab_words(QTP_CAP, 4))
        QTP_BASE = qb
        QTP_WORDS = qw
        for i in 0..QTP_CAP { rt::wtab_set(qb, rt::wtab_at(i, 4, 0), 0) }
        QTP_LIVE = true
      }
      k : usize = (ms + ml) & (QTP_CAP - 1)
      if rt::wtab_get(QTP_BASE, rt::wtab_at(k, 4, 0)) == ms + 1 and rt::wtab_get(QTP_BASE, rt::wtab_at(k, 4, 1)) == ml {
        pl := rt::wtab_get(QTP_BASE, rt::wtab_at(k, 4, 3))
        if pl == 0 { return root }
        return ModSpan(s = rt::wtab_get(QTP_BASE, rt::wtab_at(k, 4, 2)), l = pl)
      }
      p := qm_tree_scan(src, ms, ml)
      is_root := p.s == root.s and p.l == root.l
      rt::wtab_set(QTP_BASE, rt::wtab_at(k, 4, 0), ms + 1)
      rt::wtab_set(QTP_BASE, rt::wtab_at(k, 4, 1), ml)
      rt::wtab_set(QTP_BASE, rt::wtab_at(k, 4, 2), p.s)
      rt::wtab_set(QTP_BASE, rt::wtab_at(k, 4, 3), if is_root { 0 } else { p.l })
      return p
    }
    None => { return root }
  }
}
## The parent of the module `[ms, ms+ml)` read off the module tree. A file whose identity is that module, or
## runs through it with a separator right after it, holds it; the parent is that identity up to its last
## separator before `ms + ml`, the root when there is none. The file whose identity starts at `ms` answers
## first, since the walk carries the bytes of the file it came from; another file spelling the same text
## answers otherwise. A module no file holds (no table, or one published without a tree) is top-level.
qm_tree_scan := fn(src : ptr(u8), ms : usize, ml : usize) -> ModSpan {
  root := ModSpan(s = TRM_RS, l = TRM_RL)
  t := qm_tree(src)
  match t {
    Some(tr) => {
      cnt : usize = rt::vec_len(deref(tr.mv))
      mut found := false
      mut best := root
      mut k : usize = 0
      while k < cnt {
        fs : usize = rt::vec_get(deref(tr.mv), k)
        fl : usize = rt::vec_get(deref(tr.lv), k)
        k += 1
        if fl >= ml and not qm_is_root(fs, fl) and qm_same_path(src, tr.sv, fs, ms, ml)
           and (fl == ml or qm_sep_at(tr.sv, fs + ml)) {
          i := qm_seps_below(tr.sv, fs + ml)
          mut p := root
          if i > 0 {
            b : usize = rt::vec_get(deref(tr.sv), i - 1)
            if b > fs { p = ModSpan(s = fs, l = b - fs) }
          }
          if fs == ms { return p }
          if not found {
            best = p
            found = true
          }
        }
      }
      return best
    }
    None => { return root }
  }
}

## The declaration named `g` in the module `[ms, ms+ml)` itself (not its ancestors), else None. Only a value
## declaration (kind 0) counts: a module alias is one, and a struct or enum of that name is not a module.
qm_decl_in := fn(decls : ptr(rt::Vec), src : ptr(u8), ms : usize, ml : usize, g : LSpan) -> Option(u64) {
  cnt := rt::vec_len(deref(decls))
  th := _fnv_name(src, g.s, g.n)
  mut jc := lni_lo(decls, cnt, th)
  jce := lni_hi(decls, cnt, th)
  while jc < jce {
    i := lni_at(decls, cnt, jc)
    jc = jc + 1
    if lni_skip(decls, cnt, i, th) == false {
      d := deref(decl_get(decls, i))
      if d.kind == DECL_KIND_VALUE and streq(src, d.name_start, d.name_len, g.s, g.n)
         and qm_same_mod(src, d.mod_start, d.mod_len, ms, ml) {
        return Option(u64).Some(u64(i))
      }
    }
  }
  Option(u64).None
}

## The child module `g` of the module `[ms, ms+ml)`, read off the published module tree: files become
## modules by path, and a directory without its own file still has the children whose paths run through
## it (Modules §1). A child of the root is a module whose first path segment is `g`. None when no file's
## module path runs through it, or when no table is published for `src`.
qm_child := fn(src : ptr(u8), ms : usize, ml : usize, g : LSpan) -> Option(ModSpan) {
  t := qm_tree(src)
  match t {
    Some(tr) => { return qm_child_in(src, tr, ms, ml, g) }
    None => { return Option(ModSpan).None }
  }
}

qm_child_in := fn(src : ptr(u8), tr : QmTree, ms : usize, ml : usize, g : LSpan) -> Option(ModSpan) {
  root := qm_is_root(ms, ml)
  mut pl : usize = 0
  if not root { pl = ml + 2 }
  cnt : usize = rt::vec_len(deref(tr.mv))
  mut k : usize = 0
  while k < cnt {
    fs : usize = rt::vec_get(deref(tr.mv), k)
    fl : usize = rt::vec_get(deref(tr.lv), k)
    k += 1
    if not qm_is_root(fs, fl) and fl >= pl + g.n and qm_child_prefix(src, tr.sv, fs, fl, ms, ml, root, g) {
      return Option(ModSpan).Some(ModSpan(s = fs, l = pl + g.n))
    }
  }
  Option(ModSpan).None
}

## Whether the file module `[fs, fs+fl)` is the child `g` of `[ms, ms+ml)` or runs through it: a path
## separator of the tree after `[ms, ms+ml)`, then the segment `g`, ending at a separator or at the
## identity's end. A `__` inside a segment's own name is no boundary (`a__k.al` is no child of `a`, #1808),
## and no separator falls inside the matched segment: `a/b/k.al` runs through `a::b`, never through `a__b`.
qm_child_prefix := fn(src : ptr(u8), sv : ptr(rt::Vec), fs : usize, fl : usize, ms : usize, ml : usize, root : bool, g : LSpan) -> bool {
  mut pl : usize = 0
  if not root {
    if not qm_same_path(src, sv, fs, ms, ml) or not qm_sep_at(sv, fs + ml) { return false }
    pl = ml + 2
  }
  if not streq(src, fs + pl, g.n, g.s, g.n) { return false }
  e : usize = pl + g.n
  if qm_seps_below(sv, fs + e) != qm_seps_below(sv, fs + pl) { return false }
  e == fl or qm_sep_at(sv, fs + e)
}

## What the scope `[ms, ms+ml)` binds the name `g` to, None when it binds no such name.
qm_bound_at := fn(decls : ptr(rt::Vec), src : ptr(u8), ms : usize, ml : usize, g : LSpan, depth : usize) -> Option(QualMod) {
  di := qm_decl_in(decls, src, ms, ml, g)
  match di {
    Some(i) => { return Option(QualMod).Some(qm_alias_target(decls, src, ms, ml, usize(i), depth)) }
    None => {}
  }
  lh := qm_listed_head_in(decls, src, ms, ml, g)
  match lh {
    Some(h) => { return Option(QualMod).Some(qm_listed_target(decls, src, ms, ml, h, g, depth)) }
    None => {}
  }
  ch := qm_child(src, ms, ml, g)
  match ch {
    Some(c) => { return Option(QualMod).Some(QualMod.Module(c.s, c.l)) }
    None => {}
  }
  Option(QualMod).None
}

## The module-path head `M` of a listed member projection `(…, g, …) := M` of the scope `[ms, ms+ml)` itself,
## else None (Modules §4.1.1). The parser keeps a projection as a nameless value declaration whose `ret` span
## is its verbatim text; the names in it are indexed (`build_projection_index`).
qm_listed_head_in := fn(decls : ptr(rt::Vec), src : ptr(u8), ms : usize, ml : usize, g : LSpan) -> Option(LSpan) {
  cnt := rt::vec_len(deref(decls))
  if lni_live(decls, cnt) {
    th := _fnv_name(src, g.s, g.n)
    mut e := rt::wtab_get(PNI_H, rt::wtab_at(th & (PNI_NB - 1), 1, 0))
    while e != 0 {
      if rt::wtab_get(PNI_E, rt::wtab_at(e - 1, 3, 1)) == th {
        h := qm_listed_head_at(decls, src, ms, ml, g, rt::wtab_get(PNI_E, rt::wtab_at(e - 1, 3, 2)))
        if h.n != 0 { return Option(LSpan).Some(h) }
      }
      e = rt::wtab_get(PNI_E, rt::wtab_at(e - 1, 3, 0))
    }
    return Option(LSpan).None
  }
  for i in 0..cnt {
    h := qm_listed_head_at(decls, src, ms, ml, g, i)
    if h.n != 0 { return Option(LSpan).Some(h) }
  }
  Option(LSpan).None
}
## The head declaration `i` gives `g` when it is a projection of the scope `[ms, ms+ml)` that lists it, else 0/0.
qm_listed_head_at := fn(decls : ptr(rt::Vec), src : ptr(u8), ms : usize, ml : usize, g : LSpan, i : usize) -> LSpan {
  d := deref(decl_get(decls, i))
  if not is_projection(d) or not qm_same_mod(src, d.mod_start, d.mod_len, ms, ml) { return LSpan(s = 0, n = 0) }
  ll_projection_head_for(src, d.ret_ts, d.ret_tl, g.s, g.n)
}

## What a listed projection `(…, g, …) := M` of the scope `[ms, ms+ml)` binds `g` to: `M::g`, with `M`
## resolved from that scope, exactly as for the single declaration `g := M::g` it is sugar for (§4.1.1). An `M`
## that names no module of the tree (a library path) is Unbound: `M::g` is not one span of text, so it ranks
## by its own text as before.
qm_listed_target := fn(decls : ptr(rt::Vec), src : ptr(u8), ms : usize, ml : usize, h : LSpan, g : LSpan, depth : usize) -> QualMod {
  if not qm_path_shaped(src, h.s, h.n) { return QualMod.Unbound }
  q := qm_resolve(decls, src, ms, ml, h, depth + 1)
  match q {
    QualMod::Module(a, b) => { return qm_navigate(decls, src, q, g, depth + 1) }
    QualMod::Text(a, b) => { return QualMod.Unbound }
    QualMod::Unbound => { return QualMod.Unbound }
    QualMod::Unresolved => { return q }
  }
}

## The module the value declaration `i` of the scope `[ms, ms+ml)` binds, its right-hand side resolved from
## that scope. A declaration whose right-hand side is not a path (a function, a brand, an inline module, a
## value) is not followed here: Unbound, so its text ranks as before.
qm_alias_target := fn(decls : ptr(rt::Vec), src : ptr(u8), ms : usize, ml : usize, i : usize, depth : usize) -> QualMod {
  d := deref(decl_get(decls, i))
  mut rs : usize = d.ret_ts
  mut rn : usize = d.ret_tl
  if rn == 0 {
    rs = d.alias_ts
    rn = d.alias_tl
  }
  if d.is_fn or d.arity != 0 or rn == 0 { return QualMod.Unbound }
  r := targ_trim(src, rs, rn)
  if not qm_path_shaped(src, r.s, r.n) { return QualMod.Unbound }
  q := qm_resolve(decls, src, ms, ml, r, depth + 1)
  match q {
    QualMod::Unbound => { return QualMod.Text(r.s, r.n) }
    QualMod::Module(a, b) => { return q }
    QualMod::Text(a, b) => { return q }
    QualMod::Unresolved => { return q }
  }
}

## The module the path `p`, spelled in the module `[ms, ms+ml)`, names (`QualMod`). Alias chains end after 8
## links, so a cycle the checker has not refused yet ends Unresolved rather than looping.
qm_resolve := fn(decls : ptr(rt::Vec), src : ptr(u8), ms : usize, ml : usize, p : LSpan, depth : usize) -> QualMod {
  if depth > 8 or p.n == 0 { return QualMod.Unresolved }
  g := qm_first_seg(src, p.s, p.n)
  mut cs : usize = ms
  mut cl : usize = ml
  mut found : Option(QualMod) = Option(QualMod).None
  loop {
    found = qm_bound_at(decls, src, cs, cl, g, depth)
    if qm_found(found) or qm_is_root(cs, cl) { break }
    nx := qm_parent(src, cs, cl)
    cs = nx.s
    cl = nx.l
  }
  match found {
    Some(q) => { return qm_navigate(decls, src, q, qm_rest(p, g), depth) }
    None => { return QualMod.Unbound }
  }
}

## The module of the tree that the path `[hs, hs+hl)` before a `::` names where it is spelled: the innermost
## enclosing scope that binds its first segment answers, the package root last (Declarations §5, MOD-16;
## #1916). `None` when that scope binds no module of the tree (a type, an intrinsic namespace, a library
## path) or no table is published. The one resolver of a head for check and for lowering.
pub head_module_at := fn(decls : ptr(rt::Vec), src : ptr(u8), hs : usize, hl : usize) -> Option(ModSpan) {
  none := Option(ModSpan).None
  if hl == 0 { return none }
  sm := spelling_module_at(src, hs)
  match sm {
    Some(m) => {
      q := qm_resolve(decls, src, m.s, m.l, LSpan(s = hs, n = hl), 0)
      match q {
        QualMod::Module(a, b) => { return Option(ModSpan).Some(ModSpan(s = a, l = b)) }
        QualMod::Text(a, b) => { return none }
        QualMod::Unbound => { return none }
        QualMod::Unresolved => { return none }
      }
    }
    None => { return none }
  }
}

## Whether the bare callee `[cs, cs+cl)` is a function that the module holding the text, or the nearest one around it
## that binds the name, lists in a projection `(f, …) := M` (Modules §4.1.1). Re-exports are followed (§4.3).
pub callee_is_listed_fn := fn(decls : ptr(rt::Vec), src : ptr(u8), cs : usize, cl : usize) -> bool {
  g := LSpan(s = cs, n = cl)
  sm := spelling_module_at(src, cs)
  match sm {
    Some(m) => {
      mut c := m
      loop {
        lh := qm_listed_head_in(decls, src, c.s, c.l, g)
        match lh {
          Some(h) => { return listed_fn_end(decls, src, h, g) }
          None => {}
        }
        if qm_is_root(c.s, c.l) or module_binds(decls, src, c.s, c.l, cs, cl) { return false }
        c = qm_parent(src, c.s, c.l)
      }
    }
    None => {}
  }
  false
}
## Whether the module named by the head `h` declares the function `g`, or passes one on by an alias or a projection.
listed_fn_end := fn(decls : ptr(rt::Vec), src : ptr(u8), h : LSpan, g : LSpan) -> bool {
  mut cur := h
  for hop in 0..FN_ALIAS_CHAIN {
    mo : Option(ModSpan) = head_module_at(decls, src, cur.s, cur.n)
    match mo {
      Some(m) => {
        cnt := rt::vec_len(deref(decls))
        for i in 0..cnt {
          d := deref(decl_get(decls, i))
          if streq(src, d.name_start, d.name_len, g.s, g.n) and qm_same_mod(src, d.mod_start, d.mod_len, m.s, m.l) {
            if d.is_fn { return true }
            en : Option(usize) = fn_alias_end(decls, src, i)
            match en { Some(_e) => { return true }; None => { return false } }
          }
        }
        lh := qm_listed_head_in(decls, src, m.s, m.l, g)
        match lh { Some(n) => { cur = n }; None => { return false } }
      }
      None => { return false }
    }
  }
  false
}

## ---- what a type name means (#1839) ------------------------------------------------------------
## A name means the declaration of the innermost module that binds it, whatever its kind (Declarations §5,
## §6.1; Modules §3): a struct, an enum, a brand, an alias, or a name listed by a projection `(A, B) := M`,
## which is sugar for `A := M::A` (Modules §4.1.1). The head of a path is resolved the same way (`qm_resolve`)
## and the module it names must bind the last segment itself. An alias is erased (§4.1): its right-hand side
## is resolved from the module that declares it. The layout resolvers (`struct_decl_of`, `enum_decl_of`,
## `alias_rhs`, `brand_underlying`) and the parser's struct-literal head all ask here, so they agree.
##   Decl(i)     the declaration, aliases followed: a struct or enum, or a value that names no type
##   Path(s, n)  an alias whose right-hand side `[s, s+n)` no module binds: a builtin or prelude type
##   Free        no module binds the name itself
pub TypeName := enum { Decl(usize), Path(usize, usize), Free }
## One step of it: `At(i)` the declaration bound, `Lost` a projection whose target is not found, `No` none.
TypeBound := enum { At(usize), Lost, No }

tn_bound_in := fn(decls : ptr(rt::Vec), src : ptr(u8), ms : usize, ml : usize, g : LSpan, depth : usize) -> TypeBound {
  cnt := rt::vec_len(deref(decls))
  th := _fnv_name(src, g.s, g.n)
  mut jc := lni_lo(decls, cnt, th)
  jce := lni_hi(decls, cnt, th)
  while jc < jce {
    i := lni_at(decls, cnt, jc)
    jc = jc + 1
    if not lni_skip(decls, cnt, i, th) {
      d := deref(decl_get(decls, i))
      if (d.kind == DECL_KIND_VALUE or d.kind == DECL_KIND_STRUCT or d.kind == DECL_KIND_ENUM)
         and streq(src, d.name_start, d.name_len, g.s, g.n) and qm_same_mod(src, d.mod_start, d.mod_len, ms, ml) {
        return TypeBound.At(i)
      }
    }
  }
  lh := qm_listed_head_in(decls, src, ms, ml, g)
  match lh {
    Some(h) => { return tn_listed_in(decls, src, ms, ml, h, g, depth) }
    None => { return TypeBound.No }
  }
}

## What the projection `(…, g, …) := h` of the module `[ms, ms+ml)` binds `g` to.
tn_listed_in := fn(decls : ptr(rt::Vec), src : ptr(u8), ms : usize, ml : usize, h : LSpan, g : LSpan, depth : usize) -> TypeBound {
  if depth > 8 { return TypeBound.Lost }
  q := qm_resolve(decls, src, ms, ml, h, 0)
  mut tm := h
  match q {
    QualMod::Module(a, b) => { tm = LSpan(s = a, n = b) }
    QualMod::Text(a, b) => { tm = LSpan(s = a, n = b) }
    QualMod::Unbound => {}
    QualMod::Unresolved => { return TypeBound.Lost }
  }
  r := tn_bound_in(decls, src, tm.s, tm.n, g, depth + 1)
  match r {
    TypeBound::At(i) => { return r }
    TypeBound::Lost => { return r }
    TypeBound::No => { return TypeBound.Lost }
  }
}

## The declaration the type name `[s, s+n)` (type arguments ignored) is bound to where it is written in the
## module `[ms, ms+ml)`, no alias followed.
tn_bound := fn(decls : ptr(rt::Vec), src : ptr(u8), ms : usize, ml : usize, s : usize, n : usize) -> TypeBound {
  b := base_type_name(src, s, n)
  if b.n == 0 { return TypeBound.No }
  qh := type_path_head(src, b.s, b.n)
  g := name_tail(src, b.s, b.n)
  if qh.n != 0 {
    q := qm_resolve(decls, src, ms, ml, qh, 0)
    match q {
      QualMod::Module(a, c) => { return tn_bound_in(decls, src, a, c, g, 0) }
      QualMod::Text(a, c) => { return tn_bound_in(decls, src, a, c, g, 0) }
      QualMod::Unbound => { return tn_bound_in(decls, src, qh.s, qh.n, g, 0) }
      QualMod::Unresolved => { return TypeBound.Lost }
    }
  }
  mut cs : usize = ms
  mut cl : usize = ml
  loop {
    r := tn_bound_in(decls, src, cs, cl, g, 0)
    match r {
      TypeBound::At(i) => { return r }
      TypeBound::Lost => { return r }
      TypeBound::No => {}
    }
    if qm_is_root(cs, cl) { break }
    p := qm_parent(src, cs, cl)
    cs = p.s
    cl = p.l
  }
  TypeBound.No
}

## The declaration that the bare name `[s, s+n)` written in the module `[ms, ms+ml)` is bound to there, no
## alias followed: the module's own, a listed projection's, or an enclosing module's (Declarations §6.1).
## A value, a type or an alias; a function is not looked for.
pub name_bound_in := fn(decls : ptr(rt::Vec), src : ptr(u8), ms : usize, ml : usize, s : usize, n : usize) -> Option(usize) {
  b := tn_bound(decls, src, ms, ml, s, n)
  match b {
    TypeBound::At(i) => { Option(usize).Some(i) }
    TypeBound::Lost => { Option(usize).None }
    TypeBound::No => { Option(usize).None }
  }
}

## The declaration whose type the spelled type `[s, s+n)` names, with pointers and type arguments left out
## (`ptr(mut b::Box(u64))` is `b`'s `Box`), aliases and listed projections followed, read from the module whose
## text spells it (#2379). A span that starts at the last name of a path takes the path before it. None for a
## builtin type, a type parameter and a text no module spells.
pub type_head_decl := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize) -> Option(usize) {
  none := Option(usize).None
  t := type_behind_ptrs(src, s, n)
  if t.n == 0 or not spelled_in_file(src, t.s) { return none }
  b := base_type_name(src, t.s, t.n)
  h := type_path_whole(src, b.s, b.n)
  match spelling_module_at(src, h.s) {
    Some(m) => {
      w := type_name_walk(decls, src, m.s, m.l, h.s, h.n, false)
      match w {
        TypeName::Decl(i) => { return Option(usize).Some(i) }
        TypeName::Path(ps, pn) => { return none }
        TypeName::Free => { return none }
      }
    }
    None => { return none }
  }
}
## Do the spelled types `[s, s+n)` and `[t, t+m)` name two different declarations (`b::Box(u64)`, `z::Box(u64)`)?
## False when either is not read.
pub type_heads_differ := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize, t : usize, m : usize) -> bool {
  s != t and type_heads_known(decls, src, s, n, t, m, false)
}
## Do the types `[s, s+n)` and `[t, t+m)` resolve to one declaration each, and the same one?
pub type_heads_same := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize, t : usize, m : usize) -> bool {
  type_heads_known(decls, src, s, n, t, m, true)
}
type_heads_known := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize, t : usize, m : usize, same : bool) -> bool {
  match type_head_known(decls, src, s, n) {
    Some(x) => {
      match type_head_known(decls, src, t, m) {
        Some(y) => { (x == y) == same }
        None => { false }
      }
    }
    None => { false }
  }
}
## `type_head_decl`, for a type text the compiler built too (`targ_decl`).
type_head_known := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize) -> Option(usize) {
  if spelled_in_file(src, s) { return type_head_decl(decls, src, s, n) }
  t := type_behind_ptrs(src, s, n)
  b := base_type_name(src, t.s, t.n)
  h := type_path_whole(src, b.s, b.n)
  i := targ_decl(decls, src, h.s, h.n)
  if i < 0 { Option(usize).None } else { Option(usize).Some(usize(i)) }
}
## The whole path whose LAST name is `[s, s+n)`: the parser keeps only that one of a parameter's `b::Box`.
pub type_path_whole := fn(src : ptr(u8), s : usize, n : usize) -> LSpan {
  mut b := s
  while b > 2 and str_at((src + b - 2), 2) == "::" and ll_ident_byte(src, b - 3) {
    b = b - 3
    while b > 0 and ll_ident_byte(src, b - 1) { b = b - 1 }
  }
  LSpan(s = b, n = s + n - b)
}

## The text of the default that the parameter whose type ends at `e` is declared with (Functions §5.1): what
## follows its `=`, up to the `,` or `)` that ends the parameter. 0/0 when no `=` follows the type.
pub default_text := fn(src : ptr(u8), e : usize) -> LSpan {
  mut p := e
  ## the type arguments of `Option(u64)`, or the parameters of a function type: the parser keeps the head alone
  if str_at((src + p), 1) == "(" {
    mut open : usize = 0
    loop {
      c := str_at((src + p), 1)
      if c == "(" { open = open + 1 }
      if c == ")" { open = open - 1 }
      p = p + 1
      if open == 0 { break }
    }
  }
  while ll_blank(src, p) { p = p + 1 }
  ## the result of a function type: the parser keeps its `fn` alone
  if str_at((src + p), 2) == "->" {
    end := default_text_end(src, p)
    mut depth : usize = 0
    while p < end and (depth != 0 or str_at((src + p), 1) != "=") {
      c := str_at((src + p), 1)
      if c == "(" or c == "[" { depth = depth + 1 }
      if c == ")" or c == "]" { depth = depth - 1 }
      p = p + 1
    }
  }
  if str_at((src + p), 1) != "=" { return LSpan(s = 0, n = 0) }
  p = p + 1
  LSpan(s = p, n = default_text_end(src, p) - p)
}
ll_blank := fn(src : ptr(u8), p : usize) -> bool {
  c := str_at((src + p), 1)
  c == " " or c == "\n" or c == "\t" or c == "\r"
}
## Where the string or the comment that starts at `p` ends, or `p` when neither starts there.
default_text_skip := fn(src : ptr(u8), p : usize) -> usize {
  mut q := p
  if str_at((src + p), 1) == "\"" {
    q = q + 1
    while str_at((src + q), 1) != "\"" {
      if str_at((src + q), 1) == "\\" { q = q + 1 }
      q = q + 1
    }
    return q + 1
  }
  if str_at((src + p), 1) == "#" { while str_at((src + q), 1) != "\n" { q = q + 1 } }
  q
}
## The first `,`, or the first `)` with no `(` for it, at or after `p`.
default_text_end := fn(src : ptr(u8), p0 : usize) -> usize {
  mut p := p0
  mut depth : usize = 0
  loop {
    q := default_text_skip(src, p)
    if q != p { p = q }
    else {
      c := str_at((src + p), 1)
      if c == ")" and depth == 0 { break }
      if c == "," and depth == 0 { break }
      if c == "(" or c == "[" or c == "{" { depth = depth + 1 }
      if c == ")" or c == "]" or c == "}" { depth = depth - 1 }
      p = p + 1
    }
  }
  p
}
## The first name that the text `[p, e)` of a default reads, a whole `a::b` path as one name; 0/0 when there is
## none. The name after a `.` and the one before a single `=` (a field, a named argument) are left out: the
## value's type says what they are, not the scope.
pub default_next_name := fn(src : ptr(u8), p0 : usize, e : usize) -> LSpan {
  mut p := p0
  while p < e {
    q := default_text_skip(src, p)
    if q != p { p = q }
    else if not ll_ident_byte(src, p) { p = p + 1 }
    else {
      s := p
      while p < e and ll_ident_byte(src, p) { p = p + 1 }
      while p + 2 < e and str_at((src + p), 2) == "::" and ll_ident_byte(src, p + 2) {
        p = p + 2
        while p < e and ll_ident_byte(src, p) { p = p + 1 }
      }
      b := bytes(str_at((src + s), 1))[0]
      mut a := p
      while a < e and ll_blank(src, a) { a = a + 1 }
      set := a < e and str_at((src + a), 1) == "=" and str_at((src + a), 2) != "=="
      after_dot := str_at((src + s - 1), 1) == "." and str_at((src + s - 2), 2) != ".."
      if not (b >= 48 and b <= 57) and not set and not after_dot { return LSpan(s = s, n = p - s) }
    }
  }
  LSpan(s = 0, n = 0)
}
## The type that the module-level value `d` is declared with, or 0/0 when its declaration writes none.
pub value_type_written := fn(src : ptr(u8), d : Decl) -> LSpan {
  mut p := d.name_start + d.name_len
  while ll_blank(src, p) { p = p + 1 }
  if str_at((src + p), 1) != ":" or str_at((src + p), 2) == ":=" { return LSpan(s = 0, n = 0) }
  p = p + 1
  while ll_blank(src, p) { p = p + 1 }
  s := p
  while str_at((src + p), 1) != "=" and str_at((src + p), 1) != "\n" { p = p + 1 }
  while p > s and ll_blank(src, p - 1) { p = p - 1 }
  LSpan(s = s, n = p - s)
}
## The builtin integer type that the type name `[s, s+n)` written in the module `[ms, ms+ml)` stands for, aliases
## followed, or 0/0 for another type. A brand over an integer is a type of its own.
pub int_type_behind := fn(decls : ptr(rt::Vec), src : ptr(u8), ms : usize, ml : usize, s : usize, n : usize) -> LSpan {
  none := LSpan(s = 0, n = 0)
  t := type_name_walk(decls, src, ms, ml, s, n, false)
  match t {
    TypeName::Decl(_i) => { none }
    TypeName::Path(ps, pn) => { if scalar_name_is_int_conv(str_at((src + ps), pn)) { LSpan(s = ps, n = pn) } else { none } }
    TypeName::Free => { if scalar_name_is_int_conv(str_at((src + s), n)) { LSpan(s = s, n = n) } else { none } }
  }
}
pub builtin_value_name := fn(t : str) -> bool {
  scalar_name_is_int_conv(t) or t == "bool" or t == "char" or t == "f32" or t == "f64" or t == "str"
}
## The same for any builtin scalar type or `str`.
pub builtin_behind := fn(decls : ptr(rt::Vec), src : ptr(u8), ms : usize, ml : usize, s : usize, n : usize) -> LSpan {
  none := LSpan(s = 0, n = 0)
  t := type_name_walk(decls, src, ms, ml, s, n, false)
  match t {
    TypeName::Decl(_i) => { none }
    TypeName::Path(ps, pn) => { if builtin_value_name(str_at((src + ps), pn)) { LSpan(s = ps, n = pn) } else { none } }
    TypeName::Free => { if builtin_value_name(str_at((src + s), n)) { LSpan(s = s, n = n) } else { none } }
  }
}
## The type name at the head of the literal or conversion `e`, else 0/0.
pub literal_head := fn(e : ptr(Expr)) -> LSpan {
  match deref(e) {
    Expr::StructLit(s, n, nf, fh) => { LSpan(s = s, n = n) }
    Expr::EnumLit(es, en, vs, vn, n, ph) => { LSpan(s = es, n = en) }
    Expr::Call(cs, cl, n, ah) => { LSpan(s = cs, n = cl) }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Field | Expr::AddrOf
      | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice
      | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => { LSpan(s = 0, n = 0) }
  }
}
## Is the type `[s, s+n)` one a single register holds, or a `str`: a builtin scalar, or a brand over one?
pub type_is_scalar_or_str := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize) -> bool {
  mut cs := s
  mut cn := n
  mut hops : usize = 0
  while cn != 0 and hops < 8 {
    t := str_at((src + cs), cn)
    if scalar_name_is_int_conv(t) or t == "bool" or t == "f32" or t == "f64" or t == "str" { return true }
    u := brand_underlying(decls, src, cs, cn)
    cs = u.s
    cn = u.n
    hops = hops + 1
  }
  false
}

## Whether the bare name `[s, s+n)` written in the module `[ms, ms+ml)` means a type, a brand or a value of
## the program there, aliases and listed projections followed (Declarations §6.1); not a function.
pub name_means_decl_in := fn(decls : ptr(rt::Vec), src : ptr(u8), ms : usize, ml : usize, s : usize, n : usize) -> bool {
  t := type_name_walk(decls, src, ms, ml, s, n, false)
  match t {
    TypeName::Decl(i) => { true }
    TypeName::Path(ps, pn) => { false }
    TypeName::Free => { false }
  }
}

## The type `[s, s+n)` with every pointer around it taken off (`ptr(mut Box(u64))` is `Box(u64)`); 0/0 for a
## bare `ptr`.
pub type_behind_ptrs := fn(src : ptr(u8), s : usize, n : usize) -> LSpan {
  mut t := targ_trim(src, s, n)
  loop {
    b := base_type_name(src, t.s, t.n)
    if str_at((src + b.s), b.n) != "ptr" { return t }
    p := typearg_at(src, b.s, b.n, 0)
    if p.n == 0 { return p }
    t = targ_trim(src, p.s, p.n)
    if t.n > 4 and str_at((src + t.s), 4) == "mut " { t = targ_trim(src, t.s + 4, t.n - 4) }
  }
  t
}
## What the type name `[s, s+n)` written in the module `[ms, ms+ml)` means, aliases followed.
pub type_name_in := fn(decls : ptr(rt::Vec), src : ptr(u8), ms : usize, ml : usize, s : usize, n : usize) -> TypeName {
  type_name_walk(decls, src, ms, ml, s, n, true)
}
## The same; a brand is read through to its underlying type for its layout, or answers as itself.
type_name_walk := fn(decls : ptr(rt::Vec), src : ptr(u8), ms : usize, ml : usize, s : usize, n : usize, through_brand : bool) -> TypeName {
  mut cs : usize = ms
  mut cl : usize = ml
  mut p := LSpan(s = s, n = n)
  mut hops : usize = 0
  while hops <= 8 {
    b := tn_bound(decls, src, cs, cl, p.s, p.n)
    mut bi : usize = 0
    mut at := false
    match b {
      TypeBound::At(i) => { bi = i ; at = true }
      TypeBound::Lost => {}
      TypeBound::No => {}
    }
    if not at { break }
    d := deref(decl_get(decls, bi))
    if d.kind != DECL_KIND_VALUE or (d.arity == 1 and not through_brand) { return TypeName.Decl(bi) }
    ## The right-hand side: a path or a brand's underlying type in the `ret` span, else a name or an
    ## instance `Pair(u64)`, which has the declaration of its head. Any other value names no declared type.
    mut r := LSpan(s = d.ret_ts, n = d.ret_tl)
    if r.n == 0 and d.arity == 0 { r = base_type_name(src, d.alias_ts, d.alias_tl) }
    if r.n == 0 or not qm_path_shaped(src, r.s, r.n) { return TypeName.Decl(bi) }
    cs = d.mod_start
    cl = d.mod_len
    p = r
    hops = hops + 1
  }
  if hops == 0 { return TypeName.Free }
  TypeName.Path(p.s, p.n)
}

## Whether `[s, s+n)` spells an instance with its arguments (`Box(S)`). No declaration has that name: the
## resolvers below answer it as unbound, and a caller that wants the generic asks for the head and substitutes.
spells_instance := fn(src : ptr(u8), s : usize, n : usize) -> bool {
  b := base_type_name(src, s, n)
  b.n != n
}

## `type_name_in` from the module that spells `[s, s+n)`; Free when no naming module is known.
type_name_of := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize) -> TypeName {
  type_name_at(decls, src, s, n, true)
}
type_name_at := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize, through_brand : bool) -> TypeName {
  if spells_instance(src, s, n) { return TypeName.Free }
  nmod := type_naming_at(src, s)
  match nmod {
    Some(m) => { return type_name_walk(decls, src, m.s, m.l, s, n, through_brand) }
    None => { return TypeName.Free }
  }
}

## The declaration the module that spells `[s, s+n)` binds the name to, a projection followed and an alias
## not; None when no module binds it.
type_name_decl := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize) -> Option(u64) {
  if spells_instance(src, s, n) { return Option(u64).None }
  nmod := type_naming_at(src, s)
  match nmod {
    Some(m) => {
      b := tn_bound(decls, src, m.s, m.l, s, n)
      match b {
        TypeBound::At(i) => { return Option(u64).Some(u64(i)) }
        TypeBound::Lost => {}
        TypeBound::No => {}
      }
    }
    None => {}
  }
  Option(u64).None
}
type_name_bound := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize) -> bool {
  bo : Option(u64) = type_name_decl(decls, src, s, n)
  match bo { Some(i) => { return true }; None => { return false } }
}

## Where declaration `i` writes its name.
pub decl_name_start := fn(decls : ptr(rt::Vec), i : usize) -> usize {
  d := deref(decl_get(decls, i))
  d.name_start
}
## Declaration `i` when it is of kind `k`, else -1.
decl_index_of_kind := fn(decls : ptr(rt::Vec), i : usize, k : u8) -> i64 {
  d := deref(decl_get(decls, i))
  if d.kind == k { return i64(i) }
  0 - 1
}

## Whether `d` is an alias of a type (`Node := Leaf`, `Two := Pair(u64)`, `Word := u64`): an erased
## declaration (Modules §4.1), never a value. The parser records the same span for a value `x := f(1)` and
## `x := y`, so the right-hand side has to resolve to a type; only a generic type takes arguments.
pub is_type_alias := fn(decls : ptr(rt::Vec), src : ptr(u8), d : Decl) -> bool {
  if d.is_fn or d.kind != DECL_KIND_VALUE or d.arity != 0 or d.alias_tl == 0 { return false }
  bh := base_type_name(src, d.alias_ts, d.alias_tl)
  if bh.n != d.alias_tl { return names_generic_type(decls, src, bh.s, bh.n) }
  t := type_name_in(decls, src, d.mod_start, d.mod_len, bh.s, bh.n)
  match t {
    TypeName::Decl(i) => { return decl_index_of_kind(decls, i, DECL_KIND_VALUE) < 0 }
    TypeName::Path(ps, pn) => { return type_name_known(decls, src, ps, pn) }
    TypeName::Free => { return type_name_known(decls, src, bh.s, bh.n) }
  }
}

## Whether the module `[ms, ms+ml)` itself binds the name `[ns, ns+nl)`: by a declaration of any kind, an
## alias, or a listed projection (Modules §4.1, §4.1.1).
pub module_binds := fn(decls : ptr(rt::Vec), src : ptr(u8), ms : usize, ml : usize, ns : usize, nl : usize) -> bool {
  cnt := rt::vec_len(deref(decls))
  th := _fnv_name(src, ns, nl)
  mut jc := lni_lo(decls, cnt, th)
  jce := lni_hi(decls, cnt, th)
  while jc < jce {
    i := lni_at(decls, cnt, jc)
    jc = jc + 1
    if not lni_skip(decls, cnt, i, th) {
      d := deref(decl_get(decls, i))
      if streq(src, d.name_start, d.name_len, ns, nl) and qm_same_mod(src, d.mod_start, d.mod_len, ms, ml) { return true }
    }
  }
  lh := qm_listed_head_in(decls, src, ms, ml, LSpan(s = ns, n = nl))
  match lh { Some(h) => { return true }; None => { return false } }
}

qm_found := fn(f : Option(QualMod)) -> bool {
  match f {
    Some(q) => { return true }
    None => { return false }
  }
}

## Navigate the segments `rest` down from `base`, each a child module or a module alias of the module
## reached so far (Modules §2, §4.2). A segment the module does not bind names nothing: Unresolved.
qm_navigate := fn(decls : ptr(rt::Vec), src : ptr(u8), base : QualMod, rest : LSpan, depth : usize) -> QualMod {
  mut cur := base
  mut r := rest
  while r.n != 0 {
    g := qm_first_seg(src, r.s, r.n)
    match cur {
      QualMod::Module(ms, ml) => {
        st := qm_bound_at(decls, src, ms, ml, g, depth)
        match st {
          Some(q) => { cur = q }
          None => { return QualMod.Unresolved }
        }
      }
      QualMod::Text(ts, tn) => { return QualMod.Unresolved }
      QualMod::Unbound => { return QualMod.Unresolved }
      QualMod::Unresolved => { return QualMod.Unresolved }
    }
    r = qm_rest(r, g)
  }
  cur
}

## `targ_kind0_decl` with the qualifier `qh` (0/0 for a bare head). The name is the head's LAST path
## segment (`targ_tail`): `name_tail` stops at the first `::`, so `m::k::C` named no declaration `C`.
targ_kind0_in := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize, qh : LSpan) -> i64 {
  cnt := rt::vec_len(deref(decls))
  nm := targ_tail(src, s, n)
  nmod := type_naming_at(src, s)
  mut best := 0 - 1
  mut res := 0 - 1
  th := _fnv_name(src, nm.s, nm.n)
  mut jc := lni_lo(decls, cnt, th)
  jce := lni_hi(decls, cnt, th)
  while jc < jce {
    i := lni_at(decls, cnt, jc)
    jc = jc + 1
    if lni_skip(decls, cnt, i, th) == false {
      d := deref(decl_get(decls, i))
      if d.kind == DECL_KIND_VALUE and streq(src, d.name_start, d.name_len, nm.s, nm.n) {
        r := targ_cand_rank(src, d.mod_start, d.mod_len, nmod, qh)
        if kind0_visible(nmod, r) and (r > best or res < 0) { best = r; res = i64(i) }
      }
    }
  }
  res
}

## The rank of a candidate declared in module `[ms, ms+ml)` for a head spelled in `nmod` with the
## qualifier `qh`, -1 when that spelling cannot name it. A bare head ranks by the §3 chain
## (`type_mod_rank_in`). A qualified head names one module (Modules §2): the qualifier navigated from
## the spelling module or one of its ancestors, nearest first (`k::C` written in `m` is `m::k::C`, §1),
## else from the root (`m::k::C` written anywhere), else a library module by its last segment
## (`type_mod_head_matches`' leniency). A qualified head never falls back to a same-named declaration
## of the spelling module: `k::C` beside `m`'s own `C := u8` is `m::k`'s `C` (#1808).
targ_cand_rank := fn(src : ptr(u8), ms : usize, ml : usize, nmod : Option(ModSpan), qh : LSpan) -> i64 {
  if qh.n == 0 { return type_mod_rank_in(src, ms, ml, nmod) }
  top : i64 = 1099511627776
  match nmod {
    Some(m) => {
      if ml > qh.n + 2 {
        pl := ml - qh.n - 2
        sep := str_at((src + ms + pl), 2)
        if (sep == "__" or sep == "::") and type_module_eq(src, ms + pl + 2, qh.n, qh.s, qh.n)
           and type_anc_rank_from(src, ms, pl, m.s, m.l) >= 0 {
          return top + i64(pl) + 1
        }
      }
    }
    None => {}
  }
  if type_module_eq(src, ms, ml, qh.s, qh.n) { return top }
  if type_mod_head_matches(src, ms, ml, qh.s, qh.n) { return top - 1 }
  0 - 1
}

## Whether a candidate of rank `r` (`targ_cand_rank`) is nameable from the naming module `nmod`: the
## module a qualified spelling names, or the §3 chain (`r >= 0`). With no naming module published every
## bare rank is -1 and the historical unranked answer stands, as in `type_decl_ranked`.
kind0_visible := fn(nmod : Option(ModSpan), r : i64) -> bool {
  match nmod {
    Some(m) => { return r >= 0 }
    None => { return true }
  }
}

## The type a bare alias head `[s, s+n)` stands for, else `[s, s+n)` itself (#1808). A declaration binds
## its name to the value of its right-hand side (Declarations §1.3), so `A := Node` makes `A` the type `Node`
## and `u128 := uint(128)` the type `uint(128)`: an instance at `A` IS the instance at what `A` names,
## resolved in the module that declares the alias (the right-hand side is that module's text). Two
## same-named aliases in two modules are therefore two instances when they name two types, and an alias
## shares its target's instance (Comptime §3.4). A call-shaped right-hand side is followed only when its
## head constructs a type (`targ_type_ctor_head`: a struct or enum declaration, a type function, or the
## builtin `ptr`, `uint`, `int`), so a value binding `x := f(1)` stays a name. A brand is not an alias
## (`targ_decl` answers its declaration).
pub targ_alias_rhs := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize) -> LSpan {
  same := LSpan(s = s, n = n)
  if n == 0 or not spelled_in_file(src, s) { return same }
  ki := targ_kind0_decl(decls, src, s, n)
  if ki < 0 { return same }
  if targ_is_tparam(decls, src, s, n) { return same }
  d := deref(decl_get(decls, usize(ki)))
  if d.arity != 0 { return same }
  if d.ret_tl != 0 { return LSpan(s = d.ret_ts, n = d.ret_tl) }
  if d.alias_tl == 0 { return same }
  bh := base_type_name(src, d.alias_ts, d.alias_tl)
  if bh.n == d.alias_tl { return LSpan(s = d.alias_ts, n = d.alias_tl) }
  if targ_type_ctor_head(decls, src, bh.s, bh.n) { return LSpan(s = d.alias_ts, n = d.alias_tl) }
  same
}

## Does the head `[s, s+n)` of a call-shaped alias right-hand side construct a type? A struct or enum
## declaration, which includes a type function (the parser desugars `Box := fn(T : type) -> type {
## struct {…} }` and `Box(T) := struct {…}` to one, Comptime §3.1), or a builtin type constructor
## (`ptr(T)`, `uint(N)`, `int(N)`). `Box(u8)` and `Box(u64)`, and `ptr(main::Node)` and `ptr(m::Node)`,
## are distinct types (Types §4.1), so an alias of one is followed to its own text rather than merged
## with a same-named alias in another module (#1808).
targ_type_ctor_head := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize) -> bool {
  if struct_decl_of(decls, src, s, n) >= 0 or qualified_enum_decl_of(decls, src, s, n) >= 0 { return true }
  w := str_at((src + s), n)
  w == "ptr" or w == "uint" or w == "int"
}

## `targ_alias_rhs` followed through a chain of aliases (`A := B`, `B := Node`), at most 8 links, so a
## cycle the checker has not refused yet ends at a name rather than looping.
pub targ_unalias := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize) -> LSpan {
  mut cur := targ_trim(src, s, n)
  mut k := 0
  while k < 8 {
    if not targ_named_shape(src, cur.s, cur.n) { return cur }
    hd := base_type_name(src, cur.s, cur.n)
    if hd.n != cur.n { return cur }
    if targ_decl(decls, src, cur.s, cur.n) >= 0 { return cur }
    nx := targ_alias_rhs(decls, src, cur.s, cur.n)
    if nx.s == cur.s and nx.n == cur.n { return cur }
    cur = targ_trim(src, nx.s, nx.n)
    k = k + 1
  }
  cur
}

## The ONE struct or enum declaration whose name is the tail of the synthesized head `[s, s+n)`, else -1.
## Two same-named declarations in different modules are told apart by the module path the head carries
## (`lower::push_targ_spelled` writes it, #1851), and so is a brand or an alias of that name, which
## `targ_decl` identifies by its declaration too; a bare head is ambiguous and keeps its text identity, as
## before #1808 (the module that spelled it is not recoverable from the text).
targ_decl_by_name := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize) -> i64 {
  nm := name_tail(src, s, n)
  cnt := rt::vec_len(deref(decls))
  th := _fnv_name(src, nm.s, nm.n)
  qh := type_path_head(src, s, n)
  mut hits := 0
  mut res := 0 - 1
  mut qhits := 0
  mut qres := 0 - 1
  mut j := lni_lo(decls, cnt, th)
  je := lni_hi(decls, cnt, th)
  while j < je {
    i := lni_at(decls, cnt, j)
    j = j + 1
    if lni_skip(decls, cnt, i, th) == false {
      d := deref(decl_get(decls, i))
      if (d.kind == DECL_KIND_STRUCT or d.kind == DECL_KIND_ENUM) and streq(src, d.name_start, d.name_len, nm.s, nm.n) {
        hits = hits + 1
        res = i64(i)
      }
      if qh.n != 0 and targ_may_name_type(d) and streq(src, d.name_start, d.name_len, nm.s, nm.n) and type_module_eq(src, d.mod_start, d.mod_len, qh.s, qh.n) {
        qhits = qhits + 1
        qres = i64(i)
      }
    }
  }
  if qhits == 1 { return qres }
  if hits == 1 { return res }
  0 - 1
}
## Whether the name `[s, s+n)`, spelled in module `nmod`, is a brand by the §3 chain (`targ_kind0_decl`).
brand_named_here := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize, nmod : Option(ModSpan)) -> bool {
  match nmod { Some(m) => {}; None => { return false } }
  ki := targ_kind0_decl(decls, src, s, n)
  ki >= 0 and deref(decl_get(decls, usize(ki))).arity == 1
}
## Can the declaration `d` name a type? A struct, an enum, or a value declaration: a brand and an alias are
## recorded as one, and not every alias records its right-hand side (`targ_kind0_decl`), so a constant is
## counted with them. That costs a module path in a spelling, never a wrong type.
targ_may_name_type := fn(d : Decl) -> bool { d.kind == DECL_KIND_STRUCT or d.kind == DECL_KIND_ENUM or d.kind == DECL_KIND_VALUE }

## Whether more than one declaration that can name a type is called `[s, s+n)`: then a synthesized spelling
## must carry the module, or `targ_decl_by_name` cannot tell which one it names (#1851).
pub targ_name_shared := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize) -> bool {
  cnt := rt::vec_len(deref(decls))
  th := _fnv_name(src, s, n)
  mut hits := 0
  mut j := lni_lo(decls, cnt, th)
  je := lni_hi(decls, cnt, th)
  while j < je {
    i := lni_at(decls, cnt, j)
    j = j + 1
    if lni_skip(decls, cnt, i, th) == false {
      d := deref(decl_get(decls, i))
      if targ_may_name_type(d) and streq(src, d.name_start, d.name_len, s, n) { hits = hits + 1 }
    }
  }
  hits > 1
}

## Whether two type texts are equal once blanks are dropped, except one blank between two identifier
## bytes (`mut T` is not `mutT`).
pub targ_text_eq := fn(src : ptr(u8), a_s : usize, a_n : usize, b_s : usize, b_n : usize) -> bool {
  mut i := a_s
  mut j := b_s
  ae := a_s + a_n
  be := b_s + b_n
  mut eq := true
  mut going := true
  while going {
    mut ga := false
    while i < ae and type_text_blank(src, i) {
      i = i + 1
      ga = true
    }
    mut gb := false
    while j < be and type_text_blank(src, j) {
      j = j + 1
      gb = true
    }
    if i >= ae or j >= be {
      eq = i >= ae and j >= be
      going = false
    } else if ga != gb {
      eq = false
      going = false
    } else if str_at((src + i), 1) != str_at((src + j), 1) {
      eq = false
      going = false
    } else {
      i = i + 1
      j = j + 1
    }
  }
  eq
}

## The element span of an array type `[E; N]` (trimmed), and its length text after the `;`.
pub targ_arr_elem := fn(src : ptr(u8), s : usize, n : usize) -> LSpan {
  semi := targ_arr_semi(src, s, n)
  targ_trim(src, s + 1, semi - s - 1)
}
pub targ_arr_len := fn(src : ptr(u8), s : usize, n : usize) -> LSpan {
  semi := targ_arr_semi(src, s, n)
  mut e := s + n
  if e > semi + 1 and str_at((src + e - 1), 1) == "]" { e = e - 1 }
  targ_trim(src, semi + 1, e - semi - 1)
}
## The offset of the top-level `;` of `[E; N]`, or the closing bracket's when there is none (a view
## `[E]`, whose length text is then empty).
targ_arr_semi := fn(src : ptr(u8), s : usize, n : usize) -> usize {
  mut depth := 0
  mut p := s + 1
  mut res := s + n - 1
  mut going := true
  while going and p < s + n {
    c := str_at((src + p), 1)
    if c == "(" or c == "[" {
      depth = depth + 1
    } else if (c == ")" or c == "]") and depth > 0 {
      depth = depth - 1
    } else if c == ";" and depth == 0 {
      res = p
      going = false
    }
    p = p + 1
  }
  res
}

## Whether the trimmed `[s, s+n)` is a NAMED type: a path (`a::b::T`, identifier bytes and `::`), then
## nothing or one `( … )` list closing at its end (`Option(u64)`).
pub targ_named_shape := fn(src : ptr(u8), s : usize, n : usize) -> bool {
  if n == 0 or not ll_ident_byte(src, s) { return false }
  if targ_is_mut(src, s, n) { return false }
  mut p := s
  e := s + n
  while p < e and (ll_ident_byte(src, p) or str_at((src + p), 1) == ":") { p = p + 1 }
  if p == e { return true }
  if str_at((src + p), 1) != "(" { return false }
  mut depth := 0
  mut close := e
  while p < e and close == e {
    c := str_at((src + p), 1)
    if c == "(" {
      depth = depth + 1
    } else if c == ")" {
      depth = depth - 1
      if depth == 0 { close = p }
    }
    p = p + 1
  }
  close == e - 1
}

## Whether two type-argument spans denote the same type (the rule above). An absent argument (`n == 0`)
## equals only an absent one.
pub targ_same := fn(decls : ptr(rt::Vec), src : ptr(u8), a_s : usize, a_n : usize, b_s : usize, b_n : usize) -> bool {
  a := targ_trim(src, a_s, a_n)
  b := targ_trim(src, b_s, b_n)
  if a.n == 0 or b.n == 0 { return a.n == 0 and b.n == 0 }
  ca := str_at((src + a.s), 1)
  cb := str_at((src + b.s), 1)
  if ca == "[" or cb == "[" {
    if ca != cb { return false }
    ea := targ_arr_elem(src, a.s, a.n)
    eb := targ_arr_elem(src, b.s, b.n)
    la := targ_arr_len(src, a.s, a.n)
    lb := targ_arr_len(src, b.s, b.n)
    return targ_text_eq(src, la.s, la.n, lb.s, lb.n) and targ_same(decls, src, ea.s, ea.n, eb.s, eb.n)
  }
  if ca == "(" or cb == "(" {
    if ca != cb { return false }
    return targ_args_same(decls, src, a.s, 0, b.s, 0)
  }
  ma := targ_is_mut(src, a.s, a.n)
  mb := targ_is_mut(src, b.s, b.n)
  if ma or mb {
    if ma != mb { return false }
    return targ_same(decls, src, a.s + 4, a.n - 4, b.s + 4, b.n - 4)
  }
  ## Any other shape (a function type, whose return type follows its parameter list) is its text.
  if not targ_named_shape(src, a.s, a.n) or not targ_named_shape(src, b.s, b.n) {
    return targ_text_eq(src, a.s, a.n, b.s, b.n)
  }
  ## An alias is the type it names (`targ_alias_rhs`); compare what each side names.
  ua := targ_unalias(decls, src, a.s, a.n)
  ub := targ_unalias(decls, src, b.s, b.n)
  if ua.s != a.s or ua.n != a.n or ub.s != b.s or ub.n != b.n {
    return targ_same(decls, src, ua.s, ua.n, ub.s, ub.n)
  }
  ha := base_type_name(src, a.s, a.n)
  hb := base_type_name(src, b.s, b.n)
  hta := targ_trim(src, ha.s, ha.n)
  htb := targ_trim(src, hb.s, hb.n)
  da := targ_decl(decls, src, hta.s, hta.n)
  db := targ_decl(decls, src, htb.s, htb.n)
  if da >= 0 or db >= 0 {
    if da != db { return false }
    ## A struct or enum with no parameters has no arguments to compare: a `( … )` after its name is the field
    ## list of a literal, `p := P(a = 5)`, whose head is the span of `p`'s inferred type (#2418).
    dd := deref(decl_get(decls, usize(da)))
    if (dd.kind == DECL_KIND_STRUCT or dd.kind == DECL_KIND_ENUM) and not dd.is_generic { return true }
  } else if not targ_text_eq(src, hta.s, hta.n, htb.s, htb.n) {
    return false
  }
  targ_args_same(decls, src, ha.s, ha.n, hb.s, hb.n)
}

## Whether the `( … )` lists right after the heads `[a_s, a_s+a_n)` and `[b_s, b_s+b_n)` hold the same
## types, one by one (`typearg_at`'s reading; a tuple is the list of its own `(`, with `n == 0`).
targ_args_same := fn(decls : ptr(rt::Vec), src : ptr(u8), a_s : usize, a_n : usize, b_s : usize, b_n : usize) -> bool {
  mut j : usize = 0
  mut eq := true
  mut going := true
  while going {
    ta := typearg_at(src, a_s, a_n, j)
    tb := typearg_at(src, b_s, b_n, j)
    if ta.n == 0 and tb.n == 0 {
      going = false
    } else if not targ_same(decls, src, ta.s, ta.n, tb.s, tb.n) {
      eq = false
      going = false
    } else {
      j = j + 1
    }
  }
  eq
}

## Resolve a comptime-for RANGE BOUND to its constant value: a literal, a module-level const `N := k`
## resolved by name (comptime_for_range's `0..N`), or CONST ARITHMETIC over either (`N - 1`, `2 + 2`,
## `0 - 2`, `N * 2`). Mirrors the x86 lower's `global_init_value` fold set (`+ - * / %`), because the
## bound is a COMPTIME value and Comptime §8.3 emits the body once per element of the half-open
## `lo .. hi` (Control Flow §5.4/§6): the element count is a property of the SOURCE, not of the
## selected backend, so all four surfaces MUST agree on it. Until #672 the `Bin` form was absorbed and
## the function's initial `mut r := 0` was returned as if it were the bound: `comptime for i in
## 0 .. N - 1` with `N := 5` ran FOUR times on x86_64 and ZERO times on aarch64, riscv64 and wasm,
## with a clean compile, exit 0 and no diagnostic on any of them.
## ONE DECISION, IN ONE PLACE (#1054). This used to be `a64_comp_range_bound` / `rv_comp_range_bound`
## / `wat_comp_range_bound`, three ~106-line copies whose code differed ONLY in the active generic
## substitution table they handed to `typeinfo_arg_span` — 320 duplicated lines, the largest family in
## `scripts/copy_lift.py`'s census. The substitution table is backend STATE supplied as ordinary scalar
## arguments (the same shape `param_ann_unsigned_inst` at :3238 already takes), so the fold itself is
## backend-independent and moves whole; each emitter now keeps a one-line wrapper naming its own table.
## `base_type_name` resolves here to this file's `LSpan` version (:5480) rather than `lower.al`'s
## `CSpan` version (lower.al:26802): the two scan for the same `(` and return the same `{s, n}`, only
## the struct differs, and the fixpoint gate proves the emitted bytes did not move.
## A ZERO divisor is NOT folded — it declines, leaving today's value — because x86's
## `unchecked (lv / rv)` SIGFPEs the compiler on that operand and propagating a crash to three more
## surfaces is a different repair (Comptime §2.6 wants a located diagnostic there, on all four).
## Independent guard-then-act `if`s, matching `lower/ctfold::ct_bound_fold`: a nested `if…else`
## inside an `if`-then is not a lowerable shape under the self-host lower.
##
## #696 — the answer is an `Option`: `None` is "this folder cannot evaluate the bound", which the
## emitters refuse loudly. It used to be an `i64` whose not-foldable answer was `0`, and `0` is a valid
## bound, so every shape the arms below absorbed silently became the bound 0: `0 .. unchecked (N)` ran
## zero times, `unchecked (1) .. 4` four times, and a call or an `if` bound zero times, each from a
## clean compile. `unchecked e` is a verification mode that yields the inner value (Grammar §3.7), so
## it is peeled at every level, as `wat_int_const_expr` has done since #558. A module const is read
## through this same fold, so a const whose initializer is `unchecked (…)` folds too.
pub comp_range_bound := fn(e : ptr(Expr), decls : ptr(rt::Vec), src : ptr(u8), gps : usize, gpl : usize, its : usize, itl : usize, gps2 : usize, gpl2 : usize, its2 : usize, itl2 : usize, gps3 : usize, gpl3 : usize, its3 : usize, itl3 : usize) -> Option(i64) {
  comp_range_bound_at(e, decls, src, gps, gpl, its, itl, gps2, gpl2, its2, itl2, gps3, gpl3, its3, itl3, 0, true)
}
## `hops` counts const-to-const steps, capped like `ex_value_fold`'s, so a cycle is refused, never a hang.
comp_range_bound_at := fn(e : ptr(Expr), decls : ptr(rt::Vec), src : ptr(u8), gps : usize, gpl : usize, its : usize, itl : usize, gps2 : usize, gpl2 : usize, its2 : usize, itl2 : usize, gps3 : usize, gpl3 : usize, its3 : usize, itl3 : usize, hops : i64, chk : bool) -> Option(i64) {
  mut r : Option(i64) = Option(i64).None
  match deref(e) {
    Expr::Num(x, s, n) => { r = Option(i64).Some(i64(x)) }
    Expr::BoolLit(x) => { r = Option(i64).Some(i64(x)) }
    Expr::Unchecked(inner) => { r = comp_range_bound_at(inner, decls, src, gps, gpl, its, itl, gps2, gpl2, its2, itl2, gps3, gpl3, its3, itl3, hops, false) }
    Expr::Var(vs, vn) => {
      cnt := rt::vec_len(deref(decls))
      mut i : usize = 0
      while i < cnt {
        d := deref(decl_get(decls, i))
        if d.kind == 0 and d.is_fn == false and streq(src, d.name_start, d.name_len, vs, vn) and hops < EX_VALUE_DEPTH {
          ## null-ok: #1069 — `Decl.value` spells "no initializer" as a null ptr(Expr); guarded, never dereferenced.
          if unchecked bitcast(usize, d.value) != 0 { r = comp_range_bound_at(d.value, decls, src, gps, gpl, its, itl, gps2, gpl2, its2, itl2, gps3, gpl3, its3, itl3, hops + 1, true) }
        }
        i = i + 1
      }
    }
    ## GENERICS (§8): `typeinfo(X).n` / `typeinfo(X).fields.len` / `typeinfo(X).variants.len` — the
    ## comptime MEMBER COUNT of the explicit X type argument, not automatically the current monomorph
    ## instance. STRUCT → field count, ENUM → variant count, TUPLE → component count, ARRAY → length N.
    Expr::Field(b, fs, fl) => {
      fnm := str_at((src + fs), fl)
      rt := typeinfo_arg_span(src, fs, gps, gpl, its, itl, gps2, gpl2, its2, itl2, gps3, gpl3, its3, itl3)
      if (fnm == "n" or fnm == "len") and rt.n != 0 {
        itb := base_type_name(src, rt.s, rt.n)
        sd := struct_decl_of(decls, src, itb.s, itb.n)
        ed := enum_decl_of(decls, src, itb.s, itb.n)
        if sd >= 0 {
          sdd := deref(decl_get(decls, usize(sd)))
          mut fc := 0
          mut f := sdd.fields_head
          loop { match f { Some(fq) => { fc = fc + 1 ; f = deref(fld_p(fq)).next }; None => { break } } }
          r = Option(i64).Some(i64(fc))
        } else if ed >= 0 {
          edd := deref(decl_get(decls, usize(ed)))
          mut vc := 0
          mut vf := edd.fields_head
          loop { match vf { Some(vfq) => { vc = vc + 1 ; vf = deref(fld_p(vfq)).next }; None => { break } } }
          r = Option(i64).Some(i64(vc))
        } else if str_at((src + rt.s), 1) == "(" {
          ## TUPLE component count = top-level commas + 1. Scanned inline over the `(…)` source span (NOT
          ## via `typearg_at`, whose LSpan return is truncated in the a64 emit context it was written for — a seed landmine).
          mut tdepth := 0
          mut tcnt := 1
          mut tp := rt.s + 1
          mut tgo := true
          while tgo {
            tc := str_at((src + tp), 1)
            if tc == ")" and tdepth == 0 { tgo = false }
            else {
              if tc == "(" or tc == "[" { tdepth = tdepth + 1 }
              else if (tc == ")" or tc == "]") and tdepth > 0 { tdepth = tdepth - 1 }
              else if tc == "," and tdepth == 0 { tcnt = tcnt + 1 }
              tp = tp + 1
            }
          }
          r = Option(i64).Some(i64(tcnt))
        } else if str_at((src + rt.s), 1) == "[" {
          ## ARRAY `[E; N]` element COUNT = the length N (the `typeinfo([E;N]).n` `comptime for` bound the
          ## `Array(_)` eq/lt derive unrolls over). Scanned INLINE: find the top-level `;`, parse the digits.
          mut ndep := 0
          mut nsemi := rt.s + 1
          mut np := rt.s + 1
          mut ngo := true
          while ngo {
            nc := str_at((src + np), 1)
            if nc == "(" or nc == "[" { ndep = ndep + 1 }
            else if (nc == ")" or nc == "]") and ndep > 0 { ndep = ndep - 1 }
            else if nc == ";" and ndep == 0 { nsemi = np ; ngo = false }
            np = np + 1
          }
          mut nlp := nsemi + 1
          while str_at((src + nlp), 1) == " " { nlp = nlp + 1 }
          mut nval := 0
          mut ndg := true
          while ndg { nbs := bytes(str_at((src + nlp), 1)) ; nb := nbs[0] ; if nb >= 48 and nb <= 57 { nval = nval * 10 + i64(nb - 48) ; nlp = nlp + 1 } else { ndg = false } }
          r = Option(i64).Some(nval)
        }
      }
    }
    ## CONST ARITHMETIC (#672): fold `+ - * / %` over already-folded operands, the same op set and the
    ## same recursion as `global_init_value`, so `0 .. N - 1` names the same element set on every
    ## backend. A ZERO divisor is never divided (#684) and a checked overflow never wraps (#1234):
    ## `ct_range_guard` fails, the folder answers `None`, so the emitter
    ## refuses it loudly instead of looping zero times (Comptime §2.6 wants a located diagnostic; x86
    ## gives one, the twins trap).
    ## Independent guard-then-act `if`s, matching `lower/ctfold::ct_bound_fold`: a nested `if…else`
    ## inside an `if`-then is not a lowerable shape under the self-host lower.
    ## Both operands must fold (#696); an operand that does not leaves the whole bound `None`, never `0`.
    Expr::Bin(bop, bl, brr) => {
      lo := comp_range_bound_at(bl, decls, src, gps, gpl, its, itl, gps2, gpl2, its2, itl2, gps3, gpl3, its3, itl3, hops, chk)
      ro := comp_range_bound_at(brr, decls, src, gps, gpl, its, itl, gps2, gpl2, its2, itl2, gps3, gpl3, its3, itl3, hops, chk)
      if opt_i64_is_some(lo) and opt_i64_is_some(ro) {
        lv := opt_i64_or(lo, 0)
        rv := opt_i64_or(ro, 0)
        r = ct_range_arith(bop, lv, rv, ct_bound_w(e), chk)
      }
    }
    Expr::If | Expr::Match | Expr::Call | Expr::StructLit | Expr::EnumLit | Expr::AddrOf
      | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try | Expr::FloatLit
      | Expr::Slice | Expr::CompField | Expr::Lambda | Expr::FnRef | Expr::Bitcast
      | Expr::Loop => {}
  }
  r
}
## Does `o` hold a value? / Its value, or `d`. Flat helpers, so a caller never nests a `match` in an arm.
pub opt_i64_is_some := fn(o : Option(i64)) -> bool { match o { Some(x) => { true }; None => { false } } }
pub opt_i64_or := fn(o : Option(i64), d : i64) -> i64 { match o { Some(x) => { x }; None => { d } } }
## The operating WIDTH / SIGNEDNESS of a declared integer type name. An unknown name (a brand, a
## float, a generic instance) reads as the native 64-bit signed word — the widest, least-rejecting
## reading, so an unrecognized annotation can only UNDER-diagnose.
pub ct_width := fn(w : str) -> i64 {
  if w == "u8" or w == "i8" or w == "bits8" { return 8 }
  if w == "u16" or w == "i16" or w == "bits16" { return 16 }
  if w == "u32" or w == "i32" or w == "bits32" { return 32 }
  64
}
pub ct_signed := fn(w : str) -> bool {
  w == "i8" or w == "i16" or w == "i32" or w == "i64" or w == "isize"
}
## Is the exact value `v` representable in `w`? Native-width names answer true (every 64-bit pattern
## is one of their values); the 64-bit overflow test above them is what judges those.
pub ct_fits := fn(w : str, v : i64) -> bool {
  if w == "u8" or w == "bits8" { return v >= 0 and v <= 255 }
  if w == "u16" or w == "bits16" { return v >= 0 and v <= 65535 }
  if w == "u32" or w == "bits32" { return v >= 0 and v <= 4294967295 }
  if w == "i8" { return v >= (0 - 128) and v <= 127 }
  if w == "i16" { return v >= (0 - 32768) and v <= 32767 }
  if w == "i32" { return v >= (0 - 2147483648) and v <= 2147483647 }
  true
}
## The MOST NEGATIVE value of a signed `w` (the `MIN / -1` operand of the checked-overflow set).
pub ct_min := fn(w : str) -> i64 {
  if w == "i8" { return 0 - 128 }
  if w == "i16" { return 0 - 32768 }
  if w == "i32" { return 0 - 2147483648 }
  nmax := unchecked (0 - 9223372036854775807)
  unchecked (nmax - 1)
}

## UNSIGNED 64-bit `<` over two raw patterns, using only SIGNED comparisons (the same discipline
## `num_lit_out_of_range` keeps: nothing here depends on how an unsigned compare lowers). Equal sign
## bits → the signed order is the unsigned order; differing → whichever has the high bit set is the
## larger unsigned.
pub ct_ult := fn(x : i64, y : i64) -> bool {
  if (x < 0) == (y < 0) { return x < y }
  return y < 0
}
## The unroll budget of a numeric `comptime for` (Comptime §2.2): a range of more iterations is
## "budget exhausted", a compile-time failure on x86_64 and a trap on the twins, never a silent
## partial result. ONE number for the five places that judge it (#1499).
pub CT_UNROLL_BUDGET : u64 = 100000
## The type a numeric `comptime for` range `lo .. hi` runs in, as `ct_bound_w` spells it: the upper
## bound's recorded type, else the lower's (a literal next to a typed bound may carry none). `None`:
## sema recorded no integer type for either, and the range is read as the native signed word.
pub ct_range_w := fn(lo : ptr(Expr), hi : ptr(Expr)) -> Option(str) {
  hw : Option(str) = ct_bound_w(hi)
  match hw { Some(t) => { hw }; None => { ct_bound_w(lo) } }
}
## The iteration count of a numeric `comptime for` range `lo .. hi` over the folded `i64` patterns,
## ordered in the range's type `w` (#1499): an unsigned `w` compares the patterns unsigned, so a `u64`
## bound of 2^63 or more is the large value it is (Types §3.2, Concurrency §6.5), not a negative one
## that made the range look empty and unrolled it 0 times. Empty (`hi <= lo` in that order) is 0. The
## count is the patterns' wrapping difference, exact because `hi > lo` in the range's own order, and
## it is a `u64`: a signed `hi - lo` overflowed for a range wider than 2^63 and killed the compiler.
pub ct_range_count := fn(lo : i64, hi : i64, w : Option(str)) -> u64 {
  mut uns := false
  match w { Some(t) => { uns = not ct_signed(t) }; None => {} }
  if uns and not ct_ult(lo, hi) { return 0 }
  if not uns and hi <= lo { return 0 }
  ## unchecked-ok: `hi > lo` in the range's order, so the wrapping difference read as `u64` is the exact count
  unchecked bitcast(u64, unchecked (hi - lo))
}
## The unsigned high / low 32 bits of a raw 64-bit pattern. The high half comes from a LOGICAL right
## shift (`shr` on a `u64`, OP-6) — a signed `/ 2^32` would truncate toward zero and read a negative
## pattern as a small negative number rather than as its large unsigned value. The low half is then
## exact by subtraction. Both results land in [0, 2^32), so every partial product below is computed
## with non-negative arithmetic. (No `+`/`-` here takes a >32-bit literal operand: the x86 immediate
## form is 32-bit signed, and the register allocator folds such a literal straight into the
## instruction — the multiply loads it into a register instead.)
pub ct_hi32 := fn(x : i64) -> i64 {
  xu : u64 = unchecked bitcast(u64, x)
  hs : u64 = shr(xu, 32)
  unchecked bitcast(i64, hs)
}
pub ct_lo32 := fn(x : i64) -> i64 {
  hu : u64 = unchecked bitcast(u64, ct_hi32(x))
  hb : u64 = shl(hu, 32)
  unchecked (x - unchecked bitcast(i64, hb))
}
## EXACT unsigned 64-bit multiply overflow: split both operands into 32-bit halves (each in
## [0, 2^32), so every partial product is computed with non-negative arithmetic) and ask whether the
## 128-bit product's high word is nonzero. `a*b = al*bl + (ah*bl + al*bh)*2^32 + ah*bh*2^64`.
pub ct_umulov := fn(a : i64, b : i64) -> bool {
  ah := ct_hi32(a)
  al := ct_lo32(a)
  bh := ct_hi32(b)
  bl := ct_lo32(b)
  if ah != 0 and bh != 0 { return true }
  cross := unchecked (unchecked (ah * bl) + unchecked (al * bh))
  if ct_hi32(cross) != 0 { return true }
  lohi := ct_hi32(unchecked (al * bl))
  return ct_hi32(unchecked (cross + lohi)) != 0
}
## EXACT signed 64-bit multiply overflow: `p / a != b` recovers the discarded high half; the one
## case that division itself cannot answer (`MIN * -1`) is decided ahead of it.
pub ct_smulov := fn(a : i64, b : i64) -> bool {
  if a == 0 { return false }
  mn := ct_min("i64")
  if a == (0 - 1) and b == mn { return true }
  if b == (0 - 1) and a == mn { return true }
  p := unchecked (a * b)
  return unchecked (p / a) != b
}
## Does `a <op> b` fail its CHECKED guard in the operating type `w`? Two tiers, mirroring the lower's
## own emission (`jnc` unsigned / `jno` signed at native width, then the narrow-width range test):
## the native 64-bit overflow first, then — for a sub-native `w` — representability of the exact
## result in that width.
pub ct_arith_ovf := fn(op : u8, a : i64, b : i64, w : str) -> bool {
  sg := ct_signed(w)
  mut s := 0
  if op == 16 { s = unchecked (a + b) }
  if op == 17 { s = unchecked (a - b) }
  if op == 18 { s = unchecked (a * b) }
  mut ov := false
  if op == 16 {
    if sg { ov = ((a < 0) == (b < 0)) and ((s < 0) != (a < 0)) } else { ov = ct_ult(s, a) }
  }
  if op == 17 {
    if sg { ov = ((a < 0) != (b < 0)) and ((s < 0) != (a < 0)) } else { ov = ct_ult(a, b) }
  }
  if op == 18 {
    if sg { ov = ct_smulov(a, b) } else { ov = ct_umulov(a, b) }
  }
  if ov { return true }
  if ct_width(w) < 64 { return not ct_fits(w, s) }
  false
}
## The integer type name a `comptime for` range-bound operation runs in: sema's record of the node
## (`ir::sty_get_cur`; a literal-only bound took the native signed default, `sema_vty_range`), as the
## `ct_*` judgement above spells it. `None` where sema recorded no integer type (a `typeinfo` member
## count, #1260): there the guard has no type to judge an overflow in.
pub ct_bound_w := fn(e : ptr(Expr)) -> Option(str) {
  t : ir::VTy = ir::sty_get_cur(e)
  if not ir::vty_is_int(t) { return Option(str).None }
  g : ir::Sgn = t.sg
  sg := ir::sgn_eq(g, ir::Sgn.SgS)
  if sg and t.bytes == 1 { return Option(str).Some("i8") }
  if sg and t.bytes == 2 { return Option(str).Some("i16") }
  if sg and t.bytes == 4 { return Option(str).Some("i32") }
  if sg and t.bytes == 8 { return Option(str).Some("i64") }
  if t.bytes == 1 { return Option(str).Some("u8") }
  if t.bytes == 2 { return Option(str).Some("u16") }
  if t.bytes == 4 { return Option(str).Some("u32") }
  if t.bytes == 8 { return Option(str).Some("u64") }
  Option(str).None
}
## The verdict of one `comptime for` range-bound operation's CT-12 guard (Comptime §2.6): it may be
## performed, or it fails as a checked overflow, or it divides by zero. Both folders decide on it with
## an exhaustive `match`.
pub RangeGuard := enum { RgPass, RgOverflow, RgDivZero, RgDivOverflow }
## The SIGNED minimum of the recorded type `w`, at EVERY width including the native one — which is
## where `narrow_signed_min` answers 0 by design (it exists to keep each emitter's native arm
## byte-unchanged). A comptime guard has no emitter to keep byte-stable and must catch the native
## `MIN / -1` too, so it reads this. An unsigned `w` has no signed minimum: 0, which no dividend
## that is a MIN can equal. Follows `ct_wrap`'s explicit-per-width style, not a computed shift.
ct_signed_min := fn(w : str) -> i64 {
  if not ct_signed(w) { return 0 }
  if w == "i8" { return 0 - 128 }
  if w == "i16" { return 0 - 32768 }
  if w == "i32" { return 0 - 2147483648 }
  ## i64 / isize / an unrecognized name read as the native signed word (ct_width's own reading).
  ## `0 - MIN` is itself the overflow, so the minimum is built in two steps, as everywhere here.
  0 - 9223372036854775807 - 1
}
## Does a checked `a <op> b` overflow the recorded type `w`? No recorded type, no judgement: false.
ct_bound_ovf := fn(op : u8, a : i64, b : i64, w : Option(str)) -> bool {
  match w { Some(t) => { ct_arith_ovf(op, a, b, t) }; None => { false } }
}
## The CT-12 guard of one `comptime for` range-bound operation (Comptime §2.6), ONE place for both
## folders. `w` is the operation's type (`ct_bound_w`), `chk` false inside `unchecked`. A zero divisor
## fails in both modes (hardware-defined, #684); a checked `+ - *` fails when the exact result does
## not fit `w` (#1234) — never a wrapped bound.
pub ct_range_guard := fn(op : u8, lv : i64, rv : i64, w : Option(str), chk : bool) -> RangeGuard {
  if (op == 19 or op == 29) and rv == 0 { return RangeGuard.RgDivZero }
  if chk and (op == 16 or op == 17 or op == 18) and ct_bound_ovf(op, lv, rv, w) { return RangeGuard.RgOverflow }
  ## `MIN / -1` and, under `unchecked`, `MIN % -1`: a DIVISION OVERFLOW at comptime. Comptime §2.6
  ## is explicit that these remain a diagnostic INSIDE `unchecked` too — "the evaluator has no
  ## hardware behaviour to reproduce and I11 forbids inventing one" — so unlike every other guard in
  ## this family the `chk` flag does NOT release them. Before this, neither op was guarded here at
  ## all and the fold ran the host's `idiv`: the compiler died with SIGFPE (rc 136), no message, no
  ## location (#1233). A CHECKED `MIN % -1` is NOT in the checked-overflow set — §6.1 says it yields
  ## `0`, representable at every width — so it passes and folds to 0, exactly as run time now does.
  ## No recorded type means the fold works on the native signed word (`ct_bound_wrap`'s own reading),
  ## so it is guarded as native rather than let through.
  if (op == 19 or op == 29) and rv == 0 - 1 {
    mut signed_min : i64 = 0 - 9223372036854775807 - 1
    match w { Some(t) => { signed_min = ct_signed_min(t) }; None => {} }
    if signed_min != 0 and lv == signed_min {
      if op == 19 { return RangeGuard.RgDivOverflow }
      if not chk { return RangeGuard.RgDivOverflow }
    }
  }
  RangeGuard.RgPass
}
## The const arithmetic of a `comptime for` range bound, ONE place for both folders (x86
## `ctfold::comptime_range_bound_at` and the twins' `comp_range_bound_at`, #696): `+ - * / %` over two
## folded operands, the same op set as `global_init_value`. Any other op is not a bound: `None`.
## An operation whose guard fails (`ct_range_guard`) is never performed: `None`, so it is refused,
## never a wrapped or 0 bound (Comptime §2.6, #684, #1234).
pub ct_range_arith := fn(op : u8, lv : i64, rv : i64, w : Option(str), chk : bool) -> Option(i64) {
  g : RangeGuard = ct_range_guard(op, lv, rv, w, chk)
  match g {
    RgPass => { ct_range_perform(op, lv, rv, w) }
    RgOverflow | RgDivZero | RgDivOverflow => { Option(i64).None }
  }
}
## Perform a bound operation whose guard passed. Any op outside `+ - * / %` is not a bound: `None`.
## A `+ - *` result is wrapped to `w`'s width (#1271): under `unchecked` its two's-complement wrap
## "evaluate[s] normally" (Comptime §2.6), as at run time, so a narrow bound never carries a pattern
## its type cannot hold into the next step's guard. A checked result passed its guard, so it already
## fits and the wrap leaves it unchanged.
ct_range_perform := fn(op : u8, lv : i64, rv : i64, w : Option(str)) -> Option(i64) {
  mut v := 0
  if op == 16 { v = ct_bound_wrap(w, unchecked (lv + rv)) }
  if op == 17 { v = ct_bound_wrap(w, unchecked (lv - rv)) }
  if op == 18 { v = ct_bound_wrap(w, unchecked (lv * rv)) }
  if op == 19 { v = ct_bound_div(w, lv, rv) }
  if op == 29 { v = ct_bound_rem(w, lv, rv) }
  if op == 16 or op == 17 or op == 18 or op == 19 or op == 29 { return Option(i64).Some(v) }
  Option(i64).None
}
## Does a bound's `/ %` divide UNSIGNED? Yes when sema recorded an unsigned type for the operation
## (Types §3.2, Concurrency §6.5: the operands' interpretation selects the operation). No recorded
## type: the fold works on the native signed word (`ct_bound_wrap`'s own reading), so signed.
ct_bound_unsigned := fn(w : Option(str)) -> bool {
  match w { Some(t) => { not ct_signed(t) }; None => { false } }
}
## A bound's `/` whose guard passed (the divisor is not 0, and not `-1` under a signed `MIN`). An
## unsigned one divides the patterns as `u64`: a `u64` `(2^64 - 1) / 2^62` is 3, where the signed
## divide of the same patterns answered 0, and `2^63 / (2^64 - 1)` is 0, where it was the host's
## faulting `idiv(MIN, -1)` (#1493).
ct_bound_div := fn(w : Option(str), lv : i64, rv : i64) -> i64 {
  if ct_bound_unsigned(w) { return ct_bound_udiv(lv, rv, false) }
  unchecked (lv / rv)
}
## A bound's `%` whose guard passed. Unsigned: the `u64` remainder, so `5 % (2^64 - 1)` is 5 (#1493).
## Signed: `MIN % -1` is answered, not divided — §6.1 says it is `0` and the host's `idivq` FAULTS on
## it (`#DE`, appendix §2), so performing it would kill the compiler with SIGFPE on x86_64 (#1233).
## The remainder of any signed value by `-1` is `0`, so the answer is written directly and the
## divide is never executed (the same shape as the x86_64 run-time fix in #1487). The shortcut is
## signed-only: an unsigned divisor whose pattern reads as `-1` is `2^64 - 1`, not `-1`.
ct_bound_rem := fn(w : Option(str), lv : i64, rv : i64) -> i64 {
  if ct_bound_unsigned(w) { return ct_bound_udiv(lv, rv, true) }
  if rv == 0 - 1 { return 0 }
  unchecked (lv % rv)
}
## The unsigned quotient (`rem` false) or remainder (`rem` true) of two bound patterns read as `u64`.
## Narrow unsigned bounds are wrapped non-negative, so only a `u64`/`usize` pattern with its high bit
## set divides differently from the signed reading. The divisor is not 0: the guard passed.
ct_bound_udiv := fn(lv : i64, rv : i64, rem : bool) -> i64 {
  ## unchecked-ok: the fold carries every bound as an `i64` pattern; an unsigned operand is reread as `u64`
  lu : u64 = unchecked bitcast(u64, lv)
  ## unchecked-ok: as above, the divisor's pattern reread as `u64`
  ru : u64 = unchecked bitcast(u64, rv)
  mut q : u64 = lu / ru
  if rem { q = lu % ru }
  ## unchecked-ok: the `u64` result carried back as the fold's `i64` pattern
  unchecked bitcast(i64, q)
}
## `v` wrapped to the width of a bound's recorded type; unchanged where sema recorded none (the fold
## then works on the native `i64` word).
ct_bound_wrap := fn(w : Option(str), v : i64) -> i64 {
  match w { Some(t) => { ct_wrap(t, v) }; None => { v } }
}
## The two's-complement wrap of the pattern `v` to the type `t`: its low `ct_width(t)` bits, zero-
## extended for an unsigned `t` and sign-extended for a signed one. A native-width `t` keeps all 64.
ct_wrap := fn(t : str, v : i64) -> i64 {
  wd : i64 = ct_width(t)
  if wd >= 64 { return v }
  ## unchecked-ok: the fold's `i64` pattern reread as `u64`, so the shifts below are logical
  vu : u64 = unchecked bitcast(u64, v)
  mut lo : u64 = 0
  if wd == 8 { lo = shr(shl(vu, 56), 56) }
  if wd == 16 { lo = shr(shl(vu, 48), 48) }
  if wd == 32 { lo = shr(shl(vu, 32), 32) }
  ## unchecked-ok: the low `wd` bits (`wd` <= 32) are below 2^32, so the pattern is exact as `i64`
  r : i64 = unchecked bitcast(i64, lo)
  if not ct_signed(t) { return r }
  mut half : i64 = 128
  if wd == 16 { half = 32768 }
  if wd == 32 { half = 2147483648 }
  if r < half { return r }
  ## The sign bit is set: the value is `r - 2^wd` (`half + half` = 2^wd, at most 2^32, exact).
  r - (half + half)
}

## §8 `@niche` — is the type span `[s, s+n)` a NICHE-FOLDED `Option(ptr(T))`? The spec-flagship folded
## enum (Types §6.2/§8, Memory §4.2): `Option(T)` adds one `None` variant and folds it into the
## payload's null niche IFF `T` provides one; a `ptr(T)` provides the all-zero (null) pattern
## (MEM-8, non-null pointer). So `Option(ptr(T))` is exactly POINTER-WIDTH — ONE word, no
## discriminant: `None` = 0, `Some(p)` = the pointer `p`, and a `match` tests `word == 0` for `None`.
## True ONLY when the base name is `Option` AND its first type-argument's base name is `ptr`. EVERY
## other enum — including `Option(u64)` / `Option(str)` — stays the ordinary `[disc, payload]` layout,
## byte-identical. Keyed off a FULL span carrying the parenthesized arg (`Option(ptr(u64))`, e.g. a
## local's source-recovered declared type via `local_type_span`, or a `size(...)` type expr). A BARE
## `Option` span (as an enum LITERAL `Option.Some(...)` carries — the base is followed by `.`, not
## `(`) has no top-level type-arg → `typearg_at` returns `{0,0}` → false, so a non-folded enum local's
## slot span (bare `Option`) is never mistaken for folded. This is ONE general layout rule (§6.2),
## `Option` unprivileged — the folding is read from the payload's declared niche, no compiler run.
pub is_niche_folded := fn(src : ptr(u8), s : usize, n : usize) -> bool {
  bn := base_type_name(src, s, n)
  if bn.n == 0 { return false }
  if str_at((src + bn.s), bn.n) != "Option" { return false }
  ta := typearg_at(src, bn.s, bn.n, 0)
  if ta.n == 0 { return false }
  tab := base_type_name(src, ta.s, ta.n)
  if tab.n == 0 { return false }
  str_at((src + tab.s), tab.n) == "ptr"
}

## S2 boundary for the prelude bool niche. The constructive `@niche` producer is S6; until then a
## size fold over `Option(bool)` must reject rather than report the ordinary tag+payload word fallback.
pub is_bool_niche_pending := fn(src : ptr(u8), s : usize, n : usize) -> bool {
  bn := base_type_name(src, s, n)
  if bn.n == 0 or str_at((src + bn.s), bn.n) != "Option" { return false }
  ta := typearg_at(src, bn.s, bn.n, 0)
  if ta.n == 0 { return false }
  tb := base_type_name(src, ta.s, ta.n)
  tb.n != 0 and str_at((src + tb.s), tb.n) == "bool"
}

## NESTED-GENERIC-STRUCT tier — the EFFECTIVE (substituted) type span of a field `[fdts, fdtl)` of a
## struct INSTANCE whose type reference is `[sns, snl)`. When the struct is a GENERIC decl and the
## field's declared type is one of its type-PARAMETERS (`v : T`), substitute the instance's matching
## type-argument (re-parsed from `src` after the base head via `typearg_at`, the same recovery the
## enum path uses). Returns the field's OWN declared type unchanged when: the struct is not generic,
## the field is not a param, there are no type-args in source (a bare-name reference — a declaration
## context, `max_agg_words_all`, etc.), OR — the GATE — the type-arg is a SCALAR. The scalar gate is
## what keeps single-level generic aggregate layout (`Box(u64)`, `Vec(u64)`, `Slice(u64)`)
## BYTE-IDENTICAL: a scalar type-arg sizes as one word exactly like the unsubstituted param `T`, so
## leaving it unsubstituted is a no-op for layout. Only an AGGREGATE type-arg (struct/enum/str) —
## which sizes to >1 words — changes the answer, and only there does the nested-generic layout need
## the substitution. The returned span is the type-arg's BASE name (points into `src` at the arg, so
## a further nested substitution reads ITS args), so downstream `struct_decl_of` resolves it directly.
pub subst_field_ty := fn(decls : ptr(rt::Vec), src : ptr(u8), sns : usize, snl : usize, fdts : usize, fdtl : usize, a : rt::Arena) -> LSpan {
  ## STRIP `(…)` type-args for the instance-decl LOOKUP so a parenthesized generic-struct span
  ## (`Slice(u8)`, reached recursively when sizing a generic-struct FIELD) resolves its decl and its
  ## generic-ness — the FULL span is kept below (`base_type_name` at the `typearg_at` read) to
  ## recover the instance's own type-args.
  sbn0 := base_type_name(src, sns, snl)
  di := struct_decl_of(decls, src, sbn0.s, sbn0.n)
  if di < 0 { return LSpan(s = fdts, n = fdtl) }
  d := deref(decl_at(Decl, rt::vec_get(deref(decls), usize(di))))
  if d.is_generic == false { return LSpan(s = fdts, n = fdtl) }
  pos := param_pos(decls, usize(di), src, fdts, fdtl, a)
  if pos < 0 { return LSpan(s = fdts, n = fdtl) }
  base := base_type_name(src, sns, snl)
  ta := typearg_at(src, base.s, base.n, usize(pos))
  if ta.n == 0 { return LSpan(s = fdts, n = fdtl) }
  bta := base_type_name(src, ta.s, ta.n)
  ## GATE (see doc): only an AGGREGATE type-arg changes layout; a scalar stays the un-substituted param.
  if struct_decl_of(decls, src, bta.s, bta.n) >= 0 { return LSpan(s = bta.s, n = bta.n) }
  if enum_decl_of(decls, src, bta.s, bta.n) >= 0 { return LSpan(s = bta.s, n = bta.n) }
  if str_at((src + bta.s), bta.n) == "str" { return LSpan(s = bta.s, n = bta.n) }
  LSpan(s = fdts, n = fdtl)
}

## COMPTIME-VALUE-GENERIC tier (TYP-10 slice A; Comptime §10 `comptime param`, §1 "an array
## length") — the array field `[T; <expr>]` of a generic type-FUNCTION (`uint := fn(comptime N :
## u64) -> type { struct { words : [u64; N/64] } }`) carries a length EXPRESSION referencing the
## comptime VALUE parameter, which the parser marks with `wsize == 0` (the computed-length
## sentinel; an int-literal length keeps its value, so every pre-existing field is unchanged).
## `ct_arr_len` folds that expression against the INSTANCE's comptime-value bindings: a parameter
## name maps (by `param_pos` over the desugared decl's `Param` list) to the instantiation's value
## argument, re-read from the source right after the instance head (`uint(192)` → `192`, the
## proven `typearg_at` recovery). Supported shape, kept tightly scoped: term (op term)* with
## left-to-right `+ - * / %`, a term being a decimal literal or a parameter name. Returns 0 when
## the field type span holds no `; <expr>` (not an array field). Fail-LOUD, never silently wrong:
## an unknown parameter name, a missing / non-literal value argument (`uint(n)` with a variable),
## a zero divisor, and a non-positive result (`uint(0)`) are compile-time panics.
##
## COMPTIME-VALUE BINDING for a generic-OPERATOR expansion (TYP-10 slice B; Comptime §10).
## While a routed generic operator's body expands at a call site (`a + b` over `uint(192)`),
## the operator's comptime VALUE parameter (`N` in
## `@inline + := fn(comptime N : u64, a : uint(N), b : uint(N)) -> uint(N)`) is BOUND to the
## operand instance's value argument (`192`), so layout reads of the operator's OWN source
## spans (`uint(N)` — a NON-literal value argument, which alone would be the slice-A
## "must be an integer literal" panic) fold against it: the param words of `a : uint(N)`,
## a body local `r : uint(N)`, the `-> uint(N)` return, all size as `uint(192)`. A small
## explicit STACK (a nested generic-operator expansion re-binds) pushed/popped around each
## expansion; depth 0 outside, so every pre-existing (slice-A) read is byte-identical.
mut _ctb_ns : [usize; 8] = [0; 8]
mut _ctb_nl : [usize; 8] = [0; 8]
mut _ctb_val : [usize; 8] = [0; 8]
mut _ctb_depth : usize = 0

pub ct_bind_push := fn(ns : usize, nl : usize, val : usize) {
  if _ctb_depth >= 8 { panic("selfhost: generic-operator comptime binding stack overflow (nesting deeper than 8)") }
  _ctb_ns[_ctb_depth] = ns
  _ctb_nl[_ctb_depth] = nl
  _ctb_val[_ctb_depth] = val
  _ctb_depth += 1
}
pub ct_bind_pop := fn() {
  if _ctb_depth > 0 { _ctb_depth -= 1 }
}
pub ct_bind_depth := fn() -> usize { _ctb_depth }
## The value the INNERMOST active binding gives the comptime parameter named `[ids, ids+idn)`,
## else -1 (no active binding, or a different parameter name).
pub ct_bound_value := fn(src : ptr(u8), ids : usize, idn : usize) -> i64 {
  if _ctb_depth == 0 { return -1 }
  bd := _ctb_depth - 1
  if streq(src, _ctb_ns[bd], _ctb_nl[bd], ids, idn) { return i64(_ctb_val[bd]) }
  -1
}

## Resolve ONE comptime-parameter name `[ids, ids+idn)` (a term of a computed array-length
## expression) to its VALUE under the instance `[base_s, base_n)`'s comptime-value argument (the
## instantiation's argument re-read from the source right after the head, via `typearg_at`).
## Returns -1 for a BARE-name reference (the declaration context — `max_agg_words_all` sizes every
## struct decl, including the generic one itself, whose head has no `(args)` after it in source;
## mirrors `subst_field_ty`'s bare-name fallthrough — the field then contributes 0 words). Fail-
## LOUD on an unknown parameter name / a non-literal argument (`uint(n)` with a variable).
## Factored out of `ct_arr_len` so the panics + the early return sit at SHALLOW depth — a
## control-flow exit nested inside the evaluator's loop is not a lowerable shape under the
## self-host lower (it hung the build).
pub ct_param_value := fn(decls : ptr(rt::Vec), src : ptr(u8), di : i64, base_s : usize, base_n : usize, ids : usize, idn : usize, a : rt::Arena) -> i64 {
  if di < 0 { panic("selfhost: a computed array length `[T; <expr>]` names a comptime parameter, but the enclosing type is not a resolved struct decl") }
  pos := param_pos(decls, usize(di), src, ids, idn, a)
  if pos < 0 { panic("selfhost: an array-length expression may only name a `comptime` parameter of the enclosing type-function (e.g. `[u64; N/64]` with `comptime N : u64`)") }
  ta := typearg_at(src, base_s, base_n, usize(pos))
  if ta.n == 0 { return -1 }              ## declaration context: no value argument to bind
  tb := bytes(str_at((src + ta.s), ta.n))
  mut k : usize = 0
  mut v : usize = 0
  mut badarg := false
  while k < ta.n {
    db := tb[k]
    if db >= 48 and db <= 57 { v = v * 10 + usize(db - 48) }
    if db < 48 or db > 57 { badarg = true }
    k += 1
  }
  if badarg {
    ## TYP-10 slice B: the value argument is not a literal — inside a GENERIC-OPERATOR expansion
    ## it may BE the bound comptime parameter itself (the operator's own `uint(N)` spans). Resolve
    ## it against the innermost active binding; anything else stays the slice-A loud reject.
    bv := ct_bound_value(src, ta.s, ta.n)
    if bv >= 0 { return bv }
    panic("selfhost: a comptime VALUE argument must be an integer literal (`uint(192)`, not `uint(n)`)")
  }
  i64(v)
}

pub ct_arr_len := fn(decls : ptr(rt::Vec), src : ptr(u8), sns : usize, snl : usize, fdts : usize, fdtl : usize, a : rt::Arena) -> usize {
  ## Read via `bytes(str)[i]` (a Slice(u8) byte view) — the same idiom as `parse_arr_len`.
  bs := bytes(str_at((src + fdts), fdtl))
  ## locate the `;` (byte 59) opening the length expression, and the `]` (byte 93) closing it
  mut i : usize = 0
  mut sp : usize = 0
  mut found := false
  while i < fdtl {
    if bs[i] == 59 { sp = i + 1; found = true }
    i += 1
  }
  if found == false { return 0 }
  mut e := fdtl
  mut j := sp
  mut escan := true
  while escan and j < fdtl {
    if bs[j] == 93 { e = j; escan = false } else { j += 1 }
  }
  ## TYP-10 slice C: canonicalize a TYPE-ALIAS instance span (`u128`) to the alias's full RHS span
  ## (`uint(128)`) BEFORE the base-head / value-argument reads — a bare use-site alias name carries
  ## no `(args)`, so `typearg_at` (inside `ct_param_value`) must point at the alias decl's RHS.
  inst := alias_rhs(decls, src, sns, snl)
  base := base_type_name(src, inst.s, inst.n)
  di := struct_decl_of(decls, src, base.s, base.n)
  mut p := sp
  mut acc : usize = 0
  mut op : u8 = 43                        ## the pending operator ('+' folds the first term)
  mut any := false
  mut bare := false                       ## a declaration-context reference (field → 0 words)
  mut divided := false                    ## a `/`-fold occurred → the `uint(N)` = `[u64; N/64]` decomposition
  mut err := 0                            ## 1 malformed term, 2 non-positive, 3 zero divisor, 4 malformed operator, 5 inexact division
  mut scanning := true
  ## every dispatch below is an INDEPENDENT `if` (guard-then-act, no `else`), and every error /
  ## early exit is a FLAG folded after the loop — a control-flow exit nested inside the loop is
  ## not a lowerable shape under the self-host lower (see `ct_param_value`).
  while scanning {
    while p < e and bs[p] == 32 { p += 1 }
    if p >= e { scanning = false }
    if p < e {
      cb := bs[p]
      mut tval : usize = 0
      mut isid := false
      if cb >= 48 and cb <= 57 {
        while p < e and bs[p] >= 48 and bs[p] <= 57 { tval = tval * 10 + usize(bs[p] - 48); p += 1 }
      }
      if (cb >= 65 and cb <= 90) or (cb >= 97 and cb <= 122) or cb == 95 { isid = true }
      if isid == false and (cb < 48 or cb > 57) { err = 1; scanning = false }
      if isid {
        ids := p
        mut adv := true
        while adv {
          if p >= e { adv = false }
          if p < e {
            ib := bs[p]
            mut idc := false
            if (ib >= 65 and ib <= 90) or (ib >= 97 and ib <= 122) or (ib >= 48 and ib <= 57) or ib == 95 { idc = true }
            if idc { p += 1 }
            if idc == false { adv = false }
          }
        }
        idn := p - ids
        pv := ct_param_value(decls, src, di, base.s, base.n, fdts + ids, idn, a)
        if pv < 0 { bare = true; scanning = false }
        if pv >= 0 { tval = usize(pv) }
      }
      if err == 0 and bare == false {
        if op == 43 { acc = unchecked (acc + tval) }
        if op == 45 { if tval > acc { err = 2 } }
        if op == 45 and err == 0 { acc = acc - tval }
        if op == 42 { acc = unchecked (acc * tval) }
        if op == 47 { if tval == 0 { err = 3 } }
        ## TYP-10 ADMISSIBILITY (slice C): an INEXACT comptime division (`N/64` with N = 100) must
        ## fail LOUD — silently laying out trunc(N/64) words would mint a narrower type
        ## masquerading as N bits (a silent miscompile).
        if op == 47 and err == 0 { if acc % tval != 0 { err = 5 } }
        if op == 47 and err == 0 { acc = acc / tval; divided = true }
        if op == 37 { if tval == 0 { err = 3 } }
        if op == 37 and err == 0 { acc = acc % tval }
        if err != 0 { scanning = false }
        any = true
      }
      if err == 0 and bare == false {
        while p < e and bs[p] == 32 { p += 1 }
        if p >= e { scanning = false }
        if p < e {
          ob := bs[p]
          op = ob
          p += 1
          if ob != 43 and ob != 45 and ob != 42 and ob != 47 and ob != 37 { err = 4; scanning = false }
        }
      }
    }
  }
  if err == 1 { panic("selfhost: malformed comptime array-length expression in `[T; <expr>]` — a term is an integer literal or a comptime parameter name") }
  if err == 2 { panic("selfhost: a comptime array length must be POSITIVE") }
  if err == 3 { panic("selfhost: division by zero in a comptime array-length expression") }
  if err == 4 { panic("selfhost: malformed comptime array-length expression in `[T; <expr>]` — expected one of `+ - * / %` between terms") }
  if err == 5 { panic("selfhost: inexact division in a comptime array-length expression — `uint(N)` admits only a POSITIVE MULTIPLE OF 64 (`uint(100)` would truncate to 1 word, a narrower type masquerading as N bits)") }
  if bare { return 0 }
  ## TYP-10 ADMISSIBILITY: `uint(N)` decomposes to `[u64; N/64]`; `uint(0)` folds `0/64` to 0 — NOT a
  ## valid width (a POSITIVE multiple of 64 is required) — so a DIVISION that yields 0 must FAIL LOUD.
  ## A ZERO-length array `[T; 0]` (spec Types §6.5), by contrast, folds a bare literal `0` (no division)
  ## and is a spec-legal zero-sized type (size 0, 0 words). Gating the positivity reject on `divided`
  ## keeps `uint(0)` loud while admitting `[T; 0]`. NEUTRAL: no `src/`/`lib/` field folds to 0 either way.
  if any and acc == 0 and divided { panic("selfhost: a comptime array length must be POSITIVE (`uint(0)` or a zero-valued expression is not a valid fixed-array length)") }
  acc
}

## The EFFECTIVE word-size of a struct field with parser `wsize`: the `wsize` itself, or — when it
## is 0 (the computed-length sentinel above) — the `[T; <expr>]` length folded against the
## INSTANCE's comptime-value bindings. `sns`/`snl` is the instance type reference (its value
## arguments sit in the source right after the head). Drop-in at every `fd.wsize` layout read.
pub eff_field_wsize := fn(decls : ptr(rt::Vec), src : ptr(u8), sns : usize, snl : usize, fdts : usize, fdtl : usize, wsize : usize, a : rt::Arena) -> usize {
  if wsize != 0 { return wsize }
  ct_arr_len(decls, src, sns, snl, fdts, fdtl, a)
}

## The words one of the `np` payload values of a variant owns, being `w` words itself: a lone value its own,
## each of several exactly one, whatever its size. The writer of a global's cells and the arm that binds the
## values both ask here.
pub enum_payload_own_words := fn(np : usize, w : usize) -> usize {
  if np > 1 { return 1 }
  w
}

## The payload WORD count of an enum INSTANCE whose head span is `[s, s+n)` — the generic-aware
## dual of `enum_max_arity`. For a NON-generic enum it is exactly `enum_max_arity` (drop-in). For a
## GENERIC enum (`Result := fn(T,E)->type{enum{Ok(T),Err(E)}}`) it SUBSTITUTES the instance's
## type-args (re-parsed from the source after the head via `typearg_at`) for the variant payload
## params: a single payload of type `T` at param position `k` is sized as the k-th type-arg's words
## (`Ok(Ty)` → `struct_words(Ty)=3`), fixing the field-COUNT sizing that truncated it (the
## `check`/sema crash). A concrete (non-param) payload keeps its own `agg_words`. `{s,n}` is the
## HEAD only (`Result`), so `enum_decl_of` resolves normally; the args live in `src` after it.
pub enum_inst_words := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize, a : rt::Arena) -> usize {
  ## STRIP `(…)` type-args for the decl lookup so a nested type-arg `Option(u64)` resolves the
  ## `Option` decl. `typearg_at` consumes the HEAD span, so normalize a recursively returned full
  ## type-argument (`Result(u64, E)`) back to `ebn.n` before reading its own `(…)` list; otherwise
  ## the nested instance silently falls back to the generic parameter arity and loses payload words.
  ## A bare alias name carries no `(T, E)` suffix at the use site. Recover the recorded generic
  ## RHS before reading type arguments, so `R := Result(u64, E)` sizes like `Result(u64, E)`.
  ## The recovered span is then resolved QUALIFIED: an alias may name `mod::Result`, and matching by
  ## tail name alone would pick whichever same-named decl came first.
  ar := alias_rhs(decls, src, s, n)
  mut inst_s := s
  mut inst_n := n
  if ar.n != 0 { inst_s = ar.s; inst_n = ar.n }
  ebn := base_type_name(src, inst_s, inst_n)
  di := qualified_enum_decl_of(decls, src, ebn.s, ebn.n)
  if di < 0 { return 0 }
  d := deref(decl_at(Decl, rt::vec_get(deref(decls), usize(di))))
  if d.is_generic == false { return enum_max_arity_of_decl(decls, src, usize(di), a) }
  mut f := d.fields_head
  mut mx : usize = 0
  loop {
    match f {
      Some(fq) => {
        fd := deref(fld_p(fq))
        mut pw := fd.arity
        if fd.arity == 1 {
          pos := param_pos(decls, usize(di), src, fd.ts, fd.tl, a)
          if pos >= 0 {
            ta := typearg_at(src, ebn.s, ebn.n, usize(pos))
            if ta.n > 0 { pw = agg_words(decls, src, ta.s, ta.n, a) }
          } else {
            pw = agg_words(decls, src, fd.ts, fd.tl, a)
          }
        }
        if pw > mx { mx = pw }
        f = fd.next
      }
      None => { break }
    }
  }
  mx
}

## The PAYLOAD words a value of the enum type named at `[s, n]` occupies on the backends that lay it
## out in machine words: the instance's own count (`enum_inst_words`), which reads the type arguments
## that follow the head, so `Result(u64, E)` counts the words of `E` and not the one word of its
## parameter (#2217). Never less than the declaration's count, which is all a bare head can answer.
pub enum_payload_words := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize, a : rt::Arena) -> usize {
  iw := enum_inst_words(decls, src, s, n, a)
  dw := enum_max_arity(decls, src, s, n, a)
  if iw > dw { return iw }
  dw
}

## The (substituted) TYPE-name span of the FIRST payload of variant `[vs, vn)` of the enum whose
## head span is `[es, en)`; `{0,0}` for a nullary variant / unknown. For a GENERIC enum a payload
## of a type-PARAM (`Ok(T)`) resolves to the instance's corresponding type-arg (`Ty`, via
## `typearg_at`). The match-binding uses this to decide a payload's kind: a struct/enum result →
## bind the payload BY-REFERENCE (an aggregate), a scalar → by value. (Only the first payload is
## captured by the parser, so multi-payload variants report their first — fine for the
## single-aggregate-payload case this targets; a multi-scalar variant like `Bin(u8,…)` is a scalar.)
pub variant_payload_type := fn(decls : ptr(rt::Vec), src : ptr(u8), es : usize, en : usize, vs : usize, vn : usize, a : rt::Arena) -> LSpan {
  ## STRIP `(…)` type-args for the decl lookup so a parenthesized instance span (`Option(u64)`, or the
  ## nested `Option(Option(u64))`) resolves its enum decl; keep the FULL span for `typearg_at`.
  ar := alias_rhs(decls, src, es, en)
  mut inst_s := es
  mut inst_n := en
  if ar.n != 0 { inst_s = ar.s; inst_n = ar.n }
  ebn := base_type_name(src, inst_s, inst_n)
  di := enum_decl_of(decls, src, ebn.s, ebn.n)
  if di < 0 { return LSpan(s = 0, n = 0) }
  d := deref(decl_at(Decl, rt::vec_get(deref(decls), usize(di))))
  mut f := d.fields_head
  ## SCALAR accumulators (not a `mut res : LSpan` reassigned in the loop — the lean-lower
  ## struct-local-in-loop miscompile; see `typearg_at`). Build the `LSpan` once at return.
  mut rs := 0
  mut rn := 0
  loop {
    match f {
      Some(fq) => {
        fd := deref(fld_p(fq))
        if streq(src, fd.ns, fd.nl, vs, vn) and fd.arity >= 1 {
          rs = fd.ts
          rn = fd.tl
          if d.is_generic {
            pos := param_pos(decls, usize(di), src, fd.ts, fd.tl, a)
            if pos >= 0 {
              ta := typearg_at(src, ebn.s, ebn.n, usize(pos))
              if ta.n > 0 { rs = ta.s; rn = ta.n }
            }
          }
        }
        f = fd.next
      }
      None => { break }
    }
  }
  LSpan(s = rs, n = rn)
}

## The payload type as seen by a SINGLE binding `p` (`match e { E::V(p) => … }` / `display`'s
## `T.(var)(p)`): for a 1-component variant, the component type (`variant_payload_type`); for a
## MULTI-component variant `V(T0, T1, …)`, the whole balanced `(T0, T1, …)` list as a TUPLE span
## (recovered from source right after the variant name). Binding `p` to the tuple span lets a
## multi-component payload render/route through the tuple machinery (a tuple type-arg). Generic
## multi-component variants are not substituted here (the common non-generic case is covered).
pub variant_payload_span := fn(decls : ptr(rt::Vec), src : ptr(u8), es : usize, en : usize, vs : usize, vn : usize, a : rt::Arena) -> LSpan {
  ## STRIP `(…)` type-args for the decl lookup (a parenthesized instance span resolves its enum decl).
  ebns := base_type_name(src, es, en)
  di := enum_decl_of(decls, src, ebns.s, ebns.n)
  if di < 0 { return LSpan(s = 0, n = 0) }
  d := deref(decl_at(Decl, rt::vec_get(deref(decls), usize(di))))
  mut f := d.fields_head
  mut rs := 0
  mut rn := 0
  loop {
    match f {
      Some(fq) => {
        fd := deref(fld_p(fq))
        if streq(src, fd.ns, fd.nl, vs, vn) and fd.arity >= 2 {
          ## MULTI-component `V(T0, …, TN)` — the `(…)` list sits right after the variant name; capture
          ## the balanced-paren span as a TUPLE type. Scan to `(`, then forward at paren depth to the `)`.
          mut p := (fd.ns + fd.nl)
          while str_at((src + p), 1) != "(" { p = p + 1 }
          op := p
          mut depth := 0
          mut i := p
          mut cl := p
          mut go := true
          while go {
            c := str_at((src + i), 1)
            if c == "(" { depth = depth + 1 }
            else if c == ")" {
              depth = depth - 1
              if depth == 0 { cl = i; go = false }
            }
            i += 1
          }
          rs = op
          rn = cl - op + 1
        }
        f = fd.next
      }
      None => { break }
    }
  }
  if rn != 0 { return LSpan(s = rs, n = rn) }
  ## 1-component (or unit): fall back to the single-type view (handles the generic substitution).
  variant_payload_type(decls, src, es, en, vs, vn, a)
}

## #768 / #858 — what binding `bi` (0-based) of a match arm over variant `[vs, vn)` that binds `nbind`
## names POINTS AT: the pointee span when its declared type is `ptr(T)` / `ptr(mut T)`, else `{0,0}`.
## The component type is read in FULL from the variant's own `( … )` group in source: the parser keeps
## only the HEAD token of a payload type in the `FieldDecl` (`B(ptr(N))` records `ptr`), so
## `variant_payload_type` sees a pointee only when a generic instance substitutes the whole argument
## (`Option(ptr(N))`'s `Some`, #768). An ordinary enum's `ptr(N)` came back as the bare `ptr`, a binding
## typed from it had no pointee, and `deref(q).f` read 0 (#858). In a generic enum a component that is a
## type parameter (`Some(T)` at `T = ptr(N)`) or a pointer to one (`B(ptr(T))` at `T = N`) resolves
## through the instance's type argument. One name over a multi-component variant binds a tuple, not a
## component, so a binding count that differs from the variant's arity answers `{0,0}`.
pub variant_bind_pointee := fn(decls : ptr(rt::Vec), src : ptr(u8), es : usize, en : usize, vs : usize, vn : usize, nbind : usize, bi : usize, a : rt::Arena) -> LSpan {
  z := LSpan(s = 0, n = 0)
  ar := alias_rhs(decls, src, es, en)
  mut inst_s := es
  mut inst_n := en
  if ar.n != 0 { inst_s = ar.s; inst_n = ar.n }
  ebn := base_type_name(src, inst_s, inst_n)
  di := enum_decl_of(decls, src, ebn.s, ebn.n)
  if di < 0 { return z }
  d := deref(decl_at(Decl, rt::vec_get(deref(decls), usize(di))))
  mut f := d.fields_head
  loop {
    match f {
      Some(fq) => {
        fd := deref(fld_p(fq))
        if streq(src, fd.ns, fd.nl, vs, vn) and fd.arity >= 1 {
          if nbind != fd.arity or bi >= nbind { return z }
          ## The `( … )` group opens right after the variant name; `typearg_at` reads component `bi` of it.
          mut op := fd.ns + fd.nl
          while str_at((src + op), 1) != "(" { op = op + 1 }
          comp := typearg_at(src, op, 0, bi)
          if comp.n == 0 { return z }
          mut ts := comp.s
          mut tl := comp.n
          if d.is_generic {
            pos := param_pos(decls, usize(di), src, ts, tl, a)
            if pos >= 0 {
              ta := typearg_at(src, ebn.s, ebn.n, usize(pos))
              if ta.n == 0 { return z }
              ts = ta.s
              tl = ta.n
            }
          }
          ps := ptr_target_pointee_s(src, ts, tl)
          pn := ptr_target_pointee_n(src, ts, tl)
          if pn == 0 { return z }
          if d.is_generic {
            ppos := param_pos(decls, usize(di), src, ps, pn, a)
            if ppos >= 0 { return typearg_at(src, ebn.s, ebn.n, usize(ppos)) }
          }
          return LSpan(s = ps, n = pn)
        }
        f = fd.next
      }
      None => { break }
    }
  }
  z
}

## The declared type of the same component, a type parameter replaced by the instance's argument.
pub variant_bind_type := fn(decls : ptr(rt::Vec), src : ptr(u8), es : usize, en : usize, vs : usize, vn : usize, nbind : usize, bi : usize, a : rt::Arena) -> LSpan {
  z := LSpan(s = 0, n = 0)
  ar := alias_rhs(decls, src, es, en)
  mut inst_s := es
  mut inst_n := en
  if ar.n != 0 { inst_s = ar.s; inst_n = ar.n }
  ebn := base_type_name(src, inst_s, inst_n)
  di := enum_decl_of(decls, src, ebn.s, ebn.n)
  if di < 0 { return z }
  d := deref(decl_at(Decl, rt::vec_get(deref(decls), usize(di))))
  mut f := d.fields_head
  loop {
    match f {
      Some(fq) => {
        fd := deref(fld_p(fq))
        if streq(src, fd.ns, fd.nl, vs, vn) and fd.arity >= 1 {
          if nbind != fd.arity or bi >= nbind { return z }
          ## The `( … )` group opens right after the variant name; `typearg_at` reads component `bi` of it.
          mut op := fd.ns + fd.nl
          while str_at((src + op), 1) != "(" { op = op + 1 }
          comp := typearg_at(src, op, 0, bi)
          if comp.n == 0 { return z }
          mut ts := comp.s
          mut tl := comp.n
          if d.is_generic {
            pos := param_pos(decls, usize(di), src, ts, tl, a)
            if pos >= 0 {
              ta := typearg_at(src, ebn.s, ebn.n, usize(pos))
              if ta.n == 0 { return z }
              ts = ta.s
              tl = ta.n
            }
          }
          return LSpan(s = ts, n = tl)
        }
        f = fd.next
      }
      None => { break }
    }
  }
  z
}

## The max payload arity over **all** enum decls in the program. Sizes the enum-materialization
## scratch (`emit_fn`'s `tslot` region) so a by-ref / `deref(ptr)` enum `match` can copy a wide
## payload (disc + N payload words, e.g. `Bin(op, ptr, ptr)` = 3).
pub max_enum_arity_all := fn(decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena) -> usize {
  cnt := rt::vec_len(deref(decls))
  mut mx : usize = 0
  ## A WHOLE-PROGRAM pass asks about a declaration it already HAS, by that declaration's own name —
  ## so the naming module for the query is the DECLARATION's module, never whichever module happened
  ## to be published when the pass ran. Without this the query is answered from (say) `main`, where a
  ## name declared in two unrelated modules is nameable from neither: the §3 ranking would report a
  ## spurious ambiguity for a program that has none. Saved/restored so the caller's module survives.
  ss := TRM_S
  sl := TRM_L
  so := TRM_SET
  for i in 0..cnt {
    d := deref(decl_get(decls, i))
    if d.kind == 3 {
      TRM_S = d.mod_start ; TRM_L = d.mod_len ; TRM_SET = true
      ar := enum_max_arity(decls, src, d.name_start, d.name_len, a)
      if ar > mx { mx = ar }
    }
  }
  TRM_S = ss ; TRM_L = sl ; TRM_SET = so
  mx
}

## The widest AGGREGATE word count over all decls — the max of every struct's `struct_words` and
## every enum's `1 + enum_max_arity` (the disc + widest payload). An upper bound on the words of
## any struct/enum CONSTRUCTOR argument, so `emit_fn` can reserve one agg-arg materialization block
## of this size (over-sizing is harmless frame padding). At least 1.
pub max_agg_words_all := fn(decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena) -> usize {
  cnt := rt::vec_len(deref(decls))
  mut mx : usize = 1
  ## same whole-program discipline as `max_enum_arity_all` above: each declaration is measured in ITS
  ## OWN module, so the §3 ranking resolves the name to the declaration the pass is standing on.
  ss := TRM_S
  sl := TRM_L
  so := TRM_SET
  for i in 0..cnt {
    d := deref(decl_get(decls, i))
    if d.kind == 2 {
      TRM_S = d.mod_start ; TRM_L = d.mod_len ; TRM_SET = true
      w := struct_words(decls, src, d.name_start, d.name_len, a)
      if w > mx { mx = w }
    } else if d.kind == 3 {
      TRM_S = d.mod_start ; TRM_L = d.mod_len ; TRM_SET = true
      w := 1 + enum_max_arity(decls, src, d.name_start, d.name_len, a)
      if w > mx { mx = w }
    }
  }
  TRM_S = ss ; TRM_L = sl ; TRM_SET = so
  mx
}

## Recover an enum variant's discriminant PIN (spec Types §6.2: a variant MAY pin an explicit value with
## `= N`, N a comptime integer, after which following unassigned variants continue from `N + 1`).
## SOURCE-SCANS the raw text right after the variant NAME `[ns, ns+nl)` — skipping an optional payload
## `(…)` — for a `= N`, mirroring the `@repr`/`@offset` source-scan discipline: the parser CONSUMES the
## `= N` tokens (so no `FieldDecl` field grows), and the value is recovered here — AST-neutral. Returns
## the pinned NON-NEGATIVE integer (the complete Grammar §2.4 integer literal), up to 2^64-1, or `None` when the
## variant carries no pin. `src/`+`lib/` pin NOTHING → every variant answers `None` → the running discriminant equals the
## positional index → BYTE-IDENTICAL → the TOOL-1 fixpoint holds.
variant_pin := fn(src : ptr(u8), ns : usize, nl : usize) -> Option(u64) {
  mut p := ns + nl
  while _ws1(src, p) { p = p + 1 }
  ## skip a balanced payload `(…)` (`V(T, …) = N`) — bounded so malformed source cannot spin forever.
  if str_at((src + p), 1) == "(" {
    mut dpt := 0
    mut go := true
    mut guard := 0
    while go and guard < 65536 {
      c := str_at((src + p), 1)
      if c == "(" { dpt = dpt + 1 }
      else if c == ")" { dpt = dpt - 1 ; if dpt == 0 { go = false } }
      p = p + 1
      guard = guard + 1
    }
    while _ws1(src, p) { p = p + 1 }
  }
  if str_at((src + p), 1) != "=" { return Option(u64).None }
  if str_at((src + p + 1), 1) == "=" { return Option(u64).None }   ## `==` is not a pin (defensive; never in a variant)
  p = p + 1
  while _ws1(src, p) { p = p + 1 }
  ## The parser's located lit_val_at already rejects malformed pins. Re-run the SAME pure
  ## validator here before decoding so this source scan can never silently truncate or wrap.
  start := p
  while _lit_char(src, p) { p = p + 1 }
  sp := str_at((src + start), p - start)
  if int_lit_err(sp) != 0 { panic("selfhost: enum discriminant pin is not a valid integer literal") }
  pin : u64 = u64(dec_val(sp))
  Option(u64).Some(pin)
}

## The discriminant of the variant named `[ns, ns+nl)` (Types §6.2): its pin, else `next`, the value an
## unpinned variant takes at this place. `None` when it is unpinned and the run has passed 2^64-1.
variant_tag := fn(src : ptr(u8), ns : usize, nl : usize, next : Option(u64)) -> Option(u64) {
  pin : Option(u64) = variant_pin(src, ns, nl)
  match pin { Some(n) => { return Option(u64).Some(n) }; None => {} }
  next
}

## The value the variant after one with discriminant `tag` takes when it carries no pin: `tag + 1`, or
## `None` past 2^64-1, which no tag type represents.
tag_after := fn(tag : Option(u64)) -> Option(u64) {
  match tag {
    Some(v) => {
      if v == 18446744073709551615 { return Option(u64).None }
      return Option(u64).Some(v + 1)
    }
    None => {}
  }
  Option(u64).None
}

## The effective discriminant of the variant at 0-based INDEX `target` in variant list `fields_head`
## (spec Types §6.2: first `0`, each subsequent previous `+1`, a `= N` pin overrides and the run
## continues from `N + 1`), or `None` when it has none (`variant_tag`). An un-pinned list resolves to
## `0,1,2,…` == the positional index.
eff_disc_at := fn(src : ptr(u8), fields_head : Option(ptr(mut FieldDecl)), target : usize) -> Option(u64) {
  mut f := fields_head
  mut next : Option(u64) = Option(u64).Some(0)
  mut idx : usize = 0
  loop {
    match f {
      Some(fq) => {
        fd := deref(fld_p(fq))
        tag : Option(u64) = variant_tag(src, fd.ns, fd.nl, next)
        if idx == target { return tag }
        next = tag_after(tag)
        idx = idx + 1
        f = fd.next
      }
      None => { break }
    }
  }
  Option(u64).None
}

## Do two variants of enum `fields_head` resolve to the same discriminant (spec Types §6.2: "Two variants
## resolving to the same value are ill-formed")? All-pairs over the variants (enums are small); an
## un-pinned enum resolves to `0,1,2,…` (always distinct). A variant with no discriminant equals none:
## `enum_disc_exceeds` refuses it.
pub enum_dup_disc := fn(src : ptr(u8), fields_head : Option(ptr(mut FieldDecl))) -> bool {
  mut fi := fields_head
  mut i : usize = 0
  loop {
    match fi {
      Some(fiq) => {
        di : Option(u64) = eff_disc_at(src, fields_head, i)
        match di {
          Some(dv) => {
            mut j : usize = 0
            while j < i {
              dj : Option(u64) = eff_disc_at(src, fields_head, j)
              match dj { Some(pv) => { if pv == dv { return true } }; None => {} }
              j = j + 1
            }
          }
          None => {}
        }
        fdi := deref(fld_p(fiq))
        fi = fdi.next
        i = i + 1
      }
      None => { break }
    }
  }
  false
}

## Is some discriminant of enum `fields_head` above `top`, the largest its tag type represents
## (`repr_ty_max`)? Types §8: `T` "MUST represent every discriminant value (else a compile diagnostic)".
## A variant numbered past 2^64-1 is above every `top`.
pub enum_disc_exceeds := fn(src : ptr(u8), fields_head : Option(ptr(mut FieldDecl)), top : u64) -> bool {
  mut f := fields_head
  mut next : Option(u64) = Option(u64).Some(0)
  loop {
    match f {
      Some(fq) => {
        fd := deref(fld_p(fq))
        tag : Option(u64) = variant_tag(src, fd.ns, fd.nl, next)
        match tag { Some(v) => { if v > top { return true } }; None => { return true } }
        next = tag_after(tag)
        f = fd.next
      }
      None => { break }
    }
  }
  false
}

## Resolve a variant NAME span to its DISCRIMINANT value within enum `[s, s+n)` (spec Types §6.2: the
## pin `= N` else previous `+1`, first `0`); `-1` if not found. The enum's variants are its arena-linked
## `FieldDecl` list, in source order. For an un-pinned enum this is the declaration-order index — the
## former positional behaviour, byte-identical. Enum construction (tag store), `match` dispatch, and any
## enum→int read all flow through here, so the pinned value is honoured consistently by one fix.
pub variant_index := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize, vs : usize, vl : usize, a : rt::Arena) -> i64 {
  o : Option(i64) = variant_disc(decls, src, s, n, vs, vl, a)
  match o { Some(x) => { x }; None => { 0 - 1 } }
}
## Does `variant_index` place this variant? Ask this, never the sign of its answer: a discriminant of 2^63 or
## more is a negative `i64`, and 2^64-1 is `-1` itself.
pub variant_known := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize, vs : usize, vl : usize, a : rt::Arena) -> bool {
  o : Option(i64) = variant_disc(decls, src, s, n, vs, vl, a)
  match o { Some(x) => { true }; None => { false } }
}
## The discriminant of variant `[vs, vs+vl)` of the enum `[s, s+n)` — its pin, else one past the previous
## variant's — or `None` when the enum does not resolve or names no such variant. The answer is the tag word's
## 64-bit pattern, so a discriminant of 2^63 or more reads as a negative `i64`. `variant_index` is the
## same answer with `-1` for `None`, for its legacy callers.
pub variant_disc := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize, vs : usize, vl : usize, a : rt::Arena) -> Option(i64) {
  ## STRIP `(…)` type-args so a parenthesized enum-instance span (`Option(u64)`) resolves the decl.
  ebn := base_type_name(src, s, n)
  if enum_ref_ambiguous(decls, src, ebn.s, ebn.n) {
    mut nmod := ModSpan(s = 0, l = 0)
    nmo := type_naming_at(src, ebn.s)
    match nmo {
      Some(m) => { nmod = m }
      None => {}
    }
    reject_type_ambiguous(src, ebn.s, ebn.n, "enum", nmod)
  }
  di := enum_decl_of(decls, src, ebn.s, ebn.n)
  if di < 0 { return Option(i64).None }
  d := deref(decl_at(Decl, rt::vec_get(deref(decls), usize(di))))
  mut f := d.fields_head
  mut next : Option(u64) = Option(u64).Some(0)
  loop {
    match f {
      Some(fq) => {
        fd := deref(fld_p(fq))
        tag : Option(u64) = variant_tag(src, fd.ns, fd.nl, next)
        if streq(src, fd.ns, fd.nl, vs, vl) {
          match tag {
            Some(v) => { bits : i64 = bitcast(i64, v); return Option(i64).Some(bits) }
            None => { return Option(i64).None }
          }
        }
        next = tag_after(tag)
        f = fd.next
      }
      None => { break }
    }
  }
  Option(i64).None
}

## ─── The module-CONSTANT arrival of an integer constant (#574) ──────────────
##
## The x86_64 lower NORMALIZES an assignment's RHS before it asks any shape question about it:
## `mut v := const_rhs(v, cx.decls, cx.src)` resolves a `Var` that names a module constant to that
## constant's value expression, and the `Expr::Field` arm just below it materializes a depth-1
## const-struct field the same way (`src/lower/assign.al`, `emit_st_assign`). So by the time the
## x86 TYP-13 predicate runs, `a : f64 = K` and `a : f64 = C.k` have already become `Expr::Num`.
##
## The three non-x86 emitters never had that step — `grep -c const_rhs src/aarch64.al
## src/riscv64.al src/wat.al` was `0 0 0` — so their own integer-constant predicates received an
## `Expr::Var` / `Expr::Field`, answered "not an integer constant", the generic scalar path stored
## the integer bits unchanged, and the later read interpreted them as a denormal: `3` on x86_64 and
## `0` on aarch64, riscv64 and wasm, from a clean compile with no diagnostic. This is the shared
## half of that normalization, in ONE place rather than three, so the four per-backend predicates
## keep answering the identical question about the identical expression.
##
## It returns the VALUE EXPRESSION, not a bool: the caller then asks its OWN unchanged structural
## predicate about the result, which is exactly how x86 reaches its answer.
##
## Deliberately EXACTLY x86's resolution set, because a wider one is a new divergence in the other
## direction rather than a fix (each of these was measured on the parent tree, x86_64 answering the
## unconverted `0`): ONE level only, so a constant that aliases another constant is not chased; a
## `mut` global is excluded (runtime `.data` storage, not a compile-time constant); a field chain
## deeper than one is not resolved; and nothing but a bare `Var` or a `Var`-rooted `Field` is.

## ─── #1991 — the module whose TEXT a twin backend is emitting ─────────────────────
##
## The three twins name a module-level global by its BARE source identifier: `emit_a64_program` lays
## one `.quad` cell per scalar global under the plain name (`src/aarch64.al` 9448-9450), and the
## `Var` read arm addresses it by that same spelling (`src/aarch64.al` 4761, `src/riscv64.al` 4037,
## `src/wat.al` 5110). The spelling is the whole symbol, so two modules that each declare `X` share
## ONE address. Measured on the seed 0.8.13 with `test/issue926_const_qualified_same_name_ok.al`
## (`pub X : u64 = 1` in `m`, `X : u64 = m::X + 1` in the root module): the root's `X` gets no cell
## at all — a `Bin` initializer is not a scalar literal, so the cell loop skips it — and its read
## emits `adrp x0, X`, which is `m`'s cell: 1 where 2 is due, on aarch64, riscv64 and wasm alike.
## Raise `m`'s value to 5 and the program answers 5: the cell, not the binding.
##
## x86_64 has no such cell to miss. `lower::const_rhs` resolves the name through
## `lower::module_const_value`, which asks `lower::global_ref_candidate` — module-aware, because
## `lower::set_global_ref_module` publishes the module being lowered — and folds the VALUE into the
## use. This is that step for the twins, in the one module all three already share. The naming module
## is PUBLISHED here rather than threaded through every emitter, exactly as `TRM` publishes it for a
## type name above: `emit_a64_fn` / `emit_rv_fn` / `emit_wat_fn` each hold their own
## `Decl.mod_start`/`mod_len`, and one publisher per function covers every reference under it.
##
## It answers `None` — and every caller keeps the path it takes today, byte for byte — wherever the
## answer is NOT certain: no module published (an early pass, or the `.data` cell loop, which runs
## outside any function), no declaration of that name in the naming module, TWO of them (Modules §5
## makes that ill-formed; this resolver never picks one), a `mut` global (runtime `.data`, not a
## constant), or an initializer that is not an INTEGER constant. That last guard is the #574 class:
## folding `F : f64 = 1 + 2` to the integer 3 and reading it as an `f64` would trade today's loud
## trap for a silent denormal, so a `FloatLit` anywhere in the tree refuses the fold. And it does not
## fire at all unless TWO modules spell the name (`const_name_count`): where the name is unique the
## bare-name cell is the right address, so every other program's GAS stays byte-identical — the
## const-to-const fold of a unique name, which traps on these backends today, is #1189/#1204's own
## scope and stays theirs.
mut CRM_S : usize = 0
mut CRM_L : usize = 0
mut CRM_SET : bool = false
## True ONLY while `const_ref_int_value` folds, so the module-aware step inside `ex_value_fold` fires
## for that fold and for nothing else: a cell laid down by `emit_*_program`'s `.data` loop keeps the
## value the historical last-wins resolver gives it today.
mut CRM_STRICT : bool = false

## Publish the module of the function a twin backend is about to emit (`emit_a64_fn`, `emit_rv_fn`,
## `emit_wat_fn`). Unpublished ⇒ every question below answers `None`.
pub set_const_ref_module := fn(ms : usize, ml : usize) { CRM_S = ms ; CRM_L = ml ; CRM_SET = true }

## The index of the module-level VALUE declaration a reference names, or -1 when that is not certain.
## `hd`, read here, is the `::` head of the spelling (0/0 for a bare name): Modules §2 — a path names
## its module outright, §3 — a bare name resolves in the module whose text spells it. A qualified
## spelling whose head names no module is NOT answered here, so this never invents an owner; it only
## refuses to answer. `nm` is the naming module, `on` saying whether there is one at all. Six
## parameters (#2037): the x86 IR selector refuses a call of more than six arguments, and every caller,
## the shared IR builder's `ib_global_decl` among them, must stay selectable.
pub const_ref_decl := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize, nm : ModSpan, on : bool) -> i64 {
  if n == 0 { return -1 }
  mut hd := type_path_head(src, s, n)
  ms := nm.s
  ml := nm.l
  if hd.n == 0 and on == false { return -1 }
  if hd.n != 0 {
    hm := head_module_at(decls, src, hd.s, hd.n)
    match hm { Some(m) => { hd = LSpan(s = m.s, n = m.l) }; None => {} }
  }
  cnt := rt::vec_len(deref(decls))
  mut best : i64 = -1
  mut hits : i64 = 0
  th := _fnv_name(src, s, n)
  mut jc := lni_lo(decls, cnt, th)
  jce := lni_hi(decls, cnt, th)
  while jc < jce {
    i := lni_at(decls, cnt, jc)
    d := deref(decl_get(decls, i))
    mut ok := false
    if d.is_fn == false and d.kind == DECL_KIND_VALUE and d.arity == 0 and d.name_len == n {
      if streq(src, d.name_start, d.name_len, s, n) {
        if hd.n != 0 { ok = type_module_eq(src, d.mod_start, d.mod_len, hd.s, hd.n) }
        else { ok = on and type_module_eq(src, d.mod_start, d.mod_len, ms, ml) }
      }
    }
    if ok { hits = hits + 1 ; best = i64(i) }
    jc = jc + 1
  }
  if hits == 1 { return best }
  -1
}

## Is the expression `e`, read under the naming module `[ms, ms+ml)`, an INTEGER constant? A number or
## a bool is; `+ - * / %` over integer constants is (the same op set `ex_value_fold` folds); a `Var`
## is when the non-`mut` const it names is one, and the names INSIDE that const's initializer are
## named by the const's OWN module, not the caller's (Declarations §7.1: an initializer is evaluated
## with its own module's bindings). Everything else — a `FloatLit` above all, a call, a field, a
## struct — answers false and leaves the caller on the path it already takes.
const_int_shape := fn(e : ptr(Expr), decls : ptr(rt::Vec), src : ptr(u8), ms : usize, ml : usize, on : bool, depth : i64) -> bool {
  mut r := false
  if depth > EX_VALUE_DEPTH { return false }
  match deref(e) {
    Expr::Num | Expr::BoolLit => { r = true }
    Expr::Bin(op, l, rr) => {
      if op == 16 or op == 17 or op == 18 or op == 19 or op == 29 {
        lo := const_int_shape(l, decls, src, ms, ml, on, depth + 1)
        ro := const_int_shape(rr, decls, src, ms, ml, on, depth + 1)
        if lo and ro { r = true }
      }
    }
    Expr::Var(vs, vn) => {
      vnm := ModSpan(s = ms, l = ml)
      di := const_ref_decl(decls, src, vs, vn, vnm, on)
      if di >= 0 {
        d := deref(decl_get(decls, usize(di)))
        if ast::local_is_mut(src, d.name_start) == false { r = const_int_shape(d.value, decls, src, d.mod_start, d.mod_len, true, depth + 1) }
      }
    }
    Expr::If | Expr::Match | Expr::Call | Expr::StructLit | Expr::Field
      | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index
      | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda
      | Expr::FnRef | Expr::Bitcast | Expr::Loop => {}
  }
  r
}

## How many module-level VALUE declarations carry the name `[s, s+n)`, across EVERY module? More than
## one is the collision #1991 is about. The fold fires ONLY where this answers 2 or more: when the
## name is unique its bare-name cell is the right address and the read keeps the path it takes today,
## so the change touches no other program's GAS (AGENTS §4, "fire on the exact shape that is broken").
const_name_count := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize) -> i64 {
  cnt := rt::vec_len(deref(decls))
  mut k : i64 = 0
  th := _fnv_name(src, s, n)
  mut jc := lni_lo(decls, cnt, th)
  jce := lni_hi(decls, cnt, th)
  while jc < jce {
    i := lni_at(decls, cnt, jc)
    d := deref(decl_get(decls, i))
    if d.is_fn == false and d.kind == DECL_KIND_VALUE and d.arity == 0 and d.name_len == n {
      if streq(src, d.name_start, d.name_len, s, n) { k = k + 1 }
    }
    jc = jc + 1
  }
  k
}

## The twins' comptime value of the module-level const reference `[s, s+n)` at a read site, or `None`
## when the caller must keep the address it addresses today. #1991.
pub const_ref_int_value := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize) -> Option(i64) {
  none := Option(i64).None
  if n == 0 or CRM_SET == false { return none }
  ## The collision guard, first and cheap: no two modules spell this name ⇒ nothing to disambiguate.
  if const_name_count(decls, src, s, n) < 2 { return none }
  crm := ModSpan(s = CRM_S, l = CRM_L)
  di := const_ref_decl(decls, src, s, n, crm, CRM_SET)
  if di < 0 { return none }
  d := deref(decl_get(decls, usize(di)))
  if ast::local_is_mut(src, d.name_start) { return none }
  isnull := unchecked bitcast(usize, d.value) == 0 ## null-ok: #1069 — `Decl.value` spells "no initializer" as a null ptr(Expr); guarded, never dereferenced.
  if isnull { return none }
  ok := const_int_shape(d.value, decls, src, d.mod_start, d.mod_len, true, 0)
  if ok == false { return none }
  prev_s := CRM_S
  prev_l := CRM_L
  CRM_S = d.mod_start
  CRM_L = d.mod_len
  CRM_STRICT = true
  v := ex_value_fold(d.value, decls, src, 0)
  CRM_STRICT = false
  CRM_S = prev_s
  CRM_L = prev_l
  Option(i64).Some(v)
}

## #2037 — the data label a twin backend gives the module-level global declaration `d`: its bare name,
## unless two or more modules declare a global of that name, in which case it is qualified by its module
## path (`m__X`, Modules §6.1: `::` → `__`). Two cells under one bare label were an assembler reject
## (Modules §6.7: every emitted linker symbol MUST be unique). A unique name keeps its bare label, so
## every other program's GAS stays byte-identical. The definition (`emit_*_program`'s `.data` loop) and
## every address of the cell go through this one spelling, so they cannot disagree.
pub push_decl_global_label := fn(in out sb : rt::StrBuf, decls : ptr(rt::Vec), src : ptr(u8), d : Decl) {
  if const_name_count(decls, src, d.name_start, d.name_len) >= 2 {
    if d.mod_len == 0 { k0 := rt::push_str(sb, "main") }
    mut i : usize = 0
    while i < d.mod_len {
      c := str_at((src + d.mod_start + i), 1)
      if c == ":" { k1 := rt::push_str(sb, "_") } else { k2 := rt::push_str(sb, c) }
      i += 1
    }
    k3 := rt::push_str(sb, "__")
  }
  k4 := rt::push_str(sb, str_at((src + d.name_start), d.name_len))
}

## #2037 — the data label of the module-level global that the reference `[s, s+n)` names, read in the
## function the twin is emitting (published by `set_const_ref_module`): resolved in its naming module as
## `const_ref_int_value` resolves it, then spelled by `push_decl_global_label`. A name no two modules
## declare, or one this cannot resolve, keeps the bare spelling it had.
pub push_global_label := fn(in out sb : rt::StrBuf, decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize) {
  if n != 0 and CRM_SET and const_name_count(decls, src, s, n) >= 2 {
    crm := ModSpan(s = CRM_S, l = CRM_L)
    di := const_ref_decl(decls, src, s, n, crm, CRM_SET)
    if di >= 0 {
      gd : Decl = deref(decl_get(decls, usize(di)))
      push_decl_global_label(sb, decls, src, gd)
      return
    }
  }
  k := rt::push_str(sb, str_at((src + s), n))
}

## The value expression of the module-level CONSTANT named `[s, s+n)`, else null. `kind == 0` with
## no recorded `ret_tl` path excludes a type ALIAS and a listed member projection; `is_fn == false`
## and `arity == 0` exclude every callable; `local_is_mut` excludes `mut NAME := …`, which
## `lower::module_const_value` excludes for the same reason — x86 does NOT convert `mut G := 3`,
## and matching that is the whole point of this helper.
const_module_decl_value := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize) -> ptr(Expr) {
  mut res : usize = 0
  if n == 0 { return unchecked bitcast(ptr(Expr), res) }
  cnt := rt::vec_len(deref(decls))
  th := _fnv_name(src, s, n)
  mut jc := lni_lo(decls, cnt, th)
  jce := lni_hi(decls, cnt, th)
  while jc < jce {
    i := lni_at(decls, cnt, jc)
    d := deref(decl_get(decls, i))
    if d.is_fn == false and d.kind == 0 and d.ret_tl == 0 and d.arity == 0
       and streq(src, d.name_start, d.name_len, s, n)
       and ast::local_is_mut(src, d.name_start) == false { res = unchecked bitcast(usize, d.value) }
    jc = jc + 1
  }
  unchecked bitcast(ptr(Expr), res)
}

## The value expression of field `[fs, fs+fl)` of the module-level CONST STRUCT that `base` names
## (`C.k` where `C := S(k = 3)`), else null. The const's `StructLit` args are placed in field
## DECLARATION order, so the field declarations and the literal's args are walked in LOCKSTEP and
## the arg standing opposite the named field is its value — the same positional rule
## `lower::const_struct_field` applies, without a second copy of the field-index scan.
const_struct_field_value := fn(base : ptr(Expr), fs : usize, fl : usize, decls : ptr(rt::Vec), src : ptr(u8)) -> ptr(Expr) {
  z := unchecked bitcast(ptr(Expr), 0)
  bnl := ex_var_nl(base)
  if bnl == 0 { return z }
  cv := const_module_decl_value(decls, src, ex_var_ns(base), bnl)
  if unchecked bitcast(usize, cv) == 0 { return z }
  snl := ex_struct_lit_nl(cv)
  if snl == 0 { return z }
  di := struct_decl_of(decls, src, ex_struct_lit_ns(cv), snl)
  if di < 0 { return z }
  d := deref(decl_at(Decl, rt::vec_get(deref(decls), usize(di))))
  mut f := d.fields_head
  mut g : Option(ptr(mut Arg)) = ex_struct_lit_args(cv)
  mut res : ptr(Expr) = z
  loop {
    match f {
      Some(fq) => {
        match g {
          None => { break }
          Some(gq) => {
            fd := deref(fld_p(fq))
            ga := deref(arg_p(gq))
            if streq(src, fd.ns, fd.nl, fs, fl) { res = ga.e }
            f = fd.next
            g = ga.next
          }
        }
      }
      None => { break }
    }
  }
  res
}

## The NAME that `e` DENOTES for the module-constant question — its own name for a `Var`, the field
## BASE's name for a depth-1 `Field`, length 0 for every other form. A caller needs it to ask whether
## that name is SHADOWED by a bind, parameter or local in the function being emitted: if it is, the
## expression does not denote the module constant and must keep the path it already took. Two
## single-assignment accessors rather than one span-returning matcher, this module's idiom.
pub const_denote_ns := fn(e : ptr(Expr)) -> usize {
  mut r := ex_var_ns(e)
  match deref(e) { Expr::Field(fb, ffs, ffl) => { r = ex_var_ns(fb) } Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => {} }
  r
}
pub const_denote_nl := fn(e : ptr(Expr)) -> usize {
  mut r := ex_var_nl(e)
  match deref(e) { Expr::Field(fb, ffs, ffl) => { r = ex_var_nl(fb) } Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => {} }
  r
}

## The module-level CONSTANT value expression that `e` DENOTES, or null. `Expr::Var` is the
## `a : f64 = K` arrival and `Expr::Field` the `a : f64 = C.k` one; every other form — including a
## resolved value that is itself a `Var`, an arithmetic tree over a constant, and a deeper field
## chain — answers null, which leaves the caller on the path it already took.
pub const_denoted_value := fn(e : ptr(Expr), decls : ptr(rt::Vec), src : ptr(u8)) -> ptr(Expr) {
  mut res : ptr(Expr) = unchecked bitcast(ptr(Expr), 0)
  match deref(e) {
    Expr::Var(vs, vn) => { res = const_module_decl_value(decls, src, vs, vn) }
    Expr::Field(fb, ffs, ffl) => { res = const_struct_field_value(fb, ffs, ffl, decls, src) }
    Expr::Num | Expr::BoolLit | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit
      | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index
      | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda
      | Expr::FnRef | Expr::Bitcast | Expr::Loop => {}
  }
  res
}

## ───────────────────────────── the monomorphization instance set (shared data) ─────────────────────────────
##
## Relocated from `lower.al` (docs/ir-slice-1.md §8.3, e2): `sema` must read the instance set mono
## collects (to re-check each generic body per instance) but must not import `lower` (the `conv_kind`
## precedent), so the pure DATA types and the read accessors live here, in the shared leaf both
## `lower` and `sema` import. The arena-allocating constructors (`ivec_new`/`ivec_push`) and the
## collection logic (`add_inst`/`inst_targ_eq`) stay in `lower.al`, which imports these back.
## A monomorphization instance: the generic decl index `gi` + up to THREE comptime type-arg tags
## (`ts`/`tl` the FIRST type-param's concrete-type lexeme span; `ts2`/`tl2` the SECOND's; `ts3`/`tl3`
## the THIRD's, 0/0 when the fn has fewer type-params). The mangled label is
## `<mod>__<fn>__<tag1>[__<tag2>][__<tag3>]`.
pub Inst := struct { gi : usize, ts : usize, tl : usize, ts2 : usize, tl2 : usize, ts3 : usize, tl3 : usize }
## `IVec` — an `Inst` vector backed by a bump arena (the lean replacement for `alloc::IVec` fixpoint),
## mirroring `SVec`. The mono pre-pass collects a bounded set of generic instances here; growth doubles
## `cap` with a word-granular copy.
pub IVec := struct { base : usize, len : usize, cap : usize, arena : ptr(mut rt::Arena) }
## The word-aligned stride of one `Inst` element.
pub ivec_stride := fn() -> usize {
  sz := size(Inst)
  r := sz % 8
  if r == 0 { return sz }
  return sz + (8 - r)
}
## The `i`-th instance of the vector at `v` (a copy).
pub ivec_at := fn(v : ptr(IVec), i : usize) -> Inst {
  ## `base` is an arena block of `cap * ivec_stride()` bytes that `ivec_new` reserved and `ivec_push`
  ## fills one whole `Inst` per stride-sized slot; every caller bounds `i < len <= cap`.
  ## unchecked-ok: a stride-indexed slot of that block, read back as the `Inst` written there.
  p : ptr(Inst) = unchecked bitcast(ptr(Inst), deref(v).base + i * ivec_stride())
  return deref(p)
}
## The number of instances in the vector at `v`.
pub ivec_len := fn(v : ptr(IVec)) -> usize { return deref(v).len }

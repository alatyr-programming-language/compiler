## selfhost::riscv64 (backend breadth), item 3: riscv64 (RV64 Linux GAS).
##
## A FOURTH backend against the SAME parsed `Decl` model the x86_64 lower, the WASM backend, and the
## aarch64 backend consume. Scope mirrors aarch64.al's scalar kernel + scalar globals: every function
## (kind 1), value or void, up to 8 `i64` value params, local `:=` + reassignment (top-level), literals
## (`Num`/`BoolLit`), params/locals/scalar-globals (`Var`), arithmetic + comparison + bitwise/boolean
## `Bin`, value + statement `if`, `while`, direct calls, `return`, call-as-statement. Emits a
## `.global _start` that calls `main` and turns the a0 result into the RV64 `exit` syscall (nr 93 in
## a7, `ecall`); assembled by `riscv64-unknown-linux-gnu-{as,ld}` and run under `qemu-riscv64`, the
## exit code is checked exactly like the native x86_64 / wasmtime / aarch64 paths.
##
## CODEGEN MODEL: the same naive STACK MACHINE as aarch64 — every expression computes into a0; a binary
## op pushes lhs (`sd a0, -16(sp)!` via addi+sd), evaluates rhs into a0, pops lhs (rhs → a1), combines.
## Locals/params live in the frame at `(16 + slot*8)(s0)`. Anything outside the kernel (structs,
## enums, arrays, strings, enum match, nested new `:=`, >8 args, generics) emits `ebreak` — a fail-loud trap
## (SIGTRAP → exit 133 under qemu), never a silently-wrong result. The lean-lower workarounds baked into
## aarch64.al are preserved here (standalone ifs not else-if chains as a fn body; bind inline str-call
## results to a local; flat resolution not nested if/else; <=6-param helpers).
##
## ADDITIVE: nothing in the self-build invokes `emit_rv_program`, so the x86_64 GAS the tree emits for
## itself is byte-for-byte unchanged and the TOOL-1 fixpoint (seed==Stage1==Stage2) is unaffected.
(Arg, Arm, Bind, Decl, Expr, FieldDecl, Param, Stmt) := ast
(bnd_ns, bnd_nl, bnd_next, bind_count, bind_same) := ast
fld_p := ast::fld_p
param_p := ast::param_p
param_any := ast::param_any
param_at := ast::param_at
arm_p := ast::arm_p
arg_p := ast::arg_p
arg_at := ast::arg_at
arg_any := ast::arg_any
stmt_p := ast::stmt_p
stmt_same := ast::stmt_same
stmt_any := ast::stmt_any
(push_str, push_int) := rt
## The shared-IR instruction selector, a child module (`src/riscv64/isel.al`).
(rv_isel_try, rv_isel_plan) := isel
(layout_kind, layout_kind_is_packed, layout_kind_is_byte, struct_decl_of, struct_words, field_word_offset, field_words, standard_field_byte_offset, layout_field_offset_bytes, layout_elem_stride_bytes, array_elem_word_reservation, array_lit_byte_elem, std_array_elem_byte_tier, std_struct_is_byte_writable, std_struct_is_word_granular, standard_type_byte_size, scalar_byte_size, std_struct_has_direct_byte_layout, std_struct_has_byte_layout, std_struct_is_u8_pair, std_struct_is_native_u8_pair, packed_field_byte_offset, std_copy_kind, std_copy_image_bytes, layout_copy_nsteps, layout_copy_step, require_no_byte_layout_array_elem) := lower_layout
(enum_decl_of, variant_index, variant_known, enum_payload_words, enum_inst_words, agg_words) := lower_layout
(typearg_at, base_type_name) := lower_layout
(ann_tok_stop, scalar_name_is_signed, scalar_name_is_unsigned, scalar_name_is_float, scalar_name_narrow, scalar_name_is_int_conv, bitcast_target_is_narrow_scalar, bitcast_narrow_bytes, bitcast_narrow_is_signed, narrow_signed_min, bitcast_target_is_pointer, deref_bitcast_pointee_bytes, deref_bitcast_pointee_signed) := lower_layout
(ann_scan_signed, ann_scan_unsigned, ann_scan_narrow, ann_scan_float) := lower_layout
cmp_operand_bitcast_kind := lower_layout::cmp_operand_bitcast_kind
(const_denoted_value, const_denote_ns, const_denote_nl) := lower_layout
(param_ann_signed, param_ann_unsigned, named_param_is_float, callee_ret_is_float) := lower_layout
(callee_ret_is_signed, arrty_elem_signed, arrty_elem_unsigned, lit_arith_i64) := lower_layout
(ct_kind_of_name, ct_num_kind_of_name, ct_scalar_num_kind, ct_type_kind, std_ty_aggregate, struct_plain, ty_is_scalar) := lower_layout
(decl_tparam_count, decl_tparam_pos, decl_leading_tparam_run, generic_gi, gen_call_ok, param_tuple_open_at, param_tuple_allscalar_n, arrty_semi, arg_list_count) := lower_layout
(ex_is_index, ex_index_base, ex_index_idx, ex_is_field, ex_is_num_lit, ex_is_zero_lit, zero_left_guard_skip) := lower_layout
(ex_var_ns, ex_var_nl, ex_call_argh, ex_struct_lit_args, ex_enum_lit_args, ex_is_array_lit, ex_array_lit_ehead, ex_is_slice, ex_slice_base, ex_slice_lo, ex_slice_hi) := lower_layout
(ex_value_is_scalar, ex_value_init, ex_is_cmp_op, ex_is_no_tail, str_esc_byte, dec_digit_val, bind_list_index) := lower_layout
(arch_rhs_span, apply_when_guards) := lower_layout
field_type_is_float := lower_layout::field_type_is_float
variant_payload_type := lower_layout::variant_payload_type
## MOD §6.3/§7.2 — the source-scan symbol helpers shared with the x86_64 lower (see aarch64.al): the
## `@export("sym")` alias + `@extern("sym")` external symbol, reused so the symbol rules stay identical.
(CSpan, decl_at, decl_get, node_ptr, streq, param_find, effective_param_count, is_slice_local, arrty_nel, sub_arr_len, ann_span, expr_is_struct_lit, expr_struct_lit_ns, expr_struct_lit_nl, expr_field_base, expr_field_name_s, expr_field_name_l, expr_is_enum_lit, expr_enum_lit_ns, expr_enum_lit_nl, expr_enum_variant_ns, expr_enum_variant_nl, expr_is_str_lit, expr_str_lit_ns, expr_str_lit_nl, expr_str_lit_label, expr_call_name_ns, expr_call_name_nl, typeinfo_arg_span) := lower_ctx
(export_name, extern_symbol, field_type_span, fn_returns_tuple, refuse_deref_arr_copy, tuple_words) := lower
compfor_iter_arg := lower_layout::compfor_iter_arg

## TOOL-5 cross-target mode. See the AArch64 twin for the boundary rationale; only scalar facts cross
## from the driver so the frozen self-host lower does not copy a selection aggregate.
mut RV_TEST_MODE : bool = false
mut RV_TEST_FILTER_P : usize = 0
mut RV_TEST_FILTER_N : usize = 0
mut RV_TEST_KEEP : bool = false
mut RV_TEST_DECL_INDEX : usize = 0
pub set_cross_test_mode := fn(mode : usize) -> i64 {
  RV_TEST_MODE = mode != 0
  return 0
}
pub set_cross_test_filter := fn(p : usize, n : usize) -> i64 {
  RV_TEST_FILTER_P = p
  RV_TEST_FILTER_N = n
  return 0
}
pub set_cross_test_options := fn(keep : usize) -> i64 {
  RV_TEST_KEEP = keep != 0
  return 0
}

## GENERICS (§8 mono): a PER-PROGRAM-EMISSION label counter. A generic fn body is emitted once PER INSTANCE,
## so the same AST node is emitted multiple times — a handle-derived label id would then DUPLICATE across
## instances (assembler rejects). A monotonic counter gives every label site a fresh id at each emission.
## RV_NL is reset at the start of emit_rv_program: labels are unique across nested control flow and all
## generic instances in one program, while repeated program emissions in one process remain byte-identical.
## rv64 emit is dormant in the x86 self-build, so this global never advances there (x86 fixpoint neutral).
mut RV_NL := 0
## Did THIS program's emission reach a SIGNED `{}` hole? Set at the one call site that emits the
## signed renderer's call, read at the very end of the program emission, which is where that renderer
## is written — so the flag and the emitted call cannot disagree about whether the helper exists (the
## generic-instance loop below records itself the same way). A program with no signed hole therefore
## emits BYTE-IDENTICAL output to before this change: the helper is not a per-program tax, and no
## code offset in an emitted artifact moves for a program that does not use it.
mut RV_PRINT_I64 : bool = false
rv_next_label := fn() -> i64 { r := RV_NL ; RV_NL = RV_NL + 1 ; r }

## ── #544 STAGE 1 · WHY THESE `match`es END IN A SPELLED-OUT GROUP ARM ─────────────────────────────
## Every `match deref(<expr>)` in this file that used to end in `_ => {}` now ends in ONE OR-pattern
## group arm naming every `Expr` variant it absorbs, in `src/ast.al` declaration order, so that ADDING
## an `Expr` variant is a compile error at each of these sites instead of a silent default (Control
## Flow §5.1). `src/aarch64.al` (#678) is the twin this file follows; the enforcement itself arrived
## with #557/PR #573, and the `ptr(T)` pointee resolution it leans on with #656/PR #662.
##
## SITE KIND, because only one of the four is dangerous. Almost every one of these is a PREDICATE
## ("is this node an X?") or a PROJECTION ("give me X's k-th span/child"), and for every other form the
## `false` / `0` / null-pointer / `{0,0}` default the function already initialises IS the answer — this
## site decides nothing for those forms, the caller's own classification chain does.
## `rv_emit_out_scalar_arg` is a NORMALIZER (every other form falls through to `emit_rv_expr` AFTER the
## match, so its group-arm body stays `{}`), and `emit_rv_expr` is the EMITTER, whose absorbed forms
## reach a located `ebreak` trap rather than a guessed value. A new `Expr` variant belongs in the group
## arm unless the accessor's own question can be TRUE of it — then it needs a real arm and a fixture.
## The reason is written once here instead of twenty-seven times; only the five arms whose reason is
## genuinely their own carry a note of their own.
##
## MEASURED on this file at `a65e873`, one arm at a time, the whole file restored between runs, with a
## compiler BUILT FROM THIS TREE — never the frozen seed, whose first duty in a census is to disagree
## with the tree it predates (`src/aarch64.al`'s first census was taken with the seed and scored 63/63
## accepted, because that seed predated the very fix it was being used to check):
##   * 27 REFUSED, rc 1, `alatyr: check: type mismatch at line <n> in riscv64`, naming the match head.
##     All 27 are `match deref(<expr>)` over `Expr`; all 27 are spelled out below.
##   * 25 ACCEPTED, rc 0, silent. All 25 are `match st` over `st := deref(stmt_p(Stmt, <h>))` — the
##     #660/#557 blind class, where a local inferred from a generic call adopts no enum type. They KEEP
##     their `_` and each is marked below. Spelling them out would buy the LOOK of enforcement and
##     nothing else, because a 22nd `Stmt` variant would still not be refused and nothing would hold
##     the written list current.
## This file never had `src/aarch64.al`'s PER-FILE blindness: `riscv64` sorts AFTER `ast` in module
## order, so `ptr(Expr)` always resolved here. That is the whole of the contrast #662's census
## recorded — `riscv64.al:590` refused where its byte-identical `aarch64.al` twin was silent — and it
## is why this census splits exactly along Expr/Stmt rather than along a per-file line.
##
## An OR-pattern arm's body is emitted once per ALTERNATIVE. That is invisible for the 24 `{}` bodies
## here, cheap for the two `return 0 - 1` accessors, and it USED to be fatal for a body holding a
## STRING LITERAL (#673: N `.rodata` definitions under one `.Lstr<m>_<k>` label, `as` refusing the
## self-build). PR #685 made the data walk visit a shared arm body once, and seed 0.2.3 (`a46be2c`)
## carries that fix, so `emit_rv_expr`'s group arm is written out here rather than deferred.
## ──────────────────────────────────────────────────────────────────────────────────────────────────

## --- struct support (shared StructLit accessors are imported from lower_ctx) ---

## THIS BACKEND'S ARCH IDENTITY (Tooling §2.7). `target.*` is the RESOLVED SELECTED machine model — the
## machine being compiled FOR. Every command that reaches this emitter publishes a riscv64 model first
## (`cli.al`, #1578), so the `comptime if` fold and the `when`-guard fold both read that one published
## model (`lower::ctfold`), the same one sema checked against. A private "riscv64" constant here used
## to answer while sema read x86_64.

## Fold a `comptime if <cond>` predicate at emit time — the rv64 dual of the x86 lower's `decl_guard_fold`.
## 1 = TRUE (emit the then-branch), 0 = FALSE (emit the else-branch), -1 = cannot fold (a typeinfo /
## type-param predicate — emit NEITHER; deferred, it needs the monomorphization context the rv64 path
## lacks). Same SHAPE as `decl_guard_fold`/`comptime_cond_eval` on the x86 path, folded against the
## published model: `target.<facet> ==/!= <Enum>.<v>` with `lower::ctfold::target_facet_eq`,
## composed with `and`/`or`/`not` (op codes 40/41/42). A `verify.checked`
## / `match typeinfo(T)` predicate is unfoldable here (-1). FLAT ifs + self-recursion (no nested match).
rv_comp_cond_fold := fn(cond : ptr(Expr), src : ptr(u8)) -> i64 {
  ## slice 0b — the closed `build.*` profile-flag predicates fold with x86's own function.
  bcf := lower::ctfold::closed_cond_fold(cond, src)
  if bcf >= 0 { return bcf }
  mut r := 0 - 1
  match deref(cond) {
    Expr::Bin(op, l, rr) => {
      ## #1578 — `target.<facet> ==/!= <Enum>.<v>` for every published facet (arch, os, env, container,
      ## kind, code_size) folds with the x86 lowering's own reader. Only `arch` folded here before, so
      ## `comptime if target.os == Os.linux` was a fail-loud trap.
      tfe := lower::ctfold::target_facet_eq(l, rr, src)
      if tfe >= 0 {
        if op == 20 { r = tfe }
        if op == 28 { r = 1 - tfe }
      }
      an := arch_rhs_span(rr, src)
      if an.n != 0 and tfe < 0 {
        eq := str_at((src + an.s), an.n) == lower::ctfold::target_arch_name()
        if op == 20 { if eq { r = 1 } else { r = 0 } }
        if op == 28 { if eq { r = 0 } else { r = 1 } }
      }
      ## TYPE-name equality `T == <type>` / `T != <type>` inside a mono INSTANCE (RV_SUB active, §8):
      ## the LHS names the instance's type-param, the RHS is a bare type name → compare the concrete
      ## instance type's base name. Mirrors the x86 comptime_cond_eval type-eq arm.
      if an.n == 0 and (op == 20 or op == 28) and RV_SUB_GPL != 0 {
        lvs := ex_var_ns(l)
        lvn := ex_var_nl(l)
        rvs := ex_var_ns(rr)
        rvn := ex_var_nl(rr)
        if lvn != 0 and rvn != 0 and streq(src, lvs, lvn, RV_SUB_GPS, RV_SUB_GPL) {
          itb := base_type_name(src, RV_SUB_ITS, RV_SUB_ITL)
          teq := streq(src, itb.s, itb.n, rvs, rvn)
          if op == 20 { if teq { r = 1 } else { r = 0 } }
          if op == 28 { if teq { r = 0 } else { r = 1 } }
        }
      }
      if an.n == 0 and op == 42 {
        lv := rv_comp_cond_fold(l, src)
        if lv == 1 { r = 0 }
        if lv == 0 { r = 1 }
      }
      if an.n == 0 and op == 40 {
        lv := rv_comp_cond_fold(l, src)
        rv := rv_comp_cond_fold(rr, src)
        if lv == 0 or rv == 0 { r = 0 }
        if lv == 1 and rv == 1 { r = 1 }
      }
      if an.n == 0 and op == 41 {
        lv := rv_comp_cond_fold(l, src)
        rv := rv_comp_cond_fold(rr, src)
        if lv == 1 or rv == 1 { r = 1 }
        if lv == 0 and rv == 0 { r = 0 }
      }
    }
    ## `verify.checked` (CT-11): the current verification mode (RV_CHK — checked by default, cleared
    ## inside `unchecked {}`). Mirrors x86 comptime_cond_eval's `cx.vchk` arm.
    Expr::Field(b, fs, fl) => {
      if ex_var_nl(b) != 0 and str_at((src + ex_var_ns(b)), ex_var_nl(b)) == "verify" {
        if RV_CHK { r = 1 } else { r = 0 }
      }
    }
    ## `match typeinfo(T) { <Kind>(_) => true; _ => false }` used as a comptime-if CONDITION (§8): fold
    ## by T's KIND inside a mono INSTANCE (RV_SUB active). The FIRST arm's variant name is the tested
    ## kind; a match → 1, else 0.
    Expr::Match(scrut, arms_head) => {
      if RV_SUB_ITL != 0 {
        kind := ct_type_kind(RV_SUB_ITS, RV_SUB_ITL, rv_decls(), src)
        am := deref(arm_p(ast::arm_at(arms_head, "riscv64: comptime match has no arms")))
        if am.vl != 0 {
          want := ct_kind_of_name(src, am.vs, am.vl)
          if want >= 0 { if kind == want { r = 1 } else { r = 0 } }
        }
      }
    }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::If | Expr::Call | Expr::StructLit | Expr::EnumLit
      | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try
      | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda
      | Expr::FnRef | Expr::Bitcast | Expr::Loop => {}
  }
  r
}



rv_local_struct_ns := fn(head : Option(ptr(mut Stmt)), src : ptr(u8), ns : usize, nl : usize, a : rt::Arena) -> usize {
  mut s : Option(ptr(mut Stmt)) = head
  mut rs : usize = 0
  mut done := false
  loop {
    match s {
      Some(sq) => {
        if not ((not done)) { break }
        st := deref(stmt_p(Stmt, sq))
        match st {
          Stmt::Assign(ans, anl, v, nx) => {
            ## #773 — only a DECLARATION of the name gives it a type. A local's type is fixed where it is declared;
            ## a later `x = y` cannot change it, and the parser gives a reassignment the same `Stmt.Assign` node,
            ## so `ast::assign_is_decl` (the source-level test) tells the two apart. Taking the reassignment
            ## `a = b` as a type source let the var-copy arm below recurse `b := a` -> `a = b` -> `b := a` ... until
            ## the compiler's stack overflowed (SIGSEGV). The explicitly UNINITIALIZED `name : T` carries only a
            ## sentinel value, so its type is its annotation; the initializing `name = T(...)` after it is a
            ## reassignment and is no longer consulted. The first declaration ends the scan either way.
            named := streq(src, ans, anl, ns, nl) and ast::assign_is_decl(src, ans, anl)
            if named and ast::local_is_uninit(src, ans, anl) {
              uts := ast::local_type_span(src, ans, anl)
              ubn := base_type_name(src, uts.s, uts.n)
              if uts.n != 0 and struct_decl_of(rv_decls(), src, ubn.s, ubn.n) >= 0 { rs = ubn.s }
            }
            if named and expr_is_struct_lit(v) { rs = expr_struct_lit_ns(v) ; done = true }
            ## a local bound to a struct-RETURNING CALL takes the callee's returned struct type (§8 piece 2).
            if named and (not done) { crs := rv_call_ret_struct_span(v, rv_decls(), src, a) ; if crs.n != 0 { rs = crs.s ; done = true } }
            ## a local bound to a WIDE-struct-returning CALL (`s := mk()`, LP64 indirect result) takes the same
            ## returned struct type — it IS the destination the callee wrote through, so `.field` resolves here.
            if named and (not done) { crt := rv_call_ret_sret_span(v, rv_decls(), src, a) ; if crt.n != 0 { rs = crt.s ; done = true } }
            ## an aggregate-VAR copy `q := p` takes p's struct type (resolve the source local recursively).
            if named and (not done) {
              cvns := ex_var_ns(v) ; cvnl := ex_var_nl(v)
              if cvnl != 0 and (not streq(src, cvns, cvnl, ns, nl)) {
                if rv_local_struct_nl(head, src, cvns, cvnl, a) != 0 { rs = rv_local_struct_ns(head, src, cvns, cvnl, a) ; done = true }
              }
            }
            ## a standard-byte aggregate field copy `q := p.inner` takes the leaf struct type. The source
            ## field's byte offset is handled by the emitter; this scan only gives q the right frame shape.
            if named and (not done) and ex_is_field(v) {
              sfp := rv_std_path_ty(v, head, src, a, rv_decls())
              if rv_std_path_ok(v, head, src, a, rv_decls()) and sfp.n != 0 {
                sbn := base_type_name(src, sfp.s, sfp.n)
                if struct_decl_of(rv_decls(), src, sbn.s, sbn.n) >= 0 { rs = sbn.s ; done = true }
              }
            }
            ## `x := xs[i]` — an ELEMENT copy out of an array of structs takes the ELEMENT struct's type, so
            ## `x.field` reads resolve against x's own (element-wide) frame slots.
            if named and (not done) { eis := rv_index_elem_struct_span(v, src, a, rv_decls()) ; if eis.n != 0 { rs = eis.s ; done = true } }
            if named { done = true }
            s = nx
          }
          Stmt::Return(rv, nx) => { s = nx }
          Stmt::While(c, b, nx) => { s = nx }
          Stmt::For(fns, fnl, flo, fhi, fb, nx) => {
            ## an ITERABLE for over a struct-element array types its loop var as the element struct, so
            ## `p.field` reads resolve through localok (base = the loop var's copied element slots).
            if streq(src, fns, fnl, ns, nl) and unchecked bitcast(usize, fhi) == 0 {
              es := rv_arr_elem_struct_span(head, src, ex_var_ns(flo), ex_var_nl(flo), a)
              if es.n != 0 { rs = es.s ; done = true }
            }
            s = nx
          }
          ## comptime-for/if loop vars are scalar / their locals are fn-frame level — a struct-element type
          ## scan just advances past them (matching the `for`/`if` arms above; no top-level local is hidden).
          Stmt::CompForRange(rvs, rvl, rlo, rhi, rb, nx) => { s = nx }
          Stmt::CompIf(cc, cth, cel, cnx) => { s = cnx }
          Stmt::Loop(lb, lnx) => { s = lnx }
          Stmt::Unchecked(ub, unx) => { s = unx }
          Stmt::Break(_bv, _bd, bnx) => { s = bnx }
          Stmt::Continue(_cd, cnx) => { s = cnx }
          Stmt::If(c, th, el, nx) => { s = nx }
          Stmt::ExprStmt(e, nx) => { s = nx }
          Stmt::FieldAssign(bns, bnl, fns, fnl, fv, nx) => { s = nx }
          Stmt::IndexFieldAssign(_ifb, _ifi, _iffs, _iffl, _ifv, ifnx) => { s = ifnx }
          Stmt::IndexAssign(_iab, _iai, _iav, ianx) => { s = ianx }
          Stmt::FieldPathAssign(_fpp, _fpv, fpnx) => { s = fpnx }
          Stmt::DerefAssign(_dpe, _dval, dnx) => { s = dnx }
          ## #544 stage 1 — enumerated once #680/#660 made this `match` checked: a new variant is refused here.
          Stmt::Match | Stmt::CompFor | Stmt::CompMatch | Stmt::AllocWith => { s = Option.None }
        }
      }
      None => { break }
    }
  }
  rs
}
rv_local_struct_nl := fn(head : Option(ptr(mut Stmt)), src : ptr(u8), ns : usize, nl : usize, a : rt::Arena) -> usize {
  mut s : Option(ptr(mut Stmt)) = head
  mut rn : usize = 0
  mut done := false
  loop {
    match s {
      Some(sq) => {
        if not ((not done)) { break }
        st := deref(stmt_p(Stmt, sq))
        match st {
          Stmt::Assign(ans, anl, v, nx) => {
            ## #773 — only a DECLARATION of the name gives it a type. A local's type is fixed where it is declared;
            ## a later `x = y` cannot change it, and the parser gives a reassignment the same `Stmt.Assign` node,
            ## so `ast::assign_is_decl` (the source-level test) tells the two apart. Taking the reassignment
            ## `a = b` as a type source let the var-copy arm below recurse `b := a` -> `a = b` -> `b := a` ... until
            ## the compiler's stack overflowed (SIGSEGV). The explicitly UNINITIALIZED `name : T` carries only a
            ## sentinel value, so its type is its annotation; the initializing `name = T(...)` after it is a
            ## reassignment and is no longer consulted. The first declaration ends the scan either way.
            named := streq(src, ans, anl, ns, nl) and ast::assign_is_decl(src, ans, anl)
            if named and ast::local_is_uninit(src, ans, anl) {
              uts := ast::local_type_span(src, ans, anl)
              ubn := base_type_name(src, uts.s, uts.n)
              if uts.n != 0 and struct_decl_of(rv_decls(), src, ubn.s, ubn.n) >= 0 { rn = ubn.n }
            }
            if named and expr_is_struct_lit(v) { rn = expr_struct_lit_nl(v) ; done = true }
            if named and (not done) { crs := rv_call_ret_struct_span(v, rv_decls(), src, a) ; if crs.n != 0 { rn = crs.n ; done = true } }
            ## a WIDE-struct-returning CALL bind (`s := mk()`, LP64 indirect result) — same span, see the _ns twin.
            if named and (not done) { crt := rv_call_ret_sret_span(v, rv_decls(), src, a) ; if crt.n != 0 { rn = crt.n ; done = true } }
            ## an aggregate-VAR copy `q := p` takes p's struct type (resolve the source local recursively).
            if named and (not done) {
              cvns := ex_var_ns(v) ; cvnl := ex_var_nl(v)
              if cvnl != 0 and (not streq(src, cvns, cvnl, ns, nl)) {
                if rv_local_struct_nl(head, src, cvns, cvnl, a) != 0 { rn = rv_local_struct_nl(head, src, cvns, cvnl, a) ; done = true }
              }
            }
            ## a standard-byte aggregate field copy `q := p.inner` takes the leaf struct type.
            if named and (not done) and ex_is_field(v) {
              sfp := rv_std_path_ty(v, head, src, a, rv_decls())
              if rv_std_path_ok(v, head, src, a, rv_decls()) and sfp.n != 0 {
                sbn := base_type_name(src, sfp.s, sfp.n)
                if struct_decl_of(rv_decls(), src, sbn.s, sbn.n) >= 0 { rn = sbn.n ; done = true }
              }
            }
            ## `x := xs[i]` — an ELEMENT copy takes the ELEMENT struct's type (see the _ns twin).
            if named and (not done) { eis := rv_index_elem_struct_span(v, src, a, rv_decls()) ; if eis.n != 0 { rn = eis.n ; done = true } }
            if named { done = true }
            s = nx
          }
          Stmt::Return(rv, nx) => { s = nx }
          Stmt::While(c, b, nx) => { s = nx }
          Stmt::For(fns, fnl, flo, fhi, fb, nx) => {
            if streq(src, fns, fnl, ns, nl) and unchecked bitcast(usize, fhi) == 0 {
              es := rv_arr_elem_struct_span(head, src, ex_var_ns(flo), ex_var_nl(flo), a)
              if es.n != 0 { rn = es.n ; done = true }
            }
            s = nx
          }
          ## comptime-for/if loop vars are scalar / their locals are fn-frame level — a struct-element type
          ## scan just advances past them (matching the `for`/`if` arms above; no top-level local is hidden).
          Stmt::CompForRange(rvs, rvl, rlo, rhi, rb, nx) => { s = nx }
          Stmt::CompIf(cc, cth, cel, cnx) => { s = cnx }
          Stmt::Loop(lb, lnx) => { s = lnx }
          Stmt::Unchecked(ub, unx) => { s = unx }
          Stmt::Break(_bv, _bd, bnx) => { s = bnx }
          Stmt::Continue(_cd, cnx) => { s = cnx }
          Stmt::If(c, th, el, nx) => { s = nx }
          Stmt::ExprStmt(e, nx) => { s = nx }
          Stmt::FieldAssign(bns, bnl, fns, fnl, fv, nx) => { s = nx }
          Stmt::IndexFieldAssign(_ifb, _ifi, _iffs, _iffl, _ifv, ifnx) => { s = ifnx }
          Stmt::IndexAssign(_iab, _iai, _iav, ianx) => { s = ianx }
          Stmt::FieldPathAssign(_fpp, _fpv, fpnx) => { s = fpnx }
          Stmt::DerefAssign(_dpe, _dval, dnx) => { s = dnx }
          ## #544 stage 1 — enumerated once #680/#660 made this `match` checked: a new variant is refused here.
          Stmt::Match | Stmt::CompFor | Stmt::CompMatch | Stmt::AllocWith => { s = Option.None }
        }
      }
      None => { break }
    }
  }
  rn
}

## Struct-type name (start/len) of a struct-typed PARAM (its `: T` annotation naming a struct), 0/0
## otherwise — passed by-reference (slot holds the base addr; read-only, a field write is trapped).
rv_param_struct_ns := fn(params_head : Option(ptr(mut Param)), src : ptr(u8), ns : usize, nl : usize, a : rt::Arena, decls : ptr(rt::Vec)) -> usize {
  mut p := params_head
  mut rs : usize = 0
  loop {
    match p {
      Some(pq) => {
        pm := deref(param_p(pq))
        if streq(src, pm.ns, pm.nl, ns, nl) {
          ## GENERICS (§8): substitute the type-param with the instance type so a `v : T` STRUCT param is
          ## recognized (in-instance only). Then strip a generic application (`Box(T)` → `Box`).
          mut ets := pm.ts
          mut etl := pm.tl
          if RV_SUB_GPL != 0 { if streq(src, pm.ts, pm.tl, RV_SUB_GPS, RV_SUB_GPL) { ets = RV_SUB_ITS ; etl = RV_SUB_ITL } }
          bt := base_type_name(src, ets, etl)
          if struct_decl_of(decls, src, bt.s, bt.n) >= 0 { rs = bt.s }
        }
        p = pm.next
      }
      None => { break }
    }
  }
  rs
}
rv_param_struct_nl := fn(params_head : Option(ptr(mut Param)), src : ptr(u8), ns : usize, nl : usize, a : rt::Arena, decls : ptr(rt::Vec)) -> usize {
  mut p := params_head
  mut rn : usize = 0
  loop {
    match p {
      Some(pq) => {
        pm := deref(param_p(pq))
        if streq(src, pm.ns, pm.nl, ns, nl) {
          mut ets := pm.ts
          mut etl := pm.tl
          if RV_SUB_GPL != 0 { if streq(src, pm.ts, pm.tl, RV_SUB_GPS, RV_SUB_GPL) { ets = RV_SUB_ITS ; etl = RV_SUB_ITL } }
          bt := base_type_name(src, ets, etl)
          if struct_decl_of(decls, src, bt.s, bt.n) >= 0 { rn = bt.n }
        }
        p = pm.next
      }
      None => { break }
    }
  }
  rn
}
## GENERICS (§8 mono): is param `[ns,nl]` a GENERIC array VALUE-param (`a : T`, T → `[E; N]` in the active
## instance)? Returns the element STRIDE in words (1 = scalar element only; a struct/enum element is a
## documented follow-up → 0). The param slot holds the array BASE ADDRESS (by-reference), so `a[i]` loads
## at `[base + i*stride*8]`. 0 = not a generic array param. Mirrors a64_param_gen_arr_stride.
rv_param_gen_arr_stride := fn(params_head : Option(ptr(mut Param)), src : ptr(u8), ns : usize, nl : usize, a : rt::Arena, decls : ptr(rt::Vec)) -> i64 {
  if RV_SUB_GPL == 0 { return 0 }
  if str_at((src + RV_SUB_ITS), 1) != "[" { return 0 }
  mut p := params_head
  mut isgen := false
  loop {
    match p {
      Some(pq) => {
        pm := deref(param_p(pq))
        if streq(src, pm.ns, pm.nl, ns, nl) { if streq(src, pm.ts, pm.tl, RV_SUB_GPS, RV_SUB_GPL) { isgen = true } }
        p = pm.next
      }
      None => { break }
    }
  }
  if not isgen { return 0 }
  ## element type span = `[`..top-level `;`, trimmed of surrounding spaces
  mut adep := 0
  mut asemi := RV_SUB_ITS + 1
  mut ap := RV_SUB_ITS + 1
  mut ago := true
  while ago and ap < RV_SUB_ITS + RV_SUB_ITL {
    ac := str_at((src + ap), 1)
    if ac == "(" or ac == "[" { adep = adep + 1 }
    else if (ac == ")" or ac == "]") and adep > 0 { adep = adep - 1 }
    else if ac == ";" and adep == 0 { asemi = ap ; ago = false }
    ap = ap + 1
  }
  mut aes := RV_SUB_ITS + 1
  while aes < asemi and str_at((src + aes), 1) == " " { aes = aes + 1 }
  mut aet := asemi
  while aet > aes and str_at((src + aet - 1), 1) == " " { aet = aet - 1 }
  ## SCALAR element only (stride 1 word); a struct/enum element is a documented follow-up.
  if struct_decl_of(decls, src, aes, aet - aes) >= 0 { return 0 }
  if enum_decl_of(decls, src, aes, aet - aes) >= 0 { return 0 }
  1
}
## Is the PARAM `[ns,nl]` a `Slice(E)` param whose element E is a SCALAR (not a struct/enum decl)? A slice
## param is passed BY REFERENCE: its frame slot holds a POINTER to the caller's `{ptr,len}` block (word0 =
## data ptr, word1 = runtime len), so a read double-derefs. Struct/enum element is a follow-up (false → trap).
rv_slice_param_scalar := fn(params_head : Option(ptr(mut Param)), src : ptr(u8), ns : usize, nl : usize, a : rt::Arena, decls : ptr(rt::Vec)) -> bool {
  mut p := params_head
  mut r := false
  loop {
    match p {
      Some(pq) => {
        pm := deref(param_p(pq))
        if streq(src, pm.ns, pm.nl, ns, nl) {
          es := lower_ctx::slice_elem_span(src, pm.ns, pm.nl)
          if es.n != 0 {
            if struct_decl_of(decls, src, es.s, es.n) < 0 and enum_decl_of(decls, src, es.s, es.n) < 0 { r = true }
          }
        }
        p = pm.next
      }
      None => { break }
    }
  }
  r
}
## Is the PARAM [ns,nl] a Slice whose EFFECTIVE element type is exactly u64? This is the bounded
## word-element write path: a generic Slice(T) instance substitutes T before this check, while every
## other element size/shape stays on the explicit fail-loud path.
rv_slice_param_u64 := fn(params_head : Option(ptr(mut Param)), src : ptr(u8), ns : usize, nl : usize) -> bool {
  mut p := params_head
  mut r := false
  loop {
    match p {
      Some(pq) => {
        pm := deref(param_p(pq))
        if streq(src, pm.ns, pm.nl, ns, nl) {
          es := lower_ctx::slice_elem_span(src, pm.ns, pm.nl)
          if es.n != 0 {
            mut ets := es.s
            mut etn := es.n
            if RV_SUB_GPL != 0 and streq(src, es.s, es.n, RV_SUB_GPS, RV_SUB_GPL) {
              ets = RV_SUB_ITS
              etn = RV_SUB_ITL
            }
            if str_at((src + ets), etn) == "u64" { r = true }
          }
        }
        p = pm.next
      }
      None => { break }
    }
  }
  r
}
## Is the PARAM [ns,nl] a `Slice` whose EFFECTIVE element type is exactly u32? This is the bounded
## word-element write extension for the generic parameter path. Ordinary RV64 scalar arrays and slices
## reserve one backend word per element; byte-tier layout is a separate, unsupported shape here.
rv_slice_param_u32 := fn(params_head : Option(ptr(mut Param)), src : ptr(u8), ns : usize, nl : usize) -> bool {
  mut p := params_head
  mut r := false
  loop {
    match p {
      Some(pq) => {
        pm := deref(param_p(pq))
        if streq(src, pm.ns, pm.nl, ns, nl) {
          es := lower_ctx::slice_elem_span(src, pm.ns, pm.nl)
          if es.n != 0 {
            mut ets := es.s
            mut etn := es.n
            if RV_SUB_GPL != 0 and streq(src, es.s, es.n, RV_SUB_GPS, RV_SUB_GPL) {
              ets = RV_SUB_ITS
              etn = RV_SUB_ITL
            }
            if str_at((src + ets), etn) == "u32" { r = true }
          }
        }
        p = pm.next
      }
      None => { break }
    }
  }
  r
}
## The CURRENT fn's params + decls, stashed as module globals at the top of emit_rv_fn (the RV_CHK/RV_AGG
## pattern) so the per-fn FRAME SCANNERS (rv_iter_stride / rv_arr_elem_struct_span), which take no
## params_head, can recognize a slice PARAM base — needed to size + type a struct/enum-element loop var.
mut RV_PARAMS : Option(ptr(mut Param)) = Option.None
rv_params := fn() -> Option(ptr(mut Param)) { RV_PARAMS }
mut RV_DECLS := 0
rv_decls := fn() -> ptr(rt::Vec) { unchecked bitcast(ptr(rt::Vec), RV_DECLS) }
## the CURRENT fn's body head, stashed for the frame scanners (rv_val_words) whose signature omits
## body_head — needed to size a bare-Var aggregate-copy RHS `q := p` as p's local width.
mut RV_BODY : Option(ptr(mut Stmt)) = Option.None
rv_body := fn() -> Option(ptr(mut Stmt)) { RV_BODY }
## --- GENERICS (§8 monomorphization on riscv64; mirror of aarch64) ------------------------------
## The instance substitution (`T`'s name span → the concrete type span) rides module globals, set
## per-instance in emit_rv_program's mono pass and read by rv_comp_cond_fold (`comptime if T == …`).
## Zero → no substitution. _2/_3 carry the 2nd/3rd type-param of a leading run (pick3(A,B,C,…)).
mut RV_SUB_GPS : usize = 0    ## the generic type-param NAME span start …
mut RV_SUB_GPL : usize = 0    ## … and length (0 = no active substitution)
mut RV_SUB_ITS : usize = 0    ## the instance's concrete type span start …
mut RV_SUB_ITL : usize = 0    ## … and length (non-zero while emitting an instance = instance mode)
mut RV_SUB_GPS2 := 0
mut RV_SUB_GPL2 := 0
mut RV_SUB_ITS2 : usize = 0
mut RV_SUB_ITL2 : usize = 0
mut RV_SUB_GPS3 := 0
mut RV_SUB_GPL3 := 0
mut RV_SUB_ITS3 : usize = 0
mut RV_SUB_ITL3 : usize = 0
## Instances RECORDED DURING EMIT at each generic call site (rv_inst_add) and consumed to emit one
## `<fn>__<tag>` body per (generic-fn, type) pair. gi = the generic decl index; ts/tl = concrete type.
mut RV_INST_GI : [usize; 512] = [0; 512]
mut RV_INST_TS : [usize; 512] = [0; 512]
mut RV_INST_TL : [usize; 512] = [0; 512]
mut RV_INST_TS2 : [usize; 512] = [0; 512]
mut RV_INST_TL2 : [usize; 512] = [0; 512]
mut RV_INST_TS3 : [usize; 512] = [0; 512]
mut RV_INST_TL3 : [usize; 512] = [0; 512]
mut RV_INST_N : usize = 0
## The emitted FLOAT-LITERAL pool for the current program: the source offsets whose
## `.Lflt<offset>: .double <text>` cell has ALREADY been written, `RV_FLT_N` live entries.
##
## A `.Lflt` label IS its literal's source-span start — a `FloatLit` carries no separate label field
## (unlike a `StrLit`, whose label index the driver RENUMBERS per HOF clone). So when the driver's
## FN-6 §6.2 D-cap path DEEP-CLONES a higher-order fn whose body holds a float literal, the clone
## copies the span start VERBATIM (it cannot be bumped — the same offset also indexes the literal's
## decimal TEXT), and the original H and its `__hoflam<fnpos>` clone are two decls carrying the same
## offset. The rodata walk visits decls, so it wrote the cell ONCE PER DECL while every `la t0,
## .Lflt<off>` reference resolved to one name: two definitions of one symbol, which `as` refuses
## ("symbol `.Lflt<off>' is already defined"). Both loads name the SAME offset and read the SAME
## text, so ONE shared cell is correct — record each distinct offset here and emit it at most once.
## x86_64 already does this in `lower::emit_rodata_expr` (a threaded `seen` Vec); a64/rv64 derive the
## label from the same span field, which is why the SAME number duplicates on both of them.
##
## Fixed BSS array (not arena-bump) so the storage is not tied to a by-value arena copy, matching
## RV_INST_*. 1024 is far beyond any single program's distinct float literals (all of `lib/` holds
## fewer than a hundred). On overflow the cell is emitted UNCONDITIONALLY: a missing cell is an
## undefined-symbol LINK error in code that would otherwise have run, whereas the unfiltered duplicate
## is exactly the status quo — both are loud, and the loud failure that keeps working programs working
## wins.
mut RV_FLT_OFF : [usize; 1024] = [0; 1024]
mut RV_FLT_N : usize = 0
## True when `off` has NOT been emitted yet, recording it; false when this cell is already in the pool.
rv_flt_first := fn(off : usize) -> bool {
  mut i : usize = 0
  mut found := false
  while i < RV_FLT_N {
    if RV_FLT_OFF[i] == off { found = true }
    i = i + 1
  }
  if found { return false }
  if RV_FLT_N < 1024 {
    RV_FLT_OFF[RV_FLT_N] = off
    RV_FLT_N = RV_FLT_N + 1
  }
  return true
}
## Resolved type-arg of the current generic call (rv_resolve_typearg out-globals; no multi-word return).
mut RV_TA_S : usize = 0
mut RV_TA_N : usize = 0
mut RV_TA_S2 : usize = 0
mut RV_TA_N2 : usize = 0
mut RV_TA_S3 : usize = 0
mut RV_TA_N3 : usize = 0
## Comptime FIELD/VARIANT unroll context (mirror A64_CF_*; inert when *_L == 0). RV_CF_VAR = the unroll
## loop var, RV_CF_FLD = current field name, RV_CF_TY = current field type span; RV_ARM_BINDS = the
## current match arm's bind list head (for payload-binding type inference in rv_resolve_typearg).
mut RV_CFVAR_S := 0
mut RV_CFVAR_L := 0
mut RV_CF_VAR_S := 0
mut RV_CF_VAR_L := 0
mut RV_CF_FLD_S := 0
mut RV_CF_FLD_L := 0
mut RV_CF_TY_S := 0
mut RV_CF_TY_L := 0
mut RV_ARM_BINDS : Option(ptr(mut Bind)) = Option.None
## The byte offset of `<f>.offset` for the ACTIVE comptime field descriptor. The field loop is
## emitted only for a concrete struct instance (`RV_SUB_*`); reuse the shared layout calculators so
## packed, standard byte-array, and ordinary word-granular structs report the same offsets as value code.
## Return -1 for a non-active/dynamic descriptor shape; the caller keeps the existing fail-loud path.
rv_cf_offset_value := fn(e : ptr(Expr), src : ptr(u8), decls : ptr(rt::Vec), a : rt::Arena) -> i64 {
  if RV_CF_VAR_L == 0 or RV_SUB_ITL == 0 { return 0 - 1 }
  match deref(e) {
    Expr::Field(base, fs, fl) => {
      if str_at((src + fs), fl) != "offset" { return 0 - 1 }
      bns := ex_var_ns(base)
      bnl := ex_var_nl(base)
      if bnl == 0 or not streq(src, bns, bnl, RV_CF_VAR_S, RV_CF_VAR_L) { return 0 - 1 }
      ct := base_type_name(src, RV_SUB_ITS, RV_SUB_ITL)
      if ct.n == 0 { return 0 - 1 }
      ## THE ORACLE (`lower_layout::layout_kind`) picks the tier — the same decision the value
      ## paths and the x86 dual use, so four emitters cannot drift apart on one offset.
      lk := layout_kind(decls, src, ct.s, ct.n, a)
      if layout_kind_is_packed(lk) { return packed_field_byte_offset(decls, src, ct.s, ct.n, RV_CF_FLD_S, RV_CF_FLD_L, a) }
      if layout_kind_is_byte(lk) { return standard_field_byte_offset(decls, src, ct.s, ct.n, RV_CF_FLD_S, RV_CF_FLD_L, a) }
      fwo := field_word_offset(decls, src, ct.s, ct.n, RV_CF_FLD_S, RV_CF_FLD_L, a)
      if fwo >= 0 { return fwo * 8 }
      return 0 - 1
    }
    ## The group arm's body is `return 0 - 1`, and an OR-pattern body is emitted once per ALTERNATIVE:
    ## 23 copies. Cheap here and semantically identical to the `_` it replaces; recorded so the size is
    ## not a surprise to the next reader.
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call
      | Expr::StructLit | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit
      | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked
      | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => { return 0 - 1 }
  }
}

## The generic type-param's NAME span (the `T` of `T : type`), 0/0 if `d` has none.
rv_tparam_name := fn(d : Decl, src : ptr(u8)) -> CSpan {
  mut p := d.params_head
  mut r := CSpan(s = 0, n = 0)
  loop { match p { Some(pq) => { pm := deref(param_p(pq)) ; if r.n == 0 and str_at((src + pm.ts), pm.tl) == "type" { r = CSpan(s = pm.ns, n = pm.nl) } ; p = pm.next }; None => { break } } }
  r
}
## Resolve the concrete type-arg span of a generic call into RV_TA_S/RV_TA_N (0/0 = unresolved → the
## caller uses the fail-loud stub). EXPLICIT: arg 0 (bare type name) when argc == arity. IMPLICIT:
## inferred from the value arg whose param is the type-param (a Var naming an enclosing PARAM / a struct
## / enum literal / a match-arm payload binding). Writes globals (no multi-word return). Tuple/array
## type-args are DEFERRED (rejected → fail-loud), matching the a64 slice at its introduction.
rv_resolve_typearg := fn(decls : ptr(rt::Vec), src : ptr(u8), gi : i64, args_head : Option(ptr(mut Arg)), penv : Option(ptr(mut Param)), a : rt::Arena) {
  gd := deref(decl_get(decls, usize(gi)))
  argc := arg_list_count(args_head, a)
  mut ts := 0
  mut tl := 0
  if argc == i64(gd.arity) {
    ## EXPLICIT type-arg — at the type-param's source position.
    tpp := decl_tparam_pos(gd, src)
    ea := arg_expr_at(args_head, usize(tpp), a)
    ts = ex_var_ns(ea)
    tl = ex_var_nl(ea)
    ## a TUPLE `(T0, …)` / ARRAY `[E; N]` type-arg parses as an ArrayLit (not a Var) — recover its full
    ## source span (mono keys + the tag mangling both read it). Mirrors x86 type_arg_at.
    if tl == 0 {
      tt := tuple_typearg_span(ea, src, a)
      ts = tt.s
      tl = tt.n
    }
    ## `f.type` (§8 field-derive) — the type-arg is `Field(Var(f), "type")` where `f` is the active
    ## comptime field-unroll loop var (RV_CF_VAR set): resolve to the CURRENT field's TYPE (RV_CF_TY).
    if tl == 0 and RV_CF_VAR_L != 0 and ex_is_field(ea) {
      cfb := expr_field_base(ea)
      cfbs := ex_var_ns(cfb)
      cfbl := ex_var_nl(cfb)
      cffs := expr_field_name_s(ea)
      cffl := expr_field_name_l(ea)
      if cfbl != 0 and streq(src, cfbs, cfbl, RV_CF_VAR_S, RV_CF_VAR_L) and str_at((src + cffs), cffl) == "type" {
        ts = RV_CF_TY_S
        tl = RV_CF_TY_L
      }
    }
  } else {
    ## IMPLICIT type-arg: infer from the VALUE arg whose param is declared as the type-param `T`.
    tpn := rv_tparam_name(gd, src)
    mut infi := 0
    mut vi := 0
    mut p2 := gd.params_head
    mut foundp := false
    loop {
      match p2 {
        Some(p2q) => {
          pm2 := deref(param_p(p2q))
          if str_at((src + pm2.ts), pm2.tl) == "type" {} else {
            if (not foundp) and tpn.n != 0 and streq(src, pm2.ts, pm2.tl, tpn.s, tpn.n) { infi = vi ; foundp = true }
            vi = vi + 1
          }
          p2 = pm2.next
        }
        None => { break }
      }
    }
    a0 := arg_expr_at(args_head, usize(infi), a)
    vns := ex_var_ns(a0)
    vnl := ex_var_nl(a0)
    if vnl != 0 {
      mut p := penv
      loop { match p { Some(pq) => { pm := deref(param_p(pq)) ; if tl == 0 and streq(src, pm.ns, pm.nl, vns, vnl) { ts = pm.ts ; tl = pm.tl } ; p = pm.next }; None => { break } } }
    }
    if tl == 0 and expr_is_struct_lit(a0) { ts = expr_struct_lit_ns(a0) ; tl = expr_struct_lit_nl(a0) }
    if tl == 0 and expr_is_enum_lit(a0) { ts = expr_enum_lit_ns(a0) ; tl = expr_enum_lit_nl(a0) }
    ## a Var naming the CURRENT match arm's SINGLE payload BINDING: infer T from the variant's payload type.
    if tl == 0 and vnl != 0 and RV_ARM_ENL != 0 {
      bh := RV_ARM_BINDS
      bidx := bind_list_index(bh, src, vns, vnl, a)
      bcnt := bind_count(bh)
      if bidx == 0 and bcnt == 1 {
        pty := variant_payload_type(decls, src, RV_ARM_ENS, RV_ARM_ENL, RV_ARM_VS, RV_ARM_VL, a)
        if pty.n != 0 { ts = pty.s ; tl = pty.n }
      }
    }
  }
  if RV_SUB_GPL != 0 and tl != 0 and streq(src, ts, tl, RV_SUB_GPS, RV_SUB_GPL) { ts = RV_SUB_ITS ; tl = RV_SUB_ITL }
  RV_TA_S = ts
  RV_TA_N = tl
  ## MULTI type-param (leading RUN): resolve the 2nd/3rd EXPLICIT type-args (bare scalar names).
  RV_TA_S2 = 0
  RV_TA_N2 = 0
  RV_TA_S3 = 0
  RV_TA_N3 = 0
  lead := decl_leading_tparam_run(gd, src)
  cntt := decl_tparam_count(gd, src)
  if argc == i64(gd.arity) and cntt == lead and lead >= 2 {
    e1 := arg_expr_at(args_head, 1, a)
    mut s2 := ex_var_ns(e1)
    mut l2 := ex_var_nl(e1)
    if RV_SUB_GPL != 0 and l2 != 0 and streq(src, s2, l2, RV_SUB_GPS, RV_SUB_GPL) { s2 = RV_SUB_ITS ; l2 = RV_SUB_ITL }
    RV_TA_S2 = s2
    RV_TA_N2 = l2
  }
  if argc == i64(gd.arity) and cntt == lead and lead >= 3 {
    e2 := arg_expr_at(args_head, 2, a)
    mut s3 := ex_var_ns(e2)
    mut l3 := ex_var_nl(e2)
    if RV_SUB_GPL != 0 and l3 != 0 and streq(src, s3, l3, RV_SUB_GPS, RV_SUB_GPL) { s3 = RV_SUB_ITS ; l3 = RV_SUB_ITL }
    RV_TA_S3 = s3
    RV_TA_N3 = l3
  }
}
## Record instance (gi, ts, tl + the 2nd/3rd type-args from RV_TA_*2/*3) if new (dedup by gi + all
## type-arg text). Bounded by the array size.
rv_inst_add := fn(src : ptr(u8), gi : usize, ts : usize, tl : usize) {
  mut i : usize = 0
  mut found := false
  while i < RV_INST_N {
    same0 := RV_INST_GI[i] == gi and streq(src, RV_INST_TS[i], RV_INST_TL[i], ts, tl)
    same2 := streq(src, RV_INST_TS2[i], RV_INST_TL2[i], RV_TA_S2, RV_TA_N2)
    same3 := streq(src, RV_INST_TS3[i], RV_INST_TL3[i], RV_TA_S3, RV_TA_N3)
    if same0 and same2 and same3 { found = true }
    i = i + 1
  }
  if (not found) and RV_INST_N < 512 {
    RV_INST_GI[RV_INST_N] = gi
    RV_INST_TS[RV_INST_N] = ts
    RV_INST_TL[RV_INST_N] = tl
    RV_INST_TS2[RV_INST_N] = RV_TA_S2
    RV_INST_TL2[RV_INST_N] = RV_TA_N2
    RV_INST_TS3[RV_INST_N] = RV_TA_S3
    RV_INST_TL3[RV_INST_N] = RV_TA_N3
    RV_INST_N = RV_INST_N + 1
  }
}
## Element WORD stride of the `Slice(E)` PARAM `[ns,nl]`: struct_words for struct E, 1+enum_max_arity for
## enum E, else 0 (not an aggregate slice param).
rv_slice_param_agg_stride := fn(params_head : Option(ptr(mut Param)), src : ptr(u8), ns : usize, nl : usize, a : rt::Arena, decls : ptr(rt::Vec)) -> i64 {
  es := lower_ctx::slice_param_elem_span(params_head, src, ns, nl)
  mut r := 0
  if es.n != 0 {
    if struct_decl_of(decls, src, es.s, es.n) >= 0 { require_no_byte_layout_array_elem(decls, src, es.s, es.n, a) ; r = i64(struct_words(decls, src, es.s, es.n, a)) }
    if enum_decl_of(decls, src, es.s, es.n) >= 0 { r = 1 + i64(enum_payload_words(decls, src, es.s, es.n, a)) }
  }
  r
}
## Element STRUCT span of the `Slice(P)` PARAM `[ns,nl]` (P a struct), else {0,0}.
rv_slice_param_struct_span := fn(params_head : Option(ptr(mut Param)), src : ptr(u8), ns : usize, nl : usize, decls : ptr(rt::Vec)) -> CSpan {
  es := lower_ctx::slice_param_elem_span(params_head, src, ns, nl)
  mut r := CSpan(s = 0, n = 0)
  if es.n != 0 { if struct_decl_of(decls, src, es.s, es.n) >= 0 { r = es } }
  r
}
## Element ENUM span of the `Slice(E)` PARAM `[ns,nl]` (E an enum), else {0,0}.
rv_slice_param_enum_span := fn(params_head : Option(ptr(mut Param)), src : ptr(u8), ns : usize, nl : usize, decls : ptr(rt::Vec)) -> CSpan {
  es := lower_ctx::slice_param_elem_span(params_head, src, ns, nl)
  mut r := CSpan(s = 0, n = 0)
  if es.n != 0 { if enum_decl_of(decls, src, es.s, es.n) >= 0 { r = es } }
  r
}

## Is the `.len()` receiver a slice this backend can read — a scalar `Slice(E)` PARAM or a local slice VIEW?
rv_len_recv_slice := fn(recv : ptr(Expr), params_head : Option(ptr(mut Param)), src : ptr(u8), body_head : Option(ptr(mut Stmt)), decls : ptr(rt::Vec), a : rt::Arena) -> bool {
  rns := ex_var_ns(recv)
  rnl := ex_var_nl(recv)
  mut r := false
  if rnl != 0 {
    if rv_slice_param_scalar(params_head, src, rns, rnl, a, decls) { r = true }
    if is_slice_local(body_head, src, rns, rnl, a) { r = true }
  }
  r
}
rv_struct_all_scalar := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize, a : rt::Arena) -> bool {
  di := struct_decl_of(decls, src, s, n)
  if di < 0 { return false }
  d := deref(decl_at(Decl, rt::vec_get(deref(decls), usize(di))))
  mut f := d.fields_head
  mut ok := true
  loop {
    match f {
      Some(fq) => {
        fd := deref(fld_p(fq))
        ## NESTED-GENERIC (§8 mono): substitute a type-PARAM field with the instance's concrete type-arg
        ## (`Box(P)`'s `v : T` → the aggregate `P`) via field_type_span (which routes subst_field_ty). An
        ## AGGREGATE type-arg CHANGES the field span → the struct is NOT all-scalar: its slit field value is
        ## itself a `{…}` and must take the nested-materialization store, not the one-word positional store
        ## (which would emit a scalar `ebreak`). subst changes the span ONLY for an aggregate type-arg; a scalar
        ## type-arg / a plain (non-generic) / a comptime-value type-fn stay put → byte-identical everywhere else.
        ft := field_type_span(decls, src, s, n, fd.ns, fd.nl, a)
        changed := ft.n != 0 and (ft.s != fd.ts or ft.n != fd.tl)
        if changed { ok = false }
        if (not changed) and field_words(decls, src, fd.ts, fd.tl, fd.wsize, a) != 1 { ok = false }
        f = fd.next
      }
      None => { break }
    }
  }
  ok
}
## Are ALL fields of struct `[s,n)` a PLAIN word SCALAR — a scalar TYPE name, not merely a ONE-WORD
## carrier? `rv_struct_all_scalar` asks the second question, and an ENUM field answers yes to it; on this
## backend such a field's word is the address of the `{disc, payload…}` block, so a read that treats it as
## the value hands out an address as a number (#449 is the wasm twin of the same fact). #2028's
## field-off-a-wide-CALL arm needs the first question, and only that one — the wasm sweep caught exactly
## that mistake on `mk().kind` (`issue791_call_result_agg_field: wasm=2 want=42`).
rv_struct_all_word_scalar := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize, a : rt::Arena) -> bool {
  di := struct_decl_of(decls, src, s, n)
  if di < 0 { return false }
  d := deref(decl_at(Decl, rt::vec_get(deref(decls), usize(di))))
  mut f := d.fields_head
  mut ok := true
  loop {
    match f {
      Some(fq) => {
        fd := deref(fld_p(fq))
        if not ty_is_scalar(fd.ts, fd.tl, decls, src) { ok = false }
        if arrty_semi(src, fd.ts, fd.tl) != 0 { ok = false }
        if fd.tl >= 5 and str_at((src + fd.ts), 5) == "Slice" { ok = false }
        if field_words(decls, src, fd.ts, fd.tl, fd.wsize, a) != 1 { ok = false }
        f = fd.next
      }
      None => { break }
    }
  }
  ok
}
## A standard-byte struct whose historical word carrier is not ABI-safe on this backend. Direct
## byte-array structs are already handled by their dedicated bounded-byte paths, and a word-granular
## shape has identical §6.1 and word positions. The remaining multi-word shapes are the narrow
## scalar/nested structs from #169: letting them cross a by-value boundary would expose a valid but
## differently laid-out value to the caller or callee, so emit a target trap instead of a wrong value.
rv_standard_byte_abi_fence := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize, a : rt::Arena) -> bool {
  if struct_decl_of(decls, src, s, n) < 0 { return false }
  ## A struct with an `@offset` / `@align` / `@endian` lever (a struct-level `@align` too) has a §8 byte
  ## image this emitter does not reproduce across a by-value boundary: `packed_attr_param` read the
  ## levered fields at their unlevered places and answered 1 where 42 is due — a silent wrong value
  ## (#710's parameter half). Trap at the boundary until the shared IR builds the crossing (Q4).
  if lower_layout::struct_has_layout_lever(decls, src, s, n) { return true }
  if not layout_kind_is_byte(layout_kind(decls, src, s, n, a)) { return false }
  if std_struct_is_native_u8_pair(decls, src, s, n, a) { return false }
  if std_struct_has_byte_layout(decls, src, s, n, a) { return false }
  if std_struct_is_word_granular(decls, src, s, n, a) { return false }
  ## `struct_words` is ceil(byte_size / 8) in the BYTE tier, so a two-byte `{u8,u8}` value
  ## still reserves one historical word even though its second field is at byte 1, not byte 8.
  ## The ABI fence is about field-image agreement, not the rounded storage count.
  true
}
## Is field `[fs,fl]` of struct `[s,n]` SCALAR (one word, via the field's CACHED wsize)? Lets a scalar
## field of a struct that ALSO has an aggregate field (`s.n` where `S = { c : Col, n : u64 }`) read/write
## at its layout word offset while a non-scalar field stays unhandled.
## The word count of a struct `[s,n]` eligible for the register struct-return ABI (word k → a_k): a PLAIN
## (arity-0) struct of 1..8 words, else 0. The arity-0 gate excludes a comptime-VALUE-param type-fn like
## `uint(N)` (its layout would need a binding the rv path lacks → PANIC) and a generic type-fn (`Box(T)`);
## a plain struct — INCLUDING one with an enum/str field (delivery is a type-agnostic word copy, not
## all-scalar) — resolves safely. Replaces the earlier rv_struct_all_scalar gate on the struct-return ABI.
rv_ret_struct_words := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize, a : rt::Arena) -> i64 {
  di := struct_decl_of(decls, src, s, n)
  if di < 0 { return 0 }
  d := deref(decl_at(Decl, rt::vec_get(deref(decls), usize(di))))
  if param_any(d.params_head) { return 0 }
  w := i64(struct_words(decls, src, s, n, a))
  if w >= 1 and w <= 8 { return w }
  0
}
## The word count of a PLAIN struct `[s,n]` returned via the RISC-V LP64 INDIRECT RESULT (SRET): a plain
## (arity-0) struct WIDER than the 8-word register-return budget → its word count, else 0. Disjoint by
## construction from rv_ret_struct_words (1..8 words), so at most one return convention fires per type.
## The arity-0 gate keeps a comptime-value-param / generic type-fn out (its layout needs a binding the rv
## path lacks). LP64: the caller passes the destination address in a0 (the implicit first argument), the
## real arguments shift to a1..a7, and the callee writes the aggregate through that pointer.
rv_ret_sret_words := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize, a : rt::Arena) -> i64 {
  di := struct_decl_of(decls, src, s, n)
  if di < 0 { return 0 }
  d := deref(decl_at(Decl, rt::vec_get(deref(decls), usize(di))))
  if param_any(d.params_head) { return 0 }
  w := i64(struct_words(decls, src, s, n, a))
  if w > 8 { return w }
  0
}
## The full {disc, payload…} word count of an ENUM `[s,n]` returned via the LP64 INDIRECT RESULT (SRET) —
## the enum analogue of rv_ret_sret_words: 1 + max_arity when `[s,n]` names an enum decl AND the total width
## EXCEEDS the 8-word register enum-return budget, else 0. A ≤8-word enum keeps the register convention
## (RV_RET_ENUM, word 0 = disc → a0); a wider one is delivered through the a0 result pointer like a wide
## struct. Disjoint by construction from rv_ret_struct_words / rv_ret_sret_words (both struct-only).
rv_ret_enum_sret_words := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize, a : rt::Arena) -> i64 {
  if enum_decl_of(decls, src, s, n) < 0 { return 0 }
  w := 1 + i64(enum_payload_words(decls, src, s, n, a))
  if w > 8 { return w }
  0
}
## The decision lives in ONE place, `lower_layout::field_is_scalar`; this is an alias, not a copy
## (#1027, criterion 2). Its body and `a64_field_is_scalar`'s were compared over their full 18 lines
## and differed by nothing once the `rv_`/`a64_` prefix was normalized, so no emitted byte moves.
## TWO QUERIES, TWO NAMES (#1056), exactly as in `src/aarch64.al`: the ordinary field PLACE guards ask
## `field_occupies_one_word` (unchanged body, no emitted byte moves), and the comptime projection asks
## the strict `field_is_scalar`, shared with wasm.
rv_field_is_scalar := lower_layout::field_occupies_one_word
rv_comp_field_is_scalar := lower_layout::field_is_scalar

## STANDARD BYTE-LAYOUT PLACE RESOLUTION (CLAYOUT S3a). A standard-byte struct local remains an
## inline frame value on RV64; only the FIELD offsets change from words to bytes. Keep this tier narrow:
## a plain local root followed by FIELD hops, with no params/globals/indexes. Other shapes retain their
## existing fail-loud paths.
## THE ROOT is gated on the ORACLE (`layout_kind_is_byte`), never on `std_struct_has_direct_byte_layout`
## alone: that predicate is TRUE for a `@packed` struct carrying a byte array, so the bare form stole
## `@packed` roots from the packed emitter and read them at §6.1 offsets — measured, `@packed
## { data : [u8;3], inner : @packed { a : u8, b : u16 } }` answered `data[1]` for `o.inner.a`, a WRONG
## VALUE where the previous compiler was correct. EVERY HOP uses `layout_field_offset_bytes`, which
## reads each link in the tier it is actually WRITTEN in. Since CLAYOUT S3(b) that is §6.1 bytes for
## the byte-layout root AND for every nested child the one byte-precise whole-value writer can write
## (`std_struct_is_byte_writable`), plus `field_word_offset * 8` for a word-granular child, where the
## two models coincide anyway. A child in neither set has NO answer (-1) and its consumer stays
## fail-loud, which is what the unconditional `standard_field_byte_offset` this replaced got wrong.
rv_std_path_ty := fn(e : ptr(Expr), body_head : Option(ptr(mut Stmt)), src : ptr(u8), a : rt::Arena, decls : ptr(rt::Vec)) -> CSpan {
  mut r := CSpan(s = 0, n = 0)
  if ex_is_field(e) {
    base := expr_field_base(e)
    bt := rv_std_path_ty(base, body_head, src, a, decls)
    if bt.n != 0 { r = field_type_span(decls, src, bt.s, bt.n, expr_field_name_s(e), expr_field_name_l(e), a) }
  }
  if not ex_is_field(e) {
    ns := ex_var_ns(e)
    nl := ex_var_nl(e)
    if nl != 0 {
      rs := rv_local_struct_ns(body_head, src, ns, nl, a)
      rn := rv_local_struct_nl(body_head, src, ns, nl, a)
      if rn != 0 and layout_kind_is_byte(layout_kind(decls, src, rs, rn, a)) { r = CSpan(s = rs, n = rn) }
    }
  }
  r
}

rv_std_path_ok := fn(e : ptr(Expr), body_head : Option(ptr(mut Stmt)), src : ptr(u8), a : rt::Arena, decls : ptr(rt::Vec)) -> bool {
  if not ex_is_field(e) { return false }
  base := expr_field_base(e)
  bt := rv_std_path_ty(base, body_head, src, a, decls)
  if bt.n == 0 { return false }
  layout_field_offset_bytes(decls, src, bt.s, bt.n, expr_field_name_s(e), expr_field_name_l(e), a) >= 0
}

rv_std_path_bo := fn(e : ptr(Expr), body_head : Option(ptr(mut Stmt)), src : ptr(u8), a : rt::Arena, decls : ptr(rt::Vec)) -> i64 {
  if not rv_std_path_ok(e, body_head, src, a, decls) { return 0 - 1 }
  base := expr_field_base(e)
  mut pbo := i64(0)
  if ex_is_field(base) { pbo = rv_std_path_bo(base, body_head, src, a, decls) }
  bt := rv_std_path_ty(base, body_head, src, a, decls)
  pbo + layout_field_offset_bytes(decls, src, bt.s, bt.n, expr_field_name_s(e), expr_field_name_l(e), a)
}

rv_std_path_root_off := fn(e : ptr(Expr), body_head : Option(ptr(mut Stmt)), src : ptr(u8), pcount : i64, a : rt::Arena, decls : ptr(rt::Vec)) -> i64 {
  if not rv_std_path_ok(e, body_head, src, a, decls) { return 0 - 1 }
  base := expr_field_base(e)
  if ex_is_field(base) { return rv_std_path_root_off(base, body_head, src, pcount, a, decls) }
  rv_local_off(body_head, src, ex_var_ns(base), ex_var_nl(base), pcount, a, decls)
}

## PARAMETER twin of the standard-byte path. RV64 struct parameters are passed by reference, with the
## frame slot holding the caller's byte-image address. Keep the parameter resolver separate from the
## local-only path so only the S3(e) byte-tier consumer widens; packed, word-tier and unsupported shapes
## retain their existing fail-loud routes.
rv_std_param_path_ty := fn(e : ptr(Expr), params_head : Option(ptr(mut Param)), src : ptr(u8), a : rt::Arena, decls : ptr(rt::Vec)) -> CSpan {
  mut r := CSpan(s = 0, n = 0)
  if ex_is_field(e) {
    base := expr_field_base(e)
    bt := rv_std_param_path_ty(base, params_head, src, a, decls)
    if bt.n != 0 { r = field_type_span(decls, src, bt.s, bt.n, expr_field_name_s(e), expr_field_name_l(e), a) }
  }
  if not ex_is_field(e) {
    ns := ex_var_ns(e)
    nl := ex_var_nl(e)
    pidx := param_find(params_head, src, ns, nl, a)
    if pidx >= 0 {
      rs := rv_param_struct_ns(params_head, src, ns, nl, a, decls)
      rn := rv_param_struct_nl(params_head, src, ns, nl, a, decls)
      if rn != 0 and layout_kind_is_byte(layout_kind(decls, src, rs, rn, a)) { r = CSpan(s = rs, n = rn) }
    }
  }
  r
}

rv_std_param_path_ok := fn(e : ptr(Expr), params_head : Option(ptr(mut Param)), src : ptr(u8), a : rt::Arena, decls : ptr(rt::Vec)) -> bool {
  if not ex_is_field(e) { return false }
  base := expr_field_base(e)
  bt := rv_std_param_path_ty(base, params_head, src, a, decls)
  if bt.n == 0 { return false }
  layout_field_offset_bytes(decls, src, bt.s, bt.n, expr_field_name_s(e), expr_field_name_l(e), a) >= 0
}

rv_std_param_path_bo := fn(e : ptr(Expr), params_head : Option(ptr(mut Param)), src : ptr(u8), a : rt::Arena, decls : ptr(rt::Vec)) -> i64 {
  if not rv_std_param_path_ok(e, params_head, src, a, decls) { return 0 - 1 }
  base := expr_field_base(e)
  mut pbo := i64(0)
  if ex_is_field(base) { pbo = rv_std_param_path_bo(base, params_head, src, a, decls) }
  bt := rv_std_param_path_ty(base, params_head, src, a, decls)
  pbo + layout_field_offset_bytes(decls, src, bt.s, bt.n, expr_field_name_s(e), expr_field_name_l(e), a)
}

rv_std_param_path_idx := fn(e : ptr(Expr), params_head : Option(ptr(mut Param)), src : ptr(u8), a : rt::Arena, decls : ptr(rt::Vec)) -> i64 {
  if not rv_std_param_path_ok(e, params_head, src, a, decls) { return 0 - 1 }
  base := expr_field_base(e)
  if ex_is_field(base) { return rv_std_param_path_idx(base, params_head, src, a, decls) }
  param_find(params_head, src, ex_var_ns(base), ex_var_nl(base), a)
}

## STANDARD BYTE-LAYOUT ARRAY-ELEMENT PATH (CLAYOUT S3(d)). The root is an INDEX of a
## byte-tier struct array, followed by zero or more FIELD hops. The runtime element base is resolved
## separately from the cumulative field byte offset so the historical word-tier place path stays intact.
rv_std_idx_path_ty := fn(e : ptr(Expr), body_head : Option(ptr(mut Stmt)), src : ptr(u8), a : rt::Arena, decls : ptr(rt::Vec)) -> CSpan {
  mut r := CSpan(s = 0, n = 0)
  if ex_is_index(e) {
    bt := rv_place_ty(ex_index_base(e), body_head, src, a, decls)
    if bt.n != 0 {
      et := lower_ctx::arrty_elem(src, bt.s, bt.n)
      if et.n != 0 and std_array_elem_byte_tier(decls, src, et.s, et.n, a) { r = et }
    }
    return r
  }
  if ex_is_field(e) {
    base := expr_field_base(e)
    bt := rv_std_idx_path_ty(base, body_head, src, a, decls)
    if bt.n != 0 {
      bo := layout_field_offset_bytes(decls, src, bt.s, bt.n, expr_field_name_s(e), expr_field_name_l(e), a)
      if bo >= 0 { r = field_type_span(decls, src, bt.s, bt.n, expr_field_name_s(e), expr_field_name_l(e), a) }
    }
  }
  r
}

rv_std_idx_path_ok := fn(e : ptr(Expr), body_head : Option(ptr(mut Stmt)), src : ptr(u8), a : rt::Arena, decls : ptr(rt::Vec)) -> bool {
  if not ex_is_index(e) and not ex_is_field(e) { return false }
  rv_std_idx_path_ty(e, body_head, src, a, decls).n != 0
}

rv_std_idx_path_bo := fn(e : ptr(Expr), body_head : Option(ptr(mut Stmt)), src : ptr(u8), a : rt::Arena, decls : ptr(rt::Vec)) -> i64 {
  if not rv_std_idx_path_ok(e, body_head, src, a, decls) { return 0 - 1 }
  if ex_is_index(e) { return 0 }
  base := expr_field_base(e)
  bt := rv_std_idx_path_ty(base, body_head, src, a, decls)
  rv_std_idx_path_bo(base, body_head, src, a, decls) + layout_field_offset_bytes(decls, src, bt.s, bt.n, expr_field_name_s(e), expr_field_name_l(e), a)
}

rv_std_idx_root_arr := fn(e : ptr(Expr)) -> ptr(Expr) {
  if ex_is_index(e) { return ex_index_base(e) }
  if ex_is_field(e) { return rv_std_idx_root_arr(expr_field_base(e)) }
  unchecked bitcast(ptr(Expr), 0)
}

rv_std_idx_root_idx := fn(e : ptr(Expr)) -> ptr(Expr) {
  if ex_is_index(e) { return ex_index_idx(e) }
  if ex_is_field(e) { return rv_std_idx_root_idx(expr_field_base(e)) }
  unchecked bitcast(ptr(Expr), 0)
}


rv_std_store_scalar := fn(off : i64, width : usize, in out sb : rt::StrBuf) {
  if width == 1 { push_str(sb, "  sb a0, ") ; push_int(sb, off) ; push_str(sb, "(s0)\n") }
  if width == 2 { push_str(sb, "  sh a0, ") ; push_int(sb, off) ; push_str(sb, "(s0)\n") }
  if width == 4 { push_str(sb, "  sw a0, ") ; push_int(sb, off) ; push_str(sb, "(s0)\n") }
  if width == 8 { push_str(sb, "  sd a0, ") ; push_int(sb, off) ; push_str(sb, "(s0)\n") }
  if width != 1 and width != 2 and width != 4 and width != 8 { push_str(sb, "  ebreak # unsupported standard scalar width\n") }
}

## The WIDTH-based core of the standard-byte scalar load. CLAYOUT S3(c) needs it: the shared copy
## plan (`layout_copy_step`) carries a width + signedness, not a type span, because the plan is computed
## once in `lower_layout` for all four backends.
rv_std_load_width := fn(off : i64, width : usize, signed : bool, in out sb : rt::StrBuf) {
  if width == 1 and signed { push_str(sb, "  lb a0, ") ; push_int(sb, off) ; push_str(sb, "(s0)\n") }
  if width == 1 and (not signed) { push_str(sb, "  lbu a0, ") ; push_int(sb, off) ; push_str(sb, "(s0)\n") }
  if width == 2 and signed { push_str(sb, "  lh a0, ") ; push_int(sb, off) ; push_str(sb, "(s0)\n") }
  if width == 2 and (not signed) { push_str(sb, "  lhu a0, ") ; push_int(sb, off) ; push_str(sb, "(s0)\n") }
  if width == 4 and signed { push_str(sb, "  lw a0, ") ; push_int(sb, off) ; push_str(sb, "(s0)\n") }
  if width == 4 and (not signed) { push_str(sb, "  lwu a0, ") ; push_int(sb, off) ; push_str(sb, "(s0)\n") }
  if width == 8 { push_str(sb, "  ld a0, ") ; push_int(sb, off) ; push_str(sb, "(s0)\n") }
  if width != 1 and width != 2 and width != 4 and width != 8 { push_str(sb, "  ebreak # unsupported standard scalar width\n") }
}

rv_std_load_scalar := fn(off : i64, ts : usize, tl : usize, in out sb : rt::StrBuf, src : ptr(u8)) {
  width := scalar_byte_size(src, ts, tl)
  signed := tl != 0 and str_at((src + ts), 1) == "i"
  rv_std_load_width(off, width, signed, sb)
}

## Pointer-relative scalar load for a composed array-element place. The place resolver leaves the byte
## address in a0; the destination may be a0 as well, so no scratch register or frame offset is needed.
rv_std_load_width_a0 := fn(width : usize, signed : bool, in out sb : rt::StrBuf) {
  if width == 1 and signed { push_str(sb, "  lb a0, 0(a0)\n") }
  if width == 1 and (not signed) { push_str(sb, "  lbu a0, 0(a0)\n") }
  if width == 2 and signed { push_str(sb, "  lh a0, 0(a0)\n") }
  if width == 2 and (not signed) { push_str(sb, "  lhu a0, 0(a0)\n") }
  if width == 4 and signed { push_str(sb, "  lw a0, 0(a0)\n") }
  if width == 4 and (not signed) { push_str(sb, "  lwu a0, 0(a0)\n") }
  if width == 8 { push_str(sb, "  ld a0, 0(a0)\n") }
  if width != 1 and width != 2 and width != 4 and width != 8 { push_str(sb, "  ebreak # unsupported standard scalar width at place\n") }
}

## Issue #441 — the `deref(p) = v` STORE through a pointer whose pointee width is known. `a1` holds the
## byte address and `a0` the value; width 8 is the pre-existing `sd a0, 0(a1)`, byte-for-byte.
##
## A SUB-WORD pointee is a LOCATED REFUSAL, not a narrow store, and the reason is measured rather than
## conservative. A narrow store makes the destination's byte image observable at sub-word granularity,
## and this backend's byte images do not yet conform where the spec pins one: it has no `@repr(T)` enum
## tag width at all (`src/lower.al` carries `emit_repr_tag_store`/`emit_repr_tag_load`; this file and
## `src/aarch64.al` contain no `@repr` handling), so an enum local's tag occupies a whole word. With the
## narrow store in place `test/repr_tag_store.al` answered 20 where x86_64 answers 42 — a wrong value
## where there had been a trap, which I11 forbids. The READ side has no such hazard and IS narrowed.
## The residual is the sub-word deref STORE on this backend pair, and it is fail-loud until the
## `@repr` tag width lands here.
rv_deref_store_width_a1 := fn(width : usize, in out sb : rt::StrBuf) {
  if width == 8 { push_str(sb, "  sd a0, 0(a1)\n") }
  else {
    push_str(sb, "  ebreak # located: deref-store through a ")
    push_int(sb, i64(width))
    push_str(sb, "-byte pointee needs the @repr/sub-word byte image (riscv64)\n")
  }
}

## CLAYOUT S3(c) — THE ONE BYTE-PRECISE WHOLE-VALUE COPIER, riscv64's spelling. `soff` is the
## child's §6.1 byte offset inside the frame (ascending from s0), `doff` the destination local's own
## frame offset; the destination's word `w` is at `doff + w*8`, its byte `k` at `doff + k`. WHICH of the
## two it is read at is decided by `std_copy_kind` in `lower_layout`, shared with the other three
## backends. A word-granular child never reaches here — its word copy IS its byte copy.
rv_std_copy := fn(ts : usize, tl : usize, soff : i64, doff : i64, in out sb : rt::StrBuf, decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena) {
  ck := std_copy_kind(decls, src, ts, tl, a)
  if ck == 0 { push_str(sb, "  ebreak # whole-value copy outside the byte-precise copier's domain\n") }
  if ck == 1 {
    nb := i64(std_copy_image_bytes(decls, src, ts, tl, a))
    mut k := i64(0)
    while k < nb {
      push_str(sb, "  lbu a0, ") ; push_int(sb, soff + k) ; push_str(sb, "(s0)\n")
      push_str(sb, "  sb a0, ") ; push_int(sb, doff + k) ; push_str(sb, "(s0)\n")
      k = k + 1
    }
  }
  if ck == 2 {
    ns := i64(layout_copy_nsteps(decls, src, ts, tl, a))
    mut i := i64(0)
    while i < ns {
      st := layout_copy_step(decls, src, ts, tl, i, a)
      if st.found { rv_std_load_width(soff + st.sbo, st.sz, st.signed, sb) }
      if st.found { push_str(sb, "  sd a0, ") ; push_int(sb, doff + st.dwo * 8) ; push_str(sb, "(s0)\n") }
      if not st.found { push_str(sb, "  ebreak # byte-precise copy plan shorter than its own step count\n") }
      i = i + 1
    }
  }
}

## Recursive constructor writer for a standard-byte struct local. Direct byte arrays are stored one byte
## at a time; nested word-granular structs retain their own natural word fields at the containing byte
## offset. Whole-value copies stay on the existing word-copy path once their byte offset is aligned.
rv_std_store_value := fn(pe : ptr(Expr), off : i64, ts : usize, tl : usize, wsize : usize, in out sb : rt::StrBuf, a : rt::Arena, src : ptr(u8), params_head : Option(ptr(mut Param)), pcount : i64, body_head : Option(ptr(mut Stmt)), decls : ptr(rt::Vec), bind_head : Option(ptr(mut Bind)), bind_base : i64) -> i64 {
  es := lower_ctx::arrty_elem(src, ts, tl)
  if es.n != 0 {
    mut bytearr := false
    if scalar_byte_size(src, es.s, es.n) == 1 { bytearr = true }
    if bytearr and ex_is_array_lit(pe) {
      mut g : Option(ptr(mut Arg)) = ex_array_lit_ehead(pe)
      mut k := i64(0)
      loop {
        match g {
          Some(gq) => {
            ga := deref(arg_p(gq))
            emit_rv_expr(ga.e, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
            push_str(sb, "  sb a0, ") ; push_int(sb, off + k) ; push_str(sb, "(s0)\n")
            k = k + 1
            g = ga.next
          }
          None => { break }
        }
      }
      return k
    }
    push_str(sb, "  ebreak # unsupported standard array field construction\n")
    return i64(wsize)
  }
  bn := base_type_name(src, ts, tl)
  if struct_decl_of(decls, src, bn.s, bn.n) >= 0 {
  ## CLAYOUT S3(b) — THE CHILD MUST BE IN THE BYTE-PRECISE WHOLE-VALUE WRITER'S DOMAIN, which is
  ## `lower_layout::std_struct_is_byte_writable`: ONE predicate, asked by this recursion and by
  ## x86_64's `emit_standard_assign` recursion alike, so all four backends now build the same §6.1
  ## image and every reader resolves it through the same `layout_field_offset_bytes`. S3(a) had to gate
  ## this on `std_struct_is_word_granular` instead, because x86_64 delegated the same child to the WORD
  ## constructor `emit_struct_assign`: measured then on
  ## `struct { data : [u8;8], inner : struct { a : u16, b : u16 } }`, `o.inner.b` answered 22 here and
  ## 0 on x86_64, so all four were made to refuse (I11 permits a trap, never a wrong value). A child
  ## OUTSIDE the domain — one carrying a `str`, an enum, a union, a tuple or a non-byte array — still
  ## has no store here and still traps.
    if expr_is_struct_lit(pe) and std_struct_is_byte_writable(decls, src, ts, tl, a) { return rv_std_store_struct(pe, off, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base) }
    push_str(sb, "  ebreak # unsupported standard aggregate field construction\n")
    return i64(struct_words(decls, src, ts, tl, a))
  }
  emit_rv_expr(pe, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
  rv_std_store_scalar(off, scalar_byte_size(src, ts, tl), sb)
  i64(standard_type_byte_size(decls, src, ts, tl, wsize, a))
}

rv_std_store_struct := fn(pe : ptr(Expr), off : i64, in out sb : rt::StrBuf, a : rt::Arena, src : ptr(u8), params_head : Option(ptr(mut Param)), pcount : i64, body_head : Option(ptr(mut Stmt)), decls : ptr(rt::Vec), bind_head : Option(ptr(mut Bind)), bind_base : i64) -> i64 {
  sns := expr_struct_lit_ns(pe)
  snl := expr_struct_lit_nl(pe)
  di := struct_decl_of(decls, src, sns, snl)
  if di < 0 { push_str(sb, "  ebreak # unknown standard struct literal\n") ; return 0 }
  d := deref(decl_at(Decl, rt::vec_get(deref(decls), usize(di))))
  mut f := d.fields_head
  mut g : Option(ptr(mut Arg)) = ex_struct_lit_args(pe)
  loop {
    match f {
      Some(fq) => {
        match g {
          None => { break }
          Some(gq) => {
            fd := deref(fld_p(fq))
            ga := deref(arg_p(gq))
            bo := standard_field_byte_offset(decls, src, sns, snl, fd.ns, fd.nl, a)
            ft := field_type_span(decls, src, sns, snl, fd.ns, fd.nl, a)
            if bo >= 0 and ft.n != 0 { _sw := rv_std_store_value(ga.e, off + bo, ft.s, ft.n, fd.wsize, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base) }
            if bo < 0 or ft.n == 0 { push_str(sb, "  ebreak # unresolved standard struct field\n") }
            f = fd.next
            g = ga.next
          }
        }
      }
      None => { break }
    }
  }
  i64(standard_type_byte_size(decls, src, sns, snl, 1, a))
}

## Pointer-relative counterpart of the standard-byte literal writer. The element base is kept at 0(sp)
## while each literal expression is emitted. This is intentionally used only for a byte-tier array
## element whole-assignment; the established frame-relative writer above remains unchanged.
rv_std_store_value_atptr := fn(pe : ptr(Expr), off : i64, ts : usize, tl : usize, wsize : usize, in out sb : rt::StrBuf, a : rt::Arena, src : ptr(u8), params_head : Option(ptr(mut Param)), pcount : i64, body_head : Option(ptr(mut Stmt)), decls : ptr(rt::Vec), bind_head : Option(ptr(mut Bind)), bind_base : i64) -> i64 {
  es := lower_ctx::arrty_elem(src, ts, tl)
  if es.n != 0 {
    if scalar_byte_size(src, es.s, es.n) == 1 and ex_is_array_lit(pe) {
      mut g : Option(ptr(mut Arg)) = ex_array_lit_ehead(pe)
      mut k := i64(0)
      loop {
        match g {
          Some(gq) => {
            ga := deref(arg_p(gq))
            emit_rv_expr(ga.e, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
            push_str(sb, "  ld a1, 0(sp)\n  sb a0, ") ; push_int(sb, off + k) ; push_str(sb, "(a1)\n")
            k = k + 1
            g = ga.next
          }
          None => { break }
        }
      }
      return k
    }
    push_str(sb, "  ebreak # unsupported byte-tier array field construction at pointer\n")
    return i64(wsize)
  }
  bn := base_type_name(src, ts, tl)
  if struct_decl_of(decls, src, bn.s, bn.n) >= 0 {
    if expr_is_struct_lit(pe) and std_struct_is_byte_writable(decls, src, ts, tl, a) { return rv_std_store_struct_atptr(pe, off, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base) }
    push_str(sb, "  ebreak # unsupported byte-tier aggregate construction at pointer\n")
    return i64(wsize)
  }
  emit_rv_expr(pe, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
  push_str(sb, "  ld a1, 0(sp)\n")
  width := scalar_byte_size(src, ts, tl)
  if width == 1 { push_str(sb, "  sb a0, ") ; push_int(sb, off) ; push_str(sb, "(a1)\n") }
  if width == 2 { push_str(sb, "  sh a0, ") ; push_int(sb, off) ; push_str(sb, "(a1)\n") }
  if width == 4 { push_str(sb, "  sw a0, ") ; push_int(sb, off) ; push_str(sb, "(a1)\n") }
  if width == 8 { push_str(sb, "  sd a0, ") ; push_int(sb, off) ; push_str(sb, "(a1)\n") }
  if width != 1 and width != 2 and width != 4 and width != 8 { push_str(sb, "  ebreak # unsupported byte-tier scalar width at pointer\n") }
  i64(standard_type_byte_size(decls, src, ts, tl, wsize, a))
}

rv_std_store_struct_atptr := fn(pe : ptr(Expr), off : i64, in out sb : rt::StrBuf, a : rt::Arena, src : ptr(u8), params_head : Option(ptr(mut Param)), pcount : i64, body_head : Option(ptr(mut Stmt)), decls : ptr(rt::Vec), bind_head : Option(ptr(mut Bind)), bind_base : i64) -> i64 {
  sns := expr_struct_lit_ns(pe)
  snl := expr_struct_lit_nl(pe)
  di := struct_decl_of(decls, src, sns, snl)
  if di < 0 { push_str(sb, "  ebreak # unknown byte-tier struct literal at pointer\n") ; return 0 }
  d := deref(decl_at(Decl, rt::vec_get(deref(decls), usize(di))))
  mut f := d.fields_head
  mut g : Option(ptr(mut Arg)) = ex_struct_lit_args(pe)
  loop {
    match f {
      Some(fq) => {
        match g {
          None => { break }
          Some(gq) => {
            fd := deref(fld_p(fq))
            ga := deref(arg_p(gq))
            bo := standard_field_byte_offset(decls, src, sns, snl, fd.ns, fd.nl, a)
            ft := field_type_span(decls, src, sns, snl, fd.ns, fd.nl, a)
            if bo >= 0 and ft.n != 0 { _sw := rv_std_store_value_atptr(ga.e, off + bo, ft.s, ft.n, fd.wsize, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base) }
            if bo < 0 or ft.n == 0 { push_str(sb, "  ebreak # unresolved byte-tier field at pointer\n") }
            f = fd.next
            g = ga.next
          }
        }
      }
      None => { break }
    }
  }
  i64(standard_type_byte_size(decls, src, sns, snl, 1, a))
}
## EnumLit shape accessors are shared through lower_ctx; enum resolution remains backend-local.
rv_direct_enum_ns := fn(head : Option(ptr(mut Stmt)), src : ptr(u8), ns : usize, nl : usize, a : rt::Arena) -> usize {
  mut s : Option(ptr(mut Stmt)) = head
  mut rs : usize = 0
  mut done := false
  loop {
    match s {
      Some(sq) => {
        if not ((not done)) { break }
        st := deref(stmt_p(Stmt, sq))
        match st {
          Stmt::Assign(ans, anl, v, nx) => {
            if streq(src, ans, anl, ns, nl) and expr_is_enum_lit(v) { rs = expr_enum_lit_ns(v) ; done = true }
            ## a local bound to an enum-RETURNING CALL takes the callee's returned enum type (§8 piece 3).
            if streq(src, ans, anl, ns, nl) and (not done) { cre := rv_call_ret_enum_span(v, rv_decls(), src, a) ; if cre.n != 0 { rs = cre.s ; done = true } }
            ## a local bound to a WIDE-enum-RETURNING CALL (> 8 words, a0 SRET) takes the callee's enum type too.
            if streq(src, ans, anl, ns, nl) and (not done) { cres := rv_call_ret_enum_sret_span(v, rv_decls(), src, a) ; if cres.n != 0 { rs = cres.s ; done = true } }
            s = nx
          }
          Stmt::Return(rv, nx) => { s = nx }
          Stmt::While(c, b, nx) => { s = nx }
          Stmt::For(fns, fnl, flo, fhi, fb, nx) => { s = nx }
          Stmt::CompForRange(rvs, rvl, rlo, rhi, rb, nx) => { s = nx }
          Stmt::CompIf(cc, th, el, nx) => { s = nx }
          Stmt::Loop(lb, lnx) => { s = lnx }
          Stmt::Unchecked(ub, unx) => { s = unx }
          Stmt::Break(_bv, _bd, bnx) => { s = bnx }
          Stmt::Continue(_cd, cnx) => { s = cnx }
          Stmt::If(c, th, el, nx) => { s = nx }
          Stmt::ExprStmt(e, nx) => { s = nx }
          Stmt::FieldAssign(bns, bnl, fns, fnl, fv, nx) => { s = nx }
          Stmt::IndexFieldAssign(_ifb, _ifi, _iffs, _iffl, _ifv, ifnx) => { s = ifnx }
          Stmt::IndexAssign(_iab, _iai, _iav, ianx) => { s = ianx }
          Stmt::FieldPathAssign(_fpp, _fpv, fpnx) => { s = fpnx }
          Stmt::DerefAssign(_dpe, _dval, dnx) => { s = dnx }
          ## #544 stage 1 — enumerated once #680/#660 made this `match` checked: a new variant is refused here.
          Stmt::Match | Stmt::CompFor | Stmt::CompMatch | Stmt::AllocWith => { s = Option.None }
        }
      }
      None => { break }
    }
  }
  rs
}
rv_direct_enum_nl := fn(head : Option(ptr(mut Stmt)), src : ptr(u8), ns : usize, nl : usize, a : rt::Arena) -> usize {
  mut s : Option(ptr(mut Stmt)) = head
  mut rn : usize = 0
  mut done := false
  loop {
    match s {
      Some(sq) => {
        if not ((not done)) { break }
        st := deref(stmt_p(Stmt, sq))
        match st {
          Stmt::Assign(ans, anl, v, nx) => {
            if streq(src, ans, anl, ns, nl) and expr_is_enum_lit(v) { rn = expr_enum_lit_nl(v) ; done = true }
            if streq(src, ans, anl, ns, nl) and (not done) { cre := rv_call_ret_enum_span(v, rv_decls(), src, a) ; if cre.n != 0 { rn = cre.n ; done = true } }
            ## a local bound to a WIDE-enum-RETURNING CALL (> 8 words, a0 SRET) takes the callee's enum width too.
            if streq(src, ans, anl, ns, nl) and (not done) { cres := rv_call_ret_enum_sret_span(v, rv_decls(), src, a) ; if cres.n != 0 { rn = cres.n ; done = true } }
            s = nx
          }
          Stmt::Return(rv, nx) => { s = nx }
          Stmt::While(c, b, nx) => { s = nx }
          Stmt::For(fns, fnl, flo, fhi, fb, nx) => { s = nx }
          Stmt::CompForRange(rvs, rvl, rlo, rhi, rb, nx) => { s = nx }
          Stmt::CompIf(cc, th, el, nx) => { s = nx }
          Stmt::Loop(lb, lnx) => { s = lnx }
          Stmt::Unchecked(ub, unx) => { s = unx }
          Stmt::Break(_bv, _bd, bnx) => { s = bnx }
          Stmt::Continue(_cd, cnx) => { s = cnx }
          Stmt::If(c, th, el, nx) => { s = nx }
          Stmt::ExprStmt(e, nx) => { s = nx }
          Stmt::FieldAssign(bns, bnl, fns, fnl, fv, nx) => { s = nx }
          Stmt::IndexFieldAssign(_ifb, _ifi, _iffs, _iffl, _ifv, ifnx) => { s = ifnx }
          Stmt::IndexAssign(_iab, _iai, _iav, ianx) => { s = ianx }
          Stmt::FieldPathAssign(_fpp, _fpv, fpnx) => { s = fpnx }
          Stmt::DerefAssign(_dpe, _dval, dnx) => { s = dnx }
          ## #544 stage 1 — enumerated once #680/#660 made this `match` checked: a new variant is refused here.
          Stmt::Match | Stmt::CompFor | Stmt::CompMatch | Stmt::AllocWith => { s = Option.None }
        }
      }
      None => { break }
    }
  }
  rn
}

## The local whose binding gives `[ns, nl]` its enum type: itself, or for a copy `q := p` of another
## local the end of that chain (#2217). A copy had no enum type here, so it was passed by its first
## word where the callee expects an address, and a `match` on it trapped. Only a name's FIRST binding is
## followed, and at most 32 of them, so an assignment cycle (`t := a; a = b; b = t`) ends.
rv_enum_copy_root := fn(head : Option(ptr(mut Stmt)), src : ptr(u8), ns : usize, nl : usize, a : rt::Arena) -> CSpan {
  mut cs := ns
  mut cn := nl
  mut hops := 0
  mut go := rv_direct_enum_nl(head, src, cs, cn, a) == 0
  while go and hops < 32 {
    go = false
    match rv_first_handle(head, cs, cn, src, a) {
      Some(sq) => {
        match deref(stmt_p(Stmt, sq)) {
          Stmt::Assign(ans, anl, v, nx) => {
            vn := ex_var_nl(v)
            if vn != 0 {
              cs = ex_var_ns(v)
              cn = vn
              go = rv_direct_enum_nl(head, src, cs, cn, a) == 0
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
    hops = hops + 1
  }
  CSpan(s = cs, n = cn)
}
rv_local_enum_ns := fn(head : Option(ptr(mut Stmt)), src : ptr(u8), ns : usize, nl : usize, a : rt::Arena) -> usize {
  r := rv_enum_copy_root(head, src, ns, nl, a)
  rv_direct_enum_ns(head, src, r.s, r.n, a)
}
rv_local_enum_nl := fn(head : Option(ptr(mut Stmt)), src : ptr(u8), ns : usize, nl : usize, a : rt::Arena) -> usize {
  r := rv_enum_copy_root(head, src, ns, nl, a)
  rv_direct_enum_nl(head, src, r.s, r.n, a)
}
## The enum-type name (start / len) of an enum-typed PARAM `[ns,nl]` (T names an enum decl), else 0/0. An
## enum param is passed BY REFERENCE (slot holds the base address of the {disc, payload…} block); a
## `match <param>` derefs it (§8 piece 3).
rv_param_enum_ns := fn(params_head : Option(ptr(mut Param)), src : ptr(u8), ns : usize, nl : usize, decls : ptr(rt::Vec)) -> usize {
  mut p := params_head
  mut rs : usize = 0
  loop {
    match p {
      Some(pq) => {
        pm := deref(param_p(pq))
        if streq(src, pm.ns, pm.nl, ns, nl) {
          ## GENERICS (§8): substitute the type-param with the instance type so a `v : T` ENUM param is
          ## recognized (in-instance only). base_type_name strips a generic application (`Opt(T)` → `Opt`).
          mut ets := pm.ts
          mut etl := pm.tl
          if RV_SUB_GPL != 0 { if streq(src, pm.ts, pm.tl, RV_SUB_GPS, RV_SUB_GPL) { ets = RV_SUB_ITS ; etl = RV_SUB_ITL } }
          bt := base_type_name(src, ets, etl)
          if enum_decl_of(decls, src, bt.s, bt.n) >= 0 { rs = bt.s }
        }
        p = pm.next
      }
      None => { break }
    }
  }
  rs
}
rv_param_enum_nl := fn(params_head : Option(ptr(mut Param)), src : ptr(u8), ns : usize, nl : usize, decls : ptr(rt::Vec)) -> usize {
  mut p := params_head
  mut rn : usize = 0
  loop {
    match p {
      Some(pq) => {
        pm := deref(param_p(pq))
        if streq(src, pm.ns, pm.nl, ns, nl) {
          mut ets := pm.ts
          mut etl := pm.tl
          if RV_SUB_GPL != 0 { if streq(src, pm.ts, pm.tl, RV_SUB_GPS, RV_SUB_GPL) { ets = RV_SUB_ITS ; etl = RV_SUB_ITL } }
          bt := base_type_name(src, ets, etl)
          if enum_decl_of(decls, src, bt.s, bt.n) >= 0 { rn = bt.n }
        }
        p = pm.next
      }
      None => { break }
    }
  }
  rn
}
## Are ALL payload args of an EnumLit `v` single-word scalars (not a struct/enum/str literal)? Gates the
## by-reference enum-value materialization (piece 3) to the scalar-payload case.
rv_elit_payload_scalar := fn(v : ptr(Expr)) -> bool {
  mut g : Option(ptr(mut Arg)) = ex_enum_lit_args(v)
  mut ok := true
  loop { match g { Some(gq) => { ga := deref(arg_p(gq)) ; if expr_is_struct_lit(ga.e) or expr_is_enum_lit(ga.e) or expr_is_str_lit(ga.e) { ok = false } ; g = ga.next }; None => { break } } }
  ok
}

rv_alit_nel := fn(v : ptr(Expr)) -> i64 {
  mut r := 0
  match deref(v) {
    Expr::ArrayLit(al_n, al_e) => { r = i64(al_n) }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call
      | Expr::StructLit | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit
      | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked
      | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => {}
  }
  r
}
rv_is_array_local := fn(head : Option(ptr(mut Stmt)), src : ptr(u8), ns : usize, nl : usize, a : rt::Arena) -> bool {
  d : Option(ptr(mut Stmt)) = lower_layout::local_decl_assign(head, src, ns, nl)
  mut r := false
  match d {
    Some(dq) => {
      st := deref(stmt_p(Stmt, dq))
      match st {
        Stmt::Assign(ans, anl, v, nx) => {
          if ex_is_array_lit(v) { r = true }
          if (not r) and rv_call_ret_struct_span(v, rv_decls(), src, a).n != 0 { r = true }
          ## `mut xs : [E; N]` — an explicitly UNINITIALIZED fixed-array local. The parser plants a Num(0)
          ## sentinel, so its array-ness lives only in the source annotation (rv_ann_arr_nel).
          if (not r) and rv_ann_arr_nel(src, ans, anl, v) > 0 { r = true }
        }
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

## The element COUNT of the array LOCAL `[ns,nl]` (its first `:=` ArrayLit length), 0 if none — the
## static bound for a `verify.checked` index guard (riscv64 analogue of x86_64's `ent.snl`). Same scan
## shape as `rv_is_array_local`.
rv_array_nel := fn(head : Option(ptr(mut Stmt)), src : ptr(u8), ns : usize, nl : usize, a : rt::Arena) -> i64 {
  mut s : Option(ptr(mut Stmt)) = head
  mut r := 0
  mut done := false
  loop {
    match s {
      Some(sq) => {
        if not ((not done)) { break }
        st := deref(stmt_p(Stmt, sq))
        match st {
          Stmt::Assign(ans, anl, v, nx) => {
            if streq(src, ans, anl, ns, nl) and ex_is_array_lit(v) { r = rv_alit_nel(v) ; done = true }
            if streq(src, ans, anl, ns, nl) and (not done) {
              cr := rv_call_ret_struct_span(v, rv_decls(), src, a)
              if cr.n != 0 and str_at((src + cr.s), 1) == "(" { r = i64(tuple_words(src, cr.s, cr.n)) ; done = true }
            }
            ## `mut xs : [E; N]` — the UNINITIALIZED form: the static bound comes from the annotation.
            if streq(src, ans, anl, ns, nl) and (not done) {
              an := rv_ann_arr_nel(src, ans, anl, v)
              if an > 0 { r = an ; done = true }
            }
            s = nx
          }
          Stmt::Return(rv, nx) => { s = nx }
          Stmt::While(c, b, nx) => { s = nx }
          Stmt::For(fns, fnl, flo, fhi, fb, nx) => { s = nx }
          Stmt::CompForRange(rvs, rvl, rlo, rhi, rb, nx) => { s = nx }
          Stmt::CompIf(cc, th, el, nx) => { s = nx }
          Stmt::Loop(lb, lnx) => { s = lnx }
          Stmt::Unchecked(ub, unx) => { s = unx }
          Stmt::Break(_bv, _bd, bnx) => { s = bnx }
          Stmt::Continue(_cd, cnx) => { s = cnx }
          Stmt::If(c, th, el, nx) => { s = nx }
          Stmt::ExprStmt(e, nx) => { s = nx }
          Stmt::FieldAssign(bns, bnl, fns, fnl, fv, nx) => { s = nx }
          Stmt::IndexFieldAssign(_ifb, _ifi, _iffs, _iffl, _ifv, ifnx) => { s = ifnx }
          Stmt::IndexAssign(_iab, _iai, _iav, ianx) => { s = ianx }
          Stmt::FieldPathAssign(_fpp, _fpv, fpnx) => { s = fpnx }
          Stmt::DerefAssign(_dpe, _dval, dnx) => { s = dnx }
          ## #544 stage 1 — enumerated once #680/#660 made this `match` checked: a new variant is refused here.
          Stmt::Match | Stmt::CompFor | Stmt::CompMatch | Stmt::AllocWith => { s = Option.None }
        }
      }
      None => { break }
    }
  }
  r
}

## #1289 — does the iterable `e` of a `for` (an array local by name, or a slice view of one) hold
## BYTE-TIER struct elements (Types §6.1: element stride `layout_elem_stride_bytes`, not a word)? The
## riscv64 `for` arms copy whole words per element, so such an iterable is refused, located, by the
## caller instead of reading the wrong bytes (the issue's `for q in u[1..3]` answered 0). `dep` bounds
## the view-of-a-view walk.
rv_iter_byte_tier := fn(head : Option(ptr(mut Stmt)), src : ptr(u8), e : ptr(Expr), a : rt::Arena, decls : ptr(rt::Vec), dep : i64) -> bool {
  bnl := ex_var_nl(e)
  if bnl == 0 or dep > 8 { return false }
  d : Option(ptr(mut Stmt)) = lower_layout::local_decl_assign(head, src, ex_var_ns(e), bnl)
  mut r := false
  match d {
    Some(dq) => {
      match deref(stmt_p(Stmt, dq)) {
        Stmt::Assign(ans, anl, v, nx) => {
          if ex_is_slice(v) { r = rv_iter_byte_tier(head, src, ex_slice_base(v), a, decls, dep + 1) }
          else if ex_is_array_lit(v) {
            match ex_array_lit_ehead(v) {
              Some(ehq) => {
                e0 := deref(arg_p(ehq)).e
                if expr_is_struct_lit(e0) { r = std_array_elem_byte_tier(decls, src, expr_struct_lit_ns(e0), expr_struct_lit_nl(e0), a) }
              }
              None => {}
            }
          } else {
            an := ann_span(src, ans, anl)
            if an.n != 0 {
              et := lower_ctx::arrty_elem(src, an.s, an.n)
              if et.n != 0 { r = std_array_elem_byte_tier(decls, src, et.s, et.n, a) }
            }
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

## Element WORD stride of an ARRAY-LIT `v`: struct_words for a StructLit first element, 1+enum_max_arity
## for an EnumLit first element, else 1 (scalar). Drives multi-word aggregate-array LAYOUT + iteration —
## the riscv64 dual of x86_64's `ent.estride`. An empty array-lit → 1 (scalar-neutral).
rv_alit_stride := fn(v : ptr(Expr), src : ptr(u8), a : rt::Arena, decls : ptr(rt::Vec)) -> i64 {
  mut w := 1
  eh := ex_array_lit_ehead(v)
  match eh {
    Some(ehq) => {
      a0 := deref(arg_p(ehq))
      e0 := a0.e
      if expr_is_struct_lit(e0) {
        if std_array_elem_byte_tier(decls, src, expr_struct_lit_ns(e0), expr_struct_lit_nl(e0), a) { w = i64(array_elem_word_reservation(decls, src, expr_struct_lit_ns(e0), expr_struct_lit_nl(e0), a)) }
        if not std_array_elem_byte_tier(decls, src, expr_struct_lit_ns(e0), expr_struct_lit_nl(e0), a) { require_no_byte_layout_array_elem(decls, src, expr_struct_lit_ns(e0), expr_struct_lit_nl(e0), a) ; w = i64(struct_words(decls, src, expr_struct_lit_ns(e0), expr_struct_lit_nl(e0), a)) }
      }
      if expr_is_enum_lit(e0) { w = 1 + i64(enum_payload_words(decls, src, expr_enum_lit_ns(e0), expr_enum_lit_nl(e0), a)) }
    }
    None => {}
  }
  w
}
## The element STRUCT span (ns,nl) of the array LOCAL `[ns,nl]` — its first ArrayLit element's StructLit
## name — or {0,0}. Types an aggregate for-loop var so `p.field` reads resolve through the element struct.
rv_arr_elem_struct_span := fn(head : Option(ptr(mut Stmt)), src : ptr(u8), ns : usize, nl : usize, a : rt::Arena) -> CSpan {
  mut s : Option(ptr(mut Stmt)) = head
  mut r := CSpan(s = 0, n = 0)
  mut done := false
  loop {
    match s {
      Some(sq) => {
        if not ((not done)) { break }
        st := deref(stmt_p(Stmt, sq))
        match st {
          Stmt::Assign(ans, anl, v, nx) => {
            if streq(src, ans, anl, ns, nl) {
              if ex_is_array_lit(v) {
                eh := ex_array_lit_ehead(v)
                match eh { Some(ehq) => { a0 := deref(arg_p(ehq)) ; e0 := a0.e ; if expr_is_struct_lit(e0) { r = CSpan(s = expr_struct_lit_ns(e0), n = expr_struct_lit_nl(e0)) } }; None => {} }
                done = true
              }
              ## a range-slice VIEW `s := base[lo..hi]` inherits its element struct from the base ARRAY.
              if ex_is_slice(v) {
                sb2 := ex_slice_base(v)
                r = rv_arr_elem_struct_span(head, src, ex_var_ns(sb2), ex_var_nl(sb2), a)
                done = true
              }
              ## `mut xs : [E; N]` — the UNINITIALIZED form: the element struct comes from the annotation.
              ## Only a real STRUCT element is reported (this resolver's contract); a scalar-element array
              ## keeps {0,0} so nothing types a `u64` element as an aggregate.
              if not done {
                ae := rv_ann_arr_elem(src, ans, anl, v)
                if ae.n != 0 { if struct_decl_of(rv_decls(), src, ae.s, ae.n) >= 0 { r = ae ; done = true } }
              }
            }
            s = nx
          }
          Stmt::Return(rv, nx) => { s = nx }
          Stmt::While(c, b, nx) => { s = nx }
          Stmt::For(fns, fnl, flo, fhi, fb, nx) => { s = nx }
          Stmt::CompForRange(rvs, rvl, rlo, rhi, rb, nx) => { s = nx }
          Stmt::CompIf(cc, th, el, nx) => { s = nx }
          Stmt::Loop(lb, lnx) => { s = lnx }
          Stmt::Unchecked(ub, unx) => { s = unx }
          Stmt::Break(_bv, _bd, bnx) => { s = bnx }
          Stmt::Continue(_cd, cnx) => { s = cnx }
          Stmt::If(c, th, el, nx) => { s = nx }
          Stmt::ExprStmt(e, nx) => { s = nx }
          Stmt::FieldAssign(bns, bnl, fns, fnl, fv, nx) => { s = nx }
          Stmt::IndexFieldAssign(_ifb, _ifi, _iffs, _iffl, _ifv, ifnx) => { s = ifnx }
          Stmt::IndexAssign(_iab, _iai, _iav, ianx) => { s = ianx }
          Stmt::FieldPathAssign(_fpp, _fpv, fpnx) => { s = fpnx }
          Stmt::DerefAssign(_dpe, _dval, dnx) => { s = dnx }
          ## #544 stage 1 — enumerated once #680/#660 made this `match` checked: a new variant is refused here.
          Stmt::Match | Stmt::CompFor | Stmt::CompMatch | Stmt::AllocWith => { s = Option.None }
        }
      }
      None => { break }
    }
  }
  ## not a body local — a struct-element `Slice(P)` PARAM base takes its element struct from the annotation.
  if not done { ps := rv_slice_param_struct_span(rv_params(), src, ns, nl, rv_decls()) ; if ps.n != 0 { r = ps } }
  r
}
## Element WORD stride of the iterable base expr `e` (a Var naming an array LOCAL, or a slice VIEW over
## one) via its ArrayLit; 1 for a scalar/unknown base (so scalar iteration keeps its 1-word element).
rv_iter_stride := fn(head : Option(ptr(mut Stmt)), src : ptr(u8), e : ptr(Expr), a : rt::Arena, decls : ptr(rt::Vec)) -> i64 {
  bns := ex_var_ns(e)
  bnl := ex_var_nl(e)
  mut s : Option(ptr(mut Stmt)) = head
  mut r := 1
  mut done := false
  loop {
    match s {
      Some(sq) => {
        if not ((not done)) { break }
        st := deref(stmt_p(Stmt, sq))
        match st {
          Stmt::Assign(ans, anl, v, nx) => {
            if streq(src, ans, anl, bns, bnl) {
              if ex_is_array_lit(v) { r = rv_alit_stride(v, src, a, decls) ; done = true }
              if ex_is_slice(v) { r = rv_iter_stride(head, src, ex_slice_base(v), a, decls) ; done = true }
              ## `mut xs : [E; N]` — the UNINITIALIZED form: the stride is the DECLARED element's word width.
              if not done {
                ae := rv_ann_arr_elem(src, ans, anl, v)
                if ae.n != 0 { aw := lower_ctx::tyname_words(src, ae.s, ae.n, a, decls) ; if aw > 0 { r = aw ; done = true } }
              }
            }
            s = nx
          }
          Stmt::Return(rv, nx) => { s = nx }
          Stmt::While(c, b, nx) => { s = nx }
          Stmt::For(fns, fnl, flo, fhi, fb, nx) => { s = nx }
          Stmt::CompForRange(rvs, rvl, rlo, rhi, rb, nx) => { s = nx }
          Stmt::CompIf(cc, th, el, nx) => { s = nx }
          Stmt::Loop(lb, lnx) => { s = lnx }
          Stmt::Unchecked(ub, unx) => { s = unx }
          Stmt::Break(_bv, _bd, bnx) => { s = bnx }
          Stmt::Continue(_cd, cnx) => { s = cnx }
          Stmt::If(c, th, el, nx) => { s = nx }
          Stmt::ExprStmt(ex, nx) => { s = nx }
          Stmt::FieldAssign(bns2, bnl2, fns2, fnl2, fv, nx) => { s = nx }
          Stmt::IndexFieldAssign(_ifb, _ifi, _iffs, _iffl, _ifv, ifnx) => { s = ifnx }
          Stmt::IndexAssign(_iab, _iai, _iav, ianx) => { s = ianx }
          Stmt::FieldPathAssign(_fpp, _fpv, fpnx) => { s = fpnx }
          Stmt::DerefAssign(_dpe, _dval, dnx) => { s = dnx }
          ## #544 stage 1 — enumerated once #680/#660 made this `match` checked: a new variant is refused here.
          Stmt::Match | Stmt::CompFor | Stmt::CompMatch | Stmt::AllocWith => { s = Option.None }
        }
      }
      None => { break }
    }
  }
  ## not a body local — a struct/enum-element `Slice(E)` PARAM base has its stride from the param annotation.
  if not done { ps := rv_slice_param_agg_stride(rv_params(), src, bns, bnl, a, decls) ; if ps > 0 { r = ps } }
  r
}

## The riscv64 verification mode (I11 / CG-6/CG-7), mirroring the x86_64 lower's `LCtx.vchk` and
## aarch64's `A64_CHK`: `checked` by default, cleared inside an `unchecked` scope. Its own global
## because the native backends run their own emit (not routed through `lower.al`).
mut RV_CHK := true
## LOOP break/continue targets (per-fn, the RV_CHK pattern — no threaded param). Each holds the label id
## of the nearest enclosing loop: `break` → `.Lbrk<RV_BRK>`, `continue` → `.Lcont<RV_CONT>`. Saved and
## restored around each loop body so nesting resolves to the innermost. Mirrors x86 `cx.brk`/`cx.cont`.
mut RV_BRK := 0
mut RV_CONT := 0

## --- string literals + print (direct `write` syscall) — mirror of aarch64. StringLit shape
## accessors are shared through lower_ctx; decoding and emission remain backend-local. ---
emit_rv_str_bytes := fn(in out sb : rt::StrBuf, src : ptr(u8), ss : usize, sl : usize, lbl : usize) {
  push_str(sb, ".Lstr") ; push_int(sb, i64(lbl)) ; push_str(sb, ":\n  .byte ")
  raw := str_at((src + ss), sl * 4 + 16)
  mut k : usize = 0
  mut em : usize = 0
  mut any := false
  while em < sl {
    if any { push_str(sb, ", ") }
    if bytes(raw)[k] == 92 {
      if bytes(raw)[k + 1] == 120 {
        push_str(sb, "0x")
        push_str(sb, str_at((src + ss + k + 2), 2))
        k = k + 4
      } else { push_int(sb, i64(str_esc_byte(bytes(raw)[k + 1]))) ; k = k + 2 }
    }
    else { push_int(sb, i64(bytes(raw)[k])) ; k = k + 1 }
    any = true
    em += 1
  }
  if not any { push_str(sb, "0") }
  push_str(sb, "\n")
}

## Emit `write(1, .Lstr<lbl> + off, len)` — one literal run of a print template.
emit_rv_print_run := fn(in out sb : rt::StrBuf, lbl : usize, off : i64, len : i64) {
  push_str(sb, "  li a0, 1\n  la a1, .Lstr") ; push_int(sb, i64(lbl)) ; push_str(sb, "\n")
  if off != 0 { push_str(sb, "  addi a1, a1, ") ; push_int(sb, off) ; push_str(sb, "\n") }
  push_str(sb, "  li a2, ") ; push_int(sb, len) ; push_str(sb, "\n  li a7, 64\n  ecall\n")
}

## Emit a print template (RV): literal runs → emit_rv_print_run; `{}` holes → the arg via
## __print_i64/__print_u64, by the hole's static signedness;
## trailing newline (println) → a 1-byte write of .Lprnl. Mirrors wat.al's emit_print_template.
emit_rv_print_template := fn(in out sb : rt::StrBuf, a : rt::Arena, src : ptr(u8), ss : usize, sl : usize, lbl : usize, nl : bool, ah : Option(ptr(mut Arg)), params_head : Option(ptr(mut Param)), pcount : i64, body_head : Option(ptr(mut Stmt)), decls : ptr(rt::Vec), bind_head : Option(ptr(mut Bind)), bind_base : i64) {
  raw := str_at((src + ss), sl * 4 + 16)
  firstarg := deref(arg_at(ah, "argument list ended early"))
  mut argp : Option(ptr(mut Arg)) = firstarg.next
  mut k : usize = 0
  mut dpos : usize = 0
  mut runstart : usize = 0
  while dpos < sl {
    if bytes(raw)[k] == 123 and bytes(raw)[k + 1] == 125 {
      if dpos > runstart { emit_rv_print_run(sb, lbl, i64(runstart), i64(dpos - runstart)) }
      match argp {
        Some(argpq) => {
          ga := deref(arg_p(argpq))
          emit_rv_expr(ga.e, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
          ## The hole's STATIC TYPE picks the renderer (Functions §7.1 -> Stdlib appendix §2: base-10 with
          ## "a leading `-` for a negative two's-complement value"). Every hole used to reach the unsigned
          ## renderer, so `a : i64 = 0 - 128` printed 2^64-128 here while x86_64 printed -128 — a clean
          ## compile, exit 42, wrong TEXT (#443). `rv_hole_signed` asks `lower_layout::operand_signed` — the SAME
          ## oracle `/`, `%` and `shr` route on, so the renderer and the arithmetic agree about what the
          ## operand is — and then, ONLY for rendering, the three shapes that oracle cannot prove and must
          ## not be taught (#457: an `[i64; N]` element, a declared `i64` return, literal arithmetic).
          ## Anything neither layer proves signed keeps the unsigned renderer and its exact previous bytes.
          if rv_hole_signed(ga.e, params_head, body_head, decls, src, a) { RV_PRINT_I64 = true ; push_str(sb, "  call __print_i64\n") } else { push_str(sb, "  call __print_u64\n") }
          argp = ga.next
        }
        None => {}
      }
      k += 2
      dpos += 2
      runstart = dpos
    } else if bytes(raw)[k] == 92 {
      if bytes(raw)[k + 1] == 120 { k += 4 } else { k += 2 }
      dpos += 1
    } else {
      k += 1
      dpos += 1
    }
  }
  if sl > runstart { emit_rv_print_run(sb, lbl, i64(runstart), i64(sl - runstart)) }
  if nl { push_str(sb, "  li a0, 1\n  la a1, .Lprnl\n  li a2, 1\n  li a7, 64\n  ecall\n") }
}

rv_val_words := fn(v : ptr(Expr), src : ptr(u8), a : rt::Arena, decls : ptr(rt::Vec)) -> i64 {
  mut w := 1
  if expr_is_struct_lit(v) { w = i64(struct_words(decls, src, expr_struct_lit_ns(v), expr_struct_lit_nl(v), a)) }
  ## enum instance = 1 discriminant word + enum_max_arity payload words (enum_inst_words omits the disc).
  if expr_is_enum_lit(v) { w = 1 + i64(enum_payload_words(decls, src, expr_enum_lit_ns(v), expr_enum_lit_nl(v), a)) }
  if ex_is_array_lit(v) { w = rv_alit_nel(v) * rv_alit_stride(v, src, a, decls) }
  ## a range-slice binds a 2-word {ptr, len} view.
  if ex_is_slice(v) { w = 2 }
  ## a standard-byte aggregate Field RHS (`q := p.inner`) is copied as the leaf struct's word width;
  ## the source byte offset is handled by the Assign emitter.
  if ex_is_field(v) and stmt_any(RV_BODY) {
    sfp := rv_std_path_ty(v, rv_body(), src, a, decls)
    if rv_std_path_ok(v, rv_body(), src, a, decls) and sfp.n != 0 {
      sbn := base_type_name(src, sfp.s, sfp.n)
      if struct_decl_of(decls, src, sbn.s, sbn.n) >= 0 { w = i64(struct_words(decls, src, sbn.s, sbn.n, a)) }
    }
  }
  ## an aggregate-VAR copy `q := p` (RHS is a bare Var naming a struct/enum LOCAL): size `q` as the source
  ## local's full width (else it reserves one scalar word and the copy overruns the frame). Uses RV_BODY
  ## (this fn's body) since the sizing signature omits body_head. A plain scalar Var stays 1 word.
  vwns := ex_var_ns(v)
  vwnl := ex_var_nl(v)
  if vwnl != 0 and stmt_any(RV_BODY) {
    lsn := rv_local_struct_nl(rv_body(), src, vwns, vwnl, a)
    if lsn != 0 { w = i64(struct_words(decls, src, rv_local_struct_ns(rv_body(), src, vwns, vwnl, a), lsn, a)) }
    len := rv_local_enum_nl(rv_body(), src, vwns, vwnl, a)
    if lsn == 0 and len != 0 { w = 1 + i64(enum_payload_words(decls, src, rv_local_enum_ns(rv_body(), src, vwns, vwnl, a), len, a)) }
  }
  ## `x := xs[i]` — a whole-ELEMENT copy out of an array of scalar-only structs is sized as the ELEMENT
  ## struct's words (a scalar 1-word reservation would let the copy overrun into the next local).
  eisw := rv_index_elem_struct_span(v, src, a, decls)
  if eisw.n != 0 {
    if std_array_elem_byte_tier(decls, src, eisw.s, eisw.n, a) { w = i64(array_elem_word_reservation(decls, src, eisw.s, eisw.n, a)) }
    if not std_array_elem_byte_tier(decls, src, eisw.s, eisw.n, a) { w = i64(struct_words(decls, src, eisw.s, eisw.n, a)) }
  }
  ## a local bound to a struct-RETURNING CALL (`p := mk()`) is sized as the returned struct's words
  ## (§8 piece 2 register struct-return convention) so its `.field` reads resolve.
  crsw := rv_call_ret_struct_span(v, decls, src, a)
  if crsw.n != 0 { w = i64(struct_words(decls, src, crsw.s, crsw.n, a)) ; if str_at((src + crsw.s), 1) == "(" { w = i64(tuple_words(src, crsw.s, crsw.n)) } }
  ## a local bound to an enum-RETURNING CALL (`m := id(…)`) is sized as the enum's full width (§8 piece 3).
  crew := rv_call_ret_enum_span(v, decls, src, a)
  if crew.n != 0 { w = 1 + i64(enum_payload_words(decls, src, crew.s, crew.n, a)) }
  ## a local bound to a WIDE-struct-returning CALL (`s := mk()`, LP64 indirect result) IS the destination
  ## the callee writes through, so it must be sized as the returned struct's full (> 8) word count.
  crtw := rv_call_ret_sret_span(v, decls, src, a)
  if crtw.n != 0 { w = i64(struct_words(decls, src, crtw.s, crtw.n, a)) }
  ## a local bound to a WIDE-ENUM-returning CALL (`m := mk()`, > 8 words) IS the destination the callee
  ## writes through, so it must be sized as the enum's FULL {disc, payload…} width (an under-size would
  ## let the callee's in-place write spill over the next local — a silent corruption).
  cretw := rv_call_ret_enum_sret_span(v, decls, src, a)
  if cretw.n != 0 { w = 1 + i64(enum_payload_words(decls, src, cretw.s, cretw.n, a)) }
  w
}

## First Assign handle of name tree-wide (pre-order, incl. nested while/if/match bodies), or 0. Value
## recursion, no ptr(mut), no early-return-in-arm. Mirror of aarch64/wat.al.
rv_first_handle := fn(list : Option(ptr(mut Stmt)), ns : usize, nl : usize, src : ptr(u8), a : rt::Arena) -> Option(ptr(mut Stmt)) {
  mut s : Option(ptr(mut Stmt)) = list
  mut res : Option(ptr(mut Stmt)) = Option.None
  loop {
    match s {
      Some(sq) => {
        if stmt_any(res) { break }
        st := deref(stmt_p(Stmt, sq))
        match st {
          Stmt::Assign(ans, anl, v, nx) => { if streq(src, ans, anl, ns, nl) { res = Option.Some(sq) } ; s = nx }
          Stmt::While(c, b, nx) => { res = rv_first_handle(b, ns, nl, src, a) ; s = nx }
          Stmt::If(c, th, el, nx) => { res = rv_first_handle(th, ns, nl, src, a) ; if not stmt_any(res) { res = rv_first_handle(el, ns, nl, src, a) } ; s = nx }
          Stmt::Match(msc, mah, mnx) => { mut arm : Option(ptr(mut Arm)) = mah ; loop { match arm { Some(armq) => { if stmt_any(res) { break }; am := deref(arm_p(armq)) ; res = rv_first_handle(am.body_stmts, ns, nl, src, a) ; arm = am.next }; None => { break } } } ; s = mnx }
          ## a `for i in lo..hi` DECLARES the loop var `i`: this For is its first handle; otherwise recurse the body.
          Stmt::For(fns, fnl, flo, fhi, fb, nx) => { if streq(src, fns, fnl, ns, nl) { res = Option.Some(sq) } else { res = rv_first_handle(fb, ns, nl, src, a) } ; s = nx }
          ## a `comptime for i in lo..hi` DECLARES the loop var `i` (like a range `for`): this CompForRange is
          ## its first handle; otherwise recurse the body. CONTINUE past (a `_ => s = 0` would mis-resolve a
          ## local declared after the unrolled loop → silent miscompile).
          Stmt::CompForRange(rvs, rvl, rlo, rhi, rb, nx) => { if streq(src, rvs, rvl, ns, nl) { res = Option.Some(sq) } else { res = rv_first_handle(rb, ns, nl, src, a) } ; s = nx }
          ## a `comptime if` folds to ONE branch but its locals live in the fn frame — recurse BOTH branches
          ## (mirroring rv_local_scan's both-branch scan) and CONTINUE past it, so a local declared after a
          ## CompIf is still found (a `_ => s = 0` would stop the scan and mis-resolve it → silent miscompile).
          Stmt::CompIf(cc, th, el, nx) => { res = rv_first_handle(th, ns, nl, src, a) ; if not stmt_any(res) { res = rv_first_handle(el, ns, nl, src, a) } ; s = nx }
          Stmt::Loop(lb, lnx) => { res = rv_first_handle(lb, ns, nl, src, a) ; s = lnx }
          Stmt::Unchecked(ub, unx) => { res = rv_first_handle(ub, ns, nl, src, a) ; s = unx }
          Stmt::Break(_bv, _bd, bnx) => { s = bnx }
          Stmt::Continue(_cd, cnx) => { s = cnx }
          Stmt::Return(rv, nx) => { s = nx }
          Stmt::ExprStmt(e, nx) => { s = nx }
          Stmt::FieldAssign(bns, bnl, fns, fnl, fv, nx) => { s = nx }
          Stmt::IndexFieldAssign(_ifb, _ifi, _iffs, _iffl, _ifv, ifnx) => { s = ifnx }
          ## an index/field-path assign declares no local but MUST NOT terminate the scan (a leading
          ## `TABLE[2] = …` / `STATE.a.b = …` before the `mut` locals would otherwise hide them).
          Stmt::IndexAssign(ib, ii, iv, nx) => { s = nx }
          Stmt::FieldPathAssign(fpp, fpv, fpnx) => { s = fpnx }
          ## a `deref(p) = v` store declares no local but MUST NOT terminate the scan.
          Stmt::DerefAssign(dpe, dval, dnx) => { s = dnx }
          ## #544 stage 1 — enumerated once #680/#660 made this `match` checked: a new variant is refused here.
          Stmt::CompFor | Stmt::CompMatch | Stmt::AllocWith => { s = Option.None }
        }
      }
      None => { break }
    }
  }
  res
}

## Pre-order WORD scan (tree-wide): accumulate each distinct first-occ local's word-size; return
## `-(wordoff+1)` when `target` is reached, else the running count. Value recursion + `found` flag.
rv_local_scan := fn(list : Option(ptr(mut Stmt)), fn_head : Option(ptr(mut Stmt)), target : Option(ptr(mut Stmt)), before : i64, src : ptr(u8), a : rt::Arena, decls : ptr(rt::Vec)) -> i64 {
  mut s : Option(ptr(mut Stmt)) = list
  mut b := before
  mut found := false
  mut result := 0
  loop {
    match s {
      Some(sq) => {
        if not ((not found)) { break }
        st := deref(stmt_p(Stmt, sq))
        match st {
          Stmt::Assign(ans, anl, v, nx) => {
            if stmt_same(Option.Some(sq), target) { result = 0 - (b + 1) ; found = true }
            else {
              ## `mut xs : [E; N]` (no initializer): the parser's Num(0) sentinel would reserve ONE word, so
              ## the array's element stores would overrun the NEXT local — size the slot from the DECLARED
              ## array type instead. Gated to the fixed-array annotation form, so every other declaration
              ## keeps resolving its width from the VALUE exactly as before (byte-identical).
              if stmt_same(rv_first_handle(fn_head, ans, anl, src, a), Option.Some(sq)) {
                annw := rv_ann_arr_words(src, ans, anl, v, a, decls)
                ## #817 — `mut p : P` (no initializer) of a STRUCT type: the sentinel value is one scalar word,
                ## so `p` got ONE slot and the whole assignment `p = P(..)` wrote its later fields into the
                ## NEXT local's slots (a later `q := p` then read `q.y` from `p.x`'s word). The declaration's
                ## struct type is the local struct-type scan's answer (it reads this form's annotation, #773),
                ## so the slot is that struct's width. Every initialized declaration keeps its value width.
                mut uw := 0
                if ast::local_is_uninit(src, ans, anl) {
                  usl := rv_local_struct_nl(fn_head, src, ans, anl, a)
                  if usl != 0 { uw = i64(struct_words(decls, src, rv_local_struct_ns(fn_head, src, ans, anl, a), usl, a)) }
                }
                if annw > 0 { b = b + annw } else if uw > 0 { b = b + uw } else { b = b + rv_val_words(v, src, a, decls) }
              }
              s = nx
            }
          }
          Stmt::While(c, body, nx) => {
            r := rv_local_scan(body, fn_head, target, b, src, a, decls)
            if r < 0 { result = r ; found = true } else { b = r ; s = nx }
          }
          Stmt::If(c, th, el, nx) => {
            r := rv_local_scan(th, fn_head, target, b, src, a, decls)
            if r < 0 { result = r ; found = true }
            else {
              r2 := rv_local_scan(el, fn_head, target, r, src, a, decls)
              if r2 < 0 { result = r2 ; found = true } else { b = r2 ; s = nx }
            }
          }
          Stmt::Match(msc, mah, mnx) => {
            mut arm : Option(ptr(mut Arm)) = mah
            loop {
              match arm {
                Some(armq) => {
                  if not ((not found)) { break }
                  am := deref(arm_p(armq))
                  r := rv_local_scan(am.body_stmts, fn_head, target, b, src, a, decls)
                  if r < 0 { result = r ; found = true } else { b = r ; arm = am.next }
                }
                None => { break }
              }
            }
            if not found { s = mnx }
          }
          ## a `for … in …` loop var: a RANGE `for i in lo..hi` occupies ONE word; an ITERABLE `for x in xs`
          ## (null `fhi`) occupies TWO — the element var PLUS a hidden index at var-slot+1. First-occurrence
          ## at this For; then scan the body.
          Stmt::For(fns, fnl, flo, fhi, fb, nx) => {
            if stmt_same(Option.Some(sq), target) { result = 0 - (b + 1) ; found = true }
            else {
              if stmt_same(rv_first_handle(fn_head, fns, fnl, src, a), Option.Some(sq)) {
                ## an ITERABLE for = the loop var's element words (rv_iter_stride, 1 for scalar) + a hidden index
                ## word; a RANGE for = 1 word. Scalar stays 2 (stride 1 + 1) — frame layout byte-identical.
                if unchecked bitcast(usize, fhi) == 0 { b = b + rv_iter_stride(fn_head, src, flo, a, decls) + 1 } else { b = b + 1 }
              } else if unchecked bitcast(usize, fhi) == 0 {   ## null-ok: #1938 — an iterable `For` carries a null `hi` (ast.al; not an Option)
                ## #1330 — the loop var's name was bound earlier (Declarations §6.1): the var keeps that slot,
                ## but the hidden index is this loop's own word (`rv_for_index_off`), never the earlier
                ## binding's neighbour.
                b = b + 1
              }
              r := rv_local_scan(fb, fn_head, target, b, src, a, decls)
              if r < 0 { result = r ; found = true } else { b = r ; s = nx }
            }
          }
          ## a `comptime for i in lo..hi` DECLARES a scalar loop var `i` = ONE word (like a RANGE for), reserved
          ## at its first-handle; then scan the body (emitted once per unroll iteration into these same slots).
          Stmt::CompForRange(rvs, rvl, rlo, rhi, rb, nx) => {
            if stmt_same(Option.Some(sq), target) { result = 0 - (b + 1) ; found = true }
            else {
              if stmt_same(rv_first_handle(fn_head, rvs, rvl, src, a), Option.Some(sq)) { b = b + 1 }
              r := rv_local_scan(rb, fn_head, target, b, src, a, decls)
              if r < 0 { result = r ; found = true } else { b = r ; s = nx }
            }
          }
          ## `loop { }` / `unchecked { }` body scanned like a while body (function-frame locals at the running
          ## offset); `break`/`continue` declare nothing (skip).
          Stmt::Loop(lb, lnx) => {
            r := rv_local_scan(lb, fn_head, target, b, src, a, decls)
            if r < 0 { result = r ; found = true } else { b = r ; s = lnx }
          }
          Stmt::Unchecked(ub, unx) => {
            r := rv_local_scan(ub, fn_head, target, b, src, a, decls)
            if r < 0 { result = r ; found = true } else { b = r ; s = unx }
          }
          ## a `comptime if` folds to ONE branch at emit time; its taken-branch locals live in the fn frame.
          ## Scan BOTH branches (a safe superset — an untaken branch's slots are merely reserved), so whichever
          ## branch the emit selects finds its locals sized. Mirrors the `Stmt::If` scan.
          Stmt::CompIf(cc, th, el, nx) => {
            r := rv_local_scan(th, fn_head, target, b, src, a, decls)
            if r < 0 { result = r ; found = true }
            else {
              r2 := rv_local_scan(el, fn_head, target, r, src, a, decls)
              if r2 < 0 { result = r2 ; found = true } else { b = r2 ; s = nx }
            }
          }
          Stmt::Break(_bv, _bd, bnx) => { s = bnx }
          Stmt::Continue(_cd, cnx) => { s = cnx }
          Stmt::Return(rv, nx) => { s = nx }
          Stmt::ExprStmt(e, nx) => { s = nx }
          Stmt::FieldAssign(bns, bnl, fns, fnl, fv, nx) => { s = nx }
          Stmt::IndexFieldAssign(_ifb, _ifi, _iffs, _iffl, _ifv, ifnx) => { s = ifnx }
          ## index/field-path/deref assigns declare no local but MUST advance (see rv_first_handle).
          Stmt::IndexAssign(ib, ii, iv, nx) => { s = nx }
          Stmt::FieldPathAssign(fpp, fpv, fpnx) => { s = fpnx }
          Stmt::DerefAssign(dpe, dval, dnx) => { s = dnx }
          ## #544 stage 1 — enumerated once #680/#660 made this `match` checked: a new variant is refused here.
          Stmt::CompFor | Stmt::CompMatch | Stmt::AllocWith => { s = Option.None }
        }
      }
      None => { break }
    }
  }
  if found { result } else { b }
}

rv_count_locals := fn(head : Option(ptr(mut Stmt)), src : ptr(u8), a : rt::Arena, decls : ptr(rt::Vec)) -> i64 {
  rv_local_scan(head, head, Option.None, 0, src, a, decls)
}

## Count SLICE ARGUMENTS (an `Expr::Slice` passed as a call arg) in an expr tree — the CALLER materializes
## each into a reserved 2-word `{ptr,len}` agg block. Mirrors aarch64's a64_slarg_count_e; every counted
## site matches an emit-time materialization so reservation >= allocation.
rv_slarg_count_e := fn(e : ptr(Expr)) -> i64 {
  mut c := 0
  match deref(e) {
    Expr::Bin(op, l, r) => { c = rv_slarg_count_e(l) + rv_slarg_count_e(r) }
    Expr::If(cc, t, f) => { c = rv_slarg_count_e(cc) + rv_slarg_count_e(t) + rv_slarg_count_e(f) }
    Expr::Call(cs, cl, n, ah) => { mut g : Option(ptr(mut Arg)) = ah ; loop { match g { Some(gq) => { ga := deref(arg_p(gq)) ; if ex_is_slice(ga.e) { c = c + 1 } ; c = c + rv_slarg_count_e(ga.e) ; g = ga.next }; None => { break } } } }
    Expr::Field(base, fs, fl) => { c = rv_slarg_count_e(base) }
    Expr::Index(base, idx) => { c = rv_slarg_count_e(base) + rv_slarg_count_e(idx) }
    Expr::Unchecked(inner) => { c = rv_slarg_count_e(inner) }
    Expr::StructLit(ss, sl, nf, fh) => { mut g : Option(ptr(mut Arg)) = fh ; loop { match g { Some(gq) => { ga := deref(arg_p(gq)) ; c = c + rv_slarg_count_e(ga.e) ; g = ga.next }; None => { break } } } }
    Expr::ArrayLit(nel, eh) => { mut g : Option(ptr(mut Arg)) = eh ; loop { match g { Some(gq) => { ga := deref(arg_p(gq)) ; c = c +rv_slarg_count_e(ga.e) ; g = ga.next }; None => { break } } } }
    Expr::EnumLit(es, el, vs, vl, np, ph) => { mut g : Option(ptr(mut Arg)) = ph ; loop { match g { Some(gq) => { ga := deref(arg_p(gq)) ; c = c + rv_slarg_count_e(ga.e) ; g = ga.next }; None => { break } } } }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Match | Expr::AddrOf | Expr::Deref | Expr::StrLit
      | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Lambda | Expr::FnRef
      | Expr::Bitcast | Expr::Loop => {}
  }
  c
}
rv_slarg_count := fn(list : Option(ptr(mut Stmt))) -> i64 {
  mut s : Option(ptr(mut Stmt)) = list
  mut c := 0
  loop {
    match s {
      Some(sq) => {
        st := deref(stmt_p(Stmt, sq))
        match st {
          Stmt::Assign(ns, nl, v, nx) => { c = c + rv_slarg_count_e(v) ; s = nx }
          Stmt::Return(rv, nx) => { if unchecked bitcast(usize, rv) != 0 { c = c + rv_slarg_count_e(rv) } ; s = nx }
          Stmt::ExprStmt(e, nx) => { c = c + rv_slarg_count_e(e) ; s = nx }
          Stmt::While(cc, b, nx) => { c = c + rv_slarg_count_e(cc) + rv_slarg_count(b) ; s = nx }
          Stmt::If(cc, th, el, nx) => { c = c + rv_slarg_count_e(cc) + rv_slarg_count(th) + rv_slarg_count(el) ; s = nx }
          Stmt::FieldAssign(bns, bnl, fns, fnl, fv, nx) => { c = c + rv_slarg_count_e(fv) ; s = nx }
          Stmt::IndexFieldAssign(_ifb, _ifi, _iffs, _iffl, ifv, ifnx) => { c = c + rv_slarg_count_e(ifv) ; s = ifnx }
          Stmt::IndexAssign(ib, ii, iv, nx) => { c = c + rv_slarg_count_e(iv) + rv_slarg_count_e(ii) ; s = nx }
          Stmt::FieldPathAssign(fpp, fpv, fpnx) => { c = c + rv_slarg_count_e(fpv) ; s = fpnx }
          Stmt::Match(msc, mah, mnx) => { mut arm : Option(ptr(mut Arm)) = mah ; loop { match arm { Some(armq) => { am := deref(arm_p(armq)) ; c = c + rv_slarg_count(am.body_stmts) ; arm = am.next }; None => { break } } } ; s = mnx }
          Stmt::For(fns, fnl, flo, fhi, fb, nx) => { c = c + rv_slarg_count(fb) ; s = nx }
          Stmt::CompForRange(rvs, rvl, rlo, rhi, rb, nx) => { c = c + rv_slarg_count(rb) ; s = nx }
          Stmt::CompIf(cc, th, el, nx) => { c = c + rv_slarg_count(th) + rv_slarg_count(el) ; s = nx }
          Stmt::Loop(lb, lnx) => { c = c + rv_slarg_count(lb) ; s = lnx }
          Stmt::Unchecked(ub, unx) => { c = c + rv_slarg_count(ub) ; s = unx }
          Stmt::Break(_bv, _bd, bnx) => { s = bnx }
          Stmt::Continue(_cd, cnx) => { s = cnx }
          ## #544 stage 1 — enumerated once #680/#660 made this `match` checked: a new variant is refused here.
          Stmt::DerefAssign | Stmt::CompFor | Stmt::CompMatch | Stmt::AllocWith => { s = Option.None }
        }
      }
      None => { break }
    }
  }
  c
}

## Count the FRAME WORDS needed for anonymous aggregate-VALUE call arguments — a STRUCT LITERAL `S(…)`
## passed directly as a call argument (§8 anonymous-aggregate materialization, piece 1). Such a literal
## has no frame home, so the caller materializes its `struct_words` field words into a reserved RV_AGG
## block and passes the block ADDRESS by reference (emit_rv_aggval_arg). Mirrors rv_slarg_count but sums
## WORDS; tree-wide so reservation ≥ every emit-time allocation (an under-count is a LOUD `ebreak`).
rv_aggval_words_e := fn(e : ptr(Expr), src : ptr(u8), a : rt::Arena, decls : ptr(rt::Vec)) -> i64 {
  mut c := 0
  match deref(e) {
    Expr::Bin(op, l, r) => { c = rv_aggval_words_e(l, src, a, decls) + rv_aggval_words_e(r, src, a, decls) }
    Expr::If(cc, t, f) => { c = rv_aggval_words_e(cc, src, a, decls) + rv_aggval_words_e(t, src, a, decls) + rv_aggval_words_e(f, src, a, decls) }
    Expr::Call(cs, cl, n, ah) => { mut g : Option(ptr(mut Arg)) = ah ; loop { match g { Some(gq) => { ga := deref(arg_p(gq)) ; if expr_is_struct_lit(ga.e) { c = c + i64(struct_words(decls, src, expr_struct_lit_ns(ga.e), expr_struct_lit_nl(ga.e), a)) } ; if expr_is_enum_lit(ga.e) { c = c + 1 + i64(enum_payload_words(decls, src, expr_enum_lit_ns(ga.e), expr_enum_lit_nl(ga.e), a)) } ; crc := rv_call_ret_struct_span(ga.e, decls, src, a) ; if crc.n != 0 { c = c + i64(struct_words(decls, src, crc.s, crc.n, a)) } ; cre := rv_call_ret_enum_span(ga.e, decls, src, a) ; if cre.n != 0 { c = c + 1 + i64(enum_payload_words(decls, src, cre.s, cre.n, a)) } ; srr := rv_call_ret_sret_span(ga.e, decls, src, a) ; if srr.n != 0 { c = c + i64(struct_words(decls, src, srr.s, srr.n, a)) } ; esr := rv_call_ret_enum_sret_span(ga.e, decls, src, a) ; if esr.n != 0 { c = c + 1 + i64(enum_payload_words(decls, src, esr.s, esr.n, a)) } ; c = c + rv_aggval_words_e(ga.e, src, a, decls) ; g = ga.next }; None => { break } } } }
    ## #2028: a SCALAR field read straight off a WIDE (SRET) struct-returning CALL — `mk(k).j` — has no
    ## destination local to point the callee's a0 indirect-result pointer at, so the field arm materializes
    ## the whole result into an RV_AGG block and loads the field from it (emit_rv_expr's Field arm). It
    ## reserves its words HERE, exactly as the wide-call ARGUMENT above does.
    ## #2028: as on aarch64 — the field arm materializes a wide struct call result into an RV_AGG block.
    ## The guard is the FIELD ARM'S OWN, word for word: a shape the arm will not take reserves NOTHING, or
    ## the frame moves and every stack offset in the emitted file moves with it (corpus oracle, byte-for-byte
    ## comparison; `test/ambient_io.al` moved on gate run 47824450057 for exactly this reason).
    Expr::Field(base, fs, fl) => { c = rv_aggval_words_e(base, src, a, decls) ; csrs := rv_call_ret_sret_span(base, decls, src, a) ; cfw := i64(struct_words(decls, src, csrs.s, csrs.n, a)) ; if csrs.n != 0 and cfw > 8 and rv_struct_all_word_scalar(decls, src, csrs.s, csrs.n, a) and rv_field_is_scalar(decls, src, csrs.s, csrs.n, fs, fl, a) and std_struct_is_word_granular(decls, src, csrs.s, csrs.n, a) and field_word_offset(decls, src, csrs.s, csrs.n, fs, fl, a) >= 0 { c = c + cfw } }
    Expr::Index(base, idx) => { c = rv_aggval_words_e(base, src, a, decls) + rv_aggval_words_e(idx, src, a, decls) }
    Expr::Unchecked(inner) => { c = rv_aggval_words_e(inner, src, a, decls) }
    Expr::StructLit(ss, sl, nf, fh) => { mut g : Option(ptr(mut Arg)) = fh ; loop { match g { Some(gq) => { ga := deref(arg_p(gq)) ; c = c + rv_aggval_words_e(ga.e, src, a, decls) ; g = ga.next }; None => { break } } } }
    Expr::ArrayLit(nel, eh) => { mut g : Option(ptr(mut Arg)) = eh ; loop {match g { Some(gq) => { ga := deref(arg_p(gq)) ; c = c + rv_aggval_words_e(ga.e, src, a, decls) ; g = ga.next }; None => { break } } } }
    Expr::EnumLit(es, el, vs, vl, np, ph) => { mut g : Option(ptr(mut Arg)) = ph ; loop { match g { Some(gq) => { ga := deref(arg_p(gq)) ; c = c + rv_aggval_words_e(ga.e, src, a, decls) ; g = ga.next }; None => { break } } } }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Match | Expr::AddrOf | Expr::Deref | Expr::StrLit
      | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Lambda | Expr::FnRef
      | Expr::Bitcast | Expr::Loop => {}
  }
  c
}
rv_aggval_words := fn(list : Option(ptr(mut Stmt)), src : ptr(u8), a : rt::Arena, decls : ptr(rt::Vec)) -> i64 {
  mut s : Option(ptr(mut Stmt)) = list
  mut c := 0
  loop {
    match s {
      Some(sq) => {
        st := deref(stmt_p(Stmt, sq))
        match st {
          Stmt::Assign(ns, nl, v, nx) => { c = c + rv_aggval_words_e(v, src, a, decls) ; s = nx }
          Stmt::Return(rv, nx) => { if unchecked bitcast(usize, rv) != 0 { c = c + rv_aggval_words_e(rv, src, a, decls) } ; s = nx }
          Stmt::ExprStmt(e, nx) => { c = c + rv_aggval_words_e(e, src, a, decls) ; s = nx }
          Stmt::While(cc, b, nx) => { c = c + rv_aggval_words_e(cc, src, a, decls) + rv_aggval_words(b, src, a, decls) ; s = nx }
          Stmt::If(cc, th, el, nx) => { c = c + rv_aggval_words_e(cc, src, a, decls) + rv_aggval_words(th, src, a, decls) + rv_aggval_words(el, src, a, decls) ; s = nx }
          Stmt::FieldAssign(bns, bnl, fns, fnl, fv, nx) => { c = c + rv_aggval_words_e(fv, src, a, decls) ; s = nx }
          Stmt::IndexFieldAssign(_ifb, _ifi, _iffs, _iffl, ifv, ifnx) => { c = c + rv_aggval_words_e(ifv, src, a, decls) ; s = ifnx }
          Stmt::IndexAssign(ib, ii, iv, nx) => { c = c + rv_aggval_words_e(iv, src, a, decls) + rv_aggval_words_e(ii, src, a, decls) ; s = nx }
          Stmt::FieldPathAssign(fpp, fpv, fpnx) => { c = c + rv_aggval_words_e(fpv, src, a, decls) ; s = fpnx }
          Stmt::Match(msc, mah, mnx) => { mut arm : Option(ptr(mut Arm)) = mah ; loop { match arm { Some(armq) => { am := deref(arm_p(armq)) ; c = c + rv_aggval_words(am.body_stmts, src, a, decls) ; arm = am.next }; None => { break } } } ; s = mnx }
          Stmt::For(fns, fnl, flo, fhi, fb, nx) => { c = c + rv_aggval_words(fb, src, a, decls) ; s = nx }
          Stmt::CompForRange(rvs, rvl, rlo, rhi, rb, nx) => { c = c + rv_aggval_words(rb, src, a, decls) ; s = nx }
          Stmt::CompIf(cc, th, el, nx) => { c = c + rv_aggval_words(th, src, a, decls) + rv_aggval_words(el, src, a, decls) ; s = nx }
          Stmt::Loop(lb, lnx) => { c = c + rv_aggval_words(lb, src, a, decls) ; s = lnx }
          Stmt::Unchecked(ub, unx) => { c = c + rv_aggval_words(ub, src, a, decls) ; s = unx }
          Stmt::Break(_bv, _bd, bnx) => { s = bnx }
          Stmt::Continue(_cd, cnx) => { s = cnx }
          ## #544 stage 1 — enumerated once #680/#660 made this `match` checked: a new variant is refused here.
          Stmt::DerefAssign | Stmt::CompFor | Stmt::CompMatch | Stmt::AllocWith => { s = Option.None }
        }
      }
      None => { break }
    }
  }
  c
}

## Count WIDE-SRET calls whose result is deliberately discarded by a statement. Unlike an SRET call used as
## an aggregate argument, a bare `f(…)` has no destination local, so the caller must reserve a temporary block
## and hand its address down. This scanner mirrors emit_rv_sret_discard; without it the temporary allocator can
## run past the frame even though the call itself is otherwise correctly routed.
rv_sret_discard_words_e := fn(e : ptr(Expr), src : ptr(u8), a : rt::Arena, decls : ptr(rt::Vec)) -> i64 {
  mut c := 0
  srs := rv_call_ret_sret_span(e, decls, src, a)
  if srs.n != 0 { c = i64(struct_words(decls, src, srs.s, srs.n, a)) }
  if srs.n == 0 {
    ers := rv_call_ret_enum_sret_span(e, decls, src, a)
    if ers.n != 0 { c = 1 + i64(enum_payload_words(decls, src, ers.s, ers.n, a)) }
  }
  c
}
rv_sret_discard_words := fn(list : Option(ptr(mut Stmt)), src : ptr(u8), a : rt::Arena, decls : ptr(rt::Vec)) -> i64 {
  mut s : Option(ptr(mut Stmt)) = list
  mut c := 0
  loop {
    match s {
      Some(sq) => {
        st := deref(stmt_p(Stmt, sq))
        match st {
          Stmt::Assign(ns, nl, v, nx) => { s = nx }
          Stmt::Return(rv, nx) => { s = nx }
          Stmt::ExprStmt(e, nx) => { c = c + rv_sret_discard_words_e(e, src, a, decls) ; s = nx }
          Stmt::While(cc, b, nx) => { c = c + rv_sret_discard_words(b, src, a, decls) ; s = nx }
          Stmt::If(cc, th, el, nx) => { c = c + rv_sret_discard_words(th, src, a, decls) + rv_sret_discard_words(el, src, a, decls) ; s = nx }
          Stmt::Match(msc, mah, mnx) => { mut arm : Option(ptr(mut Arm)) = mah ; loop { match arm { Some(armq) => { am := deref(arm_p(armq)) ; c = c + rv_sret_discard_words(am.body_stmts, src, a, decls) ; arm = am.next }; None => { break } } } ; s = mnx }
          Stmt::For(fns, fnl, flo, fhi, fb, nx) => { c = c + rv_sret_discard_words(fb, src, a, decls) ; s = nx }
          Stmt::CompForRange(rvs, rvl, rlo, rhi, rb, nx) => { c = c + rv_sret_discard_words(rb, src, a, decls) ; s = nx }
          Stmt::CompIf(cc, th, el, nx) => { c = c + rv_sret_discard_words(th, src, a, decls) + rv_sret_discard_words(el, src, a, decls) ; s = nx }
          Stmt::Loop(lb, lnx) => { c = c + rv_sret_discard_words(lb, src, a, decls) ; s = lnx }
          Stmt::Unchecked(ub, unx) => { c = c + rv_sret_discard_words(ub, src, a, decls) ; s = unx }
          Stmt::FieldAssign(bns, bnl, fns, fnl, fv, nx) => { s = nx }
          Stmt::IndexFieldAssign(_ifb, _ifi, _iffs, _iffl, ifv, ifnx) => { s = ifnx }
          Stmt::IndexAssign(ib, ii, iv, nx) => { s = nx }
          Stmt::FieldPathAssign(fpp, fpv, fpnx) => { s = fpnx }
          Stmt::DerefAssign(dpe, dval, dnx) => { s = dnx }
          Stmt::Break(_bv, _bd, bnx) => { s = bnx }
          Stmt::Continue(_cd, cnx) => { s = cnx }
          ## #544 stage 1 — enumerated once #680/#660 made this `match` checked: a new variant is refused here.
          Stmt::CompFor | Stmt::CompMatch | Stmt::AllocWith => { s = Option.None }
        }
      }
      None => { break }
    }
  }
  c
}

## The largest {disc, payload…} word count over this fn's ENUM PARAMS. An enum param is passed BY
## REFERENCE, and a `match <enum param>` first MATERIALIZES its words into the RV_MTMP frame temp (the
## `paramok` arms of both the value-Match and the statement-Match paths) before dispatching. The scanner
## below (rv_match_tmp_words) only ever visits Stmt::Match, so a `match <enum param>` in the TRAILING
## VALUE position reserved NOTHING and the materialization wrote PAST the frame top into the CALLER's
## frame — for a WIDE enum that clobbers the caller's saved s0/ra AND the source block: a RAW SIGSEGV,
## not a clean trap. Measuring from the PARAM LIST covers every match site, statement or value.
## 0 for a fn with no enum param, so every other frame stays byte-identical.
rv_param_enum_tmp_words := fn(params_head : Option(ptr(mut Param)), src : ptr(u8), decls : ptr(rt::Vec), a : rt::Arena) -> i64 {
  mut p := params_head
  mut mx := 0
  loop {
    match p {
      Some(pq) => {
        pm := deref(param_p(pq))
        mut ets := pm.ts
        mut etl := pm.tl
        if RV_SUB_GPL != 0 {
          if streq(src, pm.ts, pm.tl, RV_SUB_GPS, RV_SUB_GPL) { ets = RV_SUB_ITS ; etl = RV_SUB_ITL }
        }
        if etl != 0 {
          if enum_decl_of(decls, src, ets, etl) >= 0 {
            w := 1 + i64(enum_payload_words(decls, src, ets, etl, a))
            if w > mx { mx = w }
          }
        }
        p = pm.next
      }
      None => { break }
    }
  }
  mx
}

## The largest enum-element word count over all `match s[i]` on an enum `Slice(E)` PARAM (tree-wide) —
## the match-over-index temp region size. Uses RV_PARAMS/RV_DECLS.
rv_match_tmp_words := fn(list : Option(ptr(mut Stmt)), src : ptr(u8), a : rt::Arena) -> i64 {
  mut s : Option(ptr(mut Stmt)) = list
  mut mx := 0
  loop {
    match s {
      Some(sq) => {
        st := deref(stmt_p(Stmt, sq))
        match st {
          Stmt::Match(msc, mah, mnx) => {
            w := rv_match_index_enum_words(msc, src, a)
            if w > mx { mx = w }
            mut arm : Option(ptr(mut Arm)) = mah
            loop { match arm { Some(armq) => { am := deref(arm_p(armq)) ; bw := rv_match_tmp_words(am.body_stmts, src, a) ; if bw > mx { mx = bw } ; arm = am.next }; None => { break } } }
            s = mnx
          }
          Stmt::While(cc, b, nx) => { bw := rv_match_tmp_words(b, src, a) ; if bw > mx { mx = bw } ; s = nx }
          Stmt::If(cc, th, el, nx) => { bw := rv_match_tmp_words(th, src, a) ; if bw > mx { mx = bw } ; bw2 := rv_match_tmp_words(el, src, a) ; if bw2 > mx { mx = bw2 } ; s = nx }
          Stmt::For(fns, fnl, flo, fhi, fb, nx) => { bw := rv_match_tmp_words(fb, src, a) ; if bw > mx { mx = bw } ; s = nx }
          Stmt::CompForRange(rvs, rvl, rlo, rhi, rb, nx) => { bw := rv_match_tmp_words(rb, src, a) ; if bw > mx { mx = bw } ; s = nx }
          Stmt::CompIf(cc, th, el, nx) => { bt := rv_match_tmp_words(th, src, a) ; if bt > mx { mx = bt } ; be := rv_match_tmp_words(el, src, a) ; if be > mx { mx = be } ; s = nx }
          Stmt::Loop(lb, lnx) => { bw := rv_match_tmp_words(lb, src, a) ; if bw > mx { mx = bw } ; s = lnx }
          Stmt::Unchecked(ub, unx) => { bw := rv_match_tmp_words(ub, src, a) ; if bw > mx { mx = bw } ; s = unx }
          Stmt::Break(_bv, _bd, bnx) => { s = bnx }
          Stmt::Continue(_cd, cnx) => { s = cnx }
          Stmt::Assign(ns, nl, v, nx) => { s = nx }
          Stmt::Return(rv, nx) => { s = nx }
          Stmt::ExprStmt(e, nx) => { s = nx }
          Stmt::FieldAssign(bns, bnl, fns, fnl, fv, nx) => { s = nx }
          Stmt::IndexFieldAssign(_ifb, _ifi, _iffs, _iffl, _ifv, ifnx) => { s = ifnx }
          Stmt::DerefAssign(_dpe, _dval, dnx) => { s = dnx }
          Stmt::IndexAssign(ib, ii, iv, nx) => { s = nx }
          Stmt::FieldPathAssign(fpp, fpv, fpnx) => { s = fpnx }
          ## #544 stage 1 — enumerated once #680/#660 made this `match` checked: a new variant is refused here.
          Stmt::CompFor | Stmt::CompMatch | Stmt::AllocWith => { s = Option.None }
        }
      }
      None => { break }
    }
  }
  mx
}
rv_match_index_enum_words := fn(scrut : ptr(Expr), src : ptr(u8), a : rt::Arena) -> i64 {
  mut r := 0
  if ex_is_index(scrut) {
    ib := ex_index_base(scrut)
    es := rv_slice_param_enum_span(rv_params(), src, ex_var_ns(ib), ex_var_nl(ib), rv_decls())
    if es.n != 0 { r = rv_slice_param_agg_stride(rv_params(), src, ex_var_ns(ib), ex_var_nl(ib), a, rv_decls()) }
  }
  ## a `match <enum PARAM>` (piece 3) materializes the by-reference block into the temp before matching.
  pel := rv_param_enum_nl(rv_params(), src, ex_var_ns(scrut), ex_var_nl(scrut), rv_decls())
  if pel != 0 { pw := 1 + i64(enum_payload_words(rv_decls(), src, rv_param_enum_ns(rv_params(), src, ex_var_ns(scrut), ex_var_nl(scrut), rv_decls()), pel, a)) ; if pw > r { r = pw } }
  r
}

rv_local_off := fn(head : Option(ptr(mut Stmt)), src : ptr(u8), ns : usize, nl : usize, pcount : i64, a : rt::Arena, decls : ptr(rt::Vec)) -> i64 {
  target := rv_first_handle(head, ns, nl, src, a)
  r := rv_local_scan(head, head, target, pcount, src, a, decls)
  mut off := 0 - 1
  if r < 0 { off = 16 + ((0 - r) - 1) * 8 }
  off
}

## #1330 — the frame offset of the hidden index word the local scan reserved for the iterable `For`
## statement `fq`: right after the loop var's words when the var's first handle is this loop, else the
## one word the scan gives the loop itself (`rv_local_scan`). -1 when the scan does not reach `fq`.
rv_for_index_off := fn(head : Option(ptr(mut Stmt)), fq : ptr(mut Stmt), src : ptr(u8), fns : usize, fnl : usize, stride : i64, pcount : i64, a : rt::Arena, decls : ptr(rt::Vec)) -> i64 {
  r := rv_local_scan(head, head, Option.Some(fq), pcount, src, a, decls)
  if r >= 0 { return 0 - 1 }
  mut k : i64 = (0 - r) - 1
  if stmt_same(rv_first_handle(head, fns, fnl, src, a), Option.Some(fq)) { k = k + stride }
  16 + k * 8
}

rv_callee_defined := fn(decls : ptr(rt::Vec), src : ptr(u8), cs : usize, cl : usize, a : rt::Arena) -> bool {
  cnt := rt::vec_len(deref(decls))
  mut i : usize = 0
  mut ok := false
  while i < cnt {
    d := deref(decl_get(decls, i))
    if d.is_fn and streq(src, d.name_start, d.name_len, cs, cl) { ok = true }
    i += 1
  }
  ok
}




## The mutability bit of `<f>.mutable` for the ACTIVE comptime field descriptor (Comptime §5.1). Field
## mutability is a source-level marker, so recover it from the current field name exactly as x86 does.
## -1 means this is not an active mutable query; the ordinary field path then remains fail-loud.
rv_cf_mutable_value := fn(e : ptr(Expr), src : ptr(u8)) -> i64 {
  if RV_CF_VAR_L == 0 { return 0 - 1 }
  match deref(e) {
    Expr::Field(base, fs, fl) => {
      if str_at((src + fs), fl) != "mutable" { return 0 - 1 }
      vn_s := ex_var_ns(base)
      vn_l := ex_var_nl(base)
      if vn_l == 0 or not streq(src, vn_s, vn_l, RV_CF_VAR_S, RV_CF_VAR_L) { return 0 - 1 }
      if ast::local_is_mut(src, RV_CF_FLD_S) { return 1 }
      return 0
    }
    ## `return 0 - 1` again, 23 copies — see the `rv_cf_offset_value` note above.
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call
      | Expr::StructLit | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit
      | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked
      | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => { return 0 - 1 }
  }
}

## The comptime-for range-bound FOLD is shared: `lower_layout::comp_range_bound` (#1054). This wrapper
## supplies the one piece of state that is genuinely this emitter's — its active generic substitution
## table, which `typeinfo_arg_span` (lower_ctx.al:463) takes as ordinary scalar arguments. The decision
## of WHAT the bound is lives once; only WHERE the substitutions are recorded differs per backend.
rv_comp_range_bound := fn(e : ptr(Expr), decls : ptr(rt::Vec), src : ptr(u8)) -> Option(i64) {
  lower_layout::comp_range_bound(e, decls, src, RV_SUB_GPS, RV_SUB_GPL, RV_SUB_ITS, RV_SUB_ITL, RV_SUB_GPS2, RV_SUB_GPL2, RV_SUB_ITS2, RV_SUB_ITL2, RV_SUB_GPS3, RV_SUB_GPL3, RV_SUB_ITS3, RV_SUB_ITL3)
}

## The i-th arg expr of an arg list (0-based), null Expr ptr if absent — for `asm(…)` `{i}` substitution.
rv_arg_at := fn(head : Option(ptr(mut Arg)), i : usize, a : rt::Arena) -> ptr(Expr) {
  mut g : Option(ptr(mut Arg)) = head
  mut k : usize = 0
  mut res : usize = 0
  loop { match g { Some(gq) => { ga := deref(arg_p(gq)) ; if k == i { res = unchecked bitcast(usize, ga.e) } ; k = k + 1 ; g = ga.next }; None => { break } } }
  unchecked bitcast(ptr(Expr), res)
}

rv_is_global := fn(decls : ptr(rt::Vec), src : ptr(u8), ns : usize, nl : usize, a : rt::Arena) -> bool {
  cnt := rt::vec_len(deref(decls))
  mut i : usize = 0
  mut found := false
  while i < cnt {
    d := deref(decl_get(decls, i))
    ## a scalar (Num/Bool) OR a float (FloatLit) module global — both live in `.data`, read/written via label.
    if d.is_fn == false and d.kind == 0 and d.arity == 0 and streq(src, d.name_start, d.name_len, ns, nl) { if ex_value_is_scalar(d.value) { found = true } ; if expr_is_float_lit(d.value) { found = true } }
    i += 1
  }
  found
}

## --- GLOBAL AGGREGATES (struct/array/enum module globals): `.data` layout + field-chain access. ---
## Mirrors aarch64.al: an aggregate global is laid in `.data` as ascending 8-byte cells (nested structs
## flattened inline, like the x86 lower), addressed by its plain source-name label; a field chain rooted
## at it reads/writes at LABEL + cumulative-word-offset*8 (scalar leaf only).
rv_value_is_agg := fn(v : ptr(Expr)) -> bool { expr_is_struct_lit(v) or expr_is_enum_lit(v) or ex_is_array_lit(v) }

rv_global_value := fn(decls : ptr(rt::Vec), src : ptr(u8), ns : usize, nl : usize) -> ptr(Expr) {
  cnt := rt::vec_len(deref(decls))
  mut res : usize = 0
  mut i : usize = 0
  while i < cnt {
    d := deref(decl_get(decls, i))
    if d.is_fn == false and d.kind == 0 and d.arity == 0 and streq(src, d.name_start, d.name_len, ns, nl) { res = unchecked bitcast(usize, d.value) }
    i += 1
  }
  unchecked bitcast(ptr(Expr), res)
}

## Emit the `.data` cells of an aggregate global INITIALIZER recursively (mirrors lower::emit_global_data_cells):
## a struct-lit emits its field args in order (nested struct flattens); an array-lit its elements; an enum-lit
## `[disc, payload…, pad]` to `1+enum_inst_words`; a float `.double`; anything else `.quad` of its int value.
emit_rv_global_cells := fn(e : ptr(Expr), in out sb : rt::StrBuf, decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena) {
  if expr_is_struct_lit(e) {
    mut g : Option(ptr(mut Arg)) = ex_struct_lit_args(e)
    loop { match g { Some(gq) => { ga := deref(arg_p(gq)) ; emit_rv_global_cells(ga.e, sb, decls, src, a) ; g = ga.next }; None => { break } } }
  } else if ex_is_array_lit(e) {
    mut ag : Option(ptr(mut Arg)) = ex_array_lit_ehead(e)
    loop { match ag { Some(agq) => { aga := deref(arg_p(agq)) ; emit_rv_global_cells(aga.e, sb, decls, src, a) ; ag = aga.next }; None => { break } } }
  } else if expr_is_enum_lit(e) {
    push_str(sb, "  .quad ") ; push_int(sb, variant_index(decls, src, expr_enum_lit_ns(e), expr_enum_lit_nl(e), expr_enum_variant_ns(e), expr_enum_variant_nl(e), a)) ; push_str(sb, "\n")
    mut np := 0
    mut eg : Option(ptr(mut Arg)) = ex_enum_lit_args(e)
    loop { match eg { Some(egq) => { ega := deref(arg_p(egq)) ; push_str(sb, "  .quad ") ; push_int(sb, ex_value_init(ega.e, decls, src)) ; push_str(sb, "\n") ; np += 1 ; eg = ega.next }; None => { break } } }
    emxw := i64(enum_inst_words(decls, src, expr_enum_lit_ns(e), expr_enum_lit_nl(e), a))
    mut padk := np
    while padk < emxw { push_str(sb, "  .quad 0\n") ; padk += 1 }
  } else if expr_is_float_lit(e) {
    push_str(sb, "  .double ") ; push_str(sb, str_at((src + expr_float_lit_ns(e)), expr_float_lit_nl(e))) ; push_str(sb, "\n")
  } else {
    push_str(sb, "  .quad ") ; push_int(sb, ex_value_init(e, decls, src)) ; push_str(sb, "\n")
  }
}

## STRUCT-type name span of the place expr `e` (a field chain rooted at a struct GLOBAL), else {0,0}.
rv_gchain_type := fn(e : ptr(Expr), decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena) -> CSpan {
  mut r := CSpan(s = 0, n = 0)
  match deref(e) {
    Expr::Var(s, n) => {
      gv := rv_global_value(decls, src, s, n)
      if unchecked bitcast(usize, gv) != 0 { if expr_is_struct_lit(gv) { r = CSpan(s = expr_struct_lit_ns(gv), n = expr_struct_lit_nl(gv)) } }
    }
    Expr::Field(base, fs, fl) => {
      bt := rv_gchain_type(base, decls, src, a)
      if bt.n != 0 { if struct_decl_of(decls, src, bt.s, bt.n) >= 0 { r = field_type_span(decls, src, bt.s, bt.n, fs, fl, a) } }
    }
    Expr::Num | Expr::BoolLit | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit
      | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index
      | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda
      | Expr::FnRef | Expr::Bitcast | Expr::Loop => {}
  }
  r
}

## Cumulative WORD offset of the place `e` within its root struct global's `.data`, or -1 if not a chain.
rv_gchain_woff := fn(e : ptr(Expr), decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena) -> i64 {
  mut r := 0 - 1
  match deref(e) {
    Expr::Var(s, n) => {
      gv := rv_global_value(decls, src, s, n)
      if unchecked bitcast(usize, gv) != 0 { if expr_is_struct_lit(gv) { r = 0 } }
    }
    Expr::Field(base, fs, fl) => {
      boff := rv_gchain_woff(base, decls, src, a)
      bt := rv_gchain_type(base, decls, src, a)
      if boff >= 0 and bt.n != 0 { if struct_decl_of(decls, src, bt.s, bt.n) >= 0 {
        fwo := field_word_offset(decls, src, bt.s, bt.n, fs, fl, a)
        if fwo >= 0 { r = boff + fwo }
      } }
    }
    Expr::Num | Expr::BoolLit | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit
      | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index
      | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda
      | Expr::FnRef | Expr::Bitcast | Expr::Loop => {}
  }
  r
}

## Root VAR name span of a field chain (`STATE.a.b` → STATE), descending through `Field` bases.
rv_gchain_root := fn(e : ptr(Expr)) -> CSpan {
  mut r := CSpan(s = 0, n = 0)
  match deref(e) {
    Expr::Var(s, n) => { r = CSpan(s = s, n = n) }
    Expr::Field(base, fs, fl) => { r = rv_gchain_root(base) }
    Expr::Num | Expr::BoolLit | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit
      | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index
      | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda
      | Expr::FnRef | Expr::Bitcast | Expr::Loop => {}
  }
  r
}

## The struct-type span of a nested field chain rooted at a struct LOCAL (`c.b.a` → the type of a),
## or 0/0. Recursive: a root Var → its local struct type; `base.f` → the field-type of base's struct.
rv_lchain_type := fn(e : ptr(Expr), body_head : Option(ptr(mut Stmt)), src : ptr(u8), a : rt::Arena, decls : ptr(rt::Vec)) -> CSpan {
  mut r := CSpan(s = 0, n = 0)
  match deref(e) {
    Expr::Var(s, n) => {
      lsn := rv_local_struct_nl(body_head, src, s, n, a)
      if lsn != 0 { r = CSpan(s = rv_local_struct_ns(body_head, src, s, n, a), n = lsn) }
    }
    Expr::Field(base, fs, fl) => {
      bt := rv_lchain_type(base, body_head, src, a, decls)
      if bt.n != 0 { if struct_decl_of(decls, src, bt.s, bt.n) >= 0 { r = field_type_span(decls, src, bt.s, bt.n, fs, fl, a) } }
    }
    Expr::Num | Expr::BoolLit | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit
      | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index
      | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda
      | Expr::FnRef | Expr::Bitcast | Expr::Loop => {}
  }
  r
}
## The cumulative WORD offset of the place `e` within its ROOT struct local's frame slots, or -1. A root
## Var → 0; `base.f` → base-off + field_word_offset (nested structs flattened inline, down-growing).
rv_lchain_woff := fn(e : ptr(Expr), body_head : Option(ptr(mut Stmt)), src : ptr(u8), a : rt::Arena, decls : ptr(rt::Vec)) -> i64 {
  mut r := 0 - 1
  match deref(e) {
    Expr::Var(s, n) => {
      if rv_local_struct_nl(body_head, src, s, n, a) != 0 { r = 0 }
    }
    Expr::Field(base, fs, fl) => {
      boff := rv_lchain_woff(base, body_head, src, a, decls)
      bt := rv_lchain_type(base, body_head, src, a, decls)
      if boff >= 0 and bt.n != 0 { if struct_decl_of(decls, src, bt.s, bt.n) >= 0 {
        fwo := field_word_offset(decls, src, bt.s, bt.n, fs, fl, a)
        if fwo >= 0 { r = boff + fwo }
      } }
    }
    Expr::Num | Expr::BoolLit | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit
      | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index
      | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda
      | Expr::FnRef | Expr::Bitcast | Expr::Loop => {}
  }
  r
}

## Is the module GLOBAL named `[ns,nl]` an ARRAY global (kind-0 arity-0 with an array-literal init)?
rv_is_array_global := fn(decls : ptr(rt::Vec), src : ptr(u8), ns : usize, nl : usize) -> bool {
  gv := rv_global_value(decls, src, ns, nl)
  if unchecked bitcast(usize, gv) == 0 { return false }
  ex_is_array_lit(gv)
}

## The element STRUCT span (ns,nl) of an ARRAY GLOBAL `[ns,nl]` — its initializer ArrayLit's FIRST
## element StructLit name — or {0,0}. The `.data` twin of `rv_arr_elem_struct_span` (which resolves a
## LOCAL array-lit through the fn body). Used to type `ARR[i]` element access on a struct array global.
rv_garr_elem_struct_span := fn(decls : ptr(rt::Vec), src : ptr(u8), ns : usize, nl : usize) -> CSpan {
  mut r := CSpan(s = 0, n = 0)
  gv := rv_global_value(decls, src, ns, nl)
  if unchecked bitcast(usize, gv) == 0 { return r }
  if not ex_is_array_lit(gv) { return r }
  eh := ex_array_lit_ehead(gv)
  match eh {
    Some(ehq) => {
      ga0 := deref(arg_p(ehq))
      ge0 := ga0.e
      if expr_is_struct_lit(ge0) { r = CSpan(s = expr_struct_lit_ns(ge0), n = expr_struct_lit_nl(ge0)) }
    }
    None => {}
  }
  r
}

## True when the ARRAY-LIT `v` is HOMOGENEOUS in one named STRUCT — EVERY element is a StructLit of the
## SAME type. A TUPLE literal `(Pt(…), 12)` parses as an ArrayLit too (tuples reuse the aggregate
## surface), but its components have DIFFERENT widths, so a first-element stride would mis-address every
## component after the first — `t.1` would read the struct component's word 1. Element access below
## fires ONLY on a homogeneous struct array; a tuple keeps falling through to the fail-loud `ebreak`.
rv_alit_homog_slit := fn(v : ptr(Expr), src : ptr(u8)) -> bool {
  if unchecked bitcast(usize, v) == 0 { return false }
  if not ex_is_array_lit(v) { return false }
  eh := ex_array_lit_ehead(v)
  if not arg_any(eh) { return false }
  h0 := deref(arg_at(eh, "argument list ended early"))
  e0 := h0.e
  if not expr_is_struct_lit(e0) { return false }
  hs := expr_struct_lit_ns(e0)
  hn := expr_struct_lit_nl(e0)
  mut g : Option(ptr(mut Arg)) = eh
  mut ok := true
  loop {
    match g {
      Some(gq) => {
        ga := deref(arg_p(gq))
        if not expr_is_struct_lit(ga.e) { ok = false }
        if expr_is_struct_lit(ga.e) {
          if not streq(src, expr_struct_lit_ns(ga.e), expr_struct_lit_nl(ga.e), hs, hn) { ok = false }
        }
        g = ga.next
      }
      None => { break }
    }
  }
  ok
}

## AGGREGATE ARRAY ELEMENT (§8.3): the element STRUCT span of the array named `[ns,nl]` when it is a
## fixed array whose elements are a SCALAR-ONLY struct — either a LOCAL `arr := [S(..), …]` (resolved
## through RV_BODY) or an array GLOBAL — else {0,0}. ONE place decides the shape so frame SIZING
## (`rv_val_words`), local TYPING (`rv_local_struct_ns`/`_nl`) and the three emit paths (field read,
## whole-element copy, whole-element write) can never disagree — a disagreement here would size a
## destination for one word and copy `stride` words over the next local (a silent corruption).
## Non-scalar (nested-aggregate) element structs stay OUT: their field offsets need the flattened
## layout the element paths do not compute, so they keep falling through to the fail-loud `ebreak`.
rv_arrname_elem_struct_span := fn(src : ptr(u8), ns : usize, nl : usize, a : rt::Arena, decls : ptr(rt::Vec)) -> CSpan {
  mut r := CSpan(s = 0, n = 0)
  if nl == 0 { return r }
  if stmt_any(RV_BODY) {
    if rv_alit_homog_slit(lower_layout::local_rhs(rv_body(), src, ns, nl, a), src) { r = rv_arr_elem_struct_span(rv_body(), src, ns, nl, a) }
    ## `mut xs : [E; N]` — the DECLARED (uninitialized) form has no array literal to read the element
    ## struct off, so take it from the annotation. A type form can never be a tuple, so the
    ## `rv_alit_homog_slit` heterogeneity guard has nothing to do here.
    if r.n == 0 {
      ats := rv_local_arrty_span(rv_body(), src, ns, nl, a)
      if ats.n != 0 { r = lower_ctx::arrty_elem(src, ats.s, ats.n) }
    }
  }
  if r.n == 0 {
    if rv_alit_homog_slit(rv_global_value(decls, src, ns, nl), src) { r = rv_garr_elem_struct_span(decls, src, ns, nl) }
  }
  if r.n != 0 {
    if struct_decl_of(decls, src, r.s, r.n) < 0 { r = CSpan(s = 0, n = 0) }
  }
  ## PLAIN (arity-0) struct elements only: a generic / comptime-value type-fn element would PANIC in
  ## `struct_words`. A NESTED-AGGREGATE element struct is now IN (it was excluded by an all-scalar gate):
  ## its whole-element copies/writes are width-correct word copies, and the two SCALAR-LEAF paths
  ## (`xs[i].f` read, `xs[i].f = e` write) each gate on THAT FIELD being scalar, so an aggregate field
  ## never silently reads/writes its word 0 — it routes to the deep-place composition or stays fail-loud.
  if r.n != 0 {
    if not struct_plain(decls, src, r.s, r.n) { r = CSpan(s = 0, n = 0) }
  }
  r
}

## The same, keyed on an INDEX expression `xs[i]` (its base must be a bare Var naming the array).
rv_index_elem_struct_span := fn(v : ptr(Expr), src : ptr(u8), a : rt::Arena, decls : ptr(rt::Vec)) -> CSpan {
  mut r := CSpan(s = 0, n = 0)
  if not ex_is_index(v) { return r }
  bx := ex_index_base(v)
  r = rv_arrname_elem_struct_span(src, ex_var_ns(bx), ex_var_nl(bx), a, decls)
  r
}

## --- TYPED-DECLARATION (annotation) SOURCE-SCAN: `mut xs : [Cell; 3]` (Types §9.4) ---
## The parser keeps the `Stmt.Assign` shape for an explicitly uninitialized `name : T` and plants a
## `Num(0)` SENTINEL value (so no bootstrap-sensitive AST field is added), which leaves the element TYPE
## and COUNT recorded ONLY in the source. These scans recover them — the same source-scan technique
## `ann_scan_signed` uses for `iN` signedness — so the frame can SIZE such an array and the element
## paths can TYPE it. Without them a `mut xs : [S; N]` reserved ONE word and every access was fail-loud.




## Runtime ARRAY-ELEMENT STRIDE in BYTES. Reservation remains word-denominated; only byte-tier
## elements use their exact Types §6.4 stride here.
rv_arr_elem_stride_bytes := fn(src : ptr(u8), ts : usize, tl : usize, a : rt::Arena, decls : ptr(rt::Vec)) -> i64 {
  if std_array_elem_byte_tier(decls, src, ts, tl, a) { return i64(layout_elem_stride_bytes(decls, src, ts, tl, a)) }
  i64(lower_ctx::tyname_words(src, ts, tl, a, decls)) * 8
}

## The static element COUNT of a declaration `name : [E; N]` whose value is NOT an array literal (the
## explicitly uninitialized form), else 0 — so an INITIALIZED `xs : [E;N] = [..]` keeps every existing
## ArrayLit-driven answer byte-identical.
rv_ann_arr_nel := fn(src : ptr(u8), ns : usize, nl : usize, v : ptr(Expr)) -> i64 {
  if ex_is_array_lit(v) { return 0 }
  an := ann_span(src, ns, nl)
  if an.n == 0 { return 0 }
  arrty_nel(src, an.s, an.n)
}

## The declared ELEMENT type span of the same, else {0,0}.
rv_ann_arr_elem := fn(src : ptr(u8), ns : usize, nl : usize, v : ptr(Expr)) -> CSpan {
  mut r := CSpan(s = 0, n = 0)
  if ex_is_array_lit(v) { return r }
  an := ann_span(src, ns, nl)
  if an.n != 0 { r = lower_ctx::arrty_elem(src, an.s, an.n) }
  r
}

## The frame WORDS of a declaration `name : [E; N]` with no array-literal initializer, else 0. Gated on
## the annotation being the FIXED-ARRAY form so nothing else (a struct / generic / scalar annotation)
## changes its `rv_val_words` sizing — those keep resolving from the value exactly as before.
rv_ann_arr_words := fn(src : ptr(u8), ns : usize, nl : usize, v : ptr(Expr), a : rt::Arena, decls : ptr(rt::Vec)) -> i64 {
  if ex_is_array_lit(v) { return 0 }
  an := ann_span(src, ns, nl)
  if an.n == 0 { return 0 }
  if arrty_semi(src, an.s, an.n) == 0 { return 0 }
  lower_ctx::tyname_words(src, an.s, an.n, a, decls)
}

## The `: T` annotation at the DECLARATION SITE of the LOCAL `[ns,nl]` (an `Expr::Var` carries the span
## of its USE, not of the binding), or {0,0}. Same scan shape as `rv_is_array_local` — every Stmt kind
## is walked past, so a local declared after any statement is still found.
rv_local_ann_span := fn(head : Option(ptr(mut Stmt)), src : ptr(u8), ns : usize, nl : usize, a : rt::Arena) -> CSpan {
  mut r := CSpan(s = 0, n = 0)
  d : Option(ptr(mut Stmt)) = lower_layout::local_decl_assign(head, src, ns, nl)
  match d {
    Some(dq) => {
      st := deref(stmt_p(Stmt, dq))
      match st {
        Stmt::Assign(ans, anl, v, nx) => { r = ann_span(src, ans, anl) }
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

## The DECLARED fixed-array type span of the local `[ns,nl]` (`mut xs : [Cell; 3]` → `[Cell; 3]`), or
## {0,0}. This is the only place a LOCAL's array TYPE (rather than its literal) is recovered.
rv_local_arrty_span := fn(head : Option(ptr(mut Stmt)), src : ptr(u8), ns : usize, nl : usize, a : rt::Arena) -> CSpan {
  mut r := CSpan(s = 0, n = 0)
  an := rv_local_ann_span(head, src, ns, nl, a)
  if an.n == 0 { return r }
  if arrty_semi(src, an.s, an.n) != 0 { r = an }
  r
}

## --- DEEP AGGREGATE PLACES (Types §9.4): an ADDRESS composed from a frame-local root + N hops ---
## `xs[i].b.c.cx`, `xs[i].arr[j]`, `b.cells[i].m` — an arbitrary chain of FIELD and INDEX hops rooted at
## a struct or fixed-array LOCAL. The one-hop element paths address `element base + field offset` with a
## CLOSED formula; anything deeper (a second field hop, or an index into an inline `[T; N]` FIELD) has no
## such formula, so every such access was fail-loud. These resolvers COMPOSE it instead:
##   rv_place_ty        — the TYPE span AT each hop, so the next hop's field offset / element stride is known
##   rv_place_ok        — every hop resolvable and the root a real frame slot (else keep the `ebreak`)
##   emit_rv_place_addr — the address itself into a0: a FIELD hop adds `woff*8`; an INDEX hop pushes the
##                        base, evaluates the index (which clobbers every scratch register), scales it by
##                        the element words and adds the popped base back
## The LEAF load/store is a SINGLE word, gated on the leaf type being SCALAR — an aggregate leaf stays
## fail-loud. Mirrors lower.al's resolve_idx_field_place / arr_field_elem composition. FRAME-LOCAL roots
## only (a param / bind / global root is rejected): those keep their existing shallow paths, and a deep
## chain over one still traps rather than guessing an addressing mode.

## The TYPE span of the place `e` — a struct name, a `[E; N]` array-type span, or a scalar type name.
## A root Var takes its LOCAL's struct type, else its DECLARED fixed-array type; a Field hop takes the
## field's type within its (plain struct) base; an Index hop takes its base array type's element.
rv_place_ty := fn(e : ptr(Expr), body_head : Option(ptr(mut Stmt)), src : ptr(u8), a : rt::Arena, decls : ptr(rt::Vec)) -> CSpan {
  ## ONE `mut` accumulator + a bare `return r`, never `return <nested-call>` for a struct result: that
  ## shape is the lean lower's documented mis-lower. Same reason the flags below are separate `mut` bools.
  mut r := CSpan(s = 0, n = 0)
  if unchecked bitcast(usize, e) == 0 { return r }
  if ex_is_field(e) {
    bt := rv_place_ty(expr_field_base(e), body_head, src, a, decls)
    mut fok := false
    if bt.n != 0 {
      if struct_decl_of(decls, src, bt.s, bt.n) >= 0 {
        if struct_plain(decls, src, bt.s, bt.n) { fok = true }
      }
    }
    if fok { r = field_type_span(decls, src, bt.s, bt.n, expr_field_name_s(e), expr_field_name_l(e), a) }
    return r
  }
  if ex_is_index(e) {
    bt := rv_place_ty(ex_index_base(e), body_head, src, a, decls)
    if bt.n != 0 { r = lower_ctx::arrty_elem(src, bt.s, bt.n) }
    return r
  }
  vns := ex_var_ns(e)
  vnl := ex_var_nl(e)
  if vnl == 0 { return r }
  lsn := rv_local_struct_nl(body_head, src, vns, vnl, a)
  if lsn != 0 { r = CSpan(s = rv_local_struct_ns(body_head, src, vns, vnl, a), n = lsn) }
  if lsn == 0 { r = rv_local_arrty_span(body_head, src, vns, vnl, a) }
  r
}

## Can `base[…]` be addressed as an aggregate/array element? (`base` resolvable, its type a `[E; N]`
## form, and E's word width known.) The INDEX-hop half of rv_place_ok, split out so the statement
## forms — which carry the base and the index as SEPARATE fields, with no `Expr::Index` node to pass —
## can ask the same question.
rv_place_idx_ok := fn(base : ptr(Expr), body_head : Option(ptr(mut Stmt)), src : ptr(u8), params_head : Option(ptr(mut Param)), pcount : i64, a : rt::Arena, decls : ptr(rt::Vec)) -> bool {
  mut r := false
  if not rv_place_ok(base, body_head, src, params_head, pcount, a, decls) { return r }
  bt := rv_place_ty(base, body_head, src, a, decls)
  if bt.n == 0 { return r }
  if arrty_semi(src, bt.s, bt.n) == 0 { return r }
  et := lower_ctx::arrty_elem(src, bt.s, bt.n)
  if et.n == 0 { return r }
  if rv_arr_elem_stride_bytes(src, et.s, et.n, a, decls) > 0 { r = true }
  r
}

## The ELEMENT type span of `base[…]`, else {0,0} — the statement-form twin of rv_place_ty's Index hop.
rv_place_idx_ty := fn(base : ptr(Expr), body_head : Option(ptr(mut Stmt)), src : ptr(u8), a : rt::Arena, decls : ptr(rt::Vec)) -> CSpan {
  mut r := CSpan(s = 0, n = 0)
  bt := rv_place_ty(base, body_head, src, a, decls)
  if bt.n != 0 { r = lower_ctx::arrty_elem(src, bt.s, bt.n) }
  r
}

## Is EVERY hop of the place `e` resolvable, with a frame-LOCAL root? A param / match-binding / global
## root is rejected (their storage is by-reference or label-based, addressed by the existing paths).
rv_place_ok := fn(e : ptr(Expr), body_head : Option(ptr(mut Stmt)), src : ptr(u8), params_head : Option(ptr(mut Param)), pcount : i64, a : rt::Arena, decls : ptr(rt::Vec)) -> bool {
  mut r := false
  if unchecked bitcast(usize, e) == 0 { return r }
  if ex_is_field(e) {
    fbase := expr_field_base(e)
    if not rv_place_ok(fbase, body_head, src, params_head, pcount, a, decls) { return r }
    bt := rv_place_ty(fbase, body_head, src, a, decls)
    if bt.n == 0 { return r }
    if struct_decl_of(decls, src, bt.s, bt.n) < 0 { return r }
    if not struct_plain(decls, src, bt.s, bt.n) { return r }
    mut foffok := field_word_offset(decls, src, bt.s, bt.n, expr_field_name_s(e), expr_field_name_l(e), a) >= 0
    if rv_std_idx_path_ok(e, body_head, src, a, decls) { foffok = layout_field_offset_bytes(decls, src, bt.s, bt.n, expr_field_name_s(e), expr_field_name_l(e), a) >= 0 }
    if foffok { r = true }
    return r
  }
  if ex_is_index(e) {
    if rv_place_idx_ok(ex_index_base(e), body_head, src, params_head, pcount, a, decls) { r = true }
    return r
  }
  vns := ex_var_ns(e)
  vnl := ex_var_nl(e)
  if vnl == 0 { return r }
  if param_find(params_head, src, vns, vnl, a) >= 0 { return r }
  pt := rv_place_ty(e, body_head, src, a, decls)
  if pt.n == 0 { return r }
  if rv_local_off(body_head, src, vns, vnl, pcount, a, decls) >= 0 { r = true }
  r
}

## Emit the ADDRESS of `base[idx]` into a0 (assumes rv_place_idx_ok). The base address is PUSHED before
## the index expression runs — that emit clobbers every scratch register — then the scaled index is added
## to the popped base. Bounds vs the array type's STATIC element count, dropped under `unchecked` (CG-7);
## `bltu` also traps a negative i64 index (a huge unsigned).
emit_rv_place_idx_addr := fn(base : ptr(Expr), idx : ptr(Expr), in out sb : rt::StrBuf, a : rt::Arena, src : ptr(u8), params_head : Option(ptr(mut Param)), pcount : i64, body_head : Option(ptr(mut Stmt)), decls : ptr(rt::Vec), bind_head : Option(ptr(mut Bind)), bind_base : i64) {
  bt := rv_place_ty(base, body_head, src, a, decls)
  et := lower_ctx::arrty_elem(src, bt.s, bt.n)
  estride := rv_arr_elem_stride_bytes(src, et.s, et.n, a, decls)
  nel := arrty_nel(src, bt.s, bt.n)
  emit_rv_place_addr(base, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
  push_str(sb, "  addi sp, sp, -16\n  sd a0, 0(sp)\n")
  emit_rv_expr(idx, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
  if RV_CHK {
    if nel > 0 { push_str(sb, "  li a1, ") ; push_int(sb, nel) ; push_str(sb, "\n  bltu a0, a1, 1f\n  ebreak # bounds\n1:\n") }
  }
  push_str(sb, "  li a1, ") ; push_int(sb, estride) ; push_str(sb, "\n  mul a0, a0, a1\n  ld a1, 0(sp)\n  addi sp, sp, 16\n  add a0, a0, a1\n")
}

## Emit the ADDRESS of the place `e` into a0 (assumes rv_place_ok). Flat standalone ifs — an if/else-if
## chain as a fn body reads as a tail value-if under the lean lower. `li`+`add` (never a bare `addi`)
## for both the frame base and a field offset: an `addi` immediate is only 12 bits, and a deep frame or
## a wide struct can exceed it — a truncated immediate would be a SILENT wrong address.
emit_rv_place_addr := fn(e : ptr(Expr), in out sb : rt::StrBuf, a : rt::Arena, src : ptr(u8), params_head : Option(ptr(mut Param)), pcount : i64, body_head : Option(ptr(mut Stmt)), decls : ptr(rt::Vec), bind_head : Option(ptr(mut Bind)), bind_base : i64) {
  isf := ex_is_field(e)
  isi := ex_is_index(e)
  if isf {
    fbase := expr_field_base(e)
    bt := rv_place_ty(fbase, body_head, src, a, decls)
    mut boff := i64(field_word_offset(decls, src, bt.s, bt.n, expr_field_name_s(e), expr_field_name_l(e), a)) * 8
    if rv_std_idx_path_ok(e, body_head, src, a, decls) { boff = layout_field_offset_bytes(decls, src, bt.s, bt.n, expr_field_name_s(e), expr_field_name_l(e), a) }
    emit_rv_place_addr(fbase, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
    if boff > 0 { push_str(sb, "  li a1, ") ; push_int(sb, boff) ; push_str(sb, "\n  add a0, a0, a1\n") }
  }
  if isi {
    emit_rv_place_idx_addr(ex_index_base(e), ex_index_idx(e), sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
  }
  if (not isf) and (not isi) {
    voff := rv_local_off(body_head, src, ex_var_ns(e), ex_var_nl(e), pcount, a, decls)
    push_str(sb, "  li a0, ") ; push_int(sb, voff) ; push_str(sb, "\n  add a0, a0, s0\n")
  }
}

## Is the place `e` a fully-composable DEEP place with a SCALAR one-word leaf? The single gate every deep
## read/write site shares: address composable + the leaf a scalar type. An aggregate leaf (a whole
## struct/array through a deep chain) stays fail-loud — it needs multi-word delivery, not a `ld`/`sd`.
rv_deep_scalar_ok := fn(e : ptr(Expr), body_head : Option(ptr(mut Stmt)), src : ptr(u8), params_head : Option(ptr(mut Param)), pcount : i64, a : rt::Arena, decls : ptr(rt::Vec)) -> bool {
  mut r := false
  if not rv_place_ok(e, body_head, src, params_head, pcount, a, decls) { return r }
  ty := rv_place_ty(e, body_head, src, a, decls)
  if ty.n == 0 { return r }
  if ty_is_scalar(ty.s, ty.n, decls, src) { r = true }
  r
}


## `v` is the `:=` RHS of an UN-annotated local and it is an `unchecked (<inner>)` SCOPE —
## which changes only the VERIFICATION mode of the expression it wraps, never its TYPE, so the inner's
## unsignedness IS the binding's. The SHAPE GATE that keeps the peel narrow: only an `unchecked`-shaped
## init participates; every other inferred init stays untyped exactly as before. (x86_64's dual is the
## `Expr::Unchecked` arm of `lower::infer_local_scalar_type`, filtered by `unsigned_ty_only`; here the
## predicate is already proof-only, so the filter is structural rather than a type-name test.)
rv_unchecked_init_unsigned := fn(v : ptr(Expr), params_head : Option(ptr(mut Param)), body_head : Option(ptr(mut Stmt)), src : ptr(u8), a : rt::Arena) -> bool {
  mut r := false
  match deref(v) {
    Expr::Unchecked(inner) => { r = rv_operand_unsigned(inner, params_head, body_head, src, a) }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call
      | Expr::StructLit | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit
      | Expr::ArrayLit | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField
      | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => {}
  }
  r
}
## The UNSIGNED-direction twin of `rv_hole_index_signed` below. An `xs[i]` read carries no
## annotation of its own, so the ELEMENT type of the base's DECLARED type is the only place its
## signedness is written. Without this reading, `us[0] < us[1]` over a `[u64; 2]` proved neither
## operand unsigned, the comparison kept its always-SIGNED condition, and a word above 2^63 ordered
## as NEGATIVE — `0 < 18446744073709551615` answered FALSE on a valid binary with a normal exit
## (#707). Three bases are recovered, each from a span this file already resolves: a LOCAL fixed
## array, a `Slice(T)` PARAMETER, and a `Slice(T)` LOCAL through its annotation.
##
## Two bases are deliberately NOT recovered and keep the signed default rather than guessing: an
## array FIELD of a struct (`r.u[0]`), whose base is an `Expr::Field` that only `rv_place_ty` can
## type and which needs `decls` — not a parameter of this predicate; and a module-level GLOBAL array,
## for which no backend retains a declared type span at all. This family only ever moves an operand
## signed -> unsigned on PROOF, so an unrecovered base must stay signed.
rv_index_elem_unsigned := fn(bse : ptr(Expr), params_head : Option(ptr(mut Param)), body_head : Option(ptr(mut Stmt)), src : ptr(u8), a : rt::Arena) -> bool {
  bs := ex_var_ns(bse)
  bn := ex_var_nl(bse)
  mut r := false
  if bn != 0 {
    an := rv_local_arrty_span(body_head, src, bs, bn, a)
    if arrty_elem_unsigned(src, an.s, an.n) { r = true }
    if r == false { sp := lower_ctx::slice_param_elem_span(params_head, src, bs, bn) ; if sp.n != 0 { if scalar_name_is_unsigned(src, sp.s, sp.n) { r = true } } }
    ## A `Slice(T)` LOCAL. Its element type is written ONLY in the annotation at its declaration,
    ## so neither the fixed-array span above nor the param lookup can see it. `lower_ctx::slice_elem_span`
    ## is no use either: it scans the source FORWARD from a name to a `: Slice(T)`, and the name it
    ## would get here is the one at the USE site (`xs[0]`), which has no annotation after it.
    ## `rv_local_ann_span` already walks to the DECLARATION and answers its annotation span, so the
    ## element is parsed out of that span directly — the same byte scan `lower::slice_local_
    ## signedness_type_span` performs on x86_64 after reaching the declaration through its SlotEntry.
    if r == false {
      la := rv_local_ann_span(body_head, src, bs, bn, a)
      if la.n > 6 {
        if str_at((src + la.s), 6) == "Slice(" {
          es := la.s + 6
          mut ee := es
          lend := la.s + la.n
          while ee < lend and str_at((src + ee), 1) != ")" { ee = ee + 1 }
          if ee > es and ee < lend { if scalar_name_is_unsigned(src, es, ee - es) { r = true } }
        }
      }
    }
  }
  r
}
rv_operand_unsigned := fn(e : ptr(Expr), params_head : Option(ptr(mut Param)), body_head : Option(ptr(mut Stmt)), src : ptr(u8), a : rt::Arena) -> bool {
  mut r := false
  match deref(e) {
    Expr::Var(s, n) => {
      if param_ann_unsigned(params_head, src, s, n, a) { r = true }
      ## #918 — inside a MONOMORIZED INSTANCE the param spells its type as the generic's
      ## type-parameter (`a : T`), so the scan above cannot prove unsignedness and the comparison
      ## fell back to the always-SIGNED ordering: `lt(u64, 1, -1)` ordered `1 < huge` as `1 < -1`,
      ## FALSE, a valid binary, a normal exit, a wrong value. The instance's concrete type is already
      ## in the substitution globals this fn emits with (`RV_SUB_GPS/GPL` -> `RV_SUB_ITS/ITL`, the
      ## same pair the size path reads at :416), so the signedness question is answered from it here.
      ## Outside instance mode `RV_SUB_ITL == 0` and the call is inert: no non-generic site changes.
      if r == false { if lower_layout::param_ann_unsigned_inst(params_head, src, s, n, a, RV_SUB_GPS, RV_SUB_GPL, RV_SUB_ITS, RV_SUB_ITL, RV_SUB_GPS2, RV_SUB_GPL2, RV_SUB_ITS2, RV_SUB_ITL2, RV_SUB_GPS3, RV_SUB_GPL3, RV_SUB_ITS3, RV_SUB_ITL3) { r = true } }
      if lower_layout::local_ann_unsigned(body_head, src, s, n, a) { r = true }
      ## un-annotated `s := unchecked (<init>)` — recover the unsignedness the wrapper swallowed
      ## (mirrors the SIGNED side's `lower_layout::shift_call_signed` recovery two functions above).
      if r == false { rhs := lower_layout::local_rhs(body_head, src, s, n, a); if unchecked bitcast(usize, rhs) != 0 { if rv_unchecked_init_unsigned(rhs, params_head, body_head, src, a) { r = true } } }
    }
    Expr::Call(cs, cl, na, ah) => { if lower_layout::call_value_unsigned(src, cs, cl) { r = true } }
    ## The two SHAPES that CARRY an operand's unsignedness but have no annotation of their own, so the
    ## source scan above could never prove them unsigned and the comparison fell back to the always-
    ## SIGNED `slt` — a `u64` word above 2^63 then ordered as NEGATIVE and `0 < 18446744073709551610`
    ## answered FALSE (a valid binary, a normal exit, a wrong value):
    ##
    ##   • `unchecked (<inner>)` — a VERIFICATION scope. It changes the overflow-checking
    ##     mode of the expression it wraps, NEVER its type, so the inner's signedness IS its own.
    ##   • an ARITHMETIC `Bin` (`+ - * / %` and the bit ops `& | ^`) whose BOTH operands are provably
    ##     unsigned, or whose other operand is a bare integer literal: the literal inherits the proven
    ##     operand's unsigned type, so the result is unsigned. COMPARISONS are excluded — they yield
    ##     `bool`, not the operand type.
    ##
    ## Both are PROOF-ONLY and ONE-DIRECTIONAL: they can move an operand signed → unsigned, never the
    ## reverse, so the always-signed default still covers every operand the scan misses. A bare literal
    ## has no signedness of its own and takes the proven partner's type; unary negation is the parsed
    ## arithmetic shape `Bin(17, Num(0), x)` (no wrapper since #1049) and so follows that same type.
    ## The x86_64 dual is `lower::unsigned_thru_unchecked`.
    Expr::Unchecked(inner) => { r = rv_operand_unsigned(inner, params_head, body_head, src, a) }
    Expr::Bin(op, bl, br) => {
      if op == 16 or op == 17 or op == 18 or op == 19 or op == 29 or op == 34 or op == 35 or op == 36 {
        ul := rv_operand_unsigned(bl, params_head, body_head, src, a)
        ur := rv_operand_unsigned(br, params_head, body_head, src, a)
        if ul and ur { r = true }
        if ul and ex_is_num_lit(br) { r = true }
        if ur and ex_is_num_lit(bl) { r = true }
      }
    }
    Expr::Index(bse, ix) => { if rv_index_elem_unsigned(bse, params_head, body_head, src, a) { r = true } }
    Expr::Num | Expr::BoolLit | Expr::If | Expr::Match | Expr::StructLit | Expr::Field
      | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit
      | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Lambda | Expr::FnRef
      | Expr::Bitcast | Expr::Loop => {}
  }
  r
}

## ─── The `{}` HOLE's PRINT-SITE signedness (#457) ─────────────────────────
##
## LAYERED ON TOP of `lower_layout::operand_signed`, never folded into it. That predicate is the oracle `/`, `%` and
## `shr` route on, so widening IT moves ARITHMETIC selection, not just rendering: adding a single
## `Expr::Index` arm to it was MEASURED to turn `arr[0] / 2` from `divu` into `div`, `arr[0] % 3` from `remu` into `rem`
## and `shr(arr[0], 1)` from `srl` into `sra`.
## Rendering must not buy its type recovery at that price, so the extra recovery lives here and is
## read at the ONE call site that chooses `__print_i64` vs `__print_u64`.
##
## The three recovered shapes are exactly the ones x86_64 already recovers for the same hole and a
## source scan of annotations cannot see (#443 left them as its recorded residual, #457):
##
##   • `arr[0]`         — the DECLARED ELEMENT type of the base local's array type
##                        (x86_64: `lower::variadic_hole_type_span`)
##   • `f(x)`           — the callee's DECLARED RETURN type (x86_64: `lower::call_ret_ty_span`)
##   • `n := 0 - 5`, `0 - 4` — literal arithmetic, whose static type is Functions §7.1's DEFAULT
##                        numeric type `i64` (x86_64: the `print_one_int` arms of `emit_variadic_print`)
##
## ONE-DIRECTIONAL, and in the opposite direction from `rv_operand_unsigned`: it can only move a hole
## unsigned → signed, and the UNSIGNED oracle is asked FIRST and wins. So every operand that oracle
## proves — a `: u64` local, a `[u64; N]` element under it, a `u64` arithmetic expression — keeps the
## unsigned renderer and its exact previous bytes, and so does every hole none of the three shapes
## matches: float, `str` and aggregate holes still reach the one integer renderer here, unchanged and
## still out of scope.
rv_hole_signed := fn(e : ptr(Expr), params_head : Option(ptr(mut Param)), body_head : Option(ptr(mut Stmt)), decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena) -> bool {
  if lower_layout::operand_signed(e, params_head, body_head, decls, src, a) { return true }
  if rv_operand_unsigned(e, params_head, body_head, src, a) { return false }
  mut r := false
  if lit_arith_i64(e, src) { r = true }
  match deref(e) {
    Expr::Index(bse, ix) => { if rv_hole_index_signed(bse, body_head, src, a) { r = true } }
    Expr::Call(cs, cl, na, ah) => { if callee_ret_is_signed(decls, src, cs, cl) { r = true } }
    Expr::Var(vs, vn) => { if rv_hole_local_init_signed(body_head, src, vs, vn, a) { r = true } }
    Expr::Num | Expr::BoolLit | Expr::Bin | Expr::If | Expr::Match | Expr::StructLit | Expr::Field
      | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Try
      | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda
      | Expr::FnRef | Expr::Bitcast | Expr::Loop => {}
  }
  r
}
## `arr[0]` — the base local's DECLARED array type, then that type's element name: `arr : [i64; 3]`
## → `i64` → signed. A non-Var base, an un-annotated array local, or a non-scalar element answers no.
rv_hole_index_signed := fn(bse : ptr(Expr), body_head : Option(ptr(mut Stmt)), src : ptr(u8), a : rt::Arena) -> bool {
  bs := ex_var_ns(bse)
  bn := ex_var_nl(bse)
  mut r := false
  if bn != 0 { an := rv_local_arrty_span(body_head, src, bs, bn, a) ; if arrty_elem_signed(src, an.s, an.n) { r = true } }
  r
}
## `inferred := 0 - 5` — an UN-ANNOTATED local, whose `:=` initialiser is the only type evidence
## there is; literal arithmetic there is §7.1's default `i64`. An ANNOTATED local never reaches here:
## the two operand oracles above answer it first, in whichever direction its annotation says.
rv_hole_local_init_signed := fn(body_head : Option(ptr(mut Stmt)), src : ptr(u8), ns : usize, nl : usize, a : rt::Arena) -> bool {
  rhs := lower_layout::local_rhs(body_head, src, ns, nl, a)
  mut r := false
  if unchecked bitcast(usize, rhs) != 0 { if lit_arith_i64(rhs, src) { r = true } }
  r
}
## PROVABLY UNSIGNED ordering comparison iff BOTH operands are provably unsigned, OR one operand is
## provably unsigned and the other is a bare integer LITERAL. Requiring the NON-LITERAL side to be
## PROVEN unsigned keeps the conservative character: it only ever moves signed → unsigned, never the
## reverse, so a mixed/unknown pair still keeps the signed default.
## An identity-ERASED `bitcast` TARGET (#546) is asked FIRST, and it is the only thing here that can
## move the answer toward SIGNED: Types §4.2 makes the written target the operand's interpretation,
## and the parser records a word-sized bare scalar target nowhere in the AST
## (`lower_layout::cmp_operand_bitcast_kind` recovers it from the source). A SIGNED target on EITHER
## side forces the signed condition, which is also this family's default; an UNSIGNED target counts
## as a proof of that operand's unsignedness and then feeds the SAME both-or-literal rule below,
## unchanged. `0` — no erased bitcast, or an inner shape this scan declines — leaves the predicate
## byte-for-byte the one it was.
rv_cmp_unsigned := fn(l : ptr(Expr), r : ptr(Expr), params_head : Option(ptr(mut Param)), body_head : Option(ptr(mut Stmt)), src : ptr(u8), a : rt::Arena) -> bool {
  bl := cmp_operand_bitcast_kind(l, src)
  br := cmp_operand_bitcast_kind(r, src)
  if bl == 1 or br == 1 { return false }
  if bl == 2 or br == 2 { return true }
  ## #966 — the record, then the shape query as the fallback; the rule and its reason are in `aarch64.al`.
  sg := lower_layout::ir_pair_sg_soft(l, r, src)
  if ir::vs_unsigned(sg) { return true }
  if ir::vs_signed(sg) { return false }
  ul := rv_operand_unsigned(l, params_head, body_head, src, a)
  ur := rv_operand_unsigned(r, params_head, body_head, src, a)
  if ul and ur { return true }
  if ul and ex_is_num_lit(r) { return true }
  if ur and ex_is_num_lit(l) { return true }
  false
}


rv_emit_arith := fn(op : u8, dsigned : bool, narrow : bool, dvmin : i64, in out sb : rt::StrBuf) {
  ## CHECKED div-by-zero (I11 / CG-7): RV64 `div`/`rem` by 0 does NOT trap (returns all-ones / the
  ## dividend per the ISA), a silent wrong result unlike x86_64 `idivq` #DE. Trap (`ebreak`) when the
  ## divisor a1 is 0. Dropped under `unchecked` (RV_CHK false). `1f`/`1:` is self-contained (a1 already
  ## holds the fully-evaluated divisor). Mirrors x86_64's routed num.al div guard.
  if RV_CHK {
    if op == 19 or op == 29 {
      push_str(sb, "  bnez a1, 1f\n  ebreak # div_zero\n1:\n")
      ## CHECKED `MIN / -1` (I11 / CG-8 division overflow, CG-13 one mechanism): RV64 `div`/`rem` of
      ## INT64_MIN by -1 does NOT trap — the ISA defines the quotient as INT64_MIN (and the remainder 0),
      ## a wrong value for a checked divide. Trap (`ebreak`) when a1 == -1 AND a0 == INT64_MIN
      ## (`li a3, 1; slli a3, a3, 63` materializes INT64_MIN; no 64-bit immediate compare exists).
      ## a2/a3 are dead scratch. Dropped under `unchecked` with the div-by-zero guard above.
      ##
      ## `dvmin` carries the operand's own minimum for a SIGNED NARROW divide and 0 otherwise (#606,
      ## `lower_layout::narrow_signed_min`). The bound above is INT64_MIN, which a narrow dividend
      ## can never equal, so `(-128 : i8) / (-1 : i8)` yielded 128 — a value outside `i8`. A narrow
      ## width materializes its own bound with the `li` pseudo-instruction instead (every narrow
      ## minimum is a 32-bit signed value, so `li` expands to at most `lui`+`addiw`). The zero case
      ## keeps the previous bytes exactly. `%` (29) never sets `dvmin`: `MIN % -1` is 0.
      ## `%` owes no arm at all (§6.1, #1398): the ISA's `rem` of `MIN` by `-1` is 0.
      if dsigned and op == 19 {
        if dvmin == 0 { push_str(sb, "  li a2, -1\n  bne a1, a2, 1f\n  li a3, 1\n  slli a3, a3, 63\n  bne a0, a3, 1f\n  ebreak # div_overflow\n1:\n") }
        else {
          push_str(sb, "  li a2, -1\n  bne a1, a2, 1f\n  li a3, ")
          push_int(sb, dvmin)
          push_str(sb, "\n  bne a0, a3, 1f\n  ebreak # div_overflow\n1:\n")
        }
      }
    }
  }
  ## CHECKED overflow on `+` (I11 / CG-8): RISC-V has no flags, so mirror num.al's comparison. Sum in
  ## a2; UNSIGNED overflow iff sum <u a (`sltu`); SIGNED overflow iff (out^a)&(out^b) has its sign bit
  ## set (`bgez` skips when clear). Trap (`ebreak`). Dropped under `unchecked` (RV_CHK false) and skipped
  ## for a narrow width. POINTER offsetting routes through `rt::addr` (unchecked). a2/a3/a4 dead scratch.
  if op == 16 {
    if RV_CHK and (not narrow) {
      push_str(sb, "  add a2, a0, a1\n")
      if dsigned { push_str(sb, "  xor a3, a2, a0\n  xor a4, a2, a1\n  and a3, a3, a4\n  mv a0, a2\n  bgez a3, 1f\n  ebreak # overflow\n1:\n") }
      else { push_str(sb, "  sltu a3, a2, a0\n  mv a0, a2\n  beqz a3, 1f\n  ebreak # overflow\n1:\n") }
    } else {
      push_str(sb, "  add a0, a0, a1\n")
    }
  }
  ## CHECKED underflow/overflow on `-` (I11 / CG-8): no flags — UNSIGNED borrow iff a0 <u a1 (`sltu`,
  ## computed BEFORE the sub); SIGNED overflow iff (a^b)&(a^out) sign-bit set. Trap (`ebreak`). Pointer
  ## DIFFERENCE routes through `rt::off` (unchecked). Dropped under `unchecked`; narrow wraps.
  if op == 17 {
    if RV_CHK and (not narrow) {
      if dsigned { push_str(sb, "  sub a2, a0, a1\n  xor a3, a0, a1\n  xor a4, a0, a2\n  and a3, a3, a4\n  mv a0, a2\n  bgez a3, 1f\n  ebreak # overflow\n1:\n") }
      else { push_str(sb, "  sltu a3, a0, a1\n  sub a0, a0, a1\n  beqz a3, 1f\n  ebreak # overflow\n1:\n") }
    } else {
      push_str(sb, "  sub a0, a0, a1\n")
    }
  }
  ## CHECKED overflow on `*` (I11 / CG-8): the high half — UNSIGNED via `mulhu` (nonzero → overflow),
  ## SIGNED via `mulh` compared to the low product's sign-extension (`srai 63`). `mul` gives the low
  ## word. Trap (`ebreak`). Dropped under `unchecked`; narrow wraps.
  if op == 18 {
    if RV_CHK and (not narrow) {
      if dsigned { push_str(sb, "  mulh a2, a0, a1\n  mul a0, a0, a1\n  srai a3, a0, 63\n  beq a2, a3, 1f\n  ebreak # overflow\n1:\n") }
      else { push_str(sb, "  mulhu a2, a0, a1\n  mul a0, a0, a1\n  beqz a2, 1f\n  ebreak # overflow\n1:\n") }
    } else {
      push_str(sb, "  mul a0, a0, a1\n")
    }
  }
  ## Divide `/` (19) / remainder `%` (29): SIGNED `div`/`rem` only when an operand is a known `iN`
  ## (`dsigned`); otherwise UNSIGNED `divu`/`remu` — the Alatyr scalar default. Formerly always the
  ## signed forms, which read a high-bit `u64` as negative (a silent wrong result vs x86_64 `divq`).
  if op == 19 {
    if dsigned { push_str(sb, "  div a0, a0, a1\n") } else { push_str(sb, "  divu a0, a0, a1\n") }
  }
  if op == 29 {
    if dsigned { push_str(sb, "  rem a0, a0, a1\n") } else { push_str(sb, "  remu a0, a0, a1\n") }
  }
  if op == 34 { push_str(sb, "  and a0, a0, a1\n") }
  if op == 40 { push_str(sb, "  and a0, a0, a1\n") }
  if op == 35 { push_str(sb, "  or a0, a0, a1\n") }
  if op == 41 { push_str(sb, "  or a0, a0, a1\n") }
  if op == 36 { push_str(sb, "  xor a0, a0, a1\n") }
  known := op == 16 or op == 17 or op == 18 or op == 19 or op == 29 or op == 34 or op == 35 or op == 36 or op == 40 or op == 41
  if not known { push_str(sb, "  ebreak # unsupported binary operator\n") }
}

## Emit `a0 <- (a0 <cmp> a1) ? 1 : 0` for a comparison op byte (RV64 has no flag/cset — build 0/1 from
## slt/seqz/snez, standalone ifs). Ordering (`<`/`>`/`<=`/`>=`) uses SIGNED `slt` by DEFAULT; when `uns`
## (BOTH operands provably unsigned, `rv_cmp_unsigned`) it uses UNSIGNED `sltu` so a `u64`/`usize`
## comparison across 2^63 (`0 < u64::MAX`) is correct instead of reading the high-bit operand as
## negative — the exact `slt`→`sltu` dual, mirroring the x86_64 `is_unsigned_cmp` gate. `eq`/`ne` are
## sign-agnostic and unchanged.
rv_emit_cmp := fn(op : u8, uns : bool, in out sb : rt::StrBuf) {
  if op == 20 { push_str(sb, "  sub a0, a0, a1\n  seqz a0, a0\n") }
  if op == 28 { push_str(sb, "  sub a0, a0, a1\n  snez a0, a0\n") }
  if op == 24 { if uns { push_str(sb, "  sltu a0, a0, a1\n") } else { push_str(sb, "  slt a0, a0, a1\n") } }
  if op == 25 { if uns { push_str(sb, "  sltu a0, a1, a0\n") } else { push_str(sb, "  slt a0, a1, a0\n") } }
  if op == 26 { if uns { push_str(sb, "  sltu a0, a1, a0\n  xori a0, a0, 1\n") } else { push_str(sb, "  slt a0, a1, a0\n  xori a0, a0, 1\n") } }
  if op == 27 { if uns { push_str(sb, "  sltu a0, a0, a1\n  xori a0, a0, 1\n") } else { push_str(sb, "  slt a0, a0, a1\n  xori a0, a0, 1\n") } }
}

## Width-narrowing of the value in a0 for `name(x)` (mirrors x86_64 emit_int_narrow_reg): ZERO-extend
## the low N bits for a `uN`, SIGN-extend for an `iN`. RV64I has no byte/half extend op, so zero-extend
## is a shift-left/shift-right-logical pair and sign-extend a shift-left/shift-right-arithmetic pair
## (`i32` uses `addiw …, 0`, the canonical RV64 sign-extend-word). Native widths emit nothing.
rv_emit_narrow := fn(name : str, in out sb : rt::StrBuf) {
  if name == "u8" { push_str(sb, "  andi a0, a0, 255\n") }
  else if name == "u16" { push_str(sb, "  slli a0, a0, 48\n  srli a0, a0, 48\n") }
  else if name == "u32" { push_str(sb, "  slli a0, a0, 32\n  srli a0, a0, 32\n") }
  else if name == "i8" { push_str(sb, "  slli a0, a0, 56\n  srai a0, a0, 56\n") }
  else if name == "i16" { push_str(sb, "  slli a0, a0, 48\n  srai a0, a0, 48\n") }
  else if name == "i32" { push_str(sb, "  addiw a0, a0, 0\n") }
}
## A preserved bare narrow scalar bitcast restores the destination word just like a conversion.
## WHICH targets those are, and their width/signedness, is `lower_layout`'s shared decision (a
## complete `ptr(...)` target is excluded there — its pointee width belongs to deref lowering); this
## function owns only the RV64 encoding. A SIGNED target reuses `rv_emit_narrow`; every other narrow
## target zero-extends, which is byte-for-byte what `rv_emit_narrow` emits for `uN`.
rv_emit_bitcast_narrow := fn(name : str, in out sb : rt::StrBuf) {
  w := bitcast_narrow_bytes(name)
  if bitcast_narrow_is_signed(name) { rv_emit_narrow(name, sb) }
  else if w == 1 { push_str(sb, "  andi a0, a0, 255\n") }
  else if w == 2 { push_str(sb, "  slli a0, a0, 48\n  srli a0, a0, 48\n") }
  else if w == 4 { push_str(sb, "  slli a0, a0, 32\n  srli a0, a0, 32\n") }
}
## CHECKED float→integer conversion guard (Concurrency §7.7, Types §4.2 numeric row; #1374) — the
## riscv64 dual of the x86_64 `emit_f2i` guard. The operand is the f64 in ft0; it must lie strictly
## inside `lower_layout::f2i_bounds(name)`, the exact f64 values just outside `name`'s range, else
## `ebreak`. `flt.d` answers 0 when either side is a NaN, so a NaN traps at the first test. Without it
## `fcvt.l.d`/`fcvt.lu.d` saturate and map a NaN to the maximum: a quiet wrong value. Emitted only
## under `RV_CHK`; inside `unchecked` the saturating result is the hardware-defined one (§7.7).
rv_emit_f2i_guard := fn(name : str, in out sb : rt::StrBuf) {
  b := lower_layout::f2i_bounds(name)
  push_str(sb, "  li a1, ")
  push_str(sb, b.lo)
  push_str(sb, "\n  fmv.d.x ft1, a1\n  flt.d a1, ft1, ft0\n  bnez a1, 1f\n  ebreak # f2i\n1:\n")
  push_str(sb, "  li a1, ")
  push_str(sb, b.hi)
  push_str(sb, "\n  fmv.d.x ft1, a1\n  flt.d a1, ft0, ft1\n  bnez a1, 1f\n  ebreak # f2i\n1:\n")
}
## CHECKED narrow-width OVERFLOW trap (I11 / CG-6/CG-8) — the RV64 dual of `emit_int_narrow_reg`: the
## 64-bit result in a0 must fit the narrow type, else `ebreak`. UNSIGNED `uN` overflows iff any bit above
## bit N is set (`srli` nonzero); SIGNED `iN` overflows iff the sign-extension of the low N bits differs
## from a0. Emitted BEFORE the value-model wrap; the caller gates on `RV_CHK` and a non-`0 - x` negation.
rv_emit_narrow_trap := fn(name : str, in out sb : rt::StrBuf) {
  if name == "u8" { push_str(sb, "  srli a2, a0, 8\n  beqz a2, 1f\n  ebreak # narrow\n1:\n") }
  else if name == "u16" { push_str(sb, "  srli a2, a0, 16\n  beqz a2, 1f\n  ebreak # narrow\n1:\n") }
  else if name == "u32" { push_str(sb, "  srli a2, a0, 32\n  beqz a2, 1f\n  ebreak # narrow\n1:\n") }
  else if name == "i8" { push_str(sb, "  slli a2, a0, 56\n  srai a2, a2, 56\n  beq a2, a0, 1f\n  ebreak # narrow\n1:\n") }
  else if name == "i16" { push_str(sb, "  slli a2, a0, 48\n  srai a2, a2, 48\n  beq a2, a0, 1f\n  ebreak # narrow\n1:\n") }
  else if name == "i32" { push_str(sb, "  addiw a2, a0, 0\n  beq a2, a0, 1f\n  ebreak # narrow\n1:\n") }
}

## ── FLOAT value model (rv64 dual of the aarch64 float path) — IEEE bits ride the integer path (a0 /
## frame slot / .data cell); only arith/conversion/ABI touch the FP (ft/fa) registers. ──────────────
## Is module GLOBAL `[ns,nl)` float (`: f64` annotation OR inferred FloatLit init)? Null-guards d.value.
rv_global_is_float := fn(decls : ptr(rt::Vec), src : ptr(u8), ns : usize, nl : usize) -> bool {
  cnt := rt::vec_len(deref(decls))
  mut i : usize = 0
  mut r := false
  while i < cnt {
    d := deref(decl_at(Decl, rt::vec_get(deref(decls), i)))
    if d.kind == 0 and d.name_len != 0 {
      if streq(src, d.name_start, d.name_len, ns, nl) {
        if ann_scan_float(src, d.name_start + d.name_len) { r = true }
        if unchecked bitcast(usize, d.value) != 0 { if expr_is_float_lit(d.value) { r = true } }
      }
    }
    i += 1
  }
  r
}
rv_param_is_float := fn(params_head : Option(ptr(mut Param)), src : ptr(u8), idx : i64, a : rt::Arena) -> bool {
  mut p := params_head ; mut i := 0 ; mut r := false
  loop { match p { Some(pq) => { pm := deref(param_p(pq)) ; if i == idx { if pm.pmode == 0 and scalar_name_is_float(src, pm.ts, pm.tl) { r = true } } ; i += 1 ; p = pm.next }; None => { break } } }
  r
}
## An OUT/IN-OUT scalar parameter is a pointer slot even when its declared scalar is f64/f32. Keep this
## single predicate shared by the caller address path, the callee Var/Assign paths, and the forwarding
## case where an OUT parameter is passed on to another OUT parameter. Aggregate OUT params already use
## their type-driven by-reference paths, so pmode 2 alone must not steal those paths.
rv_param_out_scalar := fn(params_head : Option(ptr(mut Param)), src : ptr(u8), decls : ptr(rt::Vec), idx : i64) -> bool {
  mut p := params_head
  mut i := 0
  loop {
    match p {
      Some(pq) => {
        pm := deref(param_p(pq))
        if i == idx {
          if pm.pmode != 2 { return false }
          if struct_decl_of(decls, src, pm.ts, pm.tl) >= 0 { return false }
          if enum_decl_of(decls, src, pm.ts, pm.tl) >= 0 { return false }
          if str_at((src + pm.ts), pm.tl) == "str" { return false }
          if str_at((src + pm.ts), pm.tl) == "ptr" {
            if enum_decl_of(decls, src, pm.pps, pm.ppl) >= 0 { return false }
            if struct_decl_of(decls, src, pm.pps, pm.ppl) >= 0 { return false }
          }
          return true
        }
        i += 1
        p = pm.next
      }
      None => { break }
    }
  }
  false
}
rv_callee_params := fn(decls : ptr(rt::Vec), src : ptr(u8), cs : usize, cl : usize) -> Option(ptr(mut Param)) {
  cnt := rt::vec_len(deref(decls)) ; mut i : usize = 0 ; mut r : Option(ptr(mut Param)) = Option.None
  while i < cnt { d := deref(decl_at(Decl, rt::vec_get(deref(decls), i))) ; if d.is_fn and d.name_len != 0 { if streq(src, d.name_start, d.name_len, cs, cl) { r = d.params_head } } ; i += 1 }
  r
}
## Emit one scalar OUT/IN-OUT argument as a place address. A caller's own OUT parameter forwards the
## pointer stored in its slot; an ordinary scalar param/local contributes the address of its slot. This
## is the RV64 dual of lower::emit_out_scalar_arg and keeps the caller-side ABI decision in one place.
rv_emit_out_scalar_arg := fn(e : ptr(Expr), in out sb : rt::StrBuf, a : rt::Arena, src : ptr(u8), params_head : Option(ptr(mut Param)), pcount : i64, body_head : Option(ptr(mut Stmt)), decls : ptr(rt::Vec), bind_head : Option(ptr(mut Bind)), bind_base : i64) {
  mut done := false
  match deref(e) {
    Expr::Var(ns, nl) => {
      pidx := param_find(params_head, src, ns, nl, a)
      mut off := rv_local_off(body_head, src, ns, nl, pcount, a, decls)
      if pidx >= 0 { off = 16 + pidx * 8 }
      if pidx >= 0 {
        if rv_param_out_scalar(params_head, src, decls, pidx) { push_str(sb, "  ld a0, ") ; push_int(sb, off) ; push_str(sb, "(s0)\n") ; done = true }
        if not rv_param_out_scalar(params_head, src, decls, pidx) { push_str(sb, "  addi a0, s0, ") ; push_int(sb, off) ; push_str(sb, "\n") ; done = true }
      }
      isagg := nl != 0 and (rv_local_struct_nl(body_head, src, ns, nl, a) != 0 or rv_is_array_local(body_head, src, ns, nl, a))
      if pidx < 0 and off >= 0 and not isagg { push_str(sb, "  addi a0, s0, ") ; push_int(sb, off) ; push_str(sb, "\n") ; done = true }
      if pidx < 0 and rv_is_global(decls, src, ns, nl, a) { push_str(sb, "  la a0, ") ; lower_layout::push_global_label(sb, decls, src, ns, nl) ; push_str(sb, "\n") ; done = true }
    }
    ## NORMALIZER, and its fallback is OUTSIDE the match (`if not done { emit_rv_expr(…) }` below), so
    ## unlike `a64_emit_out_scalar_arg` this group arm's body stays `{}` and forwards nothing itself.
    Expr::Num | Expr::BoolLit | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit
      | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit
      | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked
      | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => {}
  }
  if not done { emit_rv_expr(e, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base) }
}
## The ENUM span a CALL `f(…)` returns by value, or 0/0 — non-zero ONLY for a call to a DEFINED fn whose
## return type is an enum of 1..8 words (§8 piece 3 register enum-return convention: word 0 = disc, word
## k+1 = payload in a0..a7). Sizes an enum-returning-call-bound LOCAL + materializes such an ARG by ref.
rv_call_ret_enum_span := fn(v : ptr(Expr), decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena) -> CSpan {
  cs := expr_call_name_ns(v)
  cl := expr_call_name_nl(v)
  mut rs := 0
  mut rn := 0
  if cl != 0 {
    cnt := rt::vec_len(deref(decls))
    mut i : usize = 0
    while i < cnt {
      d := deref(decl_at(Decl, rt::vec_get(deref(decls), i)))
      if d.is_fn and d.name_len != 0 and streq(src, d.name_start, d.name_len, cs, cl) {
        bn := base_type_name(src, d.ret_ts, d.ret_tl)
        ## GENERICS (§8): a generic callee returning `T` — resolve the EXPLICIT type-arg (arg 0) so
        ## `m := id(E, …)` sees the concrete enum `E`. Byte-compare; ebs/ebn = effective base span.
        mut ebs := bn.s
        mut ebn := bn.n
        if d.is_generic {
          tpn := rv_tparam_name(d, src)
          mut retmatch := false
          if tpn.n != 0 {
            if d.ret_tl == tpn.n {
              rrb := bytes(str_at((src + d.ret_ts), d.ret_tl))
              grb := bytes(str_at((src + tpn.s), tpn.n))
              mut eqk := true
              mut bj : usize = 0
              while bj < d.ret_tl { if rrb[bj] != grb[bj] { eqk = false } ; bj = bj + 1 }
              retmatch = eqk
            }
          }
          if retmatch {
            ah := ex_call_argh(v)
            if arg_list_count(ah, a) == i64(d.arity) {
              ea := arg_expr_at(ah, 0, a)
              ebs = ex_var_ns(ea)
              ebn = ex_var_nl(ea)
            }
          }
        }
        if ebn != 0 and enum_decl_of(decls, src, ebs, ebn) >= 0 {
          w := 1 + i64(enum_payload_words(decls, src, ebs, ebn, a))
          if w >= 1 and w <= 8 { rs = ebs ; rn = ebn }
        }
      }
      i = i + 1
    }
  }
  CSpan(s = rs, n = rn)
}
## The STRUCT span a CALL `f(…)` returns by value, or 0/0 — non-zero ONLY when `v` is a call to a DEFINED
## fn whose return type is an ALL-SCALAR struct of 1..8 words (the §8 register struct-return convention,
## piece 2: the callee delivers word k in a_k, a0..a7). Used to size a struct-returning-call-bound LOCAL,
## resolve its `.field` reads, and materialize a struct-returning-call ARGUMENT by reference. Restricting
## to all-scalar ≤8-word keeps the convention self-consistent; a wider/str/float return stays a LOUD trap.
rv_call_ret_struct_span := fn(v : ptr(Expr), decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena) -> CSpan {
  cs := expr_call_name_ns(v)
  cl := expr_call_name_nl(v)
  mut rs := 0
  mut rn := 0
  if cl != 0 {
    cnt := rt::vec_len(deref(decls))
    mut i : usize = 0
    while i < cnt {
      d := deref(decl_at(Decl, rt::vec_get(deref(decls), i)))
      if d.is_fn and d.name_len != 0 and streq(src, d.name_start, d.name_len, cs, cl) {
        bn := base_type_name(src, d.ret_ts, d.ret_tl)
        ## GENERICS (§8): a generic callee returning `T` — resolve the call's EXPLICIT type-arg (arg 0) so
        ## `p := id(P, …)` sees the concrete struct `P`. Byte-compare; ebs/ebn = effective base span.
        mut ebs := bn.s
        mut ebn := bn.n
        if d.is_generic {
          tpn := rv_tparam_name(d, src)
          mut retmatch := false
          if tpn.n != 0 {
            if d.ret_tl == tpn.n {
              rrb := bytes(str_at((src + d.ret_ts), d.ret_tl))
              grb := bytes(str_at((src + tpn.s), tpn.n))
              mut eqk := true
              mut bj : usize = 0
              while bj < d.ret_tl { if rrb[bj] != grb[bj] { eqk = false } ; bj = bj + 1 }
              retmatch = eqk
            }
          }
          if retmatch {
            ah := ex_call_argh(v)
            if arg_list_count(ah, a) == i64(d.arity) {
              ea := arg_expr_at(ah, 0, a)
              ebs = ex_var_ns(ea)
              ebn = ex_var_nl(ea)
            }
          }
        }
        ## Any PLAIN struct of 1..8 words rides the register struct-return (word k → a_k) — the delivery is a
        ## type-agnostic word copy, so a struct with an ENUM / str field (not all-scalar) works too. The
        ## arity-0 guard in rv_ret_struct_words keeps a comptime-value-param type-fn (`uint(N)`) out.
        if ebn != 0 and rv_ret_struct_words(decls, src, ebs, ebn, a) >= 1 { rs = ebs ; rn = ebn }
        if fn_returns_tuple(d, src) {
          tw := i64(tuple_words(src, d.ret_ts, d.ret_tl))
          if tw >= 1 and tw <= 7 { rs = d.ret_ts ; rn = d.ret_tl }
        }
      }
      i = i + 1
    }
  }
  CSpan(s = rs, n = rn)
}
## The WIDE-struct span a CALL `f(…)` returns via the LP64 INDIRECT RESULT (SRET), or 0/0 — non-zero ONLY
## for a direct call to a DEFINED, NON-GENERIC fn of arity <= 7 whose return type is a plain struct wider
## than 8 words. The arity gate keeps the shifted argument registers inside a1..a7 (a0 carries the result
## pointer); a generic callee is out of scope (its instance return type is not resolved here) and stays a
## LOUD trap. Disjoint from rv_call_ret_struct_span (1..8 words) by the width split.
rv_call_ret_sret_span := fn(v : ptr(Expr), decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena) -> CSpan {
  cs := expr_call_name_ns(v)
  cl := expr_call_name_nl(v)
  mut rs := 0
  mut rn := 0
  if cl != 0 {
    cnt := rt::vec_len(deref(decls))
    mut i : usize = 0
    while i < cnt {
      d := deref(decl_at(Decl, rt::vec_get(deref(decls), i)))
      ok := d.is_fn and d.name_len != 0
      if ok and streq(src, d.name_start, d.name_len, cs, cl) {
        bn := base_type_name(src, d.ret_ts, d.ret_tl)
        mut ebs := bn.s
        mut ebn := bn.n
        if d.is_generic {
          tpn := rv_tparam_name(d, src)
          mut retmatch := false
          if tpn.n != 0 and d.ret_tl == tpn.n {
            rrb := bytes(str_at((src + d.ret_ts), d.ret_tl))
            grb := bytes(str_at((src + tpn.s), tpn.n))
            mut eqk := true
            mut bj : usize = 0
            while bj < d.ret_tl { if rrb[bj] != grb[bj] { eqk = false } ; bj = bj + 1 }
            retmatch = eqk
          }
          if retmatch {
            ah := ex_call_argh(v)
            if arg_list_count(ah, a) == i64(d.arity) {
              ea := arg_expr_at(ah, usize(decl_tparam_pos(d, src)), a)
              ebs = ex_var_ns(ea)
              ebn = ex_var_nl(ea)
              if ebn == 0 { tt := tuple_typearg_span(ea, src, a) ; ebs = tt.s ; ebn = tt.n }
            }
          }
        }
        if ebn != 0 and rv_ret_sret_words(decls, src, ebs, ebn, a) >= 1 { rs = ebs ; rn = ebn }
      }
      i = i + 1
    }
  }
  CSpan(s = rs, n = rn)
}
## The WIDE-ENUM span a CALL `f(…)` returns via the LP64 INDIRECT RESULT, or 0/0 — the enum analogue of
## rv_call_ret_sret_span: non-zero ONLY for a direct call to a DEFINED, NON-GENERIC fn of arity <= 7 whose
## return type is an enum whose {disc, payload…} width EXCEEDS the 8-register budget. Such a call delivers
## through the a0 result pointer (the callee writes the whole block into the caller-supplied destination);
## used to SIZE + TYPE the bound local and to route the a0 hand-off. Disjoint from rv_call_ret_enum_span
## (the 1..8-word register gate) by the width split; a generic wide-enum return stays a LOUD trap.
rv_call_ret_enum_sret_span := fn(v : ptr(Expr), decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena) -> CSpan {
  cs := expr_call_name_ns(v)
  cl := expr_call_name_nl(v)
  mut rs := 0
  mut rn := 0
  if cl != 0 {
    cnt := rt::vec_len(deref(decls))
    mut i : usize = 0
    while i < cnt {
      d := deref(decl_at(Decl, rt::vec_get(deref(decls), i)))
      ok := d.is_fn and d.name_len != 0
      if ok and streq(src, d.name_start, d.name_len, cs, cl) {
        bn := base_type_name(src, d.ret_ts, d.ret_tl)
        mut ebs := bn.s
        mut ebn := bn.n
        if d.is_generic {
          tpn := rv_tparam_name(d, src)
          mut retmatch := false
          if tpn.n != 0 and d.ret_tl == tpn.n {
            rrb := bytes(str_at((src + d.ret_ts), d.ret_tl))
            grb := bytes(str_at((src + tpn.s), tpn.n))
            mut eqk := true
            mut bj : usize = 0
            while bj < d.ret_tl { if rrb[bj] != grb[bj] { eqk = false } ; bj = bj + 1 }
            retmatch = eqk
          }
          if retmatch {
            ah := ex_call_argh(v)
            if arg_list_count(ah, a) == i64(d.arity) {
              ea := arg_expr_at(ah, usize(decl_tparam_pos(d, src)), a)
              ebs = ex_var_ns(ea)
              ebn = ex_var_nl(ea)
              if ebn == 0 { tt := tuple_typearg_span(ea, src, a) ; ebs = tt.s ; ebn = tt.n }
            }
          }
        }
        if ebn != 0 and rv_ret_enum_sret_words(decls, src, ebs, ebn, a) >= 1 { rs = ebs ; rn = ebn }
      }
      i = i + 1
    }
  }
  CSpan(s = rs, n = rn)
}
rv_float_params_before := fn(params_head : Option(ptr(mut Param)), src : ptr(u8), idx : i64, a : rt::Arena) -> i64 {
  mut p := params_head ; mut i := 0 ; mut c := 0
  loop { match p { Some(pq) => { pm := deref(param_p(pq)) ; if i < idx { if scalar_name_is_float(src, pm.ts, pm.tl) { c += 1 } } ; i += 1 ; p = pm.next }; None => { break } } }
  c
}
## Does the LOCAL `[ns,nl)` name a float ARRAY (`xs := [<FloatLit>, …]`)? Mirrors rv_is_array_local's
## done-logic; first element float via the shared detector.
rv_array_is_float := fn(body_head : Option(ptr(mut Stmt)), src : ptr(u8), ns : usize, nl : usize, a : rt::Arena, params_head : Option(ptr(mut Param)), decls : ptr(rt::Vec)) -> bool {
  mut s : Option(ptr(mut Stmt)) = body_head ; mut r := false ; mut done := false
  loop {
    match s {
      Some(sq) => {
        if not ((not done)) { break }
        st := deref(stmt_p(Stmt, sq))
        match st {
          Stmt::Assign(ans, anl, v, nx) => {
            if streq(src, ans, anl, ns, nl) and ex_is_array_lit(v) {
              eh := ex_array_lit_ehead(v)
              match eh { Some(ehq) => { fe := arg_p(ehq) ; if rv_is_float_expr(deref(fe).e, body_head, src, a, params_head, decls, 0) { r = true } }; None => {} }
              done = true
            }
            ## a slice-VIEW binding (`fv := base[lo..hi]`) inherits its backing array's element float-ness —
            ## recurse on the slice base (mirrors rv_iter_stride) so `fv[i]` reads via the float path.
            if streq(src, ans, anl, ns, nl) and ex_is_slice(v) {
              sb2 := ex_slice_base(v)
              if rv_array_is_float(body_head, src, ex_var_ns(sb2), ex_var_nl(sb2), a, params_head, decls) { r = true }
              done = true
            }
            s = nx
          }
          Stmt::Return(rv, nx) => { s = nx }
          Stmt::While(c, b, nx) => { s = nx }
          Stmt::For(fns, fnl, flo, fhi, fb, nx) => { s = nx }
          Stmt::CompForRange(rvs, rvl, rlo, rhi, rb, nx) => { s = nx }
          Stmt::CompIf(cc, th, el, nx) => { s = nx }
          Stmt::Loop(lb, lnx) => { s = lnx }
          Stmt::Unchecked(ub, unx) => { s = unx }
          Stmt::Break(_bv, _bd, bnx) => { s = bnx }
          Stmt::Continue(_cd, cnx) => { s = cnx }
          Stmt::If(c, th, el, nx) => { s = nx }
          Stmt::ExprStmt(e, nx) => { s = nx }
          Stmt::FieldAssign(bns, bnl, fns, fnl, fv, nx) => { s = nx }
          Stmt::IndexFieldAssign(_ifb, _ifi, _iffs, _iffl, _ifv, ifnx) => { s = ifnx }
          Stmt::DerefAssign(_dpe, _dval, dnx) => { s = dnx }
          Stmt::IndexAssign(ib, ii, iv, nx) => { s = nx }
          Stmt::FieldPathAssign(fpp, fpv, fpnx) => { s = fpnx }
          ## #544 stage 1 — enumerated once #680/#660 made this `match` checked: a new variant is refused here.
          Stmt::Match | Stmt::CompFor | Stmt::CompMatch | Stmt::AllocWith => { s = Option.None }
        }
      }
      None => { break }
    }
  }
  r
}
rv_is_float_local := fn(body_head : Option(ptr(mut Stmt)), src : ptr(u8), ns : usize, nl : usize, a : rt::Arena, params_head : Option(ptr(mut Param)), decls : ptr(rt::Vec), dep : i64) -> bool {
  if dep > 24 { return false }
  mut r := false
  d : Option(ptr(mut Stmt)) = lower_layout::local_decl_assign(body_head, src, ns, nl)
  match d {
    Some(dq) => {
      st := deref(stmt_p(Stmt, dq))
      match st {
        Stmt::Assign(ans, anl, v, nx) => { if ann_scan_float(src, ans + anl) { r = true } ; if rv_is_float_expr(v, body_head, src, a, params_head, decls, dep + 1) { r = true } }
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
rv_int_const_expr := fn(e : ptr(Expr)) -> bool {
  mut r := false
  match deref(e) {
    Expr::Num(_v, _s, _n) => { r = true }
    Expr::Bin(op, l, rr) => {
      if (op == 16 or op == 17 or op == 18) and rv_int_const_expr(l) and rv_int_const_expr(rr) { r = true }
    }
    ## #558 — `unchecked e` is the CG-7 verification MODE, not a different value: it drops the
    ## checked-guard family inside its scope and "as an expression it yields the inner value"
    ## (Grammar §3.7), never changing the wrapped expression's type or value. Without this arm
    ## `x : f64 = unchecked 3` skipped the TYP-13 conversion and stored the integer bits, which
    ## read back as a denormal. The grant scope is still established by the expression emitter,
    ## which lowers the whole `Unchecked` node, so unwrapping HERE only answers the shape question.
    ## One of FOUR copies of this predicate (x86 `expr_num_const`, a64, rv64, wat); they must agree.
    Expr::Unchecked(inner) => { if rv_int_const_expr(inner) { r = true } }
    Expr::BoolLit | Expr::Var | Expr::If | Expr::Match | Expr::Call | Expr::StructLit | Expr::Field
      | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index
      | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Lambda | Expr::FnRef
      | Expr::Bitcast | Expr::Loop => {}
  }
  r
}
rv_direct_float_num := fn(e : ptr(Expr), src : ptr(u8), ns : usize, nl : usize, decls : ptr(rt::Vec), body_head : Option(ptr(mut Stmt)), params_head : Option(ptr(mut Param)), pcount : i64, a : rt::Arena, bind_head : Option(ptr(mut Bind))) -> bool {
  mut r := false
  if ann_scan_float(src, ns + nl) == false { return r }
  if rv_int_const_expr(e) { return true }
  ## #574 — the module-CONSTANT (`a : f64 = K`) and const-struct-FIELD (`a : f64 = C.k`) arrivals.
  ## x86 normalizes both to an `Expr::Num` before it asks this question (`lower::const_rhs` and the
  ## `Expr::Field` arm beside it in `lower::assign::emit_st_assign`); this backend never had that
  ## step, so the predicate above saw an `Expr::Var`/`Expr::Field`, said "not an integer constant",
  ## and the integer bits were stored raw and read back as a denormal (0 against x86's 3). Resolve
  ## the SAME one level x86 resolves, then ask the SAME unchanged predicate about the result — the
  ## resolution lives once in `lower_layout` so all four copies keep answering identically.
  dnl := const_denote_nl(e)
  if dnl == 0 { return r }
  dns := const_denote_ns(e)
  ## SHADOWING. A bind, parameter or local of the same name means the expression does NOT denote the
  ## module constant, so converting it would be a NEW wrong value rather than a fix. Measured on this
  ## tree: with the resolution above but WITHOUT this guard, an `f64` PARAMETER named like the
  ## constant read back 0 where the parent answered the correct 2, and an integer local named like it
  ## moved too. x86's own normalizer does not ask this question (it resolves the constant regardless,
  ## and answers 3 for that parameter) — that is a separate defect, filed as #589 — and this
  ## predicate deliberately fires on FEWER shapes rather than reproducing it on three more backends.
  if bind_list_index(bind_head, src, dns, dnl, a) >= 0 { return r }
  if param_find(params_head, src, dns, dnl, a) >= 0 { return r }
  if rv_local_off(body_head, src, dns, dnl, pcount, a, decls) >= 0 { return r }
  cv := const_denoted_value(e, decls, src)
  if unchecked bitcast(usize, cv) != 0 { if rv_int_const_expr(cv) { r = true } }
  r
}
rv_is_float_expr := fn(e : ptr(Expr), body_head : Option(ptr(mut Stmt)), src : ptr(u8), a : rt::Arena, params_head : Option(ptr(mut Param)), decls : ptr(rt::Vec), dep : i64) -> bool {
  if dep > 24 { return false }
  mut r := false
  match deref(e) {
    Expr::FloatLit(fs, fl) => { r = true }
    Expr::Var(ns, nl) => {
      if rv_is_float_local(body_head, src, ns, nl, a, params_head, decls, dep + 1) { r = true }
      if named_param_is_float(params_head, src, ns, nl, a) { r = true }
      if rv_global_is_float(decls, src, ns, nl) { r = true }
    }
    Expr::Bin(op, l, rr) => {
      if op == 16 or op == 17 or op == 18 or op == 19 {
        if rv_is_float_expr(l, body_head, src, a, params_head, decls, dep + 1) { r = true }
        if rv_is_float_expr(rr, body_head, src, a, params_head, decls, dep + 1) { r = true }
      }
    }
    Expr::Call(cs, cl, n, ah) => { nm := str_at((src + cs), cl) ; if nm == "f64" { r = true } ; if nm == "f32" { r = true } ; if callee_ret_is_float(decls, src, cs, cl) { r = true } }
    ## a struct FIELD of declared type f64/f32 (base a struct local or by-ref struct param).
    Expr::Field(base, fs, fl) => {
      bns := ex_var_ns(base)
      bnl := ex_var_nl(base)
      if bnl != 0 {
        lstl := rv_local_struct_nl(body_head, src, bns, bnl, a)
        if lstl != 0 { if field_type_is_float(decls, src, rv_local_struct_ns(body_head, src, bns, bnl, a), lstl, fs, fl, a) { r = true } }
        pstl := rv_param_struct_nl(params_head, src, bns, bnl, a, decls)
        if pstl != 0 { if field_type_is_float(decls, src, rv_param_struct_ns(params_head, src, bns, bnl, a, decls), pstl, fs, fl, a) { r = true } }
      }
    }
    ## an ARRAY element `xs[i]` whose array local has float elements.
    Expr::Index(base, idx) => {
      bns := ex_var_ns(base)
      bnl := ex_var_nl(base)
      if bnl != 0 { if rv_array_is_float(body_head, src, bns, bnl, a, params_head, decls) { r = true } }
    }
    Expr::Num | Expr::BoolLit | Expr::If | Expr::Match | Expr::StructLit | Expr::EnumLit
      | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Try | Expr::Slice
      | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => {}
  }
  r
}
## FN-return float flag (float ABI): result bits a0 → fa0 in the epilogue for a float-returning fn.
mut RV_RET_FLOAT := false
## FN-return STRUCT span (§8 piece 2, register struct-return convention): when the current fn returns an
## all-scalar struct of 1..8 words, holds its type name span (0/0 otherwise). Set per-fn in emit_rv_fn;
## read by the Return + trailing-value paths to route the value through emit_rv_struct_value (word k → a_k).
mut RV_RET_STRUCT_NS := 0
mut RV_RET_STRUCT_NL := 0
## FN-return ENUM span (§8 piece 3): when the fn returns an enum of 1..8 words, holds its type span (0/0
## otherwise). Read by Return + trailing-value to route the value through emit_rv_enum_value (word 0 = disc).
mut RV_RET_ENUM_NS := 0
mut RV_RET_ENUM_NL := 0
## FN-return WIDE-STRUCT (SRET) span: when the current fn returns a plain struct WIDER than the 8-word
## register budget, holds its type name span (0/0 otherwise). LP64 indirect result: the caller hands the
## destination address in a0, the prologue spills it to RV_SRET_SLOT, and each Return / the trailing value
## copies the struct THROUGH that pointer (emit_rv_sret_store). Mutually exclusive with RV_RET_STRUCT.
mut RV_RET_SRET_NS := 0
mut RV_RET_SRET_NL := 0
## Frame byte offset where an SRET fn spills the incoming result pointer (a0), so it survives nested calls
## and register churn to every Return point. Valid only while RV_RET_SRET_NL != 0.
mut RV_SRET_SLOT := 0
## WIDE-ENUM SRET (> 8 words): a fn returning an enum wider than the register budget delivers via the SAME
## LP64 indirect result (its span rides RV_RET_SRET_*, distinguished by enum_decl_of), so it reuses
## RV_SRET_SLOT for the incoming pointer and ADDITIONALLY needs a frame scratch block, sized to the enum's
## full {disc, payload…} width, where a `return E.V(…)` literal is materialized before the word-copy
## through the destination. Valid only while the current fn returns a wide enum.
mut RV_ENUM_SRET_BLK := 0
## CALLER-side hand-off for an SRET binding `s := mk(…)`: when ON, RV_SRET_DST is the frame byte offset of
## the destination local that the call arm turns into `addi a0, s0, <off>` right before the `call`. Cleared
## while the ARGUMENTS are emitted so a nested call cannot consume the same destination.
mut RV_SRET_DST_ON := false
mut RV_SRET_DST := 0
## INDIRECT flavour of the hand-off (the SRET TAIL-FORWARD `return mk(…)`): the destination is not a frame
## BLOCK of ours but the pointer the OUTER caller handed us, spilled at RV_SRET_SLOT. When ON, RV_SRET_DST
## names that SLOT and the call arm emits `ld a0, <slot>(s0)` instead of `addi a0, s0, <off>`, so the inner
## callee writes straight into the outer caller's block and nothing is copied afterwards.
mut RV_SRET_DST_IND := false
## SLICE-ARG agg-block allocator (§8 slice-param CALLER materialization; see aarch64's A64_AGG). `emit_rv_fn`
## reserves 2 words per slice-arg occurrence above the locals, sets RV_AGG to the first reserved byte offset
## and RV_AGG_LIM to the frame top; each materialized slice arg grabs the next 16 bytes. Overflow = loud ebreak.
mut RV_AGG := 0
mut RV_AGG_LIM := 0
## MATCH scratch region (§8 enum slice-param / enum PARAM): materialized by-reference enum words live in
## this per-fn frame region. A nested payload match must not overwrite its enclosing match, so the region
## has four lexical levels. A fifth level is rejected by a generation-time panic rather than lowered with
## overlapping storage. RV_MTMP is the region start; RV_MTMP_STRIDE is one level's word span.
mut RV_MTMP := 0
mut RV_MTMP_STRIDE : i64 = 0
mut RV_MDEPTH : i64 = 0
## Current MATCH-ARM enum context (§8 piece 3b) — set/restored per arm in emit_rv_match_arms so an
## aggregate payload BINDING (`pt.x`, nested `match i`) resolves its type + frame offset (bind_base + 8).
mut RV_ARM_ENS := 0
mut RV_ARM_ENL := 0
mut RV_ARM_VS := 0
mut RV_ARM_VL := 0
## The active arm-binding stack. Recursive arm emission passes only the innermost Bind list to emitters,
## while a nested payload body can still refer to an outer binding. Direct inner bindings retain shadowing
## precedence; saved outer lists provide lexical visibility after the inner lookup misses.
mut RV_BIND_DEPTH : i64 = 0
mut RV_BIND_HEADS : [Option(ptr(mut Bind)); 32] = [Option.None; 32]
mut RV_BIND_BASES : [i64; 32] = [0; 32]

rv_bind_push := fn(head : Option(ptr(mut Bind)), base : i64) {
  match head {
    Some(_h) => {
      if RV_BIND_DEPTH >= 32 { panic("riscv64: match binding nesting exceeds 32 levels") }
      RV_BIND_HEADS[RV_BIND_DEPTH] = head
      RV_BIND_BASES[RV_BIND_DEPTH] = base
      RV_BIND_DEPTH = RV_BIND_DEPTH + 1
    }
    None => {}
  }
}

rv_bind_pop := fn(head : Option(ptr(mut Bind))) {
  match head { Some(_h) => { RV_BIND_DEPTH = RV_BIND_DEPTH - 1 }; None => {} }
}

rv_match_tmp_offset := fn() -> i64 {
  if RV_MDEPTH >= 4 { panic("riscv64: enum match scratch nesting exceeds four levels") }
  RV_MTMP + RV_MDEPTH * RV_MTMP_STRIDE
}
## The AGGREGATE payload-type span of binding `[ns,nl]` — non-0/0 only when it is the CURRENT arm's SINGLE
## payload binding AND the variant payload type is a struct / enum / str (§8 piece 3b).
rv_bind_agg_span := fn(bind_head : Option(ptr(mut Bind)), src : ptr(u8), ns : usize, nl : usize, a : rt::Arena, decls : ptr(rt::Vec)) -> CSpan {
  mut rs := 0
  mut rn := 0
  if RV_ARM_ENL != 0 {
    bidx := bind_list_index(bind_head, src, ns, nl, a)
    cnt := bind_count(bind_head)
    if bidx == 0 and cnt == 1 {
      pty := variant_payload_type(decls, src, RV_ARM_ENS, RV_ARM_ENL, RV_ARM_VS, RV_ARM_VL, a)
      isagg := pty.n != 0 and (struct_decl_of(decls, src, pty.s, pty.n) >= 0 or enum_decl_of(decls, src, pty.s, pty.n) >= 0 or str_at((src + pty.s), pty.n) == "str")
      if isagg { rs = pty.s ; rn = pty.n }
    }
  }
  CSpan(s = rs, n = rn)
}
## Is `e` a FLOAT comparison (cmp-op Bin over float operands)? Fresh match (destructured outer l/r
## mis-lower through the detector — pass the ptr).
rv_is_float_cmp := fn(e : ptr(Expr), body_head : Option(ptr(mut Stmt)), src : ptr(u8), a : rt::Arena, params_head : Option(ptr(mut Param)), decls : ptr(rt::Vec)) -> bool {
  mut r := false
  match deref(e) {
    Expr::Bin(op, l, rr) => {
      if ex_is_cmp_op(op) {
        if rv_is_float_expr(l, body_head, src, a, params_head, decls, 0) { r = true }
        if rv_is_float_expr(rr, body_head, src, a, params_head, decls, 0) { r = true }
      }
    }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::If | Expr::Match | Expr::Call | Expr::StructLit
      | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit
      | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked
      | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => {}
  }
  r
}

## A direct LOCAL whose concrete, non-generic enum type has no payload words. Such a value is exactly
## its discriminant, so ==/!= may use the ordinary scalar compare without losing structural content.
## Var-only through ex_var_* + local-only through rv_local_enum_*: params, fields, indexes and calls
## remain outside this classification, while a payload-bearing or generic enum stays aggregate.
rv_is_unit_enum_local := fn(e : ptr(Expr), body_head : Option(ptr(mut Stmt)), src : ptr(u8), a : rt::Arena, decls : ptr(rt::Vec)) -> bool {
  ns := ex_var_ns(e)
  nl := ex_var_nl(e)
  if nl == 0 { return false }
  en := rv_local_enum_nl(body_head, src, ns, nl, a)
  if en == 0 { return false }
  es := rv_local_enum_ns(body_head, src, ns, nl, a)
  di := enum_decl_of(decls, src, es, en)
  if di < 0 { return false }
  d := deref(decl_at(Decl, rt::vec_get(deref(decls), usize(di))))
  if d.is_generic { return false }
  enum_payload_words(decls, src, es, en, a) == 0
}
## Is `e` a bare PLACE whose a0 word is an aggregate BASE ADDRESS (a struct/array/slice PARAM, whose
## frame slot holds the caller's block address) or only word 0 of a wider value (an ENUM local/param,
## whose word 0 is the DISCRIMINANT)? Either way the word is NOT the value, so the `sub`/`sltu` compare
## below answers on addresses / discriminants alone — a SILENT MISCOMPILE (`E.A(5) == E.A(9)` read
## EQUAL; two field-equal struct params read UNEQUAL). A bare struct/array LOCAL already fail-louds in
## the Var arm, which is why only these shapes survived. Var-only: an INDEX/FIELD operand already
## holds a loaded scalar and must keep comparing.
rv_is_agg_place := fn(e : ptr(Expr), params_head : Option(ptr(mut Param)), body_head : Option(ptr(mut Stmt)), src : ptr(u8), a : rt::Arena, decls : ptr(rt::Vec)) -> bool {
  ns := ex_var_ns(e)
  nl := ex_var_nl(e)
  if nl == 0 { return false }
  if rv_local_struct_nl(body_head, src, ns, nl, a) != 0 { return true }
  if rv_param_struct_nl(params_head, src, ns, nl, a, decls) != 0 { return true }
  if rv_local_enum_nl(body_head, src, ns, nl, a) != 0 { return true }
  if rv_param_enum_nl(params_head, src, ns, nl, decls) != 0 { return true }
  if rv_is_array_local(body_head, src, ns, nl, a) { return true }
  if is_slice_local(body_head, src, ns, nl, a) { return true }
  false
}
## The INDEX twin: `xs[i]` over an AGGREGATE-ELEMENT array yields the ELEMENT's base address (elements
## are by-reference), so `ps[0] == ps[1]` compared addresses — two field-EQUAL elements read UNEQUAL.
## A SCALAR-element array (`xs[0] == ys[0]`) yields a loaded value and stays on the ordinary compare.
rv_is_agg_index := fn(e : ptr(Expr), src : ptr(u8), a : rt::Arena, decls : ptr(rt::Vec)) -> bool {
  if not ex_is_index(e) { return false }
  es := rv_index_elem_struct_span(e, src, a, decls)
  es.n != 0
}
## Is `e` a bare AGGREGATE comparison (Stdlib §2.6)? A FRESH match binds its own operands (the outer
## Bin arm's destructured l/r mis-lower when passed to a detector — pass the whole ptr), exactly like
## `rv_is_float_cmp`. riscv64 has no structural `base::derive::eq`/`lt` (x86_64 routes bare aggregate
## compares there), and the injected-generic mono path is gated off on this backend — so there is
## nothing correct to route to and the construct must stay LOUD (`ebreak`).
rv_is_agg_cmp := fn(e : ptr(Expr), body_head : Option(ptr(mut Stmt)), src : ptr(u8), a : rt::Arena, params_head : Option(ptr(mut Param)), decls : ptr(rt::Vec)) -> bool {
  mut r := false
  match deref(e) {
    Expr::Bin(op, l, rr) => {
      if ex_is_cmp_op(op) {
        ## For two concrete payload-less enum LOCALS, word 0 is the whole structural value. Keep every
        ## other enum form loud, including ordering over these locals.
        if (op == 20 or op == 28) and rv_is_unit_enum_local(l, body_head, src, a, decls) and rv_is_unit_enum_local(rr, body_head, src, a, decls) { return false }
        if rv_is_agg_place(l, params_head, body_head, src, a, decls) { r = true }
        if rv_is_agg_place(rr, params_head, body_head, src, a, decls) { r = true }
        if rv_is_agg_index(l, src, a, decls) { r = true }
        if rv_is_agg_index(rr, src, a, decls) { r = true }
      }
    }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::If | Expr::Match | Expr::Call | Expr::StructLit
      | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit
      | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked
      | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => {}
  }
  r
}
## Emit a FLOAT comparison: operand bits a0/a1 → ft0/ft1, then RV's ordered feq.d/flt.d/fle.d (0/1 in
## a0). `>`/`>=` swap operands; `!=` is `not feq`. All ordered (NaN → 0), so `!=` correctly gives 1 for NaN.
rv_emit_fcmp := fn(op : u8, in out sb : rt::StrBuf) {
  push_str(sb, "  fmv.d.x ft0, a0\n  fmv.d.x ft1, a1\n")
  if op == 20 { push_str(sb, "  feq.d a0, ft0, ft1\n") }
  if op == 28 { push_str(sb, "  feq.d a0, ft0, ft1\n  xori a0, a0, 1\n") }
  if op == 24 { push_str(sb, "  flt.d a0, ft0, ft1\n") }
  if op == 26 { push_str(sb, "  fle.d a0, ft0, ft1\n") }
  if op == 25 { push_str(sb, "  flt.d a0, ft1, ft0\n") }
  if op == 27 { push_str(sb, "  fle.d a0, ft1, ft0\n") }
}


## Emit code computing expression `e` into a0. `bind_head`/`bind_base` carry active match-arm payload
## bindings (0/0 outside a match arm): a bound Var loads scrutinee word bind_base+(bindidx+1)*8.
rv_emit_lambda_label := fn(in out sb : rt::StrBuf, src : ptr(u8), ms : usize, ml : usize, fnpos : usize) {
  if not lower::is_root_mod(ms, ml) {
    if ml == 0 { push_str(sb, "main") } else { push_str(sb, str_at((src + ms), ml)) }
    push_str(sb, "__")
  }
  push_str(sb, "lam")
  push_int(sb, i64(fnpos))
}

rv_bound_lambda := fn(body : Option(ptr(mut Stmt)), src : ptr(u8), ns : usize, nl : usize, decls : ptr(rt::Vec)) -> i64 {
  mut fnpos : usize = 0
  mut found := false
  mut rhs := unchecked bitcast(ptr(Expr), 0)
  bind : Option(ptr(mut Stmt)) = lower_layout::local_decl_assign(body, src, ns, nl)
  match bind {
    Some(bindq) => {
      st := deref(stmt_p(Stmt, bindq))
      match st {
        Stmt::Assign(as, al, v, nx) => {
          rhs = v
        }
        ## #544 stage 1 — enumerated once #680/#660 made this `match` checked: a new variant is refused here.
        Stmt::While | Stmt::FieldAssign | Stmt::Return | Stmt::If | Stmt::Match | Stmt::For
          | Stmt::DerefAssign | Stmt::IndexAssign | Stmt::IndexFieldAssign | Stmt::FieldPathAssign
          | Stmt::Loop | Stmt::Break | Stmt::Continue | Stmt::ExprStmt | Stmt::CompIf | Stmt::CompFor
          | Stmt::CompMatch | Stmt::CompForRange | Stmt::Unchecked | Stmt::AllocWith => {}
      }
    }
    None => {}
  }
  if unchecked bitcast(usize, rhs) != 0 {
    fr := lower::fnref_info(rhs)
    if fr.is_r { fnpos = fr.fnpos; found = true }
  }
  if not found { return 0 - 1 }
  mut i : usize = 0
  while i < rt::vec_len(deref(decls)) {
    d := deref(decl_get(decls, i))
    if d.kind == 1 and d.name_len == 0 and d.name_start == fnpos { return i64(i) }
    i = i + 1
  }
  return 0 - 1
}

emit_rv_expr := fn(e : ptr(Expr), in out sb : rt::StrBuf, a : rt::Arena, src : ptr(u8), params_head : Option(ptr(mut Param)), pcount : i64, body_head : Option(ptr(mut Stmt)), decls : ptr(rt::Vec), bind_head : Option(ptr(mut Bind)), bind_base : i64) {
  match deref(e) {
    Expr::FnRef(fnpos, fms, fml) => {
      push_str(sb, "  la a0, ") ; rv_emit_lambda_label(sb, src, fms, fml, fnpos) ; push_str(sb, "\n")
    }
    Expr::Num(v, s, n) => { push_str(sb, "  li a0, ") ; push_int(sb, i64(v)) ; push_str(sb, "\n") }
    ## FLOAT literal: load its IEEE bits from the `.Lflt<start>` `.double` into ft0, move to a0.
    Expr::FloatLit(fs, fl) => {
      push_str(sb, "  la t0, .Lflt") ; push_int(sb, i64(fs))
      push_str(sb, "\n  fld ft0, 0(t0)\n  fmv.x.d a0, ft0\n")
    }
    Expr::BoolLit(v) => { push_str(sb, "  li a0, ") ; push_int(sb, i64(v)) ; push_str(sb, "\n") }
    Expr::Var(ns, nl) => {
      ## BIND > PARAM > GLOBAL > LOCAL, flat standalone ifs. A bare struct-local Var has no scalar value → brk.
      mut bidx := bind_list_index(bind_head, src, ns, nl, a)
      mut bbase := bind_base
      ## Recursive arm emission replaces bind_head with the inner arm's list. If the name is not in
      ## that list, walk the saved outer lists so `pa` remains visible inside `match b`.
      if bidx < 0 and RV_BIND_DEPTH > 0 {
        mut bi := RV_BIND_DEPTH
        while bi > 0 and bidx < 0 {
          bi = bi - 1
          bh := RV_BIND_HEADS[bi]
          bx := bind_list_index(bh, src, ns, nl, a)
          if bx >= 0 { bidx = bx ; bbase = RV_BIND_BASES[bi] }
        }
      }
      isstruct := rv_local_struct_nl(body_head, src, ns, nl, a) != 0
      isarray := rv_is_array_local(body_head, src, ns, nl, a)
      isagg := isstruct or isarray
      pidx := param_find(params_head, src, ns, nl, a)
      isglob := rv_is_global(decls, src, ns, nl, a)
      mut voff := rv_local_off(body_head, src, ns, nl, pcount, a, decls)
      if pidx >= 0 { voff = 16 + pidx * 8 }
      mut outscalar := false
      if pidx >= 0 { if rv_param_out_scalar(params_head, src, decls, pidx) { outscalar = true } }
      useframe := (bidx < 0) and (not isagg) and (not outscalar) and ((pidx >= 0) or (voff >= 0 and (not isglob)))
      ## #1991 — a module-level const read whose name ANOTHER module also spells folds to its value,
      ## as x86_64's `const_rhs` does, instead of addressing the bare-name label the two share. `None`
      ## ⇒ the label path below, unchanged. Locals, parameters and match bindings outrank it: the gate
      ## is the same one the label arm uses.
      civ := lower_layout::const_ref_int_value(decls, src, ns, nl)
      mut cfold := false
      mut cval : i64 = 0
      if lower_layout::opt_i64_is_some(civ) { cfold = true ; cval = lower_layout::opt_i64_or(civ, 0) }
      if bidx >= 0 { push_str(sb, "  ld a0, ") ; push_int(sb, bbase + (bidx + 1) * 8) ; push_str(sb, "(s0)\n") }
      if (bidx < 0) and outscalar { push_str(sb, "  ld t1, ") ; push_int(sb, voff) ; push_str(sb, "(s0)\n  ld a0, 0(t1)\n") }
      if useframe { push_str(sb, "  ld a0, ") ; push_int(sb, voff) ; push_str(sb, "(s0)\n") }
      if (bidx < 0) and (not isagg) and (not outscalar) and (not useframe) and cfold { push_str(sb, "  li a0, ") ; push_int(sb, cval) ; push_str(sb, "\n") }
      if (bidx < 0) and (not isagg) and (not outscalar) and (not useframe) and (not cfold) and isglob {
        push_str(sb, "  la a0, ") ; lower_layout::push_global_label(sb, decls, src, ns, nl) ; push_str(sb, "\n  ld a0, 0(a0)\n")
      }
      if (bidx < 0) and (not isagg) and (not outscalar) and (not useframe) and (not cfold) and (not isglob) { push_str(sb, "  ebreak # unresolved var\n") }
      if (bidx < 0) and isagg { push_str(sb, "  ebreak # bare struct/array value (copy/arg deferred)\n") }
    }
    Expr::Field(base, fs, fl) => {
      ## `f.offset` — a comptime FIELD descriptor read. Fold it before ordinary field lowering sees
      ## the erased loop variable as a runtime name; unresolved forms keep the existing trap path.
      cfo := rv_cf_offset_value(e, src, decls, a)
      if cfo >= 0 {
        push_str(sb, "  li a0, ") ; push_int(sb, cfo) ; push_str(sb, "\n")
        return
      }
      ## `f.mutable` — a comptime FIELD descriptor read. It has no runtime storage; emit the source-level
      ## mutability bit as an immediate before ordinary field machinery sees `f` as a runtime variable.
      cfm := rv_cf_mutable_value(e, src)
      if cfm >= 0 {
        push_str(sb, "  li a0, ") ; push_int(sb, cfm) ; push_str(sb, "\n")
        return
      }
      ## `p.f`: a struct LOCAL reads at (frame base + field word offset); a struct PARAM (by-reference:
      ## slot holds the base ADDRESS) loads the addr into t1 then dereferences at the field. Flat.
      bns := ex_var_ns(base)
      bnl := ex_var_nl(base)
      stys := rv_local_struct_ns(body_head, src, bns, bnl, a)
      styn := rv_local_struct_nl(body_head, src, bns, bnl, a)
      poff := rv_local_off(body_head, src, bns, bnl, pcount, a, decls)
      ## Standard-byte local path: the root remains inline in the frame, but every FIELD hop uses the
      ## shared byte offset oracle. Aggregate leaves are consumed by whole-value copy/constructor paths;
      ## a scalar leaf is loaded directly at root frame offset + cumulative byte offset.
      mut stdty := rv_std_path_ty(e, body_head, src, a, decls)
      mut stdpath := rv_std_path_ok(e, body_head, src, a, decls) and stdty.n != 0
      mut stdparampath := false
      if not stdpath {
        if rv_std_param_path_ok(e, params_head, src, a, decls) {
          stdty = rv_std_param_path_ty(e, params_head, src, a, decls)
          stdpath = true
          stdparampath = true
        }
      }
      mut stdhandled := false
      if stdpath {
        if std_ty_aggregate(stdty.s, stdty.n, decls, src) { push_str(sb, "  ebreak # unsupported standard aggregate field read\n") }
        if not std_ty_aggregate(stdty.s, stdty.n, decls, src) {
          mut sbo := i64(0)
          if stdparampath { sbo = rv_std_param_path_bo(e, params_head, src, a, decls) }
          if not stdparampath { sbo = rv_std_path_bo(e, body_head, src, a, decls) }
          if stdparampath {
            spidx := rv_std_param_path_idx(e, params_head, src, a, decls)
            push_str(sb, "  ld a0, ") ; push_int(sb, 16 + spidx * 8) ; push_str(sb, "(s0)\n")
            if sbo != 0 { push_str(sb, "  li t1, ") ; push_int(sb, sbo) ; push_str(sb, "\n  add a0, a0, t1\n") }
            rv_std_load_width_a0(scalar_byte_size(src, stdty.s, stdty.n), stdty.n != 0 and str_at((src + stdty.s), 1) == "i", sb)
          }
          if not stdparampath {
            sroot := rv_std_path_root_off(e, body_head, src, pcount, a, decls)
            rv_std_load_scalar(sroot + sbo, stdty.s, stdty.n, sb, src)
          }
        }
        stdhandled = true
      }
      ## gate on THIS FIELD being scalar (not the whole struct) — a scalar field of a struct that also has
      ## an aggregate field reads at its layout word offset (which already accounts for the wide field).
      localok := (not stdhandled) and bnl != 0 and styn != 0 and poff >= 0 and rv_field_is_scalar(decls, src, stys, styn, fs, fl, a)
      pidx := param_find(params_head, src, bns, bnl, a)
      pstys := rv_param_struct_ns(params_head, src, bns, bnl, a, decls)
      pstyn := rv_param_struct_nl(params_head, src, bns, bnl, a, decls)
      paramok := (not stdhandled) and (not localok) and pidx >= 0 and pstyn != 0 and rv_struct_all_scalar(decls, src, pstys, pstyn, a)
      if localok {
        woff := field_word_offset(decls, src, stys, styn, fs, fl, a)
        push_str(sb, "  ld a0, ") ; push_int(sb, poff + woff * 8) ; push_str(sb, "(s0)\n")
      }
      if paramok {
        woff := field_word_offset(decls, src, pstys, pstyn, fs, fl, a)
        push_str(sb, "  ld t1, ") ; push_int(sb, 16 + pidx * 8) ; push_str(sb, "(s0)\n  ld a0, ") ; push_int(sb, woff * 8) ; push_str(sb, "(t1)\n")
      }
      ## `s[i].field`: FIELD over an INDEX into a struct-element `Slice(P)` PARAM. Element i is by-reference
      ## at block.word0 (data ptr) + i*stride*8; the field is at (element base + woff*8). Bounds vs word1.
      mut fldidxdone := false
      if ex_is_index(base) {
        ibx := ex_index_base(base)
        ins := ex_var_ns(ibx)
        inl := ex_var_nl(ibx)
        ipidx := param_find(params_head, src, ins, inl, a)
        psp := rv_slice_param_struct_span(params_head, src, ins, inl, decls)
        if ipidx >= 0 and psp.n != 0 and rv_struct_all_scalar(decls, src, psp.s, psp.n, a) {
          fldidxdone = true
          stride := rv_slice_param_agg_stride(params_head, src, ins, inl, a, decls)
          woff := field_word_offset(decls, src, psp.s, psp.n, fs, fl, a)
          pslot := 16 + ipidx * 8
          emit_rv_expr(ex_index_idx(base), sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
          if RV_CHK { push_str(sb, "  ld a3, ") ; push_int(sb, pslot) ; push_str(sb, "(s0)\n  ld a1, 8(a3)\n  bltu a0, a1, 1f\n  ebreak # bounds\n1:\n") }
          push_str(sb, "  ld a3, ") ; push_int(sb, pslot) ; push_str(sb, "(s0)\n  ld a2, 0(a3)\n")
          push_str(sb, "  li a1, ") ; push_int(sb, stride * 8) ; push_str(sb, "\n  mul a0, a0, a1\n  add a2, a2, a0\n")
          push_str(sb, "  ld a0, ") ; push_int(sb, woff * 8) ; push_str(sb, "(a2)\n")
        }
        ## `xs[i].f` on a fixed ARRAY of scalar-only STRUCTS — a LOCAL array-lit (frame base `s0 + aoff`)
        ## or an array GLOBAL (label base). Element i is `stride` words wide at base + i*stride*8, the
        ## scalar field at (element base + woff*8). Bounds vs the STATIC element count via `bltu` (a
        ## negative i64 index is a huge unsigned → traps); dropped under `unchecked` (CG-7).
        if not fldidxdone {
          esp := rv_arrname_elem_struct_span(src, ins, inl, a, decls)
          eisla := esp.n != 0 and rv_is_array_local(body_head, src, ins, inl, a)
          eisga := esp.n != 0 and (not eisla) and rv_is_array_global(decls, src, ins, inl)
          eaoff := rv_local_off(body_head, src, ins, inl, pcount, a, decls)
          ## THIS FIELD must be SCALAR (one word): an element struct may now carry a nested aggregate
          ## field, and a one-word `ld` at its offset would silently read only its word 0. A non-scalar
          ## field falls through to the deep-place composition below / the fail-loud default.
          efscal := esp.n != 0 and rv_field_is_scalar(decls, src, esp.s, esp.n, fs, fl, a)
          if efscal and ((eisla and eaoff >= 0) or eisga) {
            fldidxdone = true
            mut estrb := i64(struct_words(decls, src, esp.s, esp.n, a)) * 8
            mut ewofb := i64(field_word_offset(decls, src, esp.s, esp.n, fs, fl, a)) * 8
            mut ebyte := false
            if std_array_elem_byte_tier(decls, src, esp.s, esp.n, a) {
              estrb = i64(layout_elem_stride_bytes(decls, src, esp.s, esp.n, a))
              ewofb = layout_field_offset_bytes(decls, src, esp.s, esp.n, fs, fl, a)
              ebyte = true
            }
            mut enel := 0
            if eisla { enel = rv_array_nel(body_head, src, ins, inl, a) }
            if eisga { enel = rv_alit_nel(rv_global_value(decls, src, ins, inl)) }
            emit_rv_expr(ex_index_idx(base), sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
            if RV_CHK {
              if enel > 0 { push_str(sb, "  li a1, ") ; push_int(sb, enel) ; push_str(sb, "\n  bltu a0, a1, 1f\n  ebreak # bounds\n1:\n") }
            }
            push_str(sb, "  li a1, ") ; push_int(sb, estrb) ; push_str(sb, "\n  mul a0, a0, a1\n")
            if eisla {
              push_str(sb, "  add a2, a0, s0\n  li a1, ") ; push_int(sb, eaoff) ; push_str(sb, "\n  add a2, a2, a1\n")
              if ebyte {
                ftb := field_type_span(decls, src, esp.s, esp.n, fs, fl, a)
                fw := scalar_byte_size(src, ftb.s, ftb.n)
                fsigned := ftb.n != 0 and str_at((src + ftb.s), 1) == "i"
                if fw == 1 and fsigned { push_str(sb, "  lb a0, ") ; push_int(sb, ewofb) ; push_str(sb, "(a2)\n") }
                if fw == 1 and (not fsigned) { push_str(sb, "  lbu a0, ") ; push_int(sb, ewofb) ; push_str(sb, "(a2)\n") }
                if fw == 2 and fsigned { push_str(sb, "  lh a0, ") ; push_int(sb, ewofb) ; push_str(sb, "(a2)\n") }
                if fw == 2 and (not fsigned) { push_str(sb, "  lhu a0, ") ; push_int(sb, ewofb) ; push_str(sb, "(a2)\n") }
                if fw == 4 and fsigned { push_str(sb, "  lw a0, ") ; push_int(sb, ewofb) ; push_str(sb, "(a2)\n") }
                if fw == 4 and (not fsigned) { push_str(sb, "  lwu a0, ") ; push_int(sb, ewofb) ; push_str(sb, "(a2)\n") }
                if fw == 8 { push_str(sb, "  ld a0, ") ; push_int(sb, ewofb) ; push_str(sb, "(a2)\n") }
              }
              if not ebyte { push_str(sb, "  ld a0, ") ; push_int(sb, ewofb) ; push_str(sb, "(a2)\n") }
            }
            if eisga {
              push_str(sb, "  la a2, ") ; lower_layout::push_global_label(sb, decls, src, ins, inl) ; push_str(sb, "\n  add a2, a2, a0\n")
              if ebyte {
                ftb := field_type_span(decls, src, esp.s, esp.n, fs, fl, a)
                fw := scalar_byte_size(src, ftb.s, ftb.n)
                fsigned := ftb.n != 0 and str_at((src + ftb.s), 1) == "i"
                if fw == 1 and fsigned { push_str(sb, "  lb a0, ") ; push_int(sb, ewofb) ; push_str(sb, "(a2)\n") }
                if fw == 1 and (not fsigned) { push_str(sb, "  lbu a0, ") ; push_int(sb, ewofb) ; push_str(sb, "(a2)\n") }
                if fw == 2 and fsigned { push_str(sb, "  lh a0, ") ; push_int(sb, ewofb) ; push_str(sb, "(a2)\n") }
                if fw == 2 and (not fsigned) { push_str(sb, "  lhu a0, ") ; push_int(sb, ewofb) ; push_str(sb, "(a2)\n") }
                if fw == 4 and fsigned { push_str(sb, "  lw a0, ") ; push_int(sb, ewofb) ; push_str(sb, "(a2)\n") }
                if fw == 4 and (not fsigned) { push_str(sb, "  lwu a0, ") ; push_int(sb, ewofb) ; push_str(sb, "(a2)\n") }
                if fw == 8 { push_str(sb, "  ld a0, ") ; push_int(sb, ewofb) ; push_str(sb, "(a2)\n") }
              }
              if not ebyte { push_str(sb, "  ld a0, ") ; push_int(sb, ewofb) ; push_str(sb, "(a2)\n") }
            }
          }
        }
      }
      ## `s.len` on a range-slice local — the runtime length lives in word1 (frame byte offset poff+8).
      mut isslicelen := false
      if bnl != 0 {
        if is_slice_local(body_head, src, bns, bnl, a) {
          if str_at((src + fs), fl) == "len" { isslicelen = true }
        }
      }
      if isslicelen { push_str(sb, "  ld a0, ") ; push_int(sb, poff + 8) ; push_str(sb, "(s0)\n") }
      ## `G.f` / `G.a.b.c` — a SCALAR field of a struct GLOBAL at ANY depth: resolve the cumulative `.data`
      ## word offset (nested structs flattened) and load at LABEL + off*8. Disjoint from local/param paths.
      gtype := rv_gchain_type(e, decls, src, a)
      gwoff := rv_gchain_woff(e, decls, src, a)
      groot := rv_gchain_root(e)
      gchainok := gwoff >= 0 and gtype.n != 0 and ty_is_scalar(gtype.s, gtype.n, decls, src)
      if gchainok {
        push_str(sb, "  la a0, ") ; lower_layout::push_global_label(sb, decls, src, groot.s, groot.n) ; push_str(sb, "\n  ld a0, ") ; push_int(sb, gwoff * 8) ; push_str(sb, "(a0)\n")
      }
      ## `c.v.a` — a SCALAR field of a NESTED struct LOCAL at ANY depth >= 2 (the base is itself a Field).
      ## Resolve the cumulative frame WORD offset (nested structs flattened) through the chain rooted at a
      ## struct local and load at (root frame base + off*8). Gated on the base being a Field → disjoint from
      ## the 1-level localok (which fires only when the base is a Var).
      lroot := rv_gchain_root(e)
      ltype := rv_lchain_type(e, body_head, src, a, decls)
      lwoff := rv_lchain_woff(e, body_head, src, a, decls)
      lrootoff := rv_local_off(body_head, src, lroot.s, lroot.n, pcount, a, decls)
      lchainok := (not stdhandled) and ex_is_field(base) and lwoff >= 0 and lrootoff >= 0 and ltype.n != 0 and ty_is_scalar(ltype.s, ltype.n, decls, src)
      if lchainok { push_str(sb, "  ld a0, ") ; push_int(sb, lrootoff + lwoff * 8) ; push_str(sb, "(s0)\n") }
      ## `pt.f` / `s.len` where the base is an AGGREGATE payload BINDING (§8 piece 3b) at frame offset
      ## `bind_base + 8` — a STRUCT binding reads its field there; a `str` binding reads `.len` at base + 8.
      bagg := rv_bind_agg_span(bind_head, src, bns, bnl, a, decls)
      mut bindaggok := false
      if bagg.n != 0 and struct_decl_of(decls, src, bagg.s, bagg.n) >= 0 and rv_struct_all_scalar(decls, src, bagg.s, bagg.n, a) {
        bindaggok = true
        bwoff := field_word_offset(decls, src, bagg.s, bagg.n, fs, fl, a)
        push_str(sb, "  ld a0, ") ; push_int(sb, bind_base + 8 + bwoff * 8) ; push_str(sb, "(s0)\n")
      }
      if bagg.n != 0 and (not bindaggok) and str_at((src + bagg.s), bagg.n) == "str" and str_at((src + fs), fl) == "len" {
        bindaggok = true
        push_str(sb, "  ld a0, ") ; push_int(sb, bind_base + 8 + 8) ; push_str(sb, "(s0)\n")
      }
      ## DEEP place read — `xs[i].b.c.cx` (a field chain off an array ELEMENT), `xs[i].arr[j]` reached
      ## through a further field, `b.cells[i].m` (an inline `[Struct; N]` FIELD of a struct local). None has
      ## a closed frame-offset formula (the element base is a RUNTIME address), so the address is COMPOSED
      ## hop by hop and the scalar leaf loaded from it. Placed LAST — AFTER every other flag is bound (it
      ## reads them all) — and it signals success through the EXISTING `fldidxdone` ("an index-rooted access
      ## already handled this") so the fail-loud condition below needs no new term. Nested ifs, never one
      ## long `and`-chain binding: that shape stops this fn type-checking under the lean lower.
      if (not stdhandled) and (not localok) and (not paramok) and (not isslicelen) {
        if (not fldidxdone) and (not gchainok) and (not bindaggok) and (not lchainok) {
          if rv_deep_scalar_ok(e, body_head, src, params_head, pcount, a, decls) {
            emit_rv_place_addr(e, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
            if rv_std_idx_path_ok(e, body_head, src, a, decls) {
              dtyb := rv_std_idx_path_ty(e, body_head, src, a, decls)
              rv_std_load_width_a0(scalar_byte_size(src, dtyb.s, dtyb.n), dtyb.n != 0 and str_at((src + dtyb.s), 1) == "i", sb)
            }
            if not rv_std_idx_path_ok(e, body_head, src, a, decls) { push_str(sb, "  ld a0, 0(a0)\n") }
            fldidxdone = true
          }
        }
      }
      ## #2028 — `mk(k).j`: a SCALAR field read straight off a WIDE (SRET) struct-returning CALL, in value
      ## position with NO destination local. Every arm above reads from a frame HOME (a local, a param, a
      ## global, an index) or composes one; an anonymous call result has none, so the read fell to the
      ## fail-loud `ebreak` below — while the ≤8-word twin of this shape is taken by the shared-IR selector
      ## and answers. LP64 delivers a struct wider than the 8-word register budget through the callee's a0
      ## indirect result, so reserve a block in the RV_AGG region (sized by `rv_aggval_words_e`'s Field
      ## arm), hand its base down as the callee's a0 — the same one-shot `emit_rv_sretcall_arg` uses, saved
      ## and restored so a SIBLING read at `mk(k).i + mk(k).j` gets its own distinct block — make the call,
      ## then load the field's word from the block. Fires ONLY where the emitter used to trap (every flag
      ## above false), so nothing that already emits changes shape. A field the word-granular layout cannot
      ## place, a struct whose words the block cannot hold, and a byte-tier result stay a LOUD `ebreak`
      ## that names #2028.
      mut callsretok := false
      if (not stdhandled) and (not localok) and (not paramok) and (not isslicelen) and (not fldidxdone) and (not gchainok) and (not lchainok) and (not bindaggok) {
        csrs := rv_call_ret_sret_span(base, decls, src, a)
        cfw := i64(struct_words(decls, src, csrs.s, csrs.n, a))
        cfoff := field_word_offset(decls, src, csrs.s, csrs.n, fs, fl, a)
        csfok := rv_field_is_scalar(decls, src, csrs.s, csrs.n, fs, fl, a)
        cswg := std_struct_is_word_granular(decls, src, csrs.s, csrs.n, a)
        ## `cfw > 8` is the issue's own fence: at ≤ 8 words the value comes back in a0–a7, so this arm
        ## would be a SECOND, unproven path to a shape the IR selector already answers — and with an enum
        ## field a WRONG one, since such a field's word is the address of its `{disc, payload}` block
        ## (#449). `rv_struct_all_word_scalar` is the same fact read off the field types: every word of
        ## the block must be a plain scalar, so the load below is the value and not an address.
        if csrs.n != 0 and cfw > 8 and csfok and cswg and cfoff >= 0 and
           rv_struct_all_word_scalar(decls, src, csrs.s, csrs.n, a) and
           (RV_AGG + cfw * 8) <= RV_AGG_LIM {
          callsretok = true
          cblk := RV_AGG
          RV_AGG = RV_AGG + cfw * 8
          son := RV_SRET_DST_ON ; sof := RV_SRET_DST ; sid := RV_SRET_DST_IND
          RV_SRET_DST_ON = true ; RV_SRET_DST = cblk ; RV_SRET_DST_IND = false
          emit_rv_expr(base, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
          RV_SRET_DST_ON = son ; RV_SRET_DST = sof ; RV_SRET_DST_IND = sid
          push_str(sb, "  ld a0, ") ; push_int(sb, cblk + cfoff * 8) ; push_str(sb, "(s0)\n")
        }
        ## NO fallback message of its own here: a shape this arm does not take must reach the emitter's
        ## ORIGINAL fail-loud `ebreak # unsupported field access` below, byte for byte (corpus oracle,
        ## byte-for-byte comparison of the captured stream; gate run 47824450057, `test/ambient_io.al`).
      }
      if (not stdhandled) and (not localok) and (not paramok) and (not isslicelen) and (not fldidxdone) and (not gchainok) and (not lchainok) and (not bindaggok) and (not callsretok) { push_str(sb, "  ebreak # unsupported field access\n") }
    }
    ## `v.(f)` (Expr::CompField) — a member access named by the comptime field-unroll loop var `f`. When
    ## `f` is the active loop var (RV_CF_VAR set), reduce to a scalar field READ of `v` at the CURRENT field
    ## (RV_CF_FLD name span): a struct LOCAL reads at (frame base + field word offset); a struct PARAM
    ## (by-reference, T substituted) loads the addr then dereferences. Flat standalone ifs.
    Expr::CompField(base, idx) => {
      cvn_s := ex_var_ns(idx)
      cvn_l := ex_var_nl(idx)
      cfactive := RV_CF_VAR_L != 0 and cvn_l != 0 and streq(src, cvn_s, cvn_l, RV_CF_VAR_S, RV_CF_VAR_L)
      cfs := RV_CF_FLD_S
      cfl := RV_CF_FLD_L
      cbns := ex_var_ns(base)
      cbnl := ex_var_nl(base)
      cstys := rv_local_struct_ns(body_head, src, cbns, cbnl, a)
      cstyn := rv_local_struct_nl(body_head, src, cbns, cbnl, a)
      cpoff := rv_local_off(body_head, src, cbns, cbnl, pcount, a, decls)
      ## The comptime projection asks whether the field's VALUE is a scalar, not whether it occupies one
      ## word (#1056). Shared with wasm and aarch64.
      clocalok := cfactive and cbnl != 0 and cstyn != 0 and cpoff >= 0 and rv_comp_field_is_scalar(decls, src, cstys, cstyn, cfs, cfl, a)
      cpidx := param_find(params_head, src, cbns, cbnl, a)
      cpstys := rv_param_struct_ns(params_head, src, cbns, cbnl, a, decls)
      cpstyn := rv_param_struct_nl(params_head, src, cbns, cbnl, a, decls)
      cparamok := cfactive and (not clocalok) and cpidx >= 0 and cpstyn != 0 and rv_struct_all_scalar(decls, src, cpstys, cpstyn, a)
      if clocalok {
        cwoff := field_word_offset(decls, src, cstys, cstyn, cfs, cfl, a)
        push_str(sb, "  ld a0, ") ; push_int(sb, cpoff + cwoff * 8) ; push_str(sb, "(s0)\n")
      }
      if cparamok {
        cwoff := field_word_offset(decls, src, cpstys, cpstyn, cfs, cfl, a)
        push_str(sb, "  ld t1, ") ; push_int(sb, 16 + cpidx * 8) ; push_str(sb, "(s0)\n  ld a0, ") ; push_int(sb, cwoff * 8) ; push_str(sb, "(t1)\n")
      }
      if (not clocalok) and (not cparamok) { push_str(sb, "  ebreak # unsupported comptime-field access\n") }
    }
    ## `ptr(<place>)` — the ADDRESS of a SCALAR place into a0 (spec MEM-7/MEM-8, scoped reference). A
    ## scalar frame local / by-value scalar param → `addi a0, s0, voff` (the slot's address); a mutable
    ## scalar module global → its `.data` label (`la`). A STRUCT/ARRAY-local place (isagg) is struct-
    ## through-pointer — DEFERRED, fail-loud (`ebreak`). Any non-Var inner also fail-loud. Mirrors the Var
    ## value path's PARAM > GLOBAL > LOCAL resolution (flat standalone ifs), taking the address.
    Expr::AddrOf(inner) => {
      ins := ex_var_ns(inner)
      inl := ex_var_nl(inner)
      isstruct := rv_local_struct_nl(body_head, src, ins, inl, a) != 0
      isarray := rv_is_array_local(body_head, src, ins, inl, a)
      isagg := isstruct or isarray
      pidx := param_find(params_head, src, ins, inl, a)
      isglob := rv_is_global(decls, src, ins, inl, a)
      mut voff := rv_local_off(body_head, src, ins, inl, pcount, a, decls)
      if pidx >= 0 { voff = 16 + pidx * 8 }
      mut outscalar := false
      if pidx >= 0 { if rv_param_out_scalar(params_head, src, decls, pidx) { outscalar = true } }
      useframe := inl != 0 and (not isagg) and (not outscalar) and ((pidx >= 0) or (voff >= 0 and (not isglob)))
      useglob := inl != 0 and (not isagg) and (not useframe) and isglob
      if outscalar { push_str(sb, "  ld a0, ") ; push_int(sb, voff) ; push_str(sb, "(s0)\n") }
      if useframe { push_str(sb, "  addi a0, s0, ") ; push_int(sb, voff) ; push_str(sb, "\n") }
      if useglob { push_str(sb, "  la a0, ") ; lower_layout::push_global_label(sb, decls, src, ins, inl) ; push_str(sb, "\n") }
      if (not outscalar) and (not useframe) and (not useglob) { push_str(sb, "  ebreak # unresolved address-of place\n") }
    }
    ## `deref(<scalar ptr>)` — LOAD one word through the pointer. Pointer value → a0, then `ld a0, 0(a0)`.
    ## SCALAR only: a struct-through-pointer read is `deref(p).field` = `Field(Deref(p), …)` (Field arm);
    ## a whole-struct `deref(p)` copy is DEFERRED (multi-word). This arm never sees those.
    ## Issue #441 — the load NARROWS to the pointee width when the pointer came from a preserved
    ## `bitcast(ptr(<sub-word scalar>), …)`, either as this operand or through a local bound from one
    ## (`lower_layout` owns that recovery for both non-x86 backends). Every other pointer answers 8 and
    ## keeps the byte-identical `ld a0, 0(a0)`. Without this the pointer identity added to the `Bitcast`
    ## arm would read EIGHT bytes where one was meant — a wrong value where there had been a trap.
    Expr::Deref(inner) => {
      emit_rv_expr(inner, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
      rv_std_load_width_a0(deref_bitcast_pointee_bytes(inner, body_head, src), deref_bitcast_pointee_signed(inner, body_head, src), sb)
    }
    Expr::Bin(op, l, r) => {
      ## Stdlib §2.6 BARE AGGREGATE COMPARISON — fail loud BEFORE the operands are materialized. Each
      ## operand word is an aggregate base address (struct/array/slice param) or an enum's word-0
      ## discriminant, so the compare below answers on the wrong bits. The `ebreak` traps first;
      ## everything after it is dead. See `rv_is_agg_cmp` for why routing is not an option here.
      if rv_is_agg_cmp(e, body_head, src, a, params_head, decls) { push_str(sb, "  ebreak # bare aggregate comparison needs structural eq/lt (Stdlib 2.6)\n") }
      emit_rv_expr(l, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
      push_str(sb, "  addi sp, sp, -16\n  sd a0, 0(sp)\n")
      emit_rv_expr(r, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
      push_str(sb, "  mv a1, a0\n")
      push_str(sb, "  ld a0, 0(sp)\n  addi sp, sp, 16\n")
      iscmp := ex_is_cmp_op(op)
      mut isflt := false
      if rv_is_float_expr(e, body_head, src, a, params_head, decls, 0) { isflt = true }
      mut isfcmp := false
      if rv_is_float_cmp(e, body_head, src, a, params_head, decls) { isfcmp = true }
      ## Boolean `not` — the parser yields `Bin(42, operand, Num(0))` (the right slot is a DUMMY, so
      ## the operand is evaluated exactly once and a1 already holds 0). a0 := (a0 == 0), the riscv64
      ## dual of the x86_64 `cmpq $0 / sete` and wat's `i64.eqz`. It must gate the three arms below:
      ## 42 is not a `ex_is_cmp_op` kind and `not (0.0 < x)` reads FLOAT through `rv_is_float_expr`, so it
      ## would otherwise land in the FP-arith arm, and `rv_emit_arith`'s `known` test would `ebreak`.
      isnot := op == 42
      if isnot { push_str(sb, "  seqz a0, a0\n") }
      if iscmp and isfcmp and (not isnot) { rv_emit_fcmp(op, sb) }
      if iscmp and (not isfcmp) and (not isnot) { rv_emit_cmp(op, rv_cmp_unsigned(l, r, params_head, body_head, src, a), sb) }
      ## docs/ir.md §3.8.5 — the census row for this ordering's signedness (only when fd 97 is open).
      if iscmp and (not isfcmp) and (not isnot) and (op == 24 or op == 25 or op == 26 or op == 27) and ir::sign_open() {
        ir::sign_row("riscv64", op, l, r, src, not rv_cmp_unsigned(l, r, params_head, body_head, src, a))
      }
      if (not iscmp) and isflt and (not isnot) {
        ## FLOAT arithmetic: bits in a0/a1 → ft0/ft1, FP op, bits back to a0. Detect on the whole Bin `e`
        ## (destructured operands mis-lower through the detector). `+`/`-`/`*`/`/` only.
        push_str(sb, "  fmv.d.x ft0, a0\n  fmv.d.x ft1, a1\n")
        if op == 16 { push_str(sb, "  fadd.d ft0, ft0, ft1\n") }
        if op == 17 { push_str(sb, "  fsub.d ft0, ft0, ft1\n") }
        if op == 18 { push_str(sb, "  fmul.d ft0, ft0, ft1\n") }
        if op == 19 { push_str(sb, "  fdiv.d ft0, ft0, ft1\n") }
        push_str(sb, "  fmv.x.d a0, ft0\n")
      }
      if (not iscmp) and (not isflt) and (not isnot) {
        dl := lower_layout::operand_signed(l, params_head, body_head, decls, src, a)
        dr := lower_layout::operand_signed(r, params_head, body_head, decls, src, a)
        ## #964 — the rule and its reason are written out in `aarch64.al`: `/ %` read sema's RECORD of
        ## the operator (`lower_layout::ir_arith_signed`, docs/ir.md §3.8 e3) as x86_64 does. The shape
        ## query proved nothing about a literal-only `Bin` dividend and answered unsigned — a silent wrong
        ## value. `+ - *` keep the shape query until #943 closes, as on x86_64.
        mut dsigned := dl or dr
        if op == 19 or op == 29 {
          sg := lower_layout::ir_arith_sg_soft(e, l, r, src)
          if ir::vs_signed(sg) { dsigned = true }
          if ir::vs_unsigned(sg) { dsigned = false }
        }
        ## #1268 — `+ - *` read sema's record where it NAMES an integer type and keep the shape verdict
        ## everywhere else: the one decision x86_64 makes (`lower_layout::ir_arith_signed_or`, #943). A
        ## literal-only `5 - 6` whose context sema gave `i64` is a signed subtraction, never a borrow.
        if op == 16 or op == 17 or op == 18 { dsigned = lower_layout::ir_arith_signed_or(e, dl or dr) }
        if op == 19 or op == 29 { ir::sign_row("riscv64", op, l, r, src, dsigned) }
        ## NARROW-WIDTH WRAP (§4 value model): truncate a narrow-typed (uN/iN, N<64) +/-/* result.
        ## Computed BEFORE the arith so the checked overflow guard (native-width only) can skip a narrow op.
        mut nw := ""
        if op == 16 or op == 17 or op == 18 {
          nw = lower_layout::operand_narrow(l, params_head, body_head, src)
          if nw == "" { nw = lower_layout::operand_narrow(r, params_head, body_head, src) }
        }
        ## The narrow signed DIVIDEND's own minimum for the `MIN / -1` guard (#606); 0 for a native
        ## or unsigned width, which keeps the emitter's previous native-width bytes. Kept out of
        ## `nw` above because `nw` also selects the value-model wrap, which division does not need.
        mut dvmin : i64 = 0
        if op == 19 {
          mut dvn := lower_layout::operand_narrow(l, params_head, body_head, src)
          if dvn == "" { dvn = lower_layout::operand_narrow(r, params_head, body_head, src) }
          dvmin = narrow_signed_min(dvn)
        }
        ## A `0` on the left omits a guard only where the operation has no overflow member — the one
        ## decision `ir::zero_left_no_overflow` (#1049): a signed negation keeps it at every width.
        zskip := zero_left_guard_skip(i64(op), l, dsigned)
        rv_emit_arith(op, dsigned, (nw != "") or zskip, dvmin, sb)
        if nw != "" {
          if RV_CHK and (not zskip) { rv_emit_narrow_trap(nw, sb) }
          rv_emit_narrow(nw, sb)
        }
        ## narrow `~`/`^`: mask the xor result to the operand width (the `x^(-1)` desugar carries 64-bit
        ## ones, so a narrow `~` would otherwise keep the high bits). Same-width `^` = identity mask.
        if op == 36 {
          mut xw := lower_layout::operand_narrow(l, params_head, body_head, src)
          if xw == "" { xw = lower_layout::operand_narrow(r, params_head, body_head, src) }
          if xw != "" { rv_emit_narrow(xw, sb) }
        }
      }
    }
    Expr::If(c, th, el) => {
      id := rv_next_label()
      emit_rv_expr(c, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
      push_str(sb, "  beqz a0, .Lelse") ; push_int(sb, id) ; push_str(sb, "\n")
      emit_rv_expr(th, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
      push_str(sb, "  j .Lend") ; push_int(sb, id) ; push_str(sb, "\n")
      push_str(sb, ".Lelse") ; push_int(sb, id) ; push_str(sb, ":\n")
      emit_rv_expr(el, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
      push_str(sb, ".Lend") ; push_int(sb, id) ; push_str(sb, ":\n")
    }
    Expr::Call(cs, cl, nargs, args_head) => {
      nm := lower_layout::intrinsic_callee(decls, src, cs, cl)   ## #1434: a program-declared `len`/`shl`/… is its own call
      srs_call := rv_call_ret_sret_span(e, decls, src, a)
      ers_call := rv_call_ret_enum_sret_span(e, decls, src, a)
      direct_sretcall := srs_call.n != 0 or ers_call.n != 0
      ## print/println whose FIRST arg is a string literal → template emission (a plain literal has no
      ## `{}` holes). Runs → write syscalls; holes → arg via __print_u64; println → trailing newline.
      mut sarg := unchecked bitcast(ptr(Expr), 0)
      match args_head { Some(args_headq) => { ga0 := deref(arg_p(args_headq)) ; sarg = ga0.e }; None => {} }
      ispln := nm == "println"
      isprint := (nm == "print" or ispln) and arg_any(args_head) and expr_is_str_lit(sarg)
      isconv := scalar_name_is_int_conv(nm)
      mut isfconv := false
      if nm == "f64" { isfconv = true }
      if nm == "f32" { isfconv = true }
      if isprint {
        emit_rv_print_template(sb, a, src, expr_str_lit_ns(sarg), expr_str_lit_nl(sarg), expr_str_lit_label(sarg), ispln, args_head, params_head, pcount, body_head, decls, bind_head, bind_base)
      } else if (isconv or isfconv) and arg_any(args_head) {
        ## CONVERSION `uN(x)`/`iN(x)`/`fN(x)` — value bits in a0; FP conversions round-trip via an f-reg.
        ## int→float `fcvt.d.l` (signed, matching x86 cvtsi2sd); float→int `fcvt.lu.d`/`fcvt.l.d` (rtz,
        ## truncating; range/NaN-guarded when checked, #1374) + the width narrow; int→int the plain narrow.
        gc0 := deref(arg_at(args_head, "argument list ended early"))
        argisf := rv_is_float_expr(gc0.e, body_head, src, a, params_head, decls, 0)
        emit_rv_expr(gc0.e, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
        if isfconv {
          if not argisf { push_str(sb, "  fcvt.d.l ft0, a0\n  fmv.x.d a0, ft0\n") }
        } else {
          if argisf {
            push_str(sb, "  fmv.d.x ft0, a0\n")
            if RV_CHK { rv_emit_f2i_guard(nm, sb) }
            if str_at((src + cs), 1) == "u" { push_str(sb, "  fcvt.lu.d a0, ft0, rtz\n") } else { push_str(sb, "  fcvt.l.d a0, ft0, rtz\n") }
            rv_emit_narrow(nm, sb)
          } else {
            rv_emit_narrow(nm, sb)
          }
        }
      } else if nm == "asm" and arg_any(args_head) and expr_is_str_lit(sarg) {
        ## `asm("<GAS>", op…)` raw escape (spec ch.80 §4/§11): emit the RV64-GAS template with the
        ## positional-`{i}` scheme — each `{i}` → the bare decimal value of operand `i` (a comptime IMMEDIATE;
        ## RV64 immediates are bare, e.g. `li a0, {0}` with `42` → `li a0, 42`). Register operands would need
        ## RV64 register-name exemption in `check` — a follow-up; immediate-only here.
        ss := expr_str_lit_ns(sarg)
        sl := expr_str_lit_nl(sarg)
        push_str(sb, "  ")
        mut j : usize = 0
        while j < sl {
          c := str_at((src + ss + j), 1)
          d0 := if j + 1 < sl { dec_digit_val(str_at((src + ss + j + 1), 1)) } else { -1 }
          if c == "{" and d0 >= 0 {
            mut k := j + 1
            mut idx : usize = 0
            while k < sl and dec_digit_val(str_at((src + ss + k), 1)) >= 0 { idx = idx * 10 + usize(dec_digit_val(str_at((src + ss + k), 1))) ; k = k + 1 }
            oe := rv_arg_at(args_head, idx + 1, a)
            push_int(sb, ex_value_init(oe, decls, src))
            if k < sl and str_at((src + ss + k), 1) == "}" { k = k + 1 }
            j = k
          } else {
            push_str(sb, c)
            j += 1
          }
        }
        push_str(sb, "\n")
      } else if lower::is_shift_intrinsic_call(cs, cl, nargs, args_head, decls, src, a) {
        ## bit shift/rotate ops (OP-6): eval v -> a0 (pushed), count -> a1, then the op. `shr` picks
        ## `srl`(logical)/`sra`(arithmetic) by the value's signedness (rv_operand_signed). RV64I (base) has
        ## NO rotate insn (that is the Zbb ext), so rotate is EMULATED: rotr(v,n) = (v>>n)|(v<<(64-n)),
        ## rotl(v,n) = (v<<n)|(v>>(64-n)), via srl/sll + a `64-n` count in t1 and t0/t2 scratch. A SHIFT count
        ## n>=64 is a checked over-width trap (ebreak; I11), dropped under `unchecked` (RV_CHK false); rotation
        ## is total (RV64 masks the count mod 64). Native-64 operands (narrow-width masking = follow-up).
        ## #1434 — the callee TEXT alone is not enough: a program that DECLARES `shl`/`shr`/`rotl`/`rotr`
        ## is calling that declaration (Grammar §2.3: not keywords; Declarations §6.1: the inner wins), and
        ## reading argument 1 of a one-argument call dereferences `arg_expr_at`'s null answer. The same
        ## predicate the x86_64 emitter asks, reached the way this module already reaches
        ## `lower::call_ret_ty_span`. An undeclared shift still takes the intrinsic path below.
        rsv := arg_expr_at(args_head, 0, a)
        rsn := arg_expr_at(args_head, 1, a)
        emit_rv_expr(rsv, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
        push_str(sb, "  addi sp, sp, -16\n  sd a0, 0(sp)\n")
        emit_rv_expr(rsn, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
        push_str(sb, "  mv a1, a0\n  ld a0, 0(sp)\n  addi sp, sp, 16\n")
        rssigned := lower_layout::operand_signed(rsv, params_head, body_head, decls, src, a)
        if nm == "shr" { ir::sign_row("riscv64", 0, rsv, rsn, src, rssigned) }
        ## A SUB-WORD operand bounds the count by ITS width (Concurrency §6.1) and its result is
        ## narrowed back to that width — the x86_64 `emit_shift_width_guard`/`_narrow_result` dual (#683).
        rsnw := lower_layout::operand_narrow(rsv, params_head, body_head, src)
        if RV_CHK and (nm == "shl" or nm == "shr") {
          push_str(sb, "  li t0, ") ; push_int(sb, lower_layout::shift_width_bits(rsnw)) ; push_str(sb, "\n  bltu a1, t0, 1f\n  ebreak # shift_range\n1:\n")
        }
        if nm == "shl" { push_str(sb, "  sll a0, a0, a1\n") }
        if nm == "shr" and rssigned { push_str(sb, "  sra a0, a0, a1\n") }
        if nm == "shr" and (not rssigned) { push_str(sb, "  srl a0, a0, a1\n") }
        if nm == "shl" or nm == "shr" { rv_emit_narrow(rsnw, sb) }
        if nm == "rotr" { push_str(sb, "  srl t0, a0, a1\n  li t1, 64\n  sub t1, t1, a1\n  sll t2, a0, t1\n  or a0, t0, t2\n") }
        if nm == "rotl" { push_str(sb, "  sll t0, a0, a1\n  li t1, 64\n  sub t1, t1, a1\n  srl t2, a0, t1\n  or a0, t0, t2\n") }
      } else if nm == "len" and arg_any(args_head) and rv_len_recv_slice(sarg, params_head, src, body_head, decls, a) {
        ## `s.len()` (UFCS-desugared to `Call("len", [s])`) on a slice receiver — the runtime length. A slice
        ## PARAM holds a POINTER to the `{ptr,len}` block, so len = word1 = `8(block)` (DOUBLE deref); a local
        ## VIEW holds `{ptr,len}` inline, so len = word1 at `aoff+8(s0)`.
        rns := ex_var_ns(sarg)
        rnl := ex_var_nl(sarg)
        pidxL := param_find(params_head, src, rns, rnl, a)
        mut isparam := false
        if pidxL >= 0 { if rv_slice_param_scalar(params_head, src, rns, rnl, a, decls) { isparam = true } }
        aoffL := rv_local_off(body_head, src, rns, rnl, pcount, a, decls)
        if isparam { push_str(sb, "  ld t1, ") ; push_int(sb, 16 + pidxL * 8) ; push_str(sb, "(s0)\n  ld a0, 8(t1)\n") }
        if (not isparam) and aoffL >= 0 { push_str(sb, "  ld a0, ") ; push_int(sb, aoffL + 8) ; push_str(sb, "(s0)\n") }
        if (not isparam) and aoffL < 0 { push_str(sb, "  ebreak # unresolved slice length\n") }
      } else if gen_call_ok(decls, src, cs, cl) {
        ## GENERICS (§8 mono): route a generic call to its monomorphized instance `<fn>__<tag>`. Resolve
        ## the type-arg (SAME resolution the collector used, so the emitted label matches a defined
        ## instance) and RECORD it (rv_inst_add). An EXPLICIT type-arg (argc == arity) is ERASED from the
        ## runtime args. Scalar value args ride a0.. positionally. Unresolved → fail-loud ebreak.
        gi := generic_gi(decls, src, cs, cl)
        rv_resolve_typearg(decls, src, gi, args_head, params_head, a)
        tas := RV_TA_S
        tan := RV_TA_N
        if tan == 0 {
          push_str(sb, "  ebreak # generic call: unresolved type-arg\n")
        } else {
          rv_inst_add(src, usize(gi), tas, tan)
          gd := deref(decl_get(decls, usize(gi)))
          argc := arg_list_count(args_head, a)
          ## ERASE the comptime type-arg(s) when passed explicitly (argc == arity): a LEADING RUN erases
          ## source indices [0, lead); a single NON-LEADING type-param erases its one position.
          mut erase_lead : usize = 0
          mut erase_one := usize(argc) + 1
          if argc == i64(gd.arity) {
            cntc := decl_tparam_count(gd, src)
            leadc := decl_leading_tparam_run(gd, src)
            if cntc == leadc { erase_lead = usize(leadc) }
            if cntc == 1 and leadc == 0 { erase_one = usize(decl_tparam_pos(gd, src)) }
          }
          gwide := direct_sretcall
          sret_on_g := RV_SRET_DST_ON
          sret_ind_g := RV_SRET_DST_IND
          sret_dst_g := RV_SRET_DST
          sret_dst0_g := RV_SRET_DST
          if gwide { RV_SRET_DST_ON = false ; RV_SRET_DST_IND = false }
          mut gparams := gd.params_head
          mut gskip := erase_lead
          loop {
            if gskip <= 0 { break }
            match gparams { Some(gpq) => { gpm := deref(param_p(gpq)) ; gparams = gpm.next ; gskip = gskip - 1 }; None => { break } }
          }
          mut gkeep := i64(0)
          mut gkc : usize = 0
          mut gk : Option(ptr(mut Arg)) = args_head
          loop { match gk { Some(gkq) => { gka := deref(arg_p(gkq)) ; if gkc >= erase_lead and gkc != erase_one { gkeep = gkeep + 1 } ; gkc = gkc + 1 ; gk = gka.next }; None => { break } } }
          mut gstacksz := 0
          if gwide { gstacksz = ((gkeep * 8 + 15) / 16) * 16 ; if gstacksz > 0 { push_str(sb, "  addi sp, sp, -") ; push_int(sb, gstacksz) ; push_str(sb, "\n") } }
          ## push each kept VALUE arg → the stack; a struct/enum LITERAL is materialized into an RV_AGG
          ## block and passed BY REFERENCE (its address in a0); a struct/array LOCAL by-ref (s0+off);
          ## scalar args ride a0 directly. FLAT separate ifs inside the guard.
          mut nv := i64(0)
          mut gstackk := 0
          mut gpush := 0
          mut g : Option(ptr(mut Arg)) = args_head
          mut gidx : usize = 0
          loop {
            match g {
              Some(gq) => {
                ga := deref(arg_p(gq))
                keeparg := gidx >= erase_lead and gidx != erase_one
                if keeparg {
                  gavns := ex_var_ns(ga.e)
                  gavnl := ex_var_nl(ga.e)
                  gisarr := gavnl != 0 and rv_is_array_local(body_head, src, gavns, gavnl, a)
                  gisstruct := (not gisarr) and gavnl != 0 and rv_local_struct_nl(body_head, src, gavns, gavnl, a) != 0
                  isslit := expr_is_struct_lit(ga.e)
                  iselit := (not isslit) and expr_is_enum_lit(ga.e)
                  iscallret := (not isslit) and (not iselit) and rv_call_ret_struct_span(ga.e, decls, src, a).n != 0
                  isenumret := (not isslit) and (not iselit) and (not iscallret) and rv_call_ret_enum_span(ga.e, decls, src, a).n != 0
                  issretarg := (not isslit) and (not iselit) and (not iscallret) and (not isenumret) and rv_call_ret_sret_span(ga.e, decls, src, a).n != 0
                  isesretarg := (not isslit) and (not iselit) and (not iscallret) and (not isenumret) and (not issretarg) and rv_call_ret_enum_sret_span(ga.e, decls, src, a).n != 0
                  gislice := gavnl != 0 and is_slice_local(body_head, src, gavns, gavnl, a)
                  ## an ENUM LOCAL is by-reference too (the instance's enum param slot holds a POINTER to the
                  ## {disc, payload…} block). riscv64 lacked the aarch64 generic branch's `gisenum`, so the
                  ## local's word 0 — the DISCRIMINANT — went down as the pointer and the instance
                  ## dereferenced it: SIGSEGV on `eq(E, a5, a5)` (comptime_enum_eq, #683).
                  gisenum := (not gisarr) and (not gisstruct) and (not gislice) and gavnl != 0 and rv_local_enum_nl(body_head, src, gavns, gavnl, a) != 0
                  isaggref := (not isslit) and (not iselit) and (not iscallret) and (not isenumret) and (not issretarg) and (not isesretarg) and (gisarr or gisstruct or gislice or gisenum)
                  isplain := (not isslit) and (not iselit) and (not iscallret) and (not isenumret) and (not issretarg) and (not isesretarg) and (not isaggref)
                  if isslit { emit_rv_aggval_arg(ga.e, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base) }
                  if iselit { emit_rv_enumval_arg(ga.e, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base) }
                  if iscallret { emit_rv_callret_arg(ga.e, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base) }
                  if isenumret { emit_rv_enumret_arg(ga.e, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base) }
                  if issretarg { emit_rv_sretcall_arg(ga.e, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base) }
                  if isesretarg { emit_rv_enumsret_arg(ga.e, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base) }
                  if isaggref { gaoff := rv_local_off(body_head, src, gavns, gavnl, pcount, a, decls) ; push_str(sb, "  addi a0, s0, ") ; push_int(sb, gaoff) ; push_str(sb, "\n") }
                  if isplain { emit_rv_expr(ga.e, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base) }
                  if gwide {
                    gfb := rv_float_params_before(gparams, src, nv, a)
                    gif := rv_param_is_float(gparams, src, nv, a)
                    mut gcls := nv - gfb
                    if gif { gcls = gfb }
                    if not gif { gcls = gcls + 1 }
                    if gcls >= 8 { push_str(sb, "  sd a0, ") ; push_int(sb, gpush * 16 + gstackk * 8) ; push_str(sb, "(sp)\n") ; gstackk = gstackk + 1 }
                    if gcls < 8 { push_str(sb, "  addi sp, sp, -16\n  sd a0, 0(sp)\n") ; gpush = gpush + 1 }
                  }
                  if not gwide { push_str(sb, "  addi sp, sp, -16\n  sd a0, 0(sp)\n") }
                  nv = nv + 1
                }
                gidx = gidx + 1
                g = ga.next
              }
              None => { break }
            }
          }
          if not gwide {
            mut ai := nv - 1
            while ai >= 0 { push_str(sb, "  ld a") ; push_int(sb, ai) ; push_str(sb, ", 0(sp)\n  addi sp, sp, 16\n") ; ai = ai - 1 }
          }
          if gwide {
            mut gri := argc - 1
            while gri >= 0 {
              grkeep := gri >= i64(erase_lead) and usize(gri) != erase_one
              if grkeep {
                mut gruntime := gri
                if erase_lead > 0 { gruntime = gruntime - i64(erase_lead) }
                if erase_one <= usize(gri) { gruntime = gruntime - 1 }
                grfb := rv_float_params_before(gparams, src, gruntime, a)
                grif := rv_param_is_float(gparams, src, gruntime, a)
                mut grcls := gruntime - grfb
                if grif { grcls = grfb }
                if not grif { grcls = grcls + 1 }
                if grcls < 8 and grif { push_str(sb, "  ld t1, 0(sp)\n  addi sp, sp, 16\n  fmv.d.x fa") ; push_int(sb, grfb) ; push_str(sb, ", t1\n") }
                if grcls < 8 and (not grif) { push_str(sb, "  ld a") ; push_int(sb, grcls) ; push_str(sb, ", 0(sp)\n  addi sp, sp, 16\n") }
              }
              gri = gri - 1
            }
          }
          if gwide and sret_on_g and (not sret_ind_g) { push_str(sb, "  addi a0, s0, ") ; push_int(sb, sret_dst_g) ; push_str(sb, "\n") }
          if gwide and sret_on_g and sret_ind_g { push_str(sb, "  ld a0, ") ; push_int(sb, sret_dst_g) ; push_str(sb, "(s0)\n") }
          if gwide and (not sret_on_g) { push_str(sb, "  ebreak # generic call: wide return with no sret destination\n") }
          ## INLINE `call <fn>__<tag>` (same reason the def label is inline — no span-through-params helper).
          push_str(sb, "  call ")
          push_str(sb, str_at((src + gd.name_start), gd.name_len))
          push_str(sb, "__")
          if str_at((src + tas), 1) == "[" {
            push_str(sb, "Array_")
            mut cadep := 0
            mut casemi := tas + 1
            mut cap := tas + 1
            mut cago := true
            while cago and cap < tas + tan {
              cac := str_at((src + cap), 1)
              if cac == "(" or cac == "[" { cadep = cadep + 1 }
              else if (cac == ")" or cac == "]") and cadep > 0 { cadep = cadep - 1 }
              else if cac == ";" and cadep == 0 { casemi = cap ; cago = false }
              cap = cap + 1
            }
            mut caes := tas + 1
            while caes < casemi and str_at((src + caes), 1) == " " { caes = caes + 1 }
            mut caet := casemi
            while caet > caes and str_at((src + caet - 1), 1) == " " { caet = caet - 1 }
            push_str(sb, str_at((src + caes), caet - caes))
            push_str(sb, "_")
            mut calp := casemi + 1
            while calp < tas + tan {
              calc := str_at((src + calp), 1)
              if calc != " " and calc != "]" { push_str(sb, calc) }
              calp = calp + 1
            }
          } else if str_at((src + tas), 1) == "(" {
            push_str(sb, "Tuple")
            mut cdepth := 0
            mut ccs := tas + 1
            mut cp := tas + 1
            mut cgo := true
            while cgo {
              cc := str_at((src + cp), 1)
              csep := cc == "," and cdepth == 0
              cend := cc == ")" and cdepth == 0
              if cc == "(" or cc == "[" { cdepth = cdepth + 1 }
              else if (cc == ")" or cc == "]") and cdepth > 0 { cdepth = cdepth - 1 }
              if csep or cend {
                mut b1 := ccs
                while b1 < cp and str_at((src + b1), 1) == " " { b1 = b1 + 1 }
                mut b2 := cp
                while b2 > b1 and str_at((src + b2 - 1), 1) == " " { b2 = b2 - 1 }
                push_str(sb, "_")
                push_str(sb, str_at((src + b1), b2 - b1))
                ccs = cp + 1
              }
              if cend { cgo = false }
              cp = cp + 1
            }
          } else {
            push_str(sb, str_at((src + tas), tan))
          }
          if RV_TA_N2 != 0 { push_str(sb, "__") ; push_str(sb, str_at((src + RV_TA_S2), RV_TA_N2)) }
          if RV_TA_N3 != 0 { push_str(sb, "__") ; push_str(sb, str_at((src + RV_TA_S3), RV_TA_N3)) }
          push_str(sb, "\n")
          if gwide and gstacksz > 0 { push_str(sb, "  addi sp, sp, ") ; push_int(sb, gstacksz) ; push_str(sb, "\n") }
          if gwide { RV_SRET_DST_ON = sret_on_g ; RV_SRET_DST_IND = sret_ind_g ; RV_SRET_DST = sret_dst0_g }
        }
      } else if rv_bound_lambda(body_head, src, cs, cl, decls) >= 0 {
        td := deref(decl_get(decls, usize(rv_bound_lambda(body_head, src, cs, cl, decls))))
        mut bad := arg_list_count(args_head, a) > 8
        if not ty_is_scalar(td.ret_ts, td.ret_tl, decls, src) { bad = true }
        if scalar_name_is_float(src, td.ret_ts, td.ret_tl) { bad = true }
        mut pp := td.params_head
        loop {
          match pp {
            Some(ppq) => {
              pm := deref(param_p(ppq))
              if pm.pmode != 0 or (not ty_is_scalar(pm.ts, pm.tl, decls, src)) or scalar_name_is_float(src, pm.ts, pm.tl) { bad = true }
              pp = pm.next
            }
            None => { break }
          }
        }
        mut fg : Option(ptr(mut Arg)) = args_head
        loop { match fg { Some(fgq) => { fa := deref(arg_p(fgq)) ; if rv_is_float_expr(fa.e, body_head, src, a, params_head, decls, 0) { bad = true } ; fg = fa.next }; None => { break } } }
        if bad {
          push_str(sb, "  ebreak # local lambda direct call supports <=8 integer scalar args/return\n")
        } else {
          mut g : Option(ptr(mut Arg)) = args_head
          loop { match g { Some(gq) => { ga := deref(arg_p(gq)) ; emit_rv_expr(ga.e, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base) ; push_str(sb, "  addi sp, sp, -16\n  sd a0, 0(sp)\n") ; g = ga.next }; None => { break } } }
          mut n := arg_list_count(args_head, a)
          while n > 0 { n = n - 1 ; push_str(sb, "  ld a") ; push_int(sb, n) ; push_str(sb, ", 0(sp)\n  addi sp, sp, 16\n") }
          push_str(sb, "  call ") ; rv_emit_lambda_label(sb, src, td.mod_start, td.mod_len, td.name_start) ; push_str(sb, "\n")
        }
      } else if not rv_callee_defined(decls, src, cs, cl, a) {
        ## The trap NAMES what it could not resolve (slice 0's rule, and #979 B) — see aarch64.al.
        push_str(sb, "  ebreak # undefined/builtin callee ")
        push_str(sb, str_at((src + cs), cl))
        push_str(sb, "\n")
      } else if arg_list_count(args_head, a) > 8 or (direct_sretcall and arg_list_count(args_head, a) > 7) {
        ## >8 args of a class (LP64D): first 8 int in a0-a7, first 8 float in fa0-fa7 (independent
        ## counters); an arg whose class index reaches 8 overflows to the outgoing stack block. Stack
        ## slots are class-agnostic raw 8-byte words (the value model carries a float's bits in a GPR).
        ## Overflow args go at k*8(sp); register args use the push-to-scratch / pop dance, skipping them.
        n := arg_list_count(args_head, a)
        sretcall_over := direct_sretcall
        mut ashift_over := 0
        if sretcall_over { ashift_over = 1 }
        sret_on_over := RV_SRET_DST_ON
        sret_ind_over := RV_SRET_DST_IND
        sret_dst_over := RV_SRET_DST
        RV_SRET_DST_ON = false
        RV_SRET_DST_IND = false
        cparams := rv_callee_params(decls, src, cs, cl)
        ## a struct-LITERAL or struct-RETURNING-CALL arg needs the RV_AGG by-reference materialization, which
        ## the >8-arg overflow path does NOT perform. Trap FIRST (loud, never silent); the corpus has none.
        mut aggarg := false
        mut gsc : Option(ptr(mut Arg)) = args_head
        loop { match gsc { Some(gscq) => { gsa := deref(arg_p(gscq)) ; if expr_is_struct_lit(gsa.e) or expr_is_enum_lit(gsa.e) or (rv_call_ret_struct_span(gsa.e, decls, src, a).n != 0) or (rv_call_ret_enum_span(gsa.e, decls, src, a).n != 0) or (rv_call_ret_sret_span(gsa.e, decls, src, a).n != 0) or (rv_call_ret_enum_sret_span(gsa.e, decls, src, a).n != 0) { aggarg = true } ; gsc = gsa.next }; None => { break } } }
        if aggarg { push_str(sb, "  ebreak # >8-arg call with aggregate-value/struct-return arg (unsupported)\n") }
        mut nstk := 0
        mut ci := 0
        while ci < n {
          fb0 := rv_float_params_before(cparams, src, ci, a)
          mut cls := ci - fb0
          if rv_param_is_float(cparams, src, ci, a) { cls = fb0 }
          if (not rv_param_is_float(cparams, src, ci, a)) { cls = cls + ashift_over }
          if cls >= 8 { nstk = nstk + 1 }
          ci = ci + 1
        }
        stacksz := ((nstk * 8 + 15) / 16) * 16
        if stacksz > 0 { push_str(sb, "  addi sp, sp, -") ; push_int(sb, stacksz) ; push_str(sb, "\n") }
        mut gs : Option(ptr(mut Arg)) = args_head
        mut gi := 0
        mut k := 0
        loop {
          match gs {
            Some(gsq) => {
              ga := deref(arg_p(gsq))
              fbs := rv_float_params_before(cparams, src, gi, a)
              mut clss := gi - fbs
              if rv_param_is_float(cparams, src, gi, a) { clss = fbs }
              if (not rv_param_is_float(cparams, src, gi, a)) { clss = clss + ashift_over }
              if clss >= 8 {
                outargS := rv_param_out_scalar(cparams, src, decls, gi)
                if outargS { rv_emit_out_scalar_arg(ga.e, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base) }
                if not outargS {
                  ansS := ex_var_ns(ga.e)
                  anlS := ex_var_nl(ga.e)
                  isaggS := anlS != 0 and ((rv_local_struct_nl(body_head, src, ansS, anlS, a) != 0) or (rv_local_enum_nl(body_head, src, ansS, anlS, a) != 0) or rv_is_array_local(body_head, src, ansS, anlS, a))
                  aoffS := rv_local_off(body_head, src, ansS, anlS, pcount, a, decls)
                  if isaggS and aoffS >= 0 { push_str(sb, "  addi a0, s0, ") ; push_int(sb, aoffS) ; push_str(sb, "\n") }
                  if not (isaggS and aoffS >= 0) { emit_rv_expr(ga.e, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base) }
                }
                push_str(sb, "  sd a0, ") ; push_int(sb, k * 8) ; push_str(sb, "(sp)\n")
                k = k + 1
              }
              gi = gi + 1
              gs = ga.next
            }
            None => { break }
          }
        }
        mut gr : Option(ptr(mut Arg)) = args_head
        mut gj := 0
        loop {
          match gr {
            Some(grq) => {
              ga := deref(arg_p(grq))
              fbr := rv_float_params_before(cparams, src, gj, a)
              mut clsr := gj - fbr
              if rv_param_is_float(cparams, src, gj, a) { clsr = fbr }
              if (not rv_param_is_float(cparams, src, gj, a)) { clsr = clsr + ashift_over }
              if clsr < 8 {
                outargR := rv_param_out_scalar(cparams, src, decls, gj)
                if outargR { rv_emit_out_scalar_arg(ga.e, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base) }
                if not outargR {
                  ansR := ex_var_ns(ga.e)
                  anlR := ex_var_nl(ga.e)
                  isaggR := anlR != 0 and ((rv_local_struct_nl(body_head, src, ansR, anlR, a) != 0) or (rv_local_enum_nl(body_head, src, ansR, anlR, a) != 0) or rv_is_array_local(body_head, src, ansR, anlR, a))
                  aoffR := rv_local_off(body_head, src, ansR, anlR, pcount, a, decls)
                  if isaggR and aoffR >= 0 { push_str(sb, "  addi a0, s0, ") ; push_int(sb, aoffR) ; push_str(sb, "\n") }
                  if not (isaggR and aoffR >= 0) { emit_rv_expr(ga.e, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base) }
                }
                push_str(sb, "  addi sp, sp, -16\n  sd a0, 0(sp)\n")
              }
              gj = gj + 1
              gr = ga.next
            }
            None => { break }
          }
        }
        mut ii := n - 1
        while ii >= 0 {
          fbp := rv_float_params_before(cparams, src, ii, a)
          mut clsp := ii - fbp
          isfp := rv_param_is_float(cparams, src, ii, a)
          if isfp { clsp = fbp }
          if not isfp { clsp = clsp + ashift_over }
          reg := clsp < 8
          if reg and isfp { push_str(sb, "  ld t1, 0(sp)\n  addi sp, sp, 16\n  fmv.d.x fa") ; push_int(sb, fbp) ; push_str(sb, ", t1\n") }
          if reg and (not isfp) { push_str(sb, "  ld a") ; push_int(sb, ii - fbp + ashift_over) ; push_str(sb, ", 0(sp)\n  addi sp, sp, 16\n") }
          ii = ii - 1
        }
        if sretcall_over and sret_on_over and (not sret_ind_over) { push_str(sb, "  addi a0, s0, ") ; push_int(sb, sret_dst_over) ; push_str(sb, "\n") }
        if sretcall_over and sret_on_over and sret_ind_over { push_str(sb, "  ld a0, ") ; push_int(sb, sret_dst_over) ; push_str(sb, "(s0)\n") }
        if sretcall_over and (not sret_on_over) { push_str(sb, "  ebreak # >8-arg call: sret callee with no destination\n") }
        push_str(sb, "  call ") ; rv_emit_call_target(sb, decls, src, cs, cl) ; push_str(sb, "\n")
        if stacksz > 0 { push_str(sb, "  addi sp, sp, ") ; push_int(sb, stacksz) ; push_str(sb, "\n") }
        if callee_ret_is_float(decls, src, cs, cl) { push_str(sb, "  fmv.x.d a0, fa0\n") }
        RV_SRET_DST_ON = sret_on_over
        RV_SRET_DST_IND = sret_ind_over
      } else {
        ## LP64 INDIRECT RESULT (SRET): a callee returning a plain struct WIDER than the 8-word register
        ## budget takes the destination address in a0 (the implicit first argument), so the real arguments
        ## shift one integer register up (a1..a7). `mysret` needs a destination handed down by the binding
        ## arm (`s := mk(…)`); clear the hand-off while the ARGUMENTS are emitted so a nested call cannot
        ## consume the same destination, and restore it after the call.
        sretcall := direct_sretcall
        mysret := sretcall and RV_SRET_DST_ON
        mydst := RV_SRET_DST
        ## the INDIRECT flavour (`return mk(…)`): mydst is the frame SLOT holding the destination pointer.
        myind := RV_SRET_DST_IND
        sret_on0 := RV_SRET_DST_ON
        sret_ind0 := RV_SRET_DST_IND
        RV_SRET_DST_ON = false
        RV_SRET_DST_IND = false
        mut ashift := 0
        if sretcall { ashift = 1 }
        cparams := rv_callee_params(decls, src, cs, cl)
        mut g : Option(ptr(mut Arg)) = args_head
        mut gidx : usize = 0
        loop {
          match g {
            Some(gq) => {
              ga := deref(arg_p(gq))
              ## a struct/array LOCAL arg is passed BY REFERENCE — its base address (s0 + slot). A SLICE arg
              ## `xs[lo..hi]` is materialized into a reserved `{ptr,len}` agg block and its ADDRESS passed.
              ans := ex_var_ns(ga.e)
              anl := ex_var_nl(ga.e)
              isslicearg := ex_is_slice(ga.e)
              ## an anonymous STRUCT-LITERAL VALUE arg (`f(S(…))`) — materialized into an RV_AGG block and
              ## passed BY REFERENCE (§8 anonymous-aggregate materialization, piece 1).
              isaggval := expr_is_struct_lit(ga.e)
              ## an anonymous ENUM-LITERAL VALUE arg (`f(E.V(…))`) — materialized into an RV_AGG block and
              ## passed BY REFERENCE (§8 piece 3).
              isenumval := expr_is_enum_lit(ga.e)
              ## a struct-RETURNING CALL arg (`f(mk(…))`) — register-returned words materialized into an RV_AGG
              ## block and passed BY REFERENCE (§8 piece 2).
              iscallretarg := (not isaggval) and (not isenumval) and rv_call_ret_struct_span(ga.e, decls, src, a).n != 0
              ## an enum-RETURNING CALL arg — register-returned {disc,payload} words materialized by-ref (§8 piece 3).
              isenumretarg := (not isaggval) and (not isenumval) and (not iscallretarg) and rv_call_ret_enum_span(ga.e, decls, src, a).n != 0
              ## a WIDE (SRET) struct-returning CALL arg (`f(mk(…))`, > 8 words) — disjoint from iscallretarg (the
              ## 1..8-word register gate) by the width split. The callee delivers through the LP64 indirect result
              ## in a0, and in ARGUMENT position there is no destination local to point it at, so a block is
              ## reserved, handed down as a0, and then passed BY REFERENCE (emit_rv_sretcall_arg). Without this
              ## the call fell through to the `sretcall and (not mysret)` fail-loud `ebreak`.
              issretarg := (not isaggval) and (not isenumval) and (not iscallretarg) and (not isenumretarg) and rv_call_ret_sret_span(ga.e, decls, src, a).n != 0
              ## the wide-ENUM (> 8 words, a0 SRET) analogue — same shape, same reserved-block hand-off.
              isesretarg := (not isaggval) and (not isenumval) and (not iscallretarg) and (not isenumretarg) and (not issretarg) and rv_call_ret_enum_sret_span(ga.e, decls, src, a).n != 0
              ## a struct/array/slice-VIEW LOCAL arg is passed BY REFERENCE (frame base address). A slice VIEW
              ## local is already a `{ptr,len}` block, so its address IS the by-ref `Slice(E)` argument.
              ## …and an ENUM LOCAL too (`v := E.V(…)` / `v := mk()` then `f(v)`): a callee's enum param slot
              ## holds a POINTER to the caller's {disc, payload…} block (rv_param_enum_ns / the `match <enum
              ## param>` materialization), exactly like a struct param. Without this the local fell to the
              ## scalar path and its word 0 — the DISCRIMINANT — was passed AS the pointer, so the callee
              ## dereferenced e.g. 0: a RAW SIGSEGV (narrow and wide enums alike), not a clean `ebreak`.
              isenumlocal := anl != 0 and rv_local_enum_nl(body_head, src, ans, anl, a) != 0
              isagg := (not isslicearg) and (not isaggval) and (not isenumval) and (not iscallretarg) and (not isenumretarg) and (not issretarg) and (not isesretarg) and anl != 0 and ((rv_local_struct_nl(body_head, src, ans, anl, a) != 0) or isenumlocal or rv_is_array_local(body_head, src, ans, anl, a) or is_slice_local(body_head, src, ans, anl, a))
              aoff := rv_local_off(body_head, src, ans, anl, pcount, a, decls)
              outarg := rv_param_out_scalar(cparams, src, decls, gidx)
              if outarg { rv_emit_out_scalar_arg(ga.e, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base) }
              if not outarg {
                if isslicearg { emit_rv_slice_arg(ga.e, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base) }
                if isaggval { emit_rv_aggval_arg(ga.e, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base) }
                if isenumval { emit_rv_enumval_arg(ga.e, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base) }
                if iscallretarg { emit_rv_callret_arg(ga.e, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base) }
                if isenumretarg { emit_rv_enumret_arg(ga.e, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base) }
                if issretarg { emit_rv_sretcall_arg(ga.e, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base) }
                if isesretarg { emit_rv_enumsret_arg(ga.e, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base) }
                if isagg and aoff >= 0 { push_str(sb, "  addi a0, s0, ") ; push_int(sb, aoff) ; push_str(sb, "\n") }
                ## an AGGREGATE ARRAY ELEMENT `ps[i]` to a by-reference struct/enum parameter: pass the
                ## element's ADDRESS (#683) — it fell to the scalar path, loaded word 0, and the callee
                ## dereferenced it (SIGSEGV). An unresolvable base stays a located trap.
                isaggelem := ex_is_index(ga.e) and lower_layout::callee_param_is_aggregate(decls, src, cparams, gidx)
                if isaggelem {
                  if rv_place_ok(ga.e, body_head, src, params_head, pcount, a, decls) { emit_rv_place_addr(ga.e, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base) }
                  else { push_str(sb, "  ebreak # aggregate array-element argument: element address not resolvable\n") }
                }
                if (not isaggelem) and (not isslicearg) and (not isaggval) and (not isenumval) and (not iscallretarg) and (not isenumretarg) and (not issretarg) and (not isesretarg) and (not (isagg and aoff >= 0)) { emit_rv_expr(ga.e, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base) }
              }
              push_str(sb, "  addi sp, sp, -16\n  sd a0, 0(sp)\n")
              gidx += 1
              g = ga.next
            }
            None => { break }
          }
        }
        ## FLOAT ABI: pop args (reverse) routing each to its class register per the CALLEE's param types —
        ## a float param i → fa<float-idx>, an int param i → a<int-idx> (independent counters, matching the
        ## callee prologue). A float RETURN comes back in fa0 → move to a0 for the integer path.
        n := arg_list_count(args_head, a)
        mut i := n - 1
        while i >= 0 {
          if rv_param_is_float(cparams, src, i, a) {
            fb := rv_float_params_before(cparams, src, i, a)
            push_str(sb, "  ld t1, 0(sp)\n  addi sp, sp, 16\n  fmv.d.x fa") ; push_int(sb, fb) ; push_str(sb, ", t1\n")
          } else {
            fb := rv_float_params_before(cparams, src, i, a)
            push_str(sb, "  ld a") ; push_int(sb, i - fb + ashift) ; push_str(sb, ", 0(sp)\n  addi sp, sp, 16\n")
          }
          i = i - 1
        }
        ## the indirect-result pointer goes in LAST (the pops above filled a1..a7). DIRECT flavour: the
        ## destination is a frame block of ours (`addi a0, s0, <off>`). INDIRECT flavour (tail-forward):
        ## RELOAD the pointer the outer caller gave us from its spill slot (`ld a0, <slot>(s0)`) — s0 is
        ## untouched by the argument push/pop dance above, so the pointer reaches the `call` intact.
        if mysret and (not myind) { push_str(sb, "  addi a0, s0, ") ; push_int(sb, mydst) ; push_str(sb, "\n") }
        if mysret and myind { push_str(sb, "  ld a0, ") ; push_int(sb, mydst) ; push_str(sb, "(s0)\n") }
        ## an SRET callee reached with NO destination in scope (a bare call statement, a nested SRET call)
        ## is unsupported — trap LOUD rather than call with a garbage result pointer.
        if sretcall and (not mysret) { push_str(sb, "  ebreak # sret call with no destination in scope\n") }
        ## MOD §7.2: a call to an `@extern` callee branches to its EXTERNAL symbol, not the source name.
        push_str(sb, "  call ") ; rv_emit_call_target(sb, decls, src, cs, cl) ; push_str(sb, "\n")
        RV_SRET_DST_ON = sret_on0
        RV_SRET_DST_IND = sret_ind0
        if callee_ret_is_float(decls, src, cs, cl) { push_str(sb, "  fmv.x.d a0, fa0\n") }
      }
    }
    Expr::Match(scrut, arms) => {
      sns := ex_var_ns(scrut)
      snl := ex_var_nl(scrut)
      ens := rv_local_enum_ns(body_head, src, sns, snl, a)
      enl := rv_local_enum_nl(body_head, src, sns, snl, a)
      eoff := rv_local_off(body_head, src, sns, snl, pcount, a, decls)
      endid := rv_next_label()
      ok := snl != 0 and enl != 0 and eoff >= 0
      ## a `match <enum PARAM>` (§8 piece 3): the param slot holds a POINTER to the {disc,payload…} block;
      ## materialize its words into RV_MTMP, then match on that offset.
      pidxM := param_find(params_head, src, sns, snl, a)
      penlM := rv_param_enum_nl(params_head, src, sns, snl, decls)
      paramok := (not ok) and pidxM >= 0 and penlM != 0
      ## a nested `match <enum payload BINDING>` (§8 piece 3b): match directly at frame offset bind_base + 8.
      bagg := rv_bind_agg_span(bind_head, src, sns, snl, a, decls)
      bindok := (not ok) and (not paramok) and bagg.n != 0 and enum_decl_of(decls, src, bagg.s, bagg.n) >= 0
      if ok {
        emit_rv_match_arms(arms, ens, enl, eoff, endid, sb, a, src, params_head, pcount, body_head, decls, 0 - 1)
        push_str(sb, ".Lmend") ; push_int(sb, endid) ; push_str(sb, ":\n")
      }
      if paramok {
        pensM := rv_param_enum_ns(params_head, src, sns, snl, decls)
        wM := 1 + i64(enum_payload_words(decls, src, pensM, penlM, a))
        mtmpM := rv_match_tmp_offset()
        push_str(sb, "  ld t0, ") ; push_int(sb, 16 + pidxM * 8) ; push_str(sb, "(s0)\n")
        mut km := 0
        while km < wM { push_str(sb, "  ld a0, ") ; push_int(sb, km * 8) ; push_str(sb, "(t0)\n  sd a0, ") ; push_int(sb, mtmpM + km * 8) ; push_str(sb, "(s0)\n") ; km = km + 1 }
        RV_MDEPTH = RV_MDEPTH + 1
        emit_rv_match_arms(arms, pensM, penlM, mtmpM, endid, sb, a, src, params_head, pcount, body_head, decls, 0 - 1)
        RV_MDEPTH = RV_MDEPTH - 1
        push_str(sb, ".Lmend") ; push_int(sb, endid) ; push_str(sb, ":\n")
      }
      if bindok {
        emit_rv_match_arms(arms, bagg.s, bagg.n, bind_base + 8, endid, sb, a, src, params_head, pcount, body_head, decls, 0 - 1)
        push_str(sb, ".Lmend") ; push_int(sb, endid) ; push_str(sb, ":\n")
      }
      ## a `match s.f` where `s` is a LOCAL struct and `f` is an ENUM FIELD: the enum lives INLINE in the
      ## struct's frame slot at (s_off + field_word_offset(f)*8) — match DIRECTLY at that offset with the
      ## field's declared enum type. Single-match Field accessors (never matching the bound scrut inline).
      mut fldok := false
      if ex_is_field(scrut) {
        fbase := expr_field_base(scrut)
        fbns := ex_var_ns(fbase)
        fbnl := ex_var_nl(fbase)
        ffs := expr_field_name_s(scrut)
        ffl := expr_field_name_l(scrut)
        fstys := rv_local_struct_ns(body_head, src, fbns, fbnl, a)
        fstyn := rv_local_struct_nl(body_head, src, fbns, fbnl, a)
        fsoff := rv_local_off(body_head, src, fbns, fbnl, pcount, a, decls)
        ## PLAIN (arity-0) struct base only — gate BEFORE field_type_span/field_word_offset (a comptime-
        ## value-param type-fn would panic).
        fplain := fbnl != 0 and fstyn != 0 and fsoff >= 0 and struct_plain(decls, src, fstys, fstyn)
        mut ffts := CSpan(s = 0, n = 0)
        mut fwoff := i64(0)
        if fplain { ffts = field_type_span(decls, src, fstys, fstyn, ffs, ffl, a) ; fwoff = field_word_offset(decls, src, fstys, fstyn, ffs, ffl, a) }
        fen := fplain and ffts.n != 0 and enum_decl_of(decls, src, ffts.s, ffts.n) >= 0
        if fen {
          fldok = true
          emit_rv_match_arms(arms, ffts.s, ffts.n, fsoff + fwoff * 8, endid, sb, a, src, params_head, pcount, body_head, decls, 0 - 1)
          push_str(sb, ".Lmend") ; push_int(sb, endid) ; push_str(sb, ":\n")
        }
      }
      if (not ok) and (not paramok) and (not bindok) and (not fldok) { push_str(sb, "  ebreak # unsupported match\n") }
    }
    Expr::Index(ibase, iidx) => {
      ## `a[i]` for an ARRAY local: addr = s0 + i*8, element at (base_off)(addr). i is runtime.
      bns := ex_var_ns(ibase)
      bnl := ex_var_nl(ibase)
      mut isslice := false
      if bnl != 0 { if is_slice_local(body_head, src, bns, bnl, a) { isslice = true } }
      isarr := (not isslice) and bnl != 0 and rv_is_array_local(body_head, src, bns, bnl, a)
      pidxI := param_find(params_head, src, bns, bnl, a)
      mut isparamslice := false
      if (not isslice) and (not isarr) and pidxI >= 0 { if rv_slice_param_scalar(params_head, src, bns, bnl, a, decls) { isparamslice = true } }
      tupn := if (not isslice) and (not isarr) and (not isparamslice) and pidxI >= 0 { param_tuple_allscalar_n(params_head, src, bns, bnl, decls, a) } else { 0 }
      aoff := rv_local_off(body_head, src, bns, bnl, pcount, a, decls)
      ## DEEP index read — `xs[i].arr[j]` (an index into an inline `[T; N]` FIELD of an array element) and
      ## `b.cells[i]`-shaped bases: the base is NOT a bare Var, so no closed frame formula exists. Tried
      ## LAST in the chain, so every array/slice/param shape above keeps its exact emit.
      dielem := rv_place_idx_ty(ibase, body_head, src, a, decls)
      mut deepidx := false
      if dielem.n != 0 {
        if ty_is_scalar(dielem.s, dielem.n, decls, src) {
          if rv_place_idx_ok(ibase, body_head, src, params_head, pcount, a, decls) { deepidx = true }
        }
      }
      mut stdarr := rv_std_path_ty(ibase, body_head, src, a, decls)
      mut stdpathok := rv_std_path_ok(ibase, body_head, src, a, decls)
      mut stdparamidx := false
      if not stdpathok {
        if rv_std_param_path_ok(ibase, params_head, src, a, decls) {
          stdarr = rv_std_param_path_ty(ibase, params_head, src, a, decls)
          stdpathok = true
          stdparamidx = true
        }
      }
      stdel := lower_ctx::arrty_elem(src, stdarr.s, stdarr.n)
      mut stdidx := false
      if stdpathok and stdel.n != 0 {
        if scalar_byte_size(src, stdel.s, stdel.n) == 1 { stdidx = true }
      }
      stdidxarr := rv_std_idx_path_ty(ibase, body_head, src, a, decls)
      stdidxel := lower_ctx::arrty_elem(src, stdidxarr.s, stdidxarr.n)
      mut stdidxelem := false
      if rv_std_idx_path_ok(ibase, body_head, src, a, decls) and stdidxel.n != 0 and scalar_byte_size(src, stdidxel.s, stdidxel.n) == 1 { stdidxelem = true }
      ## #422 — the DIRECT range-slice base `xs[lo..hi][i]`. The claim rule is shared
      ## (`lower_ctx::direct_slice_index_claim`); RISC-V supplies its own four answers. Computed with
      ## the other classifiers so the chain below reads as one decision per arm.
      dsnm := lower_ctx::direct_slice_index_array(ibase)
      dsoff := rv_local_off(body_head, src, dsnm.s, dsnm.n, pcount, a, decls)
      ## The stride query takes the base EXPRESSION, so it is asked only once the shape half has
      ## answered — `ex_slice_base` of a non-`Slice` is a null node and must not be dereferenced.
      mut dsstride := i64(0)
      if dsnm.n != 0 { dsstride = rv_iter_stride(body_head, src, ex_slice_base(ibase), a, decls) }
      dsclaim := lower_ctx::direct_slice_index_claim(dsnm, rv_is_array_local(body_head, src, dsnm.s, dsnm.n, a), dsstride, rv_array_is_float(body_head, src, dsnm.s, dsnm.n, a, params_head, decls), dsoff >= 0)
      if stdidxelem {
        ## `xs[i].data[j]`: preserve the inner index while composing the byte-strided outer element,
        ## add the byte field path, then perform a one-byte signed/unsigned load.
        emit_rv_expr(iidx, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
        push_str(sb, "  addi sp, sp, -16\n  sd a0, 0(sp)\n")
        emit_rv_place_idx_addr(rv_std_idx_root_arr(ibase), rv_std_idx_root_idx(ibase), sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
        siboE := rv_std_idx_path_bo(ibase, body_head, src, a, decls)
        if siboE != 0 { push_str(sb, "  li a1, ") ; push_int(sb, siboE) ; push_str(sb, "\n  add a0, a0, a1\n") }
        push_str(sb, "  ld a1, 0(sp)\n  addi sp, sp, 16\n")
        if RV_CHK {
          snelE := arrty_nel(src, stdidxarr.s, stdidxarr.n)
          if snelE > 0 { push_str(sb, "  li a2, ") ; push_int(sb, snelE) ; push_str(sb, "\n  bltu a1, a2, 1f\n  ebreak # bounds\n1:\n") }
        }
        push_str(sb, "  add a0, a0, a1\n")
        if stdidxel.n != 0 and str_at((src + stdidxel.s), 1) == "i" { push_str(sb, "  lb a0, 0(a0)\n") }
        if stdidxel.n == 0 or str_at((src + stdidxel.s), 1) != "i" { push_str(sb, "  lbu a0, 0(a0)\n") }
      }
      else if stdidx {
        ## Byte-array field read (`p.bytes[i]`): standard field offset is a byte offset and the element
        ## stride is one byte, unlike the legacy word-array path below.
        emit_rv_expr(iidx, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
        if RV_CHK {
          snel := arrty_nel(src, stdarr.s, stdarr.n)
          if snel > 0 { push_str(sb, "  li a1, ") ; push_int(sb, snel) ; push_str(sb, "\n  bltu a0, a1, 1f\n  ebreak # bounds\n1:\n") }
        }
        mut sboI := i64(0)
        if stdparamidx { sboI = rv_std_param_path_bo(ibase, params_head, src, a, decls) }
        if not stdparamidx { sboI = rv_std_path_bo(ibase, body_head, src, a, decls) }
        if stdparamidx {
          spidxI := rv_std_param_path_idx(ibase, params_head, src, a, decls)
          push_str(sb, "  ld t3, ") ; push_int(sb, 16 + spidxI * 8) ; push_str(sb, "(s0)\n")
          if sboI != 0 { push_str(sb, "  li t4, ") ; push_int(sb, sboI) ; push_str(sb, "\n  add t3, t3, t4\n") }
        }
        if not stdparamidx {
          srootI := rv_std_path_root_off(ibase, body_head, src, pcount, a, decls)
          push_str(sb, "  li t3, ") ; push_int(sb, srootI) ; push_str(sb, "\n  add t3, t3, s0\n")
          if sboI != 0 { push_str(sb, "  li t4, ") ; push_int(sb, sboI) ; push_str(sb, "\n  add t3, t3, t4\n") }
        }
        push_str(sb, "  add t3, t3, a0\n  lbu a0, 0(t3)\n")
      }
      else if tupn > 0 {
        ## `t.N` (= Index(Var(t), Num(N))) on an ALL-SCALAR tuple PARAM: the param slot (`16 + pidxI*8`(s0))
        ## holds a POINTER to the caller's tuple words (by-reference). Each component is one word, so element
        ## i is at `0(tupleptr + i*8)`. Bounds vs the static component count (dropped under `unchecked`).
        emit_rv_expr(iidx, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
        pslotT := 16 + pidxI * 8
        if RV_CHK { push_str(sb, "  li a1, ") ; push_int(sb, tupn) ; push_str(sb, "\n  bltu a0, a1, 1f\n  ebreak # bounds\n1:\n") }
        push_str(sb, "  slli a0, a0, 3\n  ld t3, ") ; push_int(sb, pslotT) ; push_str(sb, "(s0)\n  add t3, t3, a0\n  ld a0, 0(t3)\n")
      }
      else if isparamslice {
        ## `s[i]` on a scalar `Slice(E)` PARAM: the param slot (`16 + pidxI*8`(s0)) holds a POINTER to the
        ## caller's `{ptr,len}` block. DOUBLE deref: block word1 (`8(t3)`) = runtime len (bounds check);
        ## block word0 (`0(t3)`) = data ptr; element i at `0(ptr + i*8)`. Reload the block AFTER the index
        ## expr (may clobber scratch). Bounds dropped under `unchecked`.
        emit_rv_expr(iidx, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
        pslotI := 16 + pidxI * 8
        if RV_CHK {
          push_str(sb, "  ld t3, ") ; push_int(sb, pslotI) ; push_str(sb, "(s0)\n  ld a1, 8(t3)\n  bltu a0, a1, 1f\n  ebreak # bounds\n1:\n")
        }
        push_str(sb, "  slli a0, a0, 3\n  ld t3, ") ; push_int(sb, pslotI) ; push_str(sb, "(s0)\n  ld a2, 0(t3)\n  add a2, a2, a0\n  ld a0, 0(a2)\n")
      }
      else if isslice and aoff >= 0 {
        ## `s[i]` on a range-slice VIEW: bounds vs the RUNTIME len (word1 at aoff+8), then load ELEMENT i
        ## through the data pointer (word0 at aoff): addr = ptr + i*8. `bltu` skips on idx < len (a negative
        ## i64 index is a huge unsigned → traps). Bounds dropped under `unchecked` (CG-7).
        emit_rv_expr(iidx, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
        if RV_CHK {
          push_str(sb, "  ld a1, ") ; push_int(sb, aoff + 8) ; push_str(sb, "(s0)\n  bltu a0, a1, 1f\n  ebreak # bounds\n1:\n")
        }
        push_str(sb, "  slli a0, a0, 3\n  ld a2, ") ; push_int(sb, aoff) ; push_str(sb, "(s0)\n  add a2, a2, a0\n  ld a0, 0(a2)\n")
      }
      else if isarr and aoff >= 0 {
        emit_rv_expr(iidx, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
        ## CHECKED BOUNDS (I11 / CG-7): the index is in a0; trap (`ebreak`) when it is out of the array's
        ## static count. `bltu` (unsigned) skips on `idx < N`, so a negative i64 index (huge unsigned) also
        ## traps. `a1` is scratch (the address math below uses a0/s0). Dropped under `unchecked`.
        if RV_CHK {
          rnel := rv_array_nel(body_head, src, bns, bnl, a)
          if rnel > 0 {
            push_str(sb, "  li a1, ") ; push_int(sb, rnel) ; push_str(sb, "\n  bltu a0, a1, 1f\n  ebreak # bounds\n1:\n")
          }
        }
        push_str(sb, "  slli a0, a0, 3\n  add a0, a0, s0\n  ld a0, ") ; push_int(sb, aoff) ; push_str(sb, "(a0)\n")
      }
      else if bnl != 0 and rv_is_array_global(decls, src, bns, bnl) {
        ## `TABLE[i]` on an ARRAY GLOBAL: element i at LABEL + i*8. Bounds vs the static element count
        ## (dropped under `unchecked`). a2 = base label addr, a0 = index scaled.
        emit_rv_expr(iidx, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
        if RV_CHK {
          gnelR := rv_alit_nel(rv_global_value(decls, src, bns, bnl))
          if gnelR > 0 { push_str(sb, "  li a1, ") ; push_int(sb, gnelR) ; push_str(sb, "\n  bltu a0, a1, 1f\n  ebreak # bounds\n1:\n") }
        }
        push_str(sb, "  slli a0, a0, 3\n  la a2, ") ; lower_layout::push_global_label(sb, decls, src, bns, bnl) ; push_str(sb, "\n  add a2, a2, a0\n  ld a0, 0(a2)\n")
      }
      else if pidxI >= 0 and rv_param_gen_arr_stride(params_head, src, bns, bnl, a, decls) > 0 {
        ## `a[i]` on a GENERIC array PARAM (`a : T`, T → `[E; N]` scalar element in this instance): the
        ## param slot (`16 + pidxI*8`(s0)) holds the array BASE ADDRESS (passed by-reference by the caller),
        ## so element i (1 word) is at `[base + i*8]`. Bounds vs the static N (from the instance array type)
        ## dropped under `unchecked`. Reload the base AFTER the index expr (it may clobber scratch).
        emit_rv_expr(iidx, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
        pslotG := 16 + pidxI * 8
        if RV_CHK {
          gnelP := sub_arr_len(src, RV_SUB_ITS, RV_SUB_ITL)
          if gnelP > 0 { push_str(sb, "  li a1, ") ; push_int(sb, gnelP) ; push_str(sb, "\n  bltu a0, a1, 1f\n  ebreak # bounds\n1:\n") }
        }
        push_str(sb, "  slli a0, a0, 3\n  ld t3, ") ; push_int(sb, pslotG) ; push_str(sb, "(s0)\n  add t3, t3, a0\n  ld a0, 0(t3)\n")
      }
      else if deepidx {
        emit_rv_place_idx_addr(ibase, iidx, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
        push_str(sb, "  ld a0, 0(a0)\n")
      }
      ## Grammar §3.4 / Types §9.4 (#422) — a RANGE SLICE used DIRECTLY as an index base,
      ## `xs[lo..hi][i]`. The claim rule is `lower_ctx::direct_slice_index_claim`, written once for
      ## all three non-x86 backends; only the instruction selection below is RISC-V's.
      ##
      ## The deliverer is the BOUND spelling's own arithmetic. `s := xs[lo..hi]` stores exactly two
      ## words into the view's frame slots — word0 = `s0 + <array off> + lo*8`, word1 = `hi - lo` —
      ## and `s[i]` then bounds-checks `i` against word1 and loads `0(word0 + i*8)`. Emitting that
      ## same pair onto the MACHINE STACK instead of a frame slot makes `xs[lo..hi][i]` and
      ## `v := xs[lo..hi]; v[i]` name the same byte, which is the disagreement #422 reported, and
      ## needs no frame reservation (unlike `emit_rv_slice_arg`'s RV_AGG block, whose per-occurrence
      ## count is taken over CALL ARGUMENTS only). `lo` is ACCOUNTED FOR, not ignored, and the check
      ## is against the VIEW's runtime length, so an index past the view's end TRAPS instead of
      ## reading the base array beyond `hi` — the bound spelling's behaviour exactly.
      ##
      ## Order is load-bearing: the INDEX is lowered first and parked, because the pair's own `lo`/`hi`
      ## lowering may clobber every scratch register. `lo` is evaluated twice (once for the length,
      ## once for the pointer), which is what the slice BINDING already does.
      ##
      ## Placed immediately above the trap rather than at the head of the chain: every arm before it
      ## needs `bnl != 0` (a bare `Var` base) or keys on a `Field`/`Index` base, and an `Expr::Slice`
      ## base answers none of those, so this position is byte-identical for every other shape.
      else if dsclaim {
        dslo := ex_slice_lo(ibase)
        dshi := ex_slice_hi(ibase)
        ## the index → the machine stack
        emit_rv_expr(iidx, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
        push_str(sb, "  addi sp, sp, -16\n  sd a0, 0(sp)\n")
        ## the view's runtime LENGTH (`hi - lo`) → the machine stack
        emit_rv_expr(dshi, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
        push_str(sb, "  addi sp, sp, -16\n  sd a0, 0(sp)\n")
        emit_rv_expr(dslo, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
        push_str(sb, "  mv a1, a0\n  ld a0, 0(sp)\n  sub a0, a0, a1\n  sd a0, 0(sp)\n")
        ## the view's DATA POINTER (`&base[lo]`) → a0
        emit_rv_expr(dslo, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
        push_str(sb, "  slli a0, a0, 3\n  add a0, a0, s0\n  addi a0, a0, ")
        push_int(sb, dsoff)
        push_str(sb, "\n  ld a1, 0(sp)\n  addi sp, sp, 16\n  ld a2, 0(sp)\n  addi sp, sp, 16\n")
        ## CHECKED BOUNDS (I11 / CG-7) against the VIEW's own length in a1, the same `bltu`/`ebreak`
        ## shape every other index uses; `bltu` is unsigned, so a negative i64 index also traps.
        ## Dropped in an `unchecked` scope, like the bound spelling's own check.
        if RV_CHK { push_str(sb, "  bltu a2, a1, 1f\n  ebreak # bounds\n1:\n") }
        push_str(sb, "  slli a2, a2, 3\n  add a0, a0, a2\n  ld a0, 0(a0)\n")
      }
      else { push_str(sb, "  ebreak # aggregate array-element argument: element address not resolvable\n") }
    }
    ## A preserved bare narrow scalar bitcast restores the target's zero/sign-extended word. A POINTER
    ## target is the machine-word IDENTITY — a pointer value is one word and Types §4.4 makes a bitcast
    ## the identity on the bits, so the node lowers to exactly its inner value, which is what
    ## `src/lower.al`'s x86_64 arm has always emitted. Issue #441: this arm answered the pointer shape
    ## with an anonymous `ebreak`, so `bitcast(ptr(mut bits8), n)` — an integer→pointer reinterpret that
    ## x86_64 runs — trapped on riscv64 while x86_64 answered 42.
    ##
    ## An AGGREGATE target keeps a fail-loud fence, and it is now LOCATED: it names the construct and
    ## the target type text instead of "unsupported bitcast". `bitcast(<UserType>, v)` is not a single
    ## machine word, this backend has no aggregate-value bitcast path (`emit_rv_expr` delivers one word
    ## in a0), and emitting the inner value here would answer `b := bitcast(B, a)` with a WRONG value
    ## where there had been a trap — which I11 forbids. The enclosing function label above the trap
    ## locates it in the emitted GAS.
    Expr::Bitcast(inner, ts, tl) => {
      if bitcast_target_is_narrow_scalar(src, ts, tl) {
        emit_rv_expr(inner, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
        rv_emit_bitcast_narrow(str_at((src + ts), tl), sb)
      } else if bitcast_target_is_pointer(src, ts, tl) {
        emit_rv_expr(inner, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
      } else {
        push_str(sb, "  ebreak # unsupported bitcast to aggregate target `")
        push_str(sb, str_at((src + ts), tl))
        push_str(sb, "` in value position (riscv64 has no aggregate-value bitcast path)\n")
      }
    }
    Expr::Unchecked(inner) => {
      ov := RV_CHK
      RV_CHK = false
      emit_rv_expr(inner, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
      RV_CHK = ov
    }
    ## THE EMITTER. Its absorbed forms are the eight aggregate/string/lambda shapes this scalar kernel
    ## does not lower, and they reach a located `ebreak` (SIGTRAP -> exit 133 under qemu) rather than a
    ## guessed value — the file's stated contract. This body holds a STRING LITERAL, so until PR #685 an
    ## OR-pattern group arm here emitted eight `.rodata` definitions under one `.Lstr<m>_<k>` label and
    ## `as` refused the self-build (#673); `src/aarch64.al`'s twin is still a `_` for exactly that
    ## reason. #685 made the data walk visit a shared arm body once and seed 0.2.3 (`a46be2c`) carries
    ## it, so the arm is written out here and the seed builds it.
    ## docs/ir.md slice 0a — each construct of the catch-all names itself, so a trap row is attributed to
    ## the slice that owns the construct (§7.2 "catch-all share").
    Expr::StructLit => { push_str(sb, "  ebreak # unsupported expr StructLit\n") }
    Expr::EnumLit => { push_str(sb, "  ebreak # unsupported expr EnumLit\n") }
    Expr::StrLit => { push_str(sb, "  ebreak # unsupported expr StrLit\n") }
    Expr::ArrayLit => { push_str(sb, "  ebreak # unsupported expr ArrayLit\n") }
    Expr::Try => { push_str(sb, "  ebreak # unsupported expr Try\n") }
    Expr::Slice => { push_str(sb, "  ebreak # unsupported expr Slice\n") }
    Expr::Lambda => { push_str(sb, "  ebreak # unsupported expr Lambda\n") }
    Expr::Loop => { push_str(sb, "  ebreak # unsupported expr Loop\n") }
  }
}

## Emit a SCALAR statement-match arm chain (RV). The caller has already evaluated the integer scrutinee
## into a0; compare it against each literal without clobbering a0, then emit the selected body. A wildcard
## always matches. Unsupported pattern kinds remain a loud ebreak and never become a wrong value.
emit_rv_scalar_match_arms := fn(arm : Option(ptr(mut Arm)), endid : i64, in out sb : rt::StrBuf, a : rt::Arena, src : ptr(u8), params_head : Option(ptr(mut Param)), pcount : i64, body_head : Option(ptr(mut Stmt)), decls : ptr(rt::Vec), frame : i64) {
  mut ar : Option(ptr(mut Arm)) = arm
  loop {
    match ar {
      Some(arq) => {
        am := deref(arm_p(arq))
        aid := rv_next_label()
        if am.wild == 0 {
          push_str(sb, "  li a1, ") ; push_int(sb, am.lit) ; push_str(sb, "\n  bne a0, a1, .Lscalararmskip") ; push_int(sb, aid) ; push_str(sb, "\n")
        } else if am.wild != 1 {
          push_str(sb, "  ebreak # unsupported scalar match pattern on riscv64\n")
        }
        hasexpr := not stmt_any(am.body_stmts)
        dostmt := (stmt_any(am.body_stmts)) and (frame >= 0)
        if hasexpr { emit_rv_expr(am.body, sb, a, src, params_head, pcount, body_head, decls, am.binds_head, 0) }
        if dostmt { emit_rv_stmts(am.body_stmts, sb, a, src, params_head, pcount, body_head, decls, frame, am.binds_head, 0) }
        if (not hasexpr) and (not dostmt) { push_str(sb, "  ebreak # scalar match statement body in value position deferred\n") }
        push_str(sb, "  j .Lmend") ; push_int(sb, endid) ; push_str(sb, "\n")
        if am.wild == 0 { push_str(sb, ".Lscalararmskip") ; push_int(sb, aid) ; push_str(sb, ":\n") }
        ar = am.next
      }
      None => { break }
    }
  }
  push_str(sb, "  ebreak # no matching scalar arm\n")
}

## Emit a match arm chain (RV): compare the scrutinee discriminant (word 0 at `eoff(s0)`) to each arm's
## variant index; on match emit the body (payload bindings active: am.binds_head@eoff) and jump to
## `.Lmend<endid>`. An EXPRESSION-body arm leaves its value in a0; a STATEMENT-body arm runs via
## emit_rv_stmts (needs a real `frame`; NEGATIVE `frame` = value position → stmt body deferred). Wildcard
## always matches. FLAT: label id from the arm handle. No match → trailing ebreak.
emit_rv_match_arms := fn(arm : Option(ptr(mut Arm)), ens : usize, enl : usize, eoff : i64, endid : i64, in out sb : rt::StrBuf, a : rt::Arena, src : ptr(u8), params_head : Option(ptr(mut Param)), pcount : i64, body_head : Option(ptr(mut Stmt)), decls : ptr(rt::Vec), frame : i64) {
  mut ar : Option(ptr(mut Arm)) = arm
  loop {
    match ar {
      Some(arq) => {
        am := deref(arm_p(arq))
        ## RANGE pattern arm (`wild == 5`/`6`, Control Flow §5.4) — x86_64-only in v1. Fail LOUD here (an
        ## `ebreak` trap dominates the dead compare that follows), never a silent miscompile: the rv64
        ## sweep requires a trap or assemble-reject, not a valid binary with a wrong exit.
        if am.wild == 5 or am.wild == 6 { push_str(sb, "  ebreak # range-pattern match arm not supported on riscv64 (x86_64 only)\n") }
        ## COMPTIME-VARIANT TEMPLATE arm (`wild == 2`, from `comptime for var in typeinfo(T).variants { T.(var)(p)
        ## => body }`): UNROLL into one concrete variant arm per variant of the scrutinee's enum (mirrors x86
        ## expand_variant_arms). Each generated arm dispatches on that variant's discriminant and reuses the
        ## template's payload binding + body; the loop var name is erased (each arm carries the variant's own
        ## name). Only meaningful in a mono instance where the scrutinee enum `ens/enl` is concrete.
        if am.wild == 2 {
          edi := enum_decl_of(decls, src, ens, enl)
          if edi >= 0 {
            edd := deref(decl_get(decls, usize(edi)))
            mut vf := edd.fields_head
            mut vc := 0
            loop {
              match vf {
                Some(vfq) => {
                  vfm := deref(fld_p(vfq))
                  vvidx := variant_index(decls, src, ens, enl, vfm.ns, vfm.nl, a)
                  ## label id unique PER MATCH SITE (`endid`) + per variant (`vc`): a nested/sibling match over the
                  ## SAME enum would collide on a variant-keyed id. Compound `.LarmskipV<endid>_<vc>` keeps them disjoint.
                  push_str(sb, "  ld a0, ") ; push_int(sb, eoff) ; push_str(sb, "(s0)\n")
                  push_str(sb, "  li a1, ") ; push_int(sb, vvidx) ; push_str(sb, "\n  bne a0, a1, .LarmskipV") ; push_int(sb, endid) ; push_str(sb, "_") ; push_int(sb, vc) ; push_str(sb, "\n")
                  hasexprV := not stmt_any(am.body_stmts)
                  dostmtV := (stmt_any(am.body_stmts)) and (frame >= 0)
                  oensV := RV_ARM_ENS ; oenlV := RV_ARM_ENL ; ovsV := RV_ARM_VS ; ovlV := RV_ARM_VL
                  ocvs := RV_CFVAR_S ; ocvl := RV_CFVAR_L ; obV := RV_ARM_BINDS
                  RV_ARM_ENS = ens ; RV_ARM_ENL = enl ; RV_ARM_VS = vfm.ns ; RV_ARM_VL = vfm.nl
                  RV_CFVAR_S = vfm.ns ; RV_CFVAR_L = vfm.nl ; RV_ARM_BINDS = am.binds_head
                  rv_bind_push(am.binds_head, eoff)
                  if hasexprV { emit_rv_expr(am.body, sb, a, src, params_head, pcount, body_head, decls, am.binds_head, eoff) }
                  if dostmtV { emit_rv_stmts(am.body_stmts, sb, a, src, params_head, pcount, body_head, decls, frame, am.binds_head, eoff) }
                  if (not hasexprV) and (not dostmtV) { push_str(sb, "  ebreak # statement-body match arm in value position deferred\n") }
                  rv_bind_pop(am.binds_head)
                  RV_ARM_ENS = oensV ; RV_ARM_ENL = oenlV ; RV_ARM_VS = ovsV ; RV_ARM_VL = ovlV
                  RV_CFVAR_S = ocvs ; RV_CFVAR_L = ocvl ; RV_ARM_BINDS = obV
                  push_str(sb, "  j .Lmend") ; push_int(sb, endid) ; push_str(sb, "\n")
                  push_str(sb, ".LarmskipV") ; push_int(sb, endid) ; push_str(sb, "_") ; push_int(sb, vc) ; push_str(sb, ":\n")
                  vc = vc + 1
                  vf = vfm.next
                }
                None => { break }
              }
            }
          }
        }
        ## FLAT (no nesting): PER-EMISSION label id (rv_next_label — globally unique). A per-ARM-handle id
        ## would COLLIDE when the same arm is emitted more than once (a nested match inside a wild==2 unroll
        ## is re-emitted per variant). A non-wild arm compares + skips.
        hasexpr := not stmt_any(am.body_stmts)
        dostmt := (stmt_any(am.body_stmts)) and (frame >= 0)
        aid := rv_next_label()
        ## a `wild == 3` arm is a `T.(v)` comptime-variant PATTERN: its variant name is the enclosing unroll's
        ## CURRENT variant (`RV_CFVAR_*`), not the arm's own `vs/vl` (which still hold the loop-var name `v`).
        mut evs := am.vs
        mut evl := am.vl
        if am.wild == 3 { evs = RV_CFVAR_S ; evl = RV_CFVAR_L }
        vidx := variant_index(decls, src, ens, enl, evs, evl, a)
        if am.wild != 1 and am.wild != 2 {
          push_str(sb, "  ld a0, ") ; push_int(sb, eoff) ; push_str(sb, "(s0)\n")
          push_str(sb, "  li a1, ") ; push_int(sb, vidx) ; push_str(sb, "\n  bne a0, a1, .Larmskip") ; push_int(sb, aid) ; push_str(sb, "\n")
        }
        ## record THIS arm's enum context (§8 piece 3b) for aggregate payload-binding resolution; save/restore.
        oens := RV_ARM_ENS
        oenl := RV_ARM_ENL
        ovs := RV_ARM_VS
        ovl := RV_ARM_VL
        obN := RV_ARM_BINDS
        RV_ARM_ENS = ens
        RV_ARM_ENL = enl
        RV_ARM_VS = evs
        RV_ARM_VL = evl
        RV_ARM_BINDS = am.binds_head
        rv_bind_push(am.binds_head, eoff)
        if am.wild != 2 and hasexpr { emit_rv_expr(am.body, sb, a, src, params_head, pcount, body_head, decls, am.binds_head, eoff) }
        if am.wild != 2 and dostmt { emit_rv_stmts(am.body_stmts, sb, a, src, params_head, pcount, body_head, decls, frame, am.binds_head, eoff) }
        if am.wild != 2 and (not hasexpr) and (not dostmt) { push_str(sb, "  ebreak # statement-body match arm in value position deferred\n") }
        rv_bind_pop(am.binds_head)
        RV_ARM_ENS = oens
        RV_ARM_ENL = oenl
        RV_ARM_VS = ovs
        RV_ARM_VL = ovl
        RV_ARM_BINDS = obN
        if am.wild != 2 { push_str(sb, "  j .Lmend") ; push_int(sb, endid) ; push_str(sb, "\n") }
        if am.wild != 1 and am.wild != 2 { push_str(sb, ".Larmskip") ; push_int(sb, aid) ; push_str(sb, ":\n") }
        ar = am.next
      }
      None => { break }
    }
  }
  push_str(sb, "  ebreak # match: no arm taken\n")
}

## Function epilogue: restore ra/s0, pop the frame, return.
## Materialize a SLICE ARGUMENT `xs[lo..hi]` into a reserved agg block and leave the block ADDRESS in a0 (the
## by-reference slice-arg convention). word0 = &base[lo] (= s0 + array-base-off + lo*8), word1 = hi - lo —
## byte-identical to the slice-VIEW binding. Only a scalar-element frame ARRAY-LOCAL base; else / overflow = ebreak.
emit_rv_slice_arg := fn(e : ptr(Expr), in out sb : rt::StrBuf, a : rt::Arena, src : ptr(u8), params_head : Option(ptr(mut Param)), pcount : i64, body_head : Option(ptr(mut Stmt)), decls : ptr(rt::Vec), bind_head : Option(ptr(mut Bind)), bind_base : i64) {
  sbase := ex_slice_base(e)
  bns := ex_var_ns(sbase)
  bnl := ex_var_nl(sbase)
  aoff := rv_local_off(body_head, src, bns, bnl, pcount, a, decls)
  sliceok := bnl != 0 and rv_is_array_local(body_head, src, bns, bnl, a) and aoff >= 0 and (RV_AGG + 16) <= RV_AGG_LIM
  if sliceok {
    blk := RV_AGG
    ## word1 = hi - lo → blk+8(s0)
    emit_rv_expr(ex_slice_hi(e), sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
    push_str(sb, "  addi sp, sp, -16\n  sd a0, 0(sp)\n")
    emit_rv_expr(ex_slice_lo(e), sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
    push_str(sb, "  mv a1, a0\n  ld a0, 0(sp)\n  addi sp, sp, 16\n  sub a0, a0, a1\n  sd a0, ")
    push_int(sb, blk + 8) ; push_str(sb, "(s0)\n")
    ## word0 = &base[lo] = s0 + aoff + lo*estride*8 → blk(s0) (estride from base array; 1 = scalar, `slli 3`).
    estrideSA := rv_iter_stride(body_head, src, sbase, a, decls)
    emit_rv_expr(ex_slice_lo(e), sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
    if estrideSA == 1 { push_str(sb, "  slli a0, a0, 3\n") }
    if estrideSA != 1 { push_str(sb, "  li a1, ") ; push_int(sb, estrideSA * 8) ; push_str(sb, "\n  mul a0, a0, a1\n") }
    push_str(sb, "  add a0, a0, s0\n  addi a0, a0, ")
    push_int(sb, aoff) ; push_str(sb, "\n  sd a0, ")
    push_int(sb, blk) ; push_str(sb, "(s0)\n")
    ## arg value = the block's ADDRESS
    push_str(sb, "  addi a0, s0, ") ; push_int(sb, blk) ; push_str(sb, "\n")
    RV_AGG = RV_AGG + 16
  }
  if not sliceok { push_str(sb, "  ebreak # unsupported slice argument\n") }
}

## Materialize a STRUCT LITERAL `S(f = v, …)` passed as a call ARGUMENT into a reserved RV_AGG block and
## leave the block's ADDRESS in a0 (the by-reference aggregate-argument convention — §8 anonymous-aggregate
## materialization, piece 1). Each field value → a0 → the block word `blk + k*8(s0)` (positional =
## declaration = word order, exactly as the `Assign` struct-construct path writes a struct LOCAL, so the
## callee's by-reference field READ reads identical layout). Scalar-field structs only (rv_struct_all_scalar);
## str/float-field literals stay a LOUD `ebreak`. Bumps RV_AGG by the struct's words; an overflow past
## RV_AGG_LIM (an under-reservation) is a loud `ebreak`. Distinct blocks (monotonic bump) → no aliasing.
emit_rv_u8_pair_return := fn(e : ptr(Expr), in out sb : rt::StrBuf, a : rt::Arena, src : ptr(u8), params_head : Option(ptr(mut Param)), pcount : i64, body_head : Option(ptr(mut Stmt)), decls : ptr(rt::Vec), bind_head : Option(ptr(mut Bind)), bind_base : i64) {
  ## The RV64 LP64 ABI carries this two-byte aggregate in the low two bytes of a0. Preserve the first
  ## field across evaluation of the second, then combine the byte lanes in their memory order.
  mut g : Option(ptr(mut Arg)) = ex_struct_lit_args(e)
  mut k := 0
  loop {
    match g {
      Some(gq) => {
        ga := deref(arg_p(gq))
        if k == 0 {
          emit_rv_expr(ga.e, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
          push_str(sb, "  andi a0, a0, 255\n  addi sp, sp, -16\n  sd a0, 0(sp)\n")
        }
        if k == 1 {
          emit_rv_expr(ga.e, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
          push_str(sb, "  andi a0, a0, 255\n  slli a0, a0, 8\n  ld t0, 0(sp)\n  addi sp, sp, 16\n  or a0, t0, a0\n")
        }
        k += 1
        g = ga.next
      }
      None => { break }
    }
  }
  if k != 2 { push_str(sb, "  ebreak // malformed native u8-pair return\n") }
}

emit_rv_aggval_arg := fn(e : ptr(Expr), in out sb : rt::StrBuf, a : rt::Arena, src : ptr(u8), params_head : Option(ptr(mut Param)), pcount : i64, body_head : Option(ptr(mut Stmt)), decls : ptr(rt::Vec), bind_head : Option(ptr(mut Bind)), bind_base : i64) {
  ns := expr_struct_lit_ns(e)
  nl := expr_struct_lit_nl(e)
  words := i64(struct_words(decls, src, ns, nl, a))
  ok := nl != 0 and (RV_AGG + words * 8) <= RV_AGG_LIM
  if ok {
    blk := RV_AGG
    ## Write each field VALUE at its running byte offset via the shared multi-word payload writer, which
    ## returns the words it occupied — so a field that is itself an ENUM (`S(c = Col.G(9), n = 2)`) or a
    ## nested struct/str lands in full and following fields stay aligned. An all-scalar struct is byte-
    ## identical to the old positional store. The block reserves the struct's FULL width; addr rides a0.
    if std_struct_is_native_u8_pair(decls, src, ns, nl, a) {
      _pairw := rv_std_store_struct(e, blk, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
    }
    if not std_struct_is_native_u8_pair(decls, src, ns, nl, a) {
      mut off := blk
      mut g : Option(ptr(mut Arg)) = ex_struct_lit_args(e)
      loop {
        match g {
          Some(gq) => {
            ga := deref(arg_p(gq))
            w := emit_rv_store_payload_at(ga.e, off, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
            off = off + w * 8
            g = ga.next
          }
          None => { break }
        }
      }
    }
    push_str(sb, "  addi a0, s0, ") ; push_int(sb, blk) ; push_str(sb, "\n")
    RV_AGG = RV_AGG + words * 8
  }
  if not ok { push_str(sb, "  ebreak # unsupported aggregate-value argument\n") }
}

## Materialize an ENUM LITERAL `E.V(p…)` passed as a call ARGUMENT into a reserved RV_AGG block and leave
## the block's ADDRESS in a0 (by-reference aggregate-argument convention, §8 piece 3). Word 0 = variant
## disc; payload arg k → block word k+1 (matching the enum-LOCAL construct in the Assign path). Reserves
## the enum's FULL width (1 + max_arity) so the callee can copy the whole block. Scalar payload only.

## ISSUE #448 — the aarch64 twin's rule, in RISC-V64 registers. An enum PARAM is passed BY REFERENCE
## (§8 piece 3), so its frame slot holds a POINTER to the caller's {disc, payload…} block. Every
## one-word struct-field / return-register store below emitted that pointer as the field's value, so
## `h := Holder(t = v)` wrote an ADDRESS where the discriminant belongs and the `match h.t` dispatch
## that reads the field matched no arm and answered the WILDCARD — a silent wrong value on a shape whose
## every other spelling is a fail-loud `ebreak`. Read word 0 through the pointer so a0 holds the
## DISCRIMINANT. `false` = not an enum param, and the caller keeps its ordinary value emit. A name that
## also resolves to an enum LOCAL is left alone: a local's frame slot IS the block.
rv_emit_enum_param_disc := fn(pe : ptr(Expr), in out sb : rt::StrBuf, a : rt::Arena, src : ptr(u8), params_head : Option(ptr(mut Param)), body_head : Option(ptr(mut Stmt)), decls : ptr(rt::Vec)) -> bool {
  vns := ex_var_ns(pe)
  vnl := ex_var_nl(pe)
  if vnl == 0 { return false }
  if rv_local_enum_nl(body_head, src, vns, vnl, a) != 0 { return false }
  pidx := param_find(params_head, src, vns, vnl, a)
  if pidx < 0 { return false }
  if rv_param_enum_nl(params_head, src, vns, vnl, decls) == 0 { return false }
  push_str(sb, "  ld a0, ") ; push_int(sb, 16 + pidx * 8) ; push_str(sb, "(s0)\n  ld a0, 0(a0)\n")
  true
}

## ISSUE #448, the MULTI-WORD half (the aarch64 twin carries the full rationale). Copy the FULL
## {disc, payload…} width of an enum PLACE `pe` into the frame at byte offset `off` and report the words
## written; 0 = not an enum place, so the caller keeps its one-word fallback. An enum PARAM is read
## through its by-reference block pointer; an enum LOCAL WIDER than one word is copied whole, because the
## scalar fallback stored word 0 and dropped every payload word. A one-word enum LOCAL returns 0 on
## purpose: the existing emit is already correct and its text stays byte-identical.
rv_store_enum_place_at := fn(pe : ptr(Expr), off : i64, in out sb : rt::StrBuf, a : rt::Arena, src : ptr(u8), params_head : Option(ptr(mut Param)), pcount : i64, body_head : Option(ptr(mut Stmt)), decls : ptr(rt::Vec)) -> i64 {
  vns := ex_var_ns(pe)
  vnl := ex_var_nl(pe)
  if vnl == 0 { return 0 }
  lenl := rv_local_enum_nl(body_head, src, vns, vnl, a)
  if lenl != 0 {
    loff := rv_local_off(body_head, src, vns, vnl, pcount, a, decls)
    lens := rv_local_enum_ns(body_head, src, vns, vnl, a)
    ## ISSUE #497 — a RAW UNION LOCAL. This backend represents a union VALUE the way it represents an
    ## enum value: the local's slot IS a `{disc, payload…}` block `1 + enum_max_arity` words wide (its
    ## bind arm writes a discriminant at word 0, measured). The struct FIELD it feeds is `field_words` =
    ## `union_words` PAYLOAD words at offset 0 with NO discriminant (spec Types §6.3), so the copy starts
    ## at block word 1 and moves exactly `union_words` words. A ONE-WORD union must fire too — the scalar
    ## fallback would store the block's DISCRIMINANT, not the payload — so there is no `lw < 2` decline.
    if lower_layout::is_union_decl(decls, src, lens, lenl) {
      if loff < 0 { return 0 }
      ulw := i64(lower_layout::union_words(decls, src, lens, lenl, a))
      mut uk := 0
      while uk < ulw {
        push_str(sb, "  ld a0, ") ; push_int(sb, loff + 8 + uk * 8) ; push_str(sb, "(s0)\n  sd a0, ") ; push_int(sb, off + uk * 8) ; push_str(sb, "(s0)\n")
        uk = uk + 1
      }
      return ulw
    }
    lw := 1 + i64(enum_payload_words(decls, src, lens, lenl, a))
    if loff < 0 or lw < 2 { return 0 }
    mut k := 0
    while k < lw {
      push_str(sb, "  ld a0, ") ; push_int(sb, loff + k * 8) ; push_str(sb, "(s0)\n  sd a0, ") ; push_int(sb, off + k * 8) ; push_str(sb, "(s0)\n")
      k = k + 1
    }
    return lw
  }
  pidx := param_find(params_head, src, vns, vnl, a)
  penl := rv_param_enum_nl(params_head, src, vns, vnl, decls)
  if pidx < 0 or penl == 0 { return 0 }
  pens := rv_param_enum_ns(params_head, src, vns, vnl, decls)
  ## ISSUE #497 — a RAW UNION PARAM. Its slot holds the by-reference block pointer, and the block is the
  ## same `{disc, payload…}` shape the caller's argument materialization builds, so the field's
  ## `union_words` payload words start at block word 1. Same single decision as the local above.
  if lower_layout::is_union_decl(decls, src, pens, penl) {
    upw := i64(lower_layout::union_words(decls, src, pens, penl, a))
    push_str(sb, "  ld t0, ") ; push_int(sb, 16 + pidx * 8) ; push_str(sb, "(s0)\n")
    mut uj := 0
    while uj < upw {
      push_str(sb, "  ld a0, ") ; push_int(sb, 8 + uj * 8) ; push_str(sb, "(t0)\n  sd a0, ") ; push_int(sb, off + uj * 8) ; push_str(sb, "(s0)\n")
      uj = uj + 1
    }
    return upw
  }
  pw := 1 + i64(enum_payload_words(decls, src, pens, penl, a))
  push_str(sb, "  ld t0, ") ; push_int(sb, 16 + pidx * 8) ; push_str(sb, "(s0)\n")
  mut j := 0
  while j < pw {
    push_str(sb, "  ld a0, ") ; push_int(sb, j * 8) ; push_str(sb, "(t0)\n  sd a0, ") ; push_int(sb, off + j * 8) ; push_str(sb, "(s0)\n")
    j = j + 1
  }
  pw
}

## The POINTER-relative twin of `rv_store_enum_place_at` (destination base at `0(sp)`), for the
## element-assignment writer. t0 holds the enum param's block pointer across the per-word `0(sp)` reload.
rv_store_enum_place_atptr := fn(pe : ptr(Expr), off : i64, in out sb : rt::StrBuf, a : rt::Arena, src : ptr(u8), params_head : Option(ptr(mut Param)), pcount : i64, body_head : Option(ptr(mut Stmt)), decls : ptr(rt::Vec)) -> i64 {
  vns := ex_var_ns(pe)
  vnl := ex_var_nl(pe)
  if vnl == 0 { return 0 }
  lenl := rv_local_enum_nl(body_head, src, vns, vnl, a)
  if lenl != 0 {
    loff := rv_local_off(body_head, src, vns, vnl, pcount, a, decls)
    lens := rv_local_enum_ns(body_head, src, vns, vnl, a)
    ## ISSUE #497, the POINTER-relative twin of the raw-union local arm in `rv_store_enum_place_at`.
    if lower_layout::is_union_decl(decls, src, lens, lenl) {
      if loff < 0 { return 0 }
      ulw := i64(lower_layout::union_words(decls, src, lens, lenl, a))
      mut uk := 0
      while uk < ulw {
        push_str(sb, "  ld a0, ") ; push_int(sb, loff + 8 + uk * 8) ; push_str(sb, "(s0)\n  ld a1, 0(sp)\n  sd a0, ") ; push_int(sb, off + uk * 8) ; push_str(sb, "(a1)\n")
        uk = uk + 1
      }
      return ulw
    }
    lw := 1 + i64(enum_payload_words(decls, src, lens, lenl, a))
    if loff < 0 or lw < 2 { return 0 }
    mut k := 0
    while k < lw {
      push_str(sb, "  ld a0, ") ; push_int(sb, loff + k * 8) ; push_str(sb, "(s0)\n  ld a1, 0(sp)\n  sd a0, ") ; push_int(sb, off + k * 8) ; push_str(sb, "(a1)\n")
      k = k + 1
    }
    return lw
  }
  pidx := param_find(params_head, src, vns, vnl, a)
  penl := rv_param_enum_nl(params_head, src, vns, vnl, decls)
  if pidx < 0 or penl == 0 { return 0 }
  pens := rv_param_enum_ns(params_head, src, vns, vnl, decls)
  ## ISSUE #497, the POINTER-relative twin of the raw-union param arm in `rv_store_enum_place_at`.
  if lower_layout::is_union_decl(decls, src, pens, penl) {
    upw := i64(lower_layout::union_words(decls, src, pens, penl, a))
    push_str(sb, "  ld t0, ") ; push_int(sb, 16 + pidx * 8) ; push_str(sb, "(s0)\n")
    mut uj := 0
    while uj < upw {
      push_str(sb, "  ld a0, ") ; push_int(sb, 8 + uj * 8) ; push_str(sb, "(t0)\n  ld a1, 0(sp)\n  sd a0, ") ; push_int(sb, off + uj * 8) ; push_str(sb, "(a1)\n")
      uj = uj + 1
    }
    return upw
  }
  pw := 1 + i64(enum_payload_words(decls, src, pens, penl, a))
  push_str(sb, "  ld t0, ") ; push_int(sb, 16 + pidx * 8) ; push_str(sb, "(s0)\n")
  mut j := 0
  while j < pw {
    push_str(sb, "  ld a0, ") ; push_int(sb, j * 8) ; push_str(sb, "(t0)\n  ld a1, 0(sp)\n  sd a0, ") ; push_int(sb, off + j * 8) ; push_str(sb, "(a1)\n")
    j = j + 1
  }
  pw
}

## ISSUE #462 — `pe` is a CALL whose declared return type is an enum. §8 piece 3 delivers such a call's
## `1 + max_arity` words in the RETURN REGISTERS (word 0 = discriminant in a0, payload word k in a(k+1)),
## exactly as the enum-returning-call LOCAL bind below already reads them. The scalar fallback of
## `emit_rv_store_payload_at` stored ONE of them, so `Boxed(p = mk())` kept the right discriminant and read
## every PAYLOAD word out of a slot nothing wrote — 100 where 105 was due, while `e := mk() ; Boxed(p = e)`
## (an enum PLACE, #448/PR #460) answered 105. Returns the words written, 0 when `pe` is not such a call,
## so every other value keeps the byte-identical one-word emit. `rv_call_ret_enum_span` is already gated to
## the `1 <= w <= 8` register budget; a WIDER enum reports 0/0 there and keeps its existing SRET route.
rv_store_enum_call_at := fn(pe : ptr(Expr), off : i64, in out sb : rt::StrBuf, a : rt::Arena, src : ptr(u8), params_head : Option(ptr(mut Param)), pcount : i64, body_head : Option(ptr(mut Stmt)), decls : ptr(rt::Vec), bind_head : Option(ptr(mut Bind)), bind_base : i64) -> i64 {
  cre := rv_call_ret_enum_span(pe, decls, src, a)
  if cre.n == 0 { return 0 }
  ## ISSUE #497 — a RAW-UNION-returning CALL. §8 delivers such a call the same way it delivers an enum:
  ## word 0 = discriminant in a0, payload word k in a(k+1) (measured — a union return builds the same
  ## `{disc, payload…}` block). The struct FIELD is `field_words` = `union_words` PAYLOAD words at offset
  ## 0 with NO discriminant (spec Types §6.3), so the field takes a1..a(union_words) and the enum count
  ## below is one word too wide AND one word out of place — silently, in the field AFTER it. A ONE-WORD
  ## union must fire too: the scalar fallback would store a0, the DISCRIMINANT, not the payload.
  if lower_layout::is_union_decl(decls, src, cre.s, cre.n) {
    ucw := i64(lower_layout::union_words(decls, src, cre.s, cre.n, a))
    emit_rv_expr(pe, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
    mut uk := 0
    while uk < ucw {
      push_str(sb, "  sd a") ; push_int(sb, uk + 1) ; push_str(sb, ", ") ; push_int(sb, off + uk * 8) ; push_str(sb, "(s0)\n")
      uk = uk + 1
    }
    return ucw
  }
  cw := 1 + i64(enum_payload_words(decls, src, cre.s, cre.n, a))
  ## A PAYLOAD-FREE enum call is ONE word, which the scalar fallback below already stores correctly
  ## (`Holder(t = green())` answered right on both backends before this change). Decline it, exactly as
  ## `rv_store_enum_place_at` declines a one-word enum LOCAL, so the emitted text stays byte-identical
  ## for every program that has one and only the dropped payload words are a change.
  if cw < 2 { return 0 }
  emit_rv_expr(pe, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
  mut k := 0
  while k < cw {
    push_str(sb, "  sd a") ; push_int(sb, k) ; push_str(sb, ", ") ; push_int(sb, off + k * 8) ; push_str(sb, "(s0)\n")
    k = k + 1
  }
  cw
}

## The POINTER-relative twin of `rv_store_enum_call_at`. The destination base is at `0(sp)`, but a0..a(w-1)
## still hold the call's result here, so the base goes to t0 — NOT the a1 the surrounding writer uses, which
## is payload word 0 in this case — and is kept for the whole block: the stores in between touch no register.
rv_store_enum_call_atptr := fn(pe : ptr(Expr), off : i64, in out sb : rt::StrBuf, a : rt::Arena, src : ptr(u8), params_head : Option(ptr(mut Param)), pcount : i64, body_head : Option(ptr(mut Stmt)), decls : ptr(rt::Vec), bind_head : Option(ptr(mut Bind)), bind_base : i64) -> i64 {
  cre := rv_call_ret_enum_span(pe, decls, src, a)
  if cre.n == 0 { return 0 }
  ## ISSUE #497, the POINTER-relative twin of the raw-union call arm in `rv_store_enum_call_at`.
  if lower_layout::is_union_decl(decls, src, cre.s, cre.n) {
    ucw := i64(lower_layout::union_words(decls, src, cre.s, cre.n, a))
    emit_rv_expr(pe, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
    push_str(sb, "  ld t0, 0(sp)\n")
    mut uk := 0
    while uk < ucw {
      push_str(sb, "  sd a") ; push_int(sb, uk + 1) ; push_str(sb, ", ") ; push_int(sb, off + uk * 8) ; push_str(sb, "(t0)\n")
      uk = uk + 1
    }
    return ucw
  }
  cw := 1 + i64(enum_payload_words(decls, src, cre.s, cre.n, a))
  ## A PAYLOAD-FREE enum call is ONE word, which the scalar fallback below already stores correctly
  ## (`Holder(t = green())` answered right on both backends before this change). Decline it, exactly as
  ## `rv_store_enum_place_at` declines a one-word enum LOCAL, so the emitted text stays byte-identical
  ## for every program that has one and only the dropped payload words are a change.
  if cw < 2 { return 0 }
  emit_rv_expr(pe, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
  push_str(sb, "  ld t0, 0(sp)\n")
  mut k := 0
  while k < cw {
    push_str(sb, "  sd a") ; push_int(sb, k) ; push_str(sb, ", ") ; push_int(sb, off + k * 8) ; push_str(sb, "(t0)\n")
    k = k + 1
  }
  cw
}

## The words of the struct value `pe` names — a register-returned call, a local, a by-reference
## parameter — or 0 when it names none (#2217).
rv_struct_value_words := fn(pe : ptr(Expr), src : ptr(u8), a : rt::Arena, params_head : Option(ptr(mut Param)), body_head : Option(ptr(mut Stmt)), decls : ptr(rt::Vec)) -> i64 {
  crs := rv_call_ret_struct_span(pe, decls, src, a)
  if crs.n != 0 { return i64(struct_words(decls, src, crs.s, crs.n, a)) }
  vns := ex_var_ns(pe)
  vnl := ex_var_nl(pe)
  if vnl == 0 { return 0 }
  snl := rv_local_struct_nl(body_head, src, vns, vnl, a)
  if snl != 0 { return i64(struct_words(decls, src, rv_local_struct_ns(body_head, src, vns, vnl, a), snl, a)) }
  psnl := rv_param_struct_nl(params_head, src, vns, vnl, a, decls)
  if psnl != 0 and param_find(params_head, src, vns, vnl, a) >= 0 {
    return i64(struct_words(decls, src, rv_param_struct_ns(params_head, src, vns, vnl, a, decls), psnl, a))
  }
  0
}

## #2217 — `pe` is a struct CALL, local or by-reference parameter of 2 to 8 words: delivered into the
## result registers by the struct-return routine and stored in FULL into the frame at `off`. Answers the words
## written, 0 when `pe` is no such value, so every other shape keeps its one-word store.
rv_store_struct_at := fn(pe : ptr(Expr), off : i64, in out sb : rt::StrBuf, a : rt::Arena, src : ptr(u8), params_head : Option(ptr(mut Param)), pcount : i64, body_head : Option(ptr(mut Stmt)), decls : ptr(rt::Vec), bind_head : Option(ptr(mut Bind)), bind_base : i64) -> i64 {
  w := rv_struct_value_words(pe, src, a, params_head, body_head, decls)
  if w < 2 or w > 8 { return 0 }
  emit_rv_struct_value(pe, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
  mut k := 0
  while k < w {
    push_str(sb, "  sd a") ; push_int(sb, k) ; push_str(sb, ", ") ; push_int(sb, off + k * 8) ; push_str(sb, "(s0)\n")
    k = k + 1
  }
  w
}

## #2217 — `pe` is a struct CALL, local or by-reference parameter of 2 to 8 words: delivered into the
## result registers by the struct-return routine and stored in FULL behind the base at the top of the stack. Answers the words
## written, 0 when `pe` is no such value, so every other shape keeps its one-word store.
rv_store_struct_atptr := fn(pe : ptr(Expr), off : i64, in out sb : rt::StrBuf, a : rt::Arena, src : ptr(u8), params_head : Option(ptr(mut Param)), pcount : i64, body_head : Option(ptr(mut Stmt)), decls : ptr(rt::Vec), bind_head : Option(ptr(mut Bind)), bind_base : i64) -> i64 {
  w := rv_struct_value_words(pe, src, a, params_head, body_head, decls)
  if w < 2 or w > 8 { return 0 }
  emit_rv_struct_value(pe, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
  push_str(sb, "  ld t0, 0(sp)\n")
  mut k := 0
  while k < w {
    push_str(sb, "  sd a") ; push_int(sb, k) ; push_str(sb, ", ") ; push_int(sb, off + k * 8) ; push_str(sb, "(t0)\n")
    k = k + 1
  }
  w
}

## Store ONE enum/struct payload VALUE `pe` into the frame at byte offset `off`, returning the WORDS it
## occupies (§8 piece 3b): scalar → 1; struct literal (all-scalar) → its fields; nested enum literal →
## {disc, payload…} recursively (full width); str literal → deferred loud `ebreak` (2 words reserved).
emit_rv_store_payload_at := fn(pe : ptr(Expr), off : i64, in out sb : rt::StrBuf, a : rt::Arena, src : ptr(u8), params_head : Option(ptr(mut Param)), pcount : i64, body_head : Option(ptr(mut Stmt)), decls : ptr(rt::Vec), bind_head : Option(ptr(mut Bind)), bind_base : i64) -> i64 {
  if expr_is_struct_lit(pe) {
    ## A STRUCT literal: write each field at its RUNNING byte offset via the same multi-word writer, so a
    ## field that is itself a nested STRUCT (or enum) lands in full and following fields stay aligned. An
    ## all-scalar struct is byte-identical to a positional store. Lets a NESTED struct literal materialize.
    sns := expr_struct_lit_ns(pe)
    snl := expr_struct_lit_nl(pe)
    mut g : Option(ptr(mut Arg)) = ex_struct_lit_args(pe)
    mut o2 := off
    loop {
      match g {
        Some(gq) => {
          ga := deref(arg_p(gq))
          w := emit_rv_store_payload_at(ga.e, o2, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
          o2 = o2 + w * 8
          g = ga.next
        }
        None => { break }
      }
    }
    return i64(struct_words(decls, src, sns, snl, a))
  }
  if expr_is_enum_lit(pe) {
    pens := expr_enum_lit_ns(pe)
    penl := expr_enum_lit_nl(pe)
    ## ISSUE #497 — a RAW UNION (spec Types §6.3) parses into the SAME kind-3 decl and the same `EnumLit`
    ## construction an enum uses, so `enum_decl_of` — and every arm here that keys on it — answers YES for
    ## one. But `field_words` reserves `union_words` for a union-typed field: the members OVERLAP AT
    ## OFFSET 0 and there is NO discriminant word. The enum arm below is therefore one word too wide AND
    ## one word out of place, SILENTLY: every reader still resolves `field_word_offset`, so the wrong
    ## value surfaces in the field AFTER the union field. Write it the way x86_64's `emit_union_assign`
    ## writes it — the single member payload at word 0 — and report `union_words`. A member that is not
    ## single-payload has no §6.3 layout (multi-payload is additive and undefined; a nullary member
    ## carries no value): a LOUD `ebreak` plus the reserved width, never a silent short store. Gated on
    ## `is_union_decl` → every enum keeps the byte-identical emit (fixpoint-neutral).
    if lower_layout::is_union_decl(decls, src, pens, penl) {
      ulw := i64(lower_layout::union_words(decls, src, pens, penl, a))
      ug := ex_enum_lit_args(pe)
      if ug == 0 {
        push_str(sb, "  ebreak # a payload-free raw-union member has no field layout\n")
        return ulw
      }
      uga := deref(arg_at(ug, "argument list ended early"))
      if uga.next != 0 {
        push_str(sb, "  ebreak # a multi-payload raw-union member has no field layout\n")
        return ulw
      }
      _upw := emit_rv_store_payload_at(uga.e, off, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
      return ulw
    }
    pvidx := variant_index(decls, src, pens, penl, expr_enum_variant_ns(pe), expr_enum_variant_nl(pe), a)
    push_str(sb, "  li a0, ") ; push_int(sb, pvidx) ; push_str(sb, "\n  sd a0, ") ; push_int(sb, off) ; push_str(sb, "(s0)\n")
    mut g : Option(ptr(mut Arg)) = ex_enum_lit_args(pe)
    mut wo := 1
    loop {
      match g {
        Some(gq) => {
          ga := deref(arg_p(gq))
          cw := emit_rv_store_payload_at(ga.e, off + wo * 8, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
          wo = wo + cw
          g = ga.next
        }
        None => { break }
      }
    }
    return 1 + i64(enum_payload_words(decls, src, pens, penl, a))
  }
  ## An ARRAY literal (a `[E; N]` FIELD's value, e.g. `S(pad = 9, arr = [10, 20, 30])`): write each
  ## element at its RUNNING byte offset through the same writer, so a STRUCT/enum element lands in full
  ## and the following elements stay aligned. Advancing by the width each element actually reports means
  ## a heterogeneous literal (a TUPLE, which parses as an ArrayLit too) also lays out correctly.
  if ex_is_array_lit(pe) {
    ## CLAYOUT S4 (#263) — see the aarch64 twin. A BYTE-TIER element array is an IMAGE: the loop below
    ## writes one machine WORD per field at a `struct_words` element stride, while every reader of
    ## `xs[i].f` resolves it through `layout_elem_stride_bytes` + `layout_field_offset_bytes`. Ask the
    ## ONE shared decision and hand each element to the byte-precise whole-value writer instead; the
    ## WORDS returned stay `array_elem_word_reservation` so following fields do not move.
    abe := array_lit_byte_elem(decls, src, pe, a)
    if abe.n != 0 {
      bstride := rv_arr_elem_stride_bytes(src, abe.s, abe.n, a, decls)
      bwords := i64(array_elem_word_reservation(decls, src, abe.s, abe.n, a))
      mut bg : Option(ptr(mut Arg)) = ex_array_lit_ehead(pe)
      mut bo := off
      mut btot := 0
      loop {
        match bg {
          Some(bgq) => {
            bga := deref(arg_p(bgq))
            if expr_is_struct_lit(bga.e) { _bw := rv_std_store_struct(bga.e, bo, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base) }
            if not expr_is_struct_lit(bga.e) { push_str(sb, "  ebreak # mixed byte-tier array literal\n") }
            bo = bo + bstride
            btot = btot + bwords
            bg = bga.next
          }
          None => { break }
        }
      }
      return btot
    }
    mut ag : Option(ptr(mut Arg)) = ex_array_lit_ehead(pe)
    mut ao := off
    mut atot := 0
    loop {
      match ag {
        Some(agq) => {
          aga := deref(arg_p(agq))
          aw := emit_rv_store_payload_at(aga.e, ao, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
          ao = ao + aw * 8
          atot = atot + aw
          ag = aga.next
        }
        None => { break }
      }
    }
    return atot
  }
  if expr_is_str_lit(pe) {
    push_str(sb, "  ebreak # str payload in value position\n")
    return 2
  }
  ## ISSUE #448: an enum PLACE (param / wide local) reaches the frame in FULL, not as one scalar word.
  epw := rv_store_enum_place_at(pe, off, sb, a, src, params_head, pcount, body_head, decls)
  if epw != 0 { return epw }
  ## ISSUE #462: an enum-returning CALL arrives in the RETURN REGISTERS, also in FULL.
  ecw := rv_store_enum_call_at(pe, off, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
  if ecw != 0 { return ecw }
  scw := rv_store_struct_at(pe, off, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
  if scw != 0 { return scw }
  emit_rv_expr(pe, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
  push_str(sb, "  sd a0, ") ; push_int(sb, off) ; push_str(sb, "(s0)\n")
  return 1
}

## The POINTER-relative twin of `emit_rv_store_payload_at`: store the (possibly nested) aggregate value
## `pe` at `[<the address held at the TOP OF THE STACK> + off]`, returning the words written. The base
## address is re-loaded from `0(sp)` immediately before EVERY word store because the nested value emits
## clobber every scratch register (they are stack-BALANCED, so `0(sp)` still holds the base each time).
## This is what lets a whole-ELEMENT write `xs[i] = S(…)` deliver a NESTED struct / `[T; N]`-field
## literal at a RUNTIME index: the one-word-per-argument positional store it replaces dropped every word
## of an aggregate field past the first AND mis-aligned every field after it. For an ALL-SCALAR literal
## the emitted text is byte-identical to that positional store.
emit_rv_store_payload_atptr := fn(pe : ptr(Expr), off : i64, in out sb : rt::StrBuf, a : rt::Arena, src : ptr(u8), params_head : Option(ptr(mut Param)), pcount : i64, body_head : Option(ptr(mut Stmt)), decls : ptr(rt::Vec), bind_head : Option(ptr(mut Bind)), bind_base : i64) -> i64 {
  if expr_is_struct_lit(pe) {
    sns := expr_struct_lit_ns(pe)
    snl := expr_struct_lit_nl(pe)
    mut g : Option(ptr(mut Arg)) = ex_struct_lit_args(pe)
    mut o2 := off
    loop {
      match g {
        Some(gq) => {
          ga := deref(arg_p(gq))
          w := emit_rv_store_payload_atptr(ga.e, o2, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
          o2 = o2 + w * 8
          g = ga.next
        }
        None => { break }
      }
    }
    return i64(struct_words(decls, src, sns, snl, a))
  }
  if expr_is_enum_lit(pe) {
    pens := expr_enum_lit_ns(pe)
    penl := expr_enum_lit_nl(pe)
    ## ISSUE #497, the POINTER-relative twin of the raw-union arm in `emit_rv_store_payload_at`. Same
    ## decision (payload at word 0, `union_words` wide, no discriminant), same loud refusal for a member
    ## that is not single-payload; only the destination base differs.
    if lower_layout::is_union_decl(decls, src, pens, penl) {
      ulw := i64(lower_layout::union_words(decls, src, pens, penl, a))
      ug := ex_enum_lit_args(pe)
      if ug == 0 {
        push_str(sb, "  ebreak # a payload-free raw-union member has no field layout\n")
        return ulw
      }
      uga := deref(arg_at(ug, "argument list ended early"))
      if uga.next != 0 {
        push_str(sb, "  ebreak # a multi-payload raw-union member has no field layout\n")
        return ulw
      }
      _upw := emit_rv_store_payload_atptr(uga.e, off, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
      return ulw
    }
    pvidx := variant_index(decls, src, pens, penl, expr_enum_variant_ns(pe), expr_enum_variant_nl(pe), a)
    push_str(sb, "  li a0, ") ; push_int(sb, pvidx) ; push_str(sb, "\n  ld a1, 0(sp)\n  sd a0, ") ; push_int(sb, off) ; push_str(sb, "(a1)\n")
    mut g : Option(ptr(mut Arg)) = ex_enum_lit_args(pe)
    mut wo := 1
    loop {
      match g {
        Some(gq) => {
          ga := deref(arg_p(gq))
          cw := emit_rv_store_payload_atptr(ga.e, off + wo * 8, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
          wo = wo + cw
          g = ga.next
        }
        None => { break }
      }
    }
    return 1 + i64(enum_payload_words(decls, src, pens, penl, a))
  }
  if ex_is_array_lit(pe) {
    mut ag : Option(ptr(mut Arg)) = ex_array_lit_ehead(pe)
    mut ao := off
    mut atot := 0
    loop {
      match ag {
        Some(agq) => {
          aga := deref(arg_p(agq))
          aw := emit_rv_store_payload_atptr(aga.e, ao, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
          ao = ao + aw * 8
          atot = atot + aw
          ag = aga.next
        }
        None => { break }
      }
    }
    return atot
  }
  if expr_is_str_lit(pe) {
    ## a `str` element payload ({ptr,len}) needs its `.Lstr` rodata emitted — fail LOUD rather than
    ## store a dangling pointer. Reserve 2 words.
    push_str(sb, "  ebreak # str element payload needs its rodata\n")
    return 2
  }
  ## ISSUE #448: the pointer-relative twin of the same enum-place rule.
  epw := rv_store_enum_place_atptr(pe, off, sb, a, src, params_head, pcount, body_head, decls)
  if epw != 0 { return epw }
  ## ISSUE #462: the pointer-relative twin of the same enum-returning-CALL rule.
  ecw := rv_store_enum_call_atptr(pe, off, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
  if ecw != 0 { return ecw }
  scw := rv_store_struct_atptr(pe, off, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
  if scw != 0 { return scw }
  emit_rv_expr(pe, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
  push_str(sb, "  ld a1, 0(sp)\n  sd a0, ") ; push_int(sb, off) ; push_str(sb, "(a1)\n")
  return 1
}

emit_rv_enumval_arg := fn(e : ptr(Expr), in out sb : rt::StrBuf, a : rt::Arena, src : ptr(u8), params_head : Option(ptr(mut Param)), pcount : i64, body_head : Option(ptr(mut Stmt)), decls : ptr(rt::Vec), bind_head : Option(ptr(mut Bind)), bind_base : i64) {
  ens := expr_enum_lit_ns(e)
  enl := expr_enum_lit_nl(e)
  vidx := variant_index(decls, src, ens, enl, expr_enum_variant_ns(e), expr_enum_variant_nl(e), a)
  words := 1 + i64(enum_payload_words(decls, src, ens, enl, a))
  known := variant_known(decls, src, ens, enl, expr_enum_variant_ns(e), expr_enum_variant_nl(e), a)
  ok := known and (RV_AGG + words * 8) <= RV_AGG_LIM
  if ok {
    blk := RV_AGG
    RV_AGG = RV_AGG + words * 8
    push_str(sb, "  li a0, ") ; push_int(sb, vidx) ; push_str(sb, "\n  sd a0, ") ; push_int(sb, blk) ; push_str(sb, "(s0)\n")
    mut g : Option(ptr(mut Arg)) = ex_enum_lit_args(e)
    mut wo := 1
    loop {
      match g {
        Some(gq) => {
          ga := deref(arg_p(gq))
          cw := emit_rv_store_payload_at(ga.e, blk + wo * 8, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
          wo = wo + cw
          g = ga.next
        }
        None => { break }
      }
    }
    push_str(sb, "  addi a0, s0, ") ; push_int(sb, blk) ; push_str(sb, "\n")
  }
  if not ok { push_str(sb, "  ebreak # unsupported aggregate-value argument\n") }
}

## Deliver a struct VALUE `e` into the return registers word k → a_k (a0..a7) — the §8 register
## struct-return convention (piece 2). Handles a StructLit (push each field, pop reverse into a_k), a
## tail struct-returning CALL (the callee already delivered the regs), a struct Var LOCAL (read frame words
## → a_k) or struct PARAM (by-reference — its slot holds the base ptr, read through it). All-scalar, ≤8 words.
emit_rv_struct_value := fn(e : ptr(Expr), in out sb : rt::StrBuf, a : rt::Arena, src : ptr(u8), params_head : Option(ptr(mut Param)), pcount : i64, body_head : Option(ptr(mut Stmt)), decls : ptr(rt::Vec), bind_head : Option(ptr(mut Bind)), bind_base : i64) {
  ## Tuple literals are ArrayLit nodes. Stage scalar components, then reverse-pop into a0..a6.
  if ex_is_array_lit(e) {
    nel := rv_alit_nel(e)
    if nel >= 1 and nel <= 7 {
      mut g : Option(ptr(mut Arg)) = ex_array_lit_ehead(e)
      mut k := 0
      loop {
        match g {
          Some(gq) => {
            ga := deref(arg_p(gq))
            emit_rv_expr(ga.e, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
            push_str(sb, "  addi sp, sp, -16\n  sd a0, 0(sp)\n")
            k = k + 1
            g = ga.next
          }
          None => { break }
        }
      }
      mut j := k
      while j > 0 {
        j = j - 1
        push_str(sb, "  ld a") ; push_int(sb, j) ; push_str(sb, ", 0(sp)\n  addi sp, sp, 16\n")
      }
    }
    if nel < 1 or nel > 7 { push_str(sb, "  ebreak // unsupported tuple return width\n") }
    return
  }
  if expr_is_struct_lit(e) {
    slns := expr_struct_lit_ns(e)
    slnl := expr_struct_lit_nl(e)
    if std_struct_is_native_u8_pair(decls, src, slns, slnl, a) {
      emit_rv_u8_pair_return(e, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
      return
    }
    ## an ALL-SCALAR struct literal: push each 1-word field, pop in REVERSE so word k → a_k (unchanged).
    if rv_struct_all_scalar(decls, src, slns, slnl, a) {
      mut g : Option(ptr(mut Arg)) = ex_struct_lit_args(e)
      mut k := 0
      loop {
        match g {
          Some(gq) => {
            ga := deref(arg_p(gq))
            ## ISSUE #448: an enum PARAM's slot holds the by-reference BLOCK POINTER, so its DISCRIMINANT
            ## has to be read through it before this one-word field store.
            if not rv_emit_enum_param_disc(ga.e, sb, a, src, params_head, body_head, decls) { emit_rv_expr(ga.e, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base) }
            push_str(sb, "  addi sp, sp, -16\n  sd a0, 0(sp)\n")
            k += 1
            g = ga.next
          }
          None => { break }
        }
      }
      mut j := k
      while j > 0 {
        j = j - 1
        push_str(sb, "  ld a") ; push_int(sb, j) ; push_str(sb, ", 0(sp)\n  addi sp, sp, 16\n")
      }
    }
    ## a struct literal WITH an aggregate field (an enum/str field): materialize the full {…} into an
    ## RV_AGG block by field (the multi-word writer), then load its words → a_k. Only ≤8 words reach here.
    if not rv_struct_all_scalar(decls, src, slns, slnl, a) {
      w := i64(struct_words(decls, src, slns, slnl, a))
      emit_rv_aggval_arg(e, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
      push_str(sb, "  mv t0, a0\n")
      mut k := 0
      while k < w { push_str(sb, "  ld a") ; push_int(sb, k) ; push_str(sb, ", ") ; push_int(sb, k * 8) ; push_str(sb, "(t0)\n") ; k = k + 1 }
    }
    return
  }
  crs := rv_call_ret_struct_span(e, decls, src, a)
  if crs.n != 0 {
    emit_rv_expr(e, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
    return
  }
  ns := ex_var_ns(e)
  nl := ex_var_nl(e)
  mut done := false
  if nl != 0 {
    sns := rv_local_struct_ns(body_head, src, ns, nl, a)
    snl := rv_local_struct_nl(body_head, src, ns, nl, a)
    poff := rv_local_off(body_head, src, ns, nl, pcount, a, decls)
    if snl != 0 and poff >= 0 {
      w := i64(struct_words(decls, src, sns, snl, a))
      mut k := 0
      while k < w { push_str(sb, "  ld a") ; push_int(sb, k) ; push_str(sb, ", ") ; push_int(sb, poff + k * 8) ; push_str(sb, "(s0)\n") ; k = k + 1 }
      done = true
    }
    if not done {
      pidx := param_find(params_head, src, ns, nl, a)
      psnl := rv_param_struct_nl(params_head, src, ns, nl, a, decls)
      if pidx >= 0 and psnl != 0 {
        psns := rv_param_struct_ns(params_head, src, ns, nl, a, decls)
        w := i64(struct_words(decls, src, psns, psnl, a))
        push_str(sb, "  ld t0, ") ; push_int(sb, 16 + pidx * 8) ; push_str(sb, "(s0)\n")
        mut k := 0
        while k < w { push_str(sb, "  ld a") ; push_int(sb, k) ; push_str(sb, ", ") ; push_int(sb, k * 8) ; push_str(sb, "(t0)\n") ; k = k + 1 }
        done = true
      }
    }
  }
  if not done { push_str(sb, "  ebreak # unsupported struct return value\n") }
}

## Deliver a WIDE-struct return VALUE `e` THROUGH the LP64 indirect-result pointer (the caller-supplied
## destination, spilled at RV_SRET_SLOT). Three shapes: an ALL-SCALAR struct LITERAL (evaluate each field,
## store it at its word offset — the pointer is RELOADED per field because the field expression may clobber
## scratch), a struct LOCAL (word-copy its frame slots), and a by-reference struct PARAM (word-copy through
## its slot pointer). Anything else is a LOUD `ebreak` (never a silent partial write). LP64 also returns the
## destination pointer in a0, so the epilogue leaves it there.
emit_rv_sret_store := fn(e : ptr(Expr), in out sb : rt::StrBuf, a : rt::Arena, src : ptr(u8), params_head : Option(ptr(mut Param)), pcount : i64, body_head : Option(ptr(mut Stmt)), decls : ptr(rt::Vec), bind_head : Option(ptr(mut Bind)), bind_base : i64) {
  ns := ex_var_ns(e)
  nl := ex_var_nl(e)
  ## WIDE-ENUM SRET (> 8 words): the fn's return type is an ENUM (RV_RET_SRET names it — distinguished from
  ## the wide-STRUCT case by enum_decl_of), so deliver its {disc, payload…} block through the LP64 indirect
  ## result. The destination pointer is reloaded into t1 from RV_SRET_SLOT; t0 is the copy scratch. Three
  ## shapes: `return v` (an enum LOCAL — word-copy its frame slots), `return E.V(payload…)` (materialize the
  ## literal into the RV_ENUM_SRET_BLK scratch via the shared multi-word writer, THEN word-copy — the writer
  ## clobbers a0/t0/t1, so the destination is reloaded after it), and `return mk(…)` (TAIL-FORWARD: hand the
  ## inner wide-enum callee our OWN destination pointer via the INDIRECT one-shot, so it writes straight into
  ## the outer caller's block). Anything else is a LOUD `ebreak`, never a silent partial write. Taken FIRST
  ## because struct_words below would not resolve an enum type name.
  if enum_decl_of(decls, src, RV_RET_SRET_NS, RV_RET_SRET_NL) >= 0 {
    eslot := RV_SRET_SLOT
    ew := 1 + i64(enum_payload_words(decls, src, RV_RET_SRET_NS, RV_RET_SRET_NL, a))
    mut edone := false
    if nl != 0 {
      lenl := rv_local_enum_nl(body_head, src, ns, nl, a)
      loff := rv_local_off(body_head, src, ns, nl, pcount, a, decls)
      if lenl != 0 and loff >= 0 {
        push_str(sb, "  ld t1, ") ; push_int(sb, eslot) ; push_str(sb, "(s0)\n")
        mut ek := 0
        while ek < ew { push_str(sb, "  ld t0, ") ; push_int(sb, loff + ek * 8) ; push_str(sb, "(s0)\n  sd t0, ") ; push_int(sb, ek * 8) ; push_str(sb, "(t1)\n") ; ek = ek + 1 }
        edone = true
      }
    }
    if (not edone) and expr_is_enum_lit(e) {
      eblk := RV_ENUM_SRET_BLK
      evidx := variant_index(decls, src, expr_enum_lit_ns(e), expr_enum_lit_nl(e), expr_enum_variant_ns(e), expr_enum_variant_nl(e), a)
      push_str(sb, "  li a0, ") ; push_int(sb, evidx) ; push_str(sb, "\n  sd a0, ") ; push_int(sb, eblk) ; push_str(sb, "(s0)\n")
      mut eg : Option(ptr(mut Arg)) = ex_enum_lit_args(e)
      mut ewo := 1
      loop {
        match eg {
          Some(egq) => {
            ega := deref(arg_p(egq))
            ecw := emit_rv_store_payload_at(ega.e, eblk + ewo * 8, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
            ewo = ewo + ecw
            eg = ega.next
          }
          None => { break }
        }
      }
      push_str(sb, "  ld t1, ") ; push_int(sb, eslot) ; push_str(sb, "(s0)\n")
      mut eq := 0
      while eq < ew { push_str(sb, "  ld t0, ") ; push_int(sb, eblk + eq * 8) ; push_str(sb, "(s0)\n  sd t0, ") ; push_int(sb, eq * 8) ; push_str(sb, "(t1)\n") ; eq = eq + 1 }
      edone = true
    }
    if not edone {
      ers := rv_call_ret_enum_sret_span(e, decls, src, a)
      if ers.n != 0 {
        eon := RV_SRET_DST_ON
        eof := RV_SRET_DST
        eid := RV_SRET_DST_IND
        RV_SRET_DST_ON = true
        RV_SRET_DST = eslot
        RV_SRET_DST_IND = true
        emit_rv_expr(e, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
        RV_SRET_DST_ON = eon
        RV_SRET_DST = eof
        RV_SRET_DST_IND = eid
        edone = true
      }
    }
    if not edone { push_str(sb, "  ebreak # unsupported enum return value\n") }
    ## LP64 also returns the destination pointer in a0.
    if edone { push_str(sb, "  ld a0, ") ; push_int(sb, eslot) ; push_str(sb, "(s0)\n") }
    return
  }
  w := i64(struct_words(decls, src, RV_RET_SRET_NS, RV_RET_SRET_NL, a))
  slot := RV_SRET_SLOT
  mut done := false
  if expr_is_struct_lit(e) {
    if rv_struct_all_scalar(decls, src, expr_struct_lit_ns(e), expr_struct_lit_nl(e), a) {
      mut g : Option(ptr(mut Arg)) = ex_struct_lit_args(e)
      mut k := 0
      loop {
        match g {
          Some(gq) => {
            ga := deref(arg_p(gq))
            ## ISSUE #448: an enum PARAM's slot holds the by-reference BLOCK POINTER, so its DISCRIMINANT
            ## has to be read through it before this one-word field store.
            if not rv_emit_enum_param_disc(ga.e, sb, a, src, params_head, body_head, decls) { emit_rv_expr(ga.e, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base) }
            push_str(sb, "  ld t1, ") ; push_int(sb, slot) ; push_str(sb, "(s0)\n  sd a0, ") ; push_int(sb, k * 8) ; push_str(sb, "(t1)\n")
            k = k + 1
            g = ga.next
          }
          None => { break }
        }
      }
      done = true
    }
  }
  if (not done) and nl != 0 {
    snl := rv_local_struct_nl(body_head, src, ns, nl, a)
    poff := rv_local_off(body_head, src, ns, nl, pcount, a, decls)
    if snl != 0 and poff >= 0 {
      push_str(sb, "  ld t1, ") ; push_int(sb, slot) ; push_str(sb, "(s0)\n")
      mut k := 0
      while k < w { push_str(sb, "  ld t0, ") ; push_int(sb, poff + k * 8) ; push_str(sb, "(s0)\n  sd t0, ") ; push_int(sb, k * 8) ; push_str(sb, "(t1)\n") ; k = k + 1 }
      done = true
    }
    if not done {
      pidx := param_find(params_head, src, ns, nl, a)
      psnl := rv_param_struct_nl(params_head, src, ns, nl, a, decls)
      if pidx >= 0 and psnl != 0 {
        push_str(sb, "  ld t1, ") ; push_int(sb, slot) ; push_str(sb, "(s0)\n  ld t2, ") ; push_int(sb, 16 + pidx * 8) ; push_str(sb, "(s0)\n")
        mut k := 0
        while k < w { push_str(sb, "  ld t0, ") ; push_int(sb, k * 8) ; push_str(sb, "(t2)\n  sd t0, ") ; push_int(sb, k * 8) ; push_str(sb, "(t1)\n") ; k = k + 1 }
        done = true
      }
    }
  }
  ## `return mk(…)` — SRET TAIL-FORWARD: the return VALUE is itself a call to a wide-struct-returning fn, so
  ## BOTH sides deliver through the LP64 indirect result. Rather than stage the inner result in a scratch
  ## block and copy it through our own destination, hand the INNER call our OWN destination pointer: the
  ## one-shot RV_SRET_DST hand-off in its INDIRECT flavour makes the call arm emit `ld a0, <slot>(s0)` (our
  ## spilled incoming pointer) right before the `call`, so the callee writes straight into the outer caller's
  ## block. Nothing is copied afterwards and no extra frame block is reserved.
  if not done {
    frs := rv_call_ret_sret_span(e, decls, src, a)
    if frs.n != 0 {
      son := RV_SRET_DST_ON
      sof := RV_SRET_DST
      sid := RV_SRET_DST_IND
      RV_SRET_DST_ON = true
      RV_SRET_DST = slot
      RV_SRET_DST_IND = true
      emit_rv_expr(e, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
      RV_SRET_DST_ON = son
      RV_SRET_DST = sof
      RV_SRET_DST_IND = sid
      done = true
    }
  }
  if not done { push_str(sb, "  ebreak # unsupported struct return value\n") }
  if done { push_str(sb, "  ld a0, ") ; push_int(sb, slot) ; push_str(sb, "(s0)\n") }
}

## The payload argument `ga` of the enum literal `e` being RETURNED, delivered and pushed word by word
## (#2217). The words answered are what the caller pops, so an aggregate payload — an enum, a struct —
## travels in full; pushing its first word alone handed the caller a discriminant with nothing behind it.
## Its type is read through the function's RETURN type (`RV_RET_ENUM_*`), which carries the type
## arguments even where the literal names the bare generic. A `str` payload has no register delivery
## here and is a LOUD trap, as it already is in `emit_rv_store_payload_at`.
emit_rv_enum_payload := fn(e : ptr(Expr), ga : Arg, in out sb : rt::StrBuf, a : rt::Arena, src : ptr(u8), params_head : Option(ptr(mut Param)), pcount : i64, body_head : Option(ptr(mut Stmt)), decls : ptr(rt::Vec), bind_head : Option(ptr(mut Bind)), bind_base : i64) -> i64 {
  rns := RV_RET_ENUM_NS
  rnl := RV_RET_ENUM_NL
  mut one := true
  match ex_enum_lit_args(e) {
    Some(hq) => { hd := deref(arg_p(hq)) ; match hd.next { Some(_nq) => { one = false }; None => {} } }
    None => {}
  }
  mut w := 1
  if one and not lower_layout::is_union_decl(decls, src, rns, rnl) {
    pty := variant_payload_type(decls, src, rns, rnl, expr_enum_variant_ns(e), expr_enum_variant_nl(e), a)
    pbn := base_type_name(src, pty.s, pty.n)
    if pty.n != 0 and not lower_layout::is_union_decl(decls, src, pbn.s, pbn.n) { w = i64(agg_words(decls, src, pty.s, pty.n, a)) }
    if w > 1 and enum_decl_of(decls, src, pbn.s, pbn.n) >= 0 {
      RV_RET_ENUM_NS = pbn.s
      RV_RET_ENUM_NL = pbn.n
      emit_rv_enum_value(ga.e, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
      RV_RET_ENUM_NS = rns
      RV_RET_ENUM_NL = rnl
    } else if w > 1 and struct_decl_of(decls, src, pbn.s, pbn.n) >= 0 {
      emit_rv_struct_value(ga.e, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
    } else if w > 1 {
      push_str(sb, "  ebreak # unsupported multi-word enum payload in a return value\n")
    }
  }
  if w == 1 { emit_rv_expr(ga.e, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base) }
  mut j := 0
  while j < w {
    push_str(sb, "  addi sp, sp, -16\n  sd a") ; push_int(sb, j) ; push_str(sb, ", 0(sp)\n")
    j = j + 1
  }
  w
}

## Deliver an ENUM VALUE `e` into the return registers word 0 = disc, word k+1 = payload → a_k (§8 piece 3).
## Handles an EnumLit (push disc + payload, pop reverse into a_k), a tail enum-returning CALL, and an enum
## Var LOCAL / by-reference PARAM. A narrow variant leaves unused high regs uninitialized (never read). ≤8 words.
emit_rv_enum_value := fn(e : ptr(Expr), in out sb : rt::StrBuf, a : rt::Arena, src : ptr(u8), params_head : Option(ptr(mut Param)), pcount : i64, body_head : Option(ptr(mut Stmt)), decls : ptr(rt::Vec), bind_head : Option(ptr(mut Bind)), bind_base : i64) {
  if expr_is_enum_lit(e) {
    vidx := variant_index(decls, src, expr_enum_lit_ns(e), expr_enum_lit_nl(e), expr_enum_variant_ns(e), expr_enum_variant_nl(e), a)
    push_str(sb, "  li a0, ") ; push_int(sb, vidx) ; push_str(sb, "\n  addi sp, sp, -16\n  sd a0, 0(sp)\n")
    mut g : Option(ptr(mut Arg)) = ex_enum_lit_args(e)
    mut k := 1
    loop {
      match g {
        Some(gq) => {
          ga := deref(arg_p(gq))
          k = k + emit_rv_enum_payload(e, ga, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
          g = ga.next
        }
        None => { break }
      }
    }
    mut j := k
    while j > 0 {
      j = j - 1
      push_str(sb, "  ld a") ; push_int(sb, j) ; push_str(sb, ", 0(sp)\n  addi sp, sp, 16\n")
    }
    return
  }
  cre := rv_call_ret_enum_span(e, decls, src, a)
  if cre.n != 0 {
    emit_rv_expr(e, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
    return
  }
  ns := ex_var_ns(e)
  nl := ex_var_nl(e)
  mut done := false
  if nl != 0 {
    lens := rv_local_enum_ns(body_head, src, ns, nl, a)
    lenl := rv_local_enum_nl(body_head, src, ns, nl, a)
    loff := rv_local_off(body_head, src, ns, nl, pcount, a, decls)
    if lenl != 0 and loff >= 0 {
      w := 1 + i64(enum_payload_words(decls, src, lens, lenl, a))
      mut k := 0
      while k < w { push_str(sb, "  ld a") ; push_int(sb, k) ; push_str(sb, ", ") ; push_int(sb, loff + k * 8) ; push_str(sb, "(s0)\n") ; k = k + 1 }
      done = true
    }
    if not done {
      pidx := param_find(params_head, src, ns, nl, a)
      penl := rv_param_enum_nl(params_head, src, ns, nl, decls)
      if pidx >= 0 and penl != 0 {
        pens := rv_param_enum_ns(params_head, src, ns, nl, decls)
        w := 1 + i64(enum_payload_words(decls, src, pens, penl, a))
        push_str(sb, "  ld t0, ") ; push_int(sb, 16 + pidx * 8) ; push_str(sb, "(s0)\n")
        mut k := 0
        while k < w { push_str(sb, "  ld a") ; push_int(sb, k) ; push_str(sb, ", ") ; push_int(sb, k * 8) ; push_str(sb, "(t0)\n") ; k = k + 1 }
        done = true
      }
    }
  }
  if not done { push_str(sb, "  ebreak # unsupported struct return value\n") }
}

## Materialize a struct-RETURNING CALL `f(…)` passed as a call ARGUMENT into a reserved RV_AGG block and
## leave the block ADDRESS in a0 (by-reference aggregate-argument convention, §8 piece 2). The callee
## delivers word k in a_k; store them into the block, then hand its address by reference.
emit_rv_callret_arg := fn(e : ptr(Expr), in out sb : rt::StrBuf, a : rt::Arena, src : ptr(u8), params_head : Option(ptr(mut Param)), pcount : i64, body_head : Option(ptr(mut Stmt)), decls : ptr(rt::Vec), bind_head : Option(ptr(mut Bind)), bind_base : i64) {
  crs := rv_call_ret_struct_span(e, decls, src, a)
  words := i64(struct_words(decls, src, crs.s, crs.n, a))
  ok := crs.n != 0 and (RV_AGG + words * 8) <= RV_AGG_LIM
  if ok {
    blk := RV_AGG
    emit_rv_expr(e, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
    mut k := 0
    while k < words { push_str(sb, "  sd a") ; push_int(sb, k) ; push_str(sb, ", ") ; push_int(sb, blk + k * 8) ; push_str(sb, "(s0)\n") ; k = k + 1 }
    push_str(sb, "  addi a0, s0, ") ; push_int(sb, blk) ; push_str(sb, "\n")
    RV_AGG = RV_AGG + words * 8
  }
  if not ok { push_str(sb, "  ebreak # unsupported aggregate-value argument\n") }
}
## Materialize an enum-RETURNING CALL `f(…)` passed as a call ARGUMENT into a reserved RV_AGG block (§8
## piece 3): the callee delivers word 0 = disc, word k+1 = payload in a0.., stored to the block (full enum
## width), whose address is passed by reference.
emit_rv_enumret_arg := fn(e : ptr(Expr), in out sb : rt::StrBuf, a : rt::Arena, src : ptr(u8), params_head : Option(ptr(mut Param)), pcount : i64, body_head : Option(ptr(mut Stmt)), decls : ptr(rt::Vec), bind_head : Option(ptr(mut Bind)), bind_base : i64) {
  cre := rv_call_ret_enum_span(e, decls, src, a)
  words := 1 + i64(enum_payload_words(decls, src, cre.s, cre.n, a))
  ok := cre.n != 0 and (RV_AGG + words * 8) <= RV_AGG_LIM
  if ok {
    blk := RV_AGG
    emit_rv_expr(e, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
    mut k := 0
    while k < words { push_str(sb, "  sd a") ; push_int(sb, k) ; push_str(sb, ", ") ; push_int(sb, blk + k * 8) ; push_str(sb, "(s0)\n") ; k = k + 1 }
    push_str(sb, "  addi a0, s0, ") ; push_int(sb, blk) ; push_str(sb, "\n")
    RV_AGG = RV_AGG + words * 8
  }
  if not ok { push_str(sb, "  ebreak # unsupported aggregate-value argument\n") }
}

## Materialize a WIDE (SRET) struct-returning CALL `f(…)` passed as a call ARGUMENT into a reserved RV_AGG
## block and leave the block ADDRESS in a0 (LP64 indirect result, argument position). Unlike the 1..8-word
## register struct-return there are no result registers to store from: the callee writes the whole struct
## through the a0 result pointer, and in argument position there is NO destination local to point it at. So
## reserve the block FIRST, hand its base down as the callee's a0 (the RV_SRET_DST one-shot, saved and
## restored so a NESTED / SIBLING wide-returning argument allocates its own DISTINCT block), then pass that
## same block by reference — the aggregate-parameter ABI. Was a fail-loud `ebreak` (no destination in scope).
emit_rv_sretcall_arg := fn(e : ptr(Expr), in out sb : rt::StrBuf, a : rt::Arena, src : ptr(u8), params_head : Option(ptr(mut Param)), pcount : i64, body_head : Option(ptr(mut Stmt)), decls : ptr(rt::Vec), bind_head : Option(ptr(mut Bind)), bind_base : i64) {
  srs := rv_call_ret_sret_span(e, decls, src, a)
  words := i64(struct_words(decls, src, srs.s, srs.n, a))
  ok := srs.n != 0 and (RV_AGG + words * 8) <= RV_AGG_LIM
  if ok {
    blk := RV_AGG
    RV_AGG = RV_AGG + words * 8
    son := RV_SRET_DST_ON
    sof := RV_SRET_DST
    sid := RV_SRET_DST_IND
    RV_SRET_DST_ON = true
    RV_SRET_DST = blk
    RV_SRET_DST_IND = false
    emit_rv_expr(e, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
    RV_SRET_DST_ON = son
    RV_SRET_DST = sof
    RV_SRET_DST_IND = sid
    push_str(sb, "  addi a0, s0, ") ; push_int(sb, blk) ; push_str(sb, "\n")
  }
  if not ok { push_str(sb, "  ebreak # unsupported aggregate-value argument\n") }
}

## The wide-ENUM analogue of emit_rv_sretcall_arg (> 8 words): an enum-returning CALL wider than the
## 8-register budget also delivers through the LP64 indirect result, so in ARGUMENT position it needs the
## same reserved block + a0 hand-off + by-reference pass (the callee's enum param slot takes a POINTER to
## the {disc, payload…} block). Without it the call fell to the `sretcall and (not mysret)` fail-loud path.
emit_rv_enumsret_arg := fn(e : ptr(Expr), in out sb : rt::StrBuf, a : rt::Arena, src : ptr(u8), params_head : Option(ptr(mut Param)), pcount : i64, body_head : Option(ptr(mut Stmt)), decls : ptr(rt::Vec), bind_head : Option(ptr(mut Bind)), bind_base : i64) {
  ers := rv_call_ret_enum_sret_span(e, decls, src, a)
  words := 1 + i64(enum_payload_words(decls, src, ers.s, ers.n, a))
  ok := ers.n != 0 and (RV_AGG + words * 8) <= RV_AGG_LIM
  if ok {
    blk := RV_AGG
    RV_AGG = RV_AGG + words * 8
    son := RV_SRET_DST_ON
    sof := RV_SRET_DST
    sid := RV_SRET_DST_IND
    RV_SRET_DST_ON = true
    RV_SRET_DST = blk
    RV_SRET_DST_IND = false
    emit_rv_expr(e, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
    RV_SRET_DST_ON = son
    RV_SRET_DST = sof
    RV_SRET_DST_IND = sid
    push_str(sb, "  addi a0, s0, ") ; push_int(sb, blk) ; push_str(sb, "\n")
  }
  if not ok { push_str(sb, "  ebreak # unsupported aggregate-value argument\n") }
}

## Emit a WIDE-SRET call used as a bare statement. The value is intentionally discarded, but the ABI still
## requires a valid destination pointer; reserve a frame block and reuse the same one-shot hand-off as an
## SRET call argument. This also covers generic `-> T` calls after their concrete type has been resolved.
emit_rv_sret_discard := fn(e : ptr(Expr), in out sb : rt::StrBuf, a : rt::Arena, src : ptr(u8), params_head : Option(ptr(mut Param)), pcount : i64, body_head : Option(ptr(mut Stmt)), decls : ptr(rt::Vec), bind_head : Option(ptr(mut Bind)), bind_base : i64) {
  srs := rv_call_ret_sret_span(e, decls, src, a)
  ers := rv_call_ret_enum_sret_span(e, decls, src, a)
  mut words := i64(0)
  if srs.n != 0 { words = i64(struct_words(decls, src, srs.s, srs.n, a)) }
  if srs.n == 0 and ers.n != 0 { words = 1 + i64(enum_payload_words(decls, src, ers.s, ers.n, a)) }
  ok := words > 0 and (RV_AGG + words * 8) <= RV_AGG_LIM
  if ok {
    blk := RV_AGG
    RV_AGG = RV_AGG + words * 8
    son := RV_SRET_DST_ON
    sof := RV_SRET_DST
    sid := RV_SRET_DST_IND
    RV_SRET_DST_ON = true
    RV_SRET_DST = blk
    RV_SRET_DST_IND = false
    emit_rv_expr(e, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
    RV_SRET_DST_ON = son
    RV_SRET_DST = sof
    RV_SRET_DST_IND = sid
  }
  if not ok { push_str(sb, "  ebreak # unsupported aggregate-value argument\n") }
}

emit_rv_epilogue := fn(frame : i64, in out sb : rt::StrBuf) {
  ## a float-returning fn delivers its result in fa0: move the value bits (a0) into fa0 before ret.
  if RV_RET_FLOAT { push_str(sb, "  fmv.d.x fa0, a0\n") }
  push_str(sb, "  mv sp, s0\n")
  push_str(sb, "  ld ra, 8(sp)\n  ld s0, 0(sp)\n")
  push_str(sb, "  addi sp, sp, ") ; push_int(sb, frame) ; push_str(sb, "\n")
  push_str(sb, "  ret\n")
}

emit_rv_stmts := fn(list_head : Option(ptr(mut Stmt)), in out sb : rt::StrBuf, a : rt::Arena, src : ptr(u8), params_head : Option(ptr(mut Param)), pcount : i64, body_head : Option(ptr(mut Stmt)), decls : ptr(rt::Vec), frame : i64, bind_head : Option(ptr(mut Bind)), bind_base : i64) {
  mut s : Option(ptr(mut Stmt)) = list_head
  loop {
    match s {
      Some(sq) => {
        st := deref(stmt_p(Stmt, sq))
        match st {
          Stmt::Assign(ns, nl, v, nx) => {
            pn := deref_arr_ptr_name(v)  ## #1828 — `t := deref(p)` takes its array type from p's annotation
            mut pann := CSpan(s = 0, n = 0)
            if pn.n != 0 { pann = rv_local_ann_span(body_head, src, pn.s, pn.n, a) }
            refuse_deref_arr_copy(v, src, ns, nl, rv_local_ann_span(body_head, src, ns, nl, a), pann)  ## #1809/#1811 — a whole fixed-array deref copy is refused here, located
            ## FLAT: a StructLit constructs fields; an EnumLit constructs {disc, payload…}; else scalar store.
            ## #1502 — a DECLARATION inside a nested block (this list is not the function body) of a name that
            ## is a module data binding would store into the binding's `.data` label (the paths below prefer
            ## it to any frame slot), so every later read of it would answer the dead local. Fail loud instead.
            if (not stmt_same(list_head, body_head)) and ast::assign_is_decl(src, ns, nl) and lower_ctx::names_module_data(decls, src, ns, nl) {
              push_str(sb, "  ebreak # unsupported: block-local declaration shadowing a module binding (#1502)\n")
            }
            isslit := expr_is_struct_lit(v)
            iselit := expr_is_enum_lit(v)
            isalit := ex_is_array_lit(v)
            isslice := ex_is_slice(v)
            ## an aggregate-VAR copy `q := p` — RHS is a bare Var naming a struct/enum LOCAL. Word-copy the whole
            ## aggregate from p's slots into q's (a scalar store would drop all but word 0). `copyw` = the source
            ## local's full width; `soff` = its frame base. 0 = not an agg-var copy (a scalar Var stays the store).
            vcns := ex_var_ns(v)
            vcnl := ex_var_nl(v)
            mut copyw := i64(0)
            mut soff := i64(0) - 1
            if vcnl != 0 {
              csl := rv_local_struct_nl(body_head, src, vcns, vcnl, a)
              if csl != 0 { copyw = i64(struct_words(decls, src, rv_local_struct_ns(body_head, src, vcns, vcnl, a), csl, a)) }
              cel := rv_local_enum_nl(body_head, src, vcns, vcnl, a)
              if copyw == 0 and cel != 0 { copyw = 1 + i64(enum_payload_words(decls, src, rv_local_enum_ns(body_head, src, vcns, vcnl, a), cel, a)) }
              if copyw > 0 { soff = rv_local_off(body_head, src, vcns, vcnl, pcount, a, decls) }
            }
            ## a standard-byte aggregate field copy `q := p.inner`: copy the leaf struct's words from its
            ## containing local at the cumulative byte offset. The standard tier only reuses word-copy when
            ## that byte offset is word-aligned; an unaligned aggregate remains fail-loud.
            ## CLAYOUT S3(b) — AND the child must be WORD-GRANULAR: this is a whole-WORD copy into a
            ## destination local that is read back at WORD offsets, so a byte-precise sub-word child (now
            ## constructible) would be silently mis-copied. Measured without the guard: exit 1 where the
            ## pre-S3(b) compiler trapped. A located `ebreak` until the byte-precise copier lands (I11).
            ## CLAYOUT S3(c) — AND WHEN IT IS NOT WORD-GRANULAR, THE BYTE-PRECISE COPIER TAKES IT.
            ## `stdbc` switches the copy LOOP below from words to the shared plan, so every `(not iscopy)`
            ## guard in this arm keeps working (the source place must not be evaluated as a value — the
            ## expression emitter has no aggregate-field load and would emit an `ebreak`). Only a child
            ## OUTSIDE the copier's domain is still a located `ebreak`.
            mut stdbc := false
            mut stdbcts := 0
            mut stdbctl := 0
            if ex_is_field(v) {
              sfp := rv_std_path_ty(v, body_head, src, a, decls)
              if rv_std_path_ok(v, body_head, src, a, decls) and sfp.n != 0 {
                sbn := base_type_name(src, sfp.s, sfp.n)
                wgokC := std_struct_is_word_granular(decls, src, sfp.s, sfp.n, a)
                if struct_decl_of(decls, src, sbn.s, sbn.n) >= 0 and wgokC {
                  srootC := rv_std_path_root_off(v, body_head, src, pcount, a, decls)
                  sboC := rv_std_path_bo(v, body_head, src, a, decls)
                  if srootC >= 0 and sboC >= 0 and ((srootC + sboC) % 8) == 0 {
                    copyw = i64(struct_words(decls, src, sbn.s, sbn.n, a))
                    soff = srootC + sboC
                  }
                }
                mut bckC := 0
                if struct_decl_of(decls, src, sbn.s, sbn.n) >= 0 and (not wgokC) { bckC = std_copy_kind(decls, src, sfp.s, sfp.n, a) }
                if bckC != 0 {
                  srootB := rv_std_path_root_off(v, body_head, src, pcount, a, decls)
                  sboB := rv_std_path_bo(v, body_head, src, a, decls)
                  if srootB >= 0 and sboB >= 0 {
                    copyw = i64(struct_words(decls, src, sfp.s, sfp.n, a))
                    soff = srootB + sboB
                    stdbc = copyw > 0
                    stdbcts = sfp.s
                    stdbctl = sfp.n
                  }
                }
                if struct_decl_of(decls, src, sbn.s, sbn.n) >= 0 and (not wgokC) and (not stdbc) { push_str(sb, "  ebreak # standard byte-layout aggregate field extract outside the byte-precise copier's domain\n") }
              }
            }
            iscopy := copyw > 0 and soff >= 0
            ## a local bound to a struct-RETURNING CALL `p := mk()` (§8 piece 2): store all returned words.
            crs := rv_call_ret_struct_span(v, decls, src, a)
            iscr := crs.n != 0
            ## a local bound to an enum-RETURNING CALL `m := id(…)` (§8 piece 3): store the full enum width.
            cre := rv_call_ret_enum_span(v, decls, src, a)
            iscre := cre.n != 0
            ## a local bound to a WIDE-struct-returning CALL `s := mk(…)` (LP64 indirect result): the local's own
            ## frame slots ARE the destination — hand their address to the call, which writes the struct in place.
            crt := rv_call_ret_sret_span(v, decls, src, a)
            issret := crt.n != 0
            ## a local bound to a WIDE-ENUM-returning CALL `m := mk(…)` (> 8 words, LP64 indirect result): the
            ## local's own frame slots ARE the destination — hand their address to the call and the callee writes
            ## the whole {disc, payload…} block in place. Disjoint from iscre (the ≤8-word register gate).
            cres := rv_call_ret_enum_sret_span(v, decls, src, a)
            isenumsret := cres.n != 0
            ## a whole-ELEMENT copy `x := xs[i]` out of an array of scalar-only structs (a LOCAL array-lit or
            ## an array GLOBAL). The element is `eixw` words wide at base + i*eixw*8; x's own slots (sized to
            ## the same width by `rv_val_words`) receive the copy. 0 = not this shape (a scalar `x := xs[i]`
            ## over a scalar array keeps the ordinary one-word store).
            eixp := rv_index_elem_struct_span(v, src, a, decls)
            mut eixw := i64(0)
            mut eixbyte := false
            mut eixla := false
            mut eixga := false
            mut eixoff := i64(0) - 1
            mut eixnel := i64(0)
            if eixp.n != 0 {
              eibx := ex_index_base(v)
              eins := ex_var_ns(eibx)
              einl := ex_var_nl(eibx)
              eixla = rv_is_array_local(body_head, src, eins, einl, a)
              eixga = (not eixla) and rv_is_array_global(decls, src, eins, einl)
              if eixla { eixoff = rv_local_off(body_head, src, eins, einl, pcount, a, decls) ; eixnel = rv_array_nel(body_head, src, eins, einl, a) }
              if eixga { eixnel = rv_alit_nel(rv_global_value(decls, src, eins, einl)) }
              if (eixla and eixoff >= 0) or eixga {
                if std_array_elem_byte_tier(decls, src, eixp.s, eixp.n, a) { eixw = i64(array_elem_word_reservation(decls, src, eixp.s, eixp.n, a)) ; eixbyte = true }
                if not std_array_elem_byte_tier(decls, src, eixp.s, eixp.n, a) { eixw = i64(struct_words(decls, src, eixp.s, eixp.n, a)) }
              }
            }
            iseix := eixw > 0
            isagg := isslit or iselit or isalit or isslice
            if (not isagg) and (not iscr) and (not iscre) and (not issret) and (not isenumsret) and (not iscopy) and (not iseix) {
              if rv_direct_float_num(v, src, ns, nl, decls, body_head, params_head, pcount, a, bind_head) {
                emit_rv_expr(v, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
                push_str(sb, "  fcvt.d") ; push_str(sb, ".l ft0, a0\n  fmv.x.d a0, ft0\n")
              } else { emit_rv_expr(v, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base) }
            }
            pidx := param_find(params_head, src, ns, nl, a)
            isglob := rv_is_global(decls, src, ns, nl, a)
            poff := rv_local_off(body_head, src, ns, nl, pcount, a, decls)
            mut voff := poff
            if pidx >= 0 { voff = 16 + pidx * 8 }
            mut outscalar := false
            if pidx >= 0 { if rv_param_out_scalar(params_head, src, decls, pidx) { outscalar = true } }
            useframe := (not isagg) and (not iscr) and (not iscre) and (not issret) and (not isenumsret) and (not iscopy) and (not iseix) and (not outscalar) and ((pidx >= 0) or (voff >= 0 and (not isglob)))
            if outscalar { push_str(sb, "  ld t0, ") ; push_int(sb, voff) ; push_str(sb, "(s0)\n  sd a0, 0(t0)\n") }
            if useframe { push_str(sb, "  sd a0, ") ; push_int(sb, voff) ; push_str(sb, "(s0)\n") }
            ## agg-var copy: word-copy p's slots (soff) into q's slots (poff). Only when q has a frame home.
            if iscopy and poff >= 0 and (not stdbc) {
              mut cwk := i64(0)
              while cwk < copyw { push_str(sb, "  ld a0, ") ; push_int(sb, soff + cwk * 8) ; push_str(sb, "(s0)\n  sd a0, ") ; push_int(sb, poff + cwk * 8) ; push_str(sb, "(s0)\n") ; cwk = cwk + 1 }
            }
            ## CLAYOUT S3(c): the same copy, but byte-precise — the child's §6.1 image at `soff` into the
            ## destination's own tier at `poff`, per the shared plan.
            if iscopy and poff >= 0 and stdbc { rv_std_copy(stdbcts, stdbctl, soff, poff, sb, decls, src, a) }
            if iscopy and poff < 0 { push_str(sb, "  ebreak # agg-var copy to unresolved local\n") }
            ## element copy: index → a0, scale by the element width, add the frame/label base into a2, then
            ## word-copy the element into x's slots. a2 survives the copy (no emit call in the loop).
            if iseix and poff >= 0 {
              emit_rv_expr(ex_index_idx(v), sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
              if RV_CHK {
                if eixnel > 0 { push_str(sb, "  li a1, ") ; push_int(sb, eixnel) ; push_str(sb, "\n  bltu a0, a1, 1f\n  ebreak # bounds\n1:\n") }
              }
              if eixbyte {
                push_str(sb, "  li a1, ") ; push_int(sb, i64(layout_elem_stride_bytes(decls, src, eixp.s, eixp.n, a))) ; push_str(sb, "\n  mul a0, a0, a1\n")
                if eixla { push_str(sb, "  add a2, a0, s0\n  addi a2, a2, ") ; push_int(sb, eixoff) ; push_str(sb, "\n") }
                if eixga { push_str(sb, "  la a2, ") ; lower_layout::push_global_label(sb, decls, src, ex_var_ns(ex_index_base(v)), ex_var_nl(ex_index_base(v))) ; push_str(sb, "\n  add a2, a2, a0\n") }
                nbix := i64(std_copy_image_bytes(decls, src, eixp.s, eixp.n, a))
                mut eckb := i64(0)
                while eckb < nbix {
                  push_str(sb, "  lbu a0, ") ; push_int(sb, eckb) ; push_str(sb, "(a2)\n  sb a0, ") ; push_int(sb, poff + eckb) ; push_str(sb, "(s0)\n")
                  eckb = eckb + 1
                }
              }
              if not eixbyte {
                push_str(sb, "  li a1, ") ; push_int(sb, eixw * 8) ; push_str(sb, "\n  mul a0, a0, a1\n")
                if eixla { push_str(sb, "  add a2, a0, s0\n  addi a2, a2, ") ; push_int(sb, eixoff) ; push_str(sb, "\n") }
                if eixga { push_str(sb, "  la a2, ") ; lower_layout::push_global_label(sb, decls, src, ex_var_ns(ex_index_base(v)), ex_var_nl(ex_index_base(v))) ; push_str(sb, "\n  add a2, a2, a0\n") }
                mut eck := i64(0)
                while eck < eixw {
                  push_str(sb, "  ld a0, ") ; push_int(sb, eck * 8) ; push_str(sb, "(a2)\n  sd a0, ") ; push_int(sb, poff + eck * 8) ; push_str(sb, "(s0)\n")
                  eck = eck + 1
                }
              }
            }
            if iseix and poff < 0 { push_str(sb, "  ebreak # array-element copy to unresolved local\n") }
            if (not isagg) and (not iscr) and (not iscre) and (not issret) and (not isenumsret) and (not iscopy) and (not iseix) and (not outscalar) and (not useframe) and isglob {
              push_str(sb, "  la t0, ") ; lower_layout::push_global_label(sb, decls, src, ns, nl) ; push_str(sb, "\n  sd a0, 0(t0)\n")
            }
            if (not isagg) and (not iscr) and (not iscre) and (not issret) and (not isenumsret) and (not iscopy) and (not iseix) and (not outscalar) and (not useframe) and (not isglob) { push_str(sb, "  ebreak # assign to unresolved var\n") }
            ## WIDE-struct (SRET) bind: point the call at the local's slots (a0 = s0 + poff) and let the callee
            ## write the struct straight into them — no post-call word copy.
            if issret {
              if poff >= 0 {
                son := RV_SRET_DST_ON
                sof := RV_SRET_DST
                RV_SRET_DST_ON = true
                RV_SRET_DST = poff
                emit_rv_expr(v, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
                RV_SRET_DST_ON = son
                RV_SRET_DST = sof
              }
              if poff < 0 { push_str(sb, "  ebreak # SRET call result to unresolved local\n") }
            }
            ## WIDE-ENUM (SRET) bind `m := mk(…)`: identical a0 hand-off — set the one-shot destination (m's
            ## frame offset), emit the call (the call arm turns it into `addi a0, s0, <poff>` before the `call`),
            ## and the callee writes the whole {disc, payload…} block into m's slots (nothing to store after).
            ## A global / unresolved destination would need a temp → fail loud.
            if isenumsret {
              if poff >= 0 {
                eon := RV_SRET_DST_ON
                eof := RV_SRET_DST
                RV_SRET_DST_ON = true
                RV_SRET_DST = poff
                emit_rv_expr(v, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
                RV_SRET_DST_ON = eon
                RV_SRET_DST = eof
              }
              if poff < 0 { push_str(sb, "  ebreak # SRET call result to unresolved local\n") }
            }
            ## struct-returning-call bind: emit the call (delivers a0..a_(w-1)), store each word to p's slot.
            if iscr {
              mut crw := i64(struct_words(decls, src, crs.s, crs.n, a))
              if str_at((src + crs.s), 1) == "(" { crw = i64(tuple_words(src, crs.s, crs.n)) }
              if poff >= 0 {
                emit_rv_expr(v, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
                mut ck := 0
                while ck < crw { push_str(sb, "  sd a") ; push_int(sb, ck) ; push_str(sb, ", ") ; push_int(sb, poff + ck * 8) ; push_str(sb, "(s0)\n") ; ck = ck + 1 }
              }
              if poff < 0 { push_str(sb, "  ebreak # SRET call result to unresolved local\n") }
            }
            ## enum-returning-call bind: emit the call (word 0 = disc, word k+1 = payload), store full width.
            if iscre {
              crew := 1 + i64(enum_payload_words(decls, src, cre.s, cre.n, a))
              if poff >= 0 {
                emit_rv_expr(v, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
                mut ck := 0
                while ck < crew { push_str(sb, "  sd a") ; push_int(sb, ck) ; push_str(sb, ", ") ; push_int(sb, poff + ck * 8) ; push_str(sb, "(s0)\n") ; ck = ck + 1 }
              }
              if poff < 0 { push_str(sb, "  ebreak # SRET call result to unresolved local\n") }
            }
            stys := expr_struct_lit_ns(v)
            styn := expr_struct_lit_nl(v)
            ## A module global whose initializer is a STRUCT LITERAL is not what `rv_is_global` reports —
            ## that predicate answers only for scalar and float globals — and `rv_local_off` still hands
            ## back a non-negative frame offset for its name. So every arm below that keys on `poff >= 0`
            ## would materialize the literal into STACK slots nothing reads back, leaving the global at its
            ## initializer with no diagnostic (#704). Decide the destination first, then gate on it.
            mut slitaggglob := false
            slitgv := rv_global_value(decls, src, ns, nl)
            if unchecked bitcast(usize, slitgv) != 0 { if expr_is_struct_lit(slitgv) { slitaggglob = true } }
            slitframe := poff >= 0 and (not slitaggglob)
            slitstd := isslit and slitframe and layout_kind_is_byte(layout_kind(decls, src, stys, styn, a))
            if slitstd { _stdw := rv_std_store_struct(v, poff, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base) }
            slitok := isslit and (not slitstd) and slitframe and rv_struct_all_scalar(decls, src, stys, styn, a)
            if slitok {
              mut g : Option(ptr(mut Arg)) = ex_struct_lit_args(v)
              mut k := 0
              loop {
                match g {
                  Some(gq) => {
                    ga := deref(arg_p(gq))
                    ## ISSUE #448: an enum PARAM's slot holds the by-reference BLOCK POINTER, so its DISCRIMINANT
                    ## has to be read through it before this one-word field store.
                    if not rv_emit_enum_param_disc(ga.e, sb, a, src, params_head, body_head, decls) { emit_rv_expr(ga.e, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base) }
                    push_str(sb, "  sd a0, ") ; push_int(sb, poff + k * 8) ; push_str(sb, "(s0)\n")
                    k += 1
                    g = ga.next
                  }
                  None => { break }
                }
              }
            }
            ## a NESTED struct literal (a field is itself a struct/enum — not all-scalar): materialize the full
            ## FLATTENED value into p's frame slots by writing each field at its RUNNING byte offset via the
            ## recursive multi-word writer. Disjoint from slitok. Only for a real struct decl.
            slitnest := isslit and (not slitok) and (not slitstd) and slitframe and struct_decl_of(decls, src, stys, styn) >= 0
            if slitnest {
              mut sg : Option(ptr(mut Arg)) = ex_struct_lit_args(v)
              mut soff := poff
              loop {
                match sg {
                  Some(sgq) => {
                    sga := deref(arg_p(sgq))
                    sw := emit_rv_store_payload_at(sga.e, soff, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
                    soff = soff + sw * 8
                    sg = sga.next
                  }
                  None => { break }
                }
              }
            }
            ## The same all-scalar store, addressed at the global's `.data` label instead of the frame.
            ## The address is recomputed per field, AFTER the field value is in a0: a field expression is
            ## arbitrary and may clobber any scratch register, which is why the scalar global store above
            ## also emits its `la` after the value rather than before.
            slitglob := isslit and slitaggglob and rv_struct_all_scalar(decls, src, stys, styn, a)
            if slitglob {
              mut gg : Option(ptr(mut Arg)) = ex_struct_lit_args(v)
              mut gk := 0
              loop {
                match gg {
                  Some(ggq) => {
                    gga := deref(arg_p(ggq))
                    if not rv_emit_enum_param_disc(gga.e, sb, a, src, params_head, body_head, decls) { emit_rv_expr(gga.e, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base) }
                    push_str(sb, "  la t0, ") ; lower_layout::push_global_label(sb, decls, src, ns, nl)
                    push_str(sb, "\n  sd a0, ") ; push_int(sb, gk * 8) ; push_str(sb, "(t0)\n")
                    gk += 1
                    gg = gga.next
                  }
                  None => { break }
                }
              }
            }
            ## Still fail-loud for what is left — a NESTED struct literal into a global has no writer yet.
            ## A trap is the acceptable outcome exactly where a wrong value is not.
            if isslit and (not slitok) and (not slitstd) and (not slitnest) and (not slitglob) { push_str(sb, "  ebreak # nested struct literal into a global\n") }
            vidx := variant_index(decls, src, expr_enum_lit_ns(v), expr_enum_lit_nl(v), expr_enum_variant_ns(v), expr_enum_variant_nl(v), a)
            ## enum local construct `s := E.V(p…)`: disc at word 0, then each payload arg via the shared
            ## multi-word writer (scalar / struct / nested-enum payloads — §8 piece 3b; str stays loud).
            elitok := iselit and poff >= 0 and variant_known(decls, src, expr_enum_lit_ns(v), expr_enum_lit_nl(v), expr_enum_variant_ns(v), expr_enum_variant_nl(v), a)
            if elitok {
              push_str(sb, "  li a0, ") ; push_int(sb, vidx) ; push_str(sb, "\n  sd a0, ") ; push_int(sb, poff) ; push_str(sb, "(s0)\n")
              mut eg : Option(ptr(mut Arg)) = ex_enum_lit_args(v)
              mut ewo := 1
              loop {
                match eg {
                  Some(egq) => {
                    ega := deref(arg_p(egq))
                    ecw := emit_rv_store_payload_at(ega.e, poff + ewo * 8, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
                    ewo = ewo + ecw
                    eg = ega.next
                  }
                  None => { break }
                }
              }
            }
            if iselit and (not elitok) { push_str(sb, "  ebreak # unsupported enum construct\n") }
            ## array construct `a := [e0,…]`: store each element at base + k*estride*8. A SCALAR element
            ## (estride 1) is one word; a STRUCT element (a StructLit, estride = struct_words) stores each
            ## positional field at base + (k*estride + fk)*8 (the aggregate-array layout — x86's stride).
            alitok := isalit and poff >= 0
            mut alitbyte := false
            if alitok {
              ag0 := ex_array_lit_ehead(v)
              if ag0 != 0 {
                albe := array_lit_byte_elem(decls, src, v, a)
                if albe.n != 0 {
                  alitbyte = true
                  astrideB := i64(layout_elem_stride_bytes(decls, src, albe.s, albe.n, a))
                  mut abg : Option(ptr(mut Arg)) = ag0
                  mut abo := poff
                  loop {
                    match abg {
                      Some(abgq) => {
                        abga := deref(arg_p(abgq))
                        if expr_is_struct_lit(abga.e) { _abs := rv_std_store_struct(abga.e, abo, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base) }
                        if not expr_is_struct_lit(abga.e) { push_str(sb, "  ebreak # mixed byte-tier array literal\n") }
                        abo = abo + astrideB
                        abg = abga.next
                      }
                      None => { break }
                    }
                  }
                }
              }
            }
            if alitok and (not alitbyte) {
              estrideA := rv_alit_stride(v, src, a, decls)
              mut ag : Option(ptr(mut Arg)) = ex_array_lit_ehead(v)
              mut ak := 0
              loop {
                match ag {
                  Some(agq) => {
                    aga := deref(arg_p(agq))
                    if expr_is_struct_lit(aga.e) {
                      mut fg : Option(ptr(mut Arg)) = ex_struct_lit_args(aga.e)
                      mut fk := 0
                      loop {
                        match fg {
                          Some(fgq) => {
                            fga := deref(arg_p(fgq))
                            emit_rv_expr(fga.e, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
                            push_str(sb, "  sd a0, ") ; push_int(sb, poff + (ak * estrideA + fk) * 8) ; push_str(sb, "(s0)\n")
                            fk += 1
                            fg = fga.next
                          }
                          None => { break }
                        }
                      }
                    }
                    if expr_is_enum_lit(aga.e) {
                      evx := variant_index(decls, src, expr_enum_lit_ns(aga.e), expr_enum_lit_nl(aga.e), expr_enum_variant_ns(aga.e), expr_enum_variant_nl(aga.e), a)
                      push_str(sb, "  li a0, ") ; push_int(sb, evx) ; push_str(sb, "\n  sd a0, ") ; push_int(sb, poff + ak * estrideA * 8) ; push_str(sb, "(s0)\n")
                      mut pg : Option(ptr(mut Arg)) = ex_enum_lit_args(aga.e)
                      mut pk := 1
                      loop {
                        match pg {
                          Some(pgq) => {
                            pga := deref(arg_p(pgq))
                            emit_rv_expr(pga.e, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
                            push_str(sb, "  sd a0, ") ; push_int(sb, poff + (ak * estrideA + pk) * 8) ; push_str(sb, "(s0)\n")
                            pk += 1
                            pg = pga.next
                          }
                          None => { break }
                        }
                      }
                    }
                    if (not expr_is_struct_lit(aga.e)) and (not expr_is_enum_lit(aga.e)) {
                      emit_rv_expr(aga.e, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
                      push_str(sb, "  sd a0, ") ; push_int(sb, poff + ak * estrideA * 8) ; push_str(sb, "(s0)\n")
                    }
                    ak += 1
                    ag = aga.next
                  }
                  None => { break }
                }
              }
            }
            if isalit and (not alitok) { push_str(sb, "  ebreak # unsupported array construct\n") }
            ## range-slice binding `s := base[lo..hi]` — store a 2-word {ptr, len} view (word0 = &base[lo] =
            ## s0 + base-array byte-off + lo*8; word1 = hi - lo). Bounds re-evaluated per use (pure). Only a
            ## scalar frame-array base (`aoff >= 0`) is supported; anything else is fail-loud.
            if isslice {
              sbase := ex_slice_base(v)
              bns := ex_var_ns(sbase)
              bnl := ex_var_nl(sbase)
              aoff := rv_local_off(body_head, src, bns, bnl, pcount, a, decls)
              sliceok := poff >= 0 and bnl != 0 and rv_is_array_local(body_head, src, bns, bnl, a) and aoff >= 0
              if sliceok {
                ## word1 = hi - lo
                emit_rv_expr(ex_slice_hi(v), sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
                push_str(sb, "  addi sp, sp, -16\n  sd a0, 0(sp)\n")
                emit_rv_expr(ex_slice_lo(v), sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
                push_str(sb, "  mv a1, a0\n  ld a0, 0(sp)\n  addi sp, sp, 16\n  sub a0, a0, a1\n  sd a0, ")
                push_int(sb, poff + 8) ; push_str(sb, "(s0)\n")
                ## word0 = &base[lo] = s0 + aoff + lo*estride*8 (estride = the base array's element words —
                ## 1 for a scalar array, byte-identical `slli 3`; struct/enum element scales lo by estride*8).
                estrideS := rv_iter_stride(body_head, src, sbase, a, decls)
                emit_rv_expr(ex_slice_lo(v), sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
                if estrideS == 1 { push_str(sb, "  slli a0, a0, 3\n") }
                if estrideS != 1 { push_str(sb, "  li a1, ") ; push_int(sb, estrideS * 8) ; push_str(sb, "\n  mul a0, a0, a1\n") }
                push_str(sb, "  add a0, a0, s0\n  addi a0, a0, ")
                push_int(sb, aoff) ; push_str(sb, "\n  sd a0, ")
                push_int(sb, poff) ; push_str(sb, "(s0)\n")
              }
              if not sliceok { push_str(sb, "  ebreak # unsupported slice argument\n") }
            }
            s = nx
          }
          Stmt::IndexAssign(ibase, iidx, ival, nx) => {
            ## `a[i] = v` for an ARRAY local: value → a0 (pushed), index → a0, addr = s0 + i*8 (+ base off in
            ## the store immediate), store.
            bns := ex_var_ns(ibase)
            bnl := ex_var_nl(ibase)
            mut isslice := false
            if bnl != 0 { if is_slice_local(body_head, src, bns, bnl, a) { isslice = true } }
            isarr := bnl != 0 and rv_is_array_local(body_head, src, bns, bnl, a)
            pidxS := param_find(params_head, src, bns, bnl, a)
            mut isparamslice := false
            if (not isslice) and (not isarr) and pidxS >= 0 {
              if rv_slice_param_u64(params_head, src, bns, bnl) { isparamslice = true }
            }
            if (not isslice) and (not isarr) and pidxS >= 0 {
              if rv_slice_param_u32(params_head, src, bns, bnl) { isparamslice = true }
            }
            aoff := rv_local_off(body_head, src, bns, bnl, pcount, a, decls)
            ## `xs[i] = v` — a whole-ELEMENT write into a fixed array of scalar-only STRUCTS (a LOCAL
            ## array-lit or an array GLOBAL). MUST be tested BEFORE the scalar `isarr` path: that path
            ## scales the index by 8 and stores ONE word, which for a multi-word element would land on the
            ## wrong element AND drop every field but the first — a silent miscompile.
            easp := rv_arrname_elem_struct_span(src, bns, bnl, a, decls)
            eaisla := easp.n != 0 and rv_is_array_local(body_head, src, bns, bnl, a)
            eaisga := easp.n != 0 and (not eaisla) and rv_is_array_global(decls, src, bns, bnl)
            ## the RHS must be a struct LITERAL of that type, or a bare Var naming a struct LOCAL (frame copy).
            eaislit := easp.n != 0 and expr_is_struct_lit(ival)
            eavnl := ex_var_nl(ival)
            mut eavoff := i64(0) - 1
            if easp.n != 0 and (not eaislit) and eavnl != 0 {
              if rv_local_struct_nl(body_head, src, ex_var_ns(ival), eavnl, a) != 0 { eavoff = rv_local_off(body_head, src, ex_var_ns(ival), eavnl, pcount, a, decls) }
            }
            eaok := (eaisla or eaisga) and (eaislit or eavoff >= 0) and ((not eaisla) or aoff >= 0)
            mut eabyte := false
            if easp.n != 0 and std_array_elem_byte_tier(decls, src, easp.s, easp.n, a) { eabyte = true }
            ## the DEEP write shape: the base is not a bare array Var (`xs[i].arr[j] = v`), addressed by
            ## composition with a SCALAR one-word leaf. Tried last, after every closed-formula path.
            diaty := rv_place_idx_ty(ibase, body_head, src, a, decls)
            mut deepia := false
            if diaty.n != 0 {
              if ty_is_scalar(diaty.s, diaty.n, decls, src) {
                if rv_place_idx_ok(ibase, body_head, src, params_head, pcount, a, decls) { deepia = true }
              }
            }
            stdidxAssignTy := rv_std_idx_path_ty(ibase, body_head, src, a, decls)
            stdidxAssignEl := lower_ctx::arrty_elem(src, stdidxAssignTy.s, stdidxAssignTy.n)
            mut stdidxassign := false
            if rv_std_idx_path_ok(ibase, body_head, src, a, decls) and stdidxAssignEl.n != 0 and scalar_byte_size(src, stdidxAssignEl.s, stdidxAssignEl.n) == 1 { stdidxassign = true }
            if stdidxassign {
              ## `xs[i].data[j] = v`: preserve value and inner index while composing the outer element,
              ## then store exactly one byte at the nested array element.
              emit_rv_expr(ival, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
              push_str(sb, "  addi sp, sp, -16\n  sd a0, 0(sp)\n")
              emit_rv_expr(iidx, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
              push_str(sb, "  addi sp, sp, -16\n  sd a0, 0(sp)\n")
              emit_rv_place_idx_addr(rv_std_idx_root_arr(ibase), rv_std_idx_root_idx(ibase), sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
              siboA := rv_std_idx_path_bo(ibase, body_head, src, a, decls)
              if siboA != 0 { push_str(sb, "  li a1, ") ; push_int(sb, siboA) ; push_str(sb, "\n  add a0, a0, a1\n") }
              push_str(sb, "  ld a1, 0(sp)\n  addi sp, sp, 16\n")
              if RV_CHK {
                snelA := arrty_nel(src, stdidxAssignTy.s, stdidxAssignTy.n)
                if snelA > 0 { push_str(sb, "  li a2, ") ; push_int(sb, snelA) ; push_str(sb, "\n  bltu a1, a2, 1f\n  ebreak # bounds\n1:\n") }
              }
              push_str(sb, "  add a0, a0, a1\n  ld a2, 0(sp)\n  addi sp, sp, 16\n  sb a2, 0(a0)\n")
            }
            else if eaok {
              eaw := i64(struct_words(decls, src, easp.s, easp.n, a))
              mut eanel := 0
              if eaisla { eanel = rv_array_nel(body_head, src, bns, bnl, a) }
              if eaisga { eanel = rv_alit_nel(rv_global_value(decls, src, bns, bnl)) }
              ## element ADDRESS once → kept on the stack (each field emit clobbers the scratch registers).
              emit_rv_expr(iidx, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
              if RV_CHK {
                if eanel > 0 { push_str(sb, "  li a1, ") ; push_int(sb, eanel) ; push_str(sb, "\n  bltu a0, a1, 1f\n  ebreak # bounds\n1:\n") }
              }
              mut estrideB := eaw * 8
              if eabyte { estrideB = i64(layout_elem_stride_bytes(decls, src, easp.s, easp.n, a)) }
              push_str(sb, "  li a1, ") ; push_int(sb, estrideB) ; push_str(sb, "\n  mul a0, a0, a1\n")
              if eaisla { push_str(sb, "  add a0, a0, s0\n  addi a0, a0, ") ; push_int(sb, aoff) ; push_str(sb, "\n") }
              if eaisga { push_str(sb, "  la a2, ") ; lower_layout::push_global_label(sb, decls, src, bns, bnl) ; push_str(sb, "\n  add a0, a0, a2\n") }
              push_str(sb, "  addi sp, sp, -16\n  sd a0, 0(sp)\n")
              if eaislit and eabyte { _stdp := rv_std_store_struct_atptr(ival, 0, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base) }
              if eaislit and (not eabyte) {
                ## each field at its RUNNING byte offset through the pointer-relative multi-word writer, so a
                ## NESTED struct / `[T; N]` field of the element literal lands in FULL and the fields after it
                ## stay aligned. Byte-identical to the old one-word-per-argument store for an all-scalar element.
                mut efg : Option(ptr(mut Arg)) = ex_struct_lit_args(ival)
                mut efo := i64(0)
                loop {
                  match efg {
                    Some(efgq) => {
                      efa := deref(arg_p(efgq))
                      efw := emit_rv_store_payload_atptr(efa.e, efo, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
                      efo = efo + efw * 8
                      efg = efa.next
                    }
                    None => { break }
                  }
                }
              }
              if (not eaislit) and eabyte {
                nbp := i64(std_copy_image_bytes(decls, src, easp.s, easp.n, a))
                mut ebk := i64(0)
                while ebk < nbp {
                  push_str(sb, "  lbu a0, ") ; push_int(sb, eavoff + ebk) ; push_str(sb, "(s0)\n  ld a1, 0(sp)\n  sb a0, ") ; push_int(sb, ebk) ; push_str(sb, "(a1)\n")
                  ebk = ebk + 1
                }
              }
              if (not eaislit) and (not eabyte) {
                mut evk := i64(0)
                while evk < eaw {
                  push_str(sb, "  ld a0, ") ; push_int(sb, eavoff + evk * 8) ; push_str(sb, "(s0)\n  ld a1, 0(sp)\n  sd a0, ") ; push_int(sb, evk * 8) ; push_str(sb, "(a1)\n")
                  evk = evk + 1
                }
              }
              push_str(sb, "  addi sp, sp, 16\n")
            }
            else if easp.n != 0 { push_str(sb, "  ebreak # unsupported aggregate array-element assign\n") }
            else if isparamslice {
              ## Bounded word-granular Slice(u64)/Slice(u32) PARAM write: the slot points to the caller's
              ## two-word pair. Preserve the value across index evaluation, check the runtime length, then
              ## store through the data pointer. RV64's ordinary scalar-array model reserves one word per
              ## element, so both supported types use the existing 8-byte stride/store. Unsupported element
              ## sizes and shapes do not enter this branch and remain an explicit ebreak.
              emit_rv_expr(ival, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
              push_str(sb, "  addi sp, sp, -16\n  sd a0, 0(sp)\n")
              emit_rv_expr(iidx, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
              pslotS := 16 + pidxS * 8
              if RV_CHK {
                push_str(sb, "  ld t0, ") ; push_int(sb, pslotS) ; push_str(sb, "(s0)\n  ld t1, 8(t0)\n  bltu a0, t1, 1f\n  ebreak # bounds\n1:\n")
              }
              push_str(sb, "  slli a0, a0, 3\n  ld t0, ") ; push_int(sb, pslotS) ; push_str(sb, "(s0)\n  ld t1, 0(t0)\n  add t1, t1, a0\n  ld a1, 0(sp)\n  addi sp, sp, 16\n  sd a1, 0(t1)\n")
            }
            else if isslice and aoff >= 0 {
              ## `s[i] = v` through a range-slice VIEW: store v at ptr (word0) + i*8. Bounds vs the runtime
              ## len (word1 at aoff+8) with t0 scratch (a0=index, a1=value, a2=ptr). Dropped under `unchecked`.
              emit_rv_expr(ival, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
              push_str(sb, "  addi sp, sp, -16\n  sd a0, 0(sp)\n")
              emit_rv_expr(iidx, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
              if RV_CHK {
                push_str(sb, "  ld t0, ") ; push_int(sb, aoff + 8) ; push_str(sb, "(s0)\n  bltu a0, t0, 1f\n  ebreak # bounds\n1:\n")
              }
              push_str(sb, "  slli a0, a0, 3\n  ld a2, ") ; push_int(sb, aoff) ; push_str(sb, "(s0)\n  add a2, a2, a0\n  ld a1, 0(sp)\n  addi sp, sp, 16\n  sd a1, 0(a2)\n")
            }
            else if isarr and aoff >= 0 {
              emit_rv_expr(ival, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
              push_str(sb, "  addi sp, sp, -16\n  sd a0, 0(sp)\n")
              emit_rv_expr(iidx, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
              push_str(sb, "  slli a0, a0, 3\n  add a0, a0, s0\n  ld a1, 0(sp)\n  addi sp, sp, 16\n  sd a1, ") ; push_int(sb, aoff) ; push_str(sb, "(a0)\n")
            }
            else if bnl != 0 and rv_is_array_global(decls, src, bns, bnl) {
              ## `TABLE[i] = v` on an ARRAY GLOBAL: store v at LABEL + i*8 (value pushed, index → a0, base
              ## label → a2). Bounds vs the static element count (dropped under `unchecked`).
              emit_rv_expr(ival, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
              push_str(sb, "  addi sp, sp, -16\n  sd a0, 0(sp)\n")
              emit_rv_expr(iidx, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
              if RV_CHK {
                gnelW := rv_alit_nel(rv_global_value(decls, src, bns, bnl))
                if gnelW > 0 { push_str(sb, "  li t0, ") ; push_int(sb, gnelW) ; push_str(sb, "\n  bltu a0, t0, 1f\n  ebreak # bounds\n1:\n") }
              }
              push_str(sb, "  slli a0, a0, 3\n  la a2, ") ; lower_layout::push_global_label(sb, decls, src, bns, bnl) ; push_str(sb, "\n  add a2, a2, a0\n  ld a1, 0(sp)\n  addi sp, sp, 16\n  sd a1, 0(a2)\n")
            }
            else if deepia {
              ## `xs[i].arr[j] = v` — a DEEP element WRITE (the base is a FIELD, not a bare Var, so no closed
              ## frame formula exists). Value → a0 and PUSHED first: the address composition below evaluates
              ## the index and clobbers every scratch register. The composition is stack-BALANCED, so the
              ## pushed value is still at `0(sp)` when the address lands in a0.
              emit_rv_expr(ival, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
              push_str(sb, "  addi sp, sp, -16\n  sd a0, 0(sp)\n")
              emit_rv_place_idx_addr(ibase, iidx, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
              push_str(sb, "  ld a1, 0(sp)\n  addi sp, sp, 16\n  sd a1, 0(a0)\n")
            }
            else { push_str(sb, "  ebreak # aggregate array-element argument: element address not resolvable\n") }
            s = nx
          }
          Stmt::FieldAssign(bns, bnl, fns, fnl, fv, nx) => {
            ## `p.f = v` for a struct LOCAL p: evaluate v → a0, store at (p base + field word offset).
            stys := rv_local_struct_ns(body_head, src, bns, bnl, a)
            styn := rv_local_struct_nl(body_head, src, bns, bnl, a)
            poff := rv_local_off(body_head, src, bns, bnl, pcount, a, decls)
            mut stdhandled := false
            if styn != 0 and poff >= 0 and layout_kind_is_byte(layout_kind(decls, src, stys, styn, a)) {
              sbo := standard_field_byte_offset(decls, src, stys, styn, fns, fnl, a)
              sft := field_type_span(decls, src, stys, styn, fns, fnl, a)
              if sbo >= 0 and sft.n != 0 {
                if std_ty_aggregate(sft.s, sft.n, decls, src) {
                  if expr_is_struct_lit(fv) { _stdw := rv_std_store_struct(fv, poff + sbo, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base) }
                  if not expr_is_struct_lit(fv) { push_str(sb, "  ebreak # unsupported standard aggregate field assign\n") }
                  stdhandled = true
                }
                if not std_ty_aggregate(sft.s, sft.n, decls, src) {
                  emit_rv_expr(fv, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
                  rv_std_store_scalar(poff + sbo, scalar_byte_size(src, sft.s, sft.n), sb)
                  stdhandled = true
                }
              }
            }
            if not stdhandled { emit_rv_expr(fv, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base) }
            ## gate on THIS FIELD being scalar (not the whole struct) — mirrors the Field-READ localok gate.
            ok := (not stdhandled) and styn != 0 and poff >= 0 and rv_field_is_scalar(decls, src, stys, styn, fns, fnl, a)
            if ok {
              woff := field_word_offset(decls, src, stys, styn, fns, fnl, a)
              push_str(sb, "  sd a0, ") ; push_int(sb, poff + woff * 8) ; push_str(sb, "(s0)\n")
            }
            ## `q.f = v` for a struct PARAM q (by-reference: `in out q : Box(T)` / a by-value struct param) —
            ## the param slot holds the base ADDRESS, so store v at `[base + field word offset]`. Mirrors the
            ## Field-READ paramok path; resolves the generic-struct param type via rv_param_struct_ns/nl.
            pidxFA := param_find(params_head, src, bns, bnl, a)
            pstys := rv_param_struct_ns(params_head, src, bns, bnl, a, decls)
            pstyn := rv_param_struct_nl(params_head, src, bns, bnl, a, decls)
            paramok := (not ok) and pidxFA >= 0 and pstyn != 0 and rv_struct_all_scalar(decls, src, pstys, pstyn, a)
            if paramok {
              woffP := field_word_offset(decls, src, pstys, pstyn, fns, fnl, a)
              push_str(sb, "  ld t1, ") ; push_int(sb, 16 + pidxFA * 8) ; push_str(sb, "(s0)\n  sd a0, ") ; push_int(sb, woffP * 8) ; push_str(sb, "(t1)\n")
            }
            ## `G.f = v` for a struct GLOBAL G: store a0 at LABEL + field word offset (scalar field only).
            ## Disjoint from the local path (a global has no frame slot → poff < 0 → ok false).
            gv := rv_global_value(decls, src, bns, bnl)
            mut gok := false
            if unchecked bitcast(usize, gv) != 0 { if expr_is_struct_lit(gv) {
              gstys := expr_struct_lit_ns(gv)
              gstyn := expr_struct_lit_nl(gv)
              gfts := field_type_span(decls, src, gstys, gstyn, fns, fnl, a)
              if ty_is_scalar(gfts.s, gfts.n, decls, src) {
                gwoff := field_word_offset(decls, src, gstys, gstyn, fns, fnl, a)
                if gwoff >= 0 {
                  gok = true
                  push_str(sb, "  la t1, ") ; lower_layout::push_global_label(sb, decls, src, bns, bnl) ; push_str(sb, "\n  sd a0, ") ; push_int(sb, gwoff * 8) ; push_str(sb, "(t1)\n")
                }
              }
            } }
            if (not stdhandled) and (not ok) and (not gok) and (not paramok) { push_str(sb, "  ebreak # unsupported field assign\n") }
            s = nx
          }
          ## `G.a.b.c = v` — a nested scalar-field WRITE of a struct GLOBAL at ANY depth. Resolve the
          ## cumulative `.data` word offset (nested structs flattened) and store a0.
          Stmt::FieldPathAssign(place, fpv, nx) => {
            emit_rv_expr(fpv, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
            stdft := rv_std_path_ty(place, body_head, src, a, decls)
            stdfpok := rv_std_path_ok(place, body_head, src, a, decls) and stdft.n != 0 and (not std_ty_aggregate(stdft.s, stdft.n, decls, src))
            if stdfpok {
              sroot := rv_std_path_root_off(place, body_head, src, pcount, a, decls)
              sbo := rv_std_path_bo(place, body_head, src, a, decls)
              rv_std_store_scalar(sroot + sbo, scalar_byte_size(src, stdft.s, stdft.n), sb)
            }
            gtype := rv_gchain_type(place, decls, src, a)
            gwoff := rv_gchain_woff(place, decls, src, a)
            groot := rv_gchain_root(place)
            gpok := gwoff >= 0 and gtype.n != 0 and ty_is_scalar(gtype.s, gtype.n, decls, src)
            if gpok {
              push_str(sb, "  la t1, ") ; lower_layout::push_global_label(sb, decls, src, groot.s, groot.n) ; push_str(sb, "\n  sd a0, ") ; push_int(sb, gwoff * 8) ; push_str(sb, "(t1)\n")
            }
            ## `c.v.a = e` — the LOCAL dual: a nested scalar-field WRITE of a struct LOCAL at ANY depth. Resolve
            ## the cumulative frame WORD offset (nested structs flattened) through the chain rooted at a struct
            ## local and store a0 at (root frame base + off*8). Disjoint from gpok.
            lroot := rv_gchain_root(place)
            ltype := rv_lchain_type(place, body_head, src, a, decls)
            lwoff := rv_lchain_woff(place, body_head, src, a, decls)
            lrootoff := rv_local_off(body_head, src, lroot.s, lroot.n, pcount, a, decls)
            lpok := (not stdfpok) and lwoff >= 0 and lrootoff >= 0 and ltype.n != 0 and ty_is_scalar(ltype.s, ltype.n, decls, src)
            if lpok { push_str(sb, "  sd a0, ") ; push_int(sb, lrootoff + lwoff * 8) ; push_str(sb, "(s0)\n") }
            ## `xs[i].b.c.cx = v` — the DEEP dual: the chain is rooted at an array ELEMENT (a RUNTIME address),
            ## so no cumulative frame offset exists. The value is already in a0 — PUSH it, compose the leaf
            ## address (that emit clobbers every scratch register), pop the value and store one word.
            mut deepfp := false
            if (not stdfpok) and (not gpok) and (not lpok) {
              if rv_deep_scalar_ok(place, body_head, src, params_head, pcount, a, decls) { deepfp = true }
            }
            if deepfp {
              push_str(sb, "  addi sp, sp, -16\n  sd a0, 0(sp)\n")
              emit_rv_place_addr(place, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
              push_str(sb, "  ld a1, 0(sp)\n  addi sp, sp, 16\n")
              if rv_std_idx_path_ok(place, body_head, src, a, decls) {
                ptyb := rv_std_idx_path_ty(place, body_head, src, a, decls)
                pwb := scalar_byte_size(src, ptyb.s, ptyb.n)
                if pwb == 1 { push_str(sb, "  sb a1, 0(a0)\n") }
                if pwb == 2 { push_str(sb, "  sh a1, 0(a0)\n") }
                if pwb == 4 { push_str(sb, "  sw a1, 0(a0)\n") }
                if pwb == 8 { push_str(sb, "  sd a1, 0(a0)\n") }
              }
              if not rv_std_idx_path_ok(place, body_head, src, a, decls) { push_str(sb, "  sd a1, 0(a0)\n") }
            }
            if (not stdfpok) and (not gpok) and (not lpok) and (not deepfp) { push_str(sb, "  ebreak # unsupported field-path assign\n") }
            s = nx
          }
          ## `xs[i].f = e` — a scalar FIELD write into an ELEMENT of a fixed array of scalar-only structs
          ## (a LOCAL array-lit or an array GLOBAL): the WRITE dual of the `xs[i].f` read. Evaluate the value
          ## → a0 and PUSH it (the index expr clobbers every scratch register), form the element base in a2,
          ## then store the popped value at (element base + woff*8). Bounds vs the STATIC element count
          ## (dropped under `unchecked`, CG-7). Any other shape stays fail-loud.
          Stmt::IndexFieldAssign(ifb, ifi, iffs, iffl, ifv, ifnx) => {
            fins := ex_var_ns(ifb)
            finl := ex_var_nl(ifb)
            fesp := rv_arrname_elem_struct_span(src, fins, finl, a, decls)
            fla := fesp.n != 0 and rv_is_array_local(body_head, src, fins, finl, a)
            fga := fesp.n != 0 and (not fla) and rv_is_array_global(decls, src, fins, finl)
            faoff := rv_local_off(body_head, src, fins, finl, pcount, a, decls)
            ## THIS FIELD must be SCALAR — an element struct may now carry a nested aggregate field, and a
            ## one-word `sd` at its offset would silently write only its word 0 (leaving the rest stale).
            ffscal := fesp.n != 0 and rv_field_is_scalar(decls, src, fesp.s, fesp.n, iffs, iffl, a)
            ifok := ffscal and ((fla and faoff >= 0) or fga)
            mut fbyte := false
            if fesp.n != 0 and std_array_elem_byte_tier(decls, src, fesp.s, fesp.n, a) { fbyte = true }
            if ifok {
              fstr := i64(struct_words(decls, src, fesp.s, fesp.n, a))
              fwof := field_word_offset(decls, src, fesp.s, fesp.n, iffs, iffl, a)
              mut fstrb := fstr * 8
              mut fwoffb := fwof * 8
              if fbyte { fstrb = i64(layout_elem_stride_bytes(decls, src, fesp.s, fesp.n, a)) ; fwoffb = layout_field_offset_bytes(decls, src, fesp.s, fesp.n, iffs, iffl, a) }
              mut fnel := 0
              if fla { fnel = rv_array_nel(body_head, src, fins, finl, a) }
              if fga { fnel = rv_alit_nel(rv_global_value(decls, src, fins, finl)) }
              emit_rv_expr(ifv, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
              push_str(sb, "  addi sp, sp, -16\n  sd a0, 0(sp)\n")
              emit_rv_expr(ifi, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
              if RV_CHK {
                if fnel > 0 { push_str(sb, "  li a1, ") ; push_int(sb, fnel) ; push_str(sb, "\n  bltu a0, a1, 1f\n  ebreak # bounds\n1:\n") }
              }
              push_str(sb, "  li a1, ") ; push_int(sb, fstrb) ; push_str(sb, "\n  mul a0, a0, a1\n")
              if fla { push_str(sb, "  add a2, a0, s0\n  addi a2, a2, ") ; push_int(sb, faoff) ; push_str(sb, "\n") }
              if fga { push_str(sb, "  la a2, ") ; lower_layout::push_global_label(sb, decls, src, fins, finl) ; push_str(sb, "\n  add a2, a2, a0\n") }
              push_str(sb, "  ld a0, 0(sp)\n  addi sp, sp, 16\n")
              if fbyte {
                ftf := field_type_span(decls, src, fesp.s, fesp.n, iffs, iffl, a)
                fwf := scalar_byte_size(src, ftf.s, ftf.n)
                if fwf == 1 { push_str(sb, "  sb a0, ") ; push_int(sb, fwoffb) ; push_str(sb, "(a2)\n") }
                if fwf == 2 { push_str(sb, "  sh a0, ") ; push_int(sb, fwoffb) ; push_str(sb, "(a2)\n") }
                if fwf == 4 { push_str(sb, "  sw a0, ") ; push_int(sb, fwoffb) ; push_str(sb, "(a2)\n") }
                if fwf == 8 { push_str(sb, "  sd a0, ") ; push_int(sb, fwoffb) ; push_str(sb, "(a2)\n") }
              }
              if not fbyte { push_str(sb, "  sd a0, ") ; push_int(sb, fwoffb) ; push_str(sb, "(a2)\n") }
            }
            ## `b.cells[i].m = v` — the DEEP dual: the indexed base is an inline `[Struct; N]` FIELD (or any
            ## composable place), so the element address is COMPOSED and the scalar field stored at its word
            ## offset within the element. Value evaluated and PUSHED first (the composition clobbers scratch).
            difty := rv_place_idx_ty(ifb, body_head, src, a, decls)
            mut deepif := false
            if (not ifok) and difty.n != 0 {
              if struct_decl_of(decls, src, difty.s, difty.n) >= 0 {
                if rv_field_is_scalar(decls, src, difty.s, difty.n, iffs, iffl, a) {
                  if rv_place_idx_ok(ifb, body_head, src, params_head, pcount, a, decls) { deepif = true }
                }
              }
            }
            if deepif {
              mut dwof := i64(field_word_offset(decls, src, difty.s, difty.n, iffs, iffl, a)) * 8
              if layout_kind_is_byte(layout_kind(decls, src, difty.s, difty.n, a)) { dwof = layout_field_offset_bytes(decls, src, difty.s, difty.n, iffs, iffl, a) }
              emit_rv_expr(ifv, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
              push_str(sb, "  addi sp, sp, -16\n  sd a0, 0(sp)\n")
              emit_rv_place_idx_addr(ifb, ifi, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
              push_str(sb, "  ld a1, 0(sp)\n  addi sp, sp, 16\n")
              if layout_kind_is_byte(layout_kind(decls, src, difty.s, difty.n, a)) {
                dft := field_type_span(decls, src, difty.s, difty.n, iffs, iffl, a)
                dfw := scalar_byte_size(src, dft.s, dft.n)
                if dfw == 1 { push_str(sb, "  sb a1, ") ; push_int(sb, dwof) ; push_str(sb, "(a0)\n") }
                if dfw == 2 { push_str(sb, "  sh a1, ") ; push_int(sb, dwof) ; push_str(sb, "(a0)\n") }
                if dfw == 4 { push_str(sb, "  sw a1, ") ; push_int(sb, dwof) ; push_str(sb, "(a0)\n") }
                if dfw == 8 { push_str(sb, "  sd a1, ") ; push_int(sb, dwof) ; push_str(sb, "(a0)\n") }
              }
              if not layout_kind_is_byte(layout_kind(decls, src, difty.s, difty.n, a)) { push_str(sb, "  sd a1, ") ; push_int(sb, dwof) ; push_str(sb, "(a0)\n") }
            }
            if (not ifok) and (not deepif) { push_str(sb, "  ebreak # unsupported array-element field assign\n") }
            s = ifnx
          }
          Stmt::Return(rv, nx) => {
            ## a struct-returning fn (§8 piece 2) or enum-returning fn (§8 piece 3) delivers word k → a_k; a
            ## scalar/float fn uses the value emit.
            if RV_RET_STRUCT_NL != 0 { emit_rv_struct_value(rv, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base) }
            if RV_RET_ENUM_NL != 0 { emit_rv_enum_value(rv, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base) }
            ## a WIDE-struct (LP64 indirect-result) fn writes the value through the caller's destination pointer.
            if RV_RET_SRET_NL != 0 { emit_rv_sret_store(rv, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base) }
            if RV_RET_STRUCT_NL == 0 and RV_RET_ENUM_NL == 0 and RV_RET_SRET_NL == 0 { emit_rv_expr(rv, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base) }
            emit_rv_epilogue(frame, sb)
            s = nx
          }
          Stmt::While(c, b, nx) => {
            id := rv_next_label()
            ob := RV_BRK
            oc := RV_CONT
            RV_BRK = id
            RV_CONT = id
            push_str(sb, ".Lwtop") ; push_int(sb, id) ; push_str(sb, ":\n")
            emit_rv_expr(c, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
            push_str(sb, "  beqz a0, .Lwend") ; push_int(sb, id) ; push_str(sb, "\n")
            emit_rv_stmts(b, sb, a, src, params_head, pcount, body_head, decls, frame, bind_head, bind_base)
            ## `continue` target: re-enter the guard (re-evaluate the condition).
            push_str(sb, ".Lcont") ; push_int(sb, id) ; push_str(sb, ":\n")
            push_str(sb, "  j .Lwtop") ; push_int(sb, id) ; push_str(sb, "\n")
            push_str(sb, ".Lwend") ; push_int(sb, id) ; push_str(sb, ":\n")
            ## `break` target (fall-through exit).
            push_str(sb, ".Lbrk") ; push_int(sb, id) ; push_str(sb, ":\n")
            RV_BRK = ob
            RV_CONT = oc
            s = nx
          }
          Stmt::If(c, th, el, nx) => {
            id := rv_next_label()
            emit_rv_expr(c, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
            push_str(sb, "  beqz a0, .Lielse") ; push_int(sb, id) ; push_str(sb, "\n")
            emit_rv_stmts(th, sb, a, src, params_head, pcount, body_head, decls, frame, bind_head, bind_base)
            push_str(sb, "  j .Liend") ; push_int(sb, id) ; push_str(sb, "\n")
            push_str(sb, ".Lielse") ; push_int(sb, id) ; push_str(sb, ":\n")
            emit_rv_stmts(el, sb, a, src, params_head, pcount, body_head, decls, frame, bind_head, bind_base)
            push_str(sb, ".Liend") ; push_int(sb, id) ; push_str(sb, ":\n")
            s = nx
          }
          Stmt::ExprStmt(e, nx) => {
            srs := rv_call_ret_sret_span(e, decls, src, a)
            ers := rv_call_ret_enum_sret_span(e, decls, src, a)
            if srs.n != 0 or ers.n != 0 { emit_rv_sret_discard(e, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base) }
            if srs.n == 0 and ers.n == 0 { emit_rv_expr(e, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base) }
            s = nx
          }
          Stmt::Match(scrut, arms, nx) => {
            sns := ex_var_ns(scrut)
            snl := ex_var_nl(scrut)
            ens := rv_local_enum_ns(body_head, src, sns, snl, a)
            enl := rv_local_enum_nl(body_head, src, sns, snl, a)
            eoff := rv_local_off(body_head, src, sns, snl, pcount, a, decls)
            endid := rv_next_label()
            ## `match s[i]` on an enum `Slice(E)` PARAM: materialize the by-reference enum element (param-slot
            ## deref data ptr + i*stride*8) into RV_MTMP, then match on that frame offset.
            mut idxmatch := false
            if ex_is_index(scrut) {
              ibx := ex_index_base(scrut)
              ins := ex_var_ns(ibx)
              inl := ex_var_nl(ibx)
              ipidx := param_find(params_head, src, ins, inl, a)
              ees := rv_slice_param_enum_span(params_head, src, ins, inl, decls)
              if ipidx >= 0 and ees.n != 0 {
                idxmatch = true
                stride := rv_slice_param_agg_stride(params_head, src, ins, inl, a, decls)
                pslot := 16 + ipidx * 8
                emit_rv_expr(ex_index_idx(scrut), sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
                if RV_CHK { push_str(sb, "  ld a3, ") ; push_int(sb, pslot) ; push_str(sb, "(s0)\n  ld a1, 8(a3)\n  bltu a0, a1, 1f\n  ebreak # bounds\n1:\n") }
                push_str(sb, "  ld a3, ") ; push_int(sb, pslot) ; push_str(sb, "(s0)\n  ld a2, 0(a3)\n  li a1, ") ; push_int(sb, stride * 8) ; push_str(sb, "\n  mul a0, a0, a1\n  add a2, a2, a0\n")
                mut ck := 0
                mtmpI := rv_match_tmp_offset()
                while ck < stride {
                  push_str(sb, "  ld a0, ") ; push_int(sb, ck * 8) ; push_str(sb, "(a2)\n  sd a0, ") ; push_int(sb, mtmpI + ck * 8) ; push_str(sb, "(s0)\n")
                  ck = ck + 1
                }
                RV_MDEPTH = RV_MDEPTH + 1
                emit_rv_match_arms(arms, ees.s, ees.n, mtmpI, endid, sb, a, src, params_head, pcount, body_head, decls, frame)
                RV_MDEPTH = RV_MDEPTH - 1
                push_str(sb, ".Lmend") ; push_int(sb, endid) ; push_str(sb, ":\n")
              }
            }
            ok := (not idxmatch) and snl != 0 and enl != 0 and eoff >= 0
            ## a `match <enum PARAM>` (§8 piece 3): materialize the by-reference {disc,payload…} into RV_MTMP.
            pidxM := param_find(params_head, src, sns, snl, a)
            penlM := rv_param_enum_nl(params_head, src, sns, snl, decls)
            paramok := (not idxmatch) and (not ok) and pidxM >= 0 and penlM != 0
            ## a nested `match <enum payload BINDING>` (§8 piece 3b): match directly at frame offset bind_base + 8.
            bagg := rv_bind_agg_span(bind_head, src, sns, snl, a, decls)
            bindok := (not idxmatch) and (not ok) and (not paramok) and bagg.n != 0 and enum_decl_of(decls, src, bagg.s, bagg.n) >= 0
            if ok {
              emit_rv_match_arms(arms, ens, enl, eoff, endid, sb, a, src, params_head, pcount, body_head, decls, frame)
              push_str(sb, ".Lmend") ; push_int(sb, endid) ; push_str(sb, ":\n")
            }
            if paramok {
              pensM := rv_param_enum_ns(params_head, src, sns, snl, decls)
              wM := 1 + i64(enum_payload_words(decls, src, pensM, penlM, a))
              mtmpM := rv_match_tmp_offset()
              push_str(sb, "  ld t0, ") ; push_int(sb, 16 + pidxM * 8) ; push_str(sb, "(s0)\n")
              mut km := 0
              while km < wM { push_str(sb, "  ld a0, ") ; push_int(sb, km * 8) ; push_str(sb, "(t0)\n  sd a0, ") ; push_int(sb, mtmpM + km * 8) ; push_str(sb, "(s0)\n") ; km = km + 1 }
              RV_MDEPTH = RV_MDEPTH + 1
              emit_rv_match_arms(arms, pensM, penlM, mtmpM, endid, sb, a, src, params_head, pcount, body_head, decls, frame)
              RV_MDEPTH = RV_MDEPTH - 1
              push_str(sb, ".Lmend") ; push_int(sb, endid) ; push_str(sb, ":\n")
            }
            if bindok {
              emit_rv_match_arms(arms, bagg.s, bagg.n, bind_base + 8, endid, sb, a, src, params_head, pcount, body_head, decls, frame)
              push_str(sb, ".Lmend") ; push_int(sb, endid) ; push_str(sb, ":\n")
            }
            mut scalar_shape := true
            mut scalar_arm : Option(ptr(mut Arm)) = arms
            loop {
              match scalar_arm {
                Some(scalar_armq) => {
                  sam := deref(arm_p(scalar_armq))
                  if sam.wild != 1 and (sam.wild != 0 or sam.vs != 0 or sam.vl != 0) { scalar_shape = false }
                  scalar_arm = sam.next
                }
                None => { break }
              }
            }
            if (not ok) and (not idxmatch) and (not paramok) and (not bindok) and scalar_shape {
              emit_rv_expr(scrut, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
              emit_rv_scalar_match_arms(arms, endid, sb, a, src, params_head, pcount, body_head, decls, frame)
              push_str(sb, ".Lmend") ; push_int(sb, endid) ; push_str(sb, ":\n")
            }
            if (not ok) and (not idxmatch) and (not paramok) and (not bindok) and (not scalar_shape) { push_str(sb, "  ebreak # unsupported match statement\n") }
            s = nx
          }
          Stmt::For(fns, fnl, flo, fhi, fb, nx) => {
            ## RANGE `for i in lo..hi { … }`: `i` lives at its frame slot (rv_local_off). i := lo; loop while
            ## i < hi (SIGNED, x86 parity via setl); body; i += 1; back-edge.
            if unchecked bitcast(usize, fhi) == 0 {
              ## ITERABLE `for x in <arr/slice-view> { … }`: `x` binds each ELEMENT. `x` lives at its frame slot
              ## (voff); a hidden index rides the NEXT reserved word (voff+8 — the local scan reserves TWO words
              ## for an iterable For). Bound: an INLINE scalar/float array (elements at s0+aoff+i*8, static count)
              ## or a scalar slice VIEW (word0 = data ptr @ aoff, word1 = runtime len @ aoff+8; element at
              ## ptr+i*8). Element word copied BY VALUE (a float rides its bits). Anything else (slice PARAM /
              ## Vec / non-var) traps loud. `__i = 0; while __i < len { x = elem[__i] ; body ; __i += 1 }`.
              bns := ex_var_ns(flo)
              bnl := ex_var_nl(flo)
              voff := rv_local_off(body_head, src, fns, fnl, pcount, a, decls)
              ## #1330 — the index word this loop owns (`rv_for_index_off`), not `voff + 8`: when the var reuses an
              ## earlier binding's name, the word after that binding is a live local.
              ioff := rv_for_index_off(body_head, sq, src, fns, fnl, rv_iter_stride(body_head, src, flo, a, decls), pcount, a, decls)
              aoff := rv_local_off(body_head, src, bns, bnl, pcount, a, decls)
              mut isslice := false
              if bnl != 0 { if is_slice_local(body_head, src, bns, bnl, a) { isslice = true } }
              mut isarr := false
              if (not isslice) and bnl != 0 { if rv_is_array_local(body_head, src, bns, bnl, a) { isarr = true } }
              pidxF := param_find(params_head, src, bns, bnl, a)
              ## `for x in s` over a scalar `Slice(E)` PARAM: the param slot holds a POINTER to the caller's
              ## `{ptr,len}` block, so len = `8(blk)` and data ptr = `0(blk)` (a DOUBLE deref). Not a local, so
              ## `aoff` is -1; gate on the param slot. Guard `16 + pidxF*8` behind pidxF >= 0 (frozen-seed
              ## checked-add emits an UNSIGNED carry check → a negative pidxF would spuriously trap).
              mut isparamslice := false
              if (not isslice) and (not isarr) and pidxF >= 0 { if rv_slice_param_scalar(params_head, src, bns, bnl, a, decls) { isparamslice = true } }
              mut pslotF := 0
              if pidxF >= 0 { pslotF = 16 + pidxF * 8 }
              nel := rv_array_nel(body_head, src, bns, bnl, a)
              id := rv_next_label()
              ob := RV_BRK
              oc := RV_CONT
              RV_BRK = id
              RV_CONT = id
              ## AGGREGATE (struct-element) array iteration: the loop var occupies `estrideF` words (its element
              ## struct) + a hidden index word at voff+estrideF*8. Each iteration COPIES the estrideF-word element
              ## `a[i]` (base s0+aoff+i*estrideF*8) into the loop var slots; `p.field` then reads localok.
              estrideF := rv_iter_stride(body_head, src, flo, a, decls)
              ## #1289 — a byte-tier struct iterable: the arms below copy whole words per element, so the loop
              ## traps on entry (a fail-loud stub, #1194) instead of reading the wrong bytes. A trap, not a
              ## compile refusal: the cross-target sweep holds a twin that emits nothing to be WRONG.
              if rv_iter_byte_tier(body_head, src, flo, a, decls, 0) {
                push_str(sb, "  ebreak # unsupported for over byte-tier struct elements (#1194)\n")
              }
              mut isaggarr := false
              if isarr and estrideF > 1 { isaggarr = true }
              mut isaggslice := false
              if isslice and estrideF > 1 { isaggslice = true }
              ## a struct/enum-element `Slice(E)` PARAM base: param slot holds a POINTER to the `{ptr,len}` block;
              ## element base = block.word0 (data ptr) + i*stride*8. `aoff` is -1 (a param); gate on the slot.
              mut isaggparam := false
              if (not isslice) and (not isarr) and pidxF >= 0 { if rv_slice_param_agg_stride(params_head, src, bns, bnl, a, decls) > 0 { isaggparam = true } }
              mut okfi := false
              if voff >= 0 and ((isslice and not isaggslice) or (isarr and not isaggarr)) and aoff >= 0 { okfi = true }
              if voff >= 0 and isparamslice { okfi = true }
              mut aggdone := false
              canagg := voff >= 0 and (((isaggarr or isaggslice) and aoff >= 0) or isaggparam)
              if canagg {
                aggdone = true
                ioffA := ioff   ## #1330: the loop's own index word, past the var's `estrideF` words when it is fresh here
                push_str(sb, "  li a0, 0\n  sd a0, ") ; push_int(sb, ioffA) ; push_str(sb, "(s0)\n")
                push_str(sb, ".Lfitop") ; push_int(sb, id) ; push_str(sb, ":\n")
                push_str(sb, "  ld a0, ") ; push_int(sb, ioffA) ; push_str(sb, "(s0)\n")
                ## count (loop bound) → a1: ARRAY = static nel; VIEW = word1 at aoff+8; PARAM = block.word1
                if isaggarr { push_str(sb, "  li a1, ") ; push_int(sb, nel) ; push_str(sb, "\n") }
                if isaggslice { push_str(sb, "  ld a1, ") ; push_int(sb, aoff + 8) ; push_str(sb, "(s0)\n") }
                if isaggparam { push_str(sb, "  ld a3, ") ; push_int(sb, pslotF) ; push_str(sb, "(s0)\n  ld a1, 8(a3)\n") }
                push_str(sb, "  bge a0, a1, .Lfiend") ; push_int(sb, id) ; push_str(sb, "\n")
                ## element base → a2, then a2 += i*estrideF*8
                if isaggarr { push_str(sb, "  addi a2, s0, ") ; push_int(sb, aoff) ; push_str(sb, "\n") }
                if isaggslice { push_str(sb, "  ld a2, ") ; push_int(sb, aoff) ; push_str(sb, "(s0)\n") }
                if isaggparam { push_str(sb, "  ld a3, ") ; push_int(sb, pslotF) ; push_str(sb, "(s0)\n  ld a2, 0(a3)\n") }
                push_str(sb, "  li a1, ") ; push_int(sb, estrideF * 8) ; push_str(sb, "\n  mul a0, a0, a1\n  add a2, a2, a0\n")
                ## copy estrideF words into the loop var's slots (voff + k*8)
                mut ck := 0
                while ck < estrideF {
                  push_str(sb, "  ld a0, ") ; push_int(sb, ck * 8) ; push_str(sb, "(a2)\n  sd a0, ") ; push_int(sb, voff + ck * 8) ; push_str(sb, "(s0)\n")
                  ck = ck + 1
                }
                emit_rv_stmts(fb, sb, a, src, params_head, pcount, body_head, decls, frame, bind_head, bind_base)
                push_str(sb, ".Lcont") ; push_int(sb, id) ; push_str(sb, ":\n")
                push_str(sb, "  ld a0, ") ; push_int(sb, ioffA) ; push_str(sb, "(s0)\n  addi a0, a0, 1\n  sd a0, ") ; push_int(sb, ioffA) ; push_str(sb, "(s0)\n")
                push_str(sb, "  j .Lfitop") ; push_int(sb, id) ; push_str(sb, "\n")
                push_str(sb, ".Lfiend") ; push_int(sb, id) ; push_str(sb, ":\n")
              }
              if okfi {
                push_str(sb, "  li a0, 0\n  sd a0, ") ; push_int(sb, ioff) ; push_str(sb, "(s0)\n")
                push_str(sb, ".Lfitop") ; push_int(sb, id) ; push_str(sb, ":\n")
                push_str(sb, "  ld a0, ") ; push_int(sb, ioff) ; push_str(sb, "(s0)\n")
                ## len (loop bound) → a1
                if isparamslice { push_str(sb, "  ld t3, ") ; push_int(sb, pslotF) ; push_str(sb, "(s0)\n  ld a1, 8(t3)\n") }
                if isslice { push_str(sb, "  ld a1, ") ; push_int(sb, aoff + 8) ; push_str(sb, "(s0)\n") }
                if isarr { push_str(sb, "  li a1, ") ; push_int(sb, nel) ; push_str(sb, "\n") }
                push_str(sb, "  bge a0, a1, .Lfiend") ; push_int(sb, id) ; push_str(sb, "\n")
                ## data pointer → a2
                if isparamslice { push_str(sb, "  ld t3, ") ; push_int(sb, pslotF) ; push_str(sb, "(s0)\n  ld a2, 0(t3)\n") }
                if isslice { push_str(sb, "  ld a2, ") ; push_int(sb, aoff) ; push_str(sb, "(s0)\n") }
                if isarr { push_str(sb, "  addi a2, s0, ") ; push_int(sb, aoff) ; push_str(sb, "\n") }
                push_str(sb, "  ld a0, ") ; push_int(sb, ioff) ; push_str(sb, "(s0)\n  slli a0, a0, 3\n  add a2, a2, a0\n  ld a0, 0(a2)\n")
                push_str(sb, "  sd a0, ") ; push_int(sb, voff) ; push_str(sb, "(s0)\n")
                emit_rv_stmts(fb, sb, a, src, params_head, pcount, body_head, decls, frame, bind_head, bind_base)
                push_str(sb, ".Lcont") ; push_int(sb, id) ; push_str(sb, ":\n")
                push_str(sb, "  ld a0, ") ; push_int(sb, ioff) ; push_str(sb, "(s0)\n  addi a0, a0, 1\n  sd a0, ") ; push_int(sb, ioff) ; push_str(sb, "(s0)\n")
                push_str(sb, "  j .Lfitop") ; push_int(sb, id) ; push_str(sb, "\n")
                push_str(sb, ".Lfiend") ; push_int(sb, id) ; push_str(sb, ":\n")
              }
              if (not okfi) and (not aggdone) {
                push_str(sb, "  ebreak # for-in over an unsupported iterable\n")
              }
              ## `break` target (fall-through exit) + restore the enclosing loop's break/continue ids.
              push_str(sb, ".Lbrk") ; push_int(sb, id) ; push_str(sb, ":\n")
              RV_BRK = ob
              RV_CONT = oc
            } else {
              ioff := rv_local_off(body_head, src, fns, fnl, pcount, a, decls)
              id := rv_next_label()
              ob := RV_BRK
              oc := RV_CONT
              RV_BRK = id
              RV_CONT = id
              emit_rv_expr(flo, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
              push_str(sb, "  sd a0, ") ; push_int(sb, ioff) ; push_str(sb, "(s0)\n")
              push_str(sb, ".Lftop") ; push_int(sb, id) ; push_str(sb, ":\n")
              push_str(sb, "  ld a0, ") ; push_int(sb, ioff) ; push_str(sb, "(s0)\n  addi sp, sp, -16\n  sd a0, 0(sp)\n")
              emit_rv_expr(fhi, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
              push_str(sb, "  mv a1, a0\n  ld a0, 0(sp)\n  addi sp, sp, 16\n  bge a0, a1, .Lfend") ; push_int(sb, id) ; push_str(sb, "\n")
              emit_rv_stmts(fb, sb, a, src, params_head, pcount, body_head, decls, frame, bind_head, bind_base)
              ## `continue` target: the INCREMENT (so the loop index still advances).
              push_str(sb, ".Lcont") ; push_int(sb, id) ; push_str(sb, ":\n")
              push_str(sb, "  ld a0, ") ; push_int(sb, ioff) ; push_str(sb, "(s0)\n  addi a0, a0, 1\n  sd a0, ") ; push_int(sb, ioff) ; push_str(sb, "(s0)\n")
              push_str(sb, "  j .Lftop") ; push_int(sb, id) ; push_str(sb, "\n")
              push_str(sb, ".Lfend") ; push_int(sb, id) ; push_str(sb, ":\n")
              push_str(sb, ".Lbrk") ; push_int(sb, id) ; push_str(sb, ":\n")
              RV_BRK = ob
              RV_CONT = oc
            }
            s = nx
          }
          ## Infinite `loop { body }`: a top label, the body (with `break` → `.Lbrk<id>`, `continue` →
          ## `.Lcont<id>` = the top), an unconditional back-edge, then the exit. `id` is fresh for this emission,
          ## including when the body is re-emitted by a generic/comptime instance.
          Stmt::Loop(lb, lnx) => {
            id := rv_next_label()
            ob := RV_BRK
            oc := RV_CONT
            RV_BRK = id
            RV_CONT = id
            push_str(sb, ".Lltop") ; push_int(sb, id) ; push_str(sb, ":\n")
            emit_rv_stmts(lb, sb, a, src, params_head, pcount, body_head, decls, frame, bind_head, bind_base)
            push_str(sb, ".Lcont") ; push_int(sb, id) ; push_str(sb, ":\n")
            push_str(sb, "  j .Lltop") ; push_int(sb, id) ; push_str(sb, "\n")
            push_str(sb, ".Lbrk") ; push_int(sb, id) ; push_str(sb, ":\n")
            RV_BRK = ob
            RV_CONT = oc
            s = lnx
          }
          ## Only the NEAREST-loop unlabeled form is modelled; a LABELED `break name`/`continue name`
          ## (`bd`/`cd != 0`) or a loop-EXPRESSION `break <expr>` (`bv != 0`, §7.2) fail-loud (`ebreak`)
          ## rather than silently branch to the wrong loop / drop the value.
          Stmt::Break(bv, bd, bnx) => {
            if bd != 0 or unchecked bitcast(usize, bv) != 0 { push_str(sb, "  ebreak # labeled break / break with a value\n") }
            else { push_str(sb, "  j .Lbrk") ; push_int(sb, RV_BRK) ; push_str(sb, "\n") }
            s = bnx
          }
          Stmt::Continue(cd, cnx) => {
            if cd != 0 { push_str(sb, "  ebreak # labeled continue\n") }
            else { push_str(sb, "  j .Lcont") ; push_int(sb, RV_CONT) ; push_str(sb, "\n") }
            s = cnx
          }
          ## `unchecked { body }` (Grammar §130 statement form): lower the body with checked verification OFF,
          ## then restore. Mirrors the `Expr::Unchecked` toggle + x86 lower.
          Stmt::Unchecked(ub, unx) => {
            ov := RV_CHK
            RV_CHK = false
            emit_rv_stmts(ub, sb, a, src, params_head, pcount, body_head, decls, frame, bind_head, bind_base)
            RV_CHK = ov
            s = unx
          }
          ## `deref(<scalar ptr>) = v` — STORE one word through the pointer (spec MEM-8). Value → a0 (pushed);
          ## pointer → a1; `sd a0, 0(a1)`. SCALAR value only: a struct/enum/array LITERAL value store is
          ## DEFERRED (multi-word), fail-loud (`ebreak`). Mirrors the x86 DerefAssign scalar fast path.
          Stmt::DerefAssign(pe, val, nx) => {
            isslitv := expr_is_struct_lit(val)
            iselitv := expr_is_enum_lit(val)
            isalitv := ex_is_array_lit(val)
            isslicev := ex_is_slice(val)
            if isslitv or iselitv or isalitv or isslicev { push_str(sb, "  ebreak # unsupported deref-assign (aggregate value)\n") }
            else {
              emit_rv_expr(val, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
              push_str(sb, "  addi sp, sp, -16\n  sd a0, 0(sp)\n")
              emit_rv_expr(pe, sb, a, src, params_head, pcount, body_head, decls, bind_head, bind_base)
              push_str(sb, "  mv a1, a0\n  ld a0, 0(sp)\n  addi sp, sp, 16\n")
              ## Issue #441 — the STORE counterpart of the narrowed load, and it decides the OTHER way: a
              ## sub-word pointee recovered from the preserved `bitcast` is a located refusal rather than a
              ## narrow store (see the helper for the measurement). Width 8 keeps the former `sd a0, 0(a1)`.
              rv_deref_store_width_a1(deref_bitcast_pointee_bytes(pe, body_head, src), sb)
            }
            s = nx
          }
          ## `comptime if <cond> { then } else { else }` — fold the condition and emit ONLY the taken branch's
          ## statements (arch/verify predicates). Conforms to the x86 lower: `target.arch == Arch.x86_64` folds
          ## TRUE. An unfoldable condition (a `match typeinfo(T)` — needs the mono context the rv64 path lacks)
          ## emits a fail-loud `ebreak` (never a silent miscompile). No runtime branch: the erased condition
          ## disappears, the taken branch's statements emit inline.
          Stmt::CompIf(cc, th, el, nx) => {
            cv := rv_comp_cond_fold(cc, src)
            if cv == 1 { emit_rv_stmts(th, sb, a, src, params_head, pcount, body_head, decls, frame, bind_head, bind_base) }
            if cv == 0 { emit_rv_stmts(el, sb, a, src, params_head, pcount, body_head, decls, frame, bind_head, bind_base) }
            if cv < 0 { push_str(sb, "  ebreak # comptime-if: unfoldable condition (needs mono context)\n") }
            s = nx
          }
          ## `comptime for i in lo .. hi { body }` — UNROLL at emit time: for each constant k in [lo, hi), store
          ## `comptime if <cond>` — fold the predicate (rv_comp_cond_fold) and emit ONLY the taken branch.
          ## Unfoldable (needs mono context) → fail-loud ebreak (never a silent miscompile).
          Stmt::CompIf(cc, th, el, nx) => {
            cv := rv_comp_cond_fold(cc, src)
            if cv == 1 { emit_rv_stmts(th, sb, a, src, params_head, pcount, body_head, decls, frame, bind_head, bind_base) }
            if cv == 0 { emit_rv_stmts(el, sb, a, src, params_head, pcount, body_head, decls, frame, bind_head, bind_base) }
            if cv < 0 { push_str(sb, "  ebreak # comptime-if: unfoldable condition (needs mono context)\n") }
            s = nx
          }
          ## `comptime match typeinfo(T) { <Kind>(_) => …, _ => … }` (§8 mono) — fold on T's KIND inside a
          ## mono INSTANCE (RV_SUB active) and emit ONLY the matching arm (or the `_` arm). An inner
          ## `comptime match <scalar-kind>` keys off the SAME instance type. Outside an instance → fail-loud.
          Stmt::CompMatch(cmsc, cmah, cmnx) => {
            if RV_SUB_ITL == 0 { push_str(sb, "  ebreak # comptime-match: needs mono context\n") }
            else {
              kind := ct_type_kind(RV_SUB_ITS, RV_SUB_ITL, decls, src)
              nkind := ct_scalar_num_kind(RV_SUB_ITS, RV_SUB_ITL, src)
              mut chosen : Option(ptr(mut Arm)) = Option.None
              mut cwild : Option(ptr(mut Arm)) = Option.None
              mut carm : Option(ptr(mut Arm)) = cmah
              loop {
                match carm {
                  Some(carmq) => {
                    cam := deref(arm_p(carmq))
                    if cam.wild != 0 { cwild = Option.Some(carmq) }
                    else if ct_kind_of_name(src, cam.vs, cam.vl) == kind { chosen = Option.Some(carmq) }
                    else if ct_num_kind_of_name(src, cam.vs, cam.vl) == nkind { chosen = Option.Some(carmq) }
                    carm = cam.next
                  }
                  None => { break }
                }
              }
              chosen = ast::arm_or(chosen, cwild)
              match chosen {
                Some(chosenq) => {
                  cam2 := deref(arm_p(chosenq))
                  emit_rv_stmts(cam2.body_stmts, sb, a, src, params_head, pcount, body_head, decls, frame, bind_head, bind_base)
                }
                None => {}
              }
            }
            s = cmnx
          }
          ## `comptime for f in typeinfo(T).fields { body }` (§8 field-derive) — UNROLL over the concrete
          ## target struct's fields (from the explicit typeinfo argument, or a mono substitution): for each field bind the comptime loop context
          ## (RV_CF_* = loop-var name / field name / field type) then emit the body once. Inside, `v.(f)`
          ## resolves to a field READ and `f.type` (an explicit type-arg) to the field type. STRUCT only.
          Stmt::CompFor(cvs, cvl, cisvar, cbody, nx) => {
            mut cfdone := false
            mut cts := RV_SUB_ITS
            mut ctl := RV_SUB_ITL
            cia := compfor_iter_arg(src, cvs, cvl)
            if cia.n != 0 {
              cts = cia.s
              ctl = cia.n
              if RV_SUB_GPL != 0 and streq(src, cts, ctl, RV_SUB_GPS, RV_SUB_GPL) { cts = RV_SUB_ITS ; ctl = RV_SUB_ITL }
              else if RV_SUB_GPL2 != 0 and streq(src, cts, ctl, RV_SUB_GPS2, RV_SUB_GPL2) { cts = RV_SUB_ITS2 ; ctl = RV_SUB_ITL2 }
              else if RV_SUB_GPL3 != 0 and streq(src, cts, ctl, RV_SUB_GPS3, RV_SUB_GPL3) { cts = RV_SUB_ITS3 ; ctl = RV_SUB_ITL3 }
            }
            if ctl != 0 and cisvar == 0 {
              bn := base_type_name(src, cts, ctl)
              sdi := struct_decl_of(decls, src, bn.s, bn.n)
              if sdi >= 0 {
                sd := deref(decl_get(decls, usize(sdi)))
                ov_vs := RV_CF_VAR_S ; ov_vl := RV_CF_VAR_L
                ov_fs := RV_CF_FLD_S ; ov_fl := RV_CF_FLD_L
                ov_ts := RV_CF_TY_S ; ov_tl := RV_CF_TY_L
                mut fd := sd.fields_head
                loop {
                  match fd {
                    Some(fdq) => {
                      fdd := deref(fld_p(fdq))
                      RV_CF_VAR_S = cvs ; RV_CF_VAR_L = cvl
                      RV_CF_FLD_S = fdd.ns ; RV_CF_FLD_L = fdd.nl
                      RV_CF_TY_S = fdd.ts ; RV_CF_TY_L = fdd.tl
                      emit_rv_stmts(cbody, sb, a, src, params_head, pcount, body_head, decls, frame, bind_head, bind_base)
                      fd = fdd.next
                    }
                    None => { break }
                  }
                }
                RV_CF_VAR_S = ov_vs ; RV_CF_VAR_L = ov_vl
                RV_CF_FLD_S = ov_fs ; RV_CF_FLD_L = ov_fl
                RV_CF_TY_S = ov_ts ; RV_CF_TY_L = ov_tl
                cfdone = true
              }
            }
            if not cfdone { push_str(sb, "  ebreak # comptime-for fields: needs a struct mono instance\n") }
            s = nx
          }
          ## k into the loop var's frame slot then emit the body (no runtime loop; the control flow is erased).
          ## Bounds are compile-time integer constants (rv_comp_range_bound: literal / module const). Mirrors
          ## the x86 lower's CompForRange numeric unroll. A null hi (the §7.1 pack form) is unsupported here.
          Stmt::CompForRange(rvs, rvl, rlo, rhi, rb, nx) => {
            if unchecked bitcast(usize, rhi) == 0 { push_str(sb, "  ebreak # comptime-for pack unroll unsupported\n") }
            else {
              ioff := rv_local_off(body_head, src, rvs, rvl, pcount, a, decls)
              if ioff < 0 { push_str(sb, "  ebreak # comptime-for loop var unresolved\n") }
              else {
                ## A bound the shared fold cannot evaluate is a fail-loud trap, never a silent `0` (#696).
                lo_o := rv_comp_range_bound(rlo, decls, src)
                hi_o := rv_comp_range_bound(rhi, decls, src)
                lo := lower_layout::opt_i64_or(lo_o, 0)
                hi := lower_layout::opt_i64_or(hi_o, 0)
                if lower_layout::opt_i64_is_some(lo_o) == false or lower_layout::opt_i64_is_some(hi_o) == false { push_str(sb, "  ebreak # comptime-for range bound is not comptime-known\n") }
                else {
                  ## See the note on the same unroll in `wat::emit_wat_stmts` (#638, #1499): the count is
                  ## ordered in the range's own type, and the walk counts iterations, not `k < hi`.
                  cnt := lower_layout::ct_range_count(lo, hi, lower_layout::ct_range_w(rlo, rhi))
                  if cnt > lower_layout::CT_UNROLL_BUDGET { push_str(sb, "  ebreak # comptime-for range exceeds the unroll budget\n") }
                  else {
                    mut k : i64 = lo
                    mut n : u64 = 0
                    while n < cnt {
                      push_str(sb, "  li a0, ") ; push_int(sb, k) ; push_str(sb, "\n  sd a0, ") ; push_int(sb, ioff) ; push_str(sb, "(s0)\n")
                      emit_rv_stmts(rb, sb, a, src, params_head, pcount, body_head, decls, frame, bind_head, bind_base)
                      ## unchecked-ok: the next value's pattern; a `u64` range crossing 2^63 passes i64 MAX here
                      k = unchecked (k + 1)
                      n += 1
                    }
                  }
                }
              }
            }
            s = nx
          }
          ## #544 stage 1 — enumerated once #680/#660 made this `match` checked: a new variant is refused here.
          Stmt::AllocWith => { push_str(sb, "  ebreak # unsupported statement\n") ; s = Option.None }
        }
      }
      None => { break }
    }
  }
}


rv_fn_is_generic := fn(params_head : Option(ptr(mut Param)), src : ptr(u8), a : rt::Arena) -> bool {
  mut p := params_head
  mut g := false
  loop {
    match p {
      Some(pq) => {
        pm := deref(param_p(pq))
        tn := str_at((src + pm.ts), pm.tl)
        if tn == "type" { g = true }
        p = pm.next
      }
      None => { break }
    }
  }
  g
}


## Check the EFFECTIVE value parameters of the current function. Generic instances substitute the
## active type-parameter spans before asking the shared ABI-fence predicate; comptime `type` params
## have no runtime boundary and are skipped.
rv_params_need_standard_byte_abi_fence := fn(params_head : Option(ptr(mut Param)), src : ptr(u8), decls : ptr(rt::Vec), a : rt::Arena) -> bool {
  mut p := params_head
  mut found := false
  loop {
    match p {
      Some(pq) => {
        pm := deref(param_p(pq))
        if str_at((src + pm.ts), pm.tl) != "type" {
          mut pts := pm.ts
          mut ptl := pm.tl
          if RV_SUB_GPL != 0 and streq(src, pm.ts, pm.tl, RV_SUB_GPS, RV_SUB_GPL) { pts = RV_SUB_ITS ; ptl = RV_SUB_ITL }
          if RV_SUB_GPL2 != 0 and streq(src, pm.ts, pm.tl, RV_SUB_GPS2, RV_SUB_GPL2) { pts = RV_SUB_ITS2 ; ptl = RV_SUB_ITL2 }
          if RV_SUB_GPL3 != 0 and streq(src, pm.ts, pm.tl, RV_SUB_GPS3, RV_SUB_GPL3) { pts = RV_SUB_ITS3 ; ptl = RV_SUB_ITL3 }
          pbn := base_type_name(src, pts, ptl)
          if pbn.n != 0 and rv_standard_byte_abi_fence(decls, src, pbn.s, pbn.n, a) { found = true }
        }
        p = pm.next
      }
      None => { break }
    }
  }
  found
}

## Emit one function: label, prologue (save ra/s0, allocate frame, spill params), body, tail expr,
## fall-through epilogue. A GENERIC fn (a `type` param) is a fail-loud `ebreak` (no monomorphization).
## Emit the `@export("sym")` alias for a fn (Modules §6.3): `.global sym` + a `sym:` label at its entry.
emit_rv_export := fn(in out sb : rt::StrBuf, src : ptr(u8), name_s : usize, name_l : usize) {
  exn := export_name(src, name_s, name_l)
  if exn.n != 0 {
    push_str(sb, ".global ") ; push_str(sb, str_at((src + exn.s), exn.n)) ; push_str(sb, "\n")
    push_str(sb, str_at((src + exn.s), exn.n)) ; push_str(sb, ":\n")
  }
}
## Emit the `call` target for a call to `[cs,cl)`: the callee's `@extern("sym")` external symbol
## (Modules §7.2) if it is a bodyless import, else the bare call name.
## A call whose span IS a bodyless `@abi(syscall)` declaration's own name span was resolved by the front
## half (`driver::d_qual_expr`) to that trampoline, named by its module-qualified label
## (`docs/ir-slice-2.md`).
rv_emit_call_target := fn(in out sb : rt::StrBuf, decls : ptr(rt::Vec), src : ptr(u8), cs : usize, cl : usize) {
  cnt := rt::vec_len(deref(decls))
  mut es : usize = 0
  mut en : usize = 0
  mut i : usize = 0
  while i < cnt {
    sd := deref(decl_get(decls, i))
    if sd.kind == lower_layout::DECL_KIND_SYSCALL and sd.name_start == cs and sd.name_len == cl and cl != 0 { ir::put_fn_symbol(sb, src, sd); return }
    i += 1
  }
  i = 0
  while i < cnt {
    d := deref(decl_get(decls, i))
    if d.kind == 1 and streq(src, d.name_start, d.name_len, cs, cl) {
      sym := extern_symbol(src, d.name_start, d.name_len)
      if sym.n != 0 { es = sym.s ; en = sym.n }
    }
    i += 1
  }
  ## An `@extern`/`@export` symbol stays VERBATIM (Modules §6.3: the exact supplied foreign/linker name);
  ## a path-derived callee goes through the ONE symbol table, so an operator-glyph name never reaches GAS
  ## raw (#475) and this target cannot drift from the definition label in emit_rv_fn.
  if en != 0 { push_str(sb, str_at((src + es), en)) } else { ir::put_symbol_name(sb, src, cs, cl) }
}
emit_rv_fn := fn(d : Decl, in out sb : rt::StrBuf, a : rt::Arena, src : ptr(u8), decls : ptr(rt::Vec)) {
  ## an `@extern` fn (Modules §7.2) is a bodyless import — emit nothing (calls route to the external symbol).
  if extern_symbol(src, d.name_start, d.name_len).n != 0 { return }
  ## #1633: a whole `p = v` into an `out` / `in out` struct or enum parameter is refused, never dropped.
  lower_layout::refuse_inout_agg_whole_assign(d, src, decls)
  ## #1991 — publish the module of the function being emitted, so a module-level const read inside it
  ## resolves in THIS module's text (Modules §2/§3) instead of by the bare name alone.
  lower_layout::set_const_ref_module(d.mod_start, d.mod_len)
  fname := str_at((src + d.name_start), d.name_len)
  isgen := rv_fn_is_generic(d.params_head, src, a)
  ## GENERICS (§8 mono): a generic fn emits NO standalone body — each instance is emitted separately.
  ## In INSTANCE mode (RV_SUB_ITL set by emit_rv_program's mono pass) with a single LEADING type-param,
  ## skip it (effective value params = params_head.next), set the substitution NAME (RV_SUB_GPS/GPL,
  ## read by rv_comp_cond_fold), and emit `<fn>__<tag>`. A non-instance generic keeps the fail-loud stub.
  RV_SUB_GPS = 0
  RV_SUB_GPL = 0
  RV_SUB_GPS2 = 0
  RV_SUB_GPL2 = 0
  RV_SUB_GPS3 = 0
  RV_SUB_GPL3 = 0
  mut ephead := d.params_head
  mut inst := false
  ## frame-slot index of a NON-LEADING type-param to skip in the spill loop (-1 = none / leading).
  mut rv_tp_skip := i64(0) - 1
  if isgen {
    cnt := decl_tparam_count(d, src)
    lead := decl_leading_tparam_run(d, src)
    ## SUPPORTED: a single type-param (any position), OR a leading RUN of 2..3 type-params (cnt == lead).
    gok := RV_SUB_ITL != 0 and cnt >= 1 and cnt <= 3 and (cnt == lead or cnt == 1)
    if not gok {
      ir::put_symbol_name(sb, src, d.name_start, d.name_len) ; push_str(sb, ":\n  ebreak # generic fn: unsupported type-param shape\n  ret\n")
      return
    }
    inst = true
    ## LEADING RUN (cnt == lead, 1..3): DROP the run; substitute each type-param NAME → its instance type.
    ## `ephead` = the first value param after the run. FLAT ifs — this is a very large fn.
    mut pp := d.params_head
    mut li := i64(0)
    while li < lead {
      pm := deref(param_p(param_at(pp, "selfhost: generic type-parameter run exceeds the parameter list")))
      if li == 0 { RV_SUB_GPS = pm.ns ; RV_SUB_GPL = pm.nl }
      if li == 1 { RV_SUB_GPS2 = pm.ns ; RV_SUB_GPL2 = pm.nl }
      if li == 2 { RV_SUB_GPS3 = pm.ns ; RV_SUB_GPL3 = pm.nl }
      pp = pm.next
      li = li + 1
    }
    if cnt == lead { ephead = pp }
    ## NON-LEADING single type-param (cnt==1, lead==0, `gf(s, T, k)`): keep the FULL param list but SKIP
    ## the type-param's slot in the spill loop.
    if cnt == 1 and lead == 0 {
      tpn := rv_tparam_name(d, src)
      RV_SUB_GPS = tpn.s
      RV_SUB_GPL = tpn.n
      rv_tp_skip = decl_tparam_pos(d, src)
    }
  }
  pcount := effective_param_count(ephead, a)
  ## stash params + decls so the frame scanners recognize a slice PARAM base (set BEFORE rv_count_locals).
  RV_PARAMS = ephead
  RV_DECLS = unchecked bitcast(usize, decls)
  RV_BODY = d.body_stmts
  nloc := rv_count_locals(d.body_stmts, src, a, decls)
  ## SLICE-ARG agg blocks (§8 slice-param caller): 2 reserved words per slice argument in the body + tail.
  nsargs := rv_slarg_count(d.body_stmts) + rv_slarg_count_e(d.value)
  ## ANONYMOUS AGGREGATE-VALUE args (§8, piece 1): a struct-literal passed by value → its full words,
  ## reserved in the SAME RV_AGG region (above the slice-arg blocks), tree-wide over body + tail.
  mut naggw := rv_aggval_words(d.body_stmts, src, a, decls) + rv_aggval_words_e(d.value, src, a, decls)
  naggw = naggw + rv_sret_discard_words(d.body_stmts, src, a, decls)
  if d.ret_tl == 0 { naggw = naggw + rv_sret_discard_words_e(d.value, src, a, decls) }
  ## MATCH-over-INDEX temp (§8 enum slice-param): reserve the largest such match's enum words.
  mut mtmp := rv_match_tmp_words(d.body_stmts, src, a)
  ## …and the SAME region is written by a `match <enum PARAM>` materialization, which the statement scanner
  ## above can miss (it never visits the trailing VALUE). Size it from the PARAM LIST too — an unreserved
  ## materialization writes past the frame top into the CALLER's frame (a raw fault, not a clean trap).
  pemt := rv_param_enum_tmp_words(ephead, src, decls, a)
  if pemt > mtmp { mtmp = pemt }
  ## Nested enum matches need an independent scratch block for the inner materialization. Reserve four
  ## lexical levels; rv_match_tmp_offset rejects a deeper shape instead of allowing silent overlap.
  mtmp_stride := mtmp
  if mtmp > 0 { mtmp = mtmp * 4 }
  ## WIDE-STRUCT SRET (LP64 indirect result): a fn returning a PLAIN struct of > 8 words takes the caller's
  ## destination pointer in a0 and must SPILL it to a reserved frame word (it has to survive nested calls
  ## and register churn up to every Return point). A generic INSTANCE is classified from its substituted
  ## concrete return type; its source declaration still says only `T`.
  mut sret_ts := d.ret_ts
  mut sret_tl := d.ret_tl
  if inst and RV_SUB_GPL != 0 and d.ret_tl == RV_SUB_GPL {
    rbs := bytes(str_at((src + d.ret_ts), d.ret_tl))
    gbs := bytes(str_at((src + RV_SUB_GPS), RV_SUB_GPL))
    mut alleq_sret := true
    mut bi_sret : usize = 0
    while bi_sret < d.ret_tl { if rbs[bi_sret] != gbs[bi_sret] { alleq_sret = false } ; bi_sret = bi_sret + 1 }
    if alleq_sret { sret_ts = RV_SUB_ITS ; sret_tl = RV_SUB_ITL }
  }
  srbn := base_type_name(src, sret_ts, sret_tl)
  mut sret_extra := 0
  hassret := ((not isgen) or inst) and srbn.n != 0 and rv_ret_sret_words(decls, src, srbn.s, srbn.n, a) >= 1
  ## WIDE-ENUM SRET (> 8 words): a fn returning an enum wider than the 8-register budget also delivers via
  ## the LP64 indirect result, so it needs the SAME a0-spill slot (sret_extra = 1) PLUS a scratch block
  ## sized to the enum's full {disc, payload…} width, where a `return E.V(…)` literal is materialized before
  ## the word-copy through the destination. Generic instances use the same concrete substituted span.
  hasesret := ((not isgen) or inst) and srbn.n != 0 and rv_ret_enum_sret_words(decls, src, srbn.s, srbn.n, a) >= 1
  mut esret_w := 0
  if hasesret { esret_w = rv_ret_enum_sret_words(decls, src, srbn.s, srbn.n, a) }
  anysret := hassret or hasesret
  if anysret { sret_extra = 1 }
  ## frame = saved {s0, ra} (16 bytes) + one word per param/local slot + slice-arg + aggregate-value blocks
  ## + match-temp + the SRET pointer slot + the wide-enum scratch, /16.
  mut frame := 16 + (pcount + nloc + 2 * nsargs + naggw + mtmp + sret_extra + esret_w) * 8
  if frame % 16 != 0 { frame = frame + 8 }
  ## the SRET pointer slot sits ABOVE the match-temp region (only reserved when anysret). Kept in a LOCAL
  ## for the prologue store below — a global read mis-lowers in this very large fn (see the a64 twin).
  sret_slot := 16 + (pcount + nloc + 2 * nsargs + naggw + mtmp) * 8
  RV_SRET_SLOT = sret_slot
  ## the wide-enum materialization scratch sits right ABOVE the a0-spill slot (read only by the enum branch
  ## of emit_rv_sret_store); its byte offset stays consistent with the frame computed above.
  RV_ENUM_SRET_BLK = 16 + (pcount + nloc + 2 * nsargs + naggw + mtmp + sret_extra) * 8
  ## the agg region begins right ABOVE the locals (slice-arg blocks then aggregate-value blocks share the
  ## RV_AGG bump allocator); the match-temp region sits above that, up to RV_AGG_LIM.
  RV_AGG = 16 + (pcount + nloc) * 8
  RV_AGG_LIM = 16 + (pcount + nloc + 2 * nsargs + naggw) * 8
  RV_MTMP = 16 + (pcount + nloc + 2 * nsargs + naggw) * 8
  RV_MTMP_STRIDE = mtmp_stride * 8
  RV_MDEPTH = 0
  RV_BIND_DEPTH = 0
  ## `@abi(naked)` (spec ch.80): label + raw body (asm() lines) + trailing value only; no prologue/epilogue.
  if lower_asm::fn_is_naked(src, d.name_start, d.name_len) {
    emit_rv_export(sb, src, d.name_start, d.name_len)
    if d.kind == 5 { push_str(sb, "__test") ; push_int(sb, i64(RV_TEST_DECL_INDEX)) } else if d.name_len == 0 { rv_emit_lambda_label(sb, src, d.mod_start, d.mod_len, d.name_start) } else { ir::put_symbol_name(sb, src, d.name_start, d.name_len) } ; push_str(sb, ":\n")
    emit_rv_stmts(d.body_stmts, sb, a, src, ephead, pcount, d.body_stmts, decls, frame, Option.None, 0)
    if not ex_is_no_tail(d.value) { emit_rv_expr(d.value, sb, a, src, ephead, pcount, d.body_stmts, decls, Option.None, 0) }
    return
  }
  ## GENERICS (§8 mono): a generic instance whose RETURN type IS the type-param `T` returns the concrete
  ## instance type — substitute the return span so the struct/enum-return ABI classification below fires.
  ## Gated on an active substitution + an exact type-param match (inline BYTE compare, not streq — which
  ## mis-lowers in this very large fn), so a non-instance / non-`T` return keeps rts = d.ret_ts.
  mut rts := d.ret_ts
  mut rtl := d.ret_tl
  if inst {
    if RV_SUB_GPL != 0 {
      if d.ret_tl == RV_SUB_GPL {
        rbs := bytes(str_at((src + d.ret_ts), d.ret_tl))
        gbs := bytes(str_at((src + RV_SUB_GPS), RV_SUB_GPL))
        mut alleq := true
        mut bi : usize = 0
        while bi < d.ret_tl { if rbs[bi] != gbs[bi] { alleq = false } ; bi = bi + 1 }
        if alleq { rts = RV_SUB_ITS ; rtl = RV_SUB_ITL }
      }
    }
  }
  ## FLOAT ABI (SysV/RV): float params arrive in fa0–fa7, integer params in a0–a7 (INDEPENDENT counters),
  ## float return in fa0 (RV_RET_FLOAT drives the epilogue a0→fa0). The prologue spills each param from
  ## its class register (float `fsd fa<fidx>`, int `sd a<iidx>`) to its frame slot.
  RV_RET_FLOAT = scalar_name_is_float(src, rts, rtl)
  ## STRUCT-RETURN convention (§8 piece 2): record the returned all-scalar 1..8-word struct span so
  ## Return / trailing-value deliver word k → a_k (via emit_rv_struct_value). Otherwise 0/0.
  RV_RET_STRUCT_NS = 0
  RV_RET_STRUCT_NL = 0
  rsbn := base_type_name(src, rts, rtl)
  if rsbn.n != 0 and rv_ret_struct_words(decls, src, rsbn.s, rsbn.n, a) >= 1 { RV_RET_STRUCT_NS = rsbn.s ; RV_RET_STRUCT_NL = rsbn.n }
  if fn_returns_tuple(d, src) {
    tw := i64(tuple_words(src, rts, rtl))
    if tw >= 1 and tw <= 7 { RV_RET_STRUCT_NS = rts ; RV_RET_STRUCT_NL = rtl }
  }
  ## ENUM-RETURN convention (§8 piece 3): a fn returning an enum of 1..8 words delivers disc+payload → a_k.
  RV_RET_ENUM_NS = 0
  RV_RET_ENUM_NL = 0
  if rsbn.n != 0 and enum_decl_of(decls, src, rsbn.s, rsbn.n) >= 0 {
    rew := 1 + i64(enum_payload_words(decls, src, rsbn.s, rsbn.n, a))
    if rew >= 1 and rew <= 8 { RV_RET_ENUM_NS = rsbn.s ; RV_RET_ENUM_NL = rsbn.n }
  }
  mut standard_byte_abi_fence := false
  if rsbn.n != 0 and rv_standard_byte_abi_fence(decls, src, rsbn.s, rsbn.n, a) { standard_byte_abi_fence = true }
  if rv_params_need_standard_byte_abi_fence(ephead, src, decls, a) { standard_byte_abi_fence = true }
  ## WIDE-STRUCT SRET (LP64 indirect result): Return / trailing-value write THROUGH the caller's pointer
  ## (emit_rv_sret_store). `hassret` was decided above, so the reserved slot always exists when this fires;
  ## the > 8-word split makes it mutually exclusive with the register struct-return above.
  RV_RET_SRET_NS = 0
  RV_RET_SRET_NL = 0
  if hassret { RV_RET_SRET_NS = srbn.s ; RV_RET_SRET_NL = srbn.n }
  ## a WIDE ENUM rides the SAME RV_RET_SRET span — emit_rv_sret_store's enum branch distinguishes it by
  ## enum_decl_of. Disjoint from RV_RET_ENUM above (the ≤8-word register gate) and from the wide-struct case
  ## (rv_ret_sret_words is struct-only), so at most one of the three return conventions fires per fn.
  if hasesret { RV_RET_SRET_NS = srbn.s ; RV_RET_SRET_NL = srbn.n }
  if inst {
    ## GENERICS (§8): the instance label `<fn>__<tag>` (bare-name scheme; no @export on an instance).
    ## Emitted INLINE (reading RV_SUB_ITS/ITL directly) — a span-through-params helper is miscompiled by
    ## the frozen seed (the type-arg args arrive as stack garbage).
    push_str(sb, str_at((src + d.name_start), d.name_len))
    push_str(sb, "__")
    ## type TAG, INLINE: TUPLE `(T0,…)` → `Tuple_<T0>_…`; ARRAY `[E;N]` → `Array_<E>_<N>`; else bare name.
    if str_at((src + RV_SUB_ITS), 1) == "[" {
      push_str(sb, "Array_")
      mut adep := 0
      mut asemi := RV_SUB_ITS + 1
      mut ap := RV_SUB_ITS + 1
      mut ago := true
      while ago and ap < RV_SUB_ITS + RV_SUB_ITL {
        ac := str_at((src + ap), 1)
        if ac == "(" or ac == "[" { adep = adep + 1 }
        else if (ac == ")" or ac == "]") and adep > 0 { adep = adep - 1 }
        else if ac == ";" and adep == 0 { asemi = ap ; ago = false }
        ap = ap + 1
      }
      mut aes := RV_SUB_ITS + 1
      while aes < asemi and str_at((src + aes), 1) == " " { aes = aes + 1 }
      mut aet := asemi
      while aet > aes and str_at((src + aet - 1), 1) == " " { aet = aet - 1 }
      push_str(sb, str_at((src + aes), aet - aes))
      push_str(sb, "_")
      mut alp := asemi + 1
      while alp < RV_SUB_ITS + RV_SUB_ITL {
        alc := str_at((src + alp), 1)
        if alc != " " and alc != "]" { push_str(sb, alc) }
        alp = alp + 1
      }
    } else if str_at((src + RV_SUB_ITS), 1) == "(" {
      push_str(sb, "Tuple")
      mut ddepth := 0
      mut dcs := RV_SUB_ITS + 1
      mut dp := RV_SUB_ITS + 1
      mut dgo := true
      while dgo {
        dc := str_at((src + dp), 1)
        dsep := dc == "," and ddepth == 0
        dend := dc == ")" and ddepth == 0
        if dc == "(" or dc == "[" { ddepth = ddepth + 1 }
        else if (dc == ")" or dc == "]") and ddepth > 0 { ddepth = ddepth - 1 }
        if dsep or dend {
          mut a1 := dcs
          while a1 < dp and str_at((src + a1), 1) == " " { a1 = a1 + 1 }
          mut a2 := dp
          while a2 > a1 and str_at((src + a2 - 1), 1) == " " { a2 = a2 - 1 }
          push_str(sb, "_")
          push_str(sb, str_at((src + a1), a2 - a1))
          dcs = dp + 1
        }
        if dend { dgo = false }
        dp = dp + 1
      }
    } else {
      push_str(sb, str_at((src + RV_SUB_ITS), RV_SUB_ITL))
    }
    ## MULTI type-param: append `__<2nd>` / `__<3rd>` (bare scalar names) — matches the call-site tag.
    if RV_SUB_ITL2 != 0 { push_str(sb, "__") ; push_str(sb, str_at((src + RV_SUB_ITS2), RV_SUB_ITL2)) }
    if RV_SUB_ITL3 != 0 { push_str(sb, "__") ; push_str(sb, str_at((src + RV_SUB_ITS3), RV_SUB_ITL3)) }
    push_str(sb, ":\n")
  } else {
    emit_rv_export(sb, src, d.name_start, d.name_len)
    if d.kind == 5 { push_str(sb, "__test") ; push_int(sb, i64(RV_TEST_DECL_INDEX)) } else if d.name_len == 0 { rv_emit_lambda_label(sb, src, d.mod_start, d.mod_len, d.name_start) } else { ir::put_symbol_name(sb, src, d.name_start, d.name_len) } ; push_str(sb, ":\n")
  }
  if standard_byte_abi_fence { push_str(sb, "  ebreak # unsupported standard-byte by-value ABI boundary (#169)\n") }
  push_str(sb, "  addi sp, sp, -") ; push_int(sb, frame) ; push_str(sb, "\n")
  push_str(sb, "  sd ra, 8(sp)\n  sd s0, 0(sp)\n  mv s0, sp\n")
  ## >8 args of a class OVERFLOW to the caller's outgoing stack block; at entry those bytes were at
  ## [old_sp + k*8], and old_sp = s0 + frame, so a stack param is read at [frame + k*8](s0) (k = source
  ## order among overflow params) — a raw 8-byte word (class-agnostic; a float's bits ride a GPR).
  ## WIDE-STRUCT SRET: spill the incoming indirect-result pointer (a0) to its reserved slot FIRST, and
  ## shift every INTEGER param one register up (a0 carries the destination, real args land in a1..a7).
  ## Uses the `sret_slot` LOCAL (a global read here mis-lowers in this very large fn).
  mut p_shift := 0
  if anysret { push_str(sb, "  sd a0, ") ; push_int(sb, sret_slot) ; push_str(sb, "(s0)\n") ; p_shift = 1 }
  mut pi := 0
  mut p_iidx := 0
  mut p_fidx := 0
  mut p_k := 0
  while pi < pcount {
    ## a NON-LEADING comptime type-param (pi == rv_tp_skip) consumes NO incoming register and has no
    ## spill; the register counters skip past it. FLAT ifs — this is a very large fn.
    skipp := i64(pi) == rv_tp_skip
    isfp := rv_param_is_float(ephead, src, pi, a)
    fromreg := (isfp and p_fidx < 8) or ((not isfp) and (p_iidx + p_shift) < 8)
    if (not skipp) and isfp and p_fidx < 8 { push_str(sb, "  fsd fa") ; push_int(sb, p_fidx) ; push_str(sb, ", ") ; push_int(sb, 16 + pi * 8) ; push_str(sb, "(s0)\n") }
    if (not skipp) and (not isfp) and (p_iidx + p_shift) < 8 { push_str(sb, "  sd a") ; push_int(sb, p_iidx + p_shift) ; push_str(sb, ", ") ; push_int(sb, 16 + pi * 8) ; push_str(sb, "(s0)\n") }
    if (not skipp) and (not fromreg) { push_str(sb, "  ld t1, ") ; push_int(sb, frame + p_k * 8) ; push_str(sb, "(s0)\n  sd t1, ") ; push_int(sb, 16 + pi * 8) ; push_str(sb, "(s0)\n") ; p_k += 1 }
    if (not skipp) and isfp { p_fidx += 1 }
    if (not skipp) and (not isfp) { p_iidx += 1 }
    pi += 1
  }
  void := d.ret_tl == 0
  emit_rv_stmts(d.body_stmts, sb, a, src, ephead, pcount, d.body_stmts, decls, frame, Option.None, 0)
  ## skip the no-tail sentinel (a tail statement, e.g. a match, already left the value in a0).
  if (not void) and (not ex_is_no_tail(d.value)) {
    ## a struct-returning fn delivers word k → a_k (§8 piece 2); an enum-returning fn delivers disc+payload
    ## (§8 piece 3); otherwise the scalar emit.
    if RV_RET_STRUCT_NL != 0 { emit_rv_struct_value(d.value, sb, a, src, ephead, pcount, d.body_stmts, decls, Option.None, 0) }
    if RV_RET_ENUM_NL != 0 { emit_rv_enum_value(d.value, sb, a, src, ephead, pcount, d.body_stmts, decls, Option.None, 0) }
    ## a WIDE-struct (SRET) fn's TRAILING value delivers through the LP64 indirect-result pointer too.
    if RV_RET_SRET_NL != 0 { emit_rv_sret_store(d.value, sb, a, src, ephead, pcount, d.body_stmts, decls, Option.None, 0) }
    if RV_RET_STRUCT_NL == 0 and RV_RET_ENUM_NL == 0 and RV_RET_SRET_NL == 0 { emit_rv_expr(d.value, sb, a, src, ephead, pcount, d.body_stmts, decls, Option.None, 0) }
  }
  ## A void function can still end in a side-effecting call: the parser stores the final expression in
  ## Decl.value, while the value-return path above is intentionally skipped for void. Execute that tail;
  ## discarding its a0 result is correct, and dropping the call is a silent ABI-visible miscompile.
  if void and (not ex_is_no_tail(d.value)) {
    vrs := rv_call_ret_sret_span(d.value, decls, src, a)
    vre := rv_call_ret_enum_sret_span(d.value, decls, src, a)
    if vrs.n != 0 or vre.n != 0 { emit_rv_sret_discard(d.value, sb, a, src, ephead, pcount, d.body_stmts, decls, Option.None, 0) }
    if vrs.n == 0 and vre.n == 0 { emit_rv_expr(d.value, sb, a, src, ephead, pcount, d.body_stmts, decls, Option.None, 0) }
  }
  emit_rv_epilogue(frame, sb)
  RV_SUB_GPS = 0
  RV_SUB_GPL = 0
}

## If `e` is a print/println(StrLit) call, emit its `.Lstr<lbl>` data.
rv_str_data_if_print := fn(e : ptr(Expr), in out sb : rt::StrBuf, src : ptr(u8), a : rt::Arena) {
  match deref(e) {
    Expr::Call(cs, cl, nargs, args_head) => {
      nm := str_at((src + cs), cl)
      ispln := nm == "println"
      isp := (nm == "print" or ispln) and arg_any(args_head)
      mut sarg := unchecked bitcast(ptr(Expr), 0)
      match args_head { Some(args_headq) => { ga := deref(arg_p(args_headq)) ; sarg = ga.e }; None => {} }
      ok := isp and expr_is_str_lit(sarg)
      if ok { emit_rv_str_bytes(sb, src, expr_str_lit_ns(sarg), expr_str_lit_nl(sarg), expr_str_lit_label(sarg)) }
    }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::StructLit
      | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit
      | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked
      | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => {}
  }
}
emit_rv_str_data := fn(list : Option(ptr(mut Stmt)), in out sb : rt::StrBuf, src : ptr(u8), a : rt::Arena) {
  mut s : Option(ptr(mut Stmt)) = list
  loop {
    match s {
      Some(sq) => {
        st := deref(stmt_p(Stmt, sq))
        match st {
          Stmt::ExprStmt(e, nx) => { rv_str_data_if_print(e, sb, src, a) ; s = nx }
          Stmt::While(c, b, nx) => { emit_rv_str_data(b, sb, src, a) ; s = nx }
          Stmt::If(c, th, el, nx) => { emit_rv_str_data(th, sb, src, a) ; emit_rv_str_data(el, sb, src, a) ; s = nx }
          Stmt::Match(msc, mah, mnx) => { mut arm : Option(ptr(mut Arm)) = mah ; loop { match arm { Some(armq) => { am := deref(arm_p(armq)) ; if ast::arm_body_first_use(mah, armq) { emit_rv_str_data(am.body_stmts, sb, src, a) } ; arm = am.next }; None => { break } } } ; s = mnx }
          Stmt::Assign(ns, nl, v, nx) => { s = nx }
          Stmt::Return(rv, nx) => { s = nx }
          Stmt::FieldAssign(bns, bnl, fns, fnl, fv, nx) => { s = nx }
          Stmt::IndexFieldAssign(_ifb, _ifi, _iffs, _iffl, _ifv, ifnx) => { s = ifnx }
          Stmt::FieldPathAssign(_fpp, _fpv, fpnx) => { s = fpnx }
          Stmt::DerefAssign(_dpe, _dval, dnx) => { s = dnx }
          Stmt::IndexAssign(ib, ii, iv, nx) => { s = nx }
          Stmt::For(fns, fnl, flo, fhi, fb, nx) => { emit_rv_str_data(fb, sb, src, a) ; s = nx }
          Stmt::CompForRange(rvs, rvl, rlo, rhi, rb, nx) => { emit_rv_str_data(rb, sb, src, a) ; s = nx }
          Stmt::CompIf(cc, th, el, nx) => { emit_rv_str_data(th, sb, src, a) ; emit_rv_str_data(el, sb, src, a) ; s = nx }
          Stmt::Loop(lb, lnx) => { emit_rv_str_data(lb, sb, src, a) ; s = lnx }
          Stmt::Unchecked(ub, unx) => { emit_rv_str_data(ub, sb, src, a) ; s = unx }
          Stmt::Break(_bv, _bd, bnx) => { s = bnx }
          Stmt::Continue(_cd, cnx) => { s = cnx }
          ## #544 stage 1 — enumerated once #680/#660 made this `match` checked: a new variant is refused here.
          Stmt::CompFor | Stmt::CompMatch | Stmt::AllocWith => { s = Option.None }
        }
      }
      None => { break }
    }
  }
}

## FLOAT rodata: `.Lflt<start>: .double <text>` for every FloatLit reachable from `e`.
emit_rv_float_data_expr := fn(e : ptr(Expr), in out sb : rt::StrBuf, src : ptr(u8), a : rt::Arena) {
  match deref(e) {
    Expr::FloatLit(fs, fl) => { if rv_flt_first(fs) { push_str(sb, ".align 3\n.Lflt") ; push_int(sb, i64(fs)) ; push_str(sb, ":\n  .double ") ; push_str(sb, str_at((src + fs), fl)) ; push_str(sb, "\n") } }
    Expr::Bin(op, l, r) => { emit_rv_float_data_expr(l, sb, src, a) ; emit_rv_float_data_expr(r, sb, src, a) }
    Expr::If(c, t, f) => { emit_rv_float_data_expr(c, sb, src, a) ; emit_rv_float_data_expr(t, sb, src, a) ; emit_rv_float_data_expr(f, sb, src, a) }
    Expr::Call(cs, cl, n, ah) => { mut g : Option(ptr(mut Arg)) = ah ; loop { match g { Some(gq) => { ga := deref(arg_p(gq)) ; emit_rv_float_data_expr(ga.e, sb, src, a) ; g = ga.next }; None => { break } } } }
    Expr::Field(base, fs, fl) => { emit_rv_float_data_expr(base, sb, src, a) }
    Expr::Index(base, idx) => { emit_rv_float_data_expr(base, sb, src, a) ; emit_rv_float_data_expr(idx, sb, src, a) }
    Expr::Unchecked(inner) => { emit_rv_float_data_expr(inner, sb, src, a) }
    ## FloatLits inside a struct / array / enum LITERAL — recurse so their `.Lflt` cells emit.
    Expr::StructLit(ss, sl, nf, fh) => { mut g : Option(ptr(mut Arg)) = fh ; loop {match g { Some(gq) => { ga := deref(arg_p(gq)) ; emit_rv_float_data_expr(ga.e, sb, src, a) ; g = ga.next }; None => { break } } } }
    Expr::ArrayLit(nel, eh) => { mut g : Option(ptr(mut Arg)) = eh ; loop {match g { Some(gq) => { ga := deref(arg_p(gq)) ; emit_rv_float_data_expr(ga.e, sb, src, a) ; g = ga.next }; None => { break } } } }
    Expr::EnumLit(es, el, vs, vl, np, ph) => { mut g : Option(ptr(mut Arg)) = ph ; loop {match g { Some(gq) => { ga := deref(arg_p(gq)) ; emit_rv_float_data_expr(ga.e, sb, src, a) ; g = ga.next }; None => { break } } } }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Match | Expr::AddrOf | Expr::Deref | Expr::StrLit
      | Expr::Try | Expr::Slice | Expr::CompField | Expr::Lambda | Expr::FnRef | Expr::Bitcast
      | Expr::Loop => {}
  }
}
emit_rv_float_data := fn(list : Option(ptr(mut Stmt)), in out sb : rt::StrBuf, src : ptr(u8), a : rt::Arena) {
  mut s : Option(ptr(mut Stmt)) = list
  loop {
    match s {
      Some(sq) => {
        st := deref(stmt_p(Stmt, sq))
        match st {
          Stmt::Assign(ns, nl, v, nx) => { emit_rv_float_data_expr(v, sb, src, a) ; s = nx }
          Stmt::Return(rv, nx) => { if unchecked bitcast(usize, rv) != 0 { emit_rv_float_data_expr(rv, sb, src, a) } ; s = nx }
          Stmt::ExprStmt(e, nx) => { emit_rv_float_data_expr(e, sb, src, a) ; s = nx }
          Stmt::While(c, b, nx) => { emit_rv_float_data_expr(c, sb, src, a) ; emit_rv_float_data(b, sb, src, a) ; s = nx }
          Stmt::If(c, th, el, nx) => { emit_rv_float_data_expr(c, sb, src, a) ; emit_rv_float_data(th, sb, src, a) ; emit_rv_float_data(el, sb, src, a) ; s = nx }
          Stmt::FieldAssign(bns, bnl, fns, fnl, fv, nx) => { emit_rv_float_data_expr(fv, sb, src, a) ; s = nx }
          Stmt::IndexFieldAssign(_ifb, _ifi, _iffs, _iffl, ifv, ifnx) => { emit_rv_float_data_expr(ifv, sb, src, a) ; s = ifnx }
          Stmt::IndexAssign(ib, ii, iv, nx) => { emit_rv_float_data_expr(iv, sb, src, a) ; s = nx }
          Stmt::Match(msc, mah, mnx) => { mut arm : Option(ptr(mut Arm)) = mah ; loop { match arm { Some(armq) => { am := deref(arm_p(armq)) ; if ast::arm_body_first_use(mah, armq) { emit_rv_float_data(am.body_stmts, sb, src, a) } ; arm = am.next }; None => { break } } } ; s = mnx }
          Stmt::For(fns, fnl, flo, fhi, fb, nx) => { emit_rv_float_data_expr(flo, sb, src, a) ; if unchecked bitcast(usize, fhi) != 0 { emit_rv_float_data_expr(fhi, sb, src, a) } ; emit_rv_float_data(fb, sb, src, a) ; s = nx }
          Stmt::CompForRange(rvs, rvl, rlo, rhi, rb, nx) => { emit_rv_float_data_expr(rlo, sb, src, a) ; if unchecked bitcast(usize, rhi) != 0 { emit_rv_float_data_expr(rhi, sb, src, a) } ; emit_rv_float_data(rb, sb, src, a) ; s = nx }
          Stmt::CompIf(cc, th, el, nx) => { emit_rv_float_data(th, sb, src, a) ; emit_rv_float_data(el, sb, src, a) ; s = nx }
          Stmt::Loop(lb, lnx) => { emit_rv_float_data(lb, sb, src, a) ; s = lnx }
          Stmt::Unchecked(ub, unx) => { emit_rv_float_data(ub, sb, src, a) ; s = unx }
          Stmt::Break(_bv, _bd, bnx) => { s = bnx }
          Stmt::Continue(_cd, cnx) => { s = cnx }
          ## #544 stage 1 — enumerated once #680/#660 made this `match` checked: a new variant is refused here.
          Stmt::DerefAssign | Stmt::FieldPathAssign | Stmt::CompFor | Stmt::CompMatch | Stmt::AllocWith => { s = Option.None }
        }
      }
      None => { break }
    }
  }
}

## TOOL-5 — the cross-target test filter and the scalar Result return convention mirror the AArch64
## runner. Each selected test is emitted with the original declaration index as its synthetic label.
rv_test_selected := fn(src : ptr(u8), start : usize, len : usize) -> bool {
  if RV_TEST_FILTER_N == 0 { return true }
  desc := str_at((src + start), len)
  needle := str_at(unchecked bitcast(ptr(u8), RV_TEST_FILTER_P), RV_TEST_FILTER_N)
  if needle.len > desc.len { return false }
  mut i : usize = 0
  while i + needle.len <= desc.len {
    if str_at(unchecked bitcast(usize, desc.ptr) + i, needle.len) == needle { return true }
    i += 1
  }
  false
}

rv_test_is_result := fn(src : ptr(u8), d : Decl) -> bool {
  if d.ret_tl < 6 { return false }
  str_at((src + d.ret_ts), 6) == "Result"
}

rv_emit_test_desc := fn(in out sb : rt::StrBuf, src : ptr(u8), start : usize, len : usize, idx : usize) {
  push_str(sb, ".Lrvtestdesc") ; push_int(sb, i64(idx)) ; push_str(sb, ":\n  .byte ")
  if len == 0 { push_str(sb, "0\n") } else {
    mut i : usize = 0
    while i < len {
      if i != 0 { push_str(sb, ", ") }
      push_int(sb, i64(bytes(str_at((src + start), len))[i]))
      i += 1
    }
    push_byte(sb, 10)
  }
}

rv_emit_test_report := fn(in out sb : rt::StrBuf, idx : usize, dlen : usize, kind : usize) {
  push_str(sb, "  li a0, 1\n  la a1, .Lrvtestprefix\n  li a2, 5\n  li a7, 64\n  ecall\n  li a0, 1\n  la a1, .Lrvtestdesc") ; push_int(sb, i64(idx))
  push_str(sb, "\n  li a2, ") ; push_int(sb, i64(dlen)) ; push_str(sb, "\n  li a7, 64\n  ecall\n  li a0, 1\n  la a1, .Lrvtest")
  if kind == 0 { push_str(sb, "ok") }
  if kind == 1 { push_str(sb, "soft") }
  if kind == 2 { push_str(sb, "trap") }
  push_str(sb, "\n  li a2, ")
  if kind == 0 { push_int(sb, i64(5)) }
  if kind != 0 { push_int(sb, i64(14)) }
  push_str(sb, "\n  li a7, 64\n  ecall\n")
}

## A sequential RV64 Linux runner. `clone(SIGCHLD)` supplies the same one-child isolation contract as
## the native runner; wait4 status is decoded before the next test is launched.
rv_emit_test_runner := fn(decls : ptr(rt::Vec), in out sb : rt::StrBuf, src : ptr(u8), a : rt::Arena) {
  push_str(sb, ".section .rodata\n.Lrvtestprefix: .byte 116, 101, 115, 116, 32\n.Lrvtestok: .byte 58, 32, 111, 107, 10\n.Lrvtestsoft: .byte 58, 32, 70, 65, 73, 76, 32, 40, 115, 111, 102, 116, 41, 10\n.Lrvtesttrap: .byte 58, 32, 70, 65, 73, 76, 32, 40, 116, 114, 97, 112, 41, 10\n")
  cnt := rt::vec_len(deref(decls))
  mut i : usize = 0
  while i < cnt {
    d := deref(decl_get(decls, i))
    if d.kind == 5 and rv_test_selected(src, d.name_start, d.name_len) { rv_emit_test_desc(sb, src, d.name_start, d.name_len, i) }
    i += 1
  }
  push_str(sb, ".text\n.global _start\n_start:\n  li s2, 0\n")
  i = 0
  while i < cnt {
    d := deref(decl_get(decls, i))
    if d.kind == 5 and rv_test_selected(src, d.name_start, d.name_len) {
      push_str(sb, "  li a0, 17\n  li a1, 0\n  li a2, 0\n  li a3, 0\n  li a4, 0\n  li a7, 220\n  ecall\n  beqz a0, .Lrvchild") ; push_int(sb, i64(i)) ; push_str(sb, "\n  bltz a0, .Lrvforkfail") ; push_int(sb, i64(i)) ; push_str(sb, "\n  mv s3, a0\n  addi sp, sp, -16\n  mv a0, s3\n  mv a1, sp\n  li a2, 0\n  li a3, 0\n  li a7, 260\n  ecall\n  bltz a0, .Lrvwaitfail") ; push_int(sb, i64(i)) ; push_str(sb, "\n  ld t0, 0(sp)\n  addi sp, sp, 16\n  andi t1, t0, 127\n  bnez t1, .Lrvtrap") ; push_int(sb, i64(i)) ; push_str(sb, "\n")
      if rv_test_is_result(src, d) {
        push_str(sb, "  srli t1, t0, 8\n  andi t1, t1, 255\n  bnez t1, .Lrvsoft") ; push_int(sb, i64(i)) ; push_str(sb, "\n")
      }
      rv_emit_test_report(sb, i, d.name_len, 0)
      push_str(sb, "  j .Lrvnext") ; push_int(sb, i64(i)) ; push_str(sb, "\n")
      push_str(sb, ".Lrvsoft") ; push_int(sb, i64(i)) ; push_str(sb, ":\n")
      rv_emit_test_report(sb, i, d.name_len, 1)
      push_str(sb, "  addi s2, s2, 1\n")
      if not RV_TEST_KEEP { push_str(sb, "  j .Lrvdone\n") } else { push_str(sb, "  j .Lrvnext") ; push_int(sb, i64(i)) ; push_str(sb, "\n") }
      push_str(sb, ".Lrvtrap") ; push_int(sb, i64(i)) ; push_str(sb, ":\n")
      rv_emit_test_report(sb, i, d.name_len, 2)
      push_str(sb, "  addi s2, s2, 1\n")
      if not RV_TEST_KEEP { push_str(sb, "  j .Lrvdone\n") } else { push_str(sb, "  j .Lrvnext") ; push_int(sb, i64(i)) ; push_str(sb, "\n") }
      push_str(sb, ".Lrvforkfail") ; push_int(sb, i64(i)) ; push_str(sb, ":\n  j .Lrvtrap") ; push_int(sb, i64(i)) ; push_str(sb, "\n")
      push_str(sb, ".Lrvwaitfail") ; push_int(sb, i64(i)) ; push_str(sb, ":\n  addi sp, sp, 16\n  j .Lrvtrap") ; push_int(sb, i64(i)) ; push_str(sb, "\n")
      push_str(sb, ".Lrvchild") ; push_int(sb, i64(i)) ; push_str(sb, ":\n  call __test") ; push_int(sb, i64(i))
      if rv_test_is_result(src, d) {
        push_str(sb, "\n  beqz a0, .Lrvchildok") ; push_int(sb, i64(i)) ; push_str(sb, "\n  li a0, 1\n  j .Lrvchildexit") ; push_int(sb, i64(i)) ; push_str(sb, "\n.Lrvchildok") ; push_int(sb, i64(i)) ; push_str(sb, ":\n  li a0, 0\n")
      } else { push_str(sb, "\n  li a0, 0\n") }
      push_str(sb, ".Lrvchildexit") ; push_int(sb, i64(i)) ; push_str(sb, ":\n  li a7, 93\n  ecall\n")
      push_str(sb, ".Lrvnext") ; push_int(sb, i64(i)) ; push_str(sb, ":\n")
    }
    i += 1
  }
  push_str(sb, ".Lrvdone:\n  mv a0, s2\n  li a7, 93\n  ecall\n")
}

## Emit a complete runnable RV64 GAS program: `_start` (call main, exit(a0)) + every fn + `.data`.
pub emit_rv_program := fn(decls : ptr(rt::Vec), in out sb : rt::StrBuf, src : ptr(u8), src_n : usize, a0 : rt::Arena) {
  ## `a` advances past the fixed-array parameter plan's tables (`rv_isel_plan`), when it reserves any.
  mut a := a0
  ## #529 — the lowerers see identity-class bitcasts erased into their operands (`ast::bitcast_identity_erase`).
  ast::bitcast_identity_erase(unchecked bitcast(usize, a.base), unchecked bitcast(usize, a.base) + a.off)
  lower_layout::set_call_signedness_decls(decls)       ## #725: call operands take the callee's result signedness
  ## The span scans' bound, published HERE rather than only by the driver. This is exactly where the
  ## emitter's own `*_SRC_N` global used to be set, and it keeps the guarantee that had: correct by
  ## construction for ANY caller of this emitter, not just for the one driver site. Same value
  ## (`src_n`), no new global, no threading — the shared `ast::AST_SRC_N` already exists.
  ast::set_src_extent(src_n)
  RV_PRINT_I64 = false
  ## COMPTIME `when`-GUARD gating (Comptime §7.1/§9; CT-5) — BEFORE any callee resolution or emission,
  ## exactly where x86 `lower::emit_program` runs it. A decl gated on another arch is neutered to an
  ## as-if-absent no-op here, so an arch-gated raw-`asm` body (`lib/std/thread.al`) never reaches `as`.
  apply_when_guards(decls, src, lower::ctfold::target_arch_name(), lower::ctfold::target_os_name())
  ## #1641's review: which fixed-array parameter functions stay legacy (`rv_isel_plan`).
  rv_isel_plan(decls, sb, src, a)
  ## Each program emission gets a fresh deterministic label namespace. Within it, rv_next_label remains
  ## monotonic across functions, nested control flow, and generic re-emission.
  RV_NL = 0
  ## `_start`: initialise the RISC-V GLOBAL POINTER `gp` before anything else, then call main and exit.
  ## The linker RELAXES a nearby `la sym` into gp-relative `addi rd, gp, off`; without gp set that
  ## dereferences garbage and segfaults (module_const's HEIGHT read). The `.option norelax` around the
  ## gp-load is mandatory — otherwise the linker relaxes the gp setup itself into nonsense.
  if RV_TEST_MODE { rv_emit_test_runner(decls, sb, src, a) }
  cnt := rt::vec_len(deref(decls))
  if not RV_TEST_MODE {
    push_str(sb, ".text\n.global _start\n_start:\n.option push\n.option norelax\n  la gp, __global_pointer$\n.option pop\n  call main\n")
    ## ABI appendix §3.3: exit with the body's result, `0` when it has none (#1983).
    mut entry_void := false
    mut ei : usize = 0
    while ei < cnt {
      d := deref(decl_get(decls, ei))
      if d.is_fn and str_at((src + d.name_start), d.name_len) == "main" { entry_void = d.ret_tl == 0 ; ei = cnt }
      else { ei += 1 }
    }
    if entry_void { push_str(sb, "  li a0, 0\n") }
    push_str(sb, "  li a7, 93\n  ecall\n")
  }
  ## GENERICS (§8 mono): instances are RECORDED DURING EMIT — every generic CALL site (emit_rv_expr)
  ## resolves its type-arg and appends via rv_inst_add (dedup) into the fixed RV_INST_* arrays.
  ## Emitting the non-generic fns seeds the set; the mono loop below emits each instance, and an
  ## instance's own generic calls append further instances (transitive), the loop re-reading RV_INST_N.
  RV_INST_N = 0
  ## the float-literal pool is per PROGRAM, like the instance set (see RV_FLT_OFF).
  RV_FLT_N = 0
  mut i : usize = 0
  while i < cnt {
    d := deref(decl_get(decls, i))
    if d.kind == 1 or (RV_TEST_MODE and d.kind == 5 and rv_test_selected(src, d.name_start, d.name_len)) {
      if d.kind == 5 { RV_TEST_DECL_INDEX = i }
      ## IR slice 1c: a function the shared IR builds and verifies is emitted by the selector
      ## (`src/riscv64/isel.al`); every other one keeps its legacy emission (owner decision D7).
      if not (d.kind == lower_layout::DECL_KIND_FN and rv_isel_try(decls, i, sb, src, a)) { emit_rv_fn(d, sb, a, src, decls) }
    }
    ## IR slice 2a: a bodyless `@abi(syscall)` declaration is a trampoline the shared IR builds
    ## (`docs/ir-slice-2.md`). The legacy emitter has none, so a refused one stays absent, as before.
    if d.kind == lower_layout::DECL_KIND_SYSCALL { sys_sel := rv_isel_try(decls, i, sb, src, a) }
    i += 1
  }
  ## emit one monomorphized instance per RECORDED (generic-fn, type) pair, with the instance
  ## substitution active (RV_SUB_ITS/ITL); emit_rv_fn skips the leading type-param. The loop re-reads
  ## RV_INST_N so instances discovered while emitting an earlier instance are also emitted.
  mut mi : usize = 0
  while mi < RV_INST_N {
    mgi := RV_INST_GI[mi]
    RV_SUB_ITS = RV_INST_TS[mi]
    RV_SUB_ITL = RV_INST_TL[mi]
    RV_SUB_ITS2 = RV_INST_TS2[mi]
    RV_SUB_ITL2 = RV_INST_TL2[mi]
    RV_SUB_ITS3 = RV_INST_TS3[mi]
    RV_SUB_ITL3 = RV_INST_TL3[mi]
    gdi := deref(decl_get(decls, mgi))
    emit_rv_fn(gdi, sb, a, src, decls)
    RV_SUB_ITS = 0
    RV_SUB_ITL = 0
    RV_SUB_ITS2 = 0
    RV_SUB_ITL2 = 0
    RV_SUB_ITS3 = 0
    RV_SUB_ITL3 = 0
    mi = mi + 1
  }
  ## `__print_u64`: render a0 as unsigned decimal into `.Lnumbuf` (backward) and write it to fd 1.
  ## Numeric local labels (1:/1b); value 0 prints one '0'. RV64 M-extension divu/mul for the digits.
  push_str(sb, "__print_u64:\n  la a3, .Lnumbuf\n  addi a4, a3, 24\n  mv a5, a4\n  li a6, 10\n")
  push_str(sb, "1:\n  divu a7, a0, a6\n  mul t0, a7, a6\n  sub t0, a0, t0\n  addi t0, t0, 48\n  addi a5, a5, -1\n  sb t0, 0(a5)\n  mv a0, a7\n  bnez a0, 1b\n")
  push_str(sb, "  li a0, 1\n  mv a1, a5\n  sub a2, a4, a5\n  li a7, 64\n  ecall\n  ret\n")
  ## `.data`: a print newline byte + a 24-byte itoa buffer, then one `.quad` cell per module-level
  ## SCALAR global (8-byte aligned). Non-scalar globals get no cell → a read falls to the fail-loud ebreak.
  push_str(sb, ".data\n.Lprnl:\n  .byte 10\n.align 3\n.Lnumbuf:\n  .zero 24\n")
  mut gi : usize = 0
  while gi < cnt {
    d := deref(decl_at(Decl, rt::vec_get(deref(decls), gi)))
    ## `name_len != 0` on all three arms: a `when`-guarded decl that folded FALSE for this target was
    ## neutered to a NAMELESS kind-0 no-op (`lower_layout::apply_when_guards`), and a nameless global cell would
    ## emit an EMPTY label (`.align 3` / `:` / `.quad …`) that `as` rejects. As-if-absent means no cell.
    ## #1740: a binding `mk := m::mk` (an alias or a brand, `ret_tl != 0`) is erased and emits no symbol
    ## (Modules §4.1, §9), as x86_64's data emitter skips it; its cell `mk` collided with the function.
    if d.is_fn == false and d.kind == 0 and d.arity == 0 and d.ret_tl == 0 and d.name_len != 0 and ex_value_is_scalar(d.value) {
      push_str(sb, ".align 3\n") ; lower_layout::push_decl_global_label(sb, decls, src, d) ; push_str(sb, ":\n  .quad ") ; push_int(sb, ex_value_init(d.value, decls, src)) ; push_str(sb, "\n")
    }
    ## a FLOAT-valued global — `.data` cell is a `.double`. Null-guard d.value before touching it.
    if d.is_fn == false and d.kind == 0 and d.arity == 0 and d.name_len != 0 {
      if unchecked bitcast(usize, d.value) != 0 {
        if expr_is_float_lit(d.value) {
          push_str(sb, ".align 3\n") ; lower_layout::push_decl_global_label(sb, decls, src, d) ; push_str(sb, ":\n  .double ") ; push_str(sb, str_at((src + expr_float_lit_ns(d.value)), expr_float_lit_nl(d.value))) ; push_str(sb, "\n")
        }
      }
    }
    ## an AGGREGATE global (struct/array/enum initializer) — its `.data` cells emitted RECURSIVELY as
    ## ascending 8-byte cells (nested struct fields flattened), addressed by its plain-name label.
    if d.is_fn == false and d.kind == 0 and d.arity == 0 and d.name_len != 0 {
      if unchecked bitcast(usize, d.value) != 0 {
        if rv_value_is_agg(d.value) {
          push_str(sb, ".align 3\n") ; lower_layout::push_decl_global_label(sb, decls, src, d) ; push_str(sb, ":\n")
          emit_rv_global_cells(d.value, sb, decls, src, a)
        }
      }
    }
    gi += 1
  }
  mut si : usize = 0
  while si < cnt {
    d := deref(decl_at(Decl, rt::vec_get(deref(decls), si)))
    ## #2065 — a print that ENDS a no-result fn is its trailing expression (`d.value`), not a statement:
    ## its `.Lstr` data is owed too, or the write that references it fails at link.
    if d.kind == 1 { emit_rv_str_data(d.body_stmts, sb, src, a) ; rv_str_data_if_print(d.value, sb, src, a) }
    si += 1
  }
  ## FLOAT rodata — one `.Lflt<start>: .double` cell per FloatLit in every fn body. The walk MUST
  ## cover the TRAILING RETURN EXPRESSION (`d.value`) as well as the statement list: a fn whose whole
  ## body IS an expression has an EMPTY `body_stmts`, so its FloatLits had no cell emitted at all
  ## while `emit_rv_expr`'s FloatLit arm still emitted `la t0, .Lflt<start>` — every `math_*` test
  ## then died at `ld` on an undefined `.Lflt…` coming out of `std::math::abs`
  ## (`fn(x : f64) -> f64 { if x < 0.0 { 0.0 - x } else { x } }`, a pure trailing `if` expression).
  ## `d.value` is the `Num(-1)` no-tail sentinel when a fn has no trailing expr, and may be null on a
  ## decl that carries no value — both guarded, mirroring `emit_rv_fn`'s own tail emit.
  mut fdi : usize = 0
  while fdi < cnt {
    d := deref(decl_at(Decl, rt::vec_get(deref(decls), fdi)))
    if d.kind == 1 {
      emit_rv_float_data(d.body_stmts, sb, src, a)
      if unchecked bitcast(usize, d.value) != 0 {
        if not ex_is_no_tail(d.value) { emit_rv_float_data_expr(d.value, sb, src, a) }
      }
    }
    fdi += 1
  }
  ## `__print_i64`: the SIGNED twin of the renderer above (Stdlib appendix §2 — base-10, minimal
  ## digits, a leading `-` for a negative two's-complement value). Selected by the hole's static type
  ## in `emit_rv_print_template`; `__print_u64` is untouched, so an unsigned hole keeps its bytes.
  ##
  ## WHY IT IS LAST. Appending, rather than inserting next to `__print_u64` in the runtime prologue,
  ## is what keeps every existing line number and code offset in the emitted artifact where it was.
  ## Inserting it there instead was MEASURED: 976 corpus-manifest pairs changed — 226 `assemble`
  ## diagnostics whose text names a line of the emitted file and 748 wasm trap backtraces that carry
  ## a function index and a code offset — with not one program behaving differently. That is exactly
  ## the class of mass row movement the manifest header already goes to some length to avoid, and
  ## re-blessing a thousand rows of noise is where a real transition would hide. Emitting it at all is
  ## then gated on the flag, because appending alone still moved 8 wasm trap backtraces: adding ANY
  ## function grows the type/function sections and pushes the code section two bytes later. Gated, a
  ## program with no signed hole is byte-identical to before, and the measured transition is the four
  ## rows of the new fixture and nothing else.
  ##
  ## `sub a0, zero, a0` on i64::MIN wraps back to i64::MIN, and that word read as UNSIGNED (divu) is
  ## exactly the magnitude 2^63 — so the minimum needs no special case and no widening. Getting that
  ## wrong is the obvious wrong fix here (`test/print_int_i64_min.al` records the x86_64 twin).
  ##
  ## The sign is remembered in `.Lnumbuf[0]`, not in a register: the digits are written BACKWARD from
  ## `.Lnumbuf+24` and are at most 20 bytes (u64::MAX), or 19 + the `-` on this path, so byte 0 is
  ## always free. Numeric local labels 2:/3: — the rest of this backend's emission uses only 1:.
  if RV_PRINT_I64 {
    push_str(sb, ".text\n__print_i64:\n  la a3, .Lnumbuf\n  addi a4, a3, 24\n  mv a5, a4\n  li a6, 10\n  sb zero, 0(a3)\n")
    push_str(sb, "  bgez a0, 2f\n  li t0, 1\n  sb t0, 0(a3)\n  sub a0, zero, a0\n")
    push_str(sb, "2:\n  divu a7, a0, a6\n  mul t0, a7, a6\n  sub t0, a0, t0\n  addi t0, t0, 48\n  addi a5, a5, -1\n  sb t0, 0(a5)\n  mv a0, a7\n  bnez a0, 2b\n")
    push_str(sb, "  lbu t0, 0(a3)\n  beqz t0, 3f\n  li t0, 45\n  addi a5, a5, -1\n  sb t0, 0(a5)\n")
    push_str(sb, "3:\n  li a0, 1\n  mv a1, a5\n  sub a2, a4, a5\n  li a7, 64\n  ecall\n  ret\n")
  }
}

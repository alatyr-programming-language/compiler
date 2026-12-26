## selfhost::lower::mono — the MONOMORPHIZATION PRE-PASS: the walk that collects, ahead of emit, every
## generic instance a program actually needs (`collect_insts_expr`/`collect_insts_stmts`), plus the
## local-type recovery the walk needs to name an implicit-UFCS receiver's instance (`block_decl_type`,
## `recv_full_pre`/`recv_full_emit`, the `{}`-template `print` hole types, the aggregate operand type).
##
## MOD-12: `src/lower.al` supplies module `lower`'s own items and `src/lower/` supplies its children;
## the two halves are ONE module scope (Modules §1), so `driver`'s `lower::` call sites are untouched
## and this file is a DESCENDANT of `lower`. Everything it does not import — `streq`,
## `decl_get`, `ret_call_target`, `generic_decl_of`, the `LocalTypeSpan` TYPE — binds `lower.al`'s OWN
## declaration through the ancestor chain (Modules §3 for values, TYPE-ANCESTOR for types).
##
## State, and this is the band that makes the rule concrete. `_bdt_active` (the `block_decl_type`
## re-entrancy guard) travels HERE: nothing outside the band ever named it. The FIVE pre-pass context
## globals stay declared in `src/lower.al` and are read AND WRITTEN from here through the ancestor
## chain (`09242cc`, twelve committed fixtures): `COLLECT_BODY` (12 further sites in the parent),
## `COLLECT_MOD_S`/`COLLECT_MOD_L` (5 each), `EMIT_BODY` (2 in the parent, 11 in `lower::fnval`) and
## `EMIT_PARAMS` (6 / 7). No accessor pair, no `LCtx` field: a descendant writing an ancestor's
## non-`pub` global emits `lower__COLLECT_BODY(%rip)`, which is exactly what is wanted in a pre-pass
## that runs once per top-level fn.
##
## The five externally-called entry points are re-imported into `lower.al` by BARE NAME.
arg_p := ast::arg_p
arg_at := ast::arg_at
arm_p := ast::arm_p
stmt_p := ast::stmt_p
stmt_any := ast::stmt_any
stmt_next := ast::stmt_next
local_type_span := ast::local_type_span
(Arg, Decl, Expr, Param, Stmt) := ast
param_any := ast::param_any
(CSpan, arg_expr_at, decl_at, var_name_span) := lower_ctx
(base_type_name, enum_decl_of, enum_inst_words, struct_decl_of, struct_words, typearg_at) := lower_layout
(CtMember, ct_members_top, ct_members_set, CtBindSort, CtBound, ct_bound_top, ct_bound_set) := lower_ctx
(CtPick) := ct_reflect


## The declared TYPE span of a local named `[ns2, nl2)` — scan the block `head` for its `name : T = …`
## `Assign` (the DECLARATION occurrence) and read the annotation via `local_type_span`. Used by the
## pre-pass to type a `{}`-template `print` hole argument (a slot read isn't available there). v1:
## same-block, annotated locals; last declaration wins.
## The return-ENUM type span of a `m := f(…)` binding whose callee `f` returns a CONCRETE generic-enum
## instance (`Result(u64, u64)` — NO callee type-PARAMETER in the return). Lets `block_decl_type` type
## the bound local `m` so a later `m.unwrap()` / `m.expect(msg)` / `m.ok()` (implicit-UFCS, receiver-keyed)
## recovers its type-args from `m`'s declared return — the call-site-local recovery, one level deep.
## Returns 0/0 for a non-call RHS, a non-enum return, or a return that NAMES a callee type-parameter the
## call does not write (e.g. a generic `map`/`ok` return `Result(U, E)`/`Option(T)`): resolving those needs substitution the
## SLOT path performs but this source-scan resolver cannot, so they stay on the fail-loud path (bounded).
call_rhs_concrete_enum_span := fn(v : ptr(Expr), decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena) -> CSpan {
  mut res := CSpan(s = 0, n = 0)
  match deref(v) {
    Expr::Call(cs, cl, nargs, ah) => {
      if enum_ret_call_d(v, decls, src, a) {
        esp := call_ret_enum_span_d(v, decls, src, a)
        ci := ret_call_target(decls, src, cs, cl, nargs, ah, a)
        if esp.n != 0 and ci >= 0 {
          ## #1994: a generic callee whose type arguments are written has a result type with them put in
          ## (`allocate(u8, …)` answers `Result(Handle(u8), AllocError)`), the one the instance is keyed by.
          mut ca := a
          wo : Option(CSpan) = ir::inst_call_ret(decls, src, usize(ci), nargs, ah, ca)
          match wo { Some(w) => { return w }; None => {} }
          ## CONCRETE only: reject if any top-level return type-arg names a callee type-parameter.
          mut k := 0
          mut go := true
          mut anyp := false
          while go {
            ta := typearg_at(src, esp.s, esp.n, k)
            if ta.n == 0 { go = false }
            else { if callee_param_pos(decls, usize(ci), src, ta.s, ta.n, a) >= 0 { anyp = true } ; k += 1 }
          }
          if anyp == false { res = CSpan(s = esp.s, n = esp.n) }
        }
      }
    }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::StructLit
      | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit
      | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked
      | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => {}
  }
  res
}
## RE-ENTRANCY GUARD: `block_decl_type` now types a call-RHS local via `call_rhs_concrete_enum_span` →
## `ret_call_target` → `recv_full_emit` → `block_decl_type` (the receiver-keyed redirect added in
## 168297b), so a binding whose RHS call takes the SAME local as its arg 0 (`a = f(a, …)`) would recurse
## forever → stack overflow. One level only: a re-entrant call returns empty (the nested redirect just
## doesn't fire — a concrete-return callee still resolves by arity), breaking the cycle. Neutral: at HEAD
## `block_decl_type` never reached `ret_call_target`, so this path is entirely new.
mut _bdt_active : bool = false
pub block_decl_type := fn(head : Option(ptr(mut Stmt)), ns2 : usize, nl2 : usize, src : ptr(u8), decls : ptr(rt::Vec), a : rt::Arena) -> LocalTypeSpan {
  if _bdt_active { return LocalTypeSpan(s = 0, n = 0) }
  _bdt_active = true
  mut s : Option(ptr(mut Stmt)) = head
  mut rs := 0
  mut rn := 0
  loop {
    match s {
      Some(sq) => {
        st := deref(stmt_p(Stmt, sq))
        mut isas := false
        match st {
          Stmt::Assign(ans, anl, v, nx) => {
            isas = true
            if lower_ctx::streq(src, ans, anl, ns2, nl2) {
              lt := local_type_span(src, ans, anl)
              if lt.n != 0 { rs = lt.s; rn = lt.n }
              else {
                ## an INFERRED struct local (`p := Pt(…)`, no `: T`) — resolve its type from the RHS
                ## `StructLit`'s name span, the SAME span `expr_type_span` (the emit side) reads, so the
                ## collected `print_one__Pt` instance and the call site agree. Enables `print("{}", p)` on
                ## an inferred struct var (else the call referenced an uncollected `print_one__Pt`).
                sli := struct_lit_info(v)
                eli := enum_lit_info(v)
                crc := call_rhs_concrete_enum_span(v, decls, src, a)
                if sli.is_s { rs = sli.ss; rn = sli.sl }
                else if crc.n != 0 {
                  ## an INFERRED enum local bound from a CONCRETE-return CALL (`m := parse(s)`, `parse ->
                  ## Result(Config, Err)`): type `m` as the callee's return enum, so `m.unwrap()` / `m.ok()`
                  ## (implicit-UFCS receiver-keyed) recover their type-args from `m`. NEUTRAL for src/: at HEAD
                  ## a call-RHS receiver was untracked, so a `m := call(); m.<multi-tparam-method>()` shape
                  ## fail-loud'd (never built) — enabling it is purely additive.
                  rs = crc.s; rn = crc.n
                }
                else if eli.is_e and enum_decl_of(decls, src, eli.es, eli.el) >= 0 {
                  ## an INFERRED enum local (`a := E.A(5)`, no `: T`) — resolve its type from the RHS
                  ## `EnumLit`'s type-name span (`enum_decl_of >= 0` confirms a genuine enum ctor, not a
                  ## UFCS `recv.method(…)` which also parses as `EnumLit`). Without this a bare comparison
                  ## `a == b` over payload-carrying enum LOCALS registered NO `base::derive::eq__<E>` instance
                  ## in the mono pre-pass (the struct-literal branch alone matched), so the emit side's
                  ## synthesized `eq` call linked to an UNDEFINED `base__derive__eq__<E>`. The enum dual of the
                  ## struct-literal inference above.
                  rs = eli.es; rn = eli.el
                }
                else {
                  ## a SNAPSHOT copy `p := S` of a struct GLOBAL — `p` is a proper down-growing local, so
                  ## resolve its type from the global's struct name (no layout issue, unlike passing the
                  ## global itself by-ref). The supported way to `print` a global struct: copy it first.
                  rvn := var_name_span(v)
                  if rvn.n != 0 {
                    gmv := mut_global_value(decls, src, rvn.s, rvn.n)
                    if unchecked bitcast(usize, gmv) != 0 {
                      gsli := struct_lit_info(gmv)
                      if gsli.is_s { rs = gsli.ss; rn = gsli.sl }
                    }
                  }
                }
              }
            }
            s = nx
          }
          Stmt::While | Stmt::FieldAssign | Stmt::Return | Stmt::If | Stmt::Match | Stmt::For
            | Stmt::DerefAssign | Stmt::IndexAssign | Stmt::IndexFieldAssign | Stmt::FieldPathAssign
            | Stmt::Loop | Stmt::Break | Stmt::Continue | Stmt::ExprStmt | Stmt::CompIf | Stmt::CompFor
            | Stmt::CompMatch | Stmt::CompForRange | Stmt::Unchecked | Stmt::AllocWith => {}
        }
        if isas == false { s = stmt_next(sq) }
      }
      None => { break }
    }
  }
  ## not a block-local — a module GLOBAL `{}`-hole (`print("{}", S)`, S a mut STRUCT global): resolve
  ## its type from the global's `StructLit` name. Safe now that `emit_arg` MATERIALIZES a global struct
  ## into a down-growing temp before passing it by-ref (so `print_one__Pt` reads its fields correctly);
  ## the collected instance + the call site agree via this same span. (An array global has no type name.)
  if rn == 0 {
    gmv := mut_global_value(decls, src, ns2, nl2)
    if unchecked bitcast(usize, gmv) != 0 {
      gsli := struct_lit_info(gmv)
      if gsli.is_s { rs = gsli.ss; rn = gsli.sl }
    }
  }
  _bdt_active = false
  LocalTypeSpan(s = rs, n = rn)
}
## If `e` is a `{}`-template variadic `print` call, collect a `print_one(<argtype>)` per hole (the arg's
## type resolved from its declaration in the block `head`). Asked of an `ExprStmt` and of a no-result
## fn's trailing expression (#2065): the two places a `print` statement stands.
pub collect_variadic_print_call := fn(e : ptr(Expr), head : Option(ptr(mut Stmt)), in out insts : IVec, decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena, penv : Option(ptr(mut Param))) {
  if is_variadic_print_call(e, decls, src, 0, 0, a) {
    ecp := call_parts(e)
    collect_variadic_print(ecp.ah, head, insts, decls, src, a, penv)
  }
}
## Collect the `print_one(<argtype>)` instances a `{}`-template variadic `print` call expands to.
## Resolve the same hole shapes as `emit_variadic_print`: plain Vars use their declaring Assign,
## indexed fixed-array reads use the declared element type, and calls use their declared return type.
## A name also registers the type of the binding it sees (`variadic_hole_place_span`), which the emitter
## prefers over the block's.
## Keeping this and the emit-side fallback on one helper prevents an emitted `print_one__T` label from
## outrunning the mono pre-pass (the original failure for `xs[i]` and `f(xs[i])`).
collect_variadic_print := fn(args_head : Option(ptr(mut Arg)), block_head : Option(ptr(mut Stmt)), in out insts : IVec, decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena, penv : Option(ptr(mut Param))) {
  poi := decl_by_lit_name(decls, src, "print_one")
  if poi < 0 { return }
  fmt := arg_expr_at(args_head, 0, a)
  fi := str_lit_info(fmt)
  if fi.is_s == false { return }
  mut ai := 1
  mut i : usize = 0
  while i < fi.sl {
    mut step := false
    if i + 1 < fi.sl {
      c := str_at((src + fi.ss + i), 1)
      c2 := str_at((src + fi.ss + i + 1), 1)
      if (c == "{" and c2 == "{") or (c == "}" and c2 == "}") {
        ## `{{` / `}}` escape — not a hole, consumes no argument.
        i += 2
        step = true
      } else if c == "{" and c2 == "}" {
        argx := arg_expr_at(args_head, ai, a)
        mut ty := variadic_hole_type_span(argx, block_head, decls, src, a)
        if ty.n == 0 {
          vn := var_name_span(argx)
          if vn.n != 0 {
            lt := block_decl_type(block_head, vn.s, vn.n, src, decls, a)
            if lt.n != 0 { ty = CSpan(s = lt.s, n = lt.n) }
          }
        }
        if ty.n != 0 { add_inst(insts, src, usize(poi), ty.s, ty.n, 0, 0, 0, 0) }
        seen := variadic_hole_place_span(argx, COLLECT_FN_BODY, COLLECT_FN_TAIL, penv, decls, src, a, 0)
        if seen.n != 0 { add_inst(insts, src, usize(poi), seen.s, seen.n, 0, 0, 0, 0) }
        ai += 1
        i += 2
        step = true
      }
    }
    if step == false { i = i + 1 }
  }
}
## The struct/enum TYPE span of a comparison operand VAR in the mono PRE-PASS (no frame slots): the
## var's declared type resolved from the enclosing fn body (`COLLECT_BODY`/`block_decl_type`) or its
## params (`penv`), restricted to a MULTI-WORD aggregate (>1 word). 0/0 for a scalar / pointer /
## single-word / unresolvable operand — so the bare-aggregate comparison routing registers a derive
## instance ONLY where the emit site (`agg_value_var_words > 1`) also routes, and `src/`'s pointer
## null-checks + 1-word enum compares register nothing → fixpoint-neutral. Returns the FULL type span
## (not the base name) so a generic instance `Pair(u64,u64)` tags identically to the emit side.
## The instance TAG of an aggregate CONSTRUCTOR EXPRESSION operand (`P(x = …)`, `E.V(…)`,
## `Option.Some(…)`), restricted to a MULTI-WORD aggregate — 0/0 for anything else. Such an operand
## carries its own type NAME and has no slot and no declaring `Assign`, so the `Var` resolution in
## `collect_agg_operand_type` can never see it; recovering it is what keeps this pre-pass in step
## with the emit gate now that `agg_cmp_operand_words` routes the constructor shape too (issue #469).
## Without the registration the emitted `base__derive__eq__<T>` has no body and the program
## LINK-fails. `type_lit_tag` canonicalizes to the paren-free DECL name span — the same tag the emit
## side's `infer_implicit_targ` derives for a literal argument — so the collected instance and the
## emitted label agree.
collect_agg_lit_type := fn(e : ptr(Expr), decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena) -> CSpan {
  sli := struct_lit_info(e)
  if sli.is_s {
    if struct_decl_of(decls, src, sli.ss, sli.sl) < 0 { return CSpan(s = 0, n = 0) }
    if struct_words(decls, src, sli.ss, sli.sl, a) > 1 { return type_lit_tag(decls, src, sli.ss, sli.sl) }
    return CSpan(s = 0, n = 0)
  }
  eli := enum_lit_info(e)
  if eli.is_e {
    if enum_decl_of(decls, src, eli.es, eli.el) < 0 { return CSpan(s = 0, n = 0) }
    if 1 + enum_inst_words(decls, src, eli.es, eli.el, a) > 1 { return type_lit_tag(decls, src, eli.es, eli.el) }
    return CSpan(s = 0, n = 0)
  }
  CSpan(s = 0, n = 0)
}
## True IFF `e` is a `Var` whose declared TYPE this pre-pass cannot resolve AT ALL — neither from the
## enclosing body's declaring `Assign` (`block_decl_type`) nor from the fn's parameters. The emit
## side reads the frame SLOT and so knows strictly more: `y := w.p` (a FIELD right-hand side) types
## `y` as an enum in its slot while `block_decl_type` answers nothing at all. That asymmetry is what
## made `test/issue449_enum_field_eq.al` fail to LINK (`undefined reference to
## base__derive__eq__Pay`) the moment `y == Pay.A` started routing: the emit site called the derive
## and this pass had registered no instance. Distinguishing "unresolvable" from "resolved, and not a
## multi-word aggregate" is what keeps the fallback below from registering a DEAD instance for a
## comparison the emit gate will decline anyway.
collect_operand_type_unknown := fn(e : ptr(Expr), decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena, penv : Option(ptr(mut Param))) -> bool {
  vn := var_name_span(e)
  if vn.n == 0 { return false }
  if stmt_any(COLLECT_BODY) {
    ltp := block_decl_type(COLLECT_BODY, vn.s, vn.n, src, decls, a)
    if ltp.n != 0 { return false }
  }
  pt := param_type_of(vn.s, vn.n, penv, src, a)
  if pt.n != 0 { return false }
  true
}
collect_agg_operand_type := fn(e : ptr(Expr), decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena, penv : Option(ptr(mut Param))) -> CSpan {
  lt := collect_agg_lit_type(e, decls, src, a)
  if lt.n != 0 { return lt }
  if struct_lit_info(e).is_s or enum_lit_info(e).is_e { return CSpan(s = 0, n = 0) }
  mut ts := 0
  mut tl := 0
  ## #1394 — a CALL operand returning a multi-word struct/enum by value is routed by the emit gate
  ## (`agg_cmp_operand_words`) through the same classifier; its declared return is the type, and the
  ## canonicalization below tags it exactly as a local of that type.
  cr := agg_call_ret_span(e, decls, src, a)
  if cr.n != 0 { ts = cr.s; tl = cr.n }
  ## #1396 — an `if`/`match` operand (`agg_branch_operand_span`, the emit gate's own classifier) and a
  ## FIELD operand (its declared field type, the base resolved as a `Var` is below).
  if tl == 0 {
    bs := agg_branch_operand_span(e, decls, src, a)
    if bs.n != 0 { ts = bs.s; tl = bs.n }
  }
  if tl == 0 {
    fs := collect_field_operand_type(e, decls, src, a, penv)
    if fs.n != 0 { ts = fs.s; tl = fs.n }
  }
  vn := var_name_span(e)
  if vn.n == 0 and tl == 0 { return CSpan(s = 0, n = 0) }
  if tl == 0 and stmt_any(COLLECT_BODY) {
    ltp := block_decl_type(COLLECT_BODY, vn.s, vn.n, src, decls, a)
    if ltp.n != 0 { ts = ltp.s; tl = ltp.n }
  }
  if tl == 0 {
    pt := param_type_of(vn.s, vn.n, penv, src, a)
    if pt.n != 0 { ts = pt.s; tl = pt.n }
  }
  if tl == 0 { return CSpan(s = 0, n = 0) }
  bn := base_type_name(src, ts, tl)
  ## CANONICALIZE a NON-generic aggregate to its DECL name span (paren-free). A `p := P(x = 5, …)`
  ## inferred local resolves to the struct-LITERAL name span, whose trailing `(x = 5, …)` `typearg_at`
  ## misreads as type-arguments — so two registrations of the same `P` (from different literals, or
  ## against the transitive nested-field `P`) would NOT dedup and would emit a DUPLICATE `…__eq__P`
  ## label. The decl name span (followed by ` := struct`, no paren) tags identically (`P`) and dedups
  ## cleanly. A GENERIC instance (`Pair(u64, u64)`) keeps its full span so the type-args survive.
  sdi := struct_decl_of(decls, src, bn.s, bn.n)
  if sdi >= 0 {
    if struct_words(decls, src, bn.s, bn.n, a) > 1 {
      sd := deref(lower_ctx::decl_get(decls, usize(sdi)))
      if sd.is_generic { return CSpan(s = ts, n = tl) }
      return CSpan(s = sd.name_start, n = sd.name_len)
    }
    return CSpan(s = 0, n = 0)
  }
  edi := enum_decl_of(decls, src, bn.s, bn.n)
  if edi >= 0 {
    if 1 + enum_inst_words(decls, src, bn.s, bn.n, a) > 1 {
      ed := deref(lower_ctx::decl_get(decls, usize(edi)))
      if ed.is_generic { return CSpan(s = ts, n = tl) }
      return CSpan(s = ed.name_start, n = ed.name_len)
    }
    return CSpan(s = 0, n = 0)
  }
  CSpan(s = 0, n = 0)
}
## #1396 — the STRUCT type span of a field-read BASE in the mono PRE-PASS (no frame slots): a `Var`
## typed from the enclosing body's declaring `Assign` or the fn's params, `deref(p)` / a `ptr(S)` var
## through its pointee, or a nested field `b.f` by recursion. A non-generic struct answers its decl
## name span (so a struct-literal binding's trailing `(f = …)` is never read as type arguments); a
## generic instance keeps its full span so `field_type_span` substitutes its type arguments. 0/0 when
## unresolvable — the caller then registers nothing and the emit gate's same-type proof still holds.
collect_field_base_type := fn(base : ptr(Expr), decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena, penv : Option(ptr(mut Param))) -> CSpan {
  mut ts := 0
  mut tl := 0
  match deref(base) {
    Expr::Field(ib, ifs, ifl) => {
      ibt := collect_field_base_type(ib, decls, src, a, penv)
      if ibt.n != 0 {
        ift := field_type_span(decls, src, ibt.s, ibt.n, ifs, ifl, a)
        ts = ift.s
        tl = ift.n
      }
    }
    Expr::Deref(inner) => {
      ivt := collect_var_decl_type(inner, decls, src, a, penv)
      ts = ivt.s
      tl = ivt.n
    }
    Expr::Var(vs, vl) => {
      vvt := collect_var_decl_type(base, decls, src, a, penv)
      ts = vvt.s
      tl = vvt.n
    }
    Expr::Num | Expr::BoolLit | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit
      | Expr::EnumLit | Expr::AddrOf | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try
      | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef
      | Expr::Bitcast | Expr::Loop => {}
  }
  if tl == 0 { return CSpan(s = 0, n = 0) }
  pp := ptr_pointee_struct_span(src, ts, tl, decls, a)
  if pp.n != 0 { ts = pp.s; tl = pp.n }
  bn := base_type_name(src, ts, tl)
  sdi := struct_decl_of(decls, src, bn.s, bn.n)
  if sdi < 0 { return CSpan(s = 0, n = 0) }
  sd := deref(lower_ctx::decl_get(decls, usize(sdi)))
  if sd.is_generic { return CSpan(s = ts, n = tl) }
  CSpan(s = sd.name_start, n = sd.name_len)
}
## The declared type span of a `Var` in the pre-pass: the enclosing body's declaring `Assign`, else
## the fn's params. 0/0 for anything else.
collect_var_decl_type := fn(e : ptr(Expr), decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena, penv : Option(ptr(mut Param))) -> CSpan {
  vn := var_name_span(e)
  if vn.n == 0 { return CSpan(s = 0, n = 0) }
  if stmt_any(COLLECT_BODY) {
    ltp := block_decl_type(COLLECT_BODY, vn.s, vn.n, src, decls, a)
    if ltp.n != 0 { return CSpan(s = ltp.s, n = ltp.n) }
  }
  param_type_of(vn.s, vn.n, penv, src, a)
}
## #1396 — True IFF `e` is a field read whose BASE type this pre-pass cannot resolve at all.
collect_field_unknown := fn(e : ptr(Expr), decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena, penv : Option(ptr(mut Param))) -> bool {
  match deref(e) {
    Expr::Field(base, fs, fl) => { collect_field_base_type(base, decls, src, a, penv).n == 0 }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call
      | Expr::StructLit | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit
      | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked
      | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => { false }
  }
}
## #1396 — the declared FIELD type span of a field-read operand `b.f` in the pre-pass, else 0/0. The
## emit gate classifies the same operand through `agg_field_operand_span` (frame slots); the
## canonicalization in `collect_agg_operand_type` tags both alike.
collect_field_operand_type := fn(e : ptr(Expr), decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena, penv : Option(ptr(mut Param))) -> CSpan {
  match deref(e) {
    Expr::Field(base, fs, fl) => {
      bt := collect_field_base_type(base, decls, src, a, penv)
      if bt.n == 0 { return CSpan(s = 0, n = 0) }
      field_type_span(decls, src, bt.s, bt.n, fs, fl, a)
    }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call
      | Expr::StructLit | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit
      | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked
      | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => { CSpan(s = 0, n = 0) }
  }
}
## The BASE type name of a call's receiver (arg 0) in the mono PRE-PASS — a Var resolved against the
## enclosing fn body (`COLLECT_BODY`/`block_decl_type`) or its params (`penv`). Mirrors the emit
## side's `base_type_name(expr_type_span(arg0))` so receiver-keyed generic selection picks the SAME
## decl in both passes (else the collected instance and the emitted call disagree on the label). 0/0
## when the receiver isn't a resolvable Var (a type-name arg / literal → no receiver redirection).
## Returns the FULL type span (`Result(u64, u64)`) so both the base name (redirect) and the type-args
## (implicit-tag inference) are recoverable.
pub recv_full_pre := fn(e : ptr(Expr), decls : ptr(rt::Vec), src : ptr(u8), penv : Option(ptr(mut Param)), a : rt::Arena) -> CSpan {
  recv_full_in(e, COLLECT_BODY, penv, decls, src, a)
}
## The EMIT-side counterpart of `recv_full_pre`: a receiver Var's FULL declared type span, resolved
## from the enclosing fn's body (`EMIT_BODY`/`block_decl_type`) or its params (`EMIT_PARAMS`), so the
## emit side recovers the type-args (`Result(u64, u64)`) the slot dropped. 0/0 when unresolvable.
pub recv_full_emit := fn(e : ptr(Expr), decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena) -> CSpan {
  recv_full_in(e, EMIT_BODY, EMIT_PARAMS, decls, src, a)
}
## The ONE receiver lookup behind `recv_full_pre` and `recv_full_emit`: a receiver Var's FULL declared
## type span, from the statement list `head` (`block_decl_type`, a flat scan) or else from `params`.
## A receiver that is itself a call returning an enum (`find(k).unwrap()`) has the type a binding of that call
## would have. 0/0 when unresolvable.
pub recv_full_in := fn(e : ptr(Expr), head : Option(ptr(mut Stmt)), params : Option(ptr(mut Param)), decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena) -> CSpan {
  vn := var_name_span(e)
  if vn.n == 0 { return call_rhs_concrete_enum_span(e, decls, src, a) }
  mut ts := 0
  mut tl := 0
  if stmt_any(head) {
    ltp := block_decl_type(head, vn.s, vn.n, src, decls, a)
    if ltp.n != 0 { ts = ltp.s; tl = ltp.n }
  }
  if tl == 0 and param_any(params) {
    pt := param_type_of(vn.s, vn.n, params, src, a)
    if pt.n != 0 { ts = pt.s; tl = pt.n }
  }
  if tl == 0 { return CSpan(s = 0, n = 0) }
  CSpan(s = ts, n = tl)
}
pub collect_insts_expr := fn(e : ptr(Expr), in out insts : IVec, decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena, penv : Option(ptr(mut Param))) {
  match deref(e) {
    Expr::Num(v, s, n) => {}
    Expr::Var(s, n) => {}
    Expr::Bin(op, l, r) => {
      collect_insts_expr(l, insts, decls, src, a, penv)
      collect_insts_expr(r, insts, decls, src, a, penv)
      ## A bare aggregate comparison (`==`/`!=`/`<`/`>`/`<=`/`>=`) lowers to a `base::derive::eq`/`lt`
      ## CALL (see the emit-site routing in `emit_gas`'s Bin case) — register the SAME monomorphized
      ## instance here so the mono pass emits it (and, via the transitive worklist, its nested field
      ## derives). `==`/`!=` → `eq`; the four ordering ops → `lt`. Both operands must resolve to the
      ## SAME multi-word aggregate type (mirrors the emit gate); `src/` has none → registers nothing.
      if op == 20 or op == 24 or op == 25 or op == 26 or op == 27 or op == 28 {
        mut lty := collect_agg_operand_type(l, decls, src, a, penv)
        mut rty := collect_agg_operand_type(r, decls, src, a, penv)
        ## Issue #469 — one operand is a CONSTRUCTOR literal (so its type is known exactly) and the
        ## other is a `Var` this pass cannot type at all, but the EMIT side can, because it reads the
        ## frame slot. The emit gate proves both operands name the SAME struct/enum type before it
        ## routes, so the literal's tag IS the other operand's type and the instance belongs here.
        ## Gated on `collect_operand_type_unknown`, so a `Var` that resolves to something which is
        ## NOT a multi-word aggregate registers nothing — the emit gate declines for it and a dead
        ## instance would be an unreferenced body in every such program.
        if lty.n == 0 and rty.n != 0 and collect_agg_lit_type(r, decls, src, a).n != 0 and collect_operand_type_unknown(l, decls, src, a, penv) { lty = rty }
        if rty.n == 0 and lty.n != 0 and collect_agg_lit_type(l, decls, src, a).n != 0 and collect_operand_type_unknown(r, decls, src, a, penv) { rty = lty }
        ## #1396 — the same asymmetry for a FIELD operand whose base this pass cannot type (`g.e` with
        ## `g := w.h`): the emit side reads the base's slot, proves the two operands name one type, and
        ## routes, so the other operand's resolved type is the instance.
        if lty.n == 0 and rty.n != 0 and collect_field_unknown(l, decls, src, a, penv) { lty = rty }
        if rty.n == 0 and lty.n != 0 and collect_field_unknown(r, decls, src, a, penv) { rty = lty }
        ## Skip a type that has a user / `@inline` / GENERIC comparison OPERATOR for this glyph
        ## (`operator_decl_idx >= 0` — e.g. the prelude `u128 ≡ uint(128)` OP-1 operators; it
        ## alias-resolves `u128`→`uint(128)`): the EMIT site routes such a compare through that operator
        ## and never reaches the derive fallthrough, so registering a derive instance here would emit a
        ## DEAD (and duplicate-label) `…__lt__<T>`. Mirrors the emit-side operator-routing precedence.
        ## Skip a `Slice(T)` operand: the EMIT site compares a slice view by CONTENT
        ## (`emit_slice_word_eq_core`) and never reaches the derive fallthrough, so a derive instance
        ## registered here is DEAD — and one that does not even ASSEMBLE, because derive's struct arm
        ## recurses on `Slice(T)`'s field type `ptr(T)` with `T` unsubstituted and emits the label
        ## `base__derive__eq__ptr(T)` (`as`: `junk (T) after expression`). That dead instance is why a
        ## program merely comparing two `Slice(T)` PARAMS failed to BUILD. Mirrors the operator-routing
        ## precedence skip on the same line.
        if lty.n != 0 and rty.n != 0 and collect_ty_is_slice(src, lty.s, lty.n) == false and operator_decl_idx(decls, src, i64(op), lty.s, lty.n, a) < 0 {
          ## `Option` of `o1 == Option.Some(1)` is recorded with its argument, as the emitter names it. The
          ## emitter refuses a comparison whose type argument is not read, so that one records nothing.
          gi := derive_cmp_decl(decls, src, not (op == 20 or op == 28))
          full := if gi >= 0 { collect_enum_type(usize(gi), lty, l, r, decls, src, a, insts.arena) } else { lty }
          pp := lower::static_type::ctor_payloads(l, r, decls, src, a)
          if pp.ok and lower::static_type::enum_type_open(full, decls, src) {
            ## two constructors with a wide payload are compared by it (`emit_ctor_payload_cmp`)
            ph := mk_expr(deref(insts.arena), Expr.Bin(op, pp.l, pp.r))
            collect_insts_expr(node_ptr(Expr, deref(insts.arena), ph), insts, decls, src, a, penv)
            ## a payload of the enclosing instance's own type (`Option.Some(v)`, `v : T`)
            pv := lower::static_type::value_type(pp.l, decls, src, a)
            pt := collect_resolve(src, pv.s, pv.n)
            if gi >= 0 and pt.n != 0 and is_derive_agg(pt, decls, src) { add_inst(insts, src, usize(gi), pt.s, pt.n, 0, 0, 0, 0) }
          }
          if gi >= 0 and not lower::static_type::enum_type_open(full, decls, src) { add_inst(insts, src, usize(gi), full.s, full.n, 0, 0, 0, 0) }
        }
      }
    }
    Expr::If(c, t, f) => {
      collect_insts_expr(c, insts, decls, src, a, penv)
      collect_insts_expr(t, insts, decls, src, a, penv)
      collect_insts_expr(f, insts, decls, src, a, penv)
    }
    Expr::Match(scrut, head) => {
      collect_insts_expr(scrut, insts, decls, src, a, penv)
      mut arm : Option(ptr(mut Arm)) = head
      loop {
        match arm {
          Some(armq) => {
            am := deref(arm_p(armq))
            mut fr := TmplArm(arm = armq, up = COLLECT_TMPL)
            if am.wild == 2 or am.wild == 3 { COLLECT_TMPL = Option(ptr(TmplArm)).Some(ptr(fr)) }
            collect_insts_expr(am.body, insts, decls, src, a, penv)
            collect_insts_stmts(am.body_stmts, insts, decls, src, a, penv)
            COLLECT_TMPL = fr.up
            arm = am.next
          }
          None => { break }
        }
      }
    }
    Expr::Call(cs, cl, nargs, args_head) => {
      ## a generic call → record (generic-fn, type-arg) before recursing into its value args.
      ## The module pair is the COLLECTING declaration's own module, so a BARE call ranks by the §3
      ## ancestor chain here exactly as it does at emit (see `COLLECT_MOD_S`).
      mut gi := generic_decl_of(decls, src, cs, cl, COLLECT_MOD_S, COLLECT_MOD_L, nargs, args_head, a)
      ## RECEIVER-KEYED SELECTION (mirror the emit side): pick the same-name generic whose `self`
      ## matches arg 0's type, so the collected instance matches the emitted call's label.
      mut rcv_full_pp := CSpan(s = 0, n = 0)
      if gi >= 0 and nargs >= 1 {
        rcv_full_pp = recv_full_pre(arg_expr_at(args_head, 0, a), decls, src, penv, a)
        if rcv_full_pp.n != 0 {
          rcb := base_type_name(src, rcv_full_pp.s, rcv_full_pp.n)
          gi = recv_redirect_generic(decls, src, gi, nargs, rcb.s, rcb.n, a)
        } else { gi = recv_read_redirect(decls, src, gi, cs, cl, nargs, args_head, penv, a) }
      }
      ## GENERIC OVERLOAD SET (#472) — MIRROR the emit side exactly, so the instance this pre-pass
      ## records is the one the emitted call names. The receiver redirect above reads arg 0, which
      ## for an EXPLICIT generic call is a TYPE argument; redo the selection from the FIRST VALUE
      ## argument. Gated on the set count, so every other collected instance is unchanged.
      if gi >= 0 {
        gv_i := generic_value_arg_idx(args_head, decls, src, a)
        if gv_i < nargs {
          gv_e := arg_expr_at(args_head, gv_i, a)
          mut gv_ty := recv_full_pre(gv_e, decls, src, penv, a)
          if gv_ty.n == 0 { gv_ty = ctor_type_span(gv_e) }
          if gv_ty.n != 0 {
            gv_bt := base_type_name(src, gv_ty.s, gv_ty.n)
            gi = generic_sig_redirect(decls, src, gi, nargs, gv_i, gv_bt.s, gv_bt.n, a)
          }
        }
      }
      ## a CONCRETE overload matching by arity+first-arg type is NOT a generic instantiation.
      if gi >= 0 {
        gat := arg_type_name_pre(args_head, penv, src, a)
        if nongen_type_match(decls, src, cs, cl, nargs, gat.s, gat.n, a) { gi = 0 - 1 }
      }
      if gi >= 0 {
        ntpc := tparam_count(decls, gi, src, a)
        mut ta := type_arg_full_at(args_head, tparam_idx(decls, gi, src, a), decls, src, a)
        if is_fn_name(decls, src, ta.s, ta.n) { ta = CSpan(s = 0, n = 0) }
        ## a TUPLE type-arg `(T0, T1, …)` — recover its `(…)` source span (mono keys on it).
        if ta.n == 0 {
          tt := tuple_typearg_span(arg_expr_at(args_head, tparam_idx(decls, gi, src, a), a), src, a)
          if tt.n != 0 { ta = tt }
        }
        mut ta2 := CSpan(s = 0, n = 0)
        if ntpc >= 2 { ta2 = type_arg_full_at(args_head, tparam_idx2(decls, gi, src, a), decls, src, a) ; if is_fn_name(decls, src, ta2.s, ta2.n) { ta2 = CSpan(s = 0, n = 0) } }
        mut ta3 := CSpan(s = 0, n = 0)
        if ntpc >= 3 { ta3 = type_arg_full_at(args_head, tparam_idx3(decls, gi, src, a), decls, src, a) ; if is_fn_name(decls, src, ta3.s, ta3.n) { ta3 = CSpan(s = 0, n = 0) } }
        ## IMPLICIT type-arg (`hash(key)` — T omitted): the call passes only value args. Infer T from
        ## the value arg's declared type in the enclosing params; the worklist substitutes K→concrete.
        gdc : Decl = deref(lower_ctx::decl_at(Decl, rt::vec_get(deref(decls), usize(gi))))
        mut it_known := false
        if ntpc == 1 and gdc.arity != 0 and nargs == gdc.arity - ntpc {
          it := infer_implicit_pre(gi, args_head, penv, decls, src, a)
          if it.n != 0 { ta = it; it_known = true }
          else if takes_bare_tparam(gdc, src) {
            ## The emitter names this call's instance after the argument's type or refuses the call, never
            ## after the value's name, so an instance tagged `w` for `k(w)` is one nothing calls.
            ta = bare_value_targ(gdc, args_head, decls, src, a)
            it_known = ta.n != 0
          }
          ## `Option` of `k(Option.Some(1))` is recorded with its argument, as the emitter names it
          if it_known and takes_bare_tparam(gdc, src) {
            e0 := arg_expr_at(args_head, 0, a)
            e1 := if nargs > 1 { arg_expr_at(args_head, 1, a) } else { e0 }
            ta = collect_enum_type(usize(gi), ta, e0, e1, decls, src, a, insts.arena)
          }
        }
        ## IMPLICIT UFCS on a 2-or-3-type-param method — MIRROR the emit side exactly so the collected
        ## instance's label matches the emitted call. `r.unwrap()`/`r.ok()`/`r.unwrap_or(d)` take BOTH
        ## type-args from the receiver's concrete type; `o.map(f)`/`r.map(f)`/`r.and_then(f)`/`r.map_err(g)`
        ## take all-but-one from the receiver and the LAST (the mapper's return type-param `U`/`F`) from
        ## the fn ARGUMENT's declared return (`infer_map_targ3`). Gated to the implicit shape.
        if (ntpc == 2 or ntpc == 3) and gdc.arity != 0 and nargs == gdc.arity - ntpc and rcv_full_pp.n != 0 {
          rbp := base_type_name(src, rcv_full_pp.s, rcv_full_pp.n)
          d0 := implicit_targ_from_recv(decls, src, gi, rcv_full_pp.s, rcv_full_pp.n, 0, a)
          d1 := implicit_targ_from_recv(decls, src, gi, rcv_full_pp.s, rcv_full_pp.n, 1, a)
          d2 := implicit_targ_from_recv(decls, src, gi, rcv_full_pp.s, rcv_full_pp.n, 2, a)
          fu := infer_map_targ3(decls, src, args_head, nargs, rbp.s, rbp.n, a)
          mut e0 := d0
          mut e1 := d1
          mut e2 := d2
          if e0.n == 0 { e0 = fu }
          if e1.n == 0 { e1 = fu }
          if e2.n == 0 { e2 = fu }
          if ntpc == 2 and e0.n != 0 and e1.n != 0 {
            ta = e0
            ta2 = e1
          }
          if ntpc == 3 and e0.n != 0 and e1.n != 0 and e2.n != 0 {
            ta = e0
            ta2 = e1
            ta3 = e2
          }
        }
        ## A call in a comptime loop's body, or on the payload of a comptime variant arm, whose type
        ## argument is not known here records nothing: the instance would be tagged with a value's name.
        ## Nor does any call that omits its type argument and gives none to read (`eq(o.i, o.i)`): the emitter
        ## names the instance after the type it reads there, so an instance without a type is one nothing
        ## calls. A WRITTEN argument without a text (`k(((u64, u64), u64))`) is recorded: that instance is
        ## where the refusal is given.
        inferred := gdc.arity != 0 and nargs + ntpc == gdc.arity
        unknown := ta.n == 0 or (inferred and ntpc == 1 and not it_known)
        dead := inferred and ta.n == 0
        if not dead and not (unknown and (COLLECT_LOOPS or tmpl_payload_name(src, ta.s, ta.n))) { add_inst(insts, src, usize(gi), ta.s, ta.n, ta2.s, ta2.n, ta3.s, ta3.n) }
      }
      mut g : Option(ptr(mut Arg)) = args_head
      loop {
        match g {
          Some(gq) => {
            ga := deref(arg_p(gq))
            collect_insts_expr(ga.e, insts, decls, src, a, penv)
            g = ga.next
          }
          None => { break }
        }
      }
    }
    Expr::StructLit(cs, cl, nf, fhead) => {
      mut g : Option(ptr(mut Arg)) = fhead
      loop {
        match g {
          Some(gq) => {
            ga := deref(arg_p(gq))
            collect_insts_expr(ga.e, insts, decls, src, a, penv)
            g = ga.next
          }
          None => { break }
        }
      }
    }
    Expr::Field(base, fs, fl) => { collect_insts_expr(base, insts, decls, src, a, penv) }
    Expr::EnumLit(es, el, vs, vl, np, phead) => {
      mut g : Option(ptr(mut Arg)) = phead
      loop {
        match g {
          Some(gq) => {
            ga := deref(arg_p(gq))
            collect_insts_expr(ga.e, insts, decls, src, a, penv)
            g = ga.next
          }
          None => { break }
        }
      }
    }
    Expr::AddrOf(p) => { collect_insts_expr(p, insts, decls, src, a, penv) }
    Expr::Deref(p) => { collect_insts_expr(p, insts, decls, src, a, penv) }
    Expr::ArrayLit(nel, ehead) => {
      mut g : Option(ptr(mut Arg)) = ehead
      loop {
        match g {
          Some(gq) => {
            ga := deref(arg_p(gq))
            collect_insts_expr(ga.e, insts, decls, src, a, penv)
            g = ga.next
          }
          None => { break }
        }
      }
    }
    Expr::Index(base, idx) => {
      collect_insts_expr(base, insts, decls, src, a, penv)
      collect_insts_expr(idx, insts, decls, src, a, penv)
    }
    Expr::Try(inner) => { collect_insts_expr(inner, insts, decls, src, a, penv) }
    Expr::Unchecked(inner) => { collect_insts_expr(inner, insts, decls, src, a, penv) }
    Expr::Bitcast(inner, _bcs, _bcl) => { collect_insts_expr(inner, insts, decls, src, a, penv) }
    Expr::Slice(base, lo, hi) => {
      collect_insts_expr(base, insts, decls, src, a, penv)
      collect_insts_expr(lo, insts, decls, src, a, penv)
      collect_insts_expr(hi, insts, decls, src, a, penv)
    }
    Expr::StrLit(ss, sl, lbl, _ps, _pn) => {}
    ## A value loop's body is reached from here alone: no statement list holds it (#2193).
    Expr::Loop(body) => { collect_insts_stmts(body, insts, decls, src, a, penv) }
    ## The five `Expr` variants this collector visits NOTHING for, spelled out instead of left off the
    ## match (#544 stage 1 / #557): `BoolLit`, `FloatLit`, `CompField` and `FnRef` are leaves with no
    ## sub-expression to walk. `Lambda` is the one that is NOT self-evidently empty — the driver's FN-6 lifting rewrites
    ## every `Expr::Lambda` to an `Expr::FnRef` plus a synthetic top-level Decl before this pass runs,
    ## so no `Lambda` node survives to be walked here; if that ever stops holding, a generic instance
    ## used only inside a lambda body would go unregistered. This walk is a COLLECTOR, not an emitter:
    ## a missed variant registers no instance rather than writing a wrong value, and unlike
    ## `lower::rodata`'s sibling group arm (#668) none of these five is known to lose anything. Until
    ## #655 this whole module was skipped by `check`, so the non-exhaustiveness was invisible.
    Expr::BoolLit | Expr::FloatLit | Expr::CompField | Expr::Lambda | Expr::FnRef => {}
  }
}

## The comptime variant arms `T.(v)(p)` (a `comptime for` template, or an arm under one) the walk is
## inside of, innermost first. The payload type of `p` differs per variant, so no type is known here for a
## call on it; `collect_program_into` instantiates an enclosing generic once per payload type.
TmplArm := struct { arm : ptr(mut Arm), up : Option(ptr(TmplArm)) }
mut COLLECT_TMPL : Option(ptr(TmplArm)) = Option.None
## Is `[s, s+n)` the name an enclosing comptime variant arm binds its payload to?
tmpl_payload_name := fn(src : ptr(u8), s : usize, n : usize) -> bool {
  mut c : Option(ptr(TmplArm)) = COLLECT_TMPL
  loop {
    match c {
      Some(q) => {
        fr := deref(q)
        am := deref(arm_p(fr.arm))
        mut b : Option(ptr(mut Bind)) = am.binds_head
        loop {
          match b {
            Some(bq) => {
              if lower_ctx::streq(src, ast::bnd_ns(bq), ast::bnd_nl(bq), s, n) { return true }
              b = ast::bnd_next(bq)
            }
            None => { break }
          }
        }
        c = fr.up
      }
      None => { break }
    }
  }
  false
}

## Does the generic `d` take its type parameter as the type of a value parameter (`v : T`), and nowhere
## inside another type (`o : Option(T)`, `a : [T; 4]`)?
pub takes_bare_tparam := fn(d : Decl, src : ptr(u8)) -> bool {
  tp := tparam_name_of(d, src)
  mut bare := false
  mut c := d.params_head
  loop {
    match c {
      Some(q) => {
        pm := deref(ast::param_p(q))
        if param_type_has_tparam(src, pm.ts, pm.tl, tp.s, tp.n) { return false }
        if lower_ctx::streq(src, pm.ts, pm.tl, tp.s, tp.n) {
          if ast::param_is_array(pm) { return false }
          bare = true
        }
        c = pm.next
      }
      None => { break }
    }
  }
  bare
}
## The name of the (last) type parameter of `d`, as `infer_implicit_pre` takes it.
tparam_name_of := fn(d : Decl, src : ptr(u8)) -> CSpan {
  mut r := CSpan(s = 0, n = 0)
  mut c := d.params_head
  loop {
    match c {
      Some(q) => {
        pm := deref(ast::param_p(q))
        if str_at((src + pm.ts), pm.tl) == "type" { r = CSpan(s = pm.ns, n = pm.nl) }
        c = pm.next
      }
      None => { break }
    }
  }
  r
}
## The static type of the first argument of `d`'s bare `v : T` parameters that has one, else empty.
bare_value_targ := fn(d : Decl, args_head : Option(ptr(mut Arg)), decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena) -> CSpan {
  tp := tparam_name_of(d, src)
  mut j : usize = 0
  mut c := d.params_head
  loop {
    match c {
      Some(q) => {
        pm := deref(ast::param_p(q))
        if str_at((src + pm.ts), pm.tl) != "type" {
          if lower_ctx::streq(src, pm.ts, pm.tl, tp.s, tp.n) {
            v := lower::static_type::value_type(arg_expr_at(args_head, j, a), decls, src, a)
            t := lower_ctx::ct_type_text(src, v.s, v.n)
            ## `w : f.type` outside its loop's walk names no type yet
            if t.n != 0 and not (t.n > 5 and str_at((src + t.s + t.n - 5), 5) == ".type") { return t }
          }
          j += 1
        }
        c = pm.next
      }
      None => { break }
    }
  }
  CSpan(s = 0, n = 0)
}
## The bare generic enum type `t` of the arguments `e0` and `e1` of the generic `gi`, as `infer_implicit_targ`
## completes it for the call.
collect_enum_type := fn(gi : usize, t : CSpan, e0 : ptr(Expr), e1 : ptr(Expr), decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena, synth : ptr(mut rt::Arena)) -> CSpan {
  d := deref(lower_ctx::decl_get(decls, gi))
  if not is_word_derive(d, src) { return lower::static_type::enum_type_full(t, e0, e1, decls, src, a, synth) }
  c : lower::static_type::EnumType = lower::static_type::derive_enum_type(t, e0, e1, derive_hashes(d, src), COLLECT_TP, decls, src, a, synth)
  lower::static_type::enum_type_span(t, c)
}
## Is `t` a struct or an enum type, spelled in full, which `==` compares through `base::derive::eq`?
is_derive_agg := fn(t : CSpan, decls : ptr(rt::Vec), src : ptr(u8)) -> bool {
  hd := base_type_name(src, t.s, t.n)
  if struct_decl_of(decls, src, hd.s, hd.n) < 0 and enum_decl_of(decls, src, hd.s, hd.n) < 0 { return false }
  not lower::static_type::enum_type_open(t, decls, src)
}
## `X` of the `typeinfo(X)` a collected loop or match reads, in the instance whose body is walked: a type
## parameter is that instance's argument (`COLLECT_TP`), any other spelling itself.
collect_resolve := fn(src : ptr(u8), s : usize, n : usize) -> CSpan {
  match COLLECT_TP {
    Some(tp) => { return guard_resolve_tp(tp, src, s, n) }
    None => { return CSpan(s = s, n = n) }
  }
}
## The body of `comptime for f in typeinfo(X).<members>`, walked once per member with `f` bound to it, as
## every emitter unrolls it: a call to ANOTHER generic at `f.type` needs one instance per member type
## (#2372). An array's elements share one type, so one walk covers them all.
collect_comp_for := fn(vs : usize, vl : usize, variants : bool, body : Option(ptr(mut Stmt)), in out insts : IVec, decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena, penv : Option(ptr(mut Param))) {
  ia := lower_layout::compfor_iter_arg(src, vs, vl)
  tx := lower_ctx::ct_type_text(src, ia.s, ia.n)
  t := collect_resolve(src, tx.s, tx.n)
  mut m := CtMember(vs = vs, vl = vl, named = false, ns = 0, nl = 0, k = 0, ts = 0, tl = 0, cs = t.s, cl = t.n, up = ct_members_top())
  while ct_reflect::ct_member_load(m, decls, src, variants, a) {
    ct_members_set(Option(ptr(CtMember)).Some(ptr(m)))
    collect_insts_stmts(body, insts, decls, src, a, penv)
    m.k += 1
    if str_at((src + t.s), 1) == "[" { break }
  }
  ct_members_set(m.up)
}
## Inside a member's walk a `comptime match` has one arm for that member, and only that arm is emitted: walk
## it with its bindings and answer true. False when this is no such walk or the case is not known; the
## caller then walks every arm.
collect_picked_arm := fn(scrut : ptr(Expr), arms : Option(ptr(mut Arm)), in out insts : IVec, decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena, penv : Option(ptr(mut Param))) -> bool {
  if not COLLECT_LOOPS { return false }
  tx := ct_reflect::ct_typeinfo_text(scrut, decls, src, a)
  t := collect_resolve(src, tx.s, tx.n)
  c := ct_reflect::ct_case(scrut, t.s, t.n, decls, src, a)
  p := ct_reflect::ct_pick(c, arms, src)
  match p {
    CtPick::Take(q) => {
      am := deref(arm_p(q))
      mut f := CtBound(ns = 0, nl = 0, sort = CtBindSort.BTy, ts = 0, tl = 0, up = ct_bound_top())
      if ct_reflect::ct_arm_bound(f, c, q, decls, src) { ct_bound_set(Option(ptr(CtBound)).Some(ptr(f))) }
      collect_insts_stmts(am.body_stmts, insts, decls, src, a, penv)
      ct_bound_set(f.up)
      return true
    }
    CtPick::NoArm => { return true }
    CtPick::Unknown => { return false }
  }
}

## Walk a body statement list, recording every generic-fn call's instantiation (recursing
## into nested branch/arm/loop statement lists). Mirrors `emit_rodata_stmts`.
pub collect_insts_stmts := fn(head : Option(ptr(mut Stmt)), in out insts : IVec, decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena, penv : Option(ptr(mut Param))) {
  mut s : Option(ptr(mut Stmt)) = head
  loop {
    match s {
      Some(sq) => {
        st := deref(stmt_p(Stmt, sq))
        match st {
          Stmt::Assign(ns, nl, v, nx) => { collect_insts_expr(v, insts, decls, src, a, penv); s = nx }
          Stmt::While(c, b, nx) => {
            collect_insts_expr(c, insts, decls, src, a, penv)
            collect_insts_stmts(b, insts, decls, src, a, penv)
            s = nx
          }
          Stmt::Loop(b, nx) => {
            collect_insts_stmts(b, insts, decls, src, a, penv)
            s = nx
          }
          Stmt::Unchecked(b, nx) => {
            collect_insts_stmts(b, insts, decls, src, a, penv)
            s = nx
          }
          Stmt::AllocWith(ae, b, nx) => {
            ## Descend into the `alloc::with(A) { … }` body with COLLECT_BODY pointing at THAT body, so an
            ## implicit generic call inside it (`v.push(i)`, `v`/`i` declared as flat siblings of the enclosing
            ## unchecked/while) can resolve its type argument from those locals via `block_decl_type` (which is a
            ## FLAT scan of COLLECT_BODY). The fn-level COLLECT_BODY doesn't see them (they're nested). Restore
            ## after so siblings of the AllocWith keep the fn scope. src has no `alloc::with` → dormant → neutral.
            ## The allocator expression is evaluated outside the body, so it is collected first.
            collect_insts_expr(ae, insts, decls, src, a, penv)
            saved_cb := COLLECT_BODY
            COLLECT_BODY = b
            collect_insts_stmts(b, insts, decls, src, a, penv)
            COLLECT_BODY = saved_cb
            s = nx
          }
          Stmt::Break(bv, _bd, nx) => { if ir::expr_present(bv) { collect_insts_expr(bv, insts, decls, src, a, penv) } ; s = nx }
          Stmt::Continue(_cd, nx) => { s = nx }
          Stmt::ExprStmt(e, nx) => {
            collect_variadic_print_call(e, head, insts, decls, src, a, penv)
            collect_insts_expr(e, insts, decls, src, a, penv)
            s = nx
          }
          Stmt::FieldAssign(bns, bnl, fns, fnl, fv, nx) => { collect_insts_expr(fv, insts, decls, src, a, penv); s = nx }
          Stmt::FieldPathAssign(pl, fpv, nx) => {
            collect_insts_expr(pl, insts, decls, src, a, penv)
            collect_insts_expr(fpv, insts, decls, src, a, penv)
            s = nx
          }
          Stmt::Return(rv, nx) => { collect_insts_expr(rv, insts, decls, src, a, penv); s = nx }
          Stmt::If(c, th, el, nx) => {
            collect_insts_expr(c, insts, decls, src, a, penv)
            collect_insts_stmts(th, insts, decls, src, a, penv)
            collect_insts_stmts(el, insts, decls, src, a, penv)
            s = nx
          }
          Stmt::Match(sc, ah, nx) => {
            collect_insts_expr(sc, insts, decls, src, a, penv)
            mut arm : Option(ptr(mut Arm)) = ah
            loop {
              match arm {
                Some(armq) => {
                  am := deref(arm_p(armq))
                  mut fr := TmplArm(arm = armq, up = COLLECT_TMPL)
                  if am.wild == 2 or am.wild == 3 { COLLECT_TMPL = Option(ptr(TmplArm)).Some(ptr(fr)) }
                  collect_insts_stmts(am.body_stmts, insts, decls, src, a, penv)
                  COLLECT_TMPL = fr.up
                  arm = am.next
                }
                None => { break }
              }
            }
            s = nx
          }
          Stmt::For(fns, fnl, flo, fhi, fb, nx) => {
            collect_insts_expr(flo, insts, decls, src, a, penv)
            if unchecked bitcast(usize, fhi) != 0 { collect_insts_expr(fhi, insts, decls, src, a, penv) }   ## fhi==0 = for-over-iterable
            collect_insts_stmts(fb, insts, decls, src, a, penv)
            s = nx
          }
          Stmt::CompIf(ccond, cthen, celse, nx) => {
            collect_insts_stmts(cthen, insts, decls, src, a, penv)
            collect_insts_stmts(celse, insts, decls, src, a, penv)
            s = nx
          }
          ## A comptime loop's body is collected in its own walk (`COLLECT_LOOPS`), once per member with
          ## the loop variable bound: `f.type` has no type before that, and an instance of it would be bogus.
          Stmt::CompFor(cvs, cvl, civ, cb, nx) => {
            if COLLECT_LOOPS { collect_comp_for(cvs, cvl, civ == 1, cb, insts, decls, src, a, penv) } else { COLLECT_SAW_LOOP = true }
            s = nx
          }
          ## The counter of a range loop has no value here, so its body is walked once, and a call whose type
          ## argument hangs on the counter records nothing (`COLLECT_LOOPS` in the `Call` arm above).
          Stmt::CompForRange(crvs, crvl, crlo, crhi, crb, nx) => {
            if COLLECT_LOOPS { collect_insts_stmts(crb, insts, decls, src, a, penv) } else { COLLECT_SAW_LOOP = true }
            s = nx
          }
          Stmt::CompMatch(cmsc, cmah, nx) => {
            mut car : Option(ptr(mut Arm)) = cmah
            if collect_picked_arm(cmsc, cmah, insts, decls, src, a, penv) { car = Option.None }
            loop { match car { Some(carq) => { cam := deref(arm_p(carq)); collect_insts_stmts(cam.body_stmts, insts, decls, src, a, penv); car = cam.next }; None => { break } } }
            s = nx
          }
          Stmt::DerefAssign(ptr, val, nx) => {
            collect_insts_expr(ptr, insts, decls, src, a, penv)
            collect_insts_expr(val, insts, decls, src, a, penv)
            s = nx
          }
          Stmt::IndexAssign(ib, ii, iv, nx) => {
            collect_insts_expr(ib, insts, decls, src, a, penv)
            collect_insts_expr(ii, insts, decls, src, a, penv)
            collect_insts_expr(iv, insts, decls, src, a, penv)
            s = nx
          }
          Stmt::IndexFieldAssign(fia, fii, ifs, ifl, fiv, nx) => {
            collect_insts_expr(fia, insts, decls, src, a, penv)
            collect_insts_expr(fii, insts, decls, src, a, penv)
            collect_insts_expr(fiv, insts, decls, src, a, penv)
            s = nx
          }
        }
      }
      None => { break }
    }
  }
}

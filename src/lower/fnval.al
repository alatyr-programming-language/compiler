## selfhost::lower::fnval — FN-6: calls through a function VALUE. The fn-type SOURCE re-scanner, the
## indirect-call return class (enum / struct / sret), the `fn`-typed struct field call, the expression-
## callee (`fs[i](x)`) resolver, and the float ARGUMENT masks all three of them need.
##
## MOD-12: `src/lower.al` supplies module `lower`'s own items and `src/lower/` supplies its children;
## the two halves are ONE module scope (Modules §1), so `driver`'s `lower::` call sites are untouched
## and this file is a DESCENDANT of `lower`. That is what lets every UNQUALIFIED name it does not
## import — `streq`, `decl_get`, `decl_at`, `slot_of`, and the two emit-context globals `EMIT_BODY` /
## `EMIT_PARAMS` — bind `lower.al`'s OWN copy through the ancestor chain (Modules §3, privacy flows
## DOWN) rather than an unrelated module's same-named private duplicate.
##
## State: the seven `FNVR_*` memo globals move HERE with the band, because nothing outside it ever
## named them — that is the whole test for whether a global travels with its subsystem or stays in the
## parent. `EMIT_BODY`/`EMIT_PARAMS` stay in `src/lower.al`: `emit_fn` writes them and several of the
## parent's own scans read them, and §3 is one-way (a descendant may name an ancestor's private items,
## never the reverse).
##
## The seventeen externally-called entry points are re-imported into `lower.al` by BARE NAME
## (`(ind_call_ret_span, …) := fnval`), which leaves every call site unchanged and keeps the boundary
## `@inline`-transparent — a qualified `fnval::f(x)` site does NOT expand an `@inline` callee.
##
## NOTE the import ORDER: a BARE module alias (`strbuf := rt`) followed by a listed projection is a
## parse error in the self-host parser unless a QUALIFIED alias (`x := m::y`) separates them — the
## same order `src/lower.al`'s own prologue uses. Keep it.
strbuf := rt
param_p := ast::param_p
param_same := ast::param_same
stmt_p := ast::stmt_p
stmt_same := ast::stmt_same
stmt_any := ast::stmt_any
stmt_next := ast::stmt_next
local_type_span := ast::local_type_span
(Arg, Expr, Param, Stmt) := ast
(push_str, push_int) := strbuf
(CSpan, IndSig, LCtx, ViewParam, arg_expr_at, var_name_span) := lower_ctx
(enum_decl_of, struct_decl_of, struct_words) := lower_layout

## ── FN-6 — the FLOAT RETURN CLASS of an INDIRECT call (through a function VALUE) ─────────────────
## The parser records only the bare `fn` TOKEN span for a fn-value type (`f : fn(f64) -> f64` → type
## text "fn"; the signature is deliberately discarded — see the fn-type parameter arm in `parser.al`),
## so every `call *%rax` site lowered its result with an UNCONDITIONAL `pushq %rax`, i.e. with NO
## return class at all. For an `f64`-returning fn value the SysV result lives in %xmm0, so the value
## stack captured whatever happened to sit in %rax — a SILENT 0 wherever the consumer was not itself a
## float op (`u64(h(10.5))` → 0, while `s + h(10.5)` was accidentally right because %xmm0 still held
## the result). The class is recovered here by SOURCE-SCANNING the fn type from the `fn` keyword the
## parser DID record (the established "re-read what the AST node dropped" idiom, as `local_type_span`
## does), or — when the value is bound straight to a named fn / a lifted lambda — from that callee's
## own `Decl`. Nothing in `src/` calls through a fn value, so every gate below is dormant for the
## self-host build and the emitted GAS is byte-identical (the TOOL-1 fixpoint holds).

## Skip spaces/newlines/tabs from `p0`, bounded by `lim`.
pub fnty_skip_ws := fn(src : ptr(u8), p0 : usize, lim : usize) -> usize {
  mut p := p0
  mut done := false
  while p < lim and done == false {
    c := str_at((src + p), 1)
    if c == " " or c == "\n" or c == "\t" or c == "\r" { p = p + 1 } else { done = true }
  }
  p
}

## The offset just PAST the balanced parameter list `(…)` of the fn-value type whose `fn` keyword sits
## at `p0` — the anchor for the `-> R` tail. 0 when the text at `p0` is not a `fn (…)` type.
fnty_params_end := fn(src : ptr(u8), p0 : usize) -> usize {
  if str_at((src + p0), 2) != "fn" { return 0 }
  fnty_paren_end(src, fnty_skip_ws(src, p0 + 2, p0 + 4096))
}

## The offset just PAST the `)` that closes the `(` at `p0`; 0 when no `(` sits there.
fnty_paren_end := fn(src : ptr(u8), p0 : usize) -> usize {
  lim := p0 + 4096
  if str_at((src + p0), 1) != "(" { return 0 }
  mut p := p0
  mut d := 0
  mut r : usize = 0
  while p < lim {
    c := str_at((src + p), 1)
    if c == "(" { d = d + 1 }
    if c == ")" {
      if d > 0 { d = d - 1 }
      if d == 0 { r = p + 1; p = lim } else { p = p + 1 }
    } else { p = p + 1 }
  }
  r
}

## The end offset of a TYPE NAME starting at `p0` — the run of characters that is not whitespace or one
## of the type-text punctuators. A `mod::Type` tail stays whole (`:` is a name character here); a
## `ptr(u8)` / `Vec(T)` head stops at its `(`, which is all the float classification needs.
fnty_name_end := fn(src : ptr(u8), p0 : usize, lim : usize) -> usize {
  mut p := p0
  mut done := false
  while p < lim and done == false {
    c := str_at((src + p), 1)
    if c == " " or c == "\n" or c == "\t" or c == "\r" { done = true }
    if c == "(" or c == ")" or c == "," or c == "{" or c == "}" or c == "=" or c == ";" { done = true }
    if done == false { p = p + 1 }
  }
  p
}

## The RETURN-type name span of the fn-value type whose `fn` keyword sits at `p0` (`fn(…) -> R` → `R`).
## 0/0 when the text is not a fn type or declares no return.
pub fnty_ret_span := fn(src : ptr(u8), p0 : usize) -> CSpan {
  pe := fnty_params_end(src, p0)
  if pe == 0 { return CSpan(s = 0, n = 0) }
  lim := p0 + 4096
  mut p := fnty_skip_ws(src, pe, lim)
  if str_at((src + p), 2) != "->" { return CSpan(s = 0, n = 0) }
  p = fnty_skip_ws(src, p + 2, lim)
  e := fnty_name_end(src, p, lim)
  if e == p { return CSpan(s = 0, n = 0) }
  CSpan(s = p, n = e - p)
}

## The span of the TUPLE that the fn-value type at `p0` returns (`fn(…) -> (T, U)` → `(T, U)`), which
## `fnty_ret_span` answers with 0/0; 0/0 here for every other return.
fnty_ret_tuple := fn(src : ptr(u8), p0 : usize) -> CSpan {
  pe := fnty_params_end(src, p0)
  if pe == 0 { return CSpan(s = 0, n = 0) }
  ar := fnty_skip_ws(src, pe, pe + 4096)
  if str_at((src + ar), 2) != "->" { return CSpan(s = 0, n = 0) }
  p := fnty_skip_ws(src, ar + 2, ar + 4096)
  e := fnty_paren_end(src, p)
  if e == 0 { return CSpan(s = 0, n = 0) }
  CSpan(s = p, n = e - p)
}

## A body binding's declaring NAME span + its right-hand side, for a name bound at the top level of the
## statement list `head`. Mirrors `block_decl_type`'s FLAT walk (`lower_stmt_nx` steps past every
## non-`Assign` statement). `nl == 0` when the name is not bound there.
BindInfo := struct { rhs : ptr(Expr), ns : usize, nl : usize }
pub body_binding := fn(head : Option(ptr(mut Stmt)), ns2 : usize, nl2 : usize, src : ptr(u8), a : rt::Arena) -> BindInfo {
  z := unchecked bitcast(ptr(Expr), 0)
  mut r := BindInfo(rhs = z, ns = 0, nl = 0)
  mut s : Option(ptr(mut Stmt)) = head
  loop {
    match s {
      Some(sq) => {
        st := deref(stmt_p(Stmt, sq))
        mut isas := false
        match st {
          Stmt::Assign(ans, anl, v, nx) => {
            isas = true
            if lower_ctx::streq(src, ans, anl, ns2, nl2) { r = BindInfo(rhs = v, ns = ans, nl = anl) }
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
  r
}

## A place that binds a name: a declaration or an assignment, with its value and the offset of the name, the variable
## of a loop over a range, which is a number, or another loop variable or a payload name of a `match` arm. `Missing`
## when there is none left.
pub Bound := enum { Value(ptr(Expr), usize), Number, Other, Missing }
bound_found := fn(b : Bound) -> bool {
  match b { Missing => { false }; Value | Number | Other => { true } }
}
## The place number `k`, in source order, that binds the local `v` anywhere in the function being emitted.
pub name_bound := fn(v : CSpan, k : usize, cx : ptr(LCtx)) -> Bound {
  mut left := k
  r := bound_in(EMIT_BODY, v, left, cx.src)
  if bound_found(r) { return r }
  match EMIT_TAIL { Some(e) => { return bound_in_expr(e, v, left, cx.src) }; None => {} }
  Bound.Missing
}
bound_here := fn(ns : usize, nl : usize, v : CSpan, in out left : usize, src : ptr(u8)) -> bool {
  if not lower_ctx::streq(src, ns, nl, v.s, v.n) { return false }
  if left == 0 { return true }
  left -= 1
  false
}
bound_in := fn(head : Option(ptr(mut Stmt)), v : CSpan, in out left : usize, src : ptr(u8)) -> Bound {
  mut s := head
  loop {
    match s {
      Some(sq) => {
        r := bound_in_stmt(sq, v, left, src)
        if bound_found(r) { return r }
        s = stmt_next(sq)
      }
      None => { break }
    }
  }
  Bound.Missing
}
bound_in_stmt := fn(sq : ptr(mut Stmt), v : CSpan, in out left : usize, src : ptr(u8)) -> Bound {
  match deref(stmt_p(Stmt, sq)) {
    Stmt::Assign(ns, nl, x, _nx) => {
      r := bound_in_expr(x, v, left, src)
      if bound_found(r) { return r }
      if ast::local_is_uninit(src, ns, nl) { return Bound.Missing }
      if bound_here(ns, nl, v, left, src) { return Bound.Value(x, ns) }
      Bound.Missing
    }
    Stmt::While(c, b, _nx) => {
      r := bound_in_expr(c, v, left, src)
      if bound_found(r) { return r }
      bound_in(b, v, left, src)
    }
    Stmt::If(c, t, f, _nx) => {
      r := bound_in_expr(c, v, left, src)
      if bound_found(r) { return r }
      q := bound_in(t, v, left, src)
      if bound_found(q) { return q }
      bound_in(f, v, left, src)
    }
    Stmt::CompIf(_c, t, f, _nx) => {
      q := bound_in(t, v, left, src)
      if bound_found(q) { return q }
      bound_in(f, v, left, src)
    }
    Stmt::Match(sc, arms, _nx) => {
      r := bound_in_expr(sc, v, left, src)
      if bound_found(r) { return r }
      bound_in_arms(arms, v, left, src)
    }
    Stmt::CompMatch(_sc, arms, _nx) => { bound_in_arms(arms, v, left, src) }
    Stmt::For(ns, nl, lo, hi, b, _nx) => {
      r := bound_in_two(lo, hi, v, left, src)
      if bound_found(r) { return r }
      if bound_here(ns, nl, v, left, src) { return if ir::expr_present(hi) { Bound.Number } else { Bound.Other } }
      bound_in(b, v, left, src)
    }
    Stmt::CompFor(ns, nl, _iv, b, _nx) => {
      if bound_here(ns, nl, v, left, src) { return Bound.Other }
      bound_in(b, v, left, src)
    }
    Stmt::CompForRange(ns, nl, _lo, _hi, b, _nx) => {
      if bound_here(ns, nl, v, left, src) { return Bound.Other }
      bound_in(b, v, left, src)
    }
    Stmt::Loop(b, _nx) => { bound_in(b, v, left, src) }
    Stmt::Unchecked(b, _nx) => { bound_in(b, v, left, src) }
    Stmt::AllocWith(x, b, _nx) => {
      r := bound_in_expr(x, v, left, src)
      if bound_found(r) { return r }
      bound_in(b, v, left, src)
    }
    Stmt::FieldAssign(_s, _n, _fs, _fl, x, _nx) => { bound_in_expr(x, v, left, src) }
    Stmt::Return(x, _nx) => { bound_in_expr(x, v, left, src) }
    Stmt::Break(x, _d, _nx) => { bound_in_expr(x, v, left, src) }
    Stmt::ExprStmt(x, _nx) => { bound_in_expr(x, v, left, src) }
    Stmt::DerefAssign(p, x, _nx) => { bound_in_two(p, x, v, left, src) }
    Stmt::FieldPathAssign(p, x, _nx) => { bound_in_two(p, x, v, left, src) }
    Stmt::IndexAssign(b, i, x, _nx) => {
      r := bound_in_two(b, i, v, left, src)
      if bound_found(r) { return r }
      bound_in_expr(x, v, left, src)
    }
    Stmt::IndexFieldAssign(b, i, _fs, _fl, x, _nx) => {
      r := bound_in_two(b, i, v, left, src)
      if bound_found(r) { return r }
      bound_in_expr(x, v, left, src)
    }
    Stmt::Continue => { Bound.Missing }
  }
}
bound_in_two := fn(x : ptr(Expr), y : ptr(Expr), v : CSpan, in out left : usize, src : ptr(u8)) -> Bound {
  r := bound_in_expr(x, v, left, src)
  if bound_found(r) { return r }
  bound_in_expr(y, v, left, src)
}
bound_in_expr := fn(e : ptr(Expr), v : CSpan, in out left : usize, src : ptr(u8)) -> Bound {
  if not ir::expr_present(e) { return Bound.Missing }
  match deref(e) {
    Expr::Num | Expr::BoolLit | Expr::StrLit | Expr::FloatLit | Expr::FnRef | Expr::Var | Expr::Lambda => { Bound.Missing }
    Expr::Loop(b) => { bound_in(b, v, left, src) }
    Expr::If(c, x, y) => {
      r := bound_in_expr(c, v, left, src)
      if bound_found(r) { return r }
      bound_in_two(x, y, v, left, src)
    }
    Expr::Match(sc, arms) => {
      r := bound_in_expr(sc, v, left, src)
      if bound_found(r) { return r }
      bound_in_arms(arms, v, left, src)
    }
    Expr::Bin(_o, x, y) => { bound_in_two(x, y, v, left, src) }
    Expr::Index(x, y) => { bound_in_two(x, y, v, left, src) }
    Expr::CompField(x, y) => { bound_in_two(x, y, v, left, src) }
    Expr::Slice(x, lo, hi) => {
      r := bound_in_expr(x, v, left, src)
      if bound_found(r) { return r }
      bound_in_two(lo, hi, v, left, src)
    }
    Expr::Call(_s, _n, _k, g) => { bound_in_args(g, v, left, src) }
    Expr::StructLit(_s, _n, _k, g) => { bound_in_args(g, v, left, src) }
    Expr::EnumLit(_s, _n, _vs, _vn, _k, g) => { bound_in_args(g, v, left, src) }
    Expr::ArrayLit(_k, g) => { bound_in_args(g, v, left, src) }
    Expr::Field(x, _fs, _fl) => { bound_in_expr(x, v, left, src) }
    Expr::AddrOf(x) => { bound_in_expr(x, v, left, src) }
    Expr::Deref(x) => { bound_in_expr(x, v, left, src) }
    Expr::Try(x) => { bound_in_expr(x, v, left, src) }
    Expr::Unchecked(x) => { bound_in_expr(x, v, left, src) }
    Expr::Bitcast(x, _s, _n) => { bound_in_expr(x, v, left, src) }
  }
}
bound_in_args := fn(head : Option(ptr(mut Arg)), v : CSpan, in out left : usize, src : ptr(u8)) -> Bound {
  mut g := head
  loop {
    match g {
      Some(h) => {
        ga := deref(ast::arg_p(h))
        r := bound_in_expr(ga.e, v, left, src)
        if bound_found(r) { return r }
        g = ga.next
      }
      None => { break }
    }
  }
  Bound.Missing
}
bound_in_arms := fn(head : Option(ptr(mut Arm)), v : CSpan, in out left : usize, src : ptr(u8)) -> Bound {
  mut p := head
  loop {
    match p {
      Some(h) => {
        am := deref(ast::arm_p(h))
        mut b := am.binds_head
        loop {
          match b {
            Some(q) => {
              if bound_here(ast::bnd_ns(q), ast::bnd_nl(q), v, left, src) { return Bound.Other }
              b = ast::bnd_next(q)
            }
            None => { break }
          }
        }
        r := bound_in(am.body_stmts, v, left, src)
        if bound_found(r) { return r }
        x := bound_in_expr(am.body, v, left, src)
        if bound_found(x) { return x }
        p = am.next
      }
      None => { break }
    }
  }
  Bound.Missing
}

## The index of the FUNCTION decl (kind 1) named `<ns,nl>`, or -1. (A fn VALUE binds to a plain named
## fn — `h := dblf` — so its return type is that decl's own.)
fn_decl_by_span := fn(decls : ptr(rt::Vec), src : ptr(u8), ns : usize, nl : usize) -> i64 {
  if nl == 0 { return 0 - 1 }
  cnt := rt::vec_len(deref(decls))
  mut res : i64 = 0 - 1
  mut i : usize = 0
  while i < cnt {
    d := deref(lower_ctx::decl_get(decls, i))
    if d.kind == 1 and lower_ctx::streq(src, d.name_start, d.name_len, ns, nl) { res = i64(i) }
    i = i + 1
  }
  res
}

## The SOURCE offset of the `fn` keyword opening the DECLARED fn-value type of the name `<cs,cl>` — a
## parameter's `f : fn(…) -> R` (the parser kept the `fn` token span as the param type) or a local's
## `h : fn(…) -> R` annotation (a leading `dyn` is skipped: `d : dyn fn(…) -> R`). 0 = no annotation.
pub fnval_ty_pos := fn(cs : usize, cl : usize, src : ptr(u8), a : rt::Arena) -> usize {
  mut pc := EMIT_PARAMS
  mut pr : usize = 0
  loop {
    match pc {
      Some(pcq) => {
        pm := deref(param_p(pcq))
        if lower_ctx::streq(src, pm.ns, pm.nl, cs, cl) and str_at((src + pm.ts), pm.tl) == "fn" { pr = pm.ts }
        pc = pm.next
      }
      None => { break }
    }
  }
  if pr != 0 { return pr }
  if not stmt_any(EMIT_BODY) { return 0 }
  bi := body_binding(EMIT_BODY, cs, cl, src, a)
  if bi.nl == 0 { return 0 }
  lt := local_type_span(src, bi.ns, bi.nl)
  if lt.n < 2 { return 0 }
  mut p := lt.s
  if str_at((src + p), 3) == "dyn" { p = fnty_skip_ws(src, p + 3, p + 64) }
  if str_at((src + p), 2) != "fn" { return 0 }
  p
}

## The RETURN-type name span of the fn VALUE named `<cs,cl>` at an INDIRECT call site: from its declared
## fn type when it carries one, else from the `Decl` of the named fn (`h := dblf`) or the LIFTED LAMBDA
## (`f := fn(x : f64) -> f64 { … }`, an `Expr::FnRef`) the value is bound to. 0/0 = unresolvable.
## The decl index of the function a fn VALUE is BOUND to — `h := dblf` (a named fn) or `f := fn(x : f64)
## -> f64 { … }` (a lifted lambda, an `Expr::FnRef` RHS) — or -1 when there is no such direct binding
## (a parameter, a re-assigned value, a fn value read out of a container).
fnval_target_decl := fn(cs : usize, cl : usize, decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena) -> i64 {
  if not stmt_any(EMIT_BODY) { return 0 - 1 }
  bi := body_binding(EMIT_BODY, cs, cl, src, a)
  if bi.nl == 0 { return 0 - 1 }
  fr := fnref_info(bi.rhs)
  if fr.is_r { return lam_idx_by_fnpos(decls, fr.fnpos) }
  vn := var_name_span(bi.rhs)
  fn_decl_by_span(decls, src, vn.s, vn.n)
}

fnval_ret_ty := fn(cs : usize, cl : usize, decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena) -> CSpan {
  tp := fnval_ty_pos(cs, cl, src, a)
  if tp != 0 { return fnty_ret_span(src, tp) }
  di := fnval_target_decl(cs, cl, decls, src, a)
  if di < 0 { return CSpan(s = 0, n = 0) }
  fd := deref(lower_ctx::decl_get(decls, usize(di)))
  CSpan(s = fd.ret_ts, n = fd.ret_tl)
}

## The RETURN-type name span of an INDIRECT call — `f(args)` where `f` names a fn VALUE (a local/param
## holding a code pointer) rather than a declared fn. 0/0 for an ordinary named call (`ret_call_target`
## resolves that) and for an unresolvable fn value. This is what gives an indirect call a RETURN CLASS:
## the enum / struct / WIDE-struct(sret) classifiers below consult it after their direct decl lookup
## fails, so an aggregate-returning fn value is BOUND and RECEIVED exactly like the direct call it
## forwards to. Without a class the result rode the scalar `pushq %rax` convention: an enum result
## dispatched on a garbage word (a SILENT miscompile) and a wide-struct result never got its hidden
## result pointer (a SEGFAULT — the callee wrote through whatever %rdi held).
## NEUTRAL: gated on `ret_call_target < 0`, so every named call answers exactly as before; `src/`+`lib/`
## make no indirect call at all, so the self-host GAS is byte-identical (the TOOL-1 fixpoint holds).
## ONE-ENTRY MEMO for `ind_call_ret_span`. The classifiers below ask about the SAME call expression
## back to back (`struct_ret_call`, then `sret_ret_call`, then `call_ret_struct_span`, …), and each
## resolution walks the enclosing body's bindings (`body_binding`) twice. The call-site name span
## `<cs,cl>` is unique per source position, so it plus the enclosing fn (`EMIT_BODY`/`EMIT_PARAMS`,
## the only other inputs) is an EXACT key — the memo changes no answer, only the cost. Without it the
## self-build paid the walk ~6× per builtin/intrinsic call (`u64(x)`, `panic(m)`, `byte_at(…)` — the
## bulk of the calls whose name resolves to no fn decl).
mut FNVR_BODY : Option(ptr(mut Stmt)) = Option.None
mut FNVR_PARAMS : Option(ptr(mut Param)) = Option.None
mut FNVR_CS : usize = 0
mut FNVR_CL : usize = 0
mut FNVR_S : usize = 0
mut FNVR_N : usize = 0
mut FNVR_OK : bool = false

pub ind_call_ret_span := fn(e : ptr(Expr), decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena) -> CSpan {
  mut res := CSpan(s = 0, n = 0)
  match deref(e) {
    Expr::Call(cs, cl, nargs, args_head) => {
      if FNVR_OK and stmt_same(FNVR_BODY, EMIT_BODY) and param_same(FNVR_PARAMS, EMIT_PARAMS) and FNVR_CS == cs and FNVR_CL == cl {
        return CSpan(s = FNVR_S, n = FNVR_N)
      }
      if ret_call_target(decls, src, cs, cl, nargs, args_head, a) < 0 {
        res = fnval_ret_ty(cs, cl, decls, src, a)
      }
      FNVR_OK = true
      FNVR_BODY = EMIT_BODY
      FNVR_PARAMS = EMIT_PARAMS
      FNVR_CS = cs
      FNVR_CL = cl
      FNVR_S = res.s
      FNVR_N = res.n
    }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::StructLit
      | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit
      | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked
      | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => {}
  }
  res
}

## The span of the TUPLE an INDIRECT call through an annotated fn value returns, else 0/0.
pub ind_call_ret_tuple := fn(e : ptr(Expr), src : ptr(u8), a : rt::Arena) -> CSpan {
  cp := call_parts(e)
  if not cp.is_call { return CSpan(s = 0, n = 0) }
  tp := fnval_ty_pos(cp.cs, cp.cl, src, a)
  if tp == 0 { return CSpan(s = 0, n = 0) }
  fnty_ret_tuple(src, tp)
}

## Does the INDIRECT call `e` return an ENUM? (the fn-value dual of `fn_returns_enum`.)
pub ind_call_ret_enum := fn(e : ptr(Expr), decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena) -> bool {
  rs := ind_call_ret_span(e, decls, src, a)
  if rs.n == 0 { return false }
  enum_decl_of(decls, src, rs.s, rs.n) >= 0
}

## The WORD COUNT of the STRUCT an INDIRECT call returns, or 0 when it does not return a declared
## struct. 1..7 words ride the register-return convention (`emit_retreg`), >= 8 take SRET.
pub ind_call_ret_struct_words := fn(e : ptr(Expr), decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena) -> usize {
  rs := ind_call_ret_span(e, decls, src, a)
  if rs.n == 0 { return 0 }
  if struct_decl_of(decls, src, rs.s, rs.n) < 0 { return 0 }
  struct_words(decls, src, rs.s, rs.n, a)
}

## FN-10 dual of `ind_call_ret_span`: the RETURN-type span of a member call `o.g(args)` routed through
## a fn-VALUE STRUCT FIELD (the parser's UFCS desugar `Call(g, [o, args…])`). The field's DECLARED type
## text IS a real `fn(…) -> R` span (the parser keeps a field's type verbatim), so it reads straight
## off it — no source recovery needed. Needs `cx` for the receiver's slot, so it is consulted only by
## the `cx`-carrying enum classifiers (the emit-time `match o.g(x)` path); a fn-value field call BOUND
## to a local (`p := o.g(x)`) is resolved before slots exist and stays fail-loud in `check`.
## 0/0 for an ordinary named call / non-fn-typed field → `src/`+`lib/` (no fn-typed field) unchanged.
pub fnfield_call_ret_span := fn(e : ptr(Expr), cx : ptr(LCtx)) -> CSpan {
  a := arena_of(cx)
  mut res := CSpan(s = 0, n = 0)
  match deref(e) {
    Expr::Call(cs, cl, nargs, args_head) => {
      if nargs >= 1 and ret_call_target(cx.decls, cx.src, cs, cl, nargs, args_head, a) < 0 {
        a0 := arg_expr_at(args_head, 0, a)
        if fn_field_call_slot(a0, cs, cl, cx) >= 0 {
          fts := fn_field_ty_span(a0, cs, cl, cx)
          if fts.n >= 3 { res = fnty_ret_span(cx.src, fts.s) }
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

## Does the member call `o.g(args)` through a fn-VALUE STRUCT FIELD return an ENUM?
pub fnfield_call_ret_enum := fn(e : ptr(Expr), cx : ptr(LCtx)) -> bool {
  rs := fnfield_call_ret_span(e, cx)
  if rs.n == 0 { return false }
  enum_decl_of(cx.decls, cx.src, rs.s, rs.n) >= 0
}

## Is the type named `<ts,tl>` an `f64`/`f32` — after substituting the enclosing generic INSTANCE's type
## argument for its type-parameter name (`f : fn(T) -> T` inside `twice(f64, …)` returns `f64`)?
ty_is_float_sub := fn(ts : usize, tl : usize, cx : ptr(LCtx)) -> bool {
  if tl == 0 { return false }
  mut s := ts
  mut n := tl
  if cx.gp_l != 0 and cx.it_l != 0 and lower_ctx::streq(cx.src, s, n, cx.gp_s, cx.gp_l) { s = cx.it_s; n = cx.it_l }
  if cx.gp2_l != 0 and cx.it2_l != 0 and lower_ctx::streq(cx.src, s, n, cx.gp2_s, cx.gp2_l) { s = cx.it2_s; n = cx.it2_l }
  if cx.gp3_l != 0 and cx.it3_l != 0 and lower_ctx::streq(cx.src, s, n, cx.gp3_s, cx.gp3_l) { s = cx.it3_s; n = cx.it3_l }
  tn := str_at((cx.src + s), n)
  tn == "f64" or tn == "f32"
}

## Does the INDIRECT call through the fn VALUE named `<cs,cl>` return an `f64`/`f32`? Drives BOTH the
## result capture at the three `call *%rax` sites (%xmm0 → the value stack) and `is_float_expr` (so a
## surrounding `u64(…)` truncates the float instead of reading its raw bits as an integer).
pub fnval_call_ret_float := fn(cs : usize, cl : usize, cx : ptr(LCtx)) -> bool {
  rts := fnval_ret_ty(cs, cl, cx.decls, cx.src, arena_of(cx))
  ty_is_float_sub(rts.s, rts.n, cx)
}

## The TYPE text span of the `idx`-th parameter of the fn-value type whose `fn` keyword sits at `p0`.
## The parameter list is split at its depth-1 commas; each slot reads `[name :] T` (a bare `fn(f64)`
## slot names no parameter). 0/0 when the slot does not exist.
fnty_param_span := fn(src : ptr(u8), p0 : usize, idx : usize) -> CSpan {
  lim := p0 + 4096
  if str_at((src + p0), 2) != "fn" { return CSpan(s = 0, n = 0) }
  mut p := fnty_skip_ws(src, p0 + 2, lim)
  if str_at((src + p), 1) != "(" { return CSpan(s = 0, n = 0) }
  p = p + 1
  mut d := 1
  mut k : usize = 0
  mut ss := p
  mut rs := 0
  mut rn := 0
  mut fin := false
  while p < lim and fin == false {
    c := str_at((src + p), 1)
    if c == "(" { d = d + 1 }
    mut bnd := false
    if c == ")" {
      if d > 0 { d = d - 1 }
      if d == 0 { bnd = true; fin = true }
    }
    if c == "," and d == 1 { bnd = true }
    if bnd {
      if k == idx { rs = ss; rn = p - ss }
      k = k + 1
      ss = p + 1
    }
    p = p + 1
  }
  if rn == 0 { return CSpan(s = 0, n = 0) }
  fnty_slot_ty(src, rs, rn)
}

## The TYPE HEAD of one parameter slot `[name :] T` of a fn-value type: drop a leading `name :` binder
## (a `::` is a qualified-name separator, never a binder), trim the surrounding whitespace, and keep the
## head name (a `ptr(u8)` / `Vec(T)` argument list is cut — the float classification needs only the head).
fnty_slot_ty := fn(src : ptr(u8), s : usize, n : usize) -> CSpan {
  mut b := s
  mut e := s + n
  mut p := b
  mut d := 0
  mut cut := 0
  while p < e {
    c := str_at((src + p), 1)
    if c == "(" { d = d + 1 }
    if c == ")" {
      if d > 0 { d = d - 1 }
    }
    if c == ":" and d == 0 {
      if str_at((src + p + 1), 1) == ":" { p = p + 1 } else {
        if cut == 0 { cut = p + 1 }
      }
    }
    p = p + 1
  }
  if cut != 0 { b = cut }
  b = fnty_skip_ws(src, b, e)
  mut trimmed := false
  while e > b and trimmed == false {
    c2 := str_at((src + e - 1), 1)
    if c2 == " " or c2 == "\n" or c2 == "\t" or c2 == "\r" { e = e - 1 } else { trimmed = true }
  }
  if e <= b { return CSpan(s = 0, n = 0) }
  he := fnty_name_end(src, b, e)
  CSpan(s = b, n = he - b)
}

## The float-ARGUMENT mask of the fn VALUE named `<cs,cl>`: bit k set = its k-th parameter is an
## `f64`/`f32`, i.e. an SSE argument. Resolved from the value's declared fn type when it carries one
## (`fnty_param_span` re-reads the signature the parser dropped), else from the parameter list of the
## named fn / lifted lambda it is bound to. 0 = all-integer or unresolvable — which keeps the
## byte-identical all-GPR argument routing, exactly as before this classification existed.
fnval_param_fmask := fn(cs : usize, cl : usize, cx : ptr(LCtx)) -> usize {
  a := arena_of(cx)
  tp := fnval_ty_pos(cs, cl, cx.src, a)
  mut m : usize = 0
  mut bit : usize = 1
  if tp != 0 {
    mut i := 0
    while i < 6 {
      ps := fnty_param_span(cx.src, tp, i)
      if ps.n != 0 and ty_is_float_sub(ps.s, ps.n, cx) { m = m + bit }
      bit = bit * 2
      i = i + 1
    }
    return m
  }
  di := fnval_target_decl(cs, cl, cx.decls, cx.src, a)
  if di < 0 { return 0 }
  d := deref(lower_ctx::decl_get(cx.decls, usize(di)))
  mut pp := d.params_head
  mut k := 0
  loop {
    match pp {
      Some(ppq) => {
        pm := deref(param_p(ppq))
        if k < 6 and param_is_float_sse(pm, cx.src) { m = m + bit }
        bit = bit * 2
        pp = pm.next
        k = k + 1
      }
      None => { break }
    }
  }
  m
}

## ── FN-6 CALL THROUGH AN EXPRESSION CALLEE (`fs[i](x)`, `t.fs[0](x)`) ─────────────────────────────
## The parser represents it as an ORDINARY `Expr::Call` whose ARGUMENT 0 IS THE CALLEE EXPRESSION, with
## the callee NAME SPAN borrowed from the chain's root variable, and records the site in the
## `ast::ecallee_*` set (see `ast.al` for why the node shape could not change). Everything below is the
## lower's half: recover the callee's fn TYPE by SOURCE SCAN (the parser keeps only the bare `fn` token,
## exactly as for a bound fn value), CHECK the arity + the return class against it, and emit through the
## SAME `call *%rax` convention the fn-value-local path uses. Anything unrecoverable is a `panic`, never
## a blind lowering — the shape used to leak the callee's CODE ADDRESS as the result.

## Is `c` an identifier byte (so a `fn` match inside a type text is a WHOLE word, not the head of `fnord`)?
pub ecallee_ident_char := fn(c : str) -> bool {
  if c >= "a" and c <= "z" { return true }
  if c >= "A" and c <= "Z" { return true }
  if c >= "0" and c <= "9" { return true }
  c == "_"
}

## The source offset of the `fn` keyword inside the TYPE TEXT `[s, s+n)` — the element type of an
## `[fn(u64) -> u64; 2]`, the field type of a struct's `fs : [fn(…) -> R; N]`. 0 = the text declares no
## fn type. The scan is over recovered SOURCE, so the offset it returns feeds `fnty_param_span` /
## `fnty_ret_span` directly (they read the real signature, which continues past `n`).
ecallee_fnty_in_text := fn(src : ptr(u8), s : usize, n : usize) -> usize {
  if n < 2 { return 0 }
  e := s + n
  mut p := s
  mut r : usize = 0
  while p + 2 <= e and r == 0 {
    if str_at((src + p), 2) == "fn" {
      mut ok := true
      if p > s {
        if ecallee_ident_char(str_at((src + p - 1), 1)) { ok = false }
      }
      if p + 2 < e {
        if ecallee_ident_char(str_at((src + p + 2), 1)) { ok = false }
      }
      if ok { r = p }
    }
    p = p + 1
  }
  r
}

## The declared TYPE TEXT of the local/param named `<ns,nl>` in the function being emitted. Recovered by
## SOURCE SCAN off the binding site (`ast::local_type_span`) — the same recovery `fnval_ty_pos` performs
## for a bare fn-value name, widened from "the type IS a fn type" to "the type CONTAINS one". 0/0 when
## the name is not bound here or carries no annotation (then the call is rejected, not guessed).
ecallee_localty := fn(ns : usize, nl : usize, src : ptr(u8), a : rt::Arena) -> CSpan {
  mut pcur := EMIT_PARAMS
  mut ps := 0
  mut pn := 0
  loop {
    match pcur {
      Some(pcurq) => {
        pm := deref(param_p(pcurq))
        if lower_ctx::streq(src, pm.ns, pm.nl, ns, nl) { ps = pm.ns ; pn = pm.nl }
        pcur = pm.next
      }
      None => { break }
    }
  }
  if pn != 0 {
    lt := local_type_span(src, ps, pn)
    return CSpan(s = lt.s, n = lt.n)
  }
  if not stmt_any(EMIT_BODY) { return CSpan(s = 0, n = 0) }
  bi := body_binding(EMIT_BODY, ns, nl, src, a)
  if bi.nl == 0 { return CSpan(s = 0, n = 0) }
  lt2 := local_type_span(src, bi.ns, bi.nl)
  CSpan(s = lt2.s, n = lt2.n)
}

## The source offset of the `fn` keyword of the fn-VALUE TYPE the EXPRESSION callee `ce` produces
## (0 = not recoverable). Two shapes, each an element read off a place whose DECLARED type text names
## the element type:
##   `fs[i]`   — a LOCAL/PARAM array of fn values     `fs : [fn(u64) -> u64; 2] = [add1, dbl]`
##   `t.fs[i]` — a struct FIELD array of fn values    `fs : [fn(u64) -> u64; 2]`
ecallee_fnty_pos := fn(ce : ptr(Expr), cx : ptr(LCtx), a : rt::Arena) -> usize {
  ib := field_base_index(ce)
  if ib.is_ix == false { return 0 }
  bv := var_name_span(ib.arr)
  if bv.n != 0 {
    lt := ecallee_localty(bv.s, bv.n, cx.src, a)
    if lt.n == 0 { return 0 }
    return ecallee_fnty_in_text(cx.src, lt.s, lt.n)
  }
  fp := field_var_parts(ib.arr)
  if fp.ok == false { return 0 }
  ent := deref(svec_at(SlotEntry, cx.slots, entry_of(cx.slots, cx.src, fp.os, fp.on)))
  if ent.snl == 0 { return 0 }
  ft := field_type_span(cx.decls, cx.src, ent.sns, ent.snl, fp.fs, fp.fl, deref(cx.mar))
  if ft.n == 0 { return 0 }
  ecallee_fnty_in_text(cx.src, ft.s, ft.n)
}

## The PARAMETER COUNT of the fn-value type whose `fn` keyword sits at `p0` (-1 = the text is not a fn
## type / the parameter list never closes). Counts the depth-1 commas of the `(…)` group; an empty (or
## whitespace-only) group is 0 parameters. This is what makes an expression-callee call ARITY-CHECKED —
## the shape used to accept `(add1)(41, 99, 7)` without a word.
ecallee_param_count := fn(src : ptr(u8), p0 : usize) -> i64 {
  lim := p0 + 4096
  if str_at((src + p0), 2) != "fn" { return 0 - 1 }
  mut p := fnty_skip_ws(src, p0 + 2, lim)
  if str_at((src + p), 1) != "(" { return 0 - 1 }
  p = p + 1
  mut d := 1
  mut ncommas := 0
  mut seen := false
  mut fin := false
  while p < lim and fin == false {
    c := str_at((src + p), 1)
    if c == "(" or c == "[" { d = d + 1 }
    if c == ")" or c == "]" {
      if d > 0 { d = d - 1 }
      if d == 0 { fin = true }
    }
    if fin == false {
      if c == "," and d == 1 { ncommas = ncommas + 1 }
      if c != " " and c != "\t" and c != "\n" and c != "\r" { seen = true }
    }
    p = p + 1
  }
  if fin == false { return 0 - 1 }
  if seen == false { return 0 }
  i64(ncommas + 1)
}

## Is the RETURN type `<s,n>` of an expression callee one the `call *%rax` site below can DELIVER — a
## single-word scalar? An `f64`/`f32` return rides %xmm0 and, worse, is invisible to `is_float_expr` at
## this node (which resolves a fn value BY NAME, and this callee has none), so a consumer would read the
## raw bits; a `str` is a 2-word pair; a declared struct/enum has a whole return CLASS (register-return /
## sret / discriminant) keyed off the callee name. All of those are rejected rather than mis-delivered.
ecallee_ret_scalar := fn(src : ptr(u8), s : usize, n : usize) -> bool {
  if n == 0 { return false }
  nm := str_at((src + s), n)
  if nm == "u8" or nm == "u16" or nm == "u32" or nm == "u64" or nm == "usize" { return true }
  if nm == "i8" or nm == "i16" or nm == "i32" or nm == "i64" or nm == "isize" { return true }
  if nm == "bool" or nm == "char" { return true }
  nm == "ptr"
}

## The float-ARGUMENT mask of the fn-value type at `p0` — the `fnval_param_fmask` twin for a callee with
## no name to resolve. Bit `k` set = parameter `k` is an `f64`/`f32` and so takes an SSE register.
ecallee_fmask := fn(p0 : usize, cx : ptr(LCtx)) -> usize {
  mut m : usize = 0
  mut bit : usize = 1
  mut i := 0
  while i < 6 {
    ps := fnty_param_span(cx.src, p0, i)
    if ps.n != 0 and ty_is_float_sub(ps.s, ps.n, cx) { m = m + bit }
    bit = bit * 2
    i = i + 1
  }
  m
}

## Lower a call through an EXPRESSION callee. `args_head` holds the CALLEE at source index 0 and the
## `nargs - 1` real value arguments after it.
##
## Sequence — the fn-value-local `call *%rax` path with the code pointer coming off the VALUE STACK
## instead of a frame slot, because the callee is an expression that must be evaluated BEFORE the
## argument registers are loaded (evaluating it after would clobber %rdi..%r9):
##   1. evaluate the callee expression (one word pushed) + one PAD word, so the two together keep %rsp's
##      16-byte residue INVARIANT across the call — the same discipline `align_pad` states for stack args;
##   2. lower the real arguments with `skip = 0` (source index 0, the callee, is ERASED — exactly how the
##      fn-value STRUCT FIELD path erases its receiver);
##   3. read the code pointer back from over the argument block into %rax and `call *%rax`;
##   4. reclaim the stack args, then the pad + callee word, and push the result.
pub emit_ecallee_call := fn(nargs : usize, args_head : Option(ptr(mut Arg)), in out sb : strbuf::StrBuf, cx : ptr(LCtx), a : rt::Arena, in out nl : usize) {
  ce := arg_expr_at(args_head, 0, a)
  if unchecked bitcast(usize, ce) == 0 { panic("selfhost: FN-6 - expression-callee call has no callee") }
  tp := ecallee_fnty_pos(ce, cx, a)
  if tp == 0 { panic("selfhost: FN-6 - the callee expression's fn TYPE is not recoverable here, so the call cannot be arity-checked; annotate the place with its fn type (`fs : [fn(u64) -> u64; 2]`) or bind the callee to a name first") }
  nv := nargs - 1
  npc := ecallee_param_count(cx.src, tp)
  if npc < 0 { panic("selfhost: FN-6 - the callee's fn type has no readable parameter list") }
  if usize(npc) != nv { panic("selfhost: FN-6 - wrong ARITY in a call through an expression callee: the fn type declares a different number of parameters") }
  rs := fnty_ret_span(cx.src, tp)
  if ecallee_ret_scalar(cx.src, rs.s, rs.n) == false { panic("selfhost: FN-6 - a call through an expression callee supports only a single-word SCALAR return; bind the callee to a name first (`g := <callee>` then `g(args)`)") }
  if nv > 6 { panic("selfhost: FN-6 - a call through an expression callee takes at most 6 arguments") }
  cx.call_cidx = -1
  cx.sret_call = -1
  emit_gas(ce, sb, cx, a, nl)                              ## the code pointer, on the value stack
  push_str(sb, "  subq $8, %rsp\n")                        ## 16-byte alignment pad (see the note above)
  cx.ind_fn_fmask = ecallee_fmask(tp, cx)
  cx.ind_sig = IndSig.Type(tp)
  emit_call_args(args_head, 0, -1, -1, nv, sb, cx, nl)
  push_str(sb, "  movq ")
  push_int(sb, i64((nstack_args(nv) + align_pad(nv) + 1) * 8))
  push_str(sb, "(%rsp), %rax\n  call *%rax\n")
  emit_call_cleanup(sb, nv)
  push_str(sb, "  addq $16, %rsp\n  pushq %rax\n")
}

## Bit `k` of a float-argument mask (k ≤ 6 — the SysV register-argument budget).
fmask_bit := fn(m : usize, k : usize) -> bool {
  mut v := m
  mut i : usize = 0
  while i < k {
    v = v / 2
    i = i + 1
  }
  v % 2 == 1
}

## Does the call being lowered take ANY float ARGUMENT? `cidx` is the callee decl (-1 for an indirect
## call), `ifm` the indirect call's float-argument mask. GATES the class-aware routing in
## `emit_call_args`: with `ifm == 0` this is exactly `callee_has_float_param`, so every named call keeps
## the byte-identical all-GPR pop loop (`src/` makes no indirect call → the self-host GAS is unchanged).
pub call_has_float_param := fn(cx : ptr(LCtx), cidx : i64, ifm : usize) -> bool {
  if cidx >= 0 { return callee_has_float_param(cx.decls, cx.src, arena_of(cx), cidx) }
  ifm != 0
}

## Is the argument at SOURCE index `sidx` (VALUE index `vidx`) of the call being lowered a float? A
## named callee classes by its own parameter list (the SOURCE index — an erased comptime type argument
## still occupies a position there); an INDIRECT call classes by the fn-value type, whose parameter
## list has no erased type arguments, so the VALUE index is the right key for its mask.
pub call_param_is_float := fn(cx : ptr(LCtx), cidx : i64, ifm : usize, sidx : usize, vidx : usize) -> bool {
  if cidx >= 0 { return callee_param_is_float(cx.decls, cx.src, arena_of(cx), cidx, sidx) }
  if ifm == 0 { return false }
  fmask_bit(ifm, vidx)
}

## FN-10 dual — does the fn-VALUE STRUCT FIELD `o.f` (the receiver `base`, field `<fs,fl>`) return a
## float? The field's DECLARED type text is a real `fn(…) -> R` span here, so it scans directly.
pub fn_field_call_ret_float := fn(base : ptr(Expr), fs : usize, fl : usize, cx : ptr(LCtx)) -> bool {
  fts := fn_field_ty_span(base, fs, fl, cx)
  if fts.n < 3 { return false }
  r := fnty_ret_span(cx.src, fts.s)
  ty_is_float_sub(r.s, r.n, cx)
}

## The DECLARED type-text span of the struct FIELD `<fs,fl>` of the inline-struct-local receiver `base`
## — the `fn(…) -> R` text FN-10 routes an `o.f(…)` member call through. 0/0 when `base` is not such a
## receiver (the shared resolution of `fn_field_call_slot`'s own gates).
fn_field_ty_span := fn(base : ptr(Expr), fs : usize, fl : usize, cx : ptr(LCtx)) -> CSpan {
  vn := var_name_span(base)
  if vn.n == 0 { return CSpan(s = 0, n = 0) }
  ent := deref(svec_at(SlotEntry, cx.slots, entry_of(cx.slots, cx.src, vn.s, vn.n)))
  if ent.snl == 0 { return CSpan(s = 0, n = 0) }
  field_type_span(cx.decls, cx.src, ent.sns, ent.snl, fs, fl, deref(cx.mar))
}

## FN-11 — is the `i`-th USER argument of the `dyn fn(…)` type whose `fn` keyword sits at `ftpos` a
## float (an SSE register)? false for an unresolvable type (`ftpos == 0`), which keeps the all-integer
## adapter shape the `dyn` machinery had before the classes existed.
pub dyn_user_arg_is_float := fn(cx : ptr(LCtx), ftpos : usize, i : usize) -> bool {
  if ftpos == 0 { return false }
  ps := fnty_param_span(cx.src, ftpos, i)
  ty_is_float_sub(ps.s, ps.n, cx)
}

## FN-11 — is any of the lifted lambda's TRAILING capture parameters float-classed? The `dyn` adapter
## delivers every capture through an INTEGER register (it loads env words with `movq`), so a float-class
## capture parameter would be read from an %xmm the adapter never wrote — fail loud rather than miscompile.
pub lam_cap_is_float := fn(decls : ptr(rt::Vec), src : ptr(u8), lidx : usize, larity : usize, ncap : usize) -> bool {
  d := deref(lower_ctx::decl_get(decls, lidx))
  mut pp := d.params_head
  mut k : usize = 0
  mut r := false
  loop {
    match pp {
      Some(ppq) => {
        pm := deref(param_p(ppq))
        if k + ncap >= larity and param_is_float_sse(pm, src) { r = true }
        pp = pm.next
        k = k + 1
      }
      None => { break }
    }
  }
  r
}

## FN-10 dual of `fnval_param_fmask` — the float-ARGUMENT mask of a fn-VALUE STRUCT FIELD. The FN-10
## call erases the receiver (`skip = 0`), so VALUE argument k is the fn type's parameter k.
fn_field_param_fmask := fn(base : ptr(Expr), fs : usize, fl : usize, cx : ptr(LCtx)) -> usize {
  fts := fn_field_ty_span(base, fs, fl, cx)
  if fts.n < 3 { return 0 }
  mut m : usize = 0
  mut bit : usize = 1
  mut i := 0
  while i < 6 {
    ps := fnty_param_span(cx.src, fts.s, i)
    if ps.n != 0 and ty_is_float_sub(ps.s, ps.n, cx) { m = m + bit }
    bit = bit * 2
    i = i + 1
  }
  m
}

## Hand the next `emit_call_args` the signature of the fn VALUE named `<cs,cl>`: which arguments are floats, and
## where to read whether one is a view.
pub set_value_call_sig := fn(cs : usize, cl : usize, cx : ptr(LCtx)) {
  a := arena_of(cx)
  cx.ind_fn_fmask = fnval_param_fmask(cs, cl, cx)
  ## Two declarations of one name are not told apart, so neither answers for the call.
  if name_ambiguous(CSpan(s = cs, n = cl), cx) { cx.ind_sig = IndSig.Unknown; return }
  tp := fnval_ty_pos(cs, cl, cx.src, a)
  if tp != 0 { cx.ind_sig = IndSig.Type(tp); return }
  s := name_sig(CSpan(s = cs, n = cl), cx, 0)
  if sig_known(s) { cx.ind_sig = s; return }
  di := fnval_target_decl(cs, cl, cx.decls, cx.src, a)
  cx.ind_sig = if di >= 0 and sole_fn_of_name(usize(di), cx) { IndSig.Fn(usize(di)) } else { IndSig.Unknown }
}
## Is `v` a local with more than one declaration in the function, or with one beside a loop variable or a payload of
## the same name?
pub name_ambiguous := fn(v : CSpan, cx : ptr(LCtx)) -> bool {
  if v.n == 0 or names_param(v, cx) or local_name_at(v, cx).n == 0 { return false }
  mut decls : usize = 0
  mut others := false
  mut k : usize = 0
  loop {
    match name_bound(v, k, cx) {
      Bound::Value(_x, ns) => { if not ast::assign_is_reassign(cx.src, ns, v.n) { decls += 1 } }
      Bound::Number | Bound::Other => { others = true }
      Bound::Missing => { break }
    }
    k += 1
  }
  decls > 1 or decls == 1 and others
}
## The answer for the name `v` with several declarations: that of all of them together, a view if one may be.
all_views := fn(v : CSpan, elem : bool, cx : ptr(LCtx), depth : usize) -> ViewAnswer {
  mut other := true
  mut k : usize = 0
  loop {
    match name_bound(v, k, cx) {
      Bound::Value(x, ns) => {
        t := local_type_span(cx.src, ns, v.n)
        mut r := ViewAnswer.Unknown
        if t.n != 0 { r = type_view(t.s, t.n, elem, cx) } else if elem {
          li := array_lit_info(x)
          match li.ehead { Some(h) => { r = settled_view(deref(ast::arg_p(h)).e, cx, depth + 1) }; None => {} }
        } else { r = settled_view(x, cx, depth + 1) }
        match r { View => { return r }; Unknown => { other = false }; Other => {} }
      }
      Bound::Number => {}
      Bound::Other => { other = false }
      Bound::Missing => { break }
    }
    k += 1
  }
  if other { ViewAnswer.Other } else { ViewAnswer.Unknown }
}
## `view_answer`, with a number told from a value not known. A field and the result of a call are known by their type.
settled_view := fn(e : ptr(Expr), cx : ptr(LCtx), depth : usize) -> ViewAnswer {
  r := view_answer(e, cx, depth)
  match r { View | Other => { return r }; Unknown => {} }
  x := value_of(e)
  typed := lower_layout::ex_is_field(x) or parser::expr_is_call(x)
  if known_scalar(e, cx, depth) or typed and known_no_view(e, cx) { ViewAnswer.Other } else { r }
}
sig_known := fn(s : IndSig) -> bool {
  match s { IndSig::Unknown => { false }; IndSig::Direct | IndSig::Type | IndSig::Fn => { true } }
}
## The signature the type written `<s,n>` gives, `fn(…) -> R` or `dyn fn(…) -> R`, itself or behind a name.
type_sig := fn(s : usize, n : usize, cx : ptr(LCtx)) -> IndSig {
  if n < 2 { return IndSig.Unknown }
  mut t := CSpan(s = s, n = n)
  if fnty_params_end(cx.src, s) == 0 and str_at((cx.src + s), 3) != "dyn" {
    u := lower_layout::targ_unalias(cx.decls, cx.src, s, n)
    t = CSpan(s = u.s, n = u.n)
  }
  if t.n < 2 { return IndSig.Unknown }
  mut p := t.s
  if str_at((cx.src + p), 3) == "dyn" { p = fnty_skip_ws(cx.src, p + 3, p + 64) }
  if fnty_params_end(cx.src, p) == 0 { IndSig.Unknown } else { IndSig.Type(p) }
}
## The signature of the fn value the name `v` stands for: a function, or a local or parameter by its declared type or
## by what it is bound to. A name declared twice in the function is not told apart here.
name_sig := fn(v : CSpan, cx : ptr(LCtx), depth : usize) -> IndSig {
  if depth > 8 or v.n == 0 { return IndSig.Unknown }
  if names_param(v, cx) {
    p := param_ty_of(v, cx)
    return type_sig(p.s, p.n, cx)
  }
  at := local_name_at(v, cx)
  if at.n == 0 {
    di := fn_decl_by_span(cx.decls, cx.src, v.s, v.n)
    if di >= 0 and sole_fn_of_name(usize(di), cx) { return IndSig.Fn(usize(di)) }
    return IndSig.Unknown
  }
  mut r := IndSig.Unknown
  mut decls : usize = 0
  mut k : usize = 0
  loop {
    match name_bound(v, k, cx) {
      Bound::Value(x, ns) => {
        if not ast::assign_is_reassign(cx.src, ns, v.n) { decls += 1 }
        q := var_name_span(value_of(x))
        if not sig_known(r) and not lower_ctx::streq(cx.src, q.s, q.n, v.s, v.n) { r = value_sig(x, cx, depth + 1) }
      }
      Bound::Number | Bound::Other => { return IndSig.Unknown }
      Bound::Missing => { break }
    }
    k += 1
  }
  if decls > 1 { return IndSig.Unknown }
  t := local_type_span(cx.src, at.s, at.n)
  if t.n != 0 { type_sig(t.s, t.n, cx) } else { r }
}
## The signature of the fn value `e`.
value_sig := fn(e : ptr(Expr), cx : ptr(LCtx), depth : usize) -> IndSig {
  if depth > 8 { return IndSig.Unknown }
  match deref(e) {
    Expr::Var(s, n) => { name_sig(CSpan(s = s, n = n), cx, depth) }
    Expr::FnRef(at, _ms, _ml) => {
      di := lam_idx_by_fnpos(cx.decls, at)
      if di >= 0 { IndSig.Fn(usize(di)) } else { IndSig.Unknown }
    }
    Expr::Unchecked(x) => { value_sig(x, cx, depth + 1) }
    Expr::If(_c, x, y) => {
      r := value_sig(x, cx, depth + 1)
      if sig_known(r) { return r }
      value_sig(y, cx, depth + 1)
    }
    Expr::Match(_sc, arms) => {
      mut p := arms
      loop {
        match p {
          Some(h) => {
            am := deref(ast::arm_p(h))
            r := value_sig(am.body, cx, depth + 1)
            if sig_known(r) { return r }
            p = am.next
          }
          None => { break }
        }
      }
      IndSig.Unknown
    }
    Expr::Call(cs, cl, _n, _g) => {
      if local_name_at(CSpan(s = cs, n = cl), cx).n != 0 { return IndSig.Unknown }
      di := resolve_callee_idx(cx.decls, cx.src, cs, cl, cx.mod_s, cx.mod_l)
      if di < 0 { return IndSig.Unknown }
      d := deref(lower_ctx::decl_get(cx.decls, usize(di)))
      if d.is_generic { IndSig.Unknown } else { type_sig(d.ret_ts, d.ret_tl, cx) }
    }
    Expr::Index(b, _i) => {
      v := var_name_span(b)
      at := local_name_at(v, cx)
      if at.n == 0 { return IndSig.Unknown }
      mut t := CSpan(s = 0, n = 0)
      if names_param(v, cx) { t = param_ty_of(v, cx) } else {
        lt := local_type_span(cx.src, at.s, at.n)
        t = CSpan(s = lt.s, n = lt.n)
      }
      if t.n != 0 {
        x := array_elem_span(cx.src, t.s, t.n)
        return type_sig(x.s, x.n, cx)
      }
      match binding_at(EMIT_BODY, at.s) {
        Some(x) => {
          li := array_lit_info(x)
          match li.ehead { Some(h) => { return value_sig(deref(ast::arg_p(h)).e, cx, depth + 1) }; None => {} }
        }
        None => {}
      }
      IndSig.Unknown
    }
    Expr::Field(b, fs, fl) => {
      if local_name_at(var_name_span(b), cx).n == 0 { return IndSig.Unknown }
      t := fn_field_ty_span(b, fs, fl, cx)
      type_sig(t.s, t.n, cx)
    }
    Expr::Deref => {
      match same_value(e) { Some(x) => { value_sig(x, cx, depth + 1) }; None => { IndSig.Unknown } }
    }
    Expr::Num | Expr::BoolLit | Expr::FloatLit | Expr::StrLit | Expr::EnumLit | Expr::AddrOf | Expr::Lambda
      | Expr::Slice | Expr::Bin | Expr::StructLit | Expr::ArrayLit | Expr::Try | Expr::CompField | Expr::Bitcast
      | Expr::Loop => { IndSig.Unknown }
  }
}
## The same for a call through the fn-value field `<fs,fl>` of the struct `base`.
pub set_field_call_sig := fn(base : ptr(Expr), fs : usize, fl : usize, cx : ptr(LCtx)) {
  cx.ind_fn_fmask = fn_field_param_fmask(base, fs, fl, cx)
  t := fn_field_ty_span(base, fs, fl, cx)
  cx.ind_sig = if t.n >= 3 { IndSig.Type(t.s) } else { IndSig.Unknown }
}
## Is the function at `di` the only one of its name? `h := f` is resolved by the bare name alone.
sole_fn_of_name := fn(di : usize, cx : ptr(LCtx)) -> bool {
  d := deref(lower_ctx::decl_get(cx.decls, di))
  for i in 0..rt::vec_len(deref(cx.decls)) {
    o := deref(lower_ctx::decl_get(cx.decls, i))
    if i != di and o.kind == lower_layout::DECL_KIND_FN and lower_ctx::streq(cx.src, o.name_start, o.name_len, d.name_start, d.name_len) { return false }
  }
  true
}
## Is the type `<s,n>`, in this instance, a view held as a pair (`Slice(T)`, or an alias of one)?
ty_is_view_pair := fn(s : usize, n : usize, cx : ptr(LCtx)) -> bool {
  if n == 0 { return false }
  w := call_targ_span(cx, s, n)
  t := lower_layout::targ_unalias(cx.decls, cx.src, w.s, w.n)
  if t.n == 0 or lower_layout::is_view_type(cx.src, t.s, t.n) { return false }
  h := lower_layout::base_type_name(cx.src, t.s, t.n)
  str_at((cx.src + h.s), h.n) == "Slice"
}
## Is parameter `k` of the call `sig` stands for, of `nvals` arguments, a view held as a pair?
pub ind_view_param := fn(sig : IndSig, k : usize, nvals : usize, cx : ptr(LCtx)) -> ViewParam {
  match sig {
    IndSig::Direct => { ViewParam.No }
    IndSig::Type(p) => {
      t := fnty_param_span(cx.src, p, k)
      if ty_is_view_pair(t.s, t.n, cx) { ViewParam.Yes } else { ViewParam.No }
    }
    IndSig::Fn(di) => {
      t := callee_param_ty_span(cx.decls, i64(di), k)
      if ty_is_view_pair(t.s, t.n, cx) { ViewParam.Yes } else { ViewParam.No }
    }
    IndSig::Unknown => {
      if some_fn_has_view_param(k, nvals, cx) { ViewParam.Maybe } else { ViewParam.No }
    }
  }
}
## Does a function that takes `nvals` arguments or more have a view behind an alias as its parameter `k`?
some_fn_has_view_param := fn(k : usize, nvals : usize, cx : ptr(LCtx)) -> bool {
  for i in 0..rt::vec_len(deref(cx.decls)) {
    d := deref(lower_ctx::decl_get(cx.decls, i))
    if d.kind == lower_layout::DECL_KIND_FN and callee_param_ty_span(cx.decls, i64(i), nvals - 1).n != 0 {
      t := callee_param_ty_span(cx.decls, i64(i), k)
      h := lower_layout::base_type_name(cx.src, t.s, t.n)
      u := lower_layout::targ_unalias(cx.decls, cx.src, t.s, t.n)
      if str_at((cx.src + h.s), h.n) != "Slice" and u.n != 0 {
        b := lower_layout::base_type_name(cx.src, u.s, u.n)
        if str_at((cx.src + b.s), b.n) == "Slice" { return true }
      }
    }
  }
  false
}
## Is the type written `<s,n>` a number, `bool` or `char`?
scalar_ty_text := fn(s : usize, n : usize, cx : ptr(LCtx)) -> bool {
  if n == 0 { return false }
  nm := str_at((cx.src + s), n)
  nm != "ptr" and (nm == "f64" or nm == "f32" or ecallee_ret_scalar(cx.src, s, n))
}
## Is `e` known to be no view held as a pair or as the address of its elements, so that no such parameter takes it?
## Sema's record says so by the class of the value (a number, `bool`, a pointer) or by its written type; a `str`
## is no `Slice(T)`. A value with no record that names a type is not known.
pub known_no_view := fn(e : ptr(Expr), cx : ptr(LCtx)) -> bool {
  match view_answer(e, cx, 0) { View => { return false }; Other => { return true }; Unknown => {} }
  if name_ambiguous(var_name_span(value_of(e)), cx) { return false }
  if known_scalar(e, cx, 0) { return true }
  x := value_of(e)
  if fnref_info(x).is_r or if_info(x).is_if and (known_no_view(if_info(x).then_e, cx) or known_no_view(if_info(x).else_e, cx)) { return true }
  t : ir::VTy = ir::sty_get_cur(x)
  if ir::vty_is_int(t) or ir::vty_is_bool(t) or ir::vty_is_ptr(t) or ir::vty_is_float(t) or ir::vty_is_lit(t) { return true }
  sp : ir::TySpell = ir::sty_spell_get_cur(x)
  if ir::spell_bytes_view(sp) or ir::spell_ptr_layer(sp) or ir::spell_array(sp) or ir::spell_tuple_lit(sp) { return true }
  if ir::spell_is_text(sp) and sp.ed == 0 { return no_view_ty(sp.s, sp.n, cx) }
  w := expr_type_span(x, cx)
  if no_view_ty(w.s, w.n, cx) { return true }
  v := var_name_span(x)
  if v.n == 0 or not stmt_any(EMIT_BODY) { return false }
  binds_fn(v, cx, 0)
}
## Is a value a view `Slice(T)` or `[T]`, by the way it is written?
ViewAnswer := enum { View, Other, Unknown }
## The answer for `e`: from the branches of an `if`, a `match`, a `loop` or a block, from what a name is bound to, and
## from what a pointer bound by `q := ptr(name)` points at. Sema's class of such a value is no proof: a view of one
## word has the class of an integer.
view_answer := fn(e : ptr(Expr), cx : ptr(LCtx), depth : usize) -> ViewAnswer {
  if depth > 8 { return ViewAnswer.Unknown }
  match deref(e) {
    Expr::Num | Expr::BoolLit | Expr::FloatLit | Expr::StrLit | Expr::EnumLit | Expr::AddrOf | Expr::Lambda
      | Expr::FnRef => { ViewAnswer.Other }
    Expr::Unchecked(x) => { view_answer(x, cx, depth + 1) }
    Expr::If(_c, x, y) => { either_view(view_answer(x, cx, depth + 1), view_answer(y, cx, depth + 1)) }
    Expr::Match(_sc, head) => {
      mut r := ViewAnswer.Unknown
      mut p := head
      loop {
        match p {
          Some(h) => {
            am := deref(ast::arm_p(h))
            r = either_view(r, view_answer(am.body, cx, depth + 1))
            p = am.next
          }
          None => { break }
        }
      }
      r
    }
    Expr::Loop(b) => { breaks_view(b, cx, depth + 1) }
    Expr::Var(s, n) => { name_view(CSpan(s = s, n = n), false, cx, depth) }
    Expr::Index(b, _i) => { name_view(var_name_span(b), true, cx, depth) }
    Expr::Deref(p) => {
      match same_value(e) { Some(x) => { return view_answer(x, cx, depth + 1) }; None => {} }
      q := var_name_span(value_of(p))
      if q.n == 0 { return ViewAnswer.Unknown }
      name_view(declared_target(q, cx, 0), false, cx, depth)
    }
    Expr::Slice => { if ir::spell_bytes_view(ir::sty_spell_get_cur(e)) { ViewAnswer.Other } else { ViewAnswer.View } }
    Expr::Bin | Expr::Call | Expr::StructLit | Expr::Field | Expr::ArrayLit | Expr::Try
      | Expr::CompField | Expr::Bitcast => { ViewAnswer.Unknown }
  }
}
either_view := fn(x : ViewAnswer, y : ViewAnswer) -> ViewAnswer {
  match x {
    View => { x }
    Unknown => { y }
    Other => { match y { View => { y }; Other | Unknown => { x } } }
  }
}
## The answer for the values the `break`s of a `loop` or a block carry.
breaks_view := fn(body : Option(ptr(mut Stmt)), cx : ptr(LCtx), depth : usize) -> ViewAnswer {
  mut r := ViewAnswer.Unknown
  mut s := body
  loop {
    match s {
      Some(sq) => {
        match deref(stmt_p(Stmt, sq)) {
          Stmt::Break(v, _d, _nx) => { if ir::expr_present(v) { r = either_view(r, view_answer(v, cx, depth)) } }
          Stmt::If(_c, th, el, _nx) => { r = either_view(r, either_view(breaks_view(th, cx, depth), breaks_view(el, cx, depth))) }
          Stmt::Match(_sc, arms, _nx) => {
            mut p := arms
            loop {
              match p {
                Some(h) => {
                  am := deref(ast::arm_p(h))
                  r = either_view(r, breaks_view(am.body_stmts, cx, depth))
                  p = am.next
                }
                None => { break }
              }
            }
          }
          Stmt::While(_c, b, _nx) => { r = either_view(r, breaks_view(b, cx, depth)) }
          Stmt::For(_s, _n, _lo, _hi, b, _nx) => { r = either_view(r, breaks_view(b, cx, depth)) }
          Stmt::Loop(b, _nx) => { r = either_view(r, breaks_view(b, cx, depth)) }
          Stmt::Unchecked(b, _nx) => { r = either_view(r, breaks_view(b, cx, depth)) }
          Stmt::AllocWith(_a, b, _nx) => { r = either_view(r, breaks_view(b, cx, depth)) }
          Stmt::Assign | Stmt::FieldAssign | Stmt::Return | Stmt::DerefAssign | Stmt::IndexAssign
            | Stmt::IndexFieldAssign | Stmt::FieldPathAssign | Stmt::Continue | Stmt::ExprStmt | Stmt::CompIf
            | Stmt::CompFor | Stmt::CompMatch | Stmt::CompForRange => {}
        }
        s = stmt_next(sq)
      }
      None => { break }
    }
  }
  r
}
## The answer for the name `v`, or with `elem` for its elements: by its declared type, else by its binding.
name_view := fn(v : CSpan, elem : bool, cx : ptr(LCtx), depth : usize) -> ViewAnswer {
  if v.n == 0 { return ViewAnswer.Unknown }
  if names_param(v, cx) {
    p := param_ty_of(v, cx)
    return type_view(p.s, p.n, elem, cx)
  }
  at := local_name_at(v, cx)
  if at.n == 0 {
    if not elem and fn_decl_named(v, cx) { return ViewAnswer.Other }
    return ViewAnswer.Unknown
  }
  if not elem and names_view_pair(v, cx) { return ViewAnswer.View }
  if name_ambiguous(v, cx) { return if depth > 8 { ViewAnswer.Unknown } else { all_views(v, elem, cx, depth) } }
  t := local_type_span(cx.src, at.s, at.n)
  if t.n != 0 { return type_view(t.s, t.n, elem, cx) }
  b : Option(ptr(Expr)) = binding_at(EMIT_BODY, at.s)
  match b {
    Some(x) => {
      if not elem { return view_answer(x, cx, depth + 1) }
      li := array_lit_info(x)
      match li.ehead { Some(h) => { return view_answer(deref(ast::arg_p(h)).e, cx, depth + 1) }; None => {} }
    }
    None => {}
  }
  ViewAnswer.Unknown
}
## Where the local `v` is declared: its name there, empty for no local.
pub local_name_at := fn(v : CSpan, cx : ptr(LCtx)) -> CSpan {
  match local_entry(cx.slots, cx.src, v.s, v.n) {
    Some(i) => {
      ent := deref(svec_at(SlotEntry, cx.slots, usize(i)))
      CSpan(s = ent.ns, n = ent.nl)
    }
    None => { CSpan(s = 0, n = 0) }
  }
}
type_view := fn(s : usize, n : usize, elem : bool, cx : ptr(LCtx)) -> ViewAnswer {
  if n == 0 { return ViewAnswer.Unknown }
  mut t := CSpan(s = s, n = n)
  if elem { t = array_elem_span(cx.src, s, n) }
  if t.n == 0 { return ViewAnswer.Unknown }
  if no_view_ty(t.s, t.n, cx) { ViewAnswer.Other } else { ViewAnswer.View }
}
## The value of the binding whose name stands at the source offset `at`, in the statements `head` or a body in them.
binding_at := fn(head : Option(ptr(mut Stmt)), at : usize) -> Option(ptr(Expr)) {
  mut s := head
  mut r : Option(ptr(Expr)) = Option.None
  loop {
    match s {
      Some(sq) => {
        match deref(stmt_p(Stmt, sq)) {
          Stmt::Assign(ns, _nl, v, _nx) => { if ns == at { return Option.Some(v) } }
          Stmt::While(_c, b, _nx) => { r = binding_at(b, at) }
          Stmt::If(_c, b, el, _nx) => {
            r = binding_at(b, at)
            match r { Some(_x) => { return r }; None => {} }
            r = binding_at(el, at)
          }
          Stmt::For(_s, _n, _lo, _hi, b, _nx) => { r = binding_at(b, at) }
          Stmt::Loop(b, _nx) => { r = binding_at(b, at) }
          Stmt::Unchecked(b, _nx) => { r = binding_at(b, at) }
          Stmt::AllocWith(_a, b, _nx) => { r = binding_at(b, at) }
          Stmt::Match(_sc, arms, _nx) => {
            mut p := arms
            loop {
              match p {
                Some(h) => {
                  am := deref(ast::arm_p(h))
                  r = binding_at(am.body_stmts, at)
                  match r { Some(_x) => { return r }; None => {} }
                  p = am.next
                }
                None => { break }
              }
            }
          }
          Stmt::FieldAssign | Stmt::Return | Stmt::DerefAssign | Stmt::IndexAssign | Stmt::IndexFieldAssign
            | Stmt::FieldPathAssign | Stmt::Break | Stmt::Continue | Stmt::ExprStmt | Stmt::CompIf
            | Stmt::CompFor | Stmt::CompMatch | Stmt::CompForRange => {}
        }
        match r { Some(_x) => { return r }; None => {} }
        s = stmt_next(sq)
      }
      None => { break }
    }
  }
  r
}
## Is the local `v` bound from a lambda, a named function or a copy of such a local?
binds_fn := fn(v : CSpan, cx : ptr(LCtx), depth : usize) -> bool {
  if depth > 8 or v.n == 0 { return false }
  b := body_binding(EMIT_BODY, v.s, v.n, cx.src, arena_of(cx))
  if b.nl == 0 { return false }
  q := var_name_span(value_of(b.rhs))
  fnref_info(b.rhs).is_r or fn_decl_named(q, cx) or not lower_ctx::streq(cx.src, q.s, q.n, v.s, v.n) and binds_fn(q, cx, depth + 1)
}
fn_decl_named := fn(v : CSpan, cx : ptr(LCtx)) -> bool { v.n != 0 and fn_decl_by_span(cx.decls, cx.src, v.s, v.n) >= 0 }
## Is the type written `<s,n>` known, and neither `Slice(T)` nor `[T]`, written or behind a name?
no_view_ty := fn(s : usize, n : usize, cx : ptr(LCtx)) -> bool {
  if n == 0 { return false }
  w := call_targ_span(cx, s, n)
  t := lower_layout::targ_unalias(cx.decls, cx.src, w.s, w.n)
  if t.n == 0 { return false }
  if str_at((cx.src + t.s), t.n) == "str" { return true }
  if is_word_view_ty(t.s, t.n, cx) { return false }
  h := lower_layout::base_type_name(cx.src, t.s, t.n)
  if h.n == 0 or str_at((cx.src + h.s), h.n) == "Slice" { return false }
  true
}
## Is `e` known to be a single number, so that no parameter that takes it is a view?
pub known_scalar := fn(e : ptr(Expr), cx : ptr(LCtx), depth : usize) -> bool {
  if depth > 8 { return false }
  if name_ambiguous(var_name_span(value_of(e)), cx) or name_ambiguous(index_base_name(e), cx) {
    match view_answer(e, cx, depth + 1) { Other => { return true }; View | Unknown => { return false } }
  }
  t := expr_type_span(e, cx)
  if scalar_ty_text(t.s, t.n, cx) { return true }
  match deref(e) {
    Expr::Num | Expr::BoolLit | Expr::Bin | Expr::FloatLit => { true }
    Expr::Var(s, n) => { named_scalar(s, n, false, cx, depth) }
    Expr::Index(b, _i) => {
      v := var_name_span(b)
      v.n != 0 and named_scalar(v.s, v.n, true, cx, depth)
    }
    Expr::Unchecked(x) => { known_scalar(x, cx, depth + 1) }
    Expr::If(_c, x, y) => { known_scalar(x, cx, depth + 1) or known_scalar(y, cx, depth + 1) }
    Expr::Match | Expr::Call | Expr::StructLit | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref
      | Expr::StrLit | Expr::ArrayLit | Expr::Try | Expr::Slice | Expr::CompField | Expr::Lambda
      | Expr::FnRef | Expr::Bitcast | Expr::Loop => { false }
  }
}
## The name `v` of an element `v[i]`; empty for anything else.
index_base_name := fn(e : ptr(Expr)) -> CSpan {
  none := CSpan(s = 0, n = 0)
  if not parser::expr_is_index(value_of(e)) { return none }
  var_name_span(lower_layout::ex_index_base(value_of(e)))
}
## The same for the local or parameter `<s,n>`, or with `elem` for its elements.
named_scalar := fn(s : usize, n : usize, elem : bool, cx : ptr(LCtx), depth : usize) -> bool {
  t := ecallee_localty(s, n, cx.src, arena_of(cx))
  if t.n != 0 {
    if not elem { return scalar_ty_text(t.s, t.n, cx) }
    x := array_elem_span(cx.src, t.s, t.n)
    return scalar_ty_text(x.s, x.n, cx)
  }
  if elem or not stmt_any(EMIT_BODY) { return false }
  b := body_binding(EMIT_BODY, s, n, cx.src, arena_of(cx))
  b.nl != 0 and known_scalar(b.rhs, cx, depth + 1)
}

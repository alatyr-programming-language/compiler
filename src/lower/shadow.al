## selfhost::lower::shadow — A LOCAL THAT TAKES THE PLACE OF AN OUTER ONE (#2297). Declarations §6.1: an inner
## declaration hides the outer name inside its own scope, and the outer one is visible again after it. The
## legacy emitters of the aarch64, riscv64 and wasm back ends keep one place per NAME of a function, so the
## inner local writes over the outer one, and either is read as the other's type. The shared IR gives each
## its own place; a function reaches a legacy emitter only when the IR does not build it there (one that holds
## a float). Each of them asks here at the inner declaration and traps instead of the store.
##
## A CHILD module under MOD-12: a name it does not import is `lower.al`'s own, through the ancestor chain.
stmt_p := ast::stmt_p
arm_p := ast::arm_p
param_p := ast::param_p
stmt_next := ast::stmt_next
(Arm, Decl, Expr, Param, Stmt) := ast
local_type_span := ast::local_type_span
stmt_same := ast::stmt_same
(CSpan) := lower_ctx

## What declares the inner name: a declaration statement, the variable of a range `for` (an integer), or that of
## a `for` over a collection.
pub Inner := enum { Local, Index, Item }

## Does the declaration `[ns, ns+nl)` of the function whose statements are `body` hide a local or a parameter
## that is read again once it is out of scope, or that has another type? `own_params`: the back end keeps a
## parameter apart from the locals of its name (wasm), so a hidden one is safe unless its type is taken for
## the local's, which happens to a local that is no integer.
pub hides_live_local := fn(decls : ptr(rt::Vec), src : ptr(u8), body : Option(ptr(mut Stmt)), ns : usize, nl : usize, by : Inner, own_params : bool) -> bool {
  if ast::span_is_synthetic(ns) { return false }
  ## `_ := v` binds nothing (Grammar §3.1)
  if nl == 1 and str_at((src + ns), 1) == "_" { return false }
  match by {
    Inner::Local => { if not ast::assign_is_decl(src, ns, nl) { return false } }
    Inner::Index | Inner::Item => {}
  }
  mut d : usize = 0
  match fn_of_body(decls, body) { Some(x) => { d = x }; None => { return false } }
  dd := deref(lower_ctx::decl_get(decls, d))
  tail := Option(ptr(Expr)).Some(dd.value)
  mut out : UfcsBind = UfcsBind.Outer
  match ufcs_scope_body(body, tail, ns, nl, src) { Some(x) => { out = x }; None => { return false } }
  match out {
    UfcsBind::Outer => {
      if param_type(src, dd, ns, nl).n == 0 { return false }
      if own_params { return not (same_type(src, dd, out, ns, nl, by) or inner_is_int(src, ns, nl, by)) }
    }
    UfcsBind::Typed(_s, _n) => {}
    UfcsBind::Init(_v) => {}
    UfcsBind::Unread => {}
  }
  if not same_type(src, dd, out, ns, nl, by) { return true }
  looped := in_loop(body, ns, nl, src)
  ## every later occurrence of the name in the text, asked for the binding it sees; the first one past the
  ## function is in neither its statements nor its tail, and so are all that follow
  end := fn_text_end(decls, dd)
  mut p := dd.name_start + dd.name_len
  while p + nl <= end {
    if p != ns and lower_ctx::streq(src, p, nl, ns, nl) and (p > ns or looped) {
      match ufcs_scope_body(body, tail, p, nl, src) {
        Some(b) => { if same_bind(b, out) and not ast::assign_is_decl(src, p, nl) { return true } }
        None => {}
      }
    }
    p += 1
  }
  false
}
## The index of the function whose statement list is `body`.
fn_of_body := fn(decls : ptr(rt::Vec), body : Option(ptr(mut Stmt))) -> Option(usize) {
  for i in 0..rt::vec_len(deref(decls)) {
    d := deref(lower_ctx::decl_get(decls, i))
    if ast::stmt_any(body) and stmt_same(d.body_stmts, body) { return Option(usize).Some(i) }
  }
  Option(usize).None
}
## The offset the text of the function `d` ends before: the nearest declaration name after its own.
fn_text_end := fn(decls : ptr(rt::Vec), d : Decl) -> usize {
  mut end := ast::src_extent()
  for i in 0..rt::vec_len(deref(decls)) {
    x := deref(lower_ctx::decl_get(decls, i))
    if x.name_len != 0 and x.name_start > d.name_start and x.name_start < end { end = x.name_start }
  }
  end
}
param_type := fn(src : ptr(u8), d : Decl, ns : usize, nl : usize) -> CSpan {
  mut p := d.params_head
  loop {
    match p {
      Some(pq) => {
        pm := deref(param_p(pq))
        if lower_ctx::streq(src, pm.ns, pm.nl, ns, nl) { return CSpan(s = pm.ts, n = pm.tl) }
        p = pm.next
      }
      None => { break }
    }
  }
  CSpan(s = 0, n = 0)
}
## Is the hidden binding `out` written with the type the declaration `[ns, ns+nl)` is? The type of an
## initialiser or of an element is not worked out: it is taken for another one.
same_type := fn(src : ptr(u8), d : Decl, out : UfcsBind, ns : usize, nl : usize, by : Inner) -> bool {
  mut o := CSpan(s = 0, n = 0)
  match out {
    UfcsBind::Outer => { o = param_type(src, d, ns, nl) }
    UfcsBind::Typed(ts, tn) => { o = CSpan(s = ts, n = tn) }
    UfcsBind::Init(_v) => {}
    UfcsBind::Unread => {}
  }
  if o.n == 0 { return false }
  match by {
    Inner::Local => {
      t := local_type_span(src, ns, nl)
      t.n != 0 and lower_ctx::streq(src, t.s, t.n, o.s, o.n)
    }
    Inner::Index => { lower_layout::scalar_name_is_int_conv(str_at((src + o.s), o.n)) }
    Inner::Item => { false }
  }
}
inner_is_int := fn(src : ptr(u8), ns : usize, nl : usize, by : Inner) -> bool {
  match by {
    Inner::Local => {
      t := local_type_span(src, ns, nl)
      t.n != 0 and lower_layout::scalar_name_is_int_conv(str_at((src + t.s), t.n))
    }
    Inner::Index => { true }
    Inner::Item => { false }
  }
}
same_bind := fn(x : UfcsBind, y : UfcsBind) -> bool {
  match x {
    UfcsBind::Outer => { match y { UfcsBind::Outer => { true }; UfcsBind::Typed(_s, _n) => { false }; UfcsBind::Init(_v) => { false }; UfcsBind::Unread => { false } } }
    UfcsBind::Typed(xs, _xn) => { match y { UfcsBind::Typed(ys, _yn) => { xs == ys }; UfcsBind::Outer => { false }; UfcsBind::Init(_v) => { false }; UfcsBind::Unread => { false } } }
    UfcsBind::Init(xv) => { match y { UfcsBind::Init(yv) => { xv == yv }; UfcsBind::Outer => { false }; UfcsBind::Typed(_s, _n) => { false }; UfcsBind::Unread => { false } } }
    UfcsBind::Unread => { match y { UfcsBind::Unread => { true }; UfcsBind::Outer => { false }; UfcsBind::Typed(_s, _n) => { false }; UfcsBind::Init(_v) => { false } } }
  }
}
## Is the declaration `[ns, ns+nl)` in the body of a loop statement of the list `head`? A loop inside an
## expression is taken for none.
in_loop := fn(head : Option(ptr(mut Stmt)), ns : usize, nl : usize, src : ptr(u8)) -> bool {
  mut s := head
  loop {
    match s {
      Some(sq) => {
        match deref(stmt_p(Stmt, sq)) {
          Stmt::While(_c, b, _nx) => { if holds(b, ns, nl, src) { return true } }
          Stmt::Loop(b, _nx) => { if holds(b, ns, nl, src) { return true } }
          Stmt::For(_fs, _fl, _lo, _hi, b, _nx) => { if holds(b, ns, nl, src) { return true } }
          Stmt::If(_c, t, e, _nx) => { if in_loop(t, ns, nl, src) or in_loop(e, ns, nl, src) { return true } }
          Stmt::CompIf(_c, t, e, _nx) => { if in_loop(t, ns, nl, src) or in_loop(e, ns, nl, src) { return true } }
          Stmt::CompFor(_cs, _cl, _ci, b, _nx) => { if holds(b, ns, nl, src) { return true } }
          Stmt::CompForRange(_rs, _rl, _lo, _hi, b, _nx) => { if holds(b, ns, nl, src) { return true } }
          Stmt::Unchecked(b, _nx) => { if in_loop(b, ns, nl, src) { return true } }
          Stmt::AllocWith(_ae, b, _nx) => { if in_loop(b, ns, nl, src) { return true } }
          Stmt::Match(_sc, ah, _nx) => { if arms_in_loop(ah, ns, nl, src) { return true } }
          Stmt::CompMatch(_sc, ah, _nx) => { if arms_in_loop(ah, ns, nl, src) { return true } }
          Stmt::Assign | Stmt::FieldAssign | Stmt::Return | Stmt::DerefAssign | Stmt::IndexAssign
            | Stmt::IndexFieldAssign | Stmt::FieldPathAssign | Stmt::Break | Stmt::Continue | Stmt::ExprStmt => {}
        }
        s = stmt_next(sq)
      }
      None => { break }
    }
  }
  false
}
arms_in_loop := fn(head : Option(ptr(mut Arm)), ns : usize, nl : usize, src : ptr(u8)) -> bool {
  mut m := head
  loop {
    match m {
      Some(mq) => {
        am := deref(arm_p(mq))
        if in_loop(am.body_stmts, ns, nl, src) { return true }
        m = am.next
      }
      None => { break }
    }
  }
  false
}
holds := fn(b : Option(ptr(mut Stmt)), ns : usize, nl : usize, src : ptr(u8)) -> bool {
  ufcs_found(ufcs_scope_stmts(b, ns, nl, UfcsBind.Outer, src))
}

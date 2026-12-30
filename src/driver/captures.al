## selfhost::driver::captures — THE USES OF A CAPTURING CLOSURE, AND THE VALUES THEY PASS.
##
## The capture pass (`d_try_capture`) lifts `f := fn(n) { n + c }` into a function that takes `c` as a trailing
## parameter, so every call of `f` has to pass it. This module finds what the lambda captures and the uses of
## `f`, and decides what they pass.
##
## Both questions are about a NAME IN ITS SCOPE (Declarations §5, §6.1), so ONE walk (`CaptWalk`) answers both. It
## goes over every form an expression can stand in, keeping the names bound since it began: a block, a `match`
## arm, a `for` and a lambda bind names for themselves, and the outer name is visible again behind them. A use
## of `f` counts only where no such name hides it; a call the walk missed would reach the lifted function
## without its captures, and read whatever the register held.
##
## What a use passes is the value `c` had where `f` was built: a capture is a COPY placed in the environment
## there (Memory §6.4). The variable itself is that copy only while its name still means the same variable with
## the same value. Where it may not (`closure_copies`), a copy is bound right after `f := …` under a name of its own:
##
##   f := fn(n : u64) -> u64 { n + c }        f := …
##   c = 5                               →    __cap<N> := c
##   f(10)                                    c = 5
##                                            f(10, __cap<N>)
##
## A CHILD module under MOD-12: a name it does not import is `driver.al`'s own, through the ancestor chain.
(Arg, Arm, Bind, Decl, Expr, Param, Stmt) := ast
arg_p := ast::arg_p
arm_p := ast::arm_p
param_p := ast::param_p
stmt_p := ast::stmt_p
stmt_next := ast::stmt_next
(CSpan) := lower_ctx

## Append `x`, moving `v` to a block twice as large when it is full.
push_grow := fn(in out v : rt::Vec, na : ptr(mut rt::Arena), x : usize) {
  if rt::vec_len(v) >= v.cap {
    mut w := rt::vec_cap(deref(na), v.cap * 2 + 8)
    mut i : usize = 0
    while i < rt::vec_len(v) { rt::vec_push(w, rt::vec_get(v, i)); i = i + 1 }
    v.data = w.data
    v.cap = w.cap
  }
  rt::vec_push(v, x)
}
## A list of names: two words each, since a synthesized span fits no packing.
push_name := fn(in out v : rt::Vec, na : ptr(mut rt::Arena), s : usize, n : usize) {
  push_grow(v, na, s)
  push_grow(v, na, n)
}
## Is `[s, s+n)` among the names `v`?
names_have := fn(v : rt::Vec, s : usize, n : usize, src : ptr(u8)) -> bool {
  mut i : usize = 0
  while i < rt::vec_len(v) {
    if str_at((src + rt::vec_get(v, i)), rt::vec_get(v, i + 1)) == str_at((src + s), n) { return true }
    i = i + 2
  }
  false
}
## Name `k` of the list `v`.
pub name_at := fn(v : rt::Vec, k : usize) -> CSpan { CSpan(s = rt::vec_get(v, k * 2), n = rt::vec_get(v, k * 2 + 1)) }

## Where a lambda stands, and what its free names can mean there.
pub Site := struct {
  ## the statement that binds the lambda, at the top level of its function's `body`; the function's parameters
  at : ptr(mut Stmt), body : Option(ptr(mut Stmt)), eph : Option(ptr(mut Param)),
  decls : rt::Vec, na : ptr(mut rt::Arena), src : ptr(u8),
}
## The walk. With a name to look for (`fl != 0`) it collects the uses of the closure `[fs, fs+fl)`, without one
## the free names of a lambda's body.
pub CaptWalk := struct {
  ## where the lambda stands whose free names are looked for
  site : Option(ptr(Site)),
  na : ptr(mut rt::Arena), src : ptr(u8),
  ## the names bound since the walk began that are visible here, every one it ever met, and those of them bound
  ## outside a `loop` used as a value (a value `if` or `match` with blocks is one too)
  scope : rt::Vec, every : rt::Vec, flat : rt::Vec,
  ## how many such loops this place is in
  valued : usize,
  ## how many lambdas nested in the walked code this place is in
  inner : usize,

  fs : usize, fl : usize,
  ## its direct calls, and the nodes counted as uses
  calls : rt::Vec, met : rt::Vec,
  ## the variable nodes that name it, or the free ones of a lambda's body
  vars : rt::Vec,
  ## its uses as a value (a direct call names it in the call node, and is none), the last one's place, and how
  ## many of them are an argument of a call
  values : usize, vs : usize, args : usize,
  ## the last such call, its callee, and the argument's place in it
  hof : Option(ptr(Expr)), hs : usize, hl : usize, ap : usize,
  ## `dyn_over(ptr(mut f))` stands somewhere (FN-11); a use stands in a nested lambda; it is assigned again
  erased : bool, nested : bool, again : bool,
  ## the variable that hides the closure here, while its name is in `scope`: where it is bound, in how many value
  ## loops and lambdas, and whether it is a `match` payload
  hid_at : usize, hid_valued : usize, hid_inner : usize, hid_payload : bool,
  ## such variables that are hidden themselves, each with the place of the binding that does it: `lost` holds
  ## those whose slot that binding takes, `lost_deep` those it takes only for the value loop around it (`rebound`)
  lost : rt::Vec, lost_deep : rt::Vec,
  ## where the variables read are bound, and those of them read in a value loop inside their scope
  read : rt::Vec, read_deep : rt::Vec,

  ## the free names, and those a `.field`, `[index]` or slice is read from
  free : rt::Vec, bases : rt::Vec,
  ## a `comptime for` or `comptime match` stands in the body
  unrolled : bool,
}
walk_new := fn(site : Option(ptr(Site)), fs : usize, fl : usize, na : ptr(mut rt::Arena), src : ptr(u8)) -> CaptWalk {
  none := rt::vec_cap(deref(na), 0)
  CaptWalk(site = site, na = na, src = src, scope = none, every = none, flat = none, valued = 0, inner = 0, fs = fs, fl = fl, calls = none, met = none, vars = none, values = 0, vs = 0, args = 0, hof = Option.None, hs = 0, hl = 0, ap = 0, erased = false, nested = false, again = false, hid_at = 0, hid_valued = 0, hid_inner = 0, hid_payload = false, lost = none, lost_deep = none, read = none, read_deep = none, free = none, bases = none, unrolled = false)
}
bind_name := fn(in out w : CaptWalk, s : usize, n : usize, payload : bool) {
  if w.fl != 0 and str_at((w.src + s), n) == str_at((w.src + w.fs), w.fl) { hide_closure(w, s, n, payload) }
  push_name(w.scope, w.na, s, n)
  push_name(w.every, w.na, s, n)
  if w.valued == 0 { push_name(w.flat, w.na, s, n) }
}
## The binding at `[s, s+n)` hides the closure, and the variable that hid it so far.
hide_closure := fn(in out w : CaptWalk, s : usize, n : usize, payload : bool) {
  if not is_unhidden(w, s, n) and not payload and w.hid_inner == w.inner {
    if w.valued == 0 or (w.valued > w.hid_valued and not w.hid_payload) { push_name(w.lost, w.na, w.hid_at, s) }
    else if w.valued > w.hid_valued { push_name(w.lost_deep, w.na, w.hid_at, s) }
  }
  w.hid_at = s
  w.hid_valued = w.valued
  w.hid_inner = w.inner
  w.hid_payload = payload
}
bind_params := fn(ph : Option(ptr(mut Param)), in out w : CaptWalk) {
  mut p := ph
  loop {
    match p {
      Some(pq) => { pm := deref(param_p(pq)); bind_name(w, pm.ns, pm.nl, false); p = pm.next }
      None => { break }
    }
  }
}
## What was visible when a scope opened: the names, and the variable that hid the closure.
Mark := struct { len : usize, hid_at : usize, hid_valued : usize, hid_inner : usize, hid_payload : bool }
enter_scope := fn(w : CaptWalk) -> Mark {
  Mark(len = rt::vec_len(w.scope), hid_at = w.hid_at, hid_valued = w.hid_valued, hid_inner = w.hid_inner, hid_payload = w.hid_payload)
}
## The scope opened at `mark` ends: what was visible then is again all there is.
leave_scope := fn(in out w : CaptWalk, mark : Mark) {
  w.scope.len = mark.len
  w.hid_at = mark.hid_at
  w.hid_valued = mark.hid_valued
  w.hid_inner = mark.hid_inner
  w.hid_payload = mark.hid_payload
}

walk_expr := fn(e : ptr(Expr), in out w : CaptWalk) {
  ## null-ok: an absent value (`return`, a bare `break`, a function with no trailing value) is a null node (ast.al)
  if unchecked bitcast(usize, e) == 0 { return }
  if w.fl == 0 { meet_free(e, w) } else { meet_use(e, w) }
  match deref(e) {
    Expr::Bin(op, l, r) => { walk_expr(l, w); walk_expr(r, w) }
    Expr::If(c, th, el) => { walk_expr(c, w); walk_expr(th, w); walk_expr(el, w) }
    Expr::Match(sc, ah) => { walk_expr(sc, w); walk_arms(ah, w) }
    Expr::Call(cs, cl, nargs, ah) => { walk_call_args(cs, cl, ah, w) }
    Expr::StructLit(ss, sl, nf, fh) => { walk_args(fh, w) }
    Expr::EnumLit(es, el, vs, vl, np, ph) => { walk_args(ph, w) }
    Expr::ArrayLit(n, eh) => { walk_args(eh, w) }
    Expr::Field(b, fs, fl) => { walk_expr(b, w) }
    Expr::AddrOf(p) => { walk_expr(p, w) }
    Expr::Deref(p) => { walk_expr(p, w) }
    Expr::Index(b, ix) => { walk_expr(b, w); walk_expr(ix, w) }
    Expr::Slice(b, lo, hi) => { walk_expr(b, w); walk_expr(lo, w); walk_expr(hi, w) }
    Expr::Try(inner) => { walk_expr(inner, w) }
    Expr::CompField(b, f) => { walk_expr(b, w) }
    Expr::Unchecked(inner) => { walk_expr(inner, w) }
    Expr::Bitcast(inner, bps, bpl) => { walk_expr(inner, w) }
    Expr::Loop(b) => { w.valued += 1; walk_block(b, w); w.valued -= 1 }
    Expr::Lambda(fnpos, ph, rts, rtl, bh, val) => {
      mark : Mark = enter_scope(w)
      w.inner += 1
      bind_params(ph, w)
      walk_stmts(bh, w)
      walk_expr(val, w)
      w.inner -= 1
      leave_scope(w, mark)
    }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::StrLit | Expr::FloatLit | Expr::FnRef => {}
  }
}
walk_args := fn(ah : Option(ptr(mut Arg)), in out w : CaptWalk) {
  mut g := ah
  loop {
    match g {
      Some(gq) => { ga := deref(arg_p(gq)); walk_expr(ga.e, w); g = ga.next }
      None => { break }
    }
  }
}
## The arguments of a call of `[cs, cs+cl)`. One that names a type is no use of a variable (#2570).
walk_call_args := fn(cs : usize, cl : usize, ah : Option(ptr(mut Arg)), in out w : CaptWalk) {
  mut g := ah
  mut i : usize = 0
  loop {
    match g {
      Some(gq) => {
        ga := deref(arg_p(gq))
        mut names_type := false
        match w.site { Some(t) => { names_type = d_is_type_arg(cs, cl, i, ga.e, t) }; None => {} }
        if not names_type { walk_expr(ga.e, w) }
        i += 1
        g = ga.next
      }
      None => { break }
    }
  }
}
## Each arm binds its payload for itself.
walk_arms := fn(ah : Option(ptr(mut Arm)), in out w : CaptWalk) {
  mut arm := ah
  loop {
    match arm {
      Some(aq) => {
        am := deref(arm_p(aq))
        mark : Mark = enter_scope(w)
        mut b : Option(ptr(mut Bind)) = am.binds_head
        loop {
          match b {
            Some(bq) => { bind_name(w, ast::bnd_ns(bq), ast::bnd_nl(bq), true); b = ast::bnd_next(bq) }
            None => { break }
          }
        }
        walk_stmts(am.body_stmts, w)
        walk_expr(am.body, w)
        leave_scope(w, mark)
        arm = am.next
      }
      None => { break }
    }
  }
}
walk_block := fn(head : Option(ptr(mut Stmt)), in out w : CaptWalk) {
  mark : Mark = enter_scope(w)
  walk_stmts(head, w)
  leave_scope(w, mark)
}
## The body of a loop over the variable `[vs, vs+vl)`.
walk_for := fn(vs : usize, vl : usize, body : Option(ptr(mut Stmt)), in out w : CaptWalk) {
  mark : Mark = enter_scope(w)
  bind_name(w, vs, vl, false)
  walk_stmts(body, w)
  leave_scope(w, mark)
}
walk_stmts := fn(head : Option(ptr(mut Stmt)), in out w : CaptWalk) {
  mut st := head
  loop {
    match st {
      Some(sq) => {
        x := deref(stmt_p(Stmt, sq))
        match x {
          ## a name is visible behind its declaration, so the initializer still means the outer one
          Stmt::Assign(ns, nl, e, nx) => {
            walk_expr(e, w)
            if not ast::assign_is_reassign(w.src, ns, nl) { bind_name(w, ns, nl, false) }
            else if w.fl != 0 and is_closure(w, ns, nl) { w.again = true }
          }
          Stmt::Return(e, nx) => { walk_expr(e, w) }
          Stmt::ExprStmt(e, nx) => { walk_expr(e, w) }
          Stmt::If(c, th, el, nx) => { walk_expr(c, w); walk_block(th, w); walk_block(el, w) }
          Stmt::CompIf(c, th, el, nx) => { walk_expr(c, w); walk_block(th, w); walk_block(el, w) }
          Stmt::While(c, b, nx) => { walk_expr(c, w); walk_block(b, w) }
          Stmt::For(fns, fnl, lo, hi, b, nx) => { walk_expr(lo, w); walk_expr(hi, w); walk_for(fns, fnl, b, w) }
          Stmt::CompForRange(vs, vl, lo, hi, b, nx) => {
            w.unrolled = true
            walk_expr(lo, w)
            walk_expr(hi, w)
            walk_for(vs, vl, b, w)
          }
          Stmt::CompFor(vs, vl, iv, b, nx) => { w.unrolled = true; walk_for(vs, vl, b, w) }
          Stmt::Loop(b, nx) => { walk_block(b, w) }
          Stmt::Unchecked(b, nx) => { walk_block(b, w) }
          Stmt::AllocWith(ae, b, nx) => { walk_expr(ae, w); walk_block(b, w) }
          Stmt::Match(sc, ah, nx) => { walk_expr(sc, w); walk_arms(ah, w) }
          Stmt::CompMatch(sc, ah, nx) => {
            w.unrolled = true
            walk_expr(sc, w)
            walk_arms(ah, w)
          }
          Stmt::DerefAssign(p, e, nx) => { walk_expr(p, w); walk_expr(e, w) }
          Stmt::IndexAssign(b, ix, e, nx) => { walk_expr(b, w); walk_expr(ix, w); walk_expr(e, w) }
          Stmt::FieldAssign(bns, bnl, fs, fl, e, nx) => { walk_expr(e, w) }
          Stmt::Break(e, bd, nx) => { walk_expr(e, w) }
          Stmt::FieldPathAssign(pl, e, nx) => { walk_expr(pl, w); walk_expr(e, w) }
          Stmt::IndexFieldAssign(b, ix, fs, fl, e, nx) => { walk_expr(b, w); walk_expr(ix, w); walk_expr(e, w) }
          Stmt::Continue => {}
        }
        st = stmt_next(sq)
      }
      None => { break }
    }
  }
}
## The variable `e` is, or an empty span when it is something else.
var_span := fn(e : ptr(Expr)) -> CSpan {
  match deref(e) {
    Expr::Var(vs, vn) => { CSpan(s = vs, n = vn) }
    Expr::Num | Expr::BoolLit | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit
      | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit
      | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked
      | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => { CSpan(s = 0, n = 0) }
  }
}
## The name `[s, s+n)` where no binding hides it.
is_unhidden := fn(w : CaptWalk, s : usize, n : usize) -> bool { not names_have(w.scope, s, n, w.src) }

## ---- the uses of a closure ----
## Is `[s, s+n)` the closure here?
is_closure := fn(w : CaptWalk, s : usize, n : usize) -> bool {
  n != 0 and str_at((w.src + s), n) == str_at((w.src + w.fs), w.fl) and is_unhidden(w, s, n)
}
## Is the node `h` met for the first time? The arms of an OR-pattern share one body, which the walk goes over once
## for each.
first_met := fn(in out w : CaptWalk, h : usize) -> bool {
  mut i : usize = 0
  while i < rt::vec_len(w.met) {
    if rt::vec_get(w.met, i) == h { return false }
    i = i + 1
  }
  push_grow(w.met, w.na, h)
  true
}
meet_use := fn(e : ptr(Expr), in out w : CaptWalk) {
  match deref(e) {
    Expr::Var(vs, vn) => {
      if is_closure(w, vs, vn) {
        if w.inner != 0 { w.nested = true }
        ## unchecked-ok: a node handle kept in a word vector, read back by `rename`
        h := unchecked bitcast(usize, e)
        if first_met(w, h) { w.values += 1; w.vs = vs; push_grow(w.vars, w.na, h) }
      } else { meet_hider(w, vs, vn) }
    }
    Expr::Call(cs, cl, nargs, ah) => {
      if is_closure(w, cs, cl) {
        if w.inner != 0 { w.nested = true }
        ## unchecked-ok: a node handle kept in a word vector, read back by `pass_at_calls`
        h := unchecked bitcast(usize, e)
        if first_met(w, h) { push_grow(w.calls, w.na, h) }
      } else { meet_hider(w, cs, cl) }
      meet_args(e, cs, cl, ah, w)
    }
    Expr::Num | Expr::BoolLit | Expr::Bin | Expr::If | Expr::Match | Expr::StructLit
      | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit
      | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked
      | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => {}
  }
}
## Note a read of `[s, s+n)` when that is the variable that hides the closure here.
meet_hider := fn(in out w : CaptWalk, s : usize, n : usize) {
  if str_at((w.src + s), n) != str_at((w.src + w.fs), w.fl) or is_unhidden(w, s, n) { return }
  push_grow(w.read, w.na, w.hid_at)
  if w.valued > w.hid_valued { push_grow(w.read_deep, w.na, w.hid_at) }
}
## The place of a binding of the closure's name that a read variable of that name would be lost to, both hiding the
## closure. The legacy paths keep one slot for a name in a function, and one more for each value loop, so behind the
## inner binding the outer variable has its value (#432). A `match` payload has a slot of its own.
pub rebound := fn(w : CaptWalk) -> Option(usize) {
  match lost_read(w.lost, w.read) { Some(s) => { return Option.Some(s) }; None => {} }
  lost_read(w.lost_deep, w.read_deep)
}
lost_read := fn(lost : rt::Vec, read : rt::Vec) -> Option(usize) {
  mut i : usize = 0
  while i < rt::vec_len(lost) {
    mut k : usize = 0
    while k < rt::vec_len(read) {
      if rt::vec_get(read, k) == rt::vec_get(lost, i) { return Option.Some(rt::vec_get(lost, i + 1)) }
      k = k + 1
    }
    i = i + 2
  }
  Option.None
}
## The arguments `ah` of the call `e` of `[cs, cs+cl)`.
meet_args := fn(e : ptr(Expr), cs : usize, cl : usize, ah : Option(ptr(mut Arg)), in out w : CaptWalk) {
  mut g := ah
  mut k : usize = 0
  loop {
    match g {
      Some(gq) => {
        ga := deref(arg_p(gq))
        v := var_span(ga.e)
        ## unchecked-ok: a node's address, only compared
        if is_closure(w, v.s, v.n) and first_met(w, unchecked bitcast(usize, gq)) {
          w.args += 1
          w.hof = Option.Some(e)
          w.hs = cs
          w.hl = cl
          w.ap = k
        }
        if k == 0 and str_at((w.src + cs), cl) == "dyn_over" {
          t := addressed(ga.e)
          if is_closure(w, t.s, t.n) { w.erased = true }
        }
        k += 1
        g = ga.next
      }
      None => { break }
    }
  }
}
## The variable whose address `e` takes, or an empty span.
addressed := fn(e : ptr(Expr)) -> CSpan {
  match deref(e) {
    Expr::AddrOf(inner) => { var_span(inner) }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call
      | Expr::StructLit | Expr::Field | Expr::EnumLit | Expr::Deref | Expr::StrLit | Expr::ArrayLit
      | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked
      | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => { CSpan(s = 0, n = 0) }
  }
}
## The uses of the closure `[fs, fs+fl)` in the statements `head` behind the one that
## binds it, and in the trailing value `val`. What stands before that statement cannot mean the closure.
pub closure_uses := fn(head : Option(ptr(mut Stmt)), val : ptr(Expr), fs : usize, fl : usize, na : ptr(mut rt::Arena), src : ptr(u8)) -> CaptWalk {
  mut w := walk_new(Option.None, fs, fl, na, src)
  walk_stmts(head, w)
  walk_expr(val, w)
  w
}

## The call `e`, naming `[cs, cs+cl)` and passing the captures `names` after the `nargs` arguments `ah` it has.
## The nodes are linked by `parser`'s setters.
append_args := fn(e : ptr(Expr), cs : usize, cl : usize, nargs : usize, ah : Option(ptr(mut Arg)), names : rt::Vec, na : ptr(mut rt::Arena)) {
  n := rt::vec_len(names) / 2
  mut chain : Option(ptr(mut Arg)) = Option.None
  mut k := n
  while k > 0 {
    k -= 1
    nm := name_at(names, k)
    chain = Option.Some(parser::gnode(na, Arg(e = parser::newnode(na, Expr.Var(nm.s, nm.n)), next = chain)))
  }
  mut first := ah
  match ah {
    Some(hq) => {
      mut last := hq
      loop {
        match deref(arg_p(last)).next { Some(nq) => { last = nq }; None => { break } }
      }
      parser::set_arg_next(na, last, chain)
    }
    None => { first = chain }
  }
  nc := Expr.Call(cs, cl, nargs + n, first)
  ## unchecked-ok: the AST arena owns the node; the in-place rewrite is the d_lift_expr idiom.
  deref(unchecked bitcast(ptr(mut Expr), e)) = nc
}
## Pass the captures `names` at the call `e`; a callee `[ns, ns+nl)` that is not empty replaces its own.
pass_at := fn(e : ptr(Expr), ns : usize, nl : usize, names : rt::Vec, na : ptr(mut rt::Arena)) {
  match deref(e) {
    Expr::Call(cs, cl, nargs, ah) => {
      if nl == 0 { append_args(e, cs, cl, nargs, ah, names, na) } else { append_args(e, ns, nl, nargs, ah, names, na) }
    }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::StructLit
      | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit
      | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked
      | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => { panic("captures: a use of a closure to pass its captures at is a call") }
  }
}
## Pass the captures at every direct call of the closure, by the name `f` when it has been given one.
pub pass_at_calls := fn(w : CaptWalk, f : CSpan, names : rt::Vec) {
  mut i : usize = 0
  while i < rt::vec_len(w.calls) {
    ## unchecked-ok: a node handle `meet_use` stored
    e := unchecked bitcast(ptr(Expr), rt::vec_get(w.calls, i))
    pass_at(e, f.s, f.n, names, w.na)
    i = i + 1
  }
}
## At the call the closure is handed to, call the clone `[ns, ns+nl)` and pass it the captures. Another call of
## the same function is left alone: it means the original.
pub pass_at_hof := fn(w : CaptWalk, ns : usize, nl : usize, names : rt::Vec) {
  match w.hof {
    Some(e) => { pass_at(e, ns, nl, names, w.na) }
    None => {}
  }
}

## ---- a name of its own ----
## The x86_64 path that does not go through the shared IR keeps one slot for a name in a whole function, so a
## variable an inner scope binds again is lost behind that scope. What the pass itself lets a function read there
## (the closure, its captures, the parameter a closure arrives in) takes a name nothing else has.
## `pre` stands before the name in its text, `num` makes it unique, `orig` is the name in the source it stands for.
fresh_name := fn(na : ptr(mut rt::Arena), src : ptr(u8), pre : str, stem : str, num : usize, orig : usize) -> CSpan {
  mut n : usize = 0
  ## unchecked-ok: the source base, which a synthesized name's span is relative to (`d_iterfor_name`)
  s := d_iterfor_name(na, unchecked bitcast(usize, src), pre, stem, num, ptr(mut n))
  ast::synth_origin_mark(s, orig)
  CSpan(s = s, n = n)
}
## Let the variable node `h` name `to`.
rename := fn(h : usize, to : CSpan) {
  nv := Expr.Var(to.s, to.n)
  ## unchecked-ok: a node handle the walk stored; the AST arena owns the node, rewritten in place as in `append_args`
  deref(unchecked bitcast(ptr(mut Expr), h)) = nv
}
## The name of the closure bound by the statement of the site. It gets one of its own, empty when it keeps the
## author's, if a scope among its uses `u` binds that again.
pub closure_name := fn(t : ptr(Site), u : CaptWalk, fnpos : usize) -> CSpan {
  if u.again or not names_have(u.every, u.fs, u.fl, u.src) { return CSpan(s = 0, n = 0) }
  mut pre := ""
  if ast::local_is_mut(u.src, u.fs) { pre = "mut " }
  to := fresh_name(u.na, u.src, pre, "__clo", fnpos, u.fs)
  match deref(stmt_p(Stmt, deref(t).at)) {
    Stmt::Assign(ns, nl, v, nx) => {
      ns2 := Stmt.Assign(to.s, to.n, v, nx)
      deref(deref(t).at) = ns2
    }
    Stmt::While | Stmt::FieldAssign | Stmt::Return | Stmt::If | Stmt::Match | Stmt::For | Stmt::DerefAssign
      | Stmt::IndexAssign | Stmt::IndexFieldAssign | Stmt::FieldPathAssign | Stmt::Loop | Stmt::Break
      | Stmt::Continue | Stmt::ExprStmt | Stmt::CompIf | Stmt::CompFor | Stmt::CompMatch | Stmt::CompForRange
      | Stmt::Unchecked | Stmt::AllocWith => { panic("captures: a closure is bound by an assignment") }
  }
  mut i : usize = 0
  while i < rt::vec_len(u.vars) { rename(rt::vec_get(u.vars, i), to); i = i + 1 }
  to
}
## The same for parameter `k` of `ph`, which a closure arrives in and whose uses are `u`.
pub param_name := fn(ph : Option(ptr(mut Param)), k : usize, u : CaptWalk, fnpos : usize) -> CSpan {
  if not names_have(u.every, u.fs, u.fl, u.src) { return CSpan(s = 0, n = 0) }
  to := fresh_name(u.na, u.src, "", "__arg", fnpos, u.fs)
  mut p := ph
  mut i : usize = 0
  loop {
    match p {
      Some(pq) => {
        mut pm := deref(param_p(pq))
        p = pm.next
        if i == k {
          pm.ns = to.s
          pm.nl = to.n
          deref(pq) = pm
        }
        i += 1
      }
      None => { break }
    }
  }
  to
}

## ---- what a lambda captures ----
meet_free := fn(e : ptr(Expr), in out w : CaptWalk) {
  match deref(e) {
    Expr::Var(s, n) => {
      if is_unhidden(w, s, n) {
        ## unchecked-ok: a node handle kept in a word vector, read back by `own_names`
        push_grow(w.vars, w.na, unchecked bitcast(usize, e))
        push_name(w.free, w.na, s, n)
      }
    }
    Expr::Field(b, fs, fl) => { meet_base(b, w) }
    Expr::Index(b, ix) => { meet_base(b, w) }
    Expr::Slice(b, lo, hi) => { meet_base(b, w) }
    Expr::CompField(b, f) => { meet_base(b, w) }
    Expr::Num | Expr::BoolLit | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit
      | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Try
      | Expr::FloatLit | Expr::Unchecked | Expr::Lambda | Expr::FnRef
      | Expr::Bitcast | Expr::Loop => {}
  }
}
meet_base := fn(b : ptr(Expr), in out w : CaptWalk) {
  v := var_span(b)
  if v.n != 0 and is_unhidden(w, v.s, v.n) { push_name(w.bases, w.na, v.s, v.n) }
}
## What binds a name where the lambda of a site stands: a statement before it at the top level of the function (a
## block there has ended), or a parameter.
Bound := struct { stmt : Option(ptr(mut Stmt)), param : Option(ptr(mut Param)) }
bound_at := fn(t : ptr(Site), s : usize, n : usize) -> Bound {
  src := deref(t).src
  at := deref(t).at
  mut r := Bound(stmt = Option.None, param = Option.None)
  mut st := deref(t).body
  loop {
    match st {
      Some(sq) => {
        if sq == at { break }
        nm := assigned(sq)
        if nm.n != 0 and str_at((src + nm.s), nm.n) == str_at((src + s), n) and not ast::assign_is_reassign(src, nm.s, nm.n) { r.stmt = Option.Some(sq) }
        st = stmt_next(sq)
      }
      None => { break }
    }
  }
  mut p := deref(t).eph
  loop {
    match p {
      Some(pq) => {
        pm := deref(param_p(pq))
        if str_at((src + pm.ns), pm.nl) == str_at((src + s), n) { r.param = Option.Some(pq) }
        p = pm.next
      }
      None => { break }
    }
  }
  r
}
is_bound := fn(b : Bound) -> bool {
  match b.stmt { Some(q) => { return true }; None => {} }
  match b.param { Some(q) => { return true }; None => {} }
  false
}
## Does the function of the site bind `[s, s+n)` where its lambda stands?
pub site_binds := fn(t : ptr(Site), s : usize, n : usize) -> bool { is_bound(bound_at(t, s, n)) }
## The name the statement `h` binds or assigns, empty when it is no `Stmt::Assign`.
assigned := fn(h : ptr(mut Stmt)) -> CSpan {
  match deref(stmt_p(Stmt, h)) {
    Stmt::Assign(ns, nl, v, nx) => { CSpan(s = ns, n = nl) }
    Stmt::While | Stmt::FieldAssign | Stmt::Return | Stmt::If | Stmt::Match | Stmt::For | Stmt::DerefAssign
      | Stmt::IndexAssign | Stmt::IndexFieldAssign | Stmt::FieldPathAssign | Stmt::Loop | Stmt::Break
      | Stmt::Continue | Stmt::ExprStmt | Stmt::CompIf | Stmt::CompFor | Stmt::CompMatch | Stmt::CompForRange
      | Stmt::Unchecked | Stmt::AllocWith => { CSpan(s = 0, n = 0) }
  }
}
## Is the free name `[s, s+n)` a variable of the function around the lambda? A name that function does not bind is
## a module's own or one of the prelude's namespaces (`target.arch`, `verify.checked`); any other stands for a
## capture too, which sema then refuses as unbound where the closure is built.
is_captured := fn(t : ptr(Site), s : usize, n : usize) -> bool {
  if site_binds(t, s, n) { return true }
  src := deref(t).src
  if d_is_topdecl(s, n, deref(t).decls, src) { return false }
  nm := str_at((src + s), n)
  not (nm == "target" or nm == "Arch" or nm == "verify" or nm == "Ordering")
}
pub Captures := struct {
  names : rt::Vec,
  ## the free variable nodes of the body, and the names bound in it outside a `loop` used as a value
  vars : rt::Vec, bound : rt::Vec,
  ## a `.field`, `[index]` or slice is read from a capture whose type is not known
  untyped : bool,
  ## the body has a `comptime for` or `comptime match`
  unrolled : bool,
}
## What the lambda of the site captures, whose parameters are `ph` and whose body is `bh` and the value `val`.
pub lambda_captures := fn(t : ptr(Site), ph : Option(ptr(mut Param)), bh : Option(ptr(mut Stmt)), val : ptr(Expr)) -> Captures {
  na := deref(t).na
  src := deref(t).src
  none := rt::vec_cap(deref(na), 0)
  mut w := walk_new(Option.Some(t), 0, 0, na, src)
  bind_params(ph, w)
  walk_stmts(bh, w)
  walk_expr(val, w)
  mut r := Captures(names = none, vars = w.vars, bound = w.flat, untyped = false, unrolled = w.unrolled)
  mut i : usize = 0
  while i < rt::vec_len(w.free) {
    c := name_at(w.free, i / 2)
    if not names_have(r.names, c.s, c.n, src) and is_captured(t, c.s, c.n) { push_name(r.names, na, c.s, c.n) }
    i = i + 2
  }
  i = 0
  while i < rt::vec_len(w.bases) {
    c := name_at(w.bases, i / 2)
    if is_captured(t, c.s, c.n) and local_type(t, c.s, c.n).n == 0 { r.untyped = true }
    i = i + 2
  }
  r
}
## What the lifted body calls each capture: the author's name, or one of its own where a scope of the body binds that
## again. A `loop` used as a value has slots of its own, and wasm finds none for a local there whose name the
## function has nowhere else.
pub own_names := fn(c : Captures, fnpos : usize, na : ptr(mut rt::Arena), src : ptr(u8)) -> rt::Vec {
  n := rt::vec_len(c.names) / 2
  mut own := rt::vec_cap(deref(na), n * 2)
  for k in 0..n {
    nm := name_at(c.names, k)
    if names_have(c.bound, nm.s, nm.n, src) {
      to := fresh_name(na, src, "", "__own", fnpos * 32 + k, nm.s)
      mut i : usize = 0
      while i < rt::vec_len(c.vars) {
        ## unchecked-ok: a node handle `meet_free` stored
        v := var_span(unchecked bitcast(ptr(Expr), rt::vec_get(c.vars, i)))
        if str_at((src + v.s), v.n) == str_at((src + nm.s), nm.n) { rename(rt::vec_get(c.vars, i), to) }
        i = i + 1
      }
      push_name(own, na, to.s, to.n)
    } else {
      push_name(own, na, nm.s, nm.n)
    }
  }
  own
}
## The aggregate or written type of the local `[s, s+n)` visible at the site, empty when it has none.
local_type := fn(t : ptr(Site), s : usize, n : usize) -> CSpan {
  src := deref(t).src
  b : Bound = bound_at(t, s, n)
  match b.stmt {
    Some(q) => {
      ty := d_assign_type_span(q, deref(t).decls, src)
      if ty.n != 0 { return ty }
    }
    None => { if is_bound(b) { return CSpan(s = 0, n = 0) } }
  }
  ## The declaration does not tell, but an assignment to the variable may. Any assignment to the name is one to the
  ## variable when the function binds the name once.
  ty := d_local_type_span(deref(t).body, s, n, deref(t).decls, deref(t).na, src)
  if ty.n == 0 { return ty }
  w : CaptWalk = closure_uses(deref(t).body, unchecked bitcast(ptr(Expr), 0), s, n, deref(t).na, src)   ## null-ok: no trailing value
  mut found : usize = 0
  mut i : usize = 0
  while i < rt::vec_len(w.every) {
    c := name_at(w.every, i / 2)
    if str_at((src + c.s), c.n) == str_at((src + s), n) { found += 1 }
    i = i + 2
  }
  if found > 1 { return CSpan(s = 0, n = 0) }
  ty
}
## The type the lifted function's parameter for the capture `[s, s+n)` is declared with. A scalar whose declaration
## writes no type has none: an untyped parameter is a word.
pub capture_type := fn(t : ptr(Site), s : usize, n : usize) -> CSpan {
  b : Bound = bound_at(t, s, n)
  match b.stmt {
    Some(q) => {}
    None => { if is_bound(b) { return d_param_type_span(deref(t).eph, s, n, deref(t).decls, deref(t).src) } }
  }
  local_type(t, s, n)
}

## ---- what the uses pass ----
## Can the variable `[s, s+n)` have another value after the closure is built, or none yet when it is?
varies := fn(t : ptr(Site), s : usize, n : usize) -> bool {
  src := deref(t).src
  b : Bound = bound_at(t, s, n)
  match b.stmt {
    Some(q) => {
      nm := assigned(q)
      return ast::local_is_mut(src, nm.s) or ast::local_is_uninit(src, nm.s, nm.n)
    }
    None => {}
  }
  match b.param { Some(pq) => { return deref(param_p(pq)).pmode != 0 }; None => {} }
  true
}
## The type written on the declaration of the variable `[s, s+n)`, empty for a parameter.
written_type := fn(t : ptr(Site), s : usize, n : usize) -> CSpan {
  b : Bound = bound_at(t, s, n)
  match b.stmt {
    Some(q) => {
      nm := assigned(q)
      lt := ast::local_type_span(deref(t).src, nm.s, nm.n)
      CSpan(s = lt.s, n = lt.n)
    }
    None => { CSpan(s = 0, n = 0) }
  }
}
## Every name the function the closure is handed to binds. The clone made of it (`d_hof_specialize`) takes each
## capture as a parameter, which must not go by one of these.
hof_names := fn(t : ptr(Site), u : CaptWalk) -> rt::Vec {
  none := rt::vec_cap(deref(u.na), 0)
  if u.args == 0 { return none }
  di := d_find_fn_decl(u.hs, u.hl, deref(t).decls, u.src)
  if di == 0 { return none }
  hd := deref(decl_at(Decl, rt::vec_get(deref(t).decls, di - 1)))
  mut w := walk_new(Option.None, u.fs, u.fl, u.na, u.src)
  bind_params(hd.params_head, w)
  walk_stmts(hd.body_stmts, w)
  walk_expr(hd.value, w)
  w.every
}
## What the uses `u` of the closure at the site pass for each capture `caps`: the variable, or the copy bound behind
## the closure where the variable may have another value at a use, or a scope since binds its name again.
pub closure_copies := fn(t : ptr(Site), caps : rt::Vec, u : CaptWalk, fnpos : usize) -> rt::Vec {
  na := deref(t).na
  src := deref(t).src
  n := rt::vec_len(caps) / 2
  mut names := rt::vec_cap(deref(na), n * 2)
  taken := hof_names(t, u)
  mut last := deref(t).at
  for k in 0..n {
    c := name_at(caps, k)
    if varies(t, c.s, c.n) or names_have(u.every, c.s, c.n, src) or names_have(taken, c.s, c.n, src) {
      ## `fnpos` makes the name one of this closure, `k` one of this capture (`d_try_capture` takes 32 at most)
      to := fresh_name(na, src, "", "__cap", fnpos * 32 + k, c.s)
      ty := written_type(t, c.s, c.n)
      if ty.n != 0 { ast::synth_type_mark(to.s, ty.s, ty.n) }
      nst := parser::snode(na, Stmt.Assign(to.s, to.n, parser::newnode(na, Expr.Var(c.s, c.n)), stmt_next(last)))
      parser::set_stmt_next(na, last, Option.Some(nst))
      last = nst
      push_name(names, na, to.s, to.n)
    } else {
      push_name(names, na, c.s, c.n)
    }
  }
  names
}

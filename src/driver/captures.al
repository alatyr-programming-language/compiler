## selfhost::driver::captures — THE USES OF A CAPTURING CLOSURE, AND THE VALUES THEY PASS.
##
## The capture pass (`d_try_capture`) lifts `f := fn(n) { n + c }` into a function that takes `c` as a trailing
## parameter, so every call of `f` has to pass it. This module finds those calls and decides what they pass.
##
## Finding them is ONE walk (`nodes`) over every form an expression can stand in: a call it missed would reach
## the lifted function without its captures, and read whatever the register held.
##
## What they pass is the value `c` had where `f` was built: a capture is a COPY placed in the environment there
## (Memory §6.1). The variable itself is that copy only while its name still means the same variable with the
## same value. Where it may not (`needs_copy`), a copy is bound right after `f := …` under a name of its own:
##
##   f := fn(n : u64) -> u64 { n + c }        f := …
##   c = 5                               →    __cap<N> := c
##   f(10)                                    c = 5
##                                            f(10, __cap<N>)
##
## A CHILD module under MOD-12: a name it does not import is `driver.al`'s own, through the ancestor chain.
(Arg, Arm, Decl, Expr, Param, Stmt) := ast
arg_p := ast::arg_p
arm_p := ast::arm_p
param_p := ast::param_p
stmt_p := ast::stmt_p
stmt_next := ast::stmt_next
(CSpan) := lower_ctx

## Append `x`, moving `v` to a block twice as large when it is full.
pub push_grow := fn(in out v : rt::Vec, na : ptr(mut rt::Arena), x : usize) {
  if rt::vec_len(v) >= v.cap {
    mut w := rt::vec_cap(deref(na), v.cap * 2 + 8)
    mut i : usize = 0
    while i < rt::vec_len(v) { rt::vec_push(w, rt::vec_get(v, i)); i = i + 1 }
    v.data = w.data
    v.cap = w.cap
  }
  rt::vec_push(v, x)
}

## Every expression node of a function's statements `head` and trailing value `val`, outermost first. A nested
## lambda's body is not entered: it is a function of its own.
nodes := fn(head : Option(ptr(mut Stmt)), val : ptr(Expr), na : ptr(mut rt::Arena)) -> rt::Vec {
  mut v := rt::vec_cap(deref(na), 64)
  nodes_stmts(head, v, na)
  nodes_expr(val, v, na)
  v
}
nodes_expr := fn(e : ptr(Expr), in out v : rt::Vec, na : ptr(mut rt::Arena)) {
  ## null-ok: an absent value (`return`, a bare `break`, a function with no trailing value) is a null node (ast.al)
  h := unchecked bitcast(usize, e)
  if h == 0 { return }
  push_grow(v, na, h)
  match deref(e) {
    Expr::Bin(op, l, r) => { nodes_expr(l, v, na); nodes_expr(r, v, na) }
    Expr::If(c, th, el) => { nodes_expr(c, v, na); nodes_expr(th, v, na); nodes_expr(el, v, na) }
    Expr::Match(sc, ah) => { nodes_expr(sc, v, na); nodes_arms(ah, v, na) }
    Expr::Call(cs, cl, nargs, ah) => { nodes_args(ah, v, na) }
    Expr::StructLit(ss, sl, nf, fh) => { nodes_args(fh, v, na) }
    Expr::EnumLit(es, el, vs, vl, np, ph) => { nodes_args(ph, v, na) }
    Expr::ArrayLit(n, eh) => { nodes_args(eh, v, na) }
    Expr::Field(b, fs, fl) => { nodes_expr(b, v, na) }
    Expr::AddrOf(p) => { nodes_expr(p, v, na) }
    Expr::Deref(p) => { nodes_expr(p, v, na) }
    Expr::Index(b, ix) => { nodes_expr(b, v, na); nodes_expr(ix, v, na) }
    Expr::Slice(b, lo, hi) => { nodes_expr(b, v, na); nodes_expr(lo, v, na); nodes_expr(hi, v, na) }
    Expr::Try(inner) => { nodes_expr(inner, v, na) }
    Expr::CompField(b, f) => { nodes_expr(b, v, na) }
    Expr::Unchecked(inner) => { nodes_expr(inner, v, na) }
    Expr::Bitcast(inner, bps, bpl) => { nodes_expr(inner, v, na) }
    Expr::Loop(b) => { nodes_stmts(b, v, na) }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::StrLit | Expr::FloatLit | Expr::Lambda | Expr::FnRef => {}
  }
}
nodes_args := fn(ah : Option(ptr(mut Arg)), in out v : rt::Vec, na : ptr(mut rt::Arena)) {
  mut g := ah
  loop {
    match g {
      Some(gq) => { ga := deref(arg_p(gq)); nodes_expr(ga.e, v, na); g = ga.next }
      None => { break }
    }
  }
}
nodes_arms := fn(ah : Option(ptr(mut Arm)), in out v : rt::Vec, na : ptr(mut rt::Arena)) {
  mut arm := ah
  loop {
    match arm {
      Some(aq) => { am := deref(arm_p(aq)); nodes_stmts(am.body_stmts, v, na); nodes_expr(am.body, v, na); arm = am.next }
      None => { break }
    }
  }
}
nodes_stmts := fn(head : Option(ptr(mut Stmt)), in out v : rt::Vec, na : ptr(mut rt::Arena)) {
  mut st := head
  loop {
    match st {
      Some(sq) => {
        x := deref(stmt_p(Stmt, sq))
        match x {
          Stmt::Assign(ns, nl, e, nx) => { nodes_expr(e, v, na) }
          Stmt::Return(e, nx) => { nodes_expr(e, v, na) }
          Stmt::ExprStmt(e, nx) => { nodes_expr(e, v, na) }
          Stmt::Break(e, bd, nx) => { nodes_expr(e, v, na) }
          Stmt::If(c, th, el, nx) => { nodes_expr(c, v, na); nodes_stmts(th, v, na); nodes_stmts(el, v, na) }
          Stmt::CompIf(c, th, el, nx) => { nodes_expr(c, v, na); nodes_stmts(th, v, na); nodes_stmts(el, v, na) }
          Stmt::While(c, b, nx) => { nodes_expr(c, v, na); nodes_stmts(b, v, na) }
          Stmt::For(fns, fnl, lo, hi, b, nx) => { nodes_expr(lo, v, na); nodes_expr(hi, v, na); nodes_stmts(b, v, na) }
          Stmt::CompForRange(vs, vl, lo, hi, b, nx) => { nodes_expr(lo, v, na); nodes_expr(hi, v, na); nodes_stmts(b, v, na) }
          Stmt::CompFor(vs, vl, iv, b, nx) => { nodes_stmts(b, v, na) }
          Stmt::Loop(b, nx) => { nodes_stmts(b, v, na) }
          Stmt::Unchecked(b, nx) => { nodes_stmts(b, v, na) }
          Stmt::AllocWith(ae, b, nx) => { nodes_expr(ae, v, na); nodes_stmts(b, v, na) }
          Stmt::Match(sc, ah, nx) => { nodes_expr(sc, v, na); nodes_arms(ah, v, na) }
          Stmt::CompMatch(sc, ah, nx) => { nodes_expr(sc, v, na); nodes_arms(ah, v, na) }
          Stmt::DerefAssign(p, e, nx) => { nodes_expr(p, v, na); nodes_expr(e, v, na) }
          Stmt::IndexAssign(b, ix, e, nx) => { nodes_expr(b, v, na); nodes_expr(ix, v, na); nodes_expr(e, v, na) }
          Stmt::FieldAssign(bns, bnl, fs, fl, e, nx) => { nodes_expr(e, v, na) }
          Stmt::FieldPathAssign(pl, e, nx) => { nodes_expr(pl, v, na); nodes_expr(e, v, na) }
          Stmt::IndexFieldAssign(b, ix, fs, fl, e, nx) => { nodes_expr(b, v, na); nodes_expr(ix, v, na); nodes_expr(e, v, na) }
          Stmt::Continue => {}
        }
        st = stmt_next(sq)
      }
      None => { break }
    }
  }
}
## Node `i` of the walk.
node_at := fn(v : rt::Vec, i : usize) -> ptr(Expr) {
  ## unchecked-ok: a node handle `nodes_expr` stored
  unchecked bitcast(ptr(Expr), rt::vec_get(v, i))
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
is_var := fn(e : ptr(Expr), s : usize, n : usize, src : ptr(u8)) -> bool {
  vs := var_span(e)
  vs.n != 0 and str_at((src + vs.s), vs.n) == str_at((src + s), n)
}
## Is `e` the address of the variable `[s, s+n)`?
is_addr_of := fn(e : ptr(Expr), s : usize, n : usize, src : ptr(u8)) -> bool {
  match deref(e) {
    Expr::AddrOf(inner) => { is_var(inner, s, n, src) }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call
      | Expr::StructLit | Expr::Field | Expr::EnumLit | Expr::Deref | Expr::StrLit | Expr::ArrayLit
      | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked
      | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => { false }
  }
}
## The place of the argument `f` = `[fs, fs+fl)` in the list `ah`.
arg_place := fn(ah : Option(ptr(mut Arg)), fs : usize, fl : usize, src : ptr(u8)) -> Option(u64) {
  mut g := ah
  mut i : u64 = 0
  loop {
    match g {
      Some(gq) => {
        ga := deref(arg_p(gq))
        if is_var(ga.e, fs, fl, src) { return Option(u64).Some(i) }
        i += 1
        g = ga.next
      }
      None => { break }
    }
  }
  Option(u64).None
}

## How a closure is used as a VALUE. A direct call names it in the call node, so it is no such use.
pub Uses := struct {
  ## its uses as a value, and those of them that are an argument of a call
  values : usize, args : usize,
  ## the callee of the last such call, and the argument's place in it
  hs : usize, hl : usize, ap : usize,
  ## `dyn_over(ptr(mut f))` stands somewhere (FN-11); 0 or 1 keeps this word-tier struct.
  erased : usize,
}
## The arguments `ah` of a call of `[cs, cs+cl)`.
scan_args := fn(in out u : Uses, cs : usize, cl : usize, ah : Option(ptr(mut Arg)), fs : usize, fl : usize, src : ptr(u8)) {
  mut g := ah
  mut k : usize = 0
  loop {
    match g {
      Some(gq) => {
        ga := deref(arg_p(gq))
        if is_var(ga.e, fs, fl, src) {
          u.args += 1
          u.hs = cs
          u.hl = cl
          u.ap = k
        }
        if k == 0 and str_at((src + cs), cl) == "dyn_over" and is_addr_of(ga.e, fs, fl, src) { u.erased = 1 }
        k += 1
        g = ga.next
      }
      None => { break }
    }
  }
}
pub scan := fn(head : Option(ptr(mut Stmt)), val : ptr(Expr), fs : usize, fl : usize, na : ptr(mut rt::Arena), src : ptr(u8)) -> Uses {
  mut u := Uses(values = 0, args = 0, hs = 0, hl = 0, ap = 0, erased = 0)
  v := nodes(head, val, na)
  mut i : usize = 0
  while i < rt::vec_len(v) {
    e : ptr(Expr) = node_at(v, i)
    if is_var(e, fs, fl, src) { u.values += 1 }
    match deref(e) {
      Expr::Call(cs, cl, nargs, ah) => { scan_args(u, cs, cl, ah, fs, fl, src) }
      Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::StructLit
        | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit
        | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked
        | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => {}
    }
    i = i + 1
  }
  u
}

## The call `e`, naming `[cs, cs+cl)` and passing the captures after the `nargs` arguments `ah` it has. The
## nodes are linked by `parser`'s setters.
append_args := fn(e : ptr(Expr), cs : usize, cl : usize, nargs : usize, ah : Option(ptr(mut Arg)), names : ptr(rt::Vec), na : ptr(mut rt::Arena)) {
  n := rt::vec_len(deref(names))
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
## Pass the captures at every direct call of `f` = `[fs, fs+fl)`.
pub pass_at_calls := fn(head : Option(ptr(mut Stmt)), val : ptr(Expr), fs : usize, fl : usize, names : ptr(rt::Vec), na : ptr(mut rt::Arena), src : ptr(u8)) {
  v := nodes(head, val, na)
  mut i : usize = 0
  while i < rt::vec_len(v) {
    e : ptr(Expr) = node_at(v, i)
    match deref(e) {
      Expr::Call(cs, cl, nargs, ah) => {
        if str_at((src + cs), cl) == str_at((src + fs), fl) { append_args(e, cs, cl, nargs, ah, names, na) }
      }
      Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::StructLit
        | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit
        | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked
        | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => {}
    }
    i = i + 1
  }
}
## At the call of `H` = `[hs, hs+hl)` that `f` is handed to, call the clone `[ns, ns+nl)` and pass it the
## captures. Another call of `H` is left alone: it means the original.
pub pass_at_hof := fn(head : Option(ptr(mut Stmt)), val : ptr(Expr), hs : usize, hl : usize, fs : usize, fl : usize, ns : usize, nl : usize, names : ptr(rt::Vec), na : ptr(mut rt::Arena), src : ptr(u8)) {
  v := nodes(head, val, na)
  mut i : usize = 0
  while i < rt::vec_len(v) {
    e : ptr(Expr) = node_at(v, i)
    match deref(e) {
      Expr::Call(cs, cl, nargs, ah) => {
        if str_at((src + cs), cl) == str_at((src + hs), hl) {
          match arg_place(ah, fs, fl, src) {
            Some(p) => { append_args(e, ns, nl, nargs, ah, names, na) }
            None => {}
          }
        }
      }
      Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::StructLit
        | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit
        | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked
        | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => {}
    }
    i = i + 1
  }
}

## The name capture `k` goes by: `names` holds one `Expr.Var` node per capture.
pub name_at := fn(names : ptr(rt::Vec), k : usize) -> CSpan {
  nm := var_span(node_at(deref(names), k))
  if nm.n == 0 { panic("captures: a capture is named by a variable") }
  nm
}
push_name := fn(in out names : rt::Vec, s : usize, n : usize, na : ptr(mut rt::Arena)) {
  v := parser::newnode(na, Expr.Var(s, n))
  ## unchecked-ok: a node handle kept in a word vector, read back by `node_at`
  rt::vec_push(names, unchecked bitcast(usize, v))
}
## The captures under the names the source gives them.
pub own_names := fn(caps : ptr(rt::Vec), na : ptr(mut rt::Arena)) -> rt::Vec {
  n := rt::vec_len(deref(caps))
  mut names := rt::vec_cap(deref(na), n)
  for k in 0..n {
    pk := rt::vec_get(deref(caps), k)
    push_name(names, pk / 1024, pk % 1024, na)
  }
  names
}
## What the uses of the closure `f` = `[fs, fs+fl)`, built by the statement `at`, pass for each capture: the
## variable, or the copy bound after `at` when `needs_copy` says so.
pub copies := fn(at : ptr(mut Stmt), caps : ptr(rt::Vec), uses : Uses, fnpos : usize, body : Option(ptr(mut Stmt)), decls : rt::Vec, na : ptr(mut rt::Arena), eph : Option(ptr(mut Param)), src : ptr(u8)) -> rt::Vec {
  n := rt::vec_len(deref(caps))
  mut names := rt::vec_cap(deref(na), n)
  ## unchecked-ok: the source base, which a synthesized name's span is relative to (`d_iterfor_name`)
  src_int := unchecked bitcast(usize, src)
  mut last := at
  for k in 0..n {
    pk := rt::vec_get(deref(caps), k)
    s := pk / 1024
    l := pk % 1024
    b := binding(s, l, at, body, eph, na, src)
    if b.varies or hof_binds(s, l, uses, decls, na, src) {
      mut cl : usize = 0
      ## `fnpos` makes the name one of this closure, `k` one of this capture (`d_try_capture` takes 32 at most)
      cs := d_iterfor_name(na, src_int, "", "__cap", fnpos * 32 + k, ptr(cl))
      ast::synth_origin_mark(cs, s)
      if b.tl != 0 { ast::synth_type_mark(cs, b.ts, b.tl) }
      nst := parser::snode(na, Stmt.Assign(cs, cl, parser::newnode(na, Expr.Var(s, l)), stmt_next(last)))
      parser::set_stmt_next(na, last, Option.Some(nst))
      last = nst
      push_name(names, cs, cl, na)
    } else {
      push_name(names, s, l, na)
    }
  }
  names
}
## What the function binds the name to: whether it can stand for another value after the closure is built by `at`
## (the variable is mutable, or the name is bound twice and an inner scope may hide the captured one), and the
## type the binding writes, empty when it writes none.
Binding := struct { varies : bool, ts : usize, tl : usize }
binding := fn(s : usize, n : usize, at : ptr(mut Stmt), body : Option(ptr(mut Stmt)), eph : Option(ptr(mut Param)), na : ptr(mut rt::Arena), src : ptr(u8)) -> Binding {
  mut b := Binding(varies = false, ts = 0, tl = 0)
  mut binds : usize = 0
  mut p := eph
  loop {
    match p {
      Some(pq) => {
        pm := deref(param_p(pq))
        if str_at((src + pm.ns), pm.nl) == str_at((src + s), n) {
          if pm.pmode != 0 { b.varies = true }
          binds += 1
        }
        p = pm.next
      }
      None => { break }
    }
  }
  mut bound := rt::vec_cap(deref(na), 32)
  mut unhandled := false
  d_cap_locals(body, na, ptr(bound), ptr(unhandled))
  mut i : usize = 0
  while i < rt::vec_len(bound) {
    pk := rt::vec_get(bound, i)
    ns := pk / 1024
    if str_at((src + ns), pk % 1024) == str_at((src + s), n) {
      if ast::local_is_mut(src, ns) { b.varies = true }
      binds += 1
    }
    i = i + 1
  }
  if unhandled or binds != 1 { b.varies = true }
  lt := declared_type(s, n, at, body, src)
  b.ts = lt.s
  b.tl = lt.n
  b
}
## The type written on the declaration of `[s, s+n)` that is in scope at the statement `at` of `body`: a lambda is
## analyzed at its function's top level, so it is the last one before `at` there. Empty for a parameter.
declared_type := fn(s : usize, n : usize, at : ptr(mut Stmt), body : Option(ptr(mut Stmt)), src : ptr(u8)) -> ast::LocalTypeSpan {
  mut r := ast::LocalTypeSpan(s = 0, n = 0)
  mut st := body
  loop {
    match st {
      Some(sq) => {
        if sq == at { break }
        nm := assigned(sq)
        if nm.n != 0 and str_at((src + nm.s), nm.n) == str_at((src + s), n) and ast::assign_is_decl(src, nm.s, nm.n) {
          lt := ast::local_type_span(src, nm.s, nm.n)
          r = ast::LocalTypeSpan(s = lt.s, n = lt.n)
        }
        st = stmt_next(sq)
      }
      None => { break }
    }
  }
  r
}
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
## Is the closure handed to a function that binds the name `[s, s+n)` itself? The clone made of that function
## (`d_hof_specialize`) takes the capture as a parameter, which then must not go by that name.
hof_binds := fn(s : usize, n : usize, uses : Uses, decls : rt::Vec, na : ptr(mut rt::Arena), src : ptr(u8)) -> bool {
  if uses.args == 0 { return false }
  di := d_find_fn_decl(uses.hs, uses.hl, decls, src)
  if di == 0 { return false }
  hd := deref(decl_at(Decl, rt::vec_get(decls, di - 1)))
  if d_is_param(s, n, hd.params_head, na, src) { return true }
  mut hb := rt::vec_cap(deref(na), 32)
  mut unhandled := false
  d_cap_locals(hd.body_stmts, na, ptr(hb), ptr(unhandled))
  unhandled or d_cap_has(ptr(hb), s, n, src)
}

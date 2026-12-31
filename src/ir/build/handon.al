## selfhost::ir::build::handon — does a function hand a view on to one that takes the address of the elements?
##
## A legacy callee reads the pair behind an `in out s : Slice(T)`, so a call may give it the address of a local pair.
## The exception is a callee that passes the parameter on where the type is an alias of a view or `[T]` written out:
## that one takes the address of the elements (#2519), and only the legacy caller gives it. The answer here is `true`
## whenever the body has such a call, directly or in a function it hands a bare name to, and whenever it hands one to a
## function value, whose parameters are not known here; the caller then stays legacy.
(Decl, Expr, Stmt, Arg, Arm, Param) := ast
arg_p := ast::arg_p
param_p := ast::param_p
stmt_p := ast::stmt_p
stmt_next := ast::stmt_next

## How many calls deep the search follows a view; past it the answer is `true`.
HO_DEPTH : usize = 4

pub ib_hands_elems := fn(bp : ptr(mut IbB), in out a : rt::Arena, d : Decl) -> bool { ho_fn(bp, a, d, 0) }
## Does the callee `d` need the address of the elements for a parameter of the type `[s, s+n)`?
pub ib_wants_elems := fn(bp : ptr(mut IbB), in out a : rt::Arena, d : Decl, s : usize, n : usize) -> bool {
  src := ib_b_src(bp)
  str_at((src + s), 1) == "[" or lower::names_elems_alias(ib_b_decls(bp), src, s, n, a) or ib_hands_elems(bp, a, d)
}
ho_fn := fn(bp : ptr(mut IbB), in out a : rt::Arena, d : Decl, dep : usize) -> bool {
  if dep > HO_DEPTH { return true }
  ho_stmts(bp, a, d, dep, d.body_stmts) or ho_expr(bp, a, d, dep, d.value)
}
## Is the argument `e` a type that names a view by an alias, or `[T]`?
ho_elems_type := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr)) -> bool {
  match deref(e) {
    Expr::ArrayLit(nel, eh) => { nel == 1 }
    Expr::Var(s, n) => { lower::names_elems_alias(ib_b_decls(bp), ib_b_src(bp), s, n, a) }
    Expr::Num | Expr::BoolLit | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit | Expr::Field
      | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::Index | Expr::Try
      | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast
      | Expr::Loop => { false }
  }
}
## Is `e` a bare name, `unchecked` or behind a pointer just taken to it included?
ho_bare := fn(e : ptr(Expr)) -> bool {
  match deref(e) {
    Expr::Var(s, n) => { true }
    Expr::Unchecked(inner) => { ho_bare(inner) }
    Expr::Deref(inner) => { ho_bare(inner) }
    Expr::AddrOf(inner) => { ho_bare(inner) }
    Expr::Num | Expr::BoolLit | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit | Expr::Field
      | Expr::EnumLit | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try
      | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Lambda | Expr::FnRef | Expr::Bitcast
      | Expr::Loop => { false }
  }
}
ho_any_bare := fn(ah : Option(ptr(mut Arg))) -> bool {
  mut g : Option(ptr(mut Arg)) = ah
  loop {
    match g {
      Some(gq) => {
        ga := deref(arg_p(gq))
        if ho_bare(ga.e) { return true }
        g = ga.next
      }
      None => { break }
    }
  }
  false
}
## The call `[cs, cs+cl)(ah)` in the body of `d`: does it, or what it calls with a bare name, take the elements?
ho_call := fn(bp : ptr(mut IbB), in out a : rt::Arena, d : Decl, dep : usize, cs : usize, cl : usize, ah : Option(ptr(mut Arg))) -> bool {
  if cl == 0 or ast::ecallee_is(cs) { return ho_any_bare(ah) }
  mut gen := false
  mut di : u64 = 0
  ce : IbCallee = ib_callee(bp, a, cs, cl)
  match ce { CeFn(x) => { di = x }; CeGen(g) => { di = g; gen = true }; CeNo(c) => { return not ib_scalar_name(ib_b_src(bp), cs, cl) and ho_any_bare(ah) } }
  cd : Decl = deref(ib_decl_ptr(ib_b_decls(bp), usize(di)))
  mut bare := false
  mut g : Option(ptr(mut Arg)) = ah
  loop {
    match g {
      Some(gq) => {
        ga := deref(arg_p(gq))
        if gen and ho_elems_type(bp, a, ga.e) { return true }
        if ho_bare(ga.e) { bare = true }
        g = ga.next
      }
      None => { break }
    }
  }
  if not bare or cd.name_start == d.name_start { return false }
  mut views := gen
  mut pp := cd.params_head
  loop {
    match pp {
      Some(pq) => {
        pm : Param = deref(param_p(pq))
        if pm.tl != 0 {
          if lower::names_elems_alias(ib_b_decls(bp), ib_b_src(bp), pm.ts, pm.tl, a) { return true }
          if lower_layout::view_elem_span(ib_b_src(bp), pm.ts, pm.tl).n != 0 { views = true }
        }
        pp = pm.next
      }
      None => { break }
    }
  }
  views and ho_fn(bp, a, cd, dep + 1)
}
ho_args := fn(bp : ptr(mut IbB), in out a : rt::Arena, d : Decl, dep : usize, ah : Option(ptr(mut Arg))) -> bool {
  mut g : Option(ptr(mut Arg)) = ah
  loop {
    match g {
      Some(gq) => {
        ga := deref(arg_p(gq))
        if ho_expr(bp, a, d, dep, ga.e) { return true }
        g = ga.next
      }
      None => { break }
    }
  }
  false
}
ho_arms := fn(bp : ptr(mut IbB), in out a : rt::Arena, d : Decl, dep : usize, arms : Option(ptr(mut Arm))) -> bool {
  mut g : Option(ptr(mut Arm)) = arms
  loop {
    match g {
      Some(gq) => {
        arm := deref(ast::arm_p(gq))
        if ho_stmts(bp, a, d, dep, arm.body_stmts) or ho_expr(bp, a, d, dep, arm.body) { return true }
        g = arm.next
      }
      None => { break }
    }
  }
  false
}
ho_expr := fn(bp : ptr(mut IbB), in out a : rt::Arena, d : Decl, dep : usize, e : ptr(Expr)) -> bool {
  if not ir::expr_present(e) { return false }
  match deref(e) {
    Expr::Call(cs, cl, na, ah) => { ho_call(bp, a, d, dep, cs, cl, ah) or ho_args(bp, a, d, dep, ah) }
    Expr::Bin(op, l, r) => { ho_expr(bp, a, d, dep, l) or ho_expr(bp, a, d, dep, r) }
    Expr::If(c, t, x) => { ho_expr(bp, a, d, dep, c) or ho_expr(bp, a, d, dep, t) or ho_expr(bp, a, d, dep, x) }
    Expr::Match(scr, arms) => { ho_expr(bp, a, d, dep, scr) or ho_arms(bp, a, d, dep, arms) }
    Expr::StructLit(ss, sl, nf, fh) => { ho_args(bp, a, d, dep, fh) }
    Expr::EnumLit(es, el, vs, vl, np, ph) => { ho_args(bp, a, d, dep, ph) }
    Expr::ArrayLit(nel, eh) => { ho_args(bp, a, d, dep, eh) }
    Expr::Field(b, fs, fl) => { ho_expr(bp, a, d, dep, b) }
    Expr::AddrOf(p) => { ho_expr(bp, a, d, dep, p) }
    Expr::Deref(p) => { ho_expr(bp, a, d, dep, p) }
    Expr::Try(p) => { ho_expr(bp, a, d, dep, p) }
    Expr::Unchecked(p) => { ho_expr(bp, a, d, dep, p) }
    Expr::Bitcast(p, ts, tl) => { ho_expr(bp, a, d, dep, p) }
    Expr::Index(b, i) => { ho_expr(bp, a, d, dep, b) or ho_expr(bp, a, d, dep, i) }
    Expr::CompField(b, i) => { ho_expr(bp, a, d, dep, b) or ho_expr(bp, a, d, dep, i) }
    Expr::Slice(b, lo, hi) => { ho_expr(bp, a, d, dep, b) or ho_expr(bp, a, d, dep, lo) or ho_expr(bp, a, d, dep, hi) }
    Expr::Loop(b) => { ho_stmts(bp, a, d, dep, b) }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::StrLit | Expr::FloatLit | Expr::Lambda | Expr::FnRef => { false }
  }
}
ho_stmts := fn(bp : ptr(mut IbB), in out a : rt::Arena, d : Decl, dep : usize, head : Option(ptr(mut Stmt))) -> bool {
  mut h : Option(ptr(mut Stmt)) = head
  loop {
    match h {
      Some(hq) => {
        if ho_stmt(bp, a, d, dep, hq) { return true }
        h = stmt_next(hq)
      }
      None => { break }
    }
  }
  false
}
ho_stmt := fn(bp : ptr(mut IbB), in out a : rt::Arena, d : Decl, dep : usize, h : ptr(mut Stmt)) -> bool {
  st := deref(stmt_p(Stmt, h))
  match st {
    Stmt::Assign(ns, nl, v, nx) => { ho_expr(bp, a, d, dep, v) }
    Stmt::While(c, b, nx) => { ho_expr(bp, a, d, dep, c) or ho_stmts(bp, a, d, dep, b) }
    Stmt::FieldAssign(bns, bnl, fns, fnl, fv, nx) => { ho_expr(bp, a, d, dep, fv) }
    Stmt::Return(rv, nx) => { ho_expr(bp, a, d, dep, rv) }
    Stmt::If(c, th, el, nx) => { ho_expr(bp, a, d, dep, c) or ho_stmts(bp, a, d, dep, th) or ho_stmts(bp, a, d, dep, el) }
    Stmt::For(fns, fnl, lo, hi, b, nx) => { ho_expr(bp, a, d, dep, lo) or ho_expr(bp, a, d, dep, hi) or ho_stmts(bp, a, d, dep, b) }
    Stmt::DerefAssign(p, v, nx) => { ho_expr(bp, a, d, dep, p) or ho_expr(bp, a, d, dep, v) }
    Stmt::FieldPathAssign(p, v, nx) => { ho_expr(bp, a, d, dep, p) or ho_expr(bp, a, d, dep, v) }
    Stmt::IndexAssign(b, i, v, nx) => { ho_expr(bp, a, d, dep, b) or ho_expr(bp, a, d, dep, i) or ho_expr(bp, a, d, dep, v) }
    Stmt::IndexFieldAssign(b, i, fs, fl, v, nx) => { ho_expr(bp, a, d, dep, b) or ho_expr(bp, a, d, dep, i) or ho_expr(bp, a, d, dep, v) }
    Stmt::Loop(b, nx) => { ho_stmts(bp, a, d, dep, b) }
    Stmt::Unchecked(b, nx) => { ho_stmts(bp, a, d, dep, b) }
    Stmt::Break(v, bd, nx) => { ho_expr(bp, a, d, dep, v) }
    Stmt::ExprStmt(e, nx) => { ho_expr(bp, a, d, dep, e) }
    Stmt::Match(scr, arms, nx) => { ho_expr(bp, a, d, dep, scr) or ho_arms(bp, a, d, dep, arms) }
    Stmt::AllocWith(e, b, nx) => { ho_expr(bp, a, d, dep, e) or ho_stmts(bp, a, d, dep, b) }
    Stmt::CompForRange(vs, vl, lo, hi, b, nx) => { ho_stmts(bp, a, d, dep, b) }
    Stmt::CompFor(vs, vl, iv, b, nx) => { ho_stmts(bp, a, d, dep, b) }
    Stmt::CompIf(c, th, el, nx) => { ho_stmts(bp, a, d, dep, th) or ho_stmts(bp, a, d, dep, el) }
    Stmt::CompMatch(scr, arms, nx) => { ho_arms(bp, a, d, dep, arms) }
    Stmt::Continue => { false }
  }
}

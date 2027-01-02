## selfhost::lower::fnuse — WHICH `@abi(c)` FUNCTIONS THE PROGRAM USES AS VALUES (#1992).
##
## A function value is a code address and does not say that its function has C's convention, so a call through one
## places a struct as between two functions of this compiler: a two-word result in %rax and %rdx whatever its
## words hold. `lower::abi_c` places the structs of a function that nobody takes the value of by C's classes, and
## every other one by the older rule, which such a call was built for: a word for each field, in an SSE register
## only for a field spelled `f64` or `f32`, and refused otherwise. It asks here, so a definition, its calls by
## name and both emitters have one answer.
##
## A value is any mention other than as the callee of a call by name: assigned, passed, stored, returned, handed to
## C. C may give the address back, so a callback is no exception. Every body and initial value of the program is
## read once before any function is emitted, reachable or not; a name is resolved as the emitters resolve it, in
## its scope.
##
## C can also take the address of an `@export` function by its symbol and hand it back, and then the program
## names no value. So an `@export` function counts as used wherever the program calls through a function value
## with as many arguments as it has parameters. A call is taken for one when its name is a local, a module
## value that is not another name of a function, or a field (`t.h(x)` is read as `h(t, x)`), and when argument 0
## is the callee itself (`fs[i](x)`). Only the number is compared, which no alias, brand or instance changes.
##
## A CHILD module under MOD-12: a name it does not import is `lower.al`'s own, through the ancestor chain.
(Arg, Arm, Bind, Decl, Expr, Param, Stmt) := ast
arg_p := ast::arg_p
arm_p := ast::arm_p
param_p := ast::param_p
stmt_p := ast::stmt_p

## The functions used as values, each by the place of its declaration's name, and the local names visible where the
## walk is, two words each. None in a program without an `@abi(c)` function, where nothing is asked.
mut FU_USED : Option(ptr(mut ir::WBuf)) = Option(ptr(mut ir::WBuf)).None
mut FU_SCOPE : Option(ptr(mut ir::WBuf)) = Option(ptr(mut ir::WBuf)).None
## The numbers of arguments the program passes through a function value.
mut FU_ARITY : Option(ptr(mut ir::WBuf)) = Option(ptr(mut ir::WBuf)).None
## The arena they grow in.
mut FU_AR : Option(ptr(mut rt::Arena)) = Option(ptr(mut rt::Arena)).None

fu_add := fn(w : ptr(mut ir::WBuf), x : usize) {
  match FU_AR { Some(ar) => { q := ir::wb_push(w, deref(ar), x) }; None => {} }
}

## What a walk reads: the declarations, the source, and the module the names stand in.
FuAt := struct { decls : ptr(rt::Vec), src : ptr(u8), ms : usize, ml : usize }

## Read the program `decls`, whose AST lives on in `ar`.
pub fu_read := fn(decls : ptr(rt::Vec), src : ptr(u8), ar : ptr(mut rt::Arena)) {
  FU_USED = Option(ptr(mut ir::WBuf)).None
  FU_SCOPE = Option(ptr(mut ir::WBuf)).None
  FU_ARITY = Option(ptr(mut ir::WBuf)).None
  cnt := rt::vec_len(deref(decls))
  mut any := false
  for i in 0..cnt {
    d : Decl = deref(lower_ctx::decl_get(decls, i))
    if d.is_fn and callee_is_abi_c(src, d.name_start, d.name_len) { any = true }
  }
  if not any { return }
  FU_AR = Option(ptr(mut rt::Arena)).Some(ar)
  FU_USED = Option(ptr(mut ir::WBuf)).Some(ir::wb_new(deref(ar), 8))
  FU_SCOPE = Option(ptr(mut ir::WBuf)).Some(ir::wb_new(deref(ar), 64))
  FU_ARITY = Option(ptr(mut ir::WBuf)).Some(ir::wb_new(deref(ar), 16))
  for i in 0..cnt {
    d : Decl = deref(lower_ctx::decl_get(decls, i))
    w := FuAt(decls = decls, src = src, ms = d.mod_start, ml = d.mod_len)
    ## `g := f` is another name of `f`, and a use of it is asked about where it stands (`fu_alias`).
    if not fu_is_alias(src, d) {
      fu_bind_params(d)
      fu_stmts(w, d.body_stmts)
      fu_expr(w, d.value)
      fu_leave(0)
    }
  }
  for i in 0..cnt {
    d : Decl = deref(lower_ctx::decl_get(decls, i))
    exported := d.is_fn and export_name(src, d.name_start, d.name_len).n != 0
    if exported and callee_is_abi_c(src, d.name_start, d.name_len) and fu_arity_called(fu_params(d)) { fu_mark(FuAt(decls = decls, src = src, ms = d.mod_start, ml = d.mod_len), i) }
  }
}
## Whether `d` is `g := f`, one more name of what `f` names.
fu_is_alias := fn(src : ptr(u8), d : Decl) -> bool {
  if d.is_fn or d.kind != lower_layout::DECL_KIND_VALUE { return false }
  if d.ret_tl != 0 { return true }
  ir::expr_present(d.value) and fu_name(d.value).n != 0 and not ast::local_is_mut(src, d.name_start) and ast::local_type_span(src, d.name_start, d.name_len).n == 0
}
## The name that `e` is, 0/0 for anything else.
fu_name := fn(e : ptr(Expr)) -> CSpan { v := driver::d_var_span(e) ; CSpan(s = v.s, n = v.n) }

fu_expr := fn(w : FuAt, e : ptr(Expr)) {
  if not ir::expr_present(e) { return }
  match deref(e) {
    Expr::Num | Expr::BoolLit | Expr::FloatLit | Expr::StrLit | Expr::FnRef => {}
    Expr::Var(s, n) => { fu_value(w, s, n) }
    Expr::Bin(op, l, r) => { fu_expr(w, l); fu_expr(w, r) }
    Expr::If(c, t, f) => { fu_expr(w, c); fu_expr(w, t); fu_expr(w, f) }
    Expr::Match(sc, ah) => { fu_expr(w, sc); fu_arms(w, ah) }
    ## the callee is no value here, called by its name or through one
    Expr::Call(cs, cl, na, ah) => { fu_call(w, cs, cl, na); fu_args(w, ah) }
    Expr::StructLit(cs, cl, nf, fh) => { fu_args(w, fh) }
    Expr::Field(b, fs, fl) => { fu_expr(w, b) }
    ## `f.apply(x)` is written so too, and passes `f`
    Expr::EnumLit(es, el, vs, vl, np, ph) => {
      if fu_is_field(w, vs, vl) { fu_arity_add(np) }
      fu_value(w, es, el)
      fu_args(w, ph)
    }
    Expr::AddrOf(x) => { fu_expr(w, x) }
    Expr::Deref(x) => { fu_expr(w, x) }
    Expr::ArrayLit(nel, eh) => { fu_args(w, eh) }
    Expr::Index(b, ix) => { fu_expr(w, b); fu_expr(w, ix) }
    Expr::Try(x) => { fu_expr(w, x) }
    Expr::Slice(b, lo, hi) => { fu_expr(w, b); fu_expr(w, lo); fu_expr(w, hi) }
    Expr::CompField(b, f) => { fu_expr(w, b); fu_expr(w, f) }
    Expr::Unchecked(x) => { fu_expr(w, x) }
    Expr::Lambda(fp, ph, rs, rn, b, v) => {
      vis := fu_enter()
      fu_stmts(w, b)
      fu_expr(w, v)
      fu_leave(vis)
    }
    Expr::Bitcast(x, ts, tl) => { fu_expr(w, x) }
    Expr::Loop(b) => { fu_block(w, b) }
  }
}
fu_args := fn(w : FuAt, ah : Option(ptr(mut Arg))) {
  mut g := ah
  loop {
    match g {
      Some(gq) => { ga := deref(arg_p(gq)); fu_expr(w, ga.e); g = ga.next }
      None => { break }
    }
  }
}
fu_arms := fn(w : FuAt, ah : Option(ptr(mut Arm))) {
  mut g := ah
  loop {
    match g {
      Some(gq) => {
        am := deref(arm_p(gq))
        vis := fu_enter()
        fu_bind_arm(am.binds_head)
        fu_stmts(w, am.body_stmts)
        fu_expr(w, am.body)
        fu_leave(vis)
        g = am.next
      }
      None => { break }
    }
  }
}
fu_block := fn(w : FuAt, b : Option(ptr(mut Stmt))) {
  vis := fu_enter()
  fu_stmts(w, b)
  fu_leave(vis)
}
## The body of a loop over `[vs, vs + vl)`.
fu_loop := fn(w : FuAt, vs : usize, vl : usize, b : Option(ptr(mut Stmt))) {
  vis := fu_enter()
  fu_bind(vs, vl)
  fu_stmts(w, b)
  fu_leave(vis)
}
## A statement list, whose names stay visible to the value behind it; its caller ends their scope.
fu_stmts := fn(w : FuAt, head : Option(ptr(mut Stmt))) {
  mut s := head
  loop {
    match s {
      Some(sq) => {
        match deref(stmt_p(Stmt, sq)) {
          ## the name is visible behind its declaration
          Stmt::Assign(ns, nl, v, nx) => { fu_expr(w, v); fu_bind(ns, nl) }
          Stmt::While(c, b, nx) => { fu_expr(w, c); fu_block(w, b) }
          Stmt::FieldAssign(bs, bl, fs, fl, v, nx) => { fu_expr(w, v) }
          Stmt::Return(v, nx) => { fu_expr(w, v) }
          Stmt::If(c, t, f, nx) => { fu_expr(w, c); fu_block(w, t); fu_block(w, f) }
          Stmt::Match(sc, ah, nx) => { fu_expr(w, sc); fu_arms(w, ah) }
          Stmt::For(vs, vl, lo, hi, b, nx) => { fu_expr(w, lo); fu_expr(w, hi); fu_loop(w, vs, vl, b) }
          Stmt::DerefAssign(p, v, nx) => { fu_expr(w, p); fu_expr(w, v) }
          Stmt::IndexAssign(b, ix, v, nx) => { fu_expr(w, b); fu_expr(w, ix); fu_expr(w, v) }
          Stmt::IndexFieldAssign(b, ix, fs, fl, v, nx) => { fu_expr(w, b); fu_expr(w, ix); fu_expr(w, v) }
          Stmt::FieldPathAssign(pl, v, nx) => { fu_expr(w, pl); fu_expr(w, v) }
          Stmt::Loop(b, nx) => { fu_block(w, b) }
          Stmt::Break(v, bd, nx) => { fu_expr(w, v) }
          Stmt::Continue(cd, nx) => {}
          Stmt::ExprStmt(e, nx) => { fu_expr(w, e) }
          Stmt::CompIf(c, t, f, nx) => { fu_expr(w, c); fu_block(w, t); fu_block(w, f) }
          Stmt::CompFor(vs, vl, iv, b, nx) => { fu_loop(w, vs, vl, b) }
          Stmt::CompMatch(sc, ah, nx) => { fu_expr(w, sc); fu_arms(w, ah) }
          Stmt::CompForRange(vs, vl, lo, hi, b, nx) => { fu_expr(w, lo); fu_expr(w, hi); fu_loop(w, vs, vl, b) }
          Stmt::Unchecked(b, nx) => { fu_block(w, b) }
          Stmt::AllocWith(x, b, nx) => { fu_expr(w, x); fu_block(w, b) }
        }
        s = stmt_next(sq)
      }
      None => { break }
    }
  }
}

## ── the scopes of the walk (Declarations §5, §6.1) ──
## How many words of names are visible; `fu_leave` of that count ends the scopes opened since.
fu_enter := fn() -> usize { match FU_SCOPE { Some(w) => { ir::wb_len(w) }; None => { 0 } } }
fu_leave := fn(mark : usize) { match FU_SCOPE { Some(w) => { deref(w).len = mark }; None => {} } }
fu_bind := fn(s : usize, n : usize) { match FU_SCOPE { Some(w) => { fu_add(w, s); fu_add(w, n) }; None => {} } }
fu_bind_params := fn(d : Decl) {
  mut p := d.params_head
  loop {
    match p {
      Some(pq) => { pm := deref(param_p(pq)); fu_bind(pm.ns, pm.nl); p = pm.next }
      None => { break }
    }
  }
}
fu_bind_arm := fn(head : Option(ptr(mut Bind))) {
  mut b := head
  loop {
    match b {
      Some(q) => { fu_bind(ast::bnd_ns(q), ast::bnd_nl(q)); b = ast::bnd_next(q) }
      None => { break }
    }
  }
}
fu_is_local := fn(src : ptr(u8), s : usize, n : usize) -> bool {
  match FU_SCOPE {
    Some(w) => {
      mut i : usize = 0
      while i < ir::wb_len(w) {
        if lower_ctx::streq(src, ir::wb_get(w, i), ir::wb_get(w, i + 1), s, n) { return true }
        i = i + 2
      }
      false
    }
    None => { false }
  }
}

## The call of `[s, s + n)` with `na` arguments: every way it can be a call through a function value counts.
fu_call := fn(w : FuAt, s : usize, n : usize, na : usize) {
  ## the name of a callee expression is borrowed from its root; argument 0 is the callee
  if ast::ecallee_is(s) {
    if na > 0 { fu_arity_add(na - 1) }
    return
  }
  g := gref_split(w.src, s, n)
  ## a field of a function type erases its receiver
  if na > 0 and fu_is_field(w, g.ns, g.nl) { fu_arity_add(na - 1) }
  if not g.qual and fu_is_local(w.src, s, n) {
    fu_arity_add(na)
    return
  }
  ## whatever function has that name too, for the two may stand in different modules
  if fu_names_value(w, g) { fu_arity_add(na) }
}
## Whether some module value is called `g`, other than one more name of a function.
fu_names_value := fn(w : FuAt, g : GRefSpan) -> bool {
  for i in 0..rt::vec_len(deref(w.decls)) {
    d : Decl = deref(lower_ctx::decl_get(w.decls, i))
    value := not d.is_fn and d.kind == lower_layout::DECL_KIND_VALUE
    if value and lower_ctx::streq(w.src, d.name_start, d.name_len, g.ns, g.nl) and not fu_ends_in_fn(w, d, 0) { return true }
  }
  false
}
## Whether the names that `d` is another name of end in a function.
fu_ends_in_fn := fn(w : FuAt, d : Decl, depth : usize) -> bool {
  if depth > 8 or not fu_is_alias(w.src, d) { return false }
  mut s := d.ret_ts
  mut n := d.ret_tl
  if n == 0 {
    v := fu_name(d.value)
    s = v.s
    n = v.n
  }
  di := resolve_callee_idx(w.decls, w.src, s, n, d.mod_start, d.mod_len)
  if di < 0 { return false }
  t : Decl = deref(lower_ctx::decl_get(w.decls, usize(di)))
  t.is_fn or fu_ends_in_fn(w, t, depth + 1)
}
## Whether a type declares a member called `[s, s + n)`.
fu_is_field := fn(w : FuAt, s : usize, n : usize) -> bool {
  for i in 0..rt::vec_len(deref(w.decls)) {
    mut f := (deref(lower_ctx::decl_get(w.decls, i))).fields_head
    loop {
      match f {
        Some(fq) => {
          fd := deref(ast::fld_p(fq))
          if lower_ctx::streq(w.src, fd.ns, fd.nl, s, n) { return true }
          f = fd.next
        }
        None => { break }
      }
    }
  }
  false
}
fu_arity_add := fn(k : usize) {
  if fu_arity_called(k) { return }
  match FU_ARITY { Some(a) => { fu_add(a, k) }; None => {} }
}
## Whether the program passes `k` arguments through a function value.
fu_arity_called := fn(k : usize) -> bool {
  match FU_ARITY {
    Some(a) => {
      for i in 0..ir::wb_len(a) { if ir::wb_get(a, i) == k { return true } }
      false
    }
    None => { false }
  }
}
## How many parameters `d` has.
fu_params := fn(d : Decl) -> usize {
  mut p := d.params_head
  mut k : usize = 0
  loop {
    match p {
      Some(pq) => { k += 1; p = (deref(param_p(pq))).next }
      None => { break }
    }
  }
  k
}

## The name `[s, s + n)` stands as a value.
fu_value := fn(w : FuAt, s : usize, n : usize) {
  if n == 0 { return }
  ## A path never names a local.
  if gref_split(w.src, s, n).qual or not fu_is_local(w.src, s, n) { fu_target(w, s, n, 0) }
}
## The function the name `[s, s + n)` of the module of `w` is, directly or through `depth` other names.
fu_target := fn(w : FuAt, s : usize, n : usize, depth : usize) {
  g := gref_split(w.src, s, n)
  if not g.qual {
    di := resolve_callee_idx(w.decls, w.src, s, n, w.ms, w.ml)
    if di >= 0 { fu_mark(w, usize(di)) } else { fu_alias(w, g, depth) }
    return
  }
  ## The two emitters read the head of a path differently (`mark_qualified_name`), so both answers count.
  pn := g.ns + g.nl - g.ms
  di := resolve_callee_idx(w.decls, w.src, g.ms, pn, w.ms, w.ml)
  hi := qual_callee_by_hop(w.decls, w.src, g.ms, pn, w.ms, w.ml)
  if di >= 0 { fu_mark(w, usize(di)) }
  if hi >= 0 { fu_mark(w, usize(hi)) }
  if di < 0 and hi < 0 { fu_alias(w, g, depth) }
}
## The name `g` of no function: where it is another name of one, the value is that function's.
fu_alias := fn(w : FuAt, g : GRefSpan, depth : usize) {
  ## a circle of names ends somewhere
  if depth > 8 { return }
  for i in 0..rt::vec_len(deref(w.decls)) {
    d : Decl = deref(lower_ctx::decl_get(w.decls, i))
    seen := lower_ctx::streq(w.src, d.name_start, d.name_len, g.ns, g.nl) and (g.qual or mod_anc_rank_from(w.src, d.mod_start, d.mod_len, w.ms, w.ml) >= 0)
    if seen and fu_is_alias(w.src, d) {
      at := FuAt(decls = w.decls, src = w.src, ms = d.mod_start, ml = d.mod_len)
      if d.ret_tl != 0 { fu_target(at, d.ret_ts, d.ret_tl, depth + 1) } else { v := fu_name(d.value) ; fu_target(at, v.s, v.n, depth + 1) }
    }
  }
}
## Function `i` is used as a value, and with it every member of its overload set, for the name does not say which
## one, and every declaration of its symbol, as an `@extern` of this program's own `@export`.
fu_mark := fn(w : FuAt, i : usize) {
  d : Decl = deref(lower_ctx::decl_get(w.decls, i))
  if fu_used(d) { return }
  match FU_USED { Some(u) => { fu_add(u, d.name_start) }; None => {} }
  y := fu_symbol(w.src, d)
  for k in 0..rt::vec_len(deref(w.decls)) {
    z := fu_symbol(w.src, deref(lower_ctx::decl_get(w.decls, k)))
    linked := y.n != 0 and lower_ctx::streq(w.src, y.s, y.n, z.s, z.n)
    if linked or overload_member(w.decls, w.src, d, k) { fu_mark(w, k) }
  }
}
## The symbol outside the program that `d` names or is known by; 0/0 for none.
fu_symbol := fn(src : ptr(u8), d : Decl) -> CSpan {
  if d.name_len == 0 { return CSpan(s = 0, n = 0) }
  x := extern_symbol(src, d.name_start, d.name_len)
  if x.n != 0 { return x }
  export_name(src, d.name_start, d.name_len)
}
## Whether the program uses the function `d` as a value, or may call it through one that C handed back.
pub fu_used := fn(d : Decl) -> bool {
  match FU_USED {
    Some(u) => {
      for i in 0..ir::wb_len(u) { if ir::wb_get(u, i) == d.name_start { return true } }
      false
    }
    None => { false }
  }
}

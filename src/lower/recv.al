## selfhost::lower::recv — THE RECEIVER'S FUNCTION AMONG NAMESAKES (#2379). Two modules may each declare a
## generic type of one name and a function of one name on it (`Box(T)` and `id(T, b : Box(T))` in `b` and in
## `z`). `v.id()` is the function whose first parameter is the type of `v` (Functions §1.4, FN-7), and that
## type is a declaration, not a text. The resolvers of `lower.al` compare the text, so the function declared
## last answered for every such type. `collect_program` asks here before any instance is collected or checked:
## the call is written out with the path of the function it means, and all that follows reads that path.
##
## A CHILD module under MOD-12: a name it does not import is `lower.al`'s own, through the ancestor chain.
arg_p := ast::arg_p
param_p := ast::param_p
(Arg, Decl, Expr, Param, Stmt) := ast
(CSpan, arg_expr_at, var_name_span) := lower_ctx
(base_type_name, typearg_at) := lower_layout

## The type of a receiver as text: its span, and the generic call whose declared result it is, when the type
## arguments in it are that callee's own parameters. `n == 0`: not read.
RecvTy := struct { s : usize, n : usize, call : Option(ptr(Expr)) }
recv_ty_none := fn() -> RecvTy { RecvTy(s = 0, n = 0, call = Option(ptr(Expr)).None) }
recv_ty_at := fn(s : usize, n : usize) -> RecvTy { RecvTy(s = s, n = n, call = Option(ptr(Expr)).None) }

## The type of the receiver `e` in the function `fill_program` is walking: a parameter's, a local's
## annotation, or the one its initialiser has; a call's declared result; a field's declared type. Pointers
## stay in the span (`type_behind_ptrs` takes them off).
recv_ty_of := fn(e : ptr(Expr), decls : ptr(rt::Vec), src : ptr(u8), ms : usize, ml : usize, a : rt::Arena, depth : usize) -> RecvTy {
  if depth > 8 { return recv_ty_none() }
  match deref(e) {
    Expr::Var(s, n) => {
      if ast::span_is_synthetic(s) { return recv_ty_none() }
      b : Option(UfcsBind) = ufcs_scope_body(FILL_FN_BODY, FILL_FN_TAIL, s, n, src)
      match b {
        Some(x) => {
          match x {
            UfcsBind::Outer => {
              p := recv_full_in(e, Option(ptr(mut Stmt)).None, FILL_FN_PARAMS, decls, src, a)
              recv_ty_at(p.s, p.n)
            }
            UfcsBind::Typed(ts, tn) => { recv_ty_at(ts, tn) }
            UfcsBind::Init(v) => { recv_ty_of(v, decls, src, ms, ml, a, depth + 1) }
            UfcsBind::Unread => { recv_ty_none() }
          }
        }
        None => { recv_ty_none() }
      }
    }
    Expr::Call(cs, cl, na, ah) => {
      mut ci := generic_decl_of(decls, src, cs, cl, ms, ml, na, ah, a)
      if ci < 0 { ci = resolve_callee_idx(decls, src, cs, cl, ms, ml) }
      if ci < 0 { return recv_ty_none() }
      d := deref(lower_ctx::decl_get(decls, usize(ci)))
      mut c := Option(ptr(Expr)).None
      if d.is_generic { c = Option(ptr(Expr)).Some(e) }
      RecvTy(s = d.ret_ts, n = d.ret_tl, call = c)
    }
    Expr::StructLit(cs, cl, nf, fh) => { recv_ty_at(cs, cl) }
    Expr::Field(b, fs, fl) => {
      r := recv_ty_of(b, decls, src, ms, ml, a, depth + 1)
      if r.n == 0 { return r }
      t := lower_layout::type_behind_ptrs(src, r.s, r.n)
      h := base_type_name(src, t.s, t.n)
      p := lower_layout::type_path_whole(src, h.s, h.n)
      f := field_type_span(decls, src, p.s, p.n, fs, fl, a)
      RecvTy(s = f.s, n = f.n, call = r.call)
    }
    Expr::AddrOf(x) => { recv_ty_of(x, decls, src, ms, ml, a, depth + 1) }
    Expr::Deref(x) => { recv_ty_of(x, decls, src, ms, ml, a, depth + 1) }
    Expr::Unchecked(x) => { recv_ty_of(x, decls, src, ms, ml, a, depth + 1) }
    Expr::Num | Expr::BoolLit | Expr::Bin | Expr::If | Expr::Match | Expr::EnumLit | Expr::StrLit
      | Expr::ArrayLit | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField
      | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => { recv_ty_none() }
  }
}

## The declaration that the first value parameter of the generic `i` has the type of, when a call of `nargs`
## values can leave all its type arguments out. None for any other declaration.
omitted_self_decl := fn(decls : ptr(rt::Vec), src : ptr(u8), i : usize, nargs : usize, a : rt::Arena) -> Option(usize) {
  none := Option(usize).None
  d := deref(lower_ctx::decl_get(decls, i))
  if not d.is_generic or d.kind != lower_layout::DECL_KIND_FN or d.arity <= nargs { return none }
  if d.arity != nargs + tparam_count(decls, i64(i), src, a) { return none }
  match self_param(src, d) {
    Some(pq) => {
      pm := deref(param_p(pq))
      lower_layout::type_head_decl(decls, src, pm.ts, pm.tl)
    }
    None => { none }
  }
}
## The first value parameter of `d`.
self_param := fn(src : ptr(u8), d : Decl) -> Option(ptr(mut Param)) {
  mut p := d.params_head
  loop {
    match p {
      Some(pq) => {
        pm := deref(param_p(pq))
        if str_at((src + pm.ts), pm.tl) != "type" { return p }
        p = pm.next
      }
      None => { break }
    }
  }
  p
}

## The functions a call of the name `nm` with `nargs` values may mean, seen from the receiver type `rd`
## (the index of its declaration + 1, 0 = not known): the one on that type, how many there are, and
## whether two of them are on two types of one name, or on one that shares its name with `rd`, and whether one
## takes any type (`f := fn(T : type, v : T)`), or one that is not read.
Namesakes := struct { hit : usize, hits : usize, twins : bool, open : bool }
namesakes_of := fn(decls : ptr(rt::Vec), src : ptr(u8), nm : CSpan, nargs : usize, rd : usize, a : rt::Arena) -> Namesakes {
  mut r := Namesakes(hit = 0, hits = 0, twins = false, open = false)
  cnt := rt::vec_len(deref(decls))
  th := name_hash(src, nm.s, nm.n)
  je := dni_hi(cnt, th)
  mut j := dni_lo(cnt, th)
  mut first : usize = 0
  while j < je {
    i := dni_at(cnt, j)
    j += 1
    if dnh_skip(cnt, i, th) == false {
      d := deref(lower_ctx::decl_get(decls, i))
      if d.is_generic and d.arity > nargs and lower_ctx::streq(src, d.name_start, d.name_len, nm.s, nm.n) {
        match omitted_self_decl(decls, src, i, nargs, a) {
          Some(x) => {
            if rd == x + 1 { r.hit = i; r.hits += 1 }
            if first == 0 { first = x + 1 }
            if one_name(decls, src, first, x + 1) or one_name(decls, src, rd, x + 1) { r.twins = true }
          }
          None => { if d.arity == nargs + tparam_count(decls, i64(i), src, a) { r.open = true } }
        }
      }
    }
  }
  r
}
## Are `x` and `y` (index + 1, 0 = none) two declarations of one name?
one_name := fn(decls : ptr(rt::Vec), src : ptr(u8), x : usize, y : usize) -> bool {
  if x == 0 or y == 0 or x == y { return false }
  dx := deref(lower_ctx::decl_get(decls, x - 1))
  dy := deref(lower_ctx::decl_get(decls, y - 1))
  lower_ctx::streq(src, dx.name_start, dx.name_len, dy.name_start, dy.name_len)
}

## The call `e`, a method or a bare name with its type arguments left out, written out with the path of the
## function its receiver's type decides, when functions of that name are on two types of one name. The type
## arguments are written too where the receiver's type spells plain ones. A receiver whose type is not read
## here (`id(x + 1)`, or `p : U` before an instance gives `U`) leaves the call as it is: the resolvers compare
## the declarations once they know the type (`self_is_recv`). So does a name that something nearer than the
## generic answers (`meant_elsewhere`).
pub fill_namesake_callee := fn(e : ptr(Expr), decls : ptr(rt::Vec), src : ptr(u8), ms : usize, ml : usize, mar : ptr(mut rt::Arena)) {
  cp := call_parts(e)
  if not cp.is_call or cp.na == 0 or cp.cl == 0 or driver::d_colon_pos(src, cp.cs, cp.cl) >= 0 { return }
  a := deref(mar)
  nm := CSpan(s = cp.cs, n = cp.cl)
  if not namesake_any(decls, src, nm, cp.na) { return }
  r := recv_ty_of(arg_expr_at(cp.ah, 0, a), decls, src, ms, ml, a, 0)
  if r.n == 0 { return }
  mut rd : usize = 0
  match lower_layout::type_head_decl(decls, src, r.s, r.n) { Some(x) => { rd = x + 1 }; None => { return } }
  nk := namesakes_of(decls, src, nm, cp.na, rd, a)
  if not nk.twins or nk.hits > 1 or meant_elsewhere(e, cp, decls, src, ms, ml, rd - 1, nk, a) { return }
  own := generic_decl_of(decls, src, cp.cs, cp.cl, ms, ml, cp.na, cp.ah, a)
  if nk.hits == 1 {
    ## Written also where the bare name already means `hit`: an emitter takes a bare `len` for the built-in one.
    if write_namesake(e, cp, r, nk.hit, decls, src, ms, ml, mar) { return }
    if own == i64(nk.hit) and ret_call_target(decls, src, cp.cs, cp.cl, cp.na, cp.ah, a) == own { return }
  }
  method := cp.cs != 0 and str_at((src + cp.cs - 1), 1) == "."
  if nk.open or not method and bare_callee_own(decls, src, cp.cs, cp.cl, ms, ml, own) { return }
  refuse_namesake(src, cp.cs, cp.cl)
}
## May the call `e` mean something other than the one generic `nk.hit` on the receiver's type `rd`, or have a
## meaning where `nk` has none? In the order of the scopes (Declarations §6.1): what the function being walked
## binds the name to; what its module or an enclosing one binds it to; a function that takes the call. Where
## this cannot tell, it answers yes, and the call stays with the resolvers of `lower.al`.
meant_elsewhere := fn(e : ptr(Expr), cp : CallParts, decls : ptr(rt::Vec), src : ptr(u8), ms : usize, ml : usize, rd : usize, nk : Namesakes, a : rt::Arena) -> bool {
  if local_callable(e, cp, decls, src, ms, ml, a) { return true }
  hit : i64 = if nk.hits == 1 { i64(nk.hit) } else { -1 }
  if binding_takes(cp, decls, src, ms, ml, rd, hit, a) { return true }
  cnt := rt::vec_len(deref(decls))
  th := name_hash(src, cp.cs, cp.cl)
  je := dni_hi(cnt, th)
  mut j := dni_lo(cnt, th)
  while j < je {
    i := dni_at(cnt, j)
    j += 1
    if dnh_skip(cnt, i, th) == false and i64(i) != hit {
      d := deref(lower_ctx::decl_get(decls, i))
      if lower_ctx::streq(src, d.name_start, d.name_len, cp.cs, cp.cl) {
        match takes_recv(decls, src, i, cp.na, rd, a) {
          Takes::Yes => { return true }
          ## a parameter of any type takes the receiver too, where the call can name the function bare
          Takes::Any => { if mod_anc_rank_from(src, d.mod_start, d.mod_len, ms, ml) >= 0 { return true } }
          Takes::No => {}
        }
      }
    }
  }
  false
}
## Does the function being walked bind the callee's name, where the call `e` stands, to something that may be
## called? A binding of a type that is no function's (`len := v.len()`) does not count.
local_callable := fn(e : ptr(Expr), cp : CallParts, decls : ptr(rt::Vec), src : ptr(u8), ms : usize, ml : usize, a : rt::Arena) -> bool {
  if driver::d_ovl_bind_count(cp.cs, cp.cl, src) == 0 { return false }
  ## the scope walk looks for an occurrence of a variable: the callee stands in for one while it is asked
  call : Expr = deref(e)
  set_expr(e, Expr.Var(cp.cs, cp.cl))
  b : Option(UfcsBind) = ufcs_scope_body(FILL_FN_BODY, FILL_FN_TAIL, cp.cs, cp.cl, src)
  set_expr(e, call)
  match b {
    Some(x) => {
      match x {
        UfcsBind::Outer => {
          mut p := FILL_FN_PARAMS
          loop {
            match p {
              Some(pq) => {
                pm := deref(param_p(pq))
                if lower_ctx::streq(src, pm.ns, pm.nl, cp.cs, cp.cl) {
                  return not type_is_no_fn(decls, src, pm.ts, pm.tl)
                }
                p = pm.next
              }
              None => { return false }
            }
          }
          false
        }
        UfcsBind::Typed(ts, tn) => { not type_is_no_fn(decls, src, ts, tn) }
        UfcsBind::Init(v) => {
          t := recv_ty_of(v, decls, src, ms, ml, a, 0)
          t.n == 0 or not type_is_no_fn(decls, src, t.s, t.n)
        }
        UfcsBind::Unread => { true }
      }
    }
    None => { true }
  }
}
## Is `[s, s+n)` a type no value of which is called: a scalar, a `str`, a struct or an enum?
type_is_no_fn := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize) -> bool {
  b := base_type_name(src, s, n)
  lower_layout::type_is_scalar_or_str(decls, src, b.s, b.n)
    or lower_layout::struct_decl_of(decls, src, b.s, b.n) >= 0 or lower_layout::enum_decl_of(decls, src, b.s, b.n) >= 0
}
## Does the module `[ms, ms+ml)`, or one around it, bind the callee's name by an import, an alias or a value
## that may take the call, and that is not `hit` itself?
binding_takes := fn(cp : CallParts, decls : ptr(rt::Vec), src : ptr(u8), ms : usize, ml : usize, rd : usize, hit : i64, a : rt::Arena) -> bool {
  mut t : i64 = -1
  own : Option(usize) = lower_layout::name_bound_in(decls, src, ms, ml, cp.cs, cp.cl)
  mut bound := false
  match own {
    Some(i) => {
      bound = true
      d := deref(lower_ctx::decl_get(decls, i))
      v := alias_path(src, d)
      if v.n != 0 { t = fill_callee_idx(decls, src, v.s, v.n, Option(ptr(mut Arg)).None, d.mod_start, d.mod_len) }
    }
    None => {}
  }
  if t < 0 {
    nb : Option(CSpan) = shadowing_binding_mod(decls, src, cp.cs, cp.cl, ms, ml, -1)
    match nb {
      Some(m) => { bound = true ; t = binding_callee_idx(decls, src, cp.cs, cp.cl, m.s, m.n) }
      None => {}
    }
  }
  if not bound { return false }
  if t < 0 { return true }
  if t == hit { return false }
  match takes_recv(decls, src, usize(t), cp.na, rd, a) { Takes::Yes | Takes::Any => { true }; Takes::No => { false } }
}
## The name or path that the alias `d` stands for, or 0/0 for a value: in its `ret` span, or the `alias` one.
alias_path := fn(src : ptr(u8), d : Decl) -> CSpan {
  if d.kind != lower_layout::DECL_KIND_VALUE or d.name_len == 0 { return CSpan(s = 0, n = 0) }
  mut v := CSpan(s = d.ret_ts, n = d.ret_tl)
  if v.n == 0 {
    at := base_type_name(src, d.alias_ts, d.alias_tl)
    v = CSpan(s = at.s, n = at.n)
  }
  if v.n == 0 or not lower_layout::qm_path_shaped(src, v.s, v.n) { return CSpan(s = 0, n = 0) }
  v
}
## Can the function `i` take a call of `nargs` values, type arguments and defaults left out, whose first is of
## the type `rd`? `Any`: its first parameter has a type parameter's type, or one that is not read.
Takes := enum { Yes, Any, No }
takes_recv := fn(decls : ptr(rt::Vec), src : ptr(u8), i : usize, nargs : usize, rd : usize, a : rt::Arena) -> Takes {
  d := deref(lower_ctx::decl_get(decls, i))
  if d.kind != lower_layout::DECL_KIND_FN { return Takes.No }
  mut tc : usize = 0
  if d.is_generic { tc = tparam_count(decls, i64(i), src, a) }
  if d.arity < nargs + tc and not decl_is_variadic(d, src, a) { return Takes.No }
  mut need : usize = 0
  mut p := d.params_head
  loop {
    match p {
      Some(pq) => {
        pm := deref(param_p(pq))
        if str_at((src + pm.ts), pm.tl) != "type" and not ast::param_has_default(pm, src) { need += 1 }
        p = pm.next
      }
      None => { break }
    }
  }
  if nargs < need and not decl_is_variadic(d, src, a) { return Takes.No }
  match self_param(src, d) {
    Some(pq) => {
      pm := deref(param_p(pq))
      match lower_layout::type_head_decl(decls, src, pm.ts, pm.tl) {
        Some(x) => { if x == rd { Takes.Yes } else { Takes.No } }
        None => {
          t := lower_layout::type_behind_ptrs(src, pm.ts, pm.tl)
          if t.n != 0 and lower_layout::type_is_scalar_or_str(decls, src, t.s, t.n) { Takes.No } else { Takes.Any }
        }
      }
    }
    None => { Takes.No }
  }
}
## Is there a generic of the name `nm` that takes more than `nargs`?
namesake_any := fn(decls : ptr(rt::Vec), src : ptr(u8), nm : CSpan, nargs : usize) -> bool {
  cnt := rt::vec_len(deref(decls))
  th := name_hash(src, nm.s, nm.n)
  je := dni_hi(cnt, th)
  mut j := dni_lo(cnt, th)
  while j < je {
    i := dni_at(cnt, j)
    j += 1
    if dnh_skip(cnt, i, th) == false {
      d := deref(lower_ctx::decl_get(decls, i))
      if d.is_generic and d.arity > nargs and lower_ctx::streq(src, d.name_start, d.name_len, nm.s, nm.n) { return true }
    }
  }
  false
}
## Rewrite `e` to call the generic `gi` by its path. False, and `e` as it was, when the path does not lead back
## to `gi`.
write_namesake := fn(e : ptr(Expr), cp : CallParts, r : RecvTy, gi : usize, decls : ptr(rt::Vec), src : ptr(u8), ms : usize, ml : usize, mar : ptr(mut rt::Arena)) -> bool {
  a := deref(mar)
  d := deref(lower_ctx::decl_get(decls, gi))
  q := qual_decl_name(d, src, mar)
  mut nn := cp.na
  mut hd := cp.ah
  match recv_targs(d, r, cp.ah, decls, src, mar) {
    Some(h) => { nn = d.arity; hd = Option(ptr(mut Arg)).Some(h) }
    None => {}
  }
  if generic_decl_of(decls, src, q.s, q.n, ms, ml, nn, hd, a) != i64(gi) { return false }
  if ret_call_target(decls, src, q.s, q.n, nn, hd, a) != i64(gi) { return false }
  ast::synth_origin_mark(q.s, cp.cs)
  set_expr(e, Expr.Call(q.s, q.n, nn, hd))
  true
}
## The arguments `ah` behind the type arguments of `d` that the receiver type `r` spells, or None when the type
## parameters do not all lead, or one is not read, or is no plain name (`fill_targ_plain`).
recv_targs := fn(d : Decl, r : RecvTy, ah : Option(ptr(mut Arg)), decls : ptr(rt::Vec), src : ptr(u8), mar : ptr(mut rt::Arena)) -> Option(ptr(mut Arg)) {
  none := Option(ptr(mut Arg)).None
  a := deref(mar)
  mut xs : usize = 0
  mut xn : usize = 0
  match self_param(src, d) { Some(pq) => { pm := deref(param_p(pq)); xs = pm.ts; xn = pm.tl }; None => { return none } }
  x := lower_layout::type_behind_ptrs(src, xs, xn)
  xb := base_type_name(src, x.s, x.n)
  t := lower_layout::type_behind_ptrs(src, r.s, r.n)
  tb := base_type_name(src, t.s, t.n)
  mut head := none
  mut tail := none
  mut p := d.params_head
  loop {
    match p {
      Some(pq) => {
        pm := deref(param_p(pq))
        if str_at((src + pm.ts), pm.tl) != "type" { break }
        mut us : usize = 0
        mut un : usize = 0
        match ufcs_param_tpos(src, x.s, x.n, pm.ns, pm.nl) {
          Some(tp) => {
            match r.call {
              Some(c) => { g := generic_call_ret_targ(c, tp, xb.s, xb.n, decls, src, a); us = g.s; un = g.n }
              None => { g := typearg_at(src, tb.s, tb.n, tp); us = g.s; un = g.n }
            }
          }
          None => { return none }
        }
        if un == 0 or not fill_targ_plain(decls, src, us, un) { return none }
        th := base_type_name(src, us, un)
        tv := node_ptr(Expr, deref(mar), mk_expr(deref(mar), Expr.Var(th.s, th.n)))
        h := mk_arg(deref(mar), Arg(e = tv, next = none))
        match tail {
          Some(tq) => { told := deref(arg_p(tq)); set_arg(deref(mar), tq, Arg(e = told.e, next = Option(ptr(mut Arg)).Some(h))) }
          None => { head = Option(ptr(mut Arg)).Some(h) }
        }
        tail = Option(ptr(mut Arg)).Some(h)
        p = pm.next
      }
      None => { break }
    }
  }
  match tail {
    Some(tq) => { told := deref(arg_p(tq)); set_arg(deref(mar), tq, Arg(e = told.e, next = ah)) }
    None => {}
  }
  head
}
refuse_namesake := fn(src : ptr(u8), cs : usize, cl : usize) {
  lower_show_src_line(src, cs)
  lower_layout::ll_show_str("selfhost: the call `")
  lower_layout::ll_show_span(src, cs, cl)
  lower_layout::ll_show_str("` on the source line above has a receiver of another type than the functions of that name take.\n")
  panic("selfhost: functions of this name are declared on types that share the name of the receiver's type, and none of them on that type itself (Functions §1.4) - write the path of the function that is meant (`m::f(v)`)")
}

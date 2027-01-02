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
      if is_local(local_callee(e, cs, cl, decls, src, ms, ml)) { return recv_ty_none() }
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
## generic answers (`near_meaning`).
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
  if not nk.twins or nk.hits > 1 { return }
  match near_meaning(e, cp, decls, src, ms, ml, rd - 1, nk, a) {
    Near::Free => {}
    Near::Keep => { return }
    Near::Hidden => { refuse_namesake(src, cp.cs, cp.cl) }
  }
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
## What stands nearer to the call `e` than the one generic `nk.hit` on the receiver's type `rd`, in the order of
## the scopes (Declarations §6.1): what the function being walked binds the name to, and what its module or an
## enclosing one binds it to. `Free`: nothing. `Keep`: a binding that hides the generic, whether it can take the
## call or not, or a function that takes the call, or one this cannot judge; the call stays with the resolvers of
## `lower.al`, which call it or refuse its arguments. `Hidden`: the function of a namesake type, which a bare call
## would have to mean; a method goes by the receiver's type instead.
Near := enum { Free, Keep, Hidden }
near_keeps := fn(n : Near) -> bool { match n { Near::Keep => { true }; Near::Free | Near::Hidden => { false } } }
near_hides := fn(n : Near) -> bool { match n { Near::Hidden => { true }; Near::Free | Near::Keep => { false } } }
near_meaning := fn(e : ptr(Expr), cp : CallParts, decls : ptr(rt::Vec), src : ptr(u8), ms : usize, ml : usize, rd : usize, nk : Namesakes, a : rt::Arena) -> Near {
  ## even an ill-formed call of a local stays with the resolvers, as on `main`
  if is_local(local_callee(e, cp.cs, cp.cl, decls, src, ms, ml)) { return Near.Keep }
  mut hit : i64 = -1
  ## the rank of the module on the chain that gives the name to `hit`
  mut hr : i64 = -1
  if nk.hits == 1 {
    hit = i64(nk.hit)
    hr = callee_bind_rank(decls, src, cp.cs, cp.cl, ms, ml, hit, deref(lower_ctx::decl_get(decls, nk.hit)))
  }
  nb : Near = near_binding(cp, decls, src, ms, ml, rd, hit, hr, a)
  if near_keeps(nb) { return nb }
  mut hidden := near_hides(nb)
  cnt := rt::vec_len(deref(decls))
  th := name_hash(src, cp.cs, cp.cl)
  je := dni_hi(cnt, th)
  mut j := dni_lo(cnt, th)
  while j < je {
    i := dni_at(cnt, j)
    j += 1
    if dnh_skip(cnt, i, th) == false and i64(i) != hit {
      d := deref(lower_ctx::decl_get(decls, i))
      if d.is_fn and lower_ctx::streq(src, d.name_start, d.name_len, cp.cs, cp.cl) {
        n : Near = near_function(cp, decls, src, i, mod_anc_rank_from(src, d.mod_start, d.mod_len, ms, ml), rd, hr, a)
        if near_keeps(n) { return n }
        if near_hides(n) { hidden = true }
      }
    }
  }
  if hidden { Near.Hidden } else { Near.Free }
}
## The same of the function `i`, which the module at rank `r` of the chain (-1: none) gives the callee's name to.
near_function := fn(cp : CallParts, decls : ptr(rt::Vec), src : ptr(u8), i : usize, r : i64, rd : usize, hr : i64, a : rt::Arena) -> Near {
  match takes_recv(decls, src, i, cp.na, rd, a) {
    Takes::Yes => { return Near.Keep }
    ## a parameter of any type takes the receiver too, where the call can name the function bare
    Takes::Any => { return if r >= 0 { Near.Keep } else { Near.Free } }
    Takes::No => {}
  }
  if r < 0 or r <= hr { return Near.Free }
  match omitted_self_decl(decls, src, i, cp.na, a) {
    Some(x) => {
      if one_name(decls, src, rd + 1, x + 1) {
        method := cp.cs != 0 and str_at((src + cp.cs - 1), 1) == "."
        return if method { Near.Free } else { Near.Hidden }
      }
    }
    None => {}
  }
  Near.Keep
}
## What the function being walked binds a callee's name to where the call stands: nothing (`No`), a function value that
## takes so many arguments (`Takes`), a value that is no function (`Value`), or one this does not read. A local or parameter of any type shadows the
## module's functions (Declarations §6.1).
pub CalleeBind := enum { No, Takes(usize), Value, Unread }
pub local_callee := fn(e : ptr(Expr), cs : usize, cl : usize, decls : ptr(rt::Vec), src : ptr(u8), ms : usize, ml : usize) -> CalleeBind {
  if cl == 0 or driver::d_ovl_bind_count(cs, cl, src) == 0 { return CalleeBind.No }
  ## the scope walk looks for an occurrence of a variable: the callee stands in for one while it is asked
  call : Expr = deref(e)
  set_expr(e, Expr.Var(cs, cl))
  b : Option(UfcsBind) = ufcs_scope_body(FILL_FN_BODY, FILL_FN_TAIL, cs, cl, src)
  at := CalleeAt(decls = decls, src = src, ms = ms, ml = ml)
  mut r : CalleeBind = CalleeBind.Unread
  match b { Some(x) => { r = local_bound(x, CSpan(s = cs, n = cl), at, 0) }; None => {} }
  set_expr(e, call)
  r
}
CalleeAt := struct { decls : ptr(rt::Vec), src : ptr(u8), ms : usize, ml : usize }
## The same of the name `w`, which the scope walk binds to `b`.
local_bound := fn(b : UfcsBind, w : CSpan, at : CalleeAt, depth : usize) -> CalleeBind {
  src := at.src
  match b {
    UfcsBind::Outer => {
      mut p := FILL_FN_PARAMS
      loop {
        match p {
          Some(pq) => {
            pm := deref(param_p(pq))
            if lower_ctx::streq(src, pm.ns, pm.nl, w.s, w.n) { return local_typed(at.decls, src, pm.ts, pm.tl) }
            p = pm.next
          }
          None => { break }
        }
      }
      CalleeBind.No
    }
    UfcsBind::Typed(ts, tn) => { local_typed(at.decls, src, ts, tn) }
    UfcsBind::Init(v) => {
      if depth > 8 { return CalleeBind.Unread }
      match deref(v) {
        Expr::Var(s, n) => {
          if driver::d_colon_pos(src, s, n) < 0 {
            o : Option(UfcsBind) = ufcs_scope_body(FILL_FN_BODY, FILL_FN_TAIL, s, n, src)
            match o {
              Some(x) => {
                l : CalleeBind = local_bound(x, CSpan(s = s, n = n), at, depth + 1)
                if is_local(l) { return l }
              }
              None => { return CalleeBind.Unread }
            }
          }
          i := fill_callee_idx(at.decls, src, s, n, Option(ptr(mut Arg)).None, at.ms, at.ml)
          if i < 0 { return CalleeBind.Unread }
          d := deref(lower_ctx::decl_get(at.decls, usize(i)))
          if d.is_fn { CalleeBind.Takes(d.arity) } else { CalleeBind.Unread }
        }
        Expr::Num | Expr::BoolLit | Expr::Bin | Expr::StructLit | Expr::EnumLit | Expr::StrLit | Expr::ArrayLit
          | Expr::FloatLit | Expr::Slice => { CalleeBind.Value }
        Expr::If | Expr::Match | Expr::Call | Expr::Field | Expr::AddrOf | Expr::Deref | Expr::Index | Expr::Try
          | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => { CalleeBind.Unread }
      }
    }
    ## the index of a `for` over numbers is one
    UfcsBind::Unread => { match SCOPE_FOR_BOUND { Some(x) => { CalleeBind.Value }; None => { CalleeBind.Unread } } }
  }
}
local_typed := fn(decls : ptr(rt::Vec), src : ptr(u8), ts : usize, tn : usize) -> CalleeBind {
  if tn < 2 { return CalleeBind.Unread }
  n := ecallee_param_count(src, ts)
  if n >= 0 { return CalleeBind.Takes(usize(n)) }
  if lower_layout::type_is_scalar_or_str(decls, src, ts, tn) { CalleeBind.Value } else { CalleeBind.Unread }
}
pub is_local := fn(l : CalleeBind) -> bool { match l { CalleeBind::No => { false }; CalleeBind::Takes | CalleeBind::Value | CalleeBind::Unread => { true } } }
## The same of the nearest import, alias or value that the module `[ms, ms+ml)`, or one around it, binds the
## callee's name by.
near_binding := fn(cp : CallParts, decls : ptr(rt::Vec), src : ptr(u8), ms : usize, ml : usize, rd : usize, hit : i64, hr : i64, a : rt::Arena) -> Near {
  mut t : i64 = -1
  mut r : i64 = -1
  nb : Option(CSpan) = shadowing_binding_mod(decls, src, cp.cs, cp.cl, ms, ml, -1)
  match nb { Some(m) => { r = mod_anc_rank_from(src, m.s, m.n, ms, ml) }; None => {} }
  own : Option(usize) = lower_layout::name_bound_in(decls, src, ms, ml, cp.cs, cp.cl)
  mut bound := false
  match own {
    Some(i) => {
      bound = true
      d := deref(lower_ctx::decl_get(decls, i))
      ## a listed projection gives a name of another module, which is not on the chain
      dr := mod_anc_rank_from(src, d.mod_start, d.mod_len, ms, ml)
      if dr > r { r = dr }
      v := alias_path(src, d)
      if v.n != 0 { t = fill_callee_idx(decls, src, v.s, v.n, Option(ptr(mut Arg)).None, d.mod_start, d.mod_len) }
    }
    None => {}
  }
  if t < 0 {
    match nb {
      Some(m) => { bound = true ; t = binding_callee_idx(decls, src, cp.cs, cp.cl, m.s, m.n) }
      None => {}
    }
  }
  if not bound or r < hr { return Near.Free }
  if t < 0 { return Near.Keep }
  if t == hit { return Near.Free }
  near_function(cp, decls, src, usize(t), r, rd, hr, a)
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

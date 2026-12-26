## selfhost::ir::build::callee — the declaration a call means when its name alone does not say (#1992).
##
## A child of `ir::build` (Modules §3): it reaches the `ib_*` helpers by bare name.
(Arg, Decl, Expr, Param) := ast
arg_p := ast::arg_p
param_p := ast::param_p
streq := lower_ctx::streq

## What the call `[cs, cs+cl)(ah)` names: `ib_callee`, and for a name its module binds to several functions
## (Functions §1.4) the member the arguments select.
pub ib_callee_of := fn(bp : ptr(mut IbB), in out a : rt::Arena, cs : usize, cl : usize, na : usize, ah : Option(ptr(mut Arg))) -> IbCallee {
  ce : IbCallee = ib_callee(bp, a, cs, cl)
  match ce {
    CeNo(c) => {
      ## wildcard-ok: asks for ONE refusal cause among all of `Construct`; a new cause is not an overload set
      match c { ECallOverload => {}; _ => { return ce } }
    }
    CeFn(x) => { return ce }
    CeGen(g) => { return ce }
  }
  bv : IbB = deref(bp)
  ri : i64 = lower::resolve_callee_idx(bv.decls, bv.src, cs, cl, bv.mod_s, bv.mod_n)
  if ri < 0 { return ce }
  ## The argument records may be a dead local's where a local shares a module value's name
  ## (`driver::d_ovl_shared_name`): the query answers for the function published here.
  driver::d_ovl_enter(deref(ib_decl_ptr(bv.decls, bv.di)), bv.src)
  po : Option(u64) = co_pick(bp, a, usize(ri), na, ah)
  driver::d_ovl_leave()
  match po { Some(m) => { IbCallee.CeFn(m) }; None => { ce } }
}
## The one member of the overload set of declaration `ri` that takes the arguments. `None` when several may,
## and when a generic of the name stands beside them: that choice is not made here.
co_pick := fn(bp : ptr(mut IbB), in out a : rt::Arena, ri : usize, na : usize, ah : Option(ptr(mut Arg))) -> Option(u64) {
  decls := ib_b_decls(bp)
  src := ib_b_src(bp)
  s : Decl = deref(ib_decl_ptr(decls, ri))
  mut r : Option(u64) = Option(u64).None
  cnt := rt::vec_len(deref(decls))
  th := lower_layout::lni_hash(src, s.name_start, s.name_len)
  je := lower_layout::lni_hi(decls, cnt, th)
  mut j := lower_layout::lni_lo(decls, cnt, th)
  while j < je {
    i := lower_layout::lni_at(decls, cnt, j)
    j = j + 1
    d : Decl = deref(ib_decl_ptr(decls, i))
    if not d.is_fn or d.name_len != s.name_len or not streq(src, d.name_start, d.name_len, s.name_start, s.name_len) { continue }
    if d.mod_len != s.mod_len or not streq(src, d.mod_start, d.mod_len, s.mod_start, s.mod_len) { continue }
    if d.is_generic { return Option(u64).None }
    if d.arity != na or not co_takes(bp, a, d, ah) { continue }
    match r { Some(x) => { return Option(u64).None }; None => { r = Option(u64).Some(u64(i)) } }
  }
  r
}
## May member `d` take the arguments? One whose type is not known excludes no member.
co_takes := fn(bp : ptr(mut IbB), in out a : rt::Arena, d : Decl, ah : Option(ptr(mut Arg))) -> bool {
  mut pp := d.params_head
  mut g : Option(ptr(mut Arg)) = ah
  loop {
    match g {
      Some(gq) => {
        ga := deref(arg_p(gq))
        match pp {
          Some(pq) => {
            pm := deref(param_p(pq))
            mut t := IbSpan(s = 0, n = 0)
            mut tpar := false
            po : Option(IbSpan) = co_tparam_arg(bp, ga.e)
            match po { Some(x) => { t = x; tpar = true }; None => { t = co_agg_type(bp, a, ga.e) } }
            if not lower::overload_takes(ib_b_src(bp), ga.e, t.s, t.n, pm, tpar) { return false }
            pp = pm.next
          }
          None => { return false }
        }
        g = ga.next
      }
      None => { break }
    }
  }
  true
}
## The name of the struct or enum the argument `e` holds, or an empty span.
co_agg_type := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr)) -> IbSpan {
  so : Option(IbSt) = ib_agg_type_of(bp, a, e)
  match so { Some(st) => { IbSpan(s = st.s, n = st.n) }; None => { IbSpan(s = 0, n = 0) } }
}
## The type the instance being built gives the type parameter that `e` is recorded with. A declaration may
## have the parameter's name, so the record itself then says nothing.
co_tparam_arg := fn(bp : ptr(mut IbB), e : ptr(Expr)) -> Option(IbSpan) {
  bv : IbB = deref(bp)
  sp : TySpell = sty_spell_get_cur(e)
  if sp.n == 0 or sp.layers != 0 or sp.ed != 0 { return Option(IbSpan).None }
  match bv.gen {
    Some(gp) => {
      g : IbGenSub = deref(gp)
      return ib_tparam_arg(bv.src, g, sp.s, sp.n)
    }
    None => {}
  }
  Option(IbSpan).None
}

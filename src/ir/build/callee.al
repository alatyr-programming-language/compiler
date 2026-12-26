## selfhost::ir::build::callee — the declaration a call means when its name alone does not say (#1992).
##
## A child of `ir::build` (Modules §3): it reaches the `ib_*` helpers by bare name.
(Arg, Decl, Expr, Param) := ast
arg_p := ast::arg_p
param_p := ast::param_p
streq := lower_ctx::streq

## What the call `[cs, cs+cl)(ah)` names: `ib_callee`, and for a name its module binds to several functions
## (Functions §1.4), or that only library modules declare, the one the arguments select.
pub ib_callee_of := fn(bp : ptr(mut IbB), in out a : rt::Arena, cs : usize, cl : usize, na : usize, ah : Option(ptr(mut Arg))) -> IbCallee {
  ce : IbCallee = ib_callee(bp, a, cs, cl)
  mut own := false
  match ce {
    CeNo(c) => {
      ## wildcard-ok: asks for TWO refusal causes among all of `Construct`; a new cause is neither of them
      match c { ECallOverload => { own = true }; ECallUnbound => {}; _ => { return ce } }
    }
    CeFn(x) => { return ce }
    CeGen(g) => { return ce }
  }
  if not own { return co_lib(bp, a, ce, cs, cl, na, ah) }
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

## ── a name that several library modules declare ──
##
## `unwrap` is a function of `base::option` and of `base::result`, `iter` one of four modules: a program that
## binds none of them calls the one its arguments fit (Functions §1.4, over the names Stdlib §1 brings into
## scope). `ce` is `ib_callee`'s refusal, answered again when the choice is not certain. A name that the
## library gives to exactly one generic of one type parameter is `ib_lib_overload`'s.
co_lib := fn(bp : ptr(mut IbB), in out a : rt::Arena, ce : IbCallee, cs : usize, cl : usize, na : usize, ah : Option(ptr(mut Arg))) -> IbCallee {
  bv : IbB = deref(bp)
  if ib_span_is_qualified(bv.src, cs, cl) or ib_name_local(bp, cs, cl) or not co_only_lib(bp, a, cs, cl) { return ce }
  driver::d_ovl_enter(deref(ib_decl_ptr(bv.decls, bv.di)), bv.src)
  po : Option(u64) = co_lib_pick(bp, a, cs, cl, na, ah)
  driver::d_ovl_leave()
  match po {
    Some(m) => {
      d : Decl = deref(ib_decl_ptr(bv.decls, usize(m)))
      if d.is_generic { IbCallee.CeGen(m) } else { IbCallee.CeFn(m) }
    }
    None => { ce }
  }
}
## Whether every declaration of the name is a library function, and not one generic of one type parameter.
co_only_lib := fn(bp : ptr(mut IbB), in out a : rt::Arena, cs : usize, cl : usize) -> bool {
  decls := ib_b_decls(bp)
  src := ib_b_src(bp)
  mut gens : usize = 0
  mut wide := false
  cnt := rt::vec_len(deref(decls))
  th := lower_layout::lni_hash(src, cs, cl)
  je := lower_layout::lni_hi(decls, cnt, th)
  mut j := lower_layout::lni_lo(decls, cnt, th)
  while j < je {
    i := lower_layout::lni_at(decls, cnt, j)
    j = j + 1
    d : Decl = deref(ib_decl_ptr(decls, i))
    if d.name_len != cl or not streq(src, d.name_start, d.name_len, cs, cl) { continue }
    if d.kind != lower_layout::DECL_KIND_FN or not lower_layout::module_in_stdlib(d.mod_start, d.mod_len) { return false }
    if d.is_generic {
      gens = gens + 1
      if lower::tparam_count(decls, i64(i), src, a) != 1 { wide = true }
    }
  }
  gens != 1 or wide
}
## The one library function `[cs, cs+cl)` whose parameters may take the arguments. `None` also when a generic
## called without its type arguments may be meant: `ib_omitted` answers for that form.
co_lib_pick := fn(bp : ptr(mut IbB), in out a : rt::Arena, cs : usize, cl : usize, na : usize, ah : Option(ptr(mut Arg))) -> Option(u64) {
  decls := ib_b_decls(bp)
  src := ib_b_src(bp)
  mut r : Option(u64) = Option(u64).None
  cnt := rt::vec_len(deref(decls))
  th := lower_layout::lni_hash(src, cs, cl)
  je := lower_layout::lni_hi(decls, cnt, th)
  mut j := lower_layout::lni_lo(decls, cnt, th)
  while j < je {
    i := lower_layout::lni_at(decls, cnt, j)
    j = j + 1
    d : Decl = deref(ib_decl_ptr(decls, i))
    if d.name_len != cl or not streq(src, d.name_start, d.name_len, cs, cl) { continue }
    if d.is_generic {
      tp : IbTps = ib_tps(decls, src, i, a)
      if d.arity == na + tp.n {
        if co_gen_takes(bp, a, d, tp, false, ah) { return Option(u64).None }
        continue
      }
      if d.arity != na or not co_gen_takes(bp, a, d, tp, true, ah) { continue }
    } else if d.arity != na or not co_takes(bp, a, d, ah) { continue }
    match r { Some(x) => { return Option(u64).None }; None => { r = Option(u64).Some(u64(i)) } }
  }
  r
}
## May the value parameters of generic `d` take the arguments, its type arguments being `written` or not?
co_gen_takes := fn(bp : ptr(mut IbB), in out a : rt::Arena, d : Decl, tp : IbTps, written : bool, ah : Option(ptr(mut Arg))) -> bool {
  src := ib_b_src(bp)
  no := IrTArgs(ts = 0, tl = 0, ts2 = 0, tl2 = 0, ts3 = 0, tl3 = 0)
  gn : IbGenSub = ib_gen_names(src, d, tp.i1, tp.i2, tp.i3, no)
  mut pp := d.params_head
  mut g : Option(ptr(mut Arg)) = ah
  mut k : usize = 0
  loop {
    match pp {
      Some(pq) => {
        pm := deref(param_p(pq))
        is_t := k == tp.i1 or k == tp.i2 or k == tp.i3
        if not is_t or written {
          match g {
            Some(gq) => {
              ga := deref(arg_p(gq))
              if not is_t and not co_is_tparam(src, gn, pm) and co_differs(bp, a, pm, ga.e) { return false }
              g = ga.next
            }
            None => { return false }
          }
        }
        k = k + 1
        pp = pm.next
      }
      None => { break }
    }
  }
  true
}
co_is_tparam := fn(src : ptr(u8), g : IbGenSub, pm : Param) -> bool {
  streq(src, pm.ts, pm.tl, g.ns, g.nl) or g.nl2 != 0 and streq(src, pm.ts, pm.tl, g.ns2, g.nl2) or g.nl3 != 0 and streq(src, pm.ts, pm.tl, g.ns3, g.nl3)
}
## Is the argument `e` surely no value of parameter `pm`'s type: another struct or enum, or an aggregate, a
## pointer and a scalar mixed? The type names are read through their aliases.
co_differs := fn(bp : ptr(mut IbB), in out a : rt::Arena, pm : Param, e : ptr(Expr)) -> bool {
  decls := ib_b_decls(bp)
  src := ib_b_src(bp)
  pu := lower_layout::targ_unalias(decls, src, pm.ts, pm.tl)
  p_ptr := ib_spells_ptr(src, pu.s, pu.n)
  st : IbSpan = co_agg_type(bp, a, e)
  if st.n != 0 {
    if p_ptr { return true }
    au := lower_layout::targ_unalias(decls, src, st.s, st.n)
    ab := lower_layout::base_type_name(src, au.s, au.n)
    pb := lower_layout::base_type_name(src, pu.s, pu.n)
    al : IbSpan = ib_last_segment(src, ab.s, ab.n)
    pl : IbSpan = ib_last_segment(src, pb.s, pb.n)
    return not streq(src, al.s, al.n, pl.s, pl.n)
  }
  t : VTy = sty_get_cur(e)
  ko : Option(IbKS) = ib_vty_ks(t)
  match ko { Some(ks) => { vty_is_ptr(t) != p_ptr }; None => { false } }
}

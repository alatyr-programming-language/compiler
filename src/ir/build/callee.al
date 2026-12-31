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
            if not co_takes_one(bp, a, pm, ga.e) { return false }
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
co_takes_one := fn(bp : ptr(mut IbB), in out a : rt::Arena, pm : Param, e : ptr(Expr)) -> bool {
  mut t := IbSpan(s = 0, n = 0)
  mut tpar := false
  po : Option(IbSpan) = co_tparam_arg(bp, e)
  match po { Some(x) => { t = x; tpar = true }; None => { t = co_agg_type(bp, a, e) } }
  lower::overload_takes(ib_b_src(bp), e, t.s, t.n, pm, tpar)
}

## ── a call that `aarch64-ir` completed before its overload was known ──
##
## `driver::named_call::nc_a64_member` chose from the text how the call at `cs` is completed. Does that hold, now
## that sema's types are at hand and the call is found to mean `ce`? That member must complete the call as it was
## completed, and no other member that would complete it differently may take the arguments it writes. A call that
## is no such guess holds. It is asked where the call is built: `ib_callee_of` is asked before that too, when the
## names the arguments read are not bound yet.
pub co_call_held := fn(bp : ptr(mut IbB), in out a : rt::Arena, ce : IbCallee, cs : usize, cl : usize, ah : Option(ptr(mut Arg))) -> bool {
  go : Option(driver::named_call::Guess) = driver::named_call::nc_guess_of(cs)
  match go {
    Some(g) => {
      on : IbCallee = ib_callee(bp, a, cs, cl)
      match on {
        CeNo(c) => {
          ## wildcard-ok: asks for ONE refusal cause among all of `Construct`: a name of several functions
          match c { ECallOverload => {}; _ => { return true } }
        }
        CeFn(_x) => { return true }
        CeGen(_y) => { return true }
      }
      bv : IbB = deref(bp)
      ri : i64 = lower::resolve_callee_idx(bv.decls, bv.src, cs, cl, bv.mod_s, bv.mod_n)
      if ri < 0 { return true }
      mut po : Option(u64) = Option(u64).None
      match ce { CeFn(m) => { po = Option(u64).Some(m) }; CeGen(_z) => {}; CeNo(_w) => {} }
      driver::d_ovl_enter(deref(ib_decl_ptr(bv.decls, bv.di)), bv.src)
      shared := driver::d_ovl_shared_name()
      r := co_guess_held(bp, a, usize(ri), g, shared, po, ah)
      driver::d_ovl_leave()
      if not r { driver::named_call::nc_unsettled(cs, shared) }
      r
    }
    None => { true }
  }
}
co_guess_held := fn(bp : ptr(mut IbB), in out a : rt::Arena, ri : usize, g : driver::named_call::Guess, shared : bool, po : Option(u64), ah : Option(ptr(mut Arg))) -> bool {
  n := g.written
  by : driver::named_call::GuessBy = g.by
  decls := ib_b_decls(bp)
  src := ib_b_src(bp)
  mut h : usize = 0
  match by { AsWritten => {}; By(x) => { h = x }; Unlike => { return false } }
  ## where the allocator stands that the completed call has and the written one has not
  mut put : Option(usize) = Option(usize).None
  if h != 0 { put = co_elided(deref(lower_ctx::decl_at(Decl, h)), n, src) }
  s : Decl = deref(ib_decl_ptr(decls, ri))
  cnt := rt::vec_len(deref(decls))
  for i in 0..cnt {
    d : Decl = deref(ib_decl_ptr(decls, i))
    if not driver::named_call::nc_is_member(d, s, src) { continue }
    mut meant := false
    match po { Some(m) => { meant = usize(m) == i }; None => {} }
    mut takes := false
    mut alike := h != 0 and rt::vec_get(deref(decls), i) == h
    rd : driver::named_call::Reading = driver::named_call::nc_reading(d, n, src)
    match rd {
      Neither => {}
      Written => { takes = true ; alike = h == 0 }
      Elided(_k) => {
        takes = true
        if h != 0 and not alike { alike = driver::named_call::nc_same_completion(d, deref(lower_ctx::decl_at(Decl, h)), n, src) }
      }
    }
    fits := takes and co_may_mean(bp, a, d, co_elided(d, n, src), put, g, shared, ah)
    if meant {
      if not alike or not fits or h == 0 and not co_own_defaults(d, n, ah) { return false }
    } else if fits and not alike { return false }
  }
  true
}
## The allocator parameter that `d` finds left out of a call with `n` written arguments.
co_elided := fn(d : Decl, n : usize, src : ptr(u8)) -> Option(usize) {
  rd : driver::named_call::Reading = driver::named_call::nc_reading(d, n, src)
  match rd { Elided(k) => { Option(usize).Some(k) }; Written | Neither => { Option(usize).None } }
}
## The position in a list with the allocator at `k` of what is at `i` in the list without it.
co_past := fn(i : usize, k : Option(usize)) -> usize {
  match k { Some(x) => { if i < x { i } else { i + 1 } }; None => { i } }
}
## Are the arguments past the `n` written ones the defaults of `d`? A number is its value.
co_own_defaults := fn(d : Decl, n : usize, ah : Option(ptr(mut Arg))) -> bool {
  mut g : Option(ptr(mut Arg)) = ah
  mut j : usize = 0
  loop {
    match g {
      Some(gq) => {
        ga := deref(arg_p(gq))
        if j >= n {
          if j >= d.arity { return false }
          pps := driver::named_call::nc_param_of(d, j).pps
          ## null-ok: #1069 — a parameter without a default has no expression in `pps`
          if pps == 0 { return false }
          ## unchecked-ok: the parser keeps a default's arena-linked `Expr` in `pps` (`lower::fill_call`)
          own := unchecked bitcast(ptr(Expr), pps)
          if ga.e != own and not co_same_literal(own, ga.e) { return false }
        }
        j = j + 1
        g = ga.next
      }
      None => { break }
    }
  }
  true
}
co_same_literal := fn(x : ptr(Expr), y : ptr(Expr)) -> bool {
  match co_literal(x) {
    Some(p) => { match co_literal(y) { Some(q) => { p == q }; None => { false } } }
    None => { false }
  }
}
co_literal := fn(e : ptr(Expr)) -> Option(i64) {
  match deref(e) {
    Expr::Num(v, _s, _n) => { Option(i64).Some(v) }
    Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit | Expr::Field | Expr::EnumLit
      | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice
      | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => { Option(i64).None }
  }
}
## May `d` take the `n` arguments the call writes, its own allocator `own` left out? `put` is where the completed
## call `ah` has an allocator the author did not write. In a function where a local has the name of a module-level
## value (`shared`) sema's records say nothing: there the type of the first argument is the one the text gave, and
## `co_name_type` knows some others.
co_may_mean := fn(bp : ptr(mut IbB), in out a : rt::Arena, d : Decl, own : Option(usize), put : Option(usize), gs : driver::named_call::Guess, shared : bool, ah : Option(ptr(mut Arg))) -> bool {
  if d.is_generic { return true }
  src := ib_b_src(bp)
  n := gs.written
  mut g : Option(ptr(mut Arg)) = ah
  mut j : usize = 0
  mut i : usize = 0
  loop {
    if i >= n { break }
    match g {
      Some(gq) => {
        ga := deref(arg_p(gq))
        if j == co_past(i, put) {
          q := co_past(i, own)
          ## past the parameters are the arguments of a variadic rest
          if q >= d.arity { return true }
          pm := driver::named_call::nc_param_of(d, q)
          if shared {
            if i == 0 and driver::named_call::nc_other_type(deref(ib_b_decls(bp)), src, pm, gs.ts, gs.tn) { return false }
            t : IbSpan = co_name_type(bp, ga.e)
            if t.n != 0 and not lower::overload_takes(src, ga.e, t.s, t.n, pm, false) { return false }
          }
          if not co_takes_one(bp, a, pm, ga.e) or co_other_pointee(bp, a, pm, ga.e) { return false }
          ## a call among the arguments asked for its own callee, which ends what is published here
          if shared and not driver::d_ovl_shared_name() { bv : IbB = deref(bp) ; driver::d_ovl_enter(deref(ib_decl_ptr(bv.decls, bv.di)), bv.src) }
          i = i + 1
        }
        j = j + 1
        g = ga.next
      }
      None => { break }
    }
  }
  true
}
## The declared type of the name `e`, or an empty span: of one the function binds once and no module-level value has.
## A type parameter is the type this instance gives it.
co_name_type := fn(bp : ptr(mut IbB), e : ptr(Expr)) -> IbSpan {
  src := ib_b_src(bp)
  vs := driver::d_var_span(e)
  if vs.n == 0 or lower::module_value_named(src, vs.s, vs.n) { return IbSpan(s = 0, n = 0) }
  t := driver::d_ovl_walk_type(e, src)
  co_instance_type(bp, IbSpan(s = t.s, n = t.n))
}
## The type `t`, or the type the instance being built gives it where the generic function itself writes `t` and it is
## one of its type parameters. A type of the parameter's name that is written elsewhere is that type.
co_instance_type := fn(bp : ptr(mut IbB), t : IbSpan) -> IbSpan {
  bv : IbB = deref(bp)
  match bv.gen {
    Some(gp) => {
      g : IbGenSub = deref(gp)
      ao : Option(IbSpan) = ib_tparam_arg(bv.src, g, t.s, t.n)
      match ao { Some(x) => { if co_writes(bp, t.s) { return x } }; None => {} }
    }
    None => {}
  }
  t
}
## Does the text at `s` stand in the function being built: is that the last declaration whose name is before it?
co_writes := fn(bp : ptr(mut IbB), s : usize) -> bool {
  bv : IbB = deref(bp)
  own := deref(ib_decl_ptr(bv.decls, bv.di)).name_start
  if own > s { return false }
  cnt := rt::vec_len(deref(bv.decls))
  for i in 0..cnt {
    o := deref(ib_decl_ptr(bv.decls, i)).name_start
    if o > own and o <= s { return false }
  }
  true
}
## Is `e` a pointer to another type than the pointer parameter `pm` takes?
co_other_pointee := fn(bp : ptr(mut IbB), in out a : rt::Arena, pm : Param, e : ptr(Expr)) -> bool {
  src := ib_b_src(bp)
  if pm.ppl == 0 or str_at((src + pm.ts), pm.tl) != "ptr" or driver::d_ovl_shared_name() { return false }
  to : Option(IbSpan) = ib_store_pointee(bp, a, e)
  match to { Some(t) => { co_heads_differ(ib_b_decls(bp), src, co_instance_type(bp, t), IbSpan(s = pm.pps, n = pm.ppl)) }; None => { false } }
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
    return co_heads_differ(decls, src, st, IbSpan(s = pu.s, n = pu.n))
  }
  t : VTy = sty_get_cur(e)
  ko : Option(IbKS) = ib_vty_ks(t)
  match ko { Some(ks) => { vty_is_ptr(t) != p_ptr }; None => { false } }
}
## Do two types have different names, read through their aliases and without their paths?
co_heads_differ := fn(decls : ptr(rt::Vec), src : ptr(u8), x : IbSpan, y : IbSpan) -> bool {
  xu := lower_layout::targ_unalias(decls, src, x.s, x.n)
  yu := lower_layout::targ_unalias(decls, src, y.s, y.n)
  xb := lower_layout::base_type_name(src, xu.s, xu.n)
  yb := lower_layout::base_type_name(src, yu.s, yu.n)
  xl : IbSpan = ib_last_segment(src, xb.s, xb.n)
  yl : IbSpan = ib_last_segment(src, yb.s, yb.n)
  not streq(src, xl.s, xl.n, yl.s, yl.n)
}

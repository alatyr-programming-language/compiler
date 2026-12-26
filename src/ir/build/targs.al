## selfhost::ir::build::targs — the type argument a generic call leaves out, read off a value argument (#1992).
##
## A child of `ir::build` (Modules §3): it reaches the `ib_*` helpers by bare name.
(Arg, Decl, Expr, Param) := ast
arg_p := ast::arg_p
param_p := ast::param_p
streq := lower_ctx::streq

## The full form of `f(v, …)`, a call to the generic `di` of one type parameter `T` without its type argument
## (Functions §5): `T` is the type of the argument at the first value parameter that names it, when that parameter
## is spelled `T`. `ib_omitted` answers for a first parameter `G(T, …)`. `None` when the first such parameter is
## spelled otherwise, or the argument's type has no spelling of its own (a literal, an operation, a `str`).
pub ta_omitted := fn(bp : ptr(mut IbB), in out a : rt::Arena, di : usize, na : usize, ah : Option(ptr(mut Arg))) -> Option(IbFull) {
  none := Option(IbFull).None
  decls := ib_b_decls(bp)
  src := ib_b_src(bp)
  d : Decl = deref(ib_decl_ptr(decls, di))
  if lower::tparam_count(decls, i64(di), src, a) != 1 or d.arity != na + 1 { return none }
  no := IrTArgs(ts = 0, tl = 0, ts2 = 0, tl2 = 0, ts3 = 0, tl3 = 0)
  tp : IbTps = ib_tps(decls, src, di, a)
  g : IbGenSub = ib_gen_names(src, d, tp.i1, tp.i2, tp.i3, no)
  mut w : IbSpan = ta_first(bp, a, d, g, tp.i1, ah)?
  bv : IbB = deref(bp)
  match bv.gen {
    Some(gp) => {
      own : IbGenSub = deref(gp)
      w = ib_own_targ(src, own, w.s, w.n)
    }
    None => {}
  }
  if w.n == 0 { return none }
  t := IrTArgs(ts = w.s, tl = w.n, ts2 = 0, tl2 = 0, ts3 = 0, tl3 = 0)
  if not ib_targs_plain(decls, src, di, t, a) { return none }
  Option(IbFull).Some(ib_full_args(decls, src, di, t, ah, a))
}
## What the argument at the first value parameter that names the type parameter makes of it.
ta_first := fn(bp : ptr(mut IbB), in out a : rt::Arena, d : Decl, g : IbGenSub, ti : usize, ah : Option(ptr(mut Arg))) -> Option(IbSpan) {
  none := Option(IbSpan).None
  src := ib_b_src(bp)
  mut pp := d.params_head
  mut q : Option(ptr(mut Arg)) = ah
  mut k : usize = 0
  loop {
    pr : ptr(mut Param) = pp?
    pm := deref(param_p(pr))
    if k != ti {
      ap : ptr(mut Arg) = q?
      ga := deref(arg_p(ap))
      p : IbSpan = ib_type_span_full(src, pm.ts, pm.tl)
      if streq(src, p.s, p.n, g.ns, g.nl) { return ta_type(bp, a, ga.e) }
      if ib_names_tparam(src, g, p.s, p.n) { return none }
      q = ga.next
    }
    k = k + 1
    pp = pm.next
  }
  none
}
## The spelling of the argument's type: a struct or enum value's, or the declared one of a scalar binding.
ta_type := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr)) -> Option(IbSpan) {
  src := ib_b_src(bp)
  sto : Option(IbSt) = ib_agg_type_of(bp, a, e)
  match sto { Some(st) => { return Option(IbSpan).Some(ib_type_span_full(src, st.s, st.n)) }; None => {} }
  dt : IbDeclTy = ib_declared_type(bp, a, e)
  match dt {
    DtSpan(w) => { Option(IbSpan).Some(ib_type_span_full(src, w.s, w.n)) }
    DtStr => { Option(IbSpan).None }
    DtNone => { Option(IbSpan).None }
  }
}

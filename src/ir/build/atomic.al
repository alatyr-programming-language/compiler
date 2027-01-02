## selfhost::ir::build::atomic — the built-ins of Concurrency §2–§4: `atomic::…`, `fence`, `volatile::…` (#1992,
## `ir::atomics`).
##
## The location's type `T` is what the pointer argument points to. The builder takes the eight-byte integers and,
## but for `fetch_*`, the pointers it has a type for; any other `T` is refused. A narrower integer is refused even
## where it is only read: the older emitter reads and writes eight bytes there, and while it builds one function
## of the program, an access of fewer bytes beside it leaves the two at odds over the rest. A pointer's type gives
## its natural alignment (Memory §4.1), so no guard is due. The arguments are evaluated in order, address first.
## A child of `ir::build` (Modules §3): it reaches the `ib_*` helpers by bare name.
(Arg, Expr) := ast
(raw_name_bound) := raw
arg_at := ast::arg_at
arg_p := ast::arg_p
(AtK, at_has_value, at_is_arith, at_is_fence, at_nargs) := atomics

## The operation the built-in name `nm` spells. A compare-and-swap has two results: `cas_decl`.
at_kind := fn(nm : str) -> AtK {
  if nm == "fence" { return AtK.AtFence }
  if nm == "atomic::load" { return AtK.AtLoad }
  if nm == "atomic::store" { return AtK.AtStore }
  if nm == "atomic::swap" { return AtK.AtSwap }
  if nm == "atomic::fetch_add" { return AtK.AtAdd }
  if nm == "atomic::fetch_sub" { return AtK.AtSub }
  if nm == "atomic::fetch_and" { return AtK.AtAnd }
  if nm == "atomic::fetch_or" { return AtK.AtOr }
  if nm == "atomic::fetch_xor" { return AtK.AtXor }
  AtK.AtNone
}
at_is_none := fn(k : AtK) -> bool {
  match k {
    AtNone => { true }
    AtLoad | AtStore | AtSwap | AtAdd | AtSub | AtAnd | AtOr | AtXor | AtCas | AtFence => { false }
  }
}
## Whether `e` is written `Ordering.x`, which has nothing to evaluate.
at_ordering := fn(bp : ptr(mut IbB), e : ptr(Expr)) -> bool {
  src := ib_b_src(bp)
  match deref(e) {
    Expr::EnumLit(es, el, vs, vl, np, ph) => { str_at((src + es), el) == "Ordering" and np == 0 }
    Expr::Field(b, fs, fl) => { str_at((src + lower_layout::ex_var_ns(b)), lower_layout::ex_var_nl(b)) == "Ordering" }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit
      | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try | Expr::FloatLit
      | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => { false }
  }
}
## Whether the arguments from the `skip`-th on are `Ordering` literals.
at_orderings := fn(bp : ptr(mut IbB), ah : Option(ptr(mut Arg)), skip : usize) -> bool {
  mut g : Option(ptr(mut Arg)) = ah
  mut i : usize = 0
  mut ok := true
  loop {
    match g {
      Some(gq) => {
        ga := deref(arg_p(gq))
        if i >= skip and not at_ordering(bp, ga.e) { ok = false }
        i = i + 1
        g = ga.next
      }
      None => { break }
    }
  }
  ok
}
## The type of the location `pe` points to, and where it is written: nowhere (`n` = 0) for a module value whose
## unannotated literal made it the native signed integer (Types §9.1).
AtLoc := struct { k : IbKS, s : usize, n : usize }
at_loc := fn(bp : ptr(mut IbB), in out a : rt::Arena, pe : ptr(Expr)) -> Option(AtLoc) {
  po : Option(IbSpan) = ib_store_pointee(bp, a, pe)
  match po {
    Some(ps) => {
      k := ib_name_ks(ib_b_src(bp), ps.s, ps.n)?
      return Option(AtLoc).Some(AtLoc(k = k, s = ps.s, n = ps.n))
    }
    None => {}
  }
  sp : TySpell = sema::sema_ptr_pointee(pe, ib_b_src(bp))
  if spell_i64(sp) and not spell_char_lit(sp) { return Option(AtLoc).Some(AtLoc(k = ib_ks_i64(Sgn.SgS), s = 0, n = 0)) }
  Option(AtLoc).None
}
at_t_ok := fn(k : IbKS, kind : AtK) -> bool {
  if kty_is_ptr(k.ty) { return not at_is_arith(kind) }
  kty_is_int(k.ty) and not sgn_is_none(k.sg) and ib_ks_word(k)
}
## The pointer argument, evaluated.
at_addr := fn(bp : ptr(mut IbB), in out a : rt::Arena, pe : ptr(Expr)) -> Option(VRegId) {
  p := ib_bx(bp, a, pe)?
  if kty_is_ptr(vreg_ty(ib_b_f(bp), usize(p))) { return Option(VRegId).Some(p) }
  ib_no(bp, pe, NyWhy.NwDisagree)
}
at_inst := fn(kind : AtK, k : IbKS, p : VRegId, span : usize) -> IrInst {
  mut it := inst0(Op.OpAtomic)
  it.at = kind
  it.ty = k.ty
  it.sg = k.sg
  op := o_vreg(p)
  set_a(it, op)
  set_span(it, span)
  it
}
at_no := fn(bp : ptr(mut IbB), e : ptr(Expr)) -> CallOut {
  ib_refuse_call(bp, e, NyWhy.NwOutside, Construct.ECallBuiltin)
  CallOut.CoRefused
}
at_out := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), kind : AtK, ah : Option(ptr(mut Arg))) -> CallOut {
  a0 := deref(arg_at(ah, "argument list ended early"))
  lo : Option(AtLoc) = at_loc(bp, a, a0.e)
  match lo {
    Some(l) => {
      tk : IbKS = l.k
      if not at_t_ok(tk, kind) { return at_no(bp, e) }
      po : Option(VRegId) = at_addr(bp, a, a0.e)
      mut p : VRegId = VRegId(0)
      match po { Some(pv) => { p = pv }; None => { return CallOut.CoRefused } }
      f := ib_b_f(bp)
      mut it := at_inst(kind, tk, p, ib_span_of(bp, e))
      if at_nargs(kind) == 1 {
        a1 := deref(arg_at(a0.next, "argument list ended early"))
        vo : Option(VRegId) = ib_value_ctx(bp, a, a1.e, tk)
        match vo { Some(v) => { it.pool = pool_push(f, a, usize(v)); it.n = 1 }; None => { return CallOut.CoRefused } }
      }
      if not at_has_value(kind) { i0 := emit(f, a, it); return CallOut.CoVoid }
      d := ib_fresh(bp, a, tk)
      set_dst(it, d)
      i1 := emit(f, a, it)
      CallOut.CoValue(d)
    }
    None => { at_no(bp, e) }
  }
}
## `volatile::load(p)` and `volatile::store(p, v)` (Concurrency §4): one `load` or `store` of an eight-byte scalar `T`.
at_volatile := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), st : bool, ah : Option(ptr(mut Arg))) -> CallOut {
  a0 := deref(arg_at(ah, "argument list ended early"))
  lo : Option(AtLoc) = at_loc(bp, a, a0.e)
  match lo {
    Some(l) => {
      if not ib_ks_word(l.k) { return at_no(bp, e) }
      po : Option(VRegId) = at_addr(bp, a, a0.e)
      match po {
        Some(p) => {
          op := o_vreg(p)
          if not st { return CallOut.CoValue(ib_load_at(bp, a, op, ib_word_fld(l.k))) }
          a1 := deref(arg_at(a0.next, "argument list ended early"))
          vo : Option(VRegId) = ib_value_ctx(bp, a, a1.e, l.k)
          match vo { Some(v) => { ib_store_at(bp, a, op, ib_word_fld(l.k), v); CallOut.CoVoid }; None => { CallOut.CoRefused } }
        }
        None => { CallOut.CoRefused }
      }
    }
    None => { at_no(bp, e) }
  }
}
## Whether the callee `[cs, cs+cl)` is the program's own: a path (`atomic::load`) that names a function of one of
## its modules, or a bare `fence` the calling module imports. The names of these built-ins are compared as text,
## which says nothing about that.
at_own := fn(bp : ptr(mut IbB), cs : usize, cl : usize) -> bool {
  bv : IbB = deref(bp)
  if ib_after_dot(bv.src, cs) { return false }
  if not ib_span_is_qualified(bv.src, cs, cl) { return raw_name_bound(bp, cs, cl) }
  ri : i64 = lower::resolve_callee_idx(bv.decls, bv.src, cs, cl, bv.mod_s, bv.mod_n)
  if lower::qual_callee_in_head(bv.decls, bv.src, cs, cl, bv.mod_s, bv.mod_n, ri) { return true }
  lower::qual_callee_by_hop(bv.decls, bv.src, cs, cl, bv.mod_s, bv.mod_n) >= 0
}
## The call `e` of the name `[cs, cs+cl)`, which the built-in `nm` has, when `nm` is one of these; `None` leaves
## it to the caller.
pub at_call := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), nm : str, cs : usize, cl : usize, na : usize, ah : Option(ptr(mut Arg))) -> Option(CallOut) {
  if nm == "volatile::load" or nm == "volatile::store" {
    if at_own(bp, cs, cl) { return Option(CallOut).None }
    st := nm == "volatile::store"
    mut want : usize = 1
    if st { want = 2 }
    if na < want or not at_orderings(bp, ah, want) { return Option(CallOut).Some(at_no(bp, e)) }
    return Option(CallOut).Some(at_volatile(bp, a, e, st, ah))
  }
  kind : AtK = at_kind(nm)
  if at_is_none(kind) or at_own(bp, cs, cl) { return Option(CallOut).None }
  mut skip : usize = 0
  if not at_is_fence(kind) { skip = 1 + at_nargs(kind) }
  if na != skip + 1 or not at_orderings(bp, ah, skip) { return Option(CallOut).Some(at_no(bp, e)) }
  if at_is_fence(kind) {
    mut it := inst0(Op.OpAtomic)
    it.at = kind
    set_span(it, ib_span_of(bp, e))
    i := emit(ib_b_f(bp), a, it)
    return Option(CallOut).Some(CallOut.CoVoid)
  }
  Option(CallOut).Some(at_out(bp, a, e, kind, ah))
}

## ── compare-and-swap ──
##
## Its value is the pair `(T, bool)`, a type the program does not write. The declaration `r := atomic::cas_…(…)`
## binds `r` as a tuple local (`IB_TUP_DI`) whose marker is `IB_CAS_DI`: the span is that of `T`, component 0 is
## the value found, component 1, at byte 8, whether the swap happened. Any other use of the call is refused.
CAS_OK_OFF : usize = 8
pub cas_comp := fn(bp : ptr(mut IbB), s : usize, n : usize, k : usize) -> Option(IbTupC) {
  if k == 0 {
    t := ib_name_ks(ib_b_src(bp), s, n)?
    return Option(IbTupC).Some(IbTupC(off = 0, s = s, n = n, size = usize(kty_bytes(t.ty)), sc = true, ty = t.ty, sg = t.sg))
  }
  if k == 1 { return Option(IbTupC).Some(IbTupC(off = CAS_OK_OFF, s = 0, n = 0, size = 1, sc = true, ty = Kty.KBool, sg = Sgn.SgNone)) }
  Option(IbTupC).None
}
## The declaration of `[ns, ns+nl)` by `v`, when `v` is a compare-and-swap; false leaves it to the caller.
pub cas_decl := fn(bp : ptr(mut IbB), in out a : rt::Arena, ns : usize, nl : usize, v : ptr(Expr)) -> bool {
  match deref(v) {
    Expr::Call(cs, cl, na, ah) => {
      nm := lower_layout::intrinsic_callee(ib_b_decls(bp), ib_b_src(bp), cs, cl)
      if nm != "atomic::cas_strong" and nm != "atomic::cas_weak" { return false }
      if at_own(bp, cs, cl) { return false }
      if na != 5 or not at_orderings(bp, ah, 3) or ast::local_type_span(ib_b_src(bp), ns, nl).n != 0 or ib_is_taken(bp, ns, nl) {
        o := at_no(bp, v)
        return true
      }
      cas_bind(bp, a, ns, nl, v, ah)
      true
    }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::StructLit | Expr::Field
      | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try
      | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast
      | Expr::Loop => { false }
  }
}
## The address, the expected value and the new one, evaluated.
CasV := struct { p : VRegId, e : VRegId, n : VRegId }
cas_args := fn(bp : ptr(mut IbB), in out a : rt::Arena, k : IbKS, ah : Option(ptr(mut Arg))) -> Option(CasV) {
  a0 := deref(arg_at(ah, "argument list ended early"))
  a1 := deref(arg_at(a0.next, "argument list ended early"))
  a2 := deref(arg_at(a1.next, "argument list ended early"))
  p := at_addr(bp, a, a0.e)?
  e := ib_value_ctx(bp, a, a1.e, k)?
  n := ib_value_ctx(bp, a, a2.e, k)?
  Option(CasV).Some(CasV(p = p, e = e, n = n))
}
cas_bind := fn(bp : ptr(mut IbB), in out a : rt::Arena, ns : usize, nl : usize, v : ptr(Expr), ah : Option(ptr(mut Arg))) {
  a0 := deref(arg_at(ah, "argument list ended early"))
  lo : Option(AtLoc) = at_loc(bp, a, a0.e)
  match lo {
    Some(l) => {
      if l.n == 0 or not at_t_ok(l.k, AtK.AtCas) { o := at_no(bp, v); return }
      co : Option(CasV) = cas_args(bp, a, l.k, ah)
      match co {
        Some(c) => {
          f := ib_b_f(bp)
          mut it := at_inst(AtK.AtCas, l.k, c.p, ib_span_of(bp, v))
          it.pool = pool_push(f, a, usize(c.e))
          i0 := pool_push(f, a, usize(c.n))
          it.n = 2
          old := ib_fresh(bp, a, l.k)
          set_dst(it, old)
          i1 := emit(f, a, it)
          bk := IbKS(ty = Kty.KBool, sg = Sgn.SgNone)
          ok := ib_fresh(bp, a, bk)
          ox := o_vreg(old)
          oe := o_vreg(c.e)
          i2 := e_cmp(f, a, Cc.CcEq, Sgn.SgNone, l.k.ty, ok, ox, oe)
          fr := new_frame(f, a, 16, 8)
          ib_store_at(bp, a, o_frame(fr), IbFld(off = ByteOff(0), ty = l.k.ty, sg = l.k.sg, be = false), old)
          ib_store_at(bp, a, o_frame(fr), IbFld(off = ByteOff(CAS_OK_OFF), ty = bk.ty, sg = bk.sg, be = false), ok)
          ib_bind_push(bp, a, ns, nl, usize(fr), 1, 0, 0, IB_CAS_DI, l.s, l.n)
        }
        None => {}
      }
    }
    None => { o := at_no(bp, v) }
  }
}

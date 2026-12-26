## selfhost::ir::build::agg_view — views whose elements are structs or enums (#1992; Types §6.4, §7;
## Stdlib appendix §3.5): `ps[lo..hi]` over an array of them, a `Slice(P)` parameter, local, argument and
## result, `s[i]`, `s[i].f`, and `for p in s`.
##
## A child of `ir::build` (Modules §3): it reaches the `ib_*` helpers by bare name.
##
## Such a view meets code of the legacy emitter on either side of a call, so an element is admitted only when
## x86_64's legacy emitter and the builder lay out the same bytes at the same stride (`av_words`). The twins'
## legacy emitters are not proved, so every function that makes or binds such a view is marked
## `fn_agg_field` (`av_note`) and the twins keep it with their legacy emitter.
(Expr, Decl) := ast

## The element layout of a view of the struct or enum spelled `[es, es+en)`: no kernel type, `SgU` to tell it
## from a pair (`ib_vel_pair`). Asked from the declarations alone.
pub av_elem_in := fn(decls : ptr(rt::Vec), src : ptr(u8), in out a : rt::Arena, es : usize, en : usize) -> Option(IbVEl) {
  wo : Option(u64) = av_words(decls, src, a, es, en, 4)
  match wo {
    Some(w) => { Option(IbVEl).Some(IbVEl(ty = Kty.KNone, sg = Sgn.SgU, stride = 8 * usize(w), es = es, en = en, utf8 = false)) }
    None => { Option(IbVEl).None }
  }
}
## Are `el`'s elements structs or enums?
pub av_is := fn(el : IbVEl) -> bool { kty_eq(el.ty, Kty.KNone) and sgn_eq(el.sg, Sgn.SgU) }
## The words of an element: a plain struct whose every field is an 8-byte scalar or such a struct, each at the
## word the ones before it end on; or an enum of scalar components, its tag and its widest payload.
av_words := fn(decls : ptr(rt::Vec), src : ptr(u8), in out a : rt::Arena, es : usize, en : usize, depth : usize) -> Option(u64) {
  if depth == 0 or en == 0 { return Option(u64).None }
  full : IbSpan = ib_type_span_full(src, es, en)
  sdi := lower_layout::struct_decl_of(decls, src, full.s, full.n)
  if sdi < 0 { return av_enum_words(decls, src, a, full) }
  d : Decl = deref(ib_decl_ptr(decls, usize(sdi)))
  if d.is_generic or lower_layout::struct_has_layout_lever(decls, src, full.s, full.n) { return Option(u64).None }
  lk := lower_layout::layout_kind(decls, src, full.s, full.n, a)
  if lower_layout::layout_kind_is_packed(lk) or lower_layout::layout_kind_is_byte(lk) { return Option(u64).None }
  mut f := d.fields_head
  mut w : u64 = 0
  loop {
    match f {
      Some(fq) => {
        fd := deref(ast::fld_p(fq))
        fp := lower_layout::field_byte_place(decls, src, full.s, full.n, fd.ns, fd.nl, a)
        if not fp.addressable or fp.off != i64(8 * w) { return Option(u64).None }
        ko : Option(IbKS) = ib_field_ks(decls, src, fd.ts, fd.tl)
        match ko {
          Some(k) => {
            if kty_bytes(k.ty) != 8 { return Option(u64).None }
            w = w + 1
          }
          None => {
            fsp : IbSpan = ib_type_span_full(src, fd.ts, fd.tl)
            if lower_layout::struct_decl_of(decls, src, fsp.s, fsp.n) < 0 { return Option(u64).None }
            so : Option(u64) = av_words(decls, src, a, fsp.s, fsp.n, depth - 1)
            match so { Some(sw) => { w = w + sw }; None => { return Option(u64).None } }
          }
        }
        f = fd.next
      }
      None => { break }
    }
  }
  if w == 0 or lower_layout::layout_type_size_bytes(decls, src, full.s, full.n, a) != 8 * usize(w) { return Option(u64).None }
  Option(u64).Some(w)
}
av_enum_words := fn(decls : ptr(rt::Vec), src : ptr(u8), in out a : rt::Arena, full : IbSpan) -> Option(u64) {
  if not av_scalar_comps(decls, src, a, full) { return Option(u64).None }
  mut fc := false
  so : Option(IbSt) = ib_enum_named_in(decls, src, a, full.s, full.n, fc)
  match so {
    Some(st) => {
      d : Decl = deref(ib_decl_ptr(decls, st.di))
      if fc or d.is_generic or lower_layout::is_niche_folded(src, full.s, full.n) { return Option(u64).None }
      w := 1 + lower_layout::enum_inst_words(decls, src, full.s, full.n, a)
      if st.size != 8 * w { return Option(u64).None }
      Option(u64).Some(u64(w))
    }
    None => { Option(u64).None }
  }
}
## Is every payload component of the plain enum `full` a scalar? Asked before its layout: a component may be a view
## of the enum itself, and the layout asks for a view's element.
av_scalar_comps := fn(decls : ptr(rt::Vec), src : ptr(u8), in out a : rt::Arena, full : IbSpan) -> bool {
  edi := lower_layout::enum_decl_of(decls, src, full.s, full.n)
  if edi < 0 { return false }
  d : Decl = deref(ib_decl_ptr(decls, usize(edi)))
  if d.is_generic { return false }
  st := IbSt(di = usize(edi), s = full.s, n = full.n, size = 0, align = 8)
  mut f := d.fields_head
  loop {
    match f {
      Some(fq) => {
        fd := deref(ast::fld_p(fq))
        mut i : usize = 0
        while i < fd.arity {
          ko : Option(IbKS) = ib_variant_comp_in(decls, src, a, st, fq, i)
          match ko { Some(k) => {}; None => { return false } }
          i = i + 1
        }
        f = fd.next
      }
      None => { return true }
    }
  }
  false
}

## The element type of a view of `el`, for the function being built. `None` for a scalar or a pair, and in an
## instance where the element's spelling names a type parameter, which the declarations alone do not see.
pub av_st := fn(bp : ptr(mut IbB), in out a : rt::Arena, el : IbVEl) -> Option(IbSt) {
  if not av_is(el) { return Option(IbSt).None }
  sp : IbSpan = ib_sp(bp, a, el.es, el.en)?
  if sp.s != el.es or sp.n != el.en { return Option(IbSt).None }
  so : Option(IbSt) = ib_agg_named(bp, a, el.es, el.en)
  match so { Some(st) => { if st.size == el.stride { return so } }; None => {} }
  Option(IbSt).None
}
## Note that the function makes or binds a view of `el`. Answers false when its elements are of a struct or
## enum type the function cannot name (`av_st`): the caller refuses.
pub av_note := fn(bp : ptr(mut IbB), in out a : rt::Arena, el : IbVEl) -> bool {
  if not av_is(el) { return true }
  so : Option(IbSt) = av_st(bp, a, el)
  match so { Some(st) => { fn_set_agg_field(ib_b_f(bp)); true }; None => { false } }
}
## Do the views of `x` and `y` have one element type? Two structs of one size are two types.
pub av_same := fn(bp : ptr(mut IbB), in out a : rt::Arena, x : IbVEl, y : IbVEl) -> bool {
  if not av_is(x) and not av_is(y) { return true }
  xo : Option(IbSt) = av_st(bp, a, x)
  yo : Option(IbSt) = av_st(bp, a, y)
  match xo {
    Some(xs) => { match yo { Some(ys) => { return xs.di == ys.di }; None => {} } }
    None => {}
  }
  false
}

## The element type of the view local `b` names, when its elements are structs or enums. Asking emits nothing.
pub av_type := fn(bp : ptr(mut IbB), in out a : rt::Arena, b : ptr(Expr)) -> Option(IbSt) {
  wo : Option(IbView) = ib_view_place(bp, a, b)
  match wo { Some(w) => { av_st(bp, a, av_el(w)) }; None => { Option(IbSt).None } }
}
av_el := fn(w : IbView) -> IbVEl { IbVEl(ty = w.ty, sg = w.sg, stride = w.stride, es = w.es, en = w.en, utf8 = w.utf8) }
## The place of `s[ix]` of such a view `gb`: the index, its check against the view's length, the element's
## address. `None` when `gb` is not one (nothing emitted) or the index is refused.
pub av_index_place := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), gb : ptr(Expr), gix : ptr(Expr)) -> Option(IbPlace) {
  so : Option(IbSt) = av_type(bp, a, gb)
  match so {
    Some(st) => {
      w : IbView = ib_view_place(bp, a, gb)?
      iv : VRegId = ib_bound_value(bp, a, gix)?
      q := ib_checked_gep(bp, a, e, IbSeq.SqView(w.fr), iv, w.stride)
      Option(IbPlace).Some(IbPlace(bk = OpndK.OkVReg, bv = i64(usize(q)), di = st.di, s = st.s, n = st.n, off = 0))
    }
    None => { Option(IbPlace).None }
  }
}
## Is the place `b` part of an element of such a view? A `[T]` lends its elements for reading (Memory §4.1), so a
## store there is refused.
pub av_lent := fn(bp : ptr(mut IbB), in out a : rt::Arena, b : ptr(Expr)) -> bool {
  match deref(b) {
    Expr::Field(fb, fs, fl) => { av_lent(bp, a, fb) }
    Expr::Index(ab, ix) => {
      so : Option(IbSt) = av_type(bp, a, ab)
      match so { Some(st) => { true }; None => { av_lent(bp, a, ab) } }
    }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit
      | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Try | Expr::FloatLit
      | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => { false }
  }
}

## `xs[lo..hi]` over the array `gp` of structs or enums: two literal bounds are decided here, any others are
## checked (`ib_sub_view`). `want`, the element layout the position gives, must be the array's.
pub av_range := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), gp : IbAgAt, lo : ptr(Expr), hi : ptr(Expr), want : Option(IbVEl)) -> Option(IbVObj) {
  el : IbVEl = ib_view_elem(bp, a, gp.s, gp.sn)?
  if not av_is(el) or el.stride != gp.stride { return Option(IbVObj).None }
  match want {
    Some(wl) => { if not ib_vel_same(wl, el) or not av_same(bp, a, wl, el) { ib_refuse_expr(bp, e, NyWhy.NwDisagree); return Option(IbVObj).None } }
    None => {}
  }
  lov : Option(i64) = ib_num_value(lo)
  hiv : Option(i64) = ib_num_value(hi)
  mut lits := false
  match lov {
    Some(l) => {
      match hiv {
        Some(h) => {
          if l < 0 or h < l or usize(h) > gp.n { return Option(IbVObj).None }
          lits = true
        }
        None => {}
      }
    }
    None => {}
  }
  bo : Opnd = ib_agat_base(bp, a, gp)
  mut base : VRegId = VRegId(usize(bo.v))
  if opndk_is_frame(bo.k) { base = ib_addr_obj(bp, a, FrameId(usize(bo.v))) }
  if not lits {
    n := ib_konst(bp, a, ib_ks_i64(Sgn.SgU), i64(gp.n))
    return ib_sub_view(bp, a, e, base, n, lo, hi, el)
  }
  l1 : i64 = lov?
  h1 : i64 = hiv?
  fr := ib_new_obj(bp, a, ib_view_st())
  po := ib_ptr_plus(bp, a, base, usize(l1) * gp.stride)
  pv := VRegId(usize(po.v))
  ib_store_field(bp, a, fr, ib_view_ptr_fld(), pv)
  nv := ib_konst(bp, a, ib_ks_i64(Sgn.SgU), h1 - l1)
  ib_store_field(bp, a, fr, ib_view_len_fld(), nv)
  Option(IbVObj).Some(ib_vobj(fr, true, el))
}

## What a `for` over a view of `el` at `p` binds: a copy of each element, in one object the loop reuses.
pub av_for_el := fn(bp : ptr(mut IbB), in out a : rt::Arena, p : VRegId, el : IbVEl) -> Option(IbForEl) {
  st : IbSt = av_st(bp, a, el)?
  mut fe := ib_for_el(p, Kty.KNone, Sgn.SgNone, el.stride)
  fe.fr = ib_new_obj(bp, a, st)
  fe.di = st.di
  fe.s = st.s
  fe.n = st.n
  fe.size = st.size
  fe.align = st.align
  Option(IbForEl).Some(fe)
}

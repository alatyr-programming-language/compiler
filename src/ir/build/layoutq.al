## selfhost::ir::build::layoutq — `size` and `align` of what is no kernel scalar (epic #1992; Types §6).
##
## `ib_bx_layout_q` folds a type NAME the builder lays out itself. Here are the other operands a query folds to a
## constant: a struct outside the builder's own layouts (packed, byte tier), an applied type, a fixed-array type
## or a tuple one, and an array value. The number is `lower_layout`'s, the one the x86_64 legacy fold gives.
##
## Refused, as there: a type inside a generic instance that is not a bare parameter, whose spelling still names the
## parameter; a union, which `ib_bx_layout_q` answers itself where its size is §6.3's; `Option(bool)`, whose niche is
## not laid out yet; a value that is no array; an array where the two routes would differ (below).
(Decl, Expr) := ast

## The query `q`, asked by the call `e`, of the operand `ae`.
pub ib_layout_q_more := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), q : LayoutQ, ae : ptr(Expr)) -> Option(VRegId) {
  mut bo : Option(usize) = lq_array(bp, a, q, ae)
  match bo { Some(b) => {}; None => { if not ib_in_inst(bp) { bo = lq_type(bp, a, q, ae) } } }
  match bo {
    Some(bytes) => {
      k := ib_int_ty(bp, e)?
      return Option(VRegId).Some(ib_konst(bp, a, k, i64(bytes)))
    }
    None => {}
  }
  ib_no_call(bp, e, Construct.ECallLayoutQ)
}
## An array value, where the route it leaves agrees: elements of 8 bytes, or unsigned bytes. Memory §4.3 spells the
## query of a value `typeof(v).size()`, so `size(xs)` has no value of its own there; at any other element the
## legacy fold counts a word for each, and changing that silently is no part of this.
lq_array := fn(bp : ptr(mut IbB), in out a : rt::Arena, q : LayoutQ, ae : ptr(Expr)) -> Option(usize) {
  if lower_ctx::var_name_span(ae).n == 0 { return Option(usize).None }
  apo : Option(IbArrAt) = ib_arr_place(bp, a, ae)
  match apo {
    Some(ap) => {
      byte := ap.stride == 1 and sgn_eq(ap.sg, Sgn.SgU)
      if ap.stride != 8 and not byte { return Option(usize).None }
      match q {
        LqSize => { return Option(usize).Some(ap.n * ap.stride) }
        LqAlign => { return Option(usize).Some(ap.stride) }
      }
    }
    None => {}
  }
  Option(usize).None
}
## A type written as the operand.
lq_type := fn(bp : ptr(mut IbB), in out a : rt::Arena, q : LayoutQ, ae : ptr(Expr)) -> Option(usize) {
  decls := ib_b_decls(bp)
  src := ib_b_src(bp)
  vn := lower_ctx::var_name_span(ae)
  if vn.n != 0 {
    bd : IbBind = ib_lookup(bp, vn.s, vn.n)
    if not ib_bind_is_none(bd) { return Option(usize).None }
    return lq_named(bp, a, q, vn.s, vn.n)
  }
  ## `[T; N]`: `N` elements at `T`'s stride. An empty literal names no element and is no bytes.
  mut es : usize = 0
  mut en : usize = 0
  cnt := lower_layout::array_type_lit(ae, decls, src, es, en)
  if cnt == 0 { match q { LqSize => { return Option(usize).Some(0) }; LqAlign => { return Option(usize).None } } }
  if cnt > 0 {
    zo : Option(usize) = lq_named(bp, a, LayoutQ.LqSize, es, en)
    ao : Option(usize) = lq_named(bp, a, LayoutQ.LqAlign, es, en)
    mut z : usize = 0
    mut al : usize = 0
    match zo { Some(zv) => { z = zv }; None => { return zo } }
    match ao { Some(av) => { al = av }; None => { return ao } }
    if al == 0 { return Option(usize).None }
    ## No rule of the spec gives an array's own alignment (§6.4 gives the stride), so `align([T; N])` is
    ## answered only where the element's alignment and the word agree.
    match q { LqSize => {}; LqAlign => { if al != 8 { return Option(usize).None } } }
    match q {
      LqSize => { return Option(usize).Some((z + al - 1) / al * al * usize(cnt)) }
      LqAlign => { return ao }
    }
  }
  tt := lower_layout::tuple_typearg_span(ae, src)
  if tt.n != 0 {
    ## A tuple literal of values has no narrow type spelled in it, so only a type is taken here.
    if not lower::tuple_span_has_narrow_component(src, tt.s, tt.n) { return Option(usize).None }
    match q {
      LqSize => { return Option(usize).Some(lower_layout::tuple_type_size_bytes(decls, src, tt.s, tt.n, a)) }
      LqAlign => { return Option(usize).Some(lower::tuple_standard_byte_align_value(decls, src, tt.s, tt.n, a)) }
    }
  }
  gi := lower::generic_inst_typearg_span(ae, src)
  if gi.n != 0 { return lq_named(bp, a, q, gi.s, gi.n) }
  Option(usize).None
}
## The type spelled `[s, s+n)`: a scalar, a view, a struct of any layout tier, or an enum the builder lays out.
lq_named := fn(bp : ptr(mut IbB), in out a : rt::Arena, q : LayoutQ, s : usize, n : usize) -> Option(usize) {
  decls := ib_b_decls(bp)
  src := ib_b_src(bp)
  if n == 0 or lower_layout::is_bool_niche_pending(src, s, n) { return Option(usize).None }
  bn := lower_layout::base_type_name(src, s, n)
  if lower_layout::is_union_decl(decls, src, s, n) { return Option(usize).None }
  mut ok := lower_layout::is_view_type(src, s, n) or lower_layout::view_elem_span(src, s, n).n != 0
  ko : Option(IbKS) = ib_name_ks(src, s, n)
  match ko { Some(k) => { ok = true }; None => {} }
  if not ok and lower_layout::struct_decl_of(decls, src, bn.s, bn.n) >= 0 { ok = true }
  if not ok {
    sto : Option(IbSt) = ib_agg_named(bp, a, s, n)
    match sto {
      Some(st) => { match q { LqSize => { return Option(usize).Some(st.size) }; LqAlign => { return Option(usize).Some(st.align) } } }
      None => { return Option(usize).None }
    }
  }
  match q {
    LqSize => { Option(usize).Some(lower_layout::layout_type_size_bytes(decls, src, s, n, a)) }
    LqAlign => { Option(usize).Some(lower_layout::layout_type_align_bytes(decls, src, s, n, a)) }
  }
}

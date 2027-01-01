## selfhost::ir::build::layoutq — `size` and `align` of the operands the builder itself does not lay out (#1992).
##
## A child of `ir::build` (Modules §3): it reaches the `ib_*` helpers by bare name. A layout query is folded to
## a constant and needs no value of the type, so a type the builder cannot build still has an answer here:
## the one legacy x86 folds (`lower::size_fold_bytes`, `lower::align_fold_bytes`), when it is the one Types §6
## gives (`lower::spec_layout`). The fold counts whole words for a small union, an enum's one-byte tag and a
## narrow generic struct; there the query stays refused, as it is for a type the calculator does not read.
Expr := ast::Expr
(SpecBytes, spec_bytes) := lower::spec_layout

## The bytes `q` asks of the operand `ae`, or `None` when the operand is not one of these:
##   * a local array whose stride every emitter agrees on;
##   * a tuple type with a component narrower than a word, `(u64, u8)`;
##   * an array type `[T; N]` over a named type;
##   * a union, a struct or enum the builder does not lay out, an `Option` of a pointer, a view, by its name or
##     as an application (`Slice(u8)`, `Result(usize, m::Error)`).
pub lq_bytes := fn(bp : ptr(mut IbB), in out a : rt::Arena, ae : ptr(Expr), q : LayoutQ) -> Option(usize) {
  none := Option(usize).None
  src := ib_b_src(bp)
  decls := ib_b_decls(bp)
  match deref(ae) {
    Expr::Var(s, n) => {
      if ib_name_local(bp, s, n) { return lq_local(bp, a, s, n, q) }
      w : IbSpan = ib_sp(bp, a, s, n)?
      ko : Option(IbKS) = ib_name_ks(src, w.s, w.n)
      match ko { Some(k) => { return none }; None => {} }
      if ib_targ_str(decls, src, w.s, w.n) { return none }
      sto : Option(IbSt) = ib_agg_named(bp, a, s, n)
      match sto { Some(st) => { none }; None => { lq_type(bp, a, w.s, w.n, q) } }
    }
    Expr::ArrayLit(nel, ah) => {
      tt := lower_layout::tuple_typearg_span(ae, src)
      if tt.n != 0 {
        if lq_names_own(bp, tt.s, tt.n) or not lower::tuple_span_has_narrow_component(src, tt.s, tt.n) { return none }
        due : usize = lq_due(bp, a, tt.s, tt.n, q)?
        mut tb : usize = 0
        match q {
          LqSize => { tb = lower_layout::tuple_type_size_bytes(decls, src, tt.s, tt.n, a) }
          LqAlign => { tb = lower::tuple_standard_byte_align_value(decls, src, tt.s, tt.n, a) }
        }
        if tb != due { return none }
        return Option(usize).Some(tb)
      }
      mut es : usize = 0
      mut en : usize = 0
      cnt := lower_layout::array_type_lit(ae, decls, src, es, en)
      if cnt < 0 or cnt > 0 and lq_names_own(bp, es, en) { return none }
      ## `[T]` is a view type, of two words, and the fold counts one element
      if cnt == 1 {
        mut p := es + en
        while str_at((src + p), 1) == " " { p = p + 1 }
        if str_at((src + p), 1) != ";" { return none }
      }
      match q {
        LqSize => {
          ## no element, no bytes (Types §6.5), and no element type is recorded either
          if cnt == 0 { return Option(usize).Some(0) }
          eb : usize = lq_elem(bp, a, es, en)?
          Option(usize).Some(usize(cnt) * eb)
        }
        LqAlign => { none }
      }
    }
    Expr::Call(cs, cl, na, ah) => {
      gs := lower::generic_inst_typearg_span(ae, src)
      if gs.n == 0 or ib_name_local(bp, cs, cl) { return none }
      w2 : IbSpan = ib_sp(bp, a, gs.s, gs.n)?
      lq_type(bp, a, w2.s, w2.n, q)
    }
    Expr::Num | Expr::BoolLit | Expr::Bin | Expr::If | Expr::Match | Expr::StructLit | Expr::Field
      | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::Index | Expr::Try
      | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast
      | Expr::Loop => { none }
  }
}
## A local array: its elements lie one or eight bytes apart in every emitter, or it is refused.
lq_local := fn(bp : ptr(mut IbB), in out a : rt::Arena, s : usize, n : usize, q : LayoutQ) -> Option(usize) {
  none := Option(usize).None
  mut ro : Option(IbArr) = Option(IbArr).None
  b : IbBind = ib_lookup(bp, s, n)
  match b {
    BdArr(af, ts, tn) => { ro = ib_arr_of(bp, a, ts, tn, false) }
    BdArrI(xf, xn, xes, xen) => { ro = ib_arr_inf_of(bp, a, xn, xes, xen) }
    BdNone | BdVal | BdAgg | BdMem | BdRef | BdView | BdArrRef | BdStr | BdStrs | BdMemRef => {}
  }
  r : IbArr = ro?
  if not ib_stride_agreed(r.stride) { return none }
  match q { LqSize => { Option(usize).Some(r.n * r.stride) }; LqAlign => { Option(usize).Some(r.stride) } }
}
## The size of an array element of the type named `[s, s+n)`.
lq_elem := fn(bp : ptr(mut IbB), in out a : rt::Arena, s : usize, n : usize) -> Option(usize) {
  src := ib_b_src(bp)
  ko : Option(IbKS) = ib_name_ks(src, s, n)
  match ko { Some(k) => { return Option(usize).Some(lower_layout::type_byte_size(src, s, n)) }; None => {} }
  lq_type(bp, a, s, n, LayoutQ.LqSize)
}
## A declared struct, enum or union, or a view, spelled `[s, s+n)`.
lq_type := fn(bp : ptr(mut IbB), in out a : rt::Arena, s : usize, n : usize, q : LayoutQ) -> Option(usize) {
  none := Option(usize).None
  src := ib_b_src(bp)
  decls := ib_b_decls(bp)
  ## the bool niche has no layout yet (`lower_layout::is_bool_niche_pending`)
  if lower_layout::is_bool_niche_pending(src, s, n) { return none }
  if lower_layout::is_niche_folded(src, s, n) {
    nd : usize = lq_due(bp, a, s, n, q)?
    if nd != 8 { return none }
    return Option(usize).Some(8)
  }
  bn := lower_layout::base_type_name(src, s, n)
  known := lower_layout::struct_decl_of(decls, src, bn.s, bn.n) >= 0 or lower_layout::enum_decl_of(decls, src, bn.s, bn.n) >= 0
  if ib_fn_named(bp, bn.s, bn.n) or not known and lower_layout::type_byte_size(src, s, n) != 16 { return none }
  due : usize = lq_due(bp, a, s, n, q)?
  mut b : usize = 0
  match q {
    LqSize => { b = lower::size_fold_bytes(decls, src, s, n, a) }
    LqAlign => { b = lower::align_fold_bytes(decls, src, s, n, a) }
  }
  if b != due { return none }
  Option(usize).Some(b)
}
## What Types §6 gives `q` for the type text `[s, s+n)`. It is asked before the fold: the fold stops the
## compiler at an array length it does not read, and a query in code that never runs must not do that.
lq_due := fn(bp : ptr(mut IbB), in out a : rt::Arena, s : usize, n : usize, q : LayoutQ) -> Option(usize) {
  sb : SpecBytes = spec_bytes(ib_b_decls(bp), ib_b_src(bp), s, n, a)?
  match q { LqSize => { Option(usize).Some(sb.size) }; LqAlign => { Option(usize).Some(sb.align) } }
}
## Does the type text name a type parameter of the instance being built, or a local?
lq_names_own := fn(bp : ptr(mut IbB), s : usize, n : usize) -> bool {
  bv : IbB = deref(bp)
  match bv.gen {
    Some(gp) => {
      g : IbGenSub = deref(gp)
      if ib_names_tparam(bv.src, g, s, n) { return true }
    }
    None => {}
  }
  mut i : usize = 0
  while i < n {
    mut w : usize = 0
    while i + w < n and lower_layout::ll_ident_byte(bv.src, s + i + w) { w = w + 1 }
    if w != 0 and ib_name_local(bp, s + i, w) { return true }
    i = i + w + 1
  }
  false
}

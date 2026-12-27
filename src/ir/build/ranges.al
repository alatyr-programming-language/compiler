## selfhost::ir::build::ranges — the array a range `b[lo..hi]` views (#1591).
##
## A range of an array denotes a view over the array's own storage (Types §6.4), its bounds checked where the
## range is written (Stdlib appendix §3.5). `ib_view_range` builds the view and its check; this module answers
## where the elements are, for each base the builder has a place for: an array local or parameter, an array
## field of a place, and a module array.
(Decl, Expr) := ast
streq := lower_ctx::streq

## The array the range base `b` names, or `None` when it is none whose storage the builder can view.
pub ib_range_arr := fn(bp : ptr(mut IbB), in out a : rt::Arena, b : ptr(Expr)) -> Option(IbArrAt) {
  ap : Option(IbArrAt) = ib_arr_place(bp, a, b)
  match ap { Some(x) => { return ap }; None => {} }
  match deref(b) {
    Expr::Field(fb, fs, fl) => { ib_range_field(bp, a, b, fb, fs, fl) }
    Expr::Var(s, n) => { ib_range_global(bp, a, b) }
    Expr::Num | Expr::BoolLit | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit
      | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try
      | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast
      | Expr::Loop => { Option(IbArrAt).None }
  }
}
## The array field `fb.f` of a place below a name (`p.xs`, `o.in.xs`), whose storage is that name's.
ib_range_field := fn(bp : ptr(mut IbB), in out a : rt::Arena, b : ptr(Expr), fb : ptr(Expr), fs : usize, fl : usize) -> Option(IbArrAt) {
  if (sema::sema_place_root_var(b)).n == 0 { return Option(IbArrAt).None }
  pl : IbPlace = ib_place_of(bp, a, fb)?
  st : IbSt = ib_place_st(bp, a, pl)?
  ap : IbArrAt = ib_arr_field(bp, a, Opnd(k = pl.bk, v = pl.bv), st, fs, fl)?
  Option(IbArrAt).Some(ib_arr_at_base(ib_arr_base(ap), ByteOff(pl.off + usize(ap.off)), ib_arr_layout(ap)))
}
## A module array of one-word elements: its static storage (Memory §2.3), one cell per element.
ib_range_global := fn(bp : ptr(mut IbB), in out a : rt::Arena, b : ptr(Expr)) -> Option(IbArrAt) {
  if not ib_reads_global(bp, b) { return Option(IbArrAt).None }
  dg := ib_global_cells_decl(bp, b)?
  di := usize(dg)
  if not ib_global_addressable(bp, a, di) { return Option(IbArrAt).None }
  d : Decl = deref(ib_decl_ptr(ib_b_decls(bp), di))
  k : IbKS = ib_global_cell_ks(bp, d)?
  ga := ib_global_addr(bp, a, di, d)
  Option(IbArrAt).Some(ib_arr_at_base(o_vreg(ga), ByteOff(0), IbArr(n = usize(lower_layout::global_word_array_cells(d)), ty = k.ty, sg = k.sg, stride = 8)))
}

## The element type spelled for the array base `b` of a range: an array local's or parameter's, a module
## array's, or an array field's, read from the struct that declares it.
pub ib_range_elem := fn(bp : ptr(mut IbB), in out a : rt::Arena, b : ptr(Expr)) -> Option(IbSpan) {
  so : Option(IbSpan) = ib_arr_elem_span(bp, b)
  match so { Some(x) => { return so }; None => {} }
  match deref(b) {
    Expr::Field(fb, fs, fl) => { ib_range_field_elem(bp, a, fb, fs, fl) }
    Expr::Var(s, n) => {
      if not ib_reads_global(bp, b) { return Option(IbSpan).None }
      dg := ib_global_cells_decl(bp, b)?
      d : Decl = deref(ib_decl_ptr(ib_b_decls(bp), usize(dg)))
      lts := ast::local_type_span(ib_b_src(bp), d.name_start, d.name_len)
      ib_range_elem_of(ib_b_src(bp), lts.s, lts.n)
    }
    Expr::Num | Expr::BoolLit | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit
      | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try
      | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast
      | Expr::Loop => { Option(IbSpan).None }
  }
}
## `T` of the array type `[T; N]` spelled `[s, s+n)`.
ib_range_elem_of := fn(src : ptr(u8), s : usize, n : usize) -> Option(IbSpan) {
  es := lower_layout::arr_field_elem_span(src, s, n)
  if es.n == 0 { return Option(IbSpan).None }
  Option(IbSpan).Some(IbSpan(s = es.s, n = es.n))
}
## `T` of the array field `[fs, fs+fl)` of the struct `fb` denotes; asking emits nothing.
ib_range_field_elem := fn(bp : ptr(mut IbB), in out a : rt::Arena, fb : ptr(Expr), fs : usize, fl : usize) -> Option(IbSpan) {
  st : IbSt = ib_agg_type_of(bp, a, fb)?
  src := ib_b_src(bp)
  d : Decl = deref(ib_decl_ptr(ib_b_decls(bp), st.di))
  mut f := d.fields_head
  loop {
    match f {
      Some(fq) => {
        fd := deref(ast::fld_p(fq))
        if fd.nl == fl and streq(src, fd.ns, fd.nl, fs, fl) { return ib_range_elem_of(src, fd.ts, fd.tl) }
        f = fd.next
      }
      None => { break }
    }
  }
  Option(IbSpan).None
}

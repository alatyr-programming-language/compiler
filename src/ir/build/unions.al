## selfhost::ir::build::unions — raw unions (epic #1992; Types §6.3).
##
## A raw union is an untagged overlap: every member's payload starts at byte 0, and no word says which one is
## there. The builder gives it the shape of a struct whose every field lies at offset 0 (`IbSt` of the union's
## declaration; `ib_st_is_enum` answers false), so a member read, a nested projection, a copy and a crossing
## are the struct's own (`lower_layout::field_byte_place` answers 0 for a member). What is a union's alone is
## here: which unions are laid out, and construction.
##
## Which member may be read in checked code is a compile-time fact of the checker's (§6.3 "definitely-active
## analysis"): nothing is tested at run time.
##
## Outside: a member with no component or with several (its payload is a tuple), a narrow or floating-point
## member, a raised `@align`: `lower_layout::union_words` answers whole words, and §6.3's natural size is the
## same number only when every member is made of them.
(Decl, Expr, FieldDecl, Arg) := ast
arg_p := ast::arg_p

## The union named `[s, s+n)`, when every member is one whole-word payload the builder lays out.
pub ib_union_named := fn(bp : ptr(mut IbB), in out a : rt::Arena, s : usize, n : usize) -> Option(IbSt) {
  bv : IbB = deref(bp)
  if n == 0 or not lower_layout::is_union_decl(bv.decls, bv.src, s, n) { return Option(IbSt).None }
  di := lower_layout::enum_decl_of(bv.decls, bv.src, s, n)
  if di < 0 { return Option(IbSt).None }
  d : Decl = deref(ib_decl_ptr(bv.decls, usize(di)))
  if d.is_generic or lower_layout::struct_align_attr(bv.decls, bv.src, s, n) >= 1 { return Option(IbSt).None }
  size := lower_layout::union_words(bv.decls, bv.src, s, n, a) * 8
  mut widest : usize = 0
  mut f := d.fields_head
  loop {
    match f {
      Some(fq) => {
        fd := deref(ast::fld_p(fq))
        if fd.arity != 1 { return Option(IbSt).None }
        w : usize = un_member_bytes(bp, a, fd.ts, fd.tl)
        if w == 0 { return Option(IbSt).None }
        if w > widest { widest = w }
        f = fd.next
      }
      None => { break }
    }
  }
  if widest == 0 or widest != size { return Option(IbSt).None }
  ## The twins' legacy emitters were not measured against this image: such a function stays theirs whole.
  fn_set_agg_field(ib_b_f(bp))
  Option(IbSt).Some(IbSt(di = usize(di), s = s, n = n, size = size, align = 8))
}
## The size of a member's payload `[ts, ts+tn)`: a whole-word scalar, a WORD-tier struct or an enum; 0 for
## any other type.
un_member_bytes := fn(bp : ptr(mut IbB), in out a : rt::Arena, ts : usize, tn : usize) -> usize {
  bv : IbB = deref(bp)
  ## A floating-point member, and one that holds an `f32` (four bytes here, a word in the legacy image), stay out.
  if type_is_float(bv.decls, bv.src, ts, tn) or f32_in_type(bv.src, ts, tn) { return 0 }
  ko : Option(IbKS) = ib_field_ks(bv.decls, bv.src, ts, tn)
  match ko { Some(k) => { if kty_bytes(k.ty) == 8 { return 8 }; return 0 }; None => {} }
  sp : IbSpan = ib_type_span_full(bv.src, ts, tn)
  so : Option(IbSt) = ib_agg_named(bp, a, sp.s, sp.n)
  match so {
    Some(st) => {
      if ib_st_is_union(bp, st) { return 0 }
      if ib_st_is_enum(bp, st) or ib_struct_word(bp, a, st) { return st.size }
    }
    None => {}
  }
  0
}
pub ib_st_is_union := fn(bp : ptr(mut IbB), st : IbSt) -> bool {
  bv : IbB = deref(bp)
  d : Decl = deref(ib_decl_ptr(bv.decls, st.di))
  d.kind == lower_layout::DECL_KIND_ENUM and lower_layout::is_union_decl(bv.decls, bv.src, st.s, st.n)
}
## `U.m(x)` into object `fr` at byte `off`: `x` evaluated, then every byte of the union cleared and the
## payload copied to offset 0 (§6.3 "Construction and activation").
pub ib_union_lit_into := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), st : IbSt, fr : FrameId, off : usize) -> bool {
  match deref(e) {
    Expr::EnumLit(es, el, vs, vl, np, ph) => {
      bv : IbB = deref(bp)
      edi := lower_layout::enum_decl_of(bv.decls, bv.src, es, el)
      if edi >= 0 and usize(edi) == st.di and np == 1 {
        match ph {
          Some(hq) => {
            ga := deref(arg_p(hq))
            if un_store(bp, a, st, vs, vl, ga.e, fr, off) { return true }
          }
          None => {}
        }
      }
    }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit
      | Expr::Field | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try
      | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef
      | Expr::Bitcast | Expr::Loop => {}
  }
  if not ib_b_failed(bp) { ib_refuse_expr(bp, e, NyWhy.NwOutside) }
  false
}
## The payload `x` of member `[ms, ms+ml)` stored: false, refused or not, when it was not.
un_store := fn(bp : ptr(mut IbB), in out a : rt::Arena, st : IbSt, ms : usize, ml : usize, x : ptr(Expr), fr : FrameId, off : usize) -> bool {
  fo : Option(IbFld) = ib_field(bp, a, st, ms, ml)
  match fo {
    Some(fld) => {
      vo : Option(VRegId) = ib_value_ctx(bp, a, x, IbKS(ty = fld.ty, sg = fld.sg))
      match vo {
        Some(v) => {
          un_clear(bp, a, fr, off, 8, st.size)
          ib_store_field(bp, a, fr, ib_fld_plus(fld, off), v)
          return true
        }
        None => { return false }
      }
    }
    None => {}
  }
  so : Option(IbSub) = ib_field_agg(bp, a, st, ms, ml)
  match so {
    Some(sb) => {
      sst := ib_sub_st(sb)
      oo : Option(IbObj) = ib_agg(bp, a, x, sst)
      match oo {
        Some(o) => {
          un_clear(bp, a, fr, off, sst.size, st.size)
          dst := ib_frame_at(bp, a, fr, off)
          osrc := o_frame(o.fr)
          mut it := inst0(Op.OpCopy)
          set_a(it, dst)
          set_b(it, osrc)
          it.n = sst.size
          i := emit(ib_b_f(bp), a, it)
          return true
        }
        None => {}
      }
    }
    None => {}
  }
  false
}
## The words `[from, to)` of the union at byte `off` of `fr` cleared: the ones the payload does not write.
un_clear := fn(bp : ptr(mut IbB), in out a : rt::Arena, fr : FrameId, off : usize, from : usize, to : usize) {
  if from >= to { return }
  z := ib_konst(bp, a, ib_ks_i64(Sgn.SgU), 0)
  mut o := from
  while o < to {
    ib_store_field(bp, a, fr, IbFld(off = ByteOff(off + o), ty = Kty.KI64, sg = Sgn.SgU, be = false), z)
    o = o + 8
  }
}
## May `u.m = v` be built as the store of one field? Only when `m`'s payload is the whole union: a narrower
## member's store must clear the rest (§6.3), which is not built.
pub ib_union_store_ok := fn(bp : ptr(mut IbB), in out a : rt::Arena, st : IbSt, ms : usize, ml : usize) -> bool {
  if not ib_st_is_union(bp, st) { return true }
  fo : Option(IbFld) = ib_field(bp, a, st, ms, ml)
  match fo { Some(fld) => { return st.size == 8 }; None => {} }
  so : Option(IbSub) = ib_field_agg(bp, a, st, ms, ml)
  match so { Some(sb) => { sb.size == st.size }; None => { false } }
}

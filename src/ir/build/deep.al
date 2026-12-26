## selfhost::ir::build::deep — array places below a name (epic #1992).
##
## `build.al` gives a fixed array a place when a NAME holds it. This module gives one to an array FIELD of
## any place the builder resolves: `s.items`, `o.a.items`, `xs[i].arr`, `deref(p).items`. Two questions are
## kept apart, because a place below an index or a `deref` evaluates that index or pointer:
##   - what the array's TYPE is (`ib_deep_agarr_ty`, `ib_deep_arr_ty`), which emits nothing;
##   - where the array IS (`ib_deep_agarr`, `ib_deep_arr`), which evaluates the base once, in source order,
##     each inner index checked at its own site (Memory §1.6 "Store", CG-13), and is asked once.
##
## An array field of struct or enum elements (Types §6.1, §6.4) is laid out where three answers agree: the
## field's byte place (`lower_layout::field_byte_place`), the words the enclosing struct reserves for one
## element (`lower_layout::field_words`), and the element's own size and stride (`ib_agarr_of`). A
## byte-tier element is reserved in whole words and stepped by its bytes, so it is not built here.
(Decl, Expr, FieldDecl) := ast
streq := lower_ctx::streq

## The array field `[fs, fs+fl)` of struct `st`, when its elements are structs or enums the builder lays
## out: the layout, with element 0 `off` bytes into the struct (`bk`/`bv` name no base yet).
ib_agarr_field := fn(bp : ptr(mut IbB), in out a : rt::Arena, st : IbSt, fs : usize, fl : usize) -> Option(IbAgAt) {
  bv : IbB = deref(bp)
  if ib_st_is_enum(bp, st) or ib_st_levered(bp, a, st) { return Option(IbAgAt).None }
  d : Decl = deref(ib_decl_ptr(bv.decls, st.di))
  if d.is_generic { return Option(IbAgAt).None }
  mut f := d.fields_head
  loop {
    match f {
      Some(fq) => {
        fd := deref(ast::fld_p(fq))
        if fd.nl == fl and streq(bv.src, fd.ns, fd.nl, fs, fl) {
          ro : Option(IbAgArr) = ib_agarr_field_ty(bp, a, fd.ts, fd.tl, fd.wsize)
          match ro {
            Some(r) => {
              fp := lower_layout::field_byte_place(bv.decls, bv.src, st.s, st.n, fs, fl, a)
              if not fp.addressable or fp.off < 0 { return Option(IbAgAt).None }
              if usize(fp.off) + ib_agarr_bytes(r) > st.size { return Option(IbAgAt).None }
              return Option(IbAgAt).Some(ib_agarr_at_base(OpndK.OkNone, 0, usize(fp.off), r))
            }
            None => { return Option(IbAgAt).None }
          }
        }
        f = fd.next
      }
      None => { break }
    }
  }
  Option(IbAgAt).None
}
## The field TYPE `[ts, ts+tn)` as such an array of a WORD-tier struct. `wsize` is the length the parser
## recorded for the field; the layout reserves by it, so it must be the type's own.
pub ib_agarr_field_ty := fn(bp : ptr(mut IbB), in out a : rt::Arena, ts : usize, tn : usize, wsize : usize) -> Option(IbAgArr) {
  bv : IbB = deref(bp)
  ro : Option(IbAgArr) = ib_agarr_ty(bp, a, ts, tn)
  match ro {
    Some(r) => {
      st : IbSt = ib_agarr_el(r)
      if r.n != wsize { return Option(IbAgArr).None }
      if not ib_ek_pair(r.ek) and not ib_st_is_enum(bp, st) and ib_st_levered(bp, a, st) { return Option(IbAgArr).None }
      if lower_layout::field_words(bv.decls, bv.src, r.s, r.sn, 1, a) * 8 != r.stride { return Option(IbAgArr).None }
      return ro
    }
    None => {}
  }
  Option(IbAgArr).None
}
## `fa` (a field's array, `ib_agarr_field`) inside the struct at place `pl`.
ib_agarr_in := fn(pl : IbPlace, fa : IbAgAt) -> IbAgAt {
  IbAgAt(bk = pl.bk, bv = pl.bv, off = pl.off + fa.off, n = fa.n, di = fa.di, s = fa.s, sn = fa.sn, size = fa.size, align = fa.align, stride = fa.stride, ek = fa.ek)
}
## The array field `[fs, fs+fl)` of the struct at place `pl`.
pub ib_agarr_field_at := fn(bp : ptr(mut IbB), in out a : rt::Arena, pl : IbPlace, fs : usize, fl : usize) -> Option(IbAgAt) {
  sto : Option(IbSt) = ib_place_st(bp, a, pl)
  match sto {
    Some(st) => {
      fo : Option(IbAgAt) = ib_agarr_field(bp, a, st, fs, fl)
      match fo { Some(fa) => { return Option(IbAgAt).Some(ib_agarr_in(pl, fa)) }; None => {} }
    }
    None => {}
  }
  Option(IbAgAt).None
}
## Is `b` a place whose resolution evaluates something: rooted at, or stepping through, an index or a `deref`?
pub ib_place_steps := fn(b : ptr(Expr)) -> bool { ib_place_has_index(b) or ib_place_derefs(b) }

## `s.items`, `o.a.items`: the aggregate-element array field of a place rooted at a name. Emits nothing.
pub ib_agarr_pure_field := fn(bp : ptr(mut IbB), in out a : rt::Arena, b : ptr(Expr)) -> Option(IbAgAt) {
  match deref(b) {
    Expr::Field(fb, fs, fl) => {
      if ib_place_pure(fb) and not ib_roots_global(bp, fb) {
        plo : Option(IbPlace) = ib_place_of(bp, a, fb)
        match plo { Some(pl) => { return ib_agarr_field_at(bp, a, pl, fs, fl) }; None => {} }
      }
    }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit
      | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try
      | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast
      | Expr::Loop => {}
  }
  Option(IbAgAt).None
}
## Is the place `b` rooted at a module value (whose address is an emitted op)?
pub ib_roots_global := fn(bp : ptr(mut IbB), b : ptr(Expr)) -> bool {
  match deref(b) {
    Expr::Var(s, n) => {
      if ib_names_global(bp, s, n) { return true }
      bd : IbBind = ib_lookup(bp, s, n)
      return ib_bind_is_none(bd)
    }
    Expr::Field(fb, fs, fl) => { return ib_roots_global(bp, fb) }
    Expr::Num | Expr::BoolLit | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit
      | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try
      | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast
      | Expr::Loop => {}
  }
  false
}
ib_bind_is_none := fn(b : IbBind) -> bool {
  match b {
    BdNone => { true }
    BdVal(v, vts, vtn) => { false }
    BdAgg(fr, sd, ts, tn) => { false }
    BdMem(mf, mns) => { false }
    BdMemRef(mrv, mrn) => { false }
    BdArr(af, ats, atn) => { false }
    BdArrI(xf, xn, xes, xen) => { false }
    BdArrRef(qv, qn, qes, qel) => { false }
    BdRef(rv, rsd, rts, rtn) => { false }
    BdView(wf, wes, wen) => { false }
    BdStr(sf) => { false }
    BdFn(fdi) => { false }
  }
}

## The TYPE of the aggregate-element array the place `b` is, at any depth. Emits nothing.
pub ib_deep_agarr_ty := fn(bp : ptr(mut IbB), in out a : rt::Arena, b : ptr(Expr)) -> Option(IbAgArr) {
  po : Option(IbAgAt) = ib_agarr_place(bp, a, b)
  match po { Some(p) => { return Option(IbAgArr).Some(ib_agarr_layout(p)) }; None => {} }
  match deref(b) {
    Expr::Field(fb, fs, fl) => {
      if ib_place_steps(fb) {
        sto : Option(IbSt) = ib_agg_type_of(bp, a, fb)
        match sto {
          Some(st) => {
            fo : Option(IbAgAt) = ib_agarr_field(bp, a, st, fs, fl)
            match fo { Some(fa) => { return Option(IbAgArr).Some(ib_agarr_layout(fa)) }; None => {} }
          }
          None => {}
        }
      }
    }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit
      | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try
      | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast
      | Expr::Loop => {}
  }
  Option(IbAgArr).None
}
## Where that array is. The base's indexes and pointer are evaluated HERE, once: ask only when building.
## `None` has emitted nothing, unless the build has failed.
pub ib_deep_agarr := fn(bp : ptr(mut IbB), in out a : rt::Arena, b : ptr(Expr)) -> Option(IbAgAt) {
  po : Option(IbAgAt) = ib_agarr_place(bp, a, b)
  match po { Some(p) => { return po }; None => {} }
  ty : Option(IbAgArr) = ib_deep_agarr_ty(bp, a, b)
  match ty { Some(t) => {}; None => { return Option(IbAgAt).None } }
  match deref(b) {
    Expr::Field(fb, fs, fl) => {
      plo : Option(IbPlace) = ib_place_of(bp, a, fb)
      match plo { Some(pl) => { return ib_agarr_field_at(bp, a, pl, fs, fl) }; None => {} }
    }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit
      | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try
      | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast
      | Expr::Loop => {}
  }
  if not ib_b_failed(bp) { ib_refuse_expr(bp, b, NyWhy.NwOutside) }
  Option(IbAgAt).None
}
## `ys := xs`, `ys := o.items`, `ys := os[i].items`: a local array of its own (a local never shares another's
## memory), its element type the place's. Answers false when `v` is no such place (nothing emitted).
pub ib_bs_agarr_copy_decl := fn(bp : ptr(mut IbB), in out a : rt::Arena, ns : usize, nl : usize, v : ptr(Expr)) -> bool {
  if lower_layout::ex_is_array_lit(v) { return false }
  ty : Option(IbAgArr) = ib_deep_agarr_ty(bp, a, v)
  match ty {
    Some(r) => {
      fo : Option(FrameId) = ib_agarr_value(bp, a, v, r)
      match fo { Some(fr) => { ib_bind_arr_inf(bp, a, ns, nl, fr, r.n, r.s, r.sn) }; None => {} }
      true
    }
    None => { false }
  }
}

## The kernel-scalar array field of the struct at place `pl`.
ib_arr_field_at := fn(bp : ptr(mut IbB), in out a : rt::Arena, pl : IbPlace, fs : usize, fl : usize) -> Option(IbArrAt) {
  sto : Option(IbSt) = ib_place_st(bp, a, pl)
  match sto {
    Some(st) => {
      if ib_st_is_enum(bp, st) { return Option(IbArrAt).None }
      fo : Option(IbArrAt) = ib_arr_field(bp, a, ib_place_base(pl), st, fs, fl)
      match fo {
        Some(p) => { return Option(IbArrAt).Some(IbArrAt(bk = p.bk, bv = p.bv, off = ByteOff(usize(p.off) + pl.off), n = p.n, ty = p.ty, sg = p.sg, stride = p.stride)) }
        None => {}
      }
    }
    None => {}
  }
  Option(IbArrAt).None
}
## `o.a.xs`, `r.xs` of a by-reference parameter: the kernel-scalar array field of a place rooted at a name.
## Emits nothing.
pub ib_arr_pure_field := fn(bp : ptr(mut IbB), in out a : rt::Arena, fb : ptr(Expr), fs : usize, fl : usize) -> Option(IbArrAt) {
  if not ib_place_pure(fb) or ib_roots_global(bp, fb) { return Option(IbArrAt).None }
  plo : Option(IbPlace) = ib_place_of(bp, a, fb)
  match plo { Some(pl) => { return ib_arr_field_at(bp, a, pl, fs, fl) }; None => {} }
  Option(IbArrAt).None
}
## `xs[i].arr`, `deref(p).arr`: a kernel-scalar array below an index or a `deref`, its base evaluated HERE,
## once. `None` has emitted nothing, unless the build has failed.
pub ib_deep_arr := fn(bp : ptr(mut IbB), in out a : rt::Arena, b : ptr(Expr)) -> Option(IbArrAt) {
  match deref(b) {
    Expr::Field(fb, fs, fl) => {
      if not ib_place_steps(fb) { return Option(IbArrAt).None }
      sto : Option(IbSt) = ib_agg_type_of(bp, a, fb)
      match sto {
        Some(st) => {
          if ib_st_is_enum(bp, st) { return Option(IbArrAt).None }
          fo : Option(IbArrAt) = ib_arr_field(bp, a, o_none(), st, fs, fl)
          match fo { Some(p) => {}; None => { return Option(IbArrAt).None } }
          plo : Option(IbPlace) = ib_place_of(bp, a, fb)
          match plo { Some(pl) => { return ib_arr_field_at(bp, a, pl, fs, fl) }; None => {} }
          if not ib_b_failed(bp) { ib_refuse_expr(bp, b, NyWhy.NwOutside) }
        }
        None => {}
      }
    }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit
      | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try
      | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast
      | Expr::Loop => {}
  }
  Option(IbArrAt).None
}

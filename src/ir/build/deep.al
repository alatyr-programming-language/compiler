## selfhost::ir::build::deep — places below the first field (#1992, Memory §1.6): a field of a module global that
## holds structs, enums, arrays or a `str`; an element of a global array of structs or enums; a `str`
## field wherever its struct lives; and a store through an element (`xs[i].b.c = v`).
##
## A child of `ir::build` (Modules §3): it reaches the `ib_*` helpers by bare name.
##
## A global's bytes are the ones x86_64's data emitter lays down (`lower::emit_global_data_cells`), which walks the
## initializer. `dp_image` proves, field by field, that those words are the ones the builder's own layout
## reads. The twins' data emitters are not proved, so each function that uses such a global is marked
## `fn_agg_field` and the twins keep it with their legacy emitter.
(Arg, Expr, Decl, FieldDecl) := ast
arg_p := ast::arg_p
streq := lower_ctx::streq

## ── the data image of a global ──

## Are the cells the data emitter lays down for the initializer `v` the image of a value of struct `st`:
## each field at the byte its words begin at, and the struct exactly its fields' words? A scalar narrower
## than a word is admitted at the `top` level only (`ib_struct_image_why`'s rule).
pub dp_image := fn(bp : ptr(mut IbB), in out a : rt::Arena, v : ptr(Expr), st : IbSt, top : bool) -> bool {
  nmo : Option(IbSpan) = ib_struct_lit_name(v)
  match nmo {
    Some(nm) => {
      lso : Option(IbSt) = ib_struct_named(bp, a, nm.s, nm.n)
      match lso { Some(ls) => { if ls.di != st.di { return false } }; None => { return false } }
    }
    None => { return false }
  }
  bv : IbB = deref(bp)
  d : Decl = deref(ib_decl_ptr(bv.decls, st.di))
  if d.is_generic or ib_st_levered(bp, a, st) { return false }
  mut f := d.fields_head
  mut g : Option(ptr(mut Arg)) = ib_struct_lit_args(v)
  mut w : usize = 0
  loop {
    match f {
      Some(fq) => {
        fd := deref(ast::fld_p(fq))
        fp := lower_layout::field_byte_place(bv.decls, bv.src, st.s, st.n, fd.ns, fd.nl, a)
        if not fp.addressable or fp.off != i64(8 * w) { return false }
        match g {
          Some(gq) => {
            ga := deref(arg_p(gq))
            co : Option(u64) = dp_field_words(bp, a, ga.e, fd, top)
            match co { Some(c) => { w = w + usize(c) }; None => { return false } }
            g = ga.next
          }
          None => { return false }
        }
        f = fd.next
      }
      None => { break }
    }
  }
  w != 0 and st.size == 8 * w
}
## The words the data emitter lays down for the initializer `e` of field `fd`, when they are the field's. A
## float's are not taken: for an integer literal its cell holds the integer, not the float it converts to.
dp_field_words := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), fd : FieldDecl, top : bool) -> Option(u64) {
  bv : IbB = deref(bp)
  ko : Option(IbKS) = ib_field_ks(bv.decls, bv.src, fd.ts, fd.tl)
  match ko {
    Some(k) => {
      if kty_is_float(k.ty) or (kty_bytes(k.ty) != 8 and not top) { return Option(u64).None }
      if not lower_layout::ex_is_foldable_word(e) { return Option(u64).None }
      return Option(u64).Some(1)
    }
    None => {}
  }
  if ib_spells_str(bv.src, fd.ts, fd.tl) {
    if dp_is_str_lit(e) { return Option(u64).Some(2) }
    return Option(u64).None
  }
  ro : Option(IbArr) = ib_arr_of(bp, a, fd.ts, fd.tl, true)
  match ro {
    Some(r) => {
      if kty_is_float(r.ty) or fd.wsize != r.n or dp_lit_words(e) != r.n { return Option(u64).None }
      return Option(u64).Some(u64(r.n))
    }
    None => {}
  }
  fsp : IbSpan = ib_type_span_full(bv.src, fd.ts, fd.tl)
  so : Option(IbSt) = ib_agg_named(bp, a, fsp.s, fsp.n)
  match so { Some(sub) => { if dp_elem_image(bp, a, e, sub) { return Option(u64).Some(u64(sub.size / 8)) } }; None => {} }
  Option(u64).None
}
## Are the cells laid down for the initializer `e` the image of a struct or enum value of type `st`?
dp_elem_image := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), st : IbSt) -> bool {
  if not ib_st_is_enum(bp, st) { return dp_image(bp, a, e, st, false) }
  if ib_st_is_folded(bp, st) { return st.size == 8 and dp_is_none(bp, e) }
  bv : IbB = deref(bp)
  d : Decl = deref(ib_decl_ptr(bv.decls, st.di))
  if d.is_generic or not ib_enum_scalar_comps(bp, a, st) or dp_enum_float(bp, a, st) { return false }
  if st.size != 8 * (1 + lower_layout::enum_inst_words(bv.decls, bv.src, st.s, st.n, a)) { return false }
  match deref(e) {
    Expr::EnumLit(es, el, vs, vl, np, ph) => {
      lo : Option(IbSt) = ib_enum_named(bp, a, es, el)
      match lo { Some(ls) => { if ls.di != st.di { return false } }; None => { return false } }
      dp_words(ph) == np
    }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit
      | Expr::Field | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try
      | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast
      | Expr::Loop => { false }
  }
}
## Does a variant of the enum `st` carry a float?
dp_enum_float := fn(bp : ptr(mut IbB), in out a : rt::Arena, st : IbSt) -> bool {
  d : Decl = deref(ib_decl_ptr(ib_b_decls(bp), st.di))
  mut f := d.fields_head
  loop {
    match f {
      Some(fq) => {
        fd := deref(ast::fld_p(fq))
        mut i : usize = 0
        while i < fd.arity {
          ko : Option(IbKS) = ib_variant_comp(bp, a, st, fq, i)
          match ko { Some(k) => { if kty_is_float(k.ty) { return true } }; None => {} }
          i = i + 1
        }
        f = fd.next
      }
      None => { break }
    }
  }
  false
}
## The number of values in the list `h` when each folds to one word; one more than the list holds when
## some value does not, so no caller's count matches.
dp_words := fn(h : Option(ptr(mut Arg))) -> usize {
  mut g : Option(ptr(mut Arg)) = h
  mut n : usize = 0
  mut miss : usize = 0
  loop {
    match g {
      Some(gq) => {
        ga := deref(arg_p(gq))
        if not lower_layout::ex_is_foldable_word(ga.e) { miss = 1 }
        n = n + 1
        g = ga.next
      }
      None => { break }
    }
  }
  n + miss
}
## The number of elements of the array literal `e` when each folds to one word, else 0.
dp_lit_words := fn(e : ptr(Expr)) -> usize {
  match deref(e) {
    Expr::ArrayLit(nel, eh) => { if dp_words(eh) == nel { return nel } }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit
      | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::Index | Expr::Try
      | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast
      | Expr::Loop => {}
  }
  0
}
dp_is_str_lit := fn(e : ptr(Expr)) -> bool {
  match deref(e) {
    Expr::StrLit(ss, sl, lbl, ps, pn) => { true }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit
      | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::ArrayLit | Expr::Index | Expr::Try
      | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast
      | Expr::Loop => { false }
  }
}
## Is `e` the literal `None` of a niche-folded enum, the all-zero word (Types §6.2)?
dp_is_none := fn(bp : ptr(mut IbB), e : ptr(Expr)) -> bool {
  match deref(e) {
    Expr::EnumLit(es, el, vs, vl, np, ph) => { np == 0 and vl == 4 and str_at((ib_b_src(bp) + vs), 4) == "None" }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit
      | Expr::Field | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try
      | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast
      | Expr::Loop => { false }
  }
}
## `G = v` of the `mut` struct global `di` (`ib_global_struct`): the value complete in its own object, its
## narrow fields as whole words, then one copy. Answers false when `di` is no such global (nothing emitted).
pub dp_global_assign := fn(bp : ptr(mut IbB), in out a : rt::Arena, di : usize, v : ptr(Expr)) -> bool {
  gd := Option(u64).Some(u64(di))
  sto : Option(IbSt) = ib_global_struct(bp, a, gd, IbGRead.GrPlace)
  match sto {
    Some(st) => {
      if not ib_struct_word(bp, a, st) { fn_set_agg_field(ib_b_f(bp)) }
      oo : Option(IbObj) = ib_agg(bp, a, v, st)
      match oo {
        Some(o) => {
          tmp := ib_new_obj(bp, a, st)
          ib_copy_obj(bp, a, tmp, o.fr, st.size)
          ib_ret_canon(bp, a, tmp, st, 0)
          plo : Option(IbPlace) = ib_global_place(bp, a, gd)
          match plo { Some(pl) => { ib_copy_to_place(bp, a, pl, tmp, st.size) }; None => {} }
        }
        None => {}
      }
      return true
    }
    None => {}
  }
  false
}

## ── arrays below a field, and global arrays of aggregates ──

## Does resolving the place `b` leave nothing to run: a name, field steps, and elements at a literal index?
dp_still := fn(b : ptr(Expr)) -> bool {
  match deref(b) {
    Expr::Var(s, n) => { true }
    Expr::Field(fb, fs, fl) => { dp_still(fb) }
    Expr::Index(ab, ix) => {
      io : Option(i64) = ib_num_value(ix)
      match io { Some(i) => { i >= 0 and dp_still(ab) }; None => { false } }
    }
    Expr::Num | Expr::BoolLit | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit | Expr::EnumLit
      | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Try | Expr::FloatLit | Expr::Slice
      | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => { false }
  }
}
## The array of scalars the field `fb.f` is, when `fb` is a struct place that takes nothing to resolve.
pub dp_arr_field := fn(bp : ptr(mut IbB), in out a : rt::Arena, fb : ptr(Expr), fs : usize, fl : usize) -> Option(IbArrAt) {
  if not dp_still(fb) { return Option(IbArrAt).None }
  dp_arr_in(bp, a, fb, fs, fl)
}
## The same for a base that evaluates something (`xs[i].arr`): asked once, where the access is built.
pub dp_arr_at := fn(bp : ptr(mut IbB), in out a : rt::Arena, b : ptr(Expr)) -> Option(IbArrAt) {
  match deref(b) {
    Expr::Field(fb, fs, fl) => { return dp_arr_in(bp, a, fb, fs, fl) }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit
      | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try
      | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast
      | Expr::Loop => {}
  }
  Option(IbArrAt).None
}
## The type is asked first, so a base that is no such struct is not evaluated.
dp_arr_in := fn(bp : ptr(mut IbB), in out a : rt::Arena, fb : ptr(Expr), fs : usize, fl : usize) -> Option(IbArrAt) {
  sto : Option(IbSt) = ib_agg_type_of(bp, a, fb)
  match sto {
    Some(st) => {
      if ib_st_is_enum(bp, st) { return Option(IbArrAt).None }
      ro : Option(IbArrAt) = ib_arr_field(bp, a, o_frame(FrameId(0)), st, fs, fl)
      match ro {
        Some(r) => {
          plo : Option(IbPlace) = ib_place_of(bp, a, fb)
          match plo {
            Some(pl) => {
              mut at : IbArrAt = r
              at.bk = pl.bk
              at.bv = pl.bv
              at.off = ByteOff(pl.off + usize(r.off))
              return Option(IbArrAt).Some(at)
            }
            None => {}
          }
        }
        None => {}
      }
    }
    None => {}
  }
  Option(IbArrAt).None
}
## The module array of structs or enums the name `[s, s+n)` denotes, no local having the name: `n` elements
## whose cells the data emitter lays down as the element type's own words. Its address is taken where an
## element is reached (`ib_agat_base`), so asking emits nothing.
pub dp_agarr_global := fn(bp : ptr(mut IbB), in out a : rt::Arena, s : usize, n : usize) -> Option(IbAgAt) {
  src := ib_b_src(bp)
  mut gd : Option(u64) = ib_decl_named_at(ib_b_decls(bp), src, s, n, false)
  match gd { Some(x0) => {}; None => { gd = ib_global_decl(bp, s, n) } }
  match gd {
    Some(x) => {
      d : Decl = deref(ib_decl_ptr(ib_b_decls(bp), usize(x)))
      if d.is_fn or d.arity != 0 or ast::binding_is_comptime(src, d.name_start) or not expr_present(d.value) { return Option(IbAgAt).None }
      match deref(d.value) {
        Expr::ArrayLit(nel, eh) => {
          lts := ast::local_type_span(src, d.name_start, d.name_len)
          mut ro : Option(IbAgArr) = Option(IbAgArr).None
          if lts.n != 0 { ro = ib_agarr_ty(bp, a, lts.s, lts.n) } else {
            eso : Option(IbSpan) = ib_agarr_lit_elem(bp, a, d.value)
            match eso { Some(es) => { ro = ib_agarr_of(bp, a, nel, es.s, es.n) }; None => {} }
          }
          match ro {
            Some(r) => {
              if r.n != nel or not dp_elems_image(bp, a, eh, IbSt(di = r.di, s = r.s, n = r.sn, size = r.size, align = r.align)) { return Option(IbAgAt).None }
              fn_set_agg_field(ib_b_f(bp))
              return Option(IbAgAt).Some(IbAgAt(bk = OpndK.OkSym, bv = i64(x), n = r.n, di = r.di, s = r.s, sn = r.sn, size = r.size, align = r.align, stride = r.stride))
            }
            None => {}
          }
        }
        Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit
          | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::Index | Expr::Try
          | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef
          | Expr::Bitcast | Expr::Loop => {}
      }
    }
    None => {}
  }
  Option(IbAgAt).None
}
dp_elems_image := fn(bp : ptr(mut IbB), in out a : rt::Arena, eh : Option(ptr(mut Arg)), st : IbSt) -> bool {
  if st.size % 8 != 0 or (ib_st_is_enum(bp, st) and ib_st_is_folded(bp, st)) { return false }
  mut g : Option(ptr(mut Arg)) = eh
  loop {
    match g {
      Some(gq) => {
        ga := deref(arg_p(gq))
        if not dp_elem_image(bp, a, ga.e, st) { return false }
        g = ga.next
      }
      None => { break }
    }
  }
  true
}

## ── fields wherever the struct lives ──

## The type of the struct or enum field `fb.f` of any base whose own type is known. Asking emits nothing.
pub dp_field_type := fn(bp : ptr(mut IbB), in out a : rt::Arena, fb : ptr(Expr), fs : usize, fl : usize) -> Option(IbSt) {
  sto : Option(IbSt) = ib_agg_type_of(bp, a, fb)
  match sto {
    Some(st) => {
      if ib_st_is_enum(bp, st) { return Option(IbSt).None }
      sbo : Option(IbSub) = ib_field_agg(bp, a, st, fs, fl)
      match sbo { Some(sb) => { return Option(IbSt).Some(ib_sub_st(sb)) }; None => {} }
    }
    None => {}
  }
  Option(IbSt).None
}
## Where the base of a `str` field is: a pointer value, or a place the builder resolves.
DpBase := enum { DbPlace, DbName, DbDeref }
## `v` is the pointer of `DbName`, `pe` the operand of `DbDeref`. Flat for the frozen seed (#912).
DpStr := struct { b : DpBase, v : VRegId, pe : ptr(Expr), off : usize }
## The `str` field `fb.f` of a struct local, parameter, global, element or call result, or of the struct a
## pointer points at. Asking emits nothing.
dp_str_at := fn(bp : ptr(mut IbB), in out a : rt::Arena, fb : ptr(Expr), fs : usize, fl : usize) -> Option(DpStr) {
  match deref(fb) {
    Expr::Var(s, n) => {
      npo : Option(IbPtrAt) = ib_ptr_name_at(bp, s, n)
      match npo {
        Some(np) => {
          po : Option(u64) = dp_str_off(bp, a, np.s, np.n, fs, fl)
          match po { Some(o1) => { return Option(DpStr).Some(DpStr(b = DpBase.DbName, v = np.v, pe = fb, off = usize(o1))) }; None => { return Option(DpStr).None } }
        }
        None => {}
      }
    }
    Expr::Deref(pe) => {
      dpo : Option(IbSpan) = ib_deref_pointee_of(bp, a, fb, pe)
      match dpo {
        Some(ps) => {
          qo : Option(u64) = dp_str_off(bp, a, ps.s, ps.n, fs, fl)
          match qo { Some(o2) => { return Option(DpStr).Some(DpStr(b = DpBase.DbDeref, v = VRegId(0), pe = pe, off = usize(o2))) }; None => {} }
        }
        None => {}
      }
      return Option(DpStr).None
    }
    Expr::Field | Expr::Call | Expr::Index | Expr::Try => {}
    Expr::Num | Expr::BoolLit | Expr::Bin | Expr::If | Expr::Match | Expr::StructLit | Expr::EnumLit | Expr::AddrOf
      | Expr::StrLit | Expr::ArrayLit | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked
      | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => { return Option(DpStr).None }
  }
  sto : Option(IbSt) = ib_agg_type_of(bp, a, fb)
  match sto {
    Some(st) => {
      if ib_st_is_enum(bp, st) { return Option(DpStr).None }
      yo : Option(u64) = ib_str_field(bp, a, st, fs, fl)
      match yo { Some(yf) => { return Option(DpStr).Some(DpStr(b = DpBase.DbPlace, v = VRegId(0), pe = fb, off = usize(yf))) }; None => {} }
    }
    None => {}
  }
  Option(DpStr).None
}
## The byte of `str` field `f` of the struct type spelled `[s, s+n)` behind a pointer: a struct whose fields are
## words of their own, which every x86_64 reader finds at the same byte.
dp_str_off := fn(bp : ptr(mut IbB), in out a : rt::Arena, s : usize, n : usize, fs : usize, fl : usize) -> Option(u64) {
  sto : Option(IbSt) = ib_struct_named(bp, a, s, n)
  match sto {
    Some(st) => {
      if ib_st_levered(bp, a, st) { return Option(u64).None }
      yo : Option(u64) = ib_str_field(bp, a, st, fs, fl)
      match yo { Some(yf) => { if yf % 8 == 0 { return yo } }; None => {} }
    }
    None => {}
  }
  Option(u64).None
}
pub dp_is_str_field := fn(bp : ptr(mut IbB), in out a : rt::Arena, fb : ptr(Expr), fs : usize, fl : usize) -> bool {
  so : Option(DpStr) = dp_str_at(bp, a, fb, fs, fl)
  match so { Some(x) => { true }; None => { false } }
}
## The pair of the `str` field `fb.f` in an object of its own, the base evaluated once.
pub dp_str_field := fn(bp : ptr(mut IbB), in out a : rt::Arena, fb : ptr(Expr), fs : usize, fl : usize) -> Option(FrameId) {
  so : Option(DpStr) = dp_str_at(bp, a, fb, fs, fl)
  match so {
    Some(x) => {
      db : DpBase = x.b
      mut src : Opnd = o_frame(FrameId(0))
      match db {
        DbPlace => {
          plo : Option(IbPlace) = ib_place_of(bp, a, fb)
          match plo {
            Some(pl) => {
              mut q : IbPlace = pl
              q.off = pl.off + x.off
              src = ib_place_addr(bp, a, q)
            }
            None => { return Option(FrameId).None }
          }
        }
        DbName => { fn_set_agg_field(ib_b_f(bp)); src = ib_ptr_plus(bp, a, x.v, x.off) }
        DbDeref => {
          fn_set_agg_field(ib_b_f(bp))
          dv := ib_bx(bp, a, x.pe)?
          if not kty_is_ptr(vreg_ty(ib_b_f(bp), usize(dv))) { return Option(FrameId).None }
          src = ib_ptr_plus(bp, a, dv, x.off)
        }
      }
      fr := ib_new_obj(bp, a, ib_view_st())
      ib_copy_into(bp, a, fr, src, 16)
      Option(FrameId).Some(fr)
    }
    None => { Option(FrameId).None }
  }
}
## `<pl>.f = v` of a `str` field `f` of the struct `st` at place `pl`: the value, then its pair copied in.
## Answers false when `f` is no `str` (nothing emitted).
pub dp_store_str := fn(bp : ptr(mut IbB), in out a : rt::Arena, pl : IbPlace, st : IbSt, fs : usize, fl : usize, v : ptr(Expr)) -> bool {
  yo : Option(u64) = ib_str_field(bp, a, st, fs, fl)
  match yo {
    Some(yf) => {
      wo : Option(IbVObj) = ib_view_value(bp, a, v, Option(IbVEl).Some(ib_str_el()))
      match wo {
        Some(w) => {
          mut q : IbPlace = pl
          q.off = pl.off + usize(yf)
          ib_copy_to_place(bp, a, q, w.fr, 16)
        }
        None => {}
      }
      true
    }
    None => { false }
  }
}
## Is the place `b` inside an object of this function, one no legacy code reads? Its narrow fields are stored
## at their own width; any other memory holds each as a whole word (`ib_store_slot`).
pub dp_own := fn(bp : ptr(mut IbB), b : ptr(Expr)) -> bool {
  match deref(b) {
    Expr::Var(s, n) => {
      if ib_names_global(bp, s, n) { return false }
      bd : IbBind = ib_lookup(bp, s, n)
      match bd {
        BdAgg | BdArr | BdArrI => { true }
        BdNone | BdFn | BdVal | BdMem | BdRef | BdView | BdArrRef | BdStr | BdMemRef => { false }
      }
    }
    Expr::Field(fb, fs, fl) => { dp_own(bp, fb) }
    Expr::Index(ab, ix) => { dp_own(bp, ab) }
    Expr::Num | Expr::BoolLit | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit | Expr::EnumLit
      | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Try | Expr::FloatLit | Expr::Slice
      | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => { false }
  }
}

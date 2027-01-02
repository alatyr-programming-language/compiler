## selfhost::ir::build::views — views whose elements are not kernel scalars (epic #1992).
##
## A view is the `{ptr, len}` pair of Types §7 whatever its element is; `build.al` builds the pair and the
## scalar elements. Here are the element kinds that are values in memory themselves:
##   - a struct or an enum (`[P]`, `Slice(E)`): element `i` is a PLACE at `ptr + i * size(P)` (Types §6.4),
##     read whole or by field like an array's element;
##   - a view (`[str]`, `Slice(Slice(T))`): element `i` is a pair of its own, copied out when read.
## An aggregate element is taken only when its image is the WORD-tier one every x86_64 reader shares
## (`ib_agg_child_why`, IR-39), because a view carries no layout of its own: the function that made it may be
## legacy. The twins' legacy emitters are not measured for these elements, so a function that steps such a run
## (makes a view of a range, indexes one, iterates one) AND lets a view of one in or out is marked `fn_agg_field`
## and they keep it. One that only reads or passes on the pair is not, nor one whose views all start and end in
## it: the run is laid out and stepped by one emitter.
##
## Also here: the view FIELD of a struct (`s.name : str`, `s.items : Slice(T)`), its pair at the field's place
## (Types §6.1), whatever place the struct has.
(Decl, Expr) := ast

## The view field at a place: the pair's byte offset in the struct, and the element layout. Flat (#912).
IbVF := struct { off : usize, ty : Kty, sg : Sgn, stride : usize, es : usize, en : usize, utf8 : bool, ek : IbEK, di : usize }
pub ib_vf_el := fn(x : IbVF) -> IbVEl { IbVEl(ty = x.ty, sg = x.sg, stride = x.stride, es = x.es, en = x.en, utf8 = x.utf8, ek = x.ek, di = x.di) }

## The element layout of a view of the struct, enum or view type spelled `[es, es+en)`; `None` for any other
## element, one with a sub-word scalar inside included. Asking emits nothing.
pub ib_vel_mem := fn(bp : ptr(mut IbB), in out a : rt::Arena, es : usize, en : usize) -> Option(IbVEl) {
  if en == 0 { return Option(IbVEl).None }
  src := ib_b_src(bp)
  full : IbSpan = ib_type_span_full(src, es, en)
  if lower_layout::view_elem_span(src, full.s, full.n).n != 0 {
    io : Option(IbVEl) = ib_view_ty_el(bp, a, full.s, full.n)
    match io {
      Some(iv) => {
        ## A narrow run inside does not cross to legacy code (`ir::sig_has_narrow_view`), so none is taken here.
        if not iv.utf8 and iv.stride < 8 { return Option(IbVEl).None }
        return Option(IbVEl).Some(IbVEl(ty = Kty.KNone, sg = Sgn.SgNone, stride = 16, es = full.s, en = full.n, utf8 = false, ek = IbEK.EkPair, di = 1 + iv.stride))
      }
      None => {}
    }
    return Option(IbVEl).None
  }
  so : Option(IbSt) = ib_agg_named(bp, a, full.s, full.n)
  match so {
    Some(st) => {
      if st.align != 8 or not ib_el_word_image(bp, a, st) { return Option(IbVEl).None }
      return Option(IbVEl).Some(IbVEl(ty = Kty.KNone, sg = Sgn.SgNone, stride = st.size, es = st.s, en = st.n, utf8 = false, ek = IbEK.EkAgg, di = st.di))
    }
    None => {}
  }
  Option(IbVEl).None
}
## Is `st`'s whole image a word per scalar, the one a legacy x86_64 reader steps and reads (IR-39)? A
## niche-folded option is not asked for here.
pub ib_el_word_image := fn(bp : ptr(mut IbB), in out a : rt::Arena, st : IbSt) -> bool {
  if ib_st_is_enum(bp, st) and ib_st_is_folded(bp, st) { return false }
  mut w : usize = 0
  co : Option(Construct) = ib_agg_child_why(bp, a, st.s, st.n, false, w)
  match co { Some(cc) => { false }; None => { w != 0 and w * 8 == st.size } }
}
## The element layout of the view `[ts, ts+tn)` a generic's INSTANCE returns; `None` also when the elements are
## enums, whose instance stays on the legacy path: a legacy caller reads such an element through a local, a
## capture or `deref(f(..).ptr)` as one word, not as the enum's address.
pub ib_inst_ret_view_el := fn(bp : ptr(mut IbB), in out a : rt::Arena, ts : usize, tn : usize) -> Option(IbVEl) {
  eo : Option(IbVEl) = ib_view_ty_el(bp, a, ts, tn)
  match eo {
    Some(el) => { if not ib_ek_eq(el.ek, IbEK.EkAgg) or not ib_st_is_enum(bp, IbSt(di = el.di, s = el.es, n = el.en, size = el.stride, align = 8)) { return eo } }
    None => {}
  }
  Option(IbVEl).None
}
## The element layout of the view TYPE `[ts, ts+tn)`, any element the builder takes a view of.
pub ib_view_ty_el := fn(bp : ptr(mut IbB), in out a : rt::Arena, ts : usize, tn : usize) -> Option(IbVEl) {
  eo : Option(IbVEl) = ib_view_type_elem(ib_b_decls(bp), ib_b_src(bp), a, ts, tn)
  match eo { Some(el) => { return eo }; None => {} }
  if tn == 0 { return Option(IbVEl).None }
  src := ib_b_src(bp)
  tw := lower_layout::sig_type_span(src, ts, tn)
  sp := lower_layout::view_elem_span(src, tw.s, tw.n)
  if sp.n == 0 { return Option(IbVEl).None }
  ib_vel_mem(bp, a, sp.s, sp.n)
}
## The element layout of the view that element `i` of a view (or array) of views is: `[es, es+en)` spells it.
pub ib_pair_inner := fn(bp : ptr(mut IbB), in out a : rt::Arena, es : usize, en : usize) -> Option(IbVEl) {
  if ib_spells_str(ib_b_src(bp), es, en) { return Option(IbVEl).Some(ib_str_el()) }
  ro : Option(IbVEl) = ib_view_ty_el(bp, a, es, en)
  ib_mark_slice_run(bp, ro)
  ro
}
## The function holds a run of views of `eo` (`fn_slice_escapes`).
ib_mark_slice_run := fn(bp : ptr(mut IbB), eo : Option(IbVEl)) {
  match eo { Some(el) => { if ib_vel_legacy_copy(ib_b_src(bp), el) { fn_set_slice_run(ib_b_f(bp)) } }; None => {} }
}
## The same for an array whose elements are the library's struct `[s, s+n)`, when that is a slice.
pub ib_mark_st_slice_run := fn(bp : ptr(mut IbB), in out a : rt::Arena, s : usize, n : usize) {
  eo : Option(IbVEl) = ib_st_view_el(bp, a, s, n)
  ib_mark_slice_run(bp, eo)
}
## Is a run of `el` one the twins' legacy emitters are not measured on (above)?
vw_run_marked := fn(el : IbVEl) -> bool {
  match el.ek {
    IbEK.EkScalar => { false }
    IbEK.EkAgg => { true }
    IbEK.EkPair => { el.di != 0 }
  }
}
## The function steps a run of `el`, or makes a view of one.
pub ib_mark_view := fn(bp : ptr(mut IbB), el : IbVEl) { if vw_run_marked(el) { fn_set_view_step(ib_b_f(bp)) } }
## A view of `el` enters the function (a parameter, a field, a payload, an element, a written pair) or leaves it
## (an argument, a stored pair, its address or its `.ptr`).
pub ib_cross_view := fn(bp : ptr(mut IbB), el : IbVEl) { if vw_run_marked(el) { fn_set_view_cross(ib_b_f(bp)) } }
## The function has a view of `el` from a call, or returns one.
pub ib_call_view := fn(bp : ptr(mut IbB), el : IbVEl) { ib_mark_view(bp, el); ib_cross_view(bp, el) }

## The view field `[fs, fs+fl)` of struct `st`, when the struct reserves exactly the pair for it.
pub ib_view_fld := fn(bp : ptr(mut IbB), in out a : rt::Arena, st : IbSt, fs : usize, fl : usize) -> Option(IbVF) {
  if ib_st_is_enum(bp, st) { return Option(IbVF).None }
  sp : Option(IbSpan) = ib_field_decl_type_span(bp, st.s, st.n, fs, fl)
  match sp {
    Some(ft) => {
      eo : Option(IbVEl) = ib_view_fty(bp, a, ft.s, ft.n)
      match eo {
        Some(el) => {
          fp := lower_layout::field_byte_place(ib_b_decls(bp), ib_b_src(bp), st.s, st.n, fs, fl, a)
          if not fp.addressable or fp.off < 0 or usize(fp.off) + 16 > st.size { return Option(IbVF).None }
          return Option(IbVF).Some(IbVF(off = usize(fp.off), ty = el.ty, sg = el.sg, stride = el.stride, es = el.es, en = el.en, utf8 = el.utf8, ek = el.ek, di = el.di))
        }
        None => {}
      }
    }
    None => {}
  }
  Option(IbVF).None
}
## The element layout of the field TYPE `[ts, ts+tn)` when it is a view the layout gives two words. A run of
## elements narrower than a word is none: the struct may come from or go to a legacy function, which steps
## such a run by the word (`ir::view_is_narrow`), and no signature rule sees inside a struct. Bytes are one:
## every x86_64 emitter steps a `Slice(u8)` by the byte, whichever of the two made the run (measured for `u8` and
## `i8`: index, copy, re-slice and argument, in all four pairings; `u16`, `u32` and `bool` go wrong).
pub ib_view_fty := fn(bp : ptr(mut IbB), in out a : rt::Arena, ts : usize, tn : usize) -> Option(IbVEl) {
  src := ib_b_src(bp)
  full : IbSpan = ib_type_span_full(src, ts, tn)
  if not ib_spells_str(src, full.s, full.n) and lower_layout::view_elem_span(src, full.s, full.n).n == 0 { return Option(IbVEl).None }
  if lower_layout::field_words(ib_b_decls(bp), src, full.s, full.n, 1, a) != 2 or ib_member_elems(ib_b_decls(bp), src, a, full.s, full.n, false) { return Option(IbVEl).None }
  eo : Option(IbVEl) = ib_view_ty_el(bp, a, full.s, full.n)
  match eo { Some(el) => { if not el.utf8 and el.stride < 8 and not kty_eq(el.ty, Kty.KI8) { return Option(IbVEl).None } }; None => {} }
  eo
}
## Does a view field of type `[ts, ts+tn)` have the image a legacy x86_64 reader shares: the pair over a run
## whose stride every emitter agrees on (`str` bytes, or elements of whole words)?
pub ib_view_fld_crosses := fn(bp : ptr(mut IbB), in out a : rt::Arena, ts : usize, tn : usize) -> bool {
  eo : Option(IbVEl) = ib_view_fty(bp, a, ts, tn)
  match eo { Some(el) => { true }; None => { false } }
}
## The struct type of the place expression `b`. Asking emits nothing.
pub ib_place_struct := fn(bp : ptr(mut IbB), in out a : rt::Arena, b : ptr(Expr)) -> Option(IbSt) {
  if ib_place_pure(b) {
    if ib_roots_global(bp, b) { return Option(IbSt).None }
    plo : Option(IbPlace) = ib_place_of(bp, a, b)
    match plo { Some(pl) => { return ib_place_st(bp, a, pl) }; None => { return Option(IbSt).None } }
  }
  if not ib_place_steps(b) { return Option(IbSt).None }
  so : Option(IbSt) = ib_agg_type_of(bp, a, b)
  match so { Some(st) => { if ib_st_is_enum(bp, st) { return Option(IbSt).None } }; None => {} }
  so
}
## The view field that `b.f` reads, when `b` is a struct place. Asking emits nothing.
pub ib_view_fld_of := fn(bp : ptr(mut IbB), in out a : rt::Arena, b : ptr(Expr), fs : usize, fl : usize) -> Option(IbVF) {
  so : Option(IbSt) = ib_place_struct(bp, a, b)
  match so { Some(st) => { return ib_view_fld(bp, a, st, fs, fl) }; None => {} }
  Option(IbVF).None
}
## `b.f` of a view field: the place resolved once, the pair copied out.
pub ib_view_fld_value := fn(bp : ptr(mut IbB), in out a : rt::Arena, b : ptr(Expr), fs : usize, fl : usize) -> Option(IbVObj) {
  xo : Option(IbVF) = ib_view_fld_of(bp, a, b, fs, fl)
  match xo {
    Some(x) => {
      plo : Option(IbPlace) = ib_place_of(bp, a, b)
      match plo {
        Some(pl) => {
          vf := ib_new_obj(bp, a, ib_view_st())
          osrc := ib_place_addr(bp, a, ib_place_at(pl, x.off))
          ib_copy_into(bp, a, vf, osrc, 16)
          return Option(IbVObj).Some(ib_vobj(vf, true, ib_vf_el(x)))
        }
        None => {}
      }
    }
    None => {}
  }
  Option(IbVObj).None
}
## The element layout of the view that a value of the struct type `[s, s+n)` is, when that is the library's
## `Slice(T)` of a run every emitter steps alike (`ib_view_fty`). Asking emits nothing.
pub ib_st_view_el := fn(bp : ptr(mut IbB), in out a : rt::Arena, s : usize, n : usize) -> Option(IbVEl) {
  if n < 5 { return Option(IbVEl).None }
  src := ib_b_src(bp)
  if str_at((src + s), 5) != "Slice" { return Option(IbVEl).None }
  full : IbSpan = ib_type_span_full(src, s, n)
  if full.n < 7 or str_at((src + full.s), 6) != "Slice(" or not ib_slice_is_pair(bp, full.s, full.n) { return Option(IbVEl).None }
  ib_view_fty(bp, a, full.s, full.n)
}
## The struct type of an expression whose value is held as the library's struct whatever its elements are: a name
## bound to one, `deref(p)`, a field behind a pointer, a tuple's component, `x?`. Asking emits nothing.
ib_st_view_type := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr)) -> Option(IbSt) {
  match deref(e) {
    Expr::Var(s, n) => {
      if ib_names_global(bp, s, n) { return Option(IbSt).None }
      bd : IbBind = ib_lookup(bp, s, n)
      match bd {
        BdAgg(fr, sd, ts, tn) => { return ib_agg_type_of(bp, a, e) }
        BdRef(rv, rsd, rts, rtn) => { return ib_agg_type_of(bp, a, e) }
        BdNone | BdVal | BdMem | BdMemRef | BdArr | BdArrI | BdArrRef | BdView | BdStr => {}
      }
    }
    Expr::Deref(pe) => { return ib_deref_agg_type(bp, a, e, pe) }
    Expr::Field(fb, fs, fl) => { if ib_place_derefs(fb) { return ib_deref_field_type(bp, a, fb, fs, fl) } }
    Expr::Index(xb, xi) => {
      to : Option(IbTupSel) = ib_tup_sel(bp, a, xb, xi)
      match to { Some(sel) => { c : IbTupC = sel.c; if not c.sc { return ib_agg_named(bp, a, c.s, c.n) } }; None => {} }
    }
    Expr::Try(ti) => { return ib_agg_type_of(bp, a, e) }
    Expr::Num | Expr::BoolLit | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit
      | Expr::EnumLit | Expr::AddrOf | Expr::StrLit | Expr::ArrayLit
      | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast
      | Expr::Loop => {}
  }
  Option(IbSt).None
}
ib_st_expr_el := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr)) -> Option(IbVEl) {
  so : Option(IbSt) = ib_st_view_type(bp, a, e)
  match so { Some(st) => { return ib_st_view_el(bp, a, st.s, st.n) }; None => {} }
  Option(IbVEl).None
}
## Is `e` a view held as the library's struct?
pub ib_is_st_view := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr)) -> bool {
  eo : Option(IbVEl) = ib_st_expr_el(bp, a, e)
  match eo { Some(el) => { true }; None => { false } }
}
## Such an expression as a view value: the struct built, whose two words are the pair.
pub ib_st_view_value := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr)) -> Option(IbVObj) {
  so : Option(IbSt) = ib_st_view_type(bp, a, e)
  match so {
    Some(st) => {
      eo : Option(IbVEl) = ib_st_view_el(bp, a, st.s, st.n)
      match eo {
        Some(el) => {
          oo : Option(IbObj) = ib_agg_own(bp, a, e, st)
          match oo { Some(o) => { ib_cross_view(bp, el); return Option(IbVObj).Some(ib_vobj(o.fr, o.fresh, el)) }; None => {} }
        }
        None => {}
      }
    }
    None => {}
  }
  Option(IbVObj).None
}
## Element `e` of an array of such structs as a view value, where its position asks for one: the other branch of an
## `if` is a view.
pub ib_st_elem_view_value := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), b : ptr(Expr)) -> Option(IbVObj) {
  ao : Option(IbAgArr) = ib_deep_agarr_ty(bp, a, b)
  match ao {
    Some(r) => {
      if ib_ek_pair(r.ek) { return Option(IbVObj).None }
      eo : Option(IbVEl) = ib_st_view_el(bp, a, r.s, r.sn)
      so : Option(IbSt) = ib_agg_named(bp, a, r.s, r.sn)
      match eo {
        Some(el) => {
          match so {
            Some(st) => {
              oo : Option(IbObj) = ib_agg_own(bp, a, e, st)
              match oo { Some(o) => { ib_cross_view(bp, el); return Option(IbVObj).Some(ib_vobj(o.fr, o.fresh, el)) }; None => {} }
            }
            None => {}
          }
        }
        None => {}
      }
    }
    None => {}
  }
  Option(IbVObj).None
}
## The element layout of the `out` / `in out` view parameter `[s, s+n)` that is bound by reference as the library's
## struct (`ib_view_param`). Asking emits nothing.
ib_ref_view_el := fn(bp : ptr(mut IbB), in out a : rt::Arena, s : usize, n : usize) -> Option(IbVEl) {
  if ib_names_global(bp, s, n) { return Option(IbVEl).None }
  bd : IbBind = ib_lookup(bp, s, n)
  match bd {
    BdRef(rv, rsd, rts, rtn) => {
      return ib_st_view_el(bp, a, rts, rtn)
    }
    BdNone | BdVal | BdAgg | BdMem | BdMemRef | BdArr | BdArrI | BdArrRef | BdView | BdStr => {}
  }
  Option(IbVEl).None
}
## The whole of such a parameter, read as a view value: the pair the caller's place holds now, copied out.
pub ib_ref_view_value := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr)) -> Option(IbVObj) {
  n := lower_layout::ex_var_nl(e)
  if n == 0 { return Option(IbVObj).None }
  s := lower_layout::ex_var_ns(e)
  eo : Option(IbVEl) = ib_ref_view_el(bp, a, s, n)
  match eo {
    Some(el) => {
      plo : Option(IbPlace) = ib_place_name(bp, a, s, n)
      match plo {
        Some(pl) => {
          vf := ib_new_obj(bp, a, ib_view_st())
          osrc := ib_place_addr(bp, a, pl)
          ib_copy_into(bp, a, vf, osrc, 16)
          ib_cross_view(bp, el)
          return Option(IbVObj).Some(ib_vobj(vf, true, el))
        }
        None => {}
      }
    }
    None => {}
  }
  Option(IbVObj).None
}
## `pl` moved `off` bytes further.
ib_place_at := fn(pl : IbPlace, off : usize) -> IbPlace { IbPlace(bk = pl.bk, bv = pl.bv, di = pl.di, s = pl.s, n = pl.n, off = pl.off + off) }
## `s.f = v` of a view field, the struct's place already resolved: the pair built (it may read `s`), then
## copied in. Answers whether the field is one (built, or refused while building the value).
pub ib_bs_view_fld_store := fn(bp : ptr(mut IbB), in out a : rt::Arena, pl : IbPlace, st : IbSt, fs : usize, fl : usize, fv : ptr(Expr)) -> bool {
  xo : Option(IbVF) = ib_view_fld(bp, a, st, fs, fl)
  match xo {
    Some(x) => {
      wo : Option(IbVObj) = ib_view_value(bp, a, fv, Option(IbVEl).Some(ib_vf_el(x)))
      match wo { Some(w) => { ib_cross_view(bp, ib_vobj_el(w)); ib_copy_to_place(bp, a, ib_place_at(pl, x.off), w.fr, 16) }; None => {} }
      return true
    }
    None => {}
  }
  false
}

## The element layout of the view expression `e` is, for the forms that name one without building it: a name,
## a view field, an element of a view of views, a call. Asking emits nothing.
pub ib_view_expr_el := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr)) -> Option(IbVEl) {
  match deref(e) {
    Expr::Var(s, n) => {
      wo : Option(IbView) = ib_view_place(bp, a, e)
      match wo { Some(w) => { return Option(IbVEl).Some(ib_view_el(w)) }; None => {} }
      return ib_ref_view_el(bp, a, s, n)
    }
    Expr::Field(fb, fs, fl) => {
      xo : Option(IbVF) = ib_view_fld_of(bp, a, fb, fs, fl)
      match xo { Some(x) => { return Option(IbVEl).Some(ib_vf_el(x)) }; None => {} }
    }
    Expr::Index(xb, xi) => { return ib_pair_elem(bp, a, xb) }
    Expr::Call(cs, cl, na, ah) => {
      if not ib_is_str_at(bp, cs, cl) and not ib_is_bytes(bp, cs, cl) { return ib_call_view_el(bp, a, cs, cl, na, ah) }
    }
    Expr::Num | Expr::BoolLit | Expr::Bin | Expr::If | Expr::Match | Expr::StructLit
      | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Try
      | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast
      | Expr::Loop => {}
  }
  ib_st_expr_el(bp, a, e)
}
pub ib_view_el := fn(w : IbView) -> IbVEl { IbVEl(ty = w.ty, sg = w.sg, stride = w.stride, es = w.es, en = w.en, utf8 = w.utf8, ek = w.ek, di = w.di) }
## The view that `b[i]` is, when `b` is a view or an array of views. Asking emits nothing.
pub ib_pair_elem := fn(bp : ptr(mut IbB), in out a : rt::Arena, b : ptr(Expr)) -> Option(IbVEl) {
  eo : Option(IbVEl) = ib_view_expr_el(bp, a, b)
  match eo { Some(el) => { if ib_vel_pair(el) { return ib_pair_inner(bp, a, el.es, el.en) }; return Option(IbVEl).None }; None => {} }
  ao : Option(IbAgArr) = ib_deep_agarr_ty(bp, a, b)
  match ao { Some(r) => { if ib_ek_pair(r.ek) { return ib_pair_inner(bp, a, r.s, r.sn) } }; None => {} }
  Option(IbVEl).None
}
## `b[i]` of a view or an array of views: the element's own pair, copied out under the bound check any index
## has (Types §6.4).
pub ib_pair_elem_value := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), b : ptr(Expr), ix : ptr(Expr)) -> Option(IbVObj) {
  io : Option(IbVEl) = ib_pair_elem(bp, a, b)
  match io {
    Some(inner) => {
      eo : Option(IbVEl) = ib_view_expr_el(bp, a, b)
      match eo {
        Some(el) => {
          qo : Option(VRegId) = ib_view_elem_addr(bp, a, e, b, ix)
          match qo { Some(q) => { return Option(IbVObj).Some(ib_vobj(ib_pair_at(bp, a, q), true, inner)) }; None => { return Option(IbVObj).None } }
        }
        None => {}
      }
      apo : Option(IbAgAt) = ib_deep_agarr(bp, a, b)
      match apo {
        Some(ap) => {
          x : IbIx = ib_index_below(bp, a, ap.n, ix)
          plo : Option(IbPlace) = ib_agarr_elem(bp, a, e, ap, x)
          match plo {
            Some(pl) => {
              vf := ib_new_obj(bp, a, ib_view_st())
              osrc := ib_place_addr(bp, a, pl)
              ib_copy_into(bp, a, vf, osrc, 16)
              return Option(IbVObj).Some(ib_vobj(vf, true, inner))
            }
            None => {}
          }
        }
        None => {}
      }
    }
    None => {}
  }
  Option(IbVObj).None
}
## The address of element `ix` of the view expression `b`: the view first, then the index, then the check.
ib_view_elem_addr := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), b : ptr(Expr), ix : ptr(Expr)) -> Option(VRegId) {
  wo : Option(IbVObj) = ib_view_value(bp, a, b, Option(IbVEl).None)
  match wo {
    Some(w) => {
      ib_mark_view(bp, ib_vobj_el(w))
      mut iv : VRegId = VRegId(0)
      x : IbIx = ib_index(bp, a, ix)
      match x {
        IxLit(i) => { iv = ib_konst(bp, a, ib_ks_i64(Sgn.SgU), i64(i)) }
        IxVal(v0) => { iv = v0 }
        IxRefused => { return Option(VRegId).None }
      }
      return Option(VRegId).Some(ib_checked_gep(bp, a, e, IbSeq.SqView(w.fr), iv, w.stride))
    }
    None => {}
  }
  Option(VRegId).None
}
## `b[i]` of a view of structs or enums: the element's place. `None` when `b` is no such view (nothing
## emitted) or the build has failed.
pub ib_view_agg_place := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), b : ptr(Expr), ix : ptr(Expr)) -> Option(IbPlace) {
  eo : Option(IbVEl) = ib_view_expr_el(bp, a, b)
  match eo {
    Some(el) => {
      if not ib_vel_agg(el) { return Option(IbPlace).None }
      qo : Option(VRegId) = ib_view_elem_addr(bp, a, e, b, ix)
      match qo { Some(q) => { return Option(IbPlace).Some(IbPlace(bk = OpndK.OkVReg, bv = i64(usize(q)), di = el.di, s = el.es, n = el.en, off = 0)) }; None => {} }
    }
    None => {}
  }
  Option(IbPlace).None
}
## The struct or enum type of an element of the view `b`. Asking emits nothing.
pub ib_view_agg_type := fn(bp : ptr(mut IbB), in out a : rt::Arena, b : ptr(Expr)) -> Option(IbSt) {
  eo : Option(IbVEl) = ib_view_expr_el(bp, a, b)
  match eo { Some(el) => { if ib_vel_agg(el) { return ib_agg_named(bp, a, el.es, el.en) } }; None => {} }
  Option(IbSt).None
}
## Does the place `b` step through an element of a view? A write there is a write through the view, which the
## builder does not take (a view's writes need the direction the view was made with).
pub ib_place_in_view := fn(bp : ptr(mut IbB), in out a : rt::Arena, b : ptr(Expr)) -> bool {
  match deref(b) {
    Expr::Index(xb, xi) => {
      eo : Option(IbVEl) = ib_view_expr_el(bp, a, xb)
      match eo { Some(el) => { return true }; None => {} }
      return ib_place_in_view(bp, a, xb)
    }
    Expr::Field(fb, fs, fl) => { return ib_place_in_view(bp, a, fb) }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit
      | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Try
      | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast
      | Expr::Loop => {}
  }
  false
}

## A fixed-array PARAMETER `xs : [P; N]` of struct, enum or view elements (#1626's convention: the address of
## the caller's copy, or of the caller's array for an `out` / `in out` one), when its element's image is the
## one a legacy x86_64 caller lays down.
pub ib_agarr_param_of := fn(bp : ptr(mut IbB), in out a : rt::Arena, pm : ast::Param) -> Option(IbAgArr) {
  if not ast::param_is_array(pm) or pm.pps == 0 { return Option(IbAgArr).None }
  ro : Option(IbAgArr) = ib_agarr_of(bp, a, pm.pps, pm.ts, pm.tl)
  match ro {
    Some(r) => {
      if ib_ek_pair(r.ek) or ib_el_word_image(bp, a, ib_agarr_el(r)) { return ro }
    }
    None => {}
  }
  Option(IbAgArr).None
}

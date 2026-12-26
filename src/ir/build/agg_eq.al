## selfhost::ir::build::agg_eq — `==` and `!=` of two structs or two enums (#1992).
##
## The default relation of Stdlib appendix §2.6, built in place: a struct is equal field by field, an enum
## when both hold one variant and its payload is equal, a scalar leaf by value, a pointer by its address,
## a `str` or a slice by content (STD-4), an array element by element. An enum payload is read only
## under its own variant, so the bytes another variant left there never decide the answer.
##
## A child of `ir::build` (Modules §3): it reaches the `ib_*` helpers by bare name.
##
## Refused, never guessed: a walk that meets a type with its own `eq` / `==` / `!=` (the override of
## §2.6), an `@owning` type (its arm is the content of a buffer, STD-6), and a leaf of a type the builder
## has no compare for.
(Expr, Decl, FieldDecl) := ast
param_p := ast::param_p
streq := lower_ctx::streq

## The type of the comparison `l == r`: what either operand is known to be, a place or a call before a
## literal, since a generic enum's literal names no instance. `None` when neither says.
ae_type := fn(bp : ptr(mut IbB), in out a : rt::Arena, l : ptr(Expr), r : ptr(Expr)) -> Option(IbSt) {
  if not ib_is_enum_lit(l) {
    lo : Option(IbSt) = ib_agg_type_of(bp, a, l)
    match lo { Some(x) => { return lo }; None => {} }
  }
  ro : Option(IbSt) = ib_agg_type_of(bp, a, r)
  match ro { Some(y) => { return ro }; None => {} }
  ib_agg_type_of(bp, a, l)
}
## Is operand `e` a value of type `st`? A literal is held to it where it is built (`ib_agg`). Two instances
## of one generic declaration are one type only when spelled alike.
ae_is_type := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), st : IbSt) -> bool {
  if ib_is_enum_lit(e) { return true }
  to : Option(IbSt) = ib_agg_type_of(bp, a, e)
  match to {
    Some(t) => {
      if t.di != st.di or t.size != st.size { return false }
      d : Decl = deref(ib_decl_ptr(ib_b_decls(bp), st.di))
      if not d.is_generic { return true }
      t.n == st.n and streq(ib_b_src(bp), t.s, t.n, st.s, st.n)
    }
    None => { false }
  }
}
## Does evaluating `e` leave every local as it was? A name, a field path, or a variant without a payload.
ae_still := fn(e : ptr(Expr)) -> bool {
  match deref(e) {
    Expr::EnumLit(es, el, vs, vl, np, ph) => { np == 0 }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit
      | Expr::Field | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try
      | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef
      | Expr::Bitcast | Expr::Loop => { ib_place_pure(e) }
  }
}
## `l == r` / `l != r` when an operand is a struct or an enum the builder lays out; `None`, with nothing
## refused, for any other pair.
pub agg_eq_type := fn(bp : ptr(mut IbB), in out a : rt::Arena, l : ptr(Expr), r : ptr(Expr)) -> Option(IbSt) {
  if not ib_vty_is_agg(sty_get_cur(l)) or not ib_vty_is_agg(sty_get_cur(r)) { return Option(IbSt).None }
  ae_type(bp, a, l, r)
}
## The comparison `e` at type `st` (`agg_eq_type`): both operands are evaluated, left then right, then:
##   r = false; block X { for each leaf { if leaf(l) != leaf(r) { br X } }; r = true }
pub agg_eq_bx := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), neg : bool, l : ptr(Expr), r : ptr(Expr), st : IbSt) -> Option(VRegId) {
  if not ae_is_type(bp, a, l, st) or not ae_is_type(bp, a, r, st) { return ib_no_at(bp, e, Construct.EBinAggEq) }
  lo : Option(IbObj) = ib_agg(bp, a, l, st)
  mut x : FrameId = FrameId(0)
  match lo {
    Some(o) => {
      x = o.fr
      ## A local is compared as it was when the left operand was evaluated.
      if not o.fresh and not ae_still(r) {
        x = ib_new_obj(bp, a, st)
        ib_copy_obj(bp, a, x, o.fr, st.size)
      }
    }
    None => { return Option(VRegId).None }
  }
  ro : Option(IbObj) = ib_agg(bp, a, r, st)
  mut y : FrameId = x
  match ro { Some(p) => { y = p.fr }; None => { return Option(VRegId).None } }
  mut miss : i64 = 0
  if neg { miss = 1 }
  res := ib_konst(bp, a, ib_bool_ks(), miss)
  f := ib_b_f(bp)
  lx := new_label(f)
  i1 := e_open(f, a, Op.OpBlock, lx)
  ok := ae_walk(bp, a, st, x, y, 0, lx)
  if not ok {
    if ib_b_failed(bp) { return Option(VRegId).None }
    return ib_no_at(bp, e, Construct.EBinAggEq)
  }
  hit := ib_konst(bp, a, ib_bool_ks(), 1 - miss)
  ib_mov(bp, a, res, hit)
  ib_plain(bp, a, Op.OpEnd)
  Option(VRegId).Some(res)
}
## Leave for `lx` unless `p` and `q`, two values of kernel type `k`, are equal. Two floats compare as `==`
## compares them (Concurrency §7.5): a NaN equals nothing, and `-0.0` equals `0.0`.
ae_leaf := fn(bp : ptr(mut IbB), in out a : rt::Arena, k : Kty, p : VRegId, q : VRegId, lx : LabelId) {
  d := ib_fresh(bp, a, ib_bool_ks())
  op := o_vreg(p)
  oq := o_vreg(q)
  if kty_is_float(k) {
    mut it := st_mk(Op.OpFCmp, k, Sgn.SgNone, Mode.MdNone)
    it.cc = Cc.CcNe
    set_dst(it, d)
    set_a(it, op)
    set_b(it, oq)
    i0 := emit(ib_b_f(bp), a, it)
  } else { i1 := e_cmp(ib_b_f(bp), a, Cc.CcNe, Sgn.SgNone, k, d, op, oq) }
  od := o_vreg(d)
  i2 := e_br(ib_b_f(bp), a, Op.OpBrIf, od, lx)
}
## The scalar leaf at place `fd` of both objects.
ae_word := fn(bp : ptr(mut IbB), in out a : rt::Arena, x : FrameId, y : FrameId, fd : IbFld, lx : LabelId) {
  p := ib_load_field(bp, a, x, fd)
  q := ib_load_field(bp, a, y, fd)
  ae_leaf(bp, a, fd.ty, p, q, lx)
}
## The `n` elements at `p` and at `q`, `stride` bytes apart, each a scalar of type `fd`:
##   i = 0; block D { loop T { if i >= n { br D }; if p[i] != q[i] { br lx }; i = i + 1; br T } }
## `i < n` holds at each read, so the reads are in both runs and `i + 1` cannot overflow (V10).
ae_run := fn(bp : ptr(mut IbB), in out a : rt::Arena, p : VRegId, q : VRegId, n : VRegId, fd : IbFld, stride : usize, lx : LabelId) {
  u := ib_ks_i64(Sgn.SgU)
  iv := ib_konst(bp, a, u, 0)
  f := ib_b_f(bp)
  ld := new_label(f)
  lt := new_label(f)
  i1 := e_open(f, a, Op.OpBlock, ld)
  i2 := e_open(f, a, Op.OpLoop, lt)
  done := ib_fresh(bp, a, ib_bool_ks())
  oi := o_vreg(iv)
  on := o_vreg(n)
  i3 := e_cmp(f, a, Cc.CcGe, Sgn.SgU, Kty.KI64, done, oi, on)
  od := o_vreg(done)
  i4 := e_br(f, a, Op.OpBrIf, od, ld)
  pi := ib_gep(bp, a, p, iv, stride)
  opi := o_vreg(pi)
  vp := ib_load_at(bp, a, opi, fd)
  qi := ib_gep(bp, a, q, iv, stride)
  oqi := o_vreg(qi)
  vq := ib_load_at(bp, a, oqi, fd)
  ae_leaf(bp, a, fd.ty, vp, vq, lx)
  one := o_imm(1)
  step := ib_proven(bp, a, Op.OpAdd, u, iv, one)
  ib_mov(bp, a, iv, step)
  ib_br(bp, a, lt)
  ib_plain(bp, a, Op.OpEnd)
  ib_plain(bp, a, Op.OpEnd)
}
## The view pair at byte `off` of both objects, by content: one length and equal elements.
ae_view := fn(bp : ptr(mut IbB), in out a : rt::Arena, x : FrameId, y : FrameId, off : usize, el : IbVEl, lx : LabelId) {
  lf := ib_fld_plus(ib_view_len_fld(), off)
  n := ib_load_field(bp, a, x, lf)
  m := ib_load_field(bp, a, y, lf)
  ae_leaf(bp, a, lf.ty, n, m, lx)
  pf := ib_fld_plus(ib_view_ptr_fld(), off)
  p := ib_load_field(bp, a, x, pf)
  q := ib_load_field(bp, a, y, pf)
  ae_run(bp, a, p, q, n, ib_word_fld(IbKS(ty = el.ty, sg = el.sg)), el.stride, lx)
}
## The value of type `st` at byte `off` of both objects. False when a part has no compare here.
ae_walk := fn(bp : ptr(mut IbB), in out a : rt::Arena, st : IbSt, x : FrameId, y : FrameId, off : usize, lx : LabelId) -> bool {
  if ib_b_failed(bp) or ae_own_eq(bp, a, st) { return false }
  if ib_st_is_enum(bp, st) { return ae_enum(bp, a, st, x, y, off, lx) }
  bv : IbB = deref(bp)
  d : Decl = deref(ib_decl_ptr(bv.decls, st.di))
  mut g := d.fields_head
  loop {
    match g {
      Some(gq) => {
        fd := deref(ast::fld_p(gq))
        if not ae_field(bp, a, st, fd.ns, fd.nl, x, y, off, lx) { return false }
        g = fd.next
      }
      None => { break }
    }
  }
  true
}
## Field `[fs, fs+fl)` of the struct `st` at byte `off` of both objects.
ae_field := fn(bp : ptr(mut IbB), in out a : rt::Arena, st : IbSt, fs : usize, fl : usize, x : FrameId, y : FrameId, off : usize, lx : LabelId) -> bool {
  fo : Option(IbFld) = ib_field(bp, a, st, fs, fl)
  match fo { Some(fd) => { ae_word(bp, a, x, y, ib_fld_plus(fd, off), lx); return true }; None => {} }
  so : Option(u64) = ib_str_field(bp, a, st, fs, fl)
  match so { Some(sf) => { ae_view(bp, a, x, y, off + usize(sf), ib_str_el(), lx); return true }; None => {} }
  go : Option(IbSub) = ib_field_agg(bp, a, st, fs, fl)
  match go { Some(sb) => { return ae_walk(bp, a, ib_sub_st(sb), x, y, off + sb.off, lx) }; None => {} }
  xb := ib_addr_obj(bp, a, x)
  yb := ib_addr_obj(bp, a, y)
  ao : Option(IbArrAt) = ib_arr_field(bp, a, o_vreg(xb), st, fs, fl)
  match ao {
    Some(at) => {
      place := off + usize(at.off)
      p := ae_plus(bp, a, xb, place)
      q := ae_plus(bp, a, yb, place)
      n := ib_konst(bp, a, ib_ks_i64(Sgn.SgU), i64(at.n))
      ae_run(bp, a, p, q, n, ib_word_fld(IbKS(ty = at.ty, sg = at.sg)), at.stride, lx)
      return true
    }
    None => {}
  }
  false
}
## The enum `st` at byte `off` of both objects: one tag, then the payload of the variant both hold.
ae_enum := fn(bp : ptr(mut IbB), in out a : rt::Arena, st : IbSt, x : FrameId, y : FrameId, off : usize, lx : LabelId) -> bool {
  ## A niche-folded `Option(ptr(T))` is one word, the pointer or null (Types §6.2).
  if ib_st_is_folded(bp, st) { ae_word(bp, a, x, y, ib_fld_plus(ib_folded_comp_fld(), off), lx); return true }
  tf := ib_fld_plus(ib_tag_fld(), off)
  tag := ib_load_field(bp, a, x, tf)
  tag2 := ib_load_field(bp, a, y, tf)
  ae_leaf(bp, a, tf.ty, tag, tag2, lx)
  bv : IbB = deref(bp)
  d : Decl = deref(ib_decl_ptr(bv.decls, st.di))
  mut g := d.fields_head
  loop {
    match g {
      Some(gq) => {
        fd := deref(ast::fld_p(gq))
        if fd.arity != 0 {
          vo : Option(i64) = ib_variant_disc(bp, a, st, gq)
          match vo {
            Some(disc) => {
              t := ib_eq_const(bp, a, tag, disc)
              ib_open_if(bp, a, t)
              mut i : usize = 0
              while i < fd.arity {
                if not ae_comp(bp, a, st, gq, i, x, y, off, lx) { return false }
                i = i + 1
              }
              ib_plain(bp, a, Op.OpElse)
              ib_plain(bp, a, Op.OpEnd)
            }
            None => { return false }
          }
        }
        g = fd.next
      }
      None => { break }
    }
  }
  true
}
## Payload component `i` of variant `vq` of the enum `st` at byte `off` of both objects.
ae_comp := fn(bp : ptr(mut IbB), in out a : rt::Arena, st : IbSt, vq : ptr(mut FieldDecl), i : usize, x : FrameId, y : FrameId, off : usize, lx : LabelId) -> bool {
  ko : Option(IbKS) = ib_variant_comp(bp, a, st, vq, i)
  match ko { Some(k) => { ae_word(bp, a, x, y, ib_fld_plus(ib_comp_fld(i, k), off), lx); return true }; None => {} }
  fo : Option(IbSt) = ib_variant_comp_folded(bp, a, st, vq, i)
  match fo {
    Some(fst) => {
      ae_word(bp, a, x, y, ib_fld_plus(ib_comp_fld(i, IbKS(ty = Kty.KPtr, sg = Sgn.SgNone)), off), lx)
      return true
    }
    None => {}
  }
  wo : Option(IbCompAgg) = ib_variant_view(bp, a, st, vq, i)
  match wo {
    Some(vw) => {
      eo : Option(IbVEl) = ib_view_type_elem(ib_b_decls(bp), ib_b_src(bp), a, vw.s, vw.n)
      match eo {
        Some(el) => {
          if kty_eq(el.ty, Kty.KNone) { return false }
          ae_view(bp, a, x, y, off + vw.off, el, lx)
          return true
        }
        None => { return false }
      }
    }
    None => {}
  }
  so : Option(IbSub) = ib_variant_sub(bp, a, st, vq, i)
  match so { Some(sb) => { return ae_walk(bp, a, ib_sub_st(sb), x, y, off + sb.off, lx) }; None => {} }
  false
}
## The address `p + off` as a register.
ae_plus := fn(bp : ptr(mut IbB), in out a : rt::Arena, p : VRegId, off : usize) -> VRegId {
  if off == 0 { return p }
  one := ib_konst(bp, a, ib_ks_i64(Sgn.SgU), 1)
  ib_gep(bp, a, p, one, off)
}
## Has `st` a relation of its own: an `@owning` declaration, or a concrete `eq` / `==` / `!=` with a parameter
## of that type, held by value or by address?
ae_own_eq := fn(bp : ptr(mut IbB), in out a : rt::Arena, st : IbSt) -> bool {
  bv : IbB = deref(bp)
  d : Decl = deref(ib_decl_ptr(bv.decls, st.di))
  if ae_owning(bv.src, d) { return true }
  nd := rt::vec_len(deref(bv.decls))
  mut i : usize = 0
  while i < nd {
    o : Decl = deref(ib_decl_ptr(bv.decls, i))
    if o.kind == lower_layout::DECL_KIND_FN and not o.is_generic and o.name_len == 2 {
      nm := str_at((bv.src + o.name_start), o.name_len)
      if nm == "eq" or nm == "==" or nm == "!=" {
        if ae_takes(bp, o, st.di) { return true }
      }
    }
    i = i + 1
  }
  false
}
## Does a parameter of the function `o` have the type declared at `di`, itself or behind `ptr(…)`?
ae_takes := fn(bp : ptr(mut IbB), o : Decl, di : usize) -> bool {
  bv : IbB = deref(bp)
  mut g := o.params_head
  loop {
    match g {
      Some(gq) => {
        pm := deref(param_p(gq))
        full : IbSpan = ib_type_span_full(bv.src, pm.ts, pm.tl)
        if ae_names(bp, full.s, full.n, di) { return true }
        ta := lower_layout::typearg_at(bv.src, full.s, full.n, 0)
        if ta.n != 0 and ae_names(bp, ta.s, ta.n, di) { return true }
        g = pm.next
      }
      None => { break }
    }
  }
  false
}
ae_names := fn(bp : ptr(mut IbB), s : usize, n : usize, di : usize) -> bool {
  bv : IbB = deref(bp)
  bn := lower_layout::base_type_name(bv.src, s, n)
  sdi := lower_layout::struct_decl_of(bv.decls, bv.src, bn.s, bn.n)
  if sdi >= 0 and usize(sdi) == di { return true }
  edi := lower_layout::enum_decl_of(bv.decls, bv.src, bn.s, bn.n)
  edi >= 0 and usize(edi) == di
}
## Is the type declaration `d` marked `@owning`, between its name and its first field?
ae_owning := fn(src : ptr(u8), d : Decl) -> bool {
  match d.fields_head {
    Some(gq) => {
      fd := deref(ast::fld_p(gq))
      mut p := d.name_start + d.name_len
      while p + 7 <= fd.ns {
        if str_at((src + p), 7) == "@owning" { return true }
        p = p + 1
      }
      false
    }
    None => { false }
  }
}

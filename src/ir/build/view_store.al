## selfhost::ir::build::view_store — `s[i] = v` through a view of scalars, `r := s` and `s = r` of view
## locals (#1992; Types §6.4, §7).
##
## A child of `ir::build` (Modules §3): it reaches the `ib_*` helpers by bare name.
##
## The element lies behind the view's pointer, so the store is the one an array element takes, at the address a
## read of `s[i]` loads from. The order is Types §6.4's: the base and the index, the value, the bounds check
## over the base and the index AS EVALUATED, the store. A value that may write a local is therefore built
## after the view's pair and the index are copied. Whether the elements may be written at all is sema's answer.
(Expr, Stmt) := ast

## Build `b[ix] = v` when `b` names a view of a scalar element; false, with nothing built, for anything else. A
## view with no spelled element (`str`, the `[u8]` of `bytes`) is read-only.
pub vs_store := fn(bp : ptr(mut IbB), in out a : rt::Arena, b : ptr(Expr), ix : ptr(Expr), v : ptr(Expr)) -> bool {
  vwo : Option(IbView) = ib_view_place(bp, a, b)
  match vwo {
    Some(vw) => {
      if vw.utf8 or vw.en == 0 or kty_eq(vw.ty, Kty.KNone) { return false }
      vs_store_at(bp, a, vw, ix, v)
      return true
    }
    None => {}
  }
  false
}
vs_store_at := fn(bp : ptr(mut IbB), in out a : rt::Arena, vw : IbView, ix : ptr(Expr), v : ptr(Expr)) {
  quiet := vs_quiet(v)
  mut fr := vw.fr
  if not quiet {
    fr = ib_new_obj(bp, a, ib_view_st())
    ib_copy_obj(bp, a, fr, vw.fr, 16)
  }
  u := ib_ks_i64(Sgn.SgU)
  mut iv : VRegId = VRegId(0)
  x : IbIx = ib_index(bp, a, ix)
  match x {
    IxLit(i) => { iv = ib_konst(bp, a, u, i64(i)) }
    IxVal(v0) => {
      iv = v0
      if not quiet {
        iv = ib_fresh(bp, a, u)
        ib_mov(bp, a, iv, v0)
      }
    }
    IxRefused => { return }
  }
  k := IbKS(ty = vw.ty, sg = vw.sg)
  vo : Option(VRegId) = ib_value_ctx(bp, a, v, k)
  match vo {
    Some(vv) => {
      q := ib_checked_gep(bp, a, ix, IbSeq.SqView(fr), iv, vw.stride)
      oq := o_vreg(q)
      ib_store_at(bp, a, oq, IbFld(off = ByteOff(0), ty = vw.ty, sg = vw.sg, be = false), vv)
    }
    None => {}
  }
}
## Can evaluating `e` write no local? A literal, a name, and an operator, a field, an element or a pointee over
## such parts. A call may write one through an `out` argument or a pointer.
vs_quiet := fn(e : ptr(Expr)) -> bool {
  match deref(e) {
    Expr::Num | Expr::BoolLit | Expr::FloatLit | Expr::StrLit | Expr::Var => { true }
    Expr::Bin(op, l, r) => { vs_quiet(l) and vs_quiet(r) }
    Expr::Field(b, s, n) => { vs_quiet(b) }
    Expr::Index(b, i) => { vs_quiet(b) and vs_quiet(i) }
    Expr::Deref(p) => { vs_quiet(p) }
    Expr::Unchecked(x) => { vs_quiet(x) }
    Expr::If | Expr::Match | Expr::Call | Expr::StructLit | Expr::EnumLit | Expr::AddrOf | Expr::ArrayLit | Expr::Try
      | Expr::Slice | Expr::CompField | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => { false }
  }
}
## `r := s` of a view local `s`, for whose copy sema records no type: a pair of its own, the same elements.
## False, with nothing built, when `v` is no such name.
pub vs_copy := fn(bp : ptr(mut IbB), in out a : rt::Arena, h : ptr(mut Stmt), ns : usize, nl : usize, v : ptr(Expr)) -> bool {
  vwo : Option(IbView) = ib_view_place(bp, a, v)
  match vwo {
    Some(vw) => { ib_bs_view_decl(bp, a, h, ns, nl, IbSpan(s = 0, n = 0), v) }
    None => { false }
  }
}
## `s = v` of the view local `s` in object `fr`: `v` is evaluated as a view of the same elements, then
## its pair is copied over the one `s` holds. A `v` that reads `s` (`s = s[1..n]`) is a finished pair by then.
pub vs_repoint := fn(bp : ptr(mut IbB), in out a : rt::Arena, h : ptr(mut Stmt), fr : FrameId, el : IbVEl, v : ptr(Expr)) {
  wo : Option(IbVObj) = ib_view_value(bp, a, v, Option(IbVEl).Some(el))
  match wo {
    Some(w) => {
      wl := ib_vobj_el(w)
      if not ib_vel_same(el, wl) or not av_same(bp, a, el, wl) { ib_refuse_assign(bp, h, Construct.SAssignView); return }
      ib_copy_obj(bp, a, fr, w.fr, 16)
    }
    None => { ib_refuse_assign(bp, h, Construct.SAssignView) }
  }
}

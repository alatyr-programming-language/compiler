## selfhost::ir::build::tuples — tuples and fixed arrays that cross a call, and the literals no annotation
## types (epic #1992; Types §6.1, §6.4; Functions §4.1).
##
## A RESULT of tuple or fixed-array type travels as its words, like a struct result: one word per component of
## a tuple of 64-bit scalars or per element of an array of them, and the packed bytes of a `[u8; N]` of up to 16
## bytes in one or two words. Those are the shapes the x86_64 legacy emitter returns, so the two sides of a call
## may come from different selectors there. The register twins' legacy emitters are not measured for them: a
## function on either side stays theirs whole (`fn_set_agg_field`). Every other shape keeps its refusal: a wider
## byte array, a narrow or floating-point component, a struct component.
##
## An unannotated LITERAL `(e0, e1)` or `[e0, e1]` has the type its elements have (Types §9.1). No text spells it,
## so the builder writes that spelling itself, from sema's record of each element, and reads it as it reads an
## annotation.
(Decl, Expr, Arg, Param, FieldDecl) := ast
arg_p := ast::arg_p

## The whole spelling of the tuple or fixed-array result type `[s, s+n)`; `n` 0 for any other type.
pub ib_run_span := fn(src : ptr(u8), s : usize, n : usize) -> IbSpan {
  if n == 0 { return IbSpan(s = 0, n = 0) }
  if str_at((src + s), 1) == "(" { return ib_type_span_full(src, s, n) }
  if not ib_span_is_fixed_array(src, s, n) { return IbSpan(s = 0, n = 0) }
  fs := lower::fixed_array_return_span(src, s, n)
  IbSpan(s = fs.s, n = fs.n)
}
## The words the result type `[s, s+n)` travels in when it is a tuple or a fixed array of a shape above, else 0.
pub ib_run_words := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize) -> usize {
  sp : IbSpan = ib_run_span(src, s, n)
  if sp.n == 0 { return 0 }
  if str_at((src + sp.s), 1) == "(" {
    mut k : usize = 0
    loop {
      c := lower_layout::typearg_at(src, sp.s, 0, k)
      if c.n == 0 { break }
      if not tr_word(decls, src, c.s, c.n) { return 0 }
      k = k + 1
    }
    if k < 2 { return 0 }
    return k
  }
  if lower_layout::array_type_has_array_element(src, sp.s, sp.n) { return 0 }
  es := lower_layout::arr_field_elem_span(src, sp.s, sp.n)
  no : Option(u64) = lower_layout::arr_type_lit_len(src, sp.s, sp.n)
  mut m : usize = 0
  match no { Some(x) => { m = usize(x) }; None => {} }
  if es.n == 0 or m == 0 { return 0 }
  if tr_word(decls, src, es.s, es.n) { return m }
  if ib_spells_byte(src, es.s, es.n) and m <= 16 { return (m + 7) / 8 }
  0
}
## Is `[s, s+n)` a scalar of 64 bits, not a float?
tr_word := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize) -> bool {
  ko : Option(IbKS) = ib_elem_ks(decls, src, s, n)
  match ko { Some(k) => { kty_bytes(k.ty) == 8 and not kty_is_float(k.ty) }; None => { false } }
}
## The object a call receives such a result in: `w` words, no struct or enum.
pub ib_run_st := fn(w : usize) -> IbSt { IbSt(di = IB_TUP_DI, s = 0, n = 0, size = w * 8, align = 8) }
## The tuple or fixed-array type the call `e` answers, when it crosses (`n` 0 otherwise). Asking emits nothing.
pub ib_run_call_ty := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr)) -> IbSpan {
  no := IbSpan(s = 0, n = 0)
  match deref(e) {
    Expr::Call(cs, cl, na, ah) => {
      if cl == 0 or ast::ecallee_is(cs) { return no }
      fvo : Option(IbFnV) = ib_fn_callee(bp, cs, cl)
      match fvo { Some(cv) => { return no }; None => {} }
      dio : Option(u64) = ib_callee_decl(bp, a, cs, cl)
      match dio {
        Some(di) => {
          d : Decl = deref(ib_decl_ptr(ib_b_decls(bp), usize(di)))
          if ib_run_words(ib_b_decls(bp), ib_b_src(bp), d.ret_ts, d.ret_tl) != 0 { return ib_run_span(ib_b_src(bp), d.ret_ts, d.ret_tl) }
        }
        None => {}
      }
    }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::StructLit | Expr::Field
      | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try
      | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast
      | Expr::Loop => {}
  }
  no
}
## The array layout of the crossing type `ty`: a fixed array, or a tuple whose components have one type.
tr_layout := fn(bp : ptr(mut IbB), in out a : rt::Arena, ty : IbSpan) -> Option(IbArr) {
  src := ib_b_src(bp)
  if str_at((src + ty.s), 1) != "(" { return ib_arr_of(bp, a, ty.s, ty.n, false) }
  uo : Option(IbTupU) = ib_tuple_uniform(src, ty.s)
  match uo { Some(u) => { return ib_arr_inf_of(bp, a, u.n, u.s, u.sn) }; None => {} }
  Option(IbArr).None
}
## The object the call `e` answers its tuple or array in.
tr_call := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr)) -> Option(FrameId) {
  match deref(e) {
    Expr::Call(cs, cl, na, ah) => {
      co : CallOut = ib_call(bp, a, e, cs, cl, na, ah)
      match co {
        CoAgg(fr) => { return Option(FrameId).Some(fr) }
        CoRefused => { return Option(FrameId).None }
        CoValue(v) => {}
        CoVoid => {}
      }
    }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::StructLit | Expr::Field
      | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try
      | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast
      | Expr::Loop => {}
  }
  ib_refuse_expr(bp, e, NyWhy.NwOutside)
  Option(FrameId).None
}
## The call `e` as an array of layout `r`, in the object it was received in.
pub ib_run_call := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), r : IbArr) -> Option(IbArrAt) {
  ty : IbSpan = ib_run_call_ty(bp, a, e)
  if ty.n != 0 {
    lo : Option(IbArr) = tr_layout(bp, a, ty)
    match lo {
      Some(l) => {
        if ib_arr_same(l, r) {
          fo : Option(FrameId) = tr_call(bp, a, e)
          match fo { Some(fr) => { return Option(IbArrAt).Some(ib_arr_at(fr, ByteOff(0), r)) }; None => { return Option(IbArrAt).None } }
        }
      }
      None => {}
    }
  }
  ib_refuse_expr(bp, e, NyWhy.NwOutside)
  Option(IbArrAt).None
}
## The value `e` of the tuple type spelled at `ts` (layout `l`, components of different types) in an object of
## its own: a literal, a call's result, or another tuple local copied.
pub ib_tup_value := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), ts : usize, l : IbTupL) -> Option(FrameId) {
  if lower_layout::ex_is_array_lit(e) { return ib_tup_lit(bp, a, e, ts, l) }
  ty : IbSpan = ib_run_call_ty(bp, a, e)
  if ty.n != 0 and ib_run_words(ib_b_decls(bp), ib_b_src(bp), ty.s, ty.n) * 8 == l.size { return tr_call(bp, a, e) }
  to : Option(IbTupAt) = ib_tup_local(bp, a, e)
  match to {
    Some(t) => {
      ## The pair of a compare-and-swap has no written tuple type to lay out.
      if t.tn != 0 { ib_refuse_expr(bp, e, NyWhy.NwOutside); return Option(FrameId).None }
      xo : Option(IbTupL) = ib_tup_layout(bp, a, t.ts)
      match xo {
        Some(x) => {
          if x.n == l.n and x.size == l.size {
            fr := new_frame(ib_b_f(bp), a, l.size, 8)
            sa := ib_addr_obj(bp, a, t.fr)
            os := ib_ptr_plus(bp, a, sa, t.off)
            ib_copy_into(bp, a, fr, os, l.size)
            return Option(FrameId).Some(fr)
          }
        }
        None => {}
      }
    }
    None => {}
  }
  ib_refuse_expr(bp, e, NyWhy.NwOutside)
  Option(FrameId).None
}
## `return e` of a function whose result is such a tuple or array: its words in an object of their own, whose
## address `ret` carries. Answers false, with nothing built, for any other result type.
pub ib_ret_run := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr)) -> bool {
  bv : IbB = deref(bp)
  w : usize = ib_run_words(bv.decls, bv.src, bv.rs, bv.rn)
  if w == 0 { return false }
  ty : IbSpan = ib_run_span(bv.src, bv.rs, bv.rn)
  mut fro : Option(FrameId) = Option(FrameId).None
  lo : Option(IbArr) = tr_layout(bp, a, ty)
  match lo {
    Some(r) => {
      so : Option(IbArrAt) = ib_arr_value(bp, a, e, r)
      match so {
        Some(sp) => {
          ## The bytes past a short array's end are zero, never what the frame held.
          fr := new_frame(ib_b_f(bp), a, w * 8, 8)
          ib_zero_obj(bp, a, fr, w * 8)
          os := ib_arr_src(bp, a, sp)
          ib_copy_into(bp, a, fr, os, ib_arr_bytes(r))
          fro = Option(FrameId).Some(fr)
        }
        None => {}
      }
    }
    None => {
      to : Option(IbTupL) = ib_tup_layout(bp, a, ty.s)
      match to { Some(l) => { fro = ib_tup_value(bp, a, e, ty.s, l) }; None => { ib_refuse_expr(bp, e, NyWhy.NwOutside) } }
    }
  }
  match fro {
    Some(fr) => {
      av := ib_addr_obj(bp, a, fr)
      oav := o_vreg(av)
      i := e_ret(ib_b_f(bp), a, oav)
      ib_b_set_term(bp, true)
    }
    None => {}
  }
  true
}
## Where a tuple parameter's type is spelled, after its name (its opening parenthesis); `n` 0 when a comment stands
## between them. The parameter itself keeps only its first component's type (`ast::Param`).
pub ib_param_tuple := fn(src : ptr(u8), pm : Param) -> IbSpan {
  no := IbSpan(s = 0, n = 0)
  if not ast::param_is_array(pm) or pm.pps != 0 { return no }
  p := tr_skip(src, pm.ns + pm.nl)
  if str_at((src + p), 1) != ":" { return no }
  q := tr_skip(src, p + 1)
  if str_at((src + q), 1) != "(" { return no }
  IbSpan(s = q, n = 1)
}
## The first offset from `p0` that holds no blank.
tr_skip := fn(src : ptr(u8), p0 : usize) -> usize {
  mut p := p0
  while p + 1 < ast::src_extent() {
    c := str_at((src + p), 1)
    if c != " " and c != "\n" and c != "\t" and c != "\r" { break }
    p = p + 1
  }
  p
}
## The spelling of the type the literal `v` of two or more elements has as a tuple, `(T0, T1, …)`; `None` when an
## element's type is not one the builder spells.
pub ib_lit_type := fn(bp : ptr(mut IbB), in out a : rt::Arena, v : ptr(Expr)) -> Option(IbSpan) {
  ## A reader may look two bytes to the left of a span and past its end.
  mut sb := ib_syn_strbuf(a, IB_LIT_TYPE_CAP)
  k0 := rt::push_str(sb, "  ")
  if not tr_spell(bp, a, sb, v) { return Option(IbSpan).None }
  n : usize = sb.len - 2
  k1 := rt::push_str(sb, " ;")
  ## unchecked-ok: the synthesized spelling's address read as an integer to rebase it on `src`.
  at := unchecked bitcast(usize, rt::strbuf_base(sb))
  ## unchecked-ok: the source's address, the origin every span is counted from.
  org := unchecked bitcast(usize, ib_b_src(bp))
  ## unchecked-ok: a span outside the source is counted from its origin modulo 2^64.
  Option(IbSpan).Some(IbSpan(s = unchecked (at + 2 - org), n = n))
}
## The bytes such a spelling may take; a longer type is not spelled.
IB_LIT_TYPE_CAP : usize = 512
tr_push := fn(in out sb : rt::StrBuf, x : str) -> bool {
  if sb.len + x.len + 16 > IB_LIT_TYPE_CAP { return false }
  k := rt::push_str(sb, x)
  true
}
## Is `e` an integer literal sema recorded no type for?
tr_untyped_num := fn(e : ptr(Expr)) -> bool { lower_layout::ex_is_num_lit(e) }
## Append the type of the element `e`, as sema recorded it.
tr_spell := fn(bp : ptr(mut IbB), in out a : rt::Arena, in out sb : rt::StrBuf, e : ptr(Expr)) -> bool {
  match deref(e) {
    Expr::ArrayLit(nel, eh) => {
      if nel < 2 { return false }
      if not tr_push(sb, "(") { return false }
      mut g : Option(ptr(mut Arg)) = eh
      mut i : usize = 0
      loop {
        match g {
          Some(gq) => {
            ga := deref(arg_p(gq))
            if i != 0 { if not tr_push(sb, ", ") { return false } }
            if not tr_spell(bp, a, sb, ga.e) { return false }
            i = i + 1
            g = ga.next
          }
          None => { break }
        }
      }
      if i != nel { return false }
      return tr_push(sb, ")")
    }
    Expr::StrLit => { return tr_push(sb, "str") }
    Expr::AddrOf(p) => {
      if not tr_push(sb, "ptr(") { return false }
      if not tr_spell(bp, a, sb, p) { return false }
      return tr_push(sb, ")")
    }
    Expr::EnumLit(es, el, vs, vl, np, ph) => {
      eo : Option(IbSt) = ib_agg_named(bp, a, es, el)
      match eo { Some(st) => { return tr_push(sb, str_at((ib_b_src(bp) + es), el)) }; None => { return tr_inst(bp, a, sb, es, el, vs, vl, np, ph) } }
    }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit | Expr::Field
      | Expr::Deref | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice
      | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => {}
  }
  ko : Option(IbKS) = ib_vty_ks(sty_get_cur(e))
  match ko { Some(k) => { nm := tr_scalar(k); return nm.len != 0 and tr_push(sb, nm) }; None => {} }
  ## A literal nothing gives a type is the native signed integer (Types §9.1).
  if tr_untyped_num(e) { return tr_push(sb, "i64") }
  so : Option(IbSt) = ib_agg_type_of(bp, a, e)
  match so {
    Some(st) => { if st.n == 0 { return false }; return tr_push(sb, str_at((ib_b_src(bp) + st.s), st.n)) }
    None => {}
  }
  false
}
## Append the instance of the generic enum `[es, es+el)` that `E.V(x)` constructs: `E(X)`, `X` the type of `x`
## (Functions §6: a type argument inferred from a value argument). Only when `V`'s one component IS the enum's
## type parameter, so that `x` says what the instance is: its type, read back through the spelling, must then lie
## inside the type argument written here.
tr_inst := fn(bp : ptr(mut IbB), in out a : rt::Arena, in out sb : rt::StrBuf, es : usize, el : usize, vs : usize, vl : usize, np : usize, ph : Option(ptr(mut Arg))) -> bool {
  if np != 1 { return false }
  from : usize = sb.len
  if not tr_push(sb, str_at((ib_b_src(bp) + es), el)) or not tr_push(sb, "(") { return false }
  arg : usize = sb.len
  match ph {
    Some(hq) => {
      ga := deref(arg_p(hq))
      if not tr_spell(bp, a, sb, ga.e) { return false }
    }
    None => { return false }
  }
  upto : usize = sb.len
  if not tr_push(sb, ") ;") { return false }
  sb.len = upto + 1
  ## unchecked-ok: the synthesized spelling's address read as an integer to rebase it on the source.
  at := unchecked bitcast(usize, rt::strbuf_base(sb))
  ## unchecked-ok: the source's address, the origin every span is counted from.
  org := unchecked bitcast(usize, ib_b_src(bp))
  ## unchecked-ok: a span outside the source is counted from its origin modulo 2^64, as `ib_syn_spelling`'s are.
  base := unchecked (at - org)
  ## unchecked-ok: the same.
  s0 := unchecked (base + from)
  so : Option(IbSt) = ib_agg_named(bp, a, s0, sb.len - from)
  match so {
    Some(st) => {
      vo : Option(ptr(mut FieldDecl)) = ib_variant_of(bp, st, vs, vl)
      match vo {
        Some(vq) => {
          if deref(ast::fld_p(vq)).arity != 1 { return false }
          ## The folded `Option(ptr(T))` has its parameter for a payload by construction (`is_niche_folded`).
          if lower_layout::is_niche_folded(ib_b_src(bp), st.s, st.n) { return true }
          co : Option(IbSpan) = ib_variant_comp_span_in(ib_b_decls(bp), ib_b_src(bp), a, st, vq, 0)
          match co {
            Some(c) => {
              ## unchecked-ok: the distance of two spans counted from one origin.
              rel := unchecked (c.s - base)
              return rel == arg
            }
            None => {}
          }
        }
        None => {}
      }
    }
    None => {}
  }
  false
}
## The type `[s, s+n)` an enum literal with no annotation constructs (`o := Option.Some(x)`), laid out.
pub ib_lit_inst := fn(bp : ptr(mut IbB), in out a : rt::Arena, v : ptr(Expr)) -> Option(IbSt) {
  match deref(v) {
    Expr::EnumLit(es, el, vs, vl, np, ph) => {
      lto : Option(IbSpan) = ib_lit_type(bp, a, v)
      match lto { Some(lt) => { return ib_agg_named(bp, a, lt.s, lt.n) }; None => {} }
    }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit | Expr::Field
      | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice
      | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => {}
  }
  Option(IbSt).None
}
## The name of the scalar `k`; empty for a pointer, whose pointee `k` does not say, and for a float.
tr_scalar := fn(k : IbKS) -> str {
  u := sgn_eq(k.sg, Sgn.SgU)
  ty : Kty = k.ty
  match ty {
    KI8 => { if u { return "u8" }; return "i8" }
    KI16 => { if u { return "u16" }; return "i16" }
    KI32 => { if u { return "u32" }; return "i32" }
    KI64 => { if u { return "u64" }; return "i64" }
    KBool => { return "bool" }
    KPtr | KF32 | KF64 | KNone => {}
  }
  ""
}

## selfhost::ir::build::variadic — the slice variadic `name : ...T` (Functions §7.2; epic #1992).
##
## The trailing arguments are gathered into one runtime slice `[T]`: the caller builds them, in source order
## after the fixed ones (OP-10), as the elements of an array of its own and passes the address of its
## `{ptr, len}` pair, which is what the callee takes for a `Slice(T)` parameter (docs/ir.md §3.7). The legacy
## x86_64 emitter passes the same address and steps the same elements, so the two sides may come from different
## selectors. It takes no other element than those of whole words, and neither does this module. The register
## twins' legacy emitters are not measured here: a function on either side of such a call stays theirs.
(Decl, Expr, Arg, Param) := ast
arg_p := ast::arg_p
arg_at := ast::arg_at
param_p := ast::param_p

## The last parameter of `d` when it is a slice variadic.
pub ib_rest_param := fn(d : Decl) -> Option(Param) {
  mut pp := d.params_head
  loop {
    match pp {
      Some(pq) => {
        pm : Param = deref(param_p(pq))
        if pm.pmode == 3 { return Option(Param).Some(pm) }
        pp = pm.next
      }
      None => { break }
    }
  }
  Option(Param).None
}
## The element layout of the slice the variadic parameter `pm` receives, when both emitters lay it out alike.
pub ib_rest_el := fn(bp : ptr(mut IbB), in out a : rt::Arena, pm : Param) -> Option(IbVEl) {
  if ib_type_is_float(ib_b_decls(bp), ib_b_src(bp), pm.ts, pm.tl) { return Option(IbVEl).None }
  eo : Option(IbVEl) = ib_view_elem(bp, a, pm.ts, pm.tl)
  match eo { Some(el) => { if el.utf8 or el.stride < 8 or ib_vel_pair(el) { return Option(IbVEl).None } }; None => {} }
  eo
}
## The variadic parameter `pm` of the function being built, bound as a view of its elements; the refusal else.
pub ib_rest_bind := fn(bp : ptr(mut IbB), in out a : rt::Arena, pm : Param) -> Option(Construct) {
  eo : Option(IbVEl) = ib_rest_el(bp, a, pm)
  match eo {
    Some(el) => {
      mut vp : Param = pm
      vp.pmode = 0
      fn_set_agg_field(ib_b_f(bp))
      ib_view_param(bp, a, vp, el)
    }
    None => { Option(Construct).Some(Construct.CSigParamMode) }
  }
}
## The arguments from `gq` on, `ng` of them (`gq` is `None` when there are none), gathered for `pm`: the
## address of their `{ptr, len}` pair.
pub ib_rest_arg := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), pm : Param, ng : usize, gq : Option(ptr(mut Arg))) -> Option(VRegId) {
  eo : Option(IbVEl) = ib_rest_el(bp, a, pm)
  match eo {
    Some(el) => {
      fn_set_agg_field(ib_b_f(bp))
      mut data : FrameId = ib_new_obj(bp, a, ib_view_st())
      if ng != 0 {
        lit : ptr(Expr) = parser::newnode(ptr(a), Expr.ArrayLit(ng, gq))
        ao : Option(IbAgArr) = ib_agarr_of(bp, a, ng, el.es, el.en)
        match ao {
          Some(ar) => {
            fo : Option(FrameId) = ib_agarr_value(bp, a, lit, ar)
            match fo { Some(fr) => { data = fr }; None => { return Option(VRegId).None } }
          }
          None => {
            po : Option(IbArrAt) = ib_arr_value(bp, a, lit, IbArr(n = ng, ty = el.ty, sg = el.sg, stride = el.stride))
            match po { Some(p) => { data = FrameId(usize(p.bv)) }; None => { return Option(VRegId).None } }
          }
        }
      }
      pair := ib_new_obj(bp, a, ib_view_st())
      ib_store_field(bp, a, pair, ib_view_ptr_fld(), ib_addr_obj(bp, a, data))
      lv := ib_konst(bp, a, ib_ks_i64(Sgn.SgU), i64(ng))
      ib_store_field(bp, a, pair, ib_view_len_fld(), lv)
      Option(VRegId).Some(ib_addr_obj(bp, a, pair))
    }
    None => {
      ib_refuse_call(bp, e, NyWhy.NwOutside, Construct.ECallArgType)
      Option(VRegId).None
    }
  }
}

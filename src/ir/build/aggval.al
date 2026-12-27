## selfhost::ir::build::aggval — aggregate values that another aggregate value yields (epic #1992).
##
## `bitcast(B, x)` between two structs or two enums keeps the bits (Types §4.4): the image of `x` copied into an object of type `B`.
##
## The IR's object is the image the target's layout gives, one word per scalar in the WORD tier, not the
## packed one of the type's bits. The two agree where every scalar is 64 bits wide, so a reinterpretation is
## built for those alone; any narrower part refuses the function.
(Decl, Expr) := ast

## Is every scalar of `st` 64 bits wide, so its object is exactly its bits?
ib_st_wide := fn(bp : ptr(mut IbB), in out a : rt::Arena, st : IbSt) -> bool {
  bv : IbB = deref(bp)
  en := ib_st_is_enum(bp, st)
  if en { if ib_st_is_folded(bp, st) or not ib_enum_scalar_comps(bp, a, st) { return false } } else { if ib_st_levered(bp, a, st) { return false } }
  d : Decl = deref(ib_decl_ptr(bv.decls, st.di))
  mut f := d.fields_head
  loop {
    match f {
      Some(fq) => {
        fd := deref(ast::fld_p(fq))
        if en {
          mut i : usize = 0
          while i < fd.arity {
            co : Option(IbKS) = ib_variant_comp(bp, a, st, fq, i)
            match co { Some(ck) => { if ib_ks_bits(ck) != 64 { return false } }; None => { return false } }
            i = i + 1
          }
        } else {
          ko : Option(IbKS) = ib_type_ks(bv.decls, bv.src, fd.ts, fd.tl)
          match ko {
            Some(k) => { if ib_ks_bits(k) != 64 { return false } }
            None => {
              so : Option(IbSt) = ib_agg_named(bp, a, fd.ts, fd.tl)
              match so { Some(sub) => { if not ib_st_wide(bp, a, sub) { return false } }; None => { return false } }
            }
          }
        }
        f = fd.next
      }
      None => { break }
    }
  }
  true
}
## The type `bitcast([ts, ts+tl), inner)` answers when it is one built here.
pub ib_bitcast_agg := fn(bp : ptr(mut IbB), in out a : rt::Arena, inner : ptr(Expr), ts : usize, tl : usize) -> Option(IbSt) {
  too : Option(IbSt) = ib_agg_named(bp, a, ts, tl)
  match too {
    Some(to) => {
      fo : Option(IbSt) = ib_agg_type_of(bp, a, inner)
      match fo {
        Some(from) => {
          if from.size == to.size and ib_st_is_enum(bp, from) == ib_st_is_enum(bp, to) and ib_st_wide(bp, a, from) and ib_st_wide(bp, a, to) { return too }
        }
        None => {}
      }
    }
    None => {}
  }
  Option(IbSt).None
}
## `bitcast(st, inner)`: the image of `inner` in an object of its own.
pub ib_agg_bitcast := fn(bp : ptr(mut IbB), in out a : rt::Arena, inner : ptr(Expr), st : IbSt) -> Option(IbObj) {
  fo : Option(IbSt) = ib_agg_type_of(bp, a, inner)
  match fo {
    Some(from) => {
      oo : Option(IbObj) = ib_agg(bp, a, inner, from)
      match oo {
        Some(o) => {
          if o.fresh { return oo }
          fr := ib_new_obj(bp, a, st)
          ib_copy_obj(bp, a, fr, o.fr, st.size)
          return Option(IbObj).Some(IbObj(fr = fr, fresh = true))
        }
        None => { return Option(IbObj).None }
      }
    }
    None => {}
  }
  if not ib_b_failed(bp) { ib_refuse_expr(bp, inner, NyWhy.NwOutside) }
  Option(IbObj).None
}

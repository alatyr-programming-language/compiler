## selfhost::lower::static_type — the static type of a value the program NAMES, read from the source: the
## `T` of `typeof(v)` (Stdlib appendix, `typeof`), and the type of a runtime `match` binding.
##
## `typeof(v)` is a type wherever a type is asked for, `typeinfo(typeof(v))` first of all. The answer is
## the type of the binding that occurrence of `v` sees (`ufcs_scope_body`, #1230): the enclosing
## function's parameter, a local's annotation or initialiser, or the payload a `match` arm binds. It is the
## written text, so a type parameter in it is still to be substituted by the instance that asks. A type
## that is not read here is the empty span: the caller refuses or traps, and never picks for it.
##
## MOD-12: a DESCENDANT of `lower`, so the `ufcs_*` scope walk binds the parent's own declarations.
arm_p := ast::arm_p
(Arm, Decl, Expr) := ast
(CSpan, decl_get, var_name_span) := lower_ctx
(base_type_name, struct_decl_of, enum_decl_of, variant_payload_span, typearg_at) := lower_layout

## The type of `[s, s+n)` when it is the text `typeof(<name>)`; the empty span for any other text and for a
## name whose type is not read.
pub typeof_type := fn(s : usize, n : usize, decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena) -> CSpan {
  none := CSpan(s = 0, n = 0)
  if n < 9 or str_at((src + s), 7) != "typeof(" or str_at((src + s + n - 1), 1) != ")" { return none }
  v := lower_layout::targ_trim(src, s + 7, n - 8)
  if v.n == 0 or not lower_layout::is_ident_text(src, v.s, v.n) { return none }
  name_type(v.s, v.n, decls, src, a, 0)
}
## The type of the value `e`: a name, a struct or enum literal, or a call of a non-generic function.
pub value_type := fn(e : ptr(Expr), decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena) -> CSpan {
  value_type_at(e, decls, src, a, 0)
}
## The type a cross target instantiates a generic at for the payload binding `e` of an arm whose variant declares
## the payload as `open`, its enum's own type parameter: the binding's static type, else `open`, the one word the
## value holds. A type built from another (`ptr(u64)`, `Option(u64)`) stays `open` too: those targets label an
## instance with the type's text, and only a name, a tuple or an array makes a label.
pub payload_targ := fn(e : ptr(Expr), open : CSpan, decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena) -> CSpan {
  t := value_type(e, decls, src, a)
  h := str_at((src + t.s), 1)
  if t.n == 0 or (h != "(" and h != "[" and full_app_span(src, t.s, t.n).n != base_type_name(src, t.s, t.n).n) { return open }
  t
}
value_type_at := fn(e : ptr(Expr), decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena, depth : usize) -> CSpan {
  bt := ast::bitcast_identity_target(e)
  if bt.n != 0 { return CSpan(s = bt.s, n = bt.n) }
  vn := var_name_span(e)
  if vn.n != 0 { return name_type(vn.s, vn.n, decls, src, a, depth) }
  sl := struct_lit_info(e)
  if sl.is_s {
    if struct_decl_of(decls, src, sl.ss, sl.sl) < 0 { return CSpan(s = 0, n = 0) }
    return type_lit_tag(decls, src, sl.ss, sl.sl)
  }
  el := enum_lit_info(e)
  if el.is_e {
    if enum_decl_of(decls, src, el.es, el.el) < 0 { return CSpan(s = 0, n = 0) }
    ## `Option(u8).Some(1)` spells its type arguments
    if typearg_at(src, el.es, el.el, 0).n != 0 { return full_app_span(src, el.es, el.el) }
    return type_lit_tag(decls, src, el.es, el.el)
  }
  part_type(e, decls, src, a, depth)
}
## The type of a field or an element of a value whose type is read, of a pointee, or of a call's result.
part_type := fn(e : ptr(Expr), decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena, depth : usize) -> CSpan {
  none := CSpan(s = 0, n = 0)
  if depth > 8 { return none }
  match deref(e) {
    Expr::Field(base, fs, fl) => {
      b := value_type_at(base, decls, src, a, depth + 1)
      if b.n == 0 { return none }
      hd := base_type_name(src, b.s, b.n)
      di := struct_decl_of(decls, src, hd.s, hd.n)
      if di < 0 { return none }
      ## a generic struct whose arguments are not spelled answers its own parameter
      d := deref(decl_get(decls, usize(di)))
      if d.is_generic and typearg_at(src, hd.s, hd.n, 0).n == 0 { return none }
      field_type_span(decls, src, b.s, b.n, fs, fl, a)
    }
    Expr::Index(base, _i) => {
      b := value_type_at(base, decls, src, a, depth + 1)
      array_elem_span(src, b.s, b.n)
    }
    Expr::Deref(p) => {
      b := value_type_at(p, decls, src, a, depth + 1)
      t : Option(CSpan) = ufcs_ref_pointee(src, b.s, b.n)
      match t { Some(q) => { q }; None => { none } }
    }
    Expr::Call(cs, cl, _n, _h) => {
      ## `u8(x)` names its own type
      if lower_layout::scalar_type_name(str_at((src + cs), cl)) { return CSpan(s = cs, n = cl) }
      ufcs_call_ret_type(e, decls, src, a)
    }
    Expr::Unchecked(i) => { value_type_at(i, decls, src, a, depth + 1) }
    Expr::Bitcast(_i, ts, tn) => { CSpan(s = ts, n = tn) }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::StructLit | Expr::EnumLit
      | Expr::AddrOf | Expr::StrLit | Expr::ArrayLit | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField
      | Expr::Lambda | Expr::FnRef | Expr::Loop => { none }
  }
}
## The binding the name occurrence `[vs, vs+vn)` sees. The function around it is found by its position, and an
## occurrence in that function's `when` guard sees the parameters only.
name_binding := fn(vs : usize, vn : usize, decls : ptr(rt::Vec), src : ptr(u8)) -> Option(UfcsBind) {
  if ast::span_is_synthetic(vs) { return Option.None }
  di := lower_layout::decl_around(decls, vs)
  match di {
    Some(i) => {
      d := deref(decl_get(decls, i))
      if not d.is_fn { return Option.None }
      bb : Option(UfcsBind) = ufcs_scope_body(d.body_stmts, Option(ptr(Expr)).Some(d.value), vs, vn, src)
      if ufcs_found(bb) { return bb }
      ufcs_scope_expr(d.when_cond, vs, vn, UfcsBind.Outer, src)
    }
    None => { Option.None }
  }
}
## The type of the name occurrence `[vs, vs+vn)`.
name_type := fn(vs : usize, vn : usize, decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena, depth : usize) -> CSpan {
  none := CSpan(s = 0, n = 0)
  if depth > 8 { return none }
  b : Option(UfcsBind) = name_binding(vs, vn, decls, src)
  if not ufcs_found(b) { return none }
  di := lower_layout::decl_around(decls, vs)
  match di {
    Some(i) => { bind_type(b, deref(decl_get(decls, i)), vs, vn, decls, src, a, depth) }
    None => { none }
  }
}
## The type of the binding `b` the occurrence `[vs, vs+vn)` sees in the function `d`.
bind_type := fn(b : Option(UfcsBind), d : Decl, vs : usize, vn : usize, decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena, depth : usize) -> CSpan {
  none := CSpan(s = 0, n = 0)
  match b {
    Some(u) => {
      match u {
        UfcsBind::Outer => {
          p := lower_layout::param_type_text(d.params_head, src, vs, vn)
          return CSpan(s = p.s, n = p.n)
        }
        UfcsBind::Typed(ts, tn) => { return CSpan(s = ts, n = tn) }
        UfcsBind::Init(v) => { return value_type_at(v, decls, src, a, depth + 1) }
        UfcsBind::Payload(sc, q) => {
          st := value_type_at(sc, decls, src, a, depth + 1)
          return payload_type(st, q, decls, src, a)
        }
        UfcsBind::Unread => { return none }
      }
    }
    None => { return none }
  }
}
## What the arm at `q` binds its one name to, over a scrutinee of type `st`. The payload of a generic enum
## whose type arguments `st` does not spell stays unread: its declared type is the enum's own parameter.
payload_type := fn(st : CSpan, q : ptr(mut Arm), decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena) -> CSpan {
  none := CSpan(s = 0, n = 0)
  if st.n == 0 { return none }
  am := deref(arm_p(q))
  p := variant_payload_span(decls, src, st.s, st.n, am.vs, am.vl, a)
  if p.n == 0 or lower_layout::enum_payload_open(decls, src, st.s, st.n, p.s, a) { return none }
  CSpan(s = p.s, n = p.n)
}

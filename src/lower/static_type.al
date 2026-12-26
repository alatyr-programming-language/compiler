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

## The type a bare generic enum type `t` stands for (`Option` of `o := Option.Some(20)`), completed from the
## values it is the type of.
pub EnumType := enum {
  ## not a generic enum, or an alias that spells the arguments
  Same,
  ## the whole spelled type, its arguments included
  Spelled(usize, usize),
  ## as `Spelled`, put together from a constructor's payload
  Inferred(usize, usize),
  ## a type argument is not read, or the type it gives is laid out otherwise (`enum_type_relaid`)
  Open,
  ## for a derive (`derive_enum_type`): a payload the call would compare is wider than the word it is read as
  Wide,
}
## Is `t` a generic enum type whose arguments no text gives?
pub enum_type_open := fn(t : CSpan, decls : ptr(rt::Vec), src : ptr(u8)) -> bool {
  if t.n == 0 { return false }
  hd := base_type_name(src, t.s, t.n)
  di := enum_decl_of(decls, src, hd.s, hd.n)
  if di < 0 or typearg_at(src, hd.s, hd.n, 0).n != 0 { return false }
  deref(decl_get(decls, usize(di))).is_generic and lower_layout::alias_rhs(decls, src, hd.s, hd.n).s == hd.s
}
## Is the spelled type `t` laid out otherwise than a bare constructor is, with its tag and one word for each
## type parameter? So is one with an argument wider than a word, and a folded one (`Option(ptr(u64))`, one word
## in all): a value of the bare type cannot be read at such a type.
pub enum_type_relaid := fn(t : CSpan, decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena) -> bool {
  hd := base_type_name(src, t.s, t.n)
  mut k : usize = 0
  mut other := lower_layout::is_niche_folded(src, t.s, t.n)
  loop {
    p := typearg_at(src, hd.s, hd.n, k)
    if p.n == 0 or other { break }
    c := str_at((src + p.s), 1)
    other = c == "(" or c == "[" or lower_layout::agg_words(decls, src, p.s, p.n, a) > 1
    k += 1
  }
  other
}
## Complete `t`, the type of `e0` and of `e1` alike. A value whose own type is spelled answers first
## (`Option.Some(5) == o`), then the payload of a constructor either value is or is bound to. The collection
## and the emitter ask this same question, so the instance one records is the one the other calls.
pub enum_type := fn(t : CSpan, e0 : ptr(Expr), e1 : ptr(Expr), decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena, synth : ptr(mut rt::Arena)) -> EnumType {
  c : EnumType = enum_type_read(t, e0, e1, false, decls, src, a, synth)
  match c {
    EnumType::Inferred(s, n) => { if enum_type_relaid(CSpan(s = s, n = n), decls, src, a) { return EnumType.Open } }
    EnumType::Same | EnumType::Spelled | EnumType::Open | EnumType::Wide => {}
  }
  c
}
## `t` completed for `eq` and `hash` of `base::derive`, which compare a bare value's payload and ask nothing else
## of its type. The value holds the payload as one word, so an argument that is no scalar there, or is not read,
## is `usize`: a pointer, a brand, a function value and an enum without payloads compare and hash by that word,
## which is what they are (Stdlib appendix §2.6). `Wide` when the payload does not fit the word, unless the two
## values are known to be of different variants or one has none, so that no payload is compared. `tp` are the
## enclosing instance's arguments.
pub derive_enum_type := fn(t : CSpan, e0 : ptr(Expr), e1 : ptr(Expr), hashed : bool, tp : Option(ptr(GuardTP)), decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena, synth : ptr(mut rt::Arena)) -> EnumType {
  ## a value of the enclosing instance's own parameter (`v : T`), whose argument is the bare type
  bare := instance_targs(tp, t, src, synth)
  t1 := if enum_type_open(bare, decls, src) { bare } else { t }
  c : EnumType = enum_type_read(t1, e0, e1, true, decls, src, a, synth)
  match c {
    EnumType::Inferred(s, n) => {
      x := instance_targs(tp, CSpan(s = s, n = n), src, synth)
      if x.n == 0 { return EnumType.Wide }
      return word_enum_type(x, payloads_unmet(e0, e1, src), hashed, decls, src, a, synth)
    }
    EnumType::Same | EnumType::Spelled | EnumType::Open | EnumType::Wide => {}
  }
  c
}
## `t` with the type parameters of the enclosing instance `tp` replaced by their arguments.
instance_targs := fn(tp : Option(ptr(GuardTP)), t : CSpan, src : ptr(u8), synth : ptr(mut rt::Arena)) -> CSpan {
  match tp { Some(q) => { return guard_targ_span(q, src, t.s, t.n, synth) }; None => {} }
  t
}
## Can no payload of `e0` meet one of `e1`? So it is when one is written as a variant without a payload, or the
## two as different variants.
pub payloads_unmet := fn(e0 : ptr(Expr), e1 : ptr(Expr), src : ptr(u8)) -> bool {
  l := enum_lit_full(e0)
  r := enum_lit_full(e1)
  if (l.is_e and l.np == 0) or (r.is_e and r.np == 0) { return true }
  l.is_e and r.is_e and not lower_ctx::streq(src, l.vs, l.vl, r.vs, r.vl)
}
## What `derive_enum_type` makes of one type argument.
WordArg := enum { Keep, Word, TooWide }
word_arg := fn(s : usize, n : usize, hashed : bool, decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena) -> WordArg {
  if wide_text(s, n, decls, src, a) { return WordArg.TooWide }
  u := lower_layout::brand_underlying(decls, src, s, n)
  if u.n != 0 and wide_text(u.s, u.n, decls, src, a) { return WordArg.TooWide }
  ## `hash` of a negative number traps, the word of one does not
  if hashed { return WordArg.Word }
  hd := base_type_name(src, s, n)
  named := struct_decl_of(decls, src, hd.s, hd.n) >= 0 or enum_decl_of(decls, src, hd.s, hd.n) >= 0
  if named or lower_layout::scalar_type_name(str_at((src + s), n)) { return WordArg.Keep }
  WordArg.Word
}
wide_text := fn(s : usize, n : usize, decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena) -> bool {
  c := str_at((src + s), 1)
  c == "(" or c == "[" or lower_layout::agg_words(decls, src, s, n, a) > 1
}
word_enum_type := fn(t : CSpan, unmet : bool, hashed : bool, decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena, synth : ptr(mut rt::Arena)) -> EnumType {
  hd := base_type_name(src, t.s, t.n)
  mut sb := rt::strbuf(deref(synth), targ_spell_cap() + 10)
  push_str(sb, "  ")
  push_str(sb, str_at((src + t.s), hd.s + hd.n - t.s))
  push_str(sb, "(")
  mut k : usize = 0
  loop {
    p := typearg_at(src, hd.s, hd.n, k)
    if p.n == 0 { break }
    if k != 0 { push_str(sb, ", ") }
    w : WordArg = word_arg(p.s, p.n, hashed, decls, src, a)
    match w {
      WordArg::Keep => { push_str(sb, str_at((src + p.s), p.n)) }
      WordArg::Word => { push_str(sb, "usize") }
      WordArg::TooWide => {
        if not unmet { return EnumType.Wide }
        push_str(sb, "usize")
      }
    }
    k += 1
  }
  push_str(sb, ")")
  r := synth_span(sb, src)
  EnumType.Inferred(r.s, r.n)
}
## The text of `sb` past its two leading blanks, as a span of `src`.
synth_span := fn(sb : strbuf::StrBuf, src : ptr(u8)) -> CSpan {
  ## unchecked-ok: the synthesized text's address read as an integer to rebase it on `src`
  at := unchecked bitcast(usize, rt::strbuf_base(sb))
  ## unchecked-ok: INTENTIONAL modular underflow, the rebase seam
  CSpan(s = unchecked (at + 2 - bitcast(usize, src)), n = sb.len - 2)
}
enum_type_read := fn(t : CSpan, e0 : ptr(Expr), e1 : ptr(Expr), words : bool, decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena, synth : ptr(mut rt::Arena)) -> EnumType {
  if t.n == 0 { return EnumType.Same }
  hd := base_type_name(src, t.s, t.n)
  di := enum_decl_of(decls, src, hd.s, hd.n)
  if di < 0 { return EnumType.Same }
  d := deref(decl_get(decls, usize(di)))
  if not d.is_generic { return EnumType.Same }
  if typearg_at(src, hd.s, hd.n, 0).n != 0 {
    f := full_app_span(src, hd.s, hd.n)
    return EnumType.Spelled(f.s, f.n)
  }
  ## an alias of a generic enum type (`R := Result(u64, E)`) spells the arguments itself
  if lower_layout::alias_rhs(decls, src, hd.s, hd.n).s != hd.s { return EnumType.Same }
  s0 := spelled_enum(e0, di, decls, src, a)
  if s0.n != 0 { return EnumType.Spelled(s0.s, s0.n) }
  s1 := spelled_enum(e1, di, decls, src, a)
  if s1.n != 0 { return EnumType.Spelled(s1.s, s1.n) }
  mut sb := rt::strbuf(deref(synth), targ_spell_cap() + 10)
  ## Two leading blanks: `lower_layout::type_path_head` reads the two bytes left of a span for a `::`.
  push_str(sb, "  ")
  push_targ_spelled(sb, src, d.name_start, d.name_len, 0, d.name_start)
  push_str(sb, "(")
  mut k : i64 = 0
  mut p := d.params_head
  loop {
    match p {
      Some(q) => {
        if k != 0 { push_str(sb, ", ") }
        ## a literal takes its default type only where neither value says more
        if not (push_param(sb, e0, di, k, false, decls, src, a) or push_param(sb, e1, di, k, false, decls, src, a)
                or push_param(sb, e0, di, k, true, decls, src, a) or push_param(sb, e1, di, k, true, decls, src, a)) {
          if not words { return EnumType.Open }
          if not payloads_unmet(e0, e1, src) and (param_spread(e0, di, k, decls, src, a) or param_spread(e1, di, k, decls, src, a)) { return EnumType.Wide }
          push_str(sb, "usize")
        }
        k += 1
        p = deref(ast::param_p(q)).next
      }
      None => { break }
    }
  }
  push_str(sb, ")")
  r := synth_span(sb, src)
  EnumType.Inferred(r.s, r.n)
}
## `t` completed (`enum_type`), or `t` itself where there is nothing to complete or nothing says how.
pub enum_type_full := fn(t : CSpan, e0 : ptr(Expr), e1 : ptr(Expr), decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena, synth : ptr(mut rt::Arena)) -> CSpan {
  c : EnumType = enum_type(t, e0, e1, decls, src, a, synth)
  enum_type_span(t, c)
}
## The text of `c`, or `t` where `c` has none.
pub enum_type_span := fn(t : CSpan, c : EnumType) -> CSpan {
  match c {
    EnumType::Spelled(s, n) => { CSpan(s = s, n = n) }
    EnumType::Inferred(s, n) => { CSpan(s = s, n = n) }
    EnumType::Same | EnumType::Open | EnumType::Wide => { t }
  }
}
## The type of `e` when it is the enum `di` with its arguments spelled, else empty.
spelled_enum := fn(e : ptr(Expr), di : i64, decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena) -> CSpan {
  none := CSpan(s = 0, n = 0)
  v := value_type(e, decls, src, a)
  if v.n == 0 { return none }
  hd := base_type_name(src, v.s, v.n)
  if enum_decl_of(decls, src, hd.s, hd.n) != di or typearg_at(src, hd.s, hd.n, 0).n == 0 { return none }
  full_app_span(src, hd.s, hd.n)
}
## Append the argument the `k`-th type parameter of the enum `di` takes from the payload of the constructor `e`
## is, or is bound to. False, and `sb` as it was, when that payload does not say.
push_param := fn(in out sb : strbuf::StrBuf, e : ptr(Expr), di : i64, k : i64, lits : bool, decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena) -> bool {
  p : Option(ptr(Expr)) = param_payload(e, di, k, decls, src, a)
  match p { Some(v) => { return push_type(sb, v, lits, decls, src, a, 0) }; None => {} }
  false
}
## Is the payload of that parameter one whose type is not spelled in full, but which is no single word: a generic
## struct or enum value, an array or a slice?
param_spread := fn(e : ptr(Expr), di : i64, k : i64, decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena) -> bool {
  p : Option(ptr(Expr)) = param_payload(e, di, k, decls, src, a)
  match p { Some(v) => { return spread_value(v, decls, src, a) }; None => {} }
  false
}
spread_value := fn(e : ptr(Expr), decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena) -> bool {
  t := value_type(e, decls, src, a)
  if t.n != 0 {
    hd := base_type_name(src, t.s, t.n)
    return struct_decl_of(decls, src, hd.s, hd.n) >= 0 or enum_decl_of(decls, src, hd.s, hd.n) >= 0
  }
  v : Option(ptr(Expr)) = bound_value(e, decls, src, a, 0)
  match v {
    Some(x) => {
      match deref(x) {
        Expr::ArrayLit | Expr::Slice | Expr::StructLit | Expr::EnumLit => { return true }
        ## a value of a brand over a wide type (`F("ab")` of `F := brand(str)`)
        Expr::Call(cs, cn, _na, _h) => {
          u := lower_layout::brand_underlying(decls, src, cs, cn)
          return u.n != 0 and wide_text(u.s, u.n, decls, src, a)
        }
        Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Field
          | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::Index | Expr::Try | Expr::FloatLit | Expr::CompField
          | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => {}
      }
    }
    None => {}
  }
  false
}
## The payload the constructor `e` is, or is bound to, gives the `k`-th type parameter of the enum `di`.
param_payload := fn(e : ptr(Expr), di : i64, k : i64, decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena) -> Option(ptr(Expr)) {
  c : Option(ptr(Expr)) = bound_value(e, decls, src, a, 0)
  match c {
    Some(v) => {
      el := enum_lit_full(v)
      if not el.is_e or enum_decl_of(decls, src, el.es, el.el) != di { return Option.None }
      ## one component written as the parameter itself (`Some(T)`)
      d := deref(decl_get(decls, usize(di)))
      mut f := d.fields_head
      loop {
        match f {
          Some(q) => {
            fd := deref(ast::fld_p(q))
            if lower_ctx::streq(src, fd.ns, fd.nl, el.vs, el.vl) {
              if fd.arity != 1 or el.np != 1 or lower_layout::param_pos(decls, usize(di), src, fd.ts, fd.tl, a) != k { return Option.None }
              return Option.Some(arg_expr_at(el.phead, 0, a))
            }
            f = fd.next
          }
          None => { return Option.None }
        }
      }
    }
    None => {}
  }
  Option.None
}
## The payloads of `l` and `r`, two constructors written out with the same variant of one generic enum, whose
## payload is the enum's own parameter: `l == r` is the comparison of these two.
pub PayloadPair := struct { ok : bool, l : ptr(Expr), r : ptr(Expr) }
pub ctor_payloads := fn(l : ptr(Expr), r : ptr(Expr), decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena) -> PayloadPair {
  le := enum_lit_full(l)
  re := enum_lit_full(r)
  if not le.is_e or not re.is_e or le.np != 1 or re.np != 1 or payloads_unmet(l, r, src) { return PayloadPair(ok = false, l = l, r = r) }
  PayloadPair(ok = true, l = arg_expr_at(le.phead, 0, a), r = arg_expr_at(re.phead, 0, a))
}
## The type of a runtime `match` binding `e` of a bare generic enum (`Some(q)` of `o := Option.Some(3)`), read from
## the constructor the scrutinee is bound to: the scalar or the brand it is, or `open`, the payload's declared
## text, where it is not read. Empty for a struct, an enum or a pointer: the instance at `open` takes it for a
## plain word.
pub open_payload_type := fn(e : ptr(Expr), open : CSpan, decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena) -> CSpan {
  vn := var_name_span(e)
  if vn.n == 0 { return open }
  b : Option(UfcsBind) = name_binding(vn.s, vn.n, decls, src)
  match b {
    Some(u) => {
      match u {
        UfcsBind::Payload(sc, _q) => { return ctor_payload_type(sc, open, decls, src, a) }
        UfcsBind::Outer | UfcsBind::Typed | UfcsBind::Init | UfcsBind::Unread => {}
      }
    }
    None => {}
  }
  open
}
ctor_payload_type := fn(sc : ptr(Expr), open : CSpan, decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena) -> CSpan {
  c : Option(ptr(Expr)) = bound_value(sc, decls, src, a, 0)
  match c {
    Some(v) => {
      el := enum_lit_full(v)
      if el.is_e and el.np == 1 { return word_value_type(arg_expr_at(el.phead, 0, a), open, decls, src, a, 0) }
    }
    None => {}
  }
  open
}
word_value_type := fn(e : ptr(Expr), open : CSpan, decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena, depth : usize) -> CSpan {
  if depth > 8 { return open }
  t := value_type(e, decls, src, a)
  if t.n != 0 {
    if str_at((src + t.s), t.n) == "bool" { return t }
    w : WordArg = word_arg(t.s, t.n, false, decls, src, a)
    match w {
      WordArg::Keep => { if lower_layout::scalar_type_name(str_at((src + t.s), t.n)) { return t } }
      WordArg::Word => { if lower_layout::brand_underlying(decls, src, t.s, t.n).n != 0 { return t } }
      WordArg::TooWide => {}
    }
    return CSpan(s = 0, n = 0)
  }
  match deref(e) {
    Expr::Num => { static_text("  i64", src) }
    Expr::FloatLit => { static_text("  f64", src) }
    Expr::BoolLit => { static_text("  bool", src) }
    Expr::Var => {
      v : Option(ptr(Expr)) = bound_value(e, decls, src, a, 0)
      match v { Some(x) => { word_value_type(x, open, decls, src, a, depth + 1) }; None => { open } }
    }
    Expr::AddrOf | Expr::StrLit | Expr::ArrayLit | Expr::Slice | Expr::StructLit | Expr::EnumLit => { CSpan(s = 0, n = 0) }
    Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::Field | Expr::Deref | Expr::Index | Expr::Try
      | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => { open }
  }
}
## The constant `t` past its two leading blanks, as a span of `src`.
static_text := fn(t : str, src : ptr(u8)) -> CSpan {
  ## unchecked-ok: the constant's address read as an integer to rebase it on `src`
  at := unchecked bitcast(usize, t.ptr)
  ## unchecked-ok: INTENTIONAL modular underflow, the rebase seam
  CSpan(s = unchecked (at + 2 - bitcast(usize, src)), n = t.len - 2)
}
## The expression `e` stands for: the initialiser of the local it names, else itself.
bound_value := fn(e : ptr(Expr), decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena, depth : usize) -> Option(ptr(Expr)) {
  vn := var_name_span(e)
  if vn.n == 0 { return Option.Some(e) }
  if depth > 8 { return Option.None }
  b : Option(UfcsBind) = name_binding(vn.s, vn.n, decls, src)
  match b {
    Some(u) => {
      match u {
        UfcsBind::Init(v) => { return bound_value(v, decls, src, a, depth + 1) }
        UfcsBind::Outer | UfcsBind::Typed | UfcsBind::Payload | UfcsBind::Unread => {}
      }
    }
    None => {}
  }
  Option.None
}
## Append the type of the value `e`; a literal's only with `lits`. False, and `sb` as it was, when it is not read.
push_type := fn(in out sb : strbuf::StrBuf, e : ptr(Expr), lits : bool, decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena, depth : usize) -> bool {
  if depth > 8 { return false }
  t := value_type(e, decls, src, a)
  if t.n != 0 { return push_spelled(sb, t, decls, src) }
  match deref(e) {
    Expr::Num => { push_literal(sb, "i64", lits) }
    Expr::FloatLit => { push_literal(sb, "f64", lits) }
    Expr::BoolLit => { push_literal(sb, "bool", true) }
    Expr::StrLit => { push_literal(sb, "str", true) }
    Expr::Var => {
      v : Option(ptr(Expr)) = bound_value(e, decls, src, a, 0)
      match v {
        Some(x) => { push_type(sb, x, lits, decls, src, a, depth + 1) }
        None => { false }
      }
    }
    Expr::Bin(op, l, r) => {
      ## `==` `<` `>` `<=` `>=` `!=` and `and` `or` `not`
      if op == 20 or (op >= 24 and op <= 28) or (op >= 40 and op <= 42) { return push_literal(sb, "bool", true) }
      mark := sb.len
      if not (push_type(sb, l, lits, decls, src, a, depth + 1) or push_type(sb, r, lits, decls, src, a, depth + 1)) { return false }
      ## the difference of two pointers is no pointer
      if sb.len > mark + 4 and str_at((sb.data + mark), 4) == "ptr(" {
        sb.len = mark
        return false
      }
      true
    }
    Expr::Unchecked(i) => { push_type(sb, i, lits, decls, src, a, depth + 1) }
    Expr::Index(base, _i) => {
      ## `xs[0]` of `xs := [3, 4]`
      v : Option(ptr(Expr)) = bound_value(base, decls, src, a, 0)
      match v {
        Some(x) => {
          match deref(x) {
            Expr::ArrayLit(nel, h) => {
              if nel == 0 { return false }
              push_type(sb, arg_expr_at(h, 0, a), lits, decls, src, a, depth + 1)
            }
            Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit
              | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::Index | Expr::Try
              | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef
              | Expr::Bitcast | Expr::Loop => { false }
          }
        }
        None => { false }
      }
    }
    Expr::AddrOf(p) => {
      mark := sb.len
      push_str(sb, "ptr(")
      if not push_type(sb, p, lits, decls, src, a, depth + 1) {
        sb.len = mark
        return false
      }
      push_str(sb, ")")
      true
    }
    Expr::If | Expr::Match | Expr::Call | Expr::StructLit | Expr::Field | Expr::EnumLit | Expr::Deref | Expr::Try
      | Expr::Slice | Expr::ArrayLit | Expr::CompField | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => { false }
  }
}
push_literal := fn(in out sb : strbuf::StrBuf, t : str, on : bool) -> bool {
  if on { push_str(sb, t) }
  on
}
## Append the type text `t`; not one that leaves its own type arguments out, nor a loop member's type.
push_spelled := fn(in out sb : strbuf::StrBuf, t : CSpan, decls : ptr(rt::Vec), src : ptr(u8)) -> bool {
  if t.n > 5 and str_at((src + t.s + t.n - 5), 5) == ".type" { return false }
  hd := base_type_name(src, t.s, t.n)
  open := typearg_at(src, hd.s, hd.n, 0).n == 0
  sd := struct_decl_of(decls, src, hd.s, hd.n)
  if sd >= 0 and open and deref(decl_get(decls, usize(sd))).is_generic { return false }
  ed := enum_decl_of(decls, src, hd.s, hd.n)
  if ed >= 0 and open and deref(decl_get(decls, usize(ed))).is_generic { return false }
  f := if open { t } else { full_app_span(src, hd.s, hd.n) }
  push_targ_spelled(sb, src, f.s, f.n, 0, f.s)
  true
}

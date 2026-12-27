## selfhost::ct_reflect — the comptime REFLECTION facts every backend reads: the member a `comptime for`
## is at, the descriptor parts of that member (`f.mutable`, `f.offset`, a comparison of `f.name`), and the
## arm a `match typeinfo(X)` selects.
##
## The x86_64 lowering and the three twin emitters each had their own copy of these decisions, and each
## copy had the same gaps. One home keeps the four backends on one answer (Comptime §5.1, §8.2, §8.3).
## The frames themselves live in `lower_ctx` (`CtMember`), below the layout helpers this module needs.
(Arm, Decl, Expr) := ast
arm_p := ast::arm_p
fld_p := ast::fld_p
(CSpan, CtMember, decl_get, streq, var_name_span, ct_mem_p, ct_member_read, ct_member_name) := lower_ctx
(expr_is_str_lit, expr_str_lit_ns, expr_str_lit_nl) := lower_ctx
(CtBindSort, CtBound, ct_bound_type, ct_type_text) := lower_ctx
(base_type_name, struct_decl_of, enum_decl_of, typearg_at, param_pos, parse_arr_len, targ_arr_elem, targ_product_rhs, targ_unalias) := lower_layout
(brand_underlying, comptime_arg_end, is_union_decl, ptr_target_pointee_s, ptr_target_pointee_n, variant_payload_span) := lower_layout
(layout_kind, layout_kind_is_packed, layout_kind_is_byte) := lower_layout
(packed_field_byte_offset, standard_field_byte_offset, field_word_offset) := lower_layout

## Fill `m` with member `m.k` of the type `[m.cs, m.cs+m.cl)`: the variants of an enum when `variants`,
## else the components of a tuple, the elements of an array or the fields of a struct. False when the type
## has no such member, which is how a loop over the members ends, and also how a loop over a type without
## a member list unrolls zero times.
pub ct_member_load := fn(in out m : CtMember, decls : ptr(rt::Vec), src : ptr(u8), variants : bool, a : rt::Arena) -> bool {
  if m.cl == 0 { return false }
  m.named = false
  m.ns = 0
  m.nl = 0
  hd := base_type_name(src, m.cs, m.cl)
  if variants { return ct_member_decl(m, enum_decl_of(decls, src, hd.s, hd.n), decls, src, a) }
  if str_at((src + m.cs), 1) == "(" {
    c := typearg_at(src, m.cs, 0, m.k)
    m.ts = c.s
    m.tl = c.n
    return c.n != 0
  }
  if str_at((src + m.cs), 1) == "[" {
    if m.k >= parse_arr_len(src, m.cs, m.cl) { return false }
    e := targ_arr_elem(src, m.cs, m.cl)
    m.ts = e.s
    m.tl = e.n
    return true
  }
  ct_member_decl(m, struct_decl_of(decls, src, hd.s, hd.n), decls, src, a)
}

## Does the type `[ts, ts+tl)` have a member list of the asked sort at all? An empty struct does, and a
## loop over it unrolls zero times; a scalar does not, and an emitter refuses the loop.
pub ct_has_members := fn(ts : usize, tl : usize, decls : ptr(rt::Vec), src : ptr(u8), variants : bool) -> bool {
  if tl == 0 { return false }
  hd := base_type_name(src, ts, tl)
  if variants { return enum_decl_of(decls, src, hd.s, hd.n) >= 0 }
  if str_at((src + ts), 1) == "(" or str_at((src + ts), 1) == "[" { return true }
  struct_decl_of(decls, src, hd.s, hd.n) >= 0
}

## Member `m.k` of the declaration at `di`: a struct's field or an enum's variant, both listed in
## `fields_head`. A member declared with a bare type parameter of a generic type has the instance's own
## argument as its type (`v : T` in `Box(u64)` is a `u64`), so no reader sees the unbound name. An argument the
## readers cannot carry (`ct_carried`) leaves the declared type.
ct_member_decl := fn(in out m : CtMember, di : i64, decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena) -> bool {
  if di < 0 { return false }
  d := deref(decl_get(decls, usize(di)))
  mut f := d.fields_head
  mut i : usize = 0
  loop {
    match f {
      Some(fq) => {
        fd := deref(fld_p(fq))
        if i == m.k {
          m.named = true
          m.ns = fd.ns
          m.nl = fd.nl
          m.ts = fd.ts
          m.tl = fd.tl
          if d.is_generic and fd.tl != 0 {
            pos := param_pos(decls, usize(di), src, fd.ts, fd.tl, a)
            if pos >= 0 {
              hd := base_type_name(src, m.cs, m.cl)
              ta := typearg_at(src, hd.s, hd.n, usize(pos))
              if ta.n != 0 and ct_carried(m.cs, m.cl, m.vs, decls, src) {
                m.ts = ta.s
                m.tl = ta.n
              }
            }
          }
          return true
        }
        i += 1
        f = fd.next
      }
      None => { break }
    }
  }
  false
}

## Can the arguments that the struct type `[s0, s0+n0)` spells stand for the declared types of its members, read in the
## function around `at`? Not when one is a tuple, an array or a brand over one or over `str`: those are laid out or
## passed by address, and the readers of a member's type take them for a word. Not when one names a type parameter of
## another function either: `k := fn(T : type, a : G(T))` with an implicit `eq(a, a)` instantiates `base::derive::eq`
## at the text `G(T)`, whose `T` would mean the whole struct in the body of `eq`. Every member of such a struct keeps
## its declared type.
pub ct_carried := fn(s0 : usize, n0 : usize, at : usize, decls : ptr(rt::Vec), src : ptr(u8)) -> bool {
  hd := base_type_name(src, s0, n0)
  full := lower::full_app_span(src, hd.s, hd.n)
  s := full.s
  n := full.n
  if ct_holds_address(s, n, decls, src) { return false }
  if ast::span_is_synthetic(s) { return true }
  mut i : usize = 0
  while i < n {
    w := lower::type_text_word(src, s + i, n - i)
    if lower_layout::targ_is_tparam(decls, src, s + i, w) and not ct_same_decl(s + i, at, decls) { return false }
    i += w
  }
  true
}
## Is a tuple, an array or a brand over one of these or over `str` written anywhere in the type text `[s, s+n)`?
pub ct_holds_address := fn(s : usize, n : usize, decls : ptr(rt::Vec), src : ptr(u8)) -> bool {
  mut i : usize = 0
  while i < n {
    c := str_at((src + s + i), 1)
    if c == "[" { return true }
    if c == "(" and (i == 0 or not lower_layout::ll_ident_byte(src, s + i - 1)) { return true }
    w := lower::type_text_word(src, s + i, n - i)
    if lower_layout::ll_ident_byte(src, s + i) and lower::mono::by_address(decls, src, s + i, w, 0) { return true }
    i += w
  }
  false
}
## Do the source offsets `x` and `y` lie in one declaration?
pub ct_same_decl := fn(x : usize, y : usize, decls : ptr(rt::Vec)) -> bool {
  match lower_layout::decl_around(decls, x) {
    Some(p) => { match lower_layout::decl_around(decls, y) { Some(q) => { return p == q }; None => { return false } } }
    None => { return false }
  }
}

## The byte offset of the struct field `mp` is at. The layout oracle (`layout_kind`) picks the tier, the
## same choice the value paths make.
ct_member_offset := fn(mp : ptr(CtMember), decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena) -> Option(i64) {
  m := deref(mp)
  if not m.named { return Option(i64).None }
  hd := base_type_name(src, m.cs, m.cl)
  if struct_decl_of(decls, src, hd.s, hd.n) < 0 { return Option(i64).None }
  lk := layout_kind(decls, src, hd.s, hd.n, a)
  mut r : i64 = 0
  if layout_kind_is_packed(lk) { r = packed_field_byte_offset(decls, src, hd.s, hd.n, m.ns, m.nl, a) }
  else if layout_kind_is_byte(lk) { r = standard_field_byte_offset(decls, src, hd.s, hd.n, m.ns, m.nl, a) }
  else { r = field_word_offset(decls, src, hd.s, hd.n, m.ns, m.nl, a) * 8 }
  if r < 0 { return Option(i64).None }
  Option(i64).Some(r)
}

## What a member alone decides about a condition: it holds, it does not, or it is no question about a member
## (`CfOpen`) and the caller goes on. A named verdict rather than an `Option` of a `bool`: the shared IR does
## not build that instance, so every reader would fall back to the legacy emitter.
pub CtFact := enum { CfOpen, CfNo, CfYes }
ct_fact := fn(v : bool) -> CtFact {
  if v { return CtFact.CfYes }
  CtFact.CfNo
}

## The value of a scalar descriptor read `f.mutable` / `f.offset` over an enclosing loop's variable;
## `None` for any other expression.
pub ct_member_scalar := fn(e : ptr(Expr), decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena) -> Option(i64) {
  mm : CtFact = ct_member_mutable(e, src)
  match mm {
    CtFact::CfYes => { return Option(i64).Some(1) }
    CtFact::CfNo => { return Option(i64).Some(0) }
    CtFact::CfOpen => {}
  }
  om := ct_member_read(e, src, "offset")
  match om {
    Some(q) => { return ct_member_offset(q, decls, src, a) }
    None => {}
  }
  Option(i64).None
}

## The bytes a comptime string operand has: a member's `f.name`, or a literal. A literal with an escape
## answers `None`: its bytes are not its spelling, and the runtime comparison decides it.
ct_str_text := fn(e : ptr(Expr), src : ptr(u8)) -> Option(CSpan) {
  nm := ct_member_name(e, src)
  if nm.n != 0 { return Option(CSpan).Some(nm) }
  if not expr_is_str_lit(e) { return Option(CSpan).None }
  t := CSpan(s = expr_str_lit_ns(e), n = expr_str_lit_nl(e))
  bs := bytes(str_at((src + t.s), t.n))
  mut i : usize = 0
  while i < t.n {
    if bs[i] == 92 { return Option(CSpan).None }
    i += 1
  }
  Option(CSpan).Some(t)
}
## `l == r` / `l != r` between a member's name and a literal or another member's name: both are comptime
## strings (Comptime §5.1), so the comparison is a comptime fact. `CfOpen` for any other operands.
pub ct_name_cmp := fn(op : i64, l : ptr(Expr), r : ptr(Expr), src : ptr(u8)) -> CtFact {
  if op != 20 and op != 28 { return CtFact.CfOpen }
  ln := ct_member_name(l, src)
  rn := ct_member_name(r, src)
  if ln.n == 0 and rn.n == 0 { return CtFact.CfOpen }
  lt := ct_str_text(l, src)
  rt := ct_str_text(r, src)
  match lt {
    Some(x) => { return ct_text_cmp(op, x, rt, src) }
    None => { return CtFact.CfOpen }
  }
}
ct_text_cmp := fn(op : i64, x : CSpan, rt : Option(CSpan), src : ptr(u8)) -> CtFact {
  match rt {
    Some(y) => {
      eq := streq(src, x.s, x.n, y.s, y.n)
      if op == 20 { return ct_fact(eq) }
      return ct_fact(not eq)
    }
    None => { return CtFact.CfOpen }
  }
}
## A condition that a member alone decides: a comparison of its name, or `f.mutable`.
pub ct_member_cond := fn(e : ptr(Expr), src : ptr(u8)) -> CtFact {
  match deref(e) {
    Expr::Bin(op, l, r) => { return ct_name_cmp(i64(op), l, r, src) }
    Expr::Field(base, fs, fl) => { return ct_member_mutable(e, src) }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::If | Expr::Match | Expr::Call | Expr::StructLit
      | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index
      | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda
      | Expr::FnRef | Expr::Bitcast | Expr::Loop => { return CtFact.CfOpen }
  }
}
## `f.mutable`: is the field declared `mut`? A source marker, recovered as the parser does.
ct_member_mutable := fn(e : ptr(Expr), src : ptr(u8)) -> CtFact {
  mm := ct_member_read(e, src, "mutable")
  match mm {
    Some(q) => {
      m := deref(ct_mem_p(q))
      if not m.named { return CtFact.CfOpen }
      return ct_fact(ast::local_is_mut(src, m.ns))
    }
    None => { return CtFact.CfOpen }
  }
}

## ── The arm of a `match typeinfo(X)` ────────────────────────────────────────────────────────────────

## The case a comptime `match` scrutinee has: a `TypeInfo` case, a `ScalarKind` case, or `Some`/`None` of a
## variant's payload. `CkUnknown` is a scrutinee whose case is not known here: no arm is picked for it, a `_`
## included, since the arm the type does have may stand above the `_`. `CkWord` is the kind of a payload held as
## one word whose type no text gives (`ct_open_word`).
pub CtKind := enum {
  CkUnknown,
  CkStruct, CkEnum, CkUnion, CkBrand, CkScalar, CkArray, CkTuple, CkPointer, CkStr, CkFunction,
  CkBool, CkChar, CkInt, CkUint, CkBits, CkFloat, CkWord,
  CkSome, CkNone,
}
## The spelling an arm names the case with; `None` for an unknown case, which no arm names.
ct_kind_name := fn(k : CtKind) -> Option(str) {
  match k {
    CtKind::CkUnknown => { return Option(str).None }
    CtKind::CkStruct => { return Option(str).Some("Struct") }
    CtKind::CkEnum => { return Option(str).Some("Enum") }
    CtKind::CkUnion => { return Option(str).Some("Union") }
    CtKind::CkBrand => { return Option(str).Some("Brand") }
    CtKind::CkScalar => { return Option(str).Some("Scalar") }
    CtKind::CkArray => { return Option(str).Some("Array") }
    CtKind::CkTuple => { return Option(str).Some("Tuple") }
    CtKind::CkPointer => { return Option(str).Some("Pointer") }
    CtKind::CkStr => { return Option(str).Some("Str") }
    CtKind::CkFunction => { return Option(str).Some("Function") }
    CtKind::CkBool => { return Option(str).Some("Bool") }
    CtKind::CkChar => { return Option(str).Some("Char") }
    CtKind::CkInt => { return Option(str).Some("Int") }
    CtKind::CkUint => { return Option(str).Some("Uint") }
    CtKind::CkBits => { return Option(str).Some("Bits") }
    CtKind::CkFloat => { return Option(str).Some("Float") }
    ## no arm spells this one, so only a `_` takes it
    CtKind::CkWord => { return Option(str).Some("(word)") }
    CtKind::CkSome => { return Option(str).Some("Some") }
    CtKind::CkNone => { return Option(str).Some("None") }
  }
}
pub ct_kind_known := fn(k : CtKind) -> bool {
  n : Option(str) = ct_kind_name(k)
  match n { Some(_) => { return true }; None => { return false } }
}

## The base-prelude scalar name `[ts, ts+tl)` as its `ScalarKind` case (Stdlib appendix §4.1); `CkUnknown`
## for any other name, a type parameter without an instance included.
pub ct_scalar_case := fn(ts : usize, tl : usize, src : ptr(u8)) -> CtKind {
  if tl == 0 { return CtKind.CkUnknown }
  nm := str_at((src + ts), tl)
  if nm == "bool" { return CtKind.CkBool }
  if nm == "char" { return CtKind.CkChar }
  if nm == "isize" { return CtKind.CkInt }
  if nm == "usize" { return CtKind.CkUint }
  if tl > 4 and str_at((src + ts), 4) == "bits" and ct_all_digits(src, ts + 4, tl - 4) { return CtKind.CkBits }
  if tl < 2 or not ct_all_digits(src, ts + 1, tl - 1) { return CtKind.CkUnknown }
  h := str_at((src + ts), 1)
  if h == "i" { return CtKind.CkInt }
  if h == "u" { return CtKind.CkUint }
  if h == "f" { return CtKind.CkFloat }
  CtKind.CkUnknown
}
ct_all_digits := fn(src : ptr(u8), s : usize, n : usize) -> bool {
  bs := bytes(str_at((src + s), n))
  mut i : usize = 0
  while i < n {
    c := bs[i]
    if c < 48 or c > 57 { return false }
    i += 1
  }
  n != 0
}

## The `TypeInfo` case the type text `[ts, ts+tl)` reifies as (Stdlib appendix §4.1), or `CkUnknown` when the
## name is not a type this program can classify, so no caller guesses an arm for it. `Tuple` is this
## compiler's own case for a product `(T0, T1)`. A prelude scalar is a `Scalar`, though the prelude spells
## `bool` as a brand (CT-6); a raw union shares the enum's declaration kind and is told apart first.
pub ct_type_case := fn(ts : usize, tl : usize, decls : ptr(rt::Vec), src : ptr(u8)) -> CtKind {
  if tl == 0 { return CtKind.CkUnknown }
  if str_at((src + ts), 1) == "[" { return CtKind.CkArray }
  if str_at((src + ts), 1) == "(" { return CtKind.CkTuple }
  bn := base_type_name(src, ts, tl)
  nm := str_at((src + bn.s), bn.n)
  if nm == "ptr" { return CtKind.CkPointer }
  if nm == "str" { return CtKind.CkStr }
  if nm == "fn" { return CtKind.CkFunction }
  if ct_kind_known(ct_scalar_case(bn.s, bn.n, src)) { return CtKind.CkScalar }
  if brand_underlying(decls, src, bn.s, bn.n).n != 0 { return CtKind.CkBrand }
  if is_union_decl(decls, src, bn.s, bn.n) { return CtKind.CkUnion }
  if struct_decl_of(decls, src, bn.s, bn.n) >= 0 { return CtKind.CkStruct }
  if enum_decl_of(decls, src, bn.s, bn.n) >= 0 { return CtKind.CkEnum }
  CtKind.CkUnknown
}

## The case of the type text `[ts, ts+tl)` with an alias followed, and the type it is of.
ct_type_case_of := fn(ts : usize, tl : usize, decls : ptr(rt::Vec), src : ptr(u8)) -> CtCase {
  u := targ_unalias(decls, src, ts, tl)
  k : CtKind = ct_type_case(u.s, u.n, decls, src)
  if ct_kind_known(k) { return CtCase(kind = k, ts = u.s, tl = u.n) }
  w := targ_product_rhs(decls, src, u.s, u.n)
  if w.n != 0 and ct_is_type(w.s, w.n, decls, src, 0) { return CtCase(kind = ct_type_case(w.s, w.n, decls, src), ts = w.s, tl = w.n) }
  if ct_open_word(u.s, u.n, decls, src) { return CtCase(kind = CtKind.CkScalar, ts = u.s, tl = u.n) }
  CtCase(kind = CtKind.CkUnknown, ts = u.s, tl = u.n)
}
## Is the text a type parameter that its declaration spells and no argument replaced? So reads the payload of a
## value whose type leaves its arguments out (`T` of `Some(T)` for `o := Option.Some(3)`) or spells them with the
## parameter of the function around it (`a : Option(T)`, passed on by an implicit `eq(a, b)`). The value holds it as
## one word, and a word is what it is compared and hashed as.
ct_open_word := fn(ts : usize, tl : usize, decls : ptr(rt::Vec), src : ptr(u8)) -> bool {
  not ast::span_is_synthetic(ts) and lower_layout::targ_is_tparam(decls, src, ts, tl)
}
## Is the text a type, not a value of the same shape: `(u64, u8)` and `[u64; 3]`, not `(1, 2)` and `[0; 3]`?
ct_is_type := fn(ts : usize, tl : usize, decls : ptr(rt::Vec), src : ptr(u8), depth : usize) -> bool {
  if tl == 0 or depth > 8 { return false }
  h := str_at((src + ts), 1)
  if h == "[" {
    e := targ_arr_elem(src, ts, tl)
    return lower_layout::targ_arr_len(src, ts, tl).n != 0 and ct_is_type(e.s, e.n, decls, src, depth + 1)
  }
  if h == "(" {
    mut k : usize = 0
    loop {
      c := typearg_at(src, ts, 0, k)
      if c.n == 0 { break }
      if not ct_is_type(c.s, c.n, decls, src, depth + 1) { return false }
      k += 1
    }
    return k > 1
  }
  u := targ_unalias(decls, src, ts, tl)
  hd := base_type_name(src, u.s, u.n)
  sk : CtKind = ct_scalar_case(hd.s, hd.n, src)
  if ct_kind_known(sk) { return hd.n == u.n }
  k : CtKind = ct_type_case(u.s, u.n, decls, src)
  if ct_kind_known(k) { return true }
  w := targ_product_rhs(decls, src, u.s, u.n)
  ct_is_type(w.s, w.n, decls, src, depth + 1)
}

## The type text of the first argument of a comptime call whose callee name is `[cs, cs+cl)`, with a loop
## variable's `f.type`, an arm's type binding and a `typeof(v)` resolved. Read from the source because the argument may be
## a type the expression grammar does not keep (`[u8; 7]`). Empty when the call has no argument. A
## `typeof(v)` whose type is not read stays that text, which is no type the program has.
pub ct_call_type_text := fn(cs : usize, cl : usize, decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena) -> CSpan {
  g := ct_call_arg_text(cs, cl, src)
  if g.n == 0 { return g }
  v := lower::static_type::typeof_type(g.s, g.n, decls, src, a)
  if v.n != 0 { return ct_type_text(src, v.s, v.n) }
  ct_type_text(src, g.s, g.n)
}
## The first argument of the call as it is written.
ct_call_arg_text := fn(cs : usize, cl : usize, src : ptr(u8)) -> CSpan {
  lim := cs + cl + 512
  mut p := ct_ws(src, cs + cl, lim)
  if str_at((src + p), 1) != "(" { return CSpan(s = 0, n = 0) }
  p = ct_ws(src, p + 1, lim)
  e := comptime_arg_end(src, p, lim)
  if e <= p { return CSpan(s = 0, n = 0) }
  CSpan(s = p, n = e - p)
}
ct_ws := fn(src : ptr(u8), p0 : usize, lim : usize) -> usize {
  mut p := p0
  while p < lim and (str_at((src + p), 1) == " " or str_at((src + p), 1) == "\n" or str_at((src + p), 1) == "\t") { p += 1 }
  p
}
## `X` of a `typeinfo(X)` call, spelled as `ct_call_type_text` answers; empty for any other expression. The
## caller still substitutes its own type parameters.
pub ct_typeinfo_text := fn(e : ptr(Expr), decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena) -> CSpan {
  match deref(e) {
    Expr::Call(cs, cl, nargs, ah) => {
      if str_at((src + cs), cl) != "typeinfo" or nargs == 0 { return CSpan(s = 0, n = 0) }
      return ct_call_type_text(cs, cl, decls, src, a)
    }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::StructLit
      | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit
      | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked
      | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => { return CSpan(s = 0, n = 0) }
  }
}
## `X` of a comptime member count, `typeinfo(X).n`, `typeinfo(X).fields.len` or `typeinfo(X).variants.len`,
## spelled as `ct_typeinfo_text` answers; empty for any other expression.
pub ct_count_text := fn(e : ptr(Expr), decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena) -> CSpan {
  q := ct_field_read(e, src, "n")
  match q { Some(b) => { return ct_typeinfo_text(b, decls, src, a) }; None => {} }
  l := ct_field_read(e, src, "len")
  match l {
    Some(b) => {
      f := ct_field_read(b, src, "fields")
      match f { Some(t) => { return ct_typeinfo_text(t, decls, src, a) }; None => {} }
      v := ct_field_read(b, src, "variants")
      match v { Some(t) => { return ct_typeinfo_text(t, decls, src, a) }; None => {} }
    }
    None => {}
  }
  CSpan(s = 0, n = 0)
}
## The base of the field read `<base>.<part>`; `None` for any other expression.
ct_field_read := fn(e : ptr(Expr), src : ptr(u8), part : str) -> Option(ptr(Expr)) {
  match deref(e) {
    Expr::Field(base, fs, fl) => {
      if str_at((src + fs), fl) != part { return Option(ptr(Expr)).None }
      return Option(ptr(Expr)).Some(base)
    }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call
      | Expr::StructLit | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit
      | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked
      | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => { return Option(ptr(Expr)).None }
  }
}
## The spelling of a name or of `name.part`: the two forms an arm's binding is read in.
ct_read_text := fn(e : ptr(Expr), src : ptr(u8)) -> CSpan {
  match deref(e) {
    Expr::Var(s, n) => { return CSpan(s = s, n = n) }
    Expr::Field(base, fs, fl) => {
      vn := var_name_span(base)
      if vn.n == 0 { return CSpan(s = 0, n = 0) }
      return CSpan(s = vn.s, n = fs + fl - vn.s)
    }
    Expr::Num | Expr::BoolLit | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit
      | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index
      | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda
      | Expr::FnRef | Expr::Bitcast | Expr::Loop => { return CSpan(s = 0, n = 0) }
  }
}

## What a comptime `match` scrutinee is, reduced to the case its arms are compared with and the type
## behind it (`[ts, ts+tl)`: the reflected type, the scalar a kind is of, or a variant's payload type).
pub CtCase := struct { kind : CtKind, ts : usize, tl : usize }
## `[ts, ts+tl)` is the caller's substituted `ct_typeinfo_text`, empty when the scrutinee is no
## `typeinfo(X)`: then it is a `ScalarKind` binding, or the `payload` of the variant a loop is at, an
## `Option(type)`. A scrutinee that is none of these is `CkUnknown`.
pub ct_case := fn(scrut : ptr(Expr), ts : usize, tl : usize, decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena) -> CtCase {
  if tl != 0 {
    return ct_type_case_of(ts, tl, decls, src)
  }
  rd := ct_read_text(scrut, src)
  k := ct_bound_type(src, rd.s, rd.n, true)
  if k.n != 0 {
    sk : CtKind = if ct_open_word(k.s, k.n, decls, src) { CtKind.CkWord } else { ct_scalar_case(k.s, k.n, src) }
    return CtCase(kind = sk, ts = k.s, tl = k.n)
  }
  pm := ct_member_read(scrut, src, "payload")
  match pm {
    Some(q) => {
      m := deref(ct_mem_p(q))
      if m.tl == 0 { return CtCase(kind = CtKind.CkNone, ts = 0, tl = 0) }
      p := variant_payload_span(decls, src, m.cs, m.cl, m.ns, m.nl, a)
      return CtCase(kind = CtKind.CkSome, ts = p.s, tl = p.n)
    }
    None => {}
  }
  CtCase(kind = CtKind.CkUnknown, ts = 0, tl = 0)
}

## What a comptime `match` selects: an arm, no arm (the arms do not cover the case, which the checker
## refuses), or nothing because the scrutinee has no known case. Only the caller can report the last one.
pub CtPick := enum { Take(ptr(mut Arm)), NoArm, Unknown }
## The FIRST arm that names the case or is `_` (Comptime §8.2, Control Flow §5.3): a wildcard above a named
## arm wins over it, exactly as at runtime.
pub ct_pick := fn(c : CtCase, arms : Option(ptr(mut Arm)), src : ptr(u8)) -> CtPick {
  cn : Option(str) = ct_kind_name(c.kind)
  match cn {
    Some(nm) => { return ct_pick_named(nm, arms, src) }
    None => {}
  }
  ## a `_` above every named arm takes any case, a scrutinee's that is not known here too
  match arms {
    Some(q) => { if deref(arm_p(q)).wild == 1 { return CtPick.Take(q) } }
    None => {}
  }
  CtPick.Unknown
}
ct_pick_named := fn(nm : str, arms : Option(ptr(mut Arm)), src : ptr(u8)) -> CtPick {
  mut c : Option(ptr(mut Arm)) = arms
  loop {
    match c {
      Some(q) => {
        am := deref(arm_p(q))
        if am.wild == 1 { return CtPick.Take(q) }
        if am.wild == 0 and am.vl != 0 and str_at((src + am.vs), am.vl) == nm { return CtPick.Take(q) }
        c = am.next
      }
      None => { break }
    }
  }
  CtPick.NoArm
}
## The value expression of the arm a comptime `match` used as a condition selects.
pub ct_pick_value := fn(scrut : ptr(Expr), arms : Option(ptr(mut Arm)), ts : usize, tl : usize, decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena) -> Option(ptr(Expr)) {
  ct_pick_case_value(ct_case(scrut, ts, tl, decls, src, a), arms, src)
}
pub ct_pick_case_value := fn(c : CtCase, arms : Option(ptr(mut Arm)), src : ptr(u8)) -> Option(ptr(Expr)) {
  p := ct_pick(c, arms, src)
  match p {
    CtPick::Take(q) => { am := deref(arm_p(q)); return Option(ptr(Expr)).Some(am.body) }
    CtPick::NoArm => { return Option(ptr(Expr)).None }
    CtPick::Unknown => { return Option(ptr(Expr)).None }
  }
}

## Fill `f` with the comptime binding the arm at `q` takes from the case `c`; false when it takes none.
## `up` is the caller's to restore. The bound type is written out in full by the declaration or the
## instance, so it needs no substitution.
pub ct_arm_bound := fn(in out f : CtBound, c : CtCase, q : ptr(mut Arm), decls : ptr(rt::Vec), src : ptr(u8)) -> bool {
  am := deref(arm_p(q))
  if am.wild != 0 { return false }
  cnt := ast::bind_count(am.binds_head)
  if cnt == 0 { return false }
  f.ts = c.ts
  f.tl = c.tl
  f.sort = CtBindSort.BTy
  mut at : usize = 0
  mut lone := cnt == 1
  k : CtKind = c.kind
  match k {
    CtKind::CkScalar => { f.sort = CtBindSort.BKind; at = 1 }
    CtKind::CkBrand => {
      bn := base_type_name(src, c.ts, c.tl)
      u := brand_underlying(decls, src, bn.s, bn.n)
      f.ts = u.s
      f.tl = u.n
    }
    CtKind::CkArray => {
      e := targ_arr_elem(src, c.ts, c.tl)
      f.ts = e.s
      f.tl = e.n
    }
    CtKind::CkPointer => {
      f.ts = ptr_target_pointee_s(src, c.ts, c.tl)
      f.tl = ptr_target_pointee_n(src, c.ts, c.tl)
    }
    CtKind::CkSome => { lone = false }
    CtKind::CkUnknown | CtKind::CkStruct | CtKind::CkEnum | CtKind::CkUnion
      | CtKind::CkTuple | CtKind::CkStr | CtKind::CkFunction | CtKind::CkBool | CtKind::CkChar | CtKind::CkInt | CtKind::CkUint | CtKind::CkBits
      | CtKind::CkFloat | CtKind::CkWord | CtKind::CkNone => { return false }
  }
  if lone {
    f.sort = CtBindSort.BDesc
    at = 0
  }
  if usize(cnt) <= at { return false }
  mut b := am.binds_head
  loop {
    match b {
      Some(bq) => {
        if at == 0 {
          f.ns = ast::bnd_ns(bq)
          f.nl = ast::bnd_nl(bq)
          return f.tl != 0 and str_at((src + f.ns), f.nl) != "_"
        }
        at -= 1
        b = ast::bnd_next(bq)
      }
      None => { break }
    }
  }
  false
}

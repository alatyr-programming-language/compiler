## selfhost::ir::gword — the word of a module value's initializer (#2579).
##
## A module-level data binding is initialized with a compile-time-known value, and nothing runs before
## `_start` (Memory §2.2, Declarations §7.1): a value with storage has its initializer's word in the data
## section. This module is the one evaluator of that word, for the four data emitters, for the predicates
## that ask whether such a cell exists, and for `check`, which refuses what it does not answer.
##
## It evaluates scalar expressions at their types: literals, references to immutable module values, the
## operators, conversions and brand constructors, `if`, `size`/`align`, `bitcast`, a field, an element or
## the length of a constant. A guard that fails (an overflow, a narrowing, a zero divisor) gives no value:
## Comptime §2.6 makes it a diagnostic, never a wrapped word.
## (A child module of `ir`, like `fglobal`.)
(Arg, Decl, Expr) := ast
streq := lower_ctx::streq

## A value: its word in the canonical form of its type `t` (a float's word is its bits). For a constant
## expression of integer literals (`VcLit`, Comptime §1.1) `w` holds the low 64 bits, and `ex` says how they
## give the exact value.
pub GwVal := struct { w : i64, t : VTy, ex : GwEx }
## `w` read as a signed number, `w` read unsigned (a value of at least 2^63), or not at all.
GwEx := enum { ExSigned, ExUnsigned, ExLost }
gw_ex_s := fn(x : GwEx) -> bool { match x { ExSigned => { true }; ExUnsigned | ExLost => { false } } }
gw_ex_u := fn(x : GwEx) -> bool { match x { ExUnsigned => { true }; ExSigned | ExLost => { false } } }

## Where an expression is read: the module whose bindings its names mean, and whether an `unchecked`
## encloses it. `flt`: what is done with floating-point values, whose literals need the arena.
GwCx := struct { decls : ptr(rt::Vec), src : ptr(u8), ms : usize, ml : usize, un : bool, flt : GwFlt, depth : usize }
## Evaluate them, take their type alone (their word is 0), or answer nothing where one is met.
GwFlt := enum { FlValue, FlType, FlNone }
gw_flt_value := fn(f : GwFlt) -> bool { match f { FlValue => { true }; FlType | FlNone => { false } } }
gw_flt_none := fn(f : GwFlt) -> bool { match f { FlNone => { true }; FlValue | FlType => { false } } }
## The bound on nesting, constant-to-constant hops included; `check` has refused a cycle (Declarations §7.1).
GW_DEPTH : usize = 200

## An expression written out in the source, with the module it is read in and its declared type's span.
GwNode := struct { e : ptr(Expr), ms : usize, ml : usize, ts : usize, tn : usize }

gw_some := fn(w : i64, t : VTy) -> Option(GwVal) { Option(GwVal).Some(GwVal(w = w, t = t, ex = GwEx.ExSigned)) }
gw_bool := fn(b : bool) -> Option(GwVal) { if b { gw_some(1, vty_bool()) } else { gw_some(0, vty_bool()) } }
gw_is_bool := fn(t : VTy) -> bool {
  c : VCls = t.cls
  match c { VcBool => { true }; VcAbsent | VcUnknown | VcLit | VcInt | VcPtr | VcAgg | VcFloat => { false } }
}
## An unsigned type of eight bytes: the one whose canonical word can read as a negative number.
gw_is_u64 := fn(t : VTy) -> bool { vty_is_int(t) and t.bytes == 8 and sgn_eq(t.sg, Sgn.SgU) }
## unchecked-ok: the bits of a word, read unsigned; every word has them.
gw_u := fn(w : i64) -> u64 { unchecked bitcast(u64, w) }
## unchecked-ok: the bits of an unsigned word, read signed.
gw_s := fn(u : u64) -> i64 { unchecked bitcast(i64, u) }

## Is the integer `w` (signed, or unsigned when `u64w`) a value of the integer type `t`?
gw_fits := fn(w : i64, u64w : bool, t : VTy) -> bool {
  if gw_is_u64(t) { return u64w or w >= 0 }
  if u64w and w < 0 { return false }
  co : Option(i64) = vty_word(w, t)
  match co { Some(c) => { c == w }; None => { false } }
}

## The declaration index of the module value `[s, s+n)` names, or -1. A bare name its own module does not
## declare is one brought in from elsewhere: the only module value of that name in the program.
gw_decl := fn(cx : GwCx, s : usize, n : usize) -> i64 {
  di := lower_layout::const_ref_decl(cx.decls, cx.src, s, n, lower_layout::ModSpan(s = cx.ms, l = cx.ml), true)
  if di >= 0 { return di }
  lower_layout::const_only_decl(cx.decls, cx.src, s, n)
}
gw_decl_at := fn(cx : GwCx, di : i64) -> Decl { deref(lower_ctx::decl_get(cx.decls, usize(di))) }
gw_in_decl := fn(cx : GwCx, d : Decl) -> GwCx {
  GwCx(decls = cx.decls, src = cx.src, ms = d.mod_start, ml = d.mod_len, un = false, flt = cx.flt, depth = cx.depth + 1)
}
## Is `d` an immutable module value with an initializer?
gw_const := fn(cx : GwCx, d : Decl) -> bool {
  gw_value_decl(d) and not ast::local_is_mut(cx.src, d.name_start)
}

## The value of `e` for a place of type `want`: a literal takes it, and a value of another type is
## converted, checked. An unknown `want` leaves the value as it is.
gw_at := fn(in out a : rt::Arena, cx : GwCx, e : ptr(Expr), want : VTy) -> Option(GwVal) {
  v := gw_eval(a, cx, e, want)?
  if not gw_kernel(want) { return Option(GwVal).Some(v) }
  ## `K : u8 = unchecked (200 + 100)`: a literal expression meets its type here, inside the `unchecked`.
  gw_conv(v, want, cx.un or (vty_is_lit(v.t) and gw_unchecked(e)))
}
gw_unchecked := fn(e : ptr(Expr)) -> bool {
  match deref(e) {
    Expr::Unchecked(inner) => { true }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit | Expr::Field
      | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try
      | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => { false }
  }
}
## A type this module converts to: an integer, `bool`, a float or a pointer.
gw_kernel := fn(t : VTy) -> bool {
  c : VCls = t.cls
  match c { VcInt | VcBool | VcPtr | VcFloat => { true }; VcAbsent | VcUnknown | VcLit | VcAgg => { false } }
}
## `T(v)`: `v` at the kernel type `t` (Types §4.2). None when the value is not one of `t`'s, unless `un`,
## where the integer wraps.
gw_conv := fn(v : GwVal, t : VTy, un : bool) -> Option(GwVal) {
  vt : VTy = v.t
  if vty_same(vt, t) { return Option(GwVal).Some(v) }
  if vty_is_float(t) { return gw_to_float(v, t) }
  if vty_is_float(vt) { return gw_float_to_int(v, t) }
  if vty_is_ptr(t) { if vty_is_lit(vt) { return gw_some(v.w, t) } return Option(GwVal).None }
  if not vty_is_int(t) or vty_is_ptr(vt) { return Option(GwVal).None }
  if not vty_is_lit(vt) and not vty_is_int(vt) and not gw_is_bool(vt) { return Option(GwVal).None }
  ## A literal expression whose signed value is not held is at least 2^63 (`check` ranged it): a `u64`'s.
  mut fits := false
  if vty_is_lit(vt) and not gw_ex_s(v.ex) { fits = gw_is_u64(t) } else { fits = gw_fits(v.w, gw_is_u64(vt), t) }
  if not fits and not un { return Option(GwVal).None }
  w := vty_word(v.w, t)?
  gw_some(w, t)
}

gw_eval := fn(in out a : rt::Arena, cx0 : GwCx, e : ptr(Expr), want : VTy) -> Option(GwVal) {
  if cx0.depth > GW_DEPTH or not expr_present(e) { return Option(GwVal).None }
  mut cx := cx0
  cx.depth = cx0.depth + 1
  match deref(e) {
    Expr::Num(v, s, n) => { gw_num(a, cx, v, s, n, want) }
    Expr::BoolLit(v) => { gw_some(i64(v), vty_bool()) }
    Expr::FloatLit(s, n) => {
      if gw_flt_none(cx.flt) { return Option(GwVal).None }
      mut t : VTy = vty_float(8)
      if vty_is_float(want) { t = want }
      if not gw_flt_value(cx.flt) { return gw_some(0, t) }
      b := fd_bits(a, str_at((cx.src + s), n), t.bytes == 8)?
      gw_some(b, t)
    }
    Expr::Unchecked(inner) => { cx.un = true; gw_eval(a, cx, inner, want) }
    Expr::Var(s, n) => { gw_name(a, cx, s, n) }
    Expr::Bin(op, l, r) => { gw_bin(a, cx, op, l, r, want) }
    Expr::If(c, th, el) => { gw_if(a, cx, c, th, el, want) }
    Expr::Call(cs, cl, na, ah) => { gw_call(a, cx, e, cs, cl, na, ah, want) }
    Expr::Bitcast(inner, ts, tl) => { gw_bitcast(a, cx, inner, sema::sema_vty_name(cx.src, ts, tl, cx.decls)) }
    Expr::Field(b, fs, fl) => {
      if str_at((cx.src + fs), fl) == "len" {
        lo : Option(GwVal) = gw_len(cx, b)
        match lo { Some(v) => { return lo }; None => {} }
      }
      gw_place(a, cx, e)
    }
    Expr::Index => { gw_place(a, cx, e) }
    Expr::Match | Expr::StructLit | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit
      | Expr::Try | Expr::Slice | Expr::CompField | Expr::Lambda | Expr::FnRef | Expr::Loop => { Option(GwVal).None }
  }
}
## An integer literal: a number, or at a float type the float of its value.
gw_num := fn(in out a : rt::Arena, cx : GwCx, v : i64, s : usize, n : usize, want : VTy) -> Option(GwVal) {
  if vty_is_float(want) {
    if gw_flt_none(cx.flt) { return Option(GwVal).None }
    if not gw_flt_value(cx.flt) { return gw_some(0, want) }
    b := fd_num_bits(a, v, str_at((cx.src + s), n), want.bytes == 8)?
    return gw_some(b, want)
  }
  mut ex : GwEx = GwEx.ExSigned
  if v < 0 and n != 0 and str_at((cx.src + s), 1) != "-" { ex = GwEx.ExUnsigned }
  Option(GwVal).Some(GwVal(w = v, t = vty_lit(), ex = ex))
}
## A reference to an immutable module value: its initializer's value at its own type, its names read in
## its own module.
gw_name := fn(in out a : rt::Arena, cx : GwCx, s : usize, n : usize) -> Option(GwVal) {
  di := gw_decl(cx, s, n)
  if di < 0 { return Option(GwVal).None }
  d : Decl = gw_decl_at(cx, di)
  if not gw_const(cx, d) { return Option(GwVal).None }
  gw_of_decl(a, gw_in_decl(cx, d), d)
}
gw_of_decl := fn(in out a : rt::Arena, cx : GwCx, d : Decl) -> Option(GwVal) {
  lt := ast::local_type_span(cx.src, d.name_start, d.name_len)
  if lt.n == 0 { return gw_eval(a, cx, d.value, vty_unknown()) }
  t : VTy = sema::sema_vty_name(cx.src, lt.s, lt.n, cx.decls)
  if not gw_kernel(t) { return Option(GwVal).None }
  gw_at(a, cx, d.value, t)
}
gw_if := fn(in out a : rt::Arena, cx : GwCx, c : ptr(Expr), th : ptr(Expr), el : ptr(Expr), want : VTy) -> Option(GwVal) {
  cv := gw_eval(a, cx, c, vty_bool())?
  if not gw_is_bool(cv.t) { return Option(GwVal).None }
  mut e := el
  mut other := th
  if cv.w != 0 { e = th; other = el }
  v := gw_eval(a, cx, e, want)?
  if not vty_is_lit(v.t) and not sema::sema_vty_float_lit(e) { return Option(GwVal).Some(v) }
  ## A literal branch has the type of the other one (Types §2.3).
  oo : Option(GwVal) = gw_eval(a, cx, other, want)
  match oo { Some(o) => { if gw_kernel(o.t) { gw_at(a, cx, e, o.t) } else { Option(GwVal).Some(v) } }; None => { Option(GwVal).None } }
}

## ── operators ──

## Is `e` built of integer literals alone, by an operator? At a float type its domain is open (spec#87).
gw_int_expr := fn(e : ptr(Expr)) -> bool {
  match deref(e) {
    Expr::Unchecked(inner) => { gw_int_expr(inner) }
    Expr::Bin(op, l, r) => { gw_int_part(l) and gw_int_part(r) }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::If | Expr::Match | Expr::Call | Expr::StructLit | Expr::Field
      | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try
      | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => { false }
  }
}
gw_int_part := fn(e : ptr(Expr)) -> bool {
  match deref(e) {
    Expr::Num => { true }
    Expr::Bin | Expr::Unchecked => { gw_int_expr(e) }
    Expr::BoolLit | Expr::Var | Expr::If | Expr::Match | Expr::Call | Expr::StructLit | Expr::Field
      | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try
      | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => { false }
  }
}
gw_bin := fn(in out a : rt::Arena, cx : GwCx, op : u8, l : ptr(Expr), r : ptr(Expr), want : VTy) -> Option(GwVal) {
  if op == 40 or op == 41 or op == 42 { return gw_logic(a, cx, op, l, r) }
  cmp := lower_layout::ex_is_cmp_op(op)
  mut w : VTy = vty_unknown()
  if vty_is_float(want) and not cmp { w = want }
  neg := op == 17 and ast::neg_zero_is(l)
  ## A float's operands take one type: the typed one's.
  mut rv := gw_eval(a, cx, r, w)?
  if neg {
    if vty_is_float(rv.t) {
      if gw_int_part(r) { return Option(GwVal).None }
      return gw_some(fglobal::fg_neg(rv.w, rv.t.bytes == 8), rv.t)
    }
    if vty_is_lit(rv.t) { return gw_lit_op(op, GwVal(w = 0, t = rv.t, ex = GwEx.ExSigned), rv) }
    if not vty_is_int(rv.t) { return Option(GwVal).None }
    ## An unsigned `-` is modulo the width (Concurrency §6.5).
    return gw_int_op(op, 0, rv.w, rv.t, cx.un or sgn_eq(rv.t.sg, Sgn.SgU))
  }
  mut lv := gw_eval(a, cx, l, w)?
  if vty_is_float(lv.t) or vty_is_float(rv.t) {
    if gw_int_expr(l) or gw_int_expr(r) { return Option(GwVal).None }
    mut ft : VTy = vty_float(8)
    if vty_is_float(rv.t) and not sema::sema_vty_float_lit(r) { ft = rv.t }
    if vty_is_float(lv.t) and not sema::sema_vty_float_lit(l) { ft = lv.t }
    if vty_is_float(w) { ft = w }
    if not vty_same(lv.t, ft) { lv = gw_eval(a, cx, l, ft)? }
    if not vty_same(rv.t, ft) { rv = gw_eval(a, cx, r, ft)? }
    if not vty_same(lv.t, ft) or not vty_same(rv.t, ft) { return Option(GwVal).None }
    if cmp { return gw_float_cmp(op, lv, rv) }
    return gw_float_op(op, lv, rv)
  }
  if vty_is_lit(lv.t) and vty_is_lit(rv.t) {
    if cmp {
      if gw_lit_pos(lv) and gw_lit_pos(rv) { return gw_cmp(op, lv.w, rv.w, true) }
      if not gw_ex_s(lv.ex) or not gw_ex_s(rv.ex) { return Option(GwVal).None }
      return gw_cmp(op, lv.w, rv.w, false)
    }
    return gw_lit_op(op, lv, rv)
  }
  ## A literal operand is a value of the other's type.
  mut t : VTy = lv.t
  if vty_is_lit(lv.t) { t = rv.t }
  mut x := lv.w
  mut y := rv.w
  if vty_is_lit(lv.t) { x = vty_word(lv.w, t)? } else if vty_is_lit(rv.t) { y = vty_word(rv.w, t)? } else if not vty_same(lv.t, rv.t) { return Option(GwVal).None }
  if vty_is_ptr(t) { return Option(GwVal).None }
  if cmp { return gw_cmp(op, x, y, gw_is_u64(t)) }
  if gw_is_bool(t) {
    if op == 34 { return gw_some(x & y, t) }
    if op == 35 { return gw_some(x | y, t) }
    if op == 36 { return gw_some(x ^ y, t) }
    return Option(GwVal).None
  }
  gw_int_op(op, x, y, t, cx.un)
}
gw_logic := fn(in out a : rt::Arena, cx : GwCx, op : u8, l : ptr(Expr), r : ptr(Expr)) -> Option(GwVal) {
  lv := gw_eval(a, cx, l, vty_bool())?
  if not gw_is_bool(lv.t) { return Option(GwVal).None }
  if op == 42 { return gw_bool(lv.w == 0) }
  ## The right operand runs only when the left one does not decide.
  if op == 40 and lv.w == 0 { return gw_bool(false) }
  if op == 41 and lv.w != 0 { return gw_bool(true) }
  rv := gw_eval(a, cx, r, vty_bool())?
  if not gw_is_bool(rv.t) { return Option(GwVal).None }
  gw_bool(rv.w != 0)
}
gw_cmp := fn(op : u8, x : i64, y : i64, uns : bool) -> Option(GwVal) {
  mut lt := x < y
  if uns { lt = gw_u(x) < gw_u(y) }
  if op == 20 { return gw_bool(x == y) }
  if op == 28 { return gw_bool(x != y) }
  if op == 24 { return gw_bool(lt) }
  if op == 25 { return gw_bool(not lt and x != y) }
  if op == 26 { return gw_bool(lt or x == y) }
  if op == 27 { return gw_bool(not lt) }
  Option(GwVal).None
}
## Does `x op y` leave the signed 64-bit range, for `+ - *` (`r` is the wrapped result)?
gw_ovf_s := fn(op : u8, x : i64, y : i64, r : i64) -> bool {
  if op == 16 { return (x >= 0) == (y >= 0) and (r >= 0) != (x >= 0) }
  if op == 17 { return (x >= 0) != (y >= 0) and (r >= 0) != (x >= 0) }
  if x == 0 or y == 0 { return false }
  ## The least number over -1 is out of range itself, so it is asked first.
  if x == 0 - 1 { return r == y }
  if y == 0 - 1 { return r == x }
  r / y != x
}
## The same for the unsigned range.
gw_ovf_u := fn(op : u8, x : u64, y : u64, r : u64) -> bool {
  if op == 16 { return r < x }
  if op == 17 { return x < y }
  if x == 0 or y == 0 { return false }
  r / y != x
}
gw_wrap := fn(op : u8, x : i64, y : i64) -> i64 {
  ## unchecked-ok: the low 64 bits; `gw_ovf_s` and `gw_ovf_u` say whether they are the result.
  if op == 16 { return unchecked (x + y) }
  if op == 17 { return unchecked (x - y) } ## unchecked-ok: as `+`.
  unchecked (x * y) ## unchecked-ok: as `+`.
}
## Is a literal expression's exact value known and not negative? Its word reads as that value unsigned.
gw_lit_pos := fn(v : GwVal) -> bool { gw_ex_u(v.ex) or (gw_ex_s(v.ex) and v.w >= 0) }
gw_lit := fn(w : i64, ex : GwEx) -> Option(GwVal) { Option(GwVal).Some(GwVal(w = w, t = vty_lit(), ex = ex)) }
## The literal value whose word reads as the exact value unsigned.
gw_lit_u := fn(w : i64) -> Option(GwVal) { if w < 0 { gw_lit(w, GwEx.ExUnsigned) } else { gw_lit(w, GwEx.ExSigned) } }
## An operator over integer literals: exact integers (Comptime §1.1). `+ - *` keep the low bits when the
## exact value is not held, for the result's range is `check`'s; the others need it.
gw_lit_op := fn(op : u8, l : GwVal, r : GwVal) -> Option(GwVal) {
  pos := gw_lit_pos(l) and gw_lit_pos(r)
  held := gw_ex_s(l.ex) and gw_ex_s(r.ex)
  if op == 16 or op == 17 or op == 18 {
    w := gw_wrap(op, l.w, r.w)
    if pos and not gw_ovf_u(op, gw_u(l.w), gw_u(r.w), gw_u(w)) { return gw_lit_u(w) }
    ## Below zero, or an operand is: the signed range holds it or nothing does.
    if pos and op == 17 and w < 0 { return gw_lit(w, GwEx.ExSigned) }
    if held and not gw_ovf_s(op, l.w, r.w, w) { return gw_lit(w, GwEx.ExSigned) }
    return gw_lit(w, GwEx.ExLost)
  }
  if pos {
    v := gw_int_op(op, l.w, r.w, vty_u(8), false)?
    return gw_lit_u(v.w)
  }
  if not held { return Option(GwVal).None }
  w1 := gw_signed_op(op, l.w, r.w)?
  gw_lit(w1, GwEx.ExSigned)
}
## `/ % & | ^` over signed numbers. None for a zero divisor and for the least number over -1.
gw_signed_op := fn(op : u8, x : i64, y : i64) -> Option(i64) {
  if op == 34 { return Option(i64).Some(x & y) }
  if op == 35 { return Option(i64).Some(x | y) }
  if op == 36 { return Option(i64).Some(x ^ y) }
  if y == 0 or (y == 0 - 1 and x == 0 - 9223372036854775807 - 1) { return Option(i64).None }
  if op == 19 { return Option(i64).Some(x / y) }
  if op == 29 { return Option(i64).Some(x % y) }
  Option(i64).None
}
## An operator over two values of the integer type `t`. Outside `unchecked` a result that is not a value
## of `t` gives none; inside it wraps.
gw_int_op := fn(op : u8, x : i64, y : i64, t : VTy, un : bool) -> Option(GwVal) {
  uns := gw_is_u64(t)
  if op == 16 or op == 17 or op == 18 {
    r := gw_wrap(op, x, y)
    mut lost := false
    if uns { lost = gw_ovf_u(op, gw_u(x), gw_u(y), gw_u(r)) } else { lost = gw_ovf_s(op, x, y, r) or not gw_fits(r, false, t) }
    if lost and not un { return Option(GwVal).None }
    w := vty_word(r, t)?
    return gw_some(w, t)
  }
  if uns and (op == 19 or op == 29) {
    ux := gw_u(x)
    uy := gw_u(y)
    if uy == 0 { return Option(GwVal).None }
    if op == 19 { return gw_some(gw_s(ux / uy), t) }
    return gw_some(gw_s(ux % uy), t)
  }
  r1 := gw_signed_op(op, x, y)?
  ## `MIN / -1` at a narrow type leaves it, checked or not (Comptime §2.6).
  if not uns and not gw_fits(r1, false, t) { return Option(GwVal).None }
  gw_some(r1, t)
}

## ── floats: the arithmetic of the format itself (Comptime §1.1) ──

## unchecked-ok: a float's bits and the float are the same eight bytes.
gw_f64 := fn(w : i64) -> f64 { unchecked bitcast(f64, w) }
## unchecked-ok: as `gw_f64`.
gw_f64_bits := fn(x : f64) -> i64 { unchecked bitcast(i64, x) }
## unchecked-ok: the low four bytes of the word are the `f32`.
gw_f32 := fn(w : i64) -> f32 { unchecked bitcast(f32, u32(w)) }
## unchecked-ok: as `gw_f32`.
gw_f32_bits := fn(x : f32) -> i64 { i64(unchecked bitcast(u32, x)) }
gw_float_op := fn(op : u8, l : GwVal, r : GwVal) -> Option(GwVal) {
  if op != 16 and op != 17 and op != 18 and op != 19 { return Option(GwVal).None }
  if l.t.bytes == 8 {
    x := gw_f64(l.w)
    y := gw_f64(r.w)
    mut z := x + y
    if op == 17 { z = x - y }
    if op == 18 { z = x * y }
    if op == 19 { z = x / y }
    return gw_some(gw_f64_bits(z), l.t)
  }
  p := gw_f32(l.w)
  q := gw_f32(r.w)
  mut s := p + q
  if op == 17 { s = p - q }
  if op == 18 { s = p * q }
  if op == 19 { s = p / q }
  gw_some(gw_f32_bits(s), l.t)
}
## The `f64` of a float value: exact for an `f32`.
gw_as_f64 := fn(v : GwVal) -> f64 { if v.t.bytes == 8 { gw_f64(v.w) } else { f64(gw_f32(v.w)) } }
gw_float_cmp := fn(op : u8, l : GwVal, r : GwVal) -> Option(GwVal) {
  x := gw_as_f64(l)
  y := gw_as_f64(r)
  if op == 20 { return gw_bool(x == y) }
  if op == 28 { return gw_bool(x != y) }
  if op == 24 { return gw_bool(x < y) }
  if op == 25 { return gw_bool(x > y) }
  if op == 26 { return gw_bool(x <= y) }
  if op == 27 { return gw_bool(x >= y) }
  Option(GwVal).None
}
## The `f32` nearest to the `f64` of bits `w`, ties to even; none outside `f32`'s normal range, zero aside.
gw_narrow := fn(w : i64) -> Option(i64) {
  u := gw_u(w)
  sign := shl(shr(u, 63), 31)
  m := u & 4503599627370495
  e := shr(u, 52) & 2047
  if e == 0 and m == 0 { return Option(i64).Some(gw_s(sign)) }
  if e < 897 or e > 1150 { return Option(i64).None }
  q := shl(e - 896, 23) | shr(m, 29)
  rest := m & 536870911
  mut r := q
  if rest > 268435456 or (rest == 268435456 and (q & 1) == 1) { r = q + 1 }
  if r >= 2139095040 { return Option(i64).None }
  Option(i64).Some(gw_s(sign | r))
}
## A number at the float type `t`; an integer only when the format holds it exactly.
gw_to_float := fn(v : GwVal, t : VTy) -> Option(GwVal) {
  if vty_is_float(v.t) {
    if t.bytes == 8 { return gw_some(gw_f64_bits(gw_as_f64(v)), t) }
    n := gw_narrow(v.w)?
    return gw_some(n, t)
  }
  if not vty_is_int(v.t) and not vty_is_lit(v.t) { return Option(GwVal).None }
  mut lim : i64 = 9007199254740992
  if t.bytes != 8 { lim = 16777216 }
  if not gw_ex_s(v.ex) or v.w > lim or v.w < 0 - lim { return Option(GwVal).None }
  y := gw_f64_bits(f64(v.w))
  if t.bytes == 8 { return gw_some(y, t) }
  z := gw_narrow(y)?
  gw_some(z, t)
}
## An integer of a float, toward zero (Types §4.2), when it is well inside the word.
gw_float_to_int := fn(v : GwVal, t : VTy) -> Option(GwVal) {
  if not vty_is_int(t) { return Option(GwVal).None }
  x := gw_as_f64(v)
  if not (x < 4611686018427387904.0 and x > 0.0 - 4611686018427387904.0) { return Option(GwVal).None }
  w := i64(x)
  if not gw_fits(w, false, t) { return Option(GwVal).None }
  gw_some(w, t)
}

## ── calls, places ──

gw_arg := fn(ah : Option(ptr(mut Arg)), k : usize) -> Option(ptr(Expr)) {
  mut g := ah
  mut i : usize = 0
  loop {
    match g {
      Some(gq) => {
        ga := deref(arg_p(gq))
        if i == k { return Option(ptr(Expr)).Some(ga.e) }
        i += 1
        g = ga.next
      }
      None => { return Option(ptr(Expr)).None }
    }
  }
  Option(ptr(Expr)).None
}
## A conversion `T(x)`, a brand's constructor, a shift, `size(T)` or `align(T)`. A call of a function the
## program or a library declares gives no value.
gw_call := fn(in out a : rt::Arena, cx : GwCx, e : ptr(Expr), cs : usize, cl : usize, na : usize, ah : Option(ptr(mut Arg)), want : VTy) -> Option(GwVal) {
  x := gw_arg(ah, 0)?
  t : VTy = sema::sema_vty_name(cx.src, cs, cl, cx.decls)
  bo : Option(ptr(Expr)) = lower_layout::brand_ctor_value(cx.decls, cx.src, e)
  match bo { Some(bv) => { if gw_kernel(t) { return gw_at(a, cx, bv, t) } }; None => {} }
  ## A conversion by an alias's name, `W(5)` for `W := u64`.
  if na == 1 and gw_kernel(t) and not vty_is_ptr(t) and not sema::sema_names_fn(cx.decls, cx.src, cs, cl) { return gw_at(a, cx, x, t) }
  nm := lower_layout::intrinsic_callee(cx.decls, cx.src, cs, cl)
  if nm.len == 0 { return Option(GwVal).None }
  if na == 1 and (nm == "size" or nm == "align") { return gw_layout(a, cx, nm == "size", x) }
  if na == 2 and (nm == "shl" or nm == "shr") {
    y := gw_arg(ah, 1)?
    return gw_shift(a, cx, nm == "shl", x, y, want)
  }
  st : VTy = sema::sema_vty_scalar(cx.src, cs, cl)
  if na != 1 or vty_is_ptr(st) or not gw_kernel(st) { return Option(GwVal).None }
  gw_at(a, cx, x, st)
}
## `shl(x, n)` and `shr(x, n)` (OP-6): the bits leave at the end, an amount outside the width has no value.
gw_shift := fn(in out a : rt::Arena, cx : GwCx, left : bool, x : ptr(Expr), y : ptr(Expr), want : VTy) -> Option(GwVal) {
  xv := gw_at(a, cx, x, want)?
  yv := gw_eval(a, cx, y, vty_unknown())?
  t : VTy = xv.t
  if not vty_is_int(t) or (not vty_is_int(yv.t) and not vty_is_lit(yv.t)) { return Option(GwVal).None }
  if yv.w < 0 or gw_u(yv.w) >= t.bytes * 8 { return Option(GwVal).None }
  n := gw_u(yv.w)
  if left { w := vty_word(gw_s(shl(gw_u(xv.w), n)), t)?; return gw_some(w, t) }
  if gw_is_u64(t) { return gw_some(gw_s(shr(gw_u(xv.w), n)), t) }
  gw_some(shr(xv.w, i64(n)), t)
}
## `size(T)` or `align(T)` (Types §6): a scalar's, or the size of a struct.
gw_layout := fn(in out a : rt::Arena, cx : GwCx, size : bool, x : ptr(Expr)) -> Option(GwVal) {
  match deref(x) {
    Expr::Var(s, n) => {
      st : VTy = sema::sema_vty_scalar(cx.src, s, n)
      if vty_known(st) and not vty_is_ptr(st) {
        if size { return gw_some(i64(st.bytes), vty_u(8)) }
        return gw_some(i64(lower_layout::type_byte_align(cx.src, s, n)), vty_u(8))
      }
      if not size or not gw_flt_value(cx.flt) or lower_layout::struct_decl_of(cx.decls, cx.src, s, n) < 0 { return Option(GwVal).None }
      gw_some(i64(lower_layout::layout_type_size_bytes(cx.decls, cx.src, s, n, a)), vty_u(8))
    }
    Expr::Num | Expr::BoolLit | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit | Expr::Field
      | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try
      | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast
      | Expr::Loop => { Option(GwVal).None }
  }
}
## `bitcast(T, x)` between values of one size (Types §4.4).
gw_bitcast := fn(in out a : rt::Arena, cx : GwCx, x : ptr(Expr), t : VTy) -> Option(GwVal) {
  if not gw_kernel(t) or gw_is_bool(t) { return Option(GwVal).None }
  v := gw_eval(a, cx, x, vty_unknown())?
  if vty_is_lit(v.t) { w0 := vty_word(v.w, t)?; return gw_some(w0, t) }
  if v.t.bytes != t.bytes { return Option(GwVal).None }
  mut wt : VTy = t
  if vty_is_float(t) { wt = vty_u(t.bytes) }
  w := vty_word(v.w, wt)?
  gw_some(w, t)
}
## The field or the element `e` names, when the constant it is a part of is written out.
gw_place := fn(in out a : rt::Arena, cx : GwCx, e : ptr(Expr)) -> Option(GwVal) {
  nd := gw_node(a, cx, e)?
  mut c := cx
  c.ms = nd.ms
  c.ml = nd.ml
  c.un = false
  if nd.tn == 0 { return gw_eval(a, c, nd.e, vty_unknown()) }
  t : VTy = sema::sema_vty_name(cx.src, nd.ts, nd.tn, cx.decls)
  if not gw_kernel(t) { return Option(GwVal).None }
  gw_at(a, c, nd.e, t)
}
gw_node := fn(in out a : rt::Arena, cx0 : GwCx, e : ptr(Expr)) -> Option(GwNode) {
  if cx0.depth > GW_DEPTH { return Option(GwNode).None }
  mut cx := cx0
  cx.depth = cx0.depth + 1
  match deref(e) {
    Expr::Var(s, n) => {
      di := gw_decl(cx, s, n)
      if di < 0 { return Option(GwNode).None }
      d : Decl = gw_decl_at(cx, di)
      if not gw_const(cx, d) { return Option(GwNode).None }
      lt := ast::local_type_span(cx.src, d.name_start, d.name_len)
      Option(GwNode).Some(GwNode(e = d.value, ms = d.mod_start, ml = d.mod_len, ts = lt.s, tn = lt.n))
    }
    Expr::Field(b, fs, fl) => {
      bn := gw_node(a, cx, b)?
      gw_field(cx, bn, fs, fl)
    }
    Expr::Index(b, i) => {
      an := gw_node(a, cx, b)?
      iv := gw_eval(a, cx, i, vty_unknown())?
      if iv.w < 0 or (not vty_is_lit(iv.t) and not vty_is_int(iv.t)) { return Option(GwNode).None }
      x := gw_arg(lower_layout::ex_array_lit_ehead(an.e), usize(iv.w))?
      mut ts : usize = 0
      mut tn : usize = 0
      if an.tn != 0 { es := lower_layout::arr_field_elem_span(cx.src, an.ts, an.tn); ts = es.s; tn = es.n }
      Option(GwNode).Some(GwNode(e = x, ms = an.ms, ml = an.ml, ts = ts, tn = tn))
    }
    Expr::Num | Expr::BoolLit | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit
      | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Try
      | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast
      | Expr::Loop => { Option(GwNode).None }
  }
}
## Field `[fs, fs+fl)` of a struct literal: its initializers stand in declaration order.
gw_field := fn(cx : GwCx, b : GwNode, fs : usize, fl : usize) -> Option(GwNode) {
  di := lower_layout::struct_decl_of(cx.decls, cx.src, lower_ctx::expr_struct_lit_ns(b.e), lower_ctx::expr_struct_lit_nl(b.e))
  if di < 0 { return Option(GwNode).None }
  d : Decl = gw_decl_at(cx, di)
  mut f := d.fields_head
  mut k : usize = 0
  loop {
    match f {
      Some(fq) => {
        fd := deref(ast::fld_p(fq))
        if streq(cx.src, fd.ns, fd.nl, fs, fl) {
          x := gw_arg(lower_layout::ex_struct_lit_args(b.e), k)?
          return Option(GwNode).Some(GwNode(e = x, ms = b.ms, ml = b.ml, ts = fd.ts, tn = fd.tl))
        }
        k += 1
        f = fd.next
      }
      None => { return Option(GwNode).None }
    }
  }
  Option(GwNode).None
}
## `x.len` of a string literal, or of the constant string or array `x` names.
gw_len := fn(cx : GwCx, b : ptr(Expr)) -> Option(GwVal) {
  match deref(b) {
    Expr::StrLit(ss, sl, lb, x3, x4) => { gw_some(i64(sl), vty_u(8)) }
    Expr::ArrayLit(nel, eh) => { gw_some(i64(nel), vty_u(8)) }
    Expr::Var(s, n) => {
      di := gw_decl(cx, s, n)
      if di < 0 { return Option(GwVal).None }
      d : Decl = gw_decl_at(cx, di)
      if not gw_const(cx, d) or cx.depth > GW_DEPTH { return Option(GwVal).None }
      gw_len(gw_in_decl(cx, d), d.value)
    }
    Expr::Num | Expr::BoolLit | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit | Expr::Field
      | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice
      | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => { Option(GwVal).None }
  }
}

## ── the answers ──

## The value of the scalar module value `d` at its type; none when it is an aggregate, has no initializer,
## or its initializer is not one this module evaluates.
pub gword_of := fn(in out a : rt::Arena, decls : ptr(rt::Vec), src : ptr(u8), d : Decl) -> Option(GwVal) {
  if not gw_value_decl(d) { return Option(GwVal).None }
  gw_of_decl(a, GwCx(decls = decls, src = src, ms = d.mod_start, ml = d.mod_len, un = false, flt = GwFlt.FlValue, depth = 0), d)
}
## Is `d` a module binding with an initializer, neither a function nor a type written out? The parser
## notes `K := J` and `K := u64(9)` as possible type aliases; one that is a type has no value here.
gw_value_decl := fn(d : Decl) -> bool {
  not d.is_fn and d.kind == lower_layout::DECL_KIND_VALUE and d.arity == 0 and d.ret_tl == 0
    and d.name_len != 0 and expr_present(d.value)
}
## The type of the scalar module value `d`, asked without an arena: the type its initializer is of, or none.
pub gword_type := fn(decls : ptr(rt::Vec), src : ptr(u8), d : Decl) -> VTy {
  vo : Option(GwVal) = gw_bare(decls, src, d, GwFlt.FlType)
  match vo { Some(v) => { v.t }; None => { vty_unknown() } }
}
gw_bare := fn(decls : ptr(rt::Vec), src : ptr(u8), d : Decl, flt : GwFlt) -> Option(GwVal) {
  if not gw_value_decl(d) { return Option(GwVal).None }
  ## An arena with no room: without float values nothing allocates from it.
  mut none : u8 = 0
  mut z := rt::Arena(base = ptr(mut none), off = 0, cap = 0)
  gw_of_decl(z, GwCx(decls = decls, src = src, ms = d.mod_start, ml = d.mod_len, un = false, flt = flt, depth = 0), d)
}
## The word of the integer, `bool` or pointer module value `d`, asked without an arena: nothing on the way
## may be a float or a struct's size.
pub gword_plain := fn(decls : ptr(rt::Vec), src : ptr(u8), d : Decl) -> Option(i64) {
  v := gw_bare(decls, src, d, GwFlt.FlNone)?
  Option(i64).Some(v.w)
}
## Does scalar module value `d` have a cell of its own on every target: a literal's (a float's written as an
## integer too), or a computed integer's, `bool`'s or pointer's? A computed float has one on x86_64 alone
## (`fglobal_of`).
pub gword_has_cell := fn(decls : ptr(rt::Vec), src : ptr(u8), d : Decl) -> bool {
  if lower_layout::global_has_scalar_cell(d) { return true }
  vo : Option(i64) = gword_plain(decls, src, d)
  match vo { Some(v) => { true }; None => { false } }
}
## The value whose cells are being written: the data emitters walk an initializer by its nodes, and the
## names inside it are read in this value's module.
pub GwRoot := struct { ms : usize, ml : usize, e : Option(ptr(Expr)), ts : usize, tn : usize }
mut GW_MS : usize = 0
mut GW_ML : usize = 0
mut GW_ROOT : Option(ptr(Expr)) = Option.None
mut GW_TS : usize = 0
mut GW_TN : usize = 0
## Names `d`, whose cells come next; the answer is what was named before, for `gword_leave` where one
## value's cells are written in the middle of another's.
pub gword_enter := fn(src : ptr(u8), d : Decl) -> GwRoot {
  was := GwRoot(ms = GW_MS, ml = GW_ML, e = GW_ROOT, ts = GW_TS, tn = GW_TN)
  lt := ast::local_type_span(src, d.name_start, d.name_len)
  gword_leave(GwRoot(ms = d.mod_start, ml = d.mod_len, e = Option(ptr(Expr)).Some(d.value), ts = lt.s, tn = lt.n))
  was
}
pub gword_mod := fn() -> lower_layout::ModSpan { lower_layout::ModSpan(s = GW_MS, l = GW_ML) }
pub gword_leave := fn(was : GwRoot) {
  GW_MS = was.ms
  GW_ML = was.ml
  GW_ROOT = was.e
  GW_TS = was.ts
  GW_TN = was.tn
}
## The floating-point type of the place the literal `x` stands in, or unknown: an integer literal there is
## a float (Types §2.3).
gw_float_place := fn(decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena, x : ptr(Expr)) -> VTy {
  ro : Option(ptr(Expr)) = GW_ROOT
  match ro { Some(r) => { gw_place_in(decls, src, a, r, GW_TS, GW_TN, x) }; None => { vty_unknown() } }
}
## Are `x` and `y` one node?
## unchecked-ok: the addresses are compared, never read through.
gw_same := fn(x : ptr(Expr), y : ptr(Expr)) -> bool { unchecked bitcast(usize, x) == unchecked bitcast(usize, y) }
gw_place_in := fn(decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena, e : ptr(Expr), ts : usize, tn : usize, x : ptr(Expr)) -> VTy {
  match deref(e) {
    Expr::StructLit(ns, nl, nf, fh) => {
      di := lower_layout::struct_decl_of(decls, src, ns, nl)
      if di < 0 { return vty_unknown() }
      sd : Decl = deref(lower_ctx::decl_get(decls, usize(di)))
      mut f := sd.fields_head
      mut g := fh
      loop {
        match f {
          Some(fq) => {
            fd := deref(ast::fld_p(fq))
            match g {
              Some(gq) => {
                ga := deref(arg_p(gq))
                t : VTy = gw_place_in(decls, src, a, ga.e, fd.ts, fd.tl, x)
                if vty_known(t) { return t }
                g = ga.next
              }
              None => { return vty_unknown() }
            }
            f = fd.next
          }
          None => { return vty_unknown() }
        }
      }
      vty_unknown()
    }
    Expr::ArrayLit(nel, eh) => {
      if tn == 0 { return vty_unknown() }
      es := lower_layout::arr_field_elem_span(src, ts, tn)
      gw_place_args(decls, src, a, eh, es.s, es.n, x)
    }
    Expr::EnumLit(es, el, vs, vl, np, ph) => {
      if np != 1 { return vty_unknown() }
      pt := lower_layout::variant_payload_type(decls, src, es, el, vs, vl, a)
      gw_place_args(decls, src, a, ph, pt.s, pt.n, x)
    }
    Expr::Num | Expr::Bin | Expr::Unchecked => {
      if tn == 0 or not gw_same(e, x) { return vty_unknown() }
      t : VTy = sema::sema_vty_name(src, ts, tn, decls)
      if vty_is_float(t) { t } else { vty_unknown() }
    }
    Expr::BoolLit | Expr::Var | Expr::If | Expr::Match | Expr::Call | Expr::Field | Expr::AddrOf | Expr::Deref | Expr::StrLit
      | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Lambda | Expr::FnRef | Expr::Bitcast
      | Expr::Loop => { vty_unknown() }
  }
}
gw_place_args := fn(decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena, ah : Option(ptr(mut Arg)), ts : usize, tn : usize, x : ptr(Expr)) -> VTy {
  if tn == 0 or not gw_may_hold_float(decls, src, ts, tn) { return vty_unknown() }
  mut g := ah
  loop {
    match g {
      Some(gq) => {
        ga := deref(arg_p(gq))
        t : VTy = gw_place_in(decls, src, a, ga.e, ts, tn, x)
        if vty_known(t) { return t }
        g = ga.next
      }
      None => { return vty_unknown() }
    }
  }
  vty_unknown()
}
## A long table of integers is not searched for each of its elements.
gw_may_hold_float := fn(decls : ptr(rt::Vec), src : ptr(u8), ts : usize, tn : usize) -> bool {
  t : VTy = sema::sema_vty_name(src, ts, tn, decls)
  vty_is_float(t) or not gw_kernel(t)
}
gw_here := fn(decls : ptr(rt::Vec), src : ptr(u8)) -> GwCx {
  GwCx(decls = decls, src = src, ms = GW_MS, ml = GW_ML, un = false, flt = GwFlt.FlValue, depth = 0)
}
## The word of the data cell of the scalar `e`, a part of the initializer `gword_enter` named. A float's cell
## holds an `f64`, for an `f32` too (`fglobal_cell`).
pub gword_part := fn(in out a : rt::Arena, decls : ptr(rt::Vec), src : ptr(u8), e : ptr(Expr)) -> Option(i64) {
  v := gw_eval(a, gw_here(decls, src), e, vty_unknown())?
  if vty_is_lit(v.t) {
    ft : VTy = gw_float_place(decls, src, a, e)
    if vty_is_float(ft) { f := gw_at(a, gw_here(decls, src), e, ft)?; return Option(i64).Some(gword_cell(f)) }
  }
  Option(i64).Some(gword_cell(v))
}
## The same for a twin's data emitter: the word of a part, and that of the scalar module value `d`; its own
## fold (`ex_value_init`) for an initializer without one, which `check` has refused where it matters.
pub gword_twin_part := fn(e : ptr(Expr), decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena) -> i64 {
  mut pa := a
  wo : Option(i64) = gword_part(pa, decls, src, e)
  match wo { Some(w) => { w }; None => { lower_layout::ex_value_init(e, decls, src) } }
}
pub gword_twin_cell := fn(d : Decl, decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena) -> i64 {
  mut pa := a
  vo : Option(GwVal) = gword_of(pa, decls, src, d)
  match vo { Some(v) => { gword_cell(v) }; None => { lower_layout::ex_value_init(d.value, decls, src) } }
}
pub gword_cell := fn(v : GwVal) -> i64 {
  if vty_is_float(v.t) and v.t.bytes == 4 { fglobal::fg_widen(v.w) } else { v.w }
}

## Is some scalar of `d`'s initializer one the data emitter cannot write (Memory §2.2)? Asked by `check` of
## a value with storage. A string, a function's name and the address of a module value
## are link-time words.
## A call with an aggregate or unknown result is not judged here: `mut M := std::sync::new(u64, 0)` is
## zeroed storage, and a read of its fields is refused where it stands.
pub gword_bad := fn(in out a : rt::Arena, decls : ptr(rt::Vec), src : ptr(u8), d : Decl) -> bool {
  if not gw_value_decl(d) { return false }
  if not ast::local_is_mut(src, d.name_start) and not lower_layout::ex_is_array_lit(d.value) { return false }
  v : Option(GwVal) = gword_of(a, decls, src, d)
  match v { Some(x) => { return false }; None => {} }
  ## A signed zero written as an integer, whose value `check` leaves to `fglobal`.
  g : FGlobal = fglobal_of(decls, src, d)
  mut b : Option(i64) = Option(i64).None
  if fglobal_is(g) { b = fglobal_cell(a, decls, src, d, g) }
  match b { Some(x) => { return false }; None => {} }
  gword_enter(src, d)
  lt := ast::local_type_span(src, d.name_start, d.name_len)
  if lt.n != 0 and gw_kernel(sema::sema_vty_name(src, lt.s, lt.n, decls)) { return gw_scalar_bad(decls, src, d.value) }
  gw_part_bad(a, decls, src, d.value)
}
gw_part_bad := fn(in out a : rt::Arena, decls : ptr(rt::Vec), src : ptr(u8), e : ptr(Expr)) -> bool {
  match deref(e) {
    Expr::StructLit(ns, nl, nf, fh) => { gw_args_bad(a, decls, src, fh) }
    Expr::ArrayLit(nel, eh) => { gw_args_bad(a, decls, src, eh) }
    Expr::EnumLit(es, el, vs, vl, np, ph) => { gw_args_bad(a, decls, src, ph) }
    Expr::Num | Expr::BoolLit | Expr::StrLit | Expr::FloatLit => { false }
    Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::Field | Expr::AddrOf | Expr::Deref
      | Expr::Index | Expr::Try | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda
      | Expr::FnRef | Expr::Bitcast | Expr::Loop => {
      v : Option(i64) = gword_part(a, decls, src, e)
      match v { Some(x) => { false }; None => { gw_scalar_bad(decls, src, e) } }
    }
  }
}
gw_args_bad := fn(in out a : rt::Arena, decls : ptr(rt::Vec), src : ptr(u8), ah : Option(ptr(mut Arg))) -> bool {
  mut g := ah
  loop {
    match g {
      Some(gq) => {
        ga := deref(arg_p(gq))
        if gw_part_bad(a, decls, src, ga.e) { return true }
        g = ga.next
      }
      None => { return false }
    }
  }
  false
}
## The module value whose address `e` is, `ptr(X)`: its declaration's index, or -1.
pub gword_addr_decl := fn(decls : ptr(rt::Vec), src : ptr(u8), e : ptr(Expr)) -> i64 {
  match deref(e) {
    Expr::AddrOf(p) => {
      cx : GwCx = gw_here(decls, src)
      match deref(p) {
        Expr::Var(s, n) => { gw_decl(cx, s, n) }
        Expr::Num | Expr::BoolLit | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit | Expr::Field
          | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try
          | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast
          | Expr::Loop => { -1 }
      }
    }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit
      | Expr::Field | Expr::EnumLit | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try
      | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast
      | Expr::Loop => { -1 }
  }
}
## Is the scalar initializer `e`, which has no word, neither a link-time address (a module value's, a
## function's) nor a call not judged here?
gw_scalar_bad := fn(decls : ptr(rt::Vec), src : ptr(u8), e : ptr(Expr)) -> bool {
  gword_addr_decl(decls, src, e) < 0 and gw_judged(decls, src, e)
}
## Is `e` a type? A type alias is parsed as a value: `V := [Node; 2]` is an array literal of a type's name.
gw_is_type := fn(decls : ptr(rt::Vec), src : ptr(u8), e : ptr(Expr)) -> bool {
  match deref(e) {
    Expr::Var(s, n) => {
      di := gw_decl(gw_here(decls, src), s, n)
      ## `mut k := u64(9)` is recorded as a possible alias of `u64`; a `mut` is a value.
      if di >= 0 and ast::local_is_mut(src, gw_decl_at(gw_here(decls, src), di).name_start) { return false }
      vty_known(sema::sema_vty_name(src, s, n, decls)) or lower_layout::type_name_known(decls, src, s, n)
    }
    Expr::AddrOf(p) => { gw_is_type(decls, src, p) }
    Expr::ArrayLit(nel, eh) => {
      xo : Option(ptr(Expr)) = gw_arg(eh, 0)
      match xo { Some(x) => { gw_is_type(decls, src, x) }; None => { false } }
    }
    ## A type constructor applied, `Box(u64)` or `ptr(Node)`; `u64(x)` is a conversion.
    Expr::Call(cs, cl, na, ah) => {
      t : VTy = sema::sema_vty_name(src, cs, cl, decls)
      if gw_kernel(t) and not vty_is_ptr(t) { return false }
      if not vty_is_ptr(t) { return lower_layout::type_name_known(decls, src, cs, cl) }
      po : Option(ptr(Expr)) = gw_arg(ah, 0)
      match po { Some(x) => { gw_is_type(decls, src, x) }; None => { false } }
    }
    Expr::Num | Expr::BoolLit | Expr::Bin | Expr::If | Expr::Match | Expr::StructLit | Expr::Field | Expr::EnumLit
      | Expr::Deref | Expr::StrLit | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField
      | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => { false }
  }
}
## Is an initializer without a word certainly wrong as zeros? Not a call whose result is no known scalar.
gw_judged := fn(decls : ptr(rt::Vec), src : ptr(u8), e : ptr(Expr)) -> bool {
  if gw_is_type(decls, src, e) { return false }
  match deref(e) {
    Expr::Call(cs, cl, na, ah) => {
      ## A conversion, or a name nothing declares.
      if gw_kernel(sema::sema_vty_name(src, cs, cl, decls)) and not sema::sema_names_fn(decls, src, cs, cl) { return true }
      if not lower_layout::name_declared(decls, src, cs, cl) { return true }
      gw_kernel(sema::sema_call_result_vty(e, decls, src))
    }
    Expr::Var(s, n) => { not sema::sema_names_fn(decls, src, s, n) }
    Expr::Lambda | Expr::FnRef => { false }
    Expr::Num | Expr::BoolLit | Expr::Bin | Expr::If | Expr::Match | Expr::StructLit | Expr::Field
      | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try
      | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Bitcast
      | Expr::Loop => { true }
  }
}

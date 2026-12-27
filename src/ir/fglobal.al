## selfhost::ir::fglobal — module values of a floating-point type.
##
## A module value's initializer is a constant (Declarations §3.1). For a float it is a literal, an integer
## literal the format holds exactly (Types §9.1), either negated, or a brand constructor over one (Types
## §4.4: a brand has its underlying type's representation). Its bits are computed here, once, from the
## source text (`fdec`): the builder writes them as an `fconst` where an immutable value is read, and
## x86_64's data emitter as the cell of a `mut` one. The cell is one word holding an `f64`, for an `f32` too:
## the legacy emitters read and write it so.
## (A child module of `ir`, like `fdec`.)

## The format of a module value: none (it is no float constant this module evaluates), or `f32` or `f64`.
pub FGlobal := enum { FgNone, FgSingle, FgDouble }
pub fglobal_is := fn(g : FGlobal) -> bool { match g { FgSingle | FgDouble => { true }; FgNone => { false } } }
pub fglobal_is_double := fn(g : FGlobal) -> bool { match g { FgDouble => { true }; FgSingle | FgNone => { false } } }

## The format of module value `d`: its annotation's, else its initializer's own type (a floating-point literal
## is an `f64`, Types §9.1; a brand constructor names its type). `FgNone` when the initializer is not one of
## the constants above.
pub fglobal_of := fn(decls : ptr(rt::Vec), src : ptr(u8), d : Decl) -> FGlobal {
  if d.is_fn or d.kind != lower_layout::DECL_KIND_VALUE or d.arity != 0 or d.name_len == 0 { return FGlobal.FgNone }
  if not expr_present(d.value) { return FGlobal.FgNone }
  if not fg_shape(decls, src, d.value) { return fg_vty(gword::gword_type(decls, src, d)) }
  ann := ast::local_type_span(src, d.name_start, d.name_len)
  if ann.n != 0 { return fg_named(decls, src, ann.s, ann.n) }
  fg_value_ty(decls, src, d.value)
}
fg_named := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize) -> FGlobal {
  fg_vty(sema::sema_vty_name(src, s, n, decls))
}
fg_vty := fn(t : VTy) -> FGlobal {
  c : VCls = t.cls
  match c {
    VcFloat => { if t.bytes == 8 { FGlobal.FgDouble } else { FGlobal.FgSingle } }
    VcAbsent | VcUnknown | VcLit | VcInt | VcBool | VcPtr | VcAgg => { FGlobal.FgNone }
  }
}
## The type an unannotated initializer has by itself.
fg_value_ty := fn(decls : ptr(rt::Vec), src : ptr(u8), e : ptr(Expr)) -> FGlobal {
  match deref(e) {
    Expr::FloatLit(s, n) => { FGlobal.FgDouble }
    Expr::Call(cs, cl, n, ah) => { fg_named(decls, src, cs, cl) }
    Expr::Unchecked(inner) => { fg_value_ty(decls, src, inner) }
    Expr::Bin(op, l, r) => { fg_value_ty(decls, src, r) }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::If | Expr::Match | Expr::StructLit | Expr::Field
      | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index
      | Expr::Try | Expr::Slice | Expr::CompField | Expr::Lambda | Expr::FnRef | Expr::Bitcast
      | Expr::Loop => { FGlobal.FgNone }
  }
}
## Is `e` one of the constants this module evaluates itself? `-x` is the parser's `0 - x` with a marked zero
## (#1154). An integer zero written with a `-` is not one: the specification leaves its sign open (spec#87).
fg_shape := fn(decls : ptr(rt::Vec), src : ptr(u8), e : ptr(Expr)) -> bool {
  match deref(e) {
    Expr::FloatLit(s, n) => { true }
    Expr::Num(v, s, n) => { v != 0 or n == 0 or bytes(str_at((src + s), 1))[0] != 45 }
    Expr::Bin(op, l, r) => { ast::neg_zero_is(l) and not fg_int_zero(r) and fg_shape(decls, src, r) }
    Expr::Unchecked(inner) => { fg_shape(decls, src, inner) }
    Expr::Call(cs, cl, n, ah) => {
      match lower_layout::brand_ctor_value(decls, src, e) { Some(v) => { fg_shape(decls, src, v) }; None => { false } }
    }
    Expr::BoolLit | Expr::Var | Expr::If | Expr::Match | Expr::StructLit | Expr::Field | Expr::EnumLit
      | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try | Expr::Slice
      | Expr::CompField | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => { false }
  }
}
fg_int_zero := fn(e : ptr(Expr)) -> bool {
  match deref(e) {
    Expr::Num(v, s, n) => { v == 0 }
    Expr::Unchecked(inner) => { fg_int_zero(inner) }
    Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit | Expr::Field
      | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index
      | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Lambda | Expr::FnRef
      | Expr::Bitcast | Expr::Loop => { false }
  }
}

## The bits of the constant `e` in its format. `None` when `e` is no such constant, or when the format does
## not hold it (a literal past the finite range, an inexact integer).
pub fglobal_bits := fn(in out a : rt::Arena, decls : ptr(rt::Vec), src : ptr(u8), e : ptr(Expr), double : bool) -> Option(i64) {
  if not fg_shape(decls, src, e) { return Option(i64).None }
  match deref(e) {
    Expr::FloatLit(s, n) => { fd_bits(a, str_at((src + s), n), double) }
    Expr::Num(v, s, n) => { fd_num_bits(a, v, str_at((src + s), n), double) }
    Expr::Unchecked(inner) => { fglobal_bits(a, decls, src, inner, double) }
    Expr::Bin(op, l, r) => {
      ro : Option(i64) = fglobal_bits(a, decls, src, r, double)
      match ro { Some(x) => { Option(i64).Some(fg_neg(x, double)) }; None => { Option(i64).None } }
    }
    Expr::Call(cs, cl, n, ah) => {
      match lower_layout::brand_ctor_value(decls, src, e) { Some(v) => { fglobal_bits(a, decls, src, v, double) }; None => { Option(i64).None } }
    }
    Expr::BoolLit | Expr::Var | Expr::If | Expr::Match | Expr::StructLit | Expr::Field | Expr::EnumLit
      | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try | Expr::Slice
      | Expr::CompField | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => { Option(i64).None }
  }
}
## The same for module value `d`, a computed one (`f64(3)`, `1.5 * 2.0`, `gword`) included.
pub fglobal_decl_bits := fn(in out a : rt::Arena, decls : ptr(rt::Vec), src : ptr(u8), d : Decl, double : bool) -> Option(i64) {
  if fg_shape(decls, src, d.value) { return fglobal_bits(a, decls, src, d.value, double) }
  v := gword::gword_of(a, decls, src, d)?
  if not vty_is_float(v.t) or (v.t.bytes == 8) != double { return Option(i64).None }
  Option(i64).Some(v.w)
}
## The sign bit flipped.
pub fg_neg := fn(x : i64, double : bool) -> i64 {
  if not double { return x ^ 2147483648 }
  ## unchecked-ok: the top bit of the word, which no signed literal spells.
  top : i64 = unchecked bitcast(i64, shl(u64(1), u64(63)))
  x ^ top
}

## The word of the data cell of the float module value `d`: its value as an `f64`, rounded to `f32` first when
## that is its format.
pub fglobal_cell := fn(in out a : rt::Arena, decls : ptr(rt::Vec), src : ptr(u8), d : Decl, g : FGlobal) -> Option(i64) {
  double := fglobal_is_double(g)
  bo : Option(i64) = fglobal_decl_bits(a, decls, src, d, double)
  if double { return bo }
  match bo { Some(x) => { Option(i64).Some(fg_widen(x)) }; None => { Option(i64).None } }
}
## The `f64` bits of the finite `f32` whose bits are `x`: exact, a subnormal included.
pub fg_widen := fn(x : i64) -> i64 {
  mut frac := x & 8388607
  mut e := (x / 8388608) & 255
  mut r : i64 = 0
  if e != 0 or frac != 0 {
    if e == 0 {
      e = 1
      while frac < 8388608 { frac = frac * 2; e = e - 1 }
      frac = frac - 8388608
    }
    r = (e + 896) * 4503599627370496 + frac * 536870912
  }
  if x & 2147483648 != 0 { r = fg_neg(r, true) }
  r
}

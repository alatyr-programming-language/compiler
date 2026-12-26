## selfhost::ir::f32cell — which types put an `f32` in memory, and which signatures carry one across a call.
##
## The IR keeps an `f32` in memory as the single it is: four bytes, stride 4 in an array (Types §6.4). The
## legacy emitters keep one there as the `f64` of its value, eight bytes. So a place holding an `f32` never
## crosses between an IR-built and a legacy-emitted function: `sig_f32_cell` answers for a signature, and
## x86_64's selector treats such a function as one with a narrow-element view (#1622). An `f32` passed or
## returned by value is a register value, not a place.
##
## The test errs towards yes: a type mentions an `f32` when its text names `f32` or a declaration that
## does, through any number of declarations. What a declaration names is read from its parsed form (its
## fields, payloads, alias or initializer), never from the lines it is written on: a declaration may break
## its line anywhere. A yes too many costs a second copy of a function or a legacy one, never a wrong value.
## (A child module of `ir`, like `fglobal`.)
(Arg, Decl, Expr, FieldDecl) := ast

## The declarations that mention an `f32`, as indices; `None` until `f32_cells_plan` ran.
mut FC_SET : Option(ptr(mut WBuf)) = Option(ptr(mut WBuf)).None
mut FC_DECLS : Option(ptr(rt::Vec)) = Option(ptr(rt::Vec)).None

## Find those declarations, once per program, before any function is selected.
pub f32_cells_plan := fn(decls : ptr(rt::Vec), src : ptr(u8), in out a : rt::Arena) {
  n := rt::vec_len(deref(decls))
  w := wb_new(a, n + 1)
  FC_SET = Option(ptr(mut WBuf)).Some(w)
  FC_DECLS = Option(ptr(rt::Vec)).Some(decls)
  mut more := true
  while more {
    more = false
    mut i : usize = 0
    while i < n {
      d : Decl = deref(lower_ctx::decl_get(decls, i))
      if not d.is_fn and d.name_len != 0 and not fc_in(w, i) {
        if f32_in_decl(decls, src, d) {
          k := wb_push(w, a, i)
          more = true
        }
      }
      i = i + 1
    }
  }
}
fc_in := fn(w : ptr(mut WBuf), i : usize) -> bool {
  mut k : usize = 0
  while k < wb_len(w) {
    if wb_get(w, k) == i { return true }
    k = k + 1
  }
  false
}
fc_byte := fn(src : ptr(u8), p : usize) -> u8 { bytes(str_at((src + p), 1))[0] }
## Past the comment that starts at `p`: the newline that ends it, or the end of the source.
fc_eol := fn(src : ptr(u8), p0 : usize) -> usize {
  end := ast::src_extent()
  mut p := p0
  while p < end and fc_byte(src, p) != 10 { p = p + 1 }
  p
}
fc_word := fn(c : u8) -> bool {
  (c >= 97 and c <= 122) or (c >= 65 and c <= 90) or (c >= 48 and c <= 57) or c == 95
}
## Does the text `[s, end)` name `f32` or a declaration of the set?
fc_mentions := fn(src : ptr(u8), s : usize, end : usize) -> bool {
  mut p := s
  while p < end {
    c := fc_byte(src, p)
    if c == 35 { p = fc_eol(src, p) }
    else if fc_word(c) {
      q := p
      while p < end and fc_word(fc_byte(src, p)) { p = p + 1 }
      if fc_named(src, q, p - q) { return true }
    }
    else { p = p + 1 }
  }
  false
}
fc_named := fn(src : ptr(u8), s : usize, n : usize) -> bool {
  if n == 3 and str_at((src + s), 3) == "f32" { return true }
  match FC_SET {
    Some(w) => {
      match FC_DECLS {
        Some(decls) => { fc_named_in(w, decls, src, s, n) }
        None => { false }
      }
    }
    None => { false }
  }
}
fc_named_in := fn(w : ptr(mut WBuf), decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize) -> bool {
  mut k : usize = 0
  while k < wb_len(w) {
    d : Decl = deref(lower_ctx::decl_get(decls, wb_get(w, k)))
    if d.name_len == n {
      if lower_ctx::streq(src, d.name_start, n, s, n) { return true }
    }
    k = k + 1
  }
  false
}
## The end of the type spelled from `[s, s+n)`. A span may keep only the head of `Option(f32)` or
## `ptr(f32)`, or stop where a line does, so the bracket group and the `::` path that follow belong to it,
## whatever blanks, line breaks and comments stand between.
fc_type_end := fn(src : ptr(u8), s : usize, n : usize) -> usize {
  end := ast::src_extent()
  mut e := s + n
  mut more := true
  while more {
    more = false
    p := ast::ast_skip_trivia(src, end, e)
    if p < end {
      c := fc_byte(src, p)
      if c == 40 { return fc_group_end(src, end, p) }
      if c == 58 and p + 1 < end and fc_byte(src, p + 1) == 58 { e = p + 2; more = true }
      else if fc_word(c) and fc_path_open(src, s, e) {
        e = p
        while e < end and fc_word(fc_byte(src, e)) { e = e + 1 }
        more = true
      }
    }
  }
  e
}
## Does `[s, e)` end with the `::` of a path whose next segment follows?
fc_path_open := fn(src : ptr(u8), s : usize, e : usize) -> bool {
  e >= s + 2 and fc_byte(src, e - 1) == 58 and fc_byte(src, e - 2) == 58
}
## Past the `)` that closes the `(` at `p0`.
fc_group_end := fn(src : ptr(u8), end : usize, p0 : usize) -> usize {
  mut p := p0
  mut depth : usize = 0
  while p < end {
    c := fc_byte(src, p)
    if c == 35 { p = fc_eol(src, p) } else {
      p = p + 1
      if c == 40 { depth = depth + 1 }
      if c == 41 {
        depth = depth - 1
        if depth == 0 { return p }
      }
    }
  }
  end
}
## Does the type spelled `[s, s+n)` mention an `f32`?
pub f32_in_type := fn(src : ptr(u8), s : usize, n : usize) -> bool {
  n != 0 and fc_mentions(src, s, fc_type_end(src, s, n))
}
## Does declaration `d` mention an `f32`: a field or a payload of a struct, an enum or a union; the type a
## brand, a contract or an alias stands for; the annotation or the initializer of a module value?
pub f32_in_decl := fn(decls : ptr(rt::Vec), src : ptr(u8), d : Decl) -> bool {
  if d.is_fn { return false }
  if fc_members(src, d.fields_head) { return true }
  if f32_in_type(src, d.ret_ts, d.ret_tl) or f32_in_type(src, d.alias_ts, d.alias_tl) { return true }
  if d.kind != lower_layout::DECL_KIND_VALUE { return false }
  an := ast::local_type_span(src, d.name_start, d.name_len)
  if f32_in_type(src, an.s, an.n) { return true }
  expr_present(d.value) and fc_value(decls, src, d.value)
}
## A field keeps the whole span of its type; a variant keeps the head of its first payload only, so its
## payloads are the bracket group after its name.
fc_members := fn(src : ptr(u8), h : Option(ptr(mut FieldDecl))) -> bool {
  mut f := h
  loop {
    match f {
      Some(fq) => {
        fd := deref(ast::fld_p(fq))
        if f32_in_type(src, fd.ts, fd.tl) { return true }
        if fd.arity > 0 {
          if ast::span_is_synthetic(fd.ns) { return true }
          if fc_mentions(src, fd.ns + fd.nl, fc_type_end(src, fd.ns, fd.nl)) { return true }
        }
        f = fd.next
      }
      None => { break }
    }
  }
  false
}
## Does the value or type written as the expression `e` mention an `f32`? A construct no module value has a
## cell for answers yes; a function value holds a code address.
fc_value := fn(decls : ptr(rt::Vec), src : ptr(u8), e : ptr(Expr)) -> bool {
  match deref(e) {
    Expr::Num | Expr::BoolLit | Expr::StrLit | Expr::FloatLit | Expr::Lambda | Expr::FnRef => { false }
    Expr::Var(s, n) => { fc_named(src, s, n) }
    Expr::Bin(op, l, r) => { fc_value(decls, src, l) or fc_value(decls, src, r) }
    Expr::If(c, t, x) => { fc_value(decls, src, t) or fc_value(decls, src, x) }
    Expr::Call(cs, cl, n, ah) => {
      fc_mentions(src, cs, cs + cl) or fc_returns(decls, src, cs, cl) or fc_values(decls, src, ah)
    }
    Expr::StructLit(ss, sl, n, fh) => { fc_mentions(src, ss, ss + sl) or fc_values(decls, src, fh) }
    Expr::EnumLit(es, el, vs, vl, n, ph) => { fc_mentions(src, es, es + el) or fc_values(decls, src, ph) }
    Expr::ArrayLit(n, eh) => { fc_values(decls, src, eh) }
    Expr::Field(b, fs, fl) => { fc_value(decls, src, b) }
    Expr::AddrOf(p) => { fc_value(decls, src, p) }
    Expr::Deref(p) => { fc_value(decls, src, p) }
    Expr::Index(b, i) => { fc_value(decls, src, b) }
    Expr::Slice(b, lo, hi) => { fc_value(decls, src, b) }
    Expr::Unchecked(inner) => { fc_value(decls, src, inner) }
    Expr::Bitcast(inner, ts, tl) => { f32_in_type(src, ts, tl) or fc_value(decls, src, inner) }
    Expr::Match | Expr::Try | Expr::CompField | Expr::Loop => { true }
  }
}
fc_values := fn(decls : ptr(rt::Vec), src : ptr(u8), h : Option(ptr(mut Arg))) -> bool {
  mut g := h
  loop {
    match g {
      Some(gq) => {
        ga := deref(ast::arg_p(gq))
        if fc_value(decls, src, ga.e) { return true }
        g = ga.next
      }
      None => { break }
    }
  }
  false
}
## Does a function of the name `[s, s+n)` spells last return a type that mentions an `f32`?
fc_returns := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize) -> bool {
  t := lower_layout::name_tail(src, s, n)
  cnt := rt::vec_len(deref(decls))
  mut i : usize = 0
  while i < cnt {
    d : Decl = deref(lower_ctx::decl_get(decls, i))
    if d.is_fn and d.name_len == t.n and d.ret_tl != 0 {
      if lower_ctx::streq(src, d.name_start, t.n, t.s, t.n) and f32_in_type(src, d.ret_ts, d.ret_tl) { return true }
    }
    i = i + 1
  }
  false
}
## Is `[s, s+n)` a floating-point type, by any spelling?
pub type_is_float := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize) -> bool {
  t : VTy = sema::sema_vty_name(src, s, n, decls)
  c : VCls = t.cls
  match c {
    VcFloat => { true }
    VcAbsent | VcUnknown | VcLit | VcInt | VcBool | VcPtr | VcAgg => { false }
  }
}
## Does a value of the type spelled `[s, s+n)`, passed or returned by value, bring an `f32` place with it?
## A function value brings none: every call through one is emitted by the legacy side.
fc_value_cell := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize) -> bool {
  if not f32_in_type(src, s, n) { return false }
  if n >= 2 and str_at((src + s), 2) == "fn" and (n == 2 or not fc_word(fc_byte(src, s + 2))) { return false }
  not type_is_float(decls, src, s, n)
}
## Whether the signature of `d` carries a place that holds an `f32`: an `out` / `in out` one, or an array,
## a pointer, a view or an aggregate.
pub sig_f32_cell := fn(decls : ptr(rt::Vec), src : ptr(u8), d : Decl) -> bool {
  if fc_value_cell(decls, src, d.ret_ts, d.ret_tl) { return true }
  mut pp := d.params_head
  loop {
    match pp {
      Some(pq) => {
        pm := deref(ast::param_p(pq))
        if pm.pmode == 0 {
          if fc_value_cell(decls, src, pm.ts, pm.tl) { return true }
        } else {
          if f32_in_type(src, pm.ts, pm.tl) { return true }
        }
        pp = pm.next
      }
      None => { break }
    }
  }
  false
}
## The same question for the instance of generic `d` at the type arguments `t`. An instance at an argument
## that mentions an `f32` passes only when that argument is a float itself and every parameter and the
## result is a scalar by value: a container's memory may hold the `f32` whatever its type spells.
pub inst_f32_cell := fn(decls : ptr(rt::Vec), src : ptr(u8), d : Decl, t : IrTArgs) -> bool {
  if sig_f32_cell(decls, src, d) { return true }
  c1 := fc_targ(decls, src, t.ts, t.tl)
  c2 := fc_targ(decls, src, t.ts2, t.tl2)
  c3 := fc_targ(decls, src, t.ts3, t.tl3)
  if fc_targ_is_agg(c1) or fc_targ_is_agg(c2) or fc_targ_is_agg(c3) { return true }
  if fc_targ_is_free(c1) and fc_targ_is_free(c2) and fc_targ_is_free(c3) { return false }
  if d.ret_tl != 0 and not fc_plain(decls, src, d, d.ret_ts, d.ret_tl) { return true }
  mut pp := d.params_head
  loop {
    match pp {
      Some(pq) => {
        pm := deref(ast::param_p(pq))
        if pm.pmode != 0 or not fc_plain(decls, src, d, pm.ts, pm.tl) { return true }
        pp = pm.next
      }
      None => { break }
    }
  }
  false
}
## A type argument: no `f32` in it, an `f32` itself, or a type that holds one.
FcTArg := enum { TaFree, TaFloat, TaAgg }
fc_targ_is_agg := fn(k : FcTArg) -> bool { match k { TaAgg => { true }; TaFree | TaFloat => { false } } }
fc_targ_is_free := fn(k : FcTArg) -> bool { match k { TaFree => { true }; TaAgg | TaFloat => { false } } }
fc_targ := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize) -> FcTArg {
  if not f32_in_type(src, s, n) { return FcTArg.TaFree }
  if type_is_float(decls, src, s, n) { return FcTArg.TaFloat }
  FcTArg.TaAgg
}
## Is `[s, s+n)`, in the signature of generic `d`, `type`, one of its type parameters, or a scalar?
fc_plain := fn(decls : ptr(rt::Vec), src : ptr(u8), d : Decl, s : usize, n : usize) -> bool {
  if fc_type_end(src, s, n) != s + n { return false }
  if n == 4 and str_at((src + s), 4) == "type" { return true }
  mut pp := d.params_head
  loop {
    match pp {
      Some(pq) => {
        pm := deref(ast::param_p(pq))
        if pm.nl == n and pm.tl == 4 {
          tw := str_at((src + pm.ts), 4)
          if tw == "type" { if lower_ctx::streq(src, pm.ns, n, s, n) { return true } }
        }
        pp = pm.next
      }
      None => { break }
    }
  }
  t : VTy = sema::sema_vty_name(src, s, n, decls)
  c : VCls = t.cls
  match c {
    VcInt | VcBool | VcFloat => { true }
    VcAbsent | VcUnknown | VcLit | VcPtr | VcAgg => { false }
  }
}

## selfhost::ir::build::fnval — function values and calls through them (epic #1992).
##
## A non-capturing function value is one code address (Memory §6.1; Functions §1.5): a `ptr` word here.
## `fn_addr @f` makes one of a named function or a lifted lambda, and `call_ind` calls through one under the
## convention a direct call uses (docs/ir.md §3.7), so either side may be a legacy function.
##
## The parser keeps only the `fn` keyword of a function type, so the signature is read from the source at that
## keyword. A function's own text has the same shape (`fn(x : T) -> R`), which lets one reader serve a
## declared type and a named function. What it does not read with certainty (a comment, a default, a parameter
## taken by place) refuses the function: it stays legacy.
##
## Outside this module: a value that captures (a lifted lambda with more parameters than it was written
## with), floats, results past the seven register words, narrow views, fixed arrays and memory that holds an
## `f32`, whose convention holds only between IR-built functions (`ir::sig_has_narrow_view`,
## `ir::ap_plan_begin`, `ir::f32cell`).
(Decl, Expr, Arg, Param) := ast
streq := lower_ctx::streq
arg_p := ast::arg_p

## A function value: the code address, and where in the source its signature's `fn` keyword is.
pub IbFnV := struct { v : VRegId, pos : usize }

fv_byte := fn(src : ptr(u8), p : usize) -> str { str_at((src + p), 1) }
fv_blank := fn(c : str) -> bool { c == " " or c == "\n" or c == "\t" or c == "\r" }
fv_word := fn(c : str) -> bool { lower::fnval::ecallee_ident_char(c) }
fv_skip := fn(src : ptr(u8), p0 : usize, lim : usize) -> usize {
  mut p := p0
  while p < lim and fv_blank(fv_byte(src, p)) { p = p + 1 }
  p
}
## The `(` of the signature whose `fn` keyword is at `p`; 0 when there is none.
fv_open := fn(src : ptr(u8), p : usize) -> usize {
  end := ast::src_extent()
  if p + 3 > end or str_at((src + p), 2) != "fn" { return 0 }
  q := fv_skip(src, p + 2, end)
  if q >= end or fv_byte(src, q) != "(" { return 0 }
  q
}
## Whether the type spelled at `[s, s+n)` is a function type.
pub ib_spells_fn := fn(src : ptr(u8), s : usize, n : usize) -> bool {
  if n < 2 or s == 0 or str_at((src + s), 2) != "fn" { return false }
  fv_open(src, s) != 0
}
## The end of the item that starts at `p0`: the first `,` or `)` outside every bracket opened since. 0 when
## the text holds what this reader does not follow (a comment, a string, a default value).
fv_item_end := fn(src : ptr(u8), p0 : usize) -> usize {
  end := ast::src_extent()
  mut p := p0
  mut depth : usize = 0
  while p < end {
    c := fv_byte(src, p)
    if c == "#" or c == "\"" or c == "=" or c == "{" or c == "@" { return 0 }
    if depth == 0 and (c == "," or c == ")") { return p }
    if c == "(" or c == "[" { depth = depth + 1 }
    if c == ")" or c == "]" {
      if depth == 0 { return 0 }
      depth = depth - 1
    }
    p = p + 1
  }
  0
}
## `[s, e)` without the blanks around it.
fv_trim := fn(src : ptr(u8), s0 : usize, e0 : usize) -> IbSpan {
  mut e := e0
  s := fv_skip(src, s0, e)
  while e > s and fv_blank(fv_byte(src, e - 1)) { e = e - 1 }
  IbSpan(s = s, n = e - s)
}
## The word at the start of `[s, s+n)`: a name, a direction, or the head of a type.
fv_head := fn(src : ptr(u8), w : IbSpan) -> usize {
  mut k : usize = 0
  while k < w.n and fv_word(fv_byte(src, w.s + k)) { k = k + 1 }
  k
}
## The type of one written parameter: `T`, `in T`, `name : T` or `in name : T`. `n == 0`: another
## direction, or nothing this reader follows.
fv_param_ty := fn(src : ptr(u8), w0 : IbSpan) -> IbSpan {
  no := IbSpan(s = 0, n = 0)
  mut w := w0
  mut h := fv_head(src, w)
  if h == 0 { return no }
  hw := str_at((src + w.s), h)
  if hw == "out" or hw == "mut" or hw == "comptime" { return no }
  if hw == "in" {
    w = fv_trim(src, w.s + h, w.s + w.n)
    h = fv_head(src, w)
    if h == 0 or str_at((src + w.s), h) == "out" { return no }
  }
  q := fv_skip(src, w.s + h, w.s + w.n)
  if q < w.s + w.n and fv_byte(src, q) == ":" and (q + 1 >= w.s + w.n or fv_byte(src, q + 1) != ":") {
    w = fv_trim(src, q + 1, w.s + w.n)
    if fv_head(src, w) == 0 { return no }
  }
  ## What is left is one type: a name, qualified or applied. A blank outside its brackets is no type.
  mut p := w.s
  mut depth : usize = 0
  while p < w.s + w.n {
    c := fv_byte(src, p)
    if c == "(" { depth = depth + 1 }
    if c == ")" and depth > 0 { depth = depth - 1 }
    if c == "[" or c == "." { return no }
    if depth == 0 and fv_blank(c) { return no }
    p = p + 1
  }
  w
}
## The number of parameters of the signature at `pos`, or `None` when it is not read with certainty.
fv_count := fn(src : ptr(u8), pos : usize) -> Option(usize) {
  o := fv_open(src, pos)
  if o == 0 { return Option(usize).None }
  end := ast::src_extent()
  mut p := fv_skip(src, o + 1, end)
  if p < end and fv_byte(src, p) == ")" { return Option(usize).Some(0) }
  mut k : usize = 0
  loop {
    e := fv_item_end(src, p)
    if e == 0 { return Option(usize).None }
    k = k + 1
    if fv_byte(src, e) == ")" { break }
    p = fv_skip(src, e + 1, end)
    if p < end and fv_byte(src, p) == ")" { break }
  }
  Option(usize).Some(k)
}
## The type of parameter `i` of the signature at `pos`; `n == 0` when it is not one read here.
fv_param := fn(src : ptr(u8), pos : usize, i : usize) -> IbSpan {
  o := fv_open(src, pos)
  mut p := o + 1
  mut k : usize = 0
  while k < i {
    e := fv_item_end(src, p)
    if e == 0 { return IbSpan(s = 0, n = 0) }
    p = e + 1
    k = k + 1
  }
  pe := fv_item_end(src, p)
  if pe == 0 { return IbSpan(s = 0, n = 0) }
  fv_param_ty(src, fv_trim(src, p, pe))
}
## The result type of the signature at `pos`: `n == 0` when it has none; `None` when it is not read here.
fv_result := fn(src : ptr(u8), pos : usize) -> Option(IbSpan) {
  o := fv_open(src, pos)
  end := ast::src_extent()
  mut p := o + 1
  mut depth : usize = 1
  while p < end and depth > 0 {
    c := fv_byte(src, p)
    if c == "#" or c == "\"" { return Option(IbSpan).None }
    if c == "(" { depth = depth + 1 }
    if c == ")" { depth = depth - 1 }
    p = p + 1
  }
  p = fv_skip(src, p, end)
  if p + 2 > end or str_at((src + p), 2) != "->" { return Option(IbSpan).Some(IbSpan(s = 0, n = 0)) }
  p = fv_skip(src, p + 2, end)
  mut e := p
  while e < end and (fv_word(fv_byte(src, e)) or fv_byte(src, e) == ":") { e = e + 1 }
  if e == p { return Option(IbSpan).None }
  hd := str_at((src + p), e - p)
  if hd == "fn" or hd == "dyn" or hd == "in" or hd == "out" { return Option(IbSpan).None }
  ## A `:` that is no part of a `::` ends the name (`-> R:`, a named result).
  if fv_byte(src, e - 1) == ":" { return Option(IbSpan).None }
  full : IbSpan = ib_type_span_full(src, p, e - p)
  Option(IbSpan).Some(full)
}

## #1994: the type `w` of the signature at `pos`, as the body being built reads it. In an instance a
## signature written as a type (`less : fn(a : K, b : K) -> bool`) spells the generic's type parameters, and
## each stands for the instance's argument (`ib_sp`). A function's own text (`f := fn(…)`, after a `=`) spells
## types of its own scope: it is read as written, and refused when it uses a type parameter's name. `None`:
## the type is not read here.
fv_ty := fn(bp : ptr(mut IbB), in out a : rt::Arena, pos : usize, w : IbSpan) -> Option(IbSpan) {
  if w.n == 0 { return Option(IbSpan).Some(w) }
  ro : Option(IbSpan) = ib_sp(bp, a, w.s, w.n)
  match ro {
    Some(r) => {
      if (r.s != w.s or r.n != w.n) and fv_own_text(ib_b_src(bp), pos) { return Option(IbSpan).None }
      ro
    }
    None => { Option(IbSpan).None }
  }
}
## Whether the signature at `pos` is a function's own text, the value of a `=`, not a type.
fv_own_text := fn(src : ptr(u8), pos : usize) -> bool {
  mut p := pos
  while p > 0 and fv_blank(fv_byte(src, p - 1)) { p = p - 1 }
  p > 0 and fv_byte(src, p - 1) == "="
}

## The `fn` keyword of the signature the named function `d` is written with, or 0.
fv_decl_pos := fn(src : ptr(u8), d : Decl) -> usize {
  end := ast::src_extent()
  p := fv_skip(src, d.name_start + d.name_len, end)
  if p + 2 > end or str_at((src + p), 2) != ":=" { return 0 }
  q := fv_skip(src, p + 2, end)
  if fv_open(src, q) == 0 { return 0 }
  q
}
## Whether the address of function `d` is its one body under the convention `call_ind` uses, its signature
## read at `pos` with every parameter `d` has.
fv_decl_ok := fn(bp : ptr(mut IbB), d : Decl, pos : usize) -> bool {
  src := ib_b_src(bp)
  if pos == 0 or not d.is_fn or d.is_generic or d.kind != lower_layout::DECL_KIND_FN { return false }
  if d.name_len != 0 and lower::extern_symbol(src, d.name_start, d.name_len).n != 0 { return false }
  if ir::sig_has_fixed_array(d) or ir::sig_has_narrow_view(ib_b_decls(bp), src, d) { return false }
  if ir::f32cell::sig_f32_cell(ib_b_decls(bp), src, d) { return false }
  ## an array result crosses only between functions built here, and a call through a value shows no callee (`lower::isel::SX_AR`)
  if lower::fixed_array_return_span(src, d.ret_ts, d.ret_tl).n != 0 { return false }
  no : Option(usize) = fv_count(src, pos)
  match no { Some(n) => { n == d.arity }; None => { false } }
}
## `fn_addr @f` of declaration `di`.
fv_addr := fn(bp : ptr(mut IbB), in out a : rt::Arena, di : usize, d : Decl) -> VRegId {
  k := IbKS(ty = Kty.KPtr, sg = Sgn.SgNone)
  r := ib_fresh(bp, a, k)
  dnm := str_at((ib_b_src(bp) + d.name_start), d.name_len)
  sym := prog_sym(ib_b_p(bp), a, di, dnm.ptr, dnm.len)
  sop := o_sym(sym)
  mut ai := inst0(Op.OpFnAddr)
  set_a(ai, sop)
  set_dst(ai, r)
  i := emit(ib_b_f(bp), a, ai)
  r
}
## A function lifted from the lambda written at `fnpos` (its declaration has no name of its own).
fv_lambda := fn(bp : ptr(mut IbB), fnpos : usize) -> Option(u64) {
  decls := ib_b_decls(bp)
  cnt := rt::vec_len(deref(decls))
  mut i : usize = 0
  while i < cnt {
    d : Decl = deref(ib_decl_ptr(decls, i))
    if d.name_len == 0 and d.name_start == fnpos and d.is_fn { return Option(u64).Some(u64(i)) }
    i = i + 1
  }
  Option(u64).None
}
## The local, parameter or payload a call or a value `[s, s+n)` names, when it holds a function value.
fv_local := fn(bp : ptr(mut IbB), s : usize, n : usize) -> Option(IbFnV) {
  src := ib_b_src(bp)
  found : IbBind = ib_lookup(bp, s, n)
  match found {
    BdVal(r, ts, tn) => { if ib_spells_fn(src, ts, tn) { return Option(IbFnV).Some(IbFnV(v = r, pos = ts)) } }
    BdNone | BdAgg | BdMem | BdMemRef | BdArr | BdArrI | BdArrRef | BdRef | BdView | BdStr => {}
  }
  Option(IbFnV).None
}
fv_is_local := fn(bp : ptr(mut IbB), s : usize, n : usize) -> bool {
  found : IbBind = ib_lookup(bp, s, n)
  match found {
    BdNone => { false }
    BdVal | BdAgg | BdMem | BdMemRef | BdArr | BdArrI | BdArrRef | BdRef | BdView | BdStr => { true }
  }
}
## The element type of the fixed array the name `b` is bound to; `n == 0` for anything else.
fv_elem_span := fn(bp : ptr(mut IbB), b : ptr(Expr)) -> IbSpan {
  s := lower_layout::ex_var_ns(b)
  n := lower_layout::ex_var_nl(b)
  if n == 0 or ib_names_global(bp, s, n) { return IbSpan(s = 0, n = 0) }
  bd : IbBind = ib_lookup(bp, s, n)
  match bd {
    BdArrRef(qv, qn, qes, qel) => { return IbSpan(s = qes, n = qel) }
    BdNone | BdVal | BdAgg | BdMem | BdMemRef | BdArr | BdArrI | BdRef | BdView | BdStr => {}
  }
  so : Option(IbSpan) = ib_arr_elem_span(bp, b)
  match so { Some(sp) => { sp }; None => { IbSpan(s = 0, n = 0) } }
}
## `fs[i]` of a fixed array of function values: the element's word, its index checked (Types §6.4). `None`
## with nothing emitted when `fs` is no such array.
fv_element := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), b : ptr(Expr), ix : ptr(Expr)) -> Option(IbFnV) {
  es : IbSpan = fv_elem_span(bp, b)
  if es.n == 0 or not ib_spells_fn(ib_b_src(bp), es.s, es.n) { return Option(IbFnV).None }
  apo : Option(IbArrAt) = ib_arr_place(bp, a, b)
  match apo {
    Some(ap) => {
      x : IbIx = ib_arr_index(bp, a, ap, ix)
      eo : Option(IbElem) = ib_arr_elem(bp, a, e, ap, x)
      match eo {
        Some(el) => {
          eb := ib_elem_base(el)
          lv := ib_load_at(bp, a, eb, IbFld(off = el.off, ty = ap.ty, sg = ap.sg, be = false))
          return Option(IbFnV).Some(IbFnV(v = lv, pos = es.s))
        }
        None => {}
      }
    }
    None => {}
  }
  Option(IbFnV).None
}
## `e` as a function value, or `None` with nothing emitted when it is none built here: a name that holds one
## (the nearest binding first, Declarations §6.1), a function's name, or a lambda that captures nothing.
pub ib_fn_value := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr)) -> Option(IbFnV) {
  src := ib_b_src(bp)
  mut di : usize = 0
  mut pos : usize = 0
  match deref(e) {
    Expr::Var(s, n) => {
      if fv_is_local(bp, s, n) { lo : Option(IbFnV) = fv_local(bp, s, n); return lo }
      ce : IbCallee = ib_callee(bp, a, s, n)
      match ce { CeFn(x) => { di = usize(x) }; CeGen(g) => { return Option(IbFnV).None }; CeNo(c) => { return Option(IbFnV).None } }
      dn : Decl = deref(ib_decl_ptr(ib_b_decls(bp), di))
      if dn.name_len == 0 or not ib_sig_resolves_here(bp, dn) { return Option(IbFnV).None }
      pos = fv_decl_pos(src, dn)
    }
    Expr::FnRef(fnpos, ms, ml) => {
      lo2 : Option(u64) = fv_lambda(bp, fnpos)
      match lo2 { Some(x) => { di = usize(x) }; None => { return Option(IbFnV).None } }
      pos = fnpos
    }
    Expr::Index(b, ix) => { xo : Option(IbFnV) = fv_element(bp, a, e, b, ix); return xo }
    Expr::Num | Expr::BoolLit | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit
      | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit
      | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda
      | Expr::Bitcast | Expr::Loop => { return Option(IbFnV).None }
  }
  d : Decl = deref(ib_decl_ptr(ib_b_decls(bp), di))
  if not fv_decl_ok(bp, d, pos) { return Option(IbFnV).None }
  v := fv_addr(bp, a, di, d)
  Option(IbFnV).Some(IbFnV(v = v, pos = pos))
}
## `name := v` / `name : fn(…) -> R = v` of a function value: false when it is no such declaration. The name
## keeps the signature it is declared with, else its initializer's.
pub ib_bs_fn_decl := fn(bp : ptr(mut IbB), in out a : rt::Arena, h : ptr(mut Stmt), ns : usize, nl : usize, v : ptr(Expr)) -> bool {
  src := ib_b_src(bp)
  lts := ast::local_type_span(src, ns, nl)
  ann := ib_spells_fn(src, lts.s, lts.n)
  if lts.n != 0 and not ann { return false }
  if ib_is_taken(bp, ns, nl) or ib_is_place_taken(bp, ns, nl) { return false }
  ## `asm := x86_64::asm` binds the instruction; a function of that name elsewhere is not it.
  if raw::raw_inst_value(bp, v) { ib_refuse_call(bp, v, NyWhy.NwOutside, Construct.ECallBuiltin); return true }
  fo : Option(IbFnV) = ib_fn_value(bp, a, v)
  match fo {
    Some(x) => {
      nv := ib_fresh(bp, a, IbKS(ty = Kty.KPtr, sg = Sgn.SgNone))
      ib_mov(bp, a, nv, x.v)
      mut pos := x.pos
      if ann { pos = lts.s }
      ib_bind_typed(bp, a, ns, nl, nv, pos, 2)
      true
    }
    None => { false }
  }
}
## The function value a call `[cs, cs+cl)(…)` goes through, when the name is one's: not a method's name, not
## the borrowed name of an expression callee (`fs[i](x)`, `ast::ecallee_is`).
pub ib_fn_callee := fn(bp : ptr(mut IbB), cs : usize, cl : usize) -> Option(IbFnV) {
  src := ib_b_src(bp)
  if cl == 0 or ast::ecallee_is(cs) { return Option(IbFnV).None }
  if cs != 0 and str_at((src + cs - 1), 1) == "." { return Option(IbFnV).None }
  r : Option(IbFnV) = fv_local(bp, cs, cl)
  r
}
## `f(x)` where `f` is an expression (`fs[i](x)`): the parser keeps it as argument 0 (`ast::ecallee_is`), so
## it is evaluated first and the arguments after it follow (OP-10).
pub ib_fn_expr_call := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), na : usize, ah : Option(ptr(mut Arg))) -> CallOut {
  match ah {
    Some(h) => {
      c := deref(arg_p(h))
      fo : Option(IbFnV) = ib_fn_value(bp, a, c.e)
      match fo { Some(cv) => { return ib_fn_call(bp, a, e, cv, na - 1, c.next) }; None => {} }
      if ib_b_failed(bp) { return CallOut.CoRefused }
    }
    None => {}
  }
  fv_no(bp, e, Construct.ECallFnValue)
}
## The struct or enum a call through `cv` answers, `None` for any other result.
pub ib_fn_result_agg := fn(bp : ptr(mut IbB), in out a : rt::Arena, cv : IbFnV) -> Option(IbSt) {
  ro : Option(IbSpan) = fv_result(ib_b_src(bp), cv.pos)
  match ro {
    Some(r) => {
      if r.n == 0 { return Option(IbSt).None }
      w : IbSpan = fv_ty(bp, a, cv.pos, r)?
      ib_agg_named(bp, a, w.s, w.n)
    }
    None => { Option(IbSt).None }
  }
}
## The same for `fs[i](x)`, whose callee is argument 0.
pub ib_fn_expr_result_agg := fn(bp : ptr(mut IbB), in out a : rt::Arena, ah : Option(ptr(mut Arg))) -> Option(IbSt) {
  match ah {
    Some(h) => {
      c := deref(arg_p(h))
      match deref(c.e) {
        Expr::Index(b, ix) => {
          es : IbSpan = fv_elem_span(bp, b)
          if es.n != 0 and ib_spells_fn(ib_b_src(bp), es.s, es.n) { return ib_fn_result_agg(bp, a, IbFnV(v = VRegId(0), pos = es.s)) }
        }
        Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit
          | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Try
          | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef
          | Expr::Bitcast | Expr::Loop => {}
      }
    }
    None => {}
  }
  Option(IbSt).None
}
fv_no := fn(bp : ptr(mut IbB), e : ptr(Expr), c : Construct) -> CallOut {
  ib_refuse_call(bp, e, NyWhy.NwOutside, c)
  CallOut.CoRefused
}
## #2531: whether the instance `own`, which calls a function value, answers what a caller the legacy x86_64
## emitter builds may not take from it: an enum of the program's own, an enum that holds another of more than one
## word (`Option(E)`, `Result(E, u8)`), or a value wider than 7 words. That caller uses each wrongly in some places,
## or is refused. Left to legacy, such an instance keeps its programs as they were.
fv_result_held := fn(bp : ptr(mut IbB), in out a : rt::Arena, own : Decl) -> bool {
  if own.ret_tl == 0 { return false }
  ro : Option(IbSpan) = ib_sp(bp, a, own.ret_ts, own.ret_tl)
  match ro {
    None => { true }
    Some(r) => {
      so : Option(IbSt) = ib_agg_named(bp, a, r.s, r.n)
      match so {
        None => { false }
        Some(st) => { st.size > 56 or (ib_st_is_enum(bp, st) and fv_enum_held(bp, a, st)) }
      }
    }
  }
}
## Whether the enum `st` is the program's own (not an instance of a generic one) or holds an enum of more than
## one word.
fv_enum_held := fn(bp : ptr(mut IbB), in out a : rt::Arena, st : IbSt) -> bool {
  decls := ib_b_decls(bp)
  src := ib_b_src(bp)
  d : Decl = deref(ib_decl_ptr(decls, st.di))
  if not d.is_generic { return true }
  mut f := d.fields_head
  loop {
    match f {
      None => { break }
      Some(fq) => {
        fd := deref(ast::fld_p(fq))
        mut i : usize = 0
        while i < fd.arity {
          co : Option(IbSpan) = ib_variant_comp_span_in(decls, src, a, st, fq, i)
          match co {
            None => { return true }
            Some(c) => {
              mut fc := false
              eo : Option(IbSt) = ib_enum_named_in(decls, src, a, c.s, c.n, fc)
              match eo { Some(es) => { if es.size > 8 { return true } }; None => {} }
            }
          }
          i = i + 1
        }
        f = fd.next
      }
    }
  }
  false
}
## A call through the function value `cv`: the callee first, then the arguments in source order (OP-10), each
## passed as a direct call's (`ib_arg`), then `call_ind`.
pub ib_fn_call := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), cv : IbFnV, na : usize, ah : Option(ptr(mut Arg))) -> CallOut {
  src := ib_b_src(bp)
  decls := ib_b_decls(bp)
  bv : IbB = deref(bp)
  own : Decl = deref(ib_decl_ptr(decls, bv.di))
  if own.is_generic and fv_result_held(bp, a, own) { return fv_no(bp, e, Construct.ECallFnValue) }
  no : Option(usize) = fv_count(src, cv.pos)
  mut np : usize = 0
  match no { Some(n) => { np = n }; None => { return fv_no(bp, e, Construct.ECallFnValue) } }
  if np != na { return fv_no(bp, e, Construct.ECallArity) }
  if na > IB_MAX_ARGS { return fv_no(bp, e, Construct.ECallManyArgs) }
  ro : Option(IbSpan) = fv_result(src, cv.pos)
  mut rs := IbSpan(s = 0, n = 0)
  match ro { Some(r) => { rs = r }; None => { return fv_no(bp, e, Construct.ECallResult) } }
  rso : Option(IbSpan) = fv_ty(bp, a, cv.pos, rs)
  match rso { Some(r) => { rs = r }; None => { return fv_no(bp, e, Construct.ECallResult) } }
  mut res : Option(IbKS) = Option(IbKS).None
  mut agg : Option(IbSt) = Option(IbSt).None
  if rs.n != 0 {
    if fc_is_float(decls, src, rs.s, rs.n) or f32_in_type(src, rs.s, rs.n) { return fv_no(bp, e, Construct.ECallResult) }
    res = ib_type_ks(decls, src, rs.s, rs.n)
    match res {
      Some(kr) => {
        ## Where sema typed the call it must agree; where it did not, the signature's result is its type.
        t : VTy = sty_get_cur(e)
        if not ib_vty_untyped(t) {
          so : Option(IbKS) = ib_call_result_is(bp, e, kr)
          match so { Some(k) => {}; None => { return CallOut.CoRefused } }
        }
      }
      None => {
        mut fc := false
        wo : IbAggRet = ib_agg_ret(decls, src, rs.s, rs.n, a, fc)
        mut w : usize = 0
        match wo { ArWords(k) => { w = k }; ArNo(c) => {} }
        if fc or w == 0 or w > 7 { return fv_no(bp, e, Construct.ECallResultAgg) }
        ## The value may name a function the legacy emitter made (`lower::isel::SX_AR`).
        if ib_span_is_fixed_array(src, rs.s, rs.n) { return fv_no(bp, e, Construct.ECallResultAgg) }
        agg = ib_agg_named(bp, a, rs.s, rs.n)
        match agg {
          Some(st) => {
            if st.size != 8 * w { return fv_no(bp, e, Construct.ECallResultAgg) }
            ## #2531: in an instance a struct result stays with the legacy emitter, whose program does not link (it
            ## calls a function named like the value). Linked, it would hand the struct to a caller that emitter
            ## built, plain or generic, and some of those use such a result wrongly. Nothing here knows the callers.
            if own.is_generic and not ib_st_is_enum(bp, st) { return fv_no(bp, e, Construct.ECallResultAgg) }
          }
          None => { return fv_no(bp, e, Construct.ECallResultAgg) }
        }
      }
    }
  }
  callee := ib_fresh(bp, a, IbKS(ty = Kty.KPtr, sg = Sgn.SgNone))
  ib_mov(bp, a, callee, cv.v)
  args := wb_new(a, 8)
  mut j : usize = 0
  mut g : Option(ptr(mut Arg)) = ah
  loop {
    match g {
      Some(gq) => {
        ga := deref(arg_p(gq))
        pw : IbSpan = fv_param(src, cv.pos, j)
        mut pt := IbSpan(s = 0, n = 0)
        pto : Option(IbSpan) = fv_ty(bp, a, cv.pos, pw)
        match pto { Some(pr) => { pt = pr }; None => {} }
        if pt.n == 0 or fc_is_float(decls, src, pt.s, pt.n) or f32_in_type(src, pt.s, pt.n) { return fv_no(bp, e, Construct.ECallArgType) }
        ## A view goes only between functions that agree on its element width: whole words do.
        veo : Option(IbVEl) = ib_view_ty_el(bp, a, pt.s, pt.n)
        match veo { Some(ve) => { if not ve.utf8 and ve.stride < 8 { return fv_no(bp, e, Construct.ECallArgType) } }; None => {} }
        pm := Param(ns = 0, nl = 0, next = Option(ptr(mut Param)).None, ts = pt.s, tl = pt.n, pmode = 0, pps = 0, ppl = 0)
        ## The type is the instance's own already (`fv_ty`), so a scalar one is asked directly: `ib_arg` leaves
        ## the scalar parameters of a generic declaration to the calls that substitute them.
        ko : Option(IbKS) = ib_type_ks(decls, src, pt.s, pt.n)
        mut avo : Option(VRegId) = Option(VRegId).None
        match ko { Some(want) => { avo = ib_value_at(bp, a, ga.e, want) }; None => { avo = ib_arg(bp, a, e, own, pm, ga.e) } }
        match avo { Some(av) => { k1 := wb_push(args, a, usize(av)) }; None => { return CallOut.CoRefused } }
        j = j + 1
        g = ga.next
      }
      None => { break }
    }
  }
  f := ib_b_f(bp)
  mut it := inst0(Op.OpCallInd)
  set_a(it, o_vreg(callee))
  mut i : usize = 0
  while i < wb_len(args) {
    slot := pool_push(f, a, wb_get(args, i))
    if i == 0 { it.pool = slot }
    i = i + 1
  }
  it.n = na
  match agg {
    Some(st) => {
      rf := ib_new_obj(bp, a, st)
      set_dst_frame(it, rf)
      ia := emit(f, a, it)
      return CallOut.CoAgg(rf)
    }
    None => {}
  }
  match res {
    Some(kr) => {
      rv := ib_fresh(bp, a, kr)
      set_dst(it, rv)
      ir1 := emit(f, a, it)
      return CallOut.CoValue(rv)
    }
    None => {}
  }
  i0 := emit(f, a, it)
  CallOut.CoVoid
}

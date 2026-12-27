## selfhost::driver::named_call — WHICH FUNCTION A CALL THE DRIVER REWRITES MEANS, AND WHEN ITS ARGUMENTS RUN.
##
## Two rewrites of `driver.al` complete a call before sema sees it: a named call `f(b = e1, a = e0)` becomes a
## positional one (Functions §5.2), and a call that omits its allocator takes the ambient one (§5.5). Both need
## the callee's parameter list, so both have to find the callee the ordinary call finds: the one the name is
## bound to in the CALLING module, never a same-named function of another module. This module asks
## `lower`'s resolver for it.
##
## A named call also has an order of its own. Functions §5.4: arguments are evaluated in the order WRITTEN, and
## naming fixes only which parameter each one binds. A positional call evaluates in parameter order, so where
## the two orders differ and the difference can be seen, the call goes through a function made here, whose
## parameters stand in the written order and whose body is the one positional call:
##
##   sb := fn(a : u64, b : u64) -> u64 { … }
##   sb(b = tick(), a = tick())   →   __named<N>(tick(), tick())
##   __named<N> := fn(b : u64, a : u64) -> u64 { sb(a, b) }
##
## It belongs to the callee's module, so the parameter types it copies and the callee's name mean there what they
## mean in the callee. Every back end sees two ordinary calls.
##
## A CHILD module under MOD-12: a name it does not import is `driver.al`'s own, through the ancestor chain.
(Arg, Decl, Expr, FInit, Param) := ast
param_p := ast::param_p
arg_p := ast::arg_p
finit_p := ast::finit_p
(CSpan) := lower_ctx
(param_is_comptime, type_is_variadic_rest) := lower_attrs

## The module of the function the driver is rewriting.
mut NC_MS : usize = 0
mut NC_ML : usize = 0
## Its index in the program's declarations.
mut NC_AT : usize = 0
## The functions made for this program, four words each: the call's callee span start, the name's start and
## length, and the declaration's handle. The first `NC_DONE` are in the program's declarations.
mut NC_BASE : rt::WTab = rt::WTab(0)
mut NC_CAP : rt::Words = rt::Words(0)
mut NC_N : usize = 0
mut NC_DONE : usize = 0

pub nc_begin := fn() {
  NC_N = 0
  NC_DONE = 0
}
pub nc_enter := fn(at : usize, ms : usize, ml : usize) {
  NC_AT = at
  NC_MS = ms
  NC_ML = ml
}
## Hand the functions made since the last call over to the program.
pub nc_drain := fn(in out decls : rt::Vec) {
  while NC_DONE < NC_N {
    np := rt::vec_push(decls, rt::wtab_get(NC_BASE, rt::wtab_at(NC_DONE, 4, 3)))
    NC_DONE = NC_DONE + 1
  }
}

## A receiver call `v.f(…)`: its callee is found by the receiver's type, which is not known here.
nc_is_receiver_call := fn(src : ptr(u8), cs : usize) -> bool {
  cs > 1 and str_at((src + cs - 1), 1) == "." and str_at((src + cs - 2), 1) != "."
}
## The declaration the callee `[cs, cs+cl)` is bound to in the calling module, bare or through a module path, or
## -1 when the name is bound to nothing there (the resolver's guess over all modules is not an answer).
pub nc_bound_callee := fn(decls : rt::Vec, cs : usize, cl : usize, src : ptr(u8)) -> i64 {
  if nc_is_receiver_call(src, cs) { return 0 - 1 }
  mut dv := decls
  ri := lower::resolve_callee_idx(ptr(dv), src, cs, cl, NC_MS, NC_ML)
  if ri < 0 { return ri }
  mut own := false
  if d_colon_pos(src, cs, cl) >= 0 { own = lower::qual_callee_in_head(ptr(dv), src, cs, cl, NC_MS, NC_ML, ri) }
  else { own = lower::bare_callee_own(ptr(dv), src, cs, cl, NC_MS, NC_ML, ri) }
  if own { ri } else { 0 - 1 }
}
## Is the callee `[cs, cs+cl)` of the call at the node `e` a local of the calling function: a parameter or a
## binding that hides the function of its name (Declarations §6.1)? The search is for an occurrence of the name as
## a variable, so the node stands as one while it runs.
pub nc_local_callee := fn(decls : rt::Vec, e : ptr(Expr), cs : usize, cl : usize, src : ptr(u8)) -> bool {
  if nc_is_receiver_call(src, cs) or d_colon_pos(src, cs, cl) >= 0 { return false }
  d := deref(decl_at(Decl, rt::vec_get(decls, NC_AT)))
  mut ph := d.params_head
  loop {
    match ph {
      Some(pq) => {
        pm := deref(param_p(pq))
        if nc_same_text(src, pm.ns, pm.nl, cs, cl) { return true }
        ph = pm.next
      }
      None => { break }
    }
  }
  was : Expr = deref(e)
  ## unchecked-ok: an arena-owned Expr reached through a read-only link, put back below
  deref(unchecked bitcast(ptr(mut Expr), e)) = Expr.Var(cs, cl)
  l := lower::local_name(d.body_stmts, d.value, cs, cl, src)
  ## unchecked-ok: the same node
  deref(unchecked bitcast(ptr(mut Expr), e)) = was
  l.bound
}
## Does a declaration other than a function bear the name anywhere in the program?
nc_names_a_type := fn(decls : rt::Vec, cs : usize, cl : usize, src : ptr(u8)) -> bool {
  cnt := rt::vec_len(decls)
  for i in 0..cnt {
    d := deref(decl_at(Decl, rt::vec_get(decls, i)))
    if d.name_len == cl and not nc_is_value_fn(d, src) and str_at((src + d.name_start), cl) == str_at((src + cs), cl) { return true }
  }
  false
}
nc_is_value_fn := fn(d : Decl, src : ptr(u8)) -> bool {
  d.is_fn and d.name_len != 0 and str_at((src + d.ret_ts), d.ret_tl) != "type"
}
## The index + 1 of the value-returning function that the head `[cs, cs+cl)` of a `Name(field = value, …)` names,
## or 0 when it is a struct literal. `last` is the last function of that name in the program: the answer where
## the name is bound to nothing here, so that the call is refused as any call of it is.
pub nc_value_fn := fn(decls : rt::Vec, cs : usize, cl : usize, last : usize, src : ptr(u8)) -> usize {
  mut dv := decls
  ri := nc_bound_callee(decls, cs, cl, src)
  if ri >= 0 {
    d := deref(decl_at(Decl, rt::vec_get(decls, usize(ri))))
    if nc_is_value_fn(d, src) { return usize(ri) + 1 }
    return 0
  }
  gi := lower::resolve_callee_idx(ptr(dv), src, cs, cl, NC_MS, NC_ML)
  if gi >= 0 and lower::callee_shadowed(ptr(dv), src, cs, cl, NC_MS, NC_ML, gi) { return 0 }
  if nc_names_a_type(decls, cs, cl, src) { return 0 }
  last
}

## What a call wrote, three words per argument in the order written: the name's start and length, and the
## address of the value's node.
pub nc_written := fn(hs : usize, fhead : Option(ptr(mut Arg)), na : ptr(mut rt::Arena)) -> rt::Vec {
  m0 := d_arg_count(fhead, na)
  mut wf : parser::WrittenFields = parser::written_fields(hs, 0)
  for j in 0..m0 {
    ## unchecked-ok: the node's address, compared with the recorded ones
    if not wf.own { wf = parser::written_fields(hs, unchecked bitcast(usize, d_arg_e_at(fhead, j, na))) }
  }
  mut n : usize = 0
  mut g := wf.head
  loop { match g { Some(gq) => { n += 1 ; g = deref(finit_p(gq)).next }; None => { break } } }
  mut w := rt::vec_cap(deref(na), n * 3 + 1)
  mut k : usize = 0
  g = wf.head
  loop {
    match g {
      Some(gq) => {
        fi := deref(finit_p(gq))
        mut ve := fi.e
        ## a copy of the call (`d_hof_specialize`) has nodes of its own, in the written order
        if not wf.own { ve = d_arg_e_at(fhead, k, na) }
        p0 := rt::vec_push(w, fi.fs)
        p1 := rt::vec_push(w, fi.fl)
        ## unchecked-ok: an arena node's address, kept in a word list
        p2 := rt::vec_push(w, unchecked bitcast(usize, ve))
        k += 1
        g = fi.next
      }
      None => { break }
    }
  }
  w
}
pub nc_written_len := fn(w : rt::Vec) -> usize { rt::vec_len(w) / 3 }
pub nc_written_name := fn(w : rt::Vec, j : usize) -> CSpan { CSpan(s = rt::vec_get(w, j * 3), n = rt::vec_get(w, j * 3 + 1)) }
## unchecked-ok: the word is the address `nc_written` stored
pub nc_written_value := fn(w : rt::Vec, j : usize) -> ptr(Expr) { unchecked bitcast(ptr(Expr), rt::vec_get(w, j * 3 + 2)) }
## The position + 1 of the argument named `[ns, ns+nl)`, or 0.
pub nc_written_at := fn(w : rt::Vec, ns : usize, nl : usize, src : ptr(u8)) -> usize {
  for j in 0..nc_written_len(w) {
    nm := nc_written_name(w, j)
    if nm.n == nl and str_at((src + nm.s), nl) == str_at((src + ns), nl) { return j + 1 }
  }
  0
}

nc_param_of := fn(d : Decl, q : usize) -> Param {
  mut ph := d.params_head
  mut i : usize = 0
  while i < q {
    ph = deref(param_p(ast::param_at(ph, "named_call: a parameter past the list's end"))).next
    i += 1
  }
  deref(param_p(ast::param_at(ph, "named_call: a parameter past the list's end")))
}
## Is `pm` a type or a `comptime` parameter? Its argument is not evaluated at run time.
nc_is_static := fn(pm : Param, src : ptr(u8)) -> bool {
  str_at((src + pm.ts), pm.tl) == "type" or param_is_comptime(src, pm.ns)
}
nc_is_rest := fn(pm : Param, src : ptr(u8)) -> bool { pm.pmode == 3 or type_is_variadic_rest(src, pm.ts, pm.tl) }

## Does the function `i` take the written names, with everything they leave out bound (Functions §5.1, §5.5)?
nc_fits := fn(decls : rt::Vec, i : usize, w : rt::Vec, amb : usize, na : ptr(mut rt::Arena), src : ptr(u8)) -> bool {
  d := deref(decl_at(Decl, rt::vec_get(decls, i)))
  el := d_arena_param_idx(decls, i, na, src)
  mut hits : usize = 0
  for q in 0..d.arity {
    pm := nc_param_of(d, q)
    if nc_written_at(w, pm.ns, pm.nl, src) != 0 { hits += 1 }
    else if i64(q) == el { if amb == 0 { return false } }
    else if not ast::param_has_default(pm, src) { return false }
  }
  hits == nc_written_len(w)
}
nc_same_text := fn(src : ptr(u8), a : usize, an : usize, b : usize, bn : usize) -> bool {
  an == bn and str_at((src + a), an) == str_at((src + b), bn)
}
## Do two members take the same names in the same order? With `types`, the same types too.
nc_same_params := fn(a : Decl, b : Decl, types : bool, src : ptr(u8)) -> bool {
  if a.arity != b.arity { return false }
  for q in 0..a.arity {
    x := nc_param_of(a, q)
    y := nc_param_of(b, q)
    if not nc_same_text(src, x.ns, x.nl, y.ns, y.nl) { return false }
    if types {
      if x.pmode != y.pmode or not nc_same_text(src, x.ts, x.tl, y.ts, y.tl) { return false }
      if str_at((src + x.ts), x.tl) == "ptr" and not nc_same_text(src, x.pps, x.ppl, y.pps, y.ppl) { return false }
    }
  }
  true
}
## Is `d` a member of the overload set of `r` (Functions §1.4): a function of its name in its module?
nc_is_member := fn(d : Decl, r : Decl, src : ptr(u8)) -> bool {
  nc_is_value_fn(d, src) and nc_same_text(src, d.name_start, d.name_len, r.name_start, r.name_len) and d_mod_seg_eq(src, d.mod_start, d.mod_len, r.mod_start, r.mod_len)
}
## The member of the overload set of `di` that takes the written names (Functions §5.2). None does: `di`, whose
## refusal says why. Several do: any of them when they take the same names in the same order and the call
## writes them all, since the positional call is then one and its types choose; else `several` is true.
pub Member := struct { i : usize, several : bool }
pub nc_member := fn(decls : rt::Vec, di : usize, w : rt::Vec, amb : usize, na : ptr(mut rt::Arena), src : ptr(u8)) -> Member {
  r := deref(decl_at(Decl, rt::vec_get(decls, di)))
  mut n : usize = 0
  mut at := di
  mut one := true
  cnt := rt::vec_len(decls)
  for i in 0..cnt {
    d := deref(decl_at(Decl, rt::vec_get(decls, i)))
    if nc_is_member(d, r, src) and nc_fits(decls, i, w, amb, na, src) {
      if n == 0 { at = i }
      else {
        f := deref(decl_at(Decl, rt::vec_get(decls, at)))
        if not nc_same_params(f, d, false, src) or d.arity != nc_written_len(w) { one = false }
      }
      n += 1
    }
  }
  Member(i = at, several = not one)
}

## What an evaluation can show: nothing (`0`: a constant, a name that cannot change, the address of a name); a read,
## whose value depends on when it runs (`1`); an effect (`2`: a call, a `?`, a loop, a `match`). A trap is not told
## apart from a read: two arguments that can only trap may trap in either order.
QUIET : usize = 0
READS : usize = 1
ACTS : usize = 2
nc_wider := fn(a : usize, b : usize) -> usize { if a > b { a } else { b } }
## Where an expression's names are looked up: in the function being rewritten, or, for a §5.1 default (`deflt`),
## among the module-level names of the callee's module.
Names := struct { decls : rt::Vec, src : ptr(u8), na : ptr(mut rt::Arena), deflt : bool, ms : usize, ml : usize }
## A name's value, for as long as the call lasts: `fixed` when nothing can change it. Its type is `[ts, ts+tn)`, or
## that of `init`; `array` for an array or a tuple, which holds its elements itself. A type not known is 0/0.
Named := struct { fixed : bool, array : bool, ts : usize, tn : usize, init : Option(ptr(Expr)) }
nc_name := fn(vs : usize, vl : usize, at : Names) -> Named {
  mut z := Named(fixed = false, array = false, ts = 0, tn = 0, init = Option(ptr(Expr)).None)
  if not at.deflt {
    f := deref(decl_at(Decl, rt::vec_get(at.decls, NC_AT)))
    l := lower::local_name(f.body_stmts, f.value, vs, vl, at.src)
    if not l.seen { return z }
    if l.bound { return Named(fixed = l.fixed, array = false, ts = l.ts, tn = l.tn, init = l.init) }
    mut ph := f.params_head
    loop {
      match ph {
        Some(pq) => {
          pm := deref(param_p(pq))
          if nc_same_text(at.src, pm.ns, pm.nl, vs, vl) {
            if pm.pmode == 0 { return Named(fixed = true, array = false, ts = pm.ts, tn = pm.tl, init = Option(ptr(Expr)).None) }
            z.fixed = pm.pmode == 1
            z.array = z.fixed
            return z
          }
          ph = pm.next
        }
        None => { break }
      }
    }
  }
  mut dv := at.decls
  nv : lower::NamedValue = lower::named_value(ptr(dv), at.src, vs, vl, at.ms, at.ml, 0)
  match nv {
    lower::NamedValue::NvNone => { z.fixed = true }
    lower::NamedValue::NvMany => {}
    lower::NamedValue::NvAt(i) => {
      g := deref(decl_at(Decl, rt::vec_get(at.decls, i)))
      z.fixed = not ast::local_is_mut(at.src, g.name_start)
      t := ast::local_type_span(at.src, g.name_start, g.name_len)
      z.ts = t.s
      z.tn = t.n
      ## null-ok: a declaration may carry no value expression (`lower::named_value_through`)
      if t.n == 0 and unchecked bitcast(usize, g.value) != 0 { z.init = Option(ptr(Expr)).Some(g.value) }
    }
  }
  z
}
## Does the type `[ts, ts+tn)` hold its elements itself: `[T; N]` or a tuple, and not the slice `[T]`?
nc_type_is_array := fn(src : ptr(u8), ts : usize, tn : usize) -> bool {
  if tn < 2 { return false }
  c := str_at((src + ts), 1)
  if c == "(" { return true }
  if c != "[" { return false }
  mut depth : usize = 0
  for i in 0..tn {
    k := str_at((src + ts + i), 1)
    if k == "[" or k == "(" { depth += 1 }
    if (k == "]" or k == ")") and depth > 0 { depth -= 1 }
    if k == ";" and depth == 1 { return true }
  }
  false
}
## The place `e` as a name's value is described: `fixed` when it is a part of such a name, reached through no
## pointer and no view.
nc_place := fn(e : ptr(Expr), at : Names) -> Named {
  z := Named(fixed = false, array = false, ts = 0, tn = 0, init = Option(ptr(Expr)).None)
  match deref(e) {
    Expr::Var(vs, vl) => {
      mut r := nc_name(vs, vl, at)
      match r.init {
        Some(v) => {
          match deref(v) {
            Expr::ArrayLit => { r.array = true }
            Expr::StructLit(cs, cl, _n, _h) => { r.ts = cs ; r.tn = cl }
            Expr::Call(cs, cl, _n, _h) => {
              ci := nc_bound_callee(at.decls, cs, cl, at.src)
              if ci >= 0 {
                cd := deref(decl_at(Decl, rt::vec_get(at.decls, usize(ci))))
                if not cd.is_generic { r.ts = cd.ret_ts ; r.tn = cd.ret_tl }
              }
            }
            Expr::Num | Expr::BoolLit | Expr::StrLit | Expr::FloatLit | Expr::CompField | Expr::Lambda | Expr::FnRef | Expr::Var
              | Expr::Bin | Expr::If | Expr::Unchecked | Expr::Bitcast | Expr::Field | Expr::Deref | Expr::Index | Expr::Slice
              | Expr::AddrOf | Expr::EnumLit | Expr::Match | Expr::Try | Expr::Loop => {}
          }
        }
        None => {}
      }
      if nc_type_is_array(at.src, r.ts, r.tn) { r.array = true }
      r
    }
    ## a field: of a struct, not through a pointer (`p.f` is also `deref(p).f`, Memory §1.6)
    Expr::Field(b, fs, fl) => {
      o := nc_place(b, at)
      if not o.fixed or o.tn == 0 { return z }
      mut dv := at.decls
      ## the length and the pointer of a view are its own
      if lower_layout::is_view_type(at.src, o.ts, o.tn) or (o.tn >= 5 and str_at((at.src + o.ts), 5) == "Slice" and lower_layout::struct_decl_of(ptr(dv), at.src, o.ts, o.tn) < 0) { return Named(fixed = true, array = false, ts = 0, tn = 0, init = Option(ptr(Expr)).None) }
      if lower_layout::struct_decl_of(ptr(dv), at.src, o.ts, o.tn) < 0 { return z }
      t := lower::field_type_span(ptr(dv), at.src, o.ts, o.tn, fs, fl, deref(at.na))
      Named(fixed = true, array = nc_type_is_array(at.src, t.s, t.n), ts = t.s, tn = t.n, init = Option(ptr(Expr)).None)
    }
    ## an element at a constant position
    Expr::Index(b, ix) => {
      o := nc_place(b, at)
      if not o.fixed or not o.array or not nc_is_number(ix) { return z }
      Named(fixed = true, array = false, ts = 0, tn = 0, init = Option(ptr(Expr)).None)
    }
    Expr::Num | Expr::BoolLit | Expr::StrLit | Expr::FloatLit | Expr::CompField | Expr::Lambda | Expr::FnRef | Expr::Bin
      | Expr::If | Expr::Unchecked | Expr::Bitcast | Expr::Deref | Expr::Slice | Expr::AddrOf | Expr::StructLit | Expr::EnumLit
      | Expr::ArrayLit | Expr::Call | Expr::Match | Expr::Try | Expr::Loop => { z }
  }
}
nc_is_number := fn(e : ptr(Expr)) -> bool {
  match deref(e) {
    Expr::Num => { true }
    Expr::BoolLit | Expr::StrLit | Expr::FloatLit | Expr::CompField | Expr::Lambda | Expr::FnRef | Expr::Var | Expr::Bin
      | Expr::If | Expr::Unchecked | Expr::Bitcast | Expr::Field | Expr::Deref | Expr::Index | Expr::Slice | Expr::AddrOf
      | Expr::StructLit | Expr::EnumLit | Expr::ArrayLit | Expr::Call | Expr::Match | Expr::Try | Expr::Loop => { false }
  }
}
## An operation or a conversion that shows `r`: one on a name may trap, so it is a read; one a default computes from
## constants alone is itself a constant.
nc_may_trap := fn(r : usize, constant : bool) -> usize { if constant { r } else { nc_wider(READS, r) } }
nc_shows := fn(e : ptr(Expr), at : Names) -> usize {
  match deref(e) {
    Expr::Num | Expr::BoolLit | Expr::StrLit | Expr::FloatLit | Expr::CompField | Expr::Lambda | Expr::FnRef => { QUIET }
    Expr::Var(vs, vl) => { if nc_name(vs, vl, at).fixed { QUIET } else { READS } }
    Expr::Bin(_op, l, r) => { nc_may_trap(nc_wider(nc_shows(l, at), nc_shows(r, at)), at.deflt or nc_is_number(l) and nc_is_number(r)) }
    Expr::If(c, t, f) => { nc_wider(nc_shows(c, at), nc_wider(nc_shows(t, at), nc_shows(f, at))) }
    Expr::Unchecked(inner) => { nc_shows(inner, at) }
    Expr::Bitcast(inner, _ts, _tl) => { nc_shows(inner, at) }
    Expr::Field(b, _fs, _fl) => { if nc_place(e, at).fixed { QUIET } else { nc_wider(READS, nc_shows(b, at)) } }
    Expr::Deref(p) => { nc_wider(READS, nc_shows(p, at)) }
    Expr::Index(b, ix) => { if nc_place(e, at).fixed { QUIET } else { nc_wider(READS, nc_wider(nc_shows(b, at), nc_shows(ix, at))) } }
    Expr::Slice(b, lo, hi) => { nc_wider(READS, nc_wider(nc_shows(b, at), nc_wider(nc_shows(lo, at), nc_shows(hi, at)))) }
    Expr::AddrOf(p) => { nc_place_shows(p, at) }
    ## one that names a function is a named call not rewritten yet
    Expr::StructLit(cs, cl, _n, ah) => { if nc_names_a_function(at.decls, cs, cl, at.src) { ACTS } else { nc_list_shows(ah, at) } }
    Expr::EnumLit(_es, _el, _vs, _vl, _n, ah) => { nc_list_shows(ah, at) }
    Expr::ArrayLit(_n, ah) => { nc_list_shows(ah, at) }
    ## a conversion to a builtin integer type is no call of a function, and a layout query is a constant
    Expr::Call(cs, cl, _n, ah) => {
      if nc_is_layout_query(cs, cl, at) { QUIET }
      else if lower_layout::scalar_name_is_int_conv(str_at((at.src + cs), cl)) { nc_may_trap(nc_list_shows(ah, at), at.deflt or nc_all_numbers(ah)) }
      else { ACTS }
    }
    Expr::Match | Expr::Try | Expr::Loop => { ACTS }
  }
}
## `size(T)`, `align(T)`, `T.size()`, `T.align()` (Memory §4.3), where no function of the program has the name.
nc_is_layout_query := fn(cs : usize, cl : usize, at : Names) -> bool {
  nm := str_at((at.src + cs), cl)
  if nm != "size" and nm != "align" { return false }
  not nc_names_a_function(at.decls, cs, cl, at.src)
}
nc_all_numbers := fn(head : Option(ptr(mut Arg))) -> bool {
  mut g : Option(ptr(mut Arg)) = head
  loop { match g { Some(gq) => { ga := deref(arg_p(gq)) ; if not nc_is_number(ga.e) { return false } ; g = ga.next }; None => { break } } }
  true
}
nc_list_shows := fn(head : Option(ptr(mut Arg)), at : Names) -> usize {
  mut r := QUIET
  mut g : Option(ptr(mut Arg)) = head
  loop { match g { Some(gq) => { ga := deref(arg_p(gq)) ; r = nc_wider(r, nc_shows(ga.e, at)) ; g = ga.next }; None => { break } } }
  r
}
## The same for finding a place without reading it.
nc_place_shows := fn(e : ptr(Expr), at : Names) -> usize {
  match deref(e) {
    Expr::Var => { QUIET }
    Expr::Field(b, _fs, _fl) => { nc_place_shows(b, at) }
    Expr::Index(b, ix) => { nc_wider(nc_place_shows(b, at), nc_shows(ix, at)) }
    Expr::Deref(p) => { nc_shows(p, at) }
    Expr::Num | Expr::BoolLit | Expr::StrLit | Expr::FloatLit | Expr::CompField | Expr::Lambda | Expr::FnRef | Expr::Bin
      | Expr::If | Expr::Unchecked | Expr::Bitcast | Expr::Slice | Expr::AddrOf | Expr::StructLit | Expr::EnumLit
      | Expr::ArrayLit | Expr::Call | Expr::Match | Expr::Try | Expr::Loop => { nc_shows(e, at) }
  }
}
nc_names_a_function := fn(decls : rt::Vec, s : usize, n : usize, src : ptr(u8)) -> bool {
  cnt := rt::vec_len(decls)
  for i in 0..cnt {
    d := deref(decl_at(Decl, rt::vec_get(decls, i)))
    if nc_is_value_fn(d, src) and nc_same_text(src, d.name_start, d.name_len, s, n) { return true }
  }
  false
}

## The positional call of `di` evaluates in parameter order. Is that the order of the call that wrote `w`
## (Functions §5.4), as far as it can be seen? `Default(q)`: the parameter `q` is left to a default that would run
## before a written argument, and the two can tell; Functions §5 does not say which runs first.
pub Order := enum { Same, Other, Default(usize) }
pub nc_order := fn(decls : rt::Vec, di : usize, w : rt::Vec, na : ptr(mut rt::Arena), src : ptr(u8)) -> Order {
  d := deref(decl_at(Decl, rt::vec_get(decls, di)))
  el := d_arena_param_idx(decls, di, na, src)
  here := Names(decls = decls, src = src, na = na, deflt = false, ms = NC_MS, ml = NC_ML)
  there := Names(decls = decls, src = src, na = na, deflt = true, ms = d.mod_start, ml = d.mod_len)
  mut sh := rt::vec_cap(deref(na), d.arity + 1)
  for q in 0..d.arity {
    pm := nc_param_of(d, q)
    j := nc_written_at(w, pm.ns, pm.nl, src)
    mut s := QUIET
    if nc_is_static(pm, src) { s = QUIET }
    else if j != 0 {
      if ast::param_by_place(pm) or ast::param_array_by_place(pm) { s = nc_place_shows(nc_written_value(w, j - 1), here) }
      else { s = nc_shows(nc_written_value(w, j - 1), here) }
    } else if i64(q) != el and ast::param_has_default(pm, src) { s = nc_shows(d_param_default_at(d, q, src), there) }
    np := rt::vec_push(sh, s)
  }
  mut r : Order = Order.Same
  for q in 0..d.arity {
    a := rt::vec_get(sh, q)
    pa := nc_param_of(d, q)
    ja := nc_written_at(w, pa.ns, pa.nl, src)
    for t in q + 1..d.arity {
      b := rt::vec_get(sh, t)
      pb := nc_param_of(d, t)
      jb := nc_written_at(w, pb.ns, pb.nl, src)
      if jb != 0 and nc_wider(a, b) == ACTS and a != QUIET and b != QUIET {
        if ja == 0 { return Order.Default(q) }
        if ja > jb { r = Order.Other }
      }
    }
  }
  r
}

## The parameters of `d` as the function made for the call takes them: the type and `comptime` ones first, then
## those the call writes, in its order, then those it leaves out.
pub nc_parameter_order := fn(d : Decl, w : rt::Vec, na : ptr(mut rt::Arena), src : ptr(u8)) -> rt::Vec {
  mut o := rt::vec_cap(deref(na), d.arity + 1)
  for q in 0..d.arity { if nc_is_static(nc_param_of(d, q), src) { p0 := rt::vec_push(o, q) } }
  for j in 0..nc_written_len(w) {
    for q in 0..d.arity {
      pm := nc_param_of(d, q)
      if not nc_is_static(pm, src) and nc_written_at(w, pm.ns, pm.nl, src) == j + 1 { p1 := rt::vec_push(o, q) }
    }
  }
  for q in 0..d.arity {
    pm := nc_param_of(d, q)
    if not nc_is_static(pm, src) and nc_written_at(w, pm.ns, pm.nl, src) == 0 { p2 := rt::vec_push(o, q) }
  }
  o
}
## Can the call of `di` go through a function made for it? Not when the callee takes a variadic rest, when a type
## or `comptime` parameter has the callee's own name, or when an overload with other types takes the same names.
pub nc_can_forward := fn(decls : rt::Vec, di : usize, w : rt::Vec, amb : usize, na : ptr(mut rt::Arena), src : ptr(u8)) -> bool {
  d := deref(decl_at(Decl, rt::vec_get(decls, di)))
  for q in 0..d.arity {
    pm := nc_param_of(d, q)
    if nc_is_rest(pm, src) or nc_is_static(pm, src) and nc_hides(pm, d, src) { return false }
  }
  cnt := rt::vec_len(decls)
  for i in 0..cnt {
    o := deref(decl_at(Decl, rt::vec_get(decls, i)))
    if i != di and nc_is_member(o, d, src) and nc_fits(decls, i, w, amb, na, src) and not nc_same_params(d, o, true, src) { return false }
  }
  true
}
## Has `pm`, a parameter of `d`, the name of `d`? In the function made for the call it would hide the callee.
nc_hides := fn(pm : Param, d : Decl, src : ptr(u8)) -> bool { nc_same_text(src, pm.ns, pm.nl, d.name_start, d.name_len) }
## May the calling module name `di` at all (Modules §3)? A function made in the callee's module may, always, so
## the call is not sent through one before this is asked.
pub nc_visible := fn(decls : rt::Vec, di : usize, src : ptr(u8)) -> bool {
  d := deref(decl_at(Decl, rt::vec_get(decls, di)))
  lower::decl_visible_from(src, d, NC_MS, NC_ML)
}
## The name of the function that takes the parameters of `di` in the order `ord` and calls it, made on first use
## for the call whose callee is written at `ss`. A copy of the call shares it.
pub nc_forward := fn(decls : rt::Vec, di : usize, ord : rt::Vec, ss : usize, na : ptr(mut rt::Arena), src : ptr(u8)) -> CSpan {
  for k in 0..NC_N {
    if rt::wtab_get(NC_BASE, rt::wtab_at(k, 4, 0)) == ss { return CSpan(s = rt::wtab_get(NC_BASE, rt::wtab_at(k, 4, 1)), n = rt::wtab_get(NC_BASE, rt::wtab_at(k, 4, 2))) }
  }
  d := deref(decl_at(Decl, rt::vec_get(decls, di)))
  ## the name of a parameter that would hide the callee
  mut hl : usize = 0
  ## unchecked-ok: the buffer's base, which a synthesized name's offset is measured from
  hn := parser::synth_fn_name(na, unchecked bitcast(usize, src), "__arg", ss, ptr(mut hl))
  mut ph : Option(ptr(mut Param)) = Option.None
  mut pt : Option(ptr(mut Param)) = Option.None
  cnt := rt::vec_len(ord)
  for k in 0..cnt {
    pm := nc_param_of(d, rt::vec_get(ord, k))
    ## every argument is passed, so a default is not copied
    mut pps := pm.pps
    if ast::param_has_default(pm, src) { pps = 0 }
    mut nm := CSpan(s = pm.ns, n = pm.nl)
    if nc_hides(pm, d, src) { nm = CSpan(s = hn, n = hl) }
    np := parser::pnode(na, Param(ns = nm.s, nl = nm.n, next = Option.None, ts = pm.ts, tl = pm.tl, pmode = pm.pmode, pps = pps, ppl = pm.ppl))
    match pt { Some(tq) => { parser::set_param_next(na, tq, Option.Some(np)) }; None => { ph = Option.Some(np) } }
    pt = Option.Some(np)
  }
  mut ah : Option(ptr(mut Arg)) = Option.None
  mut at : Option(ptr(mut Arg)) = Option.None
  for q in 0..d.arity {
    pm := nc_param_of(d, q)
    mut nm := CSpan(s = pm.ns, n = pm.nl)
    if nc_hides(pm, d, src) { nm = CSpan(s = hn, n = hl) }
    ## unchecked-ok: a fresh arena node, linked where an argument's value is read
    ve := unchecked bitcast(ptr(Expr), parser::newnode(na, Expr.Var(nm.s, nm.n)))
    an := parser::gnode(na, Arg(e = ve, next = Option.None))
    match at { Some(tq) => { parser::set_arg_next(na, tq, Option.Some(an)) }; None => { ah = Option.Some(an) } }
    at = Option.Some(an)
  }
  ## unchecked-ok: a fresh arena node, linked as the function's result
  mut body := unchecked bitcast(ptr(Expr), parser::newnode(na, Expr.Call(d.name_start, d.name_len, d.arity, ah)))
  ## a system call stands inside `unchecked`, as the call the author wrote does
  ## unchecked-ok: a fresh arena node, linked as the function's result
  if d.kind == lower_layout::DECL_KIND_SYSCALL { body = unchecked bitcast(ptr(Expr), parser::newnode(na, Expr.Unchecked(body))) }
  mut nl : usize = 0
  ## unchecked-ok: the buffer's base, which a synthesized name's offset is measured from
  ns := parser::synth_fn_name(na, unchecked bitcast(usize, src), "__named", ss, ptr(mut nl))
  ast::synth_origin_mark(ns, ss)
  nd := Decl(name_start = ns, name_len = nl, value = body, is_fn = true, kind = lower_layout::DECL_KIND_FN, arity = d.arity, is_generic = d.is_generic, params_head = ph, body_stmts = Option.None, fields_head = Option.None, ret_ts = d.ret_ts, ret_tl = d.ret_tl, mod_start = d.mod_start, mod_len = d.mod_len, when_cond = d.when_cond, alias_ts = 0, alias_tl = 0)
  h := rt::bump(deref(na), size(Decl))
  ## unchecked-ok: a fresh block of a declaration's size
  deref(unchecked bitcast(ptr(mut Decl), h)) = nd
  mut b := NC_BASE
  mut c := NC_CAP
  rt::wtab_reserve(b, c, rt::wtab_words(NC_N, 4), rt::wtab_words(NC_N + 1, 4))
  NC_BASE = b
  NC_CAP = c
  rt::wtab_set(NC_BASE, rt::wtab_at(NC_N, 4, 0), ss)
  rt::wtab_set(NC_BASE, rt::wtab_at(NC_N, 4, 1), ns)
  rt::wtab_set(NC_BASE, rt::wtab_at(NC_N, 4, 2), nl)
  rt::wtab_set(NC_BASE, rt::wtab_at(NC_N, 4, 3), h)
  NC_N = NC_N + 1
  CSpan(s = ns, n = nl)
}

## The index + 1 of the function whose allocator parameter the positional call of `callee` with `nargs`
## arguments may omit (Functions §5.5), or 0. `last` is the last function of that name in the program with such a
## parameter: the answer for a receiver call and for a name bound to nothing here. Otherwise it is the member of
## the callee's overload set that FN-16 reads as eliding; `several` when two of them would be completed
## differently.
pub nc_alloc_callee := fn(decls : rt::Vec, callee : CSpan, nargs : usize, last : usize, na : ptr(mut rt::Arena), src : ptr(u8)) -> Member {
  ri := nc_bound_callee(decls, callee.s, callee.n, src)
  if ri < 0 { return Member(i = last, several = false) }
  r := deref(decl_at(Decl, rt::vec_get(decls, usize(ri))))
  mut at : usize = 0
  mut one := true
  cnt := rt::vec_len(decls)
  for i in 0..cnt {
    d := deref(decl_at(Decl, rt::vec_get(decls, i)))
    if nc_is_member(d, r, src) and d_arena_param_idx(decls, i, na, src) >= 0 and sema::fn16_splices(d, nargs, src) {
      if at != 0 and not nc_same_completion(decls, at - 1, i, nargs, na, src) { one = false }
      at = i + 1
    }
  }
  Member(i = at, several = not one)
}
## Are the calls of `a` and `b` with `nargs` positional arguments completed alike: the allocator in the same place,
## and no default written into either?
nc_same_completion := fn(decls : rt::Vec, a : usize, b : usize, nargs : usize, na : ptr(mut rt::Arena), src : ptr(u8)) -> bool {
  x := deref(decl_at(Decl, rt::vec_get(decls, a)))
  y := deref(decl_at(Decl, rt::vec_get(decls, b)))
  x.arity == nargs + 1 and y.arity == nargs + 1 and d_arena_param_idx(decls, a, na, src) == d_arena_param_idx(decls, b, na, src)
}

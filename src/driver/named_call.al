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
(Arg, Arm, Decl, Expr, FInit, Param, Stmt) := ast
param_p := ast::param_p
arm_p := ast::arm_p
arg_p := ast::arg_p
finit_p := ast::finit_p
(CSpan) := lower_ctx
(param_is_comptime, type_is_variadic_rest) := lower_attrs

## The module of the function the driver is rewriting.
mut NC_MS : usize = 0
mut NC_ML : usize = 0
## Its index in the program's declarations.
mut NC_AT : usize = 0
## Is it a default of one of its parameters that is being rewritten? Its names are the module's (Functions §5.1).
mut NC_IN_DEFAULT : bool = false
## The functions made for this program, four words each: the call's callee span start, the name's start and
## length, and the declaration's handle. The first `NC_DONE` are in the program's declarations.
mut NC_BASE : rt::WTab = rt::WTab(0)
mut NC_CAP : rt::Words = rt::Words(0)
mut NC_N : usize = 0
mut NC_DONE : usize = 0

pub nc_begin := fn() {
  NC_N = 0
  NC_DONE = 0
  NC_TOOK_N = 0
  NC_LENT_N = 0
  NC_GUESS_N = 0
}
pub nc_enter := fn(at : usize, ms : usize, ml : usize) {
  NC_AT = at
  NC_MS = ms
  NC_ML = ml
}
## The defaults written into calls, three words each: the calling declaration's handle, the default's expression
## and where the call stands. A call that takes a default gets the expression ITSELF, one node for the callee and
## every caller, so its names are read, and its type is recorded, in the caller's scope, not in the callee's as
## Functions §5.1 says (#2422).
mut NC_TOOK : rt::WTab = rt::WTab(0)
mut NC_TOOK_CAP : rt::Words = rt::Words(0)
mut NC_TOOK_N : usize = 0
## The default `e`, as it is written into the call at `cs` of the declaration `nc_enter` named. A literal reads no
## name and is not kept; a default written into another default is judged with the one that holds it.
pub nc_take_default := fn(decls : rt::Vec, e : ptr(Expr), cs : usize) -> ptr(Expr) {
  if NC_IN_DEFAULT { return e }
  match deref(e) {
    Expr::Num | Expr::BoolLit | Expr::StrLit | Expr::FloatLit => { return e }
    Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit | Expr::Field | Expr::EnumLit | Expr::AddrOf
      | Expr::Deref | Expr::ArrayLit | Expr::Index | Expr::Try | Expr::Slice | Expr::CompField | Expr::Unchecked
      | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => {}
  }
  mut b := NC_TOOK
  mut c := NC_TOOK_CAP
  rt::wtab_reserve(b, c, rt::wtab_words(NC_TOOK_N, 3), rt::wtab_words(NC_TOOK_N + 1, 3))
  NC_TOOK = b
  NC_TOOK_CAP = c
  rt::wtab_set(NC_TOOK, rt::wtab_at(NC_TOOK_N, 3, 0), rt::vec_get(decls, NC_AT))
  ## unchecked-ok: the node's address, compared with others and read back below
  rt::wtab_set(NC_TOOK, rt::wtab_at(NC_TOOK_N, 3, 1), unchecked bitcast(usize, e))
  rt::wtab_set(NC_TOOK, rt::wtab_at(NC_TOOK_N, 3, 2), cs)
  NC_TOOK_N = NC_TOOK_N + 1
  e
}
## Where the declaration `at` calls with a default that may mean something else there than in its callee, or, being
## one node, may have been typed by another caller where it does.
pub nc_open_default := fn(decls : rt::Vec, at : usize, src : ptr(u8)) -> Option(usize) {
  h := rt::vec_get(decls, at)
  for k in 0..NC_TOOK_N {
    if rt::wtab_get(NC_TOOK, rt::wtab_at(k, 3, 0)) == h {
      e := rt::wtab_get(NC_TOOK, rt::wtab_at(k, 3, 1))
      for j in 0..NC_TOOK_N {
        if rt::wtab_get(NC_TOOK, rt::wtab_at(j, 3, 1)) == e {
          d := deref(decl_at(Decl, rt::wtab_get(NC_TOOK, rt::wtab_at(j, 3, 0))))
          mut dv := decls
          ## unchecked-ok: the address `nc_take_default` kept
          if not lower::default_same_in(unchecked bitcast(ptr(Expr), e), ptr(dv), src, d) { return Option(usize).Some(rt::wtab_get(NC_TOOK, rt::wtab_at(k, 3, 2))) }
        }
      }
    }
  }
  Option(usize).None
}
## The calls that `aarch64-ir` completed by the parameter list of a function they may not run, two words each: the
## calling declaration's handle and where the call stands.
mut NC_LENT : rt::WTab = rt::WTab(0)
mut NC_LENT_CAP : rt::Words = rt::Words(0)
mut NC_LENT_N : usize = 0
pub nc_lent := fn(decls : rt::Vec, cs : usize) {
  mut b := NC_LENT
  mut c := NC_LENT_CAP
  rt::wtab_reserve(b, c, rt::wtab_words(NC_LENT_N, 2), rt::wtab_words(NC_LENT_N + 1, 2))
  NC_LENT = b
  NC_LENT_CAP = c
  rt::wtab_set(NC_LENT, rt::wtab_at(NC_LENT_N, 2, 0), rt::vec_get(decls, NC_AT))
  rt::wtab_set(NC_LENT, rt::wtab_at(NC_LENT_N, 2, 1), cs)
  NC_LENT_N = NC_LENT_N + 1
}
## Where the declaration `at` makes such a call.
pub nc_open_callee := fn(decls : rt::Vec, at : usize) -> Option(usize) {
  h := rt::vec_get(decls, at)
  for k in 0..NC_LENT_N {
    if rt::wtab_get(NC_LENT, rt::wtab_at(k, 2, 0)) == h { return Option(usize).Some(rt::wtab_get(NC_LENT, rt::wtab_at(k, 2, 1))) }
  }
  Option(usize).None
}
## The calls whose callee `aarch64-ir` took from the text, before sema, out of an overload set whose members do not
## all complete the call alike. The IR builder, which has sema's types, holds each to the member it finds
## (`ir::build::callee`). Five words each: where the call stands, how many arguments it writes, the handle of
## the member that completed it: 0 when it was left as written, 1 when copies of it were completed differently;
## and the type of its first argument (`nc_type_name`), 0/0 when the text does not show it.
mut NC_GUESS : rt::WTab = rt::WTab(0)
mut NC_GUESS_CAP : rt::Words = rt::Words(0)
mut NC_GUESS_N : usize = 0
pub Guess := struct { written : usize, by : GuessBy, ts : usize, tn : usize }
pub GuessBy := enum { AsWritten, By(usize), Unlike }
nc_guess := fn(cs : usize, written : usize, by : usize, t : CSpan) {
  for k in 0..NC_GUESS_N {
    if rt::wtab_get(NC_GUESS, rt::wtab_at(k, 5, 0)) == cs {
      if rt::wtab_get(NC_GUESS, rt::wtab_at(k, 5, 1)) != written or rt::wtab_get(NC_GUESS, rt::wtab_at(k, 5, 2)) != by { rt::wtab_set(NC_GUESS, rt::wtab_at(k, 5, 2), 1) }
      return
    }
  }
  mut b := NC_GUESS
  mut c := NC_GUESS_CAP
  rt::wtab_reserve(b, c, rt::wtab_words(NC_GUESS_N, 5), rt::wtab_words(NC_GUESS_N + 1, 5))
  NC_GUESS = b
  NC_GUESS_CAP = c
  rt::wtab_set(NC_GUESS, rt::wtab_at(NC_GUESS_N, 5, 0), cs)
  rt::wtab_set(NC_GUESS, rt::wtab_at(NC_GUESS_N, 5, 1), written)
  rt::wtab_set(NC_GUESS, rt::wtab_at(NC_GUESS_N, 5, 2), by)
  rt::wtab_set(NC_GUESS, rt::wtab_at(NC_GUESS_N, 5, 3), t.s)
  rt::wtab_set(NC_GUESS, rt::wtab_at(NC_GUESS_N, 5, 4), t.n)
  NC_GUESS_N = NC_GUESS_N + 1
}
pub nc_guess_of := fn(cs : usize) -> Option(Guess) {
  for k in 0..NC_GUESS_N {
    if rt::wtab_get(NC_GUESS, rt::wtab_at(k, 5, 0)) == cs {
      w := rt::wtab_get(NC_GUESS, rt::wtab_at(k, 5, 1))
      h := rt::wtab_get(NC_GUESS, rt::wtab_at(k, 5, 2))
      mut by : GuessBy = GuessBy.By(h)
      if h == 0 { by = GuessBy.AsWritten }
      if h == 1 { by = GuessBy.Unlike }
      return Option(Guess).Some(Guess(written = w, by = by, ts = rt::wtab_get(NC_GUESS, rt::wtab_at(k, 5, 3)), tn = rt::wtab_get(NC_GUESS, rt::wtab_at(k, 5, 4))))
    }
  }
  Option(Guess).None
}
## Where the function now being built makes a call that such a guess does not settle, and whether that is a function
## where a local has the name of a module-level value (`d_ovl_shared_name`).
mut NC_UNSETTLED : bool = false
mut NC_UNSETTLED_AT : usize = 0
mut NC_UNSETTLED_SHARED : bool = false
pub nc_unsettled_begin := fn() { NC_UNSETTLED = false }
pub nc_unsettled := fn(cs : usize, shared : bool) {
  NC_UNSETTLED = true
  NC_UNSETTLED_AT = cs
  NC_UNSETTLED_SHARED = shared
}
pub nc_unsettled_at := fn() -> Option(usize) { if NC_UNSETTLED { Option(usize).Some(NC_UNSETTLED_AT) } else { Option(usize).None } }
pub nc_unsettled_shared := fn() -> bool { NC_UNSETTLED and NC_UNSETTLED_SHARED }
## The source position of the call whose name is at `cs`, written in `d`: of the operator, when a rewrite made the
## name (`driver::d_idxop_call`), and of `d` itself when nothing says where that is.
pub nc_place := fn(d : Decl, cs : usize) -> usize {
  mut at := cs
  for _k in 0..4 { at = ast::span_origin(at) }
  if ast::span_is_synthetic(at) { d.name_start } else { at }
}
## Hand the functions made since the last call over to the program.
pub nc_drain := fn(in out decls : rt::Vec) {
  while NC_DONE < NC_N {
    np := rt::vec_push(decls, rt::wtab_get(NC_BASE, rt::wtab_at(NC_DONE, 4, 3)))
    NC_DONE = NC_DONE + 1
  }
}

## A receiver call `v.f(…)`: its callee is found by the receiver's type, which is not known here.
pub nc_is_receiver_call := fn(src : ptr(u8), cs : usize) -> bool {
  cs > 1 and str_at((src + cs - 1), 1) == "." and str_at((src + cs - 2), 1) != "."
}
## The declaration the callee `[cs, cs+cl)` is bound to in the calling module, bare or through a module path, or
## -1 when the name is bound to nothing there (the resolver's guess over all modules is not an answer).
pub nc_bound_callee := fn(decls : rt::Vec, cs : usize, cl : usize, src : ptr(u8)) -> i64 {
  if nc_is_receiver_call(src, cs) { return 0 - 1 }
  nc_bound_name(decls, cs, cl, src)
}
## `nc_bound_callee` of the name alone, whether or not a receiver stands before it.
nc_bound_name := fn(decls : rt::Vec, cs : usize, cl : usize, src : ptr(u8)) -> i64 {
  mut dv := decls
  ri := lower::resolve_callee_idx(ptr(dv), src, cs, cl, NC_MS, NC_ML)
  if ri < 0 { return ri }
  mut own := false
  if d_colon_pos(src, cs, cl) >= 0 { own = lower::qual_callee_in_head(ptr(dv), src, cs, cl, NC_MS, NC_ML, ri) }
  else { own = lower::bare_callee_own(ptr(dv), src, cs, cl, NC_MS, NC_ML, ri) }
  if own { ri } else { 0 - 1 }
}
## The function a call of `[cs, cs+cl)` in the calling module runs, one member of its overload set, or -1 when the name
## is no function's: what the name is bound to, else what a path through a type or a re-export leads to, else the
## prelude's function of the name, as the emitters resolve it.
pub nc_run_by_name := fn(decls : rt::Vec, cs : usize, cl : usize, src : ptr(u8)) -> i64 {
  bi := nc_bound_name(decls, cs, cl, src)
  if bi >= 0 { return bi }
  mut dv := decls
  hi := lower::qual_callee_by_hop(ptr(dv), src, cs, cl, NC_MS, NC_ML)
  if hi >= 0 { return hi }
  if d_colon_pos(src, cs, cl) < 0 and nc_names_value(decls, cs, cl, src) >= 0 { return 0 - 1 }
  ri := lower::resolve_callee_idx(ptr(dv), src, cs, cl, NC_MS, NC_ML)
  if ri >= 0 and d_colon_pos(src, cs, cl) < 0 and lower::callee_shadowed(ptr(dv), src, cs, cl, NC_MS, NC_ML, ri) { return 0 - 1 }
  ri
}
## The module-level value, or other name of a function, that `[cs, cs+cl)` is in the calling module, or -1.
pub nc_names_value := fn(decls : rt::Vec, cs : usize, cl : usize, src : ptr(u8)) -> i64 {
  t := d_span_tail(src, cs, cl)
  c := d_colon_pos(src, cs, cl)
  mut best : i64 = 0 - 1
  mut at : i64 = 0 - 1
  for i in 0..rt::vec_len(decls) {
    d := deref(decl_at(Decl, rt::vec_get(decls, i)))
    ## null-ok: a declaration of a type or an import has no value
    if not d.is_fn and unchecked bitcast(usize, d.value) != 0 and nc_same_text(src, d.name_start, d.name_len, t.s, t.n) {
      mut r : i64 = 0 - 1
      if c < 0 { r = lower::mod_anc_rank_from(src, d.mod_start, d.mod_len, NC_MS, NC_ML) }
      else if d_mod_seg_eq(src, d.mod_start, d.mod_len, cs, usize(c)) { r = 0 }
      if r > best { best = r ; at = i64(i) }
    }
  }
  at
}
## The declaration the driver is reading.
pub nc_here_decl := fn(decls : rt::Vec) -> Decl { deref(decl_at(Decl, rt::vec_get(decls, NC_AT))) }
## The index of the declaration the driver is reading.
pub nc_at := fn() -> usize { NC_AT }
## Make the declaration `at` the one the driver is reading and give back the one it was.
pub nc_go := fn(decls : rt::Vec, at : usize) -> usize {
  was := NC_AT
  d := deref(decl_at(Decl, rt::vec_get(decls, at)))
  nc_enter(at, d.mod_start, d.mod_len)
  was
}
## A local or a parameter of the calling function that a call names: its written type, 0/0 for none, its initializer,
## and does it keep the value it was made with?
pub LocalCallee := struct { ty : CSpan, init : Option(ptr(Expr)), fixed : bool }
## The one the callee `[cs, cs+cl)` of the call at the node `e` names.
pub nc_local_called := fn(decls : rt::Vec, e : ptr(Expr), cs : usize, cl : usize, src : ptr(u8)) -> Option(LocalCallee) {
  if not nc_local_callee(decls, e, cs, cl, src) { return Option(LocalCallee).None }
  d := deref(decl_at(Decl, rt::vec_get(decls, NC_AT)))
  l : lower::LocalName = nc_callee_name(d, e, cs, cl, src)
  if l.bound { return Option(LocalCallee).Some(LocalCallee(ty = CSpan(s = l.ts, n = l.tn), init = l.init, fixed = l.fixed)) }
  mut ty := CSpan(s = 0, n = 0)
  mut ph := d.params_head
  loop {
    match ph {
      Some(pq) => {
        pm := deref(param_p(pq))
        if nc_same_text(src, pm.ns, pm.nl, cs, cl) { ty = nc_param_type(pm, src) }
        ph = pm.next
      }
      None => { break }
    }
  }
  Option(LocalCallee).Some(LocalCallee(ty = ty, init = Option(ptr(Expr)).None, fixed = false))
}
## The index + 1 of the function a call of `[cs, cs+cl)` in the calling module is taken to run, or 0. A receiver call
## and a name bound to nothing here have the last function of the name in the program.
pub nc_callee := fn(decls : rt::Vec, cs : usize, cl : usize, src : ptr(u8)) -> usize {
  bi := nc_bound_callee(decls, cs, cl, src)
  if bi >= 0 { usize(bi) + 1 } else { d_find_fn_decl(cs, cl, decls, src) }
}
## May a call whose name is bound to `bi` here (`nc_bound_callee`) run the declaration `j`, one of that name? Only a
## member of the overload set of `bi`; with nothing bound, any.
pub nc_may_run := fn(decls : rt::Vec, bi : i64, j : usize, src : ptr(u8)) -> bool {
  if bi < 0 or usize(bi) == j { return true }
  nc_is_member(deref(decl_at(Decl, rt::vec_get(decls, j))), deref(decl_at(Decl, rt::vec_get(decls, usize(bi)))), src)
}
## Make `[ms, ms+ml)` the calling module and give back the one it was: a body copied from another module names things
## as that one does.
pub nc_swap_module := fn(ms : usize, ml : usize) -> CSpan {
  was := CSpan(s = NC_MS, n = NC_ML)
  NC_MS = ms
  NC_ML = ml
  was
}
## Is the callee `[cs, cs+cl)` of the call at the node `e` a local of the calling function: a parameter or a
## binding that hides the function of its name (Declarations §6.1)?
pub nc_local_callee := fn(decls : rt::Vec, e : ptr(Expr), cs : usize, cl : usize, src : ptr(u8)) -> bool {
  if NC_IN_DEFAULT or nc_is_receiver_call(src, cs) or d_colon_pos(src, cs, cl) >= 0 { return false }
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
  l : lower::LocalName = nc_callee_name(d, e, cs, cl, src)
  l.bound
}
## What the callee `[cs, cs+cl)` of the call at the node `e` is bound to in the body of `d`. The search is for an
## occurrence of the name as a variable, so the node stands as one while it runs.
nc_callee_name := fn(d : Decl, e : ptr(Expr), cs : usize, cl : usize, src : ptr(u8)) -> lower::LocalName {
  was : Expr = deref(e)
  ## unchecked-ok: an arena-owned Expr reached through a read-only link, put back below
  deref(unchecked bitcast(ptr(mut Expr), e)) = Expr.Var(cs, cl)
  l : lower::LocalName = lower::local_name(d.body_stmts, d.value, cs, cl, src)
  ## unchecked-ok: the same node
  deref(unchecked bitcast(ptr(mut Expr), e)) = was
  l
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

pub nc_param_of := fn(d : Decl, q : usize) -> Param {
  mut ph := d.params_head
  mut i : usize = 0
  while i < q {
    ph = deref(param_p(ast::param_at(ph, "named_call: a parameter past the list's end"))).next
    i += 1
  }
  mut pm := deref(param_p(ast::param_at(ph, "named_call: a parameter past the list's end")))
  ## a captured parameter may have been renamed (`capt::own_variables`); a call still writes the name it had
  w := ast::synth_stands_for(pm.ns, pm.nl)
  pm.ns = w.s
  pm.nl = w.n
  pm
}
## Is `pm` a type or a `comptime` parameter? Its argument is not evaluated at run time.
nc_is_static := fn(pm : Param, src : ptr(u8)) -> bool {
  str_at((src + pm.ts), pm.tl) == "type" or param_is_comptime(src, pm.ns)
}
pub nc_is_rest := fn(pm : Param, src : ptr(u8)) -> bool { pm.pmode == 3 or type_is_variadic_rest(src, pm.ts, pm.tl) }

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
pub nc_is_member := fn(d : Decl, r : Decl, src : ptr(u8)) -> bool {
  nc_is_value_fn(d, src) and nc_same_text(src, d.name_start, d.name_len, r.name_start, r.name_len) and d_mod_seg_eq(src, d.mod_start, d.mod_len, r.mod_start, r.mod_len)
}
## The member of the overload set of `di` that takes the written names (Functions §5.2). None does: `di`, whose
## refusal says why. Several do: any of them when they take the same names in the same order and the call
## writes them all, since the positional call is then one and its types choose; else `several` is true.
## `sure`: no other function can be the one the call runs, or each other one is completed alike.
pub Member := struct { i : usize, several : bool, sure : bool }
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
  Member(i = at, several = not one, sure = true)
}

## Is the function `di` one of several overloads, some of them generic? The twins and wasm take the first of these that
## could take the number of arguments, whatever they are.
pub nc_is_mixed := fn(decls : rt::Vec, di : usize, src : ptr(u8)) -> bool {
  r := deref(decl_at(Decl, rt::vec_get(decls, di)))
  mut n : usize = 0
  mut generic := false
  for i in 0..rt::vec_len(decls) {
    d := deref(decl_at(Decl, rt::vec_get(decls, i)))
    if nc_is_member(d, r, src) { n += 1 ; if d.is_generic { generic = true } }
  }
  n > 1 and generic
}
## Does the argument of a named call of `di` that is written `[ns, ns+nl) = …` stand for a type: is that parameter
## declared `: type`?
pub nc_names_type := fn(decls : rt::Vec, di : usize, nm : CSpan, src : ptr(u8)) -> bool {
  d := deref(decl_at(Decl, rt::vec_get(decls, di)))
  for q in 0..d.arity {
    pm := nc_param_of(d, q)
    if nc_same_text(src, pm.ns, pm.nl, nm.s, nm.n) { return str_at((src + pm.ts), pm.tl) == "type" }
  }
  false
}

## What an evaluation can show: nothing (`0`: a constant, a name that cannot change, the address of a name); a read,
## whose value depends on when it runs (`1`); an effect (`2`: a call, a `?`, a loop). A trap is not told apart from a
## read: two arguments that can only trap may trap in either order.
QUIET : usize = 0
READS : usize = 1
ACTS : usize = 2
nc_wider := fn(a : usize, b : usize) -> usize { if a > b { a } else { b } }
## Where an expression's names are looked up: in the function being rewritten, or, for a §5.1 default (`deflt`),
## among the module-level names of the module `[ms, ms+ml)`. `raw`: inside `unchecked`, where nothing is checked.
## `apart`: what runs beside the expression is a default, which reaches no local of the caller but through a pointer
## (a reference passed on does not outlive its call, Memory §5.3).
pub Names := struct { decls : rt::Vec, src : ptr(u8), na : ptr(mut rt::Arena), deflt : bool, ms : usize, ml : usize, raw : bool, apart : bool }
## The names of the function being rewritten.
pub nc_here := fn(decls : rt::Vec, na : ptr(mut rt::Arena), src : ptr(u8)) -> Names {
  Names(decls = decls, src = src, na = na, deflt = false, ms = NC_MS, ml = NC_ML, raw = false, apart = false)
}
## The module-level names of `[ms, ms+ml)`.
nc_names_of := fn(at : Names, ms : usize, ml : usize) -> Names {
  Names(decls = at.decls, src = at.src, na = at.na, deflt = true, ms = ms, ml = ml, raw = false, apart = false)
}
## A name's value, for as long as the call lasts: `fixed` when nothing can change it; `own` for a `mut` local whose
## address the function does not take. Its type is `[ts, ts+tn)`, or
## that of `init`, whose own names are those of the module `[ms, ms+ml)` when the name is a `global`. A type not
## known is 0/0 without an `init`. `top`: the value is between zero and that of `init` when `init` is not negative.
Named := struct { fixed : bool, own : bool, ts : usize, tn : usize, init : Option(ptr(Expr)), top : bool, below : bool, global : bool, ms : usize, ml : usize }
nc_unknown := fn(fixed : bool) -> Named { Named(fixed = fixed, own = false, ts = 0, tn = 0, init = Option(ptr(Expr)).None, top = false, below = false, global = false, ms = 0, ml = 0) }
nc_name := fn(vs : usize, vl : usize, at : Names) -> Named {
  mut z : Named = nc_unknown(false)
  if not at.deflt {
    f := deref(decl_at(Decl, rt::vec_get(at.decls, NC_AT)))
    l := lower::local_name(f.body_stmts, f.value, vs, vl, at.src)
    if not l.seen { return z }
    if l.bound { return Named(fixed = l.fixed, own = not l.fixed and not nc_addr_taken(at, vs, vl), ts = l.ts, tn = l.tn, init = l.init, top = l.top, below = l.below, global = false, ms = 0, ml = 0) }
    mut ph := f.params_head
    loop {
      match ph {
        Some(pq) => {
          pm := deref(param_p(pq))
          if nc_same_text(at.src, pm.ns, pm.nl, vs, vl) {
            t := nc_param_type(pm, at.src)
            z.fixed = pm.pmode == 0 or ast::param_is_array(pm) and not ast::param_array_by_place(pm)
            z.ts = t.s
            z.tn = t.n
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
      z.global = true
      z.ms = g.mod_start
      z.ml = g.mod_len
      ## null-ok: #1069 — a declaration may carry no value expression (`lower::named_value_through`)
      if unchecked bitcast(usize, g.value) != 0 { z.init = Option(ptr(Expr)).Some(g.value) ; z.top = true }
    }
  }
  z
}
## Does the text around the name `[vs, vs+vl)`, from the declaration before it to the one after, write `ptr(` and
## then the name, with blanks, comments, `mut` and more brackets between? The text of a string may answer yes.
nc_addr_taken := fn(at : Names, vs : usize, vl : usize) -> bool {
  src := at.src
  mut p : usize = 0
  mut end := ast::src_extent()
  ## a name the compiler made stands at no place of the text
  if vs >= end { return true }
  cnt := rt::vec_len(at.decls)
  for i in 0..cnt {
    d := deref(decl_at(Decl, rt::vec_get(at.decls, i))).name_start
    if d <= vs and d > p { p = d }
    if d > vs and d < end { end = d }
  }
  while p < end {
    mut hit := false
    if lower_ctx::slice_scan_has(src, end, p, "ptr") and not lower_layout::ll_ident_byte(src, p + 3) {
      mut q := nc_skip_blank(src, p + 3, end)
      if lower_ctx::slice_scan_has(src, end, q, "(") {
        loop {
          if lower_ctx::slice_scan_has(src, end, q, "(") { q = nc_skip_blank(src, q + 1, end) }
          else if lower_ctx::slice_scan_has(src, end, q, "mut") and not lower_layout::ll_ident_byte(src, q + 3) { q = nc_skip_blank(src, q + 3, end) }
          else { break }
        }
        hit = lower_ctx::slice_scan_has(src, end, q, str_at((src + vs), vl)) and not lower_layout::ll_ident_byte(src, q + vl)
      }
    }
    if hit { return true }
    p += 1
  }
  false
}
pub nc_skip_blank := fn(src : ptr(u8), from : usize, end : usize) -> usize {
  mut q := from
  loop {
    if lower_ctx::slice_scan_ws(src, end, q) { q += 1 }
    else if lower_ctx::slice_scan_has(src, end, q, "#") { while q < end and str_at((src + q), 1) != "\n" { q += 1 } }
    else { break }
  }
  q
}
## The whole type of the parameter `pm`. An array's or a tuple's is recorded by its element, and one with type
## arguments (`Option(u64)`) without them, so these are read from the source, up to the bracket that closes them.
pub nc_param_type := fn(pm : Param, src : ptr(u8)) -> CSpan {
  if not ast::param_is_array(pm) {
    e := pm.ts + pm.tl
    if pm.tl == 0 or e >= ast::src_extent() or str_at((src + e), 1) != "(" or str_at((src + pm.ts), pm.tl) == "ptr" { return CSpan(s = pm.ts, n = pm.tl) }
    c := nc_closing(src, e)
    if c == 0 { return CSpan(s = pm.ts, n = pm.tl) }
    return CSpan(s = pm.ts, n = c - pm.ts)
  }
  mut i := pm.ns + pm.nl
  loop {
    c := str_at((src + i), 1)
    if c == "[" or c == "(" { break }
    if c != ":" and c != " " and c != "\n" and c != "\t" { return CSpan(s = 0, n = 0) }
    i += 1
  }
  e := nc_closing(src, i)
  if e == 0 { return CSpan(s = 0, n = 0) }
  CSpan(s = i, n = e - i)
}
## The place after the bracket that closes the one at `at`, 0 where the text ends before it.
nc_closing := fn(src : ptr(u8), at : usize) -> usize {
  mut i := at
  mut depth : usize = 0
  loop {
    c := str_at((src + i), 1)
    if c == "" { return 0 }
    if c == "[" or c == "(" { depth += 1 }
    if c == "]" or c == ")" { depth -= 1 }
    i += 1
    if depth == 0 { break }
  }
  i
}

## What kind of value an expression has, as far as the order of two of them asks.
pub Kind := enum {
  ## not known, or a type nothing below asks about
  KNone,
  ## a number whose literal takes the type of its place
  KLit,
  ## an integer, a `char` or a bit block: its bytes, and is it signed
  KInt(usize, bool),
  KBool,
  KFloat,
  ## a pointer, or an enum none of whose variants has a payload
  KWord,
  ## `str`, `[T]` or `Slice(T)`: the pointer and the length, not what they reach
  KView,
  ## a struct, an array or a tuple, by its type
  KType(usize, usize),
  ## an array or a tuple, by its literal; the literal's names are a module's (`KElems.2`, `.3`, `.4`) or local
  KElems(ptr(Expr), bool, usize, usize),
}
nc_kind_none := fn() -> Kind { Kind.KNone }
## A scalar: compared, combined and converted by the built-in operators unless the program defines its own.
nc_is_scalar := fn(k : Kind) -> bool {
  match k {
    Kind::KLit | Kind::KInt | Kind::KBool | Kind::KFloat | Kind::KWord => { true }
    Kind::KNone | Kind::KView | Kind::KType | Kind::KElems => { false }
  }
}
nc_is_float := fn(k : Kind) -> bool {
  match k {
    Kind::KFloat => { true }
    Kind::KNone | Kind::KLit | Kind::KInt | Kind::KBool | Kind::KWord | Kind::KView | Kind::KType | Kind::KElems => { false }
  }
}
## Does the type `[ts, ts+tn)` hold its elements itself: `[T; N]` or a tuple, and not the slice `[T]`?
pub nc_type_is_array := fn(src : ptr(u8), ts : usize, tn : usize) -> bool {
  if tn < 2 { return false }
  if str_at((src + ts), 1) == "(" { return true }
  nc_length_at(src, ts, tn) != 0
}
## Where the `;` of the array type `[T; N]` stands in it, or 0 for any other type.
pub nc_length_at := fn(src : ptr(u8), ts : usize, tn : usize) -> usize {
  if tn < 2 or str_at((src + ts), 1) != "[" { return 0 }
  mut depth : usize = 0
  for i in 0..tn {
    k := str_at((src + ts + i), 1)
    if k == "[" or k == "(" { depth += 1 }
    if (k == "]" or k == ")") and depth > 0 { depth -= 1 }
    if k == ";" and depth == 1 { return i }
  }
  0
}
## The type of element `k` of the array or tuple type `[ts, ts+tn)`.
pub nc_elem_type := fn(src : ptr(u8), ts : usize, tn : usize, k : usize) -> CSpan {
  if str_at((src + ts), 1) == "(" {
    c := lower_layout::typearg_at(src, ts, 0, k)
    return CSpan(s = c.s, n = c.n)
  }
  mut s := ts + 1
  mut e := ts + nc_length_at(src, ts, tn)
  while s < e and str_at((src + s), 1) == " " { s += 1 }
  while e > s and str_at((src + e - 1), 1) == " " { e -= 1 }
  if e <= s { return CSpan(s = 0, n = 0) }
  CSpan(s = s, n = e - s)
}
pub nc_type_kind := fn(ts : usize, tn : usize, at : Names, depth : usize) -> Kind {
  if tn == 0 or depth > 8 { return Kind.KNone }
  src := at.src
  nm := str_at((src + ts), tn)
  if nm == "bool" { return Kind.KBool }
  if nm == "f64" or nm == "f32" { return Kind.KFloat }
  if nm == "str" { return Kind.KView }
  if nm == "char" { return Kind.KInt(4, false) }
  if lower_layout::scalar_name_is_int_conv(nm) { return Kind.KInt(nc_int_bytes(nm), lower_layout::scalar_name_is_signed(src, ts, tn)) }
  if nm == "bits8" or nm == "bits16" or nm == "bits32" or nm == "bits64" { return Kind.KInt(nc_int_bytes(nm), false) }
  if nm == "ptr" or tn > 4 and str_at((src + ts), 4) == "ptr(" { return Kind.KWord }
  c := str_at((src + ts), 1)
  if c == "(" { return Kind.KType(ts, tn) }
  if c == "[" { if nc_type_is_array(src, ts, tn) { return Kind.KType(ts, tn) } ; return Kind.KView }
  mut dv := at.decls
  if lower_layout::struct_decl_of(ptr(dv), src, ts, tn) >= 0 { return Kind.KType(ts, tn) }
  ei := lower_layout::enum_decl_of(ptr(dv), src, ts, tn)
  if ei >= 0 { if nc_has_payload(deref(decl_at(Decl, rt::vec_get(at.decls, usize(ei))))) { return Kind.KNone } ; return Kind.KWord }
  ## a brand is its underlying type, unless a conversion the program declares may run at `T(v)` (Types §4.6)
  b := lower_layout::brand_underlying(ptr(dv), src, ts, tn)
  if b.n != 0 { if nc_has_convert(at.decls, src) { return Kind.KWord } ; return nc_type_kind(b.s, b.n, at, depth + 1) }
  u := lower_layout::targ_unalias(ptr(dv), src, ts, tn)
  if u.s == ts {
    ## the whole name: `SliceP` is another type
    h := lower_layout::base_type_name(src, u.s, u.n)
    if str_at((src + h.s), h.n) == "Slice" { return Kind.KView }
    return Kind.KNone
  }
  nc_type_kind(u.s, u.n, at, depth + 1)
}
nc_int_bytes := fn(nm : str) -> usize {
  if nm == "u8" or nm == "i8" or nm == "bits8" { return 1 }
  if nm == "u16" or nm == "i16" or nm == "bits16" { return 2 }
  if nm == "u32" or nm == "i32" or nm == "bits32" { return 4 }
  8
}
nc_has_payload := fn(d : Decl) -> bool {
  mut f := d.fields_head
  loop { match f { Some(fq) => { fd := deref(ast::fld_p(fq)) ; if fd.arity != 0 or fd.tl != 0 { return true } ; f = fd.next }; None => { break } } }
  false
}
nc_has_convert := fn(decls : rt::Vec, src : ptr(u8)) -> bool {
  cnt := rt::vec_len(decls)
  for i in 0..cnt { if nc_is_convert(deref(decl_at(Decl, rt::vec_get(decls, i))), src) { return true } }
  false
}
## Is `d` a `@convert` of the program? The library's own, to `char`, is not counted: it has no effect.
nc_is_convert := fn(d : Decl, src : ptr(u8)) -> bool {
  d.is_fn and d.name_len != 0 and lower::fn_is_convert(src, d.name_start, d.name_len) and not sema::sema_module_is_lib(src, d.mod_start, d.mod_len)
}
## The kind of the value of `e`. A name is followed to its initialiser, at most `depth` 16 deep.
pub nc_kind := fn(e : ptr(Expr), at : Names, depth : usize) -> Kind {
  if depth > 16 { return Kind.KNone }
  match deref(e) {
    Expr::Num => { Kind.KLit }
    Expr::BoolLit => { Kind.KBool }
    Expr::FloatLit => { Kind.KFloat }
    Expr::StrLit | Expr::Slice => { Kind.KView }
    Expr::AddrOf => { Kind.KWord }
    Expr::ArrayLit => { Kind.KElems(e, at.deflt, at.ms, at.ml) }
    Expr::Var(vs, vl) => {
      n : Named = nc_name(vs, vl, at)
      if n.tn != 0 { return nc_type_kind(n.ts, n.tn, at, 0) }
      match n.init {
        Some(v) => {
          if n.global { return nc_kind(v, nc_names_of(at, n.ms, n.ml), depth + 1) }
          nc_kind(v, at, depth + 1)
        }
        None => { nc_kind_none() }
      }
    }
    Expr::Field(b, fs, fl) => {
      k : Kind = nc_kind(b, at, depth + 1)
      match k {
        Kind::KView => { if str_at((at.src + fs), fl) == "len" { Kind.KInt(8, false) } else { Kind.KWord } }
        Kind::KType(ts, tn) => {
          mut dv := at.decls
          if lower_layout::struct_decl_of(ptr(dv), at.src, ts, tn) < 0 { return Kind.KNone }
          t := lower::field_type_span(ptr(dv), at.src, ts, tn, fs, fl, deref(at.na))
          nc_type_kind(t.s, t.n, at, 0)
        }
        Kind::KNone | Kind::KLit | Kind::KInt | Kind::KBool | Kind::KFloat | Kind::KWord | Kind::KElems => { nc_kind_none() }
      }
    }
    Expr::Index(b, ix) => {
      j : Option(usize) = nc_number(ix)
      mut p : usize = 0
      match j { Some(v) => { p = v }; None => { return Kind.KNone } }
      k : Kind = nc_kind(b, at, depth + 1)
      match k {
        Kind::KType(ts0, tn0) => {
          t := nc_array_type(ts0, tn0, at)
          if t.n == 0 { return Kind.KNone }
          et := nc_elem_type(at.src, t.s, t.n, p)
          nc_type_kind(et.s, et.n, at, 0)
        }
        Kind::KElems(lit, gl, ms, ml) => {
          el : Option(ptr(Expr)) = nc_elem_of(lit, p)
          match el {
            Some(v) => { if gl { nc_kind(v, nc_names_of(at, ms, ml), depth + 1) } else { nc_kind(v, at, depth + 1) } }
            None => { nc_kind_none() }
          }
        }
        Kind::KNone | Kind::KLit | Kind::KInt | Kind::KBool | Kind::KFloat | Kind::KWord | Kind::KView => { nc_kind_none() }
      }
    }
    Expr::StructLit(cs, cl, _n, _h) => { if nc_names_a_function(at.decls, cs, cl, at.src) { nc_kind_none() } else { nc_type_kind(cs, cl, at, 0) } }
    Expr::EnumLit(es, el, _vs, _vl, _n, _h) => { nc_type_kind(es, el, at, 0) }
    ## of a program's own operator the result is not known; of a built-in one it is the operands'
    Expr::Bin(op, l, r) => {
      if nc_is_compare(op) or nc_is_logic(op) { return Kind.KBool }
      a : Kind = nc_scalar_kind(l, at, depth)
      match a {
        Kind::KLit => { nc_scalar_kind(r, at, depth) }
        Kind::KNone | Kind::KInt | Kind::KBool | Kind::KFloat | Kind::KWord | Kind::KView | Kind::KType | Kind::KElems => { a }
      }
    }
    Expr::If(_c, t, f) => {
      a : Kind = nc_kind(t, at, depth + 1)
      match a {
        Kind::KLit => { nc_kind(f, at, depth + 1) }
        Kind::KNone | Kind::KInt | Kind::KBool | Kind::KFloat | Kind::KWord | Kind::KView | Kind::KType | Kind::KElems => { a }
      }
    }
    Expr::Unchecked(inner) => { nc_kind(inner, at, depth + 1) }
    Expr::Bitcast(_i, ts, tn) => { nc_type_kind(ts, tn, at, 0) }
    Expr::Call(cs, cl, _n, _h) => {
      if nc_is_conversion(e, cs, cl, at) { return nc_type_kind(cs, cl, at, 0) }
      if nc_is_layout_query(cs, cl, at) { return Kind.KInt(8, false) }
      t := nc_call_type(e, cs, cl, at)
      nc_type_kind(t.s, t.n, at, 0)
    }
    Expr::CompField | Expr::Lambda | Expr::FnRef | Expr::Deref | Expr::Match | Expr::Try | Expr::Loop => { nc_kind_none() }
  }
}
nc_scalar_kind := fn(e : ptr(Expr), at : Names, depth : usize) -> Kind {
  k : Kind = nc_kind(e, at, depth + 1)
  if nc_is_scalar(k) { k } else { nc_kind_none() }
}
## The array or tuple type that `[ts, ts+tn)` is, through an alias; 0/0 for a struct.
nc_array_type := fn(ts : usize, tn : usize, at : Names) -> CSpan {
  if nc_type_is_array(at.src, ts, tn) { CSpan(s = ts, n = tn) } else { CSpan(s = 0, n = 0) }
}
## The declared result of the call of `[cs, cs+cl)`, or 0/0: not a generic callee's, nor that of an overload set
## whose members return different types, nor a brand's constructor's, which is the brand.
nc_result_type := fn(cs : usize, cl : usize, at : Names) -> CSpan {
  none := CSpan(s = 0, n = 0)
  mut dv := at.decls
  if lower_layout::brand_underlying(ptr(dv), at.src, cs, cl).n != 0 { return CSpan(s = cs, n = cl) }
  was := nc_swap_module(at.ms, at.ml)
  ci := nc_bound_callee(at.decls, cs, cl, at.src)
  back := nc_swap_module(was.s, was.n)
  if ci < 0 { return none }
  d := deref(decl_at(Decl, rt::vec_get(at.decls, usize(ci))))
  if d.is_generic { return none }
  cnt := rt::vec_len(at.decls)
  for i in 0..cnt {
    o := deref(decl_at(Decl, rt::vec_get(at.decls, i)))
    if o.name_len == d.name_len and nc_is_member(o, d, at.src) and not nc_same_text(at.src, o.ret_ts, o.ret_tl, d.ret_ts, d.ret_tl) { return none }
  }
  CSpan(s = d.ret_ts, n = d.ret_tl)
}
## The declared result of the call `e` of `[cs, cs+cl)`: of the local closure of that name, where one hides the
## function (Declarations §6.1), else `nc_result_type`.
nc_call_type := fn(e : ptr(Expr), cs : usize, cl : usize, at : Names) -> CSpan {
  if at.deflt or not nc_local_callee(at.decls, e, cs, cl, at.src) { return nc_result_type(cs, cl, at) }
  nc_closure_type(e, cs, cl, at.decls, at.src)
}
## The result type written on the closure that the callee `[cs, cs+cl)` of the call `e`, a local, is bound to, or 0/0.
pub nc_closure_type := fn(e : ptr(Expr), cs : usize, cl : usize, decls : rt::Vec, src : ptr(u8)) -> CSpan {
  l : lower::LocalName = nc_callee_name(deref(decl_at(Decl, rt::vec_get(decls, NC_AT))), e, cs, cl, src)
  match l.init {
    Some(v) => {
      match deref(v) {
        Expr::Lambda(_f, _p, rts, rtl, _b, _v) => { CSpan(s = rts, n = rtl) }
        Expr::Num | Expr::BoolLit | Expr::StrLit | Expr::FloatLit | Expr::CompField | Expr::FnRef | Expr::Var | Expr::Bin
          | Expr::If | Expr::Unchecked | Expr::Bitcast | Expr::Field | Expr::Deref | Expr::Index | Expr::Slice | Expr::AddrOf
          | Expr::StructLit | Expr::EnumLit | Expr::ArrayLit | Expr::Call | Expr::Match | Expr::Try | Expr::Loop => { CSpan(s = 0, n = 0) }
      }
    }
    None => { CSpan(s = 0, n = 0) }
  }
}
## The type of the value of `e` as the program writes it: at the name it is read from, on the function it calls, in
## its literal (a generic type's without its arguments). 0/0 where no declaration shows it; `nc_kind` may still tell.
pub nc_type_as_written := fn(e : ptr(Expr), at : Names, depth : usize) -> CSpan {
  none := CSpan(s = 0, n = 0)
  if depth > 16 { return none }
  match deref(e) {
    Expr::Var(vs, vl) => {
      n : Named = nc_name(vs, vl, at)
      if n.tn != 0 { return CSpan(s = n.ts, n = n.tn) }
      match n.init {
        Some(v) => { if n.global { nc_type_as_written(v, nc_names_of(at, n.ms, n.ml), depth + 1) } else { nc_type_as_written(v, at, depth + 1) } }
        None => { none }
      }
    }
    Expr::StructLit(cs, cl, _n, _h) => { if nc_names_a_function(at.decls, cs, cl, at.src) { none } else { CSpan(s = cs, n = cl) } }
    Expr::EnumLit(es, el, _vs, _vl, _n, _h) => { CSpan(s = es, n = el) }
    Expr::Call(cs, cl, _n, _h) => { if nc_is_conversion(e, cs, cl, at) { CSpan(s = cs, n = cl) } else { nc_call_type(e, cs, cl, at) } }
    Expr::Bitcast(_i, ts, tn) => { CSpan(s = ts, n = tn) }
    Expr::Unchecked(inner) => { nc_type_as_written(inner, at, depth + 1) }
    Expr::Index(b, _ix) => { nc_item_type(b, at, depth + 1) }
    Expr::Field(b, fs, fl) => {
      t := nc_type_as_written(b, at, depth + 1)
      mut dv := at.decls
      if t.n == 0 or lower_layout::struct_decl_of(ptr(dv), at.src, t.s, t.n) < 0 { return none }
      f := lower::field_type_span(ptr(dv), at.src, t.s, t.n, fs, fl, deref(at.na))
      CSpan(s = f.s, n = f.n)
    }
    Expr::Num | Expr::BoolLit | Expr::StrLit | Expr::FloatLit | Expr::CompField | Expr::Lambda | Expr::FnRef | Expr::Bin
      | Expr::If | Expr::Deref | Expr::Slice | Expr::AddrOf | Expr::ArrayLit | Expr::Match | Expr::Try | Expr::Loop => { none }
  }
}
## What is shown of the type of a value: that it is the number of a literal alone, which takes the type of what stands
## beside it and else is an `i64` or an `f64`; its type as written somewhere; nothing.
Shown := enum { ShNone, ShInt, ShFloat, ShType(CSpan) }
sh_none := fn() -> Shown { Shown.ShNone }
## The type `t`, unless it is empty or names a type parameter of the function being rewritten.
sh_type := fn(t : CSpan, at : Names) -> Shown {
  if t.n == 0 or nc_is_open(t, at) { return Shown.ShNone }
  Shown.ShType(t)
}
## Does the type written `t` name a type parameter of the function being rewritten?
pub nc_is_open := fn(t : CSpan, at : Names) -> bool { nc_mentions(deref(decl_at(Decl, rt::vec_get(at.decls, NC_AT))), t, at.src) }
## Is a type parameter of the function `d` in the type written `t`?
nc_mentions := fn(d : Decl, t : CSpan, src : ptr(u8)) -> bool {
  mut i := t.s
  e := t.s + t.n
  while i < e {
    if not lower_layout::ll_ident_byte(src, i) { i += 1 }
    else {
      s := i
      while i < e and lower_layout::ll_ident_byte(src, i) { i += 1 }
      for q in 0..d.arity {
        pm := nc_param_of(d, q)
        if str_at((src + pm.ts), pm.tl) == "type" and nc_same_text(src, pm.ns, pm.nl, s, i - s) { return true }
      }
    }
  }
  false
}
## The type of a value that is either `a` or `b`, or of an operation on both.
sh_both := fn(a : Shown, b : Shown, at : Names) -> Shown {
  match a {
    Shown::ShNone => { sh_none() }
    Shown::ShInt => {
      match b {
        Shown::ShInt => { b }
        Shown::ShType(t) => { k : Kind = nc_type_kind(t.s, t.n, at, 0) ; if nc_is_int(k) { b } else { sh_none() } }
        Shown::ShNone | Shown::ShFloat => { sh_none() }
      }
    }
    Shown::ShFloat => {
      match b {
        Shown::ShFloat => { b }
        Shown::ShType(t) => { k : Kind = nc_type_kind(t.s, t.n, at, 0) ; if nc_is_float(k) { b } else { sh_none() } }
        Shown::ShNone | Shown::ShInt => { sh_none() }
      }
    }
    Shown::ShType(x) => {
      match b {
        Shown::ShType(y) => {
          mut dv := at.decls
          if lower_layout::targ_same(ptr(dv), at.src, x.s, x.n, y.s, y.n) { a } else { sh_none() }
        }
        Shown::ShInt | Shown::ShFloat => { sh_both(b, a, at) }
        Shown::ShNone => { sh_none() }
      }
    }
  }
}
nc_is_int := fn(k : Kind) -> bool {
  match k {
    Kind::KInt => { true }
    Kind::KNone | Kind::KLit | Kind::KBool | Kind::KFloat | Kind::KWord | Kind::KView | Kind::KType | Kind::KElems => { false }
  }
}
## The scalar type `nm`, as a name that is not in the source.
pub nc_spelled := fn(nm : str, at : Names) -> CSpan {
  mut n : usize = 0
  ## unchecked-ok: the source base, which a synthesized name's span is relative to (`d_iterfor_name`)
  s := d_iterfor_lit(at.na, unchecked bitcast(usize, at.src), nm, ptr(mut n))
  CSpan(s = s, n = n)
}
## Is `e` a number with no type of its own, which an integer of any type takes?
pub nc_is_literal := fn(e : ptr(Expr), at : Names) -> bool {
  r : Shown = nc_shown(e, at, 0)
  match r { Shown::ShInt => { true }; Shown::ShNone => { false }; Shown::ShFloat => { false }; Shown::ShType(_t) => { false } }
}
## The type of the value of `e`: written, or that of the literals it is made of. 0/0 where nothing read here shows it.
## Every value `e` can have is asked: both branches, each arm, each `break`, each element.
pub nc_value_type := fn(e : ptr(Expr), at : Names) -> CSpan {
  r : Shown = nc_shown(e, at, 0)
  match r {
    Shown::ShNone => { CSpan(s = 0, n = 0) }
    Shown::ShInt => { nc_spelled("i64", at) }
    Shown::ShFloat => { nc_spelled("f64", at) }
    Shown::ShType(t) => { t }
  }
}
nc_shown := fn(e : ptr(Expr), at : Names, depth : usize) -> Shown {
  ## null-ok: #1069 — an arm with a statement body carries a null value expression (ast.al)
  if depth > 24 or unchecked bitcast(usize, e) == 0 { return sh_none() }
  d := depth + 1
  match deref(e) {
    Expr::Num => { Shown.ShInt }
    Expr::FloatLit => { Shown.ShFloat }
    Expr::BoolLit => { Shown.ShType(nc_spelled("bool", at)) }
    Expr::StrLit => { Shown.ShType(nc_spelled("str", at)) }
    Expr::Var(vs, vl) => {
      n : Named = nc_name(vs, vl, at)
      if n.tn != 0 { return sh_type(CSpan(s = n.ts, n = n.tn), at) }
      match n.init {
        Some(v) => { if n.global { nc_shown(v, nc_names_of(at, n.ms, n.ml), d) } else { nc_shown(v, at, d) } }
        None => { sh_none() }
      }
    }
    Expr::Unchecked(inner) => { nc_shown(inner, at, d) }
    Expr::Bitcast(_i, ts, tn) => { sh_type(CSpan(s = ts, n = tn), at) }
    Expr::StructLit | Expr::EnumLit => { sh_type(nc_literal_type(e, at), at) }
    Expr::Bin(op, l, r) => {
      if nc_is_compare(op) or nc_is_logic(op) { return Shown.ShType(nc_spelled("bool", at)) }
      a : Shown = nc_shown(l, at, d)
      b : Shown = nc_shown(r, at, d)
      ## `-x` is read as `0 - x`, whose type is that of `x`
      if op == 17 and nc_is_zero(l) and sh_is_number(b, at) { return b }
      t : Shown = sh_both(a, b, at)
      if sh_is_number(t, at) { t } else { sh_none() }
    }
    Expr::If(_c, th, el) => {
      a : Shown = nc_shown(th, at, d)
      b : Shown = nc_shown(el, at, d)
      sh_both(a, b, at)
    }
    Expr::Match(_sc, ah) => { nc_arms_shown(ah, at, d) }
    Expr::Loop(b) => {
      r : Option(Shown) = nc_breaks_shown(b, 0, Option(Shown).None, at, d)
      match r { Some(x) => { x }; None => { sh_none() } }
    }
    Expr::Index(b, ix) => { nc_element_shown(b, ix, at, d) }
    Expr::Field(b, fs, fl) => {
      t := sh_span(nc_shown(b, at, d))
      if t.n == 0 { return sh_none() }
      k : Kind = nc_type_kind(t.s, t.n, at, 0)
      match k {
        Kind::KView => { if str_at((at.src + fs), fl) == "len" { Shown.ShType(nc_spelled("usize", at)) } else { sh_none() } }
        Kind::KType => {
          mut dv := at.decls
          if lower_layout::struct_decl_of(ptr(dv), at.src, t.s, t.n) < 0 { return sh_none() }
          f := lower::field_type_span(ptr(dv), at.src, t.s, t.n, fs, fl, deref(at.na))
          sh_type(CSpan(s = f.s, n = f.n), at)
        }
        Kind::KNone | Kind::KLit | Kind::KInt | Kind::KBool | Kind::KFloat | Kind::KWord | Kind::KElems => { sh_none() }
      }
    }
    Expr::Deref(p) => { nc_pointee_shown(p, at, d) }
    Expr::Try(o) => {
      t0 := sh_span(nc_shown(o, at, d))
      if t0.n == 0 { return sh_none() }
      mut dv := at.decls
      t := lower_layout::targ_unalias(ptr(dv), at.src, t0.s, t0.n)
      h := lower_layout::base_type_name(at.src, t.s, t.n)
      nm := str_at((at.src + h.s), h.n)
      if h.n == t.n or nm != "Option" and nm != "Result" { return sh_none() }
      a := lower_layout::typearg_at(at.src, h.s, h.n, 0)
      sh_type(CSpan(s = a.s, n = a.n), at)
    }
    Expr::Call(cs, cl, na, ah) => {
      if nc_is_layout_query(cs, cl, at) { return Shown.ShType(nc_spelled("usize", at)) }
      w := nc_type_as_written(e, at, 0)
      if w.n != 0 { return sh_type(w, at) }
      nc_generic_shown(e, cs, cl, ah, at, d)
    }
    Expr::CompField | Expr::Lambda | Expr::FnRef | Expr::Slice | Expr::AddrOf | Expr::ArrayLit => { sh_none() }
  }
}
nc_is_zero := fn(e : ptr(Expr)) -> bool {
  match deref(e) {
    Expr::Num(v, _s, _n) => { v == 0 }
    Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit | Expr::Field
      | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try
      | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef
      | Expr::Bitcast | Expr::Loop => { false }
  }
}
## The written type of a struct or an enum literal. Not of a generic one, whose type arguments are not in it.
nc_literal_type := fn(e : ptr(Expr), at : Names) -> CSpan {
  t := nc_type_as_written(e, at, 0)
  if t.n == 0 { return t }
  mut dv := at.decls
  h := lower_layout::base_type_name(at.src, t.s, t.n)
  mut di := lower_layout::struct_decl_of(ptr(dv), at.src, h.s, h.n)
  if di < 0 { di = lower_layout::enum_decl_of(ptr(dv), at.src, h.s, h.n) }
  if di < 0 or h.n == t.n and deref(decl_at(Decl, rt::vec_get(at.decls, usize(di)))).is_generic { return CSpan(s = 0, n = 0) }
  t
}
sh_span := fn(r : Shown) -> CSpan {
  match r {
    Shown::ShType(t) => { t }
    Shown::ShNone => { CSpan(s = 0, n = 0) }
    Shown::ShInt => { CSpan(s = 0, n = 0) }
    Shown::ShFloat => { CSpan(s = 0, n = 0) }
  }
}
sh_is_number := fn(r : Shown, at : Names) -> bool {
  match r {
    Shown::ShInt | Shown::ShFloat => { true }
    Shown::ShType(t) => { k : Kind = nc_type_kind(t.s, t.n, at, 0) ; nc_is_int(k) or nc_is_float(k) }
    Shown::ShNone => { false }
  }
}
sh_join := fn(was : Option(Shown), x : Shown, at : Names) -> Option(Shown) {
  match was {
    Some(w) => { Option(Shown).Some(sh_both(w, x, at)) }
    None => { Option(Shown).Some(x) }
  }
}
nc_arms_shown := fn(ah : Option(ptr(mut Arm)), at : Names, depth : usize) -> Shown {
  mut r : Option(Shown) = Option(Shown).None
  mut arm := ah
  loop {
    match arm {
      Some(aq) => {
        am := deref(ast::arm_p(aq))
        r = sh_join(r, nc_shown(am.body, at, depth), at)
        arm = am.next
      }
      None => { break }
    }
  }
  match r { Some(x) => { x }; None => { sh_none() } }
}
## `was` joined with what every `break` of the loop `out` loops around the statements `head` gives it.
nc_breaks_shown := fn(head : Option(ptr(mut Stmt)), out : usize, was : Option(Shown), at : Names, depth : usize) -> Option(Shown) {
  mut r : Option(Shown) = was
  mut st := head
  loop {
    match st {
      Some(sq) => {
        match deref(ast::stmt_p(Stmt, sq)) {
          Stmt::Break(e, bd, _nx) => { if bd == out { r = sh_join(r, nc_shown(e, at, depth), at) } }
          Stmt::If(_c, th, el, _nx) => { r = nc_breaks_shown(el, out, nc_breaks_shown(th, out, r, at, depth), at, depth) }
          Stmt::CompIf(_c, th, el, _nx) => { r = nc_breaks_shown(el, out, nc_breaks_shown(th, out, r, at, depth), at, depth) }
          Stmt::While(_c, b, _nx) => { r = nc_breaks_shown(b, out + 1, r, at, depth) }
          Stmt::For(_s, _n, _lo, _hi, b, _nx) => { r = nc_breaks_shown(b, out + 1, r, at, depth) }
          Stmt::Loop(b, _nx) => { r = nc_breaks_shown(b, out + 1, r, at, depth) }
          Stmt::Unchecked(b, _nx) => { r = nc_breaks_shown(b, out, r, at, depth) }
          Stmt::AllocWith(_a, b, _nx) => { r = nc_breaks_shown(b, out, r, at, depth) }
          Stmt::Match(_sc, ah, _nx) => {
            mut arm := ah
            loop {
              match arm {
                Some(aq) => { am := deref(ast::arm_p(aq)) ; r = nc_breaks_shown(am.body_stmts, out, r, at, depth) ; arm = am.next }
                None => { break }
              }
            }
          }
          ## a body the compiler unrolls: what its `break` means is not read here
          Stmt::CompFor | Stmt::CompMatch | Stmt::CompForRange => { r = Option(Shown).Some(sh_none()) }
          Stmt::Assign | Stmt::FieldAssign | Stmt::Return | Stmt::DerefAssign | Stmt::IndexAssign | Stmt::IndexFieldAssign
            | Stmt::FieldPathAssign | Stmt::Continue | Stmt::ExprStmt => {}
        }
        st = ast::stmt_next(sq)
      }
      None => { break }
    }
  }
  r
}
## The type of the element `ix` of `b`. Those of a tuple differ, so there `ix` must be a number.
nc_element_shown := fn(b : ptr(Expr), ix : ptr(Expr), at : Names, depth : usize) -> Shown {
  k : Kind = nc_kind(b, at, 0)
  match k {
    Kind::KElems(lit, gl, ms, ml) => {
      mut here := at
      if gl { here = nc_names_of(at, ms, ml) }
      return nc_elems_shown(d_expr_elems(lit), here, depth)
    }
    Kind::KNone | Kind::KLit | Kind::KInt | Kind::KBool | Kind::KFloat | Kind::KWord | Kind::KView | Kind::KType => {}
  }
  w := sh_span(nc_shown(b, at, depth))
  if w.n == 0 { return sh_none() }
  mut dv := at.decls
  t := lower_layout::targ_unalias(ptr(dv), at.src, w.s, w.n)
  if str_at((at.src + t.s), 1) == "(" {
    j : Option(usize) = nc_number(ix)
    return match j { Some(p) => { sh_type(nc_elem_type(at.src, t.s, t.n, p), at) }; None => { sh_none() } }
  }
  sh_type(nc_item_in(CSpan(s = t.s, n = t.n), at), at)
}
nc_elems_shown := fn(head : Option(ptr(mut Arg)), at : Names, depth : usize) -> Shown {
  mut r : Option(Shown) = Option(Shown).None
  mut g := head
  loop {
    match g {
      Some(gq) => { ga := deref(arg_p(gq)) ; r = sh_join(r, nc_shown(ga.e, at, depth), at) ; g = ga.next }
      None => { break }
    }
  }
  match r { Some(x) => { x }; None => { sh_none() } }
}
## The type of what the pointer `p` points to.
nc_pointee_shown := fn(p : ptr(Expr), at : Names, depth : usize) -> Shown {
  match deref(p) {
    Expr::AddrOf(x) => { return nc_shown(x, at, depth) }
    Expr::Var(vs, vl) => {
      n : Named = nc_name(vs, vl, at)
      if n.tn == 0 {
        return match n.init {
          Some(v) => { if n.global or depth > 24 { sh_none() } else { nc_pointee_shown(v, at, depth + 1) } }
          None => { sh_none() }
        }
      }
    }
    Expr::Num | Expr::BoolLit | Expr::StrLit | Expr::FloatLit | Expr::CompField | Expr::Lambda | Expr::FnRef | Expr::Bin
      | Expr::If | Expr::Unchecked | Expr::Bitcast | Expr::Field | Expr::Deref | Expr::Index | Expr::Slice | Expr::StructLit
      | Expr::EnumLit | Expr::ArrayLit | Expr::Call | Expr::Match | Expr::Try | Expr::Loop => {}
  }
  t := nc_points_to(sh_span(nc_shown(p, at, depth)), at)
  if t.n == 0 { return sh_none() }
  sh_type(t, at)
}
## What the pointer type written `ty` points to, 0/0 for another type.
pub nc_points_to := fn(ty : CSpan, at : Names) -> CSpan {
  none := CSpan(s = 0, n = 0)
  mut t := ty
  if t.n < 3 or str_at((at.src + t.s), 3) != "ptr" { return none }
  ## a pointer parameter is recorded without what it points to
  if t.n == 3 {
    e := t.s + t.n
    if ast::span_is_synthetic(t.s) or str_at((at.src + e), 1) != "(" { return none }
    c := nc_closing(at.src, e)
    if c == 0 { return none }
    t = CSpan(s = t.s, n = c - t.s)
  }
  if str_at((at.src + t.s + 3), 1) != "(" { return none }
  a := lower_layout::typearg_at(at.src, t.s, 3, 0)
  if a.n > 4 and str_at((at.src + a.s), 4) == "mut " {
    m := lower_layout::targ_trim(at.src, a.s + 4, a.n - 4)
    return CSpan(s = m.s, n = m.n)
  }
  CSpan(s = a.s, n = a.n)
}
## The result of the call `e` of the generic function `[cs, cs+cl)` with the arguments `ah`, where that is one of its
## type parameters: the type passed for it, or, when the call leaves the types out, the type of the first argument
## whose parameter is declared with it.
nc_generic_shown := fn(e : ptr(Expr), cs : usize, cl : usize, ah : Option(ptr(mut Arg)), at : Names, depth : usize) -> Shown {
  if not at.deflt and nc_local_callee(at.decls, e, cs, cl, at.src) { return sh_none() }
  was := nc_swap_module(at.ms, at.ml)
  ci := nc_bound_callee(at.decls, cs, cl, at.src)
  back := nc_swap_module(was.s, was.n)
  if ci < 0 { return sh_none() }
  f := deref(decl_at(Decl, rt::vec_get(at.decls, usize(ci))))
  if not f.is_generic or f.ret_tl == 0 { return sh_none() }
  for i in 0..rt::vec_len(at.decls) {
    ## an overload set may hold another member the call runs
    o := deref(decl_at(Decl, rt::vec_get(at.decls, i)))
    if i != usize(ci) and o.name_len == f.name_len and nc_is_member(o, f, at.src) { return sh_none() }
  }
  rty := CSpan(s = f.ret_ts, n = f.ret_tl)
  if not nc_mentions(f, rty, at.src) { return sh_type(rty, at) }
  given := nc_args_len(ah)
  mut types : usize = 0
  for q in 0..f.arity { if nc_type_param(f, q, at.src) { types += 1 } }
  mut k : usize = 0
  for q in 0..f.arity {
    pm := nc_param_of(f, q)
    is_type := nc_type_param(f, q, at.src)
    if given == f.arity {
      if is_type and nc_same_text(at.src, pm.ns, pm.nl, rty.s, rty.n) { return nc_named_type(nc_arg_at(ah, q), at) }
    } else if given + types == f.arity and not is_type {
      if pm.pmode == 0 and nc_same_text(at.src, pm.ts, pm.tl, rty.s, rty.n) { return nc_arg_shown(ah, k, at, depth) }
      k += 1
    }
  }
  sh_none()
}
nc_type_param := fn(f : Decl, q : usize, src : ptr(u8)) -> bool { pm := nc_param_of(f, q) ; str_at((src + pm.ts), pm.tl) == "type" }
nc_args_len := fn(ah : Option(ptr(mut Arg))) -> usize {
  mut n : usize = 0
  mut g := ah
  loop { match g { Some(gq) => { n += 1 ; g = deref(arg_p(gq)).next }; None => { break } } }
  n
}
nc_arg_at := fn(ah : Option(ptr(mut Arg)), k : usize) -> Option(ptr(Expr)) {
  mut i : usize = 0
  mut g := ah
  loop {
    match g {
      Some(gq) => {
        ga := deref(arg_p(gq))
        if i == k { return Option(ptr(Expr)).Some(ga.e) }
        i += 1
        g = ga.next
      }
      None => { break }
    }
  }
  Option(ptr(Expr)).None
}
nc_arg_shown := fn(ah : Option(ptr(mut Arg)), k : usize, at : Names, depth : usize) -> Shown {
  a : Option(ptr(Expr)) = nc_arg_at(ah, k)
  match a { Some(v) => { nc_shown(v, at, depth) }; None => { sh_none() } }
}
## The type a type argument names, where it is a bare name.
nc_named_type := fn(a : Option(ptr(Expr)), at : Names) -> Shown {
  match a {
    Some(v) => {
      match deref(v) {
        Expr::Var(vs, vl) => {
          t := CSpan(s = vs, n = vl)
          k : Kind = nc_type_kind(vs, vl, at, 0)
          match k {
            Kind::KNone => { sh_none() }
            Kind::KLit | Kind::KInt | Kind::KBool | Kind::KFloat | Kind::KWord | Kind::KView | Kind::KType | Kind::KElems => { sh_type(t, at) }
          }
        }
        Expr::Num | Expr::BoolLit | Expr::StrLit | Expr::FloatLit | Expr::CompField | Expr::Lambda | Expr::FnRef | Expr::Bin
          | Expr::If | Expr::Unchecked | Expr::Bitcast | Expr::Field | Expr::Deref | Expr::Index | Expr::Slice | Expr::AddrOf
          | Expr::StructLit | Expr::EnumLit | Expr::ArrayLit | Expr::Call | Expr::Match | Expr::Try | Expr::Loop => { sh_none() }
      }
    }
    None => { sh_none() }
  }
}
## The type of an item of `c`, whose own type is written `[T; N]`, `[T]` or `Slice(T)`; else 0/0.
pub nc_item_type := fn(c : ptr(Expr), at : Names, depth : usize) -> CSpan { nc_item_in(nc_type_as_written(c, at, depth), at) }
## The same for a value of the type written `w`.
pub nc_item_in := fn(w : CSpan, at : Names) -> CSpan {
  none := CSpan(s = 0, n = 0)
  if w.n == 0 { return none }
  mut dv := at.decls
  t := lower_layout::targ_unalias(ptr(dv), at.src, w.s, w.n)
  if str_at((at.src + t.s), 1) == "[" {
    if nc_length_at(at.src, t.s, t.n) != 0 { return nc_elem_type(at.src, t.s, t.n, 0) }
    i := lower_layout::targ_trim(at.src, t.s + 1, t.n - 2)
    return CSpan(s = i.s, n = i.n)
  }
  h := lower_layout::base_type_name(at.src, t.s, t.n)
  if str_at((at.src + h.s), h.n) != "Slice" { return none }
  e := lower_layout::typearg_at(at.src, h.s, h.n, 0)
  CSpan(s = e.s, n = e.n)
}
## The kind of an item of `c`, where an array literal shows it: its elements have one type.
pub nc_item_kind := fn(c : ptr(Expr), at : Names) -> Kind {
  k : Kind = nc_kind(c, at, 0)
  match k {
    Kind::KElems(lit, gl, ms, ml) => {
      el : Option(ptr(Expr)) = nc_elem_of(lit, 0)
      match el {
        Some(v) => { if gl { nc_kind(v, nc_names_of(at, ms, ml), 0) } else { nc_kind(v, at, 0) } }
        None => { nc_kind_none() }
      }
    }
    Kind::KNone | Kind::KLit | Kind::KInt | Kind::KBool | Kind::KFloat | Kind::KWord | Kind::KView | Kind::KType => { nc_kind_none() }
  }
}
## The type of what name `k` of the `nb` names of the arm `[vs, vs+vl)` binds, where the enum matched has the written
## type `t`; 0/0 where a type parameter that `t` gives no argument for is in it.
pub nc_payload_type := fn(t0 : CSpan, vs : usize, vl : usize, k : usize, nb : usize, at : Names) -> CSpan {
  none := CSpan(s = 0, n = 0)
  if t0.n == 0 { return none }
  src := at.src
  mut dv := at.decls
  t := lower_layout::targ_unalias(ptr(dv), src, t0.s, t0.n)
  h := lower_layout::base_type_name(src, t.s, t.n)
  ei := lower_layout::enum_decl_of(ptr(dv), src, h.s, h.n)
  if ei < 0 { return none }
  p := lower_layout::variant_payload_span(ptr(dv), src, t.s, t.n, vs, vl, deref(at.na))
  if p.n == 0 { return none }
  gen := deref(decl_at(Decl, rt::vec_get(at.decls, usize(ei)))).is_generic
  if gen and h.n == t.n { return none }
  many := str_at((src + p.s), 1) == "("
  if not many or nb == 1 { if gen and many { return none } ; return CSpan(s = p.s, n = p.n) }
  c := lower_layout::typearg_at(src, p.s, 0, k)
  if not gen { return CSpan(s = c.s, n = c.n) }
  pos := lower_layout::param_pos(ptr(dv), usize(ei), src, c.s, c.n, deref(at.na))
  if pos >= 0 { a := lower_layout::typearg_at(src, h.s, h.n, usize(pos)) ; return CSpan(s = a.s, n = a.n) }
  ## of a type with arguments, one may be a parameter of the enum
  if lower_layout::base_type_name(src, c.s, c.n).n != c.n or str_at((src + c.s), 1) == "[" { return none }
  CSpan(s = c.s, n = c.n)
}
nc_elem_of := fn(lit : ptr(Expr), k : usize) -> Option(ptr(Expr)) {
  mut g : Option(ptr(mut Arg)) = d_expr_elems(lit)
  mut i : usize = 0
  loop {
    match g {
      Some(gq) => {
        ga := deref(arg_p(gq))
        if i == k { return Option(ptr(Expr)).Some(ga.e) }
        i += 1
        g = ga.next
      }
      None => { break }
    }
  }
  Option(ptr(Expr)).None
}
d_expr_elems := fn(e : ptr(Expr)) -> Option(ptr(mut Arg)) {
  match deref(e) {
    Expr::ArrayLit(_n, h) => { h }
    Expr::Num | Expr::BoolLit | Expr::StrLit | Expr::FloatLit | Expr::CompField | Expr::Lambda | Expr::FnRef | Expr::Var
      | Expr::Bin | Expr::If | Expr::Unchecked | Expr::Bitcast | Expr::Field | Expr::Deref | Expr::Index | Expr::Slice
      | Expr::AddrOf | Expr::StructLit | Expr::EnumLit | Expr::Call | Expr::Match | Expr::Try | Expr::Loop => { Option.None }
  }
}
## Is the place `e` a part of a name that nothing can change, reached through no pointer (`p.f` is also
## `deref(p).f`, Memory §1.6) and through no view?
nc_fixed := fn(e : ptr(Expr), at : Names) -> bool {
  match deref(e) {
    Expr::Var(vs, vl) => { nc_name(vs, vl, at).fixed }
    Expr::StrLit => { true }
    Expr::Field(b, _fs, _fl) => {
      if not nc_fixed(b, at) { return false }
      k : Kind = nc_kind(b, at, 0)
      match k {
        ## the length and the pointer of a view are its own
        Kind::KView | Kind::KType => { true }
        Kind::KNone | Kind::KLit | Kind::KInt | Kind::KBool | Kind::KFloat | Kind::KWord | Kind::KElems => { false }
      }
    }
    ## an element at a position that is one of the array's
    Expr::Index(b, ix) => { nc_fixed(b, at) and nc_in_bounds(b, ix, at) }
    Expr::Num | Expr::BoolLit | Expr::FloatLit | Expr::CompField | Expr::Lambda | Expr::FnRef | Expr::Bin | Expr::If
      | Expr::Unchecked | Expr::Bitcast | Expr::Deref | Expr::Slice | Expr::AddrOf | Expr::StructLit | Expr::EnumLit
      | Expr::ArrayLit | Expr::Call | Expr::Match | Expr::Try | Expr::Loop => { false }
  }
}
## Beside a default (`Names.apart`): is `e` a scalar or a view that a `mut` local holds, itself or in a field? An array
## is not such, nor an element of one or a whole struct, which may hold one: the pointer of a slice reaches those.
nc_own := fn(e : ptr(Expr), at : Names) -> bool {
  if not at.apart or not nc_own_place(e, at) { return false }
  k : Kind = nc_kind(e, at, 0)
  match k {
    Kind::KView => { true }
    Kind::KNone | Kind::KLit | Kind::KInt | Kind::KBool | Kind::KFloat | Kind::KWord | Kind::KType | Kind::KElems => { nc_is_scalar(k) }
  }
}
nc_own_place := fn(e : ptr(Expr), at : Names) -> bool {
  match deref(e) {
    Expr::Var(vs, vl) => { n : Named = nc_name(vs, vl, at) ; n.fixed or n.own }
    Expr::Field(b, _fs, _fl) => {
      if not nc_own_place(b, at) { return false }
      k : Kind = nc_kind(b, at, 0)
      match k {
        Kind::KView | Kind::KType => { true }
        Kind::KNone | Kind::KLit | Kind::KInt | Kind::KBool | Kind::KFloat | Kind::KWord | Kind::KElems => { false }
      }
    }
    Expr::Num | Expr::BoolLit | Expr::StrLit | Expr::FloatLit | Expr::CompField | Expr::Lambda | Expr::FnRef | Expr::Bin
      | Expr::If | Expr::Unchecked | Expr::Bitcast | Expr::Deref | Expr::Index | Expr::Slice | Expr::AddrOf | Expr::StructLit
      | Expr::EnumLit | Expr::ArrayLit | Expr::Call | Expr::Match | Expr::Try | Expr::Loop => { false }
  }
}
## Is the value of `e` an array or a tuple?
nc_holds_elems := fn(e : ptr(Expr), at : Names) -> bool {
  k : Kind = nc_kind(e, at, 0)
  match k {
    Kind::KElems => { true }
    Kind::KType(ts, tn) => { nc_array_type(ts, tn, at).n != 0 }
    Kind::KNone | Kind::KLit | Kind::KInt | Kind::KBool | Kind::KFloat | Kind::KWord | Kind::KView => { false }
  }
}
## Is `ix`, whenever it runs, the position of an element of the array or tuple `b`? The length must be a number in the
## type or the elements of the literal; a view's is not known here.
nc_in_bounds := fn(b : ptr(Expr), ix : ptr(Expr), at : Names) -> bool {
  mut j : usize = 0
  o : Option(usize) = nc_top(ix, at, 0)
  match o { Some(v) => { j = v }; None => { return false } }
  k : Kind = nc_kind(b, at, 0)
  match k {
    Kind::KElems(lit, _gl, _ms, _ml) => {
      el : Option(ptr(Expr)) = nc_elem_of(lit, j)
      match el { Some(_e) => { true }; None => { false } }
    }
    Kind::KType(ts, tn) => {
      a := nc_array_type(ts, tn, at)
      if a.n == 0 { return false }
      ## the checker refuses a position a tuple does not have
      if str_at((at.src + a.s), 1) == "(" { return nc_is_number(ix) }
      j < nc_array_length(at.src, a.s, a.n)
    }
    Kind::KNone | Kind::KLit | Kind::KInt | Kind::KBool | Kind::KFloat | Kind::KWord | Kind::KView => { false }
  }
}
## The length of the array type `[ts, ts+tn)` when it is written in decimal digits, else 0.
nc_array_length := fn(src : ptr(u8), ts : usize, tn : usize) -> usize {
  mut i := nc_length_at(src, ts, tn)
  if i == 0 { return 0 }
  i += 1
  while i + 1 < tn and str_at((src + ts + i), 1) == " " { i += 1 }
  mut e := i
  while e + 1 < tn and str_at((src + ts + e), 1) >= "0" and str_at((src + ts + e), 1) <= "9" { e += 1 }
  digits := str_at((src + ts + i), e - i)
  while e + 1 < tn { if str_at((src + ts + e), 1) != " " { return 0 } ; e += 1 }
  if digits.len == 0 or digits.len > 9 { 0 } else { lexrt::dec_val(digits) }
}
## The value of a literal number that is not negative.
nc_number := fn(e : ptr(Expr)) -> Option(usize) {
  match deref(e) {
    Expr::Num(v, _s, _n) => { if v < 0 { Option(usize).None } else { Option(usize).Some(usize(v)) } }
    Expr::BoolLit | Expr::StrLit | Expr::FloatLit | Expr::CompField | Expr::Lambda | Expr::FnRef | Expr::Var | Expr::Bin
      | Expr::If | Expr::Unchecked | Expr::Bitcast | Expr::Field | Expr::Deref | Expr::Index | Expr::Slice | Expr::AddrOf
      | Expr::StructLit | Expr::EnumLit | Expr::ArrayLit | Expr::Call | Expr::Match | Expr::Try | Expr::Loop => { Option(usize).None }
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
## A number that no value of `e` exceeds, where none is negative either and `e` cannot fail: a literal, an immutable
## name that was given one, a loop's variable, a size, and the sum, the product and the conversion of such.
nc_top := fn(e : ptr(Expr), at : Names, depth : usize) -> Option(usize) {
  if depth > 16 { return Option(usize).None }
  match deref(e) {
    Expr::Var(vs, vl) => {
      n : Named = nc_name(vs, vl, at)
      if not n.fixed or not n.top { return Option(usize).None }
      match n.init {
        Some(v) => {
          if n.global { return nc_top(v, nc_names_of(at, n.ms, n.ml), depth + 1) }
          t : Option(usize) = nc_top(v, at, depth + 1)
          if n.below { nc_before(t) } else { t }
        }
        None => { Option(usize).None }
      }
    }
    Expr::Bin(op, l, r) => {
      ## inside `unchecked` a sum may wrap
      if at.raw or op != 16 and op != 18 or not nc_is_builtin(op, at) { return Option(usize).None }
      a : Option(usize) = nc_top(l, at, depth + 1)
      b : Option(usize) = nc_top(r, at, depth + 1)
      t : Option(usize) = nc_top_of(op, a, b)
      ## one past the type of the operands traps
      if nc_operands_hold(t, nc_kind(l, at, depth), nc_kind(r, at, depth)) { t } else { Option(usize).None }
    }
    ## the length of an array is in its type
    Expr::Field(b, fs, fl) => { if str_at((at.src + fs), fl) == "len" { nc_length(b, at) } else { Option(usize).None } }
    Expr::Call(cs, cl, n, ah) => {
      if nc_is_layout_query(cs, cl, at) { return Option(usize).Some(NC_WIDE) }
      if n != 1 or not nc_is_conversion(e, cs, cl, at) { return Option(usize).None }
      v := d_arg_e_at(ah, 0, at.na)
      if nc_conversion_shows(cs, cl, v, at) != QUIET { return Option(usize).None }
      nc_top(v, at, depth + 1)
    }
    Expr::Num | Expr::BoolLit | Expr::StrLit | Expr::FloatLit | Expr::CompField | Expr::Lambda | Expr::FnRef | Expr::If
      | Expr::Unchecked | Expr::Bitcast | Expr::Deref | Expr::Index | Expr::Slice | Expr::AddrOf
      | Expr::StructLit | Expr::EnumLit | Expr::ArrayLit | Expr::Match | Expr::Try | Expr::Loop => { nc_number(e) }
  }
}
## Does the type of the operands of the kinds `l` and `r` hold `t`? Two literals have the widest type; an operand whose
## type is not known holds nothing.
nc_operands_hold := fn(t : Option(usize), l : Kind, r : Kind) -> bool {
  match l {
    Kind::KInt => { nc_top_holds(t, l) }
    Kind::KLit => {
      match r {
        Kind::KLit => { true }
        Kind::KInt => { nc_top_holds(t, r) }
        Kind::KNone | Kind::KBool | Kind::KFloat | Kind::KWord | Kind::KView | Kind::KType | Kind::KElems => { false }
      }
    }
    Kind::KNone | Kind::KBool | Kind::KFloat | Kind::KWord | Kind::KView | Kind::KType | Kind::KElems => { false }
  }
}
## The length of the array `b`, where its type writes it in digits or its literal shows it.
nc_length := fn(b : ptr(Expr), at : Names) -> Option(usize) {
  mut n : usize = 0
  k : Kind = nc_kind(b, at, 0)
  match k {
    Kind::KElems(lit, _gl, _ms, _ml) => { n = d_arg_count(d_expr_elems(lit), at.na) }
    Kind::KType(ts, tn) => {
      a := nc_array_type(ts, tn, at)
      if a.n != 0 { n = nc_array_length(at.src, a.s, a.n) }
    }
    Kind::KNone | Kind::KLit | Kind::KInt | Kind::KBool | Kind::KFloat | Kind::KWord | Kind::KView => {}
  }
  if n == 0 { Option(usize).None } else { Option(usize).Some(n) }
}
## The number before `t`. Before 0 there is none, and a loop up to it does not run.
nc_before := fn(t : Option(usize)) -> Option(usize) {
  match t { Some(v) => { if v == 0 { Option(usize).Some(0) } else { Option(usize).Some(v - 1) } }; None => { Option(usize).None } }
}
## Half of a word: two numbers up to it have a sum and a product in 64 bits, and no type is larger.
NC_WIDE : usize = 2147483648
nc_top_of := fn(op : u8, l : Option(usize), r : Option(usize)) -> Option(usize) {
  mut a : usize = 0
  mut b : usize = 0
  match l { Some(v) => { a = v }; None => { return Option(usize).None } }
  match r { Some(v) => { b = v }; None => { return Option(usize).None } }
  if a > NC_WIDE or b > NC_WIDE { return Option(usize).None }
  if op == 16 { Option(usize).Some(a + b) } else { Option(usize).Some(a * b) }
}
## Is `e` made of numbers and constants by operators? The compiler computes it, and refuses one that fails.
nc_is_constant := fn(e : ptr(Expr), at : Names) -> bool {
  match deref(e) {
    Expr::Num => { true }
    Expr::Var(vs, vl) => { at.deflt and nc_name(vs, vl, at).fixed }
    Expr::Bin(_op, l, r) => { nc_is_constant(l, at) and nc_is_constant(r, at) }
    Expr::BoolLit | Expr::StrLit | Expr::FloatLit | Expr::CompField | Expr::Lambda | Expr::FnRef | Expr::If
      | Expr::Unchecked | Expr::Bitcast | Expr::Field | Expr::Deref | Expr::Index | Expr::Slice | Expr::AddrOf
      | Expr::StructLit | Expr::EnumLit | Expr::ArrayLit | Expr::Call | Expr::Match | Expr::Try | Expr::Loop => { false }
  }
}

## The operators by what they can do: `and`, `or`, `not`, which no program redefines; the comparisons; the bitwise
## ones. The rest is arithmetic, which is checked.
nc_is_logic := fn(op : u8) -> bool { op == 40 or op == 41 or op == 42 }
nc_is_compare := fn(op : u8) -> bool { op == 20 or op >= 24 and op <= 28 }
nc_is_bitwise := fn(op : u8) -> bool { op >= 34 and op <= 36 }
## Whose operator `op` is: the language's alone, one some struct of the program also has, or one that may stand for a
## scalar. The library's are functions of their operands' values alone (`lib/base/num.al`, `lib/base/u128.al`).
OwnOp := enum { OpBuiltin, OpOfStruct, OpOfScalar }
nc_own_op := fn(op : u8, at : Names) -> OwnOp {
  sym := lower::op_symbol(i64(op))
  mut dv := at.decls
  mut r : OwnOp = OwnOp.OpBuiltin
  cnt := rt::vec_len(at.decls)
  for i in 0..cnt {
    d := deref(decl_at(Decl, rt::vec_get(at.decls, i)))
    if d.is_fn and d.name_len == sym.len and str_at((at.src + d.name_start), d.name_len) == sym and not sema::sema_module_is_lib(at.src, d.mod_start, d.mod_len) {
      t := nc_first_value_type(d, at.src)
      if lower_layout::struct_decl_of(ptr(dv), at.src, t.s, t.n) < 0 { return OwnOp.OpOfScalar }
      r = OwnOp.OpOfStruct
    }
  }
  r
}
nc_first_value_type := fn(d : Decl, src : ptr(u8)) -> CSpan {
  mut ph := d.params_head
  loop {
    match ph {
      Some(pq) => {
        pm := deref(param_p(pq))
        if not nc_is_static(pm, src) { return CSpan(s = pm.ts, n = pm.tl) }
        ph = pm.next
      }
      None => { break }
    }
  }
  CSpan(s = 0, n = 0)
}
nc_is_builtin := fn(op : u8, at : Names) -> bool {
  own : OwnOp = nc_own_op(op, at)
  match own { OwnOp::OpBuiltin => { true }; OwnOp::OpOfStruct | OwnOp::OpOfScalar => { false } }
}
## What `l op r` shows apart from its operands. One that may be a function of the program is an effect. One of the
## language shows nothing where it gives the same whenever it runs: not when it compares what a view or an aggregate
## holds, and not when it may trap (Types §2.2).
nc_op_shows := fn(op : u8, l : ptr(Expr), r : ptr(Expr), at : Names) -> usize {
  if nc_is_logic(op) { return QUIET }
  lk : Kind = nc_kind(l, at, 0)
  rk : Kind = nc_kind(r, at, 0)
  own : OwnOp = nc_own_op(op, at)
  mut scalars := false
  match own {
    ## the two operands have one type, so one known operand tells the other
    OwnOp::OpBuiltin => {
      if nc_is_constant(l, at) and nc_is_constant(r, at) { return QUIET }
      if (op == 20 or op == 28) and (nc_is_bare_variant(l) or nc_is_bare_variant(r)) { return QUIET }
      scalars = nc_is_scalar(lk) or nc_is_scalar(rk)
      if not scalars { return READS }
    }
    OwnOp::OpOfStruct => {
      scalars = nc_is_scalar(lk) and nc_is_scalar(rk)
      if not scalars { return ACTS }
    }
    OwnOp::OpOfScalar => { return ACTS }
  }
  if nc_is_compare(op) or nc_is_bitwise(op) or nc_is_float(lk) or nc_is_float(rk) { return QUIET }
  ## a division by a positive literal has no way to fail
  if op == 19 or op == 29 {
    j : Option(usize) = nc_number(r)
    match j { Some(v) => { if v > 0 { return QUIET } }; None => {} }
    return READS
  }
  if at.raw { return QUIET }
  ## a sum or a product whose operands are known to be small enough
  if op == 16 or op == 18 {
    a : Option(usize) = nc_top(l, at, 0)
    b : Option(usize) = nc_top(r, at, 0)
    t : Option(usize) = nc_top_of(op, a, b)
    if nc_top_holds(t, lk) or nc_top_holds(t, rk) { return QUIET }
  }
  READS
}
## Is `t` a number that the integer kind `k` holds?
nc_top_holds := fn(t : Option(usize), k : Kind) -> bool {
  match k {
    Kind::KInt(b, sg) => { nc_number_fits(t, b, sg) }
    Kind::KNone | Kind::KLit | Kind::KBool | Kind::KFloat | Kind::KWord | Kind::KView | Kind::KType | Kind::KElems => { false }
  }
}
## A variant without a payload: only the tags are compared with it.
nc_is_bare_variant := fn(e : ptr(Expr)) -> bool {
  match deref(e) {
    Expr::EnumLit(_es, _el, _vs, _vl, n, _h) => { n == 0 }
    Expr::Num | Expr::BoolLit | Expr::StrLit | Expr::FloatLit | Expr::CompField | Expr::Lambda | Expr::FnRef | Expr::Var
      | Expr::Bin | Expr::If | Expr::Unchecked | Expr::Bitcast | Expr::Field | Expr::Deref | Expr::Index | Expr::Slice
      | Expr::AddrOf | Expr::StructLit | Expr::ArrayLit | Expr::Call | Expr::Match | Expr::Try | Expr::Loop => { false }
  }
}
## Is the call `e` of `[cs, cs+cl)` a conversion to a built-in scalar, `u64(v)`? It is then no call of a function.
nc_is_conversion := fn(e : ptr(Expr), cs : usize, cl : usize, at : Names) -> bool {
  nm := str_at((at.src + cs), cl)
  ## the names of the bit blocks are not reserved: a function, a parameter or a local may have one
  if cl > 4 and str_at((at.src + cs), 4) == "bits" {
    if nc_names_a_function(at.decls, cs, cl, at.src) { return false }
    if not at.deflt and nc_local_callee(at.decls, e, cs, cl, at.src) { return false }
  }
  lower_layout::scalar_name_is_int_conv(nm) or nm == "f64" or nm == "f32" or nm == "char" or nm == "bool" or nm == "bits8" or nm == "bits16" or nm == "bits32" or nm == "bits64"
}
## What the conversion of `v` to the scalar `[cs, cs+cl)` shows of its own. Nothing, where it is the language's and
## every value `v` can have fits; one that may fail is a read, and one the program may define is an effect.
nc_conversion_shows := fn(cs : usize, cl : usize, v : ptr(Expr), at : Names) -> usize {
  k : Kind = nc_kind(v, at, 0)
  to : Kind = nc_type_kind(cs, cl, at, 0)
  is_char := str_at((at.src + cs), cl) == "char"
  if is_char or not nc_is_lattice(to, k) {
    if nc_may_convert(cs, cl, k, at) { return ACTS }
  }
  if not nc_is_scalar(k) { return READS }
  mut quiet := false
  match to {
    Kind::KFloat => { quiet = nc_is_lattice(to, k) or nc_fits_int(k, 1, false) }
    Kind::KInt(tb, tsg) => {
      ## a surrogate is no `char`, so only what is below them all is one for certain
      if is_char { quiet = nc_fits_int(k, 1, false) or nc_top_below(nc_top(v, at, 0), 55296) }
      else { quiet = nc_int_holds(v, k, tb, tsg, at) }
      if at.raw { quiet = true }
    }
    Kind::KNone | Kind::KLit | Kind::KBool | Kind::KWord | Kind::KView | Kind::KType | Kind::KElems => {}
  }
  if quiet { QUIET } else { READS }
}
## Is the conversion of a `from` to a `to` the language's own between numbers, which no `@convert` precedes (Types
## §4.6)? A `bool` is no number.
nc_is_lattice := fn(to : Kind, from : Kind) -> bool { nc_is_numeric(to) and nc_is_numeric(from) }
nc_is_numeric := fn(k : Kind) -> bool {
  match k {
    Kind::KLit | Kind::KInt | Kind::KFloat => { true }
    Kind::KNone | Kind::KBool | Kind::KWord | Kind::KView | Kind::KType | Kind::KElems => { false }
  }
}
## Does every value of `v`, of the kind `k`, fit an integer of `tb` bytes, signed when `tsg`?
nc_int_holds := fn(v : ptr(Expr), k : Kind, tb : usize, tsg : bool, at : Names) -> bool {
  nc_fits_int(k, tb, tsg) or nc_number_fits(nc_top(v, at, 0), tb, tsg) or tsg and nc_negative_fits(v, tb, at.src)
}
## Is `v` a number written below zero that a signed integer of `tb` bytes holds? Its bits are signed too, and those
## of a literal past the signed range look the same.
nc_negative_fits := fn(v : ptr(Expr), tb : usize, src : ptr(u8)) -> bool {
  match deref(v) {
    Expr::Num(n, s, sn) => {
      if n >= 0 or sn == 0 or str_at((src + s), 1) != "-" { return false }
      if tb == 1 { return n >= -128 }
      if tb == 2 { return n >= -32768 }
      if tb == 4 { return n >= -2147483648 }
      true
    }
    Expr::BoolLit | Expr::StrLit | Expr::FloatLit | Expr::CompField | Expr::Lambda | Expr::FnRef | Expr::Var | Expr::Bin
      | Expr::If | Expr::Unchecked | Expr::Bitcast | Expr::Field | Expr::Deref | Expr::Index | Expr::Slice | Expr::AddrOf
      | Expr::StructLit | Expr::EnumLit | Expr::ArrayLit | Expr::Call | Expr::Match | Expr::Try | Expr::Loop => { false }
  }
}
nc_top_below := fn(t : Option(usize), end : usize) -> bool { match t { Some(v) => { v < end }; None => { false } } }
## What the brand `[cs, cs+cl)` of `v` shows of its own (Types §4.2): nothing, where no `@convert` precedes it and the
## branded type holds every value of `v`.
nc_brand_shows := fn(cs : usize, cl : usize, v : ptr(Expr), at : Names) -> usize {
  k : Kind = nc_kind(v, at, 0)
  if nc_may_convert(cs, cl, k, at) { return ACTS }
  mut dv := at.decls
  b := lower_layout::brand_underlying(ptr(dv), at.src, cs, cl)
  to : Kind = nc_type_kind(b.s, b.n, at, 0)
  match to {
    Kind::KInt(tb, tsg) => { if nc_is_numeric(k) and not at.raw and not nc_int_holds(v, k, tb, tsg, at) { return READS } }
    Kind::KNone | Kind::KLit | Kind::KBool | Kind::KFloat | Kind::KWord | Kind::KView | Kind::KType | Kind::KElems => {}
  }
  QUIET
}
## May a `@convert` of the program be what `T(v)` runs, for `T` the type `[cs, cs+cl)` and a `v` of the kind `k` (Types
## §4.6): one that returns a `T` and may accept `v`? Which are in scope is not asked.
nc_may_convert := fn(cs : usize, cl : usize, k : Kind, at : Names) -> bool {
  t := nc_type_tail(cs, cl, at)
  cnt := rt::vec_len(at.decls)
  for i in 0..cnt {
    d := deref(decl_at(Decl, rt::vec_get(at.decls, i)))
    if nc_is_convert(d, at.src) {
      r := nc_type_tail(d.ret_ts, d.ret_tl, at)
      if nc_same_text(at.src, t.s, t.n, r.s, r.n) and nc_may_accept(d, k, at) { return true }
    }
  }
  false
}
## The name a type has where it is declared, without its module and its arguments.
nc_type_tail := fn(ts : usize, tn : usize, at : Names) -> CSpan {
  mut dv := at.decls
  u := lower_layout::targ_unalias(ptr(dv), at.src, ts, tn)
  b := lower_layout::base_type_name(at.src, u.s, u.n)
  t := lower_layout::name_tail(at.src, b.s, b.n)
  CSpan(s = t.s, n = t.n)
}
## May the parameter of the conversion `d` take a value of the kind `k`? Not when both are known and differ. A brand
## is `KWord` in a program with a conversion, so a number is of a built-in type.
nc_may_accept := fn(d : Decl, k : Kind, at : Names) -> bool {
  if d.arity != 1 { return true }
  t := nc_param_type(nc_param_of(d, 0), at.src)
  p : Kind = nc_type_kind(t.s, t.n, at, 0)
  match p {
    Kind::KNone | Kind::KLit => { true }
    Kind::KInt(pb, psg) => {
      match k {
        Kind::KInt => { nc_fits_int(k, pb, psg) }
        Kind::KNone | Kind::KLit => { true }
        Kind::KBool | Kind::KFloat | Kind::KWord | Kind::KView | Kind::KType | Kind::KElems => { false }
      }
    }
    Kind::KFloat => {
      match k {
        Kind::KNone | Kind::KLit | Kind::KFloat => { true }
        Kind::KInt | Kind::KBool | Kind::KWord | Kind::KView | Kind::KType | Kind::KElems => { false }
      }
    }
    Kind::KBool => {
      match k {
        Kind::KNone | Kind::KBool => { true }
        Kind::KLit | Kind::KInt | Kind::KFloat | Kind::KWord | Kind::KView | Kind::KType | Kind::KElems => { false }
      }
    }
    Kind::KWord | Kind::KView | Kind::KType | Kind::KElems => {
      match k {
        Kind::KLit | Kind::KInt | Kind::KBool | Kind::KFloat => { false }
        Kind::KNone | Kind::KWord | Kind::KView | Kind::KType | Kind::KElems => { true }
      }
    }
  }
}
## Does every value of the kind `k` fit an integer of `tb` bytes, signed when `tsg`?
nc_fits_int := fn(k : Kind, tb : usize, tsg : bool) -> bool {
  match k {
    Kind::KBool => { true }
    Kind::KInt(b, sg) => { if sg == tsg { tb >= b } else { tsg and tb > b } }
    Kind::KNone | Kind::KLit | Kind::KFloat | Kind::KWord | Kind::KView | Kind::KType | Kind::KElems => { false }
  }
}
## `j` is a number no value exceeds, and none is negative; it is below 2^63.
nc_number_fits := fn(j : Option(usize), tb : usize, tsg : bool) -> bool {
  mut n : usize = 0
  match j { Some(v) => { n = v }; None => { return false } }
  mut top : usize = 256
  if tb == 2 { top = 65536 }
  if tb == 4 { top = 4294967296 }
  if tsg { top = top / 2 }
  tb == 8 or n < top
}
## What the evaluation of `e` shows. The forms that show nothing are listed here, each with its proof: the value is the
## same whenever `e` runs, and `e` can neither fail nor run a function. Every other form is a read or an effect, and
## stays in the written order beside one.
nc_shows := fn(e : ptr(Expr), at : Names) -> usize {
  ## null-ok: #1069 — an `if` without `else` and an open slice bound carry a null expression (`lower::ufcs_scope_expr`)
  if unchecked bitcast(usize, e) == 0 { return QUIET }
  match deref(e) {
    Expr::Num | Expr::BoolLit | Expr::StrLit | Expr::FloatLit | Expr::Lambda | Expr::FnRef => { QUIET }
    ## the field is chosen when the program is compiled
    Expr::CompField(b, _f) => { if nc_fixed(b, at) and nc_holds_itself(b, at) { QUIET } else { nc_wider(READS, nc_shows(b, at)) } }
    Expr::Var(vs, vl) => { if nc_name(vs, vl, at).fixed or nc_own(e, at) { QUIET } else { READS } }
    Expr::Bin(op, l, r) => {
      nc_wider(nc_op_shows(op, l, r, at), nc_wider(nc_shows(l, at), nc_shows(r, at)))
    }
    Expr::If(c, t, f) => { nc_wider(nc_shows(c, at), nc_wider(nc_shows(t, at), nc_shows(f, at))) }
    Expr::Unchecked(inner) => {
      nc_shows(inner, Names(decls = at.decls, src = at.src, na = at.na, deflt = at.deflt, ms = at.ms, ml = at.ml, raw = true, apart = at.apart))
    }
    Expr::Bitcast(inner, _ts, _tl) => { nc_shows(inner, at) }
    Expr::Field(b, _fs, _fl) => { if nc_fixed(e, at) or nc_own(e, at) { QUIET } else { nc_wider(READS, nc_shows(b, at)) } }
    Expr::Deref(p) => { nc_wider(READS, nc_shows(p, at)) }
    Expr::Index(b, ix) => { if nc_fixed(e, at) { QUIET } else { nc_wider(READS, nc_wider(nc_shows(b, at), nc_shows(ix, at))) } }
    Expr::Slice(b, lo, hi) => { nc_wider(READS, nc_wider(nc_shows(b, at), nc_wider(nc_shows(lo, at), nc_shows(hi, at)))) }
    Expr::AddrOf(p) => { nc_place_shows(p, at) }
    ## one that names a function is a named call not rewritten yet
    Expr::StructLit(cs, cl, _n, ah) => { if nc_names_a_function(at.decls, cs, cl, at.src) { ACTS } else { nc_list_shows(ah, at) } }
    Expr::EnumLit(_es, _el, _vs, _vl, _n, ah) => { nc_list_shows(ah, at) }
    Expr::ArrayLit(_n, ah) => { nc_list_shows(ah, at) }
    ## a conversion to a built-in scalar or a brand is no call of a function, and a layout query is a constant
    Expr::Call(cs, cl, n, ah) => {
      if nc_is_layout_query(cs, cl, at) { return QUIET }
      if nc_is_conversion(e, cs, cl, at) and n == 1 {
        return nc_wider(nc_list_shows(ah, at), nc_conversion_shows(cs, cl, d_arg_e_at(ah, 0, at.na), at))
      }
      mut dv := at.decls
      w : Option(ptr(Expr)) = lower_layout::brand_ctor_value(ptr(dv), at.src, e)
      match w { Some(v) => { nc_wider(nc_brand_shows(cs, cl, v, at), nc_shows(v, at)) }; None => { ACTS } }
    }
    Expr::Match(sc, ah) => { nc_match_shows(sc, ah, at) }
    Expr::Try | Expr::Loop => { ACTS }
  }
}
## A `match` shows what its scrutinee and its arms do; an arm with statements counts as an effect. One over text
## reads what the view reaches.
nc_match_shows := fn(sc : ptr(Expr), ah : Option(ptr(mut Arm)), at : Names) -> usize {
  mut r := nc_shows(sc, at)
  k : Kind = nc_kind(sc, at, 0)
  match k {
    Kind::KView => { r = nc_wider(READS, r) }
    Kind::KNone | Kind::KLit | Kind::KInt | Kind::KBool | Kind::KFloat | Kind::KWord | Kind::KType | Kind::KElems => {}
  }
  mut g : Option(ptr(mut Arm)) = ah
  loop {
    match g {
      Some(gq) => {
        am := deref(arm_p(gq))
        ## kind-literal-ok: #1069 — `Arm.wild` is an integer kind; 4 is a text pattern
        if am.wild == 4 { r = nc_wider(READS, r) }
        match am.body_stmts { Some(_s) => { return ACTS }; None => {} }
        ## null-ok: #1069 — Arm.body — an arm with a statement body carries a null value expression (ast.al)
        if unchecked bitcast(usize, am.body) == 0 { return ACTS }
        r = nc_wider(r, nc_shows(am.body, at))
        g = am.next
      }
      None => { break }
    }
  }
  r
}
## `size(T)`, `align(T)`, `T.size()`, `T.align()` (Memory §4.3), where no function of the program has the name.
nc_is_layout_query := fn(cs : usize, cl : usize, at : Names) -> bool {
  nm := str_at((at.src + cs), cl)
  if nm != "size" and nm != "align" { return false }
  not nc_names_a_function(at.decls, cs, cl, at.src)
}
nc_list_shows := fn(head : Option(ptr(mut Arg)), at : Names) -> usize {
  mut r := QUIET
  mut g : Option(ptr(mut Arg)) = head
  loop { match g { Some(gq) => { ga := deref(arg_p(gq)) ; r = nc_wider(r, nc_shows(ga.e, at)) ; g = ga.next }; None => { break } } }
  r
}
## The same for finding a place without reading it. The way to it may read, through a pointer or a view, and a
## position that is not known to be one of the array's may trap.
nc_place_shows := fn(e : ptr(Expr), at : Names) -> usize {
  match deref(e) {
    Expr::Var => { QUIET }
    Expr::Field(b, _fs, _fl) => { if nc_holds_itself(b, at) { nc_place_shows(b, at) } else { nc_shows(b, at) } }
    Expr::Index(b, ix) => {
      s := nc_shows(ix, at)
      if nc_in_bounds(b, ix, at) { return nc_wider(nc_place_shows(b, at), s) }
      if nc_holds_elems(b, at) { return nc_wider(READS, nc_wider(nc_place_shows(b, at), s)) }
      nc_wider(READS, nc_wider(nc_shows(b, at), s))
    }
    Expr::Deref(p) => { nc_shows(p, at) }
    Expr::Num | Expr::BoolLit | Expr::StrLit | Expr::FloatLit | Expr::CompField | Expr::Lambda | Expr::FnRef | Expr::Bin
      | Expr::If | Expr::Unchecked | Expr::Bitcast | Expr::Slice | Expr::AddrOf | Expr::StructLit | Expr::EnumLit
      | Expr::ArrayLit | Expr::Call | Expr::Match | Expr::Try | Expr::Loop => { nc_shows(e, at) }
  }
}
## Does the value of `e` hold its fields and elements itself, and not point to them?
nc_holds_itself := fn(e : ptr(Expr), at : Names) -> bool {
  k : Kind = nc_kind(e, at, 0)
  match k {
    Kind::KView | Kind::KType | Kind::KElems => { true }
    Kind::KNone | Kind::KLit | Kind::KInt | Kind::KBool | Kind::KFloat | Kind::KWord => { false }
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
  here := Names(decls = decls, src = src, na = na, deflt = NC_IN_DEFAULT, ms = NC_MS, ml = NC_ML, raw = false, apart = false)
  apart := Names(decls = decls, src = src, na = na, deflt = NC_IN_DEFAULT, ms = NC_MS, ml = NC_ML, raw = false, apart = true)
  there : Names = nc_names_of(here, d.mod_start, d.mod_len)
  mut sh := rt::vec_cap(deref(na), d.arity + 1)
  ## the same beside a default
  mut da := rt::vec_cap(deref(na), d.arity + 1)
  for q in 0..d.arity {
    pm := nc_param_of(d, q)
    j := nc_written_at(w, pm.ns, pm.nl, src)
    mut s := QUIET
    mut t := QUIET
    if nc_is_static(pm, src) { s = QUIET }
    else if j != 0 {
      v := nc_written_value(w, j - 1)
      if ast::param_by_place(pm) or ast::param_array_by_place(pm) { s = nc_place_shows(v, here) ; t = nc_place_shows(v, apart) }
      else { s = nc_shows(v, here) ; t = nc_shows(v, apart) }
    } else if i64(q) != el and ast::param_has_default(pm, src) { s = nc_shows(d_param_default_at(d, q, src), there) }
    np := rt::vec_push(sh, s)
    nt := rt::vec_push(da, t)
  }
  mut r : Order = Order.Same
  for q in 0..d.arity {
    a := rt::vec_get(sh, q)
    pa := nc_param_of(d, q)
    ja := nc_written_at(w, pa.ns, pa.nl, src)
    for t in q + 1..d.arity {
      mut b := rt::vec_get(sh, t)
      if ja == 0 { b = rt::vec_get(da, t) }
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
## parameter: the answer for a name bound to nothing here, and for a receiver call (but see `nc_a64_callee`).
## Otherwise it is the member of the callee's overload set that FN-16 reads as eliding; `several` when two of them
## would be completed differently. `aarch64-ir` chooses among several members by `nc_a64_member`.
pub nc_alloc_callee := fn(decls : rt::Vec, callee : CSpan, nargs : usize, ah : Option(ptr(mut Arg)), last : usize, na : ptr(mut rt::Arena), src : ptr(u8)) -> Member {
  mut ri := nc_bound_callee(decls, callee.s, callee.n, src)
  here := ri >= 0
  if not here and D_A64_IR { ri = nc_a64_callee(decls, callee.s, callee.n, src) }
  if ri < 0 { return Member(i = last, several = false, sure = nc_named_once(decls, callee.s, callee.n, src)) }
  r := deref(decl_at(Decl, rt::vec_get(decls, usize(ri))))
  mut at : usize = 0
  mut one := true
  mut set : usize = 0
  cnt := rt::vec_len(decls)
  for i in 0..cnt {
    d := deref(decl_at(Decl, rt::vec_get(decls, i)))
    if not nc_is_member(d, r, src) { continue }
    set += 1
    if d_arena_param_idx(decls, i, na, src) >= 0 and sema::fn16_splices(d, nargs, src) {
      if at != 0 and not nc_same_completion(deref(decl_at(Decl, rt::vec_get(decls, at - 1))), d, nargs, src) { one = false }
      at = i + 1
    }
  }
  if D_A64_IR and set > 1 and (one or not here) { at = nc_a64_member(decls, r, callee.s, nargs, ah, na, src) }
  ## a call that only `nc_a64_callee` answers is refused where it is reached, not for being in the program
  Member(i = at, several = here and not one, sure = true)
}
## How the function `d` may take a call of `nargs` positional arguments (Functions §5.5): as written, its other
## parameters having defaults; without its allocator, which is the parameter `k`; or not at all.
pub Reading := enum { Written, Elided(usize), Neither }
pub nc_reading := fn(d : Decl, nargs : usize, src : ptr(u8)) -> Reading {
  mut full := nargs <= d.arity
  for q in 0..d.arity {
    pm := nc_param_of(d, q)
    if nc_is_rest(pm, src) and nargs >= q { return Reading.Written }
    if q >= nargs and not ast::param_has_default(pm, src) { full = false }
  }
  if full { return Reading.Written }
  k := d_arena_param_of(d, src)
  if k >= 0 and sema::fn16_splices(d, nargs, src) { return Reading.Elided(usize(k)) }
  Reading.Neither
}
## The index + 1 of the member of `r`'s overload set by which the call at `cs` with the arguments `ah` is completed,
## or 0 to leave it as written, as it is wherever a member takes it so. The members whose first parameter has the
## type of the first argument go before the others. Where the others would complete the call differently, the choice
## is kept for the IR builder to check.
nc_a64_member := fn(decls : rt::Vec, r : Decl, cs : usize, nargs : usize, ah : Option(ptr(mut Arg)), na : ptr(mut rt::Arena), src : ptr(u8)) -> usize {
  at := Names(decls = decls, src = src, na = na, deflt = NC_IN_DEFAULT, ms = NC_MS, ml = NC_ML, raw = false, apart = false)
  mut rt0 := CSpan(s = 0, n = 0)
  if nargs != 0 { rt0 = nc_type_name(nc_type_of(d_arg_e_at(ah, 0, na), at, 0), at) }
  mut written := false
  mut last : usize = 0
  ## does every member complete the call as the last one does?
  mut alike := true
  ## the same among the members of the receiver's type
  mut own_written := false
  mut own_last : usize = 0
  cnt := rt::vec_len(decls)
  for i in 0..cnt {
    d := deref(decl_at(Decl, rt::vec_get(decls, i)))
    if not nc_is_member(d, r, src) { continue }
    mut p : usize = 0
    mut el := false
    rd : Reading = nc_reading(d, nargs, src)
    match rd {
      Reading::Neither => { alike = false ; continue }
      Reading::Written => { alike = false }
      Reading::Elided(k) => { el = true ; if k == 0 { p = 1 } }
    }
    mut own := false
    if rt0.n != 0 and p < d.arity {
      pm := nc_param_of(d, p)
      pt := nc_type_name(CSpan(s = pm.ts, n = pm.tl), at)
      own = pt.n != 0 and d_ovl_norm_type(src, pt.s, pt.n) == d_ovl_norm_type(src, rt0.s, rt0.n)
    }
    if el {
      if last != 0 and not nc_same_completion(deref(decl_at(Decl, rt::vec_get(decls, last - 1))), d, nargs, src) { alike = false }
      last = i + 1
      if own { own_last = i + 1 }
    } else {
      written = true
      if own { own_written = true }
    }
  }
  if last == 0 { return 0 }
  mut by := last
  if own_written { by = 0 }
  else if own_last != 0 { by = own_last }
  else if written { by = 0 }
  if not alike {
    mut h : usize = 0
    if by != 0 { h = rt::vec_get(decls, by - 1) }
    nc_guess(cs, nargs, h, rt0)
  }
  by
}
## The type of `e` as the program writes it, or 0/0 where it is not plain from the text. Sema has not run yet.
nc_type_of := fn(e : ptr(Expr), at : Names, depth : usize) -> CSpan {
  none := CSpan(s = 0, n = 0)
  if depth > 8 { return none }
  match deref(e) {
    Expr::Var(vs, vl) => {
      n : Named = nc_name(vs, vl, at)
      if n.tn != 0 { return if n.global { CSpan(s = n.ts, n = n.tn) } else { nc_written_type(CSpan(s = n.ts, n = n.tn), at) } }
      match n.init {
        Some(v) => { if n.global { nc_type_of(v, nc_names_of(at, n.ms, n.ml), depth + 1) } else { nc_type_of(v, at, depth + 1) } }
        None => { none }
      }
    }
    Expr::Field(b, fs, fl) => {
      t := nc_type_name(nc_type_of(b, at, depth + 1), at)
      mut dv := at.decls
      if t.n == 0 or lower_layout::struct_decl_of(ptr(dv), at.src, t.s, t.n) < 0 { return none }
      f := lower::field_type_span(ptr(dv), at.src, t.s, t.n, fs, fl, deref(at.na))
      CSpan(s = f.s, n = f.n)
    }
    Expr::StructLit(cs, cl, _n, _h) => { if nc_names_a_function(at.decls, cs, cl, at.src) { none } else { nc_written_type(CSpan(s = cs, n = cl), at) } }
    Expr::EnumLit(es, el, _vs, _vl, _n, _h) => { nc_written_type(CSpan(s = es, n = el), at) }
    ## `nc_type_name` reads a pointer as what it points to
    Expr::AddrOf(p) => { nc_type_of(p, at, depth + 1) }
    Expr::Deref(p) => { nc_type_of(p, at, depth + 1) }
    Expr::Unchecked(p) => { nc_type_of(p, at, depth + 1) }
    Expr::Bitcast(_p, ts, tn) => { nc_written_type(CSpan(s = ts, n = tn), at) }
    Expr::Call(cs, cl, n, ah) => {
      if nc_written_type(CSpan(s = cs, n = cl), at).n == 0 { return none }
      if nc_is_conversion(e, cs, cl, at) { return CSpan(s = cs, n = cl) }
      if nc_is_layout_query(cs, cl, at) { return none }
      if n != 0 and nc_is_receiver_call(at.src, cs) { return nc_method_result(cs, cl, nc_type_name(nc_type_of(d_arg_e_at(ah, 0, at.na), at, depth + 1), at), at) }
      nc_result_type(cs, cl, at)
    }
    Expr::Num | Expr::BoolLit | Expr::StrLit | Expr::FloatLit | Expr::CompField | Expr::Lambda | Expr::FnRef | Expr::Bin
      | Expr::If | Expr::Index | Expr::Slice | Expr::ArrayLit | Expr::Match | Expr::Try | Expr::Loop => { none }
  }
}
## The type `t` as the calling function writes it, or 0/0 where that is one of its type parameters or a pointer to
## one: a declared type of the same name is not meant there (Declarations §6), and the instance is not known yet.
nc_written_type := fn(t : CSpan, at : Names) -> CSpan {
  if at.deflt { return t }
  b := nc_type_head(t, at.src)
  if d_colon_pos(at.src, t.s, t.n) >= 0 { return t }
  f := deref(decl_at(Decl, rt::vec_get(at.decls, NC_AT)))
  for q in 0..f.arity {
    pm := nc_param_of(f, q)
    if str_at((at.src + pm.ts), pm.tl) == "type" and nc_same_text(at.src, pm.ns, pm.nl, b.s, b.n) { return CSpan(s = 0, n = 0) }
  }
  t
}
## The one result type of the methods `[cs, cs+cl)` that take a receiver of the type `t` first, or 0/0.
nc_method_result := fn(cs : usize, cl : usize, t : CSpan, at : Names) -> CSpan {
  none := CSpan(s = 0, n = 0)
  mut res := none
  ri := nc_bound_name(at.decls, cs, cl, at.src)
  if t.n == 0 or ri < 0 { return none }
  r := deref(decl_at(Decl, rt::vec_get(at.decls, usize(ri))))
  cnt := rt::vec_len(at.decls)
  for i in 0..cnt {
    d := deref(decl_at(Decl, rt::vec_get(at.decls, i)))
    if not nc_is_member(d, r, at.src) or d.arity == 0 { continue }
    if d.is_generic { return none }
    pm := nc_param_of(d, 0)
    pt := nc_type_name(CSpan(s = pm.ts, n = pm.tl), at)
    if pt.n == 0 or d_ovl_norm_type(at.src, pt.s, pt.n) != d_ovl_norm_type(at.src, t.s, t.n) { continue }
    if res.n != 0 and not nc_same_text(at.src, res.s, res.n, d.ret_ts, d.ret_tl) { return none }
    res = CSpan(s = d.ret_ts, n = d.ret_tl)
  }
  res
}
## Is the parameter `pm` of another type than `[ts, ts+tn)`, a name `nc_type_name` gave? A type and a pointer to it
## are not told apart: a receiver is passed for either (Functions §1.4).
pub nc_other_type := fn(decls : rt::Vec, src : ptr(u8), pm : Param, ts : usize, tn : usize) -> bool {
  if tn == 0 { return false }
  ## unchecked-ok: `D_QUAL_NA` holds the node arena's address as a word, as `d_ovl_walk_type` reads it.
  at := Names(decls = decls, src = src, na = unchecked bitcast(ptr(mut rt::Arena), D_QUAL_NA), deflt = true, ms = 0, ml = 0, raw = false, apart = false)
  pt := nc_type_name(CSpan(s = pm.ts, n = pm.tl), at)
  pt.n != 0 and d_ovl_norm_type(src, pt.s, pt.n) != d_ovl_norm_type(src, ts, tn)
}
## The head of the type `[t.s, t.s+t.n)`, or of what it points to, without its path.
nc_type_head := fn(t : CSpan, src : ptr(u8)) -> CSpan {
  mut b := d_type_base_span(src, t.s, t.n)
  if b.n != 0 and str_at((src + b.s), b.n) == "ptr" {
    mut pe := d_type_arg0_span(src, b.s, b.n)
    if pe.n > 4 and str_at((src + pe.s), 4) == "mut " { pe = DSpan(s = pe.s + 4, n = pe.n - 4) }
    b = d_type_base_span(src, pe.s, pe.n)
  }
  CSpan(s = b.s, n = b.n)
}
## The name of the type `[t.s, t.s+t.n)`, or of what it points to, without its path and through its aliases. 0/0
## when it names no built-in scalar and no declared type, as a type parameter does.
nc_type_name := fn(t : CSpan, at : Names) -> CSpan {
  none := CSpan(s = 0, n = 0)
  src := at.src
  mut b := nc_type_head(t, src)
  if b.n == 0 { return none }
  mut dv := at.decls
  u := lower_layout::targ_unalias(ptr(dv), src, b.s, b.n)
  ub := d_type_base_span(src, u.s, u.n)
  b = CSpan(s = ub.s, n = ub.n)
  if b.n == 0 { return none }
  nm := str_at((src + b.s), b.n)
  if nm != "str" and nm != "bool" and nm != "char" and nm != "f32" and nm != "f64" and not lower_layout::scalar_name_is_int_conv(nm)
    and lower_layout::struct_decl_of(ptr(dv), src, b.s, b.n) < 0 and lower_layout::enum_decl_of(ptr(dv), src, b.s, b.n) < 0
    and lower_layout::brand_underlying(ptr(dv), src, b.s, b.n).n == 0 { return none }
  CSpan(s = b.s, n = b.n)
}
## What `aarch64-ir` runs for a call that `nc_bound_callee` does not answer, or -1. The builder reads `x.f(…)` as
## `f(x, …)` whatever the receiver (Grammar §3.4), so a method is the function its bare name is bound to here, and
## it follows a path through a type or a re-export (`ir::build::ib_callee`).
nc_a64_callee := fn(decls : rt::Vec, cs : usize, cl : usize, src : ptr(u8)) -> i64 {
  if nc_is_receiver_call(src, cs) { return nc_bound_name(decls, cs, cl, src) }
  mut dv := decls
  lower::qual_callee_by_hop(ptr(dv), src, cs, cl, NC_MS, NC_ML)
}
## Does the program hold one function of the name `[cs, cs+cl)`, read without its path?
pub nc_named_once := fn(decls : rt::Vec, cs : usize, cl : usize, src : ptr(u8)) -> bool {
  t := d_span_tail(src, cs, cl)
  mut n : usize = 0
  cnt := rt::vec_len(decls)
  for i in 0..cnt {
    d := deref(decl_at(Decl, rt::vec_get(decls, i)))
    if d.is_fn and nc_same_text(src, d.name_start, d.name_len, t.s, t.n) { n += 1 }
  }
  n == 1
}
## Are the calls of `a` and `b` with `nargs` positional arguments completed alike: the allocator in the same place,
## and no default written into either?
pub nc_same_completion := fn(a : Decl, b : Decl, nargs : usize, src : ptr(u8)) -> bool {
  a.arity == nargs + 1 and b.arity == nargs + 1 and d_arena_param_of(a, src) == d_arena_param_of(b, src)
}

## Every named call of the program is rewritten here or in `d_elide_alloc_expr`, which goes first and gives the
## allocators it reaches: the parser leaves one as a struct literal, and one left so to the back ends is a value of
## garbage. So this walk enters every expression and statement a call can stand in. Not a lambda: the driver makes
## it a declaration, walked in its turn. An argument is rewritten before the call it belongs to.
pub nc_rewrite_expr := fn(e : ptr(Expr), decls : rt::Vec, na : ptr(mut rt::Arena), src : ptr(u8)) {
  ## null-ok: #1069 — an arm with statements, a bare `return` or `break`, an `if` without `else` and an open bound
  if unchecked bitcast(usize, e) == 0 { return }
  match deref(e) {
    Expr::Num | Expr::BoolLit | Expr::StrLit | Expr::FloatLit | Expr::FnRef | Expr::Var | Expr::Lambda => {}
    Expr::Bin(_op, l, r) => { nc_rewrite_expr(l, decls, na, src) ; nc_rewrite_expr(r, decls, na, src) }
    Expr::If(c, t, f) => { nc_rewrite_expr(c, decls, na, src) ; nc_rewrite_expr(t, decls, na, src) ; nc_rewrite_expr(f, decls, na, src) }
    Expr::Match(sc, ah) => { nc_rewrite_expr(sc, decls, na, src) ; nc_rewrite_arms(ah, decls, na, src) }
    Expr::Call(_cs, _cl, _n, ah) => { nc_rewrite_list(ah, decls, na, src) }
    Expr::EnumLit(_es, _el, _vs, _vl, _n, ah) => { nc_rewrite_list(ah, decls, na, src) }
    Expr::ArrayLit(_n, ah) => { nc_rewrite_list(ah, decls, na, src) }
    Expr::StructLit(ss, sl, nf, fhead) => {
      nc_rewrite_list(fhead, decls, na, src)
      di := d_value_fn_idx(decls, ss, sl, na, src)
      ## #1914 — no ambient reaches here, so an allocator the call omits is refused
      if di != 0 { d_rewrite_named_call(e, ss, sl, nf, fhead, di - 1, decls, na, src, 0) }
    }
    Expr::Field(b, _fs, _fl) => { nc_rewrite_expr(b, decls, na, src) }
    Expr::Index(b, ix) => { nc_rewrite_expr(b, decls, na, src) ; nc_rewrite_expr(ix, decls, na, src) }
    Expr::Slice(b, lo, hi) => { nc_rewrite_expr(b, decls, na, src) ; nc_rewrite_expr(lo, decls, na, src) ; nc_rewrite_expr(hi, decls, na, src) }
    Expr::CompField(b, f) => { nc_rewrite_expr(b, decls, na, src) ; nc_rewrite_expr(f, decls, na, src) }
    Expr::AddrOf(p) => { nc_rewrite_expr(p, decls, na, src) }
    Expr::Deref(p) => { nc_rewrite_expr(p, decls, na, src) }
    Expr::Try(p) => { nc_rewrite_expr(p, decls, na, src) }
    Expr::Unchecked(p) => { nc_rewrite_expr(p, decls, na, src) }
    Expr::Bitcast(p, _ts, _tl) => { nc_rewrite_expr(p, decls, na, src) }
    Expr::Loop(b) => { nc_rewrite_stmts(b, decls, na, src) }
  }
}
nc_rewrite_list := fn(head : Option(ptr(mut Arg)), decls : rt::Vec, na : ptr(mut rt::Arena), src : ptr(u8)) {
  mut g : Option(ptr(mut Arg)) = head
  loop { match g { Some(gq) => { ga := deref(arg_p(gq)) ; nc_rewrite_expr(ga.e, decls, na, src) ; g = ga.next }; None => { break } } }
}
nc_rewrite_arms := fn(head : Option(ptr(mut Arm)), decls : rt::Vec, na : ptr(mut rt::Arena), src : ptr(u8)) {
  mut g : Option(ptr(mut Arm)) = head
  loop {
    match g {
      Some(gq) => {
        am := deref(arm_p(gq))
        nc_rewrite_stmts(am.body_stmts, decls, na, src)
        nc_rewrite_expr(am.body, decls, na, src)
        g = am.next
      }
      None => { break }
    }
  }
}
pub nc_rewrite_stmts := fn(head : Option(ptr(mut Stmt)), decls : rt::Vec, na : ptr(mut rt::Arena), src : ptr(u8)) {
  mut s : Option(ptr(mut Stmt)) = head
  loop {
    match s {
      Some(sq) => {
        x := deref(stmt_p(Stmt, sq))
        match x {
          Stmt::Assign(_ns, _nl, v, _nx) => { nc_rewrite_expr(v, decls, na, src) }
          Stmt::Return(v, _nx) => { nc_rewrite_expr(v, decls, na, src) }
          Stmt::ExprStmt(v, _nx) => { nc_rewrite_expr(v, decls, na, src) }
          Stmt::Break(v, _bd, _nx) => { nc_rewrite_expr(v, decls, na, src) }
          Stmt::Continue => {}
          Stmt::If(c, t, f, _nx) => { nc_rewrite_expr(c, decls, na, src) ; nc_rewrite_stmts(t, decls, na, src) ; nc_rewrite_stmts(f, decls, na, src) }
          Stmt::CompIf(c, t, f, _nx) => { nc_rewrite_expr(c, decls, na, src) ; nc_rewrite_stmts(t, decls, na, src) ; nc_rewrite_stmts(f, decls, na, src) }
          Stmt::While(c, b, _nx) => { nc_rewrite_expr(c, decls, na, src) ; nc_rewrite_stmts(b, decls, na, src) }
          Stmt::Loop(b, _nx) => { nc_rewrite_stmts(b, decls, na, src) }
          Stmt::Unchecked(b, _nx) => { nc_rewrite_stmts(b, decls, na, src) }
          Stmt::AllocWith(ae, b, _nx) => { nc_rewrite_expr(ae, decls, na, src) ; nc_rewrite_stmts(b, decls, na, src) }
          Stmt::For(_vs, _vl, lo, hi, b, _nx) => { nc_rewrite_expr(lo, decls, na, src) ; nc_rewrite_expr(hi, decls, na, src) ; nc_rewrite_stmts(b, decls, na, src) }
          Stmt::CompForRange(_vs, _vl, lo, hi, b, _nx) => { nc_rewrite_expr(lo, decls, na, src) ; nc_rewrite_expr(hi, decls, na, src) ; nc_rewrite_stmts(b, decls, na, src) }
          Stmt::CompFor(_vs, _vl, _iv, b, _nx) => { nc_rewrite_stmts(b, decls, na, src) }
          Stmt::Match(sc, ah, _nx) => { nc_rewrite_expr(sc, decls, na, src) ; nc_rewrite_arms(ah, decls, na, src) }
          Stmt::CompMatch(sc, ah, _nx) => { nc_rewrite_expr(sc, decls, na, src) ; nc_rewrite_arms(ah, decls, na, src) }
          Stmt::FieldAssign(_bs, _bl, _fs, _fl, v, _nx) => { nc_rewrite_expr(v, decls, na, src) }
          Stmt::FieldPathAssign(p, v, _nx) => { nc_rewrite_expr(p, decls, na, src) ; nc_rewrite_expr(v, decls, na, src) }
          Stmt::DerefAssign(p, v, _nx) => { nc_rewrite_expr(p, decls, na, src) ; nc_rewrite_expr(v, decls, na, src) }
          Stmt::IndexAssign(b, ix, v, _nx) => { nc_rewrite_expr(b, decls, na, src) ; nc_rewrite_expr(ix, decls, na, src) ; nc_rewrite_expr(v, decls, na, src) }
          Stmt::IndexFieldAssign(b, ix, _fs, _fl, v, _nx) => { nc_rewrite_expr(b, decls, na, src) ; nc_rewrite_expr(ix, decls, na, src) ; nc_rewrite_expr(v, decls, na, src) }
        }
        s = stmt_next(sq)
      }
      None => { break }
    }
  }
}
## The named calls in the parameter defaults of the program, each in the module that declares it. A call that takes
## a default gets the expression itself, so this goes before any call is completed.
pub nc_rewrite_defaults := fn(in out decls : rt::Vec, na : ptr(mut rt::Arena), src : ptr(u8)) {
  cnt := rt::vec_len(decls)
  NC_IN_DEFAULT = true
  for i in 0..cnt {
    d := deref(decl_at(Decl, rt::vec_get(decls, i)))
    if d.is_fn {
      nc_enter(i, d.mod_start, d.mod_len)
      for q in 0..d.arity {
        if ast::param_has_default(nc_param_of(d, q), src) { nc_rewrite_expr(d_param_default_at(d, q, src), decls, na, src) }
      }
    }
  }
  NC_IN_DEFAULT = false
  nc_drain(decls)
}

## selfhost::ir::build::raw — the builder's side of raw machine instructions (#1992): `ir::rawins` says what the
## op is.
##
## A child of `ir::build` (Modules §3): it reaches the `ib_*` helpers by bare name.
(Decl, Expr, Stmt) := ast
(raw_inst, raw_place_ok) := rawins

## What a call written like an instruction means (Declarations §6.1): the instruction, something of the program's, or
## a name whose import does not tell.
RawName := enum { RnInst, RnOwn, RnUntold }

## What the call `e` of the name `[cs, cs+cl)` means, when it is written like an instruction. A field (`s.asm(2)`),
## an element (`asm[1](2)`), a local, a parameter, and what the calling module binds to a function or a value are
## called. A function of that name in a module this one does not import is not in scope (Modules §3), so it takes
## nothing from the instruction. `jmp` names a code label, which the builder does not build.
raw_means := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), cs : usize, cl : usize) -> RawName {
  src := ib_b_src(bp)
  if not lower_asm::is_raw_instr_call(e, src, a) or str_at((src + cs), cl) == "jmp" { return RawName.RnOwn }
  if ast::ecallee_is(cs) or ib_after_dot(src, cs) or ib_name_local(bp, cs, cl) { return RawName.RnOwn }
  raw_name(bp, cs, cl)
}
## What the bare name `[cs, cs+cl)` is bound to where the function being built stands: the nearest of a declaration
## and an import (Modules §4.1), or the declaration the front half resolved the call to already.
raw_name := fn(bp : ptr(mut IbB), cs : usize, cl : usize) -> RawName {
  bv : IbB = deref(bp)
  idc : Option(u64) = ib_decl_named_at(bv.decls, bv.src, cs, cl, true)
  match idc { Some(x) => { return RawName.RnOwn }; None => {} }
  ri : i64 = lower::resolve_callee_idx(bv.decls, bv.src, cs, cl, bv.mod_s, bv.mod_n)
  im : Option(lower_ctx::CSpan) = lower::shadowing_binding_mod(bv.decls, bv.src, cs, cl, bv.mod_s, bv.mod_n, 0 - 1)
  match im {
    Some(m) => {
      at : i64 = lower::mod_anc_rank_from(bv.src, m.s, m.n, bv.mod_s, bv.mod_n)
      if ri >= 0 {
        d : Decl = deref(ib_decl_ptr(bv.decls, usize(ri)))
        if lower::mod_anc_rank_from(bv.src, d.mod_start, d.mod_len, bv.mod_s, bv.mod_n) > at { return RawName.RnOwn }
      }
      if lower::callee_name_shadowed(bv.decls, bv.src, cs, cl, bv.mod_s, bv.mod_n, at) { return RawName.RnOwn }
      return raw_import_end(bp, cs, cl, m.s, m.n)
    }
    None => {}
  }
  if lower_layout::name_means_decl_in(bv.decls, bv.src, bv.mod_s, bv.mod_n, cs, cl) { return RawName.RnOwn }
  if lower::bare_callee_own(bv.decls, bv.src, cs, cl, bv.mod_s, bv.mod_n, ri) { return RawName.RnOwn }
  RawName.RnInst
}
## Whether the program binds the bare name `[cs, cs+cl)`, for a built-in that is not an instruction (`fence`). A name
## whose import does not tell what it is counts as bound.
pub raw_name_bound := fn(bp : ptr(mut IbB), cs : usize, cl : usize) -> bool {
  w : RawName = raw_name(bp, cs, cl)
  match w { RnInst => { false }; RnOwn | RnUntold => { true } }
}
## Where the import of `[cs, cs+cl)` in the module `[ms, ms+mn)` ends, through the re-exports on the way (Modules
## §4.3): at `x86_64`, whose instructions a program may bind (Assembly §6), or at a declaration. Each hop is a
## declaration of its own, so only a cycle takes as many as there are.
raw_import_end := fn(bp : ptr(mut IbB), cs : usize, cl : usize, ms : usize, mn : usize) -> RawName {
  bv : IbB = deref(bp)
  mut ns := cs
  mut nl := cl
  mut s := ms
  mut n := mn
  for hop in 0..rt::vec_len(deref(bv.decls)) {
    h : lower::BindHead = lower::binding_head_span(bv.decls, bv.src, ns, nl, s, n)
    if h.n == 0 { return RawName.RnUntold }
    hm : Option(lower_layout::ModSpan) = lower_layout::head_module_at(bv.decls, bv.src, h.s, h.n)
    match hm {
      Some(m) => { s = m.s; n = m.l }
      None => {
        if str_at((bv.src + h.s), h.n) == "x86_64" and lower_ctx::streq(bv.src, h.ts, h.tn, cs, cl) { return RawName.RnInst }
        ## A library module has no place in the program's tree; its path is its name.
        s = h.s
        n = h.n
      }
    }
    ns = h.ts
    nl = h.tn
    if lower::callee_in_module(bv.decls, bv.src, ns, nl, s, n) >= 0 { return RawName.RnOwn }
    if lower_layout::name_means_decl_in(bv.decls, bv.src, s, n, ns, nl) { return RawName.RnOwn }
  }
  RawName.RnUntold
}
raw_path_char := fn(c : str) -> bool { c == ":" or lower::fnval::ecallee_ident_char(c) }
## Whether the path `m::f` of the value `v` ends at an instruction of `x86_64`, which has no address (Assembly §6).
pub raw_inst_value := fn(bp : ptr(mut IbB), v : ptr(Expr)) -> bool {
  bv : IbB = deref(bp)
  ts := lower_layout::ex_var_ns(v)
  tn := lower_layout::ex_var_nl(v)
  if tn == 0 or ts < 3 or str_at((bv.src + ts - 2), 2) != "::" { return false }
  ## The parser keeps the last segment of a path; the head stands before it.
  he := ts - 2
  mut s := he
  while s > 0 and raw_path_char(str_at((bv.src + s - 1), 1)) { s = s - 1 }
  cut := he - s
  if cut == 0 { return false }
  mut h := lower::plain_module_alias(bv.decls, bv.src, s, cut, bv.mod_s, bv.mod_n)
  if h.n == 0 { h = lower_ctx::CSpan(s = s, n = cut) }
  hm : Option(lower_layout::ModSpan) = lower_layout::head_module_at(bv.decls, bv.src, h.s, h.n)
  match hm {
    Some(m) => {
      if lower::callee_in_module(bv.decls, bv.src, ts, tn, m.s, m.l) >= 0 { return false }
      w : RawName = raw_import_end(bp, ts, tn, m.s, m.l)
      match w { RnInst => { true }; RnOwn | RnUntold => { false } }
    }
    None => { str_at((bv.src + h.s), h.n) == "x86_64" }
  }
}
## Build the statement `e` when it is an instruction; false leaves it to the caller. One apart from the run of
## the others is refused (`ir::rawins`), and so is a name whose import does not tell what it is.
pub raw_stmt := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), cs : usize, cl : usize) -> bool {
  w : RawName = raw_means(bp, a, e, cs, cl)
  match w {
    RnOwn => { return false }
    RnUntold => { ib_refuse_call(bp, e, NyWhy.NwOutside, Construct.ECallUnbound); return true }
    RnInst => {}
  }
  bv : IbB = deref(bp)
  if not raw_place_ok(bv.f, fn_ninst(bv.f)) { ib_refuse_call(bp, e, NyWhy.NwOutside, Construct.ECallBuiltin); return true }
  i := emit(bv.f, a, raw_inst(e, cs))
  true
}
raw_expr := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr)) -> bool {
  match deref(e) {
    Expr::Call(cs, cl, na, ah) => { raw_stmt(bp, a, e, cs, cl) }
    ## wildcard-ok: an instruction is a call and nothing else
    _ => { false }
  }
}
## The statements of a naked body: instructions, and blocks `unchecked { … }` of them.
raw_naked_stmts := fn(bp : ptr(mut IbB), in out a : rt::Arena, head : Option(ptr(mut Stmt))) -> bool {
  mut sp := head
  loop {
    match sp {
      Some(h) => {
        q : ptr(mut Stmt) = h
        match deref(q) {
          Stmt::ExprStmt(e, nx) => { if not raw_expr(bp, a, e) { return false }; sp = nx }
          Stmt::Unchecked(b, nx) => { if not raw_naked_stmts(bp, a, b) { return false }; sp = nx }
          ## wildcard-ok: a naked body is instructions; every other statement needs a frame (Functions §6.4)
          _ => { return false }
        }
      }
      None => { break }
    }
  }
  true
}
## The body of the `@abi(naked)` function `d`: instructions only, the last of them its tail when the source ends
## in an expression. Answers false for any other body, an empty one included.
pub raw_naked_body := fn(bp : ptr(mut IbB), in out a : rt::Arena, d : Decl) -> bool {
  if not raw_naked_stmts(bp, a, d.body_stmts) { return false }
  if expr_present(d.value) and not lower_layout::ex_is_no_tail(d.value) and not raw_expr(bp, a, d.value) { return false }
  bv : IbB = deref(bp)
  not bv.failed and fn_ninst(bv.f) != 0
}

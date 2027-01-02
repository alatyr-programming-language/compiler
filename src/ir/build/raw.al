## selfhost::ir::build::raw — the builder's side of raw machine instructions (#1992): `ir::rawins` says what the
## op is.
##
## A child of `ir::build` (Modules §3): it reaches the `ib_*` helpers by bare name.
(Decl, Expr, Stmt) := ast
(raw_inst, raw_place_ok) := rawins

## Whether the call `e` of the name `[cs, cs+cl)` is an instruction: written like one, and the name means nothing
## of the program's there (Declarations §6.1). A field (`s.asm(2)`), an element (`asm[1](2)`), a local, a
## parameter, and what the calling module binds to a function or a value are called. A function of that name in a
## module this one does not import is not in scope (Modules §3), so it takes nothing from the instruction. `jmp`
## names a code label, which the builder does not build.
raw_is := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), cs : usize, cl : usize) -> bool {
  src := ib_b_src(bp)
  if not lower_asm::is_raw_instr_call(e, src, a) or str_at((src + cs), cl) == "jmp" { return false }
  if ast::ecallee_is(cs) or ib_after_dot(src, cs) or ib_name_local(bp, cs, cl) { return false }
  not raw_name_bound(bp, cs, cl)
}
## Whether the calling module binds the bare name `[cs, cs+cl)`: to a function, an overload set, a value or a type,
## or the front half resolved the call to a declaration already. An import binds the name whatever it leads to:
## `bare_callee_own` follows one step of it, so its "no" about a re-export (Modules §4.3) says nothing.
pub raw_name_bound := fn(bp : ptr(mut IbB), cs : usize, cl : usize) -> bool {
  bv : IbB = deref(bp)
  idc : Option(u64) = ib_decl_named_at(bv.decls, bv.src, cs, cl, true)
  match idc { Some(x) => { return true }; None => {} }
  if lower_layout::name_means_decl_in(bv.decls, bv.src, bv.mod_s, bv.mod_n, cs, cl) { return true }
  im : Option(lower_ctx::CSpan) = lower::shadowing_binding_mod(bv.decls, bv.src, cs, cl, bv.mod_s, bv.mod_n, 0 - 1)
  match im { Some(m) => { return true }; None => {} }
  ri : i64 = lower::resolve_callee_idx(bv.decls, bv.src, cs, cl, bv.mod_s, bv.mod_n)
  lower::bare_callee_own(bv.decls, bv.src, cs, cl, bv.mod_s, bv.mod_n, ri)
}
## Build the statement `e` when it is an instruction; false leaves it to the caller. One apart from the run of
## the others is refused (`ir::rawins`).
pub raw_stmt := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr), cs : usize, cl : usize) -> bool {
  if not raw_is(bp, a, e, cs, cl) { return false }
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

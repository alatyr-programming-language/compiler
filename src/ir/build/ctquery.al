## selfhost::ir::build::ctquery — a capability query as a `comptime if` condition (#1992; Comptime §6.1):
## `compiles(e)`, `resolves(e)`, `resolves(f, x, …)`. The operand is inspected and never evaluated.
##
## A child of `ir::build` (Modules §3): it reaches the `ib_*` helpers by bare name.
##
## The emitters' evaluator (`lower::comptime_query_in`) answers. It answers "no" for an expression form it does
## not know, takes a function of another module for an unqualified callee, and passes an argument whose type it
## does not know. So the builder takes an answer only where none of these can have made it (`cq_no`, `cq_yes`);
## any other query keeps the function with its legacy emitter.
(Expr, Decl) := ast
arg_p := ast::arg_p
arg_any := ast::arg_any
streq := lower_ctx::streq

## The answer to the query call `[cs, cs+cl)(ah)` of `na` operands, or `None` when it is not one the builder takes.
pub cq_answer := fn(bp : ptr(mut IbB), in out a : rt::Arena, cs : usize, cl : usize, na : usize, ah : Option(ptr(mut Arg))) -> Option(bool) {
  bv : IbB = deref(bp)
  nm := lower_layout::intrinsic_callee(bv.decls, bv.src, cs, cl)
  types := nm == "compiles"
  if not types and nm != "resolves" { return Option(bool).None }
  ## Inside an instance, a substituted body or a comptime loop the operand may hold a name bound there.
  match bv.gen { Some(gq) => { return Option(bool).None }; None => {} }
  if bv.inl != 0 or wb_len(bv.ct) != 0 { return Option(bool).None }
  d : Decl = deref(ib_decl_ptr(bv.decls, bv.di))
  ao : Option(i64) = lower::comptime_query_in(bv.decls, bv.src, d, ah, na, a, types)
  match ao {
    Some(v) => {
      if v != 0 {
        if cq_yes(bp, a, na, ah) { return Option(bool).Some(true) }
      } else {
        if cq_no(bp, a, ah) { return Option(bool).Some(false) }
      }
    }
    None => {}
  }
  Option(bool).None
}
## Is no declaration of the program, no built-in and no binding here named `[s, s+n)`?
cq_undeclared := fn(bp : ptr(mut IbB), s : usize, n : usize) -> bool {
  bv : IbB = deref(bp)
  if ib_bound(bp, s, n) or ib_span_is_qualified(bv.src, s, n) or sema::is_builtin_callee(bv.src, s, n) { return false }
  cnt := rt::vec_len(deref(bv.decls))
  th := lower_layout::lni_hash(bv.src, s, n)
  mut j := lower_layout::lni_lo(bv.decls, cnt, th)
  je := lower_layout::lni_hi(bv.decls, cnt, th)
  while j < je {
    d : Decl = deref(ib_decl_ptr(bv.decls, lower_layout::lni_at(bv.decls, cnt, j)))
    if d.name_len == n and streq(bv.src, d.name_start, d.name_len, s, n) { return false }
    j = j + 1
  }
  true
}
## The plain function `[s, s+n)` names here, when it names one.
cq_fn := fn(bp : ptr(mut IbB), in out a : rt::Arena, s : usize, n : usize) -> Option(u64) {
  if ib_bound(bp, s, n) { return Option(u64).None }
  ce : IbCallee = ib_callee(bp, a, s, n)
  match ce {
    CeFn(di) => { Option(u64).Some(di) }
    CeGen(g) => { Option(u64).None }
    CeNo(c) => { Option(u64).None }
  }
}
## May "no" be taken for the operands `ah`? Each is of a form the evaluator knows, and each name in it is one
## it reads as this function does: a function called here, or a name nothing declares.
cq_no := fn(bp : ptr(mut IbB), in out a : rt::Arena, ah : Option(ptr(mut Arg))) -> bool {
  mut g := ah
  loop {
    match g {
      Some(gq) => {
        ga := deref(arg_p(gq))
        if not cq_no_expr(bp, a, ga.e) { return false }
        g = ga.next
      }
      None => { break }
    }
  }
  true
}
cq_no_expr := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr)) -> bool {
  match deref(e) {
    Expr::Num | Expr::BoolLit | Expr::FloatLit | Expr::StrLit => { true }
    ## A function's name alone is an operand of `resolves(f, x)`.
    Expr::Var(s, n) => { cq_undeclared(bp, s, n) or option_some(cq_fn(bp, a, s, n)) }
    Expr::Bin(op, l, r) => { cq_no_expr(bp, a, l) and cq_no_expr(bp, a, r) }
    Expr::Call(cs, cl, na, ah) => { (cq_undeclared(bp, cs, cl) or option_some(cq_fn(bp, a, cs, cl))) and cq_no(bp, a, ah) }
    Expr::StructLit(ss, sl, nf, fh) => { cq_struct_ok(bp, ss, sl, nf, fh) }
    Expr::If | Expr::Match | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::ArrayLit | Expr::Index
      | Expr::Try | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast
      | Expr::Loop => { false }
  }
}
option_some := fn(o : Option(u64)) -> bool { match o { Some(x) => { true }; None => { false } } }
## May "yes" be taken? For a literal, and for a call of a plain function this function calls too, whose every
## argument has a type the evaluator compared with its parameter's.
cq_yes := fn(bp : ptr(mut IbB), in out a : rt::Arena, na : usize, ah : Option(ptr(mut Arg))) -> bool {
  match ah {
    Some(gq) => {
      ga := deref(arg_p(gq))
      if na == 1 { return cq_yes_expr(bp, a, ga.e) }
      match deref(ga.e) {
        Expr::Var(s, n) => { return option_some(cq_fn(bp, a, s, n)) and cq_yes_args(bp, a, ga.next) }
        Expr::Num | Expr::BoolLit | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit | Expr::Field
          | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try
          | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef
          | Expr::Bitcast | Expr::Loop => {}
      }
    }
    None => {}
  }
  false
}
cq_yes_args := fn(bp : ptr(mut IbB), in out a : rt::Arena, ah : Option(ptr(mut Arg))) -> bool {
  mut g := ah
  loop {
    match g {
      Some(gq) => {
        ga := deref(arg_p(gq))
        if not cq_yes_expr(bp, a, ga.e) { return false }
        g = ga.next
      }
      None => { break }
    }
  }
  true
}
cq_yes_expr := fn(bp : ptr(mut IbB), in out a : rt::Arena, e : ptr(Expr)) -> bool {
  match deref(e) {
    ## A larger literal may not fit its parameter, which the evaluator does not ask.
    Expr::Num(v, s, n) => { v >= 0 and v <= 127 }
    Expr::BoolLit | Expr::FloatLit | Expr::StrLit => { true }
    Expr::Call(cs, cl, na, ah) => { option_some(cq_fn(bp, a, cs, cl)) and cq_yes_args(bp, a, ah) }
    Expr::StructLit(ss, sl, nf, fh) => { cq_struct_ok(bp, ss, sl, nf, fh) }
    Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref
      | Expr::ArrayLit | Expr::Index | Expr::Try | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda
      | Expr::FnRef | Expr::Bitcast | Expr::Loop => { false }
  }
}
## Is `S(…)` a literal of a plain struct that gives every field, each an integer field and a small literal?
cq_struct_ok := fn(bp : ptr(mut IbB), ss : usize, sl : usize, nf : usize, fh : Option(ptr(mut Arg))) -> bool {
  bv : IbB = deref(bp)
  if ib_bound(bp, ss, sl) { return false }
  di := lower_layout::struct_decl_of(bv.decls, bv.src, ss, sl)
  if di < 0 { return false }
  d : Decl = deref(ib_decl_ptr(bv.decls, usize(di)))
  if d.is_generic { return false }
  mut f := d.fields_head
  mut g := fh
  loop {
    match f {
      Some(fq) => {
        fd := deref(ast::fld_p(fq))
        if not sema::sema_int_overload_param(bv.src, fd.ts, fd.tl) { return false }
        match g {
          Some(gq) => {
            ga := deref(arg_p(gq))
            lo : Option(i64) = ib_num_value(ga.e)
            match lo { Some(v) => { if v < 0 or v > 127 { return false } }; None => { return false } }
            g = ga.next
          }
          None => { return false }
        }
        f = fd.next
      }
      None => { break }
    }
  }
  not arg_any(g)
}

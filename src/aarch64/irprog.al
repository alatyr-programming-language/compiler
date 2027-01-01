## selfhost::aarch64::irprog — a whole AArch64 program from the shared IR alone (#2188, epic #2187).
##
## `emit_a64_program` takes each function from the shared IR when it can and from the legacy emitter when
## it cannot, over a declaration list the driver pruned by bare name. Here there is no legacy function:
## - the program is the entry `main` and what its IR references, followed symbol by symbol, so a callee is
##   the declaration the builder resolved and two functions of one name in two modules are two functions
##   (their labels are module-qualified, Modules §6.1);
## - a function the builder, the verifier or the selector refuses is a located refusal on stderr. The
##   program then has no output (I11): a caller of it could only trap.
##
## Names carry the `ap64_` prefix: same-stem child modules share one namespace (#871).
(Decl) := ast

## What the program reaches, in the order it was first referenced (`queue`), and for each entry whether it
## is in that queue (`seen`). An entry below `ndecl` is that declaration; `ndecl + ii` is mono's generic
## instance `ii`.
Ap64Reach := struct { ndecl : usize, queue : ptr(mut ir::WBuf), seen : ptr(mut ir::WBuf) }

## How many functions the last `emit_a64_ir_program` refused; the verb exits 1 when any was.
mut AP64_REFUSED : usize = 0
pub ap64_refused := fn() -> usize { AP64_REFUSED }

ap64_put := fn(in out sb : rt::StrBuf, s : str) { k := rt::push_str(sb, s) }

## Add entry `e` once. Both tables were reserved for every entry, so neither grows here.
ap64_reach := fn(w : Ap64Reach, in out a : rt::Arena, e : usize) {
  if ir::wb_get(w.seen, e) != 0 { return }
  s := ir::wb_set(w.seen, e, 1)
  q := ir::wb_push(w.queue, a, e)
}
## Entry `e` as an index in mono's list; `None` when it is a plain declaration.
ap64_inst := fn(w : Ap64Reach, e : usize) -> Option(usize) {
  if e < w.ndecl { return Option(usize).None }
  Option(usize).Some(e - w.ndecl)
}
## The declaration of entry `e`: an instance's is its generic.
ap64_decl := fn(w : Ap64Reach, e : usize) -> usize {
  io : Option(usize) = ap64_inst(w, e)
  match io {
    Some(ii) => {
      n : lower_layout::Inst = sa_inst_at(ii)
      n.gi
    }
    None => { e }
  }
}
## Add everything the program `p` of one function references. An instance mono did not collect is left out:
## the selector refuses the call that names it, which is the line the user needs.
ap64_reach_syms := fn(w : Ap64Reach, in out a : rt::Arena, p : ir::IrProg, src : ptr(u8)) {
  n := ir::prog_nsyms(p)
  mut i : usize = 0
  while i < n {
    s := ir::SymId(i)
    t : Option(ir::IrTArgs) = ir::sym_targs(p, s)
    match t {
      Some(targs) => {
        ii : Option(usize) = lower::mono_inst_index_at(src, ir::sym_decl(p, s), targs)
        match ii { Some(k) => { ap64_reach(w, a, w.ndecl + k) }; None => {} }
      }
      None => { ap64_reach(w, a, ir::sym_decl(p, s)) }
    }
    i = i + 1
  }
}

## What a symbol of the program is: a label it defines, a name an `@extern` declaration imports, or a name
## `@export` gives. Two of one text are two things, but for an import: it may be named twice, and it may name
## what the program exports.
Ap64Sym := enum { YsLabel, YsImport, YsExport }
ap64_sym_code := fn(k : Ap64Sym) -> usize { match k { YsLabel => { 0 }; YsImport => { 1 }; YsExport => { 2 } } }
## Claim the text `labels` ends with, from `at` on, for a symbol of kind `k`: false when the program has it
## for another thing. `c` of module `a::b` and `b__c` of module `a` share one label, and so do the instance
## `f(u64)` and a function `f__u64`, or a root function `write` and the C one. `labels` holds the claimed
## texts end to end, `ends` for each where it ends and its kind; both were reserved for every entry.
ap64_claim := fn(in out labels : rt::StrBuf, ends : ptr(mut ir::WBuf), in out a : rt::Arena, at : usize, k : Ap64Sym) -> bool {
  n := labels.len - at
  kc := ap64_sym_code(k)
  mut from : usize = 0
  mut j : usize = 0
  while j < ir::wb_len(ends) {
    to := ir::wb_get(ends, j)
    oc := ir::wb_get(ends, j + 1)
    if to - from == n and str_at(labels.data + from, n) == str_at(labels.data + at, n) {
      labels.len = at
      ## A second import of the name, or an import and the export it names, which then owns it.
      if kc == 1 { return oc != 0 }
      if kc == 2 and oc == 1 { s := ir::wb_set(ends, j + 1, 2); return true }
      return false
    }
    from = to
    j = j + 2
  }
  q := ir::wb_push(ends, a, labels.len)
  q2 := ir::wb_push(ends, a, kc)
  true
}
## Claim every symbol entry `d` brings: the label of a function or a global and its `@export` name, or the
## name it imports.
ap64_claim_decl := fn(in out labels : rt::StrBuf, ends : ptr(mut ir::WBuf), in out a : rt::Arena, decls : ptr(rt::Vec), src : ptr(u8), d : Decl, inst : Option(usize)) -> bool {
  at := labels.len
  im := lower::extern_symbol(src, d.name_start, d.name_len)
  if im.n != 0 {
    ap64_put(labels, str_at((src + im.s), im.n))
    return ap64_claim(labels, ends, a, at, Ap64Sym.YsImport)
  }
  if not d.is_fn {
    ## A global has a prefix of its own on macOS, so it is not C's function of that name.
    sa_glob_pre(labels)
    lower_layout::push_decl_global_label(labels, decls, src, d)
    return ap64_claim(labels, ends, a, at, Ap64Sym.YsLabel)
  }
  match inst {
    Some(ii) => { sa_inst_label(labels, src, d, sa_inst_targs(ii)); return ap64_claim(labels, ends, a, at, Ap64Sym.YsLabel) }
    None => { sa_fn_label(labels, decls, src, d, a) }
  }
  if not ap64_claim(labels, ends, a, at, Ap64Sym.YsLabel) { return false }
  ex := lower::export_name(src, d.name_start, d.name_len)
  if ex.n == 0 { return true }
  at2 := labels.len
  ap64_put(labels, str_at((src + ex.s), ex.n))
  ap64_claim(labels, ends, a, at2, Ap64Sym.YsExport)
}
## Does the declaration named at `[ns, ns+nl)` have an `@export`, before its name or before its value? Asked
## where `lower::export_name` reads no name: a bare one, or one with a space or a comment around the name.
ap64_has_export := fn(src : ptr(u8), ns : usize, nl : usize) -> bool {
  vo : Option(usize) = ir::build::ib_value_attr(src, ns, nl, "export")
  match vo { Some(v) => { return true }; None => {} }
  mut p := ns
  while p > 0 {
    c := str_at((src + p - 1), 1)
    if c == " " or c == "\t" or c == "\r" { p = p - 1 }
    else if c == "\n" {
      ## A comment ends the line above, or is all of it.
      p = p - 1
      mut q := p
      while q > 1 and str_at((src + q - 1), 1) != "\n" { q = q - 1; if str_at((src + q - 1), 2) == "##" { p = q - 1 } }
    }
    else if c == ")" {
      mut depth := 1
      p = p - 1
      while p > 0 and depth > 0 {
        b := str_at((src + p - 1), 1)
        if b == ")" { depth = depth + 1 } else if b == "(" { depth = depth - 1 }
        p = p - 1
      }
    }
    else {
      e := p
      while p > 0 and lower_layout::ll_ident_byte(src, p - 1) { p = p - 1 }
      w := str_at((src + p), e - p)
      if w != "pub" and w != "mut" {
        if e == p or p == 0 or str_at((src + p - 1), 1) != "@" { return false }
        if w == "export" { return true }
        p = p - 1
      }
    }
  }
  false
}
## Add every function with an `@export`: its symbol is emitted whether the program calls it or not (Modules
## §6.4). Called once the program has a call of an `@extern` function: what it imports may call them back, and
## without one they are what they were, a start-up function of the program's own among them. A declared
## `_start` is the entry of another start-up than this one, and is left out. An export C could not call by the
## rule its body is built by is refused, and so is one this verb would leave out.
ap64_reach_exports := fn(w : Ap64Reach, in out a : rt::Arena, decls : ptr(rt::Vec), src : ptr(u8), in out eb : rt::StrBuf) {
  mut i : usize = 0
  while i < w.ndecl {
    d : Decl = deref(lower_ctx::decl_get(decls, i))
    if d.name_len != 0 {
      ex := lower::export_name(src, d.name_start, d.name_len)
      mut no := ""
      if ex.n == 0 { if ap64_has_export(src, d.name_start, d.name_len) { no = "this verb reads an `@export` only as `@export(\"name\")`" } }
      else if d.kind != lower_layout::DECL_KIND_FN { no = "this verb gives no global its `@export` name" }
      else if str_at((src + ex.s), ex.n) != "_start" {
        if ir::build::ib_callc_sig_ok(decls, src, d) { ap64_reach(w, a, i) }
        else { no = "C cannot call its `@export` by the convention its body is built for" }
      }
      if no.len != 0 {
        ap64_refuse_head(eb, src, d, Option(usize).None)
        ap64_put(eb, no)
        ap64_refuse_tail(eb, src, d.name_start)
      }
    }
    i = i + 1
  }
}

## `alatyr: aarch64-ir: <module>::<fn> cannot be emitted: ` — the head of a refusal line. An instance adds
## its label, which says at what type arguments.
ap64_refuse_head := fn(in out eb : rt::StrBuf, src : ptr(u8), d : Decl, inst : Option(usize)) {
  AP64_REFUSED = AP64_REFUSED + 1
  ap64_put(eb, "alatyr: aarch64-ir: ")
  ir::put_qual_name(eb, src, d)
  match inst {
    Some(ii) => { ap64_put(eb, " (instance "); sa_inst_label(eb, src, d, sa_inst_targs(ii)); ap64_put(eb, ")") }
    None => {}
  }
  ap64_put(eb, " cannot be emitted: ")
}
## The rest of the line, ` at <file>:<line>:<col>`, and the line's flush.
ap64_refuse_tail := fn(in out eb : rt::StrBuf, src : ptr(u8), at : usize) {
  ap64_put(eb, " at ")
  ir::put_src_loc(eb, src, at)
  ap64_put(eb, "\n")
  w := rt::sb_flush(eb, 2)
  if w < 0 { panic("selfhost: aarch64-ir — a refusal could not be written to stderr") }
  eb.len = 0
}

## The function `main` of the entry module `[ems, ems+eml)`.
ap64_entry := fn(decls : ptr(rt::Vec), src : ptr(u8), ems : usize, eml : usize) -> Option(usize) {
  cnt := rt::vec_len(deref(decls))
  mut i : usize = 0
  while i < cnt {
    d : Decl = deref(lower_ctx::decl_get(decls, i))
    if d.kind == lower_layout::DECL_KIND_FN and str_at((src + d.name_start), d.name_len) == "main" and d.mod_len == eml {
      if str_at((src + d.mod_start), d.mod_len) == str_at((src + ems), eml) { return Option(usize).Some(i) }
    }
    i = i + 1
  }
  Option(usize).None
}
## `_start`: call `main` and exit with its result, 0 when it has none (ABI appendix §3.3), the wrapper
## `emit_a64_program` writes. On macOS `dyld` calls it as a function, so it keeps a frame, and the process
## ends through `libSystem`'s `exit`; the link names it, `ld -lSystem -e __start`.
ap64_start := fn(in out sb : rt::StrBuf, decls : ptr(rt::Vec), src : ptr(u8), d : Decl, a : rt::Arena) {
  if sa_macho() {
    ap64_put(sb, ".text\n.p2align 2\n.global __start\n__start:\n  stp x29, x30, [sp, #-16]!\n  mov x29, sp\n  bl _")
    sa_fn_label(sb, decls, src, d, a)
    if d.ret_tl == 0 { ap64_put(sb, "\n  mov x0, #0") }
    ap64_put(sb, "\n  bl _exit\n  brk #0\n")
    return
  }
  ap64_put(sb, ".text\n.global _start\n_start:\n  bl ")
  sa_fn_label(sb, decls, src, d, a)
  if d.ret_tl == 0 { ap64_put(sb, "\n  mov x0, #0") }
  ap64_put(sb, "\n  mov x8, #93\n  svc #0\n")
}

## Emit the program whose entry module is `[ems, ems+eml)` into `sb`. When any reachable function is
## refused, `sb` is left empty and `ap64_refused` answers how many were. `macho` asks for Mach-O text (#2206).
pub emit_a64_ir_program := fn(decls : ptr(rt::Vec), in out sb : rt::StrBuf, src : ptr(u8), src_n : usize, a0 : rt::Arena, ems : usize, eml : usize, macho : bool) {
  mut a := a0
  sa_set_macho(macho)
  ## The builder reads the tree with the identity-class `bitcast`s in place; it un-erases and re-erases
  ## them around each function, so they are erased here once, as in `emit_a64_program` (#1781).
  ast::bitcast_identity_erase(unchecked bitcast(usize, a.base), unchecked bitcast(usize, a.base) + a.off) ## unchecked-ok: the arena's own base address as the range bound the erasure compares node addresses with.
  ast::set_src_extent(src_n)
  AP64_REFUSED = 0
  mark := sb.len
  mut eb := rt::strbuf(a, 65536)
  cnt := rt::vec_len(deref(decls))
  io : Option(ptr(mut lower_layout::IVec)) = lower::mono_insts_opt()
  ninst := match io { Some(v) => { lower_layout::ivec_len(v) }; None => { 0 } }
  sw := ir::wb_new(a, cnt + ninst + 1)
  qw := ir::wb_new(a, cnt + ninst + 1)
  mut i : usize = 0
  while i < cnt + ninst { z := ir::wb_push(sw, a, 0); i = i + 1 }
  w := Ap64Reach(ndecl = cnt, queue = qw, seen = sw)
  ends := ir::wb_new(a, (cnt + ninst) * 4 + 8)
  mut labels := rt::strbuf(a, 65536 + (cnt + ninst) * 256)
  ## The wrapper's own label; a `_start` the program declares is never reached (`d_compile_file_multi`).
  ap64_put(labels, "_start")
  sl := ap64_claim(labels, ends, a, 0, Ap64Sym.YsLabel)
  ## The Mach-O wrapper calls `libSystem`'s `exit`.
  if macho {
    at := labels.len
    ap64_put(labels, "exit")
    xl := ap64_claim(labels, ends, a, at, Ap64Sym.YsImport)
  }
  eo : Option(usize) = ap64_entry(decls, src, ems, eml)
  match eo {
    Some(e) => {
      ap64_reach(w, a, e)
      ed : Decl = deref(lower_ctx::decl_get(decls, e))
      ap64_start(sb, decls, src, ed, a)
    }
    None => {
      AP64_REFUSED = 1
      ap64_put(eb, "alatyr: aarch64-ir: the entry module has no function `main`")
      ap64_refuse_tail(eb, src, ems)
      sa_set_macho(false)
      return
    }
  }
  mut imports := false
  ir::ap_set_all_ir(true)
  mut k : usize = 0
  while k < ir::wb_len(w.queue) {
    e := ir::wb_get(w.queue, k)
    d : Decl = deref(lower_ctx::decl_get(decls, ap64_decl(w, e)))
    inst : Option(usize) = ap64_inst(w, e)
    if not imports and d.is_fn and lower::extern_symbol(src, d.name_start, d.name_len).n != 0 {
      imports = true
      ap64_reach_exports(w, a, decls, src, eb)
    }
    if not ap64_claim_decl(labels, ends, a, decls, src, d, inst) {
      ap64_refuse_head(eb, src, d, inst)
      ap64_put(eb, "another symbol of the program has the same name")
      ap64_refuse_tail(eb, src, d.name_start)
    } else if d.is_fn and lower::extern_symbol(src, d.name_start, d.name_len).n == 0 { ap64_fn(w, decls, e, d, sb, eb, src, a) }
    k = k + 1
  }
  ir::ap_set_all_ir(false)
  if AP64_REFUSED != 0 {
    sb.len = mark
    sa_set_macho(false)
    return
  }
  ap64_put(sb, ".data\n")
  k = 0
  while k < ir::wb_len(w.queue) {
    d : Decl = deref(lower_ctx::decl_get(decls, ap64_decl(w, ir::wb_get(w.queue, k))))
    if not d.is_fn and lower::extern_symbol(src, d.name_start, d.name_len).n == 0 { emit_a64_global(d, sb, decls, src, a) }
    k = k + 1
  }
  sa_set_macho(false)
}
## Refuse `d` for the call whose name is at `cs`, which leaves out an argument. An operator has no place for one.
ap64_refuse_open := fn(in out eb : rt::StrBuf, src : ptr(u8), d : Decl, inst : Option(usize), cs : usize, why : str) {
  ap64_refuse_head(eb, src, d, inst)
  ap64_put(eb, why)
  if ast::span_is_synthetic(cs) { ap64_put(eb, "; call the operator's function by its name, with every argument") } else { ap64_put(eb, "; pass every argument") }
  ap64_refuse_tail(eb, src, driver::named_call::nc_place(d, cs))
}
## One reachable function: its code and what it references, or its refusal. Its IR lives in a copy of `a`,
## given back when it is done.
ap64_fn := fn(w : Ap64Reach, decls : ptr(rt::Vec), e : usize, d : Decl, in out sb : rt::StrBuf, in out eb : rt::StrBuf, src : ptr(u8), a : rt::Arena) {
  inst : Option(usize) = ap64_inst(w, e)
  co : Option(usize) = driver::named_call::nc_open_callee(deref(decls), ap64_decl(w, e))
  match co {
    Some(cs) => {
      ap64_refuse_open(eb, src, d, inst, cs, "this call leaves out arguments, and more than one function may be the one it calls (Functions §1.4), which is not supported yet")
      return
    }
    None => {}
  }
  od : Option(usize) = driver::named_call::nc_open_default(deref(decls), ap64_decl(w, e), src)
  match od {
    Some(cs) => {
      ap64_refuse_open(eb, src, d, inst, cs, "this call takes a default that names what the calling function may name otherwise, which is not supported yet (#2422)")
      return
    }
    None => {}
  }
  mut fa := a
  p := ir::prog_new(fa)
  mut why := ir::build::BuildWhy(c = ir::Construct.CEmpty, w = ir::build::NyWhy.NwOutside, span = u64(d.name_start))
  vf := ir::verify_failures()
  driver::named_call::nc_unsettled_begin()
  r : A64Sel = a64_isel_ir(p, decls, ap64_decl(w, e), inst, sb, src, fa, why)
  uo : Option(usize) = driver::named_call::nc_unsettled_at()
  match uo {
    Some(cs) => {
      if driver::named_call::nc_unsettled_shared() {
        ap64_refuse_head(eb, src, d, inst)
        ap64_put(eb, "more than one function may be the one this call means, and a local that has the name of a module-level value leaves the types here uncertain (#432); give the local another name and pass every argument")
        ap64_refuse_tail(eb, src, driver::named_call::nc_place(d, cs))
      } else {
        ap64_refuse_open(eb, src, d, inst, cs, "this call may leave out arguments, and more than one function may be the one it calls (Functions §1.4), which is not supported yet")
      }
      return
    }
    None => {}
  }
  match r {
    AsSelected(words) => {
      ap64_reach_syms(w, fa, p, src)
      ## `_start` passes no x8 (`ap64_start`), and the process has no use for such a result.
      if e == ir::wb_get(w.queue, 0) and sa_res_wide(words) {
        ap64_refuse_head(eb, src, d, inst)
        ap64_put(eb, "the entry `main` returns more words than its wrapper receives")
        ap64_refuse_tail(eb, src, d.name_start)
      }
    }
    AsUnbuilt => {
      ap64_refuse_head(eb, src, d, inst)
      if ir::verify_failures() != vf { ap64_put(eb, "the verifier refused its IR") } else {
        c : ir::Construct = why.c
        ap64_put(eb, "the shared IR does not build `")
        ir::put_construct(eb, c)
        ap64_put(eb, "`")
      }
      ap64_refuse_tail(eb, src, usize(why.span))
    }
    AsRefused(at) => {
      ap64_refuse_head(eb, src, d, inst)
      if sa_macho() and d.kind == lower_layout::DECL_KIND_SYSCALL { ap64_put(eb, "macOS has no `@abi(syscall)`, `libSystem` is its interface") }
      else { ap64_put(eb, "the aarch64 selector does not select it") }
      ap64_refuse_tail(eb, src, at)
      ap64_reach_syms(w, fa, p, src)
    }
  }
}

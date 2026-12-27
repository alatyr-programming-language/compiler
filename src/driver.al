## selfhost::driver — ties the passes into ONE compile function.
##
## This is the integration point of the self-hosted compiler tree: it composes the
## sibling passes — `lexer::lex_all` (source → `Vec(Token)`), `parser::parse_program`
## (tokens → `Vec(Decl)`), and `lower::emit_program` (the `Decl`s → x86_64 GAS) — into a
## single `compile(src, …) -> StrBuf` that produces assembly for a complete program. For
## legacy/default `_start` builds without a source `_start`, the driver still emits a small
## `_start -> <module>__main` process-exit wrapper; custom manifest entries are real linker
## symbols emitted by the lower (for example via `@export("name")`). Assembled + linked + run
## by the harness, the artifact's exit code proves the self-host tree compiles a
## REAL Alatyr program end to end (real source → self-host lex/parse/lower → real machine
## code → correct exit code).
##
## A value built by `parser.al` flows into `lower.al` unchanged because both reference the
## one shared `ast::Decl`/`ast::Expr` (the AST unification). The pass-specific state types
## (`parser::PC`, `lower::LCtx`/`SlotEntry`) stay local to their modules; `compile` only
## touches the public surface (`lex_all`, `parse_program`, `emit_program`).
##
## NOTE on the entry convention: the synthesized default `_start` does `call <module>__main` then
## moves `%rax` into `%rdi` and invokes `syscall` 60 (exit). A custom raw entry naming an ordinary
## no-parameter function receives the same generated call/exit wrapper, and that wrapper is emitted
## UNDER THE ENTRY DECLARATION'S OWN LINKER SYMBOL — its exact `@export` when it has one, else its
## Modules §6.1 spelling — because Tooling §2.2 passes exactly that symbol to `ld -e`. An `@abi(naked)`
## entry remains programmer-owned and is passed through unchanged.
vec := alloc::vec
## The output/source buffers are `rt::StrBuf` (off `alloc::strbuf` for the §1 fixpoint); aliasing
## `rt` as `strbuf` keeps `strbuf::StrBuf`/`strbuf_base`/`buf_len`/`strbuf_free`/`push_byte` resolving
## to rt's. The `strbuf::strbuf(arena, cap)` CONSTRUCTOR calls now pass an rt arena (`tar`), not `a`.
strbuf := rt
io := std::io
(Decl, Token, Stmt, Expr, Arg, Param, Arm, Bind, FieldDecl, local_is_mut) := ast
(bnd_ns, bnd_nl, bnd_next, bind_count, bind_same) := ast
fld_p := ast::fld_p
param_p := ast::param_p
param_any := ast::param_any
param_same := ast::param_same
arm_p := ast::arm_p
arg_p := ast::arg_p
arg_at := ast::arg_at
arg_any := ast::arg_any
stmt_p := ast::stmt_p
stmt_any := ast::stmt_any
stmt_next := ast::stmt_next
WordKind := lexrt::WordKind
## Local aliases for the cross-module state types — a struct constructed through a
## fully-`::` qualified path does not lower in construction position (the documented
## codegen gap), so alias them and construct via the bare name. The lexer is now `lexrt`
## (on rt); `lexer.al` (the alloc::vec lexer) is no longer used by the driver.
PC := parser::PC
ifc := iface
## A typed pointer to a Decl node at arena handle `h` (the per-module `decl_at`, duplicated here —
## the self-host lower compiles a per-module copy). Lets the `test` runner read each decl's `kind`.
decl_at := fn(T : type, h : usize) -> ptr(T) { return unchecked bitcast(ptr(T), h) }

## The per-module `decl_get`/`streq`, duplicated here for the same reason `decl_at` is. They used to be
## BARE calls that resolved to `aarch64`'s private copies (measured: `driver__d_check_linker_symbols ->
## call aarch64__streq`) — Modules §3 makes an unrelated module's non-`pub` helper unnameable from here,
## so the bare call had no legal answer and the resolver was picking the first declaration in
## declaration order. Every emitter module carries its own pair; `driver` now does too. `streq`'s
## length-first reject is a fast path, and `src + a_s` is POINTER arithmetic (a span start may be a
## REBASED handle for a comptime-synthesized name), so it routes through `rt::addr` (I11 / CG-8).
decl_get := fn(decls : ptr(rt::Vec), i : usize) -> ptr(Decl) { hh := rt::vec_get(deref(decls), i) ; return decl_at(Decl, hh) }
streq := fn(src : ptr(u8), a_s : usize, a_n : usize, b_s : usize, b_n : usize) -> bool {
  if a_n != b_n { return false }
  wa := str_at((src + a_s), a_n)
  wb := str_at((src + b_s), b_n)
  wa == wb
}

## Build the struct FIELD-ORDER table `sv` (the parser's `P_STRUCTS_TBL`) from the collected `decls`:
## one packed record per kind-2 struct decl — `name_start, name_len, nfields, then nfields × (field_ns,
## field_nl)`. Consumed by the parser's by-name struct-literal reorder (TYP-8). Mirrors the enum-name
## collection loop; run in the SAME first parse pass (getdents module order is not dependency-sorted, so
## the table must span all modules before pass 2 resolves any struct literal). Two walks per struct —
## count fields, then push the pairs — since the record's `nfields` header precedes the field pairs.
## Is the byte at `src[p]` an ASCII whitespace (space / newline / tab / CR)? The source-scan primitive
## shared by `_struct_field_default` (mirrors the whitespace test in `d_export_name`).
_ws1 := fn(src : ptr(u8), p : usize) -> bool {
  c := str_at((src + p), 1)
  c == " " or c == "\n" or c == "\t" or c == "\r"
}

## Source-scan a struct field's DEFAULT `= <expr>` (spec Types §9.4 / TYP-8) — the value the by-name
## reorder fills when the field is OMITTED at construction. The `FieldDecl` node cannot carry it (the
## seed's 8-word node limit), so it is recovered here from `src` (like `lower_layout::field_offset_attr`):
## starting just past the field's TYPE span `[ts, ts+tl)`, skip whitespace; if the next byte is `=`, the
## default is the balanced expression up to the top-level `,`/`}` (parens/brackets balanced; string
## literals skipped so a `,`/`}` inside a `"…"` default does not terminate early). Returns the default's
## `[s, n)` span (a slice of `src`); `n == 0` = the field has NO default. Neutral: no `src/`/`lib/` field
## declares a default → the scan finds no `=` → every field returns `n == 0` → the table is byte-identical.
_struct_field_default := fn(src : ptr(u8), ts : usize, tl : usize) -> DSpan {
  mut p := ts + tl
  while _ws1(src, p) { p = p + 1 }
  if str_at((src + p), 1) != "=" { return DSpan(s = 0, n = 0) }
  p = p + 1                                  ## '='
  while _ws1(src, p) { p = p + 1 }
  ds := p
  mut dep := 0
  mut scan := true
  while scan {
    c := str_at((src + p), 1)
    if dep == 0 and (c == "," or c == "}") { scan = false }
    else if c == "(" or c == "[" { dep = dep + 1; p = p + 1 }
    else if c == ")" or c == "]" { dep = dep - 1; p = p + 1 }
    else if c == "\"" {
      p = p + 1
      while str_at((src + p), 1) != "\"" { p = p + 1 }
      p = p + 1                              ## closing '"'
    }
    else { p = p + 1 }
  }
  mut e := p
  while e > ds and _ws1(src, e - 1) { e = e - 1 }
  DSpan(s = ds, n = e - ds)
}

## Issue #814 — the PASS-1 tables are sized from what PASS 1 produced, in this one band, for every
## two-pass front end (`compile_files_mode`, `d_compile_file_multi`, `check_files`, the single-file
## check). They used to be reserved at 16 + 32 bytes PER SOURCE BYTE before PASS 1 ran, inside the one
## 512 MiB `tar` arena; with the 8-byte decl vector, the 16 MiB source buffer and the 64 MiB GAS buffer
## beside them that capped the compiler's own tree at ~7.0 MB of source, a limit the frozen seed hit
## (#814). Both sizes below are exact upper bounds, and `rt::vec_push` still refuses loudly
## (`rt: Vec overflow`) if a later edit to a collector ever outgrew its count.

## The number of fields of a struct declaration: the length of its `FieldDecl` list. Shared by the
## table's sizing and its fill, so the two cannot disagree about a record's length.
d_struct_nfields := fn(d : Decl) -> usize {
  mut nf : usize = 0
  mut f := d.fields_head
  loop {
    match f {
      Some(fq) => {
        fd := deref(fld_p(fq))
        nf += 1
        f = fd.next
      }
      None => { break }
    }
  }
  nf
}
## Words `collect_struct_table` pushes: one record per struct declaration, 5 header words
## (name, module, field count) plus 4 per field (name, default span). Exact, not an estimate.
d_struct_table_words := fn(decls : rt::Vec) -> usize {
  mut w : usize = 0
  mut di : usize = 0
  while di < rt::vec_len(decls) {
    d := deref(decl_at(Decl, rt::vec_get(decls, di)))
    if d.kind == 2 { w = w + 5 + 4 * d_struct_nfields(d) }
    di += 1
  }
  w
}
## Words the enum-name table can hold at most: every declaration contributes at most ONE (start, len)
## pair — an enum declaration (kind 3) its own name, or a one-hop alias of one (kind 0,
## `collect_enum_aliases`) its alias name; the two kinds are exclusive. `extra` pairs are the caller's
## own seeds (`compile_file_fmt` adds `Result`/`Option`).
d_enum_table_words := fn(decls : rt::Vec, extra : usize) -> usize { (rt::vec_len(decls) + extra) * 2 }
## Fill the PASS-1 enum-name table: every enum declaration's name, then the one-hop aliases.
d_collect_enum_table := fn(decls : rt::Vec, src : ptr(u8), in out ev : rt::Vec) {
  dcnt1 := rt::vec_len(decls)
  mut cdi : usize = 0
  while cdi < dcnt1 {
    cd := deref(decl_at(Decl, rt::vec_get(decls, cdi)))
    ## bind the two spans to LOCALS before pushing: passing `cd.name_start` — a field read off a
    ## `deref(<call>)`-bound aggregate local — DIRECTLY as the `in out`-Vec `vec_push`'s value argument
    ## mis-lowers and kills the process (the AGENTS.md "bind a `deref(<call>)` field" hazard).
    cns := cd.name_start
    cnl := cd.name_len
    if cd.kind == 3 { zp1 := rt::vec_push(ev, cns); zp2 := rt::vec_push(ev, cnl) }
    cdi += 1
  }
  collect_enum_aliases(decls, src, ev)
}

## Issues #1751, #1839 — the PASS-1 declarations a type name can mean (`parser::set_type_decls`): the handles of
## every struct, enum and value declaration. PASS 2 refills `decls`; the records themselves stay in `tar`.
collect_type_decls := fn(decls : rt::Vec, src : ptr(u8), in out tar : rt::Arena, in out tv : rt::Vec) {
  mut di : usize = 0
  while di < rt::vec_len(decls) {
    h := rt::vec_get(decls, di)
    d := deref(decl_at(Decl, h))
    if d.kind == lower_layout::DECL_KIND_VALUE or d.kind == lower_layout::DECL_KIND_STRUCT or d.kind == lower_layout::DECL_KIND_ENUM {
      rt::vec_push(tv, h)
    }
    di += 1
  }
  lower_layout::build_layout_name_index(ptr(tv), src, tar)
}

collect_struct_table := fn(decls : rt::Vec, src : ptr(u8), in out sv : rt::Vec) {
  dcnt := rt::vec_len(decls)
  mut di : usize = 0
  while di < dcnt {
    d := deref(decl_at(Decl, rt::vec_get(decls, di)))
    if d.kind == lower_layout::DECL_KIND_STRUCT {
      nf := d_struct_nfields(d)
      rt::vec_push(sv, d.name_start)
      rt::vec_push(sv, d.name_len)
      ## The DECLARING MODULE travels with the record (TYPE-ANCESTOR): `parser::struct_rec_of` used
      ## to take the FIRST same-named record in the table, so a struct literal's `f = v` names were
      ## checked against an unrelated module's same-named struct — a LEGAL program rejected with
      ## "unknown field name" whenever the decoy sorted first. With the module recorded, that lookup
      ## ranks its candidates by Modules §3 exactly like every other type query.
      rt::vec_push(sv, d.mod_start)
      rt::vec_push(sv, d.mod_len)
      rt::vec_push(sv, nf)
      ## Each field entry is 4 words: `ns, nl, def_start, def_len` (def_len == 0 = no default). The
      ## default span is SOURCE-SCANNED past the field's captured type span `[ts, ts+tl)` (TYP-8/§9.4).
      mut f2 := d.fields_head
      loop {
        match f2 {
          Some(f2q) => {
            fd := deref(fld_p(f2q))
            rt::vec_push(sv, fd.ns)
            rt::vec_push(sv, fd.nl)
            df := _struct_field_default(src, fd.ts, fd.tl)
            rt::vec_push(sv, df.s)
            rt::vec_push(sv, df.n)
            f2 = fd.next
          }
          None => { break }
        }
      }
    }
    di += 1
  }
}

## Whether the program defines its own `_start` entry (Modules §6.1 unprefixed; the driver's `entry`
## value for a Target that writes none). When present, the lower emits it as the exact `_start` symbol
## and the driver must NOT synthesize its OWN `_start` wrapper (else a duplicate symbol / two entries).
## The declaration may be named `_start` or may provide the exact linker name through
## `@export("_start")` (Modules §6.3); both are the program's entry and must suppress the wrapper.
## A declaration whose guard `sema::guard_is_false` folds emits nothing, so it does not count
## (Comptime §9). A bodyless `@extern` import still counts (#3 residual).
## `src/` compiles no `_start` (its `package.al` manifest is excluded), so this is false for the
## self-host build → the wrapper is emitted exactly as before → the TOOL-1 fixpoint is unaffected.
d_has_start := fn(decls : rt::Vec, src : ptr(u8)) -> bool {
  mut i : usize = 0
  while i < rt::vec_len(decls) {
    d := deref(decl_at(Decl, rt::vec_get(decls, i)))
    if d.kind == lower_layout::DECL_KIND_FN and d.name_len != 0 and sema::guard_is_false(d, src) == false {
      if str_at((src + d.name_start), d.name_len) == "_start" { return true }
      ex := d_export_name(src, d.name_start, d.name_len)
      if ex.n != 0 and str_at((src + ex.s), ex.n) == "_start" { return true }
    }
    i += 1
  }
  false
}

## The active `main` of the module span `[ms, ms+ml)`: its index in `decls`, or the declaration count when
## there is none. A false-guarded declaration is absent (Comptime §9) and a `@test`'s name span is its
## description, never a path. `callable` asks for a function with a body; without it a value, syscall, or
## bodyless import named `main` also answers: an invalid entry form keeps its existing entry/ABI or
## linker result, it is not evidence that the path names nothing. `export_ok` also admits an exact
## `@export("main")` on a differently named declaration.
d_module_main_index := fn(decls : rt::Vec, src : ptr(u8), ms : usize, ml : usize, export_ok : bool, callable : bool) -> usize {
  cnt := rt::vec_len(decls)
  mut i : usize = 0
  while i < cnt {
    d := deref(decl_at(Decl, rt::vec_get(decls, i)))
    if d.name_len != 0 and d.kind != lower_layout::DECL_KIND_TEST and d_mod_seg_eq(src, d.mod_start, d.mod_len, ms, ml) and sema::guard_is_false(d, src) == false {
      mut is_main := str_at((src + d.name_start), d.name_len) == "main"
      if export_ok and is_main == false {
        ex := d_export_name(src, d.name_start, d.name_len)
        if ex.n != 0 and str_at((src + ex.s), ex.n) == "main" { is_main = true }
      }
      if is_main and callable {
        if d.kind != lower_layout::DECL_KIND_FN or d.is_fn == false { is_main = false }
        else if lower::extern_symbol(src, d.name_start, d.name_len).n != 0 { is_main = false }
      }
      if is_main { return i }
    }
    i += 1
  }
  cnt
}

## One pass of `d_entry_module_index` over the candidate modules, in its order.
d_entry_module_pass := fn(decls : rt::Vec, src : ptr(u8), n : usize, root_k : usize, mod_start : rt::Vec, mod_len : rt::Vec, backend : str, callable : bool) -> usize {
  cnt := rt::vec_len(decls)
  any_export := backend == "gas"
  root_export := any_export or backend == "x86_64"
  if backend == "x86_64" {
    mut named := n
    mut i : usize = 0
    while i < n {
      ms := rt::vec_get(mod_start, i)
      ml := rt::vec_get(mod_len, i)
      if str_at((src + ms), ml) == "main" and d_module_main_index(decls, src, ms, ml, root_export and i == root_k, callable) < cnt { named = i }
      i += 1
    }
    if named < n { return named }
  }
  last := n - 1
  last_export := any_export or (root_export and last == root_k)
  if d_module_main_index(decls, src, rt::vec_get(mod_start, last), rt::vec_get(mod_len, last), last_export, callable) < cnt { return last }
  if root_k < n and d_module_main_index(decls, src, rt::vec_get(mod_start, root_k), rt::vec_get(mod_len, root_k), root_export, callable) < cnt { return root_k }
  n
}

## The module whose `main` the default entry calls, or `n` when no module supplies one. This is the ONE
## selection rule: the missing-entry check and the x86 wrapper both use it. Candidates, in order: on
## x86_64 a module named `main`; then the last module; then the package root. A callable `main` in any
## candidate comes before an invalid form in an earlier one. `backend` says where `@export("main")`
## defines the label the entry calls: "x86_64" calls `<module>__main`, so only in the unprefixed root
## module; "gas" (aarch64, riscv64) aliases the exported label anywhere; "wat" calls `$main`, a name an
## export does not define.
d_entry_module_index := fn(decls : rt::Vec, src : ptr(u8), n : usize, root_k : usize, mod_start : rt::Vec, mod_len : rt::Vec, backend : str) -> usize {
  if n == 0 { return n }
  k := d_entry_module_pass(decls, src, n, root_k, mod_start, mod_len, backend, true)
  if k < n { return k }
  d_entry_module_pass(decls, src, n, root_k, mod_start, mod_len, backend, false)
}

## The pinned spec's default path is root-module `main`; the driver's established compatibility
## wrapper also accepts the selected module's `main` and a source `_start`. The entry is missing only
## when no active declaration satisfies either convention; `entry_k` is `d_entry_module_index`'s answer.
d_default_entry_missing := fn(decls : rt::Vec, src : ptr(u8), entry_k : usize, n : usize) -> bool {
  if entry_k < n { return false }
  mut i : usize = 0
  while i < rt::vec_len(decls) {
    d := deref(decl_at(Decl, rt::vec_get(decls, i)))
    if d.name_len != 0 and d.kind != lower_layout::DECL_KIND_TEST and sema::guard_is_false(d, src) == false {
      if str_at((src + d.name_start), d.name_len) == "_start" { return false }
      ex := d_export_name(src, d.name_start, d.name_len)
      if ex.n != 0 and str_at((src + ex.s), ex.n) == "_start" { return false }
    }
    i += 1
  }
  true
}

DSpan := struct { s : usize, n : usize }

## Return the aggregate head of a recorded type-alias RHS. `ret_ts/ret_tl` carries a plain or
## qualified path (`Color`, `codec::Error`); `alias_ts/alias_tl` carries a generic instance
## (`Result(u64, E)`). This helper deliberately strips only the first `(` and the path prefix —
## it does not follow alias chains.
d_alias_type_head := fn(src : ptr(u8), d : Decl) -> DSpan {
  mut s := 0
  mut n := 0
  if d.ret_tl != 0 { s = d.ret_ts; n = d.ret_tl }
  else if d.alias_tl != 0 { s = d.alias_ts; n = d.alias_tl }
  d_type_base_span(src, s, n)
}

## Does the declaration set contain the DIRECT enum target head? The scan compares text, because
## aliases and target declarations may live in different module slices of the shared source buffer.
## It intentionally ignores aliases already added to the parser table: that keeps this collector to
## one hop instead of accidentally admitting an alias-of-alias constructor spelling.
d_direct_enum_decl_has := fn(decls : rt::Vec, src : ptr(u8), s : usize, n : usize) -> bool {
  mut i : usize = 0
  while i < rt::vec_len(decls) {
    d := deref(decl_at(Decl, rt::vec_get(decls, i)))
    if d.kind == 3 and streq(src, d.name_start, d.name_len, s, n) { return true }
    i += 1
  }
  false
}

## Add one-hop aliases of known enum types to the parser's PASS-2 constructor table. Without this,
## `R.Ok(x)` is parsed as a value UFCS call even though `R` denotes the same nominal enum as `Result`.
## The table is additive and only affects ctor-vs-UFCS AST shape; unsupported alias chains remain out.
collect_enum_aliases := fn(decls : rt::Vec, src : ptr(u8), in out ev : rt::Vec) {
  mut i : usize = 0
  while i < rt::vec_len(decls) {
    d := deref(decl_at(Decl, rt::vec_get(decls, i)))
    if d.kind == 0 and d.arity == 0 {
      target := d_alias_type_head(src, d)
      if target.n != 0 and d_direct_enum_decl_has(decls, src, target.s, target.n) {
        ns := d.name_start
        nl := d.name_len
        rt::vec_push(ev, ns)
        rt::vec_push(ev, nl)
      }
    }
    i += 1
  }
}

d_export_name := fn(src : ptr(u8), name_s : usize, name_l : usize) -> DSpan {
  ## VALUE position: `name := [attributes] fn(…)`.
  mut v := name_s + name_l
  while str_at((src + v), 1) == " " or str_at((src + v), 1) == "\n" or str_at((src + v), 1) == "\t" or str_at((src + v), 1) == "\r" { v = v + 1 }
  if str_at((src + v), 2) == ":=" {
    v = v + 2
    mut attrs := true
    while attrs {
      while str_at((src + v), 1) == " " or str_at((src + v), 1) == "\n" or str_at((src + v), 1) == "\t" or str_at((src + v), 1) == "\r" { v = v + 1 }
      if str_at((src + v), 1) != "@" { attrs = false }
      else {
        if str_at((src + v), 7) == "@export" {
          c := str_at((src + v + 7), 1)
          if c == "(" or c == " " or c == "\n" or c == "\t" or c == "\r" {
            mut q := v + 7
            while str_at((src + q), 1) == " " or str_at((src + q), 1) == "\n" or str_at((src + q), 1) == "\t" or str_at((src + q), 1) == "\r" { q = q + 1 }
            if str_at((src + q), 1) == "(" {
              q = q + 1
              while str_at((src + q), 1) == " " or str_at((src + q), 1) == "\n" or str_at((src + q), 1) == "\t" or str_at((src + q), 1) == "\r" { q = q + 1 }
              if str_at((src + q), 1) == "\"" {
                es := q + 1
                mut ee := es
                while str_at((src + ee), 1) != "\"" { ee = ee + 1 }
                return DSpan(s = es, n = ee - es)
              }
            }
          }
        }
        v = v + 1
        while (str_at((src + v), 1) >= "a" and str_at((src + v), 1) <= "z") or (str_at((src + v), 1) >= "A" and str_at((src + v), 1) <= "Z") or (str_at((src + v), 1) >= "0" and str_at((src + v), 1) <= "9") or str_at((src + v), 1) == "_" { v = v + 1 }
        if str_at((src + v), 1) == "(" {
          mut depth := 1
          v = v + 1
          while depth > 0 {
            c := str_at((src + v), 1)
            if c == "\"" {
              v = v + 1
              while str_at((src + v), 1) != "\"" { v = v + 1 }
              v = v + 1
            } else if c == "(" { depth = depth + 1; v = v + 1 }
            else if c == ")" { depth = depth - 1; v = v + 1 }
            else { v = v + 1 }
          }
        }
      }
    }
  }
  mut p := name_s
  mut scanning := true
  while scanning {
    while p > 0 and (str_at((src + p - 1), 1) == " " or str_at((src + p - 1), 1) == "\n" or str_at((src + p - 1), 1) == "\t" or str_at((src + p - 1), 1) == "\r") { p = p - 1 }
    if p >= 3 and str_at((src + p - 3), 3) == "mut" { p = p - 3 }
    else if p >= 3 and str_at((src + p - 3), 3) == "pub" { p = p - 3 }
    else if p >= 7 and str_at((src + p - 7), 7) == "@inline" { p = p - 7 }
    else { scanning = false }
  }
  while p > 0 and (str_at((src + p - 1), 1) == " " or str_at((src + p - 1), 1) == "\n" or str_at((src + p - 1), 1) == "\t" or str_at((src + p - 1), 1) == "\r") { p = p - 1 }
  if p < 11 { return DSpan(s = 0, n = 0) }
  if str_at((src + p - 1), 1) != ")" { return DSpan(s = 0, n = 0) }
  clq := p - 2
  if str_at((src + clq), 1) != "\"" { return DSpan(s = 0, n = 0) }
  mut oq := clq
  while oq > 0 and str_at((src + oq - 1), 1) != "\"" { oq = oq - 1 }
  if oq == 0 { return DSpan(s = 0, n = 0) }
  opq := oq - 1
  if opq < 8 { return DSpan(s = 0, n = 0) }
  if str_at((src + opq - 8), 9) != "@export(\"" { return DSpan(s = 0, n = 0) }
  DSpan(s = oq, n = clq - oq)
}

## TOOL-7 — whether this declaration emits the PACKAGE's ENTRY, i.e. a symbol the build path treats as
## an entry point. That is the SAME notion `build`/`run` use, and it has two members: the manifest
## `Target.entry` (default `_start`), the symbol the executable is linked with (`ld -e <entry>`); and a
## source-declared `_start`, the entry a program writes itself — the compiler's entry-compatibility path
## (`d_has_start`: when a declaration emits `_start`, the build does NOT synthesize its own wrapper).
## Exactly the three ways a declaration supplies such a symbol:
##   - `@export("<sym>")` on any declaration — the symbol verbatim (Modules §6.3);
##   - a ROOT-level (anonymous package-root, Modules §6.1) fn NAMED `<sym>` — root declarations are
##     UNPREFIXED, so the ordinary mangled label already IS `<sym>`;
##   - a fn named `_start` in ANY module — the lower additionally emits the unprefixed
##     `.global _start` entry alias for it.
## Used ONLY by the `test` artifact: what `alatyr test` builds is a SEPARATE artifact whose entry is the
## RUNNER's, so the package's entry is not linked into it. `main` is NOT an entry — it is an ordinary
## function, reached (or not) by a test through the normal reachability rules.
d_emits_entry := fn(src : ptr(u8), d : Decl, entry : str) -> bool {
  if d.kind != 1 { return false }
  if d.name_len == 0 { return false }
  e := d_export_name(src, d.name_start, d.name_len)
  if e.n != 0 {
    es := str_at((src + e.s), e.n)
    if es == "_start" { return true }
    if entry.len != 0 and es == entry { return true }
  }
  nm := str_at((src + d.name_start), d.name_len)
  ## the program's OWN entry: a `_start` declaration is the ELF entry whatever the manifest names.
  if nm == "_start" { return true }
  if entry.len == 0 { return false }
  if nm != entry { return false }
  lower::is_root_mod(d.mod_start, d.mod_len)
}

d_array_lit := fn(e : ptr(Expr)) -> bool {
  if unchecked bitcast(usize, e) == 0 { return false }
  mut r := false
  match deref(e) {
    Expr::ArrayLit(nel, ehead) => { r = true }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call
      | Expr::StructLit | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit
      | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked
      | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => {}
  }
  r
}

d_decl_emits_mangled_symbol := fn(src : ptr(u8), d : Decl) -> bool {
  if d.name_len == 0 { return false }
  if d.kind == 1 or d.kind == 4 { return true }
  if d.is_fn == false and d.kind == 0 and d.ret_tl == 0 and d.arity == 0 {
    if local_is_mut(src, d.name_start) { return true }
    return d_array_lit(d.value)
  }
  false
}

d_export_matches_mangled_decl := fn(src : ptr(u8), es : usize, en : usize, d : Decl) -> bool {
  if d_decl_emits_mangled_symbol(src, d) == false { return false }
  ## Modules §6.1 — a ROOT-level declaration (the anonymous `package.al` module) emits its BARE name
  ## as the linker symbol, so the symbol to compare against is the name itself, not `<module>__<name>`.
  if lower::is_root_mod(d.mod_start, d.mod_len) {
    if en != d.name_len { return false }
    return streq(src, es, en, d.name_start, d.name_len)
  }
  mut ps := d.mod_start
  mut pn := d.mod_len
  mut default_mod := false
  if pn == 0 { pn = 4; default_mod = true }
  if en != pn + 2 + d.name_len { return false }
  mut prefix_ok := false
  if default_mod {
    if str_at((src + es), 4) == "main" { prefix_ok = true }
  } else {
    if streq(src, es, pn, ps, pn) { prefix_ok = true }
  }
  if prefix_ok == false { return false }
  if str_at((src + es + pn), 2) != "__" { return false }
  streq(src, es + pn + 2, d.name_len, d.name_start, d.name_len)
}

d_check_linker_symbols := fn(decls : ptr(rt::Vec), src : ptr(u8)) -> DSpan {
  cnt := rt::vec_len(deref(decls))
  mut hit := DSpan(s = 0, n = 0)
  for i in 0..cnt {
    di := deref(decl_at(Decl, rt::vec_get(deref(decls), i)))
    ei := d_export_name(src, di.name_start, di.name_len)
    if ei.n != 0 {
      for j in 0..i {
        dj := deref(decl_at(Decl, rt::vec_get(deref(decls), j)))
        ej := d_export_name(src, dj.name_start, dj.name_len)
        if hit.n == 0 and ej.n != 0 and streq(src, ei.s, ei.n, ej.s, ej.n) { hit = DSpan(s = di.name_start, n = di.name_len) }
      }
      for k in 0..cnt {
        dk := deref(decl_at(Decl, rt::vec_get(deref(decls), k)))
        if hit.n == 0 and d_export_matches_mangled_decl(src, ei.s, ei.n, dk) { hit = DSpan(s = di.name_start, n = di.name_len) }
      }
    }
  }
  hit
}

## Modules §6.1 CLASH RULE — a ROOT-level declaration (in the anonymous `package.al` module) emits its
## BARE name, so it shares ONE FLAT namespace with every submodule's MANGLED symbol. The two can only
## meet when a root name is literally spelled `<module>__<fn>` (`__` is a legal identifier run), but
## when they do the assembler silently keeps one definition and calls bind to the wrong function — so
## REJECT, located, rather than pick one. (Root-vs-`@export` is already covered by
## `d_check_linker_symbols`, whose `d_export_matches_mangled_decl` is root-aware.) Returns the
## offending root declaration's name offset encoded as a `d_limit_reject` span (`offset * 4`), or 0.
d_root_symbol_clash := fn(decls : ptr(rt::Vec), src : ptr(u8)) -> usize {
  cnt := rt::vec_len(deref(decls))
  mut hit : usize = 0
  for i in 0..cnt {
    di := deref(decl_at(Decl, rt::vec_get(deref(decls), i)))
    if di.name_len != 0 and lower::is_root_mod(di.mod_start, di.mod_len) and d_decl_emits_mangled_symbol(src, di) {
      for k in 0..cnt {
        dk := deref(decl_at(Decl, rt::vec_get(deref(decls), k)))
        if lower::is_root_mod(dk.mod_start, dk.mod_len) == false {
          if d_export_matches_mangled_decl(src, di.name_start, di.name_len, dk) { hit = di.name_start }
        }
      }
    }
  }
  hit * 4
}

## ─── FN-6 lambda LIFTING — a DRIVER-level pass. Reading the decls Vec + AST nodes works correctly
## HERE (the parser module's identical read gave garbage — an isolated cross-module discrepancy; the
## driver already reads decls fine, e.g. the test runner). Rewrites each Expr::Lambda to an Expr::FnRef
## + appends a synthetic top-level fn Decl (SENTINEL name_len==0; name_start == the `fn` offset). `na` =
## AST arena (Stmt/Expr/Arg/Param arena-RELATIVE handles → node_ptr); `tar` = decl arena (Decls ABSOLUTE
## → decl_at bitcast; appended via a bump). ───

## AST-node pointer (arena-relative handle → base + h), mirroring parser's node_ptr.
d_nptr := fn(T : type, a : rt::Arena, h : usize) -> ptr(mut T) {
  base_int := unchecked bitcast(usize, a.base)
  return unchecked bitcast(ptr(mut T), base_int + h)
}

## The param count of a Param list.
d_lam_arity := fn(ph : Option(ptr(mut Param)), na : ptr(mut rt::Arena)) -> usize {
  mut c : usize = 0
  mut p := ph
  loop { match p { Some(pq) => { pm := deref(param_p(pq)); c = c + 1; p = pm.next }; None => { break } } }
  c
}
## Allocate + store a `Param`. CRUCIAL: the store must use an INLINE `deref(bitcast(ptr(mut Param),
## addr)) = val` — exactly the shape the WORKING driver stores use (the synthetic-Decl store + the
## Lambda→FnRef rewrite). Storing through a pointer RETURNED BY A FN (`d_nptr(...)`) mis-lowered: a dump
## showed word 0 written as a STACK POINTER instead of the fields. `val` is a PARAMETER (copied in).
d_mk_param := fn(na : ptr(mut rt::Arena), val : Param) -> ptr(mut Param) {
  parser::pnode(na, val)
}


d_lift_expr := fn(e : ptr(Expr), ms : usize, ml : usize, in out decls : rt::Vec, na : ptr(mut rt::Arena), tar : ptr(mut rt::Arena)) {
  match deref(e) {
    Expr::Lambda(fnpos, ph, rts, rtl, bh, val) => {
      d_lift_stmts(bh, ms, ml, decls, na, tar)
      d_lift_expr(val, ms, ml, decls, na, tar)
      sd := Decl(name_start = fnpos, name_len = 0, value = val, is_fn = true, kind = 1, arity = d_lam_arity(ph, na), is_generic = false, params_head = ph, body_stmts = bh, fields_head = Option.None, ret_ts = rts, ret_tl = rtl, mod_start = ms, mod_len = ml, when_cond = unchecked bitcast(ptr(Expr), 0), alias_ts = 0, alias_tl = 0)
      s := rt::bump(deref(tar), size(Decl))
      sdp := unchecked bitcast(ptr(mut Decl), s)
      deref(sdp) = sd
      np := rt::vec_push(decls, s)
      nf := Expr.FnRef(fnpos, ms, ml)
      deref(unchecked bitcast(ptr(mut Expr), e)) = nf
    }
    Expr::Bin(op, l, r) => { d_lift_expr(l, ms, ml, decls, na, tar); d_lift_expr(r, ms, ml, decls, na, tar) }
    Expr::If(c, t, f) => { d_lift_expr(c, ms, ml, decls, na, tar); d_lift_expr(t, ms, ml, decls, na, tar); d_lift_expr(f, ms, ml, decls, na, tar) }
    Expr::Call(cs, cl, nn, ah) => { mut g : Option(ptr(mut Arg)) = ah; loop {match g { Some(gq) => { ga := deref(arg_p(gq)); d_lift_expr(ga.e, ms, ml, decls, na, tar); g = ga.next }; None => { break } } } }
    Expr::Try(inner) => { d_lift_expr(inner, ms, ml, decls, na, tar) }
    Expr::Unchecked(inner) => { d_lift_expr(inner, ms, ml, decls, na, tar) }
    Expr::Bitcast(inner, bps, bpl) => { d_lift_expr(inner, ms, ml, decls, na, tar) }
    Expr::AddrOf(p) => { d_lift_expr(p, ms, ml, decls, na, tar) }
    Expr::Deref(p) => { d_lift_expr(p, ms, ml, decls, na, tar) }
    Expr::Index(b, ix) => { d_lift_expr(b, ms, ml, decls, na, tar); d_lift_expr(ix, ms, ml, decls, na, tar) }
    Expr::Field(b, fs, fl) => { d_lift_expr(b, ms, ml, decls, na, tar) }
    Expr::Slice(b, lo, hi) => { d_lift_expr(b, ms, ml, decls, na, tar); d_lift_expr(lo, ms, ml, decls, na, tar); d_lift_expr(hi, ms, ml, decls, na, tar) }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Match | Expr::StructLit | Expr::EnumLit
      | Expr::StrLit | Expr::ArrayLit | Expr::FloatLit | Expr::CompField | Expr::FnRef | Expr::Loop => {}
  }
}

d_lift_arms := fn(ah : Option(ptr(mut Arm)), ms : usize, ml : usize, in out decls : rt::Vec, na : ptr(mut rt::Arena), tar : ptr(mut rt::Arena)) {
  mut arm : Option(ptr(mut Arm)) = ah
  loop {
    match arm {
      Some(armq) => {
        am := deref(arm_p(armq))
        d_lift_stmts(am.body_stmts, ms, ml, decls, na, tar)
        if unchecked bitcast(usize, am.body) != 0 { d_lift_expr(am.body, ms, ml, decls, na, tar) }
        arm = am.next
      }
      None => { break }
    }
  }
}

d_lift_stmts := fn(head : Option(ptr(mut Stmt)), ms : usize, ml : usize, in out decls : rt::Vec, na : ptr(mut rt::Arena), tar : ptr(mut rt::Arena)) {
  mut s : Option(ptr(mut Stmt)) = head
  loop {
    match s {
      Some(sq) => {
        st := deref(stmt_p(Stmt, sq))
        match st {
          Stmt::Assign(ns, nl, v, nx) => { d_lift_expr(v, ms, ml, decls, na, tar) }
          Stmt::Return(rv, nx) => { if unchecked bitcast(usize, rv) != 0 { d_lift_expr(rv, ms, ml, decls, na, tar) } }
          Stmt::ExprStmt(e, nx) => { d_lift_expr(e, ms, ml, decls, na, tar) }
          Stmt::If(c, th, el, nx) => { d_lift_expr(c, ms, ml, decls, na, tar); d_lift_stmts(th, ms, ml, decls, na, tar); d_lift_stmts(el, ms, ml, decls, na, tar) }
          Stmt::While(c, b, nx) => { d_lift_expr(c, ms, ml, decls, na, tar); d_lift_stmts(b, ms, ml, decls, na, tar) }
          Stmt::For(fns, fnl, lo, hi, b, nx) => { if unchecked bitcast(usize, lo) != 0 { d_lift_expr(lo, ms, ml, decls, na, tar) }; if unchecked bitcast(usize, hi) != 0 { d_lift_expr(hi, ms, ml, decls, na, tar) }; d_lift_stmts(b, ms, ml, decls, na, tar) }
          Stmt::Loop(b, nx) => { d_lift_stmts(b, ms, ml, decls, na, tar) }
          Stmt::Unchecked(b, nx) => { d_lift_stmts(b, ms, ml, decls, na, tar) }
          Stmt::AllocWith(ae, b, nx) => { d_lift_stmts(b, ms, ml, decls, na, tar) }
          Stmt::DerefAssign(p, v, nx) => { d_lift_expr(v, ms, ml, decls, na, tar) }
          Stmt::IndexAssign(b, i, v, nx) => { d_lift_expr(v, ms, ml, decls, na, tar) }
          Stmt::FieldAssign(bns, bnl, fns, fnl, fv, nx) => { d_lift_expr(fv, ms, ml, decls, na, tar) }
          Stmt::FieldPathAssign(pl, fpv, nx) => { d_lift_expr(fpv, ms, ml, decls, na, tar) }
          Stmt::IndexFieldAssign(b, i, fs, fl, v, nx) => { d_lift_expr(v, ms, ml, decls, na, tar) }
          Stmt::Match(sc, ah, nx) => { d_lift_expr(sc, ms, ml, decls, na, tar); d_lift_arms(ah, ms, ml, decls, na, tar) }
          Stmt::CompIf(c, th, el, nx) => { d_lift_stmts(th, ms, ml, decls, na, tar); d_lift_stmts(el, ms, ml, decls, na, tar) }
          Stmt::CompFor(vs, vl, iv, b, nx) => { d_lift_stmts(b, ms, ml, decls, na, tar) }
          Stmt::CompForRange(vs, vl, lo, hi, b, nx) => { d_lift_stmts(b, ms, ml, decls, na, tar) }
          Stmt::CompMatch(sc, ah, nx) => { d_lift_arms(ah, ms, ml, decls, na, tar) }
          Stmt::Break | Stmt::Continue => {}
        }
        s = stmt_next(sq)
      }
      None => { break }
    }
  }
}

## ---- FN-6 CAPTURE (static closures; first slice: scalar captures, single-`return` lambda body) ----
## Lift-time AST rewrite: a capturing lambda `f := fn(n){ return n + c }` (c = an enclosing LOCAL) gets
## its free vars APPENDED as trailing params AND injected as trailing args at every direct call
## `f(x)` → `f(x, c)`; lower then sees a plain multi-arg indirect call. ESCAPE: `f` appearing as an
## `Expr::Var` (a call callee is the Call's NAME span, not a Var) is a value use → reject fail-loud.
d_nalloc := fn(a : ptr(mut rt::Arena), sz : usize) -> usize {
  rem := deref(a).off % 8
  mut aligned := deref(a).off
  if rem != 0 { aligned = deref(a).off + (8 - rem) }
  deref(a).off = aligned + sz
  aligned
}
d_cap_has := fn(caps : ptr(rt::Vec), s : usize, n : usize, src : ptr(u8)) -> bool {
  mut i : usize = 0
  mut r := false
  while i < rt::vec_len(deref(caps)) {
    pk := rt::vec_get(deref(caps), i)
    if str_at((src + pk / 1024), pk % 1024) == str_at((src + s), n) { r = true }
    i = i + 1
  }
  r
}
d_is_param := fn(s : usize, n : usize, ph : Option(ptr(mut Param)), na : ptr(mut rt::Arena), src : ptr(u8)) -> bool {
  mut p := ph
  mut r := false
  loop {
    match p {
      Some(pq) => {
        pm := deref(param_p(pq))
        if str_at((src + pm.ns), pm.nl) == str_at((src + s), n) { r = true }
        p = pm.next
      }
      None => { break }
    }
  }
  r
}
## `decls` BY VALUE (3-word Vec) — `ptr()` of the in-out param destabilizes through this recursion.
d_is_topdecl := fn(s : usize, n : usize, decls : rt::Vec, src : ptr(u8)) -> bool {
  mut i : usize = 0
  mut r := false
  while i < rt::vec_len(decls) {
    d := deref(decl_at(Decl, rt::vec_get(decls, i)))
    if d.name_len != 0 {
      if str_at((src + d.name_start), d.name_len) == str_at((src + s), n) { r = true }
    }
    i = i + 1
  }
  r
}
## Collect the FREE VARS of expr `e` into `caps`: every `Expr::Var` whose name is NOT a lambda param
## (`ph`), NOT a lambda-body inner LOCAL (`locals` — inner `:=`/for-var names), and NOT a top-level
## decl. Recurses the scalar-expr forms + `If`.
## The struct/enum TYPE name span of a local `[cs,cl)` bound by `cap := StructLit(T,…)` / `EnumLit(T,…)`
## somewhere in the ENCLOSING fn body `head` (recurses if/while/for/loop bodies) — used to TYPE an
## aggregate capture param. 0/0 if not found / not an aggregate-literal binding (then the capture is
## treated as scalar, and a field/index access on it is rejected fail-loud by the caller).
## The type-name span of a StructLit/EnumLit value expr (0/0 otherwise). A STANDALONE fn — NOT a nested
## `match` inside `d_local_type_span`'s Assign arm, which mis-lowers under the seed (the doubly-nested-
## match gotcha: the inner arm bindings were mis-read, so the type never resolved).
d_lit_type_span := fn(v : ptr(Expr), src : ptr(u8)) -> CSpan {
  match deref(v) {
    Expr::StructLit(ss, sl, nf, fh) => { CSpan(s = ss, n = sl) }
    Expr::EnumLit(es, el, vs, vl, np, ph) => { CSpan(s = es, n = el) }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call
      | Expr::Field | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index
      | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda
      | Expr::FnRef | Expr::Bitcast | Expr::Loop => { CSpan(s = 0, n = 0) }
  }
}
d_is_agg_type_name := fn(decls : rt::Vec, src : ptr(u8), ts : usize, tl : usize) -> bool {
  mut r := false
  mut i : usize = 0
  while i < rt::vec_len(decls) {
    d := deref(decl_at(Decl, rt::vec_get(decls, i)))
    if (d.kind == 2 or d.kind == 3) and streq(src, d.name_start, d.name_len, ts, tl) { r = true }
    i = i + 1
  }
  r
}

d_call_ret_type_span := fn(v : ptr(Expr), decls : rt::Vec, src : ptr(u8)) -> CSpan {
  mut r := CSpan(s = 0, n = 0)
  match deref(v) {
    Expr::Call(cs, cl, nargs, ah) => {
      mut i : usize = 0
      while i < rt::vec_len(decls) {
        d := deref(decl_at(Decl, rt::vec_get(decls, i)))
        if d.kind == 1 and d.ret_tl != 0 and streq(src, d.name_start, d.name_len, cs, cl) {
          if d_is_agg_type_name(decls, src, d.ret_ts, d.ret_tl) { r = CSpan(s = d.ret_ts, n = d.ret_tl) }
        }
        i = i + 1
      }
    }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::StructLit
      | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit
      | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked
      | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => {}
  }
  r
}

## Resolve a captured var's AGGREGATE type from the ENCLOSING fn's params `eph`. A captured enclosing
## PARAM (`outer := fn(s : Rec){ f := fn(n){ … s … } }`) is NOT a body `:=` binding, so
## `d_local_type_span` (which only scans body Assigns) misses it → the capture gets an untyped WORD slot
## → the injected by-ref arg forwards the aggregate's ADDRESS as a scalar. A whole-value forward to a
## by-ref callee then happens to work, but a copy-to-local + field read (`t := s; t.a`) silently reads 0
## (the address is treated as the struct value). Resolving the param's declared type here makes
## `d_append_cap_params` give the capture a TYPED by-ref param (as a literal-bound local already gets),
## closing that silent miscompile. Returns the param's type span IF it names a struct/enum decl, else 0/0.
d_param_type_span := fn(eph : Option(ptr(mut Param)), cs : usize, cl : usize, decls : rt::Vec, src : ptr(u8)) -> CSpan {
  mut r := CSpan(s = 0, n = 0)
  mut p := eph
  loop {
    match p {
      Some(pq) => {
        pm := deref(param_p(pq))
        if pm.tl != 0 and streq(src, pm.ns, pm.nl, cs, cl) {
          if d_is_agg_type_name(decls, src, pm.ts, pm.tl) { r = CSpan(s = pm.ts, n = pm.tl) }
        }
        p = pm.next
      }
      None => { break }
    }
  }
  r
}
d_local_type_span := fn(head : Option(ptr(mut Stmt)), cs : usize, cl : usize, decls : rt::Vec, na : ptr(mut rt::Arena), src : ptr(u8)) -> CSpan {
  mut r := CSpan(s = 0, n = 0)
  mut st : Option(ptr(mut Stmt)) = head
  loop {
    match st {
      Some(stq) => {
        x := deref(stmt_p(Stmt, stq))
        match x {
          Stmt::Assign(ns, nl, v, nx) => {
            if str_at((src + ns), nl) == str_at((src + cs), cl) {
              lt := d_lit_type_span(v, src)
              if lt.n != 0 { r = lt }
              else {
                ct := d_call_ret_type_span(v, decls, src)
                if ct.n != 0 { r = ct }
                else {
                  ## The RHS is not a directly-bound struct/enum LITERAL or aggregate-returning call — fall
                  ## back to the local's EXPLICIT `: T` annotation (an array `arr : [u64;3]`, or any typed local).
                  ## Lets `d_capture_pass` type + inject a by-ref capture of an annotated non-scalar local instead
                  ## of the fail-loud. `local_type_span` reads the `: T` span in source after the name.
                  at := local_type_span(src, ns, nl)
                  if at.n != 0 { r = CSpan(s = at.s, n = at.n) }
                }
              }
            }
          }
          Stmt::If(c, th, el, nx) => { rt := d_local_type_span(th, cs, cl, decls, na, src); if rt.n != 0 { r = rt } else { re := d_local_type_span(el, cs, cl, decls, na, src); if re.n != 0 { r = re } } }
          Stmt::While(c, b, nx) => { rw := d_local_type_span(b, cs, cl, decls, na, src); if rw.n != 0 { r = rw } }
          Stmt::For(fns, fnl, lo, hi, b, nx) => { rf := d_local_type_span(b, cs, cl, decls, na, src); if rf.n != 0 { r = rf } }
          Stmt::Loop(b, nx) => { rl := d_local_type_span(b, cs, cl, decls, na, src); if rl.n != 0 { r = rl } }
          Stmt::Unchecked(b, nx) => { rl := d_local_type_span(b, cs, cl, decls, na, src); if rl.n != 0 { r = rl } }
          Stmt::AllocWith(ae, b, nx) => { rl := d_local_type_span(b, cs, cl, decls, na, src); if rl.n != 0 { r = rl } }
          Stmt::FieldAssign | Stmt::Return | Stmt::Match | Stmt::DerefAssign | Stmt::IndexAssign
            | Stmt::IndexFieldAssign | Stmt::FieldPathAssign | Stmt::Break | Stmt::Continue | Stmt::ExprStmt
            | Stmt::CompIf | Stmt::CompFor | Stmt::CompMatch | Stmt::CompForRange => {}
        }
        st = stmt_next(stq)
      }
      None => { break }
    }
  }
  r
}
## Is `[s,n)` a CAPTURE name (a free var: not a lambda param, not a body local, not a top-level decl,
## and not a PRELUDE namespace identifier `target`/`Arch`/`verify`/`Ordering` — those are comptime
## built-ins reached via `.` (`target.arch`, `Arch.x86_64`), NOT captured enclosing values).
d_is_cap_name := fn(s : usize, n : usize, ph : Option(ptr(mut Param)), na : ptr(mut rt::Arena), decls : rt::Vec, src : ptr(u8), locals : ptr(rt::Vec)) -> bool {
  mut r := true
  if d_is_param(s, n, ph, na, src) { r = false }
  if d_cap_has(locals, s, n, src) { r = false }
  if d_is_topdecl(s, n, decls, src) { r = false }
  nm := str_at((src + s), n)
  if nm == "target" { r = false }
  if nm == "Arch" { r = false }
  if nm == "verify" { r = false }
  if nm == "Ordering" { r = false }
  r
}
## A `.field`/`[index]` access on a captured var proves the capture is a NON-SCALAR (struct/enum). If
## its type resolves (`cap := StructLit/EnumLit` in the enclosing body) it will be given a TYPED by-ref
## capture param — fine. If it does NOT resolve, an untyped-word capture param would be field-accessed
## → a silent miscompile, so set `hardreject` (the caller then rejects fail-loud).
d_flag_nonscalar_base := fn(b : ptr(Expr), ph : Option(ptr(mut Param)), na : ptr(mut rt::Arena), decls : rt::Vec, src : ptr(u8), locals : ptr(rt::Vec), body : Option(ptr(mut Stmt)), hardreject : ptr(mut bool)) {
  match deref(b) {
    Expr::Var(vs, vn) => {
      if d_is_cap_name(vs, vn, ph, na, decls, src, locals) {
        ts := d_local_type_span(body, vs, vn, decls, na, src)
        if ts.n == 0 { deref(hardreject) = true }
      }
    }
    Expr::Num | Expr::BoolLit | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit
      | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit
      | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked
      | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => {}
  }
}
## Is parameter `i` of the function `d` declared `: type`?
d_param_is_type := fn(d : Decl, i : usize, src : ptr(u8)) -> bool {
  mut p := d.params_head
  mut k : usize = 0
  loop {
    match p {
      Some(pq) => {
        pm := deref(param_p(pq))
        if k == i { return str_at((src + pm.ts), pm.tl) == "type" }
        k += 1
        p = pm.next
      }
      None => { return false }
    }
  }
  false
}
## #2570 — is argument `i` of a call to `[cs,cl)` a primitive TYPE's name passed where a type is
## expected (`pick(u64, x)`, `size(u8)`)? Such a name is not a capture. The name is not a keyword
## (Grammar §2.3), so one the enclosing function binds (`body`, `eph`) stays a capture. So does one at a
## position some function of the callee's name does not declare `: type`: unbound there, it is refused,
## because the call could still be resolved to that function (#1376).
d_is_type_arg := fn(cs : usize, cl : usize, i : usize, e : ptr(Expr), decls : rt::Vec, na : ptr(mut rt::Arena), body : Option(ptr(mut Stmt)), eph : Option(ptr(mut Param)), src : ptr(u8)) -> bool {
  match deref(e) {
    Expr::Var(s, n) => {
      if str_at((src + s), n) != "str" and not sema::sema_prim_name(src, s, n) { return false }
      if d_is_param(s, n, eph, na, src) { return false }
      mut bound := rt::vec_cap(deref(na), 32)
      mut unhandled := false
      d_cap_locals(body, na, ptr(bound), ptr(unhandled))
      if d_cap_has(ptr(bound), s, n, src) { return false }
      ## the callee by its last path segment
      mut t := cs
      mut k : usize = 0
      while k + 1 < cl {
        if str_at((src + cs + k), 2) == "::" { t = cs + k + 2 }
        k += 1
      }
      nm := str_at((src + t), cl - (t - cs))
      mut takes := nm == "size" or nm == "align" or nm == "typeinfo" or nm == "ptr"
      mut j : usize = 0
      while j < rt::vec_len(decls) {
        d := deref(decl_at(Decl, rt::vec_get(decls, j)))
        if d.is_fn and str_at((src + d.name_start), d.name_len) == nm {
          if not d_param_is_type(d, i, src) { return false }
          takes = true
        }
        j += 1
      }
      takes
    }
    Expr::Num | Expr::BoolLit | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit
      | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit
      | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked
      | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => { false }
  }
}
d_cap_free := fn(e : ptr(Expr), ph : Option(ptr(mut Param)), na : ptr(mut rt::Arena), decls : rt::Vec, src : ptr(u8), locals : ptr(rt::Vec), caps : ptr(rt::Vec), body : Option(ptr(mut Stmt)), eph : Option(ptr(mut Param)), hardreject : ptr(mut bool)) {
  match deref(e) {
    Expr::Var(s, n) => {
      mut skip := false
      if d_is_cap_name(s, n, ph, na, decls, src, locals) == false { skip = true }
      if d_cap_has(caps, s, n, src) { skip = true }
      if skip == false { rt::vec_push(deref(caps), s * 1024 + n) }
    }
    Expr::Bin(op, l, r) => { d_cap_free(l, ph, na, decls, src, locals, caps, body, eph, hardreject); d_cap_free(r, ph, na, decls, src, locals, caps, body, eph, hardreject) }
    Expr::Unchecked(inner) => { d_cap_free(inner, ph, na, decls, src, locals, caps, body, eph, hardreject) }
    Expr::AddrOf(inner) => { d_cap_free(inner, ph, na, decls, src, locals, caps, body, eph, hardreject) }
    Expr::Deref(inner) => { d_cap_free(inner, ph, na, decls, src, locals, caps, body, eph, hardreject) }
    Expr::Try(inner) => { d_cap_free(inner, ph, na, decls, src, locals, caps, body, eph, hardreject) }
    Expr::Field(b, fs, fl) => { d_flag_nonscalar_base(b, ph, na, decls, src, locals, body, hardreject); d_cap_free(b, ph, na, decls, src, locals, caps, body, eph, hardreject) }
    Expr::Index(b, ix) => { d_flag_nonscalar_base(b, ph, na, decls, src, locals, body, hardreject); d_cap_free(b, ph, na, decls, src, locals, caps, body, eph, hardreject); d_cap_free(ix, ph, na, decls, src, locals, caps, body, eph, hardreject) }
    Expr::If(c, th, el) => { d_cap_free(c, ph, na, decls, src, locals, caps, body, eph, hardreject); d_cap_free(th, ph, na, decls, src, locals, caps, body, eph, hardreject); d_cap_free(el, ph, na, decls, src, locals, caps, body, eph, hardreject) }
    Expr::Call(cs, cl, nargs, ah) => {
      mut g : Option(ptr(mut Arg)) = ah
      mut i : usize = 0
      loop {
        match g {
          Some(gq) => {
            ga := deref(arg_p(gq))
            if not d_is_type_arg(cs, cl, i, ga.e, decls, na, body, eph, src) {
              d_cap_free(ga.e, ph, na, decls, src, locals, caps, body, eph, hardreject)
            }
            i += 1
            g = ga.next
          }
          None => { break }
        }
      }
    }
    Expr::Num | Expr::BoolLit | Expr::Match | Expr::StructLit | Expr::EnumLit | Expr::StrLit
      | Expr::ArrayLit | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Lambda | Expr::FnRef
      | Expr::Bitcast | Expr::Loop => {}
  }
}
## Collect the lambda body's INNER LOCAL names (`:=` binding LHS + `for` loop vars) into `locals`, so
## `d_cap_free` does not mistake them for captures. Sets `unhandled` on a binding construct this first
## slice does not fully analyze (a `match` arm's payload binds) — the caller then declines capture
## handling for that lambda (it falls back to the normal lift → sema rejects if it truly captures).
d_cap_locals := fn(head : Option(ptr(mut Stmt)), na : ptr(mut rt::Arena), locals : ptr(rt::Vec), unhandled : ptr(mut bool)) {
  mut st : Option(ptr(mut Stmt)) = head
  loop {
    match st {
      Some(stq) => {
        x := deref(stmt_p(Stmt, stq))
        match x {
          Stmt::Assign(ns, nl, v, nx) => { rt::vec_push(deref(locals), ns * 1024 + nl) }
          Stmt::For(fns, fnl, lo, hi, b, nx) => { rt::vec_push(deref(locals), fns * 1024 + fnl); d_cap_locals(b, na, locals, unhandled) }
          Stmt::If(c, th, el, nx) => { d_cap_locals(th, na, locals, unhandled); d_cap_locals(el, na, locals, unhandled) }
          Stmt::While(c, b, nx) => { d_cap_locals(b, na, locals, unhandled) }
          Stmt::Loop(b, nx) => { d_cap_locals(b, na, locals, unhandled) }
          Stmt::Unchecked(b, nx) => { d_cap_locals(b, na, locals, unhandled) }
          Stmt::AllocWith(ae, b, nx) => { d_cap_locals(b, na, locals, unhandled) }
          Stmt::Match(sc, ah, nx) => {
            ## each arm's payload binds (`E::A(x)` → x) are arm-scoped LOCALS; collect them + recurse arm bodies.
            mut arm : Option(ptr(mut Arm)) = ah
            loop {
              match arm {
                Some(armq) => {
                  am := deref(arm_p(armq))
                  mut bd := am.binds_head
                  loop { match bd { Some(bdq) => { rt::vec_push(deref(locals), bnd_ns(bdq) * 1024 + bnd_nl(bdq)); bd = bnd_next(bdq) }; None => { break } } }
                  d_cap_locals(am.body_stmts, na, locals, unhandled)
                  arm = am.next
                }
                None => { break }
              }
            }
          }
          Stmt::CompIf(c, th, el, nx) => { d_cap_locals(th, na, locals, unhandled); d_cap_locals(el, na, locals, unhandled) }
          Stmt::CompMatch(sc, ah, nx) => { deref(unhandled) = true }
          Stmt::CompFor(vs, vl, iv, b, nx) => { deref(unhandled) = true }
          Stmt::CompForRange(vs, vl, lo, hi, b, nx) => { deref(unhandled) = true }
          Stmt::FieldAssign | Stmt::Return | Stmt::DerefAssign | Stmt::IndexAssign
            | Stmt::IndexFieldAssign | Stmt::FieldPathAssign | Stmt::Break | Stmt::Continue | Stmt::ExprStmt => {}
        }
        st = stmt_next(stq)
      }
      None => { break }
    }
  }
}
## Collect the free vars over a lambda body's STATEMENTS (calls `d_cap_free` on each stmt's exprs).
d_cap_free_stmts := fn(head : Option(ptr(mut Stmt)), ph : Option(ptr(mut Param)), na : ptr(mut rt::Arena), decls : rt::Vec, src : ptr(u8), locals : ptr(rt::Vec), caps : ptr(rt::Vec), body : Option(ptr(mut Stmt)), eph : Option(ptr(mut Param)), hardreject : ptr(mut bool)) {
  mut st : Option(ptr(mut Stmt)) = head
  loop {
    match st {
      Some(stq) => {
        x := deref(stmt_p(Stmt, stq))
        match x {
          Stmt::Assign(ns, nl, v, nx) => { d_cap_free(v, ph, na, decls, src, locals, caps, body, eph, hardreject) }
          Stmt::Return(rv, nx) => { if unchecked bitcast(usize, rv) != 0 { d_cap_free(rv, ph, na, decls, src, locals, caps, body, eph, hardreject) } }
          Stmt::ExprStmt(e, nx) => { d_cap_free(e, ph, na, decls, src, locals, caps, body, eph, hardreject) }
          Stmt::If(c, th, el, nx) => { d_cap_free(c, ph, na, decls, src, locals, caps, body, eph, hardreject); d_cap_free_stmts(th, ph, na, decls, src, locals, caps, body, eph, hardreject); d_cap_free_stmts(el, ph, na, decls, src, locals, caps, body, eph, hardreject) }
          Stmt::While(c, b, nx) => { d_cap_free(c, ph, na, decls, src, locals, caps, body, eph, hardreject); d_cap_free_stmts(b, ph, na, decls, src, locals, caps, body, eph, hardreject) }
          Stmt::For(fns, fnl, lo, hi, b, nx) => { if unchecked bitcast(usize, lo) != 0 { d_cap_free(lo, ph, na, decls, src, locals, caps, body, eph, hardreject) }; if unchecked bitcast(usize, hi) != 0 { d_cap_free(hi, ph, na, decls, src, locals, caps, body, eph, hardreject) }; d_cap_free_stmts(b, ph, na, decls, src, locals, caps, body, eph, hardreject) }
          Stmt::Loop(b, nx) => { d_cap_free_stmts(b, ph, na, decls, src, locals, caps, body, eph, hardreject) }
          Stmt::Unchecked(b, nx) => { d_cap_free_stmts(b, ph, na, decls, src, locals, caps, body, eph, hardreject) }
          Stmt::AllocWith(ae, b, nx) => { d_cap_free_stmts(b, ph, na, decls, src, locals, caps, body, eph, hardreject) }
          Stmt::DerefAssign(p, v, nx) => { d_cap_free(p, ph, na, decls, src, locals, caps, body, eph, hardreject); d_cap_free(v, ph, na, decls, src, locals, caps, body, eph, hardreject) }
          Stmt::IndexAssign(b, ix, v, nx) => { d_cap_free(b, ph, na, decls, src, locals, caps, body, eph, hardreject); d_cap_free(ix, ph, na, decls, src, locals, caps, body, eph, hardreject); d_cap_free(v, ph, na, decls, src, locals, caps, body, eph, hardreject) }
          Stmt::FieldAssign(bns, bnl, fns, fnl, fv, nx) => { d_cap_free(fv, ph, na, decls, src, locals, caps, body, eph, hardreject) }
          Stmt::Match(sc, ah, nx) => {
            d_cap_free(sc, ph, na, decls, src, locals, caps, body, eph, hardreject)
            mut arm : Option(ptr(mut Arm)) = ah
            loop {
              match arm {
                Some(armq) => {
                  am := deref(arm_p(armq))
                  d_cap_free_stmts(am.body_stmts, ph, na, decls, src, locals, caps, body, eph, hardreject)
                  if unchecked bitcast(usize, am.body) != 0 { d_cap_free(am.body, ph, na, decls, src, locals, caps, body, eph, hardreject) }
                  arm = am.next
                }
                None => { break }
              }
            }
          }
          ## comptime constructs: CompIf is FOLDED (handled like `if` — a capture in the kept branch resolves
          ## against its injected param). CompFor/CompForRange/CompMatch stay `unhandled` (set in d_cap_locals)
          ## but their free vars are still collected here, so a CAPTURING one has caps > 0 → d_try_capture
          ## rejects it fail-loud (never a silent miscompile from an un-injected capture in a comptime body).
          Stmt::CompIf(c, th, el, nx) => { d_cap_free(c, ph, na, decls, src, locals, caps, body, eph, hardreject); d_cap_free_stmts(th, ph, na, decls, src, locals, caps, body, eph, hardreject); d_cap_free_stmts(el, ph, na, decls, src, locals, caps, body, eph, hardreject) }
          Stmt::CompForRange(vs, vl, lo, hi, b, nx) => { if unchecked bitcast(usize, lo) != 0 { d_cap_free(lo, ph, na, decls, src, locals, caps, body, eph, hardreject) }; if unchecked bitcast(usize, hi) != 0 { d_cap_free(hi, ph, na, decls, src, locals, caps, body, eph, hardreject) }; d_cap_free_stmts(b, ph, na, decls, src, locals, caps, body, eph, hardreject) }
          Stmt::CompFor(vs, vl, iv, b, nx) => { d_cap_free_stmts(b, ph, na, decls, src, locals, caps, body, eph, hardreject) }
          Stmt::CompMatch(sc, ah, nx) => { d_cap_free(sc, ph, na, decls, src, locals, caps, body, eph, hardreject) }
          Stmt::IndexFieldAssign | Stmt::FieldPathAssign | Stmt::Break | Stmt::Continue => {}
        }
        st = stmt_next(stq)
      }
      None => { break }
    }
  }
}
## ESCAPE: does name `[s,n)` appear as an `Expr::Var` in `e`? (Call callee is a name span, not a Var.)
d_expr_uses_var := fn(e : ptr(Expr), s : usize, n : usize, na : ptr(mut rt::Arena), src : ptr(u8), found : ptr(mut bool)) {
  match deref(e) {
    Expr::Var(vs, vn) => { if str_at((src + vs), vn) == str_at((src + s), n) { deref(found) = true } }
    Expr::Bin(op, l, r) => { d_expr_uses_var(l, s, n, na, src, found); d_expr_uses_var(r, s, n, na, src, found) }
    Expr::Unchecked(inner) => { d_expr_uses_var(inner, s, n, na, src, found) }
    Expr::AddrOf(inner) => { d_expr_uses_var(inner, s, n, na, src, found) }
    Expr::Deref(inner) => { d_expr_uses_var(inner, s, n, na, src, found) }
    Expr::Try(inner) => { d_expr_uses_var(inner, s, n, na, src, found) }
    Expr::Field(b, fs, fl) => { d_expr_uses_var(b, s, n, na, src, found) }
    Expr::Index(b, ix) => { d_expr_uses_var(b, s, n, na, src, found); d_expr_uses_var(ix, s, n, na, src, found) }
    Expr::Slice(b, lo, hi) => { d_expr_uses_var(b, s, n, na, src, found); d_expr_uses_var(lo, s, n, na, src, found); d_expr_uses_var(hi, s, n, na, src, found) }
    Expr::If(c, th, el) => { d_expr_uses_var(c, s, n, na, src, found); d_expr_uses_var(th, s, n, na, src, found); d_expr_uses_var(el, s, n, na, src, found) }
    Expr::Call(cs, cl, nargs, ah) => {
      mut g : Option(ptr(mut Arg)) = ah
      loop {
        match g {
          Some(gq) => {
            ga := deref(arg_p(gq))
            d_expr_uses_var(ga.e, s, n, na, src, found)
            g = ga.next
          }
          None => { break }
        }
      }
    }
    Expr::Num | Expr::BoolLit | Expr::Match | Expr::StructLit | Expr::EnumLit | Expr::StrLit
      | Expr::ArrayLit | Expr::FloatLit | Expr::CompField | Expr::Lambda | Expr::FnRef | Expr::Bitcast
      | Expr::Loop => {}
  }
}
d_stmts_use_var := fn(head : Option(ptr(mut Stmt)), s : usize, n : usize, na : ptr(mut rt::Arena), src : ptr(u8), found : ptr(mut bool)) {
  mut st : Option(ptr(mut Stmt)) = head
  loop {
    match st {
      Some(stq) => {
        x := deref(stmt_p(Stmt, stq))
        match x {
          Stmt::Assign(ns, nl, v, nx) => { d_expr_uses_var(v, s, n, na, src, found) }
          Stmt::Return(rv, nx) => { if unchecked bitcast(usize, rv) != 0 { d_expr_uses_var(rv, s, n, na, src, found) } }
          Stmt::ExprStmt(e, nx) => { d_expr_uses_var(e, s, n, na, src, found) }
          Stmt::If(c, th, el, nx) => { d_expr_uses_var(c, s, n, na, src, found); d_stmts_use_var(th, s, n, na, src, found); d_stmts_use_var(el, s, n, na, src, found) }
          Stmt::While(c, b, nx) => { d_expr_uses_var(c, s, n, na, src, found); d_stmts_use_var(b, s, n, na, src, found) }
          Stmt::For(fns, fnl, lo, hi, b, nx) => { if unchecked bitcast(usize, lo) != 0 { d_expr_uses_var(lo, s, n, na, src, found) }; if unchecked bitcast(usize, hi) != 0 { d_expr_uses_var(hi, s, n, na, src, found) }; d_stmts_use_var(b, s, n, na, src, found) }
          Stmt::Loop(b, nx) => { d_stmts_use_var(b, s, n, na, src, found) }
          Stmt::Unchecked(b, nx) => { d_stmts_use_var(b, s, n, na, src, found) }
          Stmt::AllocWith(ae, b, nx) => { d_stmts_use_var(b, s, n, na, src, found) }
          Stmt::DerefAssign(p, v, nx) => { d_expr_uses_var(p, s, n, na, src, found); d_expr_uses_var(v, s, n, na, src, found) }
          Stmt::IndexAssign(b, ix, v, nx) => { d_expr_uses_var(b, s, n, na, src, found); d_expr_uses_var(ix, s, n, na, src, found); d_expr_uses_var(v, s, n, na, src, found) }
          Stmt::FieldAssign(bns, bnl, fns, fnl, fv, nx) => { d_expr_uses_var(fv, s, n, na, src, found) }
          Stmt::FieldPathAssign(pl, fpv, nx) => { d_expr_uses_var(fpv, s, n, na, src, found) }
          Stmt::IndexFieldAssign(b, ix, fs, fl, v, nx) => { d_expr_uses_var(v, s, n, na, src, found) }
          Stmt::Match(sc, ah, nx) => { d_expr_uses_var(sc, s, n, na, src, found) }
          Stmt::Break | Stmt::Continue | Stmt::CompIf | Stmt::CompFor | Stmt::CompMatch
            | Stmt::CompForRange => {}
        }
        st = stmt_next(stq)
      }
      None => { break }
    }
  }
}
## CALL REWRITE — append a trailing `Var(cap)` Arg per capture to every direct call `f(...)` in `e`.
d_expr_rw_calls := fn(e : ptr(Expr), fs : usize, fl : usize, caps : ptr(rt::Vec), na : ptr(mut rt::Arena), src : ptr(u8)) {
  match deref(e) {
    Expr::Bin(op, l, r) => { d_expr_rw_calls(l, fs, fl, caps, na, src); d_expr_rw_calls(r, fs, fl, caps, na, src) }
    Expr::Unchecked(inner) => { d_expr_rw_calls(inner, fs, fl, caps, na, src) }
    Expr::AddrOf(inner) => { d_expr_rw_calls(inner, fs, fl, caps, na, src) }
    Expr::Deref(inner) => { d_expr_rw_calls(inner, fs, fl, caps, na, src) }
    Expr::Try(inner) => { d_expr_rw_calls(inner, fs, fl, caps, na, src) }
    Expr::Field(b, ffs, ffl) => { d_expr_rw_calls(b, fs, fl, caps, na, src) }
    Expr::Index(b, ix) => { d_expr_rw_calls(b, fs, fl, caps, na, src); d_expr_rw_calls(ix, fs, fl, caps, na, src) }
    Expr::If(c, th, el) => { d_expr_rw_calls(c, fs, fl, caps, na, src); d_expr_rw_calls(th, fs, fl, caps, na, src); d_expr_rw_calls(el, fs, fl, caps, na, src) }
    Expr::Call(cs, cl, nargs, ah) => {
      mut g : Option(ptr(mut Arg)) = ah
      loop {
        match g {
          Some(gq) => {
            ga := deref(arg_p(gq))
            d_expr_rw_calls(ga.e, fs, fl, caps, na, src)
            g = ga.next
          }
          None => { break }
        }
      }
      if str_at((src + cs), cl) == str_at((src + fs), fl) {
        ncaps := rt::vec_len(deref(caps))
        ## build a chain of `Var(cap)` Args via the PARSER's node builders (`newnode`/`gnode`) + linker
        ## (`set_arg_next`) — the stores must run in the parser module (they mis-lower in the driver,
        ## writing a pointer instead of copying); the Call-node OVERWRITE below is a local-enum store via
        ## an inline bitcast, which DOES work in the driver (the Lambda→FnRef rewrite uses the same shape).
        mut chain_head : Option(ptr(mut Arg)) = Option.None
        mut chain_tail : Option(ptr(mut Arg)) = Option.None
        mut k : usize = 0
        while k < ncaps {
          pk := rt::vec_get(deref(caps), k)
          vptr := parser::newnode(na, Expr.Var(pk / 1024, pk % 1024))
          argh := parser::gnode(na, Arg(e = vptr, next = Option.None))
          match chain_tail { Some(ct0) => { parser::set_arg_next(na, ct0, Option.Some(argh)) }; None => { chain_head = Option.Some(argh) } }
          chain_tail = Option.Some(argh)
          k = k + 1
        }
        match ah {
          None => {
            nc := Expr.Call(cs, cl, nargs + ncaps, chain_head)
            deref(unchecked bitcast(ptr(mut Expr), e)) = nc
          }
          Some(ahq) => {
            d_args_append(na, ahq, chain_head)
            nc := Expr.Call(cs, cl, nargs + ncaps, ah)
            deref(unchecked bitcast(ptr(mut Expr), e)) = nc
          }
        }
      }
    }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Match | Expr::StructLit | Expr::EnumLit
      | Expr::StrLit | Expr::ArrayLit | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Lambda
      | Expr::FnRef | Expr::Bitcast | Expr::Loop => {}
  }
}
d_stmts_rw_calls := fn(head : Option(ptr(mut Stmt)), fs : usize, fl : usize, caps : ptr(rt::Vec), na : ptr(mut rt::Arena), src : ptr(u8)) {
  mut st : Option(ptr(mut Stmt)) = head
  loop {
    match st {
      Some(stq) => {
        x := deref(stmt_p(Stmt, stq))
        match x {
          Stmt::Assign(ns, nl, v, nx) => { d_expr_rw_calls(v, fs, fl, caps, na, src) }
          Stmt::Return(rv, nx) => { if unchecked bitcast(usize, rv) != 0 { d_expr_rw_calls(rv, fs, fl, caps, na, src) } }
          Stmt::ExprStmt(e, nx) => { d_expr_rw_calls(e, fs, fl, caps, na, src) }
          Stmt::If(c, th, el, nx) => { d_expr_rw_calls(c, fs, fl, caps, na, src); d_stmts_rw_calls(th, fs, fl, caps, na, src); d_stmts_rw_calls(el, fs, fl, caps, na, src) }
          Stmt::While(c, b, nx) => { d_expr_rw_calls(c, fs, fl, caps, na, src); d_stmts_rw_calls(b, fs, fl, caps, na, src) }
          Stmt::For(fns, fnl, lo, hi, b, nx) => { if unchecked bitcast(usize, lo) != 0 { d_expr_rw_calls(lo, fs, fl, caps, na, src) }; if unchecked bitcast(usize, hi) != 0 { d_expr_rw_calls(hi, fs, fl, caps, na, src) }; d_stmts_rw_calls(b, fs, fl, caps, na, src) }
          Stmt::Loop(b, nx) => { d_stmts_rw_calls(b, fs, fl, caps, na, src) }
          Stmt::Unchecked(b, nx) => { d_stmts_rw_calls(b, fs, fl, caps, na, src) }
          Stmt::AllocWith(ae, b, nx) => { d_stmts_rw_calls(b, fs, fl, caps, na, src) }
          Stmt::DerefAssign(p, v, nx) => { d_expr_rw_calls(p, fs, fl, caps, na, src); d_expr_rw_calls(v, fs, fl, caps, na, src) }
          Stmt::IndexAssign(b, ix, v, nx) => { d_expr_rw_calls(b, fs, fl, caps, na, src); d_expr_rw_calls(ix, fs, fl, caps, na, src); d_expr_rw_calls(v, fs, fl, caps, na, src) }
          Stmt::FieldAssign(bns, bnl, ffs, ffl, fv, nx) => { d_expr_rw_calls(fv, fs, fl, caps, na, src) }
          Stmt::FieldPathAssign(pl, fpv, nx) => { d_expr_rw_calls(fpv, fs, fl, caps, na, src) }
          Stmt::IndexFieldAssign(b, ix, ffs, ffl, v, nx) => { d_expr_rw_calls(v, fs, fl, caps, na, src) }
          Stmt::Match(sc, ah, nx) => { d_expr_rw_calls(sc, fs, fl, caps, na, src) }
          Stmt::Break | Stmt::Continue | Stmt::CompIf | Stmt::CompFor | Stmt::CompMatch
            | Stmt::CompForRange => {}
        }
        st = stmt_next(stq)
      }
      None => { break }
    }
  }
}
## ---- FN-6 §6.2 — capturing closure through a LOOP / NON-FORWARDING higher-order fn (HOF) ----
## When a capturing closure `f` escapes as a VALUE argument to a call `H(a, f, b)` where `H` is a
## user fn (e.g. `twice(g, x){ g(x) + g(x) }`, `map`, `filter`), the forwarding-inline can't help (H
## keeps `g` and calls it inside a loop / more than once). §6.2: generic code taking a callable
## MONOMORPHIZES over the concrete closure type — so specialize `H` to THIS closure: append f's
## captures as trailing params of `H`, thread them into every `g(cargs)` call inside `H`'s body
## (`g(cargs) -> g(cargs, <caps>)`), and append the captures at the `H(f, …)` call site (`H(f, a, b)
## -> H(f, a, b, <caps>)`). `g` stays a code-pointer PARAM; `g(cargs, caps)` is the same indirect
## call-through-slot as a non-capturing fn-value HOF, and f's lifted fn already takes `(…, caps)` from
## the ordinary capture pass — so the captures reach the call VISIBLY, no `dyn`/box (I3).
##
## FIRST INCREMENT — in-place specialization of a NON-GENERIC `H` that is called EXACTLY ONCE in the
## whole program, with f used ONLY as that one HOF argument. The single-call-site guard makes the
## in-place mutation of `H` safe (a second call would see the widened arity); anything outside this
## shape returns false → the caller keeps the fail-loud reject (never a silent miscompile). A generic
## HOF (`map(T, U, …)`) and multi-call-site specialization (a per-closure CLONE of `H`) are follow-ups.
## 1 if expr `e` is exactly `Var([fs,fl))`, else 0 — a SINGLE-match helper (kept standalone so the
## call-argument test below never binds a struct-returning-call local inside a match-arm while, a shape
## the frozen seed mis-sema's / crashes on; mirrors `d_array_lit`'s single-match style).
d_is_var_named := fn(e : ptr(Expr), fs : usize, fl : usize, src : ptr(u8)) -> usize {
  mut r : usize = 0
  match deref(e) {
    Expr::Var(vs, vn) => { if str_at((src + vs), vn) == str_at((src + fs), fl) { r = 1 } }
    Expr::Num | Expr::BoolLit | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit
      | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit
      | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked
      | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => {}
  }
  r
}
## Scan expr `e` for value-uses of the closure name `[fs,fl)`. SCALAR out-params (no struct ptr): `nt`
## counts TOTAL `Expr::Var(f)` uses; `nf` counts uses that are a DIRECT ARGUMENT of a `Call`, recording
## that call's callee span (`hs`/`hl`) + the f-arg position (`ap`). Mirrors `d_expr_uses_var`'s form
## coverage so `nt` stays consistent with the escape detector.
d_scan_hof_expr := fn(e : ptr(Expr), fs : usize, fl : usize, na : ptr(mut rt::Arena), src : ptr(u8), nt : ptr(mut usize), nf : ptr(mut usize), hs : ptr(mut usize), hl : ptr(mut usize), ap : ptr(mut usize)) {
  match deref(e) {
    Expr::Var(vs, vn) => { if str_at((src + vs), vn) == str_at((src + fs), fl) { n0 := deref(nt); deref(nt) = n0 + 1 } }
    Expr::Bin(op, l, r) => { d_scan_hof_expr(l, fs, fl, na, src, nt, nf, hs, hl, ap); d_scan_hof_expr(r, fs, fl, na, src, nt, nf, hs, hl, ap) }
    Expr::Unchecked(inner) => { d_scan_hof_expr(inner, fs, fl, na, src, nt, nf, hs, hl, ap) }
    Expr::AddrOf(inner) => { d_scan_hof_expr(inner, fs, fl, na, src, nt, nf, hs, hl, ap) }
    Expr::Deref(inner) => { d_scan_hof_expr(inner, fs, fl, na, src, nt, nf, hs, hl, ap) }
    Expr::Try(inner) => { d_scan_hof_expr(inner, fs, fl, na, src, nt, nf, hs, hl, ap) }
    Expr::Field(b, ffs, ffl) => { d_scan_hof_expr(b, fs, fl, na, src, nt, nf, hs, hl, ap) }
    Expr::Index(b, ix) => { d_scan_hof_expr(b, fs, fl, na, src, nt, nf, hs, hl, ap); d_scan_hof_expr(ix, fs, fl, na, src, nt, nf, hs, hl, ap) }
    Expr::Slice(b, lo, hi) => { d_scan_hof_expr(b, fs, fl, na, src, nt, nf, hs, hl, ap); d_scan_hof_expr(lo, fs, fl, na, src, nt, nf, hs, hl, ap); d_scan_hof_expr(hi, fs, fl, na, src, nt, nf, hs, hl, ap) }
    Expr::If(c, th, el) => { d_scan_hof_expr(c, fs, fl, na, src, nt, nf, hs, hl, ap); d_scan_hof_expr(th, fs, fl, na, src, nt, nf, hs, hl, ap); d_scan_hof_expr(el, fs, fl, na, src, nt, nf, hs, hl, ap) }
    Expr::Call(cs, cl, nargs, ah) => {
      mut g : Option(ptr(mut Arg)) = ah
      mut idx := 0
      loop {
        match g {
          Some(gq) => {
            ga := deref(arg_p(gq))
            if d_is_var_named(ga.e, fs, fl, src) == 1 { deref(hs) = cs; deref(hl) = cl; deref(ap) = idx; f0 := deref(nf); deref(nf) = f0 + 1 }
            d_scan_hof_expr(ga.e, fs, fl, na, src, nt, nf, hs, hl, ap)
            g = ga.next
            idx = idx + 1
          }
          None => { break }
        }
      }
    }
    Expr::Num | Expr::BoolLit | Expr::Match | Expr::StructLit | Expr::EnumLit | Expr::StrLit
      | Expr::ArrayLit | Expr::FloatLit | Expr::CompField | Expr::Lambda | Expr::FnRef | Expr::Bitcast
      | Expr::Loop => {}
  }
}
d_scan_hof_stmts := fn(head : Option(ptr(mut Stmt)), fs : usize, fl : usize, na : ptr(mut rt::Arena), src : ptr(u8), nt : ptr(mut usize), nf : ptr(mut usize), hs : ptr(mut usize), hl : ptr(mut usize), ap : ptr(mut usize)) {
  mut st : Option(ptr(mut Stmt)) = head
  loop {
    match st {
      Some(stq) => {
        x := deref(stmt_p(Stmt, stq))
        match x {
          Stmt::Assign(ns, nl, v, nx) => { d_scan_hof_expr(v, fs, fl, na, src, nt, nf, hs, hl, ap) }
          Stmt::Return(rv, nx) => { if unchecked bitcast(usize, rv) != 0 { d_scan_hof_expr(rv, fs, fl, na, src, nt, nf, hs, hl, ap) } }
          Stmt::ExprStmt(e, nx) => { d_scan_hof_expr(e, fs, fl, na, src, nt, nf, hs, hl, ap) }
          Stmt::If(c, th, el, nx) => { d_scan_hof_expr(c, fs, fl, na, src, nt, nf, hs, hl, ap); d_scan_hof_stmts(th, fs, fl, na, src, nt, nf, hs, hl, ap); d_scan_hof_stmts(el, fs, fl, na, src, nt, nf, hs, hl, ap) }
          Stmt::While(c, b, nx) => { d_scan_hof_expr(c, fs, fl, na, src, nt, nf, hs, hl, ap); d_scan_hof_stmts(b, fs, fl, na, src, nt, nf, hs, hl, ap) }
          Stmt::For(fns, fnl, lo, hi, b, nx) => { if unchecked bitcast(usize, lo) != 0 { d_scan_hof_expr(lo, fs, fl, na, src, nt, nf, hs, hl, ap) }; if unchecked bitcast(usize, hi) != 0 { d_scan_hof_expr(hi, fs, fl, na, src, nt, nf, hs, hl, ap) }; d_scan_hof_stmts(b, fs, fl, na, src, nt, nf, hs, hl, ap) }
          Stmt::Loop(b, nx) => { d_scan_hof_stmts(b, fs, fl, na, src, nt, nf, hs, hl, ap) }
          Stmt::Unchecked(b, nx) => { d_scan_hof_stmts(b, fs, fl, na, src, nt, nf, hs, hl, ap) }
          Stmt::AllocWith(ae, b, nx) => { d_scan_hof_stmts(b, fs, fl, na, src, nt, nf, hs, hl, ap) }
          Stmt::DerefAssign(p, v, nx) => { d_scan_hof_expr(p, fs, fl, na, src, nt, nf, hs, hl, ap); d_scan_hof_expr(v, fs, fl, na, src, nt, nf, hs, hl, ap) }
          Stmt::IndexAssign(b, ix, v, nx) => { d_scan_hof_expr(b, fs, fl, na, src, nt, nf, hs, hl, ap); d_scan_hof_expr(ix, fs, fl, na, src, nt, nf, hs, hl, ap); d_scan_hof_expr(v, fs, fl, na, src, nt, nf, hs, hl, ap) }
          Stmt::FieldAssign(bns, bnl, ffs, ffl, fv, nx) => { d_scan_hof_expr(fv, fs, fl, na, src, nt, nf, hs, hl, ap) }
          Stmt::FieldPathAssign(pl, fpv, nx) => { d_scan_hof_expr(fpv, fs, fl, na, src, nt, nf, hs, hl, ap) }
          Stmt::IndexFieldAssign(b, ix, ffs, ffl, v, nx) => { d_scan_hof_expr(v, fs, fl, na, src, nt, nf, hs, hl, ap) }
          Stmt::Match(sc, ah, nx) => { d_scan_hof_expr(sc, fs, fl, na, src, nt, nf, hs, hl, ap) }
          Stmt::Break | Stmt::Continue | Stmt::CompIf | Stmt::CompFor | Stmt::CompMatch
            | Stmt::CompForRange => {}
        }
        st = stmt_next(stq)
      }
      None => { break }
    }
  }
}
## Count `Call` occurrences whose callee is `[cs,cl)` in expr `e` (guards the single-call-site rewrite).
d_count_calls_expr := fn(e : ptr(Expr), cs : usize, cl : usize, na : ptr(mut rt::Arena), src : ptr(u8), cnt : ptr(mut usize)) {
  match deref(e) {
    Expr::Bin(op, l, r) => { d_count_calls_expr(l, cs, cl, na, src, cnt); d_count_calls_expr(r, cs, cl, na, src, cnt) }
    Expr::Unchecked(inner) => { d_count_calls_expr(inner, cs, cl, na, src, cnt) }
    Expr::AddrOf(inner) => { d_count_calls_expr(inner, cs, cl, na, src, cnt) }
    Expr::Deref(inner) => { d_count_calls_expr(inner, cs, cl, na, src, cnt) }
    Expr::Try(inner) => { d_count_calls_expr(inner, cs, cl, na, src, cnt) }
    Expr::Field(b, ffs, ffl) => { d_count_calls_expr(b, cs, cl, na, src, cnt) }
    Expr::Index(b, ix) => { d_count_calls_expr(b, cs, cl, na, src, cnt); d_count_calls_expr(ix, cs, cl, na, src, cnt) }
    Expr::Slice(b, lo, hi) => { d_count_calls_expr(b, cs, cl, na, src, cnt); d_count_calls_expr(lo, cs, cl, na, src, cnt); d_count_calls_expr(hi, cs, cl, na, src, cnt) }
    Expr::If(c, th, el) => { d_count_calls_expr(c, cs, cl, na, src, cnt); d_count_calls_expr(th, cs, cl, na, src, cnt); d_count_calls_expr(el, cs, cl, na, src, cnt) }
    Expr::Call(ecs, ecl, nargs, ah) => {
      mut g : Option(ptr(mut Arg)) = ah
      if str_at((src + ecs), ecl) == str_at((src + cs), cl) { c0 := deref(cnt); deref(cnt) = c0 + 1 }
      loop {
        match g {
          Some(gq) => {
            ga := deref(arg_p(gq))
            d_count_calls_expr(ga.e, cs, cl, na, src, cnt)
            g = ga.next
          }
          None => { break }
        }
      }
    }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Match | Expr::StructLit | Expr::EnumLit
      | Expr::StrLit | Expr::ArrayLit | Expr::FloatLit | Expr::CompField | Expr::Lambda | Expr::FnRef
      | Expr::Bitcast | Expr::Loop => {}
  }
}
d_count_calls_stmts := fn(head : Option(ptr(mut Stmt)), cs : usize, cl : usize, na : ptr(mut rt::Arena), src : ptr(u8), cnt : ptr(mut usize)) {
  mut st : Option(ptr(mut Stmt)) = head
  loop {
    match st {
      Some(stq) => {
        x := deref(stmt_p(Stmt, stq))
        match x {
          Stmt::Assign(ns, nl, v, nx) => { d_count_calls_expr(v, cs, cl, na, src, cnt) }
          Stmt::Return(rv, nx) => { if unchecked bitcast(usize, rv) != 0 { d_count_calls_expr(rv, cs, cl, na, src, cnt) } }
          Stmt::ExprStmt(e, nx) => { d_count_calls_expr(e, cs, cl, na, src, cnt) }
          Stmt::If(c, th, el, nx) => { d_count_calls_expr(c, cs, cl, na, src, cnt); d_count_calls_stmts(th, cs, cl, na, src, cnt); d_count_calls_stmts(el, cs, cl, na, src, cnt) }
          Stmt::While(c, b, nx) => { d_count_calls_expr(c, cs, cl, na, src, cnt); d_count_calls_stmts(b, cs, cl, na, src, cnt) }
          Stmt::For(fns, fnl, lo, hi, b, nx) => { if unchecked bitcast(usize, lo) != 0 { d_count_calls_expr(lo, cs, cl, na, src, cnt) }; if unchecked bitcast(usize, hi) != 0 { d_count_calls_expr(hi, cs, cl, na, src, cnt) }; d_count_calls_stmts(b, cs, cl, na, src, cnt) }
          Stmt::Loop(b, nx) => { d_count_calls_stmts(b, cs, cl, na, src, cnt) }
          Stmt::Unchecked(b, nx) => { d_count_calls_stmts(b, cs, cl, na, src, cnt) }
          Stmt::AllocWith(ae, b, nx) => { d_count_calls_stmts(b, cs, cl, na, src, cnt) }
          Stmt::DerefAssign(p, v, nx) => { d_count_calls_expr(p, cs, cl, na, src, cnt); d_count_calls_expr(v, cs, cl, na, src, cnt) }
          Stmt::IndexAssign(b, ix, v, nx) => { d_count_calls_expr(b, cs, cl, na, src, cnt); d_count_calls_expr(ix, cs, cl, na, src, cnt); d_count_calls_expr(v, cs, cl, na, src, cnt) }
          Stmt::FieldAssign(bns, bnl, ffs, ffl, fv, nx) => { d_count_calls_expr(fv, cs, cl, na, src, cnt) }
          Stmt::FieldPathAssign(pl, fpv, nx) => { d_count_calls_expr(fpv, cs, cl, na, src, cnt) }
          Stmt::IndexFieldAssign(b, ix, ffs, ffl, v, nx) => { d_count_calls_expr(v, cs, cl, na, src, cnt) }
          Stmt::Match(sc, ah, nx) => { d_count_calls_expr(sc, cs, cl, na, src, cnt) }
          Stmt::Break | Stmt::Continue | Stmt::CompIf | Stmt::CompFor | Stmt::CompMatch
            | Stmt::CompForRange => {}
        }
        st = stmt_next(stq)
      }
      None => { break }
    }
  }
}
d_count_prog_calls := fn(cs : usize, cl : usize, decls : rt::Vec, na : ptr(mut rt::Arena), src : ptr(u8)) -> usize {
  mut cnt : usize = 0
  mut i : usize = 0
  while i < rt::vec_len(decls) {
    d := deref(decl_at(Decl, rt::vec_get(decls, i)))
    if d.is_fn {
      d_count_calls_stmts(d.body_stmts, cs, cl, na, src, ptr(cnt))
      if unchecked bitcast(usize, d.value) != 0 { d_count_calls_expr(d.value, cs, cl, na, src, ptr(cnt)) }
    }
    i = i + 1
  }
  cnt
}
## Byte offset (0-based) of the LAST `::` separator within span `[cs, cs+cl)`, else -1 (unqualified).
## Mirrors lower::colon_pos — splits `a::b::c` into module head `a::b` + tail fn `c`.
pub d_colon_pos := fn(src : ptr(u8), cs : usize, cl : usize) -> i64 {
  mut res := -1
  mut i : usize = 0
  while i + 1 < cl {
    if str_at((src + cs + i), 1) == ":" and str_at((src + cs + i + 1), 1) == ":" { res = i64(i); i = i + 2 } else { i = i + 1 }
  }
  res
}
## Compare a callee's module HEAD `[bs,bl)` (source form `alloc::vec`) against a decl's MANGLED
## module span `[as_,al)` (`alloc__vec`), treating `:` and `_` as the SAME separator char. Mirrors
## lower::mod_seg_eq. Real segment names use only alnum + `_`; the `:`↔`_` loosening fires only at a
## qualified-source `::`, so a plain bare-name match is unaffected (this helper isn't used for that).
d_mod_seg_eq := fn(src : ptr(u8), as_ : usize, al : usize, bs : usize, bl : usize) -> bool {
  if al != bl { return false }
  mut ok := true
  mut i : usize = 0
  while i < al {
    ca := str_at((src + as_ + i), 1)
    cb := str_at((src + bs + i), 1)
    if ca != cb {
      sepa := ca == ":" or ca == "_"
      sepb := cb == ":" or cb == "_"
      if not (sepa and sepb) { ok = false }
    }
    i = i + 1
  }
  ok
}

## TOOL-6 — materialize the source path for each contiguous declaration-module range in the exact
## order consumed by `lower::module_decl_ranges`. `pv` contains the full front-end list (including the
## anonymous package root and any driver-added ambient file); matching the declaration's module-name
## span against `name_start/name_len` therefore also covers synthetic manifest declarations, which are
## appended after the ordinary source declarations and would otherwise become `<unmapped-module>`.
d_emission_paths := fn(decls : rt::Vec, pv : rt::Vec, name_start : rt::Vec, name_len : rt::Vec, src : ptr(u8), in out tar : rt::Arena) -> str {
  cnt := rt::vec_len(decls)
  pcount := rt::vec_len(pv)
  mut out := rt::strbuf(tar, 16777216)
  mut i : usize = 0
  while i < cnt {
    d := deref(decl_get(ptr(decls), i))
    ms := d.mod_start
    ml := d.mod_len
    mut j := i + 1
    mut go := true
    while go {
      mut same := false
      if j < cnt {
        dj := deref(decl_get(ptr(decls), j))
        if dj.mod_start == ms and dj.mod_len == ml { same = true }
      }
      if same { j += 1 } else { go = false }
    }
    mut path_i := pcount
    mut k : usize = 0
    while k < pcount and path_i == pcount {
      ns := rt::vec_get(name_start, k)
      nl := rt::vec_get(name_len, k)
      if d_mod_seg_eq(src, ms, ml, ns, nl) { path_i = k }
      k += 1
    }
    if path_i < pcount {
      p := rt::svec_str_get(pv, path_i)
      kpath := rt::push_str(out, p)
    } else {
      kun := rt::push_str(out, "<unmapped-module>")
    }
    knl := rt::push_byte(out, 10)
    i = j
  }
  return str_at(out.data, out.len)
}

## Decl index+1 of a user fn matching callee span `[cs,cl)`, else 0. A BARE callee (`twice`) matches
## by whole name (byte-identical to the former form — fixpoint-safe). A QUALIFIED callee
## (`alloc::vec::map`) splits at the LAST `::` into module head `alloc::vec` + tail `map`, matching a
## decl whose NAME == tail AND whose (mangled) module == the head (segment-aware) — so the right one
## of several same-tail-name generics (`alloc::vec::map` vs `result::map`) is resolved. Mirrors the
## lowerer's qualified-callee resolution (colon_pos + callee_name_span + mod_head_matches).
d_find_fn_decl := fn(cs : usize, cl : usize, decls : rt::Vec, src : ptr(u8)) -> usize {
  mut r : usize = 0
  mut i : usize = 0
  cp := d_colon_pos(src, cs, cl)
  if cp >= 0 {
    hl := usize(cp)                  ## module-head length
    ts := cs + hl + 2                ## tail fn-name span (skip `::`)
    tl := cl - hl - 2
    while i < rt::vec_len(decls) {
      d := deref(decl_at(Decl, rt::vec_get(decls, i)))
      if d.is_fn { if d.name_len != 0 {
        if str_at((src + d.name_start), d.name_len) == str_at((src + ts), tl) {
          if d_mod_seg_eq(src, d.mod_start, d.mod_len, cs, hl) { r = i + 1 } } } }
      i = i + 1
    }
    return r
  }
  while i < rt::vec_len(decls) {
    d := deref(decl_at(Decl, rt::vec_get(decls, i)))
    if d.is_fn { if d.name_len != 0 {
      if str_at((src + d.name_start), d.name_len) == str_at((src + cs), cl) { r = i + 1 } } }
    i = i + 1
  }
  r
}
## CALL-SITE RENAME+APPEND — the SURGICAL counterpart of `d_expr_rw_calls` for the MULTI-call-site
## clone form: rewrite ONLY the ONE call `H(…, f, …)` whose callee is `[hs,hl)` AND that carries the
## closure `f` (`Var([fs,fl))`) as an argument → `<clone>(…, f, …, <caps>)` — renaming the callee to
## the clone's synthesized name span `[ns,nl)` and appending the captures. Other calls to `H` (a
## non-capturing site sharing the SAME generic `H`) are left UNTOUCHED. `nf == 1` (below) guarantees
## exactly one such call, so no ambiguity.
d_expr_rw_hof_site := fn(e : ptr(Expr), hs : usize, hl : usize, fs : usize, fl : usize, ns : usize, nl : usize, caps : ptr(rt::Vec), na : ptr(mut rt::Arena), src : ptr(u8)) {
  match deref(e) {
    Expr::Bin(op, l, r) => { d_expr_rw_hof_site(l, hs, hl, fs, fl, ns, nl, caps, na, src); d_expr_rw_hof_site(r, hs, hl, fs, fl, ns, nl, caps, na, src) }
    Expr::Unchecked(inner) => { d_expr_rw_hof_site(inner, hs, hl, fs, fl, ns, nl, caps, na, src) }
    Expr::AddrOf(inner) => { d_expr_rw_hof_site(inner, hs, hl, fs, fl, ns, nl, caps, na, src) }
    Expr::Deref(inner) => { d_expr_rw_hof_site(inner, hs, hl, fs, fl, ns, nl, caps, na, src) }
    Expr::Try(inner) => { d_expr_rw_hof_site(inner, hs, hl, fs, fl, ns, nl, caps, na, src) }
    Expr::Field(b, ffs, ffl) => { d_expr_rw_hof_site(b, hs, hl, fs, fl, ns, nl, caps, na, src) }
    Expr::Index(b, ix) => { d_expr_rw_hof_site(b, hs, hl, fs, fl, ns, nl, caps, na, src); d_expr_rw_hof_site(ix, hs, hl, fs, fl, ns, nl, caps, na, src) }
    Expr::If(c, th, el) => { d_expr_rw_hof_site(c, hs, hl, fs, fl, ns, nl, caps, na, src); d_expr_rw_hof_site(th, hs, hl, fs, fl, ns, nl, caps, na, src); d_expr_rw_hof_site(el, hs, hl, fs, fl, ns, nl, caps, na, src) }
    Expr::Call(cs, cl, nargs, ah) => {
      mut g : Option(ptr(mut Arg)) = ah
      loop {
        match g {
          Some(gq) => {
            ga := deref(arg_p(gq))
            d_expr_rw_hof_site(ga.e, hs, hl, fs, fl, ns, nl, caps, na, src)
            g = ga.next
          }
          None => { break }
        }
      }
      if str_at((src + cs), cl) == str_at((src + hs), hl) {
        mut hasf := false
        mut g2 : Option(ptr(mut Arg)) = ah
        loop { match g2 { Some(g2q) => { ga := deref(arg_p(g2q)); if d_is_var_named(ga.e, fs, fl, src) == 1 { hasf = true }; g2 = deref(arg_p(g2q)).next }; None => { break } } }
        if hasf {
          ncaps := rt::vec_len(deref(caps))
          mut chain_head : Option(ptr(mut Arg)) = Option.None
          mut chain_tail : Option(ptr(mut Arg)) = Option.None
          mut k : usize = 0
          while k < ncaps {
            pk := rt::vec_get(deref(caps), k)
            vptr := parser::newnode(na, Expr.Var(pk / 1024, pk % 1024))
            argh := parser::gnode(na, Arg(e = vptr, next = Option.None))
            match chain_tail { Some(ct0) => { parser::set_arg_next(na, ct0, Option.Some(argh)) }; None => { chain_head = Option.Some(argh) } }
            chain_tail = Option.Some(argh)
            k = k + 1
          }
          match ah {
            None => {
              nc := Expr.Call(ns, nl, nargs + ncaps, chain_head)
              deref(unchecked bitcast(ptr(mut Expr), e)) = nc
            }
            Some(ahq) => {
              d_args_append(na, ahq, chain_head)
              nc := Expr.Call(ns, nl, nargs + ncaps, ah)
              deref(unchecked bitcast(ptr(mut Expr), e)) = nc
            }
          }
        }
      }
    }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Match | Expr::StructLit | Expr::EnumLit
      | Expr::StrLit | Expr::ArrayLit | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Lambda
      | Expr::FnRef | Expr::Bitcast | Expr::Loop => {}
  }
}
## Append the arg chain `chain` after the last node of the non-empty arg list that starts at `ah`.
d_args_append := fn(na : ptr(mut rt::Arena), ah : ptr(mut Arg), chain : Option(ptr(mut Arg))) {
  mut cur := ah
  loop {
    cn := deref(arg_p(cur))
    match cn.next { Some(nq) => { cur = nq }; None => { break } }
  }
  parser::set_arg_next(na, cur, chain)
}
d_stmts_rw_hof_site := fn(head : Option(ptr(mut Stmt)), hs : usize, hl : usize, fs : usize, fl : usize, ns : usize, nl : usize, caps : ptr(rt::Vec), na : ptr(mut rt::Arena), src : ptr(u8)) {
  mut st : Option(ptr(mut Stmt)) = head
  loop {
    match st {
      Some(stq) => {
        x := deref(stmt_p(Stmt, stq))
        match x {
          Stmt::Assign(vns, vnl, v, nx) => { d_expr_rw_hof_site(v, hs, hl, fs, fl, ns, nl, caps, na, src) }
          Stmt::Return(rv, nx) => { if unchecked bitcast(usize, rv) != 0 { d_expr_rw_hof_site(rv, hs, hl, fs, fl, ns, nl, caps, na, src) } }
          Stmt::ExprStmt(e, nx) => { d_expr_rw_hof_site(e, hs, hl, fs, fl, ns, nl, caps, na, src) }
          Stmt::If(c, th, el, nx) => { d_expr_rw_hof_site(c, hs, hl, fs, fl, ns, nl, caps, na, src); d_stmts_rw_hof_site(th, hs, hl, fs, fl, ns, nl, caps, na, src); d_stmts_rw_hof_site(el, hs, hl, fs, fl, ns, nl, caps, na, src) }
          Stmt::While(c, b, nx) => { d_expr_rw_hof_site(c, hs, hl, fs, fl, ns, nl, caps, na, src); d_stmts_rw_hof_site(b, hs, hl, fs, fl, ns, nl, caps, na, src) }
          Stmt::For(fns, fnl, lo, hi, b, nx) => { if unchecked bitcast(usize, lo) != 0 { d_expr_rw_hof_site(lo, hs, hl, fs, fl, ns, nl, caps, na, src) }; if unchecked bitcast(usize, hi) != 0 { d_expr_rw_hof_site(hi, hs, hl, fs, fl, ns, nl, caps, na, src) }; d_stmts_rw_hof_site(b, hs, hl, fs, fl, ns, nl, caps, na, src) }
          Stmt::Loop(b, nx) => { d_stmts_rw_hof_site(b, hs, hl, fs, fl, ns, nl, caps, na, src) }
          Stmt::Unchecked(b, nx) => { d_stmts_rw_hof_site(b, hs, hl, fs, fl, ns, nl, caps, na, src) }
          Stmt::AllocWith(ae, b, nx) => { d_stmts_rw_hof_site(b, hs, hl, fs, fl, ns, nl, caps, na, src) }
          Stmt::DerefAssign(p, v, nx) => { d_expr_rw_hof_site(p, hs, hl, fs, fl, ns, nl, caps, na, src); d_expr_rw_hof_site(v, hs, hl, fs, fl, ns, nl, caps, na, src) }
          Stmt::IndexAssign(b, ix, v, nx) => { d_expr_rw_hof_site(b, hs, hl, fs, fl, ns, nl, caps, na, src); d_expr_rw_hof_site(ix, hs, hl, fs, fl, ns, nl, caps, na, src); d_expr_rw_hof_site(v, hs, hl, fs, fl, ns, nl, caps, na, src) }
          Stmt::FieldAssign(bns, bnl, ffs, ffl, fv, nx) => { d_expr_rw_hof_site(fv, hs, hl, fs, fl, ns, nl, caps, na, src) }
          Stmt::FieldPathAssign(pl, fpv, nx) => { d_expr_rw_hof_site(fpv, hs, hl, fs, fl, ns, nl, caps, na, src) }
          Stmt::IndexFieldAssign(b, ix, ffs, ffl, v, nx) => { d_expr_rw_hof_site(v, hs, hl, fs, fl, ns, nl, caps, na, src) }
          Stmt::Match(sc, ah, nx) => { d_expr_rw_hof_site(sc, hs, hl, fs, fl, ns, nl, caps, na, src) }
          Stmt::Break | Stmt::Continue | Stmt::CompIf | Stmt::CompFor | Stmt::CompMatch
            | Stmt::CompForRange => {}
        }
        st = stmt_next(stq)
      }
      None => { break }
    }
  }
}
## Attempt §6.2 HOF specialization for a capturing closure `[fs,fl)` (fnpos = its `fn` src offset =
## lifted-fn label id; captures in `caps`) that escapes as an argument to a call recorded by the scan
## (`nf` HOF-arg uses, `nt` total value-uses, callee span `hs`/`hl`, arg position `ap`). `body` = the
## DEFINING fn's body (for capture-type resolution). Returns true on success (a fresh specialized CLONE
## is appended + the ONE capturing call site rewritten); false leaves everything untouched (caller
## rejects fail-loud).
##
## PER-CLOSURE CLONE (generalizes the earlier in-place single-call-site form): rather than mutate `H`
## in place — which would break OTHER call sites of the same `H` (a non-capturing site, or a different
## closure) — deep-clone `H`'s params + body + trailing value into fresh nodes, specialize the CLONE
## (append f's captures as trailing params, thread `g(cargs) -> g(cargs,<caps>)`), append the clone as
## a NEW decl `__hoflam<fnpos>`, and rename ONLY the capturing call site to it. The original `H` stays
## intact for its other sites, so MULTI-call-site + a generic loop HOF (map/fold shape) now work. A
## GENERIC clone keeps `is_generic` + its leading `T : type` params, so the lowerer still MONOMORPHIZES
## it over the concrete type-args (the appended captures are ordinary trailing VALUE params after the
## value params; the type-args stay positional at the widened call site, arities aligned).
d_hof_specialize := fn(nf : usize, nt : usize, hs : usize, hl : usize, ap : usize, fs : usize, fl : usize, fnpos : usize, body : Option(ptr(mut Stmt)), fn_val : ptr(Expr), caps : ptr(rt::Vec), in out decls : rt::Vec, na : ptr(mut rt::Arena), eph : Option(ptr(mut Param)), src : ptr(u8)) -> bool {
  mut ok := true
  if nf != 1 { ok = false }        ## exactly one HOF call carries f
  if nt != 1 { ok = false }        ## f is used ONLY as that one argument
  mut di1 := 0
  if ok { di1 = d_find_fn_decl(hs, hl, decls, src) }
  if di1 == 0 { ok = false }
  mut gs := 0
  mut gl := 0
  if ok {
    gsp := d_param_name_at(decls, di1 - 1, ap, na)
    gs = gsp.s
    gl = gsp.n
  }
  if gl == 0 { ok = false }
  if ok {
    hd := deref(decl_at(Decl, rt::vec_get(decls, di1 - 1)))
    ncaps := rt::vec_len(deref(caps))
    ## deep-clone H's params + body + trailing value into FRESH nodes (the shared H decl is untouched).
    mut cok := true
    cph := parser::clone_params(na, hd.params_head, ptr(cok))
    cbody := parser::clone_stmts(na, hd.body_stmts, ptr(cok))
    mut cval := unchecked bitcast(ptr(Expr), 0)
    if unchecked bitcast(usize, hd.value) != 0 { cval = parser::clone_expr(na, hd.value, ptr(cok)) }
    if cok == false { ok = false }
    if ok {
      ## 0) RENUMBER the clone body's string-literal labels by a large per-clone base (unique, far
      ## above any real label) — the deep clone copied each `StrLit`'s label VERBATIM, so without this
      ## the original H and the clone would both emit `.Lstr<ix>` → a duplicate-symbol assembler error
      ## (hit by `alloc::vec::map`'s `.expect("Vec::map: out of memory")`). base = (fnpos+1)*1000000 is
      ## unique per closure (`fnpos` = the closure's source offset) and dwarfs any real label index.
      slbase := (fnpos + 1) * 1000000
      parser::renum_str_stmts(na, cbody, slbase)
      if unchecked bitcast(usize, cval) != 0 { parser::renum_str_expr(na, cval, slbase) }
      ## 1) append f's captures as trailing params of the CLONE; `g` keeps its slot.
      newph := d_append_cap_params(cph, caps, decls, na, body, eph, src)
      ## 2) thread the caps into every `g(cargs)` call inside the CLONE body/value → `g(cargs, <caps>)`.
      d_stmts_rw_calls(cbody, gs, gl, caps, na, src)
      if unchecked bitcast(usize, cval) != 0 { d_expr_rw_calls(cval, gs, gl, caps, na, src) }
      ## 3) a unique clone name shared by the new decl AND the rewritten call site.
      mut clen := 0
      cns := parser::synth_hof_name(na, unchecked bitcast(usize, src), fnpos, ptr(clen))
      nd := Decl(name_start = cns, name_len = clen, value = cval, is_fn = true, kind = hd.kind, arity = hd.arity + ncaps, is_generic = hd.is_generic, params_head = newph, body_stmts = cbody, fields_head = hd.fields_head, ret_ts = hd.ret_ts, ret_tl = hd.ret_tl, mod_start = hd.mod_start, mod_len = hd.mod_len, when_cond = hd.when_cond, alias_ts = hd.alias_ts, alias_tl = hd.alias_tl)
      s := rt::bump(deref(na), size(Decl))
      deref(unchecked bitcast(ptr(mut Decl), s)) = nd
      rt::vec_push(decls, s)
      ## 4) rewrite ONLY the capturing call site `H(…, f, …)` → `__hoflam<fnpos>(…, f, …, <caps>)`.
      d_stmts_rw_hof_site(body, hs, hl, fs, fl, cns, clen, caps, na, src)
      if unchecked bitcast(usize, fn_val) != 0 { d_expr_rw_hof_site(fn_val, hs, hl, fs, fl, cns, clen, caps, na, src) }
    }
  }
  ok
}
## Set param `h`'s `.next` to `nx` — reconstruct with `nx` threaded as a fn PARAMETER (mirrors parser's
## `set_stmt_next`). CRUCIAL: a Param ctor whose `next` field is set from a driver LOCAL/`mut` var
## mis-lowers under the seed (gdb showed the stored `.next` word left as arena garbage, never 0);
## threading the value through a fn parameter copies it correctly, exactly as `set_stmt_next` does.
## Delegates to `parser::set_param_next` — the store is done in the PARSER module (it mis-lowers in the
## driver module: a cross-module codegen quirk that writes a pointer instead of copying the struct).
d_set_param_next := fn(na : ptr(mut rt::Arena), h : ptr(mut Param), nx : Option(ptr(mut Param))) {
  parser::set_param_next(na, h, nx)
}
## Append the captured vars as trailing PARAMS (untyped word) to the lambda's param chain. Each cap
## Param is CREATED with `next = 0` (a LITERAL — the working form), then linked by `d_set_param_next`
## (the next handle threaded as a PARAMETER) — so no ctor ever sets `.next` from a local var.
d_append_cap_params := fn(ph : Option(ptr(mut Param)), caps : ptr(rt::Vec), decls : rt::Vec, na : ptr(mut rt::Arena), body : Option(ptr(mut Stmt)), eph : Option(ptr(mut Param)), src : ptr(u8)) -> Option(ptr(mut Param)) {
  ncaps := rt::vec_len(deref(caps))
  if ncaps == 0 { return ph }
  mut head := ph
  mut tail : Option(ptr(mut Param)) = Option.None
  mut tcur := ph
  loop {
    match tcur {
      Some(tcq) => { tail = tcur; tcur = deref(param_p(tcq)).next }
      None => { break }
    }
  }
  ## `pmode` is a `u8`; construct it from a u8-typed zero (NOT the int literal `0`), matching the parser's
  ## `mut p_pmode : u8 = 0` — an int literal in the u8 field gave the stored Param a byte layout a
  ## WHOLE-STRUCT read (`d_lam_arity`) mis-decoded.
  mut pm8 : u8 = 0
  mut k : usize = 0
  while k < ncaps {
    pk := rt::vec_get(deref(caps), k)
    ## TYPE the capture param: a scalar capture stays untyped (ts/tl = 0 → word slot); a struct/enum
    ## capture bound by `cap := StructLit/EnumLit` resolves to that type span, so the lifted fn binds it
    ## as a by-reference aggregate param and `cap.field` resolves (the injected by-ref arg passes the local).
    mut ct := d_local_type_span(body, pk / 1024, pk % 1024, decls, na, src)
    ## Fall back to the ENCLOSING PARAM's declared aggregate type (a captured `s : Rec` param is not a
    ## body `:=` binding, so the body scan returns 0/0 → an untyped word → silent miscompile; see
    ## d_param_type_span). A resolved aggregate type gives the capture a TYPED by-ref param.
    if ct.n == 0 { ct = d_param_type_span(eph, pk / 1024, pk % 1024, decls, src) }
    nph := d_mk_param(na, Param(ns = pk / 1024, nl = pk % 1024, next = Option.None, ts = ct.s, tl = ct.n, pmode = pm8, pps = 0, ppl = 0))
    match tail { Some(tq) => { d_set_param_next(na, tq, Option.Some(nph)) }; None => { head = Option.Some(nph) } }
    tail = Option.Some(nph)
    k = k + 1
  }
  head
}
d_single_return := fn(bh : Option(ptr(mut Stmt)), na : ptr(mut rt::Arena)) -> ptr(Expr) {
  mut r := unchecked bitcast(ptr(Expr), 0)
  match bh {
    Some(bq) => {
      st := deref(stmt_p(Stmt, bq))
      match st {
        Stmt::Return(rv, nx) => { if not stmt_any(nx) { r = rv } }
        Stmt::Assign | Stmt::While | Stmt::FieldAssign | Stmt::If | Stmt::Match | Stmt::For
          | Stmt::DerefAssign | Stmt::IndexAssign | Stmt::IndexFieldAssign | Stmt::FieldPathAssign
          | Stmt::Loop | Stmt::Break | Stmt::Continue | Stmt::ExprStmt | Stmt::CompIf | Stmt::CompFor
          | Stmt::CompMatch | Stmt::CompForRange | Stmt::Unchecked | Stmt::AllocWith => {}
      }
    }
    None => {}
  }
  r
}
## FN-11: is expr `e` an `AddrOf(Var([fs,fl)))` — i.e. `ptr(mut store)` for the store name? (A single
## match kept standalone — the child `Var` is read by a helper, not a nested deref-match.)
d_addr_is_var := fn(e : ptr(Expr), fs : usize, fl : usize, src : ptr(u8)) -> usize {
  mut r : usize = 0
  match deref(e) {
    Expr::AddrOf(inner) => { r = d_is_var_named(inner, fs, fl, src) }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call
      | Expr::StructLit | Expr::Field | Expr::EnumLit | Expr::Deref | Expr::StrLit | Expr::ArrayLit
      | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked
      | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => {}
  }
  r
}
## FN-11: does expr `e` contain a `dyn_over(ptr(mut store))` for the store name `[fs,fl)`? Sets `res`.
d_uses_dyn_over_expr := fn(e : ptr(Expr), fs : usize, fl : usize, na : ptr(mut rt::Arena), src : ptr(u8), res : ptr(mut usize)) {
  match deref(e) {
    Expr::Bin(op, l, r) => { d_uses_dyn_over_expr(l, fs, fl, na, src, res); d_uses_dyn_over_expr(r, fs, fl, na, src, res) }
    Expr::Unchecked(inner) => { d_uses_dyn_over_expr(inner, fs, fl, na, src, res) }
    Expr::AddrOf(inner) => { d_uses_dyn_over_expr(inner, fs, fl, na, src, res) }
    Expr::Deref(inner) => { d_uses_dyn_over_expr(inner, fs, fl, na, src, res) }
    Expr::Try(inner) => { d_uses_dyn_over_expr(inner, fs, fl, na, src, res) }
    Expr::Field(b, ffs, ffl) => { d_uses_dyn_over_expr(b, fs, fl, na, src, res) }
    Expr::Index(b, ix) => { d_uses_dyn_over_expr(b, fs, fl, na, src, res); d_uses_dyn_over_expr(ix, fs, fl, na, src, res) }
    Expr::If(c, th, el) => { d_uses_dyn_over_expr(c, fs, fl, na, src, res); d_uses_dyn_over_expr(th, fs, fl, na, src, res); d_uses_dyn_over_expr(el, fs, fl, na, src, res) }
    Expr::Call(cs, cl, nargs, ah) => {
      match ah {
        Some(ahq) => { if str_at((src + cs), cl) == "dyn_over" and d_addr_is_var(deref(arg_p(ahq)).e, fs, fl, src) == 1 { deref(res) = 1 } }
        None => {}
      }
      mut g : Option(ptr(mut Arg)) = ah
      loop { match g { Some(gq) => { ga := deref(arg_p(gq)); d_uses_dyn_over_expr(ga.e, fs, fl, na, src, res); g = ga.next }; None => { break } } }
    }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Match | Expr::StructLit | Expr::EnumLit
      | Expr::StrLit | Expr::ArrayLit | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Lambda
      | Expr::FnRef | Expr::Bitcast | Expr::Loop => {}
  }
}
d_uses_dyn_over_stmts := fn(head : Option(ptr(mut Stmt)), fs : usize, fl : usize, na : ptr(mut rt::Arena), src : ptr(u8), res : ptr(mut usize)) {
  mut st : Option(ptr(mut Stmt)) = head
  loop {
    match st {
      Some(stq) => {
        x := deref(stmt_p(Stmt, stq))
        match x {
          Stmt::Assign(ns, nl, v, nx) => { d_uses_dyn_over_expr(v, fs, fl, na, src, res) }
          Stmt::Return(rv, nx) => { if unchecked bitcast(usize, rv) != 0 { d_uses_dyn_over_expr(rv, fs, fl, na, src, res) } }
          Stmt::ExprStmt(e, nx) => { d_uses_dyn_over_expr(e, fs, fl, na, src, res) }
          Stmt::If(c, th, el, nx) => { d_uses_dyn_over_expr(c, fs, fl, na, src, res); d_uses_dyn_over_stmts(th, fs, fl, na, src, res); d_uses_dyn_over_stmts(el, fs, fl, na, src, res) }
          Stmt::While(c, b, nx) => { d_uses_dyn_over_expr(c, fs, fl, na, src, res); d_uses_dyn_over_stmts(b, fs, fl, na, src, res) }
          Stmt::Loop(b, nx) => { d_uses_dyn_over_stmts(b, fs, fl, na, src, res) }
          Stmt::Unchecked(b, nx) => { d_uses_dyn_over_stmts(b, fs, fl, na, src, res) }
          Stmt::AllocWith(ae, b, nx) => { d_uses_dyn_over_stmts(b, fs, fl, na, src, res) }
          Stmt::FieldAssign | Stmt::Match | Stmt::For | Stmt::DerefAssign | Stmt::IndexAssign
            | Stmt::IndexFieldAssign | Stmt::FieldPathAssign | Stmt::Break | Stmt::Continue | Stmt::CompIf
            | Stmt::CompFor | Stmt::CompMatch | Stmt::CompForRange => {}
        }
        st = stmt_next(stq)
      }
      None => { break }
    }
  }
}
d_try_capture := fn(fs : usize, fl : usize, v : ptr(Expr), body : Option(ptr(mut Stmt)), fn_val : ptr(Expr), in out decls : rt::Vec, na : ptr(mut rt::Arena), eph : Option(ptr(mut Param)), src : ptr(u8)) {
  match deref(v) {
    Expr::Lambda(fnpos, lph, rts, rtl, bh, lval) => {
      ## Collect the lambda body's inner LOCALS (so they aren't mistaken for captures), then its FREE
      ## VARS over ALL its statements + the trailing value. `unhandled` is set for a body construct not
      ## fully analyzed here (a `match` arm's binds); if so we DECLINE capture handling (the lambda
      ## lifts normally → sema rejects it if it truly captures — sound, just not-yet-supported).
      mut caps := rt::vec_cap(deref(na), 32)
      mut locals := rt::vec_cap(deref(na), 32)
      mut unhandled := false
      mut hardreject := false
      d_cap_locals(bh, na, ptr(locals), ptr(unhandled))
      d_cap_free_stmts(bh, lph, na, decls, src, ptr(locals), ptr(caps), body, eph, ptr(hardreject))
      d_cap_free(lval, lph, na, decls, src, ptr(locals), ptr(caps), body, eph, ptr(hardreject))
      ## `hardreject` = a NON-SCALAR capture (field/index-accessed) whose type could NOT be resolved from
      ## its enclosing binding — it would get an untyped-word param + a field access → silent miscompile.
      ## Reject fail-loud. (A non-scalar capture whose type DID resolve is given a typed by-ref param and
      ## works — see d_append_cap_params.)
      if hardreject {
        if rt::vec_len(caps) > 0 { panic("selfhost: FN-6 — capturing a non-scalar local whose type is not a directly-bound struct/enum literal is unsupported") }
      }
      ## A comptime-for / comptime-match body (`unhandled`) that CAPTURES is not injected (captures are
      ## only added at direct calls, and a comptime-for body is unrolled) → reject fail-loud rather than
      ## lift with an un-injected capture (a silent miscompile — sema does not catch the unbound var).
      if unhandled {
        if rt::vec_len(caps) > 0 { panic("selfhost: FN-6 — a capturing lambda with a comptime-for/comptime-match body is unsupported") }
      }
      if unhandled == false {
        if rt::vec_len(caps) > 0 {
          mut found := false
          d_stmts_use_var(body, fs, fl, na, src, ptr(found))
          d_expr_uses_var(fn_val, fs, fl, na, src, ptr(found))
          ## FN-11: if the closure's escaping value-use is `dyn_over(ptr(mut store))`, it is a type-erased
          ## `dyn` closure over EXPLICIT storage (not a HOF/escape to reject). Append the captures as
          ## trailing params (so the lifted body resolves them) — the lowerer builds the {code, env} fat
          ## pair + adapter — and SKIP the escape reject. `dyn_over` never appears in src/lib → dormant.
          mut dynuse := 0
          d_uses_dyn_over_stmts(body, fs, fl, na, src, ptr(dynuse))
          if unchecked bitcast(usize, fn_val) != 0 { d_uses_dyn_over_expr(fn_val, fs, fl, na, src, ptr(dynuse)) }
          if found and dynuse == 0 {
            ## The closure escapes as a VALUE. §6.2: if it flows into a specializable HOF call, MONOMORPHIZE
            ## that HOF over this concrete closure (append + thread the captures) instead of rejecting; only
            ## a shape outside the first increment falls through to the fail-loud reject.
            mut hnt := 0
            mut hnf := 0
            mut hhs := 0
            mut hhl := 0
            mut hap := 0
            d_scan_hof_stmts(body, fs, fl, na, src, ptr(hnt), ptr(hnf), ptr(hhs), ptr(hhl), ptr(hap))
            if unchecked bitcast(usize, fn_val) != 0 { d_scan_hof_expr(fn_val, fs, fl, na, src, ptr(hnt), ptr(hnf), ptr(hhs), ptr(hhl), ptr(hap)) }
            if d_hof_specialize(hnf, hnt, hhs, hhl, hap, fs, fl, fnpos, body, fn_val, ptr(caps), decls, na, eph, src) == false { panic("selfhost: FN-6 — a capturing lambda used as a VALUE (escaping its defining scope) is unsupported; call it directly") }
          }
          newph := d_append_cap_params(lph, ptr(caps), decls, na, body, eph, src)
          if not param_same(newph, lph) {
            nlam := Expr.Lambda(fnpos, newph, rts, rtl, bh, lval)
            deref(unchecked bitcast(ptr(mut Expr), v)) = nlam
          }
          d_stmts_rw_calls(body, fs, fl, ptr(caps), na, src)
          d_expr_rw_calls(fn_val, fs, fl, ptr(caps), na, src)
        }
      }
    }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call
      | Expr::StructLit | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit
      | Expr::ArrayLit | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField
      | Expr::Unchecked | Expr::FnRef | Expr::Bitcast | Expr::Loop => {}
  }
}
## ---- FN-6 escaping closures via FORWARDING-HOF inlining (a slice of `dyn`, no fat-value ABI) ----
## A capturing closure passed to a pure forwarding HOF `app(f, args)` (app = `fn(g, x0, …){ return
## g(x0, …) }`) is inlined at LIFT to a DIRECT call `f(args)` — f no longer escapes, so the existing
## capture pass injects its captures. General HOFs (loops / multiple calls) still need env/dyn (rejected).
CallInfo := struct { is_call : bool, cs : usize, cl : usize, nargs : usize, ah : Option(ptr(mut Arg)) }
## Call fields of `e` (extracted via a STANDALONE match — NOT an inline match inside d_fwd_hof_arity,
## which failed to fire on a top-level-fn body's returned Call).
expr_call_info := fn(e : ptr(Expr)) -> CallInfo {
  match deref(e) {
    Expr::Call(cs, cl, nargs, ah) => { CallInfo(is_call = true, cs = cs, cl = cl, nargs = nargs, ah = ah) }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::StructLit
      | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit
      | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked
      | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => { CallInfo(is_call = false, cs = 0, cl = 0, nargs = 0, ah = Option.None) }
  }
}
pub d_var_span := fn(e : ptr(Expr)) -> CSpan {
  match deref(e) {
    Expr::Var(s, n) => { CSpan(s = s, n = n) }
    Expr::Num | Expr::BoolLit | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit
      | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit
      | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked
      | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => { CSpan(s = 0, n = 0) }
  }
}
pm_next := fn(p : ptr(mut Param), na : ptr(mut rt::Arena)) -> Option(ptr(mut Param)) { deref(param_p(p)).next }
## Arity of a forwarding HOF `d` (body a single `return <param0>(<param1>, …)` — callee IS param0, args
## ARE the rest of the params in order), else -1.
d_fwd_hof_arity := fn(d : Decl, na : ptr(mut rt::Arena), src : ptr(u8)) -> i64 {
  mut r : i64 = 0 - 1
  if d.is_fn {
    match d.params_head {
    Some(p0q) => {
      re := d_single_return(d.body_stmts, na)
      if unchecked bitcast(usize, re) != 0 {
        ci := expr_call_info(re)
        if ci.is_call {
          p0 := deref(param_p(p0q))
          mut ok := true
          if str_at((src + p0.ns), p0.nl) != str_at((src + ci.cs), ci.cl) { ok = false }
          mut pp := p0.next
          mut g : Option(ptr(mut Arg)) = ci.ah
          loop {
            match pp {
              Some(ppq) => {
                match g {
                  None => { ok = false; break }
                  Some(gq) => {
                    pm := deref(param_p(ppq))
                    ga := deref(arg_p(gq))
                    av := d_var_span(ga.e)
                    if av.n == 0 { ok = false } else { if str_at((src + av.s), av.n) != str_at((src + pm.ns), pm.nl) { ok = false } }
                    g = ga.next
                    pp = pm.next
                  }
                }
              }
              None => { break }
            }
          }
          if arg_any(g) { ok = false }
          if ok { r = i64(d.arity) }
        }
      }
    }
    None => {}
    }
  }
  r
}
d_fwd_call_arity := fn(decls : rt::Vec, cs : usize, cl : usize, na : ptr(mut rt::Arena), src : ptr(u8)) -> i64 {
  mut r : i64 = 0 - 1
  mut i : usize = 0
  while i < rt::vec_len(decls) {
    ## The name's length is read through the pointer first: this runs for every call over every declaration.
    dp := decl_at(Decl, rt::vec_get(decls, i))
    if deref(dp).name_len == cl and cl != 0 {
      d := deref(dp)
      if d.is_fn and str_at((src + d.name_start), cl) == str_at((src + cs), cl) { r = d_fwd_hof_arity(d, na, src) }
    }
    i = i + 1
  }
  r
}
## --- NAMED CALL ARGUMENTS (FN §5.1) -----------------------------------------------------------------
## A call `f(a = e0, b = e1, …)` is parsed as a `StructLit(f, …)` (the parser can't tell a named call
## from a struct literal — same `Name(field = value)` syntax — and DISCARDS the field names, keeping
## only the values by position). When `f` is a VALUE-returning function (not a struct/enum type nor a
## generic `Name := fn(T) -> type` constructor), that literal is really a named call. A driver pass
## recovers the field names by SOURCE-SCAN (the established discipline for parser-erased info), matches
## them to `f`'s parameters, REORDERS the value args into parameter order, and overwrites the node with
## a `Call` (StructLit and Call have the same 4-field shape). A name that binds nothing, or a parameter
## left unbound, is a located refusal (a silent 0-struct miscompile otherwise). No AST growth — names
## live in the source, values in the args.
d_ident_char := fn(c : str) -> bool {
  if c == "" { return false }
  if c == " " { return false }
  if c == "=" { return false }
  if c == "," { return false }
  if c == "(" { return false }
  if c == ")" { return false }
  if c == "\n" { return false }
  if c == "\t" { return false }
  true
}
## Decl index+1 of a VALUE-returning fn named `[cs,cl)` (is_fn, return type not `type`), else 0.
d_value_fn_idx := fn(decls : rt::Vec, cs : usize, cl : usize, na : ptr(mut rt::Arena), src : ptr(u8)) -> usize {
  mut r : usize = 0
  mut i : usize = 0
  while i < rt::vec_len(decls) {
    d := deref(decl_at(Decl, rt::vec_get(decls, i)))
    if d.is_fn {
      if d.name_len != 0 {
        if str_at((src + d.name_start), d.name_len) == str_at((src + cs), cl) {
          if str_at((src + d.ret_ts), d.ret_tl) != "type" { r = i + 1 }
        }
      }
    }
    i = i + 1
  }
  r
}
## The j-th (0-based) field-name span in a `(n0 = v0, n1 = v1, …)` list beginning at/after `pos` (the
## source right after the callee name). {0,0} if absent. Skips balanced parens inside a value.
d_field_name_at := fn(src : ptr(u8), pos : usize, j : usize) -> CSpan {
  mut i := pos
  mut go := true
  while go { c := str_at((src + i), 1); if c == "(" { go = false } else { if c == "" { go = false } else { i = i + 1 } } }
  if str_at((src + i), 1) != "(" { return CSpan(s = 0, n = 0) }
  i = i + 1
  mut depth := 0
  mut ai : usize = 0
  mut atname := true
  mut r := CSpan(s = 0, n = 0)
  mut scanning := true
  while scanning {
    c := str_at((src + i), 1)
    if c == "" { scanning = false }
    else if c == "(" { depth = depth + 1; i = i + 1 }
    else if c == ")" { if depth == 0 { scanning = false } else { depth = depth - 1; i = i + 1 } }
    else if c == "," { if depth == 0 { ai = ai + 1; atname = true }; i = i + 1 }
    else if c == " " { i = i + 1 }
    else {
      if atname {
        mut k := i
        mut rd := true
        while rd { if d_ident_char(str_at((src + k), 1)) { k = k + 1 } else { rd = false } }
        if ai == j { r = CSpan(s = i, n = k - i); scanning = false }
        atname = false
        i = k
      } else { i = i + 1 }
    }
  }
  r
}
## Name span of the p-th (0-based) parameter of the fn at decl index `di`, or {0,0}.
d_param_name_at := fn(decls : rt::Vec, di : usize, p : usize, na : ptr(mut rt::Arena)) -> CSpan {
  d := deref(decl_at(Decl, rt::vec_get(decls, di)))
  mut ph := d.params_head
  mut k : usize = 0
  mut r := CSpan(s = 0, n = 0)
  loop {
    match ph {
      Some(phq) => {
        pm := deref(param_p(phq))
        if k == p { r = CSpan(s = pm.ns, n = pm.nl) }
        k = k + 1
        ph = pm.next
      }
      None => { break }
    }
  }
  r
}
## The value expr of the j-th (0-based) arg in the arena-linked Arg list `fhead`, or null.
d_arg_e_at := fn(fhead : Option(ptr(mut Arg)), j : usize, na : ptr(mut rt::Arena)) -> ptr(Expr) {
  mut g : Option(ptr(mut Arg)) = fhead
  mut k : usize = 0
  mut r := unchecked bitcast(ptr(Expr), 0)
  loop {
    match g {
      Some(gq) => {
        ga := deref(arg_p(gq))
        if k == j { r = ga.e }
        k = k + 1
        g = ga.next
      }
      None => { break }
    }
  }
  r
}
d_arg_count := fn(fhead : Option(ptr(mut Arg)), na : ptr(mut rt::Arena)) -> usize {
  mut g : Option(ptr(mut Arg)) = fhead
  mut k : usize = 0
  loop { match g { Some(gq) => { ga := deref(arg_p(gq)); k = k + 1; g = ga.next }; None => { break } } }
  k
}
## #1914 — a LOCATED refusal of a named call, before sema runs: `<a><name><b> [module M, at line N, near
## `<callee>`]`, the shape of the parser's `reject_at`. Module and line come from the published file
## table (`lower_layout::spelling_file_at` / `spelling_module_of` / `spelling_line_at`); without one the
## bracket says so. Six parameters, scalar-returning lookups, no syscall call: the x86 IR selector
## takes this function and its caller `d_rewrite_named_call` (it refuses a call of more than six
## arguments, a call returning an `Option(ModSpan)`, and an `@abi(syscall)` call), so neither goes to
## the legacy emitter (#1993's ceiling).
d_named_call_reject := fn(src : ptr(u8), callee : CSpan, a : str, nm : CSpan, b : str, na : ptr(mut rt::Arena)) {
  cs := callee.s
  cl := callee.n
  mut mb := rt::strbuf(deref(na), 512 + nm.n + cl)
  k1 := rt::push_str(mb, a)
  k2 := rt::push_str(mb, str_at((src + nm.s), nm.n))
  k3 := rt::push_str(mb, b)
  fo : Option(u64) = lower_layout::spelling_file_at(src, cs)
  match fo {
    Some(fk) => {
      ms : lower_layout::ModSpan = lower_layout::spelling_module_of(fk)
      ln := lower_layout::spelling_line_at(src, cs)
      k4 := rt::push_str(mb, " [module ")
      k5 := rt::push_str(mb, str_at((src + ms.s), ms.l))
      k6 := rt::push_str(mb, ", at line ")
      k7 := rt::push_int(mb, i64(ln))
      k8 := rt::push_str(mb, ", near `")
    }
    None => { k11 := rt::push_str(mb, " [no source position published, near `") }
  }
  k12 := rt::push_str(mb, str_at((src + cs), cl))
  ## unchecked-ok: the message buffer's base read as an address to view it as a `str`
  mbi := unchecked bitcast(usize, rt::strbuf_base(mb))
  ## unchecked-ok: the same address back as a byte pointer
  mbp := unchecked bitcast(ptr(u8), mbi)
  ## the computed head of the message on fd 2, then `panic` with its literal tail (fd 2, exit 1):
  ## the IR builder takes no `panic` of a computed message, and the x86 IR selector refuses a direct
  ## `rt::sys_exit` syscall call, so this is the one shape that keeps the function on the shared IR
  wm := rt::fd_str(2, str_at(mbp, rt::buf_len(mb)))
  panic("`]")
}
## Rewrite a named-call StructLit `f(b = e1, a = e0)` in place to a positional `Call(f, e0, e1)`:
## match each field name to a parameter and reorder the value args (Functions §5.2).
## #1914 — every parameter the call does not name is bound as §5.3/§5.5 say, so the positional call
## the rewrite builds is COMPLETE: an `in` parameter with a §5.1 default takes its default expression,
## and the allocator parameter (§5.5; the `ptr(mut Arena)` one `d_arena_param_idx` finds) takes the
## ambient `amb` (the tagged pointer `d_amb_arg` reads: step 1 `alloc::with`, step 2 the enclosing
## function's own allocator parameter). With every argument named, the positional arguments reach no
## parameter, so FN-16's two readings are one binding and the allocator is elided. A parameter left
## over with nothing to bind it, a name that matches no parameter, and a name given twice are refused,
## located at the callee.
d_rewrite_named_call := fn(e : ptr(Expr), ss : usize, sl : usize, nf : usize, fhead : Option(ptr(mut Arg)), di : usize, decls : rt::Vec, na : ptr(mut rt::Arena), src : ptr(u8), amb : usize) {
  dd := deref(decl_at(Decl, rt::vec_get(decls, di)))
  arity := dd.arity
  m := d_arg_count(fhead, na)
  callee := CSpan(s = ss, n = sl)
  ## every written name binds exactly one parameter, once
  mut jn : usize = 0
  while jn < m {
    fnj := d_field_name_at(src, ss + sl, jn)
    mut hit := false
    mut q : usize = 0
    while q < arity {
      pq := d_param_name_at(decls, di, q, na)
      if fnj.n != 0 { if str_at((src + fnj.s), fnj.n) == str_at((src + pq.s), pq.n) { hit = true } }
      q += 1
    }
    if not hit { d_named_call_reject(src, callee, "selfhost: the named argument `", fnj, "` matches no parameter of the callee (Functions §5.2)", na) }
    mut jp : usize = 0
    while jp < jn {
      fnp := d_field_name_at(src, ss + sl, jp)
      if str_at((src + fnp.s), fnp.n) == str_at((src + fnj.s), fnj.n) { d_named_call_reject(src, callee, "selfhost: the argument `", fnj, "` is named twice (Functions §5.3)", na) }
      jp += 1
    }
    jn += 1
  }
  el := d_arena_param_idx(decls, di, na, src)
  mut ph := dd.params_head
  ## build the reordered arg list: output position p = the value whose field name == param p's name.
  mut head : Option(ptr(mut Arg)) = Option.None
  mut tail : Option(ptr(mut Arg)) = Option.None
  mut p : usize = 0
  while p < arity {
    pm := deref(param_p(ast::param_at(ph, "d_rewrite_named_call: a parameter past the list's end")))
    ph = pm.next
    pn := d_param_name_at(decls, di, p, na)
    ## find the source-order field j whose name matches param p
    mut j := 0
    mut found := 0 - 1
    while j < i64(m) {
      fn0 := d_field_name_at(src, ss + sl, usize(j))
      if fn0.n != 0 { if str_at((src + fn0.s), fn0.n) == str_at((src + pn.s), pn.n) { found = j } }
      j = j + 1
    }
    mut vo : Option(ptr(Expr)) = Option(ptr(Expr)).None
    if found >= 0 { vo = Option(ptr(Expr)).Some(d_arg_e_at(fhead, usize(found), na)) }
    else if i64(p) == el {
      if amb == 0 { d_named_call_reject(src, callee, "selfhost: the named call leaves the allocator parameter `", pn, "` unbound: no `alloc::with` encloses it and the calling function has no allocator parameter; pass it explicitly (Functions §5.5, step 4)", na) }
      vo = Option(ptr(Expr)).Some(d_amb_arg(amb, na))
    } else if ast::param_has_default(pm, src) {
      ## unchecked-ok: the parser keeps a default's arena-linked `Expr` in `pps` (`lower::fill_call` reads it the same way)
      vo = Option(ptr(Expr)).Some(unchecked bitcast(ptr(Expr), pm.pps))
    } else {
      d_named_call_reject(src, callee, "selfhost: the named call leaves parameter `", pn, "` unbound: it has no default, so it needs an argument (Functions §2.3, §5.1)", na)
    }
    match vo {
      Some(ve) => {
        argh := parser::gnode(na, Arg(e = ve, next = Option.None))
        match tail { Some(tl0) => { parser::set_arg_next(na, tl0, Option.Some(argh)) }; None => { head = Option.Some(argh) } }
        tail = Option.Some(argh)
      }
      None => { panic("d_rewrite_named_call: a parameter neither bound nor refused") }
    }
    p = p + 1
  }
  nc := Expr.Call(ss, sl, arity, head)
  deref(unchecked bitcast(ptr(mut Expr), e)) = nc
}

d_rewrite_fwd_expr := fn(e : ptr(Expr), decls : rt::Vec, na : ptr(mut rt::Arena), src : ptr(u8)) {
  match deref(e) {
    Expr::Bin(op, l, r) => { d_rewrite_fwd_expr(l, decls, na, src); d_rewrite_fwd_expr(r, decls, na, src) }
    Expr::StructLit(ss, sl, nf, fhead) => {
      mut g : Option(ptr(mut Arg)) = fhead
      loop { match g { Some(gq) => { ga := deref(arg_p(gq)); d_rewrite_fwd_expr(ga.e, decls, na, src); g = ga.next }; None => { break } } }
      di := d_value_fn_idx(decls, ss, sl, na, src)
      ## #1914 — a named call `d_elide_alloc_expr` did not reach has no ambient to give an omitted allocator
      if di != 0 { d_rewrite_named_call(e, ss, sl, nf, fhead, di - 1, decls, na, src, 0) }
    }
    Expr::Unchecked(inner) => { d_rewrite_fwd_expr(inner, decls, na, src) }
    Expr::Try(inner) => { d_rewrite_fwd_expr(inner, decls, na, src) }
    Expr::If(c, th, el) => { d_rewrite_fwd_expr(c, decls, na, src); d_rewrite_fwd_expr(th, decls, na, src); d_rewrite_fwd_expr(el, decls, na, src) }
    Expr::Call(cs, cl, nargs, ah) => {
      mut g : Option(ptr(mut Arg)) = ah
      loop { match g { Some(gq) => { ga := deref(arg_p(gq)); d_rewrite_fwd_expr(ga.e, decls, na, src); g = ga.next }; None => { break } } }
      fa := d_fwd_call_arity(decls, cs, cl, na, src)
      if fa == i64(nargs) {
        match ah {
          Some(ahq) => {
            a0 := deref(arg_p(ahq))
            av := d_var_span(a0.e)
            if av.n != 0 {
              nc := Expr.Call(av.s, av.n, nargs - 1, a0.next)
              deref(unchecked bitcast(ptr(mut Expr), e)) = nc
            }
          }
          None => {}
        }
      }
    }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Match | Expr::Field | Expr::EnumLit | Expr::AddrOf
      | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::FloatLit | Expr::Slice
      | Expr::CompField | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => {}
  }
}
d_rewrite_fwd_stmts := fn(head : Option(ptr(mut Stmt)), decls : rt::Vec, na : ptr(mut rt::Arena), src : ptr(u8)) {
  mut st : Option(ptr(mut Stmt)) = head
  loop {
    match st {
      Some(stq) => {
        x := deref(stmt_p(Stmt, stq))
        match x {
          Stmt::Assign(ns, nl, v, nx) => { d_rewrite_fwd_expr(v, decls, na, src) }
          Stmt::Return(rv, nx) => { if unchecked bitcast(usize, rv) != 0 { d_rewrite_fwd_expr(rv, decls, na, src) } }
          Stmt::ExprStmt(e, nx) => { d_rewrite_fwd_expr(e, decls, na, src) }
          Stmt::If(c, th, el, nx) => { d_rewrite_fwd_expr(c, decls, na, src); d_rewrite_fwd_stmts(th, decls, na, src); d_rewrite_fwd_stmts(el, decls, na, src) }
          Stmt::While(c, b, nx) => { d_rewrite_fwd_expr(c, decls, na, src); d_rewrite_fwd_stmts(b, decls, na, src) }
          Stmt::Loop(b, nx) => { d_rewrite_fwd_stmts(b, decls, na, src) }
          Stmt::Unchecked(b, nx) => { d_rewrite_fwd_stmts(b, decls, na, src) }
          Stmt::AllocWith(ae, b, nx) => { d_rewrite_fwd_stmts(b, decls, na, src) }
          Stmt::FieldAssign | Stmt::Match | Stmt::For | Stmt::DerefAssign | Stmt::IndexAssign
            | Stmt::IndexFieldAssign | Stmt::FieldPathAssign | Stmt::Break | Stmt::Continue | Stmt::CompIf
            | Stmt::CompFor | Stmt::CompMatch | Stmt::CompForRange => {}
        }
        st = stmt_next(stq)
      }
      None => { break }
    }
  }
}
## FN-11 escape check (Memory §5.3.1). A `dyn` value is a two-word `{code, env}` fat pair whose `env`
## BORROWS the on-stack `store`; the pair must NOT outlive that store. The only sound use of a `dyn`
## local in this slice is calling it (`d(args)` — the callee is a name span, never an `Expr::Var`), so
## ANY appearance of the dyn local's name as an `Expr::Var` (returned / assigned / passed / stored in an
## aggregate) is an escape-shaped use → FAIL LOUD. Dormant in src/lib (no `dyn`-typed local exists → no
## name is ever flagged), so fixpoint-neutral.
pub d_is_dyn_annotation := fn(src : ptr(u8), s : usize, n : usize) -> bool {
  if n < 4 { return false }
  if str_at((src + s), 3) != "dyn" { return false }
  c := str_at((src + s + 3), 1)
  c == " " or c == "\t" or c == "\n" or c == "\r"
}
## Is name `[s,n)` bound in `head` (or a nested block) with a `dyn …` type annotation? Recurses into
## block-bearing statements so a nested-scope dyn local is still recognized.
d_name_is_dyn_local := fn(head : Option(ptr(mut Stmt)), na : ptr(mut rt::Arena), src : ptr(u8), s : usize, n : usize, res : ptr(mut bool)) {
  mut st : Option(ptr(mut Stmt)) = head
  loop {
    match st {
      Some(stq) => {
        x := deref(stmt_p(Stmt, stq))
        match x {
          Stmt::Assign(ns, nl, v, nx) => {
            if str_at((src + ns), nl) == str_at((src + s), n) {
              lt := local_type_span(src, ns, nl)
              if lt.n != 0 and d_is_dyn_annotation(src, lt.s, lt.n) { deref(res) = true }
            }
          }
          Stmt::If(c, th, el, nx) => { d_name_is_dyn_local(th, na, src, s, n, res); d_name_is_dyn_local(el, na, src, s, n, res) }
          Stmt::While(c, b, nx) => { d_name_is_dyn_local(b, na, src, s, n, res) }
          Stmt::For(fns, fnl, lo, hi, b, nx) => { d_name_is_dyn_local(b, na, src, s, n, res) }
          Stmt::Loop(b, nx) => { d_name_is_dyn_local(b, na, src, s, n, res) }
          Stmt::Unchecked(b, nx) => { d_name_is_dyn_local(b, na, src, s, n, res) }
          Stmt::AllocWith(ae, b, nx) => { d_name_is_dyn_local(b, na, src, s, n, res) }
          Stmt::FieldAssign | Stmt::Return | Stmt::Match | Stmt::DerefAssign | Stmt::IndexAssign
            | Stmt::IndexFieldAssign | Stmt::FieldPathAssign | Stmt::Break | Stmt::Continue | Stmt::ExprStmt
            | Stmt::CompIf | Stmt::CompFor | Stmt::CompMatch | Stmt::CompForRange => {}
        }
        st = stmt_next(stq)
      }
      None => { break }
    }
  }
}
## Does expr `e` reference a `dyn` local (of `body`) as an `Expr::Var` value? A `Call` walks only its
## ARGS — its callee is a name span, so `d(args)` (the sole legal dyn use) does not flag `d`.
d_expr_has_dynvar := fn(e : ptr(Expr), body : Option(ptr(mut Stmt)), na : ptr(mut rt::Arena), src : ptr(u8), res : ptr(mut bool)) {
  match deref(e) {
    Expr::Var(vs, vn) => { d_name_is_dyn_local(body, na, src, vs, vn, res) }
    Expr::Bin(op, l, r) => { d_expr_has_dynvar(l, body, na, src, res); d_expr_has_dynvar(r, body, na, src, res) }
    Expr::Unchecked(inner) => { d_expr_has_dynvar(inner, body, na, src, res) }
    Expr::AddrOf(inner) => { d_expr_has_dynvar(inner, body, na, src, res) }
    Expr::Deref(inner) => { d_expr_has_dynvar(inner, body, na, src, res) }
    Expr::Try(inner) => { d_expr_has_dynvar(inner, body, na, src, res) }
    Expr::Field(b, fs, fl) => { d_expr_has_dynvar(b, body, na, src, res) }
    Expr::Index(b, ix) => { d_expr_has_dynvar(b, body, na, src, res); d_expr_has_dynvar(ix, body, na, src, res) }
    Expr::Slice(b, lo, hi) => { d_expr_has_dynvar(b, body, na, src, res); d_expr_has_dynvar(lo, body, na, src, res); d_expr_has_dynvar(hi, body, na, src, res) }
    Expr::If(c, th, el) => { d_expr_has_dynvar(c, body, na, src, res); d_expr_has_dynvar(th, body, na, src, res); d_expr_has_dynvar(el, body, na, src, res) }
    Expr::Call(cs, cl, nargs, ah) => {
      mut g : Option(ptr(mut Arg)) = ah
      loop { match g { Some(gq) => { ga := deref(arg_p(gq)); d_expr_has_dynvar(ga.e, body, na, src, res); g = ga.next }; None => { break } } }
    }
    Expr::Num | Expr::BoolLit | Expr::Match | Expr::StructLit | Expr::EnumLit | Expr::StrLit
      | Expr::ArrayLit | Expr::FloatLit | Expr::CompField | Expr::Lambda | Expr::FnRef | Expr::Bitcast
      | Expr::Loop => {}
  }
}
## Scan `head`'s statements for an escaping use of a `dyn` local (a `dyn`-named `Expr::Var` in any value
## position). Recurses into nested blocks.
d_stmts_dyn_escape := fn(head : Option(ptr(mut Stmt)), body : Option(ptr(mut Stmt)), na : ptr(mut rt::Arena), src : ptr(u8), res : ptr(mut bool)) {
  mut st : Option(ptr(mut Stmt)) = head
  loop {
    match st {
      Some(stq) => {
        x := deref(stmt_p(Stmt, stq))
        match x {
          Stmt::Assign(ns, nl, v, nx) => { d_expr_has_dynvar(v, body, na, src, res) }
          Stmt::Return(rv, nx) => { if unchecked bitcast(usize, rv) != 0 { d_expr_has_dynvar(rv, body, na, src, res) } }
          Stmt::ExprStmt(e, nx) => { d_expr_has_dynvar(e, body, na, src, res) }
          Stmt::If(c, th, el, nx) => { d_expr_has_dynvar(c, body, na, src, res); d_stmts_dyn_escape(th, body, na, src, res); d_stmts_dyn_escape(el, body, na, src, res) }
          Stmt::While(c, b, nx) => { d_expr_has_dynvar(c, body, na, src, res); d_stmts_dyn_escape(b, body, na, src, res) }
          Stmt::For(fns, fnl, lo, hi, b, nx) => { if unchecked bitcast(usize, lo) != 0 { d_expr_has_dynvar(lo, body, na, src, res) }; if unchecked bitcast(usize, hi) != 0 { d_expr_has_dynvar(hi, body, na, src, res) }; d_stmts_dyn_escape(b, body, na, src, res) }
          Stmt::Loop(b, nx) => { d_stmts_dyn_escape(b, body, na, src, res) }
          Stmt::Unchecked(b, nx) => { d_stmts_dyn_escape(b, body, na, src, res) }
          Stmt::AllocWith(ae, b, nx) => { d_stmts_dyn_escape(b, body, na, src, res) }
          Stmt::DerefAssign(p, v, nx) => { d_expr_has_dynvar(p, body, na, src, res); d_expr_has_dynvar(v, body, na, src, res) }
          Stmt::IndexAssign(b, ix, v, nx) => { d_expr_has_dynvar(b, body, na, src, res); d_expr_has_dynvar(ix, body, na, src, res); d_expr_has_dynvar(v, body, na, src, res) }
          Stmt::FieldAssign(bns, bnl, fns, fnl, fv, nx) => { d_expr_has_dynvar(fv, body, na, src, res) }
          Stmt::FieldPathAssign(pl, fpv, nx) => { d_expr_has_dynvar(fpv, body, na, src, res) }
          Stmt::IndexFieldAssign(b, ix, fs, fl, v, nx) => { d_expr_has_dynvar(v, body, na, src, res) }
          Stmt::Match(sc, ah, nx) => { d_expr_has_dynvar(sc, body, na, src, res) }
          Stmt::Break | Stmt::Continue | Stmt::CompIf | Stmt::CompFor | Stmt::CompMatch
            | Stmt::CompForRange => {}
        }
        st = stmt_next(stq)
      }
      None => { break }
    }
  }
}

d_capture_pass := fn(body : Option(ptr(mut Stmt)), fn_val : ptr(Expr), in out decls : rt::Vec, na : ptr(mut rt::Arena), eph : Option(ptr(mut Param)), src : ptr(u8)) {
  d_rewrite_fwd_stmts(body, decls, na, src)
  d_rewrite_fwd_expr(fn_val, decls, na, src)
  ## FN-11 (Memory §5.3.1): reject a `dyn` local that escapes its defining scope (borrows its env store).
  mut dynesc := false
  d_stmts_dyn_escape(body, body, na, src, ptr(dynesc))
  if unchecked bitcast(usize, fn_val) != 0 { d_expr_has_dynvar(fn_val, body, na, src, ptr(dynesc)) }
  if dynesc { panic("selfhost: FN-11 — a `dyn` closure borrows its env storage (Memory §5.3.1) and must not escape its defining scope; it may only be called (`d(args)`), not returned, assigned, passed, or stored") }
  mut st : Option(ptr(mut Stmt)) = body
  loop {
    match st {
      Some(stq) => {
        x := deref(stmt_p(Stmt, stq))
        match x {
          Stmt::Assign(fs, fl, v, nx) => { d_try_capture(fs, fl, v, body, fn_val, decls, na, eph, src) }
          Stmt::While | Stmt::FieldAssign | Stmt::Return | Stmt::If | Stmt::Match | Stmt::For
            | Stmt::DerefAssign | Stmt::IndexAssign | Stmt::IndexFieldAssign | Stmt::FieldPathAssign
            | Stmt::Loop | Stmt::Break | Stmt::Continue | Stmt::ExprStmt | Stmt::CompIf | Stmt::CompFor
            | Stmt::CompMatch | Stmt::CompForRange | Stmt::Unchecked | Stmt::AllocWith => {}
        }
        st = stmt_next(stq)
      }
      None => { break }
    }
  }
}

## AMBIENT-ALLOCATOR elision (MEM-5). Inside an `alloc::with(A) { … }` scope, a call that omits its
## `ptr(mut Arena)` allocator parameter has `ptr(A)` (an `AddrOf`) spliced in at that parameter's
## position. The ambient `amb` is the scope's allocator `Expr*` (0 = no enclosing scope).

## Last `::`-segment of a (possibly `a::b::c`) name span → its (start,len). Byte access via the
## `str_at((src + s + i), 1) == ":"` idiom (mirrors `name_tail`) — a rebased-handle-safe 1-char view.
d_span_tail := fn(src : ptr(u8), s : usize, n : usize) -> CSpan {
  mut i : usize = 0
  mut last : usize = 0
  while i < n {
    if str_at(((src + s) + i), 1) == ":" { last = i + 1 }
    i = i + 1
  }
  CSpan(s = (s + last), n = n - last)
}

## Index of the `ptr(mut Arena)` parameter in decl `di`, or -1. Total param count via `d_param_count`.
d_arena_param_idx := fn(decls : rt::Vec, di : usize, na : ptr(mut rt::Arena), src : ptr(u8)) -> i64 {
  d := deref(decl_at(Decl, rt::vec_get(decls, di)))
  mut ph := d.params_head
  mut k := 0
  mut r := 0 - 1
  loop {
    match ph {
      Some(phq) => {
        pm := deref(param_p(phq))
        if pm.tl != 0 { if str_at((src + pm.ts), pm.tl) == "ptr" {
          if pm.ppl != 0 { if str_at((src + pm.pps), pm.ppl) == "Arena" { r = i64(k) } } } }
        k = k + 1
        ph = pm.next
      }
      None => { break }
    }
  }
  r
}
d_param_count := fn(decls : rt::Vec, di : usize, na : ptr(mut rt::Arena)) -> usize {
  d := deref(decl_at(Decl, rt::vec_get(decls, di)))
  mut ph := d.params_head
  mut k : usize = 0
  loop { match ph { Some(phq) => { pm := deref(param_p(phq)); k = k + 1; ph = pm.next }; None => { break } } }
  k
}
## di+1 of a fn decl whose name (tail-matched) has a `ptr(mut Arena)` param, else 0.
d_alloc_callee := fn(decls : rt::Vec, cs : usize, cl : usize, na : ptr(mut rt::Arena), src : ptr(u8)) -> usize {
  ct := d_span_tail(src, cs, cl)
  mut r : usize = 0
  mut i : usize = 0
  while i < rt::vec_len(decls) {
    d := deref(decl_at(Decl, rt::vec_get(decls, i)))
    if d.is_fn { if d.name_len != 0 {
      if str_at((src + d.name_start), d.name_len) == str_at((src + ct.s), ct.n) {
        if d_arena_param_idx(decls, i, na, src) >= 0 { r = i + 1 } } } }
    i = i + 1
  }
  r
}
## Splice `ae` as arg index `k` into arena-linked Arg list `ah`; returns the (possibly new) head.
d_insert_arg := fn(ah : Option(ptr(mut Arg)), k : usize, ae : ptr(Expr), na : ptr(mut rt::Arena)) -> Option(ptr(mut Arg)) {
  newarg := parser::gnode(na, Arg(e = ae, next = Option.None))
  if k == 0 { parser::set_arg_next(na, newarg, ah); return Option.Some(newarg) }
  mut g : Option(ptr(mut Arg)) = ah
  mut i : usize = 0
  loop {
    if i >= k - 1 { break }
    match g {
      Some(gq) => { gm := deref(arg_p(gq)); g = gm.next; i = i + 1 }
      None => { break }
    }
  }
  match g {
    Some(gp) => {
      gn := deref(arg_p(gp)).next
      parser::set_arg_next(na, newarg, gn)
      parser::set_arg_next(na, gp, Option.Some(newarg))
    }
    None => { panic("d_insert_arg: the call has fewer arguments than the insertion index") }
  }
  ah
}
## The argument an elided allocator takes from the non-zero ambient `amb`, an arena-linked expression
## pointer. When bit 0 is CLEAR (step 1, `alloc::with`), the ambient is a `mut Arena` local and needs
## `AddrOf` to become `ptr(mut Arena)`. When bit 0 is SET (step 2, the enclosing function's own
## parameter, #1468), the ambient IS the `ptr(mut Arena)` — used directly, no `AddrOf`.
d_amb_arg := fn(amb : usize, na : ptr(mut rt::Arena)) -> ptr(Expr) {
  ## unchecked-ok: amb is an arena-linked Expr pointer carried as usize (the tagged-pointer convention)
  mut addr : ptr(Expr) = unchecked bitcast(ptr(Expr), amb)
  if amb % 2 == 1 {
    ## unchecked-ok: strip the tag bit to recover the arena-linked Expr pointer
    addr = unchecked bitcast(ptr(Expr), amb - 1)
  } else {
    ## unchecked-ok: wrap the arena-linked Expr pointer in a new AddrOf node
    addr = unchecked bitcast(ptr(Expr), parser::newnode(na, Expr.AddrOf(addr)))
  }
  addr
}
## #1913 — the §5.1 default expression of parameter `q` of `d`; the caller has FN-16's word that it has one.
d_param_default_at := fn(d : Decl, q : usize, src : ptr(u8)) -> ptr(Expr) {
  mut ph := d.params_head
  mut i : usize = 0
  while i < q {
    pq := deref(param_p(ast::param_at(ph, "d_param_default_at: a parameter past the list's end")))
    ph = pq.next
    i += 1
  }
  pm := deref(param_p(ast::param_at(ph, "d_param_default_at: a parameter past the list's end")))
  if not ast::param_has_default(pm, src) { panic("d_param_default_at: an elided call skips a parameter without a default") }
  ## unchecked-ok: the parser keeps a default's arena-linked `Expr` in `pps` (`lower::fill_call` reads it the same way)
  unchecked bitcast(ptr(Expr), pm.pps)
}
## What the walk below carries: the ambient allocator `amb` (see `d_amb_arg`; 0 for none) and the function it is
## in: its parameters, its body and its tail. `sure`: the walk is under a form that was not walked before
## #1846. `d_alloc_callee` finds a callee by the last segment of its name alone, and there a call that was
## right would be given an allocator that belongs to a namesake.
DAmbW := struct { amb : usize, sure : bool, ph : Option(ptr(mut Param)), body : Option(ptr(mut Stmt)), tail : ptr(Expr) }
d_amb_new := fn(w : DAmbW) -> DAmbW { DAmbW(amb = w.amb, sure = true, ph = w.ph, body = w.body, tail = w.tail) }

## Whether the function `w` is in binds the name `[s, s+n)` anywhere: a parameter, a local, a loop variable or a
## payload. A call by such a name may mean that binding.
d_amb_binds := fn(w : DAmbW, s : usize, n : usize, src : ptr(u8)) -> bool {
  mut p := w.ph
  loop {
    match p {
      Some(pq) => { pm := deref(param_p(pq)); if streq(src, pm.ns, pm.nl, s, n) { return true }; p = pm.next }
      None => { break }
    }
  }
  d_binds_stmts(w.body, s, n, src) or d_binds_expr(w.tail, s, n, src)
}
d_binds_args := fn(ah : Option(ptr(mut Arg)), s : usize, n : usize, src : ptr(u8)) -> bool {
  mut g : Option(ptr(mut Arg)) = ah
  loop { match g { Some(gq) => { ga := deref(arg_p(gq)); if d_binds_expr(ga.e, s, n, src) { return true }; g = ga.next }; None => { break } } }
  false
}
d_binds_arms := fn(ah : Option(ptr(mut Arm)), s : usize, n : usize, src : ptr(u8)) -> bool {
  mut m : Option(ptr(mut Arm)) = ah
  loop {
    match m {
      Some(mq) => {
        am := deref(arm_p(mq))
        mut bd : Option(ptr(mut Bind)) = am.binds_head
        loop { match bd { Some(bq) => { if streq(src, ast::bnd_ns(bq), ast::bnd_nl(bq), s, n) { return true }; bd = ast::bnd_next(bq) }; None => { break } } }
        if d_binds_stmts(am.body_stmts, s, n, src) or d_binds_expr(am.body, s, n, src) { return true }
        m = am.next
      }
      None => { break }
    }
  }
  false
}
d_binds_expr := fn(e : ptr(Expr), s : usize, n : usize, src : ptr(u8)) -> bool {
  ## null-ok: an arm with a statement body, a bare `return` or `break` and an open range carry a null expression (ast.al)
  if unchecked bitcast(usize, e) == 0 { return false }
  match deref(e) {
    Expr::Bin(_op, l, r) => { d_binds_expr(l, s, n, src) or d_binds_expr(r, s, n, src) }
    Expr::If(c, th, el) => { d_binds_expr(c, s, n, src) or d_binds_expr(th, s, n, src) or d_binds_expr(el, s, n, src) }
    Expr::Match(sc, ah) => { d_binds_expr(sc, s, n, src) or d_binds_arms(ah, s, n, src) }
    Expr::Call(_cs, _cl, _na, ah) => { d_binds_args(ah, s, n, src) }
    Expr::StructLit(_ss, _sl, _nf, fh) => { d_binds_args(fh, s, n, src) }
    Expr::EnumLit(_es, _el, _vs, _vl, _np, ph) => { d_binds_args(ph, s, n, src) }
    Expr::ArrayLit(_nel, eh) => { d_binds_args(eh, s, n, src) }
    Expr::Field(b, _fs, _fl) => { d_binds_expr(b, s, n, src) }
    Expr::Index(b, ix) => { d_binds_expr(b, s, n, src) or d_binds_expr(ix, s, n, src) }
    Expr::Slice(b, lo, hi) => { d_binds_expr(b, s, n, src) or d_binds_expr(lo, s, n, src) or d_binds_expr(hi, s, n, src) }
    Expr::Unchecked(x) => { d_binds_expr(x, s, n, src) }
    Expr::Try(x) => { d_binds_expr(x, s, n, src) }
    Expr::AddrOf(x) => { d_binds_expr(x, s, n, src) }
    Expr::Deref(x) => { d_binds_expr(x, s, n, src) }
    Expr::Bitcast(x, _ts, _tl) => { d_binds_expr(x, s, n, src) }
    Expr::Loop(lb) => { d_binds_stmts(lb, s, n, src) }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::StrLit | Expr::FloatLit | Expr::CompField | Expr::Lambda
      | Expr::FnRef => { false }
  }
}
d_binds_stmts := fn(head : Option(ptr(mut Stmt)), s : usize, n : usize, src : ptr(u8)) -> bool {
  mut st : Option(ptr(mut Stmt)) = head
  loop {
    match st {
      Some(stq) => {
        x := deref(stmt_p(Stmt, stq))
        hit := match x {
          Stmt::Assign(ns, nl, v, _nx) => { streq(src, ns, nl, s, n) or d_binds_expr(v, s, n, src) }
          Stmt::Return(rv, _nx) => { d_binds_expr(rv, s, n, src) }
          Stmt::ExprStmt(e, _nx) => { d_binds_expr(e, s, n, src) }
          Stmt::If(c, th, el, _nx) => { d_binds_expr(c, s, n, src) or d_binds_stmts(th, s, n, src) or d_binds_stmts(el, s, n, src) }
          Stmt::While(c, b, _nx) => { d_binds_expr(c, s, n, src) or d_binds_stmts(b, s, n, src) }
          Stmt::Loop(b, _nx) => { d_binds_stmts(b, s, n, src) }
          Stmt::For(fns, fnl, lo, hi, b, _nx) => { streq(src, fns, fnl, s, n) or d_binds_expr(lo, s, n, src) or d_binds_expr(hi, s, n, src) or d_binds_stmts(b, s, n, src) }
          Stmt::Unchecked(b, _nx) => { d_binds_stmts(b, s, n, src) }
          Stmt::AllocWith(ae, b, _nx) => { d_binds_expr(ae, s, n, src) or d_binds_stmts(b, s, n, src) }
          Stmt::Match(sc, ah, _nx) => { d_binds_expr(sc, s, n, src) or d_binds_arms(ah, s, n, src) }
          Stmt::FieldAssign(_bs, _bl, _fs, _fl, v, _nx) => { d_binds_expr(v, s, n, src) }
          Stmt::DerefAssign(p, v, _nx) => { d_binds_expr(p, s, n, src) or d_binds_expr(v, s, n, src) }
          Stmt::FieldPathAssign(p, v, _nx) => { d_binds_expr(p, s, n, src) or d_binds_expr(v, s, n, src) }
          Stmt::IndexAssign(b, ix, v, _nx) => { d_binds_expr(b, s, n, src) or d_binds_expr(ix, s, n, src) or d_binds_expr(v, s, n, src) }
          Stmt::IndexFieldAssign(b, ix, _fs, _fl, v, _nx) => { d_binds_expr(b, s, n, src) or d_binds_expr(ix, s, n, src) or d_binds_expr(v, s, n, src) }
          Stmt::Break(v, _d, _nx) => { d_binds_expr(v, s, n, src) }
          Stmt::CompIf(_c, th, el, _nx) => { d_binds_stmts(th, s, n, src) or d_binds_stmts(el, s, n, src) }
          Stmt::CompFor(vs, vl, _k, b, _nx) => { streq(src, vs, vl, s, n) or d_binds_stmts(b, s, n, src) }
          Stmt::CompMatch(_sc, ah, _nx) => { d_binds_arms(ah, s, n, src) }
          Stmt::CompForRange(vs, vl, _lo, _hi, b, _nx) => { streq(src, vs, vl, s, n) or d_binds_stmts(b, s, n, src) }
          Stmt::Continue => { false }
        }
        if hit { return true }
        st = stmt_next(stq)
      }
      None => { break }
    }
  }
  false
}

## Whether a call of `d` with `nargs` positional arguments may be complete as written: from every parameter that
## is no type parameter and has no default, up to all of them.
d_takes_as_written := fn(d : Decl, nargs : usize, src : ptr(u8)) -> bool {
  if sema::decl_is_variadic(d, src) or sema::decl_is_slice_variadic(d) { return true }
  mut need : usize = 0
  mut all : usize = 0
  mut p := d.params_head
  loop {
    match p {
      Some(pq) => {
        pm := deref(param_p(pq))
        all += 1
        if str_at((src + pm.ts), pm.tl) != "type" and not ast::param_has_default(pm, src) { need += 1 }
        p = pm.next
      }
      None => { break }
    }
  }
  nargs >= need and nargs <= all
}

## The module whose declaration a call by the name `[cs, cs+cl)` means when that is known before the check: the
## one its path names, or the caller's own when it declares a function of the name; None for a method call and
## for a name found in any other way.
d_callee_module := fn(decls : rt::Vec, cs : usize, cl : usize, src : ptr(u8)) -> Option(lower_layout::ModSpan) {
  none := Option(lower_layout::ModSpan).None
  mut dv := decls
  cp := d_colon_pos(src, cs, cl)
  if cp >= 0 { return lower_layout::head_module_at(ptr(dv), src, cs, usize(cp)) }
  if d_after_dot(cs, src) { return none }
  own := lower_layout::spelling_module_at(src, cs)
  match own {
    Some(m) => { if d_module_has_fn(decls, m, cs, cl, src) { return own } }
    None => {}
  }
  none
}
d_module_has_fn := fn(decls : rt::Vec, m : lower_layout::ModSpan, s : usize, n : usize, src : ptr(u8)) -> bool {
  mut i : usize = 0
  while i < rt::vec_len(decls) {
    d := deref(decl_at(Decl, rt::vec_get(decls, i)))
    if d.is_fn and streq(src, d.name_start, d.name_len, s, n) and streq(src, d.mod_start, d.mod_len, m.s, m.l) { return true }
    i += 1
  }
  false
}

## Whether the name at `cs` is a method's, `x.f`; the end of a range, `a..f(1)`, is not.
d_after_dot := fn(cs : usize, src : ptr(u8)) -> bool {
  cs > 1 and str_at((src + cs - 1), 1) == "." and str_at((src + cs - 2), 1) != "."
}
## Whether some struct has a field of the name `c`: `x.f(3)` may then call the value in it.
d_names_field := fn(decls : rt::Vec, c : CSpan, src : ptr(u8)) -> bool {
  mut i : usize = 0
  while i < rt::vec_len(decls) {
    d := deref(decl_at(Decl, rt::vec_get(decls, i)))
    if d.kind == lower_layout::DECL_KIND_STRUCT {
      mut f := d.fields_head
      loop { match f { Some(fq) => { fd := deref(fld_p(fq)); if streq(src, fd.ns, fd.nl, c.s, c.n) { return true }; f = fd.next }; None => { break } } }
    }
    i += 1
  }
  false
}

## `d_alloc_callee` for a call that must not be given an allocator by mistake (`DAmbW.sure`): the index plus one
## of the function to write one in for, or 0. No local has the name, no declaration it may mean takes the
## call as it is written, and every function that lacks only its allocator takes that in one place.
d_sure_alloc_callee := fn(decls : rt::Vec, cs : usize, cl : usize, nargs : usize, w : DAmbW, na : ptr(mut rt::Arena), src : ptr(u8)) -> usize {
  ct := d_span_tail(src, cs, cl)
  if d_amb_binds(w, ct.s, ct.n, src) { return 0 }
  if d_after_dot(cs, src) and d_names_field(decls, ct, src) { return 0 }
  md := d_callee_module(decls, cs, cl, src)
  mut r : usize = 0
  mut i : usize = 0
  while i < rt::vec_len(decls) {
    d := deref(decl_at(Decl, rt::vec_get(decls, i)))
    if d.name_len != 0 and streq(src, d.name_start, d.name_len, ct.s, ct.n) and d_in_module(d, md, src) {
      if not d.is_fn {
        ## `take := m::take` (the path is in the `ret` span) names a function that is looked at itself
        mut av := d_var_span(d.value)
        if av.n == 0 { av = CSpan(s = d.ret_ts, n = d.ret_tl) }
        if av.n == 0 { return 0 }
        at := d_span_tail(src, av.s, av.n)
        if not streq(src, at.s, at.n, ct.s, ct.n) { return 0 }
      } else if d_arena_param_idx(decls, i, na, src) >= 0 and sema::fn16_splices(d, nargs, src) {
        if r != 0 {
          f := deref(decl_at(Decl, rt::vec_get(decls, r - 1)))
          same := d_arena_param_idx(decls, i, na, src) == d_arena_param_idx(decls, r - 1, na, src) and d.arity == nargs + 1 and f.arity == nargs + 1
          if not same { return 0 }
        }
        r = i + 1
      } else if d_takes_as_written(d, nargs, src) { return 0 }
    }
    i += 1
  }
  r
}
d_in_module := fn(d : Decl, md : Option(lower_layout::ModSpan), src : ptr(u8)) -> bool {
  match md { Some(m) => { streq(src, d.mod_start, d.mod_len, m.s, m.l) }; None => { true } }
}

## Whether a named call of `[ss, ss+sl)` may be given the ambient allocator: outside `DAmbW.sure` always, else
## when no local and only one function has the name.
d_amb_named_ok := fn(w : DAmbW, ss : usize, sl : usize, decls : rt::Vec, src : ptr(u8)) -> bool {
  if not w.sure { return true }
  ct := d_span_tail(src, ss, sl)
  if d_amb_binds(w, ct.s, ct.n, src) { return false }
  mut k : usize = 0
  mut i : usize = 0
  while i < rt::vec_len(decls) {
    d := deref(decl_at(Decl, rt::vec_get(decls, i)))
    if d.name_len != 0 and streq(src, d.name_start, d.name_len, ct.s, ct.n) { k += 1 }
    i += 1
  }
  k == 1
}

## If Call `e` (span cs,cl; nargs; arg head ah) omits its allocator param, splice the ambient at it.
## `w.amb` is an arena-linked expression pointer. When bit 0 is CLEAR (step 1, `alloc::with`), the
## ambient is a `mut Arena` local and needs `AddrOf` to become `ptr(mut Arena)`. When bit 0 is SET
## (step 2, enclosing function's own parameter, #1468), the ambient IS the `ptr(mut Arena)` — inject
## directly, no `AddrOf`.
d_elide_call := fn(e : ptr(Expr), cs : usize, cl : usize, nargs : usize, ah : Option(ptr(mut Arg)), w : DAmbW, decls : rt::Vec, na : ptr(mut rt::Arena), src : ptr(u8)) {
  di1 := if w.sure { d_sure_alloc_callee(decls, cs, cl, nargs, w, na, src) } else { d_alloc_callee(decls, cs, cl, na, src) }
  if di1 != 0 {
    k := d_arena_param_idx(decls, di1 - 1, na, src)
    d := deref(decl_at(Decl, rt::vec_get(decls, di1 - 1)))
    if k >= 0 and sema::fn16_splices(d, nargs, src) {
      ## #1913 — parameters between the written arguments and the allocator all have defaults
      ## (FN-16's elided reading is viable): write them out so the ambient lands at index `k`.
      mut h : Option(ptr(mut Arg)) = ah
      mut n : usize = nargs
      while n < usize(k) {
        h = d_insert_arg(h, n, d_param_default_at(d, n, src), na)
        n += 1
      }
      h = d_insert_arg(h, usize(k), d_amb_arg(w.amb, na), na)
      n += 1
      ## and the defaults after it, so the call sema judges is complete (read again with the allocator
      ## written, a call short of defaults would be FN-16 ambiguous)
      p := d_param_count(decls, di1 - 1, na)
      while n < p {
        h = d_insert_arg(h, n, d_param_default_at(d, n, src), na)
        n += 1
      }
      nc := Expr.Call(cs, cl, n, h)
      deref(unchecked bitcast(ptr(mut Expr), e)) = nc
    }
  }
}
d_elide_alloc_expr := fn(e : ptr(Expr), w : DAmbW, decls : rt::Vec, na : ptr(mut rt::Arena), src : ptr(u8)) {
  match deref(e) {
    Expr::Bin(op, l, r) => { d_elide_alloc_expr(l, w, decls, na, src); d_elide_alloc_expr(r, w, decls, na, src) }
    Expr::Unchecked(inner) => { d_elide_alloc_expr(inner, w, decls, na, src) }
    Expr::Try(inner) => { d_elide_alloc_expr(inner, w, decls, na, src) }
    Expr::AddrOf(inner) => { d_elide_alloc_expr(inner, w, decls, na, src) }
    Expr::If(c, th, el) => { d_elide_alloc_expr(c, w, decls, na, src); d_elide_alloc_expr(th, w, decls, na, src); d_elide_alloc_expr(el, w, decls, na, src) }
    Expr::Call(cs, cl, nargs, ah) => {
      d_elide_alloc_args(ah, w, decls, na, src)
      if w.amb != 0 { d_elide_call(e, cs, cl, nargs, ah, w, decls, na, src) }
    }
    ## #992 — a `match` is lexical scope like any block (Memory §5.2.1): its scrutinee and its arms are
    ## inside the enclosing `alloc::with`, and an `alloc::with` written in an arm is reached through it.
    Expr::Match(sc, ah) => { d_elide_alloc_expr(sc, w, decls, na, src); d_elide_alloc_arms(ah, w, decls, na, src) }
    ## #1914 — a named call (a `StructLit` naming a value function, see `d_rewrite_named_call`) is
    ## rewritten HERE, where the ambient is known, so an allocator it omits takes it.
    Expr::StructLit(ss, sl, nf, fhead) => {
      di := d_value_fn_idx(decls, ss, sl, na, src)
      if di == 0 { d_elide_alloc_args(fhead, d_amb_new(w), decls, na, src) }
      else {
        d_elide_alloc_args(fhead, w, decls, na, src)
        d_rewrite_named_call(e, ss, sl, nf, fhead, di - 1, decls, na, src, if d_amb_named_ok(w, ss, sl, decls, src) { w.amb } else { 0 })
      }
    }
    ## #1846, #1240 — the scope is lexical (Memory §5.2.1): every other form that holds an expression. Here an
    ## allocator is written in only for a callee that is known (`DAmbW.sure`).
    Expr::EnumLit(es, el, vs, vl, np, ph) => { d_elide_alloc_args(ph, d_amb_new(w), decls, na, src) }
    Expr::ArrayLit(nel, eh) => { d_elide_alloc_args(eh, d_amb_new(w), decls, na, src) }
    Expr::Field(b, fs, fl) => { d_elide_alloc_expr(b, d_amb_new(w), decls, na, src) }
    Expr::Deref(inner) => { d_elide_alloc_expr(inner, d_amb_new(w), decls, na, src) }
    Expr::Bitcast(inner, ts, tl) => { d_elide_alloc_expr(inner, d_amb_new(w), decls, na, src) }
    Expr::Index(b, ix) => { d_elide_alloc_expr(b, d_amb_new(w), decls, na, src); d_elide_alloc_expr(ix, d_amb_new(w), decls, na, src) }
    Expr::Slice(b, lo, hi) => { d_elide_alloc_expr(b, d_amb_new(w), decls, na, src); d_elide_alloc_expr(lo, d_amb_new(w), decls, na, src); d_elide_alloc_expr(hi, d_amb_new(w), decls, na, src) }
    Expr::Loop(lb) => { d_elide_alloc_stmts(lb, d_amb_new(w), decls, na, src) }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::StrLit | Expr::FloatLit | Expr::CompField | Expr::Lambda
      | Expr::FnRef => {}
  }
}
## `d_elide_alloc_expr` across an argument, field or element list.
d_elide_alloc_args := fn(ah : Option(ptr(mut Arg)), w : DAmbW, decls : rt::Vec, na : ptr(mut rt::Arena), src : ptr(u8)) {
  mut g : Option(ptr(mut Arg)) = ah
  loop { match g { Some(gq) => { ga := deref(arg_p(gq)); d_elide_alloc_expr(ga.e, w, decls, na, src); g = ga.next }; None => { break } } }
}
## #992 — `d_elide_alloc_*` across a match arm list: each arm's statements and its value.
d_elide_alloc_arms := fn(ah : Option(ptr(mut Arm)), w : DAmbW, decls : rt::Vec, na : ptr(mut rt::Arena), src : ptr(u8)) {
  mut arm : Option(ptr(mut Arm)) = ah
  loop {
    match arm {
      Some(armq) => {
        am := deref(arm_p(armq))
        d_elide_alloc_stmts(am.body_stmts, w, decls, na, src)
        ## null-ok: #1069 — Arm.body — an arm with a statement body carries a null value expression (ast.al), as in `d_lift_arms`.
        if unchecked bitcast(usize, am.body) != 0 { d_elide_alloc_expr(am.body, w, decls, na, src) }
        arm = am.next
      }
      None => { break }
    }
  }
}
d_elide_alloc_stmts := fn(head : Option(ptr(mut Stmt)), w : DAmbW, decls : rt::Vec, na : ptr(mut rt::Arena), src : ptr(u8)) {
  mut st : Option(ptr(mut Stmt)) = head
  loop {
    match st {
      Some(stq) => {
        x := deref(stmt_p(Stmt, stq))
        match x {
          Stmt::Assign(ns, nl, v, nx) => { d_elide_alloc_expr(v, w, decls, na, src) }
          Stmt::Return(rv, nx) => { if unchecked bitcast(usize, rv) != 0 { d_elide_alloc_expr(rv, w, decls, na, src) } }
          Stmt::ExprStmt(e, nx) => { d_elide_alloc_expr(e, w, decls, na, src) }
          Stmt::If(c, th, el, nx) => { d_elide_alloc_expr(c, w, decls, na, src); d_elide_alloc_stmts(th, w, decls, na, src); d_elide_alloc_stmts(el, w, decls, na, src) }
          Stmt::While(c, b, nx) => { d_elide_alloc_expr(c, w, decls, na, src); d_elide_alloc_stmts(b, w, decls, na, src) }
          Stmt::Loop(b, nx) => { d_elide_alloc_stmts(b, w, decls, na, src) }
          Stmt::For(fns, fnl, lo, hi, b, nx) => { if unchecked bitcast(usize, lo) != 0 { d_elide_alloc_expr(lo, w, decls, na, src) }; if unchecked bitcast(usize, hi) != 0 { d_elide_alloc_expr(hi, w, decls, na, src) }; d_elide_alloc_stmts(b, w, decls, na, src) }
          Stmt::Unchecked(b, nx) => { d_elide_alloc_stmts(b, w, decls, na, src) }
          Stmt::AllocWith(ae, b, nx) => { d_elide_alloc_stmts(b, DAmbW(amb = unchecked bitcast(usize, ae), sure = w.sure, ph = w.ph, body = w.body, tail = w.tail), decls, na, src) }
          Stmt::Match(sc, ah, nx) => { d_elide_alloc_expr(sc, w, decls, na, src); d_elide_alloc_arms(ah, w, decls, na, src) }
          ## #1401 — an assignment's place and its value
          Stmt::FieldAssign(bs, bl, fs, fl, v, nx) => { d_elide_alloc_expr(v, d_amb_new(w), decls, na, src) }
          Stmt::DerefAssign(p, v, nx) => { d_elide_alloc_expr(p, d_amb_new(w), decls, na, src); d_elide_alloc_expr(v, d_amb_new(w), decls, na, src) }
          Stmt::FieldPathAssign(p, v, nx) => { d_elide_alloc_expr(p, d_amb_new(w), decls, na, src); d_elide_alloc_expr(v, d_amb_new(w), decls, na, src) }
          Stmt::IndexAssign(b, ix, v, nx) => { d_elide_alloc_expr(b, d_amb_new(w), decls, na, src); d_elide_alloc_expr(ix, d_amb_new(w), decls, na, src); d_elide_alloc_expr(v, d_amb_new(w), decls, na, src) }
          Stmt::IndexFieldAssign(b, ix, fs, fl, v, nx) => { d_elide_alloc_expr(b, d_amb_new(w), decls, na, src); d_elide_alloc_expr(ix, d_amb_new(w), decls, na, src); d_elide_alloc_expr(v, d_amb_new(w), decls, na, src) }
          ## null-ok: a bare `break` carries a null value expression (ast.al)
          Stmt::Break(v, d, nx) => { if unchecked bitcast(usize, v) != 0 { d_elide_alloc_expr(v, d_amb_new(w), decls, na, src) } }
          Stmt::CompIf(c, th, el, nx) => { d_elide_alloc_stmts(th, d_amb_new(w), decls, na, src); d_elide_alloc_stmts(el, d_amb_new(w), decls, na, src) }
          Stmt::CompFor(vs, vl, k, b, nx) => { d_elide_alloc_stmts(b, d_amb_new(w), decls, na, src) }
          Stmt::CompMatch(sc, ah, nx) => { d_elide_alloc_arms(ah, d_amb_new(w), decls, na, src) }
          Stmt::CompForRange(vs, vl, lo, hi, b, nx) => { d_elide_alloc_stmts(b, d_amb_new(w), decls, na, src) }
          Stmt::Continue => {}
        }
        st = stmt_next(stq)
      }
      None => { break }
    }
  }
}

## ---- USER CONVERSIONS on the emit twins (Types §4.6 / TYP-6, #683) ------------------------------
## x86_64 dispatches a `T(v)` whose `T` is a @convert TARGET inside its own lowering. The three twins
## resolve a callee by NAME only, so they trapped at `Celsius(42)` and read `u64(c)` over a struct as
## a scalar (wasm answered the struct's address). This pass renames every such call, in place, to the
## @convert fn's own name; `lower::twin_convert_callee` decides which calls and which decl, by x86_64's
## rules. It walks the same statement/expression shapes as `d_elide_alloc_*` above. `si` is the decl
## whose body is being walked, so a conversion never renames a site inside its own body to itself
## (Types §4.6 Termination; `lower::convert_callee_excl`).
d_desugar_convert := fn(in out decls : rt::Vec, na : ptr(mut rt::Arena), src : ptr(u8)) {
  mut i : usize = 0
  while i < rt::vec_len(decls) {
    d := deref(decl_at(Decl, rt::vec_get(decls, i)))
    if d.is_fn { d_convert_stmts(d.body_stmts, d.params_head, d.body_stmts, i, decls, na, src) }
    i = i + 1
  }
}
d_convert_expr := fn(e : ptr(Expr), ph : Option(ptr(mut Param)), bh : Option(ptr(mut Stmt)), si : usize, decls : rt::Vec, na : ptr(mut rt::Arena), src : ptr(u8)) {
  match deref(e) {
    Expr::Bin(op, l, r) => { d_convert_expr(l, ph, bh, si, decls, na, src); d_convert_expr(r, ph, bh, si, decls, na, src) }
    Expr::Unchecked(inner) => { d_convert_expr(inner, ph, bh, si, decls, na, src) }
    Expr::Try(inner) => { d_convert_expr(inner, ph, bh, si, decls, na, src) }
    Expr::AddrOf(inner) => { d_convert_expr(inner, ph, bh, si, decls, na, src) }
    Expr::If(c, th, el) => { d_convert_expr(c, ph, bh, si, decls, na, src); d_convert_expr(th, ph, bh, si, decls, na, src); d_convert_expr(el, ph, bh, si, decls, na, src) }
    Expr::Call(cs, cl, nargs, ah) => {
      mut g : Option(ptr(mut Arg)) = ah
      loop { match g { Some(gq) => { ga := deref(arg_p(gq)); d_convert_expr(ga.e, ph, bh, si, decls, na, src); g = ga.next }; None => { break } } }
      ## null-ok: the call's first argument, or none — twin_convert_callee reads a null `a0` as "no operand"
      mut a0 := unchecked bitcast(ptr(Expr), 0)
      match ah { Some(ahq) => { a0 = deref(arg_p(ahq)).e }; None => {} }
      mut dv := decls
      ci := lower::twin_convert_callee(ptr(dv), src, cs, cl, nargs, a0, ph, bh, si)
      if ci >= 0 {
        cd := deref(decl_at(Decl, rt::vec_get(decls, usize(ci))))
        ## The rename rewrites the AST node in place: `e` is the arena-owned Expr this walk reached through a
        ## `ptr(Expr)` link, and the AST has no mutable Expr handle to hand it out as.
        ## unchecked-ok: in-place rewrite of an arena-owned Expr reached through a read-only link (above)
        deref(unchecked bitcast(ptr(mut Expr), e)) = Expr.Call(cd.name_start, cd.name_len, nargs, ah)
      }
    }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Match | Expr::StructLit | Expr::Field
      | Expr::EnumLit | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::FloatLit
      | Expr::Slice | Expr::CompField | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => {}
  }
}
d_convert_stmts := fn(head : Option(ptr(mut Stmt)), ph : Option(ptr(mut Param)), bh : Option(ptr(mut Stmt)), si : usize, decls : rt::Vec, na : ptr(mut rt::Arena), src : ptr(u8)) {
  mut st : Option(ptr(mut Stmt)) = head
  loop {
    match st {
      Some(stq) => {
        x := deref(stmt_p(Stmt, stq))
        match x {
          Stmt::Assign(ns, nl, v, nx) => { d_convert_expr(v, ph, bh, si, decls, na, src) }
          ## null-ok: a bare `return` carries a null value expression (ast.al)
          Stmt::Return(rv, nx) => { if unchecked bitcast(usize, rv) != 0 { d_convert_expr(rv, ph, bh, si, decls, na, src) } }
          Stmt::ExprStmt(e, nx) => { d_convert_expr(e, ph, bh, si, decls, na, src) }
          Stmt::If(c, th, el, nx) => { d_convert_expr(c, ph, bh, si, decls, na, src); d_convert_stmts(th, ph, bh, si, decls, na, src); d_convert_stmts(el, ph, bh, si, decls, na, src) }
          Stmt::While(c, b, nx) => { d_convert_expr(c, ph, bh, si, decls, na, src); d_convert_stmts(b, ph, bh, si, decls, na, src) }
          Stmt::Loop(b, nx) => { d_convert_stmts(b, ph, bh, si, decls, na, src) }
          ## null-ok: an absent `For` bound is a null Expr link; every Stmt walker in this file guards lo/hi so
          Stmt::For(fns, fnl, lo, hi, b, nx) => { if unchecked bitcast(usize, lo) != 0 { d_convert_expr(lo, ph, bh, si, decls, na, src) }; if unchecked bitcast(usize, hi) != 0 { d_convert_expr(hi, ph, bh, si, decls, na, src) }; d_convert_stmts(b, ph, bh, si, decls, na, src) }
          Stmt::Unchecked(b, nx) => { d_convert_stmts(b, ph, bh, si, decls, na, src) }
          Stmt::AllocWith(ae, b, nx) => { d_convert_stmts(b, ph, bh, si, decls, na, src) }
          Stmt::FieldAssign | Stmt::Match | Stmt::DerefAssign | Stmt::IndexAssign
            | Stmt::IndexFieldAssign | Stmt::FieldPathAssign | Stmt::Break | Stmt::Continue | Stmt::CompIf
            | Stmt::CompFor | Stmt::CompMatch | Stmt::CompForRange => {}
        }
        st = stmt_next(stq)
      }
      None => { break }
    }
  }
}

## ---- ITERATOR-DRIVEN `for` (Control Flow §6, Stdlib appendix §2.4) ----------------------------
## Control Flow §6 binds `for x in iter { … }` to the "structural iterator protocol … defined in the
## Stdlib appendix §2.4", and §2.4 fixes the two admitted shapes: a type is an **iterator** when it
## provides `next(in out self) -> Opt` (drive `next`, a present result yields the value, an absent one
## ends the loop), and a type is **iterable** when its `iter` returns an iterator "or … a **slice
## `[T]`** (e.g. `Vec`) … so `for` iterates the returned slice directly (the built-in counted loop)".
##
## The back ends implement ONLY the counted form, and their iterable arm treats any two-word aggregate
## as that slice: a `CharIter` (`{ptr : ptr(u8), len : usize, pos : usize}`) therefore ran `len` times —
## the BYTE count — and read each yielded element as a word out of the string's bytes (#402: `"Aé€😀"`
## walked 10 times yielding `65, 152, 0, 78, 0, …` instead of the four code points `65, 233, 8364,
## 128512`). `SplitIter` (8 iterations for 3 pieces) and `HashMapIter` (0 for 2 entries) measured the
## same way. `next` itself decodes correctly — only the FORM CHOICE was wrong.
##
## The choice is a front-end fact, not an emission detail, so it is made ONCE here, on the shared AST,
## before any back end sees the statement: all four emitters inherit the fix, and none of their counted
## loops change. A `for` whose iterable resolves to a type that provides `next` is rewritten to the
## `next`-driven form the appendix specifies:
##
##     for x in E { body }
##  ⇒  mut __forit<N> := E
##     loop {
##       __foropt<N> := next(__forit<N>)
##       match __foropt<N> {
##         Some(__forpay<N>) => { x := unwrap(<T>, __foropt<N>) ; body }
##         None              => { break }
##       }
##     }
##
## The iterable is copied into a fresh mutable temp: `next` takes `in out self`, so the loop needs a
## PLACE (a call-valued iterable such as `chars(s)` has none), and copying leaves a named iterator
## variable unadvanced, matching the appendix's `iter` identity, which "Returns a constructor copy".
## The loop var is bound with `unwrap(T, opt)` rather than from the match payload binding, so it
## carries the payload TYPE (`u32(c)` on a bare match binding is rejected as a non-scalar operand —
## a separate pre-existing gap); `T` is read off `next`'s declared `Option(T)` return annotation, a
## real source span, and §2.3 fixes `Some` = present / `None` = absent for the prelude `Option(T)`.
##
## Every synthesized name lives in the AST arena and is addressed as a span relative to the source
## base, the technique `parser::synth_hof_name` established. `mut ` is materialized IN FRONT of the
## temp's name so `ast::local_is_mut`'s backwards scan recovers it; the forward-scanning recoveries
## (`local_type_span`, `local_is_uninit`, `assign_is_reassign`, `compound_assign_op_at`) are bounded
## by the published source extent, which a synthesized span is outside of, so each of them answers
## its fail-closed default — no annotation, initialized, a DECLARATION, no compound operator — which
## is exactly what these two bindings are.
##
## An iterable that provides `iter` and no `next` (`Vec`, whose `iter` returns a slice) is walked as
## `iter(E)`, the call `E.iter()` parses to (CF-11, #1925). A `for` whose iterable type is NOT resolvable,
## or provides neither, is left alone: ranges, arrays, slices, str views and array globals keep the
## counted loop byte-for-byte. A type that DOES provide `next` but whose overload this
## slice cannot call (a GENERIC `next(K : type, V : type, in out self)` such as `HashMapIter`'s, or a
## `next` returning something other than the prelude `Option(T)`) is REJECTED fail-loud rather than
## silently walked as a slice — a trap is acceptable, a wrong value is not.
mut D_ITERFOR_N := 0

## The BASE type NAME of a type-reference span: the head up to the first top-level `(` with any `::`
## path prefix stripped (`base::str::CharIter` → `CharIter`, `Option(char)` → `Option`). One spelling
## for both sides of every type comparison below; `d_alias_type_head` selects a decl's recorded span
## and then delegates here.
d_type_base_span := fn(src : ptr(u8), s : usize, n : usize) -> DSpan {
  if n == 0 { return DSpan(s = 0, n = 0) }
  ## `[m::S; N]` is an array, not the `S` its element's path ends at: its `[` stands for its name, which no
  ## declaration has (`d_array_elem_base` reads the element there)
  if str_at((src + s), 1) == "[" { return DSpan(s = s, n = 1) }
  mut e := s
  while e < s + n and str_at((src + e), 1) != "(" { e += 1 }
  mut ts := s
  mut p := s
  while p + 1 < e {
    if str_at((src + p), 2) == "::" { ts = p + 2; p += 2 }
    else { p += 1 }
  }
  DSpan(s = ts, n = e - ts)
}

## The FIRST type ARGUMENT that FOLLOWS a recorded type HEAD span (`Option` + source `(char)` →
## `char`; `Option(Entry(K, V))` → `Entry(K, V)`); `{0, 0}` when the head carries none. The parser
## records a fn return type as its HEAD TOKEN (`rt = cur(pc)`, extended only across a `::` path), so
## the type arguments live in the source right after the span — read there, bounded by the published
## source extent, the way the rest of this family recovers front-end-only text. Nested parentheses
## are balanced so a nested instance comes back whole; a trailing whitespace run is trimmed.
d_type_arg0_span := fn(src : ptr(u8), s : usize, n : usize) -> DSpan {
  if n == 0 { return DSpan(s = 0, n = 0) }
  end := ast::src_extent()
  mut p := s + n
  while p < end and str_at((src + p), 1) == " " { p += 1 }
  if p >= end { return DSpan(s = 0, n = 0) }
  if str_at((src + p), 1) != "(" { return DSpan(s = 0, n = 0) }
  p += 1
  while p < end and str_at((src + p), 1) == " " { p += 1 }
  a0 := p
  mut depth := 0
  mut stop := false
  while p < end and stop == false {
    c := str_at((src + p), 1)
    if c == "(" { depth += 1; p += 1 }
    else if c == ")" { if depth == 0 { stop = true } else { depth -= 1; p += 1 } }
    else if c == "," and depth == 0 { stop = true }
    else { p += 1 }
  }
  if stop == false { return DSpan(s = 0, n = 0) }
  if p <= a0 { return DSpan(s = 0, n = 0) }
  mut e := p
  while e > a0 and str_at((src + e - 1), 1) == " " { e -= 1 }
  DSpan(s = a0, n = e - a0)
}

## The SELF-parameter type of a fn decl: the first parameter whose annotation is not the comptime
## `type` marker. `next(in out c : CharIter)` → `CharIter`; `next(K : type, V : type, in out it :
## HashMapIter(K, V))` → `HashMapIter`, so a generic overload is still keyed on its iterator type
## (and then refused below, because the desugared call site carries no type arguments).
d_self_param_base := fn(src : ptr(u8), d : Decl) -> DSpan {
  mut p := d.params_head
  loop {
    match p {
      Some(pq) => {
        pm := deref(param_p(pq))
        pb := d_type_base_span(src, pm.ts, pm.tl)
        if pb.n != 0 and str_at((src + pb.s), pb.n) != "type" { return pb }
        p = pm.next
      }
      None => { break }
    }
  }
  DSpan(s = 0, n = 0)
}

## Do two base type spans name one type? By their declarations, each read where its text stands: two modules
## may each declare a `Bag`, and an alias is the type it names (Declarations §1.3). By name where a side has
## no declaration (a builtin, a type parameter).
d_same_type := fn(decls : rt::Vec, src : ptr(u8), a : DSpan, b : DSpan) -> bool {
  if a.n == 0 or b.n == 0 { return false }
  mut dv := decls
  da := lower_layout::targ_decl(ptr(dv), src, a.s, a.n)
  if da >= 0 {
    db := lower_layout::targ_decl(ptr(dv), src, b.s, b.n)
    if db >= 0 { return da == db }
  }
  streq(src, a.s, a.n, b.s, b.n)
}

## Stdlib appendix §2.4 — does the type named `tb` provide `next(in out self)`? Returns that
## overload's decl index + 1, else 0. Keyed on the SELF parameter's type, which is what
## makes `next` an OVERLOAD SET (`CharIter`, `SplitIter`, `HashMapIter` each declare their own) rather
## than one function; a slice, array, range or `Vec` matches none of them and keeps the counted loop.
d_iter_next_decl := fn(decls : rt::Vec, src : ptr(u8), tb : DSpan) -> usize {
  mut r : usize = 0
  mut i : usize = 0
  while i < rt::vec_len(decls) {
    d := deref(decl_at(Decl, rt::vec_get(decls, i)))
    if d.is_fn and d.name_len != 0 {
      if str_at((src + d.name_start), d.name_len) == "next" {
        if d_same_type(decls, src, d_self_param_base(src, d), tb) { r = i + 1 }
      }
    }
    i = i + 1
  }
  r
}

## Stdlib appendix §2.4 — does the type named `tb` provide `iter(self)`? That overload's decl
## index + 1, else 0. Its receiver may be a scoped reference (`iter(T : type, v : ptr(Vec(T)))`).
d_iter_iter_decl := fn(decls : rt::Vec, src : ptr(u8), tb : DSpan) -> usize {
  mut i : usize = 0
  while i < rt::vec_len(decls) {
    d := deref(decl_at(Decl, rt::vec_get(decls, i)))
    if d.is_fn and d.name_len != 0 and str_at((src + d.name_start), d.name_len) == "iter" {
      if d_same_type(decls, src, d_idxop_self_base(decls, src, d), tb) { return i + 1 }
    }
    i += 1
  }
  0
}

## A local BINDING's declaration name span plus its initializer expression. The name span is the
## `mut cur := …` / `cur : CharIter = …` token, not the use site, so a source-recovered annotation is
## read at the right offset; the initializer types an un-annotated `mut cur := chars(s)`.
DLocal := struct { ns : usize, nl : usize, init : ptr(Expr) }

## Find local `[vs, vs+vl)`'s binding anywhere in a statement list, nested lists included. A
## REASSIGNMENT (`cur = …`) is skipped — only a binding introduces the type — and the FIRST binding
## found wins. `{0, 0, null}` means the function declares no such local, which leaves the caller
## resolving nothing and the `for` on its existing counted path.
d_local_binding := fn(head : Option(ptr(mut Stmt)), src : ptr(u8), vs : usize, vl : usize, na : ptr(mut rt::Arena)) -> DLocal {
  mut s : Option(ptr(mut Stmt)) = head
  mut r := DLocal(ns = 0, nl = 0, init = unchecked bitcast(ptr(Expr), 0))
  loop {
    match s {
      Some(sq) => {
        st := deref(stmt_p(Stmt, sq))
        match st {
          Stmt::Assign(ns, nl, v, nx) => {
            if r.nl == 0 and streq(src, ns, nl, vs, vl) and ast::assign_is_reassign(src, ns, nl) == false { r = DLocal(ns = ns, nl = nl, init = v) }
          }
          Stmt::If(c, th, el, nx) => {
            if r.nl == 0 { r0 := d_local_binding(th, src, vs, vl, na); if r0.nl != 0 { r = r0 } }
            if r.nl == 0 { r1 := d_local_binding(el, src, vs, vl, na); if r1.nl != 0 { r = r1 } }
          }
          Stmt::While(c, b, nx) => { if r.nl == 0 { r2 := d_local_binding(b, src, vs, vl, na); if r2.nl != 0 { r = r2 } } }
          Stmt::Loop(b, nx) => { if r.nl == 0 { r3 := d_local_binding(b, src, vs, vl, na); if r3.nl != 0 { r = r3 } } }
          Stmt::Unchecked(b, nx) => { if r.nl == 0 { r4 := d_local_binding(b, src, vs, vl, na); if r4.nl != 0 { r = r4 } } }
          Stmt::AllocWith(ae, b, nx) => { if r.nl == 0 { r5 := d_local_binding(b, src, vs, vl, na); if r5.nl != 0 { r = r5 } } }
          Stmt::For(fns, fnl, flo, fhi, fb, nx) => { if r.nl == 0 { r6 := d_local_binding(fb, src, vs, vl, na); if r6.nl != 0 { r = r6 } } }
          Stmt::Match(sc, ah, nx) => { if r.nl == 0 { r7 := d_local_binding_arms(ah, src, vs, vl, na); if r7.nl != 0 { r = r7 } } }
          Stmt::CompIf(c, th, el, nx) => {
            if r.nl == 0 { r8 := d_local_binding(th, src, vs, vl, na); if r8.nl != 0 { r = r8 } }
            if r.nl == 0 { r9 := d_local_binding(el, src, vs, vl, na); if r9.nl != 0 { r = r9 } }
          }
          Stmt::CompMatch(sc, ah, nx) => { if r.nl == 0 { ra := d_local_binding_arms(ah, src, vs, vl, na); if ra.nl != 0 { r = ra } } }
          Stmt::FieldAssign | Stmt::Return | Stmt::DerefAssign | Stmt::IndexAssign
            | Stmt::IndexFieldAssign | Stmt::FieldPathAssign | Stmt::Break | Stmt::Continue | Stmt::ExprStmt
            | Stmt::CompFor | Stmt::CompForRange => {}
        }
        s = stmt_next(sq)
      }
      None => { break }
    }
  }
  r
}

## `d_local_binding` across a match arm list — each arm's statement body is an ordinary nested list.
d_local_binding_arms := fn(ah : Option(ptr(mut Arm)), src : ptr(u8), vs : usize, vl : usize, na : ptr(mut rt::Arena)) -> DLocal {
  mut arm : Option(ptr(mut Arm)) = ah
  mut r := DLocal(ns = 0, nl = 0, init = unchecked bitcast(ptr(Expr), 0))
  loop {
    match arm {
      Some(armq) => {
        am := deref(arm_p(armq))
        if r.nl == 0 { rb := d_local_binding(am.body_stmts, src, vs, vl, na); if rb.nl != 0 { r = rb } }
        arm = am.next
      }
      None => { break }
    }
  }
  r
}

## The declared type of PARAMETER `[vs, vs+vl)` of this function, or `{0, 0}`. A `for` over an
## iterator handed in as a parameter (`fn walk(in out it : CharIter)`) resolves here.
d_param_type_base := fn(src : ptr(u8), ph : Option(ptr(mut Param)), vs : usize, vl : usize) -> DSpan {
  mut p := ph
  loop {
    match p {
      Some(pq) => {
        pm := deref(param_p(pq))
        if streq(src, pm.ns, pm.nl, vs, vl) { return d_type_base_span(src, pm.ts, pm.tl) }
        p = pm.next
      }
      None => { break }
    }
  }
  DSpan(s = 0, n = 0)
}

## Does fn/type decl `d` answer to the callee span `[cs, cs+cl)`? A qualified callee splits at its
## LAST `::` into module head + tail name and must match both (segment-aware, `alloc::vec` ==
## `alloc__vec`); an unqualified one matches on the name alone. The same rule `d_find_fn_decl` uses,
## reusable here because this resolution needs arity and overload filtering on top of it.
d_callee_name_matches := fn(src : ptr(u8), d : Decl, cs : usize, cl : usize) -> bool {
  cp := d_colon_pos(src, cs, cl)
  if cp >= 0 {
    hl := unchecked bitcast(usize, cp)
    ts := cs + hl + 2
    tl := cl - hl - 2
    if str_at((src + d.name_start), d.name_len) != str_at((src + ts), tl) { return false }
    return d_mod_seg_eq(src, d.mod_start, d.mod_len, cs, hl)
  }
  str_at((src + d.name_start), d.name_len) == str_at((src + cs), cl)
}

## Where an expression's type is resolved FROM: the calling module (#987, for a callee qualified through a
## module alias), and `sc`, the names in scope at the expression, innermost first (#1925). `ar` holds the
## chain's entries, and `me` is the function's name offset.
DModQ := struct { me : usize, s : usize, n : usize, sc : Option(ptr(mut DScope)), ar : ptr(mut rt::Arena) }

## #1925 — one name in scope (Declarations §6.1): a local, declared by the name token `[ns, ns+nl)` with
## the initializer `init`, or a name a `for` or a match arm binds, whose type `[ts, ts+tn)` is known at once
## (`{0, 0}`: not known, and then the name still hides an outer one).
DScope := struct { ns : usize, nl : usize, init : Option(ptr(Expr)), ts : usize, tn : usize, next : Option(ptr(mut DScope)) }

## `mq` with one more name in scope. A block's names end with it, because the caller keeps the outer `mq`.
d_scope_with := fn(mq : DModQ, ns : usize, nl : usize, init : Option(ptr(Expr)), ts : usize, tn : usize) -> DModQ {
  ## unchecked-ok: typing the bytes `rt::bump` reserved for this entry (7 words) in the pass's own arena
  p := unchecked bitcast(ptr(mut DScope), rt::bump(deref(mq.ar), 56))
  deref(p) = DScope(ns = ns, nl = nl, init = init, ts = ts, tn = tn, next = mq.sc)
  DModQ(me = mq.me, s = mq.s, n = mq.n, sc = Option.Some(p), ar = mq.ar)
}

## The base name of a CALL's result type. One candidate (name + arity) answers directly; an OVERLOAD
## SET is disambiguated on argument 0's resolved type against each candidate's self-parameter type,
## which is what tells the appendix's `iter(CharIter)` and `iter(SplitIter)` apart at `for c in
## iter(cur)`. A callee naming no function is tried as a constructor `T(…)`, whose result type is `T`.
## `{0, 0}` means "not resolvable here", and every caller then leaves the statement alone.
d_call_ret_base := fn(cs : usize, cl : usize, nargs : usize, ah : Option(ptr(mut Arg)), decls : rt::Vec, src : ptr(u8), body : Option(ptr(mut Stmt)), ph : Option(ptr(mut Param)), na : ptr(mut rt::Arena), depth : usize, mq : DModQ) -> DSpan {
  mut cnt := 0
  mut hit := 0
  mut i : usize = 0
  while i < rt::vec_len(decls) {
    d := deref(decl_at(Decl, rt::vec_get(decls, i)))
    if d.is_fn and d.name_len != 0 and d.arity == nargs and d_callee_name_matches(src, d, cs, cl) { cnt = cnt + 1; hit = i + 1 }
    i = i + 1
  }
  if cnt == 1 {
    d1 := deref(decl_at(Decl, rt::vec_get(decls, hit - 1)))
    return d_type_base_span(src, d1.ret_ts, d1.ret_tl)
  }
  if cnt > 1 {
    if not arg_any(ah) { return DSpan(s = 0, n = 0) }
    ## a receiver is taken by a scoped reference too (`iter`'s `c : ptr(Counts)`), so both sides are
    ## compared seen through one
    ab := d_pointee_base(decls, src, d_expr_type_base(deref(arg_at(ah, "argument list ended early")).e, decls, src, body, ph, na, depth, mq))
    if ab.n == 0 { return DSpan(s = 0, n = 0) }
    mut c2 := 0
    mut h2 := 0
    mut j : usize = 0
    while j < rt::vec_len(decls) {
      d2 := deref(decl_at(Decl, rt::vec_get(decls, j)))
      if d2.is_fn and d2.name_len != 0 and d2.arity == nargs and d_callee_name_matches(src, d2, cs, cl) {
        if d_same_type(decls, src, d_idxop_self_base(decls, src, d2), ab) { c2 = c2 + 1; h2 = j + 1 }
      }
      j = j + 1
    }
    if c2 != 1 { return DSpan(s = 0, n = 0) }
    d3 := deref(decl_at(Decl, rt::vec_get(decls, h2 - 1)))
    return d_type_base_span(src, d3.ret_ts, d3.ret_tl)
  }
  ## #987 — a callee qualified through a MODULE ALIAS (`vec := alloc::vec` then `vec::new(u64, ar)`)
  ## names no decl by its source head; resolve it from the calling module `mq` exactly as the back
  ## ends do (`d_qual_target`).
  qd := d_qual_target(cs, cl, mq.s, mq.n, decls, src)
  if qd != 0 {
    dq := deref(decl_at(Decl, rt::vec_get(decls, qd - 1)))
    return d_type_base_span(src, dq.ret_ts, dq.ret_tl)
  }
  mut tk := 0
  mut k : usize = 0
  while k < rt::vec_len(decls) {
    dk := deref(decl_at(Decl, rt::vec_get(decls, k)))
    if dk.is_fn == false and dk.name_len != 0 and d_callee_name_matches(src, dk, cs, cl) { tk = k + 1 }
    k = k + 1
  }
  if tk == 0 { return DSpan(s = 0, n = 0) }
  dt := deref(decl_at(Decl, rt::vec_get(decls, tk - 1)))
  DSpan(s = dt.name_start, n = dt.name_len)
}

## The base type name `tb` with an alias followed to the type it names (Declarations §1.3): `V := Vec(u64)`
## and `Words := Slice(u64)` name no declaration of their own, so the alias's text is the type's, arguments
## and all. A name that is no alias is its own answer.
d_type_unalias := fn(decls : rt::Vec, src : ptr(u8), tb : DSpan) -> DSpan {
  if tb.n == 0 { return tb }
  mut dv := decls
  u := lower_layout::targ_unalias(ptr(dv), src, tb.s, tb.n)
  if u.s == tb.s and u.n == tb.n { return tb }
  d_type_base_span(src, u.s, u.n)
}

## The base type name `tb` stands for, seen through one `ptr( … )` / `ptr(mut …)`; `tb` itself when it is
## no pointer. A base span lies at the type's own text, so its type arguments follow it there.
d_pointee_base := fn(decls : rt::Vec, src : ptr(u8), tb : DSpan) -> DSpan {
  if tb.n == 0 or str_at((src + tb.s), tb.n) != "ptr" { return tb }
  mut pe := d_type_arg0_span(src, tb.s, tb.n)
  if pe.n > 4 and str_at((src + pe.s), 4) == "mut " { pe = DSpan(s = pe.s + 4, n = pe.n - 4) }
  d_type_unalias(decls, src, d_type_base_span(src, pe.s, pe.n))
}

## The declared type `[ts, ts+tn)` of a member of the type declaration `di`, in the instance the base span
## `inst` names: a type parameter of `di` is that instance's argument (`Option(Vec(u8))`'s `Some` holds a
## `Vec(u8)`), and `{0, 0}` when the instance's text does not carry it.
d_member_base := fn(decls : rt::Vec, src : ptr(u8), di : usize, inst : DSpan, ts : usize, tn : usize, na : ptr(mut rt::Arena)) -> DSpan {
  mut dv := decls
  d := deref(decl_at(Decl, rt::vec_get(decls, di)))
  if d.is_generic {
    k := lower_layout::param_pos(ptr(dv), di, src, ts, tn, deref(na))
    if k >= 0 {
      ta := lower_layout::typearg_at(src, inst.s, inst.n, usize(k))
      return d_type_base_span(src, ta.s, ta.n)
    }
  }
  d_type_base_span(src, ts, tn)
}

## #1925 — the base type of field `[fs, fs+fl)` of a struct (or of what a pointer to one points at) whose
## base type is `tb0`; `{0, 0}` when `tb0` names no struct with that field.
d_field_type_base := fn(tb0 : DSpan, fs : usize, fl : usize, decls : rt::Vec, src : ptr(u8), na : ptr(mut rt::Arena)) -> DSpan {
  tb := d_pointee_base(decls, src, tb0)
  if tb.n == 0 { return tb }
  mut dv := decls
  di := lower_layout::struct_decl_of(ptr(dv), src, tb.s, tb.n)
  if di < 0 { return DSpan(s = 0, n = 0) }
  mut f := deref(decl_at(Decl, rt::vec_get(decls, usize(di)))).fields_head
  loop {
    match f {
      Some(fq) => {
        fd := deref(fld_p(fq))
        if streq(src, fd.ns, fd.nl, fs, fl) { return d_member_base(decls, src, usize(di), tb, fd.ts, fd.tl, na) }
        f = fd.next
      }
      None => { break }
    }
  }
  DSpan(s = 0, n = 0)
}

## #1925 — the base type of an element of the array whose base type is `tb`; `{0, 0}` when it is no array.
d_array_elem_base := fn(decls : rt::Vec, src : ptr(u8), tb : DSpan) -> DSpan {
  none := DSpan(s = 0, n = 0)
  if tb.n != 1 or str_at((src + tb.s), 1) != "[" { return none }
  lim := ast::src_extent()
  es := lower_layout::arr_field_elem_span(src, tb.s, lim - tb.s)
  if es.n == 0 { return none }
  mut k := es.s + es.n
  while k < lim and str_at((src + k), 1) == " " { k += 1 }
  if k >= lim or str_at((src + k), 1) != ";" { return none }
  d_type_unalias(decls, src, d_type_base_span(src, es.s, es.n))
}

## `mq` with the names of match arm `am`, over a value whose base type is `tb`, in scope.
d_scope_with_arm := fn(mq : DModQ, am : Arm, tb : DSpan, decls : rt::Vec, src : ptr(u8), na : ptr(mut rt::Arena)) -> DModQ {
  mut cnt : usize = 0
  mut n := am.binds_head
  loop { match n { Some(nq) => { cnt += 1; n = ast::bnd_next(nq) }; None => { break } } }
  mut dv := decls
  mut r := mq
  mut b := am.binds_head
  mut bi : usize = 0
  loop {
    match b {
      Some(bq) => {
        ## #1347 — the payload component the name binds; a tuple of several has no base type here
        c := lower_layout::variant_bind_type(ptr(dv), src, tb.s, tb.n, am.vs, am.vl, cnt, bi, deref(na))
        t := d_type_base_span(src, c.s, c.n)
        r = d_scope_with(r, ast::bnd_ns(bq), ast::bnd_nl(bq), Option.None, t.s, t.n)
        bi += 1
        b = ast::bnd_next(bq)
      }
      None => { break }
    }
  }
  r
}

## The base type NAME of a local or parameter: the innermost one of that name in scope (Declarations
## §6.1), whose type is its annotation, else its initializer's, read in the scope it was declared in.
d_var_type_base := fn(vs : usize, vl : usize, decls : rt::Vec, src : ptr(u8), body : Option(ptr(mut Stmt)), ph : Option(ptr(mut Param)), na : ptr(mut rt::Arena), depth : usize, mq : DModQ) -> DSpan {
  mut c := mq.sc
  loop {
    match c {
      Some(cq) => {
        en := deref(cq)
        if streq(src, en.ns, en.nl, vs, vl) {
          match en.init {
            Some(ie) => {
              lts := ast::local_type_span(src, en.ns, en.nl)
              if lts.n != 0 { return d_type_base_span(src, lts.s, lts.n) }
              return d_expr_type_base(ie, decls, src, body, ph, na, depth, DModQ(me = mq.me, s = mq.s, n = mq.n, sc = en.next, ar = mq.ar))
            }
            None => { return DSpan(s = en.ts, n = en.tn) }
          }
        }
        c = en.next
      }
      None => { break }
    }
  }
  pb := d_param_type_base(src, ph, vs, vl)
  if pb.n != 0 { return pb }
  ## a local of a block that has ended, which the checker still finds: the first one of the name
  lb := d_local_binding(body, src, vs, vl, na)
  if lb.nl == 0 { return DSpan(s = 0, n = 0) }
  lts := ast::local_type_span(src, lb.ns, lb.nl)
  if lts.n != 0 { return d_type_base_span(src, lts.s, lts.n) }
  d_expr_type_base(lb.init, decls, src, body, ph, na, depth + 1, mq)
}

## The base type NAME of an expression's value, for the ONE question these passes ask: which functions
## does its type provide? Only the forms a `for` iterable and an indexed base are actually written in are
## resolved — a name, a field, a dereference, a constructor literal and a call — and anything else
## answers `{0, 0}`. A step into an operand or out to the scope a name was declared in ends by itself; `depth`
## counts the steps through a local of an ended block, which can name itself.
d_expr_type_base := fn(e : ptr(Expr), decls : rt::Vec, src : ptr(u8), body : Option(ptr(mut Stmt)), ph : Option(ptr(mut Param)), na : ptr(mut rt::Arena), depth : usize, mq : DModQ) -> DSpan {
  if depth > 4 { return DSpan(s = 0, n = 0) }
  if unchecked bitcast(usize, e) == 0 { return DSpan(s = 0, n = 0) }
  mut r := DSpan(s = 0, n = 0)
  match deref(e) {
    Expr::Var(vs, vl) => { r = d_var_type_base(vs, vl, decls, src, body, ph, na, depth, mq) }
    Expr::Field(fb, fs, fl) => { r = d_field_type_base(d_expr_type_base(fb, decls, src, body, ph, na, depth, mq), fs, fl, decls, src, na) }
    Expr::Deref(p) => {
      pt := d_expr_type_base(p, decls, src, body, ph, na, depth, mq)
      if pt.n == 0 { r = d_addr_target_base(p, decls, src, body, ph, na, depth, mq) }
      else if str_at((src + pt.s), pt.n) == "ptr" { r = d_pointee_base(decls, src, pt) }
    }
    Expr::StructLit(sns, snl, snn, sah) => { r = d_type_base_span(src, sns, snl) }
    ## `Option(Vec(u64)).Some(v)`: the enum its head spells (Types §4.4)
    Expr::EnumLit(es, el, _vs, _vl, _np, _ph) => { r = d_type_base_span(src, es, el) }
    Expr::Call(cs, cl, cnn, cah) => { r = d_call_ret_base(cs, cl, cnn, cah, decls, src, body, ph, na, depth, mq) }
    Expr::Unchecked(inner) => { r = d_expr_type_base(inner, decls, src, body, ph, na, depth, mq) }
    Expr::Index(ib, _ix) => { r = d_elem_base(ib, decls, src, body, ph, na, depth, mq) }
    Expr::Num | Expr::BoolLit | Expr::Bin | Expr::If | Expr::Match
      | Expr::AddrOf | Expr::StrLit | Expr::ArrayLit | Expr::Try
      | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Lambda | Expr::FnRef | Expr::Bitcast
      | Expr::Loop => {}
  }
  d_type_unalias(decls, src, r)
}

## #1925 — the base type of an element of the array, or of the view of an array, that `e` is: its type's text says
## it, or else the first element of the literal that made it. `{0, 0}` for any other expression.
d_elem_base := fn(e : ptr(Expr), decls : rt::Vec, src : ptr(u8), body : Option(ptr(mut Stmt)), ph : Option(ptr(mut Param)), na : ptr(mut rt::Arena), depth : usize, mq : DModQ) -> DSpan {
  match deref(e) {
    Expr::Slice(b, _lo, _hi) => { return d_elem_base(b, decls, src, body, ph, na, depth, mq) }
    Expr::Unchecked(x) => { return d_elem_base(x, decls, src, body, ph, na, depth, mq) }
    Expr::ArrayLit(_nel, eh) => { return match eh { Some(q) => { d_expr_type_base(deref(arg_p(q)).e, decls, src, body, ph, na, depth, mq) }; None => { DSpan(s = 0, n = 0) } } }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit
      | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::Index | Expr::Try
      | Expr::FloatLit | Expr::CompField | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => {}
  }
  tb := d_expr_type_base(e, decls, src, body, ph, na, depth, mq)
  if tb.n != 0 { return d_array_elem_base(decls, src, tb) }
  in_ : DInit = d_init_of(e, src, mq)
  match in_ {
    DInit::Made(ie, sc) => { d_elem_base(ie, decls, src, body, ph, na, depth, DModQ(me = mq.me, s = mq.s, n = mq.n, sc = sc, ar = mq.ar)) }
    DInit::NoInit => { DSpan(s = 0, n = 0) }
  }
}

## #1925 — the initializer of the local without an annotation that `e` names, with the names in scope there.
DInit := enum { Made(ptr(Expr), Option(ptr(mut DScope))), NoInit }
d_init_of := fn(e : ptr(Expr), src : ptr(u8), mq : DModQ) -> DInit {
  vn := lower_ctx::var_name_span(e)
  if vn.n == 0 { return DInit.NoInit }
  mut c := mq.sc
  loop {
    match c {
      Some(cq) => {
        en := deref(cq)
        if streq(src, en.ns, en.nl, vn.s, vn.n) {
          if ast::local_type_span(src, en.ns, en.nl).n != 0 { return DInit.NoInit }
          match en.init { Some(ie) => { return DInit.Made(ie, en.next) }; None => { return DInit.NoInit } }
        }
        c = en.next
      }
      None => { break }
    }
  }
  DInit.NoInit
}

## #1925 — the base type of the place whose address `e` is: `ptr(v)`, or a local without an annotation that was
## given one (`p := ptr(v)`, and a copy of it). No text spells the pointer's own type there, so
## `d_expr_type_base` answers `{0, 0}` for it; `{0, 0}` here for any other expression.
d_addr_target_base := fn(e : ptr(Expr), decls : rt::Vec, src : ptr(u8), body : Option(ptr(mut Stmt)), ph : Option(ptr(mut Param)), na : ptr(mut rt::Arena), depth : usize, mq : DModQ) -> DSpan {
  none := DSpan(s = 0, n = 0)
  match deref(e) {
    Expr::AddrOf(x) => { return d_expr_type_base(x, decls, src, body, ph, na, depth, mq) }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit
      | Expr::Field | Expr::EnumLit | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try
      | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef
      | Expr::Bitcast | Expr::Loop => {}
  }
  vn := lower_ctx::var_name_span(e)
  if vn.n == 0 { return none }
  mut c := mq.sc
  loop {
    match c {
      Some(cq) => {
        en := deref(cq)
        if streq(src, en.ns, en.nl, vn.s, vn.n) {
          if ast::local_type_span(src, en.ns, en.nl).n != 0 { return none }
          match en.init {
            Some(ie) => { return d_addr_target_base(ie, decls, src, body, ph, na, depth, DModQ(me = mq.me, s = mq.s, n = mq.n, sc = en.next, ar = mq.ar)) }
            None => { return none }
          }
        }
        c = en.next
      }
      None => { break }
    }
  }
  none
}

## A synthesized identifier for the desugar, materialized in the AST arena and handed back as a span
## RELATIVE to the source base — the addressing `parser::synth_hof_name` established, so every span
## consumer (`streq`, `str_at`, the slot binders) reads it exactly like a source name. `pre` is
## emitted BEFORE the name and excluded from the span, which is how `mut ` reaches
## `ast::local_is_mut`'s backwards scan without becoming part of the identifier.
d_iterfor_name := fn(a : ptr(mut rt::Arena), src_int : usize, pre : str, name : str, n : usize, lenout : ptr(mut usize)) -> usize {
  mut sb := rt::strbuf(deref(a), 64)
  rt::push_str(sb, pre)
  rt::push_str(sb, name)
  total := rt::push_int(sb, i64(n))
  base_abs := unchecked bitcast(usize, rt::strbuf_base(sb))
  deref(lenout) = total - pre.len
  unchecked ((base_abs + pre.len) - src_int)
}

## A synthesized fixed identifier (`unwrap`, `Some`, `None`, an index operator's name) in the AST arena,
## addressed the same way. Stdlib §1 injects the base prelude unqualified, so `unwrap` is spelled bare; `iter`
## and `next` are spelled by `d_iterfor_callee`.
d_iterfor_lit := fn(a : ptr(mut rt::Arena), src_int : usize, name : str, lenout : ptr(mut usize)) -> usize {
  mut sb := rt::strbuf(deref(a), 32)
  total := rt::push_str(sb, name)
  base_abs := unchecked bitcast(usize, rt::strbuf_base(sb))
  deref(lenout) = total
  unchecked (base_abs - src_int)
}

## #1925 — the callee of the `iter` or `next` call a `for` stands for (CF-11): the declaration `d` this pass
## resolved by the receiver's type, spelled by its module path, so that no `iter` of the calling module or a
## sibling answers for it. A refusal at the call shows the line of the `for`'s variable, at `at`.
d_iterfor_callee := fn(d : Decl, at : usize, src : ptr(u8), na : ptr(mut rt::Arena)) -> DSpan {
  q := lower::qual_decl_name(d, src, na)
  ast::synth_origin_mark(q.s, at)
  DSpan(s = q.s, n = q.n)
}

## Rewrite ONE iterable-form `for` into the `next`-driven loop (the shape in this band's block
## comment). The `for` node itself is OVERWRITTEN with the temp binding so the list predecessor's
## `next` link stays valid without a second pass; the loop, the `next` call, the match and the
## loop-var binding hang off it, and the original body is spliced in behind the binding.
d_iterfor_rewrite := fn(s : ptr(mut Stmt), fns : usize, fnl : usize, flo : ptr(Expr), fb : Option(ptr(mut Stmt)), nx : Option(ptr(mut Stmt)), nd : Decl, pays : usize, payl : usize, src : ptr(u8), na : ptr(mut rt::Arena)) {
  src_int := unchecked bitcast(usize, src)
  n := D_ITERFOR_N
  D_ITERFOR_N = D_ITERFOR_N + 1
  mut itl := 0
  its := d_iterfor_name(na, src_int, "mut ", "__forit", n, ptr(itl))
  mut opl := 0
  ops := d_iterfor_name(na, src_int, "", "__foropt", n, ptr(opl))
  mut pyl := 0
  pys := d_iterfor_name(na, src_int, "", "__forpay", n, ptr(pyl))
  nxc := d_iterfor_callee(nd, fns, src, na)
  mut uwl := 0
  uws := d_iterfor_lit(na, src_int, "unwrap", ptr(uwl))
  mut sml := 0
  sms := d_iterfor_lit(na, src_int, "Some", ptr(sml))
  mut nol := 0
  nos := d_iterfor_lit(na, src_int, "None", ptr(nol))
  ## `x := unwrap(<T>, __foropt<N>)` in front of the author's body
  uwa1 := parser::gnode(na, Arg(e = parser::newnode(na, Expr.Var(ops, opl)), next = Option.None))
  uwa0 := parser::gnode(na, Arg(e = parser::newnode(na, Expr.Var(pays, payl)), next = Option.Some(uwa1)))
  bindst := parser::snode(na, Stmt.Assign(fns, fnl, parser::newnode(na, Expr.Call(uws, uwl, 2, Option.Some(uwa0))), fb))
  ## §2.3 — `Some` is present (yield and continue), `None` is absent (leave the loop)
  dummy := parser::newnode(na, Expr.Num(0, 0, 0))
  brk := parser::snode(na, Stmt.Break(unchecked bitcast(ptr(Expr), 0), 0, Option.None))
  armn := parser::anode(na, Arm(wild = 0, lit = 0, body = dummy, next = Option.None, vs = nos, vl = nol, binds_head = Option.None, body_stmts = Option.Some(brk), hi = 0, braced = false))
  bh := parser::bnode(na, Bind(ns = pys, nl = pyl, next = Option.None))
  arms := parser::anode(na, Arm(wild = 0, lit = 0, body = dummy, next = Option.Some(armn), vs = sms, vl = sml, binds_head = Option.Some(bh), body_stmts = Option.Some(bindst), hi = 0, braced = false))
  mst := parser::snode(na, Stmt.Match(parser::newnode(na, Expr.Var(ops, opl)), Option.Some(arms), Option.None))
  ## `__foropt<N> := next(__forit<N>)`, then the match — both inside the loop
  nca := parser::gnode(na, Arg(e = parser::newnode(na, Expr.Var(its, itl)), next = Option.None))
  ost := parser::snode(na, Stmt.Assign(ops, opl, parser::newnode(na, Expr.Call(nxc.s, nxc.n, 1, Option.Some(nca))), Option.Some(mst)))
  lst := parser::snode(na, Stmt.Loop(Option.Some(ost), nx))
  ## `@label(name) for …` labels the LOOP; move the mark off the node that becomes the binding so a
  ## labeled `break name` still resolves and the binding does not inherit a control label.
  ls := ast::stmt_label_span(s)
  if ls.n != 0 { ast::stmt_label_mark(lst, ls.s, ls.n); ast::stmt_label_mark(s, 0, 0) }
  ## #892: a bare `Option.Some(x)` payload inside a variant constructor stored through `deref(p) = V(…)`
  ## writes `None` (a folded literal pushed as a scalar, the #807/#846 family for enum variants), so the
  ## link is bound to a typed local first. Drop the local when #892 is fixed.
  lnk : Option(ptr(mut Stmt)) = Option.Some(lst)
  deref(stmt_p(Stmt, s)) = Stmt.Assign(its, itl, flo, lnk)
}

## May the function `me` spell the type text at `at`? A text inside another GENERIC declaration may name
## that declaration's type parameters (`with_capacity`'s `-> Vec(T)`), which mean nothing here.
d_type_text_ours := fn(decls : rt::Vec, at : usize, me : usize) -> bool {
  if ast::span_is_synthetic(at) { return false }
  mut own : usize = 0
  mut gen := false
  mut i : usize = 0
  while i < rt::vec_len(decls) {
    d := deref(decl_at(Decl, rt::vec_get(decls, i)))
    if not ast::span_is_synthetic(d.name_start) and d.name_start <= at and d.name_start >= own { own = d.name_start; gen = d.is_generic }
    i += 1
  }
  not gen or own == me
}

## `d_made_targ` for an element of the array, or of the view of an array, that `e` is: the first element of the
## literal that made it. An annotated array spells its element's arguments, so nothing is looked for there.
## mono does not see through the element, so the answer is always `thru`.
d_made_elem_targ := fn(e : ptr(Expr), k : usize, ta : DSpan, decls : rt::Vec, src : ptr(u8), mq : DModQ) -> DMadeTarg {
  none := DMadeTarg(s = 0, n = 0, thru = true)
  match deref(e) {
    Expr::Slice(b, _lo, _hi) => { return d_made_elem_targ(b, k, ta, decls, src, mq) }
    Expr::Unchecked(x) => { return d_made_elem_targ(x, k, ta, decls, src, mq) }
    Expr::ArrayLit(_nel, eh) => { return match eh { Some(q) => { d_made_targ(deref(arg_p(q)).e, k, ta, true, decls, src, mq) }; None => { none } } }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit
      | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::Index | Expr::Try
      | Expr::FloatLit | Expr::CompField | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => {}
  }
  in_ : DInit = d_init_of(e, src, mq)
  match in_ {
    DInit::Made(ie, sc) => { d_made_elem_targ(ie, k, ta, decls, src, DModQ(me = mq.me, s = mq.s, n = mq.n, sc = sc, ar = mq.ar)) }
    DInit::NoInit => { none }
  }
}

## #1925 — the type argument `ta`, the `k`th, spelled by the result type of the generic call that made the value `e`, as that
## call gives it (`vec::new(u64, ar)` with `-> Vec(T)`: `u64`), found through copies, `ptr(v)` and `deref(p)`.
## `thru` says a pointer or an array element was passed on the way, where a method call's inference does not follow. `{0, 0}` for a
## value made in any other way, and for an argument that is no name.
DMadeTarg := struct { s : usize, n : usize, thru : bool }
d_made_targ := fn(e : ptr(Expr), k : usize, ta : DSpan, thru : bool, decls : rt::Vec, src : ptr(u8), mq : DModQ) -> DMadeTarg {
  none := DMadeTarg(s = 0, n = 0, thru = thru)
  match deref(e) {
    Expr::AddrOf(x) => { return d_made_targ(x, k, ta, true, decls, src, mq) }
    Expr::Deref(x) => { return d_made_targ(x, k, ta, true, decls, src, mq) }
    Expr::Unchecked(x) => { return d_made_targ(x, k, ta, thru, decls, src, mq) }
    Expr::Index(b, _ix) => { return d_made_elem_targ(b, k, ta, decls, src, mq) }
    Expr::Call(_cs, _cl, nargs, ah) => {
      mut i : usize = 0
      while i < rt::vec_len(decls) {
        d := deref(decl_at(Decl, rt::vec_get(decls, i)))
        rb := if d.is_fn and d.ret_tl != 0 { d_type_base_span(src, d.ret_ts, d.ret_tl) } else { DSpan(s = 0, n = 0) }
        if rb.n != 0 and lower_layout::typearg_at(src, rb.s, rb.n, k).s == ta.s {
          if d.arity != nargs { return none }
          mut p := d.params_head
          mut q := ah
          loop {
            match p {
              Some(pq) => {
                pm := deref(param_p(pq))
                match q {
                  Some(aq) => {
                    if str_at((src + pm.ts), pm.tl) == "type" and streq(src, pm.ns, pm.nl, ta.s, ta.n) {
                      vn := lower_ctx::var_name_span(deref(arg_p(aq)).e)
                      return DMadeTarg(s = vn.s, n = vn.n, thru = thru)
                    }
                    q = deref(arg_p(aq)).next
                  }
                  None => { return none }
                }
                p = pm.next
              }
              None => { return none }
            }
          }
        }
        i += 1
      }
      return none
    }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::StructLit
      | Expr::Field | Expr::EnumLit | Expr::StrLit | Expr::ArrayLit | Expr::Try
      | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Lambda | Expr::FnRef
      | Expr::Bitcast | Expr::Loop => {}
  }
  vn := lower_ctx::var_name_span(e)
  if vn.n == 0 { return none }
  mut c := mq.sc
  loop {
    match c {
      Some(cq) => {
        en := deref(cq)
        if streq(src, en.ns, en.nl, vn.s, vn.n) {
          if ast::local_type_span(src, en.ns, en.nl).n != 0 { return none }
          match en.init {
            Some(ie) => { return d_made_targ(ie, k, ta, thru, decls, src, DModQ(me = mq.me, s = mq.s, n = mq.n, sc = en.next, ar = mq.ar)) }
            None => { return none }
          }
        }
        c = en.next
      }
      None => { break }
    }
  }
  none
}

## #1925 — the call `iter(E)` for `E` whose base type is `tb`, `id` being the `iter` that takes it. When the
## place of `E` is known and its type's text carries the arguments `iter` takes as type parameters, they are
## written out, `iter(T, ptr(E))`: the call `E.iter()` stands for (Types §4.5), with nothing left to infer. An
## `iter` without type parameters gets the same receiver. `at_ptr`: the address of `E` is this pointer (`E` is
## `deref(p)`, or `E` itself is a pointer and `tb` what it points at). In any other case it is the method call,
## whose type arguments mono infers from the receiver or refuses; `None` when the receiver was reached through
## a pointer mono does not see through.
d_iterfor_call := fn(e : ptr(Expr), tb : DSpan, at_ptr : Option(ptr(Expr)), id : Decl, at : usize, mq : DModQ, decls : rt::Vec, src : ptr(u8), na : ptr(mut rt::Arena)) -> Option(ptr(Expr)) {
  ic := d_iterfor_callee(id, at, src, na)
  bare := parser::gnode(na, Arg(e = e, next = Option.None))
  implicit := Expr.Call(ic.s, ic.n, 1, Option.Some(bare))
  ev := lower_ctx::var_name_span(e)
  pb := d_pointee_base(decls, src, tb)
  ## the receiver as `iter` takes it: the address it was reached by, `E` itself when it already is a pointer,
  ## or the address of the name `E`
  mut rcv := e
  mut thru := false
  mut is_ptr := pb.s != tb.s
  match at_ptr { Some(p) => { rcv = p; thru = true; is_ptr = true }; None => {} }
  if not thru and ev.n == 0 {
    ## a field or a result: handed over as the value a by-value slot takes
    sv := d_self_param_base(src, id)
    if not id.is_generic or is_ptr or str_at((src + sv.s), sv.n) == "ptr" { return Option(ptr(Expr)).Some(parser::newnode(na, implicit)) }
  }
  else if not is_ptr { rcv = parser::newnode(na, Expr.AddrOf(e)) }
  if not id.is_generic {
    ## an `iter` with a `ptr(R)` slot takes the place's address (Types §4.5); a `ptr(mut R)` one stays the
    ## method call, whose receiver's mutability `sema` asks
    sb := d_self_param_base(src, id)
    if str_at((src + sb.s), sb.n) != "ptr" or pb.s != tb.s { return Option(ptr(Expr)).Some(parser::newnode(na, implicit)) }
    inner := d_type_arg0_span(src, sb.s, sb.n)
    if inner.n > 4 and str_at((src + inner.s), 4) == "mut " { return Option(ptr(Expr)).Some(parser::newnode(na, implicit)) }
    return Option(ptr(Expr)).Some(parser::newnode(na, Expr.Call(ic.s, ic.n, 1, Option.Some(parser::gnode(na, Arg(e = rcv, next = Option.None))))))
  }
  mut nt : usize = 0
  mut args : Option(ptr(mut Arg)) = Option.Some(parser::gnode(na, Arg(e = rcv, next = Option.None)))
  mut p := id.params_head
  mut slf := DSpan(s = 0, n = 0)
  loop {
    match p {
      Some(pq) => {
        pm := deref(param_p(pq))
        if str_at((src + pm.ts), pm.tl) == "type" { nt += 1 }
        else if slf.n == 0 { slf = d_idxop_self_base(decls, src, id) }
        else { return Option(ptr(Expr)).Some(parser::newnode(na, implicit)) }
        p = pm.next
      }
      None => { break }
    }
  }
  ## the receiver's type arguments are `iter`'s type parameters, in order; built last to first
  mut k := nt
  while k > 0 {
    k -= 1
    want := lower_layout::typearg_at(src, slf.s, slf.n, k)
    mut nm := DSpan(s = 0, n = 0)
    mut q := id.params_head
    mut qi : usize = 0
    loop {
      match q {
        Some(qq) => { qm := deref(param_p(qq)); if qi == k { nm = DSpan(s = qm.ns, n = qm.nl) } ; qi += 1; q = qm.next }
        None => { break }
      }
    }
    mut ta := lower_layout::typearg_at(src, pb.s, pb.n, k)
    if ta.n != 0 and not d_type_text_ours(decls, ta.s, mq.me) {
      mt := d_made_targ(if thru { rcv } else { e }, k, DSpan(s = ta.s, n = ta.n), thru, decls, src, mq)
      if mt.thru { ta.s = mt.s; ta.n = mt.n }
      if mt.thru and mt.n == 0 { return Option(ptr(Expr)).None }
    }
    if ta.n == 0 or not streq(src, want.s, want.n, nm.s, nm.n) or not d_type_text_ours(decls, ta.s, mq.me) { return Option(ptr(Expr)).Some(parser::newnode(na, implicit)) }
    pe := d_plain_elem(decls, src, DSpan(s = ta.s, n = ta.n))
    args = Option.Some(parser::gnode(na, Arg(e = parser::newnode(na, Expr.Var(pe.s, pe.n)), next = args)))
  }
  Option(ptr(Expr)).Some(parser::newnode(na, Expr.Call(ic.s, ic.n, nt + 1, args)))
}

## The receiver of `E.iter()` (`iter(E)`), a call with the method's type arguments left out; None for any
## other iterable.
d_iter_receiver := fn(e : ptr(Expr), src : ptr(u8)) -> Option(ptr(Expr)) {
  match deref(e) {
    Expr::Call(cs, cl, nargs, ah) => {
      if nargs != 1 or str_at((src + cs), cl) != "iter" { return Option(ptr(Expr)).None }
      match ah { Some(aq) => { Option(ptr(Expr)).Some(deref(arg_p(aq)).e) }; None => { Option(ptr(Expr)).None } }
    }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::StructLit | Expr::Field
      | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try
      | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef
      | Expr::Bitcast | Expr::Loop => { Option(ptr(Expr)).None }
  }
}

## The type `t` with aliases followed (Declarations §1.3) when that ends at a type the language has built in
## (`E := u32`: `u32`); `t` itself otherwise.
d_plain_elem := fn(decls : rt::Vec, src : ptr(u8), t : DSpan) -> DSpan {
  mut dv := decls
  u := lower_layout::targ_unalias(ptr(dv), src, t.s, t.n)
  if u.n != 0 and scalar_name(str_at((src + u.s), u.n)) { return DSpan(s = u.s, n = u.n) }
  t
}
scalar_name := fn(w : str) -> bool { word_name(w) or byte_name(w) or w == "u16" or w == "i16" or w == "bits16" or w == "u32" or w == "i32" or w == "bits32" }
word_name := fn(w : str) -> bool { w == "u64" or w == "i64" or w == "usize" or w == "isize" or w == "bits64" or w == "f64" }
byte_name := fn(w : str) -> bool { w == "u8" or w == "i8" or w == "bits8" }

## #1925 — does every back end know how far apart the elements lie that the `iter` `id` hands out, for a
## container of type `cb`? The library `Vec` packs them. What another container's `iter` returns may be a view of
## a `Vec` or of an array, and an array keeps elements narrower than a word, bytes aside, a word apart on x86_64
## (#1559): the view does not say which. So the element's type decides, with the aliases and brands followed and
## the container's type arguments put in; an element that is still unknown then counts as narrow.
d_iter_steps_known := fn(id : Decl, cb : DSpan, decls : rt::Vec, src : ptr(u8)) -> bool {
  if str_at((src + id.mod_start), id.mod_len) == "alloc__vec" { return true }
  mut dv := decls
  rt0 := lower_layout::sig_type_span(src, id.ret_ts, id.ret_tl)
  rb := lower_layout::targ_unalias(ptr(dv), src, rt0.s, rt0.n)
  ve := lower_layout::view_elem_span(src, rb.s, rb.n)
  mut el := DSpan(s = ve.s, n = ve.n)
  if el.n == 0 { return false }
  if id.is_generic {
    slf := d_idxop_self_base(decls, src, id)
    mut k : usize = 0
    loop {
      sa := lower_layout::typearg_at(src, slf.s, slf.n, k)
      if sa.n == 0 { break }
      if streq(src, sa.s, sa.n, el.s, el.n) { ca := lower_layout::typearg_at(src, cb.s, cb.n, k) ; el = DSpan(s = ca.s, n = ca.n) ; break }
      k += 1
    }
    if el.n == 0 { return false }
  }
  mut left : usize = 8
  while left > 0 {
    left -= 1
    u := lower_layout::targ_unalias(ptr(dv), src, el.s, el.n)
    b := lower_layout::brand_underlying(ptr(dv), src, u.s, u.n)
    el = DSpan(s = u.s, n = u.n)
    if b.n == 0 { break }
    el = DSpan(s = b.s, n = b.n)
  }
  w := str_at((src + el.s), el.n)
  if word_name(w) or byte_name(w) or w == "str" { return true }
  h := d_type_base_span(src, el.s, el.n)
  if str_at((src + h.s), h.n) == "ptr" or str_at((src + h.s), h.n) == "Slice" { return true }
  lower_layout::struct_decl_of(ptr(dv), src, h.s, h.n) >= 0
}
## What the pointer `x` reads when `e` is `deref(x)`, seen through `unchecked`; None for another expression.
d_deref_of := fn(e : ptr(Expr)) -> Option(ptr(Expr)) {
  match deref(e) {
    Expr::Deref(x) => { Option(ptr(Expr)).Some(x) }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit
      | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try
      | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef
      | Expr::Bitcast | Expr::Loop => { Option(ptr(Expr)).None }
  }
}

## Decide the FORM of one iterable-form `for` (Control Flow §6 CF-11, Stdlib appendix §2.4) and desugar it.
## An iterable that provides `next` is driven by it. One that provides `iter` and no `next` (a `Vec`, a
## program's own container) becomes `iter(E)`, the call `E.iter()` parses to: what it returns is walked —
## by the counted loop when it is a slice, by its `next` when it is an iterator (#1925; the counted loop
## read a `Vec` itself as a slice of words, whatever its element is). A loop this pass cannot decide stays as
## it was: over an iterable whose type is not resolved here, and over a container whose `iter` returns a view
## with elements of an unknown distance (`d_iter_steps_known`). Every range, array, slice, str view and array
## global stays too, and `sema` refuses a type that provides neither. A type that DOES provide `next` but in a
## shape this desugar cannot call is refused fail-loud: the counted loop is a measured wrong value for those.
d_iterfor_try := fn(s : ptr(mut Stmt), fns : usize, fnl : usize, flo0 : ptr(Expr), fb : Option(ptr(mut Stmt)), nx : Option(ptr(mut Stmt)), body : Option(ptr(mut Stmt)), ph : Option(ptr(mut Param)), mq : DModQ, decls : rt::Vec, src : ptr(u8), na : ptr(mut rt::Arena)) {
  mut rcv := flo0
  mut tb := d_expr_type_base(flo0, decls, src, body, ph, na, 0, mq)
  mut ni : usize = 0
  if tb.n != 0 { ni = d_iter_next_decl(decls, src, tb) }
  if ni == 0 {
    ## a written `v.iter()` is the same call, over the same receiver
    wr : Option(ptr(Expr)) = d_iter_receiver(flo0, src)
    match wr {
      Some(w) => { rcv = w; tb = d_expr_type_base(w, decls, src, body, ph, na, 0, mq) }
      None => {}
    }
  }
  mut at_ptr : Option(ptr(Expr)) = d_deref_of(rcv)
  if tb.n == 0 {
    tb = d_addr_target_base(rcv, decls, src, body, ph, na, 0, mq)
    if tb.n != 0 { at_ptr = Option(ptr(Expr)).Some(rcv) }
  }
  if tb.n == 0 { return }
  mut flo := flo0
  if ni == 0 {
    pb := d_pointee_base(decls, src, tb)
    ii := d_iter_iter_decl(decls, src, pb)
    if ii == 0 { return }
    id := deref(decl_at(Decl, rt::vec_get(decls, ii - 1)))
    ib := d_type_base_span(src, id.ret_ts, id.ret_tl)
    if ib.n != 0 { ni = d_iter_next_decl(decls, src, ib) }
    if ni == 0 and not d_iter_steps_known(id, pb, decls, src) { return }
    cc : Option(ptr(Expr)) = d_iterfor_call(rcv, tb, at_ptr, id, fns, mq, decls, src, na)
    mut ce := rcv
    match cc { Some(c) => { ce = c }; None => { return } }
    if ni == 0 {
      ## null-ok: a `for` with no upper bound is the iterable form, whose `hi` is a null Expr link (ast.al)
      deref(stmt_p(Stmt, s)) = Stmt.For(fns, fnl, ce, unchecked bitcast(ptr(Expr), 0), fb, nx)
      return
    }
    flo = ce
  }
  nd := deref(decl_at(Decl, rt::vec_get(decls, ni - 1)))
  if nd.is_generic {
    panic("selfhost: `for x in <iterator>` whose `next` is GENERIC (`next(K : type, …, in out self)`, e.g. `alloc::hashmap::HashMapIter`) is not lowered — the desugared call site carries no type arguments. Drive it explicitly: `loop { match next(K, V, it) { … } }`. [fail-loud guard: the counted slice loop walks the wrong count and yields raw words]")
  }
  rb := d_type_base_span(src, nd.ret_ts, nd.ret_tl)
  if rb.n == 0 or str_at((src + rb.s), rb.n) != "Option" {
    panic("selfhost: `for x in <iterator>` whose `next` does not return the prelude `Option(T)` is not lowered — Stdlib appendix §2.3 fixes `Some`/`None` as the optional shape this desugar matches on. Drive `next` explicitly. [fail-loud guard: never the counted slice loop]")
  }
  pay := d_type_arg0_span(src, nd.ret_ts, nd.ret_tl)
  if pay.n == 0 {
    panic("selfhost: `for x in <iterator>` whose `next` returns a bare `Option` with no type argument is not lowered — the loop variable has no payload type to bind. [fail-loud guard: never the counted slice loop]")
  }
  d_iterfor_rewrite(s, fns, fnl, flo, fb, nx, nd, pay.s, pay.n, src, na)
}

## ---- #987 — THE INDEX OPERATOR ON A LIBRARY AGGREGATE (Types §4.5 / OP-3, Stdlib appendix §6) ----
## `a[i]` ≡ `at(a, i)`, `a[i] = x` ≡ `index_set(a, i, x)` and `a[lo..hi]` ≡ `index_range(a, lo, hi)`,
## resolved by UFCS over the base's type. Arrays, slices and `str` are compiler-known and keep the
## built-in element access; a LIBRARY aggregate (`Vec(T)`) supplies its own three functions, so its
## index is rewritten here, once, on the shared AST, into exactly the UFCS call `a.at(i)` parses to
## (`Call(at, [a, i])`), and every back end receives an ordinary call. Without it the built-in access
## read and wrote the aggregate's own handle words (a silent wrong value) and `a[lo..hi]` viewed them.
## The base's type is resolved the way the iterable `for` resolves its iterable (`d_expr_type_base`); a
## base this cannot resolve keeps the built-in access, so the rewrite never fires on an array, a slice
## or a `str`, which name no `at`. The receiver's type arguments are inferred by the auto-ref UFCS
## step in the lowerer (`ufcs_autoref_targ`), or the call is refused there (Comptime §3.3).

## The SELF type's base name of an index-operator function: its first value parameter, seen through
## the scoped reference it takes the receiver by (`at`'s `v : ptr(Vec(T))` → `Vec`).
d_idxop_self_base := fn(decls : rt::Vec, src : ptr(u8), d : Decl) -> DSpan {
  sb := d_type_unalias(decls, src, d_self_param_base(src, d))
  d_pointee_base(decls, src, sb)
}

## Does the type named `[ts, ts+tn)` declare the index-operator function `name`?
d_idxop_provides := fn(decls : rt::Vec, src : ptr(u8), name : str, ts : usize, tn : usize) -> bool {
  mut i : usize = 0
  while i < rt::vec_len(decls) {
    d := deref(decl_at(Decl, rt::vec_get(decls, i)))
    if d.is_fn and d.name_len != 0 and str_at((src + d.name_start), d.name_len) == name {
      sb := d_idxop_self_base(decls, src, d)
      if sb.n != 0 and streq(src, sb.s, sb.n, ts, tn) { return true }
    }
    i = i + 1
  }
  false
}

## Is base `b` of an index a library aggregate that declares `name`?
d_idxop_base := fn(b : ptr(Expr), name : str, decls : rt::Vec, src : ptr(u8), body : Option(ptr(mut Stmt)), ph : Option(ptr(mut Param)), mq : DModQ, na : ptr(mut rt::Arena)) -> bool {
  tb := d_expr_type_base(b, decls, src, body, ph, na, 0, mq)
  if tb.n == 0 { return false }
  d_idxop_provides(decls, src, name, tb.s, tb.n)
}

## The call `name(a0, a1[, a2])` — the node a UFCS `a0.name(a1[, a2])` parses to.
d_idxop_call := fn(na : ptr(mut rt::Arena), src : ptr(u8), name : str, a0 : ptr(Expr), a1 : ptr(Expr), a2 : Option(ptr(Expr))) -> Expr {
  mut cl := 0
  ## unchecked-ok: a synthesized name is addressed relative to the source base, as `d_iterfor_rewrite` does.
  cs := d_iterfor_lit(na, unchecked bitcast(usize, src), name, ptr(cl))
  mut nargs : usize = 2
  mut tail : Option(ptr(mut Arg)) = Option.None
  match a2 {
    Some(x2) => { nargs = 3; tail = Option.Some(parser::gnode(na, Arg(e = x2, next = Option.None))) }
    None => {}
  }
  g1 := parser::gnode(na, Arg(e = a1, next = tail))
  g0 := parser::gnode(na, Arg(e = a0, next = Option.Some(g1)))
  Expr.Call(cs, cl, nargs, Option.Some(g0))
}

## Rewrite every library-aggregate index inside expression `e`, children first.
d_idxop_expr := fn(e : ptr(Expr), body : Option(ptr(mut Stmt)), ph : Option(ptr(mut Param)), mq : DModQ, decls : rt::Vec, src : ptr(u8), na : ptr(mut rt::Arena)) {
  ## null-ok: #1069 — an arm with a statement body, a bare `return` and an `if` without `else` carry a null expression (ast.al).
  if unchecked bitcast(usize, e) == 0 { return }
  match deref(e) {
    Expr::Index(b, ix) => {
      d_idxop_expr(b, body, ph, mq, decls, src, na)
      d_idxop_expr(ix, body, ph, mq, decls, src, na)
      if d_idxop_base(b, "at", decls, src, body, ph, mq, na) {
        ## Bound before the store. Since seed 0.3.0 a direct `deref(p) = f()` stores every word (#1237), so the
        ## binding is no longer required; collapsing it moves the compiler's own GAS and is a change of its own.
        ce := d_idxop_call(na, src, "at", b, ix, Option.None)
        ## unchecked-ok: the AST arena owns the node; the in-place rewrite is the d_lift_expr idiom.
        deref(unchecked bitcast(ptr(mut Expr), e)) = ce
      }
    }
    Expr::Slice(b, lo, hi) => {
      d_idxop_expr(b, body, ph, mq, decls, src, na)
      d_idxop_expr(lo, body, ph, mq, decls, src, na)
      d_idxop_expr(hi, body, ph, mq, decls, src, na)
      if d_idxop_base(b, "index_range", decls, src, body, ph, mq, na) {
        ## Bound before the store. Since seed 0.3.0 a direct `deref(p) = f()` stores every word (#1237), so the
        ## binding is no longer required; collapsing it moves the compiler's own GAS and is a change of its own.
        ce := d_idxop_call(na, src, "index_range", b, lo, Option.Some(hi))
        ## unchecked-ok: the AST arena owns the node; the in-place rewrite is the d_lift_expr idiom.
        deref(unchecked bitcast(ptr(mut Expr), e)) = ce
      }
    }
    Expr::Bin(op, l, r) => { d_idxop_expr(l, body, ph, mq, decls, src, na); d_idxop_expr(r, body, ph, mq, decls, src, na) }
    Expr::If(c, t, f) => { d_idxop_expr(c, body, ph, mq, decls, src, na); d_idxop_expr(t, body, ph, mq, decls, src, na); d_idxop_expr(f, body, ph, mq, decls, src, na) }
    Expr::Match(sc, ah) => { d_idxop_expr(sc, body, ph, mq, decls, src, na); d_idxop_arms(ah, d_expr_type_base(sc, decls, src, body, ph, na, 0, mq), body, ph, mq, decls, src, na) }
    Expr::Loop(lb) => { d_idxop_stmts(lb, body, ph, mq, decls, src, na) }
    Expr::Call(cs, cl, nn, ah) => { d_idxop_args(ah, body, ph, mq, decls, src, na) }
    Expr::StructLit(sns, snl, snn, sah) => { d_idxop_args(sah, body, ph, mq, decls, src, na) }
    Expr::EnumLit(ets, etl, evs, evl, enp, eah) => { d_idxop_args(eah, body, ph, mq, decls, src, na) }
    Expr::ArrayLit(an, aeh) => { d_idxop_args(aeh, body, ph, mq, decls, src, na) }
    Expr::Field(b, fs, fl) => { d_idxop_expr(b, body, ph, mq, decls, src, na) }
    Expr::AddrOf(p) => { d_idxop_expr(p, body, ph, mq, decls, src, na) }
    Expr::Deref(p) => { d_idxop_expr(p, body, ph, mq, decls, src, na) }
    Expr::Try(inner) => { d_idxop_expr(inner, body, ph, mq, decls, src, na) }
    Expr::Unchecked(inner) => { d_idxop_expr(inner, body, ph, mq, decls, src, na) }
    Expr::Bitcast(inner, bps, bpl) => { d_idxop_expr(inner, body, ph, mq, decls, src, na) }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::StrLit | Expr::FloatLit | Expr::CompField
      | Expr::Lambda | Expr::FnRef => {}
  }
}

## `d_idxop_expr` over an argument (or element / field initializer) list.
d_idxop_args := fn(ah : Option(ptr(mut Arg)), body : Option(ptr(mut Stmt)), ph : Option(ptr(mut Param)), mq : DModQ, decls : rt::Vec, src : ptr(u8), na : ptr(mut rt::Arena)) {
  mut g : Option(ptr(mut Arg)) = ah
  loop {
    match g {
      Some(gq) => { ga := deref(arg_p(gq)); d_idxop_expr(ga.e, body, ph, mq, decls, src, na); g = ga.next }
      None => { break }
    }
  }
}

## `d_idxop_stmts` across a match arm list: each arm's statements and its value, with the names the arm
## binds in scope. `stb` is the base type of the matched value.
d_idxop_arms := fn(ah : Option(ptr(mut Arm)), stb : DSpan, body : Option(ptr(mut Stmt)), ph : Option(ptr(mut Param)), mq : DModQ, decls : rt::Vec, src : ptr(u8), na : ptr(mut rt::Arena)) {
  mut arm : Option(ptr(mut Arm)) = ah
  loop {
    match arm {
      Some(armq) => {
        am := deref(arm_p(armq))
        amq := d_scope_with_arm(mq, am, stb, decls, src, na)
        d_idxop_stmts(am.body_stmts, body, ph, amq, decls, src, na)
        d_idxop_expr(am.body, body, ph, amq, decls, src, na)
        arm = am.next
      }
      None => { break }
    }
  }
}

## Rewrite every library-aggregate index in a statement list. `body`/`ph` stay the ENCLOSING
## FUNCTION's body and parameters, the scope a base is resolved in. An element WRITE `a[i] = x`
## becomes the statement `index_set(a, i, x)`, keeping its `next` link; a compound `a[i] += x` reads
## through `at` on its right-hand side (the parser spells it `a[i] = a[i] + x`).
d_idxop_stmts := fn(head : Option(ptr(mut Stmt)), body : Option(ptr(mut Stmt)), ph : Option(ptr(mut Param)), mq0 : DModQ, decls : rt::Vec, src : ptr(u8), na : ptr(mut rt::Arena)) {
  mut s : Option(ptr(mut Stmt)) = head
  mut mq := mq0
  loop {
    match s {
      Some(sq) => {
        ## read before the rewrite: a `for` becomes a binding and a loop, and the walk goes on past both
        nxt := stmt_next(sq)
        st := deref(stmt_p(Stmt, sq))
        match st {
          Stmt::IndexAssign(b, ix, v, nx) => {
            d_idxop_expr(b, body, ph, mq, decls, src, na)
            d_idxop_expr(ix, body, ph, mq, decls, src, na)
            d_idxop_expr(v, body, ph, mq, decls, src, na)
            if d_idxop_base(b, "index_set", decls, src, body, ph, mq, na) {
              ce := parser::newnode(na, d_idxop_call(na, src, "index_set", b, ix, Option.Some(v)))
              deref(stmt_p(Stmt, sq)) = Stmt.ExprStmt(ce, nx)
            }
          }
          Stmt::IndexFieldAssign(b, ix, fs, fl, v, nx) => {
            d_idxop_expr(ix, body, ph, mq, decls, src, na)
            d_idxop_expr(v, body, ph, mq, decls, src, na)
            ## `a[i].f = x` writes a field of the element in place; `at` returns the element by value
            ## and `index_set` writes a whole one, so neither is this write. Refuse rather than store
            ## into the aggregate's own handle words.
            if d_idxop_base(b, "at", decls, src, body, ph, mq, na) {
              panic("selfhost: `a[i].f = x` on a library aggregate (`Vec(T)`) is not lowered — `a[i]` is `at(a, i)`, a value, not a place (Types §4.5). Read the element, set the field, and write it back: `e := a[i]` then `a[i] = e`")
            }
          }
          Stmt::Assign(ns, nl, v, nx) => {
            d_idxop_expr(v, body, ph, mq, decls, src, na)
            if ast::assign_is_reassign(src, ns, nl) == false { mq = d_scope_with(mq, ns, nl, Option.Some(v), 0, 0) }
          }
          Stmt::Return(rv, nx) => { d_idxop_expr(rv, body, ph, mq, decls, src, na) }
          Stmt::ExprStmt(e, nx) => { d_idxop_expr(e, body, ph, mq, decls, src, na) }
          Stmt::DerefAssign(p, v, nx) => { d_idxop_expr(p, body, ph, mq, decls, src, na); d_idxop_expr(v, body, ph, mq, decls, src, na) }
          Stmt::FieldAssign(bns, bnl, fns, fnl, fv, nx) => { d_idxop_expr(fv, body, ph, mq, decls, src, na) }
          Stmt::FieldPathAssign(pl, fpv, nx) => { d_idxop_expr(fpv, body, ph, mq, decls, src, na) }
          Stmt::If(c, th, el, nx) => { d_idxop_expr(c, body, ph, mq, decls, src, na); d_idxop_stmts(th, body, ph, mq, decls, src, na); d_idxop_stmts(el, body, ph, mq, decls, src, na) }
          Stmt::While(c, wb, nx) => { d_idxop_expr(c, body, ph, mq, decls, src, na); d_idxop_stmts(wb, body, ph, mq, decls, src, na) }
          Stmt::For(fns, fnl, lo, hi, fb, nx) => {
            d_idxop_expr(lo, body, ph, mq, decls, src, na); d_idxop_expr(hi, body, ph, mq, decls, src, na)
            ## null-ok: the iterable form carries a null `hi` (ast.al)
            mut fe : Option(ptr(Expr)) = Option.None
            if unchecked bitcast(usize, hi) == 0 and d_elem_base(lo, decls, src, body, ph, na, 0, mq).n != 0 { fe = Option.Some(parser::newnode(na, Expr.Index(lo, lo))) }
            d_idxop_stmts(fb, body, ph, d_scope_with(mq, fns, fnl, fe, 0, 0), decls, src, na)
            ## null-ok: the iterable form carries a null `hi` (ast.al)
            if unchecked bitcast(usize, hi) == 0 { d_iterfor_try(sq, fns, fnl, lo, fb, nx, body, ph, mq, decls, src, na) }
          }
          Stmt::Loop(lb, nx) => { d_idxop_stmts(lb, body, ph, mq, decls, src, na) }
          Stmt::Unchecked(ub, nx) => { d_idxop_stmts(ub, body, ph, mq, decls, src, na) }
          Stmt::AllocWith(ae, ab, nx) => { d_idxop_stmts(ab, body, ph, mq, decls, src, na) }
          Stmt::Match(sc, ah, nx) => { d_idxop_expr(sc, body, ph, mq, decls, src, na); d_idxop_arms(ah, d_expr_type_base(sc, decls, src, body, ph, na, 0, mq), body, ph, mq, decls, src, na) }
          Stmt::CompIf(c, th, el, nx) => { d_idxop_stmts(th, body, ph, mq, decls, src, na); d_idxop_stmts(el, body, ph, mq, decls, src, na) }
          Stmt::CompFor(vs, vl, iv, cb, nx) => { d_idxop_stmts(cb, body, ph, mq, decls, src, na) }
          Stmt::CompForRange(vs, vl, lo, hi, rb, nx) => { d_idxop_stmts(rb, body, ph, mq, decls, src, na) }
          Stmt::CompMatch(sc, ah, nx) => { d_idxop_arms(ah, DSpan(s = 0, n = 0), body, ph, mq, decls, src, na) }
          Stmt::Break(bv, bl, nx) => { d_idxop_expr(bv, body, ph, mq, decls, src, na) }
          Stmt::Continue => {}
        }
        s = nxt
      }
      None => { break }
    }
  }
}

## Entry point, run beside `d_lift_lambdas` in each front-end path, so all four back ends receive the
## already-decided statement: choose the `for` FORM and rewrite the library-aggregate indexes of every
## function, once, on the shared AST. The formatter's path deliberately does NOT run it — `fmt` must
## reprint the author's `for` and `a[i]`.
d_desugar_iter_and_index := fn(decls : rt::Vec, na : ptr(mut rt::Arena), src : ptr(u8)) {
  mut sca := pass_arena()
  mut i : usize = 0
  while i < rt::vec_len(decls) {
    d := deref(decl_at(Decl, rt::vec_get(decls, i)))
    if d.is_fn {
      sca.off = 0
      mq := DModQ(me = d.name_start, s = d.mod_start, n = d.mod_len, sc = Option.None, ar = ptr(sca))
      d_idxop_stmts(d.body_stmts, d.body_stmts, d.params_head, mq, decls, src, na)
      d_idxop_expr(d.value, d.body_stmts, d.params_head, mq, decls, src, na)
    }
    i = i + 1
  }
}

## #1172 — an enum variant's payload named by a path (`A(m::S)`) has the whole path as its span. Only a path
## that leads to a struct, or straight to an enum, is laid out from it. Any other (an alias of an enum or of a
## view, a brand, a name that is not found) keeps the head segment, so the program is refused as before instead of being given a payload one
## word wide. With `twin` (aarch64, riscv64, wasm) so does a type with fields narrower than a word that share
## one: those emitters keep each field in a word of its own.
d_settle_payload_paths := fn(decls : rt::Vec, src : ptr(u8), twin : bool) {
  mut i : usize = 0
  while i < rt::vec_len(decls) {
    d := deref(decl_at(Decl, rt::vec_get(decls, i)))
    if d.kind == lower_layout::DECL_KIND_ENUM {
      mut f := d.fields_head
      loop {
        match f {
          Some(fq) => {
            fp := fld_p(fq)
            fd := deref(fp)
            hn := d_path_head_len(src, fd.ts, fd.tl)
            if fd.arity > 0 and hn < fd.tl and not d_payload_laid_out(decls, src, fd.ts, fd.tl, twin) { deref(fp).tl = hn }
            f = fd.next
          }
          None => { break }
        }
      }
    }
    i += 1
  }
}
## The length of the first segment of the path `[s, s+n)`; `n` for any other type.
d_path_head_len := fn(src : ptr(u8), s : usize, n : usize) -> usize {
  mut k : usize = 0
  while k + 1 < n {
    c := str_at((src + s + k), 1)
    if c == "(" or c == "[" { return n }
    if str_at((src + s + k), 2) == "::" { return k }
    if c == " " or c == "\n" or c == "\t" { return k }
    k += 1
  }
  n
}
d_payload_laid_out := fn(decls : rt::Vec, src : ptr(u8), s : usize, n : usize, twin : bool) -> bool {
  mut dv := decls
  bo : Option(u64) = lower_layout::type_name_decl(ptr(dv), src, s, n)
  match bo {
    Some(b) => {
      d := deref(decl_at(Decl, rt::vec_get(decls, usize(b))))
      if d.kind == lower_layout::DECL_KIND_STRUCT or d.kind == lower_layout::DECL_KIND_ENUM {
        ## an instance (its arguments follow the span) is laid out as its declaration is written, where a type
        ## parameter is one word
        if d.is_generic and not (not twin and d_targs_are_words(src, s, n)) { return d_fields_in_words(decls, src, d, true, 0) }
        return not twin or d_fields_in_words(decls, src, d, true, 0)
      }
    }
    None => { return false }
  }
  ## an alias of a struct; the variants of an enum are not found through one
  tn := lower_layout::type_name_own(ptr(dv), src, s, n)
  match tn {
    lower_layout::TypeName.Decl(i) => {
      a := deref(decl_at(Decl, rt::vec_get(decls, i)))
      a.kind == lower_layout::DECL_KIND_STRUCT and not a.is_generic and (not twin or d_fields_in_words(decls, src, a, true, 0))
    }
    lower_layout::TypeName.Path | lower_layout::TypeName.Free => { false }
  }
}
## Whether every type argument written after the type name `[s, s+n)` is a scalar of one word.
d_targs_are_words := fn(src : ptr(u8), s : usize, n : usize) -> bool {
  mut k : usize = 0
  loop {
    a := lower_layout::typearg_at(src, s, n, k)
    if a.n == 0 { return k != 0 }
    if not d_word_scalar(str_at((src + a.s), a.n)) { return false }
    k += 1
  }
  false
}
d_names_param := fn(ph : Option(ptr(mut Param)), src : ptr(u8), s : usize, n : usize) -> bool {
  mut p := ph
  loop { match p { Some(pq) => { pm := deref(param_p(pq)); if streq(src, pm.ns, pm.nl, s, n) { return true }; p = pm.next }; None => { break } } }
  false
}
d_word_scalar := fn(t : str) -> bool { t == "u64" or t == "i64" or t == "usize" or t == "isize" or t == "f64" }
## Whether every field of the struct or enum `d` has words of its own. `narrow`: a scalar narrower than a word
## counts when no field beside it is one too.
d_fields_in_words := fn(decls : rt::Vec, src : ptr(u8), d : Decl, narrow : bool, depth : usize) -> bool {
  if depth > 8 { return false }
  en := d.kind == lower_layout::DECL_KIND_ENUM
  mut before := false
  mut f := d.fields_head
  loop {
    match f {
      Some(fq) => {
        fd := deref(fld_p(fq))
        t := str_at((src + fd.ts), fd.tl)
        sub := t == "u8" or t == "i8" or t == "bool" or t == "u16" or t == "i16" or t == "u32" or t == "i32" or t == "f32" or t == "char"
        if sub {
          if not narrow or before or en and fd.arity > 1 { return false }
        } else if not (en and fd.arity == 0) {
          word := d_word_scalar(t) or t == "str" or fd.tl > 4 and str_at((src + fd.ts), 4) == "ptr("
          if en and fd.arity > 1 and not word { return false }
          if d_names_param(d.params_head, src, fd.ts, fd.tl) { return false }
          if not word and not d_type_in_words(decls, src, fd.ts, fd.tl, depth) { return false }
        }
        before = sub and not en
        f = fd.next
      }
      None => { break }
    }
  }
  true
}
d_type_in_words := fn(decls : rt::Vec, src : ptr(u8), s : usize, n : usize, depth : usize) -> bool {
  mut dv := decls
  h := lower_layout::base_type_name(src, s, n)
  bo : Option(u64) = lower_layout::type_name_decl(ptr(dv), src, h.s, h.n)
  match bo {
    Some(b) => {
      d := deref(decl_at(Decl, rt::vec_get(decls, usize(b))))
      (d.kind == lower_layout::DECL_KIND_STRUCT or d.kind == lower_layout::DECL_KIND_ENUM) and d_fields_in_words(decls, src, d, false, depth + 1)
    }
    None => { false }
  }
}

## Entry point: scan every fn decl (incl. synthetic ones appended during the walk — the loop re-reads
## the count) for lambdas. Require-typed aliases are not functions, but their inline predicate is an
## Expr::Lambda stored in `Decl.value`, so lift that value too. Reads decls the WORKING driver way
## (`decl_at` bitcast over `vec_get`).
d_lift_lambdas := fn(in out decls : rt::Vec, na : ptr(mut rt::Arena), tar : ptr(mut rt::Arena), src : ptr(u8)) {
  d_settle_payload_paths(decls, src, false)
  mut i : usize = 0
  while i < rt::vec_len(decls) {
    d := deref(decl_at(Decl, rt::vec_get(decls, i)))
    ## Most non-function declarations carry a Num(0) placeholder, so this is a no-op for them. A
    ## require alias carrying an inline predicate instead has a Lambda value and must be lifted before
    ## the function-only capture pass below.
    d_lift_expr(d.value, d.mod_start, d.mod_len, decls, na, tar)
    if d.is_fn {
      ## §5.5 step 2 (#1468): when this function declares its own `ptr(mut Arena)` parameter, that
      ## parameter IS the ambient allocator for the body — calls that elide get it injected directly.
      ## Step 1 (`alloc::with`) overrides step 2 inside its scope (the recursive walk's nesting).
      ## The tagged-pointer convention (bit 0 set) tells `d_elide_call` to inject the Var directly
      ## instead of wrapping it in AddrOf.
      mut s2amb : usize = 0
      s2k := d_arena_param_idx(decls, i, na, src)
      if s2k >= 0 {
        mut s2ph := d.params_head
        mut s2j : usize = 0
        loop {
          match s2ph {
            Some(s2phq) => {
              s2pm := deref(param_p(s2phq))
              if s2j == usize(s2k) {
                s2ve := parser::newnode(na, Expr.Var(s2pm.ns, s2pm.nl))
                ## unchecked-ok: tag the arena-linked Expr pointer with bit 0 for step 2 convention
                s2amb = unchecked bitcast(usize, s2ve) + 1
              }
              s2j = s2j + 1
              s2ph = s2pm.next
            }
            None => { break }
          }
        }
      }
      s2w := DAmbW(amb = s2amb, sure = false, ph = d.params_head, body = d.body_stmts, tail = d.value)
      d_elide_alloc_stmts(d.body_stmts, s2w, decls, na, src)
      ## §5.5 step 2 (#1468): when the function's body has a trailing return expression (d.value), that
      ## expression is NOT part of body_stmts — the parser stores it separately (parser.al line 6724).
      ## Walk it too: a call in `fn(a : ptr(mut Arena)) -> T { callee(x) }` is in d.value, not stmts.
      if s2amb != 0 { d_elide_alloc_expr(d.value, s2w, decls, na, src) }
      d_capture_pass(d.body_stmts, d.value, decls, na, d.params_head, src)
      d_lift_stmts(d.body_stmts, d.mod_start, d.mod_len, decls, na, tar)
    }
    i = i + 1
  }
}

## A fresh arena for what one lowering pass allocates for itself. The pass also gets `ptr(na)`, the arena of
## the tree, and must not get `na` again as its own: that parameter is by value, a copy (Functions §4.1), so
## the two would hand out the same bytes.
pass_arena := fn() -> rt::Arena {
  mut a := rt::Arena(base = 0, off = 0, cap = 0)
  rt::arena_init(a, 536870912)
  a
}

## Compile `src` to a complete runnable x86_64 GAS program in a fresh `StrBuf` allocated
## from `a`. Lexes into a token `Vec`, parses into a `Decl` `Vec`, emits the selected process
## entry wrapper (default `_start`, or the bounded ordinary custom-entry wrapper) followed by
## every function definition. The source byte base address + length are taken from `bytes(src)`
## (the parser/lower read literal + name spans relative to that base). The token + decl `Vec`s
## are allocated from `a` and freed before return; the returned `StrBuf` is the caller's to flush
## + free.
pub compile := fn(src : str, in out a : Arena) -> strbuf::StrBuf {
  base := unchecked bitcast(usize, src.ptr)
  srcb : ptr(u8) = rt::rec_at(base)
  ## Publish this buffer's extent BEFORE the lexer runs, so the shared `ast` source-recovery helpers
  ## (assignment form, compound operator, declared type, no-initializer form) and `parser`'s twin scan
  ## to the real end of the source rather than a fixed window past a name span. Zero admits no
  ## recovery, so a pipeline that forgets to publish fails closed instead of reading past the buffer.
  ast::set_src_extent(src.len)
  lower_layout::clear_spelling_modules()  ## #1734: one module, the published one names every type
  ## --- lex: source -> rt token store (the MIGRATED lexer lexrt, off alloc::vec) ---
  ## lexrt reads via `bytes(src)[i]` and writes each token as a 3-word arena record
  ## {kind,start,len} with its handle in an `rt::Vec` (the parser reads it via `tok_at`). The
  ## token arena is a self-contained mmap region (freed at process exit). Starts are 0-based
  ## offsets into `src`, matching `pc.src = base`.
  ## TWO SEPARATE LOCAL rt arenas. `tar` backs tokens + decl records + the GAS buffer (threaded as
  ## the `in out da` parse param). `na` backs the AST nodes, reached ONLY via `pc.arena = ptr(na)`.
  ## Both are LOCALS (so `ptr(na)` is a stable frame address — `ptr()` of an `in out` aggregate
  ## PARAM destabilizes when threaded through the deep parser recursion, a Stage-0 codegen bug that
  ## the rt::Arena migration surfaced; the stdlib Arena dodged it). They are SEPARATE so neither is
  ## aliased by two mutation paths at once (merging them — node_alloc via the ptr AND dnode via the
  ## in-out copyback — clobbers via the aggregate copyback). `a` (the old node-arena param) is unused.
  mut tar := rt::Arena(base = 0, off = 0, cap = 0)
  rt::arena_init(tar, 33554432)
  mut na := rt::Arena(base = 0, off = 0, cap = 0)
  rt::arena_init(na, 33554432)
  ## `rt::vec_push` does not grow — the cap must be reserved up front. The token count is bounded
  ## by the SOURCE BYTE COUNT (every token consumes ≥1 byte; whitespace yields none), and the decl
  ## count ≤ the token count, so `bs.len + 16` (the `+16` covers the trailing EOF token + slack) is
  ## a guaranteed-sufficient cap for both — the same input-sized reservation the StrBuf output uses.
  tcap := src.len + 16
  mut toks := rt::vec_cap(tar, tcap)
  ze := lexrt::lex_rt(src, 0, toks, tar)

  ## --- parse: rt tokens -> rt Decl-handle Vec (decls in `tar`, AST nodes in `na`) ---
  mut pc := PC(toks = ptr(toks), src = rt::rec_at(base), idx = 0, arena = ptr(na), nstr = 0, mod_s = 0, mod_l = 0, enums = unchecked bitcast(ptr(rt::Vec), 0))
  mut decls := rt::vec_cap(tar, tcap)
  ## tell the parser where THIS module starts in the shared buffer, so a parser-level located reject
  ## counts its line from the MODULE base, not from the base of a buffer that holds every ambient
  ## stdlib module ahead of it (parser.al `src_line_at` / `P_MOD_BASE`).
  parser::set_module_base(0)
  pr := parser::parse_program(pc, decls, tar)
  match pr {
    Result::Ok(n) => {}
    Result::Err(e) => { pek := d_perr_kind(e) ; d_parse_reject(pc, pek, 0, src.len, 0, 0, tar) }
  }

  ## --- lower: Vec(Decl) -> GAS ---
  ## The runnable wrapper: a `.global _start` that calls the entry `main` and turns its `%rax`
  ## result into the Linux `exit` syscall (number 60, code in `%rdi`). The entry's MANGLED
  ## label is `main__main` (the `main` fn in the `main` module — or in the implicit default
  ## module, which lower maps to the `main` prefix), so a single-source program still works.
  d_lift_lambdas(decls, ptr(na), ptr(tar), srcb)
  d_desugar_iter_and_index(decls, ptr(na), srcb)
  mut sb := strbuf::strbuf(tar, 4194304)
  ## Synthesize the `_start` → `main` wrapper ONLY when the program does not define its own `_start`
  ## (else the lower emits the user's `_start` as the ELF entry — a synthesized one would duplicate it).
  if d_has_start(decls, srcb) == false {
    strbuf::push_str(sb, ".global _start\n_start:\n  call main__main\n  movq %rax, %rdi\n  movq $60, %rax\n  syscall\n")
  }
  mut nl : usize = 0
  zdiag := lower::set_codegen_files(0, 0, 0, 0, 0)
  ca := pass_arena()
  lower::collect_program(ptr(decls), srcb, ptr(na), ca)
  ea := pass_arena()
  lower::emit_program(ptr(decls), sb, srcb, src.len, ptr(na), ea, nl, 0, false)
  sb = lower::peephole_gas(ptr(sb), tar)

  ## `tar` (tokens + decls + GAS buffer) and `na` (AST nodes) are freestanding mmap regions
  ## reclaimed at process exit; nothing to free here.
  sb
}

## Compile TWO modules into one runnable program — the first step of multi-module package
## assembly (port pass #7). This is the in-memory analogue of compiling two files;
## the module names are supplied by the DRIVER (in the real package model the name comes from
## the filename — MOD-4 — NOT in-source syntax). Module A is named `m0`, module B is named
## `main` (so its `main` fn is the `main__main` entry). The two names + two sources are
## concatenated into ONE buffer so every name/literal span stays relative to a SINGLE base (the
## lower resolves all spans off one base). Each module's source region is lexed + parsed with
## that module's name as the decl module tag, accumulating into ONE `Decl` `Vec`; a cross-module
## call `m0::f(…)` in module B mangles to `m0__f`, matching module A's `f` definition label
## (`<module>__<fn>`). Then the runnable `_start` + every fn definition is emitted into a fresh
## StrBuf (the caller's to flush + free). (Two-source-only for now to keep the argument-register
## budget — a str is two words; the general N-file form arrives with the package driver.)
pub compile_pair := fn(sa : str, sb_src : str, in out a : Arena) -> strbuf::StrBuf {
  ## One rt arena `tar` backs everything the lean runtime owns here — the source-concat buffer,
  ## both modules' token records, the decl handle Vec + records, AND the GAS output buffer
  ## (freestanding mmap, lazy, reclaimed at process exit). It is created FIRST so `bld`/`out`
  ## (rt::StrBuf) can reserve from it.
  mut tar := rt::Arena(base = 0, off = 0, cap = 0)
  rt::arena_init(tar, 33554432)
  ## A SEPARATE local rt arena for the AST nodes (kept distinct from `tar` to avoid aliasing it
  ## both via `pc.arena` and the `in out da` parse param). `pc.arena = ptr(na)`.
  mut na := rt::Arena(base = 0, off = 0, cap = 0)
  rt::arena_init(na, 33554432)
  ## --- build the single buffer: "m0" | "main" | sa | sb_src (names first, then sources) ---
  ## Keep the same source table as the file-backed path so lower diagnostics remain file-relative
  ## even when this in-memory two-module entry is used by an embedding caller.
  mut bld := strbuf::strbuf(tar, 1048576)
  mut name_start := rt::vec_cap(tar, 2)
  mut name_len := rt::vec_cap(tar, 2)
  mut src_off := rt::vec_cap(tar, 2)
  mut src_len := rt::vec_cap(tar, 2)
  la : usize = 2                  ## len("m0")
  lb : usize = 4                  ## len("main")
  lsa := sa.len
  lsb := sb_src.len
  rt::vec_push(name_start, strbuf::buf_len(bld))
  rt::vec_push(name_len, la)
  strbuf::push_str(bld, "m0")
  rt::vec_push(name_start, strbuf::buf_len(bld))
  rt::vec_push(name_len, lb)
  strbuf::push_str(bld, "main")
  rt::vec_push(src_off, strbuf::buf_len(bld))
  rt::vec_push(src_len, lsa)
  strbuf::push_str(bld, sa)
  rt::vec_push(src_off, strbuf::buf_len(bld))
  rt::vec_push(src_len, lsb)
  strbuf::push_str(bld, sb_src)
  base := unchecked bitcast(usize, strbuf::strbuf_base(bld))
  srcb : ptr(u8) = rt::rec_at(base)
  ## Publish this buffer's extent for the shared `ast` source recovery (`ast::set_src_extent`).
  ast::set_src_extent(strbuf::buf_len(bld))
  ## #1808: an in-memory module's name is given whole, one segment of the tree: no separators.
  mut seps := rt::vec_cap(tar, 1)
  lower_layout::set_spelling_modules(strbuf::strbuf_base(bld), ptr(name_start), ptr(name_len), ptr(src_off), ptr(src_len), ptr(seps))  ## #1734
  sa_off := la + lb               ## source A begins after the two names
  sb_off := la + lb + lsa         ## source B begins after source A
  ## --- module A: lex its region [sa_off, sa_off+lsa) with lexrt (base_off = sa_off → token
  ## starts are buffer-relative), parse with module-name span (0, la). ---
  ## Token/decl caps reserved from the SOURCE SIZE (rt::vec_push does not grow): per-module tokens
  ## ≤ that module's bytes; decls ≤ total tokens ≤ lsa+lsb. (+16 = EOF token + slack.)
  acap := lsa + 16
  bcap := lsb + 16
  dcap := lsa + lsb + 16
  mut rt_toksa := rt::vec_cap(tar, acap)
  za := lexrt::lex_rt(str_at(base + sa_off, lsa), sa_off, rt_toksa, tar)
  mut decls := rt::vec_cap(tar, dcap)
  mut pca := PC(toks = ptr(rt_toksa), src = rt::rec_at(base), idx = 0, arena = ptr(na), nstr = 0, mod_s = 0, mod_l = la, enums = unchecked bitcast(ptr(rt::Vec), 0))
  ## tell the parser where THIS module starts in the shared buffer, so a parser-level located reject
  ## counts its line from the MODULE base, not from the base of a buffer that holds every ambient
  ## stdlib module ahead of it (parser.al `src_line_at` / `P_MOD_BASE`).
  parser::set_module_base(sa_off)
  ra := parser::parse_program(pca, decls, tar)
  match ra { Result::Ok(n) => {}; Result::Err(e) => { pek := d_perr_kind(e) ; d_parse_reject(pca, pek, sa_off, lsa, 0, la, tar) } }
  ## --- module B: lex its region [sb_off, sb_off+lsb), parse with module-name span (la, lb).
  ## Thread the string-literal label counter (`nstr`) so the two modules' `.Lstr` labels are
  ## globally unique (otherwise both would start at 0 and collide if each had a literal).
  mut rt_toksb := rt::vec_cap(tar, bcap)
  zb := lexrt::lex_rt(str_at(base + sb_off, lsb), sb_off, rt_toksb, tar)
  mut pcb := PC(toks = ptr(rt_toksb), src = rt::rec_at(base), idx = 0, arena = ptr(na), nstr = pca.nstr, mod_s = la, mod_l = lb, enums = unchecked bitcast(ptr(rt::Vec), 0))
  ## tell the parser where THIS module starts in the shared buffer, so a parser-level located reject
  ## counts its line from the MODULE base, not from the base of a buffer that holds every ambient
  ## stdlib module ahead of it (parser.al `src_line_at` / `P_MOD_BASE`).
  parser::set_module_base(sb_off)
  rb := parser::parse_program(pcb, decls, tar)
  match rb { Result::Ok(n) => {}; Result::Err(e) => { pek := d_perr_kind(e) ; d_parse_reject(pcb, pek, sb_off, lsb, la, lb, tar) } }
  ## --- emit the runnable program ---
  mut gas := strbuf::strbuf(tar, 4194304)
  strbuf::push_str(gas, ".global _start\n_start:\n  call main__main\n  movq %rax, %rdi\n  movq $60, %rax\n  syscall\n")
  mut nl : usize = 0
  zdiag := lower::set_codegen_files(unchecked bitcast(usize, ptr(name_start)), unchecked bitcast(usize, ptr(name_len)), unchecked bitcast(usize, ptr(src_off)), unchecked bitcast(usize, ptr(src_len)), 2)
  ca := pass_arena()
  lower::collect_program(ptr(decls), srcb, ptr(na), ca)
  ea := pass_arena()
  lower::emit_program(ptr(decls), gas, srcb, strbuf::buf_len(bld), ptr(na), ea, nl, 0, false)
  gas = lower::peephole_gas(ptr(gas), tar)
  ## discharge the working containers (the buffer is freed AFTER emit, which read spans off it).
  ## The rt token arena `tar` is a freestanding mmap region reclaimed at process exit.
  bfree := strbuf::strbuf_free(bld)
  gas
}

## Compile N modules into one runnable program — the general form of `compile_pair`
## (port pass #7; the real package model is N files, MOD-4). `names` and `srcs`
## are parallel `Vec(str)` (module k is `names[k]` with source `srcs[k]`); the LAST module's
## `main` fn is the entry (`main__main`). Every name + every source is concatenated into ONE
## buffer so all name/literal spans stay relative to a SINGLE base (the lower resolves all
## spans off one base). Each module's source region is lexed + parsed with that module's name
## as the decl tag, accumulating into ONE `Decl` `Vec`; the string-literal label counter
## (`nstr`) is threaded across modules so `.Lstr` labels are globally unique. A cross-module
## call `mK::f(…)` mangles to `mK__f`, matching module K's `f` definition label. The returned
## StrBuf is the caller's to flush + free. This is the in-memory analogue of compiling N files
## (the file-I/O layer that reads sources off disk is a thin wrapper that fills the two Vecs).
pub compile_program := fn(names : ptr(rt::Vec), srcs : ptr(rt::Vec), in out a : Arena) -> strbuf::StrBuf {
  n := rt::vec_len(deref(names))
  ## One rt arena `tar` backs the rt::StrBuf source-concat + output buffers AND the token/decl
  ## records (created first so the buffers can reserve from it; mmap is lazy). The N-file path
  ## emits the whole program's GAS, so size generously.
  mut tar := rt::Arena(base = 0, off = 0, cap = 0)
  rt::arena_init(tar, 134217728)
  mut na := rt::Arena(base = 0, off = 0, cap = 0)
  rt::arena_init(na, 134217728)
  mut bld := strbuf::strbuf(tar, 8388608)
  ## per-module layout bookkeeping, recorded as the name/source bytes are appended
  mut name_start := rt::vec_cap(tar, n)
  mut name_len := rt::vec_cap(tar, n)
  mut src_off := rt::vec_cap(tar, n)
  mut src_len := rt::vec_cap(tar, n)
  ## --- append all module NAMES first (so each name span precedes the source bytes) ---
  mut k : usize = 0
  while k < n {
    nm := rt::svec_str_get(deref(names), k)
    rt::vec_push(name_start, strbuf::buf_len(bld))
    rt::vec_push(name_len, nm.len)
    strbuf::push_str(bld, nm)
    k += 1
  }
  ## --- then append all module SOURCES ---
  k = 0
  while k < n {
    s := rt::svec_str_get(deref(srcs), k)
    rt::vec_push(src_off, strbuf::buf_len(bld))
    rt::vec_push(src_len, s.len)
    strbuf::push_str(bld, s)
    k += 1
  }
  base := unchecked bitcast(usize, strbuf::strbuf_base(bld))
  srcb : ptr(u8) = rt::rec_at(base)
  ## Publish this buffer's extent for the shared `ast` source recovery (`ast::set_src_extent`).
  ast::set_src_extent(strbuf::buf_len(bld))
  ## #1808: an in-memory module's name is given whole, one segment of the tree: no separators.
  mut seps := rt::vec_cap(tar, 1)
  lower_layout::set_spelling_modules(strbuf::strbuf_base(bld), ptr(name_start), ptr(name_len), ptr(src_off), ptr(src_len), ptr(seps))  ## #1734
  ## --- lex + parse each module's region into ONE rt Decl-handle Vec, threading nstr (all token
  ## records + the shared decls handle Vec + records live in `tar`, created above). ---
  ## Caps reserved from source size (rt::vec_push does not grow): decls ≤ total tokens ≤ total
  ## buffer bytes; per-module tokens ≤ that module's `slen`. (+16 = EOF token + slack.)
  dcap := strbuf::buf_len(bld) + 16
  mut decls := rt::vec_cap(tar, dcap)
  mut nstr : usize = 0
  k = 0
  while k < n {
    soff := rt::vec_get(src_off, k)
    slen := rt::vec_get(src_len, k)
    tcap := slen + 16
    mut rt_toks := rt::vec_cap(tar, tcap)
    zt := lexrt::lex_rt(str_at(base + soff, slen), soff, rt_toks, tar)
    mut pc := PC(toks = ptr(rt_toks), src = rt::rec_at(base), idx = 0, arena = ptr(na), nstr = nstr, mod_s = rt::vec_get(name_start, k), mod_l = rt::vec_get(name_len, k), enums = unchecked bitcast(ptr(rt::Vec), 0))
    ## tell the parser where THIS module starts in the shared buffer, so a parser-level located reject
    ## counts its line from the MODULE base, not from the base of a buffer that holds every ambient
    ## stdlib module ahead of it (parser.al `src_line_at` / `P_MOD_BASE`).
    parser::set_module_base(soff)
    pr := parser::parse_program(pc, decls, tar)
    match pr { Result::Ok(c) => {}; Result::Err(e) => { pek := d_perr_kind(e) ; pmns := rt::vec_get(name_start, k) ; pmnl := rt::vec_get(name_len, k) ; d_parse_reject(pc, pek, soff, slen, pmns, pmnl, tar) } }
    nstr = pc.nstr
    k += 1
  }
  d_lift_lambdas(decls, ptr(na), ptr(tar), srcb)
  d_desugar_iter_and_index(decls, ptr(na), srcb)
  ## --- emit the runnable program (bld stays alive: emit reads spans off its base) ---
  mut gas := strbuf::strbuf(tar, 16777216)
  strbuf::push_str(gas, ".global _start\n_start:\n  call main__main\n  movq %rax, %rdi\n  movq $60, %rax\n  syscall\n")
  mut nl : usize = 0
  zdiag := lower::set_codegen_files(unchecked bitcast(usize, ptr(name_start)), unchecked bitcast(usize, ptr(name_len)), unchecked bitcast(usize, ptr(src_off)), unchecked bitcast(usize, ptr(src_len)), n)
  ca := pass_arena()
  lower::collect_program(ptr(decls), srcb, ptr(na), ca)
  ea := pass_arena()
  lower::emit_program(ptr(decls), gas, srcb, strbuf::buf_len(bld), ptr(na), ea, nl, 0, false)
  gas = lower::peephole_gas(ptr(gas), tar)
  ## The file-table vectors (name/src offsets) + buffers live in the rt arena `tar`, reclaimed in
  ## bulk at process exit — nothing to free per-vector.
  gas
}

## Derive the leaf module name from a file path: the basename with a trailing `.al` stripped
## (`"…/lexer.al"` → `"lexer"`). The result is a sub-slice of `p` (no allocation). The
## package module path is assembled by `push_module_name`, which additionally strips the package's
## `source_dir` marker before joining nested path components.
module_name := fn(p : str) -> str {
  n := p.len
  ## absolute byte base of the path str ({ptr,len}); reads use the spec byte view `bytes(p)[i]`,
  ## the result is a `str_at(base+start, len)` VIEW (avoids the `p[start..end]` range-slice, which
  ## the lean self-host parser does not yet handle — and str_at lowers identically under both).
  pb := p.ptr
  ## start = one past the last '/'
  mut start : usize = 0
  mut i : usize = 0
  while i < n {
    c := bytes(p)[i]
    if c == 47 { start = i + 1 }   ## '/'
    i += 1
  }
  ## end = n - 3 if the name ends in ".al", else n
  mut end := n
  if n >= start + 3 {
    if bytes(p)[n - 3] == 46 and bytes(p)[n - 2] == 97 and bytes(p)[n - 1] == 108 {
      end = n - 3   ## ".al"
    }
  }
  str_at(pb + start, end - start)
}

## Manifest §6 — is `p` the package-ROOT file? (its basename is exactly `package.al`, i.e. its module
## STEM is `package`). `package.al` is the ANONYMOUS package-root module: BOTH the manifest and, for a
## single-file package, the whole program. It reaches a compile list only when the root file IS the
## program — every package's own `package.al` is excluded from its module list (`cli::list_al_in_dir`),
## so a multi-module package (the compiler's own build included) never has one. Its declarations are
## ROOT-LEVEL and emit UNPREFIXED (Modules §6.1).
d_is_root_path := fn(p : str) -> bool {
  nm := module_name(p)
  return nm == "package"
}

## Write the `__` that joins two path segments of a module identity, recording where it starts.
d_push_sep := fn(in out bld : strbuf::StrBuf, in out seps : rt::Vec) {
  kv := rt::vec_push(seps, strbuf::buf_len(bld))
  ks := strbuf::push_str(bld, "__")
}

## Push module `p`'s NAME into the concat buffer `bld`. A path under a `/lib/` directory (the shipped
## ambient stdlib) is named by its lib-RELATIVE path with `/` → `__` and a trailing `.al` stripped —
## so `…/lib/std/io.al` becomes module `std__io`, whose `write` definition emits the label
## `std__io__write` that a `std::io::write` call mangle to. Package source files use their path under
## `source_dir`: `…/src/geometry/vec.al` becomes `geometry__vec`, matching the source path
## `geometry::vec` and the spec's `::`→`__` symbol rule. Flat/direct files retain basename behavior.
## (Caller records the byte count via a buffer delta.)
## #1808: `seps` records the buffer offset of every `__` written for a path separator (reserve
## `d_path_seps(p)` slots). That is the module tree (Modules §1, §6.6): the identity alone cannot say
## whether `p___q` is `p_/q.al` or `p/_q.al`, or whether `a__b` is `a/b.al` or the single file `a__b.al`;
## the path can. The offsets ascend as the names are appended, so `lower_layout` searches them.
pub push_module_name := fn(in out bld : strbuf::StrBuf, p : str, in out seps : rt::Vec) {
  ## Modules §8 — a DEPENDENCY's module is named under its ALIAS: `<alias>__<path under the dep's
  ## source dir>`, so `…/dep/src/math.al` reached as `d` becomes `d__math` and a call spelled
  ## `d::math::answer()` mangles onto it. Check this FIRST: a dependency directory may legally
  ## contain a `lib/` directory, which belongs to the dependency rather than the ambient stdlib.
  dpfx := dep_root_prefix(p)
  if dpfx != 0 {
    kal := strbuf::push_str(bld, str_at(DEP_ALIAS_S, DEP_ALIAS_N))
    d_push_sep(bld, seps)
    mut de := p.len
    if de >= dpfx + 3 and bytes(p)[de - 3] == 46 and bytes(p)[de - 2] == 97 and bytes(p)[de - 1] == 108 { de = de - 3 }
    mut dj := dpfx
    while dj < de {
      c := bytes(p)[dj]
      if c == 47 { d_push_sep(bld, seps) }
      else { kd2 := strbuf::push_byte(bld, c) }
      dj += 1
    }
    return
  }

  ## find the LAST "/lib/" in the path
  mut q := -1
  mut i : usize = 0
  while i + 5 <= p.len {
    if bytes(p)[i] == 47 and bytes(p)[i + 1] == 108 and bytes(p)[i + 2] == 105 and bytes(p)[i + 3] == 98 and bytes(p)[i + 4] == 47 { q = i64(i) }
    i += 1
  }
  if q < 0 {
    ## Prefer the manifest-provided source root. This covers arbitrary `source_dir` values and
    ## flat packages (`source_dir = "."`) where the path has no `/src/` marker. The root is a
    ## pointer/length context set by the CLI immediately after package discovery.
    mut s : usize = 0
    mut found_root := false
    if MODULE_ROOT_N != 0 and p.len > MODULE_ROOT_N and str_at(unchecked bitcast(usize, p.ptr), MODULE_ROOT_N) == str_at(MODULE_ROOT_P, MODULE_ROOT_N) and bytes(p)[MODULE_ROOT_N] == 47 {
      s = MODULE_ROOT_N + 1
      found_root = true
    }
    ## Direct/non-package builds have no manifest context. Locate the conventional source_dir
    ## marker in both absolute (`…/src/…`) and relative (`src/…`) paths for those callers.
    mut i : usize = 0
    while found_root == false and i + 5 <= p.len {
      if bytes(p)[i] == 47 and bytes(p)[i + 1] == 115 and bytes(p)[i + 2] == 114 and bytes(p)[i + 3] == 99 and bytes(p)[i + 4] == 47 {
        s = i + 5
        found_root = true
      }
      i += 1
    }
    if found_root == false and p.len >= 4 and str_at(unchecked bitcast(usize, p.ptr), 4) == "src/" {
      s = 4
      found_root = true
    }
    if found_root {
      mut e := p.len
      if e >= s + 3 and bytes(p)[e - 3] == 46 and bytes(p)[e - 2] == 97 and bytes(p)[e - 1] == 108 { e = e - 3 }
      mut j := s
      while j < e {
        c := bytes(p)[j]
        if c == 47 { d_push_sep(bld, seps) }
        else { k2 := strbuf::push_byte(bld, c) }
        j += 1
      }
    } else {
      nm := module_name(p)
      ks := strbuf::push_str(bld, nm)
    }
  } else {
    mut s := usize(q) + 5             ## just past "/lib/"
    mut e := p.len
    if e >= s + 3 and bytes(p)[e - 3] == 46 and bytes(p)[e - 2] == 97 and bytes(p)[e - 1] == 108 { e = e - 3 }   ## strip ".al"
    mut j := s
    while j < e {
      c := bytes(p)[j]
      if c == 47 { d_push_sep(bld, seps) }   ## '/' → "__"
      else { kb := strbuf::push_byte(bld, c) }
      j += 1
    }
  }
}

## spec#192 (owner decision 2026-11-25; Modules §1 / MOD-17 once the pin moves, refused until then by
## the latent-gap rule) — a scanned source file or directory whose stem maps to a module path segment
## must have a stem that is an identifier (Grammar §2.2) and is not a keyword or a reserved word
## (Grammar §2.3). The word list is §2.3's own (`lexrt::word_kind`): its keyword block (which includes
## `in`) and the reserved `async` / `await`. The contextual-only `out`, `scoped` and `is` are ordinary
## identifiers outside their positions; MOD-18 (Modules §1; pinned spec 1.15.0) makes a
## contextual-keyword stem ill-formed as well, so they are refused by the rule with their own reason.

## Grammar §2.2 — `ident ::= ident-start { ident-cont }`, ASCII in v1, and the lone `_` is not one.
d_stem_is_ident := fn(s : str) -> bool {
  if s.len == 0 { return false }
  if s.len == 1 and bytes(s)[0] == 95 { return false }
  mut i : usize = 0
  while i < s.len {
    c := bytes(s)[i]
    letter := (c >= 65 and c <= 90) or (c >= 97 and c <= 122) or c == 95
    digit := c >= 48 and c <= 57
    if letter == false and digit == false { return false }
    if i == 0 and digit { return false }
    i += 1
  }
  true
}

## The refusal of spec#192 for one compile list (newline-joined paths). Empty when every scanned path
## is well-formed, else the located diagnostic for the first offender: the path of the file or
## directory whose stem is not an identifier, then the reason. The segments are read off the module
## identity `push_module_name` builds — the one mapping from a path to its module path — split at the
## `seps` it records, so the check judges exactly the segments the module tree uses. The root file of
## a manifest-less invocation and `package.al` are excluded from the scan (Tooling §4, Manifest §3.8),
## so they are not judged: their stem names no module.
pub module_stem_refusal := fn(in out a : rt::Arena, paths : str) -> str {
  ## unchecked-ok: a `str_at` view of one line of `paths` needs its byte base (the `module_name` idiom).
  pb := paths.ptr
  mut seg : usize = 0
  mut si : usize = 0
  while si <= paths.len {
    mut isnl := true
    if si < paths.len { isnl = bytes(paths)[si] == 10 }
    if isnl and si > seg {
      p := str_at(pb + seg, si - seg)
      if d_is_root_path(p) == false and d_is_bare_root_path(p) == false {
        msg := d_path_stem_refusal(a, p)
        if msg.len != 0 { return msg }
      }
    }
    if isnl { seg = si + 1 }
    si += 1
  }
  ""
}

## `module_stem_refusal` for one path `p`.
d_path_stem_refusal := fn(in out a : rt::Arena, p : str) -> str {
  scap := d_path_seps(p)
  mut seps := rt::vec_cap(a, scap)
  mut bld := strbuf::strbuf(a, p.len * 2 + 256)
  push_module_name(bld, p, seps)
  ## unchecked-ok: a `str_at` view of one segment of the identity just built in `bld`.
  nb := unchecked bitcast(usize, strbuf::strbuf_base(bld))
  nlen := strbuf::buf_len(bld)
  m := rt::vec_len(seps) + 1
  mut j : usize = 0
  mut start : usize = 0
  while j < m {
    mut end := nlen
    if j + 1 < m { end = rt::vec_get(seps, j) }
    s := str_at(nb + start, end - start)
    is_ident := d_stem_is_ident(s)
    mut word := WordKind.Plain
    if is_ident { word = lexrt::word_kind(s) }
    mut refused := is_ident == false
    match word {
      WordKind::Plain => { refused = is_ident == false }
      WordKind::Prefix => { refused = true }
      WordKind::Keyword => { refused = true }
      WordKind::Contextual => { refused = true }
    }
    if refused {
      ## Segment `j` of `m` is the path component `m - 1 - j` places before the last: the file's stem
      ## for the last segment, an enclosing directory before it. Cut `p` at that component's end.
      mut cut := p.len
      mut up := m - 1 - j
      while up > 0 and cut > 0 {
        cut -= 1
        if bytes(p)[cut] == 47 { up -= 1 }
      }
      mut out := strbuf::strbuf(a, p.len + s.len + 256)
      ## unchecked-ok: a `str_at` view of the prefix of `p` that names the offending file or directory.
      pfx := str_at(unchecked bitcast(usize, p.ptr), cut)
      k0 := strbuf::push_str(out, pfx)
      if j + 1 < m {
        k1 := strbuf::push_str(out, ": this directory maps to the module path segment `")
      } else {
        k1 := strbuf::push_str(out, ": this file maps to the module path segment `")
      }
      k2 := strbuf::push_str(out, s)
      match word {
        WordKind::Plain => { k3 := strbuf::push_str(out, "`, which is not an identifier (Modules §1, spec#192)") }
        WordKind::Prefix | WordKind::Keyword => {
          k3 := strbuf::push_str(out, "`, which is a keyword or a reserved word (Grammar §2.3), not an identifier (Modules §1, spec#192)")
        }
        WordKind::Contextual => {
          k3 := strbuf::push_str(out, "`, a contextual keyword (Grammar §2.3), which is not a legal module stem (Modules §1, MOD-18)")
        }
      }
      ## unchecked-ok: the message is a `str` view of the arena-owned buffer `out`.
      ob := unchecked bitcast(usize, strbuf::strbuf_base(out))
      return str_at(ob, strbuf::buf_len(out))
    }
    start = end + 2
    j += 1
  }
  ""
}

## The separators `push_module_name` can record for the path `p`: each stands for a `/` of it, and a
## dependency's alias adds one more.
d_path_seps := fn(p : str) -> usize {
  mut c : usize = 1
  mut i : usize = 0
  while i < p.len {
    if bytes(p)[i] == 47 { c += 1 }
    i += 1
  }
  c
}

## `d_path_seps` over every path in `pv`.
d_sep_cap := fn(pv : rt::Vec) -> usize {
  n := rt::vec_len(pv)
  mut c : usize = 1
  mut k : usize = 0
  while k < n {
    c += d_path_seps(rt::svec_str_get(pv, k))
    k += 1
  }
  c
}

## Issue #655 — the PROVENANCE question `sema` used to answer by spelling. `push_module_name` above
## reaches a module's name through exactly three branches: a resolved path DEPENDENCY (named under
## its alias), the ambient stdlib shipped under a `/lib/` directory, and this package's own source
## tree. The first two are the modules `check` deliberately TRUSTS — separately built and verified —
## and the third is the code under check. That distinction lives HERE, in the branch the name was
## built from; the `__` that ends up in `std__io` is a CONSEQUENCE of it, not the fact itself, and a
## nested package submodule (`src/lower/place.al` → `lower__place`) carries the same consequence
## without being a library at all. Keep the two tests adjacent so the classes cannot drift apart.
d_path_is_trusted_lib := fn(in out a : rt::Arena, p : str, stdlib_root : str) -> bool {
  if dep_root_prefix(p) != 0 { return true }
  d_path_is_ambient_lib(a, p, stdlib_root)
}

## The ONE stdlib root: the directory the import resolver loads every ambient module from
## (`cli::lib_dir`, beside the running compiler), lexically normalized so `<root>/target/../lib` and
## `<root>/lib` are one directory. Empty when it cannot be located; then nothing is ambient.
d_stdlib_root := fn(in out a : rt::Arena) -> str {
  ## bind before forwarding: an inline str-returning call as a str argument drops its length
  ldir := cli::lib_dir(a)
  if ldir.len == 0 { return ldir }
  cli::normalize_path(a, ldir)
}

## The AMBIENT stdlib alone: a file under `stdlib_root` (`d_stdlib_root`), never a dependency (whose
## alias may spell the same mangled name: alias `alloc` with `src/vec.al` is `alloc__vec` too).
## #987 / #655 — identity comes from WHERE the file is, never from how its path is spelled: a user
## file at `<anything>/lib/alloc__vec.al` listed on a direct build is named `alloc__vec` by
## `push_module_name`'s `/lib/` branch, but it is not the standard library and is neither trusted by
## `check` nor completed by lower. A path that does not normalize under the root (a relative
## spelling of the real stdlib, say) fails closed: checked, and never completed.
d_path_is_ambient_lib := fn(in out a : rt::Arena, p : str, stdlib_root : str) -> bool {
  if dep_root_prefix(p) != 0 { return false }
  if stdlib_root.len == 0 { return false }
  np := cli::normalize_path(a, p)
  if np.len <= stdlib_root.len + 1 { return false }
  if str_at(unchecked bitcast(usize, np.ptr), stdlib_root.len) != stdlib_root { return false }
  if bytes(np)[stdlib_root.len] != 47 { return false }
  ## …and a file INSIDE the package's own source root is the package's own code, wherever it sits.
  ## Trusting it would let anyone switch the type checker off for part of their own package, and it
  ## would take `src/lib/thing.al` (`test/package/dep_lib_nested`) out of the checked set.
  not d_path_under_module_root(p)
}

## Publish those modules' NAME SPANS to sema, in the same pointer/length shape as the root-module and
## package-module publications beside it. Membership is an exact `(mod_start, mod_len)` integer pair —
## the very pair the parser stamps on every `Decl` of that module — so the checker compares identities
## rather than re-reading a name. Always called on a path that builds a module table, including when
## the table holds no library module at all: `sema::set_lib_modules` records that it was PUBLISHED,
## which is a different answer from "nothing was published" and is what lets the fallback stay exact.
d_publish_lib_modules := fn(pv : rt::Vec, mod_start : rt::Vec, mod_len : rt::Vec, in out tar : rt::Arena) {
  lib := d_module_spans(pv, mod_start, mod_len, tar, false)
  ksl := sema::set_lib_modules(lib.base, lib.n)
  ## #987 — and the AMBIENT stdlib's spans alone to lower_layout, which asks whether a declaration IS the
  ## standard library's module rather than whether its module mangles to the same text (a package's
  ## own `src/alloc__vec.al` is `alloc__vec` too, Modules §6.6).
  amb := d_module_spans(pv, mod_start, mod_len, tar, true)
  lower_layout::set_stdlib_modules(amb.base, amb.n)
  lower_layout::set_trusted_modules(lib.base, lib.n)   ## #2285
}

## A `(mod_start, mod_len)` word-pair table in `tar`: `base` and its word count `n`.
DModSpans := struct { base : usize, n : usize }

## The name spans of the trusted modules (`ambient_only`: of the ambient stdlib alone).
d_module_spans := fn(pv : rt::Vec, mod_start : rt::Vec, mod_len : rt::Vec, in out tar : rt::Arena, ambient_only : bool) -> DModSpans {
  n := rt::vec_len(pv)
  base := rt::bump(tar, n * 2 * 8 + 8)
  tbl := unchecked bitcast(ptr(mut u8), base)
  root := d_stdlib_root(tar)
  mut c : usize = 0
  mut k : usize = 0
  while k < n {
    p := rt::svec_str_get(pv, k)
    mut keep := d_path_is_trusted_lib(tar, p, root)
    if ambient_only {
      keep = d_path_is_ambient_lib(tar, p, root)
    }
    if keep {
      rt::rec_set(tbl, c, rt::vec_get(mod_start, k))
      rt::rec_set(tbl, c + 1, rt::vec_get(mod_len, k))
      c += 2
    }
    k += 1
  }
  DModSpans(base = base, n = c)
}

## Publish the manifest's module source root for the following compile/check/test call. The CLI keeps
## the owning arena alive for the whole command, so storing the pointer/length avoids inventing a
## second path metadata channel alongside the newline-joined source list.
mut MODULE_ROOT_P : usize = 0
mut MODULE_ROOT_N : usize = 0
## `MODULE_ROOT` is also populated for bare nested file lists (TOOL-14), so a
## non-empty root alone does not mean that the CLI selected a package manifest.
## `set_dep_roots` is package-only, including dependency-free packages; retain
## that distinction for TOOL-15's manifest-handle bridge.
mut MODULE_PACKAGE_CONTEXT : bool = false
pub set_module_root := fn(p : usize, n : usize) -> i64 {
  MODULE_ROOT_P = p
  MODULE_ROOT_N = n
  0
}

## Tooling §4 (spec `b4e7979`, `spec/120-tooling.md:404`-`:408`) — a manifest-LESS invocation
## synthesizes the default `Package` with **the first listed file as the root module**, and that root
## file is **excluded from module-path scanning, exactly as a manifest file is (Manifest §3.8), so it
## is not also a module by its own stem**. Without this the root file was named by its stem, which made
## it a SIBLING of the other listed files instead of their ancestor: a listed file's legal down-tree
## use of a root declaration was not a down-tree use (Modules §3), and the root's declarations were
## addressable through a module path that must not exist (#516). The CLI publishes that one path here;
## `d_is_bare_root_path` is the driver-side twin of the `package.al` predicate `d_is_root_path`, so both
## root spellings reach the SAME anonymous-root handling. Empty for every package command, so a
## manifest build is untouched. TOOL-11's artifact base is a separate fact and still the file's stem.
mut BARE_ROOT_P : usize = 0
mut BARE_ROOT_N : usize = 0
pub set_bare_root_file := fn(p : usize, n : usize) -> i64 {
  BARE_ROOT_P = p
  BARE_ROOT_N = n
  0
}

d_is_bare_root_path := fn(p : str) -> bool {
  if BARE_ROOT_N == 0 { return false }
  if p.len != BARE_ROOT_N { return false }
  return str_at(unchecked bitcast(usize, p.ptr), p.len) == str_at(BARE_ROOT_P, BARE_ROOT_N)
}

## TOOL-6 — the lower's span order is the order of declaration-module ranges, not the raw CLI path
## order: a package root, manifest-owned synthetic declarations, and a manifest-triggered ambient module
## can all add ranges of their own. Publish the exact newline-joined path for each range so the CLI does
## not guess attribution from a span index. The pointer stays live in the compile arena until the process
## exits, which is the lifetime of the returned GAS and the split linker call.
mut EMISSION_PATHS_P : usize = 0
mut EMISSION_PATHS_N : usize = 0
pub emission_paths_ptr := fn() -> usize { return EMISSION_PATHS_P }
pub emission_paths_len := fn() -> usize { return EMISSION_PATHS_N }

## The driver resolves a package's declaration path before emission; the CLI consumes this exact
## linker spelling after compilation and before invoking `as`/`ld`. Empty means the compatibility
## `_start` path, which is synthesized for the compiler's own package and other default-entry builds.
mut ENTRY_SYMBOL_P : usize = 0
mut ENTRY_SYMBOL_N : usize = 0
pub resolved_entry_symbol := fn() -> str { return str_at(ENTRY_SYMBOL_P, ENTRY_SYMBOL_N) }

## TOOL-15 — the CLI deliberately keeps `package.al` out of the module path list, because it is
## configuration input rather than an ordinary source file in the current plumbing.  The handle is
## nevertheless an ordinary private value to the package.  Keep the bridge here, at the file-driver
## boundary: read the root manifest, recover its binding/version data, and materialize a private const
## Package-shaped value in each module owned by THIS package.  Dependencies receive no such declaration.
## The materialized aggregate is a const StructLit, so lower's existing const-field fold reads it and
## `global_needs_storage` emits neither a data label nor a linker symbol.
mut MANIFEST_HAS : bool = false
mut MANIFEST_BIND_P : usize = 0
mut MANIFEST_BIND_N : usize = 0
mut MANIFEST_BIND_S : usize = 0
## The `Package` head of the binding's value, in the shared buffer.
mut MANIFEST_VALUE_S : usize = 0
mut MANIFEST_BIND_PUB : bool = false
mut MANIFEST_VERSION_S : usize = 0
mut MANIFEST_VERSION_N : usize = 0
mut MANIFEST_TYPE_S : usize = 0
mut MANIFEST_TYPE_N : usize = 0
mut MANIFEST_FIELD_S : usize = 0
mut MANIFEST_FIELD_N : usize = 0
mut MANIFEST_FIELD_STRIDE : usize = 0
mut MANIFEST_FIELD_TS : usize = 0
mut MANIFEST_FIELD_TL : usize = 0
mut MANIFEST_CHILD_P : usize = 0
mut MANIFEST_CHILD_N : usize = 0

d_manifest_ws := fn(c : str) -> bool {
  c == " " or c == "\n" or c == "\t" or c == "\r"
}

d_manifest_ident := fn(c : str) -> bool {
  b := bytes(c)[0]
  (b >= 48 and b <= 57) or (b >= 65 and b <= 90) or (b >= 97 and b <= 122) or b == 95
}

## Skip whitespace and the manifest's `#`/`##` comments.  This is intentionally only the small
## source scan needed to locate the one binding and its required `version` scalar; the CLI remains the
## owner of the complete configuration schema and target/dependency evaluation.
d_manifest_skip := fn(s : str, from : usize) -> usize {
  mut p := from
  mut again := true
  while again and p < s.len {
    while p < s.len and d_manifest_ws(str_at(unchecked bitcast(usize, s.ptr) + p, 1)) { p += 1 }
    if p < s.len and bytes(s)[p] == 35 {
      while p < s.len and bytes(s)[p] != 10 { p += 1 }
    } else { again = false }
  }
  p
}

## Recover the manifest binding and its `version = "…"` value.  Spans are rebased to the driver's
## shared source buffer, so the synthetic AST can use the real literal bytes without copying or
## changing the parser/AST surface.  A malformed/non-Package manifest simply contributes no handle;
## the existing CLI config path remains responsible for rejecting that manifest.
d_manifest_scan := fn(s : str, soff : usize) {
  MANIFEST_HAS = false
  MANIFEST_BIND_P = 0
  MANIFEST_BIND_N = 0
  MANIFEST_BIND_S = 0
  MANIFEST_BIND_PUB = false
  MANIFEST_VERSION_S = 0
  MANIFEST_VERSION_N = 0
  MANIFEST_CHILD_P = 0
  MANIFEST_CHILD_N = 0
  base := unchecked bitcast(usize, s.ptr)
  mut p := d_manifest_skip(s, 0)
  if p + 3 <= s.len and str_at(base + p, 3) == "pub" {
    if p + 3 == s.len or not d_manifest_ident(str_at(base + p + 3, 1)) {
      MANIFEST_BIND_PUB = true
      p = d_manifest_skip(s, p + 3)
    }
  }
  ns := p
  while p < s.len and d_manifest_ident(str_at(base + p, 1)) { p += 1 }
  if p == ns { return }
  nl := p - ns
  p = d_manifest_skip(s, p)
  if p + 2 > s.len or str_at(base + p, 2) != ":=" { return }
  p = d_manifest_skip(s, p + 2)
  if p + 7 > s.len or str_at(base + p, 7) != "Package" { return }
  if p + 7 < s.len and d_manifest_ident(str_at(base + p + 7, 1)) { return }
  MANIFEST_HAS = true
  MANIFEST_BIND_P = base + ns
  MANIFEST_BIND_N = nl
  MANIFEST_BIND_S = soff + ns
  MANIFEST_VALUE_S = soff + p
  mut i := p + 7
  while i + 7 <= s.len {
    mut ok := true
    mut j : usize = 0
    while j < 7 { if bytes(s)[i + j] != bytes("version")[j] { ok = false } ; j += 1 }
    if ok {
      mut q := i + 7
      if i > 0 and d_manifest_ident(str_at(base + i - 1, 1)) { ok = false }
      if q < s.len and d_manifest_ident(str_at(base + q, 1)) { ok = false }
      q = d_manifest_skip(s, q)
      if ok and q < s.len and bytes(s)[q] == 61 {
        q = d_manifest_skip(s, q + 1)
        if q < s.len and bytes(s)[q] == 34 {
          mut e := q + 1
          while e < s.len and bytes(s)[e] != 34 { e += 1 }
          if e < s.len {
            MANIFEST_VERSION_S = soff + q + 1
            MANIFEST_VERSION_N = e - (q + 1)
            return
          }
        }
      }
    }
    i += 1
  }
}

## The driver-side existence probe is optional: unlike read_file_into it must not turn a normal
## non-package/file-list invocation into a missing-source panic while looking for a manifest.
d_manifest_exists := fn(in out a : rt::Arena, path : str) -> bool {
  mut pb := strbuf::strbuf(a, path.len + 16)
  k0 := strbuf::push_str(pb, path)
  k1 := strbuf::push_byte(pb, 0)
  fd := rt::sys_open(2, unchecked bitcast(usize, strbuf::strbuf_base(pb)), 0, 0)
  if fd < 0 { return false }
  cc := rt::sys_close(3, unchecked bitcast(usize, fd))
  true
}

## Find the manifest corresponding to the published package source root.  `source_dir = "."` puts
## it inside the module root; all other layouts put it in that root's parent.  The two candidates also
## cover relative and absolute paths without requiring a second path-normalisation implementation.
d_manifest_path := fn(in out a : rt::Arena) -> str {
  if MODULE_PACKAGE_CONTEXT == false or MODULE_ROOT_N == 0 { return str_at(0, 0) }
  root := str_at(MODULE_ROOT_P, MODULE_ROOT_N)
  mut b := strbuf::strbuf(a, root.len + 32)
  if root == "." {
    k0 := strbuf::push_str(b, "package.al")
  } else {
    k1 := strbuf::push_str(b, root)
    k2 := strbuf::push_str(b, "/package.al")
  }
  cand := str_at(b.data, b.len)
  if d_manifest_exists(a, cand) { return cand }
  mut last := 0
  mut seen := false
  mut i : usize = 0
  while i < root.len { if bytes(root)[i] == 47 { last = i ; seen = true } ; i += 1 }
  mut p := strbuf::strbuf(a, root.len + 32)
  if seen {
    k3 := strbuf::push_str(p, str_at(unchecked bitcast(usize, root.ptr), last))
    k4 := strbuf::push_str(p, "/package.al")
  } else {
    k5 := strbuf::push_str(p, "package.al")
  }
  parent := str_at(p.data, p.len)
  if d_manifest_exists(a, parent) { return parent }
  str_at(0, 0)
}

## A package root is now ordinary source, but package-aware ambient discovery deliberately excludes
## bare single-file prelude triggers.  Preserve that package rule for the one root call that needs
## `lib/base/process.al`: scan the root itself, then construct only that exact module path.  Calling
## the full single-file resolver here would pull its entire prelude closure and overflow its bounded
## result buffer on a manifest containing the compiler's own declarations.
d_manifest_root_process := fn(in out a : rt::Arena, manifest : str) -> str {
  if manifest.len == 0 { return str_at(0, 0) }
  mut scan := strbuf::strbuf(a, 16777216)
  n := read_file_into(scan, a, manifest)
  src := str_at(scan.data, n)
  mut i : usize = 0
  mut found := false
  while i < n and found == false {
    c := bytes(src)[i]
    ## Skip Alatyr line comments before looking for a bare call.
    if c == 35 and i + 1 < n and bytes(src)[i + 1] == 35 {
      i += 2
      while i < n and bytes(src)[i] != 10 { i += 1 }
    } else if c == 34 {
      ## Skip string literals, including the only escape form relevant to this scan.
      i += 1
      while i < n and bytes(src)[i] != 34 {
        if bytes(src)[i] == 92 and i + 1 < n { i += 2 } else { i += 1 }
      }
      if i < n { i += 1 }
    } else if c == 101 and i + 4 <= n and str_at(unchecked bitcast(usize, src.ptr) + i, 4) == "exit" {
      mut before_ok := true
      if i != 0 { b := bytes(src)[i - 1] ; before_ok = not ((b >= 48 and b <= 57) or (b >= 65 and b <= 90) or (b >= 97 and b <= 122) or b == 95) }
      mut after := i + 4
      if after < n { b2 := bytes(src)[after] ; if (b2 >= 48 and b2 <= 57) or (b2 >= 65 and b2 <= 90) or (b2 >= 97 and b2 <= 122) or b2 == 95 { before_ok = false } }
      while before_ok and after < n and (bytes(src)[after] == 32 or bytes(src)[after] == 9 or bytes(src)[after] == 10 or bytes(src)[after] == 13) { after += 1 }
      if before_ok and after < n and bytes(src)[after] == 40 { found = true } else { i += 1 }
    } else {
      i += 1
    }
  }
  if found == false { return str_at(0, 0) }
  ldir := cli::lib_dir(a)
  if ldir.len == 0 { return str_at(0, 0) }
  mut p := strbuf::strbuf(a, ldir.len + 32)
  k0 := strbuf::push_str(p, ldir)
  k1 := strbuf::push_str(p, "/base/process.al")
  str_at(p.data, p.len)
}

## Recognize the shipped process module by MODULE PATH, not by one spelling of the filesystem prefix.
## Package ambient discovery can hand us either an absolute `/…/lib/base/process.al` or a relative
## `lib/base/process.al`; both are the same module and must occupy one slot in `pv`.
d_manifest_is_base_process_path := fn(p : str) -> bool {
  if module_name(p) != "process" { return false }
  mut i : usize = 0
  while i + 10 <= p.len {
    if str_at(unchecked bitcast(usize, p.ptr) + i, 10) == "/lib/base/" { return true }
    i += 1
  }
  if p.len >= 10 and str_at(unchecked bitcast(usize, p.ptr), 10) == "lib/base/" { return true }
  false
}

d_manifest_has_base_process := fn(pv : rt::Vec) -> bool {
  mut k : usize = 0
  while k < rt::vec_len(pv) {
    if d_manifest_is_base_process_path(rt::svec_str_get(pv, k)) { return true }
    k += 1
  }
  false
}

## Is `p` one of the consuming package's source modules?  Dependency rows and ambient `/lib/` files
## are explicitly excluded; a private root handle must not leak into either namespace.
d_manifest_package_path := fn(p : str) -> bool {
  if MODULE_ROOT_N == 0 { return false }
  ## A direct single-file invocation may put package.al itself in `pv`.  The manifest
  ## is already parsed as the program's anonymous root; injecting the private handle
  ## into that same AST would duplicate every root declaration (including ambient
  ## `base__assert`) and is not the manifest-handle seam.
  if d_is_root_path(p) { return false }
  if dep_root_prefix(p) != 0 { return false }
  mut lib := false
  mut i : usize = 0
  while i + 5 <= p.len {
    if bytes(p)[i] == 47 and str_at(unchecked bitcast(usize, p.ptr) + i, 5) == "/lib/" { lib = true }
    i += 1
  }
  if lib { return false }
  d_path_under_module_root(p)
}

## Is `p` a file INSIDE the published module source root — the package under compilation's own tree?
## Extracted from `d_manifest_package_path` above so the one location fact has one implementation:
## #655's library/provenance test needs the same question asked WITHOUT that predicate's `/lib/`
## exclusion, and two copies of a path prefix rule is how the two classes drift apart.
d_path_under_module_root := fn(p : str) -> bool {
  if MODULE_ROOT_N == 0 { return false }
  root := str_at(MODULE_ROOT_P, MODULE_ROOT_N)
  if root == "." {
    ## A flat package's own discovery paths are `./…`; dependency paths retain their `../…` or
    ## absolute spelling.  The old unconditional true admitted an unaliased path dependency.
    if p.len < 2 or str_at(unchecked bitcast(usize, p.ptr), 2) != "./" { return false }
    return true
  }
  if p.len <= MODULE_ROOT_N { return false }
  if str_at(unchecked bitcast(usize, p.ptr), MODULE_ROOT_N) != root { return false }
  bytes(p)[MODULE_ROOT_N] == 47
}

## Is `p` an ordinary module owned by the consuming package, including the anonymous
## package root itself?  The root is intentionally excluded from d_manifest_package_path:
## that predicate is also the child-module detector, where `package.al` must never look like
## a `<source_dir>/<handle>.al` child.  Once package.al is parsed as the root module, however,
## the existing TOOL-15 synthetic handle and field rewrite must cover it too.
d_manifest_owned_path := fn(p : str) -> bool {
  if d_is_root_path(p) { return true }
  d_manifest_package_path(p)
}

## A root child module is a direct `<source_dir>/<handle>.al` file.  The child path itself is kept
## for the required two-sided duplicate diagnostic.
d_manifest_find_child := fn(pv : rt::Vec) -> bool {
  if MANIFEST_HAS == false or MANIFEST_BIND_N == 0 { return false }
  mut k : usize = 0
  mut found := false
  while k < rt::vec_len(pv) and found == false {
    p := rt::svec_str_get(pv, k)
    if d_manifest_package_path(p) {
      root := str_at(MODULE_ROOT_P, MODULE_ROOT_N)
      mut rs : usize = 0
      if root != "." { rs = MODULE_ROOT_N + 1 }
      if root == "." and p.len >= 2 and str_at(unchecked bitcast(usize, p.ptr), 2) == "./" { rs = 2 }
      if rs < p.len {
        rem := p.len - rs
        if rem == MANIFEST_BIND_N + 3 and bytes(p)[p.len - 3] == 46 and bytes(p)[p.len - 2] == 97 and bytes(p)[p.len - 1] == 108 {
          mut same := true
          mut i : usize = 0
          while i < MANIFEST_BIND_N { if bytes(p)[rs + i] != bytes(str_at(MANIFEST_BIND_P, MANIFEST_BIND_N))[i] { same = false } ; i += 1 }
          if same {
            MANIFEST_CHILD_P = unchecked bitcast(usize, p.ptr)
            MANIFEST_CHILD_N = p.len
            found = true
          }
        }
      }
    }
    k += 1
  }
  found
}

## Render a Config-stage `pub` rejection.  The build path calls the same renderer and then aborts;
## `check` prints it and returns its normal rejection code.
d_manifest_pub_diag := fn(in out a : rt::Arena, manifest : str) {
  ## issue #426 — STREAMED to fd 2, not assembled in a fixed `StrBuf`. `manifest` is the path the
  ## user typed, so the message has no compiler-side bound; measured on the parent, a 611-character
  ## manifest path overflowed the 512-byte buffer and `rt::sb_byte`'s `panic` printed
  ## `rt: StrBuf overflow` in place of the config diagnostic. Same bytes, same order, no cap.
  k0 := rt::fd_str(2, "alatyr: config: manifest binding '")
  k1 := rt::fd_str(2, str_at(MANIFEST_BIND_P, MANIFEST_BIND_N))
  k2 := rt::fd_str(2, "' must be private; `pub` is not allowed on a Package handle in ")
  k3 := rt::fd_str(2, manifest)
  k4 := rt::fd_str(2, "\n")
}

## Render the Semantic duplicate without pretending the child file was an AST declaration.  Both
## spellings are named because the source-side module table is otherwise invisible to sema.
d_manifest_duplicate_diag := fn(in out a : rt::Arena, manifest : str) {
  ## issue #426 — STREAMED to fd 2 for the same reason as `d_manifest_pub_diag`: this message names
  ## the manifest path AND the conflicting child module's path, so two user-chosen paths decide its
  ## length and the 768-byte buffer was a wall, not a bound.
  k0 := rt::fd_str(2, "alatyr: check: semantic duplicate name: manifest declaration '")
  k1 := rt::fd_str(2, str_at(MANIFEST_BIND_P, MANIFEST_BIND_N))
  k2 := rt::fd_str(2, "' in ")
  k3 := rt::fd_str(2, manifest)
  k4 := rt::fd_str(2, " conflicts with child module ")
  k5 := rt::fd_str(2, str_at(MANIFEST_CHILD_P, MANIFEST_CHILD_N))
  k6 := rt::fd_str(2, "\n")
}

## Add the internal `Package { version : str }` type and one private const handle for a package-owned
## module.  The type name is deliberately reserved and never appears in user source; only the handle
## name from the manifest is source-visible.  Repeating the const in each root module is what lets the
## existing lower/sema module resolver enforce dependency invisibility without changing `lower.al`.
d_manifest_ast_alloc := fn(in out a : rt::Arena, sz : usize) -> usize {
  rem := a.off % 8
  mut aligned := a.off
  if rem != 0 { aligned = a.off + (8 - rem) }
  if aligned + sz > a.cap { panic("TOOL-15: AST arena overflow") }
  a.off = aligned + sz
  aligned
}

d_manifest_field_node := fn(in out a : rt::Arena, val : FieldDecl) -> ptr(mut FieldDecl) {
  h := d_manifest_ast_alloc(a, 96)
  p := unchecked bitcast(ptr(mut FieldDecl), unchecked bitcast(usize, a.base) + h)
  deref(p) = val
  p
}

d_manifest_decl_node := fn(in out a : rt::Arena, d : Decl) -> usize {
  s := rt::bump(a, size(Decl))
  p : ptr(mut Decl) = unchecked bitcast(ptr(mut Decl), s)
  deref(p) = d
  s
}

d_manifest_module_decls := fn(pv : rt::Vec, name_start : rt::Vec, name_len : rt::Vec, in out decls : rt::Vec, in out na : rt::Arena, in out tar : rt::Arena, in out nstr : usize) {
  if MANIFEST_HAS == false or MANIFEST_VERSION_N == 0 { return }
  mut k : usize = 0
  while k < rt::vec_len(pv) {
    p := rt::svec_str_get(pv, k)
    if d_manifest_owned_path(p) {
      ms := rt::vec_get(name_start, k)
      ml := rt::vec_get(name_len, k)
      ## Field-name rodata labels are keyed by the absolute name span.  Give every
      ## synthetic declaration its own copy of `version`, while keeping the first
      ## copy as the canonical text used by the source-AST rewrite probe.
      fns := MANIFEST_FIELD_S + k * MANIFEST_FIELD_STRIDE
      fd := d_manifest_field_node(na, FieldDecl(ns = fns, nl = MANIFEST_FIELD_N, arity = 0, next = Option.None, ts = MANIFEST_FIELD_TS, tl = MANIFEST_FIELD_TL, wsize = 1))
      td := Decl(name_start = MANIFEST_TYPE_S, name_len = MANIFEST_TYPE_N, value = unchecked bitcast(ptr(Expr), 0), is_fn = false, kind = 2, arity = 0, is_generic = false, params_head = Option.None, body_stmts = Option.None, fields_head = Option.Some(fd), ret_ts = 0, ret_tl = 0, mod_start = ms, mod_len = ml, when_cond = unchecked bitcast(ptr(Expr), 0), alias_ts = 0, alias_tl = 0)
      th := d_manifest_decl_node(tar, td)
      rt::vec_push(decls, th)
      lit := parser::newnode(ptr(na), Expr.StrLit(MANIFEST_VERSION_S, MANIFEST_VERSION_N, nstr, 0, 0))
      nstr += 1
      ah := parser::gnode(ptr(na), Arg(e = lit, next = Option.None))
      value := parser::newnode(ptr(na), Expr.StructLit(MANIFEST_TYPE_S, MANIFEST_TYPE_N, 1, Option.Some(ah)))
      ad := Decl(name_start = MANIFEST_BIND_S, name_len = MANIFEST_BIND_N, value = value, is_fn = false, kind = 0, arity = 0, is_generic = false, params_head = Option.None, body_stmts = Option.None, fields_head = Option.None, ret_ts = 0, ret_tl = 0, mod_start = ms, mod_len = ml, when_cond = unchecked bitcast(ptr(Expr), 0), alias_ts = 0, alias_tl = 0)
      ahd := d_manifest_decl_node(tar, ad)
      rt::vec_push(decls, ahd)
    }
    k += 1
  }
}

## #2280 / Comptime §9.2 — a declaration whose `when` guard is false is absent, so it takes no part in name
## resolution. One that stands beside an active declaration of its name in its module (a type, a constant or a
## function per target) leaves the list here: before the parser's name tables are filled from PASS 1, and
## before any pass looks a name up in PASS 2. A lookup before the emitter's own guard fold took the first of
## the two, and its layout. An excluded declaration with no such companion stays for the checks that name it.
## `wasm`: the text backend folds `target.arch` for no v1 architecture (`wat::wat_target_arch`).
d_guard_false := fn(d : Decl, src : ptr(u8), wasm : bool) -> bool {
  if not ir::expr_present(d.when_cond) { return false }
  if wasm { return lower_layout::target_guard_fold(d.when_cond, src, wat::wat_target_arch(), lower::ctfold::target_os_name()) == 0 }
  sema::guard_is_false(d, src)
}
d_has_active_twin := fn(decls : rt::Vec, i : usize, src : ptr(u8), wasm : bool) -> bool {
  d := deref(decl_at(Decl, rt::vec_get(decls, i)))
  if d.kind == lower_layout::DECL_KIND_TEST { return false }   ## its name is a description
  mut j : usize = 0
  while j < rt::vec_len(decls) {
    o := deref(decl_at(Decl, rt::vec_get(decls, j)))
    if j != i and o.kind != lower_layout::DECL_KIND_TEST and d_mod_seg_eq(src, o.name_start, o.name_len, d.name_start, d.name_len)
       and d_mod_seg_eq(src, o.mod_start, o.mod_len, d.mod_start, d.mod_len) and not d_guard_false(o, src, wasm) { return true }
    j += 1
  }
  false
}
d_drop_excluded_twins := fn(in out decls : rt::Vec, src : ptr(u8), wasm : bool) {
  mut i : usize = 0
  while i < rt::vec_len(decls) {
    d := deref(decl_at(Decl, rt::vec_get(decls, i)))
    if d_guard_false(d, src, wasm) and d_has_active_twin(decls, i, src, wasm) {
      mut j := i + 1
      while j < rt::vec_len(decls) {
        rt::rec_set(decls.data, j - 1, rt::vec_get(decls, j))
        j += 1
      }
      decls.len = decls.len - 1
    } else { i += 1 }
  }
}

## package.al is now parsed so its ordinary root declarations participate in sema.  Its first
## declaration is still configuration, not runtime/source code: remove only that exact parsed
## binding before adding the existing synthetic TOOL-15 declaration.  The synthetic declaration
## keeps the handle source-visible to root and child modules, while an ordinary root declaration
## with the same name remains in the Vec and is correctly rejected as a same-scope duplicate.
d_manifest_drop_root_decl := fn(in out decls : rt::Vec, root_ms : usize, root_ml : usize) {
  if MANIFEST_HAS == false or MANIFEST_BIND_N == 0 { return }
  mut kept := 0
  mut i : usize = 0
  cnt := rt::vec_len(decls)
  while i < cnt {
    h := rt::vec_get(decls, i)
    d := deref(decl_at(Decl, h))
    drop := d.mod_start == root_ms and d.mod_len == root_ml
      and d.name_start == MANIFEST_BIND_S and d.name_len == MANIFEST_BIND_N
    if drop == false {
      rt::rec_set(decls.data, kept, h)
      kept += 1
    }
    i += 1
  }
  decls.len = kept
}

## The existing lower has a deliberate fail-loud gap for a `str` field read directly from a const
## aggregate global: it can resolve the pointer word but cannot carry the view's length through every
## nested field/call shape.  Keep that lower surface untouched.  Once sema has the synthetic ordinary
## declaration, replace the one manifest scalar field with the same literal expression that the
## manifest already contains.  This is a source-AST normalization, not a new syntax or a new semantic
## path; dependencies are excluded by `allow`, so an out-of-package `app.version` remains unbound.
d_manifest_field_is_handle := fn(src : ptr(u8), fs : usize, fl : usize) -> bool {
  if streq(src, fs, fl, MANIFEST_FIELD_S, MANIFEST_FIELD_N) == false { return false }
  mut p := fs
  while p > 0 and d_manifest_ws(str_at((src + p - 1), 1)) { p -= 1 }
  if p == 0 or str_at((src + p - 1), 1) != "." { return false }
  p -= 1
  while p > 0 and d_manifest_ws(str_at((src + p - 1), 1)) { p -= 1 }
  e := p
  while p > 0 and d_manifest_ident(str_at((src + p - 1), 1)) { p -= 1 }
  if e == p { return false }
  if p > 0 {
    c := str_at((src + p - 1), 1)
    if d_manifest_ident(c) or c == "." or c == ":" { return false }
  }
  streq(src, p, e - p, MANIFEST_BIND_S, MANIFEST_BIND_N)
}

d_manifest_rewrite_expr := fn(e : ptr(Expr), allow : bool, in out nstr : usize, src : ptr(u8), na : ptr(mut rt::Arena)) {
  if unchecked bitcast(usize, e) == 0 { return }
  match deref(e) {
    Expr::Bin(op, l, r) => { d_manifest_rewrite_expr(l, allow, nstr, src, na); d_manifest_rewrite_expr(r, allow, nstr, src, na) }
    Expr::If(c, t, f) => { d_manifest_rewrite_expr(c, allow, nstr, src, na); d_manifest_rewrite_expr(t, allow, nstr, src, na); d_manifest_rewrite_expr(f, allow, nstr, src, na) }
    Expr::Match(c, ah) => {
      d_manifest_rewrite_expr(c, allow, nstr, src, na)
      mut ar : Option(ptr(mut Arm)) = ah
      loop {
        match ar {
          Some(arq) => {
            am := deref(arm_p(arq))
            d_manifest_rewrite_stmts(am.body_stmts, allow, nstr, src, na)
            if unchecked bitcast(usize, am.body) != 0 { d_manifest_rewrite_expr(am.body, allow, nstr, src, na) }
            ar = am.next
          }
          None => { break }
        }
      }
    }
    Expr::Call(cs, cl, nn, ah) => {
      mut g : Option(ptr(mut Arg)) = ah
      loop {
        match g {
          Some(gq) => {
            ga := deref(arg_p(gq))
            d_manifest_rewrite_expr(ga.e, allow, nstr, src, na)
            g = ga.next
          }
          None => { break }
        }
      }
    }
    Expr::StructLit(ss, sl, nn, ah) => {
      mut g : Option(ptr(mut Arg)) = ah
      loop {
        match g {
          Some(gq) => {
            ga := deref(arg_p(gq))
            d_manifest_rewrite_expr(ga.e, allow, nstr, src, na)
            g = ga.next
          }
          None => { break }
        }
      }
    }
    Expr::EnumLit(es, el, vs, vl, nn, ah) => {
      mut g : Option(ptr(mut Arg)) = ah
      loop {
        match g {
          Some(gq) => {
            ga := deref(arg_p(gq))
            d_manifest_rewrite_expr(ga.e, allow, nstr, src, na)
            g = ga.next
          }
          None => { break }
        }
      }
    }
    Expr::ArrayLit(nn, ah) => {
      mut g : Option(ptr(mut Arg)) = ah
      loop {
        match g {
          Some(gq) => {
            ga := deref(arg_p(gq))
            d_manifest_rewrite_expr(ga.e, allow, nstr, src, na)
            g = ga.next
          }
          None => { break }
        }
      }
    }
    Expr::Unchecked(inner) => { d_manifest_rewrite_expr(inner, allow, nstr, src, na) }
    Expr::Bitcast(inner, ps, pl) => { d_manifest_rewrite_expr(inner, allow, nstr, src, na) }
    Expr::AddrOf(inner) => { d_manifest_rewrite_expr(inner, allow, nstr, src, na) }
    Expr::Deref(inner) => { d_manifest_rewrite_expr(inner, allow, nstr, src, na) }
    Expr::Try(inner) => { d_manifest_rewrite_expr(inner, allow, nstr, src, na) }
    Expr::Index(b, ix) => { d_manifest_rewrite_expr(b, allow, nstr, src, na); d_manifest_rewrite_expr(ix, allow, nstr, src, na) }
    Expr::Slice(b, lo, hi) => { d_manifest_rewrite_expr(b, allow, nstr, src, na); d_manifest_rewrite_expr(lo, allow, nstr, src, na); d_manifest_rewrite_expr(hi, allow, nstr, src, na) }
    Expr::Field(b, fs, fl) => {
      d_manifest_rewrite_expr(b, allow, nstr, src, na)
      mut hit := false
      if allow {
        if d_manifest_field_is_handle(src, fs, fl) { hit = true }
      }
      if hit {
        lbl := nstr
        nstr += 1
        repl := Expr.StrLit(MANIFEST_VERSION_S, MANIFEST_VERSION_N, lbl, 0, 0)
        deref(unchecked bitcast(ptr(mut Expr), e)) = repl
      }
    }
    Expr::Lambda(fnpos, ph, rts, rtl, bh, val) => {
      d_manifest_rewrite_stmts(bh, allow, nstr, src, na)
      d_manifest_rewrite_expr(val, allow, nstr, src, na)
    }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::StrLit | Expr::FloatLit | Expr::CompField
      | Expr::FnRef | Expr::Loop => {}
  }
}

d_manifest_rewrite_arms := fn(ah : Option(ptr(mut Arm)), allow : bool, in out nstr : usize, src : ptr(u8), na : ptr(mut rt::Arena)) {
  mut ar : Option(ptr(mut Arm)) = ah
  loop {
    match ar {
      Some(arq) => {
        am := deref(arm_p(arq))
        d_manifest_rewrite_stmts(am.body_stmts, allow, nstr, src, na)
        if unchecked bitcast(usize, am.body) != 0 { d_manifest_rewrite_expr(am.body, allow, nstr, src, na) }
        ar = am.next
      }
      None => { break }
    }
  }
}

d_manifest_rewrite_stmts := fn(head : Option(ptr(mut Stmt)), allow : bool, in out nstr : usize, src : ptr(u8), na : ptr(mut rt::Arena)) {
  mut s : Option(ptr(mut Stmt)) = head
  loop {
    match s {
      Some(sq) => {
        st := deref(stmt_p(Stmt, sq))
        match st {
          Stmt::Assign(ns, nl, v, nx) => { d_manifest_rewrite_expr(v, allow, nstr, src, na) }
          Stmt::Return(rv, nx) => { d_manifest_rewrite_expr(rv, allow, nstr, src, na) }
          Stmt::ExprStmt(e, nx) => { d_manifest_rewrite_expr(e, allow, nstr, src, na) }
          Stmt::If(c, th, el, nx) => { d_manifest_rewrite_expr(c, allow, nstr, src, na); d_manifest_rewrite_stmts(th, allow, nstr, src, na); d_manifest_rewrite_stmts(el, allow, nstr, src, na) }
          Stmt::While(c, b, nx) => { d_manifest_rewrite_expr(c, allow, nstr, src, na); d_manifest_rewrite_stmts(b, allow, nstr, src, na) }
          Stmt::For(ns, nl, lo, hi, b, nx) => { d_manifest_rewrite_expr(lo, allow, nstr, src, na); d_manifest_rewrite_expr(hi, allow, nstr, src, na); d_manifest_rewrite_stmts(b, allow, nstr, src, na) }
          Stmt::Loop(b, nx) => { d_manifest_rewrite_stmts(b, allow, nstr, src, na) }
          Stmt::Unchecked(b, nx) => { d_manifest_rewrite_stmts(b, allow, nstr, src, na) }
          Stmt::AllocWith(ae, b, nx) => { d_manifest_rewrite_expr(ae, allow, nstr, src, na); d_manifest_rewrite_stmts(b, allow, nstr, src, na) }
          Stmt::Break(bv, bd, nx) => { d_manifest_rewrite_expr(bv, allow, nstr, src, na) }
          Stmt::DerefAssign(p, v, nx) => { d_manifest_rewrite_expr(p, allow, nstr, src, na); d_manifest_rewrite_expr(v, allow, nstr, src, na) }
          Stmt::IndexAssign(b, ix, v, nx) => { d_manifest_rewrite_expr(b, allow, nstr, src, na); d_manifest_rewrite_expr(ix, allow, nstr, src, na); d_manifest_rewrite_expr(v, allow, nstr, src, na) }
          Stmt::FieldAssign(bns, bnl, fns, fnl, fv, nx) => { d_manifest_rewrite_expr(fv, allow, nstr, src, na) }
          Stmt::FieldPathAssign(pl, fpv, nx) => { d_manifest_rewrite_expr(pl, allow, nstr, src, na); d_manifest_rewrite_expr(fpv, allow, nstr, src, na) }
          Stmt::IndexFieldAssign(b, ix, fs, fl, v, nx) => { d_manifest_rewrite_expr(b, allow, nstr, src, na); d_manifest_rewrite_expr(ix, allow, nstr, src, na); d_manifest_rewrite_expr(v, allow, nstr, src, na) }
          Stmt::Match(sc, ah, nx) => { d_manifest_rewrite_expr(sc, allow, nstr, src, na); d_manifest_rewrite_arms(ah, allow, nstr, src, na) }
          Stmt::CompIf(c, th, el, nx) => { d_manifest_rewrite_expr(c, allow, nstr, src, na); d_manifest_rewrite_stmts(th, allow, nstr, src, na); d_manifest_rewrite_stmts(el, allow, nstr, src, na) }
          Stmt::CompFor(ns, nl, iv, b, nx) => { d_manifest_rewrite_stmts(b, allow, nstr, src, na) }
          Stmt::CompForRange(ns, nl, lo, hi, b, nx) => { d_manifest_rewrite_expr(lo, allow, nstr, src, na); d_manifest_rewrite_expr(hi, allow, nstr, src, na); d_manifest_rewrite_stmts(b, allow, nstr, src, na) }
          Stmt::CompMatch(sc, ah, nx) => { d_manifest_rewrite_expr(sc, allow, nstr, src, na); d_manifest_rewrite_arms(ah, allow, nstr, src, na) }
          Stmt::Continue => {}
        }
        s = stmt_next(sq)
      }
      None => { break }
    }
  }
}

d_manifest_owned_module := fn(src : ptr(u8), ms : usize, ml : usize, pv : rt::Vec, name_start : rt::Vec, name_len : rt::Vec) -> bool {
  mut k : usize = 0
  mut found := false
  while k < rt::vec_len(pv) and found == false {
    p := rt::svec_str_get(pv, k)
    ## the name first: it differs for every file but one, and the path test reads the whole path
    if d_mod_seg_eq(src, ms, ml, rt::vec_get(name_start, k), rt::vec_get(name_len, k)) and d_manifest_owned_path(p) { found = true }
    k += 1
  }
  found
}

## Tooling §4 / Modules §6.1, §6.3 — compare a package entry's module HEAD with the canonical
## module spelling.  A source path separator `::` maps to the TWO underscores in the emitted module
## name; ordinary underscores remain ordinary underscores.  Keeping this comparison strict prevents
## `foo::bar` from accidentally resolving to a distinct `foo_bar` module.
d_entry_module_eq := fn(src : ptr(u8), ms : usize, ml : usize, entry : str, head_len : usize) -> bool {
  eb := entry.ptr
  mut mi : usize = 0
  mut ei : usize = 0
  mut ok := true
  while mi < ml and ei < head_len and ok {
    if ei + 1 < head_len and bytes(entry)[ei] == 58 and bytes(entry)[ei + 1] == 58 {
      if mi + 1 >= ml or str_at((src + ms + mi), 2) != "__" { ok = false }
      mi += 2
      ei += 2
    } else {
      if str_at((src + ms + mi), 1) != str_at(eb + ei, 1) { ok = false }
      mi += 1
      ei += 1
    }
  }
  if mi != ml or ei != head_len { ok = false }
  ok
}

## Does `entry` name exactly this package-owned function declaration?  The qualified form is a
## declaration path (`module::name`); an unqualified form is a root declaration only.  Dependencies
## and ambient modules are filtered by the caller through `d_manifest_owned_module`, so a foreign
## package cannot become the executable's entry merely by exporting a matching symbol.
d_entry_matches_decl := fn(src : ptr(u8), d : Decl, entry : str) -> bool {
  if d.kind != 1 or d.name_len == 0 { return false }
  eb := entry.ptr
  mut sep : usize = 0
  mut qualified := false
  mut i : usize = 0
  while i + 1 < entry.len {
    if bytes(entry)[i] == 58 and bytes(entry)[i + 1] == 58 { sep = i; qualified = true }
    i += 1
  }
  if qualified {
    tail := sep + 2
    if tail >= entry.len or entry.len - tail != d.name_len { return false }
    if str_at((src + d.name_start), d.name_len) != str_at(eb + tail, d.name_len) { return false }
    if lower::is_root_mod(d.mod_start, d.mod_len) { return false }
    return d_entry_module_eq(src, d.mod_start, d.mod_len, entry, sep)
  }
  ex := d_export_name(src, d.name_start, d.name_len)
  if ex.n != 0 and ex.n == entry.len and str_at((src + ex.s), ex.n) == entry { return true }
  if entry.len != d.name_len { return false }
  if str_at((src + d.name_start), d.name_len) != entry { return false }
  lower::is_root_mod(d.mod_start, d.mod_len)
}

## Count package-owned declarations matching the configured path.  A target entry is a path to one
## declaration, not a linker-symbol lookup: zero and ambiguous matches are both rejected before GAS
## emission, which also keeps a same-named dependency from satisfying the root package's target.
d_package_entry_count := fn(decls : rt::Vec, src : ptr(u8), entry : str, pv : rt::Vec, name_start : rt::Vec, name_len : rt::Vec) -> usize {
  mut count : usize = 0
  mut i : usize = 0
  while i < rt::vec_len(decls) {
    d := deref(decl_at(Decl, rt::vec_get(decls, i)))
    if d_entry_matches_decl(src, d, entry) and d_manifest_owned_module(src, d.mod_start, d.mod_len, pv, name_start, name_len) { count += 1 }
    i += 1
  }
  count
}

## Return the unique package-owned declaration matching `Target.entry`. The caller has already checked
## the count, so `-1` is only the defensive no-match result. Keeping the index lets the driver publish
## the selected declaration to lower's DCE without resolving the path a second way.
d_package_entry_index := fn(decls : rt::Vec, src : ptr(u8), entry : str, pv : rt::Vec, name_start : rt::Vec, name_len : rt::Vec) -> i64 {
  mut i : usize = 0
  while i < rt::vec_len(decls) {
    d := deref(decl_at(Decl, rt::vec_get(decls, i)))
    if d_entry_matches_decl(src, d, entry) and d_manifest_owned_module(src, d.mod_start, d.mod_len, pv, name_start, name_len) { return i64(i) }
    i += 1
  }
  -1
}

## The bounded ordinary raw process entry accepts only the specification's `i32` result or no result.
## Aggregate, floating, wider integer, and named-alias results need a typed entry contract and are
## rejected here rather than silently reading the wrong register or applying an undocumented conversion.
d_entry_result_kind := fn(src : ptr(u8), d : Decl) -> i64 {
  if d.ret_tl == 0 { return 0 }
  t := str_at((src + d.ret_ts), d.ret_tl)
  if t == "i32" { return 1 }
  -1
}

## ABI appendix §3.3 (TOOL-31): the entry prologue terminates the process with the body's result, `0`
## when the body has none. The default `_start` wrapper calls the `main` of the module span `[ms, ms+ml)`;
## answer whether that declaration declares a result (`ret_tl`, the span `d_entry_result_kind` reads
## first), so a no-result `main` exits 0 instead of with
## whatever its body left in `%rax` (#1983). The declaration is the one `d_entry_module_index` selected
## the module for: an inactive `when` alternative never answers. A `main` this cannot find, or one that
## is not a function, keeps the result-passing wrapper.
d_default_main_has_result := fn(decls : rt::Vec, src : ptr(u8), ms : usize, ml : usize) -> bool {
  root_export := lower::is_root_mod(ms, ml)
  mut i := d_module_main_index(decls, src, ms, ml, root_export, true)
  if i >= rt::vec_len(decls) { i = d_module_main_index(decls, src, ms, ml, root_export, false) }
  if i >= rt::vec_len(decls) { return true }
  d := deref(decl_at(Decl, rt::vec_get(decls, i)))
  if d.is_fn == false { return true }
  d.ret_tl != 0
}

## A wrapped entry with no exact `@export` surrenders its §6.1 spelling to the generated wrapper and is
## re-emitted under the reserved `__alatyr_raw_entry_body`. Catch an exact export or an anonymous-root
## function that already claims that reserved name before GAS is emitted.
d_entry_wrapper_symbol_taken := fn(decls : rt::Vec, src : ptr(u8), symbol : str) -> bool {
  mut i : usize = 0
  while i < rt::vec_len(decls) {
    d := deref(decl_at(Decl, rt::vec_get(decls, i)))
    ex := d_export_name(src, d.name_start, d.name_len)
    if ex.n != 0 and str_at((src + ex.s), ex.n) == symbol { return true }
    if d.kind == 1 and d.name_len != 0 and lower::is_root_mod(d.mod_start, d.mod_len)
      and str_at((src + d.name_start), d.name_len) == symbol { return true }
    i += 1
  }
  false
}

## The Modules §6.1 label lower leaves on a declaration, ignoring any exact `@export`. Derived from the
## DECLARATION's module + name spans — the same two inputs `emit_mod_qual`/`emit_mangled_def` use — and
## never from the manifest's `entry` text, which may name the declaration by an exact export spelling
## that has no relation to its module. The wrapper generator needs both spellings separately: §2.2
## hands the linker the declaration's emitted symbol, so an exported entry's wrapper takes the exact
## name while its wrapped body keeps this one.
d_entry_body_symbol := fn(src : ptr(u8), d : Decl, in out tar : rt::Arena) -> str {
  if lower::is_root_mod(d.mod_start, d.mod_len) { return str_at((src + d.name_start), d.name_len) }
  ## `rt::StrBuf` needs 8 bytes of slack past its content (`sb_byte`), and the content is the module
  ## qualification (the span, or the 4-byte `main` default) plus `__` plus the name: 14 bytes over the
  ## two spans in the worst case. Reserve 16 rather than sit on the boundary.
  mut out := rt::strbuf(tar, d.mod_len + d.name_len + 16)
  if d.mod_len == 0 { rt::push_str(out, "main") } else { rt::push_str(out, str_at((src + d.mod_start), d.mod_len)) }
  rt::push_str(out, "__")
  rt::push_str(out, str_at((src + d.name_start), d.name_len))
  str_at(out.data, out.len)
}

## Return the linker symbol emitted for the one resolved declaration.  Exact `@export` wins over the
## automatic module/name mangling; both are views into the live compile arena except the derived
## spelling, which is copied into a small arena-backed buffer for the CLI linker call.
d_package_entry_symbol := fn(decls : rt::Vec, src : ptr(u8), entry : str, pv : rt::Vec, name_start : rt::Vec, name_len : rt::Vec, in out tar : rt::Arena) -> str {
  mut i : usize = 0
  while i < rt::vec_len(decls) {
    d := deref(decl_at(Decl, rt::vec_get(decls, i)))
    if d_entry_matches_decl(src, d, entry) and d_manifest_owned_module(src, d.mod_start, d.mod_len, pv, name_start, name_len) {
      ex := d_export_name(src, d.name_start, d.name_len)
      if ex.n != 0 { return str_at((src + ex.s), ex.n) }
      if lower::is_root_mod(d.mod_start, d.mod_len) { return str_at((src + d.name_start), d.name_len) }
      mut out := rt::strbuf(tar, entry.len + 8)
      mut k : usize = 0
      while k < entry.len {
        if k + 1 < entry.len and bytes(entry)[k] == 58 and bytes(entry)[k + 1] == 58 {
          rt::push_str(out, "__")
          k += 2
        } else {
          rt::push_byte(out, bytes(entry)[k])
          k += 1
        }
      }
      return str_at(out.data, out.len)
    }
    i += 1
  }
  str_at(0, 0)
}

## The name of the Target the CLI selected (`--target`, else the manifest's first), published before the
## compile. A zero length means that Target is unnamed, so it is the first record of the manifest.
mut D_SELECTED_TARGET_P : usize = 0
mut D_SELECTED_TARGET_N : usize = 0

pub set_selected_target := fn(p : usize, n : usize) -> i64 {
  D_SELECTED_TARGET_P = p
  D_SELECTED_TARGET_N = n
  0
}

## Whether the compiled program owes a default entry declaration, published by the CLI before the
## compile. The `entry` argument alone does not say it on the package surfaces that ignore the Target's.
mut D_OWES_DEFAULT_ENTRY : bool = true

pub set_owes_default_entry := fn(owes : bool) -> i64 {
  D_OWES_DEFAULT_ENTRY = owes
  0
}

## The offset just past the string literal that opens at `at` in the manifest region.
d_manifest_string_end := fn(src : ptr(u8), off : usize, len : usize, at : usize) -> usize {
  mut i := at + 1
  while i < len {
    c := str_at((src + off + i), 1)
    if c == "\"" { return i + 1 }
    if c == "\\" { i += 1 }
    i += 1
  }
  len
}

## Locate the `entry` field of the SELECTED Target (Manifest §3.2: the span is this target's
## `entry = …`), without trusting arbitrary text in comments, strings or another Target.
## The returned offset is global in the driver's concatenated source buffer and is shifted by one
## byte so the existing located-reject renderer also locates a field beginning at file offset zero.
## `n == 5` names a written field; `n == 1` means the selected Target writes none.
d_manifest_entry_span := fn(src : ptr(u8), off : usize, len : usize) -> DSpan {
  m := str_at((src + off), len)
  mut depth : usize = 0
  mut target_depth : usize = 0   ## bracket depth of the open `Target(` record's fields; 0 = outside one
  mut selected := false
  mut entry_at : Option(usize) = Option(usize).None   ## this record's `entry` field
  mut i := d_manifest_skip(m, 0)
  while i < len {
    c := str_at((src + off + i), 1)
    if c == "\"" {
      i = d_manifest_string_end(src, off, len, i)
    } else if c == "(" or c == "[" {
      depth += 1
      i += 1
    } else if c == ")" or c == "]" {
      if target_depth != 0 and depth == target_depth {
        if selected {
          match entry_at { Some(e) => { return DSpan(s = off + e + 1, n = 5) }; None => { return DSpan(s = off + 1, n = 1) } }
        }
        target_depth = 0
      }
      if depth > 0 { depth -= 1 }
      i += 1
    } else if d_manifest_ident(c) {
      mut e := i + 1
      while e < len and d_manifest_ident(str_at((src + off + e), 1)) { e += 1 }
      word := str_at((src + off + i), e - i)
      v := d_manifest_skip(m, e)
      mut next := ""
      if v < len { next = str_at((src + off + v), 1) }
      if target_depth == 0 and word == "Target" and next == "(" {
        target_depth = depth + 1
        selected = D_SELECTED_TARGET_N == 0
        entry_at = Option(usize).None
      } else if target_depth != 0 and depth == target_depth and next == "=" {
        if word == "entry" { entry_at = Option(usize).Some(i) }
        if word == "name" and D_SELECTED_TARGET_N != 0 {
          q := d_manifest_skip(m, v + 1)
          if q + D_SELECTED_TARGET_N + 2 <= len and str_at((src + off + q), 1) == "\"" {
            z := d_manifest_string_end(src, off, len, q)
            if z == q + D_SELECTED_TARGET_N + 2 {
              selected = str_at((src + off + q + 1), D_SELECTED_TARGET_N) == str_at(D_SELECTED_TARGET_P, D_SELECTED_TARGET_N)
            }
          }
        }
      }
      i = e
    } else {
      i += 1
    }
    i = d_manifest_skip(m, i)
  }
  DSpan(s = off + 1, n = 1)
}

## Publish the file table and reject a missing default entry at the spec's location: the selected
## Target's `entry` field when it writes one, otherwise the root source file's first byte. The
## caller has already established that no declaration satisfies either entry convention.
d_default_entry_reject := fn(src : ptr(u8), root_k : usize, n : usize, src_off : ptr(rt::Vec), src_len : ptr(rt::Vec), name_start : ptr(rt::Vec), name_len : ptr(rt::Vec), manifest_off : usize, manifest_len : usize, manifest_present : bool, a : rt::Arena) {
  if n == 0 { return }
  mut entry_root := root_k
  if entry_root >= n { entry_root = n - 1 }
  mut off := rt::vec_get(deref(src_off), entry_root)
  if manifest_present {
    entry_span := d_manifest_entry_span(src, manifest_off, manifest_len)
    if entry_span.n == 5 { off = entry_span.s }
  }
  ## unchecked-ok: the file-table API carries live vector addresses as usize; the compile arena owns these vectors.
  zdiag_entry := lower::set_codegen_files(unchecked bitcast(usize, name_start), unchecked bitcast(usize, name_len), unchecked bitcast(usize, src_off), unchecked bitcast(usize, src_len), n)
  lower::ctfold::codegen_reject(src, off, rt::vec_get(deref(name_start), entry_root), rt::vec_get(deref(name_len), entry_root), "package entry does not resolve to a declaration", Option(usize).Some(entry_root), a)
}

## Publish the package-owned module names to sema so the anonymous root's private declarations stop at
## the package boundary.  The same owned-path predicate feeds TOOL-15 injection/rewrite and this
## visibility table, keeping root/child access aligned while dependency modules stay separate.
d_manifest_set_sema_modules := fn(pv : rt::Vec, name_start : rt::Vec, name_len : rt::Vec, in out tar : rt::Arena) {
  if MANIFEST_HAS == false {
    sema::set_package_modules(0, 0)
    return
  }
  cap := rt::vec_len(pv) * 2 + 2
  mut owned := rt::vec_cap(tar, cap)
  mut k : usize = 0
  while k < rt::vec_len(pv) {
    if d_manifest_owned_path(rt::svec_str_get(pv, k)) {
      rt::vec_push(owned, rt::vec_get(name_start, k))
      rt::vec_push(owned, rt::vec_get(name_len, k))
    }
    k += 1
  }
  ## The table's header lives in `tar` beside its data: sema reads it after this fn returns, and the
  ## address of the local `owned` used to be published instead — a read of a dead frame, which crashed
  ## `check` on a package root once `check_program`'s frames grew (#1028).
  hp := rt::bump(tar, size(rt::Vec))
  ## unchecked-ok: `rt::bump` answered a fresh `size(rt::Vec)` block of the live arena `tar`.
  hv : ptr(mut rt::Vec) = unchecked bitcast(ptr(mut rt::Vec), hp)
  deref(hv) = owned
  sema::set_package_modules(hp, rt::vec_len(owned))
}

d_manifest_rewrite_decls := fn(decls : rt::Vec, pv : rt::Vec, name_start : rt::Vec, name_len : rt::Vec, src : ptr(u8), in out nstr : usize, na : ptr(mut rt::Arena)) {
  mut i : usize = 0
  while i < rt::vec_len(decls) {
    d := deref(decl_get(ptr(decls), i))
    if d_manifest_owned_module(src, d.mod_start, d.mod_len, pv, name_start, name_len) {
      if unchecked bitcast(usize, d.value) != 0 { d_manifest_rewrite_expr(d.value, true, nstr, src, na) }
      d_manifest_rewrite_stmts(d.body_stmts, true, nstr, src, na)
    }
    i += 1
  }
}

## Append the hidden type spelling to the shared source buffer and publish its spans.  This is AST
## backing storage only; it is never added to the path/file table and cannot become a module/symbol.
d_manifest_type_source := fn(in out bld : strbuf::StrBuf, n : usize) {
  MANIFEST_TYPE_S = strbuf::buf_len(bld)
  k0 := strbuf::push_str(bld, "__manifest_Package")
  MANIFEST_TYPE_N = strbuf::buf_len(bld) - MANIFEST_TYPE_S
  k1 := strbuf::push_str(bld, " := struct { ")
  MANIFEST_FIELD_S = strbuf::buf_len(bld)
  k2 := strbuf::push_str(bld, "version")
  MANIFEST_FIELD_N = strbuf::buf_len(bld) - MANIFEST_FIELD_S
  MANIFEST_FIELD_STRIDE = MANIFEST_FIELD_N + 1
  mut i : usize = 1
  while i < n {
    ks := strbuf::push_byte(bld, 32)
    kv := strbuf::push_str(bld, "version")
    i += 1
  }
  k3 := strbuf::push_str(bld, " : ")
  MANIFEST_FIELD_TS = strbuf::buf_len(bld)
  k4 := strbuf::push_str(bld, "str")
  MANIFEST_FIELD_TL = strbuf::buf_len(bld) - MANIFEST_FIELD_TS
  k5 := strbuf::push_str(bld, " }\n")
}

## Modules §8 / MOD-7 — publish the resolved PATH-DEPENDENCY table: newline-terminated
## `<dep source dir>\t<alias>` rows, in the same pointer/length shape (and lifetime) as the module
## root above. `push_module_name` names a file under such a directory `<alias>__<module>`, so the
## dependency's items live under its ALIAS namespace (`<alias>::<module>::…`) instead of being merged
## FLATLY into the consuming package. EMPTY for a dependency-free package (every build in `src/` +
## every existing fixture) → not one emitted module name moves → fixpoint-neutral.
mut DEP_ROOTS_P : usize = 0
mut DEP_ROOTS_N : usize = 0
pub set_dep_roots := fn(p : usize, n : usize) -> i64 {
  DEP_ROOTS_P = p
  DEP_ROOTS_N = n
  MODULE_PACKAGE_CONTEXT = true
  0
}

## The byte offset just past the `<dep source dir>/` prefix of `p` in the published dependency table,
## with the matching row's ALIAS span returned in `DEP_ALIAS_S`/`DEP_ALIAS_N` — or 0 when `p` belongs to
## no dependency. (Scalar out-params through globals: the lean lower's multi-value return shapes are
## deliberately avoided on this path.)
mut DEP_ALIAS_S : usize = 0
mut DEP_ALIAS_N : usize = 0
dep_root_prefix := fn(p : str) -> usize {
  if DEP_ROOTS_N == 0 { return 0 }
  rows := str_at(DEP_ROOTS_P, DEP_ROOTS_N)
  mut i : usize = 0
  mut hit : usize = 0
  while i < rows.len and hit == 0 {
    mut e := i
    while e < rows.len and bytes(rows)[e] != 10 { e += 1 }
    mut t := i
    while t < e and bytes(rows)[t] != 9 { t += 1 }
    dl := t - i
    if dl != 0 and p.len > dl + 1 {
      if str_at(unchecked bitcast(usize, p.ptr), dl) == str_at(DEP_ROOTS_P + i, dl) and bytes(p)[dl] == 47 {
        DEP_ALIAS_S = DEP_ROOTS_P + t + 1
        DEP_ALIAS_N = e - (t + 1)
        hit = dl + 1
      }
    }
    i = e + 1
  }
  return hit
}

## The list `check_program` is about to read, for the records that name a declaration by its position in it
## (`sema::set_checked_decls`): `decls` itself is edited after the check.
d_checked_decls := fn(decls : rt::Vec, in out na : rt::Arena) -> rt::Vec {
  n := rt::vec_len(decls)
  mut r := rt::vec_cap(na, n)
  for i in 0..n { rt::vec_push(r, rt::vec_get(decls, i)) }
  r
}

## Read the whole file at `path`, appending its bytes to `sb`; returns the number of bytes
## appended. Reads in 8 KiB chunks until EOF (`file_read` → `Ok(0)`). This is the source-input
## primitive a self-hosted compiler needs (the read counterpart of `std::io::write_file` that
## puts emitted GAS on disk) — it lets the driver pull a real `.al` file off disk into the
## single shared lex buffer.
read_file_into := fn(in out sb : strbuf::StrBuf, in out scratch : rt::Arena, path : str) -> usize {
  ## Build a NUL-terminated path in a small scratch `StrBuf` (open needs a C string, but the `path`
  ## str {ptr,len} is a span into a larger buffer, not NUL-terminated). `push_byte` appends the path
  ## bytes; the final `push_byte(0)` is the terminator. (No fixed `[u8; N]` array — the lean
  ## self-host parser does not handle array types; a bump-backed StrBuf serves as the byte buffer.)
  ## Raw `rt::sys_*` syscalls + raw isize return checks — no `std::io`/`Result`/`io::File`, which the
  ## lean self-host lower cannot compile; this lowers identically under both compilers.
  mut pbuf := strbuf::strbuf(scratch, path.len + 16)
  mut k : usize = 0
  while k < path.len {
    kk := strbuf::push_byte(pbuf, bytes(path)[k])
    k += 1
  }
  kn := strbuf::push_byte(pbuf, 0)   ## NUL terminator
  pa := unchecked bitcast(usize, strbuf::strbuf_base(pbuf))
  fd := rt::sys_open(2, pa, 0, 0)   ## open(path, O_RDONLY, 0)
  if fd < 0 { panic("selfhost: cannot open source file") }
  ufd := unchecked bitcast(usize, fd)
  mut total : usize = 0
  mut done := false
  ## Read each chunk DIRECTLY into the output buffer at `sb.data + sb.len` (the next free byte) —
  ## no intermediate chunk array. The kernel writes exactly `c` bytes; advance `sb.len` past them.
  ## `sb` is fixed-capacity: bound every syscall by its remaining reservation. If the file has
  ## more bytes than the caller reserved, stop before the next syscall and report it rather than
  ## letting the kernel overwrite the next arena allocation.
  while done == false {
    if sb.len >= sb.cap { panic("rt: StrBuf overflow") }
    available := sb.cap - sb.len
    mut chunk : usize = 8192
    if available < chunk { chunk = available }
    nr := rt::sys_read(0, ufd, rt::sb_addr(sb) + sb.len, chunk)   ## read(fd, sb.data+sb.len, min(8192, available))
    if nr <= 0 {
      done = true
    } else {
      c := unchecked bitcast(usize, nr)
      sb.len = sb.len + c
      total += c
    }
  }
  cc := rt::sys_close(3, ufd)
  total
}

## Compile N source FILES into one runnable program — the file-I/O form of `compile_program`
## and the mechanism the TOOL-1 fixpoint harness uses to feed the self-host tree its OWN `.al`
## sources (port pass #7). `paths` is a `Vec(str)` of file paths; module k's name is
## `module_name(paths[k])` (the filename stem, MOD-4) and its source is the file's bytes. Every
## name + every source is concatenated into one buffer (all spans relative to a single base),
## each region lexed + parsed with its module name as the decl tag into one shared `Decl` `Vec`,
## the `.Lstr` counter threaded across modules, then emitted. The returned StrBuf is the
## caller's to flush + free. The LAST module's `main` fn is the entry (`main__main`).
## The normal `build`/emit path — entry `_start` calls the program's `main` (the wrapper keeps
## the public `compile_files(paths, a)` signature stable for its existing callers + the fixpoint).
## FND-11 — is `[cs, cs+cl)` a manifest-limit-list delimiter byte? (`,` space `(` `)` tab newline `[` `]`)
## The list dual of `sema::limits_all_known`'s split — a limit NAME is a maximal run of non-delimiters.
d_lim_delim := fn(c : str) -> bool {
  if c == "," { return true }
  if c == " " { return true }
  if c == "(" { return true }
  if c == ")" { return true }
  if c == "\t" { return true }
  if c == "\n" { return true }
  if c == "[" { return true }
  if c == "]" { return true }
  return false
}

## FND-11 — byte-equality of two ABSOLUTE spans (cross-buffer: the manifest ceiling and a module's
## `@limits` list live in DIFFERENT source buffers, so a same-base `streq` can't be used).
d_span_eq := fn(a1 : usize, n1 : usize, a2 : usize, n2 : usize) -> bool {
  if n1 != n2 { return false }
  mut i : usize = 0
  mut ok := true
  while i < n1 { if str_at(a1 + i, 1) != str_at(a2 + i, 1) { ok = false } ; i += 1 }
  ok
}

## FND-11 — does the limit word [wbase+ws, +wl) appear as a WHOLE name in the list [lbase+ls, +ll)?
## Both are delimiter-split into names; a name equals the needle by cross-buffer byte compare.
d_word_in_list := fn(wbase : usize, ws : usize, wl : usize, lbase : usize, ls : usize, ll : usize) -> bool {
  mut i : usize = 0
  mut found := false
  while i < ll {
    if d_lim_delim(str_at(lbase + ls + i, 1)) {
      i += 1
    } else {
      mut j := i
      while j < ll and not d_lim_delim(str_at(lbase + ls + j, 1)) { j += 1 }
      if d_span_eq(lbase + ls + i, j - i, wbase + ws, wl) { found = true }
      i = j
    }
  }
  found
}

## A compact handle to the per-file source table (each file's module-NAME span + its offset span in
## the concatenated source buffer), so a build-time diagnostic can map a global buffer offset back to
## its OWNING file — a FILE-RELATIVE line + the module name — without threading four parallel `Vec`s
## through the helper's parameter list.
DFileTab := struct { ns : ptr(rt::Vec), nl : ptr(rt::Vec), so : ptr(rt::Vec), sl : ptr(rt::Vec), n : usize }
## High-bit diagnostic marker shared with sema::ambiguous_err. It preserves the bootstrap-sensitive
## low-two-bit CheckErr encoding while giving the public check/build renderers one distinct message.
DIAG_AMBIG_MARKER : usize = 4611686018427387904
DIAG_LIMIT_MARKER : usize = 2305843009213693952
DIAG_LINKER_SYMBOL_KIND : usize = 7
DIAG_UNKNOWN_TYPE_CONSTRUCTOR_MARKER : usize = 5188146770730811392
DIAG_MANIFEST_VALUE_MARKER : usize = 5476377146882523136
DIAG_SCALAR_CONVERSION_MARKER : usize = 5764607523034234880
DIAG_AGG_SCALAR_CONVERSION_MARKER : usize = 6050000000000000000
## Types §9.4 / Memory §§1.6, 5.9 — the pre-emission fence for a non-literal aggregate
## assigned to a mutable struct global. Keep it between scalar-conversion and comptime classes so
## every pre-existing CheckErr range remains byte-identical while all CLI renderers agree.
DIAG_GLOBAL_AGG_MARKER : usize = 6341068275337658368
## Memory §2.2 — a CONST module-level aggregate runtime-call initializer has no implicit execution phase.
## Keep its located diagnostic between the mutable-global and standard-byte-tuple classes so all public
## semantic entry points identify the same pre-emission boundary without changing older error ranges.
DIAG_GLOBAL_INIT_CALL_MARKER : usize = 6485183463413514240
## Types §6.1 / Memory — the explicit standard-byte tuple global has a separate located diagnostic so
## check/build/emit surfaces can share the lower's existing ABI-boundary wording.
DIAG_STANDARD_TUPLE_GLOBAL_MARKER : usize = 6629298651489350912
## Shared with sema::enum_global_array_err: a direct enum-element array global read in a generic value
## position cannot use the backend's one-word Index path. Keep the class between tuple globals and CT.
DIAG_ENUM_GLOBAL_ARRAY_MARKER : usize = 6773413839565216384
## Types §8 — initialized local array literal whose element is a @packed struct. Keep this class
## between the enum-array and comptime markers so check/build/emit share one located pre-emission reject.
DIAG_PACKED_ARRAY_MARKER : usize = 6845468423603140608
## Issue #215 — the bounded local 2D fixed-array lowering fence. Keep this class between the packed-array
## and comptime markers so check/build/emit share one located diagnostic without changing older ranges.
DIAG_LOCAL_MULTIDIM_ARRAY_MARKER : usize = 6880000000000000000
## Issue #214 — the bounded direct multidimensional struct-field fence. Keep it distinct from the local
## array class so check/build render the field-specific lower diagnostic while preserving old ranges.
## Issue #16 / Types §6.2 — the duplicate-discriminant class. Between the local-multidim and
## field-multidim markers so no older range moves.
DIAG_ENUM_DUP_DISC_MARKER : usize = 6885000000000000000
DIAG_MULTIDIM_ARRAY_FIELD_MARKER : usize = 6890000000000000000
## Issue #324 — the bounded direct nested fixed-array parameter fence. Keep it between the field and
## visibility classes so check/build/emit share one located refusal without changing older ranges.
DIAG_NESTED_ARRAY_PARAM_MARKER : usize = 6895000000000000000
## Issue #299 / Types §4.2-§4.3 + §5.4 — the sema-side IMPLICIT BRAND CONVERSION class
## (`sema::BRAND_CONVERSION_DIAG_MARKER`). It sits between the nested-array-parameter and
## same-scope-redeclaration windows, so only the former's upper bound moves and every other decoded
## range stays byte-identical.
DIAG_BRAND_CONVERSION_MARKER : usize = 6896000000000000000
## Types §4.2/§4.3 — the sema-side IMPLICIT SIGNED/UNSIGNED conversion class
## (`sema::SIGNEDNESS_CONVERSION_DIAG_MARKER`): two integer operands of one operator, one signed and one
## unsigned. It sits between the brand-conversion and same-scope-redeclaration windows, so only the
## former's upper bound moves and every other decoded range stays byte-identical. #942: the low two bits
## name the sink (`sema::SIGNEDNESS_SINK_RESULT` = 1: one value against a declared result).
DIAG_SIGNEDNESS_CONVERSION_MARKER : usize = 6896500000000000000
DIAG_SIGNEDNESS_SINK_RESULT : usize = 1
## Issue #414 / Declarations §6.2 — the sema-side same-scope redeclaration class
## (`sema::SAME_SCOPE_REDECL_DIAG_MARKER`). It sits between the nested-array parameter and the
## qualified-private-constant windows, so only the former's upper bound moves and every other
## decoded range stays byte-identical.
DIAG_SAME_SCOPE_REDECL_MARKER : usize = 6897000000000000000
## Issue #429 / Types §7 + Stdlib appendix §3.6 + Memory §3.3 — the sema-side `str`-element store class
## (`sema::STR_ELEM_WRITE_DIAG_MARKER`). It sits between the same-scope-redeclaration and the
## qualified-private-constant windows, so only the former's upper bound moves and every other decoded
## range stays byte-identical.
DIAG_STR_ELEM_WRITE_MARKER : usize = 6898000000000000000
## Issue #513 / Types §9.4 — the sema-side ENUM-VARIANT CONSTRUCTOR ARITY class
## (`sema::ENUM_VARIANT_ARITY_DIAG_MARKER`). Its payload is 1024-wide: the low 5 bits are the SUPPLIED
## component count, the next 5 the DECLARED count, and the rest the VARIANT NAME's source offset. It
## sits between the str-element-store and the qualified-private-constant windows, so only the former's
## upper bound moves and every other decoded range stays byte-identical.
DIAG_ENUM_VARIANT_ARITY_MARKER : usize = 6899000000000000000
DIAG_ENUM_VARIANT_ARITY_SLOT : usize = 1024
DIAG_ENUM_VARIANT_ARITY_COUNT_BASE : usize = 32
## The length of the identifier that STARTS at `base + s`. The enum-variant arity diagnostic locates
## itself at the variant NAME, and its message quotes that name, so the renderer needs the name's
## extent — the same source-scan discipline `manifest_value` uses to read `Package`/`Target` back out
## of the buffer. A positive `[A-Za-z0-9_]` classifier (a copy of `lexrt`'s private `is_alnum`, which
## is not exported), never the negative `d_ident_char` list: a variant name can be followed by `}` or
## `]`, which that list admits. Bounded so a corrupt offset cannot walk the buffer.
d_diag_ident_len := fn(base : usize, s : usize) -> usize {
  mut n : usize = 0
  mut scanning := true
  while scanning and n < 64 {
    sv := str_at(base + s + n, 1)
    c := usize(bytes(sv)[0])
    alnum := (c >= 65 and c <= 90) or (c >= 97 and c <= 122) or (c >= 48 and c <= 57) or c == 95
    if alnum { n = n + 1 } else { scanning = false }
  }
  n
}
## Issue #693 / Types §6.2 + §9.4 — the sema-side ENUM-OWNER FIELD ACCESS class
## (`sema::ENUM_FIELD_ACCESS_DIAG_MARKER`). It sits between the unresolved-`::`-head and the comptime
## windows, so only the former's upper bound moves and every other decoded range stays byte-identical.
DIAG_ENUM_FIELD_ACCESS_MARKER : usize = 6902000000000000000
## Issue #1030 option B / Memory §4.5 — the sema-side POINTER-vs-INTEGER COMPARISON class
## (`sema::SEAM_CMP_GRANT_DIAG_MARKER`). It sits between enum-field-access and the comptime window, so
## only the enum window's upper bound moves and every other decoded range stays byte-identical. The
## window is NOT optional: without it the new code decodes as `enum_field_access` and reports a field
## access on an enum value that the program never wrote, with an offset invented by subtracting the wrong
## marker.
DIAG_SEAM_CMP_GRANT_MARKER : usize = 6902500000000000000
## #2055 / Memory §4.5, MEM-17 — the sema-side POINTER ARITHMETIC class (`sema::PTR_ARITH_DIAG_MARKER`):
## a signed offset, `n + p`, or `p - q`, its shape in the low two bits (`sema::ptr_arith_msg` words it).
## It sits between the pointer-vs-integer comparison class and scalar-field-access, so only the seam
## window's upper bound moves.
DIAG_PTR_ARITH_MARKER : usize = 6902750000000000000
## #2057 / Types §4.4, TYP-20 — the sema-side POINTER<->FLOAT BITCAST class (`sema::PTR_FLOAT_CAST_DIAG_MARKER`),
## worded once by `sema::ptr_float_cast_msg`. It sits between the pointer-arithmetic class and
## scalar-field-access, so only the pointer-arithmetic window's upper bound moves.
DIAG_PTR_FLOAT_CAST_MARKER : usize = 6902875000000000000
## #778 / Concurrency §7.8, OP-11 — the sema-side FLOAT REMAINDER class (`sema::FLOAT_REM_DIAG_MARKER`),
## worded once by `sema::float_rem_msg`. It sits between the bitcast class and scalar-field-access, so
## only the bitcast window's upper bound moves.
DIAG_FLOAT_REM_MARKER : usize = 6902937500000000000
## Issue #703 / Types §6.1 — the sema-side SCALAR-OWNER FIELD ACCESS class
## (`sema::SCALAR_FIELD_ACCESS_DIAG_MARKER`). It sits between the pointer-vs-integer comparison class and the
## comptime window, so only the seam window's upper bound moves and every other decoded range stays
## byte-identical.
DIAG_SCALAR_FIELD_ACCESS_MARKER : usize = 6903000000000000000
## Issue #926 / Declarations §7.1 — the sema-side COMPTIME-INITIALIZER-CYCLE class
## (`sema::CONST_CYCLE_DIAG_MARKER`). It sits between the scalar-field-access class and the function-value-owner class
## (`DIAG_FNVAL_FIELD_ACCESS_MARKER`), at the value the integrator allocated in the range chain, so only the scalar window's upper bound moves and every other decoded range stays
## byte-identical. The payload is the declaration's name offset in a four-byte slot.
DIAG_CONST_CYCLE_MARKER : usize = 6903500000000000000
## Issue #1464 / Functions §1.5 + Modules §2 — the sema-side FUNCTION-VALUE-OWNER FIELD ACCESS class
## (`sema::FNVAL_FIELD_ACCESS_DIAG_MARKER`). It sits between the scalar-owner class and the
## numeric-condition class (`DIAG_NUMERIC_COND_MARKER`), at the value the integrator allocated in the
## range chain (each class owns `[its marker, the next class's marker)`), so only the scalar window's
## upper bound moves and every other decoded range stays byte-identical. As with the scalar class, the window is NOT optional: without it the new code decodes
## as `scalar_field_access` and reports a scalar with an offset invented by subtracting the wrong marker.
DIAG_FNVAL_FIELD_ACCESS_MARKER : usize = 6904500000000000000
## Issue #774 / Control Flow §4 — the sema-side BARE-NUMERIC-CONDITION class
## (`sema::NUMERIC_COND_DIAG_MARKER`). It sits between the scalar-owner field-access class and the
## comptime window, so only that class's upper bound moves and every other decoded range stays
## byte-identical. As with its neighbours, the window is NOT optional: without it the new code decodes
## as `scalar_field_access` and reports a field access the program never wrote. NOT 6903500000000000000:
## PR #1461 claims that value for `DIAG_CONST_CYCLE_MARKER`; two classes on one code share one window and
## the first `if` in the decoder wins, so one of the two messages is always wrong. 6905000000000000000
## clears the values already allocated to #1461, #1465 and #1469 and stays below `DIAG_CT_MARKER`.
DIAG_NUMERIC_COND_MARKER : usize = 6905000000000000000
## #1530 / Memory §5.8 (SYN-10) — the sema-side DEFERRED VALUE class (`sema::DEFER_VALUE_DIAG_MARKER`),
## worded once by `sema::defer_value_msg` (with the second refusal of the class, #2051). It sits between the numeric-condition class and the
## call-arity classes, so only the numeric-condition window's upper bound moves.
DIAG_DEFER_VALUE_MARKER : usize = 6905500000000000000
## Functions §3.4, Control Flow §3 — the sema-side BARE EXIT class (`sema::BARE_EXIT_DIAG_MARKER`), worded
## once by `sema::bare_exit_msg`. Only the deferred-value window's upper bound moves.
DIAG_BARE_EXIT_MARKER : usize = 6905700000000000000
## Issue #1822 / Functions §2.3, §5.1 — the sema-side CALL-BINDING classes: too many arguments
## (`sema::CALL_TOO_MANY_DIAG_MARKER`, the enum-variant-arity payload) and an unbound parameter
## (`sema::CALL_UNBOUND_PARAM_DIAG_MARKER`, `(call * SLOT + parameter name) * 4 + kind`, the kinds of
## `sema::CallUnbound` below). They sit between the numeric-condition class and CT, so only the
## former's upper bound moves. A call offset of 0 (dropped, see sema) is not in the located list of
## either renderer, so it renders unlocated rather than at a wrong line.
DIAG_CALL_TOO_MANY_MARKER : usize = 6906000000000000000
DIAG_CALL_UNBOUND_PARAM_MARKER : usize = 6906500000000000000
DIAG_CALL_UNBOUND_PARAM_SLOT : usize = 33554432
## #1915 / #1920 — the third call-binding class, `sema::CALL_RENAMED_GENERIC_DIAG_MARKER`: a bare call
## through a binding that renames a generic function; payload the call's offset times 4.
DIAG_CALL_RENAMED_GENERIC_MARKER : usize = 6916000000000000000
## #1979 / Functions §5.5 (MEM-15) — the fourth call-binding class, `sema::CALL_ALLOC_TYPE_DIAG_MARKER`:
## an elided concrete allocator parameter filled from an ambient of another type; payload the call's
## offset times 4, the two type names from `sema::alloc_type_param_s` / `sema::alloc_type_amb_s`.
DIAG_CALL_ALLOC_TYPE_MARKER : usize = 6916500000000000000
## #1980 / Functions §5.5 (FN-19) — the fifth call-binding class, `sema::CALL_FN19_VARIADIC_DIAG_MARKER`:
## a call to a variadic callee whose allocator parameter a positional argument reaches, ambiguous between
## the allocator and the trailing variadic. The payload packs the call offset and the allocator parameter's
## name offset (`call * SLOT + param`), decoded like CALL_UNBOUND_PARAM but without the kind field. Its
## marker sits above CALL_UNBOUND_PARAM and below CALL_RENAMED_GENERIC, so every other decoded range stays
## byte-identical.
DIAG_CALL_FN19_VARIADIC_MARKER : usize = 6912000000000000000
## `sema::CallUnbound`'s kinds as the payload carries them: an `in` parameter, an `out` / `in out` one,
## an elided allocator with no ambient, and a call ambiguous between eliding the allocator and taking a
## default (ill-formed by FN-16, #1913).
DIAG_CALL_UNBOUND_KIND_PLACE : usize = 1
DIAG_CALL_UNBOUND_KIND_ALLOC : usize = 2
DIAG_CALL_UNBOUND_KIND_ALLOC_OR_DEFAULT : usize = 3
## Is `code` of either call-binding class? One answer for both renderers.
d_is_call_binding := fn(code : usize) -> bool { code >= DIAG_CALL_TOO_MANY_MARKER and code < DIAG_CT_MARKER }
## The call's source offset a call-binding `code` carries.
d_call_binding_span := fn(code : usize) -> usize {
  if code >= DIAG_CALL_ALLOC_TYPE_MARKER { return (code - DIAG_CALL_ALLOC_TYPE_MARKER) / 4 }
  if code >= DIAG_CALL_RENAMED_GENERIC_MARKER { return (code - DIAG_CALL_RENAMED_GENERIC_MARKER) / 4 }
  if code >= DIAG_CALL_FN19_VARIADIC_MARKER { return (code - DIAG_CALL_FN19_VARIADIC_MARKER) / DIAG_CALL_UNBOUND_PARAM_SLOT }
  if code >= DIAG_CALL_UNBOUND_PARAM_MARKER { return ((code - DIAG_CALL_UNBOUND_PARAM_MARKER) / 4) / DIAG_CALL_UNBOUND_PARAM_SLOT }
  (code - DIAG_CALL_TOO_MANY_MARKER) / DIAG_ENUM_VARIANT_ARITY_SLOT
}
## Stream a call-binding `code`'s message to fd 2: the unbound parameter by name, both counts, or the
## callee spelling of a renamed generic.
d_call_binding_msg := fn(code : usize, base : usize, in out a : rt::Arena) {
  if code >= DIAG_CALL_ALLOC_TYPE_MARKER {
    ps := sema::alloc_type_param_s()
    ts := sema::alloc_type_amb_s()
    w15 := rt::fd_str(2, "the call elides an allocator parameter of type `ptr(mut ")
    if ps != 0 { w16 := rt::fd_str(2, str_at(base + ps, d_diag_ident_len(base, ps))) }
    w17 := rt::fd_str(2, ")`, and the ambient allocator supplies `ptr(mut ")
    if ts != 0 { w18 := rt::fd_str(2, str_at(base + ts, d_diag_ident_len(base, ts))) }
    w19 := rt::fd_str(2, ")`: the argument an elision supplies must have the parameter's type, and no conversion applies (Functions §5.5) — pass the allocator explicitly")
  } else if code >= DIAG_CALL_RENAMED_GENERIC_MARKER {
    ## #1920 is the issue for real support: instantiate `M::g` under the call's name.
    sp := (code - DIAG_CALL_RENAMED_GENERIC_MARKER) / 4
    w12 := rt::fd_str(2, "a call through `")
    w13 := rt::fd_str(2, str_at(base + sp, d_diag_ident_len(base, sp)))
    w14 := rt::fd_str(2, "`, an alias that renames a generic function (`f := M::g`, Modules §4.1), is not supported yet, #1920 — call the generic function by its own name or path")
  } else if code >= DIAG_CALL_FN19_VARIADIC_MARKER {
    ps := (code - DIAG_CALL_FN19_VARIADIC_MARKER) % DIAG_CALL_UNBOUND_PARAM_SLOT
    w20 := rt::fd_str(2, "the call is ambiguous between the allocator parameter `")
    if ps != 0 { w21 := rt::fd_str(2, str_at(base + ps, d_diag_ident_len(base, ps))) }
    w22 := rt::fd_str(2, "` and the trailing variadic parameter: a positional argument reaches the allocator, so whether it binds the allocator or the variadic takes it is ill-formed for trailing arguments written out (Functions §5.5, FN-19) — name the allocator beside the positional arguments")
  } else if code >= DIAG_CALL_UNBOUND_PARAM_MARKER {
    raw := code - DIAG_CALL_UNBOUND_PARAM_MARKER
    ps := (raw / 4) % DIAG_CALL_UNBOUND_PARAM_SLOT
    pk := raw % 4
    if pk == DIAG_CALL_UNBOUND_KIND_ALLOC_OR_DEFAULT {
      w10 := rt::fd_str(2, "the call can be read two ways: a positional argument binds the allocator parameter `")
    } else {
      w0 := rt::fd_str(2, "the call leaves parameter `")
    }
    if ps != 0 { w1 := rt::fd_str(2, str_at(base + ps, d_diag_ident_len(base, ps))) }
    if pk == DIAG_CALL_UNBOUND_KIND_ALLOC_OR_DEFAULT {
      w11 := rt::fd_str(2, "`, or the allocator is elided and a parameter with a default takes it; both readings bind every parameter and differ, so the call is ill-formed (Functions §5.5, FN-16) — write the defaulted argument out to pass the allocator, or name the arguments")
    } else if pk == DIAG_CALL_UNBOUND_KIND_ALLOC {
      w9 := rt::fd_str(2, "` unbound: the call elides this allocator parameter (Functions §5.5, FN-16), and no ambient allocator reaches the call (Memory §5.2.1) — pass the allocator, or enclose the call in `alloc::with`; inside one, a call in a lambda body, and one by a name that means more than one thing, is not reached yet (#1846)")
    } else if pk == DIAG_CALL_UNBOUND_KIND_PLACE {
      w2 := rt::fd_str(2, "` unbound: an `out` / `in out` parameter needs a mutable place argument — an `in out` parameter is always bound by one, and binding an `out` by projection is not implemented yet, #1702 (Functions §2.3)")
    } else {
      w3 := rt::fd_str(2, "` unbound: an `in` parameter without a default needs an argument (Functions §2.3, §5.1)")
    }
  } else {
    raw := code - DIAG_CALL_TOO_MANY_MARKER
    w4 := rt::fd_str(2, "the call passes ")
    w5 := rt::fd_int(2, i64(raw % DIAG_ENUM_VARIANT_ARITY_COUNT_BASE), a)
    w6 := rt::fd_str(2, " argument(s) to a function that declares ")
    w7 := rt::fd_int(2, i64((raw / DIAG_ENUM_VARIANT_ARITY_COUNT_BASE) % DIAG_ENUM_VARIANT_ARITY_COUNT_BASE), a)
    w8 := rt::fd_str(2, " parameter(s): a surplus argument binds no parameter (Functions §2.3, §5.1)")
  }
}
## Issue #221 / Modules §3 — the exact qualified private-constant value path. Keep this class distinct
## from the generic located visibility reject and below the comptime range so older codes stay stable.
DIAG_QUALIFIED_PRIVATE_CONST_MARKER : usize = 6900000000000000000
## Issue #580 / Modules §3+§6 + Tooling §5 — the sema-side UNRESOLVED `::`-HEAD class
## (`sema::UNRESOLVED_QUAL_HEAD_DIAG_MARKER`). Its payload is 128-wide: the low 7 bits are the
## head's LENGTH and the rest is the head's source offset, so the renderer can quote the exact
## spelling instead of a bare "unresolved". It sits between the qualified-private-constant and the
## comptime windows, so only the former's upper bound moves and every other decoded range stays
## byte-identical.
DIAG_UNRESOLVED_QUAL_HEAD_MARKER : usize = 6901000000000000000
DIAG_UNRESOLVED_QUAL_HEAD_SLOT : usize = 128
## Issue #857 / Comptime §10 + Types §6.2 — the sema-side UNAPPLIED TYPE FUNCTION class
## (`sema::UNAPPLIED_TYPE_FN_DIAG_MARKER`), payload 128-wide exactly like the unresolved-head class:
## the low 7 bits are the name's LENGTH, the rest its source offset. It sits between the
## unresolved-`::`-head and enum-field-access windows, so only the former's upper bound moves.
DIAG_UNAPPLIED_TYPE_FN_MARKER : usize = 6901500000000000000
## #1981 / Comptime §3.3 (CT-15) — the upper half of that window (`sema::UNSLOTTED_CTOR_DIAG_MARKER`):
## a variant constructor through an unapplied type-function in a position that is no slot, the same
## 128-wide payload (the type-function's name). Rendered in the window's branch.
DIAG_UNSLOTTED_CTOR_MARKER : usize = 6901750000000000000
## CT-12 / Comptime §2.6 — the COMPTIME guard-failure class (shared with sema::comptime_err). Above
## the ambiguous marker so every pre-existing `CheckErr` value decodes byte-for-byte as before; the
## payload uses eight-byte slots (low three bits = the guard kind, the rest = the source offset).
DIAG_CT_MARKER : usize = 6917529027641081856
## Comptime §9.1/§9.2 — a `comptime if` condition that reads a runtime local is rejected before
## emission. The four-byte payload carries the offending source offset, matching sema's class.
DIAG_COMPTIME_COND_MARKER : usize = 7493989779944505344
## Declarations §3.1 / Memory §1.6 — a write to an existing binding without `mut`. This sits above
## the comptime marker and below 2^63, preserving every older CheckErr range while giving both public
## semantic entry points one stable, located message.
DIAG_IMMUTABLE_MARKER : usize = 8070450532247928832
comptime_guard_name := fn(kind : usize) -> str {
  if kind == 1 { return "comptime overflow" }
  if kind == 2 { return "comptime division by zero" }
  if kind == 3 { return "comptime shift out of range" }
  "comptime guard failure"
}
limit_name := fn(kind : usize) -> str {
  if kind == 1 { return "no_comptime" }
  if kind == 2 { return "no_alloc" }
  if kind == 3 { return "freestanding" }
  if kind == 4 { return "no_unchecked" }
  if kind == 5 { return "no_abstractions" }
  "unknown"
}
d_limit_kind := fn(base : usize, s : usize, n : usize) -> usize {
  w := str_at(base + s, n)
  if w == "no_comptime" { return 1 }
  if w == "no_alloc" { return 2 }
  if w == "freestanding" { return 3 }
  if w == "no_unchecked" { return 4 }
  if w == "no_abstractions" { return 5 }
  0
}

## FND-10/11 build-time limits REJECT (§1 item 6 / §5) — the BUILD-path twin of the `check` decode.
## `code` is a `CheckErr`-encoded reject (kind in the low 2 bits, source START offset in the rest)
## returned by `enforce_declared_limits` / `d_check_limits_ceiling` / `enforce_ceiling`. Print a
## SOURCE-LOCATED message (`<what> at line N in <module>`) to stderr, mapping the offset to its owning
## file exactly as the check path does, then abort fail-loud via `panic` (the build path carries no
## error-return channel — a config error is an I3 abort, not a silent relaxation). DORMANT for the
## self-host build (no `@limits`, empty ceiling) → never called → the TOOL-1 fixpoint is unaffected.
d_limit_reject := fn(code : usize, what : str, base : usize, ft : ptr(DFileTab), in out a : rt::Arena) {
  limit := code >= DIAG_LIMIT_MARKER and code < DIAG_AMBIG_MARKER
  mut span := code / 4
  mut lkind : usize = 0
  if limit {
    raw_limit := code - DIAG_LIMIT_MARKER
    span = raw_limit / 8
    lkind = raw_limit % 8
  }
  ## issue #426 — the message is STREAMED to fd 2 piece by piece instead of being assembled in a
  ## fixed `StrBuf`. Its length is not bounded by the compiler (the ` in <module>` tail is the
  ## user's file name; a parse diagnostic quotes the offending lexeme), so any capacity is a wall,
  ## and `rt::sb_byte`'s overflow `panic` REPLACED the diagnostic with `rt: StrBuf overflow` — the
  ## located error the user needed, lost to a crash of the compiler. Same bytes, same order, no cap.
  w0 := rt::fd_str(2, "alatyr: build: ")
  if limit {
    if lkind == DIAG_LINKER_SYMBOL_KIND { w1 := rt::fd_str(2, "duplicate linker symbol") }
    else {
      w1 := rt::fd_str(2, "@limits(")
      w2 := rt::fd_str(2, limit_name(lkind))
      w3 := rt::fd_str(2, ") violation")
    }
  } else {
    w1 := rt::fd_str(2, what)
  }
  if span > 0 or (limit and lkind == DIAG_LINKER_SYMBOL_KIND) {
    ## Map the GLOBAL concatenated-buffer offset back to the owning file (`so[k] <= span < so[k]+sl[k]`)
    ## so the line is FILE-relative and the module is named — never a line counted across earlier files.
    mut fk := 0
    mut fbase : usize = 0
    mut fi : usize = 0
    while fi < ft.n {
      fo := rt::vec_get(deref(ft.so), fi)
      fln := rt::vec_get(deref(ft.sl), fi)
      if span >= fo and span < fo + fln { fk = fi; fbase = fo }
      fi += 1
    }
    w4 := rt::fd_str(2, " at line ")
    ## Issue #523 — a span that is not a source position (`ast::span_is_synthetic`: a parse-time desugar
    ## rebases an AST-arena address into a `src`-relative handle) has NO line, and the walk below would
    ## count newlines from the file base all the way to that handle, reading past the last source byte
    ## for the whole distance. Report line 0 — the "unknown line" value `codegen_reject` already uses
    ## for a span outside the published file table — instead of counting one. `sema` no longer encodes
    ## such a span at all (`sema::diag_span`); this is the second line of defence for any future located
    ## diagnostic that reaches this renderer directly.
    mut line := 1
    if ast::span_is_synthetic(span) { line = 0 } else {
      srcv := str_at(base, span)
      mut ci := fbase
      while ci < span { if bytes(srcv)[ci] == 10 { line = line + 1 } ; ci = ci + 1 }
    }
    w5 := rt::fd_int(2, i64(line), a)
    win := rt::fd_str(2, " in ")
    wm := rt::fd_str(2, str_at(base + rt::vec_get(deref(ft.ns), fk), rt::vec_get(deref(ft.nl), fk)))
  }
  w4 := rt::fd_str(2, "\n")
  panic("")
}

## sema-on-build REJECT (§1 item 6 / §5) — the BUILD-path twin of the `check_files` decode. `code` is
## the `CheckErr` verdict returned by `sema::check_program` (kind in the low 2 bits — 1 unbound name,
## 2 type mismatch, 3 duplicate name — the source START offset in the rest, `code / 4`). Print the SAME
## source-LOCATED `alatyr: check: <kind> at line N in <module>` message the `check` subcommand renders,
## mapping the offset to its owning file, then abort fail-loud via `panic` (the build path carries no
## error-return channel — an ill-typed program is an I3 abort before any GAS is emitted). Never fires for
## the self-host build: sema accepts the whole src/ tree → `code == 0` → not called → GAS byte-identical
## → the TOOL-1 fixpoint is unaffected. Modeled on `d_limit_reject` (own StrBuf + `ptr(DFileTab)`), the
## proven-compiling shape — NOT a shared helper over the four raw file Vecs (that form miscompiled here).
d_sema_reject := fn(code : usize, base : usize, ft : ptr(DFileTab), in out a : rt::Arena) {
  limit := code >= DIAG_LIMIT_MARKER and code < DIAG_AMBIG_MARKER
  immutable := code >= DIAG_IMMUTABLE_MARKER
  ctcond := code >= DIAG_COMPTIME_COND_MARKER and code < DIAG_IMMUTABLE_MARKER
  ctg := code >= DIAG_CT_MARKER and code < DIAG_COMPTIME_COND_MARKER
  global_init_call := code >= DIAG_GLOBAL_INIT_CALL_MARKER and code < DIAG_STANDARD_TUPLE_GLOBAL_MARKER
  gagg := code >= DIAG_GLOBAL_AGG_MARKER and code < DIAG_GLOBAL_INIT_CALL_MARKER
  private_const := code >= DIAG_QUALIFIED_PRIVATE_CONST_MARKER and code < DIAG_UNRESOLVED_QUAL_HEAD_MARKER
  unresolved_qual_head := code >= DIAG_UNRESOLVED_QUAL_HEAD_MARKER and code < DIAG_UNAPPLIED_TYPE_FN_MARKER
  unapplied_type_fn := code >= DIAG_UNAPPLIED_TYPE_FN_MARKER and code < DIAG_ENUM_FIELD_ACCESS_MARKER
  enum_field_access := code >= DIAG_ENUM_FIELD_ACCESS_MARKER and code < DIAG_SEAM_CMP_GRANT_MARKER
  seam_cmp_grant := code >= DIAG_SEAM_CMP_GRANT_MARKER and code < DIAG_PTR_ARITH_MARKER
  ptr_arith := code >= DIAG_PTR_ARITH_MARKER and code < DIAG_PTR_FLOAT_CAST_MARKER
  ptr_float_cast := code >= DIAG_PTR_FLOAT_CAST_MARKER and code < DIAG_FLOAT_REM_MARKER
  float_rem := code >= DIAG_FLOAT_REM_MARKER and code < DIAG_SCALAR_FIELD_ACCESS_MARKER
  scalar_field_access := code >= DIAG_SCALAR_FIELD_ACCESS_MARKER and code < DIAG_CONST_CYCLE_MARKER
  const_cycle := code >= DIAG_CONST_CYCLE_MARKER and code < DIAG_FNVAL_FIELD_ACCESS_MARKER
  fnval_field_access := code >= DIAG_FNVAL_FIELD_ACCESS_MARKER and code < DIAG_NUMERIC_COND_MARKER
  numeric_cond := code >= DIAG_NUMERIC_COND_MARKER and code < DIAG_DEFER_VALUE_MARKER
  defer_value := code >= DIAG_DEFER_VALUE_MARKER and code < DIAG_BARE_EXIT_MARKER
  bare_exit := code >= DIAG_BARE_EXIT_MARKER and code < DIAG_CALL_TOO_MANY_MARKER
  call_binding := d_is_call_binding(code)
  multidim_array_field := code >= DIAG_MULTIDIM_ARRAY_FIELD_MARKER and code < DIAG_NESTED_ARRAY_PARAM_MARKER
  nested_array_param := code >= DIAG_NESTED_ARRAY_PARAM_MARKER and code < DIAG_BRAND_CONVERSION_MARKER
  brand_conv := code >= DIAG_BRAND_CONVERSION_MARKER and code < DIAG_SIGNEDNESS_CONVERSION_MARKER
  sign_conv := code >= DIAG_SIGNEDNESS_CONVERSION_MARKER and code < DIAG_SAME_SCOPE_REDECL_MARKER
  same_scope_redecl := code >= DIAG_SAME_SCOPE_REDECL_MARKER and code < DIAG_STR_ELEM_WRITE_MARKER
  str_elem_write := code >= DIAG_STR_ELEM_WRITE_MARKER and code < DIAG_ENUM_VARIANT_ARITY_MARKER
  enum_variant_arity := code >= DIAG_ENUM_VARIANT_ARITY_MARKER and code < DIAG_QUALIFIED_PRIVATE_CONST_MARKER
  enum_dup_disc := code >= DIAG_ENUM_DUP_DISC_MARKER and code < DIAG_MULTIDIM_ARRAY_FIELD_MARKER
  multidim_array := code >= DIAG_LOCAL_MULTIDIM_ARRAY_MARKER and code < DIAG_ENUM_DUP_DISC_MARKER
  packed_array := code >= DIAG_PACKED_ARRAY_MARKER and code < DIAG_LOCAL_MULTIDIM_ARRAY_MARKER
  enum_global_array := code >= DIAG_ENUM_GLOBAL_ARRAY_MARKER and code < DIAG_PACKED_ARRAY_MARKER
  tuple_global := code >= DIAG_STANDARD_TUPLE_GLOBAL_MARKER and code < DIAG_ENUM_GLOBAL_ARRAY_MARKER
  unknown_ctor := code >= DIAG_UNKNOWN_TYPE_CONSTRUCTOR_MARKER and code < DIAG_MANIFEST_VALUE_MARKER
  manifest_value := code >= DIAG_MANIFEST_VALUE_MARKER and code < DIAG_SCALAR_CONVERSION_MARKER
  agg_conv := code >= DIAG_AGG_SCALAR_CONVERSION_MARKER and code < DIAG_GLOBAL_AGG_MARKER
  conv := code >= DIAG_SCALAR_CONVERSION_MARKER and code < DIAG_AGG_SCALAR_CONVERSION_MARKER
  ambig := code >= DIAG_AMBIG_MARKER and code < DIAG_SCALAR_CONVERSION_MARKER
  mut raw := code
  mut kind := 0
  mut span : usize = 0
  if limit {
    raw = code - DIAG_LIMIT_MARKER
    kind = raw % 8
    span = raw / 8
  } else if immutable {
    raw = code - DIAG_IMMUTABLE_MARKER
    span = raw / 4
  } else if ctcond {
    raw = code - DIAG_COMPTIME_COND_MARKER
    span = raw / 4
  } else if ctg {
    raw = code - DIAG_CT_MARKER
    kind = raw % 8
    span = raw / 8
  } else if gagg {
    raw = code - DIAG_GLOBAL_AGG_MARKER
    span = raw / 4
  } else if global_init_call {
    raw = code - DIAG_GLOBAL_INIT_CALL_MARKER
    span = raw / 4
  } else if enum_global_array {
    raw = code - DIAG_ENUM_GLOBAL_ARRAY_MARKER
    span = raw / 4
  } else if packed_array {
    raw = code - DIAG_PACKED_ARRAY_MARKER
    span = raw / 4
  } else if multidim_array_field {
    raw = code - DIAG_MULTIDIM_ARRAY_FIELD_MARKER
    span = raw / 4
  } else if nested_array_param {
    raw = code - DIAG_NESTED_ARRAY_PARAM_MARKER
    span = raw / 4
  } else if brand_conv {
    raw = code - DIAG_BRAND_CONVERSION_MARKER
    span = raw / 4
  } else if sign_conv {
    raw = code - DIAG_SIGNEDNESS_CONVERSION_MARKER
    span = raw / 4
  } else if same_scope_redecl {
    raw = code - DIAG_SAME_SCOPE_REDECL_MARKER
    span = raw / 4
  } else if str_elem_write {
    raw = code - DIAG_STR_ELEM_WRITE_MARKER
    span = raw / 4
  } else if enum_variant_arity {
    raw = code - DIAG_ENUM_VARIANT_ARITY_MARKER
    span = raw / DIAG_ENUM_VARIANT_ARITY_SLOT
  } else if private_const {
    raw = code - DIAG_QUALIFIED_PRIVATE_CONST_MARKER
    span = raw / 4
  } else if enum_field_access {
    raw = code - DIAG_ENUM_FIELD_ACCESS_MARKER
    span = raw / 4
  } else if seam_cmp_grant {
    raw = code - DIAG_SEAM_CMP_GRANT_MARKER
    span = raw / 4
  } else if ptr_arith {
    raw = code - DIAG_PTR_ARITH_MARKER
    span = raw / 4
  } else if ptr_float_cast {
    raw = code - DIAG_PTR_FLOAT_CAST_MARKER
    span = raw / 4
  } else if float_rem {
    raw = code - DIAG_FLOAT_REM_MARKER
    span = raw / 4
  } else if fnval_field_access {
    raw = code - DIAG_FNVAL_FIELD_ACCESS_MARKER
    span = raw / 4
  } else if numeric_cond {
    raw = code - DIAG_NUMERIC_COND_MARKER
    span = raw / 4
  } else if defer_value {
    raw = code - DIAG_DEFER_VALUE_MARKER
    span = raw / 4
  } else if bare_exit {
    raw = code - DIAG_BARE_EXIT_MARKER
    span = raw / 4
  } else if call_binding {
    span = d_call_binding_span(code)
  } else if scalar_field_access {
    raw = code - DIAG_SCALAR_FIELD_ACCESS_MARKER
    span = raw / 4
  } else if const_cycle {
    raw = code - DIAG_CONST_CYCLE_MARKER
    span = raw / 4
  } else if unresolved_qual_head {
    raw = code - DIAG_UNRESOLVED_QUAL_HEAD_MARKER
    span = raw / DIAG_UNRESOLVED_QUAL_HEAD_SLOT
  } else if unapplied_type_fn {
    raw = code - DIAG_UNAPPLIED_TYPE_FN_MARKER
    if code >= DIAG_UNSLOTTED_CTOR_MARKER { raw = code - DIAG_UNSLOTTED_CTOR_MARKER }
    span = raw / DIAG_UNRESOLVED_QUAL_HEAD_SLOT
  } else if enum_dup_disc {
    raw = code - DIAG_ENUM_DUP_DISC_MARKER
    span = raw / 4
  } else if multidim_array {
    raw = code - DIAG_LOCAL_MULTIDIM_ARRAY_MARKER
    span = raw / 4
  } else if tuple_global {
    raw = code - DIAG_STANDARD_TUPLE_GLOBAL_MARKER
    span = raw / 4
  } else if unknown_ctor {
    raw = code - DIAG_UNKNOWN_TYPE_CONSTRUCTOR_MARKER
    span = raw / 4
  } else if manifest_value {
    raw = code - DIAG_MANIFEST_VALUE_MARKER
    span = raw / 4
  } else if agg_conv {
    raw = code - DIAG_AGG_SCALAR_CONVERSION_MARKER
    span = raw / 4
  } else if conv {
    raw = code - DIAG_SCALAR_CONVERSION_MARKER
    span = raw / 4
  } else {
    if ambig { raw = code - DIAG_AMBIG_MARKER }
    kind = raw % 4
    span = raw / 4
  }
  ## issue #426 — the message is STREAMED to fd 2 piece by piece instead of being assembled in a
  ## fixed `StrBuf`. Its length is not bounded by the compiler (the ` in <module>` tail is the
  ## user's file name; a parse diagnostic quotes the offending lexeme), so any capacity is a wall,
  ## and `rt::sb_byte`'s overflow `panic` REPLACED the diagnostic with `rt: StrBuf overflow` — the
  ## located error the user needed, lost to a crash of the compiler. Same bytes, same order, no cap.
  w0 := rt::fd_str(2, "alatyr: check: ")
  ## The KIND + SOURCE SPAN are only reliable when the failure propagated through the `CheckErr`
  ## channel (`span > 0`); many checks poison via `mark_failed`, which carries no span, so `code` is
  ## then the default `unbound_err(0,0)` == 1. The standard-byte tuple global fence is also a located
  ## CheckErr when its declaration starts at byte offset 0, so keep that dedicated class in the located
  ## branch. Other zero-span failures remain honest unlocated messages.
  if span > 0 or ctcond or tuple_global or enum_global_array or packed_array or multidim_array or enum_dup_disc or multidim_array_field or nested_array_param or brand_conv or sign_conv or same_scope_redecl or str_elem_write or enum_variant_arity or private_const or unresolved_qual_head or unapplied_type_fn or enum_field_access or seam_cmp_grant or ptr_arith or ptr_float_cast or float_rem or scalar_field_access or fnval_field_access or numeric_cond or defer_value or bare_exit or const_cycle or global_init_call or unknown_ctor or manifest_value {
    if limit {
      wk0 := rt::fd_str(2, "@limits(")
      wk1 := rt::fd_str(2, limit_name(kind))
      wk2 := rt::fd_str(2, ") violation")
    } else if immutable { wki := rt::fd_str(2, "immutable binding") }
    else if ctcond { wkcc := rt::fd_str(2, "comptime if condition must be comptime-known (runtime-dependent value)") }
    else if ctg { wkc := rt::fd_str(2, comptime_guard_name(kind)) }
    else if gagg { wkg := rt::fd_str(2, "whole-value assignment of a NON-LITERAL aggregate to a mutable STRUCT global is unsupported (would silently drop words) — assign fields individually, or copy through a local") }
    else if global_init_call { wkgc := rt::fd_str(2, "a CONST module-level global initialized by a runtime CALL returning an aggregate is unsupported — global initializers must be compile-time constants; build the value inside a function") }
    else if enum_global_array { wkea := rt::fd_str(2, "an ENUM-element ARRAY GLOBAL element in a VALUE position is not supported yet (bind it first or match it directly)") }
    else if packed_array { wkpa := rt::fd_str(2, "an initialized local array literal whose element is a @packed struct is not supported (byte-precise array stride is a deferred slice)") }
    else if enum_dup_disc { wkedd := rt::fd_str(2, "two enum variants resolve to the same discriminant value — spec Types §6.2 makes that ill-formed; rejected in check rather than emitted with an ambiguous tag") }
    else if multidim_array_field { wkmda := rt::fd_str(2, "a fixed-array field whose element is another fixed array is not supported yet — nested array-field addressing is not implemented; rejected rather than silently miscompiled") }
    else if nested_array_param { wknap := rt::fd_str(2, "a nested fixed-array parameter is not supported yet — nested parameter addressing is not implemented; rejected rather than silently miscompiled") }
    else if brand_conv { wkbc := rt::fd_str(2, "implicit brand conversion: a brand has a distinct nominal identity and every brand conversion is explicit (Types §4.2/§4.3) — write the constructor form `T(v)`; two SIBLING brands do not convert into each other at all (§5.4), so route one through the block they share, as `A(u64(b))`") }
    else if sign_conv and (code - DIAG_SIGNEDNESS_CONVERSION_MARKER) % 4 == DIAG_SIGNEDNESS_SINK_RESULT { wkscr := rt::fd_str(2, "implicit signed/unsigned conversion: the returned value is an integer of the opposite signedness to the declared result, and a signed<->unsigned conversion is a numeric conversion, always explicit (Types §4.2/§4.3) - convert the value with the constructor form `T(v)`, or declare the binding with the type it is returned as (an unannotated integer literal is an `i64`, Types §9.1)") }
    else if sign_conv { wksc := rt::fd_str(2, "implicit signed/unsigned conversion: the two operands are integers of opposite signedness, and a signed<->unsigned conversion is a numeric conversion, always explicit (Types §4.2/§4.3) - convert one operand with the constructor form `T(v)`, or declare the binding with the type it is used as (an unannotated integer literal is an `i64`, Types §9.1)") }
    else if same_scope_redecl { wkssr := rt::fd_str(2, "a name already bound in this scope cannot be re-declared (Declarations §6.2) — use `=` to assign to the existing binding, or choose another name") }
    else if str_elem_write { wkstr := rt::fd_str(2, "str element store: str is [u8] and its bytes are read-only — mut moves the binding, not the bytes (Types §7 / Memory §3.3)") }
    else if enum_variant_arity {
      wkeva0 := rt::fd_str(2, "enum variant constructor arity: `")
      wkeva1 := rt::fd_str(2, str_at(base + span, d_diag_ident_len(base, span)))
      wkeva2 := rt::fd_str(2, "` declares ")
      wkeva3 := rt::fd_int(2, i64((raw / DIAG_ENUM_VARIANT_ARITY_COUNT_BASE) % DIAG_ENUM_VARIANT_ARITY_COUNT_BASE), a)
      wkeva4 := rt::fd_str(2, " component(s), ")
      wkeva5 := rt::fd_int(2, i64(raw % DIAG_ENUM_VARIANT_ARITY_COUNT_BASE), a)
      wkeva6 := rt::fd_str(2, " supplied — Types §9.4 gives an omitted component no value (there is no implicit zero-initialization); supply every component the variant declares")
    }
    else if multidim_array { wkmda := rt::fd_str(2, "a local [[u8; 2]; 2] or [[u64; 2]; 2] is not supported yet (nested fixed-array lowering is not safe)") }
    else if private_const { wkv := rt::fd_str(2, sema::private_member_msg(base, span)) }
    else if enum_field_access { wkefa := rt::fd_str(2, "a FIELD ACCESS on an ENUM value: an enum value is a discriminant plus ONE variant's payload and has no fields at all (Types §6.2/§9.4) — reach the payload through `match` and its binding patterns, not through a field name") }
    else if seam_cmp_grant { wscg := rt::fd_str(2, "a COMPARISON between a POINTER and an INTEGER outside `unchecked`: `p == 0` tests a fabricated pointer for null without `Option` (#1030 option B, Memory §4.5) — compare at one type, or spell the crossing inside `unchecked { … }`") }
    else if ptr_arith { wscgpa := rt::fd_str(2, sema::ptr_arith_msg(raw)) }
    else if ptr_float_cast { wpfc := rt::fd_str(2, sema::ptr_float_cast_msg(raw)) }
    else if float_rem { wfr := rt::fd_str(2, sema::float_rem_msg()) }
    else if fnval_field_access { wkfva := rt::fd_str(2, "a FIELD ACCESS on a FUNCTION VALUE: `.` selects a struct or union field, a tuple position `.N`, or a UFCS call (Modules §2), and a function value is one machine word, a code address (Functions §1.5) — a function value has no field to name") }
    else if call_binding { d_call_binding_msg(code, base, a) }
    else if numeric_cond { wknc := rt::fd_str(2, "a NUMERIC value used as a CONDITION: a numeric scalar is not truthy and provides no `is_true` (Control Flow §4, Stdlib §2.1) — a numeric condition uses an explicit comparison yielding `bool`, `if n != 0 { … }`, and a bare numeric condition is ill-formed") }
    else if defer_value { wkncdv := rt::fd_str(2, sema::defer_value_msg(raw)) }
    else if bare_exit { wbx := rt::fd_str(2, sema::bare_exit_msg(raw)) }
    else if scalar_field_access { wksfa := rt::fd_str(2, "a FIELD ACCESS on a SCALAR value: `.` selects a struct or union field, a tuple position `.N`, or a struct field through a pointer (Modules §2, Types §6.1), and a scalar has no field to name") }
    else if const_cycle {
      wccc0 := rt::fd_str(2, "a COMPTIME INITIALIZER CYCLE: `")
      wccc1 := rt::fd_str(2, str_at(base + span, d_diag_ident_len(base, span)))
      wccc2 := rt::fd_str(2, "` reaches back to itself through its initializer — a module-level binding's initializer must be compile-time-known and comptime initializers are evaluated in dependency order, so a cycle among them has no order to evaluate it in (Declarations §7.1); give it a value that does not reach back to itself")
    }
    else if unapplied_type_fn and code >= DIAG_UNSLOTTED_CTOR_MARKER {
      wkua5 := rt::fd_str(2, "the variant constructor's type function `")
      wkua6 := rt::fd_str(2, str_at(base + span, raw % DIAG_UNRESOLVED_QUAL_HEAD_SLOT))
      wkua7 := rt::fd_str(2, "` takes its type arguments from the slot the constructor fills, and here there is none (an inferred binding, an operator's operand, a `match` scrutinee, or an argument to an overload set) and no argument determines them: write them, `")
      wkua8 := rt::fd_str(2, str_at(base + span, raw % DIAG_UNRESOLVED_QUAL_HEAD_SLOT))
      wkua9 := rt::fd_str(2, "(T).…` (Comptime §3.3)")
    }
    else if unapplied_type_fn {
      wkua0 := rt::fd_str(2, "type function `")
      wkua1 := rt::fd_str(2, str_at(base + span, raw % DIAG_UNRESOLVED_QUAL_HEAD_SLOT))
      wkua2 := rt::fd_str(2, "` is not a type until it is applied: a type position needs type arguments, write `")
      wkua3 := rt::fd_str(2, str_at(base + span, raw % DIAG_UNRESOLVED_QUAL_HEAD_SLOT))
      wkua4 := rt::fd_str(2, "(T)` (Comptime §10, Types §6.2)")
    }
    else if unresolved_qual_head {
      wkuqh0 := rt::fd_str(2, "no module, type, or alias named `")
      wkuqh1 := rt::fd_str(2, str_at(base + span, raw % DIAG_UNRESOLVED_QUAL_HEAD_SLOT))
      wkuqh2 := rt::fd_str(2, "` is in scope here — a `::` head must name a module, a type, an alias to one, or an intrinsic namespace (Modules §3/§6); check the spelling or add the import")
    }
    else if tuple_global { wktg := rt::fd_str(2, "a standard-layout byte tuple global is not supported yet (global storage is word-based)") }
    else if unknown_ctor { wku := rt::fd_str(2, "unknown type constructor") }
    else if manifest_value {
      if str_at(base + span, 7) == "Package" {
        wkm := rt::fd_str(2, "manifest-only structure Package cannot be constructed from ordinary source")
      } else {
        wkm := rt::fd_str(2, "manifest-only structure Target cannot be constructed from ordinary source")
      }
    }
    else if agg_conv { wkac := rt::fd_str(2, "builtin scalar conversion needs a scalar operand — a struct/enum operand requires a matching @convert fn(U) -> T (Types §4.6 / TYP-6)") }
    else if conv { wksc := rt::fd_str(2, "scalar conversion requires exactly one operand (Types §4.6)") }
    else if ambig { wk := rt::fd_str(2, "ambiguous call") }
    else if kind == 1 { wk := rt::fd_str(2, "unbound name") }
    else if kind == 2 { wk := rt::fd_str(2, "type mismatch") }
    else if kind == 3 { wk := rt::fd_str(2, "duplicate name") }
    else { wk := rt::fd_str(2, "invalid") }
    mut fk := 0
    mut fbase : usize = 0
    mut fi : usize = 0
    while fi < ft.n {
      fo := rt::vec_get(deref(ft.so), fi)
      fln := rt::vec_get(deref(ft.sl), fi)
      if span >= fo and span < fo + fln { fk = fi; fbase = fo }
      fi += 1
    }
    w1 := rt::fd_str(2, " at line ")
    ## Issue #523 — a span that is not a source position (`ast::span_is_synthetic`: a parse-time desugar
    ## rebases an AST-arena address into a `src`-relative handle) has NO line, and the walk below would
    ## count newlines from the file base all the way to that handle, reading past the last source byte
    ## for the whole distance. Report line 0 — the "unknown line" value `codegen_reject` already uses
    ## for a span outside the published file table — instead of counting one. `sema` no longer encodes
    ## such a span at all (`sema::diag_span`); this is the second line of defence for any future located
    ## diagnostic that reaches this renderer directly.
    mut line := 1
    if ast::span_is_synthetic(span) { line = 0 } else {
      srcv := str_at(base, span)
      mut ci := fbase
      while ci < span { if bytes(srcv)[ci] == 10 { line = line + 1 } ; ci = ci + 1 }
    }
    w2 := rt::fd_int(2, i64(line), a)
    win := rt::fd_str(2, " in ")
    wm := rt::fd_str(2, str_at(base + rt::vec_get(deref(ft.ns), fk), rt::vec_get(deref(ft.nl), fk)))
  } else if kind == 3 {
    wd := rt::fd_str(2, "duplicate name")
  } else {
    wu := rt::fd_str(2, "type error (location not tracked)")
  }
  w4 := rt::fd_str(2, "\n")
  panic("")
}

## FND-11 (Tooling §2.3) — a file's `@limits(…)` may only be STRICTER than the manifest `limits`
## CEILING: every ceiling limit MUST appear in that file's `@limits` list. A module with NO `@limits`
## marker inherits the ceiling (nothing to check). A marker that OMITS a ceiling limit is a laxer-than-
## ceiling contract → reject (the caller aborts fail-loud with a located diagnostic; an I3 config error,
## not a silent relaxation). Returns a `CheckErr`-encoded reject located at the offending marker's limit
## list (`1 + ret_ts * 4`), or 0 when every file conforms. The ceiling lists BARE limit names (as
## `@limits` does). DORMANT when the ceiling is empty — the self-host build's package.al declares no
## `limits`, so no ceiling → this returns 0 at once → GAS byte-identical → the TOOL-1 fixpoint is
## unaffected. The `@limits` marker is a kind-0/arity-99 decl whose `ret` span is its FULL limit list
## (parser); scanned against every such marker in the combined tree.
d_check_limits_ceiling := fn(ceiling : str, decls : ptr(rt::Vec), src : ptr(u8)) -> usize {
  if ceiling.len == 0 { return 0 }
  cbase := unchecked bitcast(usize, ceiling.ptr)
  cnt := rt::vec_len(deref(decls))
  mut ci : usize = 0
  while ci < ceiling.len {
    if d_lim_delim(str_at(cbase + ci, 1)) {
      ci += 1
    } else {
      mut cj := ci
      while cj < ceiling.len and not d_lim_delim(str_at(cbase + cj, 1)) { cj += 1 }
      ## the ceiling name [ci, cj) must be present in EVERY module's @limits marker
      mut k : usize = 0
      while k < cnt {
        d := deref(decl_get(decls, k))
        if d.kind == 0 and d.arity == 99 and d.ret_tl != 0 {
          if not d_word_in_list(cbase, ci, cj - ci, unchecked bitcast(usize, src), d.ret_ts, d.ret_tl) {
            return DIAG_LIMIT_MARKER + d.ret_ts * 8 + d_limit_kind(cbase, ci, cj - ci)
          }
        }
        k += 1
      }
      ci = cj
    }
  }
  0
}

pub compile_files := fn(paths : str, in out a : Arena, entry : str, ceiling : str, spanbase : usize) -> strbuf::StrBuf {
  return compile_files_mode(paths, a, false, entry, ceiling, "", spanbase, false)
}

## Library artifact variant of `compile_files`: retain only `pub`/`@export` API roots, omit executable
## wrappers and test declarations, and leave the resulting GAS ready for object/archive assembly.
pub compile_files_library := fn(paths : str, in out a : Arena, ceiling : str) -> strbuf::StrBuf {
  return compile_files_mode(paths, a, false, "", ceiling, "", 0, true)
}

## Select the package artifact's front-end roots while keeping the returned GAS shape identical for
## executable callers. Library targets deliberately receive no executable entry symbol or span table;
## object/archive assembly consumes the combined stream directly.
pub compile_files_target := fn(paths : str, in out a : Arena, entry : str, ceiling : str, spanbase : usize, library_mode : bool) -> strbuf::StrBuf {
  if library_mode { return compile_files_library(paths, a, ceiling) }
  return compile_files(paths, a, entry, ceiling, spanbase)
}

## TOOL-6/P3: scalar accessors keep the cli → driver boundary independent of StrBuf copying.
pub interface_summary_ptr := fn() -> usize { ifc::summary_ptr() }
pub interface_summary_len := fn() -> usize { ifc::summary_len() }

## Tooling §2.7 — forward the manifest's selected `build.<name>` facts to the lower's fold globals. A thin
## `cli → driver → lower` hop (the proven adjacency; a direct `cli → lower` call is not resolved by the
## lean module linker). `p`/`n` are the (ptr, len) of the `name=value\n` profile-flag blob.
pub set_build_flags := fn(p : usize, n : usize) -> i64 {
  return lower::set_build_flags(p, n)
}

## Tooling §2.7 / TOOL-17 — forward the selected artifact kind across the qualified child-module
## boundary. `lower.al` is intentionally not part of this seam: ctfold owns the target-kind fact and
## folds it wherever the lower's comptime condition evaluator is reached.
pub set_target_kind := fn(kind : usize) -> i64 {
  lower_rc := lower::ctfold::set_target_kind(kind)
  sema_rc := sema::set_target_kind(kind)
  return lower_rc + sema_rc
}

## Tooling §2.7 / TOOL-17 — forward the selected x86 code-size enum as a scalar. Keep this beside
## target.kind; lower::ctfold owns the comptime fact and src/lower.al stays outside this slice.
pub set_target_code_size := fn(code_size : usize) -> i64 {
  lower_rc := lower::ctfold::set_target_code_size(code_size)
  sema_rc := sema::set_target_code_size(code_size)
  return lower_rc + sema_rc
}

## Tooling §2.7 / TOOL-18 — publish the fully resolved Machine projections to both semantic and lower
## consumers. Keeping this as one driver seam prevents `check` and artifact lowering from falling back
## to different host-shaped defaults.
pub set_target_model := fn(arch : usize, os : usize, env : usize, container : usize, startup : usize, subsystem : usize) -> i64 {
  lower_rc := lower::ctfold::set_target_model(arch, os, env, container, startup, subsystem)
  sema_rc := sema::set_target_model(arch, os, env, container, startup, subsystem)
  return lower_rc + sema_rc
}

## Cross-target `test` is routed through the existing non-x86 multi-file front end. These scalars keep
## the path-list and test selection out of aggregate parameters, which the lean self-host lower does
## not reliably copy across a module boundary.
mut D_RAW_PATHS : usize = 0
mut D_TEST_MODE : usize = 0
mut D_TEST_FILTER_P : usize = 0
mut D_TEST_FILTER_N : usize = 0
mut D_TEST_ENTRY_P : usize = 0
mut D_TEST_ENTRY_N : usize = 0

pub set_cross_test_filter := fn(p : usize, n : usize) -> i64 {
  D_TEST_FILTER_P = p
  D_TEST_FILTER_N = n
  return 0
}

pub compile_files_cross_test := fn(paths : str, in out a : Arena, backend : usize, ceiling : str) -> strbuf::StrBuf {
  ## `test` already ran the canonical x86-shaped check before entering this path. The backend front end
  ## below must receive the package's complete newline-joined module list, not reinterpret that list as
  ## one filesystem path and silently fall back to only the final source file.
  D_RAW_PATHS = 1
  D_TEST_MODE = 1
  D_TEST_ENTRY_P = TEST_ENTRY_P
  D_TEST_ENTRY_N = TEST_ENTRY_N
  mut out := d_compile_file_multi(paths, backend)
  D_RAW_PATHS = 0
  D_TEST_MODE = 0
  D_TEST_FILTER_P = 0
  D_TEST_FILTER_N = 0
  D_TEST_ENTRY_P = 0
  D_TEST_ENTRY_N = 0
  out
}

## TOOL-5 — the CLI forwards the optional test description filter as raw pointer/length facts. Keeping
## the boundary scalar avoids the lean lower's fragile aggregate-string copyback across cli → driver.
mut TEST_FILTER_P : usize = 0
mut TEST_FILTER_N : usize = 0
mut TEST_JOBS : usize = 1
## TOOL-7 — the PACKAGE's entry symbol (`Target.entry`, default `_start`) for the current `test`
## invocation, forwarded as scalar (ptr, len) facts for the same reason as the filter. The test
## artifact EXCLUDES the declaration that emits it; empty means the default `_start`.
mut TEST_ENTRY_P : usize = 0
mut TEST_ENTRY_N : usize = 0
pub set_test_entry := fn(p : usize, n : usize) -> i64 {
  TEST_ENTRY_P = p
  TEST_ENTRY_N = n
  return 0
}
pub set_test_filter := fn(p : usize, n : usize) -> i64 {
  TEST_FILTER_P = p
  TEST_FILTER_N = n
  return 0
}
pub set_test_jobs := fn(jobs : usize) -> i64 {
  TEST_JOBS = jobs
  return 0
}

## The `test` path — the artifact is `testrun`'s runner plus every `@test` fn (kind 5, emitted under
## `__test<i>` by the lower), and its exit status is the number of failures (TOOL-5).
## TOOL-7 — in TEST mode the `entry` argument names the PACKAGE's entry symbol, which this artifact
## EXCLUDES (the runner supplies its own `_start`); in build mode the same argument names the entry the
## artifact links WITH. One notion, one parameter.
d_test_entry := fn() -> str {
  mut e := "_start"
  if TEST_ENTRY_N != 0 { e = str_at(unchecked bitcast(ptr(u8), TEST_ENTRY_P), TEST_ENTRY_N) }
  e
}

pub compile_files_test := fn(paths : str, in out a : Arena) -> strbuf::StrBuf {
  filter := str_at(unchecked bitcast(ptr(u8), TEST_FILTER_P), TEST_FILTER_N)
  pkg_entry := d_test_entry()
  return compile_files_mode(paths, a, true, pkg_entry, "", filter, 0, false)
}

## The `ceiling` is the manifest `limits` list (FND-11), forwarded so a TEST build honours the same ceiling
## `check`/`build`/`run` do. It was hard-coded empty here, so `alatyr test` compiled a package whose module
## declared a laxer `@limits` than the package allows — the one command whose job is to tell you the package
## is sound. Empty for a bare file list, exactly as before.
pub compile_files_test_with_options := fn(paths : str, in out a : Arena, ceiling : str) -> strbuf::StrBuf {
  filter := str_at(unchecked bitcast(ptr(u8), TEST_FILTER_P), TEST_FILTER_N)
  pkg_entry := d_test_entry()
  return compile_files_mode(paths, a, true, pkg_entry, ceiling, filter, 0, false)
}

## #2070 — the tokens of module `k`, for a front end that parses every module twice. The two passes read the
## same text, so a program whose source is at most `D_KEEP_TOKENS_MAX` bytes keeps the first pass's tokens;
## a larger one (the compiler itself) lexes again into the same room, one module at a time. `kept` holds
## three words per module lexed so far: its token list's address, length and capacity.
D_KEEP_TOKENS_MAX : usize = 4194304
d_module_tokens := fn(in out tokar : rt::Arena, in out kept : rt::Vec, keep : bool, k : usize, base : usize, soff : usize, slen : usize) -> rt::Vec {
  if keep and rt::vec_len(kept) > k * 3 {
    at := rt::vec_get(kept, k * 3)
    ln := rt::vec_get(kept, k * 3 + 1)
    cp := rt::vec_get(kept, k * 3 + 2)
    return rt::Vec(data = rt::rec_at(at), len = ln, cap = cp)
  }
  if not keep { tokar.off = 0 }
  mut toks := rt::vec_cap(tokar, slen + 16)
  zt := lexrt::lex_rt(str_at(base + soff, slen), soff, toks, tokar)
  if keep {
    ## unchecked-ok: the list's address as a table word; it lives in `tokar`, which this keeps
    at := unchecked bitcast(usize, toks.data)
    rt::vec_push(kept, at)
    rt::vec_push(kept, toks.len)
    rt::vec_push(kept, toks.cap)
  }
  toks
}

compile_files_mode := fn(paths : str, in out a : Arena, test_mode : bool, entry : str, ceiling : str, filter : str, spanbase : usize, library_mode : bool) -> strbuf::StrBuf {
  ## One rt arena backs the rt::StrBuf source-concat + output buffers AND the token/decl records
  ## (created first; mmap is lazy). This is the TOOL-1 self-compile path — the concatenated `.al`
  ## sources + the whole tree's emitted GAS are large, so size generously.
  mut tar := rt::Arena(base = 0, off = 0, cap = 0)
  rt::arena_init(tar, 536870912)
  EMISSION_PATHS_P = 0
  EMISSION_PATHS_N = 0
  ENTRY_SYMBOL_P = 0
  ENTRY_SYMBOL_N = 0
  lower::clear_entry_decl()
  mut entry_body := str_at(0, 0)
  mut entry_symbol := str_at(0, 0)
  mut entry_wrap := false
  mut entry_body_has_result := false
  entry_body_symbol := "__alatyr_raw_entry_body"
  mut na := rt::Arena(base = 0, off = 0, cap = 0)
  rt::arena_init(na, 536870912)
  ## A SEPARATE arena for the per-module TOKEN records (handles + `{kind,start,len}` records).
  ## Tokens MUST NOT share `tar` with the decls: the self-host lower's in-out `Arena` mutation
  ## through `lexrt::lex_rt` does not propagate `tar.off` past the token records, so when the
  ## parser then `dnode`s a Decl into `tar` it bumps from the stale offset and OVERWRITES the
  ## module's tail token records (the EOF among them → the parser over-runs → "parse error";
  ## found by a gdb hardware-watchpoint: `dnode` clobbered `rt.al`'s `sb_flush` `len` token).
  ## A module's tokens are dead once it is parsed (the AST/Decl records hold SOURCE offsets, not
  ## token indices), so `tokar` is reset to empty per module — bounded, and decls in `tar` can
  ## never collide with tokens in `tokar`.
  mut tokar := rt::Arena(base = 0, off = 0, cap = 0)
  rt::arena_init(tokar, 536870912)
  ## `paths` is a NEWLINE-joined list of file paths ("p0\np1\n…") — the lean I/O-boundary form (a
  ## file path has no embedded newline; no `alloc::vec(str)`, which the self-host lower cannot
  ## compile). Scan it into an rt `str`-vector `pv` (2-word {ptr,len} records) for random access by
  ## module index, exactly as the old `Vec(str)` param provided. Empty segments are skipped.
  pbase := paths.ptr
  mut pv := rt::vec_cap(tar, 256)
  ## Put the anonymous package root FIRST.  The final module in `pv` remains the package entry
  ## module, as required by the existing build/link convention.
  manifest := d_manifest_path(tar)
  ## Reset manifest state before this front-end invocation; run/check can share the same driver process
  ## and a previous package must not leave TOOL-15 ownership or sema package-boundary facts live.
  MANIFEST_HAS = false
  if manifest.len != 0 { mh := rt::svec_str_push(pv, tar, manifest) }
  mut si : usize = 0
  mut seg : usize = 0
  while si <= paths.len {
    mut isnl := true
    if si < paths.len { isnl = bytes(paths)[si] == 10 }
    if isnl {
      if si > seg {
        pp := str_at(pbase + seg, si - seg)
        if manifest.len == 0 or not d_is_root_path(pp) { ph := rt::svec_str_push(pv, tar, pp) }
      }
      seg = si + 1
    }
    si += 1
  }
  if d_manifest_has_base_process(pv) == false {
    root_process := d_manifest_root_process(tar, manifest)
    if root_process.len != 0 and d_manifest_has_base_process(pv) == false { rp := rt::svec_str_push(pv, tar, root_process) }
  }
  n := rt::vec_len(pv)
  mut bld := strbuf::strbuf(tar, 16777216)
  mut name_start := rt::vec_cap(tar, n)
  mut name_len := rt::vec_cap(tar, n)
  mut mod_start := rt::vec_cap(tar, n)
  mut mod_len := rt::vec_cap(tar, n)
  scap := d_sep_cap(pv)
  mut seps := rt::vec_cap(tar, scap)   ## #1808: the module tree
  mut src_off := rt::vec_cap(tar, n)
  mut src_len := rt::vec_cap(tar, n)
  ## --- append all module NAMES (filename stems) first ---
  ## `root_k` = the index of the package-ROOT module (`package.al`) if one is being compiled, else
  ## `n` (the "none" sentinel). Manifest §6 / Modules §6.1: that module is ANONYMOUS and its
  ## declarations emit UNPREFIXED; `lower::set_root_module` below publishes its name span so every
  ## mangling site can recognise it. A multi-module package never compiles its `package.al`, so
  ## `root_k == n` for the compiler's own build → nothing published → emission byte-identical.
  mut root_k := n
  mut k : usize = 0
  while k < n {
    p := rt::svec_str_get(pv, k)
    rt::vec_push(name_start, strbuf::buf_len(bld))
    before := strbuf::buf_len(bld)
    push_module_name(bld, p, seps)   ## stem, OR a `/lib/` path's mangled name (std__io); #1808 records its tree
    nl := strbuf::buf_len(bld) - before
    rt::vec_push(name_len, nl)
    ## `name_*` stays the file's DIAGNOSTIC name (`… at line N in <module>`) for every file. `mod_*`
    ## is the module IDENTITY the parser stamps on each Decl. The two differ for exactly one file — the
    ## manifest-less ROOT (Tooling §4), which is excluded from module-path scanning so that it is not
    ## also a module named by its own stem (#516). `package.al` keeps its `package` stem, the anonymous
    ## root spelling every manifest helper already joins on.
    if d_is_root_path(p) or d_is_bare_root_path(p) { root_k = k }
    if d_is_bare_root_path(p) and d_is_root_path(p) == false {
      ## The root file's module identity is its own PATH, appended here as a second span. A source
      ## module path is an identifier run joined by `::`, and a path is not — it carries `/` and the
      ## `.al` suffix — so NO spelled module head can name this module at any resolver in the tree.
      ## That is Tooling §4's "excluded from module-path scanning … not also a module by its own
      ## stem" enforced once, in the identity itself, instead of at every head-matching site. An
      ## EMPTY identity would not do: a zero-length span compares equal to every other zero-length
      ## span, and the tree already uses `0/0` to mean "no module context".
      rt::vec_push(mod_start, strbuf::buf_len(bld))
      pbefore := strbuf::buf_len(bld)
      krp := strbuf::push_str(bld, p)
      rt::vec_push(mod_len, strbuf::buf_len(bld) - pbefore)
    } else {
      rt::vec_push(mod_start, rt::vec_get(name_start, k))
      rt::vec_push(mod_len, nl)
    }
    k += 1
  }
  ## --- then append all module SOURCES, read off disk into the shared buffer ---
  k = 0
  while k < n {
    p := rt::svec_str_get(pv, k)
    rt::vec_push(src_off, strbuf::buf_len(bld))
    nread := read_file_into(bld, tar, p)
    rt::vec_push(src_len, nread)
    k += 1
  }
  ## TOOL-15: package.al is parsed as the anonymous root, but its configuration binding is replaced
  ## by the private synthetic declarations below.  Recover the manifest's source region from the
  ## root entry in `pv`; its real spans keep diagnostics and the field rewrite source-located.
  mut manifest_off : usize = 0
  mut manifest_len := 0
  if manifest.len != 0 and root_k < n {
    manifest_off = rt::vec_get(src_off, root_k)
    manifest_len = rt::vec_get(src_len, root_k)
  }
  base := unchecked bitcast(usize, strbuf::strbuf_base(bld))
  srcb : ptr(u8) = rt::rec_at(base)
  ## Publish this buffer's extent for the shared `ast` source recovery (`ast::set_src_extent`).
  ast::set_src_extent(strbuf::buf_len(bld))
  lower_layout::set_spelling_modules(strbuf::strbuf_base(bld), ptr(mod_start), ptr(mod_len), ptr(src_off), ptr(src_len), ptr(seps))  ## #1734, #1808
  if manifest_len != 0 {
    d_manifest_scan(str_at(base + manifest_off, manifest_len), manifest_off)
    if MANIFEST_HAS {
      if MANIFEST_BIND_PUB {
        d_manifest_pub_diag(tar, manifest)
        panic("")
      }
      if d_manifest_find_child(pv) {
        d_manifest_duplicate_diag(tar, manifest)
        panic("")
      }
      d_manifest_type_source(bld, n)
    }
  }
  ## Publish the ANONYMOUS package-ROOT module to the lower (Modules §6.1 / Manifest §6) — its
  ## declarations emit UNPREFIXED linker symbols. Always published, `0/0` when there is no root file
  ## in the compile list, so the setting can never leak in from an earlier compile in this process.
  ## Modules §3 needs the SAME fact: a non-`pub` declaration of the root module is visible to every
  ## module nested within it (its descendants). `sema` cannot call `lower` (that would be a cycle), so
  ## publish the identical span to its own located twin. `0/0` clears it, exactly as above.
  if root_k < n {
    krs := lower::set_root_module(rt::vec_get(mod_start, root_k), rt::vec_get(mod_len, root_k))
    krs2 := sema::set_root_module(rt::vec_get(mod_start, root_k), rt::vec_get(mod_len, root_k))
    parser::set_root_display(rt::vec_get(mod_start, root_k), rt::vec_get(mod_len, root_k), rt::vec_get(name_start, root_k), rt::vec_get(name_len, root_k))
  } else {
    krn := lower::set_root_module(0, 0)
    krn2 := sema::set_root_module(0, 0)
    parser::set_root_display(0, 0, 0, 0)
  }
  ## Issue #655 — publish which of these modules are LIBRARIES, by the branch their name was built
  ## from. Unconditional, so a table published by an earlier compile in this process cannot leak in.
  d_publish_lib_modules(pv, mod_start, mod_len, tar)
  ## --- lex + parse each module's region into ONE rt Decl-handle Vec, threading nstr (all token
  ## records + the shared decls handle Vec + records live in `tar`, created above). ---
  ## Caps reserved from source size (rt::vec_push does not grow): decls ≤ total tokens ≤ total
  ## buffer bytes; per-file tokens ≤ that file's `slen`. (+16 = EOF token + slack.)
  dcap := strbuf::buf_len(bld) + n * 8 + 64
  mut decls := rt::vec_cap(tar, dcap)
  ## The enum-type-NAME table (packed (name_start, name_len) pairs, spans into `base`) — filled in
  ## PASS 1 and consulted in PASS 2 so the generic-enum-ctor rewrite fires only for real enum types
  ## (module order is getdents, so all modules must be parsed before the enum-ctor-vs-UFCS decisions
  ## are sound). PASS 1 runs with a NULL table (→ the parser's old always-fire behavior; enum DECLS
  ## parse fine regardless, and only enum-ctor USES are affected, which don't change collection).
  parser::set_structs_tbl(0)
  parser::clear_prog_bitcast()   ## #1718: PASS 1 keeps the two-argument reinterpret parse
  parser::clear_type_decls()
  parser::set_manifest_value(MANIFEST_HAS, MANIFEST_VALUE_S)
  mut nstr : usize = 0
  keep := strbuf::buf_len(bld) <= D_KEEP_TOKENS_MAX
  mut kept := rt::vec_cap(tar, n * 3)
  ## --- PASS 1: parse to discover enum-type names (results otherwise discarded) ---
  k = 0
  while k < n {
    soff := rt::vec_get(src_off, k)
    slen := rt::vec_get(src_len, k)
    mut rt_toks := d_module_tokens(tokar, kept, keep, k, base, soff, slen)
    mut pc := PC(toks = ptr(rt_toks), src = rt::rec_at(base), idx = 0, arena = ptr(na), nstr = nstr, mod_s = rt::vec_get(mod_start, k), mod_l = rt::vec_get(mod_len, k), enums = unchecked bitcast(ptr(rt::Vec), 0))
    ## tell the parser where THIS module starts in the shared buffer, so a parser-level located reject
    ## counts its line from the MODULE base, not from the base of a buffer that holds every ambient
    ## stdlib module ahead of it (parser.al `src_line_at` / `P_MOD_BASE`).
    parser::set_module_base(soff)
    parser::set_skip_bodies(lower_layout::module_in_stdlib(rt::vec_get(mod_start, k), rt::vec_get(mod_len, k)))
    pr := parser::parse_program(pc, decls, tar)
    parser::set_skip_bodies(false)
    match pr { Result::Ok(c) => {}; Result::Err(e) => { pek := d_perr_kind(e) ; pmns := rt::vec_get(name_start, k) ; pmnl := rt::vec_get(name_len, k) ; d_parse_reject(pc, pek, soff, slen, pmns, pmnl, tar) } }
    nstr = pc.nstr
    k += 1
  }
  d_drop_excluded_twins(decls, srcb, false)   ## #2280
  ## collect kind-3 (enum-type) decl names into `ev`; then reset the AST arena + decls + nstr for pass 2
  ## Issue #814 — the PASS-1 tables, sized from what PASS 1 produced (`d_enum_table_words`,
  ## `d_struct_table_words`) instead of reserved per source byte before it ran.
  mut ev := rt::vec_cap(tar, d_enum_table_words(decls, 0))
  mut sv := rt::vec_cap(tar, d_struct_table_words(decls))
  d_collect_enum_table(decls, srcb, ev)
  collect_struct_table(decls, srcb, sv)         ## by-name struct-literal reorder table (TYP-8)
  parser::set_structs_tbl(unchecked bitcast(usize, ptr(sv)))
  mut pbv := rt::vec_cap(tar, rt::vec_len(decls) * 2)
  lower_layout::collect_program_fn(ptr(decls), srcb, "bitcast", pbv)   ## #1718
  parser::set_prog_bitcast(ptr(pbv))
  mut tv := rt::vec_cap(tar, rt::vec_len(decls))
  collect_type_decls(decls, srcb, tar, tv)
  parser::set_type_decls(ptr(tv))
  na.off = 0
  ast::bitcast_identity_reset()   ## the rewound arena invalidates every recorded node (#529)
  ast::neg_zero_reset()   ## and every recorded negation zero (#1154)
  ast::arg_name_reset()   ## and every recorded argument name (#1142)
  decls.len = 0
  nstr = 0
  ## --- PASS 2: re-parse with the enum-name table (the AST/decls used for emit) ---
  k = 0
  while k < n {
    soff := rt::vec_get(src_off, k)
    slen := rt::vec_get(src_len, k)
    mut rt_toks := d_module_tokens(tokar, kept, keep, k, base, soff, slen)
    mut pc := PC(toks = ptr(rt_toks), src = rt::rec_at(base), idx = 0, arena = ptr(na), nstr = nstr, mod_s = rt::vec_get(mod_start, k), mod_l = rt::vec_get(mod_len, k), enums = ptr(ev))
    ## tell the parser where THIS module starts in the shared buffer, so a parser-level located reject
    ## counts its line from the MODULE base, not from the base of a buffer that holds every ambient
    ## stdlib module ahead of it (parser.al `src_line_at` / `P_MOD_BASE`).
    parser::set_module_base(soff)
    pr := parser::parse_program(pc, decls, tar)
    match pr { Result::Ok(c) => {}; Result::Err(e) => { pek := d_perr_kind(e) ; pmns := rt::vec_get(name_start, k) ; pmnl := rt::vec_get(name_len, k) ; d_parse_reject(pc, pek, soff, slen, pmns, pmnl, tar) } }
    nstr = pc.nstr
    k += 1
  }
  if root_k < n { d_manifest_drop_root_decl(decls, rt::vec_get(name_start, root_k), rt::vec_get(name_len, root_k)) }
  d_drop_excluded_twins(decls, srcb, false)   ## #2280
  d_lift_lambdas(decls, ptr(na), ptr(tar), srcb)
  d_desugar_iter_and_index(decls, ptr(na), srcb)
  d_manifest_module_decls(pv, name_start, name_len, decls, na, tar, nstr)
  d_manifest_rewrite_decls(decls, pv, name_start, name_len, srcb, nstr, ptr(na))
  ## TOOL-6 — lower groups the final declaration vector, including manifest/synthetic declarations, by
  ## module-name run. Publish that exact run-to-file mapping before any emission so the split linker and
  ## its manifest can name every span independently of the original CLI path order.
  emission_paths := d_emission_paths(decls, pv, mod_start, mod_len, srcb, tar)
  EMISSION_PATHS_P = unchecked bitcast(usize, emission_paths.ptr)
  EMISSION_PATHS_N = emission_paths.len
  d_manifest_set_sema_modules(pv, name_start, name_len, tar)
  ## FND-10/11 build-time limits: first enforce each file's declared `@limits`, then validate/enforce any
  ## manifest ceiling. This is limits-only parity with `check`, not the full type-checker, so build rejects
  ## contract violations without depending on unrelated check-only gaps in the self-host tree.
  mut ftab := DFileTab(ns = ptr(name_start), nl = ptr(name_len), so = ptr(src_off), sl = ptr(src_len), n = n)
  ## sema-on-build (PHASE B): run the canonical type-checker over the already-parsed tree BEFORE any GAS
  ## is emitted, so an ill-typed program is rejected at BUILD (not silently compiled) with the same
  ## source-LOCATED diagnostic the `check` subcommand prints. Reuses these decls (parsed once above) — no
  ## re-parse. sema accepts the whole self-host src/ tree, so this returns 0 for the TOOL-1 self-build →
  ## identical emission → GAS byte-identical → fixpoint unaffected; the emit-site aggregate→scalar
  ## fail-loud nets are RETAINED (sema does not yet reject those sinks). `d_sema_reject` aborts fail-loud.
  ## IR slice 1d: whenever x86 selects from the shared IR (the default since the slice-9 flip, #980;
  ## off under `x86-legacy`) sema also RECORDS each expression's type (`ir::sty_*`, slice 1a) over
  ## these very nodes, which the shared IR's builder reads. Recording moves no verdict.
  ## IR prerequisite e1 (docs/ir-slice-1.md §8.1): mono's instance set is collected once, here, after
  ## parsing and before sema (which will check each generic body per instance, e2); `emit_program`
  ## reads this list instead of collecting its own.
  ca := pass_arena()
  lower::collect_program(ptr(decls), srcb, ptr(na), ca)
  if lower::x86_ir_select_on() { ir::sty_enable() }
  ## IR prerequisite e2 (docs/ir-slice-1.md §8.3): hand the collected instance set to sema, which
  ## re-checks each generic body per instance so a generic body's node gets the type ITS instance has
  ## (the generic pass can only answer `VcUnknown` for a `T`). In the probe phase this moves no verdict
  ## (§8.6): a per-instance refusal is reported on fd 97, not raised.
  io := lower::mono_insts_opt()
  match io { Some(iv) => { sema::set_insts(iv) }; None => {} }
  checked := d_checked_decls(decls, na)
  sema::set_checked_decls(ptr(checked))
  sema::set_for_decided()
  scode := sema::check_program(ptr(decls), srcb, ptr(na))
  if scode != 0 { d_sema_reject(scode, base, ptr(ftab), tar) }
  dlc := sema::enforce_declared_limits(ptr(decls), srcb, ptr(na))
  if dlc != 0 { d_limit_reject(dlc, "a module violates its declared @limits / @export contract", base, ptr(ftab), tar) }
  cc := d_check_limits_ceiling(ceiling, ptr(decls), srcb)
  if cc != 0 { d_limit_reject(cc, "a file's @limits is laxer than the manifest limits ceiling", base, ptr(ftab), tar) }
  ec := sema::enforce_ceiling(ptr(decls), srcb, ptr(na), ceiling)
  if ec != 0 { d_limit_reject(ec, "a module violates a manifest limits ceiling restriction", base, ptr(ftab), tar) }
  linker := d_check_linker_symbols(ptr(decls), srcb)
  if linker.n != 0 { d_limit_reject(DIAG_LIMIT_MARKER + linker.s * 8 + DIAG_LINKER_SYMBOL_KIND, "duplicate linker symbol", base, ptr(ftab), tar) }
  ## Modules §6.1 — a root-level (unprefixed) declaration must not collide with a submodule's mangled
  ## symbol. Never fires without a package-root module in the compile list → dormant for the self-build.
  rsc := d_root_symbol_clash(ptr(decls), srcb)
  if rsc != 0 { d_limit_reject(rsc, "a root-level declaration collides with a module's mangled symbol", base, ptr(ftab), tar) }
  ## Tooling §4 / Modules §6.1, §6.3 — a non-default package entry is a declaration PATH, not an
  ## arbitrary string handed to the linker. Resolve it against exactly the consuming package's
  ## parsed module/export graph now, while the manifest span table is available. This is deliberately
  ## before `lower::emit_program`, so an unresolved entry emits no GAS and the CLI never reaches
  ## assembler/linker invocation. `_start` retains the established synthesized-wrapper compatibility
  ## path used by the self-host package and by default-entry programs.
  if MANIFEST_HAS and not library_mode and entry != "_start" {
    entry_span := d_manifest_entry_span(srcb, manifest_off, manifest_len)
    entry_count := d_package_entry_count(decls, srcb, entry, pv, name_start, name_len)
    if entry_count != 1 { d_limit_reject(entry_span.s * 4, "codegen: package entry does not resolve to exactly one package declaration", base, ptr(ftab), tar) }
    resolved := d_package_entry_symbol(decls, srcb, entry, pv, name_start, name_len, tar)
    ENTRY_SYMBOL_P = unchecked bitcast(usize, resolved.ptr)
    ENTRY_SYMBOL_N = resolved.len
    entry_body = resolved
    entry_symbol = resolved
    entry_index := d_package_entry_index(decls, srcb, entry, pv, name_start, name_len)
    selected := deref(decl_at(Decl, rt::vec_get(decls, usize(entry_index))))
    lower::set_entry_decl(selected.mod_start, selected.mod_len, selected.name_start, selected.name_len)
    if lower::entry_is_naked(srcb, selected.name_start, selected.name_len) == false {
      if selected.is_generic or selected.arity != 0 {
        d_limit_reject(entry_span.s * 4, "codegen: ordinary raw package entry must have no parameters", base, ptr(ftab), tar)
      }
      result_kind := d_entry_result_kind(srcb, selected)
      if result_kind < 0 {
        d_limit_reject(entry_span.s * 4, "codegen: ordinary raw package entry must return i32 or have no result", base, ptr(ftab), tar)
      }
      ## Tooling §2.2 — the linker receives the symbol THIS DECLARATION emits, so the generated wrapper
      ## is emitted under `resolved` and `ENTRY_SYMBOL_*` stays exactly what the resolution produced.
      ## The body therefore needs a different symbol: an exact `@export` already gives the declaration a
      ## second, §6.1-derived one, so the body keeps that; otherwise the body moves to the reserved name.
      sx := d_export_name(srcb, selected.name_start, selected.name_len)
      if sx.n != 0 {
        entry_body = d_entry_body_symbol(srcb, selected, tar)
      } else {
        if d_entry_wrapper_symbol_taken(decls, srcb, entry_body_symbol) {
          d_limit_reject(entry_span.s * 4, "codegen: reserved raw package entry body symbol is already declared", base, ptr(ftab), tar)
        }
        entry_body = entry_body_symbol
      }
      lower::set_entry_wrap(sx.n == 0)
      entry_wrap = true
      entry_body_has_result = result_kind != 0
    }
  }
  ## §8 `@repr(T)` representability: reject a non-integer / too-narrow enum tag type (spec Types §8)
  ## fail-loud before emission. No `@repr` in the corpus → never fires for the self-host build.
  lower::validate_repr(ptr(decls), srcb)
  ## Tooling §4 / Manifest §3.2 — the synthesized default `main` entry is a declaration path too.
  ## Resolve it after the existing semantic/codegen checks but before any backend emission. Custom
  ## entries, libraries/objects, and test runners keep their own entry contracts. The root fallback
  ## covers a lone bare file, whose root rule is still bounded to multi-file lists; the published file
  ## table lets the shared Codegen renderer locate even a root source at buffer offset zero.
  if D_OWES_DEFAULT_ENTRY and not test_mode and not library_mode and entry == "_start" {
    entry_mod := d_entry_module_index(decls, srcb, n, root_k, mod_start, mod_len, "x86_64")
    if d_default_entry_missing(decls, srcb, entry_mod, n) {
      d_default_entry_reject(srcb, root_k, n, ptr(src_off), ptr(src_len), ptr(name_start), ptr(name_len), manifest_off, manifest_len, MANIFEST_HAS, tar)
    }
  }
  ## TOOL-7 — the artifact `alatyr test` builds is a SEPARATE artifact whose entry point is the RUNNER's,
  ## so the package's own entry is NOT linked into it: drop every declaration that emits the entry symbol
  ## (`entry` here = the manifest `Target.entry`, default `_start` — the same notion the build path links
  ## the executable with) from THIS artifact's declaration set. Dropping the DECLARATION, not renaming the
  ## symbol (a hidden rewrite would break a freestanding program's own linker script — I3), keeps the DCE
  ## roots, the `__test<i>` ordinals and the emission in agreement: the entry simply is not part of this
  ## artifact. Everything else stays unprivileged — `main` is an ordinary fn, reached or not by a test.
  ## Mirrors `build`/`run` dropping the `@test` items (TOOL-5): neither artifact is the other with
  ## additions. The checks above ran on the FULL declaration set, so an ill-typed entry is still rejected
  ## under `test`; and `test_mode` is never the self-host build path → the TOOL-1 fixpoint is unaffected.
  if test_mode {
    dcnt_e := rt::vec_len(decls)
    mut kept := 0
    mut ei : usize = 0
    while ei < dcnt_e {
      dh := rt::vec_get(decls, ei)
      de := deref(decl_at(Decl, dh))
      if d_emits_entry(srcb, de, entry) == false {
        rt::rec_set(decls.data, kept, dh)
        kept += 1
      }
      ei += 1
    }
    decls.len = kept
  }
  ## --- emit the runnable program (bld stays alive: emit reads spans off its base) ---
  ## The ELF entry `_start` calls the program's entry fn `<entry-module>__main`. The entry module
  ## is the LAST module in the list (the documented convention — `main.al` is passed last), so the
  ## fixpoint set (…, cli, main) keeps `main__main`. Spelling it from the last module's name (rather
  ## than a hardcoded `main__main`) makes a SINGLE-FILE build work: `<prog> foo.al` → `foo__main`.
  ## The compiler's own program is 64 MB of assembly.
  mut gas := strbuf::strbuf(tar, 134217728)
  if test_mode {
    ## unchecked-ok: the concatenated source base, which this function keeps as an address.
    test_src := unchecked bitcast(ptr(u8), base)
    testrun::emit_test_runner(gas, testrun::TestArch.X86_64, ptr(decls), test_src, filter, TEST_JOBS)
  } else {
    ## A custom ordinary raw entry is a real process entry, not a normal callable function: the loader
    ## supplies no return address. Align the captured initial stack, call the selected body under the
    ## ordinary internal convention, and terminate with its i32 result (or zero for a procedure).
    ## `entry_symbol` is the declaration's own emitted symbol — the one Tooling §2.2 hands to `ld -e`, so
    ## the ELF `e_entry` resolves to it — and `entry_body` is the label lower left on the wrapped body.
    ## The wrapper is emitted before lower's per-module spans so split builds retain it in the first
    ## object; the body's label is `.globl` in executable emission, so the cross-object call resolves.
    if entry_wrap {
      strbuf::push_str(gas, ".text\n.global ")
      strbuf::push_str(gas, entry_symbol)
      strbuf::push_str(gas, "\n")
      strbuf::push_str(gas, entry_symbol)
      strbuf::push_str(gas, ":\n  movq %rsp, %r12\n  andq $-16, %rsp\n  call ")
      strbuf::push_str(gas, entry_body)
      if entry_body_has_result { strbuf::push_str(gas, "\n  movq %rax, %rdi\n") }
      else { strbuf::push_str(gas, "\n  xorq %rdi, %rdi\n") }
      strbuf::push_str(gas, "  movq $60, %rax\n  syscall\n")
    } else if entry == "_start" and library_mode == false and d_has_start(decls, srcb) == false {
      ## Compatibility wrapper for the DEFAULT ELF entry. For `_start`, preserve the existing
      ## `<module>__main` wrapper when the program has not defined its own `_start`; the self-host build
      ## depends on that compatibility path because `package.al` is a manifest, not a compiled module.
      strbuf::push_str(gas, ".global ")
      strbuf::push_str(gas, entry)
      strbuf::push_str(gas, "\n")
      strbuf::push_str(gas, entry)
      strbuf::push_str(gas, ":\n  call ")
      mut main_has_result := true
      if n > 0 {
        ## The check above accepted this program under the same selection. No module answers only when an
        ## invalid `_start` form was accepted as present; that program keeps the last-module call.
        mut wrap_k := d_entry_module_index(decls, srcb, n, root_k, mod_start, mod_len, "x86_64")
        if wrap_k >= n { wrap_k = n - 1 }
        es := rt::vec_get(mod_start, wrap_k)
        el := rt::vec_get(mod_len, wrap_k)
        ## Modules §6.1 / Manifest §6 — when the entry module is the ANONYMOUS package root (a
        ## single-file package, `main` declared in `package.al`), its `main` is a ROOT-LEVEL
        ## declaration and emits UNPREFIXED. The wrapper must then call `main`, not the
        ## `package__main` nothing defines. Non-root modules keep the `<module>__main` form.
        if lower::is_root_mod(es, el) == false {
          em := str_at(base + es, el)
          strbuf::push_str(gas, em)
          strbuf::push_str(gas, "__")
        }
        main_has_result = d_default_main_has_result(decls, srcb, es, el)
      } else {
        strbuf::push_str(gas, "main__")
      }
      ## ABI appendix §3.3: exit with the body's result, `0` when it has none (#1983).
      if main_has_result { strbuf::push_str(gas, "main\n  movq %rax, %rdi\n") }
      else { strbuf::push_str(gas, "main\n  xorq %rdi, %rdi\n") }
      strbuf::push_str(gas, "  movq $60, %rax\n  syscall\n")
    }
  }
  ## TOOL-6/P3: build the deterministic exported interface/layout sidecar only for split builds.
  ## Ordinary compiler output remains byte-for-byte unchanged; the sidecar is output-neutral
  ## substrate for the future interface-aware emit cache.
  if spanbase != 0 {
    mut ib := strbuf::strbuf(tar, 16777216)
    ir := ifc::emit_interface_summary(ptr(decls), srcb, ptr(ib), tar)
    if ir != 0 { panic("selfhost: interface summary failed") }
  }
  ## the GLOBAL label counter for one program emission — a scalar `in out` threaded through the
  ## whole emit recursion (lower::emit_program → emit_fn → emit_gas/…), so labels never collide
  ## across functions. (Idiomatic form, exercising the scalar out-param ABI; was a `StrBuf.lbl`
  ## field workaround while scalar `in out` write-back was unimplemented.)
  mut nl : usize = 0
  zdiag := lower::set_codegen_files(unchecked bitcast(usize, ptr(name_start)), unchecked bitcast(usize, ptr(name_len)), unchecked bitcast(usize, ptr(src_off)), unchecked bitcast(usize, ptr(src_len)), n)
  ## IR slice 1d: the x86 IR selector locates each trap it emits (`docs/ir.md` §3.6); inert under `x86-legacy`.
  ir::set_source_map(ptr(pv), ptr(src_off), ptr(src_len))
  ea := pass_arena()
  lower::emit_program(ptr(decls), gas, srcb, strbuf::buf_len(bld), ptr(na), ea, nl, spanbase, library_mode)
  ## TOOL-6 1c-γ: when a span buffer was supplied (the build path), peephole PER SPAN and rewrite the
  ## table to post-peephole offsets so `cli::link_exe` can split the final `.s` into per-module `.o`.
  ## The dump/test paths pass `spanbase == 0` → the plain whole-buffer peephole (byte-identical result).
  if spanbase != 0 {
    gas = lower::peephole_and_respan(ptr(gas), spanbase, tar)
  } else {
    gas = lower::peephole_gas(ptr(gas), tar)
  }
  ## The file-table vectors + buffers live in the rt arena `tar`, reclaimed in bulk at exit.
  gas
}

## ---------------------------------------------------------------------------------------------
## QUALIFIED-CALLEE NORMALIZATION (for the module-unaware backends).
## ---------------------------------------------------------------------------------------------
## `lower.al` resolves a `::`-qualified callee at emit time (`colon_pos` + `mod_head_matches`) and
## mangles the label to `<module>__<fn>`. The aarch64 / riscv64 / wat backends are MODULE-UNAWARE —
## they compare a call's callee span byte-for-byte against `d.name_start/d.name_len` and emit the bare
## name as the branch target — so a call written `std::math::sqrt(x)` or `mm::sqrt(x)` matches NO decl
## even when `lib/std/math.al` is right there in `decls`, and the backend emits its "undefined/builtin
## callee" trap. Merely feeding those backends the multi-module `decls` is therefore INERT on its own.
##
## This pass closes that gap in the FRONT END rather than in three backends: for every call with a
## `::` in its callee span, resolve the target decl the way the lowerer does, then REWRITE the call's
## callee span in place to that decl's own NAME span. After it, a module-unaware `streq` against
## `d.name_start/d.name_len` succeeds and the bare `bl <name>` / `call $<name>` label is exactly the
## label the backend emits for the definition.
##
## Only calls that TODAY reach the backend's undefined-callee trap are touched: a bare callee has no
## `::` and is skipped, and an unresolvable qualified callee (an unknown head — `mem::…`, or an alias
## the calling module does not declare, or a leaf no decl defines) is LEFT ALONE, so it keeps trapping.
## The pass runs ONLY from `d_compile_file_multi`; the x86 path is untouched.
##
## KNOWN LIMIT (reported, not worked around): the backends' label space is the BARE decl name, so two
## modules that each define `f` collide at the assembler. Resolution here is exact (module-head aware),
## but the emitted label is still bare — the backends need real `<module>__<fn>` mangling before a
## program can pull two same-named lib functions.

## Whether the declaration at `name_s` carries the source-level `pub` prefix. The parser consumes
## visibility without growing Decl, so this narrow resolver recovers it from the declaration spelling.
d_alias_decl_is_pub := fn(src : ptr(u8), name_s : usize) -> bool {
  mut p := name_s
  while p > 0 {
    c := str_at((src + p - 1), 1)
    if c == " " or c == "\n" or c == "\t" or c == "\r" { p = p - 1 } else { break }
  }
  if p < 3 or str_at((src + p - 3), 3) != "pub" { return false }
  if p >= 4 {
    c := str_at((src + p - 4), 1)
    if c != " " and c != "\n" and c != "\t" and c != "\r" { return false }
  }
  true
}

## Resolve exactly ONE module-valued re-export in a qualified head. For
## `facade::math::floor`, the head is `facade::math`; this finds `math := std::math` in the
## `facade` module, requires that binding to be `pub`, and returns its RHS module path. A nested
## owner and a second alias hop are deliberately not followed: this helper is bounded and
## non-recursive, so cycles cannot turn name resolution into an unbounded walk.
d_one_reexport_module := fn(src : ptr(u8), hs : usize, hl : usize, decls : rt::Vec) -> CSpan {
  cp := d_colon_pos(src, hs, hl)
  if cp < 0 { return CSpan(s = 0, n = 0) }
  owner_len := usize(cp)
  if d_colon_pos(src, hs, owner_len) >= 0 { return CSpan(s = 0, n = 0) }
  owner_s := hs
  alias_s := hs + owner_len + 2
  alias_l := hl - owner_len - 2
  if alias_l == 0 { return CSpan(s = 0, n = 0) }
  mut i : usize = 0
  while i < rt::vec_len(decls) {
    d := deref(decl_at(Decl, rt::vec_get(decls, i)))
    if d.is_fn == false and d.kind == 0 and d.arity == 0 and d.ret_tl != 0
       and d.name_len == alias_l and streq(src, d.name_start, d.name_len, alias_s, alias_l)
       and d_mod_seg_eq(src, d.mod_start, d.mod_len, owner_s, owner_len)
       and d_alias_decl_is_pub(src, d.name_start) {
      return CSpan(s = d.ret_ts, n = d.ret_tl)
    }
    i += 1
  }
  CSpan(s = 0, n = 0)
}

## ---------------------------------------------------------------------------------------------
## QUALIFIED-CALLEE OVERLOAD RESOLUTION (#567 — the measured wasm instance of #475).
## ---------------------------------------------------------------------------------------------
## The declaration scans below match a callee by (module, tail NAME) alone and keep the LAST hit, so
## every member of an overload set collapses onto the last-DECLARED one. `base::num` declares each
## overflow-policy family eight times, in the order u8 u16 u32 u64 i8 i16 i32 i64, so
## `base::num::checked_sub(a, b)` with `u64` arguments bound to the **i64** body: a clean compile, a
## clean run, and a SIGNED answer for an UNSIGNED call (`checked_sub(1, 2)` answered `Some(-1)` where
## `None` was due). Measured on the parent for all three module-unaware backends — aarch64, riscv64
## and wasm alike — because this resolution is theirs in COMMON; x86_64 never reaches here (it has its
## own per-signature machinery, `lower::emit_overload_suffix`, and `d_resolve_and_prune` runs only
## from `d_compile_file_multi`).
##
## The fix mirrors x86_64: when the resolved (module, name) really IS an overload set, pick the member
## whose PARAMETER signature matches the call's arguments. An argument's type is recovered from the
## enclosing function's parameter list or from an annotated local binding (`a : u64 = …`); an argument
## whose type cannot be recovered matches any parameter, exactly as `lower::overload_args_match` treats
## an uninferable one. Exactly one matching candidate wins — zero or several leave the pre-existing
## last-wins pick untouched. So a callee with ONE declaration (every callee in `src/` and `lib/` outside
## these families) resolves to the same decl as before and emission stays byte-identical.
mut D_QUAL_PH : Option(ptr(mut Param)) = Option.None        ## enclosing fn's `params_head`, while its body is walked
mut D_QUAL_BODY : Option(ptr(mut Stmt)) = Option.None      ## enclosing fn's `body_stmts`, for the annotated-local lookup
mut D_QUAL_TAIL : Option(ptr(Expr)) = Option.None      ## enclosing fn's tail value, while `d_ovl_enter` holds
mut D_QUAL_NA : usize = 0        ## the node arena those statements live in
mut D_QUAL_ARGS : Option(ptr(mut Arg)) = Option.None      ## the `Arg` list of the call currently being resolved

## The BASE type name of a declared-type span (`Option(u64)` → `Option`, `u64` → `u64`), with the
## pointer-width spellings normalized the way `lower::norm_type_str` normalizes them, so a `usize`
## argument and a `u64` parameter are the same type.
d_ovl_norm_type := fn(src : ptr(u8), s : usize, n : usize) -> str {
  mut e : usize = 0
  while e < n and str_at((src + s + e), 1) != "(" { e = e + 1 }
  while e > 0 and str_at((src + s + e - 1), 1) == " " { e = e - 1 }
  t := str_at((src + s), e)
  if t == "usize" { return "u64" }
  if t == "isize" { return "i64" }
  t
}

## The declared-type span of an annotated local `name : T = …` bound anywhere in `head` (recursing
## into block bodies). 0/0 when the name is not bound there or carries no annotation.
d_ovl_local_type := fn(head : Option(ptr(mut Stmt)), vs : usize, vl : usize, na : ptr(mut rt::Arena), src : ptr(u8)) -> CSpan {
  mut r := CSpan(s = 0, n = 0)
  mut st : Option(ptr(mut Stmt)) = head
  loop {
    match st {
      Some(stq) => {
        x := deref(stmt_p(Stmt, stq))
        match x {
          Stmt::Assign(ns, nl, v, nx) => {
            if nl == vl and streq(src, ns, nl, vs, vl) {
              at := local_type_span(src, ns, nl)
              if at.n != 0 { r = CSpan(s = at.s, n = at.n) }
            }
          }
          Stmt::If(c, th, el, nx) => { ri := d_ovl_local_type(th, vs, vl, na, src) ; if ri.n != 0 { r = ri } else { re := d_ovl_local_type(el, vs, vl, na, src) ; if re.n != 0 { r = re } } }
          Stmt::While(c, b, nx) => { rw := d_ovl_local_type(b, vs, vl, na, src) ; if rw.n != 0 { r = rw } }
          Stmt::For(fns, fnl, lo, hi, b, nx) => { rf := d_ovl_local_type(b, vs, vl, na, src) ; if rf.n != 0 { r = rf } }
          Stmt::Loop(b, nx) => { rl := d_ovl_local_type(b, vs, vl, na, src) ; if rl.n != 0 { r = rl } }
          Stmt::Unchecked(b, nx) => { ru := d_ovl_local_type(b, vs, vl, na, src) ; if ru.n != 0 { r = ru } }
          Stmt::AllocWith(ae, b, nx) => { ra := d_ovl_local_type(b, vs, vl, na, src) ; if ra.n != 0 { r = ra } }
          Stmt::CompIf(c, th, el, nx) => { rc := d_ovl_local_type(th, vs, vl, na, src) ; if rc.n != 0 { r = rc } else { rd := d_ovl_local_type(el, vs, vl, na, src) ; if rd.n != 0 { r = rd } } }
          Stmt::FieldAssign | Stmt::Return | Stmt::Match | Stmt::DerefAssign | Stmt::IndexAssign
            | Stmt::IndexFieldAssign | Stmt::FieldPathAssign | Stmt::Break | Stmt::Continue | Stmt::ExprStmt
            | Stmt::CompFor | Stmt::CompMatch | Stmt::CompForRange => {}
        }
        st = stmt_next(stq)
      }
      None => { break }
    }
  }
  r
}

## The declared type span of one call ARGUMENT — an enclosing PARAMETER's type, else an annotated
## local's. 0/0 means "not recoverable", and such an argument matches any parameter.
d_ovl_arg_type := fn(e : ptr(Expr), na : ptr(mut rt::Arena), src : ptr(u8)) -> CSpan {
  vs := d_var_span(e)
  if vs.n == 0 { return CSpan(s = 0, n = 0) }
  mut r := CSpan(s = 0, n = 0)
  mut p := D_QUAL_PH
  loop {
    match p {
      Some(pq) => {
        pm := deref(param_p(pq))
        if pm.tl != 0 and streq(src, pm.ns, pm.nl, vs.s, vs.n) { r = CSpan(s = pm.ts, n = pm.tl) }
        p = pm.next
      }
      None => { break }
    }
  }
  if r.n != 0 { return r }
  d_ovl_local_type(D_QUAL_BODY, vs.s, vs.n, na, src)
}

## How many times does the function being walked bind the name `[vs, vs+vl)`: as a parameter, a local, a
## loop variable or a match binding, at any depth? A name bound once has one type everywhere it is read; one
## bound more often has the type its scope gives it, which this walk does not track. The body is walked once
## for a name: the answer is kept by the name's hash until the next `d_ovl_enter`.
pub d_ovl_bind_count := fn(vs : usize, vl : usize, src : ptr(u8)) -> usize {
  h := lower_layout::_name_hash(src, vs, vl)
  if D_BC_AT[h] == D_BC_NOW and streq(src, D_BC_S[h], D_BC_N[h], vs, vl) { return D_BC_CNT[h] }
  mut n : usize = d_bind_count_params(D_QUAL_PH, vs, vl, src)
  n += d_bind_count_body(vs, vl, src)
  D_BC_S[h] = vs
  D_BC_N[h] = vl
  D_BC_CNT[h] = n
  D_BC_AT[h] = D_BC_NOW
  n
}
mut D_BC_S : [usize; 512] = [0; 512]
mut D_BC_N : [usize; 512] = [0; 512]
mut D_BC_CNT : [usize; 512] = [0; 512]
mut D_BC_AT : [usize; 512] = [0; 512]      ## the `D_BC_NOW` the entry was written under
mut D_BC_NOW : usize = 0                   ## the number of the `d_ovl_enter` in force, from 1
d_bind_count_body := fn(vs : usize, vl : usize, src : ptr(u8)) -> usize {
  mut n : usize = d_bind_count_stmts(D_QUAL_BODY, vs, vl, src)
  match D_QUAL_TAIL { Some(tq) => { n += d_bind_count_expr(tq, vs, vl, src) }; None => {} }
  n
}
## Does a local of the function being walked share its name with a module-level value? Its type and value
## outlive its block there (#432), in sema's records and in the emitted code, so a read of the module-level
## value may answer the local's, and so may a local initialized from it: no recorded type of the function
## selects a member.
pub d_ovl_shared_name := fn() -> bool { D_QUAL_SHARED }
mut D_QUAL_SHARED : bool = false
## Is the binding `[ns, ns+nl)` one `d_bind_count_*` counts: of the name `[vs, vs+vl)`, or, asked with an
## empty name (`d_ovl_enter`), of any name a module-level value has and no parameter?
d_bind_counts := fn(ns : usize, nl : usize, vs : usize, vl : usize, src : ptr(u8)) -> bool {
  if vl != 0 { return streq(src, ns, nl, vs, vl) }
  nl != 0 and lower::module_value_named(src, ns, nl) and d_bind_count_params(D_QUAL_PH, ns, nl, src) == 0
}
d_bind_count_params := fn(head : Option(ptr(mut Param)), vs : usize, vl : usize, src : ptr(u8)) -> usize {
  mut n : usize = 0
  mut p := head
  loop {
    match p {
      Some(pq) => {
        pm := deref(param_p(pq))
        if streq(src, pm.ns, pm.nl, vs, vl) { n += 1 }
        p = pm.next
      }
      None => { break }
    }
  }
  n
}
d_bind_count_args := fn(head : Option(ptr(mut Arg)), vs : usize, vl : usize, src : ptr(u8)) -> usize {
  mut n : usize = 0
  mut g := head
  loop {
    match g {
      Some(gq) => {
        ga := deref(arg_p(gq))
        n += d_bind_count_expr(ga.e, vs, vl, src)
        g = ga.next
      }
      None => { break }
    }
  }
  n
}
## The arms of a statement `match` carry only statements, an expression `match` also reads each `body`.
d_bind_count_arms := fn(head : Option(ptr(mut Arm)), value : bool, vs : usize, vl : usize, src : ptr(u8)) -> usize {
  mut n : usize = 0
  mut arm := head
  loop {
    match arm {
      Some(armq) => {
        am := deref(arm_p(armq))
        mut b := am.binds_head
        loop {
          match b {
            Some(bq) => {
              if d_bind_counts(bnd_ns(bq), bnd_nl(bq), vs, vl, src) { n += 1 }
              b = bnd_next(bq)
            }
            None => { break }
          }
        }
        n += d_bind_count_stmts(am.body_stmts, vs, vl, src)
        if value { n += d_bind_count_expr(am.body, vs, vl, src) }
        arm = am.next
      }
      None => { break }
    }
  }
  n
}
d_bind_count_expr := fn(e : ptr(Expr), vs : usize, vl : usize, src : ptr(u8)) -> usize {
  mut n : usize = 0
  ## unchecked-ok: the tree holds a null for an absent expression (a bare `break`, a `for` over an iterable).
  ## null-ok: the same null Expr links ast.al documents; every Expr walker of this file guards them so.
  if unchecked bitcast(usize, e) == 0 { return n }
  match deref(e) {
    Expr::Bin(op, l, r) => { n += d_bind_count_expr(l, vs, vl, src); n += d_bind_count_expr(r, vs, vl, src) }
    Expr::If(c, t, f) => { n += d_bind_count_expr(c, vs, vl, src); n += d_bind_count_expr(t, vs, vl, src); n += d_bind_count_expr(f, vs, vl, src) }
    Expr::Match(sc, ah) => { n += d_bind_count_expr(sc, vs, vl, src); n += d_bind_count_arms(ah, true, vs, vl, src) }
    Expr::Call(cs, cl, na, ah) => { n += d_bind_count_args(ah, vs, vl, src) }
    Expr::StructLit(cs, cl, nf, fh) => { n += d_bind_count_args(fh, vs, vl, src) }
    Expr::EnumLit(es, el, ns, nl, np, ph) => { n += d_bind_count_args(ph, vs, vl, src) }
    Expr::ArrayLit(ne, eh) => { n += d_bind_count_args(eh, vs, vl, src) }
    Expr::Field(b, fs, fl) => { n += d_bind_count_expr(b, vs, vl, src) }
    Expr::AddrOf(p) => { n += d_bind_count_expr(p, vs, vl, src) }
    Expr::Deref(p) => { n += d_bind_count_expr(p, vs, vl, src) }
    Expr::Try(p) => { n += d_bind_count_expr(p, vs, vl, src) }
    Expr::Unchecked(p) => { n += d_bind_count_expr(p, vs, vl, src) }
    Expr::Bitcast(p, ts, tl) => { n += d_bind_count_expr(p, vs, vl, src) }
    Expr::Index(b, i) => { n += d_bind_count_expr(b, vs, vl, src); n += d_bind_count_expr(i, vs, vl, src) }
    Expr::Slice(b, lo, hi) => { n += d_bind_count_expr(b, vs, vl, src); n += d_bind_count_expr(lo, vs, vl, src); n += d_bind_count_expr(hi, vs, vl, src) }
    Expr::Loop(b) => { n += d_bind_count_stmts(b, vs, vl, src) }
    ## A lambda is lifted to a declaration of its own before the walk, and a comptime field is unrolled.
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::StrLit | Expr::FloatLit | Expr::CompField | Expr::Lambda
      | Expr::FnRef => {}
  }
  n
}
d_bind_count_stmts := fn(head : Option(ptr(mut Stmt)), vs : usize, vl : usize, src : ptr(u8)) -> usize {
  mut n : usize = 0
  mut st : Option(ptr(mut Stmt)) = head
  loop {
    match st {
      Some(stq) => {
        x := deref(stmt_p(Stmt, stq))
        match x {
          Stmt::Assign(ns, nl, v, nx) => {
            if d_bind_counts(ns, nl, vs, vl, src) and not ast::assign_is_reassign(src, ns, nl) { n += 1 }
            n += d_bind_count_expr(v, vs, vl, src)
          }
          Stmt::If(c, th, el, nx) => { n += d_bind_count_expr(c, vs, vl, src); n += d_bind_count_stmts(th, vs, vl, src); n += d_bind_count_stmts(el, vs, vl, src) }
          Stmt::While(c, b, nx) => { n += d_bind_count_expr(c, vs, vl, src); n += d_bind_count_stmts(b, vs, vl, src) }
          Stmt::For(ns, nl, lo, hi, b, nx) => {
            if d_bind_counts(ns, nl, vs, vl, src) { n += 1 }
            n += d_bind_count_expr(lo, vs, vl, src)
            n += d_bind_count_expr(hi, vs, vl, src)
            n += d_bind_count_stmts(b, vs, vl, src)
          }
          Stmt::Loop(b, nx) => { n += d_bind_count_stmts(b, vs, vl, src) }
          Stmt::Unchecked(b, nx) => { n += d_bind_count_stmts(b, vs, vl, src) }
          Stmt::AllocWith(ae, b, nx) => { n += d_bind_count_expr(ae, vs, vl, src); n += d_bind_count_stmts(b, vs, vl, src) }
          Stmt::Match(sc, ah, nx) => { n += d_bind_count_expr(sc, vs, vl, src); n += d_bind_count_arms(ah, false, vs, vl, src) }
          Stmt::CompMatch(sc, ah, nx) => { n += d_bind_count_arms(ah, false, vs, vl, src) }
          Stmt::CompIf(c, th, el, nx) => { n += d_bind_count_stmts(th, vs, vl, src); n += d_bind_count_stmts(el, vs, vl, src) }
          Stmt::CompFor(ns, nl, iv, b, nx) => { if d_bind_counts(ns, nl, vs, vl, src) { n += 1 }; n += d_bind_count_stmts(b, vs, vl, src) }
          Stmt::CompForRange(ns, nl, lo, hi, b, nx) => { if d_bind_counts(ns, nl, vs, vl, src) { n += 1 }; n += d_bind_count_stmts(b, vs, vl, src) }
          Stmt::ExprStmt(e, nx) => { n += d_bind_count_expr(e, vs, vl, src) }
          Stmt::Return(rv, nx) => { n += d_bind_count_expr(rv, vs, vl, src) }
          Stmt::DerefAssign(p, v, nx) => { n += d_bind_count_expr(p, vs, vl, src); n += d_bind_count_expr(v, vs, vl, src) }
          Stmt::IndexAssign(b, i, v, nx) => { n += d_bind_count_expr(b, vs, vl, src); n += d_bind_count_expr(i, vs, vl, src); n += d_bind_count_expr(v, vs, vl, src) }
          Stmt::IndexFieldAssign(b, i, fs, fl, v, nx) => { n += d_bind_count_expr(b, vs, vl, src); n += d_bind_count_expr(i, vs, vl, src); n += d_bind_count_expr(v, vs, vl, src) }
          Stmt::FieldAssign(bs, bl, fs, fl, v, nx) => { n += d_bind_count_expr(v, vs, vl, src) }
          Stmt::FieldPathAssign(pl, v, nx) => { n += d_bind_count_expr(pl, vs, vl, src); n += d_bind_count_expr(v, vs, vl, src) }
          Stmt::Break(bv, bd, nx) => { n += d_bind_count_expr(bv, vs, vl, src) }
          Stmt::Continue => {}
        }
        st = stmt_next(stq)
      }
      None => { break }
    }
  }
  n
}

## Do decls `i` and the reference decl `cd` belong to the SAME overload set — same kind-1 fn name in
## the same module?
d_ovl_same_set := fn(d : Decl, cd : Decl, src : ptr(u8)) -> bool {
  if d.kind != 1 { return false }
  if d.name_len != cd.name_len { return false }
  if streq(src, d.name_start, d.name_len, cd.name_start, cd.name_len) == false { return false }
  d_mod_seg_eq(src, d.mod_start, d.mod_len, cd.mod_start, cd.mod_len)
}

## The type of argument `e` that the reachability walk can rely on: what a conversion `u8(…)` names, or the
## declared type of a name the function binds once. 0/0 = unknown. (`d_ovl_arg_type` alone answers for the
## twins, whose labels cannot tell two members of a set apart (#475): a sharper pick there would turn a
## program that uses several into a label clash.)
pub d_ovl_walk_type := fn(e : ptr(Expr), src : ptr(u8)) -> CSpan {
  vs := d_var_span(e)
  if vs.n == 0 { return d_conv_type(e, src) }
  if d_ovl_bind_count(vs.s, vs.n, src) != 1 { return CSpan(s = 0, n = 0) }
  ## unchecked-ok: `D_QUAL_NA` holds the node arena's address as a word, as `d_ovl_pick` reads it.
  d_ovl_arg_type(e, unchecked bitcast(ptr(mut rt::Arena), D_QUAL_NA), src)
}
## The type a conversion to a built-in scalar names (`u8(x)` → `u8`); 0/0 for any other expression.
d_conv_type := fn(e : ptr(Expr), src : ptr(u8)) -> CSpan {
  match deref(e) {
    Expr::Call(cs, cl, nargs, ah) => {
      t := str_at((src + cs), cl)
      if t == "u8" or t == "u16" or t == "u32" or t == "u64" or t == "usize" or t == "i8" or t == "i16" or t == "i32" or t == "i64" or t == "isize" or t == "f32" or t == "f64" or t == "char" or t == "bool" { return CSpan(s = cs, n = cl) }
    }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match
      | Expr::StructLit | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit
      | Expr::ArrayLit | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked
      | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => {}
  }
  CSpan(s = 0, n = 0)
}
## Publish the function about to be walked or emitted, its parameters, body and tail value, for
## `d_ovl_arg_type`, `d_ovl_bind_count` and `d_ovl_shared_name`.
pub d_ovl_enter := fn(d : Decl, src : ptr(u8)) {
  D_QUAL_PH = d.params_head
  D_QUAL_BODY = d.body_stmts
  D_QUAL_TAIL = Option(ptr(Expr)).Some(d.value)
  D_BC_NOW += 1
  D_QUAL_SHARED = d_bind_count_body(0, 0, src) != 0
}
pub d_ovl_leave := fn() {
  D_QUAL_PH = Option.None
  D_QUAL_BODY = Option.None
  D_QUAL_TAIL = Option.None
  D_BC_NOW += 1
  D_QUAL_SHARED = false
}

## Refine a (module, name)-resolved callee index `di` (1-based) to the overload whose PARAMETER
## signature matches the current call's arguments. Returns `di` unchanged whenever the set has fewer
## than two members, or when zero / several members match — the pre-existing pick, so nothing that
## resolved before resolves differently now.
d_ovl_pick := fn(decls : rt::Vec, src : ptr(u8), di : usize) -> usize {
  if di == 0 { return 0 }
  cd := deref(decl_at(Decl, rt::vec_get(decls, di - 1)))
  if cd.kind != 1 or cd.name_len == 0 { return di }
  na := unchecked bitcast(ptr(mut rt::Arena), D_QUAL_NA)
  cnt := rt::vec_len(decls)
  mut nset := 0
  mut i : usize = 0
  while i < cnt {
    d := deref(decl_at(Decl, rt::vec_get(decls, i)))
    if d_ovl_same_set(d, cd, src) { nset = nset + 1 }
    i = i + 1
  }
  if nset < 2 { return di }
  mut nargs := 0
  mut g : Option(ptr(mut Arg)) = D_QUAL_ARGS
  loop { match g { Some(gq) => { ga := deref(arg_p(gq)) ; nargs = nargs + 1 ; g = ga.next }; None => { break } } }
  mut hit : usize = 0
  mut nhit := 0
  i = 0
  while i < cnt {
    d := deref(decl_at(Decl, rt::vec_get(decls, i)))
    if d_ovl_same_set(d, cd, src) {
      mut np := 0
      mut p := d.params_head
      loop { match p { Some(pq) => { pm := deref(param_p(pq)) ; np = np + 1 ; p = pm.next }; None => { break } } }
      mut ok := np == nargs
      if ok {
        mut pp := d.params_head
        mut gg : Option(ptr(mut Arg)) = D_QUAL_ARGS
        loop {
          match pp {
            Some(ppq) => {
              match gg {
                None => { break }
                Some(ggq) => {
                  pm2 := deref(param_p(ppq))
                  ga2 := deref(arg_p(ggq))
                  at := d_ovl_arg_type(ga2.e, na, src)
                  if at.n != 0 and pm2.tl != 0 {
                    if d_ovl_norm_type(src, at.s, at.n) != d_ovl_norm_type(src, pm2.ts, pm2.tl) { ok = false }
                  }
                  pp = pm2.next
                  gg = ga2.next
                }
              }
            }
            None => { break }
          }
        }
      }
      if ok { nhit = nhit + 1 ; hit = i + 1 }
    }
    i = i + 1
  }
  if nhit == 1 { return hit }
  di
}

## How many declarations share decl `cd`'s exact (module, name)?
d_ovl_set_size := fn(decls : rt::Vec, src : ptr(u8), cd : Decl) -> usize {
  mut n : usize = 0
  mut i : usize = 0
  while i < rt::vec_len(decls) {
    d := deref(decl_at(Decl, rt::vec_get(decls, i)))
    if d_ovl_same_set(d, cd, src) { n = n + 1 }
    i = i + 1
  }
  n
}

## Do two decls have the SAME parameter signature (arity + each parameter's normalized base type)?
## Two members of an overload set differ here by construction; a genuine DUPLICATE declaration does
## not, and must stay a label clash.
d_ovl_sig_eq := fn(da : Decl, db : Decl, src : ptr(u8)) -> bool {
  mut pa := da.params_head
  mut pb := db.params_head
  mut ok := true
  loop {
    match pa {
      Some(paq) => {
        match pb {
          Some(pbq) => {
            ma := deref(param_p(paq))
            mb := deref(param_p(pbq))
            if d_ovl_norm_type(src, ma.ts, ma.tl) != d_ovl_norm_type(src, mb.ts, mb.tl) { ok = false }
            pa = ma.next
            pb = mb.next
          }
          None => { ok = false; break }
        }
      }
      None => {
        if param_any(pb) { ok = false }
        break
      }
    }
  }
  ok
}

## Can the WAT backend keep BOTH of these same-named decls, because it labels them apart? Only for a
## driver-disambiguated overload set: two kind-1 fns of one INJECTED module (never the entry module,
## whose calls are bare and therefore carry no decl identity for `wat.al` to name) whose parameter
## signatures differ. `d_qual_expr` registers the resolved targets with `wat::wat_ovl_mark`, and
## `wat.al` suffixes exactly those spans. Any other pair is still the label collision it always was.
d_ovl_wat_separable := fn(da : Decl, db : Decl, src : ptr(u8)) -> bool {
  if D_BACKEND != 0 { return false }
  if da.kind != 1 or db.kind != 1 { return false }
  ## BOTH members must have been reached by a QUALIFIED call, so both call sites carry a decl
  ## identity and `wat.al` will suffix both definitions AND both calls. A member reached only by a
  ## BARE call is unregistered: leaving it in would emit two `$name` definitions and a `$name` call
  ## that names neither — so such a set still drops the injected closure, exactly as before.
  if wat::wat_ovl_marked(da.name_start) == false { return false }
  if wat::wat_ovl_marked(db.name_start) == false { return false }
  if d_mod_seg_eq(src, da.mod_start, da.mod_len, db.mod_start, db.mod_len) == false { return false }
  if d_mod_seg_eq(src, da.mod_start, da.mod_len, D_EMS, D_EML) { return false }
  if d_ovl_sig_eq(da, db, src) { return false }
  true
}

## The decl index + 1 of the fn a QUALIFIED callee span `[cs,cl)` names, as seen from the module
## `[ms,ml)` that contains the call — else 0. The head's first segment is a name of the calling module's
## scope, resolved outwards (`lower_layout::head_module_at`, MOD-16, #1916), as check and x86_64 resolve it.
## A head that names no module of the tree there takes one of three bounded forms:
##   • FULL path (`alloc::vec::push`) — `d_find_fn_decl` already matches tail-name + mangled module head.
##   • module ALIAS (`mm := std::math` then `mm::sqrt`) — the single-segment head is looked up among the
##     CALLING module's own alias decls (parser: a module alias is a kind-0/arity-0 decl whose `ret`
##     span holds the RHS PATH, `std::math`, and whose value is the `Num(0)` placeholder); that path is
##     the effective head, matched against the target decl's mangled module (`std__math`) by
##     `d_mod_seg_eq`.
##   • one PUB re-export (`facade::math::floor`) — the multi-segment head resolves its final `math`
##     binding in `facade` through the one-hop helper above, then uses the same declaration scan.
## An unknown head resolves to 0 (so `mem::…` and friends are never diverted).
d_qual_target := fn(cs : usize, cl : usize, ms : usize, ml : usize, decls : rt::Vec, src : ptr(u8)) -> usize {
  cp := d_colon_pos(src, cs, cl)
  if cp < 0 { return 0 }
  hl := usize(cp)                    ## module-head length (source form)
  mut dv := decls
  mut hs1 : usize = 0
  mut hn1 : usize = 0
  mut scoped := false
  hm := lower_layout::head_module_at(ptr(dv), src, cs, hl)
  match hm { Some(m) => { hs1 = m.s; hn1 = m.l; scoped = true }; None => {} }
  if not scoped {
    direct := d_find_fn_decl(cs, cl, decls, src)
    if direct != 0 { return d_ovl_pick(decls, src, direct) }
  }
  ts := cs + hl + 2                  ## tail fn-name span (past the `::`)
  tl := cl - hl - 2
  if tl == 0 { return 0 }
  cnt := rt::vec_len(decls)
  mut ehs := 0
  mut ehn := 0
  mut i : usize = 0
  if scoped { ehs = hs1 ; ehn = hn1 }
  else if d_colon_pos(src, cs, hl) >= 0 {
    ## Exactly one facade re-export: `facade::math::floor` → RHS `std::math`.
    one := d_one_reexport_module(src, cs, hl, decls)
    if one.n == 0 { return 0 }
    ehs = one.s
    ehn = one.n
  } else {
    ## A single-segment head is a local alias (`mm := std::math`), looked up only in the
    ## calling module. Unlike the re-export branch, this is not a public-surface lookup.
    while i < cnt {
      d := deref(decl_at(Decl, rt::vec_get(decls, i)))
      if d.is_fn == false and d.kind == 0 and d.arity == 0 and d.ret_tl != 0 and d.name_len == hl {
        if str_at((src + d.name_start), d.name_len) == str_at((src + cs), hl) {
          if d_mod_seg_eq(src, d.mod_start, d.mod_len, ms, ml) { ehs = d.ret_ts ; ehn = d.ret_tl }
        }
      }
      i += 1
    }
  }
  if ehn == 0 { return 0 }
  mut r := 0
  i = 0
  while i < cnt {
    d := deref(decl_at(Decl, rt::vec_get(decls, i)))
    if d.is_fn and d.name_len != 0 {
      if str_at((src + d.name_start), d.name_len) == str_at((src + ts), tl) {
        if d_mod_seg_eq(src, d.mod_start, d.mod_len, ehs, ehn) { r = i + 1 }
      }
    }
    i += 1
  }
  d_ovl_pick(decls, src, r)
}

## GENERIC GATE (bounded, target-specific). A resolved injected generic is still reported as
## UNRESOLVED unless it is the one AArch64 slice whose end-to-end evidence is green. This keeps all
## other generic library entry points fail-loud while the backend mono path is completed incrementally.
## The accepted slice is `base::slice::sort`: its scalar `Slice(T)` argument and same-module helper
## closure are handled by aarch64. `sort_by`, other injected generic entry points, and RV64 remain
## gated until they have their own reproducer and evidence.
mut D_BACKEND := 0
## The entry module's mangled-name span. RV64/WAT keep generic bare callees inside this module only;
## AArch64 switches to the caller-module span for the one permitted injected mono closure.
mut D_EMS : usize = 0
mut D_EML : usize = 0
## #1740 — the decl index + 1 of the function a BARE call names through a named alias of the calling
## module `[ms,ml)` (`h := lower::a::a_helper`, then `h()`), else 0. Modules §4.1: an alias is erased and
## names the declaration its path names, so the call is that declaration's. x86_64 answers it with
## `lower::binding_callee_idx` (`callee_decl_idx`'s fallback); this asks the same resolver, so the twins
## and x86_64 cannot disagree on the target. Only a name the calling module does not itself declare as
## a function is an alias call: its own function is the ordinary bare call, left as it is.
d_alias_callee := fn(cs : usize, cl : usize, ms : usize, ml : usize, decls : rt::Vec, src : ptr(u8)) -> usize {
  if cl == 0 or d_colon_pos(src, cs, cl) >= 0 { return 0 }
  cnt := rt::vec_len(decls)
  mut i : usize = 0
  while i < cnt {
    d := deref(decl_at(Decl, rt::vec_get(decls, i)))
    if d.is_fn and d.name_len == cl and d_mod_seg_eq(src, d.mod_start, d.mod_len, ms, ml) {
      if str_at((src + d.name_start), d.name_len) == str_at((src + cs), cl) { return 0 }
    }
    i += 1
  }
  mut dv := decls
  bi := lower::binding_callee_idx(ptr(dv), src, cs, cl, ms, ml)
  if bi < 0 { return 0 }
  td := deref(decl_at(Decl, rt::vec_get(decls, usize(bi))))
  if not td.is_fn or td.is_generic or td.name_len == 0 { return 0 }
  usize(bi) + 1
}
d_qual_target_ok := fn(cs : usize, cl : usize, ms : usize, ml : usize, decls : rt::Vec, src : ptr(u8)) -> usize {
  di := d_qual_target(cs, cl, ms, ml, decls, src)
  if di == 0 { return 0 }
  d := deref(decl_at(Decl, rt::vec_get(decls, di - 1)))
  if d.is_generic {
    if D_BACKEND != 1 { return 0 }
    if d.mod_len != 11 or str_at((src + d.mod_start), d.mod_len) != "base__slice" { return 0 }
    if d.name_len != 4 or str_at((src + d.name_start), d.name_len) != "sort" { return 0 }
  }
  di
}

## ---- pass state (module globals, so the recursive walkers keep their 6-parameter shape) ----
## `D_KEEP` — 0, or the arena address of a per-decl REACHABILITY byte-block (one word per decl).
## When set, the walker MARKS every decl a call can resolve to (qualified target and/or every
## bare-name candidate) instead of rewriting, and raises `D_KEEP_CHANGED` on each new mark, so the
## caller can iterate the call graph to a fixpoint.
mut D_KEEP : usize = 0
mut D_KEEP_CHANGED : usize = 0
## `D_QUAL_RW` — 1 while the walker is REWRITING resolvable qualified callees to their target's bare
## name span. The two phases are deliberately separate: nothing is rewritten until the kept decl set
## has been proven free of duplicate emitted names, because a rewrite into an ambiguous bare name
## would let the backend bind the call to the WRONG same-named function (a silent miscompile).
mut D_QUAL_RW : usize = 0
## Mark every decl a call to `[cs,cl)` could bind to. A qualified callee marks its EXACT resolved
## target; a bare callee marks EVERY fn decl of that name (the module-unaware backends resolve a bare
## name by scanning all decls, so all candidates are live and the duplicate guard must see them).
## A generic bare callee is marked only when it belongs to the caller's module. This retains a
## same-module helper reached by a permitted injected generic instance without making an unrelated
## same-named library generic reachable from the entry module. Qualified injected entry points still
## pass through `d_qual_target_ok` above.
## On RV64/WAT retain the original entry-module boundary; only AArch64's bounded mono slice needs
## the caller-module rule while walking a generic function body.
mut D_GENERIC_WALK := 0
d_mark_callee := fn(cs : usize, cl : usize, ms : usize, ml : usize, decls : rt::Vec, src : ptr(u8)) {
  if D_KEEP == 0 { return }
  kb := unchecked bitcast(ptr(mut u8), D_KEEP)
  if d_colon_pos(src, cs, cl) >= 0 {
    di := d_qual_target_ok(cs, cl, ms, ml, decls, src)
    if di != 0 {
      if rt::rec_get(kb, di - 1) == 0 { rt::rec_set(kb, di - 1, 1) ; D_KEEP_CHANGED = 1 }
      ## OVERLOAD LABELS (#567). A QUALIFIED call resolves to ONE member, and `d_qual_expr`'s rewrite
      ## replaces the callee with that member's own NAME SPAN — so the call site carries the decl's
      ## identity and `wat.al` can name it. Register the span here, in the MARKING sweep, so
      ## `d_kept_name_clash` (which runs after this fixpoint and before the rewrite) can see which
      ## same-named pairs the wat emitter is able to label apart. A BARE callee marks every candidate
      ## below and registers NOTHING: its call site carries no decl identity, so such a set stays the
      ## label collision it always was and still drops the injected closure.
      if D_BACKEND == 0 {
        td := deref(decl_at(Decl, rt::vec_get(decls, di - 1)))
        if d_ovl_set_size(decls, src, td) > 1 { wat::wat_ovl_mark(td.name_start) }
      }
    }
    return
  }
  ## #1740: a bare call through a named alias reaches the aliased function, which `d_qual_expr` names.
  ai := d_alias_callee(cs, cl, ms, ml, decls, src)
  if ai != 0 {
    if rt::rec_get(kb, ai - 1) == 0 { rt::rec_set(kb, ai - 1, 1) ; D_KEEP_CHANGED = 1 }
  }
  if ai == 0 and lower_layout::intrinsic_spelling(src, cs, cl) { d_mark_intrinsic_alias(cs, cl, decls, src) }
  cnt := rt::vec_len(decls)
  mut i : usize = 0
  while i < cnt {
    d := deref(decl_at(Decl, rt::vec_get(decls, i)))
    if d.kind == 1 and d.name_len == cl and cl != 0 {
      if str_at((src + d.name_start), d.name_len) == str_at((src + cs), cl) {
        mut allow := true
        if d.is_generic {
          mut same_mod := d_mod_seg_eq(src, d.mod_start, d.mod_len, D_EMS, D_EML)
          if D_BACKEND == 1 and D_GENERIC_WALK != 0 { same_mod = d_mod_seg_eq(src, d.mod_start, d.mod_len, ms, ml) }
          if same_mod == false { allow = false }
        }
        if allow {
          if rt::rec_get(kb, i) == 0 { rt::rec_set(kb, i, 1) ; D_KEEP_CHANGED = 1 }
        }
      }
    }
    i += 1
  }
}

## #2285: a call spelled like an intrinsic that an alias of an ANCESTOR module answers (`shl := m::f` in
## `sub`, called in `sub::c`) keeps the function the alias names. With the function pruned the alias named
## nothing, and the call fell back to the intrinsic: a wrong value where the twins now trap, located.
d_mark_intrinsic_alias := fn(cs : usize, cl : usize, decls : rt::Vec, src : ptr(u8)) {
  ## unchecked-ok: `D_KEEP` holds the reachability block's arena address (see its declaration).
  kb := unchecked bitcast(ptr(mut u8), D_KEEP)
  mut dv := decls
  al : Option(usize) = lower_layout::program_fn_alias(ptr(dv), src, cs, cl)
  match al {
    Some(ai) => {
      cnt := rt::vec_len(decls)
      mut i : usize = 0
      while i < cnt {
        if lower_layout::fn_alias_names(ptr(dv), src, ai, i) and rt::rec_get(kb, i) == 0 { rt::rec_set(kb, i, 1) ; D_KEEP_CHANGED = 1 }
        i += 1
      }
    }
    None => {}
  }
}

## Walk `e`: mark reachable callees (`D_KEEP`) and/or rewrite a resolvable `::`-qualified callee to
## the target decl's bare NAME span (`D_QUAL_RW`).
d_qual_expr := fn(e : ptr(Expr), ms : usize, ml : usize, decls : rt::Vec, na : ptr(mut rt::Arena), src : ptr(u8)) {
  match deref(e) {
    Expr::Bin(op, l, r) => { d_qual_expr(l, ms, ml, decls, na, src); d_qual_expr(r, ms, ml, decls, na, src) }
    Expr::Unchecked(inner) => { d_qual_expr(inner, ms, ml, decls, na, src) }
    Expr::AddrOf(inner) => { d_qual_expr(inner, ms, ml, decls, na, src) }
    Expr::Deref(inner) => { d_qual_expr(inner, ms, ml, decls, na, src) }
    Expr::Try(inner) => { d_qual_expr(inner, ms, ml, decls, na, src) }
    Expr::Field(b, ffs, ffl) => { d_qual_expr(b, ms, ml, decls, na, src) }
    Expr::Index(b, ix) => { d_qual_expr(b, ms, ml, decls, na, src); d_qual_expr(ix, ms, ml, decls, na, src) }
    Expr::If(c, th, el) => { d_qual_expr(c, ms, ml, decls, na, src); d_qual_expr(th, ms, ml, decls, na, src); d_qual_expr(el, ms, ml, decls, na, src) }
    Expr::Var(vs, vl) => { d_qual_var(e, vs, vl, decls, src) }
    Expr::Call(cs, cl, nargs, ah) => {
      mut g : Option(ptr(mut Arg)) = ah
      loop {
        match g {
          Some(gq) => {
            ga := deref(arg_p(gq))
            d_qual_expr(ga.e, ms, ml, decls, na, src)
            g = ga.next
          }
          None => { break }
        }
      }
      ## The ARG list of THIS call, for `d_ovl_pick`'s signature match. Set AFTER the recursion
      ## above so a nested call in an argument has already consumed (and restored) its own.
      D_QUAL_ARGS = ah
      d_mark_callee(cs, cl, ms, ml, decls, src)
      if D_QUAL_RW != 0 {
        D_QUAL_ARGS = ah
        mut di := d_qual_target_ok(cs, cl, ms, ml, decls, src)
        if di == 0 { di = d_own_syscall(cs, cl, ms, ml, decls, src) }
        if di == 0 { di = d_alias_callee(cs, cl, ms, ml, decls, src) }
        if di != 0 {
          td := deref(decl_at(Decl, rt::vec_get(decls, di - 1)))
          nc := Expr.Call(td.name_start, td.name_len, nargs, ah)
          deref(unchecked bitcast(ptr(mut Expr), e)) = nc
        }
      }
    }
    Expr::Num | Expr::BoolLit | Expr::Match | Expr::StructLit | Expr::EnumLit
      | Expr::StrLit | Expr::ArrayLit | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Lambda
      | Expr::FnRef | Expr::Bitcast | Expr::Loop => {}
  }
}
## IR slice 2a (`docs/ir-slice-2.md`). A BARE call to a bodyless `@abi(syscall)` declaration of the
## caller's own module (Modules: a bare name resolves in its own module first) — the 1-based index of
## that declaration, else 0. The same call is declared in more than one library module (`sys_write` in
## `std::io` and `std::fmt`), and each module calls its own trampoline, so the call is rewritten to the
## declaration's own name span: the call site then carries the callee's identity, and every twin names
## the trampoline by its module-qualified symbol (`ir::put_fn_symbol`).
d_own_syscall := fn(cs : usize, cl : usize, ms : usize, ml : usize, decls : rt::Vec, src : ptr(u8)) -> usize {
  if d_colon_pos(src, cs, cl) >= 0 { return 0 }
  cnt := rt::vec_len(decls)
  mut r : usize = 0
  mut i : usize = 0
  while i < cnt {
    d := deref(decl_at(Decl, rt::vec_get(decls, i)))
    if d.is_fn and d.kind == lower_layout::DECL_KIND_SYSCALL and d.name_len == cl and cl != 0 {
      if str_at((src + d.name_start), d.name_len) == str_at((src + cs), cl) and d_mod_seg_eq(src, d.mod_start, d.mod_len, ms, ml) { r = i + 1 }
    }
    i += 1
  }
  r
}
## Is `b` a byte of a path segment's identifier (`[A-Za-z0-9_]`)?
d_path_ident_byte := fn(b : u8) -> bool {
  (b >= 97 and b <= 122) or (b >= 65 and b <= 90) or (b >= 48 and b <= 57) or b == 95
}
## The module path written before a qualified value's tail span `vs` (`std::sysno` of `std::sysno::MMAP`).
## The parser keeps only the LAST segment as the `Var` span (`parser::p_factor`, "qualified VALUE
## path"), so the head is read back from the source: the `ident ::` segments that end at `vs`.
d_qual_head_before := fn(src : ptr(u8), vs : usize) -> CSpan {
  mut start := vs
  loop {
    if start < 3 { break }
    if str_at((src + start - 2), 2) != "::" { break }
    mut b := start - 2
    while b > 0 and d_path_ident_byte(bytes(str_at((src + b - 1), 1))[0]) { b = b - 1 }
    if b == start - 2 { break }
    start = b
  }
  if start == vs { return CSpan(s = 0, n = 0) }
  CSpan(s = start, n = vs - 2 - start)
}
## The 1-based index of the module VALUE declaration a qualified name `m::…::NAME` names — a constant
## or global of module `m::…`, `vs`/`vl` being the tail `NAME` — else 0.
d_find_value_decl := fn(vs : usize, vl : usize, decls : rt::Vec, src : ptr(u8)) -> usize {
  hd := d_qual_head_before(src, vs)
  if hd.n == 0 or vl == 0 { return 0 }
  mut hs := hd.s
  mut hl := hd.n
  ## The head is a name of the reading module's scope, resolved outwards (`lower_layout::head_module_at`).
  mut dv := decls
  hm := lower_layout::head_module_at(ptr(dv), src, hd.s, hd.n)
  match hm { Some(m) => { hs = m.s; hl = m.l }; None => {} }
  ts := vs
  tl := vl
  cnt := rt::vec_len(decls)
  mut r : usize = 0
  mut i : usize = 0
  while i < cnt {
    d := deref(decl_at(Decl, rt::vec_get(decls, i)))
    if d.is_fn == false and d.kind == lower_layout::DECL_KIND_VALUE and d.name_len == tl {
      if str_at((src + d.name_start), d.name_len) == str_at((src + ts), tl) and d_mod_seg_eq(src, d.mod_start, d.mod_len, hs, hl) { r = i + 1 }
    }
    i += 1
  }
  r
}
## How many module value declarations are named `[vs, vs+vl)`, across every module.
d_value_name_count := fn(vs : usize, vl : usize, decls : rt::Vec, src : ptr(u8)) -> usize {
  cnt := rt::vec_len(decls)
  mut k : usize = 0
  mut i : usize = 0
  while i < cnt {
    d := deref(decl_at(Decl, rt::vec_get(decls, i)))
    if d.is_fn == false and d.kind == lower_layout::DECL_KIND_VALUE and d.name_len == vl and vl != 0 {
      if str_at((src + d.name_start), d.name_len) == str_at((src + vs), vl) { k = k + 1 }
    }
    i += 1
  }
  k
}
## IR slice 2a. A qualified module value `m::NAME` (`std::sysno::MMAP`): the marking sweep keeps its
## declaration reachable (the twins name a module value by its bare identifier, so it only has to be
## emitted), and the rewriting sweep replaces the name with the declaration's own name span, so the
## shared IR's builder, which resolves a name by that identity first, finds exactly it.
d_qual_var := fn(e : ptr(Expr), vs : usize, vl : usize, decls : rt::Vec, src : ptr(u8)) {
  di := d_find_value_decl(vs, vl, decls, src)
  if di == 0 { return }
  ## The twins read a module value by its BARE name, so this is sound only when no other module value
  ## carries that name: otherwise the bare read could bind the wrong one (measured:
  ## `test/package/module_global_shadow`'s `G + geo::G` answered 2 where 42 is due). Such a path keeps
  ## today's located trap.
  if d_value_name_count(vs, vl, decls, src) != 1 { return }
  if D_KEEP != 0 {
    ## unchecked-ok: `D_KEEP` holds the reachability block's arena address (see its declaration).
    kb := unchecked bitcast(ptr(mut u8), D_KEEP)
    if rt::rec_get(kb, di - 1) == 0 { rt::rec_set(kb, di - 1, 1) ; D_KEEP_CHANGED = 1 }
  }
  if D_QUAL_RW != 0 {
    td := deref(decl_at(Decl, rt::vec_get(decls, di - 1)))
    nv := Expr.Var(td.name_start, td.name_len)
    ## unchecked-ok: the walker rewrites the node in place, as `d_qual_expr`'s call arm does (#760's typed handle is pending).
    deref(unchecked bitcast(ptr(mut Expr), e)) = nv
  }
}
d_qual_stmts := fn(head : Option(ptr(mut Stmt)), ms : usize, ml : usize, decls : rt::Vec, na : ptr(mut rt::Arena), src : ptr(u8)) {
  mut st : Option(ptr(mut Stmt)) = head
  loop {
    match st {
      Some(stq) => {
        x := deref(stmt_p(Stmt, stq))
        match x {
          Stmt::Assign(ns, nl, v, nx) => { d_qual_expr(v, ms, ml, decls, na, src) }
          Stmt::Return(rv, nx) => { if unchecked bitcast(usize, rv) != 0 { d_qual_expr(rv, ms, ml, decls, na, src) } }
          Stmt::ExprStmt(e, nx) => { d_qual_expr(e, ms, ml, decls, na, src) }
          Stmt::If(c, th, el, nx) => { d_qual_expr(c, ms, ml, decls, na, src); d_qual_stmts(th, ms, ml, decls, na, src); d_qual_stmts(el, ms, ml, decls, na, src) }
          Stmt::While(c, b, nx) => { d_qual_expr(c, ms, ml, decls, na, src); d_qual_stmts(b, ms, ml, decls, na, src) }
          Stmt::For(fns, fnl, lo, hi, b, nx) => { if unchecked bitcast(usize, lo) != 0 { d_qual_expr(lo, ms, ml, decls, na, src) }; if unchecked bitcast(usize, hi) != 0 { d_qual_expr(hi, ms, ml, decls, na, src) }; d_qual_stmts(b, ms, ml, decls, na, src) }
          Stmt::Loop(b, nx) => { d_qual_stmts(b, ms, ml, decls, na, src) }
          Stmt::Unchecked(b, nx) => { d_qual_stmts(b, ms, ml, decls, na, src) }
          Stmt::AllocWith(ae, b, nx) => { d_qual_stmts(b, ms, ml, decls, na, src) }
          Stmt::DerefAssign(p, v, nx) => { d_qual_expr(p, ms, ml, decls, na, src); d_qual_expr(v, ms, ml, decls, na, src) }
          Stmt::IndexAssign(b, ix, v, nx) => { d_qual_expr(b, ms, ml, decls, na, src); d_qual_expr(ix, ms, ml, decls, na, src); d_qual_expr(v, ms, ml, decls, na, src) }
          Stmt::FieldAssign(bns, bnl, ffs, ffl, fv, nx) => { d_qual_expr(fv, ms, ml, decls, na, src) }
          Stmt::FieldPathAssign(pl, fpv, nx) => { d_qual_expr(fpv, ms, ml, decls, na, src) }
          Stmt::IndexFieldAssign(b, ix, ffs, ffl, v, nx) => { d_qual_expr(v, ms, ml, decls, na, src) }
          Stmt::Match(sc, ah, nx) => { d_qual_expr(sc, ms, ml, decls, na, src) }
          Stmt::Break | Stmt::Continue | Stmt::CompIf | Stmt::CompFor | Stmt::CompMatch
            | Stmt::CompForRange => {}
        }
        st = stmt_next(stq)
      }
      None => { break }
    }
  }
}
## Walk every fn body (+ trailing return expr) of the decls currently flagged in `keep` — or of ALL
## fn decls when `keep` is 0. One sweep of the marking / rewriting pass.
d_qual_sweep := fn(decls : rt::Vec, na : ptr(mut rt::Arena), src : ptr(u8), keep : usize) {
  cnt := rt::vec_len(decls)
  mut i : usize = 0
  while i < cnt {
    mut live := true
    if keep != 0 { live = rt::rec_get(unchecked bitcast(ptr(mut u8), keep), i) != 0 }
    if live {
      d := deref(decl_at(Decl, rt::vec_get(decls, i)))
      if d.kind == 1 or d.kind == 5 {
        prev_generic_walk := D_GENERIC_WALK
        D_GENERIC_WALK = 0
        if d.is_generic { D_GENERIC_WALK = 1 }
        ## the enclosing signature + body an argument's type is recovered from (`d_ovl_arg_type`)
        D_QUAL_PH = d.params_head
        D_QUAL_BODY = d.body_stmts
        D_QUAL_NA = unchecked bitcast(usize, na)
        d_qual_stmts(d.body_stmts, d.mod_start, d.mod_len, decls, na, src)
        if unchecked bitcast(usize, d.value) != 0 { d_qual_expr(d.value, d.mod_start, d.mod_len, decls, na, src) }
        D_QUAL_PH = Option.None
        D_QUAL_BODY = Option.None
        D_GENERIC_WALK = prev_generic_walk
      }
    }
    i += 1
  }
}

## Does decl `d` emit a bare LINKER LABEL of its own name? (A kind-1 fn, or a module-level VALUE
## global — the two decl shapes the module-unaware backends name by the source identifier.)
## An alias of a type (`Node := Leaf`, `Two := Pair(u64)`, `Word := u64`) is erased too and emits none; pruned, it
## left the name to mean another module's type (#1839).
d_emits_bare_label := fn(d : Decl, decls : rt::Vec, src : ptr(u8)) -> bool {
  if d.kind == 1 { return true }
  if lower_layout::is_type_alias(ptr(decls), src, d) { return false }
  ## #1740: a binding `mk := m::mk` (an alias, or a brand) is kind 0 with a placeholder value and its
  ## path in the `ret` span; it is erased (Modules §4.1) and emits no label, so it is no module value
  ## (`ret_tl == 0`, as `lower`'s data emitter tells them apart) and cannot clash with `m::mk`.
  return d.is_fn == false and d.kind == 0 and d.arity == 0 and d.ret_tl == 0 and unchecked bitcast(usize, d.value) != 0
}

## Do two KEPT decls emit the SAME bare label? The module-unaware backends have exactly one label per
## source identifier, so a collision is both an assembler reject AND — worse — an ambiguous bare-name
## call resolution. The caller drops the whole injected `lib/` set when this is true.
d_kept_name_clash := fn(decls : rt::Vec, src : ptr(u8), keep : usize) -> bool {
  kb := unchecked bitcast(ptr(mut u8), keep)
  cnt := rt::vec_len(decls)
  mut i : usize = 0
  while i < cnt {
    if rt::rec_get(kb, i) != 0 {
      di := deref(decl_at(Decl, rt::vec_get(decls, i)))
      if di.name_len != 0 and d_emits_bare_label(di, decls, src) {
        mut j := i + 1
        while j < cnt {
          if rt::rec_get(kb, j) != 0 {
            dj := deref(decl_at(Decl, rt::vec_get(decls, j)))
            if dj.name_len == di.name_len and str_at((src + dj.name_start), dj.name_len) == str_at((src + di.name_start), di.name_len) {
              if d_emits_bare_label(dj, decls, src) and d_ovl_wat_separable(di, dj, src) == false { return true }
            }
          }
          j += 1
        }
      }
    }
    i += 1
  }
  return false
}

## Resolve module-qualified callees for the module-unaware backends and PRUNE the injected `lib/`
## closure down to what the program actually reaches. Returns the decl vector to emit.
##
## The backends emit EVERY kind-1 decl under its bare source name, so handing them the whole ambient
## closure would (a) define `unwrap`/`map`/`eq`/… several times over — the assembler rejects the file —
## and (b) make a bare call ambiguous. So:
##   1. seed `keep` with every decl of the ENTRY module (index `n-1`'s module name) plus every decl
##      that emits no label of its own (structs, enums, aliases, type decls — kept wholesale, they
##      only inform layout);
##   2. iterate the call graph to a fixpoint, marking each callee a kept fn can bind to (a qualified
##      call marks its exact target; a bare call marks EVERY same-named candidate, so ambiguity is
##      visible to the guard);
##   3. if any two kept decls would emit the SAME bare label, DROP the whole injected set and fall
##      back to the entry module alone — precisely the pre-injection decl set, so a program that
##      compiled before still compiles the same way, and nothing is ever bound to the wrong function;
##   4. otherwise rewrite the qualified callees to their target's bare name and emit the kept set.
d_resolve_and_prune := fn(decls : rt::Vec, na : ptr(mut rt::Arena), src : ptr(u8), ems : usize, eml : usize, tar : ptr(mut rt::Arena)) -> rt::Vec {
  wat::wat_ovl_reset()
  cnt := rt::vec_len(decls)
  kb := rt::bump(deref(tar), cnt * 8 + 8)
  mut i : usize = 0
  while i < cnt {
    d := deref(decl_at(Decl, rt::vec_get(decls, i)))
    mut seed : usize = 0
    if d_mod_seg_eq(src, d.mod_start, d.mod_len, ems, eml) { seed = 1 }
    ## a decl that emits no label of its own (struct / enum / alias / type decl) only informs layout,
    ## so the whole injected set is kept. (Dropping the GENERIC ones was tried and is WRONG: PASS 1
    ## already recorded their names in the parser's enum table, so `Option.Some(20)` still parses as an
    ## EnumLit and, with the decl gone, lowers with discriminant -1.)
    if d_emits_bare_label(d, decls, src) == false { seed = 1 }
    rt::rec_set(rt::rec_at(kb), i, seed)
    i += 1
  }
  D_QUAL_RW = 0
  D_KEEP = kb
  D_KEEP_CHANGED = 1
  while D_KEEP_CHANGED != 0 {
    D_KEEP_CHANGED = 0
    d_qual_sweep(decls, na, src, kb)
  }
  D_KEEP = 0
  clash := d_kept_name_clash(decls, src, kb)
  if clash {
    ## fall back to the entry module alone (no rewriting ran, so every qualified callee still hits
    ## the backend's undefined-callee trap exactly as it did before the ambient closure existed).
    mut ud := rt::vec_cap(deref(tar), cnt + 1)
    i = 0
    while i < cnt {
      h := rt::vec_get(decls, i)
      d := deref(decl_at(Decl, h))
      if d_mod_seg_eq(src, d.mod_start, d.mod_len, ems, eml) { rt::vec_push(ud, h) }
      i += 1
    }
    return ud
  }
  D_QUAL_RW = 1
  d_qual_sweep(decls, na, src, kb)
  D_QUAL_RW = 0
  mut pd := rt::vec_cap(deref(tar), cnt + 1)
  i = 0
  while i < cnt {
    if rt::rec_get(rt::rec_at(kb), i) != 0 { rt::vec_push(pd, rt::vec_get(decls, i)) }
    i += 1
  }
  pd
}

## ---------------------------------------------------------------------------------------------
## WAT AGGREGATE-COMPARE GUARD.
## ---------------------------------------------------------------------------------------------
## The wat backend lowers a bare `==` / `!=` between two AGGREGATE values (struct / enum locals) to
## `i64.eq` on their stack ADDRESSES — it compares identity, not contents, and answers "not equal" for
## two structurally equal values. That is a PRE-EXISTING silent miscompile, not something this lane
## introduces: on the compiler as it stood BEFORE this change, a single-file program declaring its own
## payload enum and comparing two equal values already exits 22 instead of 42. It only becomes visible
## to the corpus once the ambient closure supplies `Option`/`Result`, which makes such a comparison
## reachable in `test/enum_eq_payload.al` where it previously trapped on the missing decl.
##
## A TRAP must never become a wrong answer, so a wat compile whose entry module compares aggregates
## falls back to the single-file front end — byte-for-byte the pipeline that produced the old trap.
## Detection runs on the FULLY parsed tree (the aggregate types are only known once the closure is in),
## and the fallback then re-runs the front end with the closure suppressed. Remove this guard when
## `wat.al` either compares aggregate contents or fails loud on the attempt.
mut D_AGGCMP : usize = 0
## Is `[cs,cl)` a local whose binding RHS gives it a struct/enum type, in the body `body`?
d_var_is_agg := fn(cs : usize, cl : usize, body : Option(ptr(mut Stmt)), decls : rt::Vec, na : ptr(mut rt::Arena), src : ptr(u8)) -> bool {
  if cl == 0 { return false }
  lt := d_local_type_span(body, cs, cl, decls, na, src)
  if lt.n == 0 { return false }
  return d_is_agg_type_name(decls, src, lt.s, lt.n)
}
## Does expression `e` denote an aggregate VALUE (a struct/enum literal, or a local bound to one)?
d_expr_is_agg := fn(e : ptr(Expr), body : Option(ptr(mut Stmt)), decls : rt::Vec, na : ptr(mut rt::Arena), src : ptr(u8)) -> bool {
  lt := d_lit_type_span(e, src)
  if lt.n != 0 { return true }
  vs := d_var_span(e)
  if vs.n != 0 { return d_var_is_agg(vs.s, vs.n, body, decls, na, src) }
  return false
}
## Raise `D_AGGCMP` when `e` contains an `==` (op 20) / `!=` (op 28) over an aggregate operand.
d_aggcmp_expr := fn(e : ptr(Expr), body : Option(ptr(mut Stmt)), decls : rt::Vec, na : ptr(mut rt::Arena), src : ptr(u8)) {
  match deref(e) {
    Expr::Bin(op, l, r) => {
      if op == 20 or op == 28 {
        if d_expr_is_agg(l, body, decls, na, src) { D_AGGCMP = 1 }
        if d_expr_is_agg(r, body, decls, na, src) { D_AGGCMP = 1 }
      }
      d_aggcmp_expr(l, body, decls, na, src)
      d_aggcmp_expr(r, body, decls, na, src)
    }
    Expr::Unchecked(inner) => { d_aggcmp_expr(inner, body, decls, na, src) }
    Expr::Try(inner) => { d_aggcmp_expr(inner, body, decls, na, src) }
    Expr::AddrOf(inner) => { d_aggcmp_expr(inner, body, decls, na, src) }
    Expr::Deref(inner) => { d_aggcmp_expr(inner, body, decls, na, src) }
    Expr::If(c, th, el) => { d_aggcmp_expr(c, body, decls, na, src); d_aggcmp_expr(th, body, decls, na, src); d_aggcmp_expr(el, body, decls, na, src) }
    Expr::Index(b, ix) => { d_aggcmp_expr(b, body, decls, na, src); d_aggcmp_expr(ix, body, decls, na, src) }
    Expr::Call(cs, cl, n, ah) => {
      mut g : Option(ptr(mut Arg)) = ah
      loop { match g { Some(gq) => { ga := deref(arg_p(gq)); d_aggcmp_expr(ga.e, body, decls, na, src); g = ga.next }; None => { break } } }
    }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Match | Expr::StructLit | Expr::Field
      | Expr::EnumLit | Expr::StrLit | Expr::ArrayLit | Expr::FloatLit | Expr::Slice | Expr::CompField
      | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => {}
  }
}
d_aggcmp_stmts := fn(head : Option(ptr(mut Stmt)), body : Option(ptr(mut Stmt)), decls : rt::Vec, na : ptr(mut rt::Arena), src : ptr(u8)) {
  mut st : Option(ptr(mut Stmt)) = head
  loop {
    match st {
      Some(stq) => {
        x := deref(stmt_p(Stmt, stq))
        match x {
          Stmt::Assign(ns, nl, v, nx) => { d_aggcmp_expr(v, body, decls, na, src) }
          Stmt::Return(rv, nx) => { if unchecked bitcast(usize, rv) != 0 { d_aggcmp_expr(rv, body, decls, na, src) } }
          Stmt::ExprStmt(e, nx) => { d_aggcmp_expr(e, body, decls, na, src) }
          Stmt::If(c, th, el, nx) => { d_aggcmp_expr(c, body, decls, na, src); d_aggcmp_stmts(th, body, decls, na, src); d_aggcmp_stmts(el, body, decls, na, src) }
          Stmt::While(c, b, nx) => { d_aggcmp_expr(c, body, decls, na, src); d_aggcmp_stmts(b, body, decls, na, src) }
          Stmt::For(fns, fnl, lo, hi, b, nx) => { d_aggcmp_stmts(b, body, decls, na, src) }
          Stmt::Loop(b, nx) => { d_aggcmp_stmts(b, body, decls, na, src) }
          Stmt::Unchecked(b, nx) => { d_aggcmp_stmts(b, body, decls, na, src) }
          Stmt::AllocWith(ae, b, nx) => { d_aggcmp_stmts(b, body, decls, na, src) }
          Stmt::Match(sc, ah, nx) => { d_aggcmp_expr(sc, body, decls, na, src) }
          Stmt::FieldAssign | Stmt::DerefAssign | Stmt::IndexAssign | Stmt::IndexFieldAssign
            | Stmt::FieldPathAssign | Stmt::Break | Stmt::Continue | Stmt::CompIf | Stmt::CompFor
            | Stmt::CompMatch | Stmt::CompForRange => {}
        }
        st = stmt_next(stq)
      }
      None => { break }
    }
  }
}
## 1 iff any fn of the ENTRY module `[ems,eml)` compares aggregates with `==` / `!=`.
d_entry_aggcmp := fn(decls : rt::Vec, na : ptr(mut rt::Arena), src : ptr(u8), ems : usize, eml : usize) -> bool {
  D_AGGCMP = 0
  cnt := rt::vec_len(decls)
  mut i : usize = 0
  while i < cnt {
    d := deref(decl_at(Decl, rt::vec_get(decls, i)))
    if d.kind == 1 and d_mod_seg_eq(src, d.mod_start, d.mod_len, ems, eml) {
      d_aggcmp_stmts(d.body_stmts, d.body_stmts, decls, na, src)
      if unchecked bitcast(usize, d.value) != 0 { d_aggcmp_expr(d.value, d.body_stmts, decls, na, src) }
    }
    i += 1
  }
  mut hit := false
  if D_AGGCMP != 0 { hit = true }
  hit
}

## ---------------------------------------------------------------------------------------------
## The NON-x86 (aarch64 / riscv64 / wat) MULTI-FILE front end.
## ---------------------------------------------------------------------------------------------
## Historically each of `compile_file_aarch64` / `compile_file_riscv64` / `compile_file_wat` did ONE
## read + lex + parse of ONE file with NO import resolution, so every module-qualified stdlib callee
## (`std::math::sqrt`, `alloc::vec::push`, `std::fmt::print`, …) was simply ABSENT from `decls` and the
## backend emitted its "undefined/builtin callee" trap — by measurement the single largest trap bucket
## on all three backends. `d_compile_file_multi` gives them the SAME front end the x86 single-file path
## runs: resolve the ambient `lib/` closure, then read + lex + 2-pass-parse EVERY module in it into ONE
## shared `decls` vector before the backend emits.
##
## The ambient closure is resolved by the ONE import resolver — `cli::ambient_paths` driven off
## `cli::lib_dir`, literally the two calls `cli::run_cli` makes before `driver::compile_files` for a
## single-file x86 build (`is_pkg == false`, so a 2-segment alias like `mm := std::math` injects too).
## No second resolver is written here.
##
## LAYERING NOTE: this is a driver → cli call, the inverse of the usual direction. The resolver is a
## CLI-tier concern (it reads `/proc/self/exe` to locate the shipped `lib/`); duplicating it in the
## driver would be a second resolver free to drift from the x86 path's. The self-host symbol space is
## FLAT — `parser.al` consumes `pub` but does not yet gate on visibility — so `cli::lib_dir` /
## `cli::ambient_paths` resolve from here today. When visibility IS gated, those two must be marked
## `pub` (or the pair lifted into a module both tiers may import).
##
## Returns the newline-joined compile list: the ambient `lib/` modules FIRST, the program LAST (so the
## program's module stays the entry, matching `compile_files_mode`'s last-module convention).
## 1 while the WAT aggregate-compare guard has forced a SINGLE-FILE retry (no ambient closure).
mut D_NOLIB : usize = 0
d_ambient_paths := fn(in out sc : rt::Arena, path : str) -> str {
  if D_RAW_PATHS != 0 { return path }
  mut ub := rt::strbuf(sc, path.len + 16)
  ku := rt::push_str(ub, path)
  kn := rt::push_byte(ub, 10)
  upaths := str_at(ub.data, ub.len)
  ## the WAT aggregate-compare guard's retry wants the bare entry file, with no ambient closure at all
  if D_NOLIB != 0 { return upaths }
  ldir := cli::lib_dir(sc)
  ap := cli::ambient_paths(sc, upaths, ldir, false)
  if ap.len == 0 { return upaths }
  mut cb := rt::strbuf(sc, ap.len + upaths.len + 16)
  k1 := rt::push_str(cb, ap)
  k2 := rt::push_str(cb, upaths)
  return str_at(cb.data, cb.len)
}

## Compile ONE `.al` program (plus its resolved ambient `lib/` closure) with a non-x86 backend:
## `backend` 0 = WAT, 1 = AArch64 GAS, 2 = RISC-V64 GAS. The front end is the two-pass multi-module
## shape of `compile_files_mode` (PASS 1 discovers enum-type names + the struct field-order table,
## PASS 2 re-parses with both), minus the x86-only tail (test runner, `_start` wrapper, sema, limits,
## lambda lifting, peephole) — those either belong to the x86 lowering or are not yet meaningful for
## these backends. Arenas are sized like `compile_files_mode`'s (the whole shipped `lib/` closure can
## reach ~300 KB of source); `mmap` is lazy so the resident cost stays proportional to what is used.
d_compile_file_multi := fn(path : str, backend : usize) -> strbuf::StrBuf {
  D_BACKEND = backend
  ## a dedicated scratch arena for import resolution — `paths` and every source `ambient_paths`
  ## read live in it, so it must outlive the call (it does: arenas are reclaimed at process exit).
  mut sc := rt::Arena(base = 0, off = 0, cap = 0)
  rt::arena_init(sc, 134217728)
  paths := d_ambient_paths(sc, path)
  mut tar := rt::Arena(base = 0, off = 0, cap = 0)
  ## `ir --modules` (`D_IR_ALL`, the census's `src/` row) keeps every built function's IR in `tar` until
  ## its report is flushed (`ir::report_program`), so its use grows with the number of functions the
  ## builder takes, not with the source alone. Measured on omen at `a70c8b51`: the `src/` walk (4675 of
  ## 5616 built) finished inside 512 MiB, and with #2055's pointer arithmetic over any pointee (4731
  ## built) it died with `rt: arena overflow (bump past cap)`. It gets 2 GiB; `mmap` is lazy, so the
  ## resident cost is still what is used (peak RSS about 750 MB either way). A fixed cap is still a
  ## fixed cap (#801).
  tcap : usize = if D_IR_ALL == 1 { 2147483648 } else { 536870912 }
  rt::arena_init(tar, tcap)
  mut na := rt::Arena(base = 0, off = 0, cap = 0)
  rt::arena_init(na, 536870912)
  ## tokens get their OWN arena, reset per module — see the long note in `compile_files_mode`: a
  ## module's tokens are dead once parsed, and sharing `tar` lets `dnode` clobber the tail tokens.
  mut tokar := rt::Arena(base = 0, off = 0, cap = 0)
  rt::arena_init(tokar, 536870912)
  ## scan the newline-joined path list into an rt `str`-vector for random access by module index
  pbase := paths.ptr
  mut pv := rt::vec_cap(tar, 256)
  mut si : usize = 0
  mut seg : usize = 0
  while si <= paths.len {
    mut isnl := true
    if si < paths.len { isnl = bytes(paths)[si] == 10 }
    if isnl {
      if si > seg {
        ph := rt::svec_str_push(pv, tar, str_at(pbase + seg, si - seg))
      }
      seg = si + 1
    }
    si += 1
  }
  n := rt::vec_len(pv)
  mut bld := strbuf::strbuf(tar, 16777216)
  mut name_start := rt::vec_cap(tar, n)
  mut name_len := rt::vec_cap(tar, n)
  mut mod_start := rt::vec_cap(tar, n)
  mut mod_len := rt::vec_cap(tar, n)
  scap := d_sep_cap(pv)
  mut seps := rt::vec_cap(tar, scap)   ## #1808: the module tree
  mut src_off := rt::vec_cap(tar, n)
  mut src_len := rt::vec_cap(tar, n)
  ## --- module NAMES (filename stems, or a `/lib/` path's mangled name `std__math`) ---
  ## The same Tooling §4 root rule the x86 front end applies (#516), so the three non-x86 backends
  ## agree with x86_64 about which declarations are root-level — all three mangle through
  ## `lower::is_root_mod`. Deliberately keyed on the PUBLISHED bare root ALONE, not on `d_is_root_path`:
  ## this entry point also serves the three single-file emit surfaces (`alatyr wat|aarch64|riscv64 F`),
  ## which publish no bare root, and recognising a lone `package.al` here would unprefix its
  ## declarations on those three backends — a real §6.1 gap, but a different one from this issue, and
  ## it moves a corpus row (`test/package/mod8_root_duplicate_names/root_legal_controls`).
  mut root_k := n
  mut k : usize = 0
  while k < n {
    p := rt::svec_str_get(pv, k)
    rt::vec_push(name_start, strbuf::buf_len(bld))
    before := strbuf::buf_len(bld)
    push_module_name(bld, p, seps)   ## #1808 records its tree
    nl := strbuf::buf_len(bld) - before
    rt::vec_push(name_len, nl)
    if d_is_bare_root_path(p) and d_is_root_path(p) == false {
      ## The root file's module identity is its own PATH, appended here as a second span. A source
      ## module path is an identifier run joined by `::`, and a path is not — it carries `/` and the
      ## `.al` suffix — so NO spelled module head can name this module at any resolver in the tree.
      ## That is Tooling §4's "excluded from module-path scanning … not also a module by its own
      ## stem" enforced once, in the identity itself, instead of at every head-matching site. An
      ## EMPTY identity would not do: a zero-length span compares equal to every other zero-length
      ## span, and the tree already uses `0/0` to mean "no module context".
      root_k = k
      rt::vec_push(mod_start, strbuf::buf_len(bld))
      pbefore := strbuf::buf_len(bld)
      krp := strbuf::push_str(bld, p)
      rt::vec_push(mod_len, strbuf::buf_len(bld) - pbefore)
    } else {
      rt::vec_push(mod_start, rt::vec_get(name_start, k))
      rt::vec_push(mod_len, nl)
    }
    k += 1
  }
  ## Modules §6.1 — the anonymous root's declarations emit UNPREFIXED on every backend. `0/0` clears
  ## a previous compile in the same process, exactly as the x86 path does.
  if root_k < n {
    mrs := lower::set_root_module(rt::vec_get(mod_start, root_k), rt::vec_get(mod_len, root_k))
    parser::set_root_display(rt::vec_get(mod_start, root_k), rt::vec_get(mod_len, root_k), rt::vec_get(name_start, root_k), rt::vec_get(name_len, root_k))
  } else {
    mrn := lower::set_root_module(0, 0)
    parser::set_root_display(0, 0, 0, 0)
  }
  amb := d_module_spans(pv, mod_start, mod_len, tar, true)
  lower_layout::set_stdlib_modules(amb.base, amb.n)
  ## --- then all module SOURCES, read off disk into the shared buffer ---
  k = 0
  while k < n {
    p := rt::svec_str_get(pv, k)
    rt::vec_push(src_off, strbuf::buf_len(bld))
    nread := read_file_into(bld, tar, p)
    rt::vec_push(src_len, nread)
    k += 1
  }
  base := unchecked bitcast(usize, strbuf::strbuf_base(bld))
  srcb : ptr(u8) = rt::rec_at(base)
  ## Publish this buffer's extent for the shared `ast` source recovery (`ast::set_src_extent`).
  ast::set_src_extent(strbuf::buf_len(bld))
  lower_layout::set_spelling_modules(strbuf::strbuf_base(bld), ptr(mod_start), ptr(mod_len), ptr(src_off), ptr(src_len), ptr(seps))  ## #1734, #1808
  ## #2285 — where each module's file is, for the calls spelled like an intrinsic
  tmods := d_module_spans(pv, mod_start, mod_len, tar, false)
  lower_layout::set_trusted_modules(tmods.base, tmods.n)
  dcap := strbuf::buf_len(bld) + 16
  mut decls := rt::vec_cap(tar, dcap)
  ## A twin compile reads the root file with its manifest in place; the check that ran before it (`check_files`)
  ## read the same binding as the manifest.
  parser::set_manifest_value(false, 0)
  k = 0
  while k < n {
    if d_is_root_path(rt::svec_str_get(pv, k)) {
      d_manifest_scan(str_at(base + rt::vec_get(src_off, k), rt::vec_get(src_len, k)), rt::vec_get(src_off, k))
      parser::set_manifest_value(MANIFEST_HAS, MANIFEST_VALUE_S)
    }
    k += 1
  }
  parser::set_structs_tbl(0)
  parser::clear_prog_bitcast()   ## #1718: PASS 1 keeps the two-argument reinterpret parse
  parser::clear_type_decls()
  mut nstr : usize = 0
  ## --- PASS 1: parse with a NULL enum table to discover enum-type names (results discarded) ---
  k = 0
  while k < n {
    soff := rt::vec_get(src_off, k)
    slen := rt::vec_get(src_len, k)
    tcap := slen + 16
    tokar.off = 0
    mut rt_toks := rt::vec_cap(tokar, tcap)
    zt := lexrt::lex_rt(str_at(base + soff, slen), soff, rt_toks, tokar)
    mut pc := PC(toks = ptr(rt_toks), src = rt::rec_at(base), idx = 0, arena = ptr(na), nstr = nstr, mod_s = rt::vec_get(mod_start, k), mod_l = rt::vec_get(mod_len, k), enums = unchecked bitcast(ptr(rt::Vec), 0))
    ## tell the parser where THIS module starts in the shared buffer, so a parser-level located reject
    ## counts its line from the MODULE base, not from the base of a buffer that holds every ambient
    ## stdlib module ahead of it (parser.al `src_line_at` / `P_MOD_BASE`).
    parser::set_module_base(soff)
    pr := parser::parse_program(pc, decls, tar)
    match pr { Result::Ok(c) => {}; Result::Err(e) => { pek := d_perr_kind(e) ; pmns := rt::vec_get(name_start, k) ; pmnl := rt::vec_get(name_len, k) ; d_parse_reject(pc, pek, soff, slen, pmns, pmnl, tar) } }
    nstr = pc.nstr
    k += 1
  }
  d_drop_excluded_twins(decls, srcb, backend == 0)   ## #2280
  ## Issue #814 — the PASS-1 tables, sized from what PASS 1 produced (`d_enum_table_words`,
  ## `d_struct_table_words`) instead of reserved per source byte before it ran.
  mut ev := rt::vec_cap(tar, d_enum_table_words(decls, 0))
  mut sv := rt::vec_cap(tar, d_struct_table_words(decls))
  d_collect_enum_table(decls, srcb, ev)
  collect_struct_table(decls, srcb, sv)         ## by-name struct-literal reorder table (TYP-8)
  parser::set_structs_tbl(unchecked bitcast(usize, ptr(sv)))
  mut pbv := rt::vec_cap(tar, rt::vec_len(decls) * 2)
  lower_layout::collect_program_fn(ptr(decls), srcb, "bitcast", pbv)   ## #1718
  parser::set_prog_bitcast(ptr(pbv))
  mut tv := rt::vec_cap(tar, rt::vec_len(decls))
  collect_type_decls(decls, srcb, tar, tv)
  parser::set_type_decls(ptr(tv))
  na.off = 0
  ast::bitcast_identity_reset()   ## the rewound arena invalidates every recorded node (#529)
  ast::neg_zero_reset()   ## and every recorded negation zero (#1154)
  ast::arg_name_reset()   ## and every recorded argument name (#1142)
  decls.len = 0
  nstr = 0
  ## --- PASS 2: re-parse with the enum-name table (the AST/decls the backend emits) ---
  k = 0
  while k < n {
    soff := rt::vec_get(src_off, k)
    slen := rt::vec_get(src_len, k)
    tcap := slen + 16
    tokar.off = 0
    mut rt_toks2 := rt::vec_cap(tokar, tcap)
    zt2 := lexrt::lex_rt(str_at(base + soff, slen), soff, rt_toks2, tokar)
    mut pc2 := PC(toks = ptr(rt_toks2), src = rt::rec_at(base), idx = 0, arena = ptr(na), nstr = nstr, mod_s = rt::vec_get(mod_start, k), mod_l = rt::vec_get(mod_len, k), enums = ptr(ev))
    ## tell the parser where THIS module starts in the shared buffer, so a parser-level located reject
    ## counts its line from the MODULE base, not from the base of a buffer that holds every ambient
    ## stdlib module ahead of it (parser.al `src_line_at` / `P_MOD_BASE`).
    parser::set_module_base(soff)
    pr2 := parser::parse_program(pc2, decls, tar)
    match pr2 { Result::Ok(c) => {}; Result::Err(e) => { pek := d_perr_kind(e) ; pmns := rt::vec_get(name_start, k) ; pmnl := rt::vec_get(name_len, k) ; d_parse_reject(pc2, pek, soff, slen, pmns, pmnl, tar) } }
    nstr = pc2.nstr
    k += 1
  }
  d_drop_excluded_twins(decls, srcb, backend == 0)   ## #2280
  ## `docs/ir-slice-1.md` §1 (slice 1a): sema TYPES the tree the twins are about to emit. The shared
  ## IR's builder reads every expression's value type from sema's side table, which is keyed by node
  ## address, so the types must be recorded over THESE nodes, not over the separate parse
  ## `check_file_emit` checks. That separate check stays the verdict; this run only records, and its
  ## answer is deliberately unused, so no accept/refuse decision moves.
  ## It runs HERE, on the freshly parsed tree and before any desugar or prune, for the same reason the
  ## x86 build runs sema before lowering: sema folds the capability queries (`compiles(…)`,
  ## `resolves(…)`) in place, and it must see the program the user wrote. Run after the prune, it folded
  ## them against the pruned vector and two of them answered a different value than x86 (measured:
  ## `query_qualified_public` 3 on aarch64/riscv64, `query_constructor_binary_positive` 2 on wasm, where
  ## x86 answers 42). A node a later desugar creates carries no record; the builder answers `NotYet`
  ## for it, and the census counts it as a sema gap to close (owner decision D6).
  ## The reason the check used to need its own parse, `lower_layout`'s name caches aliasing between the
  ## checked and the pruned vector, is gone: `layout_cache_use` invalidates both caches when the vector
  ## or its length changes.
  ## The package-module table sema consults (`sema::set_package_modules`) belongs to whichever check
  ## ran last: here, `check_file_emit`'s, whose spans point into ITS source buffer and whose table
  ## header was a local of `d_manifest_set_sema_modules` (gone by now). Reading it crashed this run on
  ## a package root (`test/package/root_single/package.al`, SIGSEGV in `sema_module_in_package`). The
  ## twins' front half does not model a package yet (slice 0b's package roots), so this run sees none.
  pkr := sema::set_package_modules(0, 0)
  ir::sty_forget()   ## the records of the check's own parse
  ir::sty_enable()
  ## IR prerequisite e2 (docs/ir-slice-1.md §8.1): this path keeps the twins' PRIVATE instance lists
  ## until slice 6 and does not run mono's collection, so it CLEARS sema's set. Clearing is not
  ## optional: `SEMA_INSTS` outlives one `check_program` call, and a list left over from an earlier
  ## program would index THIS tree's `decls` with another tree's `gi` — a wrong decl, or a crash.
  sic := sema::set_insts_clear()
  ## The IR-only emission has no private list: it emits mono's instances, each built in the record context
  ## sema's per-instance walk fills, so it collects the set and hands it over. A call the desugars below
  ## create is not in the list: an instance only such a call names is refused at that call.
  if D_A64_IR {
    lower::collect_program(ptr(decls), srcb, ptr(na), na)
    io := lower::mono_insts_opt()
    match io { Some(iv) => { sih := sema::set_insts(iv) }; None => {} }
  }
  ## docs/ir.md §3.8.6 — this run records library bodies too, so the twins' IR builder can select a
  ## library function whose records the walk completes (measured: `char_class` moves from a trap to the
  ## x86_64 value on the three twins; no other run moves).
  ## #1028 — the `ir` verb (backend 3) emits nothing, so its record walk does not stop at a refusal
  ## (`sema::set_walk_all`): a raw module list (`--modules`) has no other check, and its first refusal
  ## used to leave every later declaration without records — measured on `src/`, a refusal at `cli`'s
  ## `app.version` (the manifest's module, absent from a raw list) cost every later module its records.
  ## The emitting backends keep the early return, so what they select from the IR does not move.
  ## #2188: the IR-only emission needs every reachable function's records too; its program was checked first.
  wa0 := sema::set_walk_all(backend == 3 or D_A64_IR)
  checked := d_checked_decls(decls, na)
  sema::set_checked_decls(ptr(checked))
  d_settle_payload_paths(decls, srcb, backend != 3 and not D_A64_IR)
  styped := sema::check_program(ptr(decls), srcb, ptr(na))
  wa1 := sema::set_walk_all(wa0)
  ## Match the ordinary compile paths: lift parsed local lambdas before any lowering-side
  ## normalization or backend emission. This multi-file path previously passed Expr::Lambda
  ## through unchanged, while compile/compile_program/compile_files_mode all lift exactly once.
  d_lift_lambdas(decls, ptr(na), ptr(tar), srcb)
  d_desugar_iter_and_index(decls, ptr(na), srcb)
  ## §5.1 fill omitted trailing parameter-defaults (same filler the x86_64 emit runs) so defaults are
  ## uniform across backends. No-op for a program with no defaults.
  lower::fill_program(ptr(decls), srcb, ptr(na))
  ## #683 — user conversions (`T(v)` through a `@convert fn(U) -> T`) are renamed to the @convert's
  ## own callee here, BEFORE the prune below walks callees by name, so the three twins emit them as
  ## ordinary calls. See `d_desugar_convert`.
  if backend == 0 or backend == 1 or backend == 2 or backend == 3 { d_desugar_convert(decls, ptr(na), srcb) }
  ## IR slice 2a (`docs/ir-slice-2.md`): the `when` guards fold for THIS target before the prune
  ## (Comptime §7.1), so a declaration gated on another architecture is already absent when reachability
  ## and the duplicate-label guard below look at the decls. A per-target table (`std::sysno`, owner
  ## decision D3) then keeps exactly its own row. Each emitter applies the same fold again (idempotent).
  ## The `ir` verb (backend 3) folds for the target it reports for, as the emitters do: without it a
  ## qualified read of a two-row name (`std::sysno::MMAP`) was neither rewritten nor kept by the prune,
  ## and an alternative the target drops was still built and still tied with its partner (#1577).
  if backend == 0 { lower_layout::apply_when_guards(ptr(decls), srcb, wat::wat_target_arch(), lower::ctfold::target_os_name()) }
  if backend == 1 or backend == 2 or backend == 3 { lower_layout::apply_when_guards(ptr(decls), srcb, lower::ctfold::target_arch_name(), lower::ctfold::target_os_name()) }
  ## The three emit-to-stdout verbs use this same front end. Check only their ordinary executable
  ## emission: a package twin is not checked here (#3 residual: its missing entry still reaches the
  ## linker), cross-tests and raw module lists have runner/raw inspection contracts, and backend 3 is IR inspection rather than code emission.
  if D_RAW_PATHS == 0 and D_PKG_ENTRY == 0 and D_TEST_MODE == 0 and D_IR_ALL == 0 and backend != 3 {
    mut entry_backend := "gas"
    if backend == 0 { entry_backend = "wat" }
    entry_mod := d_entry_module_index(decls, srcb, n, root_k, mod_start, mod_len, entry_backend)
    if d_default_entry_missing(decls, srcb, entry_mod, n) {
      d_default_entry_reject(srcb, root_k, n, ptr(src_off), ptr(src_len), ptr(name_start), ptr(name_len), 0, 0, false, tar)
    }
  }
  ## Resolve `mod::fn` / `alias::fn` callees to the target decl's BARE name and prune the injected
  ## `lib/` closure to what the program reaches — without this the module-unaware backends cannot use
  ## any of the decls this front end just supplied. A single-module compile (nothing injected) skips
  ## it: there is no qualified callee to resolve and nothing to prune.
  mut ed := decls
  ## The IR-only emission (`D_A64_IR`, #2188) resolves callees by declaration and keeps every module.
  if n > 1 and D_IR_ALL == 0 and not D_A64_IR {
    ## The entry module the prune keeps reachability from: the last module, or — for a package
    ## (`compile_files_twin`) — the module named `main`, which is the package's entry exactly as the
    ## x86 package build names it (`_start` → `main__main`, falling back to the last module).
    mut entry_k := n - 1
    if D_PKG_ENTRY != 0 {
      mut mk : usize = 0
      while mk < n {
        mnl := rt::vec_get(name_len, mk)
        if mnl == 4 and str_at((strbuf::strbuf_base(bld) + rt::vec_get(name_start, mk)), mnl) == "main" { entry_k = mk }
        mk += 1
      }
    }
    ems := rt::vec_get(mod_start, entry_k)
    eml := rt::vec_get(mod_len, entry_k)
    D_EMS = ems
    D_EML = eml
    ## WAT AGGREGATE-COMPARE GUARD (see its note): retry WITHOUT the ambient closure, reproducing the
    ## exact single-file pipeline whose trap this program had before the closure made the comparison
    ## reachable. Only the wat backend needs it — aarch64/riscv64 compare aggregate contents correctly.
    mut watagg := false
    ## Not on a RAW module list (a package, a cross-target test): `d_ambient_paths` hands a raw list back
    ## unchanged, so the retry would rebuild the very same program and recurse without end (measured:
    ## `alatyr wat` on a package whose entry compares aggregates never returned).
    if backend == 0 and D_RAW_PATHS == 0 { watagg = d_entry_aggcmp(decls, ptr(na), srcb, ems, eml) }
    if watagg {
      D_NOLIB = 1
      rsb := d_compile_file_multi(path, backend)
      D_NOLIB = 0
      return rsb
    }
    ed = d_resolve_and_prune(decls, ptr(na), srcb, ems, eml, ptr(tar))
  }
  ## TOOL-7 — every non-x86 artifact supplies its own entry: raw backend emission has a synthetic
  ## `_start` wrapper, while cross-target test artifacts have their runner. Exclude the package entry in
  ## both modes. This must not depend on D_TEST_MODE: raw backend emission deliberately leaves that flag
  ## false, and the entry exclusion is still required to avoid a duplicate `_start` symbol.
  ## The IR-only emission follows what `main` reaches and never emits it. Its instances index `decls`, so the
  ## list must keep its order.
  if (backend == 0 or backend == 1 or backend == 2 or backend == 3) and not D_A64_IR {
    mut cross_entry := "_start"
    if D_TEST_ENTRY_N != 0 {
      cross_entry = str_at(unchecked bitcast(ptr(u8), D_TEST_ENTRY_P), D_TEST_ENTRY_N)
    }
    ecnt := rt::vec_len(ed)
    mut ekept := 0
    mut ei : usize = 0
    while ei < ecnt {
      eh := rt::vec_get(ed, ei)
      ee := deref(decl_at(Decl, eh))
      if d_emits_entry(srcb, ee, cross_entry) == false {
        rt::rec_set(ed.data, ekept, eh)
        ekept += 1
      }
      ei += 1
    }
    ed.len = ekept
  }
  ## IR slice 1c: the twins' selectors locate each trap they emit (`<file>:<line>:<col>`, docs/ir.md §3.6).
  ir::set_source_map(ptr(pv), ptr(src_off), ptr(src_len))
  ## Re-publish the extent of the buffer about to be emitted, so `lower_ctx::slice_elem_span` — one
  ## algorithm for the three twins now, where `a64_`/`rv_`/`wat_slice_elem_span` each kept a private copy
  ## of both the scan and the length (`A64_SRC_N`, `RV_SRC_N`, `WAT_SRC_N`) — is bounded by THIS buffer.
  ## Each emitter also publishes it at its own entry, exactly where its `*_SRC_N` was set, so the bound
  ## is correct by construction for any caller and not only for this site; this line stays because backend 3
  ## (`ir::report_program`, below) reaches no emitter. x86_64 is untouched: `lower.al` keeps its own
  ## `LOWER_SRC_N` and its own copy of the scan (:6273, with a variadic case the shared one lacks).
  ast::set_src_extent(strbuf::buf_len(bld))
  ## The name index the x86_64 emission resolves names through: the `ir` report runs the same builder over
  ## the same declarations, and without it every lookup scanned the whole program.
  if backend == 3 { lower::build_decl_name_hash(ptr(ed), srcb, tar) }
  mut out := strbuf::strbuf(tar, 67108864)
  if D_A64_IR {
    ## The entry module, chosen as for the prune above: the last, or a package's `main`.
    mut ir_k := n - 1
    if D_PKG_ENTRY != 0 {
      mut ik : usize = 0
      while ik < n {
        if rt::vec_get(name_len, ik) == 4 and str_at((strbuf::strbuf_base(bld) + rt::vec_get(name_start, ik)), 4) == "main" { ir_k = ik }
        ik += 1
      }
    }
    aarch64::irprog::emit_a64_ir_program(ptr(ed), out, srcb, strbuf::buf_len(bld), na, rt::vec_get(mod_start, ir_k), rt::vec_get(mod_len, ir_k), D_A64_MACHO)
    return out
  }
  if backend == 0 { wat::emit_wat_program(ptr(ed), out, srcb, strbuf::buf_len(bld), na) }
  if backend == 1 {
    mut cross_test_mode := D_TEST_MODE
    aarch64::set_cross_test_mode(cross_test_mode)
    mut cross_filter_p := D_TEST_FILTER_P
    mut cross_filter_n := D_TEST_FILTER_N
    aarch64::set_cross_test_filter(cross_filter_p, cross_filter_n)
    aarch64::emit_a64_program(ptr(ed), out, srcb, strbuf::buf_len(bld), na)
  }
  if backend == 2 {
    mut rv_test_mode := D_TEST_MODE
    riscv64::set_cross_test_mode(rv_test_mode)
    mut rv_filter_p := D_TEST_FILTER_P
    mut rv_filter_n := D_TEST_FILTER_N
    riscv64::set_cross_test_filter(rv_filter_p, rv_filter_n)
    riscv64::emit_rv_program(ptr(ed), out, srcb, strbuf::buf_len(bld), na)
  }
  ## `docs/ir.md` slice 0a: the shared IR's builder over the same front half the twins run. It emits no
  ## code — it reports, per function, what the builder answered (`ir::report_program`).
  if backend == 3 {
    kir := ir::report_program(ptr(ed), out, srcb, ptr(pv), ptr(src_off), ptr(src_len), tar)
    lower::drop_decl_name_index()
  }
  out
}

## TYPE-CHECK the program an EMIT-to-stdout surface (`alatyr wat|aarch64|riscv64 <file>`) is about to
## emit, returning the `check_files` status: 0 well-typed, 1 rejected by sema, 9 a module fails to parse.
## The located `alatyr: check: …` diagnostic is printed by `check_files` itself, to stderr.
##
## WHY THIS EXISTS. Those three surfaces used to emit whatever the PARSER accepted and then `return 0`
## unconditionally. The parser's own reject did fire, but NO type-checker ran anywhere on the path, so a
## program the `-o` build path refuses (exit 1, `alatyr: check: type mismatch at line 2 in …`) got 34 / 44
## / 54 lines of WAT / AArch64 / RISC-V GAS on stdout and exit 0 instead — machine code for a program the
## compiler knows is wrong. That inverts I11 correct-or-trap, and is worse than a missing feature because
## the emitted output looks legitimate. It also silently distorted every gate that reads these surfaces:
## three of the four columns of EVERY `reject_*` fixture recorded "accepted".
##
## WHY A SEPARATE FRONT-END RUN rather than `sema::check_program` over the tree `d_compile_file_multi`
## has already parsed — measured, because the shared-tree form CRASHES the backends. `lower_layout`
## memoizes name→decl INDEX lookups in its `_sdc_*` / `_edc_*` 512-bucket caches, keyed on (name span,
## `src` base, naming module) and NOT on the identity of the `decls` vector. On this path
## `d_resolve_and_prune` replaces `decls` with a pruned `ed`: same `src` base, DIFFERENT indices — so every
## entry sema left in those caches became a stale HIT for the backend. Measured on the 630 `run` fixtures:
## 74 died with a null deref in `lower_layout::enum_max_arity` (via `aarch64::a64_val_words`), every one an
## enum program, and 2 more became false rejects. Giving the check its OWN arenas gives it its own `src`
## base, so its cache entries can never alias the emit run's. The x86 build path never saw this because
## nothing prunes `decls` after its sema call.
##
## Composed from the two pieces that already exist, so neither a third import resolver nor a second
## checker is written here: `d_ambient_paths` — literally the resolver the emit path itself uses, so the
## check sees EXACTLY the module closure that is about to be emitted — and `check_files`, the `check`
## subcommand's own entry. The emit surfaces therefore accept precisely what `alatyr check` accepts, which
## is the property the corpus already gates through `check_accept` / `check_reject`. Never on the
## self-build path → the TOOL-1 fixpoint is unaffected.
pub check_file_emit := fn(path : str, in out a : Arena) -> usize {
  mut cs := rt::Arena(base = 0, off = 0, cap = 0)
  rt::arena_init(cs, 134217728)
  paths := d_ambient_paths(cs, path)
  return check_files(paths, cs, "")
}

## `alatyr ir <file>` (`docs/ir.md` slice 0a): run the twins' front half over ONE program and its
## ambient `lib/` closure, then hand every function that survives the prune to the shared IR's builder
## and print its report (`ir::report_program`). Backend 3 is "the IR": it takes the twins' front-end
## path (the prune and entry rules riscv64 takes) and emits nothing.
pub compile_file_ir := fn(path : str, in out a : Arena) -> strbuf::StrBuf {
  return d_compile_file_multi(path, 3)
}
## `alatyr ir --modules <file>...`: the same report over a raw module list (the census's `lib/` and `src/`
## rows), with no ambient closure and no reachability prune — every function of every listed module
## reaches the builder. `paths` is newline-joined, like the cross-test package path.
mut D_IR_ALL : usize = 0
## `docs/ir.md` slice 0b — a twin emit verb over a PACKAGE (`cli::twin_package_emit`): the resolved
## module list (dependencies, the package's own modules, the ambient library closure) goes through the
## same multi-module front end the single-file verbs use, raw (no second import resolution), with the
## package's `main` module as the prune's entry.
mut D_PKG_ENTRY : usize = 0
pub compile_files_twin := fn(paths : str, in out a : Arena, backend : usize) -> strbuf::StrBuf {
  D_RAW_PATHS = 1
  D_PKG_ENTRY = 1
  mut out := d_compile_file_multi(paths, backend)
  D_RAW_PATHS = 0
  D_PKG_ENTRY = 0
  out
}
## #2188 — `alatyr aarch64-ir`: the AArch64 program from the shared IR alone (`src/aarch64/irprog.al`), over
## a file and its ambient closure (`pkg` false) or a package's resolved module list. The caller reads
## `a64_ir_refused` before it writes the output. `macho`: Mach-O text, for `Machine.Macos` (#2206).
mut D_A64_IR : bool = false
mut D_A64_MACHO : bool = false
pub compile_aarch64_ir := fn(paths : str, in out a : Arena, pkg : bool, macho : bool) -> strbuf::StrBuf {
  D_A64_MACHO = macho
  D_A64_IR = true
  if pkg {
    D_RAW_PATHS = 1
    D_PKG_ENTRY = 1
  }
  mut out := d_compile_file_multi(paths, 1)
  D_RAW_PATHS = 0
  D_PKG_ENTRY = 0
  D_A64_IR = false
  out
}
pub a64_ir_refused := fn() -> usize { aarch64::irprog::ap64_refused() }
pub compile_files_ir_raw := fn(paths : str, in out a : Arena) -> strbuf::StrBuf {
  D_RAW_PATHS = 1
  D_IR_ALL = 1
  mut out := d_compile_file_multi(paths, 3)
  D_RAW_PATHS = 0
  D_IR_ALL = 0
  out
}

## backend breadth (WASM→WAT): compile a `.al` program to a WAT module. Runs the shared
## non-x86 multi-file front end (`d_compile_file_multi`) so the module-qualified stdlib the program
## imports is present in `decls`, then `wat::emit_wat_program`.
pub compile_file_wat := fn(path : str, in out a : Arena) -> strbuf::StrBuf {
  return d_compile_file_multi(path, 0)
}

## (`alatyr fmt`) — the byte length of the file at `path`, probed BEFORE anything is
## reserved. Every arena and every buffer on the fmt path is a function of the input (see
## `compile_file_fmt`), and `read_file_into` only reports its length AFTER it has already written the
## bytes into a buffer that had to be sized first — so the size has to come from the file itself.
## `lseek(fd, 0, SEEK_END)` is the whole probe: open, seek to the end, close.
##
## Returns 0 when the path cannot be opened or is not seekable. That is deliberate and NOT a silent
## failure: the caller reaches `read_file_into`'s own `open` a moment later, which owns the
## "selfhost: cannot open source file" diagnostic — duplicating it here would print it twice, and
## reporting it here instead would move a user-facing message into a size probe. A 0 falls back to
## the caps below, which are the pre-existing constants, so an unseekable-but-readable input is no
## worse off than before this change.
fmt_lseek := @abi(syscall) fn(num : usize, fd : usize, off : usize, whence : usize) -> isize
fmt_file_size := fn(in out scratch : rt::Arena, path : str) -> usize {
  ## a NUL-terminated copy of `path` for `open` (the `path` str is a span into a larger buffer) —
  ## the same idiom `read_file_into` uses, for the same reason.
  mut pbuf := strbuf::strbuf(scratch, path.len + 16)
  mut k : usize = 0
  while k < path.len {
    kk := strbuf::push_byte(pbuf, bytes(path)[k])
    k += 1
  }
  kn := strbuf::push_byte(pbuf, 0)
  pa := unchecked bitcast(usize, strbuf::strbuf_base(pbuf))
  fd := rt::sys_open(2, pa, 0, 0)   ## open(path, O_RDONLY, 0)
  if fd < 0 { return 0 }
  ufd := unchecked bitcast(usize, fd)
  e := fmt_lseek(8, ufd, 0, 2)      ## lseek(fd, 0, SEEK_END)
  cc := rt::sys_close(3, ufd)
  if e < 0 { return 0 }
  return unchecked bitcast(usize, e)
}

## The larger of two sizes — the fmt path's caps are `max(<the old constant>, <the input-derived
## bound>)`, so an input small enough that the derived bound falls below what already worked keeps
## the historical headroom instead of being tightened by this change.
fmt_cap_max := fn(x : usize, y : usize) -> usize {
  if x > y { return x }
  return y
}

## `alatyr fmt`: parse a single `.al` file and re-emit CANONICAL source (fmt::emit_fmt_
## program). A single parse pass suffices (fmt fail-louds on the enum/aggregate forms the two-pass
## enum table exists for). Additive: never invoked by the self-build, so fixpoint-neutral.
pub compile_file_fmt := fn(path : str, in out a : Arena) -> strbuf::StrBuf {
  ## EVERY cap below is a function of the INPUT SIZE, measured — not a constant that happens to fit
  ## the tree today. `alatyr fmt src/lower.al` (1 665 400 bytes) used to die with `rt: arena overflow
  ## (bump past cap)` because `tar` was a fixed 64 MiB while its consumers scale LINEARLY with the
  ## source: `decls` reserves 8 bytes per input byte, `ev` 16 — 24x the input before
  ## the source buffer and the output buffer are counted at all. So the module most in need of
  ## formatting was the one module `fmt` could not format, and every future module would cross the
  ## same constant.
  ##
  ## `tar`'s vectors are kept at their OWN provable bounds, not at an estimate:
  ##   `decls`    1 slot per input byte  (`dcap = nsz + 16`; a declaration costs >= 1 source byte)
  ##   `ev`       2 slots per `dcap`     (one (start,len) pair per enum decl, + the prelude seeds)
  ##   `rt_toks`  1 slot per input byte  (`tcap = nsz + 16`; a token costs >= 1 source byte)
  ## They are kept AT those bounds on purpose. `rt::vec_push` does not check `cap` (rt.al: "no
  ## growth - reserve cap"), so a cap below the provable bound is not a fail-loud - measured, a
  ## vector of 8 slots on a 20 KB input overran into the output buffer and died on a `ud2`
  ## bounds trap (SIGILL, exit 132) with NO diagnostic. Tightening them needs a bounds check in
  ## `vec_push` first.
  ##
  ## MEASURED, three ways, because the per-byte cost is a function of the input's SHAPE and the
  ## compiler's own sources are not the worst of them:
  ##  (1) an instrumented build dumped `tar.off`/`na.off`/`tokar.off`/`out.len` for all 1 483 `.al`
  ##      files under `src/` + `lib/` + `test/`. Worst per-byte ratios there: tar 33x, na 6.4x,
  ##      tokar 11.2x on the largest file (27x on a tiny one), out 1.2275x.
  ##  (2) `na` is NOT bounded by source length - comptime expansion is not
  ##      (`test/sort_conformance.al`: 1 839 bytes in, 1 331 KB of AST arena). Bisecting a
  ##      statement-dense generated input to the exact `AST: out of memory` boundary put the real
  ##      worst case at 23.1 AST bytes per source byte; 48x is reserved.
  ##  (3) the compiler's own files are DECLARATION-SPARSE, and `parse_program` bumps a `Decl` record
  ##      out of `tar` per declaration. Pass 1's contiguous Decl tail is reclaimed after its enum
  ##      facts have been copied into the earlier `ev` reservation, before pass 2 allocates its own
  ##      records. Bisecting two declaration-dense shapes to the
  ##      `rt: arena overflow` boundary: `f<N> := fn() {}` (17.7 B/decl) needs 87 bytes of `tar` per
  ##      input byte and `a<N>:=1` (9.8 B/decl) needs 101 - i.e. ~9x for the `Decl` records on top of
  ##      the 32x of vectors, where the compiler's own sources need 1x. A 33x coefficient formatted
  ##      `src/lower.al` fine and still died on a 1.3 MB file of 72 841 declarations; 64x is
  ##      reserved, which is ~3x the densest shape measured.
  ## Reserving is not spending: `mmap` is lazy and nothing here is MAP_POPULATE. `fmt src/lower.al`
  ## (1 665 400 B) reserves 425 MB of address space and touches 22 MB of it (VmPeak vs VmHWM,
  ## cross-checked against getrusage's maxRSS).
  ## Every cap is `max(<the old constant>, <the derived bound>)`, so no input that worked before
  ## this change gets a smaller reservation than it had - measured, `fmt src/sema.al` costs the
  ## same 7 868 kB and 0.12 s before and after.
  mut szar := rt::Arena(base = 0, off = 0, cap = 0)
  rt::arena_init(szar, 65536)
  nsz := fmt_file_size(szar, path)
  ## the OUTPUT buffer and the SOURCE buffer, sized first because `tar` has to hold both.
  ## `bld` = the source + the module name appended after it + `sb_byte`'s 8-byte word-store slack.
  ocap := fmt_cap_max(16777216, nsz * 4 + 65536)
  bcap := fmt_cap_max(16777216, nsz + path.len + 64)
  mut tar := rt::Arena(base = 0, off = 0, cap = 0)
  ## decls(8x) + ev(16x) + the parser's `Decl` records(32x reserved, ~9x measured on
  ## the densest shape) + `bld` + `out`, + 4 MiB slack. `bcap`/`ocap` are the caps ACTUALLY passed to
  ## the two constructors below, not the derived bounds: they carry the old 16 MiB floor, and `tar`
  ## has to hold what is RESERVED, not what is needed.
  rt::arena_init(tar, fmt_cap_max(67108864, nsz * 64 + ocap + bcap + 4259840))
  mut na := rt::Arena(base = 0, off = 0, cap = 0)
  rt::arena_init(na, fmt_cap_max(67108864, nsz * 48 + 67108864))
  mut tokar := rt::Arena(base = 0, off = 0, cap = 0)
  rt::arena_init(tokar, fmt_cap_max(67108864, nsz * 32 + 1048576))
  mut bld := strbuf::strbuf(tar, bcap)
  nread := read_file_into(bld, tar, path)
  ## The module NAME for a parse diagnostic (`d_parse_diag` renders `in <module>` from a span into
  ## this same buffer, so the name has to live in it). Appended AFTER the source, deliberately: the
  ## source keeps offset 0, so `parser::set_module_base(0)`, `str_at(base, nread)`,
  ## `fmt::emit_fmt_program(.., nread)` and `fmt::fmt_find_ident(base, nread, ..)` all still
  ## address it from 0. The StrBuf never grows (rt.al: `cap` is reserved once), so `base` — captured
  ## on the next line — stays this address; the name costs a few bytes of a 16 MiB reservation. The
  ## PC's own `mod_s`/`mod_l` stay 0/0 on purpose: they are stamped onto every `Decl`, and fmt's
  ## OUTPUT must not change.
  ##
  ## A line break goes between the two: the scans that recover source text run to the end of a line, and
  ## in a file without a final newline they would read the name as part of its last declaration.
  strbuf::push_byte(bld, 10)
  fmns := strbuf::buf_len(bld)
  fscap := d_path_seps(path)
  mut fseps := rt::vec_cap(tar, fscap)
  push_module_name(bld, path, fseps)
  fmnl := strbuf::buf_len(bld) - fmns
  base := unchecked bitcast(usize, strbuf::strbuf_base(bld))
  srcb : ptr(u8) = rt::rec_at(base)
  ## Publish this buffer's extent for the shared `ast` source recovery (`ast::set_src_extent`).
  ast::set_src_extent(strbuf::buf_len(bld))
  d_manifest_scan(str_at(base, nread), 0)
  parser::set_manifest_value(MANIFEST_HAS, MANIFEST_VALUE_S)
  lower_layout::clear_spelling_modules()  ## #1734: one module, the published one names every type
  tcap := nread + 16
  mut rt_toks := rt::vec_cap(tokar, tcap)
  zt := lexrt::lex_rt(str_at(base, nread), 0, rt_toks, tokar)
  dcap := nread + 16
  mut decls := rt::vec_cap(tar, dcap)
  ## PASS 1 (null enum table) — discover enum-type names so PASS 2 can tell a real generic-enum ctor
  ## `E(T).V(..)` from a plain call-then-member `f(args).member`. Without the table `is_generic_enum_
  ## ctor` always assumes the ctor shape and DROPS the call args (fmt then re-emits `E(T).V` losing
  ## `f(args)`). A non-null table makes the parser defer to `is_enum_name` (parser.al is_generic_enum_
  ## ctor / enums_known). Same two-pass shape as compile_file_wat, but WITHOUT the struct-literal
  ## reorder table — fmt must preserve field order as written, so structs_tbl stays null.
  mut ev := rt::vec_cap(tar, dcap * 2)
  pass1_decl_mark := tar.off
  parser::set_keep_patterns(true)   ## #2051: fmt reprints `Some(1)` as written, not its rewrite
  mut pc1 := PC(toks = ptr(rt_toks), src = rt::rec_at(base), idx = 0, arena = ptr(na), nstr = 0, mod_s = 0, mod_l = 0, enums = unchecked bitcast(ptr(rt::Vec), 0))
  ## tell the parser where THIS module starts in the shared buffer, so a parser-level located reject
  ## counts its line from the MODULE base, not from the base of a buffer that holds every ambient
  ## stdlib module ahead of it (parser.al `src_line_at` / `P_MOD_BASE`).
  parser::set_module_base(0)
  pr1 := parser::parse_program(pc1, decls, tar)
  match pr1 { Result::Ok(c) => {}; Result::Err(e) => { pek := d_perr_kind(e) ; d_parse_reject(pc1, pek, 0, nread, fmns, fmnl, tar) } }
  mut di : usize = 0
  while di < rt::vec_len(decls) {
    d := deref(decl_at(Decl, rt::vec_get(decls, di)))
    if d.kind == 3 { rt::vec_push(ev, d.name_start); rt::vec_push(ev, d.name_len) }
    di += 1
  }
  ## The PRELUDE tryable enums `Result` / `Option` are enum names too, and NO source file declares
  ## them — so a table built from this file's own decls left `is_enum_name("Result")` false and the
  ## generic-enum-ctor rewrite never fired. `Result(usize, ser::SerError).Ok(0)` then parsed as an
  ## ordinary call, and an ordinary call ARGUMENT does not consume a qualified VALUE path's `::seg`
  ## tail — so the argument loop ran past the closing `)` and swallowed EVERY FOLLOWING DECLARATION
  ## into the argument list (`serialize_roundtrip` came back as one giant `Result(usize, ser,
  ## SerError.Ok(0), main, fn() -> u64 { … })`, which no longer built). Seed the table with the two
  ## names, taken from the first whole-identifier occurrence in this file's own text — the table
  ## matches by TEXT through a span into `src`, so an entry has to point at real source bytes.
  mut prs : usize = 0
  if fmt::fmt_find_ident(srcb, nread, "Result", 6, ptr(prs)) != 0 { rt::vec_push(ev, prs); rt::vec_push(ev, 6) }
  mut pos : usize = 0
  if fmt::fmt_find_ident(srcb, nread, "Option", 6, ptr(pos)) != 0 { rt::vec_push(ev, pos); rt::vec_push(ev, 6) }
  collect_enum_aliases(decls, srcb, ev)
  ## `decls.data`, `ev`, the source buffer, and their contents all precede this mark. PASS 1 appends
  ## only Decl records to `tar`; after enum names and aliases have been copied into `ev`, those records
  ## are dead. Rewind exactly that contiguous tail before PASS 2, preserving every earlier allocation.
  tar.off = pass1_decl_mark
  ## reset for PASS 2 (the AST arena, decls, and the token buffer)
  na.off = 0
  ast::bitcast_identity_reset()   ## the rewound arena invalidates every recorded node (#529)
  ast::neg_zero_reset()   ## and every recorded negation zero (#1154)
  ast::arg_name_reset()   ## and every recorded argument name (#1142)
  decls.len = 0
  tokar.off = 0
  mut rt_toks2 := rt::vec_cap(tokar, tcap)
  zt2 := lexrt::lex_rt(str_at(base, nread), 0, rt_toks2, tokar)
  mut pc := PC(toks = ptr(rt_toks2), src = rt::rec_at(base), idx = 0, arena = ptr(na), nstr = 0, mod_s = 0, mod_l = 0, enums = ptr(ev))
  ## tell the parser where THIS module starts in the shared buffer, so a parser-level located reject
  ## counts its line from the MODULE base, not from the base of a buffer that holds every ambient
  ## stdlib module ahead of it (parser.al `src_line_at` / `P_MOD_BASE`).
  parser::set_module_base(0)
  pr := parser::parse_program(pc, decls, tar)
  match pr { Result::Ok(c) => {}; Result::Err(e) => { pek := d_perr_kind(e) ; d_parse_reject(pc, pek, 0, nread, fmns, fmnl, tar) } }
  mut out := strbuf::strbuf(tar, ocap)
  fmt::emit_fmt_program(ptr(decls), srcb, out, na, nread)
  parser::set_keep_patterns(false)
  out
}

## (backend breadth), item 2: compile a `.al` program to an AArch64 GAS program. Runs the
## shared non-x86 multi-file front end (`d_compile_file_multi`) — so a module-qualified stdlib callee
## (`std::math::sqrt`, `alloc::vec::push`, …) reaches the backend in `decls` instead of hitting its
## "undefined/builtin callee" trap — then `aarch64::emit_a64_program`. The emitted `.s` is assembled +
## linked by the cross binutils (`aarch64-unknown-linux-gnu-{as,ld}`) and run under `qemu-aarch64`; the
## exit code is what `main` computes — cross-validated against the x86_64 and WASM backends.
pub compile_file_aarch64 := fn(path : str, in out a : Arena) -> strbuf::StrBuf {
  return d_compile_file_multi(path, 1)
}

## (backend breadth), item 3: compile a `.al` program to a RISC-V64 GAS program. Same
## shared multi-file front end as `compile_file_aarch64`, then `riscv64::emit_rv_program`. Assembled +
## linked by `riscv64-unknown-linux-gnu-{as,ld}` and run under `qemu-riscv64`.
pub compile_file_riscv64 := fn(path : str, in out a : Arena) -> strbuf::StrBuf {
  return d_compile_file_multi(path, 2)
}

## Human description of a `ParseErr.Expected(k)` token kind for the parse diagnostic — the numeric
## lexer kind (lexrt's table) → a readable cue rendered as "(expected <desc>)". Only the kinds the
## parser actually emits (`Expected(1)` a name, `Expected(5)` `:=`) plus the common punctuation are
## mapped; an unlisted kind returns "" so the caller renders only the quoted offending token. `k <= 0`
## (EOF / no expectation) also returns "".
parse_expected_desc := fn(k : i64) -> str {
  if k == 1 { return "a name" }
  if k == 5 { return "`:=`" }
  if k == 6 { return "`->`" }
  if k == 8 { return "`:`" }
  if k == 10 { return "`(`" }
  if k == 11 { return "`)`" }
  if k == 12 { return "`{`" }
  if k == 13 { return "`}`" }
  if k == 21 { return "`=`" }
  return ""
}

## THE ONE located parse diagnostic (§1 item 6 / §5) — the renderer every `parse_program` `Err` in
## this module goes through.
##
## `parser::parse_program` returns `Result(usize, ParseErr)` and `ParseErr` is `enum { Expected(u8),
## Eof }`: it carries the EXPECTED token kind and NOTHING ELSE — no span, no line, no module. The
## position is not in the error VALUE at all. It is in the `PC` the failed parse left behind
## (`parser::cur(pc)` still points at the offending token) plus the module base the caller handed to
## `parser::set_module_base`. That is the whole reason only `check_files` was ever located: it is the
## one caller that read `cur(pc)` back afterwards. Every OTHER call site collapsed the `Err` into
## `panic("selfhost: parse error")` — 21 bytes, no position — which measured as unlocated on the `-o`
## build, `run`, `test`, `fmt` and bare-GAS-emit paths. (`wat`/`aarch64`/`riscv64` looked located only
## because `check_file_emit` runs `check_files` as a pre-pass in front of them.) Two lanes routed
## around this channel and used `parser::reject_at` instead; with one renderer behind every site the
## `Result` channel is worth trusting again, and the tenth site cannot drift from the other nine.
##
## `span`/`tlen` are the offending token's GLOBAL offset+length in the shared source buffer at `base`;
## `modbase` is the failing module's START in that buffer, so the line is counted from THERE and is
## FILE-relative rather than counted across every ambient stdlib module ahead of it; `mns`/`mnl` are
## the module NAME's span in the same buffer (`mnl == 0` — a single-source bridge entry with no name —
## renders the line without the ` in <module>` tail). Own StrBuf + scalar params, the shape
## `d_sema_reject` proved here: a helper taking the StrBuf `in out` PLUS the four file-table Vec
## pointers miscompiled at runtime on this tree, which is why `check_files` carried an inline copy.
## Writes to fd 2 and RETURNS — the caller decides whether to abort (`d_parse_reject`) or to carry a
## status code back (`check_files` / `check` return 9). Never fires on the self-build path (the tree
## parses), so the TOOL-1 fixpoint is unaffected.
d_parse_diag := fn(base : usize, span : usize, tlen : usize, ekind : i64, modbase : usize, mns : usize, mnl : usize, in out a : rt::Arena) -> usize {
  ## 1 KiB, not the 256 the inline copy used: the message quotes an arbitrarily long identifier AND a
  ## mangled module name, and `rt::sb_byte` panics on overflow — which would replace the diagnostic
  ## with "rt: StrBuf overflow". A KiB of a multi-megabyte arena buys the margin.
  ## issue #426 — the message is STREAMED to fd 2 piece by piece instead of being assembled in a
  ## fixed `StrBuf`. Its length is not bounded by the compiler (the ` in <module>` tail is the
  ## user's file name; a parse diagnostic quotes the offending lexeme), so any capacity is a wall,
  ## and `rt::sb_byte`'s overflow `panic` REPLACED the diagnostic with `rt: StrBuf overflow` — the
  ## located error the user needed, lost to a crash of the compiler. Same bytes, same order, no cap.
  pw0 := rt::fd_str(2, "alatyr: parse: unexpected token")
  ## quote the OFFENDING lexeme (its source text) so the diagnostic names WHAT was unexpected, not
  ## just where. EOF (no lexeme) skips the quote.
  if tlen > 0 {
    pwq0 := rt::fd_str(2, " `")
    pwqt := rt::fd_str(2, str_at(base + span, tlen))
    pwq1 := rt::fd_str(2, "`")
  }
  ## render the EXPECTED kind from the `ParseErr` payload ("(expected a name)" / "(expected `:=`)")
  ## when the parser named one. An unmapped/absent kind renders nothing.
  ped := parse_expected_desc(ekind)
  if ped.len > 0 {
    pwe0 := rt::fd_str(2, " (expected ")
    pwe1 := rt::fd_str(2, ped)
    pwe2 := rt::fd_str(2, ")")
  }
  ## LOCATE when there is anything to locate from: a nonzero offset, or a named module (a named
  ## module at offset 0 is line 1 of that module, which is a fact worth printing).
  mut loc := span > 0
  if mnl > 0 { loc = true }
  if loc {
    pw1 := rt::fd_str(2, " at line ")
    ## Issue #523 — a span that is not a source position (`ast::span_is_synthetic`: a parse-time desugar
    ## rebases an AST-arena address into a `src`-relative handle) has NO line, and the walk below would
    ## count newlines from the file base all the way to that handle, reading past the last source byte
    ## for the whole distance. Report line 0 — the "unknown line" value `codegen_reject` already uses
    ## for a span outside the published file table — instead of counting one. `sema` no longer encodes
    ## such a span at all (`sema::diag_span`); this is the second line of defence for any future located
    ## diagnostic that reaches this renderer directly.
    mut pline := 1
    if ast::span_is_synthetic(span) { pline = 0 } else {
      psrcv := str_at(base, span)
      mut pci := modbase
      while pci < span { if bytes(psrcv)[pci] == 10 { pline = pline + 1 } ; pci = pci + 1 }
    }
    pw2 := rt::fd_int(2, i64(pline), a)
    if mnl > 0 {
      pwin := rt::fd_str(2, " in ")
      pwm := rt::fd_str(2, str_at(base + mns, mnl))
    }
  }
  pw3 := rt::fd_str(2, "\n")
  return 0
}

## Decode a `ParseErr` into the numeric EXPECTED token kind `d_parse_diag` renders (`Eof` names no
## expectation → 0). Exists so the thirteen `Result::Err(e)` arms do not each carry their own `match`:
## the payload is what makes the message say "(expected `:=`)" instead of only naming the token.
d_perr_kind := fn(e : parser::ParseErr) -> i64 {
  mut k : i64 = 0
  match e {
    parser::ParseErr::Expected(x) => { k = i64(x) }
    parser::ParseErr::Eof => { k = 0 }
  }
  return k
}

## Read the offending token out of the `PC` a FAILED parse left behind and render the diagnostic.
## `pc.idx` is still ON the token `parse_decl` refused, so `parser::cur(pc)` is its span. A trailing
## EOF sentinel (kind 0) carries no usable offset, so fall back to the LAST byte of the failing
## module — which maps into that module at its final line — exactly as `check_files` does.
d_parse_diag_pc := fn(pc : PC, ekind : i64, modbase : usize, modlen : usize, mns : usize, mnl : usize, in out a : rt::Arena) -> usize {
  ft := parser::cur(pc)
  mut span := 0
  mut tlen := 0
  if ft.kind != 0 {
    span = ft.start
    tlen = ft.len
  } else if modlen > 0 {
    span = modbase + modlen - 1
  }
  ## unchecked-ok: the source address crosses to the raw stderr writer as an integer word.
  return d_parse_diag(unchecked bitcast(usize, pc.src), span, tlen, ekind, modbase, mns, mnl, a)
}

## The ABORTING form, for the ten `parse_program` call sites that have NO error-return channel —
## `compile`, `compile_pair` (x2), `compile_program`, `compile_files_mode` (x2), `d_compile_file_multi`
## (x2) and `compile_file_fmt` (x2), i.e. every build / `-o` / `run` / `test` / `fmt` / emit path.
## Prints the located diagnostic, then aborts fail-loud: an unparsable program is an I11 trap BEFORE
## any GAS reaches stdout, never a silent partial build. `panic("")` after the flush is the shape
## `d_limit_reject` / `d_sema_reject` already use on the build path (measured rc 1, nothing on stdout).
d_parse_reject := fn(pc : PC, ekind : i64, modbase : usize, modlen : usize, mns : usize, mnl : usize, in out a : rt::Arena) {
  zpd := d_parse_diag_pc(pc, ekind, modbase, modlen, mns, mnl, a)
  panic("")
}

## Run the FRONT END over a newline-joined FILE LIST (the `check` subcommand): lex + parse every
## module into ONE combined `Decl` Vec (exactly as `compile_files`, so the proven multi-module
## parse path is reused), then run `sema::check_program` over the whole tree. Returns a status
## code: 0 the program is well-typed, 1 sema rejects it (an unbound name OR a type mismatch),
## 9 a module fails to parse. NO GAS is emitted — this is the type-check-only acceptance entry.
pub check_files := fn(paths : str, in out a : Arena, ceiling : str) -> usize {
  mut tar := rt::Arena(base = 0, off = 0, cap = 0)
  rt::arena_init(tar, 536870912)
  mut na := rt::Arena(base = 0, off = 0, cap = 0)
  rt::arena_init(na, 536870912)
  mut tokar := rt::Arena(base = 0, off = 0, cap = 0)
  rt::arena_init(tokar, 536870912)
  pbase := paths.ptr
  mut pv := rt::vec_cap(tar, 256)
  ## Keep the anonymous root first so the existing final-module entry convention is unchanged.
  mut manifest := d_manifest_path(tar)
  mut direct_root_manifest := false
  ## Keep check's front-end state isolated from an earlier build/check pass in this process.
  MANIFEST_HAS = false
  if manifest.len != 0 { mh := rt::svec_str_push(pv, tar, manifest) }
  mut si : usize = 0
  mut seg : usize = 0
  while si <= paths.len {
    mut isnl := true
    if si < paths.len { isnl = bytes(paths)[si] == 10 }
    if isnl {
      if si > seg {
        pp := str_at(pbase + seg, si - seg)
        if manifest.len == 0 or not d_is_root_path(pp) { ph := rt::svec_str_push(pv, tar, pp) }
      }
      seg = si + 1
    }
    si += 1
  }
  if d_manifest_has_base_process(pv) == false {
    root_process := d_manifest_root_process(tar, manifest)
    if root_process.len != 0 and d_manifest_has_base_process(pv) == false { rp := rt::svec_str_push(pv, tar, root_process) }
  }
  n := rt::vec_len(pv)
  ## Raw emit surfaces pass a direct `package.al` through this checker without the package-only CLI
  ## context. Treat that root file as its own manifest candidate; d_manifest_scan still decides
  ## whether it really starts with a valid Package binding, so an unrelated file merely named
  ## `package.al` remains ordinary source and is fenced by sema.
  if manifest.len == 0 {
    mut rk : usize = 0
    while rk < n and manifest.len == 0 {
      root_candidate := rt::svec_str_get(pv, rk)
      if d_is_root_path(root_candidate) { manifest = root_candidate; direct_root_manifest = true }
      rk += 1
    }
  }
  mut bld := strbuf::strbuf(tar, 16777216)
  mut name_start := rt::vec_cap(tar, n)
  mut name_len := rt::vec_cap(tar, n)
  mut mod_start := rt::vec_cap(tar, n)
  mut mod_len := rt::vec_cap(tar, n)
  scap := d_sep_cap(pv)
  mut seps := rt::vec_cap(tar, scap)   ## #1808: the module tree
  mut src_off := rt::vec_cap(tar, n)
  mut src_len := rt::vec_cap(tar, n)
  mut root_k := n
  mut k : usize = 0
  while k < n {
    p := rt::svec_str_get(pv, k)
    rt::vec_push(name_start, strbuf::buf_len(bld))
    before := strbuf::buf_len(bld)
    push_module_name(bld, p, seps)   ## stem, OR a `/lib/` path's mangled name (std__io); #1808 records its tree
    nl := strbuf::buf_len(bld) - before
    rt::vec_push(name_len, nl)
    ## `name_*` stays the file's DIAGNOSTIC name (`… at line N in <module>`) for every file. `mod_*`
    ## is the module IDENTITY the parser stamps on each Decl. The two differ for exactly one file — the
    ## manifest-less ROOT (Tooling §4), which is excluded from module-path scanning so that it is not
    ## also a module named by its own stem (#516). `package.al` keeps its `package` stem, the anonymous
    ## root spelling every manifest helper already joins on.
    if d_is_root_path(p) or d_is_bare_root_path(p) { root_k = k }
    if d_is_bare_root_path(p) and d_is_root_path(p) == false {
      ## The root file's module identity is its own PATH, appended here as a second span. A source
      ## module path is an identifier run joined by `::`, and a path is not — it carries `/` and the
      ## `.al` suffix — so NO spelled module head can name this module at any resolver in the tree.
      ## That is Tooling §4's "excluded from module-path scanning … not also a module by its own
      ## stem" enforced once, in the identity itself, instead of at every head-matching site. An
      ## EMPTY identity would not do: a zero-length span compares equal to every other zero-length
      ## span, and the tree already uses `0/0` to mean "no module context".
      rt::vec_push(mod_start, strbuf::buf_len(bld))
      pbefore := strbuf::buf_len(bld)
      krp := strbuf::push_str(bld, p)
      rt::vec_push(mod_len, strbuf::buf_len(bld) - pbefore)
    } else {
      rt::vec_push(mod_start, rt::vec_get(name_start, k))
      rt::vec_push(mod_len, nl)
    }
    k += 1
  }
  k = 0
  while k < n {
    p := rt::svec_str_get(pv, k)
    rt::vec_push(src_off, strbuf::buf_len(bld))
    nread := read_file_into(bld, tar, p)
    rt::vec_push(src_len, nread)
    k += 1
  }
  ## TOOL-15: recover the package handle from the anonymous root entry now present in `pv`.
  mut manifest_off : usize = 0
  mut manifest_len := 0
  if manifest.len != 0 and root_k < n {
    manifest_off = rt::vec_get(src_off, root_k)
    manifest_len = rt::vec_get(src_len, root_k)
  }
  base := unchecked bitcast(usize, strbuf::strbuf_base(bld))
  srcb : ptr(u8) = rt::rec_at(base)
  ## Publish this buffer's extent for the shared `ast` source recovery (`ast::set_src_extent`).
  ast::set_src_extent(strbuf::buf_len(bld))
  lower_layout::set_spelling_modules(strbuf::strbuf_base(bld), ptr(mod_start), ptr(mod_len), ptr(src_off), ptr(src_len), ptr(seps))  ## #1734, #1808
  if manifest_len != 0 {
    d_manifest_scan(str_at(base + manifest_off, manifest_len), manifest_off)
    if MANIFEST_HAS {
      if MANIFEST_BIND_PUB and direct_root_manifest == false {
        d_manifest_pub_diag(tar, manifest)
        return 1
      }
      if d_manifest_find_child(pv) {
        d_manifest_duplicate_diag(tar, manifest)
        return 1
      }
      d_manifest_type_source(bld, n)
    }
  }
  ## Publish the ANONYMOUS package-ROOT module to sema (Modules §3 / §6.1, Manifest §6): a non-`pub`
  ## root declaration is visible to every module nested within the root — its descendants — which for a
  ## manifest-less invocation is every other listed file (Tooling §4). `check` has no lower phase, so
  ## this is the only publication on this path. `0/0` when the compile list holds no root file, so the
  ## setting cannot leak in from an earlier check in the same process.
  if root_k < n {
    krs2 := sema::set_root_module(rt::vec_get(mod_start, root_k), rt::vec_get(mod_len, root_k))
    parser::set_root_display(rt::vec_get(mod_start, root_k), rt::vec_get(mod_len, root_k), rt::vec_get(name_start, root_k), rt::vec_get(name_len, root_k))
  } else {
    krn2 := sema::set_root_module(0, 0)
    parser::set_root_display(0, 0, 0, 0)
  }
  ## Issue #655 — publish which of these modules are LIBRARIES, by the branch their name was built
  ## from. Unconditional, so a table published by an earlier check in this process cannot leak in.
  d_publish_lib_modules(pv, mod_start, mod_len, tar)
  dcap := strbuf::buf_len(bld) + n * 8 + 64
  mut decls := rt::vec_cap(tar, dcap)
  ## The parser's by-name struct-construction table is a PASS-1 product, just like the enum-name table.
  ## `check_files` must publish it before PASS 2; otherwise `check` accepts unknown named fields and
  ## disagrees with build, which already rejects them in its equivalent two-pass path.
  parser::set_structs_tbl(0)
  parser::clear_prog_bitcast()   ## #1718: PASS 1 keeps the two-argument reinterpret parse
  parser::clear_type_decls()
  parser::set_manifest_value(MANIFEST_HAS, MANIFEST_VALUE_S)
  mut nstr : usize = 0
  mut perr := false
  mut perr_span := 0
  mut perr_tlen := 0   ## byte length of the offending token (0 = EOF / no lexeme to quote)
  mut perr_kind : i64 = 0   ## the EXPECTED token kind from `ParseErr.Expected(k)` (0 = EOF / none)
  mut perr_mb := 0     ## the failing module's START offset — the line is counted from HERE
  mut perr_mns := 0    ## and its NAME's span, so the diagnostic can say `in <module>`
  mut perr_mnl := 0
  ## The enum-type-NAME table (packed (name_start, name_len) pairs into `base`) — filled by PASS 1,
  ## consulted by PASS 2. WITHOUT it `enums_known(pc) == false` makes the parser assume the CTOR shape
  ## for EVERY `recv.method(args)` (parser.al `is_ctor`), so a UFCS method call over a simple-`Var`
  ## receiver parsed as an `EnumLit` instead of a `Call` — and `sema`'s whole call-level battery
  ## (arity, undefined callee, per-argument conformance, the receiver's own name resolution, and every
  ## nested call inside the argument list) is keyed on `Expr::Call`, so NONE of it reached the node.
  ## `check` therefore returned 0 on programs `build` rejects. `compile_files` / `d_compile_file_multi` /
  ## `compile_file_fmt` already run this two-pass shape; this makes `check` agree with them.
  ## (Allocated after PASS 1, from its counts — #814.)
  keep := strbuf::buf_len(bld) <= D_KEEP_TOKENS_MAX
  mut kept := rt::vec_cap(tar, n * 3)
  ## --- PASS 1: parse with a NULL enum table to discover the enum-type names ---
  k = 0
  while k < n {
    soff := rt::vec_get(src_off, k)
    slen := rt::vec_get(src_len, k)
    mut rt_toks := d_module_tokens(tokar, kept, keep, k, base, soff, slen)
    mut pc := PC(toks = ptr(rt_toks), src = rt::rec_at(base), idx = 0, arena = ptr(na), nstr = nstr, mod_s = rt::vec_get(mod_start, k), mod_l = rt::vec_get(mod_len, k), enums = unchecked bitcast(ptr(rt::Vec), 0))
    ## tell the parser where THIS module starts in the shared buffer, so a parser-level located reject
    ## counts its line from the MODULE base, not from the base of a buffer that holds every ambient
    ## stdlib module ahead of it (parser.al `src_line_at` / `P_MOD_BASE`).
    parser::set_module_base(soff)
    pr := parser::parse_program(pc, decls, tar)
    ## On a parse failure, `pc.idx` is left at the offending token — capture its GLOBAL source offset
    ## for the diagnostic. Keep the FIRST error's location (`perr == false` guard) since the loop parses
    ## every module and a later one must not clobber it. A trailing EOF sentinel (kind 0) carries no
    ## offset, so fall back to the LAST byte of the current file (maps into it at its final line).
    match pr { Result::Ok(c) => {}; Result::Err(e) => {
      if perr == false {
        ft := parser::cur(pc)
        if ft.kind != 0 { perr_span = ft.start; perr_tlen = ft.len } else if slen > 0 { perr_span = soff + slen - 1 }
        ## capture the EXPECTED token kind from the `ParseErr` payload (now that a returned
        ## `Result(_, ParseErr).Err(e)` delivers its multi-word enum payload whole) so the diagnostic
        ## can name WHAT was expected, not just the offending token. `Eof` carries no expectation.
        perr_kind = d_perr_kind(e)
        ## …and the module the failure is IN, so the render below needs no second scan over the file
        ## table to recover what this iteration already knows.
        perr_mb = soff
        perr_mns = rt::vec_get(name_start, k)
        perr_mnl = rt::vec_get(name_len, k)
      }
      perr = true
    } }
    nstr = pc.nstr
    k += 1
  }
  ## A parse failure carries a source location (§1 item 6 / §5), not a bare rc 9 — and it now renders
  ## through `d_parse_diag`, the SAME renderer every aborting `parse_program` call site uses, so the
  ## `check` message and the build/emit/fmt messages cannot drift apart. This used to be an inline
  ## copy because a shared helper taking the `StrBuf` in-out PLUS the four file-table Vec pointers
  ## miscompiled here; `d_parse_diag` takes its own StrBuf and plain scalars (the `d_sema_reject`
  ## shape) and needs no file-table scan at all — the loop above already knew which module failed.
  if perr {
    zpd := d_parse_diag(base, perr_span, perr_tlen, perr_kind, perr_mb, perr_mns, perr_mnl, tar)
    return 9
  }
  d_drop_excluded_twins(decls, srcb, false)   ## #2280
  ## collect the kind-3 (enum-type) decl names, then reset the AST arena + decls + nstr for PASS 2.
  ## The enum table only steers ctor-vs-UFCS node CHOICE on an already-accepted token sequence (both
  ## `is_ctor` branches build a node; neither can fail), so PASS 2 cannot introduce a parse error PASS 1
  ## did not already report — the reject above stays the single parse-diagnostic site.
  ## Issue #814 — the PASS-1 tables, sized from what PASS 1 produced (`d_enum_table_words`,
  ## `d_struct_table_words`) instead of reserved per source byte before it ran.
  mut ev := rt::vec_cap(tar, d_enum_table_words(decls, 0))
  mut sv := rt::vec_cap(tar, d_struct_table_words(decls))
  d_collect_enum_table(decls, srcb, ev)
  collect_struct_table(decls, srcb, sv)
  parser::set_structs_tbl(unchecked bitcast(usize, ptr(sv)))
  mut pbv := rt::vec_cap(tar, rt::vec_len(decls) * 2)
  lower_layout::collect_program_fn(ptr(decls), srcb, "bitcast", pbv)   ## #1718
  parser::set_prog_bitcast(ptr(pbv))
  mut tv := rt::vec_cap(tar, rt::vec_len(decls))
  collect_type_decls(decls, srcb, tar, tv)
  parser::set_type_decls(ptr(tv))
  na.off = 0
  ast::bitcast_identity_reset()   ## the rewound arena invalidates every recorded node (#529)
  ast::neg_zero_reset()   ## and every recorded negation zero (#1154)
  ast::arg_name_reset()   ## and every recorded argument name (#1142)
  decls.len = 0
  nstr = 0
  ## --- PASS 2: re-parse with the enum-name table — the AST `sema` actually checks ---
  k = 0
  while k < n {
    soff := rt::vec_get(src_off, k)
    slen := rt::vec_get(src_len, k)
    mut rt_toks2 := d_module_tokens(tokar, kept, keep, k, base, soff, slen)
    mut pc2 := PC(toks = ptr(rt_toks2), src = rt::rec_at(base), idx = 0, arena = ptr(na), nstr = nstr, mod_s = rt::vec_get(mod_start, k), mod_l = rt::vec_get(mod_len, k), enums = ptr(ev))
    ## tell the parser where THIS module starts in the shared buffer, so a parser-level located reject
    ## counts its line from the MODULE base, not from the base of a buffer that holds every ambient
    ## stdlib module ahead of it (parser.al `src_line_at` / `P_MOD_BASE`).
    parser::set_module_base(soff)
    pr2 := parser::parse_program(pc2, decls, tar)
    ## PASS 2 cannot fail where PASS 1 succeeded (the enum table only picks between two node SHAPES on an
    ## already-accepted token sequence), so this arm is unreachable — accumulate into a flag rather than
    ## returning from inside the arm (an early `return` in a match arm nested in a `while` mis-lowers).
    match pr2 { Result::Ok(c) => {}; Result::Err(e) => { perr = true } }
    nstr = pc2.nstr
    k += 1
  }
  if perr { return 9 }
  if root_k < n { d_manifest_drop_root_decl(decls, rt::vec_get(name_start, root_k), rt::vec_get(name_len, root_k)) }
  d_drop_excluded_twins(decls, srcb, false)   ## #2280
  d_lift_lambdas(decls, ptr(na), ptr(tar), srcb)
  d_desugar_iter_and_index(decls, ptr(na), srcb)
  d_manifest_module_decls(pv, name_start, name_len, decls, na, tar, nstr)
  d_manifest_rewrite_decls(decls, pv, name_start, name_len, srcb, nstr, ptr(na))
  d_manifest_set_sema_modules(pv, name_start, name_len, tar)
  ## IR prerequisite e2 (docs/ir-slice-1.md §8.1): `check` runs sema too, so it collects the instance
  ## set and hands it over exactly as `build` does — otherwise the per-instance verdict would fire at
  ## build and be silent at check, the Tooling §2.2/§5 split FND-11 was filed for.
  ca := pass_arena()
  lower::collect_program(ptr(decls), srcb, ptr(na), ca)
  io := lower::mono_insts_opt()
  match io { Some(iv) => { sema::set_insts(iv) }; None => {} }
  mut r := sema::check_program(ptr(decls), srcb, ptr(na))
  ## #2121 — a twin compile may follow in this process over another declaration list, and lower's index
  ## judges itself live by count alone: it ends with the check it was collected for.
  lower::drop_decl_name_index()
  ## FND-11 — the LAXER-THAN-CEILING rule, which `check` was missing while `build` enforced it: a file whose
  ## `@limits` list OMITS a ceiling limit declares a weaker contract than the package allows. `check` ran
  ## only `enforce_ceiling` (does the code VIOLATE a restriction), so a module declaring `@limits(no_comptime)`
  ## under a `[no_alloc]` ceiling passed `check` and was rejected by `build` — the split Tooling §2.2/§5
  ## forbids. Same predicate, same `DIAG_LIMIT_MARKER` code shape, and in the SAME order as
  ## `compile_files_mode`, so both commands report the same failure first.
  if r == 0 { r = d_check_limits_ceiling(ceiling, ptr(decls), srcb) }
  if r == 0 { r = sema::enforce_ceiling(ptr(decls), srcb, ptr(na), ceiling) }
  if r == 0 {
    linker := d_check_linker_symbols(ptr(decls), srcb)
    if linker.n != 0 { r = DIAG_LIMIT_MARKER + linker.s * 8 + DIAG_LINKER_SYMBOL_KIND }
  }
  if r == 0 { return 0 }
  ## DIAGNOSTIC (§1 item 6 / §5): decode the `CheckErr` code — kind in the low 2 bits (1 unbound name,
  ## 2 type mismatch, 3 duplicate name), the source START offset in the rest (`r / 4`) — and print a
  ## source-LOCATED message to stderr. The 1-based line is the count of newlines before the offset.
  ## The verdict is normalized back to `1` (reject) so the `check` exit code is unchanged.
  limit := r >= DIAG_LIMIT_MARKER and r < DIAG_AMBIG_MARKER
  immutable := r >= DIAG_IMMUTABLE_MARKER
  ctcond := r >= DIAG_COMPTIME_COND_MARKER and r < DIAG_IMMUTABLE_MARKER
  ctg := r >= DIAG_CT_MARKER and r < DIAG_COMPTIME_COND_MARKER
  global_init_call := r >= DIAG_GLOBAL_INIT_CALL_MARKER and r < DIAG_STANDARD_TUPLE_GLOBAL_MARKER
  gagg := r >= DIAG_GLOBAL_AGG_MARKER and r < DIAG_GLOBAL_INIT_CALL_MARKER
  private_const := r >= DIAG_QUALIFIED_PRIVATE_CONST_MARKER and r < DIAG_UNRESOLVED_QUAL_HEAD_MARKER
  unresolved_qual_head := r >= DIAG_UNRESOLVED_QUAL_HEAD_MARKER and r < DIAG_UNAPPLIED_TYPE_FN_MARKER
  unapplied_type_fn := r >= DIAG_UNAPPLIED_TYPE_FN_MARKER and r < DIAG_ENUM_FIELD_ACCESS_MARKER
  enum_field_access := r >= DIAG_ENUM_FIELD_ACCESS_MARKER and r < DIAG_SEAM_CMP_GRANT_MARKER
  seam_cmp_grant := r >= DIAG_SEAM_CMP_GRANT_MARKER and r < DIAG_PTR_ARITH_MARKER
  ptr_arith := r >= DIAG_PTR_ARITH_MARKER and r < DIAG_PTR_FLOAT_CAST_MARKER
  ptr_float_cast := r >= DIAG_PTR_FLOAT_CAST_MARKER and r < DIAG_FLOAT_REM_MARKER
  float_rem := r >= DIAG_FLOAT_REM_MARKER and r < DIAG_SCALAR_FIELD_ACCESS_MARKER
  scalar_field_access := r >= DIAG_SCALAR_FIELD_ACCESS_MARKER and r < DIAG_CONST_CYCLE_MARKER
  const_cycle := r >= DIAG_CONST_CYCLE_MARKER and r < DIAG_FNVAL_FIELD_ACCESS_MARKER
  fnval_field_access := r >= DIAG_FNVAL_FIELD_ACCESS_MARKER and r < DIAG_NUMERIC_COND_MARKER
  numeric_cond := r >= DIAG_NUMERIC_COND_MARKER and r < DIAG_DEFER_VALUE_MARKER
  defer_value := r >= DIAG_DEFER_VALUE_MARKER and r < DIAG_BARE_EXIT_MARKER
  bare_exit := r >= DIAG_BARE_EXIT_MARKER and r < DIAG_CALL_TOO_MANY_MARKER
  call_binding := d_is_call_binding(r)
  multidim_array_field := r >= DIAG_MULTIDIM_ARRAY_FIELD_MARKER and r < DIAG_NESTED_ARRAY_PARAM_MARKER
  nested_array_param := r >= DIAG_NESTED_ARRAY_PARAM_MARKER and r < DIAG_BRAND_CONVERSION_MARKER
  brand_conv := r >= DIAG_BRAND_CONVERSION_MARKER and r < DIAG_SIGNEDNESS_CONVERSION_MARKER
  sign_conv := r >= DIAG_SIGNEDNESS_CONVERSION_MARKER and r < DIAG_SAME_SCOPE_REDECL_MARKER
  same_scope_redecl := r >= DIAG_SAME_SCOPE_REDECL_MARKER and r < DIAG_STR_ELEM_WRITE_MARKER
  str_elem_write := r >= DIAG_STR_ELEM_WRITE_MARKER and r < DIAG_ENUM_VARIANT_ARITY_MARKER
  enum_variant_arity := r >= DIAG_ENUM_VARIANT_ARITY_MARKER and r < DIAG_QUALIFIED_PRIVATE_CONST_MARKER
  enum_dup_disc := r >= DIAG_ENUM_DUP_DISC_MARKER and r < DIAG_MULTIDIM_ARRAY_FIELD_MARKER
  multidim_array := r >= DIAG_LOCAL_MULTIDIM_ARRAY_MARKER and r < DIAG_ENUM_DUP_DISC_MARKER
  packed_array := r >= DIAG_PACKED_ARRAY_MARKER and r < DIAG_LOCAL_MULTIDIM_ARRAY_MARKER
  enum_global_array := r >= DIAG_ENUM_GLOBAL_ARRAY_MARKER and r < DIAG_PACKED_ARRAY_MARKER
  tuple_global := r >= DIAG_STANDARD_TUPLE_GLOBAL_MARKER and r < DIAG_ENUM_GLOBAL_ARRAY_MARKER
  unknown_ctor := r >= DIAG_UNKNOWN_TYPE_CONSTRUCTOR_MARKER and r < DIAG_MANIFEST_VALUE_MARKER
  manifest_value := r >= DIAG_MANIFEST_VALUE_MARKER and r < DIAG_SCALAR_CONVERSION_MARKER
  agg_conv := r >= DIAG_AGG_SCALAR_CONVERSION_MARKER and r < DIAG_GLOBAL_AGG_MARKER
  conv := r >= DIAG_SCALAR_CONVERSION_MARKER and r < DIAG_AGG_SCALAR_CONVERSION_MARKER
  ambig := r >= DIAG_AMBIG_MARKER and r < DIAG_SCALAR_CONVERSION_MARKER
  mut raw := r
  mut kind : usize = 0
  mut span : usize = 0
  if limit {
    raw = r - DIAG_LIMIT_MARKER
    kind = raw % 8
    span = raw / 8
  } else if immutable {
    raw = r - DIAG_IMMUTABLE_MARKER
    span = raw / 4
  } else if ctcond {
    raw = r - DIAG_COMPTIME_COND_MARKER
    span = raw / 4
  } else if ctg {
    raw = r - DIAG_CT_MARKER
    kind = raw % 8
    span = raw / 8
  } else if gagg {
    raw = r - DIAG_GLOBAL_AGG_MARKER
    span = raw / 4
  } else if global_init_call {
    raw = r - DIAG_GLOBAL_INIT_CALL_MARKER
    span = raw / 4
  } else if enum_global_array {
    raw = r - DIAG_ENUM_GLOBAL_ARRAY_MARKER
    span = raw / 4
  } else if packed_array {
    raw = r - DIAG_PACKED_ARRAY_MARKER
    span = raw / 4
  } else if multidim_array_field {
    raw = r - DIAG_MULTIDIM_ARRAY_FIELD_MARKER
    span = raw / 4
  } else if nested_array_param {
    raw = r - DIAG_NESTED_ARRAY_PARAM_MARKER
    span = raw / 4
  } else if brand_conv {
    raw = r - DIAG_BRAND_CONVERSION_MARKER
    span = raw / 4
  } else if sign_conv {
    raw = r - DIAG_SIGNEDNESS_CONVERSION_MARKER
    span = raw / 4
  } else if same_scope_redecl {
    raw = r - DIAG_SAME_SCOPE_REDECL_MARKER
    span = raw / 4
  } else if str_elem_write {
    raw = r - DIAG_STR_ELEM_WRITE_MARKER
    span = raw / 4
  } else if enum_variant_arity {
    raw = r - DIAG_ENUM_VARIANT_ARITY_MARKER
    span = raw / DIAG_ENUM_VARIANT_ARITY_SLOT
  } else if private_const {
    raw = r - DIAG_QUALIFIED_PRIVATE_CONST_MARKER
    span = raw / 4
  } else if enum_field_access {
    raw = r - DIAG_ENUM_FIELD_ACCESS_MARKER
    span = raw / 4
  } else if seam_cmp_grant {
    raw = r - DIAG_SEAM_CMP_GRANT_MARKER
    span = raw / 4
  } else if ptr_arith {
    raw = r - DIAG_PTR_ARITH_MARKER
    span = raw / 4
  } else if ptr_float_cast {
    raw = r - DIAG_PTR_FLOAT_CAST_MARKER
    span = raw / 4
  } else if float_rem {
    raw = r - DIAG_FLOAT_REM_MARKER
    span = raw / 4
  } else if fnval_field_access {
    raw = r - DIAG_FNVAL_FIELD_ACCESS_MARKER
    span = raw / 4
  } else if numeric_cond {
    raw = r - DIAG_NUMERIC_COND_MARKER
    span = raw / 4
  } else if defer_value {
    raw = r - DIAG_DEFER_VALUE_MARKER
    span = raw / 4
  } else if bare_exit {
    raw = r - DIAG_BARE_EXIT_MARKER
    span = raw / 4
  } else if call_binding {
    span = d_call_binding_span(r)
  } else if scalar_field_access {
    raw = r - DIAG_SCALAR_FIELD_ACCESS_MARKER
    span = raw / 4
  } else if const_cycle {
    raw = r - DIAG_CONST_CYCLE_MARKER
    span = raw / 4
  } else if unresolved_qual_head {
    raw = r - DIAG_UNRESOLVED_QUAL_HEAD_MARKER
    span = raw / DIAG_UNRESOLVED_QUAL_HEAD_SLOT
  } else if unapplied_type_fn {
    raw = r - DIAG_UNAPPLIED_TYPE_FN_MARKER
    if r >= DIAG_UNSLOTTED_CTOR_MARKER { raw = r - DIAG_UNSLOTTED_CTOR_MARKER }
    span = raw / DIAG_UNRESOLVED_QUAL_HEAD_SLOT
  } else if enum_dup_disc {
    raw = r - DIAG_ENUM_DUP_DISC_MARKER
    span = raw / 4
  } else if multidim_array {
    raw = r - DIAG_LOCAL_MULTIDIM_ARRAY_MARKER
    span = raw / 4
  } else if tuple_global {
    raw = r - DIAG_STANDARD_TUPLE_GLOBAL_MARKER
    span = raw / 4
  } else if unknown_ctor {
    raw = r - DIAG_UNKNOWN_TYPE_CONSTRUCTOR_MARKER
    span = raw / 4
  } else if manifest_value {
    raw = r - DIAG_MANIFEST_VALUE_MARKER
    span = raw / 4
  } else if agg_conv {
    raw = r - DIAG_AGG_SCALAR_CONVERSION_MARKER
    span = raw / 4
  } else if conv {
    raw = r - DIAG_SCALAR_CONVERSION_MARKER
    span = raw / 4
  } else {
    if ambig { raw = r - DIAG_AMBIG_MARKER }
    kind = raw % 4
    span = raw / 4
  }
  ## issue #426 — the message is STREAMED to fd 2 piece by piece instead of being assembled in a
  ## fixed `StrBuf`. Its length is not bounded by the compiler (the ` in <module>` tail is the
  ## user's file name; a parse diagnostic quotes the offending lexeme), so any capacity is a wall,
  ## and `rt::sb_byte`'s overflow `panic` REPLACED the diagnostic with `rt: StrBuf overflow` — the
  ## located error the user needed, lost to a crash of the compiler. Same bytes, same order, no cap.
  dw0 := rt::fd_str(2, "alatyr: check: ")
  ## The KIND + SOURCE SPAN are only reliable when the failure propagated through the `CheckErr`
  ## channel (`span > 0`); many checks poison via `mark_failed` (to avoid a lean-lower early-return
  ## gotcha), which carries no span, so `r` is then the default `unbound_err(0,0)` == 1. The
  ## standard-byte tuple global fence is also a located CheckErr when its declaration starts at byte
  ## offset 0, so keep that dedicated class in the located branch. Other zero-span failures remain
  ## honest unlocated messages (no misleading kind/line).
  if span > 0 or ctcond or tuple_global or enum_global_array or packed_array or multidim_array or enum_dup_disc or multidim_array_field or nested_array_param or brand_conv or sign_conv or same_scope_redecl or str_elem_write or enum_variant_arity or private_const or unresolved_qual_head or unapplied_type_fn or enum_field_access or seam_cmp_grant or ptr_arith or ptr_float_cast or float_rem or scalar_field_access or fnval_field_access or numeric_cond or defer_value or bare_exit or const_cycle or global_init_call or unknown_ctor or manifest_value or (limit and kind == DIAG_LINKER_SYMBOL_KIND) {
    if limit {
      if kind == DIAG_LINKER_SYMBOL_KIND { dwk0 := rt::fd_str(2, "duplicate linker symbol") }
      else {
        dwk0 := rt::fd_str(2, "@limits(")
        dwk1 := rt::fd_str(2, limit_name(kind))
        dwk2 := rt::fd_str(2, ") violation")
      }
    } else if immutable { dwki := rt::fd_str(2, "immutable binding") }
    else if ctcond { dwkcc := rt::fd_str(2, "comptime if condition must be comptime-known (runtime-dependent value)") }
    else if ctg { dwkc := rt::fd_str(2, comptime_guard_name(kind)) }
    else if gagg { dwkga := rt::fd_str(2, "whole-value assignment of a NON-LITERAL aggregate to a mutable STRUCT global is unsupported (would silently drop words) — assign fields individually, or copy through a local") }
    else if global_init_call { dwkgc := rt::fd_str(2, "a CONST module-level global initialized by a runtime CALL returning an aggregate is unsupported — global initializers must be compile-time constants; build the value inside a function") }
    else if enum_global_array { dwkea := rt::fd_str(2, "an ENUM-element ARRAY GLOBAL element in a VALUE position is not supported yet (bind it first or match it directly)") }
    else if packed_array { dwkpa := rt::fd_str(2, "an initialized local array literal whose element is a @packed struct is not supported (byte-precise array stride is a deferred slice)") }
    else if enum_dup_disc { dwkedd := rt::fd_str(2, "two enum variants resolve to the same discriminant value — spec Types §6.2 makes that ill-formed; rejected in check rather than emitted with an ambiguous tag") }
    else if multidim_array_field { dwkmda := rt::fd_str(2, "a fixed-array field whose element is another fixed array is not supported yet — nested array-field addressing is not implemented; rejected rather than silently miscompiled") }
    else if nested_array_param { dwknap := rt::fd_str(2, "a nested fixed-array parameter is not supported yet — nested parameter addressing is not implemented; rejected rather than silently miscompiled") }
    else if brand_conv { dwkbc := rt::fd_str(2, "implicit brand conversion: a brand has a distinct nominal identity and every brand conversion is explicit (Types §4.2/§4.3) — write the constructor form `T(v)`; two SIBLING brands do not convert into each other at all (§5.4), so route one through the block they share, as `A(u64(b))`") }
    else if sign_conv and (r - DIAG_SIGNEDNESS_CONVERSION_MARKER) % 4 == DIAG_SIGNEDNESS_SINK_RESULT { dwkscr := rt::fd_str(2, "implicit signed/unsigned conversion: the returned value is an integer of the opposite signedness to the declared result, and a signed<->unsigned conversion is a numeric conversion, always explicit (Types §4.2/§4.3) - convert the value with the constructor form `T(v)`, or declare the binding with the type it is returned as (an unannotated integer literal is an `i64`, Types §9.1)") }
    else if sign_conv { dwksc := rt::fd_str(2, "implicit signed/unsigned conversion: the two operands are integers of opposite signedness, and a signed<->unsigned conversion is a numeric conversion, always explicit (Types §4.2/§4.3) - convert one operand with the constructor form `T(v)`, or declare the binding with the type it is used as (an unannotated integer literal is an `i64`, Types §9.1)") }
    else if same_scope_redecl { dwkssr := rt::fd_str(2, "a name already bound in this scope cannot be re-declared (Declarations §6.2) — use `=` to assign to the existing binding, or choose another name") }
    else if str_elem_write { dwkstr := rt::fd_str(2, "str element store: str is [u8] and its bytes are read-only — mut moves the binding, not the bytes (Types §7 / Memory §3.3)") }
    else if enum_variant_arity {
      dwkeva0 := rt::fd_str(2, "enum variant constructor arity: `")
      dwkeva1 := rt::fd_str(2, str_at(base + span, d_diag_ident_len(base, span)))
      dwkeva2 := rt::fd_str(2, "` declares ")
      dwkeva3 := rt::fd_int(2, i64((raw / DIAG_ENUM_VARIANT_ARITY_COUNT_BASE) % DIAG_ENUM_VARIANT_ARITY_COUNT_BASE), tar)
      dwkeva4 := rt::fd_str(2, " component(s), ")
      dwkeva5 := rt::fd_int(2, i64(raw % DIAG_ENUM_VARIANT_ARITY_COUNT_BASE), tar)
      dwkeva6 := rt::fd_str(2, " supplied — Types §9.4 gives an omitted component no value (there is no implicit zero-initialization); supply every component the variant declares")
    }
    else if multidim_array { dwkmda := rt::fd_str(2, "a local [[u8; 2]; 2] or [[u64; 2]; 2] is not supported yet (nested fixed-array lowering is not safe)") }
    else if private_const { dwkv := rt::fd_str(2, sema::private_member_msg(base, span)) }
    else if enum_field_access { dwkefa := rt::fd_str(2, "a FIELD ACCESS on an ENUM value: an enum value is a discriminant plus ONE variant's payload and has no fields at all (Types §6.2/§9.4) — reach the payload through `match` and its binding patterns, not through a field name") }
    else if seam_cmp_grant { dwscg := rt::fd_str(2, "a COMPARISON between a POINTER and an INTEGER outside `unchecked`: `p == 0` tests a fabricated pointer for null without `Option` (#1030 option B, Memory §4.5) — compare at one type, or spell the crossing inside `unchecked { … }`") }
    else if ptr_arith { dwscgpa := rt::fd_str(2, sema::ptr_arith_msg(raw)) }
    else if ptr_float_cast { dwpfc := rt::fd_str(2, sema::ptr_float_cast_msg(raw)) }
    else if float_rem { dwfr := rt::fd_str(2, sema::float_rem_msg()) }
    else if fnval_field_access { dwkfva := rt::fd_str(2, "a FIELD ACCESS on a FUNCTION VALUE: `.` selects a struct or union field, a tuple position `.N`, or a UFCS call (Modules §2), and a function value is one machine word, a code address (Functions §1.5) — a function value has no field to name") }
    else if call_binding { d_call_binding_msg(r, base, tar) }
    else if numeric_cond { dwknc := rt::fd_str(2, "a NUMERIC value used as a CONDITION: a numeric scalar is not truthy and provides no `is_true` (Control Flow §4, Stdlib §2.1) — a numeric condition uses an explicit comparison yielding `bool`, `if n != 0 { … }`, and a bare numeric condition is ill-formed") }
    else if defer_value { dwkncdv := rt::fd_str(2, sema::defer_value_msg(raw)) }
    else if bare_exit { dwbx := rt::fd_str(2, sema::bare_exit_msg(raw)) }
    else if scalar_field_access { dwksfa := rt::fd_str(2, "a FIELD ACCESS on a SCALAR value: `.` selects a struct or union field, a tuple position `.N`, or a struct field through a pointer (Modules §2, Types §6.1), and a scalar has no field to name") }
    else if const_cycle {
      dwccc0 := rt::fd_str(2, "a COMPTIME INITIALIZER CYCLE: `")
      dwccc1 := rt::fd_str(2, str_at(base + span, d_diag_ident_len(base, span)))
      dwccc2 := rt::fd_str(2, "` reaches back to itself through its initializer — a module-level binding's initializer must be compile-time-known and comptime initializers are evaluated in dependency order, so a cycle among them has no order to evaluate it in (Declarations §7.1); give it a value that does not reach back to itself")
    }
    else if unapplied_type_fn and r >= DIAG_UNSLOTTED_CTOR_MARKER {
      dwkua5 := rt::fd_str(2, "the variant constructor's type function `")
      dwkua6 := rt::fd_str(2, str_at(base + span, raw % DIAG_UNRESOLVED_QUAL_HEAD_SLOT))
      dwkua7 := rt::fd_str(2, "` takes its type arguments from the slot the constructor fills, and here there is none (an inferred binding, an operator's operand, a `match` scrutinee, or an argument to an overload set) and no argument determines them: write them, `")
      dwkua8 := rt::fd_str(2, str_at(base + span, raw % DIAG_UNRESOLVED_QUAL_HEAD_SLOT))
      dwkua9 := rt::fd_str(2, "(T).…` (Comptime §3.3)")
    }
    else if unapplied_type_fn {
      dwkua0 := rt::fd_str(2, "type function `")
      dwkua1 := rt::fd_str(2, str_at(base + span, raw % DIAG_UNRESOLVED_QUAL_HEAD_SLOT))
      dwkua2 := rt::fd_str(2, "` is not a type until it is applied: a type position needs type arguments, write `")
      dwkua3 := rt::fd_str(2, str_at(base + span, raw % DIAG_UNRESOLVED_QUAL_HEAD_SLOT))
      dwkua4 := rt::fd_str(2, "(T)` (Comptime §10, Types §6.2)")
    }
    else if unresolved_qual_head {
      dwkuqh0 := rt::fd_str(2, "no module, type, or alias named `")
      dwkuqh1 := rt::fd_str(2, str_at(base + span, raw % DIAG_UNRESOLVED_QUAL_HEAD_SLOT))
      dwkuqh2 := rt::fd_str(2, "` is in scope here — a `::` head must name a module, a type, an alias to one, or an intrinsic namespace (Modules §3/§6); check the spelling or add the import")
    }
    else if tuple_global { dwktg := rt::fd_str(2, "a standard-layout byte tuple global is not supported yet (global storage is word-based)") }
    else if unknown_ctor { dwku := rt::fd_str(2, "unknown type constructor") }
    else if manifest_value {
      if str_at(base + span, 7) == "Package" {
        dwkm := rt::fd_str(2, "manifest-only structure Package cannot be constructed from ordinary source")
      } else {
        dwkm := rt::fd_str(2, "manifest-only structure Target cannot be constructed from ordinary source")
      }
    }
    else if agg_conv { dwkac := rt::fd_str(2, "builtin scalar conversion needs a scalar operand — a struct/enum operand requires a matching @convert fn(U) -> T (Types §4.6 / TYP-6)") }
    else if conv { dwksc := rt::fd_str(2, "scalar conversion requires exactly one operand (Types §4.6)") }
    else if ambig { dwk := rt::fd_str(2, "ambiguous call") }
    else if kind == 1 { dwk := rt::fd_str(2, "unbound name") }
    else if kind == 2 { dwk := rt::fd_str(2, "type mismatch") }
    else if kind == 3 { dwk := rt::fd_str(2, "duplicate name") }
    else { dwk := rt::fd_str(2, "invalid") }
    ## Map the GLOBAL concatenated-buffer offset back to the OWNING file (`src_off[k] <= span <
    ## src_off[k]+src_len[k]`), so a multi-file check reports a FILE-RELATIVE line + names the module
    ## — not a line counted across every earlier file's source (§1 item 6: stable locations per file).
    mut fk := 0
    mut fbase : usize = 0
    mut fi : usize = 0
    while fi < n {
      fo := rt::vec_get(src_off, fi)
      fln := rt::vec_get(src_len, fi)
      if span >= fo and span < fo + fln { fk = fi; fbase = fo }
      fi += 1
    }
    dw1 := rt::fd_str(2, " at line ")
    ## Issue #523 — a span that is not a source position (`ast::span_is_synthetic`: a parse-time desugar
    ## rebases an AST-arena address into a `src`-relative handle) has NO line, and the walk below would
    ## count newlines from the file base all the way to that handle, reading past the last source byte
    ## for the whole distance. Report line 0 — the "unknown line" value `codegen_reject` already uses
    ## for a span outside the published file table — instead of counting one. `sema` no longer encodes
    ## such a span at all (`sema::diag_span`); this is the second line of defence for any future located
    ## diagnostic that reaches this renderer directly.
    mut line := 1
    if ast::span_is_synthetic(span) { line = 0 } else {
      srcv := str_at(base, span)
      mut ci := fbase
      while ci < span { if bytes(srcv)[ci] == 10 { line = line + 1 } ; ci = ci + 1 }
    }
    dw2 := rt::fd_int(2, i64(line), tar)
    dwin := rt::fd_str(2, " in ")
    dwm := rt::fd_str(2, str_at(base + rt::vec_get(name_start, fk), rt::vec_get(name_len, fk)))
  } else if kind == 3 {
    dwd := rt::fd_str(2, "duplicate name")
  } else {
    dwu := rt::fd_str(2, "type error (location not tracked)")
  }
  dw3 := rt::fd_str(2, "\n")
  return 1
}

## Run the FRONT END through the type-checker: lex → parse → `sema::check_program`. Returns a
## status code — 0 the program is well-typed (all names bound, no type mismatch), 1 it is
## rejected (an unbound name OR a type mismatch), 9 it fails to parse. Composes the same lex +
## parse the `compile` path uses, then the canonical `sema` pass (real type-checking, not just
## use-before-decl) over the resulting `Decl` `Vec`. The working containers are freed before
## return. This is the acceptance entry the `selfhost_typecheck_tree_e2e` harness drives to
## prove the tree ACCEPTS a well-typed program and REJECTS an ill-typed one.
pub check := fn(src : str, in out a : Arena) -> usize {
  base := unchecked bitcast(usize, src.ptr)
  srcb : ptr(u8) = rt::rec_at(base)
  ## Publish this buffer's extent for the shared `ast` source recovery (`ast::set_src_extent`).
  ast::set_src_extent(src.len)
  lower_layout::clear_spelling_modules()  ## #1734: one module, the published one names every type
  mut tar := rt::Arena(base = 0, off = 0, cap = 0)
  rt::arena_init(tar, 16777216)
  mut na := rt::Arena(base = 0, off = 0, cap = 0)
  rt::arena_init(na, 16777216)
  tcap := src.len + 16
  mut toks := rt::vec_cap(tar, tcap)
  ze := lexrt::lex_rt(src, 0, toks, tar)
  mut pc := PC(toks = ptr(toks), src = rt::rec_at(base), idx = 0, arena = ptr(na), nstr = 0, mod_s = 0, mod_l = 0, enums = unchecked bitcast(ptr(rt::Vec), 0))
  mut decls := rt::vec_cap(tar, tcap)
  ## Keep the single-file check entry in sync with check_files: struct construction is parsed by name
  ## only when PASS 2 has the declaration-order table from PASS 1.
  parser::set_structs_tbl(0)
  parser::clear_prog_bitcast()   ## #1718: PASS 1 keeps the two-argument reinterpret parse
  parser::clear_type_decls()
  parser::set_manifest_value(false, 0)
  ## PASS 1 (null enum table) — discover the enum-type names. The same two-pass shape `check_files`
  ## and `compile_files` run, and for the same reason: with a NULL table every `recv.method(args)`
  ## parses as an `EnumLit` (parser.al `is_ctor`), and sema's call-level checks are keyed on
  ## `Expr::Call`, so a UFCS call reached NO call-level check at all.
  ## tell the parser where THIS module starts in the shared buffer, so a parser-level located reject
  ## counts its line from the MODULE base, not from the base of a buffer that holds every ambient
  ## stdlib module ahead of it (parser.al `src_line_at` / `P_MOD_BASE`).
  parser::set_module_base(0)
  pr := parser::parse_program(pc, decls, tar)
  mut rc : usize = 0
  match pr {
    Result::Ok(n) => {
      d_drop_excluded_twins(decls, srcb, false)   ## #2280
      ## Issue #814 — the PASS-1 tables, sized from what PASS 1 produced (`d_enum_table_words`,
      ## `d_struct_table_words`) instead of reserved per source byte before it ran.
      mut ev := rt::vec_cap(tar, d_enum_table_words(decls, 0))
      mut sv := rt::vec_cap(tar, d_struct_table_words(decls))
      d_collect_enum_table(decls, srcb, ev)
      collect_struct_table(decls, srcb, sv)
      parser::set_structs_tbl(unchecked bitcast(usize, ptr(sv)))
      mut pbv := rt::vec_cap(tar, rt::vec_len(decls) * 2)
      lower_layout::collect_program_fn(ptr(decls), srcb, "bitcast", pbv)   ## #1718
      parser::set_prog_bitcast(ptr(pbv))
      mut tv := rt::vec_cap(tar, rt::vec_len(decls))
      collect_type_decls(decls, srcb, tar, tv)
      parser::set_type_decls(ptr(tv))
      na.off = 0
      ast::bitcast_identity_reset()   ## the rewound arena invalidates every recorded node (#529)
      ast::neg_zero_reset()   ## and every recorded negation zero (#1154)
      ast::arg_name_reset()   ## and every recorded argument name (#1142)
      decls.len = 0
      mut toks2 := rt::vec_cap(tar, tcap)
      ze2 := lexrt::lex_rt(src, 0, toks2, tar)
      mut pc2 := PC(toks = ptr(toks2), src = rt::rec_at(base), idx = 0, arena = ptr(na), nstr = 0, mod_s = 0, mod_l = 0, enums = ptr(ev))
      ## tell the parser where THIS module starts in the shared buffer, so a parser-level located reject
      ## counts its line from the MODULE base, not from the base of a buffer that holds every ambient
      ## stdlib module ahead of it (parser.al `src_line_at` / `P_MOD_BASE`).
      parser::set_module_base(0)
      pr2 := parser::parse_program(pc2, decls, tar)
      match pr2 {
        Result::Ok(n2) => {
          d_drop_excluded_twins(decls, srcb, false)   ## #2280
          ## §5.5 / #1468 — the driver's allocator-elision pass, the for-loop desugaring and the
          ## index-op desugaring must run in single-file `check` as well as in multi-file `check_files`
          ## and in every build path: without them, `alloc::with` splicing, `for` lowering, index
          ## assignment lowering and step-2 ambient injection do not happen, and sema rejects
          ## well-formed programs. `check_files` calls the same three at line 8189.
          d_lift_lambdas(decls, ptr(na), ptr(tar), srcb)
          d_desugar_iter_and_index(decls, ptr(na), srcb)
          ## IR prerequisite e2 (docs/ir-slice-1.md §8.1): collect and hand over the instance set, as
          ## `build` does, so `check` and `build` reach the same per-instance verdict.
          ca := pass_arena()
          lower::collect_program(ptr(decls), srcb, ptr(na), ca)
          io2 := lower::mono_insts_opt()
          match io2 { Some(iv) => { sema::set_insts(iv) }; None => {} }
          rc = sema::check_program(ptr(decls), srcb, ptr(na))
          lower::drop_decl_name_index()   ## as in check_files (#2121)
        }
        Result::Err(e2) => { pek2 := d_perr_kind(e2) ; zp2 := d_parse_diag_pc(pc2, pek2, 0, src.len, 0, 0, tar) ; rc = 9 }
      }
    }
    Result::Err(e) => { pek := d_perr_kind(e) ; zp1 := d_parse_diag_pc(pc, pek, 0, src.len, 0, 0, tar) ; rc = 9 }
  }
  rc
}

## selfhost::lower_ctx — shared foundation for the x86_64 lower back end (decomposition).
##
## `lower.al` (>13.5k lines) is being split into cohesive cluster submodules. The clusters share a small
## foundation — the arena node-pointer helper + the SlotEntry vector type (and, later, the `LCtx` ctx
## struct + the core span accessors). Those live HERE, in a base module both `lower.al` and its cluster
## submodules import, so a submodule never has to import `lower.al` back (which would form a module cycle).
##
## First extraction (probe): `SVec` (a plain struct) + `node_ptr` (the GENERIC arena accessor) — the latter
## verifies cross-module generic monomorphization works before the larger cluster moves. Second: the small
## expression-span accessors (`CSpan` + `var_name_span`/`asm_str_span`/`asm_digit`) the raw-asm cluster needs.
(Arg, Decl, Expr, Param, Stmt) := ast
arg_p := ast::arg_p
param_p := ast::param_p
stmt_p := ast::stmt_p
## Compatibility surface for lower_asm: the shared table lives only in lower_layout.
pub asm_digit := fn(c : str) -> i64 { lower_layout::dec_digit_val(c) }

## One name→frame-slot vector's raw storage (base offset + len + cap + arena). Used by the lower's
## SlotEntry / Inst vectors.
pub SVec := struct { base : usize, len : usize, cap : usize, arena : ptr(mut rt::Arena) }

## A typed pointer to arena node `h` (the arena base + the handle offset). The lean replacement for the
## generic `get`/`Handle` allocator surface — a bitcast accessor over the arena base (mirrors
## `parser::node_ptr`). Generic over the node type `T`.
pub node_ptr := fn(T : type, a : rt::Arena, h : usize) -> ptr(mut T) {
  base_int := unchecked bitcast(usize, a.base)
  return unchecked bitcast(ptr(mut T), base_int + h)
}

## A typed pointer to an AST declaration at absolute handle `h`, plus the indexed declaration lookup
## used by every backend. Keeping these beside `node_ptr` gives all emitters one implementation of the
## arena/vector handle recovery; the backend modules remain adapters for target-specific emission.
pub decl_at := fn(T : type, h : usize) -> ptr(T) { return unchecked bitcast(ptr(T), h) }
pub decl_get := fn(decls : ptr(rt::Vec), i : usize) -> ptr(Decl) {
  hh := rt::vec_get(deref(decls), i)
  return decl_at(Decl, hh)
}

## Equality of two source-relative spans. The source pointer arithmetic is intentional (I11/CG-8):
## callers pass parser/lower offsets, including rebased comptime-synthesized spans.
pub streq := fn(src : ptr(u8), a_s : usize, a_n : usize, b_s : usize, b_n : usize) -> bool {
  ## length-first fast reject (most scan comparisons differ in length); equivalent because
  ## spans of different lengths cannot denote the same name. Mirrors driver/lower.
  if a_n != b_n { return false }
  str_at((src + a_s), a_n) == str_at((src + b_s), b_n)
}

## Whether `[ns, ns+nl)` names a module DATA binding: a non-fn, arity-0 kind-0 declaration, the same
## test the twins' `*_global_value` use to find a `.data` label. #1502: aarch64 and riscv64 resolve such
## a name to its label BEFORE a frame slot, and wasm to its `global`, so a declaration of that name inside
## a nested block stores into the module binding, and a read after the block (or in another function)
## answers the dead local. Their statement emitters ask this to fail loud on that declaration instead.
pub names_module_data := fn(decls : ptr(rt::Vec), src : ptr(u8), ns : usize, nl : usize) -> bool {
  cnt := rt::vec_len(deref(decls))
  mut i : usize = 0
  while i < cnt {
    d := deref(decl_get(decls, i))
    if d.is_fn == false and d.kind == lower_layout::DECL_KIND_VALUE and d.arity == 0 and streq(src, d.name_start, d.name_len, ns, nl) { return true }
    i += 1
  }
  false
}

## 0-based index of the PARAM named `[ns, ns+nl)`, or -1 when the supplied arena-linked list does not
## contain it. Native scalar backends pass either the complete parameter list or the value-only tail after
## their existing generic handling; this helper deliberately does not reinterpret or skip type parameters.
pub param_find := fn(params_head : Option(ptr(mut Param)), src : ptr(u8), ns : usize, nl : usize, a : rt::Arena) -> i64 {
  mut p := params_head
  mut idx := 0
  loop {
    match p {
      Some(pq) => {
        pm := deref(param_p(pq))
        if streq(src, pm.ns, pm.nl, ns, nl) { return i64(idx) }
        idx += 1
        p = pm.next
      }
      None => { break }
    }
  }
  return -1
}

## Number of effective runtime-parameter slots in the supplied list. Native backends pass either the
## complete parameter list or the value-only tail after their existing generic handling; that handling
## already removes leading comptime type parameters before this shared count is requested.
pub effective_param_count := fn(params_head : Option(ptr(mut Param)), a : rt::Arena) -> i64 {
  mut p := params_head
  mut k := 0
  loop { match p { Some(pq) => { pm := deref(param_p(pq)) ; k = k + 1 ; p = pm.next }; None => { break } } }
  i64(k)
}

## True when the first declaration assignment for `[ns, ns+nl)` in a statement list initializes an
## `Expr::Slice`; false when the name is absent or has another initializer. This shape-only detector is
## shared by the native and WAT backends; slice typing and emission remain backend-specific.
pub is_slice_local := fn(fn_head : Option(ptr(mut Stmt)), src : ptr(u8), ns : usize, nl : usize, a : rt::Arena) -> bool {
  d : Option(ptr(mut Stmt)) = lower_layout::local_decl_assign(fn_head, src, ns, nl)
  mut r := false
  match d {
    Some(dq) => {
      stmt := deref(stmt_p(Stmt, dq))
      match stmt {
        Stmt::Assign(ans, anl, v, nx) => { if lower_layout::ex_is_slice(v) { r = true } }
        ## #544 stage 1 — a PREDICATE: every other statement form is "not a slice local". This arm kept
        ## its `_` while the scrutinee's type was invisible to the exhaustiveness check (`stmt :=
        ## deref(stmt_p(Stmt, d))`); since #680 deleting it is refused at the `match` line, where the
        ## parent accepted it silently, so the absorbed variants are spelled out (#660).
        Stmt::While | Stmt::FieldAssign | Stmt::Return | Stmt::If | Stmt::Match | Stmt::For
          | Stmt::DerefAssign | Stmt::IndexAssign | Stmt::IndexFieldAssign | Stmt::FieldPathAssign
          | Stmt::Loop | Stmt::Break | Stmt::Continue | Stmt::ExprStmt | Stmt::CompIf | Stmt::CompFor
          | Stmt::CompMatch | Stmt::CompForRange | Stmt::Unchecked | Stmt::AllocWith => {}
      }
    }
    None => {}
  }
  r
}

## Grammar §3.4 / Types §9.4 (#422) — a RANGE SLICE used DIRECTLY as an index base, `xs[lo..hi][i]`.
## `postfix-expr ::= primary { postfix }` lists both `"[" expr "]"` and the range form among the
## postfix ops, so this is ONE primary plus TWO postfix steps and needs no intermediate binding. The
## view it names has no frame home, though, and EVERY arm of each backend's `Expr::Index` chain keys
## on a bare `Var` base, so the shape fell past all of them to that backend's fail-loud default while
## `v := xs[lo..hi]; v[i]` — the same access, one binding later — answered correctly. Two spellings of
## one access disagreeing is the defect; x86_64's recognizer (`src/lower/place.al`) closed its half
## against `emit_arr_slice_pair`, and aarch64 / riscv64 / WAT close theirs against the {ptr, len} their
## OWN slice-binding path already stores.
##
## THE DECISION LIVES HERE ONCE, in two halves, because three emitters must not each grow their own
## copy of it (`scripts/idiom_gate.sh` exists for exactly that class): the SHAPE half below is pure
## AST and identical everywhere, and the CLAIM half is a single boolean rule the three backends feed
## with their own equivalents of the four queries. Only the instruction selection stays backend-local.
##
## The base array's NAME SPAN when `base` is `Slice(<Var>, lo, hi)`, else {0, 0}. A `str` range slice
## (`s[lo..hi][i]`) reaches this too — its base IS a `Var` — and is turned away by the claim rule's
## element tests, which no `str` local answers as a scalar-word array local (#494 keeps that shape).
pub direct_slice_index_array := fn(base : ptr(Expr)) -> CSpan {
  if not lower_layout::ex_is_slice(base) { return CSpan(s = 0, n = 0) }
  sbase := lower_layout::ex_slice_base(base)
  CSpan(s = lower_layout::ex_var_ns(sbase), n = lower_layout::ex_var_nl(sbase))
}

## May the direct range-slice index recognizer CLAIM this base? Narrow BY MEASUREMENT, not by taste —
## every condition here turned away a shape that was measured to be a wrong value or an unreachable
## address if it were let through:
##
##   * `nm.n != 0`          — the slice's own base must be a NAME. A slice of a call result or of a
##                            deeper place has no frame address to advance from.
##   * `base_is_array_local` — a frame ARRAY LOCAL only. A by-reference array PARAM base and an array
##                            GLOBAL base both trap on all three backends even in the BOUND spelling
##                            (measured: 133/133/134 for `takea(a) { v := a[1..3]; v[0] }`), so
##                            claiming them here would invent a lowering the bound path has not got.
##   * `estride == 1`        — a ONE-WORD element. The load below is a single word; a struct/enum
##                            element spans `estride` words and its VALUE is its address, so a word
##                            load would answer word 0 of the element (a wrong scalar).
##   * `not base_is_float`   — the callers that route a float element to the fp register file all key
##                            on a bare `Var` index base, so an `Expr::Slice` base answers "not a
##                            float" to every one of them; pairing a correct address with an integer
##                            load would hand back the raw bit pattern. Float element arrays keep the
##                            trap, as x86_64 keeps their located reject.
##   * `base_located`        — the backend actually resolved the base array to a frame offset (native)
##                            or to its WASM local (WAT). A negative answer is "not found", never 0.
pub direct_slice_index_claim := fn(nm : CSpan, base_is_array_local : bool, estride : i64, base_is_float : bool, base_located : bool) -> bool {
  nm.n != 0 and base_is_array_local and estride == 1 and (not base_is_float) and base_located
}

## `[E; N]` → the static element COUNT N, else 0 (not a fixed-array type, or a non-literal length — a
## `[T; <comptime expr>]` stays 0 so every dependent path falls back to the fail-loud default).
## The scan is shared because the three target backends consume the same source-relative type spans and
## have no backend-specific state in this query.
pub arrty_nel := fn(src : ptr(u8), ts : usize, tl : usize) -> i64 {
  semi := lower_layout::arrty_semi(src, ts, tl)
  if semi == 0 { return 0 }
  mut p := semi + 1
  lim := ts + tl
  mut go := true
  while go and p < lim { c := str_at((src + p), 1) ; if c == " " or c == "\t" { p = p + 1 } else { go = false } }
  mut n := 0
  mut any := false
  mut scan := true
  while scan and p < lim {
    d := lower_layout::dec_digit_val(str_at((src + p), 1))
    if d >= 0 { n = n * 10 + d ; any = true ; p = p + 1 } else { scan = false }
  }
  if not any { return 0 }
  n
}
## `[E; N]` → the ELEMENT type span E (trimmed), else {0,0}. Shared by all three target backends: the
## scan reads only the source-relative type span and `lower_layout::arrty_semi`, so there is no
## backend-specific state in the query — the same reason `arrty_nel` above is shared. It used to be three
## byte-identical copies (`a64_arrty_elem` / `rv_arrty_elem` / `wat_arrty_elem`, 13 lines each), which is
## the `tyname_words` row of the copy census; deleting them closes that family (#529, criterion 2).
pub arrty_elem := fn(src : ptr(u8), ts : usize, tl : usize) -> CSpan {
  mut r := CSpan(s = 0, n = 0)
  semi := lower_layout::arrty_semi(src, ts, tl)
  if semi == 0 { return r }
  mut es := ts + 1
  mut go := true
  while go and es < semi { c := str_at((src + es), 1) ; if c == " " or c == "\t" { es = es + 1 } else { go = false } }
  mut ee := semi
  mut trim := true
  while trim and ee > es { t := str_at((src + ee - 1), 1) ; if t == " " or t == "\t" { ee = ee - 1 } else { trim = false } }
  if ee > es { r = CSpan(s = es, n = ee - es) }
  r
}
## `[T; N]` / a struct / an enum NAME span → the WORD COUNT the type occupies in a frame, 0 for `str`
## and for anything unresolvable. Shared by all three target backends: every callee is a `lower_layout`
## query on the source type span, and the only recursion is into this same function, so there is no
## backend-specific state in the decision — the criterion `docs/ir.md` §2.4 uses for "one decision, not
## four". It was three copies (`a64_` / `rv_` / `wat_tyname_words`, identical modulo the prefix and the
## comments, which never reach the emitted bytes); their element-span callee `*_arrty_elem` was hoisted
## to `arrty_elem` above in the same pass, which is what made this family liftable at all (#529,
## criterion 2, closes the `tyname_words` row of the copy census).
pub tyname_words := fn(src : ptr(u8), ts : usize, tl : usize, a : rt::Arena, decls : ptr(rt::Vec)) -> i64 {
  mut r := 0
  if tl == 0 { return r }
  if lower_layout::struct_decl_of(decls, src, ts, tl) >= 0 {
    if not lower_layout::struct_plain(decls, src, ts, tl) { return r }
    ## CLAYOUT S3(d) — supported standard-byte elements reserve ceil(stride/8) words, while every
    ## other byte-layout shape keeps the existing located fence and every word-tier struct keeps the
    ## historical struct_words answer.
    if lower_layout::std_array_elem_byte_tier(decls, src, ts, tl, a) { r = i64(lower_layout::array_elem_word_reservation(decls, src, ts, tl, a)) ; return r }
    lower_layout::require_no_byte_layout_array_elem(decls, src, ts, tl, a)
    r = i64(lower_layout::struct_words(decls, src, ts, tl, a))
    return r
  }
  if lower_layout::enum_decl_of(decls, src, ts, tl) >= 0 {
    r = 1 + i64(lower_layout::enum_max_arity(decls, src, ts, tl, a))
    return r
  }
  es := arrty_elem(src, ts, tl)
  if es.n != 0 {
    ew := tyname_words(src, es.s, es.n, a, decls)
    nel := arrty_nel(src, ts, tl)
    if ew > 0 { if nel > 0 { r = nel * ew } }
    return r
  }
  if str_at((src + ts), tl) == "str" { return r }
  1
}

## Generic fixed-array parameter length scan for a backend's active substitution span. This is deliberately
## distinct from `arrty_nel`: preserve the existing permissive `;`-scan and digit parsing used by the
## native and WAT generic-parameter bounds paths, including their malformed/non-array fallback behavior.
pub sub_arr_len := fn(src : ptr(u8), ts : usize, tl : usize) -> i64 {
  if str_at((src + ts), 1) != "[" { return 0 }
  mut ndep := 0
  mut nsemi := ts + 1
  mut np := ts + 1
  mut ngo := true
  while ngo and np < ts + tl {
    nc := str_at((src + np), 1)
    if nc == "(" or nc == "[" { ndep = ndep + 1 }
    else if (nc == ")" or nc == "]") and ndep > 0 { ndep = ndep - 1 }
    else if nc == ";" and ndep == 0 { nsemi = np ; ngo = false }
    np = np + 1
  }
  mut nlp := nsemi + 1
  mut nval := 0
  while nlp < ts + tl {
    nbs := bytes(str_at((src + nlp), 1))
    nb := nbs[0]
    if nb >= 48 and nb <= 57 { nval = nval * 10 + i64(nb - 48) }
    nlp = nlp + 1
  }
  nval
}

## Architecture-neutral Expr accessors shared by the scalar backends. Keep the scalar returns separate:
## the frozen seed has a known mis-lowering scar for newly introduced struct return types.
##
## #544 stage 1 — WHY EVERY ACCESSOR BELOW ENDS IN A SPELLED-OUT GROUP ARM RATHER THAN `_ => {}`.
## Each of these is a PREDICATE or a PROJECTION, never an emitter: it asks "is this node an X?" or
## "give me X's k-th span", and for every OTHER `Expr` form the answer is the `false` / `0` /
## null-pointer default the function already initialises. Nothing is emitted for those forms because
## nothing is DECIDED for them here — the caller's own classification chain decides. The reason is
## written once, here, for the whole band: repeating it at each of the twenty arms would say the same
## sentence twenty times and hide the one place it can differ.
##
## The group arm is spelled out so that ADDING an `Expr` variant is a compile error at every one of
## these sites (Control Flow §5.1; the enforcement itself arrived with #557/PR #573). Measured on this
## file: deleting any one of these group arms is refused with `check: type mismatch at line <n> in
## lower_ctx`, 23 sites for 23. Variants are listed in `src/ast.al` declaration order so a reader can
## diff the list against the enum by eye. A new variant belongs in the group arm unless the accessor's
## own question can be true of it — in which case it needs a real arm and a fixture.
pub expr_is_struct_lit := fn(v : ptr(Expr)) -> bool {
  mut r := false
  match deref(v) {
    Expr::StructLit(ss, sn, nf, ah) => { r = true }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call
      | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit
      | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked
      | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => {}
  }
  r
}
pub expr_struct_lit_ns := fn(v : ptr(Expr)) -> usize {
  mut r : usize = 0
  match deref(v) {
    Expr::StructLit(ss, sn, nf, ah) => { r = ss }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call
      | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit
      | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked
      | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => {}
  }
  r
}
pub expr_struct_lit_nl := fn(v : ptr(Expr)) -> usize {
  mut r : usize = 0
  match deref(v) {
    Expr::StructLit(ss, sn, nf, ah) => { r = sn }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call
      | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit
      | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked
      | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => {}
  }
  r
}
pub expr_field_base := fn(e : ptr(Expr)) -> ptr(Expr) {
  mut r : ptr(Expr) = unchecked bitcast(ptr(Expr), 0)
  match deref(e) {
    Expr::Field(fb, ffs, ffl) => { r = fb }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call
      | Expr::StructLit | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit
      | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked
      | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => {}
  }
  r
}
pub expr_field_name_s := fn(e : ptr(Expr)) -> usize {
  mut r : usize = 0
  match deref(e) {
    Expr::Field(fb, ffs, ffl) => { r = ffs }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call
      | Expr::StructLit | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit
      | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked
      | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => {}
  }
  r
}
pub expr_field_name_l := fn(e : ptr(Expr)) -> usize {
  mut r : usize = 0
  match deref(e) {
    Expr::Field(fb, ffs, ffl) => { r = ffl }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call
      | Expr::StructLit | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit
      | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked
      | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => {}
  }
  r
}

## Architecture-neutral Expr enum-literal accessors shared by the scalar backends. Keep the scalar
## returns separate for the frozen-seed-compatible shape used by the neighboring accessors.
## Group arms spelled out per the accessor-band note above (#544 stage 1).
pub expr_is_enum_lit := fn(v : ptr(Expr)) -> bool {
  mut r := false
  match deref(v) {
    Expr::EnumLit(es, en, vs, vn, nf, ah) => { r = true }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call
      | Expr::StructLit | Expr::Field | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit
      | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked
      | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => {}
  }
  r
}
pub expr_enum_lit_ns := fn(v : ptr(Expr)) -> usize {
  mut r : usize = 0
  match deref(v) {
    Expr::EnumLit(es, en, vs, vn, nf, ah) => { r = es }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call
      | Expr::StructLit | Expr::Field | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit
      | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked
      | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => {}
  }
  r
}
pub expr_enum_lit_nl := fn(v : ptr(Expr)) -> usize {
  mut r : usize = 0
  match deref(v) {
    Expr::EnumLit(es, en, vs, vn, nf, ah) => { r = en }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call
      | Expr::StructLit | Expr::Field | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit
      | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked
      | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => {}
  }
  r
}
pub expr_enum_variant_ns := fn(v : ptr(Expr)) -> usize {
  mut r : usize = 0
  match deref(v) {
    Expr::EnumLit(es, en, vs, vn, nf, ah) => { r = vs }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call
      | Expr::StructLit | Expr::Field | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit
      | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked
      | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => {}
  }
  r
}
pub expr_enum_variant_nl := fn(v : ptr(Expr)) -> usize {
  mut r : usize = 0
  match deref(v) {
    Expr::EnumLit(es, en, vs, vn, nf, ah) => { r = vn }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call
      | Expr::StructLit | Expr::Field | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit
      | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked
      | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => {}
  }
  r
}

## Architecture-neutral Expr string-literal accessors shared by the scalar backends. Keep the scalar
## returns separate for the frozen-seed-compatible shape used by the neighboring accessors.
## Group arms spelled out per the accessor-band note above (#544 stage 1).
pub expr_is_str_lit := fn(v : ptr(Expr)) -> bool {
  mut r := false
  match deref(v) {
    Expr::StrLit(ss, sl, lbl, _ps, _pn) => { r = true }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call
      | Expr::StructLit | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::ArrayLit
      | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked
      | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => {}
  }
  r
}
pub expr_str_lit_ns := fn(v : ptr(Expr)) -> usize {
  mut r : usize = 0
  match deref(v) {
    Expr::StrLit(ss, sl, lbl, _ps, _pn) => { r = ss }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call
      | Expr::StructLit | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::ArrayLit
      | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked
      | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => {}
  }
  r
}
pub expr_str_lit_nl := fn(v : ptr(Expr)) -> usize {
  mut r : usize = 0
  match deref(v) {
    Expr::StrLit(ss, sl, lbl, _ps, _pn) => { r = sl }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call
      | Expr::StructLit | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::ArrayLit
      | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked
      | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => {}
  }
  r
}
pub expr_str_lit_label := fn(v : ptr(Expr)) -> usize {
  mut r : usize = 0
  match deref(v) {
    Expr::StrLit(ss, sl, lbl, _ps, _pn) => { r = lbl }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call
      | Expr::StructLit | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::ArrayLit
      | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked
      | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => {}
  }
  r
}

## Architecture-neutral Expr float-literal accessors shared by the scalar backends. Keep the scalar
## returns separate for the frozen-seed-compatible shape used by the neighboring accessors.
## Group arms spelled out per the accessor-band note above (#544 stage 1).
pub expr_is_float_lit := fn(v : ptr(Expr)) -> bool {
  mut r := false
  match deref(v) {
    Expr::FloatLit(fs, fl) => { r = true }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call
      | Expr::StructLit | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit
      | Expr::ArrayLit | Expr::Index | Expr::Try | Expr::Slice | Expr::CompField | Expr::Unchecked
      | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => {}
  }
  r
}
pub expr_float_lit_ns := fn(v : ptr(Expr)) -> usize {
  mut r : usize = 0
  match deref(v) {
    Expr::FloatLit(fs, fl) => { r = fs }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call
      | Expr::StructLit | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit
      | Expr::ArrayLit | Expr::Index | Expr::Try | Expr::Slice | Expr::CompField | Expr::Unchecked
      | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => {}
  }
  r
}
pub expr_float_lit_nl := fn(v : ptr(Expr)) -> usize {
  mut r : usize = 0
  match deref(v) {
    Expr::FloatLit(fs, fl) => { r = fl }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call
      | Expr::StructLit | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit
      | Expr::ArrayLit | Expr::Index | Expr::Try | Expr::Slice | Expr::CompField | Expr::Unchecked
      | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => {}
  }
  r
}

## Architecture-neutral Expr::Call callee-name span projections shared by the scalar backends. Keep
## the scalar returns separate for the frozen-seed-compatible shape used by the neighboring accessors.
## Group arms spelled out per the accessor-band note above (#544 stage 1).
pub expr_call_name_ns := fn(v : ptr(Expr)) -> usize {
  mut r : usize = 0
  match deref(v) {
    Expr::Call(cs, cl, n, ah) => { r = cs }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::StructLit
      | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit
      | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked
      | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => {}
  }
  r
}
pub expr_call_name_nl := fn(v : ptr(Expr)) -> usize {
  mut r : usize = 0
  match deref(v) {
    Expr::Call(cs, cl, n, ah) => { r = cl }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::StructLit
      | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit
      | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked
      | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => {}
  }
  r
}

## The name span of a `Var` (0/0 if not a `Var`); the inner content span of a `StrLit` (`asm_str_span`);
## a single decimal digit's value (`asm_digit`) — small standalone accessors shared by the raw-asm cluster.
## Both spans are PROJECTIONS in the sense of the accessor-band note above: the empty span IS the
## "not that form" answer, and `lower_asm` reads `.n != 0` as exactly that. Their group arms are
## spelled out for the same reason and carry the same rule for a new `Expr` variant.
pub CSpan := struct { s : usize, n : usize }

## ── ONE source-span scan for THREE emitters: aarch64, riscv64, wasm (docs/ir.md §2.4, criterion 2) ──
## x86_64 is NOT covered and must not be read as covered. `lower.al:6273` holds its own copy of this
## scan under the name `slice_ann_elem_span` (same `(src, s, n)` shape as `slice_elem_span` below), and
## it is NOT identical: it carries an extra variadic branch that recovers the element type of
## `name : ...T` and returns its span where this scan returns {0,0}. Its helpers `ptr_scan_has`
## (`lower.al:12496`) and `ptr_scan_ws` (`lower.al:12501`) ARE byte-identical to `slice_scan_has` /
## `slice_scan_ws` below. `scripts/copy_lift.py` cannot see any of this: `BACKENDS` excludes `lower.al`,
## and its `if shared: continue` fires because SOME definition of the bare name exists — so the census
## reports these families closed while a fourth, semantically different copy stands in x86_64. A census
## that reports a family closed because a name resolves somewhere is not a census of copies; the next
## agent must read this note, not the census line.
## #1077 renamed this x86_64 copy from `slice_param_elem_span` to `slice_ann_elem_span`, because two
## different functions — this source-text scanner and the parameter-list walker at `lower_ctx.al:582` —
## answered to one bare name. The rename fixes the collision and NOTHING ELSE: the census keyed on the
## bare name, so its family count fell 14 -> 13 and this copy is now invisible to it under a name the
## census does not track. That dropped line is NOT coverage gained and must not be reported as such.
## The open work is still exactly the sentence above: x86_64 has a superset copy, and merging it means
## giving this scan the variadic branch without changing what the three twins answer today.
## `*_slice_elem_span` existed three times — aarch64.al:796, riscv64.al:502, wat.al:2022 — byte-identical
## except for which of three globals held the source length, and its helpers `*_slice_scan_has` /
## `*_slice_scan_ws` were byte-identical outright, reading no backend state and calling only `str_at`. The
## three globals (`A64_SRC_N`, `RV_SRC_N`, `WAT_SRC_N`) were each assigned the SAME value: all three
## emitters are called from one driver site (`driver.al:6780, :6789, :6799`) with the same `strbuf::buf_len(bld)`.
## One fact wore three names, and one algorithm wore three bodies.
## Threading the length instead of sharing it is NOT the fix: measured with this gate's own brace-balanced
## parse, the caller closure of `*_slice_elem_span` is **230 functions** across the three emitters, seven
## levels deep, of which three carry `src_n` today. A change that size, unverifiable on a host that cannot
## run the seed, is how a silently wrong result gets in.
## The bound is therefore read from `ast::src_extent()` — the source length the driver ALREADY publishes
## with that SAME expression at the driver's pipeline sites (`ast::set_src_extent`: driver.al:2974, :3066,
## :5126, :6605, :7003, :7333, plus two over `src.len` at :2863 and :7739) and read by six bounded scans already
## in `ast.al` (:77/:107/:143/:193/:214/:221). So this adds no state at all: the duplicated decision was
## the plumbing around a fact the shared module already held. None of those eight sites was the emission
## dispatch, which is precisely why the publish is repeated there (beside `ir::set_source_map`): the bound
## must be the buffer being emitted, not the last one published.
## Is `want` present at offset `p`, bounded by `end`?
pub slice_scan_has := fn(src : ptr(u8), end : usize, p : usize, want : str) -> bool {
  if p > end { return false }
  if want.len > end - p { return false }
  str_at((src + p), want.len) == want
}

## Is the byte at `p` whitespace?
pub slice_scan_ws := fn(src : ptr(u8), end : usize, p : usize) -> bool {
  if p >= end { return false }
  c := str_at((src + p), 1)
  c == " " or c == "\n" or c == "\t" or c == "\r"
}

## The element-type span of a `Slice(T)` annotation, or {0,0}. One algorithm for the three twin
## emitters (x86_64 keeps its own, with a variadic case — see the band header above); the
## bound is `ast::src_extent()`, no longer a per-target copy of the same number. Transcribed from the
## three deleted copies, which were identical apart from the callee prefix and the global name.
pub slice_elem_span := fn(src : ptr(u8), s : usize, n : usize) -> CSpan {
  mut p := s + n
  end := ast::src_extent()
  while p < end and slice_scan_ws(src, end, p) { p = p + 1 }
  if slice_scan_has(src, end, p, ":") == false { return CSpan(s = 0, n = 0) }
  p = p + 1
  while p < end and slice_scan_ws(src, end, p) { p = p + 1 }
  if slice_scan_has(src, end, p, "Slice(") == false { return CSpan(s = 0, n = 0) }
  es := p + 6
  mut ee := es
  while ee < end {
    if str_at((src + ee), 1) == ")" { break }
    ee = ee + 1
  }
  if ee >= end { return CSpan(s = 0, n = 0) }
  if ee == es { return CSpan(s = 0, n = 0) }
  CSpan(s = es, n = ee - es)
}

## ── The members the enclosing `comptime for` loops are at (Comptime §8.3) ───────────────────────────
##
## `comptime for f in typeinfo(X).<members>` emits its body once per member with `f` bound to that member.
## Loops nest, so the bindings are a list of frames, innermost first: a loop enters a frame per member and
## leaves it after the body, and a read of `f.name` / `f.type` / `f.offset` / `v.(f)` finds ITS loop by the
## variable's name. The x86_64 lowering and the three twin emitters read this one list. Each kept a single
## slot before, which an inner loop overwrote: an outer variable read inside it had no binding (#2371).
##
## A frame lives in the loop that enters it (`emit_st_comp_for` and its twins), like sema's `CfMember`.
## `named` tells a struct field or an enum variant, which has a name, from a tuple component or an array
## element, which has only its ordinal `k`. `[ts, ts+tl)` is the member's type in this instance and
## `[cs, cs+cl)` the type the loop iterates, both already concrete.
pub CtMember := struct {
  vs : usize, vl : usize, named : bool, ns : usize, nl : usize, k : usize,
  ts : usize, tl : usize, cs : usize, cl : usize, up : Option(ptr(CtMember)),
}
mut CT_MEMBERS : Option(ptr(CtMember)) = Option.None
## The innermost frame, for a loop to link its own frames to and to restore when it is done.
pub ct_members_top := fn() -> Option(ptr(CtMember)) { CT_MEMBERS }
pub ct_members_set := fn(m : Option(ptr(CtMember))) { CT_MEMBERS = m }
pub ct_mem_p := fn(p : ptr(CtMember)) -> ptr(CtMember) { p }
## The member the loop variable `[s, s+n)` is bound to; `None` when no enclosing loop binds that name.
pub ct_member_of := fn(src : ptr(u8), s : usize, n : usize) -> Option(ptr(CtMember)) {
  if n == 0 { return Option(ptr(CtMember)).None }
  mut c : Option(ptr(CtMember)) = CT_MEMBERS
  loop {
    match c {
      Some(q) => {
        m := deref(ct_mem_p(q))
        if streq(src, m.vs, m.vl, s, n) { return c }
        c = m.up
      }
      None => { break }
    }
  }
  Option(ptr(CtMember)).None
}
## The member the bare variable `e` is bound to: the `f` of a projection `v.(f)`.
pub ct_member_of_var := fn(e : ptr(Expr), src : ptr(u8)) -> Option(ptr(CtMember)) {
  vn := var_name_span(e)
  ct_member_of(src, vn.s, vn.n)
}
## The name of the field or variant the variable `[s, s+n)` is bound to; empty for any other name, and for
## a tuple component or an array element, which have no name.
pub ct_member_named := fn(src : ptr(u8), s : usize, n : usize) -> CSpan {
  m := ct_member_of(src, s, n)
  match m { Some(q) => { d := deref(ct_mem_p(q)); CSpan(s = d.ns, n = d.nl) }; None => { CSpan(s = 0, n = 0) } }
}
## The member `f` of a descriptor read `f.<part>` where `f` is a loop variable; `None` for any other read.
pub ct_member_read := fn(e : ptr(Expr), src : ptr(u8), part : str) -> Option(ptr(CtMember)) {
  match deref(e) {
    Expr::Field(base, fs, fl) => {
      if str_at((src + fs), fl) != part { return Option(ptr(CtMember)).None }
      vn := var_name_span(base)
      return ct_member_of(src, vn.s, vn.n)
    }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call
      | Expr::StructLit | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit
      | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked
      | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => { return Option(ptr(CtMember)).None }
  }
}
## Is `e` the read `f.name` of an enclosing loop's variable? The slot collection asks this: it walks a
## loop's body once, before any member is known, and needs only that the value is a `str`.
pub ct_name_read := fn(e : ptr(Expr), src : ptr(u8)) -> bool {
  m := ct_member_read(e, src, "name")
  match m { Some(_q) => { true }; None => { false } }
}
## `f.type` in a type position: the member's type; an empty span when `e` is not that read.
pub ct_member_type := fn(e : ptr(Expr), src : ptr(u8)) -> CSpan {
  m := ct_member_read(e, src, "type")
  match m { Some(q) => { d := deref(ct_mem_p(q)); CSpan(s = d.ts, n = d.tl) }; None => { CSpan(s = 0, n = 0) } }
}
## The type of a projection `v.(f)` over a loop variable: the member's; an empty span for any other `e`.
pub ct_projection_type := fn(e : ptr(Expr), src : ptr(u8)) -> CSpan {
  match deref(e) {
    Expr::CompField(base, idx) => {
      m := ct_member_of_var(idx, src)
      match m { Some(q) => { d := deref(ct_mem_p(q)); return CSpan(s = d.ts, n = d.tl) }; None => { return CSpan(s = 0, n = 0) } }
    }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call
      | Expr::StructLit | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit
      | Expr::ArrayLit | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::Unchecked
      | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => { return CSpan(s = 0, n = 0) }
  }
}
## `f.name`: the field's or variant's name; an empty span when `e` is not that read, or the member has none.
pub ct_member_name := fn(e : ptr(Expr), src : ptr(u8)) -> CSpan {
  m := ct_member_read(e, src, "name")
  match m { Some(q) => { d := deref(ct_mem_p(q)); CSpan(s = d.ns, n = d.nl) }; None => { CSpan(s = 0, n = 0) } }
}
## ── The bindings of the `comptime match typeinfo(X)` arms being emitted (Comptime §8.2) ─────────────
##
## A pattern binding of such an arm is a comptime value: `under` in `Brand(under, _)` is a type and `k` in
## `Scalar(b, k)` a `ScalarKind`. An arm enters one frame for the binding that has a comptime reading and
## leaves it after its body. `[ts, ts+tl)` is the bound type; for a kind, the scalar type the kind is of.
## A lone binding (`Brand(b)`, `Scalar(s)`) names the case's whole descriptor (`b.underlying`, `s.kind`),
## as the specification writes it.
pub CtBindSort := enum { BTy, BKind, BDesc }
pub CtBound := struct { ns : usize, nl : usize, sort : CtBindSort, ts : usize, tl : usize, up : Option(ptr(CtBound)) }
mut CT_BOUND : Option(ptr(CtBound)) = Option.None
pub ct_bound_top := fn() -> Option(ptr(CtBound)) { CT_BOUND }
pub ct_bound_set := fn(b : Option(ptr(CtBound))) { CT_BOUND = b }
ct_bound_p := fn(p : ptr(CtBound)) -> ptr(CtBound) { p }
## Is `[s, s+n)` the read of a type (`kind == false`) or of a scalar kind out of the binding `b`?
ct_bound_reads := fn(b : ptr(CtBound), src : ptr(u8), s : usize, n : usize, kind : bool) -> bool {
  d := deref(b)
  so : CtBindSort = d.sort
  match so {
    CtBindSort::BTy => { return not kind and streq(src, d.ns, d.nl, s, n) }
    CtBindSort::BKind => { return kind and streq(src, d.ns, d.nl, s, n) }
    CtBindSort::BDesc => {
      if n <= d.nl + 1 or not streq(src, d.ns, d.nl, s, d.nl) { return false }
      if str_at((src + s + d.nl), 1) != "." { return false }
      part := str_at((src + s + d.nl + 1), n - d.nl - 1)
      if kind { return part == "kind" }
      return part == "underlying" or part == "elem" or part == "pointee"
    }
  }
}
## The type an enclosing arm's binding gives the spelling `[s, s+n)`; empty when none does. With `kind`,
## the scalar type whose `ScalarKind` the spelling names.
pub ct_bound_type := fn(src : ptr(u8), s : usize, n : usize, kind : bool) -> CSpan {
  mut c : Option(ptr(CtBound)) = CT_BOUND
  loop {
    match c {
      Some(q) => {
        if ct_bound_reads(q, src, s, n, kind) { b := deref(ct_bound_p(q)); return CSpan(s = b.ts, n = b.tl) }
        b := deref(ct_bound_p(q))
        c = b.up
      }
      None => { break }
    }
  }
  CSpan(s = 0, n = 0)
}
## The type a source-scanned type argument `[s, s+n)` spells: `f.type` over a loop variable is the
## member's type, an arm's type binding is the type it is bound to, any other spelling itself. The header
## of a nested loop is read from the source, not the AST (`compfor_iter_arg`, `typeinfo_arg_span`), so
## `typeinfo(f.type)` there is this text.
pub ct_type_text := fn(src : ptr(u8), s : usize, n : usize) -> CSpan {
  if n > 5 and str_at((src + s + n - 5), 5) == ".type" {
    m := ct_member_of(src, s, n - 5)
    match m { Some(q) => { d := deref(ct_mem_p(q)); return CSpan(s = d.ts, n = d.tl) }; None => {} }
  }
  b := ct_bound_type(src, s, n, false)
  if b.n != 0 { return b }
  CSpan(s = s, n = n)
}

## The element-type span of the parameter named `ns/nl`, if it is a `Slice(T)`. One walk for the three
## twin emitters (x86_64's `lower.al:6273` scans spans, not a parameter list, and adds a variadic case):
## the three twins' copies were byte-identical once `slice_elem_span` was shared — same body,
## same callee — which is what made this family liftable and the `liftable=0` ratchet demand its deletion.
## `streq` is defined in this module (:41) and `param_p` aliased here (:13), so the walk is self-contained.
pub slice_param_elem_span := fn(params_head : Option(ptr(mut Param)), src : ptr(u8), ns : usize, nl : usize) -> CSpan {
  mut p := params_head
  mut r := CSpan(s = 0, n = 0)
  loop {
    match p {
      Some(pq) => {
        pm := deref(param_p(pq))
        if streq(src, pm.ns, pm.nl, ns, nl) { r = slice_elem_span(src, pm.ns, pm.nl) }
        p = pm.next
      }
      None => { break }
    }
  }
  r
}

## Recover the balanced source argument of a `typeinfo(...)` range bound. The parser's compact
## `CompFor` node does not retain that argument, so callers provide the outer member span and the
## active generic substitutions explicitly. Keep this source-only scan independent of backend state,
## AST declarations, and `base` lowering context; a malformed or empty argument is `{0, 0}`.
pub typeinfo_arg_span := fn(src : ptr(u8), field_s : usize, generic1_s : usize, generic1_n : usize, instance1_s : usize, instance1_n : usize, generic2_s : usize, generic2_n : usize, instance2_s : usize, instance2_n : usize, generic3_s : usize, generic3_n : usize, instance3_s : usize, instance3_n : usize) -> CSpan {
  mut r := CSpan(s = 0, n = 0)
  mut q := field_s
  mut open : usize = 0
  mut found := false
  while q > 0 and not found {
    q = q - 1
    if q + 9 <= field_s and str_at((src + q), 9) == "typeinfo(" { open = q + 9 ; found = true }
  }
  if found {
    mut p := open
    mut depth := 1
    mut brackets := 0
    mut malformed := false
    while p < field_s and depth != 0 and not malformed {
      c := str_at((src + p), 1)
      if c == "(" { depth = depth + 1 }
      else if c == ")" { depth = depth - 1 }
      else if c == "[" { brackets = brackets + 1 }
      else if c == "]" {
        if brackets == 0 { malformed = true } else { brackets = brackets - 1 }
      }
      if depth != 0 { p = p + 1 }
    }
    if depth == 0 and brackets == 0 and not malformed {
      mut s := open
      mut n := p - open
      while n != 0 and (str_at((src + s), 1) == " " or str_at((src + s), 1) == "\n" or str_at((src + s), 1) == "\t") { s = s + 1 ; n = n - 1 }
      while n != 0 and (str_at((src + s + n - 1), 1) == " " or str_at((src + s + n - 1), 1) == "\n" or str_at((src + s + n - 1), 1) == "\t") { n = n - 1 }
      if n != 0 {
        mt := ct_type_text(src, s, n)
        s = mt.s
        n = mt.n
        if generic1_n != 0 and streq(src, s, n, generic1_s, generic1_n) { s = instance1_s ; n = instance1_n }
        else if generic2_n != 0 and streq(src, s, n, generic2_s, generic2_n) { s = instance2_s ; n = instance2_n }
        else if generic3_n != 0 and streq(src, s, n, generic3_s, generic3_n) { s = instance3_s ; n = instance3_n }
        r = CSpan(s = s, n = n)
      }
    }
  }
  r
}

## The shared native entry point for a `: T` annotation span. Keep the existing three-argument contract
## at backend call sites; the implementation carries the native whitespace policy explicitly so this
## source scan cannot be mistaken for the distinct AST/WAT annotation contracts by the idiom gate.
pub ann_span := fn(src : ptr(u8), ns : usize, nl : usize) -> CSpan {
  scan_ann_span(src, ns, nl, false)
}

## Scan a declaration annotation. `allow_newline` is false for the native backend contract: only
## horizontal whitespace surrounds the name/type boundary and the returned span. The extra policy
## parameter is deliberate; `ast::local_type_span` and `wat_ann_span` retain their own contracts.
scan_ann_span := fn(src : ptr(u8), ns : usize, nl : usize, allow_newline : bool) -> CSpan {
  mut p := ns + nl
  lim := p + 512
  mut go := true
  while go { c := str_at((src + p), 1) ; if c == " " or c == "\t" or c == "\r" or (allow_newline and c == "\n") { p = p + 1 } else { go = false } }
  if str_at((src + p), 1) != ":" { return CSpan(s = 0, n = 0) }
  p = p + 1
  go = true
  while go { c := str_at((src + p), 1) ; if c == " " or c == "\t" or c == "\r" or (allow_newline and c == "\n") { p = p + 1 } else { go = false } }
  if str_at((src + p), 1) == "=" { return CSpan(s = 0, n = 0) }
  ts := p
  mut depth := 0
  mut term := false
  while p < lim and (not term) {
    c := str_at((src + p), 1)
    if c == "(" or c == "[" { depth = depth + 1 }
    if c == ")" or c == "]" { if depth > 0 { depth = depth - 1 } }
    stop := depth == 0 and (c == "=" or c == "\n" or c == ";" or c == "}")
    if stop { term = true } else { p = p + 1 }
  }
  if not term { return CSpan(s = 0, n = 0) }
  mut te := p
  mut trim := true
  while trim and te > ts {
    t := str_at((src + te - 1), 1)
    if t == " " or t == "\t" or t == "\r" or (allow_newline and t == "\n") { te = te - 1 } else { trim = false }
  }
  if te <= ts { return CSpan(s = 0, n = 0) }
  CSpan(s = ts, n = te - ts)
}

pub var_name_span := fn(e : ptr(Expr)) -> CSpan {
  mut res := CSpan(s = 0, n = 0)
  match deref(e) {
    Expr::Var(s, n) => { res = CSpan(s = s, n = n) }
    Expr::Num | Expr::BoolLit | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit
      | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit
      | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked
      | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => {}
  }
  res
}
pub asm_str_span := fn(e : ptr(Expr)) -> CSpan {
  mut res := CSpan(s = 0, n = 0)
  match deref(e) {
    Expr::StrLit(s, n, lbl, _ps, _pn) => { res = CSpan(s = s, n = n) }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call
      | Expr::StructLit | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::ArrayLit
      | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked
      | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => {}
  }
  res
}
## The integer value of an `Expr::Num`/`BoolLit` (else 0); the i-th arg expr of an arg list (0-based,
## null Expr ptr if absent) — small shared accessors (moved from lower.al, §6 decomposition).
##
## `num_lit_value` used to be the ONE accessor in this file whose "not that form" answer was NOT
## distinguishable from a real answer: `0` was both "not a literal" and the literal zero. That is a
## measured wrong value, not a hypothetical — `movq(rbx, 0 - 1)` in a raw-asm body emitted
## `movq $0, %rbx` with rc 0 from both `check` and `build` (#659, with the GAS and the four-form
## table), because both raw-asm operand readers commit to the immediate path first and then ask for a
## value the accessor could not refuse to give.
##
## So the DECISION now lives once, in `num_lit`, and it CAN refuse: `ok` says whether `e` is an
## integer/bool literal at all, `v` carries the value when it is. `num_lit_value` stays exactly as it
## was for the fifteen call sites that pass a compiler-synthesized tuple-component index (a `Num` by
## construction, so the `ok` half would be dead weight at every one of them) — it is now a one-line
## projection of `num_lit`, so there is still only ONE list of Expr forms to keep correct. The raw-asm
## readers in `lower_asm` ask `num_lit` and refuse when it says no.
pub NumLit := struct { ok : bool, v : i64 }
pub num_lit := fn(e : ptr(Expr)) -> NumLit {
  mut res := NumLit(ok = false, v = 0)
  match deref(e) {
    Expr::Num(v, s, n) => { res = NumLit(ok = true, v = i64(v)) }
    Expr::BoolLit(v) => { res = NumLit(ok = true, v = i64(v)) }
    Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit | Expr::Field
      | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index
      | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda
      | Expr::FnRef | Expr::Bitcast | Expr::Loop => {}
  }
  res
}
pub num_lit_value := fn(e : ptr(Expr)) -> i64 {
  nl := num_lit(e)
  nl.v
}
pub arg_expr_at := fn(head : Option(ptr(mut Arg)), i : usize, a : rt::Arena) -> ptr(Expr) {
  mut g : Option(ptr(mut Arg)) = head
  mut k : usize = 0
  mut res := 0
  loop {
    match g {
      Some(gq) => {
        ga := deref(arg_p(gq))
        if k == i { res = unchecked bitcast(usize, ga.e) }
        k += 1
        g = ga.next
      }
      None => { break }
    }
  }
  unchecked bitcast(ptr(Expr), res)
}

## The per-function lowering context (frame slots, return convention, control-flow targets, generic
## type-params, scratch bases). Shared by every emit fn (93 take `ptr(LCtx)`); lives in the base module so
## cluster submodules (lower_asm, …) can take a `ptr(LCtx)` param without importing lower.al (§6).
pub LCtx := struct {
  src : ptr(u8),
  slots : ptr(SVec),
  decls : ptr(rt::Vec),
  ## the AST arena as a POINTER (not a `rt::Arena` value field — see the PCtx note); read sites
  ## use `deref(cx.mar)` where a `rt::Arena` value is wanted.
  mar : ptr(mut rt::Arena),
  epi : usize,
  ret_enum : bool,
  ## true when the enclosing fn returns a 2-WORD STRUCT — delivered via the same two-register
  ## convention as an enum (field 0 in %rax, field 1 in %rdx). Larger structs need sret (deferred).
  ret_struct : bool,
  ## true when the enclosing fn returns a TUPLE `(…)` — delivered via the same register convention as
  ## a small struct (component k → %rax/%rdx/%rcx/…). Disjoint from ret_struct (a tuple has no Decl).
  ret_tuple : bool,
  ## true when the enclosing fn returns a `str` — delivered ptr/%rax, len/%rdx (the str dual of ret_struct).
  ret_str : bool,
  ## true when the enclosing fn returns an `f64`/`f32` — the return value is delivered in %xmm0 (the
  ## SSE return register): after the scalar value lands in %rax, `movq %rax, %xmm0` before the epilogue.
  ret_float : bool,
  ## the enclosing fn's RETURN-type name span (the struct's span when `ret_struct`). Lets a
  ## `return deref(p)` deref-COPY the right number of pointee words even when `p` is a
  ## ptr-to-struct LOCAL (slot ek 0, born of a `bitcast(ptr(S), …)` whose target type the parser
  ## discards) and so carries no struct span of its own — the return type is the source of truth.
  ret_ss : usize,
  ret_sl : usize,
  tslot : i64,
  ## STRING tier — the base frame-slot offset of a pool of 2-word str-MATERIALIZATION temp
  ## blocks (a str LITERAL passed as a call argument has no frame home, so it is materialized
  ## into one of these blocks and passed BY REFERENCE — see `emit_arg` / `str_arg_tmp_off`).
  ## The pool holds `max_str_lit_args` blocks (the max str-literal-argument count of any single
  ## call in the function body, from `scan_str_arg_temps`); -1 = no str-literal arg in this fn.
  str_tmp : i64,
  ## AGGREGATE-ARG tier — the base frame-slot offset of a temp block for materializing a
  ## struct/enum CONSTRUCTOR passed as a call argument (a non-place ctor has no frame home, so it
  ## is built into this block and passed BY REFERENCE, like a str literal). Sized to the widest
  ## single struct/enum-ctor argument in the function body (`scan_agg_arg_words`); -1 = none.
  ## (Handles one ctor arg per call — the common pass shape; reused across calls.)
  agg_tmp : i64,
  ## INLINE tier — the base frame-slot offset of the scratch region for expanding an `@inline` call at
  ## the call site (§3.1/§3.5): the callee's params (and later body-locals) are bound into this region,
  ## aliased by name for the body emit, then the body is emitted inline. Sized to the widest `@inline`
  ## callee used in the body (`inline_frame_need_*`). -1 when this fn makes NO `@inline` call (so a
  ## call-free fn reserves nothing → its frame is byte-identical → the mechanism is fixpoint-neutral).
  inl_tmp : i64,
  ## MODULE tier: the source span of the enclosing function's module — so an unqualified
  ## (same-module) `Call` mangles its callee to `<this-module>__callee` (a qualified `mod::f`
  ## call carries its own head and ignores this).
  mod_s : usize, mod_l : usize,
  ## CONTROL FLOW: the done-label of the nearest enclosing `loop`/`while`, the `break` target.
  ## -1 = no enclosing loop. The `while`/`loop` emitters save the old value, set their own
  ## done-label, emit the body, then restore — so a `break` inside a nested loop exits the
  ## innermost one and an outer-loop `break` after the inner loop still targets the outer.
  brk : i64,
  ## CONTROL FLOW: the CONTINUE target of the nearest enclosing loop, the `continue` jump label.
  ## -1 = no enclosing loop. Set by each loop emitter (a `while`'s guard, a `loop`'s top, a `for`'s
  ## increment label) and saved/restored around the body exactly like `brk`, so a nested-loop
  ## `continue` re-iterates the innermost loop.
  cont : i64,
  ## GENERICS: the enclosing fn's type-parameter name span (`gp_s`/`gp_l`, 0/0 if not generic)
  ## and, when emitting a monomorphization INSTANCE, the concrete type-argument span
  ## (`it_s`/`it_l`, 0/0 otherwise). `size(T)` resolves T to the concrete type via these (so the
  ## element STRIDE of a generic container `Vec(T)` is the real `size` of the instance's type).
  gp_s : usize, gp_l : usize,
  it_s : usize, it_l : usize,
  ## SECOND type-parameter (2-type-param generic `map(T, U, …)`): name span + instance concrete type.
  gp2_s : usize, gp2_l : usize,
  it2_s : usize, it2_l : usize,
  ## THIRD type-parameter (3-type-param generic `Result::map(T, E, U, …)`): name span + instance type.
  gp3_s : usize, gp3_l : usize,
  it3_s : usize, it3_l : usize,
  ## COMPTIME enum-arm PAYLOAD binding: inside a `match` arm, `cf_pay` names the (single) payload
  ## binding and `cf_pay_ty` its type. A generic call `g(cf_pay)` (derive's `hash(p)` — an IMPLICIT
  ## type-arg: the payload's own type) then routes to `g__<cf_pay_ty>` with the payload as the value
  ## arg (no erasure). cf_pay_l == 0 outside a single-binding arm body.
  cf_pay_s : usize, cf_pay_l : usize,
  cf_pay_ty_s : usize, cf_pay_ty_l : usize,
  ## The current variant name while emitting a comptime-for-variant arm's body — a nested `T.(v)`
  ## comptime-variant PATTERN (`wild == 3`) inside the body resolves to this. 0/0 when not in one.
  cf_curvar_s : usize, cf_curvar_l : usize,
  ## The comptime-for-VARIANT loop-var NAME (`var` in `comptime for var in typeinfo(T).variants`),
  ## captured from the `wild==2` template arm before `expand_variant_arms` overwrites `vs/vl` with
  ## each variant's own name. During a variant-arm body a `<var>.name` read (`display`'s enum arm)
  ## resolves to the CURRENT variant name (`cf_curvar_*`); a `comptime match <var>.payload` folds on
  ## the current variant's arity. 0/0 outside a comptime-for-variant unroll.
  cf_vloop_s : usize, cf_vloop_l : usize,
  ## COMPTIME VARIADIC pack (Functions §7.1): while expanding a `fn(…, p : ...)` call, `pack_args` is the
  ## Arg-list handle of the first TRAILING (pack) argument (0 = empty pack / not in a variadic body). The
  ## body's `comptime for v in p` is a `CompForRange` with a NULL hi (pack mode); its unroll walks
  ## `pack_args`, binding `v` to each pack argument in turn.
  pack_args : Option(ptr(mut Arg)),
  ## AGGREGATE-VALUE call-arg temp pool (Functions §4 ABI) — a bump allocator. `agg_next` is the next
  ## free slot (starts at the pool base = `agg_tmp`); each aggregate-value arg materialized by `emit_arg`
  ## takes a distinct `agg_w`-word slice and advances `agg_next`, so N such args in one call get N
  ## distinct blocks (no aliasing). `emit_call_args` save/restores `agg_next` around a call's args, so a
  ## nested call's args stack ABOVE the enclosing call's live args. `agg_peak` is the pool's HIGH-WATER
  ## mark: one past the highest slot any block has taken so far. It is a measurement, not a limit
  ## (#772, #801): the pool has no capacity to overflow. After the body, `emit_fn` compares it with the
  ## words it reserved and, if the blocks went past them, emits the function again with the pool widened
  ## to exactly what this emission took (`AggPoolFit`).
  agg_next : i64, agg_peak : i64, agg_w : i64,
  ## MIXED-KIND tuple component layout (§4). A tuple is stored at CUMULATIVE offsets, but the array
  ## read model uses a UNIFORM element type+stride (the FIRST component) — wrong when a later component
  ## has a different kind/width (e.g. `(u64, Pt)`, `t.1.x` misreads). `tcomps` is a side-table of
  ## per-component entries for MIXED tuple LOCALS, populated by a body walk in `emit_fn`, each encoded in
  ## a `SlotEntry`: `ns` = the tuple's base slot offset, `nl` = component INDEX, `sns`/`snl` = the
  ## component's struct/enum TYPE span (0/0 = scalar), `off` = its CUMULATIVE word offset, `eek` = kind
  ## (2 struct / 3 enum / 0 scalar). The `t.N` read consults it so element N uses its OWN type + offset.
  tcomps : ptr(SVec),
  ## TAIL-VALUE position: true while emitting a statement list whose LAST statement produces the
  ## fn's RETURN value — a value-returning fn whose body ends in a braced `match` (the lean parser
  ## has no expression-`match`, so `*_info`/`enum_lit_info`/… that `return` a struct via bare arms
  ## flow their value through here). Set once by `emit_fn`; a directly-tail `match`/`if` inherits it
  ## (its arms/branches are emitted with the same `cx`), so the arm's trailing `ExprStmt` delivers
  ## via `emit_return_value` instead of being discarded. Carried in the ctx (NOT an `emit_stmts`
  ## parameter) to preserve the documented 4-param arg-register budget.
  tail : bool,
  ## the decl index of the call currently being lowered (set by the `Expr::Call` arms right before
  ## `emit_call_args`, read back into a LOCAL at its top) — so `emit_call_args` knows the callee and
  ## can pass an out-scalar argument BY ADDRESS (`callee_out_scalar`). Carried in the ctx rather than
  ## as a 7th `emit_call_args` parameter: a 7th param would push the threaded `in out nl` counter
  ## PAST the argument registers, which the Stage-0 seed cannot lower (in-out scalars must be a
  ## register arg). -1 = unknown / not in a call.
  call_cidx : i64,
  ## NESTED-MATCH SCRATCH DEPTH: a `match` on a by-ref / call-result enum materializes the scrutinee
  ## into the frame scratch region at base `tslot`; a match NESTED inside such an arm's body must not
  ## clobber the outer scrutinee's words (whose payload the outer arm's binding still aliases). So the
  ## materialization base is `tslot + mdepth * swidth`: `mdepth` is bumped around each match arm body,
  ## `swidth` is one level's width (`1 + widest enum payload`). The scratch region is reserved for
  ## `max_match_depth` levels. mdepth == 0 at top level → byte-identical for single (un-nested) matches.
  mdepth : usize, swidth : usize,
  ## SRET (struct return >7 words — too wide for the %rax..%r11 register-return convention). When the
  ## enclosing fn is sret, the caller passes a HIDDEN result-pointer as arg 0 (%rdi) and the real
  ## params shift to %rsi..; `ret_sret` gates the prologue's %rdi-save + param shift and the return's
  ## write-through-pointer. `sret_slot` is the frame slot holding the saved result pointer (-1 = not
  ## sret). `sret_call` is the frame slot whose ADDRESS to pass as the hidden %rdi for the CALL being
  ## lowered right now (set by the caller-binding site before emit_call_dispatch; -1 = ordinary call).
  ret_sret : bool, sret_slot : i64, sret_call : i64,
  ## VERIFICATION MODE (Types §4.2, CT-11/I11): `true` = checked (the DEFAULT —
  ## overflow/underflow/div-by-zero guards present), `false` = inside an `unchecked` scope
  ## (guards comptime-absent, raw wrapping instruction). A SCOPED mode: every writer saves the
  ## old value, sets its own, emits the inner construct, then restores (`emit_gas`'s
  ## `Expr::Unchecked` arm, `emit_stmts`'s `Stmt::Unchecked` arm, `emit_strat_pair`,
  ## `emit_inline_binop`, the three `emit_require_agg_*`), so the mode is `true` again at every
  ## function-emission boundary. `comptime_cond_eval` reads it to fold `verify.checked`.
  ## Carried HERE (was the module global `VERIFY_CHK`) because it is per-function frame state
  ## read across eight prospective submodules. The original reason was harder than taste: a
  ## module-level global did not cross a module boundary AT ALL — a descendant naming one silently
  ## got a fresh uninitialised frame local, measured as `movq -8(%rbp), %rax` where a RIP-relative
  ## read of the real symbol was due, with no diagnostic. That defect is FIXED: a bare read from a
  ## nested module and a qualified `<mod>::G` both now emit `<mod>__G(%rip)` and return the declared
  ## value. So this is no longer a PROHIBITION — but the field is still the right form, because
  ## per-function state in a module global is a re-entrancy hazard independent of module scope, and
  ## `LCtx`'s constructors zero it by construction where `emit_fn` used to do it by hand.
  vchk : bool,
  ## INSTANCE VERIFICATION MODE (Comptime §7.5, CT-11): `false` while emitting the UNCHECKED instance
  ## of a mode-polymorphic function — the copy a call inside an `unchecked` scope selects — and `true`
  ## for every other emission. It moves ONLY the `verify.checked` fold (`comptime_cond_eval` reads
  ## `vchk and vinst`): the instance's own operation sites keep their lexical mode in `vchk`, because
  ## `unchecked` reaches a callee only through what it reads, "one level deep" (§7.5, CG-7). Copied
  ## from `PCtx.vinst` by every constructor; never written after.
  vinst : bool,
  ## DEFER LEDGER (Control Flow §9.3 / Memory §5.8) — the pending `defer` cleanup actions of the
  ## function being emitted, in REGISTRATION order: each `__defer(<expr>)` marker stores the inner
  ## expr handle in `defer_inner[j]`; each `__deferblk()` block marker stores the block-head `Stmt`
  ## handle there and sets `defer_blk[j]` (so the block's statements run together at that LIFO
  ## position). `defer_map[j]`/`defer_map_len[j]` are the base and length of the slot map in force there:
  ## the action runs elsewhere, but it means the names in reach where it is written. `defer_n` is the
  ## count. `defer_frame` is the per-BLOCK frame stack — each entry is
  ## the `defer_n` at that block's entry, i.e. its drain BOUNDARY — and `defer_sp` its depth.
  ## `defer_active` (does ANY statement of this fn, at any depth, carry a `defer` marker) gates
  ## EVERY frame push/drain/`loop_dframe` write, so a defer-free fn pays nothing and emits no frame
  ## gas. The body walk appends; block exits / early exits / the epilogue drain LIFO
  ## (`emit_defer_chain`). `src/`+`lib/` produce no marker → `defer_n` stays 0 and `defer_active` is
  ## false for every self-host fn → the TOOL-1 fixpoint is neutral.
  ##
  ## Carried HERE (was the module globals `EMIT_DEFER_INNER`/`_N`/`_BLK`/`_FRAME`/`_SP` +
  ## `DEFER_ACTIVE`) because it is per-function frame state written by the `fn`/`stmt`/`deferloop`
  ## bands and read by the `expr`/`stmt`/`value` bands — per-function state in a module global is a
  ## re-entrancy hazard, and it additionally could not be read across a module boundary at all when
  ## these fields were introduced (see `vchk` above). Reset per fn by construction: the three `LCtx`
  ## constructors zero the ledger, which is exactly what `emit_fn` used to do by hand, and the
  ## push/pop pairs are balanced so `defer_sp` is 0 at every function boundary either way.
  defer_active : bool,
  defer_n : usize, defer_sp : usize,
  defer_inner : [usize; 128], defer_blk : [usize; 128], defer_blk_head : [Option(ptr(mut Stmt)); 128],
  defer_map : [usize; 128], defer_map_len : [usize; 128],
  defer_frame : [usize; 64],
  ## LOOP-TARGET STACK (Control Flow §7.1) — one frame per lexically-enclosing loop of the function
  ## being emitted, mirroring the parser's `P_LOOP_*` label stack so a `break`/`continue` DEPTH
  ## indexes the same frame. Each frame records the loop's done-label (`loop_brk`, the break target),
  ## its continue-label (`loop_cont`), and whether the loop is VALUE-BEARING (`loop_isexpr` — an
  ## `Expr::Loop`, so `break <expr>` leaves its value on the stack at the done-label). `loop_sp` is
  ## the live depth. A depth-0 `break`/`continue` with no value still uses `cx.brk`/`cx.cont`
  ## (byte-identical to the pre-label lowering); the stack is consulted only for a labeled
  ## (depth > 0) or value-bearing break. `loop_dframe` records each loop's body defer-frame boundary
  ## (parallel to `loop_brk`) so a `break`/`continue` drains the defer ledger up to the TARGET loop's
  ## boundary without a nested scan; it is written only under `defer_active`.
  ##
  ## Carried HERE (was the module globals `LOOP_SP`/`LOOP_BRK`/`LOOP_CONT`/`LOOP_ISEXPR`/
  ## `LOOP_DFRAME`) for the same reason as the defer ledger above: the stack is pushed by the
  ## `deferloop` band and read by the `expr` and `stmt` bands (see `vchk` above for why a module
  ## global is the wrong form for per-function state). The `loop_push`/`loop_pop`
  ## pairs are balanced at every call site, so `loop_sp` was already 0 at each function boundary and
  ## per-function initialisation here is equivalent to the globals' cross-function persistence.
  ## #829 — the frames live in an `rt` word table (`loop_tab`/`loop_cap`, four words per frame: brk, cont,
  ## isexpr, dframe) that grows with the nesting (#801's form). They were four `[_; 64]` arrays whose
  ## push skipped a 65th frame while every pop still popped, so from there on a `break`/`continue`
  ## jumped to ANOTHER loop's label — a silent wrong value on x86_64.
  loop_sp : usize,
  loop_tab : rt::WTab, loop_cap : rt::Words,
  ## STOP sentinel for `emit_stmts`: when non-zero, `emit_stmts` halts BEFORE the statement at this
  ## handle. Zero (the default) = walk the whole `nx` chain, so every ordinary `emit_stmts` caller is
  ## unaffected. Two users, both scoped save/restore around a single `emit_stmts(…, cx, …)` on the SAME
  ## ctx: the IR general-barrier splice (`ir_splice_one_stmt`, which must emit exactly one statement
  ## without constructing a `Stmt` value — the self-host lower cannot) and `emit_defer_chain`'s
  ## block-defer arm (whose block's `nx` chain continues past its `__deferblkend` marker into the
  ## ENCLOSING list, so an un-rebounded walk would re-emit the rest of the function).
  ## Carried HERE (was the module global `IR_EMIT_STOP`) because the writers sit in the `ir` and
  ## `deferloop` bands and the reader in `stmt`: it is the one global that would otherwise keep
  ## `lower/leaf_ir.al` — the cleanest 1 956-line band in the file, with 62 globals nobody else touches —
  ## from being extractable.
  ir_stop : Option(ptr(mut Stmt)),
  ## FN-6 — the float-ARGUMENT mask of the INDIRECT call whose arguments are about to be lowered
  ## (0 = an ordinary named call / no float argument). It supplies the argument CLASSES the parser
  ## dropped when it kept only the bare `fn` token for a fn-value's type; without them an `f64`
  ## argument rode a GPR while the callee read %xmm. Set by each `call *%rax` site right before
  ## `emit_call_args`, which captures it into a local and CLEARS it so a nested argument-call does not
  ## inherit it — the exact one-shot hand-off convention `call_cidx` and `sret_call` above already
  ## use, and for the same reason: an extra `emit_call_args` parameter would push the threaded
  ## `in out nl` counter past the argument registers. Was the module global `IND_FN_FMASK`.
  ind_fn_fmask : usize,
  ## CODE-POINT LABELS: declaration emission index of the enclosing function, used to make named
  ## local GAS labels unique across generic instances without changing the direct x86_64 surface.
  fn_id : usize,
  ## COMPTIME scalar locals are erased and therefore live in a side table rather than in `slots`.
  ## Keeping the table outside the frame map is the invariant that prevents a compile-time binding from
  ## acquiring a normal runtime slot by accident.
  ctslots : ptr(SVec),
}

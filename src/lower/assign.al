## selfhost::lower::assign — the ASSIGNMENT FORMS: the `@packed` sized field load/store, the standard
## (byte-layout) field store, and the whole-struct construction store.
##
## MOD-12: `src/lower.al` supplies module `lower`'s own items and `src/lower/` supplies its children;
## the two halves are ONE module scope (Modules §1), so `driver`'s `lower::` call sites are untouched
## and this file is a DESCENDANT of `lower`. That is what lets every UNQUALIFIED name below that this
## file does not import (`emit_expr`, `streq`, `array_elem_span`, `struct_lit_info`,
## `slot_of`, …) bind `lower.al`'s OWN copy through the ancestor chain (Modules §3, privacy flows
## DOWN) instead of an unrelated module's same-named private duplicate.
##
## The cleanest boundary in the file: this band names NO module global and declares NO type. The five
## externally-called entry points are re-imported into `lower.al` by BARE NAME
## (`(emit_packed_load, …) := assign`), which leaves every call site unchanged and keeps the boundary
## `@inline`-transparent — a qualified `assign::f(x)` site does NOT expand an `@inline` callee, a
## bare-name one does.
##
## The imports below are exactly the names the band uses that `lower.al` itself imports; nothing is
## imported "just in case", because a listed projection tells the module-boundary gates which module
## a name means and would mask a rebinding it did not intend.
## NOTE the ORDER: a BARE module alias (`strbuf := rt`) followed by a listed projection is a parse
## error in the self-host parser unless a QUALIFIED alias (`x := m::y`) separates them — the same
## order `src/lower.al`'s own prologue uses. Keep it.
strbuf := rt
arg_p := ast::arg_p
arg_at := ast::arg_at
fld_p := ast::fld_p
fld_at := ast::fld_at
(Decl, Expr, FieldDecl, local_is_uninit, local_type_span) := ast
(push_str, push_int) := strbuf
(CSpan, LCtx, arg_expr_at, decl_at, num_lit_value, var_name_span) := lower_ctx
(eff_field_wsize, enum_decl_of, enum_elem_words, enum_inst_words, field_align_attr, field_byte_size, field_endian_attr, field_offset_attr, field_word_offset, field_words, is_niche_folded, is_packed, is_packed_aggregate, is_union_decl, is_view_type, layout_copy_nsteps, layout_copy_step, layout_kind, layout_kind_is_byte, layout_struct_is_word_stored, packed_field_byte_offset, packed_field_endian, packed_struct_bytes, round_up_to, scalar_byte_size, standard_field_byte_offset, standard_struct_bytes, std_array_elem_byte_tier, std_copy_image_bytes, std_copy_kind, std_struct_has_direct_byte_layout, std_struct_is_byte_writable, std_struct_is_word_granular, struct_decl_of, struct_words, subst_field_ty, variant_index) := lower_layout
## SIBLING children, reached by an EXPLICIT qualified path (Modules §4) — never by a bare name. Each
## of these was a bare name while the arms lived in `src/lower.al` and the ancestor chain answered;
## from here a bare call would bind through the unique-declaration leniency instead, and
## `scripts/callee_module_check.sh` is SILENT on that. Spelled out, this is the arms' real fan-out.
(abi_c_ret_mem_call) := lower::abi_c
(lower_show_src_line) := lower::ctfold
(dyn_user_arg_is_float, fnval_ty_pos, lam_cap_is_float) := lower::fnval
(emit_elem_copy_in, emit_index_addr, field_place_parts, field_read_agg, resolve_idx_field_place, standard_field_path, std_idx_byte_field_eek, std_idx_leaf_is_agg, std_idx_one, std_idx_path) := lower::place

## ============================================================================================
## `Expr` FORM ENUMERATION (#464 / #544 stage 1). This band holds FIVE `match deref(v)` sites. The
## four that ended in a silent `_ => {}` now cover every one of `Expr`'s 24 variants
## (`ast::Expr`, `src/ast.al:317`) explicitly, so the decision each site makes about a form is
## WRITTEN DOWN rather than absorbed by a default; the fifth (`emit_standard_value`) keeps its
## `_ => { panic }`, which is already fail-loud. The alternatives are grouped by REASON with one
## OR-pattern per reason (Control Flow §5.2: `p | q =>` is exactly equivalent to repeating the arm per
## alternative, and v1 alternatives do not bind — so a group names the variants BARE, with no
## payload pattern). `alatyr fmt` EXPANDS an OR-pattern back into one arm per alternative (it is
## surface sugar the parser folds away), so do not expect `fmt`'s render of this file to keep the
## groups; `scripts/fmt_corpus.sh` only requires module idempotence, which the expansion satisfies.
##
## THESE ARMS ARE THE GATE — and the note that used to stand here, saying they were documentation
## only, blamed the wrong thing. It read: "`deref(v)` is not a `Var`, so the check is skipped by
## design". That was already false when it was written. #557 resolves a match scrutinee's enum type
## from the EXPRESSION (`sema::match_scrut_enum_ty`), not from a bare `Var`, and the byte-identical
## `match deref(v)` in `src/lower_ctx.al` IS checked. The real reason was #655: `sema::check_program`
## skipped every declaration whose module name carries `__`, which is how the parser spells a path
## separator, so this file — module `lower::assign`, mangled `lower__assign` — and the eleven others
## under `src/lower/` were never type-checked at all. A name bound nowhere passed `check` AND
## `build` here.
##
## Re-measured on this tree with #655 fixed, by planting a 25th variant in `ast::Expr`: each of the
## four enumerated sites measured there — `expr_num_const`, `direct_num_float_target`, `emit_struct_assign`,
## `const_scalar_lit` — produces its own located `alatyr: check: type mismatch … in lower__assign`.
## `const_shadow_declinable` (#598) is a FIFTH enumerated site, spelled out over all 24 variants the same way;
## it is written to the same rule but has NOT been re-measured with a planted variant, so it is named here as
## enumerated, not as measured. On the parent the same planted variant was refused only at `src/lower.al`,
## naming no site here.
## The companion measurement is the deletion census #544 stage 1 owes, run over ALL 57 line-initial
## `_ =>` arms under `src/lower/`, one arm at a time, on both sides with a compiler built from its own
## tree: the parent catches **0 of 57** — every deletion accepted, rc 0, silent — and this tree
## catches **44**, each naming its own module and line. The 13 that stay blind are per-arm, not
## per-file, and eight of them are #660's `match st` shape. So adding an `Expr` variant now fails the
## build here, and most deleted arms are caught — but read
## `.agents/skills/alatyr-lane/wildcard_enumeration.md` §2 before treating any particular arm as
## caught: that is a per-arm fact and it is measured one arm at a time, never assumed.
## ============================================================================================

## TYP-13: a direct integer Num used to initialize an explicitly typed float local must be
## converted to the floating value before it is stored. The generic scalar path stores the
## integer bits unchanged, so a later `u64(x)` interprets those bits as a tiny/zero float.
## Return 1 for f64 and 2 for f32; every other RHS/annotation stays on the old path.
expr_num_const := fn(v : ptr(Expr)) -> bool {
  mut ok := false
  match deref(v) {
    Expr::Num(_v, _s, _n) => { ok = true }
    Expr::Bin(op, l, r) => { if (op == 16 or op == 17 or op == 18) and expr_num_const(l) and expr_num_const(r) { ok = true } }
    ## A VERIFICATION MODE, not a different value (#558). `unchecked e` is the CG-7 grant: within the
    ## scope the checked-guard family is dropped, and "as an expression it yields the inner value"
    ## (Grammar §3.7). It therefore never changes the TYPE or the VALUE of what it wraps, so
    ## `x : f64 = unchecked 3` must equal `x : f64 = 3`. Unwrap and ask the same question of the inner
    ## expression; the grant scope itself is re-established by `emit_gas`, which lowers the WHOLE
    ## `Unchecked` node, so recursing here loses no wrapping semantics.
    Expr::Unchecked(inner) => { if expr_num_const(inner) { ok = true } }
    ## CONSTANT, but not an integer word. TYP-13 converts the stored bits of a written INTEGER
    ## literal; a `bool`, an already-floating literal, and the aggregate/string/function literals
    ## have no integer image to convert, so none of them is an integer constant for this question.
    Expr::BoolLit | Expr::FloatLit | Expr::StrLit
      | Expr::ArrayLit | Expr::StructLit | Expr::EnumLit | Expr::FnRef => {}
    ## NOT LITERAL-SHAPED at this point: the value is a name, a call, a place read, a branch, a
    ## loop, or a bitcast/lambda. TYP-13 deliberately fires only on a written integer literal
    ## or a comptime-folded `+`/`-`/`*` tree of them; every other form keeps the generic scalar
    ## path, which is what makes the conversion a bounded, opt-in rewrite.
    Expr::Var | Expr::Call | Expr::Field | Expr::Index | Expr::Deref | Expr::AddrOf
      | Expr::If | Expr::Match | Expr::Loop | Expr::Try | Expr::Slice | Expr::CompField
      | Expr::Bitcast | Expr::Lambda => {}
  }
  ok
}

direct_num_float_target := fn(v : ptr(Expr), src : ptr(u8), ns : usize, nl : usize) -> u8 {
  mut r : u8 = 0
  match deref(v) {
    Expr::Num(_v, _s, _n) => {
      lts := local_type_span(src, ns, nl)
      if lts.n == 3 and str_at((src + lts.s), lts.n) == "f64" { r = 1 }
      else if lts.n == 3 and str_at((src + lts.s), lts.n) == "f32" { r = 2 }
    }
    Expr::Bin(_op, _l, _r) => {
      if expr_num_const(v) {
        lts := local_type_span(src, ns, nl)
        if lts.n == 3 and str_at((src + lts.s), lts.n) == "f64" { r = 1 }
        else if lts.n == 3 and str_at((src + lts.s), lts.n) == "f32" { r = 2 }
      }
    }
    ## #558 — the same arm as `Expr::Bin`, and it MUST be: this predicate and `expr_num_const` answer
    ## the identical question, so a form the predicate now accepts must select a target here too, or
    ## the consumer takes the generic scalar path and stores the integer bits unchanged again.
    Expr::Unchecked(_inner) => {
      if expr_num_const(v) {
        lts := local_type_span(src, ns, nl)
        if lts.n == 3 and str_at((src + lts.s), lts.n) == "f64" { r = 1 }
        else if lts.n == 3 and str_at((src + lts.s), lts.n) == "f32" { r = 2 }
      }
    }
    ## The SAME two reason groups as `expr_num_const` above, and for the same reasons: this asks the
    ## identical question (is the RHS a written integer literal, or a folded integer arithmetic tree
    ## of them?) and must answer it identically, or the predicate and its consumer disagree.
    Expr::BoolLit | Expr::FloatLit | Expr::StrLit
      | Expr::ArrayLit | Expr::StructLit | Expr::EnumLit | Expr::FnRef => {}
    Expr::Var | Expr::Call | Expr::Field | Expr::Index | Expr::Deref | Expr::AddrOf
      | Expr::If | Expr::Match | Expr::Loop | Expr::Try | Expr::Slice | Expr::CompField
      | Expr::Bitcast | Expr::Lambda => {}
  }
  r
}

## Aggregate bitcasts preserve the exact bit image. The ordinary word model still governs
## non-packed aggregates here, while a packed aggregate must be checked by its exact byte size;
## `struct_words` rounds both sizes up to frame words and would accept unequal packed images.
## An ENUM's block is `1 + max-payload` words (discriminant then payload), which `struct_words`
## cannot see at all — resolve it FIRST so the one equal-bit-width contract of Types §4.4 measures
## an enum operand by its own instance layout instead of silently reporting zero.
## `pub` because the equal-bit-width contract is now measured in TWO positions — the binding arms
## below and `lower::emit_arg`'s aggregate-bitcast ARGUMENT arm — and the width decision must stay
## one function: a second copy is exactly how a `@packed` operand ends up measured in words in one
## position and in bytes in the other.
pub aggregate_bitcast_width_bytes := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize, a : rt::Arena) -> usize {
  if enum_decl_of(decls, src, s, n) >= 0 { return (1 + enum_inst_words(decls, src, s, n, a)) * 8 }
  if is_packed(decls, src, s, n) { return packed_struct_bytes(decls, src, s, n, a) }
  struct_words(decls, src, s, n, a) * 8
}

## THE whole-aggregate frame-slot copy of this band, in one place. A LOCAL source keeps word k at
## slot `off + k`; a by-REF PARAM (`is_ref`) holds a POINTER at its slot with word k at `-(k*8)(ptr)`
## (a down-growing pointee). Every whole-value aggregate BINDING lands the same way — `x := <agg
## var>` and both arms of the parser-preserved aggregate `bitcast` — so the decision lives here
## rather than once per aggregate shape; a shape that copied one word fewer than its neighbour is
## precisely the class of silent wrong value these arms exist to remove.
emit_agg_slot_copy := fn(soff : usize, is_ref : bool, dst : i64, nw : usize, in out sb : strbuf::StrBuf) {
  if is_ref {
    push_str(sb, "  movq -")
    push_int(sb, i64((soff + 1) * 8))
    push_str(sb, "(%rbp), %rax\n")
    for k in 0..nw {
      push_str(sb, "  movq ")
      push_int(sb, i64(k * 8))
      push_str(sb, "(%rax), %rcx\n  movq %rcx, -")
      push_int(sb, i64((dst - i64(k) + 1) * 8))
      push_str(sb, "(%rbp)\n")
    }
  } else {
    for k in 0..nw {
      push_str(sb, "  movq -")
      push_frame_word(sb, soff, k)
      push_str(sb, "(%rbp), %rcx\n  movq %rcx, -")
      push_int(sb, i64((dst - i64(k) + 1) * 8))
      push_str(sb, "(%rbp)\n")
    }
  }
}

## #1809 — the element copy of `v : [T; N] = deref(p)`, the pointer in %rax. Pointee element `k` sits at
## byte `k * esz` (Types §6.4: contiguous, each at `T`'s own size; `deref_arr_copy` admits 1- and 8-byte
## elements) and is loaded at that width. A word-tier array keeps element `k` in the frame word
## `base - k`; a byte-packed array keeps byte `k` at `k` above its origin `-(base*8)(%rbp)` (the layout
## `emit_array_assign` writes and `v[k]` reads). Element by element, so nothing past the pointee's last
## element is read. Flat `if`s in a standalone emit fn (see `emit_deref_load`).
emit_deref_arr_elems := fn(in out sb : strbuf::StrBuf, base : i64, dac : DerefArrCopy) {
  packed := match dac { DacBytes(n, bk) => { is_byte_array_eek(bk) }; DacNone | DacWords => { false } }
  esz : usize = match dac { DacBytes(n, bk) => { 1 }; DacNone | DacWords => { 8 } }
  for k in 0..dac_nel(dac) {
    off := i64(k * esz)
    if esz == 1 { push_str(sb, "  movzbq ") }
    if esz == 8 { push_str(sb, "  movq ") }
    push_int(sb, off)
    push_str(sb, "(%rax), %rcx\n")
    if packed { push_str(sb, "  movb %cl, -") }
    if packed { push_int(sb, base * 8 - i64(k)) }
    if not packed { push_str(sb, "  movq %rcx, -") }
    if not packed { push_int(sb, (base - i64(k) + 1) * 8) }
    push_str(sb, "(%rbp)\n")
  }
}

emit_direct_num_float_assign := fn(v : ptr(Expr), target : u8, base : i64, in out sb : strbuf::StrBuf, cx : ptr(LCtx), a : rt::Arena, in out nl : usize) {
  emit_gas(v, sb, cx, a, nl)
  push_str(sb, "  popq %rax\n")
  if target == 2 {
    ## Materialize through f32, then widen to the canonical f64 value representation used by
    ## the x86 float expression path. This preserves f32 rounding before later arithmetic/casts.
    push_str(sb, "  cvtsi2ss %rax, %xmm0\n  cvtss2sd %xmm0, %xmm0\n")
  } else {
    push_str(sb, "  cvtsi2sd %rax, %xmm0\n")
  }
  push_str(sb, "  movq %xmm0, %rax\n  movq %rax, -")
  push_int(sb, (base + 1) * 8)
  push_str(sb, "(%rbp)\n")
}


## Emit the field stores for a struct construction `name := S(f0 = e0, f1 = e1)` — lower
## each field value (left on the stack) and pop it into the local's reserved slot: field `i`
## lives at `-(base + i + 1) * 8(%rbp)` (the word-sized layout; field values appear in the
## struct's DECLARATION ORDER, which the parser enforces positionally). The deref-match on
## the value pointer `v` stays here (a pointer PARAM) — the lowerable shape.
## STRUCT-WITH-ARRAY-FIELD tier: the field-value list (`Arg` list) is walked in PARALLEL with the
## struct's `FieldDecl` list, accumulating a CUMULATIVE word offset (each field advances by its
## `wsize`). A scalar field (wsize 1) stores its value into one word at slot `base + off`. An
## ARRAY field (wsize N) whose value is an array literal `[…]` stores each element into the
## `wsize` consecutive words starting at slot `base + off` (reusing `emit_array_assign` targeted
## at the field's base slot — the same element-store logic the array tier uses). A scalar-only
## struct walks one word per field — byte-identical to the old layout.
## §8 `@packed` — emit a sized load of a packed field into %rax, then push it. The field lives at frame
## displacement `disp` (bytes below %rbp); `sz` is its byte width and `signed` its signedness (an `iN`
## field sign-extends, else zero-extend). movzbq/movswq/movl(zero-ext)/movslq/movq per width — the
## byte-precise counterpart of the word-sized `movq -(slot+1)*8(%rbp)` read. Flat if/else (no expr-if).
## §8 `@endian(big)` (`ebig`) — a big-endian scalar field is STORED byte-reversed (MSB first), so its
## LOAD reverses the bytes back to the native value: a ZERO-extending sized load of the raw stored bytes,
## a byte-swap (`rolw $8` for 2, `bswap` for 4/8), then a sign-extend from the field width if `signed`.
## `ebig` false → the existing byte-identical native path (gated on the field's `@endian`, so every
## non-big-endian field emits exactly as before → fixpoint/e2e neutral). `sz == 1` needs no swap either way.
pub emit_packed_load := fn(in out sb : strbuf::StrBuf, sz : usize, signed : bool, disp : i64, ebig : bool) {
  if ebig and sz > 1 {
    ## zero-extend load of the raw (byte-reversed) bytes
    if sz == 2 { push_str(sb, "  movzwq -") }
    else if sz == 4 { push_str(sb, "  movl -") }
    else { push_str(sb, "  movq -") }
    push_int(sb, disp)
    if sz == 4 { push_str(sb, "(%rbp), %eax\n") }   ## movl zero-extends into %rax
    else { push_str(sb, "(%rbp), %rax\n") }
    ## byte-swap to recover the native value
    if sz == 2 { push_str(sb, "  rolw $8, %ax\n") }
    else if sz == 4 { push_str(sb, "  bswap %eax\n") }
    else { push_str(sb, "  bswap %rax\n") }
    ## sign-extend from the field width if the field is signed
    if signed and sz == 2 { push_str(sb, "  movswq %ax, %rax\n") }
    else if signed and sz == 4 { push_str(sb, "  movslq %eax, %rax\n") }
    push_str(sb, "  pushq %rax\n")
    return
  }
  if sz == 1 and signed { push_str(sb, "  movsbq -") }
  else if sz == 1 { push_str(sb, "  movzbq -") }
  else if sz == 2 and signed { push_str(sb, "  movswq -") }
  else if sz == 2 { push_str(sb, "  movzwq -") }
  else if sz == 4 and signed { push_str(sb, "  movslq -") }
  else if sz == 4 { push_str(sb, "  movl -") }
  else { push_str(sb, "  movq -") }
  push_int(sb, disp)
  if sz == 4 and not signed { push_str(sb, "(%rbp), %eax\n  pushq %rax\n") }   ## movl zero-extends into %rax
  else { push_str(sb, "(%rbp), %rax\n  pushq %rax\n") }
}

## §8 pointer-to-@packed (ek 7 MMIO map) — SIZED load of a packed scalar field at ASCENDING byte
## offset `off` THROUGH the pointer already in %rax (the pointee's word-0 address), pushing the value.
## The register-relative dual of `emit_packed_load` (which reads `-disp(%rbp)`): here the base is the
## pointer in %rax + a POSITIVE byte offset (the pointer-to-struct / MMIO layout is ascending from the
## base address, matching the word-sized `movq fi*8(%rax)` read it replaces). Sign/zero-extends per the
## field width + signedness; `@endian(big)` byte-reverses back to native (parallel to emit_packed_load).
## The load overwrites %rax (the pointer is dead after the read). Flat if/else. Fires ONLY for a packed
## pointee scalar field (gated at the call sites) → the whole word-sized ptr-field read is byte-identical.
pub emit_packed_load_rax := fn(in out sb : strbuf::StrBuf, sz : usize, signed : bool, off : i64, ebig : bool) {
  if ebig and sz > 1 {
    if sz == 2 { push_str(sb, "  movzwq ") }
    else if sz == 4 { push_str(sb, "  movl ") }
    else { push_str(sb, "  movq ") }
    push_int(sb, off)
    if sz == 4 { push_str(sb, "(%rax), %eax\n") }
    else { push_str(sb, "(%rax), %rax\n") }
    if sz == 2 { push_str(sb, "  rolw $8, %ax\n") }
    else if sz == 4 { push_str(sb, "  bswap %eax\n") }
    else { push_str(sb, "  bswap %rax\n") }
    if signed and sz == 2 { push_str(sb, "  movswq %ax, %rax\n") }
    else if signed and sz == 4 { push_str(sb, "  movslq %eax, %rax\n") }
    push_str(sb, "  pushq %rax\n")
    return
  }
  if sz == 1 and signed { push_str(sb, "  movsbq ") }
  else if sz == 1 { push_str(sb, "  movzbq ") }
  else if sz == 2 and signed { push_str(sb, "  movswq ") }
  else if sz == 2 { push_str(sb, "  movzwq ") }
  else if sz == 4 and signed { push_str(sb, "  movslq ") }
  else if sz == 4 { push_str(sb, "  movl ") }
  else { push_str(sb, "  movq ") }
  push_int(sb, off)
  if sz == 4 and not signed { push_str(sb, "(%rax), %eax\n  pushq %rax\n") }   ## movl zero-extends into %rax
  else { push_str(sb, "(%rax), %rax\n  pushq %rax\n") }
}

## §8 `@packed` — SIZED STORE of a packed scalar field at ASCENDING byte offset `off` THROUGH the
## pointer already in %rax (the pointee's word-0 address), the value on the STACK TOP. The store dual
## of `emit_packed_load_rax` and the pointer-relative dual of `emit_packed_assign`'s `-disp(%rbp)`
## store: pops the value into %rbx, byte-reverses it for `@endian(big)` (the load reverses it back),
## then writes exactly `sz` bytes (`movb`/`movw`/`movl`/`movq`) — a word `movq` would smear the value
## over the FOLLOWING packed fields. Fires ONLY for a packed pointee scalar field (gated at the call
## sites) → every word-sized field store through a pointer is byte-identical.
pub emit_packed_store_rax := fn(in out sb : strbuf::StrBuf, sz : usize, off : i64, ebig : bool) {
  push_str(sb, "  popq %rbx\n")
  if ebig and sz == 2 { push_str(sb, "  rolw $8, %bx\n") }
  else if ebig and sz == 4 { push_str(sb, "  bswap %ebx\n") }
  else if ebig and sz == 8 { push_str(sb, "  bswap %rbx\n") }
  if sz == 1 { push_str(sb, "  movb %bl, ") }
  else if sz == 2 { push_str(sb, "  movw %bx, ") }
  else if sz == 4 { push_str(sb, "  movl %ebx, ") }
  else { push_str(sb, "  movq %rbx, ") }
  push_int(sb, off)
  push_str(sb, "(%rax)\n")
}

## #1992: push the scalar of type `[ts, ts+tl)` at `off` from the address in %rax: its own bytes, extended, in
## a §6.1 image (`byte`), else the whole word.
pub emit_place_load := fn(in out sb : strbuf::StrBuf, src : ptr(u8), ts : usize, tl : usize, byte : bool, off : i64) {
  if byte {
    emit_packed_load_rax(sb, scalar_byte_size(src, ts, tl), lower_layout::scalar_name_is_signed(src, ts, tl), off, false)
    emit_image_f32_widen(sb, src, ts, tl)
  } else { emit_packed_load_rax(sb, 8, false, off, false) }
}
## The store dual: the value on the stack, the address in %rax.
pub emit_place_store := fn(in out sb : strbuf::StrBuf, src : ptr(u8), ts : usize, tl : usize, byte : bool, off : i64) {
  if byte {
    emit_image_f32_narrow(sb, src, ts, tl)
    emit_packed_store_rax(sb, scalar_byte_size(src, ts, tl), off, false)
  } else { emit_packed_store_rax(sb, 8, off, false) }
}
## §8 `@packed` — materialize a packed-struct literal `[ss,sl]` (field values `fhead`) into the local at
## base SLOT `base`. Field 0 sits at the block's LOWEST address `rbp-(base+1)*8`; a packed field at byte
## offset `bo` is thus at `rbp-((base+1)*8 - bo)`, stored with a correctly-SIZED store (movb/movw/movl/
## movq of the low bytes of %rax). The reservation stays word-sized (`struct_words`, over-sized — every
## scalar field ≤ 1 word, so the packed bytes always fit in the reserved block), so ONLY the byte
## offsets + store widths change; the base slot math is shared with the word-sized path. Walks the
## `FieldDecl` list (byte sizes) alongside the value list, mirroring `emit_struct_assign`'s idioms.
pub emit_packed_assign := fn(ss : usize, sl : usize, fhead : Option(ptr(mut Arg)), base : i64, in out sb : strbuf::StrBuf, cx : ptr(LCtx), a : rt::Arena, in out nl : usize) {
  di := struct_decl_of(cx.decls, cx.src, ss, sl)
  mut fd : Option(ptr(mut FieldDecl)) = Option.None
  if di >= 0 {
    ddh := rt::vec_get(deref(cx.decls), usize(di))
    ddd : Decl = deref(lower_ctx::decl_at(Decl, ddh))
    fd = ddd.fields_head
  }
  mut g : Option(ptr(mut Arg)) = fhead
  mut boff := 0
  loop {
    match g {
      Some(gq) => {
        ga := deref(arg_p(gq))
        mut sz := 8
        mut fdnext : Option(ptr(mut FieldDecl)) = Option.None
        mut eo := -1
        mut ea := -1
        mut eb := -1
        mut ats := 0
        mut atl := 0
        mut awsize := 1
        mut is_agg := false
        mut is_byte_arr := false
        match fd {
          Some(fdq) => {
            fdn := deref(fld_p(fdq))
            sz = scalar_byte_size(cx.src, fdn.ts, fdn.tl)
            fdnext = fdn.next
            eo = field_offset_attr(cx.src, fdn.ns)          ## §8 explicit @offset(N) on this field, or -1
            ea = field_align_attr(cx.src, fdn.ns)           ## §8 @align(N) on this field, or -1
            eb = field_endian_attr(cx.src, fdn.ns)          ## §8 @endian(big)=1 / @endian(little)=0, or -1
            ats = fdn.ts
            atl = fdn.tl
            awsize = fdn.wsize
            aes := array_elem_span(cx.src, fdn.ts, fdn.tl)
            if aes.n != 0 and byte_type_eek(cx.src, aes.s, aes.n) != 0 { is_byte_arr = true }
            ## §8 aggregate FIELD (str / nested struct / enum / array) in a packed struct — a multi-word value
            ## stored via the word-model emitters at an 8-aligned slot (byte→slot), not a scalar sized store.
            is_agg = is_packed_aggregate(cx.decls, cx.src, fdn.ts, fdn.tl, fdn.wsize)
          }
          None => {}
        }
        ## `@align(N)` raises the running cursor to a multiple of N; a field carrying `@offset(N)` sits at
        ## byte N (overriding the cursor), the cursor continuing after it (overlap allowed, union-like).
        ## Mirrors `packed_field_byte_offset` so the store offsets match the read offsets exactly.
        mut cur := boff
        if ea >= 1 { cur = i64(round_up_to(usize(cur), usize(ea))) }
        if eo >= 0 { cur = eo }
        if is_byte_arr {
          ## Explicit byte arrays are the one aggregate shape proven to be byte-contiguous here. Their
          ## literal elements are emitted as sized byte stores at the packed field offset; do not route
          ## them through the word aggregate emitters, whose 8-byte alignment requirement is intentional
          ## for the still-deferred general aggregate case.
          ali := array_lit_info(ga.e)
          if ali.is_a == false { panic("selfhost: a packed byte-array field initializer must be an array literal in this slice") }
          mut ae : Option(ptr(mut Arg)) = ali.ehead
          mut k := 0
          loop {
            match ae {
              Some(aeq) => {
                av := deref(arg_p(aeq))
                emit_gas(av.e, sb, cx, a, nl)
                push_str(sb, "  popq %rax\n  movb %al, -")
                push_int(sb, (base + 1) * 8 - cur - i64(k))
                push_str(sb, "(%rbp)\n")
                k = k + 1
                ae = av.next
              }
              None => { break }
            }
          }
          boff = cur + i64(awsize)
        } else if is_agg {
          ## The aggregate keeps its natural 8-byte alignment inside the packed struct (the word-model
          ## emitters store whole words), so its byte offset MUST be 8-aligned — else fail LOUD (unaligned
          ## multi-word packing is a deferred slice, never a silent miscompile). Byte `cur` → slot
          ## `base - cur/8`: a field at byte `cur` (8-aligned) is the word slot whose lowest address is
          ## `rbp-((base+1)*8 - cur)`, i.e. slot `base - cur/8` in the down-growing block — exactly where the
          ## word-model emitters (`emit_struct_assign`/`emit_str_assign`/…) lay the aggregate's words, so a
          ## scalar OVERLAY read (`@offset(cur+k)`) of any word lands on the right byte.
          if (cur / 8) * 8 != cur { panic("selfhost: an aggregate/str field in a @packed struct must be 8-byte aligned — use @offset(8*k) or @align(8) (unaligned aggregate packing is a deferred slice)") }
          aslot := base - (cur / 8)
          nsli := struct_lit_info(ga.e)
          sli := str_lit_info(ga.e)
          eli := enum_lit_info(ga.e)
          ali := array_lit_info(ga.e)
          if nsli.is_s { emit_struct_assign(ga.e, aslot, sb, cx, a, nl) }
          else if sli.is_s { emit_str_assign(ga.e, aslot, sb) }
          else if eli.is_e {
            ## A union field is a raw offset-0 aggregate, not an enum's `[disc,payload]` pair.
            if is_union_decl(cx.decls, cx.src, ats, atl) { emit_union_assign(ga.e, aslot, sb, cx, a, nl) }
            else { emit_enum_assign(ga.e, aslot, sb, cx, a, nl) }
          }
          else if ali.is_a { emit_array_assign(ga.e, aslot, sb, cx, nl) }
          boff = cur + i64(field_byte_size(cx.decls, cx.src, ats, atl, awsize, a))
        } else {
          emit_gas(ga.e, sb, cx, a, nl)
          emit_image_f32_narrow(sb, cx.src, ats, atl)
          push_str(sb, "  popq %rax\n")
          ## §8 @endian(big): byte-REVERSE the value before the sized store so its bytes land MSB-first on the
          ## little-endian x86 native (the load reverses them back). `sz == 1` and native/`little` need no swap.
          if eb == 1 and sz == 2 { push_str(sb, "  rolw $8, %ax\n") }
          else if eb == 1 and sz == 4 { push_str(sb, "  bswap %eax\n") }
          else if eb == 1 and sz == 8 { push_str(sb, "  bswap %rax\n") }
          disp := (base + 1) * 8 - cur
          if sz == 1 { push_str(sb, "  movb %al, -") }
          else if sz == 2 { push_str(sb, "  movw %ax, -") }
          else if sz == 4 { push_str(sb, "  movl %eax, -") }
          else { push_str(sb, "  movq %rax, -") }
          push_int(sb, disp)
          push_str(sb, "(%rbp)\n")
          boff = cur + i64(sz)
        }
        fd = fdnext
        g = ga.next
      }
      None => { break }
    }
  }
}

## STANDARD BYTE LAYOUT — materialize the first ordinary standard-layout struct slice into a local or
## aggregate temporary. This bounded emitter intentionally accepts scalar fields and explicit byte-array
## fields only; a nested struct/enum/str/other aggregate is rejected before the old word emitter can
## silently disagree with the shared byte offsets. The destination frame block still reserves whole
## words (`ceil(T.size()/8)`), but every byte-array element and narrow scalar lands at its exact offset.
## CLAYOUT S3(b) — `bias` is the byte offset of THIS struct value inside the frame block whose
## lowest address is `rbp-(base+1)*8`: 0 for a top-level construction, the accumulated §6.1 offset for
## a nested child. It is what makes this function the ONE byte-precise whole-value writer on x86_64 —
## the nested-struct arm recurses into itself at `bias + bo` instead of handing the child to the
## word-granular `emit_struct_assign`, so every leaf lands at `standard_field_byte_offset` summed down
## the chain, which is exactly the sum `layout_field_offset_bytes` gives every READER, and exactly
## what `a64_std_store_struct` / `rv_std_store_struct` / `wat_std_store_struct` already did.
emit_standard_assign := fn(ss : usize, sl : usize, fhead : Option(ptr(mut Arg)), base : i64, bias : i64, in out sb : strbuf::StrBuf, cx : ptr(LCtx), a : rt::Arena, in out nl : usize) {
  di := struct_decl_of(cx.decls, cx.src, ss, sl)
  if di < 0 { panic("selfhost: standard-layout struct construction has no declaration") }
  ddh := rt::vec_get(deref(cx.decls), usize(di))
  ddd : Decl = deref(lower_ctx::decl_at(Decl, ddh))
  mut fd := ddd.fields_head
  mut g : Option(ptr(mut Arg)) = fhead
  loop {
    match g {
      Some(gq) => {
        ga := deref(arg_p(gq))
        fdn := deref(fld_p(fld_at(fd, "selfhost: standard-layout struct construction has more values than fields")))
        eff := subst_field_ty(cx.decls, cx.src, ss, sl, fdn.ts, fdn.tl, deref(cx.mar))
        ew := eff_field_wsize(cx.decls, cx.src, ss, sl, fdn.ts, fdn.tl, fdn.wsize, deref(cx.mar))
        bo0 := standard_field_byte_offset(cx.decls, cx.src, ss, sl, fdn.ns, fdn.nl, deref(cx.mar))
        if bo0 < 0 { panic("selfhost: standard-layout struct field has no byte offset") }
        bo := bias + bo0
        aes := array_elem_span(cx.src, eff.s, eff.n)
        mut beek := u8(0)
        if aes.n != 0 { beek = byte_type_eek(cx.src, aes.s, aes.n) }
        if beek != 0 {
          ali := array_lit_info(ga.e)
          if ali.is_a == false { panic("selfhost: a standard-layout byte-array field initializer must be an array literal") }
          mut ae : Option(ptr(mut Arg)) = ali.ehead
          mut k := 0
          loop {
            match ae {
              Some(aeq) => {
                av := deref(arg_p(aeq))
                if struct_lit_info(av.e).is_s or enum_lit_info(av.e).is_e or str_lit_info(av.e).is_s or array_lit_info(av.e).is_a { panic("selfhost: a standard-layout byte-array field literal must contain scalar elements") }
                emit_gas(av.e, sb, cx, a, nl)
                push_str(sb, "  popq %rax\n  movb %al, -")
                push_int(sb, (base + 1) * 8 - bo - i64(k))
                push_str(sb, "(%rbp)\n")
                k += 1
                ae = av.next
              }
              None => { break }
            }
          }
        } else if struct_decl_of(cx.decls, cx.src, eff.s, eff.n) >= 0 {
          ## CLAYOUT S3(b) — THE RECURSION. A nested STRUCT field is a value whose standard layout
          ## starts at the containing field's §6.1 byte offset, so writing it is THIS function again with
          ## `bias = bo`. S3(a) could not do that: it handed the child to `emit_struct_assign`, the
          ## word-per-field constructor, while aarch64/riscv64/wat recursed byte-precisely — so for a child
          ## whose two images differ the four backends built four different memory images. Measured then on
          ## `struct { data : [u8;8], inner : struct { a : u16, b : u16 } }`: the child went in at
          ## child-words 0/1 (bytes 8 and 16) while `o.inner.b` was read at byte 10, so x86_64 answered 0
          ## where its own three siblings answered 22, and all four were made to refuse rather than let one
          ## be wrong (I11). Now one writer, one set of offsets.
          ##
          ## `std_struct_is_byte_writable` is that writer's domain, defined ONCE in `lower_layout` and
          ## asked by all four backends. It needs no 8-boundary guard, because the recursion stores at
          ## ARBITRARY byte offsets — the S3(a) guard existed only because `emit_struct_assign` addresses
          ## whole SLOTS, and it is also why that guard never saw the defect: `bo` was 8, perfectly
          ## aligned. A child OUTSIDE the domain but still word-stored keeps the word constructor, which is
          ## sound precisely because word-granular MEANS its §6.1 offsets are its word offsets times 8 — so
          ## shapes the byte writer has no store for (a `[u64; 3]` field, a `str`, an enum) keep working on
          ## x86_64 exactly as before. A child in NEITHER set stays fail-loud. The nested layout
          ## decision is now expressed directly as the three semantic cases; the parser accepts this
          ## chain, so no temporary flags are needed to avoid the retired desynchronisation.
          if std_struct_is_byte_writable(cx.decls, cx.src, eff.s, eff.n, deref(cx.mar)) {
            emit_standard_value(struct_const_lit(ga.e, cx), base, bo, sb, cx, a, nl)
          } else if layout_struct_is_word_stored(cx.decls, cx.src, eff.s, eff.n, deref(cx.mar)) {
            if (bo / 8) * 8 != bo { panic("selfhost: a standard-layout nested struct field written by the word constructor must start at an 8-byte boundary") }
            emit_struct_assign(ga.e, base - bo / 8, sb, cx, a, nl)
          } else {
            panic("selfhost: a standard-layout struct's nested aggregate field must be writable by the byte-precise whole-value writer (scalar / byte-array / nested-struct fields only) or by the plain word constructor — a @packed child, or one carrying a str, enum, union, tuple or non-byte array field, is written by a different constructor than the one that reads it; bind the inner value to its own local instead")
          }
        } else if str_at((cx.src + eff.s), eff.n) == "str" or enum_decl_of(cx.decls, cx.src, eff.s, eff.n) >= 0 or ew > 1 {
          panic("selfhost: standard-layout struct construction with this nested aggregate field is not yet supported by all byte consumers")
        } else {
          sz := scalar_byte_size(cx.src, eff.s, eff.n)
          emit_gas(ga.e, sb, cx, a, nl)
          emit_image_f32_narrow(sb, cx.src, eff.s, eff.n)
          push_str(sb, "  popq %rax\n")
          if sz == 1 { push_str(sb, "  movb %al, -") }
          else if sz == 2 { push_str(sb, "  movw %ax, -") }
          else if sz == 4 { push_str(sb, "  movl %eax, -") }
          else { push_str(sb, "  movq %rax, -") }
          push_int(sb, (base + 1) * 8 - bo)
          push_str(sb, "(%rbp)\n")
        }
        fd = fdn.next
        g = ga.next
      }
      None => { break }
    }
  }
}

## The byte-precise whole-value writer's ENTRY POINT, taking the value EXPRESSION rather than an
## already-destructured literal. Two callers need that: the nested-struct recursion above (which needs
## the child's `fhead`, and `struct_lit_info` reports only `is_s`/`ss`/`sl`), and the `o.inner = S(…)`
## whole-child write in `lower.al`, which must write the child with the SAME writer that constructs it
## or the two disagree again. The deref-match on the pointer PARAM `v` is the lowerable shape.
## `bias` is the value's byte offset inside the frame block whose lowest address is `rbp-(base+1)*8`.
pub emit_standard_value := fn(v : ptr(Expr), base : i64, bias : i64, in out sb : strbuf::StrBuf, cx : ptr(LCtx), a : rt::Arena, in out nl : usize) {
  match deref(v) {
    Expr::StructLit(ss, sl, nf, fhead) => { emit_standard_assign(ss, sl, fhead, base, bias, sb, cx, a, nl) }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call
      | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit
      | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked
      | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => { panic("selfhost: the byte-precise standard-layout whole-value writer needs a struct LITERAL — a non-literal aggregate value (a call result, a bound var, a deref) has no byte-precise copy in this slice; bind it to its own local instead") }
  }
}

## The pointer-target dual of `emit_standard_assign`, for the bounded direct-scalar S4 slice. A
## `deref(p) = S(...)` has no frame base to hand to the ordinary writer: the destination is an
## address on the stack and every RHS field may emit a call. Keep that address under the field value,
## then use the SAME §6.1 byte offset and sized store as the standard local/pointer readers. Returning
## false leaves the older word-granular paths in charge for aggregate fields whose pointer-target
## consumer is not part of this slice.
emit_standard_scalar_deref_assign := fn(dptr : ptr(Expr), val : ptr(Expr), in out sb : strbuf::StrBuf, cx : ptr(LCtx), a : rt::Arena, in out nl : usize) -> bool {
  si := struct_lit_info(val)
  if si.is_s == false { return false }
  dts := deref_store_type(dptr, val, cx)
  if dts.n == 0 or not std_struct_has_direct_byte_layout(cx.decls, cx.src, dts.s, dts.n, deref(cx.mar)) { return false }
  di := struct_decl_of(cx.decls, cx.src, dts.s, dts.n)
  if di < 0 { return false }
  ddh := rt::vec_get(deref(cx.decls), usize(di))
  ddd : Decl = deref(lower_ctx::decl_at(Decl, ddh))
  ## Keep this first consumer deliberately scalar-only. The predicate above also admits recursively
  ## byte-writable children and byte arrays; those need a pointer-relative recursive writer, whereas
  ## this path is only repairing the direct `Decl`/`Param`/`SlotEntry`-shaped aggregate store.
  mut fdcheck := ddd.fields_head
  mut scalar_only := true
  loop {
    match fdcheck {
      Some(fdcheckq) => {
        fdc := deref(fld_p(fdcheckq))
        effc := subst_field_ty(cx.decls, cx.src, dts.s, dts.n, fdc.ts, fdc.tl, deref(cx.mar))
        aes := array_elem_span(cx.src, effc.s, effc.n)
        sbn := base_type_name(cx.src, effc.s, effc.n)
        if aes.n != 0 or str_at((cx.src + effc.s), effc.n) == "str" or struct_decl_of(cx.decls, cx.src, sbn.s, sbn.n) >= 0 or enum_decl_of(cx.decls, cx.src, sbn.s, sbn.n) >= 0 or str_at((cx.src + effc.s), 1) == "(" {
          scalar_only = false
        }
        fdcheck = fdc.next
      }
      None => { break }
    }
  }
  if scalar_only == false { return false }
  ## Clear the exact rounded standard image, not `struct_words * 8`: a small byte-layout struct can
  ## sit densely in an array with a stride of two or four bytes, and a qword clear would clobber its
  ## neighbour. Field stores below then replace every non-padding byte.
  emit_gas(dptr, sb, cx, a, nl)
  mut zoff : usize = 0
  zbytes := standard_struct_bytes(cx.decls, cx.src, dts.s, dts.n, deref(cx.mar))
  while zoff + 8 <= zbytes {
    push_str(sb, "  movq (%rsp), %rax\n  movq $0, ")
    push_int(sb, i64(zoff))
    push_str(sb, "(%rax)\n")
    zoff += 8
  }
  if zoff + 4 <= zbytes {
    push_str(sb, "  movq (%rsp), %rax\n  movl $0, ")
    push_int(sb, i64(zoff))
    push_str(sb, "(%rax)\n")
    zoff += 4
  }
  if zoff + 2 <= zbytes {
    push_str(sb, "  movq (%rsp), %rax\n  movw $0, ")
    push_int(sb, i64(zoff))
    push_str(sb, "(%rax)\n")
    zoff += 2
  }
  if zoff < zbytes {
    push_str(sb, "  movq (%rsp), %rax\n  movb $0, ")
    push_int(sb, i64(zoff))
    push_str(sb, "(%rax)\n")
  }
  mut fd := ddd.fields_head
  mut g : Option(ptr(mut Arg)) = struct_lit_fields(val)
  loop {
    match g {
      Some(gq) => {
        ga := deref(arg_p(gq))
        fdn := deref(fld_p(fld_at(fd, "selfhost: standard-layout pointer struct construction has more values than fields")))
        eff := subst_field_ty(cx.decls, cx.src, dts.s, dts.n, fdn.ts, fdn.tl, deref(cx.mar))
        bo := standard_field_byte_offset(cx.decls, cx.src, dts.s, dts.n, fdn.ns, fdn.nl, deref(cx.mar))
        if bo < 0 { panic("selfhost: standard-layout pointer struct field has no byte offset") }
        emit_gas(ga.e, sb, cx, a, nl)
        ## The field value is now on top of the saved destination pointer, so the pointer is one word
        ## below it. Load it before `emit_packed_store_rax` pops the value.
        push_str(sb, "  movq 8(%rsp), %rax\n")
        emit_image_f32_narrow(sb, cx.src, eff.s, eff.n)
        emit_packed_store_rax(sb, scalar_byte_size(cx.src, eff.s, eff.n), bo, false)
        fd = fdn.next
        g = ga.next
      }
      None => { break }
    }
  }
  push_str(sb, "  popq %rax\n")
  true
}

## CLAYOUT S3(c) — THE ONE BYTE-PRECISE WHOLE-VALUE COPIER on x86_64, the mirror of the writer
## above. It moves a nested child OUT of a standard byte-layout root into a standalone local:
## `copy := o.inner`. `root` is the ROOT local's first slot and `sbo` the child's accumulated §6.1 byte
## offset inside it (both from `standard_field_path`, the same walk every reader uses), so the child's
## byte `k` lives at `rbp-((root+1)*8 - sbo - k)` — the very address `emit_standard_assign` wrote it to.
## `dst` is the destination local's first slot; its word `w` is at `rbp-(dst-w+1)*8` and its byte `k`
## at `rbp-((dst+1)*8 - k)`, exactly as `standard_field_path` / `field_slot` will read it back.
##
## WHICH of those two the destination is read at is not this function's decision: `std_copy_kind`
## (`lower_layout`) makes it once for all four backends, and this function only spells the moves.
## Before S3(c) this copy was `struct_words` whole WORDS regardless, which is right exactly when the
## two layouts coincide — so `std_struct_is_word_granular` children keep that older, byte-identical
## path at every call site and never reach here.
pub emit_standard_copy := fn(ts : usize, tl : usize, root : usize, sbo : i64, dst : i64, in out sb : strbuf::StrBuf, cx : ptr(LCtx), a : rt::Arena) {
  ck := std_copy_kind(cx.decls, cx.src, ts, tl, a)
  if ck == 0 { panic("selfhost: the byte-precise whole-value copier was asked for a type outside its domain — a child carrying a str, an enum, a union, a tuple or a non-byte array has no byte-precise copy; bind its scalar fields instead") }
  ## IMAGE — the destination is BYTE-tier, so it is read at the source's own §6.1 offsets: move the
  ## child's bytes verbatim. Byte at a time, because the child's §6.1 size need not be a multiple of 8
  ## and a wider load would read (and a wider store would write) past it.
  if ck == 1 {
    nb := std_copy_image_bytes(cx.decls, cx.src, ts, tl, a)
    mut k : usize = 0
    while k < nb {
      push_str(sb, "  movzbq -")
      push_int(sb, i64((root + 1) * 8) - sbo - i64(k))
      push_str(sb, "(%rbp), %rax\n  movb %al, -")
      push_int(sb, (dst + 1) * 8 - i64(k))
      push_str(sb, "(%rbp)\n")
      k += 1
    }
  }
  ## GATHER — the destination is WORD-tier, so each field is read as a whole machine word. Load each
  ## scalar leaf at its exact §6.1 source width (sign-extending an `iN`, which is why `signed` travels
  ## with the step) and store the extended value into the destination's word.
  if ck == 2 {
    ns := layout_copy_nsteps(cx.decls, cx.src, ts, tl, a)
    mut i : usize = 0
    while i < ns {
      st := layout_copy_step(cx.decls, cx.src, ts, tl, i64(i), a)
      if not st.found { panic("selfhost: the byte-precise whole-value copier's plan is shorter than its own step count") }
      emit_packed_load(sb, st.sz, st.signed, i64((root + 1) * 8) - sbo - st.sbo, false)
      emit_image_f32_widen(sb, cx.src, st.ts, st.tl)
      push_str(sb, "  popq %rax\n  movq %rax, -")
      push_int(sb, (dst - st.dwo + 1) * 8)
      push_str(sb, "(%rbp)\n")
      i += 1
    }
  }
}

## The address of the struct VAR `v` into %rax: a module global with storage, an inline local, or the address
## a by-reference slot holds. False, with nothing emitted, for any other value.
pub emit_struct_var_addr := fn(v : ptr(Expr), in out sb : strbuf::StrBuf, cx : ptr(LCtx)) -> bool {
  vn := var_name_span(v)
  if var_agg_info(v, cx.slots, cx.src).ek == 2 {
    ent := deref(svec_at(SlotEntry, cx.slots, entry_of(cx.slots, cx.src, vn.s, vn.n)))
    emit_agg_base_addr(ent, sb)
    return true
  }
  if not is_mut_struct_global_var(v, cx.decls, cx.src) { return false }
  push_str(sb, "  leaq ")
  emit_global_label(sb, cx.decls, cx.src, vn.s, vn.n)
  push_str(sb, "(%rip), %rax\n")
  true
}
pub emit_struct_assign := fn(v : ptr(Expr), base : i64, in out sb : strbuf::StrBuf, cx : ptr(LCtx), a : rt::Arena, in out nl : usize) {
  match deref(v) {
    Expr::StructLit(ss, sl, nf, fhead) => {
      ## §8: a `@packed` struct uses the BYTE-precise store (gated — an un-attributed struct falls to the
      ## word-sized loop below, byte-identically).
      if is_packed(cx.decls, cx.src, ss, sl) {
        emit_packed_assign(ss, sl, fhead, base, sb, cx, a, nl)
        return
      }
      if std_struct_has_direct_byte_layout(cx.decls, cx.src, ss, sl, a) {
        ## A standard-layout record may contain sub-word fields.  Its ABI still returns whole machine
        ## words, so bytes between (or after) those fields are padding, not part of any source field.
        ## Clear the rounded image before the sized stores: otherwise a later whole-word return/read
        ## can observe stale stack bytes as a nonzero bool or integer high bits.  This is especially
        ## important for helper records returned by value (for example `StrFldPlace`), where the
        ## caller's compact field projection shares the ABI word with the padding.
        swb := struct_words(cx.decls, cx.src, ss, sl, a)
        for k in 0..swb {
          push_str(sb, "  movq $0, -")
          push_int(sb, i64((base - i64(k) + 1) * 8))
          push_str(sb, "(%rbp)\n")
        }
        emit_standard_assign(ss, sl, fhead, base, 0, sb, cx, a, nl)
        return
      }
      ## Types §9.4: inside a generic INSTANCE the construction head names the callee's own type
      ## parameter (`Box(T)(v = x)`) — resolve it to the instantiation (`Box(P)`) so the per-field
      ## `subst_field_ty`/`eff_field_wsize` reads below advance `off` by the REAL widths (the raw
      ## `Box(T)` sizes the `v : T` field as ONE word, so a 2-word aggregate field stored one word:
      ## a silent truncation). Unchanged (`ss`/`sl`) for every non-instance / scalar-type-arg head.
      irs := inst_struct_span_cx(ss, sl, cx)
      ## walk the field-decl list (for each field's wsize) and the value list together.
      di := struct_decl_of(cx.decls, cx.src, irs.s, irs.n)
      ## FAIL LOUD on the SILENT-ZERO case of an UNRESOLVABLE construction head: a
      ## generic-CONSTRUCTION-shaped literal `Name(args)(field = …)` with an UNDECLARED `Name`
      ## parses to a bare `StructLit` (the type-arg list is erased), so the decl lookup misses.
      ## With `fd` 0 every field walks as a scalar — fine for genuinely scalar values (a bare
      ## `Slice(u64)(ptr = p, len = n)` stores its two words positionally), but an ARRAY-LITERAL
      ## field value has no frame home on the scalar path and emits `$0`: an all-zero field that
      ## COMPILED (`X(128)(words = [1, 2])`). The legitimate heads resolve (`S`, `Vec(u64)` /
      ## `uint(192)` — the decl is the bare head; `u128` — `struct_decl_of` follows the alias); a
      ## value-fn named call never reaches here (`d_rewrite_named_call` rewrote it to a `Call`).
      if di < 0 {
        mut badz := false
        mut gz : Option(ptr(mut Arg)) = fhead
        loop {
          match gz {
            Some(gzq) => {
              gaz := deref(arg_p(gzq))
              if array_lit_info(gaz.e).is_a { badz = true }
              gz = gaz.next
            }
            None => { break }
          }
        }
        if badz { panic("selfhost: a struct construction's head does not resolve to a declared struct type — an unknown type constructor (e.g. `X(128)(words = […])` with no `X` declared) cannot materialize an array-literal field; declare the type or fix the name") }
      }
      mut fd : Option(ptr(mut FieldDecl)) = Option.None
      if di >= 0 {
        ddh := rt::vec_get(deref(cx.decls), usize(di))
        ddd : Decl = deref(lower_ctx::decl_at(Decl, ddh))
        fd = ddd.fields_head
      }
      mut g : Option(ptr(mut Arg)) = fhead
      mut off := 0
      loop {
        match g {
          Some(gq) => {
            ga := deref(arg_p(gq))
            ## Bind the FieldDecl to a struct LOCAL and read `.wsize`/`.next` from it — an INLINE
            ## `deref(fld_p(fd)).field` read is `Field(Deref(<call>), …)`, which the
            ## self-host lower does not lower (no deref-of-call Field path → `pushq $0`), so b.out read
            ## both as 0: the first field's wsize 0 (no off advance) + `next` 0 (fd→0) collapsed every
            ## struct-ctor arg's field 0 onto field 1. The `fdn := deref(node_ptr(…))` copy is the proven
            ## `ga := deref(node_ptr(Arg,…))` shape both compilers handle.
            mut wsz := 1
            mut fdnext : Option(ptr(mut FieldDecl)) = Option.None
            mut is_str_fld := false
            mut is_folded_fld := false
            mut is_folded_arr := false
            mut is_union_fld := false
            ## ISSUE #462 — is this field's declared type an ORDINARY `[disc, payload…]` enum? Read from
            ## the SUBSTITUTED span (`effc`), so a generic `v : T` instantiated to an enum counts while the
            ## raw `T` does not. A niche-folded `Option(ptr(T))` and a raw union are excluded for the same
            ## reason `emit_enum_place_words_at` excludes them: their width is not `1 + arity` and each
            ## already has its own writer (`emit_folded_option_assign` / `emit_union_assign`).
            mut is_enum_fld := false
            match fd {
              Some(fdq) => {
                fdn := deref(fld_p(fdq))
                ## the field's TRUE word width — struct-aware (a struct-typed field occupies its struct's
                ## word count; the parser defaults its `wsize` to 1). MUST match the READ side's
                ## `field_word_offset` (which also sums `field_words`), or a nested field reads a wrong slot.
                ## NESTED-GENERIC: substitute a type-PARAM field to the instance's aggregate type-arg (`v : T`
                ## → `Pair` in `Box(Pair(u64))`) so `off` advances by the true width, exactly as the bind
                ## (`struct_words`) + read (`field_word_offset`) sides do (gated to aggregate type-args).
                effc := subst_field_ty(cx.decls, cx.src, irs.s, irs.n, fdn.ts, fdn.tl, deref(cx.mar))
                ## COMPTIME-VALUE-GENERIC: a `[T; <expr>]` field (parser `wsize` 0) stores its array
                ## literal into the FOLDED length's words (`uint(192)` → 3), matching the bind/read sides.
                efw := eff_field_wsize(cx.decls, cx.src, irs.s, irs.n, fdn.ts, fdn.tl, fdn.wsize, deref(cx.mar))
                wsz = field_words(cx.decls, cx.src, effc.s, effc.n, efw, deref(cx.mar))
                fdnext = fdn.next
                ## Types §9.4 — read the SUBSTITUTED type (`effc`), not the raw declared one: a type-PARAM
                ## field of a `str`-instantiated generic (`v : T` in `Box(str)`) is a 2-word `{ptr, len}`
                ## value, but the RAW span is `T`, so the str probe missed and the field fell to the
                ## `wsz > 1` array branch — which matches only an `ArrayLit` and stored NOTHING (`b.v.len`
                ## read 0: a SILENT MISCOMPILE). `subst_field_ty` returns the declared span unchanged for a
                ## non-generic field, so every pre-existing `name : str` field is byte-identical.
                if str_at((cx.src + effc.s), effc.n) == "str" { is_str_fld = true }
                ## §8 `@niche`: a NICHE-FOLDED `Option(ptr(T))` field is ONE word (`field_words` == 1). Its enum
                ## LITERAL initializer must be stored FOLDED (`Some(p)`=p, `None`=0) — not as a `[disc, payload]`
                ## pair, which would spill the payload into the NEXT field's slot (its `wsz` is only 1). Gated by
                ## `is_niche_folded` → every non-folded enum field keeps the byte-identical `emit_enum_assign`.
                if is_niche_folded(cx.src, effc.s, effc.n) { is_folded_fld = true }
                is_union_fld = is_union_decl(cx.decls, cx.src, effc.s, effc.n)
                fafe := array_elem_span(cx.src, effc.s, effc.n)
                is_folded_arr = is_niche_folded(cx.src, fafe.s, fafe.n)
                if is_folded_fld == false and is_union_fld == false {
                  if enum_decl_of(cx.decls, cx.src, effc.s, effc.n) >= 0 { is_enum_fld = true }
                }
              }
              None => {}
            }
            sfv := struct_const_lit(ga.e, cx)
            nsli := struct_lit_info(sfv)
            if nsli.is_s {
              ## a NESTED struct field (`i = I(…)`) — recurse to store the inner struct's words at the
              ## field's base slot (arbitrary nesting). A scalar emit of a `StructLit` would drop it to 0.
              emit_struct_assign(sfv, base - off, sb, cx, a, nl)
            } else if is_str_fld {
              ## a `str` FIELD (`name = "hi"`) — a 2-word `{ptr, len}` value; store it exactly as a str
              ## LOCAL binding (ptr at `base+off+1`, len at `base+off+2`), matching the `g.name.ptr`/`.len`
              ## read side (`str_field_place`). A LITERAL keeps the byte-identical `emit_str_assign`; any
              ## OTHER str value (a str `Var`/param, a `sub`/`str_at`/`bytes` view, a range slice, a
              ## str-returning call) materializes its pair via `emit_str_pair` — it previously hit
              ## `emit_str_assign`'s `_ => {}` and stored NOTHING (`b.v.len` read 0, a SILENT MISCOMPILE).
              emit_pair_field_store(ga.e, base - off, sb, cx, a, nl)
            } else if is_folded_fld and enum_lit_info(ga.e).is_e {
              ## §8 `@niche`: a folded `Option(ptr(T))` field with an enum-literal init — store the ONE folded
              ## word (`Some(p)`=p / `None`=0) at the field's word 0. `match s.o` reads it back via the folded
              ## branch of `try_field_enum_scrut`. (A folded field initialized by a VAR falls to the scalar
              ## path below — a folded local is one word, stored + loaded scalar-correctly.)
              emit_folded_option_assign(ga.e, base - off, sb, cx, a, nl)
            } else if enum_lit_info(ga.e).is_e and is_union_fld {
              ## A raw union field stores its constructor payload at the field's word 0. Do not route
              ## through emit_enum_assign, which would write a discriminant and shift the payload by one.
              emit_union_assign(ga.e, base - off, sb, cx, a, nl)
            } else if enum_lit_info(ga.e).is_e {
              ## an ENUM FIELD (`c = Col.G(40)`) — store its discriminant + payload words at the field's
              ## base (its `field_words` == `1 + max_arity` > 1, so it would otherwise fall to the array
              ## branch and be dropped, since an `EnumLit` isn't an `ArrayLit`). `match s.c` reads it back
              ## via `try_field_enum_scrut`.
              emit_enum_assign(ga.e, base - off, sb, cx, a, nl)
            } else if is_enum_fld and enum_ret_call_d(ga.e, cx.decls, cx.src, a) {
              ## ISSUE #462 — an ENUM field fed by an enum-returning CALL (`Boxed(p = mk())`). The value is
              ## neither a `StructLit` nor an `EnumLit` nor a `Var`, so it walked past every branch above and
              ## landed in the `wsz > 1` ARRAY branch, whose `emit_array_assign` matches only an `ArrayLit`
              ## and whose `_ => {}` emitted NOTHING — the call was not even made and the field kept whatever
              ## the frame slot held (0 in the reproducer): a silent wrong value on the REFERENCE backend,
              ## the same dropped-store mechanism as #461/#465 in a different writer.
              ## No new arithmetic: `emit_enum_place_words_at` (#461, extended by #465) already delivers a
              ## non-literal enum's complete `{disc, payload…}` block to the frame base whose word 0 is
              ## `base`, and the enum-returning-call arm of it is exactly the one the `h.t = mk()` ASSIGNMENT
              ## path already uses. A struct-literal field's word k lives at `-(base - off - k + 1)*8(%rbp)`,
              ## which is that contract with `base - off` as the base — so the call is a delegation, not a
              ## fourth copy. `false` means nothing was emitted; make that a located reject rather than the
              ## dropped store this issue is about (#464's rule: the emitter REPORTS whether it fired).
              if emit_enum_place_words_at(ga.e, base - off, sb, cx, a, nl) == false {
                panic("selfhost: a struct field's enum-returning call has no addressable return words here")
              }
            } else if var_agg_info(ga.e, cx.slots, cx.src).ek != 0 {
              ## a struct/enum VAR field value (`inner = s`, `p = q`) — COPY the source aggregate's `wsz`
              ## words into the field's slot. The `wsz > 1` array branch below matches only an `ArrayLit`,
              ## so a bound-var aggregate value fell through to `emit_array_assign`'s `_ => {}` and stored
              ## NOTHING (the field read word 0 as 0 — a silent-wrong-data corner's
              ## generic-struct-LITERAL EMIT case, but general to any struct literal). Field word k lives at
              ## logical slot `base - off - k`; a LOCAL source keeps source word k at frame word k, a by-REF
              ## PARAM holds a pointer with word k at `-(k*8)(ptr)` (the same shape as the `x := <var>` copy).
              fsvn := var_name_span(ga.e)
              fsent := deref(svec_at(SlotEntry, cx.slots, entry_of(cx.slots, cx.src, fsvn.s, fsvn.n)))
              if fsent.is_ref {
                push_str(sb, "  movq -")
                push_int(sb, i64((fsent.off + 1) * 8))
                push_str(sb, "(%rbp), %rax\n")
                for k in 0..wsz {
                  push_str(sb, "  movq ")
                  push_int(sb, i64(k * 8))
                  push_str(sb, "(%rax), %rcx\n  movq %rcx, -")
                  push_int(sb, (base - off - i64(k) + 1) * 8)
                  push_str(sb, "(%rbp)\n")
                }
              } else {
                for k in 0..wsz {
                  push_str(sb, "  movq -")
                  push_frame_word(sb, fsent.off, k)
                  push_str(sb, "(%rbp), %rcx\n  movq %rcx, -")
                  push_int(sb, (base - off - i64(k) + 1) * 8)
                  push_str(sb, "(%rbp)\n")
                }
              }
            } else if wsz > 1 and is_mut_struct_global_var(ga.e, cx.decls, cx.src) {
              ## #1992: a multi-word struct GLOBAL (`s = G`): its cells are the image the field takes. It has no
              ## slot, so it walked past the `Var` copy above and one word of it was stored.
              if not emit_struct_var_addr(ga.e, sb, cx) { panic("selfhost: a struct global used as a field value has no address here") }
              emit_words_from_rax(sb, base - off, wsz)
            } else if is_enum_fld and wsz > 1 {
              ## ISSUE #958 — an ENUM field fed by any other enum value: another struct's enum field
              ## (`Q(c = q.c)`), an enum array element, a branch value. None is a `StructLit`, `EnumLit`,
              ## `Var` or call, so it fell to the ARRAY branch below, whose `emit_array_assign` matches only
              ## an `ArrayLit` and stored NOTHING — the field read all-zero (a silent wrong value, the
              ## constructor-side sibling of #465). `emit_enum_place_words_at` already delivers each of
              ## those to a frame base (#465); `false` means nothing was emitted, so it is a located
              ## reject, never the dropped store (#464).
              if emit_enum_place_words_at(ga.e, base - off, sb, cx, a, nl) == false {
                panic("selfhost: a struct field's enum value has no addressable words here (#958)")
              }
            } else if wsz == 2 and pair_value_expr(ga.e, cx) {
              ## Types §9.4 — a 2-word `{ptr, len}` FIELD (`Slice(T)`, `lib/base/slice.al`) initialized from
              ## a VIEW value (`v = xs[lo..hi]`, or a slice/str `Var`). It is not a `StructLit`/`ArrayLit`
              ## and `var_agg_info` reports ek 0 for a slice slot, so it fell through to `emit_array_assign`,
              ## whose `_ => {}` stored NOTHING — `b.v.len` read 0, a SILENT MISCOMPILE. Store the pair
              ## exactly like a slice LOCAL binding (ptr at word 0, len at word 1), which is what
              ## `field_word_offset` + the `.len` field read expect.
              emit_pair_field_store(ga.e, base - off, sb, cx, a, nl)
            } else if wsz > 1 and struct_call_words(ga.e, cx, a) > 1 {
              ## a multi-word STRUCT field fed by a struct-returning CALL (`W(s = mk())`): it walked past
              ## every branch above into the ARRAY branch below, whose `emit_array_assign` matches only an
              ## `ArrayLit` — the call was not made and the field kept its stale words (a silent wrong value).
              emit_struct_call_words_at(ga.e, base - off, sb, cx, a, nl)
            } else if wsz > 1 or array_lit_info(ga.e).is_a {
              ## an ARRAY field — store the array-literal value's elements into the field's words. The
              ## `array_lit_info` disjunct covers the ONE-ELEMENT array literal (`[u64; 1]`, parser
              ## `wsize` 1 — TYP-10's `uint(64)` one-word instance included): gating on `wsz > 1` alone
              ## dropped it to the scalar path, where a bare `ArrayLit` has no frame home and emitted
              ## `$0` — a SILENT zero (a multi-element literal, `wsz > 1`, took this branch already).
              ## An array-of-MULTI-WORD-STRUCT FIELD (`cells : [Cell; 3]`, `Cell` > 1 word) is now correctly
              ## SIZED: `field_words` reserves `N * struct_words(T)` words for the field's frame block (was `N`,
              ## which under-reserved it so element stores overran into adjacent slots / the saved `%rbp` — the
              ## crash / silent-wrong that was previously rejected loud, Types §9.4). `emit_array_assign` places
              ## each struct-literal / bound-struct-var element at its cumulative `struct_words(T)`-strided base,
              ## so the whole `[Struct; N]` field is constructed in place. `off += wsz` (below) now advances by
              ## the true field width. A scalar / 1-word-struct element is byte-identical to before (neutral).
              ## #808 — an `[Option(ptr(T)); N]` field holds one folded word per element; the bare literal
              ## heads (`Option.None`) name no type argument, so the FIELD's element type decides.
              if is_folded_arr { emit_folded_array_elems(ga.e, base - off, sb, cx, a, nl) }
              else { emit_array_assign(ga.e, base - off, sb, cx, nl) }
            } else {
              emit_gas(ga.e, sb, cx, a, nl)
              push_str(sb, "  popq %rax\n  movq %rax, -")
              push_int(sb, (base - off + 1) * 8)
              push_str(sb, "(%rbp)\n")
            }
            off += i64(wsz)
            fd = fdnext
            g = ga.next
          }
          None => { break }
        }
      }
    }
    ## NOT A STRUCT LITERAL. This entry point is the word-granular CONSTRUCTOR: it lays a
    ## `StructLit`'s fields into the destination's frame words. No other value form has an image it
    ## can lay down, so it emits nothing for any of them — and every caller that is not already
    ## guarded by `struct_lit_info(...).is_s` treats the call as having stored the value. That is
    ## exactly #464's dangerous conjunction (silent no-op + caller reports success), and #461/#463
    ## is the miscompile it produced in the sibling `emit_enum_assign`.
    ##
    ## MEASURED at `038e8ea` before the enumeration (an instrumented build printing one line per
    ## expression reaching this arm, cross-checked against a byte comparison of the emitted GAS per
    ## #507): across all 1 978 tracked `test/*.al` on x86_64/aarch64/riscv64/wat — 7 912 pairs —
    ## this function is entered 2 037 times and EVERY ONE of them is `Expr::StructLit`; on the
    ## compiler's own build, 890 entries, again all `StructLit`. ZERO arrivals here, so enumerating
    ## the rest is byte-neutral. The remedy #464 prescribes for the class ("never the silent path"
    ## — a located refusal, as the sibling `emit_standard_value` above already does) is
    ## deliberately NOT taken in this unit: this one changes only how the decision is written,
    ## never what it is.
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match
      | Expr::Call | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref
      | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try | Expr::FloatLit
      | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef
      | Expr::Bitcast | Expr::Loop => {}
  }
}


## ============================================================================================
## THE SIX ASSIGNMENT-STATEMENT ARMS of `emit_stmts` (`Stmt::Assign`, `FieldAssign`, `DerefAssign`,
## `FieldPathAssign`, `IndexAssign`, `IndexFieldAssign`) — 1 957 lines that were the tail of
## `src/lower.al`. They live here, next to the value-writing primitives they call, because that is
## what the history says: S3(a) 22acca63, S3(b) 261eca66 and S3(c) f87ccb26 EACH touched both these
## arms in `lower.al` AND `src/lower/assign.al` in the same commit — a file-level co-change of 3 in
## two days. Splitting them apart would have kept a lane owning two files; keeping them together
## makes `assign` one leaf. Each arm has exactly ONE caller, `emit_stmts`.
## ============================================================================================
## #797 — the declared type of the field `fns` a single-hop `bns.fns = v` writes, read through the base's
## slot (a struct local, a by-reference struct parameter, a pointer-to-struct local); 0/0 for any other
## base. `emit_store_value` asks it so a folded `Option(ptr(T))` field stores its one folded word.
field_assign_dest_ty := fn(bent : SlotEntry, bns : usize, bnl : usize, fns : usize, fnl : usize, cx : ptr(LCtx)) -> CSpan {
  if not lower_ctx::streq(cx.src, bent.ns, bent.nl, bns, bnl) { return CSpan(s = 0, n = 0) }
  if bent.ek == 2 or bent.ek == 7 or bent.is_ref { return field_type_span(cx.decls, cx.src, bent.sns, bent.snl, fns, fnl, deref(cx.mar)) }
  CSpan(s = 0, n = 0)
}

## #797 — the declared type of the leaf field a `FieldPathAssign` place `pl` writes: the folded type
## `folded_value_span` reads off the place (`s.f`, `p.f`, `deref(p).f`, `deref(<call>).f`), else a
## mutable global's field, else the leaf of a nested local chain (`o.h.next`); 0/0 when none resolves.
field_path_dest_ty := fn(pl : ptr(Expr), cx : ptr(LCtx), a : rt::Arena) -> CSpan {
  fvs := folded_value_span(pl, CSpan(s = 0, n = 0), cx.slots, cx.decls, cx.src, a)
  if fvs.n != 0 { return fvs }
  gp := global_place(pl, cx, a)
  if gp.found { return CSpan(s = gp.ts, n = gp.tl) }
  fp := field_place_parts(pl)
  if fp.fl == 0 { return CSpan(s = 0, n = 0) }
  bt := base_struct_span(fp.base, cx)
  if bt.n == 0 { return CSpan(s = 0, n = 0) }
  field_type_span(cx.decls, cx.src, bt.s, bt.n, fp.fs, fp.fl, deref(cx.mar))
}

## An array field stored whole by a scalar arm would lose all but one word, and may write past the array: only its
## elements have a store there. An array of one element that has a word to itself is that word when a place
## holds it; a literal or a call leaves no such value.
refuse_whole_array_store := fn(v : ptr(Expr), ts : usize, tl : usize, byte : bool, cx : ptr(LCtx)) {
  if array_elem_span(cx.src, ts, tl).n == 0 { return }
  if not byte and lower_layout::parse_arr_len(cx.src, ts, tl) == 1 and (expr_is_place_path(v) or var_name_span(v).n != 0) { return }
  lower_show_src_line(cx.src, ts)
  panic("selfhost: a whole array field (declared on the source line above) has no store here; assign its elements")
}

## The `Stmt::FieldAssign` arm of `emit_stmts`, moved out verbatim (Step 4.1). A `var.field = e`
## scalar/aggregate store into the field's reserved frame slot; the caller keeps `s = nx`.
## Touches no module global.
pub emit_st_field_assign := fn(bns : usize, bnl : usize, fns : usize, fnl : usize, fv : ptr(Expr), in out sb : strbuf::StrBuf, cx : ptr(LCtx), a : rt::Arena, in out nl : usize) {
  ## (TYP-6) the `t.field = <aggregate>` into a scalar struct field soundness net moved UP into
  ## `sema::check_program` (build-path gate).
  ## `GLOBAL.field = v` — a field write to a MUTABLE struct global (`STATE.x = 40`): store the
  ## value into the `.data` cell at `LABEL + field_index*8`. Checked FIRST — the base is a module
  ## global with no frame slot, so `entry_of`/`bent` below must not run for it.
  gwval := mut_global_value(cx.decls, cx.src, bns, bnl)
  mut gw_done := false
  if unchecked bitcast(usize, gwval) != 0 {
    gwsli := struct_lit_info(gwval)
    if gwsli.is_s {
      ## WORD offset (not declaration index): a multi-word field (str/array/nested struct) before
      ## this one shifts its `.data` cell. Identical to the declaration index for an all-scalar struct.
      gwi := field_word_offset(cx.decls, cx.src, gwsli.ss, gwsli.sl, fns, fnl, a)
      if gwi >= 0 {
        ## A MULTI-WORD field of a mutable-GLOBAL struct — an enum (`STATE.c = Col.G(v)`), a str
        ## (`STATE.name = "…"`), or a nested struct (`STATE.inner = P(…)`) — needs ALL its words
        ## written to `.data`; the scalar path below stores one word and drops the rest. Delegate to
        ## `emit_global_agg_store` (shared with the nested `FieldPathAssign` path); it returns false
        ## for a scalar field, which takes the single-word store.
        gwft := field_type_span(cx.decls, cx.src, gwsli.ss, gwsli.sl, fns, fnl, a)
        mut gw_multi := false
        ## #1992: a global that holds its §6.1 image: the field's own bytes, at its byte offset.
        gwp := lower_layout::path_hop(cx.decls, cx.src, gwsli.ss, gwsli.sl, false, fns, fnl, a)
        if gwft.n != 0 and gwp.ok { gw_multi = emit_global_agg_store(fv, bns, bnl, gwp.off, gwp.byte, gwft.s, gwft.n, sb, cx, a, nl) }
        if gw_multi == false and gwp.ok and gwp.byte {
          refuse_whole_array_store(fv, gwft.s, gwft.n, true, cx)
          emit_store_value(fv, gwft, sb, cx, a, nl)
          push_str(sb, "  leaq ")
          emit_global_label(sb, cx.decls, cx.src, bns, bnl)
          push_str(sb, "(%rip), %rax\n")
          emit_place_store(sb, cx.src, gwft.s, gwft.n, true, gwp.off)
        } else if gw_multi == false {
          emit_store_value(fv, gwft, sb, cx, a, nl)
          push_str(sb, "  popq %rax\n  movq %rax, ")
          emit_global_label(sb, cx.decls, cx.src, bns, bnl)
          push_str(sb, "+")
          push_int(sb, gwi * 8)
          push_str(sb, "(%rip)\n")
        }
        gw_done = true
      }
    }
  }
  if gw_done == false {
  bent := deref(svec_at(SlotEntry, cx.slots, entry_of(cx.slots, cx.src, bns, bnl)))
  ## #797 — the field's declared type, so a folded `Option(ptr(T))` field takes its one folded word.
  fdt := field_assign_dest_ty(bent, bns, bnl, fns, fnl, cx)
  p7t := if bent.ek == 7 or bent.is_ref { field_type_span(cx.decls, cx.src, bent.sns, bent.snl, fns, fnl, deref(cx.mar)) } else { CSpan(s = 0, n = 0) }
  ## #1992: `p.s = v` for a struct field: its own bytes at its place, never a whole word over the next field.
  p7p := lower_layout::path_hop(cx.decls, cx.src, bent.sns, bent.snl, false, fns, fnl, deref(cx.mar))
  if p7t.n != 0 and p7p.ok and not is_packed(cx.decls, cx.src, bent.sns, bent.snl) and struct_decl_of(cx.decls, cx.src, p7t.s, p7t.n) >= 0 {
    if p7p.byte { need_whole_image(p7t.s, p7t.n, cx, a) }
    emit_struct_through_slot(fv, p7t, bent, p7p.off, fns, sb, cx, a, nl)
  } else if bent.ek == 7 {
    ## POINTER-TO-STRUCT base `p.field = v` (p : ptr(S), ek 7 — the slot HOLDS the pointer):
    ## lower the value (on the stack), load p's pointer value into %rax, then store at
    ## `-(field_index*8)(%rax)` — the store through the pointer, the dual of the ek-7 Field
    ## READ (`deref(p).f`). The down-growing pointee layout (field k at a lower address).
    emit_store_value(fv, fdt, sb, cx, a, nl)
    push_str(sb, "  movq -")
    push_int(sb, i64((bent.off + 1) * 8))
    push_str(sb, "(%rbp), %rax\n")
    ## #1790: a scalar field of a BYTE-tier pointee is stored where every reader of it looks (Types §6.1).
    abt := field_type_span(cx.decls, cx.src, bent.sns, bent.snl, fns, fnl, deref(cx.mar))
    abp := lower_layout::field_byte_place(cx.decls, cx.src, bent.sns, bent.snl, fns, fnl, deref(cx.mar))
    if layout_kind_is_byte(layout_kind(cx.decls, cx.src, bent.sns, bent.snl, deref(cx.mar))) and abp.addressable
      and lower_layout::std_direct_scalar_byte_width(cx.src, abt.s, abt.n) != 0 {
      emit_place_store(sb, cx.src, abt.s, abt.n, true, abp.off)
    } else if is_packed(cx.decls, cx.src, bent.sns, bent.snl) {
      ## A `@packed` field lies at its byte cursor (Types §8), as every reader of the pointee has it.
      if lower_layout::std_direct_scalar_byte_width(cx.src, abt.s, abt.n) == 0 {
        lower_show_src_line(cx.src, fns)
        panic("selfhost: this field of a @packed struct (the source line above) holds no plain scalar and has no store through a pointer here")
      }
      emit_image_f32_narrow(sb, cx.src, abt.s, abt.n)
      emit_packed_store_rax(sb, scalar_byte_size(cx.src, abt.s, abt.n), packed_field_byte_offset(cx.decls, cx.src, bent.sns, bent.snl, fns, fnl, deref(cx.mar)), packed_field_endian(cx.decls, cx.src, bent.sns, bent.snl, fns, fnl) == 1)
    } else {
      refuse_whole_array_store(fv, abt.s, abt.n, abp.addressable and layout_kind_is_byte(layout_kind(cx.decls, cx.src, bent.sns, bent.snl, deref(cx.mar))), cx)
      fi := field_word_offset(cx.decls, cx.src, bent.sns, bent.snl, fns, fnl, deref(cx.mar))
      push_str(sb, "  popq %rbx\n  movq %rbx, ")
      push_int(sb, fi * 8)
      push_str(sb, "(%rax)\n")
    }
  } else if bent.is_ref {
    ## BY-REFERENCE struct param `p.field = v`: lower the value (on the stack), load the
    ## base pointer (word-0 address), and store at `-(field_index*8)(%rax)` — the store
    ## through the pointer (visible to the caller), the dual of the by-ref Field READ.
    emit_store_value(fv, fdt, sb, cx, a, nl)
    fi := field_word_offset(cx.decls, cx.src, bent.sns, bent.snl, fns, fnl, deref(cx.mar))
    emit_agg_base_addr(bent, sb)           ## word-0 address (the pointer) → %rax
    ## §8 `@packed` BY-REFERENCE PARAM WRITE (spec Types §8) — the store dual of the packed by-ref
    ## READ. A `@packed` aggregate param is `is_ref`, so `in out p : Pk { p.b = 21 }` stored a whole
    ## WORD at byte `8*index` of the caller's BYTE-precise block: it both missed the field and
    ## smeared over its neighbours — a SILENT WRONG VALUE visible to the caller. Store exactly the
    ## field's bytes at its packed byte offset. Gated on `is_packed` + a SCALAR field + a resolved
    ## byte offset → every un-attributed by-ref field store is byte-identical (fixpoint-neutral).
    wbpk := is_packed(cx.decls, cx.src, bent.sns, bent.snl)
    mut wbbo := i64(-1)
    mut wbfty := CSpan(s = 0, n = 0)
    if wbpk {
      wbbo = packed_field_byte_offset(cx.decls, cx.src, bent.sns, bent.snl, fns, fnl, deref(cx.mar))
      wbfty = field_type_span(cx.decls, cx.src, bent.sns, bent.snl, fns, fnl, deref(cx.mar))
    }
    ## PACKED has precedence over the standard direct-scalar predicate: a packed scalar struct
    ## must retain its packed cursor for by-reference stores.
    wbstd := not wbpk and std_struct_has_direct_byte_layout(cx.decls, cx.src, bent.sns, bent.snl, deref(cx.mar))
    if wbstd {
      wbbo = standard_field_byte_offset(cx.decls, cx.src, bent.sns, bent.snl, fns, fnl, deref(cx.mar))
      wbfty = field_type_span(cx.decls, cx.src, bent.sns, bent.snl, fns, fnl, deref(cx.mar))
    }
    wbaes := array_elem_span(cx.src, wbfty.s, wbfty.n)
    wb_agg := wbaes.n != 0 or (wbfty.n != 0 and (str_at((cx.src + wbfty.s), wbfty.n) == "str" or struct_decl_of(cx.decls, cx.src, wbfty.s, wbfty.n) >= 0 or enum_decl_of(cx.decls, cx.src, wbfty.s, wbfty.n) >= 0))
    if wbpk and wbbo >= 0 and not wb_agg {
      emit_image_f32_narrow(sb, cx.src, wbfty.s, wbfty.n)
      emit_packed_store_rax(sb, scalar_byte_size(cx.src, wbfty.s, wbfty.n), wbbo, packed_field_endian(cx.decls, cx.src, bent.sns, bent.snl, fns, fnl) == 1)
    } else if wbstd and wbbo >= 0 and not wb_agg {
      emit_image_f32_narrow(sb, cx.src, wbfty.s, wbfty.n)
      emit_packed_store_rax(sb, scalar_byte_size(cx.src, wbfty.s, wbfty.n), wbbo, false)
    } else if wbstd {
      panic("selfhost: a standard-layout aggregate field write through a by-reference parameter needs a byte-aware aggregate value path; use indexed byte writes or a supported scalar field")
    } else {
    refuse_whole_array_store(fv, p7t.s, p7t.n, false, cx)
    push_str(sb, "  popq %rbx\n  movq %rbx, ")
    push_int(sb, fi * 8)
    push_str(sb, "(%rax)\n")
    }
  } else {
    ## A single-hop LOCAL struct-field write `g.f = v`. A MULTI-WORD field — a `str` (2-word
    ## {ptr,len}), an `enum` (disc + payload), or a nested STRUCT of >1 word — delivers ALL its
    ## words through the shared `emit_local_field_agg_store` (a scalar store would drop the rest,
    ## a silent word-0-only miscompile). A single scalar word (`emit_local_field_agg_store`
    ## returns false) keeps the byte-identical one-word store below.
    fslot := field_slot_of_name(bns, bnl, fns, fnl, cx)
    mut fw_handled := false
    if bent.ek == 2 {
      fts := field_type_span(cx.decls, cx.src, bent.sns, bent.snl, fns, fnl, deref(cx.mar))
      ## §8 `@packed` LOCAL field write: the local reservation is still word-sized, but the value
      ## lives at its packed byte cursor. The standard S4 predicate also matches packed scalar
      ## structs, so this branch must win before the standard-layout path; otherwise `p.b = v`
      ## writes at the natural padded offset instead of the packed offset (a silent corruption).
      pkw := is_packed(cx.decls, cx.src, bent.sns, bent.snl)
      if pkw {
        pbo := packed_field_byte_offset(cx.decls, cx.src, bent.sns, bent.snl, fns, fnl, deref(cx.mar))
        paes := array_elem_span(cx.src, fts.s, fts.n)
        pmulti := paes.n != 0 or (fts.n != 0 and (str_at((cx.src + fts.s), fts.n) == "str" or struct_decl_of(cx.decls, cx.src, fts.s, fts.n) >= 0 or enum_decl_of(cx.decls, cx.src, fts.s, fts.n) >= 0))
        if pmulti { panic("selfhost: a @packed local aggregate field write needs its byte-aware aggregate value path; use a supported scalar field") }
        if pbo >= 0 {
          emit_store_value(fv, fdt, sb, cx, a, nl)
          emit_image_f32_narrow(sb, cx.src, fts.s, fts.n)
          push_str(sb, "  popq %rax\n")
          psz := scalar_byte_size(cx.src, fts.s, fts.n)
          peb := packed_field_endian(cx.decls, cx.src, bent.sns, bent.snl, fns, fnl) == 1
          if peb and psz == 2 { push_str(sb, "  rolw $8, %ax\n") }
          else if peb and psz == 4 { push_str(sb, "  bswap %eax\n") }
          else if peb and psz == 8 { push_str(sb, "  bswap %rax\n") }
          if psz == 1 { push_str(sb, "  movb %al, -") }
          else if psz == 2 { push_str(sb, "  movw %ax, -") }
          else if psz == 4 { push_str(sb, "  movl %eax, -") }
          else { push_str(sb, "  movq %rax, -") }
          push_int(sb, i64((bent.off + 1) * 8) - pbo)
          push_str(sb, "(%rbp)\n")
          fw_handled = true
        }
      } else if std_struct_has_direct_byte_layout(cx.decls, cx.src, bent.sns, bent.snl, deref(cx.mar)) {
        sbo := standard_field_byte_offset(cx.decls, cx.src, bent.sns, bent.snl, fns, fnl, deref(cx.mar))
        saes := array_elem_span(cx.src, fts.s, fts.n)
        smulti := saes.n != 0 or (fts.n != 0 and (str_at((cx.src + fts.s), fts.n) == "str" or struct_decl_of(cx.decls, cx.src, fts.s, fts.n) >= 0 or enum_decl_of(cx.decls, cx.src, fts.s, fts.n) >= 0))
        ## CLAYOUT S3(b) — the whole-child write `o.inner = S(…)` uses the SAME byte-precise
        ## whole-value writer as the construction path, at the child's §6.1 offset inside `o`. Its
        ## domain is `std_struct_is_byte_writable`, defined once in `lower_layout` and asked by all
        ## four backends, so the child's image here is the image every reader resolves. The
        ## `layout_struct_is_word_stored` branch below stays for a child the byte writer has no store
        ## for (a `[u64; N]`, `str` or enum field) but whose word offsets ARE its §6.1 offsets.
        if smulti and struct_decl_of(cx.decls, cx.src, fts.s, fts.n) >= 0 and layout_kind_is_byte(layout_kind(cx.decls, cx.src, bent.sns, bent.snl, deref(cx.mar))) and std_struct_is_byte_writable(cx.decls, cx.src, fts.s, fts.n, deref(cx.mar)) {
          if sbo < 0 { panic("selfhost: a standard-layout aggregate field write has no byte offset for its child") }
          emit_standard_value(fv, i64(bent.off), sbo, sb, cx, a, nl)
          fw_handled = true
        } else if smulti and struct_decl_of(cx.decls, cx.src, fts.s, fts.n) >= 0 and layout_kind_is_byte(layout_kind(cx.decls, cx.src, bent.sns, bent.snl, deref(cx.mar))) and layout_struct_is_word_stored(cx.decls, cx.src, fts.s, fts.n, deref(cx.mar)) {
          ## An aggregate struct field starts at the shared standard byte offset. For the current
          ## frame representation its word-0 address is expressible when that offset is aligned;
          ## delegate the RHS literal to the same recursive constructor used by a top-level value.
          ## The two extra gates are the same pair `emit_standard_assign` carries: the ROOT must be
          ## the BYTE tier by the ORACLE (a `@packed` root belongs to `emit_packed_assign`), and the
          ## CHILD must be word-stored, because `emit_struct_assign` is the word-granular constructor
          ## and any other child representation would be written by one emitter and read by another.
          ## Other aggregate kinds and unaligned children remain a located fail-loud boundary.
          if sbo < 0 or (sbo / 8) * 8 != sbo { panic("selfhost: a standard-layout aggregate field write needs an 8-byte-aligned child in this slice") }
          if struct_lit_info(fv).is_s {
            emit_struct_assign(fv, i64(bent.off) - sbo / 8, sb, cx, a, nl)
            fw_handled = true
          } else { panic("selfhost: a standard-layout aggregate field write needs a struct literal in this slice") }
        } else if smulti {
          panic("selfhost: a standard-layout aggregate field write needs a byte-aware aggregate value path; use indexed byte writes or a supported scalar field")
        } else if sbo >= 0 {
          emit_store_value(fv, fdt, sb, cx, a, nl)
          emit_image_f32_narrow(sb, cx.src, fts.s, fts.n)
          push_str(sb, "  popq %rax\n")
          ssz := scalar_byte_size(cx.src, fts.s, fts.n)
          if ssz == 1 { push_str(sb, "  movb %al, -") }
          else if ssz == 2 { push_str(sb, "  movw %ax, -") }
          else if ssz == 4 { push_str(sb, "  movl %eax, -") }
          else { push_str(sb, "  movq %rax, -") }
          push_int(sb, i64((bent.off + 1) * 8) - sbo)
          push_str(sb, "(%rbp)\n")
          fw_handled = true
        }
      } else {
        fw_handled = emit_local_field_agg_store(fv, fslot, fts.s, fts.n, sb, cx, a, nl)
      }
    }
    if fw_handled == false {
      emit_store_value(fv, fdt, sb, cx, a, nl)
      push_str(sb, "  popq %rax\n  movq %rax, -")
      push_int(sb, (fslot + 1) * 8)
      push_str(sb, "(%rbp)\n")
    }
  }
  }
}
## #1237 — the WHOLE word count of a `deref(p) = f()` store whose right-hand side is a CALL that
## delivers a multi-word aggregate in the return registers and whose pointee resolves to that
## aggregate; 0 for every other shape, so each keeps the lowering it has today byte-for-byte.
## Memory §4.3 (spec v1.8.0): `deref(p)` in value context loads; `deref(p) = v` STORES — and §4.6
## fixes that the store happens "at the addressed location, honoring the place's type". The place's
## type is the POINTEE, so the store covers the whole pointee; Codegen §4 makes an aggregate copy a
## byte copy by the layout rule (Types §6). A one-word store of a multi-word aggregate is therefore a
## wrong value (I11), never a legal narrowing. The register budget bounds this slice: `emit_retreg`
## reaches %r11 (7 words), and a wider result arrives through the hidden sret pointer, which this
## store does not stage — those answer 0 here and keep the path they had (the residual, recorded on
## the PR).
deref_call_agg_store_words := fn(val : ptr(Expr), dvps : CSpan, cx : ptr(LCtx), a : rt::Arena) -> usize {
  if dvps.n == 0 { return 0 }
  mut w : usize = 0
  if struct_decl_of(cx.decls, cx.src, dvps.s, dvps.n) >= 0 {
    if struct_ret_call(val, cx.decls, cx.src, a) == false or sret_ret_call(val, cx.decls, cx.src, a) { return 0 }
    w = struct_words(cx.decls, cx.src, dvps.s, dvps.n, deref(cx.mar))
  } else if enum_decl_of(cx.decls, cx.src, dvps.s, dvps.n) >= 0 {
    if enum_ret_call_d(val, cx.decls, cx.src, deref(cx.mar)) == false or enum_sret_ret_call(val, cx.decls, cx.src, a) { return 0 }
    w = 1 + enum_inst_words(cx.decls, cx.src, dvps.s, dvps.n, deref(cx.mar))
  } else {
    return 0
  }
  if w < 2 or w > 7 { return 0 }
  w
}

## The `Stmt::DerefAssign` arm of `emit_stmts`, moved out verbatim (Step 4.1). A `deref(p) = v` store
## through a pointer. The arm's payload binding is spelled `ptr` at the match site; the parameter is
## `dptr` so it cannot shadow the `ptr(T)` type constructor in its own signature. Caller keeps
## `s = nx`. Touches no module global.
pub emit_st_deref_assign := fn(dptr : ptr(Expr), val : ptr(Expr), in out sb : strbuf::StrBuf, cx : ptr(LCtx), a : rt::Arena, in out nl : usize) {
  vw := deref_store_words(val, cx)
  ## §7 VIEW STORE — the destination pointee is a `str` / `[T]`, i.e. the two-word `{dptr, len}`
  ## PAIR itself, so the store must move BOTH words. The scalar path below moves ONE, and for a
  ## by-ref `str` source (a generic `x : T` parameter at `T = str`, whose slot holds a POINTER to
  ## the caller's pair) that one word is the POINTER TO THE PAIR — a stack address — so a
  ## `Vec(str)` element read back a stale frame address and a garbage length: a silent wrong
  ## value. `emit_str_pair` materializes the pair (dptr deeper, len on top) for every str source
  ## shape (literal, local, by-ref param, field, element, `deref`), then both words are stored at
  ## the ascending pointee offsets the pair READ uses. Gated on the destination pointee resolving
  ## to a view through the generic instance — `src/`'s `deref(p) = v` stores are all scalar or
  ## struct pointees, so this is fixpoint-neutral.
  if call_ret_pointee_unresolved(dptr, cx.decls, cx.src, a) { reject_call_pointee_unresolved(dptr, cx.src) }
  dvps := deref_dest_pointee_span(dptr, cx)
  ## #1237 — the whole-pointee word count when the source is an aggregate-returning CALL (0 otherwise).
  dcaws := deref_call_agg_store_words(val, dvps, cx, a)
  ## #1992: the type stored, for the byte count of every arm below that moves whole words.
  dsty := deref_store_type(dptr, val, cx)
  if dvps.n != 0 and is_view_type(cx.src, dvps.s, dvps.n) {
    vsave := cx.agg_next
    vh := emit_deref_place_keep(dptr, sb, cx, a, nl)
    emit_str_pair(val, sb, cx, a, nl)
    emit_store_place_end(vh, sb)
    cx.agg_next = vsave
    push_str(sb, "  popq %rcx\n  popq %rbx\n  movq %rbx, (%rax)\n  movq %rcx, 8(%rax)\n")
  } else if emit_standard_scalar_deref_assign(dptr, val, sb, cx, a, nl) {
    ## The standard byte-layout pointer-target writer above owns direct scalar struct literals. It
    ## returns false for unsupported aggregate fields, preserving the established word paths below.
  } else if slit_scalar_fields(val, cx) {
    ## storing a STRUCT LITERAL through the pointer (`deref(p) = Pt(x, y)`): evaluate each field
    ## and store to `-(k*8)(%rax)` — the down-growing pointee layout matching the field read. Was
    ## a silent BUG: a literal source fell to the scalar path (deref_store_words returns 1 for a
    ## non-Var) and stored ONE garbage word. The dest dptr is saved on the stack across field
    ## evaluation (a field that is a call would clobber a held reg) and peeked per field. Scalar
    ## fields (word k at index k); a nested/wide field is a follow-up.
    emit_gas(dptr, sb, cx, a, nl)
    mut g : Option(ptr(mut Arg)) = struct_lit_fields(val)
    mut k := 0
    ## Each field's DECLARED type, walked in step with the values (declaration order), so a folded
    ## `Option(ptr(T))` field takes its one folded word (`emit_store_value`) — a bare `Option.None` /
    ## `Option.Some(p)` pushed as a scalar is a variant index / the `0` placeholder, not the fold.
    dsl := struct_lit_info(val)
    mut dfd : Option(ptr(mut FieldDecl)) = Option.None
    ddi := struct_decl_of(cx.decls, cx.src, dsl.ss, dsl.sl)
    if ddi >= 0 { dfd = (deref(lower_ctx::decl_at(Decl, rt::vec_get(deref(cx.decls), usize(ddi))))).fields_head }
    loop {
      match g {
        Some(gq) => {
          ga := deref(arg_p(gq))
          mut dft := CSpan(s = 0, n = 0)
          match dfd {
            Some(dfq) => {
              dfn := deref(fld_p(dfq))
              dsub := subst_field_ty(cx.decls, cx.src, dsl.ss, dsl.sl, dfn.ts, dfn.tl, deref(cx.mar))
              dft = CSpan(s = dsub.s, n = dsub.n)
              dfd = dfn.next
            }
            None => {}
          }
          emit_store_value(ga.e, dft, sb, cx, a, nl)
          push_str(sb, "  popq %rcx\n  movq (%rsp), %rax\n  movq %rcx, ")
          push_int(sb, i64(k * 8))
          push_str(sb, "(%rax)\n")
          k = k + 1
          g = ga.next
        }
        None => { break }
      }
    }
    push_str(sb, "  popq %rax\n")
  } else if struct_lit_info(val).is_s or (enum_lit_info(val).is_e and elit_word_payloads(val, cx) == false) {
    ## #892 — an aggregate literal with a component wider than one word, or one whose word is not its
    ## plain value (a folded `Option.Some(p)` / `Option.None`): `emit_agg_lit_temp` builds it with the
    ## complete frame writer, then the words are copied to the pointee (`emit_agg_lit_temp`'s note).
    ## #1992: a byte-layout struct's block is its image, and exactly the image's bytes are copied.
    lnw := agg_lit_store_words(val, CSpan(s = dvps.s, n = dvps.n), cx, a)
    if lnw == 0 { panic("selfhost: storing an aggregate literal through a pointer whose pointee width does not resolve — bind the value to a typed local first") }
    lsave := cx.agg_next
    lh := emit_deref_place_keep(dptr, sb, cx, a, nl)
    lbase := emit_agg_lit_temp(val, lnw, sb, cx, a, nl)
    emit_store_place_end(lh, sb)
    emit_frame_block_rbx(sb, lbase)
    emit_bytes_to_place(sb, 0, whole_value_bytes(dsty.s, dsty.n, lnw, cx, a))
    cx.agg_next = lsave
  } else if elit_word_payloads(val, cx) {
    ## storing an ENUM LITERAL with scalar payloads through the pointer (`deref(p) = E.V(x)`): the
    ## discriminant at word 0, each scalar payload at words 1.. — all at `-(k*8)(%rax)`, the
    ## down-growing pointee layout the enum match reads. Was the scalar path → one garbage word.
    ## A struct/str/nested-enum payload is deferred (falls to the slow path). The dest dptr is saved
    ## on the stack and peeked per word (a payload that is a call would clobber a held reg).
    ef := enum_lit_full(val)
    disc := variant_index(cx.decls, cx.src, ef.es, ef.el, ef.vs, ef.vl, deref(cx.mar))
    emit_gas(dptr, sb, cx, a, nl)
    push_str(sb, "  movq $")
    push_int(sb, disc)
    push_str(sb, ", %rcx\n  movq (%rsp), %rax\n  movq %rcx, (%rax)\n")
    mut g : Option(ptr(mut Arg)) = ef.phead
    mut k := 1
    loop {
      match g {
        Some(gq) => {
          ga := deref(arg_p(gq))
          emit_gas(ga.e, sb, cx, a, nl)
          push_str(sb, "  popq %rcx\n  movq (%rsp), %rax\n  movq %rcx, ")
          push_int(sb, i64(k * 8))
          push_str(sb, "(%rax)\n")
          k = k + 1
          g = ga.next
        }
        None => { break }
      }
    }
    push_str(sb, "  popq %rax\n")
  } else if vw > 1 {
    ## storing a WHOLE multi-word struct through the pointer: load the destination word-0
    ## address into %rax, then copy each of the struct local's words to `-(k*8)(%rax)` — the
    ## down-growing aggregate layout (word k at a LOWER address), matching the by-ref field
    ## read (`-(fi*8)(%rax)`). The source struct local's word k is at slot `off+k`.
    sv := var_name_span(val)
    ent := deref(svec_at(SlotEntry, cx.slots, entry_of(cx.slots, cx.src, sv.s, sv.n)))
    emit_gas(dptr, sb, cx, a, nl)
    push_str(sb, "  popq %rax\n")
    if ent.is_ref {
      ## the source is a BY-REFERENCE struct (its slot holds a POINTER to the words).
      push_str(sb, "  movq -")
      push_int(sb, i64((ent.off + 1) * 8))
      push_str(sb, "(%rbp), %rbx\n")
    } else { emit_frame_block_rbx(sb, i64(ent.off)) }
    emit_bytes_to_place(sb, 0, whole_value_bytes(dsty.s, dsty.n, vw, cx, a))
  } else if ptr_var_agg_words(dptr, cx) > 1 and unchecked bitcast(usize, deref_inner_expr(val)) != 0 {
    ## POINTEE→POINTEE whole-struct store `deref(vd) = deref(vs)` where BOTH `vd` and `vs` are
    ## pointer-to-struct (ek 7) — the generic-container element MOVE (`omap_grow` / `omap_insert`
    ## shift with a struct value type, `V` monomorphized to a multi-word struct). The scalar path
    ## (`deref_store_words` returns 1 for a `deref(…)` source) copied ONLY word 0. Load the source
    ## base into %rbx and the dest base into %rax, then copy each of the pointee struct's words
    ## (`+k*8` — the ascending pointee layout the by-ref field read / `deref(p)` load use). Gated on
    ## the DEST being an ek-7 multi-word struct pointer, so `src/`'s `deref(dp) = deref(sp)` through
    ## a `ptr(mut usize)` (ek 0 → 0 words) stays on the scalar path → fixpoint-neutral.
    dw2 := ptr_var_agg_words(dptr, cx)
    srcp := deref_inner_expr(val)
    psave := cx.agg_next
    ph := emit_deref_place_keep(dptr, sb, cx, a, nl)
    emit_gas(srcp, sb, cx, a, nl)
    push_str(sb, "  popq %rbx\n")
    emit_store_place_end(ph, sb)
    cx.agg_next = psave
    emit_bytes_to_place(sb, 0, whole_value_bytes(dsty.s, dsty.n, dw2, cx, a))
  } else if ptr_var_agg_words(dptr, cx) > 1 and expr_is_branch(val) {
    ## `deref(p) = if/match …` into a MULTI-WORD pointee — the scalar store path below moves only
    ## word 0 (a silent word-drop; a struct-lit / var / pointee source is handled by the arms above,
    ## but a BRANCH value is neither). Fail LOUD rather than truncate. Tightly gated on an ek-7
    ## multi-word DEST + an if/match source, so every scalar store (`deref(p) = x`) and the existing
    ## multi-word source paths are unaffected → fixpoint-neutral.
    panic("selfhost: a whole-STRUCT store through a pointer from an if/match BRANCH (`deref(p) = if …`) is unsupported (the scalar store path would drop words) — bind the branch value to a local first (`t := if …`), then `deref(p) = t`")
  } else if dcaws > 1 {
    ## #1237 — `deref(p) = f()` where `f` returns a multi-word aggregate. The scalar path below keeps
    ## only word 0, so the pointee's tail stayed whatever it held: `s1.al` answered 40 for 42
    ## (`q.a + q.b`, `b` never written) and `e2.al` answered 9 for 42 (the discriminant of the
    ## PREVIOUS store's payload, read back as variant `A`). Deliver EVERY word: stage what the call
    ## leaves in `emit_retreg(k)` into an agg-temp block, then copy the block whole to the pointee at
    ## the ascending offsets every by-reference aggregate read uses. The same two steps the multi-word
    ## FIELD-through-a-pointer store in `emit_st_field_path_assign` uses, and the pointee dual of the
    ## `vw > 1` struct-local arm above. The pointer is evaluated first, then the call (Memory §1.6).
    dsave := cx.agg_next
    dh := emit_deref_place_keep(dptr, sb, cx, a, nl)
    dabase := agg_alloc_words(cx, dcaws)
    if struct_ret_call(val, cx.decls, cx.src, a) {
      emit_struct_value(val, sb, cx, a, nl)
    } else {
      emit_enum_value(val, sb, cx, a, nl)
    }
    for k in 0..dcaws {
      push_str(sb, "  movq ")
      emit_retreg(sb, k)
      push_str(sb, ", -")
      push_int(sb, (dabase - i64(k) + 1) * 8)
      push_str(sb, "(%rbp)\n")
    }
    emit_store_place_end(dh, sb)
    emit_frame_block_rbx(sb, dabase)
    emit_bytes_to_place(sb, 0, whole_value_bytes(dsty.s, dsty.n, dcaws, cx, a))
    cx.agg_next = dsave
  } else if emit_deref_place_copy(dptr, val, dsty, sb, cx, a, nl) {
    ## #1992: the arm above copied a struct or enum named by a place, or refused a longer value it cannot reach.
  } else {
    ## The pointer first, then the value (Memory §1.6).
    ssave := cx.agg_next
    sh := emit_deref_place_keep(dptr, sb, cx, a, nl)
    short := dsty.n != 0 and struct_decl_of(cx.decls, cx.src, base_type_name(cx.src, dsty.s, dsty.n).s, base_type_name(cx.src, dsty.s, dsty.n).n) >= 0 and struct_words(cx.decls, cx.src, dsty.s, dsty.n, a) <= 1
    branch := short and struct_words(cx.decls, cx.src, dsty.s, dsty.n, a) == 1 and emit_branch_struct_word(val, sb, cx, a, nl)
    if not branch { emit_gas(val, sb, cx, a, nl) }
    ## Narrow the store to the pointee width for a KNOWN sub-word scalar pointer (`ptr(u8)`
    ## etc.); word-sized / unknown keeps the full 8-byte `movq` (else the 7 neighbouring bytes
    ## are clobbered).
    ## #1992: a struct of one word or none stores its own bytes.
    if short {
      emit_store_place_end(sh, sb)
      push_str(sb, "  movq %rax, %rbx\n  popq %rax\n")
      emit_word_part_store(sb, 0, whole_value_bytes(dsty.s, dsty.n, struct_words(cx.decls, cx.src, dsty.s, dsty.n, a), cx, a))
    } else {
      emit_store_place_end(sh, sb)
      push_str(sb, "  popq %rbx\n")
      emit_deref_store(sb, deref_store_bytes(dptr, cx))
    }
    cx.agg_next = ssave
  }
}
## An `f32` in a byte-layout image is its own four bytes (Types §6.1), and this emitter carries every float as
## an `f64`. These convert the value on top of the stack: the first after a load from the image, the second
## before a store into it. Both leave a value of another type alone.
pub emit_image_f32_widen := fn(in out sb : strbuf::StrBuf, src : ptr(u8), ts : usize, tl : usize) {
  if tl == 3 and str_at((src + ts), 3) == "f32" { push_str(sb, "  cvtss2sd (%rsp), %xmm0\n  movsd %xmm0, (%rsp)\n") }
}
pub emit_image_f32_narrow := fn(in out sb : strbuf::StrBuf, src : ptr(u8), ts : usize, tl : usize) {
  if tl == 3 and str_at((src + ts), 3) == "f32" { push_str(sb, "  cvtsd2ss (%rsp), %xmm0\n  movss %xmm0, (%rsp)\n") }
}
## Pop a value into the `sz`-byte scalar at `-disp(%rbp)`: its own bytes, no neighbour's.
emit_frame_sized_store := fn(in out sb : strbuf::StrBuf, sz : usize, disp : i64) {
  push_str(sb, "  popq %rax\n")
  if sz == 1 { push_str(sb, "  movb %al, -") }
  else if sz == 2 { push_str(sb, "  movw %ax, -") }
  else if sz == 4 { push_str(sb, "  movl %eax, -") }
  else { push_str(sb, "  movq %rax, -") }
  push_int(sb, disp)
  push_str(sb, "(%rbp)\n")
}
## The `Stmt::FieldPathAssign` arm of `emit_stmts`, moved out verbatim (Step 4.1). A nested
## `o.i.v = <expr>` store resolved through `field_slot`; the caller keeps `s = nx`.
## Touches no module global.
pub emit_st_field_path_assign := fn(pl : ptr(Expr), v : ptr(Expr), in out sb : strbuf::StrBuf, cx : ptr(LCtx), a : rt::Arena, in out nl : usize) {
  fp := field_place_parts(pl)
  ## #797 — the leaf field's declared type, so a folded `Option(ptr(T))` leaf takes its one folded word.
  pdt := field_path_dest_ty(pl, cx, a)
  ## `GLOBAL.f1.f2… = val` (any depth) — store into a field of a nested struct field of a
  ## mutable-global struct at `LABEL + off*8` (offset via `global_place`). A SCALAR final field is a
  ## single-word store; a multi-word final field (enum / str / nested struct, `STATE.i.sub = P(…)`)
  ## goes through `emit_global_agg_store`. The default path below writes a LOCAL frame slot
  ## (`field_slot`), a silent no-op for a global base. Write dual of the nested global-field READ.
  mut fpa_done := false
  ## STANDARD BYTE LAYOUT — a scalar leaf of a nested local field path. Resolve the complete
  ## declaration-order byte offset before the old word-slot fallback can count a compressed array
  ## as N separate words. Aggregate leaves remain fail-loud in this scalar path.
  s3wpath := standard_field_path(pl, cx.slots, cx.decls, cx.src, a)
  if s3wpath.ok {
    s3warr := array_elem_span(cx.src, s3wpath.ts, s3wpath.tl)
    mut s3wagg := s3warr.n != 0
    if s3wpath.tl != 0 and (str_at((cx.src + s3wpath.ts), s3wpath.tl) == "str" or struct_decl_of(cx.decls, cx.src, s3wpath.ts, s3wpath.tl) >= 0 or enum_decl_of(cx.decls, cx.src, s3wpath.ts, s3wpath.tl) >= 0) { s3wagg = true }
    if s3wagg { panic("selfhost: a standard-layout nested aggregate field write needs its aggregate store consumer") }
    emit_store_value(v, pdt, sb, cx, a, nl)
    emit_image_f32_narrow(sb, cx.src, s3wpath.ts, s3wpath.tl)
    emit_frame_sized_store(sb, scalar_byte_size(cx.src, s3wpath.ts, s3wpath.tl), i64((s3wpath.root + 1) * 8) - s3wpath.bo)
    fpa_done = true
  }
  ## CLAYOUT S3(d) — the WRITE dual of the byte-tier array-element read: `xs[i].inner.b = v` (any
  ## depth). Same resolver, same offsets, opposite direction — which is the point: a place written here
  ## and read by the `s3dr` arm cannot disagree, because both take every hop from
  ## `layout_field_offset_bytes` and the element address from `emit_index_addr`. The store is SIZED to
  ## the leaf's own width, so writing a `u16` leaf leaves its neighbours alone; a `movq` here would
  ## clobber the next three fields. Placed before the two word-offset arms below (they compose
  ## `field_word_offset * 8`) and after the `s3wpath` block, whose `Var` root can never be an `Index`.
  if fpa_done == false {
    s3dw := std_idx_path(pl, cx.slots, cx.decls, cx.src, a)
    if s3dw.ok {
      if std_idx_leaf_is_agg(cx.decls, cx.src, s3dw.ts, s3dw.tl) {
        panic("selfhost: writing a whole AGGREGATE field of a byte-layout array element (`xs[i].inner = …` where the field is a struct, str, enum or array) has no byte-precise store in this slice — write a scalar leaf, index a byte array element, or build the whole element (`xs[i] = Elem(…)`)")
      }
      emit_store_value(v, pdt, sb, cx, a, nl)
      emit_index_addr(s3dw.arr, s3dw.idx, sb, cx, a, nl)
      emit_image_f32_narrow(sb, cx.src, s3dw.ts, s3dw.tl)
      emit_packed_store_rax(sb, scalar_byte_size(cx.src, s3dw.ts, s3dw.tl), s3dw.bo, false)
      fpa_done = true
    }
  }
  ## `local.array[index].field = value` is represented as a FieldPathAssign whose base is
  ## `Index(Field(local, array), index)`. Reuse the array-field address emitter and the
  ## element-type-aware field offset resolver for this deeper fixed-array path.
  ## GUARDED by `fpa_done`, like every other arm in this fn: the standard-byte block above already
  ## emitted a complete store when it fired, and a second emission here would store the value twice
  ## (to two different places). Unreachable today only because `standard_field_path` refuses an
  ## `Index` root — one place-form away from a real double emission.
  fidx := field_base_index(fp.base)
  if fpa_done == false and fidx.is_ix {
    ffib := field_index_base(fidx.arr, cx)
    if ffib.is_fld {
      foh := idx_field_hop(fidx.arr, fidx.idx, fp.fs, fp.fl, cx)
      emit_store_value(v, pdt, sb, cx, a, nl)
      emit_idx_field_addr(fidx.arr, fidx.idx, foh.off, sb, cx, nl)
      emit_place_store(sb, cx.src, foh.ts, foh.tl, foh.byte, 0)
      fpa_done = true
    }
  }
  ## `xs[i].agg1.agg2….leaf = v` — a DEEPER array-element nested-field WRITE (`fp.base` a `Field`
  ## chain rooted at an array-element `Index`). The store dual of the `ddif` READ: compose the
  ## COMBINED element→field word offset, emit the value, compute the leaf ADDRESS, store it. The
  ## default `field_slot` fallback returns -1 for this shape → a store to `-0(%rbp)` (corrupts the
  ## saved frame pointer and DROPS the write, a silent no-op). Scalar leaf only; a multi-word /
  ## non-plain-struct chain already failed loud in `resolve_deep_idx_field`.
  if fpa_done == false {
    wddif := resolve_deep_idx_field(fp.base, fp.fs, fp.fl, cx)
    if wddif.found {
      emit_store_value(v, pdt, sb, cx, a, nl)
      if wddif.byte { emit_image_f32_narrow(sb, cx.src, wddif.ts, wddif.tl) }
      emit_idx_field_addr(wddif.arr, wddif.idx, wddif.bo, sb, cx, nl)
      if wddif.byte { emit_packed_store_rax(sb, scalar_byte_size(cx.src, wddif.ts, wddif.tl), 0, false) }
      else { push_str(sb, "  popq %rbx\n  movq %rbx, (%rax)\n") }
      fpa_done = true
    }
  }
  wgp := global_place(pl, cx, a)
  if wgp.found and global_place_scalar(wgp.ts, wgp.tl, cx) {
    if wgp.byte { refuse_whole_array_store(v, wgp.ts, wgp.tl, true, cx) }
    emit_store_value(v, pdt, sb, cx, a, nl)
    push_str(sb, "  leaq ")
    emit_global_label(sb, cx.decls, cx.src, wgp.gs, wgp.gn)
    push_str(sb, "(%rip), %rax\n")
    emit_place_store(sb, cx.src, wgp.ts, wgp.tl, wgp.byte, wgp.bo)
    fpa_done = true
  } else if wgp.found {
    fpa_done = emit_global_agg_store(v, wgp.gs, wgp.gn, wgp.bo, wgp.byte, wgp.ts, wgp.tl, sb, cx, a, nl)
  }
  ## CLAYOUT P0 — the byte-layout WRITE dual of `bitcast_deref_path`'s pointer-root READ.
  ## Standard structs are packed by declaration order, so `field_word_offset * 8` is not a
  ## valid address for a pointer to one: a later `u8`/`u16` field can sit at byte 1/2, and a
  ## word store would also destroy its neighbours. Evaluate the RHS before the pointer, then
  ## use the same cumulative byte offset and exact scalar width as the reader. Aggregate leaves
  ## stay fail-loud; this arm is limited to scalar leaves and leaves word-tier / packed roots to
  ## the established resolvers below.
  if fpa_done == false {
    bdp := bitcast_deref_path(pl, cx)
    if bdp.ok {
      if std_idx_leaf_is_agg(cx.decls, cx.src, bdp.ts, bdp.tl) {
        panic("selfhost: writing a whole AGGREGATE field through a pointer to a standard-layout struct has no byte-precise store in this slice — write a scalar leaf or build the whole pointee")
      }
      emit_store_value(v, pdt, sb, cx, a, nl)
      emit_gas(bdp.p, sb, cx, a, nl)
      push_str(sb, "  popq %rax\n")
      emit_image_f32_narrow(sb, cx.src, bdp.ts, bdp.tl)
      emit_packed_store_rax(sb, scalar_byte_size(cx.src, bdp.ts, bdp.tl), bdp.bo, false)
      fpa_done = true
    }
  }
  ## `deref(p).field = v` / `deref(node.next).field = v` — a scalar-field WRITE THROUGH a pointer (the
  ## store dual of the `deref(p).f` READ at the `dsb`/`dcf`/`dfps` arms). The default `field_slot`
  ## fallback returns -1 for a `Deref` base, so it stored to `-0(%rbp)` — corrupting the saved frame
  ## pointer and dropping the write (a silent no-op; the parser also previously mis-parsed this shape).
  ## Resolve the pointee struct — an ek-7 ptr LOCAL/PARAM (`wdsb`), a `deref(<call>)` (`wdcf`), or a
  ## `deref(<ptr field>)` (`wdfps`) — evaluate the value, load the pointer, and store the field at
  ## `fi*8(ptr)` (the ASCENDING pointee layout the read uses). Scalar-word field only; an AGGREGATE
  ## (str/struct/enum) field through a pointer is a fail-loud panic, never a silent word-drop.
  if fpa_done == false {
    wdsb := deref_struct_span(fp.base, cx.slots, cx.src)
    wdcf := deref_call_struct_span(fp.base, cx.decls, cx.src, deref(cx.mar))
    wdfps := deref_field_ptrstruct_span(fp.base, cx.slots, cx.decls, cx.src, deref(cx.mar))
    ## `deref(s[i]).field = v` — a WRITE through a POINTER element of a slice/array (`eek == 7`, a
    ## `[ptr(mut b0), …]` slice). The store dual of the `dix` inline READ: `deref_inner_expr(fp.base)`
    ## = the Index `s[i]`, whose scalar read yields the element POINTER, so the shared `else` branch
    ## below (`emit_gas(deref_inner_expr(fp.base))` → pointer) stores at `wfi*8(ptr)` correctly.
    wdix := deref_index_ptrstruct_span(fp.base, cx.slots, cx.src)
    ## `deref(deref(pp)).field = v` — a WRITE through a POINTER-TO-POINTER-to-struct (depth-2). The
    ## store dual of the `dddx` READ: `deref_inner_expr(fp.base)` = the inner `deref(pp)`, whose value
    ## is the `&Struct` pointer, so the shared `else` branch stores at `wfi*8(ptr)`.
    wddx := deref_deref_struct_span(fp.base, cx.slots, cx.src)
    ## GENERIC `deref(s[i]).field = v` over a `Slice(ptr(mut T))` PARAM — the pointee `T` is erased in
    ## the param (no per-instance mono binding), so fail LOUD rather than DROP the write (the default
    ## `field_slot` fallback returns -1 → a store to `-0(%rbp)`, a silent no-op). The concrete eek-7
    ## case (`wdix`) is handled and never reaches this guard.
    if wdix.n == 0 and wddx.n == 0 and deref_index_ptr_param_unresolved(fp.base, cx.slots, cx.src) { panic("selfhost: WRITE `deref(s[i]).field = v` over a generic `Slice(ptr(mut T))` PARAM is not yet supported (the pointee type is erased in the param — pass the element pointer across a call and write in the callee, or use a concrete-typed slice)") }
    mut wsp := CSpan(s = 0, n = 0)
    if wdsb.n != 0 { wsp = wdsb } else if wdcf.n != 0 { wsp = wdcf } else if wdfps.n != 0 { wsp = wdfps } else if wdix.n != 0 { wsp = wdix } else if wddx.n != 0 { wsp = wddx }
    if wsp.n != 0 {
      wfty := field_type_span(cx.decls, cx.src, wsp.s, wsp.n, fp.fs, fp.fl, deref(cx.mar))
      wagg := wfty.n != 0 and (str_at((cx.src + wfty.s), wfty.n) == "str" or struct_decl_of(cx.decls, cx.src, wfty.s, wfty.n) >= 0 or enum_decl_of(cx.decls, cx.src, wfty.s, wfty.n) >= 0)
      wfh := lower_layout::path_hop(cx.decls, cx.src, wsp.s, wsp.n, false, fp.fs, fp.fl, a)
      if not wfh.ok {
        lower_show_src_line(cx.src, fp.fs)
        panic("selfhost: a field (the source line above) written through a pointer has no place this backend resolves")
      }
      if wagg and cx.agg_tmp >= 0 {
        ## MULTI-WORD field (str/struct/enum) written THROUGH a pointer (`deref(p).i = mk()` /
        ## `deref(p).i = if c { … }`). The scalar store below keeps only word 0 — a payload-drop — so
        ## deliver ALL the field's words: materialize the RHS aggregate into the agg-temp block
        ## (down-growing, word j at `-(agg_tmp-j+1)*8`), load the pointee pointer into %r13, then copy
        ## the block's `wfw` words ASCENDING into `(wfi+j)*8(%r13)` (the pointee field layout the
        ## nested READ uses). A struct/enum/str LITERAL, a struct/enum/str-returning CALL, an if/match
        ## branch, AND a struct VAR (both a local one and a by-ref param, read through its pointer) are
        ## all delivered whole; only a wide-SRET / tuple / generic-erased CALL RHS stays fail-loud.
        ## `src/`+`lib/` never write a multi-word field through a pointer this way → fixpoint-neutral.
        wis_str := str_at((cx.src + wfty.s), wfty.n) == "str"
        wis_enum := enum_decl_of(cx.decls, cx.src, wfty.s, wfty.n) >= 0
        mut wfw : usize = 0
        if wis_str { wfw = 2 } else if wis_enum { wfw = 1 + enum_inst_words(cx.decls, cx.src, wfty.s, wfty.n, deref(cx.mar)) } else { wfw = struct_words(cx.decls, cx.src, wfty.s, wfty.n, deref(cx.mar)) }
        mut wdel := false
        ## The pointer waits in the frame while the value is built (Memory §1.6).
        wsave := cx.agg_next
        wh := emit_store_place_begin(Option(ptr(Expr)).None, sb, cx)
        if wdsb.n == 0 {
          emit_gas(deref_inner_expr(fp.base), sb, cx, a, nl)
          push_str(sb, "  popq %rax\n")
          emit_store_place_keep(wh, sb, cx)
        }
        if struct_lit_info(v).is_s { emit_struct_assign(v, cx.agg_tmp, sb, cx, a, nl); wdel = true }
        else if enum_lit_info(v).is_e { emit_enum_assign(v, cx.agg_tmp, sb, cx, a, nl); wdel = true }
        else if str_lit_info(v).is_s { emit_str_assign(v, cx.agg_tmp, sb); wdel = true }
        else if struct_ret_call(v, cx.decls, cx.src, a) and not sret_ret_call(v, cx.decls, cx.src, a) {
          emit_struct_value(v, sb, cx, a, nl)
          for j in 0..wfw { push_str(sb, "  movq "); emit_retreg(sb, j); push_str(sb, ", -"); push_int(sb, i64((usize(cx.agg_tmp) - j + 1) * 8)); push_str(sb, "(%rbp)\n") }
          wdel = true
        }
        else if enum_ret_call_d(v, cx.decls, cx.src, a) and not enum_sret_ret_call(v, cx.decls, cx.src, a) {
          emit_enum_value(v, sb, cx, a, nl)
          for j in 0..wfw { push_str(sb, "  movq "); emit_retreg(sb, j); push_str(sb, ", -"); push_int(sb, i64((usize(cx.agg_tmp) - j + 1) * 8)); push_str(sb, "(%rbp)\n") }
          wdel = true
        }
        else if str_ret_call(v, cx.decls, cx.src, deref(cx.mar)) {
          emit_struct_value(v, sb, cx, a, nl)
          for j in 0..usize(2) { push_str(sb, "  movq "); emit_retreg(sb, j); push_str(sb, ", -"); push_int(sb, i64((usize(cx.agg_tmp) - j + 1) * 8)); push_str(sb, "(%rbp)\n") }
          wdel = true
        }
        else if var_agg_info(v, cx.slots, cx.src).ek == 2 {
          ## struct VAR RHS (`deref(p).i = nv`) — stage the var's `wfw` words into the agg-temp block.
          ## Each word is a straight-line `movq` pair emitted directly in THIS emit arm; the `for j`
          ## loop runs at COMPILE time (in a pre-existing emit fn the seed lowers correctly), so the
          ## emitted code is fully UNROLLED — NOT the extracted-helper loop the seed collapses to a
          ## single word. A LOCAL struct's word k is contiguous in the frame at `push_frame_word(off,
          ## k)`; a BY-REF struct PARAM (`v : Inner` is passed by-ref = a POINTER to the caller's
          ## Inner) has its word k at `k*8(vptr)` — load the param pointer (emit_agg_base_addr → %rax)
          ## and read THROUGH it (the same ascending pointee layout the by-ref Field read/write uses).
          wvn := var_name_span(v)
          wvent := deref(svec_at(SlotEntry, cx.slots, entry_of(cx.slots, cx.src, wvn.s, wvn.n)))
          if wvent.is_ref {
            emit_agg_base_addr(wvent, sb)              ## v's pointer → %rax
            for j in 0..wfw {
              push_str(sb, "  movq ")
              push_int(sb, i64(j * 8))
              push_str(sb, "(%rax), %rcx\n  movq %rcx, -")
              push_int(sb, i64((usize(cx.agg_tmp) - j + 1) * 8))
              push_str(sb, "(%rbp)\n")
            }
          } else {
            for j in 0..wfw {
              push_str(sb, "  movq -")
              push_frame_word(sb, wvent.off, j)
              push_str(sb, "(%rbp), %rcx\n  movq %rcx, -")
              push_int(sb, i64((usize(cx.agg_tmp) - j + 1) * 8))
              push_str(sb, "(%rbp)\n")
            }
          }
          wdel = true
        }
        else {
          wmak := match_if_agg_kind(v, cx.decls, cx.src, a)
          if wmak.kind != 0 {
            wmi := match_info(v)
            if wmi.is_m { emit_val_match_to_local(wmi.scrut, wmi.head, cx.agg_tmp, sb, cx, a, nl) }
            else { wii := if_info(v); emit_val_if_to_local(wii.cond, wii.then_e, wii.else_e, cx.agg_tmp, sb, cx, a, nl) }
            wdel = true
          }
        }
        if wdel == false { panic("selfhost: an AGGREGATE-field write through a pointer (`deref(p).f = v`) from this RHS kind (a wide-SRET / tuple / generic-erased call) is unsupported — bind the RHS to a local first, or use a field literal") }
        if wdsb.n != 0 {
          wpv := deref_var_span(fp.base)
          wpent := deref(svec_at(SlotEntry, cx.slots, entry_of(cx.slots, cx.src, wpv.s, wpv.n)))
          push_str(sb, "  movq -"); push_int(sb, i64((wpent.off + 1) * 8)); push_str(sb, "(%rbp), %r13\n")
        } else {
          emit_store_place_end(wh, sb)
          push_str(sb, "  movq %rax, %r13\n")
        }
        cx.agg_next = wsave
        ## #1992: the field's own bytes, at its place in the pointee.
        if wfh.byte and struct_decl_of(cx.decls, cx.src, wfty.s, wfty.n) >= 0 { need_whole_image(wfty.s, wfty.n, cx, a) }
        emit_frame_block_rbx(sb, cx.agg_tmp)
        push_str(sb, "  movq %r13, %rax\n")
        emit_bytes_to_place(sb, wfh.off, whole_value_bytes(wfty.s, wfty.n, wfw, cx, a))
        fpa_done = true
      } else {
        if wagg { panic("selfhost: an AGGREGATE-field (str/struct/enum) write through a pointer (`deref(p).f = v`) is unsupported here (no agg-temp block reserved) — bind the pointee to a local, or write scalar fields") }
        emit_store_value(v, pdt, sb, cx, a, nl)              ## value → stack
        if wdsb.n != 0 {
          wpv := deref_var_span(fp.base)
          wpent := deref(svec_at(SlotEntry, cx.slots, entry_of(cx.slots, cx.src, wpv.s, wpv.n)))
          push_str(sb, "  movq -")
          push_int(sb, i64((wpent.off + 1) * 8))
          push_str(sb, "(%rbp), %rax\n")
        } else {
          emit_gas(deref_inner_expr(fp.base), sb, cx, a, nl)   ## pointer → stack
          push_str(sb, "  popq %rax\n")
        }
        refuse_whole_array_store(v, wfty.s, wfty.n, wfh.byte, cx)
        emit_place_store(sb, cx.src, wfty.s, wfty.n, wfh.byte, wfh.off)
        fpa_done = true
      }
    }
  }
  ## `<ptr-root>.f1…leaf = v` (depth>=2) — a nested SCALAR field WRITE THROUGH a pointer: a BY-REF
  ## struct param (`a.b.pb = v`) or `deref(p).b.pb = v`. The store dual of the `resolve_nested_ptr_field`
  ## READ. The DEEP-CHAIN LOCAL path below (`field_slot`) resolves a by-ref/deref base to -1 → a store
  ## to `-0(%rbp)` (corrupts the saved frame pointer, DROPS the write — a silent no-op). Load the
  ## pointer (`movq -(off+1)*8(%rbp)`), then store the leaf at its ASCENDING pointee word offset.
  ## Scalar leaf only; a multi-word / @packed chain already failed loud in `resolve_nested_ptr_field`.
  if fpa_done == false {
    wnpf := resolve_nested_ptr_field(fp.base, fp.fs, fp.fl, cx)
    if wnpf.found {
      if empty_struct_type(wnpf.tys, wnpf.tyn, cx) {
        lower_show_src_line(cx.src, fp.fs)
        panic("selfhost: this store of an empty struct through a pointer (the source line above) is not lowered here — drop the store, it writes no bytes")
      }
      wnent := deref(svec_at(SlotEntry, cx.slots, wnpf.ent_idx))
      emit_store_value(v, pdt, sb, cx, a, nl)                 ## value → stack
      if wnpf.byte { emit_image_f32_narrow(sb, cx.src, wnpf.tys, wnpf.tyn) }
      push_str(sb, "  movq -")
      push_int(sb, i64((wnent.off + 1) * 8))
      push_str(sb, "(%rbp), %rax\n")
      wsz := if wnpf.byte { scalar_byte_size(cx.src, wnpf.tys, wnpf.tyn) } else { usize(8) }
      emit_packed_store_rax(sb, wsz, wnpf.bo, false)
      fpa_done = true
    }
  }
  ## #1992: a scalar of a byte-layout struct nested in a word-tier local, the write dual of the same read.
  if fpa_done == false {
    fbs := frame_byte_scalar(pl, cx)
    if fbs.ok {
      emit_store_value(v, pdt, sb, cx, a, nl)
      emit_image_f32_narrow(sb, cx.src, fbs.ts, fbs.tl)
      emit_frame_sized_store(sb, scalar_byte_size(cx.src, fbs.ts, fbs.tl), fbs.disp)
      fpa_done = true
    }
  }
  ## DEEP-CHAIN LOCAL place `o.mid.inner = v` (`fp.base` a nested `Field`): resolve the final
  ## field's word-0 frame slot via `field_slot` (walks the nested base recursively → the
  ## down-growing inline layout) and its declared TYPE via `base_struct_span` of the parent. A
  ## MULTI-WORD final field (str/enum/nested struct) delivers ALL its words through the shared
  ## `emit_local_field_agg_store` — the scalar default below stored only WORD 0, leaving the
  ## field's other words STALE (a Priority-1 silent miscompile, the deep-chain dual of the
  ## single-hop `FieldAssign` multi-word field store). A single scalar word keeps the store below
  ## (byte-identical). `src/`+`lib/` do no multi-word deep-chain field whole-assign → neutral.
  if fpa_done == false {
    wfslot := field_slot(fp.base, fp.fs, fp.fl, cx)
    wbt := base_struct_span(fp.base, cx)
    if wfslot >= 0 and wbt.n != 0 {
      wfts := field_type_span(cx.decls, cx.src, wbt.s, wbt.n, fp.fs, fp.fl, deref(cx.mar))
      if wfts.n != 0 {
        ## A deep-chain `str`/`enum` FINAL field is unsupported END-TO-END — even the nested READ
        ## (`o.mid.name` / `match o.mid.c`) is not lowered — so a whole-assign here can only produce
        ## garbage; refuse it LOUDLY rather than emit a word-0-only (or wrongly-staged) silent store.
        ## The multi-word STRUCT final field IS delivered (via the shared helper); a scalar field
        ## falls to the single-word store below. Flatten a str/enum deep field to a single hop.
        if str_at((cx.src + wfts.s), wfts.n) == "str" or enum_decl_of(cx.decls, cx.src, wfts.s, wfts.n) >= 0 {
          panic("selfhost: a deep-chain str/enum FINAL field whole-assign (`o.mid.f = v`) is unsupported (the nested str/enum field READ is not lowered either) — flatten to a single hop or bind the inner struct to a local")
        }
        if emit_local_field_agg_store(v, wfslot, wfts.s, wfts.n, sb, cx, a, nl) { fpa_done = true }
      }
    }
  }
  if fpa_done == false {
    fslot := field_slot(fp.base, fp.fs, fp.fl, cx)
    ## `field_slot` answers -1 for a place this resolver cannot reach, and `-(-1+1)*8` is `-0(%rbp)`:
    ## the store lands on the SAVED FRAME POINTER and the write is silently dropped. Measured:
    ## `p := ptr(mut o.inner)` (whose address is correct) then `deref(p).x = 41` emitted
    ## `movq %rax, -0(%rbp)` and reading `o.inner.x` back gave the OLD 20 — for a byte-layout struct
    ## and, identically and pre-existing, for an ordinary `struct { pad : u64, inner : Inner }`. Every
    ## arm above that CAN resolve such a place has already run, so reaching here with a negative slot
    ## is exactly the dropped-write case. Reject it located; a store to `-0(%rbp)` is never intended.
    if fslot < 0 {
      lower_show_src_line(cx.src, fp.fs)
      panic("selfhost: this nested field WRITE (the source line above) has no resolvable frame slot — emitting it would store over the saved frame pointer and DROP the write. A pointer taken into an inner aggregate (`p := ptr(mut o.inner)` then `deref(p).f = v`) does not carry its pointee's layout yet; write through the outer place (`o.inner.f = v`) instead.")
    }
    emit_store_value(v, pdt, sb, cx, a, nl)
    push_str(sb, "  popq %rax\n  movq %rax, -")
    push_int(sb, (fslot + 1) * 8)
    push_str(sb, "(%rbp)\n")
  }
}
## #797 — the declared type of the field `ifs` an `a[i].f = v` writes, resolved over the same element type
## `idx_field_hop` resolves (an array field's element, a mixed tuple's own component, else the array's
## uniform element); 0/0 when none resolves. `emit_store_value` asks it for a folded `Option(ptr(T))` field.
index_field_dest_ty := fn(arr : ptr(Expr), idx : ptr(Expr), fs : usize, fl : usize, cx : ptr(LCtx)) -> CSpan {
  ent := deref(svec_at(SlotEntry, cx.slots, index_base_entry(arr, cx.slots, cx.src)))
  fib := field_index_base(arr, cx)
  if fib.is_fld {
    fent := deref(svec_at(SlotEntry, cx.slots, fib.ent_idx))
    afp := field_place_parts(arr)
    aft := field_type_span(cx.decls, cx.src, fent.sns, fent.snl, afp.fs, afp.fl, deref(cx.mar))
    aet := array_elem_span(cx.src, aft.s, aft.n)
    return field_type_span(cx.decls, cx.src, aet.s, aet.n, fs, fl, deref(cx.mar))
  }
  tc := tcomp_find(cx, ent.off, usize(num_lit_value(idx)))
  if tc.estride != 0 and tc.snl != 0 { return field_type_span(cx.decls, cx.src, tc.sns, tc.snl, fs, fl, deref(cx.mar)) }
  field_type_span(cx.decls, cx.src, ent.sns, ent.snl, fs, fl, deref(cx.mar))
}

## The `Stmt::IndexFieldAssign` arm of `emit_stmts`, moved out verbatim (Step 4.1). An `a[i].f = v`
## element-field store. READS the module global `cx.vchk` (the bounds-check gate) and writes no
## global, so no state decision is needed; the caller keeps `s = nx`.
pub emit_st_index_field_assign := fn(fia : ptr(Expr), fii : ptr(Expr), ifs : usize, ifl : usize, fiv : ptr(Expr), in out sb : strbuf::StrBuf, cx : ptr(LCtx), a : rt::Arena, in out nl : usize) {
  ## `ARR[i].f = v` on a mutable STRUCT-array global — store into `.data` at
  ## `LABEL + i*stride*8 + fieldidx*8` (ascending). The global has no frame slot, so this precedes
  ## the frame `emit_idx_field_addr` path (which would compute a bogus %rbp-relative address).
  ## #797 — the element field's declared type, so a folded `Option(ptr(T))` field takes its one folded word.
  idt := index_field_dest_ty(fia, fii, ifs, ifl, cx)
  wivn := var_name_span(fia)
  wgmv := if wivn.n != 0 { mut_global_value(cx.decls, cx.src, wivn.s, wivn.n) } else { unchecked bitcast(ptr(Expr), 0) }
  mut w_done := false
  if unchecked bitcast(usize, wgmv) != 0 and array_lit_info(wgmv).is_a {
    wgmvehi := array_lit_info(wgmv)
    wesli := struct_lit_info(arg_expr_at(wgmvehi.ehead, 0, a))
    if wesli.is_s {
      wfh := lower_layout::path_hop(cx.decls, cx.src, wesli.ss, wesli.sl, false, ifs, ifl, a)
      wft := field_type_span(cx.decls, cx.src, wesli.ss, wesli.sl, ifs, ifl, a)
      if wfh.ok {
        wstride := struct_words(cx.decls, cx.src, wesli.ss, wesli.sl, a)
        emit_store_value(fiv, idt, sb, cx, a, nl)                 ## value → stack
        emit_gas(fii, sb, cx, a, nl)                 ## index → stack (top)
        push_str(sb, "  leaq ")
        emit_global_label(sb, cx.decls, cx.src, wivn.s, wivn.n)
        push_str(sb, "(%rip), %rax\n  popq %rcx\n")
        ## CHECKED BOUNDS (I11 §358): trap an out-of-range index before scaling. Was missing →
        ## `TAB[i].f = v` wrote out of bounds silently.
        if cx.vchk { push_str(sb, "  cmpq $"); push_int(sb, i64(array_lit_info(wgmv).nel)); push_str(sb, ", %rcx\n  jb 1f\n  ud2\n1:\n") }
        push_str(sb, "  imulq $")
        push_int(sb, i64(wstride * 8))
        push_str(sb, ", %rcx\n  addq %rcx, %rax\n")
        emit_place_store(sb, cx.src, wft.s, wft.n, wfh.byte, wfh.off)
        w_done = true
      }
    }
  }
  ## CLAYOUT S3(d) — the DEPTH-1 byte-tier element field WRITE `xs[i].f = v`. Claimed before the
  ## word-offset tail below, whose element address (`emit_idx_field_addr`)
  ## is not the byte-tier one.
  if w_done == false {
    s3d1 := std_idx_one(fia, ifs, ifl, cx)
    if s3d1.ok {
      if std_idx_leaf_is_agg(cx.decls, cx.src, s3d1.ts, s3d1.tl) {
        panic("selfhost: writing a whole AGGREGATE field of a byte-layout array element (`xs[i].inner = …` where the field is a struct, str, enum or array) has no byte-precise store in this slice — write a scalar leaf, index a byte array element, or build the whole element (`xs[i] = Elem(…)`)")
      }
      emit_store_value(fiv, idt, sb, cx, a, nl)
      emit_index_addr(fia, fii, sb, cx, a, nl)
      emit_image_f32_narrow(sb, cx.src, s3d1.ts, s3d1.tl)
      emit_packed_store_rax(sb, scalar_byte_size(cx.src, s3d1.ts, s3d1.tl), s3d1.bo, false)
      w_done = true
    }
  }
  if w_done == false {
    emit_store_value(fiv, idt, sb, cx, a, nl)
    ifh := idx_field_hop(fia, fii, ifs, ifl, cx)
    emit_idx_field_addr(fia, fii, ifh.off, sb, cx, nl)
    emit_place_store(sb, cx.src, ifh.ts, ifh.tl, ifh.byte, 0)
  }
}
## The address of the scalar element `base[idx]` into %rax and the value `v` into %rbx, the element first (Memory
## §1.6) whenever a program can tell.
emit_elem_and_value := fn(base : ptr(Expr), idx : ptr(Expr), v : ptr(Expr), dt : CSpan, in out sb : strbuf::StrBuf, cx : ptr(LCtx), a : rt::Arena, in out nl : usize) {
  if cx.agg_next >= 0 and store_order_shows(elem_store_place(base, idx, cx), v, cx) {
    save := cx.agg_next
    h := emit_store_place_begin(Option(ptr(Expr)).Some(idx), sb, cx)
    emit_index_addr(base, idx, sb, cx, a, nl)
    emit_store_place_keep(h, sb, cx)
    emit_store_value(v, dt, sb, cx, a, nl)
    emit_store_place_end(h, sb)
    push_str(sb, "  popq %rbx\n")
    cx.agg_next = save
    return
  }
  emit_store_value(v, dt, sb, cx, a, nl)
  emit_index_addr(base, idx, sb, cx, a, nl)
  push_str(sb, "  popq %rbx\n")
}
## The same for element `idx` of the `len` scalars of `w` bytes that start at byte `off` of the module global
## `[gs, gs+gn)`; `len == 0` is a length nothing states, and no check.
emit_global_elem_and_value := fn(gs : usize, gn : usize, off : i64, len : i64, w : usize, idx : ptr(Expr), v : ptr(Expr), dt : CSpan, in out sb : strbuf::StrBuf, cx : ptr(LCtx), a : rt::Arena, in out nl : usize) {
  save := cx.agg_next
  ## The index waits in the frame, and is checked after the value.
  h := emit_deref_place_keep(idx, sb, cx, a, nl)
  emit_store_value(v, dt, sb, cx, a, nl)
  emit_store_place_end(h, sb)
  cx.agg_next = save
  push_str(sb, "  popq %rbx\n  movq %rax, %rcx\n")
  if cx.vchk and len > 0 { push_str(sb, "  cmpq $"); push_int(sb, len); push_str(sb, ", %rcx\n  jb 1f\n  ud2\n1:\n") }
  push_str(sb, "  leaq ")
  emit_global_label(sb, cx.decls, cx.src, gs, gn)
  if off != 0 { push_str(sb, "+"); push_int(sb, off) }
  push_str(sb, "(%rip), %rax\n")
  if w == 1 { push_str(sb, "  addq %rcx, %rax\n") } else { push_str(sb, "  leaq (%rax,%rcx,8), %rax\n") }
}
## The `Stmt::IndexAssign` arm of `emit_stmts`, moved out verbatim (Step 4.1). An `arr[i] = v`
## element store. READS the module global `cx.vchk` and writes no global. The arm's
## byte-packed fast path used `s = nx ; continue` to skip the rest; here it is a bare `return`,
## and the caller keeps the single `s = nx`.
pub emit_st_index_assign := fn(ib : ptr(Expr), ii : ptr(Expr), iv : ptr(Expr), in out sb : strbuf::StrBuf, cx : ptr(LCtx), a : rt::Arena, in out nl : usize) {
  ## #808 — the element type of an array whose element is a folded `Option(ptr(T))` (a local, an array
  ## parameter, an array field), so every element store below takes the one folded word.
  fidt := folded_array_elem_of(ib, cx.slots, cx.decls, cx.src, a)
  ## BYTE-PACKED LOCAL ARRAY / TYPED BYTE-SLICE WRITE. The address helper leaves the exact byte
  ## address in %rax and the value in %rbx; store only `%bl` and preserve the seven neighbouring bytes.
  ## CLAYOUT S3(d) — `xs[i].data[j] = v` is one of them: the store dual of the byte-tier element's
  ## byte-array read. `emit_index_addr` leaves the exact byte address, so a single `movb` is the whole
  ## store and the seven neighbouring bytes are preserved. `index_base_is_byte` names every such base.
  if index_base_is_byte(ib, cx, a) {
    emit_elem_and_value(ib, ii, iv, fidt, sb, cx, a, nl)
    push_str(sb, "  movb %bl, (%rax)\n")
    return
  }
  ## (TYP-6) the `xs[i] = <aggregate>` into a scalar-element array soundness net moved UP into
  ## `sema::check_program` (build-path gate).
  ## `GLOBAL[i] = v` on a MUTABLE array global (`TABLE[i] = v`): store into `.data` at
  ## `LABEL + i*8`. Checked FIRST (a module global has no frame slot for `emit_index_addr`).
  gaib := var_name_span(ib)
  gaiv := if gaib.n != 0 { mut_global_value(cx.decls, cx.src, gaib.s, gaib.n) } else { unchecked bitcast(ptr(Expr), 0) }
  mut iga_done := false
  if unchecked bitcast(usize, gaiv) != 0 {
    ## An `embed(...)` initializer is a StrLit, not an ArrayLit. Claim an explicitly typed byte
    ## global here before the ArrayLit-only aggregate ladder below; otherwise it would fall through
    ## to the frame-slot address path and write nowhere near the global.
    if not array_lit_info(gaiv).is_a and global_array_byte_eek(cx.decls, cx.src, gaib.s, gaib.n) != 0 {
      gnel := global_array_len(cx.decls, cx.src, gaib.s, gaib.n, gaiv)
      emit_global_elem_and_value(gaib.s, gaib.n, 0, i64(gnel), 1, ii, iv, fidt, sb, cx, a, nl)
      push_str(sb, "  movb %bl, (%rax)\n")
      iga_done = true
    }
    if array_lit_info(gaiv).is_a {
      ## An explicitly typed BYTE array global keeps the same scalar indexed-assignment ABI
      ## (value + index on the evaluation stack), but its destination is one byte per element.
      ## Claim it before the aggregate/word-global ladder below; the latter would otherwise
      ## emit a word store at `LABEL + i*8`, corrupting adjacent elements.
      gbyte := global_array_byte_eek(cx.decls, cx.src, gaib.s, gaib.n)
      if gbyte != 0 {
        emit_global_elem_and_value(gaib.s, gaib.n, 0, i64(array_lit_info(gaiv).nel), 1, ii, iv, fidt, sb, cx, a, nl)
        push_str(sb, "  movb %bl, (%rax)\n")
        iga_done = true
      }
      gaivehi := array_lit_info(gaiv)
      gaes := struct_lit_info(arg_expr_at(gaivehi.ehead, 0, a))
      sivl := struct_lit_info(iv)
      ## RHS forms this GLOBAL struct-element path supports beyond a struct LITERAL. A struct
      ## GLOBAL array has NO frame slot, so the local-array whole-element arm below (gated on a
      ## slot with `ek == 5`) can never claim it; without these the write fell to the generic
      ## `emit_index_addr` tail, which resolved the global name to slot 0 and stored ONE word at a
      ## bogus %rbp offset — the store vanished and the ORIGINAL `.data` words read back (a silent
      ## miscompile). `rv_arrname_elem_struct_span`'s riscv64 twin is the reference model.
      gaivag := var_agg_info(iv, cx.slots, cx.src)
      mut gavref := true
      if gaivag.ek == 2 or gaivag.ek == 3 {
        gavvn := var_name_span(iv)
        gavref = deref(svec_at(SlotEntry, cx.slots, entry_of(cx.slots, cx.src, gavvn.s, gavvn.n))).is_ref
      }
      ## an ENUM-element array GLOBAL (`mut GE := [E.A(1), …]`): element stride `1 + enum_inst_words`.
      gaen := global_arr_enum(cx.decls, cx.src, gaib.s, gaib.n, gaiv, a)
      gaeli := enum_lit_info(iv)
      gavok := gaes.is_s and gaivag.ek == 2 and not gavref
      gacok := gaes.is_s and cx.agg_tmp >= 0 and struct_ret_call(iv, cx.decls, cx.src, a) and not sret_ret_call(iv, cx.decls, cx.src, a)
      if gaes.is_s and sivl.is_s and cx.agg_tmp >= 0 {
        ## `ARR[i] = Pt(…)` — a whole STRUCT-element write to a struct-array global. Build the
        ## struct value in the down-growing agg-temp, then copy its `stride` words into `.data`
        ## element i (ASCENDING: base LABEL+i*stride*8, word k at +k*8).
        gastride := struct_words(cx.decls, cx.src, gaes.ss, gaes.sl, a)
        emit_struct_assign(iv, cx.agg_tmp, sb, cx, a, nl)   ## struct-lit → agg_tmp
        emit_gas(ii, sb, cx, a, nl)                          ## index → stack
        push_str(sb, "  leaq ")
        emit_global_label(sb, cx.decls, cx.src, gaib.s, gaib.n)
        push_str(sb, "(%rip), %rax\n  popq %rcx\n")
        ## CHECKED BOUNDS (I11 §358): trap an out-of-range index into the mutable-global STRUCT array
        ## before scaling. Was missing → `TAB[i] = P(…)` wrote out of bounds silently.
        if cx.vchk { push_str(sb, "  cmpq $"); push_int(sb, i64(array_lit_info(gaiv).nel)); push_str(sb, ", %rcx\n  jb 1f\n  ud2\n1:\n") }
        push_str(sb, "  imulq $")
        push_int(sb, i64(gastride * 8))
        push_str(sb, ", %rcx\n  addq %rcx, %rax\n  movq %rax, %r13\n")
        mut gak : usize = 0
        while gak < gastride {
          push_str(sb, "  movq -")
          push_int(sb, i64((usize(cx.agg_tmp) - gak + 1) * 8))
          push_str(sb, "(%rbp), %rdx\n  movq %rdx, ")
          push_int(sb, i64(gak * 8))
          push_str(sb, "(%r13)\n")
          gak += 1
        }
        iga_done = true
      } else if gavok {
        ## `ARR[i] = q` — a whole STRUCT-element write to a struct-array GLOBAL from a NON-ref
        ## struct LOCAL/param `q`. Element ADDRESS first (LABEL + i*stride*8, bounds-checked) into
        ## %r13, then copy `q`'s `stride` FRAME words (word k at `push_frame_word`) into the
        ## element ASCENDING (word k at `+k*8`) — the `.data` twin of the local-array VAR arm
        ## below. Width-agnostic: a wide (>7-word) element is just a longer copy.
        gavstr := struct_words(cx.decls, cx.src, gaes.ss, gaes.sl, a)
        gavvn2 := var_name_span(iv)
        gavent := deref(svec_at(SlotEntry, cx.slots, entry_of(cx.slots, cx.src, gavvn2.s, gavvn2.n)))
        emit_gas(ii, sb, cx, a, nl)                          ## index → stack
        push_str(sb, "  leaq ")
        emit_global_label(sb, cx.decls, cx.src, gaib.s, gaib.n)
        push_str(sb, "(%rip), %rax\n  popq %rcx\n")
        if cx.vchk { push_str(sb, "  cmpq $"); push_int(sb, i64(array_lit_info(gaiv).nel)); push_str(sb, ", %rcx\n  jb 1f\n  ud2\n1:\n") }
        push_str(sb, "  imulq $")
        push_int(sb, i64(gavstr * 8))
        push_str(sb, ", %rcx\n  addq %rcx, %rax\n  movq %rax, %r13\n")
        mut gavk : usize = 0
        while gavk < gavstr {
          push_str(sb, "  movq -")
          push_frame_word(sb, gavent.off, gavk)
          push_str(sb, "(%rbp), %rdx\n  movq %rdx, ")
          push_int(sb, i64(gavk * 8))
          push_str(sb, "(%r13)\n")
          gavk += 1
        }
        iga_done = true
      } else if gacok {
        ## `ARR[i] = mk()` — a struct-RETURNING CALL RHS into a struct-array GLOBAL. The call has
        ## no frame home, so land its `stride` returned words (retreg k) in the agg-temp block
        ## first, then copy them into `.data` element i — the same two-step the LITERAL arm uses.
        ## A wide (>7-word) SRET call is excluded and stays fail-loud below.
        gacstr := struct_words(cx.decls, cx.src, gaes.ss, gaes.sl, a)
        emit_struct_value(iv, sb, cx, a, nl)
        for gck in 0..gacstr {
          push_str(sb, "  movq ")
          emit_retreg(sb, gck)
          push_str(sb, ", -")
          push_int(sb, i64((usize(cx.agg_tmp) - gck + 1) * 8))
          push_str(sb, "(%rbp)\n")
        }
        emit_gas(ii, sb, cx, a, nl)                          ## index → stack
        push_str(sb, "  leaq ")
        emit_global_label(sb, cx.decls, cx.src, gaib.s, gaib.n)
        push_str(sb, "(%rip), %rax\n  popq %rcx\n")
        if cx.vchk { push_str(sb, "  cmpq $"); push_int(sb, i64(array_lit_info(gaiv).nel)); push_str(sb, ", %rcx\n  jb 1f\n  ud2\n1:\n") }
        push_str(sb, "  imulq $")
        push_int(sb, i64(gacstr * 8))
        push_str(sb, ", %rcx\n  addq %rcx, %rax\n  movq %rax, %r13\n")
        mut gack : usize = 0
        while gack < gacstr {
          push_str(sb, "  movq -")
          push_int(sb, i64((usize(cx.agg_tmp) - gack + 1) * 8))
          push_str(sb, "(%rbp), %rdx\n  movq %rdx, ")
          push_int(sb, i64(gack * 8))
          push_str(sb, "(%r13)\n")
          gack += 1
        }
        iga_done = true
      } else if gaen.is_e and gaeli.is_e and cx.agg_tmp >= 0 {
        ## `GE[i] = E.V(…)` — a whole ENUM-element write to an enum-array global from a LITERAL.
        ## Materialize `[disc, payload…]` in the down-growing agg-temp (`emit_enum_assign`, the
        ## same primitive the LOCAL enum-array element write uses), then copy the element's
        ## `stride` words into `.data` at `LABEL + i*stride*8` (word k at `+k*8`, ASCENDING).
        ## Was a SILENT one-word store at `LABEL + i*8` (the scalar arm below) — mid-element.
        emit_enum_assign(iv, cx.agg_tmp, sb, cx, a, nl)
        emit_gas(ii, sb, cx, a, nl)                          ## index → stack
        push_str(sb, "  leaq ")
        emit_global_label(sb, cx.decls, cx.src, gaib.s, gaib.n)
        push_str(sb, "(%rip), %rax\n  popq %rcx\n")
        if cx.vchk { push_str(sb, "  cmpq $"); push_int(sb, i64(gaen.nel)); push_str(sb, ", %rcx\n  jb 1f\n  ud2\n1:\n") }
        push_str(sb, "  imulq $")
        push_int(sb, i64(gaen.stride * 8))
        push_str(sb, ", %rcx\n  addq %rcx, %rax\n  movq %rax, %r13\n")
        mut gaek : usize = 0
        while gaek < gaen.stride {
          push_str(sb, "  movq -")
          push_int(sb, i64((usize(cx.agg_tmp) - gaek + 1) * 8))
          push_str(sb, "(%rbp), %rdx\n  movq %rdx, ")
          push_int(sb, i64(gaek * 8))
          push_str(sb, "(%r13)\n")
          gaek += 1
        }
        iga_done = true
      } else if gaen.is_e and gaivag.ek == 3 and not gavref and 1 + enum_inst_words(cx.decls, cx.src, gaivag.s, gaivag.n, a) == gaen.stride {
        ## `GE[i] = e` — a whole ENUM-element write from a NON-ref enum LOCAL/param. Element
        ## ADDRESS first (LABEL + i*stride*8, bounds-checked), then `e`'s `stride` FRAME words
        ## (word k at `push_frame_word`) copied in ASCENDING — the enum twin of the struct-VAR
        ## arm above. The width equality gate keeps a differently-shaped enum var off this path
        ## (it falls to the fail-loud terminal below rather than over/under-copying).
        gaevn := var_name_span(iv)
        gaeent := deref(svec_at(SlotEntry, cx.slots, entry_of(cx.slots, cx.src, gaevn.s, gaevn.n)))
        emit_gas(ii, sb, cx, a, nl)                          ## index → stack
        push_str(sb, "  leaq ")
        emit_global_label(sb, cx.decls, cx.src, gaib.s, gaib.n)
        push_str(sb, "(%rip), %rax\n  popq %rcx\n")
        if cx.vchk { push_str(sb, "  cmpq $"); push_int(sb, i64(gaen.nel)); push_str(sb, ", %rcx\n  jb 1f\n  ud2\n1:\n") }
        push_str(sb, "  imulq $")
        push_int(sb, i64(gaen.stride * 8))
        push_str(sb, ", %rcx\n  addq %rcx, %rax\n  movq %rax, %r13\n")
        mut gaevk : usize = 0
        while gaevk < gaen.stride {
          push_str(sb, "  movq -")
          push_frame_word(sb, gaeent.off, gaevk)
          push_str(sb, "(%rbp), %rdx\n  movq %rdx, ")
          push_int(sb, i64(gaevk * 8))
          push_str(sb, "(%r13)\n")
          gaevk += 1
        }
        iga_done = true
      } else if gaen.is_e {
        ## FAIL-LOUD terminal for an ENUM-element array GLOBAL: every arm past this point is
        ## width-blind (the scalar arm would store ONE word at `LABEL + i*8`, mid-element — a
        ## silent miscompile). Reached by an enum-RETURNING call, a by-ref enum var, a global→
        ## global element copy and an if/match-expression RHS. Bind it to a local first.
        panic("selfhost: `GE[i] = <enum>` into a module-level ENUM-element array GLOBAL from this RHS kind (a call result, a by-ref var, a global element read, or an if/match expression) is not yet supported — bind it to a local first (`t := <rhs>; GE[i] = t`). [fail-loud guard: never a silent mid-element store]")
      } else if gaes.is_s {
        ## FAIL-LOUD terminal for a struct-element array GLOBAL: no later arm can claim it (a
        ## global has no frame slot), and the generic tail below would emit a bogus single-word
        ## %rbp store — a SILENT no-op. Reached by a global→global element copy (`GS[i] = GT[j]`),
        ## a by-ref var, a wide-SRET call, and an if/match-expression RHS. Bind to a local first.
        panic("selfhost: `ARR[i] = <aggregate>` into a module-level struct-element array GLOBAL from this RHS kind (a global/element read, a by-ref var, a wide-SRET call, or an if/match expression) is not yet supported — bind it to a local first (`t := <rhs>; ARR[i] = t`). [fail-loud guard: never a silent dropped store]")
      } else if global_arr_str(gaiv, a).is_s {
        ## FAIL-LOUD terminal for a `str`-element array GLOBAL (issue #495). Every element is a
        ## two-word `{ptr, len}` cell at the 2-word stride `global_arr_str` fixes, so the scalar arm
        ## below — the only one that could still claim this shape — would store ONE word at
        ## `LABEL + i*8`, i.e. inside element `i/2`: for `G[1] = "…"` that is element 0's LENGTH word,
        ## which silently corrupts a neighbouring element and leaves the written one untouched.
        ## Before the READ was implemented that corruption was masked (every element read answered an
        ## empty view or refused); with the read correct it would surface as a plausible wrong byte,
        ## the exact hazard #421 names. I11 permits a deterministic reject where this lowerer has no
        ## correct store, and #495 is a READ unit — the whole-element WRITE keeps its own follow-up.
        panic("selfhost: `G[i] = <str>` into a module-level `[str; N]` array GLOBAL is not yet supported — each element is a two-word `{ptr, len}` cell and the scalar store would write one word mid-element, corrupting a neighbouring element. Build the array in a LOCAL and index that. [fail-loud guard: never a silent mid-element store]")
      } else if gaes.is_s == false and gbyte == 0 {
        ## a SCALAR-element array global — store one word at `LABEL + i*8`.
        emit_global_elem_and_value(gaib.s, gaib.n, 0, i64(array_lit_info(gaiv).nel), 8, ii, iv, fidt, sb, cx, a, nl)
        push_str(sb, "  movq %rbx, (%rax)\n")
        iga_done = true
      }
    }
  }
  ## `g.xs[i] = v` — a write to an ARRAY FIELD of a MUTABLE-GLOBAL struct (base `g.xs` is a Field,
  ## so the direct-global path above missed it). Element `i` (word-sized) sits at `LABEL +
  ## (off + i)*8`; store the value there. Dual of the `g.xs[i]` read (`global_field_off`).
  if iga_done == false {
    gfo := global_field_off(ib, cx, a)
    if gfo.found {
      gfw := if gfo.eek == 0 { usize(8) } else { usize(1) }
      ## `flen` is the field's `[T; N]` length: an index past it would write the next field of the global (Types §6.4).
      emit_global_elem_and_value(gfo.gs, gfo.gn, gfo.bo, gfo.flen, gfw, ii, iv, fidt, sb, cx, a, nl)
      if gfw == 8 { push_str(sb, "  movq %rbx, (%rax)\n") } else { push_str(sb, "  movb %bl, (%rax)\n") }
      iga_done = true
    }
  }
  ## NESTED tuple-element WRITE `t.N.M = v` — the base `ib` is itself an `Index(Var(t), Num(N))` into a
  ## MIXED tuple LOCAL whose component N is a FLAT single-word-position tuple (`tc.ek == 6`, the exact
  ## shape the two-level READ supports). The STORE dual of the `emit_gas` Index-of-Index read arm:
  ## resolve component N's word-0 ADDRESS (`emit_index_addr` on the inner `Var(t)`/`Num(N)`, is_ref-aware
  ## via its `tcomp` branch), then store `v` at word M within it (`+M*8` — word M == position M since
  ## every position is one word). Gated ON `tc.ek == 6` (SOUNDNESS: a multi-word component keeps `ek`
  ## == 5 → we fall through to `emit_index_addr`'s fail-loud guard, never mis-addressing wider words).
  if iga_done == false {
    nbxw := field_base_index(ib)
    if nbxw.is_ix {
      nbvnw := var_name_span(nbxw.arr)
      if nbvnw.n != 0 {
        niew := deref(svec_at(SlotEntry, cx.slots, index_base_entry(nbxw.arr, cx.slots, cx.src)))
        tcw := tcomp_find(cx, niew.off, usize(num_lit_value(nbxw.idx)))
        if tcw.estride != 0 and tcw.ek == 6 {
          emit_store_value(iv, fidt, sb, cx, a, nl)                        ## value → stack
          emit_index_addr(nbxw.arr, nbxw.idx, sb, cx, a, nl) ## component N word-0 address → %rax
          mcw := num_lit_value(ii)
          if mcw != 0 { push_str(sb, "  addq $"); push_int(sb, mcw * 8); push_str(sb, ", %rax\n") }
          push_str(sb, "  popq %rbx\n  movq %rbx, (%rax)\n")
          iga_done = true
        }
      }
    }
  }
  ## LOCAL AGGREGATE-element array whole-element WRITE `arr[i] = <aggregate>` (a struct/enum
  ## INLINE-array LOCAL: ek 5 / eek 2|3, NOT a `Slice(T)` view). The single-word store below keeps
  ## ONLY word 0 (and for a literal RHS even word 0 is an address, not a value) — a Priority-1
  ## SILENT MISCOMPILE (every field past the first was dropped). Build/locate the whole aggregate,
  ## then copy its `estride` words to the element base (`emit_index_addr` → word-0 address in %rax;
  ## element word k at `+k*8`, ASCENDING within the element — the store dual of `emit_elem_copy_in`).
  ## Gated on a NON-ref inline aggregate array (a `Slice(T)` param is is_ref → left untouched) and
  ## eek 2|3. `src/`+`lib/` use only scalar `[usize; N]` arrays + slice params, so this path is never
  ## reached during the self-build → fixpoint-NEUTRAL. A struct/enum LITERAL and a NON-ref local
  ## struct/enum VAR RHS are handled; a call/branch/other RHS FAILS LOUD (bind it to a local first).
  ##
  ## CLAYOUT S3(d) — the WHOLE-ELEMENT WRITE `xs[i] = Elem(…)` / `xs[i] = e` for a BYTE-TIER element,
  ## claimed before the word-copy arm below and never falling through to it. Two facts make this its own
  ## arm rather than a tweak of that one:
  ##   * the number of bytes moved is the element's own `standard_struct_bytes`, NOT `estride * 8`.
  ##     For `struct { data : [u8;3], inner : { lead : u16, raw : [u8;2], tail : u16 } }` that is 10
  ##     against 16, and the six extra bytes land in the NEXT element — the aliasing defect this slice
  ##     exists to close, reintroduced from the other side.
  ##   * the source image is byte-precise. `emit_struct_assign` already routes a byte-tier literal to
  ##     `emit_standard_assign` (the ONE writer), so the agg-temp holds the §6.1 image and this arm only
  ##     relocates it; a `str`/enum/tuple-carrying element never reaches here (it is outside
  ##     `std_array_elem_byte_tier`) and a `@packed` element is fenced in `arr_elem_info`.
  ## Byte at a time, because the element's §6.1 size need not be a multiple of 8 and a wider store would
  ## write past it. Any OTHER RHS kind fails LOUD here rather than reaching the word copy (I11).
  if iga_done == false and var_name_span(ib).n != 0 {
    s3dent := deref(svec_at(SlotEntry, cx.slots, index_base_entry(ib, cx.slots, cx.src)))
    if s3dent.ek == 5 and s3dent.eek == 2 and not s3dent.is_ref and s3dent.snl != 0 and std_array_elem_byte_tier(cx.decls, cx.src, s3dent.sns, s3dent.snl, a) {
      s3dnb := i64(standard_struct_bytes(cx.decls, cx.src, s3dent.sns, s3dent.snl, a))
      s3dlit := struct_lit_info(iv)
      s3dvag := var_agg_info(iv, cx.slots, cx.src)
      mut s3dsrc := i64(-1)                       ## the SOURCE block's first slot, once it is settled
      if s3dlit.is_s and cx.agg_tmp >= 0 {
        emit_struct_assign(iv, cx.agg_tmp, sb, cx, a, nl)      ## → the §6.1 byte image in the agg-temp
        s3dsrc = cx.agg_tmp
      }
      if s3dsrc < 0 and s3dvag.ek == 2 and var_name_span(iv).n != 0 {
        s3dvn := var_name_span(iv)
        s3dvent := deref(svec_at(SlotEntry, cx.slots, entry_of(cx.slots, cx.src, s3dvn.s, s3dvn.n)))
        ## a NON-ref local of the SAME element type: its own frame block already holds the §6.1 image
        if not s3dvent.is_ref and lower_ctx::streq(cx.src, s3dvent.sns, s3dvent.snl, s3dent.sns, s3dent.snl) { s3dsrc = i64(s3dvent.off) }
      }
      if s3dsrc < 0 {
        panic("selfhost: `xs[i] = <value>` into an array whose ELEMENT is a standard byte-layout struct is supported for a struct LITERAL and for a non-reference LOCAL of the same element type — a call result, a by-reference var, a global element read or an if/match expression has no byte-precise element image yet; bind it to a local of the element type first (`t := <rhs>; xs[i] = t`)")
      }
      emit_index_addr(ib, ii, sb, cx, a, nl)
      push_str(sb, "  movq %rax, %r13\n")
      mut s3dk := i64(0)
      while s3dk < s3dnb {
        push_str(sb, "  movzbq -")
        push_int(sb, (s3dsrc + 1) * 8 - s3dk)
        push_str(sb, "(%rbp), %rax\n  movb %al, ")
        push_int(sb, s3dk)
        push_str(sb, "(%r13)\n")
        s3dk += 1
      }
      iga_done = true
    }
  }
  if iga_done == false and var_name_span(ib).n != 0 {
    ibent := deref(svec_at(SlotEntry, cx.slots, index_base_entry(ib, cx.slots, cx.src)))
    if ibent.ek == 5 and (ibent.eek == 2 or ibent.eek == 3) and not ibent.is_ref {
      estride := ibent.estride
      sivl := struct_lit_info(iv)
      eivl := enum_lit_info(iv)
      ivag := var_agg_info(iv, cx.slots, cx.src)
      if fidt.n != 0 {
        ## #808 — a NICHE-FOLDED `Option(ptr(T))` element is ONE word: the literal's pointer / 0, or the
        ## folded word any other value form yields.
        emit_store_value(iv, fidt, sb, cx, a, nl)
        emit_index_addr(ib, ii, sb, cx, a, nl)
        push_str(sb, "  popq %rcx\n  movq %rcx, (%rax)\n")
        iga_done = true
      } else if ibent.eek == 2 and sivl.is_s and cx.agg_tmp >= 0 {
        ## struct LITERAL → materialize into the down-growing agg-temp, then copy its words up.
        emit_struct_assign(iv, cx.agg_tmp, sb, cx, a, nl)
        emit_index_addr(ib, ii, sb, cx, a, nl)
        push_str(sb, "  movq %rax, %r13\n")
        for k in 0..estride {
          push_str(sb, "  movq -")
          push_int(sb, i64((usize(cx.agg_tmp) - k + 1) * 8))
          push_str(sb, "(%rbp), %rax\n  movq %rax, ")
          push_int(sb, i64(k * 8))
          push_str(sb, "(%r13)\n")
        }
        iga_done = true
      } else if ibent.eek == 3 and eivl.is_e and cx.agg_tmp >= 0 {
        ## enum LITERAL → materialize the disc + payload into the agg-temp, then copy up.
        emit_enum_assign(iv, cx.agg_tmp, sb, cx, a, nl)
        emit_index_addr(ib, ii, sb, cx, a, nl)
        push_str(sb, "  movq %rax, %r13\n")
        for k in 0..estride {
          push_str(sb, "  movq -")
          push_int(sb, i64((usize(cx.agg_tmp) - k + 1) * 8))
          push_str(sb, "(%rbp), %rax\n  movq %rax, ")
          push_int(sb, i64(k * 8))
          push_str(sb, "(%r13)\n")
        }
        iga_done = true
      } else if ((ibent.eek == 2 and ivag.ek == 2) or (ibent.eek == 3 and ivag.ek == 3)) and not deref(svec_at(SlotEntry, cx.slots, entry_of(cx.slots, cx.src, var_name_span(iv).s, var_name_span(iv).n))).is_ref {
        ## a NON-ref local struct/enum VAR RHS (`arr[i] = r`) — copy the var's `estride` frame
        ## words straight to the element base (word k of a local aggregate at `push_frame_word`).
        vvn := var_name_span(iv)
        vent := deref(svec_at(SlotEntry, cx.slots, entry_of(cx.slots, cx.src, vvn.s, vvn.n)))
        emit_index_addr(ib, ii, sb, cx, a, nl)
        push_str(sb, "  movq %rax, %r13\n")
        for k in 0..estride {
          push_str(sb, "  movq -")
          push_frame_word(sb, vent.off, k)
          push_str(sb, "(%rbp), %rax\n  movq %rax, ")
          push_int(sb, i64(k * 8))
          push_str(sb, "(%r13)\n")
        }
        iga_done = true
      } else if ibent.eek == 2 and struct_ret_call(iv, cx.decls, cx.src, a) and not sret_ret_call(iv, cx.decls, cx.src, a) and cx.agg_tmp >= 0 {
        ## struct-RETURNING CALL RHS (`arr[i] = mk()`, mk -> P): the call has no frame home, so
        ## materialize its `estride` returned words (retreg k = %rax:%rdx:%rcx:%r8:%r9:%r10:%r11)
        ## into the agg-temp block (down-growing, word k at `-(agg_tmp-k+1)*8`), then copy them UP
        ## to the element base (the SAME two-step the struct-LITERAL element case above uses —
        ## `emit_index_addr` → word-0 addr in %rax → %r13; element word k at `+k*8`). A wide (>7-word
        ## SRET) call is excluded (`not sret_ret_call`) → stays fail-loud below. `src/`+`lib/` never
        ## store a struct-call result into a struct-element array → fixpoint-neutral.
        emit_struct_value(iv, sb, cx, a, nl)
        for k in 0..estride {
          push_str(sb, "  movq ")
          emit_retreg(sb, k)
          push_str(sb, ", -")
          push_int(sb, i64((usize(cx.agg_tmp) - k + 1) * 8))
          push_str(sb, "(%rbp)\n")
        }
        emit_index_addr(ib, ii, sb, cx, a, nl)
        push_str(sb, "  movq %rax, %r13\n")
        for k in 0..estride {
          push_str(sb, "  movq -")
          push_int(sb, i64((usize(cx.agg_tmp) - k + 1) * 8))
          push_str(sb, "(%rbp), %rax\n  movq %rax, ")
          push_int(sb, i64(k * 8))
          push_str(sb, "(%r13)\n")
        }
        iga_done = true
      } else if ibent.eek == 3 and enum_ret_call_d(iv, cx.decls, cx.src, a) and not enum_sret_ret_call(iv, cx.decls, cx.src, a) and cx.agg_tmp >= 0 {
        ## enum-RETURNING CALL RHS (`arr[i] = mk()`, mk -> E) — the enum dual: disc/%rax +
        ## payload/%rdx… into the agg-temp block (`estride` = 1 + max-payload words), then copy up.
        emit_enum_value(iv, sb, cx, a, nl)
        for k in 0..estride {
          push_str(sb, "  movq ")
          emit_retreg(sb, k)
          push_str(sb, ", -")
          push_int(sb, i64((usize(cx.agg_tmp) - k + 1) * 8))
          push_str(sb, "(%rbp)\n")
        }
        emit_index_addr(ib, ii, sb, cx, a, nl)
        push_str(sb, "  movq %rax, %r13\n")
        for k in 0..estride {
          push_str(sb, "  movq -")
          push_int(sb, i64((usize(cx.agg_tmp) - k + 1) * 8))
          push_str(sb, "(%rbp), %rax\n  movq %rax, ")
          push_int(sb, i64(k * 8))
          push_str(sb, "(%r13)\n")
        }
        iga_done = true
      } else if match_if_agg_kind(iv, cx.decls, cx.src, a).kind != 0 and ((ibent.eek == 2 and match_if_agg_kind(iv, cx.decls, cx.src, a).kind == 2) or (ibent.eek == 3 and match_if_agg_kind(iv, cx.decls, cx.src, a).kind == 3)) and cx.agg_tmp >= 0 {
        ## if/match-EXPRESSION RHS yielding a struct/enum (`arr[i] = if c { mk() } else { P(v=7) }`).
        ## Deliver each branch/arm's value into the agg-temp block (the `emit_val_*_to_local`
        ## primitive — which itself handles a per-arm literal / call / str value), then copy `estride`
        ## words up to the element base. Gated so the branch kind matches the element kind (2/3).
        bmi := match_info(iv)
        if bmi.is_m {
          emit_val_match_to_local(bmi.scrut, bmi.head, cx.agg_tmp, sb, cx, a, nl)
        } else {
          bii := if_info(iv)
          emit_val_if_to_local(bii.cond, bii.then_e, bii.else_e, cx.agg_tmp, sb, cx, a, nl)
        }
        emit_index_addr(ib, ii, sb, cx, a, nl)
        push_str(sb, "  movq %rax, %r13\n")
        for k in 0..estride {
          push_str(sb, "  movq -")
          push_int(sb, i64((usize(cx.agg_tmp) - k + 1) * 8))
          push_str(sb, "(%rbp), %rax\n  movq %rax, ")
          push_int(sb, i64(k * 8))
          push_str(sb, "(%r13)\n")
        }
        iga_done = true
      } else {
        panic("selfhost: `arr[i] = <aggregate>` into a local struct/enum-element array from this RHS kind (a by-ref var, or a wide-SRET / tuple / generic-erased call) is not yet supported — bind it to a local first (`t := <rhs>; arr[i] = t`). [fail-loud guard: never a silent word-0-only store]")
      }
    }
  }
  ## `xs[i].arr[j] = v` — a WRITE into an ARRAY FIELD of an array-of-struct ELEMENT (`ib` is
  ## `Field(Index(xs,i), arr)`). The store dual of the `arr_field_elem` READ: array-field word-0
  ## ADDRESS (`emit_idx_field_addr`) + element j at `+j*8` (ASCENDING), then store. The default
  ## below routes `emit_index_addr` on a `Field` base → slot 0 → a bogus %rbp store (silent no-op).
  if iga_done == false {
    wafe := arr_field_elem(ib, cx)
    if wafe.found {
      ## A plain-STRUCT aggregate leaf is copied word-for-word. The old scalar store below
      ## remains the path for `[u64; N]` fields; struct/enum/str leaves must never silently lose
      ## their tail words. This bounded increment deliberately excludes global roots and every
      ## RHS kind beyond a struct literal or a non-ref aggregate local.
      wpl := resolve_idx_field_place(ib, cx)
      wae := array_elem_span(cx.src, wpl.tys, wpl.tyn)
      if wae.n != 0 and struct_decl_of(cx.decls, cx.src, wae.s, wae.n) >= 0 {
        if is_packed(cx.decls, cx.src, wae.s, wae.n) {
          panic("selfhost: whole-element write to a @packed aggregate array-field element is not yet supported")
        }
        wgvn := var_name_span(wafe.arr)
        if names_global_arr(cx.slots, cx.decls, cx.src, wgvn.s, wgvn.n) {
          panic("selfhost: whole-element write to a global aggregate array-field element is not yet supported")
        }
        wstride := struct_words(cx.decls, cx.src, wae.s, wae.n, a)
        wsl := struct_lit_info(iv)
        wva := var_agg_info(iv, cx.slots, cx.src)
        mut wsrc_ok := false
        if wsl.is_s and cx.agg_tmp >= 0 {
          ## Struct literal RHS → materialize in the aggregate temp, then copy all words.
          emit_struct_assign(iv, cx.agg_tmp, sb, cx, a, nl)
          wsrc_ok = true
        } else if wva.ek == 2 {
          wvns := var_name_span(iv)
          went := deref(svec_at(SlotEntry, cx.slots, entry_of(cx.slots, cx.src, wvns.s, wvns.n)))
          if not went.is_ref {
            ## Non-ref local aggregate RHS → copy directly from its down-growing frame block.
            emit_gas(ii, sb, cx, a, nl)                                      ## inner j → stack
            emit_idx_field_addr(wafe.arr, wafe.idx, wafe.woff * 8, sb, cx, nl)
            push_str(sb, "  popq %rcx\n")
            if cx.vchk and wafe.elen > 0 {
              push_str(sb, "  cmpq $")
              push_int(sb, wafe.elen)
              push_str(sb, ", %rcx\n  jb 1f\n  ud2\n1:\n")
            }
            push_str(sb, "  imulq $")
            push_int(sb, i64(wstride * 8))
            push_str(sb, ", %rcx\n  addq %rcx, %rax\n  movq %rax, %r13\n")
            for k in 0..wstride {
              push_str(sb, "  movq -")
              push_frame_word(sb, went.off, k)
              push_str(sb, "(%rbp), %rax\n  movq %rax, ")
              push_int(sb, i64(k * 8))
              push_str(sb, "(%r13)\n")
            }
            wsrc_ok = true
          }
        }
        if wsrc_ok and wsl.is_s {
          ## The literal is in the aggregate-temp pool; now compose the target address and copy.
          emit_gas(ii, sb, cx, a, nl)                                      ## inner j → stack
          emit_idx_field_addr(wafe.arr, wafe.idx, wafe.woff * 8, sb, cx, nl)
          push_str(sb, "  popq %rcx\n")
          if cx.vchk and wafe.elen > 0 {
            push_str(sb, "  cmpq $")
            push_int(sb, wafe.elen)
            push_str(sb, ", %rcx\n  jb 1f\n  ud2\n1:\n")
          }
          push_str(sb, "  imulq $")
          push_int(sb, i64(wstride * 8))
          push_str(sb, ", %rcx\n  addq %rcx, %rax\n  movq %rax, %r13\n")
          for k in 0..wstride {
            push_str(sb, "  movq -")
            push_int(sb, i64((usize(cx.agg_tmp) - k + 1) * 8))
            push_str(sb, "(%rbp), %rax\n  movq %rax, ")
            push_int(sb, i64(k * 8))
            push_str(sb, "(%r13)\n")
          }
        } else if wsrc_ok == false {
          panic("selfhost: `xs[i].arr[j] = <aggregate>` supports only a struct literal or non-ref aggregate local RHS in this lane")
        }
      } else {
        ## Scalar array-field element — preserve the existing one-word path byte-for-byte.
        emit_store_value(iv, fidt, sb, cx, a, nl)                                        ## value → stack (bottom)
        emit_gas(ii, sb, cx, a, nl)                                        ## inner index j → stack (top)
        emit_idx_field_addr(wafe.arr, wafe.idx, wafe.woff * 8, sb, cx, nl) ## array-field word-0 addr → %rax
        push_str(sb, "  popq %rcx\n")                                      ## j → %rcx (value still on stack)
        if cx.vchk and wafe.elen > 0 {
          push_str(sb, "  cmpq $")
          push_int(sb, wafe.elen)
          push_str(sb, ", %rcx\n  jb 1f\n  ud2\n1:\n")
        }
        push_str(sb, "  imulq $8, %rcx\n  addq %rcx, %rax\n  popq %rbx\n  movq %rbx, (%rax)\n")
      }
      iga_done = true
    }
  }
  ## #1181 — `t[i] = v` into a LOCAL array whose element is a two-word view (`[str; N]`,
  ## `[Slice(u8); N]`: eek 4, stride 2). Types §7: the element holds the `{ptr, len}` pair itself, so
  ## the store writes both words. The word-sized tail below wrote the pointer only, and the element
  ## kept its old length: a silent wrong value. A value `emit_str_pair` cannot deliver is refused.
  if iga_done == false and var_name_span(ib).n != 0 {
    vwent := deref(svec_at(SlotEntry, cx.slots, index_base_entry(ib, cx.slots, cx.src)))
    if vwent.ek == 5 and vwent.eek == 4 and not vwent.is_ref {
      if not pair_value_expr(iv, cx) {
        lower_show_src_line(cx.src, var_name_span(ib).s)
        panic("selfhost: `t[i] = <view>` into a `[str; N]` / `[Slice(u8); N]` element is supported for a str literal, a range slice or a view local; bind any other value to a local first (`v := <rhs>; t[i] = v`)")
      }
      vwsave := cx.agg_next
      vwh := emit_store_place_begin(Option(ptr(Expr)).Some(ii), sb, cx)
      emit_index_addr(ib, ii, sb, cx, a, nl)                          ## element word-0 address → %rax
      emit_store_place_keep(vwh, sb, cx)
      emit_str_pair(iv, sb, cx, a, nl)                                ## stack: [ptr, len (top)]
      emit_store_place_end(vwh, sb)
      cx.agg_next = vwsave
      push_str(sb, "  popq %rcx\n  popq %rbx\n  movq %rbx, (%rax)\n  movq %rcx, 8(%rax)\n")
      iga_done = true
    }
  }
  if iga_done == false and slice_base_elem_width(ib, cx) != 0 {
    ## #1238 — a `Slice(T)` view element write pairs the address `emit_index_addr` just computed with
    ## a store of the ELEMENT's own width. The generic tail is word-sized and would clobber the seven
    ## adjacent bytes of a `Slice(u16)` element (the byte tier had this pairing already; Types §6.4).
    ## Rebased onto main's #1181 pair branch above, which stays first: a two-word view is a pair store,
    ## not a scalar store of any width.
    emit_elem_and_value(ib, ii, iv, fidt, sb, cx, a, nl)
    emit_deref_store(sb, slice_base_elem_width(ib, cx))
    iga_done = true
  }
  if iga_done == false {
    emit_elem_and_value(ib, ii, iv, fidt, sb, cx, a, nl)
    push_str(sb, "  movq %rbx, (%rax)\n")
  }
}
## ─── The SHADOWED module constant (#589) ───────────────────────────────────
##
## `lower::const_rhs` resolves a `Var` that names a module-level CONSTANT to that constant's value
## expression on NAME alone. It filters the DECLARATION (non-`fn`, `kind == 0`, `ret_tl == 0`,
## `arity == 0`, not `mut`) but never asks whether the function being emitted has a bind, a parameter
## or a local of that name — and `emit_st_assign` calls it as its FIRST act, before any other
## question about the right-hand side. So with `K := 3` at module level, `f := fn(K : f64)` called
## with 41.5 stored the constant's **3**: a clean compile, exit 0, no diagnostic. Declarations §5
## makes a function (its parameters and its body) an inner scope of the module and §6.1 gives the
## inner name the win, so 41 is the specified answer. x86_64 was the ONLY backend answering 3 — the
## other three already answered 41 — which is why the cross-target sweeps could not see it: they
## compare against x86_64, so a defect in the baseline is invisible to the comparison by
## construction.
##
## The question asked below is the one `emit_gas`' own `Expr::Var` arm asks before it will consider a
## module constant at all: first the comptime side table (`comptime_slot_is`), then `slot_of`. Asking
## the reader's own question is what makes the normalizer and the read agree by construction instead
## of by coincidence. `entry_of` is NOT that predicate and must not be used here — it returns index
## 0 for an unbound name (indistinguishable from the first real slot) and fail-loud rejects on the
## way; that is the same trap `is_toplevel_local` vs `name_local_index` was on wasm in #574, where
## the fallback predicate never answers "not a local" and silently disabled the whole resolution.
## `slot_of` itself answers for the WHOLE function, so `slot_declared_before` restricts it to the
## bindings the use can see (Declarations §7.2): `a : u64 = K` followed by a LATER local `K` keeps
## reading the constant, which is what all four backends already answer.
##
## Narrowed to the shapes whose DECLINING cannot move the frame-slot size — see `const_shadow_declinable`
## below. #589 stopped at the one-word scalars (`Num`, `BoolLit`, `FloatLit`) because a scalar constant and
## a scalar `Var` are one word either way, so the normalizer and `collect_slots`' OWN `const_rhs` call agree
## without a second edit there. #598 widens it by `StrLit` and `StructLit`: those are two words and the
## struct's own word block, and because checked sema has already forced the binding's type and the constant's
## type to agree, `collect_slots` reserves the same words whichever value it is given — so again no second
## edit is owed. An ARRAY and an ENUM stay DECLINED: a const array takes `.data` storage under a label while a
## local array lives in frame words, and a variant's payload width comes from the literal's variant, so for
## those two the resolution and the shape are not independent questions. Declining them here is NOT correct
## behaviour: a shadowed array or enum constant still answers the constant, a wrong value filed as #1565.
##
## The `Expr::Field` const-struct-field arm is a separate position and is guarded in `const_struct_field`
## itself (#597): `var_name_span` of a `Field` is empty, so this guard never sees a field base.
const_rhs_unshadowed := fn(v : ptr(Expr), cx : ptr(LCtx), use_s : usize) -> ptr(Expr) {
  r := const_rhs(v, cx.decls, cx.src)
  ## Nothing was resolved (not a `Var`, or a `Var` that is not a module constant): no question to ask.
  if unchecked bitcast(usize, r) == unchecked bitcast(usize, v) { return v }
  if const_shadow_declinable(r) == false { return r }
  vn := var_name_span(v)
  if name_shadowed(cx.slots, cx.ctslots, cx.src, vn.s, vn.n, use_s) { return v }
  r
}

## The struct literal an unshadowed immutable struct global names (it has no cell to copy), else `v` itself.
pub struct_const_lit := fn(v : ptr(Expr), cx : ptr(LCtx)) -> ptr(Expr) {
  r := const_rhs_unshadowed(v, cx, var_name_span(v).s)
  if struct_lit_info(r).is_s { return r }
  v
}

## The three `Expr` forms a module-level SCALAR constant's value expression can be, each a ONE-WORD
## value whatever the target. This is not a general shape classifier: it exists so the shadow guard
## above fires only where declining the resolution cannot move a frame-slot size. The remaining
## variants are spelled out rather than absorbed by a `_` default, the way this band's other
## `match deref(...)` sites are — a new `Expr` variant then has to be placed here by hand.
const_scalar_lit := fn(e : ptr(Expr)) -> bool {
  mut r := false
  match deref(e) {
    Expr::Num | Expr::BoolLit | Expr::FloatLit => { r = true }
    ## Not a one-word scalar literal: an aggregate/`str`/array constant (slot SHAPE), a name or a
    ## computed form (`const_rhs` never returns one for a scalar constant), or a form a module-level
    ## constant's value cannot be at all. The guard declines, so the resolution stands as before.
    Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit
      | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit
      | Expr::Field | Expr::Index | Expr::Try | Expr::Slice | Expr::CompField
      | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => {}
  }
  r
}
## #598 — the shapes for which declining a module-constant resolution CANNOT move the frame-slot size, so
## the shadow guard above may fire on them. It widens `const_scalar_lit` (the one-word scalars, #589) by
## the two shapes that stayed wrong after it: a `str` constant (`M := "abc"` with `f := fn(M : str)`) and a
## STRUCT constant (`C := S(k = 3, m = 4)` with `f := fn(C : S)`), both of which the guard returned early on
## and so answered the constant's value for a shadowing parameter or local — clean compile, exit 0.
##
## WHY THE WIDENING IS SOUND WHERE #589 stopped: the slot SIZE is not what the resolution decides here. The
## binding's declared type and the constant's type are forced to agree by checked sema before this runs, so a
## `str` RHS is a two-word {ptr,len} view whether it came from the `StrLit` or from the shadowing binding,
## and a struct RHS is that struct's own word block either way — `collect_slots` reserves the same words and
## needs no matching edit. An ARRAY is the exception and stays DECLINED: a module const array takes `.data`
## STORAGE under a label (`const_array_value`, `global_needs_storage`) while a local array lives in frame
## words, so there declining WOULD change the shape, not just the value. `EnumLit` stays declined for the
## same reason in miniature — a variant's payload word count comes from the literal's variant, and this guard
## has no business re-deciding it (both still answer the constant when shadowed: #1565). Every other variant
## is declined because `const_rhs` never returns one.
const_shadow_declinable := fn(e : ptr(Expr)) -> bool {
  if const_scalar_lit(e) { return true }
  mut ok := false
  match deref(e) {
    ## A `str` view (two words) and a struct block (its own field words): the same size as the shadowing
    ## binding of the same type, which is what makes declining safe here.
    Expr::StrLit | Expr::StructLit => { ok = true }
    ## `const_rhs` answers a name for an alias of a function (`z := loc`): a code address, one word. A local
    ## `z` read in its place stored the function's address (#2156).
    Expr::Var => { ok = true }
    ## The scalars were answered by `const_scalar_lit` above; an array needs `.data` storage and an enum's
    ## width comes from its variant, so both stay on the old path; the rest `const_rhs` never produces.
    Expr::Num | Expr::BoolLit | Expr::FloatLit | Expr::ArrayLit | Expr::EnumLit
      | Expr::Bin | Expr::If | Expr::Match | Expr::Call
      | Expr::AddrOf | Expr::Deref | Expr::Field | Expr::Index | Expr::Try
      | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef
      | Expr::Bitcast | Expr::Loop => {}
  }
  ok
}
## The `Stmt::Assign` arm of `emit_stmts`, moved out verbatim (Step 4.1) — the largest arm, and it
## touches NO module global. Covers `name := e` / `name = e` in every RHS shape. The
## uninitialised-declaration fast path used `s = nx ; continue`; here it is a bare `return`, and
## the caller keeps the single `s = nx`.
## #775 — does `name = v` store into a NICHE-FOLDED `Option(ptr(T))` local (an `ek 3` slot over a folded
## span) from a value form `folded_value_span` recognizes? Only then is the one-word folded writer used;
## an `if`/`match` value keeps the existing enum paths. #789 — the local's own type is the expectation,
## so a bare `p = Option.None` / `p = Option.Some(q)` re-assignment stores the one folded word too.
st_dest_folded := fn(ns : usize, nl2 : usize, v : ptr(Expr), cx : ptr(LCtx), a : rt::Arena) -> bool {
  dfs := folded_slot_span(cx.slots, cx.src, ns, nl2)
  if dfs.n == 0 { return false }
  folded_value_span(v, dfs, cx.slots, cx.decls, cx.src, a).n != 0
}

## Copy `nf` words from `k*8(%rax)` into the down-growing frame slots of the local whose base slot is
## `dst` (word k at `-(dst - k + 1)*8(%rbp)`): the read side of a `x := deref(<pointer>)` aggregate copy.
emit_words_from_rax := fn(in out sb : strbuf::StrBuf, dst : i64, nf : usize) {
  for k in 0..nf {
    push_str(sb, "  movq ")
    push_int(sb, i64(k * 8))
    push_str(sb, "(%rax), %rcx\n  movq %rcx, -")
    push_int(sb, (dst - i64(k) + 1) * 8)
    push_str(sb, "(%rbp)\n")
  }
}

## #2031: the argument of the call `v` that names the local whose slots start at `base`, as its name
## span (`n == 0` when there is none). Legacy x86_64 passes a wide (sret) struct result's destination as
## the hidden pointer and an aggregate argument by its own address, so `w = f(w)` hands the callee one
## address twice. A legacy callee writes the result through the hidden pointer while it still reads the
## argument, and answers a permuted value. Only an argument that is the bare local is that shape.
sret_call_arg_is_dst := fn(v : ptr(Expr), base : i64, cx : ptr(LCtx)) -> CSpan {
  if base < 0 { return CSpan(s = 0, n = 0) }
  match deref(v) {
    Expr::Call(cs, cl, nargs, args_head) => {
      mut g : Option(ptr(mut Arg)) = args_head
      loop {
        match g {
          Some(gq) => {
            ga := deref(arg_p(gq))
            vn := var_name_span(ga.e)
            if vn.n != 0 and slot_of(cx.slots, cx.src, vn.s, vn.n) == base { return vn }
            g = ga.next
          }
          None => { break }
        }
      }
      CSpan(s = 0, n = 0)
    }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::StructLit
      | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit
      | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked
      | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => { CSpan(s = 0, n = 0) }
  }
}

## #2031: refuse, located, the legacy `w = f(w)` over a wide (sret) struct result (see above). The IR
## path stages the result in a fresh frame object and is not refused; this is the legacy residue.
refuse_sret_dst_arg := fn(v : ptr(Expr), base : i64, cx : ptr(LCtx)) {
  sad := sret_call_arg_is_dst(v, base, cx)
  if sad.n != 0 {
    lower_show_src_line(cx.src, sad.s)
    panic("selfhost: x86_64 legacy: this call (the source line above) returns a struct of eight words or more through a hidden result pointer into a local it also takes as an argument, so the callee would read its argument after overwriting it (#2031). Bind the result to a new local first (`n := f(w)`, then `w = n`).")
  }
}

## Is `[ns, nl2) = v` an `if` / `match` whose first branch is a place of a struct, into a struct local's own words?
struct_branch_copy := fn(v : ptr(Expr), ns : usize, nl2 : usize, cx : ptr(LCtx), a : rt::Arena) -> bool {
  if cx.agg_next < 0 { return false }
  t := struct_branch_span(v, cx.slots, cx.decls, cx.src, a)
  if t.n == 0 { return false }
  ent := deref(svec_at(SlotEntry, cx.slots, entry_of(cx.slots, cx.src, ns, nl2)))
  nw := struct_words(cx.decls, cx.src, ent.sns, ent.snl, a)
  ent.ek == 2 and not ent.is_ref and nw != 0 and nw == struct_words(cx.decls, cx.src, t.s, t.n, a)
}
## Is `[ns, nl2) = v` a copy of the struct at a path of fields and elements into a struct local's own words?
struct_path_copy := fn(v : ptr(Expr), ns : usize, nl2 : usize, cx : ptr(LCtx), a : rt::Arena) -> bool {
  if var_name_span(v).n != 0 { return false }
  p := struct_place_type(v, cx, a)
  if not p.ok or p.words == 0 { return false }
  ent := deref(svec_at(SlotEntry, cx.slots, entry_of(cx.slots, cx.src, ns, nl2)))
  ent.ek == 2 and not ent.is_ref and struct_words(cx.decls, cx.src, ent.sns, ent.snl, a) == p.words
}

pub emit_st_assign := fn(ns : usize, nl2 : usize, v : ptr(Expr), in out sb : strbuf::StrBuf, cx : ptr(LCtx), a : rt::Arena, in out nl : usize) {
  ## A comptime binding has no runtime store. Its value is re-entered only when a later expression
  ## asks for the name through `emit_gas`.
  if comptime_slot_is(cx.ctslots, cx.src, ns, nl2, ns) { return }
  ## `name : T` has a parser-only zero sentinel but no initializer. Reserve the slot from the
  ## declaration annotation in collect_slots, then emit no store here: checked sema enforces that
  ## every read follows a real write, while unchecked code observes the target's raw contents.
  if local_is_uninit(cx.src, ns, nl2) {
    return
  }
  ## #1139 — `s := unchecked mk(…)` over an aggregate-returning call: emit the binding of the bare
  ## call with the verification mode off, so the call's value takes the same aggregate store as
  ## `s := mk(…)`. `collect_slots` sized the slot from the same peeled call.
  gr := granted_agg_call_rhs(v, cx.decls, cx.src, a)
  if gr.granted {
    ov := cx.vchk
    cx.vchk = false
    emit_st_assign(ns, nl2, gr.e, sb, cx, a, nl)
    cx.vchk = ov
    return
  }
  x86_refuse_deref_arr_arm(v, cx, ns, nl2)  ## #1855 — an array `deref(p)` as an `if` / `match` arm
  x86_refuse_place_arr_arm(v, cx, ns, nl2)  ## #1992 — an array a place names there
  ## resolve a module-CONSTANT Var RHS to its value (`p := ORIGIN` / `s := MSG`) so the copy
  ## rides the existing struct-lit / str-lit / scalar emit — matching collect_slots' binding.
  ## #589 — but a bind, parameter or local of the same name SHADOWS the constant (Declarations §6.1),
  ## and that question is asked BEFORE the resolution: see `const_rhs_unshadowed` above.
  ## A module-level const STRUCT field is a compile-time value, but it is not a bare Var for
  ## const_rhs to resolve. Materialize the selected field before slot/value classification so a
  ## `str` field (for example TOOL-15's `app.version`) takes the existing two-word emit_str_assign
  ## path instead of bare emit_gas, whose deliberate scalar StrLit arm carries only the pointer word.
  ## `collect_slots` sizes the slot through the same `const_field_rhs` (#716).
  mut v := const_field_rhs(const_rhs_unshadowed(v, cx, ns), cx.decls, cx.src, a, cx.slots, cx.ctslots)
  rqa := require_agg_parts(v, cx.decls, cx.src, a)
  ## (TYP-6) the ANNOTATED-scalar-local (`x : u64 = s`) and scalar-RE-ASSIGN (`G = s` / `x = s`)
  ## aggregate-into-scalar soundness nets moved UP into `sema::check_program` (build-path gate).
  si := struct_lit_info(v)
  ei := enum_lit_info(v)
  ti := str_lit_info(v)
  ai := array_lit_info(v)
  csub := cx_subst(cx)
  if is_module_mut_global(cx.decls, cx.src, ns, nl2) {
    ## a write to a MUTABLE module GLOBAL. A multi-word AGGREGATE global (`G = S(…)` / `E.V(…)` /
    ## `"…"` / `[…]`) copies ALL its words via `emit_mut_global_whole_assign` (else a scalar store
    ## would silently drop every word past word 0 — a §Priority-1 miscompile); a NON-literal
    ## aggregate RHS fails loud there. A SCALAR global (`COUNTER = <scalar>`) takes the fast path
    ## below: `<eval v>; popq %rax; movq %rax, LABEL(%rip)`.
    ## #823 — a folded `Option(ptr(T))` global takes its one folded word (`emit_store_value`).
    gfs := global_folded_span(cx.decls, cx.src, ns, nl2)
    if gfs.n != 0 {
      emit_store_value(v, gfs, sb, cx, a, nl)
      push_str(sb, "  popq %rax\n  movq %rax, ")
      emit_global_label(sb, cx.decls, cx.src, ns, nl2)
      push_str(sb, "(%rip)\n")
    } else if not emit_mut_global_whole_assign(ns, nl2, v, sb, cx, a, nl) {
      emit_gas(v, sb, cx, a, nl)
      push_str(sb, "  popq %rax\n  movq %rax, ")
      emit_global_label(sb, cx.decls, cx.src, ns, nl2)
      push_str(sb, "(%rip)\n")
    }
  } else if st_dest_folded(ns, nl2, v, cx, a) {
    ## #775 — a NICHE-FOLDED `Option(ptr(T))` local takes ONE word from every initializer form
    ## (`collect_slots` binds it that way): the variant literal's pointer / 0, or the folded word any
    ## other recognized form (`emit_folded_option_value`'s scalar load) yields.
    emit_folded_option_assign(v, slot_of(cx.slots, cx.src, ns, nl2), sb, cx, a, nl)
  } else if deref(svec_at(SlotEntry, cx.slots, entry_of(cx.slots, cx.src, ns, nl2))).ek == 12 {
    ## FN-11: a static-closure STORE `s := fn(…){…}` (lifted to FnRef) whose env holds the captures —
    ## store each captured outer local's CURRENT value into `s`'s env words. The captures are the
    ## lifted lambda's LAST `ncap` params (in append order = env word order); env word `j` lives at
    ## slot `sslot + j` (byte `-(sslot+1+j)*8`).
    sent := deref(svec_at(SlotEntry, cx.slots, entry_of(cx.slots, cx.src, ns, nl2)))
    sslot := i64(sent.off)
    ncap := usize(sent.eek)
    lidx := lam_idx_by_fnpos(cx.decls, sent.sns)
    larity := deref(lower_ctx::decl_get(cx.decls, usize(lidx))).arity
    for j in 0..ncap {
      capsp := lam_param_span_at(cx.decls, usize(lidx), larity - ncap + j)
      capslot := slot_of(cx.slots, cx.src, capsp.s, capsp.n)
      push_str(sb, "  movq -")
      push_int(sb, (capslot + 1) * 8)
      push_str(sb, "(%rbp), %rax\n  movq %rax, -")
      push_int(sb, (sslot + 1 + i64(j)) * 8)
      push_str(sb, "(%rbp)\n")
    }
  } else if deref(svec_at(SlotEntry, cx.slots, entry_of(cx.slots, cx.src, ns, nl2))).ek == 11 {
    ## FN-11: `d : dyn fn(…)->R = dyn_over(ptr(mut store))` — build the two-word {code, env} fat pair.
    ## `env` = the address of `store`'s slot (which holds the captures). `code` = a compiler-synthesized
    ## monomorphic adapter emitted INLINE here (skipped by a `jmp` at runtime): it takes (env, user
    ## args…), SAVES env (%rdi) into %r11 (survives the arg-register shift, it is not a SysV arg reg),
    ## shifts the user args down one register (freeing the leading slot the env rode in), then appends
    ## ALL `ncap` captures loaded from env words (word `j` at `-j*8(%r11)`), and tail-jumps to the
    ## lifted lambda body `<mod>__lam<fnpos>(users…, cap0, …, cap(ncap-1))`.
    sv := dyn_over_store_span(v, a)
    sent := deref(svec_at(SlotEntry, cx.slots, entry_of(cx.slots, cx.src, sv.s, sv.n)))
    sslot := i64(sent.off)
    fnpos := sent.sns
    fms := sent.snl
    fml := sent.estride
    lidx := lam_idx_by_fnpos(cx.decls, fnpos)
    larity := deref(lower_ctx::decl_get(cx.decls, usize(lidx))).arity
    lts := local_type_span(cx.src, ns, nl2)
    nuser := dyn_type_nuser(cx.src, lts.s, lts.n)
    if larity < nuser or (larity - nuser) < 1 { panic("selfhost: FN-11 — a `dyn` closure needs at least one capture (a zero-capture closure is a plain fn value)") }
    ncap := larity - nuser
    ## FLOAT USER ARGUMENTS (FN-6 / SysV): an `f64`/`f32` user argument rides an SSE register
    ## (%xmm0..), which the leading environment pointer never occupies — so it needs NO shift and
    ## consumes NO integer slot. Only the INTEGER user args shift down one register, and the
    ## captures follow them at integer index `nint`. For an all-integer `dyn` type `nint == nuser`
    ## and every instruction below is byte-identical to the former unconditional shift.
    dftp := fnval_ty_pos(ns, nl2, cx.src, a)
    mut nint : usize = 0
    for i in 0..nuser {
      if dyn_user_arg_is_float(cx, dftp, i) == false { nint = nint + 1 }
    }
    ## A float-class CAPTURE parameter would be read from an %xmm the adapter never writes (it
    ## loads env words with `movq` into integer registers) — fail loud, never a silent wrong value.
    if lam_cap_is_float(cx.decls, cx.src, usize(lidx), larity, ncap) { panic("selfhost: FN-11 — a `dyn` closure capturing an `f64`/`f32`-TYPED value is unsupported (the adapter passes captures in the integer registers); leave the captured binding untyped or call the static closure directly") }
    if nint + ncap > 6 { panic("selfhost: FN-11 — a `dyn` closure with user-args + captures exceeding 6 integer registers is unsupported (stack passing not modelled)") }
    k := nl
    nl = nl + 1
    push_str(sb, "  jmp .Ldynend")
    push_int(sb, i64(k))
    push_str(sb, "\n.Ldynad")
    push_int(sb, i64(k))
    push_str(sb, ":\n  movq %rdi, %r11\n")
    mut mi := 0
    for i in 0..nuser {
      if dyn_user_arg_is_float(cx, dftp, i) == false {
        push_str(sb, "  movq ")
        emit_argreg(sb, mi + 1)
        push_str(sb, ", ")
        emit_argreg(sb, mi)
        push_str(sb, "\n")
        mi = mi + 1
      }
    }
    for j in 0..ncap {
      push_str(sb, "  movq ")
      push_int(sb, 0 - i64(j * 8))
      push_str(sb, "(%r11), ")
      emit_argreg(sb, nint + j)
      push_str(sb, "\n")
    }
    push_str(sb, "  jmp ")
    emit_mangled_def(sb, cx.src, fms, fml, fnpos, 0)
    push_str(sb, "\n.Ldynend")
    push_int(sb, i64(k))
    push_str(sb, ":\n")
    dbase := slot_of(cx.slots, cx.src, ns, nl2)
    push_str(sb, "  leaq .Ldynad")
    push_int(sb, i64(k))
    push_str(sb, "(%rip), %rax\n  movq %rax, -")
    push_int(sb, (dbase + 1) * 8)
    push_str(sb, "(%rbp)\n  leaq -")
    push_int(sb, (sslot + 1) * 8)
    push_str(sb, "(%rbp), %rax\n  movq %rax, -")
    push_int(sb, dbase * 8)
    push_str(sb, "(%rbp)\n")
  } else if struct_path_copy(v, ns, nl2, cx, a) {
    ## #1992: `c := x.xs[1]`, `c = v.s`: every byte of the struct, read at its place.
    emit_struct_place_at(v, slot_of(cx.slots, cx.src, ns, nl2), sb, cx, a, nl)
  } else if struct_branch_copy(v, ns, nl2, cx, a) {
    ## #1992: `c = if b { t } else { mk() }`: built beside `c`, which a branch may read, then copied.
    bsave := cx.agg_next
    bbase := slot_of(cx.slots, cx.src, ns, nl2)
    bent := deref(svec_at(SlotEntry, cx.slots, entry_of(cx.slots, cx.src, ns, nl2)))
    bnw := struct_words(cx.decls, cx.src, bent.sns, bent.snl, a)
    emit_agg_value_addr(v, AggSrc.Branch, bnw, sb, cx, a, nl)
    emit_place_copy_out(bent.sns, bent.snl, false, 0, bnw, bbase, sb, cx, a)
    cx.agg_next = bsave
  } else if rqa.ok {
    ## A require constructor is a complete aggregate value, not a scalar conversion. Its source is
    ## evaluated once into the destination local; the checked predicate receives a separate copy.
    base := slot_of(cx.slots, cx.src, ns, nl2)
    emit_require_agg_assign(v, base, sb, cx, a, nl)
  } else if si.is_s {
    base := slot_of(cx.slots, cx.src, ns, nl2)
    ## #909: a literal that may READ the local it is assigned to (`p = P(a = p.b, b = p.a)`) is built in a
    ## fresh agg-temp block and then copied, so no initializer reads a field an earlier one overwrote.
    ## The word-layout writer stores field by field in declaration order, so only an initializer after
    ## the first can be affected (`lit_tail_may_read_var`); the packed and byte-layout writers ZERO the
    ## destination first, so there every initializer counts. Every other literal is still built in
    ## place (the common case; no copy).
    zeroes_first := is_packed(cx.decls, cx.src, si.ss, si.sl) or std_struct_has_direct_byte_layout(cx.decls, cx.src, si.ss, si.sl, a)
    mut reads_dest := false
    if zeroes_first { reads_dest = lower_layout::expr_may_read_var(v, cx.src, ns, nl2) }
    if not zeroes_first { reads_dest = lower_layout::lit_tail_may_read_var(v, cx.src, ns, nl2) }
    if reads_dest {
      lnw := agg_lit_store_words(v, CSpan(s = 0, n = 0), cx, a)
      if lnw == 0 { panic("selfhost: a struct literal reassignment whose width does not resolve (#909)") }
      lsave := cx.agg_next
      lbase := emit_agg_lit_temp(v, lnw, sb, cx, a, nl)
      for k in 0..lnw {
        push_str(sb, "  movq -")
        push_frame_word(sb, usize(lbase), k)
        push_str(sb, "(%rbp), %rcx\n  movq %rcx, -")
        push_frame_word(sb, usize(base), k)
        push_str(sb, "(%rbp)\n")
      }
      cx.agg_next = lsave
    } else {
      emit_struct_assign(v, base, sb, cx, a, nl)
    }
  } else if ei.is_e {
    base := slot_of(cx.slots, cx.src, ns, nl2)
    ## §8 `@niche`: a NICHE-FOLDED `Option(ptr(T))` destination stores ONE word (no disc). Detect
    ## via the SLOT's recorded type span (set folded in collect_slots) so both a fresh binding and
    ## a later `s = …` reassignment route to the folded construct; any other enum → the 2-word path.
    ## RAW UNION write `u := U.m(value)` (spec Types §6.3) — store the payload at OFFSET 0, NO disc
    ## word (untagged). Detected by the enum-lit type resolving to a union decl (source-scan). Placed
    ## before the enum/niche paths; dormant for the self-host build (no union in `src/`+`lib/`).
    fent := deref(svec_at(SlotEntry, cx.slots, entry_of(cx.slots, cx.src, ns, nl2)))
    if is_union_decl(cx.decls, cx.src, ei.es, ei.el) {
      emit_union_assign(v, base, sb, cx, a, nl)
    } else {
      if fent.ek == 3 and is_niche_folded(cx.src, fent.sns, fent.snl) {
        emit_folded_option_assign(v, base, sb, cx, a, nl)
      } else {
        emit_enum_assign(v, base, sb, cx, a, nl)
      }
    }
  } else if ti.is_s and fixed_array_byte_eek(cx.src, ns, nl2) != 0 {
    ## The parser keeps `embed(...)` as a StrLit. An explicit byte-array annotation changes its
    ## storage class, so initialize the packed bytes rather than the two-word str pair.
    base := slot_of(cx.slots, cx.src, ns, nl2)
    lts := local_type_span(cx.src, ns, nl2)
    emit_embed_byte_assign(v, base, parse_arr_len(cx.src, lts.s, lts.n), sb)
  } else if ti.is_s {
    ## a `name := "…"` binding stores the {ptr, len} pair into the str local's slots
    base := slot_of(cx.slots, cx.src, ns, nl2)
    emit_str_assign(v, base, sb)
  } else if is_strat_call(v, cx.decls, cx.src) {
    ## a `name := str_at(base, len)` binding materializes the view's {ptr, len} pair and stores
    ## it into the str local's slots (the same layout as a literal / `sub` binding).
    base := slot_of(cx.slots, cx.src, ns, nl2)
    emit_strat_assign(v, base, sb, cx, a, nl)
  } else if is_slice_expr(v) and slice_arr_stride(v, cx.slots, cx.src) != 0 {
    ## a `s := arr[lo..hi]` TYPED array-slice binding: store the element-stride-aware {ptr, len}
    ## into the slice local's two words (the base is a raw scalar/float array, not a str).
    base := slot_of(cx.slots, cx.src, ns, nl2)
    emit_array_slice_assign(v, base, sb, cx, a, nl)
  } else if is_slice_expr(v) {
    ## a `name := base[lo..hi]` range-slice binding materializes the view's {ptr, len} pair
    ## and stores it into the str local's slots (the same layout as a `sub` binding).
    base := slot_of(cx.slots, cx.src, ns, nl2)
    emit_slice_assign(v, base, sb, cx, a, nl)
  } else if is_sub_call(v, cx.decls, cx.src, a) {
    ## a `name := sub(s, start, len)` binding materializes the view's {ptr, len} pair and
    ## stores it into the str local's slots (the same layout as a literal binding).
    base := slot_of(cx.slots, cx.src, ns, nl2)
    emit_sub_assign(v, base, sb, cx, a, nl)
  } else if is_bytes_call(v, cx.decls, cx.src) {
    ## a `name := bytes(x)` binding — the str→`[u8]` view (identical `{ptr, len}` repr).
    ## `emit_str_pair` emits `x`'s pair (it recognizes `bytes`); store it into the str
    ## local's slots (len at base+1, ptr at base — the same layout as a `sub` binding).
    base := slot_of(cx.slots, cx.src, ns, nl2)
    emit_str_pair(v, sb, cx, a, nl)
    push_str(sb, "  popq %rax\n  movq %rax, -")
    push_int(sb, base * 8)
    push_str(sb, "(%rbp)\n  popq %rax\n  movq %rax, -")
    push_int(sb, (base + 1) * 8)
    push_str(sb, "(%rbp)\n")
  } else if ai.is_a {
    ## a `name := [e0, …]` binding stores each element into the array local's slots
    base := slot_of(cx.slots, cx.src, ns, nl2)
    ## #909, the array form: `xs = [xs[1] + 3, xs[0], xs[2]]` built in place let element 1 read the
    ## element 0 the literal had just written. A word-layout literal that may read `xs` is built in a
    ## fresh agg-temp block and copied; the byte layouts (packed, standard-byte, tuple-byte, folded)
    ## have no temp-block writer yet, so such a literal fails loud there instead of answering wrong.
    mut built := false
    if array_slot_is_word_layout(base, cx, a) {
      if lower_layout::lit_tail_may_read_var(v, cx.src, ns, nl2) {
        anw := array_lit_words(v, cx, a)
        asave := cx.agg_next
        abase := agg_alloc_words(cx, anw)
        emit_array_assign(v, abase, sb, cx, nl)
        for k in 0..anw {
          push_str(sb, "  movq -")
          push_frame_word(sb, usize(abase), k)
          push_str(sb, "(%rbp), %rcx\n  movq %rcx, -")
          push_frame_word(sb, usize(base), k)
          push_str(sb, "(%rbp)\n")
        }
        cx.agg_next = asave
        built = true
      }
    } else if lower_layout::expr_may_read_var(v, cx.src, ns, nl2) {
      panic("selfhost: an array literal that may read the byte-layout array it is assigned to is not supported yet (#909)")
    }
    if not built { emit_array_assign(v, base, sb, cx, nl) }
  } else if fixed_array_byte_return_len(v, cx.decls, cx.src, a) >= 1 {
    ## BYTES: the bounded `[u8; N]` return is one or two packed words in %rax/%rdx. The byte-array
    ## local's data block begins at `-(base*8)(%rbp)` (the filler below its metadata slot), exactly
    ## the address used by `emit_index_addr`/`emit_array_assign`; store both returned words there.
    ## No other array return reaches this arm, so unsupported shapes retain their old rejects.
    base := slot_of(cx.slots, cx.src, ns, nl2)
    rnel := fixed_array_byte_return_len(v, cx.decls, cx.src, a)
    if rnel <= 8 {
      emit_gas(v, sb, cx, a, nl)
      push_str(sb, "  popq %rax\n  movq %rax, -")
      push_int(sb, base * 8)
      push_str(sb, "(%rbp)\n")
    }
    if rnel > 8 {
      emit_byte_array_return_value(v, sb, cx, a, nl)
      push_str(sb, "  movq %rax, -")
      push_int(sb, base * 8)
      push_str(sb, "(%rbp)\n  movq %rdx, -")
      push_int(sb, (base - 1) * 8)
      push_str(sb, "(%rbp)\n")
    }
  } else if str_ret_call(v, cx.decls, cx.src, deref(cx.mar)) or generic_inferred_str_ret(v, cx, a) {
    ## a `name := f(…)` where `f` returns a `str`: the call leaves ptr/%rax, len/%rdx
    ## (emit_struct_value's Call arm emits the call); store ptr at the base slot, len at base+1
    ## (the str-local {ptr,len} layout, same as emit_str_assign / a `sub` binding).
    base := slot_of(cx.slots, cx.src, ns, nl2)
    emit_struct_value(v, sb, cx, a, nl)
    push_str(sb, "  movq %rax, -")
    push_int(sb, (base + 1) * 8)
    push_str(sb, "(%rbp)\n  movq %rdx, -")
    push_int(sb, base * 8)
    push_str(sb, "(%rbp)\n")
  } else if abi_c_ret_mem_call(v, cx.decls, cx.src, a) {
    ## a `q := f(…)` where `f` is an @abi(c) callee returning a MEMORY struct (> 16 bytes, SysV
    ## sret): `q`'s slots (bound by `struct_ret_call` in collect_slots) are the destination —
    ## publish `q`'s base on `cx.sret_call` so `emit_abi_c_call_args` passes its ADDRESS as the
    ## hidden %rdi; the C callee writes the whole struct through that pointer straight into `q`'s
    ## slots (nothing to copy afterwards). Checked BEFORE `struct_ret_call` (a 3..7-word MEMORY
    ## return would otherwise take the register read-back path, which the C callee never fills).
    ## Gated on `@abi(c)` (src/ declares none) → fixpoint-neutral.
    base := slot_of(cx.slots, cx.src, ns, nl2)
    ov_sc := cx.sret_call
    cx.sret_call = base
    emit_struct_value(v, sb, cx, a, nl)
    cx.sret_call = ov_sc
  } else if sret_ret_call(v, cx.decls, cx.src, a) {
    ## a `name := f(…)` where `f` returns a struct > 7 words (SRET): allocate `name`'s slots as
    ## the destination, publish its slot base on `cx.sret_call` so `emit_call_args` passes its
    ## ADDRESS as the hidden %rdi, then emit the call. The callee writes the whole struct through
    ## that pointer directly into `name`'s slots — so nothing to copy afterwards.
    base := slot_of(cx.slots, cx.src, ns, nl2)
    refuse_sret_dst_arg(v, base, cx)
    ov_sc := cx.sret_call
    cx.sret_call = base
    emit_struct_value(v, sb, cx, a, nl)
    cx.sret_call = ov_sc
  } else if gen_ret_sret_span(v, cx.decls, cx.src, a).n != 0 {
    ## a `c := mk(S, …)` where a GENERIC fn returns its type param substituted to a struct > 7
    ## words: the SAME sret path as the concrete branch above — publish `c`'s slot base on
    ## `cx.sret_call` so `emit_call_args` hands the instance `c`'s ADDRESS in the hidden %rdi, and
    ## the instance (whose `d_is_sret` now also resolves through the substitution) writes the whole
    ## struct into `c`'s slots. Nothing to read back from the return registers.
    base := slot_of(cx.slots, cx.src, ns, nl2)
    refuse_sret_dst_arg(v, base, cx)
    ov_sc := cx.sret_call
    cx.sret_call = base
    emit_struct_value(v, sb, cx, a, nl)
    cx.sret_call = ov_sc
  } else if ufcs_ret_struct_span(v, cx.slots, cx.decls, cx.src, a).n != 0 {
    ## Hunk C: an implicit-UFCS `r := o.unwrap()` / `o.expect(m)` returning a MULTI-WORD struct
    ## payload (recovered from the receiver's slot type). Same register read-back as
    ## `gen_ret_struct_span`, but the return-struct span comes from the receiver, not an explicit
    ## type-arg. Placed BEFORE `gen_ret_struct_span` (which reads the receiver Var as a bogus arg-0).
    base := slot_of(cx.slots, cx.src, ns, nl2)
    emit_struct_value(v, sb, cx, a, nl)
    ucsp2 := ufcs_ret_struct_span(v, cx.slots, cx.decls, cx.src, a)
    rw := struct_words(cx.decls, cx.src, ucsp2.s, ucsp2.n, deref(cx.mar))
    for k in 0..rw {
      push_str(sb, "  movq ")
      emit_retreg(sb, k)
      push_str(sb, ", -")
      push_int(sb, (base - i64(k) + 1) * 8)
      push_str(sb, "(%rbp)\n")
    }
  } else if gen_ret_struct_span(v, cx.decls, cx.src, a).n != 0 {
    ## `p := id(P, …)` — a generic fn returning its type param (struct P): the instance leaves
    ## field k in emit_retreg(k); store each into p's slots (same as struct_ret_call, but the
    ## return-struct span comes from the substituted type-arg).
    base := slot_of(cx.slots, cx.src, ns, nl2)
    emit_struct_value(v, sb, cx, a, nl)
    gcsp2 := gen_ret_struct_span(v, cx.decls, cx.src, a)
    rw := struct_words(cx.decls, cx.src, gcsp2.s, gcsp2.n, deref(cx.mar))
    for k in 0..rw {
      push_str(sb, "  movq ")
      emit_retreg(sb, k)
      push_str(sb, ", -")
      push_int(sb, (base - i64(k) + 1) * 8)
      push_str(sb, "(%rbp)\n")
    }
  } else if try_bind_struct_words(v, cx.slots, cx.decls, cx.src, deref(cx.mar)) >= 2 {
    ## #752 — `name := <call>?` (#986: or `name := <call>.expect(m)`) whose payload is a MULTI-WORD struct. The `?` value is only payload
    ## word 0, so the generic path bound word 0 and left every other field as whatever the frame held
    ## (`x.a + x.b` read 0 + 0 where the callee returned 20 + 22). Run the `?` test, then store payload
    ## word k (in `emit_retreg(k+1)`, behind the discriminant in %rax) into the local's slot k, exactly
    ## as the struct-returning call arm below stores `emit_retreg(k)`.
    base := slot_of(cx.slots, cx.src, ns, nl2)
    tw := try_bind_struct_words(v, cx.slots, cx.decls, cx.src, deref(cx.mar))
    ## The register convention carries the discriminant plus six payload words (%rdx … %r11); a wider
    ## payload would come back through SRET, which this binding does not stage. Refuse it, located.
    if tw > 6 { panic("selfhost: `x := <call>?` over an Ok payload wider than six words is not lowered yet (#752); bind the Result and `match` it") }
    tbu := try_bind_unwrap(v, cx.decls, cx.src, deref(cx.mar))
    if unwrap_is_expect(tbu.kind) {
      emit_unwrap_check(tbu.recv, Option(ptr(Expr)).Some(tbu.msg), sb, cx, a, nl)
    } else {
      emit_unwrap_check(tbu.recv, Option(ptr(Expr)).None, sb, cx, a, nl)
    }
    for k in 0..tw {
      push_str(sb, "  movq ")
      emit_retreg(sb, k + 1)
      push_str(sb, ", -")
      push_int(sb, (base - i64(k) + 1) * 8)
      push_str(sb, "(%rbp)\n")
    }
  } else if struct_ret_call(v, cx.decls, cx.src, a) {
    ## a `name := f(…)` where `f` returns a 2..7-word struct: the call leaves field k in
    ## `emit_retreg(k)` (%rax:%rdx:%rcx:%r8:%r9:%r10:%r11); store each into the local's slots.
    base := slot_of(cx.slots, cx.src, ns, nl2)
    emit_struct_value(v, sb, cx, a, nl)
    ## Types §9.4 — a GENERIC `-> Box(T)` return at an AGGREGATE type-arg stages the RESOLVED
    ## `Box(P)` width (the raw `Box(T)` sizes to one word); 0/0 for every other call → unchanged.
    csp2 := call_ret_struct_span(v, cx.decls, cx.src, deref(cx.mar))
    gcs2 := subst_gen_struct_ret_span(v, cx.decls, cx.src, deref(cx.mar), cx.mar)
    mut rws := csp2.s
    mut rwn := csp2.n
    if gcs2.n != 0 { rws = gcs2.s ; rwn = gcs2.n }
    rw := struct_words(cx.decls, cx.src, rws, rwn, deref(cx.mar))
    for k in 0..rw {
      push_str(sb, "  movq ")
      emit_retreg(sb, k)
      push_str(sb, ", -")
      push_int(sb, (base - i64(k) + 1) * 8)
      push_str(sb, "(%rbp)\n")
    }
  } else if slice_ret_call(v, cx.decls, cx.src, a) {
    ## a `r := f(…)` where `f` returns `Slice(T)` by value: the call leaves ptr in `emit_retreg(0)`
    ## (%rax) and len in `emit_retreg(1)` (%rdx). Store ptr into word 0 (`(base+1)*8`) and len into
    ## word 1 (`base*8`) — the same {ptr, len} slot layout `emit_array_slice_assign` writes for a
    ## `s := arr[lo..hi]` view, so every ek-5 slice read path applies unchanged.
    base := slot_of(cx.slots, cx.src, ns, nl2)
    emit_struct_value(v, sb, cx, a, nl)
    push_str(sb, "  movq %rax, -")
    push_int(sb, (base + 1) * 8)
    push_str(sb, "(%rbp)\n  movq %rdx, -")
    push_int(sb, base * 8)
    push_str(sb, "(%rbp)\n")
  } else if is_cas_call(v, cx.src) {
    ## `r := atomic::cas_*(p, expected, new, ok, fail)` — atomic compare-and-swap. On x86_64 a
    ## single `lock cmpxchgq` (cas_weak == cas_strong — no spurious failure): expected in %rax,
    ## new in %rbx, p in %rcx. After: %rax = the CURRENT (old) value, ZF = swapped?. Store
    ## current → `r.0`, succeeded (`setz`) → `r.1` (the 2-word tuple slot bound in collect_slots).
    base := slot_of(cx.slots, cx.src, ns, nl2)
    cp := call_parts(v)
    emit_gas(arg_expr_at(cp.ah, 1, a), sb, cx, a, nl)   ## expected → %rax
    emit_gas(arg_expr_at(cp.ah, 2, a), sb, cx, a, nl)   ## new → %rbx
    emit_gas(arg_expr_at(cp.ah, 0, a), sb, cx, a, nl)   ## p → %rcx (stack top)
    push_str(sb, "  popq %rcx\n  popq %rbx\n  popq %rax\n  lock cmpxchgq %rbx, (%rcx)\n  setz %dl\n  movzbq %dl, %rdx\n")
    push_str(sb, "  movq %rax, -")
    push_int(sb, (base + 1) * 8)
    push_str(sb, "(%rbp)\n  movq %rdx, -")
    push_int(sb, base * 8)
    push_str(sb, "(%rbp)\n")
  } else if tuple_ret_call(v, cx.decls, cx.src, a) {
    ## a `name := f(…)` where `f` returns a TUPLE `(…)`: the call leaves component k in
    ## `emit_retreg(k)` (%rax:%rdx:…); store each into the local's N array slots. `t.0`/`t.1`
    ## then read them via the array-element path (same as a tuple LITERAL binding).
    base := slot_of(cx.slots, cx.src, ns, nl2)
    rw := call_ret_tuple_words(v, cx.decls, cx.src, a)
    if rw >= 8 {
      ## a WIDE (>= 8-component) tuple return rides SRET: pass `name`'s ADDRESS as the hidden
      ## %rdi and let the callee write every component through it — no register read-back (the
      ## `emit_retreg` loop below tops out at %r11 = 7 words, so components 7.. used to come back
      ## as whatever those registers held: a SILENT garbage tail). The tuple dual of the wide-
      ## struct / wide-enum sret callers. `name`'s N slots were reserved by `tuple_ret_call` in
      ## collect_slots (unchanged) and use the same word layout the callee writes.
      ov_tsc := cx.sret_call
      cx.sret_call = base
      emit_struct_value(v, sb, cx, a, nl)
      cx.sret_call = ov_tsc
    } else {
    emit_struct_value(v, sb, cx, a, nl)
    for k in 0..rw {
      push_str(sb, "  movq ")
      emit_retreg(sb, k)
      push_str(sb, ", -")
      push_int(sb, (base - i64(k) + 1) * 8)
      push_str(sb, "(%rbp)\n")
    }
    }
  } else if enum_sret_ret_call(v, cx.decls, cx.src, a) {
    ## a `name := f(…)` where `f` returns a WIDE enum (SRET): pass `name`'s ADDRESS as the hidden
    ## %rdi, the callee writes the whole enum through it — no register read-back. The enum dual of
    ## the wide-struct sret caller above. `name`'s enum slots were reserved by `enum_ret_call_d`
    ## in collect_slots (that binding is unchanged; only the emit switches to the pointer path).
    base := slot_of(cx.slots, cx.src, ns, nl2)
    ov_sc := cx.sret_call
    cx.sret_call = base
    emit_enum_value(v, sb, cx, a, nl)
    cx.sret_call = ov_sc
  } else if gen_ret_enum_span(v, cx.decls, cx.src, a).n != 0 {
    ## `o := id(Opt, …)` — a generic fn returning its type param (enum Opt): the instance leaves
    ## disc/%rax + payload/%rdx…; store each word into o's slots (like enum_ret_call, the enum
    ## span comes from the recorded slot / substituted type-arg).
    base := slot_of(cx.slots, cx.src, ns, nl2)
    eent := deref(svec_at(SlotEntry, cx.slots, entry_of(cx.slots, cx.src, ns, nl2)))
    etw := 1 + enum_inst_words(cx.decls, cx.src, eent.sns, eent.snl, a)
    emit_enum_value(v, sb, cx, a, nl)
    for k in 0..etw {
      push_str(sb, "  movq ")
      emit_retreg(sb, k)
      push_str(sb, ", -")
      push_int(sb, (base - i64(k) + 1) * 8)
      push_str(sb, "(%rbp)\n")
    }
  } else if enum_ret_call_d(v, cx.decls, cx.src, deref(cx.mar)) {
    ## a `name := f(…)` where `f` returns an ENUM: the call leaves disc in %rax and payload
    ## word i in `emit_retreg(i+1)` (%rdx, %rcx, …). Store word k at slot `base+k` (disc at
    ## base, payload[i] at base+1+i — the layout `bind_enum_slot` reserves). A single-payload
    ## enum stores exactly %rax + %rdx (byte-identical); a wider payload (`Option(Pt)`) copies
    ## the extra registers so a multi-word struct value is not truncated.
    base := slot_of(cx.slots, cx.src, ns, nl2)
    ## Read the RECORDED slot span (collect_slots stored the SUBSTITUTED `Enum(concrete)` for a
    ## generic return whose payload was a callee type-param), so a wide struct payload is staged
    ## whole. For a concrete-return call the slot span == the declared span → byte-identical.
    eent := deref(svec_at(SlotEntry, cx.slots, entry_of(cx.slots, cx.src, ns, nl2)))
    etw := 1 + enum_inst_words(cx.decls, cx.src, eent.sns, eent.snl, a)
    emit_enum_value(v, sb, cx, a, nl)
    for k in 0..etw {
      push_str(sb, "  movq ")
      emit_retreg(sb, k)
      push_str(sb, ", -")
      push_int(sb, (base - i64(k) + 1) * 8)
      push_str(sb, "(%rbp)\n")
    }
  } else if is_deref_arr_copy(v, cx.src, ns, deref_arr_decl_type(v, cx.src, ns, nl2, x86_arr_decl_span(v, cx.slots, cx.ctslots, cx.src, ns, nl2), x86_deref_arr_pointee(v, cx.slots, cx.src))) {
    ## #1809 — `v : [T; N] = deref(p)`, or `v = deref(p)` over a local declared `[T; N]`: evaluate the
    ## pointer, then copy all `N` elements out of the pointee (Memory §4.3, Types §6.4) into the block
    ## `collect_slots` reserved from the same shape at the declaration.
    dac := deref_arr_copy(v, cx.src, ns, deref_arr_decl_type(v, cx.src, ns, nl2, x86_arr_decl_span(v, cx.slots, cx.ctslots, cx.src, ns, nl2), x86_deref_arr_pointee(v, cx.slots, cx.src)))
    match dac {
      DacNone => {}
      DacBytes | DacWords => {
        x86_deref_arr_slot_fits(cx.slots, cx.src, ns, nl2, dac)
        ## the pointer of `unchecked deref(p)` lies inside the region (Grammar §3.7): emit it with
        ## `cx.vchk` false, as `emit_gas`' own `Expr::Unchecked` arm does, so a mode-polymorphic
        ## callee in it takes its unchecked instance (Comptime §7.5; round-5 review: 41 for 42)
        old_vchk := cx.vchk
        if is_unchecked_expr(v) { cx.vchk = false }
        emit_gas(deref_inner_expr(deref_arr_value(v)), sb, cx, a, nl)
        cx.vchk = old_vchk
        push_str(sb, "  popq %rax\n")
        emit_deref_arr_elems(sb, slot_of(cx.slots, cx.src, ns, nl2), dac)
      }
    }
  } else if deref_struct_span(v, cx.slots, cx.src).n != 0 {
    ## a `s := deref(p)` where p is a pointer-to-struct: load p's value (the pointee word-0
    ## address) into %rax, then copy each pointee word from `-(k*8)(%rax)` into s's slots
    ## (the read dual of the multi-word store; down-growing pointee layout).
    dsp := deref_struct_span(v, cx.slots, cx.src)
    nf := struct_words(cx.decls, cx.src, dsp.s, dsp.n, a)
    dst := slot_of(cx.slots, cx.src, ns, nl2)
    pv := deref_var_span(v)
    pent := deref(svec_at(SlotEntry, cx.slots, entry_of(cx.slots, cx.src, pv.s, pv.n)))
    push_str(sb, "  movq -")
    push_int(sb, (pent.off + 1) * 8)
    push_str(sb, "(%rbp), %rax\n")
    for k in 0..nf {
      push_str(sb, "  movq ")
      push_int(sb, i64(k * 8))
      push_str(sb, "(%rax), %rcx\n  movq %rcx, -")
      push_int(sb, i64((dst - i64(k) + 1) * 8))
      push_str(sb, "(%rbp)\n")
    }
  } else if deref_field_struct_span(v, cx.slots, cx.decls, cx.src, a).n != 0 {
    ## an `ab := deref(v.arena)`: lower the inner `v.arena` FIELD read (its value — the pointer —
    ## lands on the stack), pop it into %rax, then copy each pointee word from `-(k*8)(%rax)` into
    ## ab's slots (identical to the `deref(<call>)` copy; the field read supplies the pointer).
    dfs := deref_field_struct_span(v, cx.slots, cx.decls, cx.src, a)
    nf := struct_words(cx.decls, cx.src, dfs.s, dfs.n, a)
    dst := slot_of(cx.slots, cx.src, ns, nl2)
    inner := deref_inner_expr(v)
    emit_gas(inner, sb, cx, a, nl)
    push_str(sb, "  popq %rax\n")
    for k in 0..nf {
      push_str(sb, "  movq ")
      push_int(sb, i64(k * 8))
      push_str(sb, "(%rax), %rcx\n  movq %rcx, -")
      push_int(sb, i64((dst - i64(k) + 1) * 8))
      push_str(sb, "(%rbp)\n")
    }
  } else if deref_call_struct_span(v, cx.decls, cx.src, a).n != 0 {
    ## a `s := deref(get(T, …))`: lower the pointer-producing call (its result is the
    ## pointee word-0 address in %rax), then copy each word from `-(k*8)(%rax)` into s's slots.
    dcs := deref_call_struct_span(v, cx.decls, cx.src, a)
    nf := struct_words(cx.decls, cx.src, dcs.s, dcs.n, a)
    dst := slot_of(cx.slots, cx.src, ns, nl2)
    inner := deref_inner_expr(v)
    emit_gas(inner, sb, cx, a, nl)
    push_str(sb, "  popq %rax\n")
    for k in 0..nf {
      push_str(sb, "  movq ")
      push_int(sb, i64(k * 8))
      push_str(sb, "(%rax), %rcx\n  movq %rcx, -")
      push_int(sb, i64((dst - i64(k) + 1) * 8))
      push_str(sb, "(%rbp)\n")
    }
  } else if deref_call_ret_struct_span(v, cx.decls, cx.src, a, cx.gp_s, cx.gp_l, cx.it_s, cx.it_l, cx.gp2_s, cx.gp2_l, cx.it2_s, cx.it2_l).n != 0 {
    ## a `existing := deref(key_at(K, …))` inside an INSTANCE: resolve K via the return type +
    ## the enclosing instance substitution, copy the struct's words from the pointee into
    ## `existing`'s slots (the emit dual of the collect_slots reservation above).
    drs := deref_call_ret_struct_span(v, cx.decls, cx.src, a, cx.gp_s, cx.gp_l, cx.it_s, cx.it_l, cx.gp2_s, cx.gp2_l, cx.it2_s, cx.it2_l)
    nf := struct_words(cx.decls, cx.src, drs.s, drs.n, a)
    dst := slot_of(cx.slots, cx.src, ns, nl2)
    inner := deref_inner_expr(v)
    emit_gas(inner, sb, cx, a, nl)
    push_str(sb, "  popq %rax\n")
    for k in 0..nf {
      push_str(sb, "  movq ")
      push_int(sb, i64(k * 8))
      push_str(sb, "(%rax), %rcx\n  movq %rcx, -")
      push_int(sb, i64((dst - i64(k) + 1) * 8))
      push_str(sb, "(%rbp)\n")
    }
  } else if deref_enum_pointee_span(v, cx.slots, cx.decls, cx.src, a, ptr(csub)).n != 0 {
    ## a `st := deref(node_ptr(E, …))` / `v := deref(p)` (#790): lower the pointer (a call, or the
    ## pointer variable — either leaves the pointee word-0 address on the stack), then copy each of
    ## the enum's `1 + max_arity` words from `(k*8)(%rax)` into st's slots — the enum dual of the
    ## deref-struct copy, so a following `match st` reads valid words.
    dce := deref_enum_pointee_span(v, cx.slots, cx.decls, cx.src, a, ptr(csub))
    nf := 1 + enum_inst_words(cx.decls, cx.src, dce.s, dce.n, a)
    dst := slot_of(cx.slots, cx.src, ns, nl2)
    inner := deref_inner_expr(v)
    emit_gas(inner, sb, cx, a, nl)
    push_str(sb, "  popq %rax\n")
    for k in 0..nf {
      push_str(sb, "  movq ")
      push_int(sb, i64(k * 8))
      push_str(sb, "(%rax), %rcx\n  movq %rcx, -")
      push_int(sb, i64((dst - i64(k) + 1) * 8))
      push_str(sb, "(%rbp)\n")
    }
  } else if deref_inst_enum_span_cx(v, cx).n != 0 {
    ## #1369 — the emit dual of the collect_slots reservation (an enum pointee reached only through
    ## the instance substitution): copy the enum's words (one if niche-folded) into the local's slots.
    die := deref_inst_enum_span_cx(v, cx)
    dst := slot_of(cx.slots, cx.src, ns, nl2)
    emit_gas(deref_inner_expr(v), sb, cx, a, nl)
    push_str(sb, "  popq %rax\n")
    emit_words_from_rax(sb, dst, enum_elem_words(cx.decls, cx.src, die.s, die.n, a))
  } else if is_mut_struct_global_var(v, cx.decls, cx.src) {
    ## `p := STATE` — snapshot a mutable STRUCT global: copy its CURRENT `.data` words (ascending
    ## `LABEL + k*8`) into `p`'s down-growing frame slots. `leaq LABEL(%rip)` (PIE-safe base), then
    ## word k → `-(dst + k + 1)*8(%rbp)`. A runtime copy — `p` is thereafter independent.
    gvn := var_name_span(v)
    gmgv := mut_global_value(cx.decls, cx.src, gvn.s, gvn.n)
    gsli := struct_lit_info(gmgv)
    nfg := struct_words(cx.decls, cx.src, gsli.ss, gsli.sl, a)
    dstg := slot_of(cx.slots, cx.src, ns, nl2)
    push_str(sb, "  leaq ")
    emit_global_label(sb, cx.decls, cx.src, gvn.s, gvn.n)
    push_str(sb, "(%rip), %rax\n")
    for k in 0..nfg {
      push_str(sb, "  movq ")
      push_int(sb, i64(k * 8))
      push_str(sb, "(%rax), %rcx\n  movq %rcx, -")
      push_int(sb, i64((dstg - i64(k) + 1) * 8))
      push_str(sb, "(%rbp)\n")
    }
  } else if is_mut_enum_global_var(v, cx.decls, cx.src) {
    ## `s := STATE` — snapshot a mutable ENUM global: copy its `1 + max_arity` `.data` words
    ## (ascending `[disc, payload…]` at LABEL + k*8) into `s`'s enum slots (word k at
    ## `-(dst+k+1)*8` — the same flat layout as a struct snapshot).
    evn := var_name_span(v)
    egli := enum_lit_info(mut_global_value(cx.decls, cx.src, evn.s, evn.n))
    enw := 1 + enum_inst_words(cx.decls, cx.src, egli.es, egli.el, a)
    edst := slot_of(cx.slots, cx.src, ns, nl2)
    push_str(sb, "  leaq ")
    emit_global_label(sb, cx.decls, cx.src, evn.s, evn.n)
    push_str(sb, "(%rip), %rax\n")
    for k in 0..enw {
      push_str(sb, "  movq ")
      push_int(sb, i64(k * 8))
      push_str(sb, "(%rax), %rcx\n  movq %rcx, -")
      push_int(sb, i64((edst - i64(k) + 1) * 8))
      push_str(sb, "(%rbp)\n")
    }
  } else if bin_operator_ret_struct(v, cx.decls, cx.src, cx.slots, a).n != 0 {
    ## `r := a <op> b` where `<op>` is a user operator RETURNING a struct (`@inline` or the
    ## non-inline fallback): the routed Bin (`emit_gas` → the operator path) leaves the result's
    ## `rw` words on the stack (word 0 at the bottom, word rw-1 on top). Pop them into `r`'s
    ## slots (word rw-1 first → slot base+rw-1).
    ## `r` was sized as that struct by `bin_operator_ret_struct` in collect_slots, so `r.field`
    ## resolves. A 1-word result pops exactly one word (like a scalar store).
    brs := bin_operator_ret_struct(v, cx.decls, cx.src, cx.slots, a)
    rw := struct_words(cx.decls, cx.src, brs.s, brs.n, deref(cx.mar))
    base := slot_of(cx.slots, cx.src, ns, nl2)
    emit_gas(v, sb, cx, a, nl)
    for j in 0..rw {
      k := rw - 1 - j
      push_str(sb, "  popq %rax\n  movq %rax, -")
      push_int(sb, (base - i64(k) + 1) * 8)
      push_str(sb, "(%rbp)\n")
    }
  } else if bitcast_struct_target(v, cx.decls, cx.src).n != 0 {
    ## `y := bitcast(<UserStruct>, x)` — the parser-preserved aggregate reinterpret. `y` was
    ## reserved as the TARGET struct by collect_slots; copy the SOURCE aggregate `x`'s words into
    ## `y`'s slots (bit-identical, same size). Packed structs are checked by exact byte width;
    ## other aggregates retain the existing word-count check. The source must be a struct VAR;
    ## fail loud (never a silent copy) when the reinterpret's size contract is violated.
    btsc := bitcast_struct_target(v, cx.decls, cx.src)
    inner := bitcast_inner_expr(v)
    nfbc := struct_words(cx.decls, cx.src, btsc.s, btsc.n, a)
    iva := var_agg_info(inner, cx.slots, cx.src)
    if iva.ek != 2 { panic("selfhost: bitcast to a struct expects a struct VARIABLE source (bitcast of a call/expression result to a struct is not lowered — bind the source to a local first)") }
    if aggregate_bitcast_width_bytes(cx.decls, cx.src, iva.s, iva.n, a) != aggregate_bitcast_width_bytes(cx.decls, cx.src, btsc.s, btsc.n, a) {
      lower_show_src_line(cx.src, btsc.s)
      panic("selfhost: aggregate bitcast between structs of different bit width (bitcast requires equal bit-width)")
    }
    dstbc := slot_of(cx.slots, cx.src, ns, nl2)
    isvc := var_name_span(inner)
    isentc := deref(svec_at(SlotEntry, cx.slots, entry_of(cx.slots, cx.src, isvc.s, isvc.n)))
    emit_agg_slot_copy(isentc.off, isentc.is_ref, dstbc, nfbc, sb)
  } else if bitcast_enum_target(v, cx.decls, cx.src).n != 0 {
    ## `y := bitcast(<UserEnum>, x)` — the ENUM arm of the same parser-preserved reinterpret, and the
    ## arm whose absence made this a silent wrong value: the node fell through to the scalar identity
    ## store, so only word 0 (the discriminant) moved and `match y`'s payload bindings read whatever
    ## the neighbouring frame words held. Types §3.4/§4.4 make a bitcast the identity on the block,
    ## so copy the source enum's whole `1 + max-payload` image into `y`'s slots. `y` was reserved as
    ## the TARGET enum by collect_slots, so the arms resolve against IT. Equal bit width is checked
    ## with the SAME `aggregate_bitcast_width_bytes` the struct arm uses — it resolves an enum span by
    ## its instance layout — and a violated size contract or a non-VAR source fails loud rather than
    ## copying part of a value.
    btec := bitcast_enum_target(v, cx.decls, cx.src)
    einner := bitcast_inner_expr(v)
    nwbe := 1 + enum_inst_words(cx.decls, cx.src, btec.s, btec.n, a)
    eva := var_agg_info(einner, cx.slots, cx.src)
    if eva.ek != 3 { panic("selfhost: bitcast to an enum expects an enum VARIABLE source (bitcast of a call/expression result to an enum is not lowered — bind the source to a local first)") }
    if aggregate_bitcast_width_bytes(cx.decls, cx.src, eva.s, eva.n, a) != aggregate_bitcast_width_bytes(cx.decls, cx.src, btec.s, btec.n, a) {
      lower_show_src_line(cx.src, btec.s)
      panic("selfhost: aggregate bitcast between enums of different bit width (bitcast requires equal bit-width)")
    }
    dstbe := slot_of(cx.slots, cx.src, ns, nl2)
    esvc := var_name_span(einner)
    esentc := deref(svec_at(SlotEntry, cx.slots, entry_of(cx.slots, cx.src, esvc.s, esvc.n)))
    emit_agg_slot_copy(esentc.off, esentc.is_ref, dstbe, nwbe, sb)
  } else if fixed_arr_copy_len(v, cx.slots, cx.src, ns, nl2, local_type_span(cx.src, ns, nl2).s, local_type_span(cx.src, ns, nl2).n) > 0 {
    ## #937 — `ys : [T; N] = xs` / `ys = xs`: copy the WHOLE `N`-element block. `collect_slots` has
    ## reserved `ys` as that block (the branch beside the struct/enum `Var` binding there), and
    ## `fixed_arr_block_words` is the ONE count both the reservation and this copy read, so the words
    ## that move cannot disagree with the words reserved. `emit_agg_slot_copy` is THE whole-aggregate
    ## frame-slot copy of this band: word `k` of a local source at slot `off - k` lands at slot
    ## `dst - k`, which for an `ek == 5` array is element `k` at stride 1, or element `k / stride`
    ## word `k % stride` for a struct/enum element (q3: `[R; 2]` moves all four words). Before this the
    ## binding took the generic SCALAR store: one word moved, `ys[0]` got `xs[0]` and every later
    ## element read the neighbour's frame word — MEASURED `ys[1] + ys[2]` = 12 where `[5,7,9]` owes 16,
    ## and `ys[1]` = 5 after `xs[1] = 1` where a copy must not alias. Types §6.4 + Memory §5.9.
    ## A BYTE-PACKED array (`[u8|i8|bits8; N]`) keeps a DIFFERENT origin — its data block starts at
    ## `-(base*8)(%rbp)` and grows up, one word above a word array's element 0 — so it copies through
    ## that origin rather than `emit_agg_slot_copy`'s slot descent. Same `nw`, different base word.
    baseac := slot_of(cx.slots, cx.src, ns, nl2)
    avsn := var_name_span(v)
    asent := deref(svec_at(SlotEntry, cx.slots, entry_of(cx.slots, cx.src, avsn.s, avsn.n)))
    nwac := fixed_arr_block_words(usize(fixed_arr_copy_len(v, cx.slots, cx.src, ns, nl2, local_type_span(cx.src, ns, nl2).s, local_type_span(cx.src, ns, nl2).n)), asent.eek, asent.estride)
    if is_byte_array_eek(asent.eek) {
      mut jb : usize = 0
      while jb < nwac {
        push_str(sb, "  movq -")
        push_int(sb, (i64(asent.off) - i64(jb)) * 8)
        push_str(sb, "(%rbp), %rcx\n  movq %rcx, -")
        push_int(sb, (baseac - i64(jb)) * 8)
        push_str(sb, "(%rbp)\n")
        jb += 1
      }
    } else {
      emit_agg_slot_copy(asent.off, asent.is_ref, baseac, nwac, sb)
    }
  } else if var_agg_info(v, cx.slots, cx.src).ek != 0 {
    ## `x := <struct/enum var>` — COPY the source aggregate's words into `x`'s fresh slots. A
    ## LOCAL source keeps word k at slot `off+k`; a by-REF PARAM (`is_ref`) holds a POINTER at
    ## its slot with word k at `-(k*8)(ptr)` (down-growing pointee). Struct = `nf` words; enum =
    ## `1 + payload` words (disc + payload).
    va := var_agg_info(v, cx.slots, cx.src)
    mut nfc := 0
    if va.ek == 2 { nfc = aggregate_words(cx.decls, cx.src, va.s, va.n, a) }
    else { nfc = 1 + enum_inst_words(cx.decls, cx.src, va.s, va.n, a) }
    dstc := slot_of(cx.slots, cx.src, ns, nl2)
    svc := var_name_span(v)
    sentc := deref(svec_at(SlotEntry, cx.slots, entry_of(cx.slots, cx.src, svc.s, svc.n)))
    emit_agg_slot_copy(sentc.off, sentc.is_ref, dstc, nfc, sb)
  } else if (deref_view_span_cx(v, cx).n != 0 or deref_addr_view_ptr_local(v, cx.slots, cx.src)) and view_dest_is_local(cx.slots, cx.src, ns, nl2) {
    ## CLAYOUT S3(b) — `t := deref(<pointer to a §7 VIEW>)`: the pointee IS the two-word
    ## `{ptr, len}` pair. `emit_str_pair`'s `Deref` arm reads BOTH words at the ascending
    ## pointee offsets and `emit_pair_field_store` pops them into the destination's word 0 / 1
    ## — the same landing the `t := <str var>` copy below uses. Gated on the destination being
    ## a DIRECT 2-word view local (`bind_str_slot` bound it as one).
    ##
    ## The bound form needs BOTH halves to agree, and issue #483 is what happens when only one
    ## does. `collect_slots` reserves the destination's TWO words and this arm WRITES them; a
    ## reservation without the store leaves word 1 (`len`) never written, which is the 0 the issue
    ## measured. `deref_view_span_cx` is span-valued and answers {0,0} for an INFERRED
    ## `q := ptr(<str local>)` — `str` is structural, so no `str` span exists in the source — so the
    ## second alternative asks the same source scan the binder and the inline read (#456/#482) use,
    ## as a BOOLEAN. Purely ADDITIVE: a pointer the span resolver resolves keeps the unchanged first
    ## alternative, and the `view_dest_is_local` gate is unchanged, so a by-ref destination still
    ## keeps its previous lowering.
    base := slot_of(cx.slots, cx.src, ns, nl2)
    emit_pair_field_store(v, base, sb, cx, a, nl)
  } else if view_var_kind(v, cx.slots, cx.src) != 0 and view_dest_is_local(cx.slots, cx.src, ns, nl2) {
    ## Types §9.4 / §7.2 — `t := <str/Slice(T) var>`: a plain Var-to-Var copy of a 2-word
    ## `{ptr, len}` VIEW. `emit_str_pair` already materializes the pair for every source shape
    ## (a str LOCAL's two frame words, a str/slice PARAM's pointer to the caller's pair, a slice
    ## view local's direct words), and `emit_pair_field_store` pops it into the destination's
    ## word 0 / word 1 — the same layout `emit_str_assign` / `emit_array_slice_assign` write, so
    ## every `.len` / `.ptr` / `t[i]` / `for x in t` read applies unchanged. Before this the copy
    ## fell to the generic SCALAR store below: ONE word survived, so `t.len` read 0 and a PARAM
    ## source stored the caller's pair ADDRESS instead of the data pointer — both SILENT.
    ## Gated on the destination being a DIRECT 2-word view local (`view_dest_is_local`), so a
    ## by-ref (param) destination keeps its previous lowering rather than clobbering its pointer.
    base := slot_of(cx.slots, cx.src, ns, nl2)
    emit_pair_field_store(v, base, sb, cx, a, nl)
  } else if field_read_agg(v, cx.slots, cx.decls, cx.src, a).kind != 0 {
    ## `x := s.f` (f a struct/enum field of a LOCAL struct) — copy the field's words from the base
    ## struct (word k at slot `boff + fwo + k`) into `x`'s fresh slots. The aggregate-field extract
    ## the scalar store dropped (it delivered only word 0 → a silent 0/garbage).
    fra := field_read_agg(v, cx.slots, cx.decls, cx.src, a)
    mut nfr := 0
    if fra.kind == 2 { nfr = aggregate_words(cx.decls, cx.src, fra.s, fra.n, a) }
    ## kind 4 = a `str` field: exactly 2 words ({ptr, len}) — the destination is a str local
    ## (`bind_str_slot`), whose word 0/1 slots descend the same way the copy loop below writes.
    else if fra.kind == 4 { nfr = 2 }
    else { nfr = 1 + enum_inst_words(cx.decls, cx.src, fra.s, fra.n, a) }
    dstr := slot_of(cx.slots, cx.src, ns, nl2)
    ## CLAYOUT S3(c) — THE BYTE-PRECISE WHOLE-VALUE COPY. When the source is a nested child of a
    ## standard byte-layout root whose §6.1 image is NOT its word image, the word loop below copies
    ## whole words out of (say) a 4-byte child into a destination read back at word offsets: measured
    ## exit 1 on all three cross backends with S3(b)'s writer in and its fence out. `std_copy_kind`
    ## decides — once, in `lower_layout`, for all four backends — whether such a child has a
    ## byte-precise copy and of which shape, and `emit_standard_copy` spells the moves. A
    ## WORD-GRANULAR child is deliberately NOT routed here: for it the word copy IS the byte copy
    ## (audit §5's staging principle), so every shape that worked before keeps its exact emission.
    ## `standard_field_path` is re-walked rather than threaded through `FieldAgg`, so the byte offset
    ## comes from the same query the READERS use instead of a second copy of the sum.
    s3cp := standard_field_path(v, cx.slots, cx.decls, cx.src, a)
    mut s3cok := false
    if s3cp.ok and fra.kind == 2 and not fra.isr and not std_struct_is_word_granular(cx.decls, cx.src, s3cp.ts, s3cp.tl, a) {
      if std_copy_kind(cx.decls, cx.src, s3cp.ts, s3cp.tl, a) != 0 { s3cok = true }
    }
    if s3cok { emit_standard_copy(s3cp.ts, s3cp.tl, s3cp.root, s3cp.bo, dstr, sb, cx, a) }
    if (not s3cok) and fra.isr {
      ## a BY-REFERENCE struct base (`f(g : G) { c := g.inner }`): the slot holds a POINTER to the
      ## caller's word 0 and the pointee's words ASCEND (`+k*8`), so the field's word k is at
      ## `(fwo + k)*8(%rax)`. The frame formula below treated the pointer slot as the struct itself
      ## and computed an offset off the end of the frame — the compiler's own checked arithmetic
      ## then trapped (`ud2`, a bare SIGILL with NO diagnostic) instead of emitting anything.
      push_str(sb, "  movq -")
      push_int(sb, i64((fra.boff + 1) * 8))
      push_str(sb, "(%rbp), %rax\n")
      for k in 0..nfr {
        push_str(sb, "  movq ")
        push_int(sb, (fra.fwo + i64(k)) * 8)
        push_str(sb, "(%rax), %rcx\n  movq %rcx, -")
        push_int(sb, i64((dstr - i64(k) + 1) * 8))
        push_str(sb, "(%rbp)\n")
      }
    }
    if (not s3cok) and (not fra.isr) {
    ## DEFENSIVE (I11): the copier arm above OWNS every byte-tier child whose §6.1 image is not its word
    ## image, and `field_read_agg` reports `fwo = 0` for exactly those — so if one ever reached this word
    ## loop it would copy from word 0 and produce a wrong value silently. The two predicates are the same
    ## pair `field_read_agg` used, so this cannot fire today; it is here so that a future divergence
    ## between the resolver's claim and this emit is a trap rather than a miscompile.
    if s3cp.ok and fra.kind == 2 and not std_struct_is_word_granular(cx.decls, cx.src, s3cp.ts, s3cp.tl, a) {
      panic("selfhost: a byte-precise whole-value copy reached the WORD extract — `field_read_agg` claimed it for the copier (fwo = 0) but the emit did not route it there; the two gates have diverged")
    }
    for k in 0..nfr {
      push_str(sb, "  movq -")
      push_int(sb, (i64(fra.boff) - fra.fwo - i64(k) + 1) * 8)
      push_str(sb, "(%rbp), %rcx\n  movq %rcx, -")
      push_int(sb, i64((dstr - i64(k) + 1) * 8))
      push_str(sb, "(%rbp)\n")
    }
    }
  } else if global_field_agg(v, cx.decls, cx.src, a).kind != 0 {
    ## `x := STATE.f` (f a struct/enum field of a GLOBAL struct) — copy the field from its place in `.data`
    ## into x's slots.
    gfa := global_field_agg(v, cx.decls, cx.src, a)
    mut ngf := 0
    if gfa.kind == 2 { ngf = aggregate_words(cx.decls, cx.src, gfa.s, gfa.n, a) }
    else { ngf = 1 + enum_inst_words(cx.decls, cx.src, gfa.s, gfa.n, a) }
    gfp := global_place(v, cx, a)
    emit_global_place_base(gfp, sb, cx)
    emit_place_copy_out(gfp.ts, gfp.tl, gfp.byte, gfp.bo, ngf, slot_of(cx.slots, cx.src, ns, nl2), sb, cx, a)
  } else if match_if_agg_kind(v, cx.decls, cx.src, a).kind != 0 {
    ## a `name := match/if { … => <agg/str> }` whose value is a struct/enum/tuple/str — deliver
    ## each arm/branch's value into the local's slots (aggregates + strs do not materialize on
    ## the stack in bare expr position, so the generic scalar store would truncate them). The
    ## local-binding dual of the aggregate/str value delivery via match/if in a return.
    base := slot_of(cx.slots, cx.src, ns, nl2)
    smi := match_info(v)
    if smi.is_m {
      emit_val_match_to_local(smi.scrut, smi.head, base, sb, cx, a, nl)
    } else {
      sii := if_info(v)
      emit_val_if_to_local(sii.cond, sii.then_e, sii.else_e, base, sb, cx, a, nl)
    }
  } else if direct_num_float_target(v, cx.src, ns, nl2) != 0 {
    ## TYP-13: only the direct Num + explicit f32/f64 binding shape uses the conversion seam;
    ## explicit FloatLit values and ordinary integer locals retain their existing emit_gas path.
    base := slot_of(cx.slots, cx.src, ns, nl2)
    emit_direct_num_float_assign(v, direct_num_float_target(v, cx.src, ns, nl2), base, sb, cx, a, nl)
  } else {
    ## a `name := arr[i]` of an AGGREGATE-element array is a WHOLE-ELEMENT copy into the
    ## local's reserved aggregate slots (the local was bound as that struct/enum); any
    ## other value is a scalar — lower it and pop into the name's single slot.
    ivl := index_value_layout(v, cx.slots, cx.src, cx.decls, a)
    if ivl.is_agg {
      dst := slot_of(cx.slots, cx.src, ns, nl2)
      emit_elem_copy_in(ivl.arr, ivl.idx, dst, sb, cx, nl)
    } else {
      emit_gas(v, sb, cx, a, nl)
      tent := deref(svec_at(SlotEntry, cx.slots, entry_of(cx.slots, cx.src, ns, nl2)))
      if tent.ek == 8 {
        ## OUT-SCALAR param target `r = v`: load the slot's POINTER and store the value
        ## THROUGH it — the write is visible to the caller (the dual of the ek-8 Var read).
        push_str(sb, "  popq %rbx\n  movq -")
        push_int(sb, (tent.off + 1) * 8)
        push_str(sb, "(%rbp), %rax\n  movq %rbx, (%rax)\n")
      } else {
        push_str(sb, "  popq %rax\n  movq %rax, -")
        push_int(sb, (tent.off + 1) * 8)
        push_str(sb, "(%rbp)\n")
      }
    }
  }
}

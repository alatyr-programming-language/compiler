## selfhost::lower::ctfold — COMPILE-TIME FOLDING: the `comptime if` condition evaluator and its
## located reject, the `build.<flag>` profile facts (Tooling §2.7), the `target.<facet>` facet
## comparison, the capability queries (`resolves`/`compiles`), the `comptime for` header recovery and
## its range bounds, and the `typeinfo(T)` counts. 31 functions, two types (`QRef`, `ComptimeScalar`).
##
## MOD-12: `src/lower.al` supplies module `lower`'s own items and `src/lower/` supplies its children;
## the two halves are ONE module scope (Modules §1), so `driver`'s `lower::` call sites are untouched
## and this file is a DESCENDANT of `lower`. Every UNQUALIFIED name it does not import — `streq`,
## `module_const_value`, `guard_resolve_tp`, `size_of_type_span`, and the `BUILD_FLAGS_P`/
## `BUILD_FLAGS_N` globals — binds `lower.al`'s OWN declaration through the ancestor chain (Modules §3
## for values, TYPE-ANCESTOR for types).
##
## Audit-listed as "entangled by `VERIFY_CHK`"; that entanglement went away when `d18876c` moved the
## verification mode into `LCtx`, and `comptime_cond_eval` now folds `verify.checked` off `cx.vchk`.
##
## The module is named `ctfold`, not `comptime`, for a hard reason: `comptime` is a KEYWORD, so the
## parse of `(lower_show_src_line, …) := comptime` fails outright with
## `parse: unexpected token 'comptime' (expected a name)`. A submodule named after a keyword can never
## be imported by bare name, which is the one spelling that keeps the boundary `@inline`-transparent.
##
## Two members deliberately did NOT come along:
##   - `set_build_flags` (and therefore `BUILD_FLAGS_P`/`BUILD_FLAGS_N`) stays in `src/lower.al`: it is
##     `pub` and `cli` calls it as `lower::set_build_flags`. The band READS the two globals from here
##     through the ancestor chain.
##   - `compfor_iter_arg` stayed in the parent then (it was `pub`, and it called `fnval`'s
##     `fnty_skip_ws`, a sibling reach). Since IR slice-1 step e4 it lives in `lower_layout` with this
##     band's `comptime_arg_end` and a 6-line whitespace skip of its own: sema reads the same header
##     to record each `comptime for` iteration (docs/ir-slice-1.md §8.4), and sema cannot import
##     `lower`. This band imports both back from `lower_layout`.
##
## NOTE the import ORDER: a BARE module alias (`strbuf := rt`) followed by a listed projection is a
## parse error in the self-host parser unless a QUALIFIED alias (`x := m::y`) separates them.
strbuf := rt
arg_p := ast::arg_p
arg_at := ast::arg_at
arm_p := ast::arm_p
fld_p := ast::fld_p
param_p := ast::param_p
param_any := ast::param_any
stmt_p := ast::stmt_p
(Arg, Decl, Expr, Param, Stmt) := ast
(push_str, push_int) := strbuf
(CSpan, LCtx, arg_expr_at, decl_at, var_name_span) := lower_ctx
(base_type_name, ct_bind_depth, ct_bound_value, enum_decl_of, struct_decl_of, typearg_at) := lower_layout
(EX_VALUE_DEPTH, RangeGuard, ct_bound_w, ct_range_arith, ct_range_guard, opt_i64_is_some, opt_i64_or, CT_UNROLL_BUDGET, ct_range_count, ct_range_w) := lower_layout
## moved to `lower_layout` so sema reads a `comptime for` header the way this lowering does (docs/ir-slice-1.md §8.4)
(comptime_arg_end, compfor_iter_arg) := lower_layout
## SIBLING child, reached by an EXPLICIT qualified path (Modules §4). It was a bare name until the
## place band moved to `src/lower/place.al`; a bare child-to-child call would bind through the
## unique-declaration leniency, which `scripts/callee_module_check.sh` cannot see.
(field_place_parts) := lower::place

## Recursion budget for a `comptime if <CONST>` chain (a module const whose value is itself a const).
## A cycle terminates at -1 (the located reject) instead of recursing forever.
mut COMPTIME_CONST_DEPTH : i64 = 0

## A scalar value that the lower may safely use while folding a `comptime if` comparison. The resolver
## deliberately admits only integer/bool literals, their scalar arithmetic/logical/comparison trees,
## and names that resolve to the same scalar forms through a local `comptime` side-table entry or an
## immutable module constant. Unsupported values (enum, float, string, aggregate, function, and config
## prelude values) remain unknown and therefore take the existing located-reject path.
ComptimeScalar := struct { known : bool, value : i64 }

## Compare the raw i64 words as unsigned values. The self-host representation keeps a u64 value in an
## i64 slot, so equal sign bits retain signed ordering and differing sign bits reverse it. This is the
## same conservative unsignedness rule used by lower's runtime comparison path; callers must prove the
## operand type first and must not use this for an unresolved runtime expression.
comptime_unsigned_lt := fn(l : i64, r : i64) -> bool {
  if (l < 0) == (r < 0) { return l < r }
  return r < 0
}
comptime_cmp := fn(op : i64, l : i64, r : i64, unsigned : bool) -> i64 {
  if unsigned {
    lt := comptime_unsigned_lt(l, r)
    gt := comptime_unsigned_lt(r, l)
    if op == 20 { if l == r { return 1 }; return 0 }
    if op == 24 { if lt { return 1 }; return 0 }
    if op == 25 { if gt { return 1 }; return 0 }
    if op == 26 { if not gt { return 1 }; return 0 }
    if op == 27 { if not lt { return 1 }; return 0 }
    if op == 28 { if l != r { return 1 }; return 0 }
  }
  sema::sema_guard_cmp(op, l, r)
}

comptime_scalar_value := fn(e : ptr(Expr), cx : ptr(LCtx)) -> ComptimeScalar {
  match deref(e) {
    Expr::Num(v, _s, _n) => { return ComptimeScalar(known = true, value = i64(v)) }
    Expr::BoolLit(v) => { return ComptimeScalar(known = true, value = i64(v)) }
    Expr::Unchecked(inner) => { return comptime_scalar_value(inner, cx) }
    Expr::Var(s, n) => {
      cv := comptime_slot_expr(cx.ctslots, cx.src, s, n, s)
      if unchecked bitcast(usize, cv) != 0 {
        if COMPTIME_CONST_DEPTH >= 8 { return ComptimeScalar(known = false, value = 0) }
        COMPTIME_CONST_DEPTH = COMPTIME_CONST_DEPTH + 1
        rv := comptime_scalar_value(cv, cx)
        COMPTIME_CONST_DEPTH = COMPTIME_CONST_DEPTH - 1
        return rv
      }
      ## An ordinary local shadows a same-named module constant. Do not let the module lookup turn a
      ## runtime-dependent condition into a false comptime fact.
      if slot_of(cx.slots, cx.src, s, n) >= 0 { return ComptimeScalar(known = false, value = 0) }
      mcv := module_const_value(cx.decls, cx.src, s, n)
      if unchecked bitcast(usize, mcv) == 0 { return ComptimeScalar(known = false, value = 0) }
      if COMPTIME_CONST_DEPTH >= 8 { return ComptimeScalar(known = false, value = 0) }
      COMPTIME_CONST_DEPTH = COMPTIME_CONST_DEPTH + 1
      rv := comptime_scalar_value(mcv, cx)
      COMPTIME_CONST_DEPTH = COMPTIME_CONST_DEPTH - 1
      return rv
    }
    Expr::Bin(op, l, r) => {
      lv := comptime_scalar_value(l, cx)
      rv := comptime_scalar_value(r, cx)
      if lv.known and rv.known {
        if op == 16 { return ComptimeScalar(known = true, value = unchecked (lv.value + rv.value)) }
        if op == 17 { return ComptimeScalar(known = true, value = unchecked (lv.value - rv.value)) }
        if op == 18 { return ComptimeScalar(known = true, value = unchecked (lv.value * rv.value)) }
        if op == 19 and rv.value != 0 { return ComptimeScalar(known = true, value = unchecked (lv.value / rv.value)) }
        if op == 29 and rv.value != 0 { return ComptimeScalar(known = true, value = unchecked (lv.value % rv.value)) }
        if op == 20 { if lv.value == rv.value { return ComptimeScalar(known = true, value = 1) }; return ComptimeScalar(known = true, value = 0) }
        if op == 24 { if lv.value < rv.value { return ComptimeScalar(known = true, value = 1) }; return ComptimeScalar(known = true, value = 0) }
        if op == 25 { if lv.value > rv.value { return ComptimeScalar(known = true, value = 1) }; return ComptimeScalar(known = true, value = 0) }
        if op == 26 { if lv.value <= rv.value { return ComptimeScalar(known = true, value = 1) }; return ComptimeScalar(known = true, value = 0) }
        if op == 27 { if lv.value >= rv.value { return ComptimeScalar(known = true, value = 1) }; return ComptimeScalar(known = true, value = 0) }
        if op == 28 { if lv.value != rv.value { return ComptimeScalar(known = true, value = 1) }; return ComptimeScalar(known = true, value = 0) }
        if op == 40 { if lv.value != 0 and rv.value != 0 { return ComptimeScalar(known = true, value = 1) }; return ComptimeScalar(known = true, value = 0) }
        if op == 41 { if lv.value != 0 or rv.value != 0 { return ComptimeScalar(known = true, value = 1) }; return ComptimeScalar(known = true, value = 0) }
        if op == 42 { if lv.value == 0 { return ComptimeScalar(known = true, value = 1) }; return ComptimeScalar(known = true, value = 0) }
      }
      ## `return`, not a tail value — #667, and this is a WORKAROUND for it. The body is a `match`
      ## STATEMENT, and the checker's missing-result test asks a match to be ALL-return or
      ## ALL-tail-value (`sema::stmts_return` / `stmts_tail_value`), never a mixture; the arms above
      ## return, so a tail value here made the whole function read as delivering no result at all.
      ## Same value, same lowering, and every arm now answers the same way. This module only became
      ## visible to the checker with #655; revisit when #667 lands.
      return ComptimeScalar(known = false, value = 0)
    }
    Expr::If | Expr::Match | Expr::Call | Expr::StructLit | Expr::Field | Expr::EnumLit
      | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try
      | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Lambda | Expr::FnRef | Expr::Bitcast
      | Expr::Loop => { return ComptimeScalar(known = false, value = 0) }
  }
}

## Is `s` a non-empty run of ASCII decimal digits (an integer flag default)?
bf_is_int := fn(s : str) -> bool {
  if s.len == 0 { return false }
  mut i : usize = 0
  while i < s.len { c := bytes(s)[i] ; if c < 48 or c > 57 { return false } ; i += 1 }
  return true
}
bf_parse_int := fn(s : str) -> i64 {
  mut v := 0
  mut i : usize = 0
  while i < s.len { v = v * 10 + i64(bytes(s)[i] - 48) ; i += 1 }
  return v
}

## Scan the profile-flag blob for `build.<name>` and classify its value in ONE code (no str-carrying
## struct return — reading a `str` field out of a returned aggregate is a lean-lower landmine, so the
## value `str` never leaves this frame): `1` = bool true · `0` = bool false · `>= 8` = an integer flag
## whose value is `code - 8` · `0 - 2` = found but not a bool/integer · `0 - 3` = not declared. Blob lines
## are `name=value\n`; each name span is compared to `name`, the value span to `true`/`false` or digits.
build_flag_scan := fn(name : str) -> i64 {
  if BUILD_FLAGS_N == 0 { return 0 - 3 }
  blob := str_at(unchecked bitcast(ptr(u8), BUILD_FLAGS_P), BUILD_FLAGS_N)
  bb := blob.ptr
  mut i : usize = 0
  while i < blob.len {
    mut e := i
    while e < blob.len and bytes(blob)[e] != 61 { e = e + 1 }        ## '=' (61)
    mut le := e
    while le < blob.len and bytes(blob)[le] != 10 { le = le + 1 }    ## end of line (10)
    if e < blob.len {
      nm := str_at(bb + i, e - i)
      if nm == name {
        ## The manifest scanner is intentionally shallow. A profile override may leave a closing
        ## aggregate delimiter adjacent to the token when it is reassembled from a list slice, so
        ## trim harmless whitespace/delimiters before classifying the value. This keeps the query
        ## surface fail-loud without mistaking `true)` for a non-bool flag.
        mut ve := le
        while ve > e + 1 and (bytes(blob)[ve - 1] == 32 or bytes(blob)[ve - 1] == 9 or bytes(blob)[ve - 1] == 10 or bytes(blob)[ve - 1] == 13 or bytes(blob)[ve - 1] == 41 or bytes(blob)[ve - 1] == 93 or bytes(blob)[ve - 1] == 125) { ve = ve - 1 }
        val := str_at(bb + e + 1, ve - (e + 1))
        if val == "true" { return 1 }
        if val == "false" { return 0 }
        if bf_is_int(val) { return bf_parse_int(val) + 8 }
        return 0 - 2
      }
    }
    i = le + 1
  }
  return 0 - 3
}

## Fold `comptime if build.<name>` to 1 (true) / 0 (false). A comptime-if condition is a bool (Comptime
## §8.2), so only bool flags are foldable here. `build.debug` defaults TRUE (the `debug` default profile)
## when the blob does not carry it (a bare compile with no manifest). An undeclared flag, or a value that
## is not a bool, FAILS LOUD (never a silent false).
build_flag_bool := fn(name : str) -> i64 {
  c := build_flag_scan(name)
  if c == 1 { return 1 }
  if c == 0 { return 0 }
  if c == 0 - 3 {
    if name == "debug" { return 1 }
    panic("selfhost: comptime if build.<name> — flag not declared in the manifest profile_flags")
    return 0
  }
  panic("selfhost: comptime if build.<name> — the flag is not a bool")
  return 0
}

## Is the profile value `val` the RHS spelled `head` (a string literal, tail empty) or `head.tail` (an
## enum variant `E.V`)? Compared in pieces, so no RHS text has to be assembled into a buffer.
rhs_text_is := fn(val : str, head : str, tail : str) -> bool {
  if tail.len == 0 { return val == head }
  if val.len != head.len + 1 + tail.len { return false }
  str_at(val.ptr, head.len) == head and str_at(val.ptr + head.len, 1) == "." and str_at(val.ptr + head.len + 1, tail.len) == tail
}
build_flag_str_eq := fn(name : str, head : str, tail : str) -> i64 {
  if BUILD_FLAGS_N == 0 {
    if name == "profile" { if rhs_text_is("debug", head, tail) { return 1 } return 0 }
    panic("selfhost: build.<name> comparison — flag not declared in the manifest profile_flags")
  }
  c := build_flag_scan(name)
  if c >= 8 or c == 0 or c == 1 {
    panic("selfhost: build.<name> comparison — the flag is not a str or enum")
    return 0
  }
  blob := str_at(unchecked bitcast(ptr(u8), BUILD_FLAGS_P), BUILD_FLAGS_N)
  bb := blob.ptr
  mut i : usize = 0
  while i < blob.len {
    mut e := i
    while e < blob.len and bytes(blob)[e] != 61 { e = e + 1 }
    mut le := e
    while le < blob.len and bytes(blob)[le] != 10 { le = le + 1 }
    if e < blob.len {
      nm := str_at(bb + i, e - i)
      if nm == name {
        mut ve := le
        while ve > e + 1 and (bytes(blob)[ve - 1] == 32 or bytes(blob)[ve - 1] == 9 or bytes(blob)[ve - 1] == 10 or bytes(blob)[ve - 1] == 13 or bytes(blob)[ve - 1] == 41 or bytes(blob)[ve - 1] == 93 or bytes(blob)[ve - 1] == 125) { ve = ve - 1 }
        val := str_at(bb + e + 1, ve - (e + 1))
        if rhs_text_is(val, head, tail) { return 1 }
        return 0
      }
    }
    i = le + 1
  }
  if name == "profile" { if rhs_text_is("debug", head, tail) { return 1 } return 0 }
  panic("selfhost: build.<name> comparison — flag not declared in the manifest profile_flags")
  return 0
}

## Compare an integer-typed profile flag with a bare integer comptime value. The profile blob deliberately
## carries values rather than a second type table, so `build_flag_scan`'s classification is the lower's
## boundary: `>= 8` is an integer, `0`/`1` is bool, `-2` is str/enum, and `-3` is undeclared. A type
## mismatch is rejected here instead of falling through to the generic comptime-condition diagnostic.
build_flag_int_eq := fn(name : str, rhs : i64) -> i64 {
  c := build_flag_scan(name)
  if c >= 8 {
    if c - 8 == rhs { return 1 }
    return 0
  }
  if c == 0 - 3 {
    panic("selfhost: build.<name> comparison — flag not declared in the manifest profile_flags")
    return 0
  }
  panic("selfhost: build.<name> comparison — the flag is not an integer")
  return 0
}

## The RHS of a `build.<name> == …` comparison in two pieces: a string literal is its own text (tail
## empty); `E.V` — a `Field`, or an `EnumLit` when `E` names a known enum (parser.al §1840) — is the
## head `E` and the tail `V`, matching the manifest blob's `mode=Mode.slow` token (cli.al `mf_token`).
## An empty head means the RHS is no such form.
build_cmp_rhs_head := fn(e : ptr(Expr), src : ptr(u8)) -> str {
  match deref(e) {
    Expr::StrLit(rs, rn, rl, _ps, _pn) => { return str_at((src + rs), rn) }
    Expr::Field(rb, rfs, rfl) => {
      rvn := var_name_span(rb)
      return str_at((src + rvn.s), rvn.n)
    }
    Expr::EnumLit(ees, eel, evs, evl, enp, eah) => { return str_at((src + ees), eel) }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call
      | Expr::StructLit | Expr::AddrOf | Expr::Deref | Expr::ArrayLit | Expr::Index | Expr::Try
      | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef
      | Expr::Bitcast | Expr::Loop => { return "" }
  }
}
build_cmp_rhs_tail := fn(e : ptr(Expr), src : ptr(u8)) -> str {
  match deref(e) {
    Expr::Field(rb, rfs, rfl) => { return str_at((src + rfs), rfl) }
    Expr::EnumLit(ees, eel, evs, evl, enp, eah) => { return str_at((src + evs), evl) }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call
      | Expr::StructLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index
      | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda
      | Expr::FnRef | Expr::Bitcast | Expr::Loop => { return "" }
  }
}

## The `build.<name>` LHS of a comptime `build.<name> == …` comparison (Tooling §2.6/§2.7): the flag-NAME
## span when `l` is a `Field` whose base `Var` is `build`, else `n == 0`. A SEPARATE fn so the caller
## (`comptime_cond_eval`'s `Bin` arm) needs no nested `match deref(l)` inside a `match` arm — a self-host
## lower idiom limit (mirrors `build_cmp_rhs_head` / `arch_rhs_name`, and the `decl_guard_fold` note).
build_lhs_flag_name := fn(l : ptr(Expr), src : ptr(u8)) -> CSpan {
  match deref(l) {
    Expr::Field(lb, lfs, lfl) => {
      lvn := var_name_span(lb)
      if lvn.n != 0 and str_at((src + lvn.s), lvn.n) == "build" { return CSpan(s = lfs, n = lfl) }
      return CSpan(s = 0, n = 0)
    }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call
      | Expr::StructLit | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit
      | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked
      | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => { return CSpan(s = 0, n = 0) }
  }
}

## `docs/ir.md` slice 0b — the CLOSED profile-flag predicates of a `comptime if`, folded with no lowering
## context, so every backend folds them with this one function: `build.<flag>` (a bool flag), and
## `build.<flag> == / != "str" | E.V | N`. Answers 1 / 0, or -1 when `cond` is none of these forms; an
## undeclared or mistyped flag fails loud inside the `build_flag_*` readers, on every backend alike.
## `comptime_cond_eval` (x86) and the twins' `*_comp_cond_fold` ask this first. Before it the twins did
## not know `build.*` at all and left the `comptime if` unfolded (a located trap) where x86 folded it or
## refused the build (§2.2's "comptime and generics" family).
pub closed_cond_fold := fn(cond : ptr(Expr), src : ptr(u8)) -> i64 {
  match deref(cond) {
    Expr::Field(b, fs, fl) => {
      vn := var_name_span(b)
      if vn.n != 0 and str_at((src + vn.s), vn.n) == "build" { return build_flag_bool(str_at((src + fs), fl)) }
      return -1
    }
    Expr::Bin(op, l, r) => { return closed_cmp_fold(op, l, r, src) }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::If | Expr::Match | Expr::Call | Expr::StructLit
      | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try
      | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef
      | Expr::Bitcast | Expr::Loop => { return -1 }
  }
}
## The `build.<flag> == / != rhs` half of `closed_cond_fold` (its own fn: no nested `match` in an arm).
closed_cmp_fold := fn(op : u8, l : ptr(Expr), r : ptr(Expr), src : ptr(u8)) -> i64 {
  if i64(op) != 20 and i64(op) != 28 { return -1 }
  bfn := build_lhs_flag_name(l, src)
  if bfn.n == 0 { return -1 }
  mut eqv : i64 = 0 - 1
  if parser::expr_is_num(r) {
    eqv = build_flag_int_eq(str_at((src + bfn.s), bfn.n), guard_expr_num(r))
  } else {
    rhead := build_cmp_rhs_head(r, src)
    if rhead.len == 0 { return -1 }
    rtail := build_cmp_rhs_tail(r, src)
    eqv = build_flag_str_eq(str_at((src + bfn.s), bfn.n), rhead, rtail)
  }
  if i64(op) == 20 { return eqv }
  if eqv == 1 { return 0 }
  1
}

## Emit a bare `build.<name>` VALUE expression as an immediate push (Tooling §2.7): a bool flag → 0/1, an
## integer flag → its default; `build.debug` → 1 (the debug default profile). A str/enum-typed flag value
## in value position is NOT supported by the lean lower → FAILS LOUD (scoped out; the v1 value surface is
## bool + integer). An undeclared flag FAILS LOUD.
pub emit_build_flag_value := fn(name : str, in out sb : strbuf::StrBuf) {
  c := build_flag_scan(name)
  mut v := 0
  if c == 1 { v = 1 }
  else if c == 0 { v = 0 }
  else if c >= 8 { v = c - 8 }
  else if c == 0 - 3 {
    if name == "debug" { v = 1 }
    else { panic("selfhost: build.<name> value — flag not declared in the manifest profile_flags") }
  } else { panic("selfhost: build.<name> value — only bool/integer flags are supported as a value") }
  push_str(sb, "  movq $")
  push_int(sb, v)
  push_str(sb, ", %rax\n  pushq %rax\n")
}
## Conservative capability-query predicate for build-path folding. It answers whether the operand's
## names resolve in the current declaration/module environment and, for `compiles`, applies the
## bounded literal/inferred-type compatibility checks below. Runtime evaluation is never performed.
comptime_query_is_str_lit := fn(e : ptr(Expr)) -> bool {
  match deref(e) {
    Expr::StrLit(_s, _n, _l, _ps, _pn) => { true }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call
      | Expr::StructLit | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::ArrayLit
      | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked
      | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => { false }
  }
}
## The supported scalar `v.(f)` projection inside a `comptime for f in typeinfo(S).fields` body.
## The ordinary emitter already resolves this AST shape through the active `cf_*` context. The query
## mirror must use the same concrete field type, otherwise a valid projection is treated as unknown and
## every `compiles(v.(f))` answer becomes false. This helper is query-only: aggregate/str projections
## remain fail-loud in ordinary value position, while the capability query may compare their exact type
## without evaluating or emitting the operand.
comptime_query_comp_field_type := fn(e : ptr(Expr), cx : ptr(LCtx), a : rt::Arena) -> CSpan {
  match deref(e) {
    Expr::CompField(base, idx) => {
      if cx.cf_var_l == 0 { return CSpan(s = 0, n = 0) }
      vn := var_name_span(idx)
      if vn.n == 0 or not lower_ctx::streq(cx.src, vn.s, vn.n, cx.cf_var_s, cx.cf_var_l) { return CSpan(s = 0, n = 0) }
      bt := expr_type_span(base, cx)
      if bt.n == 0 { return CSpan(s = 0, n = 0) }
      ft := field_type_span(cx.decls, cx.src, bt.s, bt.n, cx.cf_fld_s, cx.cf_fld_l, deref(cx.mar))
      if ft.n == 0 { return CSpan(s = 0, n = 0) }
      ft
    }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call
      | Expr::StructLit | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit
      | Expr::ArrayLit | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::Unchecked
      | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => { CSpan(s = 0, n = 0) }
  }
}
comptime_query_arg_ok := fn(e : ptr(Expr), pm : ptr(mut Param), cx : ptr(LCtx), a : rt::Arena) -> bool {
  pb := base_type_name(cx.src, deref(pm).ts, deref(pm).tl)
  mut et := comptime_query_comp_field_type(e, cx, a)
  if et.n == 0 { et = expr_type_span(e, cx) }
  if et.n != 0 and pb.n != 0 { return norm_type_eq(cx.src, et.s, et.n, pb.s, pb.n) }
  if arg_is_num_literal(e) { return sema::sema_int_overload_param(cx.src, pb.s, pb.n) }
  if arg_is_float_literal(e) { return sema::sema_float_overload_param(cx.src, pb.s, pb.n) }
  if comptime_query_is_str_lit(e) { return str_at((cx.src + pb.s), pb.n) == "str" }
  true
}
comptime_query_call_ok := fn(cs : usize, cl : usize, na : usize, ah : Option(ptr(mut Arg)), cx : ptr(LCtx), a : rt::Arena, types : bool) -> bool {
  cnt := rt::vec_len(deref(cx.decls))
  cp := driver::d_colon_pos(cx.src, cs, cl)
  mut qns := cs
  mut qnl := cl
  mut qms := cx.mod_s
  mut qml := cx.mod_l
  if cp >= 0 {
    qns = cs + usize(cp) + 2
    qnl = cl - usize(cp) - 2
    qms = cs
    qml = usize(cp)
    ## Modules §4.1 / MOD-4: a renamed module alias (`m := std::math`) is
    ## the same namespace as its RHS path. The ordinary lower already follows
    ## this binding for `m::floor`; keep the query mirror on the same path.
    ## Only a single-segment head is an alias (multi-segment heads are already
    ## literal module paths), and the alias must belong to the caller module.
    if driver::d_colon_pos(cx.src, qms, qml) < 0 {
      mut i : usize = 0
      mut as_ := 0
      mut al := 0
      while i < cnt {
        d := deref(lower_ctx::decl_get(cx.decls, i))
        if d.kind == 0 and d.arity == 0 and d.ret_tl != 0 and d.name_len == qml
          and lower_ctx::streq(cx.src, d.name_start, d.name_len, qms, qml)
          and lower_ctx::streq(cx.src, d.mod_start, d.mod_len, cx.mod_s, cx.mod_l) {
          as_ = d.ret_ts
          al = d.ret_tl
        }
        i += 1
      }
      if al != 0 { qms = as_ ; qml = al }
    }
  }
  mut found := false
  mut i : usize = 0
  while i < cnt {
    d := deref(lower_ctx::decl_get(cx.decls, i))
    mut name_ok := lower_ctx::streq(cx.src, d.name_start, d.name_len, qns, qnl)
    mut module_ok := true
    if cp >= 0 { module_ok = mod_head_matches(cx.src, d.mod_start, d.mod_len, qms, qml) }
    if (d.kind == 1 or d.kind == 4) and d.arity == na and name_ok and module_ok {
      if not types {
        found = true
      } else if d.is_generic {
        found = true
      } else {
        mut p := d.params_head
        mut g : Option(ptr(mut Arg)) = ah
        mut ok := true
        loop {
          match p {
            Some(pq) => {
              match g {
                None => { break }
                Some(gq) => {
                  pm := param_p(pq)
                  if not comptime_query_arg_ok(deref(arg_p(gq)).e, pm, cx, a) { ok = false }
                  p = deref(pm).next
                  g = deref(arg_p(gq)).next
                }
              }
            }
            None => { break }
          }
        }
        if param_any(p) or arg_any(g) { ok = false }
        if ok { found = true }
      }
    }
    i += 1
  }
  found
}
## The build-path query mirror for the narrow QUERY constructor/binary conformance boundary. The
## canonical sema attempt rejects a known aggregate beside a scalar literal; build lowering has a
## deliberately conservative fallback because it may receive an AST copy after the sema rewrite. Keep
## this mirror limited to that exact shape so aggregate+aggregate operator overloads remain resolvable.
comptime_query_bin_aggregate_bad := fn(op : u8, l : ptr(Expr), r : ptr(Expr), cx : ptr(LCtx), a : rt::Arena, types : bool) -> bool {
  if not types { return false }
  if op == 20 or op == 24 or op == 25 or op == 26 or op == 27 or op == 28 { return false }
  if op == 40 or op == 41 or op == 42 { return false }
  lt := expr_type_span(l, cx)
  rt := expr_type_span(r, cx)
  mut la := false
  mut ra := false
  if lt.n != 0 { la = struct_decl_of(cx.decls, cx.src, lt.s, lt.n) >= 0 or enum_decl_of(cx.decls, cx.src, lt.s, lt.n) >= 0 }
  if rt.n != 0 { ra = struct_decl_of(cx.decls, cx.src, rt.s, rt.n) >= 0 or enum_decl_of(cx.decls, cx.src, rt.s, rt.n) >= 0 }
  if la and expr_is_numlit(r) and operator_decl_idx(cx.decls, cx.src, i64(op), lt.s, lt.n, a) >= 0 { la = false }
  if ra and expr_is_numlit(l) and operator_decl_idx(cx.decls, cx.src, i64(op), rt.s, rt.n, a) >= 0 { ra = false }
  (la and expr_is_numlit(r)) or (ra and expr_is_numlit(l))
}
pub comptime_query_expr_ok := fn(e : ptr(Expr), cx : ptr(LCtx), a : rt::Arena, types : bool) -> bool {
  match deref(e) {
    Expr::Num(v, s, n) => { true }
    Expr::BoolLit(v) => { true }
    Expr::FloatLit(s, n) => { true }
    Expr::StrLit(s, n, l, _ps, _pn) => { true }
    Expr::Var(s, n) => {
      ei := entry_of(cx.slots, cx.src, s, n)
      ent := deref(svec_at(SlotEntry, cx.slots, ei))
      if lower_ctx::streq(cx.src, ent.ns, ent.nl, s, n) { return true }
      if unchecked bitcast(usize, module_const_value(cx.decls, cx.src, s, n)) != 0 { return true }
      is_module_mut_global(cx.decls, cx.src, s, n)
    }
    Expr::Bin(op, l, r) => {
      if comptime_query_bin_aggregate_bad(op, l, r, cx, a, types) { return false }
      comptime_query_expr_ok(l, cx, a, types) and comptime_query_expr_ok(r, cx, a, types)
    }
    Expr::Call(cs, cl, na, ah) => {
      if not comptime_query_call_ok(cs, cl, na, ah, cx, a, types) { return false }
      mut g : Option(ptr(mut Arg)) = ah
      mut ok := true
      loop {
        match g {
          Some(gq) => {
            if not comptime_query_expr_ok(deref(arg_p(gq)).e, cx, a, types) { ok = false }
            g = deref(arg_p(gq)).next
          }
          None => { break }
        }
      }
      ok
    }
    Expr::StructLit(_ss, _sl, _nf, fh) => {
      mut g : Option(ptr(mut Arg)) = fh
      mut ok := true
      loop {
        match g {
          Some(gq) => {
            if not comptime_query_expr_ok(deref(arg_p(gq)).e, cx, a, types) { ok = false }
            g = deref(arg_p(gq)).next
          }
          None => { break }
        }
      }
      ok
    }
    Expr::EnumLit(_es, _el, _vs, _vl, _np, ph) => {
      mut g : Option(ptr(mut Arg)) = ph
      mut ok := true
      loop {
        match g {
          Some(gq) => {
            if not comptime_query_expr_ok(deref(arg_p(gq)).e, cx, a, types) { ok = false }
            g = deref(arg_p(gq)).next
          }
          None => { break }
        }
      }
      ok
    }
    Expr::ArrayLit(_nel, eh) => {
      mut g : Option(ptr(mut Arg)) = eh
      mut ok := true
      loop {
        match g {
          Some(gq) => {
            if not comptime_query_expr_ok(deref(arg_p(gq)).e, cx, a, types) { ok = false }
            g = deref(arg_p(gq)).next
          }
          None => { break }
        }
      }
      ok
    }
    Expr::If(c, t, f) => { comptime_query_expr_ok(c, cx, a, types) and comptime_query_expr_ok(t, cx, a, types) and comptime_query_expr_ok(f, cx, a, types) }
    Expr::CompField(base, idx) => {
      if not comptime_query_expr_ok(base, cx, a, types) { false }
      else { comptime_query_comp_field_type(e, cx, a).n != 0 }
    }
    Expr::Match | Expr::Field | Expr::AddrOf | Expr::Deref | Expr::Index | Expr::Try | Expr::Slice
      | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => { false }
  }
}
## The `<Base>.<name>` pair of a qualified reference (`Arch.x86_64`, `Os.linux`, `Env.gnu`,
## `Container.elf`, and equally the LHS `target.arch`): `bs/bl` = the BASE name span, `s/n` = the
## trailing name span; `n == 0` when `e` is not a `Field` over a bare `Var`. The generalisation of
## `arch_rhs_name` to all four TARGET facets (Tooling §2.7: `target.arch` / `target.os` /
## `target.env` / `target.container`).
QRef := struct { bs : usize, bl : usize, s : usize, n : usize }
qual_ref_name := fn(e : ptr(Expr), src : ptr(u8)) -> QRef {
  match deref(e) {
    Expr::Field(b, fs, fl) => {
      vn := var_name_span(b)
      if vn.n != 0 { return QRef(bs = vn.s, bl = vn.n, s = fs, n = fl) }
      QRef(bs = 0, bl = 0, s = 0, n = 0)
    }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call
      | Expr::StructLit | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit
      | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked
      | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => { QRef(bs = 0, bl = 0, s = 0, n = 0) }
  }
}

## The selected package artifact kind, forwarded by the CLI through driver. 0 = executable (the
## manifest/default kind), 1 = object, 2 = static_lib, 3 = source, 4 = shared_lib. The latter two
## are only observable on the check path today; build rejects unsupported artifact kinds before
## lowering. Keep this as a scalar fact at the child boundary so `src/lower.al` remains untouched.
mut TARGET_KIND : usize = 0
pub set_target_kind := fn(kind : usize) -> i64 {
  TARGET_KIND = kind
  return 0
}

## Selected Target.code_size: 0 = b16, 1 = b32, 2 = b64 (x86_64 default).
mut TARGET_CODE_SIZE : usize = 2
pub set_target_code_size := fn(code_size : usize) -> i64 {
  TARGET_CODE_SIZE = code_size
  return 0
}

## Selected Machine projections (Tooling §2.7). Defaults describe the compiler's existing host-shaped
## target; the CLI replaces them with the fully resolved variant before any source reaches lowering.
## Codes match the manifest scanner: Arch x86_64/i386/aarch64/aarch32/riscv32/riscv64 = 0..5,
## Os linux/android/windows/macos/freebsd/none = 0..5, Env gnu/musl/eabi/eabihf/bionic/none = 0..5,
## Container elf/pe/macho/com = 0..3, Startup raw/libc = 0..1, Subsystem console/windows/native = 0..2.
mut TARGET_ARCH : usize = 0
mut TARGET_OS : usize = 0
mut TARGET_ENV : usize = 0
mut TARGET_CONTAINER : usize = 0
mut TARGET_STARTUP : usize = 0
mut TARGET_SUBSYSTEM : usize = 0
pub set_target_model := fn(arch : usize, os : usize, env : usize, container : usize, startup : usize, subsystem : usize) -> i64 {
  TARGET_ARCH = arch
  TARGET_OS = os
  TARGET_ENV = env
  TARGET_CONTAINER = container
  TARGET_STARTUP = startup
  TARGET_SUBSYSTEM = subsystem
  return 0
}

target_model_rhs_code := fn(base : str, value : str) -> usize {
  if base == "Arch" {
    if value == "x86_64" { return 0 }
    if value == "i386" { return 1 }
    if value == "aarch64" { return 2 }
    if value == "aarch32" { return 3 }
    if value == "riscv32" { return 4 }
    if value == "riscv64" { return 5 }
  }
  if base == "Os" {
    if value == "linux" { return 0 }
    if value == "android" { return 1 }
    if value == "windows" { return 2 }
    if value == "macos" { return 3 }
    if value == "freebsd" { return 4 }
    if value == "none" { return 5 }
  }
  if base == "Env" {
    if value == "gnu" { return 0 }
    if value == "musl" { return 1 }
    if value == "eabi" { return 2 }
    if value == "eabihf" { return 3 }
    if value == "bionic" { return 4 }
    if value == "none" { return 5 }
  }
  if base == "Container" {
    if value == "elf" { return 0 }
    if value == "pe" { return 1 }
    if value == "macho" { return 2 }
    if value == "com" { return 3 }
  }
  if base == "Startup" {
    if value == "raw" { return 0 }
    if value == "libc" { return 1 }
  }
  if base == "Subsystem" {
    if value == "console" { return 0 }
    if value == "windows" { return 1 }
    if value == "native" { return 2 }
  }
  99
}

## The published `target.arch` as the `Arch` variant name, the inverse of the `Arch` rows above (#1578).
## A twin emitter folds its `when` guards with this instead of a private constant, so the emitted
## machine and every `target.*` reader answer from the one published model (Tooling §2.7). A code
## outside the six v1 arches names no `Arch` variant, so it answers `<none>`, which equals no name.
pub target_arch_name := fn() -> str {
  if TARGET_ARCH == 0 { return "x86_64" }
  if TARGET_ARCH == 1 { return "i386" }
  if TARGET_ARCH == 2 { return "aarch64" }
  if TARGET_ARCH == 3 { return "aarch32" }
  if TARGET_ARCH == 4 { return "riscv32" }
  if TARGET_ARCH == 5 { return "riscv64" }
  "<none>"
}

## The published `target.os` as the `Os` variant name, the same inverse for the `Os` rows (#2212).
pub target_os_name := fn() -> str {
  if TARGET_OS == 0 { return "linux" }
  if TARGET_OS == 1 { return "android" }
  if TARGET_OS == 2 { return "windows" }
  if TARGET_OS == 3 { return "macos" }
  if TARGET_OS == 4 { return "freebsd" }
  if TARGET_OS == 5 { return "none" }
  "<none>"
}

target_model_current_code := fn(facet : str) -> usize {
  if facet == "arch" { return TARGET_ARCH }
  if facet == "os" { return TARGET_OS }
  if facet == "env" { return TARGET_ENV }
  if facet == "container" { return TARGET_CONTAINER }
  if facet == "startup" { return TARGET_STARTUP }
  if facet == "subsystem" { return TARGET_SUBSYSTEM }
  99
}

## Fold the EQUALITY of a TARGET-facet comparison `target.<facet> <op> <Enum>.<variant>` against THIS
## build's machine model (Comptime §9.2, Tooling §2.7). The lean target is the one `package.al`
## declares — x86_64 / linux / gnu / elf — so: 1 = the RHS variant IS this build's value for that
## facet, 0 = it names a different one, -1 = the operand pair is not a target-facet comparison at all
## (the caller defers). The RESULT IS THE `==` ANSWER; the caller applies the operator, which is what
## the previous RHS-only arch fold failed to do. The `arch` facet reproduces `arch_rhs_name`'s fold
## exactly for `==` (every `src/`+`lib/` site spells `target.arch == Arch.<name>`), so the self-build's
## emission is unchanged.
pub target_facet_eq := fn(l : ptr(Expr), r : ptr(Expr), src : ptr(u8)) -> i64 {
  lq := qual_ref_name(l, src)
  if lq.n == 0 { return -1 }
  if str_at((src + lq.bs), lq.bl) != "target" { return -1 }
  rq := qual_ref_name(r, src)
  if rq.n == 0 { return -1 }
  facet := str_at((src + lq.s), lq.n)
  base := str_at((src + rq.bs), rq.bl)
  vnm := str_at((src + rq.s), rq.n)
  rhs := target_model_rhs_code(base, vnm)
  current := target_model_current_code(facet)
  if rhs < 99 and current < 99 {
    if rhs == current { return 1 }
    return 0
  }
  if facet == "kind" and base == "Kind" {
    if vnm == "executable" { if TARGET_KIND == 0 { return 1 } return 0 }
    if vnm == "object" { if TARGET_KIND == 1 { return 1 } return 0 }
    if vnm == "static_lib" { if TARGET_KIND == 2 { return 1 } return 0 }
    if vnm == "source" { if TARGET_KIND == 3 { return 1 } return 0 }
    if vnm == "shared_lib" { if TARGET_KIND == 4 { return 1 } return 0 }
    return -1
  }
  if facet == "code_size" and base == "CodeSize" {
    if vnm == "b16" { if TARGET_CODE_SIZE == 0 { return 1 } return 0 }
    if vnm == "b32" { if TARGET_CODE_SIZE == 1 { return 1 } return 0 }
    if vnm == "b64" { if TARGET_CODE_SIZE == 2 { return 1 } return 0 }
    return -1
  }
  return -1
}



## The CONCRETE type a `comptime for … in typeinfo(X).…` header ITERATES: the header's `typeinfo(X)`
## argument (recovered by source-scan) resolved through the enclosing instance's type-PARAMETER
## bindings with the SAME `guard_resolve_tp` the `when` path uses — `X` names one of the 1st/2nd/3rd
## type-params → that param's concrete instance type; a concrete type name → itself. Falls back to the
## instance type `cx.it` when the header cannot be scanned, so every header `src/`+`lib/` spells
## (`typeinfo(T)`, T = the 1st type-param) resolves to exactly the `cx.it` the previous `cx.it`-only
## emit used → byte-identical, fixpoint-neutral.
pub compfor_target_type := fn(cx : ptr(LCtx), vs : usize, vl : usize) -> CSpan {
  cftp := GuardTP(gp_s = cx.gp_s, gp_l = cx.gp_l, its = cx.it_s, itl = cx.it_l,
                  gp2_s = cx.gp2_s, gp2_l = cx.gp2_l, its2 = cx.it2_s, itl2 = cx.it2_l,
                  gp3_s = cx.gp3_s, gp3_l = cx.gp3_l, its3 = cx.it3_s, itl3 = cx.it3_l)
  ia := compfor_iter_arg(cx.src, vs, vl)
  if ia.n == 0 { return CSpan(s = cx.it_s, n = cx.it_l) }
  guard_resolve_tp(ptr(cftp), cx.src, ia.s, ia.n)
}

## Write the SOURCE LINE containing byte offset `off` (with its newline) to stderr — the lean lower's
## stand-in for a LOCATED diagnostic. The lower has no diagnostic channel of its own (every other
## fail-loud here is a bare static `panic`), so the location is one `write(2, …)` straight out of the
## source text; the caller then panics with the reason.
pub lower_show_src_line := fn(src : ptr(u8), off0 : usize) {
  ## #987 — a name a later pass synthesized for a source call shows that call's line (`ast::span_origin`)
  off := ast::span_origin(off0)
  ## Issue #523 — a span a parse-time desugar SYNTHESIZED is not a position in the source buffer
  ## (`ast::span_is_synthetic`): `src + off` re-forms an AST-ARENA address, so the window scanned below
  ## would be arena bytes presented to the user as "the source line" — measured, with a temporarily
  ## staged located §3 refusal on a bare callee: 588 bytes of pointers, stray names and embedded NUL
  ## bytes — and a handle near the end of a mapping can fault on the +/-4096 scan. There is no source
  ## line, so write a MARKER instead of one: nearly every caller's message goes on to say "the source
  ## line above", so writing nothing would leave that sentence pointing at whatever happened to precede
  ## it. ONE `sys_write` either way, which is also what keeps this module at its reviewed
  ## duplicate-decision count. This is the surface a located §3 refusal on a bare callee reaches
  ## (issue #403), so the guard belongs in the helper, not at its fifteen call sites.
  mut wbase := 0
  mut wn := 0
  if ast::span_is_synthetic(off) {
    m := "<a compiler-synthesized construct: no source line>\n"
    wbase = unchecked bitcast(usize, m.ptr)
    wn = m.len
  } else {
    mut lo : usize = 0
    if off > 4096 { lo = off - 4096 }
    mut s := off
    while s > lo and str_at((src + (s - 1)), 1) != "\n" { s = s - 1 }
    hi := off + 4096
    mut e := off
    while e < hi and str_at((src + e), 1) != "\n" { e = e + 1 }
    mut n := e - s
    if e < hi { n = n + 1 }
    wbase = unchecked bitcast(usize, rt::addr(src, s))
    wn = n
  }
  w := rt::sys_write(1, 2, wbase, wn)
}

## Emit the first lower diagnostic that carries a real stage and source span. The driver publishes
## the file table before emission, so a global AST offset is converted to a FILE-relative line and
## the owning module name exactly like its semantic/config renderers. A plain in-memory compile has
## no table and therefore treats offset zero as the beginning of its one source file. This helper
## allocates only in the failing path; successful compiler output is unchanged.
pub codegen_reject := fn(src : ptr(u8), off0 : usize, mod_s : usize, mod_l : usize, message : str, file : Option(usize), a : rt::Arena) {
  off := ast::source_name_at(off0)
  base := unchecked bitcast(usize, src)
  mut fbase := 0
  mut file_s := mod_s
  mut file_l := mod_l
  mut found := false
  ## The missing-entry diagnostic supplies the real file index explicitly: several zero-length
  ## files can share the buffer's end offset. Ordinary diagnostics instead prefer a non-empty file
  ## containing the offset, and use an empty file only at its exact start when no such file exists.
  mut explicit_file := false
  if CODEGEN_FILE_N != 0 and CODEGEN_FILE_SO_P != 0 {
    sov := unchecked bitcast(ptr(rt::Vec), CODEGEN_FILE_SO_P)
    slv := unchecked bitcast(ptr(rt::Vec), CODEGEN_FILE_SL_P)
    nsv := unchecked bitcast(ptr(rt::Vec), CODEGEN_FILE_NS_P)
    nlv := unchecked bitcast(ptr(rt::Vec), CODEGEN_FILE_NL_P)
    match file {
      Some(file_k) => {
        if file_k < CODEGEN_FILE_N {
          fbase = rt::vec_get(deref(sov), file_k)
          file_s = rt::vec_get(deref(nsv), file_k)
          file_l = rt::vec_get(deref(nlv), file_k)
          found = true
          explicit_file = true
        }
      }
      None => {}
    }
    if explicit_file == false {
      mut nonempty_found := false
      mut empty_found := false
      mut empty_k : usize = 0
      mut i : usize = 0
      while i < CODEGEN_FILE_N {
        fo := rt::vec_get(deref(sov), i)
        fl := rt::vec_get(deref(slv), i)
        if fl != 0 and off >= fo and off < fo + fl {
          fbase = fo
          file_s = rt::vec_get(deref(nsv), i)
          file_l = rt::vec_get(deref(nlv), i)
          found = true
          nonempty_found = true
        } else if fl == 0 and off == fo and empty_found == false {
          empty_found = true
          empty_k = i
        }
        i += 1
      }
      ## A synthesized offset is not a real empty-file location. A non-empty containing file still
      ## wins; only the zero-length exact match is declined here.
      if nonempty_found == false and empty_found == true and ast::span_is_synthetic(off) == false {
        fbase = rt::vec_get(deref(sov), empty_k)
        file_s = rt::vec_get(deref(nsv), empty_k)
        file_l = rt::vec_get(deref(nlv), empty_k)
        found = true
      }
    }
  }
  ## If no table was published, the source is the whole input. If a table was published but the
  ## span is outside it, keep the line relative to the shared buffer and omit a guessed filename.
  mut line := 1
  mut line_base : usize = 0
  if found { line_base = fbase }
  if found == false and CODEGEN_FILE_N != 0 { line = 0 }
  ## Issue #523 — a SYNTHESIZED span is not a source position at all (`ast::span_is_synthetic`), so it has
  ## neither a line nor a meaningful byte offset to report: the walk would read past the last source
  ## byte for the whole distance, and with NO file table published the `line = 0` branch above does not
  ## even fire. Say the construct instead.
  synth := ast::span_is_synthetic(off)
  if synth and explicit_file == false { line = 0 }
  if line != 0 {
    srcv := str_at(base, off)
    mut p := line_base
    while p < off { if bytes(srcv)[p] == 10 { line = line + 1 } ; p += 1 }
  }
  mut db := rt::strbuf(a, message.len + 256)
  z0 := rt::push_str(db, "codegen: ")
  z1 := rt::push_str(db, message)
  if line != 0 {
    z2 := rt::push_str(db, " at line ")
    z3 := rt::push_int(db, i64(line))
  } else if synth {
    z2s := rt::push_str(db, " in a compiler-synthesized construct (no source position)")
  } else {
    z2b := rt::push_str(db, " at byte ")
    z3b := rt::push_int(db, i64(off))
  }
  if file_l != 0 and (found or CODEGEN_FILE_N == 0) {
    z4 := rt::push_str(db, " in ")
    z5 := rt::push_str(db, str_at(base + file_s, file_l))
  }
  z6 := rt::push_byte(db, 10)
  z7 := rt::sb_flush(db, 2)
  if z7 < 0 { panic("rt: diagnostic write failed") }
  panic("")
}

## A representative SOURCE OFFSET for a condition expression — the leftmost leaf that carries a span
## of its own (a `Var` / `Field` / `Call` / `StrLit` name). Transparent expression wrappers recurse
## to their inner condition, while 0 means that no reachable leaf carries a span. Recurses on itself
## (never a nested `match`) to stay within the self-host lower's idiom limits.
pub comptime_cond_src_off := fn(e : ptr(Expr)) -> usize {
  match deref(e) {
    Expr::Var(vs, vn) => { vs }
    Expr::Field(fb, ffs, ffl) => { ffs }
    Expr::Call(ccs, ccl, cna, cah) => { ccs }
    Expr::StrLit(sls, sln, sll, _ps, _pn) => { sls }
    Expr::Bin(bop, bl, br) => {
      mut o := comptime_cond_src_off(bl)
      if o == 0 { o = comptime_cond_src_off(br) }
      o
    }
    Expr::Match(msc, mah) => { comptime_cond_src_off(msc) }
    Expr::Unchecked(inner) => { comptime_cond_src_off(inner) }
    Expr::Num | Expr::BoolLit | Expr::If | Expr::StructLit | Expr::EnumLit | Expr::AddrOf
      | Expr::Deref | Expr::ArrayLit | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice
      | Expr::CompField | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => { 0 }
  }
}

## The SOURCE OFFSET a `comptime for` range-bound reject is located at (#684, Comptime §2.6). It is
## `comptime_cond_src_off`'s leaf, so every bound that was located keeps its location. A bound built
## only from written literals (`4 / 0`) has no such leaf; it falls back to the leftmost written integer
## token. A synthesized `Num` has a zero span and stays 0.
ct_bound_site_off := fn(e : ptr(Expr)) -> usize {
  off := comptime_cond_src_off(e)
  if off != 0 { return off }
  ct_bound_lit_off(e)
}
## The leftmost written integer literal's offset in a range bound, through `Bin` and `unchecked`.
ct_bound_lit_off := fn(e : ptr(Expr)) -> usize {
  match deref(e) {
    Expr::Num(v, ns, nn) => { ns }
    Expr::Bin(bop, bl, br) => {
      mut o := ct_bound_lit_off(bl)
      if o == 0 { o = ct_bound_lit_off(br) }
      o
    }
    Expr::Unchecked(inner) => { ct_bound_lit_off(inner) }
    Expr::Var | Expr::Field | Expr::Call | Expr::StrLit | Expr::Match | Expr::BoolLit | Expr::If
      | Expr::StructLit | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::ArrayLit | Expr::Index
      | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Lambda | Expr::FnRef
      | Expr::Bitcast | Expr::Loop => { 0 }
  }
}

## Fail LOUD on a `comptime if` condition the lower cannot fold. Comptime §9.1/§9.2: the controlling
## expression MUST be comptime-known and emission applies to the SELECTED branch — so "cannot fold"
## has no selected branch and MUST be a REJECT. Emitting NEITHER arm (the previous behaviour) silently
## DELETES both arms' effects, which is a silent miscompile: `comptime if target.os == Os.linux
## { x = 30 } else { x = 70 }` left `x` at its prior value with no diagnostic at all. The condition's
## source span is rendered by the shared `codegen_reject` helper instead of echoing its whole line.
pub comptime_reject_cond := fn(cond : ptr(Expr), cx : ptr(LCtx), a : rt::Arena) {
  off := comptime_cond_src_off(cond)
  codegen_reject(cx.src, off, cx.mod_s, cx.mod_l, "`comptime if` — cannot fold this comptime condition. The lower folds target machine projections, verify.checked, build.<flag>, a module const, an integer comparison, size(T), typeinfo(T).fields/variants.len, a type equality, a `match typeinfo(T)` kind test, resolves(…)/compiles(…), and and/or/not over those. Rejected rather than silently emitting NEITHER branch.", Option(usize).None, a)
}
## Fold a `comptime if` condition at compile time: 1 = true (emit the then-branch), 0 = false (emit
## the else-branch), -1 = cannot fold — which the CALLER turns into a LOCATED REJECT
## (`comptime_reject_cond`), never a silent "emit neither branch".
##
## The lean target is x86_64 / linux / gnu / elf, and the selected package artifact kind is forwarded
## as `TARGET_KIND`, so `target.<facet> == <Enum>.<variant>` folds against
## that model (and `!=` is its NEGATION — see `target_facet_eq`), and `verify.checked` folds to the
## current mode (`cx.vchk`: 1 checked / 0 inside `unchecked`). Everything structural — `size(X)`,
## `typeinfo(X).fields.len`, `match typeinfo(X) { <Kind>(_) => … }` — DELEGATES to the `when`-guard fold
## helpers (`guard_size_operand` / `guard_field_count` / `guard_typeinfo_kind` over a `GuardTP` built
## from this context's type-param bindings) rather than carrying a second, weaker evaluator: `comptime
## if` and `when` now fold the same predicates the same way, and both honour the `typeinfo(X)` ARGUMENT
## instead of assuming the instance type.
pub comptime_cond_eval := fn(cond : ptr(Expr), cx : ptr(LCtx), a : rt::Arena) -> i64 {
  src := cx.src
  ## This context's type-parameter bindings as the `when`-guard fold's own `GuardTP` bundle, built as
  ## THIS function's OWN top-level local — a `GuardTP` address-taken deep inside a match arm has no
  ## reliable frame home in the lean lower (see `guard_pred_call_fold`).
  cetp := GuardTP(gp_s = cx.gp_s, gp_l = cx.gp_l, its = cx.it_s, itl = cx.it_l,
                  gp2_s = cx.gp2_s, gp2_l = cx.gp2_l, its2 = cx.it2_s, itl2 = cx.it2_l,
                  gp3_s = cx.gp3_s, gp3_l = cx.gp3_l, its3 = cx.it3_s, itl3 = cx.it3_l)
  tp := ptr(cetp)
  match deref(cond) {
    Expr::BoolLit(v) => { if v != 0 { return 1 } return 0 }
    Expr::Unchecked(inner) => { return comptime_cond_eval(inner, cx, a) }
    Expr::Call(cs, cl, na, ah) => {
      nm := str_at((src + cs), cl)
      if (nm == "resolves" or nm == "compiles") and na == 1 {
        qa := arg_expr_at(ah, 0, a)
        if unchecked bitcast(usize, qa) == 0 { return 0 }
        if comptime_query_expr_ok(qa, cx, a, nm == "compiles") { return 1 }
        return 0
      }
      ## `resolves(f, arg, …)` — the SPEC's own arity-≥2 capability query (Comptime §6.1/§10:
      ## `resolves-query ::= "resolves" "(" fn-expr "," arg-list ")"`): does a call to `f` with THESE
      ## arguments resolve? Split the leading fn-expr off as the CALLEE and ask the same resolution
      ## the `compiles(expr)` query performs on a call. Previously ONLY the arity-1 spelling folded, so
      ## the spec form fell to -1 → NEITHER branch emitted (a deterministic-garbage return value).
      if nm == "resolves" and na >= 2 {
        f0 := arg_expr_at(ah, 0, a)
        fsp := var_name_span(f0)
        if fsp.n == 0 { return -1 }
        rtail := deref(arg_at(ah, "argument list ended early")).next
        if comptime_query_call_ok(fsp.s, fsp.n, na - 1, rtail, cx, a, true) { return 1 }
        return 0
      }
      return -1
    }
    Expr::Var(cvs, cvl) => {
      ## A local `comptime` binding has no frame slot; fold its recorded scalar expression exactly like
      ## a module constant, with the same recursion bound.
      cvlocal := comptime_slot_expr(cx.ctslots, cx.src, cvs, cvl, cvs)
      if unchecked bitcast(usize, cvlocal) != 0 {
        if COMPTIME_CONST_DEPTH >= 8 { return -1 }
        COMPTIME_CONST_DEPTH = COMPTIME_CONST_DEPTH + 1
        lcr := comptime_cond_eval(cvlocal, cx, a)
        COMPTIME_CONST_DEPTH = COMPTIME_CONST_DEPTH - 1
        return lcr
      }
      ## `comptime if <CONST>` — a module-level comptime constant used AS the whole condition
      ## (Comptime §9.1: any comptime-KNOWN controlling expression). Re-enter the evaluator on the
      ## constant's own value (`K := true`, `K := 1 < 2`, `K := target.os == Os.linux`), bounded by a
      ## depth counter so a const-refers-to-const cycle terminates at -1 (the located reject) instead
      ## of recursing forever. A bare RUNTIME local is not a module const → -1 → rejected, which is
      ## right: it is not comptime-known.
      cvv := module_const_value(cx.decls, src, cvs, cvl)
      if unchecked bitcast(usize, cvv) == 0 { return -1 }
      if COMPTIME_CONST_DEPTH >= 8 { return -1 }
      COMPTIME_CONST_DEPTH = COMPTIME_CONST_DEPTH + 1
      cr := comptime_cond_eval(cvv, cx, a)
      COMPTIME_CONST_DEPTH = COMPTIME_CONST_DEPTH - 1
      return cr
    }
    Expr::Bin(op, l, r) => {
      ## `build.<name> == "str" | E.V | N` (Tooling §2.6/§2.7) — the closed profile-flag compare, shared
      ## with the twins (`closed_cond_fold`). Placed FIRST so it wins over the arch/type-name arms.
      bcf := closed_cmp_fold(op, l, r, src)
      if bcf >= 0 { return bcf }
      ## TARGET gating `target.<facet> == / != <Enum>.<variant>` (Comptime §9.2, Tooling §2.7) — the
      ## four machine facets plus selected artifact `kind` are folded against the current build, with the
      ## OPERATOR honoured. The previous fold read only the RHS `Arch.<name>` and returned the `==`
      ## answer for BOTH operators, so `comptime if target.arch != Arch.x86_64` emitted the WRONG
      ## branch — and disagreed with `sema::guard_fold`, `a64_comp_cond_fold`, `rv_comp_cond_fold` and
      ## `wat_comp_cond_fold`, every one of which already branches on `op == 20` / `op == 28`.
      if i64(op) == 20 or i64(op) == 28 {
        tfv := target_facet_eq(l, r, src)
        if tfv >= 0 {
          if i64(op) == 20 { return tfv }
          if tfv == 1 { return 0 }
          return 1
        }
      }
      ## `not <cond>` — the parser stores it as `Bin(42, operand, operand)`; negate the fold
      ## (1↔0, an unfoldable -1 stays -1).
      if i64(op) == 42 {
        lv := comptime_cond_eval(l, cx, a)
        if lv == 1 { return 0 }
        if lv == 0 { return 1 }
        return -1
      }
      ## boolean `and`(40)/`or`(41) composition (Comptime §4.2): recurse into both operands and
      ## combine. A decided operand short-circuits (`false and _` = 0, `true or _` = 1) even when the
      ## other is unfoldable; otherwise -1 (defer). Every operand is itself a comptime predicate
      ## (arch / verify / type-equality / nested and/or/not), folded by this same evaluator.
      if i64(op) == 40 {
        lv := comptime_cond_eval(l, cx, a)
        if lv == 0 { return 0 }
        rv := comptime_cond_eval(r, cx, a)
        if rv == 0 { return 0 }
        if lv == 1 and rv == 1 { return 1 }
        return -1
      }
      if i64(op) == 41 {
        lv := comptime_cond_eval(l, cx, a)
        if lv == 1 { return 1 }
        rv := comptime_cond_eval(r, cx, a)
        if rv == 1 { return 1 }
        if lv == 0 and rv == 0 { return 0 }
        return -1
      }
      ## scalar/nominal TYPE-name equality `T == <type>` / `T != <type>` (Comptime §4.1), folded inside
      ## a monomorphized instance where `T` = the concrete instance type (`cx.it`). The LHS must be a
      ## bare type-PARAMETER Var (not itself a concrete type name — so `u32 == u64` does NOT mis-fold as
      ## `cx.it == u64`), and the RHS a recognized type name. Covers the single-type-param generic; a
      ## multi-param `when U == …` would compare against `cx.it` (the tracked instance type) — future work.
      if (i64(op) == 20 or i64(op) == 28) and cx.it_l != 0 {
        lvn := var_name_span(l)
        if lvn.n != 0 and (not is_type_name(l, cx.decls, src, a)) and is_type_name(r, cx.decls, src, a) {
          rvn := var_name_span(r)
          itbn := base_type_name(src, cx.it_s, cx.it_l)
          eq := lower_ctx::streq(src, itbn.s, itbn.n, rvn.s, rvn.n)
          if i64(op) == 20 { if eq { return 1 } return 0 }
          if eq { return 0 }
          return 1
        }
      }
      ## Scalar comptime bindings are closed values too. Resolve both operands only through the
      ## bounded scalar resolver above; an ordinary local, enum, float, string, aggregate, function,
      ## or configuration value stays unknown and continues to the existing reject path.
      if i64(op) == 20 or i64(op) == 24 or i64(op) == 25 or i64(op) == 26 or i64(op) == 27 or i64(op) == 28 {
        lsv := comptime_scalar_value(l, cx)
        rsv := comptime_scalar_value(r, cx)
        if lsv.known and rsv.known {
          ## e3: the domain is asked only for an ordering (`==`/`!=` compare words either way)
          ordc := i64(op) == 24 or i64(op) == 25 or i64(op) == 26 or i64(op) == 27
          return comptime_cmp(i64(op), lsv.value, rsv.value, ordc and is_unsigned_cmp(l, r, cx))
        }
      }
      ## STRUCTURAL comparisons, DELEGATED to the `when`-guard fold helpers over this context's
      ## `GuardTP` (so `comptime if` and `when` agree to the byte): `size(X) <op> N` (§8 word model)
      ## and `typeinfo(X).fields.len` / `.variants.len` / `.n` `<op> N` (appendix §4.1), each with `X`
      ## resolved through the 1st/2nd/3rd type-param bindings — or a plain LITERAL comparison
      ## `N <op> M` (Comptime §4: a closed comptime fact). All three used to fall to -1.
      if parser::expr_is_num(r) {
        lsz := guard_size_operand(l, tp, cx.decls, src, a)
        if lsz >= 0 { return sema::sema_guard_cmp(i64(op), lsz, guard_expr_num(r)) }
        lcnt := guard_field_count(l, tp, cx.decls, src, a)
        if lcnt >= 0 { return sema::sema_guard_cmp(i64(op), lcnt, guard_expr_num(r)) }
        if parser::expr_is_num(l) { return sema::sema_guard_cmp(i64(op), guard_expr_num(l), guard_expr_num(r)) }
      }
      ## TYPE-NAME equality where BOTH sides are concrete type names (`u64 == u64`, `S != T` outside a
      ## generic) — Comptime §4.1's type equality as a closed comptime fact. Disjoint from the
      ## type-PARAMETER arm above, which requires the LHS to be a NON-type-name Var.
      if i64(op) == 20 or i64(op) == 28 {
        tl2 := var_name_span(l)
        tr2 := var_name_span(r)
        if tl2.n != 0 and tr2.n != 0 and is_type_name(l, cx.decls, src, a) and is_type_name(r, cx.decls, src, a) {
          teq := lower_ctx::streq(src, tl2.s, tl2.n, tr2.s, tr2.n)
          if i64(op) == 20 { if teq { return 1 } return 0 }
          if teq { return 0 }
          return 1
        }
      }
      return -1
    }
    Expr::Field(b, fs, fl) => {
      vn := var_name_span(b)
      if vn.n != 0 and str_at((src + vn.s), vn.n) == "verify" {
        ## The lexical mode (`vchk`) AND the instance's mode (`vinst`, false only in an UNCHECKED
        ## instance a call inside `unchecked` selected — Comptime §7.5, CT-11).
        if cx.vchk and cx.vinst { return 1 }
        return 0
      }
      ## `comptime if build.<flag>` (Tooling §2.7) — the closed bool-flag fold shared with the twins.
      return closed_cond_fold(cond, src)
    }
    Expr::Match(scrut, arms_head) => {
      ## `match typeinfo(X) { <Kind>(_) => true; _ => false }` — a structural is-KIND test, folded by
      ## the SCRUTINEE'S OWN argument `X` (resolved through the type-param bindings by
      ## `guard_typeinfo_kind`), exactly as `guard_fold_inst`'s twin arm folds a `when` guard. The
      ## first arm's variant name is the tested kind (`comptime_kind_of_name`); a match → the first
      ## arm's value (`true`, so 1), else the wildcard (`false`, so 0). Powers `derive`'s type dispatch.
      ##
      ## Previously this arm ignored `typeinfo`'s ARGUMENT and keyed off `cx.it` alone, so at top level
      ## (no instance) it deferred to -1 → NEITHER branch emitted, and inside an `A` instance
      ## `typeinfo(B)` tested A. It also fired on ANY `match` whose first arm happened to be named
      ## `Struct`/`Enum`/`Array`/`Scalar`; a non-`typeinfo(<type>)` scrutinee now folds to -1.
      k := guard_typeinfo_kind(scrut, tp, cx.decls, src, a)
      if k < 0 { return -1 }
      am := deref(arm_p(ast::arm_at(arms_head, "ctfold: comptime match has no arms")))
      if am.vl != 0 {
        want := sema::sema_comptime_kind_of_name(src, am.vs, am.vl)
        if want >= 0 {
          if k == want { return 1 }
          return 0
        }
      }
      return -1
    }
    Expr::Num | Expr::If | Expr::StructLit | Expr::EnumLit | Expr::AddrOf | Expr::Deref
      | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice
      | Expr::CompField | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => { return -1 }
  }
}

## Does a statement list contain a `comptime for … in typeinfo(T).fields` (`is_variants == 0`),
## possibly nested inside `comptime if` branches? Used by the mono worklist to instantiate a
## self-recursive derive for each field type. EXHAUSTIVE over `Stmt` (every arm sets `s = nx`) so
## the walk always terminates.
pub stmts_have_compfor := fn(head : Option(ptr(mut Stmt)), a : rt::Arena) -> bool {
  mut s : Option(ptr(mut Stmt)) = head
  mut found := false
  loop {
    match s {
      Some(sq) => {
        st := deref(stmt_p(Stmt, sq))
        match st {
          Stmt::CompFor(vs, vl, iv, b, nx) => { if iv == 0 { found = true } ; s = nx }
          Stmt::CompForRange(rvs, rvl, rlo, rhi, rb, nx) => { if stmts_have_compfor(rb, a) { found = true } ; s = nx }
          Stmt::CompMatch(cmsc, cmah, nx) => { mut car : Option(ptr(mut Arm)) = cmah; loop { match car { Some(carq) => { cam := deref(arm_p(carq)); if stmts_have_compfor(cam.body_stmts, a) { found = true }; car = cam.next }; None => { break } } } ; s = nx }
          Stmt::CompIf(c, th, el, nx) => {
            if stmts_have_compfor(th, a) { found = true }
            if stmts_have_compfor(el, a) { found = true }
            s = nx
          }
          Stmt::If(c, th, el, nx) => { s = nx }
          Stmt::While(c, b, nx) => { s = nx }
          Stmt::Loop(b, nx) => { s = nx }
          Stmt::Unchecked(b, nx) => { s = nx }
          Stmt::AllocWith(ae, b, nx) => { s = nx }
          Stmt::For(f1, f2, f3, f4, fb, nx) => { s = nx }
          Stmt::Match(sc, ah, nx) => { s = nx }
          Stmt::Assign(a1, a2, a3, nx) => { s = nx }
          Stmt::Return(rv, nx) => { s = nx }
          Stmt::FieldAssign(b1, b2, b3, b4, b5, nx) => { s = nx }
          Stmt::FieldPathAssign(pb1, pb2, nx) => { s = nx }
          Stmt::DerefAssign(p1, p2, nx) => { s = nx }
          Stmt::IndexAssign(i1, i2, i3, nx) => { s = nx }
          Stmt::IndexFieldAssign(j1, j2, j3, j4, j5, nx) => { s = nx }
          Stmt::Break(_bv, _bd, nx) => { s = nx }
          Stmt::Continue(_cd, nx) => { s = nx }
          Stmt::ExprStmt(e, nx) => { s = nx }
        }
      }
      None => { break }
    }
  }
  found
}

## Does a statement list contain a `match` with a COMPTIME-VARIANT-TEMPLATE arm (`wild == 2`), possibly
## nested? Used by the mono worklist to instantiate a self-recursive enum derive per variant PAYLOAD
## type. EXHAUSTIVE over `Stmt` so the walk terminates.
pub stmts_have_variant_template := fn(head : Option(ptr(mut Stmt)), a : rt::Arena) -> bool {
  mut s : Option(ptr(mut Stmt)) = head
  mut found := false
  loop {
    match s {
      Some(sq) => {
        st := deref(stmt_p(Stmt, sq))
        match st {
          Stmt::Match(sc, ah, nx) => {
            mut arm : Option(ptr(mut Arm)) = ah
            loop {
              match arm {
                Some(armq) => {
                  am := deref(arm_p(armq))
                  if am.wild == 2 { found = true }
                  if stmts_have_variant_template(am.body_stmts, a) { found = true }
                  arm = am.next
                }
                None => { break }
              }
            }
            s = nx
          }
          Stmt::CompIf(c, th, el, nx) => {
            if stmts_have_variant_template(th, a) { found = true }
            if stmts_have_variant_template(el, a) { found = true }
            s = nx
          }
          Stmt::CompFor(cvs, cvl, civ, cb, nx) => { if stmts_have_variant_template(cb, a) { found = true } ; s = nx }
          Stmt::CompForRange(rvs, rvl, rlo, rhi, rb, nx) => { if stmts_have_variant_template(rb, a) { found = true } ; s = nx }
          Stmt::CompMatch(cmsc, cmah, nx) => { mut car : Option(ptr(mut Arm)) = cmah; loop { match car { Some(carq) => { cam := deref(arm_p(carq)); if stmts_have_variant_template(cam.body_stmts, a) { found = true }; car = cam.next }; None => { break } } } ; s = nx }
          Stmt::If(c, th, el, nx) => {
            if stmts_have_variant_template(th, a) { found = true }
            if stmts_have_variant_template(el, a) { found = true }
            s = nx
          }
          Stmt::While(c, b, nx) => { s = nx }
          Stmt::Loop(b, nx) => { s = nx }
          Stmt::Unchecked(b, nx) => { s = nx }
          Stmt::AllocWith(ae, b, nx) => { s = nx }
          Stmt::For(f1, f2, f3, f4, fb, nx) => { s = nx }
          Stmt::Assign(a1, a2, a3, nx) => { s = nx }
          Stmt::Return(rv, nx) => { s = nx }
          Stmt::FieldAssign(b1, b2, b3, b4, b5, nx) => { s = nx }
          Stmt::FieldPathAssign(pb1, pb2, nx) => { s = nx }
          Stmt::DerefAssign(p1, p2, nx) => { s = nx }
          Stmt::IndexAssign(i1, i2, i3, nx) => { s = nx }
          Stmt::IndexFieldAssign(j1, j2, j3, j4, j5, nx) => { s = nx }
          Stmt::Break(_bv, _bd, nx) => { s = nx }
          Stmt::Continue(_cd, nx) => { s = nx }
          Stmt::ExprStmt(e, nx) => { s = nx }
        }
      }
      None => { break }
    }
  }
  found
}

## Fold a `comptime for` range bound against the ACTIVE generic-operator comptime-VALUE binding
## (TYP-10 slice B): a bound expression over the operator's comptime parameter (`N/64` in
## `comptime for i in 0 .. N/64`) evaluates with `N` at its bound value (`192` → `3`). Returns
## -1 when the expression is not a literal/bound fold (the caller falls through to the ordinary
## path — a module-const / typeinfo bound is unaffected). Consulted ONLY while a binding is
## active (`ct_bind_depth() > 0`), so every pre-slice-B fold is byte-identical.
ct_bound_fold := fn(e : ptr(Expr), cx : ptr(LCtx)) -> i64 {
  mut res := -1
  match deref(e) {
    Expr::Num(v, s, n) => { res = i64(v) }
    Expr::Var(s, n) => { res = ct_bound_value(cx.src, s, n) }
    Expr::Bin(op, l, r) => {
      lv := ct_bound_fold(l, cx)
      rv := ct_bound_fold(r, cx)
      ## independent guard-then-act `if`s (a nested if…else inside an if-then is not a lowerable
      ## shape under the self-host lower); the zero-divisor is a loud compile-time error.
      mut dz := false
      if (op == 19 or op == 29) and lv >= 0 and rv == 0 { dz = true }
      if dz { panic("selfhost: division by zero in a comptime-for range bound") }
      if lv >= 0 and rv >= 0 and dz == false {
        if op == 16 { res = unchecked (lv + rv) }
        if op == 17 { res = lv - rv }
        if op == 18 { res = unchecked (lv * rv) }
        if op == 19 { res = lv / rv }
        if op == 29 { res = unchecked (lv % rv) }
      }
    }
    Expr::BoolLit | Expr::If | Expr::Match | Expr::Call | Expr::StructLit | Expr::Field
      | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index
      | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda
      | Expr::FnRef | Expr::Bitcast | Expr::Loop => {}
  }
  res
}

## Resolve the concrete type named by a `typeinfo(X)` range-bound expression. The expression AST keeps
## the call as the Field base, so this uses the same GuardTP substitution as the other typeinfo folds.
## A concrete `X` is returned unchanged; a generic parameter is replaced by its active instance type.
comptime_range_typeinfo_arg := fn(base : ptr(Expr), cx : ptr(LCtx), a : rt::Arena) -> CSpan {
  tp := GuardTP(gp_s = cx.gp_s, gp_l = cx.gp_l, its = cx.it_s, itl = cx.it_l,
               gp2_s = cx.gp2_s, gp2_l = cx.gp2_l, its2 = cx.it2_s, itl2 = cx.it2_l,
               gp3_s = cx.gp3_s, gp3_l = cx.gp3_l, its3 = cx.it3_s, itl3 = cx.it3_l)
  ## `.fields.len` / `.variants.len` leaves one Field wrapper around the call in `base`; `.n` passes
  ## the call directly. Peel exactly that one wrapper, matching `guard_field_count`'s AST shape.
  mut scrut := base
  inner := sema::expr_field_base(base)
  if unchecked bitcast(usize, inner) != 0 { scrut = inner }
  guard_typeinfo_arg_type(scrut, ptr(tp), cx.src, a)
}

## The typeinfo member count used by a `comptime for` RANGE bound. This is deliberately shared by
## arrays, tuples, structs, and enums so the selected type's count cannot drift from the CompFor path.
## -1 means the expression names a type with no countable typeinfo member.
comptime_typeinfo_count := fn(ts : usize, tl : usize, cx : ptr(LCtx)) -> i64 {
  if tl == 0 { return 0 - 1 }
  if str_at((cx.src + ts), 1) == "[" { return i64(parse_arr_len(cx.src, ts, tl)) }
  bnt := base_type_name(cx.src, ts, tl)
  sd := struct_decl_of(cx.decls, cx.src, bnt.s, bnt.n)
  if sd >= 0 {
    sdd : Decl = deref(lower_ctx::decl_at(Decl, rt::vec_get(deref(cx.decls), usize(sd))))
    mut fc := 0
    mut f := sdd.fields_head
    loop { match f { Some(fq) => { fc = fc + 1 ; f = deref(fld_p(fq)).next }; None => { break } } }
    return i64(fc)
  }
  ed := enum_decl_of(cx.decls, cx.src, bnt.s, bnt.n)
  if ed >= 0 {
    edd : Decl = deref(lower_ctx::decl_at(Decl, rt::vec_get(deref(cx.decls), usize(ed))))
    mut vc := 0
    mut vf := edd.fields_head
    loop { match vf { Some(vfq) => { vc = vc + 1 ; vf = deref(fld_p(vfq)).next }; None => { break } } }
    return i64(vc)
  }
  if str_at((cx.src + ts), 1) == "(" {
    mut cc := 0
    mut going := true
    while going {
      ca := typearg_at(cx.src, ts, 0, cc)
      if ca.n == 0 { going = false } else { cc = cc + 1 }
    }
    return i64(cc)
  }
  0 - 1
}

## Evaluate a `comptime for` RANGE bound to a compile-time integer. A `typeinfo(X).n` / `.len` bound
## resolves against the TYPE NAMED BY X, not automatically against the enclosing instance `cx.it`.
## Any other bound is a literal, a module const, `unchecked e` (Grammar §3.7: the inner value), or
## const arithmetic over those. A bound that is none of these is not comptime-known, and Comptime
## §9.1 makes that a compile error: a LOCATED REJECT, never the silent `0` it used to be (#696).
pub comptime_range_bound := fn(e : ptr(Expr), cx : ptr(LCtx)) -> i64 {
  ## slice B: inside a generic-operator expansion, a bound over the comptime parameter folds
  ## against the binding FIRST (`N/64` → `3`); a non-foldable bound takes the ordinary path.
  if ct_bind_depth() > 0 {
    bfv := ct_bound_fold(e, cx)
    if bfv >= 0 { return bfv }
  }
  match comptime_range_bound_at(e, cx, 0, true) {
    Some(v) => { v }
    None => {
      codegen_reject(cx.src, ct_bound_site_off(e), cx.mod_s, cx.mod_l, "`comptime for` — this range bound is not comptime-known. A bound is an integer literal, a module const, `unchecked e`, typeinfo(T).n/.len, a comptime parameter, or + - * / % over those (Comptime §9.1). Rejected rather than unrolling over a bound of 0.", Option(usize).None, deref(cx.mar))
      0
    }
  }
}
## The iteration count of the numeric `comptime for` range `lo .. hi`, whose bounds folded to `lo_v`
## and `hi_v`: ordered in the range's own type (`ct_range_count`, #1499), and a range over the unroll
## budget is a LOCATED "budget exhausted" reject (Comptime §2.2), placed at the upper bound — never an
## empty or truncated unroll. The reject fails the build; its count is unread.
pub comptime_range_count := fn(lo : ptr(Expr), hi : ptr(Expr), lo_v : i64, hi_v : i64, cx : ptr(LCtx)) -> u64 {
  n := ct_range_count(lo_v, hi_v, ct_range_w(lo, hi))
  if n > CT_UNROLL_BUDGET {
    codegen_reject(cx.src, ct_bound_site_off(hi), cx.mod_s, cx.mod_l, "`comptime for` — this range unrolls more than 100000 iterations: budget exhausted. Comptime §2.2: an evaluation that exceeds the step budget is a compile-time failure, never a silent partial result.", Option(usize).None, deref(cx.mar))
  }
  n
}
## The fold behind `comptime_range_bound`: `None` is "not comptime-known". `hops` counts
## const-to-const steps, capped like `ex_value_fold`'s, so a const cycle is refused, never a hang.
## A ZERO divisor is a located reject (Comptime §2.6, #684), never a division the compiler runs.
comptime_range_bound_at := fn(e : ptr(Expr), cx : ptr(LCtx), hops : i64, chk : bool) -> Option(i64) {
  mut r : Option(i64) = Option(i64).None
  match deref(e) {
    Expr::Num(v, s, n) => { r = Option(i64).Some(i64(v)) }
    Expr::BoolLit(v) => { r = Option(i64).Some(i64(v)) }
    Expr::Unchecked(inner) => { r = comptime_range_bound_at(inner, cx, hops, false) }
    Expr::Var(vs, vn) => {
      bv := ct_bound_value(cx.src, vs, vn)
      mcv := module_const_value(cx.decls, cx.src, vs, vn)
      if bv >= 0 { r = Option(i64).Some(bv) }
      else if unchecked bitcast(usize, mcv) != 0 and hops < EX_VALUE_DEPTH { r = comptime_range_bound_at(mcv, cx, hops + 1, true) }
    }
    ## `typeinfo(X).n` / `.len` — the comptime MEMBER COUNT of X (§Comptime 5.1). The AST preserves the
    ## typeinfo call as the field base; resolve that argument through generic substitutions first.
    Expr::Field(fb, ffs, ffl) => {
      fnm := str_at((cx.src + ffs), ffl)
      if fnm == "n" or fnm == "len" {
        rt := comptime_range_typeinfo_arg(fb, cx, deref(cx.mar))
        cnt := comptime_typeinfo_count(rt.s, rt.n, cx)
        if cnt >= 0 { r = Option(i64).Some(cnt) }
      }
    }
    Expr::Bin(op, l, rr) => {
      lo := comptime_range_bound_at(l, cx, hops, chk)
      ro := comptime_range_bound_at(rr, cx, hops, chk)
      if opt_i64_is_some(lo) and opt_i64_is_some(ro) {
        lv := opt_i64_or(lo, 0)
        rv := opt_i64_or(ro, 0)
        r = ct_bound_guarded(e, rr, cx, op, lv, rv, chk)
      }
    }
    Expr::If | Expr::Match | Expr::Call | Expr::StructLit | Expr::EnumLit | Expr::AddrOf
      | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try | Expr::FloatLit
      | Expr::Slice | Expr::CompField | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => {}
  }
  r
}
## One folded `l <op> r` of a range bound, decided on its guard with an exhaustive `match`. The guard
## is `ct_range_guard`, the twins' too (Comptime §2.6): a failing one is a LOCATED diagnostic and the
## compiler never performs the operation (x86 died with SIGFPE on a zero divisor, #684; a checked
## `+ - *` wrapped and unrolled the wrapped count, #1234). The reject fails the build; its `0` is
## unread. A flat helper, so its `match` never nests inside the caller's `Bin` arm.
ct_bound_guarded := fn(e : ptr(Expr), rr : ptr(Expr), cx : ptr(LCtx), op : u8, lv : i64, rv : i64, chk : bool) -> Option(i64) {
  w : Option(str) = ct_bound_w(e)
  g : RangeGuard = ct_range_guard(op, lv, rv, w, chk)
  match g {
    RgPass => { ct_range_arith(op, lv, rv, w, chk) }
    RgDivZero => {
      ## Located at the divisor, the operand the guard is about; the whole bound if it has no span.
      mut dzoff := ct_bound_site_off(rr)
      if dzoff == 0 { dzoff = ct_bound_site_off(e) }
      codegen_reject(cx.src, dzoff, cx.mod_s, cx.mod_l, "`comptime for` — this range bound divides by zero. Comptime §2.6: a guard that fails during comptime evaluation is a compile-time diagnostic, under `unchecked` too.", Option(usize).None, deref(cx.mar))
      Option(i64).Some(0)
    }
    RgOverflow => {
      codegen_reject(cx.src, ct_bound_site_off(e), cx.mod_s, cx.mod_l, "`comptime for` — this range bound overflows its type. Comptime §2.6: a checked operation that fails during comptime evaluation is a compile-time diagnostic, never a wrapped bound; write `unchecked (…)` for the wrap.", Option(usize).None, deref(cx.mar))
      Option(i64).Some(0)
    }
    RgDivOverflow => {
      ## Located at the divisor, as the zero-divisor reject is: `-1` is the operand the guard is about.
      mut doff := ct_bound_site_off(rr)
      if doff == 0 { doff = ct_bound_site_off(e) }
      codegen_reject(cx.src, doff, cx.mod_s, cx.mod_l, "`comptime for` — this range bound divides the minimum value of its type by -1. Comptime §2.6: `MIN / -1`, and `MIN % -1` under `unchecked`, stay a diagnostic at comptime even inside `unchecked`, because the evaluator has no hardware behaviour to reproduce and I11 forbids inventing one; a checked `MIN % -1` yields 0 (§6.1) and is not refused.", Option(usize).None, deref(cx.mar))
      Option(i64).Some(0)
    }
  }
}

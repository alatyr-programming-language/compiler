## selfhost::ast — the shared AST + token types.
##
## The single source of truth for the data that flows BETWEEN passes: the lexer's
## `Token`, and the parser's `Expr` / `Arm` / `Decl` / `FieldDecl` / `Stmt`. Each
## back-end pass (`nameres` / `sema` / `comptime` / `lower`) references these as
## `ast::Expr`, `ast::Decl`, … rather than redeclaring its own copy, so a value built
## by the parser flows into the back end UNCHANGED (one type identity across the tree).
##
## Sharing works because the `selfhost/` files are sibling submodules of the anonymous
## package root: a `pub` declaration here propagates up to the root, so any sibling can
## name it by the qualified path `ast::<Name>` (Modules §3/§4; proven by the cross-module
## runtime probe — a sibling's `pub` struct constructs + links + runs).
##
## Pass-specific error/state types (`parser::ParseErr`, `sema::CheckErr`, `parser::PC`,
## `lower::SlotEntry`/`LCtx`) stay in their own module — they are not shared AST.
vec := alloc::vec

## A lexer token: its kind tag, and the source byte span `[start, start+len)` of its
## lexeme. Kinds: 0 EOF, 1 ident, 2 keyword, 3 int, 5 := , 6 -> , 8 : , 9 , , 10 ( 11 )
## 12 { 13 } 16 + 17 - 18 * 19 / 20 == 24 < 25 > 26 <= 27 >= 28 != 30 ; 38 => .
pub Token := struct { kind : u8, start : usize, len : usize }

pub LocalTypeSpan := struct { s : usize, n : usize }

## The byte extent of the source buffer the front end parsed. Every span in `Token`, `Decl` and `Stmt`
## is an offset from that buffer's base, so the source-recovery helpers below scan to the real end of
## the source instead of an arbitrary window past the name span. Zero admits NO recovery: each helper
## answers "not found" rather than reading a byte it cannot prove is inside the buffer, which is the
## fail-closed default for any direct or internal caller that has not published an extent. The driver
## publishes it once per pipeline, beside the `base` pointer it hands to the parser, `sema`, `lower`,
## `fmt` and the non-x86 back ends. Mirrors `lower::LOWER_SRC_N`; the twins no longer mirror it — they
## read THIS extent (`lower_ctx::slice_elem_span` calls `src_extent()`), which is what this field exists
## for, and each publishes it at its own entry so the guarantee holds for any caller.
mut AST_SRC_N : usize = 0

pub set_src_extent := fn(n : usize) {
  AST_SRC_N = n
  proj_index_reset(0)
}

## The published extent, for the ONE front-end scan of this family that lives outside this module:
## `parser::local_uninit_end`, which decides whether a `name : T` declaration has an initializer.
## It must agree with `local_is_uninit` below, so it reads the same number rather than its own cap.
pub src_extent := fn() -> usize { AST_SRC_N }

## Issue #523 — is byte offset `off` OUTSIDE the source text, i.e. NOT a source position at all?
## Every span the lexer records is one; a span a parse-time DESUGAR synthesizes is not.
## `parser::synth_ident_span` and `parser::synth_hof_name` write a name no source file contains
## (`alloc_into`, `isize`, `__deferblk`, `__deferblkend`, `__defer`, `__hoflam<fnpos>`) into the
## persistent AST arena and REBASE its address to a `src`-relative handle (`base_abs - src`, modularly),
## so that `(src + s)` recovers the NAME. That handle is a correct pointer rebase and a meaningless
## source offset: the arena may sit BELOW `src`, in which case `s` is a near-`usize`-max value, and even
## when it sits above, `s` points arbitrarily far past the last source byte. So `(src + s)` name
## recovery stays valid, while every consumer that treats `s` as a position INSIDE the source — a
## newline counter over `src[base .. s]`, a `show_src_line` window, an `at line N in <file>` lookup, or
## the `s * 4` span ENCODE of a `sema::CheckErr` — reads or computes outside the buffer. This is the
## total, cheap discriminator, and it needs no new AST field: a real span is below the published extent,
## a synthesized one is not.
##
## Stated as the NEGATIVE ("is it outside?") rather than the positive ("is it inside?") on purpose. Every
## caller is a diagnostic that renders a location TODAY and uses this to REFUSE one, so the answer at an
## unpublished extent (`AST_SRC_N == 0`) has to be FALSE: with no extent nothing can be proven outside,
## and answering TRUE there would silently unlocate every diagnostic in the compiler on any path that
## forgot to publish. The positive spelling would want the opposite default — fail-closed, the
## convention `lower::LOWER_SRC_N` follows for a new source RECOVERY, where declining to scan loses
## nothing — so the two directions cannot share one function. Only this direction has a consumer, so
## only this direction exists.
##
## The top-bit half is a separate helper because it is the half that is easy to get wrong. A relational
## operator on a high-bit word lowers as a SIGNED comparison today — `fmt::fmt_push_uint` records the
## same fact (`18446744073709551615 < 10` is currently true) — so a modular-underflow handle, whose top
## bit is set, compares as a small NEGATIVE number and reads as "well inside the buffer": exactly the
## value that must be rejected. So the top bit is not tested with a comparison at all. `shr` is a
## LOGICAL shift for an unsigned operand, so `shr(off, 63)` IS the bit, and `== 1` compares two values
## in {0, 1}, where the signed and unsigned readings agree. (Measured, and the reason the helper exists:
## `unchecked bitcast(i64, off) < 0` does NOT work — the bitcast does not re-sign the comparison, the
## lower reads the operand's declared `usize` and emits `setb`, the test was constant-false, and the
## trap survived the first attempt at this fix.) The in-range half is left to `>=`, where both operands
## have the top bit clear. A source buffer is never 2^63 bytes, so no real span has this bit set.
span_high_bit := fn(off : usize) -> bool { shr(off, 63) == 1 }
pub span_is_synthetic := fn(off : usize) -> bool {
  n := AST_SRC_N
  if n == 0 { return false }
  if span_high_bit(off) { return true }
  off >= n
}

## #987 — the source position a SYNTHESIZED span stands for. A pass that replaces a source name with a
## name it builds (the lowerer's `fill_inferred_targs` writes `alloc::vec::at` for the `at` of `v.at(i)`)
## records the pair here, so a located refusal at that node shows the line the author wrote instead of
## the synthesized-construct marker. Two words per entry in an `rt` word table (#801: no count past which
## an entry is lost). `span_origin` answers `off` itself for a span nobody recorded.
mut SYNTH_ORIGIN_BASE : rt::WTab = rt::WTab(0)
mut SYNTH_ORIGIN_CAP : rt::Words = rt::Words(0)
mut SYNTH_ORIGIN_N : usize = 0

pub synth_origin_mark := fn(syn : usize, orig : usize) {
  mut sb := SYNTH_ORIGIN_BASE
  mut sc := SYNTH_ORIGIN_CAP
  rt::wtab_reserve(sb, sc, rt::wtab_words(SYNTH_ORIGIN_N, 2), rt::wtab_words(SYNTH_ORIGIN_N + 1, 2))
  SYNTH_ORIGIN_BASE = sb
  SYNTH_ORIGIN_CAP = sc
  rt::wtab_set(SYNTH_ORIGIN_BASE, rt::wtab_at(SYNTH_ORIGIN_N, 2, 0), syn)
  rt::wtab_set(SYNTH_ORIGIN_BASE, rt::wtab_at(SYNTH_ORIGIN_N, 2, 1), orig)
  SYNTH_ORIGIN_N = SYNTH_ORIGIN_N + 1
}

## The type a synthesized binding is declared with, as the source spells it elsewhere: the driver's copy of a
## captured variable has the variable's own (`driver::captures`). `local_type_span` cannot read one after a
## name that is not in the source, and asks here. Three words per entry.
mut SYNTH_TYPE_BASE : rt::WTab = rt::WTab(0)
mut SYNTH_TYPE_CAP : rt::Words = rt::Words(0)
mut SYNTH_TYPE_N : usize = 0

pub synth_type_mark := fn(syn : usize, ts : usize, tl : usize) {
  mut sb := SYNTH_TYPE_BASE
  mut sc := SYNTH_TYPE_CAP
  rt::wtab_reserve(sb, sc, rt::wtab_words(SYNTH_TYPE_N, 3), rt::wtab_words(SYNTH_TYPE_N + 1, 3))
  SYNTH_TYPE_BASE = sb
  SYNTH_TYPE_CAP = sc
  rt::wtab_set(SYNTH_TYPE_BASE, rt::wtab_at(SYNTH_TYPE_N, 3, 0), syn)
  rt::wtab_set(SYNTH_TYPE_BASE, rt::wtab_at(SYNTH_TYPE_N, 3, 1), ts)
  rt::wtab_set(SYNTH_TYPE_BASE, rt::wtab_at(SYNTH_TYPE_N, 3, 2), tl)
  SYNTH_TYPE_N = SYNTH_TYPE_N + 1
}
synth_type := fn(off : usize) -> LocalTypeSpan {
  mut i : usize = 0
  while i < SYNTH_TYPE_N {
    if rt::wtab_get(SYNTH_TYPE_BASE, rt::wtab_at(i, 3, 0)) == off {
      return LocalTypeSpan(s = rt::wtab_get(SYNTH_TYPE_BASE, rt::wtab_at(i, 3, 1)), n = rt::wtab_get(SYNTH_TYPE_BASE, rt::wtab_at(i, 3, 2)))
    }
    i = i + 1
  }
  LocalTypeSpan(s = 0, n = 0)
}

## The name in the source that a synthesized one replaces where it stands: a captured variable that another
## binding of its name would clash with is renamed at its declaration and at each use (`driver::captures`). What this
## file reads around a name (`local_type_span`, `assign_is_reassign` and the rest) is then still found around the one
## it replaced. Three words per entry.
mut SYNTH_FOR_BASE : rt::WTab = rt::WTab(0)
mut SYNTH_FOR_CAP : rt::Words = rt::Words(0)
mut SYNTH_FOR_N : usize = 0

pub synth_for_mark := fn(syn : usize, s : usize, n : usize) {
  mut sb := SYNTH_FOR_BASE
  mut sc := SYNTH_FOR_CAP
  rt::wtab_reserve(sb, sc, rt::wtab_words(SYNTH_FOR_N, 3), rt::wtab_words(SYNTH_FOR_N + 1, 3))
  SYNTH_FOR_BASE = sb
  SYNTH_FOR_CAP = sc
  rt::wtab_set(SYNTH_FOR_BASE, rt::wtab_at(SYNTH_FOR_N, 3, 0), syn)
  rt::wtab_set(SYNTH_FOR_BASE, rt::wtab_at(SYNTH_FOR_N, 3, 1), s)
  rt::wtab_set(SYNTH_FOR_BASE, rt::wtab_at(SYNTH_FOR_N, 3, 2), n)
  SYNTH_FOR_N = SYNTH_FOR_N + 1
}
## The name in the source that `[s, s+n)` stands for; itself, unless it was put in the place of one.
pub synth_stands_for := fn(s : usize, n : usize) -> LocalTypeSpan {
  if SYNTH_FOR_N != 0 and span_is_synthetic(s) {
    mut i : usize = 0
    while i < SYNTH_FOR_N {
      if rt::wtab_get(SYNTH_FOR_BASE, rt::wtab_at(i, 3, 0)) == s {
        return LocalTypeSpan(s = rt::wtab_get(SYNTH_FOR_BASE, rt::wtab_at(i, 3, 1)), n = rt::wtab_get(SYNTH_FOR_BASE, rt::wtab_at(i, 3, 2)))
      }
      i = i + 1
    }
  }
  LocalTypeSpan(s = s, n = n)
}

## Where the source names what the synthesized name at `off` stands for; `off` itself for any other. Every question
## that is asked of the text around a name, and every location a diagnostic gives, is asked here first.
pub source_name_at := fn(off : usize) -> usize { synth_stands_for(off, 0).s }
## Is the name at `off` one the author wrote, under whatever name it goes now?
pub is_source_name := fn(off : usize) -> bool { not span_is_synthetic(source_name_at(off)) }
## How far a scan of the text behind the name at `off` may go: to the end of the source, and behind a synthesized one
## to where its own text ends, in a zero byte, which no scan takes for a part of a type.
pub scan_end := fn(off : usize) -> usize { if span_is_synthetic(off) { unchecked (usize(0) - 1) } else { AST_SRC_N } }

## The captures whose integers show their type by their value alone (`c := 3`, `c := (1, 2)`), by the offset of the
## name of the parameter they are passed in, and of each use sema meets. No type is written for such an integer, so it
## takes the one of what it meets, as the literal does (Types §2.3). Two words per entry; the second is 1 where no
## integer of the capture is known to be 0 or more.
mut SYNTH_FREE_BASE : rt::WTab = rt::WTab(0)
mut SYNTH_FREE_CAP : rt::Words = rt::Words(0)
mut SYNTH_FREE_N : usize = 0

## What is known of the integers of a capture.
pub Free := enum { No, NotNegative, AnySign }

pub synth_free_mark := fn(off : usize, below_zero : bool) {
  mut sb := SYNTH_FREE_BASE
  mut sc := SYNTH_FREE_CAP
  rt::wtab_reserve(sb, sc, rt::wtab_words(SYNTH_FREE_N, 2), rt::wtab_words(SYNTH_FREE_N + 1, 2))
  SYNTH_FREE_BASE = sb
  SYNTH_FREE_CAP = sc
  mut w : usize = 0
  if below_zero { w = 1 }
  rt::wtab_set(SYNTH_FREE_BASE, rt::wtab_at(SYNTH_FREE_N, 2, 0), off)
  rt::wtab_set(SYNTH_FREE_BASE, rt::wtab_at(SYNTH_FREE_N, 2, 1), w)
  SYNTH_FREE_N = SYNTH_FREE_N + 1
}
pub synth_free := fn(off : usize) -> Free {
  mut i : usize = 0
  while i < SYNTH_FREE_N {
    if rt::wtab_get(SYNTH_FREE_BASE, rt::wtab_at(i, 2, 0)) == off {
      if rt::wtab_get(SYNTH_FREE_BASE, rt::wtab_at(i, 2, 1)) == 0 { return Free.NotNegative }
      return Free.AnySign
    }
    i = i + 1
  }
  Free.No
}
## Is any capture marked?
pub has_free := fn() -> bool { SYNTH_FREE_N != 0 }
pub free_none := fn() -> Free { Free.No }
pub is_free := fn(f : Free) -> bool { match f { Free::No => { false }; Free::NotNegative | Free::AnySign => { true } } }

pub span_origin := fn(off : usize) -> usize {
  mut i : usize = 0
  while i < SYNTH_ORIGIN_N {
    if rt::wtab_get(SYNTH_ORIGIN_BASE, rt::wtab_at(i, 2, 0)) == off { return rt::wtab_get(SYNTH_ORIGIN_BASE, rt::wtab_at(i, 2, 1)) }
    i = i + 1
  }
  off
}

## Length-aware primitives for the recovery below. `src` is a raw pointer, not a length-carrying `str`,
## so every prefix and single-byte read is first proven to lie inside `[0, end)` — the shape
## `lower::ptr_scan_has` / `ptr_scan_ws` established for the inferred-pointer recovery. A scan that
## runs out of source stops instead of walking into whatever the allocator left past the last byte.
ast_scan_has := fn(src : ptr(u8), end : usize, p : usize, want : str) -> bool {
  if p > end { return false }
  if want.len > end - p { return false }
  (src + p).str_at(want.len) == want
}
ast_scan_ws := fn(src : ptr(u8), end : usize, p : usize) -> bool {
  if p >= end { return false }
  b := bytes((src + p).str_at(1))[0]
  b == 32 or b == 10 or b == 9 or b == 13
}
## Skip trivia from `p` — blanks, newlines and `#` line comments (Grammar §2.5) — and return the first
## other offset. The parser drops comments, so a recovery that skips only blanks reads a comment between
## a name and its `:` or `=` as the end of the declaration (#1859).
pub ast_skip_trivia := fn(src : ptr(u8), end : usize, p0 : usize) -> usize {
  mut p := p0
  mut scanning := true
  while scanning and p < end {
    if ast_scan_ws(src, end, p) { p += 1 }
    else if ast_scan_has(src, end, p, "#") {
      while p < end and ast_scan_has(src, end, p, "\n") == false { p += 1 }
    } else { scanning = false }
  }
  p
}

## A listed member projection `(a, b, …) := M`, read from its verbatim span `[s, s+n)`: the name list
## `[ls, le)` between the parentheses and the module path `[hs, he)`. `None` when the span is not one. The
## span keeps the source's comments, so a `)`, an `=` or a word inside one is skipped here and in
## `proj_name_next`, the one reader of the list.
pub ProjList := struct { ls : usize, le : usize, hs : usize, he : usize }
pub proj_list := fn(src : ptr(u8), s : usize, n : usize) -> Option(ProjList) {
  ende := s + n
  if not ast_scan_has(src, ende, s, "(") { return Option(ProjList).None }
  e := proj_scan_to(src, ende, s + 1, ")")
  if e >= ende { return Option(ProjList).None }
  q := proj_scan_to(src, ende, e + 1, "=")
  if q >= ende { return Option(ProjList).None }
  h := ast_skip_trivia(src, ende, q + 1)
  if h >= ende { return Option(ProjList).None }
  Option(ProjList).Some(ProjList(ls = s + 1, le = e, hs = h, he = ende))
}
## The first offset from `p0` outside a comment where `want` stands, else `end`.
proj_scan_to := fn(src : ptr(u8), end : usize, p0 : usize, want : str) -> usize {
  mut p := ast_skip_trivia(src, end, p0)
  while p < end and not ast_scan_has(src, end, p, want) { p = ast_skip_trivia(src, end, p + 1) }
  p
}
## The next name of a projection's list at or after `p`; an empty span at its end.
pub proj_name_next := fn(src : ptr(u8), end : usize, p0 : usize) -> LocalTypeSpan {
  mut p := ast_skip_trivia(src, end, p0)
  while p < end and not proj_ident_byte(src, p) { p = ast_skip_trivia(src, end, p + 1) }
  mut r := p
  while r < end and proj_ident_byte(src, r) { r += 1 }
  LocalTypeSpan(s = p, n = r - p)
}
proj_ident_byte := fn(src : ptr(u8), p : usize) -> bool {
  b := bytes((src + p).str_at(1))[0]
  (b >= 48 and b <= 57) or (b >= 65 and b <= 90) or (b >= 97 and b <= 122) or b == 95
}
## The names every projection lists, read once. Name resolution asks `proj_head_of` for every pair of a name
## and a projection in reach, and reading the list from the source text each time was 40% of a self-build.
##   `PROJ_AT`     one word per source byte: 1 + the entry of the projection that starts there, 0 when none
##                 was read yet. The mapping is anonymous, so only the pages with a projection are touched;
##   `PROJ_LIST`   per projection: its span's length, the module path's span, its first name and past its last;
##   `PROJ_NAMES`  per name: its hash and its span.
## The answers belong to one source buffer: `set_src_extent` and a call with another base start again.
mut PROJ_SRC : usize = 0
mut PROJ_AT : rt::WTab = rt::WTab(0)
mut PROJ_AT_CAP : rt::Words = rt::Words(0)
mut PROJ_LIST : rt::WTab = rt::WTab(0)
mut PROJ_LIST_CAP : rt::Words = rt::Words(0)
mut PROJ_LIST_N : usize = 0
mut PROJ_NAMES : rt::WTab = rt::WTab(0)
mut PROJ_NAMES_CAP : rt::Words = rt::Words(0)
mut PROJ_NAMES_N : usize = 0

proj_index_reset := fn(base : usize) {
  rt::wtab_free(PROJ_AT, PROJ_AT_CAP)
  PROJ_AT_CAP = rt::Words(0)
  PROJ_LIST_N = 0
  PROJ_NAMES_N = 0
  PROJ_SRC = base
}
proj_name_hash := fn(src : ptr(u8), s : usize, n : usize) -> usize {
  w := bytes((src + s).str_at(n))
  mut h : usize = 1469598103934665603
  for i in 0..n {
    ## unchecked-ok: the hash is the product modulo 2^64; the wrap is the definition.
    h = unchecked { (h ^ usize(w[i])) * 1099511628211 }
  }
  h
}
## Read the projection `[s, s+n)` into the tables and return its entry. A span that is no listed projection
## gets an entry with no names.
proj_index_add := fn(src : ptr(u8), s : usize, n : usize) -> usize {
  mut hs := 0
  mut hn := 0
  first := PROJ_NAMES_N
  pl : Option(ProjList) = proj_list(src, s, n)
  match pl {
    Some(l) => {
      hs = l.hs
      hn = l.he - l.hs
      mut m := proj_name_next(src, l.le, l.ls)
      while m.n != 0 {
        k := PROJ_NAMES_N
        mut nb := PROJ_NAMES
        mut nc := PROJ_NAMES_CAP
        rt::wtab_reserve(nb, nc, rt::wtab_words(k, 3), rt::wtab_words(k + 1, 3))
        PROJ_NAMES = nb
        PROJ_NAMES_CAP = nc
        rt::wtab_set(nb, rt::wtab_at(k, 3, 0), proj_name_hash(src, m.s, m.n))
        rt::wtab_set(nb, rt::wtab_at(k, 3, 1), m.s)
        rt::wtab_set(nb, rt::wtab_at(k, 3, 2), m.n)
        PROJ_NAMES_N = k + 1
        m = proj_name_next(src, l.le, m.s + m.n)
      }
    }
    None => {}
  }
  e := PROJ_LIST_N
  mut lb := PROJ_LIST
  mut lc := PROJ_LIST_CAP
  rt::wtab_reserve(lb, lc, rt::wtab_words(e, 5), rt::wtab_words(e + 1, 5))
  PROJ_LIST = lb
  PROJ_LIST_CAP = lc
  rt::wtab_set(lb, rt::wtab_at(e, 5, 0), n)
  rt::wtab_set(lb, rt::wtab_at(e, 5, 1), hs)
  rt::wtab_set(lb, rt::wtab_at(e, 5, 2), hn)
  rt::wtab_set(lb, rt::wtab_at(e, 5, 3), first)
  rt::wtab_set(lb, rt::wtab_at(e, 5, 4), PROJ_NAMES_N)
  PROJ_LIST_N = e + 1
  e
}
## The entry of the projection `[s, s+n)`. A span that starts at the same byte with another length is read
## again, and the newer entry replaces the older one.
proj_index_of := fn(src : ptr(u8), s : usize, n : usize) -> usize {
  ## unchecked-ok: the buffer's address, compared as an identity and never read through.
  base := unchecked bitcast(usize, src)
  if base != PROJ_SRC { proj_index_reset(base) }
  mut ab := PROJ_AT
  mut ac := PROJ_AT_CAP
  rt::wtab_reserve(ab, ac, rt::Words(0), rt::wtab_words(AST_SRC_N, 1))
  PROJ_AT = ab
  PROJ_AT_CAP = ac
  got := rt::wtab_get(ab, rt::wtab_at(s, 1, 0))
  if got != 0 and rt::wtab_get(PROJ_LIST, rt::wtab_at(got - 1, 5, 0)) == n { return got - 1 }
  e := proj_index_add(src, s, n)
  rt::wtab_set(ab, rt::wtab_at(s, 1, 0), e + 1)
  e
}
## The module path the projection `[s, s+n)` gives the name `[ns, ns+nl)`; empty when its list lacks it.
pub proj_head_of := fn(src : ptr(u8), s : usize, n : usize, ns : usize, nl : usize) -> LocalTypeSpan {
  none := LocalTypeSpan(s = 0, n = 0)
  if n == 0 or nl == 0 { return none }
  if span_high_bit(s) or s >= AST_SRC_N {
    ## No published extent, or a span outside it: the list is read from the text.
    pl : Option(ProjList) = proj_list(src, s, n)
    match pl {
      Some(l) => {
        mut m := proj_name_next(src, l.le, l.ls)
        while m.n != 0 {
          if (src + m.s).str_at(m.n) == (src + ns).str_at(nl) { return LocalTypeSpan(s = l.hs, n = l.he - l.hs) }
          m = proj_name_next(src, l.le, m.s + m.n)
        }
      }
      None => {}
    }
    return none
  }
  e := proj_index_of(src, s, n)
  h := proj_name_hash(src, ns, nl)
  stop := rt::wtab_get(PROJ_LIST, rt::wtab_at(e, 5, 4))
  mut k := rt::wtab_get(PROJ_LIST, rt::wtab_at(e, 5, 3))
  while k < stop {
    if rt::wtab_get(PROJ_NAMES, rt::wtab_at(k, 3, 0)) == h {
      ms := rt::wtab_get(PROJ_NAMES, rt::wtab_at(k, 3, 1))
      mn := rt::wtab_get(PROJ_NAMES, rt::wtab_at(k, 3, 2))
      if (src + ms).str_at(mn) == (src + ns).str_at(nl) {
        return LocalTypeSpan(s = rt::wtab_get(PROJ_LIST, rt::wtab_at(e, 5, 1)), n = rt::wtab_get(PROJ_LIST, rt::wtab_at(e, 5, 2)))
      }
    }
    k += 1
  }
  none
}

## Recover a local binding's declared type from its name token in the closed source package without
## widening `Stmt.Assign`, whose payload shape is a bootstrap-sensitive self-host invariant. The
## grammar permits `:=`, `=`, or `: Type` / `: Type =` immediately after the name. A valid type
## contains no assignment token, so the first `=` closes its complete source span. For the no-initializer
## form, the physical line/semicolon/closing-brace closes the type span. The parser has no newline tokens,
## but source spans retain them, so this remains AST-neutral and works for both initialized and uninitialized
## locals.
pub local_type_span := fn(src : ptr(u8), s : usize, n : usize) -> LocalTypeSpan {
  end := AST_SRC_N
  if SYNTH_TYPE_N != 0 and span_is_synthetic(s) {
    t := synth_type(s)
    if t.n != 0 { return t }
  }
  w := synth_stands_for(s, n)
  mut p := ast_skip_trivia(src, end, w.s + w.n)
  if ast_scan_has(src, end, p, ":") == false { return LocalTypeSpan(s = 0, n = 0) }
  p += 1
  if ast_scan_has(src, end, p, "=") { return LocalTypeSpan(s = 0, n = 0) }
  p = ast_skip_trivia(src, end, p)
  ts := p
  mut terminated := false
  mut depth := 0
  while p < end {
    c2 := (src + p).str_at(1)
    if c2 == "(" or c2 == "[" { depth += 1 }
    if c2 == ")" or c2 == "]" {
      if depth > 0 { depth -= 1 }
    }
    ## A `#` comment after the type ends it as a newline would (#1859).
    if depth == 0 and (c2 == "=" or c2 == "\n" or c2 == ";" or c2 == "}" or c2 == "#") {
      terminated = true
      break
    }
    p = p + 1
  }
  if terminated == false { return LocalTypeSpan(s = 0, n = 0) }
  mut te := p
  while te > ts {
    tail := (src + te - 1).str_at(1)
    if tail == " " or tail == "\n" or tail == "\t" or tail == "\r" { te = te - 1 }
    else { return LocalTypeSpan(s = ts, n = te - ts) }
  }
  LocalTypeSpan(s = ts, n = te - ts)
}

## Whether a binding is the exact no-initializer form `name : T`, as opposed to `name : T = v`.
## This is source metadata rather than an AST field so the existing bootstrap-sensitive Stmt.Assign
## layout remains unchanged. Returns false for `:=`, plain `=`, malformed, or multiline declarations.
pub local_is_uninit := fn(src : ptr(u8), s : usize, n : usize) -> bool {
  w := synth_stands_for(s, n)
  mut p := w.s + w.n
  end := AST_SRC_N
  ## Deliberately NOT `ast_scan_ws`: a newline before the `:` means the declaration is not the exact
  ## single-line no-initializer form this predicate answers for, so it must terminate the scan.
  while p < end {
    c0 := (src + p).str_at(1)
    if c0 == " " or c0 == "\t" or c0 == "\r" { p += 1 } else { break }
  }
  if ast_scan_has(src, end, p, ":") == false { return false }
  p += 1
  mut depth := 0
  while p < end {
    c := (src + p).str_at(1)
    if c == "(" or c == "[" { depth += 1 }
    if c == ")" or c == "]" {
      if depth > 0 { depth -= 1 }
    }
    if depth == 0 and c == "=" { return false }
    if depth == 0 and (c == ";" or c == "}") { return true }
    ## A line or a `#` comment ends the type, but the parser reads a line-leading `=` as the same
    ## declaration's initializer (Grammar §2.6; spec#172: a token that cannot begin a statement
    ## continues the line), so `v : [u64; 2]` / `= [40, 2]` is not uninitialized (#1869).
    if depth == 0 and (c == "\n" or c == "#") {
      q := ast_skip_trivia(src, end, p)
      return not ast_scan_has(src, end, q, "=")
    }
    p += 1
  }
  false
}

## Grammar §130 line 287 / OP-2 — the compound-assignment OPERATOR the source wrote just after the
## place's name span (`+ - * / % & | ^`), or `""` when it wrote anything else (`=`, `:=`, `==`, a bare
## binary expression). The parser desugars `x op= e` into `Stmt.Assign(x, Bin(op, x, e))`, which ERASES
## the surface token — the same front-end-only erasure `local_is_mut` / `local_is_uninit` recover from
## source, and for the same reason (the Stmt.Assign layout is bootstrap-sensitive).
##
## This is the SINGLE source of the compound-operator table and, together with
## `assign_is_reassign` below, the source-level assignment-form recovery used by `sema`, `fmt`, and
## `lower`.
## Before it existed, `sema` and `fmt` each carried a private binding/reassignment probe, while `lower`
## carried a narrower global-write probe. The first two delegated compound-glyph recognition to this
## table, but `lower::local_is_plain_assign` independently listed only `+ - * / %` and skipped fewer
## whitespace forms, so the consumers could disagree for `&=`, `|=`, `^=`, or a newline before the
## operator. The full `assign_is_reassign` predicate below now owns the source-level
## binding/reassignment decision, so these consumers cannot drift. The parser's token-kind predicate
## remains separate because it runs before AST construction and answers a different question.
##
## The SECOND byte must be `=`, so a bare `x - 50` expression statement is not mistaken for `x -= 50`,
## and `x == y` / `x != y` / `x <= y` are excluded by the operator set itself.
##
## The whitespace run between the name and the operator is unbounded in the grammar (Grammar §1 —
## whitespace is insignificant, §3.2 — a statement is delimited by a newline or `;`), so the scan is
## bounded by the published SOURCE EXTENT rather than by a fixed window past the name. The old
## fixed 512-byte cap silently reclassified `x <513 spaces> += 1` as a DECLARATION, which made `sema`,
## `lower` and `fmt` disagree about the very statement form this helper exists to keep them agreed on.
pub compound_assign_op_at := fn(src : ptr(u8), ns : usize, nl : usize) -> str {
  end := AST_SRC_N
  w := synth_stands_for(ns, nl)
  p := ast_skip_trivia(src, end, w.s + w.n)
  ## Proves `p + 1 < end`, hence `p < end`, so the operator byte below is inside the source too.
  if ast_scan_has(src, end, p + 1, "=") == false { return "" }
  c := (src + p).str_at(1)
  if c == "+" or c == "-" or c == "*" or c == "/" { return c }
  if c == "%" or c == "&" or c == "|" or c == "^" { return c }
  ""
}

## Whether the source at `[ns, ns+nl)` is an ASSIGNMENT (`x = v`, `x += v`) rather than a
## DECLARATION (`x := v`, `x : T = v`, `x : T`). The parser erases this distinction from
## `Stmt::Assign`; keep the recovery in one place so sema, lower, and fmt cannot drift.
## Whether this binding-name occurrence introduces a DECLARATION — `name := v` or `name : T = v`,
## both of which put a `:` immediately after the name. The complement of the interesting half of
## `assign_is_reassign` below, and DELIBERATELY not its negation: that predicate answers `false` for
## every name occurrence that is neither `:` nor `=`-followed, which lumps a real declaration together
## with a `match` arm's payload binding (`Result::Err(e) =>`) and a `for` binding (`for i in …`). A
## consumer that must act only on a source-level local declaration needs the positive test.
pub assign_is_decl := fn(src : ptr(u8), ns : usize, nl : usize) -> bool {
  end := AST_SRC_N
  w := synth_stands_for(ns, nl)
  p := ast_skip_trivia(src, end, w.s + w.n)
  ast_scan_has(src, end, p, ":")
}

## Whether a declaration's name `[ns, ns+nl)` carries a type annotation (`x : T = v`, not `x := v`).
pub decl_is_annotated := fn(src : ptr(u8), ns : usize, nl : usize) -> bool {
  end := AST_SRC_N
  w := synth_stands_for(ns, nl)
  p := ast_skip_trivia(src, end, w.s + w.n)
  ast_scan_has(src, end, p, ":") and not ast_scan_has(src, end, ast_skip_trivia(src, end, p + 1), "=")
}

pub assign_is_reassign := fn(src : ptr(u8), ns : usize, nl : usize) -> bool {
  end := AST_SRC_N
  w := synth_stands_for(ns, nl)
  p := ast_skip_trivia(src, end, w.s + w.n)
  if ast_scan_has(src, end, p, ":") { return false }
  op := compound_assign_op_at(src, ns, nl)
  if op.len != 0 { return true }
  if ast_scan_has(src, end, p, "=") and ast_scan_has(src, end, p + 1, "=") == false { return true }
  false
}

## Whether a local binding name is immediately preceded by the `mut` declaration marker. The
## parser intentionally erases this front-end-only token from `Stmt.Assign`; source spans keep it
## recoverable without changing the bootstrap-sensitive statement layout.
pub local_is_mut := fn(src : ptr(u8), name_s : usize) -> bool {
  if name_s < 3 { return false }
  mut p := source_name_at(name_s)
  mut scanning := true
  while p > 0 and scanning {
    c := (src + p - 1).str_at(1)
    if c == " " or c == "\n" or c == "\t" or c == "\r" { p = p - 1 }
    else { scanning = false }
  }
  if p < 3 { return false }
  (src + p - 3).str_at(3) == "mut"
}

## Whether a binding carries the `comptime` modifier. The parser deliberately keeps modifiers out of
## the bootstrap-sensitive AST nodes, so consumers recover this source fact beside `local_is_mut`.
## Walk only the adjacent declaration-prefix words; this accepts `pub comptime name` and
## `comptime pub name` without mistaking an earlier, unrelated `comptime` for the binding's modifier.
pub binding_is_comptime := fn(src : ptr(u8), name_s : usize) -> bool {
  mut p := source_name_at(name_s)
  mut scanning := true
  while scanning {
    while p > 0 {
      c := (src + p - 1).str_at(1)
      if c == " " or c == "\n" or c == "\t" or c == "\r" { p = p - 1 }
      else { break }
    }
    if p >= 8 and (src + p - 8).str_at(8) == "comptime" {
      if p == 8 { return true }
      c8 := (src + p - 9).str_at(1)
      if c8 == " " or c8 == "\n" or c8 == "\t" or c8 == "\r" { return true }
    }
    if p >= 3 and (src + p - 3).str_at(3) == "pub" {
      if p == 3 { p = p - 3 } else {
        c3 := (src + p - 4).str_at(1)
        if c3 == " " or c3 == "\n" or c3 == "\t" or c3 == "\r" { p = p - 3 }
        else { scanning = false }
      }
    } else if p >= 3 and (src + p - 3).str_at(3) == "mut" {
      if p == 3 { p = p - 3 } else {
        c3 := (src + p - 4).str_at(1)
        if c3 == " " or c3 == "\n" or c3 == "\t" or c3 == "\r" { p = p - 3 }
        else { scanning = false }
      }
    } else { scanning = false }
  }
  false
}

## The prelude tryable enums `Result(T, E)` / `Option(T)` — the passes return these (e.g.
## `parse_decl -> Result(usize, ParseErr)`, `?`). Stage-0 supplies them as prelude built-ins, but
## the SELF-HOST lower resolves an enum by its DECL in the compiled tree (`enum_decl_of`), so for
## SELF-COMPILATION the tree must define them: without a decl `fn_returns_enum` is false and a
## Result-returning fn is mis-lowered as a SCALAR return (the `EnumLit` falls to its placeholder →
## handle 0; the parser then hands `lower` only null decl handles). Defined as type-functions (the
## generic-enum form `selfhost_driver_result_e2e` proves compiles); the type args are erased — the
## lean self-host treats both as 2-word {disc, payload} enums (`Ok`/`Some` = 0, `Err`/`None` = 1).
pub Result := fn(T : type, E : type) -> type { enum { Ok(T), Err(E) } }
pub Option := fn(T : type) -> type { enum { Some(T), None } }

## The expression AST: an integer literal, an identifier reference (name span), a binary
## node (operator byte + two children — arithmetic 16 `+` 17 `-` 18 `*` 19 `/` 29 `%`,
## comparison 20 `==` 24 `<` 25 `>` 26 `<=` 27 `>=` 28 `!=`, and the BOOLEAN ops 40 `and`
## 41 `or` 42 `not` — `not` is a prefix unary modelled as `Bin(42, x, x)` with both slots the
## same operand; lower short-circuits `and`/`or`), an `if`/`else` (cond, then, else), a `match`
## (scrutinee + arena-linked arm-list head, 0 = none), or a **call** `name(a0, …, a5)`
## (callee name span + an `nargs` count + the arena-linked argument list head `args_head`,
## 0 = no args). Each argument is an `Arg` node (an `Expr` pointer + `next`), so a call
## carries up to **6** arguments — the System V integer argument registers
## (%rdi %rsi %rdx %rcx %r8 %r9). >6 would need stack args (deferred; lower logs the cap).
##
## Two struct forms (struct tier): a **struct construction** `S(f0 = e0, …, fN = eN)`
## (`StructLit` — the struct name span `[s, s+n)` + an `nfields` count + the arena-linked
## field-value list head `fields_head` (an `Arg` list, 0 = no fields), mirroring `Call`'s shape;
## SIMPLIFICATION: each field word-sized — sub-word packing is deferred, see lower.al's layout
## note), and a **field read** `p.f` (`Field` — the base expression + the field name span; lower
## resolves the base to its struct's frame base slot and `f` to its declaration-order field index).
## ENUM tier (enum tier): an enum-variant construction `E.V(a0, …, aN)`
## (`EnumLit` — the enum TYPE name span + the variant name span + an `nargs` count + the
## arena-linked payload-value list head `args_head` (an `Arg` list, 0 = no payloads), mirroring
## `Call`/`StructLit`). Lower lays an enum value out as a discriminant word (the variant's
## declaration index) at word 0 followed by `max_arity` payload words (SIMPLIFICATION: each
## payload word-sized, fixed layout — see lower.al's layout note). Distinguished at parse
## time from a field read `p.f` by a `(` following the `.variant` (field read has no `(`).
## The field-/payload-value lists reuse the `Arg` node (an `Expr` pointer + `next`) — the same
## arena-linked machinery a `Call`'s arguments use — so field/payload arity is general (N).
pub Expr := enum {
  ## INTEGER literal or compiler-synthesized word constant. `v` is the 64-bit value/pattern;
  ## `raw_s`/`raw_n` are the source span of a written integer token and are both zero for a
  ## comptime-folded result, sentinel, char value, unary-minus helper, tuple index, or other
  ## compiler-created number. Keeping the span on the one numeric AST variant lets `fmt` replay
  ## the author's base and separators without making any backend guess from the value.
  Num(i64, usize, usize),
  ## A BOOLEAN literal `true`/`false`, carrying its value as 1/0. Represented distinctly from `Num`
  ## so `check` can TYPE it `bool` (not `int`) — `x : bool = true` must be accepted while the
  ## AST-identical-by-value `x : bool = 1` stays a type error. Everywhere ELSE (lower, comptime,
  ## const-init, tail analysis) it behaves EXACTLY like `Num(v)`: a word-sized 0/1 scalar constant.
  BoolLit(i64),
  Var(usize, usize),
  Bin(u8, ptr(Expr), ptr(Expr)),
  If(ptr(Expr), ptr(Expr), ptr(Expr)),
  Match(ptr(Expr), Option(ptr(mut Arm))),
  Call(usize, usize, usize, Option(ptr(mut Arg))),
  StructLit(usize, usize, usize, Option(ptr(mut Arg))),
  Field(ptr(Expr), usize, usize),
  EnumLit(usize, usize, usize, usize, usize, Option(ptr(mut Arg))),
  ## POINTER tier: `ptr(<place>)` (the address of a local-var place; lower `leaq`s its
  ## frame slot) and `deref(<ptr>)` (a load through a pointer value; lower loads `(%reg)`).
  ## A `deref(p) = v` STORE is `Stmt::DerefAssign`. Pointer values are word-sized scalars.
  AddrOf(ptr(Expr)),
  Deref(ptr(Expr)),
  ## STRING tier: a string literal `"…"`, or the byte payload of `embed("path")`. The first
  ## two fields are the semantic payload location and length: an ordinary literal uses the
  ## INNER source span `[s, s+n)` and an embed uses the ABSOLUTE arena address of its baked
  ## bytes. The third field is the unique LABEL INDEX assigned at parse time (a counter in
  ## `PC`) — lower emits the bytes once into `.rodata` as `.Lstr<idx>` and materializes the
  ## value as a 2-word `{ptr, len}` pair. The final two fields are optional raw source metadata
  ## `[path_s, path_s+path_n)` for the string-literal argument of `embed`; they are zero for
  ## ordinary string literals. Keeping this span alongside the baked payload lets `fmt` emit
  ## the canonical path without changing the bytes consumed by lower/rodata.
  StrLit(usize, usize, usize, usize, usize),
  ## ARRAY tier: a fixed-size array literal `[e0, e1, …, eN]` (`ArrayLit` — an element
  ## COUNT + the arena-linked element list head `elems_head` (an `Arg` list, 0 = empty),
  ## mirroring `Call`'s argument list), and an element read `a[i]` (`Index` — the base
  ## expression + the index expression). Lower lays an array value out as N contiguous
  ## word-sized elements (element `i` at byte offset `i * 8`, size `N * 8` — the same
  ## word-sized SIMPLIFICATION the struct tier uses; sub-word / aggregate-element arrays
  ## are deferred). An element write `a[i] = v` is `Stmt::IndexAssign`. The index is a
  ## RUNTIME value (lower computes the element address `base + i * 8` via SIB addressing),
  ## so it is the first place a member offset is dynamic rather than a static field index.
  ## A constant-index nested field write `s.a[i].f = v` is represented by the ordinary
  ## Index/Field path and receives a dedicated conservative DA/codegen slice when `a` is a
  ## fixed array field of simple structs. Dynamic indices and deeper aggregate paths remain
  ## fail-loud frontiers. NO bounds checking (the toy grammar is `unchecked`-style — out-of-range is UB).
  ArrayLit(usize, Option(ptr(mut Arg))),
  Index(ptr(Expr), ptr(Expr)),
  ## TRYABLE tier (`?` operator): `<inner>?` over a tryable enum value (`Result`/`Option`,
  ## both ordinary user enums). CONVENTION: the SUCCESS variant is at discriminant index 0
  ## (e.g. `Ok`/`Some` declared first), any other discriminant is a FAILURE. Lower evaluates
  ## `inner` to an enum value (discriminant + payload word); if the discriminant is non-zero
  ## (failure), it delivers the WHOLE enum as the enclosing function's return value and jumps
  ## to the epilogue (the enclosing fn must return the same enum type); if zero (success), the
  ## `?` expression's value is the success payload word (payload word 0). So `x := f()?` binds
  ## `x` to the success payload, or returns the failure from the enclosing fn. (Spec: Control
  ## Flow §8 / Tryable §2.2 — the toy form keeps the success=variant-0 convention without the
  ## full Tryable protocol; the inner enum and the fn return type must match.)
  Try(ptr(Expr)),
  ## FLOAT tier: a floating-point literal `1.5` (token kind 39). The two fields are the literal's
  ## SOURCE span `[s, s+n)` (the verbatim text, e.g. "1.5"). Lower emits it once into `.rodata` as
  ## `.Lflt<idx>: .double <text>` — the ASSEMBLER computes the IEEE-754 bits, so the compiler needs
  ## no float arithmetic of its own — and loads the bits (`movsd .Lflt<idx>(%rip), %xmm0`). An `f64`
  ## value is a word-sized bit pattern that rides the ordinary value stack/slots; only the arithmetic
  ## (`addsd`/…), comparison (`ucomisd`), and conversions (`cvttsd2si`/`cvtsi2sd`) use the xmm regs.
  FloatLit(usize, usize),
  ## RANGE-SLICE tier: `base[lo..hi]` — a sub-VIEW of a `str` (spec §3.5 sub-slicing; the array/
  ## `Slice(T)` counterpart is deferred). Semantically `sub(base, lo, hi - lo)`: lower produces the
  ## 2-word {ptr = base.ptr + lo, len = hi - lo} pair, reusing the `sub`-view machinery
  ## (`emit_sub_pair`). Parsed in the postfix `[ … ]` when a `..` (kind 31) follows the low bound.
  Slice(ptr(Expr), ptr(Expr), ptr(Expr)),
  ## COMPTIME field access `base.(f)` — `f` is a comptime value (a `typeinfo` field/variant
  ## bound by a `comptime for`). Inside the unroll it resolves to a concrete member of `base`.
  ## The two fields are the base expr and the index expr (`f`). Only meaningful inside a `comptime
  ## for` body; the unroll rewrites it to a plain `Field`/element access for the current member.
  CompField(ptr(Expr), ptr(Expr)),
  ## VERIFICATION MODE: `unchecked <expr>` — a scoped verification mode (Types §4.2, CG-6/CG-7).
  ## Wraps the inner expression to mark it as lowered in the UNCHECKED mode: within it the comptime
  ## fact `verify.checked` (CT-11) reads FALSE, so a library operator's `comptime if verify.checked`
  ## guard (num.al's overflow/underflow/div-by-zero traps) is comptime-absent and the raw wrapping
  ## instruction remains. All passes treat it TRANSPARENTLY (recurse into the inner, same type/frame/
  ## value); only the lower's `verify.checked` fold consults the current mode set while emitting the
  ## inner. (The block form `unchecked { … }` is a statement; this is the expression form.)
  Unchecked(ptr(Expr)),
  ## FN-6 function VALUE `fn(sig){body}` in expression position. Fields mirror a fn Decl: fnpos (the
  ## `fn` src offset = unique label id), params head, ret-type span, body stmt head, trailing value. A
  ## driver-level pass (`driver`'s lift) rewrites it to FnRef + appends a synthetic fn decl.
  Lambda(usize, Option(ptr(mut Param)), usize, usize, Option(ptr(mut Stmt)), ptr(Expr)),
  ## Reference to a lifted lambda as a value → code pointer `leaq <mod>__lam<fnpos>(%rip)`. Leaf.
  FnRef(usize, usize, usize),
  ## A representation-significant `bitcast` is PRESERVED rather than identity-erased. Fields are the
  ## inner VALUE expr and a target-type source span `[s, s+n)`. A bare narrow scalar target (`u8`,
  ## `i16`, `bits32`, …) makes the lowerer restore the target's zero/sign-extended machine-word
  ## representation after evaluating the source. A full `ptr([mut] T)` target lets pointer-specific
  ## paths recover `T` for sub-word deref loads or aggregate pointee layout. A bare aggregate target
  ## keeps the existing aggregate reinterpretation inference. Word-sized scalar and unknown targets
  ## are the IDENTITY class: kept with the full target span so the checker types the cast by its
  ## target (#529), and rewritten into the operand before any lowerer runs
  ## (`bitcast_identity_erase`). The node is transparent only for pointer/aggregate paths; narrow
  ## scalar nodes are normalized by each backend.
  Bitcast(ptr(Expr), usize, usize),
  ## LOOP-AS-EXPRESSION (Control Flow §3/§6/§7.2): an infinite `loop { … }` used in VALUE position
  ## (`total := loop { … break v … }`). The single field is the body statement-list head (same as
  ## `Stmt::Loop`'s body). Its value is the common type of its reachable `break v` exits (§7.2); a
  ## `loop` with no reachable `break` has type `Never` (§3). Lower emits the identical loop structure
  ## as `Stmt::Loop` but marks the loop frame value-bearing, so each `break <expr>` inside leaves its
  ## value on the stack at the done-label (the consuming decl/assign/return pops it — the stack model
  ## the `Expr::If` arm uses). `src/`+`lib/` never use a loop in value position → dormant, fixpoint-safe.
  Loop(Option(ptr(mut Stmt))),
}

## One `match` arm. The `wild` field is the arm KIND discriminant: 0 = integer/enum-variant
## literal (`lit` holds the integer value; `vs`/`vl` the variant name span when nonzero), 1 = the
## `_` wildcard, 2 = a `comptime for` variant-arm TEMPLATE, 3 = a comptime-variant `T.(v)` pattern,
## 4 = a str-literal pattern (`lit` holds the `StrLit` node handle), 5 = a **half-open range**
## pattern `lo..hi` (`lit` = lo, `hi` = hi — matches `lo <= x < hi`, Control Flow §5.4), 6 = an
## **inclusive range** pattern `lo..=hi` (`lit` = lo, `hi` = hi — matches `lo <= x <= hi`). Range
## arms are SCALAR-only (integer/char) and dispatch to a bounds check, never a discriminant compare.
## An **OR-pattern** `p | q | r => body` (§5.4) is PURE SURFACE SUGAR: the parser expands it to one
## arm per alternative (in order, all sharing the same `body`/`body_stmts`), so no arm-level OR field
## exists — lowering/sema see the expanded arm list, exactly as the spec requires. v1 OR alternatives
## do NOT bind (an alternative that introduces a payload binding is ill-formed — the parser rejects it).
## `lit` (the literal value for an integer
## arm), the arm body expression, and `next` (arena-linked; 0 = end). For an **enum variant
## pattern** `V(x, …, z) => …` the variant name span is `vs`/`vl` (0/0 = not a variant pattern,
## i.e. an integer/wildcard arm), `bn` the payload BINDING count, and `binds_head` the
## arena-linked binding-name list head (a `Bind` list, `None` = none) — general arity, mirroring the
## construction `Arg` lists. Lower resolves the variant name to its declaration index for the
## discriminant compare, and binds each payload name to the scrutinee's payload slot (word
## `i+1`) within the arm body.
##
## For an **expression-position** match (the `Expr::Match` form) the arm body is the expression
## `body` and `body_stmts` is 0. For a **statement-position** match (the `Stmt::Match` form) the
## arm body is a STATEMENT LIST whose head handle is `body_stmts` (0 = empty); `body` is unused
## (a dummy `Expr` pointer). The two forms never mix within one arm — the parser sets exactly one.
##
## `Arm.hi` of a variant arm whose body tests payload LITERALS, in an expression `match` whose value the
## function uses itself instead of returning it (`parser::p_result`). Sema refuses it there when that value
## is an aggregate (#2051).
pub ARM_PAYLOAD_TEST : i64 = 1
## `Arm.hi` of every other variant arm whose body tests payload literals (#2051).
pub ARM_PAYLOAD_LIT : i64 = 2
pub Arm := struct {
  wild : u8, lit : i64, body : ptr(Expr), next : Option(ptr(mut Arm)),
  vs : usize, vl : usize, binds_head : Option(ptr(mut Bind)),
  body_stmts : Option(ptr(mut Stmt)),
  ## range-pattern upper bound (wild 5/6); `lit` is the lower bound. On a VARIANT arm it is 0, or
  ## `ARM_PAYLOAD_TEST` or `ARM_PAYLOAD_LIT` (#2051)
  hi : i64,
  ## An EXPRESSION-position arm whose body was written as a block holding one expression
  ## (`Some(v) => { v }`) rather than the bare expression (`Some(v) => v`). The parser keeps only the
  ## inner expression in `body`, so this is the one trace of the braces, and `fmt` needs it: an arm body
  ## keeps the form it was written in (Tooling §4.3.3, TOOL-23). Read by `fmt` only. A
  ## statement-position arm has it too, since a bare arm may stand beside a braced one (#1141).
  braced : bool,
}

## `Arm`-list plumbing (§6 ptr-typing). `Arm.next` and the arm-list HEADS in the `Expr::Match` /
## `Stmt::Match` / `Stmt::CompMatch` enum payloads are `Option(ptr(mut Arm))` (`None` = no arms; `arm_p` applies to a `Some` payload). `arm_p` is the
## typed IDENTITY accessor — an arm read is `deref(arm_p(h))` / `deref(arm_p(h)).field`, so the lean lower
## resolves the pointee STRUCT from `arm_p`'s return type (an `Arm` is read as a struct copy, NEVER matched,
## so the enum-scrutinee resolution gap that blocks `Stmt` does not apply here). The pass-plumbing params
## that thread an arm-head are `Option(ptr(mut Arm))` too.
pub arm_p := fn(p : ptr(mut Arm)) -> ptr(mut Arm) { p }
pub arm_any := fn(h : Option(ptr(mut Arm))) -> bool { match h { Some(_q) => { true }; None => { false } } }
## `h` if it is `Some`, else `d` (the chosen arm, else the `_` fallback).
pub arm_or := fn(h : Option(ptr(mut Arm)), d : Option(ptr(mut Arm))) -> Option(ptr(mut Arm)) {
  match h { Some(_q) => { h }; None => { d } }
}
pub arm_at := fn(h : Option(ptr(mut Arm)), msg : str) -> ptr(mut Arm) {
  match h { Some(q) => { q }; None => { panic(msg) } }
}

## True when `arm` is the FIRST arm in the list starting at `head` that carries its body node —
## i.e. no earlier arm in the same list points at the same body. The answer a DATA walk needs.
##
## An OR-pattern arm `p | q | … => body` (Control Flow §5.4) is pure surface sugar: the parser
## splices it into ONE `Arm` per alternative and wires the SAME body node onto every one of them
## (`set_arm_body` / `set_arm_body_stmts`). Every walk that follows `Arm.next` therefore reaches the
## identical body node N times, and the two kinds of walk owe different things to that fact:
##
##   * a `.text` emitter MUST visit each alternative — each needs its own dispatch test and its own
##     code path, and each visit allocates FRESH jump/return labels from a counter, so N visits are
##     N distinct instruction sequences and nothing collides;
##   * a DATA emitter MUST NOT. A `.rodata` cell (`.Lstr<m>_<n>`, `.Lflt<off>`) or a wasm
##     `(data …)` segment is keyed on the LITERAL NODE, not on the control-flow path that reaches
##     it, so N visits DEFINE ONE LABEL N TIMES and `as` refuses the object: "symbol `.Lstr14_1' is
##     already defined" (#673). Measured on a three-alternative arm: three identical `.Lstr` cells
##     on x86_64, aarch64 and riscv64, and three identical `(data …)` segments at one wasm address.
##
## So this is the walk's question, not the label allocator's: the N references all name the SAME
## symbol, and making the N definitions distinct would mean cloning the body per alternative and
## renumbering — strictly more emission for no semantic gain. Visit the shared body once instead.
##
## The two body fields are never both live in one arm (see `Arm`): a statement-position arm carries
## `body_stmts` and a per-alternative dummy `body`, an expression-position arm carries `body` and a
## zero `body_stmts`. Compare the one that is set, so both match forms are covered by one rule. A
## zero body is nothing to walk, so it is always reported first-use rather than deduplicated.
pub arm_body_first_use := fn(head : Option(ptr(mut Arm)), arm : ptr(mut Arm)) -> bool {
  am := deref(arm_p(arm))
  be := unchecked bitcast(usize, am.body)
  if not stmt_any(am.body_stmts) and be == 0 { return true }
  mut p : Option(ptr(mut Arm)) = head
  loop {
    match p {
      Some(pq) => {
        if pq == arm { break }
        pm := deref(arm_p(pq))
        if stmt_any(am.body_stmts) and stmt_same(pm.body_stmts, am.body_stmts) { return false }
        if not stmt_any(am.body_stmts) and unchecked bitcast(usize, pm.body) == be { return false }
        p = pm.next
      }
      None => { break }
    }
  }
  true
}

## A match variant-pattern **payload binding** (arena-linked): its source name span `[ns, ns+nl)`
## and `next`. Walked in declaration order — binding `i` aliases the scrutinee's payload word `i+1`.
## Absence is `Option` (strict forms §1): `Arm.binds_head` is `None` for an arm that binds nothing and
## the last binding's `next` is `None` — never a null pointer. The idiomatic walk:
##   mut b := am.binds_head
##   loop { match b { Some(q) => { …bnd_ns(q)…; b = bnd_next(q) }; None => { break } } }
pub Bind := struct { ns : usize, nl : usize, next : Option(ptr(mut Bind)) }

## Typed accessors for a `Bind` reached through the `ptr(mut Bind)` a `Some(q)` arm binds (§6
## ptr-typing): every `Bind`-list walk reads through these one-arg helpers.
pub bnd_ns := fn(p : ptr(mut Bind)) -> usize { deref(p).ns }
pub bnd_nl := fn(p : ptr(mut Bind)) -> usize { deref(p).nl }
pub bnd_next := fn(p : ptr(mut Bind)) -> Option(ptr(mut Bind)) { deref(p).next }
## Are `x` and `y` the SAME binding list (both absent, or the same head node)? A backend's binding
## stack asks it to recognise the arm it pushed.
pub bind_same := fn(x : Option(ptr(mut Bind)), y : Option(ptr(mut Bind))) -> bool {
  mut r := false
  match x {
    Some(xp) => { match y { Some(yp) => { r = xp == yp }; None => {} } }
    None => { match y { Some(_yp) => {}; None => { r = true } } }
  }
  r
}
## The number of payload bindings in the list `h` — the one answer every pass that counts an arm's
## bindings asks (the folded-`Some` dispatch reads "binds nothing" as the nullary arm).
pub bind_count := fn(h : Option(ptr(mut Bind))) -> usize {
  mut n : usize = 0
  mut b := h
  loop { match b { Some(q) => { n += 1; b = bnd_next(q) }; None => { break } } }
  n
}

## A top-level binding, discriminated by `kind`: 0 a **value** binding `name := <expr>`
## (`value` = the expr); 1 a **function** `name := fn(p0 : T, …, p5 : T) -> R { … }`
## (`value` = the trailing return expr, `body_stmts` = the body statement list,
## `params_head`/`arity` the params); 2 a **struct** `Name := struct { … }`; 3 an **enum**
## `Name := enum { … }` (`fields_head` = the field/variant list head). `is_fn` mirrors
## `kind == 1`. The parameters are an **arena-linked `Param` list** (`params_head`, `None` = none),
## `arity` their count — up to **6** (the System V integer argument registers); >6 would need
## stack args (deferred).
## GENERICS tier: a **generic function** has a leading comptime type
## parameter `T : type` — its type annotation is the literal `type`. `is_generic` marks
## such a decl. The type parameter is COMPTIME: it consumes NO runtime register/slot (it is
## erased at the call). A generic fn is monomorphized — lower emits one specialized copy per
## distinct concrete type it is called with, the label mangled `<module>__<fn>__<typetag>`
## (the type-argument lexeme as the suffix), and routes each call to the right instance. The
## type parameter is still counted in `params_head`/`arity` (param 0), so the value parameters
## are params 1..arity; lower spills value param `i` (i≥1) from argument register `i-1`.
##
## A **generic STRUCT** `Name(T) := struct { … }` (generic-struct tier) also sets
## `is_generic` — its single type parameter `T` is parsed-and-skipped (its NAME need not be
## recorded: a field type may reference `T`, e.g. `buf : [T; 8]` or `f : T`, but for a WORD-SIZED
## `T` (u64/i64/any pointer-sized type) every instance's layout is IDENTICAL — the field offsets
## depend only on each field's `wsize` (1 for a scalar field, N for `[T; N]`), the same regardless
## of which word-sized `T` is plugged in). It is MONOMORPHIZED per concrete element type: an
## instantiation `Name(u64)` / `Name(i64)` constructs a value whose layout lower resolves against
## the SAME `Name` struct decl by name (the instantiation surface records just the bare struct name
## `Name`, the `(u64)` type-arg being ERASED like a generic fn's). The milestone is the RECOGNIZED,
## INSTANTIATED, ACCESSED generic struct at ≥2 concrete element types; size-VARYING layout for an
## aggregate element type is deferred (it would plug `T`'s `struct_words` into the field sizes).
pub Decl := struct {
  name_start : usize, name_len : usize,
  value : ptr(Expr),
  is_fn : bool, kind : u8, arity : usize,
  is_generic : bool,            ## generic fn (first param `T : type`) OR generic struct `Name(T)`; monomorphized per type
  params_head : Option(ptr(mut Param)),  ## fn params: arena-linked Param list head (`None` = none)
  body_stmts : Option(ptr(mut Stmt)),   ## fn body: arena-linked Stmt list head (0/null = none); `value` is the trailing return expr
  fields_head : Option(ptr(mut FieldDecl)),  ## struct field / enum variant list head (`None` = none)
  ret_ts : usize,               ## fn return type span start (the `R` of `-> R`); 0/0 = none
  ret_tl : usize,               ## fn return type span length
  ## MODULE tier: the source span of the MODULE this decl belongs to (the name after a
  ## `module <name>` top-level directive; 0/0 = the implicit default module). Lower MANGLES
  ## a function's emitted label to `<module>__<fn>` so two modules may each define a `helper`
  ## without their symbols colliding (Modules §1/§3, the real Stage-0's per-submodule mangling
  ## in miniature). A same-module call `f(…)` resolves to `<this-module>__f`; a cross-module
  ## qualified call `other::f(…)` (a `::`-path callee whose head is a module name, NOT `mem`)
  ## resolves to `other__f`.
  mod_start : usize, mod_len : usize,
  ## COMPTIME `when`-GUARD (Comptime §7.1; CT-5): the guard predicate expression `when <pred>` this
  ## declaration carries, or 0/null when it has none. A closed (target-gating) predicate is folded at
  ## emit time (`lower::decl_guard_fold`); a decl whose predicate folds FALSE is neutered to an inert
  ## no-op before name-resolution/emission (Comptime §9 two-phase). Appended LAST so every existing
  ## field offset is unchanged; `src/`+`lib/` carry no `when` (it stays 0) → the self-host GAS is
  ## byte-identical → the TOOL-1 fixpoint holds. Set by the parser for a `fn`-sig / inferred-`:=` guard.
  when_cond : ptr(Expr),
  ## TYPE-ALIAS to a GENERIC INSTANCE (TYP-10 slice C, Types §7: `u128 ≡ uint(128)`): when this
  ## kind-0 decl's RHS is exactly ONE bare-ident call with no top-level `=` in its args — the
  ## `u128 := uint(128)` shape — the parser records the RHS's full source span (`uint(128)`)
  ## here (0/0 = not alias-shaped). The decl stays an ordinary value binding in every other
  ## respect (`ret_tl` keeps its 0, so all global-value paths are byte-identical); the span is
  ## consulted ONLY by type-position lookups (`lower_layout::alias_rhs`), which fire solely when
  ## the callee head resolves to a GENERIC struct type-function — a plain `x := f(1)` global's
  ## head does not, so its recorded span is inert. Appended LAST (the `when_cond` precedent).
  alias_ts : usize, alias_tl : usize,
}

## A captured struct **field** or enum **variant** (arena-linked): its name span, payload
## arity (`arity` — fields are 0; an enum variant `V(T, T)` is 2), and `next` (0 = end).
## `ts`/`tl` is the **type annotation span** `[ts, ts+tl)` — for a struct field `name : T`
## it is `T`'s ident span (sema resolves it to a `Ty`); for an enum variant it is the FIRST
## payload type span (0/0 = no payload), enough for the integer-payload checks the toy
## grammar uses (full per-payload enum type lists are deferred).
##
## STRUCT-WITH-ARRAY-FIELD tier: `wsize` is the field's SIZE IN WORDS — 1 for a
## scalar field `name : T`, and `N` for a fixed-array field `name : [T; N]` (a multi-word
## field). Lower lays struct fields out at CUMULATIVE word offsets (field `k` starts after the
## sum of the prior fields' `wsize`s), so a struct `{ buf : [u64; 8], len : u64 }` puts `len`
## at word offset 8, not 1; the struct's total size is the sum of all `wsize`s. A scalar-only
## struct has every `wsize == 1`, so the cumulative offset equals the declaration index — the
## pre-existing word-sized layout, byte-identical. For an enum variant `wsize` is unused (1).
## TYP-10 slice A: `wsize == 0` is the COMPUTED-LENGTH sentinel — a `[T; <expr>]` field whose
## length expression references a comptime VALUE parameter of a generic type-function
## (`[u64; N/64]` in `fn(comptime N : u64) -> type {…}`); the layout folds it per instantiation
## (`lower_layout::ct_arr_len` / `eff_field_wsize`), so a literal-length field is unchanged.
pub FieldDecl := struct { ns : usize, nl : usize, arity : usize, next : Option(ptr(mut FieldDecl)), ts : usize, tl : usize, wsize : usize }

## `FieldDecl`-list plumbing (§6 ptr-typing). `Decl.fields_head` / `FieldDecl.next` are
## `Option(ptr(mut FieldDecl))` — absence is `Option` (strict forms §1), never a null pointer. A walk reads a
## node through the `Some(q)` payload via `deref(fld_p(q))`:
##   mut f := d.fields_head
##   loop { match f { Some(fq) => { fd := deref(fld_p(fq)); …; f = fd.next }; None => { break } } }
pub fld_p := fn(p : ptr(mut FieldDecl)) -> ptr(mut FieldDecl) { p }
## The node a list position `h` names, for a walk whose caller has already established that the list
## cannot end here; an absent node is the located internal error `msg`, never a null dereference.
pub fld_at := fn(h : Option(ptr(mut FieldDecl)), msg : str) -> ptr(mut FieldDecl) {
  match h { Some(q) => { q }; None => { panic(msg) } }
}
## Does the field / variant list `h` hold at least one entry?
pub fld_any := fn(h : Option(ptr(mut FieldDecl))) -> bool {
  match h { Some(_q) => { true }; None => { false } }
}

## A function **parameter** (arena-linked): its source name span `[ns, ns+nl)`, its type
## annotation span `[ts, ts+tl)` (the `T` of `name : T` — sema resolves it to a `Ty` to
## type-check a call's argument against the parameter), and `next` (0 = end). The list is
## walked in declaration order, so parameter `i` is spilled from / passed in arg register `i`.
## AGGREGATE-PARAM tier: a struct/array param is passed BY REFERENCE (the caller
## passes the aggregate's word-0 address; the callee dereferences). For a struct param `p : P`,
## `ts`/`tl` is the struct TYPE name span `P` (lower resolves its layout) and `pmode` is 0.
## The PASSING MODE `pmode` (a u8, NOT a new word — repurposes the old `is_arr : bool` slot so
## `Param` stays at 8 words; growing it to 9 destabilizes the self-host fixpoint, see):
##   0 = an ordinary value parameter (`in`/default) — a scalar passed by value, or an aggregate
##       passed by reference (the aggregate-ness is decided by the TYPE, not `pmode`);
##   1 = an ARRAY parameter `a : [T; N]` (`ts`/`tl` is the ELEMENT type span `T`; lower resolves
##       the element layout/stride; `pps` holds the literal length `N`), or a TUPLE parameter
##       `t : (T0, …)` that shares the representation, with direction `in` (the default) — passed by
##       reference to a caller-owned copy (Functions §4.1), an immutable binding (Memory §3.1);
##   2 = an `out` / `in out` SCALAR parameter (the `out`/`in out` modifier was present and the
##       type is not an array): passed BY REFERENCE (the slot holds a POINTER to the caller's
##       scalar) so a write `r = v` in the callee is visible to the caller. For an aggregate `out`
##       param `pmode` is also 2, but bind_param's TYPE branches already pass it by reference and
##       ignore `pmode` (aggregate FIELD writes are caller-visible for free; a whole `p = v` is not
##       written back by any legacy emitter, so `lower_layout::refuse_inout_agg_whole_assign`
##       refuses it, #1633).
##   3 = a SLICE-VARIADIC parameter `name : ...T` (Functions §7.2) — the trailing rest WITH a
##       concrete element type `T` (`ts`/`tl` is the element type span). The call site gathers the
##       call's trailing args into one contiguous block + passes a `{ptr, len}` slice; `bind_param`
##       binds it as a by-reference `[T]` slice (`ek 5`, `is_ref`, `snl 1`), identical to a
##       `Slice(T)` param — so `for x in name` / `name[i]` / `name.len()` read it uniformly.
##   4 = the array-shaped parameter of `1` with direction `out` / `in out` (#1632): passed by
##       reference to the CALLER's place (Functions §2.1, §4.1), its elements written in place. Until
##       #1632 the parser folded every direction into `1`, so no reader could tell the two apart.
## Ask `param_is_array` / `param_array_by_place` below, never `pmode` against a number, for the
## array-shaped modes: the two values answer one question ("is this an array-shaped parameter")
## and a reader that compared with `1` alone would silently drop the `out` / `in out` one.
## For a POINTER param `p : ptr([mut] T)`, `ts`/`tl` is `ptr` (so sema/lower see a pointer) and
## `pps`/`ppl` is the POINTEE type span `T` (0/0 for a non-pointer) — lower uses it so a
## `match deref(p)` over a `ptr(Enum)` resolves the enum's variants (the arena-AST shape).
pub Param := struct { ns : usize, nl : usize, next : Option(ptr(mut Param)), ts : usize, tl : usize, pmode : u8, pps : usize, ppl : usize }

## `Param`-list plumbing (§6 ptr-typing, strict forms §1). `Decl.params_head` / `Param.next` are
## `Option(ptr(mut Param))` (`None` = end); `param_p` is the typed IDENTITY accessor applied to a `Some`
## payload (walks read `deref(param_p(q))`). See `fld_p` / `fld_any` / `fld_at` for the recipe.
pub param_p := fn(p : ptr(mut Param)) -> ptr(mut Param) { p }
## Is `pm` an `out` / `in out` parameter (`pmode` 2): bound to the caller's place by reference
## (Functions §2.1, §4.1)? The one spelling of that question; `pmode` stays a `u8` (`Param` is 8 words).
## An array-shaped `out` / `in out` parameter (`pmode` 4) answers false here: its question is
## `param_array_by_place`, because the readers of this one treat the slot as a scalar's or a named
## aggregate's place.
pub param_by_place := fn(pm : Param) -> bool { pm.pmode == 2 }
## Is `pm` an array-shaped parameter (a fixed array `[T; N]` or a tuple), whatever its direction
## (`pmode` 1 or 4)? `ts`/`tl` is then its element (first component) type and `pps` its literal
## length (0 for a tuple).
pub param_is_array := fn(pm : Param) -> bool { pm.pmode == 1 or pm.pmode == 4 }
## Is `pm` an array-shaped `out` / `in out` parameter (`pmode` 4), bound to the caller's place and
## written in place (Functions §2.1)? An `in` one (`pmode` 1) is an immutable copy.
pub param_array_by_place := fn(pm : Param) -> bool { pm.pmode == 4 }
## #1914 — does `pm` carry a §5.1 default (Functions §5.1)? Only an `in` value parameter (`pmode` 0) can,
## and the parser stores the default's `Expr` in `pps`, which a `ptr` parameter uses for its pointee span
## instead: so a non-zero `pps` on a non-`ptr` value parameter is the default.
pub param_has_default := fn(pm : Param, src : ptr(u8)) -> bool {
  pm.pmode == 0 and pm.pps != 0 and (src + pm.ts).str_at(pm.tl) != "ptr"
}
## #2422 — the defaults that read a name, as `driver::d_lift_defaults` finds them: the default's node, its
## parameter's node, the module that declares it, the call of the function made of it (none for some), whether it
## reads a parameter of its own signature, whether that signature has type parameters, and whether some call needs
## the function (`default_want`): one that no call needs is never declared. Keyed by the node's address, which is
## the arena's.
pub DefaultRow := struct { e : usize, pm : ptr(mut Param), ds : usize, dl : usize, call : Option(ptr(Expr)), reads : bool, generic : bool, wanted : bool }
DEFAULT_W : usize = 10
mut DEFAULT_BASE : rt::WTab = rt::WTab(0)
mut DEFAULT_CAP : rt::Words = rt::Words(0)
mut DEFAULT_N : usize = 0
## The rows by their keys: a table of row numbers + 1 with open addressing, at most half full.
mut DEFAULT_IX : rt::WTab = rt::WTab(0)
mut DEFAULT_IX_CAP : rt::Words = rt::Words(0)
mut DEFAULT_IX_N : usize = 0
## The functions made and not declared, two words each: the declaration's handle and its name. A row has those of
## the words `h0..h1`.
mut DEFAULT_HELD : rt::WTab = rt::WTab(0)
mut DEFAULT_HELD_CAP : rt::Words = rt::Words(0)
mut DEFAULT_HELD_N : usize = 0
## How many of them were there when the last row was made.
mut DEFAULT_HELD_ROW : usize = 0
## The rows wanted, in the order the calls were met; the first `DEFAULT_WANT_DONE` are declared.
mut DEFAULT_WANT : rt::WTab = rt::WTab(0)
mut DEFAULT_WANT_CAP : rt::Words = rt::Words(0)
mut DEFAULT_WANT_N : usize = 0
mut DEFAULT_WANT_DONE : usize = 0

default_word := fn(i : usize, f : usize) -> usize { rt::wtab_get(DEFAULT_BASE, rt::wtab_at(i, DEFAULT_W, f)) }
default_set := fn(i : usize, f : usize, x : usize) { rt::wtab_set(DEFAULT_BASE, rt::wtab_at(i, DEFAULT_W, f), x) }
## The place of `key` in the index of `n` places, or the free one where it belongs.
default_place := fn(key : usize, n : usize) -> usize {
  mut p := (key / 8) & (n - 1)
  loop {
    x := rt::wtab_get(DEFAULT_IX, rt::wtab_at(p, 1, 0))
    if x == 0 { break }
    if default_word(x - 1, 0) == key { break }
    p = (p + 1) & (n - 1)
  }
  p
}
default_index := fn() {
  mut n := DEFAULT_IX_N
  if n == 0 { n = 512 }
  while n < (DEFAULT_N + 1) * 2 { n = n * 2 }
  if n == DEFAULT_IX_N { return }
  ## a fresh mapping is all zero, so the grown index is filled again from the rows
  mut b := rt::WTab(0)
  mut c := rt::Words(0)
  rt::wtab_reserve(b, c, rt::Words(0), rt::wtab_words(n, 1))
  rt::wtab_free(DEFAULT_IX, DEFAULT_IX_CAP)
  DEFAULT_IX = b
  DEFAULT_IX_CAP = c
  DEFAULT_IX_N = n
  for i in 0..DEFAULT_N { rt::wtab_set(DEFAULT_IX, rt::wtab_at(default_place(default_word(i, 0), n), 1, 0), i + 1) }
}
## Keep the function declared at the handle `h` and named at `ns` for the row that `default_mark` makes next.
pub default_hold := fn(h : usize, ns : usize) {
  mut b := DEFAULT_HELD
  mut c := DEFAULT_HELD_CAP
  rt::wtab_reserve(b, c, rt::wtab_words(DEFAULT_HELD_N, 2), rt::wtab_words(DEFAULT_HELD_N + 1, 2))
  DEFAULT_HELD = b
  DEFAULT_HELD_CAP = c
  rt::wtab_set(DEFAULT_HELD, rt::wtab_at(DEFAULT_HELD_N, 2, 0), h)
  rt::wtab_set(DEFAULT_HELD, rt::wtab_at(DEFAULT_HELD_N, 2, 1), ns)
  DEFAULT_HELD_N = DEFAULT_HELD_N + 1
}
pub default_mark := fn(r : DefaultRow) {
  mut b := DEFAULT_BASE
  mut c := DEFAULT_CAP
  rt::wtab_reserve(b, c, rt::wtab_words(DEFAULT_N, DEFAULT_W), rt::wtab_words(DEFAULT_N + 1, DEFAULT_W))
  DEFAULT_BASE = b
  DEFAULT_CAP = c
  i := DEFAULT_N
  ## unchecked-ok: an arena-linked node kept as its address, which `default_row` turns back
  cw := match r.call { Some(q) => { unchecked bitcast(usize, q) }; None => { 0 } }
  default_set(i, 0, r.e)
  ## unchecked-ok: an arena-linked node kept as its address, which `default_row` turns back
  default_set(i, 1, unchecked bitcast(usize, r.pm))
  default_set(i, 2, r.ds)
  default_set(i, 3, r.dl)
  default_set(i, 4, cw)
  default_set(i, 5, if r.reads { 1 } else { 0 })
  default_set(i, 6, if r.generic { 1 } else { 0 })
  default_set(i, 7, if r.wanted { 1 } else { 0 })
  default_set(i, 8, DEFAULT_HELD_ROW)
  default_set(i, 9, DEFAULT_HELD_N)
  DEFAULT_HELD_ROW = DEFAULT_HELD_N
  default_index()
  rt::wtab_set(DEFAULT_IX, rt::wtab_at(default_place(r.e, DEFAULT_IX_N), 1, 0), i + 1)
  DEFAULT_N = i + 1
}
## The number + 1 of the row of `e`, or 0.
default_row_at := fn(e : ptr(Expr)) -> usize {
  if DEFAULT_N == 0 { return 0 }
  ## unchecked-ok: the node's address is the table's key
  rt::wtab_get(DEFAULT_IX, rt::wtab_at(default_place(unchecked bitcast(usize, e), DEFAULT_IX_N), 1, 0))
}
pub default_row := fn(e : ptr(Expr)) -> Option(DefaultRow) {
  at := default_row_at(e)
  if at == 0 { return Option(DefaultRow).None }
  i := at - 1
  cw := default_word(i, 4)
  mut call : Option(ptr(Expr)) = Option(ptr(Expr)).None
  ## unchecked-ok: the address of the arena-linked node that `default_mark` kept
  if cw != 0 { call = Option(ptr(Expr)).Some(unchecked bitcast(ptr(Expr), cw)) }
  ## unchecked-ok: the address of the arena-linked node that `default_mark` kept
  pm := unchecked bitcast(ptr(mut Param), default_word(i, 1))
  Option(DefaultRow).Some(DefaultRow(e = default_word(i, 0), pm = pm, ds = default_word(i, 2), dl = default_word(i, 3), call = call, reads = default_word(i, 5) != 0, generic = default_word(i, 6) != 0, wanted = default_word(i, 7) != 0))
}
## The call at `cs` omits the argument whose default is `e`, and needs the function made of it. Where that is refused,
## it is refused at this call.
pub default_want := fn(e : ptr(Expr), cs : usize) {
  at := default_row_at(e)
  if at == 0 { return }
  i := at - 1
  if default_word(i, 7) != 0 { return }
  default_set(i, 7, 1)
  for k in default_word(i, 8)..default_word(i, 9) { synth_origin_mark(rt::wtab_get(DEFAULT_HELD, rt::wtab_at(k, 2, 1)), cs) }
  mut b := DEFAULT_WANT
  mut c := DEFAULT_WANT_CAP
  rt::wtab_reserve(b, c, rt::wtab_words(DEFAULT_WANT_N, 1), rt::wtab_words(DEFAULT_WANT_N + 1, 1))
  DEFAULT_WANT = b
  DEFAULT_WANT_CAP = c
  rt::wtab_set(DEFAULT_WANT, rt::wtab_at(DEFAULT_WANT_N, 1, 0), i)
  DEFAULT_WANT_N = DEFAULT_WANT_N + 1
}
## Hand the functions wanted since the last call over to the program.
pub default_drain := fn(in out decls : rt::Vec) {
  while DEFAULT_WANT_DONE < DEFAULT_WANT_N {
    i := rt::wtab_get(DEFAULT_WANT, rt::wtab_at(DEFAULT_WANT_DONE, 1, 0))
    for k in default_word(i, 8)..default_word(i, 9) { rt::vec_push(decls, rt::wtab_get(DEFAULT_HELD, rt::wtab_at(k, 2, 0))) }
    DEFAULT_WANT_DONE = DEFAULT_WANT_DONE + 1
  }
}
## Was a function made of any default, in this program or one before it?
pub default_any_held := fn() -> bool { DEFAULT_HELD_N != 0 }
## #2422 — is the declaration named at `ns` such a function? Its result is a default, which a call passes to a
## parameter, so it is judged as an argument is and not as a written result.
pub fn_is_lifted_default := fn(src : ptr(u8), ns : usize, nl : usize) -> bool {
  nl > 6 and span_is_synthetic(ns) and (src + ns).str_at(6) == "__dflt"
}
pub param_any := fn(h : Option(ptr(mut Param))) -> bool { match h { Some(_q) => { true }; None => { false } } }
pub param_at := fn(h : Option(ptr(mut Param)), msg : str) -> ptr(mut Param) {
  match h { Some(q) => { q }; None => { panic(msg) } }
}
## Are `x` and `y` the SAME parameter list (both absent, or the same head node)?
pub param_same := fn(x : Option(ptr(mut Param)), y : Option(ptr(mut Param))) -> bool {
  mut r := false
  match x {
    Some(xp) => { match y { Some(yp) => { r = xp == yp }; None => {} } }
    None => { match y { Some(_yp) => {}; None => { r = true } } }
  }
  r
}

## A function-call **argument** (arena-linked): the argument expression + `next` (0 = end).
## Walked in declaration order — argument `i` is delivered in System V integer register `i`.
pub Arg := struct { e : ptr(Expr), next : Option(ptr(mut Arg)) }

## `Arg`-list plumbing (§6 ptr-typing). `Arg.next` and the arg-list HEADS in the `Expr::Call` /
## `StructLit` / `EnumLit` / `ArrayLit` enum payloads (call args / struct fields / enum payloads / array
## elements) are `Option(ptr(mut Arg))` (`None` = no args; `arg_p` applies to a `Some` payload). `arg_p` is
## the typed IDENTITY accessor — an arg read is `deref(arg_p(h))` / `deref(arg_p(h)).e` / `.next`, so the
## lean lower resolves the pointee STRUCT from `arg_p`'s return type (an `Arg` is read as a struct copy,
## never matched). The pass-plumbing params that thread an arg-head are `Option(ptr(mut Arg))` too.
pub arg_p := fn(p : ptr(mut Arg)) -> ptr(mut Arg) { p }
pub arg_any := fn(h : Option(ptr(mut Arg))) -> bool { match h { Some(_q) => { true }; None => { false } } }
pub arg_at := fn(h : Option(ptr(mut Arg)), msg : str) -> ptr(mut Arg) {
  match h { Some(q) => { q }; None => { panic(msg) } }
}

## A struct-literal **field initializer** `f = v` collected AT PARSE (arena-linked): the field
## NAME span `[fs, fs+fl)`, the value expr, and `next`. Used ONLY transiently inside the
## struct-literal parse to REORDER named field values into the struct's DECLARATION order (TYP-8
## — construction is BY NAME, not by source position). The reordered result is an ordinary `Arg` list
## stored on the `StructLit` node, so no other pass ever sees a `FInit` — it is parser-internal, and
## the emitted AST is byte-identical for an already-in-declaration-order literal (fixpoint-neutral).
## Absence is `Option` (strict forms §1): the list head is `None` for an empty literal and the last
## initializer's `next` is `None`.
pub FInit := struct { fs : usize, fl : usize, e : ptr(Expr), next : Option(ptr(mut FInit)) }
pub finit_p := fn(p : ptr(mut FInit)) -> ptr(mut FInit) { p }

## A function-body statement: a local binding / reassignment `name (:= | =) <expr>`
## (Assign: name span, value, next), a `while <cmp> { <stmts> }` loop (While: cond,
## body head, next), or a **struct field mutation** `var.field = <expr>` (FieldAssign:
## the base var's name span `[bns, bns+bnl)`, the field name span `[fns, fns+fnl)`, the
## value expr, and `next`). Lower resolves the base var to its struct frame base slot and
## `field` to its declaration-order index, then stores the value into that field's slot —
## the store dual of the `Field` READ expr. (Only `var.field = e` for a struct LOCAL is
## supported; a general place chain `a.b.c = e` or element assign `a[i].f = e` is deferred.)
##
## CONTROL FLOW STATEMENTS (statement-flow tier): an **early return**
## `return <cmp>` (Return: the value expr, next) — lower delivers it in `%rax` and jumps to
## the function epilogue; a statement-position **if/else** `if <cmp> { <stmts> } [ else
## { <stmts> } ]` (If: the condition expr, the then statement-list head, the else
## statement-list head — 0 = no else, next) — the branch bodies are STATEMENT LISTS (side
## effects), no value left; a statement-position **match** `match <cmp> { <pat> => { <stmts> }
## ; … }` (Match: the scrutinee expr, the arm-list head, next) — each arm BODY is a statement
## list (the `Arm.body_stmts` field), the dispatch is the discriminant/literal shape of the
## expression match but each arm runs side effects rather than yielding a value.
##
## A counted **for loop** `for <i> in <lo> .. <hi> { <stmts> }` (For: the loop-variable name
## span `[ns, ns+nl)`, the `lo` and `hi` bound expressions, the body statement-list head, and
## `next`). Lower desugars it to a counted while: bind `i := lo`, then `while i < hi { body ;
## i = i + 1 }` — `i` is an int local visible in the body. The bounds are half-open (`lo`
## inclusive, `hi` exclusive), matching the lexer's `..` range token (kind 31).
##
## `next` links the arena-linked sequence (0 = end).
pub Stmt := enum {
  Assign(usize, usize, ptr(Expr), Option(ptr(mut Stmt))),
  While(ptr(Expr), Option(ptr(mut Stmt)), Option(ptr(mut Stmt))),
  FieldAssign(usize, usize, usize, usize, ptr(Expr), Option(ptr(mut Stmt))),
  Return(ptr(Expr), Option(ptr(mut Stmt))),
  If(ptr(Expr), Option(ptr(mut Stmt)), Option(ptr(mut Stmt)), Option(ptr(mut Stmt))),
  Match(ptr(Expr), Option(ptr(mut Arm)), Option(ptr(mut Stmt))),
  For(usize, usize, ptr(Expr), ptr(Expr), Option(ptr(mut Stmt)), Option(ptr(mut Stmt))),
  ## POINTER tier: a store through a pointer `deref(p) = <expr>` — the `ptr` expression,
  ## the value expression, and `next`. Lower lowers the value, lowers the pointer, and stores
  ## the value `movq %val, (%ptr)`. The store dual of the `Deref` READ expression.
  DerefAssign(ptr(Expr), ptr(Expr), Option(ptr(mut Stmt))),
  ## ARRAY tier: an element write `a[i] = <expr>` — the base array expression, the index
  ## expression, the value expression, and `next`. Lower computes the element address
  ## `base + i * 8` (the index a RUNTIME value, SIB addressing) and stores the value. The
  ## store dual of the `Index` READ expression. (Only `arr[i] = e` for an array LOCAL base
  ## is supported; a nested place like `a[i].f = e` is deferred.)
  IndexAssign(ptr(Expr), ptr(Expr), ptr(Expr), Option(ptr(mut Stmt))),
  ## ARRAY-OF-AGGREGATE tier: an element-field write `a[i].f = <expr>` — the array base
  ## expression, the index expression, the field NAME span `[fs, fs+fl)`, the value expression,
  ## and `next`. Lower computes the element address (`emit_index_addr`), subtracts the field
  ## offset (`f * 8`, the down-growing convention), and stores the value. The store dual of the
  ## `Field(Index(...), f)` READ expression — for an array whose element type is a struct.
  IndexFieldAssign(ptr(Expr), ptr(Expr), usize, usize, ptr(Expr), Option(ptr(mut Stmt))),
  ## NESTED-FIELD tier: a store to a MULTI-level field place `o.i.v = <expr>` — the place is a nested
  ## `Field(Field(Var(o), i), v)` expression, then the value + `next`. Lower resolves the place's frame
  ## slot via `field_slot` (which walks the nested `Field` recursively) and stores. The store dual of a
  ## nested `Field` READ. (Single-level `o.f = e` stays the lighter `FieldAssign`.)
  FieldPathAssign(ptr(Expr), ptr(Expr), Option(ptr(mut Stmt))),
  ## CONTROL FLOW: an infinite `loop { <stmts> }` (Loop: the body statement-list head, next) —
  ## lower emits a back-edge with no guard; the only way out is a `break`. A `break` statement
  ## (Break: value, depth, next) exits an enclosing `loop`/`while`/`for` — lower jumps to that loop's
  ## done-label. `value` (0 = none) is the `break <expr>` loop-expression value (§7.2); `depth` is the
  ## LOOP-NESTING count to the target (0 = the nearest enclosing loop = a bare/`break`; N = a labeled
  ## `break name` whose target is N loops out — the parser resolves the `@label(name)` to a lexical
  ## nesting depth, §7.1). A `continue` statement (Continue: depth, next) skips to the next iteration of
  ## the target loop — lower jumps to that loop's CONTINUE target (a `while`'s guard, a `loop`'s top, or
  ## a `for`'s increment, so the index still advances); `depth` resolves `continue name` the same way.
  ## The depth-0 emit is byte-identical to the pre-label lowering (`src/`+`lib/` use only bare
  ## `break`/`continue` with no value → depth 0, value 0 → fixpoint-neutral).
  Loop(Option(ptr(mut Stmt)), Option(ptr(mut Stmt))),
  Break(ptr(Expr), usize, Option(ptr(mut Stmt))),
  Continue(usize, Option(ptr(mut Stmt))),
  ## A bare EXPRESSION statement `f(args)` / `mod::f(args)` / `expr?` — a call (or any
  ## expression) evaluated for its side effects, its result DISCARDED (ExprStmt: the expression,
  ## next). Distinguished from a trailing return expression by being followed by more of the
  ## body (the body parser treats the LAST expr before `}` as the return; anything earlier is an
  ## ExprStmt). Lower emits the expression and drops the result. The pervasive statement shape in
  ## the passes (`lexer::lex_all(lx, toks)`, `vec::push(out, d)`, `sb?`).
  ExprStmt(ptr(Expr), Option(ptr(mut Stmt))),
  ## COMPTIME control flow: `comptime if <cond> { then } else { else }` (CompIf: the condition
  ## expr, the then-statement-list head, the else-statement-list head (0 = none), next). The lean
  ## lower EVALUATES the condition at compile time and emits ONLY the taken branch's statements
  ## (arch/verify predicates: `target.arch == Arch.x86_64` → then, other arches / `verify.checked`
  ## → else). A condition it cannot fold at compile time (`match typeinfo(T)` — needs the typeinfo
  ## value) emits NEITHER branch (deferred to the full comptime evaluator). `comptime for` /
  ## `comptime match` are still consumed as no-ops by the parser (not represented here yet).
  CompIf(ptr(Expr), Option(ptr(mut Stmt)), Option(ptr(mut Stmt)), Option(ptr(mut Stmt))),
  ## COMPTIME iteration `comptime for <var> in typeinfo(T).fields { body }` (CompFor: the loop-var
  ## name span `[vs, vs+vl)`, `is_variants` (0 = `.fields`, 1 = `.variants`), the body-statement-list
  ## head, next). The lean lower UNROLLS it over the instance type's FieldDecl/variant list (in a
  ## monomorphized instance where T's concrete type is known): for each member it emits the body with
  ## the loop var bound, resolving `<var>.type` (the member's type, a comptime TYPE value) and
  ## `v.(<var>)` (`CompField` → the member access). A range-based `comptime for i in lo .. hi` (the
  ## array-length case) is NOT this node — the parser consumes it as a no-op (deferred).
  CompFor(usize, usize, u8, Option(ptr(mut Stmt)), Option(ptr(mut Stmt))),
  ## COMPTIME kind-dispatch `comptime match typeinfo(T) { Struct(_) => … Enum(_) => … _ => … }`
  ## (CompMatch: the scrutinee `typeinfo(T)`, the arm-list head, next). The lower EVALUATES T's KIND
  ## (struct/enum/array/scalar, in a mono instance) and emits ONLY the arm whose variant name matches
  ## (or the `_` arm). The sibling of `comptime if (match typeinfo(T) {…})`; derive's `eq`/`lt` use it.
  CompMatch(ptr(Expr), Option(ptr(mut Arm)), Option(ptr(mut Stmt))),
  ## COMPTIME RANGE iteration `comptime for <var> in <lo> .. <hi> { body }` (CompForRange: the loop-var
  ## name span `[vs, vs+vl)`, the `lo`/`hi` bound exprs (compile-time integer constants), the
  ## body-statement-list head, next). The lower UNROLLS it at compile time: for each `k` in `lo..hi` it
  ## emits the body with `<var>` bound to the COMPTIME CONSTANT `k` (a `Var` use of the loop var emits
  ## the immediate). The compile-time work is fully erased — no runtime loop. Distinct from the
  ## typeinfo `CompFor` (which iterates a type's members, not a numeric range).
  CompForRange(usize, usize, ptr(Expr), ptr(Expr), Option(ptr(mut Stmt)), Option(ptr(mut Stmt))),
  ## VERIFICATION-MODE block `unchecked { <stmts> }` (Grammar §130: `unchecked (expr | block)`; the
  ## STATEMENT form — the expression form is `Expr::Unchecked`). Lowers its body statement-list head with
  ## `verify.checked` FALSE (overflow/bounds guards comptime-absent), restoring the mode after. Carries
  ## the body-list head + `next`. `src/` uses only the EXPRESSION form (`unchecked { base + off }` in a
  ## value position), never this statement form, so it is dormant for the self-host build.
  Unchecked(Option(ptr(mut Stmt)), Option(ptr(mut Stmt))),
  ## AMBIENT-ALLOCATOR scope `alloc::with(A) { <stmts> }` (MEM-5 / Memory §5.2.1; Grammar §130
  ## `alloc-with-region`): establishes the allocator place `A` (an `Arena` value or `ptr(mut Arena)`) as
  ## the ambient allocator for the body. A call in the body that OMITS an allocator parameter (a
  ## `ptr(mut Arena)` param, Functions §5.5) has `ptr(A)`/`A` injected. Carries the allocator EXPR + the
  ## body-list head + `next`. `src/` uses explicit allocator args, never this scope → dormant.
  AllocWith(ptr(Expr), Option(ptr(mut Stmt)), Option(ptr(mut Stmt))),
}

## `Stmt`-list plumbing (§6 ptr-typing). Every `Stmt` variant's `next` (and the nested stmt-list heads
## — `While`/`For`/`Loop`/`CompFor` bodies, `If`/`CompIf` then/else) plus `Decl.body_stmts` /
## `Arm.body_stmts` are `Option(ptr(mut Stmt))` (`None` = end of list / empty list; `stmt_p` applies to a
## `Some` payload). `stmt_p` is the typed IDENTITY accessor: the dispatch reads
## `st := deref(stmt_p(Stmt, h))` then `match st { Stmt::… }`, and the leading `Stmt` type-arg lets the
## seed's `call_first_enum_span` bind `st` as an enum local (ek 3) so the match resolves — a plain
## `deref(<field-read local>)` would not. `T` is comptime-erased. The pass-plumbing params that thread a
## statement-list head are `Option(ptr(mut Stmt))` too; a single node stays `ptr(mut Stmt)`.
pub stmt_p := fn(T : type, p : ptr(mut Stmt)) -> ptr(mut Stmt) { p }
pub stmt_any := fn(h : Option(ptr(mut Stmt))) -> bool { match h { Some(_q) => { true }; None => { false } } }
pub stmt_at := fn(h : Option(ptr(mut Stmt)), msg : str) -> ptr(mut Stmt) {
  match h { Some(q) => { q }; None => { panic(msg) } }
}
## List identity: both lists are empty, or both start at the same node (the `Option` form of `h == g`).
pub stmt_same := fn(x : Option(ptr(mut Stmt)), y : Option(ptr(mut Stmt))) -> bool {
  mut r := false
  match x {
    Some(xp) => { match y { Some(yp) => { r = xp == yp }; None => {} } }
    None => { match y { Some(_yp) => {}; None => { r = true } } }
  }
  r
}
## The LAST statement of the chain beginning at node `h` (walks `next`); `h` itself when it has no successor.
pub stmt_last := fn(h : ptr(mut Stmt)) -> ptr(mut Stmt) {
  mut cur := h
  loop {
    nx : Option(ptr(mut Stmt)) = stmt_next(cur)
    match nx { Some(nq) => { cur = nq }; None => { break } }
  }
  cur
}
## The `next` link of a statement node, exhaustive over `Stmt`: a new variant must not silently truncate a
## chain walk at the first statement after it.
pub stmt_next := fn(h : ptr(mut Stmt)) -> Option(ptr(mut Stmt)) {
  st := deref(stmt_p(Stmt, h))
  match st {
    Stmt::Assign(ns, nl, v, nx) => { nx }
    Stmt::While(c, b, nx) => { nx }
    Stmt::FieldAssign(bns, bnl, fns, fnl, fv, nx) => { nx }
    Stmt::Return(rv, nx) => { nx }
    Stmt::If(c, th, el, nx) => { nx }
    Stmt::Match(sc, ah, nx) => { nx }
    Stmt::For(fns, fnl, flo, fhi, fb, nx) => { nx }
    Stmt::DerefAssign(p, v, nx) => { nx }
    Stmt::IndexAssign(b, i, v, nx) => { nx }
    Stmt::IndexFieldAssign(b, i, fs, fl, v, nx) => { nx }
    Stmt::FieldPathAssign(pl, pv, nx) => { nx }
    Stmt::Loop(b, nx) => { nx }
    Stmt::Break(bv, bd, nx) => { nx }
    Stmt::Continue(cd, nx) => { nx }
    Stmt::ExprStmt(e, nx) => { nx }
    Stmt::CompIf(c, th, el, nx) => { nx }
    Stmt::CompFor(vs, vl, iv, b, nx) => { nx }
    Stmt::CompMatch(sc, ah, nx) => { nx }
    Stmt::CompForRange(vs, vl, lo, hi, b, nx) => { nx }
    Stmt::Unchecked(b, nx) => { nx }
    Stmt::AllocWith(ae, b, nx) => { nx }
  }
}

## ── STRUCTURED-LABEL SOURCE SPANS ────────────────────────────────────────────────────────────────
## The control-flow AST intentionally stores only the resolved LOOP DEPTH on Break/Continue and keeps
## loop variants at their bootstrap-stable arities.  A formatter still needs the authored `@label(name)`
## and target NAME, so retain those source spans in a side table keyed by the node pointer.  This follows
## the FN-6 expression-callee site set below: no pass that only needs control-flow semantics sees a new
## enum field, while fmt can recover the exact spelling.  The key is updated on every parser/clone
## construction, including the unlabeled case, so an arena address reused by a second parse cannot retain
## stale metadata.  The table grows with the program (#801): an entry is three words (node, span start,
## span length) in an `rt` word table, so no source has more labels than it can hold.
pub LabelSpan := struct { s : usize, n : usize }
mut LABEL_BASE : rt::WTab = rt::WTab(0)
mut LABEL_CAP : rt::Words = rt::Words(0)
mut LABEL_N : usize = 0

label_mark := fn(k : usize, s : usize, n : usize) {
  if k == 0 { return }
  mut i : usize = 0
  while i < LABEL_N {
    if rt::wtab_get(LABEL_BASE, rt::wtab_at(i, 3, 0)) == k {
      rt::wtab_set(LABEL_BASE, rt::wtab_at(i, 3, 1), s)
      rt::wtab_set(LABEL_BASE, rt::wtab_at(i, 3, 2), n)
      return
    }
    i = i + 1
  }
  ## Unlabeled control-flow nodes need no table entry.  Still clear a matching old key above so a reused
  ## arena address cannot inherit a label from an earlier parse.
  if s == 0 or n == 0 { return }
  mut lb := LABEL_BASE
  mut lc := LABEL_CAP
  rt::wtab_reserve(lb, lc, rt::wtab_words(LABEL_N, 3), rt::wtab_words(LABEL_N + 1, 3))
  LABEL_BASE = lb
  LABEL_CAP = lc
  rt::wtab_set(LABEL_BASE, rt::wtab_at(LABEL_N, 3, 0), k)
  rt::wtab_set(LABEL_BASE, rt::wtab_at(LABEL_N, 3, 1), s)
  rt::wtab_set(LABEL_BASE, rt::wtab_at(LABEL_N, 3, 2), n)
  LABEL_N = LABEL_N + 1
}

label_lookup := fn(k : usize) -> LabelSpan {
  mut i : usize = 0
  while i < LABEL_N {
    if rt::wtab_get(LABEL_BASE, rt::wtab_at(i, 3, 0)) == k { return LabelSpan(s = rt::wtab_get(LABEL_BASE, rt::wtab_at(i, 3, 1)), n = rt::wtab_get(LABEL_BASE, rt::wtab_at(i, 3, 2))) }
    i = i + 1
  }
  LabelSpan(s = 0, n = 0)
}

pub stmt_label_mark := fn(p : ptr(mut Stmt), s : usize, n : usize) {
  label_mark(unchecked bitcast(usize, p), s, n)
}
pub stmt_label_span := fn(p : ptr(mut Stmt)) -> LabelSpan {
  label_written(label_lookup(unchecked bitcast(usize, p)))
}
pub expr_label_mark := fn(p : ptr(Expr), s : usize, n : usize) {
  label_mark(unchecked bitcast(usize, p), s, n)
}
pub expr_label_span := fn(p : ptr(Expr)) -> LabelSpan {
  label_written(label_lookup(unchecked bitcast(usize, p)))
}
## ── value-block marks (#1149) ──
## The parser builds a value block as a loop that ends on its first turn, with a `break` for its value
## (`parser::p_vbody`). Nothing in the tree tells those two nodes from the ones a source `loop` and
## `break` make, and `fmt` has to write the block back, so both carry a mark. Such a node never has a
## label, so the mark lives in the label table: a kind where the span's start is, and this length.
BLOCK_MARK_LEN : usize = 18446744073709551615
## Not a block's node; a `{ … }`; the loop around the branches of a value `if` / `match`.
pub BLOCK_NONE : usize = 0
pub BLOCK_PLAIN : usize = 1
pub BLOCK_BRANCHES : usize = 2
## The label a source loop or `break` / `continue` has: a block mark is none.
label_written := fn(l : LabelSpan) -> LabelSpan {
  if l.n == BLOCK_MARK_LEN { return LabelSpan(s = 0, n = 0) }
  l
}
block_kind := fn(l : LabelSpan) -> usize {
  if l.n == BLOCK_MARK_LEN { return l.s }
  BLOCK_NONE
}
pub expr_block_mark := fn(p : ptr(Expr), kind : usize) {
  ## unchecked-ok: a node's address is its key in the label table; it is never dereferenced from there.
  label_mark(unchecked bitcast(usize, p), kind, BLOCK_MARK_LEN)
}
pub expr_block_kind := fn(p : ptr(Expr)) -> usize {
  ## unchecked-ok: the node's address as the table's key, as above.
  block_kind(label_lookup(unchecked bitcast(usize, p)))
}
pub stmt_block_mark := fn(p : ptr(mut Stmt), kind : usize) {
  if kind == BLOCK_NONE { return }
  ## unchecked-ok: the node's address as the table's key, as above.
  label_mark(unchecked bitcast(usize, p), kind, BLOCK_MARK_LEN)
}
pub stmt_block_kind := fn(p : ptr(mut Stmt)) -> usize {
  ## unchecked-ok: the node's address as the table's key, as above.
  block_kind(label_lookup(unchecked bitcast(usize, p)))
}

## Where each `break` without a value stands in the source: its node has neither a value nor a span, and a
## refusal must name its line. Entries are two words (node, offset of the keyword) and are only appended.
## The newest entry of a node answers, so a node address a later parse uses again keeps no old offset.
mut BREAK_BASE : rt::WTab = rt::WTab(0)
mut BREAK_CAP : rt::Words = rt::Words(0)
mut BREAK_N : usize = 0
pub bare_break_mark := fn(p : ptr(mut Stmt), at : usize) {
  mut bb := BREAK_BASE
  mut bc := BREAK_CAP
  rt::wtab_reserve(bb, bc, rt::wtab_words(BREAK_N, 2), rt::wtab_words(BREAK_N + 1, 2))
  BREAK_BASE = bb
  BREAK_CAP = bc
  rt::wtab_set(bb, rt::wtab_at(BREAK_N, 2, 0), unchecked bitcast(usize, p))   ## unchecked-ok: the node's address is its key
  rt::wtab_set(bb, rt::wtab_at(BREAK_N, 2, 1), at)
  BREAK_N += 1
}
pub bare_break_at := fn(p : ptr(mut Stmt)) -> Option(usize) {
  key := unchecked bitcast(usize, p)   ## unchecked-ok: the node's address is its key
  mut i := BREAK_N
  while i > 0 {
    i -= 1
    if rt::wtab_get(BREAK_BASE, rt::wtab_at(i, 2, 0)) == key { return Option(usize).Some(rt::wtab_get(BREAK_BASE, rt::wtab_at(i, 2, 1))) }
  }
  Option(usize).None
}

## ── FN-6 EXPRESSION-CALLEE SITE SET ────────────────────────────────────────────────────────────────
## `Expr::Call` carries its callee as a NAME SPAN, not an expression, and its arity is a self-host
## BOOTSTRAP INVARIANT (170 `Expr::Call(cs, cl, n, ah)` match arms across parser/sema/driver/lower and
## the three non-x86 back ends — a fifth field is not reachable from one lane, and a NEW `Expr` variant
## would fall to the `_` arm of every generic walker, so a lambda in the arguments would never be
## LIFTED and a generic argument never MONOMORPHIZED).
##
## So a call through an EXPRESSION callee (`fs[0](10)`, `t.fs[0](41)`) is represented as an ORDINARY
## `Expr::Call` whose ARGUMENT 0 IS THE CALLEE EXPRESSION — exactly the shape the parser's UFCS desugar
## already builds for `recv.m(args)` (`Call(m, [recv, args…])`) — with the callee NAME SPAN borrowed
## from the callee expression's ROOT VARIABLE (`fs` in `fs[0]`, `t` in `t.fs[0]`). Borrowing a real,
## BOUND name is what keeps `check` happy without a sema change: the undefined-callee diagnostic
## exempts a callee that resolves to a local/param, and no `fn` declares that name so the arity check
## stays unresolved. Every generic AST walker then sees a normal call and recurses into ALL of its
## children, the callee included.
##
## This set is what tells the two apart in the LOWER, unambiguously and WITHOUT magic in the node: the
## parser records the call site's borrowed name-span START (`cs`) here. A source byte offset is UNIQUE
## per occurrence — the `fs` of `fs[0](10)` occurs once — so the key can never collide with an ordinary
## call's callee span, it survives AST CLONING for a generic instance (the clone copies `cs`), and it
## needs no new node field. The set grows with the program (#801): it is an `rt` word table, one word
## per site, so there is no count of expression-callee sites past which a program is refused.
mut ECALLEE_BASE : rt::WTab = rt::WTab(0)
mut ECALLEE_CAP : rt::Words = rt::Words(0)
mut ECALLEE_N : usize = 0

## Record the call site whose callee NAME SPAN starts at `k` as an EXPRESSION-callee call. Idempotent —
## the driver parses the package more than once (the enum pre-scan pass discards its AST), and the same
## site then re-registers with the same key.
pub ecallee_mark := fn(k : usize) {
  mut i : usize = 0
  while i < ECALLEE_N {
    if rt::wtab_get(ECALLEE_BASE, rt::wtab_at(i, 1, 0)) == k { return }
    i = i + 1
  }
  mut eb := ECALLEE_BASE
  mut ec := ECALLEE_CAP
  rt::wtab_reserve(eb, ec, rt::wtab_words(ECALLEE_N, 1), rt::wtab_words(ECALLEE_N + 1, 1))
  ECALLEE_BASE = eb
  ECALLEE_CAP = ec
  rt::wtab_set(ECALLEE_BASE, rt::wtab_at(ECALLEE_N, 1, 0), k)
  ECALLEE_N = ECALLEE_N + 1
}

## Is the call whose callee NAME SPAN starts at `k` an EXPRESSION-callee call (argument 0 IS the callee)?
pub ecallee_is := fn(k : usize) -> bool {
  mut i : usize = 0
  while i < ECALLEE_N {
    if rt::wtab_get(ECALLEE_BASE, rt::wtab_at(i, 1, 0)) == k { return true }
    i = i + 1
  }
  false
}

## ── IDENTITY-CLASS `bitcast` NODES (#529) ─────────────────────────────────────────────────────────
## A `bitcast` whose target asks nothing of the lowerers beyond the value itself — a word-sized bare
## scalar (`usize`, `i64`, …), `str`, `type`, or a `ptr(…)` over one of those — used to be ERASED by
## `p_factor`: it returned the operand, so the target the author wrote left no trace in the tree.
## Every back end depends on that shape (the compiler's own ~1 800 bitcasts ride it), but the
## CHECKER cannot: Types §4.3 gives `bitcast(T, v)` the type `T`, and with the node gone
## `unchecked bitcast(usize, p)` was typed as `p`'s pointer — so the implicit `usize <-> ptr(T)`
## seam (#529) could never be removed from `kind_compat`, and its census counted explicit casts.
##
## So the parser now KEEPS an `Expr::Bitcast(v, <full target span>)` node for this class too, and
## records it here. `sema` sees the target; the lowerers still see exactly the erased tree, because
## every emit entry first calls `bitcast_identity_erase`, which rewrites each recorded node IN PLACE
## into a copy of its operand. That is the old erasure, moved from parse time to the parse→lower
## boundary: the parent keeps pointing at the same address and now finds the operand there.
##
## Entries are (node address, target start, target length). They are recorded in creation order, so
## `bitcast(A, bitcast(B, v))` erases the inner node before the outer copies it — the outer ends as
## `v`, as the parse-time erasure left it. An entry is applied only if the node there is STILL a
## `Bitcast` with the recorded target span and lies inside the arena being lowered, so an entry left
## behind by a rewound arena (`bitcast_identity_reset` is called at every AST-arena rewind as well)
## cannot rewrite anything else. A control label recorded on the operand node follows it to the copy.
##
## The table is an `rt` word table (its own anonymous mapping), three words per entry, grown by
## `rt::wtab_reserve` as entries arrive (#801) — it used to stop at 1 Mi entries. It is never bumped
## out of a compile arena, because the compiler's own output must not move with an instrument of the
## parser. `BCI_CAP` counts words.
mut BCI_BASE : rt::WTab = rt::WTab(0)
mut BCI_LEN : usize = 0
mut BCI_CAP : rt::Words = rt::Words(0)


## Record the identity-class `Bitcast` node at `p`, written with the target `src[s .. s+n]`.
pub bitcast_identity_record := fn(p : ptr(Expr), s : usize, n : usize) {
  mut bb := BCI_BASE
  mut bc := BCI_CAP
  rt::wtab_reserve(bb, bc, rt::wtab_words(BCI_LEN, 3), rt::wtab_words(BCI_LEN + 1, 3))
  BCI_BASE = bb
  BCI_CAP = bc
  rt::wtab_set(BCI_BASE, rt::wtab_at(BCI_LEN, 3, 0), unchecked bitcast(usize, p))
  rt::wtab_set(BCI_BASE, rt::wtab_at(BCI_LEN, 3, 1), s)
  rt::wtab_set(BCI_BASE, rt::wtab_at(BCI_LEN, 3, 2), n)
  BCI_LEN = BCI_LEN + 1
}

## Is the node at `p` a recorded identity-class bitcast with target span `[s, s+n)`? `clone_expr`
## asks, so a cloned node keeps its class. A backward scan: clones are rare and the table short.
pub bitcast_identity_has := fn(p : ptr(Expr), s : usize, n : usize) -> bool {
  k := unchecked bitcast(usize, p)
  mut i := BCI_LEN
  while i > 0 {
    i = i - 1
    if rt::wtab_get(BCI_BASE, rt::wtab_at(i, 3, 0)) == k and rt::wtab_get(BCI_BASE, rt::wtab_at(i, 3, 1)) == s and rt::wtab_get(BCI_BASE, rt::wtab_at(i, 3, 2)) == n { return true }
  }
  false
}

## Forget every entry, recorded or erased. Called wherever the driver rewinds the AST arena for a
## re-parse.
pub bitcast_identity_reset := fn() {
  BCI_LEN = 0
  BCE_LEN = 0
}

## The ERASED set (#1781): every node `bitcast_identity_erase` rewrote, four words each (node address,
## operand address, target start, target length). The shared IR builder must read the tree `sema` typed:
## sema keys the node's type by its address and records the bitcast's TARGET there, so the operand's
## copy found at that address is a value whose own vreg disagrees with its record (`sema-gap disagree`),
## and the emit path refused every function holding one while `alatyr ir`, which never erases, built it.
## So `ir::select_input` puts the nodes back for the build (`bitcast_identity_unerase`) and rewrites them
## again after it (`bitcast_identity_reerase`); every legacy lowerer still reads only the erased tree
## (#529). A control label the erasure copied onto a node stays on it while it is put back: the builder
## asks a label of a loop only, never of a `Bitcast`.
mut BCE_BASE : rt::WTab = rt::WTab(0)
mut BCE_LEN : usize = 0
mut BCE_CAP : rt::Words = rt::Words(0)

## Note that the node at `k` was rewritten into a copy of the operand at `op`, target `[s, s+n)`.
bce_note := fn(k : usize, op : usize, s : usize, n : usize) {
  mut bb := BCE_BASE
  mut bc := BCE_CAP
  rt::wtab_reserve(bb, bc, rt::wtab_words(BCE_LEN, 4), rt::wtab_words(BCE_LEN + 1, 4))
  BCE_BASE = bb
  BCE_CAP = bc
  rt::wtab_set(BCE_BASE, rt::wtab_at(BCE_LEN, 4, 0), k)
  rt::wtab_set(BCE_BASE, rt::wtab_at(BCE_LEN, 4, 1), op)
  rt::wtab_set(BCE_BASE, rt::wtab_at(BCE_LEN, 4, 2), s)
  rt::wtab_set(BCE_BASE, rt::wtab_at(BCE_LEN, 4, 3), n)
  BCE_LEN = BCE_LEN + 1
}
## Word `w` of the 64-byte node slot at address `k` (`parser::newnode` allocates every `Expr` in one).
bci_slot_word := fn(k : usize, w : usize) -> ptr(mut usize) {
  ## unchecked-ok: `k` is the address of a live 64-byte `Expr` slot of the arena being lowered.
  unchecked bitcast(ptr(mut usize), k + w * 8)
}
## Copy the whole slot at `from` over the slot at `to`, word by word (the erasure's own form, #790).
bci_copy_slot := fn(to : usize, from : usize) {
  mut w : usize = 0
  while w < 8 {
    deref(bci_slot_word(to, w)) = deref(bci_slot_word(from, w))
    w = w + 1
  }
}
## Whether the slots at `x` and `y` hold the same eight words.
bci_same_slot := fn(x : usize, y : usize) -> bool {
  mut w : usize = 0
  while w < 8 {
    if deref(bci_slot_word(x, w)) != deref(bci_slot_word(y, w)) { return false }
    w = w + 1
  }
  true
}
## Put every erased node back as the `Bitcast` it was, last erased first: an outer node of
## `bitcast(A, bitcast(B, v))` is a copy of its inner node only while that one is still erased. A node
## that no longer holds its operand's copy (rewritten since) is left alone, and the builder refuses it as
## before.
pub bitcast_identity_unerase := fn() {
  mut i := BCE_LEN
  while i > 0 {
    i = i - 1
    k := rt::wtab_get(BCE_BASE, rt::wtab_at(i, 4, 0))
    op := rt::wtab_get(BCE_BASE, rt::wtab_at(i, 4, 1))
    if bci_same_slot(k, op) {
      ## unchecked-ok: `k` and `op` are the addresses of the live `Expr` nodes the erasure noted.
      np := unchecked bitcast(ptr(mut Expr), k)
      ## unchecked-ok: as above.
      ip := unchecked bitcast(ptr(Expr), op)
      deref(np) = Expr.Bitcast(ip, rt::wtab_get(BCE_BASE, rt::wtab_at(i, 4, 2)), rt::wtab_get(BCE_BASE, rt::wtab_at(i, 4, 3)))
    }
  }
}
## Rewrite again, first erased first, every noted node that is the `Bitcast` `bitcast_identity_unerase`
## put back (its operand and target unchanged).
pub bitcast_identity_reerase := fn() {
  mut i : usize = 0
  while i < BCE_LEN {
    k := rt::wtab_get(BCE_BASE, rt::wtab_at(i, 4, 0))
    op := rt::wtab_get(BCE_BASE, rt::wtab_at(i, 4, 1))
    ## unchecked-ok: `k` is the address of a live `Expr` node the erasure noted.
    np := unchecked bitcast(ptr(Expr), k)
    oo : Option(ptr(Expr)) = bci_operand(np, rt::wtab_get(BCE_BASE, rt::wtab_at(i, 4, 2)), rt::wtab_get(BCE_BASE, rt::wtab_at(i, 4, 3)))
    match oo {
      ## unchecked-ok: the operand's address is compared with the noted one, never dereferenced here.
      Some(q) => { if unchecked bitcast(usize, q) == op { bci_copy_slot(k, op) } }
      None => {}
    }
    i = i + 1
  }
}

## ── UNARY-NEGATION ZERO SET (#1154) ─────────────────────────────────────────────────────────────────
## The parser builds unary `-x` as `Bin(17, Num(0, 0, 0), x)`, the same AST shape as a WRITTEN `0 - x`.
## They are different operations (Concurrency §6.5, v1.6.0): the binary unsigned `-` is borrow-checked,
## while the unsigned negation has no overflow member (§6.3). Telling them apart from the literal (its
## value, its empty span) is a shape, and a zero the compiler folds or substitutes has that shape too.
## So the parser records the address of the zero it SYNTHESIZES for a negation here, and that record
## is the one fact `ir::zero_left_no_overflow` reads. `Expr::Bin` keeps its bootstrap arity (the same
## reason as the FN-6 set above).
##
## A clone of a negation marks its cloned zero (`parser::clone_expr`). The driver forgets the set at
## every AST-arena rewind (`neg_zero_reset`, beside `bitcast_identity_reset`), and a lookup also asks
## that the node is still a zero `Num` with no source span. A stale or missing entry therefore makes a
## negation look written, which gives it a guard it does not need (a trap), and never the reverse.
## One word per entry in an `rt` word table, grown with the program (#801).
mut NEGZ_BASE : rt::WTab = rt::WTab(0)
mut NEGZ_CAP : rt::Words = rt::Words(0)
mut NEGZ_N : usize = 0

## Record `p` as the zero the parser synthesized for a unary negation.
pub neg_zero_mark := fn(p : ptr(Expr)) {
  ## unchecked-ok: a node's address is the set's key; it is compared, never dereferenced from here.
  k := unchecked bitcast(usize, p)
  if neg_zero_has(k) { return }
  mut nb := NEGZ_BASE
  mut nc := NEGZ_CAP
  rt::wtab_reserve(nb, nc, rt::wtab_words(NEGZ_N, 1), rt::wtab_words(NEGZ_N + 1, 1))
  NEGZ_BASE = nb
  NEGZ_CAP = nc
  rt::wtab_set(NEGZ_BASE, rt::wtab_at(NEGZ_N, 1, 0), k)
  NEGZ_N = NEGZ_N + 1
}
neg_zero_has := fn(k : usize) -> bool {
  mut i : usize = 0
  while i < NEGZ_N {
    if rt::wtab_get(NEGZ_BASE, rt::wtab_at(i, 1, 0)) == k { return true }
    i = i + 1
  }
  false
}
## Is `p` the zero of a unary negation `-x`, as opposed to a `0` the source wrote or the compiler made?
pub neg_zero_is := fn(p : ptr(Expr)) -> bool {
  mut zero := false
  match deref(p) {
    Expr::Num(v, s, n) => { zero = v == 0 and s == 0 and n == 0 }
    Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit
      | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit
      | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked
      | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => {}
  }
  ## unchecked-ok: the node's address is the set's key, as in `neg_zero_mark`.
  zero and neg_zero_has(unchecked bitcast(usize, p))
}
## Forget every entry, and every `char` literal below. Called wherever the driver rewinds the AST arena for a
## re-parse.
pub neg_zero_reset := fn() {
  NEGZ_N = 0
  CHARL_N = 0
}

## ── CHAR LITERAL SET (#2502) ────────────────────────────────────────────────────────────────────────
## The parser builds a `char` literal as `Num(codepoint, 0, 0)`, and a number the compiler makes (a folded
## constant, a range variable's value, a tuple index) has that shape too. The parser records the address of
## each literal here, as the zero of a negation above, and `parser::clone_expr` records its copy. Forgotten at
## every AST-arena rewind with that set (`neg_zero_reset`). A missing entry makes a `char` literal read as
## the number that holds it. One word per entry in an `rt` word table, grown with the program (#801).
mut CHARL_BASE : rt::WTab = rt::WTab(0)
mut CHARL_CAP : rt::Words = rt::Words(0)
mut CHARL_N : usize = 0

## Record `p` as a `char` literal the source wrote.
pub char_lit_mark := fn(p : ptr(Expr)) {
  mut nb := CHARL_BASE
  mut nc := CHARL_CAP
  rt::wtab_reserve(nb, nc, rt::wtab_words(CHARL_N, 1), rt::wtab_words(CHARL_N + 1, 1))
  CHARL_BASE = nb
  CHARL_CAP = nc
  ## unchecked-ok: a node's address is the set's key; it is compared, never dereferenced from here.
  rt::wtab_set(CHARL_BASE, rt::wtab_at(CHARL_N, 1, 0), unchecked bitcast(usize, p))
  CHARL_N = CHARL_N + 1
}
## Is `p` a `char` literal the source wrote, as opposed to a number, written or made by the compiler?
pub char_lit_is := fn(p : ptr(Expr)) -> bool {
  mut bare := false
  match deref(p) {
    Expr::Num(v, s, n) => { bare = v >= 0 and s == 0 and n == 0 }
    Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit
      | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit
      | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked
      | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => {}
  }
  if not bare { return false }
  ## unchecked-ok: the node's address is the set's key, as in `char_lit_mark`.
  k := unchecked bitcast(usize, p)
  mut i : usize = 0
  while i < CHARL_N {
    if rt::wtab_get(CHARL_BASE, rt::wtab_at(i, 1, 0)) == k { return true }
    i = i + 1
  }
  false
}

## ── NAMED COMPONENTS OF A MANIFEST `Machine` (#1142) ────────────────────────────────────────────────
## `Machine.Linux(arch = Arch.x86_64)` in a manifest's `Package` value (Manifest appendix §3.1). `Arg`
## holds a value and no name, so the parser records the name each such argument was written with here, by
## the argument's address, and `fmt` writes it back; without it `fmt` would turn the constructor into the
## positional form, which binds other components. Nothing else reads the record: `cli.al` reads the
## manifest's text. Forgotten at every AST-arena rewind, as the set above is.
## Three words per entry: the `Arg`'s address, the name's start and its length.
pub ArgName := struct { s : usize, n : usize }
mut ARGN_BASE : rt::WTab = rt::WTab(0)
mut ARGN_CAP : rt::Words = rt::Words(0)
mut ARGN_N : usize = 0

## Record that the argument `p` was written `name = value`, the name at `[s, s+n)`.
pub arg_name_mark := fn(p : ptr(mut Arg), s : usize, n : usize) {
  mut nb := ARGN_BASE
  mut nc := ARGN_CAP
  rt::wtab_reserve(nb, nc, rt::wtab_words(ARGN_N, 3), rt::wtab_words(ARGN_N + 1, 3))
  ARGN_BASE = nb
  ARGN_CAP = nc
  ## unchecked-ok: a node's address is the record's key; it is compared, never dereferenced from here.
  rt::wtab_set(ARGN_BASE, rt::wtab_at(ARGN_N, 3, 0), unchecked bitcast(usize, p))
  rt::wtab_set(ARGN_BASE, rt::wtab_at(ARGN_N, 3, 1), s)
  rt::wtab_set(ARGN_BASE, rt::wtab_at(ARGN_N, 3, 2), n)
  ARGN_N = ARGN_N + 1
}
## The name the argument `p` was written with; an empty span when it is positional.
pub arg_name_of := fn(p : ptr(mut Arg)) -> ArgName {
  ## unchecked-ok: the node's address is the record's key, as in `arg_name_mark`.
  k := unchecked bitcast(usize, p)
  mut i : usize = 0
  while i < ARGN_N {
    if rt::wtab_get(ARGN_BASE, rt::wtab_at(i, 3, 0)) == k {
      return ArgName(s = rt::wtab_get(ARGN_BASE, rt::wtab_at(i, 3, 1)), n = rt::wtab_get(ARGN_BASE, rt::wtab_at(i, 3, 2)))
    }
    i = i + 1
  }
  ArgName(s = 0, n = 0)
}
## Forget every entry. Called wherever the driver rewinds the AST arena for a re-parse.
pub arg_name_reset := fn() { ARGN_N = 0 }

## The operand of the `Bitcast` node at `p` whose target span is exactly `[s, s+n)`, if `p` is one.
## A standalone single-match helper: a `match deref(e)` in its own fn dispatches reliably under the
## seed, unlike an arm added to a big payload match.
bci_operand := fn(p : ptr(Expr), s : usize, n : usize) -> Option(ptr(Expr)) {
  mut r : Option(ptr(Expr)) = Option(ptr(Expr)).None
  match deref(p) {
    Expr::Bitcast(inner, ts, tl) => { if ts == s and tl == n { r = Option(ptr(Expr)).Some(inner) } }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call
      | Expr::StructLit | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit
      | Expr::ArrayLit | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField
      | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Loop => {}
  }
  r
}

## Rewrite every recorded identity-class node inside `[lo, hi)` into a copy of its operand, in
## creation order, note it in the erased set, then forget the table. Idempotent: a second call finds
## nothing to do.
pub bitcast_identity_erase := fn(lo : usize, hi : usize) {
  mut i : usize = 0
  while i < BCI_LEN {
    k := rt::wtab_get(BCI_BASE, rt::wtab_at(i, 3, 0))
    if k >= lo and k < hi {
      np := unchecked bitcast(ptr(mut Expr), k)
      ts := rt::wtab_get(BCI_BASE, rt::wtab_at(i, 3, 1))
      tl := rt::wtab_get(BCI_BASE, rt::wtab_at(i, 3, 2))
      io : Option(ptr(Expr)) = bci_operand(np, ts, tl)
      match io {
        Some(inner) => {
          ## Copy the operand's whole 64-byte node slot word by word (`parser::newnode` allocates every
          ## `Expr` in a 64-byte slot). A whole-enum `deref(np) = deref(inner)` is what this means, but
          ## the compiler did not copy an enum through two derefs at all — neither the tag nor the
          ## payload (#790; measured, the copy left a `Var` whose name span pointed nowhere, and the x86
          ## lowerer faulted hashing it). The tree is fixed and seed 0.2.7 handles it (its registry row
          ## retired), so this word-by-word copy may become `deref(np) = deref(inner)` in a change of
          ## its own.
          ## unchecked-ok: the operand's address keys the erased set and names the slot to copy.
          op := unchecked bitcast(usize, inner)
          bci_copy_slot(k, op)
          bce_note(k, op, ts, tl)
          ls := expr_label_span(inner)
          if ls.n != 0 { expr_label_mark(np, ls.s, ls.n) }
        }
        None => {}
      }
    }
    i = i + 1
  }
  BCI_LEN = 0
}

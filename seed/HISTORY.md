# seed/HISTORY.md — the promotion journal of `seed/alatyr`

Every promotion of the bootstrap seed, with its stage hashes and the reading of its delta. The
**current** seed is described by the CURRENT SEED block of `seed/VERSION`, which `scripts/fixpoint.sh`
checks against the tree; this file is how it got there. It moved here verbatim from `seed/VERSION`
(#1130), so that file stays short.

**Append-only.** Never rewrite an entry to make an old hash resolve. `scripts/land.sh` refuses a PR
that deletes or changes a line of this file. A promotion appends its entry at the end.

## How to read the old entries

The entries in the block below are kept exactly as they stood in `seed/VERSION`, `#` prefixes and
all. They have two opposite orderings:

- From the 2026-08-19 entry down to 2026-07-03 they are **reverse**-chronological. They predate this
  repository; 41 of them have no commit here, because development happened outside git until the
  2026-08-24 import.
- The entries appended since the import are **forward**-chronological, at the end of the block.

So the newest entry is the last one. New entries go after the block, as their own sections.

The original reading note, verbatim:

```text
# ─── HOW TO READ THIS FILE ────────────────────────────────────────────────────────────────────────
#
# It has two opposite orderings, for a historical reason that cannot be tidied away: the entries are
# APPEND-ONLY, so reordering 1190 lines to make the presentation uniform would rewrite the record.
#
#   * The entries BELOW, from the 2026-08-19 one down to 2026-07-03, are REVERSE-chronological: the
#     top of that run is its newest. They predate this repository — 41 of them have no commit here at
#     all, because development happened outside git until the 2026-08-24 import.
#   * The entries appended SINCE the import are FORWARD-chronological, at the END of the file. The
#     newest entry in the whole file is therefore the LAST one, not the first.
#
# Consequence, and the reason for the block below: someone opening this file to learn which compiler
# `seed/alatyr` currently IS reads the topmost entry and takes away the hash of the 2026-08-19
# promotion. That is not the seed in the tree. Read CURRENT SEED and nothing else for the present
# state; read the entries for how it got here.
#
```

## Entries up to seed 0.2.17

```text
#
# Self-promoted 2026-08-19 — nested enum and Slice(T) payload construction now preserves the complete
# word layout through Result/Option return, local, match, and call boundaries; the remaining nested
# Option/Result call/variable payload forms stay fail-loud. The frozen Rust ancestor at
# 338c5001d6a5e844069ff9e8ea93811b273bc4b7 cannot parse the current canonical src/ (compact match-arm
# syntax), so the validated Stage1 was promoted as the bootstrap seed after Stage1 == Stage2 reached
# 877166 GAS lines; seed/alatyr SHA-256: 900f6e0381a2df58faa8b42f41ba26e2c1d818cdb1332a78b68556bb4e4d0ea1.
#
# Self-promoted 2026-08-17 — production reachability now carries the caller module through bare-call
# marking and resolves qualified edges by module head, preventing a retained `std::os::sys_mmap` from
# keeping a test-only same-basename `main::sys_mmap`. The frozen Rust ancestor cannot parse the current
# canonical `src/`, so Stage1 was promoted as the bootstrap seed after the fixpoint reached 838109 GAS
# lines; seed/alatyr SHA-256: 0951cfc5fb13f1a1184382599d8610e3f48a426e97d9ba84f76345c5f5c60aa5.
#
# Self-promoted 2026-08-17 — the frozen Rust ancestor at
# 338c5001d6a5e844069ff9e8ea93811b273bc4b7 cannot parse the current canonical `src/` snapshot
# (modern parameter syntax at parser offsets [2228..2229] and [2827..2828]). Stage1 was therefore promoted as the
# bootstrap seed after `scripts/fixpoint.sh` verified seed == Stage1 == Stage2 at 835853 GAS lines;
# seed/alatyr SHA-256: 3d6277594487d3043124c4e9a32b289a05f464486f438b5dbdae34944b7815cb.
#
# Reseeded 2026-08-16b (self-promote) — `unchecked (expr)` erased an operand's unsignedness.
# `infer_local_scalar_type` had arms for Var/Call/Field/Bin/Index but NONE for Unchecked, and
# `is_unsigned_expr` could see through neither `unchecked (...)` nor an arithmetic Bin with both operands
# proven — so `s := unchecked (w + d)` then `s < w` compiled a SIGNED compare and answered FALSE for a
# high-bit u64. The peel is filtered to UNSIGNED types only: the parser ERASES a scalar bitcast, so an
# unfiltered peel read `unchecked bitcast(usize, n)` as bare `n`, recorded isize, and flipped `c / d`
# from divq to idivq. Delta audited: exactly 20 hunks, every one a signed->unsigned setcc (7 setg->seta,
# 9 setl->setb, 4 setle->setbe) and NOTHING else — no divq/idivq and no overflow-guard direction moved.
# None compares against 0, so no `x >= 0` became always-true and no `x < 0` always-false; all 20 are
# genuinely-unsigned comparisons in the compiler's own source (rt::bump's arena bound, the four
# node_alloc's, array_elem_span, peephole_range, abi_c_arg_disp, the vac_* ABI helpers, d_limit_reject,
# check_files, fmt::emit_fmt_params) that were latently compare-as-signed. Stage1 == Stage2 == Stage3
# byte-identical GAS at 792638 lines; seed/Stage1 SHA-256: 34808299d742d341c61e1bf267510aab8e872e9c912334cdfdbbba9a6f19739b.
#
# Reseeded 2026-08-16 (self-promote) — an ORDERING compare between an UNSIGNED value and an integer
# LITERAL was lowered SIGNED on all four backends (a literal carries no type span, so the "both operands
# provably unsigned" guard could never prove that side): 19 silent miscompiles per backend, identically.
# The rule governs src/ + lib/ too, so the tree's own emission changes at 263 sites — 98 setg->seta,
# 96 setge->setae, 52 setl->setb, 15 setle->setbe, 2 jle/jg->jbe/ja, and NOTHING else. Delta audited: 63
# of them compare against literal 0 and every one is setg->seta (`x > 0` on a length/count); there is no
# `x >= 0` (which unsigned makes always-true) and no `x < 0` (always-false), so no site changed meaning —
# all 263 were latently wrong and are now right. Stage1 == Stage2 == Stage3 byte-identical GAS at 779994
# lines; seed/Stage1 SHA-256: ea349ece0229fe2c286caa0fc02a9ee73e25a33d893e79cf656408883dda0a0e.
#
# Reseeded 2026-08-08 (self-promote) — Types §9.4 definite-assignment branch joins and divergence filtering.
# The frozen Rust ancestor cannot parse the current self-host source snapshot (pre-existing compact match-arm
# forms), so the validated Stage1 binary was promoted per ROADMAP.md's documented self-promote discipline.
# Stage1/seed SHA-256: 51a2abe4eac994301c2d16d8c7284a82f83854576369b382acc36c5e3a3ab4ae.
#
# Reseeded 2026-07-31 (self-promote) — CHECKED `/` and `%` on the register-allocated scalar-leaf IR path.
# The predicate `is_scalar_leaf_shape` previously required `unchecked` for `/`/`%` (the div-by-zero /
# signed INT_MIN-overflow guards were thought unmodeled). On x86 those checked traps are the HARDWARE #DE
# (SIGFPE → exit 136 ≥ 128, an I11 trap) raised by the plain `divq`/`idivq` — exactly what the reference
# text path emits for a checked division (no software guard exists there to reproduce). So the IR's div
# lowering (ir_lower_bin op 19/29 → op 11 `xorq %rdx,%rdx; divq` / op 12 `cqto; idivq`) ALREADY matches the
# reference for both modes; the `unch` gate in ir_check_expr was simply dropped. VERIFIED: `ra_checked_div`
# (a scalar-leaf `(a/b)+(a%b)`) = 42 register-allocated (disasm: div with register operands, zero frame
# reloads), `ra_checked_div_trap` (÷0) = 136 (I11 trap on the allocated path). NON-neutral (a self-build fn
# now register-allocates a checked div → 45 fewer GAS lines, 542544→542499), so self-promoted: seed(old) ->
# Stage1 != seed, Stage1 == Stage2 == Stage3 byte-identical (deterministic); post-reseed seed==Stage1==Stage2
# GREEN. Full e2e green; a64/rv64/wat sweeps no silent miscompiles (also fixed an e2e.sh harness bug the 6c
# commit introduced: an inline `##` comment on a swept `run` line corrupted the sweep's `want` parse).
#
# Reseeded 2026-07-31 (self-promote) — COMPILE-MEMORY: bound the emitter's AST-arena (`na`) usage. The
# `.text` emit loop in `lower::emit_program` allocates a fresh per-function slot map + tup-layout SVec +
# any UFCS-desugar nodes into `na`, but NEVER reclaimed them — so the scratch accumulated across every
# function of the whole tree. Measured on the self-build: AST ~19.6 MB, sema scratch ~2.9 MB, but EMIT
# scratch ~246 MB — reaching NA_AFTER_EMIT = 268,388,232 of a 268,435,456-byte (256 MB) arena, i.e. only
# ~47 KB of headroom. Any further src growth (the next feature = regalloc 6c) tipped it → `lower: out of
# memory` (node_alloc, lower.al:6957) and the seed could no longer BUILD the tree. FIX: capture the
# arena high-water AFTER all pre-loop setup (`insts` monomorphization set, reachability `rb`, `aggw_all`,
# the AST — all still needed by the instance loop) and restore `mar.off` to it after EACH `emit_fn`,
# reclaiming that function's dead scratch. Bounds compile memory to AST + ONE function's scratch (~25 MB)
# instead of AST + the whole tree's. EMISSION-NEUTRAL: the emitted GAS is byte-identical (only dead memory
# is freed) — verified seed == Stage1 == Stage2 (541651 lines) + full e2e green + all 3 sweeps. Promoted
# because the bootstrap itself must carry the low-`na` behavior so the tree can keep growing on x86.
#
# Reseeded 2026-07-31 (self-promote) — SysV CALLS + CALLER-SAVED CLOBBERS (regalloc COMMIT 5). The
# register-allocated `emit_fn_ir` shape previously required a LEAF fn (no calls / no module-global). This
# widens `is_scalar_leaf_shape` to admit a fn that CALLS other fns of the modeled form: a resolved,
# non-generic, non-variadic, non-overloaded, non-extern plain fn (kind 1) with a native-scalar return +
# all params native-scalar plain-`in` + arity == nargs ≤ 6 (a scalar conversion `T(x)` is NOT a call →
# rejected). The emit models SysV: args go into %rdi,%rsi,%rdx,%rcx,%r8,%r9 as PRE-COLORED writes (nested
# calls resolve onto an arg-eval stack before any arg reg is set), a `call` (IR op 6, Sym → call side-table
# → `emit_mangled_call`, the SAME mangler the callee's def uses), and the %rax return read into a fresh
# vreg RIGHT AFTER. CLOBBER SAFETY (the whole point): the allocator already marks every caller-saved reg
# BUSY at a `call` over the value's interval (`ra_build_busy` op 6), so a value LIVE ACROSS a call cannot
# take a caller-saved reg — it lands in a CALLEE-SAVED reg or a spill slot. The pool now offers the
# caller-saved set {rcx,rsi,rdi,r8,r9} FIRST (a between-calls temp keeps its former assignment), then the
# callee-saved set {rbx,r12..r15}; the emitter SAVES/RESTORES (movq to/from frame slots BELOW the spill
# slots) exactly the callee-saved regs the allocator used. %rsp stays 16-aligned at every call (one `subq`
# frame, no body pushes). NEW regression tests (x86, run under BOTH default and ALATYR_RA=0 — same answers):
# ra_call_live_across (42, a value survives one call), ra_call_two_calls (42, live across TWO calls),
# ra_call_arg_collide (69, a value that is BOTH a %rdi arg AND live across the call). This widening turned
# out FIXPOINT-NEUTRAL to the self-host tree — NO compiler fn has the pure-scalar-call shape (every one
# touches a ptr/aggregate/global), so the emitted GAS is BYTE-IDENTICAL (seed==Stage1==Stage2, all 540157
# lines; the +1681 vs commit 4 is the new source's OWN GAS, emitted identically by old + new logic). The
# self-build's regalloc'd-fn count is unchanged (still 2: is_prime + nstack_args); primes 0.119s / 78498.
# Seed self-promoted to the current-source convergent binary (Stage1==Stage2 byte-identical, DETERMINISTIC)
# so the seed embodies the new source. check rc=0; full e2e all green; a64/rv64 sweeps match=112, wasm
# sweep match=110, all "no silent miscompiles". Rebuilds from the rs-ancestor lineage as usual. Next
# regalloc lever: >6 args / aggregate + float args, indirect (fn-value) calls, checked division guards.
#
# Reseeded 2026-07-17 (self-promote) — GENERATED-CODE PEEPHOLE (first generated-code-quality win, vs the
# compile-TIME wins below). `peephole_gas` collapses the stack-machine's adjacent `pushq A`/`popq B`
# pairs (A==B → deleted; else `movq A, B`) over the final GAS — ~32% of emitted instructions were this
# churn (46289 pairs, 25952 pure %rax round-trips). x86 GAS emit path only; NON-neutral (output shrinks
# 406825→335088 lines, -17.6%) so seed promoted to the peephole'd Stage2 (Stage1==Stage2 byte-identical,
# 575/575 e2e, 3 sweeps clean). SELF-BUILD ~8s -> ~5s (-37.5%); benefits every Alatyr program. Next
# generated-code lever: real register allocation (needs an instruction IR — a fresh multi-session
# project); a further peephole pass could collapse non-adjacent push/pop with light stack analysis.
#
# Reseeded 2026-07-17 (self-promote, PERF freshen #4) — hash caches for module_const_value /
# mut_global_value (checked per Var reference) + a "name already scanned" cache for mark_name (DCE).
# Combined with #1..#3: self-build ~51s -> ~8s (-84%, 6.4x), all BYTE-IDENTICAL (fixpoint-neutral,
# seed==Stage1==Stage2, 406825 lines), 575/575 e2e, all 3 backend sweeps clean. Remaining profiled
# scans (diminishing): callee_decl_idx (needs a name+MODULE-keyed cache), entry_of, and the shared
# decl_get/rt::vec_get call volume. (The compile-time bottleneck — linear name->decl scans — is now
# largely resolved; the next major perf lever is GENERATED-CODE quality, i.e. register allocation.)
#
# Reseeded 2026-07-17 (self-promote, PERF freshen #3) — 512-bucket direct-mapped hash cache for
# struct_decl_of/enum_decl_of (mut-global arrays, [0;512] init) replacing the 1-entry cache; + streq
# length-first fast reject (helps every name scan). Combined with #1/#2 below: self-build ~51s -> ~12s
# (-76%, 4.25x), all BYTE-IDENTICAL (fixpoint-neutral, seed==Stage1==Stage2, 400535 lines), 575/575 e2e.
# Remaining profiled scans (each ~7-9%, diminishing): callee_decl_idx / module_const_value /
# mut_global_value / mark_name (each a name->decl linear scan — same hash-cache treatment applies) and
# the shared decl_get/vec_get volume.
#
# Reseeded 2026-07-17 (self-promote, PERF freshen #2) — decl-lookup 1-entry name-text cache
# (struct_decl_of/enum_decl_of) + DCE reachability walks each fn body ONCE (processed bitmap, not once
# per fixpoint pass). Combined with the max_agg hoist below: self-build ~51s -> ~19s (-63%, 2.7x), all
# BYTE-IDENTICAL (fixpoint-neutral), 575/575 e2e. Next profiled hot spot: struct_decl_of/enum_decl_of
# scans via field_words/field_word_offset during emit (the 1-entry cache thrashes on varied field
# types) — needs an N-entry cache or a name->index map (mut-global arrays miscompile, so unrolled
# scalars or a threaded/HashMap map).
#
# Reseeded 2026-07-17 (self-promote, PERF freshen) — hoist max_agg_words_all out of emit_fn. The
# agg-temp pool width (a program-global constant) was recomputed per emit_fn, walking all decls each
# time (~35% of compile per the perf profile). Now computed once in emit_program + threaded via
# PCtx.aggw_all. BYTE-IDENTICAL output (fixpoint-neutral); ~51s->33s emitting package.al GAS. This
# reseed just freshens the seed binary to the faster compiler (seed==Stage1==Stage2, 395925 lines).
# Next perf target (profiled): the linear name->decl-index scans shared by mark_name / struct_decl_of /
# enum_decl_of (streq/vec_get hot) — a build-once name->index map would remove them (~30% more).
#
# Reseeded 2026-07-17 (self-promote) — §4 UP-GROWING aggregate value model. The aggregate layout was
# flipped from DOWN-growing (word k at -(k*8) from word 0, a masked cross-region corruption + a blocker
# on @alloc struct-init) to UP-GROWING (word 0 at the block TOP = lowest address, word k at base-k /
# +(k*8) through a pointer). This is a NON-neutral codegen change (the old down-growing seed emits
# different GAS), so the seed is promoted to the fully-up-growing Stage2 (built by the up-growing Stage1;
# seed==Stage1==Stage2 byte-identical GAS, 395918 lines; full e2e green 575/575; all three backend
# sweeps to follow). The arena allocators (node_alloc/dnode) were left low-end+bump-up (already correct
# for up). Formulation: fillers-before/ent.off=TOP; str/enum/struct/array locals + temp pools + inline
# scratch + payload bindings all up; enum-payload binding gated on a recognised-enum scrutinee (sise) so
# an unresolved scrutinee's not-found base 0 no longer underflows. See ROADMAP §4 + the branch history.
#
# Reseeded 2026-07-12 (self-promote) — COMPOUND-ASSIGN `-=`/`*=`/`/=` (+ freshen the seed to the
# 2026-07-12 compiler). The prior seed (2026-07-09) lacked the `-=`/`*=`/`/=` lexer tokens + parser
# desugar (added this session, commit 3e1a187) — so `src/` could not USE those operators (the old seed
# parse-errored them), even though the feature was fixpoint-NEUTRAL to ADD (src/ used only `+=`). This
# reseed promotes the fully-verified Stage2 (seed==Stage1==Stage2 byte-identical GAS, 296852 lines, full
# e2e green, all three backend sweeps clean) so the seed can parse `-=`/`*=`/`/=`, enabling the src/ idiom
# sweep that follows. It ALSO banks the whole 2026-07-12 compiler into the seed binary (raw-asm surface
# incl. `@abi(naked)` on all 3 native targets; I5/I9 orthogonal limits; §60 exhaustiveness; §10 linearity
# — use-after-discharge / leak-detection / dangling-pointer; call-return type-name recovery) — all of
# which were fixpoint-neutral additions (codegen paths + check-only), so the old seed built them
# identically; this only freshens the stale seed binary (603KB→910KB) to the current fixpoint artifact.
# FIRST self-promote under explicit developer authorization to reseed at my judgment (2026-07-12).
# Rebuilds from the rs-ancestor lineage as usual (alatyr-compiler-rs still reconstructs from scratch).
#
# Reseeded 2026-07-09 (self-promote) — CHECKER MISCOMPILE FIX (§1, part 1 of the check/build-parity
# work): `x := <call>?` where the callee returns `Result(Struct, E)` (the fallible-pass shape
# `tv := check_expr(v)?`, Ok payload = `Ty`) was bound as a BARE SCALAR — `collect_slots` had no `Try`
# arm — so `x.field` mis-resolved (e.g. `tv.tag` read `base-1`, a stale slot). This corrupted
# `check_stmts`' typed-local type-mismatch check (`dt.tag != tv.tag` read garbage → spurious rejects of
# valid `n : u64 = 100` and, with a different frame, missed genuine ones). Fix: `try_ok_struct_span`
# binds `x` as the Ok-payload struct (the `?` delivers payload word 0 to `x`'s base, so `x`.<first field>
# resolves). This is the mis-diagnosed "check_fn slot-aliasing": not aliasing, a Try-binding gap. It
# re-emits any `x := f()?`-struct-Ok site in src/, so the prior seed went stale; the new seed is the
# self-hosted Stage2 (Stage1==Stage2==Stage3 byte-identical, 196325 lines, full e2e green). NOTE: this is
# ONE layer — `check` still mis-handles other `?`/Result-return cases (a value-`match`-arm etc.), so full
# check/build parity is not yet reached. Rebuilds from the rs-ancestor lineage as usual.
#
# Reseeded 2026-07-09 (self-promote) — INTEGER COMPARISONS AS LIBRARY FUNCTIONS (§2 item 3, part 2):
# a built-in-INTEGER comparison `a <cmp> b` (`==`/`!=`/`<`/`>`/`<=`/`>=` on u8..u64/i8..i64/usize/isize)
# now ROUTES through `lib/base/cmp.al`'s `@inline` `lt`/`eq` — inlined at the call site — instead of the
# built-in `setl`/`setg` path. The op desugars: `==`→`eq(a,b)`; `!=`→`eq(a,b)` negated; `<`→`lt(a,b)`;
# `>`→`lt(b,a)` (operand swap); `<=`→`lt(b,a)` negated; `>=`→`lt(a,b)` negated (`cmp_route_idx` +
# `cmp_route_name` + `named_op_decl_idx`; frame-need reserves scratch for the routed body). cmp.al picks
# the SIGNEDNESS per type (u64→`setb` unsigned, i64→`setl` signed), so this ALSO FIXES the built-in
# path's always-signed ordering of UNSIGNED integers (a latent miscompile, the comparison analogue of
# the unsigned-division fix). Float comparisons keep the built-in NaN-aware path; str keeps the byte
# compare. This re-emitted every typed-integer comparison in src/ (and flipped unsigned orderings to
# `setb`), so the prior seed went stale; the new seed is the self-hosted Stage2 after Stage1==Stage2==
# Stage3 byte-identical convergence (192929 lines), full e2e green (incl. new int_cmp_library). §2 item 3
# (operators as library functions) is now COMPLETE — arithmetic + comparisons. Rebuilds from rs-ancestor.
#
# Reseeded 2026-07-09 (self-promote) — OPERATORS AS LIBRARY FUNCTIONS (§2 item 3): `a <op> b` over a
# BUILT-IN scalar (`+`/`-`/`*`/`/`/`%` on u64/i64/u32/i32/u16/i16/u8/i8/usize/isize/f64/f32) now ROUTES
# through the overloadable `@inline` operator functions in `lib/base/num.al` — inlined at the call site
# (`emit_inline_binop`/`emit_inline_body`, the same machinery as the user-type operators) — instead of
# the built-in scalar/float lowering. The `operator_decl_idx` guard that kept built-in numerics on the
# direct path was removed and a D23 width-alias normalization added (`usize`→`u64`, `isize`→`i64`) so a
# `usize` operand matches num.al's `u64` operator. Comparisons (`<`/`==`) have NO symbol decl in cmp.al
# (they are `lt`/`eq`), so they stay on the direct lowering — only the 5 arithmetic symbol operators
# route. This is VALUE-identical to the prior direct lowering (the num.al bodies name the same x86_64
# instruction the built-in emitted: `+`→`addq`, unsigned `/`→`divq`, signed `iN /`→`idivq`, …), so no
# behaviour change — but it re-emits EVERY typed-scalar arithmetic site in src/ as an inlined operator
# body, so the prior seed went stale. The new seed is the self-hosted Stage2 after Stage1==Stage2==Stage3
# byte-identical convergence (191823 lines), full e2e green. src/ now uses the library operators for its
# own arithmetic (the §6 "built-in operator paths with library operators" dogfood). Rebuilds from the
# rs-ancestor lineage as usual.
#
# Reseeded 2026-07-09 (self-promote) — NON-NATIVE INTEGER WIDTH TRUNCATION (§4, first self-promotion
# slice): a to-integer conversion to a SUB-NATIVE width now truncates/wraps — `uN(x)` zero-extends the
# low N bits (`movzbq`/`movzwq`/`movl`), `iN(x)` sign-extends (`movsbq`/`movswq`/`movslq`); native
# widths (u64/i64/usize/isize) stay identity. Previously every `uN(x)` was an identity no-op, so e.g.
# `u8(810)` yielded 810 instead of 42 — a silent miscompile of the wrap semantics. src/'s own
# `parser.al` uses `unchecked u8(rt::rec_get(h, 0))` for the token kind, so this added one
# `popq/movzbq/pushq` to src's self-emission (VALUE-identical — token kinds are < 256 — so no behaviour
# change to the compiler); the prior seed went stale. The new seed is the self-hosted Stage2 after
# Stage1==Stage2==Stage3 byte-identical GAS convergence (184196 lines), all e2e green incl. the new
# int_narrow_conv. Implementation note: a `mut <local> : str` reassignment does NOT lower correctly in
# the lean lower — the narrow-target name is read from `callee` directly, not a mutable str local.
# Rebuilds from the rs-ancestor lineage as usual.
#
# Reseeded 2026-07-07 (self-promote) — MISSING FUNCTION RESULT CHECK: parser now records the absence
# of a real trailing function expression with an internal `Num(-1)` sentinel instead of the old
# `Num(0)` placeholder, so sema can distinguish `fn -> T { 0 }` from a statement-only body. sema now
# rejects a value-returning function with no trailing value, no guaranteed explicit return, and no
# existing lower-supported tail statement value (the braced tail `match` path). This changed src/'s own
# self-emission in sema/parser/lower, so the prior seed went stale; the new seed is the self-hosted
# Stage2 after Stage1==Stage2 GAS convergence.
#
# Reseeded 2026-07-06 (self-promote) — `continue` STATEMENT: added a `Stmt.Continue` AST variant + a
# `LCtx.cont` target so `continue` skips to the next iteration of the nearest enclosing loop (a
# `while`'s guard, a `loop`'s top, a `for`'s increment label — so the index still advances). This
# added an `.L<cont>:` label before the increment of EVERY range-`for`, and src/ uses range-`for`
# pervasively (sema/lower_layout/…), so the old seed's emission of src/ went stale (it emitted no
# such label). The new seed is the self-hosted Stage2 (Stage1==Stage2==Stage3 byte-identical GAS,
# 148081 lines, all 67 e2e green incl. the new continue_stmt / for_over_array / match_comma_arms).
# Also landed since the prior seed (fixpoint-neutral, no emission change to src/): for-over-ARRAY
# (scalar + float elements) and the comma-separated expression-match parser fix (a compiler
# stack-overflow crash). Rebuilds from the rs-ancestor lineage as usual.
#
# Reseeded 2026-07-06 (self-promote) — STRUCT-RETURNING-CALL ENUM PAYLOAD: constructing an enum variant
# whose single payload is a struct-returning CALL (`Option(U).Some(f(v))` where the fn value `f` returns
# a struct, or any `E.V(g())` with a >1-word struct payload) truncated the payload to ONE register
# (`pushq %rax; popq %rdx`) — the payload's tail struct words were dropped. Now the payload width comes
# from the variant's SUBSTITUTED declared type (variant_payload_type through the instance's type-params),
# the call is emitted leaving its struct in %rax:%rdx:…, and each word is SHIFTED up one register (word k
# → payload reg k+1) so the whole struct rides %rdx:%rcx:%r8:… (emit_enum_value's EnumLit arm, new `pcall`
# branch). This fixed a latent 2-site truncation in src/'s own emission (a `E.V(<3-word-struct-call>)`
# staged 1 word before), so the prior seed went stale; the new seed is the self-hosted Stage2
# (Stage1==Stage2==Stage3 byte-identical GAS, 141733 lines, all e2e green incl. option_map's struct-map
# case). Delivered Option::map for a struct-producing fn value. Rebuilds from the rs-ancestor lineage.
#
# Reseeded 2026-07-04 (self-promote) — UNSIGNED DIVISION/MODULO: `/` (op 19) and `%` (op 29) hardcoded
# the SIGNED `cqto; idivq`, so a `u64`/`usize` operand with the high bit set (e.g. an FNV hash reduced
# `h % cap`) was read as negative → a negative/huge remainder → an out-of-range index (a latent OOB, hit
# by `alloc::strmap`). Now `/`%` pick UNSIGNED `xorq %rdx,%rdx; divq` by default (Alatyr's unsigned scalar
# default) and SIGNED `idivq` only when an operand is a known `iN` (`is_signed_expr`). This changed every
# unsigned `/`%` in src/'s own emission (idivq→divq; behaviour-identical for the small positive values
# src/ divides, so no miscompile — verified Stage1==Stage2==Stage3 byte-identical, 133700 lines, all 46
# e2e green incl. the new ambient_strmap). Also fixed (same session, fixpoint-neutral): `Slice(u8)` `s[i]`
# indexed at word stride 8 → now a byte load at stride 1 (movzbq). Rebuilds from the rs-ancestor lineage.
#
# Reseeded 2026-07-04 (self-promote) — MULTI-WORD ENUM PAYLOAD RETURN: the enum-return convention
# carried only the discriminant (%rax) + payload word 0 (%rdx), truncating a >1-word struct payload
# across a return. emit_enum_value (Var + EnumLit arms) + the enum-call-result staging now ride the
# extra payload registers (%rcx, %r8, … via emit_retreg) — word i of the payload in emit_retreg(i+1),
# up to disc + 6 payload words. A single-payload-word enum is byte-identical (still %rax + %rdx); the
# change fires only for a struct-typed payload (e.g. an AST variant carrying a >1-word struct). src/
# HAS such enums returned by value, so this delivered their previously-dropped payload words and
# reordered src's own emission -> the prior seed went stale. The new seed is the self-hosted Stage2
# (Stage1 == Stage2 == Stage3 byte-identical GAS, 133147 lines, all 45 e2e green incl. the new
# enum_struct_payload). Rebuilds from the rs-ancestor lineage as usual.
#
# Reseeded 2026-07-04 (self-promote) — PORTABLE MODULE SORT (§1.0): `list_al_in_dir` now sorts the
# discovered `.al` module paths byte-lexicographically (sort_path_lines) instead of leaving them in
# FS-state-dependent getdents order — so the module (hence emitted-GAS) order is deterministic across
# filesystems. This reordered src/'s own module emission, so the prior seed went stale; the new seed is
# the self-hosted Stage2 (Stage1==Stage2==Stage3 byte-identical, 122356 lines, all e2e green). The two
# lean-lower gaps that once blocked this (str-param `.len` in arithmetic; svec record-swap) are gone —
# the sort swaps ARRAY elements. Rebuilds from the rs-ancestor lineage as usual.
#
# Reseeded 2026-07-04 (self-promote) — AGGREGATE-VAR COPY (§1.4-A item 3): `x := <struct/enum var>` was
# a 1-word SCALAR copy (dropping the aggregate's other words); now it word-copies the whole struct/enum
# (var_agg_info + collect_slots binding + emit word-copy: local source from slots, by-ref param through
# the pointer). This changed src/'s own `x := <agg var>` sites, so the prior seed went stale; the new
# seed is the self-hosted Stage2 (verified Stage1==Stage2==Stage3 byte-identical GAS, 119571 lines, all
# e2e green). Rebuilds from the rs-ancestor lineage as usual.
#
# Reseeded 2026-07-04 (self-promote) — NESTED-MATCH SCRATCH DEPTH: a `match` on a by-ref / call-result
# enum materializes the scrutinee into a frame scratch region; a match NESTED inside such an arm's body
# was reusing the SAME `tslot`, clobbering the outer scrutinee's payload (still aliased by the outer
# arm's binding). Fixed: materialize at `tslot + mdepth * swidth`, reserving `max_match_depth` scratch
# levels (LCtx.mdepth/swidth + a match_depth walker). This enlarged the scratch region for src's own
# nested-match fns, so the prior seed went stale; the new seed is the self-hosted Stage2 (verified
# Stage1 == Stage2 == Stage3 byte-identical GAS, all e2e green — 116534 lines). Unblocks the
# dual-operand enum `eq`/`lt` derive (compares two enums via a nested `match`). Rebuilds from the
# rs-ancestor lineage as usual.
#
# Reseeded 2026-07-03 (self-promote) — TWO-PASS enum-type-name table (gap-2 blocker A): the parser
# now pre-collects enum-type names so a call-then-UFCS `f(args).method(…)` is not mis-read as a
# generic-enum-ctor. PC grew to 8 words; the prior 7-word-PC seed miscompiled the transient Stage1,
# but Stage2==Stage3 (self-consistent) + all e2e green → promoted Stage2. (A follow-up null-sentinel
# refactor was fixpoint-neutral atop this.) Rebuilds from the rs-ancestor lineage as usual.
#
# Reseeded 2026-07-03 (self-promote) — DEAD-CODE ELIMINATION: emit_program now emits only
# non-generic fns REACHABLE from `main` + the generic roots (call-graph closure over Call/EnumLit/
# Field callee names). This dropped ~3800 lines of genuinely dead src/ surface (helpers never reached
# from main), so the previous seed (which emitted them) went stale. The new seed is the self-hosted
# Stage2 built by the new logic (verified `Stage1 == Stage2` byte-identical GAS, all e2e green) — NOT
# a fresh Rust-ancestor build; the rs-ancestor lineage above still reconstructs it from scratch.
#
# Prior reseed 2026-07-03: word-sized generic-enum-payload (`enum_inst_words` + type-aware match
# binding + multi-word enum construction) altered src/'s own aggregate-payload enum layout.
#
# Reseeded 2026-07-14 (self-promote) — SCALAR TYPE INFERENCE for `:=` bindings (checked-verification
# coverage, I11). An inferred local `x := f()` / `x := T(y)` / `x := <var>` now records its scalar
# type in its slot, so `x`'s arithmetic ROUTES to num.al's guarded operators (path A / guard-in-
# library) — a checked `x * y` overflow traps via num.al's `panic`, an `unchecked` scope wraps. This
# changed src/'s own emission (typed-local overload/comparison routing; no new arithmetic guard in
# src/ itself), so the old seed went stale; the new seed is the self-hosted Stage2 (verified
# Stage1 == Stage2 == Stage3 byte-identical GAS, full e2e + all 3 backend sweeps green). Builds on
# the checked-verification stack landed the same day: Expr.Unchecked/verify.checked infra, the 2a
# @inline body-local scratch reservation, and 2b nested-@inline expansion. Rebuilds from the
# rs-ancestor lineage as usual.
#
# Reseeded 2026-07-14 (self-promote) — CHECKED ARRAY BOUNDS (I11 / Types §5, §358). A static-length
# scalar/float frame array `[T; N]` now emits a compiler-emitted bounds trap in `emit_index_addr`
# under `verify.checked` (`cmpq $N; jb 1f; ud2`; `N` = the slot's element count); `unchecked (a[i])`
# reads raw. This added bounds guards to src/'s own frame-array indexing (all in-bounds — no trap),
# so the old seed went stale; the new seed is the self-hosted Stage2 (Stage1 == Stage2 == Stage3
# byte-identical GAS, full e2e + all 3 backend sweeps green, `test/checked_array_oob` = SIGILL 132).
# Rebuilds from the rs-ancestor lineage as usual.
#
# Reseeded 2026-07-15 (self-promote) — WIDER scalar type inference (checked coverage). Beyond the
# Var/Call/conversion `:=` RHS, `infer_local_scalar_type` now types a local from a `s.f` field read
# and an `a <arith> b` result (comparisons/booleans excluded — they are `bool`), so more locals route
# their arithmetic to num.al's guarded operators. Changed src/'s own emission (all self-build
# arithmetic in-bounds — no trap), so the old seed went stale; new seed = self-hosted Stage2
# (Stage1 == Stage2 == Stage3 byte-identical GAS, full e2e + 3 backend sweeps green). Rebuilds from
# the rs-ancestor lineage as usual.

# ---- reseed: checked bounds for module-global fixed arrays ----
# The Index emit for a module-global fixed-size array (`gname[i]` reading from a `.rip`-relative
# global) now emits a `verify.checked`-gated bounds guard (cmpq $nel,%rcx / jb 1f / ud2 / 1:) using
# the array literal's element count. src/'s own emission does NOT index a global array on this path,
# so fixpoint stayed green with the old seed — but the old seed could not emit the guard for arbitrary
# programs (a capability gap for I11). New seed = self-hosted Stage2 (seed==Stage1==Stage2, S2==S3,
# full e2e incl. checked_array_oob + 3 backend sweeps green). Rebuilds from the rs-ancestor lineage.

# ---- reseed: no_unchecked limit enforcement (FND-10) ----
# `check` now enforces `@limits(no_unchecked)`: a TU declaring it must contain no `unchecked` scope.
# New sema helpers expr_has_unchecked (a DEEP full-expr walk — every ptr(Expr) child + Call/StructLit/
# EnumLit/ArrayLit arg lists + Match arms) and stmts_have_unchecked / arms_have_unchecked, wired into
# the per-file limits loop next to no_comptime/no_alloc/freestanding. src/ declares no @limits so its
# own emission is unchanged, but the compiler binary grew (new code) → the committed seed is refreshed
# to the self-hosted Stage2 so the lineage reproduces it byte-for-byte (seed==Stage1==Stage2, S2==S3,
# full e2e incl. reject_/accept_limit_no_unchecked + 3 backend sweeps green).

# ---- reseed: store-escape reject for deep-nested field paths (§5.3.1) ----
# The scoped-reference store-escape check now also rejects `G.a.b = ptr(<fn-local>)` (a FieldPathAssign
# — a multi-level place) when the path's root is a module mut global: `field_path_root_var` peels the
# nested `Field` chain to its root Var, then the same is_mod_mut_global test applies. Completes the
# store-sink coverage (Assign/FieldAssign/IndexAssign/IndexFieldAssign/FieldPathAssign). New check code
# grew the binary → seed refreshed to Stage2 (seed==Stage1==Stage2, S2==S3, full e2e incl.
# reject_store_escape_field_path + 3 backend sweeps green). Rebuilds from the rs-ancestor lineage.

# ---- reseed: fmt total over Expr (FloatLit/Try/Slice arms) ----
# `alatyr fmt`'s emit_fmt_expr panicked ("unsupported expression form") on a float literal, a `?`
# (Try), or a `base[lo..hi]` (Slice) — three real expr forms with no arm. Added them: FloatLit renders
# its verbatim source span; Try = inner + "?"; Slice = base + "[" + lo + ".." + hi + "]". fmt is now
# total over the runtime Expr enum. New tests fmt_float (u64(42.5)) + fmt_try (`get()?` over an Opt
# enum, dot-construction + expression-body match arms) + `fmt_test range_slice` (existing Slice file).
# Not exercised in self-build → fixpoint stayed green, but the binary grew → seed refreshed to Stage2
# (seed==Stage1==Stage2, S2==S3, full e2e + 3 backend sweeps green). Rebuilds from rs-ancestor lineage.

# ---- reseed: no_abstractions limit enforcement (CG-12) ----
# `check` now enforces `@limits(no_abstractions)` per spec decision CG-12 (alatyr-spec 2bfc264): a
# positive 1:1 allow-list. New sema helpers is_asm_instr_name (the raw instruction-intrinsic set),
# expr_has_abstraction (rejects library value-operators / structured control flow / `?` / structured
# data access+construction / ptr/deref / non-instruction calls; admits immediates, registers, array
# data, and instruction-intrinsic calls with args recursed) and stmts_have_abstraction /
# arms_have_abstraction (structured stores + control flow forbidden outright; comptime bodies recursed
# as erased-but-emitting), wired into the per-file limits loop. This makes 5/6 limits enforced
# (no_comptime/no_alloc/freestanding/no_unchecked/no_abstractions). src/ declares no @limits so its own
# emission is unchanged; the binary grew → seed refreshed to Stage2 (seed==Stage1==Stage2, S2==S3, full
# e2e incl. reject_/accept_limit_no_abstractions + 3 backend sweeps green).

# ---- reseed: fmt value bindings (kind 0) + statement-match arms ----
# `alatyr fmt` panicked on two common forms. (1) Top-level VALUE bindings (kind-0 decls) — a constant
# `name := <value>` or a mutable global `mut name := <value>` — now render via emit_fmt_value
# (ast::local_is_mut recovers the erased `mut`; `pub` is dropped like emit_fmt_fn; the value is any
# surface expr incl. enum/struct constructors); typed bindings (ret_tl != 0) and the @limits marker
# (arity == 99) stay fail-loud. (2) STATEMENT-match arms (braced bodies `V(b) => { … }`) now render
# multi-line via emit_fmt_stmt_match_arms — the inline emit_fmt_arms (value-match, bare arms) fail-loud
# on braced bodies, so a statement-match never formatted before. New test `fmt_test enum_global`
# (mut enum global + statement-match, round-trips + builds + runs to 42). Binary grew → seed refreshed
# to Stage2 (seed==Stage1==Stage2, S2==S3, full e2e + 3 backend sweeps green).

# ---- reseed: checked bounds for typed array-slice indexing (I11) ----
# `emit_index_addr` now emits a `verify.checked`-gated bounds guard for a typed ARRAY-SLICE local
# (`ek == 5`, `is_ref`, `snl == 1` — a {data ptr, runtime len} view from `arr[lo..hi]`): the index in
# %rax is compared against the slice's runtime LEN WORD (frame `-(off+2)*8(%rbp)`, the same word `.len`
# reads) via `cmpq -(off+2)*8(%rbp), %rax / jb 1f / ud2 / 1:` — no register clobbered, `jb` traps a
# negative (huge-unsigned) index too. Complements the static frame-array (ek 5, non-ref) and mutable-
# global array bounds; a struct/enum-element slice (snl != 1) is not yet covered. src/ indexes slices,
# so its own emission gained the guards (self-build stays in-bounds → S2==S3) — the old seed went stale,
# new seed = self-hosted Stage2 (seed==Stage1==Stage2, S2==S3, full e2e incl. checked_slice_oob + 3
# backend sweeps green). x86_64-only (the guard is in the x86_64 lower).

# ---- reseed: checked bounds for str / Slice(T)-value byte-and-word indexing (I11) ----
# The slice_var_ref index path (`s[i]` on a `Slice(T)` struct local or a str/str-view local, ek 2/4)
# now emits a verify.checked-gated bounds guard: after the index is popped to %r8, it is compared
# against the value's runtime LEN WORD (word 1, frame `-(off+2)*8(%rbp)`) via `cmpq …(%rbp), %r8 / jb
# 1f / ud2 / 1:` (no register clobbered; a negative/huge-unsigned index also traps) for the NON-REF
# (local) case; a by-ref Slice(T) PARAM (len behind the struct pointer) is a follow-up. Unlike the
# typed-array-slice guard (emit_index_addr), src/ DOES index Slice(T) locals, so its own emission
# gained guards → the old seed went stale (fixpoint reported seed!=Stage1); new seed = self-hosted
# Stage2 (post-reseed seed==Stage1==Stage2 326541, S2==S3, full e2e incl. checked_str_oob + 3 backend
# sweeps green — self-build stays in-bounds, no self-trap). x86_64-only.

# ---- reseed: cross-backend checked array bounds — aarch64 (I11/CG-7) ----
# The aarch64 backend now emits a verify.checked-gated array-index bounds guard (the first cross-backend
# checked step — checked was x86_64-only). New `A64_CHK` mode global (mirrors lower.al's VERIFY_CHK;
# the native backends run their own emit, so they need their own mode flag), an `Expr::Unchecked` arm
# that clears/restores it (so `unchecked` drops the guard — no cross-backend divergence under unchecked,
# unlike an always-on guard), `a64_array_nel` (the array local's ArrayLit length), and in the Index emit
# `mov x1,#N / cmp x0,x1 / b.lo 1f / brk #0 / 1:` (b.lo also traps a negative/huge index). aarch64.al is
# NOT exercised by the x86_64 self-build (dead code there), so fixpoint stayed green (seed==Stage1==Stage2
# 326836) — the binary just grew → seed refreshed to Stage2. a64_sweep green (in-bounds programs run
# correctly; guards don't false-trap). riscv64/wasm array bounds are the next parallel step.

# ---- reseed: cross-backend checked array bounds — riscv64 (I11/CG-7) ----
# Same as the aarch64 step, for riscv64: new `RV_CHK` mode global + `Expr::Unchecked` arm that
# clears/restores it + `rv_array_nel` + Index-emit guard `li a1,N / bltu a0,a1,1f / ebreak / 1:`
# (bltu also traps a negative/huge index; a1 scratch). riscv64.al is dead code in the x86_64 self-build
# → fixpoint stayed green (327131); binary grew → seed refreshed to Stage2. rv64_sweep green. WASM
# array bounds remain (structured WAT needs a scratch-local to check-and-reuse the index — a follow-up).

# ---- reseed: cross-backend checked array bounds — WASM (I11/CG-7), completes 4/4 backends ----
# The WASM backend now bounds-checks array indexing too, completing checked array bounds on ALL FOUR
# backends (x86_64 + aarch64 + riscv64 + wasm). WASM is structured (no scratch register, folded WAT
# expr), so: `WAT_CHK` mode global + `Expr::Unchecked` arm + `array_local_nel` + one extra reusable
# SCRATCH `(local i64)` per fn (index `pcount + nloc`, declared in emit_wat_body) + the Index emit wraps
# the index in `(block (result i64) (local.set SC <idx>) (if (i64.ge_u (local.get SC) (i64.const N))
# (then (unreachable))) (local.get SC))` (i64.ge_u unsigned → negative/huge index also traps). Validated
# by wat2wasm; wasm_sweep green (in-bounds run correct). wat.al is dead code in the x86_64 self-build →
# fixpoint stayed green (327585); binary grew → seed refreshed to Stage2.

# ---- reseed: FN-6 non-capturing inline function values (lambdas) ----
# Inline `fn(sig){body}` in expression position now works end-to-end (parse + lift + check + build +
# run). NEW: ast `Expr::Lambda`/`Expr::FnRef`; parser p_factor parses `fn(...){...}` → Lambda (scalar
# params first-slice); a DRIVER-level pass `d_lift_lambdas` (in driver.al — the parser module's decl
# read gave garbage, an isolated cross-module discrepancy; the driver reads decls correctly) rewrites
# each Lambda → FnRef + appends a synthetic top-level fn Decl (SENTINEL name_len==0, name_start = the
# `fn` offset → label `<mod>__lam<fnpos>`); lower emits the FnRef code pointer (`leaq …lam<fnpos>`) and
# the mangled def; calling a fn value is the existing indirect `call *%rax`. Also: mark_calls_expr FnRef
# arm marks the (indirectly-called) lifted lambda reachable so DCE keeps it; sema check_expr +
# expr_has_unbound FnRef arms; d_lift_stmts For arm null-guards lo/hi (`for x in arr` has null hi — was
# a segfault). na/tar passed as ptr(mut Arena) (ptr of a driver LOCAL is stable; in-out aggregate PARAM
# ptr destabilizes, driver.al:53-59). Tests lambda_value (run 42 + check_accept). src/ has no lambdas
# so lift is a no-op there → self-build unchanged (fixpoint 330722 seed==Stage1==Stage2, full e2e + 3
# sweeps green). Follow-ups: CAPTURE (static-closure env aggregate), dyn, fmt Lambda render.

# ---- reseed: fmt renders FN-6 lambda values ----
# `alatyr fmt` now renders an inline `Expr::Lambda` (`fn(sig) -> ret { body }`) — the fmt path does not
# lift, so it sees Lambda (added a defensive FnRef arm too). Reuses emit_fmt_params + emit_fmt_stmts +
# the trailing-value + fmt_type_param machinery like emit_fmt_fn. Test `fmt_test lambda_value` (round-
# trips idempotently + rebuilds+runs to 42; body indent is a cosmetic gap, still valid + idempotent).
# fmt.al is dead code in the self-build's emission → fixpoint stayed green (330954); binary grew → seed
# refreshed to Stage2.

# ---- reseed: multi-parameter FN-6 lambdas ----
# A 2+-parameter inline lambda `fn(a, b) { ... }` was mis-lowered two ways:
#  (1) parser.al — the extra-param `.next` link was written via a `deref(ptr) = Param(...)` inline-ctor
#      store, which the seed mis-lowers (store-through-pointer scar), silently dropping the link. The
#      §1 spill count reads `d.arity`, so the callee saw only its first parameter and the 2nd argument
#      aliased the 1st (`add(40, 2)` = 80). Fixed by building the updated Param in a LOCAL, then storing
#      (mirrors the top-level fn param-link).
#  (2) lower.al — two lambdas in one fn both have the SENTINEL empty name (name_len == 0), so
#      overload_set_count saw a 2-member "overload set" and appended a signature suffix to the
#      DEFINITION labels only (`__lam31__u64_u64`), while the FnRef call side emits the bare name
#      (`__lam31`) → undefined reference at link. Fixed by never suffixing an empty-named fn.
# src has no lambdas → self-build GAS byte-identical → fixpoint held (331022); binary grew → reseed.
# Test: lambda_multiparam (2- and 3-param lambdas; run + accept + fmt round-trip, all = 42).

# ---- reseed: reject immediately-invoked function values (FN-6 IIFE) ----
# `(fn(...){...})(args)` — a call APPLIED to a parenthesized lambda — was a SILENT MISCOMPILE: the
# postfix `(args)` isn't handled by p_field (Expr::Call's callee is a NAME span, not an expression,
# so an IIFE is not representable), so the trailing `(args)` was dropped and the lambda's code pointer
# leaked out as the value — the process exit was the LOW BYTE of the lambda's address (e.g. 50 for a
# program that should return 42). Now rejected fail-loud in the parser (an `expr_is_lambda` guard on a
# `(`-postfix after a factor); bind the lambda to a name first. NOTE: the guard uses NESTED `if`s, not
# `if cur==10 and expr_is_lambda(base)` — a comparison AND-ed with a fn call mis-lowers under the seed
# (the lean-lower `and` gotcha) and silently skipped the guard. src has no IIFE → fixpoint-neutral
# (331112); binary grew → reseed. Test: reject_iife (check rejects, rc=1).

# ---- reseed: no false-duplicate rejection for same-arity lambdas (FN-6) ----
# `check` FALSELY rejected a fn holding two lambdas of the SAME arity ("duplicate name"): both lifted
# lambdas carry the SENTINEL empty name (name_len == 0), so duplicate_decl compared their names equal
# (empty == empty) and same_fn_signature (same arity) marked the second a duplicate — a check/build
# divergence (the program builds + runs fine). A lambda is unique by its `fn`-offset, never a duplicate;
# duplicate_decl now returns false immediately for a name_len == 0 decl. Bonus: a capturing lambda that
# calls another lambda now rejects with the CORRECT "unbound name" diagnostic instead of the misleading
# "duplicate name". src has no lambdas → fixpoint-neutral (331133); binary grew → reseed.
# Test: lambda_two_same_arity (accept + run 42).

# ---- reseed: reject aggregate-returning function values fail-loud (FN-6) ----
# A lambda returning a MULTI-WORD aggregate (struct/enum/str) was a SILENT MISCOMPILE: a lambda is
# called only INDIRECTLY (through its code-pointer value), and the indirect-call site has no signature
# for the fn value, so `r := mk(40)` captured only ONE result word (dropping the rest) and `r.x`/`r.y`
# resolved against the wrong slot — `r.x + r.y` returned 184, not 42. Now rejected fail-loud on BOTH
# paths: sema check_fn (check, located at the lambda) rejects ret tag 3/4/6; lower emit_fn (build)
# panics for a name_len==0 fn whose return type is a struct/enum/str. Scalar-returning lambdas are
# unaffected. Proper support needs fn-value return-type tracking (a larger batch). Both guards use
# nested `if`s (the seed mis-lowers a comparison AND-ed with a call). src has no lambdas → fixpoint-
# neutral (331433); binary grew → reseed. Test: reject_lambda_aggregate_return (check rejects, rc=1).

# ---- reseed: checked bounds for AGGREGATE-element frame arrays (I11, x86_64) ----
# A struct/enum/str-element frame array `[P; N]` was NOT bounds-checked on x86_64 (only scalar/float-
# element arrays were) — `arr[5].x` on a 2-element array SILENTLY read out of bounds (a real I11 gap /
# silent OOB). The scalar check keyed on `ent.snl` = the static count, but an aggregate array's `snl`
# holds the element TYPE span, so there was no count to compare. Fix (emit_index_addr): recover the
# count from the reserved filler slots (`agg_arr_fill_count(slots, bslot) / ent.estride`) and emit the
# same `cmpq $N; jb 1f; ud2; 1:` trap on the raw index, for eek 2/3/4 (struct/enum/str), gated on
# `aggn > 0` + `not is_ref` + VERIFY_CHK. Behaves EXACTLY like the scalar case: OOB traps (SIGILL 132),
# `unchecked (arr[i])` drops the check. Fixpoint held (seed==Stage1==Stage2, 331626 — src does index
# aggregate arrays, all in-bounds, so the added checks pass); binary grew → reseed.
# Test: checked_agg_array_oob (struct-element OOB → exit 132).

# ---- reseed: checked bounds for MUTABLE-GLOBAL array element access (I11, x86_64) ----
# Four mutable-global array index paths in lower had NO bounds check (only the scalar-global READ + the
# frame-array paths did) → out-of-range access SILENTLY read/wrote out of bounds (I11 gap / memory
# corruption on writes): (1) `TAB[i].field` READ on a struct-array global; (2) `TAB[i] = P(…)` whole-
# struct element WRITE; (3) `TAB[i].field = v` element-field WRITE; (4) `TABLE[i] = v` SCALAR element
# WRITE. Each now emits `cmpq $N, %rcx; jb 1f; ud2; 1:` (N = the array's static count `array_lit_info(
# ...).nel`) on the index before scaling/store — same trap + `unchecked`-drop as the scalar-global read
# and the frame paths. Fixpoint held (seed==Stage1==Stage2, 331878); binary grew → reseed.
# Tests: checked_global_arr_read_oob + checked_global_arr_write_oob (both → SIGILL exit 132).

# ---- reseed: checked bounds for an ARRAY FIELD of a struct (I11, x86_64) ----
# `s.xs[i]` (xs : [T; N], the nested-place `field_index_base` path) computed the element address with NO
# bounds check → out-of-range read/write silently out of bounds. `FldIxBase` now carries the field's
# static length `flen` (from its declared `[T; N]` type span via field_type_span + parse_arr_len) and
# emit_index_addr traps an out-of-range index (`cmpq $N; jb; ud2`) before scaling. Fixpoint held
# (332011); reseed. Test: checked_struct_field_array_oob (→ SIGILL exit 132).

# ---- reseed: FN-6 CAPTURE — static closures, first slice (scalar captures, direct calls) ----
# A lambda that references an enclosing LOCAL now captures it. Lift-time AST rewrite (driver
# d_capture_pass, run per enclosing fn before the existing lift): (1) collect the lambda's FREE VARS
# (body Vars that are not its params / not a top-level decl) — single-`return` body, bound set = params;
# (2) if any, ESCAPE-check (f used as an Expr::Var anywhere = a value use → panic fail-loud, since the
# captures are injected only at direct calls); (3) append each capture as a trailing PARAM; (4) inject
# each as a trailing ARG at every direct `f(...)` call in the enclosing fn → `f(x, c)`. Lower then sees
# an ordinary multi-arg indirect call — NO lower/sema changes. sema now accepts (the free vars ARE params
# post-rewrite); a scalar-returning multi-cap closure called N times works; capturing the enclosing fn's
# param works. **CRACKED WITH gdb**: the create kept crashing d_lam_arity on a garbage `.next`; a gdb
# backtrace + a word-dump probe showed the stored Param word 0 = a STACK POINTER, not the fields — the
# node STORE (`deref(ptr)=structval`) mis-lowers in the DRIVER module (writes &val) but works in the
# PARSER module (a cross-module codegen quirk, the mirror of the driver-reads-decls-fine/parser-doesn't
# one). Fix: all appended-node building runs via NEW pub parser helpers — pnode / newnode / gnode /
# set_param_next / set_arg_next — so the stores execute in the parser module. src has no lambdas →
# capture pass dormant → fixpoint held (336345); binary grew → reseed.
# Tests: lambda_capture, lambda_capture_multi (accept+run 42); reject_lambda_capture_escape (fail-loud).

# ---- reseed: FN-6 capture extended to MULTI-STATEMENT lambda bodies ----
# Capture no longer requires a single-`return` body: the lift now collects the lambda body's inner
# LOCALS (`:=` binding LHS + `for` loop vars, via d_cap_locals) so they are NOT mistaken for captures,
# then collects free vars over ALL body statements + the trailing value (d_cap_free_stmts + d_cap_free
# gained a `locals` exclusion). Works for `t := n+c; return t`, tail-expr bodies (`d := n*2; d + c`), and
# if/while/for bodies. A `match`-arm-binding body sets an `unhandled` flag → capture handling is
# declined (falls back to the normal lift → sema rejects it if truly capturing — sound, not-yet-
# supported); a NON-capturing match-body lambda still builds fine. src has no lambdas → fixpoint held
# (337367); reseed. Test: lambda_capture_multistmt (accept + run 42).

# ---- reseed: FN-6 capture — reject NON-SCALAR captures fail-loud (soundness) ----
# Capturing a struct/enum/str/array local was a SILENT MISCOMPILE (`f(0)` on a struct-capturing closure
# returned 0, not 42; check accepted): the first-slice capture params are untyped WORD slots, so a
# captured aggregate is truncated/mis-passed. Now the lift detects a non-scalar capture — a `.field` or
# `[i]` access on a captured var in the lambda body (d_flag_nonscalar_base, threaded through d_cap_free/
# d_cap_free_stmts) — and rejects fail-loud on BOTH paths. Scalar captures (single/multi/multi-stmt)
# unaffected. Typed/by-ref aggregate capture params are a later slice. src neutral → fixpoint 337679;
# reseed. Test: reject_lambda_capture_aggregate.

# ---- reseed: FN-6 capture — AGGREGATE (struct/enum) captures now WORK (typed by-ref params) ----
# A lambda capturing a struct/enum local is no longer rejected: the lift resolves the captured var's TYPE
# by scanning its enclosing binding (`cap := StructLit/EnumLit` → the type name span, d_local_type_span +
# a standalone d_lit_type_span — a nested `match` inside the scan mis-lowered under the seed, the
# doubly-nested-match gotcha), then gives the capture a TYPED by-reference param, so `cap.field` /
# `match cap` in the lifted fn resolve and the injected arg passes the struct/enum local by reference.
# `match`-body lambdas are now FULLY analyzed (arm payload binds collected as locals via the Arm/Bind
# walk; scrutinee + arm bodies scanned for captures) — enum captures via `match` work; the `unhandled`
# fallback now only covers comptime match/if/for. SOUNDNESS preserved: a non-scalar capture whose type
# is NOT a directly-bound literal (e.g. `p := mk(40)`) → hardreject fail-loud; escaping capturer →
# reject; scalar capture → untyped word param. src neutral → fixpoint 338599; reseed.
# Tests: lambda_capture_struct, lambda_capture_enum (accept+run 42); reject_lambda_capture_aggregate
# (fn-call-bound struct → reject).

# ---- reseed: FN-6 capture — comptime-if bodies + prelude-identifier exclusion (soundness) ----
# A capturing lambda with a `comptime if` body was a SILENT MISCOMPILE (the capture inside the comptime
# body was not collected → the `unhandled` decline lifted it with the var unbound → returned garbage;
# sema does not catch it). Fixes: (1) CompIf is now FOLDED/handled like a runtime `if` (d_cap_locals +
# d_cap_free_stmts recurse its branches) — a captured scalar in the kept branch resolves against its
# injected param; (2) CompFor/CompForRange/CompMatch stay `unhandled` but their free vars ARE collected,
# so a CAPTURING one has caps > 0 → d_try_capture rejects it fail-loud (no silent miscompile from an
# un-injected comptime-body capture); (3) PRELUDE namespace identifiers (target/Arch/verify/Ordering)
# are excluded from capture detection (d_is_cap_name) — `target.arch`/`Arch.x86_64` in a condition were
# mis-detected as non-scalar captures → a false hardreject; this also prevents any lambda from
# false-capturing a prelude builtin. src neutral → fixpoint 339093; reseed.
# Test: lambda_capture_comptime_if (accept + run 42).

# ---- reseed: checked bounds for by-ref fixed-array PARAMS + struct-array-param slice-collision fix ----
# (1) A by-reference fixed-array param `a : [T; N]` was NOT bounds-checked (a by-ref param had no static
# count in its slot) → an OOB `a[i]` crashed (SIGSEGV) instead of trapping. The length N is STATIC (from
# the param's own `[T; N]` type) — no passed length needed: the parser now captures N into the param's
# free `pps` slot (was discarded), bind_param records it in the slot's `sns` for a scalar element, and
# emit_index_addr traps an out-of-range index (`cmpq $N; jb; ud2`), like a frame array. `unchecked` drops it.
# (2) FIXED a latent bug it exposed: a struct/enum array PARAM whose element type NAME is 1 char (`[P;N]`,
# snl = len("P") = 1) collided with the runtime-len SLICE marker (`snl == 1`) → the slice bounds check
# read the wrong frame slot as a "length" and mis-trapped even an IN-BOUNDS index. Gating the slice check
# on a scalar element (`eek == 0`) fixes it (a struct/enum-element slice has snl = a type span, not 1).
# src neutral → fixpoint 339391; reseed. Tests: checked_byref_array_param_oob (OOB→132), struct_array_param (in-bounds→42).

# ---- reseed: FN-6 escaping closures via forwarding-HOF inlining (a slice of dyn) ----
# A CAPTURING closure passed to a PURE FORWARDING higher-order fn `app(g, x…){ return g(x…) }` now works
# (was rejected as escaping): the lift detects such a forwarder (d_fwd_hof_arity — its body a single
# `return param0(param1…)`, callee==param0, args==the rest of the params in order) and INLINES the call
# `app(f, a…)` → a DIRECT call `f(a…)` (d_rewrite_fwd_* runs in d_capture_pass before the capture pass),
# so `f` no longer escapes and the existing capture injection carries its captures — scalar AND struct
# captures, multi-arg forwarders. NON-forwarding HOFs (loops / multiple calls, e.g. `g(x)+g(x)`, map,
# filter) still can't carry captures → reject fail-loud (no silent miscompile). KEY BUG (gdb-adjacent):
# an INLINE `match deref(re) { Expr::Call => }` inside d_fwd_hof_arity did NOT fire on a top-level-fn
# body's returned Call (the lean-lower inline-match gotcha) — extracting it to a STANDALONE `expr_call_info`
# helper (its own match) fixed it. General non-forwarding escaping closures still need the fat-value/env
# dyn (a wide ABI refactor — a dedicated session). src neutral → fixpoint 340794; reseed.
# Tests: lambda_capture_via_apply (accept+42); reject_lambda_capture_escape (non-forwarding `twice` → reject).

# ---- reseed: built-in narrow-width arithmetic WRAP on x86_64 (§4 value model) ----
# The built-in (non-routed) x86_64 `+`/`-`/`*` now TRUNCATES its result to the operand's narrow width
# (uN/iN, N<64) — `200u8 + 100u8` = 44u8, not the 64-bit 300. Formerly the built-in path computed in
# 64 bits and only an explicit uN(x) conversion truncated, so an inferred/typed narrow local silently
# held the un-wrapped value (a silent miscompile per the value model). lower.al Bin arm: after add/sub/
# imulq, if expr_type_span(operand) is a narrow uN/iN (is_narrowing_conv) emit emit_int_narrow_reg
# (movzbq/movsbq/movl/…). A ROUTED width operator (§2, e.g. num.al addl) truncates itself + returns
# before this path → unaffected (width_wrap_arith stays 2). src/ DOES do a little narrow arithmetic
# (byte-escape helpers etc., all in-range) so its emission shifted → NOT fixpoint-neutral → self-promote
# (Stage2==Stage3 353153, e2e + 3 sweeps green). Test narrow_wrap_builtin (run_x86 — u8 200+100=44<50 → 42).
# FOLLOW-UP: the NATIVE backends (aarch64/riscv64/wasm) built-in narrow arith still does NOT wrap (their
# emit_*_arith + operand-width resolution — the a64_emit_narrow/etc. helpers exist from the conversion
# work; needs a per-backend operand narrow-type resolver). Registered run_x86 so no sweep divergence.

# --- reseed (self-promote): I11/CG-8 checked OVERFLOW guard on `+` (native width) ---
# Native `Bin` path now TRAPS on a checked integer OVERFLOW of `+` at native width (u64/i64/usize/
# isize), dropped under `unchecked`. x86 addq+jnc/jno/ud2; a64 adds+b.cc/b.vc/brk; rv64 add+sltu/
# sign-test+ebreak; wasm operands→value-stack then $__ova/$__ovb/$__ovo + i64.lt_u/sign-test+unreachable
# (nesting-safe). Narrow width keeps its §4 value-model WRAP. POINTER offsetting is expressed via the
# new `rt::addr(base, off)` (unchecked) so address arithmetic (incl. REBASED comptime-synthesized-name
# handles `src + (target-src)`) never reaches the guard — audit found exactly lower_layout::name_tail +
# streq needed it (the rebased-offset path). NOT fixpoint-neutral → self-promote: Stage2==Stage3
# byte-identical, e2e + a64/rv64/wasm sweeps green. Tests checked_add_ovf (run→132) + unchecked_add_ovf
# (run_a64→0). Test wraparound audit: operator_vec2 (.y per-field unchecked) + overload_second_arg.

# --- reseed (self-promote): I11/CG-8 checked OVERFLOW guard on `+` (native width) + rt::addr ---
# Native `Bin` path TRAPS on checked integer OVERFLOW of `+` at native width (u64/i64/usize/isize),
# dropped under `unchecked`. x86 addq+jnc/jno/ud2; a64 adds+b.cc/b.vc/brk; rv64 add+sltu/sign-test+
# ebreak; wasm value-stack→$__ova/$__ovb/$__ovo + i64.lt_u/sign-test+unreachable (nesting-safe).
# Narrow width keeps §4 value-model WRAP. NEW rt::addr(base,off) = unchecked pointer offsetting: the
# compiler's `str_at(src + span)` reads are ADDRESS arithmetic (a REBASED comptime-synthesized-name
# handle `src + (target-src)` wraps modularly; the guard's carry-trap is ASLR-nondeterministic on it),
# so every `str_at((cx.)?src + off)` across all modules routes through rt::addr, plus per-module streq +
# lower_layout name/type scanners. rt::addr is the usize->ptr migration seam. NOT fixpoint-neutral ->
# self-promote: S2==S3 byte-identical, e2e (x3, ASLR) + a64/rv64/wasm sweeps green. Tests
# checked_add_ovf (run->132) + unchecked_add_ovf (run_a64->0); wraparound-audit operator_vec2 +
# overload_second_arg. FOLLOW-UP: slice 1c = `*`/`-` overflow (audit src FNV `*` + usize `-`); then
# narrow-width overflow; full usize->ptr typing migration (retires rt::addr) is its own track.

# --- reseed (self-promote): I11/CG-8 checked OVERFLOW/UNDERFLOW on `-` and `*` (native width) ---
# `-`: x86 subq+jnc(borrow)/jno; a64 subs+b.cs/b.vc; rv64 sltu-pre / signed xor-test; wasm gt_u /
# signed xor-test. `*`: x86 mulq+jnc(unsigned hi) / imulq+jno(signed); a64 umulh/smulh vs asr#63;
# rv64 mulhu/mulh vs srai 63; wasm a!=0 && out/a!=b (div_u/div_s). All dropped under `unchecked`;
# narrow width wraps. NEW: unary `-x` wrapped in Expr.Unchecked by the parser (2's-complement negation
# is modular). NEW: a literal-`0` LEFT operand skips the guard (expr_is_zero) — `0 - N` is negation/
# sentinel, never overflow — covers the pervasive `mut off := 0 - 1` idiom in src/. Pointer DIFFERENCE
# (rebasing `base_abs - src`) routes through new rt::off (unchecked), the dual of rt::addr. FNV-hash `*`
# already `unchecked` in lib/. NOT fixpoint-neutral -> self-promote: S2==S3 byte-identical, e2e +
# a64/rv64/wasm sweeps green. Tests: checked_mul_ovf/checked_sub_ovf (132), unchecked_mul_ovf (2),
# unchecked_sub_ovf (42). After this, I11 arithmetic verification (+,-,*,/,overflow+div0) is met in
# codegen on all four backends; bounds-trap was already done. Remaining I11: narrow-width overflow trap.

# --- reseed (self-promote): I11/CG-8 checked NARROW-WIDTH overflow trap (x86_64) ---
# A checked narrow-typed (uN/iN, N<64) `+`/`-`/`*` now TRAPS if the 64-bit result does not fit the
# width, BEFORE the value-model truncation: unsigned uN via `shr $N` nonzero; signed iN via low-N
# sign-extension (movsbq/movswq/movslq) != full. Dropped under `unchecked` (then the truncation is the
# wrap) and skipped for a `0 - x` negation. x86_64-only (narrow arithmetic is x86-only today; the native
# backends model neither the narrow wrap nor this trap — a follow-up). NOT fixpoint-neutral (src narrow
# arith gains a guard where checked) -> self-promote: S2==S3, e2e green (src byte arith all in-range).
# narrow_wrap_builtin now uses `unchecked` to select the wrap (44 -> 42); checked_narrow_ovf asserts the
# trap (132). This closes I11 arithmetic verification on x86_64 (+,-,*,/,div0,bounds,overflow both widths).

# 2026-07-18 reseed: `unchecked { block }` statement verification-mode form (Grammar §130
# `unchecked (expr | block)`) — a new `Stmt::Unchecked(body, next)` AST variant + parser (p_stmt/
# stmt_starts) + 34 pass arms + the x86 emit toggling VERIFY_CHK around the body. NON-neutral (the
# new arms shift the compiler's own emit by 4 lines: 337803 -> 337807) -> self-promote. Stage2==Stage3
# binary-identical, e2e green, a64/rv64/wasm sweeps clean; verified on the primes benchmark
# (`unchecked { while … }` -> "primes = 78498") + u1 (-> 5). The EXPRESSION form `unchecked <expr>`
# (used pervasively in src/) is unchanged. Enables the spec-correct freestanding benchmarks (with the
# already-merged entry-point _start + bare-exit injection).

# 2026-07-18 reseed: usize->ptr Phase 3 (fold the rebase). rt::addr/rt::off were REAL fns (640
# `call rt__addr` in the compiler's own gas — a call+ret per source access); folded all 649 call
# sites to native pointer arithmetic (`src + off` / `p - base`). Prereq: the x86 Bin emit now SKIPS
# the I11 overflow guard when an operand is a POINTER type (address arithmetic is unchecked BY TYPE,
# CG-8 — via expr_type_span base-name `ptr`, resolves ptr fields too). The 2 INTENTIONAL modular-
# underflow rebase seams (synth_ident_span, subst_enum_ret_span: `base_abs - src`) keep an explicit
# `unchecked` (a `PC.src` in-out-param field the type-based skip didn't cover). NON-neutral (inline
# arithmetic replaces the calls: 337807 -> 337991, 640 -> 0 `call rt__addr`) -> self-promote.
# Stage2==Stage3, e2e + a64/rv64/wasm sweeps green. Completes usize->ptr (Phase 1 relabel + Phase 3
# fold): address arithmetic is now native + unchecked by type, not by the rt::addr helper.
#
# --- reseed (self-promote): nested enum-in-enum copy — type a match payload binding in collect_slots ---
# 2026-07-19 reseed: `collect_slots`' `Stmt::Match` arm now binds a SINGLE struct/enum-typed payload
# binding as a real aggregate slot (ek 2/3, via variant_payload_type), so a `j := <payload binding>`
# inside the arm infers the payload's enum/struct type. Was: only emit_match aliased the payload type,
# so the collect-time `:=` bound `j` scalar and a later `match j` read word 0 -> the wrong arm (0). The
# added slot entry shifts svec_len-based offsets of every following local, so `src/`'s own enum-payload
# matches re-emit -> NON-neutral (seed != Stage1, 352056 -> 353700 GAS lines). CROSS-BACKEND SAFE: all 3
# sweeps clean (emit_match re-aliases per arm on every backend, so the collect reservation is unused at
# emit). Self-promote: Stage2==Stage3 byte-identical + e2e (nested_enum_copy=42) + a64/rv64/wasm sweeps
# green. (Batched with the fixpoint-neutral non-x86 shift-signed-inference fix, committed separately.)

# --- reseed (self-promote): multi-word enum-RETURN ABI beyond 2 words (nested-enum payload) ---
# 2026-07-22 reseed: an enum RETURNED from a call whose payload is itself a MULTI-WORD enum
# (`R.Fail(Err.Bad(x))`, R = disc + Err = 3 words) now delivers + stages the WHOLE payload, not just
# disc + payload[0] (2 words). Three x86 sites: (1) emit_enum_value's EnumLit arm widens `pw` for a
# nested-enum payload via the new `payload_enum_words` (EnumLit/enum-Var → `1 + enum_inst_words`),
# reusing the existing `pcall` register-SHIFT path (the inner enum's words ride %rdx.. whole); (2) the
# expression-match call-staging and (3) the statement-match call-staging both now copy EVERY returned
# word (word k in emit_retreg(k) → scratch slot tbc+1-k, the down-growing layout) instead of only
# %rax+%rdx. NON-neutral (355457 -> 355465 GAS lines: src/ returns enums like Result/ParseErr whose
# payload is a multi-word enum, so the RETURN emit changed) -> self-promote. Stage2==Stage3
# byte-identical + e2e (enum_ret_nested_payload/_direct = 42) + a64/rv64/wasm sweeps green (the two new
# tests trap on non-x86 — allowed; the change is x86-only). Unblocks the structured-error pattern
# (`Result`/`ParseErr` by value) and the §5 ParseErr parse-diagnostic (its inner payload no longer
# truncates). enum_max_arity already recurses into nested-enum payloads, so the binding-slot RESERVE
# was already correct; only the register DELIVERY + call-staging COPY truncated.
#
# Reseeded 2026-07-22 (self-promote) — DIRECT deref-of-field field READ. A `deref(o.p).f` where `o.p`
# is a `ptr(<opt mut> Struct)` struct FIELD now resolves the pointee's field INLINE, with no
# intermediate `n := o.p` binding — the idiomatic linked-list / tree walk spelled directly
# (`deref(node.next).val`). New `deref_field_ptrstruct_span` (the READ dual of `deref_field_struct_span`,
# which handles the `x := deref(o.p)` BINDING) + a branch in the scalar field-read arm that evaluates the
# field's pointer value then loads the pointee field at `fi*8(%rax)` (the same ascending pointee layout
# as the ek-7 `deref(p).f` and `deref(<call>).f` reads). NON-neutral (355901 -> 355904 GAS lines): the
# ONE src/ site of this shape — `deref(v.arena).base` in sema.al's lvec_push, previously latently
# mis-lowered (per the arena_base comment) but on a grow path unexercised during self-compile — now
# lowers CORRECTLY through the new branch, so the emit changed -> self-promote. Stage2==Stage3
# byte-identical + full e2e (new deref_field_direct = 42) + a64/rv64/wasm sweeps green (deref_field_direct
# traps on non-x86 — allowed; the x86 field-read emit is the deliverable, other backends are a follow-up).
#
# Reseeded 2026-07-24 (self-promote) — UNSIGNED ORDERING COMPARISON fix (I11 / signedness). The
# non-inline binary-op fallback in lower.al emitted SIGNED setcc (`setl`/`setg`/`setle`/`setge`)
# UNCONDITIONALLY for `<`/`>`/`<=`/`>=`, so a `u64`/`usize` comparison whose operands straddle 2^63
# read the high-bit operand as NEGATIVE and evaluated WRONG (`0 < u64::MAX` was FALSE — a latent silent
# miscompile). New positive, CONSERVATIVE `is_unsigned_expr`/`is_unsigned_cmp` (the DUAL of
# `is_signed_expr`): when BOTH operands are PROVABLY unsigned (base type u8/u16/u32/u64/usize) the
# fallback now emits the UNSIGNED setcc (`setb`/`seta`/`setbe`/`setae`); every signed/unknown operand
# keeps the SIGNED default, so the compiler's own `isize` comparisons (which go negative) are unchanged
# in behavior (a naive default-flip broke self-build precisely because `is_signed_expr` misses some).
# NON-neutral (379027 -> 379027 GAS lines; exactly 42 comparison sites flipped setl->setb / setg->seta /
# setle->setbe / setge->setae — all proven-unsigned u64/usize compares of small values, so byte-changed
# TEXT but identical runtime behavior). Stage2==Stage3 byte-identical + full e2e green (new
# checked_unsigned_cmp = 42: all four orderings across 2^63 correct + signed -1<0 still correct) +
# a64/rv64/wasm sweeps clean (no silent miscompiles). x86 fallback only; the a64/rv64 backends keep the
# always-signed ordering pending their own fix (checked_unsigned_cmp is run_x86, sweep-excluded).
#
# Reseeded 2026-07-31 (self-promote) — REGISTER ALLOCATION NOW DEFAULT-ON for the scalar-leaf shape
# (regalloc COMMIT 3). Commit 1 (421aaba) landed a dormant instruction-IR + linear-scan allocator;
# commit 2 (f04db84) wired an emit-from-IR path for the scalar-leaf / `unchecked` shape behind an
# `ALATYR_RA=1` env flag (default OFF → fixpoint-neutral). This reseed FLIPS the default: `emit_fn`
# register-allocates the scalar-leaf shape on EVERY build with no env var; `ALATYR_RA=0` is retained
# as an OFF escape hatch (forces the old text-stack-machine path, for debugging). `ra_env_init` now
# defaults RA_ON=1 and only CLEARS it on an `ALATYR_RA=0` /proc/self/environ entry. Because the
# compiler's OWN scalar-leaf fns are now register-allocated, this is a NON-neutral codegen change (the
# old default-off seed emits different GAS), so — exactly like the 2026-07-17 peephole_gas reseed — the
# seed is SELF-PROMOTED to the convergent default-on fixpoint: seed(old,default-off) builds src ->
# Stage1 (behaves default-on, bytes from the old seed), Stage1 builds -> Stage2 (its own fns now
# register-allocated) != Stage1, Stage2 builds -> Stage3 == Stage2 == Stage4 BYTE-IDENTICAL (allocator
# is DETERMINISTIC — the reseed precondition). Stage2 promoted to seed/alatyr; post-reseed fixpoint
# seed == Stage1 == Stage2 GREEN (537763 GAS lines, up from 379027 — the register-allocated scalar-leaf
# emission is more verbose per fn but runs tighter loops). RUNTIME WIN (the deliverable): primes 0.430s
# -> 0.119s (~3.6x, parity with C) with NO env var; `ALATYR_RA=0` reverts primes to 0.430s (escape
# hatch verified). arraysum 0.320s -> 0.320s (its hot loop is array-indexing, not the scalar-leaf shape,
# so unaffected). COMPILE-TIME COST: self-build ~13.0s (default-off seed) -> ~23.9s (default-on) — the
# per-fn allocator pass adds compile time; the trade is faster EMITTED programs, not faster compilation.
# check rc=0; full e2e all green; a64/rv64 sweeps match=112, wasm sweep match=110, all "no silent
# miscompiles". Rebuilds from the rs-ancestor lineage as usual. Next regalloc lever: widen the admitted
# shape beyond scalar-leaf, and reclaim the compile-time cost (the allocator per-fn overhead).
#
# Reseeded 2026-07-31 (self-promote) — CHECKED SCALAR ARITHMETIC WIDENING (regalloc COMMIT 4). The
# scalar-leaf shape previously required every `+`/`-`/`*` to sit under an `unchecked` scope (so no I11
# overflow guard was emitted); most real Alatyr code is CHECKED (the default), so ordinary scalar loops
# fell to the text path. This reseed WIDENS the shape to model CHECKED `+`/`-`/`*` in the register-
# allocated IR: each op is followed by an inline overflow guard — `add/sub` → `jno/jnc CONT; ud2; CONT:`
# (signed → `jno`, unsigned → `jnc`); signed `*` → `imul + jno`; UNSIGNED `*` → 1-operand `mul` (rdx:rax,
# CF on overflow) `+ jnc` — the EXACT trap the text path emits. New IR opcode 13 = `ud2` (a dead-end, no
# CFG successor); new jcc codes jno(10)/jnc(11); the op+guard is an ATOMIC unit (the only thing the
# allocator schedules between them is a spill STORE, a `movq` that preserves OF/CF), and the op's result
# stays live across the `CONT:` block boundary. `/`/`%` still require `unchecked` (div-by-zero / INT_MIN
# guards deferred) → a checked division falls to the text path unchanged. CORRECTNESS (I11): a register-
# allocated checked op TRAPS on overflow exactly as the text path — verified `checked_add/mul/sub_ovf`
# stay 132, plus standalone leaf-fn traps (a register-allocated `mul3(u64::MAX-adjacent)` → SIGILL 132,
# `unchecked` wraps, valid inputs compute). SOUNDNESS FIX (found via the reseed's own Stage2 crash): the
# shape now REJECTS any fn that reads/writes a MODULE GLOBAL (`ir_name_is_global` over mut_global_value /
# module_const_value) — the checked-`+` widening had let `ir_fresh_vreg`'s `IRV_NEXT = IRV_NEXT + 1` in;
# the IR treated the global as a vreg (uninitialised garbage → a SIGILL in ra_rw_operand). The inst/label
# budget now counts checked-guard bins separately (IRP_NCHK) so an UNCHECKED-only fn keeps the tight
# estimate — is_prime stayed admitted (primes 0.119s, C-parity, 78498). NON-neutral (the self-build's
# own `nstack_args` — a checked `nvals - 6` — is now register-allocated; +1 regalloc'd fn, 2 total in the
# self-build), so seed SELF-PROMOTED to the convergent Stage2: seed(old) -> Stage1 -> Stage2 != Stage1,
# Stage2 == Stage3 == Stage4 BYTE-IDENTICAL (deterministic). Post-reseed fixpoint seed == Stage1 ==
# Stage2 GREEN (538476 GAS lines, ~10 fewer than the pre-widening 538486 — regalloc removes stack churn).
# check rc=0; full e2e all green (all checked-arith trap tests); a64/rv64 sweeps match=112, wasm sweep
# match=110, all "no silent miscompiles". Rebuilds from the rs-ancestor lineage as usual. Next: checked
# division guards + non-leaf shapes.

# 2026-08-05 RESEED (regalloc for-over-Vec-LOCAL): scalar-leaf register allocation extended to a
# `for x in v` loop over an arena-backed Vec LOCAL (hybrid-barrier: base=arena.base+idx and len hoisted
# once into vregs, loop-carried index, indexed element load; the Vec build is a whitelisted text barrier).
# Narrowed predicate (whitelist mmap/with_capacity/new/arena_over/push barrier calls + admit general
# barriers ONLY in an arity-0 fn that also has a register-allocated for-over-Vec-local + fail-loud slot
# guard) so NO fmt/display/print fn is admitted. seed(old) -> Stage1 -> Stage2 != Stage1, Stage1 == Stage2
# == Stage3 BYTE-IDENTICAL (deterministic, 564314 GAS lines). Post-reseed fixpoint seed == Stage1 ==
# Stage2 GREEN; full e2e all green (print_* tests exit 42 with RA on); a64/rv64 sweep match=118, wasm=116,
# no silent miscompiles. arraysum hot loop now 11 insns/iter, zero per-iteration frame reloads. Next:
# v.push-in-loop + alloc::with/fmt::print barriers for the full arraysum _start shape.

# 2026-08-05 RESEED (regalloc arraysum _start megashape, 6e): the scalar-leaf RA path now admits the
# FULL arraysum shape — a `v.push` WHILE-loop text-barrier, barriers-not-first (accumulator declared
# before the build), an `alloc::with` block barrier, and a trailing `fmt::print` barrier — with the
# scalar for-over-Vec sum-loop register-allocated (base/len/idx/element register-resident, 13 insns/iter;
# the text path reloaded all of them every iteration). Barriers sync-store modeled scalar vregs to their
# slots before each op-24 splice; emit_fn_ir reserves the text scratch pools when a general barrier is
# present. The VEC-SHAPE final gate (arity-0 fn that also has a register-allocated for-over-Vec-local) is
# the sole narrowing → no fmt/display/print fn is ever admitted (print_* e2e tests stay 42 with RA on).
# seed(old) -> Stage1; Stage1 == Stage2 == Stage3 BYTE-IDENTICAL (deterministic, 567881 GAS lines);
# self-promoted to Stage2; post-reseed fixpoint seed==Stage1==Stage2 GREEN; full e2e all green; a64/rv64
# sweep 118, wasm 116, no silent miscompiles. FOLLOW-UP: hoist the accumulator into a vreg across the
# for-over-Vec loop (sum currently spills because its live range spans the surrounding barriers) → the
# full ~6x arraysum headline. Tests: arraysum_start, for_over_vec_regalloc (both 42, RA + text agree).

# 2026-08-05 RESEED (regalloc accumulator-hoist): the arraysum for-over-Vec sum-loop now keeps the
# ACCUMULATOR register-resident across the loop (ir_find_accum identifies the unique modeled scalar that a
# body Assign reads-and-writes and isn't the element/idx; ir_lower_vec_for loads its slot into a fresh
# loop-carried vreg before the loop and stores it back after, preserving the barrier-sync contract — pre-
# loop barriers see the initial value, the trailing print barrier sees the final sum). Sum no longer
# round-trips to its frame slot each iteration → 13->11 insns/iter, the only in-loop memory ref is the
# element load. seed(old)->Stage1; Stage1==Stage2==Stage3 byte-identical (568397 GAS lines, deterministic);
# self-promoted to Stage2; post-reseed fixpoint seed==Stage1==Stage2 GREEN; full e2e all green (print_*=42
# RA on); a64/rv64 sweep 118, wasm 116, no silent miscompiles. Residual (separate follow-ups): the 3-insn
# sum+x (mov;add;mov) = copy-coalescing; the 3-insn address recompute = lea/strength-reduction.

# 2026-08-05 RESEED (regalloc register/move COALESCING — broad code-quality): a conservative
# move-coalescing pass in the scalar-leaf allocator. ra_interfere (Chaitin test over per-instruction
# LIVEOUT/LIVEIN, excluding the copy's own def) + ra_crosses_barrier (declines a merge where either vreg
# is live across a full-clobber barrier op14/23/24 — such a value MUST spill; fusing it with a register
# temp would let the barrier clobber it) + guarded greedy ra_coalesce (vreg<->vreg only, kept only if it
# STRICTLY lowers the emitted insn count, else reverted; deterministic IR-index order) + self-move
# elimination at render (movq %rX,%rX skipped). Clean-slate reset of interval/assign/spill state at the
# top of ra_intervals (the coalescer reallocates a fn many times). Two bugs found+fixed in bring-up:
# barrier-crossing miscompile (the ra_crosses_barrier gate) and stale-interval regression (the reset).
# WIN: arraysum hot loop `sum += x` 3-insn chain (mov;add;mov) -> single addq (11->9 insns/iter); barrier-
# free leaves also win (ra_bitwise 16->14). Monotonic-improvement guard: every fn same-or-fewer insns.
# seed(old)->Stage1; Stage1==Stage2==Stage3 byte-identical (570081 GAS lines, deterministic); self-promoted
# to Stage2; post-reseed fixpoint seed==Stage1==Stage2 GREEN; full e2e all green; a64/rv64 sweep 118,
# wasm 116, no silent miscompiles. Remaining perf tail: lea/folded-addressing (the 3-insn addr recompute).

# 2026-08-05/06 RESEED (regalloc FOLDED scaled-indexed addressing): the RA'd for-over-Vec/slice/array
# element load now emits a single x86 scaled-index memory operand `movq (%base,%index,8),%dst` (opcode 25)
# instead of the `mov;imul $8;add;load` triple. Required threading a THIRD operand column (O2, kind None
# for every other op) through the allocator — liveness/interference/coalescing/callee-save/rename all
# extended; ra_rewrite reuses the two reserved spill temps (dst reuses base's temp since the load consumes
# base before writing dst → no third temp). ir_lower_array_for folds only when estride==1, else falls back
# to mul/add/load (non-word stride, fail-safe). WIN: arraysum sum-loop 9->6 insns/iter (the 3-insn address
# recompute collapsed into the addressing mode); every RA'd indexed loop benefits. seed(old)->Stage1;
# Stage1==Stage2==Stage3 byte-identical (571785 GAS lines, deterministic); self-promoted to Stage2 (a pure
# codegen change — the frozen seed still compiles new src, NO rs-ancestor rebuild); post-reseed fixpoint
# seed==Stage1==Stage2 GREEN; full e2e all green; a64/rv64 sweep 118, wasm 116, no silent miscompiles.
# arraysum hot loop is now register-resident + coalesced + folded: 36 (text baseline) -> 6 insns/iter.

# 2026-08-13 AUDIT-SELFHOST-GAS ROOT FIX + RESEED. The frozen-seed "manifest text spliced into an
# instruction" corruption (any src/ addition made the seed emit malformed GAS; ROADMAP Priority 0,
# blocked all src/ feature lanes) was a BUILD-ARENA OVERFLOW: compile_files_mode's tar/na/tokar were
# 256 MiB and `rt::bump` does NOT bounds-check (rt.al:35, `a.off += n`), so once the grown src pushed a
# build allocation past 256 MiB it silently overran into the adjacent manifest buffer, splicing package.al
# bytes into the emitted GAS near program end (wat__emit_*). Bisect: first-bad a14a4c7 (2026-08-11, +22
# lines) — a pure cumulative-size threshold, NOT a bad reseed (a4d993b^ and a4d993b both build a trigger
# clean). The fleet's "enlarge 256->512 didn't help" failed because they tested with the OLD 256-MiB seed;
# the fix only takes effect after a RESEED. FIX: driver.al build arenas 256->512 MiB + this reseed.
# Verified: seed==Stage1==Stage2==Stage3 byte-identical (667539 GAS lines); a code-addition trigger now
# builds CLEAN (blocker CLEARED); full e2e green; a64/rv64/wasm sweeps no silent miscompiles.
# Follow-up hardening: make rt::bump fail-loud on overflow so a future capacity breach traps, not corrupts.

# 2026-08-13 RESEED (TOOL-6 Step 1b-ii, per-module block reorg). emit_program now emits per module a
# contiguous .rodata(strings)+.text(reachable fns) block (instances trail as a separate .text block),
# instead of all-rodata-then-all-text. Assembler/linker merge same-named sections -> behaviour-identical
# binary; the .s is now physically per-module (the structure the .o split needs). rb/pb reachability
# bitmaps moved to the mar arena (below the emit_hw per-fn scratch high-water) to survive the merged loop.
# seed(old) -> Stage1 (+35 lines of per-module .section headers) -> Stage2; Stage1==Stage2==Stage3
# byte-identical (670470); post-reseed fixpoint seed==Stage1==Stage2 GREEN; full e2e + a64/rv64/wasm
# sweeps clean. Next: 1b-iii fold field-name .rodata + .data into blocks; 1c the actual .o split (driver).

# 2026-08-13 RESEED (TOOL-6 Step 1b-iii, fold field-name .rodata + .data globals into per-module blocks).
# emit_program no longer emits the field-name .rodata and the .data globals as two whole-program leading
# blocks; each is folded into its owning module's per-module block in the merged loop (using the tm range's
# (start,count) -- no new mar buffer). A module block is now .section .rodata (string-lits + field-names) +
# .data (that module's globals) + .text (reachable fns), contiguous per module. Removing the two extra
# module_decl_ranges call sites + their outer loops shrank emit_program's own body: 670470 -> 670303 lines.
# Assembler/linker merge same-named sections -> behaviour-identical binary. seed(old) builds Stage1;
# Stage1==Stage2==Stage3 byte-identical (670303); post-reseed fixpoint seed==Stage1==Stage2 GREEN; full e2e
# + a64/rv64/wasm sweeps clean. The .s is now fully per-module-contiguous -- the input the 1c .o split needs.

# 2026-08-13 RESEED (TOOL-6 Step 1c-alpha, globalize cross-module symbols). Every emitted fn label
# (emit_fn_ir RA path, classic emit_fn incl. generic-instance + overload-suffix + @test, emit_syscall_fn)
# and every .data module global now emits `.globl <name>` before its `<name>:` definition, so a
# cross-module reference resolves once the single .s is split into per-module .o (1c-gamma). Over-
# globalizing is a no-op in the single-.s build (as/ld accept the redundant directive on a locally
# defined symbol). ~2255 .globl directives added; 670303 -> 672754 lines. seed(old) builds Stage1;
# Stage1==Stage2==Stage3 byte-identical (672754); post-reseed fixpoint GREEN; full e2e + a64/rv64/wasm
# sweeps clean. Next: 1c-beta (emit_program records a per-module span table as side-metadata, NEUTRAL).

## 2026-08-15 — RESEED: view Var-to-Var copy (`t := s` for a `str`/`Slice(T)`) no longer drops the view.
# `t := s` where `s` names a 2-word {ptr,len} view matched NO aggregate branch of Stmt::Assign — var_agg_info
# reports ek 0 for a str slot (ek 4) and a slice slot (ek 5) — so collect_slots reserved ONE word and the emit
# took the generic scalar store: word 1 was never written (`t.len` read the neighbouring slot => 0), and for a
# PARAM source (whose slot holds a POINTER to the caller's pair) the single stored word was that block address,
# so the data pointer was wrong too. Narrow elements survived by accident: bind_param recognizes a view only for
# a known-scalar element set, so Slice(u8)/Slice(u32) bound as an ordinary 2-word STRUCT and copied fine.
# Fix (src/lower.al): view_var_kind + view_dest_is_local gate a 2-word reservation and route the store through
# the existing emit_str_pair / emit_pair_field_store.
#
# WHY IT NEEDED A RESEED — the compiler was miscompiling ITSELF in four places, and the GAS delta is exactly
# those 4 sites x 4 lines (the previously-dropped len-word copy; no slot-offset shifts anywhere):
#   * src/aarch64.al, src/riscv64.al, src/wat.al — `*_operand_narrow`: `mut r := ""` ... `r = nn` left r.len 0,
#     so the following `if r == ""` was ALWAYS TRUE and the param-derived narrow type was silently discarded.
#   * src/cli.al — manifest_profile_flags: `mut dv : str = mf_token(...)` ... `dv = ov` gave a per-profile flag
#     OVERRIDE the DEFAULT's length.
# seed(old) builds Stage1; Stage1 == Stage2 == Stage3 byte-identical GAS (731654 lines); Stage2 == Stage3
# binaries (sha d2543e7e...); full e2e green (1203 ok) + a64/rv64/wasm sweeps clean under Stage2.
# Locked by test/view_var_copy.al (42) and test/view_var_reassign.al (11) — both fail on the old seed.

## 2026-08-15 — RESEED: MODULE-LOCAL rodata label namespaces (the prerequisite for a per-module emit cache).
# `.Lstr<N>` was a single literal counter threaded across modules IN PARSE ORDER, and `.Lfld`/`.Lflt` keyed on
# ABSOLUTE offsets into the concatenated source buffer. Measured consequence: adding ONE string literal to
# module 4 changed 13 of the 19 per-module GAS blocks — and almost every emit change in this compiler adds a
# `push_str(sb, "…")`. That made per-module invalidation track PARSE ORDER rather than the meaning of the edit,
# which would have halved the value of any incremental cache.
# Scheme: `MODTAB` holds two monotone non-decreasing bases per module (source-offset base, label-index base),
# module 0 pinned to 0; every label emits as `(m(k), k - base[m(k)])`. Label-index bases are recovered by
# REPLAYING the real .rodata walk in a silent scan mode, so no match arm can be missed.
#   .Lstr<N>   -> .Lstr<m>_<n>      .Lflt<off> -> .Lflt<m>_<n>      .Lfld<off> -> .Lfld<m>_<n>
# UNIQUENESS is unconditional, not empirical: for any non-decreasing base array with base[0] == 0 the map
# k -> (m(k), k - base[m(k)]) is INJECTIVE (recover k = base[m] + n), so this is a pure RENAMING of the old key
# — distinct labels stay distinct, equal stay equal. Every subtle property of the old scheme therefore survives:
# the HOF-clone (fnpos+1)*1000000 renumber, the .Lflt dedup, the `lbl % 1000000 >= 500000` embed marker, and
# cross-module references from inlined bodies and monomorphized instances. A wrong base can only cost cache
# precision, never correctness.
# Invalidation radius after (scripts/incr_probe.sh blast, 19 blocks): body edit 1, comment 0, layout edit 4
# (its users), ADDED STRING LITERAL 13 -> 1.
# seed(old) builds Stage1; Stage1 == Stage2 == Stage3 byte-identical GAS (776233 lines) AND byte-identical
# binaries (sha 138a142c…); full e2e green (1244 ok) + a64/rv64/wasm sweeps clean under Stage2.
# Landed together with the per-module .o split unblock (a 64-byte name StrBuf, NOT the codegen fault it was
# long believed to be) — `ALATYR_OSPLIT=1` builds green, 19 objects, .text/.rodata/.data byte-identical to the
# single-.s binary. REMAINING absolute-offset key: a lifted lambda's `<module>__lam<fnpos>` symbol.

## 2026-08-19 — self-promote: CG-13 (one failure mechanism for the checked-guard family) + CT-12
# Reseeded from `target/stage2` (sha256 7512602a5ef1a49c9d1b80d0ee94b60ff0473e10a042dd0eafdb59ffeb98326e),
# NOT from the frozen Rust ancestor. Two source changes made the old seed unable to reproduce the tree:
#   • CG-13 — division by zero and `MIN / -1` now emit the language's direct inline trap (`ud2` on x86,
#     `brk #0` on a64, `ebreak` on rv64) from a guard placed BEFORE the divide, on both the text and the
#     register-allocated path, with the guard elided for a provably positive literal divisor. Previously the
#     hardware decided: x86 faulted with `#DE` (exit 136 vs the overflow guard's 132) while a64/rv64 did not
#     fault at all — `i64::MIN / -1` exited 0 with a WRONG value there, a silent miscompile.
#   • CT-12 — a failed checked guard during comptime evaluation is a located diagnostic (sema/driver only,
#     fixpoint-neutral on its own).
# 3-stage evidence: seed(old)=882537 lines emitted; Stage1 == Stage2 == Stage3 GAS byte-identical at
# 882576 lines; stage2 == stage3 BINARY byte-identical (sha above). GAS delta seed→Stage1 read line by line:
# +9 `ud2`, +7 `testq`/`jnz`, +3 `cmpq`/`jne`, +1 `movq`; `divq`/`idivq` counts unchanged (103/14) — the delta
# is guard insertion at 9 of the compiler's own divide sites and nothing else, so no latent self-miscompile
# surfaced in this promote.
# Gates under Stage2: full e2e green; a64_sweep match=209 trap=293 reject=110, rv64_sweep match=203 trap=300
# reject=109, wasm_sweep match=216 trap=388 reject=8 — each run standalone, all "no silent miscompiles"
# (the `scripts/sweeps.sh` a64→rv64 sequencing flake is pre-existing and reproduces on an unmodified tree).

## 2026-08-19 — self-promote #2: nested-block tail position (a general silent miscompile) + path dependencies
# Reseeded from `target/stage2` (sha256 d07abf41d97853d2302364b46b8dcf896d01a2f4e2fee0787873f77f7aa4ff45).
# The source change the old seed could not reproduce: in `emit_stmts`, `Stmt::ExprStmt` delivered a bare
# expression as the FUNCTION's return whenever `cx.tail and nx == 0`. `cx.tail` is set once per function, but
# `nx == 0` holds at the end of EVERY statement list — so a bare CALL as the last statement of a `while`/`for`/
# `loop` body, an `if` branch, a `match` arm, `unchecked` or `alloc::with` was emitted as that function's
# return: `jmp` to the epilogue, and for a void callee the call disappeared entirely (replaced by the default
# `pushq $0`). Measured before the fix: a void call last in a `while` body made a value-returning function
# exit 255 instead of 31, compiling with rc 0 — a silent wrong value, the one forbidden outcome (I11).
# `Stmt::CompIf` already had the save/restore discipline; every other nested-block arm now does too.
# GAS delta seed→Stage1 (+14 lines) read instruction by instruction: **-37 `jmp`** (37 sites inside the
# compiler where a trailing nested call silently jumped to the epilogue), **+3 `call`** to `mf_config_error`
# (two `manifest_profile_flags` diagnostics — a profile flag with no declared type, and a default not matching
# its type — had been swallowed by exactly this bug), plus their argument setup (+24 movq, +12 leaq, +6
# pushq/popq). Nothing else changed: this promote is guard-free and purely the tail-position correction.
# Landed with it: path dependencies (alias namespace `d__math__answer`, located diagnostics for a git source /
# a dependency without a manifest / a nameless `Dependency`, and `../dep` no longer normalized to `dep`).
# 3-stage evidence: seed(old) emitted 884413 lines; Stage1 == Stage2 == Stage3 GAS byte-identical at 884427;
# stage2 == stage3 BINARY byte-identical (sha above).
# Gates under Stage2: full e2e green; `scripts/package_cli_test.sh` green (23 ok / 0 FAIL); a64_sweep
# match=209 trap=293 reject=110, rv64_sweep match=203 trap=300 reject=109, wasm_sweep match=216 trap=388
# reject=8 — each standalone, all "no silent miscompiles", byte-for-byte the same counts as promote #1 (no drift).

## 2026-08-19 — self-promote #3: carry the envp fix INTO the seed (emission-neutral)
# Reseeded from `target/stage2` (sha256 43765d66020206eab8c2a4e3c44925d875e0d7a5a4c2c664b0e5972a47f93e8d).
# This promote is NOT required for reproducibility — `seed == Stage1 == Stage2 == Stage3` at 889773 lines
# BEFORE it, i.e. the old seed already reproduced the tree byte-for-byte. It carries a BEHAVIOUR fix into the
# bootstrap binary: the old seed corrupts its own `execve` envp whenever the environment exceeds ~64 KiB, so
# `scripts/fixpoint.sh` and every sweep failed at "seed builds Stage1" in such a shell, with the misleading
# message "the assembler (`as`) rejected the emitted assembly" although `as` never ran. Verified before the
# promote: `env BIGVAR=<80000 bytes> seed/alatyr build package.al` -> rc 13; after: 5/5 builds rc 0.
# The defect: `read_proc` capped /proc/self/environ at 65528 bytes, truncating mid-entry so the last entry
# had no NUL; `build_envp` sized its array by the NUL count but looped once per ENTRY, writing the terminating
# word 8 bytes past its reservation — into `resolve_in_path`'s $PATH probe strings. Boundary bisected to the
# byte (environ 65407 ok, 65707 fails). Fixed by bounding the fill loop by the sizing count (and trapping on
# an unterminated buffer), sizing regular files from the file, and reading the environment ONCE (ARG_MAX) as
# a parameter instead of re-reading it into the arena the caller's envp was just built in.
# Also carried: split toolchain diagnostics — 19 could-not-run-the-tool (with the child's execve errno via a
# CLOEXEC pipe2), 13 the-tool-rejected-the-input, 11 not-on-PATH, 21 environment-not-read-whole; and the
# `ambient_paths` source scan no longer clips a user file at 512 KiB (`src/lower.al` is 1 858 061 bytes, so
# the library-injection scan had been seeing 28% of it — output-neutral by luck, not by design).
# Gates under Stage2: full gate GREEN — fixpoint, `e2e: all green`, sweeps STATUS=RAN with a64 210/296/111,
# rv64 204/303/110, wasm 217/392/8, each `missing=0 corpus=617`, no silent miscompiles.

## 2026-08-20 — self-promote #4: a bare call now resolves up the ancestor chain (Modules §3)
# Reseeded from `target/stage2` (sha256 ae7a91047317d442d54a65316cf12397398d6af079dd774af25a420e05011cb6).
# The defect: `mod_head_matches` (src/lower.al:355) matched the calling module or a last-segment lib path but
# NEVER the ancestor chain, so `callee_decl_idx`'s fallback took the FIRST same-named declaration in decl
# order — an unrelated module's non-`pub` duplicate, which §3 makes unnameable from there. A generic
# instantiation had the same defect with the opposite tie-break (LAST wins). Measured: a child calling bare
# `helper` emitted `call aother__helper` and returned 22 instead of 42, on the frozen seed too. Fixed by one
# shared rank (`callee_mod_rank` = own module, then ancestors nearest-first) across `callee_decl_ranked`,
# `generic_decl_of` and `mark_name`, so DCE retains the declaration the resolver actually calls. Ambiguity is
# now a located reject; the deliberate lib-path and unique-declaration leniencies are preserved (the whole
# tree leans on them for `push_str`→`rt`, `str_at`→`base__str` and every `m := path` binding).
# GAS delta seed→Stage1 read in full: 488 changed CALL EDGES and nothing else — every one a callee module
# change, and 5 of them were latent wrong-module bindings inside `src/` itself, each behaviour-equivalent to
# what it replaced and therefore invisible to every existing gate: `driver`'s `streq`→`aarch64__streq` (9
# sites) and `decl_get`→`aarch64__decl_get`; `riscv64`'s `param_find`→`aarch64__param_find` (3 sites, where
# `wat`'s copy differs materially); `decl_at`→`wat__decl_at__Decl` (181); `base_type_name` (47); `node_ptr`
# (13). By module: wat 1265→1025, lower_layout 1558→1639, driver 670→717, aarch64/riscv64 +17 each,
# lower 6213→6262. Callers 10668→10669 (the new reject helper); none removed.
# 3-stage evidence: seed(old) emitted 922441 lines; Stage1 == Stage2 == Stage3 GAS byte-identical at 922664;
# stage2 == stage3 BINARY byte-identical (sha above).
# Gates under Stage2: e2e all green (0 FAIL); sweeps STATUS=RAN, missing=0, corpus 622 — a64 210, rv64 204,
# wasm 218 (up 1: one program stopped trapping). New whole-program invariant `scripts/callee_module_check.sh`
# (with a gate-of-the-gate so it cannot go vacuous) reports 0 violations and 3 NONPUB reaches — the three
# backends bare-calling non-`pub` `lower::tuple_typearg_span`, which cannot be closed without a module cycle.
# NOT fixed here and still silent: bare TYPE resolution is module-blind and LAST-wins (`struct_decl_of` takes
# no naming module and is memoized by name span alone) — see `P1-TYPE-ANCESTOR` in ROADMAP.md.
#
# Self-promoted 2026-08-21 — the `if / else if / else` chain in VALUE position. `if_is_stmt_form` decided
# statement-if vs tail value-if by peeking for a statement head only inside the FIRST branch's body, so a
# chain whose first branch was a bare call and whose later branches were assignments fell through to "an
# `if` followed only by `}`/EOF is a tail value-if". `p_or` then read the statement branches as VALUES and
# its blind `pc.idx + 1` skips stepped over the `=` signs, drifting the cursor out of the function — which
# surfaced as a parse error about fourteen lines later, at the next top-level-looking line. Two shapes did
# not even fail: they COMPILED CLEAN AND RETURNED THE WRONG VALUE (66 and 62 where 42 is correct, measured
# on all four backends) — an I11 violation that the roadmap had recorded as merely loud. Fixed by applying
# the statement-head peek to EVERY branch of the chain, and by teaching `p_factor`'s if-EXPRESSION to
# recurse on `else if` as the statement path already did.
# GAS delta seed->Stage1 read with `.L` labels normalized (the raw diff is 71509 lines, almost all label
# renumbering below the insertion; normalized it is 1133 lines in SEVEN functions): 208 lines in
# `sema__check_expr` — the one materially changed site and a REAL SELF-MISCOMPILE now corrected. Its
# operand checks at src/sema.al:4118-4120 and 4132-4134 are value-position `else if` chains returning
# `Result`; the old build evaluated the guard into a discarded if-expression and reached the branch body
# unconditionally, so the added instructions are the guard's own store, compare and branch. Latent so far
# (no corpus row moved), but it means the checker's boolean/arithmetic operand validation was not gating.
# The other six are benign void-call chains: lower__collect_slots (11), lower__bind_uninit_slot (7),
# lower__emit_norm_type (3), fmt__emit_fmt_expr (3), sema__ct_lo32 / sema__ct_hi32 (2 each).
# 3-stage evidence: seed(old) emitted 957834 lines; Stage1 == Stage2 == Stage3 GAS byte-identical at
# 957862; Stage2 == Stage3 BINARY byte-identical.
# seed/alatyr SHA-256: d9500140030234e9b9e7054fe7b3bdc425f5a5ac5fae37e9dae52b01c91de353 (see the gate log).

# Self-promoted 2026-08-22 — bounded `read_file_into` and per-function aggregate scratch pools.
# The driver now caps each read by the remaining `StrBuf` capacity and fails at the located buffer
# boundary instead of letting the AST arena overflow on an oversized source file. The lowerer no longer
# charges every function for the widest aggregate in the whole program: it measures the aggregate value
# paths referenced by each function, while retaining the existing nested-call peak scan. On the RA=0
# frame repro, an unrelated small function fell from 128 to 48 bytes and the wide-use function from 176
# to 80 bytes; the default path also kept the unrelated frame narrow, and the wide aggregate repro exits 13.
# The GAS delta was audited: the expected per-function width helpers/call sites, frame and local-offset
# changes, generated label/string shifts, and the bounded driver path were the only changed shapes.
# Three-stage evidence: the old seed emitted 969767 lines; Stage1 == Stage2 == Stage3 GAS byte-identical
# at 971452 lines; Stage2 == Stage3 binary byte-identical. Promoted seed/alatyr SHA-256:
# 0b4ef13fb584b73d7ae5c0026aba1962940b959651c4b7d5f816dbd660680402.
# Gates under the promoted seed: e2e 1687/1687 rows, 2277 assertions, 0 failures; corpus 6140/6140;
# a64 244/300/113, rv64 238/307/112, wasm 246/403/8 (match/trap/reject), all missing=0 and sweeps clean.

# Self-promoted 2026-08-23 — TOOL-15 manifest handle rewrite and TOOL-6 interface-summary filtering.
# The driver now skips the CompFor variant flag (u8, not an Expr pointer) during manifest rewriting;
# split interface summaries omit bookkeeping/monomorphized declaration runs with no visible exports.
# The old seed emitted 1014858 GAS lines; Stage1 == Stage2 == Stage3 emitted byte-identical GAS at
# 1014948 lines, and Stage2 == Stage3 binaries are byte-identical. GAS delta audit found only 90 added
# lines: 30 repeated `.section .rodata`/`.LstrN_0: .ascii "0.1.0"` default-version literals from the
# manifest fixtures; no unexpected code or call-edge changes. Promoted seed/alatyr SHA-256:
# c0703db0fcf057de365e12aee9b973e3575935f38a866fc1098502116d5f4ba3.
# Pre-promote gates under Stage2: e2e 1709/1709 rows, 2361 assertions, 0 failures; a64 246/301/113,
# rv64 240/308/112, wasm 248/404/8 (match/trap/reject), all missing=0 and no silent miscompiles.

# Self-promoted 2026-08-23 — MOD-8 anonymous package-root declarations and TOOL-15 boundary repair.
# The driver now parses a single-file package.al as the anonymous root for ordinary declarations and
# rejects same-scope root duplicates while retaining the distinct manifest-handle/child diagnostic.
# Root synthetic handles are restricted to modules in the consuming package, so dependency d__math
# cannot resolve app.version; the explicit root process module is deduplicated against ambient discovery.
# The old seed emitted 1021380 GAS lines; Stage1 == Stage2 == Stage3 emitted byte-identical GAS at
# 1021417 lines, and Stage2 == Stage3 binaries are byte-identical. The normalized GAS delta contains
# only the expected anonymous _start/process emission, one manifest version literal, and label shifts;
# no unexpected compiler code or call-edge changes.
# Promoted seed/alatyr SHA-256: d35e9fa3618e6dfe19cff82730a0af45014cabf4d9b94d8a81075ce105622d73.
# Pre-promote gates under Stage2/Stage3: e2e 1712/1712 rows, 2383 assertions, 0 failures; corpus
# 6440/6440 across all four backends; a64 246/301/113, rv64 240/308/112, wasm 248/404/8
# (match/trap/reject), all missing=0 and no silent miscompiles.

# Self-promoted 2026-08-26 — bounded live `str`/view fail-loud fence (#21) with the required non-x86
# entry-exclusion regression protection (#93). `emit_str_pair` now rejects a live unsupported operand
# instead of materializing `{0, 0}`, while preserving the dead `Num(-1)` return-tail sentinel and
# unwrapping transparent `unchecked`/`bitcast` views. The non-x86 driver path explicitly prunes the
# package entry for raw WAT/AArch64/RISC-V artifacts as well as cross-target test artifacts; this no
# longer depends on the stale string classification of `D_TEST_MODE`.
# The old seed emitted 1072885 GAS lines; Stage1 == Stage2 == Stage3 emitted byte-identical GAS at
# 1072758 lines. The normalized seed→Stage1 delta was 297 lines in six expected scalar-global recovery
# hunks: `cli__scan_cli_inputs` (`CLI_INPUT_COUNT`), `driver__d_manifest_package_path` (`MODULE_ROOT_N`),
# `driver__dep_root_prefix` (`DEP_ROOTS_N`), `driver__d_compile_file_multi` (`D_TEST_ENTRY_N`), and
# `lower__ctfold__build_flag_scan`/`build_flag_str_eq` (`BUILD_FLAGS_N`); no unexpected call-edge or
# emission change was found. Stage1 GAS SHA-256: 25b6f8073f8729cb33bdb2d159592939a1b2cccd21b8650d88d15350c2ce41c1.
# Stage1 binary SHA-256: c7cb0bd75f70039e2fc3c49e52464c51ce0d4846e27188e8ebcea636f951579d.
# Stage2 == Stage3 binary SHA-256: bae66122abaf370c236dabfa50064db38540db2b6ca0c8c9b712d3eced1e06aa.
# Promoted `seed/alatyr` is Stage2. Pre-promotion merged-object gates: e2e 1862/1862, formatter and
# idiom gate clean, corpus differed only by the four intentional new-fixture pairs, and a64/rv64/wasm
# sweeps had no silent miscompiles.
# Self-promoted 2026-08-27 — standard scalar-field layout for flat ordinary structs (#10). Direct
# scalar fields now use their natural byte widths, alignment, padding and offsets; unsupported
# aggregate/layout forms remain fail-loud. The old seed emitted 1080145 GAS lines; Stage1 == Stage2
# == Stage3 emitted byte-identical GAS at 1080910 lines. The normalized seed→Stage1 delta was 3552
# hunks (5428 added, 4663 deleted) after local labels, frame-pointer displacements, frame allocation
# and immediates were normalized. Changed functions were confined to `aarch64`, `driver`, `fmt`,
# `iface`, `lower`, `lower_attrs`, `lower_layout`, `parser`, `riscv64`, `sema` and `wat`; opcode
# counts changed only in the expected narrow byte moves and frame push/pop, and all 31936 call
# targets were unchanged. Stage1 GAS SHA-256: 85cec5bb1f933e76b4990760bc8ae1660e1caade575023d3c5d2b4b801cbba5b.
# Stage1 binary SHA-256: 7f313d74795e103ee1f4e2efe354e8fa09054dc925c1fd96dfe093c5ed7fc1fb.
# Stage2 == Stage3 binary SHA-256: 5253f180a3e02b81d2ee27bf45e2d1ab0efd8da69e9d97d2e27b85ee9e638995.
# Promoted `seed/alatyr` is Stage2. Pre-promotion merged-object gates: e2e 1893/1893, formatter
# and idiom gate clean, corpus 6832/6832, and a64/rv64/wasm sweeps had no silent miscompiles.

# Follow-up self-promoted 2026-08-27 — completed the #10 standard-layout pointer consumers. The
# first promotion above was held back: its fixpoint was green, but the post-promotion behavioral gate
# exposed 11 regressions. A pointer-returning field read still used the old word offset, and
# `deref(p) = Decl(...)` stored only word 0 after `Decl` entered the natural byte layout. The repair
# uses the shared standard byte-offset oracle and sized stores for direct scalar pointer targets;
# unsupported aggregate pointer stores remain fail-loud.
# Stage1 == Stage2 == Stage3 emitted byte-identical GAS at 1082427 lines; GAS SHA-256:
# 40af11b885aa3b3a2a50fe551ed6536e8b6d518fcc93ff98ef6f72c9e954d45b. Stage1 == Stage2 == Stage3
# binary SHA-256: 01aef87ee1ca35b893edbe37559a2d926b7be6a932dcedebc085f740c69812cd. Promoted
# `seed/alatyr` is Stage2. Full gate: e2e 1893/1893 with 2652 assertions; corpus 6832/6832;
# formatter 1708 programs + 69 modules; idiom findings=55, baseline=69, new=0; sweeps clean:
# a64 265/310/113, rv64 254/321/113, wasm 280/400/8 (match/trap/reject), missing=0.

# Self-promoted 2026-09-07 — an out-of-range `bytes(s)[i]` traps instead of answering the byte that
# happened to follow the string (#416). `str` is `[u8]`, and every other spelling of a view byte read
# already compared the index against the view's runtime length; `bytes(s)[i]`, the spec-canonical
# spelling, was the one that did not, so the read completed and the program exited normally with
# whatever byte sat past the run. Inside an `unchecked` scope the check is dropped exactly as it is for
# every other index.
# The old seed emitted 1202109 GAS lines; Stage1 == Stage2 == Stage3 emitted byte-identical GAS at
# 1205397 lines.
# The normalized seed->Stage1 delta is the cleanest a reseed on this tree has produced: 822 hunks,
# 3288 lines ADDED and ZERO removed — exactly four lines per hunk, and exactly four distinct line
# shapes across all of them (`cmpq %rbx, %rN`, `jb Nf`, `udN`, and the local label). Every insertion
# sits immediately before a `movzbq (%rax,%rN), %rax` byte load, preceded by the index into a register,
# the length popped into %rbx and the pointer into %rax — i.e. all 822 are the same bounds check on the
# same shape, and nothing else in the compiler's emission moved. No line was changed and none removed,
# so there is no reordering, no register-allocation drift and no frame-layout change to review.
# For contrast, the 2026-08-27 promotion's delta was 3552 hunks with 5428 added and 4663 deleted across
# eleven modules.
# Stage1 == Stage2 == Stage3 GAS SHA-256:
# 7ec0b50b257d0b4715cbfbfa138ca6be1ee350bf7d2392daa527ba7c0c0e8339.
# Stage1 binary SHA-256: 8d108687c4c4c8fc85ca37f737bb99d2a31246f2e3b487048edae7da5e892bea.
# Stage2 == Stage3 binary SHA-256:
# 8bebf32afb8cc276a5be6a00fd1e471e345b33667d0bbc7908f3ddbe5d18d74d.
# Promoted `seed/alatyr` is Stage2 — the only one of the three that reproduces itself, since Stage1 is
# assembled from the stale seed's emission. (The prose in this file's header, in
# `.agents/skills/alatyr-integrate/SKILL.md` and in `scripts/fixpoint.sh`'s recovery message all say
# Stage1, contradicting this file's own dated entries and that skill's five-file table; issue #436
# records the contradiction and the measurement that settles it.)
# Version moves 0.1.0 -> 0.2.0. MINOR rather than PATCH by CHANGELOG.md's versioning order: the 127
# entries released here include new surface, not only defect fixes — HashMap's iterator protocol and
# `base::str`'s `chars`/`iter`/`next` became reachable through a qualified path, `--verbose`/`-v` and
# `--quiet`/`-q` appeared, `Kind.shared_lib` targets build a `lib<base>.so`, WAT gained labeled
# `continue name`, AArch64 gained nested field access through struct-array locals, and `HashMap(str, V)`
# and a parenthesized generic `bitcast` target now compile. The newly refused programs are all ones the
# specification declares invalid, which that order calls a PATCH and not a break. The specification pin
# (1.0.0 plus post-tag commits to b4e7979) did not move.

## 2026-09-10 — self-promote: normalize a written negative literal to one `Num` (#602), and the first
## seed whose `--version` answers the number it is released under.
# Trigger: PR #648 folds `-<int>` into a single `Num(-v)` in the parser, so the fifteen predicates that
# ask "is this a numeric literal" stop declining a written negative one. The frozen 0.2.0 seed cannot
# reproduce that emission, so a promotion is owed.
#
# THE DELTA, read line by line with four label families normalized (`.L<N>`, `.Lra<N>_<k>`,
# `.Lstr<M>_<N>`, `.Lflt<N>` — `AGENTS.md` names only the first two, which is #628):
#   seed 1236164 lines -> Stage1 1234799 lines, net -1365, in 274 hunks.
#   Removed, by shape: 546 `movq $N, %rax` · 273 `subq %rbx, %rax` · 273 `pushq %rax` ·
#                      273 `popq %rax` · 273 `movq %rax, %rbx`  = 1638, plus one `.quad 0`.
#   Added:             273 `movq $N, %rax`                       =  273, plus one `.quad -64`.
# One sentence: each of 273 written negative literals replaces the six-instruction `0 - N` sequence
# with a single `movq $-N`. 273 x 6 = 1638 of the 1639 removed lines, and 273 of the 274 added.
#
# THE ONE REMAINING HUNK is worth its own line, because it is the defect fixing itself: `.quad 0` ->
# `.quad -64` is `src/regalloc.al`'s `mut RA_SPILL_BASE := -64`. The compiler had been emitting 0 for
# its own negative global initializer — #637 living inside the compiler — invisible because nine call
# sites reassign it before any read. Nothing in the tree depended on the wrong value, and nothing
# depends on the right one; it is recorded because a delta with an unexplained hunk is not a read delta.
#
# CONVERGENCE:
# Stage1 == Stage2 == Stage3 GAS byte-identical RAW, no normalization needed, at 1234799 lines.
# Stage1 == Stage2 == Stage3 GAS SHA-256: 91c9365ad3085e52ab5c938b0c5df44ff85240be06d69b670d4f5feb7b96fd2f.
# Stage1 binary SHA-256: d03e71fa00adb5b1fb05baad225dd81b13c9eaa2df2db3359c8bee8635508b51 (4671400 B).
# Stage2 == Stage3 binary SHA-256:
# 6193a26568ef6ee60b02c5a9ae67f4d51df7f3d5d2d4d2850f67518574a39343 (4667304 B).
# Promoted `seed/alatyr` is Stage2, the only one of the three assembled from the new emission.
#
# THE VERSION, AND WHAT IS DIFFERENT ABOUT THIS PROMOTION. Version moves 0.2.0 -> 0.2.1, PATCH by
# CHANGELOG.md's versioning order: every newly refused program is one Types 9.1 declares invalid, and
# no new surface is added. The bump landed FIRST, before the stages were built, per #586/#612 — and so,
# for the first time, the promoted seed answers the number it is released under:
#     ./seed/alatyr --version  ->  alatyr 0.2.1
# The 0.2.0 seed answers `alatyr 0.1.0` and contains not one occurrence of the string `0.2.0`. That was
# #586, and this entry is the first promotion in which it does not happen. The consequence for the next
# integrator: `seed != Stage1` here is the ordinary stale-emission difference only, no longer compounded
# by 35 version-string bytes, and #586's step 2 — teaching `scripts/fixpoint.sh` to compare
# `./seed/alatyr --version` against `package.al` instead of comparing one claim to another — can now
# land without reddening `main`.
#
# The specification pin (1.0.0 plus post-tag commits to b4e7979) did not move.

## 2026-09-10 — self-promote #2: one operand cannot be signed for the compare and unsigned for the add.
# Trigger: PR #652 (#646) and PR #653 (#651), landed as one stack because they are one repair of one
# defect family. #648's normalization made a comptime-for bound genuinely negative, and the three
# non-x86 CompForRange unrolls then compared their counter with a signed `<` while guarding `k + 1`
# with the UNSIGNED carry test — at k = -1 the guard fired and the compiler emitted `ud2`: a crash
# while emitting, no diagnostic, on all three emitters. #648 shipped three local `unchecked`
# increments as a bypass; this promotion is the repair that lets them come out.
#
# ROOT CAUSE, measured rather than guessed. Not the arithmetic: `bind_slot_typed` no-ops on a name
# that is already bound, so with one name declared twice only the FIRST declaration reaches the slot
# map, with the first binding's type. `emit_wat_stmts` has an untyped `mut k := 0` long before
# `mut k : i64 = lo`, so the annotation was discarded and `is_signed_expr` answered false. #653 then
# closed the second half: `local_decl_assign` walked only the top-level statement list, so a local
# declared inside a block, and a local inferred from a `Bin`, never resolved either.
#
# SPEC: Types 3.2 — "signedness lives in operations"; the operand's interpretation picks the intrinsic
# "exactly as it does for `+` and `<`". One operand cannot be signed for one and unsigned for the
# other. Concurrency 6.1 — the trap belongs to an operation that OVERFLOWS, and -1 + 1 does not
# overflow i64. 6.2 never applied: the counter is in no `unchecked` scope, which is what the bypass
# had to manufacture.
#
# THE DELTA, four label families normalized (#628), seed 1237719 -> Stage1 1237719 lines, NET ZERO:
#   64 hunks, 86 lines removed and 86 added, every one an in-place substitution.
#   62 `jnc` -> `jno` · 20 `mulq %rbx` -> `imulq %rbx, %rax` · 2 `divq %rbx` -> `idivq %rbx` ·
#   2 `xorq %rdx, %rdx` -> `cqto`.
# One sentence, covering all 86: every changed line swaps a signedness-selected instruction for its
# signed counterpart at a site whose operand is a native-signed local the scan had left untyped.
# No comparison moved, and #653's own x86 contribution to this delta is ZERO changed lines in both
# directions — the entire repair lives in the three non-x86 emitters.
#
# CONVERGENCE:
# Stage1 == Stage2 == Stage3 GAS byte-identical RAW, no normalization needed, at 1237719 lines.
# GAS SHA-256: 2e3f90b1c4e83642b74d953d573865b2740940d0414e8995eeafd86655806ca6.
# Stage1 binary SHA-256: 1878f571dc6b9c713a7c369d4ed3fddde1d30540cf6810ea08001a71955fa245 (4676048 B).
# Stage2 == Stage3 binary SHA-256:
# 4b389116b750e97bef19c6b5b7ebd3473a607ffbb56597f491fd87a1c2c8bf3c (4676048 B).
# Promoted `seed/alatyr` is Stage2. All three stages answer `alatyr 0.2.2`; the bump landed before
# the build, as #586/#612 require, so this is the second consecutive seed to answer its own number.
#
# VERSION 0.2.1 -> 0.2.2, PATCH: a compiler crash and two silent wrong values fixed, no new surface.
# The specification pin (1.0.0 plus post-tag commits to b4e7979) did not move.

# ---------------------------------------------------------------------------------------------
# 0.2.2 -> 0.2.3   promoted 2026-09-11   seed/alatyr := Stage2
#
# WHY: not a stale-emission repair. The fixpoint was ALREADY green on this tree — seed == Stage1 ==
# Stage2 == Stage3, byte-identical RAW at 1251725 lines with no normalization needed, so the frozen
# 0.2.2 seed emits exactly what the current source specifies and owes nothing. What it cannot do is
# COMPILE a source that uses a construct the current compiler supports, because a frozen binary is
# the compiler it was cut from.
#
# The construct is #673 (PR #685): an or-pattern arm's alternatives share ONE body node, so every
# walk following `Arm.next` reached it once per alternative and a string literal in that body was
# defined N times under one `.Lstr<m>_<k>` label — `as` refused the object while `check` said rc 0.
# `ast::arm_body_first_use` makes the data walks visit a shared body once. Measured on a throwaway
# worktree over the FIXED tree: `emit_a64_expr`'s eight-variant group arm still stopped the 0.2.2
# seed build at `Error: symbol '.Lstr1_617' is already defined`, while the same tree built by the
# Stage1 compiled FROM the fixed tree built clean and its aarch64 emission was byte-identical to the
# unconverted compiler's over all 1723 `test/*.al`. So the arm is correct, neutral and ready, and it
# becomes WRITABLE into `src/` only with this promotion. That unblocks #544 stage 1 on the two
# backend files whose `brk #0` emitter carries the same shape — `src/riscv64.al` (56 wildcard arms)
# and `src/wat.al` (80) — plus the one arm `src/aarch64.al` landed at 38 of 39 instead of 39.
#
# THE DELTA: EMPTY. `cmp` reports seed 1251725 == Stage1 1251725 lines byte for byte, with no label
# normalization applied and none needed. One sentence, and it is the whole delta: the frozen seed
# already emits exactly what this tree specifies, so this promotion changes no emitted byte and only
# replaces the frozen binary with one assembled FROM that emission — which is why it now contains the
# 41 objects landed since 0.2.2, `arm_body_first_use` among them (`strings` finds the symbol in
# Stage2 and not in the 0.2.2 seed).
#
# CONVERGENCE:
# seed == Stage1 == Stage2 == Stage3 GAS byte-identical RAW at 1251725 lines, no normalization.
# GAS SHA-256: 3cdc51c8a9ec575857a0989b6688002da58a958ce9b3fb8de7fe1f90f8f50b2f.
# Stage1 == Stage2 == Stage3 BINARY SHA-256:
# 804960039441267d40299929d0d462cbfec008f65a9635dda5889201f90918c4 (4723176 B).
# Stage1 matching the other two in the binary is STRONGER than the criterion asks (it requires only
# Stage2 == Stage3) and is the bump-first order working: with `package.al`, `current-seed-version`
# and `scripts/package_cli_test.sh` moved BEFORE the build, the version constant is the same in all
# three, so the 35-byte Stage1 delta recorded at 0.1.0 -> 0.2.0 has nothing left to differ in.
# All three answer `alatyr 0.2.3`; third consecutive seed to answer its own number (#586/#612).
# Superseded seed (0.2.2) SHA-256:
# 4b389116b750e97bef19c6b5b7ebd3473a607ffbb56597f491fd87a1c2c8bf3c (4676048 B).
#
# VERSION 0.2.2 -> 0.2.3, PATCH: no new surface and no emitted byte moves; the frozen bootstrap
# advances so `src/` may use a construct the compiler already supports.
# The specification pin (1.0.0 plus post-tag commits to b4e7979) did not move.

# ---------------------------------------------------------------------------------------------
# 0.2.3 -> 0.2.4   promoted 2026-09-30   seed/alatyr := Stage2
#
# WHY: a stale-emission repair. #752 (PR #754): `x := <call>?` over a multi-word Ok payload bound
# only payload word 0 on x86_64 and left every other field as whatever the frame held — a silent
# wrong value in user programs, and in this compiler's own `x := check_expr(…)?` bindings of the
# three-word `Ty`, which #753 had to pin at seven sites. The fixed source emits different code for
# those bindings, so the 0.2.3 seed no longer equals Stage1 and the seed that builds `src/` still
# carried the defect.
#
# THE DELTA, read line by line with both label families normalized (the raw diff is the same size —
# no label moved): 41 hunks, 205 lines, every hunk the same shape — `movq %rdx, %rax` +
# `movq %rax, -N(%rbp)` becomes `movq %rdx, -N(%rbp)` + `movq %rcx, -(N-8)(%rbp)` +
# `movq %r8, -(N-16)(%rbp)`. One sentence: each of the compiler's 41 `x := <call>?` bindings over a
# three-word Ok payload now stores all three payload registers into the local's three slots instead
# of word 0 alone. Checked by script: 41 of 41 hunks match that shape exactly, 0 others.
#
# CONVERGENCE (bump first: package.al, current-seed-version and scripts/package_cli_test.sh moved to
# 0.2.4 before any stage was built):
# Stage1 == Stage2 == Stage3 GAS byte-identical RAW at 1354620 lines, no normalization needed.
# GAS SHA-256: 597fb55da17caaf1899f26629f70862f463372c60472c95b957065bc4dcb3ea2.
# Stage2 == Stage3 BINARY SHA-256:
# 4d6538b55e5ccb1067fe2b8810312f174ccf9310e8c764d9714db41a04ffdd7c (5136552 B).
# Stage1 BINARY SHA-256: 0e9c82d64898d926835960bd87a3bf5db3431fed9464e5528f1fc0e04153d96c — it
# differs by construction: it was assembled from the stale 0.2.3 seed's emission, the 41 hunks above.
# All three answer `alatyr 0.2.4`.
# Superseded seed (0.2.3) SHA-256:
# 804960039441267d40299929d0d462cbfec008f65a9635dda5889201f90918c4 (4723176 B).
#
# VERSION 0.2.3 -> 0.2.4, PATCH: a silent wrong value fixed, no new surface.
# The specification pin (1.0.0 plus post-tag commits to b4e7979) did not move.

# ---------------------------------------------------------------------------------------------
# 0.2.4 -> 0.2.5   promoted 2026-09-30   seed/alatyr := Stage2
#
# WHY: a stale-emission repair, and the bootstrap the owner's Option-first rule needs. #794
# (PR #810): a text-lowered x86_64 function used %rbx/%r12/%r13 as scratch without saving them,
# while the SysV ABI the spec makes the x86_64 default (ABI appendix §2(a), §4.1 row) makes
# rbx, rbp and r12..r15 callee-saved — so a register-allocated caller that kept a local in one of
# them across a call read back whatever the callee left there: a silent wrong value. The fixed
# source saves and restores the set in every text-lowered function, which changes what the
# compiler emits for itself, so the 0.2.4 seed no longer equalled Stage1. The same promotion
# carries #796 (#789) and #807 (#797) into the seed: the tree compiler handles the idiomatic
# Option(ptr(T)) list walk and list build, and the 0.2.4 seed still crashed on the walk, which
# kept the compiler's own source on null sentinels.
#
# THE DELTA, read with both label families normalized: 7162 hunks, 39391 lines added, 3581
# removed — two hunks per function for each of the compiler's 3581 text-lowered functions: the
# prologue hunk replaces `subq $N, %rsp` with a frame five slots larger and adds five
# `movq %rXX, -N(%rbp)` (rbx, r12, r13, r14, r15); the epilogue hunk adds the five matching
# `movq -N(%rbp), %rXX`. One sentence: every text-lowered function of the compiler now saves the
# five SysV callee-saved registers after its prologue and restores them before its epilogue.
# Checked by script: 3581 hunks of 6 added lines and 3581 of 5, each register exactly 7162 times
# (one save + one restore per function), 0 other shapes; no register-allocated function moves.
#
# CONVERGENCE (bump first: package.al, current-seed-version and scripts/package_cli_test.sh moved to
# 0.2.5 before any stage was built; native x86_64 omen):
# Stage1 == Stage2 == Stage3 GAS byte-identical RAW at 1391379 lines, no normalization needed.
# GAS SHA-256: bc762e905c7669aa5702f25eb8070605dd84b1fe565a4f9919b4c9b70be18fc2.
# Stage2 == Stage3 BINARY SHA-256:
# 00d05ce6debb389cf17cc927d0e5e4145fb5dc30742972370e7d2d0b37ea6c55 (5310968 B).
# Stage1 BINARY SHA-256: b6d0010c4143fad589da7acdc6c87ccb7f811267db547e3036110479207b6c32 — it
# differs by construction: it was assembled from the stale 0.2.4 seed's emission, the delta above.
# All three answer `alatyr 0.2.5`.
# Superseded seed (0.2.4) SHA-256:
# 4d6538b55e5ccb1067fe2b8810312f174ccf9310e8c764d9714db41a04ffdd7c (5136552 B).
#
# VERSION 0.2.4 -> 0.2.5, PATCH: silent wrong values fixed, no new surface.
# The specification pin (1.0.0 plus post-tag commits to b4e7979) did not move.

# ---------------------------------------------------------------------------------------------
# 0.2.5 -> 0.2.6   promoted 2026-10-01   seed/alatyr := Stage2
#
# WHY: the frozen bootstrap advances so `src/` may grow and may use the forms the tree now compiles.
# Two limits in the 0.2.5 seed stood in the way. #814 (PR #816): `compile_files_mode` reserved
# 56 bytes per source byte in one 512 MiB arena, so the seed could not build any compiler tree
# over about 7.0 MB — the shared-IR slice 0a (#813) is past that cliff. And #808/#809 (PRs #819,
# #820): an array of `Option(ptr(T))` read its `Some` elements as 0, and a direct `match` over an
# `Option(ptr(T))` field of a global, an array element or `deref(p)` was refused — forms the
# owner's Option-first rule needs for the AST link migration.
#
# THE DELTA: none. The 0.2.5 seed and Stage1 emit byte-identical GAS (1396590 lines, raw, no
# normalization needed): none of the landed changes alters what the compiler emits for itself.
# One sentence: no emitted byte moves; only the bootstrap binary advances.
#
# CONVERGENCE (bump first: package.al, current-seed-version and scripts/package_cli_test.sh moved to
# 0.2.6 before any stage was built; native x86_64 omen):
# seed == Stage1 == Stage2 == Stage3 GAS byte-identical RAW at 1396590 lines.
# GAS SHA-256: 9f1c243dfd0bc311ec9a17c17c39dadce5d23281524285e69b0bf6cbd7a01256.
# Stage1 == Stage2 == Stage3 BINARY SHA-256:
# 1b4c8c86d13b4dd4c346b152dacf0a711390f4cdbf7595fcf60bde4be2b655af (5329064 B) — Stage1 matches
# too, because the 0.2.5 seed's emission of this tree already equals the new emission.
# All three answer `alatyr 0.2.6`.
# Superseded seed (0.2.5) SHA-256:
# 00d05ce6debb389cf17cc927d0e5e4145fb5dc30742972370e7d2d0b37ea6c55 (5310968 B).
#
# VERSION 0.2.5 -> 0.2.6, PATCH: no emitted byte moves; the frozen bootstrap advances.
# The specification pin (1.0.0 plus post-tag commits to b4e7979) did not move.

# ---------------------------------------------------------------------------------------------
# 0.2.6 -> 0.2.7   promoted 2026-10-01   seed/alatyr := Stage2
#
# WHY: the frozen bootstrap advances so `src/` may use `Option(ptr(T))` in module globals — the
# AST link migration (#529) keeps list handles in backend globals and bind-head stacks. #823 (PR
# #831): a `mut` global of type `Option(ptr(T))` read back wrong; #824 (PR #832): a global
# `[Option(ptr(T)); N]` read back wrong after an element store. The 0.2.6 seed refuses the migrated
# tree at `check`. The tree also carries the shared-IR slice 0a (#813/#840/#845) and slice 0b part 1
# (#850), none of which changes what the compiler emits for itself.
#
# THE DELTA: none. The 0.2.6 seed and Stage1 emit byte-identical GAS (1425931 lines, raw).
# One sentence: no emitted byte moves; only the bootstrap binary advances.
#
# CONVERGENCE (bump first; native x86_64 omen):
# seed == Stage1 == Stage2 == Stage3 GAS byte-identical RAW at 1425931 lines.
# GAS SHA-256: 61321e7fa2d2e93cb93fe79c5521d6d3ed30fba83873ebad6a444c0786d134e5.
# Stage1 == Stage2 == Stage3 BINARY SHA-256:
# 1ec875d96dc4987c13313b5bb51e19b1df9059b9cb00c36aa04a672fe9b5ccb8 (5398080 B).
# All three answer `alatyr 0.2.7`.
# Superseded seed (0.2.6) SHA-256:
# 1b4c8c86d13b4dd4c346b152dacf0a711390f4cdbf7595fcf60bde4be2b655af (5329064 B).
#
# VERSION 0.2.6 -> 0.2.7, PATCH: no emitted byte moves; the frozen bootstrap advances.
# The specification pin (1.0.0 plus post-tag commits to b4e7979) did not move.

# ---------------------------------------------------------------------------------------------
# 0.2.7 -> 0.2.8   promoted 2026-10-02   seed/alatyr := Stage2
#
# WHY: #864 (PR #867) — a module global passed as a call argument was read from frame slot 0 when
# the calling function's first parameter is by-reference. The compiler's own source was miscompiled
# by it in four functions, and the AST Param -> Option(ptr) migration (#863, #529) multiplies that
# shape across the backends. The tree also carries #856/#858/#852/#857 fixes and slices 0b part 2a
# and 1a (#851, #853), none of which changes what the compiler emits for itself.
#
# THE DELTA: 10 lines in 4 functions (cli manifest_validate_target_call, driver
# d_ovl_wat_separable, ir verify_prog, wat emit_wat_fn), each `movq -8(%rbp), %rax` becoming
# `movq <module>__<GLOBAL>(%rip), %rax`.
# One sentence: a global passed as a call argument is now read from its symbol, not from the first
# parameter's frame slot.
#
# CONVERGENCE (bump first; native x86_64 omen):
# Stage1 == Stage2 == Stage3 GAS byte-identical RAW at 1429695 lines.
# GAS SHA-256: adaf1e21950c0aa058f6d5ba43f1595b079c283b0c468e87a171645ca9442fb0.
# Stage2 == Stage3 BINARY SHA-256:
# 117916a008746e922435005666afaf1ded06ef362f2638ed33eb340303785f3e (5411152 B).
# All three answer `alatyr 0.2.8`.
# Superseded seed (0.2.7) SHA-256:
# 1ec875d96dc4987c13313b5bb51e19b1df9059b9cb00c36aa04a672fe9b5ccb8 (5398080 B).
#
# VERSION 0.2.7 -> 0.2.8, PATCH: the frozen bootstrap stops miscompiling its own global arguments.
# The specification pin (1.0.0 plus post-tag commits to b4e7979) did not move.

# ---------------------------------------------------------------------------------------------
# 0.2.8 -> 0.2.9   promoted 2026-10-02   seed/alatyr := Stage2
#
# WHY: the AST FieldDecl list became Option(ptr(mut FieldDecl)) (#848, #529), and that tree carries
# #846's fix: `deref(p) = S(...)` stored an Option(ptr(T)) field literal as a scalar. The compiler's
# own `when`-neuter stores of a Decl hit it, so the 0.2.8 seed and Stage1 differ there.
#
# THE DELTA: 4 lines in 2 functions (lower emit_program, lower_layout apply_when_guards), each
# `movq $1, %rax` becoming `movq $0, %rax`.
# One sentence: the `when` neuter of a Decl now stores its folded `None` fields list as 0.
#
# CONVERGENCE (bump first; native x86_64 omen):
# Stage1 == Stage2 == Stage3 GAS byte-identical RAW at 1430461 lines.
# GAS SHA-256: 861d4ca6b4112cb1b71bbbb3e1a4afaac4799b118bf832352712aac651138dca.
# Stage2 == Stage3 BINARY SHA-256:
# 95995729a7bee26da53ee338a749aba3856b8d63ca9ad7ee8c517c6a59737e84 (5411288 B).
# All three answer `alatyr 0.2.9`.
# Superseded seed (0.2.8) SHA-256:
# 117916a008746e922435005666afaf1ded06ef362f2638ed33eb340303785f3e (5411152 B).
#
# VERSION 0.2.8 -> 0.2.9, PATCH: the frozen bootstrap stores a folded None field through a pointer.
# The specification pin (1.0.0 plus post-tag commits to b4e7979) did not move.

# ---------------------------------------------------------------------------------------------
# 0.2.9 -> 0.2.10   promoted 2026-10-02   seed/alatyr := Stage2
#
# WHY: the frozen bootstrap advances so it carries #865: a local annotated Option(ptr(T)) and
# initialised from a payload component (`Stmt::Match(sc, ah, nx) => { mut arm : … = ah }`) was
# sized from its initialiser and refused ("NARROWER binding" / "cannot see the scrutinee's enum
# type"). The AST Arm list migration (#874, #529) walks every arm list from such a local, and the
# 0.2.9 seed refuses that tree. The tree also carries IR slice 1b (#868), inert.
#
# THE DELTA: none. The 0.2.9 seed and Stage1 emit byte-identical GAS (1452193 lines, raw).
# One sentence: no emitted byte moves; only the bootstrap binary advances.
#
# CONVERGENCE (bump first; native x86_64 omen):
# seed == Stage1 == Stage2 == Stage3 GAS byte-identical RAW at 1452193 lines.
# GAS SHA-256: be8f94c80087610896b9c45a62e3bea4c8c34c57c5c6a612fac8bfbf6f29841b.
# Stage1 == Stage2 == Stage3 BINARY SHA-256:
# 731dfde94da0b9bfdf9bfa12dc8ead4fd21f553c253f27dce5308edee58e0650 (5513320 B).
# All three answer `alatyr 0.2.10`.
# Superseded seed (0.2.9) SHA-256:
# 95995729a7bee26da53ee338a749aba3856b8d63ca9ad7ee8c517c6a59737e84 (5411288 B).
#
# VERSION 0.2.9 -> 0.2.10, PATCH: no emitted byte moves; the frozen bootstrap advances.
# The specification pin (1.0.0 plus post-tag commits to b4e7979) did not move.

# ---------------------------------------------------------------------------------------------
# 0.2.10 -> 0.2.11   promoted 2026-10-02   seed/alatyr := Stage2
#
# WHY: #872 (PR #879) — a checked narrowing `T(v)` of an out-of-range runtime value truncated on
# x86_64 where Types §4.2 makes it trap. The fix adds a range guard to every checked narrowing of a
# value whose declared type is wider, the compiler's own included. The tree also carries IR slices
# 1c/1d and the AST Arm list migration, none of which moves what the compiler emits for itself.
#
# THE DELTA: 50 added lines, none removed: 10 `u8(...)` range guards (movq/shrq $8/jz/ud2) in 9
# functions (cli emission_push_u64, iface iface_push_uint, lower bind_dyn_store_slot, parser
# p_place_val and p_stmt (2), sema check_stmts and lbv_code_tag, wat emit_i64_le and wat_ct_expr).
# One sentence: every checked narrowing of a wider runtime value now traps when out of range.
#
# CONVERGENCE (bump first; native x86_64 omen):
# Stage1 == Stage2 == Stage3 GAS byte-identical RAW at 1519612 lines.
# GAS SHA-256: e098dabcc0a58006b4a2bc035704664ae5dfef26613cb559501a6636cf458024.
# Stage2 == Stage3 BINARY SHA-256:
# f0cc89a3fe8e9dfdc2f1c88e68e0092b7d46fa9f7d5b9f47a408f911574dc6ee (5785800 B).
# All three answer `alatyr 0.2.11`.
# Superseded seed (0.2.10) SHA-256:
# 731dfde94da0b9bfdf9bfa12dc8ead4fd21f553c253f27dce5308edee58e0650 (5513320 B).
#
# VERSION 0.2.10 -> 0.2.11, PATCH: the frozen bootstrap traps an out-of-range checked narrowing.
# The specification pin (1.0.0 plus post-tag commits to b4e7979) did not move.

# ---------------------------------------------------------------------------------------------
# 0.2.11 -> 0.2.12   promoted 2026-10-02   seed/alatyr := Stage2
#
# WHY: #881 (PR #884) — a checked signed<->unsigned value conversion of a value the target cannot
# hold (`u64(x : i64)` with x < 0) reinterpreted the bits on x86_64; Types §4.4 (T(value) preserves
# the value) and I11 (correct-or-trap) make it trap. The guard lands in every such conversion of a
# runtime value, the compiler's own included. The tree also carries the AST Arg list migration.
#
# THE DELTA: 5332 added lines, none removed: 1333 sign guards `testq %rax, %rax; jns 1f; ud2; 1:`
# across the compiler, each right after the operand of a native-width signedness change reaches %rax.
# One sentence: every checked signedness-changing conversion of a runtime value now traps when the
# value is not representable.
#
# CONVERGENCE (bump first; native x86_64 omen):
# Stage1 == Stage2 == Stage3 GAS byte-identical RAW at 1527489 lines.
# GAS SHA-256: aba85bab23b86b6a11ee8b6b5885d66d0ac8d0fdd52cf3980b95dd4b1cebf46e.
# Stage2 == Stage3 BINARY SHA-256:
# 08d09dc9c1a4ef1522213331a7ae9b4ddef87c9621afee831b1fbfb555485a8f (5801720 B).
# All three answer `alatyr 0.2.12`.
# Superseded seed (0.2.11) SHA-256:
# f0cc89a3fe8e9dfdc2f1c88e68e0092b7d46fa9f7d5b9f47a408f911574dc6ee (5785800 B).
#
# VERSION 0.2.11 -> 0.2.12, PATCH: the frozen bootstrap traps an unrepresentable signedness change.
# The specification pin (1.0.0 plus post-tag commits to b4e7979) did not move.

# ---------------------------------------------------------------------------------------------
# 0.2.12 -> 0.2.13   promoted 2026-10-09   seed/alatyr := Stage2
#
# WHY: #912/#913 — a struct literal with a struct-typed field, delivered by value (returned in
# registers or carried as an enum payload, `Some(W(k = K(…)))`), was lowered one pushed word per
# FIELD. A one-word nested struct (`W { k : K }`, `K { ty : i64 }`) pushed the `$0` whole-struct
# placeholder, so `w.k.ty` read 0 (#913); a wider one read past the field list and crashed the
# compiler (#912). The literal is now built whole by the struct-value emitter and its words
# delivered; `struct_has_nonstr_agg_field` (was `…_multiword_field`) also treats a struct-typed
# field at any width as needing whole materialization. The fix is in the compiler's own x86_64
# emitter, so the seed must carry it.
#
# THE DELTA: 71 hunks, 191 added, 82 removed (normalized .L<N>/.Lra<N>_<k>). One sentence: every
# struct-literal payload in the compiler's own code is now built whole and its words delivered,
# instead of one pushed word per field. The other changes in this release (#829, #825, #899, #861,
# #871, #836, #892, #914) leave the compiler's own GAS unchanged, so this delta is #912/#913 alone.
#
# CONVERGENCE (bump first; native x86_64 omen):
# Stage1 == Stage2 == Stage3 GAS byte-identical RAW at 1557220 lines.
# GAS SHA-256: 61d563ba73a7a564c05adbb0aa513b2a44c99aee0ffe141bc59f15193b9f30b2.
# Stage2 == Stage3 BINARY SHA-256:
# 9cfbefb34bf2a755e95f7f6c48d1d9bdb19ce8313630a4fc1cbc74ab37fd4982 (5915600 B).
# All three answer `alatyr 0.2.13`.
# Superseded seed (0.2.12) SHA-256:
# 08d09dc9c1a4ef1522213331a7ae9b4ddef87c9621afee831b1fbfb555485a8f (5801720 B).
#
# VERSION 0.2.12 -> 0.2.13, PATCH: the frozen bootstrap misdelivered a struct-literal payload.
# The specification pin (1.0.0 plus post-tag commits to b4e7979) did not move.

# ---------------------------------------------------------------------------------------------
# 0.2.13 -> 0.2.14   promoted 2026-10-13   seed/alatyr := Stage2
#
# WHY: an ORDERING compare over `str` (`<`/`>`/`<=`/`>=`) had no arm in the x86_64 emitter and fell
# to the scalar compare, so it answered on the two DATA POINTERS (signed `setge`/`setle`):
# `"z" >= "a"` was FALSE, and the answer moved with where the literals were placed. It now compares
# bytes lexicographically, unsigned, up to the shorter length, a prefix preceding its extension
# (`str_cmp(a, b) <> 0`, Stdlib §2.6). The compiler's own identifier scans use this form, so the
# frozen seed was answering them by address and must carry the fix.
#
# THE DELTA: 96 hunks, 1140 added, 180 removed (normalized .L<N>/.Lra<N>_<k>). One sentence: each
# of the 42 str ordering compares in the compiler's own code (21 `>=`/`<=` range-check pairs) now
# runs the byte loop with an unsigned setcc (`setb`/`setbe`/`seta`/`setae`) instead of comparing two
# data pointers with `cmpq` + `setge`/`setle`. Removed shapes: 42 x {popq, movq %rax,%rbx, cmpq} and
# 21 x each of setge/setle; added shapes: 42 x the loop (movzbq pair, four cmpq, jge/jne/jmp, labels)
# plus the operand-pair loads. The other changes in this release (IR slices 3a/3b) leave the
# compiler's own GAS unchanged, so this delta is the str-ordering fix alone.
#
# CONVERGENCE (bump first; native x86_64 omen):
# Stage1 == Stage2 == Stage3 GAS byte-identical RAW at 1576404 lines.
# GAS SHA-256: b4d9c10dd05921d2eb3007d7cdcb6a1bb562d764fc9ebb54a6377c6784882617.
# Stage2 == Stage3 BINARY SHA-256:
# 1b41f81d478263e9cf96ba8ce650e5832e95d74e5cdf32c3cb4cae712d014ce6 (5995080 B).
# All three answer `alatyr 0.2.14`. smoke = 42.
# Superseded seed (0.2.13) SHA-256:
# 9cfbefb34bf2a755e95f7f6c48d1d9bdb19ce8313630a4fc1cbc74ab37fd4982 (5915600 B).
#
# VERSION 0.2.13 -> 0.2.14, PATCH: the frozen bootstrap compared str orderings by address.
# The specification pin (1.0.0 plus post-tag commits to b4e7979) did not move.

# ---------------------------------------------------------------------------------------------
# 0.2.14 -> 0.2.15   promoted 2026-10-14   seed/alatyr := Stage2
#
# WHY: IR slice 1 step e3, part 1 — x86's `/`, `%`, orderings and `shr` read the signedness sema
# recorded for the value (in its instance and iteration) instead of recognising the operand's shape,
# which defaulted every unrecognised shape: a `u64`/`usize` ordering over a non-name operand compared
# SIGNED, and `(0 - 1000) / 9` in an `i64` context divided UNSIGNED (#764/#766/#608). The compiler's
# own source has both shapes, so the frozen seed must carry the decision.
#
# THE DELTA: 1072 hunks, 1080 lines changed in place, none added or removed (normalized .L<N> /
# .Lra<N>_<k>). One sentence: 1064 orderings over unsigned operands in the compiler's own code now
# take the unsigned condition (setb/setae/seta/setbe for setl/setge/setg/setle: 543/280/138/103) and
# 8 signed divisions divide signed (cqto; idivq for xorq %rdx; divq). No other line shape moved.
#
# CONVERGENCE (bump first; native x86_64 omen):
# Stage1 == Stage2 == Stage3 GAS byte-identical RAW at 1588783 lines.
# GAS SHA-256: 5e010c68273ff1a4e9012f371b3af89eeafba397732acd6b9b7eaf7d57ebad14.
# Stage2 == Stage3 BINARY SHA-256:
# 57ee0ab5ec47d8dc6882ffb9a3f8bf51236fb74484e8bc214795128cc34a95a9 (6044568 B).
# All three answer `alatyr 0.2.15`.
# Superseded seed (0.2.14) SHA-256:
# 1b41f81d478263e9cf96ba8ce650e5832e95d74e5cdf32c3cb4cae712d014ce6 (5995080 B).
#
# VERSION 0.2.14 -> 0.2.15, PATCH: the frozen bootstrap read signedness from the operand's shape.
# The specification pin (1.0.0 plus post-tag commits to b4e7979) did not move.

# ---------------------------------------------------------------------------------------------
# 0.2.15 -> 0.2.16   promoted 2026-10-15   seed/alatyr := Stage2
#
# WHY: #909 — x86_64 built a struct or array literal assigned to a local in place, so an initializer
# that read the local saw a word an earlier initializer (or the packed/byte-layout writers' zeroing)
# had already overwritten: `p = P(a = p.b, b = p.a)` gave (2, 2). Such a literal is now built in an
# agg-temp block and copied. The compiler's own source has four literals that read their destination,
# so the frozen seed must carry the fix.
#
# THE DELTA: 21 hunks, 63 added, 21 removed (normalized .L<N> / .Lra<N>_<k>). One sentence: the four
# self-reading struct literals — three `r = LCopyStep(…, r.…)` in `lower_layout::_copy_walk` (6 words
# each) and one in `sema::sema_direct_place_value_bad` (3 words) — now store their 21 words into an
# agg-temp block (20 `movq %rax` and 1 `movq %rcx` retargeted) and 21 word copies (`movq -N(%rbp), %rcx`
# + `movq %rcx, -N(%rbp)`) move the block into the destination. No other line shape moved; no frame
# size changed (the agg pool already covered the temps). Each of the four reads only its own field
# before writing it, so the old in-place build happened to be right there; the copy is the price of
# the conservative check.
#
# CONVERGENCE (bump first; native x86_64 omen):
# Stage1 == Stage2 == Stage3 GAS byte-identical RAW at 1596638 lines.
# GAS SHA-256: c9fd2955c024abb6705c12b987ab9badc25351e3a386e912679c365a3c072c41.
# Stage2 == Stage3 BINARY SHA-256:
# 7014c5a2353d52ddb83b2f0bc3ffced069c9298f8c15068ca3b145682b89d42b (6071840 B).
# All three answer `alatyr 0.2.16`. smoke = 42.
# Superseded seed (0.2.15) SHA-256:
# 57ee0ab5ec47d8dc6882ffb9a3f8bf51236fb74484e8bc214795128cc34a95a9 (6044568 B).
#
# VERSION 0.2.15 -> 0.2.16, PATCH: x86_64 assigned a self-reading struct or array literal in place.
# The specification pin (1.0.0 plus post-tag commits to b4e7979) did not move.

# ---------------------------------------------------------------------------------------------
# 0.2.16 -> 0.2.17   promoted 2026-10-24   seed/alatyr := Stage2
#
# WHY: #943 — the x86_64 checked-overflow guard of `+ - *` was switched on by the SHAPE of an operand.
# Both emitters computed `gsigned := dsigned or expr_is_uneg(l) or expr_is_uneg(r)`, so an operand
# merely spelled `-x` pulled the guard toward signedness regardless of what sema had recorded, and the
# fallback for an unrecognised shape was one default rather than a question. `+ - *` now ask sema's
# record of the value first, through one shared helper (`lower_layout::ir_arith_signed_or`) so the
# three guard sites cannot each invent their own rule; `expr_is_uneg` and `uneg_body_ok` leave the tree.
# The compiler's own emission changes, so the frozen seed must carry it.
#
# THE DELTA (normalized .L<N> / .Lra<N>_<k>): 1687 hunks, 2372 added, 2372 removed. One sentence:
# every changed line is the checked-overflow guard of `+ - *` moving from unsigned to signed, and no
# other line shape moves at all. Two sites make it up: 1408 add/sub sites where only the guard flips,
# `jnc Nf` -> `jno Nf`, sitting directly after `addq` (1101) or `subq` (307); and 482 multiply sites
# where the instruction and its guard flip together, `mulq %rbx` + `jnc Nf` -> `imulq %rbx, %rax` +
# `jno Nf`, each preceded by `popq %rax`. 1408 + 482 = 1890 guard flips, plus the 482 multiply
# instructions, is the 2372. Sizes are equal on both sides because every change is a substitution in
# place: no frame size, no label count and no data moved. The census of changed shapes is exactly two
# entries plus their normalized twins — one recognizable pattern, repeated.
#
# CONVERGENCE (bump first; native x86_64 omen):
# Stage1 == Stage2 == Stage3 GAS byte-identical RAW at 1613694 lines.
# GAS SHA-256: 079e55b4f39a187790ebc39168f9b78b0302b79d5a3d3a50e28352f1743efc26.
# Stage2 == Stage3 BINARY SHA-256:
# ce7dca80b820918d80a0fab5c18460d74dd23d370700392558cb853e30e9dd0c (6144152 B).
# All three answer `alatyr 0.2.17, spec 1.1.0`. smoke = 42.
# Superseded seed (0.2.16) SHA-256:
# 7014c5a2353d52ddb83b2f0bc3ffced069c9298f8c15068ca3b145682b89d42b (6071840 B).
#
# Full e2e ran green on this tree before Stage2 was copied over seed/alatyr: rows=3026 executed=3026
# lost=0 assertions=4108 failed=0. The forced sweeps ran clean: aarch64 match=423 trap=468 reject=9,
# riscv64 match=412 trap=479 reject=9, wasm match=435 trap=457 reject=8, missing=0 timeout=0
# reobserved=0 over corpus=900. `scripts/fixpoint.sh` was then re-run on the promoted tree, and that
# run — not this label — is the proof.
#
# VERSION 0.2.16 -> 0.2.17, PATCH: a silent wrong value on x86_64 became a loud trap. The specification
# pin (1.1.0, tag v1.1.0, spec commit 65a0c9b) did not move.
# ---------------------------------------------------------------------------------------------
# 0.2.17 -> 0.2.18   promoted 2026-10-31   seed/alatyr := Stage2
#
# WHY: #1049 (PR #1227) — unary `-` over a signed integer did not trap on the minimum value: x86_64
# emitted the negation with no overflow check, so `-x` at i8/i16/i32/i64 MIN answered MIN. The
# negation now carries the same checked-overflow guard as binary `-` (I11), and `unchecked -x` still
# wraps. The compiler's own signed negations change, so the frozen seed must carry them; PR #1227's
# gate (run 41055259877) was green in every stage but the fixpoint for that reason.
#
# THE DELTA (normalized .L<N> / .Lra<N>_<k>): 764 hunks, 2295 added, 1 removed. One sentence: every
# signed negation in the compiler gains its overflow guard. 763 hunks are exactly `jno Nf` / `ud2` /
# `N:` inserted directly after `subq %rbx, %rax` (the negation's subtraction from zero). The one other
# hunk is `sema::i64_min_key`, `0 - 9223372036854775807 - 1`: the old seed folded its first step into
# `movq $-9223372036854775807, %rcx`; it is now `movq $0` / `movq $9223372036854775807` / `subq` with
# the same guard (`jno` / `ud2`), which cannot fire there. No other line shape moves.
#
# A first promotion (Stage2 19dedb48) trapped in its own parser: `pat_endpoint` negated a range
# bound with a checked `0 - v`, so `-9223372036854775808` hit the new guard (SIGILL, 12 corpus pairs
# compile/132). 8c9cd102 on PR #1227 writes it `unchecked(0 - v)`, the intended wrap; that one
# negation is why this delta has 763 guard hunks, not 764. Stage1 is unchanged by it (the old seed
# emits the same code for both). Filed as #1258: the gate never runs Stage2 over the corpus.
#
# CONVERGENCE (bump first; native x86_64 omen):
# Stage1 == Stage2 == Stage3 GAS byte-identical RAW at 1600810 lines.
# GAS SHA-256: dc83e5e008b2fc8d1998ff10287c6338b05a4871afc705adbc9652baa91dd8e8.
# Stage2 == Stage3 BINARY SHA-256:
# 6b08598da68cfed9aacacb1b4100575388136903ab61b674cc4f489ceb93fc34 (6096680 B).
# Stage1 SHA-256: be2547c1f6780d37615dd79a313a3abfa6a38c04b2aa5e7d93d33e84fceb86c8.
# All three answer `alatyr 0.2.18, spec 1.6.0`.
# Superseded seed (0.2.17) SHA-256:
# ce7dca80b820918d80a0fab5c18460d74dd23d370700392558cb853e30e9dd0c (6144152 B).
#
# The full gate ran on this promoted tree before it was pushed, and `scripts/fixpoint.sh` re-ran on it;
# that run, not this label, is the proof (the acceptance comment on #1227 names it).
#
# VERSION 0.2.17 -> 0.2.18, PATCH: a silent wrong value on x86_64 became a loud trap. The specification
# pin (1.6.0, a target revision per spec 9438d00) did not move.
# ---------------------------------------------------------------------------------------------
# 0.2.18 -> 0.2.19   promoted 2026-10-31   seed/alatyr := Stage2
#
# WHY: #1248 (PR #1266) — a function whose body ends in a statement `match` (or `if`, `unchecked`,
# `@alloc` block) has no tail expression, so its arms' values never took the declared result type:
# a literal-only `5 - 7` in such an arm of an `-> i64` function kept the operands' unsigned shape and
# trapped on the borrow. The arms now take the declared result type (Types §2.3), so the arithmetic
# guard is the result type's (Concurrency §6.5). The compiler's own trailing-match arms change, so
# the frozen seed must carry them; PR #1266's gate (run 41160558820) was red only at the fixpoint.
#
# THE DELTA (normalized .L<N> / .Lra<N>_<k>): 26 hunks, 78 added, 0 removed. One sentence: every
# literal `0 - 1` arm of a trailing statement match in an `-> i64` compiler function gains i64's
# signed overflow guard. Each hunk is exactly `jno 1f` / `ud2` / `1:` inserted directly after
# `subq %rbx, %rax`: 23 in lower::call_ret_enum_target_d, 2 in lower::ir::ir_find_accum, 1 in
# lower_layout::variant_index. The guard cannot fire on `0 - 1`. No other line shape moves.
#
# CONVERGENCE (bump first; native x86_64 omen):
# Stage1 == Stage2 == Stage3 GAS byte-identical RAW at 1601270 lines.
# GAS SHA-256: 6667f6b1b9a60dbd317f8cb5c9ad43cb9ca7ccd75e29723500c29cfbcfafb538.
# Stage2 == Stage3 BINARY SHA-256:
# 05071d7f9e18d3d0d4fe865aef95c7fe01d11d35382b1f8e7b6d45930cdd47fb (6096728 B).
# Stage1 SHA-256: 6ca9edd35e4f14af2632763bafea4820b4992858214c648670d1657a8fa69725.
# All three answer `alatyr 0.2.19, spec 1.6.0`.
# Superseded seed (0.2.18) SHA-256:
# 6b08598da68cfed9aacacb1b4100575388136903ab61b674cc4f489ceb93fc34 (6096680 B).
#
# The corpus was walked with Stage2 before promotion (#1258): it matches PR #1266's declared delta,
# result 2596be9a, with no compile/132 pair.
#
# The full gate ran on this promoted tree before it was pushed, and `scripts/fixpoint.sh` re-ran on it;
# that run, not this label, is the proof (the acceptance comment on #1266 names it).
#
# VERSION 0.2.18 -> 0.2.19, PATCH: a wrong trap on x86_64 became the correct value. The specification
# pin (1.6.0, a target revision per spec 9438d00) did not move.

# ---------------------------------------------------------------------------------------------
# 0.2.19 -> 0.2.20   promoted 2026-10-31   seed/alatyr := Stage2
#
# WHY: #1270 (#1268) gives a literal-only `+ - *` its position's type as context; the compiler's own
# literal subtractions now emit the signed guard, which the seed must carry for the fixpoint.
#
# THE DELTA (normalized .L<N> / .Lra<N>_<k>): 5 hunks, 11 added, 2 removed. One sentence:
# the compiler's own literal-only subtractions (IB_I64_MIN in ir::build::ib_lit_step, `i64(0 - 1)` in
# lower::param_tuple_layout_collect) now carry the signed guard `jno 1f; ud2` instead of the unsigned `jnc`.
#
# CONVERGENCE (bump first; scripts/promote.sh on native x86_64):
# Stage1 == Stage2 == Stage3 GAS byte-identical (normalized) at 1603028 lines.
# GAS SHA-256 (Stage2): 9bdea538cc11666df712b2be86a7fd229bfdc907b7818bd5d1f35040d498e942.
# Stage2 == Stage3 BINARY SHA-256:
# 094e46af061388a6b3db63ba42a071024097f1280895d45cddbf3de1251c87a0 (6105304 B).
# All three answer `alatyr 0.2.20, spec 1.6.0`. smoke = 42.
# Superseded seed (0.2.19) SHA-256:
# 05071d7f9e18d3d0d4fe865aef95c7fe01d11d35382b1f8e7b6d45930cdd47fb.
#
# scripts/fixpoint.sh was re-run on the promoted tree: *** TOOL-1 FIXPOINT: seed == Stage1 == Stage2 (1603028 lines); self-built compiler builds standalone ***
# The full gate is `scripts/promote.sh gate` on the committed promotion; its run is named in the PR.
#
# VERSION 0.2.19 -> 0.2.20, PATCH: a bug fix that makes valid programs run as the spec says; no surface changes.
# The specification pin (spec 1.6.0) did not move.

# ---------------------------------------------------------------------------------------------
# 0.2.20 -> 0.2.21   promoted 2026-11-01   seed/alatyr := Stage2
#
# WHY: #1209 (PR #1338): `deref(unchecked bitcast(ptr(S), x))` of a multi-word struct read only its first word on x86_64. The compiler binds `mar := deref(unchecked bitcast(ptr(rt::Arena), IRP_MARP))` at src/lower/ir.al:1355 and :1612, so its own emission changes and the frozen seed must carry it; PR #1338's gate (run 41278486294) was red only at the fixpoint.
#
# THE DELTA (normalized .L<N> / .Lra<N>_<k>): 50 hunks, 93 added, 85 removed. One sentence:
# both `mar` bindings (lower::ir::ir_field_barrier_ok and lower::ir::ir_check_stmts) now copy all three words of rt::Arena (`movq 0/8/16(%rax)`) instead of one, and every other hunk in those two functions is the frame-offset shift the larger frame causes; no other function moves.
#
# CONVERGENCE (bump first; scripts/promote.sh on native x86_64):
# Stage1 == Stage2 == Stage3 GAS byte-identical (normalized) at 1604399 lines.
# GAS SHA-256 (Stage2): 31b8695bb305462525b1e75cb9aab6794342ad0e7e61fea4a67fc2eeb0c13d2b.
# Stage2 == Stage3 BINARY SHA-256:
# c0570cd5e964768588f6e54a67de50a533576801c1cc47b452acacc381d171e2 (6113016 B).
# All three answer `alatyr 0.2.21, spec 1.6.0 (a target revision, not conformance; known deviations: https://github.com/alatyr-programming-language/compiler/blob/main/scripts/known-deviations.issues.tsv)`. smoke = 42.
# Superseded seed (0.2.20) SHA-256:
# 094e46af061388a6b3db63ba42a071024097f1280895d45cddbf3de1251c87a0.
#
# scripts/fixpoint.sh was re-run on the promoted tree: *** TOOL-1 FIXPOINT: seed == Stage1 == Stage2 (1604399 lines); self-built compiler builds standalone ***
# The full gate is `scripts/promote.sh gate` on the committed promotion; its run is named in the PR.
#
# VERSION 0.2.20 -> 0.2.21, PATCH: a wrong value on x86_64 became the correct one; no surface changes.
# The specification pin (spec 1.6.0 (a target revision, not conformance; known deviations: https://github.com/alatyr-programming-language/compiler/blob/main/scripts/known-deviations.issues.tsv)) did not move.

# ---------------------------------------------------------------------------------------------
# 0.2.21 -> 0.2.22   promoted 2026-11-06   seed/alatyr := Stage2
#
# WHY: #1295 (PR #1295): reading a sub-word (byte) field off a struct-returning call loaded a whole word on x86_64, so the upper bytes of the register survived into the value. The fix zero-extends every such read; it changes emitted code, so the frozen seed must carry it. #1295 fixes #1228 (mk(1).eek read the wrong field of a sub-word struct).
#
# THE DELTA (normalized .L<N> / .Lra<N>_<k>): 661 hunks, 661 added, 0 removed. One sentence:
# Every byte-width field read that previously took a whole register now zero-extends the byte into it, at 661 sites across the corpus; nothing is removed and no other instruction kind appears.
#
# CONVERGENCE (bump first; scripts/promote.sh on native x86_64):
# Stage1 == Stage2 == Stage3 GAS byte-identical (normalized) at 1625068 lines.
# GAS SHA-256 (Stage2): 5dcfc140e8317cec618087e5951630f1706074f5f833bd39867bcd27f7ea8033.
# Stage2 == Stage3 BINARY SHA-256:
# c239ce2c9c261d001f7f43445d0571f9bfa3de7c54b7bd4ea3f85f769ef15f89 (6190608 B).
# All three answer `alatyr 0.2.22, spec 1.8.0 (a target revision, not conformance; known deviations: https://github.com/alatyr-programming-language/compiler/blob/main/scripts/known-deviations.issues.tsv)`. smoke = 42.
# Superseded seed (0.2.21) SHA-256:
# c0570cd5e964768588f6e54a67de50a533576801c1cc47b452acacc381d171e2.
#
# scripts/fixpoint.sh was re-run on the promoted tree: *** TOOL-1 FIXPOINT: seed == Stage1 == Stage2 (1625068 lines); self-built compiler builds standalone ***
# The full gate is `scripts/promote.sh gate` on the committed promotion; its run is named in the PR.
#
# VERSION 0.2.21 -> 0.2.22, PATCH: a wrong value on x86_64 became the correct one; no surface changes.
# The specification pin (spec 1.8.0 (a target revision, not conformance; known deviations: https://github.com/alatyr-programming-language/compiler/blob/main/scripts/known-deviations.issues.tsv)) did not move.

# ---------------------------------------------------------------------------------------------
# 0.2.22 -> 0.2.23   promoted 2026-11-07   seed/alatyr := Stage2
#
# WHY: #1411 (fixes #1398): a checked signed `%` reused the `MIN / -1` overflow guard, so a checked i64 `MIN % -1` trapped on all four backends, where spec 1.8.0 Concurrency §6.1 says it yields 0 without trapping. The fix asks the guard of `/` alone and, on x86_64, skips `idivq` with a zero remainder on a -1 divisor. It changes the code emitted for the compiler's own checked signed `%`, so the frozen seed must carry it.
#
# THE DELTA (normalized .L<N> / .Lra<N>_<k>): 3 hunks, 3 added, 6 removed. One sentence:
# At the compiler's one checked signed `%` site, the `MIN / -1` trap guard (compare with the minimum, `ud2`) is replaced by zeroing `%rdx` before the -1 test and jumping past `idivq` when the divisor is -1; nothing else changes.
#
# CONVERGENCE (bump first; scripts/promote.sh on native x86_64):
# Stage1 == Stage2 == Stage3 GAS byte-identical (normalized) at 1628657 lines.
# GAS SHA-256 (Stage2): af7471e47e63889643dab56fcf00a5da520b152c888b9a9303fd26d14db64f2e.
# Stage2 == Stage3 BINARY SHA-256:
# 666f7d246983caea8d7e0240c07a7c72a9ff878428bd6e300ab1fc0368cfcb1f (6204400 B).
# All three answer `alatyr 0.2.23, spec 1.8.0 (a target revision, not conformance; known deviations: https://github.com/alatyr-programming-language/compiler/blob/main/scripts/known-deviations.issues.tsv)`. smoke = 42.
# Superseded seed (0.2.22) SHA-256:
# c239ce2c9c261d001f7f43445d0571f9bfa3de7c54b7bd4ea3f85f769ef15f89.
#
# scripts/fixpoint.sh was re-run on the promoted tree: *** TOOL-1 FIXPOINT: seed == Stage1 == Stage2 (1628657 lines); self-built compiler builds standalone ***
# The full gate is `scripts/promote.sh gate` on the committed promotion; its run is named in the PR.
#
# VERSION 0.2.22 -> 0.2.23, PATCH: a trap where a value is due became the correct value on all four backends; no surface changes.
# The specification pin (spec 1.8.0 (a target revision, not conformance; known deviations: https://github.com/alatyr-programming-language/compiler/blob/main/scripts/known-deviations.issues.tsv)) did not move.

# ---------------------------------------------------------------------------------------------
# 0.2.23 -> 0.2.24   promoted 2026-11-07   seed/alatyr := Stage2
#
# WHY: #1290 (fixes #1272): on x86_64 a `+ - *` took its width only from its operands' source spelling, and a global narrow constant has none, so the operation ran at 64 bits: `unchecked (A + A)` over `A : i32` did not wrap, a checked one did not trap, and an `i32` `MIN / -1` reached `idivq` (SIGFPE). Where no operand names a width, sema's record of the operation now gives it. The compiler's own source has such operations, so the frozen seed must carry it.
#
# THE DELTA (normalized .L<N> / .Lra<N>_<k>): 32 hunks, 65 added, 17 removed. One sentence:
# At 16 checked `u8` arithmetic sites whose operand is a global narrow constant, the 64-bit carry test (`jnc`) becomes a test that the result fits 8 bits (`shrq $8` + `jz`) followed by a zero-extension to the byte, and the one multiply among them becomes `imulq`; nothing else changes.
#
# CONVERGENCE (bump first; scripts/promote.sh on native x86_64):
# Stage1 == Stage2 == Stage3 GAS byte-identical (normalized) at 1628964 lines.
# GAS SHA-256 (Stage2): a715defbd43bac476dedc04f4305e87be28003f370c295b49580ae0ee6db0a32.
# Stage2 == Stage3 BINARY SHA-256:
# b4a30699ba1b33a23ecb027862bc4ee49a4b10897c9c6bd3871e80fc20726df9 (6204520 B).
# All three answer `alatyr 0.2.24, spec 1.8.0 (a target revision, not conformance; known deviations: https://github.com/alatyr-programming-language/compiler/blob/main/scripts/known-deviations.issues.tsv)`. smoke = 42.
# Superseded seed (0.2.23) SHA-256:
# 666f7d246983caea8d7e0240c07a7c72a9ff878428bd6e300ab1fc0368cfcb1f.
#
# scripts/fixpoint.sh was re-run on the promoted tree: *** TOOL-1 FIXPOINT: seed == Stage1 == Stage2 (1628964 lines); self-built compiler builds standalone ***
# The full gate is `scripts/promote.sh gate` on the committed promotion; its run is named in the PR.
#
# VERSION 0.2.23 -> 0.2.24, PATCH: wrong values and a crash on x86_64 became the correct values or the due trap; no surface changes.
# The specification pin (spec 1.8.0 (a target revision, not conformance; known deviations: https://github.com/alatyr-programming-language/compiler/blob/main/scripts/known-deviations.issues.tsv)) did not move.

# ---------------------------------------------------------------------------------------------
# 0.2.24 -> 0.3.0   promoted 2026-11-13   seed/alatyr := Stage2
#
# WHY: #1604 (Refs #980) makes the shared IR the default x86_64 emitter, and the compiler's own build is an x86 surface, so the frozen seed must carry the IR emission or TOOL-1 cannot hold (gate run 43318713113 on the PR head: full_fp DIFFER seed=1664556 gas1=gas2=1691550).
#
# THE DELTA (normalized .L<N> / .Lra<N>_<k> / .Lxir<N>_<k>): 6567 hunks, 61393 added, 34399 removed. One sentence:
# The 464 compiler functions the IR builder builds, verifies and selects are now emitted from the shared IR (each marked `# ir: selected from the shared IR`, each ending in one `.Lxir<N>_ret` epilogue; the 297 that branch take `.Lxir<N>_<k>` block labels, pass values through frame slots instead of `pushq`-staged operands, and materialize a condition with `cmpq`/`sete`/`movzbl` then test it with `testq`/`jz` where legacy fused `cmpq`/`je`), while the other 5197 of the 5661 global symbols (4505 of the 4969 functions, and all 692 data symbols) are byte-identical once labels are normalized.
#
# CONVERGENCE (bump first; scripts/promote.sh on native x86_64):
# Stage1 == Stage2 == Stage3 GAS byte-identical (normalized) at 1691550 lines.
# GAS SHA-256 (Stage2): 7e508d5e9a16c5498357120f632af35b069bf64985b24bfcdce3b3706eb7e862.
# Stage2 == Stage3 BINARY SHA-256:
# b50504a7cf085c6a160feab3d77d44fa91961537cd2836803f46c6a26ac20817 (6494000 B).
# All three answer `alatyr 0.3.0, spec 1.10.0 (a target revision, not conformance; known deviations: https://github.com/alatyr-programming-language/compiler/blob/main/scripts/known-deviations.issues.tsv)`. smoke = 42.
# Superseded seed (0.2.24) SHA-256:
# b4a30699ba1b33a23ecb027862bc4ee49a4b10897c9c6bd3871e80fc20726df9.
#
# scripts/fixpoint.sh was re-run on the promoted tree: *** TOOL-1 FIXPOINT: seed == Stage1 == Stage2 (1691550 lines); self-built compiler builds standalone ***
# The full gate is `scripts/promote.sh gate` on the committed promotion; its run is named in the PR.
#
# VERSION 0.2.24 -> 0.3.0, MINOR: new surface by CHANGELOG.md "Versioning policy": the `alatyr x86-legacy` verb appears, and x86_64 programs the legacy emitter refused now compile and run (#980, #406). Not MAJOR, a judgement at the edge of the policy: the one entry that stops a valid program is #1502's fail-loud stub on aarch64/riscv64/wasm, which also traps a typed constant's block-local shadow that answered correctly. Those cases were miscompiled all the same (the declaration stored into the constant's own `.data` cell / `global`; only the folded reads hid it), so the change turns a miscompile into a loud failure, the policy's PATCH rule; the residual stays published as the open #1502 in scripts/known-deviations.issues.tsv until a block-local declaration gets a slot of its own. Every other entry is a PATCH.
# The specification pin (spec 1.10.0 (a target revision, not conformance; known deviations: https://github.com/alatyr-programming-language/compiler/blob/main/scripts/known-deviations.issues.tsv)) did not move.

# ---------------------------------------------------------------------------------------------
# 0.3.0 -> 0.3.1   promoted 2026-11-14   seed/alatyr := Stage2
#
# WHY: #1631 (Refs #1026) lets the shared IR build `out` / `in out` struct and enum parameters; for 38 of the compiler's own functions that was the only remaining IR refusal, so the IR now emits them and the frozen seed must carry that emission or TOOL-1 cannot hold (gate run 43549454603 on 09cf317c, whose tree the landed head 12fe78b5 keeps with one commit-message line restored: full_fp DIFFER seed=1699679 gas1=gas2=1699750).
#
# THE DELTA (normalized .L<N> / .Lra<N>_<k> / .Lxir<N>_<k>): 333 hunks, 1463 added, 1392 removed. One sentence:
# 38 more compiler functions are now emitted from the shared IR (465 -> 503 marked `# ir: selected from the shared IR`; 16 of the 38 branch, so 298 -> 314 take `.Lxir<N>_<k>` block labels): exactly the functions whose only remaining IR refusal was an `out` / `in out` aggregate parameter, now bound to the caller's place by reference, with the IR's frame-slot code in place of the legacy emitter's `pushq`/`popq`-staged operands; the other 5669 of the 5707 global symbols are byte-identical once labels are normalized.
#
# CONVERGENCE (bump first; scripts/promote.sh on native x86_64):
# Stage1 == Stage2 == Stage3 GAS byte-identical (normalized) at 1699750 lines.
# GAS SHA-256 (Stage2): 60be54f7958217604ae93273a91e8f688d5e7a1163264b4657739ff480183805.
# Stage2 == Stage3 BINARY SHA-256:
# 69089d2290c70aec24137d62c9593fdb924a0d542b90365b8c3b8c182e999ab4 (6524904 B).
# All three answer `alatyr 0.3.1, spec 1.10.0 (a target revision, not conformance; known deviations: https://github.com/alatyr-programming-language/compiler/blob/main/scripts/known-deviations.issues.tsv)`. smoke = 42.
# Superseded seed (0.3.0) SHA-256:
# b50504a7cf085c6a160feab3d77d44fa91961537cd2836803f46c6a26ac20817.
#
# scripts/fixpoint.sh was re-run on the promoted tree: *** TOOL-1 FIXPOINT: seed == Stage1 == Stage2 (1699750 lines); self-built compiler builds standalone ***
# The full gate is `scripts/promote.sh gate` on the committed promotion; its run is named in the PR.
#
# VERSION 0.3.0 -> 0.3.1, PATCH by CHANGELOG.md "Versioning policy": every entry since 0.3.0 is a defect fixed with no new surface. #1026 turns a trap where a value is due into the correct value (aarch64, riscv64 and wasm trapped on an `in out` struct parameter), and #1514 a wrong value into the right one (x86_64 read the wrong bytes of a narrow-array view). #1633 turns a silent wrong value (a whole `p = v` into an `out` / `in out` aggregate parameter never reached the caller on aarch64, riscv64 and wasm) into a located refusal, the policy's PATCH rule for a loud failure; the residual stays published as the open #1633. Not MAJOR, a judgement at the edge of the policy: a valid program whose callee assigns the whole parameter and reads it back only inside the callee may have answered correctly on those three backends and now stops compiling; the store still never reached the caller's place, which Functions §2.1 and §4.1 make the parameter denote, so the code was miscompiled even where the visible answer was right (not measured; the same edge 0.3.0 named for #1502). #942 newly refuses returning an integer of the other signedness, which Types §4.3 makes explicit, so the refused programs are invalid ones. #1390, #1571 and #1648 are under scripts/ and do not move the version. No CLI verb or flag appears and no construct that was rejected is newly accepted.
# The specification pin (spec 1.10.0 (a target revision, not conformance; known deviations: https://github.com/alatyr-programming-language/compiler/blob/main/scripts/known-deviations.issues.tsv)) did not move.

# ---------------------------------------------------------------------------------------------
# 0.3.1 -> 0.3.2   promoted 2026-11-15   seed/alatyr := Stage2
#
# WHY: # #1576 (carried by #1674) lets the shared IR build `str` values: literals, `.len`, `s[i]` with the code-point boundary check Stdlib appendix § 3.6 owes (#1550), and `str` parameters, arguments and results. The compiler is full of string literals, and until now any function carrying one was NotYet and stayed on the legacy emitter; with #1641/#1626 array parameters, #1632 parameter directions and #1577 `when`-alternative constants also building, 196 of the compiler's own functions moved to the IR, so the seed had to be rebuilt to carry that emission.
#
# THE DELTA (normalized .L<N> / .Lra<N>_<k> / .Lxir<N>_<k>): 4313 hunks, 34797 added, 20675 removed. One sentence:
# # 196 more compiler functions are emitted from the shared IR (510 -> 706 of its 5785 global symbols): each is a function whose body carries a string literal, an array parameter or a `when`-alternative constant, which the builder refused before #1674, #1641, #1632 and #1577. Every other symbol is byte-identical once labels are normalized: all 510 already IR-emitted, and all 5078 that stayed on the legacy emitter.
#
# CONVERGENCE (bump first; scripts/promote.sh on native x86_64):
# Stage1 == Stage2 == Stage3 GAS byte-identical (normalized) at 1726563 lines.
# GAS SHA-256 (Stage2): 7d173ff8b4fd6d2f10c45c3914777990a1bb4d353bbfede4bd1e22c8f9f91be6.
# Stage2 == Stage3 BINARY SHA-256:
# 91f3be63ff867fedd4e266b4a9eaa5aa3f70f3a4ac693019a0c1809895cd63e1 (6680064 B).
# All three answer `alatyr 0.3.2, spec 1.10.0 (a target revision, not conformance; known deviations: https://github.com/alatyr-programming-language/compiler/blob/main/scripts/known-deviations.issues.tsv)`. smoke = 42.
# Superseded seed (0.3.1) SHA-256:
# 69089d2290c70aec24137d62c9593fdb924a0d542b90365b8c3b8c182e999ab4.
#
# scripts/fixpoint.sh was re-run on the promoted tree: *** TOOL-1 FIXPOINT: seed == Stage1 == Stage2 (1726563 lines); self-built compiler builds standalone ***
# The full gate is `scripts/promote.sh gate` on the committed promotion; its run is named in the PR.
#
# VERSION 0.3.1 -> 0.3.2, PATCH by CHANGELOG.md "Versioning policy": every entry since 0.3.1 is a defect fixed with no new surface. #1576 turns the twins' runtime trap on a `str` value into the correct value, and makes x86_64 trap where #1550 answered a continuation byte; #1626/#1632 fix array-parameter reads and newly refuse a write through an `in` parameter, which the specification declares invalid (Memory § 3.4) - the defect was accepting it; #1577 types a `when`-alternative constant; #1662 holds two callers the array-parameter plan missed. No program the specification calls valid stops compiling, and no construct, backend shape or CLI verb appears.
# The specification pin (spec 1.10.0 (a target revision, not conformance; known deviations: https://github.com/alatyr-programming-language/compiler/blob/main/scripts/known-deviations.issues.tsv)) did not move.

# ---------------------------------------------------------------------------------------------
# 0.3.2 -> 0.4.0   promoted 2026-11-18   seed/alatyr := Stage2
#
# WHY: #1711 (carried by #1717) lets the shared IR take a niche-folded `Option(ptr(T))` whatever its variant order; the compiler's own `src/ast.al` declares `Option` with `Some` first, so until now every compiler function with an `Option(ptr(T))` parameter or result was NotYet and stayed on the legacy emitter. With #1731 (generic enum instances with an aggregate payload, #1033; it also closes #1726 and #1728) and #1725 (`deref(p)` read whole, #1723) also building, and the fixes landed on main since 0.3.2 (#1576, #1705, #1663, #1684), 299 of the compiler's own functions moved to the IR, so the seed has to carry that emission or TOOL-1 cannot hold (gate run 44325246154 on e5ec3431's parent 08d1af63: full_fp DIFFER seed=1748931 gas1=gas2=1804326).
#
# THE DELTA (normalized .L<N> / .Lra<N>_<k> / .Lxir<N>_<k> / .Lxir<N>_s<k>): 7653 hunks, 99446 added, 44051 removed. One sentence:
# 299 more compiler functions are emitted from the shared IR (713 -> 1012 marked `# ir: selected from the shared IR`, of 5889 global symbols): each was emitted by the legacy x86_64 path and is now built, verified and selected by the shared IR, which since this set takes the shapes those functions carry (`Some`-first folded `Option(ptr(T))`, enum instances with aggregate payloads, aggregate `deref(p)` reads, aggregate arrays; the per-function cause was not measured); the other 5590 symbols, including all 713 already IR-emitted, are byte-identical once labels are normalized.
#
# CONVERGENCE (bump first; scripts/promote.sh on native x86_64):
# Stage1 == Stage2 == Stage3 GAS byte-identical (normalized) at 1804326 lines.
# GAS SHA-256 (Stage2): 8b09cafbaa0b3370d29893a1a3530bd9fd6146c08f78e06afd0ecef3fe2e54b4.
# Stage2 == Stage3 BINARY SHA-256:
# 211c1de9b80d732e1f079137bc16f8b15f885d9ffa713b7789a53095a2a98d05 (7045880 B).
# All three answer `alatyr 0.4.0, spec 1.10.0 (a target revision, not conformance; known deviations: https://github.com/alatyr-programming-language/compiler/blob/main/scripts/known-deviations.issues.tsv)`. smoke = 42.
# Superseded seed (0.3.2) SHA-256:
# 91f3be63ff867fedd4e266b4a9eaa5aa3f70f3a4ac693019a0c1809895cd63e1.
#
# scripts/fixpoint.sh was re-run on the promoted tree: *** TOOL-1 FIXPOINT: seed == Stage1 == Stage2 (1804326 lines); self-built compiler builds standalone ***
# The full gate is `scripts/promote.sh gate` on the committed promotion; its run is named in the PR.
#
# VERSION 0.3.2 -> 0.4.0, MINOR by CHANGELOG.md "Versioning policy": a construct that used to be rejected now works. Measured on omen 2026-11-17: seed 0.3.2 refuses test/ir_agg_arr_local.al (`selfhost: tuple/array element field not resolvable — mixed-kind tuple PARAM field access`, rc 1) and Stage1 of this tree builds it and answers 42; #1705 makes fixed arrays of struct elements and uninitialized aggregate locals run where x86_64 refused them, the class 0.3.0 was MINOR for. Not MAJOR: the new refusals reject programs the specification declares invalid (#1663, #1434/#1719, Memory §3-§4.4, Functions §2.3) or turn a crash or a lost write into a located failure (#1684's one-byte and module-global-array element places, which died with SIGSEGV; wasm's scalar `out` write, which was lost, now traps — the policy's PATCH rule for a loud failure, residual published as #1692). #1728 moves float-parameter functions back to the legacy emitter, which compiles them; no program the specification calls valid stops compiling. #1033's label split, #1675 and #1687 change no build.
# The specification pin (spec 1.10.0 (a target revision, not conformance; known deviations: https://github.com/alatyr-programming-language/compiler/blob/main/scripts/known-deviations.issues.tsv)) did not move.

# ---------------------------------------------------------------------------------------------
# 0.4.0 -> 0.5.0   promoted 2026-11-20   seed/alatyr := Stage2
#
# WHY: #1748 (Closes #1744) lets the shared IR build a call spelled with a module path (`m::f`):
# `ib_callee` takes the declaration from `lower::resolve_callee_idx`, the one resolver x86's
# `emit_mangled_call` already uses, and prints the symbol from that index through the one mangling
# table (`ir::put_fn_symbol`) — no second resolver, no re-lookup by string in the caller's module.
# #1773 (Refs #1772) lets it build a bare call `f(...)` whose name several modules declare, accepting
# that resolver's answer only when the calling module binds the name (`lower::bare_callee_own`: its
# own declaration, or what its alias or listed projection import names); until then the builder counted
# name-hits across ALL modules and refused them as an "overload set", where Functions §1.4 FN-7 makes
# an overload set the bindings in ONE scope. Until this pair every function carrying such a call stayed
# on the legacy emitter: `qualified callee that resolves to no function here` was the largest single
# call refusal in the compiler (625 src functions at #1748's base, none at its head) and `overload
# set` was the second (187, none at #1773's head), so the frozen seed must carry the IR's emission
# of them or TOOL-1 cannot hold. Census at this head (omen, native x86_64, `alatyr ir --modules` over
# the 41 src files): seed 0.4.0 builds 1151 of 5299 src functions, Stage2 of this tree builds 1353
# (+202, none lost), verify_failed=0. Gate evidence: run 44592824379 on the stack head 5a6f5c23 — the
# content this merged object carries, differing from it only by scripts/ir_census.targets.baseline,
# which main moved with #1778 — was red ONLY at `full_fp DIFFER seed=1815672 gas1=gas2=1821288` in
# all four parts: the seed's emission is 5616 lines short of Stage1's, and that gap is what this
# promotion closes. The promoted object's own full gate is `scripts/promote.sh gate` on the committed
# promotion; its run is named in the PR.
#
# THE DELTA (normalized .L<N> / .Lra<N>_<k> / .Lxir<N>_<k> / .Lxir<N>_s<k>): 2342 hunks, 17837 added, 12221 removed. One sentence:
# 147 more of the compiler's own functions are emitted from the shared IR (1021 -> 1168 marked
# `# ir: selected from the shared IR`, of the same 5935 global symbols on both sides, none added and
# none dropped): each is a function carrying a call the builder refused until #1748 (a callee spelled
# `m::f`) or until #1773 (a bare callee several modules declare, bound by the calling module), and its
# body is now the IR's — values pass through frame slots (`movq %rax, -N(%rbp)` 3320 added,
# `movq -N(%rbp), %rax` 1630) where legacy staged them on the stack (`pushq %rax` 1394 removed,
# `popq %rdi` 539), its blocks carry `.LxirN_K` labels (1200) where legacy carried `.LN` (988), and a
# condition is materialized with `cmpq`/`sete`/`movzbl` and then tested (`testq %rax, %rax` 589,
# `jz .LxirN_K` 582) where legacy fused the two (`je .LN` 525). Every other symbol is byte-identical
# once labels are normalized: 5788 of the 5935, and the file preamble — measured per symbol with
# scripts/gas_normalize.sh over target/promote/gas_seed.s and target/promote/gas1.s with the selector's
# marker line excluded from the bodies, which leaves no differing symbol outside those 147 (all 147
# contain at least one `call`; which of the two causes each one is was not measured per function).
#
# CONVERGENCE (bump first; scripts/promote.sh on native x86_64):
# Stage1 == Stage2 == Stage3 GAS byte-identical (normalized) at 1821288 lines.
# GAS SHA-256 (Stage2): 55c423ac3be0e49b5d2b613bd742182d7d3659b5756fe448a6f40d21ebb50356.
# Stage2 == Stage3 BINARY SHA-256:
# f11233069581b87805f16f4878ddb0e3eb79103ea41bb2a178585f62b9b1b379 (7150600 B).
# All three answer `alatyr 0.5.0, spec 1.10.0 (a target revision, not conformance; known deviations: https://github.com/alatyr-programming-language/compiler/blob/main/scripts/known-deviations.issues.tsv)`. smoke = 42.
# Superseded seed (0.4.0) SHA-256:
# 211c1de9b80d732e1f079137bc16f8b15f885d9ffa713b7789a53095a2a98d05.
#
# scripts/fixpoint.sh was re-run on the promoted tree: *** TOOL-1 FIXPOINT: seed == Stage1 == Stage2 (1821288 lines); self-built compiler builds standalone ***
# The full gate is `scripts/promote.sh gate` on the committed promotion; its run is named in the PR.
#
# VERSION 0.4.0 -> 0.5.0, MINOR by CHANGELOG.md "Versioning policy": a construct that used to be
# rejected now works. Measured on omen 2026-11-20 with the superseded seed binary (0.4.0, sha256
# 211c1de9b80d732e1f079137bc16f8b15f885d9ffa713b7789a53095a2a98d05) against Stage2 of this tree: seed
# 0.4.0 refuses test/inout_agg_whole_assign_struct.al, test/inout_agg_whole_assign_enum.al and
# test/inout_agg_whole_assign_ir_caller.al (`selfhost: a whole-value assignment to an `out` / `in out`
# struct or enum parameter is not lowered yet`, rc 1) and this tree builds all three and answers 42
# (#1633, landed as #1760); seed 0.4.0 refuses test/issue1746_shadow_callee_earlier.al (`check: type
# mismatch at line 10 in issue1746_shadow_callee_earlier`, rc 1) and this tree builds it and answers 42
# (#1746, landed as #1755). The five #1744/#1772 package fixtures do NOT by themselves move the class:
# seed 0.4.0 builds and runs every one of them at 42 on x86_64 and emits them for the twins with the
# same line counts as 0.5.0 (aarch64/riscv64/wat 226/276/287, 71/91/52, 58/76/42, 282/347/350,
# 202/258/187 lines) — what #1748 and #1773 move is which emitter builds the compiler's own functions,
# not what the compiler accepts. Newly refusing is PATCH: seed 0.4.0 accepted
# test/package/issue1753_method_recv_reject, issue1753_method_recv_reject_late,
# issue1746_qualified_arg_plain_reject and issue1746_qualified_arg_intrinsic_reject (build rc 0, each
# running a same-named function of another type), and 0.5.0 refuses each with a located `type mismatch`
# at the call — programs the specification declares invalid (Modules §3, §5; Functions §2.2;
# Declarations §7.1), so the defect was accepting them. Not MAJOR: no program the specification calls
# valid stops compiling or changes its answer — the corpus manifest held at match and ir_diff held at
# its baseline in run 44592824379 — and #1733, #1758 only name refusal causes.
# The specification pin (spec 1.10.0 (a target revision, not conformance; known deviations: https://github.com/alatyr-programming-language/compiler/blob/main/scripts/known-deviations.issues.tsv)) did not move.

# ---------------------------------------------------------------------------------------------
# 0.5.0 -> 0.6.0   promoted 2026-11-21   seed/alatyr := Stage2
#
# WHY: five PRs landed together, because two of them change the compiler's own emission and owe a
# reseed. #1787 (IR-35, Refs #1786) builds the integer<->pointer `bitcast` inside an `unchecked`
# grant as one word carried unchanged (`OpBits`), on all four selectors; #1793 (IR-36, Refs #980,
# #1786) builds `str_at(p, n)`, byte-pointer `p + n` and `==`/`!=` over `str`. Together they let the
# shared IR build 526 more of the compiler's own functions: `alatyr ir --modules` over the 41 src
# files builds 1359 of 5320 under seed 0.5.0 and 1885 of 5320 under Stage2 of this tree (35.4%),
# verify_failed=0 (scripts/ir_census.sh with ALATYR=target/stage2). The other two carry no emission
# change of their own: #1484 (#554) makes x86_64 `deref(ptr(local)).field` on a struct local read the
# field (it read nothing), and refuses a raw union member read through that shape with a located
# message rather than reading the whole word; #1788 (Refs #1786) holds the src/ and lib/ builder counts
# with a floor in the full gate (scripts only). #1823 (Refs #1822) passes the missing field count
# at the `check` path's `d_manifest_type_source(bld)` call: the first candidate of this promotion
# (5a99f7b8, gate run 44849954824) was red because that call read its count from a stray %rsi, which
# the IR-built `d_is_root_path` before it leaves holding a stack address where the legacy one left 7
# (`rt: StrBuf overflow` in `check` on test/package/root_main and the mod8/tool17 root fixtures).
# Found by splicing the seed's legacy body of each newly IR-selected function back into Stage2's GAS
# and bisecting to that one function, whose IR body is correct; the checker hole is #1822.
#
# THE DELTA (normalized .L<N> / .Lra<N>_<k> / .Lxir<N>_<k> / .Lxir<N>_s<k>): 11459 hunks, 201410 added, 100671 removed. One sentence:
# 385 more of the compiler's own functions are emitted from the shared IR (1175 -> 1560 marked
# `# ir: selected from the shared IR`, of the same 5957 symbols on both sides, none added, none
# dropped, none that was IR-selected falling back): their bodies are now the IR's — values pass through
# frame slots (`movq %rax, -N(%rbp)` 42065 added, `movq -N(%rbp), %rax` 33851) where legacy staged them
# on the stack (`pushq %rax` 7982 removed, `popq %rax` 4380), blocks carry `.LxirN_K` labels (17907
# added) where legacy carried `.LN` (13380 removed), and a condition is materialized and then tested
# (`testq %rax, %rax` 8779, `jz .LxirN_K` 6982, `movzbl %al, %eax` 6863). Every other symbol is
# byte-identical once labels are normalized: 5572 of the 5957, and the file preamble — measured per
# symbol with scripts/gas_normalize.sh over target/promote/gas_seed.s and target/promote/gas1.s with
# the selector's marker line excluded, and the set of differing symbols equals the set of newly marked
# ones exactly.
#
# CONVERGENCE (bump first; scripts/promote.sh on native x86_64):
# Stage1 == Stage2 == Stage3 GAS byte-identical (normalized) at 1928066 lines.
# GAS SHA-256 (Stage2): f0a5ba9b70cb0c06818c41e41417b99b079bc282d97083bee338ca387e176aa3.
# Stage2 == Stage3 BINARY SHA-256:
# bb7c59b4ef6e6583bf53edf00dff797a0a3e8fffb70b609ad919e8a5a15965a2 (7844160 B).
# All three answer `alatyr 0.6.0, spec 1.10.0 (a target revision, not conformance; known deviations: https://github.com/alatyr-programming-language/compiler/blob/main/scripts/known-deviations.issues.tsv)`. smoke = 42.
# Superseded seed (0.5.0) SHA-256:
# f11233069581b87805f16f4878ddb0e3eb79103ea41bb2a178585f62b9b1b379.
#
# scripts/fixpoint.sh was re-run on the promoted tree: *** TOOL-1 FIXPOINT: seed == Stage1 == Stage2 (1928066 lines); self-built compiler builds standalone ***
# The full gate is `scripts/promote.sh gate` on the committed promotion; its run is named in the PR.
#
# VERSION 0.5.0 -> 0.6.0, MINOR by CHANGELOG.md "Versioning policy": a backend gains a shape.
# Measured on omen 2026-11-21 with scripts/corroboration.sh: under the superseded seed binary (0.5.0,
# sha256 f11233069581b87805f16f4878ddb0e3eb79103ea41bb2a178585f62b9b1b379) test/fmt_operators_enum.al
# answers x86=RUN42 x86-ir=RUN42 aarch64=TRAP(5) riscv64=TRAP(5) wat=TRAP(6); under Stage2 of this tree
# it answers RUN42 on all five columns (#1793: the twins and wasm now take from the IR the `str`
# operations they used to trap on; the corpus expected-delta carries these three EXIT-CHANGED rows from
# #1793 and one wasm DETAIL-CHANGED row from #1787, test/package/visibility_legal/src/geo.al, whose
# assemble refusal keeps its exit code and changes only its message). The
# rest is PATCH: #1484 turns a silent wrong value (#554) into the right one, and turns the raw-union
# narrow-member read through `deref(ptr(local))` — a wrong value on that path — into a located refusal
# (test/issue554_deref_ptr_local_union_reject.al); the direct `x.b` form is #1794. Not MAJOR: no program
# the specification calls valid stops compiling or changes its answer — the corpus manifest moves only
# by the four declared pairs of scripts/corpus.expected-delta (REALISED), and ir_diff holds its baseline.
# A pre-existing crash seen while measuring, not moved by this promotion: `alatyr x86-ir` segfaults on
# test/issue926_const_qualified_same_name_ok.al under seed 0.5.0 and under Stage2 alike (#1567, a
# known-deviations row).
# The specification pin (spec 1.10.0 (a target revision, not conformance; known deviations: https://github.com/alatyr-programming-language/compiler/blob/main/scripts/known-deviations.issues.tsv)) did not move.

# ---------------------------------------------------------------------------------------------
# 0.6.0 -> 0.7.0   promoted 2026-11-21   seed/alatyr := Stage2
#
# WHY: five PRs landed together, because four of them change the compiler's own emission and owe a
# reseed. #1801 (IR-38, Refs #1786) builds a whole `deref(q)` read whose operand's declaration spells
# no pointee from the pointee sema recorded for the `deref` node; #1805 (IR-40, Refs #1786) calls a
# generic function's instance from an IR-built function by its shared mangled symbol; #1807 (IR-39,
# Refs #1786) builds a struct with an array or aggregate field through a pointer, and keeps a folded
# `Option(ptr)` field of a returned struct literal (#1688); #1832 (IR-41, Refs #1786) returns a struct
# of one to seven words in registers exactly as legacy x86 does (eight words stay legacy, through the
# hidden pointer) and widens every narrow field to a word before the return. Together they let the
# shared IR build 996 more of the compiler's own functions: `alatyr ir --modules` over the src
# files held 1885 of 5320 at main 035f7d43 (its floor, scripts/ir_census.src.baseline) and builds
# 2881 of 5349 under Stage2 of this tree (53.9%), verify_failed=0 (scripts/ir_census.sh with
# ALATYR=target/stage2). #1826 (Refs #1507) passes every
# required argument at seven of the compiler's own calls that bound fewer or more arguments than their
# callee declares — the shape (#1822) that turned the first 0.6.0 candidate red, here removed before a
# newly IR-built neighbour could expose it (its edits are source, so they sit on both sides of the
# delta below).
#
# THE DELTA (normalized .L<N> / .Lra<N>_<k> / .Lxir<N>_<k> / .Lxir<N>_s<k>): 19028 hunks, 226759 added, 136982 removed. One sentence:
# 771 more of the compiler's own functions are emitted from the shared IR (1568 -> 2339 marked
# `# ir: selected from the shared IR`, of the same 5986 symbols on both sides, none added, none
# dropped, none that was IR-selected falling back): their bodies are now the IR's — values pass through
# frame slots (`movq %rax, -N(%rbp)` 42622 added, `movq -N(%rbp), %rax` 24353) where legacy staged them
# on the stack (`pushq %rax` 11136 removed), blocks carry `.LxirN_K` labels (17507 added) where legacy
# carried `.LN` (12865 removed), and a condition is materialized and then tested (`testq %rax, %rax`
# 8378, `jz .LxirN_K` 8048, `movzbl %al, %eax` 6808). Every other symbol is byte-identical once labels
# are normalized (`.LxirN_ret` included): 5215 of the 5986 — measured per symbol over
# target/promote/gas_seed.s and target/promote/gas1.s with the selector's marker line excluded, and
# the set of differing symbols equals the set of newly marked ones exactly (both files are this tree,
# emitted by the 0.6.0 seed and by Stage1, so the batch's source edits are on both sides).
#
# CONVERGENCE (bump first; scripts/promote.sh on native x86_64):
# Stage1 == Stage2 == Stage3 GAS byte-identical (normalized) at 2027330 lines.
# GAS SHA-256 (Stage2): 466c4486934624bcfa05b7417cc70cc3c732c1679588c046e6aeaf18f05cb0ca.
# Stage2 == Stage3 BINARY SHA-256:
# 37849383daa5dc485e937452b4355b1108b0459ed97536c384a8950f3c2a3689 (8484328 B).
# All three answer `alatyr 0.7.0, spec 1.10.0 (a target revision, not conformance; known deviations: https://github.com/alatyr-programming-language/compiler/blob/main/scripts/known-deviations.issues.tsv)`. smoke = 42.
# Superseded seed (0.6.0) SHA-256:
# bb7c59b4ef6e6583bf53edf00dff797a0a3e8fffb70b609ad919e8a5a15965a2.
#
# scripts/fixpoint.sh was re-run on the promoted tree: *** TOOL-1 FIXPOINT: seed == Stage1 == Stage2 (2027330 lines); self-built compiler builds standalone ***
# The full gate is `scripts/promote.sh gate` on the committed promotion; its run is named in the PR.
#
# VERSION 0.6.0 -> 0.7.0, MINOR by CHANGELOG.md "Versioning policy": a backend gains a shape.
# Measured on omen 2026-11-21 with scripts/corroboration.sh: under the superseded seed binary (0.6.0,
# sha256 bb7c59b4ef6e6583bf53edf00dff797a0a3e8fffb70b609ad919e8a5a15965a2) test/struct_enum_field_return.al
# answers x86=RUN42 x86-ir=RUN42 aarch64=TRAP(5) riscv64=TRAP(5) wat=TRAP(6); under Stage2 of this tree
# it answers RUN42 on all five columns (#1832: the twins and wasm now take the struct result with an
# enum field from the IR). test/issue447_nested_enum_place_byref_reject.al, which legacy x86 refuses,
# now runs on the default x86_64 path and answers 22, its value (#1807; the twins still trap there).
# The corpus manifest moves only by the twelve declared pairs of scripts/corpus.expected-delta, taken
# from a fresh walk of the merged tree: #1793's four live rows from 0.6.0, the three EXIT-CHANGED rows
# above, the x86_64 NOW-RUNS row, and the four REMOVED rows of test/reject_narrow_slot_rebind.al, which
# now states its `## expect: run 42` and is judged by fixture_expect.sh instead of the oracle (legacy
# x86 refuses it, located; ir_diff explains the row, Declarations §5, §6.1). The rest is PATCH: #1826
# passes required arguments the compiler's own calls omitted. Not MAJOR: no program the specification
# calls valid stops compiling or changes its answer.
# The specification pin (spec 1.10.0 (a target revision, not conformance; known deviations: https://github.com/alatyr-programming-language/compiler/blob/main/scripts/known-deviations.issues.tsv)) did not move.
#
# ---- 0.7.0 -> 0.7.1   promoted 2026-11-22   seed/alatyr := Stage2 ----
#
# WHY: #1820 changed instance-label suffixes in the compiler's emission (a generic instantiated at
# two same-named types from different modules is now two instances), so seed != Stage1 and the
# fixpoint reads DIFFER. Every gate on main since c3494689 is red at FIXPOINT.
#
# Promoted Stage2 of tree 4ecf44f0 (main at this promotion). Three PRs since 0.7.0:
# #1820 (instance declaring module, PR #1820), #1821 (deref whole array, PR #1821),
# #1822 (call binding check, PR #1831).
#
# CONVERGENCE (bump first; fixpoint.sh + manual Stage3 on native x86_64):
# Stage1 == Stage2 == Stage3 GAS byte-identical (normalized) at 2048603 lines.
# GAS SHA-256 (Stage2): d4ea68bcea67863f50e4bcd18046fae336b4c390202306528a002b21b6fed461.
# Stage2 == Stage3 BINARY SHA-256:
# 590c094c7fdef228a552450e34e6b98c2f60363c53cdaedb6fb5fb0bc6e2edd0 (8579296 B).
# All three answer `alatyr 0.7.1, spec 1.10.0 (a target revision, not conformance; known deviations:
# https://github.com/alatyr-programming-language/compiler/blob/main/scripts/known-deviations.issues.tsv)`.
# smoke = 42.
# Superseded seed (0.7.0) SHA-256:
# 37849383daa5dc485e937452b4355b1108b0459ed97536c384a8950f3c2a3689.
#
# Normalized seed-to-Stage1 delta: 788 hunks, 812 lines removed and 812 added, every hunk a
# one-for-one line change renaming a generic-instance symbol to include its type argument's declaring
# module (24 distinct symbols, .globl, definition and call sites). One recognizable pattern repeated.
# gas_normalize.sh does not cover these symbols.
#
# scripts/fixpoint.sh was re-run on the promoted tree:
# *** TOOL-1 FIXPOINT: seed == Stage1 == Stage2 (2048603 lines); self-built compiler builds standalone ***
# The full gate is `scripts/full.sh --force-sweeps` on the committed promotion; its run is named in the PR.
#
# VERSION 0.7.0 -> 0.7.1, PATCH by CHANGELOG.md "Versioning policy": defects fixed with no new
# surface. #1808/#1810 (instance declaring module: a wrong value and an assembler-refused valid
# program), #1809 (a whole fixed array out of a pointer), #1822 (call binding check). The
# assembler-refused program is not MINOR: the assembler's symbol-is-already-defined is a compiler
# defect, not a language refusal; the program was always specified as valid. No program the
# specification calls valid stops compiling or changes its answer.
# The specification pin (spec 1.10.0) did not move.

# ---------------------------------------------------------------------------------------------
# 0.7.1 -> 0.8.0   promoted 2026-11-23   seed/alatyr := Stage2
#
# WHY: the shared IR builds indexing (#1865), type-alias scalars (#1864), bytes(s) and global-array runtime index (#1861), and struct field read/write through a pointer (#1863).
#
# THE DELTA (normalized .L<N> / .Lra<N>_<k> / .Lxir<N>_<k> / .Lxir<N>_s<k>): 6369 hunks, 44473 added, 29928 removed. One sentence:
# The shared IR replaces the legacy push/pop register shuffling with frame-addressed locals and .Lxir-labelled branches across four builder lanes.
#
# CONVERGENCE (bump first; scripts/promote.sh on native x86_64):
# Stage1 == Stage2 == Stage3 GAS byte-identical (normalized) at 2066469 lines.
# GAS SHA-256 (Stage2): c3d43eb26c5255fbe6fe41d1458db388c95339a5108b3a658b01dab178c79f38.
# Stage2 == Stage3 BINARY SHA-256:
# cc1a483f8e05d2bd326bdd1c3699b43716b7553421bf61817e95703c2d93d73b (8710952 B).
# All three answer `alatyr 0.8.0, spec 1.10.0 (a target revision, not conformance; known deviations: https://github.com/alatyr-programming-language/compiler/blob/main/scripts/known-deviations.issues.tsv)`. smoke = 42.
# Superseded seed (0.7.1) SHA-256:
# 590c094c7fdef228a552450e34e6b98c2f60363c53cdaedb6fb5fb0bc6e2edd0.
#
# scripts/fixpoint.sh was re-run on the promoted tree: *** TOOL-1 FIXPOINT: seed == Stage1 == Stage2 (2066469 lines); self-built compiler builds standalone ***
# The full gate is `scripts/promote.sh gate` on the committed promotion; its run is named in the PR.
#
# VERSION 0.7.1 -> 0.8.0, MINOR: the shared IR backend gains four shape families (new surface).
# The specification pin (spec 1.10.0 (a target revision, not conformance; known deviations: https://github.com/alatyr-programming-language/compiler/blob/main/scripts/known-deviations.issues.tsv)) did not move.

# ---------------------------------------------------------------------------------------------
# 0.8.0 -> 0.8.1   promoted 2026-11-23   seed/alatyr := Stage2
#
# WHY: the sema literal path now resolves syscall and qualified-call argument types, and the call argument limit is raised from 8 to 16 (#1897).
#
# THE DELTA (normalized .L<N> / .Lra<N>_<k> / .Lxir<N>_<k> / .Lxir<N>_s<k>): 1579 hunks, 21202 added, 9363 removed. One sentence:
# Each hunk replaces a two-instruction tag match (cmpq+je) with a full XIR dispatch block (cmpq $N/sete/testq/jz under .Lxir labels) and its frame spills, as newly resolved sema literal call sites flow through the shared IR backend.
#
# CONVERGENCE (bump first; scripts/promote.sh on native x86_64):
# Stage1 == Stage2 == Stage3 GAS byte-identical (normalized) at 2078764 lines.
# GAS SHA-256 (Stage2): 02cf3731c8508ceb637f15aafea1329c4da902b5f16f03e381664044c5ecbc3f.
# Stage2 == Stage3 BINARY SHA-256:
# 65a85621439be3e5b4ef392e8dce379f1bea0077e979e863e8a24fcb864404d7 (8768296 B).
# All three answer `alatyr 0.8.1, spec 1.10.0 (a target revision, not conformance; known deviations: https://github.com/alatyr-programming-language/compiler/blob/main/scripts/known-deviations.issues.tsv)`. smoke = 42.
# Superseded seed (0.8.0) SHA-256:
# cc1a483f8e05d2bd326bdd1c3699b43716b7553421bf61817e95703c2d93d73b.
#
# scripts/fixpoint.sh was re-run on the promoted tree: *** TOOL-1 FIXPOINT: seed == Stage1 == Stage2 (2078764 lines); self-built compiler builds standalone ***
# The full gate is `scripts/promote.sh gate` on the committed promotion; its run is named in the PR.
#
# VERSION 0.8.0 -> 0.8.1, PATCH: internal IR coverage improvement and call-argument limit raise; no new surface for the user.
# The specification pin (spec 1.10.0 (a target revision, not conformance; known deviations: https://github.com/alatyr-programming-language/compiler/blob/main/scripts/known-deviations.issues.tsv)) did not move.

# ---------------------------------------------------------------------------------------------
# 0.8.1 -> 0.8.2   promoted 2026-11-24   seed/alatyr := Stage2
#
# WHY: the sema qualified-struct-literal resolution fix and four new IR builder paths: str.ptr field read, str-local reassignment, ptr-to-ptr bitcast, and global-assign type fallback (#1734).
#
# THE DELTA (normalized .L<N> / .Lra<N>_<k> / .Lxir<N>_<k> / .Lxir<N>_s<k>): 0 hunks, 0 added, 0 removed. One sentence:
# Zero delta: the four new IR builder paths produce identical normalized GAS because every newly Built function's IR output matches its legacy assembly.
#
# CONVERGENCE (bump first; scripts/promote.sh on native x86_64):
# Stage1 == Stage2 == Stage3 GAS byte-identical (normalized) at 2078764 lines.
# GAS SHA-256 (Stage2): be9d4c1ec3b4d4533cae7e4afcca738e76f555329455c81ddcc0288124fa88a9.
# Stage2 == Stage3 BINARY SHA-256:
# b472348810aecbad820135ff7a14ae9b2b85dc426f4da831b80bb539304cc06f (8768296 B).
# All three answer `alatyr 0.8.2, spec 1.10.0 (a target revision, not conformance; known deviations: https://github.com/alatyr-programming-language/compiler/blob/main/scripts/known-deviations.issues.tsv)`. smoke = 42.
# Superseded seed (0.8.1) SHA-256:
# 65a85621439be3e5b4ef392e8dce379f1bea0077e979e863e8a24fcb864404d7.
#
# scripts/fixpoint.sh was re-run on the promoted tree: *** TOOL-1 FIXPOINT: seed == Stage1 == Stage2 (2078764 lines); self-built compiler builds standalone ***
# The full gate is `scripts/promote.sh gate` on the committed promotion; its run is named in the PR.
#
# VERSION 0.8.1 -> 0.8.2, PATCH: sema qualified-struct-literal fix and internal IR coverage; no new surface for the user.
# The specification pin (spec 1.10.0 (a target revision, not conformance; known deviations: https://github.com/alatyr-programming-language/compiler/blob/main/scripts/known-deviations.issues.tsv)) did not move.

# ---------------------------------------------------------------------------------------------
# 0.8.2 -> 0.8.3   promoted 2026-11-26   seed/alatyr := Stage2
#
# WHY: IR coverage batch (#1908/#1923) and alias-shadow fix (#1915/#1919). The IR builder now refuses
# panic(msg) instead of emitting ud2 (the x86_64 isel loses the diagnostic), so functions containing
# panic fall back to legacy emission. New builder support: str_at, ptr subtraction, field-ptr
# arithmetic, deref-of-field foreign check, str.ptr, str reassignment, ptr-to-ptr bitcast.
#
# THE DELTA (normalized .L<N> / .Lra<N>_<k> / .Lxir<N>_<k> / .Lxir<N>_s<k>): 9664 hunks, 97911 added, 55934 removed. One sentence:
# The newly IR-built functions emit stack-frame addressing (movq to/from rbp offsets, .Lxir labels)
# instead of push/pop sequences (.L labels); functions containing panic(msg) fall back to legacy.
#
# CONVERGENCE (bump first; scripts/promote.sh on native x86_64):
# Stage1 == Stage2 == Stage3 GAS byte-identical (normalized) at 2125029 lines.
# GAS SHA-256 (Stage2): 4cf716c93caa40a54ae798c4b81b7b5aa7219f83aea9641c6d2fdeec6524c5eb.
# Stage2 == Stage3 BINARY SHA-256:
# b0359465aaad162e536f00b91b28618cf84c09e7c7cd50e73e6f71f33b3ef7ac (9101584 B).
# All three answer `alatyr 0.8.3, spec 1.12.0 (a target revision, not conformance; known deviations: https://github.com/alatyr-programming-language/compiler/blob/main/scripts/known-deviations.issues.tsv)`. smoke = 42.
# Superseded seed (0.8.2) SHA-256:
# b472348810aecbad820135ff7a14ae9b2b85dc426f4da831b80bb539304cc06f.
#
# scripts/fixpoint.sh was re-run on the promoted tree: *** TOOL-1 FIXPOINT: seed == Stage1 == Stage2 (2125029 lines); self-built compiler builds standalone ***
# The full gate is `scripts/promote.sh gate` on the committed promotion; its run is named in the PR.
#
# VERSION 0.8.2 -> 0.8.3, PATCH: IR coverage batch and alias-shadow fix; no new surface for the user.
# The specification pin (spec 1.12.0 (a target revision, not conformance; known deviations: https://github.com/alatyr-programming-language/compiler/blob/main/scripts/known-deviations.issues.tsv)) did not move.

# ---------------------------------------------------------------------------------------------
# 0.8.4 -> 0.8.5   promoted 2026-11-28   seed/alatyr := Stage2
#
# WHY: non-literal panics refused to legacy emitter (fixing SIGILL crash), literal panics as inline write+exit syscalls (#1949).
#
# THE DELTA (normalized .L<N> / .Lra<N>_<k> / .Lxir<N>_<k> / .Lxir<N>_s<k>): 1986 hunks, 13873 added, 9191 removed. One sentence:
# IR labels (.Lxir), frame-relative spills, and .byte sequences for syscall strings replace legacy conventions and push/pop pairs.
# rbp-indexed load/store and explicit null checks.
#
# CONVERGENCE (bump first; scripts/promote.sh on native x86_64):
# Stage1 == Stage2 == Stage3 GAS byte-identical (normalized) at 2148264 lines.
# GAS SHA-256 (Stage2): cfe59c35e510bb51ba94f165c713bd456492ab73817883735559d9d07f15cec1.
# Stage2 == Stage3 BINARY SHA-256:
# d472702c1a5f0915005cd07b367c4c3606fd4509bc657e612ec859bba7d42098 (9241944 B).
# All three answer `alatyr 0.8.5, spec 1.12.0 (a target revision, not conformance; known deviations: https://github.com/alatyr-programming-language/compiler/blob/main/scripts/known-deviations.issues.tsv)`. smoke = 42.
# Superseded seed (0.8.4) SHA-256:
# 6edb6b6d779aff38e177ec8714c0b20f3b4b3b904f19fe3dc51ed27d6348bc90.
#
# scripts/fixpoint.sh was re-run on the promoted tree: *** TOOL-1 FIXPOINT: seed == Stage1 == Stage2 (2148264 lines); self-built compiler builds standalone ***
# The full gate is `scripts/promote.sh gate` on the committed promotion; its run is named in the PR.
#
# VERSION 0.8.4 -> 0.8.5, PATCH: no behaviour change to user programs; the seed carries the IR panic handling.
# The specification pin (spec 1.12.0 (a target revision, not conformance; known deviations: https://github.com/alatyr-programming-language/compiler/blob/main/scripts/known-deviations.issues.tsv)) did not move.

# ---------------------------------------------------------------------------------------------
# 0.8.5 -> 0.8.6   promoted 2026-11-29   seed/alatyr := Stage2
#
# WHY: sign-only disagree tolerance in ib_coerce and VcLit context propagation (#1946) let the IR builder handle 149 more src functions, crossing the 70% threshold.
#
# THE DELTA (normalized .L<N> / .Lra<N>_<k> / .Lxir<N>_<k> / .Lxir<N>_s<k>): 5990 hunks, 52959 added, 33584 removed. One sentence:
# Legacy-to-IR backend switch: .LN labels and push/pop sequences replaced by .LxirN_K labels,
# rbp-indexed load/store and explicit null checks.
#
# CONVERGENCE (bump first; scripts/promote.sh on native x86_64):
# Stage1 == Stage2 == Stage3 GAS byte-identical (normalized) at 2168017 lines.
# GAS SHA-256 (Stage2): ce1ac109ddc92ff16c5a95b9db9ab979b92c36ba39eba2996cc931486f826486.
# Stage2 == Stage3 BINARY SHA-256:
# 3c9c5dacc6d0ff36dd7c86d21287d9bc6905a44b2e892806f9d9593dae7b91fc (9397592 B).
# All three answer `alatyr 0.8.6, spec 1.12.0 (a target revision, not conformance; known deviations: https://github.com/alatyr-programming-language/compiler/blob/main/scripts/known-deviations.issues.tsv)`. smoke = 42.
# Superseded seed (0.8.5) SHA-256:
# d472702c1a5f0915005cd07b367c4c3606fd4509bc657e612ec859bba7d42098.
#
# scripts/fixpoint.sh was re-run on the promoted tree: *** TOOL-1 FIXPOINT: seed == Stage1 == Stage2 (2168017 lines); self-built compiler builds standalone ***
# The full gate is `scripts/promote.sh gate` on the committed promotion; its run is named in the PR.
#
# VERSION 0.8.5 -> 0.8.6, PATCH: internal IR coverage improvement, no user-visible behavior change.
# The specification pin (spec 1.12.0 (a target revision, not conformance; known deviations: https://github.com/alatyr-programming-language/compiler/blob/main/scripts/known-deviations.issues.tsv)) did not move.

# ---------------------------------------------------------------------------------------------
# 0.8.8 -> 0.8.9   promoted 2026-12-02   seed/alatyr := Stage2
#
# WHY: the byte-layout struct return fix (#1956) widens IR coverage from 73.1% to 75.8% (+149 functions).
#
# THE DELTA (normalized .L<N> / .Lra<N>_<k> / .Lxir<N>_<k> / .Lxir<N>_s<k>): 5348 hunks, 50066 added, 28991 removed. One sentence:
# 149 more src/ functions go through the shared IR builder after removing the byte-layout early refusal
# from struct-return crossing (#1956), adding their IR-lowered bodies (.Lxir blocks with register
# moves, field loads, null checks) and removing the legacy stack-based fallbacks.
# signal to STOP.
#
# CONVERGENCE (bump first; scripts/promote.sh on native x86_64):
# Stage1 == Stage2 == Stage3 GAS byte-identical (normalized) at 2195780 lines.
# GAS SHA-256 (Stage2): 3e06214caa0ce8b593cddbeced65acd50de35650b99951de28ea39311088d34e.
# Stage2 == Stage3 BINARY SHA-256:
# 8277e9c3bf13f301c8aba2e0219a4e2f32f5b09afdcc008ed11c424a6fa20981 (9598248 B).
# All three answer `alatyr 0.8.9, spec 1.12.0 (a target revision, not conformance; known deviations: https://github.com/alatyr-programming-language/compiler/blob/main/scripts/known-deviations.issues.tsv)`. smoke = 42.
# Superseded seed (0.8.8) SHA-256:
# 955d9dc4c6102a237896a3863c11e74338203aba98568119bf3224fb94a5028e.
#
# scripts/fixpoint.sh was re-run on the promoted tree: *** TOOL-1 FIXPOINT: seed == Stage1 == Stage2 (2195780 lines); self-built compiler builds standalone ***
# The full gate is `scripts/promote.sh gate` on the committed promotion; its run is named in the PR.
#
# VERSION 0.8.8 -> 0.8.9, PATCH: internal IR coverage improvement, no user-visible behavior change.
# The specification pin (spec 1.12.0 (a target revision, not conformance; known deviations: https://github.com/alatyr-programming-language/compiler/blob/main/scripts/known-deviations.issues.tsv)) did not move.

# ---------------------------------------------------------------------------------------------
# 0.8.9 -> 0.8.10   promoted 2026-12-03   seed/alatyr := Stage2
#
# WHY: Three batched IR coverage PRs: scalar out/in out parameters as memory references (#1962/#1965),
# mut Option(ptr(T)) module globals read whole (#1960/#1966), and struct results with a niche-folded
# Option(ptr) field (#1963/#1978).
#
# THE DELTA (normalized .L<N> / .Lra<N>_<k> / .Lxir<N>_<k> / .Lxir<N>_s<k>): 3270 hunks, 40257 added, 20819 removed. One sentence:
# IR labels (.LxirN) replace legacy labels (.LN), stack load/store/lea patterns from function bodies the IR builder now emits through its three new paths.
#
# CONVERGENCE (bump first; scripts/promote.sh on native x86_64):
# Stage1 == Stage2 == Stage3 GAS byte-identical (normalized) at 2216765 lines.
# GAS SHA-256 (Stage2): 3b2faf3873428cfef62240e8b26d367528e9e17b69b2d65b63fc48c8561bf24e.
# Stage2 == Stage3 BINARY SHA-256:
# 236747f42485cd752a6f83d10be19cd0e7469186273f75fe55be5369789d2e07 (9730520 B).
# All three answer `alatyr 0.8.10, spec 1.12.0 (a target revision, not conformance; known deviations: https://github.com/alatyr-programming-language/compiler/blob/main/scripts/known-deviations.issues.tsv)`. smoke = 42.
# Superseded seed (0.8.9) SHA-256:
# 8277e9c3bf13f301c8aba2e0219a4e2f32f5b09afdcc008ed11c424a6fa20981.
#
# scripts/fixpoint.sh was re-run on the promoted tree: *** TOOL-1 FIXPOINT: seed == Stage1 == Stage2 (2216765 lines); self-built compiler builds standalone ***
# The full gate is `scripts/promote.sh gate` on the committed promotion; its run is named in the PR.
#
# VERSION 0.8.9 -> 0.8.10, Patch: three feature PRs with additive IR paths, no breaking change.
# The specification pin (spec 1.12.0 (a target revision, not conformance; known deviations: https://github.com/alatyr-programming-language/compiler/blob/main/scripts/known-deviations.issues.tsv)) did not move.

# ---------------------------------------------------------------------------------------------
# 0.8.10 -> 0.8.11   promoted 2026-12-05   seed/alatyr := Stage2
#
# WHY: #1996 (PR #2011): the shared IR passes a scalar place to an `out` / `in out` parameter by its
# address (Functions §2.1, §2.3, §4.1), so callers it refused with ECallArgMode are now built and
# selected from it; the 0.8.10 seed could not reproduce that emission (gate run 47409968958 on f4b5c71:
# fixpoint-only red, full_fp DIFFER seed=2218533 gas1=2223477).
#
# THE DELTA (normalized .L<N> / .Lra<N>_<k> / .Lxir<N>_<k> / .Lxir<N>_s<k>): 1387 hunks, 14144 added, 9200 removed. One sentence:
# 26 src functions that pass a scalar place (a local, or an `in out` parameter passed on) to an
# `out` / `in out` parameter are now selected from the shared IR on x86_64 instead of the legacy emitter
# (3274 -> 3300 `# ir: selected from the shared IR` markers; IR frame stores/loads and .Lxir labels
# replace legacy push/pop and .L labels); no function was added or removed, and every other function
# body is byte-identical.
#
# CONVERGENCE (bump first; scripts/promote.sh on native x86_64):
# Stage1 == Stage2 == Stage3 GAS byte-identical (normalized) at 2223477 lines.
# GAS SHA-256 (Stage2): 44560b2e9f03ee3ac1a0c22f42cab1e5028b93647fdae143ff42494fc5d1e78c.
# Stage2 == Stage3 BINARY SHA-256:
# 0e5ac08b9e05419545799040471a5d98c9c91742f13c8d51f847378e09e8ab68 (9783224 B).
# All three answer `alatyr 0.8.11, spec 1.14.0 (a target revision, not conformance; known deviations: https://github.com/alatyr-programming-language/compiler/blob/main/scripts/known-deviations.issues.tsv)`. smoke = 42.
# Superseded seed (0.8.10) SHA-256:
# 236747f42485cd752a6f83d10be19cd0e7469186273f75fe55be5369789d2e07.
#
# scripts/fixpoint.sh was re-run on the promoted tree: *** TOOL-1 FIXPOINT: seed == Stage1 == Stage2 (2223477 lines); self-built compiler builds standalone ***
# The full gate is `scripts/promote.sh gate` on the committed promotion; its run is named in the PR.
#
# VERSION 0.8.10 -> 0.8.11, PATCH: an additive IR path that also fixes #1696's x86_64 crash; no new surface for the user.
# The specification pin moved 1.12.0 -> 1.14.0 in its own commit d205e80b (PR #1989) before this promotion: the 0.8.10 seed answers spec 1.12.0, the 0.8.11 seed spec 1.14.0. It did not move here.

# ---------------------------------------------------------------------------------------------
# 0.8.11 -> 0.8.12   promoted 2026-12-05   seed/alatyr := Stage2
#
# WHY: #1781 (PR #2014): a function holding an identity-class `bitcast` (a word-scalar or
# `ptr(<scalar>)` target) is now built by the shared IR at emission, as `alatyr ir` already built it:
# `ir::select_input` puts the nodes each emit entry erased back for the build. The 0.8.11 seed could
# not reproduce that emission (gate run 47539486116 on b02e1349: red at fixpoint, full_fp DIFFER
# seed=2231879 gas1=gas2=2270925, and at the corpus pair the integrator's oracle commit records).
#
# THE DELTA (normalized .L<N> / .Lra<N>_<k> / .Lxir<N>_<k> / .Lxir<N>_s<k>): 10565 hunks, 106187 added, 67141 removed. One sentence:
# 270 functions holding an identity-class `bitcast` are now selected from the shared IR on x86_64
# instead of the legacy emitter (3316 -> 3586 `# ir: selected from the shared IR` markers; IR frame
# stores/loads and .Lxir labels replace legacy push/pop and .L labels), and the two already-IR
# `rt::push_int` and `iface::iface_push_int` lose one frame temporary, the copy the erased
# `unchecked bitcast(usize, 0 - n)` had left; no function was added or removed, and the other 5916
# function bodies are byte-identical (6188 functions compared one by one after normalization).
#
# CONVERGENCE (bump first; scripts/promote.sh on native x86_64):
# Stage1 == Stage2 == Stage3 GAS byte-identical (normalized) at 2270925 lines.
# GAS SHA-256 (Stage2): eb45879f6ae327e408c5206e4490b376a2573bed254d45ae4e23e92764e5b886.
# Stage2 == Stage3 BINARY SHA-256:
# 98512bd7bb71248cd525dad28197bf6652bc544d660b070cb27d5d6c626ca868 (10132960 B).
# All three answer `alatyr 0.8.12, spec 1.14.0 (a target revision, not conformance; known deviations: https://github.com/alatyr-programming-language/compiler/blob/main/scripts/known-deviations.issues.tsv)`. smoke = 42.
# Superseded seed (0.8.11) SHA-256:
# 0e5ac08b9e05419545799040471a5d98c9c91742f13c8d51f847378e09e8ab68.
#
# scripts/fixpoint.sh was re-run on the promoted tree: *** TOOL-1 FIXPOINT: seed == Stage1 == Stage2 (2270925 lines); self-built compiler builds standalone ***
# The full gate is `scripts/promote.sh gate` on the committed promotion; its run is named in the PR.
#
# VERSION 0.8.11 -> 0.8.12, PATCH: an additive IR path (more functions built and selected); no new surface for the user.
# The specification pin (spec 1.14.0 (a target revision, not conformance; known deviations: https://github.com/alatyr-programming-language/compiler/blob/main/scripts/known-deviations.issues.tsv)) did not move.

# ---------------------------------------------------------------------------------------------
# 0.8.12 -> 0.8.13   promoted 2026-12-06   seed/alatyr := Stage2
#
# WHY: #1813 (PR #2029) and #1998 (PR #2016), merged and gated as one object. #2029: the shared IR
# builds a struct result of any width, and x86_64 selects a function that returns or calls a struct of
# eight words or more through legacy's hidden result pointer (`fn_returns_sret`); `lower_layout` binds
# the `enum_layout` result before reading its size (seed form `call_sret_field_return`, #2030), so an
# enum counts its layout size and a struct with an enum field is word-granular. #2016: a `deref(p)`
# read whole of a BYTE-tier struct pointee is built, and a value `if` with a divergent branch closes
# its region. The 0.8.12 seed could not reproduce either emission (gate run 47577696592 on 60ddf82c and
# gate run 47578386845 on 02740393: each red only at fixpoint, full_fp DIFFER seed=2271886
# gas1=gas2=2274777 and seed=2271172 gas1=gas2=2280461). The promoted seed builds the planted
# `call_sret_field_return` program right (seed=42), so its row is retired in this promotion's tail.
#
# THE DELTA (normalized .L<N> / .Lra<N>_<k> / .Lxir<N>_<k> / .Lxir<N>_s<k>): 3807 hunks, 33689 added, 21509 removed. One sentence:
# 102 functions are now selected from the shared IR on x86_64 instead of the legacy emitter (3592 ->
# 3694 `# ir: selected from the shared IR` markers; IR frame stores/loads and .Lxir labels replace
# legacy push/pop and .L labels): 41 from #2029, the functions that return or call a struct of eight
# words or more and the `sema` functions over `Ty` now that an enum has a nonzero size (21 in `ir`,
# among them `ir::inst0`, `ir::st_mk` and the `e_*`/`ib_*` emitters; `lower::cx_subst`; 5 in
# `lower_layout`, among them `enum_layout`; 14 in `sema`), and 61 from #2016, all in `lower*`, the
# readers of a BYTE-tier struct (chiefly `SlotEntry`) whole through `deref(…)`. The set is exactly the
# union of the two PRs measured alone (41 re-measured here on 27c0002c + #2029 alone, 61 the lane measured for #2016 alone); no legacy-emitted or IR-selected
# function changed, none was added or removed, and the other 6092 of 6194 function bodies are
# byte-identical (compared one by one after normalization). Stage1 binary SHA-256 (built by the 0.8.12
# seed): 56fff1a339407c399e24c5b376b6eff5a73422b479189ad9dea87c7e3b9c165c.
#
# CONVERGENCE (bump first; scripts/promote.sh on native x86_64):
# Stage1 == Stage2 == Stage3 GAS byte-identical (normalized) at 2284313 lines.
# GAS SHA-256 (Stage2): f5590131590ae103a4591c4eb7c2824e0bcb8e83eddf8fc36801695b318a3074.
# Stage2 == Stage3 BINARY SHA-256:
# a39cce185ae93b203bd0b4292d12c98d1354ce28ce60bd41a79dc99dfa872cc5 (10227808 B).
# All three answer `alatyr 0.8.13, spec 1.14.0 (a target revision, not conformance; known deviations: https://github.com/alatyr-programming-language/compiler/blob/main/scripts/known-deviations.issues.tsv)`. smoke = 42.
# Superseded seed (0.8.12) SHA-256:
# 98512bd7bb71248cd525dad28197bf6652bc544d660b070cb27d5d6c626ca868.
#
# scripts/fixpoint.sh was re-run on the promoted tree: *** TOOL-1 FIXPOINT: seed == Stage1 == Stage2 (2284313 lines); self-built compiler builds standalone ***
# The full gate is `scripts/promote.sh gate` on the committed promotion; its run is named in the PR.
#
# VERSION 0.8.12 -> 0.8.13, PATCH: additive IR paths (more functions built and selected) and an enum counting its layout size in `when size(T)` and tuple layout (a wrong value fixed, Types §6.1/§6.2); no new surface for the user.
# The specification pin (spec 1.14.0 (a target revision, not conformance; known deviations: https://github.com/alatyr-programming-language/compiler/blob/main/scripts/known-deviations.issues.tsv)) did not move.

# ---------------------------------------------------------------------------------------------
# 0.8.13 -> 0.8.14   promoted 2026-12-10   seed/alatyr := Stage2
#
# WHY: #2000 (PR #2022): the shared IR builds a function with an immutable BYTE-tier struct parameter
# (Types §6.1) by copying the caller's §6.1 image into a local, and x86_64 selects such a function from
# it; the 0.8.13 seed could not reproduce that emission (gate run 48482881233 on fa9172a0: fixpoint-only
# red, full_fp DIFFER seed=2295664 gas1=2298114).
#
# THE DELTA (normalized .L<N> / .Lra<N>_<k> / .Lxir<N>_<k> / .Lxir<N>_s<k>): 514 hunks, 5372 added, 2922 removed. One sentence:
# 13 `src/` functions with an immutable BYTE-tier struct parameter are selected from the shared IR on
# x86_64 instead of the legacy emitter (each gains its `# ir: selected from the shared IR` marker: 13
# added, 0 removed); no other function's code changes.
#
# CONVERGENCE (bump first; scripts/promote.sh on native x86_64):
# Stage1 == Stage2 == Stage3 GAS byte-identical (normalized) at 2298825 lines.
# GAS SHA-256 (Stage2): 85c7179b99983f50aa7960d8c13310b244728f9d3f73069ea4f67e3e06043f34.
# Stage2 == Stage3 BINARY SHA-256:
# 96e5abcfe51c6cf6c63b5a185e17f4220872b2ee696dbfad119a0d6d07caa6b4 (10295600 B).
# All three answer `alatyr 0.8.14, spec 1.15.0 (a target revision, not conformance; known deviations: https://github.com/alatyr-programming-language/compiler/blob/main/scripts/known-deviations.issues.tsv)`. smoke = 42.
# Superseded seed (0.8.13) SHA-256:
# a39cce185ae93b203bd0b4292d12c98d1354ce28ce60bd41a79dc99dfa872cc5.
#
# scripts/fixpoint.sh was re-run on the promoted tree: *** TOOL-1 FIXPOINT: seed == Stage1 == Stage2 (2298825 lines); self-built compiler builds standalone ***
# The full gate is `scripts/promote.sh gate` on the committed promotion; its run is named in the PR.
#
# VERSION 0.8.13 -> 0.8.14, PATCH: an additive IR path for one more parameter shape; no new surface for the user.
# The specification pin (spec 1.15.0 (a target revision, not conformance; known deviations: https://github.com/alatyr-programming-language/compiler/blob/main/scripts/known-deviations.issues.tsv)) did not move.

# ---------------------------------------------------------------------------------------------
# 0.8.14 -> 0.8.15   promoted 2026-12-11   seed/alatyr := Stage2
#
# WHY: the emission of #2089 (#2056), which the merge queue gated as a6f1a4e46998 and found RESEED OWED (#2046).
#
# THE DELTA (normalized .L<N> / .Lra<N>_<k> / .Lxir<N>_<k> / .Lxir<N>_s<k>): 786 hunks, 6407 added, 5295 removed. One sentence:
# The integrator's, on acceptance: the `promotion-delta:` line on #2089 (#2074). A delta that resists one sentence is the
# signal to STOP.
#
# CONVERGENCE (bump first; scripts/promote.sh on native x86_64):
# Stage1 == Stage2 == Stage3 GAS byte-identical (normalized) at 2308279 lines.
# GAS SHA-256 (Stage2): 2b489935127b1c13e91b86fd0b36693903f95f56d9c24d2547ee9b2ddd555c73.
# Stage2 == Stage3 BINARY SHA-256:
# 1da6bbb7c777c2d6385f3941716b76d9aa9e974d716d94d5f6128782a0e0831a (10346912 B).
# All three answer `alatyr 0.8.15, spec 1.15.0 (a target revision, not conformance; known deviations: https://github.com/alatyr-programming-language/compiler/blob/main/scripts/known-deviations.issues.tsv)`. smoke = 42.
# Superseded seed (0.8.14) SHA-256:
# 96e5abcfe51c6cf6c63b5a185e17f4220872b2ee696dbfad119a0d6d07caa6b4.
#
# scripts/fixpoint.sh was re-run on the promoted tree: *** TOOL-1 FIXPOINT: seed == Stage1 == Stage2 (2308279 lines); self-built compiler builds standalone ***
# The full gate is `scripts/promote.sh gate` on the committed promotion; its run is named in the PR.
#
# VERSION 0.8.14 -> 0.8.15, PATCH: the merge queue's promotion of a gated change, with no surface of its own (#2074).
# The specification pin (spec 1.15.0 (a target revision, not conformance; known deviations: https://github.com/alatyr-programming-language/compiler/blob/main/scripts/known-deviations.issues.tsv)) did not move.

# ---------------------------------------------------------------------------------------------
# 0.8.15 -> 0.8.16   promoted 2026-12-12   seed/alatyr := Stage2
#
# WHY: the emission of #2097 (#2055), which the merge queue gated as e52b5fc55481 and found RESEED OWED (#2046).
#
# THE DELTA (normalized .L<N> / .Lra<N>_<k> / .Lxir<N>_<k> / .Lxir<N>_s<k>): 1783 hunks, 20901 added, 11603 removed. One sentence:
# The integrator's, on acceptance: the `promotion-delta:` line on #2097 (#2074). A delta that resists one sentence is the
# signal to STOP.
#
# CONVERGENCE (bump first; scripts/promote.sh on native x86_64):
# Stage1 == Stage2 == Stage3 GAS byte-identical (normalized) at 2317445 lines.
# GAS SHA-256 (Stage2): efcb2987ab9e8ff28171bea049b5015597433d3100b22e6aaef082bdb513b3e3.
# Stage2 == Stage3 BINARY SHA-256:
# 6b0715050148907cb193b9aed3526b4b54f0c9397c1d1403472b7d5e60331407 (10412392 B).
# All three answer `alatyr 0.8.16, spec 1.15.0 (a target revision, not conformance; known deviations: https://github.com/alatyr-programming-language/compiler/blob/main/scripts/known-deviations.issues.tsv)`. smoke = 42.
# Superseded seed (0.8.15) SHA-256:
# 1da6bbb7c777c2d6385f3941716b76d9aa9e974d716d94d5f6128782a0e0831a.
#
# scripts/fixpoint.sh was re-run on the promoted tree: *** TOOL-1 FIXPOINT: seed == Stage1 == Stage2 (2317445 lines); self-built compiler builds standalone ***
# The full gate is `scripts/promote.sh gate` on the committed promotion; its run is named in the PR.
#
# VERSION 0.8.15 -> 0.8.16, PATCH: the merge queue's promotion of a gated change, with no surface of its own (#2074).
# The specification pin (spec 1.15.0 (a target revision, not conformance; known deviations: https://github.com/alatyr-programming-language/compiler/blob/main/scripts/known-deviations.issues.tsv)) did not move.

# ---------------------------------------------------------------------------------------------
# 0.8.16 -> 0.8.17   promoted 2026-12-15   seed/alatyr := Stage2
#
# WHY: the emission of #2129 (#2125), which the merge queue gated as 2b4dc47cbc02 and found RESEED OWED (#2046).
#
# THE DELTA (normalized .L<N> / .Lra<N>_<k> / .Lxir<N>_<k> / .Lxir<N>_s<k>): 5750 hunks, 52077 added, 36789 removed. One sentence:
# The integrator's, on acceptance: the `promotion-delta:` line on #2129 (#2074). A delta that resists one sentence is the
# signal to STOP.
#
# CONVERGENCE (bump first; scripts/promote.sh on native x86_64):
# Stage1 == Stage2 == Stage3 GAS byte-identical (normalized) at 2333844 lines.
# GAS SHA-256 (Stage2): 57b318c5c15474d9e9ea10c01d227b7e13e7ea7325b6b9bd480475ac7c8a5641.
# Stage2 == Stage3 BINARY SHA-256:
# 20e0c00cf537424c8a9f8db701928bf2e12ccc2c38d5da3e41081c07d9627795 (10555912 B).
# All three answer `alatyr 0.8.17, spec 1.15.0 (a target revision, not conformance; known deviations: https://github.com/alatyr-programming-language/compiler/blob/main/scripts/known-deviations.issues.tsv)`. smoke = 42.
# Superseded seed (0.8.16) SHA-256:
# 6b0715050148907cb193b9aed3526b4b54f0c9397c1d1403472b7d5e60331407.
#
# scripts/fixpoint.sh was re-run on the promoted tree: *** TOOL-1 FIXPOINT: seed == Stage1 == Stage2 (2333844 lines); self-built compiler builds standalone ***
# The full gate is `scripts/promote.sh gate` on the committed promotion; its run is named in the PR.
#
# VERSION 0.8.16 -> 0.8.17, PATCH: the merge queue's promotion of a gated change, with no surface of its own (#2074).
# The specification pin (spec 1.15.0 (a target revision, not conformance; known deviations: https://github.com/alatyr-programming-language/compiler/blob/main/scripts/known-deviations.issues.tsv)) did not move.

# ---------------------------------------------------------------------------------------------
# 0.8.17 -> 0.8.18   promoted 2026-12-16   seed/alatyr := Stage2
#
# WHY: the emission of #2123 (#2055), which the merge queue gated as f48930f535ed and found RESEED OWED (#2046).
#
# THE DELTA (normalized .L<N> / .Lra<N>_<k> / .Lxir<N>_<k> / .Lxir<N>_s<k>): 21 hunks, 68 added, 57 removed. One sentence:
# The integrator's, on acceptance: the `promotion-delta:` line on #2123 (#2074). A delta that resists one sentence is the
# signal to STOP.
#
# CONVERGENCE (bump first; scripts/promote.sh on native x86_64):
# Stage1 == Stage2 == Stage3 GAS byte-identical (normalized) at 2340380 lines.
# GAS SHA-256 (Stage2): 9b4b61f421cfef08de3fdb2bd324f34dd915dda0e83dbe3a96ecb2169ee00d0b.
# Stage2 == Stage3 BINARY SHA-256:
# 2088ddba2069ce05015b38ee761b86a18e92cb00b36ea0d7df2712eed4af1469 (10597128 B).
# All three answer `alatyr 0.8.18, spec 1.15.0 (a target revision, not conformance; known deviations: https://github.com/alatyr-programming-language/compiler/blob/main/scripts/known-deviations.issues.tsv)`. smoke = 42.
# Superseded seed (0.8.17) SHA-256:
# 20e0c00cf537424c8a9f8db701928bf2e12ccc2c38d5da3e41081c07d9627795.
#
# scripts/fixpoint.sh was re-run on the promoted tree: *** TOOL-1 FIXPOINT: seed == Stage1 == Stage2 (2340380 lines); self-built compiler builds standalone ***
# The full gate is `scripts/promote.sh gate` on the committed promotion; its run is named in the PR.
#
# VERSION 0.8.17 -> 0.8.18, PATCH: the merge queue's promotion of a gated change, with no surface of its own (#2074).
# The specification pin (spec 1.15.0 (a target revision, not conformance; known deviations: https://github.com/alatyr-programming-language/compiler/blob/main/scripts/known-deviations.issues.tsv)) did not move.

# ---------------------------------------------------------------------------------------------
# 0.8.18 -> 0.8.19   promoted 2026-12-19   seed/alatyr := Stage2
#
# WHY: the emission of #2153 (#2125), which the merge queue gated as 5d08f7f29806 and found RESEED OWED (#2046).
#
# THE DELTA (normalized .L<N> / .Lra<N>_<k> / .Lxir<N>_<k> / .Lxir<N>_s<k>): 24924 hunks, 275031 added, 184736 removed. One sentence:
# The integrator's, on acceptance: the `promotion-delta:` line on #2153 (#2074). A delta that resists one sentence is the
# signal to STOP.
#
# CONVERGENCE (bump first; scripts/promote.sh on native x86_64):
# Stage1 == Stage2 == Stage3 GAS byte-identical (normalized) at 2439874 lines.
# GAS SHA-256 (Stage2): ea4cc29d2b2d5fd159d1bb39bc92c0607cc5304df0f56f5f8e2b11ad98d0918b.
# Stage2 == Stage3 BINARY SHA-256:
# 50bd81e1c06d88c760045590f001b1ac886afe9375987e9da839c5e952cb90c1 (11385008 B).
# All three answer `alatyr 0.8.19, spec 1.15.0 (a target revision, not conformance; known deviations: https://github.com/alatyr-programming-language/compiler/blob/main/scripts/known-deviations.issues.tsv)`. smoke = 42.
# Superseded seed (0.8.18) SHA-256:
# 2088ddba2069ce05015b38ee761b86a18e92cb00b36ea0d7df2712eed4af1469.
#
# scripts/fixpoint.sh was re-run on the promoted tree: *** TOOL-1 FIXPOINT: seed == Stage1 == Stage2 (2439874 lines); self-built compiler builds standalone ***
# The full gate is `scripts/promote.sh gate` on the committed promotion; its run is named in the PR.
#
# VERSION 0.8.18 -> 0.8.19, PATCH: the merge queue's promotion of a gated change, with no surface of its own (#2074).
# The specification pin (spec 1.15.0 (a target revision, not conformance; known deviations: https://github.com/alatyr-programming-language/compiler/blob/main/scripts/known-deviations.issues.tsv)) did not move.

# ---------------------------------------------------------------------------------------------
# 0.8.19 -> 0.8.20   promoted 2026-12-19   seed/alatyr := Stage2
#
# WHY: the emission of #2162 (#2125), which the merge queue gated as 3005d59f82b7 and found RESEED OWED (#2046).
#
# THE DELTA (normalized .L<N> / .Lra<N>_<k> / .Lxir<N>_<k> / .Lxir<N>_s<k>): 114 hunks, 863 added, 628 removed. One sentence:
# The integrator's, on acceptance: the `promotion-delta:` line on #2162 (#2074). A delta that resists one sentence is the
# signal to STOP.
#
# CONVERGENCE (bump first; scripts/promote.sh on native x86_64):
# Stage1 == Stage2 == Stage3 GAS byte-identical (normalized) at 2436813 lines.
# GAS SHA-256 (Stage2): c57fe8907b322f3bb5b73095de8cfb78d936be18de4baf6c4d2471a2f82f7de8.
# Stage2 == Stage3 BINARY SHA-256:
# ac2845280d58fd4927e59b9ad72b48dbb8eb2a9aa4567a1a9f53373773133126 (11372856 B).
# All three answer `alatyr 0.8.20, spec 1.15.0 (a target revision, not conformance; known deviations: https://github.com/alatyr-programming-language/compiler/blob/main/scripts/known-deviations.issues.tsv)`. smoke = 42.
# Superseded seed (0.8.19) SHA-256:
# 50bd81e1c06d88c760045590f001b1ac886afe9375987e9da839c5e952cb90c1.
#
# scripts/fixpoint.sh was re-run on the promoted tree: *** TOOL-1 FIXPOINT: seed == Stage1 == Stage2 (2436813 lines); self-built compiler builds standalone ***
# The full gate is `scripts/promote.sh gate` on the committed promotion; its run is named in the PR.
#
# VERSION 0.8.19 -> 0.8.20, PATCH: the merge queue's promotion of a gated change, with no surface of its own (#2074).
# The specification pin (spec 1.15.0 (a target revision, not conformance; known deviations: https://github.com/alatyr-programming-language/compiler/blob/main/scripts/known-deviations.issues.tsv)) did not move.

# ---------------------------------------------------------------------------------------------
# 0.8.20 -> 0.8.21   promoted 2026-12-20   seed/alatyr := Stage2
#
# WHY: the emission of #2181 (#1814), which the merge queue gated as b35e6d45a64d and found RESEED OWED (#2046).
#
# THE DELTA (normalized .L<N> / .Lra<N>_<k> / .Lxir<N>_<k> / .Lxir<N>_s<k>): 15795 hunks, 158534 added, 101034 removed. One sentence:
# The integrator's, on acceptance: the `promotion-delta:` line on #2181 (#2074). A delta that resists one sentence is the
# signal to STOP.
#
# CONVERGENCE (bump first; scripts/promote.sh on native x86_64):
# Stage1 == Stage2 == Stage3 GAS byte-identical (normalized) at 2497091 lines.
# GAS SHA-256 (Stage2): 89d59c259c7ff12a386d2261e552753019ed829b02f27bbeb0a8d414cfd3d69b.
# Stage2 == Stage3 BINARY SHA-256:
# 9ea9c33c5ca2e37a610f84f04b7b929ad0eae2bbc26035afa1300d63a9709549 (11823976 B).
# All three answer `alatyr 0.8.21, spec 1.15.0 (a target revision, not conformance; known deviations: https://github.com/alatyr-programming-language/compiler/blob/main/scripts/known-deviations.issues.tsv)`. smoke = 42.
# Superseded seed (0.8.20) SHA-256:
# ac2845280d58fd4927e59b9ad72b48dbb8eb2a9aa4567a1a9f53373773133126.
#
# scripts/fixpoint.sh was re-run on the promoted tree: *** TOOL-1 FIXPOINT: seed == Stage1 == Stage2 (2497091 lines); self-built compiler builds standalone ***
# The full gate is `scripts/promote.sh gate` on the committed promotion; its run is named in the PR.
#
# VERSION 0.8.20 -> 0.8.21, PATCH: the merge queue's promotion of a gated change, with no surface of its own (#2074).
# The specification pin (spec 1.15.0 (a target revision, not conformance; known deviations: https://github.com/alatyr-programming-language/compiler/blob/main/scripts/known-deviations.issues.tsv)) did not move.

# ---------------------------------------------------------------------------------------------
# 0.8.21 -> 0.8.22   promoted 2026-12-21   seed/alatyr := Stage2
#
# WHY: the emission of #2185 (#2183), which the merge queue gated as 1b1c82ba17dc and found RESEED OWED (#2046).
#
# THE DELTA (normalized .L<N> / .Lra<N>_<k> / .Lxir<N>_<k> / .Lxir<N>_s<k>): 795 hunks, 11156 added, 5248 removed. One sentence:
# The integrator's, on acceptance: the `promotion-delta:` line on #2185 (#2074). A delta that resists one sentence is the
# signal to STOP.
#
# CONVERGENCE (bump first; scripts/promote.sh on native x86_64):
# Stage1 == Stage2 == Stage3 GAS byte-identical (normalized) at 2508128 lines.
# GAS SHA-256 (Stage2): 475990ff777ff8e9b4edcaf75113f1fe8c56c96ba837aed3d427616f83dd1a55.
# Stage2 == Stage3 BINARY SHA-256:
# 67de513573699296bfd7f39216d6f8dad8afe9823b1620fef154631aaa8ff7da (11890216 B).
# All three answer `alatyr 0.8.22, spec 1.15.0 (a target revision, not conformance; known deviations: https://github.com/alatyr-programming-language/compiler/blob/main/scripts/known-deviations.issues.tsv)`. smoke = 42.
# Superseded seed (0.8.21) SHA-256:
# 9ea9c33c5ca2e37a610f84f04b7b929ad0eae2bbc26035afa1300d63a9709549.
#
# scripts/fixpoint.sh was re-run on the promoted tree: *** TOOL-1 FIXPOINT: seed == Stage1 == Stage2 (2508128 lines); self-built compiler builds standalone ***
# The full gate is `scripts/promote.sh gate` on the committed promotion; its run is named in the PR.
#
# VERSION 0.8.21 -> 0.8.22, PATCH: the merge queue's promotion of a gated change, with no surface of its own (#2074).
# The specification pin (spec 1.15.0 (a target revision, not conformance; known deviations: https://github.com/alatyr-programming-language/compiler/blob/main/scripts/known-deviations.issues.tsv)) did not move.

# ---------------------------------------------------------------------------------------------
# 0.8.22 -> 0.8.23   promoted 2026-12-24   seed/alatyr := Stage2
#
# WHY: the emission of #2232 (#2048), which the merge queue gated as 23f0d5632350 and found RESEED OWED (#2046).
#
# THE DELTA (normalized .L<N> / .Lra<N>_<k> / .Lxir<N>_<k> / .Lxir<N>_s<k>): 4810 hunks, 51405 added, 30219 removed. One sentence:
# The integrator's, on acceptance: the `promotion-delta:` line on #2232 (#2074). A delta that resists one sentence is the
# signal to STOP.
#
# CONVERGENCE (bump first; scripts/promote.sh on native x86_64):
# Stage1 == Stage2 == Stage3 GAS byte-identical (normalized) at 2559764 lines.
# GAS SHA-256 (Stage2): 8d3853de07762b7f528e1630535aa6194de52487b29acad4ded0ed98bde6cd8b.
# Stage2 == Stage3 BINARY SHA-256:
# 206e6ce19b6e0cc9f6e104de8ae4997115392b0eedf21305789cdc903a24a56e (12209632 B).
# All three answer `alatyr 0.8.23, spec 1.15.0 (a target revision, not conformance; known deviations: https://github.com/alatyr-programming-language/compiler/blob/main/scripts/known-deviations.issues.tsv)`. smoke = 42.
# Superseded seed (0.8.22) SHA-256:
# 67de513573699296bfd7f39216d6f8dad8afe9823b1620fef154631aaa8ff7da.
#
# scripts/fixpoint.sh was re-run on the promoted tree: *** TOOL-1 FIXPOINT: seed == Stage1 == Stage2 (2559764 lines); self-built compiler builds standalone ***
# The full gate is `scripts/promote.sh gate` on the committed promotion; its run is named in the PR.
#
# VERSION 0.8.22 -> 0.8.23, PATCH: the merge queue's promotion of a gated change, with no surface of its own (#2074).
# The specification pin (spec 1.15.0 (a target revision, not conformance; known deviations: https://github.com/alatyr-programming-language/compiler/blob/main/scripts/known-deviations.issues.tsv)) did not move.

# ---------------------------------------------------------------------------------------------
# 0.8.23 -> 0.8.24   promoted 2026-12-24   seed/alatyr := Stage2
#
# WHY: the emission of #2257 (#2240), which the merge queue gated as 5bcd3c96e94e and found RESEED OWED (#2046).
#
# THE DELTA (normalized .L<N> / .Lra<N>_<k> / .Lxir<N>_<k> / .Lxir<N>_s<k>): 4448 hunks, 37264 added, 25243 removed. One sentence:
# The integrator's, on acceptance: the `promotion-delta:` line on #2257 (#2074). A delta that resists one sentence is the
# signal to STOP.
#
# CONVERGENCE (bump first; scripts/promote.sh on native x86_64):
# Stage1 == Stage2 == Stage3 GAS byte-identical (normalized) at 2587716 lines.
# GAS SHA-256 (Stage2): ee722d0564d5fe750058b14ae9fe513f85bd03bfb50dd20c58d84c5387708816.
# Stage2 == Stage3 BINARY SHA-256:
# 2415efc4f9204537fcb00caee24d109ce54f4552488355376a16e19742cf7732 (12432168 B).
# All three answer `alatyr 0.8.24, spec 1.15.0 (a target revision, not conformance; known deviations: https://github.com/alatyr-programming-language/compiler/blob/main/scripts/known-deviations.issues.tsv)`. smoke = 42.
# Superseded seed (0.8.23) SHA-256:
# 206e6ce19b6e0cc9f6e104de8ae4997115392b0eedf21305789cdc903a24a56e.
#
# scripts/fixpoint.sh was re-run on the promoted tree: *** TOOL-1 FIXPOINT: seed == Stage1 == Stage2 (2587716 lines); self-built compiler builds standalone ***
# The full gate is `scripts/promote.sh gate` on the committed promotion; its run is named in the PR.
#
# VERSION 0.8.23 -> 0.8.24, PATCH: the merge queue's promotion of a gated change, with no surface of its own (#2074).
# The specification pin (spec 1.15.0 (a target revision, not conformance; known deviations: https://github.com/alatyr-programming-language/compiler/blob/main/scripts/known-deviations.issues.tsv)) did not move.

# ---------------------------------------------------------------------------------------------
# 0.8.24 -> 0.8.25   promoted 2026-12-25   seed/alatyr := Stage2
#
# WHY: the emission of #2354 (#2268, #2288, #2289, #2292, #2293), gated as 4070622dbe0e and found RESEED OWED (#2046).
#
# THE DELTA (normalized .L<N> / .Lra<N>_<k> / .Lxir<N>_<k> / .Lxir<N>_s<k>): 16166 hunks, 133101 added, 81637 removed. One sentence:
# 126 functions of the compiler move from the legacy emitter to the shared IR and none moves back; 27
# functions that match on an expression read a payload through its computed address; no other function changes.
#
# CONVERGENCE (bump first; scripts/promote.sh on native x86_64):
# Stage1 == Stage2 == Stage3 GAS byte-identical (normalized) at 2655015 lines.
# GAS SHA-256 (Stage2): 46bdbaa11507c804a19cddcc470bf606aeaed356f9b26469aa28e957e302bb74.
# Stage2 == Stage3 BINARY SHA-256:
# aa59fe46252bd87d0de7e6fd7fe2b97f49cdda4e09fd8edf559e53f1162f6c82 (12941888 B).
# All three answer `alatyr 0.8.25, spec 1.15.0 (a target revision, not conformance; known deviations: https://github.com/alatyr-programming-language/compiler/blob/main/scripts/known-deviations.issues.tsv)`. smoke = 42.
# Superseded seed (0.8.24) SHA-256:
# 2415efc4f9204537fcb00caee24d109ce54f4552488355376a16e19742cf7732.
#
# scripts/fixpoint.sh was re-run on the promoted tree: *** TOOL-1 FIXPOINT: seed == Stage1 == Stage2 (2655015 lines); self-built compiler builds standalone ***
# The full gate is `scripts/promote.sh gate` on the committed promotion; its run is named in the PR.
#
# VERSION 0.8.24 -> 0.8.25, PATCH: more functions built through the shared IR, with no surface of its own.
# The specification pin (spec 1.15.0 (a target revision, not conformance; known deviations: https://github.com/alatyr-programming-language/compiler/blob/main/scripts/known-deviations.issues.tsv)) did not move.

# ---------------------------------------------------------------------------------------------
# 0.8.25 -> 0.8.26   promoted 2026-12-25   seed/alatyr := Stage2
#
# WHY: the emission of #2432 (#2391, #2392, #2393, #2394, #2400, #2001),
# whose tree was gated as 95b76bea and found RESEED OWED (#2046).
#
# THE DELTA (normalized .L<N> / .Lra<N>_<k> / .Lxir<N>_<k> / .Lxir<N>_s<k>): 23390 hunks, 182949 added, 122053 removed. One sentence:
# 85 functions of the compiler
# move from the legacy emitter to the shared IR and none moves back; no other function changes.
#
# CONVERGENCE (bump first; scripts/promote.sh on native x86_64):
# Stage1 == Stage2 == Stage3 GAS byte-identical (normalized) at 2755439 lines.
# GAS SHA-256 (Stage2): 522e863350a02ed2758722bcdac5bb8bd63192365e967ae6df8dfbba2718636f.
# Stage2 == Stage3 BINARY SHA-256:
# f6886047bcf07946cc971b6b1262302a24d1d7af124652557b08ea0fff193431 (13726272 B).
# All three answer `alatyr 0.8.26, spec 1.15.0 (a target revision, not conformance; known deviations: https://github.com/alatyr-programming-language/compiler/blob/main/scripts/known-deviations.issues.tsv)`. smoke = 42.
# Superseded seed (0.8.25) SHA-256:
# aa59fe46252bd87d0de7e6fd7fe2b97f49cdda4e09fd8edf559e53f1162f6c82.
#
# scripts/fixpoint.sh was re-run on the promoted tree: *** TOOL-1 FIXPOINT: seed == Stage1 == Stage2 (2755439 lines); self-built compiler builds standalone ***
# The full gate is `scripts/promote.sh gate` on the committed promotion; its run is named in the PR.
#
# VERSION 0.8.25 -> 0.8.26, PATCH: more functions built through the shared IR, with no surface of its own.
# The specification pin (spec 1.15.0 (a target revision, not conformance; known deviations: https://github.com/alatyr-programming-language/compiler/blob/main/scripts/known-deviations.issues.tsv)) did not move.

# ---------------------------------------------------------------------------------------------
# 0.8.26 -> 0.8.27   promoted 2026-12-26   seed/alatyr := Stage2
#
# WHY: the emission of the instance chain #2462, #2463, #2464, #2465, #2489, #2488 (#1994, #1992, #2411),
# whose tree was gated as fb7c3893 and found RESEED OWED (#2046).
#
# THE DELTA (normalized .L<N> / .Lra<N>_<k> / .Lxir<N>_<k> / .Lxir<N>_s<k>): 5931 hunks, 23046 added, 17358 removed. One sentence:
# 50 functions of the compiler move from the legacy emitter to the shared IR and none moves back, and 15
# functions already built there return an aggregate `if`/`match` from each branch instead of from one
# joined object; no other function changes.
#
# CONVERGENCE (bump first; scripts/promote.sh on native x86_64):
# Stage1 == Stage2 == Stage3 GAS byte-identical (normalized) at 2923197 lines.
# GAS SHA-256 (Stage2): 83092821244ad1504ff1217d7557f1ca5a894cf68610697afff18cf0fd4abf61.
# Stage2 == Stage3 BINARY SHA-256:
# 8b12fb6ddac5c0a707638b03edc00033e30b36117277a86319f99f24f6cb9a50 (14572456 B).
# All three answer `alatyr 0.8.27, spec 1.15.0 (a target revision, not conformance; known deviations: https://github.com/alatyr-programming-language/compiler/blob/main/scripts/known-deviations.issues.tsv)`. smoke = 42.
# Superseded seed (0.8.26) SHA-256:
# f6886047bcf07946cc971b6b1262302a24d1d7af124652557b08ea0fff193431.
#
# scripts/fixpoint.sh was re-run on the promoted tree: *** TOOL-1 FIXPOINT: seed == Stage1 == Stage2 (2923197 lines); self-built compiler builds standalone ***
# The full gate is `scripts/promote.sh gate` on the committed promotion; its run is named in the PR.
#
# VERSION 0.8.26 -> 0.8.27, PATCH: more functions built through the shared IR, and corrections; no surface of its own.
# The specification pin (spec 1.15.0 (a target revision, not conformance; known deviations: https://github.com/alatyr-programming-language/compiler/blob/main/scripts/known-deviations.issues.tsv)) did not move.

# ---------------------------------------------------------------------------------------------
# 0.8.27 -> 0.8.28   promoted 2026-12-26   seed/alatyr := Stage2
#
# WHY: the emission of #2259 (#2156), of the selector stack #2448 - #2454 and of the place stack #2426 - #2430
# (#1992, #1995). #2259 was gated as eac8f12b on 0.8.27 and found RESEED OWED (#2046).
#
# THE DELTA (normalized .L<N> / .Lra<N>_<k> / .Lxir<N>_<k> / .Lxir<N>_s<k>): 7230 hunks, 75725 added, 48547 removed. One sentence:
# 13 functions of the compiler move from the legacy emitter to the shared IR and none moves back; no other
# function changes.
#
# CONVERGENCE (bump first; scripts/promote.sh on native x86_64):
# Stage1 == Stage2 == Stage3 GAS byte-identical (normalized) at 3004063 lines.
# GAS SHA-256 (Stage2): b2fda058af1eec61e20b4396de79fcfa2828673f47f7a9c42391fd8c30252b2c.
# Stage2 == Stage3 BINARY SHA-256:
# 4837bcbb8cad89cbfa13112c281c5875ffeacfcb3547a5bea61a77e8c633faf3 (15079216 B).
# All three answer `alatyr 0.8.28, spec 1.15.0 (a target revision, not conformance; known deviations: https://github.com/alatyr-programming-language/compiler/blob/main/scripts/known-deviations.issues.tsv)`. smoke = 42.
# Superseded seed (0.8.27) SHA-256:
# 8b12fb6ddac5c0a707638b03edc00033e30b36117277a86319f99f24f6cb9a50.
#
# scripts/fixpoint.sh was re-run on the promoted tree: *** TOOL-1 FIXPOINT: seed == Stage1 == Stage2 (3004063 lines); self-built compiler builds standalone ***
# The full gate is `scripts/promote.sh gate` on the committed promotion; its run is named in the PR.
#
# VERSION 0.8.27 -> 0.8.28, PATCH: more functions built through the shared IR, and corrections; no surface of its own.
# The specification pin (spec 1.15.0 (a target revision, not conformance; known deviations: https://github.com/alatyr-programming-language/compiler/blob/main/scripts/known-deviations.issues.tsv)) did not move.

# ---------------------------------------------------------------------------------------------
# 0.8.28 -> 0.8.29   promoted 2026-12-26   seed/alatyr := Stage2
#
# WHY: speed. No emission is owed: the seed takes the lookups of #2514 and #2515 (#2070), which halve the
# time of a self-build, so every gate and pre-gate builds Stage1 in about half the time.
#
# THE DELTA (normalized .L<N> / .Lra<N>_<k> / .Lxir<N>_<k> / .Lxir<N>_s<k>): 0 hunks, 0 added, 0 removed. One sentence:
# The delta is empty: the compiler emits its own source as 0.8.28 does.
#
# CONVERGENCE (bump first; scripts/promote.sh on native x86_64):
# Stage1 == Stage2 == Stage3 GAS byte-identical (normalized) at 3046354 lines.
# GAS SHA-256 (Stage2): f265b3a0a1fdf656c7ed4ac480113ab42670717815033808159c1b3b8b94184c.
# Stage2 == Stage3 BINARY SHA-256:
# a140a2ea2dc8e3a5e0262e1ae4fd04fffd9d89c94499e3b8c6eda1143678a6ff (15285256 B).
# All three answer `alatyr 0.8.29, spec 1.15.0 (a target revision, not conformance; known deviations: https://github.com/alatyr-programming-language/compiler/blob/main/scripts/known-deviations.issues.tsv)`. smoke = 42.
# Superseded seed (0.8.28) SHA-256:
# 4837bcbb8cad89cbfa13112c281c5875ffeacfcb3547a5bea61a77e8c633faf3.
#
# scripts/fixpoint.sh was re-run on the promoted tree: *** TOOL-1 FIXPOINT: seed == Stage1 == Stage2 (3046354 lines); self-built compiler builds standalone ***
# The full gate is `scripts/promote.sh gate` on the committed promotion; its run is named in the PR.
#
# VERSION 0.8.28 -> 0.8.29, PATCH: speed, floating-point values through the shared IR, and corrections; no surface of its own.
# The specification pin (spec 1.15.0 (a target revision, not conformance; known deviations: https://github.com/alatyr-programming-language/compiler/blob/main/scripts/known-deviations.issues.tsv)) did not move.

# ---------------------------------------------------------------------------------------------
# 0.8.29 -> 0.8.30   promoted 2026-12-26   seed/alatyr := Stage2
#
# WHY: emission. The shared IR now builds functions that never return and a program's own `_start` (#2561,
# #1992), two of which are the compiler's own: its `_start` and `base::process::exit`.
#
# THE DELTA (normalized .L<N> / .Lra<N>_<k> / .Lxir<N>_<k> / .Lxir<N>_s<k>): 8 hunks, 14 added, 29 removed. One sentence:
# Read in full, 8 hunks: exactly those two functions, selected from the shared IR instead of the legacy
# emitter. No callee-saved registers are kept in them, `_start` aligns the stack to 16 bytes, and each ends
# in `ud2` after a call that does not come back. Nothing else moved.
#
# CONVERGENCE (bump first; scripts/promote.sh on native x86_64):
# Stage1 == Stage2 == Stage3 GAS byte-identical (normalized) at 3058310 lines.
# GAS SHA-256 (Stage2): 3ad4d1c15e10be5cbd2b10d40b191adae7c8bffe22579052cf81757d18ca2c71.
# Stage2 == Stage3 BINARY SHA-256:
# 38f81817c67efc5eb6d8216645318d64d1e8703ed3079fd1fc1ce9b28e29dac9 (15341688 B).
# All three answer `alatyr 0.8.30, spec 1.15.0 (a target revision, not conformance; known deviations: https://github.com/alatyr-programming-language/compiler/blob/main/scripts/known-deviations.issues.tsv)`. smoke = 42.
# Superseded seed (0.8.29) SHA-256:
# a140a2ea2dc8e3a5e0262e1ae4fd04fffd9d89c94499e3b8c6eda1143678a6ff.
#
# scripts/fixpoint.sh was re-run on the promoted tree: *** TOOL-1 FIXPOINT: seed == Stage1 == Stage2 (3058310 lines); self-built compiler builds standalone ***
# The full gate is `scripts/promote.sh gate` on the committed promotion; its run is named in the PR.
#
# VERSION 0.8.29 -> 0.8.30, PATCH: code generation through the shared IR, and corrections; no surface of its own.
# The specification pin (spec 1.15.0 (a target revision, not conformance; known deviations: https://github.com/alatyr-programming-language/compiler/blob/main/scripts/known-deviations.issues.tsv)) did not move.

# ---------------------------------------------------------------------------------------------
# 0.8.30 -> 0.9.0   promoted 2026-12-30   seed/alatyr := Stage2
#
# WHY: emission. A bare call means the nearest binding of its name (#2382), and a function whose inner
# local hides one of another type is refused on the other targets instead of answering wrong (#2297).
#
# THE DELTA (normalized .L<N> / .Lra<N>_<k> / .Lxir<N>_<k> / .Lxir<N>_s<k>): 84 hunks, 578 added, 521 removed. One sentence:
# Read in full, 84 hunks: exactly four functions, `lower::alias_names_another`,
# `lower::emit_convert_callee_label`, `lower::shadow::fn_of_body` and `lower::shadow::fn_text_end`, selected
# from the shared IR instead of the legacy emitter. Nothing else moved.
#
# CONVERGENCE (bump first; scripts/promote.sh on native x86_64):
# Stage1 == Stage2 == Stage3 GAS byte-identical (normalized) at 3123227 lines.
# GAS SHA-256 (Stage2): 6c654ac14eae7d3fdfc4916ef475ac7b58378bf639661d76309f074b6ad4e4ae.
# Stage2 == Stage3 BINARY SHA-256:
# 3c91c60a4c9d2c529ebd63e500d5c7dad2e8aa0c389d9064fb992105205dc67b (15661048 B).
# All three answer `alatyr 0.9.0, spec 1.15.0 (a target revision, not conformance; known deviations: https://github.com/alatyr-programming-language/compiler/blob/main/scripts/known-deviations.issues.tsv)`. smoke = 42.
# Superseded seed (0.8.30) SHA-256:
# 38f81817c67efc5eb6d8216645318d64d1e8703ed3079fd1fc1ce9b28e29dac9.
#
# scripts/fixpoint.sh was re-run on the promoted tree: *** TOOL-1 FIXPOINT: seed == Stage1 == Stage2 (3123227 lines); self-built compiler builds standalone ***
# The full gate is `scripts/promote.sh gate` on the committed promotion; its run is named in the PR.
#
# VERSION 0.8.30 -> 0.9.0, MINOR: a verb appears, `alatyr aarch64-ir` (#2188 to #2210), with the corrections listed in CHANGELOG.md.
# The specification pin (spec 1.15.0 (a target revision, not conformance; known deviations: https://github.com/alatyr-programming-language/compiler/blob/main/scripts/known-deviations.issues.tsv)) did not move.

# ---------------------------------------------------------------------------------------------
# 0.9.0 -> 0.10.0   promoted 2027-01-01   seed/alatyr := Stage2
#
# WHY: emission. The shared IR builds the layout of a type, a store into a place, a view parameter and a
# struct with fields narrower than a word (#2526, #2498; #2456 to #2459).
#
# THE DELTA (normalized .L<N> / .Lra<N>_<k> / .Lxir<N>_<k> / .Lxir<N>_s<k>): 22946 hunks, 180661 added, 118102 removed. One sentence:
# Read by function: 29 functions of the compiler come from the shared IR instead of the legacy emitter,
# 17 that already did hold no result slot for an `if` written as a statement (same calls and operations,
# a smaller frame), `ir::build::ib_lit_step` folds the constant `IB_I64_MIN`, and the global
# `parser::P_MANIFEST_VALUE` has the byte layout of its struct.
#
# CONVERGENCE (bump first; scripts/promote.sh on native x86_64):
# Stage1 == Stage2 == Stage3 GAS byte-identical (normalized) at 3440567 lines.
# GAS SHA-256 (Stage2): 6f4966cb76d9e6d6d06edbcf188454704f64f8ad11a2243222a8dfdbaadc4753.
# Stage2 == Stage3 BINARY SHA-256:
# 45f5160740cedc5b666d28f0dd9582b78f919905e6b00f41c34f24e7da603678 (17565344 B).
# All three answer `alatyr 0.10.0, spec 1.15.0 (a target revision, not conformance; known deviations: https://github.com/alatyr-programming-language/compiler/blob/main/scripts/known-deviations.issues.tsv)`. smoke = 42.
# Superseded seed (0.9.0) SHA-256:
# 3c91c60a4c9d2c529ebd63e500d5c7dad2e8aa0c389d9064fb992105205dc67b.
#
# scripts/fixpoint.sh was re-run on the promoted tree: *** TOOL-1 FIXPOINT: seed == Stage1 == Stage2 (3440567 lines); self-built compiler builds standalone ***
# The full gate is `scripts/promote.sh gate` on the committed promotion; its run is named in the PR.
#
# VERSION 0.9.0 -> 0.10.0, MINOR: programs that were refused now build (arrays of functions called by index, array results,
# tuples in tuples, `match` over `str`), with the corrections and the new refusals listed in CHANGELOG.md.
# The specification pin (spec 1.15.0 (a target revision, not conformance; known deviations: https://github.com/alatyr-programming-language/compiler/blob/main/scripts/known-deviations.issues.tsv)) did not move.
```

# ---------------------------------------------------------------------------------------------
# 0.8.3 -> 0.8.4   promoted 2026-11-26   seed/alatyr := Stage2
#
# WHY: cross-module callee signatures through twice-declared types (#1737/#1942) and struct-literal
# path-head resolution through module aliases (#1751/#1943). The first removes the ECallSigModule
# guard; the second resolves the struct that g::S(…) names when g is an alias.
#
# THE DELTA (normalized .L<N> / .Lra<N>_<k> / .Lxir<N>_<k> / .Lxir<N>_s<k>): 0 hunks, 0 added, 0 removed. One sentence:
# Zero delta: the cross-module callee and struct-literal path-head changes do not alter the
# compiler's own normalized assembly; the compiler does not exercise those patterns on itself.
#
# CONVERGENCE (bump first; scripts/fixpoint.sh on native x86_64):
# Stage1 == Stage2 == Stage3 GAS byte-identical (normalized) at 2142733 lines.
# GAS SHA-256 (Stage2): f31951b3c1eae817a24048828cead9c7b27fc3c5bcb9e4249ac830ad141995b7.
# Stage2 == Stage3 BINARY SHA-256:
# 6edb6b6d779aff38e177ec8714c0b20f3b4b3b904f19fe3dc51ed27d6348bc90 (9192744 B).
# All three answer `alatyr 0.8.4, spec 1.12.0 (a target revision, not conformance; known deviations: https://github.com/alatyr-programming-language/compiler/blob/main/scripts/known-deviations.issues.tsv)`. smoke = 42.
# Superseded seed (0.8.3) SHA-256:
# b0359465aaad162e536f00b91b28618cf84c09e7c7cd50e73e6f71f33b3ef7ac.
#
# scripts/fixpoint.sh was re-run on the promoted tree: *** TOOL-1 FIXPOINT: seed == Stage1 == Stage2 (2142733 lines); self-built compiler builds standalone ***
# The full gate is `scripts/promote.sh gate` on the committed promotion; its run is named in the PR.
#
# VERSION 0.8.3 -> 0.8.4, PATCH: cross-module callee and struct-literal path-head; no new surface for the user.
# The specification pin (spec 1.12.0 (a target revision, not conformance; known deviations: https://github.com/alatyr-programming-language/compiler/blob/main/scripts/known-deviations.issues.tsv)) did not move.

# ---------------------------------------------------------------------------------------------
# 0.8.6 -> 0.8.7   promoted 2026-12-01   seed/alatyr := Stage2
#
# WHY: null pointer literal folding in the IR builder (#1954). The builder's ib_value_at now
# folds a literal 0 in a pointer context (Types §3.1 null pointer constant), without pushing
# VcPtr through sema_vty_ctx (which exposed latent overload-resolution bugs as disagrees).
#
# THE DELTA (normalized .L<N> / .Lra<N>_<k> / .Lxir<N>_<k> / .Lxir<N>_s<k>): 236 hunks, 3268 added, 1976 removed. One sentence:
# Four compiler-internal functions whose null-pointer-literal arguments previously prevented
# IR selection now go through the shared IR path, replacing legacy register-save prologues
# with the IR selector's frame-based calling convention.
#
# CONVERGENCE (bump first; scripts/fixpoint.sh on native x86_64):
# Stage1 == Stage2 == Stage3 GAS byte-identical (normalized) at 2169944 lines.
# GAS SHA-256 (Stage2): 9657fb108e1dc9cdf36cfcd6276a7450ee64579fa1fcd436e51c6c62fb42e456.
# Stage2 == Stage3 BINARY SHA-256:
# a9ede75a804334645d630b433295de02520a8611618be86722c8f178ef23ec75 (9409832 B).
# All three answer `alatyr 0.8.7, spec 1.12.0 (a target revision, not conformance; known deviations: https://github.com/alatyr-programming-language/compiler/blob/main/scripts/known-deviations.issues.tsv)`. smoke = 42.
# Superseded seed (0.8.6) SHA-256:
# 3c9c5dacc6d0ff36dd7c86d21287d9bc6905a44b2e892806f9d9593dae7b91fc.
#
# scripts/fixpoint.sh was re-run on the promoted tree: *** TOOL-1 FIXPOINT: seed == Stage1 == Stage2 (2169944 lines); self-built compiler builds standalone ***
# The full gate is `scripts/promote.sh gate` on the committed promotion; its run is named in the PR.
#
# VERSION 0.8.6 -> 0.8.7, PATCH: null pointer literal IR path; no user-visible behavior change.
# The specification pin (spec 1.12.0 (a target revision, not conformance; known deviations: https://github.com/alatyr-programming-language/compiler/blob/main/scripts/known-deviations.issues.tsv)) did not move.

# ---------------------------------------------------------------------------------------------
# 0.8.7 -> 0.8.8   promoted 2026-12-02   seed/alatyr := Stage2
#
# WHY: bare-return sentinel fix (#1955). The parser synthesised Num(0,0,0) for a bare `return`
# (no value) in a void function, but ex_is_no_tail checks for Num(-1,_,0). ib_bs_return did not
# recognise the bare return as void and tried to build it as a value expression — hitting VcLit /
# sema-gap literal: expr Num on every void function that used bare `return`. Changing the
# sentinel to Num(-1,0,0) unlocks ~101 src/ functions for the shared IR.
#
# THE DELTA (normalized .L<N> / .Lra<N>_<k> / .Lxir<N>_<k> / .Lxir<N>_s<k>): 15624 hunks, 32474 added, 27701 removed. One sentence:
# 101 void-returning compiler functions that used bare `return` now go through the shared IR
# path (replacing legacy register-save prologues with the IR selector's frame-based calling
# convention), plus the sentinel value changes from `movq $0, %rax` to `movq $-1, %rax` at
# every remaining legacy-emitted bare-return site and the version strings.
#
# CONVERGENCE (bump first; scripts/fixpoint.sh on native x86_64):
# Stage1 == Stage2 == Stage3 GAS byte-identical (normalized) at 2174717 lines.
# GAS SHA-256 (Stage2): 3b42baf0860de17322a5792c0bde6c6501045e9f08c9833b270f3d5232dfe2a1.
# Stage2 == Stage3 BINARY SHA-256:
# 955d9dc4c6102a237896a3863c11e74338203aba98568119bf3224fb94a5028e (9454888 B).
# All three answer `alatyr 0.8.8, spec 1.12.0 (a target revision, not conformance; known deviations: https://github.com/alatyr-programming-language/compiler/blob/main/scripts/known-deviations.issues.tsv)`. smoke = 42.
# Superseded seed (0.8.7) SHA-256:
# a9ede75a804334645d630b433295de02520a8611618be86722c8f178ef23ec75.
#
# VERSION 0.8.7 -> 0.8.8, PATCH: bare-return sentinel fix; no user-visible behavior change.
# The specification pin (spec 1.12.0 (a target revision, not conformance; known deviations: https://github.com/alatyr-programming-language/compiler/blob/main/scripts/known-deviations.issues.tsv)) did not move.

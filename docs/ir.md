# One semantic lowering for four backends — the shared IR

Status: **design, not yet implemented.** This document changes no compiler behaviour. It records a
measurement of the four emitters as they stand at `a46b5bc`, proposes one intermediate representation
(IR) that all four consume, and lays out a migration in vertical slices that keeps every gate green and
the fixpoint intact at every step. Tracking issue: #683.

Contents: [1 Why](#1-why) · [2 Measurement](#2-measurement) · [3 The IR](#3-the-ir) ·
[3.8 Signedness as a value attribute](#38-signedness-and-width-are-attributes-of-the-value-derived-once) ·
[4 How each construct lowers](#4-how-each-construct-lowers) · [5 The verifier](#5-the-verifier) ·
[6 How the four targets consume it](#6-how-the-four-targets-consume-it) ·
[7 Migration plan](#7-migration-plan) · [8 Decisions for the owner](#8-decisions-for-the-owner) ·
[9 Method](#9-method)

---

## 1. Why

The compiler has four emitters, and each one re-implements the language's semantics from the AST:

| emitter | lines | code model | what it reads |
|---|---:|---|---|
| x86_64 — `src/lower.al` + `src/lower/*` (+ `src/regalloc.al`) | 28 840 + 12 253 + 1 171 | text stack machine, plus a register-allocated fast path for scalar leaves (`src/lower/leaf_ir.al`) | the AST and the source text; sema gives it a verdict only |
| aarch64 — `src/aarch64.al` | 9 214 | stack machine, every value in `x0` | the AST and the source text |
| riscv64 — `src/riscv64.al` | 8 235 | stack machine, every value in `a0`; ~70% of its non-comment lines are aarch64's after renaming `a64_`→`rv_` | the AST and the source text |
| wasm — `src/wat.al` | 8 373 | every value an `i64` local; aggregates bump-allocated in linear memory, never reclaimed | the AST and the source text |

All four share `src/lower_layout.al` (5 164 lines of layout, enum and scalar-name queries) and
`src/lower_ctx.al` accessors. **Nothing else is shared**: each emitter decides widths, signedness,
checked-versus-wrapping arithmetic, narrowing, short-circuit evaluation, `match` dispatch, `?`,
monomorphisation, comptime folding, call conventions and symbol names on its own.

Two facts make this structural rather than a backlog of bugs:

1. **Sema hands lowering no types.** `sema::check_program` returns a single `usize` verdict
   (`src/sema.al:54-56`, "The public checker returns only a scalar verdict"). The AST carries source spans
   and child pointers, no type slots, and there is no side table. Every emitter therefore reconstructs
   types from annotation text — x86 through `expr_type_span` / `is_signed_expr` / `is_unsigned_cmp`, the
   twins through `a64_operand_signed_dep`, `rv_operand_signed_dep`, `wat_operand_signed_dep` — and each
   reconstruction has its own "unknown" default. x86's is *signed compare, unsigned divide* (comment at
   `src/lower.al` ~17207); the twins treat an unproven operand as unsigned; wasm's `wat_binop` defaults
   `/`, `%`, `shr` and the checked guards to unsigned but comparisons to signed. The newest wrong-value
   issues are this one mechanism: #764 (signed `/`/`%` divides unsigned on all four), #765 (a signed
   struct field divides unsigned on the twins), #766 (a `u64` ordering compares signed).
2. **The twins do not run the x86 front half.** `driver::d_compile_file_multi` (`src/driver.al:5956`)
   parses, lifts lambdas, desugars `for`-in, fills default arguments and hands the raw `decls` to the
   emitter — "minus the x86-only tail (test runner, `_start` wrapper, sema, limits, lambda lifting,
   peephole)". Sema is run separately by `check_file_emit` for the verdict only, because sharing its
   `lower_layout` caches with the pruned tree crashed the backends (`src/driver.al:6201-6215`). So each twin
   also carries its own monomorphiser (`a64_inst_add`, a fixed 512-entry table, at most three type
   parameters), its own comptime folder (the source of #672, `src/aarch64.al:2638-2646`), and its own
   symbol mangling.

`scripts/xbackend_diff.sh` (#763) measures the result on the committed manifest: **958 paths / 2 656
rows** disagree with x86_64. The specification already says the fix: "the internal IR and the
**portable-core** lowering (types, functions/ABI, structured control flow, data, comptime) are shared.
The register-ISA pipeline is the v1 instance; raw constructs (registers, raw transfer, `asm`) are a
**target-capability**, absent on a structured/VM backend" (spec `90-codegen.md` §1.2, CG-4). The same
section lets a conforming compiler "use an internal IR … as a private implementation detail, provided its
observable lowering matches the rules". This document designs that IR.

---

## 2. Measurement

### 2.1 Disagreements by class (`scripts/xbackend_diff.sh --count`, manifest of 2 325 sources)

```
xbackend diff: paths=905 rows=2498 sources=2325 hw-defined=8
  class           paths   rows   aarch64 riscv64    wasm
  LOUD-EXIT           3      3         0       0       3
  TRAP              801   2181       715     728     738
  ASSEMBLE           17     74        29      29      16
  LINK                0      6         3       3       0
  ACCEPTS            84    234        75      79      80
  HW-DEFINED          4      8         4       4       0
```

**There is no WRONG-VALUE row and no MISSING-TRAP or CRASH row: the classes are empty.** No path in the
corpus answers a different value on a twin than on x86_64, no path fails to trap where x86_64 traps, and
no twin dies on a foreign signal. What remains is the fail-loud mass (TRAP 801 paths) plus the classes
below. The table below §2.2 and the capability matrix of §2.3 were measured on an earlier, smaller
manifest (paths=958 rows=2656 sources=2186) and are kept as the design's starting evidence; the classes
they list as WRONG, MISSING-TRAP and CRASH have since closed one by one.

**Correction (#1014, spec 1.1.0).** The sentence above — "no path in the corpus answers a different value
on a twin than on x86_64" — was never what the classifier measured. It compared every twin against
x86_64 alone, so on a path x86_64 *refused to compile* the twins were never compared with each other at
all: whatever they answered, the path landed in ACCEPTS. `test/naked_a64.al` is such a path — aarch64
exits 42, riscv64 exits 40, silently — and it sat in ACCEPTS while this section said the WRONG-VALUE
class was empty. Since #1014 the reference is x86_64 **when it ran**, otherwise the first twin in the
fixed order aarch64, riscv64, wasm that answered a value quietly; the row names that backend in its tag.

On the manifest of 2 331 sources, 20 paths leave ACCEPTS and **none of them disappears**:

| where they go | paths | what it means |
|---|---|---|
| `WRONG-VALUE` | 1 | `test/naked_a64.al`: riscv64 `V40` against the aarch64 reference `V42` |
| `TRAP` | 9 | a twin traps where a twin answered quietly |
| `REFUSED`, **attributed to x86_64** | 10 | x86_64 refuses; all three twins compile it and agree on one value |

That last row is the reason x86_64 is judged in a second pass. It is not one of the twins, so once the
reference moves it would never be compared with anything — and those 10 paths, `accept_issue623_nested_array_field_store`
and `packed_ret_value` among them, would have left the counter entirely. The first cut of #1018 did
exactly that: paths 905 → 890. A count that reaches zero by not looking at a backend does not record
zero disagreements (I4); it records that the counter went blind. Judging x86_64 too costs 10 paths of
apparent progress and buys the only honest number: **paths 900 → 900, rows 2485 → 2469** on this
manifest, against a committed baseline of 905/2498 written when the manifest was smaller (the remaining
−5 paths and −13 rows are manifest drift, not this change). The ratchet line moves down by less, and
sees more.

### 2.2 TRAP rows by the feature the twin is missing

Each TRAP row was rebuilt with `--sites` (every trap instruction rewritten to `exit(k)`), which names the
emitter's own comment at the site that fired. The families below group those comments. riscv64's
`ebreak`s mostly carry no comment (566 bare sites fired), so a riscv64 row borrows the aarch64 cause for
the same path, and an aarch64 "undefined/builtin callee" borrows the wasm callee name. Totals match the
1 849 TRAP rows.

| family (site comments) | paths | rows | a64 | rv64 | wasm |
|---|---:|---:|---:|---:|---:|
| aggregates and places (`unsupported field access`, `index`, `addr-of`, `field assign`, `struct construct`, byte-tier ABI, deref-store, aggregate compare, bitcast to aggregate …) | 239 | 512 | 172 | 182 | 158 |
| `unsupported expr` catch-all — on aarch64 the arm is `StructLit \| EnumLit \| StrLit \| ArrayLit \| Try \| Slice \| Lambda \| Loop` in value position (`src/aarch64.al:5989`), on wasm `AddrOf \| Deref \| StrLit \| Lambda` (`src/wat.al:6249`) | 209 | 370 | 110 | 107 | 153 |
| undefined/builtin callee (`movq`, `unwrap`, `map`, `sort`, `forget`, `checked_add`, `bytes`, `len` …) | 97 | 235 | 87 | 88 | 60 |
| `match` shapes (#577) | 72 | 174 | 57 | 57 | 60 |
| `@abi(syscall)` externs on wasm (`sys_mmap` 108, `sys_write` 1) | 109 | 109 | – | – | 109 |
| comptime and generics (`comptime-if: unfoldable condition (needs mono context)`, `comptime-for pack`, `generic call: unresolved type-arg`, `compiles`, `dyn_over`) | 34 | 96 | 32 | 32 | 32 |
| brands, `@convert`, bitcast (`Checked(v)`, `NonZero(v)`, `T(v)`, `unsupported bitcast`) | 32 | 82 | 25 | 25 | 32 |
| `size(T)` (#713) | 27 | 81 | 27 | 27 | 27 |
| `unresolved var` | 23 | 61 | 22 | 23 | 16 |
| enums (`str enum payload`, `unknown enum variant`, `unsupported enum return value`) | 20 | 39 | 18 | 18 | 3 |
| `for`-in over an iterable | 11 | 33 | 11 | 11 | 11 |
| fn values (`local lambda direct call supports <= 8 integer scalar args`, `bare local lambda value`) | 17 | 26 | 9 | 9 | 8 |
| floats (`float module global (wasm: no init)`) | 15 | 19 | 0 | 4 | 15 |
| scalar control flow (`labeled break value is not scalar integer`) | 7 | 7 | 0 | 0 | 7 |
| other | 2 | 5 | 2 | 2 | 1 |

The non-TRAP classes, by cause:

- **LINK 380** = 242 `@abi(syscall)` rows on aarch64/riscv64 (121 paths each: `sys_mmap` 107, `sys_write`
  13, `sys_clock_gettime` 1 — the twins never emit a kind-4 declaration, so `bl sys_mmap` is left
  unresolved) + 138 package-root rows (69 `test/**/package.al` paths × 2: the twin emit verbs compile the
  manifest as if it were a program and `_start` calls a `main` that does not exist).
- **ASSEMBLE 141** = 70 wasm package-root rows (the same cause, spelled `undefined function variable
  "$main"`) + overloads and operator functions the twins do not mangle (`symbol already defined`,
  labels like `f__+:`, #475) + the `movq` intrinsic spelled as an x86 mnemonic on the twins + two
  wasm type mismatches.
- **WRONG-VALUE 0** (this family was 24 rows): every path that once answered a different value on a twin
  now agrees with x86_64 or traps. `endian_struct`, `endian_offset_struct`, `fmt_agg_body_comment` (#709),
  `signedness_global_array`, `signedness_struct_field_array` (#707), `unchecked_narrow_shift_wrap` and
  `when_guard_binding` answer x86's value today, having closed in the merges since this snapshot. The last
  four closed at `0461d3b`: wasm's comptime-match template now answers x86's 7 (#712), and
  `packed_attr_param` (#710, all three twins), wasm's `slice_field_compare` (#916) and wasm's
  `issue826_option_ptr_global_struct_field` (#869) trap where they used to answer 1 or 100. A levered
  struct is still read at its unlevered offsets in shapes the fence does not cover — the fence sits at the
  by-value boundary, and the layout itself belongs to the shared IR (slice 3).
- **MISSING-TRAP 14**: the narrow *checked* guard exists on x86 only (`checked_index_overflow`,
  `checked_index_bind_ovf`, `checked_narrow_shift_oob`), and four `unchecked` division shapes whose
  result is hardware-defined (§8, decision D1).
- **CRASH 5**: `agg_arr_elem_arg`, `sret_discard_statement` (#714), `comptime_enum_eq`,
  `fmt_comptime_arm_template`.
- **LOUD-EXIT 10** (wasm): an `unknown import` for a bodyless extern (3), and wasm's `_start` passing the
  whole `i64` to `proc_exit` (7) — which hides the value, and in two `@convert` cases hides a wrong one.
- **ACCEPTS 233** (snapshot; **179 rows / 64 paths** today): mostly `reject_*` fixtures that x86 refuses
  **in its lowering** (232 `codegen_reject`/`panic("selfhost…")` sites in `src/lower.al`) while the twins
  compile them. A located refusal is a semantic decision too, and it lives in one emitter. #1018 moved 55
  of those rows out of the class: once x86_64 abstains and a twin becomes the reference, a row no longer
  blames a twin for x86_64's abstention. Measured, not carried over — the SAME committed oracle manifest
  classified by the pre-#1018 script (blob `78486d9b`, the revision at `7aae8b3^`) and by today's (blob
  `e091adb2`), since #1018 changed the classifier and not the emission: ACCEPTS **234 rows / 84 paths**
  before, **179 / 64** after. Of the 55 that left,
  **13 became TRAP** (TRAP rows 2195 → 2208), **1 became WRONG-VALUE** (`naked_a64`, riscv64 `V40` against the
  aarch64 `V42`), **5 became ASSEMBLE** (44 → 49) and **36 dropped out** because the twins agree with the
  new reference. Both columns are read off today's oracle (`0dba07d1`); the +13 is the same 13 rows under
  either oracle, and the totals sit 3 below the 2198 → 2211 this paragraph first recorded because #943 took
  `lower_bugA_neg_operand` out of TRAP on all three twins after it was written. Separately, the
  **20 `REFUSED:x86_64` rows sit on 10 paths** and are new rows: x86_64 had
  never been judged before, so none of them is a reclassified ACCEPTS row — though all **10 paths** that
  carry one were ACCEPTS before. Each is an over-refusal the twins outvoted, which is the shape worth
  fixing.

### 2.3 Construct support today

Read from the code and cross-checked against the TRAP sites above. **S** supported, **P** partial,
**T** traps (fail-loud stub), **W** compiles and answers a wrong value, **–** not applicable.

| construct | x86_64 | aarch64 | riscv64 | wasm | notes |
|---|:-:|:-:|:-:|:-:|---|
| wrapping and checked `+ - *`, 64-bit | S | S | S | S | four implementations of the guard |
| narrow widths (`i8`…`u32`): checked guard and wrap | S | P | P | S | twins miss the narrow checked guard on some shapes (MISSING-TRAP); narrow shift result unmasked on aarch64/riscv64 |
| `/ %`: zero and `MIN / -1` | S | S | S | S | the signedness choice behind them differs (#764, #765) |
| shifts, rotates, shift-count trap | S | P | P | S | |
| comparisons, signedness | S | P | P | P | three different "unknown" defaults (#766) |
| `and` / `or` short-circuit | S | **W** | **W** | **W** | both sides always evaluated — #777, found while measuring |
| floats | P | P | P | P | `f64 % f64` answers a wrong value on all four — #778; wasm treats `f32` as `f64` |
| locals, globals, consts | S | S | S | P | one slot per *name* for the whole function on the twins (shadowing shares it); a global struct's niche-folded `Option(ptr)` field is laid at one word, as it is read (#869); a `mut` global of a brand built from a literal, and a store to a `mut` `Option(ptr(T))` global, are x86_64 only (#1960) |
| `if` / `while` / `loop` / range `for` | S | S | S | S | |
| `for`-in over an iterable | S | P | P | P | |
| `break` / `continue`, labeled, with a value | S | P | P | P | |
| scalar calls | S | S | S | S | aarch64/riscv64 pick the **first** function with a matching name — no arity/type check |
| aggregate args and returns, sret | S | P | P | P | three different conventions (aarch64: ≤8 words in `x0..x7`, else sret) |
| C ABI (`extern`, SysV classification) | S | P | P | P | `src/lower/abi_c.al` is x86-only |
| `@abi(syscall)` | S | **LINK** | **LINK** | T | `lib/std/os.al` passes x86_64 syscall numbers |
| structs, whole-value assign | S | P | P | P | |
| arrays, bounds checks | S | S | S | P | ~40 separate inline bounds-check sites on x86 |
| slices, strings | S | P | P | P | twins: `str` only as a `print` argument; a `Slice(T)` field of `==` is a loud trap on wasm, which loaded only the view's pointer word (#916) |
| pointers, `&`, deref | S | P | P | T | |
| enums, payloads, `@repr` tags | S | P | P | P | twins store a full-word tag, ignore `@repr` width |
| `match` (value, statement, payload binding, ranges) | S | P | P | P | range arms trap on all twins; an arm template unrolled by `comptime for` chains with `else`, so a statement body is no longer swallowed by the trailing `_` (#712) |
| `?` | S | T | T | P | wasm picks the success variant by the names `Some`/`Ok` |
| brands, `T(v)` constructors, `@convert` | S | T | T | T | |
| `size(T)`, `align(T)` | S | T | T | T | |
| `@endian`, `@offset`, `@packed` | S | P | P | P | honoured in a local; across a **by-value** call boundary the twins now trap instead of reading unlevered words (#710) |
| generics / monomorphisation | S | P | P | P | three private monomorphisers |
| comptime `if` / `for` / `match typeinfo` | S | P | P | P | three private folders |
| fn values, lifted lambdas, indirect calls | S | P | P | P | no indirect call (`blr`) on aarch64 |
| overloads, operator functions | S | P | P | P | symbols go through the ONE table `ir::put_symbol_name` (#475) — no glyph reaches GAS or wat2wasm raw; the twins still trap on the aggregate arg/return copy |
| package roots via the emit verbs | S | **LINK** | **LINK** | **ASM** | |
| `asm`, raw `jmp`/`@label`, `@abi(naked)` | S | P | P | – | a target capability by the spec, never portable |

### 2.3.1 How much each backend lowers from the IR, measured

§2.3 reads the **legacy** emitters. The IR path needed its own measurement, and had none: §7.2 says
the per-target census columns "arrive with the selectors", the selectors arrived with slice 1c, and the
columns did not. `scripts/ir_census.sh --targets` closes that — it emits every corpus program through
each backend's own verb and counts the marker that backend's selector writes once per function it takes
from the shared IR. Measured over the corpus of 2 331 programs, on a clean checkout of upstream
`main` (`950a1c41`):

| backend | verb | programs | with ≥1 IR fn | functions from IR | refused by the verb |
|---|---|--:|--:|--:|--:|
| x86_64 | `x86-ir` | 2 331 | 638 | **1 129** | 697 |
| aarch64 | `aarch64` | 2 331 | 790 | **1 739** | 625 |
| riscv64 | `riscv64` | 2 331 | 790 | **1 739** | 625 |
| wasm | `wat` | 2 331 | 666 | **1 207** | 623 |

Three things follow, and the third is the one the deletion rule needs.

**The count is real.** x86_64's two numbers match `scripts/ir_diff.sh`'s independent count exactly
(`with-ir=638`, `ir-fns=1 129`) — that script compares the two x86 paths program by program, and never
looked at markers. Two measurements of different things agreeing on both numbers is the check that
counting the marker counts selections.

**The twins are further along than x86, not behind.** 1 739 functions against x86's 1 129. That is the
shape §7.4 predicts: x86's IR path is a dev verb selected by a conservative predicate, while each twin
selects every function whose records it completes. It is worth knowing before slice 9 flips x86's
default emission and starts deleting: the flip has the most to gain and the most to break, and it is
the only step that owes a seed promotion (§7.4).

**This is the number §7.2 waits for.** That table deletes a backend's private copies of a decision
"when the census allows", and until now there was no census to allow it — the deletion could only be
argued from reading the emitter. Now each backend's count is in the gate and ratcheted
(`scripts/ir_census.targets.baseline`): it may not shrink, a backend at zero fails the gate outright
(a selector that selects nothing is not lowering from the shared IR whatever its file weighs), and the
baseline must name all four backends or it is unusable — a backend missing from a baseline is a backend
nothing holds. A backend's count reaching the builder's `built` is the point where its legacy emitter
has nothing left to emit, and §7.2 may delete it.

**The builder's coverage of the compiler is held too.** The ratchet above holds what each backend
selects from the corpus; it never held what the builder builds of `src/` and `lib/`, so a slice could
send compiler functions back to `NotYet` with the gate green. `scripts/ir_census.src.baseline` holds
those two `built` columns (`src=N`, `lib=N`) under `--gate`: below the floor fails, unless a
`## <set>-coverage-ok: #<issue> — <reason>` line records an honest correction (the same discipline, and
the same refusal of an ack that cites no issue, as the per-backend ratchet). Above the floor passes with
a `NOTE`, so a slice that grows coverage is never blocked; the integrator raises the floor in the
landing (`--ratchet-write` writes both baselines). The gate line prints `src=<built>/<functions>=<P>%`
and `lib=…`, so every gate log shows how far the builder is toward building half of the compiler.

### 2.4 The duplicated decisions

Each row is one decision the language makes once and the compiler makes four times.

| decision | x86_64 | aarch64 / riscv64 | wasm | observed drift |
|---|---|---|---|---|
| width and signedness of an expression | `expr_type_span`, `is_signed_expr`, `is_unsigned_expr`, `infer_local_scalar_type` | `a64_/rv_operand_signed_dep`, `_operand_unsigned`, `_operand_narrow` | `wat_operand_signed_dep`, `wat_bin_init_signed` | #764, #765, #766, #707 |
| signed vs unsigned compare | `is_unsigned_cmp` | `a64_/rv_cmp_unsigned` | `wat_cmp_unsigned` | #766 |
| narrowing after narrow arithmetic | `emit_int_narrow_reg`, `emit_shift_narrow_result` | `a64_/rv_emit_narrow`, `_emit_narrow_trap` (no shift-narrow step) | `wat_narrow_pre/post`, `wat_narrow_trap_check` | `unchecked_narrow_shift_wrap`, MISSING-TRAP |
| checked guard formulae and the `unchecked` scope | `emit_gas` Bin arm, `emit_routed_int_guard`, **and again** `src/lower/leaf_ir.al:260-362` | `emit_a64_arith`, `A64_CHK` / `RV_CHK` | `WAT_CHK`, formulae copied from `lib/base/num.al` | |
| short-circuit `and`/`or` | branches (`src/lower.al` ~16807) | eager `and`/`orr` | eager | #777 |
| slot assignment | `collect_slots` (per binding) | `a64_/rv_local_scan` (per **name**) | `local_slot_scan` (per name) | shadowing shares a slot on the twins |
| monomorphisation | `lower/mono.al` + worklist in `emit_program` | `a64_/rv_inst_add` (≤3 type params, 512 entries) | wasm's own (≤3 leading type params) | `generic call: unresolved type-arg` |
| comptime folds | `lower/ctfold.al` `comptime_cond_eval`, `ct_bound_fold` | `a64_/rv_comp_cond_fold`, `_comp_range_bound` | `wat_comp_cond_fold`, `wat_comp_range_bound` | #672 |
| `match` dispatch, variant-arm expansion | `lower/enum_match.al` `expand_variant_arms`, `emit_enum_match` | `emit_a64_/rv_match_arms` | `emit_wat_match_arms` | #577 shapes |
| `?` success variant | `try_success_disc` | – (traps) | `wat_try_success_disc` (by name) | |
| enum size for generic instances | `enum_inst_words` (shared) | `enum_inst_words` (shared) | calls `enum_max_arity` instead; its `enum_inst_words` import is dead | `generic call: unresolved type-arg` |
| callee choice, overloads, symbol names | `callee_decl_idx`, `overload_resolve_idx`, `emit_generic_label` | first name match, `<module>__<name>` | `$name__<paramtypes>` (written twice inside `wat.al`) | #475, ASSEMBLE |
| aggregate call convention | `fn_returns_sret`, `emit_struct_to_sret`, `abi_c.al` | `a64_ret_struct_words`, `a64_ret_sret_words` | by address, tuples 1..7 words | CRASH rows |
| located refusals of invalid programs | 232 sites in `src/lower.al` | – | – | ACCEPTS 179 rows; REFUSED 20 rows on x86_64 (#1018) |

**What an inventory of this table found, and one row it got wrong.** Every named copy was located by
definition and diffed against its twins (prefix-normalised), not read off this table:

- **row 1 is now partly closed.** `a64_operand_narrow` / `rv_operand_narrow` / `wat_operand_narrow` and
  their `*_local_narrow` wrappers are deleted: byte-identical, every arm already delegating to
  `lower_layout`, identical signatures, no backend state read at all — so §7.2's slice-3 deferral never
  applied to them and they are now the single `lower_layout::operand_narrow`. Its neighbours do have to
  wait, and for named reasons: `*_operand_unsigned` reads the twelve instance-substitution globals
  (slice 6), and `*_emit_narrow` is per-target ISA spelling, which is not a duplicated decision at all.
- **the four `x86 REFUSE / everything else RUNS` rows are one class, and the spec already decides
  them.** `corroboration.sh` shows x86 is the ONLY path that refuses, while x86-ir, aarch64, riscv64 and
  wasm agree on the value read off the source — so these are stopgaps in the legacy emitter, which §7.2
  says move into the builder or sema at slice 9; nothing waits on a language decision. `reject_local_name_two_aggregate_types.al`
  is the sharpest of the four and it is NOT an open question either: `spec/spec/40-declarations.md` says
  a declaration in an inner scope may shadow an outer name and that same-scope redeclaration is what is
  rejected, so a nested declaration followed by an enclosing-scope declaration of a different enum type is
  VALID — the fixture's own header cites exactly this and records that the other three backends answer
  109. The program is valid, x86 refuses it because its slot map keys a frame slot by NAME for the whole
  function (§2.4 row 6), and the fixture asserts the refusal: the name `reject_*` is the corpus manifest's
  authoritative "must refuse" class, so the repository currently encodes the workaround as the requirement.
  Closing it is two steps in one order, not a decision: make x86's slot map per-binding like
  `collect_slots`, then reclassify the fixture to accept. Until the first is done the second would turn
  the gate red, and until both are done this row stays a disagreement with a named cause — which is what
  §3.8's attribution is for.
- **the 19 are not one class, and the class matters more than the count — measured per name.** Each is
  now classified A/B/C in `scripts/copy_lift.private.baseline`, because "delete the copy" is safe for two
  of them and a behaviour change for one:
  * **A — 2 names, 187 call sites, deletable today.** `decl_at` (`lower.al:13328`) and `decl_get`
    (`lower.al:13330`) have a `pub` definition in `lower_ctx.al:33/:34` whose executable code is identical
    — differing by the `pub` keyword and a `;` alone. The shared decision already exists and the emitter
    keeps its own copy anyway: this is criterion 2 in its purest form, and repointing is mechanical.
  * **B — 16 names, 53 call sites.** Duplicated only across PRIVATE module copies (`lower.al` ↔
    `driver.al`/`sema.al`/`parser.al`/`cli.al`/`lower_layout.al`), no `pub` home exists. Two steps: lift
    one to `lower_ctx`, then delete the rest; the lift is the reviewed part. Naming a private twin as the
    target would send the next agent to a call that does not compile, so the detector prefers a `pub` home.
  * **C — 1 name, 257 call sites, NOT deletable by repointing.** `streq`: the `pub` version in
    `lower_ctx.al:41` has NO length-first fast reject that `lower.al:290` and `driver.al:62` both carry.
    Two implementations of one signature. **Checked, not assumed benign:** emitting the shape and reading
    the GAS shows `cmpq %rcx, %rsi; jne` before any byte compare — `==` on `str` compares length first,
    so the fast reject is redundant at the machine level and the two are equivalent. It is a source-level
    optimization, not a semantic difference; repointing is therefore safe on VALUE, which is exactly the
    thing that had to be established before touching 257 call sites.
  A stale comment is recorded here so it stops misleading: `lower.al:293-294` says the pointer arithmetic
  "route[s] through `rt::addr`, not a checked integer `+` (I11 / CG-8)", while the two lines below it use
  plain `src + a_s` — and `lower_ctx.al:39-40` says plain `+` is intentional for the same reason. Both
  use `+`; the comment contradicts its own code.
- **why the deletion is NOT attempted on this machine.** `alatyr check package.al` does not terminate in
  120 s under Rosetta, and `alatyr check src/lower.al` cannot check a module standalone (`invalid at line
  206`, it needs the package context). So a 187-call-site edit to `lower.al` cannot be compiled here at
  all, and an unverifiable refactor of the emitter is precisely the silently-wrong result this goal
  forbids. Class A is staged as the first deletion PR for a native x86_64 machine, with the repoint
  targets named in the baseline.
- **an instrument bug found while doing this, and what it invalidated.** `parse()` ended a definition at
  `depth == 0 and j > i`, so a ONE-LINE definition never terminated on its own line: the scan ran past it
  and swallowed every following definition until some accidental depth-0 — `lower_ctx.al:33 decl_at` came
  back with `pub decl_get := fn(...)` inside its body. Text that is not the body both invents duplicates
  and hides real ones, so every verdict downstream was unfounded. Fixed to `j >= i`, with two planted
  self-test checks; the count held at 19 across the fix, which is the reassuring answer, not the expected
  one. `copy_lift.py --self-test` now runs **30 checks, 0 failed**, and `--private-copies --write-baseline`
  regenerates the committed baseline BYTE-IDENTICALLY (grouped by class, so a baseline diff means the tree
  changed, not the sort).
- **CORRECTION to the bullet below it, same day: the twins do not refuse at the span scan, so lifting
  it is NEUTRAL for them — measured off the emitted text, not inferred.** Emitting the §7.2 fixtures with
  the main build (`alatyr aarch64|riscv64|wat test/slice_variadic_enum_elem.al`, stdout captured) shows the
  refusal site is the for-in lowering, a different decision: `ebreak # for-in over an unsupported iterable`
  in both aarch64 and riscv64, `(unreachable) (; unsupported for-in-iterable ;)` in wasm. So the bullet
  below is wrong in its mechanism and in the ordering it prescribes: giving the shared scan the variadic
  branch does NOT turn these refusals into answers, and the fixture reclassification therefore does NOT
  belong in the same PR as the lift — it waits, as §7.2 already says, for the `for`-in iterable support
  (slice 6, "for-in 33 rows"). What the lift changes on the twins is only what they answer WHERE THEY
  ALREADY ANSWER, which is the constraint the band note at `lower_ctx.al:528` meant and could not state.
  The bound is safe and this was checked rather than assumed: x86 sets `LOWER_SRC_N = src_n` at
  `lower.al:30318`, and every x86 emit site is preceded by a publish of the SAME buffer length into
  `ast::set_src_extent` (`driver.al:2863`→`:2917`, `:2974`→`:3012`, `:3066`→`:3099`, `:5138`→`:5605`),
  so `LOWER_SRC_N == ast::src_extent()` wherever the lifted scan would run.
- **criterion 2 was unENFORCED, and now it is: `copy_lift.py` found only the copies someone had already
  named.** Measured on this tree before the fix: pasting `driver::streq` verbatim into `lower.al` under
  the fresh name `x86_private_streq` left `--gate` at **rc=0 with zero mentions of it** — `FAMILIES` is a
  name list, so an unlisted copy walks through the check that exists to stop it. A census that knows only
  the duplicates already listed does not hold "the private copies are gone"; this is the recurring class the
  whole exercise is about, enforced by a list of names instead of by shape. Fixed by `private_exact()`,
  which matches an emitter function against shared code by normalized SIGNATURE and BODY, name-agnostic,
  plus `scripts/copy_lift.private.baseline` as the merge-base snapshot and a `## copy-ok: #<issue> — <why>`
  marker for a copy that genuinely cannot move yet. Evidence, in order: the planted copy above now returns
  **rc=1 naming `lower.al:30956 x86_private_streq duplicates driver.al:62`**; the self-test runs 28 checks
  and 0 fail, including a non-vacuity control (the same tree passes once every copy is in the baseline) and
  a refusal of a marker that cites no issue; and the clean tree holds at `liftable=0 baseline 0` unchanged.
  **The measurement it made possible: `lower.al` carries 19 EXACT copies of decisions shared code already
  makes** (`streq`≡`driver.al:62`, `_lnhash`≡`lower_layout.al:410`, `is_int_scalar_type`≡`sema.al:5716`,
  `guard_expr_is_num`≡`parser.al:2789`, and 15 more, all listed in the baseline by name so a removal is
  auditable and a swap is not). None is forced by layering, which was the obvious defence and does not
  survive the grep: `lower.al` already references `driver::` (2 sites), `cli::` (1), `sema::` (5),
  `parser::` (3), `lower_layout::` (81), `lower_ctx::` (1), `ast::` (25) — every module holding one of the
  19 originals is already imported by the file holding its copy, so each is one call from deletion. Near-
  matches were measured too and deliberately NOT refused: at a Jaccard floor of 0.6 over same-signature
  pairs the tree yields **1068** hits, which is noise; refusing them would teach the next agent to lower
  the floor or delete the check. Exact equality is the line that can be held, and it costs nothing to hold
  at 19. `idiom_gate.sh` stays the reporting-only duplicate-decision detector AGENTS.md makes it — this
  refuses one narrow shape it cannot see, and does not duplicate its remit.

- **CORRECTION, measured: the number above is 19 and the true number on `main` is 27.** The census that
  produced 19 matched candidate pairs on `_norm_body`, which **keeps `pub`**. A shared home is normally
  `pub` — that is why it is callable — while the emitter's copy is private, so the commonest shape of a
  new private copy was invisible to the check, in neither EXACT nor SUPERSET. Found by doing the thing
  the catalog now documents: planting a private duplicate of `pub lower_ctx::streq` with the documented
  `## copy-ok:` marker. The detector answered `new=0`, and the first differing byte between the two
  normalized bodies was the `pub ` at **offset 0**. Matching candidates on `_code` (which strips `pub`
  and `;`, the two spellings `_code` exists to strip) finds **27**, so **8 copies had been invisible**:
  `a64_fn_is_naked`≡`pub fn_is_naked` (`lower_asm.al:56`), `rv_fn_is_naked`≡the same, `ptr_scan_has`≡
  `pub slice_scan_has` (`lower_ctx.al:548`), `ptr_scan_ws`, `expr_is_zero`≡`pub ex_is_zero_lit`
  (`lower_layout.al:3835`), `tuple_standard_byte_bytes`, `param_tuple_open`, `comptime_num_kind_of_name`.
  Three were read side by side against their homes and are genuine, not noise. Consequence for the open
  slices: #1110–#1116 delete **12** names, so the honest residual after all of them is **15**, not 7 —
  and 8 of those 15 are new work nobody had listed. The baseline is regenerated to all 27 so the gate
  holds the true count and refuses a 28th; two self-test checks now pin the hole (32 checks, 0 failed
  with the fix, and **both new checks FAIL when it is reverted** — the control was run, not assumed).
  This is the same lesson as §2.4.1 one step earlier: an instrument that cannot see the commonest case
  does not under-report a number, it licenses the copies it cannot see.
- **the x86 variadic branch is not incidental, and merging it is a behaviour change on three backends —
  measured, so the next slice can be ordered.** The band note at `lower_ctx.al:528` says the open work is
  "giving this scan the variadic branch without changing what the three twins answer today". Read as a
  promise that nothing changes, that is unmeasurable and wrong; read as "do not change what the twins
  answer WHEN THEY ANSWER", it is the right constraint. The measurement settles which it means:
  `scripts/corpus.manifest` shows x86_64 the ONLY backend that implements §7.2 slice-variadic with a
  non-scalar element — `test/slice_variadic_enum_elem.al` x86_64 `run 42` (the fixture's own expected
  value, `esum(Sh.Sq(20), Sh.Tri(11)) = 20 + 22 = 42`) against aarch64 and riscv64 `run 133`
  (= 128 + SIGTRAP, the `ebreak`/`brk #0` refusal) and wasm `run 134`; `test/signedness_slice_variadic.al`
  likewise (x86 `run 42`, twins TRAP, wasm `assemble 1`). The reading of these numbers given here first —
  "the twins answer nothing, so the merge turns a refusal into an answer and lowers the TRAP mass" — was
  WRONG about where they refuse, and is corrected by the bullet above: they trap at the for-in lowering,
  which the span scan does not touch. What the numbers still establish is the SCOPE: x86_64 is today the
  only backend that carries §7.2 slice-variadic with a non-scalar element, and the span scan is one of the
  decisions standing in the way of the twins getting it. Scope, counted: **29 corpus sites carry
  the `name : ...T` annotation form** (27 in `test/*.al`, 2 in `lib/`), of which six are dedicated
  §7.2 fixtures (`slice_variadic{,_fixed,_float,_enum8,_enum_elem}.al`, `signedness_slice_variadic.al`).
  What the merge must preserve is the {0,0} answer for a BARE `...` (the §7.1 comptime variadic, no element
  type) — x86's copy already returns {0,0} there (`lower.al:6301`, `if ve == vs`), so the branch is
  additive on exactly the shapes the twins refuse. Plumbing is already in place and adds no state:
  `lower_ctx.al` publishes `pub slice_scan_has` (:548) and `pub slice_scan_ws` (:555), byte-identical to
  x86's `ptr_scan_has`/`ptr_scan_ws` (`lower.al:12514`, `:12519`), and the bound comes from
  `ast::src_extent()` rather than a per-target global. So the lift is: add the variadic branch to
  `lower_ctx::slice_elem_span`, delete x86's copy and its two helpers, repoint the four shared callers that
  already reach into the emitter (`lower/place.al:237`, `:1230`, `lower/leaf_ir.al:1231`, `:1790`) — and land
  the six fixtures' reclassification in the same PR, since a fixture that asserts a trap while the backend
  now answers 42 is the gate going red for the right reason.
- **#1108 does not block any of this.** Re-measured on the main build from a clean directory (the earlier
  "hang" was two harness defects, recorded in `.worktrees/e2e-crash/target/1108-correction.md`: a
  `docker inspect` false-pass race, and a self-host path entered because the diagnostic binary sat in
  `target/debug/`): `alatyr` at `99476a5` returns rc=0 for BOTH `ir` and `check` on all eleven repro
  programs. The repo's own gate scripts never inspect container state — the race was the scratch harness's
  alone. Nothing here is a compiler defect, so slice 9 waits on the gate and the seed promotion, not on it.
- **row 11 was wrong as written.** `enum_inst_words` has ONE definition (`src/lower_layout.al`), imported
  by all three twins; there is no copy to delete. wasm's real gap is that it calls `enum_max_arity`
  instead, leaving its `enum_inst_words` import dead — a call-site fix, not a deletion.
- **two live divergences the table hides by treating a family as one row.** `a64_local_scan` descends
  into `Stmt::CompFor` and scans its body; `rv_local_scan` stops there — a twin that silently misses
  declarations in a comptime-for. And `a64_emit_bl_target`'s not-found fallback pushes the callee span
  VERBATIM, bypassing `ir::put_symbol_name`, where riscv64 routes the same fallback through the table:
  a #475-class hole, one line wide. Both belong in the drift column, not in a footnote.
- **what can be deleted NOW is answered by a closure, not by reading bodies.** `scripts/copy_lift.py`
  lifts a family only if all three copies exist, are identical after prefix normalisation (lowercase call
  prefix AND uppercase global prefix — a family differing only in its own backend's global is one shape
  blocked BY that global, not "bodies differ"), read no `A64_*`/`RV_*`/`WAT_*` global, and call no
  backend-local function anywhere in its **transitive closure**. The closure is the whole point: a copy
  that calls `a64_local_arrty_span` is two decisions, and lifting it would leave a "shared" copy answering
  from a different place per target — the bug class this exercise removes, reintroduced by the removal.
  Measured on main `fdc40f6`: **24 families reported — 4 liftable (183 lines of definition), 20 blocked**,
  each blocker named: `*_operand_unsigned` and the span chain (`*_local_arrty_span`, `*_slice_elem_span`,
  `*_ann_span`) block `index_elem_unsigned`, `unchecked_init_unsigned` and `hole_index_signed`; `*_inst_add`
  is blocked by its own instance-table globals (`WAT_INST_TL3`, `WAT_INST_TS3`, `WAT_INST_TL`); `local_scan`
  and `emit_narrow` are not even triples (wasm's differ in NAME, `local_slot_scan`, `wat_narrow_pre/post`, so
  they are different decisions wearing a family's clothes).
- **the span chain is a plumbing duplicate, and threading it is the wrong fix — measured.** The span
  cluster (`*_slice_elem_span`, `*_slice_scan_has`, `*_slice_scan_ws`, and then `*_slice_param_elem_span`)
  was three byte-identical algorithms plus three globals holding **one** value: all three twins are called
  from one driver site (`driver.al:6780`, `:6789`, `:6799`) with the same `strbuf::buf_len(bld)`. The
  reflex is to thread the bound instead of sharing it. Computed **on `main`, where the three copies still
  existed** — the tree the decision was made against, and the only tree the number means: after this branch
  deletes two of the three seeds the same walk answers 96, which is not a contradiction but a different
  tree. With this gate's own brace-balanced parse and its own `callees()`, the **caller** closure of the
  three `*_slice_elem_span` is **230 functions**, **seven caller levels** above the scan (eight functions
  counting the scan itself — the count is edges from the seed, so state it that way rather than arguing
  about "deep"), of which **three** carry `src_n`. So threading is a 230-signature change that cannot be
  verified on a host that cannot run the seed, which is precisely how a silently wrong result lands. The fix was to share: the bound already exists as `ast::AST_SRC_N`,
  published by the driver with that same expression at six pipeline sites (`ast::set_src_extent`: `:2974`,
  `:3066`, `:5126`, `:6605`, `:7003`, `:7333`; two more publish `src.len`, at `:2863` and `:7739`) and
  read by six bounded scans already in `ast.al` (`:77`, `:107`, `:143`, `:193`, `:214`, `:221`). The
  duplicated decision was never the number — it was the plumbing around a number the shared module already
  held. Each twin publishes the extent at its own entry, exactly where its `*_SRC_N` was set, so the bound
  stays correct **by construction for any caller** rather than correct only for the driver's one site.
  `#1064` plus its follow-up deleted two families, took the census from 18 to **16** with `LIFTABLE=0`,
  and netted **−69 lines** while adding **no state**. Two lessons, both general: a family blocked by a
  global is blocked by plumbing, not by a decision, so look for the shared fact before you thread a
  parameter; and when a census ratchet says `LIFTABLE`, take it — the second half of this slice was decided
  by `liftable=0`, not by judgement, which is what a ratchet is for.
- **and the census cannot see the fourth copy, so "closed" is not "gone".** x86_64 was **not** covered by
  the above. `lower.al:6273` holds its own copy of the same scan, named `slice_ann_elem_span` since
  #1077 renamed it — before that it shared the bare name `slice_param_elem_span` with the
  parameter-list walker at `lower_ctx.al:582`, two different functions answering to one name
  (same `(src, s, n)` shape as the shared `slice_elem_span`) and it is **not identical**: it carries a
  variadic branch that recovers the element type of `name : ...T` and returns its span where the shared scan
  answers {0,0}. Its helpers `ptr_scan_has` (`lower.al:12496`) and `ptr_scan_ws` (`lower.al:12501`) **are**
  byte-identical to the shared `slice_scan_has` / `slice_scan_ws`. `copy_lift.py` reports these families
  closed anyway: `BACKENDS` excludes `lower.al`, and `if shared: continue` fires because *some* definition of
  the bare name exists. A census that calls a family closed because a name resolves somewhere is not a census
  of copies — read this bullet, not the census line. The figures above are this branch's; the `fdc40f6`
  snapshot two bullets below (24 reported, 4 liftable, 20 blocked) is that revision's, and "the twenty" there
  means those twenty.

- **the blocked set contains a ring, and the ring is why a per-family answer is the wrong question.** Five of
  the twenty — `operand_narrow`, `operand_signed`, `operand_signed_dep`, `shift_call_signed`,
  `bin_init_signed` — are blocked by *each other*: `operand_signed` calls `operand_signed_dep`, which calls
  `bin_init_signed`, which calls `shift_call_signed`, which calls back. Every one of them bottoms out in a
  backend-local callee that happens to be another member of the same signedness decision, so no single family
  can ever be lifted alone and the census would report them blocked forever. They move as one unit or not at
  all — which is what `slice/signed-band-one-copy` does: it puts the whole mutually-recursive set into
  `lower_layout`, where the closure closes over shared code instead of over three targets. Measured there:
  **0 liftable, 15 blocked** — nine families gone from the report (the four mechanically liftable plus those
  five), none added, and `bytecmp.sh` over the whole corpus × five verbs reports `same=9590 byte-diff=0`,
  so the unit that moved is proven to emit the same bytes. A tool that answers "can THIS family be lifted"
  is not yet a tool that answers "which copies can go away"; the ring is the difference, and it was invisible
  until the closure was walked.
  The gate holds `liftable=0` and has teeth: run against main it exits 1 naming all four (`DELETE IT`), run
  against the slice branch it exits 0.
  A first pass at this question, done by hand, picked four families and called three of them liftable when
  they were not, because it checked identity and globals but not callees — the four it happened to pick were
  not the four the closure finds. That is recorded here because it is the same failure as §3.8's dirty-tree
  number: a verdict taken from one property of a thing, when the thing has several.
  What moved in numbers: the narrowness half is 63 lines of three emitters into one
  `lower_layout::operand_narrow`, and the signedness proof band is 270 lines into 90 in
  `lower_layout` — the whole mutually-recursive set, because a member lifted alone would still answer
  from a backend-local twin. `scripts/fixpoint.sh` on the result: seed == Stage1 == Stage2.
- the selectors themselves are clean: `src/{lower,aarch64,riscv64,wat}/isel.al` contain zero `Expr::`
  and `Stmt::` references, so every shape query in this table is legacy-emitter-only — which is what
  makes slice 9's deletion the whole story rather than a partial one.

`scripts/idiom_gate.sh` sees part of this — its baseline carries SCAN/TABLE clusters for
`emit_a64_expr`/`emit_rv_expr`/`emit_wat_expr`, `emit_*_fn`, `*_comp_range_bound`, `*_ann_span`, the
export-name cluster and the digit cluster — but it cannot see the `*_operand_signed` / `*_narrow_trap`
triplets: they share too few literals to score. The duplication the IR removes is larger than the gate
can measure.

### 2.4.1 `decl_at` lifted out of `lower.al` — measured, native (slice 9 work)

The first private copy was actually deleted and **built natively on x86_64**, not argued about.

- The local `decl_at` in `lower.al` (was `lower.al:13328`) is deleted; its **96** call sites
  now call `lower_ctx::decl_at`. Stage1 builds clean: `seed/alatyr build package.al` →
  `EXIT=0`, artifact `target/debug/alatyr` (6 110 128 B), profile=debug, x86_64-linux-gnu-elf.
- **Emission delta, complete accounting** (`diff <(sort gas_base) <(sort gas_edit)`): added
  **113** lines, *all* of them call-target renames (95 → `lower_ctx__decl_at__Decl`,
  18 → `sema__decl_at__Decl`); removed **136** = those same 113 renames **+ 23 lines that are
  exactly one function body** (`.globl`, the `lower__decl_at__Decl:` label, prologue,
  callee-saved spills, `ret`). Nothing else changed in 1.6 M lines of GAS. That is the proof
  the refactor is behaviour-preserving at machine level, not an assertion about it.
- Why retargeting to *either* home is safe: **all seven `decl_at` definitions in the tree are
  textually identical** — `return unchecked bitcast(ptr(T), h)` (`fmt.al:48`, `iface.al:144`,
  `driver.al:52`, `lower_layout.al:125`, `lower_ctx.al:33`, `lower.al:13328`, `sema.al:829`).
  So the 18 sites that resolved to `sema__…` rather than `lower_ctx__…` are equivalent by source.
- **Correction to an earlier claim in this section:** `decl_at` carries **no bounds check** — it
  is an unchecked handle cast in every module. What was said above about a bounds-checked shared
  accessor being "strictly safer" applies to `decl_get`, not to `decl_at`.
- **`decl_get` IS deletable — the earlier "not deletable" verdict here was wrong, and the
  reason is worth keeping.** Repointing `lower.al`'s local `decl_get` to `lower_ctx::decl_get`
  and deleting it failed with `alatyr: check: invalid at line 2515 in lower__assign`. The cause
  was **not** anything invisible: `lower.al`'s copy had **17 remaining callers in its own child
  modules** (`src/lower/*.al`: ir.al 5, fnval.al 4, assign.al 2, ctfold.al 2, mono.al 2,
  collect_slots.al 1, decl_index.al 1), which resolve the **bare** name `decl_get` to the parent
  module's definition. A census of `lower.al` alone — which is what was done first — cannot see
  them; the count of unqualified mentions in `lower.al` was 0 and that number meant nothing.
  Repointing those 17 sites to `lower_ctx::decl_get` and deleting the copy builds clean
  (`EXIT=0`, Stage1 6 110 088 B).
- **How the consumers were found, since the diagnostic was useless:** the GAS of a build with
  the copy still present showed `call lower__decl_get` **17** times while `lower.al` source had
  no bare calls left; the enclosing labels were `lower__leaf_ir__…`, `lower__fnval__…`,
  `lower__mono__…` — child modules of `lower`. GAS, not the error message, located the dependency.
- **Defect filed for the diagnostic (see the issue linked below).** `check` reported neither the
  missing symbol nor the file that referenced it, and its line number is **not source-relative**:
  prepending 11 blank lines to `lower.al` left the report at `line 2515` unchanged, and renaming
  the definition (same position, same line count) reproduced the identical message. A refusal that
  names nothing makes this bug class expressible — de-duplicating a shared accessor looks like an
  unexplained regression, so nobody attempts it.
- **GAS accounting caveat, stated rather than glossed:** once a function definition is deleted,
  label allocation shifts across the whole emission — `b8 → b10` differs in **73 122 added /
  73 155 removed** lines, almost all `jmp .L…` renumbering. So the "complete accounting" claim
  made above for `decl_at` holds only for a change that does not remove a definition; here the
  checkable invariants are `call lower__decl_get` = **0**, `call lower__decl_at__Decl` = **0**,
  no definition of either symbol emitted, and the retarget counts balanced (**107 removed /
  107 added** to `lower_ctx__decl_get`). The real proof is the fixpoint and the gate, not a
  hand-read GAS diff.

- **Process lesson:** a copy being textually identical is *necessary, not sufficient*. Only a
  build decides deletability. Two of the three class-A names were misclassified by the detector,
  and both errors would have survived any review that read the source and a GAS diff summary
  without compiling.

### 2.5 What `src/lower/leaf_ir.al` models, and what it bypasses

`src/lower/leaf_ir.al` (1 789 lines) with `src/regalloc.al` is an **x86-only machine IR**, not a semantic
one:

- **Representation.** Parallel fixed-size arrays of at most 64 instructions, 32 virtual registers and 16
  labels. Operand kinds: immediate, physical register, virtual register, symbol, frame slot. The op set
  is x86's: `mov add sub imul cmp mul call ret jmp jcc label udiv idiv ud2 load and or xor shl shr sar
  lea` plus three *barriers*. Flags-based condition codes (`jno`, `jnc`). No blocks, no SSA, no types:
  every value is a 64-bit word, and signedness and checked-ness are decided while lowering and baked into
  which opcode is emitted.
- **Eligibility.** `is_scalar_leaf_shape` (ir.al:1666-1789) accepts only non-generic, non-overloaded,
  non-exported functions of ≤6 parameters of the native 64-bit scalar types (`u64 usize i64 isize bool`),
  with no narrowing, no `match`, `loop`, `break`/`continue`, `if` expression, aggregate literal, index,
  deref, `?`, float, lambda or comptime, and within a size budget. It re-walks everything its lowering
  will do, as a predicate — the same decisions, twice.
- **Bypass.** Anything else inside an accepted function becomes a *barrier*: modelled scalars are stored
  back to their frame slots, the statement or expression is printed by the text emitter
  (`emit_gas`/`emit_stmts`), and the IR resumes. That barrier mechanism is the useful precedent for the
  migration below.
- **Verification.** None beyond "no vreg leaked" and capacity panics. No counters: how many functions it
  takes is unmeasured; `ALATYR_RA=0` (read from `/proc/self/environ`) turns it off.

What carries over: the linear-scan allocator and the renderer become the back half of the x86 selector.
What does not: the op set (x86-shaped), the fixed capacities, and the predicate-plus-lowering pair.

### 2.6 Found while measuring

- **#777** — `and`/`or` do not short-circuit on aarch64, riscv64 and wasm. `t or bump()` answers 43
  where x86_64 answers 42; `i < 2 and a[i] > 0` traps on the twins. No corpus fixture has that shape, so
  every manifest row agrees.
- **#778** — `f64 % f64` passes `check` and answers a wrong value on all four backends (decision needed:
  reject or define).

---

## 3. The IR

### 3.1 Where it sits

```
parse → sema (records types) → comptime/`when` fold for THE target → mono worklist → DCE
      → IR build (one per function instance) → IR verify → per-target instruction selection → text
```

Everything up to "IR build" is **one** front half, run identically for every target; the only input that
differs is the target (so `when target.arch == …` and `comptime if` fold against the real target, not
against x86). The IR builder is the single place where a language construct becomes machine-level
meaning. After it, nothing may consult the AST, the source text or a type span: a selector sees only
the IR.

The IR is **private to the compiler** (spec `90-codegen.md` §1.2): no surface exposes it to programs.
A dev verb that prints it for fixtures is proposed in §8 (D5).

### 3.2 Types

IR types are **kernel** types. Brands, named types, aliases and generic parameters are erased before
the IR exists (`lower_layout::brand_underlying`, `alias_rhs`, the mono substitution); the verifier
refuses any other type.

| IR type | meaning |
|---|---|
| `i8 i16 i32 i64` | integers of that width, **with their signedness recorded on the value** (`s`/`u`) |
| `bool` | 0 or 1 |
| `ptr` | a machine address (64-bit on the three register targets; see §6 for wasm) |
| `f32 f64` | IEEE floats |

Aggregates (structs, arrays, enums, tuples, slices, `str`) are **never IR values**. They live in memory —
a frame object, a global, or behind a pointer — and the IR manipulates their addresses. Their layout
(size, alignment, field and payload offsets, tag width and values, `@endian`, `@offset`, `@packed`,
`@repr`) comes from `lower_layout`, once, at build time, and appears in the IR only as byte offsets,
widths and byte-order flags.

**Canonical form.** Every integer value is held as a 64-bit word. A value of a narrow type (`i8`…`i32`)
is always *canonical*: sign-extended from its width if signed, zero-extended if unsigned. The builder
restores canonical form after every operation that can break it by an explicit `ext` (wrapping) or
`fit` (checked) — so **narrowing is an IR operation, never a selector's afterthought**. This one rule
removes the whole "narrow result not narrowed on the twins" class.

**Signedness on the value, and on every op that depends on it.** Division, remainder, right shift,
ordering compares, overflow checks, extension and int↔float conversion each spell `s` or `u`. The
builder picks it from the operand's kernel type; the verifier checks that it agrees (§5, V4). No
selector ever infers signedness, and there is no "unknown" default to drift.

### 3.3 Values, variables and frame objects

- **Virtual registers** (`%n`) hold scalar values. They are *variables*, not SSA: a vreg may be assigned
  more than once, which keeps the builder simple and avoids φ-nodes across structured regions. Each
  source binding gets its own vreg (shadowing never shares one).
- **Frame objects** (`$k`) are per-function memory with a size and alignment: aggregate locals,
  address-taken scalars, spill-proof temporaries, sret buffers. `addr $k` yields their address.
- **Globals and rodata** are symbols with a layout; `addr @sym` yields their address.
  A `str` literal's bytes are one more such symbol: the builder decodes the literal's escapes once into
  the program's literal table, and `addr @str<k>` names entry `k` (#1576). Each selector places those
  bytes read-only — x86_64, aarch64 and riscv64 in `.rodata` under a label of the selected function,
  wasm as a `(data …)` segment in the slab the legacy emitter keeps for the literal's label. A literal
  holding `\u{…}` or an escape Grammar §2.4 does not list is refused at the literal, because the parser
  decodes such an escape as the byte after the backslash (#1676).

**Aggregate temporaries are frame objects, one per use, never a shared pool.** Every aggregate value
the program creates without naming it gets **its own** frame object, sized from `lower_layout` when
the IR is built: a constructor in argument position, a call's aggregate result (the sret buffer), a
`match` scrutinee that is a call, a returned `Result(S, E)` staged before dispatch. A temporary lives
for the statement that creates it; a nested constructor inside another constructor's argument is a
**different** object, built before the outer one reads it. Today's emitters use shared staging areas
instead — wasm's single `$__tmp` block, the twins' aggregate staging, x86's "aggregate-value call-arg
temp pool" and fixed-size scratch — and three open defects are exactly that:

- **#769** — `g(S(a = 42, b = g(S(a = 7, b = 9))))` answers the *inner* constructor on
  aarch64/riscv64/wasm (and the enum form on wasm): the inner constructor reuses the outer one's
  staging area before the outer call reads it. Distinct frame objects make the overwrite impossible.
- **#771** — x86_64 stages a 3+-word `Result(S, E)` returned into a `match` into scratch that is too
  small, and the excess words land on a neighbouring local. In the IR the staging object's size is the
  layout's size by construction, and verifier rule V6 (every access lies inside its frame object) turns
  any mismatch into a located build error instead of a clobbered local.
- **#772** — x86_64 refuses `g(mk(), g(E.A(1), 42))` with "aggregate-value call-arg temp pool
  overflow": a fixed pool, not a language limit. Frame objects have no pool to overflow.

The frame size is the sum of the objects a function needs (a selector may overlap objects whose
statements do not overlap — that is placement, spec `90-codegen.md` §3.3, never semantics).

### 3.4 Operations

Arithmetic ops carry a **mode**, which is where the checked/unchecked decision lives:

- `wrap` — two's-complement at the type's width (the builder follows it with `ext` for narrow types);
- `chk` — traps (`trap overflow`) when the mathematical result does not fit the type;
- `hw` — the `unchecked` hardware-defined operation (spec `00-overview.md` §4: "dangerous operations
  have **hardware-defined** behavior"); only `/` and `%` have a distinct `hw` meaning, see D1.

| group | ops |
|---|---|
| constants | `const T imm`, `fconst T bits`, `addr @sym`, `addr $k`, `fnaddr f` |
| integer | `add sub mul` ·mode · `div rem` ·`s/u`·mode · `and or xor not neg` · `shl shr` ·`s/u`·mode (a `chk` shift traps on a count ≥ width) · `rotl rotr` |
| width | `ext T←T` (wrap to a narrower type, or widen), `fit T←T` (checked narrow: trap if it does not fit), `trunc` for bool |
| compare | `cmp eq ne lt le gt ge` ·`s/u` → `bool`; `fcmp` → `bool` |
| float | `fadd fsub fmul fdiv`, `fneg`, `itof`·`s/u`, `ftoi`·`s/u`·mode, `fext fdemote`, `bits` (int↔float reinterpret) |
| memory | `load T [a + off]` (width from `T`, extension from its sign), `store T [a + off], v`, `bswap T` (for `@endian(big)`), `copy dst, src, n, align`, `zero dst, n` |
| address | `gep a, idx, stride` (no check), `bound idx, len` (`trap bounds` if `idx ≥ len`) |
| calls | `call f(args) → rets`, `call_ind v(args) → rets`, `call_c f(args)` (foreign ABI), `syscall nr, args → ret` |
| control | `block L { … }`, `loop L { … }`, `if c { … } else { … }`, `br L`, `br_if c L`, `switch v [k → L…] default L`, `ret [v]`, `trap kind`, `trap_if c kind` |

`switch` is the `match` dispatch primitive: the selector may lower it to a compare chain, a jump table,
or wasm's `br_table`, but its semantics (source order, first match wins, `default`) are fixed here.

### 3.5 Control flow is structured

Alatyr's portable control flow is structured (spec `60-control-flow.md`, "Backend scope (CG-4): the
**structured** kind below is portable across all backends"), and wasm requires it. So the IR keeps it:
`block`, `loop` and `if` are nested regions; `br L` leaves the enclosing `block L` or restarts the
enclosing `loop L`; labeled `break`/`continue` are `br` to the region the parser already resolved by
depth. Register targets lower regions to labels and jumps trivially; wasm maps them one to one.
Nothing needs a relooper.

Raw transfer (`jmp`, `@label`), `asm` and `@abi(naked)` are a **target capability** by the spec and are
not portable — "on a structured/VM backend … they are a compile error" (same passage); the IR does not
model them (§4, last row).

### 3.6 Traps

Every trap names a **kind** and carries the **source span** of the construct that owns it:

`overflow` · `div_zero` · `div_overflow` · `shift_range` · `narrow` · `bounds` · `match_no_arm` ·
`unwrap` · `require` · `panic`

The kind is what makes a trap located: the selector emits the target's trap instruction (`ud2`,
`brk #0`, `ebreak`, `unreachable`) with the kind and location as the adjacent comment, so
`xbackend_diff.sh --sites` stops having to borrow causes between backends.

### 3.7 Calls and the Alatyr convention

The builder decides, once, how an Alatyr-to-Alatyr call passes its values; the selector only maps the
IR signature onto registers or wasm params:

- scalars by value;
- an `in` aggregate argument (a struct, an enum, a fixed array) by the address of a caller-owned copy
  (the spec's documented byte-copy, Functions §4.1); an `out` / `in out` one by the address of the
  caller's place itself. A fixed array's direction is `ast::param_array_by_place` (#1632);
- a scalar `out` / `in out` argument by the address of the caller's place too (#1962;
  `lower_layout::param_place_scalar`). The callee binds the name to that address (`BdMemRef`): each read
  is a `load` through it at the type's own width, each write a `store` of the place's whole word (a
  narrow integer extended, a `bool` into a zeroed word, `ib_store_slot`), because every legacy caller
  passes a whole-word place and every legacy reader loads it whole. Nothing is cached or written back
  at exit: another name may reach the same place during the call (Memory §5.7). The legacy wasm caller
  passes the value instead (#1692), so wasm keeps such a function legacy (`ir::fn_place_scalar`);
- an aggregate result of **one to eight words** in the result registers (`x0..x7` on aarch64,
  `a0..a7` on riscv64): the IR result is the `ptr` to the value and `ret_words` — recorded once by the
  builder, never recomputed by a backend — tells the selector how many words to read through it. The
  ceiling is the register-return set, and it is a decision, not an accident: it was widened from two
  words to eight by the owner on #1026, after measuring that the selectors already emitted eight
  (`sa_agg_ret` / `sr_agg_ret`: `if w == 0 or w > 8`) while the builder refused past two, leaving
  **1022 refusals** in the family `signature: aggregate result wider than two words`. The golden
  `ig_notyet`, which pinned the refusal, moved with it. That family was one label for every reason
  the builder answered "no word count" (#1033), and only one of them was width: `ib_agg_ret` now names
  each cause as its own `CSigResult*` construct. A struct result is refused (not for its width, a
  struct since #1813 and an enum since #2192) with no fields, byte-layout, generic,
  or by the first field the convention cannot take: a fixed array, a sub-word scalar, a brand or alias
  of a scalar (the field test reads scalar names only), a float, or a type that is no scalar at all (a
  struct, an enum, a view). Any other result is refused as what it is: a view the builder cannot type, a
  fixed array (the parser records `[T; N]` by its `[` head), an enum or generic enum instance the
  register tier cannot lay out, a tuple, a scalar reached only through a type alias, a float, a function
  type, `Never`, and last a type that names nothing the builder resolves there. Only the label moves:
  every one of these was refused before, and still is.
  Since IR-41 (#1786) a struct result takes the fields the legacy emitters already return word by word:
  a sub-word scalar or `bool` (the field owns a whole word; before `ret` the builder rewrites each such
  word in canonical form — sign-extended, or zero-extended — because the legacy x86_64 and aarch64
  readers load the whole word, the IR-37 rule), a fixed array of word scalars, a nested struct that is
  itself word-stored and passes the same test, and a non-generic, unfolded enum whose components are
  all scalars and whose size is whole words. `ib_ret_field_words` sums the words and the builder then
  checks the sum against `struct_words`, the byte size and each field's own offset (`8 × words before
  it`), so a layout the words do not describe exactly is refused as `fields are not laid out word after
  word` rather than guessed. Still refused, each by its own label: a struct field that is not
  word-stored (`CSigResultChildLayout`: the legacy x86_64 writer packs a byte-tier child into one word
  while its reader takes a word per field), an enum field that is folded or holds an aggregate
  (`CSigResultEnumField`), an array of arrays or of non-word elements, and the cases above. A `str` field is its two words
  `{ptr, len}` and a generic enum field of scalar components (`Option(usize)`) its tag and payload words
  (#2001); both were measured on x86_64 only, so the twins keep such a function legacy. On x86_64
  the register set is the legacy one, `rax, rdx, rcx, r8, r9, r10, r11`: `sx_agg_ret` / `sx_agg_res`
  move one to seven words of a struct result, and from eight words on take the sret convention below,
  where legacy x86_64 returns through the hidden `%rdi` pointer while aarch64 and riscv64 still return
  eight words in registers. An enum result takes the same seven registers on x86_64 (#1992: legacy
  `fn_returns_enum` returns the tag in `%rax` and the payload words in `%rdx`, `%rcx`, … in order,
  the IR's enum words); from eight words on it takes the sret convention below (#2192);
- a struct or enum result **wider than eight words** (#1813, #2192) is built like any other: the IR result is the
  address of its words, `ret_words` their count, and the call's result lands in a caller frame object.
  The hidden pointer is the selector's, never an IR parameter, because the targets disagree on where
  sret starts. x86_64 takes legacy's convention (a struct or an enum of eight words or more, `sx_sret_words`:
  `fn_returns_sret`, `fn_returns_enum_sret`; an enum's tag is word 0, its payload the words after it): the caller passes the frame object's address in `%rdi`, five arguments from `%rsi` on
  and the rest on the stack, the sixth at the lowest address (#2125 slice 3, ABI appendix §3.2: the
  address is the first integer argument); the callee saves `%rdi` below its frame objects, copies the
  result's words through it at `ret` and returns it in `%rax`. aarch64 (`x8`, `a64_ret_struct_words`),
  riscv64 and wasm decline both ends of such a call until their legacy conventions are measured
  (`w > 8` in `sa_agg_ret` / `sr_agg_ret`, `nb > 64` in `*_agg_res`, `sw_fn`);
- the callee symbol — module path, overload suffix, generic instance tag — is computed by the builder,
  once, so all four targets name a function the same way (the ASSEMBLE class and the twins'
  first-name-match go away together);
- `call_c` keeps the Alatyr-level signature and lets the selector apply the **target's** C ABI (SysV
  eightbytes on x86_64, AAPCS64, the RISC-V psABI, wasm's flat params) — the one place a call's shape is
  legitimately per-target;
- `syscall nr, args` is a single op; which trap instruction and registers it uses is per-target, and the
  numbers are the library's concern (D3). The one exception is a `panic`'s `write` and `exit`, which the
  builder makes itself: the two carry the trap kind `TkPanic`, their number operand is x86_64's, and another
  target's selector supplies its own (#2287). A `syscall` the program wrote carries no trap kind.

During the migration an IR-built function and a legacy-emitted function must be able to call each
other, so each selector adopts **its target's existing convention** for every signature class it
supports; the convention is unified only when the last legacy caller of that class is gone.

Where a target's legacy emitter lays a signature class out differently from the shared layout, the class
does not cross on that target: the function and every call to it stay legacy, rather than either side
adopting the other's layout. A generic enum instance whose one-component variant holds a struct or an
enum (`Option(P)`, `Result(u64, E)`, `Option(Option(u64))`, #1033) is one such class. The builder lays
its payload out as the layout authority does (`lower_layout::enum_layout` and `agg_words`, Types §6.2):
the component is a sub-object at the payload offset, a struct one only when `layout_struct_is_word_stored`
holds. The aarch64 and riscv64 legacy emitters size the same enum by variant arity instead
(`1 + enum_max_arity`), two words for `Option(P)` where the layout has three, and legacy wasm traps on
the crossing (both measured). So `ir::sig_pins_legacy` keeps every signature that carries such an
instance on those three targets legacy (`span_is_enum_inst_agg`). On x86_64 an instance of one or two
words crosses in `%rax`/`%rdx`, where both layouts agree; a wider one does not cross there.

A struct with an array or aggregate field is another (IR-39, #1786). On x86_64 it crosses, as a
parameter, an argument or a place through a pointer, when its whole image is the WORD-tier one
`lower_layout::field_byte_place` and `field_words` give (`ib_struct_image_why`). That means every child
is a word scalar, a niche-folded `Option(ptr(T))`, an enum with scalar components, a fixed array of
words or a struct of the same kind, measured against x86_64's legacy readers and writers
(`test/ir39_*.al`). A `str` or `Slice(T)` child is not among them: the builder does not lay out a
struct holding one, so it is refused before this test, under its own label. The twins' legacy
emitters were not proved to share the image: they trap at a field access through a pointer, and
aarch64 and riscv64 store an aggregate pointee as one word (#1727). So a function the builder builds
with such a struct is marked `ir::fn_agg_field`, and the three twin selectors leave it legacy. A
narrow scalar in such a struct is written by the IR at its own width into a zeroed word, which a legacy
whole-word reader takes as canonical only when it is unsigned or a `bool`. So a crossing parameter
refuses a signed one (`CSigParamNestedNarrow`), and any narrow scalar deeper than the top level is
refused everywhere. A struct of scalars alone, each in a word of its own and some narrower than it
(`struct { bytes : u64, signed : bool }`, #2002), crosses under the same rule
(`ib_struct_param_why`); by value, a signed narrow field is admitted too, because the caller passes a copy
whose words it has made canonical (`ib_ret_canon`).

Two more rules hold at every crossing. A scalar payload component is written as the whole word of its
slot, sign-extended when the component is a narrow signed integer (`ib_store_comp`, #1726). The bytes
above it are padding to Types §6.2, but the legacy readers load the slot whole. A float parameter is a
class no selector models: the legacy emitters pass it in a float register, and the selectors take every
parameter from an integer one. So a function with one is refused (`CSigParamFloat`), and so is an
IR-built call that would pass a float argument (#1728).

A call the builder does not build is refused with the cause that stopped it, one `call: …` label per
cause (#1733), so the census ranks them: the callee is generic, an overload set, a built-in, a value
rather than a declaration, a qualified or method form left unresolved, a type's name, a `defer` marker
(the parser's `__defer…` calls, a statement rather than a callee), or nothing; the
argument count differs or exceeds thirty-two (#2394); the callee is an extern; the result is neither a kernel scalar
nor a register-returned aggregate, or is an aggregate of a type the builder does not lay out; an argument
is not a place an `out` / `in out` parameter (scalar or array-shaped) needs, or goes to a parameter whose
type or mode the convention does not pass (an `in` array and a `...T` rest are refused here); or the
call is a scalar conversion to or from a non-integer or with other than one argument, a brand or
`@require`, or a layout query of a bound value or of a type the builder does not lay out. The function
that finds the cause returns it (`ib_callee` answers `CeNo(<cause>)`). A call in aggregate position asks
`ib_callee` once more (`ib_agg_call_why`) for the callee's cause, rather than keeping a copy of its tests. A
call refused for a reason with no such label keeps `expr Call`, and a sema gap at a call keeps
`sema-gap …: expr Call`. The golden `ig_callwhy` pins four labels across five calls: a generic callee
whose type arguments are inferred, more than eight arguments, an extern callee, and an `in` array and a
`...T` rest argument, which share the parameter type-or-mode label. It also builds one generic call
whose type arguments are written (below).

An assignment or declaration the builder does not build is refused the same way (#1758), one `assign: …`
or `declaration: …` label per cause instead of one `stmt Assign` for all of them (`ib_refuse_assign`): a
whole value into an unannotated array local, an `out` / `in out` parameter of a type the builder does
not lay out (one it lays out is built, #1633: the value in its own object, then copied whole through the
caller's address) or that an `in` or by-value parameter of the same function may alias, or an array
parameter; a re-pointed view or `str` local; an address-taken local
narrower than a word; a module binding with no one-word scalar cell, or a name bound to nothing; and,
for a declaration, an annotated aggregate type, an uninitialized local, an array literal, an array or a
view of an element type the builder does not lay out, a floating-point or other non-kernel local, or an
unannotated initializer of no aggregate type the builder lays out — split by the initializer's shape (a
call result, a name, a field, element or pointee, a struct or enum literal, a `?`, an `if` / `match`).
An initializer that is a call to no resolvable function takes the callee's own `call: …` cause
(`ib_callee`), as `ib_agg_call_why` does. A label never holds a comma: the census reads the label up to
the first `, `. The golden `ig_asgwhy` pins two of them, and the built stores.

The alias refusal stands in for #1637. Every legacy caller passes an `in` aggregate argument as its own
place, not as a copy. So with `inc := fn(in out p : P, x : P)`, a legacy `inc(s, s)` would let the
whole store through `p` show through `x`, a silent wrong value where Functions §4.1 makes `x` a copy.
A callee cannot know whether its caller is legacy. So `ib_in_param_may_hold` keeps the store unbuilt
while the function takes an `in` or by-value parameter, or an array of them, that may share storage
with the target in either direction. Its type may hold the target's type: that type itself, or a
struct or enum with a field or variant component that may hold it (`x` passed `s` or `t.pp`). Or the
target's type may hold the parameter's struct or enum type (`inc(q, q.inner)`). A type the walk cannot
resolve counts as one that may. A scalar, a pointer or a view never holds the target, since a write
through `p` showing through a pointer or a view is what those types mean. The legacy emitter then
refuses the function at its entry, located, and its message cites #1637 rather than advising
field-by-field stores, which show through the `in` parameter the same way
(`test/inout_agg_whole_assign_in_alias.al`; the reverse direction is
`test/inout_agg_whole_assign_in_alias_part.al`, refused today by the signature gate before the guard).
The refusal goes when every legacy caller copies an `in` aggregate.

Two shapes behind "a struct or enum literal of a type the builder does not lay out" are built (IR-33,
#1758). A `Slice(T)(ptr = p, len = n)` literal is a view (Stdlib §3.5 declares `Slice` as the struct
`{ ptr : ptr(T), len : usize }`, Types §6.1 places the fields in that order): the builder stores both
words into a fresh 16-byte view object, and only when the declaration is that generic two-field struct
and `T` is an element type it lays out. Its `ptr` field may be `ptr(b[k])` for a frame array `b`, a literal
`k` inside it and an element of the view's own type, signedness (`sgn_eq`) and stride — the same
address `ib_view_range` makes for `b[k..]`; any other element or array address as a view literal's `ptr`
is refused in `ib_view_lit_elem_ptr`, and `ptr(b[k])` anywhere else stays refused in `ib_bx_addr_of`
(Q4). A view may have `str` elements (#2304): such an element layout
has a stride of 16 and no kernel type, and an index or a `for` copies the `{ptr, len}` pair into an object of
its own (`ib_view_str_elem`), behind the bound check of any view index. An array of `str` is not built, nor a
store into such a view. A struct with a direct `[u8|i8|bits8; N]` field is laid out in the byte tier
(`lower_layout::layout_kind`), and a `@packed` one byte by byte; the builder now lays out both as locals,
with an array of 1-byte elements (`[bool; N]` too) at stride 1 (Types §6.4) and a
struct child only when it is word-granular, so that its word and byte layouts coincide. A levered struct
still never crosses a call, a result or a pointer (`CSigParamLevered`, `CSigResultLevered`, `ib_bx_addr_of`),
except two whole copies of a BYTE-tier one: `deref(p)` read whole (#1998) and an immutable parameter, received
as the address of the caller's §6.1 image and copied into a local (`ib_byte_param`, #2000).

A store through a pointer expression takes its pointee from the declaration that spells it, else from the
type sema recorded for the expression (`sema::sema_ptr_pointee`, #2391): `deref(f(x)) = v`, and a store
through the pointer a `match` payload or an inferred local holds. The pointer is evaluated once, before the
value (OP-13). A field or an aggregate field in the word prefix of a struct that is not laid out whole is
stored in its own words (`ib_bs_deref_prefix_store`, `ib_prefix_agg`).
A record that names a generic declaration names it by position in the list sema checked, which the driver
edits afterwards; the builder reads it in the copy the driver kept (`sema::set_checked_decls`).

`<`, `<=`, `>` and `>=` over two `str` views (#2392, Stdlib appendix §2.6) are a loop to the first byte that
differs, then one unsigned comparison: of those two bytes, or of the lengths when one view is a prefix of
the other (`ib_bx_str_order`). A view of another element type is refused.

A `mut` module array of `bool` is read and written like one of words (#2393): each element is a word that
holds 0 or 1. So is a `mut` module array of `Option(ptr(T))` whose elements all start as `Option.None`
(`lower_layout::global_folded_array_cells`), and a word or folded array field in the word prefix of a struct
behind a pointer (`ib_prefix_arr`, `ib_fcells`). x86_64 alone: the twins do not lay these elements out so,
and a function that touches one is marked `ir::fn_agg_field`.

A **qualified callee** (`m::f(…)`) that the front half did not rewrite to a declaration's name span is
taken from the resolver x86's own call emission uses, `lower::resolve_callee_idx`, which is what
`emit_mangled_call` binds the path to (#1744). That happens on x86, in the compiler's own build, in
`alatyr ir --modules`, and on a twin whose kept functions would share a bare label: there
`driver::d_resolve_and_prune` keeps the entry module's declarations alone and rewrites nothing (#41).
The builder runs no resolver of its own. It takes the resolver's answer only when the declaration belongs
to a module the call's head can name (`lower::qual_callee_in_head`), because the resolver's fallbacks
answer an unmatched head with a same-named function of another module. On x86 the declaration set holds
every module, so the IR and the legacy emitter name the same function for the call. On a cut-down twin set
the head's module is missing, the builder refuses (`call: qualified callee that resolves to no function
here`), and the legacy emitter keeps its undefined-callee trap. The fixture `issue1744_qualified_collision_ir`
holds that: before the check, the twins answered the root's `f` for `b::f`.

A resolved callee is still refused by name in two cases: it is generic and the call does not meet the
conditions for an instance call (below); or it is a member of an overload set (its symbol carries the
per-signature suffix, `docs/ir-slice-2.md` Q3). A callee from another module whose signature reaches a
type name several modules declare is built like any other: every type name is resolved in the module
whose text spells it (`lower_layout::spelling_module_at`), the names a signature spells (#1743, #1731)
and a struct's field types alike (#1737). The interim guard that refused such a call until #1737 was
fixed is deleted. In the fixture `issue1744_sig_alias_ir` (a result type `T` that aliases an `Inner` both
modules declare, a `Box` field and an `E` payload of a twice-declared `Word`) the `T` and `E` callers are
built; the `Box` caller is refused by the argument convention, a cause of its own.

A **bare callee** (`f(…)`) that several modules declare is not an overload set: Functions §1.4 makes an
overload set several bindings in **one** scope, and a module scope binds a name once (Modules §5,
Declarations §6.2). The call means the function the calling module's own scope binds — its own
declaration, or the declaration its import binding names (`f := M::f`, `(f, g) := M`; Modules §4.1,
§4.1.1) (#1772) — else the one its nearest ancestor binds the same way, for an ancestor's names are in
scope unqualified (Modules §3, MOD-16) (#2292). The builder takes it from the same resolver,
`lower::resolve_callee_idx`, and only when `lower::bare_callee_own` confirms that binding: the resolver's
last step, the first-declared fallback, answers a name nothing in scope binds, and that answer is refused
as `call: bare name neither the calling module nor an ancestor declares or imports`. A module nearer
than the function's that binds the name to a type, a brand, a value or another alias shadows the function
(Declarations §6.1), and the call is refused the same way; a listed projection of such a name is not seen yet. A local or parameter of that name shadows
the module's function (Declarations §6.1) and is refused as a value callee. The three refusals above
apply to the function the module binds as they do to a qualified callee: a call into the module's own
overload set stays `several functions of that name (an overload set)`.

One **built-in callee** is built, `str_at(p, n)` (IR-36, #980), with the two operations its call sites
need. The compiler's own source names a lexeme as `str_at((src + p), n)` and compares it at once with
`==` against a literal; that shape was the largest share of `call: built-in or intrinsic callee` in
src/ (about 400 of 446 at `6d3b6386`). With the three built, the src census counts 1723 built
functions of 5312, where it counted 1353 of 5299 at `6d3b6386`, and 61 functions stay refused at a
call to another built-in.
- **`str_at`** is a raw view of `n` bytes at `p`, with no copy (Stdlib appendix §3.6). The builder
  stores the address and the length into a fresh 16-byte view object, the same pair as a `str`
  literal's, and the view reads as a UTF-8 `str`. The appendix declares the address `in p : usize`;
  the compiler's own source passes a `ptr(u8)`, which `check` accepts there (#529). The builder builds
  only the pointer form, where the address is already a pointer. A `usize` address is the
  integer-to-pointer crossing Memory §4.5 names, which this builder does not build, and it is refused
  as ``call: `str_at` at an integer address (an integer-to-pointer crossing)``; such a call stays with
  the legacy emitter, whose `str_at` result is wrong today (#1782).
- **`p + n`**, pointer arithmetic (Memory §4.5, a raw operation), is `gep p, n, 1`, and `p - n` is
  `gep p, 0 - n, 1`: the offset counts bytes whatever the pointee is (MEM-17, #2055), so the pointee
  is never asked. Two shapes stay refused, each with an `expr Bin: …` cause of its own (MEM-17 makes
  `n + p`, `p - q` and a signed offset ill-formed):
  - an operator other than `+`/`-`, or a pointer on the right (`n + p`, `p - q`);
  - an offset that is not an unsigned integer.

  The checker records `p + n` as an integer (#529), so the builder recognises address arithmetic by
  its operands, not by sema's type of the sum.
- **`==` / `!=` over `str`** compare content (STD-4): equal lengths, then a byte loop that leaves at
  the first difference. A literal operand enters the compare as its two words, its table address and
  its length, with no view object between: most of the compiler's own equalities test a name against
  a literal, and an object would cost each of them a store and a load per word. An equality of any
  other view stays refused (``expr Bin: equality of views other than `str` ``).

On the twins a function with a `str` in its signature stays legacy (`ir::sig_pins_legacy`, #1576), so
there these forms are taken from the IR only in functions whose signatures carry no view. The fixture
`ir_str_view_eq` holds the comparison on all four backends. In `ir_str_at_view_eq`, the twins stop at
#1188's stub in the legacy `main`.

A **generic callee** is called at its **instance** (IR-40, #1786). The builder does not build the
instance; a generic body stays `generic function (needs a mono instance)`. The call names a symbol that
carries the type arguments as the call writes them (`ir::prog_inst_sym`, printed `@id(u64)`), and the
target's legacy emitter defines the instance. The builder takes the call only when the instance is
the call's own text: every type parameter is passed (an inferred one is `call: generic callee whose
type arguments are inferred rather than written`), and each argument is a written type, not a name the
caller binds. At most three type parameters are allowed. With the type parameters replaced, every value
parameter and the result must be a kernel scalar or a pointer passed by value, and not a float; any
other spelling that names a type parameter is refused (`… outside the scalar convention`). The callee
is not an extern, `when`-guarded or a generic overload set (`emit_generic_sig_suffix`, #472).
The legacy instance pass must bind the call to the same declaration (`lower::generic_decl_of`), and no
non-generic function anywhere may share the name, because the legacy emitter may route such a call to
that namesake (`nongen_type_match`). Both of those refusals are `… binds to another declaration`.
Value arguments are passed in order with the type arguments erased, as the legacy caller does.

Each selector names the instance by its own legacy mangling or declines the call, and declining keeps
the caller legacy. x86_64 calls `emit_generic_label`, the one function its definition and every legacy
call site use. It does so only when mono's list holds that instance (`x86_inst_label_ok`), so the label
is defined. aarch64, riscv64 and wasm decline today: each spells an instance's label inline at its
definition and its legacy call site, and records an instance only at a legacy call site. Naming one from
a selector would be a third copy of that mangling, and would rely on a legacy call recording the
instance (#1804). The fixtures `ir40_generic_handle_cast`, `ir40_generic_two_targs_narrow` and the
package `ir40_generic_cross_module` hold the x86_64 side: two type arguments, narrow results, an
instance with both an IR-built and a legacy caller, and each module calling its own `at`.

### 3.8 Signedness and width are attributes of the value, derived once

Today signedness is decided **by the shape of the expression**, separately in each emitter: a bare
typed name is recognised, and anything else — a call result, a struct field, an `if`/`match`
expression, `unchecked` arithmetic, a literal-only expression — falls to that emitter's default. The
program generator (#776) found the family this produces, and every member is the same mechanism:

| issue | shape whose signedness is lost | backends wrong |
|---|---|---|
| #725 (closed by a local fix) | signed **call result** as a dividend (`f() / 9`) | aarch64, riscv64, wasm |
| #764 | signed `/`/`%` whose dividend is `unchecked` arithmetic, an `if`, or literal-only (`(0 - 7) % 9`) | all four for three shapes, x86_64 for a fourth |
| #765 | signed **struct field** as an operand (`s.k / 9`) | aarch64, riscv64, wasm |
| #766 | `u64` ordering over an `if`/`match` expression or literal-only `unchecked` arithmetic | three shapes on all four, two on the twins |
| #707 | signedness of an **array element** of a global or a struct field | aarch64, riscv64, wasm (WRONG-VALUE rows) |

The local fix for #725 taught one emitter one more shape; the next shape was already waiting. The IR
removes the question instead:

1. **The type of every expression is decided once, by sema**, and recorded in a side table keyed by the
   expression node (slice 0a). That includes the contextual type of a literal-only expression — a
   comptime number takes the type its context gives it (spec `20-types.md` §2.3), which is exactly
   what #764's `(0 - 7) % 9` needs — and the types of call results, fields, elements and
   `if`/`match` values.
2. **The builder copies it onto the IR value** (`i64 s`, `u64 u`, `i8 s`, …) and never looks at the
   expression's shape. A value's signedness and width flow with the value through `if`/`match` region
   results, `unchecked`, calls and loads; nothing can "forget" them, because nothing re-derives them.
3. **Every signedness-dependent op spells `s`/`u`**, and verifier rule V4 checks it against its
   operands' recorded signedness.
4. **There is no default.** An expression sema left untyped is `NotYet(untyped expression)` in the
   builder (the function falls back and the census counts it); it is never "signed unless proven" or
   "unsigned unless proven".
5. **A differential census comes for free.** Once sema records types (slice 0a, before any emission
   change), a reporting script can compare, for every `/ % >> < <= > >=` in the corpus, `lib/` and
   `src/`, sema's recorded signedness against what each legacy emitter's shape inference answers. Every
   disagreement is a #764-class wrong value found mechanically instead of by a generator's luck.
   **Measured over the corpus of 2 331 programs, on a CLEAN checkout of upstream `main` (`950a1c41`)**
   — `scripts/sign_census.sh --gate`, ratcheted at `scripts/sign_census.baseline`:

   | backend | decisions | agree with sema | DISAGREE | share taken from shape |
   |---|--:|--:|--:|--:|
   | x86_64 | 17 598 | 17 594 | **4** | 0.02 % |
   | aarch64 | 448 | 448 | **0** | 0 % |
   | riscv64 | 424 | 424 | **0** | 0 % |
   | wasm | 435 | 435 | **0** | 0 % |

   So the clause holds on all four backends today: every signedness decision the twins take matches the
   type sema recorded for the same operand, and x86_64 has four rows left. #764/#765/#766 are closed, and
   the ratchet is what keeps them closed — the number is in the gate so the family cannot grow, and a
   backend that answers nothing fails rather than reading as a zero.

   **How this number was wrong once, and what that is worth** — an earlier revision of this section
   recorded 165/156/158 disagreements on the twins, over a third of their decisions, with three probes to
   back it: a top-level annotated local answering `u`, a local declared inside `loop { … }` answering
   `s`, and `p.k` on a `struct { k : u64 }` answering `s`. All three probes were run in the **shared
   working tree** on the build machine, which at that moment carried another panel's uncommitted changes.
   On a clean checkout of the same revision every probe answers `u` and all three counts are zero; the
   probes, the counts and the mechanism inferred from them were artifacts of code that was never
   committed. The section they had been written into was wrong for a full cycle before a clean worktree
   caught it.

   The rule this buys, and the reason §7.2's gate runs from a clean checkout rather than a working tree:
   **a measurement taken in a shared tree is not a fact about the repository.** A number that appears only
   there describes someone's in-progress work, and acting on it lands a change justified by a phantom —
   including, here, an emitter patch that turned out to alter no output at all. Re-measure on the pinned
   revision in a clean worktree before any of this becomes a claim, a defect or a fix.

6. **Library bodies are recorded too.** `check_program` TRUSTS a declaration of an ambient library
   module — it resolves against it but does not refuse a program over its body, so a check gap on a
   stdlib feature cannot reject a well-typed user program. Until slice 1e's prerequisite (a) that also
   meant `lib/` had no records at all: the slice-1e probe measured 561 of the corpus's 676 distinct
   untyped (`VcAbsent`) operand lines at x86's legacy signedness decisions in `lib/`. Now each
   library declaration is checked by `check_decl` exactly as a user one is, **for its records only**
   (`sema_lib_record`): the verdict stays TRUST and the census instruments the walk would move are
   restored. (When this landed the walk ran only when a consumer asked for records; since item 9
   recording is on for every check.) The twins' record run walks library bodies too (since 2026-10-16;
   it was held off by `sema::set_lib_records(false)` until then): their builder selects from the IR every
   library function whose records it completes. When it was first measured that moved 66 corpus outputs
   and 3 manifest rows (only diagnostics of builds that already failed); measured again after slices
   3n–5a it moved `char_class` from a trap to the x86_64 value on all three twins and one wasm package
   row's assemble diagnostic, and nothing else. What a user-code check would refuse is not dropped;
   it is reported on the census channel:

   ```
   #semalib refused <module>::<decl> |<the declaration's line>   check_decl refused the body
   #semalib head <module>::<decl> |<the line of the head>        a `::` head resolves to nothing (#580)
   ```

   A refused body keeps the records made before the refusal and none after it. Measured over the
   corpus when this landed (after `lib/base/slice.al`'s `bytes_eq`/`hash_bytes` became `pub`: they
   were private and called from `alloc::string`, `alloc::strmap` and `std::os`, which Modules §3
   refuses):

   | finding | bodies | cause |
   |---|---|---|
   | refused | `base::derive::eq`/`lt`/`hash`, `alloc::fmt::display`, `std::os::args`/`env`/`read_cmdline`/`read_environ`, `base::u128::%`/`/`, `base::num::+` ×4 | a local spelled like a declaration of the USER's root module resolves to it (`f`, `sb`, `add`) — only in programs that declare one (#882) |
   | refused | `std::fmt::write_buf_file` | `[u8]` and `Slice(u8)` are two types to sema (#883) |
   | refused | `std::serialize::read_len` | a `match` whose arms all diverge (`return` / `panic`) reads as a missing result (#667) |
   | head | 46 functions of `alloc::*`, `std::fmt`, `std::os` | sibling heads (`strbuf::`, `io::`, `os::`) and `alloc::get` naming base's allocator — the #580 decision |

   After it, 44 distinct untyped operand lines remain in `lib/` (46 match a `lib/` line by text; two of
   them, `i = i + 1` and `k = k + 1`, are the corpus programs' own), all in bodies sema checks once
   generically while the emitter sees a clone: a type function's methods (`base::u128`'s `uint(N)`),
   `comptime if`/`comptime for` branches, and generic instances (`allocate(…, T, …)`, `Option.get`) —
   prerequisite (b).
7. **Code the checker does not check is recorded too.** Measured, prerequisite (b)'s "clones" are not
   clones: the emitter re-walks the one tree — once for the selected `comptime if` branch, once per
   unrolled `comptime for` iteration, once per generic instance — and the nodes it reached without a
   record were the ones `check_stmts` never walks: the condition and branches of a `comptime if` /
   `comptime match` and the body of a `comptime for` (Comptime §8, §9.2; the checker's own gap is
   #889), and a generic call's argument written where an implicit type parameter sits — the receiver
   of `r.expect(m)`, which the UFCS desugar writes `expect(r, m)` and the checker skipped as the type
   argument `T` (#887; every `allocate(…).expect(…)` of `lib/`). Whenever records are wanted, sema
   walks that code for its records only (`sema_ct_record`), in the scope it appears in, with the same
   `check_stmts`/`check_expr`:

   - a `comptime if` whose condition `guard_fold` (the `when` evaluator) decides walks the selected
     branch; an undecided one — its condition depends on an instance — walks both (a record on a node
     no instance emits is never read); a `comptime match` walks every arm, its bindings in scope;
   - a `comptime for` walks its body once: over a range the variable is bound as a range `for` binds
     it, over a pack or a type's members it is untyped. A node whose type varies per iteration or per
     instance (a pack element, `v.(f)`, a `T` value) gets the one reading the body has, `VcUnknown`
     where no single type holds — a gap for prerequisite (c), never a guess. The table stays keyed by
     node, and each node gets the one record its single reading has;
   - the walk is a transaction, as a capability query is: its locals, sticky diagnostics,
     definite-assignment state and census instruments are put back, and a `compiles`/`resolves` query
     inside it is answered but not folded into the tree (lower answers it per iteration). The verdict
     does not move; what the walk refuses is reported:

   ```
   #semact refused |<the line of the walked condition, loop variable or argument>
   ```

   Measured over the corpus when this landed (2270 sources), the probe's distinct untyped operand lines
   went 161 → 10 (`lib/` 46 → 2, both the corpus programs' own `i = i + 1` / `k = k + 1`; `src/` 0 → 0).
   The 10 are not this class: 8 are in the body of a value-bearing `loop`, which `check_expr` never
   walks (#888), and 2 are the place `deref(deref(pp)).v` of a nested field store, whose place the
   checker does not type (prerequisite (c)). Seven `#semact refused` rows:

   | row | cause |
   |---|---|
   | `test/fmt_comptime.al`, `test/fmt_comptime_for.al` | an immutable local reassigned in a `comptime for` body — accepted today (#889) |
   | `test/query_unselected_branch.al` | the unselected `else` (`no_such_name()`), walked because sema cannot fold `compiles(1)` |
   | `test/comptime_resolves_args.al` ×3 | the checker refuses `resolves(f, args…)` (#890) |
   | `test/single_hash_comment.al` | `target.arch != Arch.i386`: sema knows no variant `i386` |
8. **What the checker leaves unknown is recorded too** (prerequisite (c)). `check_expr` answers a `Ty`
   it can afford to be tolerant with: it resolves names among the declarations before the one being
   checked, keeps a pointer's pointee only when it is a struct or an enum, and leaves a qualified or
   generic callee's result, a `deref`, an element, a payload binding and a value read through an
   unknown base `UNKNOWN`. That stays the verdict's business. Beside each node's value type the
   recorder now keeps the **spelling** of that type (`ir::TySpell`): the declaration text that names
   it — a parameter's or a field's annotation, a callee's `-> R`, a variant's payload component, a
   pointer's pointee — read through the resolvers the checker and the layout already use
   (`type_decl_index`'s Modules §3 rank, the visibility check's module-segment match, a module alias
   followed one hop, `ptr_target_pointee`, `typearg_at`). The value type of a field, a pointee, an
   element, a tuple component, a `?` payload, a match binding or a call result is derived from it.

   - **Scope.** A spelling read in a generic declaration (a generic callee's result, a generic
     struct's field, a generic enum's payload) carries that declaration and its instance: the
     `( … )` group of the struct instance it was reached through, or the call that reached it. A
     bare type parameter is replaced by what the instance binds it to — the written type argument,
     or, with the type arguments omitted, the type matching the callee's parameter types against the
     arguments' spellings gives it (`self : Result(T, E)` against a `Result(Handle(u8), AllocError)`
     binds `T`). This is substitution of a declaration's own parameter, never a type read off an
     expression's shape. A type parameter of the declaration being checked stays one: the record of
     a value of type `T` is `VcUnknown`, because only the instance knows it (below).
   - **Types no text spells** are wrappers of a spelling: a pointer to it (`ptr(x)` of a value), an
     array of it (`[e0, e1, …]`), a view of it (`a[lo..hi]` of such an array); and three builtins:
     the byte view `str`, its byte `u8`, and the native signed integer an unannotated literal
     defaults to (Types §9.1 — an unannotated `[1, 2, 3]`, a value `loop` whose `break`s carry only
     literals, a range of two literal bounds).
   - **Code the checker does not walk** is walked for its records only, as in item 7: a value
     `loop`'s body (#888), a lambda's body (the driver lifts it into a declaration whose captured
     names become untyped trailing parameters; each use of an enclosing local in the body records
     that local's type at the use, the key the lifted capture parameter is declared at), and the place
     of a nested field store (`deref(deref(pp)).v = …`).
   - **Calls.** A syscall-ABI fn is a fn; a type alias names its target; the writing module's own
     alias of a head shadows a module of that name (`strbuf := rt`); a type's name as a head names
     its module (`Option::unwrap_or`); same-named fns are told apart by argument count, by the
     receiver's type head (`r.unwrap()` over a `Result`), or — `when` alternatives of one module —
     by sharing one result spelling; a fn-typed local or field is called through its `fn(…) -> R`;
     `size(T)`/`align(T)` are `usize`; an `atomic::` or `volatile::load` operation reads its
     operand's pointee; an arithmetic operator over an aggregate is the operator fn declared for it.
   - **The builder's one reader (IR-38, #1786).** When `deref(q)` is read whole, the builder first
     uses the pointee written in the declaration that `q` names (a parameter's or local's
     `ptr(T)`, or a callee's `-> ptr(T)`). If that declaration spells no type (an inferred local, a
     payload binding, a field), the builder takes the spelling recorded for the `deref` node itself
     (`ir::build::ib_deref_recorded`). It accepts only plain text, with no wrapper layer and no
     enclosing type parameter. It resolves that text in the module that writes it, and it accepts the
     text only when `lower_layout::type_span_resolves_alike` proves that it names the same declaration
     there and in the module being built. Text that fails the proof is refused `EDerefForeign`, never
     laid out from a guess. With no record, the read is refused `EDerefPointee`. At 6d3b6386 this
     moved all 395 `src/` functions that cause 4 refused to their next refusal (231 to
     `EDerefTier`, 158 to a generic callee); two of them now build.

   Measured with the 1e probe (operand records at x86's legacy signedness decisions, the
   self-build plus every corpus program through x86_64), distinct source lines with an operand sema
   left `VcUnknown`/`VcAbsent`, before → after:

   | set | before | after |
   |---|---|---|
   | `src/` (self-build) | 1958 lines (3601 rows) | **0** |
   | corpus + `lib/` (2272 sources) | 924 lines (13366 rows) | **109** (326 rows) |

   What remains is not a recorder gap of this kind:

   | class | lines | why |
   |---|---|---|
   | the instance's type | 43 | an operand of a type parameter's type (`a < b` over `T`, `deref(p)` of a `ptr(K)`), a pack element or `v.(f)`: one node is emitted once per instance, and no single record holds. Only the instance knows the type |
   | `typeinfo` members | 6 | `typeinfo(T).n`, `.fields.len`, `Field.offset`: Comptime §5.1 names the members but not their types |
   | calls of values the checker types as non-functions | 16 | a parameter declared `g : u64` called as `g(x)`, an indexed fn-array element `fs[i](3)`, a `when`-guarded companion value: the call has no declared result |
   | a lambda passed to a higher-order callee | 9 | the driver specializes it into the callee instead of lifting it, so its captures are never declared parameters |
   | the rest | 35 | each a shape the recorder does not read yet: a tuple literal's type, a payload of a generic enum matched without its instance, a field of a generic struct inferred through an implicit type argument, … |

   The same measurement shows the next prerequisite's input: with more operands typed, 1977 rows of
   the self-build compare or combine a signed with an unsigned operand (1178 before) — prerequisite (d).
9. **One operator's integer operands share a signedness** (prerequisite (d)). Types §4.2 classes a
   signed<->unsigned change as a **numeric** conversion, §4.3 makes only **widen** implicit, and §4.5 /
   §5.3 make an operator an ordinary overloadable function with no `iN`-and-`uM` signature; Types §12
   item 5 is the conformance rule. With no context an integer literal is the target's native signed
   integer (Types §9.1, Declarations §3.4: "a literal that needs a non-default type with no context
   MUST be annotated or constructed"). So a binary operator other than `and`/`or`/`not` whose two
   operands sema recorded as integers of opposite signedness is ill-formed, and `check_expr` refuses
   it after recording (`sema_mixed_signedness`, diagnostic class `SIGNEDNESS_CONVERSION_DIAG_MARKER`,
   "implicit signed/unsigned conversion …"), on all four backends at once. A literal-only operand is
   `VcLit`, never an integer of its own, so `n + 1` and `0 - k` stay accepted (§2.3). `unchecked`
   changes what an operation does on overflow, never which operations exist, so it does not exempt a
   pair.

   - **A result sink is held to the same rule** (#942). An early `return <v>` and a fn tail whose
     recorded integer type differs in signedness from the declared result are refused at the value
     (`sema_result_sign_err`; the same class, low bits `SIGNEDNESS_SINK_RESULT`, worded "the returned
     value is …"). A literal-only value takes the declared result's type. Arguments, assignments and
     width are #942's later slices.

   - **The verdict reads the records, so recording is on for every check** (`ir::STY_ON` starts true).
     A refusal that fired only when a consumer had asked for records would make `check` and `build`
     disagree with `x86-ir` and the census. Measured on the self-build, records cost ~35% of a
     self-compile (200 s → 271 s with the census channel open as well).
   - **Scope.** The rule covers binary operators. The other sinks where the same implicit numeric
     conversion hides — an annotated binding's initializer, an argument, a `return`, a store — are not
     refused yet (`x : usize = k` with `k : i64` still checks); they are the next increment of the
     same rule. A generic body's operand of a type-parameter type is `VcUnknown` (item 8), so a mix
     that only an instance can see (`T` against `usize`) is not refused: Comptime §9.3 checks a generic
     "per satisfying instantiation", which needs per-instance records — the 1e question
     (docs/ir-slice-1.md §7), decided 2026-10-08 as option A: records keyed by (node, instance),
     1e prerequisite (e).
   - **Bindings shadow, and the records follow.** The checker kept the FIRST of two same-named `for`
     variables or match payload bindings in its local list (`if local_in(…) {} else { push }`), so a
     second loop's `u64` counter or a second match's `u64` payload was typed as the first one's
     `i64`, and the refusal would have fired on a well-typed program. Each binding is now pushed, so
     the innermost entry is the one `local_lookup` and `sema_vty_var` find (Declarations §6.1;
     `test/signedness_shadow_records.al`).
   - **The tree.** The self-build had 1977 such rows when #903 typed the operands. Each was fixed at its
     root, never by a cast at a site that hides a wrong type: an unannotated literal-initialized local or
     module binding gets the type it is used as (`mut i : usize = 0`, `mut IRP_NBIN : usize = 0`), and a
     frame-slot offset (an `i64`: slots grow downward from `%rbp`) meeting a word count converts the count
     at the site (`dst - i64(k) + 1`). The self-build now has **0** rows; so does `lib/` over the corpus
     (`std::thread::spawn`'s stack length was its one). The seed still reproduces the tree
     (`seed == Stage1 == Stage2`): the change moves the compiler's own GAS only through its own source
     text, never through how it emits, so it owes **no** promotion.
   - **The corpus.** 60 programs mixed. 59 spell the type they meant (`mut acc : u64 = 0`,
     `0..u64(9)`, `xs : [u64; 4] = …`, `z : u64 = loop { … }`) and keep their rows — six twin rows
     improve, since a typed value `loop` now builds the same on aarch64/riscv64 as on x86_64.
     `test/unchecked_mixed_signedness.al` mixed on purpose (the x86 `unchecked` peel's operand-order bug,
     #764's family); the pair is now ill-formed, so it is a `build_reject_has` fixture, with
     `signedness_mixed_compare`, `signedness_mixed_literal_default` and the accepted forms in
     `signedness_spelled_ok`.

**What slice 1 closes structurally.** Slice 1 (scalar core) consumes the recorded type, so on the three
twins it closes the scalar shapes of the family: **#764** (all dividend shapes are scalar), **#766**'s
`if`/`unchecked`/literal-only shapes, and the call-result shape of **#725** for good. **#766**'s
`match`-expression shape closes with slice 4 (the `match` value is built there), **#765** and **#707**
with slice 3 (field and element loads carry the layout's declared type). x86_64 does not move to the
IR until slice 9, so slice 1 also includes one legacy change: **x86's `is_signed_expr` /
`is_unsigned_expr` / `is_unsigned_cmp` answer from sema's side table** and lose their shape-based
fallback. That closes #764 and #766 on x86_64 at the same time as on the twins. If the compiler's own
source contains an affected shape its GAS moves and a seed promotion is owed; slice 0a's differential
census says in advance whether it does.

---

## 4. How each construct lowers

| construct | IR |
|---|---|
| integer `a op b` | `op`·mode on the operands' kernel type; a narrow type adds `ext` (wrap) or uses `fit` (checked) |
| `/`, `%` | checked: `trap_if (cmp eq b 0) div_zero`, and for signed `trap_if (a == MIN and b == -1) div_overflow`, then `div`/`rem`·`s/u`; `unchecked`: `div`·`hw` (D1) |
| shifts | `shl`/`shr`·`s/u`·`chk` (count checked against the *type's* width, not 64) |
| `uN(x)`, `iN(x)` | `fit` (checked narrow), `ext` (widen, or narrow inside `unchecked`) |
| `bitcast` | scalar↔scalar: `bits` or `ext`; to an aggregate: `store` into a frame object |
| `and`, `or`, `not` | `if` regions assigning a `bool` vreg — **short-circuit by construction** |
| `if` / value `if` | `if c { … %r = … } else { … %r = … }` |
| `while`, `loop`, range `for` | `block L_exit { loop L_top { … } }`; range `for` steps with `add wrap` after a bound test |
| `for x in xs` | the desugared index loop with `bound` |
| `break v` / `continue` | assign the loop's result vreg, `br L_exit` / `br L_top` |
| `return` | run pending `defer`s (LIFO), `ret` |
| local, param | a vreg; a frame object when its address is taken or it is an aggregate |
| global, const | `addr @sym` + `load`; a comptime-known const is `const` |
| struct literal, field read/write | `zero`/`store` at `lower_layout` offsets into a frame object; `load`/`store` at the field offset; `bswap` for `@endian(big)` fields |
| array/slice index | `bound idx, len` (checked scope) then `gep` + `load`/`store` |
| whole-aggregate assign, aggregate argument | `copy dst, src, size, align` |
| enum construct | `store` tag (width from `@repr`) + payload fields at `variant_payload` offsets |
| `match` | evaluate the scrutinee once; `switch` on the tag or scalar in source order; range arms as compare chains; payload bindings are `load`s from the matched variant's offsets; an arm body per region; `default` → `trap match_no_arm` (D2) |
| `e?` | `load` tag; `br_if` success → continue with the payload; else build the error result (through `@convert` when the enclosing return type differs) and `ret` — the success variant comes from the enum's declaration, never from its name |
| brand / named `T(v)` | the kernel value, plus the brand's declared checks (`@require`) as `trap_if … require` |
| `@convert` | a `call` to the conversion function Types §4.6 step 2 selects — the one whose parameter accepts the operand's type (#1518), through `lower::convert_callee_excl`, so both paths select alike. A brand target asks it before its crossing (TYP-14) and before the scalar-name conversion, so `char(n)` — sema's `u32` — calls `to_char` (#364); a required type's contract gate (step 1) precedes it when the operand is assignable to `U`. Inside `unchecked` the site needs the conversion's unchecked instance (Comptime §7.5), which no IR symbol names yet, so the function is refused there |
| `size(T)`, `align(T)`, `typeinfo` facts | `const` from `lower_layout` |
| generics | one IR function per mono instance; types substituted before build |
| comptime `if` / `for` / `match typeinfo` | already folded or unrolled by the front half; the IR never sees comptime |
| lambdas, fn values | lifted functions; `fnaddr f`, `call_ind` |
| `str` literal | `addr @str<k>` + length, as a two-word aggregate (§3.3); `s[i]` adds the code-point-boundary half of the bounds guard (`trap_if … bounds`, Stdlib appendix §3.6) |
| `@abi(syscall)` call | `syscall` |
| `extern` call | `call_c` |
| `asm`, `jmp`, `@label`, `@abi(naked)` | **not IR.** A function containing them is emitted by its target's raw path; on wasm it is a located compile-time refusal (a target capability the backend lacks) |

---

## 5. The verifier

The verifier runs on every function after the builder and before any selector, in every build (it is
linear in the function's size). A failure is a **located internal error** — `alatyr: internal: IR
verify <rule> in <function> at <file>:<line>:<col>` and a nonzero exit — never emitted code. A malformed
lowering therefore becomes a refusal on all four targets at once instead of a wrong value on one.

| rule | checks |
|---|---|
| V1 types | every vreg has one IR type; every operand's type matches its op's signature |
| V2 kernel only | no brand, alias, generic parameter, comptime or unresolved type reaches the IR |
| V3 canonical narrow | an op producing a narrow type is canonical-preserving (`and or xor` of canonical operands, `load`, `const` in range, `ext`, `fit`) — wrapping arithmetic on a narrow type must go through `ext`/`fit` |
| V4 signedness | every `s/u` op agrees with its operands' recorded signedness (an explicit `ext` or `bits` is the only way to change it) |
| V5 definite assignment | every vreg is assigned on every path that reaches a read (a structured forward dataflow) |
| V6 memory | `load`/`store` widths ∈ {1,2,4,8}; a frame-object access lies inside the object; `copy`/`zero` sizes are non-negative constants or vregs |
| V7 control | every `br` targets an enclosing region; labels are unique; nothing follows a terminator in a sequence; a function with a result returns or traps on every path |
| V8 calls | arity and types match the callee's IR signature; an sret callee receives a frame-object address |
| V9 traps | every `trap`/`trap_if`, and every `chk` op, carries a kind and a source span |
| V10 checked scope | a `chk` op never appears inside a region the builder marked `unchecked`, and a `wrap`/`hw` arithmetic op on a checked type appears only inside one |

V3, V4 and V10 are the rules that would have caught #764–#766, `unchecked_narrow_shift_wrap` and the
MISSING-TRAP rows as located build errors instead of silent values.

---

## 6. How the four targets consume it

Each target gets one **instruction selector**, a child module next to its current emitter
(`src/lower/isel.al`, `src/aarch64/isel.al`, `src/riscv64/isel.al`, `src/wat/isel.al`). A selector is
target text only: register names, instruction spellings, the trap instruction, the frame and the
call-register mapping. It never reads the AST.

| target | vregs | control | notes |
|---|---|---|---|
| x86_64 | the existing linear-scan allocator (`src/regalloc.al`), with its fixed capacities lifted; its current op set becomes the selector's *machine* IR | regions → labels | `chk` add → `add; jo trap`; `ext`/`fit` → `movs*`/`movz*` + compare; `ud2` for traps |
| aarch64 | frame slots first (as today's stack machine), the allocator later | regions → labels | `sxtb/uxtb…`, `adds`+`b.vs`, `brk #0` |
| riscv64 | frame slots first, the allocator later | regions → labels | no flags: overflow by compare sequences; `ebreak` with a `#` comment |
| wasm | wasm locals (`i64`/`f64`; `f32` stays `f32`) | regions → `block`/`loop`/`if`/`br`/`br_table` one to one | frame objects on a **shadow stack** in linear memory, popped on return (today's bump allocator never reclaims); `ptr` is an `i64` wrapped to `i32` at each access; `_start` passes `result & 255` to `proc_exit` |

A shared, target-independent IR is also what makes a later optimisation or a fifth target cost one
selector instead of one more emitter.

---

## 7. Migration plan

### 7.1 Rules that hold at every step

1. **Fallback, never refusal, while migrating.** Every selector falls back to its target's legacy
   emitter for whatever the builder does not yet accept, and says why (`NotYet(construct, span)`). A
   program that runs today keeps running; no slice turns a twin's run into a compile refusal.
2. **Fallback granularity.** Per *function* in slice 1 (simplest, and measurable as "functions built
   through the IR" per target). From slice 3 on, where function-level coverage would stall on mixed
   bodies, per *statement* through barriers in the style of `src/lower/leaf_ir.al`: the selector stores live
   vregs back to the legacy emitter's name-keyed frame slots, lets the legacy emitter print one
   statement, and resumes.
3. **x86_64's default emission does not move until the flip (7.4)** — with one exception, slice 1's
   signedness queries answering from sema's side table (§3.8). Otherwise x86 goes through the IR only
   on an opt-in dev path (D5), so the compiler's own GAS — and therefore
   `seed == Stage1 == Stage2` — is untouched by slices 0–8 unless slice 0a's signedness census shows
   the compiler's own source has a #764-class shape (then slice 1 owes one promotion, and the census
   says so before it starts). The twins are free to change, because the
   compiler is built for x86 only.
4. **Measured predictions.** Every slice PR states, before its gate, the exact manifest rows it expects
   to move (joined on `(backend, path)`) and that no other row moves. Twin rows moving from a
   disagreement to the x86 value are intentional oracle transitions, so each slice is **gated alone**
   and the maintainer regenerates `scripts/corpus.manifest` in its own commit (AGENTS.md).
5. **The x86 differential.** From slice 1 on, a reporting script (`scripts/ir_diff.sh`, proposed) builds
   every corpus source with x86-via-IR and compares against the committed x86 row. It reads the manifest
   and writes nothing, like `xbackend_diff.sh`. It is the proof that the builder means what the reference
   lowering means before any twin relies on it — and it measures x86 coverage long before the flip.
6. **A census per slice.** `scripts/ir_census.sh` (proposed, reporting-only) prints, per target, how many
   functions of the corpus, `lib/` and `src/` go through the IR, and the `NotYet` reasons ranked. A
   slice is done when its family's reasons are gone from the census.
7. **Deleting old copies.** A legacy family is deleted from an emitter when the census shows that no
   function and no barrier reaches it on that target. Families high in the tree (calls, `match`, `?`,
   syscalls) empty first; leaf families (scalar arithmetic) are reached from inside every legacy
   statement and so are deleted last, together with the legacy emitter itself.

### 7.2 The slices

The row counts are the current disagreements the slice is expected to remove; they come from §2.2's
site families and the named paths in §2.1. "Catch-all share" is the part of the 370 `unsupported expr`
rows whose construct the slice owns; slice 0 makes those trap comments name the construct so each slice
can claim its share exactly.

| # | slice | builder + selectors | expected to eliminate | deletes (when the census allows) |
|---|---|---|---|---|
| **0a** | IR core, inert | `src/ir.al` (types, ops, arena-backed storage — no fixed capacities), printer, verifier, a builder that answers `NotYet` for everything; sema records each expression's resolved type (width, signedness, contextual literal types) in a side table; `ir_census.sh`; the signedness differential census (§3.8); trap comments name their construct | nothing: x86 GAS byte-identical (fixpoint holds), twin output differs only in trap comments (manifest identical). Deliverable: the census's first column, and the split of the catch-all | – |
| **0b** | one front half | the twin verbs run the x86 front half — sema over the emitted tree (fixing the cache aliasing that forced the separate run), `when` folding for the real target, the mono worklist, package roots through the package pipeline | the package-root rows: **138 LINK + 70 ASSEMBLE = 208 rows** (69–70 paths); part of ACCEPTS where a twin now meets the same front-half refusal | the twins' private front-end glue in `d_compile_file_multi` |
| **1** | scalar integer core + control flow | all integer widths, `wrap`/`chk`/`hw`, `ext`/`fit`, conversions, shifts, compares, short-circuit `and`/`or`/`not`, `if`, `while`, `loop`, range `for`, labeled `break`/`continue` with values, `return`, scalar locals/params/globals/consts, direct scalar calls, `unchecked`; wasm's `& 255` exit byte; signedness and width as value attributes from sema's side table, and x86's legacy signedness queries answering from the same table (§3.8) | WRONG `unchecked_narrow_shift_wrap` (3 rows); MISSING-TRAP `checked_index_overflow`, `checked_index_bind_ovf`, `checked_narrow_shift_oob` (6 rows) and their wasm LOUD rows (3); LOUD `unchecked_sub_ovf`, `int_literal_float_context_f32` (2); scalar-CF traps (7); the value-`loop` part of the catch-all; the four `unchecked` division paths (8 rows) **if** D1 says they must agree; structurally, on all four backends: #764, #766 (`if`/`unchecked`/literal shapes), #725's call-result shape; and #777 | – (the scalar arms stay while legacy statements reach them) |
| **2** | calls, ABI, symbols | the Alatyr convention (scalar, aggregate-by-address, sret), `call_c` with per-target C ABI, `syscall`, one mangling (module, overload, operator, instance tag) | syscall: **242 LINK + 109 TRAP = 351 rows**; the overload/operator ASSEMBLE rows (#475 — **symbols done**: one table `ir::put_symbol_name`, 30 rows moved `assemble/1` → `run` on the twins, counter 903 → 901; the operator *dispatch* and sret rows stay); twins' first-name-match wrong-callee risk; wasm `unknown import` LOUD rows (3) per D4 | twins' `*_callee_defined`/`*_emit_bl_target`, wasm's two copies of the overload suffix |
| **3** | aggregates, places, layout | frame objects, field/index/deref places, `copy`/`zero`, bounds, aggregate literals, `str`/slices as two-word aggregates, `@endian`/`@offset`/`@packed`/`@repr`, `size(T)`/`align(T)`; statement barriers begin | aggregate-place **512 rows**; `size(T)` **81 rows**; WRONG `endian_struct`, `endian_offset_struct`, `packed_attr_param`, `fmt_agg_body_comment`, `signedness_global_array`, `signedness_struct_field_array`, `slice_field_compare` (19 rows); CRASH `agg_arr_elem_arg`, `sret_discard_statement` (3); catch-all `StructLit`/`ArrayLit`/`StrLit`/`Slice`/`AddrOf`/`Deref` share; structurally: #765 and #707 (typed field/element loads), #769, #771 and #772 (one frame object per aggregate temporary, §3.3), #773 | twins' `*_operand_signed_dep` field paths, sret stores, byte-tier helpers |
| **4** | enums, `match`, `?` | tags and payloads, `switch`, payload binding, range arms, `?` by declaration | `match` **174 rows**; enums **39 rows**; catch-all `EnumLit`/`Try` share; #766's `match`-expression shape; `comptime_enum_eq` CRASH if it is the tag path | `emit_*_match_arms`, `wat_try_success_disc` |
| **5** | brands and conversions | brand constructors with their `@require` checks, `@convert`, bitcast to aggregates | brand/conv **82 rows**; LOUD `convert_agg_user`, `convert_to_builtin` (2; they need slice 1's exit byte first) | – |
| **6** | generics and comptime residue | nothing new in the IR — the front half already monomorphised and folded; the twins stop using their private mono/fold | comptime/generic **96 rows**; `for`-in **33 rows**; the generic part of the builtin-callee rows (`unwrap`, `map`, `sort`, `forget`, `len`, `bytes`); `fmt_comptime_match_template`, `fmt_comptime_arm_template`; the `when_guard_binding` traps | `a64_/rv_inst_add`, `*_comp_cond_fold`, `*_comp_range_bound`, wasm's mono |
| **7** | fn values | `fnaddr`, `call_ind`, lifted-lambda values | fn values **26 rows**; catch-all `Lambda` share | – |
| **8** | floats | `f32` kept as `f32`, conversions, float globals on wasm, `%` per #778's decision | floats **19 rows** | – |
| **9** | the x86 flip | x86 default emission moves to the IR family by family (7.4); `src/lower/leaf_ir.al`'s predicate and lowering are deleted, its allocator stays | the ACCEPTS rows whose refusal was x86-lowering-only (the refusals move into the builder or sema) | `src/lower.al`'s semantic core, then each twin's legacy emitter as its census reaches zero |

The remaining families — `unresolved var` (61 rows) and the non-generic builtin callees (`movq`,
`checked_add`, `wrapping_add`) — are attributed by slice 0's census before any slice claims them; the
design does not guess.

**Expected total.** Slices 0b–8, with the census-attributed remainder above, target every TRAP, LINK,
ASSEMBLE, WRONG-VALUE, MISSING-TRAP, CRASH and LOUD-EXIT row, i.e. 2 423 of 2 656 rows. What is left
is ACCEPTS (233 rows, closed by moving located refusals out of x86's lowering), the target-capability
rows (`asm`, raw transfer, `naked` — declared per backend, never a disagreement), and whatever D1
declares hardware-defined.

#### Slice 6 on x86_64: generic instance bodies (#1994)

Until this slice the builder refused every generic declaration (`CGeneric`). A call to an instance has
been built since IR-40 (#1786), but the instance body was always emitted by `emit_fn`. The front half
has already monomorphised, so no new IR construct is needed. What is new is building a body under a
substitution.

- **What the builder receives.** `emit_program` walks mono's list (`mono_insts`). Each entry `i` is a
  generic declaration `gi` plus its written type arguments (`ts/tl`, `ts2/tl2`, `ts3/tl3`, as
  `ir::IrTArgs`). The x86 hook `x86_isel_try_inst(decls, gi, i, t, …)` passes all three to
  `ir::select_input_inst`, which calls `ir::build_inst`. The body is the generic's own tree, not a
  copy. Its type parameters are erased: they take no IR parameter, because the legacy caller passes
  none for them (Comptime §3.4).
- **Types under the substitution.** Mono's index `i` is sema's `InstId`: sema re-checked the body
  under that instance and recorded each node's type there (docs/ir-slice-1.md §8.3, e2). `build_inst`
  enters that record context (`rec_enter_inst`) for the build and leaves it afterwards. Every type
  query in the builder reads the current context: `sty_get_cur`, `sty_bind_get_cur` and
  `sty_spell_get_cur`. For a plain function the context is empty, and those queries answer exactly
  what `sty_get`/`sty_bind_get`/`sty_spell_get` answered. No type is re-derived from a spelling. A
  node sema left untyped in the instance is a sema gap: it is counted and never defaulted (D6). The
  signature is the one place where spellings are read. There, a parameter or result spelled exactly
  as a type parameter takes the written argument, and any other spelling is read as written, in the
  generic's own module.
- **The symbol.** The instance is defined under the label `emit_fn` gives it:
  `emit_generic_label` over the same written arguments, with `.globl` where `mangled_symbol_is_global`
  says so. Legacy and IR-built call sites therefore reach one definition. An instance whose label
  would need more than that is not selected, and stays with `emit_fn`. `x86_inst_label_ok` decides
  this, and it is the same check IR-40's call sites use: an overload set's
  `emit_generic_sig_suffix`, a `when` guard, an extern, `naked` or C convention, or an `@export` alias.
- **Selection and fallback, per instance.** The builder, the verifier and the selector each answer
  for the one instance. Any refusal leaves that instance alone to `emit_fn` in its record context,
  exactly as before. The other instances of the same generic are not affected.

**Slice 1 (scalar instances).** An instance is built only when no type spelling inside it needs
substituting, beyond the signature:

- it has one, two or three type parameters. Slice 1 held two and three, because sema recorded a
  value of the second type parameter at the first argument's type (#2005, a wrong value on the legacy
  path too). The cause was a `match` on the ordinal written with literal payload patterns
  (`Some(2) =>`), which the compiler takes for any `Some` (#2051). **Slice 2** binds the ordinal
  instead, and lifts the hold. Four or more stay refused at the call (`gen_tparam_count_supported`,
  #476);
- every written type argument is a kernel scalar or pointer named by its built-in name. A float, a
  brand or an alias is refused (`CInstTArg`), because a built-in name means the same thing in every
  module;
- each value parameter and the result is either exactly a type parameter, or a spelling with no type
  parameter in it. Either way it must be an `in`-mode kernel scalar that is not a float
  (`CInstSig`). `ptr(T)` and `Option(T)` are outside this slice;
- the body spells no type parameter. It holds no lambda, comptime field, comptime statement or
  `alloc::with` either (`CInstSpell`). `ib_inst_spells` walks every statement and expression variant,
  so adding a new variant is a check error there.

**Slice 3 (struct and enum type arguments).** Measured at `04b7cef7` over the corpus, 979 distinct
instances were refused: 577 for a type argument (`CInstTArg`), 302 for a body that spells a type
parameter (`CInstSpell`) and 88 for the signature (`CInstSig`). 353 of the 577 have only struct or enum
names besides scalars as arguments; 89 have `str`, and 121 a type application, an array or a tuple.
Slice 3 takes the first shape:

- a written type argument may also be the bare name, possibly qualified, of a non-generic struct or
  enum (`ib_targ_agg`). It is resolved from the module that wrote it (#1734), so a caller's struct
  means the caller's declaration inside a generic of another module;
- a parameter spelled exactly as such a type parameter arrives as the address of a caller-owned copy,
  and such a result is returned in the result registers. These are the conventions of a plain
  function's aggregate parameter and result (`ib_agg_param`, `ib_agg_ret`), and the legacy instances
  of one type parameter use them too (measured: `id(S3)` returns in `%rax`, `%rdx`, `%rcx`). An IR-built
  caller passes and receives them the same way (`ib_call_generic`, as `ib_call_decl`);
- the x86 selector decides the result convention from the result's spelling. For an instance it reads
  the declaration with that spelling replaced by the written argument (`ir::inst_result_decl`), at
  the definition and at each call. An instance whose result would take legacy's hidden result pointer
  (eight words or more) stays legacy, because legacy defines and calls every instance without one (#1324).

Before this slice, `pick(A, B, a, b) -> B` at a two-word struct `B` returned word 0 only, in both the
legacy callee and the legacy caller (#1585). The IR-built instance, called from an IR-built caller,
returns both words; a caller the IR still refuses reads word 0 only, so #1585 stays open for it.

**Slice 4 (a generic enum applied to the type parameters).** Measured at `12a2a996` with a probe build
over the corpus, 967 distinct instances were refused: 550 for a body that spells a type parameter
(`CInstSpell`), 262 for a type argument (`CInstTArg`) and 127 for the signature (`CInstSig`). With the
`CInstSpell` check skipped in the probe, 349 of the 550 are then refused for the signature too: the
library's containers (`Vec(T)`, `HashMap(K, V)`, `Handle(T)`), whose generic structs the builder does not
lay out at all (#1798), and `Option(T)` or `Result(T, E)` signatures. Slice 4 takes the second shape,
which needs no generic struct:

- a parameter or result spelled as a generic enum applied to the type parameters is read with each type
  parameter replaced by its written argument (`ib_inst_agg_arg`). That text exists nowhere in the
  source, so it is written into an arena of its own that lives as long as the process
  (`ib_syn_strbuf`), and answered as a span rebased on `src`, as `lower::fill_inferred_targs` writes a
  synthesized callee name. The layout then reads `Option(u8)` as if it were written. A caller's arena
  would not do: `sx_call` asks for the result spelling through a copy of its arena and goes on
  allocating from the original;
- it is answered only when every type parameter it names is bound to a built-in scalar name, not a
  pointer and not a float, or to a non-generic struct or enum that is the only type of its name among
  the declarations (`ib_type_name_unique`). Either means the same in every module, and a pointer
  argument could make the instance niche-folded, which is left where it was. The enum must be the only enum and
  the only type of its name among the declarations, so any module that resolves the spelling, a
  selector's included, reaches the same declaration. The self-build declares a second `Option`
  (`ast::Option`), so none of its instances move and this slice owes no promotion;
- the instance's parameter and result, and an IR-built caller's argument and result, take the plain
  aggregate conventions, through the same `ib_inst_agg_arg` that slice 3 uses for a bare type parameter.
  An IR-built caller also checks that the spelling resolves alike from its module and from the
  generic's (`type_span_resolves_alike`).

**Slice 6 (`out` and `in out` parameters).** An instance's by-place parameter takes a plain function's
convention at the type the instance gives it. A scalar one arrives as the address of the caller's place
(#1962), and the caller passes that address: `ib_param_takes_place` judges a parameter spelled exactly as a
type parameter at the argument the call writes, both when the scan marks the locals whose address is
passed and when the call passes it. A struct or enum one arrives as any aggregate parameter does. An
aggregate parameter that names no type parameter is a plain function's parameter in every instance, so an
IR-built caller passes it as such, when its name resolves alike from the caller's module. Assigning a
whole struct into an `in out T` stays refused (#1637).

**Slice 7 (type applications in the body).** A body that spells a type parameter inside a type is no longer
refused as a whole. Every type spelling the builder lays out goes through `ib_sp` first: it answers the
spelling with each type parameter replaced by its written argument, under slice 4's rules for the
argument, and remembers it for the instance, so one spelling is written once. Where the replacement is
not taken, the type is not laid out and the instance is refused at that node. The same holds when a type
is declared under a type parameter's name, because the spelling may then be another declaration's. Slice
4's rule for a signature takes a generic struct too, and one made of one-word scalars (`Handle(T)`) is
returned as its words. A body that names a type parameter alone, as a value or as a callee, stays refused.

**Slice 8 (pointers, and `verify.checked`).** A pointer is one word whatever it points at, so an instance
returns and takes `ptr(mut T)`, bound at the pointee the instance reads, and a `bitcast` target is read the
same way. A local whose initializer is a `bitcast` to a pointer type has that type. `comptime if
verify.checked` keeps the branch of the builder's own mode (Comptime §7.5, CT-11). That is the lexical
mode, because the unchecked instance of a function that reads it is never asked of the builder. A `@convert`
function that reads it stays refused: a call inside `unchecked` needs its unchecked instance (#364), and the
twins, which have one copy, would answer such a call from the checked one.

**A tail `match` or `if` whose value is an aggregate (#2315).** A struct, enum or view has no vreg for the
branches to meet in, so when such a `match` or `if` is the function's result each branch returns its own
value (`ib_ret_branches`), as the same `match` written as the last statement does. A branch that diverges
(`panic(…)`) returns none. `base`'s `unwrap`, `expect` and `unwrap_or` have this shape, so their instances
at a struct leave the legacy emitter, whose arm for a one-word struct moves no word at all.

**Slice 9 (type arguments left out, and view parameters).** A call that leaves out its type arguments
(Functions §2.4), as a method (`o.unwrap()`) or not (`unwrap(o)`), is written out in full first
(`ib_omitted`) and then built as any generic call. The type arguments are read off the first value
argument: its parameter is declared `G(T, …)` and the argument is an instance of the same `G`. Every
generic of the name with the right number of parameters is tried, and exactly one must match, so the
receiver's type tells `Option`'s `unwrap` from `Result`'s. None or two matches keep the old refusal, and so
does a declaration other than the one mono's collector binds. That collector now types a receiver that is
itself a call (`find(k).unwrap()`), so the instance is in its list. A `str` or slice parameter that names
no type parameter arrives as a plain function's view parameter does (`ib_view_param`).

**Slice 10 (type arguments that are applications).** A type argument may apply a generic struct or enum
(`Result(Handle(u8), AllocError)`): the base and every argument must be the only type of their name or a
built-in scalar, so the spelling means the same in every module (`ib_targ_app`). mono's collector puts the
written type arguments into a callee's result type (`ir::inst_call_ret`), so `allocate(a, u8, …).expect(…)`
names the instance at `Handle(u8)`; it named one at `Handle(T)`, which no call asks for.

**Slice 11 (an instance's own type parameter as an argument).** `inner(T, v)` in the body of an instance
names the type `T` is bound to there (`ib_own_targ`), and `size(T)` and `align(T)` ask about it. A type
argument that only contains the parameter (`inner(Option(T), v)`) is still refused.

**Slice 12 (a result that names no type parameter).** An instance may return a struct or enum written
without a type parameter (`Result(usize, AllocError)`), when its spelling means the same in every module
(`ib_inst_ret_arg`). The caller and the instance ask the same function, so both read one layout.

**Slice 13 (`comptime match` and `comptime if` over a type).** One statement list is selected and built, in
a scope of its own; the others leave nothing in the IR. The selection is asked of the emitters' own
evaluator (`lower::comptime_type_kind`, `lower::comptime_scalar_num_kind`): the kind of `typeinfo(X)`, `X` a
type parameter, a type, or the type an outer arm bound; the numeric kind of a `Scalar`; and `not`, `and` and
`or` over such tests with literal `true` and `false` arms. Everything else refuses the function, and so does
a use of a bound name anywhere but in a nested `comptime match`. A condition is the value of the selected
arm, which the legacy emitters read wrongly when the first arm is `false` (#2367).

**Slice 14 (`comptime for` over a type's members).** The loop over the `.fields` of a struct without type
parameters, or the `.variants` of an enum, is built as one copy of its body per member, in declaration order,
each in a scope and a record context of its own (`ir::rec_enter_iter`). A scalar has no members, so its body
is built zero times. Before a copy is built, the comptime names in it are written out (`ib_ct_sub`): `f.type`
becomes the member's type, `f.name` its name as a literal, `v.(f)` the plain field `v.<name>`. What follows
sees an ordinary body, and a name still left in it refuses the function. Loops nest: every enclosing variable
keeps its member, where the legacy x86_64 emitter holds one at a time (#2371) and reads `f.name` as an empty
`str` (#2373). Tuple components, array elements and packs are not built yet.

**Slice 15 (a generic call beside a namesake).** A call that writes its type arguments is built when the
non-generic functions of its name take another number of arguments and stand in other modules, which is all
the legacy instance pass asks (`lower::nongen_type_match`, `lower::generic_decl_of`). It is what the derived
`eq` needs beside `alloc::string::eq`. A call that leaves type arguments out is still refused beside any
namesake.

**Slice 16 (`comptime for` over a range).** `comptime for i in lo .. hi` is built as one copy of its body per
value, in an ordinary function as well as in an instance. `i` is bound to a constant of its recorded type, not
written out as a literal, so checked arithmetic on it keeps its trap. The bounds are folded by the emitters'
shared `lower_layout::comp_range_bound`, over literals, constants that are the only declaration of their name,
a member count and the variables of the enclosing ranges; the last the legacy emitters refuse. A range of more
than `IB_CT_COPIES` copies stays with the target's own emission, as does a bound the fold cannot read.

**Slice 17 (the size of an enum).** `size(T)` and `align(T)` of an enum are its layout's. With the store at
the pointee sema recorded (`slot := f(T, …)`, `deref(slot) = x`) an instance builds `alloc::deque`'s slot
helpers.

**Slice 18 (an `@inline` generic).** The instance is substituted at the call (Codegen §3.5 item 3), by
`ib_inline_inst`: its body is built into the caller with a builder state of its own, so its names, module, type
parameters and records are the instance's and no local of the caller is visible to it. Each argument is built
once, before the body. The caller is refused when a parameter is not a scalar or a pointer by value, when the
body returns or uses `?` anywhere but in its last statement, and when a checked operation would land inside the
caller's `unchecked` region (V10). This builds `Vec`'s element operations, which read through `vec_base`.

**Slice 19 (a spelling read across modules).** `ib_push_bare` drops the `::` qualifiers of a type argument it puts
into a synthesized spelling: `io::IoError` in `Result(OsArena, io::IoError)` is written in `std::os` and read where
the caller stands. The bare name is the only type of that name (`ib_targ_everywhere`), so it is the same type.

**Slice 20 (`str` as a type argument).** An instance at `str` (`Vec(str)`'s operations) takes and returns the
`{ptr, len}` pair a plain function's `str` parameter and result are (`ib_targ_str`). `size(T)` and `align(T)`
answer 16 and 8. The body needs a `str` behind a pointer, so three forms are built in every function, not only in
an instance: `deref(p)` and `deref(p) = v` at a `str` pointee copy the pair whole, and `ptr(s)` of a `str` local is
the address of its pair. The twins decline a function with any of the three (`ir::fn_deref_whole`). A declaration
that spells the type parameter (`y : T = x`) still refuses the instance, whatever the argument.

**Slice 21 (a value receiver of a generic `ptr(X)` parameter).** `v.at(0)` with `at(T, v : ptr(Vec(T)), i)` passes
`v` by the address of its place (Functions §1.4), as for a plain function (#2274): the pointee is the one
the instance gives `X` (`ib_inst_pointee`). Sema binds the type parameters from such a receiver
(`sema_spell_unify`) and so records the type of the call's result, which arithmetic, a comparison and a local over
the call need.

The remaining instances follow by measured share: a body that names a type parameter in any other place, and overload sets. The twins select instance bodies only where that does not lower their counts (epic
#1992, criterion 4). A slice owes a seed promotion (§7.4) only when it moves one of the self-build's own
instances to the IR. Slice 1 owed none: the self-build's one scalar instance, `parser__node_ptr__u8`,
takes an `rt::Arena` and returns `ptr(mut T)`, and only slice 8 builds that. Since then every instance the
self-build emits comes from the IR.

### 7.3 Why slice 1 is small in rows and still first

Slice 1 moves few disagreeing rows (~30 in the corpus) because the scalar core mostly works on the
twins today. It is first because it builds the whole pipeline end to end — typed front half, builder,
verifier, three selectors, the census and the x86 differential — on the constructs where a mistake is
easiest to see, and because every later slice's constructs contain scalar arithmetic.
Its largest effect is outside the corpus rows: with signedness and width attached to the value
(§3.8) it closes the scalar members of the #725/#764/#766 family on all four backends at once, the
family the program generator keeps finding one shape at a time.

### 7.4 The x86 flip, and seed promotions

Moving x86_64's default emission changes the GAS the compiler emits for its own source, so the committed
seed stops reproducing Stage1: each flip step owes a **self-promotion**, which is the integrator's act
(AGENTS.md "Reproducibility"). The flip is therefore last, batched into as few promotions as the
x86 differential allows, and each promotion's normalized seed-to-Stage1 delta must stay describable in
one sentence ("functions of family F are now emitted by the IR selector"). Byte-identity with today's
x86 output is **not** a goal: `ir.al`'s register-allocated output already differs from the text path
for the same functions.

**Landed as one step (#980).** `X86_IR_SELECT` defaults on: every function the builder builds, the
verifier accepts and the selector selects is emitted from the IR, the rest by `emit_fn`, on every x86
surface — the self-build included. `alatyr x86-legacy <file>` is the escape verb (D5) and `alatyr
x86-ir <file>` the explicit spelling of the default. `scripts/ir_diff.sh` now compares the default (IR)
with `x86-legacy`; `scripts/ir_selfhost.sh` builds seed → Stage1 → Stage2 → Stage3 without a promotion,
which is how the flipped compiler's own correctness (#1108) is measured before the promotion it owes.

---

## 8. Decisions for the owner

- **D1 — `unchecked` division.** The spec calls unchecked operations hardware-defined
  (`00-overview.md` §4). x86 `div` traps on zero; aarch64 answers 0; riscv64 answers all-ones.
  Either (a) keep `hw` semantics and declare the four `unchecked_*div*` paths per backend
  (`run_a64`/`run_rv64` rows), or (b) define one result in the spec. The IR supports either; (a) needs
  no spec change. *Decided as (a), and landed — recorded from the tree rather than asked again, because
  re-asking a decided question is how a lane stalls: `scripts/xbackend_diff.sh` carries the four paths
  in `HW_DEFINED` (`unchecked_div_zero`, `unchecked_udiv_zero`, `unchecked_rem_zero`,
  `unchecked_div_min_neg1`), each registered per backend in `scripts/e2e.sh` with its own hardware
  answer (x86_64 traps 136, aarch64 answers 0/41, riscv64 41/42), and the exemption is scoped to the
  MISSING-TRAP shape only. The four paths are counted on the headline line as `hw-defined=8` and are
  what #683 leaves standing when `rows=` reaches 0.*
- **D2 — `match` with no arm taken.** The spec makes a non-exhaustive `match` a compile error
  (`60-control-flow.md` §5.1), so `default` is unreachable for a well-typed program. The IR lowers it to
  `trap match_no_arm`. Today x86 falls through (the observed `rc=255`, #544); any program that reaches
  it would move from a value to a trap. Is the trap accepted as the one behaviour?
  *Decided by the spec, not an owner choice (recorded 2026-10-14): `60-control-flow.md` §5.1 — a
  non-exhaustive `match` is a compile error, "there is no fall-through to undefined behavior (I11)". A
  well-typed program never reaches `default`; the IR lowers it to `trap match_no_arm` as the only
  conforming defensive answer, and any program observed reaching it is a sema/exhaustiveness defect to
  file, not a behaviour to preserve.*
- **D3 — syscall numbers.** `lib/std/os.al` passes x86_64 numbers (`sys_mmap(9, …)`). The IR op is
  per-target in its instruction, but the numbers are data: a per-target table in the library (`when
  target.arch`), or a symbolic syscall name the selector maps? And on wasm: WASI imports for the few the
  library needs (`fd_write`, `memory.grow` for `mmap`), or a located refusal?
  *Decided as the per-target table, and landed: `lib/std/sysno.al` is that table — one
  `when target.arch == …` row per call and arch (owner decision D3, #786) — and `lib/std/os.al`
  calls through it (`sys_mmap(std::sysno::MMAP, …)`), so no x86_64 number is baked into a call site.
  wasm took the WASI half, per D4 below.*
- **D4 — bodyless externs on wasm.** An `extern` the module cannot satisfy is a wasmtime `unknown import`
  at instantiation (LOUD-EXIT). Import from `env` and let the embedder fail (today), or refuse at compile
  time? *Decided (owner, 2026-10-14): refuse at compile time on wasm; see `docs/ir-slice-2.md` §4 Q2.
  D3 on wasm likewise decided: WASI imports (Q1 there).*
- **D5 — the dev surfaces.** The x86 differential and IR fixtures need a way in: an `alatyr ir <file>`
  print verb and an x86-via-IR emit verb (next to `alatyr aarch64 <file>`), or an environment switch like
  `ALATYR_RA=0`. The spec's codegen purity ("no environment", `90-codegen.md` §3.1) argues for verbs.
  Are dev verbs acceptable CLI surface?
  *Decided as verbs, and landed: `alatyr ir <file>` (the builder's answer) and `alatyr x86-ir <file>`
  (the x86-via-IR differential) are CLI verbs, and `src/cli.al` states the rule at its verb table —
  "a dev surface is a CLI verb listed here, never an env var" (#786). `ALATYR_RA=0` survives only as
  the pre-existing OFF escape hatch of `lower.al`, not as the IR's dev surface. At the flip (§7.4,
  #980) the selector became the default and `alatyr x86-legacy <file>` the verb that turns it off.*
- **D6 — where types come from.** This design has sema record the type it already synthesizes for every
  expression, and the builder resolve it to a kernel type through `lower_layout`. The alternative — a
  new type synthesis inside the builder — would be a fifth copy. Sema's `Ty` today is a tag plus a name
  span with a poison-tolerant "unknown"; the census will count the expressions sema leaves unknown, and
  each is a sema gap to close, never a default to pick (§3.8). Accept sema as the single source?
  *Accepted (#786), and it is the rule the slices have built on since: the builder takes every value
  type from sema (`docs/ir-slice-1.md` §6 Q2 is withdrawn by it, and the shape-based fallback there is
  excluded), and each gap closed since — a required type's value type, an enum payload's context (#968),
  a folded literal's context (#966) — was closed in sema's channel, never by the builder asking its own
  shape query.*
- **D7 — fallback granularity.** Function-level fallback in slice 1, statement barriers from slice 3.
  Alternatively barriers from the start (more coverage sooner, more coupling to legacy frame layouts).
  *Accepted as proposed (#786) and followed: slice 1 falls back per function, and `docs/ir-slice-3.md`
  §2 records the statement barriers as beginning only after the function-level PRs landed.*
- **D8 — gating cadence.** Every slice carries intentional twin transitions, so every slice PR is gated
  alone and costs one oracle regeneration. Accept that cadence for the migration?
  *Accepted, and it is the observed history: each slice landed as its own merge with its own ratchet
  step — `4a` 930→928 paths / 2560→2555 rows, `4b` →2547, `4c` 928→921 / →2537, `3n` 921→910 /
  →2511, `5a` 910→907 / →2502 — because a batched gate cannot say which slice moved a row.*

---

## 9. Method

- **Classes:** `bash scripts/xbackend_diff.sh --count` and `--rows` on `a46b5bc`'s committed
  `scripts/corpus.manifest` (2 186 sources). No compiler run.
- **Sites:** `scripts/xbackend_diff.sh --sites <compiler>` on the native x86_64 gate machine, compiler
  built by the seed from `a46b5bc`; 2 385 output rows: 1 849 `SITE`, 380 `LINK`, 141 `ASSEMBLE`, 10
  `LOUD`, 5 `NOSITE`. Families are a regular-expression grouping of the site comment; riscv64 rows whose
  `ebreak` had no comment take the aarch64 comment of the same path. An earlier run of the #763 lane
  on `b8cf45d` gives the same family counts.
- **Support matrix and decision catalogue:** code reading of the four emitters at `a46b5bc`, with
  function names and line numbers as cited, cross-checked against the site families.
- **#777 and #778:** probes built from `a46b5bc` on the gate machine and run on all four backends; the
  programs and their exits are in those issues.
- **Sizes:** `wc -l`.

### 9.1 What a macOS dev box CANNOT measure, and how the gate survives it (measured 2026-10-29)

Every claim above was taken on native x86_64. On the local macOS/arm64 machine four things fail, and
each failure mode was reproduced rather than assumed, because three of them produced a PLAUSIBLE WRONG
ANSWER before they were understood. Recorded so the next agent does not spend an hour rediscovering them
or, worse, report a green from one of them.

1. **The compiler cannot run at all.** `seed/alatyr` and every Stage binary are static x86_64 Linux
   ELF: `cannot execute binary file: Exec format error`. They run only inside Docker (Rosetta), so any
   check that invokes `$ALATYR` directly dies at once — `ptrint_census.sh planted` answered rc=126
   that way, and its "NOT PROVEN — 13 of 13 classes" was the census reporting that IT could not run,
   not that the tree was dirty.
2. **The #529 census is unrunnable, not merely slow.** It opens its channel with a shell redirect
   (`check "$2" 98>"$3"`, `ptrint_census.sh:52`) and the seed image has **no `/bin/sh`** (`stat
   /bin/sh: no such file or directory`), so fd 98 cannot be forwarded into the container. `op-cmp=0`
   therefore stays a baseline reading here and is verified only on the gate machine.
3. **`scripts/ir_census.sh` does not run on macOS.** It calls `timeout 60 "$AL" ...` at `:174` and
   macOS has no coreutils `timeout` (`command -v timeout` empty). The failure is misleading: the error
   names the *redirect target*, not the missing command. A `timeout` shim plus a Docker wrapper got the
   census to completion, and its answer was **`x86_64/aarch64/riscv64/wasm: programs 2335, with-IR 0,
   refused 2335`** — every invocation failing, so `refused` there counts broken calls, not selector
   refusals. A number that looks like a measurement and is not one.
4. **`check package.al` crashes under emulation.** rc=135 (signal 7) after ~160 s, no output. So a
   change to `lower.al` cannot be compile-checked locally at all, which is why the class-A deletions in
   §2.4 are staged rather than applied: an unverifiable edit to the emitter is the silently-wrong
   result this document forbids.

**Why none of this can turn the real gate green by accident.** `full.sh:438-442` fails when
`ir_census.sh --gate` prints no `ir coverage per backend:` line, and `:449-453` fails when it prints no
`ir census gate:` line — "absent means the measurement did not happen — unknown, so a failure". A census
that cannot run therefore cannot pass. The same proof-of-work pattern guards `wildcard_arm_check.sh`,
`strict_forms_check.sh`, `corpus_manifest.sh`, `fmt_corpus.sh` and `sweeps.sh`. The gate is safe; what
is unsafe is reading a number printed by a hand-rolled wrapper, which is exactly what happened twice in
this session:

- **the `created`-state false pass, hit twice.** `docker inspect -f '{{.State.Running}}'` is **false
  while a container is still `created`**, and `{{.State.ExitCode}}` is **0 until the process has exited**.
  A wait loop keyed on `Running != true` breaks before the process starts and reports rc=0. This voided
  the entire #1108 splice corpus (`.worktrees/e2e-crash/target/1108-correction.md`), then reappeared
  minutes later in a fresh wrapper written after that lesson was written down — which is the argument for
  keying on `State.Status` and accepting an exit code only at `exited`, every single time, rather than
  trusting the next loop.
- **`mktemp` CREATES its file.** Using `[ -e "$flag" ]` as "the timer fired" is true from the moment of
  creation, so a `timeout` shim built that way returned 124 for every command including `sleep 1` under
  a 5 s cap. Remove the file after creating it; existence then means exactly what it is being read as.

Both are the same shape: **a sentinel that is true before the event it stands for.** The gate's
proof-of-work lines exist to catch this class; a scratch harness has to re-derive it, and did, twice.

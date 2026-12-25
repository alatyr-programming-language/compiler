# The shared IR: measurements and method

This file holds the measurements behind `docs/ir.md`. They were moved here unchanged on 2026-12-25 and
keep their section numbers, so a citation of `docs/ir.md` §2.4 is §2.4 below. Every number is true of the
commit and date it names, not of the current tree; the current state is `docs/ir.md` §0. A section number
other than §2.x and §9.x below refers to `docs/ir.md`.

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

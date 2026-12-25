# One type id and one place for the IR builder

Status: **design, not implemented** (2026-12-25, tracking issue #2475). It changes how `src/ir/build.al`
works inside. It does not change the IR (`docs/ir.md` §3), the verifier or any rule of the language. Code
references are to `main` at `6fcefcbd`; each measurement names its own date or commit.

Contents: [1 Why](#1-why) · [2 The type id](#2-the-type-id) · [3 The place](#3-the-place) · [4 Layout
agreement](#4-layout-agreement-with-legacy-code) · [5 Constraints](#5-constraints) · [6 Steps](#6-steps) ·
[7 When to stop](#7-when-to-stop)

---

## 1. Why

The IR itself has a small, closed set of operations. The builder has no such set for the two questions every
construct asks: *what type is this* and *where is it in memory*. Each new construct answers them with a
private record and private read, write and address code. `build.al` grew from 9 205 lines on 2026-12-05 to
11 299 on 2026-12-25.

**What is still legacy.** Hosted gate run 51819400553 (`43bd30e2`, 2026-12-25) counted x86_64 functions that
`emit_fn` still emits:

| set | functions | legacy | generic instance | not built | selector refused | other |
|---|--:|--:|--:|--:|--:|--:|
| `src/` | 5 774 | 98 | 24 | 73 | 1 | – |
| `lib/` | 1 090 | 935 | **747** | 103 | 72 | 13 |
| corpus | 5 008 | 1 916 | 202 | **1 610** | 47 | 57 |

The two large numbers have different causes:

- **`lib/` waits for types.** A probe build of `d01a2ac9` (2026-12-21) recorded the first refusal of each
  legacy instance, also 747 of them: 455 have a body that spells a type parameter or holds a comptime
  construct or lambda (`CInstSpell`), 214 a type argument the builder does not take (`CInstTArg`), 43 were
  recorded at the selection step as not built, 33 at the signature (`CInstSig`) and 2 on other causes. A
  first refusal is not the only one: in a probe over the whole corpus, slice 4 of #1994 skipped the
  `CInstSpell` check, and 349 of 550 instances then stopped at the signature, many because a generic struct
  such as `Vec(T)` has no layout in the builder (#1798).
- **The corpus waits for many small causes.** A builder census of 2026-12-25, on a lane based on `7a32b837`,
  refused 1 833 corpus functions. Of these 221 are generic templates, which are never emitted themselves.
  The largest causes of the other 1 612 were a qualified callee that does not resolve (117) and a literal of
  a type with no layout (91). Reading a field (86), taking an address (63) and indexing (55) together are
  about one in eight. Those are first refusals again, so this is a lower bound on what places block, and not
  a promise of what the place record will free.

So the type id comes first: it addresses the largest single cause, and the place record holds one. The case
for the place is mainly correctness and size. It stops the growth of private records, and it puts the
question that recent reviews keep finding answered wrongly (§4) in one spot. Its effect on coverage is
smaller and less certain.

## 2. The type id

### 2.1 Today

A type is a span of source text, `IbSpan { s, n }`, or a `(s, n)` pair inside another record. Four problems
follow:

1. **The text is incomplete.** The parser records only the head of some types, so `ib_ptr_type_span` and
   `ib_type_span_full` scan the source for the matching bracket.
2. **The text means something only where it was written.** The same name in two modules can be two types
   (#1734). The builder reads the current module from a global and must prove, with
   `type_span_resolves_alike`, that a spelling means the same in both modules. Where the proof fails it
   refuses the function.
3. **A type can have no text.** `Option(T)` at `T = u8` is spelled nowhere. Slice 4 of #1994 writes
   `Option(u8)` into an arena that lives as long as the process and rebases the address as if it were a
   source span (`ib_inst_agg_arg`).
4. **An instance has at most three type arguments,** as three spans (`IrTArgs`, `IbGenSub`), and a body that
   spells a type parameter is refused (`ib_inst_spells`).

`ir::TySpell` (sema's spelling record) is already half of an answer: it wraps a spelling in pointer, array
and view layers and names the generic declaration whose parameters the text uses. Its base is still text.

### 2.2 The table

`TyId := brand(usize)` is an index into a table that lives for the whole compilation. Equal types have equal
ids, so comparing two types is comparing two integers. An entry is one of:

| entry | holds |
|---|---|
| scalar | the scalar type the language names, from which the kernel type and signedness (`Kty`, `Sgn`) follow. `u8`, `bits8` and `char` are three entries |
| pointer | the pointee's `TyId`, and whether it is `mut` |
| array | the element's `TyId`, and the length as a number |
| view | the element's `TyId`, whether it is `mut`, and whether it is `str` |
| tuple | the components' `TyId`s |
| nominal | the declaration index of the struct, enum, union or brand, and its arguments: a `TyId` for a type, the value for a comptime value. Until values are supported, the resolver answers `None` for them |
| function | the parameters with their modes, the result, and the calling convention |

- A list (components, arguments, parameters) is a range in a second array, so its length has no limit.
- A brand keeps its own entry, because its checks and its conversions depend on it. A query answers the type
  under it; the IR still sees only kernel types (`docs/ir.md` §3.2).
- An alias has no entry: the resolver follows it.
- A **declaration index** is a position in the list sema checked (`sema::set_checked_decls`). The driver
  edits its own list afterwards, so a position in that list is translated before it is used as one here.
- **A type parameter has no entry.** Outside an instance the builder does not build a generic body, and
  inside one every parameter has an argument.

### 2.3 One resolver

One function turns text into an id:

```
ty_resolve(span, module, substitution) -> Option(TyId)
```

- `module` is where the text was **written**, never where it is being used. Resolution happens once, at the
  point where that module is known. The result means the same everywhere, so the proof in point 2 above has
  nothing left to prove.
- `substitution` maps the enclosing generic's type parameters to `TyId`s. It is a list of any length.
- **The answer `None` is explicit.** It covers a name that does not resolve, an ambiguous name and an
  unbound type parameter. The builder refuses the function and names the cause. No path turns `None` into a
  word, a size of 8 or an empty type: #1851 and #2471 are that mistake in the legacy emitter.

The builder does not ask the resolver what the type of an *expression* is. Sema decides that (D6,
`docs/ir.md` §8); a converter turns its record (`VTy` plus `TySpell`) into a `TyId` under the current
substitution. A record sema did not make is a gap in sema: it is counted, never defaulted.

### 2.4 What reads it

- **Layout.** Size, alignment, field offset, tag and payload offsets, and the layout tier are asked by
  `TyId`. `lower_layout` stays the only authority. At first these queries are wrappers: an entry keeps one
  spelling and the module that wrote it, and the wrapper asks in that module. An entry made under a
  substitution has no spelling (`Vec(T)` at `T = u8`), so instances need one new `lower_layout` query that
  takes a declaration and its arguments' ids. That query gives `Vec(u8)` the layout the builder has no way
  to ask for today.
- **Instances.** An instance's arguments are a list of `TyId`s. A body that spells `T`, `ptr(T)` or
  `Option(T)` resolves like any other text, under the substitution. The `CInstSpell` refusal for spelled
  parameters goes. Comptime constructs and lambdas in a body are separate work and keep their refusal until
  that work covers them.
- **Labels stay as they are.** An instance's symbol is built from its written type arguments, and legacy
  callers name the same symbol. The written spans therefore stay beside the ids until the legacy emitter is
  gone. The x86_64 selector also reads them today, to choose an instance's result convention
  (`ir::inst_result_decl`). T3 gives it that answer from the result's `TyId`, and after that only the label
  reads them.
- **The monomorphiser, later.** Its collector runs before sema and passes composed arguments as text; that
  is the family of #1851. It can use the same table, because the resolver needs only declarations. This is
  not part of the steps below: it changes which instances exist, so it needs its own issue.

## 3. The place

### 3.1 Today

A name's binding has ten kinds (`IbBind`), kept in nine parallel buffers. Memory positions have a record per
shape:

| shape | record |
|---|---|
| struct, through a frame object or pointer | `IbPlace`, `IbSub`, `IbObj` |
| pointer and its pointee | `IbPtrAt` |
| fixed array of scalars, and its element | `IbArrAt`, `IbElem` |
| fixed array of aggregates | `IbAgAt` (a frame object only) |
| view | `IbView`, `IbVObj` |
| string field | `IbStrF` |
| folded optional cell | `IbFcAt` |
| tuple (in the open chain of #1994) | `IbTupAt`, `IbTupSel`, `IbTupC` |

Smaller helpers, such as `IbCompAgg`, `IbPfx` and `IbSeq`, carry parts of the same. Between them they say
three things: a base, an offset, and a type. Because the records differ, a combination of two shapes (an
array of structs behind a pointer, a tuple in an array element) needs code of its own, and is refused until
someone writes it.

### 3.2 The record

```
Place { base kind, base value, offset, type : TyId, origin, writable }
```

- **Base:** a frame object, a vreg holding a pointer, or a global symbol.
- **Offset:** bytes known when the function is built. A run-time index becomes a new pointer vreg.
- **Type:** what is stored there. The element of an array is a `TyId` too, so arrays of arrays, tuples and
  aggregates need no record of their own.
- **Origin:** whether legacy code can reach this memory (§4).
- **Writable:** from the binding and the path to it (Memory §3.3).

A scalar held in a vreg is not a place. A name bound to one stays a value until its address is taken, as
today.

### 3.3 The operations

| operation | what it does |
|---|---|
| `place_of(expr)` | the one resolver: a name, `.field`, `[index]`, `deref`, a tuple component, or a temporary for a value |
| `field(p, f)`, `component(p, i)` | adds the offset from the layout of `p.type` |
| `index(p, v)` | bounds check, then the element's address |
| `load(p)`, `store(p, v)` | a scalar, at its layout's width and byte order. A `store` into memory legacy code can reach writes the whole canonical word where the slot is a word (`ib_store_slot`, `docs/ir.md` §3.7); the origin decides |
| `copy(dst, src)` | a whole aggregate |
| `address(p)` | a `ptr` vreg; asks §4 whether the address may leave the function |

Every read, assignment, compound assignment, `ptr(…)`, `out` argument, `match` on a place and `for` over an
array uses these. A combination of shapes then needs no code of its own.

### 3.4 Rules

1. **Once, in source order.** `place_of` evaluates the base and each index once. The bounds check belongs to
   that evaluation. `a[i()] += 1` evaluates one place, then loads and stores through it.
2. **Parameters stay first.** The first vregs of a function are its parameters. Evaluating a place creates
   vregs, so it never happens before all of them are declared.
3. **Copies do not overlap by accident.** `copy` into a place whose source may read that place goes through
   a temporary frame object, as aggregate assignment does today.
4. **A folded optional is a layout, not a shape.** An `Option` stored as one nullable word is described by
   the layout of its type. `load` and `store` read that; there is no separate record.
5. **A refusal names its cause.** `place_of` answers `None` only after recording the construct it could not
   take, so the census keeps ranking real causes.

## 4. Layout agreement with legacy code

While some functions are legacy, memory that both kinds can reach must have the layout the legacy emitter of
that target uses (`docs/ir.md` §3.7 and §7.1 rule 1; `docs/ir-slice-3.md` §4 Q4). That check is spread over
about a dozen predicates today, among them `ib_struct_ptr_why`, `ib_struct_param_why`,
`ib_struct_image_why`, `ib_agg_child_why`, `ib_deref_byte_whole` and `ib_arr_addr_agreed`.

They are two different questions, and the design keeps them apart:

1. **What is the layout?** Asked of the type and of the storage class. A module global uses the cells its
   data emitter lays down: an element of a `mut` module array of `bool` is a word, while an element of a
   local `[bool; N]` is a byte.
2. **May this memory be shared with legacy code?** Asked of the type and the origin, in one function:

```
crossing(type, how) -> (the targets where it is not proved, and why)
```

`how` is one of: read or written through a pointer that came from outside, passed as a parameter, returned,
address taken and allowed to leave the function. A local whose address stays inside is never asked.

The builder is shared, so the answer is per target. If x86_64 is among the targets, the builder refuses the
function. Otherwise it marks the function, and the selectors of the named targets decline it. Four such
marks exist already, one per cause (`fn_agg_field`, `fn_deref_whole`, `fn_folded_comp`, `fn_byte_param`),
and one set of targets replaces them. `fn_place_scalar` is not one of them: no selector reads it, and wasm
decides those functions by its caller plan (`ir::ap_set_place`), which stays.

**Why one function matters.** `ib_arr_addr_agreed` asks only for the stride and admits 1 and 8. A local
`bool` array has stride 1 in the IR, but a legacy reader of a `ptr(bool)` takes more than one byte. The
reviews of #2430 and #2465 (2026-12-25) found that programs with a `bool` or `i8` array, or a tuple of
one-byte components, changed to a wrong value by this route, in separate pieces of code. The question
depends on the element's type, not on its stride, and with a `TyId` it can be asked that way once.

The function's rows are today's predicates, moved, not rewritten; a correction is a separate PR with its own
fixture. When a target's legacy emitter is deleted, its rows go with it, and nothing else in the builder
changes.

## 5. Constraints

- **The frozen seed must compile it.** Several records are flat because an `Option` of a struct that holds a
  struct crashed the seed's build (#912, noted at `IbIntOp` and `IbPlace`). #912 is closed and the seed is
  now 0.8.26, but `scripts/seed_forms.tsv` has no row for this form, so nobody has shown that it is safe.
  The first place step tests it. Until then `Place` is flat.
- **Structure first, then behaviour.** A step that moves code to the new form emits byte-identical output on
  all four targets. A step that accepts more programs is a separate PR. The gate alone does not show this,
  because the corpus manifest holds exit codes and output hashes, not emitted text. The proof is a
  comparison of the text the old and the new compiler emit for `src/`, `lib/` and the corpus on all four
  targets. Both compilers read the same source tree, the one before the step, because the step itself edits
  `src/`.
- **A count is not a proof of correctness.** A step that accepts more programs adds a fixture for each form
  it accepts, including one where a legacy function reads or writes the same memory, and
  `scripts/ir_diff.sh` shows no new disagreement.
- **A step that moves one of the compiler's own functions to the IR owes a seed promotion** (`docs/ir.md`
  §7.4).
- **Other lanes.** The open instance chain of #1994 rewrites large parts of `build.al`, and #2427 to #2430
  and #2448 to #2454 change it too. The first `src/` step starts after the chain lands. The text-based
  substitution it adds is what step T3 replaces, and its tests carry over.
- **The last 98 `src/` functions do not wait for this.** They are finished the current way.

## 6. Steps

Each step is one PR or a short stack.

| step | content | output | proof |
|---|---|---|---|
| **T1** | the table, `ty_resolve`, the converter from sema's records | identical | over `src/`, `lib/` and the corpus, every type the builder reads today also resolves to an id, and size, alignment and field offsets agree with the text query; each difference is explained as a defect of one side; then the text comparison of §5 |
| **T2** | layout queries and `IbSt` take a `TyId`; every refusal stays, the module proofs included; bracket scans with no caller left are deleted | identical | the text comparison of §5 |
| **T2b** | the module proofs go, because the id was resolved where the text was written | more functions | fixtures and `ir_diff.sh` as in §5; one fixture per proof removed |
| **T3** | the `lower_layout` query by declaration and argument ids; instances carry `TyId` arguments; the x86_64 selector takes an instance's result convention from the `TyId`, at the call and at the definition; `ib_inst_spells` stops refusing spelled parameters; synthesized text goes | more functions | fixtures and `ir_diff.sh` as in §5; `lib/`'s legacy ceiling falls |
| **P1** | `Place`, its operations and `crossing`, with the existing resolvers converting to it | identical | the text comparison of §5 |
| **P2a** | one `place_of` replaces the resolvers; the records of §3.1 are deleted one by one; every refusal stays | identical | the text comparison of §5; each PR deletes at least one record |
| **P2b** | refusals are lifted, one combination of shapes per PR | more functions | fixtures and `ir_diff.sh` as in §5; the corpus legacy ceiling falls |

T1 is a new module above `lower_layout`, not more of `build.al`. P1 can start once T2 is in.

## 7. When to stop

- **T1 finds many unexplained differences.** Then sema's records or `lower_layout` are less complete than
  this design assumes. Fix that first; do not add a fallback to text.
- **T3 lands and frees fewer than a fifth of the `lib/` instances that were legacy when it started.** The
  chain of #1994 will have taken some of today's 747 by then, so count again first. A smaller result means
  types were not the main obstacle behind the first refusal. Measure the new first refusals before starting
  on places.
- **A P2b step needs a new record for a shape.** Then `Place` lacks something. Change `Place`, or stop and
  write down why it cannot hold that shape.

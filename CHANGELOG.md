# Changelog

What a *user of the toolchain* would notice. The full record of how the compiler got here is its git
history and `seed/HISTORY.md`; this file is the short version, aimed at someone deciding whether a new
build changes anything for them.

## Versioning policy

The compiler is versioned independently of the specification, and it **cites** the spec revision it
conforms to. Those two numbers move for different reasons and must not be conflated: a spec revision
can land without any compiler change, and the compiler changes constantly without the language
moving at all.

- **MAJOR** — a program **the specification calls valid** no longer compiles, or produces a different
  result. Also: the spec revision this build conforms to moves by a major. The qualifier is doing real
  work: this compiler has accepted many programs the specification declares invalid, and refusing one
  of those is a defect fixed, not a break — see PATCH.
- **MINOR** — new surface: a construct that used to be rejected now works, a backend gains a shape,
  a CLI verb or flag appears.
- **PATCH** — a defect fixed with no new surface, or a diagnostic improved. A **silent wrong value**
  turned into a correct one, or into a loud failure, is a PATCH even though its effect on a program
  can be dramatic; that is the class this project treats as most urgent. **Newly rejecting a program
  the specification declares invalid** is also a PATCH: the defect was accepting it, and someone whose
  code stops compiling for that reason was relying on a bug. Say so in the entry, so the reader can
  tell this case from a break.

Two things that deliberately do **not** move the version: making an existing rejection *louder* or
better-located (the program was already refused), and any change under `scripts/` — the gates are
how this repository proves itself, not part of what it ships.

## When the version moves, and the tag that records it

**The version moves on a seed promotion, and only on one.** `package.al`'s `version` field is the
compiler's identity; a promotion replaces `seed/alatyr` with a materially different compiler, and two
promoted builds reporting the same number is exactly what a version exists to prevent. Between
promotions the number stands still and `## Unreleased` accumulates, so the number identifies a seed
generation together with the tree that seed reproduces — not an individual commit.

`scripts/fixpoint.sh` enforces the pairing: `package.al`'s `version` must equal
`current-seed-version` in `seed/VERSION`'s CURRENT SEED block. It fires on a disagreement in either
direction — a promotion that forgets the bump, and a `package.al` bump made on its own — before it
builds anything. The fixpoint itself would not catch either: the version IS part of the emission (a
compile-time constant, TOOL-21), but changing it moves the seed's output and Stage1's identically, so
they stay byte-equal. The third way it could break — both fields agreeing while the seed answers a
different thing, which is what #586 recorded — is now checked too: the same stage runs
`./seed/alatyr --version` and refuses unless the answer equals `current-seed-version`, so the claim is
measured against the artifact rather than against another claim. On a host that cannot execute the seed
(it is a static x86_64 ELF) that half **skips and says so in its verdict line** — a skipped check is not
a passed one — and it runs for real on x86_64 Linux, the gate box and the `gate.yml` runner.

**The bump comes first, before the stages are built.** `src/cli.al`'s `cli_version` answers
`app.version`, which TOOL-15 injects as a compile-time constant, so a compiler reports the version of
the tree it was **compiled from** — not the tree it is committed into. Bump, then build, then
promote, and the frozen Stage2 answers the number it is released under. Bumping inside the promotion
commit freezes a Stage2 compiled from the previous tree, and that seed answers the previous version
for the rest of its life: `seed/alatyr` on `main` is recorded, released and tagged `v0.2.0`, answers
`alatyr 0.1.0`, and contains not one occurrence of the string `0.2.0` — where the Stage1 it builds
from that same tree contains 35, one for each embedded copy of the version constant.

The order is fixpoint-safe, measured on a throwaway worktree rather than argued: `package.al` and
`current-seed-version` at a test `0.2.1` over the untouched 0.1.0-answering seed still gave
`seed == Stage1 == Stage2` at 1 224 447 GAS lines, with Stage1 and Stage2 byte-identical and both
answering `alatyr 0.2.1`. The version constant is 35 embedded copies of the string, one differing
byte each; the fixpoint compares two compilations of the same tree, so those 35 bytes move in both
emissions at once — which is why the fixpoint cannot police the version and the seed-identity check
has to.

A promotion therefore happens in this order, and the gate is red if any step is missing.

**Before the stages are built:**

1. `package.al` — the new `version`.
2. `seed/VERSION` — `current-seed-version` moves to that number, in the same step. Not later:
   `scripts/fixpoint.sh` compares it to `package.al` before it builds anything and exits 6 on a
   disagreement, so a bump on its own cannot reach a build at all.
3. `scripts/package_cli_test.sh` — its expected `alatyr <version>` line. This is the one that gets
   forgotten. It hardcodes the `--version` output of a **stage**, so it goes stale the moment
   `package.al` moves and fails the gate with a diagnostic that never mentions the version.

**Then Stage1 → Stage2 → Stage3 are built from that tree** and validated as `AGENTS.md`'s
Reproducibility section and `.agents/skills/alatyr-integrate/SKILL.md` §3 require.

**Then the promotion itself:**

4. `seed/alatyr` — the promoted Stage2 binary, which now answers the new version.
5. `seed/VERSION` — `current-seed-sha256` moves to the promoted digest, and the entry with the three
   stage hashes and the **read** delta is appended to `seed/HISTORY.md` (#1130). The entry is the reviewable part: it lands in the
   promotion PR, where a human can read the delta before it becomes history.
6. This file — `## Unreleased` becomes `## <version> — <date>`, the `changelog.d/` fragments are
   released after its own entries and deleted (#1566), and a fresh empty `## Unreleased` opens above it.

All six land in **one commit**. Between step 1 and step 4 the working copy carries a version the
committed seed does not answer, and `seed/VERSION`'s two CURRENT SEED lines describe two different
compilers for a moment — the digest the old one, the version the one about to be frozen. That split
exists only in the working copy, and the atomicity of the commit is currently the only thing keeping
it out of a published tree: the measurement above passed the complete seed-identity check with both
fields at `0.2.1` over a seed answering `0.1.0`, because only the digest side of that block is
checked against the artifact. Do not commit the intermediate state, and do not "fix" it by moving the
bump back into the promotion commit.

**The tag.** After the promotion lands, an **annotated** tag `v<version>` goes on the promotion commit.
It is created after the merge, so nothing reviews its message — which is why the tag carries the digest
and never the primary record:

```
git tag -a v0.2.0 <promotion commit> -F - <<'EOF'
alatyr 0.2.0

<one paragraph: what this generation of the compiler does that the previous one did not>

Stage1 == Stage2 == Stage3, GAS <n> lines
GAS SHA-256:    <hash>
binary SHA-256: <hash>
Promoted stage: Stage2
Gate: e2e <n>/<n>, corpus <n>/<n>, formatter clean, idiom new=0, sweeps clean
Spec revision: <revision this build conforms to>
EOF
```

The full delta audit stays in `seed/HISTORY.md`. A tag is not in the input tree — a source tarball loses
it, and a tag can be moved with a force-push — so it is navigation, not the record.

Two numbers that are **not** the compiler's version: the specification revision (this build cites it,
`README.md` carries the badge) and the seed lineage in `seed/HISTORY.md`. The specification's own tags
(`v1.0.0`, `v1.1.0`, …) live in the sibling repository; a `v1.1.0` here would mean something else entirely.

## Where a new entry goes

A new entry is a file of its own, `changelog.d/<issue>-<slug>.md` (`changelog.d/README.md` gives the
shape), never a line added under `## Unreleased` below (#1566). Every PR appending at that one anchor
made any two of them conflict. `scripts/promote.sh` releases the fragments with the version, after the
section's own entries, and deletes them. `scripts/changelog_fragments.sh --check` refuses a line added
under `## Unreleased`. The entries already there stay until the next release.

## Unreleased

## 0.10.0 — 2027-01-01

- On wasm an enum literal with a struct payload, passed as an argument (`f(Option(S).Some(S(…)))`), carries
  the payload; the callee read a field of it as the variant and ran no `match` arm, without a diagnostic.
  A field read of such a payload binding still traps there (#1505, Control Flow §5.3). PATCH.
- **Codegen (x86_64): a store through a pointer to a struct with fields narrower than a word writes the
  field's own bytes** (#1790). `p.f = v` stored a whole word at the field's word index, over another field
  or past the object. A `mut` module global of such a struct now has the same layout (Types §6.1) for a
  direct access, a copy of it and a pointer to it, so each sees what the others wrote; before, a read
  through a pointer, `in out G` and `t := G` answered other fields. A global that holds the struct in an
  array, in another struct or in an enum payload has it at that layout too, `f32` fields included.
  Such a struct as a field of a struct of whole words (`T(k = 1, s = G)`) is read and stored at the same byte
  layout, `t.s.f`, `mk().s.f`, `xs[i].s.f` and `p.s.f`; before, every field after the first answered another
  value. `p.s = G` copies the whole struct instead of its first word, and `p.s.f = v` through a pointer
  parameter compiles.
  A struct field of such a global (`x := G.s`, a payload, `f(G.s)`, an `in out` argument) is copied from or
  bound at its own place, and `v.xs[i].f` of an array field reads and stores the element's own bytes. A
  module global of an enum whose variant holds a struct of more than one word beside another value is refused
  with its line: the arm would bind other words.
  An `out` / `in out` argument is the address of the place itself, at any depth (`f(g[1])`, `f(g[1].s)`,
  `f(p.xs[1])`), or it is refused with its line; before, the first word of the value could be passed as the
  address. The same places passed by value (`f(g[1])`, `f(xs[1].s)`) are a copy. `deref(p) = v` moves exactly the
  bytes of the struct from every kind of value, `return v.w.s` returns the struct, and an `f32` field of a
  struct with narrow fields, `@packed` ones included, reads back what was stored.
  An array of narrow structs in a module global, or in a field of a struct of whole words, is refused as an array
  argument: its elements lie at another distance than an array parameter reads them.
  A whole struct stored to a field or element at any depth (`x.xs[i] = S(…)`, `g[1].s = mk()`) moves exactly its
  own bytes, and `q := ptr(mut g)`, `ptr(mut x.s)` and `ptr(mut xs[i])` are pointers to the struct, so `q.f = v`
  stores through them. The struct read out of such a place (`c := x.xs[1]`, `Some(x.s)`, a branch value, `return
  g.s`, `for e in v` over a parameter) comes whole. In a variant of several values each value has the one word its
  match arm reads, and a struct that fits it is bound with its fields; before, a value after an empty or a long
  struct was read from another word, and the fields read 0.
  A field `xs : [u8; N]` of such a struct is read and stored through a pointer at its own bytes, in a global and in a
  local; it was reached at the word offset, over another field or past the object. An enum stored two or more
  structs down (`G.w.s = Some(9)`) keeps its payload in a global. A store evaluates its place before its value
  (Memory §1.6), a scalar's too (`g[f()].s = h()`), and checks the index of the element it stores after the value
  (Types §6.4). A whole array stored to a field through a pointer or an `in out`
  parameter (`p.xs = [1, 2]`) is refused with its line; it wrote one zero word, for a short array over what follows
  it. An element of a view of such structs (`f(v[1])`, `f(b.v[i])`) is bound as an `out` / `in out`
  argument; `f(deref(p)[1])` is refused with its line. A view `G[lo..hi]` of a global array of structs or enums
  points at the elements, where it read the first one as an address; it is refused with its line when the
  elements are narrow and the global keeps them further apart than a view steps.
- **A store into a deeper place is a store (#1992, Grammar §3.3).** `h.hs[i].v[j] = v`, and any other place of
  two or more steps that no narrower rule read, was taken for a discarded value: the store and every statement
  after it in the block were dropped without a diagnostic. The store is now made and the block runs on.
- **Values the x86_64 back end got wrong are right (#1992).** Elements of a `[S; N]` parameter of structs, arrays of
  `str` passed and read, and views whose elements are structs, enums or views answer their own values; the
  arguments a `...T` gathers are evaluated in source order (OP-10); a tuple local in a loop no longer overwrites an
  outer one of the same name. `bitcast` between two structs or two enums runs on aarch64, riscv64 and wasm.
- **More programs build (#1992).** `fs[i](x)` of an array of functions, `[u8; N]` and `[i8; N]` results that are
  literals or forwarded calls, word arrays as results, and tuples inside tuples. An array result needs every function
  that may call its function built from the shared IR too; otherwise the program builds, or is refused, as before.
- **A discarded wide result no longer overwrites memory (#1992).** A call written as a statement whose result is a tuple
  or an enum of eight words or more reads its own arguments.
- **A slice's own words read right for every element type (#1992).** `s.ptr`, `ptr(s)`, `s.len = n`, `s.ptr = p` and
  the same through a struct field answer for slices of structs, enums, `str` and slices, where several of them gave a
  wrong value or crashed.
- **A store to the `len` or `ptr` of an `in out` view reaches the caller's place (#1992).** `s.len = 1` on an `in
  out s : str` or `Slice(T)` was lost, or wrote the word beside the pair, on x86_64; so was the store of a callee
  called by name with `deref(p)`, `t[i]`, `t[i].key` or a `str` global, and `G.len = 1` on a `str` global itself.
  An annotated copy `z : Slice(T) = s` of such a parameter is the caller's pair, as `z := s` is. Through a type
  argument written `[u64]`, which passes the address of the elements, a store to `s.len` or `s.ptr` wrote over the
  caller's data and is now refused with its source line. A field store the emitter cannot place is refused with its
  source line too, and so is an element of a module-global `[str; N]` given to an `in out` parameter. A call through
  a function value (`f := cut; f(t[1])`) still loses the store (#2519).
- **A view named by an alias is passed as before (#1992).** `V := Slice(T)`, `in out s : V` keeps the form it had,
  with its known wrong answers (#2519). A field that is a view of pointers in such a package holds the first two
  elements of a local view, as before. A view taken from a tuple, an element of an array of structs, a field of a
  generic struct or a payload, and handed on to a parameter that takes the elements, answered right before in some
  forms and is wrong now (#2519).
- **A view given as a type argument, and a view of pointers (#1992).** `f := fn(U : type, in out s : U)` called
  `f(Slice(P), t)` with a view local `t` of structs or enums crashed or lost the store on x86_64; on the default
  route its elements are now read, stored and addressed (`ptr(mut s[1])`) in the caller's array. A function that
  passes such a view on to a parameter written `[P]` or by an alias keeps the form it had. Under `x86-legacy` it still
  crashes (#2519). A store into its `str` element is refused
  with its source line. A copy of a `Slice(ptr(P))`, a field read through an element of it
  (`s[1].a`, also of an array or a tuple of pointers), and an array element, a field or a place behind a pointer
  given to an `in out e : ptr(P)` parameter reach the pointer; they read or wrote the word beside it.
- **An element of a view of structs or enums is stored in the caller's array (#1992).** `z : Slice(P) = s; z[1]
  = v` and `s[1] = v` for a parameter written `s : Slice(P)` were refused or lost on x86_64. So is a `str` literal, a
  slice of a `str`, a view local or the `str` a named call or a field of a local or a parameter gives, stored into an
  element of a `Slice(str)`: it wrote the pointer and kept the old length; any other `str` value still does
  through a parameter (#2519), and is refused through a local declared `z : Slice(str)`.
- **A field read or stored off a local that is held as one plain word is refused with its source line (#1992).**
  `x := if c { s[1] } else { s[0] }; x.v`, and `for p in ps { p.v }` over pointers to structs, used the slot beside
  the local. It is refused also where it is never reached.
- **An element of a generic struct, and a struct named `Slice` (#1992).** An element of a view
  written `Slice(Bx(T))`, an instance of a generic struct, still is not stored right (#2519). A struct of the
  program's own named `Slice` is a view only with exactly two fields, `ptr` first and `len`
  second. A literal of a
  generic struct or enum stored through a pointer (`deref(p) = Bx(T)(k = 1, v = v)`) moves the whole of a `T` of
  two words or more; it moved one word. A
  variant that holds such a value beside another payload value (`E(T).A(1, v)`) is refused with its source line.
  That includes programs that never read the wide value and answered right before (`E.Bad(42, "message")` read
  by `Bad(n, _)`). A field of that wide value read in a `match` arm (`A(n, y) => { y.a }`) is refused too, also
  where the arm is never taken.
- **A struct with fields narrower than a word is stored through a pointer at each field's own width** on
  x86_64 (#2456, Types §6.1). `p.z = v` and `p.x = v` on such a struct wrote a whole word at another
  field's place, which changed the neighbouring fields or crashed the program (#1790). Still wrong: such a
  store in a function that the shared IR does not build. PATCH.
- On x86_64 a `match` whose arms are `str` values from different places (`0 => { "none" }; 1 => { APP.version }`)
  now builds; it was refused at the build before. The length of a constant struct's `str` field
  (`APP.version.len`) is that of the string instead of 0 (#2457, Control Flow §5, Comptime §1.1). PATCH.
- **`alatyr aarch64-ir` builds a call by argument names, a call that omits its allocator, and the `at` and
  `index_set` operators (#2576).** A function with one of these was refused. The arguments run in the order written.
  A method that several types of a module have is chosen by the type of the receiver. Two forms are refused, at the
  place of the call or the operator: a call of a name with several functions, one of which could take it with its
  allocator left out, where the type of the first argument does not settle which one is called; and a call that takes
  a default whose names the calling function may read otherwise (#2422). In a function with
  a local named like a module-level value (#432), some calls of the first form are refused that build when the local
  has another name.
- **A named call evaluates its arguments in the order written (#2584).** `sub(b = f(), a = g())` ran `g` before
  `f`, because the arguments were put in parameter order first; Functions §5.4 orders them as written. Where the
  two orders can be told apart, the call goes through a function the compiler makes, whose parameters stand in the
  written order; every other named call compiles as before. Refused with the callee's line: a call that leaves a
  parameter to a default which would run before a written argument, unless their order cannot be seen (which runs
  first is open in the specification, spec #290): beside a default that is a call, an argument may not be a call, may
  not run a conversion or an operator the program defines, may not trap (`n + 1`, `t[k]`, `u8(n)`) and may not read
  what the default could change; one with effects out of order to a variadic
  callee, to a callee with a type parameter of its own name, or where two overloads take the same names; and named
  arguments in a call of a local function value that hides a function of its name.
- **A named call, a call that omits its allocator and a call that is passed a capturing closure mean the function
  their name is bound to in the calling module (#2584).** Each took the last function of that name in the program,
  so another module's defaults, parameter order or body could get into the call without a diagnostic.
- **A named call may be written over several lines, with comments and with any string in an argument (#2584).** The
  argument names were found by a scan of the text, which refused the first two and could crash the compiler.
- **A named call is a call wherever it stands in a function (#2584).** Inside an array, tuple or enum literal,
  `two(b = 1, a = 2)` could compile to a wrong value; in an assignment to a field or an element, an index, a `break` or
  a default it was refused.
- **A closure keeps the value a captured variable had where the closure was built** (Memory §6.1, §6.4, #2598).
  A captured variable was read, by its name, at each call: a later assignment changed it, and an inner scope or
  the function the closure was handed to could put another variable in its place. A call of a capturing closure
  inside a `match` arm, a struct, enum or array literal, a value `loop`, a `bitcast` or the index of an
  assigned element passed no captures at all. A lambda that read an outer variable only inside a `loop`, `if` or
  `match` used as a value did not capture it. All of these gave a wrong value with no diagnostic.
- **A closure's name follows its scope** (Declarations §6.1, #2598). A `match` payload, a `for` variable or a local
  of another block with the closure's name is no longer taken for the closure and refused as "used as a VALUE".
  That refusal now shows the line of the use. Where such a variable is read and a further declaration of the same
  name may have taken its slot (#432), the program is refused at that declaration, on every target; this includes
  some programs main answers right. The same holds for a variable of the closure's body that has the name of a
  captured one.
- **A name inside a type argument is no capture, at any depth** (Memory §6.1, #2570, #2598), also where a named
  call writes it (`pick(T = u64, a = 2)`). A closure with `size(Slice(u8))` or `f([u64; 3], a)` in it was refused
  with "unbound name", or gave a wrong value.
- **Capturing a variable that has no value yet is refused where the closure is built** ("unbound name", Types
  §9.4, #2598), even when it is assigned before the first call: the capture reads it there.
- **A captured variable has a place of its own where another variable of the function takes its name** (#432, #2598).
  A variable's place is found by its name, so `s := S(...)`, captured, then `s : u64 = 3` in an inner block and `f(s)`
  gave a wrong value or trapped. A captured variable of a certain type that another one hides is now told apart from it.
  Four kinds are not, and there a further declaration of another layout is still refused where it is
  read ("declared again with another layout", or "may have another layout" where it cannot be told): a variable
  that gives an array type its length or that `dyn_over` puts in an environment, one a lambda with a call by that
  name reads, and one that an inner variable of the same struct, `str` or float type hides too. Some programs the
  wasm target answered right are refused for the last one: rename the inner variable.
- **A captured float is a float where its declaration shows it** (#2598): a literal, arithmetic, an item, a field, a
  value `if`, `match` or `loop` of such, `deref`, `?`, a conversion and a call, also a generic one. It was read as an
  integer. A float that comes from a `match` payload, a tuple, a field of a generic struct or a method call is still
  read as an integer, unless its type is written.
- **A variable captured for a named call has a type, or is refused** (#2598). Such a capture was once an unbound
  name. Where the declaration shows no type (`c := match o { Option::Some(v) => v; ... }`), or only a type parameter of
  the function, the program is refused at the capture: write the type. So is one captured for a named call of an
  overload set that has a generic member.
- **A captured parameter keeps its type** (#2598): an `f64` one, or an alias of it, was read as an integer, and an
  integer one was not passed on aarch64 and riscv64.
- **A captured variable that another one of its name hides keeps the type its own declaration shows** (#2598), where
  that type and its layout are certain: a number, `bool`, `char`, float, `str`, struct, enum, a slice of words, `str` or
  `u8`, and a local array or tuple whose elements are all of a whole word or `bool` and that the closure reads by its
  parts. A captured number has the type the program gives it, not the one the closure returns: in a closure that
  returns `u64`, `c := -3` is below zero.
- **Any other capture is passed as before, not copied** (#2598): an array or a tuple with narrower or wider elements,
  one that is a parameter or a copy of another variable, one read as a whole, and a variable whose type its
  declaration does not show. It has the type another variable of its name lends it, and is refused where it was. If it
  is written again behind the closure, the program is refused ("capturing a non-scalar local"). A by-value
  argument is no write, and neither is a call before the closure whose function keeps no address of the variable.
- **A closure that mixes a captured `i64` with a `u64` is refused** ("implicit signed/unsigned conversion", #2598), as
  the same mix is outside a closure: a captured parameter, and a hidden variable whose value is signed or a number that
  may be below zero, also through another variable (`mut a := 3`, `a = 0 - 5`, `c := a`), and a signed capture returned
  where a `u64` is due.
- **A closure given to a function whose name another module has too** (#2598) is checked and copied for against the
  function the call reaches, no longer against the first one of that name.
- **A closure whose only capture stands in a value `if` with statements can no longer be handed to a function**
  (#2598). The capture was not seen, so the closure passed as a non-capturing one.

## 0.9.0 — 2026-12-30

- **`alatyr aarch64-ir <file.al | package.al>` emits an AArch64 program from the shared IR alone (#2188).**
  Two modules of a package may each have a function of the same name: the `aarch64` verb drops every
  module but the entry one of such a package, and its program traps at the first call into another module.
  A function the IR path does not support is a located line on stderr, with nothing on stdout and exit
  status 1. The `aarch64` verb is unchanged.
- **`alatyr aarch64-ir` passes the ninth and later argument words on the stack (#2189).** A function with
  more than eight parameter words, and every call of one, was refused.
- **`alatyr aarch64-ir` emits generic instances (#2190).** A program that called a generic function was
  refused at the call. The instance is built and named as x86_64 does; one the shared IR does not build is
  a located line that names it.
- **`alatyr aarch64-ir` returns an aggregate of more than eight words (#2194).** The caller passes the
  address of the result in `x8` (ABI appendix §4.4). A function with such a result, and every call of one,
  was refused.
- **`alatyr aarch64-ir` writes Mach-O assembler text for a package whose target is `Machine.Macos` (#2206).**
  Apple's `as` takes it and `ld -lSystem -e __start` links it. An `@abi(syscall)` declaration the
  program calls is refused (ABI appendix §5). The verb refused the target before.
- **`alatyr aarch64-ir` calls `@extern` functions (#2208).** At most eight integer, `bool` or pointer parameters
  and such a result, by the target's C ABI. A program with such a call also emits every `@export("name")`
  function. Refused are an export C could not call that way or that the verb cannot emit, two symbols of one
  name, a signature type whose name the program declares twice, and an `@extern` with an `@abi` other than `c`
  or `aapcs64`. A function that called an `@extern` one was refused.
- **`alatyr aarch64-ir` calls C variadics (#2210).** An `@extern @abi(c)` function with `args : ...` takes
  integer, `bool` and pointer arguments, at most eight in total: in registers on Linux, the rest on the stack
  on macOS. A function that called one was refused.
- On aarch64, riscv64 and wasm, a function with a float traps where a block's local or a `for` variable
  would share the place of the local or parameter it hides and give a wrong value (Declarations §6.1). It
  is built where the hidden one is not read again or is written first (#2297).
- A bare call means the nearest binding of its name when that is a type or a brand from a listed
  projection, a parent module's alias of another function, or a name after `..`, also where the only
  function of the name is in an unrelated module (Modules §3, Declarations §6.1). It ran that function, a
  wrong value (#2382).
- On x86_64 a generic call that leaves its type argument out gives its struct result; it was read as zero
  (`g(w).v` with `g := fn(T : type, w : T) -> T`, #2557).
- **An argument of a generic call is checked against the function the call names (#2562).** `vec::free(u64,
  nope)` with an undeclared `nope` was accepted, because another module's generic `free` has a type
  parameter at that position.
- **A local lambda may pass a primitive type to a generic function (#2570).** A lambda with
  `pick(u64, x)` in its body was refused as `unbound name`: the type's name was taken for a captured
  one.

## 0.8.30 — 2026-12-26

- A message or an assembly comment that names a standard-library file spells its path without `..`
  (`<root>/lib/base/process.al`), so the same compiler gives the same assembly from any directory of its
  installation (#1992).
- On x86_64 the shared IR builds functions of type `Never`, the calls of them and a program's own `_start`
  (#1992, Control Flow §3, Stdlib §4.2). A branch that ends in `exit(…)` may stand beside one that gives a
  struct, a `str` or an array; such an `if` was refused for a local.
- On x86_64 a program's own `_start` calls functions with the stack aligned to 16 bytes, as ABI §3.2 asks. It was
  misaligned by 8. This holds for a `_start` the shared IR builds; one it cannot build yet is as it was.
- The compiler reads a token's kind without copying the token, and compares a word only with the keywords of
  its length, so a small program compiles in about a fifth less time (#2070).
- Types are recorded only for the standard-library declarations a program can reach by name, each module is
  lexed once, and the first parsing pass no longer reads the library's function bodies. Together with the two
  changes above, a small program compiles in about half the time (#2070).
- On x86_64 `hash(s)` with a `str` and no type argument compiles beside the derived operations; it was refused
  as "omits its comptime type argument" (#2516, Functions §2.4). The `HashMap` operations are built by the
  shared IR.
- **`for x in a` no longer crashes the compiler** beside an `@owning` value, after its discharge, in a
  `defer`, or under `@limits(no_unchecked)`: four scans of a function's statements read the upper bound
  that such a loop does not have (Control Flow §6, #2551).

## 0.8.29 — 2026-12-26

- **`%` and `%=` with an `f32` or `f64` operand are refused, at the operator (#778).** Concurrency §7.8
  (OP-11) defines the remainder for integers only. Such an expression compiled and answered a value that
  is no remainder, on every backend; it is now a compile error in run-time code, in a constant
  expression and inside `unchecked`.
- **A hexadecimal floating-point literal builds on x86_64 (#1342).** `0x1.8p+1` reached the assembler as
  written, which the assembler refuses; the compiler now writes the bits of its value.
- **An integer converted from `unchecked (e)` over an `f64` is the value of `e` on x86_64 (#1580).**
  `u64(unchecked (x))` answered 0 for `x = 7.0`.
- **An `f32` in memory is built by the shared IR on x86_64 (#1992).** Struct fields, enum payloads, array and
  slice elements, `out` / `in out` places and values behind a pointer hold the four bytes of the single. A
  struct of two `f32` fields sharing a word now reads back the values stored in it.
- **An `f64` in memory is built by the shared IR on x86_64 (#1992).** Struct fields, enum payloads, array and
  slice elements, `f64` places passed as `out` / `in out`, and `f64` values behind a pointer no longer send
  their function to the legacy emitter.
- **A function with `f32` or `f64` parameters or a float result is built by the shared IR on x86_64 (#1992).**
  Its body then follows Concurrency §7: an `f32` parameter is an `f32`, and its arithmetic rounds at `f32`.
  Generic functions instantiated at `f32` or `f64` are built too.
- **Conversions between integers and floats are built by the shared IR on x86_64 (#1992).** An integer is
  rounded once at the target's own format, so a `u64` above 2^63 and an `f32` no longer pass through a second
  rounding, and a float out of the integer's range, or a NaN, traps in checked code.
- **A module value of a floating-point type is built by the shared IR on x86_64, and holds its value (#1992, #2207).**
  A `mut` global initialized by an integer literal (`mut G : f64 = 3`), a negated literal or a brand constructor
  over a float now holds that value; its cell held a wrong word. An `f32` one is rounded to `f32`.
- **`f32` and `f64` arithmetic on x86_64 follows Concurrency §7 inside a function (#1992).** A function whose
  floats are locals, literals and the results of `+ - * /`, `-x` and comparisons is built by the shared
  IR. An `f32` operation now rounds at `f32` (`16777216.0 + 1.0` is `16777216.0`; it was computed as an
  `f64`), `-x` of `0.0` is `-0.0` (it was `+0.0`), and a floating-point literal, a hexadecimal one
  included, is converted from its text once, to the nearest value of its own type.
- **A floating-point operation the x86-legacy emitter cannot do is refused, at its line (#1992).** In a function
  the shared IR does not build yet, `+ - * /`, a comparison or a conversion over an element or a field reached
  through another place (`a.r[2] - a.r[1] > a.r[0]`, `u64(p.xs[i])`) was computed on the bits as integers, or
  stopped as an internal error. The message says to bind the operand to a local first.
- `w = f(w)` over a struct or enum wider than eight words no longer answers a wrong value on aarch64 and
  riscv64: the result is written beside `w` and copied to it after the call (#2031).
- Name resolution reads the list of a projection `(a, b) := m` once instead of once per lookup, so a package
  with long projections builds in much less time (#2070).
- **`print` with a `{}` template is built by the shared IR** (#2502, Functions §7.1). On x86_64 the bytes after an
  escape are no longer lost: `print("a\tb{}\n", x)` printed `a<TAB>b{` and dropped the argument. A hole over `s.len`,
  `xs.len`, a tuple component or a value-`if` is rendered where it was refused, and `u64` arithmetic above the signed
  range prints as unsigned. A function the legacy emitter keeps for another reason still has the old expansion (#2501).
- On aarch64, riscv64 and wasm a payload binding of a `match` in a package no longer takes the type of an
  unrelated name, which could make a comparison or a width wrong with no diagnostic (#2509).

## 0.8.28 — 2026-12-26

- **`alatyr fmt` keeps every comment** (#397, Tooling §4.3.4): a comment inside a body stays above the line it
  documents, or one space after it. A trailing comment stays on the first line of a construct that is laid
  out on several (#1554, TOOL-26), and on its own link of a member chain (TOOL-33). A second `fmt` changes
  nothing, also when the file has no final newline.
- **`alatyr fmt` writes an empty block as `{}`** (Tooling §4.3.2), no longer on two lines.
- **`alatyr fmt` no longer writes `mut`** before a binding below a name that ends in `mut` (`x := is_mut`).
- **`alatyr fmt` no longer writes a different program** (#1395, #654, #2142, Tooling §4.3): each formatted
  declaration is compared with its source. One that `fmt` cannot rebuild, such as a `module` line or some
  `comptime match` arms, is left as written and reported on standard error, and so is the rest of a file whose
  declarations it cannot tell apart. An OR-pattern of a statement `match`, a `return` without a value, `~x` and
  the operand of `unchecked` keep the form they were written in.
- **A list or operator chain with an element laid out on several lines is wrapped** (#1553, TOOL-25), one
  element per line, and so is the list around it.
- **A `return`, `break` or `continue` that ends its line ends its statement** (Grammar §2.6): the next line is
  no longer read as its value or its label, which changed the program or refused it.
- **A bare `return` in a body with a result `-> T`, and a bare `break` out of a `loop` whose value is used, are
  refused with the line of the keyword** (Functions §3.4, Control Flow §7.2, §7.3), also when written `return;`
  or `break;`. Such a program built and answered a wrong value, or stopped with an internal error. Write the
  value on the line of the `return` or `break`.
- **Codegen: a comment that names a function no longer changes its code** (#1565). The scan that finds the
  callers of a fixed-array parameter function counted words in comments, so mentioning the function there
  held it to the legacy emitter, where a parameter shadowing a module constant answered the constant.
- **Codegen: a module global array can be an array argument** (#1660). An immutable one crashed on x86_64;
  it is now passed by a copy, as Functions §4.1 has it.
- **Codegen: `ptr(G)` of a module global is built by the shared IR** (#1995). An immutable scalar or
  struct global had no storage on x86_64, so `deref(ptr(g))` read a frame slot (#1706); it now has one
  read-only cell, and every `ptr(g)` in the program is that address. A function that takes a global's
  address no longer falls back to the legacy emitter, which also answered wrong values for the code around
  it (#1550, #1565, #1645, #1665, #1696, #1837).
- **Codegen: a whole fixed array read through a pointer keeps every element** (#1819, #1855, #1856, #1835,
  #1665). `s.a = deref(p)`, `S(a = deref(p))`, an array argument `deref(p)`, an `if` or `match` arm and
  `unchecked deref(p)` moved one word or crashed on x86_64; `p[lo..hi]` through a pointer to an array read
  the wrong elements; `ys := xs` of an array parameter was refused. All are built by the shared IR. On
  aarch64 and riscv64 an arm that is `deref(p)` of an array answered a wrong value; it is refused, located (#1811).
- **Codegen: x86_64 refuses, located, an `if` or `match` arm that names a fixed array where it cannot copy it**
  (#1992). In a function the legacy emitter builds, such as one with a float local, `v = if c { a } else { … }`
  moved one word of `a` (40 for 42); a function the shared IR builds copies the whole array.
- **Codegen: an `out` or `in out` parameter of an `@abi(c)` function is its caller's place** (#1992). On x86_64
  a struct passed so was copied like an `in` one, so the caller kept its old value (7 for 28); it is now
  passed by address (Functions §4.1) on both sides of the call.
- **Codegen: an `@abi(c)` function reads every element of a narrow view** (#1992). On x86_64 a caller passed a
  view of a `[u16; N]`, `[i32; N]` or `[u32; N]` whose elements lay one word apart, so the callee summed 10 for
  42; the caller now comes from the shared IR, which lays them at their own size. A scalar passed as
  `in out` no longer crashes there.
- **Codegen: `ptr(xs[i])`, `ptr(s.f)` and `ptr` of an array parameter are built by the shared IR** (#1995), with
  the index checked as the read's is. A narrow field's address, and a
  `ptr(mut …)` of a narrow element (#549), still go to the legacy emitter.
- **A call through an alias of a function is the call of that function** (#2156, Modules §4.1). With
  `mk2 := m::mk`, `v := mk2()` read a struct result as a scalar and gave wrong fields or a crash; with
  `z := loc`, `z(4).b` read 0 and `v := z(4)` did not link. The checker now writes the function's path into
  the call, so every backend sees `m::mk()`. A local of the alias's name hides it only until its block ends
  (Declarations §6.1). The call is checked like a direct one, with its refusals. Two more calls are refused
  with their line: one whose function a local hides, and one with named arguments. A call
  through an alias or a path (`m::f(6)`) now takes the callee's default for an argument it leaves out; it
  read whatever the register held. An alias of a type is no longer taken for a function of that name.
  Among overloads, an integer literal no longer selects a `bool` parameter, and a parameter whose type is an
  alias takes a literal as the type itself does: `f(6)` over `f(b : bool)` and `f(n : u64, k : u64 = 3)`
  answered the first and is 9 (Functions §1.4, §5.1).
- **An alias of another module's function may have a built-in's name** (#2285, Declarations §6.1). With
  `shl := m::add`, the call `shl(40, 2)` ran the built-in shift and answered 160; it calls `m::add` now, on
  every backend, also for a nested module's function (`shl := m::i::f`). The same holds for `size`, `align`, `len`,
  `str_eq`, `byte_at`, `panic`, `bitcast` and the others, and for a function a nested module declares under such a name.
  A function declared under such a name is meant only in its own module and the modules under it: `shl(10, 2)` in `main`
  no longer runs the `shl` that an unrelated module `m` declares.
  This is so for a method call too: `v.shl(1)` is `shl(v, 1)`. Call `m::shl(v, 1)`, or bind `shl := m::shl`.
  `shl`, `shr`, `rotl` and `rotr` of a struct, an enum, a `str`, an array or a float are refused, where they shifted
  the value's first word.
  The standard library's own calls keep the built-in. A call the aliased function does not accept is refused, as beside a
  declared function (#1719). An alias of a function of the same module (`shl := f`), of a re-export or in `package.al` is not linked yet,
  as under any other name (#2156); it fails the build instead of answering the built-in's value.

## 0.8.27 — 2026-12-26

- **A qualified call reaches the member of an overload set its arguments select** (#455, #568, #1745, Modules
  §3, Functions §1.4). `base::num::wrapping_add(i32(40), i32(2))` and `base::str::next(it)` over a `SplitIter`
  passed `check` and then failed at link on x86_64, because only the set's first member was emitted.
- **A qualified call takes the default of an argument it omits** (#2399, Functions §5.1). `m::f(40)` over
  `f(p : u64, q : u64 = 2)` answered 40. A default that reads a name of its own module is refused with a located
  diagnostic in such a call.
- **An overloaded call selects by the type of the binding in scope** (#2364, Functions §1.4). On x86_64 a name that
  another block binds with another type could select that type's member.
- **A store through `ptr(mut T)` to a type narrower than a word writes only that type's bytes (#549).** For
  an unsigned `T` or `bool`, on x86_64: it used to write a whole word over the neighbours of the target. A
  signed `T` still does.
- A branch of a value `match` or `if`, and a block in value position, may hold several statements or leave the
  function or the loop: `None => { z := 1 ; z }`, `3 => { continue }`. A bare arm may stand beside a braced one.
  Before, the statements after the construct were swallowed or misread (#1149, #1141).
- A block that ends without a value, and a value `if` without an `else`, are refused where a value is needed
  (#1149).
  Not covered yet, as before: a `match` at the end of a function with a braced first arm and another arm that leaves the
  function, and a branch of several statements beside one that ends in `panic(…)` (#2494). Both are refused.
- **A type alias in the program wins over another module's type of the same name** (#1839, Modules §3).
  `Node := Leaf` in the root, beside a struct `Node` in an unrelated module, was read with that module's
  layout on every backend (4 for 42), or refused as ambiguous when two modules declared one. A struct
  literal through an alias now binds its fields by name too (Types §9.3): `Node(a = 9, b = 5)` kept the
  written order, so `b` read 9. The name of a projection
  (`(Node) := n`, Modules §4.1.1) and a head written from the module (`x::Node` in `a` is `a::x::Node`,
  Declarations §5) are resolved the same way, and a field an alias literal leaves out takes its default.
  A brand re-exported under a new name (`Key := n::Id`) works as the brand it names. Below a `module <name>`
  line a type name is looked up in that line's module, then in the file's.
- **A generic called inside a generic at a type built from the outer parameter has one instance per argument** (#1851,
  Comptime §3.4). `size_of(Box(T))`, `inner(ptr(T))` or `inner((T, u64))` in a generic body called one shared instance
  spelled with the parameter itself, laid out as if it were one word: `size_of(Box(T))` at a two-word struct answered 16
  for 24 on x86_64, without a diagnostic. A generic that calls itself at an ever larger type is now refused where it writes
  that type, 32 levels deeper than any the program writes out. A type
  parameter given a nested tuple or an array is refused where it is passed on to another generic; it ended in an
  undefined symbol.
- **`f(…)?` with a struct payload is a value like any other in the shared IR (#1863).** On x86_64 a field of
  a struct inside the payload, `mk(x)?.p.y`, answered another field's value, and `use(f(x)?)` with a struct
  of several words was refused; both now answer.
- **`deref` moves the width of the pointee, however the pointer was reached** (#549, #1992, Types §6.4). Where a
  function holds a float local, and on aarch64 and riscv64, a load or store through a `ptr` to a type narrower
  than a word moved a whole word unless the pointer was spelled in one of a few ways: through a parameter, a copy,
  a field, another pointer or an alias it took the neighbours of an array element for its high bytes, or
  overwrote them. The address of a local byte array in such a function on x86_64 also pointed one word too low.
- **A `comptime for` range may take its bound from an outer `comptime for`** (#1994, Comptime §8.3, §9.1):
  `comptime for i in 1 .. 4 { comptime for j in 0 .. i { … } }`. It was refused on x86_64 and trapped on the
  other targets. This holds for the functions the shared IR builds.
- **On x86_64 a `comptime if` over a `match` takes the branch its selected arm names** (#1994, #2367,
  Comptime §8.2). With `false` in the first arm (`match typeinfo(T) { Struct(_) => false; _ => true }`) the
  other branch was built. This holds for the functions the shared IR builds; aarch64, riscv64 and wasm
  still take the wrong branch.
- **A method of `Result` can be called on a function's result** (#1994, Functions §1.4 and §2.4).
  `find(k).unwrap()` and `find(k).expect("…")`, with `find` returning a `Result(T, E)`, were refused with
  "can't infer all its type arguments here" unless the result was bound to a name first. The same holds
  for every generic method with two or three type parameters.
  Three shapes stay refused, now at the call: a payload struct or enum in a function the shared IR does not
  build, a payload type named like a type parameter of the method, and a type name that two modules declare.
  A payload of eight words or more is refused there too where the method's result is bound to a name.
- **A `match` on an enum parameter or an array element reads a payload of any width** (#1992, Control Flow §5).
  In a function left to the legacy x86_64 emitter, `match self` over a `Result(W, u8)` with a `W` of five words
  overwrote locals of the function, or crashed the compiler.
- **A literal inside a variant pattern is now tested** (#2051, Grammar §3.5, Control Flow §5.2, §5.4).
  `Some(1) => …` took every `Some`; it now takes only a payload equal to `1`. Integer, `char`, `bool`
  and string literals work, and so do ranges and OR-patterns. An arm that an earlier arm of its variant
  makes dead is refused (§5.3). Refused for now, each at its place: payload values no arm is seen to take,
  an aggregate value (`str`, struct) that the function uses instead of returning, a literal in a variant of
  several components when one is not a scalar (`Q(1, "ab")`), arms of one variant that name a payload
  component differently, and a shared arm body that holds a lambda.
- **A loop used as a value gives its `break` value whole, and its body is a scope of its own** (#2193, #2245,
  #2246, #2049). A struct, an enum or a `str` leaves the loop complete, from a call, a local, an element, a
  value `if`, or a labelled `break` out of a nested loop. A local declared in the loop's body has its own
  storage and type, even when a local, a parameter or a constant outside has its name. A function, a generic
  instance or a literal used only in a `break` value, in the loop's body, or in the place of a field store is
  emitted. A `defer` uses the names in reach where it stands, also when the block is left where another local or
  a payload has that name. Before, most such programs failed at the linker, and some answered a wrong value.
  What the shared IR does not build yet (a value `match` of structs, a `str` field, a slice, a struct beside
  an `f64` local) is refused at its line on x86_64.
- **A package reaches the base prelude's names by itself** (#2266, #642, #535, #1244, Stdlib §1). `Option`,
  `u128`, `uint(N)(…)`, `Slice(T)`, `Arena`, `arena_over` and `AllocError` were unbound in a package that never
  spelled `Result`, and so was every prelude name written only in `package.al`. `assert`, `min`, `max`,
  `clamp` and the conversion `char(n)` were missing from any program that spelled no other prelude name;
  `char(n)` and `bitsN(x)` beside a function value stopped at the linker. Other bare base functions (`sort`,
  `starts_with`, `eq`) still need their path or another prelude name in the program. A private function
  named by its path as a value (`f := base::slice::sift_down`) is now refused by visibility (Modules §3), as
  a call of it is; it passed `check` and failed at the linker.
- **A word loads the prelude only where the program does not bind it** (#2266, Declarations §6.1). A local, a
  parameter, a pattern's binding, a field, an argument's name, a variant, a function, a type, a module, a
  binding or a listed projection of the name keeps its meaning, and the program is compiled as before. A
  package that binds one of these names in one module and wants the prelude's in another still has to use a
  second prelude word there (#2332). In a package without another prelude word, `uint(N)` as a type alone
  and `u128` as a field's type stay the machine word they were (#2390). `char(n)` loads its module only where
  the program binds no name of that module (`to_upper`, `is_digit`, …) and no `Option` of its own.
- **A bare name is the program's own before the library's, and a path names the module's own** (#1775, #2266,
  Modules §2, §3, §5). In a program that loads the prelude, a submodule's call of the root's own `max(a, b)`
  or `sort(a, b)` named the library's generic function and stopped inside the compiler, and a user module
  named like a library module (`char`, `cmp`, `slice`, `option`) ran the library's function instead of its
  own or its parent's, with a wrong value. A type the root declares (`Arena`) is found from such a module
  too. `zed::assert(…)` through `g := zed`, and an `Option` or `AllocError` of the program reached by a path,
  a binding or a listed projection, are the program's own.
- **A program may declare its own `Option`, `Result` or `AllocError` beside the prelude's.** The rest of the
  prelude did not check without its own `Option` (`invalid at line 42 in base__result`), a library function
  that returns the library's `Option` was read with the program's variants, and a `match` over the root's
  own `AllocError` was compared with the library's.
- **The shared IR builds a method call on a value whose method takes a pointer (#2274).** `h.get()` for
  `get(h : ptr(H))` passes the address of `h` (Types §4.5), as the legacy x86_64 emitter does; `aarch64-ir`
  refused such a program.
- **A by-value parameter is a method's receiver** (#2276, Type System §4.5, MOD-3): `h.get()` for
  `get(h : ptr(H))` is accepted where `h` is a by-value, `in` or `in out` parameter or a field of one; `check`
  refused it as "type mismatch". A `ptr(mut H)` slot still refuses an `in` receiver, now as "immutable binding".
  A receiver of another brand, or one behind a pointer, is still refused; so are a longer chain of fields, an enum
  field, a struct field of one word, a union and a `bool`, and any receiver in a function that binds a local with
  the method's name, which are valid but not lowered yet (#2425).
- **wasm runs the last expression of a function without a result** (#2276, #2306): a call or an `if` with no value
  there was dropped with its writes, or gave an invalid module. A `match` whose arms leave no value, there or as a
  statement, runs its arm (of #2311).
- **`ptr(h)` of a struct parameter on aarch64 and riscv64** (#553, Memory §5.3) is the struct's address; it was the
  address of the slot that holds it, and the callee read the pointer as the first field.
- **The shared IR builds the built-in `forget(x)` (#2282).** It discharges the obligation to consume `x`
  and runs nothing (Memory §5.9). A function that called it trapped on aarch64, riscv64 and wasm.
- **An index past the end of a `Slice(str)` traps on x86_64** (#2304, Types §6.4). `s := v[i]` with `i` at
  or past `v.len` read the two words behind the view and went on with them as a string. It now stops with
  the bounds trap, as an index into a slice of any other element type does.
- **`expect`, `unwrap` and `unwrap_or` answer a one-field struct on x86_64** (#2315, Control Flow §3).
  `h := r.expect("…")` over a `Result` or an `Option` of a struct with one field read back 0. A handle from
  `allocate(…)` is such a struct.
- **A method call on a local that a generic call returned links when another module has a generic function
  of the same name** and both functions return the same builtin scalar (#2336, Functions §1.4).
  `v := vec::new(u64, a)` and then `v.free()`, in a program that also uses `alloc::deque` or names
  `base::alloc`, failed at the linker with an undefined reference to `alloc__vec__free__u64`. Still failing:
  two functions with any other result, such as `v.clear()` on a `Vec` in a program that also uses
  `alloc::hashmap` (#2421), and a name the program itself declares or imports (#2413).
- **An enum whose payload is a view, `Option(Slice(u8))` or `Result(Slice(T), E)`, is built by the shared IR
  (#2358).** On x86_64 a success payload copied from a view parameter lost its length. `unchecked
  bitcast(str, v)` of a view of bytes is built too, and back.
- **A range slice of a view, or with bounds known only at run time, is built by the shared IR (#2359).** On
  x86_64 `v[lo..hi]` with `hi` above the length, or `lo` above `hi`, answered a view of memory outside `v`;
  it now traps. aarch64, riscv64 and wasm trapped on every such slice; one of word-sized elements now works.
- **On x86_64 a `comptime for` over a type's members reads its variable right** (#1994, #2371, #2373,
  Comptime §8.3). In nested loops the outer variable was read as the inner one, and `f.name` outside
  `display` was an empty `str` or did not link. `comptime if` may now ask `typeinfo(f.type)`. This holds for
  the functions the shared IR builds.
- **A package accepts `size(T)`, `align(T)` and `typeinfo(T)` on the enclosing function's type parameter** (#2395,
  Comptime §3.2). `check` and `build` of a package refused every generic function that asked, while the same text as a
  single file passed. An undeclared name in that position is still refused.
- **`size(Box(T))` and `align(Box(T))` in a generic answer for the instance's type** (#2396, Comptime §3.2). They took
  `T` for one machine word: `size(Box(T))` at a two-word struct was 16 for 24 on x86_64, without a diagnostic.
  Where `T` is given a nested tuple or an array, whose layout the compiler does not recover, such a query is refused.
- **A negative value written with literals works as an array element and as a tuple component** (#2411,
  Types §2.3, §9.1, Declarations §3.4). `xs := [3, 5, 2 - 9]`, `t := (4, 0 - 6)`, an annotated tuple
  `t : (u8, i64) = (1, 2 - 9)`, and a store `xs[1] = 0 - 7` or `t.0 = 0 - 5` trapped, because the
  subtraction was checked as an unsigned one. A constant
  expression whose result fits the type and whose step does not (`200 + 100 - 258` as a `u8`, `3 - 8 + 47` as a
  `u64`) is its value: it no longer traps as a struct's field or a function's result in a function with a float
  local (Comptime §1.1).
- **`print` renders a conversion, a parameter and an outer local in a template hole** (#2418, Functions §7.1). A hole
  holding `u64(x)`, a local bound to such a conversion, a parameter of a scalar type, a local of an outer block, a scalar
  field of a struct local or parameter (`f32` excepted), or an element of a parameter `[T; N]` of a narrow integer passed
  `check` and failed to link with an undefined `print_one__…`. A conversion to a brand over a number, which was refused,
  prints too. Where one name is bound twice in a function, the hole reads the binding it sees; if the two are stored
  differently it is refused. A local, a function's result or an array element of a brand over `str`, `char` or `bool`
  printed its word as a number and is now refused.

## 0.8.26 — 2026-12-25

- **A `::` path starts from the innermost scope that binds its first name (#1916).** Inside a module, its
  child and sibling modules are named directly in a call, a type and an integer constant: `child::run()`,
  `vec::P`, `vec::N`. A nearer module wins over a top-level one of the same name in a call; aarch64, riscv64
  and wasm silently took the top-level one (#1752), and now trap where two functions of one name would share a
  label (#41). The call's arguments are checked against the function it calls. Being in scope does not widen
  visibility: a private function behind such a head is refused with a message that says so. Generic calls,
  `str` and `bool` constants and constant initializers beside a top-level module of the same name still read
  the top-level one.
- On x86_64 `deref(f(x)).a = v` now evaluates `f(x)` before `v` (Memory §1.6, OP-13); the value ran first
  before. A function named only in such a place is now emitted; the link failed on it before (#2391). PATCH.

## 0.8.25 — 2026-12-25

- **A `Machine` variant takes its arguments by name** (#1142, Manifest appendix §3.1): `Machine.Linux(arch =
  Arch.x86_64, startup = Startup.raw)`, in any order, a component left out keeping its default. A name the
  variant does not have, a name given twice, an empty argument and a mix of the two forms are refused, and
  `alatyr fmt` keeps the names. Outside the manifest a named argument is refused, also for a value named
  `Machine` and inside a call of the program's own function `Package`.
- **An artifact without `output` is named after the manifest binding** (#1143, TOOL-11): `app := Package(…)`
  builds `target/debug/app`, `libapp.a`, `libapp.so` or `app.o` by kind, and `app.test`; it was `a.out`.
- **`build` and `run` on a `Kind.source` package point at `alatyr check`** and exit 40 (#1147, Tooling §2.2);
  the refusal exited 42, a value a program may return. `alatyr test` now runs the tests of a `Kind.source`
  or `Kind.shared_lib` package. An `output` under `Kind.source` is refused (Manifest appendix §3.2).
- **`run` on a `Kind.static_lib` or `Kind.object` package keeps the library's file**: the executable it runs
  goes to a temporary file; it used to be left under the library's name, where the next `build` failed.
- **A type declared twice under complementary `when` guards has the layout of its active declaration** (#2280,
  Comptime §9.2). With the excluded declaration first, a field read through a pointer used that declaration's
  offsets on every backend, a constructor refused a field only the active one has, and `check` judged the pins by the
  excluded `@repr`: it refused a valid pin or accepted one that does not fit. An excluded declaration
  beside an active one of its name in the same module now leaves the program before any name is looked up, in `check`
  and on every backend.
- **`panic` writes its message on aarch64 and riscv64** (#2287, Stdlib §4) and exits 1, in a function the
  shared IR builds. It made x86_64's system calls there, so the message was lost and the program ended in a
  trap. In a function the legacy emitters still build, a generic instance or a `@test` body among them, it
  traps without the message as before.
- On x86_64 a struct payload bound by a `match` arm of a non-generic enum is now a copy (Memory §5.9): an
  arm that assigns a new value to the matched variable no longer changes the payload it bound (#2288).
  PATCH.
- On x86_64 a local declared from a struct `if` expression with a parameter as one branch,
  `mut q := if c { p } else { Pt(x = 1, y = 1) }`, now holds a copy of the value (Memory §5.9); the program
  ended with a segmentation fault before (#2289). PATCH.
- **A deferred action no longer changes the result of its function on x86_64** (#2360, Memory §5.8). A
  struct, enum, tuple, `Option` or `Result` of three to seven words is returned in registers that the deferred
  call overwrote, so the caller read wrong values.

## 0.8.24 — 2026-12-24

- **`alatyr test` runs every test, prints each failure's message and ends with a summary** (#1145, Tooling
  §4.1): a failing test no longer stops the ones after it, an `Err` message or a trapping test's standard
  error stands on that test's line, and `alatyr test: 2 passed, 2 failed` closes the report. `-k` is still
  accepted and changes nothing.
- **`alatyr test <substring>` works without a manifest path** (#1144): the filter is the one operand that
  is not a `.al` file, and the value of an option such as `--target` is no longer taken for it.
- **`--target <name>` beside a bare file list is refused** (#571, Tooling §4): such a list has one unnamed
  target, for the host, and the option was ignored while an x86-64 artifact was reported as built.
  `wat`, `aarch64`, `riscv64` and `fmt` refuse a second file instead of ignoring it.
- **A binding annotated with one generic instance no longer takes a value of another** (#1657,
  Declarations §3.1, Types §4.1). `o : Option(u8) = mk()` with `mk() -> Option(u64)` was accepted and ran
  to a truncated value; it is now a `type mismatch` at the binding, for a direct call, a local and a variant.
- **An `out` / `in out` argument must be a place of the parameter's own primitive type** (#1700,
  Functions §2.3). A `u32` place given to `in out x : u64` was accepted and the callee wrote 8 bytes through
  4; it is now a `type mismatch` at the argument, for a local, a field and an array element. A by-value
  argument still widens.
  A field place takes its type from the struct's own declaration, so another module's struct of the same
  name does not decide it, and a program's own `u16 := u64` is `u64`.
- **A name bound by a listed projection and again in the same module is refused** (#1922, Modules §5,
  Declarations §6.2). `(f) := m` beside a declaration of `f`, or beside another projection of `f`, was
  accepted and one binding won silently. The refusal is `duplicate name`, located at the second binding.
  Two functions whose parameter signatures differ stay an overload set. An alias of
  a function counts as that function.
- **An overload set called with an enum literal picks the member that takes the enum** (#2134, Functions
  §1.4, FN-7). `tag(u64, E.One(7))` ran the last-declared member of a generic set and gave a wrong value,
  and `tag(E.One(7))` of a concrete set did not link.
- On x86_64 `deref(<pointer expression>)`, such as `deref(v.arena)` or `deref(next(q))`, is a place an
  `in out` argument or an aggregate field can name; `test/ir_deref_expr_place.al` crashed before (#2238;
  Memory §1.6). PATCH.
- `ptr(p)` of a struct parameter is the address of the caller's place for `out` and `in out`, and of the
  callee's own value for `in`, on aarch64, riscv64 and wasm too: `test/ir_param_addr.al` answered 1 on the
  first two and trapped on wasm (#2239; Functions §2.1, §4.1). PATCH.
- **Two compiler crashes on valid programs are fixed** (#2262). An unchecked constant shift that sets
  bit 63 (`unchecked shl(1, 63)`) builds on x86_64, and an enum discriminant pin may use all 64 bits,
  up to 2^64-1, on every backend (Types §6.2).
- **An enum discriminant its tag type cannot represent is refused with a location** (#2262, Types §8):
  the check reads the values, not the number of variants, so `@repr(u8) enum { A = 1, B = 300 }` is no
  longer accepted. An unpinned variant after a pin of 2^64-1 is refused too.
- **A library type spelled by its full path is accepted in a signature (#2269).**
  `-> Result(std::io::File, std::io::IoError)` was refused with a bare "invalid" unless both types were
  imported. A result spelled `alloc::strbuf::StrBuf` is now also known as the owning type it is, so a
  function that never releases it is refused, as through an import.
- **`std::time` and `std::process` reserve the bytes they write** (#2286, Stdlib §5.1). Reading a clock
  asked its arena for 2 bytes and wrote 16, and waiting for a child asked for 1 and wrote 8, so near the
  end of an arena they overwrote what follows its buffer. A clock read that does not fit now answers the
  zero timespec, and a wait that does not fit answers -1.

## 0.8.23 — 2026-12-24

- An executable with no default entry declaration is refused with a located Codegen diagnostic before
  the assembler or linker runs, on `build` and `run`, and on the direct `wat`/`aarch64`/`riscv64` verbs
  for a source file; those verbs do not check a package yet. The GAS dump and `-o` are checked too,
  for a package only when its Target has the default entry; they still ignore a written one (#2205). The entry diagnostic names the
  selected Target's `entry` field. A `@test` description, a value, or a declaration whose `when` guard
  compares a `target` projection that is false never takes the entry from a callable `main`. For a
  source file under the direct `wat` verb, the type check and the entry check treat `target.arch`, `os`,
  `env`, `container`, `startup` and `subsystem` as equal to no variant (Manifest appendix §3.2, TOOL-12,
  TOOL-27, #3).
- On x86_64 a module global initialized by brand constructors, `mut G : Id = Id(5)` or
  `G : [2]Id = [Id(1), Id(2)]`, now holds the values it is given; it read back as zero before (#674, #1960;
  Types §4.4). PATCH.
- **A comma after a `match` arm is refused** (#1528, #1298, Grammar §3.7, SYN-8), located at the comma,
  after an expression arm, a block arm and the last arm alike. Separate arms with a newline or `;`.
- **The lone `_` is no longer accepted as a name** (#1529, Grammar §2.2, SYN-9). Reading it, and using it
  as a parameter, loop variable, typed binding, projection target, member or module-scope name, is a
  located refusal. The discard `_ := expr` and the wildcard pattern are unchanged.
- **A deferred action that has a value is refused** (#1530, Memory §5.8, SYN-10). `defer f()` over an `f`
  that returns a value, and a `defer { … }` block that ends in one, were accepted and the value dropped
  silently. Discard it explicitly: `defer { _ := f() }`.
- A `bitcast` between a pointer and an integer, in either direction, is now refused with a located
  diagnostic outside an `unchecked` grant (Memory §4.5); a grant covers the expression it is written on.
  `unchecked bitcast(usize, p)` and `unchecked { … }` stay well-formed. Newly rejecting a program the spec
  declares invalid is a PATCH.
- An array value read through a pointer (`v : [u64; 2] = deref(p)` with `p : ptr([u64; 3])`), and an
  array assigned with `=`, must have the array type of its place. Another length or element type is now
  a type mismatch at check; it was accepted and ran with a different answer on each backend. (#1871)
- **A call through a local that holds a number, `bool`, `char`, `str` or array is refused in every scope
  the checker walks** (#2027, Declarations §5, §6.1). A `u64` named like a module function and bound in a block, a `for`, a value
  `loop`, a lambda or a selected `comptime if` branch was called as that function, or crashed at run.
- A `bitcast` between `f32` / `f64` and an `Option(ptr(T))` or a code pointer `fn(…)` is now refused with
  a located diagnostic, in either direction (Types §4.4, TYP-20). Whether these count as pointer types is
  undecided (spec#266), so the refusal says that. No program with a specified meaning is refused. PATCH.
- A range iterated by `for` or `comptime for` now yields the common type of its two bounds in full
  (Control Flow §6, CF-13). Refused with a located diagnostic: a brand bound beside a plain integer or
  another brand; a constant bound whose value the other bound's type cannot hold (`-1..n` with
  `n : usize`); and, in `comptime for`, a signed bound beside an unsigned one. Of two bounds of different
  width the element type is the wider one, whichever side it is on; `u8..u32` gave `u8`, so arithmetic on
  the loop variable could trap. PATCH.
- **The compiler builds itself faster** (#2121). `sema`, the IR builder and `alatyr ir` find a name's
  declarations through the name index instead of scanning every declaration of the program. The emitted
  code does not change.
- **A `when target.os` guard holds on every backend (#2212).** `aarch64`, `riscv64`, `wat` and `ir` kept both
  alternatives of a declaration guarded by the operating system; they folded only `target.arch`.
- **An `@extern` or `@abi(syscall)` declaration may have a result type like `ptr(T)` (#2214).** The parser took
  its first token as the whole type and refused the rest.
- **An enum named through a sibling module keeps its payload (#2216).** Inside a nested module, `kinds::Er`
  means the nearest enclosing module's `kinds` (Modules §3); its payload was sized as no words and lost.
- **aarch64 and riscv64: an enum or struct that is the payload of another enum keeps all its words**
  (#2217, Overview §6). Returned from a function, copied, or passed as an argument, `Result(u64, E).Err(e)`
  carried only the first word of `e`, so a `match` on it bound the discriminant (13 for 42).
- **An enum whose payload is an instance of a generic enum is counted with its type arguments** (#2229,
  Overview §6). `D := enum { Z, Y(Result(u64, E)) }` was sized as if `E` were one word, so a returned
  `D.Y(…)` lost the innermost payload and the program read 0 in its place.

## 0.8.22 — 2026-12-21

- A call elides its allocator parameter whenever FN-16's elided reading is the only viable one
  (Functions §5.5), not only when it is exactly one argument short: inside `alloc::with`, `dk()` and
  `g(35)` now bind the ambient allocator and take their defaults. A call whose written and elided
  readings are both viable and differ, such as `dk(ptr(mut other))`, is refused as ill-formed (FN-16)
  inside `alloc::with` too, where it used to be read as eliding the allocator (#1845). PATCH.
- A named call may now omit an `in` parameter that has a default, anywhere in the list, and the
  default is supplied (Functions §5.1, §5.2): `add(a = 32)` with `b : u64 = 10` answers 42. A named
  call that does not name the allocator parameter takes the ambient one (Functions §5.5, FN-16), so
  `dk(k = 42)` inside `alloc::with` and `g(ar = p, x = 35)` bind as FN-16 says. A named call that leaves
  a parameter unbound, names a parameter the callee does not have, or names one twice is refused with
  a located diagnostic instead of an unlocated one. PATCH.

## 0.8.21 — 2026-12-20

- The seed is promoted to carry the emission of #2181 (#1814) (PATCH; the merge queue, #2074).

## 0.8.20 — 2026-12-19

- The seed is promoted to carry the emission of #2162 (#2125) (PATCH; the merge queue, #2074).

## 0.8.19 — 2026-12-19

- **`fmt` lays out `match` by TOOL-23 (Tooling §4.3.3, spec 1.15.0; #1551).** A one-line-eligible
  `match`, one whose every arm body is one expression (bare or braced) and which holds no `comptime for`
  arm template, is written `match x { p1 => e1; p2 => e2 }` when it fits in 100 columns, in any
  position. Otherwise it is wrapped one arm per line. `fmt` used to separate arms with `,`, a Parse
  error under SYN-8, both on one line and wrapped. It now writes `; ` on one line and nothing between
  wrapped arms. An arm body keeps the form it was written in: `=> { v }` keeps its braces, which `fmt`
  used to drop, and a braced body in a wrapped `match` becomes a three-line block.
- **`fmt` lays out a value-`if` by TOOL-24 (Tooling §4.3.3, spec 1.15.0; #1552).** A value-`if` whose
  every branch holds one expression, through each `else if` link, is written on one line when it fits
  in 100 columns. Otherwise it takes the statement-`if` shape: each branch on its own lines, `} else {`
  and `} else if c {` on the closing line, the chain flat. `fmt` used to keep an overflowing value-`if`
  on its line and break it inside a branch's operator chain, or always break its condition when it
  wrapped. The condition is now broken after each operator only when the `if` line still overflows,
  because the outermost construct wraps first.
- **`check` refuses an ambiguous short call to a variadic callee with an allocator parameter (FN-19,
  Functions §5.5, spec 1.15.0; #1980).** When a callee has one allocator parameter `a` and a trailing
  variadic parameter (§7), and a positional argument reaches `a`'s position, the written reading binds
  `a` and the elided reading gives the variadic one more argument: the call is ambiguous and ill-formed,
  a located Semantic diagnostic naming `a` and the variadic. `alloc::fmt::format("{}", 5)` used to pass
  `check` and fail at link with `undefined reference`; it is now refused at the call. PATCH.
- A variant constructor written through an unapplied type-function is now refused with the located
  Comptime §3.3 (CT-15) diagnostic in the remaining positions that give it no slot: when its arguments
  leave a type argument undetermined (`x := Result.Ok(5)`), at a generic callee's parameter whose type
  names a type parameter the call does not write (`id(Option.None)`), in a module-level inferred binding
  (`G := Option.None`), in an `if` or `match` arm whose value feeds an unslotted position, and as the
  argument of another unslotted constructor. Writing the type arguments stays well-formed. PATCH.
- On x86_64, the shared IR now builds a generic instance whose parameters or result apply a generic enum
  to its type parameters (`unwrap_or := fn(T : type, o : Option(T), d : T) -> T`, `Result(T, E)`) at
  built-in scalar type arguments, and an IR-built caller calls it in the plain aggregate convention.
  The emitted values are unchanged. PATCH.
- A `bitcast` between a plain `ptr(…)` and `f32` / `f64`, in either direction, is now refused with a
  located diagnostic (Types §4.4, TYP-20), inside `unchecked` too; the crossing is written in two steps
  through `usize`. Whether `Option(ptr(T))`, a code pointer and a brand over a pointer count as pointer
  types here is open (spec#266), so those forms are left as the pinned spec says, not refused. PATCH.
- An integer constant expression with a negative operand of `/`, `%`, `&`, `|`, `^` or `~` now gives
  the signed run-time operator's answer whatever the context type (Comptime §1.1, CT-16): `a : u64 =
  (0 - 8) & 255` is 248 and `a : u64 = (0 - 7) / 2 + 10` is 7, where they trapped on every backend.
  PATCH.
- A scanned source file or directory whose stem is a contextual keyword — `out`, `scoped` or `is` —
  is now refused by rule (Modules §1, MOD-18), with the same located diagnostic as a keyword stem,
  rather than as an undecided question (spec#199); `is.al`, which passed before, is refused too.
  `in` was already refused as a keyword proper (MOD-17). PATCH.
- A `for` range `lo..hi` whose two bounds have no common type is now refused with a located
  signed/unsigned diagnostic (Control Flow §6, CF-13): the range operator's two operands, one signed
  and one unsigned, have no implicit conversion between them (only widening is implicit, Types §4.3).
  A literal bound still takes the other's type, two literal bounds still take the native signed default,
  and two bounds of one signedness that differ only in width keep their common wider type. PATCH.

## 0.8.18 — 2026-12-16

- **Pointer arithmetic is a byte offset of the pointer's own type (Memory §4.5, MEM-17; #2055).** The
  checker now types `p + n` and `p - n` on a `ptr(T)` as `ptr(T)`, keeping `p`'s pointee and
  permission. It used to type them as an integer. It refuses `n + p`, `p - q` and a signed offset `n`,
  each located with its own message: a distance is written `bitcast(usize, p) - bitcast(usize, q)`.
  `str_at` takes a `ptr(u8)` (Stdlib appendix §3.6, STD-14). The compiler's own sources follow both:
  span starts are `usize`, and scanner bases are pointers.

## 0.8.17 — 2026-12-15

- **The shared IR lays out a generic struct instance in a plain function (#1798, epic #1992).** An
  instance such as `Pair(u64)` or `Box(S)` used as a parameter, a local, a literal or a field was refused
  by the IR builder, so the function stayed on the legacy x86_64 emitter, where `deref(b.p)` through a
  `ptr(T)` field of `Box(S)` answered 36 for 42. The builder now types each field through the
  instance's type arguments (Types §5/§6) and takes an instance whose fields are all 8-byte integer or
  pointer words. Such functions are built by the shared IR on every backend. Narrower, float, array and
  aggregate fields, and generic struct results, are later slices.
- **`scripts/metrics.sh` reports each criterion of the landing-loop epic (#2070).** The hosted gate time
  line now gives the median of the last ten runs. New lines report gate runs per landing, the
  first-parent "baselines follow" commits of the window, the open `reseed-owed` items aged from the
  time each was labelled (`n/a`, never 0, when gh cannot say), and the queue wait: per merged PR, from
  its last trusted `queue-head:` enqueue comment to the merge, with the median, the longest and the PRs
  over 4 h. The pre-gate wall time says `n/a` and points to #2078, which records it.
- **A red gate names its cause class (#2071).** Every verdict of the parallel gate but GREEN is now
  followed by `*** FULL GATE CLASS: <class> ***`, one of `infra`, `pr`, `baseline`, `oracle-owed` and
  `reseed-owed`, so a run says whether the PR needs a fix, the integrator owes a step, or the runner
  broke. The x86 legacy ratchet is a stage of its own, `x86-legacy`, rather than a red `ir-verifier`;
  a red before the first stage names the check that failed and its exit code
  (`before-parts[strict-forms rc=1]`); every stage prints its wall time; and `scripts/metrics.sh`
  counts the window's hosted gate runs by class, and its cancelled runs by whether a later run of the
  same branch replaced them.
- A landing's baselines follow (the xbackend line, the IR floors, the x86 legacy ceilings) now rides
  inside the next landing's merge commit in every common path, never as a `chore(gates): baselines
  follow` commit of its own: the queue carries it on a main that moved past the gated object (only the
  lines that still apply there), a solo landing's merge carries the pending follow
  (`ALATYR_LAND_CARRY_FOLLOW`) and records its own for the next merge (`ALATYR_LAND_DEFER_FOLLOW`), and
  a follow of floors and ceilings alone waits for the next merge however long. Each carrying merge
  names the gated object in its `Baselines-follow:` section and is checked by `land.sh`
  (`follow_merge_ok`) and by the queue, which refuse any figure off the quoted gate lines (#2074).
- The merge queue no longer stops while a seed promotion waits for the integrator: `--enqueue N=SHA
  --promotion "<one sentence>."` pre-states the reading of the seed delta, and a green promotion whose
  members all carry one lands in the pass that gates it; any other hold is dropped after
  `ALATYR_QUEUE_PROMOTION_HOLD` (2 h), its members leaving the queue labelled `reseed-owed`, and the
  other queued PRs go on (#2103).
- The merge queue no longer jams on a PR that changes `.github/workflows/**`, which its token cannot
  push: such a PR leaves the queue labelled `needs-hand-land` for the integrator to land by hand, and
  the other queued PRs are composed, gated and landed without it (#2115).
- **The sweeps part runs on the build job's checked Stage1 (#2117).** `scripts/sweeps.sh` no longer
  rebuilds Stage1 from the seed in a gate part (about 12 minutes on the hosted runner): given
  `ALATYR_FULL_SHARED_BUILD`, it takes the binary `full.sh` installed, and refuses one whose sha256 is
  not the build job's, before the sweeps and again after them, so `progen` and the container matrix
  measure the checked binary too. Without it, local runs build from the seed as before.
  `scripts/sweeps.sh --self-test` plants a swapped, corrupted, foreign and clobbered binary.
- **`scripts/metrics.sh` reads #2070 criterion 1 against abandoned cancels only (#2119).** A new row,
  `cancelled for criterion 1`, gives the window's hand-cancelled or renamed-away gate runs over all its
  runs, e.g. `13/111 = 11.7% (abandoned/other only; 9 superseded-by-same-branch excluded as queue
  recomposition)`, and whether that is within the 10 % cap. A run cancelled because a later run of the
  same branch replaced it is the landing queue recomposing a stack, not a wasted gate; it stays in the
  `gate verdicts` breakdown but no longer counts against the cap.
- x86_64 selects a function with more than six parameters from the shared IR, reading the seventh and
  later from the caller's stack in the SysV layout the legacy emitter uses, so a legacy caller reaches
  an IR-built callee of any arity (#2125, slice 1). A call with more than six arguments, and a function
  that returns through the hidden result pointer with a parameter past the fifth, stay on the legacy
  emitter. PATCH.

## 0.8.16 — 2026-12-12

- The shared IR builds pointer arithmetic `p + n` / `p - n` over any pointee as a byte offset,
  `gep p, n, 1` (Memory §4.5, MEM-17). It used to build it only over a one-byte pointee and leave every
  other function to the legacy x86_64 emitter, which already counted bytes, so no value changes. PATCH.
- The merge queue lands the deepest green stack of a round as soon as it is green, without waiting for
  the shallower stacks it contains; a red or reseed-owed stack below it still stops the landing there,
  and the shallower runs are left to finish rather than cancelled (#2093).

## 0.8.15 — 2026-12-11

- A call that elides a concrete allocator parameter `ptr(mut X)` inside `alloc::with(m)`, where `m`
  is of another type (an `std::os::OsArena` for a `ptr(mut Arena)` parameter), is now refused at the
  call with a located diagnostic naming both types (Functions §5.5, MEM-15). It used to pass check and
  run with the wrong allocator. Pass the allocator explicitly. PATCH.
- A variant constructor written through an unapplied type-function with no arguments, `Option.None`,
  is now refused with a located diagnostic naming the type-function where no slot gives it a type: an
  inferred binding (`a := Option.None`), an operator's operand (`o == Option.None`), a `match`
  scrutinee, or an argument to an overload set (Comptime §3.3, CT-15). It used to pass check. Write the
  type arguments, `Option(u64).None`, or annotate the binding. PATCH.
- `alatyr fmt` now breaks a member chain, a postfix expression with two or more `.` postfixes, before
  each `.` when it overflows 100 columns or holds an always multi-line receiver or link: the receiver
  stays on the opening line and each link starts its own continuation line one level in, `.` first
  (#1988; Tooling §4.3.3, TOOL-29). It used to keep such a chain on one line.
- On x86_64, a generic call whose result is a later type parameter at a multi-word struct or enum
  (`pick(u64, S2, 1, s)` for `pick := fn(A : type, B : type, a : A, b : B) -> B`) now delivers the whole
  value when the instance and its caller are built by the shared IR: before, only the first word came
  back (#1585). A caller the IR does not build yet still reads the first word only. PATCH.
- A store evaluates its place first (OP-13, spec 1.15.0, Memory §1.6): `deref(p()) = q()` runs `p()`
  before `q()`, and `xs[10].f = f()` traps before `f()` runs, wherever the shared IR builds the
  function. The IR now builds `deref(e) = v` through any pointer operand whose declaration spells its
  pointee (a call, a field, a `bitcast`), into a one-word scalar or a pointer-reachable struct or enum,
  and `G[i] = v` into a module-global word array (OP-10's order). PATCH.

## 0.8.14 — 2026-12-10

- A parameter written with `mut` (`fn(mut ys : [u64])`, `fn(in mut y : u64)`) is now refused at the
  parameter with a located diagnostic: a direction is `in`, `out` or `in out` (Functions §2.1). The
  compiler used to crash with SIGILL on some spellings and to report an unrelated unclosed group or
  missing body on others. PATCH.
- A `main` that declares no result now exits with status 0 on every backend, as ABI appendix §3.3
  requires. The default entry wrapper passed the result register to the exit call whatever `main`
  declared, so `main := fn() { x : u64 = 42 }` exited 42. PATCH.
- A module-level `const` read on aarch64, riscv64 and wasm now resolves in the module whose text
  spells it, so `X : u64 = m::X + 1` answers 2 where it answered 1. The three twins named a
  module-level global by its bare source identifier and addressed that label for every read, so two
  modules that each declare `X` shared one address and the read reached whichever cell survived. The
  value is now folded into the use, as x86_64 has always folded it. The fold fires only where two
  modules spell the same name: a `mut` global, a float, and every uniquely-named const keep the cell
  they address today. PATCH.
- The shared IR now builds `ptr(xs)` of a whole fixed-array local whose element is 1 or 8 bytes wide:
  the address of the array's frame object, where element `i` sits at `i * stride` (#1995; Memory §4.3,
  Types §6.4), and a `deref(p)` read of an integer or `bool` narrower than a word. x86_64 now emits such
  a function from the IR. Its legacy emitter gave a local `[u8; N]`'s address one word below the bytes
  (#1812, 0 for 42). An array of 2- or 4-byte elements, an array parameter, a module global, and a
  field or element place are still refused at `expr AddrOf`.
- The shared IR builds a function with an immutable BYTE-tier struct parameter — a struct with a direct
  `[u8; N]` field, or only scalar fields with one narrower than a word (#2000; Types §6.1): the
  parameter arrives as the address of the caller's §6.1 image, as x86_64's legacy callers pass it, and
  is copied into a local of the struct's size, read at its §6.1 field offsets. x86_64 selects such a
  function from the IR; aarch64, riscv64 and wasm keep it on their legacy emitters, whose callers do
  not always pass the §6.1 image (#2018, #169). An `out` / `in out`
  such parameter, a `@packed` one, and passing a BYTE-tier argument from an IR-built caller are still
  not built by the IR. PATCH.
- A field read straight off a struct-valued call — `wide(k).j` as the value of a `return`, an `if`
  guard or an operand — runs on aarch64, riscv64 and wasm. When the struct is wider than the eight
  register-result words, the callee delivers it through the hidden result pointer (x8 on AArch64, a0 on
  LP64) or its `$__sp` block on wasm, and an anonymous result has no local to point any of them at: all
  three twins fell to their fail-loud field arm (aarch64 and riscv64 SIGTRAP 133, wasm `unreachable`
  134). Each now reserves a scratch block in its own aggregate region, hands its base down as the hidden
  result pointer for that one call, and loads the field's word back out of it; two sibling reads in one
  expression get two distinct blocks. A result whose layout the emitter cannot place stays a located trap.
  The shape was already answered at eight words or fewer, where the shared-IR selector takes the function.
  PATCH.
- The legacy x86_64 emitter refuses `w = f(w)` with a located diagnostic when `f` returns a struct of
  eight words or more. It used to pass `w`'s address as both the hidden result pointer and the
  argument, so a callee that reads its argument after writing its result answered a wrong value. Bind
  the result to a new local first (`n := f(w)`, then `w = n`). The shared IR is not affected. The
  legacy aarch64 and riscv64 emitters still answer the overwritten value, recorded as known
  deviations (#2031). PATCH.

## 0.8.13 — 2026-12-06

- The shared IR builds functions that return, or call a function returning, a struct wider than eight
  words, and x86_64 selects them with its legacy hidden result pointer convention for a struct of eight
  words or more, so IR-built and legacy functions call each other either way (#1813). aarch64, riscv64
  and wasm keep such functions on their legacy emitters. A field read straight off such a call
  (`return f().x`, `if f().x == k`) now answers right in a function built from the shared IR. A
  function still emitted through the legacy path reads it as 0 (#2030). PATCH.
- An enum counts its layout size, not 0 bytes, in a `when size(T)` guard and in a tuple's size and
  component offsets (Types §6.1, §6.2). `pick(E, 42)` under `when size(T) >= 1` used to be refused at
  check time and now runs. `size((E, u8))` was 8 and is now 16, so it is no longer smaller than
  `size(E) + size(u8)`. The layout size of an enum without `@repr` is still a whole-word tag plus
  payload where Types §6.2 gives the smallest fitting `uN` (#2033). The same fix lets
  `standard_type_byte_size` and `layout_type_size_bytes` answer an enum's size in a seed-built
  compiler: the frozen seed emitted `return enum_layout(...).size` as 0, so a struct with an enum field
  read as not word-granular and the IR builder declined it. The seed-forms row is
  `call_sret_field_return` (#2030). PATCH.
- The shared IR reads a BYTE-tier struct pointee whole, `t := deref(p)`, where the struct has a direct
  `[u8; N]` field or only scalar fields with one narrower than a word (#1998; Types §6.1): a copy of
  the pointee's §6.1 image into a fresh local, read at its §6.1 field offsets, as every legacy reader
  of such a pointee reads it. x86_64 and wasm select such a function from the IR; aarch64 and riscv64
  keep it on their legacy emitters (#1727). A field reached through such a pointer and a `@packed`
  pointee are still not built by the IR. PATCH.
- The shared IR closes a value `if` whose one branch diverges (`else { panic(…) }`) as a match arm's
  body; it used to leave the region open, and the IR verifier failed the build with an internal error
  (`IR verify V7`). PATCH.

## 0.8.12 — 2026-12-05

- The shared IR now treats a module-global `mut` struct as a place, `addr @G` plus the field offset
  (#1639; Memory §1.6, Functions §2.3). It is bound whole to an `in out` parameter, a field of it to an
  `in out` scalar parameter, its fields are read and written in place, and it is read whole as a
  snapshot. Only a struct global the data emitters lay out one word per field is taken (a struct
  literal of foldable words, `lower_layout::global_word_struct_cells`, with a WORD-tier struct of scalar
  fields, narrow ones included); every selector addresses such a global. On x86_64 this fixes #1639's
  program, where the call wrote elsewhere and the global kept its old value (1 where 42 was due), and
  the module-global field of #1696 (139). Binding a global with a narrow or nested field to an `in out`
  parameter stays legacy and still loses the write (#2023). wasm keeps a caller of an `in out` scalar
  on its legacy path (#1692).
- A function holding an identity-class `bitcast` (a word-scalar or `ptr(<scalar>)` target, such as
  `unchecked bitcast(usize, p)`) is now built by the shared IR when a program is compiled, as
  `alatyr ir` already built it (#1781; Types §4.4, Memory §4.5). Each emit entry rewrites such a node
  into its operand for the legacy lowerers, and the builder met the operand under the bitcast's type and
  refused the function, so every backend emitted it through its legacy path. The builder now reads the
  nodes as written.

## 0.8.11 — 2026-12-05

- The shared IR now passes a scalar place to an `out` / `in out` parameter by its address, the caller
  half of #1962 (#1996; Functions §2.1, §2.3, §4.1): a scalar local (kept in a one-word frame object, its
  word canonical at any width), a scalar `out` / `in out` parameter passed on, a mutable module scalar's
  cell, a one-word field of a WORD-tier struct place and a one-word element of a word array. A narrow
  field or element, which a callee's whole-word store would overrun, stays refused. On x86_64 this
  fixes #1696's struct-field shapes, which the legacy caller passed by value and crashed (139); wasm
  keeps every such caller on its legacy path, which passes the value (#1692).

## 0.8.10 — 2026-12-03

- Scalar `out` and `in out` parameters are built as memory references in the shared IR: the callee
  loads through and stores to a pointer the caller passes, eliminating copy-in/copy-out (#1962;
  Functions §2.1, §4.1). The CSigParamMode refusal bucket (115 functions) is eliminated. PATCH.

- The shared IR now reads a `mut` module global of a niche-folded type, `mut G : Option(ptr(T)) =
  Option.None`, whole: a fresh one-word object copied from the global's address, in every position an
  aggregate takes (a return, a `match` scrutinee, an initializer, an argument) (#1960; Types §6.2).
  x86_64 selects such a reader from the IR at the label its data emitter already gives the global, one
  word, and its legacy emitter, its data cell and the IR now ask one predicate,
  `lower_layout::global_has_folded_ptr_cell`. aarch64, riscv64 and wasm still lay the global out as a
  two-word tagged pair, and the twins drop a store to it (#1961), so their selectors keep refusing it and
  those readers stay on their legacy paths. A store to such a global is not built by the IR yet.
- The shared IR builds functions that return, or call a function returning, a struct with a
  niche-folded `Option(ptr(T))` field, as one pointer word (#1963; Types §6.2, Memory §4.2). aarch64,
  riscv64 and wasm keep such functions on their legacy emitters (#1724). PATCH.

## 0.8.9 — 2026-12-02

- Promote 0.8.8 -> 0.8.9: byte-layout struct return fix removes an early refusal in the IR builder, lifting src coverage from 73.1% (4022/5502) to 75.8% (4171/5502) (#1956). Patch: internal IR coverage, no user-visible behavior change.

## 0.8.7 — 2026-12-01

- Promote 0.8.6 -> 0.8.7: null pointer literal folding in the IR builder (ib_value_at KPtr context, #1954). Patch: internal IR coverage, no user-visible behavior change.

## 0.8.6 — 2026-11-29

- Promote 0.8.5 -> 0.8.6: sign-only disagree tolerance in ib_coerce and VcLit context propagation lift IR src coverage from 68.5% (3767/5502) to 71.2% (3916/5502) (#1946). Patch: internal IR coverage, no user-visible behavior change.

## 0.8.5 — 2026-11-28

- Promote 0.8.4 -> 0.8.5: the seed carries inline write+exit syscalls for literal panics and refuses non-literal panics to the legacy emitter (#1949).

## 0.8.4 — 2026-11-26

- **A range view `u[lo..hi]` over a byte-field struct array starts at element `lo` (#1289).** With
  `Q := struct { a : u8, b : u8 }`, `u[1..3]` scaled its low bound by a word per element, so on x86_64
  `qs[0].a` read 0, `qs[1].b = 9` wrote the wrong element, and `for q in u[1..3]` read zeros.

- **A `for x in xs` whose `x` reuses a name bound earlier in the function no longer overwrites a live
  local (#1330).** The loop's hidden index was placed after the earlier binding, on whichever local
  followed it, on every backend.

- **`for x in t` over a local `[u8; N]` or `[i8; N]` array yields its elements (#1388).** On x86_64
  the loop read the packed bytes' first word as a data pointer and died with SIGSEGV.

- **`X : u64 = m::X + 1` beside a module `m` that declares its own `X` builds (#1567).** On x86_64
  the qualified `m::X` was answered from a cache entry of the bare `X`, and the compiler chased the
  initializer until it crashed (SIGSEGV).

- **A program that declares `bitcast` calls its own declaration (#1718).** `bitcast(10, 2) + 32`
  beside `bitcast := fn(a : u64, b : u64) -> u64 { a }` answered 34 on every backend, the call parsed
  as the prelude's reinterpret; the zero- and one-argument declared forms were refused at parse time.
  A call written `bitcast(T, v)` with a type first is still the reinterpret (Declarations §6.1).

- A struct literal with a path head is now the struct that path names, its named fields bound by name
  (Types §9.3; Modules §4.1, §4.2). `g::S(…)` through a module alias `g := geo` used to take a later
  module's same-named `S` layout on every backend (#1751). `geo::S(b = 2, a = 40)` used to store the
  values in the order they were written (#1929). A path head that names no struct is now refused at the
  literal.

- **An index read over a `Vec` of a struct another module also names reads the right struct (#1829).**
  `v[i].b` over `Vec(Node)` compiled to the constant 0 on x86_64 once any other module of the package
  declared a `Node`. The bare element type now resolves to the declaration of the module that spells
  it, else its nearest ancestor's (Declarations §5, MOD-16).

- A line that begins with `-`, `(`, `[` or `..` no longer continues the previous line (#1910; Grammar
  §2.6, SYN-12): those tokens are not continuing tokens, so the line starts a new statement. The
  parser used to read `return a` followed by a line `- 8` as `return a - 8`, `g` followed by a line
  `(42)` as a call, and a line `[0]` as an index of the expression before it. Inside `( … )` and
  `[ … ]` newlines stay free. A `for` header or a `match` arm pattern whose range `..` starts the next
  line is now refused, located, because the header or pattern before it is incomplete.

- `alatyr fmt` now breaks an overflowing binary-operator chain after each operator, the operator ending
  the line and the next operand starting the continuation line one level in (#1918; Tooling §4.3.3,
  TOOL-28). It used to break before each operator. Under Grammar §2.6 (SYN-12) a line that begins with
  `-` starts a new statement, so the old layout split a `-` chain into separate statements.

- A scanned source file or directory whose stem is not an identifier (`src/a-b.al`, `src/2d.al`,
  `src/fn.al`, a directory `src/my-lib/`) is now refused with a Config diagnostic located by its path
  (spec#192, recorded as MOD-17 after the pinned 1.12.0). A contextual keyword stem (`out`, `scoped`)
  is refused too while spec#199 is open. Newly rejecting a program the spec declares invalid is a
  PATCH.

## 0.8.3 — 2026-11-26

- **A name a module binds by an alias `f := other::f` or a listed projection `(f) := other` shadows an
  ancestor module's `f` in that module and its descendants (#1915, Declarations §6.1).** A bare call
  `f(40)` in `geo::child` called `geo`'s own `f` instead (140 where 42 was due), a generic `f` alike, and
  `check` judged the arguments against `geo`'s signature, refusing a valid call. A call through a
  shadowing alias that renames a generic function (`f := other::h`) is refused at the call with a
  located diagnostic until #1920 instantiates it, rather than failing at the linker. PATCH.
- The shared IR now builds pointer subtraction (`p - n`), str-local reassignment, `panic` as
  noreturn, `str_at` by integer address, `str.ptr` field reads, pointer-to-pointer bitcasts,
  and pointer arithmetic through struct field pointees (#1923; Memory §4.5). The compiler's own
  `src/` builds 576 more functions through the IR (3050 to 3626 of 5458, 66.4%). MINOR.

## 0.8.2 — 2026-11-24

- The sema pass resolves a qualified struct literal `x::S(…)` correctly when the caller's module also declares `S` (#1734). The shared IR backend now builds str.ptr field reads, str-local reassignment, and ptr-to-ptr bitcast. PATCH.

## 0.8.1 — 2026-11-23

- Seed carries the sema literal type context for syscall and qualified calls, plus the 8→16 call argument limit (#1897). PATCH.

## 0.8.0 — 2026-11-23

- **After a `for`, `while` or `loop` that re-binds an enclosing local's name, the name denotes the
  enclosing local again (#1848).** `for v in 0..3 { … }` followed by `v + r`, with an outer
  `mut v : u64`, was refused as a mix of signedness because the checker still typed `v` as the loop
  variable; a binding declared in a `while` or `loop` body leaked the same way.
- **A labeled block `@label(name) { … }` is refused, located, instead of losing its body (#1858).**
  Its statements were silently dropped on every backend. Until labeled blocks are implemented the
  compiler names the label and the issue; labeled `loop`, `while` and `for` are unchanged.
- **A `#` comment between a local's name and its `:` no longer drops the type annotation (#1859).**
  `v # note` / `: [u64; 2] = [40, 2]` was checked as unannotated and refused, and with `= deref(p)`
  it copied one word, so `v.len` answered 0 on x86_64. A comment after an uninitialized local's type
  no longer becomes part of the type either.
- The shared IR now builds two more index forms, each a checked read (#1865; Types §6.4, CG-13). The
  first is `bytes(x)[i]`, byte `i` of the `[u8]` view of a `str` (Stdlib appendix §3.6). It indexes
  `x`'s own `{ptr, len}` pair, checks `i` against its runtime length, and adds no code-point guard,
  because that guard belongs to a `str` index. The second is a runtime index into a module-global word
  array, `G[i]` with `[usize; N]` or `[i64; N]`. It checks `i` against `N`, then loads the 8-byte cell
  at `addr @G`. aarch64, riscv64 and wasm select `G[i]` from the IR. On x86_64 it stays with the
  legacy emitter, because the selector addresses only a scalar global cell, as it already did for a
  literal index. The compiler's own `src/` builds 103 more functions through the IR (2947 to 3050).
- **A binding declared in a block no longer outlives the block in the checker when it shadows an
  enclosing local (#1867).** After `if c { v : u64 = 5 … }`, the statement `v = 42` assigns the
  enclosing `mut v` again instead of being refused as an immutable binding (Declarations §6.1). The
  same holds after an `unchecked { … }` block and an allocator block.
- **A local whose `=` starts the next line is initialized (#1869).** `v : [u64; 2]` / `= [40, 2]` was
  taken for an uninitialized local: x86_64 laid out nothing (`v.len` answered 0), the other backends
  trapped, and an index read was refused at check. A line-leading `=` continues the declaration
  (Grammar §2.6, spec#172).
- **The GitHub gate runs FIXPOINT once, as a part of its own (#1873).** It ran at the head of each of
  the four parts, 38-59 minutes apiece, though the other parts build their own Stage1 from the seed.
  It is now a fifth parallel part, so the gate's critical path no longer adds FIXPOINT to the slowest
  part, and a FIXPOINT red is named `fixpoint` in one part instead of `before-parts` in all four. The
  two whole-program module checks over the compiler's own assembly (`callee_module_check.sh`,
  `type_module_check.sh`), which read FIXPOINT's `target/gas1.s`, run beside it as the
  `module-checks` stage, red when that file is missing, rather than inside E2E, where they skipped.
  The serial `scripts/full.sh` runs the same stages, in the same order.
- **The merge queue no longer stops at the IR coverage floors' follow commit (#1877).** `land.sh`'s
  main-provenance walk now accepts an integrator tail commit that changes only
  `scripts/ir_census.src.baseline` and `scripts/ir_census.targets.baseline`, as the integrator
  procedure requires after every landing that grows IR coverage; before, the next queue pass refused
  it as a commit that came through no pull request, and no PR could land.

## 0.7.1 — 2026-11-22

- **A generic instantiated at two same-named types from different modules is two instances (#1808,
  #1810).** On x86_64 a program that called one generic at `m::Node` and at the root module's own
  `Node` read the root's struct with `m`'s layout: 2 where the program says 40, with a clean compile.
  The function that read the wrong value called no generic. Comptime §3.2 gives each distinct set of
  type arguments its own instance, and Modules §6.7 makes their symbols distinct. An instance's
  identity and label now come from the module that declares each type argument, so the two instances
  get two symbols (`m__at__m__Node`, `m__at__main__Node`), and a struct named by a qualified path is no
  longer taken for the bare same-named struct. One instance written with different spacing
  (`ptr( u64 )`, `ptr(u64)`) is now emitted once instead of being refused as a duplicate label.
  An alias is the type it names (Declarations §1.3): `A := Node` shares `Node`'s instance, and two
  modules' `A`s over their own `Node`s, or `W := u8` and `W := u64`, are two instances, each reading
  its own layout or width. A brand is its own type (Types §5.4), so two modules' `Id := brand(Node)`
  are two instances too. A qualified `m::A` now names `m`'s alias even where the root declares its
  own `A`, in a plain read as well as in a generic. The same holds when the alias applies a type
  constructor: two modules' `P`s over `m::Box(u8)` and `Box(u64)`, over `ptr(Node)` of each module's
  own `Node`, or over `uint(8)` and `uint(64)` are two instances (Types §4.1), and an alias the
  compiler cannot follow (a tuple or an array) is identified by its own declaration rather than its
  name. A generic's type parameter `T` still shadows a module-level `T := u8` inside that generic
  (Declarations §6.1): `inner(T, h)` and `ptr(T)` in its body name the instance's argument, not the
  alias. Only a declaration the spelling module can name takes part (Modules §3): `pub u64 := u8` in
  a sibling module no longer turns `u64` written in another module into `u8`.
  aarch64, riscv64 and wasm do not yet call a generic in these shapes and still stop at their
  stubs there, a trap rather than a value.
- **A whole fixed array copied out of a pointer is the whole array (#1809).** On x86_64,
  `v : [u64; 2] = deref(p)` moved one word and left the rest of `v` as whatever the frame held, so
  `v[1]` changed from run to run, and `v.len` was 0. The reassignment `v = deref(p)` of a local
  declared `[T; N]` moved one word too. Memory §4.3 makes `deref(p)` load the whole place, and
  Types §6.4 makes a `[T; N]` value its `N` elements, so both forms now copy every element, for a
  byte or word integer element. Any other element type (a struct, `u16`, `u32`) is refused at the
  assignment with its source line, rather than moving one word. A zero-length `[T; 0]` copies
  nothing (Types §6.5). A length written as a named constant or a constant expression
  (`[u64; K]`, `[u64; 1 + 1]`) is refused, located, until the copy evaluates it (#1833).
  An array type written with a prefix attribute (`@align(16) [u64; 2]`) is the same array and
  copies too. A declaration with a `#` comment between its name and an array annotation is
  refused, located (#1859).
  A reassignment into an array local declared without `: [T; N]` (`mut v := [u64(0), u64(0)]`)
  is refused, located, until the copy reads the checker's type (#1844).
  A `[T; N]` local that reuses the frame slot of an earlier, out-of-scope array of the same name
  with another element type or length is refused, located (#1847).
  aarch64, riscv64 and wasm refuse both forms, at any length, until they copy them (#1811).
- **A call that leaves a parameter unbound, or passes too many arguments, is refused at `check`
  (#1822).** A statement call such as `g(1)` against `g := fn(a : u64, n : u64)`, an omitted `out`
  or `in out` parameter (#1466), a call to a function declared later in the module (the arity half of
  #1516), and a statement call with a surplus argument used to build or crash the compiler; the
  callee then read the missing parameter from whatever register held it, a silent wrong value or a
  crash. Each now fails with a located diagnostic naming the parameter (``the call leaves parameter
  `n` unbound``) or both counts. The value-position form, refused before as an `unbound name`, gets
  the same diagnostic. So does a call that omits its allocator parameter with no `alloc::with`
  around it (Functions §5.5 step 4; #1239 for the direct call); taking the caller's own allocator
  parameter as the ambient (step 2) is not implemented yet and is refused the same way (#1468), and
  so is an elided allocator in a struct literal, index, array literal, lambda body, field base or
  `deref` inside `alloc::with` (#1846), which was refused before as well. A call one argument short
  of a function with both an allocator parameter and a defaulted one (`dk(42)` against
  `dk := fn(ar : ptr(mut Arena), k : u64 = 7)`) may mean either; the specification does not say
  which yet (spec#171), so outside `alloc::with` it is refused rather than read in order, as it used
  to be (#1845 for inside). This is a patch: newly rejecting programs the specification declares
  invalid (Functions §2.3, §5.1), plus that one form it leaves undecided. An omitted `in` parameter
  with a default, and an allocator filled from an enclosing `alloc::with`, stay accepted. Generic,
  variadic, UFCS, overloaded and function-value callees are not judged yet (#1842, #1763), and a
  call in a `for` range bound or a `comptime if` arm is not reached (#1843). Binding an `out`
  parameter by projection is not implemented (#1702), so an omitted `out` is refused with the
  `in out` one.

## 0.7.0 — 2026-11-21

- **A whole struct read after `p.xs[j] = …` and leaf writes `p.xs[i].f = …` is no longer refused
  (#1507).** The checker discharged the element's definite-assignment marker with a call that passed
  seven arguments to a five-parameter function, so `q := p` failed `check` with `unbound name`
  although every field was written (Type System §9.4). Six more calls in the compiler's own source
  omitted a parameter (`in out nl` in three code-generator calls, an arena in two, a module span in
  a layout diagnostic) and read it from a stray register; they now pass the value in scope, and
  `defer_stmts_clean` drops a parameter it never used.
- x86_64: a struct literal with a niche-folded `Option(ptr(T))` field set to `Some(p)`, returned by
  value, kept its pointer. It was written as 0 and read back as `None` (#1688).
- **The shared IR builds `deref(q)` read whole when `q`'s declaration spells no type (#1786).** The
  builder now takes the pointee type from the one sema recorded for the `deref` node. That covers a local
  bound by inference (`q := get(p)`, `q := ptr(s)`), a match payload binding (`Some(q)` of an
  `Option(ptr(S))`, a payload of a program's generic enum instance), and a struct field (`deref(h.p)`,
  `deref(hp.p)`). Until now each of these was refused, so on x86_64 the function took the legacy path.
  That path answered a wrong value for `deref(hp.p)` through a `ptr(H)` (1 for 42 in
  `test/ir38_deref_field_ptr.al`); the default x86_64 path and wasm now answer 42 (#1799 keeps the
  legacy half). A type that another module writes is used only once it is proven to name the same
  declaration in this module; otherwise the read is still refused, under its own cause.
- The shared IR builds a read, a write or a whole copy through a pointer to a struct with an enum
  field, a niche-folded `Option(ptr(T))` field, a nested struct of word-wide fields or a fixed array of
  words, and passes such a struct by value. Each child sits at the place `lower_layout::field_byte_place`
  gives it, the image x86_64's legacy emitter reads and writes (#1786). The twins keep such functions
  on their legacy emitters. A child the image does not cover stays refused under its own cause: a
  sub-word scalar inside a nested aggregate (or a signed one in a by-value parameter), or an enum whose
  payload holds an aggregate.
- The shared IR builds functions that return, or call a function returning, a struct whose fields are
  sub-word scalars, `bool`, fixed arrays of word scalars, word-stored nested structs or scalar-only
  enums (#1786). A narrow field is returned as its canonical whole word, as the legacy emitters read
  it; on x86_64 a struct result of up to seven words travels in the legacy register set. A struct
  field that is not stored word by word, or an enum field that is generic, folded or holds an
  aggregate, is refused at build with its own located label.

## 0.6.0 — 2026-11-21

- **`deref(ptr(loc)).field` on a struct local reads the field (#554).** On x86_64 the read
  contributed nothing: `40 + deref(ptr(loc)).b` answered 40 where `loc.b` answered 101 in the same
  program, with a clean compile and no diagnostic. Memory §4.3 makes `ptr` and `deref` inverse on a
  memory-resident place, so the expression is the field read itself. It now reads the field at its
  byte offset with its own width and sign, for narrow-field and `@packed` structs as well as
  word-sized ones; reading a whole struct, `str` or payload-carrying enum field this way is refused
  with a located diagnostic instead of copying one word of it, and so is a raw union member,
  which has no sized member read there yet. aarch64, riscv64 and wasm still stop
  at their field-access stub there (#1187), a trap rather than a value.
- The shared IR now builds the `bitcast` crossing between a pointer and a register-width integer, in
  **either direction**, as one word carried unchanged (`OpBits` at the width the two types share): reading
  an address out as a `usize`, and fabricating a `ptr(T)` from one (#980; Types §4.2's `reinterpret` row
  and §4.4, Memory §4.5, ABI §6 one integer register class). Each of the four selectors moves the word.
  The builder builds the crossing only inside an `unchecked` grant, as Memory §4.5 requires, although
  `check` does not yet refuse the ungranted form (#1780). `v1_conv`'s `OpBits` rule admits exactly one
  side being a pointer and refuses a float against a pointer. A width that differs (ill-formed, Types
  §4.4; still accepted by `check`, #1747) and a float against a pointer stay refused at the `bitcast`.
  On the emit path a function now selected from the IR on every backend is one that fabricates a pointer
  to a user type (`bitcast(ptr(S), a)`). A word-scalar or `ptr(<scalar>)` target is still erased into
  its operand at every emit entry while sema's record stays the target's (#1781), so such a
  function stays with the legacy emitter, which already lowers it; `alatyr ir` shows the builder's rule
  for those.
- The shared IR builder now builds `str_at(p, n)` with the two operations that surround it in a
  source scanner: byte-pointer arithmetic `p + n` and `==` / `!=` over `str` (#980, slice IR-36).
  - `str_at` is the raw view of `n` bytes at `p` (Stdlib appendix §3.6).
  - `p + n` is built for a pointee that is a one-byte integer and an unsigned offset, the one shape
    where a byte offset and an element offset are the same address (spec#170 asks which one the
    language means for a wider pointee).
  - `str` equality compares lengths, then bytes (STD-4).
  The builder now builds 370 more of the compiler's own functions (1353 of 5299 to 1723 of 5312), which
  x86_64 takes from the IR rather than from the legacy emitter. It also fixes, for every function
  the IR now builds, a silent wrong value of the legacy emitter: there, `unchecked str_at(…)` was
  not recognised as a view (#1782). Every shape left out is refused with a cause of its own: another
  operator, a wider or unspelled pointee, a signed offset, a `usize` address for `str_at`, and an
  equality of other views.
- The shared IR builds a read or write through a pointer to a struct whose fields are scalars narrower
  than a word, laid out one word per field (`deref(p).f`, `p.f`, `p.f = v`, `v : S = deref(p)`). A
  narrow field is read with its width's extension and written as the whole canonical word, so the
  legacy emitters' whole-word accesses still agree (#1786). `alatyr ir` splits the old `expr Deref:
  struct pointee not in the WORD tier` into the cause that refused: a `@packed` or byte-layout struct
  pointee (x86_64's legacy `p.f = v` disagrees on that layout, #1790), a struct pointee with an array
  or aggregate field, or a struct not laid out one word per field.
- **`check` on a single-file package with a manifest binding no longer depends on a stray register
  (#1822).** The `check` path built the manifest's hidden `Package` type with one argument too few,
  so its field count was whatever the register held: harmless by luck under seed 0.5.0, a
  `rt: StrBuf overflow` once the caller next to it is emitted from the shared IR. It now passes the
  count the build path passes. The checker hole that accepted the short call is #1822.

## 0.5.0 — 2026-11-20

- A whole-value assignment `p = v` to an `out` / `in out` struct or enum parameter now reaches the
  caller's place on every backend (#1633; Functions §2.1, §2.3, §4.1): the shared IR builds it, as the
  value in its own object copied whole through the caller's address, so such a function no longer
  refuses to build. The legacy emitters still refuse it (`alatyr x86-legacy`). Beside an `in` or
  by-value parameter that may alias the target the store stays refused on every backend (#1637), and the
  refusal no longer advises assigning the fields one by one, which answers the aliased value there.
- `alatyr ir` names the cause of a refused call instead of reporting `expr Call` for all of them
  (#1733): `call: generic callee`, `call: several functions of that name`, `call: built-in or intrinsic
  callee`, `call: extern callee`, `call: more than eight arguments` and the other `call: …` labels, one per
  cause, so the IR census ranks them. Which functions build, and what they build to, is unchanged.
- The shared IR builder now builds a call spelled with a module path (`m::f(…)`) when the
  rest of the call is in its subset (#1744). It takes the callee from the resolver x86's own
  call emission uses. On x86_64 that moves more functions of the compiler's own build, and of
  any multi-module program, from the legacy emitter to the IR. Three kinds of callee are still
  refused, each with a named cause: an overload set, a generic, and a callee from another
  module whose signature reaches a type name declared more than once (through an alias, a
  field or a variant payload too). On aarch64, riscv64 and wasm, a module-path call whose
  module was dropped because two functions would share a bare label (#41) stays refused, so
  it keeps its trap rather than calling the caller's same-named function.
- **A call's arguments are now judged against the declaration it names, wherever that declaration is
  written (#1746).** A module-qualified call `util::f(x)`, and an unqualified call to a function written
  after its caller, had their arguments checked against nothing: sema looked the callee up only among
  the declarations before the caller, and by a spelling a qualified name never matched. A struct passed
  to `x : u64` compiled and every backend answered a value read off the struct's bits. Module-level
  declarations are order-independent (Declarations §7.1), so the callee is now found among all of them,
  and a qualified `m::f` names `f` in module `m`. Such a call is refused with `type mismatch` at the
  argument, exactly as the same call to a function written earlier always was (Functions §2.2,
  Types §4.1, §4.3). No program in the test corpus changed its answer apart from the new fixtures.
- **A call through a local or parameter is no longer judged against a same-named module-level
  function.** `f(s)` for a parameter `f : fn(S) -> u64`, or `pick(s)` after `pick := g`, was refused
  with `type mismatch` when the module also declared `f(x : u64)` or `pick(x : u64)` above the caller,
  because the checker read the module-level function's parameters. The inner name wins within its
  scope (Declarations §6.1), so such a call now compiles and runs the bound function.
- **An unqualified call, a method call `w.get()` included, is now checked against the function the
  caller's own module names (#1753).** With `get(u64)` in the package root and `get(W)` in its module
  `m`, the root's `w.get()` passed sema's check as if the two formed one overload set, and every backend
  ran the root's `get(u64)` on the `W`: x86_64 answered a value read off the struct's address, which
  moved with the program around it, or crashed; the other backends trapped. A module's scope holds its own
  declarations and its ancestors', not a child's (Modules §3, §5), and `w.get()` is the call `get(w)`
  (MOD-3), so no `get` the root can name accepts a `W`. Such a call is now refused with `type mismatch`
  at the call, in either module order (Functions §1.4). The specification's spelling for `m`'s
  function is the qualified `w.m::get()`, which the compiler does not accept yet (#1366).
- `alatyr ir` names the cause of a refused assignment or declaration instead of reporting `stmt Assign`
  for all of them: `assign: whole value into an out/in out aggregate parameter`, `declaration: struct or
  enum literal of a type the builder does not lay out` and the other `assign: …` / `declaration: …`
  labels, one per cause (#1758), so the IR census ranks them. Which functions build, and what they build to, is
  unchanged.
- The shared IR builder now builds a bare call `f(…)` when other modules also declare a function
  named `f` (#1772). It used to refuse every such call as an overload set, but an overload set
  is several functions in one scope (Functions §1.4), and a module binds a name only once
  (Modules §5). The call now means the function the calling module binds: its own declaration,
  or the one its import names (`f := M::f`, `(f, g) := M`). The builder takes it from the
  resolver x86's own call emission uses. On x86_64 that moves 51 more of the compiler's own
  functions, and the same shape in any multi-module program, from the legacy emitter to the IR.
  A bare name the calling module neither declares nor imports stays refused with a cause of its
  own, and so does a call into the module's own overload set.

## 0.4.0 — 2026-11-18

- **`alatyr ir` names why an aggregate result keeps a function out of the shared IR (#1033).** Every
  such refusal used to read `signature: aggregate result wider than two words`, although the builder has
  taken results of up to eight words since #1026 and width was only one of the reasons. Each cause now has
  its own label. A struct result: wider than eight words, no fields, a byte-layout struct, a generic
  struct, or the first field the convention cannot take (a fixed array, a sub-word scalar, a brand or
  alias of a scalar, a float, or a type that is no scalar). Any other result: a view, a fixed array, an
  enum or generic enum instance the register tier cannot lay out, a tuple, a scalar reached only through
  a type alias, a float, a function type, `Never`, and a type that is really unresolved. What builds is
  unchanged; only the report of what does not, and so `scripts/ir_census.sh`'s ranking, moves.
- **The shared IR builds a generic enum instance whose payload is a struct or an enum (#1033).**
  `Option(P)`, `Result(u64, E)` and `Option(Option(u64))` were refused as results, locals, parameters
  and payloads with the label "generic enum instance result the builder cannot lay out". The builder
  now lays such a payload out as a sub-object at the offset and size the layout authority gives
  (`lower_layout::enum_layout`, `agg_words`): it builds it in place in a variant literal, copies it
  out at a `match` binding, and passes an enum error through `?` unconverted. A payload whose type is a
  brand, a required type or an alias over a scalar takes sema's kernel type for that name. On aarch64,
  riscv64 and wasm, whose legacy emitters lay these instances out differently, a function whose
  signature carries one stays legacy, as does every call to it.
- A program that declares its own function named like a built-in the compiler recognised by spelling
  (`size`, `align`, `len`, `str_at`, `str_eq`, `byte_at`, `bytes`, `panic`, `forget`, `expect`, `sub`,
  `shl`, `shr`, `rotl`, `rotr`) now has its calls reach that function on every path (#1434). On the
  x86_64 path a function takes when the shared IR does not build it, such a call crashed the compiler
  (exit 139) or was silently replaced by the built-in (`align(10)` answered a type's alignment, and
  `forget()` dropped the call). Grammar §2.3 makes built-ins prelude identifiers, not keywords. An
  undeclared call keeps its built-in meaning unchanged. A declared `bitcast` is still parsed as the
  reinterpret (#1718). Such a call is accepted only when the declared function is shown to accept every
  argument; any other call, such as a `str` field passed to `len := fn(x : u64)` or a `u64` passed to
  `len := fn(s : str)`, is refused with `type mismatch` at the argument (#1719). The
  specification has not yet decided whether such a declaration replaces the built-in or adds to it
  (spec#166).
- **The shared IR builds a niche-folded `Option(ptr(T))` — one pointer word, no discriminant
  (#1576).** A local of that type, a parameter and argument, a result and a call to such a function,
  and a `match` over one are now built from the IR. Before, the builder refused every one of them —
  a parameter was `signature: parameter type names no struct or enum resolvable here`, a result
  `signature: aggregate result wider than two words` — and the legacy emitter took them over.
  `Option(ptr(T))` is exactly pointer-width (Types §6.2/§7, Memory §4.2): `None` is the payload's
  null pattern and `Some(p)` is the pointer itself, so a `match` tests that one word against zero and
  the absent case writes it. On x86_64 it crosses a call as every aggregate does — in as the address
  of a caller-owned copy, out as one word in the result register — which is the convention x86_64's
  legacy emitter already uses, so an IR-built function and a legacy one exchange folded options in both
  directions there at the same value (measured 42 on the default, `x86-legacy` and `x86-ir` plans).
  The aarch64, riscv64 and wasm selectors keep such a signature, and every call to one, on the legacy
  emitter (`ir::sig_pins_legacy`): theirs reads an aggregate parameter's payload at `[#8]`, the
  unfolded tag and payload pair, a different shape from the folded word. A folded option whose signature
  mentions none — a local read with `match` — is IR-built there too, and that moves a value: where the
  parent refused it and each of those legacy emitters trapped (`unsupported match statement`, 133 on
  aarch64 and riscv64; `unreachable`, 134, on wasm), all four backends now answer 42. An `Option` or
  `Result` over a struct, an enum, a slice or a `bool` payload is not built yet and keeps its located
  refusal.
- `check` now refuses an immutable place bound to an `out` / `in out` parameter — newly rejecting
  programs the specification declares invalid (Functions §2.3, Memory §3.1/§3.3/§3.4), so this is a
  patch. An immutable local, an `in` parameter handed on, a literal, a field of an immutable struct,
  an immutable fixed array, an element of an immutable array and an immutable module global were all
  accepted there, and the callee wrote through them; the direct store `x = v` / `x[i] = v` /
  `s.f = v` already answered `check: immutable binding`, and this route now asks that same question of
  the same root. A `mut` local, an `in out` parameter re-passed, a whole `mut` array and the UFCS
  receiver keep compiling. A **generic** callee is not judged at all, so a call to one — including
  most of `lib/`, whose place-parameter APIs are generic (`Vec`, `Deque`, the `fmt` writers) — stays
  open; the non-generic ones (`StrBuf`'s eight `in out s : StrBuf` methods) are covered. That
  residual is tracked on #1663; `ptr(mut …)` over an immutable place has its own entry.
- `check` now refuses `ptr(mut …)` taken to a place whose write path is not writable — newly rejecting
  programs the specification declares invalid (Memory §4.4, §3.1/§3.3), so this is a patch. Memory
  §4.4: "an immutable place yields only `ptr(T)`", and a permission "may only be dropped, never
  gained". `ptr(mut v)` of a local declared without `mut`, of an `in` parameter, of an element of an
  `in` array parameter or of an immutable struct local were all accepted, and a write through the
  pointer then changed an immutable place; the refusal is `check: immutable binding` at the place's
  root, the direct store's own wording. `ptr(x)` of any place, and `ptr(mut x)` of a `mut` local, a
  `mut` global or an element of a `mut` array, keep compiling.
  - `dyn_over` has no carve-out (Functions §1.6, as spec#152 decided): `dyn_over(ptr(mut s))` over a
    store declared without `mut` is refused like any other such address. Write the canonical
    `dyn_over(ptr(s))`, which builds the same `dyn` value over any store; the `mut` form stays
    admissible over a `mut` store.
- `alatyr fmt` keeps the `mut` qualifier on `ptr(mut xs[1])` and any other postfix-chain operand. It
  rendered `ptr(xs[1])`, which since the entry above is a different program: the formatted text of a
  refused source compiled.
- **An `@inline` call expanded into a caller the legacy x86_64 emitter builds answers the body's final expression (#1664).** A block is an expression whose value is its final expression (Control Flow §3), and a `-> T` body fills its anonymous output from that expression exactly as it does with `return` (Functions §3.3, §3.4), so the expanded call owes the value of the body's last expression. The expansion emitted only the body's statements, so `@inline mid := fn(k : u64) -> u64 { b : u64 = k + 1; g(b) }` answered `b` where `g(b)` was due. The tail expression is now delivered by the same convention an explicit `return` of it uses; a result shape the expansion does not deliver at its inline-end label — a byte array, a niche-folded `Option`, a `str` or slice, an enum with a payload — is refused with a located diagnostic rather than answering a wrong value. The shared IR already substituted the whole body and answered correctly (#1074, #1084), so this is the legacy half of one rule.
- The fixed-array parameter plan now derives its caller edges from the tree the emitters actually see,
  after the driver's rewrites, and not from the source text alone (#1675): a `__hoflam<N>` clone and a
  lifted lambda are callers in their own right, each tried by the fixpoint with its own answer, and a
  call the text scan cannot attribute to the declaration that makes it — an index or iterator desugar, a
  call inside a clone whose callee's name is in no source file — now reaches the plan as an edge of its
  own. No function is freed by this today: the walk only ever adds edges, and where the walk and the scan
  disagree the plan holds, so every program selects exactly what it selected before. What the tree cannot
  see stays held and stays with the text scan — a name the emitters pick by its literal spelling, a
  `@convert`, an occurrence outside every declaration.
- **An `@inline` comptime-variadic call answers the pack, not just the tail (#1681).** A callee marked
  `@inline` whose last parameter is a bare `...` rest is expanded at its call site by both markers:
  Codegen §3.5 (CG-10) substitutes the body with no `call`, and Functions §7.1 monomorphizes it over
  the trailing arguments, which form the comptime pack its `comptime for` walks. The call site chose the
  `@inline` expander, and that expander binds every parameter as an ordinary value — it never handed the
  pack over, so the loop unrolled zero times and only the body's final expression survived:
  `@inline sum := fn(args : ...) -> u64 { mut t : u64 = 0; comptime for a in args { t = t + a }; t + 2`
  `}` with `sum(20, 20)` answered 2 where 42 was due, on the default, `x86-legacy` and `x86-ir` plans
  alike. A comptime-variadic callee now goes to the variadic expander, which threads the pack and still
  emits no `call`, so both contracts hold; a plain `@inline` callee keeps its own expander unchanged.
- **An `out` / `in out` scalar bound to a module global or an array element reaches that place
  (#1684).** Functions §2.3 binds an `in out` parameter by a place argument — "a place-expression the
  callee reads and writes **in place**" — and requires it to be a mutable place (Memory §3), which an
  element of a `mut` array and a `mut` module global both are. Neither was written: the x86_64 emitter
  passed the address of the caller's first frame word for a global, so `give(g)` stored 10 into the
  caller's frame while `g` kept its old value and `g + 12` answered 12 where 22 was due, and it passed
  the element's VALUE for an array element, so `put(a[0])` stored through the integer 1 and died with
  SIGSEGV. Both now pass the place's own address — the global's `.data` label, the element address the
  index machinery already composes for every base — so the callee's write is visible to the caller. A
  name that is neither a bound local nor a `mut` global is refused with a located diagnostic instead of
  silently addressing frame slot 0. The shared IR declines these signatures, so this is the legacy
  emitter honouring the same rule. Two element places are refused with a located diagnostic for now:
  a one-byte element (`[u8; N]`, `[i8; N]`, a byte field or view), because the callee still writes
  its place a whole word wide and would overwrite the neighbouring bytes, and an element of a
  module-global array.
  On wasm, which passes every scalar argument by value and has no place passing for one, a write to a
  scalar `out` / `in out` parameter now traps instead of being lost: `give(g)` answered 12 there too,
  and `bump(g)` twice answered 105 where 111 was due (#1692). A callee that only reads its `in out`
  scalar is unaffected.
- **The shared IR's niche-folded `Option(ptr(T))` shape now asks that the absent variant was seen
  (#1687).** The builder takes the one-word folded layout — no discriminant, `None` the all-zero word,
  `Some(p)` the pointer itself (Types §6.2/§8, Memory §4.2) — only for the shape that claim rests on:
  exactly two variants, one carrying discriminant 0 with no components and the other exactly one. It
  asked that the discriminant-0 variant carry no components by reading back a counter left at zero, which
  answers zero both when that variant was seen with no components and when no variant carried discriminant
  0 at all; the second answer passed the guard and folded a type whose null pattern is not its absent case.
  The variant is now counted explicitly and required to have been seen. No program the compiler accepts
  today reaches the difference — the prelude's `Option` puts `None` first, at discriminant 0 — so every
  build is unchanged; the guard now means what its prose says, one declaration before it could fire.
- A fixed array of struct or enum elements, `[P; N]`, and an aggregate local declared without an
  initializer (`mut p : P`, `mut xs : [P; 2]`) are now built from the shared IR on every backend (#1705):
  one frame object of `N * stride` bytes, the stride the element's size rounded up to its alignment
  (Types §6.4), indices checked like a scalar array's. Programs that aarch64, riscv64 and wasm answered
  with a fail-loud stub, and that x86_64 refused, now run; an uninitialized `[T; N]` no longer writes its
  elements over the x86_64 frame when its function is built from the IR (#1708). Arrays of `@packed` or
  otherwise levered structs keep their refusal.
- **The shared IR takes a niche-folded `Option(ptr(T))` whatever its variant order (#1711).** Types
  §6.2 folds the single extra variant into the payload's niche whatever its position, but the builder
  took the one-word folded layout only when the nullary variant was discriminant 0. The compiler's own
  `src/ast.al` declares `Option` with `Some` first, so every function in `src/` with an `Option(ptr(T))`
  parameter was refused. The shape is now one nullary and one single-component variant in either order,
  and every folded variant test goes through one helper that tests by meaning (`None` is `word == 0`,
  `Some` is `word != 0`), never by discriminant: a `match` arm and the `?` operator. `?` on a folded
  operand also stopped reading its payload at byte 8 of the one-word object, which the IR verifier
  refused as an internal error (exit 70) even for the prelude's `None`-first `Option`.
- **The shared IR builds `deref(p)` read whole, and names why it does not (#1723).** In value context
  `deref(p)` loads the pointee (Memory §4.3). When the pointee is an aggregate, the builder now copies it
  out of the address into a fresh value of its own, as it already did for a parameter passed by reference.
  It does this only when the operand's declaration spells the pointee type: a pointer name declared
  `ptr(T)`, a call declared `-> ptr(T)`, or `bitcast(ptr(T), x)`. The pointee must also be an enum in the
  shared layout or a struct in the WORD tier. So `v : S = deref(p)`, `match deref(q) { … }` and
  `f(deref(g()))` are built where they were refused. An enum whose variant carries a niche-folded
  `Option(ptr(T))` component is laid out too: the component is the one pointer word in its slot
  (Types §6.2), and a match binding over it is an `Option` value that can be matched again.
  On aarch64 and riscv64 such functions stay with the legacy emitter for now: it stores
  `deref(dst) = <aggregate>` as one word (#1727) and lays the folded component out differently (#1724),
  so an IR-built reader would see a half-written value. wasm keeps the folded-component functions
  legacy too (#1724).
  Every remaining refusal names its cause instead of a bare `expr Deref`: the pointee type is not
  spelled, the builder does not lay out the pointee, the struct is not in the WORD tier, the scalar is
  narrower than a word, or the callee is declared in another module (reached through an import alias)
  and its pointee name is not proven to denote the same type in the calling module (Modules §3, §4.1).
- **x86_64: a negative narrow signed payload no longer reaches a legacy caller zero-extended (#1726).**
  A function built by the shared IR wrote an `i8`, `i16` or `i32` enum payload component at its own
  width into a zeroed word, so a legacy-emitted caller read `Result(i32, u64).Ok(-12345)` as
  `4294954951`. The builder now writes such a component as its whole canonical word, sign-extended,
  in a variant literal and in `?`'s error pass-through.
- **x86_64: a function with a float parameter is no longer built by the shared IR (#1728).** The
  selectors took the parameter from an integer register while a legacy caller passed it in `%xmm0`, so
  `bits(x : f64)` called from legacy code read the wrong bits. The function, and an IR-built call that
  would pass a float argument, are refused with "signature: floating-point parameter" and stay
  legacy-emitted.

## 0.3.2 — 2026-11-15

- **A `Vec` element read as `v[i]`, `v.at(i)` or `v[a..b]` keeps its whole struct, `str` or enum value on
  x86_64 (#987).** The legacy lowerer typed the result of an auto-ref generic call only from explicit
  type arguments, so `e := v[0]; e.fd` read 0, `s := v[1]` lost its length, and a struct or enum
  element passed straight to a function segfaulted. The lowerer now completes the omitted type
  arguments into the explicit, module-qualified call before it types the result, for a callee
  declared in the standard library's `alloc::vec` (asked by module identity, so a package's own
  `src/alloc__vec.al` is not taken for it) and an element type that is a scalar, `str` or a uniquely named
  non-generic struct or enum; any other call keeps its earlier behaviour. Fifteen container
  matrix cells move from CRASH to OK, including the five `v.at(i)` cells of #1256.
- **A source file is the standard library only when it sits under the compiler's own `lib/` (#987,
  #655).** Both `check`'s trust and the lowerer's stdlib test used to accept any path containing
  `/lib/` outside the package's source root. On a direct multi-file build a user file such as
  `mm/lib/badmod.al` was therefore skipped by `check`, so an unbound name in it failed only at the
  linker. It is now checked like any other user module, and the error names its line.
- **The shared IR builds `str` values: literals, `.len`, `s[i]`, and `str` parameters, arguments and
  results (#1576).** A `str` is the two-word view of its bytes, a literal's bytes addressed read-only.
  `s[i]` now checks the code-point boundary as well as the range, so an index into the middle of a
  multi-byte character traps (Stdlib appendix §3.6; #1550) wherever the function is built from the IR;
  x86_64 answered the continuation byte before. On aarch64, riscv64 and wasm, whose legacy emitters
  build no `str` value at all and trapped on every one, a function that uses `str` literals and locals
  is now built from the IR and answers; a function with `str` in its signature, and a call to one,
  stays with the legacy emitter there (its convention is not measured), so it still traps. A `for`
  over a `str`, an `embed(path)` literal, a re-slice of a `str`, and a literal holding `\u{…}` or an
  escape Grammar §2.4 does not list (the parser still misreads those, #1676) are not built yet.
- **A module constant declared as a pair of `when` alternatives has exactly one declaration on the
  target, in `check` and in `alatyr ir` (#1577).** A declaration whose guard folds false is absent
  (Comptime §7.1, §9.2), but sema's name pick still counted it. The two alternatives tied and the
  name went untyped, and the `ir` verb, unlike the emitters, did not fold the guards before its prune.
  So every function reading such a name, `std::sysno::MMAP` among them, was refused by the IR. Sema's
  pick now skips the absent declaration, and the `ir` verb folds the guards as the emitters do. A side
  effect: `check` now types such a name, so `bonus := 0 when …` is an `i64` (Types §9.1). Mixing it
  with an unsigned operand without a conversion is now refused, as it already was for an unguarded
  `bonus := 0`.
- **The shared IR builds fixed-array parameters, and copies an array field (#1626).** A function with an
  `xs : [T; N]` parameter of 8-byte elements, a call to one, and an array copy from such a parameter or
  from a struct's array field (`ys : [u64; 3] = s.arr`) are now built from the IR; before, the builder
  refused them and every backend kept a legacy emitter that answered a wrong value (x86_64 trapped or
  answered 17 where 42 was due, aarch64 224 and 5) or trapped. The array is passed as its address, the
  convention every legacy emitter uses; Functions §4.1's copy for an `in` array is not made yet (#1632),
  so a function that writes an element of its array parameter is not built from the IR and keeps its
  legacy emitter.
  A function with an array parameter is built from the IR only when every function that may call it is
  too (on every target): the aarch64 and riscv64 legacy emitters pass an array field or element by the
  value of its first element, and the twins' legacy array copies are wrong, so a legacy caller keeps the
  legacy callee and its trap (aarch64 and riscv64 had answered SIGSEGV or 1 there with the callee built).
  A function the compiler calls without its name at the call site — the index operator's `at`,
  `index_set` and `index_range`, a `@convert`, any other name the compiler synthesizes — or whose name
  is used other than in a direct call, as a function value, keeps its legacy emitter on every target.
  `alatyr ir` notes beside such a function what the rule decides.
- **An array or tuple parameter keeps its direction, so a write through an `in` one is refused (#1632).**
  The parser recorded `xs : [T; N]`, `in out xs : [T; N]` and `out xs : [T; N]` the same way, so `check`
  accepted `xs[0] = v` through a plain `in` array parameter and the write reached the caller's array.
  An element write through an `in` array or tuple parameter is now `check: immutable binding` at its
  line (Memory §3.4); an `out` / `in out` one still writes the caller's array. A call the shared IR
  builds now passes an `in` array as the address of a caller-owned copy (Functions §4.1), so a write
  the callee makes through an `in out` argument naming the same array does not reach the copy; a call
  the legacy x86_64 lowerer emits still passes the caller's array itself (#1637). An element write
  through an `in out` array parameter is built by the shared IR on every target instead of trapping on
  aarch64, riscv64 and wasm32.
- The fixed-array parameter plan sees two callers the source text attributes to another function
  (#1662): a function called from a higher-order function that the driver clones for a capturing
  closure is held to its legacy emission on every target, and on x86_64 a function called from an
  `@inline` function stays legacy, because the legacy emitter expands that body into callers the plan
  does not relate to it. `scripts/ir_ap_names_check.sh` now sees a literal-name pick behind `!=` and a
  comparison-route name holding a digit, with a self-test plant for each.

## 0.3.1 — 2026-11-14

- **Returning an integer of the other signedness is a compile error (#942).** `fn() -> u64` that
  returned an `i64` local, for example `a := 0` then `return a - 1`, compiled and answered
  `2^64 - 1` on x86_64. Signed↔unsigned is a numeric conversion, and Types §4.3 makes it explicit. A
  `return` and a fn's tail are now refused at the returned value with their own diagnostic. That
  includes an untyped module constant: `K := 42` is an `i64`, so returning it from `-> u64` is refused.
  Write `u64(v)`, or declare the binding with the type it is returned as. A literal still takes the
  declared result's type. Three result sinks are not checked yet (#1348): a `return` inside
  `comptime if`, a `match`-expression tail, and a generic `-> T` returning an inferred local.
  Arguments, assignments and width follow in later slices of #942.
- **The shared IR builds `in out` and `out` struct and enum parameters (#1026).** Such a parameter is
  bound to the caller's place by reference (Functions §2.1, §4.1), and a call passes that place's
  address, never a copy (§2.3). Before, the builder refused every function with one and every call to
  one, so aarch64, riscv64 and wasm fell back to their legacy emitters and trapped. A whole `p = v`
  into such a parameter, scalar `in out`/`out`, array and slice-variadic parameters stay refused.
- **The merge queue composes through an append-only conflict in `scripts/e2e.sh` instead of sending
  it back (#1390).** Every fixture PR appends its `run` rows at the end of one list, so every second
  queued PR came back as "conflicts with main" for a hand rebase. A batch now composes through such a
  conflict when BOTH sides only added lines at one anchor: both runs are kept, ours first, and the
  merge commit says so (`scripts/land.sh --settle-append-only`, called by the queue from the base's
  copy). A conflict where either side rewrote or deleted a line, one in any other file, and one in a
  counted registry (`scripts/seed_forms.tsv`, `scripts/known-deviations.tsv`) stay refusals.
  `CHANGELOG.md` is not settled here: an entry is a `changelog.d/` fragment since #1566.
- **A `Slice(T)` over a narrow array reads the right elements on x86_64 when the shared IR builds both
  ends (#1514).** A range slice of a `[u16; N]`, `[u32; N]`, `[bool; N]` or inferred `[u8; N]` local,
  passed to or returned from a `Slice(T)` parameter or result, iterated with `for` or indexed, read
  the wrong bytes: the array kept one word per element while the reader stepped the element's own
  size. The shared IR now lays the array out at the element's own stride (Types §6.4), so
  `pass(a16[0..3])[2]` and `for x in s` answer the stored values when the IR builds the function that
  cuts the view and every function it reaches. A narrow-element view never crosses between a function
  the IR builds and one it does not: such a call keeps both ends on the previous emitter, which still
  reads some of these views wrong (#1559). aarch64, riscv64 and wasm keep such functions on their
  previous emitter, unchanged.
- Merge queue: `ALATYR_QUEUE_RUNNER=github` gates a batch as speculative stacks (main+A, main+A+B,
  … up to `ALATYR_QUEUE_DEPTH`) on parallel `gate/**` runs and lands the deepest green prefix in one
  push of exactly the gated object; a red stack over a green one isolates its member, and a verdict
  counts only for the base its stack was composed on. omen stays the default (#1571).
- **A whole `p = v` into an `out` / `in out` struct or enum parameter is refused on every backend
  (#1633).** No legacy emitter wrote it back to the caller's place (Functions §2.1, §4.1): aarch64,
  riscv64 and wasm answered the caller's old value, and x86_64 refused it only through an unrelated
  slot-width check. It is now one located refusal, shared by the four legacy emitters, until the shared
  IR builds the store. A bare `ptr(mut P)` is no longer taken by the IR as an `in out P` place (#1635).
- Landing provenance: a seed-forms retirement in a promotion's tail (the row and its planted program,
  nothing else, above the reseed) is an integrator tail commit, so a promotion that answers a seed form
  no longer stalls the merge queue; a retirement carrying `src/` changes, or with no reseed under it,
  is still refused (#1648).

## 0.3.0 — 2026-11-13

- **A generic call's struct or enum result can be passed straight on (#1256).** `same(mk(S1, x), y)`
  and `same(vec::at(S1, ptr(v), i), y)` crashed: the first returned word was handed over as the
  argument's address. The result is now staged in a block and its address passed. A `-> T` instance at
  a generic enum such as `Option(u64)` also returns its payload now, not the discriminant alone. Such a
  call at an enum wider than seven words (`mk(Option(S9), …)`) returned a wrong value or crashed; it is
  now refused at the call until it gets a hidden result pointer (#1324).
- **A cycle among module-level comptime initializers is a compile error (#926).** `A := A + 1`, the
  pair `A := B + 1` / `B := A + 1`, and a ring of any length, also through a struct field, an array
  element, an `if`, a conversion or an enum payload (`A := S(e = E.X(A.k), k = 7)`), were accepted by
  `check`. The x86_64 backend then crashed (SIGSEGV, no diagnostic) or, for some forms, built a
  program from a value with no evaluation order. Declarations §7.1 makes the cycle a compile error,
  and `check` and `build` now refuse it with one located diagnostic at the declaration. A reference
  is judged by the binding it names, so `X : u64 = m::X + 1` beside a module `m` that declares its own
  `X` is not a cycle and is not refused. An invalid program that used to crash or build is now
  rejected; a program that stops compiling here was relying on a bug.
- **A parameter or local named like a module `str` or struct constant now wins over it on x86_64
  (#598).** With `M := "abc"`, `f := fn(M : str) -> u64 { s : str = M ; ... }` bound `"abc"` instead
  of the argument. So did `return g(M)`, which passed the constant to `g`. With `C := S(k = 3, m = 4)`,
  a parameter or local `C` copied as `p : S = C` gave the constant's fields. All of these compiled
  cleanly and ran on with the wrong value. The inner name now wins, as Declarations §6.1 requires. A
  shadowed array or enum constant still answers the constant; that is #1565.
- **A compiler built through the shared IR no longer crashes on a `for` over an iterator (#1108).**
  The type table sema keeps for the IR keyed a binding's type and its spelling with two tag bits, and
  the `for` desugar's synthesized names can carry both bits already, so for those bindings the two
  records were one and the type read back was the spelling's bytes. A compiler built with
  `alatyr x86-ir -o` died with SIGILL on `for c in chars(s)`, `split` iterators and protocol
  shadowing; the default build carried the wrong record on silently, with no change to what it emits.
  Each record space now has its own key word.
- **`==` and `!=` compare a generic `-> T` call's enum or struct result structurally on x86_64
  (#1397).** `id(E, x) == E.T(4, 5)` compared only the returned tag and answered *not equal*. A call
  with an explicit type argument is now typed through it and compared by the structural `eq`. The
  shapes it cannot yet type, among them a type argument naming an enclosing type parameter, a
  `-> Option(T)` return and an inferred type argument, are refused at the comparison's line (#1557).
- **A simple `@inline` callee is substituted on AArch64, RISC-V64 and wasm (#1074).** A direct call
  to an `@inline` function whose body is one expression over scalar parameters, such as
  `add := @inline fn(a : u64, b : u64) -> u64 { return a + b }`, emitted `bl`/`call` to the
  callee on the three cross backends, where Codegen §3.5 requires the body in place of the call. Those
  calls are now replaced by the body. Statement bodies, aggregate parameters or results, generic
  callees and call sites inside `unchecked` still emit a call, and #1074 stays open for them.
- **A range slice of a `Slice(T)` parameter holds the parameter's elements on x86_64 (#1180).**
  `ys := xs[1..xs.len]` over a `Slice(u64)`, `Slice(str)` or struct-element `Slice(P)` parameter,
  bound, indexed or iterated with `for`, took its range over the caller's `{ptr, len}` block instead
  of the data, and ran on with wrong elements and no diagnostic. Both range deliverers now load the
  data pointer from the block, through the same `slot_is_slice_param` question an element read asks.
- **A field access on a brand over a scalar is a compile error (#1416).** With `Id := brand(u64)`, an
  annotated local, parameter or module global typed `Id` accepted `i.a`, `i.0` and the store `i.a = 4`:
  the read answered a fabricated 0 and the store was dropped (the program read back 3). A brand keeps
  the representation of the type it brands (Types §5.4) and a scalar has no fields (§6.1), so these are
  now refused with the #703 diagnostic, also through a brand over a brand and a brand over `bitsN`. A
  brand over a struct keeps its fields. A program that stops compiling here was relying on a bug.
- **A struct- or enum-element `Slice(P)` parameter passed on to another call keeps its length on
  x86_64 (#1405).** `twice := fn(s : Slice(P)) -> Slice(P) { r := pass(s); r }` handed `pass` the
  address of `s`'s own frame slot instead of the pointer to the caller's `{ptr, len}` pair it holds,
  so `pass` read that pointer as the data word and a stale frame word as the length: the issue's
  program answered 88 from build-then-run and 232 from `alatyr run` where 43 was due. A parameter
  forwarded to a callee that reads it (`fwd(s) { sum(s) }`) got the same wrong pair. A slice view
  *local* still passes the address of its own pair. Measured on native x86_64.
- **A `u64` `/` or `%` in a `comptime for` range bound divides unsigned (#1493).** The fold divided the
  bound's `i64` patterns signed whatever the type: with `D : u64 = 2^64 - 1`, `0 .. D / 2^62` and
  `0 .. D % 10` unrolled zero times instead of 3 and 5, `5 % D` took the signed `% -1` shortcut and
  unrolled zero times instead of 5, and `2^63 / D` killed the compiler with SIGFPE. Signedness lives
  in the operation (Types §3.2, Concurrency §6.5); fixed on all four backends.
- **An out-of-range index into a slice view local now traps on x86_64 (#1274).** For a view local
  (`xs := t[0..2]` or `xs : Slice(P) = t[0..2]`) whose element is a struct, enum, `str`, pointer or
  `f64`, x86_64 emitted no bounds check: `xs[5].b` read past the view and the program ran on with
  whatever it found, `xs[5].b = 7` wrote past it, and a pointer element crashed (SIGSEGV). Each now
  traps like a `u64`-element view does. Dropped in an `unchecked` scope, as before (CG-7).
- **An annotated struct-element slice view local no longer crashes on x86_64 (#1182).** A local
  written `xs : Slice(P) = t[0..2]` over a struct array was read as a `Slice(P)` parameter, because the
  x86_64 lowering took any annotated name for one: `xs[0].b`, `xs[1]`, `xs[1..2]` and `for p in xs`
  dereferenced the view's data pointer once more and crashed (SIGSEGV). Parameter-ness is now recorded
  where parameters are bound, so the annotated local reads exactly like `xs := t[0..2]`.
- **`for p in f(…)` over a `Slice(T)` of structs, enums or `str` that a call returned binds the right
  elements on x86_64 (#1211).** A local bound from the call (`r := f(…)`) took the nominal two-word
  `Slice` struct, and a call iterated directly knew only a `str` element, so the loop variable was one
  word and the program read zeros. Every `for` over `alloc::vec::as_slice` of a struct was affected.
- **`for x in xs` over a fixed-array parameter yields its elements on x86_64 (#1287).** A parameter
  `xs : [T; N]` was iterated as a `Slice(T)` parameter: a word element segfaulted, a struct element
  trapped, and a `str` element read one word, so `[str; 2]` gave wrong lengths. The loop now reads the
  element pointer by value, bounds itself by the static `N`, reads a `str` element as its two-word view
  and a `u8`/`i8` element as a byte (`i8` sign-extended).
- **An index past the end of a fixed-array parameter traps on x86_64 (#1287, #1404).** A parameter
  `xs : [T; N]` owns no length word, so its only bound is the static `N` of its type. That check was
  emitted for a word, byte and plain-scalar-struct element only: a `str` element (the two-word view
  #1287 introduced), an enum element (#1404), a struct with a non-scalar field and a float element were
  unchecked, so `xs[i]` with `i >= N` read the caller's memory past the array and answered a word of it
  — 0, or a neighbour's field, where the same index into `[u64; N]` or `[u8; N]` trapped. Every element
  kind of a `[T; N]` parameter is now compared against `N` and traps out of range (SIGILL, 132). A
  program that read past the end and used the value now stops; it was invalid (I11, Types §4.5/§6.4).
  Inside `unchecked` the check stays off (CG-7).
- **A float-to-integer conversion traps on NaN and on an out-of-range value, on every backend (#997,
  #1374).** `T(f)` used to be a bare truncating conversion with no check. `u64(1.0e30)` answered 2^63,
  `u8(300.0)` answered 44, `i64(NaN)` answered the integer-indefinite value, and `u64(-1.0)` answered
  2^64 - 1. Each of these now traps on x86_64, aarch64, riscv64 and wasm (Concurrency §7.7, Types
  §4.2). `u64`/`usize` values at or above 2^63, such as `u64(0.75 * 2^64)`, now convert correctly on
  x86_64 where they used to answer a wrong value. Inside `unchecked` an out-of-range result stays
  hardware-defined; on wasm it now answers a value (the saturating conversion) instead of trapping.
- **A `for` over a `Slice(T)` local bound *without* an annotation steps by `T`'s width (#1403).**
  `r := pass(t[0..4])` where `pass : Slice(u8) -> Slice(u8)` carries no annotation at the binding site,
  and the loop read the element's width from that annotation. Finding nothing, it kept the default word
  and stepped 8 bytes per element over a `u8` run, so the folded sum came out wrong (the issue's
  `r := pass(…); for x in r` row answered 1 where 42 was due). The width now also comes from the slot,
  which names the instantiated `Slice(u8)` after the fix above — one answer shared with `r[i]`, not two.
  Measured native x86_64 on omen: `u8`, `i8` (sign-extended) and a `Vec(u16|i16|u32|u8)` passed
  through `as_slice` went from wrong to 42, and the `u64` control did not move. **Not fixed here:**
  a slice over a fixed array that x86_64 lays out one word per element (`[u16; N]`, `[u32; N]`, an
  inferred `[u8; N]`) points at 8-byte-spaced elements (#1514). With this loop now stepping at the
  element's width, the bound-loop form of that slice answers wrong too, as its annotated and indexed
  forms already did. Also still open on #1403: the fixed-array view rows, where `v := t[1..4]; for x in v`
  over a `[u8; 4]` segfaults.
- **A UFCS call reads its receiver's type from the binding that occurrence sees (#1230).** `v.push(x)`
  on a sub-word `Vec` still stored with an 8-byte stride on x86_64 when the receiver was copied from
  another local (`mut v := w`) or its name was also bound in another block: the #988 lookup answered
  only when every binding of the name agreed. Scope is lexical (Declarations §5–§6), so the binding the
  occurrence sees now decides, including in a fn's tail expression and for a receiver initialised by a
  method call (`a := r1.ok()`). A receiver whose type is still not read (copied out of a struct field,
  a `for` or match binding) is refused at its line instead of guessing; `push(u32, v, x)` stays
  expressible.
- **A checked `char(n)` reaches its code-point guard, and `unchecked char(n)` drops it (#364).**
  `char(1114112)` and `char(0xD800)` answered `1114112` and `55296` in checked code, silently: the lower
  short-circuited every brand construction ahead of `@convert` dispatch, so `base::char::to_char`'s
  guard was dead code. A `T(v)` whose target is a brand now denotes the in-scope `@convert` to it —
  Types §4.6 (spec 1.8.0): "An in-scope `@convert` therefore precedes the brand crossing to a branded
  target" — in both verification modes. Inside `unchecked` the site runs the conversion's **unchecked
  instance**, a second emission in which `verify.checked` reads false (Comptime §7.5, CT-11: a function
  that reads it is "instantiated per the verification mode of each call site"), so `unchecked char(n)`
  still yields the raw value; the instance's own operation sites keep their lexical mode ("one level
  deep"). A conversion no longer re-selects itself: `Lvl(n)` inside `@convert fn(n : u64) -> Lvl` is the
  brand crossing (§4.6, Termination). A brand with no in-scope `@convert` keeps its zero-cost crossing,
  and so does one whose conversions do not accept the operand's type (`Flag(42)` beside a lone
  `@convert fn(b : bool) -> Flag`; the selection asks the parameter, #1518). A required type's contract
  gate still precedes a competing `@convert` when the operand is assignable to its `U` (§4.6 step 1). The
  shared IR builder selects the same way, and its `char(n)` calls `to_char` instead of narrowing to
  `u32`. The guard still reports through `panic`, not `trap()`, until `trap()` is a callable prelude
  identifier (#1427). The per-mode instance covers a `@convert` on x86_64 only: an ordinary call to a
  function that reads `verify.checked`, and every call on aarch64, riscv64 and wasm, still run the
  checked body (#1517).
- **A `u64` `comptime for` bound of 2^63 or more is refused by the unroll budget, not unrolled 0 times
  (#1499).** `comptime for i in 0 .. B` with `B : u64 = 2^63 + 1` compiled cleanly and ran no
  iterations on all four backends, against Comptime §2.2's "no silent partial results": the budget test
  compared the bounds' `i64` patterns signed, so the unsigned bound read as negative and the range as
  empty. The range is now ordered in its own type (Types §3.2) by one shared helper, so x86_64 refuses
  it with a located "budget exhausted" diagnostic and the twins trap (#1232). A const bound past the
  budget, which used to abort the compiler with an internal message and no line, gets the same located
  reject. A `u64` range that crosses 2^63 within the budget, which killed the compiler, now unrolls its
  exact count everywhere.
- **A local no longer shadows a module constant after its block closes, on x86_64 (#1497).** After
  `if t == 1 { C := S(k = 50, m = 0) }`, a later `C.k` (or `a : u64 = K` after a block-local `K := 50`)
  read the dead local's slot: 50 where the constant's 7 is due, from a clean compile with no diagnostic.
  When the block never ran, it read 0. Declarations §5 and §6.1 limit the inner name to its block. The
  shadow check now also asks whether the declaring block is still open, and a `for` variable's scope is
  the loop body only. A sibling block's re-declaration still shadows inside its own block. aarch64,
  riscv64 and wasm trap on such a block-local declaration (#1502; wasm also has #1496), and a bare-name
  read such as `return K` after the block still leaks on x86_64 (#432).
- **A block-local declaration that names a module binding traps on aarch64, riscv64 and wasm instead of
  overwriting the binding (#1502).** After `if t == 1 { K := 50 ... }` in one function, a read of the
  module constant `K` anywhere later, in that function or another, answered the dead local's 50 where 7
  is due, from a clean compile with no diagnostic: those emitters stored the declaration into `K`'s own
  `.data` cell (wasm: its `global`). Declarations §5 and §6.1 limit the inner name to its block. Such a
  declaration now traps there (a fail-loud stub) until a block-local declaration gets a slot of its own;
  a program that relied on it must rename the local. This includes a typed constant whose reads were
  folded and so happened to answer correctly. x86_64 is unchanged.
- **Comparing a function's struct or enum result with `==` or `!=` gives the right answer on x86_64
  (#1394).** `mk(2) == E.A(7)` compared the returned variant tag with 0 and ignored the payload, so it
  answered false for two equal values (and `!=` answered true). A call that returns a struct or an enum
  of more than one word now compares the whole value, like a local does. When the callee is generic,
  the compiler reports the comparison with its source line and asks to bind the result to a local
  first, instead of answering wrongly. On wasm, where such a comparison compared two memory addresses
  and so read equal values as different, the program now stops with a trap at that comparison.
- **Comparing a struct field, or an `if` or `match` expression, with a struct or enum value using `==`
  or `!=` gives the right answer on x86_64 (#1396).** `h.e == E.T(4, 5)` and
  `(if c { E.T(4, 5) } else { E.U }) == E.T(4, 5)` compared only the first word, so they answered
  false for two equal values. A field or an `if`/`match` whose value is a struct or an enum of more than
  one word now compares the whole value (Stdlib appendix §2.6), also when it is passed as an argument.
  Binding `v := if c { mk(1) } else { E.U }`, where `mk` returns such an enum, copied the wrong value
  and now copies the whole one. When an `if`/`match` operand's type cannot be worked out yet (its first
  branch is a local), or both operands are `if`/`match` classified as such a struct or enum, the
  compiler reports the comparison with its source line and asks to bind the operand to a local first,
  instead of answering wrongly. Two operands neither of which is classified (two `if`s whose branches
  are locals, two call-result fields) still compare the first word only, and some valid shapes are now
  refused; both are tracked in #1558.
- **x86_64 emits from the shared IR by default (#980).** Every function the IR builder builds, the
  verifier accepts and the selector selects is now emitted from the IR on every x86 surface, the
  compiler's own build included; the rest keep the legacy emitter. The twins already did. Programs the
  legacy emitter refused or answered wrongly now run and answer what aarch64, riscv64 and wasm answer:
  a struct variable or enum stored into a deep field (42), a `@packed` struct inside a plain one (20),
  two same-named locals of different types in different scopes (109, #406). A `match` whose value is
  no variant now traps instead of yielding -1 (#1579). Functions the builder does not yet build keep
  the legacy emitter and its answers: an array copied from a by-value array parameter or a struct's
  array field (#937), and range slices over `[u16; N]`-style arrays handed to a callee (#1514).
  `alatyr x86-legacy <file>` emits with the legacy emitter alone; `alatyr x86-ir` still works and
  spells out the default. A function the IR verifier refuses is a located internal error (exit 70) on
  the default surface, as it was under `x86-ir`.
- **A `comptime for` bound that subtracts past zero from a `typeinfo` member count is refused (#1260).**
  `comptime for i in 0 .. typeinfo(P).fields.len - 4` with three fields unrolled **zero** times and the
  program ran on, answering 40 where a diagnostic was due. `typeinfo(P).fields` is `[Field]` and a
  slice's `len` is `usize` (Stdlib appendix), so `3 - 4` is a checked unsigned subtraction that
  overflows, and Comptime §2.6 makes a checked operation that fails during comptime evaluation a located
  compile-time diagnostic that never materializes a wrapped value. Sema recorded no type for the member
  count, so the range-bound folder could not judge the operation and folded `-1` as a signed word. Sema
  now records `usize` for `typeinfo(T).n` and for the `len` of `typeinfo(T).fields` and
  `typeinfo(T).variants`, and the folder judges the bound through it. The program is refused with
  `this range bound overflows its type … at line 11`; spell the wrap `unchecked (…)` to get it.
  Measured: on `main` the fixture compiles and answers 40; with the fix it is refused, while the
  in-range controls (`0 .. typeinfo(P).fields.len - 1` unrolling twice, `0 .. typeinfo(P).fields.len`
  three times, and an array instance's `typeinfo(T).n - 1` twice) answer 42 on both trees — a guard
  that fired there would be a wrong reject. The `unchecked (typeinfo(P).fields.len - 4)` spelling folds
  to the wrapped 2^64 − 1 and is refused by the unroll budget (Comptime §2.2); on `main` it too unrolled
  zero times and answered 40. Sema types exactly these two shapes: `n` read directly on `typeinfo(T)`,
  and `len` of its `fields` / `variants` table.
- **The container matrix tells a crash from a trap (#1277).** Only the checked-failure `ud2` (rc 132)
  is a `TRAP`; a segfault, any other signal, a timeout or a stray exit code is now `CRASH <rc>`, held
  like `WRONG`. At main `cf159743` this exposes 17 crash cells, all segfaults, now rows under #987
  (10), #1256 (5) and #1608 (2); a planted segfault is proved to turn the gate red.
- **The container matrix covers every container #1124 names (#1278).** It adds `omap` (key and value),
  `oset`, `map`, `strmap`, `string` and `strbuf`: 50 cells, 428 in all. At main `cf159743`
  the 8 new cells that fail are rows under #1244 (5), #1250 (1) and #1308 (2), and the self-test fails
  if a named container has no cells.
- **A changelog entry is a file of its own, `changelog.d/<issue>-<slug>.md` (#1566).** Contributors
  no longer add a line under `## Unreleased`. Each entry is a new file, so two PRs never conflict over
  this file, and `scripts/promote.sh` releases the fragments with the version. The full gate now
  refuses a line added under `## Unreleased`: a PR opened before this change moves its bullet into
  a fragment at its next rebase. No compiler behaviour changes.
- **The GitHub gate runs as four parallel parts with one verdict (#1568).** A `gate/**` push now
  runs `scripts/full.sh` once per part (`full.sh --parts`), each with its own fixpoint, and a
  `verdict` job aggregates them with `scripts/full_parts.sh`. The run log and the `gate-<sha>`
  artifact's `gate.log` still carry exactly one gate verdict line and one `xbackend diff:` line;
  a part prints `--- full part <part>: … ---`, which is not a verdict. Download `gate-<sha>` for the
  verdict and `gate-<sha>-<part>` for a part's per-stage logs. The omen merge queue and a plain
  `full.sh` run are unchanged. No compiler behaviour changes.
- **aarch64, riscv64 and wasm run a slice view local taken from a fixed array (#1576, first step).**
  `s : Slice(u64) = xs[1..4]` over a fixed-array local, with literal bounds, then `t := s`, `t.len` and
  `t[i]`, trapped on the three non-x86 backends. The shared IR now
  builds such a view as the two-word `{ptr, len}` pair (Types §7) and checks every index against the
  runtime length. Passing a view to a call, returning one, a runtime bound, and `str` still fall back.
- **`alatyr aarch64` compiles for the aarch64 machine model it emits (#1578).** The verb published no
  model, so `target.*` in sema and in `comptime if` answered x86_64 while the emitter wrote aarch64: a
  `when target.arch == Arch.aarch64` declaration was checked as absent but emitted, and a
  `comptime if` on `target.os` or `target.env` ran into a `brk #0` trap (exit 133). The verb now
  publishes `Machine.Linux(arch = Arch.aarch64)` with env gnu, and a `when`-alternative selected for
  aarch64 is checked like any other declaration, so a program whose aarch64 alternative names an
  undefined function now stops compiling. riscv64 follows; wasm waits on the spec.
- **`alatyr riscv64` compiles for the riscv64 machine model it emits (#1578).** The same defect and
  fix as for `alatyr aarch64`: the verb publishes `Machine.Linux(arch = Arch.riscv64)` (env gnu, the
  only env of that row), and its `comptime if` folds every `target.*` facet from that model instead of
  trapping on `target.os` and `target.env`. Over a package the verb replaces the manifest's arch, so a
  manifest whose env riscv64 does not support (`Env.musl`) is now a located Config error instead of a
  riscv64/musl build no supported target describes.

## 0.2.24 — 2026-11-07

- **A `+ - *` over a global narrow constant wraps, or traps, at the constant's width on x86_64
  (#1272).** x86_64 took the width of a `+ - *` only from its operands' source spelling, and a global
  const operand has none, so with `A : i32 = 2147483647` the result stayed 64-bit: `unchecked (A + A)`
  read as 2^32 - 2 instead of -2, `unchecked ((H * H * (0 - 8)) / (0 - 1))` reached `idivq` as
  `i64::MIN / -1` and died with SIGFPE, and a checked `A + (k + 1)` stored 2^31 in an `i32` instead of
  trapping. Where no operand names a width, sema's record of the operation now gives it.
- **Version class: PATCH.** The seed carries #1272's fix; wrong values and a crash became the correct values
  or the due trap, and nothing on the surface changed.

## 0.2.23 — 2026-11-07

- **A checked `MIN % -1` yields 0 instead of trapping (#1398).** `x % y` over `i64` or `isize` with a
  runtime divisor of `-1` and a dividend of the type's minimum trapped on all four backends (x86_64
  `ud2`, aarch64 `brk`, riscv64 `ebreak`, wasm `unreachable`): all four reused the `MIN / -1` guard for
  `%`. Concurrency §6.1 puts only `MIN / -1` in the checked-overflow set — the remainder's mathematical
  result `0` is representable — and says the compiler produces `0` without executing the divide, so no
  target faults. The guard is now asked of `/` alone, and on x86_64, where `idivq` faults on `MIN / -1`,
  a checked signed `%` skips the divide on a `-1` divisor with a zero remainder. `MIN / -1` still traps,
  the narrow widths and the unsigned path are unchanged, and inside `unchecked` `%` stays hardware-defined
  (§6.2).
- **Version class: PATCH.** The seed carries #1398's fix; a trap where a value is due became the value, and
  nothing on the surface changed.

## 0.2.22 — 2026-11-06

- **`alatyr fmt` keeps the comments after the last declaration (#1178).** Every `##` comment below the
  final top-level declaration was deleted: `alatyr fmt p.al` exited 0 and wrote the file without them,
  against Tooling §4.3.4, where comments are "preserved verbatim" and "`fmt` never deletes, merges, or
  rewrites the content of a comment". A comment above or between declarations survived, because each one
  is emitted as the *leading* block of the declaration beneath it; a comment at the end of the file has
  no declaration beneath it, so nothing ever reached it. The formatter now flushes that tail at the end
  of the file, through the same helper that emits leading blocks — a comment with any code after it has a
  non-blank gap to the end of the file and is not touched, so no comment is emitted twice. A file of
  comments and no declarations is kept whole too. `test/fmt_trailing_comment.al` ends with three trailing
  comments and is the first fmt fixture that does: `fmt_test` already compares the comment COUNT of
  source and output (idempotence alone is satisfied by deleting them), which is why 41 fmt rows stayed
  green over this defect.
- **A packed byte array range-sliced and indexed in one expression works on x86_64 (#422).**
  `xs[1..3][0]` with `xs : [u8; 4]` — and the same through `[i8; N]` and `[bits8; N]` — was refused
  at build time with `index BASE is not a named array/slice place`, while `v := xs[1..3]; v[0]`,
  the same access one binding later, answered correctly. Grammar §3.4 makes both postfix steps one
  expression and Types §6.4 fixes the read at the element's own stride, which for `u8` is one byte;
  the element is now read through the view's own `{ptr, len}` pair with a one-byte load, bounds-checked
  against the view's runtime length and unchecked under `unchecked` (CG-7), so both spellings name the
  same byte. Aarch64, riscv64 and WAT already accepted this shape — they store `[u8; N]` one word per
  element — and are unchanged. A float or struct/enum element of a directly indexed range slice is still
  refused on x86_64 and still traps on the other three (#422, #494 stay open for them).
- **`base::char::to_char` is public (#364, library half).** `char(n)`'s checked conversion-constructor
  (Stdlib §3.2, Types §4.6) carried no `pub`, so no caller could name it: `base::char::to_char(65)`
  was refused by `check` on all four backends. §4.6 makes a `@convert` "an ordinary `pub` binding,
  found by the name-resolution rules in effect at the call site", and TYP-14 (spec `8da0372`, released
  as 1.8.0) records publishing it as a consequence of that decision. `char(n)` itself still takes the
  unguarded brand crossing, so #364 stays open, and the guard still reports through `panic` because a
  call to `trap()` does not link yet (#1427).
- **The json, wc and pipeline pilots and the PILOTS gate stage (#1125).** `pilots/pipeline` runs
  four worker threads that take chunk numbers from a bounded `std::channel` and fold FNV-1a hashes
  of a generated input into a `std::sync::Mutex` total. It exits 0 only when the threaded total
  equals the one-thread fold and a value computed by an independent implementation, and four
  `@test`s check the hash against published vectors. `pilots/wc` is a
  `wc -l/-w/-c` command-line tool (argv, files and standard input, messages on standard error, exit
  0/1/2), checked by three `@test`s and six command-line cases under `pilots/wc/cases/`. `pilots/json` is a JSON parser
  and printer written as a library package (a recursive `Value` enum, `Result` with a located
  `Error`, arena-owned strings and containers), and `pilots/json-consumer` depends on it by path and
  checks thirteen documents. `scripts/pilots.sh` builds both from a copy under `target/pilots/` with
  the tree compiler, requires every library `@test` to report ok and the consumer to exit 0, and its
  `--self-test` plants a wrong check that must fail the stage; `scripts/full.sh` runs both. Each
  workaround in the pilot carries `## blocked-by:` naming the open issue that forces it.
- **A field access on a scalar is a compile error (#703).** `x.a` on an annotated `u64`, `bool` or other
  scalar local, parameter or module global compiled and read a fabricated `0`, or dropped the store.
  A scalar has no fields (Modules §2, Types §6.1), so `check` now refuses it with a located diagnostic.
  A global owner resolves in the module of the access, and a qualified owner (`z::cfg.x`) is left to
  the module it names. Programs that relied on the old behaviour were invalid. A local or parameter typed
  `u16`, `i16`, `i8`, `char` or a float is covered by the later #703 entry below.
- **A `Vec` of a sub-word element no longer reads its neighbours into the value (#395).** Inside a
  generic function, `deref(p)` with `p : ptr(mut T)` used 8 bytes whatever `T` was, so `at`, `try_at`,
  `get` and `set` on a `Vec(u8)`, `Vec(u16)`, `Vec(u32)` or `Vec(i8)` read the next elements into the
  value (or wrote over them). It now uses `T`'s width and signedness in that instance.
- **`.expect(…)` on a call that returns an `Option` no longer panics on `Some` (#986).** An inline
  unwrap — `f().expect(m)`, `f().expect(m).field`, or a statement `f()?` / `f().expect(m)` — assumed the
  success variant is the first one, which is true of `Result` and false of the library `Option`
  (`None` comes first). So `f().expect(m)` panicked when `f` returned `Some`, and a statement `f()?`
  returned early on `Some` and continued on `None`. All of these now take the success variant from the
  receiver's type. `x := f().expect(m)` with a struct payload now binds every field, not just the
  first; using such a multi-word value directly in another expression is refused at build time, as it
  already was for `?`, instead of silently delivering one word.
- **An aggregate-returning call under `unchecked` binds its whole value on x86_64 (#1139).**
  `s := unchecked mk(41)` and `s := unchecked { mk(41) }` sized `s` as one scalar word and stored only
  the first return register, so a 2- or 3-word struct read wrong fields with exit 0, a struct returned
  through the hidden result pointer segfaulted, and an `Option(S)` result was refused at build. The
  grant changes only the verification mode (Concurrency §6.2, CG-7): the binding now takes the same
  aggregate path as `s := mk(41)`, and the call's arguments are still lowered with the checks off.
  aarch64, riscv64 and wasm still trap on the granted form (#1157).
- **A field read straight off a struct-returning call reads that field when the struct has sub-word
  fields (#1228).** `mk(1).eek` on `struct { is_slice : bool, eek : u8, stride : usize }` returned
  `stride`: the call returns the struct's byte image in registers (`eek` is byte 1 of the first word),
  and the read picked one register per field. It now takes the field's byte offset, the one
  `d := mk(1); d.eek` already used, and extracts the narrow value with its sign.
- **`v.push(x)` on a `Vec` of a sub-word element stores what it is given (#988).** A UFCS call that
  infers its type argument from the receiver was its own instance below two words, tagged by the
  receiver's name, and `size(T)` in it was 8 bytes: `push` on a `Vec(u8)`, `Vec(u16)` or `Vec(u32)`
  wrote with a word stride. It is now the same instance as `vec::push(u32, v, x)`.
- **`v[i]`, `v[i] = x` and `v[lo..hi]` on a `Vec` call `at`, `index_set` and `index_range` (#987).**
  They were the built-in array index over the `Vec` handle's own words: the read gave a handle word,
  the write was lost and the range viewed the handle. `v.at(i)`, `v.index_set(i, x)` and
  `v.index_range(lo, hi)` now infer `T` through the `ptr(Vec(T))` parameter instead of being refused.
  `v[i].f = x` is refused with a diagnostic: `v[i]` is a value.
- **`for s in xs` over `str` elements binds the right strings on x86_64 (#1177).** Iterating a
  `Slice(str)` parameter, a local `[str; N]`, a range of one written in the loop header, or a call
  returning `Slice(str)` bound each element as one word, or copied it from the parameter's own
  `{ptr, len}` block. The program then ran on with wrong strings and no diagnostic. Iterating a
  range of a `Slice(str)` parameter (`for s in xs[1..n]`) is still wrong, tracked by #1180.
- **A `HashMap` of a sub-word value or key returns what was inserted (#1255), and so do `dq_at`,
  `front` and `back` on a sub-word `Deque` (part of #1254).** A `deref` through a pointer a call
  returns (`deref(val_at(…))`, `deref(dq_elem(…))`) moved 8 bytes whatever the element was, so a `u8`,
  `u16`, `u32`, `i8` or `bool` element read the bytes after it, and a rehash overwrote them. It now
  moves the callee's declared pointee, resolved through the generic instance.
- **A written unsigned `0 - x` is a subtraction again, and borrows (#1154).** `x : u64 = 1`,
  `y := 0 - x` used to answer 2^64 - 1 on all four backends: the parser builds unary `-x` as `0 - x`,
  and every unsigned zero-left subtraction skipped its guard as if it were that negation. The parser
  now records the zero it synthesizes, and only a recorded negation skips the guard (Concurrency §6.3,
  §6.5). A written `0 - 1` at an unsigned type now traps. Spell the wrap `unchecked (0 - 1)`, or the
  value itself. Fixtures and `lib/base/num.al` code that sema does not type (a `when`-guarded twin-only
  helper, a `comptime if` branch for another target, #1273) spell the negation `-N`.
- **`push_front`, `pop_front` and `pop_back` on a `Deque` of a sub-word element move that element
  only (#1254).** They reach the slot through a local, `slot := dq_elem(T, ptr(d), i)`, which recorded no
  pointee type, so inside a `Deque(u8)`, `Deque(i16)` or `Deque(bool)` instance `deref(slot) = x` wrote
  8 bytes over the elements after the slot and `deref(slot)` read them into the value. A local bound
  from a call that returns a pointer to a sub-word scalar now carries that pointee.
- **A checked `+ - *` that overflows in a `comptime for` range bound is refused, not wrapped
  (#1234).** `0 .. K + 2` with `K : u64 = 2^64 - 1` wrapped to 1 and unrolled once on all four
  backends, and the `i64` shape wrapped to MIN and unrolled zero times. The fold now runs the
  checked guard in the operation's own type and width (Comptime §2.6): a located compile error on
  x86_64, a trap on the twins until #1232. Inside `unchecked` the wrap is defined and still folds.
  The overflow judgement is now one function in `lower_layout`, shared by the const checker and both
  range-bound folders.
- **An `unchecked` `+ - *` in a `comptime for` range bound wraps at its type's width (#1271).** The fold
  kept every bound as an `i64` pattern, so an `i32` or `u32` wrap never happened: with `K : i32` at
  MAX, `0 .. unchecked (K + 1) - 2147483600` built and ran 48 times instead of being refused, `u32`
  `unchecked (K + 3)` hit the unroll budget instead of unrolling twice, and an `i32` product that
  wraps to 0 reached the compiler's own `idiv` as `i64::MIN / -1` (SIGFPE). The result now wraps to
  the operation's width (Comptime §2.6), on all four backends.
- **A `Slice` carried by an enum variant is a slice when matched (#1318).** A `match` arm binding a
  `Slice(T)` payload of structs, enums or strings got the two-word `Slice` record instead, so `for`
  read one word per element: wrong fields, a crash on nested enums, and `ps[1].a` refused. The
  binding is now a slice view over the payload, like any other slice.
- **A `for` loop over structs or enums visits every element (#1321).** When the loop body bound a
  local, x86_64 stored that local over the hidden loop index, and the loop stopped after the first
  element. The index now sits in the one slot reserved for it, whatever the element's width.
- **An element of `[Slice(u8); N]`, `[str; N]` or a `Slice(Slice(u8))` parameter is its own two-word
  view on x86_64 (#1181).** An array literal whose elements were not str literals (`[a[0..3], b[0..2]]`,
  `[x, y]` over str or slice locals) kept one word per element, and a `Slice(Slice(u8))` parameter read
  its elements at a one-word stride. Their lengths came out wrong with no diagnostic, or the read was
  refused. The declared element type now decides the two-word element. A byte-slice view local stored
  into a `Slice(u8)` field no longer loses its length. A wider `Slice(T)` element is refused where it is declared, until an index
  into it loads a `T` (#1341).
- **A function the program declares named `sub` is that function (#1406).** The lower keyed its
  internal str-view `sub(s, start, len)` on the callee *text* alone, so declaring `sub` took over every
  call to it. `x := sub(t[0..3])` over a `Slice(P)` or `str` result **segfaulted the compiler** (exit
  139, no diagnostic) — the view emitter read argument positions 1 and 2 of a call that has one — and
  `u64(sub(10))` was refused as a "str/view expression". Both compile and run. `sub` is not a keyword
  (Grammar §2.3) and no prelude declares it, so the program's declaration wins (Declarations §6.1); an
  *undeclared* `sub(…)` keeps the internal view path unchanged.
- **A function the program declares named `shl` or `shr` is that function (#1434).** Three sites matched
  the callee *text* `shl`/`shr`/`rotl`/`rotr` before resolving the callee, and each assumed the arguments
  of the intrinsic. Two faults, both measured on native x86_64 with the tree's own Stage1 on the parent
  `48ecfed4`, every program a declared function called once and the identical program under another name
  answering 42:
  - **a crash**: one argument — `shl := fn(x : u64) -> u64 { x }`, `shl(10) + 32` — **segfaulted the
    compiler** (exit **139**, no diagnostic), `shr` the same, because the emitter read argument 1 and
    `arg_expr_at` answers null there. Both compile and run to 42 now.
  - **a silent wrong value**: two arguments — `shl := fn(a, b) -> u64 { a }`, `shl(10, 2) + 32` — built
    **cleanly** and answered **72** (40 + 32), `shr` answered **34**; the emitted assembly held
    `shlq %cl, %rsi` and no `call …__shl`. Both answer 42 now.
  The x86_64 emitter, the aarch64, riscv64 and wasm emitters and the IR builder now ask one predicate
  (`lower::is_shift_intrinsic_call`, and `not ib_fn_named` in the IR builder, the guard its neighbouring
  arms already ask). `rotl`/`rotr` were measured already correct on x86_64 — the IR shift refuses
  rotations, so they reached the user call — and are guarded for one rule over the family, not as a fix.
  None of the four is a keyword (Grammar §2.3), so the program's declaration wins (Declarations §6.1); an
  *undeclared* shift keeps the intrinsic path, measured: `shl(10, 2) + 2` and `shr(10, 1) + 37` both
  still answer 42, so the intrinsic still shifts and did not become identity. No program in `src/` or
  `lib/` declares any of the four names (`grep -c` over both trees: 0), so the fixpoint's assembly is
  unchanged.
- **The full gate runs a generated container matrix (#1124).** `scripts/container_matrix.py` writes one
  program per element shape × container × operation (19 shapes; `vec`, `deque`, `hashmap`; 378 cells)
  into `target/`, builds and runs each, and prints `OK`, `WRONG <check>`, `TRAP <rc>` or `REFUSED`.
  On x86_64 every WRONG and REFUSED cell needs a row under an open issue in
  `scripts/container-matrix.deviations.tsv` (83 rows at main `8ca9478d`), and a row whose cell now
  passes fails the gate until its fix deletes it. A planted wrong read is proved to turn it red.
- **`Some(deref(p))` of a multi-word struct keeps every field (#1212).** `vec::get`, `vec::try_at`,
  `vec::pop` and the deque reads built on the same shape returned the struct's first word and stale
  values for the rest; so did `Option(S).Some(deref(p))` through a pointer parameter or into a local.
  The payload is now read word by word through the pointer. A direct `match vec::get(S, …)` is still
  refused, and the message now names that construct instead of `.map(f)`.
- **A container element that is an `Option`, a multi-payload enum or a two-word struct is read back
  whole (#1302).** `vec::get(Option(u64), …)` then a `match` arm passing its payload on segfaulted;
  `deque::pop_front` / `pop_back`, `hashmap::get` and `omap::omap_get` returned one word of such an
  element, so the rest read stale. The element pointer a generic instance takes for its own type
  parameter is now resolved through the instance, and the value is copied word by word.
- **A store through a pointer to an `Option(ptr(T))` writes one word (#1334).** `deref(p) = o` with
  `o` such a local or parameter wrote a second word over whatever followed the pointee, so
  `deque::push_front` of `Option(ptr(u64))` turned the previous front element into `None`. The
  folded option is one pointer-width word (Memory §4) and is now stored as one.
- **`Option(E).Some(deref(p))` through a pointer parameter keeps the whole enum (#1364).** With `p`
  a `ptr(E)` parameter and `E` a multi-word enum, the payload was sized from the pointer-local
  resolver, which knows no parameter: a concrete function lost the payload, and a generic one at
  `T = Option(u64)` returned 0 for 42. A generic `p : ptr(T)` whose instance makes `T` an enum
  application is now bound as a pointer to that enum, and the payload is read through it.
- **A `Slice(T)` view indexes by `T`'s width, not by the word (#1238).** A view from
  `alloc::vec::index_range(T, …)` or `alloc::vec::iter(T, …)` — and any other `Slice(T)` local or
  parameter — stepped 8 bytes and moved 8 bytes for every element wider than a byte: `t[0]` of a
  `Slice(u16)` answered `5 + (7 << 16)`, a `Slice(bool)` read a whole word, and `v[i] = x` through
  such a view overwrote the neighbours. Types §6.4 makes element access `base + i × stride` with the
  stride `T`'s size rounded up to its alignment, and Types §7 makes `[T]` a pair over a contiguous run
  of `T`, so the view now carries its element's byte width and signedness: a `u16` element is a
  2-byte zero-extended load at stride 2, an `i16` one sign-extends, a `bool` is one byte. A word or
  byte element emits the same instructions as before.
- **The same view bound *without* an annotation carries its element width too (#1238).** The fix
  above read the width from the binding's annotation (`s : Slice(u16) = …`). Written bare —
  `s := v[1..3]`, or `s := alloc::vec::index_range(u16, …)` with no annotation — the slot recorded
  only the head name `Slice`, and the receiver `v := alloc::vec::new(u16, …)` only `Vec`, so there
  was still no element type to read and `[i]` went back to stepping a word. The three span
  substitutions that build those slots used to fire only for an AGGREGATE type argument; each now
  also fires for a concrete scalar whose width this backend knows, so the instantiated `Vec(u16)` and
  `Slice(u16)` reach the slot and the width is recovered where the annotation was absent. A type
  parameter (`Slice(T)` at an unresolved `T`) and a `Slice(str)` keep the old span unchanged. The
  container matrix's five `vec.range.*` cells — `u8`, `u16`, `u32`, `i8`, `bool` — went from WRONG to
  OK, and with the five `vec.for_in.*` cells no x86_64 cell is WRONG.
- **`alloc::with(ar)` reaches through a `match` (#992).** An `alloc::with` written in a match arm,
  or a `match` inside an `alloc::with` body, left the calls in it without their elided allocator
  argument, and `vec::new(u64)` trapped "allocator out of memory". They are now passed `ptr(ar)`.
- **More scalar owners of `.` are compile errors (#703).** A field access on a local or parameter typed
  `u16`, `i16`, `i8`, `char`, `f32` or `f64`, on an unannotated local bound to an integer or to a call
  returning one, on an unannotated module global such as `G := 5`, and on a qualified scalar global
  (`z::n.x`, read or store) compiled and read a fabricated `0` or dropped the store. A tuple position
  `x.0` on a scalar passed `check` while `build` stopped with an internal message. All are now refused
  at `check` with the located "a scalar has no field to name" diagnostic (Modules §2, Types §6.1), which
  also replaces the misleading `unbound name` that `if b.a {` used to report. An unannotated local bound
  to a float literal (`x := 2.5`) is still accepted (#703).

## 0.2.21 — 2026-11-01

- **A struct read through `deref(unchecked bitcast(ptr(S), x))` is the whole `S` (#1209).** Binding it
  (`j := deref(…)`) or reading a field off it gave the wrong contents on x86_64: 0 where 42 was due, or
  a crash with pointer fields. The pointee is now copied or read as for any other pointer to `S`.

- **An enum read out of a `Vec` is the one that was stored (#989).** `at`, `get` and every other
  `deref(p)` of an enum value through a pointer returned the first variant with a zero payload. The
  value is now read word by word from the pointer; a pointee type that cannot be resolved is refused
  with a located diagnostic instead of guessed.
- **A `comptime for` range bound under `unchecked` keeps its value, and a bound with no comptime
  value is refused (#696).** `0 .. unchecked (N)`, `unchecked (1) .. 4`, a const whose initializer is
  `unchecked (5)` and `typeinfo(T).fields.len - 1` used to read as 0 on all four backends, so the
  loop ran a different number of times from a clean compile. `unchecked e` now yields its inner value
  (Grammar §3.7). A bound that is not comptime-known, such as a call, is a located compile error on
  x86_64 (Comptime §9.1) and a trap on the twins, never the bound 0.
- **`alatyr version` names its specification revision as a target, with the published deviations; the
  gate's verdict on a fixture is its stated expectation (#1126 S3).** The line now reads `alatyr 0.2.20,
  spec 1.6.0 (a target revision, not conformance; known deviations: <url>)`, the URL being
  `scripts/known-deviations.issues.tsv` on `main` (Overview §6 and TOOL-21 as refined by spec `9438d00`;
  the owner's decision on #1000; the pin does not move). In the gate, FIXTURE EXPECT judges every
  `## expect:` fixture on every backend of the fresh walk (`target/corpus-manifest/observed.manifest`),
  held to `scripts/known-deviations.tsv`, and fails a new fixture that states nothing. The committed
  `scripts/corpus.manifest` keeps only the sources with no directive yet and the directive sources that
  print; the xbackend ratchet reads the walk. A behaviour fix on a directive fixture carries no oracle
  commit: it deletes its own deviation rows.

## 0.2.20 — 2026-10-31

- **A seed promotion is a script (#1129).** `scripts/promote.sh prepare <version>` runs the
  Reproducibility procedure in a derived worktree: the bump first, Stage1 -> Stage2 -> Stage3, the
  convergence checks (normalized GAS, Stage2 == Stage3 binary), the normalized seed-to-Stage1 delta with
  a census of its line shapes, Stage2 over `seed/alatyr`, the CURRENT SEED block brought to it, and
  `fixpoint.sh` on the promoted tree. It writes the history entry and the commit message with every
  measured fact, releases `## Unreleased` under the new version, and marks the judgements (the
  one-sentence delta, the why, the version class) `four IR builder lanes (index, alias-scalar, builtin, field)`; `commit` refuses while one is left or
  when the files are not the atomic set, and `gate` pushes the exact commit to `gate/**`. `due` answers
  the cadence: a week, an open `reseed-owed` issue, or a live `seed` row in `scripts/seed_forms.tsv`.
  The weekly `scripts/metrics.sh` report asks it, in a new `seed promotion` row.
- **A literal-only `+ - *` takes its position's type as its context (#1268).** `i64(5 - 6)`,
  `M : i64 = 5 - 6`, `s.f = 5 - 6`, `[i64; 2] = [5 - 6, 0]`, `lt(i64, 5 - 6, 1)`, `U.s(5 - 6)` and
  `print("{}", 5 - 6)` all trapped on x86_64 (and most on the twins): sema gave the expression no type
  there, so it read as an unsigned subtraction and the borrow guard fired on `-1`. A conversion's `T`,
  a module constant's annotation, a stored field's type, an array literal's element type, a type
  parameter's argument and a union member's type are now the context, and a `print` hole takes the
  native signed default (Declarations §3.4, Types §9.1/§9.2). A `u64` context still traps on `5 - 6`.
  aarch64, riscv64 and wasm read sema's signedness for `+ - *` as x86_64 does. In the compiler's own
  source five guard decisions change (seed-to-Stage1 GAS, 5 hunks, +11/-2): at both inlined reads of
  `IB_I64_MIN : i64 = 0 - 9223372036854775807 - 1` the two subtractions are now signed and guarded
  (`jno`) where they were an unguarded zero-left subtraction and a borrow guard (`jnc`), and
  `i64(0 - 1)` in `lower::param_tuple_layout_collect` gains its signed guard.

## 0.2.19 — 2026-10-31

- **A literal-only `+ - *` in a function's trailing `match` arm takes the function's result type
  (#1248).** `f := fn(k : u64) -> i64 { match k { 0 => { 7 }; _ => { 5 - 7 } } }` trapped on all four
  backends: a body ending in a statement `match` has no tail expression, so the declared result
  never reached the arm, `5 - 7` kept its unsigned shape, and the borrow guard fired on `-2`. Sema
  now gives the result type to the values of a statement tail (trailing `match` arms, `if` branches,
  `unchecked` and `@alloc` blocks; Types §2.3). In the compiler's own source 26 guard decisions flip
  from unsigned to signed, among them the 23 `=> { 0 - 1 }` arms #1154 counted.

## 0.2.18 — 2026-10-31

- **Unary `-` over a signed integer traps on the minimum value, at every width (#1049).** `-x` with
  `x` at `i8`/`i16`/`i32`/`i64` MIN used to answer MIN on x86_64. A written signed `0 - x` and the
  operand of a compound negation such as `-(a * b)` were unguarded too. All of these trap now
  (Concurrency §6.1, §6.5). An unsigned `-x` still yields the negation modulo 2^N without a trap, and
  `unchecked -x` still wraps. One residual remains: a written unsigned `0 - x` is still unguarded
  (#1154).

- **The #529 ptrint census is in the gate, and it no longer lets an unmeasured zero read as clean
  (#529 step 3).** The gate ran `ptrint_census.sh planted` only — the proof that the counter *can*
  fire — so no ptrint number was ever pinned, and `OP-CMP = 0` described a run nobody repeated.
  `scripts/ptrint_census.sh gate` now runs the census over `src/`, `lib/` and every tracked fixture in
  every gate, and ratchets two numbers against `scripts/ptrint_census.baseline`: **`places=3`** (the
  distinct implicit `usize ↔ ptr(T)` seam places, all in `test/`, all outside an `unchecked` grant) and
  **`blind-lib=12`** (tracked `lib/` modules the census cannot check standalone — `alloc/vec`,
  `alloc/string`, `alloc/strbuf`, `std/fmt`, `std/io` and friends, the pointer-densest files in the
  tree — whose places are therefore *unknown*, not zero). Neither may grow. The stage prints
  **`op-cmp=UNMEASURED`**, not `0`, because `planted` reports the OP-CMP hook NOT PROVEN: it sits in
  `check_expr`'s big `match deref(e)`, which sema's own header records as not dispatched under the
  bootstrap seed (scar #2). Fixing scar #2 turns that word into a number, in the commit that proves it.
  The ratchet is proven to refuse before it is trusted to hold: `ptrint_census.sh self-test`, 7 checks,
  runs in the gate itself.

- **`alatyr help` lists the options, and `alatyr <command> --help` (or `-h`, or `alatyr help
  <command>`) prints that command's usage (TOOL-21).** The top-level help used to name only the
  commands; it now also lists `help`/`version` with `-h`/`-V`, `--manifest`, `--target`,
  `--target-dir`, `--release`/`--profile`, the bare-file `-o <exe>` form and the dev verbs. Each
  command's usage names its own flags (`build`'s `--plan`/`-v`/`-q`, `test`'s `-j <n>`/`-k`, `run`'s
  `--`), goes to stdout with exit 0, and reads no manifest — `build --help` used to fail with exit 40,
  and `new --help` created a package named `--help`. After `run … --`, a `--help` still belongs to the
  program.

- **`alatyr version` now names the specification revision it conforms to, not only its own version
  (#1000, Tooling §4 / TOOL-21).** The command answered `alatyr 0.2.16` and nothing else, where TOOL-21
  says `version` MUST identify the implementation **and** MUST report the revision of the specification it
  conforms to, because "an implementation's own version and the revision are separate axes, and reporting
  only the former leaves a user unable to tell what the toolchain implements". It now answers
  **`alatyr 0.2.16, spec 1.1.0`** — the first number still `app.version` (TOOL-15), the second a new
  constant in `src/spec_revision.al`, pinned to a tagged specification release (`v1.1.0`, spec commit
  `65a0c9b`); this tree no longer cites an untagged branch head. The pin itself moves in the next
  commit of this PR, alone, as AGENTS.md requires.
  **Classified PATCH, not MINOR**, and the argument is worth recording because the two readings are real:
  no CLI verb, flag or accepted construct appears — `version` already existed, every program that
  compiled still compiles, and the policy's MINOR is about surface a program can *use*. What changed is
  that an existing command's output now carries a field the specification already required it to carry, and
  TOOL-21 makes the content and formatting of introspection output explicitly quality-of-implementation —
  tooling MUST NOT parse it, so no caller gains or loses anything to depend on. Read the other way, every
  "diagnostic improved" that this file's own PATCH definition admits would be a MINOR. `package.al`'s
  version does **not** move here: it moves on a seed promotion and only on one. One honest caveat for the
  gate: baking a new string is **not emission-neutral** — expect a non-zero seed→Stage1 GAS delta from
  this tree, and read it as the two new string constants plus their addressing, nothing else.

- **The specification pin moves to 1.1.0, and a gate check now keeps its five statements in step.**
  The tree was answerable to `1.0.0` plus post-tag commits up to an untagged branch head — a citation
  that resolves to nothing permanent. It is answerable to `v1.1.0` (spec commit `65a0c9b`) now, in
  AGENTS.md "The pin", CONTRIBUTING.md and a `spec-pin:` key line in `seed/VERSION`'s CURRENT SEED
  block. `scripts/spec_pin_check.sh`, wired into `scripts/full.sh` before the build stages, refuses a
  tree where the constant in `src/spec_revision.al` and those prose statements — README's badge and pin
  sentence, AGENTS.md, `scripts/package_cli_test.sh`'s expected `--version` line — disagree, and checks
  the `v<revision>` tag exists wherever a checkout of the specification repository is reachable (it says
  so out loud where none is, rather than passing quietly). Its planted self-test — 13 trees: 4 controls,
  6 disagreements named, 3 refusals — is what makes the green mean something. Under `scripts/`, so no
  version moves.

- **A program that overloads an operator now assembles and runs on aarch64 and riscv64 (#475).** An
  operator glyph is a declaration's *name* (`@inline + := fn(…)`), and the name reached the assembler raw:
  GAS read `opni__&:` as a mnemonic, so every such program failed at `phase=assemble` on both register
  twins, and wasm emitted `(func $<)` beside a call for `$_lt`. All function symbols now go through one
  table, so a definition label and its call targets cannot drift; valid identifier bytes pass through
  unchanged, `==` becomes `_eq_eq`, and any other byte becomes `_h<decimal>`, so no glyph can reach the
  assembler raw. 15 corpus paths moved `assemble/1` → `run`; two of them now agree with x86_64 and left
  the cross-backend counter, which reads **905 → 901 paths / 2498 → 2488 rows**. x86_64 output is
  unchanged — it escaped this all along by inlining the operator and never emitting the label. Most of
  those 15 paths still stop at an aggregate copy, which is a different gap and stays open.

- **aarch64, riscv64 and wasm build programs with an `@align` struct instead of trapping (IR slice 2,
  layout).** A struct declared `@align(N)` was refused by the IR builder even though the layout's single
  source already answered its raised alignment, so any function mentioning it fell back to a legacy emitter
  that could not handle it and trapped. `accept_known_attrs` and `attr_prefix_layout` now answer 42 on all
  four backends, where aarch64 and riscv64 trapped 133 and wasm 134. x86_64 output is unchanged.

- **A struct literal whose field holds a literal under `unchecked` or an arithmetic expression now answers
  the same value on all four backends (#977).** `S2(k3 = unchecked (100 / ...))` left the literal inside
  that field without a type: sema propagated a declared type into a call's arguments and into an enum
  payload's, but not into a struct literal's fields. The function was refused by the IR builder and fell
  back to a legacy emitter, which on aarch64 and riscv64 answered a different number from x86_64 — a
  silent wrong value, found by progen seed 2074800535. The field's declared type is now the context of its
  argument, so the function builds through the shared IR and all four agree. Programs that previously
  compiled to a backend-specific answer now compile to one answer; no program that compiled correctly
  before stops compiling.

- **No silent wrong value remains between the four backends in the corpus.** The last four cross-backend
  wrong values are fixed or made loud on the twins: wasm's `comptime for` variant arms now chain, so a
  statement body is no longer overwritten by the trailing `_` arm (#712, now correct); a struct with an
  `@offset`/`@align`/`@endian` lever crossing a call by value, a `Slice` field compared with `==`, and a
  global struct whose `Option(ptr)` field precedes another field now trap on the twins instead of answering
  a wrong number (#710, #916, #869). x86_64 output is unchanged.

- **aarch64, riscv64 and wasm select library functions from the shared IR.** The twins' compile now
  records sema's value types for library bodies too, so a library function the IR builder can build is
  selected from the IR; `char_class` now answers what x86_64 answers there. x86_64 output is unchanged.

- **aarch64, riscv64 and wasm build brands and required types through the shared IR (IR slice 5a).** A
  brand or `@require` type in a signature has its underlying scalar's representation, `B(v)` re-brands,
  and a required type's construction runs its predicate and traps `require` when it answers false.
  `require_ok`, `require_ufcs_ok` and `accept_brand_explicit_conversions` now answer what x86_64 answers
  there. x86_64 output is unchanged.

- **x86_64 stores a struct literal's enum field initialized from another struct's enum field (#958).**
  `Q(c = q.c)` stored nothing for `c`, so the field read as all zero and matched no payload — a silent
  wrong value, the constructor-side sibling of #465. The field now gets the source's words. The
  compiler's own code does not have the shape (fixpoint holds, no promotion).

- **aarch64, riscv64 and wasm build structs with struct and enum fields through the shared IR (IR slice
  3n).** A field of a struct or enum type is a sub-object at the field's place: nested literals are built
  in place, `o.inner.x` reads and writes one place deeper, and `match o.c` matches an enum field. 30
  corpus programs that trapped on a twin now answer what x86_64 answers there. x86_64 output is unchanged.

- **aarch64, riscv64 and wasm build `?` through the shared IR, and wasm returns structs and enums from
  IR-built functions (IR slice 4c).** `x?` on an `Option` or a `Result` returns the failure in the
  function's own result type (no conversion needed) and otherwise yields the payload. wasm now returns
  an aggregate as the address of its block, the convention its legacy emitter already uses, so
  `fmt_try`, `try_option_some_after`, `enum_match_call_scrut` and six more corpus programs that trapped on
  wasm answer what x86_64 answers. x86_64 output is unchanged.

- **aarch64 and riscv64 pass and return enums across IR-built functions (IR slice 4b).** An enum
  parameter is the address of the caller's copy and an enum result comes back in up to eight result
  registers, tag first — the conventions the legacy emitters already use — so IR-built and legacy
  functions exchange enums in both directions. `return_enum_lit_multiword`, `enum_match_call_scrut`,
  `nullary_enum_return` and `signedness_shadow_records` now answer what x86_64 answers there. x86_64
  and wasm output are unchanged.

- **aarch64, riscv64 and wasm build `match` and enum locals through the shared IR (IR slice 4a).** A
  `match` over an integer or `bool` — literal arms, `_`, and range arms `lo..hi` / `lo..=hi`, which
  trapped on all three (#821) — and over an enum local is built from the IR,
  with enum locals laid out as every backend lays them out (a tag word, then one word per payload
  component). `match_bool_neg` and `repr_enum` now answer what x86_64 answers there. x86_64 output is
  unchanged.

## 0.2.17 — 2026-10-24

- **x86_64 chooses the checked-overflow guard of `+ - *` from the type, not from how an operand is
  spelled (#943).** Both x86 paths computed the guard as signed when the destination was signed **or**
  when an operand merely looked like a negation, and fell back to a single default for every shape they
  did not recognise. A program could therefore add or multiply with the wrong overflow check: the
  fixture `lower_bugA_neg_operand` answered a number (exit 25) where the checked wrap is due, and now
  traps (exit 132). `+ - *` ask sema's record of the value first, through one shared helper so the
  three guard sites cannot diverge; the two shape helpers are gone. This is the PATCH the versioning
  policy calls most urgent — a silent wrong value turned into a loud failure. What still reads the
  shape, untouched here: a checked conversion's source and a `match` range arm, both already named as
  open in the 0.2.15 entry, and every operator whose operands sema leaves untyped — #943 stays open.
  The compiler's own GAS changes (1890 guards and 482 multiplies move from unsigned to signed, nothing
  else), so the seed is promoted to 0.2.17.

## 0.2.16 — 2026-10-15

- **x86_64 assigns a struct or array literal that reads its own destination by value (#909).**
  `p = P(a = p.b, b = p.a)` built the literal in place, so the second initializer read the field the
  first had just overwritten (`(2, 2)`, not `(2, 1)`); `xs = [xs[1] + 3, xs[0], xs[2]]` likewise. For a
  `@packed` or byte-layout struct the destination was zeroed first, so even the first initializer read
  zero. Such a literal is now built in a temporary and copied; every other literal is still built in
  place. An array literal that reads a byte-layout array it is assigned to is refused with an error
  instead. aarch64, riscv64 and wasm already built these literals in their own frame object, except a
  nested struct literal as the first initializer, which is still wrong there (#951). The compiler's own
  code has this shape, so the seed is promoted.
- **aarch64, riscv64 and wasm honour `@packed`, `@offset` and `@endian(big)` on struct locals (IR slice
  3e).** Such a struct is laid out byte-exactly through the shared IR and a big-endian field is
  byte-reversed on store and load, so `endian_struct`, `endian_offset_struct` and `fmt_agg_body_comment`
  answer what x86_64 answers (their legacy emitters answered 2, 2 and 1). x86_64 output is unchanged.
- **wasm builds structs, arrays and pointers through the shared IR (IR slice 3w).** A function with a
  struct or array local, a pointer place or a struct argument is now selected from the IR on wasm too:
  its frame objects live in linear memory from the module's stack pointer. Eleven corpus programs that
  trapped or answered a wrong value on wasm (a signed struct field divided unsigned, #765; an unsigned
  array element compared signed, #707) now answer what x86_64 answers. A function with no result whose
  body ends in a void call keeps that call on every backend (the legacy wasm emitter dropped it, #946).
- **aarch64 and riscv64 return small structs from IR-built functions (IR slice 3d, step 2).** A function
  whose result is a one- or two-word struct is built through the shared IR and returns the words in the
  result registers — the convention the legacy emitters use — so IR-built and legacy functions return
  structs to each other in both directions. x86_64 output is unchanged.
- **aarch64 and riscv64 pass structs to and from IR-built functions (IR slice 3d, step 1).** A function
  with a struct parameter (word-sized fields) is now built through the shared IR: the parameter is read
  through the address the caller passed, and a struct argument is the address of a fresh copy — the
  convention the legacy emitters already use, so IR-built and legacy functions call each other in both
  directions. x86_64 output is unchanged.
## 0.2.15 — 2026-10-14

- **x86_64 divides, orders and shifts with the signedness sema recorded (IR slice 1 step e3, part 1).**
  The x86 emitter decided a `/`, `%`, `<`/`>`/`<=`/`>=` or `shr` by recognising the operand's SHAPE
  and fell back to one default for everything it did not recognise, so `mut d : i64 = (0 - 1000) / 9`
  divided unsigned (`divq`, exit 242 where 42 is due) and a `u64` ordering over an `if`, a `match`, a
  call result or `unchecked` arithmetic compared signed (#764, #766, #608 — the program generator's
  nightly WRONG rows). It now asks sema's record of the value in the current instance and iteration;
  a value sema did not type stops the compilation with a located internal error instead of taking a
  default. The checked-overflow guard of `+ - *`, a checked conversion's source and a `match` range
  arm still read the shape until #943 closes. The compiler's own GAS changes (1062 orderings, 8
  divisions), so the seed is promoted.
- **A value of a qualified brand or alias type is typed (`ir::InstId`).** Sema resolved a qualified
  brand or alias name to nothing, so such a value had no recorded type.
- **aarch64 and riscv64 build fixed arrays through the shared IR (IR slice 3c).** A local `[T; N]`
  of an integer or `bool`, and a `[T; N]` field of one-word elements in a struct local, are frame
  memory with each element at its spec stride; an index is bounds-checked in a checked scope (a trap,
  as on x86_64) and unchecked inside `unchecked`, and an element keeps its declared width and
  signedness — so `r.u[0] < r.u[1]` over a `[u64; 2]` field compares unsigned there (#707) and an
  `i8` element divides signed. A literal above `i64`'s range (`18446744073709551615`) now builds in a
  `u64` position. wasm keeps its legacy emission for these functions until it has a shadow stack.
  x86_64 output is unchanged.

## 0.2.14 — 2026-10-13

- **An ordering compare over `str` compares the strings, not their addresses (x86_64).** `<`, `>`,
  `<=` and `>=` over two `str` operands fell through to the scalar compare and answered on the two
  data pointers, so `"z" >= "a"` was FALSE and the answer moved with where the literals were placed.
  They now compare bytes lexicographically, unsigned, up to the shorter length, with a prefix
  preceding its extension — `str_cmp(a, b) <> 0` (Stdlib §2.6). The compiler's own identifier scans
  use this form, so the compiler's own GAS changes and the seed is promoted. The twins still refuse
  every `str` literal; their compare is #931.
- **aarch64 and riscv64 read and write through pointers in the shared IR (IR slice 3b).** A field of a
  struct reached through a `ptr(S)` (`p.f`, `deref(p).f`), a one-word scalar through `deref(p)`, a local
  whose address is taken, and a mutable module scalar are built as loads and stores. The IR uses the
  same layout as the legacy emitters wherever memory crosses between the two, and refuses (falls back
  for) the layouts where that is not proved yet. x86_64 output is unchanged.
- **aarch64 and riscv64 build struct locals through the shared IR (IR slice 3a).** A function whose
  struct locals have scalar fields is now emitted from the IR on the two register twins: a struct local
  is a frame object, a field read carries the field's declared width and signedness, and a whole-struct
  assignment copies. A signed `i64` field now divides signed there (#765), `size(T)`/`align(T)` of a
  scalar or such a struct is a constant on all three twins (#713), and `p = P(a = p.b, b = p.a)`
  answers the literal's value on the IR-built twins (x86_64 and the legacy emitters still build it in
  place, #909). wasm keeps its legacy emission for these functions until it has a shadow stack.
  x86_64 output is unchanged.
## 0.2.13 — 2026-10-09

- **A loop nest deeper than 64 leaves through the right loop (x86_64).** The loop-target frames were
  `[_; 64]` arrays whose push dropped the 65th frame while every pop still popped, so each later
  `break`/`continue` jumped to another loop's label (#829). They now live in a word table that grows
  with the nesting (#801's form) and is released with the function. The compiler's own GAS is
  unchanged.
- **`ptr(G[i])` of a struct-element array global points at the element (x86_64).** The address took
  the word stride, so reads and writes through the pointer hit an earlier element (#825). It now takes
  the element stride the element read and write use. The compiler's own GAS is unchanged.
- **An annotated enum local takes its declared width (x86_64).** `h : Option(S) = Option.None` was
  sized from the bare literal head, so it was a word short: a whole-value store through `ptr(h)`
  overran the next local, and a re-assignment was refused (#899). The annotation now decides. The
  compiler's own GAS is unchanged.
- **A local initialized from an enum payload's `ptr(S)` binding is typed (x86_64).** `m := deref(q)`
  and `r := q` over `B(q) => …` took one untyped word, so `m.w` and `deref(r).v` read 0 (#861). An arm
  with a `deref` copy now types the binding for its body; a plain copy is retyped in place as the
  typed pointer. The compiler's own GAS is unchanged.
- **Two child modules with one stem stay two modules.** `src/a/x.al` and `src/b/x.al` collapsed: a module
  head was matched by its last segment and the last candidate won, so every `x` import bound `b::x` (a
  silent wrong value, #871). A head is now resolved relative to the module that writes it (Modules
  §1/§5/§3 — `x` in `a` is `a`'s child `a::x`, the nearest enclosing scope first, then the full path from
  the root); a head that only matches the last segment of two different modules is refused at build time
  with its source line. The compiler's own GAS is unchanged.
- **A wide struct or enum returned as a literal keeps every component (x86_64).** A struct or enum
  returned through the hidden result pointer as a literal with an aggregate field or payload (an enum or
  struct literal, a `str`, a bare `Option.Some(p)`) stored the `$0` placeholder and displaced the fields
  after it (#836). The literal is now built by the frame writer and copied through the result pointer.
  The compiler's own GAS is unchanged.

- **An aggregate literal stored at an address keeps every component (x86_64).** `deref(p) = E.V(…)` and
  `deref(p) = S(…)` with a component wider than one word (a struct or payloaded-enum literal, a `str`, a
  multi-word struct var, a struct-returning call) or a bare `Option.Some(p)` stored the `$0` placeholder
  and displaced the components after it (#892). The literal is now built by the frame writer and copied whole. The frame writers also deliver every word of a struct-returning call used as an enum payload or
  a struct field (they kept word 0, or stored nothing). The compiler's own GAS is unchanged.
- **`check` refuses a signed and an unsigned operand of one operator.** `k + n` with `k : i64` and
  `n : usize`, `i < s.len` with an unannotated `mut i := 0` (an `i64`, Types §9.1), and the same pair
  under `unchecked` are now a located compile error on every backend ("implicit signed/unsigned
  conversion"), as Types §4.2/§4.3 require: signed<->unsigned is a numeric conversion and is always
  explicit. Before, each backend picked a signedness by its own rule, and they disagreed. This newly
  rejects programs the specification declares invalid, so it is a PATCH: spell the binding's type
  (`mut i : usize = 0`, `0..u64(9)`) or convert one operand with `T(v)`.

- **A struct literal with a struct-typed field, delivered by value, keeps every component (x86_64).** A struct or enum payload built from a nested struct literal (`Some(W(k = K(…)))`, a returned `W(k = K(…))`) was lowered one pushed word per FIELD, so a one-word nested struct pushed the `$0` placeholder (`w.k.ty` read 0, #913) and a wider one read past the field list and crashed the compiler (#912). The literal is now built whole and its words delivered. **Seed promotion:** the fix is in the compiler's own emitter, so `seed/alatyr` advances from 0.2.12 to 0.2.13 to carry it. Seed to Stage1 is 71 hunks (191 added, 82 removed) — the compiler's own struct-literal payloads now lower through the whole-materialization path instead of the per-field push/pop path; one sentence: every struct-literal payload in the compiler's own code is built whole and its words delivered. Stage1, Stage2 and Stage3 emit byte-identical GAS (1 557 220 lines) and Stage2 == Stage3 in the binary, all answering `alatyr 0.2.13`; `seed/VERSION` records the hashes.

## 0.2.12 — 2026-10-02

- **Seed promotion; the bootstrap traps an unrepresentable signedness change.** The frozen
  `seed/alatyr` advances from 0.2.11 to 0.2.12 so it carries #881's fix. Seed to Stage1 adds exactly
  1333 sign guards (5332 lines) in the compiler's own functions, one per checked conversion of
  a runtime value that changes signedness; none fires in the gate. Stage1, Stage2 and Stage3 emit
  identical GAS (1 527 489 lines) and Stage2 == Stage3 in the binary, all answering `alatyr 0.2.12`;
  `seed/VERSION` records the hashes.
## 0.2.11 — 2026-10-02

- **Seed promotion; the bootstrap traps an out-of-range checked narrowing.** The frozen `seed/alatyr`
  advances from 0.2.10 to 0.2.11 so it carries #872's fix. Seed to Stage1 adds exactly 10 range
  guards (50 lines) in 9 of the compiler's own functions, where it narrows a runtime value to `u8`;
  none fires in the gate. Stage1, Stage2 and Stage3 emit identical GAS (1 519 612 lines) and
  Stage2 == Stage3 in the binary, all answering `alatyr 0.2.11`; `seed/VERSION` records the hashes.
- **aarch64, riscv64 and wasm emit scalar functions from the shared IR (IR slice 1c).** A function the
  IR builder builds and verifies is now emitted by a per-target instruction selector
  (`src/aarch64/isel.al`, `src/riscv64/isel.al`, `src/wat/isel.al`), not by the twin's legacy
  emitter. Every other function keeps its legacy emission. On those functions `and`/`or` short-circuit
  on the twins (#777), signedness and width come from sema's types, and a checked narrowing
  `u8(x)` of an out-of-range value traps as Types §4.2 says. x86_64 still truncates it (#872), so
  `conv_narrow` and `int_narrow_conv` now trap on the twins. A checked division by zero on wasm
  traps at the IR's located `unreachable`, not at the hardware `div`. x86_64 output is unchanged.
- **The IR builder folds literal-only `+ - *`.** `a : i8 = 0 - 128` used to build `0 - (-128)` at `i8`,
  which overflows. It is now the constant -128 at the type its context gives it (Types §2.3).
- **A dev verb emits x86_64 through the shared IR (IR slice 1d).** `alatyr x86-ir <file.al>` prints the
  x86 GAS and `alatyr x86-ir -o <exe> <file.al>` builds it, with every function the IR builder builds
  and verifies emitted by `src/lower/isel.al` instead of the legacy emitter. The verb is listed in
  `alatyr help`. No other surface uses it, and the default x86 output is unchanged.
  `scripts/ir_diff.sh` compares the two paths over the corpus and only reports. On 313 programs with
  an IR-selected function it found 3 disagreements, each a legacy x86 wrong value the IR answers per
  the specification (#872, #875).
## 0.2.10 — 2026-10-02

- **Seed promotion; no emitted byte moves.** The frozen `seed/alatyr` advances from 0.2.9 to 0.2.10 so
  it carries #865's fix, which the AST Arm list migration (#529) needs: the 0.2.9 seed refuses a local
  annotated `Option(ptr(T))` that is initialised from a payload component. Seed, Stage1, Stage2 and
  Stage3 are identical in GAS (1 452 193 lines) and Stage1..3 in the binary, all answering
  `alatyr 0.2.10`; `seed/VERSION` records the hashes.
- **A local annotated `Option(ptr(T))` may be initialized from a multi-payload variant's pattern
  binding.** `mut lp : Option(ptr(mut P)) = h` over `Lam(a, h, b) => …` was refused with "cannot see the
  scrutinee's enum type" when `lp` was matched, even with the annotation: the local was sized from its
  initializer before the pattern component was typed. The annotation alone now makes it the one-word
  folded Option (#865).

## 0.2.9 — 2026-10-02

- **Seed promotion; the bootstrap stores a folded `None` field through a pointer.** The frozen
  `seed/alatyr` advances from 0.2.8 to 0.2.9 so it carries #846's fix, which the AST FieldDecl list
  migration (#848) needs. Seed to Stage1 moves exactly 4 lines in 2 functions: the `when` neuter of a
  declaration now stores its folded `None` field list as 0, not 1. Stage1, Stage2 and Stage3 emit
  identical GAS (1 430 461 lines) and Stage2 == Stage3 in the binary, all answering `alatyr 0.2.9`;
  `seed/VERSION` records the hashes.
- **`deref(p) = S(…)` stores an `Option(ptr(T))` field literal correctly.** Storing a struct literal
  through a pointer pushed each field as a scalar, so `Some(q)` stored None (the `0` placeholder). Each
  field is now pushed by its declared type (#846).
- **A global struct may hold an `Option(ptr(T))` field anywhere.** A global's `.data` cells were laid
  out from its initializer. A folded field's bare `Option.None` became a two-word cell, so every later
  field read the word before its own. Each cell is now sized by the field's declared type (#826).

## 0.2.8 — 2026-10-02

- **Seed promotion; the bootstrap stops miscompiling its own global arguments.** The frozen
  `seed/alatyr` advances from 0.2.7 to 0.2.8 so it carries #864's fix: the 0.2.7 seed passed a module
  global as a call argument from the calling function's first frame slot when that parameter is
  by-reference, and the compiler's own source hit it in four functions. Seed to Stage1 moves exactly
  those 10 loads; Stage1, Stage2 and Stage3 emit identical GAS (1 429 695 lines) and Stage2 == Stage3
  in the binary, all answering `alatyr 0.2.8`; `seed/VERSION` records the hashes.
- **A module global or constant passed as a call argument is its value, whatever the function's first
  parameter is.** The x86_64 argument lowering looked a bare name up in the frame-slot table, where a
  global has no entry, and took the unbound answer — entry 0, the first parameter. Behind a
  by-reference first parameter (`Option(ptr(T))`, a struct, an enum, a `str`) the global was passed as
  that parameter's address, so `eq2(7, 1, G1, G2)` answered false. The lookup now answers `None` for a
  name that is not a local, and the argument takes the value path (#864).
- **A type function without its arguments is refused in every type position (#857).** `Option` is a
  function of types; only `Option(T)` is a `type` (Comptime §10, Types §6.2). The checker accepted the
  bare name as a parameter type, a result type, a local annotation, a struct field and an enum payload
  (`B(Option)`, or any payload of a multi-payload variant), and the same held for `Result`, a user
  `Box := fn(T : type) -> type {…}` and, as a field or payload, a bare `ptr`. Each is now a located
  `check`/build diagnostic at the bare name: ``type function `Option` is not a type until it is applied``.
  Programs the specification declares invalid that used to compile are now refused (a PATCH, not a break).
- **A field read through an enum payload's `ptr(S)` binding reads the field.** `match e { B(q) =>
  deref(q).w }` over `B(ptr(N))` compiled clean and read 0 on x86_64 — also for a component of a
  multi-payload variant, a `ptr(mut N)` payload written through, and a generic `B(ptr(T))`. The parser
  keeps only a payload type's head token (`ptr`), so the binding had no pointee; #768 had covered only
  `Option(ptr(S))`, whose generic substitution supplies the whole type. The binding's pointee is now read
  from the variant's declared component type in every match form (#858).
- **An enum variant may carry an `Option(ptr(T))` payload.** The payload was stored as a two-word enum,
  and constructing the variant from a folded local was refused. A match binding over the payload was
  untyped, so matching it again inside the arm was refused too. The payload component's declared type now
  decides both: one folded word in the local store and in the return registers, and a binding typed as
  the folded Option (#852).
- **`alatyr fmt` keeps the type arguments of a single-payload enum variant.** It rendered the variant
  from the payload's head token, so `B(Option(ptr(mut N)))` became `B(Option)` and `B(ptr(u64))` became
  `B(ptr)` — exit 0, idempotent, and still compiling (#857), so only the program's behaviour changed:
  #854's fixture SIGSEGVs after `fmt`. Every payloaded variant now copies its payload group from
  source (#856).

## 0.2.7 — 2026-10-01

- **Seed promotion; no emitted byte moves.** The frozen bootstrap `seed/alatyr` advances from 0.2.6 to
  0.2.7 so the compiler's source may keep `Option(ptr(T))` values in module globals and global arrays
  (#823, #824), which the AST link migration (#529) needs. The 0.2.6 seed already emits this tree's GAS
  byte for byte: seed, Stage1, Stage2 and Stage3 are identical in GAS (1 425 931 lines) and Stage1..3 in
  the binary, all answering `alatyr 0.2.7`; `seed/VERSION` records the hashes.
- **An array-literal element out of range for its element type is refused.** `a : [u8; 2] = [1, 300]`
  and `f([1, 300])` into `xs : [u8; 2]` compiled and stored 44; each element is now range-checked in
  the declared element type, as `x : u8 = 300` already was, and refused at the element's line (Types
  §9.1) (#803).
- **A range arm over a `u64` or `usize` compares unsigned.** On x86_64 the bounds of `a..b` / `a..=b`
  were compared as signed `i64`, so a bound at or above 2^63 read as negative: `10..=18446744073709551615`
  never matched `u64::MAX` and the `match` fell through, silently (#806).
- **An unannotated integer array is no longer accepted for a narrower or unsigned array parameter.**
  `a := [1, 7]` has no context, so its literals take the default native signed integer and `a` is an
  `[i64; 2]`; passing it where `[u8; 2]` (or `[u64; 2]`) is declared compiled, and the `[u8; 2]` callee
  read **0**. It is now a located type mismatch (Types §9.1, §4.3; Declarations §3.2/§3.4) — a PATCH,
  not a break: annotate the array (`a : [u8; 2] = [1, 7]`) (#804).
- **A global array of `Option(ptr(T))` holds one word per element.** A global array took its element
  type from its first initializer element. For a bare `Option.None` every element therefore became a
  two-word enum whose payload had lost its pointee type, and a matched `Some` element read **0**. `check`
  also refused such an element in a value position. The declared element type now decides the `.data`
  image, the element stores and reads, and a direct `match` on an element (#824).
- **A `mut` global of type `Option(ptr(T))` is one word.** Such a global took its layout from its
  initializer, and the bare `Option.None` names no type argument. The global therefore became a two-word
  `[disc, payload]` whose payload had lost its pointee type, and a matched `Some` read **0** through
  `deref(q).v` on a clean build. The declared type now decides the one-word `.data` cell, the store,
  the read, a `match` on the global and passing it as an argument (#823).

- **An enum or `Option(u64)` field read through a pointer gives its value on x86_64 (#792).**
  `deref(p).op` over an enum field returned the null enum by value (a `match` took the wrong arm), and
  passed straight as an argument (`code(deref(p).op)`) it crashed with SIGSEGV; a payload enum field read
  the same way gave 0. An `Option(u64)` (any generic enum instance) struct FIELD was laid out as one word
  while its constructor stored two, so the payload read back as the next field and `size` was one word
  short. Pointer-rooted aggregate fields now resolve through the same place as a by-reference
  parameter's, and a generic enum field is sized by its declaration (`Option(ptr(T))` stays one folded word).
- **A multi-word enum copied through pointers keeps its tag and payload on x86_64 (#790).**
  `deref(dst) = deref(src)` over a `ptr(mut E)` moved one scalar word, the same as for a word-sized
  pointee, and a local bound from `deref(src)` (`v : E = deref(src)`, or inferred) took one scalar
  word, so a later copy carried the tag alone and a `match` on it could not see an enum. An enum
  pointee is now copied whole, `1 + payload` words, exactly as a struct pointee already was.
- **An enum or struct field read straight off a struct-returning call works on x86_64 (#791).**
  `is_c(mk().kind)` passed the field's first word as the callee's block pointer and crashed with
  SIGSEGV, and `fn() -> K { mk().kind }` returned the null enum. Such a field is now delivered from the
  call's result (staged in a temporary block when it is an argument), for enum, payload-enum and
  nested-struct fields, and for a wide (hidden-pointer) result passed as an argument.
## 0.2.6 — 2026-10-01

- **Seed promotion; no emitted byte moves.** The frozen bootstrap `seed/alatyr` advances from 0.2.5 to
  0.2.6 so the compiler's source may grow past about 7 MB (#814: the 0.2.5 seed reserved 56 bytes per
  source byte for its PASS-1 tables) and may use arrays of `Option(ptr(T))` and direct `match`es over
  `Option(ptr(T))` fields (#808, #809). The 0.2.5 seed already emits this tree's GAS byte for byte, so
  seed, Stage1, Stage2 and Stage3 are identical in GAS (1 396 590 lines) and Stage1..3 in the binary,
  all answering `alatyr 0.2.6`; `seed/VERSION` records the hashes.
- **A struct local declared without an initializer gets its full frame slot on aarch64 and riscv64
  (#817).** `mut p : P` followed by `p = P(x = 40, y = 2)` reserved one word, sized from the parser's
  one-word placeholder, so the assignment wrote `p.y` over the next local: a copy `q := p` read
  `q.y` as `p.x` (80 where 42 was due) and a local declared after `p` was overwritten. The slot now has
  the declared struct's width.
- **An array literal passed straight to a `[u8; N]` or `[i8; N]` parameter carries its values.** On
  x86_64 `f([1, 7])` staged one word per element while the callee reads packed bytes, so `xs[1]` read
  **0** (the second byte of element 0) on a clean build. The literal is now staged as packed bytes, the
  layout a typed local already passes (#795).
- **More non-exhaustive `match`es are refused.** A `char` with literal arms only and no `_`, an
  element of a copied array (`ys := xs; match ys[i]`) or of a struct field array (`match h.arr[i]`), and
  a range list that stops short of a `u64`, `usize` or `i64` scrutinee's full width all compiled, and a
  value no arm covers delivered **0**. Each is now `type mismatch` at the `match` line (Control Flow
  §5.1/§5.4). Programs the specification declares invalid that used to compile are now refused — a
  PATCH, not a break (#805).

- **A large program no longer aborts the compiler.** About 7 MB of source (comments included) made
  `alatyr build` die with `rt: arena overflow (bump past cap)`, because two parser tables were reserved
  at 48 bytes per source byte before parsing. They are now sized from what the parser found (#814).
- **A direct `match` over an `Option(ptr(T))` field works wherever the field lives.** The field could
  be a mutable global's (`match G.head`), an array element's (`match ns[i].next`), or one reached through
  a pointer (`match deref(p).next`, including the next hop of a list walk, `match deref(q).next`). These
  were refused with "cannot see the scrutinee's enum type". The field's declared type now names the fold,
  in the statement, value and tail forms of `match` (#809).
- **An array of `Option(ptr(T))` holds one word per element.** The element was sized from the first
  literal element, and a bare `Option.None` names no type argument. The array therefore got a two-word
  `[disc, payload]` element that had lost its pointee type, and a matched `Some` element's `deref(q).v`
  read **0** on a clean build. The element store also wrote the scalar `0` placeholder for a `Some`
  literal. The declared element type now decides the one-word element in the literal, in the element
  store and in the element read. This covers a local array, an array parameter (by value and `in out`)
  and an array field (#808).
- **A one-word struct parameter used as a whole value reads the struct, not its address, on x86_64
  (#800).** A struct parameter is passed by reference, and where a one-word struct's single word is the
  whole value the parameter was read as the pointer its slot holds. `Result(S, E).Ok(s)`, `Err(s)`,
  `E.A(s)` and `Option(S).Some(s)` (returned, matched, bound with `?`, or stored into an enum local)
  therefore carried a stack address, `s == t` compared two addresses, and `w.inner = s` / `deref(p) = s`
  stored one. All built cleanly and ran to a wrong value. The scalar read of a by-reference struct
  parameter now loads word 0 through the pointer, as it already did for an enum parameter.
- **The aarch64 and riscv64 compilers no longer crash on a local copied into another and back
  (#773).** `mut b : u64 = a` followed by `a = b` (or swapping two locals) made both compilers exit with
  SIGSEGV and no diagnostic: their scan for a local's struct type took the later reassignment as a type
  source and followed `a -> b -> a` until the stack overflowed. Only a local's declaration gives it a
  type now (for an uninitialized `name : T`, its annotation), as the language fixes it there.
- **A call whose arguments hold an enum-returning call beside another unnamed aggregate now builds on
  x86_64 (#772).** `g(mk(), mk())` with `mk` returning an enum, or the same call with a constructor or a
  struct-returning call as the other argument, was refused with "aggregate-value call-arg temp pool
  overflow": the frame's pool of temporary argument blocks was sized by a scan that did not count an
  enum-returning call. The pool has no fixed size any more (#801): the emission records the blocks it
  really takes, and a function that needs more than the scan placed is emitted again with a pool that
  holds them. Every function that built before keeps its exact frame.

## 0.2.5 — 2026-09-30

- **Seed promotion; every text-lowered function of the compiler now preserves the callee-saved
  registers.** The frozen bootstrap `seed/alatyr` advances from 0.2.4 to 0.2.5 because the #794 fix
  below changes what the compiler emits for itself: the 0.2.4 seed no longer equalled Stage1. The
  normalized seed-to-Stage1 delta is 7162 hunks of one shape — each of the compiler's 3581
  text-lowered functions saves `rbx`, `r12`..`r15` after its prologue and restores them before its
  epilogue. `Stage1 == Stage2 == Stage3` byte-identical raw at 1 391 379 GAS lines, `Stage2 ==
  Stage3` in the binary, all three answering `alatyr 0.2.5`; `seed/VERSION` records the hashes. The
  promotion also carries the #789/#797 fixes into the seed, so the compiler's own source may now
  walk and build `Option(ptr(T))` lists.
- **Storing `Option.Some(p)` into an `Option(ptr(T))` struct field stores `p`.** A field store pushed its
  value with the plain scalar lowering, which yields `0` for any enum literal with a payload. So
  `a.next = Option.Some(ptr(mut b))` and `deref(tail).next = Option.Some(nd)` stored **None** on a clean
  build, with a bare or a typed head. Every field-store form (a local's field, through a pointer, a
  by-reference parameter's, nested, a global's, an array element's) now stores the one folded word (#797).
- **A text-lowered function now preserves the callee-saved registers on x86_64 (#794).** The ABI the
  compiler claims (`sysv`, ABI appendix §4.1) makes a callee preserve rbx and r12..r15. The register
  allocator keeps values in them across a call, but a callee lowered by the text emitter used %rbx, %r12
  and %r13 as scratch without saving them. The caller then silently read the callee's scratch values as its
  own locals. Every text-lowered function, and every allocated function that splices text-emitter code,
  now saves the whole set after its prologue and restores it before its epilogue.
- **`alatyr ir <file>` — a developer verb for the shared IR (`docs/ir.md`, slice 0a).** It reports,
  for every function a program hands the new IR builder, what the builder answered; in this slice the
  builder accepts nothing, so every function is `NotYet(<construct>, <file>:<line>:<col>)` and every
  backend keeps its own emitter. `alatyr ir --self-test` checks the IR's printer and its verifier's ten
  rules. No program compiles differently.
- **The idiomatic `Option(ptr(T))` list walk runs on x86_64.** A bare `Option.Some(p)` / `Option.None`
  names no type argument, so it was folded to one word only as a struct field or an annotated local.
  Passed straight to an `Option(ptr(T))` parameter it went as the two-word `[disc, payload]` block, and
  the callee read the discriminant as the pointer: matching the parameter (or a local bound from it) and
  dereferencing the payload crashed with SIGSEGV. Re-assigning a folded local from one (`p = Option.None`
  in a loop) was refused as a "narrower binding". The literal now takes the fold of the parameter's or
  the destination local's type, so `loop { match p { Some(q) => { …; p = deref(q).next } None => { break } } }`
  walks the list (#789).
- **A `match` directly on a call returning `Result(S, E)` with a 3+-word struct payload no longer
  overwrites a neighbouring local on x86_64 (#771).** The match scratch was sized from enum declarations
  alone, where `Ok(T)` counts as one word, so it held two words and the rest of the returned value was
  stored over the locals below it: a silent wrong value, or a hang when the overwritten local was a loop
  counter. With few locals the build aborted with "wider than the match scratch" instead. The scratch is
  now as wide as the widest enum a direct call match in the function stages, and the size check compares
  against that width rather than the distance to the bottom of the frame.
- **A non-exhaustive `match` over an array element, a `bool` or an integer is refused.** `match xs[0]`
  over a local or parameter `[C; N]` missing a variant, `match b { true => … }` with no `false` arm,
  and `match n { 0 => …; 1 => … }` over an integer with no `_` all compiled, and a value no arm covers
  skipped the `match` or, in value position, delivered **0**. A range list that stops short of an
  `i8`/`u16`/`i16`/`u32`/`i32` scrutinee's full width is refused as `u8`'s already was, and a field
  read through a pointer (`deref(ptr(h)).t`, `deref(p).t`) is checked like a plain field read. Each is
  now `type mismatch` at the `match` line (Control Flow §5.1/§5.4). Programs the specification declares
  invalid and that used to compile are now refused — a PATCH, not a break (#788).
- **`Option(ptr(T))` is one word in every position, not only in a struct field.** Three defects on
  x86_64 shared this cause. In a `Some(p)` arm, `deref(p).f` and `n := deref(p); n.f` read **0** on a
  clean build, because the payload was bound as an untyped word (#768). A local was sized by the form of
  its initializer. Re-assigning it from another form was refused as a "narrower binding", and a local
  bound from `deref(p).f`, or a folded value passed straight as an argument (`f(none())`,
  `f(deref(hp).head)`), crashed at run time with SIGSEGV (#775). A generic instance over a `ptr(mut T)`
  type argument (`Option::is_some(ptr(mut T), o)`) got a label containing a space, so `as` rejected the
  build (#770). Once that assembles, the `-> T` result of `Option::unwrap`/`id` at `T = ptr(S)` also
  carries its pointee. The other backends still refuse `Option(ptr(T))` with a trap, as before.
- **`check` now types every expression form.** The last six `check_expr` arms (`ArrayLit`, `EnumLit`,
  `Call`, `StructLit`, `Deref`, `Field`) run, so a call result, a field read, an array literal and a
  `bool` local carry their type to the sink they reach. Programs the specification declares invalid
  and that used to compile are now refused (a PATCH, not a break): `ready() + 41` for a `bool`
  result, `f(s.ok)` for a `bool` field into `u64`, `S(a = [40, 2])` for a scalar field, and
  `b := true; f(b)` into a `u64` parameter (Types §4.2/§4.3, §9.4). A `Checked := Pair.require(p)`
  value passed where a `Pair` is expected is refused where the checker can see its type (§8.1) (#726).
- **A program's own type shadows a prelude type of the same name in `check`, too.** A file that
  declares its own `Arena` also gets the injected `alloc::Arena`, and `check` resolved the bare name
  to whichever came first — the prelude's — so `Arena(live = true)` for a user struct with a `bool`
  field was refused, while `Arena(live = 5)` passed on the shipped arena's pointer field. A bare type
  name with more than one declaration now resolves in the module that writes it (Modules §3), as
  `build` already did (#762).

## 0.2.4 — 2026-09-30

- **Seed promotion; the compiler's own `?` bindings move.** The frozen bootstrap `seed/alatyr`
  advances from 0.2.3 to 0.2.4 because the #752 fix below changes what the compiler emits for itself:
  the 0.2.3 seed no longer equalled Stage1. The normalized seed-to-Stage1 delta is 41 hunks of one
  shape — each of the compiler's `x := <call>?` bindings over a three-word Ok payload now stores all
  three payload registers into the local's slots instead of word 0 alone. `Stage1 == Stage2 ==
  Stage3` byte-identical raw at 1 354 620 GAS lines, `Stage2 == Stage3` in the binary, all three
  answering `alatyr 0.2.4`; `seed/VERSION` records the hashes.
- **A `mut` brand local counts as a brand at the direct `if`-branch guard.** `if c { a } else { b }`
  over two sibling-brand locals (Types §5.4) is refused when both are plain, but the guard read each
  local's raw tag byte, `+128` `mut` flag included, so with a `mut` binding on either side the crossing
  checked, built and ran at rc 0. A local lookup now answers found, poisoned, `mut` and the unflagged
  type as separate facts (`LocalTy`), and every one of its readers asks the fact it means (#583).
- **A sibling brand no longer crosses through a fixed array.** `take([b, c])` for
  `take := fn(xs : [A; 2])` and a sibling `b, c : B`, `take(bs)` for `bs : [B; 2]`, and
  `ys : [A; 2] = bs` all checked at rc 0 and ran to the foreign values (Types §4.2/§5.4). An array
  parameter is recorded by its element type, so the brand judge never saw an array; and a whole array
  value was never judged, only array literals. Both are refused at the crossing now, and the #299
  census counts them (#698).
- **A literal takes its type from a brand annotation.** `a : A = 41` for `A := brand(u64)` was refused
  as a type mismatch although Types §9.2 makes the annotation what types the literal, as `A(41)`
  already did; it is accepted now. The literal is judged against the kernel type the brand
  bottoms out in, so representability still holds (`n : N = 300` for `N := brand(u8)` stays a
  located error), and two forms that compiled and RAN before are refused: `a : A = 1.5` (it ran to
  1) and `a : A = "x"` (#563).
- **Every component of an enum-variant payload is a brand sink.** `F.P(b, 7)` for `P(A, u64)` and a
  sibling `b : B`, and `F.P(7, b)` for `P(u64, A)`, compiled and ran to the crossed values: only an
  arity-1 variant's payload was judged, because the declaration records one type span for the whole
  list. Each component is now judged against its own declared type (Types §4.2/§5.4), and the #299
  census counts it — the last sink `accept_brand_unrefused_sinks` listed as open.
- **The full gate can run on a GitHub-hosted runner.** `.github/workflows/gate.yml` runs
  `scripts/full.sh --force-sweeps` on every push to a `gate/**` branch and publishes the log and the
  generated corpus manifest; it holds no write token, and landing stays the integrator's (#748).
- **A path-qualified type annotation names its type, and an annotation naming no type is refused.**
  `q : ptr(zkinds::Kind) = p` resolved `zkinds::Kind` to nothing, so a `match deref(q)` missing a
  variant compiled at rc 0 while the bare `ptr(Kind)` spelling was refused (Control Flow §5.1); a
  qualified name now resolves to the same declaration, in either module order. And a local annotation
  whose type exists nowhere — `x : NoSuchType = 42`, `p : ptr(NoSuchType)`, `p : ptr(m::NoSuchType)` —
  checked at rc 0 and constrained nothing; it is now refused at its line, as a parameter spelled the
  same way already was. A qualified name is resolved only when its type name is unique among the
  package's types and declared inside the current name-resolution prefix, and a qualified path into
  a library module is not yet resolved, so both stay unchecked rather than guessed (#697).
- **A `match` over a generic call's result is checked for exhaustiveness.** A generic function that
  declares its result as one of its own type parameters — `id := fn(T : type, p : ptr(mut T)) ->
  ptr(mut T)`, `pass := fn(T : type, v : T) -> T` — left the scrutinee's type unknown, so
  `match deref(id(C, p))`, `x := deref(id(C, p))` and `c := pass(C, v)` skipped Control Flow §5.1
  and a missing variant compiled at rc 0. The type argument at that parameter's position is now the
  type, for a sole declaration and a bare type-name argument (#660).
- **`match deref(q)` over an annotated pointer-to-enum local dispatches on the enum.** The x86_64
  lowering typed `p : ptr(E)` only as a PARAMETER, so `q : ptr(E) = p` then `match deref(q)` compared
  every arm against 0 and returned the wrong arm's value for any variant but the first (1 instead of
  42 in the new fixture, silently). The local is now bound as the parameter is, bare or
  path-qualified `E` alike (#716).
- **An enum `match` the x86_64 lowering cannot type is refused instead of miscompiled.** A variant arm
  over a scrutinee whose enum type the lowering could not see — `match deref(ptr(mut x))` over a
  local, a value bound from it, `deref` of a call — was compared against tag 0: the first variant
  matched by coincidence and every other variant took no arm, silently. The compiler did this to
  itself at 57 arms, `sema::check_expr`'s whole dispatch among them. Those sites are rewritten
  (PRs under #716), and the fallback is now a located refusal whose diagnostic names the spelling
  that works (`match deref(p)` over an annotated pointer parameter) (#716).
- **`check` now type-checks binary operators.** `check_expr`'s `Bin` arm had never run (#716): the
  lowering compared its dispatch against tag 0, so only integer literals reached their arm. It
  runs now, with operator overloads on user types, generic `uint(N)` operands and brand operands
  left to the lowering as before. Two programs the specification already declared invalid are
  refused: a `bool` used as an arithmetic operand (`(10 > 3) + 41` — write `u64(10 > 3) + 41`,
  Types §4.2/§4.3), and a comparison operator-function declared to return anything but `bool`
  (Stdlib §2.6); two corpus fixtures were corrected accordingly. With the `Unchecked`, `Bitcast`,
  `Loop`, `Lambda`, `FnRef`, `CompField` and `BoolLit` arms also running, a `bitcast` of a `bool`
  to a word (`bitcast(i64, u < 0)`) is refused too — `bitcast` needs equal bit width (Types §4.4).
- **A call operand has its callee's signedness on aarch64, riscv64 and wasm.** Their operand
  signedness oracles recognised only the conversion names (`i64(x)`), so `f() / 9` for an `f`
  returning a negative `i64` gave the unsigned quotient, `f() % 8` the unsigned remainder, and
  `f() > big` for an `f` returning `u64` compared signed — three silent wrong values that x86_64 got
  right. They now ask the callee's declared result, as x86_64 does (#725). Found by the new program
  generator.
- **A `match` whose enum type arrives through a call or a `deref` is checked for exhaustiveness.**
  `c := g()` then `match c`, `p := f()` then `match deref(p)`, `match deref(f())`, `x := deref(f())`
  and `x := deref(p)` — with `p` annotated or not — used to skip Control Flow §5.1's exhaustiveness
  check entirely, so a `match` missing a variant and carrying no `_` compiled at rc 0 and, on the
  missing variant, took no arm. Each is now refused with the located `type mismatch` the annotated
  spellings already produced, on all four emission surfaces. The callee is read only when exactly one
  declaration answers and its declared result names an enum or a pointer to one, so an overloaded or
  generic callee stays unchecked rather than guessed (#660 is the generic half). A program that relied
  on the gap is one §5.1 already declares invalid — a PATCH, and a build that newly fails names the
  `match` to complete. Inside this compiler the only such `match` was `comptime::fold`, which named 17
  of `Expr`'s 24 variants; it now names all of them (#680).
- **Eight `match` sites in the compiler that never took their arms now do.** The x86_64 lowering
  compares a `match` arm that names an enum variant against **tag 0** whenever it cannot see the
  scrutinee's enum type (#716), and eight sites in the compiler's own source were written in exactly
  such a spelling — an inline `match deref(<payload binding or call>)`. Each is now asked through a
  function whose `match` is over a pointer parameter, which the lowering types. Two of them were
  user-visible. A local bound from a module-const struct's `str` field (`v := APP.name`) got a
  one-word slot for a two-word value, so passing or aliasing it read the wrong length (a program
  that should answer 42 answered 41 or 37). And a named `when`-predicate written as a lone
  `return <expr>` was never folded, so a FALSE bound was silently dropped and the instance it
  forbids was built and run; it is now refused at the call, as the trailing-expression spelling
  already was.

- **A nested field store no longer launders a sibling brand.** `s.t.y = b` into a field declared
  `A`, for a sibling `b : B`, used to check at rc 0, build at rc 0 and **run to the foreign value**
  (measured: it returned 2 where the slot held `A(4)`). It is now refused with the located
  implicit-brand-conversion diagnostic at the crossing, on all four emission surfaces. The flat
  spelling beside it (`s.x = b`) has been refused since PR #593, and that fixture called it "the LAST
  unhooked way to launder a sibling into a brand-typed slot" — it was not the last one: one extra
  `.t` in the path reached the identical slot through a different statement shape whose conformance
  ends in `tag_compat`, where every brand is compatible with every other, so every refusal of the
  flat form could be walked around. Types §4.2/§4.3 make every brand conversion explicit and
  §5.4:395-400 gives two siblings over one block no conversion into each other at all: this is a
  program the specification declares invalid, and accepting it was the defect — a PATCH, and someone
  whose code stops compiling for this reason was relying on that bug. The explicit form is
  `s.t.y = A(u64(b))`. The rule and the classifier already existed; the sink had simply never been
  reached, and the #299 census reported `sinks=0` here — the nested sink was not merely uncounted,
  it was never visited. The same blindness is what #688 records, but at a different sink, the
  struct-literal `S(f = b)`, which reaches the refusal through its own hook and is not touched
  here.

- **A declared function result whose type is a fixed array no longer launders a sibling brand.**
  `mk := fn() -> [A; 2] { [B(1), B(2)] }` for two sibling brands `A` and `B` used to check, build
  and link at rc 0; it is now refused with the located implicit-brand-conversion diagnostic, on all
  four emission surfaces, exactly as the scalar `fn() -> A { B(1) }` and the local
  `xs : [2]A = [b, b]` already were. The early-`return` spelling of the same result
  (`fn() -> [A; 2] { return [B(1), B(2)] }`) and the B1R direction (`fn() -> [u64; 2] { [A(1), A(2)] }`)
  are closed with it. Types §4.2/§4.3 make every brand conversion explicit and §5.4:395-400 gives two
  siblings over one block no conversion into each other at all, so this is a program the
  specification declares invalid and accepting it was the defect — a PATCH, and someone whose code
  stops compiling for this reason was relying on that bug. The explicit form is `A(u64(b))`. The
  cause was neither the rule nor the classifier: the parser records a `[…]` result type as its `[`
  head token, so the brand element walk was handed a one-byte annotation and found no element type
  in it; the recovery lives at the brand judgement and leaves `Decl.ret_ts`/`ret_tl` untouched.
  A legal `[A; 2]` result is unaffected and still compiles.
- **A field access on an `enum`-typed value is refused, with a location.** An enum value is a
  discriminant plus the payload of ONE variant; it has no member table, so `v.a` on an `enum` names
  nothing. The compiler accepted it anyway, in **seven of seven** measured positions — tail, local
  initializer, call argument, binary operand, `return`, `if` condition and the `v.a = 5` **store** —
  on `check` and on `build` alike, with no diagnostic on any surface. The read answered a fabricated
  `0` and the store was dropped. Two rows make that a wrong **value** rather than a missing message:
  `v.a + 5` exited **5** on a `B(11, 22)` value, and `if v.a == 0 { return 7 }` exited **7**, so
  control flow was chosen by a word the program never wrote. **Newly rejected:** `<enum value>.name`
  in any position, as a located `check` diagnostic (`… at line N in <module>`) on all four backends
  and on all four entry points (`check`, `-o`, and the `wat`/`aarch64`/`riscv64` emit verbs, which
  emit nothing). Someone whose code stops compiling for this reason was reading a zero the language
  never promised; reach the payload with `match` and its binding patterns. **Unchanged:** a field on
  a struct, a struct field whose *type* is an enum, `match` on an enum, and a raw `union` member
  read — a union shares the front end's aggregate kind with an enum but Types §6.3 gives it named
  members, so it is excluded explicitly. A census of the refusal over `src/`, `lib/` and all 2 182
  tracked `.al` files found **0** sites once unions were excluded (seven union member reads before,
  in five landed fixtures, which is exactly why the exclusion exists).

## 0.2.3 — 2026-09-11

- **Seed promotion; no emitted byte moves.** The frozen bootstrap `seed/alatyr` advances from 0.2.2
  to 0.2.3. The fixpoint was already green on this tree — `seed == Stage1 == Stage2 == Stage3`,
  byte-identical raw at 1 251 725 GAS lines with no label normalization needed — so the 0.2.2 seed
  already emitted exactly what the source specifies and owed nothing. What a frozen binary cannot do
  is *compile* a source that uses a construct the current compiler supports, because it is the
  compiler it was cut from. That construct is the or-pattern arm body above: measured on a throwaway
  worktree over the fixed tree, `emit_a64_expr`'s eight-variant group arm still stopped the 0.2.2
  seed at `Error: symbol '.Lstr1_617' is already defined`, while the same tree built by the Stage1
  compiled *from* the fixed tree built clean with byte-identical aarch64 emission over all 1 723
  `test/*.al`. With this promotion such an arm becomes writable into `src/`, which unblocks #544's
  stage 1 on `src/riscv64.al` and `src/wat.al` — whose `brk #0` emitter carries the same shape — and
  on the one arm `src/aarch64.al` had to leave at 38 of 39. All three stages answer `alatyr 0.2.3`,
  and Stage1 matching Stage2 and Stage3 in the *binary* is stronger than the criterion requires: the
  bump-first order leaves the version constant identical in all three. The specification pin did not
  move.
- **A `match` arm written as an OR-pattern may now hold a string literal in its body.** The
  alternatives of `p | q | … => body` are surface sugar (Control Flow §5.4): the parser expands them
  into one arm per alternative, all sharing ONE body node. Every `.rodata` walk therefore reached
  that body once per alternative and emitted its string-literal cell that many times under the same
  `.Lstr<m>_<n>` label, so `as` refused the object — `check` reported rc 0 and `build`/`run` failed
  with rc 13 and a diagnostic naming a temporary `.s` file rather than the source. **Newly accepted:**
  an OR-pattern arm whose body contains a string literal, on all four backends. A `.rodata` cell
  belongs to the literal node, not to the control-flow path that reaches it, so the data walk now
  visits a shared body once; the executable body is still emitted per alternative, which is what
  gives each alternative its own dispatch and its own jump labels. Float cells (`.Lflt`) were already
  deduplicated and are unchanged; the WebAssembly backend never failed, because it addresses a
  literal by a computed offset instead of a symbol — it emitted duplicate `(data …)` segments at one
  address, which is legal, and now emits one.


- **A `comptime for` whose range bound is const arithmetic now unrolls the same loop on every
  backend.** `comptime for i in 0 .. N - 1` with `N := 5` ran **four** times on x86_64 and **zero**
  times on aarch64, riscv64 and wasm; `N - 4 .. N` with `N := 5` ran four times on x86_64 and five
  everywhere else; `0 - 2 .. 2` ran four against two. Every one of those compiled clean, exited 0
  and printed no diagnostic on all four surfaces, so the only way to see the disagreement was to run
  one program on the whole matrix and compare the answers with each other. The x86 lower folded the
  bound through `global_init_value`; the three emit-side resolvers absorbed the arithmetic into a
  wildcard and returned their own "could not fold this" initial value, `0`, **as** the bound.
  Comptime §8.3 emits the body once per element of the half-open `lo .. hi` (Control Flow §5.4/§6)
  and Comptime §2.1–§2.5 make a completed comptime evaluation deterministic and
  implementation-identical, so the element count is a property of the source rather than of the
  selected backend and x86_64's answer was the correct one; the other three now fold `+ - * / %`
  the same way, in both the lower and the upper bound. A bare literal, a bare module-const and a
  unary negative-literal bound are unchanged — those already agreed on all four backends.
- **A `ptr(T)` annotation's pointee no longer depends on which file name the type is declared in.**
  Exhaustiveness was already independent of module order for a direct annotation (`c : C`), but the
  spelling a real `Expr` walk writes is `e : ptr(C)`, and the pointee of a pointer annotation was
  still resolved against the modules checked *so far*. A `ptr(C)` parameter written in a module that
  sorts before the module declaring `C` therefore recorded "pointer to something unknown", and a
  non-exhaustive `match deref(c)` on it compiled clean — where the byte-identical program with the
  enum's file renamed to sort first was refused. **Newly rejected:** a non-exhaustive `match` over a
  `deref` of such a pointer, with the same located `type mismatch` the earlier-sorting order already
  produced. Nothing else changes: only an *enum* pointee is recovered this way, and only where the
  prefix left it unknown, so pointer-vs-pointer argument compatibility is unaffected. Concretely, in
  this compiler's own source `src/aarch64.al` is the one module sorting before `src/ast.al`, and 39
  of its 63 `_ =>` wildcard arms were unchecked for this reason.

- **A sibling brand can no longer be laundered through an enum variant's payload.** A brand has a
  distinct nominal identity and every brand conversion is explicit (Types §4.2/§4.3); two *sibling*
  brands over one block do not convert into each other at all (§5.4). `E := enum { One(A) }` with
  `E.One(b)` for a `b : B` compiled clean and ran, so a variant payload was the remaining way past
  the annotated binding, the call argument, the struct-literal field, the field store and the field
  read that are already refused. **Newly rejected:** an implicit brand crossing at the payload of an
  **arity-1** enum variant, in either direction (a sibling or cross-domain brand into a branded
  component, and a brand into a raw one). The explicit spellings are unchanged and still accepted:
  `E.One(A(u64(b)))` and `E.One(A(1))`, as are a literal payload (`E.One(7)`, which Types §9.1/§9.2
  refine from context) and a nullary variant. One located `alatyr: check: implicit brand
  conversion …` on all four surfaces — `build`, `check` and the WAT/AArch64/RISC-V emit paths.
  A variant of **two or more** components is unaffected and still accepts the crossing: the AST
  records one payload type span per variant — the first component's — so components 2..n have no
  declared type to judge against. That residual stays open on #299.

- **An array literal can no longer launder a brand through its elements.** A brand has a distinct
  nominal identity and every brand conversion is explicit (Types §4.2/§4.3); two *sibling* brands
  over one block do not convert into each other at all (§5.4). Every sink refused so far judged one
  whole value against one declared type, and an array annotation has neither: the resolver answered
  "this is an array" for `[2]A` and stopped, so `xs : [2]A = [b, b]` compiled clean and read back
  the sibling `b` — the standing way to move a brand into an `A`-typed slot. **Newly rejected:** an
  implicit brand crossing at any ELEMENT of an array literal written at a fixed-array sink, in both
  annotation spellings (`[2]A` and `[A; 2]`), sibling, cross-domain, and in both directions between
  a brand and its raw base (`xs : [2]A = [r, r]`, `ys : [2]u64 = [a, a]`). The `[e; n]` fill form is
  judged the same way. The verdict is one located `alatyr: check: implicit brand conversion …` on
  all four surfaces — `build`, `check`, and the WAT/AArch64/RISC-V emit paths — and it names the
  offending element's own line. The explicit spelling is unchanged and still accepted:
  `xs : [2]A = [A(u64(b)), A(u64(b))]`. Integer-literal elements (`xs : [2]A = [1, 2]`) are *not*
  refused — §9.1/§9.2 give a literal its type from context — and neither are same-brand elements,
  arrays of raw types, or Types §8.1 `@require` contracts. An element of a *nested* array
  annotation (`[[2]A; 2]`) remains open.
- **A raw-asm operand the compiler cannot spell is refused instead of becoming `$0`.** Spec ch.80
  §2/§6 gives a raw-asm instruction operand as a register name or an immediate literal. Anything else
  — `movq(rbx, 0 - 1)`, `movq(rbx, 1 + 1)`, `movq(rbx, unchecked 2)`, `movq(rbx, x)` for a local `x`,
  and the same operands inside an `asm("…{i}…", op…)` template — used to fall through to the
  immediate path and emit `$0`, with rc 0 from both `check` and `build` and nothing printed. The
  program then ran with zero in that register: `movq(rdi, 40)` + `movq(rbx, 0 - 1)` + `addq(rdi, rbx)`
  exited **40** where 39 was due. **Newly rejected:** a raw-asm source operand that is neither a
  register name nor an integer/boolean literal, with one located build diagnostic naming the
  instruction and the operand's argument position. The admitted forms are unchanged and still
  compile: `-1` (the parser folds it to a single literal), a bare decimal, `true`, a register, and a
  template immediate. This is not a constant fold — whether a constant-*foldable* operand should be
  accepted is a language question for the specification and is not answered here.

- **A module-level value declaration no longer launders a brand.** A brand has a distinct nominal
  identity and every brand conversion is explicit (Types §4.2/§4.3); two *sibling* brands over one
  block do not convert into each other at all (§5.4). Every sink the refusal reached so far was
  inside a function body, because a module binding carries no dedicated type field and is not one of
  the checker's statement-level value sinks — its `: T` is recovered from the source at the
  declaration itself. So `G : A = B(1)` at module scope compiled clean and ran, and it was the last
  unhooked way to put a sibling brand into a brand-typed binding. **Newly rejected:** an implicit
  brand crossing at an annotated module-level declaration, in every direction — a sibling
  (`G : A = B(1)`), a brand over another block (`G : A = C(3)`), a raw value into a brand
  (`G : A = u64(3)`), a brand into a raw slot (`H : u64 = A(1)`), a `mut` binding, and an
  initializer whose type comes from a declared callee result (`G : A = mk()`). The diagnostic is the
  usual located `implicit brand conversion` on all four surfaces. The legal spellings are unchanged:
  a same-brand initializer, the explicit route through the shared block (`G : A = A(u64(b))`), an
  explicit removal (`GR : u64 = u64(A(7))`), and an integer literal taking its type from the
  annotation (`GL : A = 5`, Types §9.1/§9.2 — not a conversion, and deliberately untouched). This
  also closes the **composition** of this sink with the array-literal one: a module-level
  declaration annotated with an array (`G : [2]A = [B(1), B(2)]`) is now refused per element, a
  shape neither slice covered on its own. A MULTI-COMPONENT enum-variant payload remains open
  on #299.
- **A nested submodule of your package is type-checked now — it was not type-checked at all.** The
  compiler decided which modules to TRUST by looking for `__` in the *mangled* module name, which is
  how it spells a path separator: `src/geo/child.al` becomes `geo__child`, the same shape as the
  ambient stdlib's `std__io`, so every nested submodule of every package was skipped wholesale by
  both `check` and `build`. A name declared nowhere compiled there, linked, and ran: measured on a
  two-module package, `check` rc 0, `build` rc 0, an executable produced, and the unbound name
  lowered to `movq -8(%rbp), %rax` — an uninitialized frame slot returned as the program's result.
  **Newly rejected:** anything in a nested submodule that the checker already refuses in a top-level
  one — an unbound name, a type mismatch, a non-exhaustive `match` on a known enum, a private
  cross-module reference, a `[T]` in a signature. The verdict is the ordinary located
  `alatyr: check: … at line N in <module>`, identical on `check` and `build`. Which modules are
  libraries is now answered by where the file came from — the ambient `<install>/lib/` tree and
  resolved path dependencies — instead of by how its name happens to be spelled; the ambient stdlib
  is trusted exactly as before, and a `lib/` directory inside your own `source_dir` is your code and
  stays checked. This was the compiler's own blind spot too: `src/lower/*.al`, twelve files and
  12 007 lines of it, had never been type-checked, and enabling the checker there found four
  declarations it refuses — all four addressed in the same change.

## 0.2.2 — 2026-09-10
- **A `::` head that names nothing is now a compile error instead of a silently different call.**
  `zzz::aa()`, with no `zzz` declared anywhere, used to build at rc 0 and run the *root's own* `aa`:
  every resolver in the tree matches a qualified callee by its trailing segment alone, so the head
  was never read. That is a wrong answer to a typo — you name one thing and get another, with no
  diagnostic. **Newly rejected:** a call whose `::` head names none of a module (by path), a type
  used as an associated-function or variant namespace, a local alias to either, one `pub` re-export
  projection, or an intrinsic namespace (`atomic`, `volatile`). The verdict is one located
  `alatyr: check: no module, type, or alias named ...` on all four surfaces — `build`, `check`, and
  the WAT/AArch64/RISC-V emit paths — and it is reported at the *end* of the check, so it never
  depends on the order the modules were listed in. An `@extern` import (Modules §7) is an ordinary
  declaration and is not affected; neither is FFI. One consequence worth naming: for a manifest-less
  `alatyr build a.al b.al`, the first file is the package root and Tooling §4 excludes it from
  module-path scanning, so `a::something()` from `b.al` names nothing and is now refused too.

- **Two more ways to launder a brand through a struct field are refused.** A brand has a distinct
  nominal identity and every brand conversion is explicit (Types §4.2/§4.3); two *sibling* brands
  over one block do not convert into each other at all (§5.4). The refusal that landed earlier
  reached the annotated binding, the `=` re-assignment of a name, the call argument, the declared
  result, the early `return`, the binary operator, the struct-*literal* field and the brand
  constructor — but not a write into an already-built struct, and not a value read back out of one.
  So `s.x = b` compiled clean and ran, which made it the standing way around all of the above, and
  `fld : u64 = s.x` dropped the field's brand on the way out. **Newly rejected:** an implicit brand
  crossing at a struct-field store (`s.x = b`, sibling or cross-domain — a *raw* value there was
  already refused as a type mismatch) and at any sink fed by a direct branded field read
  (`fld : u64 = s.x`, `b : B = s.x`, `take_a(s.y)`, `a + s.y`). The explicit spellings are unchanged
  and still accepted: `s.x = A(u64(b))` and `u64(s.x)`. Same-brand stores and reads, widening, and
  Types §8.1 `@require` contracts are untouched. Nested place paths (`s.t.y = b`) and a field read
  through an index or pointer root remain open.
- **On aarch64, riscv64 and WASM, an `i64` local declared inside a block — and a local inferred from
  arithmetic over one — is now signed for arithmetic too, not just for its comparison.** Those three
  backends have no slot map to read a local's type from; they recover it by scanning the source, and
  the scan walked only the function body's TOP-LEVEL statement list. Two shapes therefore never
  resolved and both fell to the UNSIGNED default. `mut m : i64 = neg()` written inside an
  `if`/`while`/`loop`/`match` arm took the unsigned carry guard on `m + 1` while `m < hi` beside it
  kept the signed comparison, and at `m = -1` the two disagreed and the program died on the guard's
  trap. `d := m - 1` records no annotation at all, so `0 + d + p` trapped the same way — and `d / 2`,
  `d % 4` and `shr(d, 1)`, which select an instruction rather than a guard, ran to completion and
  returned the UNSIGNED answer: a clean build, a normal exit, a wrong number. Types §3.2 puts
  signedness in the operations — the operand's interpretation picks the intrinsic exactly as it does
  for `+` and `<` — and Concurrency §6.1 traps only an operation that overflows, which `-1 + 1` does
  not for `i64`. The scan now descends into every nested block for a native-width SIGNED annotation,
  and an un-annotated local bound from an arithmetic expression takes its operands' signedness when
  they prove it. Both refusals of the x86 repair above are inherited verbatim: a NARROW annotation
  is not adopted (it carries the §4 value model, recovered by a separate scan that is still flat),
  and a native UNSIGNED one is not either — that direction is #546's question. All four backends now
  agree on both shapes; x86_64's answer, which was already right, does not move a single emitted
  byte.
- **A signed local whose name is also bound, untyped, somewhere else in the same function no longer
  crashes the compiler's output on `k + 1`.** `:=` locals are function-scoped in this backend and
  the slot binder no-ops on a name it has already bound, so of two declarations of one name only the
  first reached the slot map — with the first binding's recorded type. When that first one was
  untyped (`mut k := 0`), a later `mut k : i64 = ...` lost its annotation, the signedness scan could
  not prove the counter signed, and its `+` took the UNSIGNED carry guard while `k < hi` beside it
  kept the SIGNED comparison. At `k = -1` the two disagreed — the compare read -1 and continued, the
  increment carried, and the program died on the guard's `ud2` with no diagnostic. Types §3.2 puts
  signedness in the operations, so the operand's own interpretation picks the add and the compare
  alike, and Concurrency §6.1 traps only an operation that OVERFLOWS: `-1 + 1` does not overflow
  `i64`. A rebinding whose annotation is a native-width SIGNED integer now fills a slot entry that
  recorded no type at all; a first binding's type is never overwritten, a narrow annotation is not
  adopted (it carries the §4 value model, which must not apply retroactively to the earlier scope),
  and a native UNSIGNED one is not adopted either — that direction would move a comparison off the
  signed default, which is #546's question and not this one. This is what removed the three
  `unchecked` bypasses 0.2.1 had to put on the `comptime for` unroll counters in the aarch64,
  riscv64 and WASM emitters: those three loops are the shape, and their compilers were dying on it.

## 0.2.1 — 2026-09-10

- **A written negative integer literal is now one literal, and the three silent wrong values that
  followed from it are gone.** The parser represented every unary minus as an `unchecked`
  subtraction from zero, so fifteen compiler predicates that ask "is this a numeric literal"
  answered *no* about `-129`. Three consequences, all of them silent: a literal below a signed
  type's lower bound was accepted and wrapped (`n : i8 = -129` and `i8(-129)` both ran to 127 on
  all four backends, where Types §9.1 requires a compile error); `mut G := -9` materialized 0 in
  `.data` on x86_64 and wasm and trapped on aarch64 and riscv64, while the same value written
  `0 - 9` was correct; and `comptime for i in -2..2` unrolled two iterations instead of four.
  `-<digits>` written with nothing between the minus and the digits is now a single literal
  carrying the negative value, and all three are fixed. **Newly rejected:** a negative literal
  outside its target type's range, in the annotation, constructor, module-binding, argument and
  `return` positions — including `n : u8 = -1`, since no negative value is representable in an
  unsigned type. `unchecked` still wraps, `-128`, `-32768`, `-2147483648` and `i64`'s minimum stay
  accepted, `-0` is the mathematical zero everywhere, and a negation whose operand is *not* a
  literal (`-v`, `- (5)`, `- -4`) is unchanged in both shape and value.
- **A range slice indexed directly, `xs[lo..hi][i]`, now reads the view's element on aarch64,
  riscv64 and WASM too.** Grammar §3.4 writes `postfix-expr ::= primary { postfix }` with both
  `"[" expr "]"` and the range form among the postfix ops, so this is one primary and two postfix
  steps and needs no intermediate binding — yet `v := xs[lo..hi]; v[i]`, the same access one
  binding later, was the only spelling those three backends lowered. Every arm of their index
  chains keys on a bare name, so a slice base matched none of them and the shape reached their
  fail-loud default: a program that compiled cleanly and then trapped. All three now compose the
  element address off the {ptr, len} their own slice-binding path already stores, bounds-checked
  against the view's runtime length, so the two spellings name the same byte. x86_64 (unchanged
  here) closed its half earlier. An index past the view's end still traps rather than reading the
  base array beyond `hi`, and `unchecked` still drops that check. Float-element, `[u8; N]`-packed,
  struct-element, array-parameter and array-global bases keep their existing fail-loud behaviour.
- **An element store through a nested field path is no longer discarded.** `outer.leaf.arr[i] = v`
  and deeper paths matched no assignment statement form — the recognizers demanded the `[`
  immediately after the FIRST field — so the line fell to the trailing-expression path and the store
  was emitted on none of the four backends, with exit 0 and no diagnostic; the write-permission and
  element-type rules never ran either. The parser now recognizes a field path of two or more owners
  ending in an indexed write and records the ordinary `IndexAssign` every backend already lowers.
  The single-owner `v.field[i] =` form keeps its existing path unchanged. Stores through an
  immutable owner are now refused with a located diagnostic.
- **A narrow signed `MIN / -1` now traps instead of answering an unrepresentable value.**
  `MIN / -1` is a member of the checked-overflow set at every signed width, but each backend's
  guard compared the dividend against the 64-bit `INT64_MIN` alone — a bound a narrow dividend can
  never reach. `(-128 : i8) / (-1 : i8)` therefore produced 128, a value outside `i8` living in an
  `i8` binding, identically on x86_64, aarch64, riscv64 and wasm. The guard now materializes the
  operand's own minimum (-128 / -32768 / -2147483648) and takes the family's direct inline trap.
  Native-width division emits exactly the bytes it did before, `%` is untouched (`MIN % -1` is 0 and
  representable), and `unchecked` keeps its target-specific hardware behaviour. Unary `-` on a
  minimum value still wraps silently at every width and is tracked separately.
- **Pointers inferred from a local address now retain the local's declared struct identity.**
  The bootstrap type carrier could erase both the `ptr` tag and its pointee name for
  `p := ptr(mut value)`, so a later `deref(p).inner.f = "text"` bypassed the leaf's
  `u64` compatibility check. Dedicated AST accessors now recover only the invariant pointer
  tag and a proven local-struct pointee; unsupported address expressions remain unknown.
  Correct deep integer and boolean stores continue to return 42.
- **Assignment type checking now follows every declared field in a pointer-rooted place.**
  A direct `deref(p).f` store was checked, but `deref(p).inner.f = "text"` still accepted
  a string at a `u64` leaf. The semantic check now mirrors the recursive field-place grammar
  from a proven `ptr([mut] Struct)` pointee and rejects the mismatch before lowering. Unknown
  pointees, indexes and slices remain poison-tolerant; correct integer and boolean stores still
  return 42.
- **Assignment type checking now follows a direct pointer-returning call into its field place.**
  The explicitly typed local form was checked, but `deref(make_ptr()).f = "text"` still accepted
  a string at a `u64` field. A uniquely resolved direct call's declared `ptr([mut] Struct)`
  result now feeds the same field-type compatibility check; indirect, ambiguous, unknown-pointee,
  and deeper pointer expressions retain their existing boundary. Correct integer and boolean
  stores through the call-produced pointer continue to return 42.
- **A wrong-typed value can no longer be stored through a field reached by an explicitly typed
  pointer.** Types §4.2/§4.3 and Memory §3.2 make assignment a typed value-to-place store, but
  `p : ptr(mut P) = ptr(s); deref(p).f = "text"` accepted a string at a `u64` field and stored
  its address. The semantic place check now resolves the declared pointee struct and field type,
  rejects the mismatch at the field with the existing diagnostic, and preserves correct integer
  and boolean stores. Inferred or unknown pointees and deeper pointer-derived paths remain separate
  residuals of #304.
- **A `bitcast` now decides a relational operator's signedness, so `bitcast(i64, x) < 0` is no longer
  constant-false and a guard written that way actually refuses.** Types §4.2 makes `bitcast` the
  reinterpret conversion — the same bits, with the target `T` deciding how they are read — and a
  relational operator is exactly the construct that reads it. The compiler consulted the operand's
  *declared* type instead: `unchecked bitcast(i64, off) < 0` over a `usize` `off` was lowered
  UNSIGNED and answered **false for every value of `off`**, identically on x86_64, aarch64, riscv64
  and wasm. That is not a wrong boolean, it is a silenced guard: every refusal predicate of the form
  "if this went negative, refuse" compiled to "never refuse", from a clean build with a normal exit.
  The cause was structural rather than a missed case — `src/parser.al` identity-erases a word-sized
  bare scalar `bitcast` target, so no `Expr::Bitcast` node reaches the four signedness predicates at
  all and there was nothing there for them to look through. The written target is now recovered from
  the source around the operand, once, in `lower_layout`, and all four backends ask their own
  unchanged unsignedness question about the result. The mirror direction works too: a `u64` target
  forces the unsigned reading where the declared type would have proven signed. Nothing else moves —
  a genuinely unsigned comparison across 2^63 keeps the unsigned condition, a `u64` target keeps it
  rather than acquiring a signed one, and emission over `src/` + `lib/` is byte-identical (#546).

- **A parameter, a local or a `comptime` binding named like a module constant now wins on x86_64
  too.** Declarations §5 makes scope lexical and block-structured and a function — its parameters and
  its body — an inner scope of the module, and §6.1 gives the inner name the win for the extent of
  that scope. On x86_64 it did not: the assignment lowering resolved a right-hand-side name to a
  module constant's value on the NAME alone, before it asked anything else about the statement, so
  `K := 3` at module level with `f := fn(K : f64)` called with 41.5 stored **3** — a clean compile,
  exit 0, no diagnostic. aarch64, riscv64 and wasm already answered the shadowing binding, so this is
  the rarer and more dangerous arrangement: the wrong column was the one the cross-target sweeps
  compare everything else against, which is why nothing caught it until a fix on the other three
  backends needed a shadow guard to avoid reproducing it. All four backends now answer the inner
  binding, for an annotated local, an unannotated bind and a `comptime` binding, from either a
  parameter or a local home. Declarations §7.2 is preserved in both directions: a declaration's own
  initializer (`K : u64 = K`) and a read placed before a later local of that name still mean the
  constant, because the guard asks about bindings declared BEFORE the statement rather than anywhere
  in the function. Nothing else moves — an unshadowed constant still resolves, including the float
  arrival the previous release had just made agree across backends, and all 8 076 tracked
  (fixture x backend) artifacts are byte-identical. A shadowed `str`, struct, array or enum constant
  is deliberately untouched and stays as it is today (#598), as is a shadowed const-STRUCT-FIELD
  base, which answers the constant on all four backends rather than only on x86_64 (#597).
- **An integer literal that does not fit its target type is now refused through the conversion
  constructor `T(v)` too, not only through an annotation.** Types §9.1 makes an integer literal's
  type "inferred from context" and its representability in that type "checked at compile time — a
  literal outside the target type's range is a compile error (I11), never a silent wrap", and §9.2
  names `T(v)` as one of the two forms that *refine* a literal's type. Only the annotation form was
  checked: `n : u8 = 300` was refused, while `n : u8 = u8(300)`, `n := u8(300)` and `N(300)` for
  `N := brand(u8)` compiled clean on all four backends and **ran to 44** — the literal wrapped into
  the byte — and `N(1000)` ran to 232. Refused now wherever the constructor is written: a binding
  with or without an annotation, a module-level binding, a `return` or tail value, a call argument, a
  struct-literal field, an array element, an operand of an operator, and nested inside another
  constructor; the diagnostic is the same located `type mismatch` the annotation form already gave.
  **This newly rejects programs the specification declares invalid**, so by this file's versioning
  policy it is a defect fixed and not a break, and the spelling that keeps the old behaviour is the
  one §4.2 already prescribes: `unchecked u8(300)` still truncates (CG-7). Three things are
  deliberately untouched: a representable literal (`u8(255)`, `i8(-1)`, and the largest `u64`), a
  **non-literal** operand — `u8(x)` for a run-time `x` is §4.2's checked-narrow case, whose value is
  not a compile-time fact and which still truncates — and the neighbouring constructors `char(n)`
  (whose own §8.1 `@convert` guard is a separate gap) and `f64(n)`. A written NEGATIVE literal below a
  signed type's bound (`i8(-129)`, and `n : i8 = -129` alike) is still accepted and still wraps: the
  parser represents it as an `unchecked` subtraction rather than a literal, so both spellings share
  that hole and neither path is worse than the other. Emission is unchanged for every program that
  still compiles: this is a `check`-stage rule, and all 2 019 pre-existing tracked fixtures produce
  byte-identical exit statuses, byte-identical diagnostics and byte-identical GAS. Three of them had
  to be rewritten first, and that is worth stating plainly: `conv_narrow`, `conv_signed` and
  `int_narrow_conv` are §8 backend-breadth rows that asserted **42** for `u8(810)`, `i8(200) + 98`,
  `u16(70000)` and `u32(4294967338)` — the silent wrap itself, frozen into the corpus oracle as
  expected behaviour. Their subject (that a narrowing conversion exists and wraps on every backend) is
  legitimate and is preserved exactly: each operand is now a value in the next wider type
  (`u8(u16(810))`, `i8(u8(200))`), every literal is representable in its own target type, the emitted
  narrowing instruction is unchanged (one movzbq/uxtb/andi/i64.and; three movsbq/sxtb/slli+srai and one
  i64.extend8_s), and all three still run to 42 on all four backends. The refused spellings are not
  lost: they become `reject_conv_narrow_literal`, `reject_conv_signed_literal` and
  `reject_int_narrow_conv_literal`, each asserted on the build path and the three emit-to-stdout
  surfaces.

- **A `brand` now carries the identity Types §5.4 gives it: a sibling brand, the raw type it brands
  and a brand over another block no longer convert into it implicitly.** §5.4 makes branding "the
  primitive that grants a distinct nominal identity over a shared layout", §4.2 classes every brand
  crossing as the constructor form `T(v)`, "always explicit", §4.3 makes **widen** the only implicit
  conversion class, and §5.4 adds that two *sibling* brands over one block do not convert into each
  other at all — "Sibling interpretations are not each other's underlying type; only the block they
  share is." The compiler enforced none of it: `Meters` and `Seconds` were interchangeable, a bare
  `u64` passed for either, and even a `brand(u8)` was accepted where a `brand(u64)` was declared.
  Refused now at every value sink the checker reaches — an annotated binding, a `=` re-assignment, a
  direct or UFCS call argument, a declared result, an early `return`, a binary operator (an
  `if`-expression's condition included), a struct-literal field, and a brand constructor handed
  another brand — with a diagnostic of its own that names the remedy: write `A(v)` / `u64(a)`, or for
  a sibling route through the shared block as `A(u64(b))`. **This newly rejects programs the
  specification declares invalid**, so by this file's versioning policy it is a defect fixed and not a
  break; code that stops compiling was relying on the check being absent, and the explicit spelling
  it needs exists for every class. Nothing else moves: widen stays implicit, the same brand stays
  self-consistent, a Types §8.1 `@require(pred) U` validity contract keeps its own (currently
  unenforced) identity rather than acquiring brand rules, and an integer literal meeting its own brand
  annotation is untouched — §9.1/§9.2 make an annotation one of the two forms that *give* a literal
  its type. Emission is unchanged for every program that still compiles: this is a `check`-stage rule,
  and all 2 014 tracked fixtures produce byte-identical diagnostics and byte-identical GAS. Five
  sinks are still not reached — a module-level value declaration, an array-literal element, an
  enum-variant payload, a struct-field store, and the brand-to-raw direction through a field read —
  and `test/accept_brand_unrefused_sinks.al` records each with its reason so the gap cannot be
  mistaken for coverage.

- **A non-`pub` declaration is now refused for its BARE spelling too, not only its qualified one.**
  Modules §3 line 73 defines visibility as who may *name* a declaration, and lines 80-85/90-92 put an
  unrelated module outside a non-`pub` declaration in every spelling; the compiler applied the test
  only in the qualified arm of its resolver, so one declaration answered two different ways depending
  on nothing but how the caller wrote its name. Measured: from an external package,
  `base::str::char_byte(cur, 0)` was refused while bare `char_byte(cur, 0)` built and ran. Three
  spellings are affected — a bare CALL, a bare TYPE head, and a private function used as a VALUE
  (`f := secret; f()`), which had no visibility test at all. Everything §3 makes legal is unchanged: a
  `pub` name stays reachable bare (Stdlib §1 injects the base prelude unqualified), a module still
  names its own private helpers, a descendant still names its ancestors' (§3:80-85), and a name a
  parse-time desugar synthesized — `@alloc`'s `alloc_into`, `defer`, the cloned `__hoflam` closure —
  is exempt, because nobody named it. Emission is unchanged: this is a `check`-stage rule, and a
  program that compiled before compiles to the same bytes.

- **A non-exhaustive `match` is now refused whatever the scrutinee looks like, and whatever order a
  package's modules sort in.** Control Flow §5.1 requires every `match` to cover every variant or
  carry a `_` default, and calls a non-exhaustive one a compile error. The compiler enforced that for
  exactly ONE scrutinee spelling — a bare identifier naming a local whose annotated type resolved to
  an enum — and silently accepted every other. Measured over one three-variant enum with only the
  scrutinee's spelling varied: a by-value parameter and an annotated local were refused, while an
  inferred `c := C.R` binding, `deref(p)` through a `ptr(C)`, a struct field read and a call result
  all compiled. Exhaustiveness is now decided from the scrutinee's TYPE however that type was
  obtained, so all six are refused, with the diagnostic located on the scrutinee. A second, unrelated
  half: the enum-declaration lookup walked only the name-resolution prefix, so the identical
  two-module program was refused when the enum's file sorted first and accepted when it sorted last;
  the verdict no longer depends on a file name. **This newly rejects programs the specification
  declares invalid** — a defect fixed, not a break, in the sense this file's versioning policy spells
  out: code that stops compiling for this reason was relying on the check being absent, and the fix
  is to cover the missing variant or write the `_` the specification already allows. A `match` with a
  `_` default, one that covers every variant, and OR-pattern groups are all accepted exactly as
  before, and where the scrutinee's type genuinely cannot be resolved the check still fails open.
  The compiler's own sources needed four `match deref(e)` sites over `ast::Expr` completed to keep
  building; nothing a user of the toolchain can observe changed about what it emits.

- **In a manifest-less invocation of two or more files, the first listed file is now the package's
  root module instead of a sibling of the others.** Tooling §4 makes that file the synthesized
  package's root and excludes it from module-path scanning, "so it is not also a module by its own
  stem"; the compiler named it by its stem anyway. Two things follow. Its declarations now emit
  **unprefixed** linker symbols (Modules §6.1) — `alatyr build a.al b.al` writes `main` and `aa`
  where it used to write `a__main` and `a__aa`, while the other listed files keep their
  `<stem>__<name>` form. And its stem is no longer a module path: `a::aa` used to select the root's
  own declaration, and used to be refused with the Modules §3 visibility verdict when that
  declaration was not `pub`; it is now treated exactly like a module head that names nothing. The
  artifact base (TOOL-11) is unchanged — still the first file's stem — and a build with a manifest,
  where the root comes from the manifest, is byte-identical. A bare list of a **single** file is not
  yet covered and keeps its stem-named module.

- **`unchecked` in front of an integer constant no longer defeats the integer-to-float conversion.**
  `x : f64 = unchecked 3` compiled cleanly, emitted no diagnostic, and read back `0` on all four
  backends — the integer bits were stored unchanged and reinterpreted as a denormal — while the plain
  `x : f64 = 3` was correct. `unchecked e` is a verification **mode** (Grammar §3.7, CG-7): inside its
  scope the checked-guard family is dropped and, as an expression, it yields the inner value, so it can
  never change the type or the value of what it wraps. The predicate that decides the TYP-13 conversion
  exists in four independent copies, one per backend, and every one of them matched `Expr::Num` and
  `Expr::Bin` only; `Expr::Unchecked` is a distinct node, so all four answered "not an integer
  constant". Each now unwraps it. Covered at both widths, for the bare literal and for a folded
  `+`/`-`/`*` tree, for a negative value and for nested grants. The grant itself is unchanged —
  `unchecked` arithmetic still wraps and un-`unchecked` arithmetic still traps — and emission for every
  other shape is byte-identical, measured by artifact hash over all 1 980 tracked corpus sources on all
  four backends.

- **A module constant or a const-struct field initializing a float local is now converted to the
  floating value on aarch64, riscv64 and wasm too, not only on x86_64.** `K := 3` with
  `a : f64 = K`, and `C := S(k = 3)` with `a : f64 = C.k`, compiled cleanly, emitted no diagnostic and
  answered **3 on x86_64 and 0 on the other three backends** — the integer bits were stored unchanged
  and read back as a denormal. Types §9.1 accepts an integer literal in a floating-point context when
  the value is exactly representable, and a constant the compiler itself resolves to that literal is
  the same initializer, so the four backends must not disagree about its value. The cause was
  structural rather than a missed case: the x86_64 lower normalizes the assignment's right-hand side
  through its module-constant resolver before it asks the conversion question, so its predicate saw an
  already-resolved integer literal, while the three other emitters never had that resolution step at
  all — they were an unmeasured column, not a correct one. All three now resolve exactly the one level
  x86_64 resolves and then ask their own unchanged predicate, so a `mut` global, a deeper field chain,
  an arithmetic tree over a constant, and an integer-annotated local keep the path they already took.
  Covered at both `f32` and `f64`. A name shadowed by a parameter, a local or a match binding is
  deliberately left alone, because there the expression does not denote the constant. Emission for
  every other shape is byte-identical, measured by artifact hash over all 2 014 tracked corpus sources
  on all four backends.

- **`checked_mul` / `overflowing_mul` / `saturating_mul` no longer report overflow for every non-zero
  left operand on a target with no high-half-of-product intrinsic.** The `u64` and `i64` members of
  the overflow-policy family read the product's high word out of `mut hi := a` followed by three
  `comptime if target.arch == Arch.{x86_64,aarch64,riscv64}` arms naming `mulhiq`/`umulh`/`mulhu`
  (and their signed twins). `Arch` names no wasm variant — Manifest §3.2 and Assembly §10 enumerate
  six machines and WASM is an additive backend (FND-6) — so on the wat emitter every arm folds false,
  `hi` kept the value of `a`, and `checked_mul(7, 6)` answered `None`: a clean compile with the wrong
  answer, on the one target where the library was reachable at all. The six bodies now carry a
  portable division-based fall-through under the complementary predicate, so a target that names no
  high-half intrinsic computes the same answer the three intrinsic arms do, including at i64 MIN and
  for the `MIN * -1` product that does not fit. x86_64, aarch64 and riscv64 emission is byte-identical.

- **A field read through `deref(ptr(x))` on a by-reference `in out` struct parameter now answers the
  field instead of `0`.** `deref(ptr(x)).b`, where `x` is an `in out` struct parameter, compiled
  cleanly, emitted no diagnostic and produced a literal zero, so in an arithmetic context the answer
  simply came out short — `40 + deref(ptr(x)).b` returned 40 where 101 was due. The emitter's scalar
  field case reaches a pointee read through five span resolvers that each peel a different inner node
  (a `Var`, a nested `Deref`, a `Call`, a `Field`, an `Index`); `Field(Deref(AddrOf(Var)))` is none of
  them, so no arm claimed the read and it fell through to the placeholder `movq $0, %rax`. Memory §4.3
  makes `ptr(x)` the address of the place `x`, so `deref(ptr(x))` **is** the place `x` and the read is
  the ordinary `x.f`. The `AddrOf` is now peeled and the read routed onto the pointee arm an `ek = 7`
  pointer local already uses, guarded on the single slot shape whose word really is a pointer to the
  caller's struct — a by-reference struct parameter — so it emits the same instruction pair the two
  working neighbours already emit: the direct `x.f` read on that parameter, and `deref(q).f` through a
  `ptr(T)` callee. Both the word tier (all-`u64` fields) and the standard byte tier (mixed `u32`/`u16`/
  `u64` widths, a sized load) are covered. The discriminator was the by-reference parameter root, not
  the `deref(ptr(...))` spelling. The non-x86 backends fail loud on this read and are unchanged
  (aarch64 133, riscv64 133, wasm 134, before and after); with the input tree held fixed in both
  directions the x86_64 emission of the compiler's own build is byte-identical.
- **A qualified call to an overloaded `base::` declaration no longer runs the last-declared overload's
  body on aarch64, riscv64 and wasm.** The three module-unaware backends resolve a `mod::fn` callee
  through `driver::d_qual_target`, which matched by (module, tail NAME) alone and kept the LAST hit.
  `base::num` declares each overflow-policy family eight times, in the order u8 u16 u32 u64 i8 i16 i32
  i64, so every `u64` call bound to the **i64** body: `base::num::checked_sub(1u64, 2u64)` answered
  `Some(-1)` where `None` was due, and `saturating_sub(1u64, 2u64)` answered 18446744073709551615
  where 0 was due — a clean compile, a clean run and a signed answer for an unsigned call. That
  resolution now picks the member whose PARAMETER signature matches the call's arguments, the way
  x86_64's own per-signature machinery already does; an argument's type is read from the enclosing
  function's parameter list or from an annotated local, and an argument whose type cannot be read
  matches any parameter. A callee with one declaration — every callee in `src/` and `lib/` outside
  these families — resolves to the same decl as before, so emission is byte-identical for it, and
  x86_64 never runs this code at all.
  Because both members of one name can now be reached in one program, the wat emitter labels a
  driver-disambiguated overload set by the decl's parameter signature (`$saturating_sub__u64_u64` vs
  `$saturating_sub__i64_i64`), taking the suffix at the definition and at the rewritten call site from
  the SAME `Decl`, so the two cannot drift. aarch64 and riscv64 still label a definition with no
  signature, so such a set keeps dropping the injected closure there and traps LOUD (exit 133) where
  the parent answered wrongly — #475's remaining half. A set reached by a BARE call registers nothing
  and is unchanged: its call site carries no declaration identity to name.

- **An integer-to-pointer `bitcast` now lowers on aarch64 and riscv64 instead of trapping.**
  `bitcast(ptr([mut] T), n)` had no lowering on either backend: every preserved pointer target
  answered with an anonymous fail-loud stub (`brk #0 // unsupported bitcast`,
  `ebreak # unsupported bitcast`), so a program x86_64 runs to completion stopped at a SIGTRAP —
  exit 133 under qemu — on those two. A pointer value is one machine word and Types §4.4 makes a
  bitcast the identity on the bits, so the node lowers to exactly its inner value, which is what the
  x86_64 lower has always emitted. Both preserved pointer shapes are covered: a sub-word pointee
  (`ptr(mut bits8)`, the arena-handle idiom) and a pointer-to-user-type pointee (`ptr(mut Node)`),
  in every spelling the grammar admits — `ptr(u8)`, `ptr( mut u8 )` and `ptr (mut u8)` all take the
  same path. A `deref` LOAD through such a pointer now also moves the pointee width rather than a
  full word, so a one-byte read reads one byte instead of the seven bytes after it. Two shapes stay
  fail-loud and are now **located** rather than anonymous: a `bitcast` to a bare user aggregate name
  (not a single machine word — the stub names the construct and the target type), and a `deref`
  STORE through a sub-word pointer (a narrow store would expose these backends' non-conforming
  `@repr(T)` enum tag image, which is a separate gap). x86_64 and wasm are unchanged; with the input
  tree held fixed the x86_64 emission of the compiler's own build is byte-identical.

- **The base prelude tier is now reachable by its qualified specification spelling from outside a
  package: 203 specification-enumerated declarations in `lib/base/` carry a `pub` marker.** Modules
  §3 lines 90-92 make the `pub` chain to the root the **only** way anything leaves a package — "a
  library's public API is exactly the `pub`-chain-to-root-reachable surface" — and Stdlib §1 / §7.1
  require the base tier to be reachable, unqualified, from any program. The Stdlib appendix §8.6
  makes every definition it lists **required v1 content**. The tree satisfied none of that for the
  base tier: `lib/base/num.al` had 146 declarations and **zero** markers, and across `lib/base/`
  227 declarations were unmarked. So `base::num::wrapping_add(a, 2)`, `base::alloc::arena_over(…)`,
  `base::cmp::eq(…)`, `base::derive::eq(…)`, `base::assert::assert(…)`, `base::process::exit(…)`
  and the `base::u128::u128` operator surface were each refused with a located `check` diagnostic
  for an ordinary user package, and the same operations were reachable in their bare spelling only
  through an unrelated visibility hole. This is a conformance fix, not a new API: the overflow
  family is fixed by rule (appendix §4.3 plus Concurrency §6.3/§8.5 — four policy prefixes over the
  checked-overflow operations over the integer interpretations) and the tree's 96 functions are a
  strict **subset** of what that rule requires, while everything named in a §3.1-§3.6 / §4.2 / §5.1
  / §5.2.1 code block is enumerated literally, one identifier per line.
  Nothing else became reachable. The 21 genuinely internal helpers stay private — `sys_exit_group`,
  `char_byte`, `is_ascii_ws`, `split_byte`, `split_piece`, `sift_down`, `sift_down_by`, `bytes_eq`,
  `slice_eq`, `slice_cmp`, `hash_bytes`, `str_hash`, and the whole `Buf`/`buf_*` set — and so does
  `alloc_into`, because Modules §3 line 73 scopes visibility to who may **name** a declaration and
  no user source names it: the `@alloc(a) x := init` desugar synthesizes that callee span, and the
  appendix defines no `alloc_into` identifier. `to_char` stays private as the unnamed `@convert`
  behind §3.2's `char(n)`.
  **No emitted byte moves.** Visibility is distinct from linker-symbol emission (Modules §3:73-76,
  and §6.4's table makes the `pub`-chain API "not exported" for `kind = executable`). The two
  emission-affecting readers of the `pub` predicate are `library_api_root`, which excludes the
  `base__`/`alloc__`/`std__` tier modules outright, and `mangled_symbol_is_global`, which is
  unconditionally true for an executable and for a library artifact can only mark a tier symbol the
  artifact already contains — and no `base__` symbol reaches the GAS of any library-kind fixture in
  the corpus. The compiler reproduces itself byte-for-byte.

- **A diagnostic whose offending expression came from a parse-time desugar now names the construct
  the programmer wrote, instead of killing the compiler with no output at all.** `defer f(x)`,
  `@alloc(A) x := init` and a capturing higher-order call are rewritten during parsing into calls to
  names no source file contains (`__defer`, `alloc_into`, `__hoflam<fnpos>`), and the span those
  synthesized callees carry is not a source offset: it is the AST-arena address of the written name,
  rebased modularly so that `(src + s)` recovers the **name**, which is the only thing it is for.
  Every consumer that instead read `s` as a **position inside the source** was therefore reading
  outside the buffer — and the first of them was not a renderer but the diagnostic channel's own span
  encode, `s * 4`, which overflowed on the checked multiply and executed `ud2`. The result for a user
  was the worst possible shape a compiler can take: `defer g(u)` where `u` is not yet assigned, a
  program the compiler had correctly decided to refuse, killed `alatyr` with **SIGILL, exit 132 and
  not one byte on stderr**, on `check`, on `-o`, and on all three emit surfaces. The refusal itself
  was right; the compiler simply could not say it. All three producers behaved identically, so the
  same silence covered a `defer`, an `@alloc` and a closure capture through `map`. Locations are now
  classified against the published source-buffer extent before they are encoded or rendered, and a
  synthesized one is re-attributed to the **surface construct** that produced the desugar: the
  arguments of a desugared call are the user's own expressions, so the line named is the line of the
  `defer`, of the `@alloc`, or of the call that captured — the same line the identical refusal already
  named when no desugar was involved. Nothing about an ordinary diagnostic changes: of the 7 816
  per-backend corpus rows, **not one** moves. Two markers have no argument to borrow (the
  `defer { … }` chain's `__deferblk`/`__deferblkend`) and decline to claim a line instead; no
  diagnostic reaches either today.

- **On the wasm backend, a discarded expression statement's value no longer becomes the enclosing
  function's result.** Declarations §5 makes a statement's value discarded — that is what
  distinguishes it from the function's trailing expression — and the parser already models the
  distinction: a fn body is a statement list plus an OPTIONAL trailing expression, so
  `{ q : u64 = 7  q + 1  42 }` is the list `[q := 7, ExprStmt(q + 1)]` plus the tail `42`. The WAT
  emitter asked a weaker question. It marked the body's statement list "tail-valued" whenever the
  function was non-void with no top-level `return`, and on that flag it turns a **trailing**
  expression statement into `(return …)`; since the trailing statement is the last one in the list
  whether or not a tail expression follows it, the module read
  `(return (i64.add (local.get 0) (i64.const 1))) (i64.const 42)` and the declared result was dead
  code. A clean compile, a clean `wat2wasm`, a clean run, and the wrong answer: the reproducer
  exited **8** under `wasmtime` where x86_64, aarch64 and riscv64 all exited **42**. The same flag
  reached a trailing statement `match` as well, so `match p { A => { 5 } B => { 6 } }` followed by
  `43` answered 5 or 6, and a `return` nested inside an `if` did not clear the flag either (wasm 8
  against the other three backends' 40). The explicit-`return` spelling was already right, because a
  top-level `return` cleared the flag by another route. The three native backends never needed a
  flag: they emit the statements — letting a statement's value land in the result register — and then
  emit the trailing expression over it, reading `ex_is_no_tail(Decl.value)` to know whether there is
  one. WASM has to say `drop` instead, and it already knew how; `exprstmt_needs_drop` and the
  `(drop)` arm were present and simply lost to the tail-value arm. The flag now carries the same
  fact the other three read. The value is dropped, not skipped: an expression statement with a side
  effect still executes, which a fixture proves by reading the module global two discarded calls
  mutate. x86_64, aarch64 and riscv64 emission is byte-identical — all 1 954 tracked `test/*.al`
  sources emitted with both compilers, input tree held fixed, gave 1 954 identical digests per
  backend and no diffs. Twenty-one existing corpus sources change their WAT, all of them the same
  shape (a trailing statement before a tail, such as `naked_add`'s `movq  addq  ret()`), and all
  twenty-one still record the same wasm verdict, since they trap on wasm for unrelated reasons and
  the manifest normalizes the backtrace offsets the emission shift moves.

- **`.len` and `.ptr` read through a `ptr([T])` answer the slice's length and pointer, not the run's
  second element.** Types §7 makes a `[T]` binding the two-word `{ptr, len}` view itself — "the view
  *is* the value", the same pair a `str` is — and Memory §4.3 makes `ptr(x)` the address of that
  place, so `deref(ptr(v))` is `v`. Instead every read through the pointer answered **element 1 of the
  underlying run**: with `xs := [7, 3, 9, 11, 13]` and `v := xs[0..4]`, `deref(ptr(v)).len` gave **3**
  where **4** was due, on a program that compiled cleanly and exited normally. All five spellings the
  language offers were affected — a `ptr([T])` parameter, a pointer local spelled inferred
  (`q := ptr(v)`), annotated (`q : ptr([u64]) = ptr(v)`) or bitcast, and the bound form
  (`ss := deref(q)` then `ss.len`) — and one of them had been answering **0** until the previous
  release aligned it with the others, so the wrong answer went from obvious garbage to a
  plausible-looking number. The cause: a slice view local's frame words hold its own pair (pointer at
  the slot, length at the next higher address, exactly as a `str` local's do), but the slot is flagged
  by-reference to mean "index *through* word 0", and the address-of path read that flag as "this slot
  holds a pointer to the whole value" — so `ptr(v)` handed back the **array base** and the read's
  `+8` landed on element 1. The `str` dual of the same shape was already correct, which is why this
  one went unnoticed. Both the address-of path and the inferred-pointer-local recognizer now ask the
  one predicate that already knows which locals carry their own pair, so a by-reference aggregate
  parameter — whose slot really does hold a pointer to the caller's value — keeps the load it had.
  The **bound** spelling needed a second answer: reserving two words is not the same as reserving the
  right two words. `ss := deref(q)` reserved every view pointee as a `str` — two words that are
  indexed by BYTE — because the binder was asked only "is the pointee the two-word pair", which is
  true of `str` and `[T]` alike. A `[T]` bound that way had a correct `.len` and answered byte 1 of
  element 0 for `ss[1]`, so `ss[1]` gave **0** where **20** was due; the same read was refused at
  compile time on one spelling and segfaulted on the other two only because the address was also
  wrong, which means fixing the address alone would have converted a refusal and a crash into a
  silent zero. The binding now reserves an element-indexed slice view carrying the source view's own
  stride, so `ss[i]`, `ss.len` and `for x in ss` all read the pointee, and a `str` pointee keeps its
  byte-indexed binding untouched. x86_64 only: aarch64, riscv64 and wasm fail loud on a view read
  through a pointer, before and after, rather than returning a wrong value. No emitted byte of the
  compiler's own build moves — the new paths are reached by zero expressions in `src/` and `lib/`,
  and by zero of the existing test programs.

- **The `checked_*` overflow-policy operations are reachable at all, and the whole family is
  reachable from a package build.** Concurrency §6.3 gives four explicit overflow-policy families —
  `wrapping_*`, `saturating_*`, `checked_*` (→ `Option(T)`) and `overflowing_*` (→ `(T, bool)`) — and
  says they are "available **everywhere** (no grant)", which §8.5 repeats and the stdlib appendix
  §4.3 makes required v1 content. `lib/base/num.al` has defined all 24 `checked_*` functions since
  the import; nothing could name them. The prelude that carries `num.al` is pulled by a literal
  textual scan of the source bytes, and the trigger listed `wrapping_`, `saturating_` and
  `overflowing_` while the comment printed directly beside it named `checked_` as the fourth. A
  program whose only prelude need was `checked_*` therefore got no base prelude at all and was
  refused with `check: unbound name` — a program the specification calls valid. It looked healthy
  only because `checked_*` returns `Option(T)`: a source that also wrote that type out satisfied the
  **neighbouring** trigger, so `o : Option(u64) = checked_add(a, 1)` answered 42 while the
  byte-identical program with `b := checked_add(a, 1)` was rejected. One word of unrelated source
  text decided whether the program compiled, which is the same property issue #393 evidences from
  the other end — a formatter or an unrelated edit that removed that word could silently flip a
  working program into a rejection. Separately, the entire trigger was gated to single-file
  compilation, so in a **package** build none of the four prefixes resolved: bare `wrapping_add` in
  `src/main.al` answered `check: unbound name` too, and so did the spelling with the result type
  written out. Both are fixed: the fourth prefix joins the list, and the overflow trigger no longer
  asks whether the build is a package, because §6.3's "everywhere" includes a package module. The
  narrower single-file gate stays on the triggers next to it, which are about declarations
  (`Option`, `Slice :=`, `uint :=`, `struct`/`enum`) that a manifest build already owns. The change
  is confined to that one trigger and costs nothing measurable: no source in `src/` carries any of
  the four prefixes at a token boundary — every occurrence is inside a comment, inside a string
  literal, or in the interior of a longer identifier such as `unchecked_mode` — so the compiler's own
  build emits byte-identical assembly, and re-deriving all 7 816 existing corpus rows across all four
  backends with the fix in place reproduced the oracle byte-for-byte, with zero rows changed. The
  prefix match stays open-ended, so an identifier that merely *starts* with one of the four names
  (`checked_total`) still over-triggers and injects a prelude it never calls, which dead-code
  elimination drops; that was already true of the three prefixes it joins, and an over-trigger costs
  a prelude while an under-trigger refuses a valid program. x86_64 answers 42 for every shape; the
  non-x86 surfaces trap loudly (aarch64/riscv64 133, wasm 134) on this library exactly as they
  already did for `test/overflow_policy.al`, and the qualified `base::num::wrapping_add` spelling is
  still refused for a different reason — the missing `pub` markers on the base tier, which is its own
  unit.

- **A comparison whose operand is a struct literal or a payload-carrying variant construction now
  compares componentwise, instead of comparing both operands as the constant zero.** Stdlib §2.6
  defines `eq(in a : T, in b : T) -> bool` with "default = componentwise field equality" derived
  structurally over `typeinfo(T)`, and Comptime §5.5 gives the enum body normatively: the same
  variant compares the whole payload by recursing with the operator, a different variant is not
  equal. The prelude's derive was already a faithful transcription of that; what declined was the one
  gate that decides whether a bare `==` reaches it. That gate classified an operand by reading its
  **frame slot**, so it answered only for a plain variable — and a constructor expression has no
  slot. The operand then fell through to the scalar comparison, where a multi-word aggregate in a
  scalar value position materializes as the **constant zero**, and the emitted code for
  `P(x = 5, y = 7) == P(x = 5, y = 9)` was literally `pushq $0` / `movq $0, %rbx` / `cmpq` / `sete`.
  Both directions were wrong, on structs, `Option` and payload enums alike, on programs that compiled
  cleanly and exited normally: `Option.Some(1) == Option.Some(2)` answered **true**,
  `Option.None == Option.Some(5)` answered **true**, `P(5,7) == P(5,9)` answered **true**, while
  `o == Option.Some(1)` and `p == P(x = 5, y = 7)` answered **false** for an `o` and a `p` bound to
  exactly those values. Two shapes were right only by coincidence — two equal literals compared their
  two zeros — and they now answer through the derive rather than by accident. Ordering was affected
  identically and did not even reach its own refusal: `p < P(x = 5, y = 9)` answered "not less".
  `Option` is the most-used enum in the language, which is what makes this the worst member of the
  class; a discriminant-only enum was never affected, because a payload-free variant materializes its
  discriminant correctly, and that is why the common case looked healthy. Two shapes that cannot be
  answered correctly yet become **located rejects** rather than answers: ordering over a
  payload-carrying enum (the derive's `lt` enum arm has no emit, the same refusal two enum locals
  already got) and a comparison between two **different** aggregate types (the derive is
  monomorphized on one type). x86_64 only: aarch64 and riscv64 fail loud on every shape here before
  and after, and wasm still answers two of them wrongly by comparing two freshly allocated scratch
  blocks' addresses — a separate defect, tracked on its own, and deliberately not recorded as
  expected by any gate row. No emitted byte of the compiler's own build moves: the routing is reached
  by **zero** expressions in `src/` and `lib/`, and of the 1 589 existing test programs exactly one
  changes emission (a struct's enum field bound to a local, compared against a nullary variant, which
  keeps its answer and now gets it through the derive).
- **`str_at` is published, and its first parameter is the address as a `usize` the specification
  writes.** Stdlib appendix §3.6 enumerates five `str` operations, and §8.2 items 2 and 6 make the
  enumerated set required v1 content; Modules §3 fixes a library's public API as exactly the
  `pub`-chain-to-root-reachable surface. Four of the five carried the marker. `str_at` did not, so
  `base::str::str_at(p, n)` — the raw inverse of `bytes`, a `str` view over `n` bytes at an address —
  was refused from any module that is not a descendant of `base::str` (`check: invalid`, exit 1),
  even though the bare and UFCS spellings resolved: the unqualified arm applies no visibility test
  (#403), which is a separate defect and not the surface being published. The declaration also read
  `fn(p : ptr(u8), n : usize)` while §3.6 writes `str_at(in p : usize, in n : usize) -> str` and its
  prose fixes the one-step `usize → ptr(u8) → [u8] → str` chain; the `usize` is the point of the
  design, because fabricating a pointer from an integer needs an `unchecked` grant (Memory §4.5) and
  §3.6 puts that grant inside this one function instead of at every call site — the module's own doc
  comment already described it that way. Both are corrected together, since publishing the old
  signature would have published the divergence. `in` is the default direction, so it adds nothing.
  Semantics, representation and every other `str` operation are untouched, and nothing is emitted
  differently — the seed's own 1 205 559-line GAS output is byte-identical across the change, and so
  are the two seed-built compilers.
- Not one of the tree's `str_at` callers needed editing, and the reason is a **documented
  compatibility rule**, not a missing check. `src/sema.al` does compare a call argument against the
  declared parameter type — the CALL-ARG conformance block at `:5781`–`:5800` (`agg_scalar_bad`,
  `call_arg_lit_incompatible`, and `expr_call_result_ty` against `callee_param_ty`) — and it does
  reject: a struct passed to a same-file `fn(p : usize)` is `check: type mismatch`, measured. What
  licenses an address in either spelling is `tag_compat` (`src/sema.al:224`–`:231`), which makes
  int(1) and pointer(5) compatible in **both** directions, with the rationale spelled out at
  `:216`–`:223`: the self-host models an AST or allocator handle as a bare `usize` in some signatures
  and a typed `ptr(T)` in others and flows one into the other freely, and the lower already lowers
  that seam identically (MEM-7/8, I11, D-usize→ptr). Measured in the position where the check does
  fire: `ptr(u8)` into a `usize` parameter is accepted, `usize` into a `ptr(u8)` parameter is
  accepted, and a struct in the same position is rejected. So both signatures accept both spellings
  of the address, and the nine `str_at(x.ptr, …)` callers keep working by rule rather than by
  accident — there is no migration owed in either direction, and this change is not a compatibility
  gamble. For scale: of the 2 897 `str_at(` call sites in `src/` and `lib/`, 2 255 spell the first
  argument `str_at((src + <off>), n)`, and `src : ptr(u8)` is declared 1 821 times in `src/` against
  `src : usize` exactly once (`src/parser.al:580`) — the tree writes that address both ways, which is
  precisely the seam `tag_compat` exists to model.

- **An undeclared name used as an operand inside an `if` or `while` condition is refused, instead of
  choosing a branch by a garbage read.** Declarations §5 makes scope lexical and block-structured — a
  name is visible in the scope where it is declared and in all nested scopes — and §7.2 makes a local
  visible only from its point of declaration onward, so a name declared in a sibling function, or
  nowhere at all, is visible in neither. The compiler already said exactly that (`check: unbound
  name`) in binding position, in `return` position, in tail position, and for a bare name that is the
  *whole* condition. Only the **operands inside a condition** slipped through, and the consequence was
  not a stable `false`: `if vv.ek == 4 { … }` took the `return` branch when a same-named local existed
  in a sibling function (exit 62) and fell through when no `vv` existed anywhere (exit 73) — two
  spellings of one ill-formed program choosing *opposite* branches off whatever frame word the
  position resolved to. `while vv < 3 { … }` entered the loop. The statement-position name walk
  answered "clean" for every binary node, and the `while` condition ran no name walk at all, which is
  why even a bare undeclared name as a whole `while` condition was accepted; a discarded `vv + 1`
  expression statement was accepted for the same reason. All of those are now the located refusal the
  neighbouring positions already produced, identically on x86_64, aarch64, riscv64 and wasm, because
  `check` is one frontend. This can only *reject*: an operand is walked for name existence only, so
  the struct field-name fence — which is not reliable when a user type's name collides with a
  library generic — is not carried into a new position, and no valid program in the 1 925-program
  corpus, or in the compiler's own 15 628 compound-condition lines, changes verdict or diagnostic.
  Worth more than its size for one reason beyond the defect: it silently **corrupts measurements**.
  An instrumented build whose predicate references a name it should not have reports confidently and
  wrongly while the build stays green — that is how a route census produced false markers that a
  byte comparison of the emitted GAS later contradicted. Until this landed, a census claim needed
  that companion measurement to be evidence at all.

- **An enum-variant constructor whose payload count differs from the count its variant declares is
  refused.** Types §9.4's first bullet is that the language "never zeroes an uninitialized binding on
  the programmer's behalf" — there is no implicit zero-initialization — so for `Pay := enum { A(u64),
  B(u64, u64) }` the expression `Pay.B(7)` leaves the second payload word with no value at all. It
  used to compile clean on all four backends and answer 7, which is to say it read that word as an
  implicit zero the specification does not provide. The reverse spelling was just as quiet: three
  values into a two-payload variant compiled and answered 15, silently dropping the argument the
  author wrote. So were both directions on a one-payload variant, a zero-payload variant handed a
  value, and the prelude's generic `Result`/`Option` instances. All of them are now one located
  `check` refusal that names the offending **variant** and the count its declaration asks for, so the
  message tells the author which variant of the enum is wrong and what it wanted; being `check`'s, it
  is byte-identical on x86_64, aarch64, riscv64 and wasm. This can only reject, and it rejects only a
  program the specification calls ill-formed: the expected count is read from each variant's own
  declaration rather than compared against a fixed number or against the enum's widest variant, and
  neither of the two nullary spellings (`E.N`, `E.N()`) nor any of the 1 937 corpus programs changes
  verdict or diagnostic. Raw-union members are deliberately untouched — §6.3 makes their
  constructor's byte-clear part of that operation's canonical representation, a different argument
  from §9.4's, and their arity rule is its own unit.

- **Indexing a module-level `[str; N]` global now reads the element it names.** `G[k][j]` — the byte
  at index `j` of the `str` element `k` — answered **5** where **90** was due, and the element used as
  a whole `str` value was worse: `str_eq(G[k], "…")` was unconditionally **false** and
  `bytes(G[k])[j]` trapped on a zero length. The same spellings over a `[str; N]` **local** have been
  correct since 0.1.x, so two spellings of one read disagreed on a clean compile, and the wrong answer
  was a real string byte rather than obvious garbage. Two defects stacked. Types §7 makes each element
  a two-word `{ptr, len}` view, but a `str` literal has no scalar initializer value, so the global's
  storage imaged as **one `.quad 0` per element** — a null pointer, no length word, and a one-word
  stride — meaning no addressing could have answered correctly. On top of that every str-element
  recognizer resolves its root through the frame-slot map, which a global has none of, so the element
  fell to the empty-pair default and the nested byte read fell to the untyped element-address tail
  (frame slot 0 before 0.1.x's refusal, a located refusal after it). Both `mut` and non-`mut` roots
  are covered, the element index is bounds-checked against the array's static `N` and the byte index
  against that element's runtime length, and a frame local that shadows the global name keeps its own
  local path. Two shapes stay **loud** rather than becoming plausible wrong values: a whole-element
  write `G[i] = <str>` (the only available store arm would put one word mid-element, corrupting a
  neighbour) and an array global that mixes `str` elements with non-str ones (element 0 fixes the
  stride). `G.len` on any array global, and `for s in G` over a `[str; N]`, are separate reads and are
  unchanged. aarch64, riscv64 and wasm still trap on every `str` index rather than answering a wrong
  value, exactly as they do for the local spelling. No emitted byte of the compiler's own build moves:
  `src/` and `lib/` declare no module-level array global at all.
- **A dead binding whose name merely begins with a prelude trigger word no longer decides whether a
  program compiles.** The ambient prelude a single file receives is chosen by scanning its source
  text, and every bare-name trigger checked the leading word boundary. The result- and option-type
  triggers had no trailing one, so `Result_marker_unused := 0` — declared, never read, of no
  interest to any line below it — matched and pulled in the whole base closure. A file using only
  `assert` and `min`, two prelude names reachable by no trigger of their own, therefore compiled and
  ran with that binding present and was refused without it. Both triggers are now matched on both
  sides. Every spelling a real use writes (`Result(T, E)`, `Result::Ok`, `Result.Err`, `Option(T)`,
  `Option.Some`, and the `Result :=` / `Option :=` declaration vetoes) ends at a non-identifier byte
  and keeps firing, so no file in the tree changes the prelude it receives: measured over
  `package.al` plus every tracked `src/`, `lib/` and `test/` source, 885 result-type and 757
  option-type trigger hits already carried a trailing boundary and zero fired by prefix match alone.
  A program that was relying on the accidental match is now refused exactly as the same program
  without the binding already was — the text-scan limit itself is unchanged and still tracked.

- **A `Slice(T)` element store through a nested field path is now typed.** `outer.leaf.values[i] =
  <wrong-typed value>` was accepted with `check` and `build` both returning 0: the element-type
  resolver walked its owner with an already recursive resolver, but a guard in front of that call
  demanded a bare local root, so a two- or three-owner path left the element type UNKNOWN and any
  value passed. Reading the slot back then answered the string's address — 6 in one measured run.
  A wrong `str`, a `bool` into `Slice(u64)`, and a struct value into a scalar element are now all
  refused with the same located `type mismatch` diagnostic the single-owner spelling already
  produced, on all four backends, because the check is in `sema`. Valid nested and deep stores of
  the declared element type keep working, and the single-owner and fixed-array-field spellings are
  untouched. Element stores through a nested owner whose field is a fixed array, and through one
  type alias of `Slice(T)` under a nested owner, remain unchecked: the x86_64 lowering declines
  both places at build time before an element type would be consulted.

## 0.2.0 — 2026-09-07

- An out-of-range `bytes(s)[i]` now **traps** instead of answering with the byte that happened to
  follow the string. `str` is `[u8]`, and every other spelling of a view byte read — `s[i]` on a
  `str` local, `"abc"[i]` on a literal, `arr[k][j]` on a `[str; N]` element — already compared the
  index against the view's runtime length and stopped there. `bytes(s)[i]`, the spec-canonical
  spelling, was the one that did not: the read completed, the program exited normally, and the value
  was whatever byte sat past the run. Inside an `unchecked` scope the check is dropped exactly as it
  is for every other index, so code that deliberately opts out is unaffected. This is x86_64; the
  other three backends already stop loudly on every `str` index.
- **Binding the pointee of an inferred `ptr(str)` local reads the pair, not one word.** Stdlib
  appendix §3.5/§3.6 fix `str` as the two-word `{ptr, len}` pair and Memory §4.1 makes `deref(q)` an
  ordinary read through the pointer, so `q := ptr(s); ss := deref(q); ss.len` must answer `s.len`. It
  answered **0**, while the same binding on an annotated (`q : ptr(str) = ptr(s)`) or bitcast local
  answered the pointee, and so did the *inline* `deref(q).len` on the very same inferred local — two
  spellings of one read disagreeing on a clean compile. A binding is decided twice: the frame-slot
  collector has to reserve two words for `ss` and the assign emit has to write both. Both gates asked
  for the pointee's *type span*, which the annotated and bitcast spellings carry in their own source
  text and the inferred one cannot — `str` is structural, so no `str` span exists anywhere in the
  source to hand back. The reservation fell to one scalar word and the store wrote only the pointer
  word, so `ss.len` read a never-written neighbouring slot (`ss.ptr` was accidentally right, because
  word 0 of the pair *is* the pointer). Both gates now also accept the boolean source scan the inline
  read already uses, so the two spellings answer from one shared fact and cannot drift apart again.
  The span-valued resolver is deliberately left alone: it is shared with the `deref` load/store width
  queries and cannot answer this shape anyway. Purely additive — every pointer whose pointee type was
  already recoverable keeps its exact previous lowering, `ptr(<struct>)` and `ptr(<scalar>)` locals
  are untouched, and no emitted byte of the compiler's own build moves, because `src/` and `lib/` bind
  no `deref` of an inferred pointer-to-view local. aarch64, riscv64 and wasm still trap on `str`
  behind a pointer rather than answering a wrong value, exactly as they did before.
- **A struct field whose type is a raw `union` is stored at its own width on wasm, aarch64 and
  riscv64, so the field after it no longer reads a wrong number.** Types §6.3 sizes a union as the
  widest member with the members overlapping at offset 0 and **no** discriminant word, which is a
  different layout from an `enum`'s `{disc, payload…}` — but a `union { m(T), … }` parses into the
  same declaration and the same `U.m(v)` construction an enum does, so every enum-shaped store on
  those three backends claimed it: each one wrote `1 + max-arity` words with a tag at word 0 (one
  word too wide *and* one word out of place) or fell back to storing a single pointer/discriminant
  word where the field reserved more. The field itself was never where the wrong value showed up:
  every reader still resolved the field's real offset, so the corruption landed in the **neighbour**.
  `Lead(lead = 4, p = u, n = 9, big = …)` over `union { a(u64), b(u64) }` read `l.n` as the union's
  payload instead of 9 — a clean compile, exit 0, no trap. All five ways a union value can feed such
  a field are fixed: the constructor literal, a union-returning call, a local bound to either of
  those, and a union parameter. Three of them *appeared* correct on wasm before, and that was a
  coincidence worth naming: a one-word union field and a one-word pointer store agree by
  construction, and the same programs over a union with a two-word member answered wrongly on all
  three backends. A member that is not single-payload (multi-payload, which §6.3 leaves undefined,
  or a payload-free member) now **traps** at that store instead of writing a short one. x86_64 was
  already correct on every one of these shapes and is untouched, as is every `enum` field — the
  union arms are gated on the declaration actually being a union, so no emitted byte of the
  compiler's own build moves. Reading a union *member* back (`u.m`, `s.p.m`) remains a loud refusal
  on the three non-x86 backends and is a separate gap.

- **A generic call with more than three comptime type parameters is refused instead of answering the
  wrong value.** On x86_64 a call to a generic fn with **four** type parameters compiled cleanly,
  linked, exited normally and returned `0` where 42 was due — the silent class. The arity is measured,
  not assumed: 1, 2 and 3 type parameters answer correctly and **4 is the first bad one** (5 and 6 fail
  the same way). The monomorphization machinery carries three type arguments in every column it has
  (`LCtx`'s parameter bindings, the instance record's type-arg slots, the three type-tags of an
  instance label, the three erase positions of the call-argument emitter), so with four type
  parameters only three leading type arguments were erased: the fourth type *name* stayed in the
  runtime argument list, was evaluated as if it were a variable, and its unwritten frame slot was
  passed as value argument 0 while every real value argument shifted one place down. The instance
  label kept three tags for four type arguments. aarch64, riscv64 and wasm already refused the
  identical shape loudly — an `ld` undefined reference, a SIGTRAP, and a module `wat2wasm` rejects —
  so x86_64 was the only wrong backend of the four, and the refusal makes them agree. Lowering four
  type arguments correctly is a capability increment tracked on issue #476, which stays open for it;
  the working spelling today is to carry the extra types as ordinary value parameters or to split the
  call. A four-type-parameter generic that is *declared but never called* still builds — the fence is
  on the call, as it already was on the three cross backends. Nothing in `src/`, `lib/` or the test
  corpus declares such a generic, so no working program changes and no emitted byte moves.
- **A range slice indexed directly, `xs[lo..hi][i]`, reads the view's element on x86_64.** Grammar
  §3.4 spells a postfix chain as `primary { postfix }` with both `"[" expr "]"` and the range form
  among the postfix operators, so this is one primary followed by two postfix steps and needs no
  intermediate binding — yet the two spellings of the same access disagreed. `v := xs[1..3]; v[0]`
  answered 42 while `xs[1..3][0]` answered **0**, a word read out of the caller's own frame, because
  the view the range produces has no frame slot for the element-address path to resolve; the previous
  entry turned that silent read into a located refusal, so the same program then failed to compile at
  all. The offset is now honoured (`lo` is added to element 0's address with the element's own stride,
  the same two words the bound spelling stores into a slice local), and the view's runtime length
  becomes the bounds check, so an index past the view's end **traps** instead of reading the base
  array beyond `hi`: `xs[1..3][2]` raises SIGILL rather than returning `xs[3]`. Scalar word elements
  only — a byte, float, struct, enum or `str` element array, and a `str` range slice (`s[lo..hi][i]`),
  keep the located refusal, because the element *width* on those paths is chosen by queries that only
  recognise a named base and would pair a correct address with a word-wide load. aarch64, riscv64 and
  wasm have their own element-address paths, are untouched, and still trap at runtime on this spelling
  rather than returning a wrong value; the bound spelling remains correct on all four. No emitted byte
  of the compiler's own build moves: the recognizer fires only on a range-slice base, and the
  compiler's `src/` and `lib/` contain none.

- **An index whose base is not a named place is refused instead of reading the caller's frame.** The
  generic element-address tail of the x86_64 lowering composed `base + i * stride` out of the base's
  frame slot, and the slot lookup answered *entry 0* — the first local of the enclosing frame — for
  every base it could not name. Nine spellings therefore compiled with `rc 0` and returned a plausible
  word out of the caller's own frame: `xs[lo..hi][i]` gave 0 where 42 was due, `s[lo..hi][i]` gave 6
  where 98 was due, a store through `xs[lo..hi][i] = v` vanished, and `[a, b, c][i]`, `deref(p)[i]`,
  `(if c { xs } else { ys })[i]`, `ptr(xs)[i]`, `Slice(T)(ptr = …, len = …)[i]` and a module-global
  `[str; N]`'s `G[i][j]` all read the frame instead of the value. Each of the four defects fixed before
  this one — a `str` literal base, a `[str; N]` element base, `unchecked a[i]`, and the range slice —
  was fixed by adding one more recognizer *in front of* that tail while the tail's own default kept
  answering wrongly, so the next unrecognized shape was another silent wrong value. The tail now names
  the offending source line and refuses. Every base shape that legitimately reaches it was enumerated
  by measurement, not assumed: 1161 arrivals over the 1564-program test corpus and the compiler's own
  `src/` + `lib/`, every one a named local or parameter, so no working program changes and no emitted
  byte moves. Grammar §3.4 makes each refused spelling well-formed, so each one's correct lowering is a
  future recognizer above the tail rather than a wider default inside it; the range-slice base is
  tracked as issue #422. The working spelling in every case is to bind the base to a local first
  (`v := <base>; v[i]`), which all four backends already lower. aarch64, riscv64 and wasm have their
  own element-address paths, are untouched, and already trap at runtime on these shapes rather than
  returning a wrong value.

- A **`{}` hole filled by a bare unary-minus expression** now prints its value on **x86_64**, instead
  of printing **nothing at all**. `print("a=[{}]\n", -4)` printed `a=[]` and
  `print("c=[{}]\n", -9223372036854775808)` printed `c=[]`, on a program that compiled cleanly and
  exited with the right code — so no gate stage that reads an exit status could see it. The same value
  written `0 - 4` printed `-4` correctly, and after the previous entry's fix the aarch64, riscv64 and
  wasm backends printed **both** spellings correctly, which left x86_64 as the one divergent surface
  for this one spelling. The cause is that the parser desugars unary minus to
  `Unchecked(Bin(17, Num(0), x))` so the negation lowers as guard-free two's-complement, and every
  shape test in the x86_64 hole expansion reads the node's outer kind — `Expr::Unchecked`, not
  `Expr::Bin` — so no renderer arm matched and the hole contributed zero bytes. `unchecked` is a
  verification mode and never a type, so the hole now routes on the same `lit_arith_i64` predicate the
  other three backends already use, and all four surfaces read one decision. The `0 - 4` spelling still
  matches the arithmetic arm first and its emitted bytes do not move; measured with the input tree held
  fixed over all of `test/*.al`, x86_64 emits one differing artifact (the new fixture) and aarch64,
  riscv64 and wasm emit zero.
- **A `{}` hole the expansion cannot type is now refused with its source line, where it used to print
  the empty string.** This is the same silent class as above and the reason it went unnoticed: the hole
  emitted nothing while the statement, the enclosing call and the process exit code all reported
  success. Four spellings reached that sink and are now a located refusal on x86_64: a negated name
  (`-x`), a negated call (`-f(3)`), a negated float literal (`-1.5`) and a negated float local. Each
  was already printing the wrong thing — the empty string on x86_64, the unsigned 64-bit magnitude or
  a float's bit pattern read as an integer on the other three backends — so no program that printed a
  correct value stops compiling. Rendering them needs the type layer rather than a shape-local peel and
  is tracked separately; measured over the compiler's own `src/` and `lib/`, all 1559 tracked
  `test/*.al` and the 421 remaining tracked `.al` files, nothing else reaches the refusal.
- **A struct field fed by an enum *place* keeps the enum on wasm too** — and the field *after* it stops
  reading a wrong number. `e := mkb()` and then `Lead(lead = 4, p = e, n = 9)` answered `l.n == 0`
  where 9 was due, on a program that compiled cleanly, exited zero and trapped nowhere; x86_64,
  aarch64 and riscv64 all answered correctly. This is the **third** distinct defect at that one wasm
  aggregate writer, and the entry below is the second: that one fixed the shape whose feed is an
  enum-returning **call**, written inline in the constructor, and its new arm matched a call and
  nothing else — deliberately, because a **place** has no call to make and needed its own
  materialisation. So a local or a parameter whose slot already holds the `{disc, payload…}` block was
  still none of the writer's known shapes and fell through to the scalar fallback: one store of the
  place's **block address**, reported as **one** word, while every reader still resolved the field's
  real offset. All three place spellings were affected — a local initialised from a call, a local
  initialised from an enum **literal**, and an enum **parameter** — because they are named by three
  different halves of the same resolver, and the same feed one level down inside a nested struct
  literal was affected too. The enum **literal** written inline in the constructor answered correctly
  throughout, which is again what separates a store-width defect from the enum-field **read** (issue
  #449, which is loud on wasm and unchanged). The single query that asks whether an expression delivers
  an enum by address now answers for a place as well as for a call, so the two feeds share one width
  decision instead of two that can drift; it reuses the parameter/local resolver that value-position
  `match` and the wasm comparison guard already use. Two shapes are deliberately left alone: an enum
  whose variant carries a **wide** payload, which this backend's enum machinery does not model at all,
  and a raw **union**, whose field overlaps its members at offset 0 with no discriminant word — sizing
  a union like an enum moved its neighbour, measured, so the union place feed keeps the behaviour it
  had. Feeding a struct's enum **field** into another struct's enum field remains a loud refusal on
  every backend.

- **A struct field fed by an enum-returning call keeps the enum on wasm too** — and the field *after*
  it stops reading a wrong number. `Lead(lead = 4, p = mkb(), n = 9)` for `mkb() -> Pay` answered
  `l.n == 0` where 9 was due, with a clean compile, a zero exit and no trap anywhere. The entry below
  fixed this shape on the other three backends and left wasm out on the stated grounds that a struct's
  enum field there "traps per #449". That is only half true, and the silent half is the worse one: #449
  is the enum-field **read**, which is loud, while this is the store's **width**, so a program that
  never reads the enum field back — one that uses only its scalar neighbours — got a wrong answer
  quietly. The same struct built from an enum **literal** answered correctly throughout, which is what
  separates the two mechanisms: a read defect would have taken the literal spelling down as well. On
  wasm an enum-returning call yields the i64 **base address** of a freshly bump-allocated
  `{disc, payload…}` block, and the flattened aggregate writer recognises a struct literal, an enum
  literal and an array literal — a **call** is none of those, so the field got that pointer as its
  single word and the writer reported **one** word. The block reservation was already the flattened
  width, so there was room; only the store was short, and every following field was written
  `max_arity` words too early while its reader still resolved the field's real offset. The call arm now
  parks the returned base in the whole-aggregate word-copy scratch local and copies the full
  `1 + max_arity` words inline at the field's own offset, exactly as the enum-literal arm beside it
  lays a literal out. Sizing is by `max_arity` and not by the called variant's arity, so the
  one-payload-word variant of a two-word enum cannot pass by coincidence. A **payload-free** enum call
  is one word and leaves its struct all-scalar, so it never reaches the new arm and its emitted text is
  byte-identical. Reading a struct's enum field on wasm is still issue #449 and still refuses loudly.

- **A struct field fed by an enum-returning call keeps the enum** on x86_64, aarch64 and riscv64.
  `Boxed(p = mk())` for `mk() -> Pay` answered 0 on x86_64 and 100 on the other two where 105 was due,
  while the same value bound to a local first (`e := mk()`, then `Boxed(p = e)`) answered 105
  everywhere — so this was the last row of a feed matrix whose own reference backend was wrong, which
  is why making the non-x86 backends loud and comparing them against x86_64 could not settle it. The
  bind-to-a-local control does settle it: it is correct on all three, before and after. Two different
  mechanisms produced the two numbers. On x86_64 the struct-literal field loop recognises a struct
  literal, an enum literal, a `str`, an aggregate variable and an array literal; a **call** is none of
  those, so a multi-word enum field fell into the array branch, which matches only an array literal and
  emitted **nothing at all** — the call was never made and the field kept whatever its frame slot held.
  On aarch64 and riscv64 the payload writer's scalar fallback stored **one** return register and
  reported **one** word, so the discriminant landed, every payload word was dropped, and every field
  after the enum field was written one word too early. Types §6 and Control Flow §5.2 make the field
  hold what the call returned, payload included. x86_64 now delegates to the same whole-enum deliverer
  the `h.t = mk()` assignment already used; both other backends copy the call's full `1 + max_arity`
  width out of the return registers and report it, so a following field stays aligned. A
  **payload-free** enum call is one word, was already correct, and is declined by both new writers on
  purpose, which leaves the emitted text byte-identical for every program that has one. The
  pointer-relative twin — the same feed into an array element at a runtime index — is fixed with it.
  wasm is unchanged: a struct's enum field there is issue #449's by-reference block and still refuses.

- A **negative `{}` hole whose operand carries no `iN` annotation** now prints with its sign on
  **aarch64**, **riscv64** and **wasm** too. The previous fix gave those three backends a signed
  renderer and selected it with the same signedness oracle `/`, `%` and `shr` route on, which proves
  an annotated `iN` param or local, an `iN(x)` conversion and a shift over one of those — and nothing
  else. Four ordinary shapes carry no annotation anywhere for that scan to read: an un-annotated local
  initialised from arithmetic (`inferred := 0 - 5`), an element of an `[i64; N]`, a call whose declared
  return type is `i64`, and a bare literal-arithmetic hole (`0 - 4`). All four still printed the
  unsigned 64-bit magnitude — `18446744073709551611` where x86_64 printed `-5` — with a clean compile
  and the correct exit code, which is why the exit-code cross-target sweeps stayed silent. Functions
  §7.1 routes every hole through the scalar rendering layer and gives a hole with no other type the
  default numeric type `i64`; Stdlib appendix §2 then requires "a leading `-` for a negative
  two's-complement value" on every surface. The three backends now recover the same three source facts
  x86_64 already recovers — an array type's declared element type, a callee's declared return type,
  and §7.1's `i64` default for literal arithmetic — in a predicate **layered on top of** the arithmetic
  oracle rather than folded into it: widening that oracle would move division and shift selection on
  three backends, which was measured, not assumed (one extra `Expr::Index` arm turned `arr[0] / 2` from
  `udiv` into `sdiv` and `shr(arr[0], 1)` from `lsr` into `asr`). The unsigned oracle is still asked
  first and still wins, so a `: u64` local, a `[u64; N]` element and a `u64`-returning call keep the
  unsigned renderer and their exact previous bytes — measured with the input tree held fixed over all
  of `test/*.al`: x86_64 1175 emitted artifacts and 0 differing, aarch64 1229 / riscv64 1229 / wasm
  1231 with exactly one differing each, the new fixture. Float, `str` and aggregate holes still reach
  the one integer renderer on those backends and remain a separate defect.
- An **inline field read through a `ptr(str)` local** now reads the pointee, instead of answering
  **0**. Stdlib appendix §3.5/§3.6 make `str` the base tier's two-word `{ptr : ptr(u8), len : usize}`
  pair and Memory §4.1 makes `deref(q).len` an ordinary read through the pointer, but
  `s := "a,bc"  q := ptr(s)  deref(q).len` built cleanly and answered **0** for a four-byte string,
  and `deref(q).ptr` answered a **null** pointer. All three ways of spelling the local were affected
  — inferred (`q := ptr(s)`), annotated (`q : ptr(str) = ptr(s)`) and `q := unchecked
  bitcast(ptr(str), ptr(s))` — while the same read through a `ptr(str)` **parameter**, the same read
  over a **user struct**, and binding the pointee first on an annotated local (`ss := deref(q)` then
  `ss.len`) were all already correct, so two spellings of one read disagreed. The pointee-view read
  keyed only on a slot MARKER that a parameter carries and a local carries in none of the three
  spellings; it now also consults the pointer local's own annotation or `bitcast` target, and
  recognises the address of a `str` local. One shape of this class is **still open** and unchanged:
  the *bound* form on an *inferred* local (`q := ptr(s)` then `ss := deref(q)`) still copies one
  word, because that binding recovers its pointee from a type spelling the inferred local does not
  have. x86_64 only: aarch64, riscv64 and wasm refuse these shapes fail-loud rather than answering
  the wrong value (measured, unchanged). The compiler's own emitted assembly is byte-identical, and
  across all 1551 programs in `test/` no expression changed which lowering arm serves it.
- **A `match` on a nested enum place (`o.inner.t`) now takes the right arm** on x86_64, in every
  `match` form. Control Flow §5.3 makes `match` one expression with one meaning — the arms are tested
  top to bottom and the first matching arm wins, whatever the scrutinee expression is — but a
  scrutinee whose base was ITSELF a field was never recognised as an enum at all. It fell into the
  integer-scrutinee path, where an enum pattern arm carries no scalar literal, so every arm compared
  the value against 0 and **no arm matched**: the wildcard won, or the no-arm fallback answered 0.
  The program built cleanly and returned that number. Unlike the one-level case fixed earlier, this
  hit all four spellings — tail expression, value expression, braced statement, and the usual
  workaround of binding the field to a local first. That last one failed for a second reason: the
  binding `x := o.inner.t` reserved a plain scalar slot, so only word 0 — the discriminant — was
  copied. Its being the *right* discriminant is exactly why `x == Tag.Green` kept answering correctly
  and made the defect look like a `match` bug alone; a payload-carrying enum bound that way lost its
  payload words outright. Both halves now resolve the whole chain through one walk that accumulates
  the word offset, so a field at any depth reaches the same materialisation a one-level field does.
  A struct **parameter** arrives by reference, and reading a multi-word leaf through that pointer
  stays the located reject it already was. x86_64 only: aarch64, riscv64 and wasm have no enum-match
  lowering and trap fail-loud on this shape, before and after. The compiler's own emitted assembly is
  byte-identical in both directions with the input tree held fixed.
- Three more **right-hand sides of an assignment to a struct's enum field** (`h.t = <rhs>`) are no
  longer **dropped** on x86_64: an enum field of another struct (`h.t = s.t`), an enum array element
  (`h.t = xs[0]`) and a branch value (`h.t = if c { … } else { … }`, and its `match` spelling). Types §6
  makes the assignment observable at the next read of that place, but each of these built cleanly, ran
  normally and read back the variant the struct **literal** had written. The previous fix taught the
  whole-enum writer an enum place and an enum-returning call; every other value kind still fell into a
  wildcard that emitted **no instruction at all** while the caller reported the store as done. A
  payload-carrying enum lost its payload words the same way, and an enum tuple component was dropped
  too. All of these now store the complete `{disc, payload…}` block, reusing the deliverers the
  corresponding `x := <rhs>` local binding already used, so a shape that binds correctly assigns
  correctly.
- **A right-hand side the writer cannot address is now refused, not silently ignored.** That wildcard
  is the reason this class kept recurring: emitting nothing looks like success to every caller, so the
  program answers stale with exit status 0. It now reports whether it wrote anything, and a shape it
  cannot deliver — a mutable-global enum source, a `deref` of an enum pointer — is a located
  diagnostic naming the right-hand sides that do work. Those two programs previously compiled and
  answered a stale field. No program in this repository, its standard library or the compiler's own
  source reaches that refusal, and the compiler's emitted assembly is byte-identical. x86_64 only:
  aarch64 and riscv64 refuse this shape fail-loud, and the wasm field read is a separate defect.
- **`unwrap` / `expect` over an `Option` whose payload is a generic struct** now deliver the whole
  value instead of its first word. Stdlib appendix §2.3 fixes the optional shape and §4.2 makes
  `unwrap` the present-arm extraction; Types §4 gives the binding the initializer's type, so
  `unwrap(Pair(u64, u64), Option(Pair(u64, u64)).Some(v))` is `v`. Three source scans classified the
  substituted type-argument by its FULL text — `Pair(u64, u64)` matches no declaration name, only
  `Pair` does — so the generic enum-value parameter kept the un-substituted one-payload-word layout,
  the effective `-> T` return was classified as a scalar, and the tail-`match` payload was bound as a
  bare scalar. The program compiled cleanly and answered a wrong value: the second field read back as
  `0` in the minimal case, and driving `alloc::hashmap::next` — whose `Entry(K, V)` is exactly such a
  struct — through `unwrap` answered the **key** in place of the value. A `match` over the same
  `Option` was correct throughout, which is what made the defect invisible. Nothing changes about
  `Option`'s representation, about `match` lowering, or about `alloc::hashmap`; the non-generic
  payload was already correct and stays byte-identical, and the compiler's own emitted assembly is
  byte-identical, so the frozen seed still reproduces the tree.

- Two **overloads of one generic function** in one module no longer share a linker symbol. A generic
  instance is labelled `<module>__<fn>__<typetag>`, built from the **type arguments alone** — the value
  parameters took no part in it — so at one instantiation two declarations that overload resolution
  keeps apart collapsed onto one symbol, which Modules §6.7 forbids. **Arity** decided which face that
  wore, and both are now closed. Where the overloads shared an arity the resolver answered *both* call
  sites with the last-declared one, a single body was emitted, and the other call read it: a clean
  compile, exit 0, and a **wrong value** — a `pick(u64, A(…))` over a one-word `A` returned the second
  word of the `B` overload's argument. Where the arities differed each call site selected its own
  declaration, both bodies were emitted under one `.globl`, and the build died in `as` with
  ``symbol `…' is already defined`` — a raw assembler error with no source location. The generic path
  now joins the per-signature overload machinery the non-generic path has had: a generic overload set is
  **selected** by its first value argument's type and **mangled** with the resolved declaration's full
  parameter signature, and the definition and the call derive that suffix from the *same* `Decl`, so
  they cannot drift apart. The live consequence: `alloc::hashmap`'s two `iter` overloads of Stdlib
  appendix §2.4 — the map entry point `iter(K, V, ptr(HashMap(K, V)), Arena)` and the Iterator-protocol
  identity `iter(K, V, HashMapIter(K, V))` — can now both be used at the same `(K, V)` in one program.
  Every symbol not in a generic overload set keeps the name it had: the tree contains exactly one such
  set, the compiler never calls it, and the self-host build's assembly is byte-identical. x86_64; the
  three cross backends can neither select nor separate two overloads — measured, they already refuse
  an ordinary non-generic overload set — so a generic overload set is now outside their shape fence
  and they fail loudly instead of answering wrongly; making them correct is tracked as #475.
- The **iterator protocol of `HashMap`** is now reachable through its **qualified** path from outside
  the standard library. Stdlib appendix §6 names `iter` in the closed v1 surface of `HashMap(K, V)`
  and §8.5 makes the §6 alloc-tier types required content given an allocator, with §2.4 fixing the
  protocol as `iter`/`next`; but only the map-**entry** `iter` carried `pub`. The protocol identity
  `iter` and `next` did not, so `alloc::hashmap::iter(u64, u64, ptr(m), a)` — the already-published
  entry point itself — was rejected with `check: invalid`, because the visibility test reports a
  violation when any same-name, same-module declaration is invisible rather than when every candidate
  is. Publishing those two — the only two markers in this change — makes the §6 surface reachable as
  Modules §3 requires. Nothing changes about the map's or the iterator's representation, or about
  iteration semantics, and no call site resolves differently: a program that declares its own `iter`,
  `next` or `Entry` still gets its own, including through `for`. The compiler's own emitted assembly
  is byte-identical. `SplitIter`'s half of the same defect class is not included: the pinned
  specification does not mention `split` at all, and its qualified path is blocked by #455.

- On the **WASM** backend, comparing a struct's **enum-typed field** no longer answers a value that
  matches no variant. Types §6 makes `h.t` read back as the enum the field holds, and §8 delivers an
  enum by reference: on wasm a struct's enum field holds a pointer to the `{disc, payload…}` block,
  the same as an enum parameter. The wat compare arm already refuses to compare such by-reference
  operands with a raw integer equality — that is why `x := Tag.Green ; x == Tag.Green` is a loud trap
  rather than a guess — but its operand test looked at bare names only, so a field read slipped past
  it into the integer path and compared the field's block address against a freshly built literal
  block. Two distinct addresses: `Holder(t = Tag.Green)` reported itself as neither `Red`, `Green`
  nor `Blue`, at exit 0, on a valid module. Both spellings (`h.t == Tag.Green` and `x := h.t` first)
  now take the same fail-loud route as every other enum comparison on wasm. x86_64, aarch64 and
  riscv64 emission is untouched, and the field read itself is unchanged: handing `h.t` to a function
  taking that enum and dispatching there answered correctly before and still does.
- A **diagnostic longer than the driver's message buffer** is now printed, instead of being replaced by
  `rt: StrBuf overflow` and an aborted compiler. Both `alatyr: check:` decoders assembled their message
  into a 256-byte `StrBuf` and the parse decoder into a 1024-byte one, and the runtime's overflow guard
  is a `panic`: measured, the located message printed in full up to **249 bytes** and, at **250**, the
  whole diagnostic was replaced by `rt: StrBuf overflow` — so a user whose program had an error got a
  crashed compiler and no way to know which error it was. The wall was only ~34 characters of module
  name past the longest message in the set, and a module name is a **file name**, so an ordinary
  project's own naming could reach it; the parse message additionally quotes the offending lexeme,
  whose length is bounded only by the source, and a 950-character token was enough to kill the 1024
  buffer the same way; the two manifest renderers had the same wall at 512 and 768 bytes, reachable
  with a deep enough package directory. All six now write their pieces straight to stderr, so there is
  no capacity left to overflow — the same bytes in the same order, with no ceiling (a 20 068-byte
  message prints in full, with the ordinary reject status). Every message that already fitted is
  byte-identical:
  `alatyr check` over all 1 890 tracked `test/*.al` fixtures, 431 of which emit a diagnostic, differs in
  **0**.
- An **assignment to a struct's enum field** (`h.t = v`) is no longer **dropped** on x86_64. Types §6
  makes a struct field hold the enum it was given and an assignment observable at the next read of that
  place, but `mut h := Holder(t = Tag.Red) ; h.t = v` built cleanly, exited normally and read back
  **Red** — the variant the struct *literal* had written — for `v` an enum parameter and for `v` an enum
  local alike. The whole-enum writer matched only a variant *literal*; every other value kind fell into a
  wildcard that emitted **no instruction at all**, so the store simply never happened. That is a dropped
  store, and it is a different defect from the aarch64/riscv64 one fixed just before it, where the store
  did happen but wrote the §8 by-reference block pointer instead of the discriminant. A payload-carrying
  enum lost its payload words the same way, an enum-returning call on the right-hand side was dropped
  too, and so was an enum **variable used as an element of an array literal** (`xs := [e, Tag.Blue]`),
  which reached the same wildcard. All of these now store the complete `{disc, payload…}` block. A
  niche-folded `Option(ptr(T))` and a raw union are untouched — each already has its own writer — and any
  value kind still not handled emits exactly what it emitted before, so nothing that compiled starts
  being refused. x86_64 only: aarch64 and riscv64 refuse this shape fail-loud, and the wasm field read is
  a separate defect. The compiler's own emitted assembly is byte-identical.

- A **field read through a `ptr(str)` parameter** now reads the pointee, instead of answering **0**.
  Stdlib appendix §3.5/§3.6 make `str` the base tier's two-word `{ptr : ptr(u8), len : usize}` pair
  and Memory §4.1 makes `deref(q).len` an ordinary read through the pointer, but
  `probe := fn(q : ptr(str)) -> usize { deref(q).len }` built cleanly and answered **0** for a
  four-byte string; `deref(q).ptr` answered a **null** pointer, and binding the pointee first
  (`ss := deref(q)`) copied one word, so `ss.len` read a neighbouring frame slot. The identical
  shape over a user struct was always correct — `str` and `[T]` simply have no struct declaration,
  so a `ptr(str)` parameter matched no pointer-to-aggregate binding and recorded no pointee at all.
  The visible consequence was in the standard library: `base::str::split(ptr(s), sep)` — its only
  `ptr(str)` entry point — returned a `SplitIter` whose `len` was 0, i.e. an **empty iterator**, so
  `for part in split(ptr(s), 44)` yielded nothing. Both now answer correctly. x86_64 only: aarch64,
  riscv64 and wasm already refused these shapes fail-loud rather than answering the wrong value. The
  compiler's own emitted assembly is byte-identical, and no other program in the tree declares a
  `ptr(str)` parameter.
- A `{}` **template hole holding a negative signed integer** now prints the same text on all four
  backends. Functions §7.1 routes a hole through the scalar rendering layer and Stdlib appendix §2
  fixes that layer's integer form as base-10 with "a leading `-` for a negative two's-complement
  value"; **aarch64**, **riscv64** and **wasm** each had exactly one integer renderer and it was
  unsigned, so `a : i64 = 0 - 128` printed **18446744073709551488** on those three while x86_64
  printed **-128**. The program compiled cleanly and exited 42 on every backend — only the text was
  wrong, which is why the exit-code cross-target sweeps never contradicted it, and why no fixture had:
  every cross-backend stdout row in the suite printed a non-negative number (#444). Each of the three
  template emitters now picks a signed renderer when the hole's static type is signed, using the same
  signedness oracle `/`, `%` and `shr` already route on; a hole that oracle does not prove signed keeps
  the unsigned renderer and its exact previous bytes. The new signed helper is written last and only
  when a signed hole actually reached it, so a program without one emits byte-identical output to
  before — measured over all 1532 of `test/*.al` on all four backends, 0 differing. A hole whose signedness
  that oracle cannot see — an un-annotated local, an array element, a call result — still renders
  unsigned on the three backends; that residual is tracked separately.
- The **code-point iterator** of `str` is now reachable through its **qualified** path from outside
  the standard library. Stdlib appendix §3.6 lists `chars(in self) -> CharIter` as an Iterator (§2.4),
  and §2.4 makes the returned type usable through `iter`/`next`; those two `CharIter` overloads were
  already `pub`, but `base::str::iter(cursor)` and `base::str::next(cursor)` were still rejected with
  `check: invalid`. The cause was the **other** pair of overloads of the same two names in the same
  module: `SplitIter`'s `iter`/`next` were private, and the visibility test reports a violation when
  any same-name, same-module declaration is invisible rather than when every candidate is. Publishing
  the `SplitIter` protocol pair — the only two markers in this change — makes the §3.6 surface
  reachable as Modules §3 requires. Nothing changes about representation, decoding or iteration
  semantics, and no call site resolves differently: a program that declares its own `iter`, `next` or
  `split` still gets its own, including through `for`. The compiler's own emitted assembly is
  byte-identical.
- `alatyr fmt` no longer **deletes the target type** of a `bitcast` it cannot see in the tree.
  `bitcast(T, v)` is the identity on the block whenever `T` is a word-sized scalar, `str`, `type`, or
  a pointer over one of those, so the parser drops the node and every back end stays on the identity
  path — but the formatter reads the same tree, and with no node to read it wrote
  `unchecked bitcast(usize, n)` back to your file as `unchecked (n)`, at exit 0. Tooling §4.3 makes
  `fmt` semantics-preserving and the written target is what types a bare binding, so this quietly
  replaced a conversion with whatever type the operand happened to have; formatting this compiler's
  own sources rewrote about 1 100 such casts. The target span now survives beside the AST and comes
  back verbatim in every position — argument, operand, initializer, postfix base — including two
  erased levels on one expression, and the `unchecked` marker is recovered from the source rather
  than invented. What the compiler emits is unchanged: recording is on only for `fmt`.
- An **expression-form `match` in tail position** over an enum **place** now selects the right arm.
  Control Flow §5.3 makes `match` one expression with one meaning, but the tail-value route resolved
  only two kinds of scrutinee — a plain enum local and a mutable enum global — and sent every other
  enum place to the *integer* compare path, where an enum pattern arm carries no scalar literal at all.
  Every arm therefore compared the scrutinee against **0**, so only a variant whose discriminant is 0
  could ever match: `dotted := fn(h : Holder) -> u64 { match h.t { Red => 32, Green => 64, Blue => 128 } }`
  built cleanly and answered **0** for `Green` and `Blue`, and with a wildcard present it answered the
  wildcard instead. Reordering the arms exposes the other half of the same mechanism — write `Green`
  first and the **first arm** wins for every input. A struct field (`h.t`), an enum-array element
  (`cs[i]`), a struct-field array element (`h.items[i]`), an array-of-struct element's field (`xs[i].t`)
  and a mutable global struct's field (`G.t`) were all affected, and payload bindings through those
  places were lost with them. All five now materialize their enum words exactly as the value-expression
  and braced statement forms already did, which is why binding the field to a local first, or writing
  braced arms, was the workaround. x86_64 only: aarch64, riscv64 and wasm have no enum-match lowering
  and refuse an enum scrutinee fail-loud. A **nested** place (`o.inner.t`) is a separate, still-open
  defect — it answers the same wrong value in *every* match form, including the bound-local one.
- **aarch64 and riscv64** no longer answer the **wildcard** for a `match` over an enum **place**. The
  previous entry's aside — that those two backends have no enum-match lowering — is only half true, and
  the half that is false was the defect. Both do dispatch `match <struct local>.<enum field>` on the
  field's frame words; what was wrong is what the field held. An enum argument is passed **by
  reference**, so an enum parameter's frame slot carries a pointer to the caller's `{discriminant,
  payload…}` block, and the struct-literal field store wrote that slot through as one scalar word — an
  address where the discriminant belongs. Every arm then compared unequal and the wildcard won:
  a function whose body is `h := Holder(t = v)` followed by
  `match h.t { Red => 11, Green => 22, Blue => 33, _ => 91 }`
  built and linked cleanly and answered **91** for every variant, while the same program written with
  the field bound to a local first (`x := h.t`) trapped fail-loud. One spelling loud, the other a wrong
  number. The same one-word store dropped every **payload** word of an enum local wider than one word,
  so a matched arm read its payload out of a slot nothing had written. Both backends now copy the
  enum's full width into the field — through the block pointer for a parameter, whole for a wide local
  — at the struct-literal, struct-return and element-assignment writers alike. x86_64 and wasm are
  untouched, and the spellings neither backend can lower (`match` over a bound local, an array element,
  a struct-field array element or a global's field) still refuse fail-loud, which is the correct
  outcome until they gain a lowering.

- A single-file program that reaches the ambient allocator by its **bare names** now gets the base
  prelude. The shipped stdlib is injected by scanning the source text, and the only text that pulled
  the allocator surface was the bare name of the fallible-result type. Control Flow §5.2 makes a bare
  variant pattern (`Ok(h)`, `OutOfMemory`) exactly as legal as `Result::Ok(h)`, so a program that
  spells its patterns bare could contain no occurrence of that word at all — and then `Arena`,
  `arena_over`, `allocate` and the allocator error enum were all rejected as unbound names on a
  program the specification calls valid. The arena type, its constructor and the error enum are now
  triggers of their own, word-boundary matched, so `ArenaPool` or `AllocErrorKind` does not pull
  anything. A file that declares those names itself keeps its own meanings. This is the residual half
  of the defect first seen as `alatyr fmt` writing source that no longer compiled: the formatter stopped
  respelling patterns earlier, but any tool that rewrites source could still change which prelude a file
  gets, and a program that never needed rewriting was refused outright. Manifest/package builds keep the
  narrower result-name trigger they had.
- The **wasm** backend now answers correctly when a nested block shadows a **parameter**, as
  Declarations §6.1 allows ("an inner scope may shadow an outer name"). Its frame gives one *name* one
  slot for a whole function and its read path resolved a parameter before a local, so the shadow's
  `:=` wrote a slot nobody read: `if p == 1 { p := 8 ; acc = p }` left `acc` holding the argument, and
  the same shadow in a `while` body silently answered **6** where x86_64, aarch64 and riscv64 all
  answered **10** — a wrong value on a clean compile. Entering a block that binds a parameter's name
  now seeds that binding from the parameter and makes the block's reads resolve to it; leaving the
  block puts the parameter back in scope. Reading a bare **scalar parameter** on the right of an `=`
  or a `:=` was a second face of the same defect: a parameter's `: T` annotation was taken for a
  struct name without confirming it named one, so `acc = p` over `p : u64` went to the whole-aggregate
  copy path and **trapped** (134) instead of copying a word. Seven programs that used to trap on wasm
  — `std_math`, `math_ln`, `math_sin`, `math_cos`, `math_sqrt`, `inline_stmt_body` and
  `lambda_capture_comptime_if` — now run and answer what x86_64 answers. x86_64, aarch64 and riscv64
  emit byte-identical assembly before and after. What the outer name means *after* the shadowing block
  ends still differs between wasm (which restores it, per §6.1) and the three native backends (which
  do not); that divergence is tracked separately.
- Indexing an **array field of a mutable module-level struct** — `gg.xs[i]`, read **and** write — is
  now bounds-checked, as Types §6.4 requires by default. The check was missing on exactly this shape,
  on both sides. With `mut gg := G(xs = [10, 20, 30], guard = 99)`, the out-of-range read `gg.xs[3]`
  compiled cleanly and exited **99**: the address math ran past the field and returned the struct's
  *next field* as an ordinary value. The store `gg.xs[3] = 77` was worse in the same way — it
  **overwrote** `guard`, so a later read of `guard` returned the value the program believed it had put
  in the array. Both are silent wrong values, and both are hard to spot precisely because a
  neighbouring field is a plausible-looking number rather than obvious garbage. Every adjacent shape
  was already checked and is unchanged: the same array as a **local** struct's field, a direct mutable
  **global** array (`TABLE[i]`), a by-reference array parameter, a slice and a str. An **immutable**
  module-level struct's array field is a separate, already-loud case: it is refused with a "not yet
  supported" diagnostic and stays refused. `unchecked` still drops the check on exactly these two
  accesses (CT-11 / CG-7), including the address, which is unchanged. x86_64 only, because that is the
  only backend that lowers the shape at all: aarch64, riscv64 and wasm emit a fail-loud `unsupported
  index` trap for `gg.xs[i]` whether the index is in range or not, so they were never affected and are
  untouched here.

- Re-declaring a name **already bound in the same scope** is now a compile error, as Declarations §6.2
  requires ("a name means one thing within its scope"). No surface enforced that for function-body
  locals: `check` accepted the program and the four backends then disagreed. Written with two
  different types (`r := Result(usize, u32).Ok(7)` then `r := Option(usize).Some(9)`), the `match`
  below resolved its arms in the wrong enum and took **no** arm, so x86_64 fell through to the
  fallback and answered `77` on a clean compile — until a lowering-side fence started refusing that
  one spelling; aarch64, riscv64 and wasm trapped at run time instead. Written with the **same** type, all four backends accepted it
  in silence. The refusal is now a located `check` diagnostic naming the second declaration's line, so
  `check`, the `-o` build and the three emit-to-stdout backends refuse it identically and emit
  nothing. Cross-scope shadowing (§6.1) is untouched and stays legal: an inner block may shadow an
  enclosing name or a parameter, two sequential non-overlapping blocks may each bind the same name,
  two sibling `for` bodies may each bind the same loop-local, a `match` arm's payload binding may
  reuse one name across arms, and `x = v` after `x := v` is a write, not a second binding. `_` is a
  discard, not a name, so repeated `_ :=` is unaffected. The one specification exception — function
  overloading by signature (Functions §1.4 / FN-7) — is not reachable today: the lower has no local
  overload set, and no fixture spells one.
- Assigning to an element of a **string literal** is refused where it is written, instead of quietly
  becoming the function's result. `"abc"[0] = 65` followed by a `7` used to build with no diagnostic
  and exit **65**: the line was not recognized as a statement at all, so it fell to the
  trailing-expression path, where the `=` was taken for an opening parenthesis, the `65` for the
  parenthesized expression and the `7` for its closing token. The declared result was never reached
  and nothing said so — a silent wrong value. A literal is a value, not a storage location: its bytes
  are emitted once into read-only data, so a store has nothing to write into (Memory §1.6; Types §7),
  and Grammar §3.3 roots every assignable place at a name, a path or a `deref(…)`. The runtime-index
  spelling `"abc"[i] = v` and the compound `"abc"[0] += 1` were accepted the same way and are refused
  the same way. The refusal is in the parser, so `alatyr check` and all four emission surfaces
  (x86_64, aarch64, riscv64, wasm) agree and none leaves an artifact behind. Reading a literal
  element (`u64("abc"[0])`), writing an array element (`a[i] = v`) and every other place form are
  untouched. Newly rejecting a program the specification declares invalid: the defect was accepting
  it.
- Storing into an element of a **`str`** is refused in `check`, instead of killing the process. This is
  the neighbour of the entry above, and it reached the fault by a different route: here the target
  really is a place — `s` is a name, `s[i]` a legal `place` by Grammar §3.3 — so the parse is correct
  and the parser fence never sees it. `s := "abc"` followed by `s[0] = 65` built with no diagnostic and
  died with **SIGSEGV** (x86_64 exit 139) writing into `.rodata`; aarch64 and riscv64 reached a
  fail-loud trap (133) and wasm aborted (134), so all four backends accepted the program and then gave
  four different answers, none of them a message. `mut` did not help and was not supposed to: `str`
  **is** the slice `[u8]` (Types §7, Stdlib appendix §3.6), a slice's element permission comes from its
  pointer, and the writable spelling is `[mut T]` — so under Memory §3.3's AND rule the `mut` step
  passes and the pointee step fails. `mut s := "abc"` and `mut s : str = "abc"` segfaulted the same way
  and are refused the same way, as is the compound `s[0] += 1`. The refusal is in the shared semantic
  pass, so `alatyr check`, the `-o` build and the three emit-to-stdout backends agree and none leaves
  an artifact. What `mut` does buy is untouched: a whole-view reassignment `mut s := "abc"; s = "de"`
  is still legal. Reading a `str` element, sub-slicing one, `mut` array element writes, `mut` struct
  field writes and `deref(p) = v` are all untouched. An alias is covered too, and had to be: `t := s`
  copies the two-word view and not the bytes, so it inherited the same read-only run, and on the
  parent it re-opened the fault for every spelling of `s` — including a `str` parameter, whose own
  direct `s[i] = v` was already refused, so a one-word edit walked around that refusal. Where the
  FIRST failing step of the path is the binding itself — an immutable `s : str`, a `str` parameter, a module-level `G := "abc"` — the
  established `immutable binding` diagnostic still owns the message, unchanged. Newly rejecting a
  program the specification declares invalid: the defect was accepting it.
- Assigning to **any** value-expression is refused where it is written, closing the rest of the class
  the string-literal entry above fenced one spelling of. `5 = 3`, `f() = 65`, `[1, 2, 3][0] = 65` and
  `bytes(s)[0] = 65` all used to build with no diagnostic; the first exited **3** and the other three
  **65**, in each case the assignment's right-hand side standing in for the declared result. The cause
  is the same one: none of these was recognized as a statement, so the line fell to the
  trailing-expression path, where the `=` was taken for an opening parenthesis, the right-hand side
  for the parenthesized expression — and the **next statement** for its closing token. That last part
  is what makes this worse than an accepted bad program: a line of real work in between simply
  vanished. A program that declares 42 and stores through a live local between the bad assignment and
  the result exited **12**, cleanly, silently. Memory §1.6 is normative — a store's left operand must
  be a place-expression, and assigning to a value-expression is ill-formed — and Grammar §3.3 roots
  every place at a name, a path or a `deref(…)`, which a literal, an array constructor and a call
  result are not. The refusal is in the parser, so `alatyr check` and all four emission surfaces
  (x86_64, aarch64, riscv64, wasm) agree and none leaves an artifact behind. Every legal place form is
  untouched, in both the plain and the compound spelling: an array element, a struct field, an array
  element of a field, a tuple component, a `deref(p)` store and a qualified `mod::G` target. Newly
  rejecting a program the specification declares invalid: the defect was accepting it.

- The unary prefixes `-` and `~` now apply to the element, field or component the source names. Both
  took their operand at the **primary** level, so a postfix step that followed applied to the prefix's
  RESULT: `-a[i]` parsed as `(-a)[i]`, `~a[i]` as `(~a)[i]` and `-p.b` as `(-p).b`, and the read went
  to a frame slot instead of the array or struct. With `xs : [u64; 4] = [71, 42, 93, 55]`,
  `-xs[1]` negated `0` where `42` was due, `~~xs[2]` answered `5` where `93` was due, and nothing said
  so — the frame slot holds whatever that frame keeps, so the wrong answer is not reliably `0` and can
  look entirely plausible. Grammar §3.4 gives the unary level a `postfix-expr` operand and §4 puts the
  whole postfix family (call, index, field, UFCS, `?`) one level TIGHTER than the prefixes, so the
  postfix chain is part of the operand. Every base was affected the same way: a fixed array, a typed
  slice, a struct field, a tuple component and a UFCS chain. Parenthesizing the operand
  (`-(a[i])`) was already correct and is unchanged; parenthesizing the whole expression (`(-a[i])`)
  was **not** a rescue and now needs none. Binary operators are untouched — `~a & b` is still
  `(~a) & b` and `-c % d` is still `(0 - c) % d` — and `not`, which the parser takes at the comparison
  level, already reached past its postfix chain. On aarch64, riscv64 and wasm these shapes used to
  stop loudly rather than answer wrongly; they now run correctly there too. `alatyr fmt` needed no
  change: it already renders the prefix operand bare, and that text now re-parses to the same tree.

- The one-access verification mode `unchecked a[i]` now reads the element it names. The modifier
  bound to the **base** rather than the access, so `unchecked a[i]` parsed as `(unchecked a)[i]` and
  the read went to a frame slot instead of the array: `xs : [u64; 3] = [71, 42, 93]` answered `0`
  where `42` was due, and nothing said so. Every base was affected — a fixed array, a `str` local, a
  typed slice and a `str` literal alike — and `unchecked p.f` was silently taken out of its own scope
  the same way. The braced region form `unchecked { … }` was always correct and is unchanged, which
  is why this survived: the fixtures that exercise unchecked indexing all use it. The emitted code
  for `unchecked a[i]` now differs from the checked `a[i]` by exactly the omitted bounds trap, which
  is all the specification permits it to drop (Types §6.4). `unchecked` still binds looser than every
  binary operator, so `unchecked a[i] - 1` is unchanged. On aarch64, riscv64 and wasm these shapes
  used to stop loudly rather than answer wrongly; the array and slice bases now run there too, and a
  `str` index still stops loudly on all three. `alatyr fmt` follows the new binding: an `unchecked`
  operand used as a postfix base keeps its grouping parens.
- `deref` through a pointer bound from a view's data pointer (`q := s.ptr`, `q := bytes(s).ptr`, or
  the same off a `str`-returning call) now reads **one byte** however much whitespace separates the
  binding's name from its `:=`. The compiler recovered "this local is a `ptr(u8)`" by scanning at
  most 512 bytes forward from the name, so a declaration spelled with more spacing than that still
  compiled cleanly and loaded a full WORD instead: `if deref(q) == 65` took the wrong branch and the
  read ran seven bytes past a short `str`, with no diagnostic and a green `check`. An annotated
  pointer (`q : ptr(u8) = s.ptr`) was already correct. The shape the recovery fires on is otherwise
  unchanged — a struct field holding a `ptr(u8)`, and longer chains such as `a.ptr + k`, keep the
  word-sized load they had.

- Two same-named locals of **different aggregate types** in one function are now **refused with a
  located diagnostic** on x86_64 instead of silently answering the wrong value. A local declared in a
  nested block and then declared again in the enclosing scope under the same name but another enum
  type made the later `match` select **no arm at all** — no trap, no diagnostic, the assigned variable
  kept its pre-`match` value — and the same collision over two struct types made a field read answer
  the wrong word. The backend keys a frame slot by name alone for the whole function and recorded the
  first binding's type, so every later member resolution used it. The program is valid
  (Declarations §6.1) and aarch64, riscv64 and WAT already compile it correctly, so this is a
  backend limitation made loud rather than a rule: rename one of the two locals and the program
  compiles everywhere. One name bound to two instances of one generic enum, to two struct types that
  declare the same members, or to its own type again is unaffected, and a `match` arm's payload
  binding is not touched.

- Raw x86_64/Linux/ELF package entries that name ordinary no-parameter `fn() -> i32` functions now
  receive a generated call/exit wrapper, so the result becomes the process status code and procedures
  exit zero; `@abi(naked)` entries remain programmer-owned. The wrapper is emitted **under the entry
  declaration's own linker symbol** — its exact `@export` when it has one, else its module-derived
  spelling — so the executable's ELF entry address still resolves to the symbol the manifest's `entry`
  names, which is what a linker script or external harness keys on. An entry with no exact `@export`
  gives that spelling up to the wrapper and its body moves to the reserved `__alatyr_raw_entry_body`,
  so calling such an entry from inside the program now runs it as the process entry and exits.
- Indexing a string literal directly (`"abc"[2]`) now reads the byte at that offset. The form
  compiled cleanly and returned the contents of a frame slot instead — `u64("abc"[2])` answered `5`
  where `99` was due, and nothing said so; indexing through a local (`s := "abc"; s[2]`) or through
  `bytes("abc")` was always correct. An out-of-range literal index now traps like every other
  checked index, and taking the **address** of a literal element — which used to hand back a pointer
  into the caller's own frame — is refused with a located diagnostic instead of reading a live
  local. `str` is `[u8]`, so the value is a BYTE and not a code point: `"\xc3\xa9"[0]` is `195`.
  x86_64 only; the aarch64, riscv64 and wasm backends do not lower any `str` index yet and continue
  to stop loudly on all of them.
- `for x in <iterator>` now drives `next` instead of counting the iterable's first two words, so
  `for c in chars(s)` / `for c in s.chars()` walk a string's **code points** and `for part in`
  a `SplitIter` walks its pieces. Every spelling used to compile and run the backing view's BYTE
  length while yielding neither the code points nor the raw bytes — `"Aé€😀"` (4 code points,
  10 bytes) iterated 10 times and answered `65, 152, 0, 78, 0, 0, 0, 0, 0, 0` — and `next` was never
  called. The loop drives a copy, so a named iterator variable is not advanced behind your back, and
  the loop variable carries the payload type. A range, array, slice, `str` view, array global or
  `Vec` keeps the counted loop unchanged. An iterator whose `next` this form cannot yet call — a
  generic `next(K : type, …)`, as `alloc::hashmap::HashMapIter` declares, or a `next` that does not
  return `Option(T)` — is now **refused with a located diagnostic** instead of walked as a slice;
  drive it explicitly. One spelling is still wrong for an unrelated reason: `for c in iter(cur)`
  binds its iterator from an overloaded call, and such a binding is typed from the wrong overload
  (see the open follow-up), so it decodes with the wrong `next`.
- `std::os::env` now reads the complete process environment through the same growable
  `alloc::strbuf` image `std::os::args` uses, so a present variable whose value crosses the staging
  boundary is returned in full instead of appearing absent, and an exhausted allocator or failed read
  traps rather than being folded into `None`.
- `base::str` now publishes the `chars`, `iter`, and `next` functions required to consume the
  specification's `CharIter` protocol from an external package, in the qualified, bare and UFCS
  spellings; its representation and decoding behavior are unchanged, and `char_byte` stays private.
- Packed `[u8; N]` returns now extend to two machine words: a return of `N = 9..16` bytes is carried
  in two registers, indexed both after binding and directly on x86_64 and read directly on AArch64,
  and composes with fixed-array forwarding and fixed-array arguments on x86_64. `N = 1..8` keeps its
  existing one-word ABI, and a fixed-array return shape the compiler does not support is now refused
  with a located shape-specific diagnostic instead of falling through to scalar lowering.
- An equal-width aggregate `bitcast` used directly as a by-value struct ARGUMENT
  (`consume(bitcast(B, a))`) now passes the source aggregate's own block on x86_64 instead of passing
  its first word as a scalar, which the callee dereferenced as the block address — the reproducer
  died with a segmentation fault. An unequal bit width or a non-variable source in that position is
  rejected with a located diagnostic, and unsupported non-x86 aggregate bitcasts stay fail-loud.
- `alatyr fmt` now keeps the qualifier an enum-variant pattern was written with: `Result::Ok(h)` and
  `AllocError.OutOfMemory` come back qualified in both the expression- and statement-form arm
  renderers, instead of as a bare `Ok(h)` / `OutOfMemory`; a pattern written bare stays bare. The
  de-qualified text could stop compiling outright — the ambient standard-library prelude is injected
  by scanning the source for a bare `Result`, so deleting a file's last qualified spelling took
  `Arena`, `allocate` and `AllocError` out of scope while `fmt` still exited 0.
- `alloc::string::push` and `alloc::string::push_str` now report the **new byte length** of the
  string in their `Ok` arm, as the Stdlib appendix requires, instead of the number of bytes they
  appended: appending a 1-byte `char` to a 2-byte string answers `Ok(3)`, not `Ok(1)`, and
  `push_str("")` answers the unchanged length rather than `Ok(0)`. `AllocError` propagation and
  `alloc::strbuf`'s own appended-count convention are unchanged.
- A parenthesized generic type instance now works as a `bitcast` target: `unchecked bitcast(Box(P), p)`
  keeps the instantiated layout of `Box(P)` and moves the whole equal-width image on x86_64, instead of
  erasing the target so that every field of the bound local read zero. `alatyr fmt` keeps the type-arg
  group of such a target. Unsupported non-x86 aggregate bitcasts stay fail-loud.
- `alloc::vec::reserve` now returns `Err(AllocError.SizeTooLarge)` for a request it cannot represent
  in `usize` instead of aborting the process: the requested count `len + additional`, the capacity
  doubling, and the byte size handed to `allocate` are each computed with an explicit wraparound
  test. A wrapped count previously would have reported success for a request larger than the address
  space; a successful reserve, a no-op reserve, and a representable `OutOfMemory` are unchanged.
- `Arena.allocate` now returns `Err(AllocError.BadAlignment)` for an invalid alignment instead of
  accepting it: a non-power-of-two `align` used to produce a misaligned `Ok(Handle)` and `align = 0`
  trapped on a modulo by zero before any `Result` existed. A rejection leaves the bump cursor
  untouched; valid powers of two and the `OutOfMemory` path are unchanged.
- AArch64, RISC-V64 and WebAssembly no longer destroy the neighbouring narrow field when a field of a
  fixed-array element held in a struct field is written: the array literal is materialized at the
  element's byte-precise layout instead of one machine word per field. x86_64 was already correct.
- `HashMap(str, V)` now compiles and keys by string CONTENT: the structural `hash` derive gained the
  `Str` case it was missing (it fell through to a scalar conversion and refused the two-word view), and
  a `str` key parameter inside a monomorphized container instance now resolves its comptime type
  argument instead of being rejected. Equal-content views in distinct allocations are one key, through
  `insert`/`get`/`contains`/`remove` and across a rehash.
- AArch64 now emits module-qualified labels for named non-generic functions and direct qualified calls while preserving exact `@extern`/`@export` symbols.
- Aggregate bitcasts now reject packed records with unequal exact byte widths instead of accepting representations that only share a rounded machine-word count.
- Equal-width enum-to-enum `bitcast` bound to a local now preserves the discriminant and every
  payload word on x86_64 instead of copying the discriminant alone over a zeroed payload; unequal
  bit widths and non-variable sources are rejected with a located diagnostic.
- Aggregate `Slice(T)` parameter recovery now uses the complete source buffer instead of a fixed
  512-byte lookahead, so valid aggregate Slice field access beyond that boundary is recovered on
  x86_64 while unsupported non-x86 aggregate lowering remains fail-loud.
- `Result`/`Option` values can no longer be implicitly treated as their payload in explicitly
  annotated local bindings; invalid direct and inferred-local assignments now fail with located diagnostics.
- Semantic checking now rejects a wrong-typed value assigned through a fixed array of structs held in a struct field; deeper and pointer/slice-derived place paths remain separate work.
- Fixed runtime comparison conditions for materialized typed `comptime` `u64` locals so high-bit values
  use unsigned ordering while signed `i64` and ordinary runtime `u64` comparisons retain their paths.
- Fixed closed `comptime if` comparisons over typed high-bit `u64` values so branch selection uses
  unsigned ordering while signed `i64` controls retain signed ordering.
- Duplicate enum discriminants are now rejected by `check` on every target, instead of only by the
  x86_64 lower — the three non-x86 backends previously accepted and ran such a program.
- `CharIter` now bounds-checks its backing view in checked mode and rejects malformed UTF-8 instead of reading past the view or producing an out-of-range code point.
- Direct nested fixed-array parameters are now rejected with one located diagnostic before their malformed parameter ABI can reach lowering; full nested-array parameter support remains a follow-up.
- Fixed x86_64 silent wrong values when an inferred pointer's pointee type lies beyond the old
  512-byte source-recovery window; the scan is now bounded by the actual source-buffer length.
- Direct equal-width aggregate bitcasts used as small struct return values now preserve the source
  words instead of silently returning zero values on x86_64.
- `std::os::args` now reads the complete NUL-separated process command line, growing its arena-backed
  buffer instead of silently dropping arguments beyond the initial 64 KiB chunk.
- Unsupported `comptime if` codegen rejections now retain their source location through transparent `unchecked` conditions in multi-file builds without changing rejection semantics.
- Direct struct-field and explicitly typed local fixed-array-element assignments now enforce the
  declared destination type, rejecting silent `str`/`bool`-to-integer stores with located diagnostics.
- Direct user-defined brands now retain their nominal identity during semantic type resolution, so
  distinct brands with the same underlying layout are not treated as the same semantic type.
- `alatyr build --verbose` / `-v` now reports the selected manifest, profile, target, modules, and
  assemble/link outputs on stderr without changing the build artifact or machine-readable stdout.
- x86_64/Linux/ELF package targets with `Kind.shared_lib` now build a `lib<base>.so` artifact with
  the package's `pub`/`@export` surface and no executable entry point.
- Multi-target `plan` and `build --plan --target all` now emit one deterministic, target-qualified
  `plan.tsv` beside each selected target's artifacts.
- Direct builtin scalar conversions of named user aggregates without an in-scope `@convert` now
  fail at compile time with a located diagnostic on every backend instead of emitting an invalid
  aggregate-as-scalar conversion.
- Direct builtin scalar conversions of exact two-word tuple locals without an in-scope `@convert` now
  fail at compile time with the same located diagnostic instead of silently reading tuple word zero.
- The shared `ast` source recovery (assignment form, compound operator, declared type, no-initializer
  form) and the parser's no-initializer twin now scan to the published source extent instead of a
  fixed 512-byte window past the name. An assignment separated from its operator by a longer
  whitespace run stays an assignment for `sema`, `lower` and `fmt` alike and formatting preserves all
  eight compound spellings; a typed no-initializer local keeps its declared type, so a fixed-array
  local no longer collapses to one scalar word and read the wrong element; and a long declaration no
  longer absorbs the following statement or refuses the file. Every read in that recovery is
  bounds-checked against the source buffer instead of relying on allocator zero-fill.
- `alatyr build --quiet` / `-q` now suppresses the optional success summary while preserving the
  artifact, stdout, and exit status.
- Successful manifest-driven builds now print a deterministic profile, target and artifact summary to
  stderr while leaving stdout available for machine-readable output.
- The bounded scalar `comptime` binding slice now supports closed integer, boolean, and nullary
  user-enum values, while runtime-dependent initializers and unsafe rebinding cases fail loudly.
- WAT now materializes the bounded local scalar `comptime` slice, including literal values and
  `comptime if` conditions, instead of trapping on those programs.
- Unrecognised CLI commands and flags now produce invocation-level Config diagnostics naming the
  offending argument instead of a missing-source-file failure.
- Package setup failures now produce located Config diagnostics: `new` reports an occupied destination
  or missing name, and an explicitly empty `Package.source_dir` is rejected before codegen or linking.
- x86_64/Linux now supports direct code-point `jmp(label)` transfers to named `@label(name)` instructions inside `unchecked` scopes.
- The compiler now reports a controlled arena-initialization failure when an internal `mmap` fails,
  instead of dereferencing the kernel's negative errno result.
- `std::os::arena` now returns `Result(OsArena, IoError)` and maps zero-length and failed
  `mmap` requests before constructing an owning pointer.
- `alatyr fmt` now preserves bare `comptime match` expression arms and keeps the formatted source
  idempotent.
- `alatyr fmt` now preserves multi-segment qualified function return types and their following bodies.
- Ordinary source can no longer construct manifest-only `Package` or `Target` values; `check` and
  `build` now reject them with a located diagnostic.
- Fully comptime-known checked overflow in a direct scalar call argument now produces a located
  compile-time diagnostic before emission instead of compiling and trapping at runtime.
- Fully comptime-known checked overflow in an explicitly typed fixed-array element now produces a
  located compile-time diagnostic before emission instead of compiling and trapping at runtime.
- Declaration-level `when` guards now fold the selected package's `target.kind` and `target.code_size`
  consistently in `check` and `build`, excluding inactive duplicate declarations before name resolution.
- `alatyr fmt` now preserves and canonically emits valid `embed("path")` expressions without
  changing the embedded file bytes.
- Direct multidimensional fixed-array fields now fail loudly with a located diagnostic instead of
  compiling to a wrong value on nested indexing.
- Qualified reads of private module constants now report a located visibility diagnostic instead of
  the generic `invalid` message.
- `check` now agrees with `build` when rejecting direct multidimensional fixed-array fields.
- Unified sub-word scalar-width classification across parsing, formatting, lower layout, and WAT so
  `bits8`/`bits16`/`bits32` pointer casts preserve their intended width and format safely.
- Fixed silent wrong values when equal-width bitcasts target narrow signed, unsigned, or raw scalar
  types by preserving their low-width representation and canonicalizing the machine word on every
  backend.
- The pointee of a `ptr( [mut] T )` bitcast target is now recovered by one bounded, spacing-tolerant
  parse shared by every backend, so the permitted token spacing inside `ptr( … )` no longer widens a
  sub-word `deref` to a full machine word; the generic type-argument scan that feeds it is bounded by
  the published source extent instead of running past the buffer.
- Fixed ordinary scalar-field structs to use natural byte alignment, padding, and field offsets instead of one machine word per field.
- Fixed x86_64 silent wrong values when indexing arrays of narrow scalar structs by sharing the byte stride between literal initialization and indexed places.
- Fixed x86_64 wrong values when indexing a byte slice stored in a struct field by preserving its byte stride and data pointer.
- Fixed x86_64 silent wrong values when reading narrow fields through `Slice(struct)` elements.
- Fixed public `Option` helpers for niche-folded `Option(ptr(T))` values so they inspect the
  pointer-width representation instead of a two-word discriminant/payload layout.
- Fixed niche-folded `Option(ptr(str))` matches so payload bindings retain the pointee's two-word
  `str` view metadata.
- Fixed `run` so profile-looking program arguments after `--` cannot change the selected build profile.
- Fixed silent wrong values when indexing an ordinary byte array through a pointer-derived struct
  field on x86_64.
- Fixed x86_64 wrong matches and aggregate-call crashes for enum elements selected from struct array
  fields; unsupported pointer-derived and packed/byte-layout roots remain fail-loud.
- Statically known out-of-range indexes into fixed arrays now reject at compile time, including every
  index into `[T; 0]`, before any backend emits code.
- Made unsupported live `str`/view operands fail loudly instead of silently becoming an empty pair.
- Package targets with a non-default entry now reject unresolved declaration paths before invoking the linker.
- Made non-x86 entry exclusion explicit so backend wrappers cannot collide with a source `_start`.
- Fixed path dependencies whose source tree contains `lib/`: their modules now retain the dependency
  alias instead of being mistaken for ambient standard-library modules.
- Fixed qualified function-value aliases through nested module paths so direct calls resolve to the
  defining function instead of an undefined importing-module symbol.
- One-element listed projections after a bare module alias now parse as module imports.
- AArch64 now supports scalar nested field access through inferred homogeneous struct-array locals
  with runtime indices.
- RV64 now passes monomorphized `Slice(u64)` views to generic indexed writes without trapping.
- AArch64 now supports whole aggregate-element writes through inferred homogeneous struct-array locals
  with runtime indices.
- AArch64 and RV64 now compare concrete payload-less enum locals with `==` and `!=`.
- WAT now supports labeled `continue name` across statement-only `loop`, `while`, and `for` targets,
  including deferred cleanup for loops crossed by the transfer.
- WAT now supports `continue name` to a scalar-integer value-bearing `@label(name) loop`, including
  LIFO deferred cleanup across nested statement-only loops; unsupported value-loop result shapes remain
  fail-loud.
- WAT now rejects aggregate comptime-field projections loudly instead of loading an aggregate address
  as a scalar value.
- Explicit standard-byte tuple globals now reject before backend emission with a located diagnostic
  instead of reaching the unsupported word-based global representation.
- Immutable module-level aggregate initializers that call at runtime now reject before backend emission
  with a located diagnostic instead of silently becoming zero-initialized static storage.
- Undeclared bare type names used by package nested-module type builtins now reject with a located
  diagnostic before backend emission instead of silently producing a wrong layout-dependent value.
- Unknown bare nominal types in function signatures now reject with a located diagnostic before
  body checking or backend emission instead of silently taking scalar layout and ABI.
- Sema diagnostics for unbound names in compound expressions now report the offending expression's
  line instead of the enclosing declaration's line.
- Indexing a `str` element of a fixed `[str; N]` array (`arr[k][j]`) now reads the byte at offset `j`
  of the selected element. The form compiled cleanly and returned a word of the frame prologue
  instead: the result depended on neither the array, the outer index, nor the string bytes, so
  `arr[0][j]` and `arr[1][j]` were byte-identical and `["abc", "XYZ"]` answered `5` for both
  `arr[0][2]` and `arr[1][2]` where `99` and `90` were due. The same read through a typed
  `Slice(str)` view (`s[k][j]`) is fixed with it, a non-constant outer or inner index works, and an
  out-of-range byte index now traps against that element's runtime length like every other checked
  index. `str` is `[u8]`, so the value is a BYTE, not a code point. x86_64 only; aarch64, riscv64 and
  wasm do not lower this shape and continue to stop loudly on it. Indexing a string LITERAL directly
  is a separate defect and is unchanged here.

First public release in preparation. Nothing is tagged yet; the entries below start once it is.

Entries are added by the change that causes them, in its own commit — not gathered from the log at
release time, which is archaeology and gets the "would a user notice this" judgement wrong once the
measurement is a month old. `CONTRIBUTING.md` states it as a rule and the pull-request template
carries the box.

Where the current state actually stands is the open
[issues](https://github.com/alatyr-programming-language/compiler/issues), honestly and in detail —
including the open silent-wrong-value classes, the cross-backend coverage numbers, and what "ready"
would still require. Read those rather than inferring status from this file's emptiness.

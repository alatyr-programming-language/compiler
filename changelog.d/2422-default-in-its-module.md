- An omitted argument's default reads the names of the module that declares the function, also where the
  caller, or a local of it, has the same name for something else (Functions §5.1, §8). It took the caller's
  constant, function or local, a wrong value (#2422).
- This holds for a literal default that names a type parameter too: in `Option(T).Some(W)` and
  `P(T)(a = W, b = 2)` the value `W` is the declaring module's (#2422).
- `aarch64-ir` builds a call with such a default. It refused every one (#2422).
- Where a name in a default that takes the whole value of a module's struct, enum or array means something
  else at the call, the call is refused. It took the caller's value or read wrong memory (#2422).
- `S(b = 2, a = 4)` calls the function `S` of its module in parameter order, also where another module
  declares a struct `S`, and as a default (Functions §5.2, #2422).
- A type parameter in the type of a literal default (`Option(T).None`, `P(T)(a = 40)`) is not read as a
  value parameter; payload names of a `match` arm hide the module's values in the newly walked arms
  (Functions §5.1, Declarations §6.1, #2422).
- On aarch64, riscv64 and wasm two modules may each have an integer or `bool` constant of one name, also a
  computed one (`4 * 8`), or a scalar `mut` value of one type: each module reads its own. The entry module's
  answered for both (Modules §2, #2422).
- There two different texts, arrays, structs, enums or floats of one name still share one place. A read of
  the one that is not kept now traps where it runs; it gave the other module's value (#2422).
- On aarch64, riscv64 and wasm a call with named arguments is refused where such a default reads a value that
  a local of the caller, bound before the call, hides; for a default of another module also one bound later.
  `x86_64` and `aarch64-ir` build these calls (#2422).
- On aarch64 a struct or enum default of a function with type parameters is refused where a local that the
  call would read for the module's value is bound before it (#2422).

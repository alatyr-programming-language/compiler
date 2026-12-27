- **Comptime reflection reads the right member on every backend.** A `comptime for` variable keeps its own
  member inside a nested loop (#2371); a loop may call another generic at each member's type (#2372);
  `f.name` is a comptime `str` in a comparison, and on x86_64 as a value too, where the other backends still
  trap (#2373); `typeinfo(f.type)` is the member's type in a comptime `match` (#2374).
- **A comptime `match` used as a condition is the value of the first arm that covers the type** (#2367). A
  negated test, a wildcard and an arm below the first one came out inverted.
- **`typeinfo(X).fields.len`, `.variants.len` and `.n` are the count in value position too** (#2397), where
  x86_64 answered 0. A written type with no member list is refused with a located diagnostic.
- **`fmt` keeps the payload bindings of a comptime `match` arm** (#2374). It rewrote `Scalar(b, k) =>` to
  `Scalar =>`, which left the arm's body naming variables nothing binds.
- **A comptime `match` never picks an arm for a type the compiler did not read** (#2374). `typeinfo(typeof(v))`
  of a parameter, a local or a payload and an alias of a tuple or an array are resolved; a scrutinee that is
  not comptime-known is refused with a located diagnostic instead of taking the `_` arm.
- **`==` on a generic struct compares its fields** (`Box(u64)(v = 5, n = 6) == b`), where it crashed on x86_64
  when the struct's type parameter is named `T`, also in a generic function that writes the struct with its own
  parameter (`a : Two(T, u64)`). A field declared with a type built from that parameter (`v : Option(T)`) is
  refused; it did not link. A tuple, an array or a `brand(str)` as the struct's argument is as before.
- **A comptime loop that passes an array, a tuple or a `brand(str)` member to a generic function comparing two
  values of its type is refused** with a located diagnostic (#2372): the two would be compared by address.

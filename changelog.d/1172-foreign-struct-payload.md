- An enum payload whose struct or enum is declared in another module (`Arr(m::S)`, `Arr(alloc::vec::Vec(u64))`)
  is laid out by that declaration. The payload was sized as one word, and a `match` read wrong fields. A path
  to an alias of an enum or a view is not changed (#1172).

- An enum payload whose struct or enum is declared in another module (`Arr(m::S)`) is laid out by that
  declaration. The payload was sized as one word, and a `match` read wrong fields. A path with type
  arguments (`Arr(alloc::vec::Vec(u64))`) and a path to an alias of an enum or a view are not changed
  (#1172).

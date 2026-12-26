- An enum payload, a struct field or a parameter whose struct is declared in another module
  (`Arr(m::S)`, `Arr(alloc::vec::Vec(u64))`) is laid out by that declaration. The payload was sized as
  one word, and a `match` read wrong fields (#1172).

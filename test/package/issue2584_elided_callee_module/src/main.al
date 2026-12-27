take := fn(ar : ptr(mut Arena), x : u64, y : u64 = 2) -> u64 { x + y }
plain := fn(x : u64, y : u64 = 2) -> u64 { x + y }
far := one::far
bare := fn(ar : ptr(mut Arena)) -> u64 { take(40) }
none := fn(ar : ptr(mut Arena)) -> u64 { plain(40) }
path := fn(ar : ptr(mut Arena)) -> u64 { one::far(40) }
named := fn(ar : ptr(mut Arena)) -> u64 { far(40) }
## a parameter hides the function of its name (Declarations §6.1): no allocator is written into its call
id := fn(x : u64) -> u64 { x }
hidden := fn(ar : ptr(mut Arena), take : fn(u64) -> u64) -> u64 { take(42) }
main := fn() -> u64 {
  mut ar := Arena(base = unchecked bitcast(ptr(mut bits8), usize(4096)), cap = 0, off = 0)
  if bare(ptr(mut ar)) != 42 { return 1 }
  if none(ptr(mut ar)) != 42 { return 2 }
  if path(ptr(mut ar)) != 42 { return 3 }
  if named(ptr(mut ar)) != 42 { return 4 }
  if two::run(ptr(mut ar)) != 52 { return 5 }
  if hidden(ptr(mut ar), id) != 42 { return 6 }
  42
}
## Compiled alone (the corpus walk), this file names modules it does not have.
## expect: reject

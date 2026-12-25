Key := n::Id
rd := fn(p : Key) -> u64 { u64(p) }
main := fn() -> u64 {
  if u64(k::Id(16)) != 16 { return 1 }
  if rd(Key(9)) != 9 { return 2 }
  if rd(k::Id(8)) != 8 { return 3 }
  42
}
## Compiled alone (the corpus walk), this file names a module it does not have.
## expect: reject

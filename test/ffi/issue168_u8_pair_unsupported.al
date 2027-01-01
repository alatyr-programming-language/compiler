## Two u16 in an array: C packs them in one eightbyte and this compiler gives each a word, so the struct does not
## cross by value. Two u16 fields do (the row `u16_pair` of scripts/e2e.sh): a struct keeps those where C does.
Pair := struct { a : [u16; 2] }

take_pair := @extern @abi(c) fn(p : Pair) -> i64

main := fn() -> u64 {
  p := Pair(a = [7, 5])
  u64(take_pair(p))
}

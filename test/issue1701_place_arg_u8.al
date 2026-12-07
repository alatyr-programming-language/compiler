## #1701 — the same rule with a `u8` place for a `u64` `in out` parameter. On the parent `check`
## accepted it and every backend answered 40 after an 8-byte store into a 1-byte local.

put := fn(in out x : u64) { x = 40 }

main := fn() -> u8 {
  mut v : u8 = 2
  put(v)
  v
}
## expect: reject "type mismatch" "at line 8"

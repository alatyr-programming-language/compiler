## Issue #642 — `clamp` alone reaches the base prelude. Stdlib §1 injects the base tier unqualified and
## makes it available everywhere; no trigger of `cli::ambient_paths` named this function, so the file was
## refused (`check: unbound name`) unless an unrelated line spelled another prelude name.
main := fn() -> u64 {
  mut n : u64 = 41
  n = n + 1
  clamp(u64, 99, 1, n)
}
## expect: run 42

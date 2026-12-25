## #2287: `panic` ends the program with exit code 1 on every hosted target (Stdlib §4), not only on x86_64.
main := fn() -> u64 {
  panic("no way on")
  42
}
## expect: run 1

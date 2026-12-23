start := @export("tool12_exact_entry") fn() {
  exit(42)
}
## expect: reject

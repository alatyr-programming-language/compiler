## expect: reject
mut CALLS : usize = 1

helper := fn() -> usize {
  CALLS = CALLS + 1
  return 0
}
pub run_all := fn(n : usize) -> usize {
  h := helper()
  return base::two() + n + h + CALLS - 1
}

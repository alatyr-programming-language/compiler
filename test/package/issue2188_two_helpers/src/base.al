## expect: reject
mut CALLS : usize = 1

helper := fn() -> usize {
  return CALLS
}
pub two := fn() -> usize {
  return 2 + helper()
}

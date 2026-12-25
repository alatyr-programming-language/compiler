## Issue #2336: a part of the package; `package.al` states the case. A file of its own is no program.
## expect: reject
main := fn() -> u64 {
  v := b::mk(u64, 3)
  h := z::mk(u64, 1)
  return v.pk(u8, 5)
}

## Compiled alone (the corpus walk), this file names sibling modules that are not there.
## expect: reject
F := shapes::Fd
main := fn() -> i32 {
  p : Result(F, u64) = gen::wrap(F, F(x = -2))
  q : Result(shapes::Fd, u64) = gen::wrap(shapes::Fd, shapes::Fd(x = 44))
  mut r : i64 = 0
  match p { Ok(f) => { r = r + i64(f.x) }; Err(e) => { return 1 } }
  match q { Ok(f) => { r = r + i64(f.x) }; Err(e) => { return 2 } }
  i32(r)
}

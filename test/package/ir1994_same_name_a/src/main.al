## Compiled alone (the corpus walk), this file names sibling modules that are not there.
## expect: reject
main := fn() -> i32 {
  r : Result(a::F, u64) = gen::wrap(a::F, a::F(x = 42))
  match r { Ok(f) => { i32(f.x) }; Err(e) => { 1 } }
}

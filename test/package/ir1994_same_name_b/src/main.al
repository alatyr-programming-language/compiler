## Compiled alone (the corpus walk), this file names sibling modules that are not there.
## expect: reject
main := fn() -> i32 {
  r : Result(b::F, u64) = gen::wrap(b::F, b::F(x = 12, y = 30))
  match r { Ok(f) => { i32(f.x + f.y) }; Err(e) => { 1 } }
}

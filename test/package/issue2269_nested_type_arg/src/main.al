## Compiled alone (the corpus walk), this file names sibling modules that are not there.
## expect: reject
mk := fn(n : u64) -> Result(u64, shapes::codes::Er) {
  e := shapes::codes::Er.Other(n)
  Result(u64, shapes::codes::Er).Err(e)
}
rd := fn(r : Result(u64, shapes::codes::Er)) -> u64 {
  match r {
    Ok(v) => { 0 }
    Err(e) => { match e { Other(c) => { c }; Bad => { 1 } } }
  }
}
main := fn() -> u64 { rd(mk(42)) }

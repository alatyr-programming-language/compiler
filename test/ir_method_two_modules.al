## A method two library modules declare as generics (`unwrap` and `expect` of `Option` and of `Result`): the
## receiver's type decides which one is called (Functions §1.4), in the shared IR.
half := fn(x : u64) -> Option(u64) {
  if x % 2 == 1 { return Option(u64).None }
  Option(u64).Some(x / 2)
}
third := fn(x : u64) -> Result(u64, u8) {
  if x % 3 != 0 { return Result(u64, u8).Err(1) }
  Result(u64, u8).Ok(x / 3)
}
main := fn() -> u64 {
  a := half(40).unwrap()
  b := third(60).expect("sixty divides by three")
  o := third(6)
  a + b + o.unwrap()
}
## expect: run 42

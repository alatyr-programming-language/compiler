pub mk := fn(x : u64) -> kinds::Er {
  if x == 0 { return kinds::Er.A }
  kinds::Er.B(x)
}
pub rk := fn(x : u64) -> Result(u64, kinds::Er) {
  if x == 0 { return Result(u64, kinds::Er).Err(kinds::Er.A) }
  Result(u64, kinds::Er).Ok(x)
}
## Compiled alone (the corpus walk), this module file is a program with no entry declaration,
## which is a Codegen-stage diagnostic before the linker (Manifest §3.2, TOOL-12).
## expect: reject

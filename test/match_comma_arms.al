## e2e: `;`-separated EXPRESSION-match arms, in value position: an INTEGER match bound to a local, an
## integer match on a LITERAL scrutinee, and a STR-literal match. These were written with commas (hence
## the file's name) and once sent the parser into unbounded recursion; a comma after an arm is now a Parse
## diagnostic (Grammar §3.7, SYN-8, #1528), held by `reject_arm_comma_*.al`.
classify := fn(s : str) -> u64 {
  return match s { "fn" => 10; "return" => 20; _ => 1 }
}
pick := fn(n : u64) -> u64 {
  r : u64 = match n { 1 => 5; 2 => 7; 3 => 9; _ => 0 }
  return r
}
main := fn() -> u64 {
  ## integer expression-match, `;` arms, bound to a local
  a := pick(2)          ## 7
  b := pick(3)          ## 9
  z := pick(99)         ## 0 (wildcard)
  ## integer match on a LITERAL scrutinee
  lit : u64 = match 3 { 1 => 100; 3 => 6; _ => 0 }   ## 6
  ## str-literal match in value position
  s := classify("fn") + classify("x")           ## 10 + 1 = 11
  a + b + z + lit + s + 9                        ## 7 + 9 + 0 + 6 + 11 + 9 = 42
}
## expect: run 42

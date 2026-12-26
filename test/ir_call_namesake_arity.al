## Shared IR: a generic call written with its type argument, beside a non-generic function of the same name
## in another module that takes another number of arguments: `eq` of `base::derive`, over the fields of a
## struct, and `alloc::string::eq` (Functions §2.4; #1994).
In := struct { a : u64, b : u64 }
Out := struct { p : In, n : u64 }
main := fn() -> u64 {
  o := Out(p = In(a = 3, b = 4), n = 9)
  q := Out(p = In(a = 3, b = 4), n = 9)
  z := Out(p = In(a = 3, b = 5), n = 9)
  if not eq(Out, o, q) { return 1 }
  if eq(Out, o, z) { return 2 }
  42
}
## expect: run 42

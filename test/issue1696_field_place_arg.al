## e2e — #1696: a struct field bound to an `in out` parameter. Memory §1.6 makes a field access whose
## base is a place a place-expression, and Functions §2.3 binds an `in out` parameter by such a place,
## read and written in place. MEASURED on the parent (native x86_64, Stage1 of the base): the program
## died with SIGSEGV (139) on x86_64, the legacy lowering passing the field's VALUE where the callee
## stores through an address. The shared IR now passes the field's address:
##   1 a field at a non-zero offset of a local struct (`s.b`)
##   2 a field at offset 0 of the same struct (`s.a`)
##   3 a field of an element of an array of structs (`xs[1].a`)
## wasm keeps `main` legacy, whose callee traps at the write (#1692).
## spec: Functions §2.1, §2.3; Memory §1.6, §3.2, §3.3
## expect: run 42
S := struct { mut a : u64, mut b : u64 }
put := fn(in out x : u64) { x = x + 40 }

main := fn() -> u64 {
  mut s := S(a = 1, b = 2)
  put(s.b)
  if s.b != 42 or s.a != 1 { return 1 }
  put(s.a)
  if s.a != 41 or s.b != 42 { return 2 }
  mut xs : [S; 2] = [S(a = 3, b = 4), S(a = 5, b = 6)]
  put(xs[1].a)
  if xs[1].a != 45 or xs[1].b != 6 or xs[0].a != 3 { return 3 }
  s.b
}

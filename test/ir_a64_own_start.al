## `aarch64-ir` (#2190) on a program that declares `_start` before its generics. The verb writes its own
## `_start` and never emits this one, and the instances' declaration indices must still name `fst` and `snd`
## and not their neighbours. x86_64 runs the declared `_start`.
_start := fn() { exit(main()) }
fst := fn(T : type, a : T, b : T) -> T { a }
snd := fn(T : type, a : T, b : T) -> T { b }
main := fn() -> u64 { fst(u64, 40, 1) + snd(u64, 9, 2) }
## expect: run 42

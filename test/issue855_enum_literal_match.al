## #855: match an enum literal directly.
F := enum { X(u64), Y }
main := fn() -> u64 { match F.X(42) { X(v) => { return v }; Y => { return 1 } }; 2 }
## expect: run 42

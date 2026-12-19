## #1837 / Functions §2.1, §4.1 — an immutable module-level struct global passed by value (an `in`
## argument, logically by value). x86_64 laid down no storage for it and its legacy emitter passed the
## address 0, a SIGSEGV (139); the shared IR now builds the global's literal into a fresh object where
## it is read. The issue's signed narrow-field variant (`struct { a : i8, g : u64 }`) is not here: the
## IR refuses a padded struct parameter, so that caller stays legacy and still dies (#1837 residual).
S := struct { a : u64, g : u64 }
G : S = S(a = 5, g = 9)
id := fn(s : S) -> u64 { s.g }
main := fn() -> u64 {
  if id(G) != 9 { return 1 }
  42
}
## expect: run 42

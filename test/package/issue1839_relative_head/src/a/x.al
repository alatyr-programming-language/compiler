pub Node := struct { b : u64, a : u64 }
pub Color := enum { Red(u64), Blue(u64) }
## Compiled alone (the corpus walk), this file is a module of the package and no program.
## expect: reject

## `m`'s own generic `pick` answers its second argument; the root's answers the first.
pick := fn(T : type, a : T, b : T) -> T { b }
pub wide := fn(a : u64, b : u64) -> u64 { pick(u64, a, b) }
pub narrow := fn(a : u8, b : u8) -> u8 { pick(u8, a, b) }
## Compiled alone (the corpus walk), this module file is a program with no entry declaration,
## which is a Codegen-stage diagnostic before the linker (Manifest §3.2, TOOL-12).
## expect: reject

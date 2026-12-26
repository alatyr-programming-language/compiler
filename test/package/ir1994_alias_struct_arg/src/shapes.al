## Compiled alone (the corpus walk), this module file is a program with no entry declaration,
## which is a Codegen-stage diagnostic before the linker (Manifest §3.2, TOOL-12).
## expect: reject
## Part of the package `ir1994_alias_struct_arg` (see its `package.al`): the aliased struct.
pub Fd := struct { x : i32 }

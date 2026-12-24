## Compiled alone (the corpus walk), this module file is a program with no entry declaration,
## which is a Codegen-stage diagnostic before the linker (Manifest §3.2, TOOL-12).
## expect: reject
## Part of the package `ir1994_same_name_a` (see its `package.al`): the two-word `F`.
pub F := struct { x : i64, y : i64 }

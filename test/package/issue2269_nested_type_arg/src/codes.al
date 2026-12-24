## Part of the package `issue2269_nested_type_arg` (see its `package.al`): the root module of the same name.
## Compiled alone (the corpus walk), this module file is a program with no entry declaration,
## which is a Codegen-stage diagnostic before the linker (Manifest §3.2, TOOL-12).
## expect: reject
pub Er := enum { Bad, Other(u64) }

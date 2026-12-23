- An executable with no default entry declaration is refused with a located Codegen diagnostic before
  the assembler or linker runs, on `build`, `run` and the direct `wat`/`aarch64`/`riscv64` verbs; a
  false `when` guard, a `@test` description and a value never take the entry from a callable `main`
  (Manifest appendix §3.2, TOOL-12, #3).

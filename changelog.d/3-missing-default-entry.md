- An executable with no default entry declaration is refused with a located Codegen diagnostic before
  the assembler or linker runs, on `build` and `run`, and on the direct `wat`/`aarch64`/`riscv64` verbs
  for a source file; those verbs do not check a package yet. The entry diagnostic names the selected
  Target's `entry` field. A `@test` description, a value, or a declaration whose `when` guard compares
  a `target` projection that is false never takes the entry from a callable `main`; under the direct
  `wat` verb `target.arch`, `os`, `env`, `container`, `startup` and `subsystem` now equal no variant
  (Manifest appendix §3.2, TOOL-12, TOOL-27, #3).

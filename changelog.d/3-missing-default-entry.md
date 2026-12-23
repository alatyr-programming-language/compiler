- An executable with no default entry declaration is refused with a located Codegen diagnostic before
  the assembler or linker runs, on `build` and `run`, and on the direct `wat`/`aarch64`/`riscv64` verbs
  for a source file; those verbs do not check a package yet. The GAS dump and `-o` are checked too,
  for a package only when its Target has the default entry; they still ignore a written one (#2205). The entry diagnostic names the
  selected Target's `entry` field. A `@test` description, a value, or a declaration whose `when` guard
  compares a `target` projection that is false never takes the entry from a callable `main`. For a
  source file under the direct `wat` verb, the type check and the entry check treat `target.arch`, `os`,
  `env`, `container`, `startup` and `subsystem` as equal to no variant (Manifest appendix §3.2, TOOL-12,
  TOOL-27, #3).

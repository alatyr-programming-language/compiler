## Issue #1839 — a `module` line starts another scope in the same file (Modules §3). `src/main.al` declares a
## struct `Node` in module `m` and an alias `Node := Leaf` in module `main`; each module's `Node` is its own, and
## a literal through the alias binds its fields by name (Types §9.3).
## `alatyr fmt` deletes `module` lines (#654), so a program that needs them does not compile once formatted.
## `n` keeps `src/main.al` from being a program of its own, which `scripts/fmt_corpus.sh` would format and run.
## spec: Modules §3, §4.1; Types §9.3
app := Package(
  version = "0.1.0",
  source_dir = "src",
  target_dir = "target",
  targets = [
    Target(
      arch = Arch.x86_64,
      os = Os.linux,
      env = Env.gnu,
      container = Container.elf,
      kind = Kind.executable,
      output = "issue1839-module-line-scope",
    ),
  ],
)
## expect: run 42

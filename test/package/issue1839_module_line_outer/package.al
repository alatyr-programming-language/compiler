## Issue #1839 — below a `module` line a name the line's module does not declare is the file module's own, never
## another module's `pub` declaration of that name: `Leaf` and `Ev` in `module inner` of `src/m.al` are `m`'s, not
## `n`'s, whose fields and variants stand in the other order. In `src/s.al` the text `module n` inside a string
## literal is no such line. `alatyr fmt` deletes `module` lines (#654).
## spec: Modules §3; Types §9.3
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
      output = "issue1839-module-line-outer",
    ),
  ],
)
## expect: run 42

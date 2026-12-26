## Issue #1839 — an alias of a type is erased (Modules §4.1) and is no value on any backend. wasm wrote the alias
## `Node := Event` as a float global, reading the `E` of `Event` as an exponent, and the module did not
## assemble; `hue` is a local in `main`, not `m`'s alias of that name.
## spec: Modules §4.1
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
      output = "issue1839-alias-no-value",
    ),
  ],
)
## expect: run 42

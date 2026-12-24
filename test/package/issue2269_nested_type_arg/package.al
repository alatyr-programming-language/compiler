## #2269: a type argument may name a type of a nested user module (`shapes::codes::Er`). `codes::Er` at
## the root is a different type with the variants in another order: a lookup that dropped a path
## segment would take it and answer 1.
## expect: run 42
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
      output = "issue2269_nested_type_arg",
    ),
  ],
)

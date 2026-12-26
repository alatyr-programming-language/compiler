## #1994: a struct type argument written through an alias (`F := shapes::Fd`) is the same type as the
## qualified name, so `gen::wrap(F, …)` and `gen::wrap(shapes::Fd, …)` share one instance, which the
## shared IR builds with `Result(T, u64)` read at the struct.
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
      output = "ir1994_alias_struct_arg",
    ),
  ],
)

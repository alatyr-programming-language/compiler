## #1916 (Declarations §5, §6.1): a module's own alias `x := y` binds `x` in the inner scope, so in `a`
## the head `x` is the module `y`, not the root's module `x`.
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
      output = "issue1916_alias_before_module",
    ),
  ],
)

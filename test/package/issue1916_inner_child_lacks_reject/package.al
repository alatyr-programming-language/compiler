## #1916 (Declarations §5, MOD-16): inside `a` the head `x` is `a::x`, which declares no `f`. The root's
## `x::f` does not stand in for it.
## expect: reject "unbound name" "at line 3"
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
      output = "issue1916_inner_child_lacks_reject",
    ),
  ],
)

## #1916, #1752 (Declarations §5, MOD-16): inside `a` the head `x` is the child `a::x`, the innermost
## scope that binds it, though the package root has an `x` too. From the root it is the root's `x`, and
## `y`, which only the root binds, is reached from `a` as well.
##   a::go: a::x::f 30 + y::h 2;  main: x::f 10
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
      output = "issue1916_inner_child_first",
    ),
  ],
)

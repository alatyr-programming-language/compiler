## #1916 (Declarations §5, MOD-16): a call through the head `x` inside `a` is judged against `a::x::f`, which takes
## two arguments, though the package root has an `x::f` of one. The parent refused the call against the root's.
##   a::go: 36 + 2;  main: x::f 3 + 1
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
      output = "issue1916_child_call_over_root",
    ),
  ],
)

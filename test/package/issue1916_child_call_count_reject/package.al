## #1916 (Declarations §5, MOD-16; Functions §2.1): `x::f(40)` inside `a` calls the child `a::x::f`, which takes
## two arguments. The parent refused the head itself.
## expect: reject "leaves parameter `q` unbound" "at line 3"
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
      output = "issue1916_child_call_count_reject",
    ),
  ],
)

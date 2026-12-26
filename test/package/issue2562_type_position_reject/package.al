## Issue #2562, Declarations §6 — `main`'s `take(T : type, v : Box)` is called with a name nothing declares.
## The parent accepted it: it took the second argument for a type, as in `pool`'s `take(self, T : type, …)`.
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
      output = "issue2562-type-position-reject",
    ),
  ],
)
## expect: reject "unbound name" "at line 4"

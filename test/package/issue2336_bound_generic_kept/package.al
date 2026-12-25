## Issue #2336 / Declarations §6.1, Modules §4.1 — a name bound in scope is the function a call runs, whatever
## the receiver's type: an import (`id := z::id`), a module alias (`m := z`), a re-export (`y::id`), and a
## child module's import over its ancestor's own `id` (`geo::child`). An import of an ancestor
## counts as well (`hub`, called in `hub::leaf`). `z::id` answers 1, `b::id` 17.
##
## Parent e120af55 (x86_64): exit 170, `b::id` ran every time.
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
      output = "issue2336-bound-generic-kept",
    ),
  ],
)
## expect: run 42

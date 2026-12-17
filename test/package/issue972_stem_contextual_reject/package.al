## Issue #972 / spec MOD-18 — `scoped` is a contextual keyword (Grammar §2.3; MEM-1): an ordinary
## identifier outside its position, so `src/scoped.al` compiled alone is a manifest-less root and runs.
## MOD-18 (Modules §1; pinned spec 1.15.0) makes a scanned contextual-keyword stem ill-formed, so inside
## the package the compiler refuses `src/scoped.al` with a located diagnostic.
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
      output = "issue972-stem-contextual-reject",
    ),
  ],
)
## expect: reject "src/scoped.al" "segment `scoped`, a contextual keyword"

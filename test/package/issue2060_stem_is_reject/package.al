## Issue #2060 / spec MOD-18 — `is` is a contextual keyword (Grammar §2.3; CF-12): an ordinary
## identifier outside an `if`/`while` pattern condition, so `is.al` compiled alone is a manifest-less
## root and runs. MOD-18 (Modules §1; pinned spec 1.15.0) makes a scanned contextual-keyword stem
## ill-formed, so inside a package the compiler refuses `src/is.al` with a located diagnostic.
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
      output = "issue2060-stem-is-reject",
    ),
  ],
)
## expect: reject "src/is.al" "segment `is`, a contextual keyword"

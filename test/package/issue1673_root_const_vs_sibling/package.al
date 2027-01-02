## Issue #1673 — an unqualified `K` in the root module is the root's own `K` (1), and `m::K` is the
## sibling's (41): Declarations §5, Modules §4.1. 41 + 1 = 42. x86_64 once read the sibling's `K` for the
## bare name too and answered 82; it answers 42 now, and so do aarch64, riscv64 and wasm for the package.
## Given `src/main.al` itself, those three read the ROOT's `K` for `m::K` and answer 2: rows of
## scripts/known-deviations.tsv under #1673, which stays open.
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
      output = "issue1673-root-const-vs-sibling",
    ),
  ],
)
## expect: run 42

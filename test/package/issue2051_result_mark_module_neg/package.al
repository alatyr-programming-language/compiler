## Issue #2051 / Control Flow §5.2, Modules §1 — module `b` binds an aggregate `match` with a payload literal,
## which is refused at its literal. The parser remembered where the last function result began across files,
## and `return y` in module `a` has the token index of that `match`: the refusal was lost and the program
## answered 3 for 6 on x86_64. Expected: check and build rc 1, located at line 3 of `b`.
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
      output = "issue2051-result-mark-module-neg",
    ),
  ],
)
## expect: reject "whose value is a `str`, a struct or another aggregate" "at line 3"

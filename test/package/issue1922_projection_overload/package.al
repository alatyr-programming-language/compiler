## #1922 control, Functions §1.4 (FN-7) — a projected function and a declared one of the same name form an
## overload set when their parameter signatures differ, so `twice` is no duplicate here; and a name `helper`
## declares but `main` does not project (`half`) is in another scope. 40 + 2 = 42.
## A bare call of `twice` does not resolve yet (#2248), so the call is qualified.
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
      entry = "_start",
      output = "issue1922-projection-overload",
    ),
  ],
)
## expect: run 42

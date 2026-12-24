## #1922 control, Functions §1.4 (FN-7) — a projected function and a declared one of the same name form an
## overload set when their parameter signatures differ, so `twice` is no duplicate here, and neither is
## `thrice`, which `helper` binds as an alias of `inner::thrice` (MOD-4). A name `helper` declares but `main`
## does not project (`half`) is in another scope, also when a comment inside the list says it.
## 40 + 2 = 42. A bare call of `twice` does not resolve yet (#2248), so the calls are qualified.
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

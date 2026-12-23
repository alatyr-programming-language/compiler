## Issue #2216 — an enum named through a sibling module inside a nested module. `kinds::Er` in `geo::os`
## is `geo::kinds::Er` (Modules §3, Declarations §5: an ancestor's items are in scope in every
## descendant, the nearest scope first), not the root module `kinds`'s own `Er`, whose `B` carries no
## payload. Before, the payload was sized as no words and lost (2 for 42 in `one`), and the instance
## `Result(u64, kinds::Er)` was refused.
## one 40 + 2, two 30 + 12, 84 - 42 = 42.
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
      output = "issue2216-sibling-enum",
    ),
  ],
)

one := fn() -> u64 {
  r := geo::os::mk(40)
  match r { A => { return 1 }; B(x) => { return x + 2 }; _ => { return 3 } }
}

two := fn() -> u64 {
  s := geo::os::rk(0)
  match s {
    Result::Ok(v) => { return 5 }
    Result::Err(e) => { match e { A => { return 6 }; B(x) => { return x + 12 }; _ => { return 7 } } }
  }
}

main := fn() -> u64 { one() + two() - 42 }
## spec: Modules §1, §3; Declarations §5, §6.1
## expect: run 42

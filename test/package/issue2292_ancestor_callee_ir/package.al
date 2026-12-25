## Issue #2292: a bare call to a function an ANCESTOR module declares or imports is built through the
## shared IR (Modules §3, MOD-16), although other modules declare the same name. `other` declares every
## name too, with an answer that would change the total. Expected exit 42:
##   geo::child       `near(1)` 11 (`geo`'s private one), `own(1)` 6 (its own, shadowing `geo`'s),
##                    `imp(1)` 8 (its alias of `lib`'s, shadowing `geo`'s);
##   geo::child::leaf the same three, `geo`'s `near` through two levels and `geo::child`'s own `own` and
##                    alias `imp`, nearer than `geo`'s;
##   geo::tag         `near` and `only` are its brands, which shadow `geo`'s functions, `only` the one function
##                    of its name; `geo::tag::deep` reads the brand `near` of `geo::tag`: 2 each, so `main`
##                    takes 14 off the 56.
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
      output = "issue2292-ancestor-callee-ir",
    ),
  ],
)
## expect: run 42

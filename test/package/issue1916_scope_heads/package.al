## #1916 (Declarations §5, MOD-16; Modules §5): the head of a `::` path resolves from the innermost
## enclosing module scope that binds it. The parent refused each of these heads as not in scope:
##   * `geo` calls its own child `child::run`, spelled bare;
##   * `geo::child` calls its sibling `vec::g`, and itself, `child::k`;
##   * `geo::child` builds a type of its sibling. A constant's head is held in scripts/e2e.sh
##     (issue1916_const_heads).
## expect: run 42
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
      output = "issue1916_scope_heads",
    ),
  ],
)

## #2210 — the rest of a C variadic (`args : ...`, Functions §7.3) in `call_c`. The callees are this program's
## own `@export`s with every parameter named: on Linux a variadic call passes the rest in the same registers.
## On `mac` the rest goes on the stack (ABI appendix §4.4), which `check_a64_macho_variadic` reads in the text.
app := Package(
    version = "0.1.0",
    source_dir = "src",
    target_dir = "target",
    targets = [
      Target(name = "host", arch = Arch.x86_64, os = Os.linux, env = Env.gnu, container = Container.elf, entry = "_start", output = "issue2210_c_variadic"),
      Target(name = "linux", machine = Machine.Linux(Arch.x86_64), entry = "_start", output = "issue2210_c_variadic"),
      Target(name = "mac", machine = Machine.Macos(Arch.aarch64), entry = "_start", output = "issue2210_c_variadic")
    ]
)

_start := fn() {
  r := main::main()
  exit(r)
}
## expect(x86_64): run 42
## expect(aarch64): run 42
## expect(riscv64): run 42

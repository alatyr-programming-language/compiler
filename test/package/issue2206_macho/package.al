## expect: run 42
## #2206 — one program for two machines: `aarch64-ir` writes GNU `as` text for `linux` and Apple `as` text
## for `mac`. It has what the two spell differently: a call into another module, a generic instance, a
## module global, a string literal and local labels. The compiler refused `mac` before.
app := Package(
    version = "0.1.0",
    source_dir = "src",
    target_dir = "target",
    targets = [
      Target(name = "host", arch = Arch.x86_64, os = Os.linux, env = Env.gnu, container = Container.elf, entry = "_start", output = "issue2206_macho"),
      Target(name = "linux", machine = Machine.Linux(Arch.x86_64), entry = "_start", output = "issue2206_macho"),
      Target(name = "mac", machine = Machine.Macos(Arch.aarch64), entry = "_start", output = "issue2206_macho")
    ]
)

_start := fn() {
  r := main::main()
  exit(r)
}

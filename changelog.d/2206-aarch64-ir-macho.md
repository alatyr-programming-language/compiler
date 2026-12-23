- **`alatyr aarch64-ir` writes Mach-O assembler text for a package whose target is `Machine.Macos` (#2206).**
  Apple's `as` takes it and `ld -lSystem -e __start` links it. An `@abi(syscall)` declaration the
  program calls is refused (ABI appendix §5). The verb refused the target before.

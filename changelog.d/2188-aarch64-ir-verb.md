- **`alatyr aarch64-ir <file.al | package.al>` emits an AArch64 program from the shared IR alone (#2188).**
  Two modules of a package may each have a function of the same name: the `aarch64` verb drops every
  module but the entry one of such a package, and its program traps at the first call into another module.
  A function the IR path does not support is a located line on stderr, with nothing on stdout and exit
  status 1. The `aarch64` verb is unchanged.

## #1983 / ABI appendix §3.3 (TOOL-31): the entry prologue terminates the process with the body's
## result, and with 0 when the body has no result. This `main` declares no result and leaves 42 in
## the result register; the program must still exit 0.
main := fn() {
  x : u64 = 42
}
## expect: run 0

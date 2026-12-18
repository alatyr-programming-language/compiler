## e2e — #2065: a `{}`-template `std::fmt::print` as the LAST statement of a no-result function (main
## included) is expanded like any other `print` statement (Functions §7.1). It failed at link with an
## undefined `std__fmt__print` on x86_64, because the trailing expression of a no-result fn was emitted
## as a plain call to the variadic fn. Prints "k = 42" then "done" and exits 0 (TOOL-31).
say := fn() {
  k : u64 = 42
  std::fmt::print("k = {}\n", k)
}
main := fn() {
  say()
  std::fmt::print("done\n")
}
## expect: run 0

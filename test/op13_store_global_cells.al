## #2056: `G[i] = v` into a module-global run of one-word cells, the place the IR already reads
## (`ib_bx_index_global`, #1865), is built by the shared IR: a runtime index (`put`) is `bound i, N` +
## `gep` from `addr @G`, a literal one (`main`) a `store` at `i * 8`. The order is OP-10's (index, value,
## check, store); this program is order-neutral because x86_64 still emits it legacy (its selector
## declines `addr @G` of an array, #2088), so its value alone cannot tell the paths apart: the e2e check
## `check_ir_store_global` asserts both functions are Built (the parent refused each at
## `stmt IndexAssign`) and that the twins select `put`.
mut G : [u64; 4] = [0, 0, 0, 0]
put := fn(i : u64, v : u64) {
  G[i] = v
}
main := fn() -> u64 {
  put(1, 40)
  G[3] = 2
  put(0, G[1] + G[3])
  G[0]
}
## expect: run 42

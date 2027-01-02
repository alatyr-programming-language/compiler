## selfhost::ir::rawins — the machine instructions the program writes itself (Assembly Correspondence; #1992).
##
## `raw` stands for ONE instruction statement of the source: `movq(rax, 60)`, `syscall()`, `asm("…")`. Which
## registers it reads and writes only its text says, and `as` alone checks that text (§4), so the IR carries
## the source node and the target's own writer turns it into one line of assembly (§3, one to one). A target
## without that writer refuses the op, and with it the function.
##
## A register keeps a value from one instruction to the next only when nothing stands between them: every
## selector uses registers of its own choice for the other ops. So all the `raw` ops of a function follow one
## another, but for the bounds of `unchecked` regions, and none stands in a loop, whose next turn would come back
## to them (V8).
##
## An `@abi(naked)` function (Functions §6.4) is a function of `raw` ops alone. It has no result and no `ret`:
## its own instructions leave it. A target that writes `raw` gives such a function no frame.
## (A child module of `ir`, like `build_never`; the hooks stand in `src/ir.al` and `src/ir/build.al`.)
(Expr) := ast

pub op_is_raw := fn(o : Op) -> bool {
  match o {
    OpRaw => { true }
    ## wildcard-ok: asks for ONE op among all of `Op`; a new op is no machine instruction of the source
    _ => { false }
  }
}
## The `raw` op of the instruction statement `e`, written at source offset `span`.
pub raw_inst := fn(e : ptr(Expr), span : usize) -> IrInst {
  mut it := inst0(Op.OpRaw)
  ## unchecked-ok: the node's address as a word, which `raw_node` alone reads back.
  im := o_imm(i64(ptr_word(unchecked bitcast(ptr(mut u8), e))))
  set_a(it, im)
  set_span(it, span)
  it
}
## The instruction statement a `raw` op stands for.
pub raw_node := fn(ip : ptr(mut IrInst)) -> ptr(Expr) {
  ## unchecked-ok: the word `raw_inst` made of a node's address.
  unchecked bitcast(ptr(Expr), usize(i_av(ip)))
}
op_is_end := fn(o : Op) -> bool {
  match o {
    OpEnd => { true }
    ## wildcard-ok: asks for ONE op among all of `Op`
    _ => { false }
  }
}
rk_is_unch := fn(k : RegionK) -> bool {
  match k { RkUnch => { true }; RkBlock | RkLoop | RkIf | RkNone => { false } }
}
## The region the `end` at position `at` closes; `RkNone` when nothing opened it.
closes := fn(f : ptr(mut IrFn), at : usize) -> RegionK {
  mut depth : usize = 0
  mut i := at
  while i > 0 {
    i = i - 1
    o := i_op(fn_inst(f, i))
    rk : RegionK = op_region(o)
    match rk {
      RkNone => { if op_is_end(o) { depth = depth + 1 } }
      RkBlock | RkLoop | RkIf | RkUnch => { if depth == 0 { return rk }; depth = depth - 1 }
    }
  }
  RegionK.RkNone
}
## Whether a `raw` op may stand at position `at` of `f`: no loop is open there, and either there is none before
## it or only the bounds of `unchecked` regions, which are no code, separate it from the last one.
pub raw_place_ok := fn(f : ptr(mut IrFn), at : usize) -> bool {
  mut near := true
  mut depth : usize = 0
  mut i := at
  while i > 0 {
    i = i - 1
    o := i_op(fn_inst(f, i))
    if op_is_raw(o) { return near }
    rk : RegionK = op_region(o)
    match rk {
      RkNone => {
        if op_is_end(o) {
          depth = depth + 1
          ck : RegionK = closes(f, i)
          if not rk_is_unch(ck) { near = false }
        } else { near = false }
      }
      RkBlock | RkLoop | RkIf | RkUnch => {
        if not rk_is_unch(rk) { near = false }
        if depth != 0 { depth = depth - 1 } else { match rk { RkLoop => { return false }; RkBlock | RkIf | RkUnch | RkNone => {} } }
      }
    }
  }
  true
}
op_is_fn_addr := fn(o : Op) -> bool {
  match o {
    OpFnAddr => { true }
    ## wildcard-ok: asks for ONE op among all of `Op`
    _ => { false }
  }
}
## Whether `f` holds a `raw` op and takes the address of a function too. A body may bind an instruction to a local
## (`syscall := x86_64::syscall`), and the builder takes a function's name for the one function of that name
## wherever it is, so what such a local holds is not known here. The function stays with the older emitter.
pub raw_beside_fn := fn(f : ptr(mut IrFn)) -> bool {
  mut raws := false
  mut fns := false
  for i in 0..fn_ninst(f) {
    o := i_op(fn_inst(f, i))
    if op_is_raw(o) { raws = true }
    if op_is_fn_addr(o) { fns = true }
  }
  raws and fns
}
names_node := fn(k : OpndK) -> bool {
  match k { OkImm => { true }; OkNone | OkVReg | OkFrame | OkSym | OkFn | OkLabel | OkLit => { false } }
}
## V8 for the `raw` op at position `at`: it names an instruction, gives no value and stands in its run.
pub raw_ok := fn(f : ptr(mut IrFn), ip : ptr(mut IrInst), at : usize) -> bool {
  if not names_node(i_ak(ip)) or i_av(ip) == 0 or not no_dst(ip) or i_n(ip) != 0 { return false }
  raw_place_ok(f, at)
}

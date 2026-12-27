## selfhost::ir::build::why — the cause behind a refused place, slice or name (#1992; docs/ir.md §7.2): what
## the refused expression is rooted in, so the census ranks shapes rather than one label per AST node.
##
## A child of `ir::build` (Modules §3): it reaches the `ib_*` helpers by bare name. It only names a refusal;
## no answer here decides what is built.
(Expr, Stmt) := ast
stmt_p := ast::stmt_p

## What a place or value expression is rooted in, one step down.
WyRoot := enum { WrLocal, WrRef, WrView, WrGlobal, WrFn, WrPtr, WrPlace, WrValue }

## The root of the name `[s, s+n)`: the innermost binding, else a module value, else a function.
wy_name := fn(bp : ptr(mut IbB), s : usize, n : usize) -> WyRoot {
  b : IbBind = ib_lookup(bp, s, n)
  match b {
    BdNone => {
      if ib_names_global(bp, s, n) { return WyRoot.WrGlobal }
      gd : Option(u64) = ib_global_decl(bp, s, n)
      match gd { Some(x) => { return WyRoot.WrGlobal }; None => {} }
      if ib_fn_named(bp, s, n) { return WyRoot.WrFn }
      WyRoot.WrValue
    }
    BdFn => { WyRoot.WrFn }
    BdVal | BdAgg | BdMem | BdArr | BdArrI => { WyRoot.WrLocal }
    BdRef | BdArrRef | BdMemRef => { WyRoot.WrRef }
    BdView | BdStr => { WyRoot.WrView }
  }
}
wy_root := fn(bp : ptr(mut IbB), e : ptr(Expr)) -> WyRoot {
  match deref(e) {
    Expr::Var(s, n) => { wy_name(bp, s, n) }
    Expr::Deref => { WyRoot.WrPtr }
    Expr::Field | Expr::Index | Expr::CompField => { WyRoot.WrPlace }
    Expr::Num | Expr::BoolLit | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit
      | Expr::EnumLit | Expr::AddrOf | Expr::StrLit | Expr::ArrayLit | Expr::Try | Expr::FloatLit | Expr::Slice
      | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => { WyRoot.WrValue }
  }
}
## The construct a refusal at `e` names.
pub wy_expr := fn(bp : ptr(mut IbB), e : ptr(Expr)) -> Construct {
  match deref(e) {
    Expr::Var(s, n) => {
      r : WyRoot = wy_name(bp, s, n)
      match r {
        WrLocal | WrRef => { Construct.EVarAgg }
        WrView => { Construct.EVarView }
        WrGlobal => { Construct.EVarGlobal }
        WrFn => { Construct.EVarFn }
        WrPtr | WrPlace | WrValue => { Construct.EVar }
      }
    }
    Expr::Field(b, s, n) => {
      r : WyRoot = wy_root(bp, b)
      match r {
        WrLocal | WrRef | WrView => { Construct.EFieldLocal }
        WrGlobal => { Construct.EFieldGlobal }
        WrPtr => { Construct.EFieldPtr }
        WrPlace => { Construct.EFieldPlace }
        WrFn | WrValue => { Construct.EFieldValue }
      }
    }
    Expr::Index(b, i) => {
      r : WyRoot = wy_root(bp, b)
      match r {
        WrLocal | WrRef | WrPtr | WrPlace => { Construct.EIndexPlace }
        WrView => { Construct.EIndexView }
        WrGlobal => { Construct.EIndexGlobal }
        WrFn | WrValue => { Construct.EIndexValue }
      }
    }
    Expr::AddrOf(p) => {
      r : WyRoot = wy_root(bp, p)
      match r {
        WrLocal | WrRef | WrView => { Construct.EAddrLocal }
        WrGlobal | WrFn => { Construct.EAddrGlobal }
        WrPtr | WrPlace => { Construct.EAddrPlace }
        WrValue => { Construct.EAddrOf }
      }
    }
    Expr::Slice(b, lo, hi) => {
      r : WyRoot = wy_root(bp, b)
      match r {
        WrLocal => { Construct.ESliceLocal }
        WrRef => { Construct.ESliceParam }
        WrView => { Construct.ESliceView }
        WrGlobal => { Construct.ESliceGlobal }
        WrPtr | WrPlace => { Construct.ESlicePlace }
        WrFn | WrValue => { Construct.ESlice }
      }
    }
    Expr::Num | Expr::BoolLit | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit
      | Expr::EnumLit | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Try | Expr::FloatLit | Expr::CompField
      | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => { expr_construct(e) }
  }
}
## The construct a refusal at the statement `h` names.
pub wy_stmt := fn(bp : ptr(mut IbB), h : ptr(mut Stmt)) -> Construct {
  st := deref(stmt_p(Stmt, h))
  match st {
    Stmt::IndexAssign(b, i, v, nx) => {
      r : WyRoot = wy_root(bp, b)
      match r {
        WrView => { Construct.SIndexAssignView }
        WrGlobal => { Construct.SIndexAssignGlobal }
        WrLocal | WrRef | WrPtr | WrPlace | WrFn | WrValue => { Construct.SIndexAssign }
      }
    }
    Stmt::Assign | Stmt::While | Stmt::FieldAssign | Stmt::Return | Stmt::If | Stmt::Match | Stmt::For
      | Stmt::DerefAssign | Stmt::IndexFieldAssign | Stmt::FieldPathAssign | Stmt::Loop | Stmt::Break
      | Stmt::Continue | Stmt::ExprStmt | Stmt::CompIf | Stmt::CompFor | Stmt::CompMatch | Stmt::CompForRange
      | Stmt::Unchecked | Stmt::AllocWith => { stmt_construct(h) }
  }
}

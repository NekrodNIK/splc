type ctx = { mutable errors : Errors.error list; mutable ret_type : Types.t }

let add_error ctx loc err =
  let e = Located.At (loc, err) in
  ctx.errors <- e :: ctx.errors;
  e

let same_type t1 t2 = t1 = t2 || t1 = Types.UndefType || t2 = Types.UndefType

let is_int = function
  | Types.Int8Type | Types.Int16Type | Types.Int32Type | Types.Int64Type -> true
  | _ -> false

let rec tc_expr ?(exp = Types.UndefType) ctx (Located.At (loc, expr)) =
  let open Typedtree in
  let open Types in
  let err loc e = (ErrorExpr (add_error ctx loc e), UndefType) in
  let mismatch loc = err loc Errors.TypeMismatch in
  let desc, type_ =
    match expr with
    | Syntax.IntLitExpr x ->
        (LitExpr (Lit.Int x), if is_int exp then exp else Int64Type)
    | Syntax.BoolLitExpr x -> (LitExpr (Lit.Bool x), BoolType)
    | Syntax.StringLitExpr x -> (LitExpr (Lit.String x), StringType)
    | Syntax.ErrorExpr e -> (ErrorExpr e, UndefType)
    | Syntax.IdentExpr id -> (IdentExpr id, id.type_)
    | Syntax.UnaryOpExpr (op, rhs) -> (
        let rhs' = tc_expr ~exp ctx rhs in
        match op with
        | Syntax.NegOp when is_int rhs'.type_ || rhs'.type_ = UndefType ->
            (UnaryOpExpr (op, rhs'), rhs'.type_)
        | Syntax.NegOp -> mismatch rhs'.loc
        | Syntax.NotOp when same_type BoolType rhs'.type_ ->
            (UnaryOpExpr (op, rhs'), BoolType)
        | Syntax.NotOp -> mismatch rhs'.loc)
    | Syntax.BinOpExpr (op, lhs, rhs) -> (
        let lhs' = tc_expr ~exp ctx lhs in
        let rhs' = tc_expr ~exp:lhs'.type_ ctx rhs in
        match op with
        | Syntax.AddOp | Syntax.SubOp | Syntax.MulOp | Syntax.DivOp
        | Syntax.LtOp | Syntax.LeOp | Syntax.GtOp | Syntax.GeOp ->
            if not (is_int lhs'.type_ || lhs'.type_ = UndefType) then
              mismatch lhs'.loc
            else if not (same_type lhs'.type_ rhs'.type_) then mismatch rhs'.loc
            else
              let ret =
                match op with
                | Syntax.AddOp | Syntax.SubOp | Syntax.MulOp | Syntax.DivOp ->
                    lhs'.type_
                | _ -> BoolType
              in
              (BinOpExpr (op, lhs', rhs'), ret)
        | Syntax.EqOp | Syntax.NeOp ->
            if same_type lhs'.type_ rhs'.type_ then
              (BinOpExpr (op, lhs', rhs'), BoolType)
            else mismatch rhs'.loc
        | Syntax.AndOp | Syntax.OrOp ->
            if not (same_type BoolType lhs'.type_) then mismatch lhs'.loc
            else if not (same_type BoolType rhs'.type_) then mismatch rhs'.loc
            else (BinOpExpr (op, lhs', rhs'), BoolType))
    | Syntax.CastExpr (Located.At (_, ty), e) ->
        let e' = tc_expr ~exp:ty ctx e in
        if
          (is_int ty && (is_int e'.type_ || e'.type_ = BoolType))
          || (ty = BoolType && is_int e'.type_)
          || e'.type_ = UndefType
        then (CastExpr (ty, e'), ty)
        else mismatch e'.loc
    | Syntax.CallExpr (callee, args) -> (
        let callee' = tc_expr ctx callee in
        match (callee'.desc, callee'.type_) with
        | IdentExpr id, FunType (param_types, ret_type) -> (
            if List.length param_types <> List.length args then
              err loc Errors.NumberOfArgsMismatch
            else
              let args' =
                List.map2
                  (fun pt arg -> tc_expr ~exp:pt ctx arg)
                  param_types args
              in
              let bad_arg =
                List.find_opt
                  (fun (pt, (arg : expr_node)) -> not (same_type pt arg.type_))
                  (List.combine param_types args')
              in
              match bad_arg with
              | Some (_, arg) -> mismatch arg.loc
              | None -> (CallExpr (id, args'), ret_type))
        | IdentExpr id, UndefType ->
            (CallExpr (id, List.map (tc_expr ctx) args), UndefType)
        | _ -> err callee'.loc Errors.UnsupportedCallee)
  in
  { desc; loc; type_ }

let rec tc_stmt ctx (Located.At (loc, stmt)) =
  let open Typedtree in
  let check loc exp act node =
    if same_type exp act then node
    else ErrorStmt (add_error ctx loc Errors.TypeMismatch)
  in
  let desc =
    match stmt with
    | Syntax.ExprStmt expr -> ExprStmt (tc_expr ctx expr)
    | Syntax.ReturnStmt (Some expr) ->
        let expr' = tc_expr ~exp:ctx.ret_type ctx expr in
        check loc ctx.ret_type expr'.type_ (ReturnStmt (Some expr'))
    | Syntax.ReturnStmt None ->
        check loc ctx.ret_type Types.VoidType (ReturnStmt None)
    | Syntax.DeclStmt (_, Located.At (_, id), Located.At (tloc, ty), expr) ->
        if ty = Types.UndefType then
          ignore (add_error ctx tloc Errors.TypeMismatch);
        let expr' = tc_expr ~exp:id.type_ ctx expr in
        check expr'.loc id.type_ expr'.type_ (DeclStmt (id, expr'))
    | Syntax.AssignStmt (Located.At (_, id), expr) ->
        let expr' = tc_expr ~exp:id.type_ ctx expr in
        check expr'.loc id.type_ expr'.type_ (AssignStmt (id, expr'))
    | Syntax.IfStmt (cond, then_stmt, else_opt) ->
        let cond' = tc_expr ~exp:Types.BoolType ctx cond in
        check cond'.loc Types.BoolType cond'.type_
          (IfStmt
             (cond', tc_stmt ctx then_stmt, Option.map (tc_stmt ctx) else_opt))
    | Syntax.WhileStmt (cond, body) ->
        let cond' = tc_expr ~exp:Types.BoolType ctx cond in
        check cond'.loc Types.BoolType cond'.type_
          (WhileStmt (cond', tc_stmt ctx body))
    | Syntax.BlockStmt stmts -> BlockStmt (List.map (tc_stmt ctx) stmts)
    | Syntax.BreakStmt -> BreakStmt
    | Syntax.ContinueStmt -> ContinueStmt
    | Syntax.ErrorStmt e -> ErrorStmt e
  in
  { desc; loc }

let tc_params ctx
    (Located.At (_, Syntax.Param (Located.At (_, id), Located.At (tloc, ty)))) =
  if ty = Types.UndefType then ignore (add_error ctx tloc Errors.TypeMismatch);
  id

let tc_top_decl ctx (Located.At (loc, top_decl)) =
  let desc =
    match top_decl with
    | Syntax.FuncTopDecl
        (Located.At (_, id), params, Located.At (rloc, ret_type_), body) ->
        if ret_type_ = Types.UndefType then
          ignore (add_error ctx rloc Errors.TypeMismatch);
        ctx.ret_type <- ret_type_;
        Typedtree.FuncTopDecl
          (id, List.map (tc_params ctx) params, Some (tc_stmt ctx body))
    | Syntax.ExternTopDecl
        (Located.At (_, id), params, Located.At (rloc, ret_type_)) ->
        if ret_type_ = Types.UndefType then
          ignore (add_error ctx rloc Errors.TypeMismatch);
        Typedtree.FuncTopDecl (id, List.map (tc_params ctx) params, None)
  in
  { Typedtree.desc; loc }

let to_typedtree tree =
  let ctx = { errors = []; ret_type = Types.VoidType } in
  let top_decls = List.map (tc_top_decl ctx) tree in
  ({ Typedtree.top_decls }, List.rev ctx.errors)

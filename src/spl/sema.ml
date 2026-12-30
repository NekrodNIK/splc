module Ast = Typedtree

type t = { errors : Errors.t Located.t list }

let add_error loc err st = { errors = Located.At (loc, err) :: st.errors }
let check_list_fold f list_ st = List.fold_left (fun acc x -> f x acc) st list_

let rec check_expr (expr : Ast.expr_node) st =
  match expr.desc with
  | CallExpr (_, params) -> check_list_fold check_expr params st
  | BinOpExpr (_, lhs, rhs) -> check_expr lhs st |> check_expr rhs
  | UnaryOpExpr (_, rhs) -> check_expr rhs st
  | FieldExpr (base, _) -> check_expr base st
  | IndexExpr (base, idx) -> check_expr base st |> check_expr idx
  | CastExpr (_, e) -> check_expr e st
  | _ -> st

let rec check_stmt ?(in_loop = false) (stmt : Ast.stmt_node) st =
  match stmt.desc with
  | ExprStmt expr -> check_expr expr st
  | DeclStmt (_, Some expr) -> check_expr expr st
  | AssignStmt (lhs, rhs) ->
      let rec check_mut (e : Ast.expr_node) =
        match e.desc with
        | IdentExpr id when not id.meta.mut ->
            add_error stmt.loc (Errors.AssignToImmutable id.meta.name) st
        | FieldExpr (base, _) | IndexExpr (base, _) -> check_mut base
        | _ -> st
      in
      check_mut lhs |> check_expr lhs |> check_expr rhs
  | ReturnStmt (Some expr) -> check_expr expr st
  | IfStmt (cond, then_stmt, Some else_stmt) ->
      st
      |> check_expr cond
      |> check_stmt ~in_loop then_stmt
      |> check_stmt ~in_loop else_stmt
  | IfStmt (cond, then_stmt, None) ->
      check_expr cond st |> check_stmt ~in_loop then_stmt
  | WhileStmt (cond, body_stmt) ->
      check_expr cond st |> check_stmt ~in_loop:true body_stmt
  | ContinueStmt ->
      if not in_loop then add_error stmt.loc Errors.ContinueOutsideLoop st
      else st
  | BreakStmt ->
      if not in_loop then add_error stmt.loc Errors.BreakOutsideLoop st else st
  | BlockStmt stmts -> check_list_fold (check_stmt ~in_loop) stmts st
  | _ -> st

let rec always_returns (stmt : Ast.stmt_node) =
  match stmt.desc with
  | ReturnStmt _ -> true
  | IfStmt (_, then_stmt, Some else_stmt) ->
      always_returns then_stmt && always_returns else_stmt
  | IfStmt (_, _, None) -> false
  | BlockStmt stmts -> List.exists always_returns stmts
  | _ -> false

let check_always_returns stmt st =
  if always_returns stmt then st else add_error stmt.loc Errors.MissingReturn st

let check_func_body (id : Id.t) _ body st =
  let st' = check_stmt body st in
  match id.meta.ty with
  | Types.FunType (_, x) when x <> Types.VoidType ->
      check_always_returns body st'
  | _ -> st'

let check_has_main (top_decls : Ast.top_decl_node list) st =
  let has_main =
    List.exists
      (fun (decl : Ast.top_decl_node) ->
        match decl.desc with
        | FuncTopDecl (id, _, _) -> id.meta.name = "main"
        | StructTopDecl _ -> false)
      top_decls
  in
  if has_main then st
  else add_error Located.zero_location (Errors.UndeclaredIdentifier "main") st

let check_ast (tree : Typedtree.t) =
  let st =
    check_list_fold
      (fun (top_decl : Ast.top_decl_node) ->
        match top_decl.desc with
        | Typedtree.FuncTopDecl (id, params, Some body) ->
            fun st -> check_func_body id params body st
        | _ -> Fun.id)
      tree.top_decls { errors = [] }
    |> check_has_main tree.top_decls
  in
  st.errors

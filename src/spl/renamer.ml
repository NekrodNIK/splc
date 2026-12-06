module Env = Map.Make (String)

type ctx = {
  mutable id_counter : int;
  mutable env : Id.t Env.t;
  mutable errors : Errors.error list;
}

let add_error ctx loc error =
  ctx.errors <- Located.At (loc, error) :: ctx.errors;
  Located.At (loc, error)

let with_scope ctx f =
  let saved_env = ctx.env in
  let x = f ctx in
  ctx.env <- saved_env;
  x

let rename_param ctx (Located.At (loc, param)) =
  let renamed =
    begin match param with
    | Syntax.Param (At (nloc, name), At (tloc, type_)) ->
        ctx.id_counter <- ctx.id_counter + 1;
        let id : Id.t = { index = ctx.id_counter; name; type_; mut = false } in
        ctx.env <- Env.add name id ctx.env;
        Syntax.Param (At (nloc, id), At (tloc, type_))
    end
  in
  Located.At (loc, renamed)

let rec rename_expr ctx (Located.At (loc, expr)) =
  let expr' =
    match expr with
    | Syntax.IntLitExpr x -> Syntax.IntLitExpr x
    | Syntax.BoolLitExpr x -> Syntax.BoolLitExpr x
    | Syntax.StringLitExpr x -> Syntax.StringLitExpr x
    | Syntax.ErrorExpr error -> Syntax.ErrorExpr error
    | Syntax.IdentExpr name -> (
        match Env.find_opt name ctx.env with
        | Some id -> Syntax.IdentExpr id
        | None ->
            Syntax.ErrorExpr
              (add_error ctx loc (Errors.UndeclaredIdentifier name)))
    | Syntax.BinOpExpr (op, lhs, rhs) ->
        Syntax.BinOpExpr (op, rename_expr ctx lhs, rename_expr ctx rhs)
    | Syntax.UnaryOpExpr (op, e) -> Syntax.UnaryOpExpr (op, rename_expr ctx e)
    | Syntax.CallExpr (func, args) ->
        Syntax.CallExpr (rename_expr ctx func, List.map (rename_expr ctx) args)
    | Syntax.CastExpr (type_, e) -> Syntax.CastExpr (type_, rename_expr ctx e)
  in
  Located.At (loc, expr')

let rec rename_stmt ctx (Located.At (loc, stmt)) =
  let stmt' =
    match stmt with
    | Syntax.ExprStmt expr -> Syntax.ExprStmt (rename_expr ctx expr)
    | Syntax.ReturnStmt opt ->
        Syntax.ReturnStmt (Option.map (rename_expr ctx) opt)
    | Syntax.DeclStmt
        (mut, Located.At (nloc, name), Located.At (tloc, type_), expr) ->
        let expr' = rename_expr ctx expr in
        ctx.id_counter <- ctx.id_counter + 1;
        let id : Id.t = { index = ctx.id_counter; name; type_; mut } in
        ctx.env <- Env.add name id ctx.env;
        Syntax.DeclStmt
          (mut, Located.At (nloc, id), Located.At (tloc, type_), expr')
    | Syntax.AssignStmt (Located.At (nloc, name), expr) -> (
        match Env.find_opt name ctx.env with
        | Some id ->
            Syntax.AssignStmt (Located.At (nloc, id), rename_expr ctx expr)
        | None ->
            Syntax.ErrorStmt (add_error ctx nloc (UndeclaredIdentifier name)))
    | Syntax.IfStmt (cond, then_, else_) ->
        let cond' = rename_expr ctx cond in
        let then' = with_scope ctx (fun ctx -> rename_stmt ctx then_) in
        let else' =
          Option.map
            (fun br -> with_scope ctx (fun ctx -> rename_stmt ctx br))
            else_
        in
        Syntax.IfStmt (cond', then', else')
    | Syntax.WhileStmt (cond, body) ->
        let cond' = rename_expr ctx cond in
        let body' = with_scope ctx (fun ctx -> rename_stmt ctx body) in
        Syntax.WhileStmt (cond', body')
    | Syntax.BreakStmt -> Syntax.BreakStmt
    | Syntax.ContinueStmt -> Syntax.ContinueStmt
    | Syntax.BlockStmt stmts ->
        let stmts' =
          with_scope ctx (fun ctx -> List.map (rename_stmt ctx) stmts)
        in
        Syntax.BlockStmt stmts'
    | Syntax.ErrorStmt err -> Syntax.ErrorStmt err
  in
  Located.At (loc, stmt')

let rename_top_decl ctx (Located.At (loc, top_decl)) =
  let top_decl' =
    match top_decl with
    | Syntax.FuncTopDecl (Located.At (nloc, name), params, type_, body) ->
        let id = Env.find name ctx.env in
        with_scope ctx @@ fun ctx ->
        let params' = List.map (rename_param ctx) params in
        let body' = rename_stmt ctx body in
        Syntax.FuncTopDecl (Located.At (nloc, id), params', type_, body')
    | Syntax.ExternTopDecl (Located.At (nloc, func_name), params, type_) ->
        let id = Env.find func_name ctx.env in
        with_scope ctx @@ fun ctx ->
        let params' = List.map (rename_param ctx) params in
        Syntax.ExternTopDecl (Located.At (nloc, id), params', type_)
  in
  Located.At (loc, top_decl')

let collect_top_decl ctx (Located.At (loc, top_decl)) =
  match top_decl with
  | Syntax.FuncTopDecl (At (_, func_name), params, At (loc, ret_type), _)
  | Syntax.ExternTopDecl (At (_, func_name), params, At (loc, ret_type)) ->
      ctx.id_counter <- ctx.id_counter + 1;
      let id : Id.t =
        {
          index = ctx.id_counter;
          name = func_name;
          type_ =
            Types.FunType
              ( List.map
                  (fun (Located.At (_, Syntax.Param (_, Located.At (_, type_))))
                     -> type_)
                  params,
                ret_type );
          mut = false;
        }
      in
      ctx.env <- Env.add func_name id ctx.env

let rename tree =
  let ctx = { id_counter = 0; env = Env.empty; errors = [] } in
  List.iter (collect_top_decl ctx) tree;
  let renamed_tree = List.map (rename_top_decl ctx) tree in
  (renamed_tree, List.rev ctx.errors, ctx.id_counter + 1)

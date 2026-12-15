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
  let old = ctx.env in
  let x = f ctx in
  ctx.env <- old;
  x

let make_id ctx name ty mut =
  ctx.id_counter <- ctx.id_counter + 1;
  let id : Id.t = { index = ctx.id_counter; meta = { name; ty; mut } } in
  ctx.env <- Env.add name id ctx.env;
  id

let rename_ident ctx loc name f f_err =
  match Env.find_opt name ctx.env with
  | Some id -> f id
  | None -> f_err (add_error ctx loc (Errors.UndeclaredIdentifier name))

let rename_param ctx (Located.At (loc, name), ty) =
  (Located.At (loc, make_id ctx name ty false), ty)

let rec rename_expr ctx (Located.At (loc, expr)) =
  let expr' =
    match expr with
    | Syntax.LitExpr x -> Syntax.LitExpr x
    | Syntax.ErrorExpr e -> Syntax.ErrorExpr e
    | Syntax.IdentExpr name ->
        rename_ident ctx loc name
          (fun id -> Syntax.IdentExpr id)
          (fun error -> Syntax.ErrorExpr error)
    | Syntax.BinaryExpr { op; lhs; rhs } ->
        Syntax.BinaryExpr
          { op; lhs = rename_expr ctx lhs; rhs = rename_expr ctx rhs }
    | Syntax.UnaryExpr { op; operand } ->
        Syntax.UnaryExpr { op; operand = rename_expr ctx operand }
    | Syntax.CallExpr { callee; args } ->
        Syntax.CallExpr
          {
            callee = rename_expr ctx callee;
            args = List.map (rename_expr ctx) args;
          }
    | Syntax.CastExpr { ty; operand } ->
        Syntax.CastExpr { ty; operand = rename_expr ctx operand }
    | Syntax.FieldExpr { base; field } ->
        Syntax.FieldExpr { base = rename_expr ctx base; field }
    | Syntax.IndexExpr { base; expr } ->
        Syntax.IndexExpr
          { base = rename_expr ctx base; expr = rename_expr ctx expr }
  in
  Located.At (loc, expr')

let rec rename_stmt ctx (Located.At (loc, stmt)) =
  let stmt' =
    match stmt with
    | Syntax.ExprStmt expr -> Syntax.ExprStmt (rename_expr ctx expr)
    | Syntax.ReturnStmt expr_opt ->
        Syntax.ReturnStmt (Option.map (rename_expr ctx) expr_opt)
    | Syntax.DeclStmt { mut; ident = At (loc, name), ty; initial } ->
        let initial = Option.map (fun expr -> rename_expr ctx expr) initial in
        Syntax.DeclStmt
          { mut; ident = (At (loc, make_id ctx name ty mut), ty); initial }
    | Syntax.AssignStmt { ident = At (loc, name); expr } ->
        let expr' = rename_expr ctx expr in
        rename_ident ctx loc name
          (fun id -> Syntax.AssignStmt { ident = At (loc, id); expr = expr' })
          (fun error -> Syntax.ErrorStmt error)
    | Syntax.IfStmt { cond; then_br; else_br } ->
        let cond = rename_expr ctx cond in
        let then_br = with_scope ctx (fun ctx -> rename_stmt ctx then_br) in
        let else_br =
          Option.map
            (fun br -> with_scope ctx (fun ctx -> rename_stmt ctx br))
            else_br
        in
        Syntax.IfStmt { cond; then_br; else_br }
    | Syntax.WhileStmt { cond; body } ->
        let cond = rename_expr ctx cond in
        let body = with_scope ctx (fun ctx -> rename_stmt ctx body) in
        Syntax.WhileStmt { cond; body }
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
    | Syntax.FuncTopDecl
        { ident = Located.At (nloc, name); params; ret_ty; body = Some body } ->
        let id = Env.find name ctx.env in
        with_scope ctx @@ fun ctx ->
        let params' = List.map (rename_param ctx) params in
        let body' = rename_stmt ctx body in
        Syntax.FuncTopDecl
          {
            ident = Located.At (nloc, id);
            params = params';
            ret_ty;
            body = Some body';
          }
    | Syntax.FuncTopDecl
        { ident = Located.At (nloc, func_name); params; ret_ty; body = None } ->
        let id = Env.find func_name ctx.env in
        with_scope ctx @@ fun ctx ->
        let params' = List.map (rename_param ctx) params in
        Syntax.FuncTopDecl
          {
            ident = Located.At (nloc, id);
            params = params';
            ret_ty;
            body = None;
          }
    | Syntax.StructTopDecl x -> Syntax.StructTopDecl x
  in
  Located.At (loc, top_decl')

let collect_top_decl ctx (Located.At (loc, top_decl)) =
  match top_decl with
  | Syntax.FuncTopDecl { ident = At (nloc, name); params; ret_ty } ->
      ignore
      @@ make_id ctx name
           (Types.FunType (List.map (fun (_, ty) -> ty) params, ret_ty))
           false
  | _ -> ()

let rename tree =
  let ctx = { id_counter = 0; env = Env.empty; errors = [] } in
  List.iter (collect_top_decl ctx) tree;
  let renamed_tree = List.map (rename_top_decl ctx) tree in
  (renamed_tree, List.rev ctx.errors, ctx.id_counter + 1)

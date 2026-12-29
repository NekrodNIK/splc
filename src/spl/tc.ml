type ctx = {
  mutable errors : Errors.error list;
  mutable ret_type : Types.t;
  structs : (string, (string * Types.t) list) Hashtbl.t;
}

let add_error ctx loc err =
  let e = Located.At (loc, err) in
  ctx.errors <- e :: ctx.errors;
  e

let is_int = function
  | Types.Int8Type | Types.Int16Type | Types.Int32Type | Types.Int64Type -> true
  | _ -> false

let is_err (e : Typedtree.expr_node) =
  match e.desc with Typedtree.ErrorExpr _ -> true | _ -> false

let has_type ty (e : Typedtree.expr_node) = is_err e || e.type_ = ty

let same_expr (e1 : Typedtree.expr_node) (e2 : Typedtree.expr_node) =
  is_err e1 || is_err e2 || e1.type_ = e2.type_

let rec check_value_type ctx loc = function
  | Types.VoidType -> ignore (add_error ctx loc Errors.TypeMismatch)
  | Types.ArrayType (elem, _) -> check_value_type ctx loc elem
  | Types.NamedType name ->
      if not (Hashtbl.mem ctx.structs name) then
        ignore (add_error ctx loc Errors.TypeMismatch)
  | _ -> ()

let is_array = function Types.ArrayType _ -> true | _ -> false
let is_struct = function Types.NamedType _ -> true | _ -> false

let rec is_lvalue (e : Typedtree.expr_node) =
  match e.desc with
  | IdentExpr _ | ErrorExpr _ -> true
  | FieldExpr (base, _) | IndexExpr (base, _) -> is_lvalue base
  | _ -> false

let rec tc_expr ?exp ctx (Located.At (loc, expr)) =
  let open Typedtree in
  let open Types in
  let err loc e = (ErrorExpr (add_error ctx loc e), VoidType) in
  let mismatch loc = err loc Errors.TypeMismatch in
  let desc, type_ =
    match expr with
    | Syntax.LitExpr (Lit.Int x) ->
        let ty = match exp with Some t when is_int t -> t | _ -> Int64Type in
        (LitExpr (Lit.Int x), ty)
    | Syntax.LitExpr (Lit.Bool x) -> (LitExpr (Lit.Bool x), BoolType)
    | Syntax.LitExpr (Lit.String x) -> (LitExpr (Lit.String x), StringType)
    | Syntax.ErrorExpr e -> (ErrorExpr e, VoidType)
    | Syntax.IdentExpr (id : Id.t) -> (IdentExpr id, id.meta.ty)
    | Syntax.UnaryExpr { op; operand } -> (
        let rhs' = tc_expr ?exp ctx operand in
        match op with
        | Syntax.NegOp when is_int rhs'.type_ || is_err rhs' ->
            (UnaryOpExpr (op, rhs'), rhs'.type_)
        | Syntax.NegOp -> mismatch rhs'.loc
        | Syntax.NotOp when has_type BoolType rhs' ->
            (UnaryOpExpr (op, rhs'), BoolType)
        | Syntax.NotOp -> mismatch rhs'.loc)
    | Syntax.BinaryExpr { op; lhs; rhs } -> (
        let lhs' = tc_expr ?exp ctx lhs in
        let rhs' = tc_expr ~exp:lhs'.type_ ctx rhs in
        match op with
        | Syntax.AddOp | Syntax.SubOp | Syntax.MulOp | Syntax.DivOp
        | Syntax.LtOp | Syntax.LeOp | Syntax.GtOp | Syntax.GeOp ->
            if not (is_int lhs'.type_ || is_err lhs') then mismatch lhs'.loc
            else if not (same_expr lhs' rhs') then mismatch rhs'.loc
            else
              let ret =
                match op with
                | Syntax.AddOp | Syntax.SubOp | Syntax.MulOp | Syntax.DivOp ->
                    lhs'.type_
                | _ -> BoolType
              in
              (BinOpExpr (op, lhs', rhs'), ret)
        | Syntax.EqOp | Syntax.NeOp ->
            if lhs'.type_ = VoidType && not (is_err lhs') then mismatch lhs'.loc
            else if same_expr lhs' rhs' then
              (BinOpExpr (op, lhs', rhs'), BoolType)
            else mismatch rhs'.loc
        | Syntax.AndOp | Syntax.OrOp ->
            if not (has_type BoolType lhs') then mismatch lhs'.loc
            else if not (has_type BoolType rhs') then mismatch rhs'.loc
            else (BinOpExpr (op, lhs', rhs'), BoolType))
    | Syntax.CastExpr { ty; operand } ->
        let e' = tc_expr ~exp:ty ctx operand in
        if
          (is_int ty && (is_int e'.type_ || e'.type_ = BoolType))
          || (ty = BoolType && is_int e'.type_)
          || is_err e'
        then (CastExpr (ty, e'), ty)
        else mismatch e'.loc
    | Syntax.CallExpr { callee; args } -> (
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
                  (fun (pt, arg) -> not (has_type pt arg))
                  (List.combine param_types args')
              in
              match bad_arg with
              | Some (_, arg) -> mismatch arg.loc
              | None -> (CallExpr (id, args'), ret_type))
        | ErrorExpr e, _ -> (ErrorExpr e, VoidType)
        | _ -> err callee'.loc Errors.UnsupportedCallee)
    | Syntax.FieldExpr { base; field = Located.At (floc, field) } -> (
        let base' = tc_expr ctx base in
        match base'.type_ with
        | _ when is_err base' -> (FieldExpr (base', field), VoidType)
        | NamedType name -> (
            match Hashtbl.find_opt ctx.structs name with
            | Some fields -> (
                match List.assoc_opt field fields with
                | Some ty -> (FieldExpr (base', field), ty)
                | None -> mismatch floc)
            | None -> mismatch base'.loc)
        | _ -> mismatch base'.loc)
    | Syntax.IndexExpr { base; expr } -> (
        let base' = tc_expr ctx base in
        let idx' = tc_expr ~exp:Int64Type ctx expr in
        match base'.type_ with
        | _ when is_err base' -> (IndexExpr (base', idx'), VoidType)
        | ArrayType (elem_ty, _) ->
            if is_int idx'.type_ || is_err idx' then
              (IndexExpr (base', idx'), elem_ty)
            else mismatch idx'.loc
        | _ -> mismatch base'.loc)
  in
  { desc; loc; type_ }

let rec tc_stmt ctx (Located.At (loc, stmt)) =
  let open Typedtree in
  let check loc exp act node =
    if exp = act then node
    else ErrorStmt (add_error ctx loc Errors.TypeMismatch)
  in
  let check_expr loc exp expr node =
    if has_type exp expr then node
    else ErrorStmt (add_error ctx loc Errors.TypeMismatch)
  in
  let desc =
    match stmt with
    | Syntax.ExprStmt expr -> ExprStmt (tc_expr ctx expr)
    | Syntax.ReturnStmt (Some expr) ->
        let expr' = tc_expr ~exp:ctx.ret_type ctx expr in
        check_expr loc ctx.ret_type expr' (ReturnStmt (Some expr'))
    | Syntax.ReturnStmt None ->
        check loc ctx.ret_type Types.VoidType (ReturnStmt None)
    | Syntax.DeclStmt { ident = Located.At (dloc, id); ty; initial; _ } -> (
        match (ty, initial) with
        | Some (Located.At (tloc, ty)), Some expr ->
            check_value_type ctx tloc ty;
            id.meta.ty <- ty;
            let expr' = tc_expr ~exp:ty ctx expr in
            check_expr expr'.loc ty expr' (DeclStmt (id, Some expr'))
        | Some (Located.At (tloc, ty)), None ->
            check_value_type ctx tloc ty;
            id.meta.ty <- ty;
            DeclStmt (id, None)
        | None, Some expr ->
            let expr' = tc_expr ctx expr in
            id.meta.ty <- expr'.type_;
            ErrorStmt (add_error ctx dloc Errors.TypeMismatch)
        | None, None -> ErrorStmt (add_error ctx dloc Errors.TypeMismatch))
    | Syntax.AssignStmt { lhs; rhs } -> (
        let lhs' = tc_expr ctx lhs in
        let exp = if is_err lhs' then None else Some lhs'.type_ in
        let rhs' = tc_expr ?exp ctx rhs in
        match lhs'.desc with
        | ErrorExpr e -> ErrorStmt e
        | _ when not (is_lvalue lhs') ->
            ErrorStmt (add_error ctx lhs'.loc Errors.TypeMismatch)
        | _ -> check_expr rhs'.loc lhs'.type_ rhs' (AssignStmt (lhs', rhs')))
    | Syntax.IfStmt { cond; then_br; else_br } ->
        let cond' = tc_expr ~exp:Types.BoolType ctx cond in
        check_expr cond'.loc Types.BoolType cond'
          (IfStmt (cond', tc_stmt ctx then_br, Option.map (tc_stmt ctx) else_br))
    | Syntax.WhileStmt { cond; body } ->
        let cond' = tc_expr ~exp:Types.BoolType ctx cond in
        check_expr cond'.loc Types.BoolType cond'
          (WhileStmt (cond', tc_stmt ctx body))
    | Syntax.BlockStmt stmts -> BlockStmt (List.map (tc_stmt ctx) stmts)
    | Syntax.BreakStmt -> BreakStmt
    | Syntax.ContinueStmt -> ContinueStmt
    | Syntax.ErrorStmt e -> ErrorStmt e
  in
  { desc; loc }

let collect_struct ctx (Located.At (_, top_decl)) =
  match top_decl with
  | Syntax.StructTopDecl { ident = Located.At (_, (id : Id.t)); fields } ->
      let fields' =
        List.filter_map
          (fun (Located.At (_, name), ty_opt) ->
            Option.map (fun (Located.At (_, ty)) -> (name, ty)) ty_opt)
          fields
      in
      Hashtbl.replace ctx.structs id.meta.name fields'
  | Syntax.FuncTopDecl _ -> ()

let tc_top_decl ctx (Located.At (loc, top_decl)) =
  let desc =
    match top_decl with
    | Syntax.FuncTopDecl { ident = Located.At (_, id); params; ret_ty; body } ->
        let is_extern = Option.is_none body in
        let ret_ty =
          match ret_ty with
          | Some (Located.At (rloc, ty)) ->
              if is_array ty || (is_extern && is_struct ty) then
                ignore (add_error ctx rloc Errors.TypeMismatch)
              else if ty <> Types.VoidType then check_value_type ctx rloc ty;
              ty
          | None ->
              ignore (add_error ctx loc Errors.TypeMismatch);
              Types.VoidType
        in
        ctx.ret_type <- ret_ty;
        let params' =
          List.map
            (fun (Located.At (ploc, id), ty_opt) ->
              (match ty_opt with
              | Some (Located.At (tloc, ty)) ->
                  check_value_type ctx tloc ty;
                  if is_array ty || (is_extern && is_struct ty) then
                    ignore (add_error ctx tloc Errors.TypeMismatch)
              | None -> ignore (add_error ctx ploc Errors.TypeMismatch));
              id)
            params
        in
        Typedtree.FuncTopDecl (id, params', Option.map (tc_stmt ctx) body)
    | Syntax.StructTopDecl { ident = Located.At (sloc, id); fields } ->
        let name = id.meta.name in
        if String.length name = 0 || name.[0] < 'A' || name.[0] > 'Z' then
          ignore (add_error ctx sloc Errors.TypeMismatch);
        let fields' =
          List.map
            (fun (Located.At (floc, fname), ty_opt) ->
              let fty =
                match ty_opt with
                | Some (Located.At (tloc, ty)) ->
                    check_value_type ctx tloc ty;
                    ty
                | None ->
                    ignore (add_error ctx floc Errors.TypeMismatch);
                    Types.VoidType
              in
              (fname, fty))
            fields
        in
        Typedtree.StructTopDecl (id, fields')
  in
  { Typedtree.desc; loc }

let to_typedtree tree =
  let ctx =
    { errors = []; ret_type = Types.VoidType; structs = Hashtbl.create 16 }
  in
  List.iter (collect_struct ctx) tree;
  let top_decls = List.map (tc_top_decl ctx) tree in
  ({ Typedtree.top_decls }, List.rev ctx.errors)

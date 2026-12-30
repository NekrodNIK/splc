module TokenReport = struct
  type node = { line : int; column : int; kind : string; value : string }
  [@@deriving yojson]

  let to_json (Located.At (loc, (token : Token.t))) =
    let kind =
      match token with
      | Ident "Int8" -> "INT8"
      | Ident "Int16" -> "INT16"
      | Ident "Int32" -> "INT32"
      | Ident "Int64" -> "INT64"
      | Ident "Bool" -> "BOOL"
      | Ident "Void" -> "VOID"
      | Ident "String" -> "STRING"
      | Ident _ -> "IDENT"
      | NumberLiteral _ -> "INT"
      | StringLiteral _ -> "STR"
      | True -> "TRUE"
      | False -> "FALSE"
      | Val -> "VAL"
      | Var -> "VAR"
      | Return -> "RETURN"
      | If -> "IF"
      | Else -> "ELSE"
      | While -> "WHILE"
      | Break -> "BREAK"
      | Continue -> "CONTINUE"
      | LParen -> "LPAREN"
      | RParen -> "RPAREN"
      | LBrace -> "LBRACE"
      | RBrace -> "RBRACE"
      | LBracket -> "LBRACKET"
      | RBracket -> "RBRACKET"
      | Semi -> "SEMI"
      | Colon -> "COLON"
      | Comma -> "COMMA"
      | Dot -> "DOT"
      | Assign -> "ASSIGN"
      | Plus -> "PLUS"
      | Minus -> "MINUS"
      | Star -> "MULT"
      | Slash -> "DIV"
      | And -> "AND"
      | Or -> "OR"
      | Eq -> "EQ"
      | Ne -> "NE"
      | Lt -> "LT"
      | Le -> "LE"
      | Gt -> "GT"
      | Ge -> "GE"
      | Not -> "NOT"
      | Extern -> "EXTERN"
      | Def -> "DEF"
      | Struct -> "STRUCT"
      | Cast -> "CAST"
      | Error _ -> "ERROR"
      | Eof -> "EOF"
    in
    { line = loc.line; column = loc.col; kind; value = Token.to_string token }
    |> node_to_yojson
    |> Yojson.Safe.to_basic
end

module SyntaxReport = struct
  type node = {
    line : int;
    column : int;
    kind : string;
    type_ : string option; [@yojson.default None] [@yojson.name "type"]
    return_type : string option; [@yojson.default None]
    mut : string option; [@yojson.default None]
    value : string option; [@yojson.default None]
    elems : node list;
  }
  [@@deriving yojson, make]

  let error_to_node (Located.At (loc, err)) =
    make_node ~kind:"Error" ~line:loc.line ~column:loc.col
      ~value:(Errors.to_string err) ()

  let ident_to_node (Located.At (loc, ident)) =
    make_node ~kind:"Ident" ~line:loc.line ~column:loc.col ~value:ident ()

  let rec expr_to_node (Located.At (loc, expr)) =
    let make_node = make_node ~line:loc.line ~column:loc.col in
    match expr with
    | Syntax.BinaryExpr { op; lhs; rhs } ->
        make_node ~kind:"BinOp"
          ~elems:[ expr_to_node lhs; expr_to_node rhs ]
          ~value:(Syntax.binop_to_string op)
          ()
    | Syntax.UnaryExpr { op; operand } ->
        make_node ~kind:"Unary"
          ~elems:[ expr_to_node operand ]
          ~value:(Syntax.unop_to_string op) ()
    | Syntax.FieldExpr { base; field } ->
        make_node ~kind:"FieldAccess"
          ~elems:[ expr_to_node base; ident_to_node field ]
          ()
    | Syntax.IndexExpr { base; expr } ->
        make_node ~kind:"Subscript"
          ~elems:[ expr_to_node base; expr_to_node expr ]
          ()
    | Syntax.IdentExpr ident -> make_node ~kind:"Ident" ~value:ident ()
    | Syntax.LitExpr (Lit.String str) ->
        make_node ~kind:"StringLiteral" ~value:str ()
    | Syntax.LitExpr (Lit.Int n) ->
        make_node ~kind:"IntLiteral" ~value:(Printf.sprintf "%Lu" n) ()
    | Syntax.LitExpr (Lit.Bool v) ->
        make_node ~kind:"BoolLiteral" ~value:(Bool.to_string v) ()
    | Syntax.CallExpr { callee; args } ->
        make_node ~kind:"Call"
          ~elems:(expr_to_node callee :: List.map expr_to_node args)
          ()
    | Syntax.CastExpr { ty; operand } ->
        make_node ~kind:"Cast"
          ~elems:[ expr_to_node operand ]
          ~type_:(Types.to_string ty) ()
    | Syntax.ErrorExpr err -> error_to_node err

  let rec stmt_to_node (Located.At (loc, stmt)) =
    let make_node = make_node ~line:loc.line ~column:loc.col in
    match stmt with
    | Syntax.ExprStmt expr -> expr_to_node expr
    | Syntax.ReturnStmt expr_opt ->
        make_node ~kind:"Return"
          ~elems:(Option.map expr_to_node expr_opt |> Option.to_list)
          ()
    | Syntax.DeclStmt { mut; ident; ty; initial } -> (
        let make_node =
          make_node ~kind:"Declare"
            ~elems:
              (ident_to_node ident
              ::
              (match initial with
              | Some expr -> [ expr_to_node expr ]
              | None -> []))
            ~mut:(if mut then "Var" else "Val")
        in
        match ty with
        | Some (Located.At (_, ty)) -> make_node ~type_:(Types.to_string ty) ()
        | None -> make_node ())
    | Syntax.AssignStmt { lhs; rhs } ->
        make_node ~kind:"Assign"
          ~elems:[ expr_to_node lhs; expr_to_node rhs ]
          ()
    | Syntax.IfStmt { cond; then_br; else_br = Some else_br } ->
        make_node ~kind:"If"
          ~elems:
            [ expr_to_node cond; stmt_to_node then_br; stmt_to_node else_br ]
          ()
    | Syntax.IfStmt { cond; then_br; else_br = None } ->
        make_node ~kind:"If"
          ~elems:[ expr_to_node cond; stmt_to_node then_br ]
          ()
    | Syntax.WhileStmt { cond; body } ->
        make_node ~kind:"While"
          ~elems:[ expr_to_node cond; stmt_to_node body ]
          ()
    | Syntax.BreakStmt -> make_node ~kind:"Break" ()
    | Syntax.ContinueStmt -> make_node ~kind:"Continue" ()
    | Syntax.BlockStmt stmts ->
        make_node ~kind:"Block" ~elems:(List.map stmt_to_node stmts) ()
    | Syntax.ErrorStmt err -> error_to_node err

  let param_to_node ((Located.At (loc, _) as ident), _) =
    make_node ~line:loc.line ~column:loc.col ~kind:"Param"
      ~elems:[ ident_to_node ident ]
      ()

  let field_to_node ((Located.At (loc, _) as ident), _) =
    make_node ~line:loc.line ~column:loc.col ~kind:"Declare"
      ~elems:[ ident_to_node ident ]
      ()

  let top_decl_to_node (Located.At (loc, top_decl)) =
    let make_node = make_node ~line:loc.line ~column:loc.col in
    match top_decl with
    | Syntax.FuncTopDecl { ident; params; ret_ty; body = None } ->
        let return_type =
          Option.map (fun (Located.At (_, ty)) -> Types.to_string ty) ret_ty
        in
        make_node ~kind:"ExternDecl"
          ~elems:(ident_to_node ident :: List.map param_to_node params)
          ?return_type ()
    | Syntax.FuncTopDecl { ident; params; ret_ty; body = Some body } ->
        let return_type =
          Option.map (fun (Located.At (_, ty)) -> Types.to_string ty) ret_ty
        in
        make_node ~kind:"FuncDecl"
          ~elems:
            ((ident_to_node ident :: List.map param_to_node params)
            @ [ stmt_to_node body ])
          ?return_type ()
    | Syntax.StructTopDecl { ident; fields } ->
        make_node ~kind:"StructDecl"
          ~elems:(ident_to_node ident :: List.map field_to_node fields)
          ()

  let ast_to_node (Located.At (loc, ast)) =
    make_node ~line:loc.line ~column:loc.col ~kind:"Program"
      ~elems:(List.map top_decl_to_node ast)
      ()

  let ast_to_json ast =
    ast_to_node ast |> node_to_yojson |> Yojson.Safe.to_basic
end

let report_lexer (lex : Lexer.t) : Yojson.Basic.t * bool =
  let rec loop acc lex error_flag =
    let token, lex' = Lexer.next_token lex in
    let acc' = TokenReport.to_json token :: acc in
    match token with
    | At (_, Eof) -> (acc', error_flag)
    | _ ->
        loop acc' lex'
          (error_flag
          || match token with At (_, Token.Error _) -> true | _ -> false)
  in
  let l, f = loop [] lex false in
  (`List (List.rev l), f)

let report_ast (ast : 'id Syntax.t Located.t) : Yojson.Basic.t =
  SyntaxReport.ast_to_json ast

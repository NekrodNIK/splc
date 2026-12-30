type expr_desc =
  | CallExpr of Id.t * expr_node list
  | BinOpExpr of Syntax.binop * expr_node * expr_node
  | UnaryOpExpr of Syntax.unop * expr_node
  | FieldExpr of expr_node * string
  | IndexExpr of expr_node * expr_node
  | IdentExpr of Id.t
  | LitExpr of Lit.t
  | CastExpr of Types.t * expr_node
  | ErrorExpr of Errors.error

and stmt_desc =
  | ExprStmt of expr_node
  | ReturnStmt of expr_node option
  | DeclStmt of Id.t * expr_node option
  | AssignStmt of expr_node * expr_node
  | IfStmt of expr_node * stmt_node * stmt_node option
  | WhileStmt of expr_node * stmt_node
  | ContinueStmt
  | BreakStmt
  | BlockStmt of stmt_node list
  | ErrorStmt of Errors.error

and top_decl_desc =
  | FuncTopDecl of Id.t * Id.t list * stmt_node option
  | StructTopDecl of Id.t * (string * Types.t) list

and expr_node = { desc : expr_desc; loc : Located.location; type_ : Types.t }
and stmt_node = { desc : stmt_desc; loc : Located.location }
and top_decl_node = { desc : top_decl_desc; loc : Located.location }
and t = { top_decls : top_decl_node list }

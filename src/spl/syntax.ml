type binop =
  | AddOp
  | SubOp
  | MulOp
  | DivOp
  | AndOp
  | OrOp
  | LtOp
  | LeOp
  | GtOp
  | GeOp
  | EqOp
  | NeOp

type unop = NegOp | NotOp

let binop_to_string = function
  | AndOp -> "&&"
  | OrOp -> "||"
  | EqOp -> "=="
  | NeOp -> "!="
  | LtOp -> "<"
  | LeOp -> "<="
  | GtOp -> ">"
  | GeOp -> ">="
  | AddOp -> "+"
  | SubOp -> "-"
  | MulOp -> "*"
  | DivOp -> "/"

let unop_to_string = function NegOp -> "-" | NotOp -> "!"

type 'id expr =
  | BinaryExpr of { op : binop; lhs : 'id lexpr; rhs : 'id lexpr }
  | UnaryExpr of { op : unop; operand : 'id lexpr }
  | CallExpr of { callee : 'id lexpr; args : 'id lexpr list }
  | FieldExpr of { base : 'id lexpr; field : lstring }
  | IndexExpr of { base : 'id lexpr; expr : 'id lexpr }
  | IdentExpr of 'id
  | LitExpr of Lit.t
  | CastExpr of { ty : Types.t; operand : 'id lexpr }
  | ErrorExpr of lerror

and 'id stmt =
  | BlockStmt of 'id lstmt list
  | ReturnStmt of 'id lexpr option
  | ExprStmt of 'id lexpr
  | DeclStmt of {
      mut : bool;
      ident : 'id lid;
      ty : lty option;
      initial : 'id lexpr option;
    }
  | AssignStmt of { lhs : 'id lexpr; rhs : 'id lexpr }
  | IfStmt of {
      cond : 'id lexpr;
      then_br : 'id lstmt;
      else_br : 'id lstmt option;
    }
  | WhileStmt of { cond : 'id lexpr; body : 'id lstmt }
  | BreakStmt
  | ContinueStmt
  | ErrorStmt of lerror

and 'id top_decl =
  | FuncTopDecl of {
      ident : 'id lid;
      params : 'id param list;
      ret_ty : lty option;
      body : 'id lstmt option;
    }
  | StructTopDecl of { ident : 'id lid; fields : field list }

and 'id ltop_decl = 'id top_decl Located.t
and 'id lstmt = 'id stmt Located.t
and 'id lexpr = 'id expr Located.t
and lerror = Errors.t Located.t
and 'id lid = 'id Located.t
and lty = Types.t Located.t
and lstring = string Located.t
and 'id param = 'id lid * lty option
and field = lstring * lty option

type 'id t = 'id ltop_decl list

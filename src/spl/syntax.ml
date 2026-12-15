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
      ident : 'id typed_ident;
      initial : 'id lexpr option;
    }
  | AssignStmt of { ident : 'id lid; expr : 'id lexpr }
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
      params : 'id typed_ident list;
      ret_ty : Types.t;
      body : 'id lstmt option;
    }
  | StructTopDecl of { ident : lstring; fields : typed_string list }

and 'id typed_ident = 'id lid * Types.t
and typed_string = lstring * Types.t
and lstring = string Located.t
and 'id ltop_decl = 'id top_decl Located.t
and 'id lstmt = 'id stmt Located.t
and 'id lexpr = 'id expr Located.t
and lerror = Errors.t Located.t
and 'id lid = 'id Located.t
and ltype = Types.t Located.t

type 'id t = 'id ltop_decl list

let binop_precedence = function
  | AndOp | OrOp -> 1
  | EqOp | NeOp -> 2
  | LtOp | LeOp | GtOp | GeOp -> 3
  | AddOp | SubOp -> 4
  | MulOp | DivOp -> 5

let binop_min_precedence = 1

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

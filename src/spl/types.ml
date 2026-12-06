type t =
  | Int8Type
  | Int16Type
  | Int32Type
  | Int64Type
  | StringType
  | BoolType
  | VoidType
  | FunType of t list * t
  | UndefType
[@@deriving show]

let rec to_string = function
  | Int8Type -> "Int8"
  | Int16Type -> "Int16"
  | Int32Type -> "Int32"
  | Int64Type -> "Int64"
  | StringType -> "String"
  | BoolType -> "Bool"
  | VoidType -> "Void"
  | FunType (args, ret) ->
      let args_str = String.concat ", " (List.map to_string args) in
      let ret_str = to_string ret in
      [%string "(%{args_str}) -> %{ret_str}"]
  | UndefType -> "Undef"

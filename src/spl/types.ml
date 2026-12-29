type t =
  | NamedType of string
  | Int8Type
  | Int16Type
  | Int32Type
  | Int64Type
  | BoolType
  | VoidType
  | StringType
  | ArrayType of t * int64
  | StructType of (string * t) list
  | FunType of t list * t
[@@deriving show]

let rec to_string = function
  | NamedType s -> s
  | Int8Type -> "Int8"
  | Int16Type -> "Int16"
  | Int32Type -> "Int32"
  | Int64Type -> "Int64"
  | BoolType -> "Bool"
  | VoidType -> "Void"
  | StringType -> "String"
  | ArrayType (ty, size) -> [%string "%{to_string ty}[%{size#Int64}]"]
  | StructType fields ->
      let fields_str =
        String.concat ", "
          (List.map (fun (s, ty) -> [%string "(%{s}, %{to_string ty}"]) fields)
      in
      [%string "struct { %{fields_str} }"]
  | FunType (args, ret) ->
      let args_str = String.concat ", " (List.map to_string args) in
      let ret_str = to_string ret in
      [%string "(%{args_str}) -> %{ret_str}"]

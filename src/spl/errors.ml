type t =
  | UnterminatedMultilineComment
  | UnterminatedStringLiteral
  | UnknownEscapeSequence
  | UnknownToken of char
  | MissingSemi
  | Expected of { expected : string; actual : string }
  | UndeclaredIdentifier of string
  | Redeclaration of string
  | ExpressionResultUnused
  | AssignToImmutable of string
  | ContinueOutsideLoop
  | MissingReturn
  | MissingReturnType
  | MissingParamType
  | MissingDeclType
  | VoidDeclType
  | UnsupportedCallee
  | FewArgsToCall
  | BreakOutsideLoop
  | TypeMismatch
  | NumberOfArgsMismatch
[@@deriving show]

type error = t Located.t

let to_string = function
  | UnterminatedMultilineComment -> "unterminated multi-line comment"
  | UnterminatedStringLiteral -> "unterminated string literal"
  | UnknownEscapeSequence -> "unknown escape sequence"
  | UnknownToken ch -> [%string "unknown token '%{String.of_char ch}'"]
  | MissingSemi -> "missing semicolon"
  | Expected { expected; actual } ->
      [%string "expected '%{expected}', actual: '%{actual}'"]
  | UndeclaredIdentifier id -> [%string "undeclared identifier '%{id}'"]
  | Redeclaration id -> [%string "redeclaration of %{id}"]
  | ExpressionResultUnused -> "expression result unused"
  | AssignToImmutable id ->
      [%string "cannot assign to immutable variable '%{id}'"]
  | ContinueOutsideLoop -> [%string "continue outside loop"]
  | MissingReturn -> [%string "missing return"]
  | MissingReturnType -> [%string "missing return type"]
  | MissingParamType -> [%string "missing parameter type"]
  | MissingDeclType -> [%string "missing declaration type"]
  | VoidDeclType -> [%string "declaration type cannot be void"]
  | UnsupportedCallee -> [%string "unsupported callee"]
  | FewArgsToCall -> [%string "too few arguments to function call"]
  | BreakOutsideLoop -> [%string "break outside loop"]
  | TypeMismatch -> [%string "type mismatch"]
  | NumberOfArgsMismatch -> [%string "number of args mismatch"]

let underline_length = function
  | UnterminatedMultilineComment | UnterminatedStringLiteral
  | UnknownEscapeSequence | UnknownToken _ | MissingSemi
  | ExpressionResultUnused ->
      1
  | Expected { actual = s }
  | UndeclaredIdentifier s
  | Redeclaration s
  | AssignToImmutable s ->
      String.length s
  | ContinueOutsideLoop -> 8
  | MissingReturn -> 1
  | MissingReturnType -> 1
  | MissingParamType -> 1
  | MissingDeclType -> 1
  | VoidDeclType -> 1
  | UnsupportedCallee -> 1
  | FewArgsToCall -> 1
  | BreakOutsideLoop -> 5
  | TypeMismatch -> 1
  | NumberOfArgsMismatch -> 1

let red s = [%string "\x1b[31m%{s}\x1b[0m"]
let bold s = [%string "\x1b[1m%{s}\x1b[0m"]

let error_message filepath src (At (loc, err) : t Located.t) =
  let lines = String.split_on_char '\n' src in
  let line = List.nth lines (loc.line - 1) in
  let line_num = Int.to_string loc.line in

  let identation = String.make (String.length line_num) ' ' in
  let underline = red @@ bold @@ String.make (underline_length err) '^' in
  {%string|
%{red @@ bold "error"}: %{to_string err}
%{identation} -> %{filepath}:%{loc.line#Int}:%{loc.col#Int}
%{identation} |
%{  line_num} | %{line}
%{identation} | %{String.make (loc.col-1) ' '}%{underline}
|}
  |> String.trim

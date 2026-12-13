open Result.Syntax

type t = { src : string; loc : Located.location }

let from_string src = { src; loc = Located.zero_location }

type 'a res = ('a, Token.t Located.t) result

let peek_nth st n : char res =
  let { src; loc } = !st in
  if loc.offset + n < String.length src then Ok src.[loc.offset + n]
  else Error (At (loc, Eof))

let peek st : char res = peek_nth st 0

let peek_string st upper : string =
  let { src; loc } = !st in
  String.sub src loc.offset (min upper (String.length src - loc.offset))

let eat st : char res =
  let { src; loc } = !st in
  let+ ch = peek st in
  st :=
    {
      src;
      loc =
        {
          offset = loc.offset + 1;
          line = (loc.line + if ch = '\n' then 1 else 0);
          col = (1 + if ch = '\n' then 0 else loc.col);
        };
    };
  ch

let rec eat_n st n : unit res =
  if n = 0 then Ok ()
  else
    let* _ = eat st in
    eat_n st (n - 1)

let eat_while st pred : string =
  let start_offset = !st.loc.offset in
  let rec go x =
    match peek st with
    | Ok ch when pred ch ->
        let _ = eat st in
        go (x + 1)
    | _ -> x
  in

  let len = go 0 in
  String.sub !st.src start_offset len

let is_digit = Char.Ascii.is_digit
let is_non_digit ch = Char.Ascii.is_letter ch || ch = '_'
let is_whitespace = function ' ' | '\t' | '\r' | '\n' -> true | _ -> false

let rec skip_multiline_comment st start_loc : unit res =
  match peek_string st 2 with
  | "*/" -> eat_n st 2
  | "" -> Error (At (start_loc, Token.Error UnterminatedMultilineComment))
  | _ ->
      let* _ = eat st in
      skip_multiline_comment st start_loc

let rec skip_trivia st : unit res =
  let _ = eat_while st is_whitespace in
  match peek_string st 2 with
  | "//" ->
      let _ = eat_while st (( <> ) '\n') in
      skip_trivia st
  | "/*" ->
      let start_loc = !st.loc in
      let* _ = eat_n st 2 in
      let* _ = skip_multiline_comment st start_loc in
      skip_trivia st
  | _ -> Ok ()

let read_number_literal st : Token.t res =
  let str = eat_while st is_digit in
  Ok (Token.NumberLiteral str)

let read_string_literal st : Token.t res =
  let* _ = eat st in
  let buf = Buffer.create 16 in
  let rec go () =
    match eat st with
    | Ok '"' -> Ok (Token.StringLiteral (Buffer.contents buf))
    | Ok '\\' -> (
        match peek st with
        | Ok (('n' | 't' | '"' | '\\') as ch) ->
            (match ch with
              | 'n' -> '\n'
              | 't' -> '\t'
              | '"' -> '"'
              | '\\' -> '\\'
              | _ -> assert false)
            |> Buffer.add_char buf;
            ignore @@ eat st;
            go ()
        | Ok _ -> Ok (Token.Error UnknownEscapeSequence)
        | Error _ -> Ok (Token.Error UnterminatedStringLiteral))
    | Ok ch ->
        Buffer.add_char buf ch;
        go ()
    | Error _ -> Ok (Token.Error UnterminatedStringLiteral)
  in
  go ()

let read_ident st : Token.t res =
  let str = eat_while st (fun ch -> is_digit ch || is_non_digit ch) in
  (match str with
    | "extern" -> Token.Extern
    | "def" -> Token.Def
    | "struct" -> Token.Struct
    | "val" -> Token.Val
    | "var" -> Token.Var
    | "return" -> Token.Return
    | "if" -> Token.If
    | "else" -> Token.Else
    | "while" -> Token.While
    | "break" -> Token.Break
    | "continue" -> Token.Continue
    | "true" -> Token.True
    | "false" -> Token.False
    | "cast" -> Token.Cast
    (* *)
    | "Int8" -> Token.Int8
    | "Int16" -> Token.Int16
    | "Int32" -> Token.Int32
    | "Int64" -> Token.Int64
    | "Bool" -> Token.Bool
    | "Void" -> Token.Void
    | "String" -> Token.String
    (* *)
    | id -> Token.Ident id)
  |> Result.ok

let next_is st ch : bool =
  match peek_nth st 1 with Ok next when next = ch -> true | _ -> false

let read_token st : Token.t Located.t res =
  let loc = !st.loc in
  let* ch = peek st in

  let one tok = Result.map (fun _ -> tok) (eat st)
  and one_err tok = Result.bind (eat st) (fun _ -> Error (At (loc, tok))) in
  let two tok = Result.map (fun _ -> tok) (eat_n st 2) in

  let token =
    match ch with
    | '(' -> one Token.LParen
    | ')' -> one Token.RParen
    | '{' -> one Token.LBrace
    | '}' -> one Token.RBrace
    | '[' -> one Token.LBracket
    | ']' -> one Token.RBracket
    | '+' -> one Token.Plus
    | '-' -> one Token.Minus
    | '*' -> one Token.Star
    | '/' -> one Token.Slash
    | ';' -> one Token.Semi
    | ':' -> one Token.Colon
    | ',' -> one Token.Comma
    | '.' -> one Token.Dot
    | '=' when next_is st '=' -> two Token.Eq
    | '=' -> one Token.Assign
    | '<' when next_is st '=' -> two Token.Le
    | '<' -> one Token.Lt
    | '>' when next_is st '=' -> two Token.Ge
    | '>' -> one Token.Gt
    | '!' when next_is st '=' -> two Token.Ne
    | '!' -> one Token.Not
    | '&' when next_is st '&' -> two Token.And
    | '|' when next_is st '|' -> two Token.Or
    | '0' -> one (Token.NumberLiteral "0")
    | '"' -> read_string_literal st
    | ch when is_digit ch -> read_number_literal st
    | ch when is_non_digit ch -> read_ident st
    | ch -> one_err (Token.Error (UnknownToken ch))
  in
  Result.map (fun x -> Located.At (loc, x)) token

let next_token st =
  let st' = ref st in
  let result =
    let* _ = skip_trivia st' in
    read_token st'
  in
  match result with Ok token | Error token -> (token, !st')

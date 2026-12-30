open Result.Syntax

type loop_ctx = { cond_bb : Llvm.llbasicblock; end_bb : Llvm.llbasicblock }

type t = {
  context : Llvm.llcontext;
  builder : Llvm.llbuilder;
  cur_module : Llvm.llmodule;
  mutable cur_func : Llvm.llvalue;
  mutable loop_ctx : loop_ctx;
  names : (Llvm.llvalue * Llvm.lltype) array;
  funcs : (Llvm.llvalue * Llvm.lltype) array;
  structs : (string, Llvm.lltype * (string * int) list) Hashtbl.t;
}

type error = GetTargetError of string | WriteToFileError of string

let i64_type st = Llvm.i64_type st.context
let i32_type st = Llvm.i32_type st.context
let i16_type st = Llvm.i16_type st.context
let i8_type st = Llvm.i8_type st.context
let i1_type st = Llvm.i1_type st.context
let void_type st = Llvm.void_type st.context
let string_type st = Llvm.pointer_type st.context

let rec type_to_lltype st = function
  | Types.Int8Type -> i8_type st
  | Types.Int16Type -> i16_type st
  | Types.Int32Type -> i32_type st
  | Types.Int64Type -> i64_type st
  | Types.BoolType -> i1_type st
  | Types.StringType -> string_type st
  | Types.VoidType -> void_type st
  | Types.ArrayType (ty, size) ->
      Llvm.array_type (type_to_lltype st ty) (Int64.to_int size)
  | Types.NamedType name -> fst (Hashtbl.find st.structs name)
  | _ -> failwith "unsupported type"

let cur_block st = Llvm.insertion_block st.builder
let append_block st name = Llvm.append_block st.context name st.cur_func

let gen_unop st op rhs =
  match op with
  | Syntax.NegOp -> Llvm.build_neg rhs "" st.builder
  | Syntax.NotOp -> Llvm.build_not rhs "" st.builder

let rec gen_lvalue st (expr : Typedtree.expr_node) =
  match expr.desc with
  | Typedtree.IdentExpr id -> fst st.names.(id.index)
  | Typedtree.FieldExpr (base, field) -> (
      let base_ptr = gen_lvalue st base in
      match base.type_ with
      | Types.NamedType name ->
          let struct_ty, fields = Hashtbl.find st.structs name in
          let idx = List.assoc field fields in
          Llvm.build_struct_gep struct_ty base_ptr idx "" st.builder
      | _ -> failwith "expected struct type")
  | Typedtree.IndexExpr (base, idx) ->
      let base_ptr = gen_lvalue st base in
      let idx_val = gen_expr st idx in
      let base_llty = type_to_lltype st base.type_ in
      let zero = Llvm.const_int (i64_type st) 0 in
      Llvm.build_gep base_llty base_ptr [| zero; idx_val |] "" st.builder
  | _ ->
      let v = gen_expr st expr in
      let ty = type_to_lltype st expr.type_ in
      let ptr = Llvm.build_alloca ty "" st.builder in
      ignore @@ Llvm.build_store v ptr st.builder;
      ptr

and gen_expr st (expr : Typedtree.expr_node) =
  match expr.desc with
  | Typedtree.LitExpr (Lit.Int n) ->
      Llvm.const_of_int64 (type_to_lltype st expr.type_) n true
  | Typedtree.LitExpr (Lit.Bool b) ->
      Llvm.const_int (i1_type st) (if b then 1 else 0)
  | Typedtree.LitExpr (Lit.String s) ->
      Llvm.build_global_stringptr s "" st.builder
  | Typedtree.IdentExpr id ->
      let ptr, type_ = st.names.(id.index) in
      Llvm.build_load type_ ptr "" st.builder
  | Typedtree.FieldExpr _ | Typedtree.IndexExpr _ ->
      let ptr = gen_lvalue st expr in
      Llvm.build_load (type_to_lltype st expr.type_) ptr "" st.builder
  | Typedtree.BinOpExpr (op, lhs, rhs) -> gen_binop st op lhs rhs
  | Typedtree.UnaryOpExpr (op, rhs) -> gen_unop st op (gen_expr st rhs)
  | Typedtree.CallExpr (id, args) ->
      let func, func_type = st.funcs.(id.index) in
      let arg_values = Array.of_list (List.map (gen_expr st) args) in
      Llvm.build_call func_type func arg_values "" st.builder
  | Typedtree.CastExpr (type_, e) ->
      let value = gen_expr st e in
      let dest_lltype = type_to_lltype st type_ in
      let src_lltype = Llvm.type_of value in
      let src_width = Llvm.integer_bitwidth src_lltype in
      let dest_width = Llvm.integer_bitwidth dest_lltype in
      if src_width < dest_width then
        if src_width = 1 then Llvm.build_zext value dest_lltype "" st.builder
        else Llvm.build_sext value dest_lltype "" st.builder
      else if src_width > dest_width then
        Llvm.build_trunc value dest_lltype "" st.builder
      else value
  | Typedtree.ErrorExpr _ -> failwith "unsupported expr"

and gen_binop st op (lhs : Typedtree.expr_node) (rhs : Typedtree.expr_node) =
  let icmp c =
    Llvm.build_icmp c (gen_expr st lhs) (gen_expr st rhs) "" st.builder
  in
  let eager build = build (gen_expr st lhs) (gen_expr st rhs) "" st.builder in
  let short_circuit ~is_and =
    let lhs = gen_expr st lhs in
    let lhs_bb = cur_block st in

    let rhs_bb = append_block st "logic.rhs" in
    let end_bb = append_block st "logic.end" in

    let _ =
      if is_and then Llvm.build_cond_br lhs rhs_bb end_bb st.builder
      else Llvm.build_cond_br lhs end_bb rhs_bb st.builder
    in
    let short_value =
      Llvm.const_int (i1_type st) (if not is_and then 1 else 0)
    in

    Llvm.position_at_end rhs_bb st.builder;
    let rhs = gen_expr st rhs in
    let rhs_bb = cur_block st in
    let _ = Llvm.build_br end_bb st.builder in

    Llvm.position_at_end end_bb st.builder;
    Llvm.build_phi [ (short_value, lhs_bb); (rhs, rhs_bb) ] "" st.builder
  in

  match op with
  | Syntax.AddOp -> eager Llvm.build_add
  | Syntax.SubOp -> eager Llvm.build_sub
  | Syntax.MulOp -> eager Llvm.build_mul
  | Syntax.DivOp -> eager Llvm.build_sdiv
  | Syntax.AndOp -> short_circuit ~is_and:true
  | Syntax.OrOp -> short_circuit ~is_and:false
  | Syntax.LtOp -> icmp Llvm.Icmp.Slt
  | Syntax.LeOp -> icmp Llvm.Icmp.Sle
  | Syntax.GtOp -> icmp Llvm.Icmp.Sgt
  | Syntax.GeOp -> icmp Llvm.Icmp.Sge
  | Syntax.EqOp -> icmp Llvm.Icmp.Eq
  | Syntax.NeOp -> icmp Llvm.Icmp.Ne

let block_is_open st =
  st.builder |> Llvm.insertion_block |> Llvm.block_terminator |> Option.is_none

let rec gen_stmt st (stmt : Typedtree.stmt_node) =
  if block_is_open st then
    match stmt.desc with
    | Typedtree.BlockStmt stmts -> List.iter (gen_stmt st) stmts
    | Typedtree.DeclStmt ((id : Id.t), expr_opt) ->
        let llty = type_to_lltype st id.meta.ty in
        let ptr = Llvm.build_alloca llty id.meta.name st.builder in
        st.names.(id.index) <- (ptr, llty);
        let value =
          match expr_opt with
          | Some expr -> gen_expr st expr
          | None -> Llvm.const_null llty
        in
        ignore @@ Llvm.build_store value ptr st.builder
    | Typedtree.AssignStmt (lhs, rhs) ->
        let ptr = gen_lvalue st lhs in
        ignore @@ Llvm.build_store (gen_expr st rhs) ptr st.builder
    | Typedtree.ReturnStmt (Some expr) ->
        ignore @@ Llvm.build_ret (gen_expr st expr) st.builder
    | Typedtree.ReturnStmt None -> ignore @@ Llvm.build_ret_void st.builder
    | Typedtree.ContinueStmt ->
        ignore @@ Llvm.build_br st.loop_ctx.cond_bb st.builder
    | Typedtree.BreakStmt ->
        ignore @@ Llvm.build_br st.loop_ctx.end_bb st.builder
    | Typedtree.IfStmt (cond_expr, then_stmt, else_opt) ->
        let then_bb = append_block st "if.then" in
        let else_bb, ifcont_bb =
          match else_opt with
          | Some _ ->
              let else_bb = append_block st "if.else" in
              let ifcont_bb = append_block st "if.cont" in
              (else_bb, ifcont_bb)
          | None -> (fun x -> (x, x)) (append_block st "if.cont")
        in

        let cond = gen_expr st cond_expr in
        let _ = Llvm.build_cond_br cond then_bb else_bb st.builder in

        let _ = gen_branch st then_bb ifcont_bb then_stmt in
        let _ = Option.iter (gen_branch st else_bb ifcont_bb) else_opt in

        Llvm.position_at_end ifcont_bb st.builder
    | Typedtree.WhileStmt (cond_expr, body_stmt) ->
        let prev_cond_bb = st.loop_ctx.cond_bb in
        let prev_end_bb = st.loop_ctx.end_bb in

        let cond_bb = append_block st "while.cond" in
        let body_bb = append_block st "while.body" in
        let end_bb = append_block st "while.end" in

        st.loop_ctx <- { cond_bb; end_bb };
        let _ = Llvm.build_br cond_bb st.builder in

        Llvm.position_at_end cond_bb st.builder;
        let cond = gen_expr st cond_expr in
        let _ = Llvm.build_cond_br cond body_bb end_bb st.builder in

        gen_branch st body_bb cond_bb body_stmt;

        st.loop_ctx <- { cond_bb = prev_cond_bb; end_bb = prev_end_bb };
        Llvm.position_at_end end_bb st.builder
    | Typedtree.ExprStmt expr ->
        let _ = gen_expr st expr in
        ()
    | Typedtree.ErrorStmt _ -> ()

and gen_branch st bb cont_bb (stmt : Typedtree.stmt_node) =
  Llvm.position_at_end bb st.builder;
  gen_stmt st stmt;
  if block_is_open st then ignore @@ Llvm.build_br cont_bb st.builder

let declare_struct st (decl : Typedtree.top_decl_node) =
  match decl.desc with
  | Typedtree.StructTopDecl (id, fields) ->
      let llty = Llvm.named_struct_type st.context id.meta.name in
      let field_indices = List.mapi (fun i (name, _) -> (name, i)) fields in
      Hashtbl.replace st.structs id.meta.name (llty, field_indices)
  | Typedtree.FuncTopDecl _ -> ()

let define_struct st (decl : Typedtree.top_decl_node) =
  match decl.desc with
  | Typedtree.StructTopDecl (id, fields) ->
      let llty, _ = Hashtbl.find st.structs id.meta.name in
      let field_tys =
        Array.of_list (List.map (fun (_, ty) -> type_to_lltype st ty) fields)
      in
      Llvm.struct_set_body llty field_tys false
  | Typedtree.FuncTopDecl _ -> ()

let gen_top_decl st (decl : Typedtree.top_decl_node) =
  match decl.desc with
  | Typedtree.FuncTopDecl (id, params, body_opt) ->
      let ret_type =
        match id.meta.ty with
        | Types.FunType (_, ret) -> ret
        | _ -> Types.VoidType
      in
      let func_type =
        Llvm.function_type
          (type_to_lltype st ret_type)
          (Array.of_list
             (List.map (fun (p : Id.t) -> type_to_lltype st p.meta.ty) params))
      in
      let func =
        match body_opt with
        | Some _ -> Llvm.define_function id.meta.name func_type st.cur_module
        | None -> Llvm.declare_function id.meta.name func_type st.cur_module
      in
      st.funcs.(id.index) <- (func, func_type)
  | Typedtree.StructTopDecl _ -> ()

let gen_func_body st (id : Id.t) (params : Id.t list)
    (body : Typedtree.stmt_node) =
  let func, _ = st.funcs.(id.index) in
  st.cur_func <- func;
  let bb = Llvm.entry_block func in
  Llvm.position_at_end bb st.builder;

  List.iteri
    (fun ind (param : Id.t) ->
      let param_value = Llvm.param func ind in
      let lltype_ = type_to_lltype st param.meta.ty in
      let ptr = Llvm.build_alloca lltype_ param.meta.name st.builder in
      let _ = Llvm.build_store param_value ptr st.builder in
      st.names.(param.index) <- (ptr, lltype_))
    params;

  gen_stmt st body;

  if block_is_open st then
    let ret_type =
      match id.meta.ty with Types.FunType (_, x) -> x | _ -> Types.VoidType
    in
    if ret_type = Types.VoidType then ignore @@ Llvm.build_ret_void st.builder
    else
      ignore
      @@ Llvm.build_ret
           (Llvm.const_null (type_to_lltype st ret_type))
           st.builder

let gen_ast st (tree : Typedtree.t) =
  List.iter (declare_struct st) tree.top_decls;
  List.iter (define_struct st) tree.top_decls;
  List.iter (gen_top_decl st) tree.top_decls;
  List.iter
    (fun (decl : Typedtree.top_decl_node) ->
      match decl.desc with
      | Typedtree.FuncTopDecl (id, params, Some body) ->
          gen_func_body st id params body
      | _ -> ())
    tree.top_decls

let rec emit ~(tree : Typedtree.t) ~num_ids ~module_name ~output_path =
  Llvm_all_backends.initialize ();
  let context = Llvm.create_context () in
  let cur_module = Llvm.create_module context module_name in
  let builder = Llvm.builder context in

  let default_ptr = Llvm.const_pointer_null (Llvm.pointer_type context) in
  let default_type = Llvm.void_type context in
  let names = Array.make num_ids (default_ptr, default_type) in
  let funcs = Array.make num_ids (default_ptr, default_type) in
  let structs = Hashtbl.create 16 in

  let cur_func =
    Llvm.declare_function "" (Llvm.function_type default_type [||]) cur_module
  in
  let bb = Llvm.entry_block cur_func in

  let st =
    {
      context;
      cur_module;
      cur_func;
      builder;
      names;
      funcs;
      structs;
      loop_ctx = { cond_bb = bb; end_bb = bb };
    }
  in

  let* () = set_target st in
  let () = gen_ast st tree in

  Llvm.delete_function cur_func;

  try Ok (Llvm.print_module output_path st.cur_module)
  with Llvm.IoError s -> Error (WriteToFileError s)

and set_target st =
  let open Llvm_target in
  let triple = "x86_64-unknown-linux-gnu" in
  let+ target =
    try Ok (Target.by_triple triple)
    with Llvm_target.Error s -> Error (GetTargetError s)
  in
  let tm = TargetMachine.create ~triple target in
  let data_layout = TargetMachine.data_layout tm |> DataLayout.as_string in
  Llvm.set_target_triple triple st.cur_module;
  Llvm.set_data_layout data_layout st.cur_module

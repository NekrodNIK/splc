type error = GetTargetError of string | WriteToFileError of string

val emit :
  tree: Typedtree.t ->
  num_ids: int ->
  module_name:string ->
  output_path:string ->
  (unit, error) result

import Monolift.Cut

/-- Monolift's experiment entry point over the vendored GoLean package. -/
def main (args : List String) : IO UInt32 :=
  match args with
  | "run-with-cut" :: rest => Monolift.Cut.main rest
  | _ => Monolift.Cut.main args

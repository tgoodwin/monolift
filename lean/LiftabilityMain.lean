import MonoliftLean.Liftability
import MonoliftLean.Boundary
import MonoliftLean.Admission

open MonoliftLean

def main : IO Unit := do
  IO.println "Liftability checks passed: pure, aliasing, singleton state, external state, and error channel."

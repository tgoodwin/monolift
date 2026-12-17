import MonoliftLean.Boundary

namespace MonoliftLean

/-- The root kinds visible to the first isolated-boundary checker. A value
argument is copied into callee-owned state; references, receivers, and globals
retain caller-visible identity unless a later contract says otherwise. -/
inductive RootKind
  | valueArgument
  | referenceArgument
  | receiver
  | global
  deriving Repr, DecidableEq

inductive Effect
  | read (root : RootKind)
  | write (root : RootKind)
  | escape (root : RootKind)
  deriving Repr, DecidableEq

structure FunctionSummary where
  arguments : List RootKind
  effects : List Effect
  deriving Repr

/-- This is the conservative effect rule for an isolated boundary. The first
model permits only effects over copied value arguments. It deliberately
refuses reference, receiver, global, and escape effects instead of assuming
ownership or synchronization. -/
def safeEffect : Effect → Prop
  | .read .valueArgument => True
  | .write .valueArgument => True
  | _ => False

def safeEffects : List Effect → Prop
  | [] => True
  | effect :: rest => safeEffect effect ∧ safeEffects rest

def isolatedAdmissible (summary : FunctionSummary) : Prop :=
  safeEffects summary.effects

/-- A value-only function that reads its copied argument passes without a
predeclared heap-ownership set. -/
def shiftSummary : FunctionSummary :=
  { arguments := [.valueArgument]
    effects := [.read .valueArgument] }

/-- A function that mutates through a pointer is refused by the isolated
boundary because its write may target caller-owned state. -/
def mutatePointerSummary : FunctionSummary :=
  { arguments := [.referenceArgument]
    effects := [.write .referenceArgument] }

theorem shift_isolated_admissible : isolatedAdmissible shiftSummary := by
  simp [isolatedAdmissible, shiftSummary, safeEffects, safeEffect]

theorem mutatePointer_isolated_not_admissible :
    ¬ isolatedAdmissible mutatePointerSummary := by
  simp [isolatedAdmissible, mutatePointerSummary, safeEffects, safeEffect]

end MonoliftLean

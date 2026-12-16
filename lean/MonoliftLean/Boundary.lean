namespace MonoliftLean

/-- Locations are abstract identities for the first boundary model. They are
not GoLean's concrete `Loc`; the model only needs alias identity and heap
ownership. -/
abbrev Loc := Nat

/-- A total heap keeps this first model small: unallocated locations are not
relevant to the generic frame and aliasing claims. -/
structure Heap where
  cell : Loc → Nat

namespace Heap

def read (heap : Heap) (loc : Loc) : Nat :=
  heap.cell loc

def write (heap : Heap) (loc : Loc) (value : Nat) : Heap :=
  { cell := fun other => if other = loc then value else heap.cell other }

@[simp] theorem read_write_same (heap : Heap) (loc : Loc) (value : Nat) :
    (heap.write loc value).read loc = value := by
  simp [read, write]

theorem read_write_other (heap : Heap) {loc other : Loc} (different : other ≠ loc)
    (value : Nat) :
    (heap.write loc value).read other = heap.read other := by
  simp [read, write, different]

end Heap

/-- An abstract resource is a set of locations. `separates` is the small
separation-logic fragment needed here: caller and callee resources do not
contain the same location. -/
abbrev Resource := Loc → Prop

def separates (left right : Resource) : Prop :=
  ∀ loc, left loc → right loc → False

structure ResourceSplit where
  caller : Resource
  callee : Resource
  disjoint : separates caller callee

/-- A write footprint satisfies the caller's frame condition when it is
separate from the caller-owned resource. -/
def preservesCallerFrame (split : ResourceSplit) (writes : Resource) : Prop :=
  separates writes split.caller

theorem calleeWrites_preserveCallerFrame (split : ResourceSplit)
    (writes : Resource) (inside : ∀ loc, writes loc → split.callee loc) :
    preservesCallerFrame split writes := by
  intro loc writesHere callerOwns
  exact split.disjoint loc callerOwns (inside loc writesHere)

inductive BoundaryKind
  | localExecution
  | isolated
  deriving Repr, DecidableEq

inductive BoundaryPhase
  | entry
  | return
  deriving Repr, DecidableEq

inductive BoundaryFailure
  | never
  | atEntry
  | atReturn
  deriving Repr, DecidableEq

/-- Boundary failure is an outcome of the boundary contract, not a Go panic or
an assumed timeout. -/
inductive BoundaryOutcome (α : Type) where
  | success (value : α)
  | failure (phase : BoundaryPhase)
  deriving Repr

/-- The first abstract boundary model. `isolated` changes location identity by
keeping callee writes in a separate heap. Failure timing is carried here so
state transfer and failure remain parts of one contract without prescribing a
transport protocol. -/
structure BoundaryModel where
  kind : BoundaryKind := .isolated
  failure : BoundaryFailure := .never
  deriving Repr

structure BoundaryState where
  caller : Heap
  callee : Heap

namespace BoundaryState

def observeCaller (state : BoundaryState) (loc : Loc) : Nat :=
  state.caller.read loc

def writeLocal (state : BoundaryState) (loc : Loc) (value : Nat) : BoundaryState :=
  { state with caller := state.caller.write loc value }

def writeIsolated (state : BoundaryState) (loc : Loc) (value : Nat) : BoundaryState :=
  { state with callee := state.callee.write loc value }

def write (model : BoundaryModel) (state : BoundaryState)
    (loc : Loc) (value : Nat) : BoundaryState :=
  match model.kind with
  | .localExecution => state.writeLocal loc value
  | .isolated => state.writeIsolated loc value

end BoundaryState

/-- A callee write in an isolated boundary cannot change the caller's value.
This is the semantic shape of the frame property; it does not depend on how
values are represented or moved over a wire. -/
theorem isolatedWrite_preservesCallerObservation (state : BoundaryState)
    (loc : Loc) (value : Nat) :
    (BoundaryState.write { kind := .isolated, failure := .never } state loc value).observeCaller loc
      = state.observeCaller loc := by
  rfl

/-- The same pointer mutation is observable locally but not through an
isolated boundary. This is a generic heap counterexample, not a theorem about
a particular Go fixture. -/
theorem pointerWrite_changesLocalButNotIsolated (state : BoundaryState)
    (loc : Loc) (value : Nat) (different : state.observeCaller loc ≠ value) :
    (BoundaryState.write { kind := .localExecution, failure := .never } state loc value).observeCaller loc
        ≠
      (BoundaryState.write { kind := .isolated, failure := .never } state loc value).observeCaller loc := by
  have notReverse : ¬ value = state.observeCaller loc := by
    intro equality
    exact different equality.symm
  simpa [BoundaryState.write, BoundaryState.writeLocal, BoundaryState.writeIsolated,
    BoundaryState.observeCaller, Heap.read, Heap.write] using notReverse

def modelFailureAtEntry : BoundaryOutcome Nat := .failure .entry

def modelFailureAtReturn : BoundaryOutcome Nat := .failure .return

end MonoliftLean

import GoLean
import Monolift.Footprint

namespace Monolift.Boundary

open GoLean GoLean.GoCore GoLean.GoCore.Machine

/-!
Pure operational boundary transitions over GoCore configurations and stores.

No `IO`, no `Json`, and no `partial def`: every helper is total and
fuel-bounded so the core boundary model stays clean for formal reasoning
and can be driven independently by the CLI harness in `Monolift.Cut`.
-/

inductive TransportPolicy where
  | passthrough
  | copyByValue
  deriving Repr, BEq

inductive GlobalPolicy where
  | shared
  | isolatePerCall
  | isolatePersistent
  deriving Repr, BEq

inductive ReceiverPolicy where
  | perCall
  | singleton
  deriving Repr, BEq

inductive ClosurePolicy where
  | copyEnvironment
  | refuse
  deriving Repr, BEq

inductive FailurePhase where
  | never
  | atEntry
  | atReturn
  deriving Repr, BEq

inductive FailureResolution where
  | halt
  | deliverError
  deriving Repr, BEq

structure BoundaryModel where
  transport : TransportPolicy := .passthrough
  globals : GlobalPolicy := .shared
  receiver : ReceiverPolicy := .perCall
  closures : ClosurePolicy := .copyEnvironment
  failure : FailurePhase := .never
  failureResolution : FailureResolution := .halt
  /-- If `some idx`, inject the configured failure only on invocation `idx`
  (0-based). `none` applies failure on every invocation. -/
  failOnlyInvocation : Option Nat := none
  deriving Repr, BEq

namespace BoundaryModel

def failureFree : BoundaryModel := {}

def copyByValue : BoundaryModel :=
  {
    transport := .copyByValue
    globals := .isolatePerCall
    receiver := .perCall
    closures := .copyEnvironment
  }

def copyNoClosures : BoundaryModel :=
  {
    transport := .copyByValue
    globals := .isolatePerCall
    receiver := .perCall
    closures := .refuse
  }

def singletonCopy : BoundaryModel :=
  {
    transport := .copyByValue
    globals := .isolatePersistent
    receiver := .singleton
    closures := .copyEnvironment
  }

def failAtEntry : BoundaryModel :=
  { failure := .atEntry, failureResolution := .halt }

def failAtReturn : BoundaryModel :=
  { failure := .atReturn, failureResolution := .halt }

def errorAtEntry : BoundaryModel :=
  {
    transport := .copyByValue
    globals := .isolatePerCall
    failure := .atEntry
    failureResolution := .deliverError
  }

def errorAtReturn : BoundaryModel :=
  {
    transport := .copyByValue
    globals := .isolatePerCall
    failure := .atReturn
    failureResolution := .deliverError
  }

def singletonErrorAtEntryOnce : BoundaryModel :=
  {
    transport := .copyByValue
    globals := .isolatePersistent
    receiver := .singleton
    failure := .atEntry
    failureResolution := .deliverError
    failOnlyInvocation := some 0
  }

def singletonErrorAtReturnOnce : BoundaryModel :=
  {
    transport := .copyByValue
    globals := .isolatePersistent
    receiver := .singleton
    failure := .atReturn
    failureResolution := .deliverError
    failOnlyInvocation := some 0
  }

def shouldFailOn (m : BoundaryModel) (invIdx : Nat) : Bool :=
  match m.failure with
  | .never => false
  | .atEntry | .atReturn =>
      match m.failOnlyInvocation with
      | none => true
      | some target => invIdx == target

def label (m : BoundaryModel) : String :=
  if m == .failureFree then "failure-free"
  else if m == .copyByValue then "copy-by-value"
  else if m == .copyNoClosures then "copy-no-closures"
  else if m == .singletonCopy then "singleton-copy"
  else if m == .failAtEntry then "fail-at-entry"
  else if m == .failAtReturn then "fail-at-return"
  else if m == .errorAtEntry then "error-at-entry"
  else if m == .errorAtReturn then "error-at-return"
  else if m == .singletonErrorAtEntryOnce then "singleton-error-at-entry-once"
  else if m == .singletonErrorAtReturnOnce then "singleton-error-at-return-once"
  else "custom"

def transportLabel (m : BoundaryModel) : String :=
  match m.transport, m.globals, m.receiver, m.closures with
  | .passthrough, .shared, _, _ => "passthrough"
  | .copyByValue, .isolatePersistent, .singleton, _ => "singleton-copy"
  | .copyByValue, .isolatePerCall, .perCall, .copyEnvironment => "copy-by-value"
  | .copyByValue, .isolatePerCall, .perCall, .refuse => "copy-no-closures"
  | _, _, _, _ => "custom"

def parse (s : String) : Except String BoundaryModel :=
  match s with
  | "failure-free" => .ok .failureFree
  | "copy-by-value" => .ok .copyByValue
  | "copy-no-closures" => .ok .copyNoClosures
  | "singleton-copy" => .ok .singletonCopy
  | "fail-at-entry" => .ok .failAtEntry
  | "fail-at-return" => .ok .failAtReturn
  | "error-at-entry" => .ok .errorAtEntry
  | "error-at-return" => .ok .errorAtReturn
  | "singleton-error-at-entry-once" => .ok .singletonErrorAtEntryOnce
  | "singleton-error-at-return-once" => .ok .singletonErrorAtReturnOnce
  | _ =>
      .error s!"unsupported boundary model {s}; expected failure-free, copy-by-value, copy-no-closures, singleton-copy, fail-at-entry, fail-at-return, error-at-entry, error-at-return, singleton-error-at-entry-once, or singleton-error-at-return-once"

end BoundaryModel

/-- Persistent remote-service state carried across repeated invocations of a cut
under `ReceiverPolicy.singleton` / `GlobalPolicy.isolatePersistent`. The
driver seeds `remoteGlobals?` with the globals as they stand right after
package initialization, because the remote service starts from startup state
rather than from the caller's state at the first call. -/
structure PersistentState where
  receiverMap : List (Addr × Addr) := []
  remoteGlobals? : Option (List (Nat × HeapCell)) := none
  deriving Repr

/-- Per-invocation boundary state saved at cut entry and restored at exit. -/
structure SavedInvocation where
  savedCallerGlobals : List (Nat × HeapCell) := []
  deriving Repr

/-- Memoized heap-graph copy state. Sharing one `CopyState` across the
arguments of a single call preserves intra-message aliasing and terminates on
cyclic object graphs while severing every reference into the caller heap. -/
structure CopyState where
  store : Store
  memo : List (Addr × Addr) := []

def replaceBaseAddr (newAddr : Addr) : Loc → Loc
  | .base _ => .base newAddr
  | .field b tid fieldName => .field (replaceBaseAddr newAddr b) tid fieldName
  | .index b idx => .index (replaceBaseAddr newAddr b) idx

def lookupMemo (memo : List (Addr × Addr)) (oldAddr : Addr) : Option Addr :=
  match memo with
  | [] => none
  | (a, b) :: rest => if a == oldAddr then some b else lookupMemo rest oldAddr

def copyFuel (s : Store) : Nat :=
  s.heap.size * 16 + 256

mutual

def copyCell (fuel : Nat) (closures : ClosurePolicy) (st : CopyState) (oldAddr : Addr) :
    Except Stop (Addr × CopyState) :=
  match lookupMemo st.memo oldAddr with
  | some newAddr => .ok (newAddr, st)
  | none =>
      match fuel with
      | 0 => .error (.internal "boundary copy: fuel exhausted")
      | fuel' + 1 =>
          match Heap.lookup st.store.heap (.base oldAddr) with
          | none => .error (.internal s!"boundary copy: dangling address {repr oldAddr}")
          | some .dead =>
              let (newLoc, s1) := st.store.allocCell .dead
              let newAddr := Footprint.locBaseAddr newLoc
              .ok (newAddr, { store := s1, memo := (oldAddr, newAddr) :: st.memo })
          | some (.chanPayload _ _ _) =>
              .error (.unsupported "boundary copy: cannot copy channel across cut")
          | some (.value ty v) => do
              let (newLoc, s1) := st.store.allocCell (.value ty v)
              let newAddr := Footprint.locBaseAddr newLoc
              let st1 : CopyState := { store := s1, memo := (oldAddr, newAddr) :: st.memo }
              let (v', st2) ← copyValue fuel' closures st1 v
              let s3 ← st2.store.updateCell newAddr (fun _ => .ok (.value ty v'))
              .ok (newAddr, { st2 with store := s3 })
          | some (.mapPayload entries nextId) => do
              let (newLoc, s1) := st.store.allocCell (.mapPayload #[] nextId)
              let newAddr := Footprint.locBaseAddr newLoc
              let st1 : CopyState := { store := s1, memo := (oldAddr, newAddr) :: st.memo }
              let (entries', st2) ← copyMapEntries fuel' closures st1 entries.toList
              let s3 ← st2.store.updateCell newAddr (fun _ => .ok (.mapPayload entries'.toArray nextId))
              .ok (newAddr, { st2 with store := s3 })

def copyValue (fuel : Nat) (closures : ClosurePolicy) (st : CopyState) (v : GoValue) :
    Except Stop (GoValue × CopyState) :=
  match fuel with
  | 0 => .error (.internal "boundary copy: fuel exhausted")
  | fuel' + 1 =>
      match v with
      | .unit | .bool _ | .int _ _ | .float _ _ | .string _ | .nil | .syncData _ =>
          .ok (v, st)
      | .addr loc => do
          let (newAddr, st') ← copyCell fuel' closures st (Footprint.locBaseAddr loc)
          .ok (.addr (replaceBaseAddr newAddr loc), st')
      | .interface dyn inner => do
          let (inner', st') ← copyValue fuel' closures st inner
          .ok (.interface dyn inner', st')
      | .struct tid fields => do
          let (fields', st') ← copyStructFields fuel' closures st fields.toList
          .ok (.struct tid fields'.toArray, st')
      | .array elems => do
          let (elems', st') ← copyValueList fuel' closures st elems.toList
          .ok (.array elems'.toArray, st')
      | .slice sv =>
          match sv.base with
          | none => .ok (.slice sv, st)
          | some loc => do
              let (newAddr, st') ← copyCell fuel' closures st (Footprint.locBaseAddr loc)
              .ok (.slice { sv with base := some (replaceBaseAddr newAddr loc) }, st')
      | .map mv =>
          match mv.base with
          | none => .ok (.map mv, st)
          | some loc => do
              let (newAddr, st') ← copyCell fuel' closures st (Footprint.locBaseAddr loc)
              .ok (.map { mv with base := some (replaceBaseAddr newAddr loc) }, st')
      | .chan _ =>
          .error (.unsupported "boundary copy: cannot copy channel across cut")
      | .funcVal fid captured =>
          match closures with
          | .refuse =>
              .error (.unsupported s!"boundary copy: cannot serialize closure {fid.key} across cut")
          | .copyEnvironment => do
              let (captured', st') ← copyValueList fuel' closures st captured
              .ok (.funcVal fid captured', st')

def copyValueList (fuel : Nat) (closures : ClosurePolicy) (st : CopyState) :
    List GoValue → Except Stop (List GoValue × CopyState)
  | [] => .ok ([], st)
  | v :: rest => do
      let (v', st1) ← copyValue fuel closures st v
      let (rest', st2) ← copyValueList fuel closures st1 rest
      .ok (v' :: rest', st2)

def copyStructFields (fuel : Nat) (closures : ClosurePolicy) (st : CopyState) :
    List (String × GoValue) → Except Stop (List (String × GoValue) × CopyState)
  | [] => .ok ([], st)
  | (name, v) :: rest => do
      let (v', st1) ← copyValue fuel closures st v
      let (rest', st2) ← copyStructFields fuel closures st1 rest
      .ok ((name, v') :: rest', st2)

def copyMapEntries (fuel : Nat) (closures : ClosurePolicy) (st : CopyState) :
    List (Nat × GoValue × GoValue) → Except Stop (List (Nat × GoValue × GoValue) × CopyState)
  | [] => .ok ([], st)
  | (id, k, v) :: rest => do
      let (k', st1) ← copyValue fuel closures st k
      let (v', st2) ← copyValue fuel closures st1 v
      let (rest', st3) ← copyMapEntries fuel closures st2 rest
      .ok ((id, k', v') :: rest', st3)

end

def copyCellInPlace (closures : ClosurePolicy) (st : CopyState) (loc : Loc) :
    Except Stop CopyState := do
  let baseAddr := Footprint.locBaseAddr loc
  match Heap.lookup st.store.heap (.base baseAddr) with
  | some (.value ty v) =>
      let (v', st') ← copyValue (copyFuel st.store) closures st v
      let s' ← st'.store.updateCell baseAddr (fun _ => .ok (.value ty v'))
      .ok { st' with store := s' }
  | _ => .ok st

def copyCellsInPlace (closures : ClosurePolicy) (st : CopyState) :
    List Loc → Except Stop CopyState
  | [] => .ok st
  | loc :: rest => do
      let st' ← copyCellInPlace closures st loc
      copyCellsInPlace closures st' rest

def snapshotGlobalsAux (heap : Heap) : Nat → Nat → List (Nat × HeapCell)
  | _, 0 => []
  | idx, n + 1 =>
      match heap[idx]? with
      | some cell => (idx, cell) :: snapshotGlobalsAux heap (idx + 1) n
      | none => snapshotGlobalsAux heap (idx + 1) n

def snapshotGlobals (ctx : ProgramCtx) (s : Store) : List (Nat × HeapCell) :=
  snapshotGlobalsAux s.heap 0 ctx.globals.size

def restoreGlobalsAux (s : Store) : List (Nat × HeapCell) → Except Stop Store
  | [] => .ok s
  | (gid, cell) :: rest => do
      let s' ← s.updateCell ⟨gid⟩ (fun _ => .ok cell)
      restoreGlobalsAux s' rest

def restoreGlobals (saved : List (Nat × HeapCell)) (s : Store) : Except Stop Store :=
  restoreGlobalsAux s saved

def globalLocList : Nat → Nat → List Loc
  | _, 0 => []
  | idx, n + 1 => Loc.base ⟨idx⟩ :: globalLocList (idx + 1) n

def paramLocsOf (frameEnv : LocalEnv) : List Param → List Loc
  | [] => []
  | p :: rest =>
      match frameEnv.lookup p.id with
      | some loc => loc :: paramLocsOf frameEnv rest
      | none => paramLocsOf frameEnv rest

/-- Bind the first parameter (receiver) to a persistent remote instance under
`ReceiverPolicy.singleton`. Monolift fixes singleton placement at startup and
never migrates running state, so the remote service builds its own instance:
on the first call for a given caller address, allocate a fresh remote cell
holding the zero value of the receiver's type and record the mapping. The
caller's object is never copied. Later calls reuse the same remote cell, so
service state persists across invocations while staying isolated from the
caller heap. -/
private def bindSingletonReceiver (ctx : ProgramCtx) (closures : ClosurePolicy) (st : CopyState)
    (persistent : PersistentState) (recvLoc : Loc) :
    Except Stop (CopyState × PersistentState) := do
  let recvCellAddr := Footprint.locBaseAddr recvLoc
  match Heap.lookup st.store.heap (.base recvCellAddr) with
  | some (.value ty (.addr loc)) =>
      let oldAddr := Footprint.locBaseAddr loc
      match lookupMemo persistent.receiverMap oldAddr with
      | some remoteAddr =>
          let s' ← st.store.updateCell recvCellAddr (fun _ =>
            .ok (.value ty (.addr (replaceBaseAddr remoteAddr loc))))
          .ok ({ store := s', memo := (oldAddr, remoteAddr) :: st.memo }, persistent)
      | none =>
          match Heap.lookup st.store.heap (.base oldAddr) with
          | some (.value objTy _) =>
              let zero ← defaultValue ctx objTy
              let (remoteLoc, s1) := st.store.allocCell (.value objTy zero)
              let remoteAddr := Footprint.locBaseAddr remoteLoc
              let s' ← s1.updateCell recvCellAddr (fun _ =>
                .ok (.value ty (.addr (replaceBaseAddr remoteAddr loc))))
              let persistent' := { persistent with receiverMap := (oldAddr, remoteAddr) :: persistent.receiverMap }
              .ok ({ store := s', memo := (oldAddr, remoteAddr) :: st.memo }, persistent')
          | _ =>
              .error (.unsupported "boundary singleton: receiver does not point to a value cell")
  | _ =>
      let st' ← copyCellInPlace closures st recvLoc
      .ok (st', persistent)

/-- Apply boundary entry behavior right after GoCore pushes the cut frame
(before the cut body executes any statement). -/
def onEntry (ctx : ProgramCtx) (model : BoundaryModel) (cut : FuncId)
    (persistent : PersistentState) (c : Config) (s : Store) :
    Except Stop (Store × SavedInvocation × PersistentState) := do
  let savedCallerGlobals :=
    if model.globals != .shared then snapshotGlobals ctx s else []
  let mut st : CopyState := { store := s }
  let mut pers := persistent
  match model.globals with
  | .shared => pure ()
  | .isolatePerCall =>
      st ← copyCellsInPlace model.closures st (globalLocList 0 ctx.globals.size)
  | .isolatePersistent =>
      match pers.remoteGlobals? with
      | some remoteG =>
          let s' ← restoreGlobals remoteG st.store
          st := { st with store := s' }
      | none =>
          st ← copyCellsInPlace model.closures st (globalLocList 0 ctx.globals.size)
  if model.transport == .copyByValue then
    match c with
    | .exec _ frameEnv (Frame.frame _ _ resultLocs _ _ :: _) =>
        let orderedParams : List Loc :=
          match findFunctionIn? ctx.program.funcs cut with
          | some fn => paramLocsOf frameEnv fn.args.toList
          | none => Footprint.difference (Footprint.envRoots frameEnv) resultLocs
        match model.receiver, orderedParams with
        | .singleton, recvLoc :: restParams =>
            let (st1, pers1) ← bindSingletonReceiver ctx model.closures st pers recvLoc
            pers := pers1
            st ← copyCellsInPlace model.closures st1 restParams
        | _, allParams =>
            st ← copyCellsInPlace model.closures st allParams
    | _ => pure ()
  .ok (st.store, { savedCallerGlobals }, pers)

/-- Apply boundary return behavior right before GoCore pops the cut frame:
- for `isolatePersistent`, save the remote service's updated globals into
  `PersistentState` and restore the caller's saved globals;
- for `isolatePerCall`, restore the caller's saved globals;
- for `copyByValue`, deep-copy every result cell's value graph. -/
def onReturn (ctx : ProgramCtx) (model : BoundaryModel)
    (persistent : PersistentState) (saved : SavedInvocation)
    (resultLocs : List Loc) (s : Store) : Except Stop (Store × PersistentState) := do
  let mut s' := s
  let mut pers := persistent
  match model.globals with
  | .shared => pure ()
  | .isolatePerCall =>
      s' ← restoreGlobals saved.savedCallerGlobals s'
  | .isolatePersistent =>
      pers := { pers with remoteGlobals? := some (snapshotGlobals ctx s') }
      s' ← restoreGlobals saved.savedCallerGlobals s'
  if model.transport == .copyByValue then
    let st ← copyCellsInPlace model.closures { store := s' } resultLocs
    s' := st.store
  .ok (s', pers)

/-- Check whether `ty` is Go's predeclared `error` interface type. -/
def isErrorTy (ctx : ProgramCtx) : Ty → Bool
  | .interface id => id.key == "error"
  | .defined idx =>
      match ctx.types[idx]? with
      | some (id, _) => id.key == "error"
      | none => false
  | _ => false

/-- True iff the function declares at least one result and its final result
has Go's `error` type. -/
def hasErrorChannel (ctx : ProgramCtx) (fn : Func) : Bool :=
  match fn.results.toList.reverse with
  | last :: _ => isErrorTy ctx last.typ
  | [] => false

private def writeErrorResults (ctx : ProgramCtx) (phase : String) (s : Store) :
    List (Param × Loc) → Except Stop Store
  | [] => .ok s
  | [(_, loc)] => do
      let errVal := runtimeErrorValue s!"monolift: boundary failure at {phase}"
      s.updateCell (Footprint.locBaseAddr loc) (fun cell =>
        match cell with
        | .value ty _ => .ok (.value ty errVal)
        | other => .ok other)
  | (param, loc) :: rest => do
      let zeroVal ← defaultValue ctx param.typ
      let s' ← s.updateCell (Footprint.locBaseAddr loc) (fun cell =>
        match cell with
        | .value ty _ => .ok (.value ty zeroVal)
        | other => .ok other)
      writeErrorResults ctx phase s' rest

/-- Attempt to deliver a caller-visible Go `error` at a cut frame (`atEntry`
or `atReturn`). Returns `none` if the cut signature has no trailing `error`
result slot (`no-error-channel`), or `some (exitConfig, store')` where
`exitConfig` exits the cut frame immediately with `(zero..., boundaryError)`. -/
def deliverError (ctx : ProgramCtx) (cut : FuncId) (phase : String)
    (c : Config) (s : Store) : Except Stop (Option (Config × Store)) := do
  match findFunctionIn? ctx.program.funcs cut with
  | none => .ok none
  | some fn =>
      if !hasErrorChannel ctx fn then
        .ok none
      else
        match c with
        | .exec _ _ (Frame.frame targets tenv resultLocs _ fid :: k)
        | .next (Frame.frame targets tenv resultLocs _ fid :: k)
        | .signal .ret (Frame.frame targets tenv resultLocs _ fid :: k) =>
            if fn.results.size != resultLocs.length then
              .error (.internal s!"boundary error delivery: result arity mismatch for {cut.key}")
            else
              let pairs := fn.results.toList.zip resultLocs
              let s' ← writeErrorResults ctx phase s pairs
              .ok (some (.next (.frame targets tenv resultLocs [] k fid), s'))
        | _ => .ok none

end Monolift.Boundary

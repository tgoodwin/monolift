import GoLean
import Monolift.Boundary
import Monolift.Footprint

namespace Monolift.Cut

open GoLean GoLean.GoCore GoLean.GoCore.Machine
open Monolift.Boundary
open Lean

structure CutArgs where
  input : Option String := none
  functionName : Option String := none
  cut : Option String := none
  listFuncs : Bool := false
  fuel : Nat := 100000
  stopOnEntry : Bool := false
  boundary : BoundaryModel := .failureFree

private def usage : String :=
  "usage: run-with-cut --input <wire.json> [--list-funcs | --function <entry> --cut <FuncId> [--fuel <n>] [--boundary failure-free|copy-by-value|copy-no-closures|singleton-copy|fail-at-entry|fail-at-return|error-at-entry|error-at-return|singleton-error-at-entry-once|singleton-error-at-return-once] [--stop-on-entry]]"

private def parseNat (s : String) : Except String Nat :=
  match s.toNat? with
  | some n => .ok n
  | none => .error s!"expected nonnegative integer, got {s}"

private def parseArgs : List String → CutArgs → Except String CutArgs
  | [], cfg => .ok cfg
  | "--input" :: path :: rest, cfg => parseArgs rest { cfg with input := some path }
  | "--function" :: name :: rest, cfg => parseArgs rest { cfg with functionName := some name }
  | "--cut" :: name :: rest, cfg => parseArgs rest { cfg with cut := some name }
  | "--list-funcs" :: rest, cfg => parseArgs rest { cfg with listFuncs := true }
  | "--fuel" :: n :: rest, cfg => do
      parseArgs rest { cfg with fuel := (← parseNat n) }
  | "--boundary" :: name :: rest, cfg => do
      parseArgs rest { cfg with boundary := (← BoundaryModel.parse name) }
  | "--stop-on-entry" :: rest, cfg => parseArgs rest { cfg with stopOnEntry := true }
  | flag :: _, _ => .error s!"unknown or incomplete option: {flag}\n{usage}"

def valuesJson (values : List GoValue) : Json :=
  Json.arr ((values.map (fun value => Json.str s!"{repr value}")).toArray)

def entryEvent (cut : String) (invocation step thread : Nat) (args : List GoValue) : Json :=
  Json.mkObj [
    ("event", Json.str "entry"),
    ("func", Json.str cut),
    ("invocation", Lean.toJson invocation),
    ("thread", Lean.toJson thread),
    ("step", Lean.toJson step),
    ("args", valuesJson args)
  ]

def returnEvent (cut : String) (invocation step thread : Nat) (results : List GoValue) : Json :=
  Json.mkObj [
    ("event", Json.str "return"),
    ("func", Json.str cut),
    ("invocation", Lean.toJson invocation),
    ("thread", Lean.toJson thread),
    ("step", Lean.toJson step),
    ("results", valuesJson results)
  ]

def boundaryFailureEvent (cut phase resolution : String) (invocation step thread : Nat) : Json :=
  Json.mkObj [
    ("event", Json.str "boundary-failure"),
    ("func", Json.str cut),
    ("invocation", Lean.toJson invocation),
    ("phase", Json.str phase),
    ("resolution", Json.str resolution),
    ("thread", Lean.toJson thread),
    ("step", Lean.toJson step)
  ]

structure Invocation where
  index : Nat
  entryStep : Nat
  returnStep? : Option Nat := none
  args : List GoValue := []
  results? : Option (List GoValue) := none
  entry? : Option Footprint.Entry := none
  exit? : Option Footprint.Exit := none
  accesses : List (AccessKind × Loc) := []
  saved : SavedInvocation := {}
  errorDelivered : Bool := false

def invocationJson (inv : Invocation) : Json :=
  Json.mkObj [
    ("index", Lean.toJson inv.index),
    ("entryStep", Lean.toJson inv.entryStep),
    ("returnStep", match inv.returnStep? with | some s => Lean.toJson s | none => Json.null),
    ("args", valuesJson inv.args),
    ("results", match inv.results? with | some rs => valuesJson rs | none => Json.null),
    ("errorDelivered", Json.bool inv.errorDelivered),
    ("footprint", Footprint.json inv.entry? inv.exit? inv.accesses)
  ]

def resultJson (cut status : String) (panicMsg? : Option String) (boundary : BoundaryModel)
    (stopOnEntry : Bool) (steps : Nat)
    (probeResults? : Option (List GoValue))
    (invocations : List Invocation) : Json :=
  let entryCount := invocations.length
  let hitEntry := !invocations.isEmpty
  let returnObserved := invocations.any (fun inv => inv.returnStep?.isSome)
  let primaryFootprint := match invocations.head? with
    | some inv => Footprint.json inv.entry? inv.exit? inv.accesses
    | none => Footprint.json none none []
  Json.mkObj [
    ("cut", Json.str cut),
    ("status", Json.str status),
    ("panicMessage", match panicMsg? with | some msg => Json.str msg | none => Json.null),
    ("hit", Lean.toJson hitEntry),
    ("entryCount", Lean.toJson entryCount),
    ("returnObserved", Lean.toJson returnObserved),
    ("stopOnEntry", Lean.toJson stopOnEntry),
    ("boundary", Json.str boundary.label),
    ("steps", Lean.toJson steps),
    ("transport", Json.str boundary.transportLabel),
    ("probeResults", match probeResults? with | some rs => valuesJson rs | none => Json.null),
    ("footprint", primaryFootprint),
    ("invocations", Json.arr (invocations.map invocationJson).toArray)
  ]

/-- Observe selected frame exit. The empty defer list prevents duplicate return
events while deferred calls drain. -/
def selectedFrameExit (cut : FuncId) : Config → Option (List Loc)
  | .next (.frame _ _ results [] _ fid) => if fid == cut then some results else none
  | .signal .ret (.frame _ _ results [] _ fid) => if fid == cut then some results else none
  | _ => none

def selectedEntry (cut : FuncId) (c : Config) : Option (List GoValue) :=
  match entryCallSite? c with
  | some (fid, args) => if fid == cut then some args else none
  | none => none

private def setCurThreadConfig (m : MultiConfig) (c : Config) (s : Store) : MultiConfig :=
  let threads' :=
    if h : m.cur < m.threads.size then
      m.threads.set m.cur (.running c none) h
    else
      m.threads
  { m with threads := threads', shared := s }

structure CutRun where
  status : String
  panicMsg? : Option String := none
  events : List Json := []
  steps : Nat := 0
  probeResults? : Option (List GoValue) := none
  invocations : List Invocation := []

private def finalizeInvocations (completed : List Invocation) (active? : Option Invocation) : List Invocation :=
  match active? with
  | some inv => completed ++ [inv]
  | none => completed

partial def initCutLoop (fuel : Nat) (ctx : ProgramCtx) (σ : Store) (c : Config) :
    Except Stop (Store × Nat) :=
  match c with
  | .next .stop => .ok (σ, 0)
  | _ =>
      match fuel with
      | 0 => .error .fuelOut
      | fuel' + 1 =>
          match stepFn ctx σ c [] with
          | .error e => .error e
          | .ok (c', σ', _, _) =>
              match initCutLoop fuel' ctx σ' c' with
              | .error e => .error e
              | .ok (s, n) => .ok (s, n + 1)

partial def poolCutLoop (fuel : Nat) (ctx : ProgramCtx) (entryFuncId cut : FuncId)
    (probeResultLocs : List Loc)
    (boundary : BoundaryModel) (stopOnEntry : Bool) (m : MultiConfig) (r : RaceState)
    (persistent : PersistentState)
    (events : List Json) (steps : Nat)
    (cutDepth : Nat) (nextInvIndex : Nat)
    (active? : Option Invocation) (completed : List Invocation) :
    Except Stop CutRun :=
  if m.threads.isEmpty then
    .error (.internal "thread pool without a main goroutine")
  else
    match m.panicMsg? with
    | some msg =>
        .ok {
          status := "panic"
          panicMsg? := some msg
          events
          steps
          invocations := finalizeInvocations completed active?
        }
    | none =>
      match m.mainOutcome? with
      | some σf =>
          match loadMany ctx σf probeResultLocs with
          | .error e => .error e
          | .ok probeVals =>
              .ok {
                status := "ok"
                events
                steps
                probeResults? := some probeVals
                invocations := finalizeInvocations completed active?
              }
      | none =>
        if (runnableIdxs ctx m.shared m.threads).isEmpty then
          .ok {
            status := (deadlockStop ctx m.shared m.threads).status
            events
            steps
            invocations := finalizeInvocations completed active?
          }
        else
          match fuel with
          | 0 => .error .fuelOut
          | fuel' + 1 =>
            let before := m.threads[m.cur]?
            let entryArgs? := match before with
              | some (.running c none) => selectedEntry cut c
              | _ => none
            let entryHit := entryArgs?.isSome
            let startingOuter := entryHit && cutDepth == 0
            let invIdx := if startingOuter then nextInvIndex else
              match active? with | some inv => inv.index | none => nextInvIndex
            let failHere := boundary.shouldFailOn invIdx
            if startingOuter && failHere && boundary.failure == .atEntry && boundary.failureResolution == .halt then
              let args := entryArgs?.getD []
              let preEntry := match before with
                | some (.running c none) => some (Footprint.atPreEntry ctx entryFuncId cut m c args)
                | _ => none
              let inv : Invocation := { index := invIdx, entryStep := steps, args, entry? := preEntry }
              let entry := entryEvent cut.key invIdx steps m.cur args
              let failure := boundaryFailureEvent cut.key "entry" "unresolved" invIdx steps m.cur
              .ok {
                status := "boundary-failure"
                events := events ++ [entry, failure]
                steps
                invocations := completed ++ [inv]
              }
            else if startingOuter && stopOnEntry then
              let args := entryArgs?.getD []
              let preEntry := match before with
                | some (.running c none) => some (Footprint.atPreEntry ctx entryFuncId cut m c args)
                | _ => none
              let inv : Invocation := { index := invIdx, entryStep := steps, args, entry? := preEntry }
              let ev := entryEvent cut.key invIdx steps m.cur args
              .ok {
                status := "cut-hit"
                events := events ++ [ev]
                steps
                invocations := completed ++ [inv]
              }
            else
              let events := match entryArgs? with
                | some args => events ++ [entryEvent cut.key invIdx steps m.cur args]
                | none => events
              let exitLocs? := match before with
                | some (.running c none) => selectedFrameExit cut c
                | _ => none
              let returnValues? : Except Stop (Option (List GoValue)) :=
                match exitLocs? with
                | none => .ok none
                | some locs => (loadMany ctx m.shared locs).map some
              match returnValues? with
              | .error e => .error e
              | .ok returnValues? =>
                  let exitingOuter := returnValues?.isSome && cutDepth == 1
                  let alreadyDelivered := match active? with
                    | some inv => inv.errorDelivered
                    | none => false
                  if exitingOuter && !alreadyDelivered && failHere && boundary.failure == .atReturn && boundary.failureResolution == .halt then
                    let results := returnValues?.getD []
                    let ret := returnEvent cut.key invIdx steps m.cur results
                    let failure := boundaryFailureEvent cut.key "return" "unresolved" invIdx steps m.cur
                    let updatedActive? := active?.map (fun inv =>
                      let ex? := inv.entry?.map (fun e => Footprint.atExit e m results)
                      { inv with returnStep? := some steps, results? := some results, exit? := ex? })
                    .ok {
                      status := "boundary-failure"
                      events := events ++ [ret, failure]
                      steps
                      invocations := finalizeInvocations completed updatedActive?
                    }
                  else if exitingOuter && !alreadyDelivered && failHere && boundary.failure == .atReturn && boundary.failureResolution == .deliverError then
                    let results := returnValues?.getD []
                    let saved := match active? with | some inv => inv.saved | none => {}
                    let exitConfig := match before with
                      | some (.running c none) => c
                      | _ => .next .stop
                    match Boundary.onReturn ctx { boundary with transport := .passthrough } persistent saved [] m.shared with
                    | .error e => .error e
                    | .ok (sRestored, persistent') =>
                        match Boundary.deliverError ctx cut "return" exitConfig sRestored with
                        | .error e => .error e
                        | .ok none =>
                            let failure := boundaryFailureEvent cut.key "return" "no-error-channel" invIdx steps m.cur
                            let updatedActive? := active?.map (fun inv =>
                              let ex? := inv.entry?.map (fun e => Footprint.atExit e m results)
                              { inv with returnStep? := some steps, results? := some results, exit? := ex? })
                            .ok {
                              status := "no-error-channel"
                              events := events ++ [failure]
                              steps
                              invocations := finalizeInvocations completed updatedActive?
                            }
                        | .ok (some (cErr, sErr)) =>
                            let failure := boundaryFailureEvent cut.key "return" "error-delivered" invIdx steps m.cur
                            let mErr := setCurThreadConfig m cErr sErr
                            let active' := active?.map (fun inv =>
                              let ex? := inv.entry?.map (fun e => Footprint.atExit e m results)
                              { inv with exit? := ex?, errorDelivered := true, saved := {} })
                            poolCutLoop fuel' ctx entryFuncId cut probeResultLocs
                              boundary stopOnEntry mErr r persistent' (events ++ [failure]) (steps + 1)
                              cutDepth nextInvIndex active' completed
                  else
                    -- Apply normal return boundary transformation (restore globals + copy results)
                    -- right before GoCore pops the cut frame.
                    let mForStep? : Except Stop (MultiConfig × PersistentState) :=
                      if exitingOuter && !alreadyDelivered then
                        let saved := match active? with | some inv => inv.saved | none => {}
                        let locs := exitLocs?.getD []
                        (Boundary.onReturn ctx boundary persistent saved locs m.shared).map (fun (s', p') =>
                          ({ m with shared := s' }, p'))
                      else
                        .ok (m, persistent)
                    match mForStep? with
                    | .error e => .error e
                    | .ok (mForStep, persistentAfterReturn) =>
                        let deliveredResults? : Except Stop (Option (List GoValue)) :=
                          match exitLocs? with
                          | none => .ok none
                          | some locs => (loadMany ctx mForStep.shared locs).map some
                        match deliveredResults? with
                        | .error e => .error e
                        | .ok deliveredResults? =>
                            match stepMulti ctx mForStep [] with
                            | .error e => .error e
                            | .ok (m', _, ev) =>
                                match raceUpdate ev m' r with
                                | .error e => .error e
                                | .ok r' =>
                                    let events := match deliveredResults? with
                                      | some results => events ++ [returnEvent cut.key invIdx (steps + 1) m.cur results]
                                      | none => events
                                    let stepAccesses := Footprint.accessLocs ev.label.trace
                                    if startingOuter then
                                      let args := entryArgs?.getD []
                                      let entrySnap? := match m'.threads[m'.cur]? with
                                        | some (.running c' none) =>
                                            Footprint.atEntry ctx entryFuncId cut m' c' args
                                        | _ => none
                                      if failHere && boundary.failure == .atEntry && boundary.failureResolution == .deliverError then
                                        let cEntered := match m'.threads[m'.cur]? with
                                          | some (.running c' none) => c'
                                          | _ => .next .stop
                                        match Boundary.deliverError ctx cut "entry" cEntered m'.shared with
                                        | .error e => .error e
                                        | .ok none =>
                                            let inv : Invocation := {
                                              index := invIdx
                                              entryStep := steps
                                              args
                                              entry? := entrySnap?
                                              accesses := stepAccesses
                                            }
                                            let failure := boundaryFailureEvent cut.key "entry" "no-error-channel" invIdx (steps + 1) m.cur
                                            .ok {
                                              status := "no-error-channel"
                                              events := events ++ [failure]
                                              steps := steps + 1
                                              invocations := completed ++ [inv]
                                            }
                                        | .ok (some (cErr, sErr)) =>
                                            let inv : Invocation := {
                                              index := invIdx
                                              entryStep := steps
                                              args
                                              entry? := entrySnap?
                                              accesses := stepAccesses
                                              errorDelivered := true
                                            }
                                            let failure := boundaryFailureEvent cut.key "entry" "error-delivered" invIdx (steps + 1) m.cur
                                            let mErr := setCurThreadConfig m' cErr sErr
                                            poolCutLoop fuel' ctx entryFuncId cut probeResultLocs
                                              boundary stopOnEntry mErr r' persistentAfterReturn (events ++ [failure]) (steps + 1)
                                              1 (nextInvIndex + 1) (some inv) completed
                                      else
                                        let cEntered := match m'.threads[m'.cur]? with
                                          | some (.running c' none) => c'
                                          | _ => .next .stop
                                        match Boundary.onEntry ctx boundary cut persistentAfterReturn cEntered m'.shared with
                                        | .error e => .error e
                                        | .ok (sAfterEntry, saved, persistentAfterEntry) =>
                                            let mAfterEntry := { m' with shared := sAfterEntry }
                                            let inv : Invocation := {
                                              index := invIdx
                                              entryStep := steps
                                              args
                                              entry? := entrySnap?
                                              accesses := stepAccesses
                                              saved
                                            }
                                            poolCutLoop fuel' ctx entryFuncId cut probeResultLocs
                                              boundary stopOnEntry mAfterEntry r' persistentAfterEntry events (steps + 1)
                                              1 (nextInvIndex + 1) (some inv) completed
                                    else
                                      let (cutDepth', active'', completed') :=
                                        if entryHit then
                                          let active' := active?.map (fun inv =>
                                            { inv with accesses := inv.accesses ++ stepAccesses })
                                          (cutDepth + 1, active', completed)
                                        else if exitingOuter then
                                          let results := deliveredResults?.getD []
                                          match active? with
                                          | some inv =>
                                              let ex? := match inv.exit? with
                                                | some existing => some existing
                                                | none => inv.entry?.map (fun e => Footprint.atExit e m results)
                                              let doneInv : Invocation := {
                                                inv with
                                                returnStep? := some (steps + 1)
                                                results? := some results
                                                exit? := ex?
                                                accesses := inv.accesses ++ stepAccesses
                                              }
                                              (0, none, completed ++ [doneInv])
                                          | none =>
                                              (0, none, completed)
                                        else if returnValues?.isSome && cutDepth > 1 then
                                          let active' := active?.map (fun inv =>
                                            { inv with accesses := inv.accesses ++ stepAccesses })
                                          (cutDepth - 1, active', completed)
                                        else if cutDepth > 0 then
                                          let active' := active?.map (fun inv =>
                                            { inv with accesses := inv.accesses ++ stepAccesses })
                                          (cutDepth, active', completed)
                                        else
                                          (cutDepth, active?, completed)
                                      poolCutLoop fuel' ctx entryFuncId cut probeResultLocs
                                        boundary stopOnEntry m' r' persistentAfterReturn events (steps + 1)
                                        cutDepth' nextInvIndex active'' completed'

def runCut (ep : CLI.EnumProgram) (cut : FuncId) (boundary : BoundaryModel)
    (fuel : Nat) (stopOnEntry : Bool) :
    Except Stop CutRun := do
  let (σ₁, initSteps) ←
    match ep.initBody? with
    | none => pure (ep.σ₀, 0)
    | some body => (initCutLoop fuel ep.ctx ep.σ₀
        (.exec body [] (.frame [] [] [] [] .stop pkgInitFuncId)))
  let (σE, argVals) ← ep.entryStore σ₁
  let (env, s₂) ← bindParams ep.ctx [] σE ep.func.args.toList argVals.toList
  let (frameEnv, s₃) ← allocDecls ep.ctx env s₂ ep.func.results.toList
  let probeResultLocs ← pinResultLocs frameEnv ep.func.results.toList
  let m : MultiConfig :=
    ⟨#[.running (.exec ep.func.body frameEnv (.frame [] [] [] [] .stop ep.func.id)) none], s₃, 0⟩
  -- A persistent remote service starts from post-initialization globals.
  let startupPersistent : PersistentState :=
    if boundary.globals == .isolatePersistent then
      { remoteGlobals? := some (Boundary.snapshotGlobals ep.ctx σ₁) }
    else {}
  poolCutLoop fuel ep.ctx ep.func.id cut probeResultLocs boundary stopOnEntry m {} startupPersistent [] initSteps 0 0 none []

def main (args : List String) : IO UInt32 := do
  match parseArgs args {} with
  | .error e =>
      IO.eprintln e
      return 2
  | .ok cfg =>
    match cfg.input with
    | none =>
        IO.eprintln usage
        return 2
    | some input =>
      if cfg.listFuncs then
        match ← ChoiceTrace.loadProgram input with
        | .error e =>
            IO.eprintln e
            return 1
        | .ok program =>
            let funcIds := program.funcs.map (fun f => Json.str f.id.key)
            let globalNames := program.globals.map (fun g => Json.str g.name)
            IO.println (Json.mkObj [
              ("funcs", Json.arr funcIds),
              ("globals", Json.arr globalNames)
            ]).compress
            return 0
      else
        match cfg.functionName, cfg.cut with
        | some functionName, some cutName =>
          match ← ChoiceTrace.loadProgram input with
          | .error e =>
              IO.eprintln e
              return 1
          | .ok program =>
            match CLI.entryArgValues program functionName #[] with
            | .error e =>
                IO.eprintln e
                return 1
            | .ok args =>
              match CLI.enumSetup program functionName args with
              | .error e =>
                  IO.eprintln s!"{e.status}: {e.message}"
                  return 1
              | .ok ep =>
                match runCut ep ⟨cutName⟩ cfg.boundary cfg.fuel cfg.stopOnEntry with
                | .error e =>
                    IO.println (Json.mkObj [("event", Json.str "cut-result"),
                      ("cut", Json.str cutName), ("status", Json.str e.status),
                      ("message", Json.str e.message),
                      ("hit", Json.bool false),
                      ("boundary", Json.str cfg.boundary.label),
                      ("transport", Json.str cfg.boundary.transportLabel)]).compress
                    return 1
                | .ok run =>
                    for event in run.events do IO.println event.compress
                    IO.println (resultJson cutName run.status run.panicMsg? cfg.boundary cfg.stopOnEntry
                      run.steps run.probeResults? run.invocations).compress
                    return if !run.invocations.isEmpty then 0 else 1
        | _, _ =>
          IO.eprintln usage
          return 2

end Monolift.Cut

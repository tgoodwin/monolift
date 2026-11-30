import GoLean
import Monolift.Footprint

namespace Monolift.Cut

open GoLean GoLean.GoCore GoLean.GoCore.Machine
open Lean

inductive BoundaryFailure where
  | never
  | atEntry
  | atReturn
  deriving Repr, BEq

/-- The first stable boundary contract selects an observation point and
reports an unresolved harness failure there. It does not claim a caller-visible
Go error, timeout, panic, or continuation rewrite. -/
structure BoundaryModel where
  failure : BoundaryFailure := .never

namespace BoundaryModel

def failureFree : BoundaryModel := { failure := .never }

def label (model : BoundaryModel) : String :=
  match model.failure with
  | .never => "failure-free"
  | .atEntry => "fail-at-entry"
  | .atReturn => "fail-at-return"

end BoundaryModel

structure CutArgs where
  input : Option String := none
  functionName : Option String := none
  cut : Option String := none
  fuel : Nat := 100000
  stopOnEntry : Bool := false
  boundary : BoundaryModel := .failureFree

private def usage : String :=
  "usage: run-with-cut --input <wire.json> --function <entry> --cut <FuncId> [--fuel <n>] [--boundary failure-free|fail-at-entry|fail-at-return] [--stop-on-entry]"

private def parseNat (s : String) : Except String Nat :=
  match s.toNat? with
  | some n => .ok n
  | none => .error s!"expected nonnegative integer, got {s}"

private def parseBoundary (s : String) : Except String BoundaryModel :=
  match s with
  | "failure-free" => .ok .failureFree
  | "fail-at-entry" => .ok { failure := .atEntry }
  | "fail-at-return" => .ok { failure := .atReturn }
  | _ => .error s!"unsupported boundary model {s}; expected failure-free, fail-at-entry, or fail-at-return"

private def parseArgs : List String → CutArgs → Except String CutArgs
  | [], cfg => .ok cfg
  | "--input" :: path :: rest, cfg => parseArgs rest { cfg with input := some path }
  | "--function" :: name :: rest, cfg => parseArgs rest { cfg with functionName := some name }
  | "--cut" :: name :: rest, cfg => parseArgs rest { cfg with cut := some name }
  | "--fuel" :: n :: rest, cfg => do
      parseArgs rest { cfg with fuel := (← parseNat n) }
  | "--boundary" :: name :: rest, cfg => do
      parseArgs rest { cfg with boundary := (← parseBoundary name) }
  | "--stop-on-entry" :: rest, cfg => parseArgs rest { cfg with stopOnEntry := true }
  | flag :: _, _ => .error s!"unknown or incomplete option: {flag}\n{usage}"

def valuesJson (values : List GoValue) : Json :=
  Json.arr ((values.map (fun value => Json.str s!"{repr value}")).toArray)

def entryEvent (cut : String) (step thread : Nat) (args : List GoValue) : Json :=
  Json.mkObj [
    ("event", Json.str "entry"),
    ("func", Json.str cut),
    ("thread", Lean.toJson thread),
    ("step", Lean.toJson step),
    ("args", valuesJson args)
  ]

def returnEvent (cut : String) (step thread : Nat) (results : List GoValue) : Json :=
  Json.mkObj [
    ("event", Json.str "return"),
    ("func", Json.str cut),
    ("thread", Lean.toJson thread),
    ("step", Lean.toJson step),
    ("results", valuesJson results)
  ]

def boundaryFailureEvent (cut phase : String) (step thread : Nat) : Json :=
  Json.mkObj [
    ("event", Json.str "boundary-failure"),
    ("func", Json.str cut),
    ("phase", Json.str phase),
    ("resolution", Json.str "unresolved"),
    ("thread", Lean.toJson thread),
    ("step", Lean.toJson step)
  ]

def resultJson (cut status : String) (boundary : BoundaryModel)
    (stopOnEntry hitEntry hitReturn : Bool) (steps : Nat)
    (footprint : Option Footprint.Entry) (accesses : List (AccessKind × Loc)) : Json :=
  Json.mkObj [
    ("cut", Json.str cut),
    ("status", Json.str status),
    ("hit", Lean.toJson hitEntry),
    ("entryCount", Lean.toJson (if hitEntry then 1 else 0)),
    ("returnObserved", Lean.toJson hitReturn),
    ("stopOnEntry", Lean.toJson stopOnEntry),
    ("boundary", Json.str boundary.label),
    ("steps", Lean.toJson steps),
    ("transport", Json.str "not-modeled"),
    ("footprint", Footprint.json footprint accesses)
  ]

/-- Observe selected frame entry and exit, with an explicit synthetic boundary
failure model. Failure modes stop the harness at the selected boundary; they do
not yet rewrite the GoCore continuation or deliver an error value to a caller.
The empty defer list prevents duplicate return events while deferred calls drain. -/
def selectedFrameExit (cut : FuncId) : Config → Option (List Loc)
  | .next (.frame _ _ results [] _ fid) => if fid == cut then some results else none
  | .signal .ret (.frame _ _ results [] _ fid) => if fid == cut then some results else none
  | _ => none

def selectedEntry (cut : FuncId) (c : Config) : Option (List GoValue) :=
  match entryCallSite? c with
  | some (fid, args) => if fid == cut then some args else none
  | none => none

structure CutRun where
  status : String
  events : List Json := []
  hitEntry : Bool := false
  hitReturn : Bool := false
  steps : Nat := 0
  footprint : Option Footprint.Entry := none
  accesses : List (AccessKind × Loc) := []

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

partial def poolCutLoop (fuel : Nat) (ctx : ProgramCtx) (cut : FuncId)
    (boundary : BoundaryModel) (stopOnEntry : Bool) (m : MultiConfig) (r : RaceState)
    (events : List Json) (hitEntry hitReturn : Bool) (steps : Nat)
    (footprint : Option Footprint.Entry)
    (accesses : List (AccessKind × Loc)) :
    Except Stop CutRun :=
  if m.threads.isEmpty then
    .error (.internal "thread pool without a main goroutine")
  else
    match m.panicMsg? with
    | some _ => .ok { status := "panic", events, hitEntry, hitReturn, steps, footprint, accesses }
    | none =>
      match m.mainOutcome? with
      | some _ => .ok { status := "ok", events, hitEntry, hitReturn, steps, footprint, accesses }
      | none =>
        if (runnableIdxs ctx m.shared m.threads).isEmpty then
          .ok { status := (deadlockStop ctx m.shared m.threads).status, events, hitEntry, hitReturn, steps, footprint, accesses }
        else
          match fuel with
          | 0 => .error .fuelOut
          | fuel' + 1 =>
            let before := m.threads[m.cur]?
            let entryArgs? := match before with
              | some (.running c none) => selectedEntry cut c
              | _ => none
            let entryHit := match entryArgs? with
              | some _ => true
              | none => false
            let entrySnapshot := match before, entryArgs? with
              | some (.running c none), some args => Footprint.atEntry m.shared.heap c args
              | _, _ => none
            let footprint := match footprint, entrySnapshot with
              | some existing, _ => some existing
              | none, snapshot => snapshot
            if entryHit && boundary.failure == .atEntry then
              let entry := entryEvent cut.key steps m.cur (entryArgs?.getD [])
              let failure := boundaryFailureEvent cut.key "entry" steps m.cur
              .ok { status := "boundary-failure", events := events ++ [entry, failure], hitEntry := true, hitReturn := hitReturn, steps := steps, footprint, accesses }
            else if entryHit && stopOnEntry then
              let ev := entryEvent cut.key steps m.cur (entryArgs?.getD [])
              .ok { status := "cut-hit", events := events ++ [ev], hitEntry := true, hitReturn := hitReturn, steps := steps, footprint, accesses }
            else
              let events := match entryArgs? with
                | some args => events ++ [entryEvent cut.key steps m.cur args]
                | none => events
              let hitEntry := hitEntry || entryHit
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
                  if returnValues?.isSome && boundary.failure == .atReturn then
                    let results := returnValues?.getD []
                    let ret := returnEvent cut.key steps m.cur results
                    let failure := boundaryFailureEvent cut.key "return" steps m.cur
                    .ok { status := "boundary-failure", events := events ++ [ret, failure], hitEntry := hitEntry, hitReturn := true, steps := steps, footprint, accesses }
                  else
                    match stepMulti ctx m [] with
                    | .error e => .error e
                    | .ok (m', _, ev) =>
                        match raceUpdate ev m' r with
                        | .error e => .error e
                        | .ok r' =>
                            let events := match returnValues? with
                              | some results => events ++ [returnEvent cut.key (steps + 1) m.cur results]
                              | none => events
                            let returnHit := match returnValues? with
                              | some _ => true
                              | none => false
                            let footprint := match footprint with
                              | some existing => some existing
                              | none => match entryArgs? with
                                | some args => match m'.threads[m'.cur]? with
                                  | some (.running c none) => Footprint.atEntry m'.shared.heap c args
                                  | _ => none
                                | none => none
                            let accesses := if (hitEntry && !hitReturn) || entryHit then
                              accesses ++ Footprint.accessLocs ev.label.trace
                            else
                              accesses
                            poolCutLoop fuel' ctx cut boundary stopOnEntry m' r' events
                              hitEntry (hitReturn || returnHit) (steps + 1) footprint accesses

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
  let m : MultiConfig :=
    ⟨#[.running (.exec ep.func.body frameEnv (.frame [] [] [] [] .stop ep.func.id)) none], s₃, 0⟩
  let run ← poolCutLoop fuel ep.ctx cut boundary stopOnEntry m {} [] false false initSteps none []
  pure run

def main (args : List String) : IO UInt32 := do
  match parseArgs args {} with
  | .error e =>
      IO.eprintln e
      return 2
  | .ok cfg =>
    match cfg.input, cfg.functionName, cfg.cut with
    | some input, some functionName, some cutName =>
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
                  ("hit", Json.bool false),
                  ("boundary", Json.str cfg.boundary.label),
                  ("transport", Json.str "not-modeled")]).compress
                return 1
            | .ok run =>
                for event in run.events do IO.println event.compress
                IO.println (resultJson cutName run.status cfg.boundary cfg.stopOnEntry
                  run.hitEntry run.hitReturn run.steps run.footprint run.accesses).compress
                return if run.hitEntry then 0 else 1
    | _, _, _ =>
      IO.eprintln usage
      return 2

end Monolift.Cut

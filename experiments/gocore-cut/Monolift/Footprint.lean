import GoLean

namespace Monolift.Footprint

open GoLean GoLean.GoCore GoLean.GoCore.Machine
open Lean

private def addUnique (loc : Loc) (locs : List Loc) : List Loc :=
  if locs.contains loc then locs else loc :: locs

private def union (left right : List Loc) : List Loc :=
  right.foldl (fun acc loc => addUnique loc acc) left

partial def valueRoots : GoValue → List Loc
  | .addr loc => [loc]
  | .interface _ value => valueRoots value
  | .struct _ fields => fields.toList.foldl (fun acc (_, value) => union acc (valueRoots value)) []
  | .array values => values.toList.foldl (fun acc value => union acc (valueRoots value)) []
  | .slice value => value.base.toList
  | .map value => value.base.toList
  | .chan value => value.base.toList
  | .funcVal _ captured => captured.foldl (fun acc value => union acc (valueRoots value)) []
  | _ => []

def envRoots (env : LocalEnv) : List Loc :=
  env.foldl (fun acc scope => scope.foldl (fun acc' (_, loc) => addUnique loc acc') acc) []

def frameRoots : Frame → List Loc
  | .seq _ env => envRoots env
  | .loop _ _ env => envRoots env
  | .frame _ env results _ _ => union (envRoots env) results
  | .deferCalleeK _ env => envRoots env
  | .deferArgsK _ _ _ env => envRoots env
  | .callValCalleeK _ _ env => envRoots env
  | .callValArgsK _ _ _ _ env => envRoots env
  | .strictK _ _ _ env => envRoots env
  | .andK _ env => envRoots env
  | .orK _ env => envRoots env
  | .ifK _ _ env => envRoots env
  | .whileK _ _ env => envRoots env
  | .callArgsK _ _ _ _ env => envRoots env
  | .stmtOpK _ _ _ _ env => envRoots env
  | .mapRangeK _ _ _ _ _ env => envRoots env
  | .mapIterK _ _ _ _ _ _ _ _ env => envRoots env
  | .chanStK _ _ _ env => envRoots env
  | .selectOpsK _ _ _ _ env => envRoots env
  | .tgtOpK _ _ _ _ _ _ _ _ _ env => envRoots env
  | .rhsK _ _ _ _ _ env => envRoots env
  | .storeK _ _ _ env => envRoots env
  | .goCalleeK _ env => envRoots env
  | .goArgsK _ _ _ env => envRoots env
  | .syncStK _ _ _ env => envRoots env
  | .atomicStK _ _ _ env => envRoots env
  | .unseqK _ _ _ _ env _ => envRoots env
  | .breakableK | .labelK _ | .boolK | .panicArgK | .panicResumeK _ | .probeK | .preprintK _ _ _ => []

def callerFrameRoots : Cont → List Loc
  | [] => []
  | frame :: rest => union (frameRoots frame) (callerFrameRoots rest)

partial def reachableFrom (heap : Heap) (pending seen : List Loc) : List Loc :=
  match pending with
  | [] => seen
  | loc :: rest =>
      if seen.contains loc then
        reachableFrom heap rest seen
      else
        let next := match Heap.lookup heap loc with
          | some (.value _ value) => valueRoots value
          | some (.mapPayload entries _) =>
              entries.toList.foldl (fun acc (_, key, value) => union acc (union (valueRoots key) (valueRoots value))) []
          | some (.chanPayload values _ _) =>
              values.toList.foldl (fun acc value => union acc (valueRoots value)) []
          | some .dead | none => []
        reachableFrom heap (union rest next) (loc :: seen)

def reachable (heap : Heap) (roots : List Loc) : List Loc :=
  reachableFrom heap roots []

def difference (left forbidden : List Loc) : List Loc :=
  left.foldl (fun acc loc => if forbidden.contains loc then acc else addUnique loc acc) []

def intersection (left right : List Loc) : List Loc :=
  left.foldl (fun acc loc => if right.contains loc then addUnique loc acc else acc) []

def accessLoc : Access → Option (AccessKind × Loc)
  | (kind, .data loc) => some (kind, loc)
  | _ => none

def accessLocs (trace : AccessTrace) : List (AccessKind × Loc) :=
  trace.foldl (fun acc event =>
    match event.access? with
    | some access => match accessLoc access with
      | some item => item :: acc
      | none => acc
    | none => acc) []

def writeLocs (accesses : List (AccessKind × Loc)) : List Loc :=
  accesses.foldl (fun acc (kind, loc) => if kind.isWrite then addUnique loc acc else acc) []

def readLocs (accesses : List (AccessKind × Loc)) : List Loc :=
  accesses.foldl (fun acc (kind, loc) => if kind.isWrite then acc else addUnique loc acc) []

structure Entry where
  callerRoots : List Loc
  cutRoots : List Loc
  transferRoots : List Loc
  callerReachable : List Loc
  cutReachable : List Loc
  overlap : List Loc
  deriving Repr

/-- Capture the heap graph at the selected function's entry. The caller side is
represented by the continuation's live environments and result cells; the cut
side includes the selected frame's local cells and actual argument values. -/
def atEntry (heap : Heap) (config : Config) (args : List GoValue) : Option Entry :=
  let capture := fun (env : LocalEnv) (results : List Loc) (k : Cont) =>
    let callerRoots := callerFrameRoots k
    let cutRoots := union (envRoots env) (args.foldl (fun acc value => union acc (valueRoots value)) [])
    let callerReachable := reachable heap callerRoots
    let cutReachable := reachable heap cutRoots
    some {
      callerRoots,
      cutRoots,
      transferRoots := results,
      callerReachable,
      cutReachable,
      overlap := intersection (difference callerReachable results) (difference cutReachable results)
    }
  match config with
  | .exec _ env (Frame.frame _ _ results _ _ :: k) => capture env results k
  | .next (Frame.frame _ env results _ _ :: k) => capture env results k
  | _ => none

def locJson (locs : List Loc) : Json :=
  Json.arr (locs.map (fun loc => Json.str s!"{repr loc}")).toArray

def accessJson (accesses : List (AccessKind × Loc)) : Json :=
  Json.arr (accesses.map (fun (kind, loc) => Json.mkObj [
    ("kind", Json.str s!"{repr kind}"),
    ("loc", Json.str s!"{repr loc}")])).toArray

def json (entry : Option Entry) (accesses : List (AccessKind × Loc)) : Json :=
  match entry with
  | none => Json.mkObj [("status", Json.str "no-entry")]
  | some snapshot =>
      let writes := writeLocs accesses
      let reads := readLocs accesses
      let writesOutsideTransfer := difference writes snapshot.transferRoots
      let writesIntoCaller := intersection writesOutsideTransfer snapshot.callerReachable
      let status := if !snapshot.overlap.isEmpty then "overlap"
        else if !writesIntoCaller.isEmpty then "caller-write"
        else "disjoint"
      Json.mkObj [
        ("status", Json.str status),
        ("callerRoots", locJson snapshot.callerRoots),
        ("cutRoots", locJson snapshot.cutRoots),
        ("transferRoots", locJson snapshot.transferRoots),
        ("callerReachable", locJson snapshot.callerReachable),
        ("cutReachable", locJson snapshot.cutReachable),
        ("overlap", locJson snapshot.overlap),
        ("reads", locJson reads),
        ("writes", locJson writes),
        ("writesOutsideTransfer", locJson writesOutsideTransfer),
        ("writesIntoCaller", locJson writesIntoCaller),
        ("accesses", accessJson accesses)
      ]

end Monolift.Footprint

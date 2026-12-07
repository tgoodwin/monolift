import GoLean

namespace Monolift.Footprint

open GoLean GoLean.GoCore GoLean.GoCore.Machine
open Lean

private def addUnique [BEq α] (x : α) (xs : List α) : List α :=
  if xs.contains x then xs else x :: xs

private def union [BEq α] (left right : List α) : List α :=
  right.foldl (fun acc x => addUnique x acc) left

/-- Extract the underlying base address of any location (field/index projections
live inside their enclosing base heap cell). -/
def locBaseAddr : Loc → Addr
  | .base a => a
  | .field b _ _ => locBaseAddr b
  | .index b _ => locBaseAddr b

/-- Normalize any location to its base heap cell location for `Heap.lookup` and
object-level reachability/attribution. -/
def locBaseLoc (loc : Loc) : Loc :=
  .base (locBaseAddr loc)

private def addBaseLoc (loc : Loc) (locs : List Loc) : List Loc :=
  addUnique (locBaseLoc loc) locs

private def unionBaseLocs (left right : List Loc) : List Loc :=
  right.foldl (fun acc loc => addBaseLoc loc acc) left

partial def valueRoots : GoValue → List Loc
  | .addr loc => [locBaseLoc loc]
  | .interface _ value => valueRoots value
  | .struct _ fields => fields.toList.foldl (fun acc (_, value) => union acc (valueRoots value)) []
  | .array values => values.toList.foldl (fun acc value => union acc (valueRoots value)) []
  | .slice value => value.base.toList.map locBaseLoc
  | .map value => value.base.toList.map locBaseLoc
  | .chan value => value.base.toList.map locBaseLoc
  | .funcVal _ captured => captured.foldl (fun acc value => union acc (valueRoots value)) []
  | _ => []

partial def valueFuncIds : GoValue → List FuncId
  | .interface _ value => valueFuncIds value
  | .struct _ fields => fields.toList.foldl (fun acc (_, value) => union acc (valueFuncIds value)) []
  | .array values => values.toList.foldl (fun acc value => union acc (valueFuncIds value)) []
  | .funcVal fid captured =>
      captured.foldl (fun acc value => union acc (valueFuncIds value)) [fid]
  | _ => []

def valuesRoots (vals : List GoValue) : List Loc :=
  vals.foldl (fun acc value => union acc (valueRoots value)) []

def envRoots (env : LocalEnv) : List Loc :=
  env.foldl (fun acc scope => scope.foldl (fun acc' (_, loc) => addBaseLoc loc acc') acc) []

def targetRefRoots : TargetRef → List Loc
  | .chain anchor idxs _ => union (valueRoots anchor) (valuesRoots idxs)
  | .mapElem base key _ _ => union (valueRoots base) (valueRoots key)

def evClauseRoots : EvClause → List Loc
  | .sendEv chv v _ _ => union (valueRoots chv) (valueRoots v)
  | .recvEv chv _ _ _ => valueRoots chv

def panicChainRoots (chain : List PanicEntry) : List Loc :=
  chain.foldl (fun acc entry => union acc (valueRoots entry.value)) []

def defersRoots (defers : List (GoValue × List GoValue)) : List Loc :=
  defers.foldl (fun acc (callee, args) =>
    union (union acc (valueRoots callee)) (valuesRoots args)) []

def frameRoots : Frame → List Loc
  | .seq _ env => envRoots env
  | .loop _ _ env => envRoots env
  | .frame _ env results defers _ =>
      union (union (envRoots env) (results.map locBaseLoc)) (defersRoots defers)
  | .deferCalleeK _ env => envRoots env
  | .deferArgsK callee vals _ env =>
      union (union (envRoots env) (valueRoots callee)) (valuesRoots vals)
  | .callValCalleeK _ _ env => envRoots env
  | .callValArgsK callee _ vals _ env =>
      union (union (envRoots env) (valueRoots callee)) (valuesRoots vals)
  | .strictK _ done _ env => union (envRoots env) (valuesRoots done)
  | .andK _ env => envRoots env
  | .orK _ env => envRoots env
  | .ifK _ _ env => envRoots env
  | .whileK _ _ env => envRoots env
  | .callArgsK _ _ vals _ env => union (envRoots env) (valuesRoots vals)
  | .stmtOpK _ _ done _ env => union (envRoots env) (valuesRoots done)
  | .mapRangeK _ _ _ _ _ env => envRoots env
  | .mapIterK _ _ _ _ _ base _ _ env =>
      union (envRoots env) (base.toList.map locBaseLoc)
  | .panicResumeK chain => panicChainRoots chain
  | .chanStK _ done _ env => union (envRoots env) (valuesRoots done)
  | .selectOpsK _ _ done _ env => union (envRoots env) (valuesRoots done)
  | .tgtOpK _ ops _ refs _ _ _ vals _ env =>
      let refLocs := refs.foldl (fun acc ref => union acc (targetRefRoots ref)) []
      union (union (union (envRoots env) (valuesRoots ops)) refLocs) (valuesRoots vals)
  | .rhsK _ refs done _ _ env =>
      let refLocs := refs.foldl (fun acc ref => union acc (targetRefRoots ref)) []
      union (union (envRoots env) refLocs) (valuesRoots done)
  | .storeK refs vals _ env =>
      let refLocs := refs.foldl (fun acc ref => union acc (targetRefRoots ref)) []
      union (union (envRoots env) refLocs) (valuesRoots vals)
  | .goCalleeK _ env => envRoots env
  | .goArgsK callee vals _ env =>
      union (union (envRoots env) (valueRoots callee)) (valuesRoots vals)
  | .syncStK _ done _ env => union (envRoots env) (valuesRoots done)
  | .atomicStK _ done _ env => union (envRoots env) (valuesRoots done)
  | .unseqK _ _ _ targets env _ =>
      let targetLocs := targets.foldl (fun acc (_, ref) => union acc (targetRefRoots ref)) []
      union (envRoots env) targetLocs
  | .preprintK older entry newer =>
      union (union (panicChainRoots older) (valueRoots entry.value)) (panicChainRoots newer)
  | .breakableK | .labelK _ | .boolK | .panicArgK | .probeK => []

def contRoots : Cont → List Loc
  | [] => []
  | frame :: rest => union (frameRoots frame) (contRoots rest)

def configRoots : Config → List Loc
  | .exec _ env k => union (envRoots env) (contRoots k)
  | .evalE _ env k => union (envRoots env) (contRoots k)
  | .retV v k => union (valueRoots v) (contRoots k)
  | .next k => contRoots k
  | .signal _ k => contRoots k
  | .panicking chain k => union (panicChainRoots chain) (contRoots k)
  | .blockedSend ch v k =>
      union (union (ch.toList.map locBaseLoc) (valueRoots v)) (contRoots k)
  | .blockedRecv ch _ _ env k =>
      union (union (ch.toList.map locBaseLoc) (envRoots env)) (contRoots k)
  | .blockedSelect clauses env k =>
      let clLocs := clauses.foldl (fun acc cl => union acc (evClauseRoots cl)) []
      union (union clLocs (envRoots env)) (contRoots k)
  | .blockedSync _ loc env k =>
      union (addBaseLoc loc (envRoots env)) (contRoots k)

def otherThreadRoots (threads : Array Thread) (cur : Nat) : List Loc :=
  let rec go (idx : Nat) (acc : List Loc) : List Loc :=
    if h : idx < threads.size then
      let acc' :=
        if idx == cur then acc
        else match threads[idx] with
          | .running c _ => union acc (configRoots c)
          | .aborted _ => acc
      go (idx + 1) acc'
    else
      acc
  go 0 []

partial def reachableFrom (heap : Heap) (pending seen : List Loc) : List Loc :=
  match pending with
  | [] => seen
  | loc :: rest =>
      let base := locBaseLoc loc
      if seen.contains base then
        reachableFrom heap rest seen
      else
        let next := match Heap.lookup heap base with
          | some (.value _ value) => valueRoots value
          | some (.mapPayload entries _) =>
              entries.toList.foldl (fun acc (_, key, value) =>
                union acc (union (valueRoots key) (valueRoots value))) []
          | some (.chanPayload values _ _) =>
              values.toList.foldl (fun acc value => union acc (valueRoots value)) []
          | some .dead | none => []
        reachableFrom heap (union rest next) (base :: seen)

def reachable (heap : Heap) (roots : List Loc) : List Loc :=
  reachableFrom heap (roots.map locBaseLoc) []

def reachableFuncIds (heap : Heap) (locs : List Loc) : List FuncId :=
  locs.foldl (fun acc loc =>
    match Heap.lookup heap (locBaseLoc loc) with
    | some (.value _ value) => union acc (valueFuncIds value)
    | some (.mapPayload entries _) =>
        entries.toList.foldl (fun acc' (_, key, value) =>
          union acc' (union (valueFuncIds key) (valueFuncIds value))) acc
    | some (.chanPayload values _ _) =>
        values.toList.foldl (fun acc' value => union acc' (valueFuncIds value)) acc
    | some .dead | none => acc) []

/-- Static references collected from GoCore AST nodes: referenced package
globals, direct function/closure callees, and whether any unresolved dynamic
call form was encountered. -/
structure StaticRefs where
  globals : List Nat := []
  directCallees : List FuncId := []
  hasDynamicCallee : Bool := false
  deriving Repr, BEq, Inhabited

namespace StaticRefs

def empty : StaticRefs := {}

def merge (a b : StaticRefs) : StaticRefs :=
  {
    globals := union a.globals b.globals
    directCallees := union a.directCallees b.directCallees
    hasDynamicCallee := a.hasDynamicCallee || b.hasDynamicCallee
  }

def ofGlobal (gid : Nat) : StaticRefs :=
  { globals := [gid] }

def ofCallee (fid : FuncId) : StaticRefs :=
  { directCallees := [fid] }

def dynamic : StaticRefs :=
  { hasDynamicCallee := true }

end StaticRefs

partial def exprRefs : GoCore.Expr → StaticRefs
  | .global gid => StaticRefs.ofGlobal gid
  | .funcVal fid captured =>
      captured.toList.foldl (fun acc e => acc.merge (exprRefs e)) (StaticRefs.ofCallee fid)
  | .convert _ e | .bytesFromString e | .stringFromByteSlice e | .stringFromRune e
  | .bitNeg e | .neg e | .not e | .deref e _ | .addrOfDeref e
  | .fieldGet e _ _ | .fieldAddr e _ _ | .toInterface _ _ e | .typeAssert e _ _
  | .length e _ | .capacity e _ | .runesFromString e | .stringFromRuneSlice e
  | .floatBits _ e => exprRefs e
  | .add l r | .sub l r | .mul l r | .div l r | .mod l r
  | .shiftLeft l r | .shiftRight l r | .bitAnd l r | .bitOr l r | .bitXor l r | .bitClear l r
  | .eqCmp _ l r | .neqCmp _ l r | .atMostCmp l r | .atLeastCmp l r | .lessCmp l r | .greaterCmp l r
  | .and l r | .or l r | .indexGet l r | .indexAddr l r | .mapGet l r _ _
  | .runeAt l r | .runeSizeAt l r => (exprRefs l).merge (exprRefs r)
  | .structLit _ args | .minOf args | .maxOf args =>
      args.toList.foldl (fun acc e => acc.merge (exprRefs e)) StaticRefs.empty
  | .arrayLit _ _ args =>
      args.toList.foldl (fun acc (_, e) => acc.merge (exprRefs e)) StaticRefs.empty
  | .slice base low high max? =>
      let baseRefs := ((exprRefs base).merge (exprRefs low)).merge (exprRefs high)
      match max? with
      | some m => baseRefs.merge (exprRefs m)
      | none => baseRefs
  | .var _ | .nil _ | .intLit _ _ | .floatLit _ _ _ | .stringLit _ | .boolLit _
  | .ref _ | .defaultValue _ | .recoverCall | .unsupported _ => StaticRefs.empty

def assigneeRefs : Assignee → StaticRefs
  | .var _ | .unsupported _ => StaticRefs.empty
  | .addr e => exprRefs e
  | .mapElem base idx _ _ => (exprRefs base).merge (exprRefs idx)

def assigneesRefs (xs : Array Assignee) : StaticRefs :=
  xs.toList.foldl (fun acc a => acc.merge (assigneeRefs a)) StaticRefs.empty

def exprsRefs (xs : Array GoCore.Expr) : StaticRefs :=
  xs.toList.foldl (fun acc e => acc.merge (exprRefs e)) StaticRefs.empty

def exprListRefs (xs : List GoCore.Expr) : StaticRefs :=
  xs.foldl (fun acc e => acc.merge (exprRefs e)) StaticRefs.empty

def optExprRefs : Option GoCore.Expr → StaticRefs
  | some e => exprRefs e
  | none => StaticRefs.empty

def calleeExprRefs (callee : GoCore.Expr) : StaticRefs :=
  let base := exprRefs callee
  match callee with
  | .funcVal _ _ => base
  | _ => base.merge StaticRefs.dynamic

def allocSpecRefs : AllocSpec → StaticRefs
  | .new v _ => exprRefs v
  | .makeSlice _ len cap? => (exprRefs len).merge (optExprRefs cap?)
  | .makeMap _ _ hint? => optExprRefs hint?
  | .makeChan _ cap? => optExprRefs cap?
  | .sliceLit _ _ elems =>
      elems.foldl (fun acc (_, e) => acc.merge (exprRefs e)) StaticRefs.empty
  | .mapLit _ _ entries =>
      entries.foldl (fun acc (k, v) => (acc.merge (exprRefs k)).merge (exprRefs v)) StaticRefs.empty

def wideSpecRefs : WideSpec → StaticRefs
  | .append _ s e | .copy s e | .mapLookup s e _ _ => (exprRefs s).merge (exprRefs e)
  | .typeAssert e _ => exprRefs e

def unseqBodyRefs : UnseqBody → StaticRefs
  | .eval _ head => exprRefs head
  | .load _ _ => StaticRefs.empty
  | .invoke _ callee args => (calleeExprRefs callee).merge (exprListRefs args)
  | .recv _ ch _ => exprRefs ch
  | .allocate _ spec => allocSpecRefs spec
  | .wide _ spec => wideSpecRefs spec
  | .target _ lhs => assigneeRefs lhs
  | .guard _ _ _ => StaticRefs.empty

def selectHeadRefs : SelectClauseHead → StaticRefs
  | .send ch v _ => (exprRefs ch).merge (exprRefs v)
  | .recv targets ch _ => (assigneesRefs targets).merge (exprRefs ch)

partial def stmtRefs : Stmt → StaticRefs
  | .seqn stmts | .block _ stmts =>
      stmts.toList.foldl (fun acc s => acc.merge (stmtRefs s)) StaticRefs.empty
  | .breakable body | .labeled _ body => stmtRefs body
  | .assign l r => (assigneeRefs l).merge (exprRefs r)
  | .assignMany ls rs => (assigneesRefs ls).merge (exprsRefs rs)
  | .allocNew t v _ => (assigneeRefs t).merge (exprRefs v)
  | .makeSlice t _ len cap? => ((assigneeRefs t).merge (exprRefs len)).merge (optExprRefs cap?)
  | .makeMap t _ _ init? => (assigneeRefs t).merge (optExprRefs init?)
  | .mapAssign b i v _ _ => ((exprRefs b).merge (exprRefs i)).merge (exprRefs v)
  | .mapDelete b i _ => (exprRefs b).merge (exprRefs i)
  | .clearMap b | .clearSlice b _ | .sortSlice b _ | .panicStmt b | .closeChan b | .unseqProbe b =>
      exprRefs b
  | .mapLookup t ok b i _ _ =>
      (((assigneeRefs t).merge (assigneeRefs ok)).merge (exprRefs b)).merge (exprRefs i)
  | .typeAssert t ok e _ =>
      ((assigneeRefs t).merge (assigneeRefs ok)).merge (exprRefs e)
  | .appendSlice t _ s e | .copySlice t s e =>
      ((assigneeRefs t).merge (exprRefs s)).merge (exprRefs e)
  | .randIntn t? n =>
      let tRefs := match t? with | some t => assigneeRefs t | none => StaticRefs.empty
      tRefs.merge (exprRefs n)
  | .call targets fid args =>
      ((assigneesRefs targets).merge (StaticRefs.ofCallee fid)).merge (exprsRefs args)
  | .callValue targets callee args =>
      ((assigneesRefs targets).merge (calleeExprRefs callee)).merge (exprsRefs args)
  | .deferCall callee args | .goStmt callee args =>
      (calleeExprRefs callee).merge (exprsRefs args)
  | .ifThenElse c t e => ((exprRefs c).merge (stmtRefs t)).merge (stmtRefs e)
  | .while c b => (exprRefs c).merge (stmtRefs b)
  | .mapRange _ _ m _ _ b => (exprRefs m).merge (stmtRefs b)
  | .makeChan t _ cap? => (assigneeRefs t).merge (optExprRefs cap?)
  | .chanSend ch v _ => (exprRefs ch).merge (exprRefs v)
  | .chanRecv targets ch _ => (assigneesRefs targets).merge (exprRefs ch)
  | .selectStmt clauses def? =>
      let clRefs := clauses.toList.foldl (fun acc (h, b) =>
        (acc.merge (selectHeadRefs h)).merge (stmtRefs b)) StaticRefs.empty
      match def? with
      | some d => clRefs.merge (stmtRefs d)
      | none => clRefs
  | .syncStmt _ args targets | .atomicStmt _ _ args targets =>
      (exprsRefs args).merge (assigneesRefs targets)
  | .print _ args => exprsRefs args
  | .unseq g thenB =>
      let occRefs := g.occs.foldl (fun acc occ => acc.merge (unseqBodyRefs occ.body)) StaticRefs.empty
      occRefs.merge (stmtRefs thenB)
  | .returnStmt | .breakStmt | .continueStmt | .breakTo _ | .continueTo _
  | .inertLabel _ | .unsupported _ => StaticRefs.empty

/-- Transitive interprocedural walk over `program.funcs` starting from `seeds`,
optionally stopping at `stopAt` (used to collect context globals without
descending into the cut function itself). -/
partial def reachableStaticRefs (program : Program) (seeds : List FuncId)
    (stopAt : Option FuncId := none) : StaticRefs :=
  let rec go (pending visited : List FuncId) (acc : StaticRefs) : StaticRefs :=
    match pending with
    | [] => acc
    | fid :: rest =>
        if visited.contains fid || stopAt == some fid then
          go rest visited acc
        else
          match findFunctionIn? program.funcs fid with
          | none =>
              go rest (fid :: visited) (acc.merge StaticRefs.dynamic)
          | some fn =>
              let refs := stmtRefs fn.body
              let acc' := acc.merge refs
              go (union rest refs.directCallees) (fid :: visited) acc'
  go seeds [] StaticRefs.empty

def globalLocs (gids : List Nat) : List Loc :=
  gids.map (fun gid => Loc.base ⟨gid⟩)

def globalNames (ctx : ProgramCtx) (gids : List Nat) : List String :=
  gids.map (fun gid =>
    match ctx.globals[gid]? with
    | some g => g.name
    | none => s!"global#{gid}")

def difference (left forbidden : List Loc) : List Loc :=
  let forb := forbidden.map locBaseLoc
  left.foldl (fun acc loc =>
    let base := locBaseLoc loc
    if forb.contains base then acc else addUnique base acc) []

def intersection (left right : List Loc) : List Loc :=
  let rhs := right.map locBaseLoc
  left.foldl (fun acc loc =>
    let base := locBaseLoc loc
    if rhs.contains base then addUnique base acc else acc) []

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
  accesses.foldl (fun acc (kind, loc) => if kind.isWrite then addBaseLoc loc acc else acc) []

def readLocs (accesses : List (AccessKind × Loc)) : List Loc :=
  accesses.foldl (fun acc (kind, loc) => if kind.isWrite then acc else addBaseLoc loc acc) []

def accessedLocs (accesses : List (AccessKind × Loc)) : List Loc :=
  accesses.foldl (fun acc (_, loc) => addBaseLoc loc acc) []

structure Entry where
  entryNextAddr : Nat
  cutLocalRoots : List Loc
  cutGlobalIds : List Nat
  cutGlobalNames : List String
  cutGlobalRoots : List Loc
  cutRoots : List Loc
  contextStackRoots : List Loc
  contextGlobalIds : List Nat
  contextGlobalNames : List String
  contextGlobalRoots : List Loc
  contextRoots : List Loc
  transferRoots : List Loc
  cutReachable : List Loc
  contextReachable : List Loc
  shared : List Loc
  cutHasDynamicCallee : Bool
  contextHasDynamicCallee : Bool
  deriving Repr

structure Exit where
  returnValueRoots : List Loc
  cutExitReachable : List Loc
  contextExitReachable : List Loc
  escapedToContext : List Loc
  deriving Repr

private def buildEntry (ctx : ProgramCtx) (entryFuncId cutFuncId : FuncId)
    (store : Store) (cutLocalRoots contextStackRoots transferRoots : List Loc)
    (args : List GoValue) : Entry :=
  let heap := store.heap
  let localReachable := reachable heap cutLocalRoots
  let argFuncIds := args.foldl (fun acc v => union acc (valueFuncIds v)) []
  let heapFuncIds := reachableFuncIds heap localReachable
  let cutSeeds := union [cutFuncId] (union argFuncIds heapFuncIds)
  let cutStatic := reachableStaticRefs ctx.program cutSeeds none
  let cutGlobalRoots := globalLocs cutStatic.globals
  let cutRoots := unionBaseLocs cutLocalRoots cutGlobalRoots
  let contextStatic := reachableStaticRefs ctx.program [entryFuncId] (some cutFuncId)
  let contextGlobalRoots := globalLocs contextStatic.globals
  let contextRoots := unionBaseLocs contextStackRoots contextGlobalRoots
  let cutReachable := reachable heap cutRoots
  let contextReachable := reachable heap contextRoots
  let shared := intersection (difference cutReachable transferRoots) (difference contextReachable transferRoots)
  {
    entryNextAddr := store.nextAddr
    cutLocalRoots
    cutGlobalIds := cutStatic.globals
    cutGlobalNames := globalNames ctx cutStatic.globals
    cutGlobalRoots
    cutRoots
    contextStackRoots
    contextGlobalIds := contextStatic.globals
    contextGlobalNames := globalNames ctx contextStatic.globals
    contextGlobalRoots
    contextRoots
    transferRoots := transferRoots.map locBaseLoc
    cutReachable
    contextReachable
    shared
    cutHasDynamicCallee := cutStatic.hasDynamicCallee
    contextHasDynamicCallee := contextStatic.hasDynamicCallee
  }

/-- Capture the heap graph immediately after entering the selected cut frame.
The cut side includes the callee frame's local cells, argument values, and
globals reachable from the cut and any passed closures. The context side
includes the caller continuation, all other live goroutines, and globals
reachable from the surrounding program outside the cut. -/
def atEntry (ctx : ProgramCtx) (entryFuncId cutFuncId : FuncId)
    (m : MultiConfig) (config : Config) (args : List GoValue) : Option Entry :=
  let capture := fun (env : LocalEnv) (results : List Loc) (k : Cont) =>
    let contextStackRoots := union (contRoots k) (otherThreadRoots m.threads m.cur)
    let cutLocalRoots := union (envRoots env) (valuesRoots args)
    some (buildEntry ctx entryFuncId cutFuncId m.shared cutLocalRoots contextStackRoots results args)
  match config with
  | .exec _ env (Frame.frame _ _ results _ _ :: k) => capture env results k
  | .next (Frame.frame _ env results _ _ :: k) => capture env results k
  | _ => none

/-- Capture a pre-entry snapshot when a boundary mode stops BEFORE pushing the
selected cut's frame (e.g., `fail-at-entry` or `--stop-on-entry`). -/
def atPreEntry (ctx : ProgramCtx) (entryFuncId cutFuncId : FuncId)
    (m : MultiConfig) (config : Config) (args : List GoValue) : Entry :=
  let contextStackRoots := union (configRoots config) (otherThreadRoots m.threads m.cur)
  let cutLocalRoots := valuesRoots args
  buildEntry ctx entryFuncId cutFuncId m.shared cutLocalRoots contextStackRoots [] args

/-- Capture the exit-time heap graph just before popping the selected cut
frame so newly exposed return references and post-call reachability are visible. -/
def atExit (entry : Entry) (m : MultiConfig) (returnValues : List GoValue) : Exit :=
  let heap := m.shared.heap
  let returnValueRoots := valuesRoots returnValues
  let cutExitReachable := reachable heap (union entry.cutRoots returnValueRoots)
  let contextExitReachable := reachable heap entry.contextRoots
  let returnReachable := reachable heap returnValueRoots
  let escapedToContext := difference returnReachable entry.contextReachable
  {
    returnValueRoots
    cutExitReachable
    contextExitReachable
    escapedToContext
  }

def unaccountedPreExistingAccesses (entry : Entry) (accesses : List (AccessKind × Loc)) : List Loc :=
  let known := union entry.cutReachable entry.transferRoots
  accesses.foldl (fun acc (_, loc) =>
    let base := locBaseLoc loc
    if (locBaseAddr loc).id < entry.entryNextAddr && !known.contains base then
      addUnique base acc
    else
      acc) []

def locJson (locs : List Loc) : Json :=
  Json.arr (locs.map (fun loc => Json.str s!"{repr loc}")).toArray

def strListJson (xs : List String) : Json :=
  Json.arr (xs.map Json.str).toArray

def accessJson (accesses : List (AccessKind × Loc)) : Json :=
  Json.arr (accesses.map (fun (kind, loc) => Json.mkObj [
    ("kind", Json.str s!"{repr kind}"),
    ("loc", Json.str s!"{repr loc}"),
    ("baseLoc", Json.str s!"{repr (locBaseLoc loc)}")])).toArray

def exitJson : Option Exit → Json
  | none => Json.null
  | some ex =>
      Json.mkObj [
        ("returnValueRoots", locJson ex.returnValueRoots),
        ("cutExitReachable", locJson ex.cutExitReachable),
        ("contextExitReachable", locJson ex.contextExitReachable),
        ("escapedToContext", locJson ex.escapedToContext)
      ]

def json (entry : Option Entry) (exit? : Option Exit) (accesses : List (AccessKind × Loc)) : Json :=
  match entry with
  | none => Json.mkObj [("status", Json.str "no-entry")]
  | some snapshot =>
      let writes := writeLocs accesses
      let reads := readLocs accesses
      let writesOutsideTransfer := difference writes snapshot.transferRoots
      let writesIntoContext := intersection writesOutsideTransfer snapshot.contextReachable
      let readsFromContext := intersection (difference reads snapshot.transferRoots) snapshot.contextReachable
      let unaccounted := unaccountedPreExistingAccesses snapshot accesses
      let status :=
        if !writesIntoContext.isEmpty then "context-write"
        else if !snapshot.shared.isEmpty then "overlap"
        else "disjoint"
      Json.mkObj [
        ("status", Json.str status),
        ("entryNextAddr", Lean.toJson snapshot.entryNextAddr),
        ("cutLocalRoots", locJson snapshot.cutLocalRoots),
        ("cutGlobalNames", strListJson snapshot.cutGlobalNames),
        ("cutGlobalRoots", locJson snapshot.cutGlobalRoots),
        ("cutRoots", locJson snapshot.cutRoots),
        ("contextStackRoots", locJson snapshot.contextStackRoots),
        ("contextGlobalNames", strListJson snapshot.contextGlobalNames),
        ("contextGlobalRoots", locJson snapshot.contextGlobalRoots),
        ("contextRoots", locJson snapshot.contextRoots),
        ("transferRoots", locJson snapshot.transferRoots),
        ("cutReachable", locJson snapshot.cutReachable),
        ("contextReachable", locJson snapshot.contextReachable),
        ("shared", locJson snapshot.shared),
        ("reads", locJson reads),
        ("writes", locJson writes),
        ("writesOutsideTransfer", locJson writesOutsideTransfer),
        ("readsFromContext", locJson readsFromContext),
        ("writesIntoContext", locJson writesIntoContext),
        ("unaccountedPreExistingAccesses", locJson unaccounted),
        ("cutHasDynamicCallee", Json.bool snapshot.cutHasDynamicCallee),
        ("contextHasDynamicCallee", Json.bool snapshot.contextHasDynamicCallee),
        ("exit", exitJson exit?),
        ("accesses", accessJson accesses)
      ]

end Monolift.Footprint

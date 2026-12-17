import Monolift.CutSimHelpers
import Monolift.CutFraming

namespace Monolift.CutPreservation

open GoLean GoLean.GoCore GoLean.GoCore.Machine
open Monolift.Boundary Monolift.BoundaryProofs Monolift.BoundaryIsoProofs Monolift.CutFragment
open Monolift.CutFraming Monolift.CutSimHelpers

/-!
Layer 3B (Stateless Cut Preservation), combining Layer 1 (`BoundaryProofs`,
`BoundaryIsoProofs`), Layer 2 (`CutFragment`, `CutFraming`) and Layer 3A
(`CutSimHelpers`), directly over GoCore's real executable `stepFn`
(zero `sorry`, zero custom axioms):

1. `stepFn_cut_sim`: single-step lockstep simulation. A local step from a
   configuration in the sequential cut fragment (`SeqCutConfig 0`) is matched
   by a boundary step from any isomorphic configuration (`CutConfigIso`) with
   the same choice stream, over an extended bijection (`SimMemo`, `HeapIso`).
   `stepFn_cut_sim_frame` adds `stepFn_cut_frame` on the boundary side.
   The outer barriers must agree on `contHeadLabel` (a `continue L` reaching a
   loop at the bottom of the cut inspects the frame below it); the real cut
   barrier `Frame.frame … :: kCaller` satisfies this trivially.
2. `cutExec_sim` / `cutExec_sim_boundary`: the `n`-step lift over `CutExec`
   (`stepFnIter`, and a framed boundary `CutExec`).
3. Entry bridge: `copyCellsInPlace_iso` lifts `copy_iso_all` to in-place
   parameter copies (one shared `CopyState`), and `onEntry_establishes_iso`
   builds the initial bijection `σ₀ = copyMemo ++ framePairs` after a clean
   frame entry (`CleanCutEntry`). Return bridge: `onReturn_preserves_results`.
4. `stateless_cut_preservation` / `stateless_cut_preservation_eq`: the Layer 3B
   landmark — for a stateless (caller-heap-preserving) local cut execution the
   copy-by-value boundary execution takes the same steps, agrees on the whole
   caller heap, returns isomorphic results at cut exit, and returns exactly the
   local results after `Boundary.onReturn` when they are pointer-free.

The isomorphism of results is stated at cut exit (before `onReturn`'s deep
copy): composing with the return copy would need heap-boundedness of the
boundary store and an in-place generalization of `copy_iso_all`. After
`onReturn` the results are characterized by Layer-1 isolation and, for
pointer-free results, by exact equality.
-/

/-! ## Injectivity of the location/environment isomorphism under a bijective map -/

theorem LocIso.eq_iff {σ : List (Addr × Addr)} {n m : Nat} (hm : SimMemo n m σ)
    {l₁ l₁' l₂ l₂' : Loc} (h₁ : LocIso σ l₁ l₁') (h₂ : LocIso σ l₂ l₂') :
    l₁ = l₂ ↔ l₁' = l₂' := by
  have h := hm.loc_eq_iff h₁ h₂
  constructor
  · intro he; apply beq_iff_eq.mp; rw [← h]; exact beq_iff_eq.mpr he
  · intro he; apply beq_iff_eq.mp; rw [h]; exact beq_iff_eq.mpr he

theorem ListRel.eq_iff {α β : Type} {R : α → β → Prop}
    (hR : ∀ {a b a' b'}, R a b → R a' b' → (a = a' ↔ b = b')) :
    ∀ {xs xs' : List α} {ys ys' : List β}, ListRel R xs ys → ListRel R xs' ys' →
      (xs = xs' ↔ ys = ys') := by
  intro xs
  induction xs with
  | nil =>
      intro xs' ys ys' h h'
      cases ys with
      | cons _ _ => exact absurd h ListRel.nil_cons
      | nil =>
          cases xs' with
          | nil =>
              cases ys' with
              | nil => simp
              | cons _ _ => exact absurd h' ListRel.nil_cons
          | cons _ _ =>
              cases ys' with
              | nil => exact absurd h' ListRel.cons_nil
              | cons _ _ => simp
  | cons x xs ih =>
      intro xs' ys ys' h h'
      cases ys with
      | nil => exact absurd h ListRel.cons_nil
      | cons y ys =>
          rcases ListRel.cons_iff.mp h with ⟨hxy, hr⟩
          cases xs' with
          | nil =>
              cases ys' with
              | nil => simp
              | cons _ _ => exact absurd h' ListRel.nil_cons
          | cons x' xs' =>
              cases ys' with
              | nil => exact absurd h' ListRel.cons_nil
              | cons y' ys' =>
                  rcases ListRel.cons_iff.mp h' with ⟨hxy', hr'⟩
                  simp only [List.cons.injEq]
                  rw [hR hxy hxy', ih hr hr']

theorem EnvIso.eq_iff {σ : List (Addr × Addr)} {n m : Nat} (hm : SimMemo n m σ)
    {e₁ e₁' e₂ e₂' : LocalEnv} (h₁ : EnvIso σ e₁ e₁') (h₂ : EnvIso σ e₂ e₂') :
    e₁ = e₂ ↔ e₁' = e₂' := by
  refine ListRel.eq_iff (fun hst hst' => ListRel.eq_iff (fun {p q p' q'} hpq hpq' => ?_) hst hst') h₁ h₂
  rcases p with ⟨pi, pl⟩
  rcases q with ⟨qi, ql⟩
  rcases p' with ⟨pi', pl'⟩
  rcases q' with ⟨qi', ql'⟩
  rcases hpq with ⟨hi, hl⟩
  rcases hpq' with ⟨hi', hl'⟩
  simp only at hi hi' hl hl'
  subst hi hi'
  simp only [Prod.mk.injEq]
  rw [LocIso.eq_iff hm hl hl']

/-! ## Continuation-shape lemmas -/

theorem seqCont_barrier (ss : List Stmt) (env : LocalEnv) {k : Cont} (hk : ValidCutBarrier k) :
    seqCont ss env k = Frame.seq ss env :: k := by
  cases k with
  | nil => rfl
  | cons hd tl =>
      cases hd with
      | seq _ _ => exact hk.elim
      | _ => rfl

theorem seqCont_iso {σ : List (Addr × Addr)} {n m : Nat} (hm : SimMemo n m σ)
    {kOuterL kOuterB : Cont} (hOL : ValidCutBarrier kOuterL) (hOB : ValidCutBarrier kOuterB)
    (ss : List Stmt) {envL envB : LocalEnv} {iL iB : List Frame}
    (he : EnvIso σ envL envB) (hi : InnerContIso σ iL iB) :
    ∃ jL jB, seqCont ss envL (iL ++ kOuterL) = jL ++ kOuterL ∧
      seqCont ss envB (iB ++ kOuterB) = jB ++ kOuterB ∧ InnerContIso σ jL jB := by
  cases iL with
  | nil =>
      cases iB with
      | cons _ _ => exact absurd hi ListRel.nil_cons
      | nil =>
          exact ⟨[.seq ss envL], [.seq ss envB], seqCont_barrier ss envL hOL,
            seqCont_barrier ss envB hOB, InnerContIso.cons ⟨rfl, he⟩ (InnerContIso.nil σ)⟩
  | cons fL rL =>
      cases iB with
      | nil => exact absurd hi ListRel.cons_nil
      | cons fB rB =>
          rcases ListRel.cons_iff.mp hi with ⟨hf, hr⟩
          by_cases hs : ∃ r e, fL = .seq r e
          · rcases hs with ⟨restL, envL', rfl⟩
            cases fB <;> simp only [FrameIso] at hf
            rename_i restB envB'
            rcases hf with ⟨rfl, he'⟩
            simp only [List.cons_append, seqCont]
            by_cases heq : envL' = envL
            · have heqB : envB' = envB := (EnvIso.eq_iff hm he' he).mp heq
              simp only [heq, heqB, ↓reduceIte]
              exact ⟨.seq (ss ++ restL) envL :: rL, .seq (ss ++ restL) envB :: rB, rfl, rfl,
                InnerContIso.cons ⟨rfl, he⟩ hr⟩
            · have heqB : ¬ envB' = envB := fun h => heq ((EnvIso.eq_iff hm he' he).mpr h)
              simp only [heq, heqB, ↓reduceIte]
              exact ⟨.seq ss envL :: .seq restL envL' :: rL, .seq ss envB :: .seq restL envB' :: rB,
                rfl, rfl, InnerContIso.cons ⟨rfl, he⟩ (InnerContIso.cons ⟨rfl, he'⟩ hr)⟩
          · have hL : seqCont ss envL (fL :: (rL ++ kOuterL)) = .seq ss envL :: fL :: (rL ++ kOuterL) := by
              cases fL <;> first | rfl | exact (hs ⟨_, _, rfl⟩).elim
            have hB : seqCont ss envB (fB :: (rB ++ kOuterB)) = .seq ss envB :: fB :: (rB ++ kOuterB) := by
              cases fB with
              | seq r e =>
                  cases fL <;> simp only [FrameIso] at hf
                  exact (hs ⟨_, _, rfl⟩).elim
              | _ => rfl
            refine ⟨.seq ss envL :: fL :: rL, .seq ss envB :: fB :: rB, ?_, ?_,
              InnerContIso.cons ⟨rfl, he⟩ (InnerContIso.cons hf hr)⟩
            · simpa only [List.cons_append] using hL
            · simpa only [List.cons_append] using hB

theorem contHeadLabel_iso {σ : List (Addr × Addr)} {kOuterL kOuterB : Cont}
    (hLbl : contHeadLabel kOuterL = contHeadLabel kOuterB)
    {rL rB : List Frame} (hr : InnerContIso σ rL rB) :
    contHeadLabel (rL ++ kOuterL) = contHeadLabel (rB ++ kOuterB) := by
  cases rL with
  | nil =>
      cases rB with
      | nil => exact hLbl
      | cons _ _ => exact absurd hr ListRel.nil_cons
  | cons f rL =>
      cases rB with
      | nil => exact absurd hr ListRel.cons_nil
      | cons g rB =>
          have hf := (ListRel.cons_iff.mp hr).1
          simp only [List.cons_append]
          cases f with
          | labelK nL =>
              cases g with
              | labelK nB => simp only [FrameIso] at hf; subst hf; rfl
              | _ => simp only [FrameIso] at hf
          | _ =>
              cases g with
              | labelK _ => simp only [FrameIso] at hf
              | _ => rfl

theorem signalStep_iso {σ : List (Addr × Addr)} {kOuterL kOuterB : Cont}
    (hLbl : contHeadLabel kOuterL = contHeadLabel kOuterB)
    (sg : Signal) {fL fB : Frame} {rL rB : List Frame}
    (hf : FrameIso σ fL fB) (hr : InnerContIso σ rL rB) :
    (signalStep sg (fL :: (rL ++ kOuterL)) = none ∧ signalStep sg (fB :: (rB ++ kOuterB)) = none) ∨
    (∃ c₁ c₂, signalStep sg (fL :: (rL ++ kOuterL)) = some c₁ ∧
      signalStep sg (fB :: (rB ++ kOuterB)) = some c₂ ∧ CutConfigIso σ kOuterL kOuterB c₁ c₂) := by
  have hlbl := contHeadLabel_iso hLbl hr
  have hsig : CutConfigIso σ kOuterL kOuterB (.signal sg (rL ++ kOuterL)) (.signal sg (rB ++ kOuterB)) :=
    ⟨rfl, rL, rB, rfl, rfl, hr⟩
  have hnext : CutConfigIso σ kOuterL kOuterB (.next (rL ++ kOuterL)) (.next (rB ++ kOuterB)) :=
    ⟨rL, rB, rfl, rfl, hr⟩
  cases fL with
  | seq restL eL =>
      cases fB <;> simp only [FrameIso] at hf
      exact Or.inr ⟨_, _, rfl, rfl, hsig⟩
  | breakableK =>
      cases fB <;> simp only [FrameIso] at hf
      cases sg with
      | brk => exact Or.inr ⟨_, _, rfl, rfl, hnext⟩
      | _ => exact Or.inr ⟨_, _, rfl, rfl, hsig⟩
  | labelK nL =>
      cases fB <;> simp only [FrameIso] at hf
      subst hf
      cases sg with
      | brkTo L =>
          by_cases hn : nL = L
          · refine Or.inr ⟨.next (rL ++ kOuterL), .next (rB ++ kOuterB), ?_, ?_, hnext⟩ <;>
              simp [signalStep, hn]
          · refine Or.inr ⟨.signal (.brkTo L) (rL ++ kOuterL), .signal (.brkTo L) (rB ++ kOuterB), ?_, ?_, hsig⟩ <;>
              simp [signalStep, hn]
      | contTo L =>
          by_cases hn : nL = L
          · refine Or.inl ⟨?_, ?_⟩ <;> simp [signalStep, hn]
          · refine Or.inr ⟨.signal (.contTo L) (rL ++ kOuterL), .signal (.contTo L) (rB ++ kOuterB), ?_, ?_, hsig⟩ <;>
              simp [signalStep, hn]
      | _ => exact Or.inr ⟨_, _, rfl, rfl, hsig⟩
  | loop c b eL =>
      cases fB <;> simp only [FrameIso] at hf
      rename_i cB bB eB
      rcases hf with ⟨rfl, rfl, he⟩
      have hexec : CutConfigIso σ kOuterL kOuterB (.exec (.while c b) eL (rL ++ kOuterL))
          (.exec (.while c b) eB (rB ++ kOuterB)) := ⟨rfl, he, rL, rB, rfl, rfl, hr⟩
      cases sg with
      | brk => exact Or.inr ⟨_, _, rfl, rfl, hnext⟩
      | cont => exact Or.inr ⟨_, _, rfl, rfl, hexec⟩
      | contTo L =>
          by_cases hn : contHeadLabel (rL ++ kOuterL) = some L
          · have hnB : contHeadLabel (rB ++ kOuterB) = some L := hlbl ▸ hn
            refine Or.inr ⟨.exec (.while c b) eL (rL ++ kOuterL), .exec (.while c b) eB (rB ++ kOuterB),
              ?_, ?_, hexec⟩ <;> simp [signalStep, hn, hnB]
          · have hnB : ¬ contHeadLabel (rB ++ kOuterB) = some L := hlbl ▸ hn
            refine Or.inr ⟨.signal (.contTo L) (rL ++ kOuterL), .signal (.contTo L) (rB ++ kOuterB),
              ?_, ?_, hsig⟩ <;> simp [signalStep, hn, hnB]
      | _ => exact Or.inr ⟨_, _, rfl, rfl, hsig⟩
  | mapIterK _ _ _ _ _ _ _ _ _ =>
      cases fB <;> simp only [FrameIso] at hf
  | _ =>
      refine Or.inl ⟨rfl, ?_⟩
      cases fB with
      | seq _ _ | breakableK | labelK _ | loop _ _ _ | mapIterK _ _ _ _ _ _ _ _ _ =>
          simp only [FrameIso] at hf
      | _ => rfl

/-! ## Step simulation result -/

/-- The boundary step matching a local step, with an extended bijection. -/
def StepSim (ctx : ProgramCtx) (kOuterL kOuterB : Cont) (σ : List (Addr × Addr))
    (sB : Store) (cB : Config) (ch : Choices) (sL' : Store) (cL' : Config) (ch' : Choices) : Prop :=
  ∃ cB' sB' lblB σ', stepFn ctx sB cB ch = .ok (cB', sB', ch', lblB) ∧
    MemoExtends σ σ' ∧
    SimMemo sL'.heap.size sB'.heap.size σ' ∧
    HeapIso σ' sL'.heap sB'.heap ∧
    CutConfigIso σ' kOuterL kOuterB cL' cB'

theorem StepSim.same {ctx : ProgramCtx} {kOuterL kOuterB : Cont} {σ : List (Addr × Addr)}
    {sL sB : Store} {cB cL' : Config} {ch ch' : Choices} {cB' : Config} {lblB : StepLabel}
    (hm : SimMemo sL.heap.size sB.heap.size σ) (hh : HeapIso σ sL.heap sB.heap)
    (hB : stepFn ctx sB cB ch = .ok (cB', sB, ch', lblB))
    (hiso : CutConfigIso σ kOuterL kOuterB cL' cB') :
    StepSim ctx kOuterL kOuterB σ sB cB ch sL cL' ch' :=
  ⟨cB', sB, lblB, σ, hB, MemoExtends.refl _, hm, hh, hiso⟩

theorem runCommit_of_ok {α : Type} {c : Commit α} {s : Store} {x : α} (h : c s = .ok x) :
    runCommit c s = .ok x := by
  unfold runCommit
  simp [h]

/-! ## Frame entry never panics in the sequential fragment -/

theorem enterFrame_plan_seq_noPanic (ctx : ProgramCtx) (hprog : SeqProgram ctx)
    (s : Store) (fid : FuncId) (args : List GoValue) (msg : String) :
    enterFrame.plan ctx s fid args ≠ .error (.panic msg) := by
  intro hplan
  unfold enterFrame.plan at hplan
  have hNoProm : ctx.promotions.find? (fun p => methodFuncId p.type.key p.member == fid) = none := by
    simp [hprog.noPromotions]
  unfold callee? at hplan
  cases hfind : findFunctionIn? ctx.functions fid with
  | none => simp [hfind, hNoProm, stuck, bind, Except.bind, throw, throwThe, MonadExceptOf.throw] at hplan
  | some fn =>
      simp only [hfind] at hplan
      by_cases hsz : (fn.args.size != args.length) = true
      · simp [hsz, stuck, bind, Except.bind, throw, throwThe, MonadExceptOf.throw] at hplan
      · simp only [hsz, Bool.false_eq_true, ↓reduceIte] at hplan
        have hNoMeth : methodInfoByFuncId? ctx fn.id = none := by
          unfold methodInfoByFuncId?
          simp [hprog.noMethods]
        have hDyn : ∀ (s : Store) (args : List GoValue),
            dynamicDispatch? ctx s fn args.toArray = .ok (none, []) := by
          intro s args
          unfold dynamicDispatch?
          simp [hNoMeth]
        simp only [hDyn, bind, Except.bind, pure, Except.pure] at hplan
        have hlen : fn.args.size = args.length := by simpa using hsz
        simp [hlen] at hplan

theorem enterFramePickV_seq_ok (ctx : ProgramCtx) (hprog : SeqProgram ctx)
    {s : Store} {fid : FuncId} {args : List GoValue} {ch : Choices}
    {r : Result (Commit (Entry × Store × AccessTrace))} {ch' : Choices} {ps : List PickRecord}
    (h : enterFramePickV ctx s fid args ch = .ok (r, ch', ps)) :
    ∃ c, r = .ok c := by
  unfold enterFramePickV at h
  cases hplan : enterFrame.plan ctx s fid args with
  | ok c =>
      simp only [hplan, toResult, Except.ok.injEq, Prod.mk.injEq] at h
      exact ⟨c, h.1.symm⟩
  | error err =>
      cases err with
      | terminal t =>
          cases t with
          | panic msg => exact absurd hplan (enterFrame_plan_seq_noPanic ctx hprog s fid args msg)
          | _ => simp [hplan, toResult] at h
      | _ => simp [hplan, toResult] at h

/-- A sequential call entry on the local side is matched on the boundary side. -/
theorem call_entry_sim (ctx : ProgramCtx) (hprog : SeqProgram ctx) {kOuterL kOuterB : Cont}
    {σ : List (Addr × Addr)} {sL sB : Store}
    (hm : SimMemo sL.heap.size sB.heap.size σ) (hh : HeapIso σ sL.heap sB.heap)
    {fid : FuncId} {argsL argsB : List GoValue} (hargs : ValueListIso σ argsL argsB)
    {ch ch1 : Choices} {ps1 : List PickRecord} {cL : Commit (Entry × Store × AccessTrace)}
    {eL : Entry} {sL1 : Store} {tr1 : AccessTrace}
    (hef : enterFramePickV ctx sL fid argsL ch = .ok (.ok cL, ch1, ps1))
    (hrc : runCommit cL sL = .ok (eL, sL1, tr1))
    (plans : List (TargetShape × List GoCore.Expr)) {envL envB : LocalEnv}
    (henv : EnvIso σ envL envB) {iL iB : List Frame} (hi : InnerContIso σ iL iB) :
    ∃ cB eB sB1 trB σ', enterFramePickV ctx sB fid argsB ch = .ok (.ok cB, ch1, ps1) ∧
      runCommit cB sB = .ok (eB, sB1, trB) ∧
      MemoExtends σ σ' ∧ SimMemo sL1.heap.size sB1.heap.size σ' ∧ HeapIso σ' sL1.heap sB1.heap ∧
      CutConfigIso σ' kOuterL kOuterB (eL.callConfig plans envL (iL ++ kOuterL))
        (eB.callConfig plans envB (iB ++ kOuterB)) := by
  obtain ⟨cB, hefB, hcomm⟩ := enterFrame_seq_iso ctx hprog sL sB fid argsL argsB ch hm hh hargs hef
  obtain ⟨σ', eB, sB1, trB, hcB, hext, hm', hh', fn, envL', envB', locsL, locsB, rfl, rfl, _, he', hl'⟩ :=
    hcomm eL sL1 tr1 (runCommit_ok_iff hrc)
  refine ⟨cB, _, sB1, trB, σ', hefB, runCommit_of_ok hcB, hext, hm', hh', ?_⟩
  exact ⟨rfl, he', _ :: iL, _ :: iB, rfl, rfl,
    InnerContIso.cons ⟨rfl, rfl, rfl, rfl, henv.mono hext, hl'⟩ (hi.mono hext)⟩

/-! ## Single-step simulation: statement positions -/

theorem stepFn_exec_sim (ctx : ProgramCtx) {kOuterL kOuterB : Cont} (hprog : SeqProgram ctx)
    (hOL : ValidCutBarrier kOuterL) (hOB : ValidCutBarrier kOuterB)
    {σ : List (Addr × Addr)} {sL sB sL' : Store} {cL' : Config} {ch ch' : Choices} {lbl : StepLabel}
    (hm : SimMemo sL.heap.size sB.heap.size σ) (hh : HeapIso σ sL.heap sB.heap)
    {stmt : Stmt} {envL envB : LocalEnv} {iL iB : List Frame}
    (hstmt : IsSeqStmt stmt) (he : EnvIso σ envL envB) (hi : InnerContIso σ iL iB)
    (hstep : stepFn ctx sL (.exec stmt envL (iL ++ kOuterL)) ch = .ok (cL', sL', ch', lbl)) :
    StepSim ctx kOuterL kOuterB σ sB (.exec stmt envB (iB ++ kOuterB)) ch sL' cL' ch' := by
  cases hstmt with
  | @seqn ss hss =>
      simp only [stepFn, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
      rcases hstep with ⟨rfl, rfl, rfl, _⟩
      obtain ⟨jL, jB, hjL, hjB, hj⟩ := seqCont_iso hm hOL hOB ss.toList he hi
      refine StepSim.same hm hh (cB' := .next (seqCont ss.toList envB (iB ++ kOuterB)))
        (lblB := ⟨[], [], []⟩) rfl ?_
      rw [hjL, hjB]
      exact ⟨jL, jB, rfl, rfl, hj⟩
  | @block decls ss hss =>
      dsimp only [stepFn] at hstep
      cases ha : allocDecls ctx envL.pushScope sL decls.toList with
      | error e => simp [ha, bind, Except.bind] at hstep
      | ok pair =>
          rcases pair with ⟨envL', s1⟩
          simp only [ha, bind, Except.bind, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
          rcases hstep with ⟨rfl, rfl, rfl, _⟩
          obtain ⟨envB', sB1, σ', haB, hext, hm', hh', he'⟩ :=
            allocDecls_iso ctx decls.toList hm hh he.pushScope ha
          refine ⟨.next (Frame.seq ss.toList envB' :: (iB ++ kOuterB)), sB1, ⟨[], [], []⟩, σ', ?_,
            hext, hm', hh', ?_⟩
          · simp only [stepFn, haB, bind, Except.bind, pure, Except.pure]
          · exact ⟨Frame.seq ss.toList envL' :: iL, Frame.seq ss.toList envB' :: iB, rfl, rfl,
              InnerContIso.cons ⟨rfl, he'⟩ (hi.mono hext)⟩
  | @breakable b hb =>
      simp only [stepFn, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
      rcases hstep with ⟨rfl, rfl, rfl, _⟩
      exact StepSim.same hm hh (cB' := .exec b envB (Frame.breakableK :: (iB ++ kOuterB)))
        (lblB := ⟨[], [], []⟩) rfl
        ⟨rfl, he, Frame.breakableK :: iL, Frame.breakableK :: iB, rfl, rfl, InnerContIso.cons trivial hi⟩
  | @labeled name b hb =>
      simp only [stepFn, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
      rcases hstep with ⟨rfl, rfl, rfl, _⟩
      exact StepSim.same hm hh (cB' := .exec b envB (Frame.labelK name :: (iB ++ kOuterB)))
        (lblB := ⟨[], [], []⟩) rfl
        ⟨rfl, he, Frame.labelK name :: iL, Frame.labelK name :: iB, rfl, rfl, InnerContIso.cons rfl hi⟩
  | @assign l r hl hr =>
      dsimp only [stepFn] at hstep
      cases htp : targetPlan l with
      | none =>
          simp only [htp] at hstep
          cases l <;> simp at hstep
      | some pair =>
          rcases pair with ⟨sh, ops⟩
          cases ops with
          | nil => simp [htp] at hstep
          | cons e erest =>
              simp only [htp, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
              rcases hstep with ⟨rfl, rfl, rfl, _⟩
              refine StepSim.same hm hh
                (cB' := .evalE e envB (Frame.tgtOpK sh [] erest [] [] .vals [r] [] (.seqn #[]) envB :: (iB ++ kOuterB)))
                (lblB := ⟨[], [], []⟩) ?_ ?_
              · simp only [stepFn, htp, pure, Except.pure]
              · exact ⟨rfl, he, _, iL, _, iB, rfl, rfl,
                  ⟨rfl, rfl, rfl, rfl, rfl, rfl, he, ListRel.nil _, ListRel.nil _, ListRel.nil _⟩, hi⟩
  | @assignMany ls rs hls hrs =>
      dsimp only [stepFn] at hstep
      by_cases hsz : ls.size = rs.size
      · simp only [hsz, ↓reduceIte] at hstep
        cases htp : targetsPlan ls.toList with
        | none => simp [htp] at hstep
        | some plans =>
            cases plans with
            | nil => simp [htp] at hstep
            | cons p prest =>
                rcases p with ⟨sh, ops⟩
                cases ops with
                | nil => simp [htp] at hstep
                | cons e erest =>
                    simp only [htp, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
                    rcases hstep with ⟨rfl, rfl, rfl, _⟩
                    refine StepSim.same hm hh
                      (cB' := .evalE e envB (Frame.tgtOpK sh [] erest [] prest .vals rs.toList [] (.seqn #[]) envB :: (iB ++ kOuterB)))
                      (lblB := ⟨[], [], []⟩) ?_ ?_
                    · simp [stepFn, hsz, htp, pure, Except.pure]
                    · exact ⟨rfl, he, _, iL, _, iB, rfl, rfl,
                        ⟨rfl, rfl, rfl, rfl, rfl, rfl, he, ListRel.nil _, ListRel.nil _, ListRel.nil _⟩, hi⟩
      · simp [hsz] at hstep
  | @allocNew t v ty ht hv =>
      dsimp only [stepFn] at hstep
      simp only [stmtPlan] at hstep
      cases hae : assigneeExpr t with
      | none => simp [hae] at hstep
      | some te =>
          simp only [hae, bind, Option.bind, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
          rcases hstep with ⟨rfl, rfl, rfl, _⟩
          refine StepSim.same hm hh
            (cB' := .evalE te envB (Frame.stmtOpK (.allocNew ty) 1 [] [v] envB :: (iB ++ kOuterB)))
            (lblB := ⟨[], [], []⟩) ?_ ?_
          · simp only [stepFn, stmtPlan, hae, bind, Option.bind, pure, Except.pure]
          · exact ⟨rfl, he, _, iL, _, iB, rfl, rfl, ⟨rfl, rfl, rfl, he, ListRel.nil _⟩, hi⟩
  | @call ts fid args hts hargs =>
      dsimp only [stepFn] at hstep
      cases htp : targetsPlan ts.toList with
      | none => simp [htp] at hstep
      | some plans =>
          simp only [htp] at hstep
          cases haList : args.toList with
          | cons a arest =>
              simp only [haList, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
              rcases hstep with ⟨rfl, rfl, rfl, _⟩
              refine StepSim.same hm hh
                (cB' := .evalE a envB (Frame.callArgsK fid plans [] arest envB :: (iB ++ kOuterB)))
                (lblB := ⟨[], [], []⟩) ?_ ?_
              · simp only [stepFn, htp, haList, pure, Except.pure]
              · exact ⟨rfl, he, _, iL, _, iB, rfl, rfl, ⟨rfl, rfl, rfl, he, ListRel.nil _⟩, hi⟩
          | nil =>
              simp only [haList] at hstep
              cases hef : enterFramePickV ctx sL fid [] ch with
              | error err => simp [hef, bind, Except.bind] at hstep
              | ok res =>
                  rcases res with ⟨r, ch1, ps1⟩
                  obtain ⟨commit, rfl⟩ := enterFramePickV_seq_ok ctx hprog hef
                  simp only [hef, bind, Except.bind, deliverV_ok] at hstep
                  cases hrc : runCommit commit sL with
                  | error err => simp [hrc, Functor.map, Except.map] at hstep
                  | ok triple =>
                      rcases triple with ⟨ent, s1, tr1⟩
                      simp only [hrc, Functor.map, Except.map, Except.ok.injEq, Prod.mk.injEq] at hstep
                      rcases hstep with ⟨rfl, rfl, rfl, _⟩
                      obtain ⟨cB, eB, sB1, trB, σ', hefB, hrcB, hext, hm', hh', hiso⟩ :=
                        call_entry_sim ctx hprog (kOuterL := kOuterL) (kOuterB := kOuterB) hm hh
                          (ListRel.nil _) hef hrc plans he hi
                      refine ⟨eB.callConfig plans envB (iB ++ kOuterB), sB1, ⟨trB, [], []⟩, σ', ?_,
                        hext, hm', hh', hiso⟩
                      simp only [stepFn, htp, haList, hefB, bind, Except.bind, deliverV_ok, hrcB,
                        Functor.map, Except.map]
  | @ifThenElse c t e hc ht he' =>
      simp only [stepFn, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
      rcases hstep with ⟨rfl, rfl, rfl, _⟩
      exact StepSim.same hm hh (cB' := .evalE c envB (Frame.ifK t e envB :: (iB ++ kOuterB)))
        (lblB := ⟨[], [], []⟩) rfl ⟨rfl, he, _, iL, _, iB, rfl, rfl, ⟨rfl, rfl, he⟩, hi⟩
  | @«while» c b hc hb =>
      simp only [stepFn, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
      rcases hstep with ⟨rfl, rfl, rfl, _⟩
      exact StepSim.same hm hh (cB' := .evalE c envB (Frame.whileK c b envB :: (iB ++ kOuterB)))
        (lblB := ⟨[], [], []⟩) rfl ⟨rfl, he, _, iL, _, iB, rfl, rfl, ⟨rfl, rfl, he⟩, hi⟩
  | returnStmt =>
      simp only [stepFn, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
      rcases hstep with ⟨rfl, rfl, rfl, _⟩
      exact StepSim.same hm hh (cB' := .signal .ret (iB ++ kOuterB)) (lblB := ⟨[], [], []⟩) rfl
        ⟨rfl, iL, iB, rfl, rfl, hi⟩
  | breakStmt =>
      simp only [stepFn, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
      rcases hstep with ⟨rfl, rfl, rfl, _⟩
      exact StepSim.same hm hh (cB' := .signal .brk (iB ++ kOuterB)) (lblB := ⟨[], [], []⟩) rfl
        ⟨rfl, iL, iB, rfl, rfl, hi⟩
  | continueStmt =>
      simp only [stepFn, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
      rcases hstep with ⟨rfl, rfl, rfl, _⟩
      exact StepSim.same hm hh (cB' := .signal .cont (iB ++ kOuterB)) (lblB := ⟨[], [], []⟩) rfl
        ⟨rfl, iL, iB, rfl, rfl, hi⟩
  | breakTo name =>
      simp only [stepFn, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
      rcases hstep with ⟨rfl, rfl, rfl, _⟩
      exact StepSim.same hm hh (cB' := .signal (.brkTo name) (iB ++ kOuterB)) (lblB := ⟨[], [], []⟩) rfl
        ⟨rfl, iL, iB, rfl, rfl, hi⟩
  | continueTo name =>
      simp only [stepFn, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
      rcases hstep with ⟨rfl, rfl, rfl, _⟩
      exact StepSim.same hm hh (cB' := .signal (.contTo name) (iB ++ kOuterB)) (lblB := ⟨[], [], []⟩) rfl
        ⟨rfl, iL, iB, rfl, rfl, hi⟩
  | inertLabel _ =>
      simp only [stepFn, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
      rcases hstep with ⟨rfl, rfl, rfl, _⟩
      exact StepSim.same hm hh (cB' := .next (iB ++ kOuterB)) (lblB := ⟨[], [], []⟩) rfl
        ⟨iL, iB, rfl, rfl, hi⟩

theorem StepSim.same' {ctx : ProgramCtx} {kOuterL kOuterB : Cont} {σ : List (Addr × Addr)}
    {sL sB : Store} {cB cL' : Config} {ch ch' : Choices} {cB' : Config}
    (hm : SimMemo sL.heap.size sB.heap.size σ) (hh : HeapIso σ sL.heap sB.heap)
    (hB : ∃ lblB, stepFn ctx sB cB ch = .ok (cB', sB, ch', lblB))
    (hiso : CutConfigIso σ kOuterL kOuterB cL' cB') :
    StepSim ctx kOuterL kOuterB σ sB cB ch sL cL' ch' :=
  let ⟨lblB, hB⟩ := hB
  ⟨cB', sB, lblB, σ, hB, MemoExtends.refl _, hm, hh, hiso⟩

theorem valueIso_bool_left {σ : List (Addr × Addr)} {b : Bool} {w : GoValue}
    (h : ValueIso σ (.bool b) w) : w = .bool b := by
  cases w <;> simp only [ValueIso] at h
  subst h
  rfl

theorem retV_rest_iso {σ : List (Addr × Addr)} {kOuterL kOuterB : Cont} {f : Frame}
    {rL rB : List Frame} (hBot : BottomNotExpr (f :: rL)) (hexpr : IsExprFrame f)
    (hr : InnerContIso σ rL rB) {vL vB : GoValue} (hv : ValueIso σ vL vB) :
    CutConfigIso σ kOuterL kOuterB (.retV vL (rL ++ kOuterL)) (.retV vB (rB ++ kOuterB)) := by
  cases rL with
  | nil => exact (hBot hexpr).elim
  | cons f2 rest2 =>
      cases rB with
      | nil => exact absurd hr ListRel.cons_nil
      | cons g2 restB2 =>
          rcases ListRel.cons_iff.mp hr with ⟨hf2, hr2⟩
          exact ⟨hv, f2, rest2, g2, restB2, rfl, rfl, hf2, hr2⟩

theorem completeTargetRef_iso {σ : List (Addr × Addr)} {steps : List TargetStep}
    {xs ys : List GoValue} (h : ValueListIso σ xs ys) {ref : TargetRef}
    (hc : completeTargetRef (.chain steps) xs = some ref) :
    ∃ refB, completeTargetRef (.chain steps) ys = some refB ∧ TargetRefIso σ ref refB := by
  cases xs with
  | nil => simp [completeTargetRef] at hc
  | cons a idxs =>
      cases ys with
      | nil => exact absurd h ListRel.cons_nil
      | cons b idxsB =>
          rcases ListRel.cons_iff.mp h with ⟨hab, hidx⟩
          have hlen : idxs.length = idxsB.length := hidx.1
          simp only [completeTargetRef] at hc ⊢
          by_cases hl : idxs.length = indexStepCount steps
          · simp only [hl, ↓reduceIte, Option.some.injEq] at hc
            subst hc
            refine ⟨.chain b idxsB steps, ?_, ?_⟩
            · simp [← hlen, hl]
            · simp only [TargetRefIso]
              exact ⟨by trivial, hab, hidx⟩
          · simp [hl] at hc

/-! ## Single-step simulation: expression positions -/

theorem stepFn_evalE_sim (ctx : ProgramCtx) {kOuterL kOuterB : Cont}
    {σ : List (Addr × Addr)} {sL sB sL' : Store} {cL' : Config} {ch ch' : Choices} {lbl : StepLabel}
    (hm : SimMemo sL.heap.size sB.heap.size σ) (hh : HeapIso σ sL.heap sB.heap)
    {e : GoCore.Expr} {envL envB : LocalEnv} {fL fB : Frame} {rL rB : List Frame}
    (hexpr : IsSeqExpr e) (he : EnvIso σ envL envB) (hf : FrameIso σ fL fB) (hr : InnerContIso σ rL rB)
    (hstep : stepFn ctx sL (.evalE e envL (fL :: (rL ++ kOuterL))) ch = .ok (cL', sL', ch', lbl)) :
    StepSim ctx kOuterL kOuterB σ sB (.evalE e envB (fB :: (rB ++ kOuterB))) ch sL' cL' ch' := by
  have hk : ∀ vL vB, ValueIso σ vL vB →
      CutConfigIso σ kOuterL kOuterB (.retV vL (fL :: (rL ++ kOuterL))) (.retV vB (fB :: (rB ++ kOuterB))) :=
    fun vL vB hv => ⟨hv, fL, rL, fB, rB, rfl, rfl, hf, hr⟩
  cases hexpr with
  | var id =>
      dsimp only [stepFn] at hstep
      cases hlu : LocalEnv.lookup envL id with
      | none => simp [hlu] at hstep
      | some loc =>
          obtain ⟨locB, hluB, hloc⟩ := EnvIso.lookup he hlu
          simp only [hlu] at hstep
          cases hmL : Mem.loadBindingFor ctx sL loc (projChainTarget ctx sL (fL :: (rL ++ kOuterL)) loc) with
          | error err => simp [hmL, bind, Except.bind] at hstep
          | ok pair =>
              rcases pair with ⟨v, tr⟩
              simp only [hmL, bind, Except.bind, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
              rcases hstep with ⟨rfl, rfl, rfl, _⟩
              have hr0 : loadRoot ctx sL loc = .ok v := by
                unfold Mem.loadBindingFor at hmL
                cases hr1 : loadRoot ctx sL loc with
                | error e => simp [hr1, bind, Except.bind] at hmL
                | ok v0 =>
                    simp only [hr1, bind, Except.bind, pure, Except.pure, Except.ok.injEq,
                      Prod.mk.injEq] at hmL
                    rw [hmL.1]
              obtain ⟨vB, hrB, hv⟩ := loadRoot_iso ctx sL sB hh hloc hr0
              refine StepSim.same' hm hh (cB' := .retV vB (fB :: (rB ++ kOuterB))) ?_ (hk _ _ hv)
              simp [stepFn, hluB, Mem.loadBindingFor, hrB, bind, Except.bind, pure, Except.pure]
  | ref id =>
      dsimp only [stepFn] at hstep
      cases hlu : LocalEnv.lookup envL id with
      | none => simp [hlu] at hstep
      | some loc =>
          obtain ⟨locB, hluB, hloc⟩ := EnvIso.lookup he hlu
          simp only [hlu, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
          rcases hstep with ⟨rfl, rfl, rfl, _⟩
          refine StepSim.same' hm hh (cB' := .retV (.addr locB) (fB :: (rB ++ kOuterB))) ?_
            (hk _ _ (by simp only [ValueIso]; exact hloc))
          simp [stepFn, hluB]
  | intLit v k =>
      simp only [stepFn, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
      rcases hstep with ⟨rfl, rfl, rfl, _⟩
      exact StepSim.same' hm hh (cB' := .retV (.int (k.normalize v) k) (fB :: (rB ++ kOuterB)))
        ⟨_, rfl⟩ (hk _ _ (by simp [ValueIso]))
  | boolLit b =>
      simp only [stepFn, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
      rcases hstep with ⟨rfl, rfl, rfl, _⟩
      exact StepSim.same' hm hh (cB' := .retV (.bool b) (fB :: (rB ++ kOuterB)))
        ⟨_, rfl⟩ (hk _ _ (by simp [ValueIso]))
  | stringLit str =>
      simp only [stepFn, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
      rcases hstep with ⟨rfl, rfl, rfl, _⟩
      exact StepSim.same' hm hh (cB' := .retV (.string str) (fB :: (rB ++ kOuterB)))
        ⟨_, rfl⟩ (hk _ _ (by simp [ValueIso]))
  | @and l r hl hr' =>
      simp only [stepFn, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
      rcases hstep with ⟨rfl, rfl, rfl, _⟩
      exact StepSim.same' hm hh (cB' := .evalE l envB (Frame.andK r envB :: fB :: (rB ++ kOuterB)))
        ⟨_, rfl⟩ ⟨rfl, he, _, fL :: rL, _, fB :: rB, rfl, rfl, ⟨rfl, he⟩, InnerContIso.cons hf hr⟩
  | @or l r hl hr' =>
      simp only [stepFn, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
      rcases hstep with ⟨rfl, rfl, rfl, _⟩
      exact StepSim.same' hm hh (cB' := .evalE l envB (Frame.orK r envB :: fB :: (rB ++ kOuterB)))
        ⟨_, rfl⟩ ⟨rfl, he, _, fL :: rL, _, fB :: rB, rfl, rfl, ⟨rfl, he⟩, InnerContIso.cons hf hr⟩
  | nil ty =>
      dsimp only [stepFn, strictPlan] at hstep
      have hfwd := applyStrictOp_seq_iso ctx sL sB (projChainTarget ctx sL (fL :: (rL ++ kOuterL)))
        (projChainTarget ctx sB (fB :: (rB ++ kOuterB))) (.nilLit ty) [] [] trivial hm hh (ListRel.nil _)
      cases ha : applyStrictOp ctx sL (projChainTarget ctx sL (fL :: (rL ++ kOuterL))) (.nilLit ty) [] with
      | error err =>
          simp only [ha, toResult, bind, Except.bind] at hstep
          cases err with
          | terminal t =>
              cases t with
              | panic msg =>
                  simp only [deliverS_panic, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
                  rcases hstep with ⟨rfl, rfl, rfl, _⟩
                  have haB := hfwd.2 msg ha
                  refine StepSim.same' hm hh (cB' := .panicking [panicEntry msg] (fB :: (rB ++ kOuterB))) ?_ trivial
                  simp [stepFn, strictPlan, haB, toResult, bind, Except.bind, pure, Except.pure]
              | _ => simp at hstep
          | _ => simp at hstep
      | ok res =>
          rcases res with ⟨v, s1, tr⟩
          simp only [ha, toResult, bind, Except.bind, deliverS_ok, pure, Except.pure, Except.ok.injEq,
            Prod.mk.injEq] at hstep
          rcases hstep with ⟨rfl, rfl, rfl, _⟩
          obtain ⟨⟨vB, sB1, trB⟩, haB, hs1, hsB1, hv⟩ := hfwd.1 _ ha
          simp only at hs1 hsB1 hv
          subst hs1 hsB1
          refine StepSim.same' hm hh (cB' := .retV vB (fB :: (rB ++ kOuterB))) ?_ (hk _ _ hv)
          simp [stepFn, strictPlan, haB, toResult, bind, Except.bind, pure, Except.pure]
  | defaultValue ty =>
      dsimp only [stepFn, strictPlan] at hstep
      have hfwd := applyStrictOp_seq_iso ctx sL sB (projChainTarget ctx sL (fL :: (rL ++ kOuterL)))
        (projChainTarget ctx sB (fB :: (rB ++ kOuterB))) (.defaultValueOf ty) [] [] trivial hm hh (ListRel.nil _)
      cases ha : applyStrictOp ctx sL (projChainTarget ctx sL (fL :: (rL ++ kOuterL))) (.defaultValueOf ty) [] with
      | error err =>
          simp only [ha, toResult, bind, Except.bind] at hstep
          cases err with
          | terminal t =>
              cases t with
              | panic msg =>
                  simp only [deliverS_panic, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
                  rcases hstep with ⟨rfl, rfl, rfl, _⟩
                  have haB := hfwd.2 msg ha
                  refine StepSim.same' hm hh (cB' := .panicking [panicEntry msg] (fB :: (rB ++ kOuterB))) ?_ trivial
                  simp [stepFn, strictPlan, haB, toResult, bind, Except.bind, pure, Except.pure]
              | _ => simp at hstep
          | _ => simp at hstep
      | ok res =>
          rcases res with ⟨v, s1, tr⟩
          simp only [ha, toResult, bind, Except.bind, deliverS_ok, pure, Except.pure, Except.ok.injEq,
            Prod.mk.injEq] at hstep
          rcases hstep with ⟨rfl, rfl, rfl, _⟩
          obtain ⟨⟨vB, sB1, trB⟩, haB, hs1, hsB1, hv⟩ := hfwd.1 _ ha
          simp only at hs1 hsB1 hv
          subst hs1 hsB1
          refine StepSim.same' hm hh (cB' := .retV vB (fB :: (rB ++ kOuterB))) ?_ (hk _ _ hv)
          simp [stepFn, strictPlan, haB, toResult, bind, Except.bind, pure, Except.pure]
  | @add l r hl hr' | @sub l r hl hr' | @mul l r hl hr' | @div l r hl hr' | @mod l r hl hr'
  | @eqCmp _ l r hl hr' | @neqCmp _ l r hl hr' | @atMostCmp l r hl hr' | @atLeastCmp l r hl hr'
  | @lessCmp l r hl hr' | @greaterCmp l r hl hr' =>
      simp only [stepFn, strictPlan, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
      rcases hstep with ⟨rfl, rfl, rfl, _⟩
      exact ⟨_, sB, _, σ, rfl, MemoExtends.refl _, hm, hh,
        ⟨rfl, he, _, fL :: rL, _, fB :: rB, rfl, rfl, ⟨rfl, rfl, he, ListRel.nil _⟩, InnerContIso.cons hf hr⟩⟩
  | neg he' | not he' | deref he' | addrOfDeref he' | fieldGet he' | fieldAddr he' | toInterface he' =>
      simp only [stepFn, strictPlan, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
      rcases hstep with ⟨rfl, rfl, rfl, _⟩
      exact ⟨_, sB, _, σ, rfl, MemoExtends.refl _, hm, hh,
        ⟨rfl, he, _, fL :: rL, _, fB :: rB, rfl, rfl, ⟨rfl, rfl, he, ListRel.nil _⟩, InnerContIso.cons hf hr⟩⟩
  | @structLit ty args hargs =>
      dsimp only [stepFn, strictPlan] at hstep
      cases haList : args.toList with
      | cons a arest =>
          simp only [haList, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
          rcases hstep with ⟨rfl, rfl, rfl, _⟩
          refine StepSim.same' hm hh
            (cB' := .evalE a envB (Frame.strictK (.structLit ty) [] arest envB :: fB :: (rB ++ kOuterB))) ?_
            ⟨rfl, he, _, fL :: rL, _, fB :: rB, rfl, rfl, ⟨rfl, rfl, he, ListRel.nil _⟩, InnerContIso.cons hf hr⟩
          simp [stepFn, strictPlan, haList]
      | nil =>
          simp only [haList] at hstep
          have hfwd := applyStrictOp_seq_iso ctx sL sB (projChainTarget ctx sL (fL :: (rL ++ kOuterL)))
            (projChainTarget ctx sB (fB :: (rB ++ kOuterB))) (.structLit ty) [] [] trivial hm hh (ListRel.nil _)
          cases ha : applyStrictOp ctx sL (projChainTarget ctx sL (fL :: (rL ++ kOuterL))) (.structLit ty) [] with
          | error err =>
              simp only [ha, toResult, bind, Except.bind] at hstep
              cases err with
              | terminal t =>
                  cases t with
                  | panic msg =>
                      simp only [deliverS_panic, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
                      rcases hstep with ⟨rfl, rfl, rfl, _⟩
                      have haB := hfwd.2 msg ha
                      refine StepSim.same' hm hh (cB' := .panicking [panicEntry msg] (fB :: (rB ++ kOuterB))) ?_ trivial
                      simp [stepFn, strictPlan, haList, haB, toResult, bind, Except.bind, pure, Except.pure]
                  | _ => simp at hstep
              | _ => simp at hstep
          | ok res =>
              rcases res with ⟨v, s1, tr⟩
              simp only [ha, toResult, bind, Except.bind, deliverS_ok, pure, Except.pure, Except.ok.injEq,
                Prod.mk.injEq] at hstep
              rcases hstep with ⟨rfl, rfl, rfl, _⟩
              obtain ⟨⟨vB, sB1, trB⟩, haB, hs1, hsB1, hv⟩ := hfwd.1 _ ha
              simp only at hs1 hsB1 hv
              subst hs1 hsB1
              refine StepSim.same' hm hh (cB' := .retV vB (fB :: (rB ++ kOuterB))) ?_ (hk _ _ hv)
              simp [stepFn, strictPlan, haList, haB, toResult, bind, Except.bind, pure, Except.pure]

theorem StepSim.of {ctx : ProgramCtx} {kOuterL kOuterB : Cont} {σ σ' : List (Addr × Addr)}
    {sL' sB sB' : Store} {cB cL' : Config} {ch ch' : Choices} {cB' : Config}
    (hB : ∃ lblB, stepFn ctx sB cB ch = .ok (cB', sB', ch', lblB))
    (hext : MemoExtends σ σ')
    (hm : SimMemo sL'.heap.size sB'.heap.size σ') (hh : HeapIso σ' sL'.heap sB'.heap)
    (hiso : CutConfigIso σ' kOuterL kOuterB cL' cB') :
    StepSim ctx kOuterL kOuterB σ sB cB ch sL' cL' ch' :=
  let ⟨lblB, hB⟩ := hB
  ⟨cB', sB', lblB, σ', hB, hext, hm, hh, hiso⟩

theorem ValueListIso.snoc {σ : List (Addr × Addr)} {xs ys : List GoValue} {x y : GoValue}
    (h : ValueListIso σ xs ys) (hxy : ValueIso σ x y) : ValueListIso σ (xs ++ [x]) (ys ++ [y]) :=
  ValueListIso.append h (ValueListIso.cons hxy ⟨rfl, fun _ h => absurd h (Nat.not_lt_zero _)⟩)

theorem ValueListIso.nil' (σ : List (Addr × Addr)) : ValueListIso σ [] [] :=
  ⟨rfl, fun _ h => absurd h (Nat.not_lt_zero _)⟩

/-! ## Single-step simulation: value delivery positions -/

theorem stepFn_retV_sim (ctx : ProgramCtx) {kOuterL kOuterB : Cont} (hprog : SeqProgram ctx)
    {σ : List (Addr × Addr)} {sL sB sL' : Store} {cL' : Config} {ch ch' : Choices} {lbl : StepLabel}
    (hm : SimMemo sL.heap.size sB.heap.size σ) (hh : HeapIso σ sL.heap sB.heap)
    {vL vB : GoValue} {fL fB : Frame} {rL rB : List Frame}
    (hv : ValueIso σ vL vB) (hfSeq : IsSeqFrame 0 fL) (hBot : BottomNotExpr (fL :: rL))
    (hf : FrameIso σ fL fB) (hr : InnerContIso σ rL rB)
    (hstep : stepFn ctx sL (.retV vL (fL :: (rL ++ kOuterL))) ch = .ok (cL', sL', ch', lbl)) :
    StepSim ctx kOuterL kOuterB σ sB (.retV vB (fB :: (rB ++ kOuterB))) ch sL' cL' ch' := by
  cases fL with
  | strictK op done pending envL =>
      rcases hfSeq with ⟨hop, _, _, _⟩
      cases fB <;> simp only [FrameIso] at hf
      rename_i opB doneB pendingB envB
      rcases hf with ⟨rfl, rfl, he, hdone⟩
      cases pending with
      | cons e erest =>
          simp only [stepFn, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
          rcases hstep with ⟨rfl, rfl, rfl, _⟩
          exact ⟨_, sB, _, σ, rfl, MemoExtends.refl _, hm, hh,
            ⟨rfl, he, _, rL, _, rB, rfl, rfl, ⟨rfl, rfl, he, ValueListIso.cons hv hdone⟩, hr⟩⟩
      | nil =>
          dsimp only [stepFn] at hstep
          have hfwd := applyStrictOpPick_seq_iso ctx sL sB (projChainTarget ctx sL (rL ++ kOuterL))
            (projChainTarget ctx sB (rB ++ kOuterB)) op (vL :: done).reverse (vB :: doneB).reverse ch hop hm hh
            (ValueListIso.reverse (ValueListIso.cons hv hdone))
          cases ha : applyStrictOpPick ctx sL (projChainTarget ctx sL (rL ++ kOuterL)) op (vL :: done).reverse ch with
          | error err =>
              simp only [ha, toResult, bind, Except.bind] at hstep
              cases err with
              | terminal t =>
                  cases t with
                  | panic msg =>
                      simp only [deliverS_panic, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
                      rcases hstep with ⟨rfl, rfl, rfl, _⟩
                      have haB := hfwd.2 msg ha
                      simp only [List.reverse_cons] at haB
                      refine StepSim.same' hm hh (cB' := .panicking [panicEntry msg] (rB ++ kOuterB)) ?_ trivial
                      simp [stepFn, haB, toResult, bind, Except.bind, pure, Except.pure]
                  | _ => simp at hstep
              | _ => simp at hstep
          | ok res =>
              rcases res with ⟨⟨out, s1, tr⟩, ch1, ps1⟩
              simp only [ha, toResult, bind, Except.bind, deliverS_ok, pure, Except.pure, Except.ok.injEq,
                Prod.mk.injEq] at hstep
              rcases hstep with ⟨rfl, rfl, rfl, _⟩
              obtain ⟨⟨⟨outB, sB1, trB⟩, chB, psB⟩, haB, ⟨hs1, hsB1, hout⟩, hch⟩ := hfwd.1 _ ha
              simp only [Prod.mk.injEq] at hs1 hsB1 hout hch
              rcases hch with ⟨rfl, rfl⟩
              subst hs1 hsB1
              simp only [List.reverse_cons] at haB
              refine StepSim.same' hm hh (cB' := .retV outB (rB ++ kOuterB)) ?_
                (retV_rest_iso hBot trivial hr hout)
              simp [stepFn, haB, toResult, bind, Except.bind, pure, Except.pure]
  | andK r envL =>
      cases fB <;> simp only [FrameIso] at hf
      rename_i rB' envB
      rcases hf with ⟨rfl, he⟩
      dsimp only [stepFn] at hstep
      cases hb : valueAsBool vL with
      | error e => simp [hb, bind, Except.bind] at hstep
      | ok b =>
          have hvL := CutSimHelpers.valueAsBool_ok hb
          subst hvL
          have hvB := valueIso_bool_left hv
          subst hvB
          simp only [hb, bind, Except.bind] at hstep
          cases b with
          | true =>
              simp only [↓reduceIte, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
              rcases hstep with ⟨rfl, rfl, rfl, _⟩
              refine StepSim.same' hm hh (cB' := .evalE r envB (Frame.boolK :: (rB ++ kOuterB))) ?_
                ⟨rfl, he, _, rL, _, rB, rfl, rfl, trivial, hr⟩
              simp [stepFn, valueAsBool, bind, Except.bind, pure, Except.pure]
          | false =>
              simp only [Bool.false_eq_true, ↓reduceIte, pure, Except.pure, Except.ok.injEq,
                Prod.mk.injEq] at hstep
              rcases hstep with ⟨rfl, rfl, rfl, _⟩
              refine StepSim.same' hm hh (cB' := .retV (.bool false) (rB ++ kOuterB)) ?_
                (retV_rest_iso hBot trivial hr (by simp [ValueIso]))
              simp [stepFn, valueAsBool, bind, Except.bind, pure, Except.pure]
  | orK r envL =>
      cases fB <;> simp only [FrameIso] at hf
      rename_i rB' envB
      rcases hf with ⟨rfl, he⟩
      dsimp only [stepFn] at hstep
      cases hb : valueAsBool vL with
      | error e => simp [hb, bind, Except.bind] at hstep
      | ok b =>
          have hvL := CutSimHelpers.valueAsBool_ok hb
          subst hvL
          have hvB := valueIso_bool_left hv
          subst hvB
          simp only [hb, bind, Except.bind] at hstep
          cases b with
          | true =>
              simp only [↓reduceIte, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
              rcases hstep with ⟨rfl, rfl, rfl, _⟩
              refine StepSim.same' hm hh (cB' := .retV (.bool true) (rB ++ kOuterB)) ?_
                (retV_rest_iso hBot trivial hr (by simp [ValueIso]))
              simp [stepFn, valueAsBool, bind, Except.bind, pure, Except.pure]
          | false =>
              simp only [Bool.false_eq_true, ↓reduceIte, pure, Except.pure, Except.ok.injEq,
                Prod.mk.injEq] at hstep
              rcases hstep with ⟨rfl, rfl, rfl, _⟩
              refine StepSim.same' hm hh (cB' := .evalE r envB (Frame.boolK :: (rB ++ kOuterB))) ?_
                ⟨rfl, he, _, rL, _, rB, rfl, rfl, trivial, hr⟩
              simp [stepFn, valueAsBool, bind, Except.bind, pure, Except.pure]
  | boolK =>
      cases fB <;> simp only [FrameIso] at hf
      dsimp only [stepFn] at hstep
      cases hb : valueAsBool vL with
      | error e => simp [hb, bind, Except.bind] at hstep
      | ok b =>
          have hvL := CutSimHelpers.valueAsBool_ok hb
          subst hvL
          have hvB := valueIso_bool_left hv
          subst hvB
          simp only [hb, bind, Except.bind, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
          rcases hstep with ⟨rfl, rfl, rfl, _⟩
          refine StepSim.same' hm hh (cB' := .retV (.bool b) (rB ++ kOuterB)) ?_
            (retV_rest_iso hBot trivial hr (by simp [ValueIso]))
          simp [stepFn, valueAsBool, bind, Except.bind, pure, Except.pure]
  | ifK t e envL =>
      cases fB <;> simp only [FrameIso] at hf
      rename_i tB eB envB
      rcases hf with ⟨rfl, rfl, he⟩
      dsimp only [stepFn] at hstep
      cases hb : valueAsBool vL with
      | error err => simp [hb, bind, Except.bind] at hstep
      | ok b =>
          have hvL := CutSimHelpers.valueAsBool_ok hb
          subst hvL
          have hvB := valueIso_bool_left hv
          subst hvB
          simp only [hb, bind, Except.bind] at hstep
          cases b with
          | true =>
              simp only [↓reduceIte, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
              rcases hstep with ⟨rfl, rfl, rfl, _⟩
              refine StepSim.same' hm hh (cB' := .exec t envB (rB ++ kOuterB)) ?_
                ⟨rfl, he, rL, rB, rfl, rfl, hr⟩
              simp [stepFn, valueAsBool, bind, Except.bind, pure, Except.pure]
          | false =>
              simp only [Bool.false_eq_true, ↓reduceIte, pure, Except.pure, Except.ok.injEq,
                Prod.mk.injEq] at hstep
              rcases hstep with ⟨rfl, rfl, rfl, _⟩
              refine StepSim.same' hm hh (cB' := .exec e envB (rB ++ kOuterB)) ?_
                ⟨rfl, he, rL, rB, rfl, rfl, hr⟩
              simp [stepFn, valueAsBool, bind, Except.bind, pure, Except.pure]
  | whileK c b envL =>
      cases fB <;> simp only [FrameIso] at hf
      rename_i cB bB envB
      rcases hf with ⟨rfl, rfl, he⟩
      dsimp only [stepFn] at hstep
      cases hb : valueAsBool vL with
      | error err => simp [hb, bind, Except.bind] at hstep
      | ok cond =>
          have hvL := CutSimHelpers.valueAsBool_ok hb
          subst hvL
          have hvB := valueIso_bool_left hv
          subst hvB
          simp only [hb, bind, Except.bind] at hstep
          cases cond with
          | true =>
              simp only [↓reduceIte, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
              rcases hstep with ⟨rfl, rfl, rfl, _⟩
              refine StepSim.same' hm hh (cB' := .exec b envB (Frame.loop c b envB :: (rB ++ kOuterB))) ?_
                ⟨rfl, he, Frame.loop c b envL :: rL, Frame.loop c b envB :: rB, rfl, rfl,
                  InnerContIso.cons ⟨rfl, rfl, he⟩ hr⟩
              simp [stepFn, valueAsBool, bind, Except.bind, pure, Except.pure]
          | false =>
              simp only [Bool.false_eq_true, ↓reduceIte, pure, Except.pure, Except.ok.injEq,
                Prod.mk.injEq] at hstep
              rcases hstep with ⟨rfl, rfl, rfl, _⟩
              refine StepSim.same' hm hh (cB' := .next (rB ++ kOuterB)) ?_ ⟨rL, rB, rfl, rfl, hr⟩
              simp [stepFn, valueAsBool, bind, Except.bind, pure, Except.pure]
  | callArgsK fid plans vals pending envL =>
      cases fB <;> simp only [FrameIso] at hf
      rename_i fidB plansB valsB pendingB envB
      rcases hf with ⟨rfl, rfl, rfl, he, hvals⟩
      cases pending with
      | cons a arest =>
          simp only [stepFn, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
          rcases hstep with ⟨rfl, rfl, rfl, _⟩
          exact ⟨_, sB, _, σ, rfl, MemoExtends.refl _, hm, hh,
            ⟨rfl, he, _, rL, _, rB, rfl, rfl, ⟨rfl, rfl, rfl, he, ValueListIso.snoc hvals hv⟩, hr⟩⟩
      | nil =>
          dsimp only [stepFn] at hstep
          cases hef : enterFramePickV ctx sL fid (vals ++ [vL]) ch with
          | error err => simp [hef, bind, Except.bind] at hstep
          | ok res =>
              rcases res with ⟨r, ch1, ps1⟩
              obtain ⟨commit, rfl⟩ := enterFramePickV_seq_ok ctx hprog hef
              simp only [hef, bind, Except.bind, deliverV_ok] at hstep
              cases hrc : runCommit commit sL with
              | error err => simp [hrc, Functor.map, Except.map] at hstep
              | ok triple =>
                  rcases triple with ⟨ent, s1, tr1⟩
                  simp only [hrc, Functor.map, Except.map, Except.ok.injEq, Prod.mk.injEq] at hstep
                  rcases hstep with ⟨rfl, rfl, rfl, _⟩
                  obtain ⟨cB, eB, sB1, trB, σ', hefB, hrcB, hext, hm', hh', hiso⟩ :=
                    call_entry_sim ctx hprog (kOuterL := kOuterL) (kOuterB := kOuterB) hm hh
                      (ValueListIso.snoc hvals hv) hef hrc plans he hr
                  refine ⟨eB.callConfig plans envB (rB ++ kOuterB), sB1, ⟨trB, [], []⟩, σ', ?_,
                    hext, hm', hh', hiso⟩
                  simp only [stepFn, hefB, bind, Except.bind, deliverV_ok, hrcB, Functor.map, Except.map]
  | stmtOpK op nt done pending envL =>
      cases op with
      | allocNew ty =>
          cases fB <;> simp only [FrameIso] at hf
          rename_i opB ntB doneB pendingB envB
          rcases hf with ⟨rfl, rfl, rfl, he, hdone⟩
          have hlen : done.length = doneB.length := hdone.1
          cases pending with
          | cons e erest =>
              dsimp only [stepFn] at hstep
              by_cases hlt : done.length < nt
              · simp only [hlt, ↓reduceIte] at hstep
                have hfwd := valueAsLoc_fwd hv
                cases hl : valueAsLoc vL with
                | error err =>
                    simp only [hl, toResult, bind, Except.bind] at hstep
                    cases err with
                    | terminal t =>
                        cases t with
                        | panic msg =>
                            simp only [deliverS_panic, pure, Except.pure, Except.ok.injEq,
                              Prod.mk.injEq] at hstep
                            rcases hstep with ⟨rfl, rfl, rfl, _⟩
                            have hlB := hfwd.2 msg hl
                            refine StepSim.same' hm hh
                              (cB' := .panicking [panicEntry msg] (rB ++ kOuterB)) ?_ trivial
                            simp [stepFn, ← hlen, hlt, hlB, toResult, bind, Except.bind, pure, Except.pure]
                        | _ => simp at hstep
                    | _ => simp at hstep
                | ok loc =>
                    simp only [hl, toResult, bind, Except.bind, deliverS_ok, pure, Except.pure,
                      Except.ok.injEq, Prod.mk.injEq] at hstep
                    rcases hstep with ⟨rfl, rfl, rfl, _⟩
                    obtain ⟨locB, hlB, _⟩ := hfwd.1 loc hl
                    refine StepSim.same' hm hh
                      (cB' := .evalE e envB (Frame.stmtOpK (.allocNew ty) nt (vB :: doneB) erest envB :: (rB ++ kOuterB))) ?_
                      ⟨rfl, he, _, rL, _, rB, rfl, rfl, ⟨rfl, rfl, rfl, he, ValueListIso.cons hv hdone⟩, hr⟩
                    simp [stepFn, ← hlen, hlt, hlB, toResult, bind, Except.bind, pure, Except.pure]
              · simp only [hlt, ↓reduceIte, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
                rcases hstep with ⟨rfl, rfl, rfl, _⟩
                refine StepSim.same' hm hh
                  (cB' := .evalE e envB (Frame.stmtOpK (.allocNew ty) nt (vB :: doneB) erest envB :: (rB ++ kOuterB))) ?_
                  ⟨rfl, he, _, rL, _, rB, rfl, rfl, ⟨rfl, rfl, rfl, he, ValueListIso.cons hv hdone⟩, hr⟩
                simp [stepFn, ← hlen, hlt]
          | nil =>
              dsimp only [stepFn] at hstep
              have hfwd := applyStmtOp_allocNew_iso ctx sL sB ch ty nt (vL :: done).reverse
                (vB :: doneB).reverse hm hh (ValueListIso.reverse (ValueListIso.cons hv hdone))
              cases hp : applyStmtOp.plan ctx sL ch (.allocNew ty) nt (vL :: done).reverse with
              | error err =>
                  simp only [hp, toResult, bind, Except.bind] at hstep
                  cases err with
                  | terminal t =>
                      cases t with
                      | panic msg =>
                          simp only [deliverV_panic, Except.ok.injEq, Prod.mk.injEq] at hstep
                          rcases hstep with ⟨rfl, rfl, rfl, _⟩
                          have hpB := hfwd.2 msg hp
                          simp only [List.reverse_cons] at hpB
                          refine StepSim.same' hm hh
                            (cB' := .panicking [panicEntry msg] (rB ++ kOuterB)) ?_ trivial
                          simp [stepFn, hpB, toResult, bind, Except.bind]
                      | _ => simp at hstep
                  | _ => simp at hstep
              | ok commit =>
                  simp only [hp, toResult, bind, Except.bind, deliverV_ok] at hstep
                  cases hrc : runCommit commit sL with
                  | error err => simp [hrc, Functor.map, Except.map] at hstep
                  | ok res =>
                      rcases res with ⟨s1, ch1, ps1, tr1⟩
                      simp only [hrc, Functor.map, Except.map, Except.ok.injEq, Prod.mk.injEq] at hstep
                      rcases hstep with ⟨rfl, rfl, rfl, _⟩
                      obtain ⟨cB, hpB, hcomm⟩ := hfwd.1 commit hp
                      simp only [List.reverse_cons] at hpB
                      obtain ⟨σ', sB1, trB, hcB, hext, hm', hh'⟩ := hcomm s1 ch1 ps1 tr1 (runCommit_ok_iff hrc)
                      refine StepSim.of (cB' := .next (rB ++ kOuterB)) ?_ hext hm' hh'
                        ⟨rL, rB, rfl, rfl, hr.mono hext⟩
                      simp [stepFn, hpB, toResult, bind, Except.bind, deliverV_ok, runCommit_of_ok hcB,
                        Functor.map, Except.map]
      | _ => simp [IsSeqFrame] at hfSeq
  | tgtOpK sh ops pending refs targets rop rhs vals body envL =>
      rcases hfSeq with ⟨hsh, rfl, _, _, _, _, _, _, _, _⟩
      cases fB <;> simp only [FrameIso] at hf
      rename_i shB opsB pendingB refsB targetsB ropB rhsB valsB bodyB envB
      rcases hf with ⟨rfl, rfl, rfl, rfl, rfl, rfl, he, hops, hrefs, hvals⟩
      cases pending with
      | cons e erest =>
          simp only [stepFn, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
          rcases hstep with ⟨rfl, rfl, rfl, _⟩
          exact ⟨_, sB, _, σ, rfl, MemoExtends.refl _, hm, hh,
            ⟨rfl, he, _, rL, _, rB, rfl, rfl,
              ⟨rfl, rfl, rfl, rfl, rfl, rfl, he, ValueListIso.cons hv hops, hrefs, hvals⟩, hr⟩⟩
      | nil =>
          dsimp only [stepFn] at hstep
          rw [List.reverse_cons] at hstep
          cases sh with
          | mapElem _ _ => exact hsh.elim
          | chain steps =>
              cases hct : completeTargetRef (.chain steps) (ops.reverse ++ [vL]) with
              | none => simp [hct] at hstep
              | some ref =>
                  obtain ⟨refB, hctB, href⟩ :=
                    completeTargetRef_iso (ValueListIso.snoc (ValueListIso.reverse hops) hv) hct
                  rw [hct] at hstep
                  dsimp only at hstep
                  have hrefs' := TargetRefListIso.append_singleton hrefs href
                  cases targets with
                  | cons p prest =>
                      rcases p with ⟨sh', ops'⟩
                      cases ops' with
                      | nil => simp at hstep
                      | cons e' erest' =>
                          simp only [pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
                          rcases hstep with ⟨rfl, rfl, rfl, _⟩
                          refine StepSim.same' hm hh
                            (cB' := .evalE e' envB (Frame.tgtOpK sh' [] erest' (refsB ++ [refB]) prest .vals rhs
                              valsB body envB :: (rB ++ kOuterB))) ?_
                            ⟨rfl, he, _, rL, _, rB, rfl, rfl,
                              ⟨rfl, rfl, rfl, rfl, rfl, rfl, he, ValueListIso.nil' σ, hrefs', hvals⟩, hr⟩
                          simp [stepFn, hctB]
                  | nil =>
                      cases rhs with
                      | cons e' erest' =>
                          simp only [pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
                          rcases hstep with ⟨rfl, rfl, rfl, _⟩
                          refine StepSim.same' hm hh
                            (cB' := .evalE e' envB (Frame.rhsK .vals (refsB ++ [refB]) [] erest' body envB
                              :: (rB ++ kOuterB))) ?_
                            ⟨rfl, he, _, rL, _, rB, rfl, rfl,
                              ⟨rfl, rfl, rfl, he, hrefs', ValueListIso.nil' σ⟩, hr⟩
                          simp [stepFn, hctB]
                      | nil =>
                          simp only [pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
                          rcases hstep with ⟨rfl, rfl, rfl, _⟩
                          refine StepSim.same' hm hh
                            (cB' := .next (Frame.storeK (refsB ++ [refB]) valsB body envB :: (rB ++ kOuterB))) ?_
                            ⟨_ :: rL, _ :: rB, rfl, rfl, InnerContIso.cons ⟨rfl, he, hrefs', hvals⟩ hr⟩
                          simp [stepFn, hctB]
  | rhsK rop refs done pending body envL =>
      rcases hfSeq with ⟨rfl, _, _, _, _, _⟩
      cases fB <;> simp only [FrameIso] at hf
      rename_i ropB refsB doneB pendingB bodyB envB
      rcases hf with ⟨rfl, rfl, rfl, he, hrefs, hdone⟩
      cases pending with
      | cons e erest =>
          simp only [stepFn, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
          rcases hstep with ⟨rfl, rfl, rfl, _⟩
          exact ⟨_, sB, _, σ, rfl, MemoExtends.refl _, hm, hh,
            ⟨rfl, he, _, rL, _, rB, rfl, rfl, ⟨rfl, rfl, rfl, he, hrefs, ValueListIso.cons hv hdone⟩, hr⟩⟩
      | nil =>
          simp only [stepFn, applyRhsOp, toResult, bind, Except.bind, deliverS_ok, pure, Except.pure,
            Except.ok.injEq, Prod.mk.injEq] at hstep
          rcases hstep with ⟨rfl, rfl, rfl, _⟩
          refine StepSim.same' hm hh
            (cB' := .next (Frame.storeK refsB (vB :: doneB).reverse body envB :: (rB ++ kOuterB))) ?_
            ⟨_ :: rL, _ :: rB, rfl, rfl,
              InnerContIso.cons ⟨rfl, he, hrefs, ValueListIso.reverse (ValueListIso.cons hv hdone)⟩ hr⟩
          simp [stepFn, applyRhsOp, toResult, bind, Except.bind, pure, Except.pure]
  | _ =>
      simp [IsSeqFrame] at hfSeq
      all_goals (
        dsimp only [stepFn] at hstep
        simp [stepRetOther] at hstep)

/-! ## Single-step simulation: frame exit, completion and signal positions -/

theorem stepFrameExit_sim (ctx : ProgramCtx) {kOuterL kOuterB : Cont} (hOL : ValidCutBarrier kOuterL)
    {σ : List (Addr × Addr)} {sL sB sL' : Store} (hh : HeapIso σ sL.heap sB.heap)
    {targets : List (TargetShape × List GoCore.Expr)} {tenvL tenvB : LocalEnv} {resL resB : List Loc}
    {rL rB : List Frame} {fr : FuncId} {ch ch' : Choices} {cL' : Config} {lbl : StepLabel}
    (he : EnvIso σ tenvL tenvB) (hres : LocListIso σ resL resB) (hr : InnerContIso σ rL rB)
    (h : stepFrameExit ctx sL targets tenvL resL [] (rL ++ kOuterL) fr ch = .ok (cL', sL', ch', lbl)) :
    ∃ cB' lblB, stepFrameExit ctx sB targets tenvB resB [] (rB ++ kOuterB) fr ch = .ok (cB', sB, ch', lblB) ∧
      sL' = sL ∧ CutConfigIso σ kOuterL kOuterB cL' cB' := by
  unfold stepFrameExit at h
  cases targets with
  | nil =>
      cases resL with
      | nil =>
          cases resB with
          | cons _ _ => exact absurd hres ListRel.nil_cons
          | nil =>
              simp only [pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at h
              rcases h with ⟨rfl, rfl, rfl, _⟩
              exact ⟨_, _, rfl, rfl, rL, rB, rfl, rfl, hr⟩
      | cons rl rls =>
          exfalso
          have hNotPreprint : ∀ older entry newer tl,
              rL ++ kOuterL ≠ Frame.preprintK older entry newer :: tl := by
            intro older entry newer tl heq
            cases rL with
            | nil =>
                simp only [List.nil_append] at heq
                rw [heq] at hOL
                exact hOL
            | cons hd _ =>
                simp only [List.cons_append, List.cons.injEq] at heq
                rcases heq with ⟨rfl, _⟩
                cases rB with
                | nil => exact absurd hr ListRel.cons_nil
                | cons g _ =>
                    have hg := (ListRel.cons_iff.mp hr).1
                    cases g <;> simp only [FrameIso] at hg
          cases hkr : rL ++ kOuterL with
          | nil =>
              simp only [hkr] at h
              cases hl : loadResults ctx sL (rl :: rls) <;> simp [hl, bind, Except.bind] at h
          | cons hd tl =>
              cases hd with
              | preprintK o e n => exact hNotPreprint o e n tl hkr
              | _ =>
                  simp only [hkr] at h
                  cases hl : loadResults ctx sL (rl :: rls) <;> simp [hl, bind, Except.bind] at h
  | cons p prest =>
      rcases p with ⟨sh, ops⟩
      cases ops with
      | nil => simp at h
      | cons e erest =>
          cases hl : loadResults ctx sL resL with
          | error err => simp [hl, bind, Except.bind] at h
          | ok pair =>
              rcases pair with ⟨vs, tr⟩
              simp only [hl, bind, Except.bind, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at h
              rcases h with ⟨rfl, rfl, rfl, _⟩
              obtain ⟨vsB, trB, hlB, hvs⟩ := loadResults_iso ctx sL sB hh resL resB vs tr hres hl
              refine ⟨.evalE e tenvB (Frame.tgtOpK sh [] erest [] prest .vals [] vsB (.seqn #[]) tenvB :: (rB ++ kOuterB)),
                ⟨trB, [], []⟩, ?_, rfl, ?_⟩
              · simp [stepFrameExit, hlB, bind, Except.bind, pure, Except.pure]
              · exact ⟨rfl, he, _, rL, _, rB, rfl, rfl,
                  ⟨rfl, rfl, rfl, rfl, rfl, rfl, he, ValueListIso.nil' σ, ListRel.nil _, hvs⟩, hr⟩

theorem stepFn_next_sim (ctx : ProgramCtx) {kOuterL kOuterB : Cont} (hOL : ValidCutBarrier kOuterL)
    {σ : List (Addr × Addr)} {sL sB sL' : Store} {cL' : Config} {ch ch' : Choices} {lbl : StepLabel}
    (hm : SimMemo sL.heap.size sB.heap.size σ) (hh : HeapIso σ sL.heap sB.heap)
    {fL fB : Frame} {rL rB : List Frame}
    (hfSeq : IsSeqFrame 0 fL) (hf : FrameIso σ fL fB) (hr : InnerContIso σ rL rB)
    (hstep : stepFn ctx sL (.next (fL :: (rL ++ kOuterL))) ch = .ok (cL', sL', ch', lbl)) :
    StepSim ctx kOuterL kOuterB σ sB (.next (fB :: (rB ++ kOuterB))) ch sL' cL' ch' := by
  cases fL with
  | seq ss envL =>
      cases fB <;> simp only [FrameIso] at hf
      rename_i ssB envB
      rcases hf with ⟨rfl, he⟩
      cases ss with
      | nil =>
          simp only [stepFn, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
          rcases hstep with ⟨rfl, rfl, rfl, _⟩
          exact StepSim.same' hm hh (cB' := .next (rB ++ kOuterB)) ⟨_, rfl⟩ ⟨rL, rB, rfl, rfl, hr⟩
      | cons t rest =>
          simp only [stepFn, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
          rcases hstep with ⟨rfl, rfl, rfl, _⟩
          exact StepSim.same' hm hh (cB' := .exec t envB (Frame.seq rest envB :: (rB ++ kOuterB))) ⟨_, rfl⟩
            ⟨rfl, he, Frame.seq rest envL :: rL, Frame.seq rest envB :: rB, rfl, rfl,
              InnerContIso.cons ⟨rfl, he⟩ hr⟩
  | loop c b envL =>
      cases fB <;> simp only [FrameIso] at hf
      rename_i cB bB envB
      rcases hf with ⟨rfl, rfl, he⟩
      simp only [stepFn, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
      rcases hstep with ⟨rfl, rfl, rfl, _⟩
      exact StepSim.same' hm hh (cB' := .exec (.while c b) envB (rB ++ kOuterB)) ⟨_, rfl⟩
        ⟨rfl, he, rL, rB, rfl, rfl, hr⟩
  | frame targets tenv results defers fr =>
      rcases hfSeq with ⟨rfl, _, _, _⟩
      cases fB <;> simp only [FrameIso] at hf
      rename_i targetsB tenvB resultsB defersB frB
      rcases hf with ⟨rfl, -, rfl, rfl, he, hres⟩
      dsimp only [stepFn] at hstep
      obtain ⟨cB', lblB, hB, rfl, hiso⟩ := stepFrameExit_sim ctx hOL hh he hres hr hstep
      exact StepSim.same' hm hh ⟨lblB, hB⟩ hiso
  | breakableK =>
      cases fB <;> simp only [FrameIso] at hf
      simp only [stepFn, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
      rcases hstep with ⟨rfl, rfl, rfl, _⟩
      exact StepSim.same' hm hh (cB' := .next (rB ++ kOuterB)) ⟨_, rfl⟩ ⟨rL, rB, rfl, rfl, hr⟩
  | labelK n =>
      cases fB <;> simp only [FrameIso] at hf
      simp only [stepFn, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
      rcases hstep with ⟨rfl, rfl, rfl, _⟩
      exact StepSim.same' hm hh (cB' := .next (rB ++ kOuterB)) ⟨_, rfl⟩ ⟨rL, rB, rfl, rfl, hr⟩
  | storeK refs vals body envL =>
      rcases hfSeq with ⟨_, hrefsSeq, _, _⟩
      cases fB <;> simp only [FrameIso] at hf
      rename_i refsB valsB bodyB envB
      rcases hf with ⟨rfl, he, hrefs, hvals⟩
      cases refs with
      | nil =>
          cases refsB with
          | cons _ _ => exact absurd hrefs ListRel.nil_cons
          | nil =>
              cases vals with
              | nil =>
                  cases valsB with
                  | cons _ _ => exact absurd (valueListIso_iff.mp hvals) ListRel.nil_cons
                  | nil =>
                      simp only [stepFn, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
                      rcases hstep with ⟨rfl, rfl, rfl, _⟩
                      exact StepSim.same' hm hh (cB' := .exec body envB (rB ++ kOuterB)) ⟨_, rfl⟩
                        ⟨rfl, he, rL, rB, rfl, rfl, hr⟩
              | cons _ _ => simp [stepFn] at hstep
      | cons ref rs =>
          cases refsB with
          | nil => exact absurd hrefs ListRel.cons_nil
          | cons refB rsB =>
              rcases ListRel.cons_iff.mp hrefs with ⟨href, hrs⟩
              cases vals with
              | nil => simp [stepFn] at hstep
              | cons val vrest =>
                  cases valsB with
                  | nil => exact absurd (valueListIso_iff.mp hvals) ListRel.cons_nil
                  | cons valB vrestB =>
                      rcases ListRel.cons_iff.mp (valueListIso_iff.mp hvals) with ⟨hval, hvrest⟩
                      have hrefSeq := hrefsSeq ref (List.mem_cons_self ..)
                      cases ref with
                      | mapElem _ _ _ _ => exact hrefSeq.elim
                      | chain anchor idxs steps =>
                          cases refB <;> simp only [TargetRefIso] at href
                          rename_i anchorB idxsB stepsB
                          rcases href with ⟨rfl, hanc, hidx⟩
                          dsimp only [stepFn] at hstep
                          have hfwd := storeTarget_chain_iso ctx sL sB anchor anchorB idxs idxsB steps val valB
                            hm hh hanc hidx hval
                          cases hp : storeTarget.plan ctx sL (.chain anchor idxs steps) val with
                          | error err =>
                              simp only [hp, toResult, bind, Except.bind] at hstep
                              cases err with
                              | terminal t =>
                                  cases t with
                                  | panic msg =>
                                      simp only [deliverV_panic, Except.ok.injEq, Prod.mk.injEq] at hstep
                                      rcases hstep with ⟨rfl, rfl, rfl, _⟩
                                      have hpB := hfwd.2 msg hp
                                      refine StepSim.same' hm hh
                                        (cB' := .panicking [panicEntry msg] (rB ++ kOuterB)) ?_ trivial
                                      simp [stepFn, hpB, toResult, bind, Except.bind]
                                  | _ => simp at hstep
                              | _ => simp at hstep
                          | ok commit =>
                              simp only [hp, toResult, bind, Except.bind, deliverV_ok] at hstep
                              cases hrc : runCommit commit sL with
                              | error err => simp [hrc, Functor.map, Except.map] at hstep
                              | ok pair =>
                                  rcases pair with ⟨s1, tr1⟩
                                  simp only [hrc, Functor.map, Except.map, Except.ok.injEq,
                                    Prod.mk.injEq] at hstep
                                  rcases hstep with ⟨rfl, rfl, rfl, _⟩
                                  obtain ⟨cB, hpB, hcomm⟩ := hfwd.1 commit hp
                                  obtain ⟨sB1, trB, hcB, hszL, hszB, hh1⟩ := hcomm s1 tr1 (runCommit_ok_iff hrc)
                                  refine StepSim.of (σ' := σ) (sB' := sB1)
                                    (cB' := .next (Frame.storeK rsB vrestB body envB :: (rB ++ kOuterB))) ?_
                                    (MemoExtends.refl _) (by rw [hszL, hszB]; exact hm) hh1
                                    ⟨_ :: rL, _ :: rB, rfl, rfl, InnerContIso.cons ⟨rfl, he, hrs, hvrest⟩ hr⟩
                                  simp [stepFn, hpB, toResult, bind, Except.bind, deliverV_ok,
                                    runCommit_of_ok hcB, Functor.map, Except.map]
  | _ =>
      simp [IsSeqFrame] at hfSeq
      all_goals (
        dsimp only [stepFn] at hstep
        simp [stepNextOther] at hstep)

theorem stepFn_signal_sim (ctx : ProgramCtx) {kOuterL kOuterB : Cont} (hOL : ValidCutBarrier kOuterL)
    (hLbl : contHeadLabel kOuterL = contHeadLabel kOuterB)
    {σ : List (Addr × Addr)} {sL sB sL' : Store} {cL' : Config} {ch ch' : Choices} {lbl : StepLabel}
    (hm : SimMemo sL.heap.size sB.heap.size σ) (hh : HeapIso σ sL.heap sB.heap)
    {sg : Signal} {fL fB : Frame} {rL rB : List Frame}
    (hfSeq : IsSeqFrame 0 fL) (hf : FrameIso σ fL fB) (hr : InnerContIso σ rL rB)
    (hstep : stepFn ctx sL (.signal sg (fL :: (rL ++ kOuterL))) ch = .ok (cL', sL', ch', lbl)) :
    StepSim ctx kOuterL kOuterB σ sB (.signal sg (fB :: (rB ++ kOuterB))) ch sL' cL' ch' := by
  dsimp only [stepFn] at hstep
  rcases signalStep_iso hLbl sg hf hr with ⟨hnL, hnB⟩ | ⟨c₁, c₂, hsL, hsB, hiso⟩
  · rw [hnL] at hstep
    dsimp only at hstep
    cases sg with
    | ret =>
        cases fL with
        | frame targets tenv results defers fr =>
            rcases hfSeq with ⟨rfl, _, _, _⟩
            cases fB <;> simp only [FrameIso] at hf
            rename_i targetsB tenvB resultsB defersB frB
            rcases hf with ⟨rfl, -, rfl, rfl, he, hres⟩
            obtain ⟨cB', lblB, hB, rfl, hiso⟩ := stepFrameExit_sim ctx hOL hh he hres hr hstep
            exact StepSim.same' hm hh ⟨lblB, hB⟩ hiso
        | _ => simp at hstep
    | _ => simp at hstep
  · rw [hsL] at hstep
    simp only [pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
    rcases hstep with ⟨rfl, rfl, rfl, _⟩
    refine StepSim.same' hm hh (cB' := c₂) ?_ hiso
    simp [stepFn, hsB]

/-! ## Layer 3B single-step lockstep simulation (`stepFn_cut_sim`) -/

/-- **Single-step lockstep simulation over GoCore's real `stepFn`.**
A local step from a configuration inside the global-free sequential cut
fragment (`SeqCutConfig 0`, the purely syntactic membership predicate) is
matched by a boundary step from any isomorphic configuration: same choice
stream, an extended bijection `σ'`, isomorphic heaps and isomorphic successor
configurations (including matching cut-exit shapes). -/
theorem stepFn_cut_sim (ctx : ProgramCtx) (kOuterL kOuterB : Cont) (hprog : SeqProgram ctx)
    (hOL : ValidCutBarrier kOuterL) (hOB : ValidCutBarrier kOuterB)
    (hLbl : contHeadLabel kOuterL = contHeadLabel kOuterB)
    {σ : List (Addr × Addr)} {sL sB sL' : Store} {cL cB cL' : Config} {ch ch' : Choices}
    {lblL : StepLabel}
    (hm : SimMemo sL.heap.size sB.heap.size σ) (hh : HeapIso σ sL.heap sB.heap)
    (hc : SeqCutConfig 0 kOuterL cL) (hiso : CutConfigIso σ kOuterL kOuterB cL cB)
    (hstep : stepFn ctx sL cL ch = .ok (cL', sL', ch', lblL)) :
    ∃ cB' sB' lblB σ',
      stepFn ctx sB cB ch = .ok (cB', sB', ch', lblB) ∧
      MemoExtends σ σ' ∧
      SimMemo sL'.heap.size sB'.heap.size σ' ∧
      HeapIso σ' sL'.heap sB'.heap ∧
      CutConfigIso σ' kOuterL kOuterB cL' cB' := by
  cases cL with
  | panicking _ _ | blockedSend _ _ _ | blockedRecv _ _ _ _ _ | blockedSelect _ _ _
  | blockedSync _ _ _ _ =>
      simp [SeqCutConfig] at hc
  | exec stmt envL kL =>
      rcases hc with ⟨hstmt, _, kInner, rfl, _⟩
      cases cB <;> simp only [CutConfigIso] at hiso
      rename_i stmtB envB kB
      rcases hiso with ⟨rfl, he, iL, iB, hkL, rfl, hi⟩
      have hk := List.append_cancel_right hkL
      subst hk
      exact stepFn_exec_sim ctx hprog hOL hOB hm hh hstmt he hi hstep
  | evalE e envL kL =>
      rcases hc with ⟨hexpr, _, f, kRest, rfl, _⟩
      cases cB <;> simp only [CutConfigIso] at hiso
      rename_i eB envB kB
      rcases hiso with ⟨rfl, he, fL, rL, fB, rB, hkL, rfl, hf, hr⟩
      have hk := List.append_cancel_right hkL
      simp only [List.cons.injEq] at hk
      rcases hk with ⟨rfl, rfl⟩
      exact stepFn_evalE_sim ctx hm hh hexpr he hf hr hstep
  | retV v kL =>
      rcases hc with ⟨_, f, kRest, rfl, hkSeq⟩
      cases cB <;> simp only [CutConfigIso] at hiso
      rename_i vB kB
      rcases hiso with ⟨hv, fL, rL, fB, rB, hkL, rfl, hf, hr⟩
      have hk := List.append_cancel_right hkL
      simp only [List.cons.injEq] at hk
      rcases hk with ⟨rfl, rfl⟩
      exact stepFn_retV_sim ctx hprog hm hh hv (hkSeq.1 f (List.mem_cons_self ..)) hkSeq.2 hf hr hstep
  | next kL =>
      rcases hc with ⟨f, kRest, rfl, hkSeq⟩
      cases cB <;> simp only [CutConfigIso] at hiso
      rename_i kB
      rcases hiso with ⟨iL, iB, hkL, rfl, hi⟩
      have hk := List.append_cancel_right hkL
      subst hk
      cases iB with
      | nil => exact absurd hi ListRel.cons_nil
      | cons fB rB =>
          rcases ListRel.cons_iff.mp hi with ⟨hf, hr⟩
          exact stepFn_next_sim ctx hOL hm hh (hkSeq.1 f (List.mem_cons_self ..)) hf hr hstep
  | signal sg kL =>
      rcases hc with ⟨f, kRest, rfl, hkSeq⟩
      cases cB <;> simp only [CutConfigIso] at hiso
      rename_i sgB kB
      rcases hiso with ⟨rfl, iL, iB, hkL, rfl, hi⟩
      have hk := List.append_cancel_right hkL
      subst hk
      cases iB with
      | nil => exact absurd hi ListRel.cons_nil
      | cons fB rB =>
          rcases ListRel.cons_iff.mp hi with ⟨hf, hr⟩
          exact stepFn_signal_sim ctx hOL hLbl hm hh (hkSeq.1 f (List.mem_cons_self ..)) hf hr hstep

/-- On the boundary side, the matched step is also framed (`stepFn_cut_frame`)
whenever the boundary configuration is in the sequential cut fragment at any
`baseSize` with a closed fresh region. -/
theorem stepFn_cut_sim_frame (ctx : ProgramCtx) (kOuterL kOuterB : Cont) (hprog : SeqProgram ctx)
    (hOL : ValidCutBarrier kOuterL) (hOB : ValidCutBarrier kOuterB)
    (hLbl : contHeadLabel kOuterL = contHeadLabel kOuterB)
    {baseSize : Nat} {σ : List (Addr × Addr)} {sL sB sL' : Store} {cL cB cL' : Config}
    {ch ch' : Choices} {lblL : StepLabel}
    (hm : SimMemo sL.heap.size sB.heap.size σ) (hh : HeapIso σ sL.heap sB.heap)
    (hc : SeqCutConfig 0 kOuterL cL) (hiso : CutConfigIso σ kOuterL kOuterB cL cB)
    (hsizeB : baseSize ≤ sB.heap.size) (hclB : FreshRegionClosed baseSize sB.heap)
    (hcB : SeqCutConfig baseSize kOuterB cB)
    (hstep : stepFn ctx sL cL ch = .ok (cL', sL', ch', lblL)) :
    ∃ cB' sB' lblB σ',
      stepFn ctx sB cB ch = .ok (cB', sB', ch', lblB) ∧
      MemoExtends σ σ' ∧
      SimMemo sL'.heap.size sB'.heap.size σ' ∧
      HeapIso σ' sL'.heap sB'.heap ∧
      CutConfigIso σ' kOuterL kOuterB cL' cB' ∧
      HeapExtends baseSize sB.heap sB'.heap ∧
      FreshRegionClosed baseSize sB'.heap ∧
      (SeqCutConfig baseSize kOuterB cB' ∨ AtCutExit kOuterB cB') := by
  obtain ⟨cB', sB', lblB, σ', hB, hext, hm', hh', hiso'⟩ :=
    stepFn_cut_sim ctx kOuterL kOuterB hprog hOL hOB hLbl hm hh hc hiso hstep
  have hfr := stepFn_cut_frame ctx kOuterB hprog hOB sB sB' cB cB' ch ch' lblB hsizeB hclB hcB hB
  exact ⟨cB', sB', lblB, σ', hB, hext, hm', hh', hiso', hfr.1, hfr.2.1, hfr.2.2⟩

/-! ## Whole-body lockstep simulation (`cutExec_sim`) -/

theorem not_atCutExit_of_iso {σ : List (Addr × Addr)} {kOuterL kOuterB : Cont} {cL cB : Config}
    (hc : SeqCutConfig 0 kOuterL cL) (hiso : CutConfigIso σ kOuterL kOuterB cL cB) :
    ¬ AtCutExit kOuterB cB := by
  have hlen : ∀ (iL iB : List Frame) (f : Frame) (kRest : List Frame),
      iL ++ kOuterL = (f :: kRest) ++ kOuterL → InnerContIso σ iL iB → iB ++ kOuterB ≠ kOuterB := by
    intro iL iB f kRest hk hi heq
    have h1 := congrArg List.length hk
    have h2 := congrArg List.length heq
    have h3 : iL.length = iB.length := hi.1
    simp only [List.length_append, List.length_cons] at h1 h2
    omega
  cases cL with
  | panicking _ _ | blockedSend _ _ _ | blockedRecv _ _ _ _ _ | blockedSelect _ _ _
  | blockedSync _ _ _ _ => simp [SeqCutConfig] at hc
  | exec _ _ _ | evalE _ _ _ | retV _ _ =>
      cases cB <;> simp only [CutConfigIso] at hiso <;> simp [AtCutExit]
  | next kL =>
      rcases hc with ⟨f, kRest, rfl, _⟩
      cases cB <;> simp only [CutConfigIso] at hiso
      rename_i kB
      rcases hiso with ⟨iL, iB, hkL, rfl, hi⟩
      exact hlen iL iB f kRest hkL.symm hi
  | signal sg kL =>
      rcases hc with ⟨f, kRest, rfl, _⟩
      cases cB <;> simp only [CutConfigIso] at hiso
      rename_i sgB kB
      rcases hiso with ⟨_, iL, iB, hkL, rfl, hi⟩
      exact hlen iL iB f kRest hkL.symm hi

/-- **Whole-body lockstep simulation.** Lifting `stepFn_cut_sim` along an
`n`-step local cut execution: the boundary run takes exactly the same `n`
steps with the same choice stream, ending in an isomorphic configuration over
an extended bijection. -/
theorem cutExec_sim (ctx : ProgramCtx) (kOuterL kOuterB : Cont) (hprog : SeqProgram ctx)
    (hOL : ValidCutBarrier kOuterL) (hOB : ValidCutBarrier kOuterB)
    (hLbl : contHeadLabel kOuterL = contHeadLabel kOuterB)
    {n : Nat} {sL sL' : Store} {cL cL' : Config} {ch ch' : Choices}
    (hexec : CutExec ctx 0 kOuterL n sL cL ch sL' cL' ch') :
    ∀ {σ : List (Addr × Addr)} {sB : Store} {cB : Config},
      SimMemo sL.heap.size sB.heap.size σ →
      HeapIso σ sL.heap sB.heap →
      CutConfigIso σ kOuterL kOuterB cL cB →
      ∃ cB' sB' σ',
        stepFnIter ctx n sB cB ch = .ok (cB', sB', ch') ∧
        MemoExtends σ σ' ∧
        SimMemo sL'.heap.size sB'.heap.size σ' ∧
        HeapIso σ' sL'.heap sB'.heap ∧
        CutConfigIso σ' kOuterL kOuterB cL' cB' := by
  induction hexec with
  | zero s c chz =>
      intro σ sB cB hm hh hiso
      exact ⟨cB, sB, σ, rfl, MemoExtends.refl _, hm, hh, hiso⟩
  | step hc hstep _ ih =>
      intro σ sB cB hm hh hiso
      obtain ⟨cB1, sB1, lblB, σ1, hB, hext1, hm1, hh1, hiso1⟩ :=
        stepFn_cut_sim ctx kOuterL kOuterB hprog hOL hOB hLbl hm hh hc hiso hstep
      obtain ⟨cB', sB', σ', hIter, hext2, hm2, hh2, hiso2⟩ := ih hm1 hh1 hiso1
      refine ⟨cB', sB', σ', ?_, hext1.trans hext2, hm2, hh2, hiso2⟩
      simp [stepFnIter, hB, hIter, bind, Except.bind]

/-- Boundary-side framing of the matched run: when the boundary configuration
starts in the sequential cut fragment at `baseSize` (over a closed fresh
region), the matched boundary run is itself a `CutExec` at `baseSize`. -/
theorem cutExec_sim_boundary (ctx : ProgramCtx) (kOuterL kOuterB : Cont) (hprog : SeqProgram ctx)
    (hOL : ValidCutBarrier kOuterL) (hOB : ValidCutBarrier kOuterB)
    (hLbl : contHeadLabel kOuterL = contHeadLabel kOuterB)
    {n : Nat} {sL sL' : Store} {cL cL' : Config} {ch ch' : Choices} {baseSize : Nat}
    (hexec : CutExec ctx 0 kOuterL n sL cL ch sL' cL' ch') :
    ∀ {σ : List (Addr × Addr)} {sB : Store} {cB : Config},
      SimMemo sL.heap.size sB.heap.size σ →
      HeapIso σ sL.heap sB.heap →
      CutConfigIso σ kOuterL kOuterB cL cB →
      baseSize ≤ sB.heap.size →
      FreshRegionClosed baseSize sB.heap →
      (SeqCutConfig baseSize kOuterB cB ∨ AtCutExit kOuterB cB) →
      ∃ cB' sB' σ',
        stepFnIter ctx n sB cB ch = .ok (cB', sB', ch') ∧
        CutExec ctx baseSize kOuterB n sB cB ch sB' cB' ch' ∧
        MemoExtends σ σ' ∧
        SimMemo sL'.heap.size sB'.heap.size σ' ∧
        HeapIso σ' sL'.heap sB'.heap ∧
        CutConfigIso σ' kOuterL kOuterB cL' cB' := by
  induction hexec with
  | zero s c chz =>
      intro σ sB cB hm hh hiso _ _ _
      exact ⟨cB, sB, σ, rfl, CutExec.zero _ _ _, MemoExtends.refl _, hm, hh, hiso⟩
  | step hc hstep _ ih =>
      intro σ sB cB hm hh hiso hsizeB hclB hcB
      have hcB' : SeqCutConfig baseSize kOuterB cB := by
        rcases hcB with h | h
        · exact h
        · exact absurd h (not_atCutExit_of_iso hc hiso)
      obtain ⟨cB1, sB1, lblB, σ1, hB, hext1, hm1, hh1, hiso1, hfr1, hcl1, hseq1⟩ :=
        stepFn_cut_sim_frame ctx kOuterL kOuterB hprog hOL hOB hLbl hm hh hc hiso hsizeB hclB hcB' hstep
      obtain ⟨cB', sB', σ', hIter, hexecB, hext2, hm2, hh2, hiso2⟩ :=
        ih hm1 hh1 hiso1 (Nat.le_trans hsizeB hfr1.size_le) hcl1 hseq1
      refine ⟨cB', sB', σ', ?_, CutExec.step hcB' hB hexecB, hext1.trans hext2, hm2, hh2, hiso2⟩
      simp [stepFnIter, hB, hIter, bind, Except.bind]

/-! ## Entry bridge: `copyCellsInPlace` over parameter cells is an isomorphism -/

theorem updateCell_const_spec' {s s' : Store} {a : Addr} {cell : HeapCell}
    (hup : s.updateCell a (fun _ => .ok cell) = .ok s') :
    s'.heap.size = s.heap.size ∧
    s'.heap[a.id]? = some cell ∧
    ∀ i : Nat, i ≠ a.id → s'.heap[i]? = s.heap[i]? := by
  unfold Store.updateCell at hup
  split at hup
  · rename_i hlt
    simp only [bind, Except.bind] at hup
    cases hup
    refine ⟨by simp, by simp [hlt], ?_⟩
    intro i hne
    simp [Ne.symm hne]
  · simp at hup

theorem heap_lookup_base (h : Heap) (a : Addr) : Heap.lookup h (.base a) = h[a.id]? := by
  cases a; rfl

/-- One parameter cell copied in place: the copy memo stays well-formed and
graph-isomorphic relative to the caller heap `h0`, every other frame cell is
untouched, and the parameter value is replaced by an isomorphic fresh copy. -/
theorem copyCellInPlace_iso {h0 : Heap} {sE : Nat} (h0bnd : HeapBounded h0.size h0)
    {st st' : CopyState} {loc : Loc}
    (hext : HeapExtends h0.size h0 st.store.heap)
    (hw : MemoWf h0.size st.store.heap.size st.memo)
    (hg : MemoGraphIso st.memo h0 st.store.heap)
    (hsz : sE ≤ st.store.heap.size)
    (hmf : MemoFresh sE st.memo)
    (hcl : FreshRegionClosed sE st.store.heap)
    (hlo : h0.size ≤ (Footprint.locBaseAddr loc).id) (hhi : (Footprint.locBaseAddr loc).id < sE)
    (hval : ∀ ty v, st.store.heap[(Footprint.locBaseAddr loc).id]? = some (.value ty v) →
      ValueBounded h0.size v)
    (h : copyCellInPlace .copyEnvironment st loc = .ok st') :
    HeapExtends h0.size h0 st'.store.heap ∧
    MemoWf h0.size st'.store.heap.size st'.memo ∧
    MemoGraphIso st'.memo h0 st'.store.heap ∧
    sE ≤ st'.store.heap.size ∧ MemoFresh sE st'.memo ∧ FreshRegionClosed sE st'.store.heap ∧
    MemoExtends st.memo st'.memo ∧
    (∀ i, i < sE → i ≠ (Footprint.locBaseAddr loc).id → st'.store.heap[i]? = st.store.heap[i]?) ∧
    (∀ ty v, st.store.heap[(Footprint.locBaseAddr loc).id]? = some (.value ty v) →
      ∃ v', st'.store.heap[(Footprint.locBaseAddr loc).id]? = some (.value ty v') ∧
        ValueIso st'.memo v v' ∧ ValueFresh sE v') := by
  have hsound := copyCellInPlace_sound hsz hmf hcl hhi h
  unfold copyCellInPlace at h
  dsimp only at h
  rw [heap_lookup_base] at h
  cases hlu : st.store.heap[(Footprint.locBaseAddr loc).id]? with
  | none =>
      simp only [hlu] at h
      cases h
      refine ⟨hext, hw, hg, hsz, hmf, hcl, MemoExtends.refl _, fun _ _ _ => rfl, ?_⟩
      intro ty v hget
      cases hget
  | some cell =>
      simp only [hlu] at h
      cases cell with
      | dead | mapPayload _ _ | chanPayload _ _ _ =>
          simp only [Except.ok.injEq] at h
          cases h
          refine ⟨hext, hw, hg, hsz, hmf, hcl, MemoExtends.refl _, fun _ _ _ => rfl, ?_⟩
          intro ty v hget
          cases hget
      | value ty v =>
          dsimp only at h
          cases hcv : copyValue (copyFuel st.store) .copyEnvironment st v with
          | error e => simp [hcv, bind, Except.bind] at h
          | ok pair =>
              rcases pair with ⟨v', st1⟩
              simp only [hcv, bind, Except.bind] at h
              have ri := (copy_iso_all h0 .copyEnvironment h0bnd (copyFuel st.store)).2.1
                [] st v v' st1 hext hw hg (hval ty v hlu) hcv
              have rs := (copy_all_sound sE .copyEnvironment (copyFuel st.store)).2.1
                [] st v v' st1 hsz hmf hcl hcv
              cases hup : st1.store.updateCell (Footprint.locBaseAddr loc) (fun _ => .ok (.value ty v')) with
              | error e => simp [hup] at h
              | ok s' =>
                  simp only [hup, Except.ok.injEq] at h
                  subst h
                  obtain ⟨hsz', hat, hother⟩ := updateCell_const_spec' hup
                  refine ⟨?_, ?_, ?_, Nat.le_trans hsz hsound.1, hsound.2.1, hsound.2.2.1,
                    ri.2.2.1, hsound.2.2.2.1, ?_⟩
                  · refine ⟨by simp only; rw [hsz']; exact ri.1.size_le, fun i hi => ?_⟩
                    simp only
                    rw [hother i (by omega)]
                    exact ri.1.preserved i hi
                  · simp only
                    rw [hsz']
                    exact ri.2.2.2.1
                  · intro old new hm _
                    obtain ⟨c₁, c₂, h1, h2, hc⟩ := ri.2.2.2.2.1 old new hm (by simp)
                    have hge := rs.2.1 _ hm
                    simp only at hge
                    have hne : new.id ≠ (Footprint.locBaseAddr loc).id := by omega
                    exact ⟨c₁, c₂, h1, by simp only; rw [hother _ hne]; exact h2, hc⟩
                  · intro ty' v'' hget'
                    simp only [Option.some.injEq, HeapCell.value.injEq] at hget'
                    rcases hget' with ⟨rfl, rfl⟩
                    exact ⟨v', hat, ri.2.2.2.2.2, rs.2.2.2⟩

theorem copyCellsInPlace_iso {h0 : Heap} {sE : Nat} (h0bnd : HeapBounded h0.size h0)
    (locs : List Loc) :
    ∀ {st st' : CopyState},
      HeapExtends h0.size h0 st.store.heap →
      MemoWf h0.size st.store.heap.size st.memo →
      MemoGraphIso st.memo h0 st.store.heap →
      sE ≤ st.store.heap.size → MemoFresh sE st.memo → FreshRegionClosed sE st.store.heap →
      (∀ loc ∈ locs, h0.size ≤ (Footprint.locBaseAddr loc).id ∧ (Footprint.locBaseAddr loc).id < sE) →
      (locs.map fun l => (Footprint.locBaseAddr l).id).Nodup →
      (∀ loc ∈ locs, ∀ ty v, st.store.heap[(Footprint.locBaseAddr loc).id]? = some (.value ty v) →
        ValueBounded h0.size v) →
      copyCellsInPlace .copyEnvironment st locs = .ok st' →
      HeapExtends h0.size h0 st'.store.heap ∧
      MemoWf h0.size st'.store.heap.size st'.memo ∧
      MemoGraphIso st'.memo h0 st'.store.heap ∧
      sE ≤ st'.store.heap.size ∧ MemoFresh sE st'.memo ∧ FreshRegionClosed sE st'.store.heap ∧
      MemoExtends st.memo st'.memo ∧
      (∀ i, i < sE → ¬ inLocIds i locs → st'.store.heap[i]? = st.store.heap[i]?) ∧
      (∀ loc ∈ locs, ∀ ty v, st.store.heap[(Footprint.locBaseAddr loc).id]? = some (.value ty v) →
        ∃ v', st'.store.heap[(Footprint.locBaseAddr loc).id]? = some (.value ty v') ∧
          ValueIso st'.memo v v' ∧ ValueFresh sE v') := by
  induction locs with
  | nil =>
      intro st st' hext hw hg hsz hmf hcl _ _ _ h
      simp only [copyCellsInPlace, Except.ok.injEq] at h
      subst h
      exact ⟨hext, hw, hg, hsz, hmf, hcl, MemoExtends.refl _, fun _ _ _ => rfl, fun _ hc => by cases hc⟩
  | cons loc rest ih =>
      intro st st' hext hw hg hsz hmf hcl hin hnd hval h
      unfold copyCellsInPlace at h
      cases h1 : copyCellInPlace .copyEnvironment st loc with
      | error e => simp [h1, bind, Except.bind] at h
      | ok st1 =>
          simp only [h1, bind, Except.bind] at h
          simp only [List.map_cons, List.nodup_cons] at hnd
          have hlocIn := hin loc (List.mem_cons_self ..)
          have r1 := copyCellInPlace_iso h0bnd hext hw hg hsz hmf hcl hlocIn.1 hlocIn.2
            (hval loc (List.mem_cons_self ..)) h1
          have hneRest : ∀ l ∈ rest, (Footprint.locBaseAddr l).id ≠ (Footprint.locBaseAddr loc).id := by
            intro l hl heq
            exact hnd.1 (List.mem_map.mpr ⟨l, hl, heq⟩)
          have hnotRest : ¬ inLocIds (Footprint.locBaseAddr loc).id rest := by
            rintro ⟨l, hl, hid⟩
            exact hneRest l hl hid
          have r2 := ih r1.1 r1.2.1 r1.2.2.1 r1.2.2.2.1 r1.2.2.2.2.1 r1.2.2.2.2.2.1
            (fun l hl => hin l (List.mem_cons_of_mem _ hl)) hnd.2
            (fun l hl ty v hget => by
              rw [r1.2.2.2.2.2.2.2.1 _ (hin l (List.mem_cons_of_mem _ hl)).2 (hneRest l hl)] at hget
              exact hval l (List.mem_cons_of_mem _ hl) ty v hget) h
          refine ⟨r2.1, r2.2.1, r2.2.2.1, r2.2.2.2.1, r2.2.2.2.2.1, r2.2.2.2.2.2.1,
            r1.2.2.2.2.2.2.1.trans r2.2.2.2.2.2.2.1, ?_, ?_⟩
          · intro i hi hnot
            have hne : i ≠ (Footprint.locBaseAddr loc).id := by
              intro heq
              exact hnot ⟨loc, List.mem_cons_self .., heq.symm⟩
            have hnr : ¬ inLocIds i rest := by
              rintro ⟨l, hl, hid⟩
              exact hnot ⟨l, List.mem_cons_of_mem _ hl, hid⟩
            rw [r2.2.2.2.2.2.2.2.1 i hi hnr]
            exact r1.2.2.2.2.2.2.2.1 i hi hne
          · intro l hl ty v hget
            rcases List.mem_cons.mp hl with rfl | hmem
            · obtain ⟨v', hat, hiso, hfr⟩ := r1.2.2.2.2.2.2.2.2 ty v hget
              refine ⟨v', ?_, hiso.mono r2.2.2.2.2.2.2.1, hfr⟩
              rw [r2.2.2.2.2.2.2.2.1 _ hlocIn.2 hnotRest]
              exact hat
            · have hget1 : st1.store.heap[(Footprint.locBaseAddr l).id]? = some (.value ty v) := by
                rw [r1.2.2.2.2.2.2.2.1 _ (hin l (List.mem_cons_of_mem _ hmem)).2 (hneRest l hmem)]
                exact hget
              exact r2.2.2.2.2.2.2.2.2 l hmem ty v hget1

/-! ## Entry bridge: the initial bijection `σ₀` -/

/-- Identity pairs on the frame cells `[lo, lo + n)`. -/
def framePairs : Nat → Nat → List (Addr × Addr)
  | _, 0 => []
  | lo, n + 1 => (⟨lo⟩, ⟨lo⟩) :: framePairs (lo + 1) n

theorem mem_framePairs : ∀ {lo n : Nat} {a b : Addr},
    (a, b) ∈ framePairs lo n ↔ a = b ∧ lo ≤ a.id ∧ a.id < lo + n
  | lo, 0, a, b => by simp [framePairs]
  | lo, n + 1, a, b => by
      simp only [framePairs, List.mem_cons, Prod.mk.injEq]
      rw [mem_framePairs]
      constructor
      · rintro (⟨rfl, rfl⟩ | ⟨rfl, h1, h2⟩)
        · exact ⟨rfl, Nat.le_refl _, by simp⟩
        · exact ⟨rfl, by omega, by omega⟩
      · rintro ⟨rfl, h1, h2⟩
        by_cases he : a.id = lo
        · left; cases a; simp only at he; subst he; exact ⟨rfl, rfl⟩
        · right; exact ⟨rfl, by omega, by omega⟩

theorem framePairs_fst_nodup : ∀ (lo n : Nat), ((framePairs lo n).map Prod.fst).Nodup
  | lo, 0 => by simp [framePairs]
  | lo, n + 1 => by
      simp only [framePairs, List.map_cons, List.nodup_cons]
      refine ⟨?_, framePairs_fst_nodup (lo + 1) n⟩
      intro hm
      rcases List.mem_map.mp hm with ⟨⟨a, b⟩, hab, hfst⟩
      have := (mem_framePairs.mp hab).2.1
      simp only at hfst
      subst hfst
      simp only at this
      omega

theorem framePairs_map_snd (lo n : Nat) :
    (framePairs lo n).map Prod.snd = (framePairs lo n).map Prod.fst := by
  induction n generalizing lo with
  | zero => rfl
  | succ n ih => simp [framePairs, ih]

theorem lookupMemo_append_of_some {m₁ m₂ : List (Addr × Addr)} {a b : Addr}
    (h : lookupMemo m₁ a = some b) : lookupMemo (m₁ ++ m₂) a = some b := by
  induction m₁ with
  | nil => simp [lookupMemo] at h
  | cons p rest ih =>
      rcases p with ⟨x, y⟩
      simp only [List.cons_append, lookupMemo] at h ⊢
      split
      · rename_i hx; simp only [hx, ↓reduceIte] at h; exact h
      · rename_i hx; simp only [hx, Bool.false_eq_true, ↓reduceIte] at h; exact ih h

theorem memoExtends_append (m₁ m₂ : List (Addr × Addr)) : MemoExtends m₁ (m₁ ++ m₂) :=
  fun _ _ h => lookupMemo_append_of_some h

theorem ListRel.refl_of {α : Type} {R : α → α → Prop} {xs : List α} (h : ∀ x ∈ xs, R x x) :
    ListRel R xs xs :=
  ⟨rfl, fun _ h₁ _ => h _ (List.getElem_mem h₁)⟩

theorem scope_lookup_prop {P : Loc → Prop} {sc : Scope} (h : ∀ p ∈ sc, P p.2) {id : VarId} {l : Loc}
    (hl : Scope.lookup sc id = some l) : P l := by
  induction sc with
  | nil => simp [Scope.lookup] at hl
  | cons p rest ih =>
      rcases p with ⟨name, l'⟩
      simp only [Scope.lookup] at hl
      split at hl
      · cases hl
        exact h (name, l) (List.mem_cons_self ..)
      · exact ih (fun q hq => h q (List.mem_cons_of_mem _ hq)) hl

theorem env_lookup_prop {P : Loc → Prop} {env : LocalEnv} (h : ∀ sc ∈ env, ∀ p ∈ sc, P p.2)
    {id : VarId} {l : Loc} (hl : LocalEnv.lookup env id = some l) : P l := by
  induction env with
  | nil => simp [LocalEnv.lookup] at hl
  | cons sc rest ih =>
      simp only [LocalEnv.lookup] at hl
      cases hfind : Scope.lookup sc id with
      | some l' =>
          simp only [hfind, Option.some.injEq] at hl
          subst hl
          exact scope_lookup_prop (h sc (List.mem_cons_self ..)) hfind
      | none =>
          simp only [hfind] at hl
          exact ih (fun s hs => h s (List.mem_cons_of_mem _ hs)) hl

theorem paramLocsOf_prop {P : Loc → Prop} {env : LocalEnv} (h : ∀ sc ∈ env, ∀ p ∈ sc, P p.2) :
    ∀ (ps : List Param), ∀ l ∈ paramLocsOf env ps, P l
  | [], l, hl => by simp [paramLocsOf] at hl
  | p :: rest, l, hl => by
      unfold paramLocsOf at hl
      cases hlu : env.lookup p.id with
      | none =>
          simp only [hlu] at hl
          exact paramLocsOf_prop h rest l hl
      | some l' =>
          simp only [hlu, List.mem_cons] at hl
          rcases hl with rfl | htail
          · exact env_lookup_prop h hlu
          · exact paramLocsOf_prop h rest l htail

/-- A heap cell holding no heap reference. -/
def CellPointerFree : HeapCell → Prop
  | .value _ v => IsPointerFree v
  | .dead => True
  | _ => False

theorem cellIso_refl_of_pointerFree {σ : List (Addr × Addr)} {c : HeapCell}
    (h : CellPointerFree c) : CellIso σ c c := by
  cases c with
  | value ty v =>
      simp only [CellIso]
      exact ⟨by trivial, valueIso_refl_of_pointerFree h⟩
  | dead => simp [CellIso]
  | mapPayload _ _ | chanPayload _ _ _ => exact h.elim

theorem valueFresh_of_pointerFree (b : Nat) : ∀ {v : GoValue}, IsPointerFree v → ValueFresh b v
  | .unit, _ | .bool _, _ | .int _ _, _ | .float _ _, _ | .string _, _ | .nil, _
  | .syncData _, _ => by simp [ValueFresh]
  | .addr _, hpf | .funcVal _ _, hpf => by simp [IsPointerFree] at hpf
  | .interface _ i, hpf => by
      simp only [IsPointerFree] at hpf
      simp only [ValueFresh]
      exact valueFresh_of_pointerFree b hpf
  | .struct _ fs, hpf => by
      simp only [IsPointerFree] at hpf
      simp only [ValueFresh]
      intro p hp
      exact valueFresh_of_pointerFree b (hpf p hp)
  | .array es, hpf => by
      simp only [IsPointerFree] at hpf
      simp only [ValueFresh]
      intro e he
      exact valueFresh_of_pointerFree b (hpf e he)
  | .slice sv, hpf => by
      simp only [IsPointerFree] at hpf
      simp only [ValueFresh]
      intro l hl
      rw [hpf] at hl
      cases hl
  | .map mv, hpf => by
      simp only [IsPointerFree] at hpf
      simp only [ValueFresh]
      intro l hl
      rw [hpf] at hl
      cases hl
  | .chan cv, hpf => by
      simp only [IsPointerFree] at hpf
      simp only [ValueFresh]
      intro l hl
      rw [hpf] at hl
      cases hl
termination_by v => sizeOf v
decreasing_by
  · simp_wf; omega
  · simp_wf
    have h1 := List.sizeOf_lt_of_mem ‹p ∈ fs.toList›
    cases fs with | mk l => simp only [Array.mk.sizeOf_spec] at *; cases p; simp only [Prod.mk.sizeOf_spec] at *; omega
  · simp_wf
    have h1 := List.sizeOf_lt_of_mem ‹e ∈ es.toList›
    cases es with | mk l => simp only [Array.mk.sizeOf_spec] at *; omega

theorem valueFresh_mono {b1 b2 : Nat} (hge : b1 ≤ b2) :
    ∀ w : GoValue, ValueFresh b2 w → ValueFresh b1 w
  | .unit, _ | .bool _, _ | .int _ _, _ | .float _ _, _ | .string _, _ | .nil, _ | .syncData _, _ => by
      simp [ValueFresh]
  | .addr _, hw => by
      simp only [ValueFresh] at hw ⊢
      exact Nat.le_trans hge hw
  | .interface _ inner, hw => by
      simp only [ValueFresh] at hw ⊢
      exact valueFresh_mono hge inner hw
  | .struct _ fs, hw => by
      simp only [ValueFresh] at hw ⊢
      intro p hp
      exact valueFresh_mono hge p.2 (hw p hp)
  | .array es, hw => by
      simp only [ValueFresh] at hw ⊢
      intro e he
      exact valueFresh_mono hge e (hw e he)
  | .slice _, hw => by
      simp only [ValueFresh] at hw ⊢
      intro l hl
      exact Nat.le_trans hge (hw l hl)
  | .map _, hw => by
      simp only [ValueFresh] at hw ⊢
      intro l hl
      exact Nat.le_trans hge (hw l hl)
  | .chan _, hw => by
      simp only [ValueFresh] at hw ⊢
      intro l hl
      exact Nat.le_trans hge (hw l hl)
  | .funcVal _ cap, hw => by
      simp only [ValueFresh] at hw ⊢
      intro c hc
      exact valueFresh_mono hge c (hw c hc)
termination_by w _ => sizeOf w
decreasing_by
  · simp_wf; omega
  · simp_wf
    have h1 := List.sizeOf_lt_of_mem ‹p ∈ fs.toList›
    cases fs with | mk l => simp only [Array.mk.sizeOf_spec] at *; cases p; simp only [Prod.mk.sizeOf_spec] at *; omega
  · simp_wf
    have h1 := List.sizeOf_lt_of_mem ‹e ∈ es.toList›
    cases es with | mk l => simp only [Array.mk.sizeOf_spec] at *; omega
  · simp_wf
    have h1 := List.sizeOf_lt_of_mem ‹c ∈ cap›
    omega

theorem cellFresh_mono {b1 b2 : Nat} (hge : b1 ≤ b2) {c : HeapCell} (h : CellFresh b2 c) :
    CellFresh b1 c := by
  cases c with
  | dead => trivial
  | value _ v => exact valueFresh_mono hge v h
  | mapPayload es _ =>
      intro e he
      exact ⟨valueFresh_mono hge _ (h e he).1, valueFresh_mono hge _ (h e he).2⟩
  | chanPayload vs _ _ =>
      intro v hv
      exact valueFresh_mono hge v (h v hv)

theorem cellFresh_of_pointerFree (b : Nat) {c : HeapCell} (h : CellPointerFree c) : CellFresh b c := by
  cases c with
  | value _ v => exact valueFresh_of_pointerFree b h
  | dead => trivial
  | mapPayload _ _ | chanPayload _ _ _ => exact h.elim

/-- **Clean cut entry.** The shape of the caller/entered stores right after
GoCore's `enterFrame` pushed the cut frame for `fn` (mirroring the premises of
`CutFraming.onEntry_then_body_frame`): a well-formed caller heap (no dangling
references), frame cells appended above it, the frame environment and pinned
results living exactly in the fresh frame cells, distinct parameter cells
holding caller-bounded values, and every other frame cell (named results,
zero-initialised) holding no reference. -/
structure CleanCutEntry (fn : Func) (sCaller sEntered : Store) (frameEnv : LocalEnv)
    (resultLocs : List Loc) : Prop where
  callerBounded : HeapBounded sCaller.heap.size sCaller.heap
  enteredExtends : HeapExtends sCaller.heap.size sCaller.heap sEntered.heap
  envInFrame : ∀ sc ∈ frameEnv, ∀ p ∈ sc,
    sCaller.heap.size ≤ (Footprint.locBaseAddr p.2).id ∧ (Footprint.locBaseAddr p.2).id < sEntered.heap.size
  resultsInFrame : ∀ l ∈ resultLocs,
    sCaller.heap.size ≤ (Footprint.locBaseAddr l).id ∧ (Footprint.locBaseAddr l).id < sEntered.heap.size
  paramsNodup : ((paramLocsOf frameEnv fn.args.toList).map fun l => (Footprint.locBaseAddr l).id).Nodup
  paramCells : ∀ l ∈ paramLocsOf frameEnv fn.args.toList, ∃ ty v,
    sEntered.heap[(Footprint.locBaseAddr l).id]? = some (.value ty v) ∧ ValueBounded sCaller.heap.size v
  frameCells : ∀ i, sCaller.heap.size ≤ i → i < sEntered.heap.size →
    ¬ inLocIds i (paramLocsOf frameEnv fn.args.toList) →
    ∀ c, sEntered.heap[i]? = some c → CellPointerFree c

theorem CleanCutEntry.envFresh {fn : Func} {sCaller sEntered : Store} {frameEnv : LocalEnv}
    {resultLocs : List Loc} (hE : CleanCutEntry fn sCaller sEntered frameEnv resultLocs) :
    EnvFresh sCaller.heap.size frameEnv :=
  fun sc hsc p hp => (hE.envInFrame sc hsc p hp).1

theorem onEntry_copyByValue_eq (ctx : ProgramCtx) (hglob : ctx.globals = #[]) (cut : FuncId) (fn : Func)
    (hfn : findFunctionIn? ctx.program.funcs cut = some fn)
    {pers pers' : PersistentState} {body : Stmt} {frameEnv : LocalEnv}
    {targets : List (TargetShape × List GoCore.Expr)} {tenv : LocalEnv} {resultLocs : List Loc}
    {defers : List (GoValue × List GoValue)} {fid : FuncId} {k : Cont} {s s' : Store}
    {saved : SavedInvocation}
    (h : onEntry ctx .copyByValue cut pers
      (.exec body frameEnv (Frame.frame targets tenv resultLocs defers fid :: k)) s = .ok (s', saved, pers')) :
    saved.savedCallerGlobals = [] ∧
    ∃ st, copyCellsInPlace .copyEnvironment { store := s } (paramLocsOf frameEnv fn.args.toList) = .ok st ∧
      s' = st.store := by
  unfold onEntry at h
  have hneqShared : (GlobalPolicy.isolatePerCall != GlobalPolicy.shared) = true := rfl
  have heqCopy : (TransportPolicy.copyByValue == TransportPolicy.copyByValue) = true := rfl
  simp only [BoundaryModel.copyByValue, hneqShared, heqCopy, ↓reduceIte, bind, Except.bind] at h
  have hg : copyCellsInPlace .copyEnvironment { store := s } (globalLocList 0 ctx.globals.size) =
      .ok { store := s } := by
    rw [hglob]; rfl
  simp only [hg, hfn] at h
  cases hp : copyCellsInPlace .copyEnvironment { store := s } (paramLocsOf frameEnv fn.args.toList) with
  | error e => simp [hp] at h
  | ok st =>
      simp only [hp, Except.ok.injEq, Prod.mk.injEq] at h
      rcases h with ⟨rfl, rfl, rfl⟩
      refine ⟨?_, st, rfl, rfl⟩
      simp [snapshotGlobals, hglob, snapshotGlobalsAux]

/-- **Entry isomorphism (`onEntry_establishes_iso`).** After a clean frame
entry and `Boundary.onEntry` under `copyByValue` (global-free), the entered
store (local view) and the post-entry store (boundary view) are related by a
bijection `σ₀ = copyMemo ++ framePairs`: every frame cell is paired with
itself, every caller cell reachable from a parameter is paired with its fresh
deep copy (`copyValue_isomorphic`, threaded through `copyCellsInPlace`).
The frame environment and the pinned result locations are isomorphic to
themselves, caller cells are untouched, and the fresh region above the caller
heap is closed. -/
theorem onEntry_establishes_iso (ctx : ProgramCtx) (hglob : ctx.globals = #[]) {cut : FuncId}
    {fn : Func} (hfn : findFunctionIn? ctx.program.funcs cut = some fn)
    {sCaller sEntered sAfterEntry : Store} {frameEnv : LocalEnv} {resultLocs : List Loc}
    (hE : CleanCutEntry fn sCaller sEntered frameEnv resultLocs)
    {pers pers' : PersistentState} {saved : SavedInvocation}
    {targets : List (TargetShape × List GoCore.Expr)} {tenv : LocalEnv} {kCaller : Cont}
    (hEntry : onEntry ctx .copyByValue cut pers
      (.exec fn.body frameEnv (Frame.frame targets tenv resultLocs [] fn.id :: kCaller)) sEntered =
      .ok (sAfterEntry, saved, pers')) :
    ∃ σ₀, SimMemo sEntered.heap.size sAfterEntry.heap.size σ₀ ∧
      HeapIso σ₀ sEntered.heap sAfterEntry.heap ∧
      EnvIso σ₀ frameEnv frameEnv ∧
      LocListIso σ₀ resultLocs resultLocs ∧
      saved.savedCallerGlobals = [] ∧
      sEntered.heap.size ≤ sAfterEntry.heap.size ∧
      FreshRegionClosed sCaller.heap.size sAfterEntry.heap ∧
      (∀ i, i < sCaller.heap.size → sAfterEntry.heap[i]? = sCaller.heap[i]?) := by
  obtain ⟨hsaved, st, hcp, rfl⟩ := onEntry_copyByValue_eq ctx hglob cut fn hfn hEntry
  have hb0 : sCaller.heap.size ≤ sEntered.heap.size := hE.enteredExtends.size_le
  have hparamsIn : ∀ l ∈ paramLocsOf frameEnv fn.args.toList,
      sCaller.heap.size ≤ (Footprint.locBaseAddr l).id ∧ (Footprint.locBaseAddr l).id < sEntered.heap.size :=
    paramLocsOf_prop (P := fun l => sCaller.heap.size ≤ (Footprint.locBaseAddr l).id ∧
      (Footprint.locBaseAddr l).id < sEntered.heap.size) hE.envInFrame fn.args.toList
  have r := copyCellsInPlace_iso (sE := sEntered.heap.size) hE.callerBounded
    (paramLocsOf frameEnv fn.args.toList) (st := { store := sEntered })
    hE.enteredExtends (MemoWf.nil _ _) (fun _ _ hm => by cases hm) (Nat.le_refl _) (MemoFresh.nil _)
    (FreshRegionClosed.of_size _) hparamsIn hE.paramsNodup
    (fun l hl ty v hget => by
      obtain ⟨ty', v', hget', hbnd⟩ := hE.paramCells l hl
      simp only at hget
      rw [hget'] at hget
      simp only [Option.some.injEq, HeapCell.value.injEq] at hget
      rcases hget with ⟨rfl, rfl⟩
      exact hbnd) hcp
  obtain ⟨_, hw, hg, hszE, hmf, hclE, _, hpres, hcopied⟩ := r
  simp only at hpres hcopied
  let σ₀ := st.memo ++ framePairs sCaller.heap.size (sEntered.heap.size - sCaller.heap.size)
  have hmemFrame : ∀ {a b : Addr}, (a, b) ∈ framePairs sCaller.heap.size (sEntered.heap.size - sCaller.heap.size) ↔
      a = b ∧ sCaller.heap.size ≤ a.id ∧ a.id < sEntered.heap.size := by
    intro a b
    rw [mem_framePairs]
    constructor
    · rintro ⟨h1, h2, h3⟩; exact ⟨h1, h2, by omega⟩
    · rintro ⟨h1, h2, h3⟩; exact ⟨h1, h2, by omega⟩
  have hSim : SimMemo sEntered.heap.size st.store.heap.size σ₀ := by
    refine ⟨?_, ?_, ?_, ?_⟩
    · intro p hp
      rcases List.mem_append.mp hp with hm | hf
      · exact Nat.lt_of_lt_of_le (hw.keys_lt p hm) hb0
      · rcases p with ⟨a, b⟩
        exact (hmemFrame.mp hf).2.2
    · intro p hp
      rcases List.mem_append.mp hp with hm | hf
      · exact hw.vals_lt p hm
      · rcases p with ⟨a, b⟩
        obtain ⟨rfl, _, h3⟩ := hmemFrame.mp hf
        exact Nat.lt_of_lt_of_le h3 hszE
    · simp only [σ₀, List.map_append]
      rw [List.nodup_append]
      refine ⟨hw.keys_nodup, framePairs_fst_nodup _ _, ?_⟩
      intro a ha b hb heq
      subst heq
      rcases List.mem_map.mp ha with ⟨p, hp, rfl⟩
      rcases List.mem_map.mp hb with ⟨⟨x, y⟩, hq, hx⟩
      simp only at hx
      subst hx
      have h1 := hw.keys_lt p hp
      have h2 := (hmemFrame.mp hq).2.1
      omega
    · simp only [σ₀, List.map_append]
      rw [List.nodup_append, framePairs_map_snd]
      refine ⟨hw.vals_nodup, framePairs_fst_nodup _ _, ?_⟩
      intro a ha b hb heq
      subst heq
      rcases List.mem_map.mp ha with ⟨p, hp, rfl⟩
      rcases List.mem_map.mp hb with ⟨⟨x, y⟩, hq, hx⟩
      simp only at hx
      subst hx
      have h1 := hmf p hp
      have h2 := (hmemFrame.mp hq).2.2
      omega
  have hextσ : MemoExtends st.memo σ₀ := memoExtends_append _ _
  have hframeLoc : ∀ l : Loc, sCaller.heap.size ≤ (Footprint.locBaseAddr l).id →
      (Footprint.locBaseAddr l).id < sEntered.heap.size → LocIso σ₀ l l := by
    intro l h1 h2
    refine ⟨Footprint.locBaseAddr l, hSim.lookup_mem ?_, (replaceBaseAddr_self l).symm⟩
    exact List.mem_append_right _ (hmemFrame.mpr ⟨rfl, h1, h2⟩)
  refine ⟨σ₀, hSim, ?_, ?_, ?_, hsaved, hszE, ?_, ?_⟩
  · intro aL aB hmem
    rcases List.mem_append.mp hmem with hm | hf
    · obtain ⟨c₁, c₂, h1, h2, hc⟩ := hg aL aB hm (by simp)
      refine ⟨c₁, c₂, ?_, h2, hc.mono hextσ⟩
      rw [hE.enteredExtends.preserved aL.id (hw.keys_lt _ hm)]
      exact h1
    · obtain ⟨rfl, h1, h2⟩ := hmemFrame.mp hf
      by_cases hp : inLocIds aL.id (paramLocsOf frameEnv fn.args.toList)
      · rcases hp with ⟨l, hl, hid⟩
        obtain ⟨ty, v, hget, _⟩ := hE.paramCells l hl
        obtain ⟨v', hat, hiso, _⟩ := hcopied l hl ty v hget
        rw [hid] at hget hat
        refine ⟨_, _, hget, hat, ?_⟩
        simp only [CellIso]
        exact ⟨by trivial, hiso.mono hextσ⟩
      · have hlt : aL.id < sEntered.heap.size := h2
        obtain ⟨c, hc⟩ : ∃ c, sEntered.heap[aL.id]? = some c :=
          ⟨sEntered.heap[aL.id], Array.getElem?_eq_getElem hlt⟩
        refine ⟨c, c, hc, ?_, cellIso_refl_of_pointerFree (hE.frameCells aL.id h1 h2 hp c hc)⟩
        rw [hpres aL.id h2 hp]
        exact hc
  · exact ListRel.refl_of fun sc hsc =>
      ListRel.refl_of fun p hp => ⟨rfl, hframeLoc p.2 (hE.envInFrame sc hsc p hp).1 (hE.envInFrame sc hsc p hp).2⟩
  · exact ListRel.refl_of fun l hl => hframeLoc l (hE.resultsInFrame l hl).1 (hE.resultsInFrame l hl).2
  · intro i hi _ c hget
    by_cases hlt : i < sEntered.heap.size
    · by_cases hp : inLocIds i (paramLocsOf frameEnv fn.args.toList)
      · rcases hp with ⟨l, hl, hid⟩
        obtain ⟨ty, v, hget0, _⟩ := hE.paramCells l hl
        obtain ⟨v', hat, _, hfr⟩ := hcopied l hl ty v hget0
        rw [hid, hget] at hat
        simp only [Option.some.injEq] at hat
        subst hat
        exact valueFresh_mono hb0 v' hfr
      · rw [hpres i hlt hp] at hget
        exact cellFresh_of_pointerFree _ (hE.frameCells i hi hlt hp c hget)
    · exact cellFresh_mono hb0 (hclE i (Nat.le_of_not_lt hlt) (by simp) c hget)
  · intro i hi
    have hnot : ¬ inLocIds i (paramLocsOf frameEnv fn.args.toList) := by
      rintro ⟨l, hl, hid⟩
      have := (hparamsIn l hl).1
      omega
    rw [hpres i (Nat.lt_of_lt_of_le hi hb0) hnot]
    exact hE.enteredExtends.preserved i hi

/-! ## Return bridge -/

theorem onReturn_copyByValue_eq (ctx : ProgramCtx) {pers pers' : PersistentState}
    {saved : SavedInvocation} {resultLocs : List Loc} {s s' : Store}
    (hsaved : saved.savedCallerGlobals = [])
    (h : onReturn ctx .copyByValue pers saved resultLocs s = .ok (s', pers')) :
    ∃ st, copyCellsInPlace .copyEnvironment { store := s } resultLocs = .ok st ∧ s' = st.store := by
  unfold onReturn at h
  have heqCopy : (TransportPolicy.copyByValue == TransportPolicy.copyByValue) = true := rfl
  simp only [BoundaryModel.copyByValue, heqCopy, ↓reduceIte, bind, Except.bind] at h
  have hr : restoreGlobals saved.savedCallerGlobals s = .ok s := by
    rw [hsaved]; rfl
  simp only [hr] at h
  cases hc : copyCellsInPlace .copyEnvironment { store := s } resultLocs with
  | error e => simp [hc] at h
  | ok st =>
      simp only [hc, Except.ok.injEq, Prod.mk.injEq] at h
      exact ⟨st, rfl, h.1.symm⟩

/-- Deep copy is the identity on pointer-free values (no cell is read, allocated
or memoized). -/
theorem copy_pointerFree (cl : ClosurePolicy) : ∀ fuel : Nat,
    (∀ st v v' st', IsPointerFree v → copyValue fuel cl st v = .ok (v', st') → v' = v ∧ st' = st) ∧
    (∀ st vs vs' st', (∀ v ∈ vs, IsPointerFree v) →
      copyValueList fuel cl st vs = .ok (vs', st') → vs' = vs ∧ st' = st) ∧
    (∀ st fs fs' st', (∀ p ∈ fs, IsPointerFree p.2) →
      copyStructFields fuel cl st fs = .ok (fs', st') → fs' = fs ∧ st' = st) := by
  intro fuel
  induction fuel with
  | zero =>
      have hVal : ∀ st v v' st', IsPointerFree v → copyValue 0 cl st v = .ok (v', st') →
          v' = v ∧ st' = st := by
        intro st v v' st' _ h
        simp [copyValue] at h
      refine ⟨hVal, ?_, ?_⟩
      · intro st vs
        cases vs with
        | nil =>
            intro vs' st' _ h
            simp only [copyValueList, Except.ok.injEq, Prod.mk.injEq] at h
            exact ⟨h.1.symm, h.2.symm⟩
        | cons v rest =>
            intro vs' st' _ h
            simp [copyValueList, copyValue, bind, Except.bind] at h
      · intro st fs
        cases fs with
        | nil =>
            intro fs' st' _ h
            simp only [copyStructFields, Except.ok.injEq, Prod.mk.injEq] at h
            exact ⟨h.1.symm, h.2.symm⟩
        | cons p rest =>
            rcases p with ⟨name, v⟩
            intro fs' st' _ h
            simp [copyStructFields, copyValue, bind, Except.bind] at h
  | succ n ih =>
      obtain ⟨ihV, ihL, ihF⟩ := ih
      have hVal : ∀ st v v' st', IsPointerFree v → copyValue (n + 1) cl st v = .ok (v', st') →
          v' = v ∧ st' = st := by
        intro st v v' st' hpf h
        cases v with
        | unit | bool _ | int _ _ | float _ _ | string _ | nil | syncData _ =>
            simp only [copyValue, Except.ok.injEq, Prod.mk.injEq] at h
            exact ⟨h.1.symm, h.2.symm⟩
        | addr _ | funcVal _ _ => simp [IsPointerFree] at hpf
        | interface dyn inner =>
            simp only [IsPointerFree] at hpf
            simp only [copyValue, bind, Except.bind] at h
            cases hc : copyValue n cl st inner with
            | error e => simp [hc] at h
            | ok pr =>
                rcases pr with ⟨i', st1⟩
                simp only [hc, Except.ok.injEq, Prod.mk.injEq] at h
                obtain ⟨rfl, rfl⟩ := ihV st inner i' st1 hpf hc
                exact ⟨h.1.symm, h.2.symm⟩
        | struct tid fields =>
            simp only [IsPointerFree] at hpf
            simp only [copyValue, bind, Except.bind] at h
            cases hc : copyStructFields n cl st fields.toList with
            | error e => simp [hc] at h
            | ok pr =>
                rcases pr with ⟨fs', st1⟩
                simp only [hc, Except.ok.injEq, Prod.mk.injEq] at h
                obtain ⟨rfl, rfl⟩ := ihF st fields.toList fs' st1 hpf hc
                rcases h with ⟨rfl, rfl⟩
                simp
        | array es =>
            simp only [IsPointerFree] at hpf
            simp only [copyValue, bind, Except.bind] at h
            cases hc : copyValueList n cl st es.toList with
            | error e => simp [hc] at h
            | ok pr =>
                rcases pr with ⟨es', st1⟩
                simp only [hc, Except.ok.injEq, Prod.mk.injEq] at h
                obtain ⟨rfl, rfl⟩ := ihL st es.toList es' st1 hpf hc
                rcases h with ⟨rfl, rfl⟩
                simp
        | slice sv =>
            simp only [IsPointerFree] at hpf
            simp only [copyValue, hpf, Except.ok.injEq, Prod.mk.injEq] at h
            exact ⟨h.1.symm, h.2.symm⟩
        | map mv =>
            simp only [IsPointerFree] at hpf
            simp only [copyValue, hpf, Except.ok.injEq, Prod.mk.injEq] at h
            exact ⟨h.1.symm, h.2.symm⟩
        | chan cv => simp [copyValue] at h
      have hList : ∀ st vs vs' st', (∀ v ∈ vs, IsPointerFree v) →
          copyValueList (n + 1) cl st vs = .ok (vs', st') → vs' = vs ∧ st' = st := by
        intro st vs
        induction vs generalizing st with
        | nil =>
            intro vs' st' _ h
            simp only [copyValueList, Except.ok.injEq, Prod.mk.injEq] at h
            exact ⟨h.1.symm, h.2.symm⟩
        | cons v rest ihr =>
            intro vs' st' hpf h
            simp only [copyValueList, bind, Except.bind] at h
            cases hc : copyValue (n + 1) cl st v with
            | error e => simp [hc] at h
            | ok pr =>
                rcases pr with ⟨v1, st1⟩
                obtain ⟨e1, e2⟩ := hVal st v v1 st1 (hpf v (List.mem_cons_self ..)) hc
                subst v1; subst st1
                simp only [hc] at h
                cases hr : copyValueList (n + 1) cl st rest with
                | error e => simp [hr] at h
                | ok pr2 =>
                    rcases pr2 with ⟨r', st2⟩
                    simp only [hr, Except.ok.injEq, Prod.mk.injEq] at h
                    obtain ⟨rfl, rfl⟩ := ihr st r' st2 (fun x hx => hpf x (List.mem_cons_of_mem _ hx)) hr
                    exact ⟨h.1.symm, h.2.symm⟩
      have hFields : ∀ st fs fs' st', (∀ p ∈ fs, IsPointerFree p.2) →
          copyStructFields (n + 1) cl st fs = .ok (fs', st') → fs' = fs ∧ st' = st := by
        intro st fs
        induction fs generalizing st with
        | nil =>
            intro fs' st' _ h
            simp only [copyStructFields, Except.ok.injEq, Prod.mk.injEq] at h
            exact ⟨h.1.symm, h.2.symm⟩
        | cons p rest ihr =>
            rcases p with ⟨name, v⟩
            intro fs' st' hpf h
            simp only [copyStructFields, bind, Except.bind] at h
            cases hc : copyValue (n + 1) cl st v with
            | error e => simp [hc] at h
            | ok pr =>
                rcases pr with ⟨v1, st1⟩
                obtain ⟨e1, e2⟩ := hVal st v v1 st1 (hpf (name, v) (List.mem_cons_self ..)) hc
                subst v1; subst st1
                simp only [hc] at h
                cases hr : copyStructFields (n + 1) cl st rest with
                | error e => simp [hr] at h
                | ok pr2 =>
                    rcases pr2 with ⟨r', st2⟩
                    simp only [hr, Except.ok.injEq, Prod.mk.injEq] at h
                    obtain ⟨rfl, rfl⟩ := ihr st r' st2 (fun x hx => hpf x (List.mem_cons_of_mem _ hx)) hr
                    exact ⟨h.1.symm, h.2.symm⟩
      exact ⟨hVal, hList, hFields⟩

theorem updateCell_same {s s' : Store} {a : Addr} {c : HeapCell} (hget : s.heap[a.id]? = some c)
    (hup : s.updateCell a (fun _ => .ok c) = .ok s') : s' = s := by
  unfold Store.updateCell at hup
  split at hup
  · rename_i hlt
    simp only [bind, Except.bind, pure, Except.pure, Except.ok.injEq] at hup
    subst hup
    have hc : s.heap[a.id] = c := by
      rw [Array.getElem?_eq_getElem hlt] at hget
      exact Option.some.inj hget
    rw [← hc, Array.set_getElem_self]
  · simp at hup

theorem loadBinding_cell {ctx : ProgramCtx} {s : Store} {loc : Loc} {v : GoValue} {t : AccessTrace}
    (h : Mem.loadBinding ctx s loc = .ok (v, t)) :
    ∃ a ty, loc = .base a ∧ s.heap[a.id]? = some (.value ty v) := by
  unfold Mem.loadBinding at h
  cases hr : loadRoot ctx s loc with
  | error e => simp [hr, bind, Except.bind] at h
  | ok v0 =>
      simp only [hr, bind, Except.bind, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at h
      rcases h with ⟨rfl, _⟩
      cases loc with
      | base a =>
          refine ⟨a, ?_⟩
          simp only [loadRoot, loadLoc] at hr
          rw [heap_lookup_base] at hr
          cases hc : s.heap[a.id]? with
          | none => simp [hc, stuck, throw, throwThe, MonadExceptOf.throw] at hr
          | some c =>
              cases c with
              | value ty v' =>
                  simp only [hc, pure, Except.pure, Except.ok.injEq] at hr
                  exact ⟨ty, rfl, by rw [hr]⟩
              | _ => simp [hc, stuck, throw, throwThe, MonadExceptOf.throw] at hr
      | field _ _ _ | index _ _ => simp [loadRoot, throw, throwThe, MonadExceptOf.throw] at hr

theorem loadBinding_of_cell (ctx : ProgramCtx) {s : Store} {a : Addr} {ty : Ty} {v : GoValue}
    (hget : s.heap[a.id]? = some (.value ty v)) :
    Mem.loadBinding ctx s (.base a) = .ok (v, [.access .read (.data (Loc.base a).canon)]) := by
  simp [Mem.loadBinding, loadRoot, loadLoc, heap_lookup_base, hget, bind, Except.bind, pure, Except.pure]

theorem loadResults_cells {ctx : ProgramCtx} {s : Store} :
    ∀ {locs : List Loc} {vs : List GoValue} {tr : AccessTrace},
      loadResults ctx s locs = .ok (vs, tr) →
      ∀ loc ∈ locs, ∃ a ty v, loc = .base a ∧ s.heap[a.id]? = some (.value ty v)
  | [], _, _, _, _, hl => by cases hl
  | loc :: rest, vs, tr, h, l, hl => by
      unfold loadResults at h
      cases hb : Mem.loadBinding ctx s loc with
      | error e => simp [hb, bind, Except.bind] at h
      | ok pr =>
          rcases pr with ⟨v, t⟩
          cases hr : loadResults ctx s rest with
          | error e => simp [hb, hr, bind, Except.bind] at h
          | ok pr2 =>
              rcases pr2 with ⟨vs', ts⟩
              rcases List.mem_cons.mp hl with rfl | hmem
              · obtain ⟨a, ty, rfl, hget⟩ := loadBinding_cell hb
                exact ⟨a, ty, v, rfl, hget⟩
              · exact loadResults_cells hr l hmem

theorem loadResults_ok_of_cells (ctx : ProgramCtx) {s : Store} :
    ∀ {locs : List Loc}, (∀ loc ∈ locs, ∃ a ty v, loc = .base a ∧ s.heap[a.id]? = some (.value ty v)) →
      ∃ vs tr, loadResults ctx s locs = .ok (vs, tr)
  | [], _ => ⟨[], [], rfl⟩
  | loc :: rest, h => by
      obtain ⟨a, ty, v, rfl, hget⟩ := h loc (List.mem_cons_self ..)
      obtain ⟨vs, tr, hr⟩ := loadResults_ok_of_cells ctx (fun l hl => h l (List.mem_cons_of_mem _ hl))
      refine ⟨v :: vs, [.access .read (.data (Loc.base a).canon)] ++ tr, ?_⟩
      simp [loadResults, loadBinding_of_cell ctx hget, hr, bind, Except.bind, pure, Except.pure]

theorem loadResults_mem_cells {ctx : ProgramCtx} {s : Store} :
    ∀ {locs : List Loc} {vs : List GoValue} {tr : AccessTrace},
      loadResults ctx s locs = .ok (vs, tr) →
      ∀ v ∈ vs, ∃ loc ∈ locs, ∃ ty, s.heap[(Footprint.locBaseAddr loc).id]? = some (.value ty v)
  | [], vs, tr, h, v, hv => by
      simp only [loadResults, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at h
      rcases h with ⟨rfl, _⟩
      cases hv
  | loc :: rest, vs, tr, h, w, hw => by
      unfold loadResults at h
      cases hb : Mem.loadBinding ctx s loc with
      | error e => simp [hb, bind, Except.bind] at h
      | ok pr =>
          rcases pr with ⟨v, t⟩
          cases hr : loadResults ctx s rest with
          | error e => simp [hb, hr, bind, Except.bind] at h
          | ok pr2 =>
              rcases pr2 with ⟨vs', ts⟩
              simp only [hb, hr, bind, Except.bind, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at h
              rcases h with ⟨rfl, _⟩
              rcases List.mem_cons.mp hw with rfl | hmem
              · obtain ⟨a, ty, rfl, hget⟩ := loadBinding_cell hb
                exact ⟨.base a, List.mem_cons_self .., ty, hget⟩
              · obtain ⟨l, hl, ty, hget⟩ := loadResults_mem_cells hr w hmem
                exact ⟨l, List.mem_cons_of_mem _ hl, ty, hget⟩

/-- Copying result cells whose values are pointer-free leaves the store unchanged. -/
theorem copyCellsInPlace_pointerFree (ctx : ProgramCtx) (s : Store) :
    ∀ (locs : List Loc) (vs : List GoValue) (tr : AccessTrace) (st st' : CopyState),
      st.store = s → loadResults ctx s locs = .ok (vs, tr) → (∀ v ∈ vs, IsPointerFree v) →
      copyCellsInPlace .copyEnvironment st locs = .ok st' → st'.store = s
  | [], vs, tr, st, st', hs, _, _, h => by
      simp only [copyCellsInPlace, Except.ok.injEq] at h
      subst h
      exact hs
  | loc :: rest, vs, tr, st, st', hs, hl, hpf, h => by
      unfold loadResults at hl
      cases hb : Mem.loadBinding ctx s loc with
      | error e => simp [hb, bind, Except.bind] at hl
      | ok pr =>
          rcases pr with ⟨v, t⟩
          cases hr : loadResults ctx s rest with
          | error e => simp [hb, hr, bind, Except.bind] at hl
          | ok pr2 =>
              rcases pr2 with ⟨vs', ts⟩
              simp only [hb, hr, bind, Except.bind, pure, Except.pure, Except.ok.injEq,
                Prod.mk.injEq] at hl
              rcases hl with ⟨rfl, _⟩
              obtain ⟨a, ty, rfl, hget⟩ := loadBinding_cell hb
              have hvpf := hpf v (List.mem_cons_self ..)
              unfold copyCellsInPlace at h
              cases h1 : copyCellInPlace .copyEnvironment st (.base a) with
              | error e => simp [h1, bind, Except.bind] at h
              | ok st1 =>
                  simp only [h1, bind, Except.bind] at h
                  have hst1 : st1.store = s := by
                    unfold copyCellInPlace at h1
                    dsimp only at h1
                    have hget' : st.store.heap[(Footprint.locBaseAddr (Loc.base a)).id]? =
                        some (.value ty v) := by
                      rw [hs]; exact hget
                    rw [heap_lookup_base, hget'] at h1
                    dsimp only at h1
                    cases hcv : copyValue (copyFuel st.store) .copyEnvironment st v with
                    | error e => simp [hcv, bind, Except.bind] at h1
                    | ok pr =>
                        rcases pr with ⟨v', st2⟩
                        obtain ⟨e1, e2⟩ := (copy_pointerFree .copyEnvironment _).1 st v v' st2 hvpf hcv
                        subst v'; subst st2
                        simp only [hcv, bind, Except.bind] at h1
                        cases hup : st.store.updateCell (Footprint.locBaseAddr (Loc.base a))
                            (fun _ => .ok (.value ty v)) with
                        | error e => simp [hup] at h1
                        | ok s'' =>
                            simp only [hup, Except.ok.injEq] at h1
                            subst h1
                            rw [updateCell_same hget' hup]
                            exact hs
                  exact copyCellsInPlace_pointerFree ctx s rest vs' ts st1 st' hst1 hr
                    (fun x hx => hpf x (List.mem_cons_of_mem _ hx)) h

theorem copyCellInPlace_value_at {cl : ClosurePolicy} {st st' : CopyState} {loc : Loc} {ty : Ty}
    {v : GoValue} (hget : st.store.heap[(Footprint.locBaseAddr loc).id]? = some (.value ty v))
    (h : copyCellInPlace cl st loc = .ok st') :
    ∃ v', st'.store.heap[(Footprint.locBaseAddr loc).id]? = some (.value ty v') := by
  unfold copyCellInPlace at h
  dsimp only at h
  rw [heap_lookup_base, hget] at h
  dsimp only at h
  cases hcv : copyValue (copyFuel st.store) cl st v with
  | error e => simp [hcv, bind, Except.bind] at h
  | ok pr =>
      rcases pr with ⟨v', st2⟩
      simp only [hcv, bind, Except.bind] at h
      cases hup : st2.store.updateCell (Footprint.locBaseAddr loc) (fun _ => .ok (.value ty v')) with
      | error e => simp [hup] at h
      | ok s'' =>
          simp only [hup, Except.ok.injEq] at h
          subst h
          exact ⟨v', (updateCell_const_spec' hup).2.1⟩

/-- Copying cells in place keeps every pre-existing value cell a value cell. -/
theorem copyCellsInPlace_keeps_values {baseSize : Nat} (locs : List Loc) :
    ∀ {st st' : CopyState},
      baseSize ≤ st.store.heap.size → MemoFresh baseSize st.memo →
      FreshRegionClosed baseSize st.store.heap →
      (∀ loc ∈ locs, (Footprint.locBaseAddr loc).id < baseSize) →
      copyCellsInPlace .copyEnvironment st locs = .ok st' →
      ∀ i, i < baseSize → (∃ ty v, st.store.heap[i]? = some (.value ty v)) →
        ∃ ty v, st'.store.heap[i]? = some (.value ty v) := by
  induction locs with
  | nil =>
      intro st st' _ _ _ _ h i _ hv
      simp only [copyCellsInPlace, Except.ok.injEq] at h
      subst h
      exact hv
  | cons loc rest ih =>
      intro st st' hsize hm hcl hall h i hi hv
      unfold copyCellsInPlace at h
      cases h1 : copyCellInPlace .copyEnvironment st loc with
      | error e => simp [h1, bind, Except.bind] at h
      | ok st1 =>
          simp only [h1, bind, Except.bind] at h
          have hlocLt := hall loc (List.mem_cons_self ..)
          have r1 := copyCellInPlace_sound hsize hm hcl hlocLt h1
          refine ih (Nat.le_trans hsize r1.1) r1.2.1 r1.2.2.1
            (fun l hl => hall l (List.mem_cons_of_mem _ hl)) h i hi ?_
          by_cases heq : i = (Footprint.locBaseAddr loc).id
          · subst heq
            obtain ⟨ty, v, hget⟩ := hv
            obtain ⟨v', hv'⟩ := copyCellInPlace_value_at hget h1
            exact ⟨ty, v', hv'⟩
          · rw [r1.2.2.2.1 i hi heq]
            exact hv

theorem valueListIso_eq_of_pointerFree {σ : List (Addr × Addr)} :
    ∀ {xs ys : List GoValue}, ValueListIso σ xs ys → (∀ x ∈ xs, IsPointerFree x) → ys = xs
  | [], [], _, _ => rfl
  | [], _ :: _, h, _ => absurd (valueListIso_iff.mp h) ListRel.nil_cons
  | _ :: _, [], h, _ => absurd (valueListIso_iff.mp h) ListRel.cons_nil
  | x :: xs, y :: ys, h, hpf => by
      rcases ListRel.cons_iff.mp (valueListIso_iff.mp h) with ⟨hxy, hr⟩
      rw [← valueIso_eq_of_pointerFree (hpf x (List.mem_cons_self ..)) hxy,
        valueListIso_eq_of_pointerFree hr (fun z hz => hpf z (List.mem_cons_of_mem _ hz))]

/-- **Return bridge (`onReturn_preserves_results`).** Global-free
`Boundary.onReturn` under `copyByValue` keeps every result cell loadable, and
every returned value's reachable heap graph lies in fresh cells (Layer-1
isolation via `onReturn_copyByValue_sound`); when the results are pointer-free,
the post-return results are *exactly* the pre-return ones. -/
theorem onReturn_preserves_results (ctx : ProgramCtx) {pers pers' : PersistentState}
    {saved : SavedInvocation} {resultLocs : List Loc} {sBBody sBFinal : Store}
    {resB : List GoValue} {trB : AccessTrace}
    (hsaved : saved.savedCallerGlobals = [])
    (hresLt : ∀ loc ∈ resultLocs, (Footprint.locBaseAddr loc).id < sBBody.heap.size)
    (hResB : loadResults ctx sBBody resultLocs = .ok (resB, trB))
    (hRet : onReturn ctx .copyByValue pers saved resultLocs sBBody = .ok (sBFinal, pers')) :
    (∃ resF trF, loadResults ctx sBFinal resultLocs = .ok (resF, trF) ∧
      ∀ v ∈ resF, ∀ dst, ValueReachable sBFinal.heap v dst → sBBody.heap.size ≤ dst.id) ∧
    ((∀ v ∈ resB, IsPointerFree v) → loadResults ctx sBFinal resultLocs = .ok (resB, trB)) := by
  have hsound := onReturn_copyByValue_sound ctx pers pers' saved resultLocs sBBody sBFinal
    (by rw [hsaved]; trivial) hresLt hRet
  obtain ⟨st, hcp, rfl⟩ := onReturn_copyByValue_eq ctx hsaved hRet
  refine ⟨?_, fun hpf => ?_⟩
  · have hcellsB := loadResults_cells hResB
    have hkeep := copyCellsInPlace_keeps_values (baseSize := sBBody.heap.size) resultLocs
      (st := { store := sBBody }) (Nat.le_refl _) (MemoFresh.nil _) (FreshRegionClosed.of_size _)
      hresLt hcp
    have hcellsF : ∀ loc ∈ resultLocs, ∃ a ty v, loc = .base a ∧
        st.store.heap[a.id]? = some (.value ty v) := by
      intro loc hl
      obtain ⟨a, ty, v, rfl, hget⟩ := hcellsB loc hl
      obtain ⟨ty', v', hget'⟩ := hkeep a.id (hresLt _ hl) ⟨ty, v, hget⟩
      exact ⟨a, ty', v', rfl, hget'⟩
    obtain ⟨resF, trF, hResF⟩ := loadResults_ok_of_cells ctx hcellsF
    refine ⟨resF, trF, hResF, ?_⟩
    intro v hv dst hreach
    obtain ⟨loc, hl, ty, hget⟩ := loadResults_mem_cells hResF v hv
    exact hsound.2.2.2.2 loc hl ty v hget dst hreach
  · have hst := copyCellsInPlace_pointerFree ctx sBBody resultLocs resB trB { store := sBBody } st rfl
      hResB hpf hcp
    rw [hst]
    exact hResB

/-! ## Layer 3B landmark: stateless cut preservation -/

/-- **Stateless Cut Preservation (Layer 3B landmark).**
For a global-free sequential program and a cut `fn`, start from a clean frame
entry (`CleanCutEntry`) and the boundary's `copyByValue` entry. Suppose the
local (in-process) body runs `n` steps inside the cut without mutating any
caller heap cell (the stateless admissibility premise `hStateless`) and loads
its results `resL`. Then the boundary (remote, copy-by-value) execution:
1. runs the body in exactly the same `n` steps with the same choice stream
   (`stepFnIter` and a framed `CutExec` at `sCaller.heap.size`), ending in a
   configuration isomorphic to the local exit (`CutConfigIso`, matching exit
   shape) under a bijection `σBody` (`SimMemo` + `HeapIso`);
2. loads results `resB` at cut exit with `ValueListIso σBody resL resB`;
3. agrees with the local run, and with the original caller store, on every
   caller heap cell, both at cut exit and after `Boundary.onReturn`;
4. after `Boundary.onReturn` (copy-by-value), the returned values load
   successfully and their whole reachable heap graph lies in fresh cells,
   disjoint from every pre-return cell. -/
theorem stateless_cut_preservation (ctx : ProgramCtx) (hprog : SeqProgram ctx)
    (hglob : ctx.globals = #[]) {cut : FuncId} {fn : Func}
    (hfn : findFunctionIn? ctx.program.funcs cut = some fn)
    {sCaller sEntered sAfterEntry sLBody : Store} {frameEnv : LocalEnv} {resultLocs : List Loc}
    {targets : List (TargetShape × List GoCore.Expr)} {tenv : LocalEnv} {kCaller : Cont}
    {pers pers' : PersistentState} {saved : SavedInvocation}
    {n : Nat} {ch chExit : Choices} {cLExit : Config} {resL : List GoValue} {trL : AccessTrace}
    (hE : CleanCutEntry fn sCaller sEntered frameEnv resultLocs)
    (hEntry : onEntry ctx .copyByValue cut pers
      (.exec fn.body frameEnv (Frame.frame targets tenv resultLocs [] fn.id :: kCaller)) sEntered =
      .ok (sAfterEntry, saved, pers'))
    (hLocal : CutExec ctx 0 (Frame.frame targets tenv resultLocs [] fn.id :: kCaller) n
      sEntered (.exec fn.body frameEnv (Frame.frame targets tenv resultLocs [] fn.id :: kCaller)) ch
      sLBody cLExit chExit)
    (hStateless : HeapExtends sCaller.heap.size sCaller.heap sLBody.heap)
    (hResL : loadResults ctx sLBody resultLocs = .ok (resL, trL)) :
    ∃ cBExit sBBody σBody resB trB,
      stepFnIter ctx n sAfterEntry
        (.exec fn.body frameEnv (Frame.frame targets tenv resultLocs [] fn.id :: kCaller)) ch =
        .ok (cBExit, sBBody, chExit) ∧
      CutExec ctx sCaller.heap.size (Frame.frame targets tenv resultLocs [] fn.id :: kCaller) n
        sAfterEntry (.exec fn.body frameEnv (Frame.frame targets tenv resultLocs [] fn.id :: kCaller)) ch
        sBBody cBExit chExit ∧
      SimMemo sLBody.heap.size sBBody.heap.size σBody ∧
      HeapIso σBody sLBody.heap sBBody.heap ∧
      CutConfigIso σBody (Frame.frame targets tenv resultLocs [] fn.id :: kCaller)
        (Frame.frame targets tenv resultLocs [] fn.id :: kCaller) cLExit cBExit ∧
      loadResults ctx sBBody resultLocs = .ok (resB, trB) ∧
      ValueListIso σBody resL resB ∧
      (∀ i, i < sCaller.heap.size → sBBody.heap[i]? = sLBody.heap[i]?) ∧
      ∀ sBFinal pers'', onReturn ctx .copyByValue pers' saved resultLocs sBBody = .ok (sBFinal, pers'') →
        (∀ i, i < sCaller.heap.size →
          sBFinal.heap[i]? = sLBody.heap[i]? ∧ sLBody.heap[i]? = sCaller.heap[i]?) ∧
        ∃ resF trF, loadResults ctx sBFinal resultLocs = .ok (resF, trF) ∧
          ∀ v ∈ resF, ∀ dst, ValueReachable sBFinal.heap v dst → sBBody.heap.size ≤ dst.id := by
  obtain ⟨σ₀, hm₀, hh₀, henv₀, hres₀, hsaved, hszA, hclA, hcallerA⟩ :=
    onEntry_establishes_iso ctx hglob hfn hE hEntry
  have hb0 : sCaller.heap.size ≤ sEntered.heap.size := hE.enteredExtends.size_le
  have hbody : IsSeqStmt fn.body := hprog.funcsSeq fn (findFunctionIn?_mem hfn)
  have hiso₀ : CutConfigIso σ₀ (Frame.frame targets tenv resultLocs [] fn.id :: kCaller)
      (Frame.frame targets tenv resultLocs [] fn.id :: kCaller)
      (.exec fn.body frameEnv (Frame.frame targets tenv resultLocs [] fn.id :: kCaller))
      (.exec fn.body frameEnv (Frame.frame targets tenv resultLocs [] fn.id :: kCaller)) :=
    ⟨rfl, henv₀, [], [], rfl, rfl, InnerContIso.nil σ₀⟩
  have hseqB : SeqCutConfig sCaller.heap.size (Frame.frame targets tenv resultLocs [] fn.id :: kCaller)
      (.exec fn.body frameEnv (Frame.frame targets tenv resultLocs [] fn.id :: kCaller)) :=
    ⟨hbody, hE.envFresh, [], rfl, ⟨(fun _ hf => by simp at hf), trivial⟩⟩
  obtain ⟨cBExit, sBBody, σBody, hIter, hExecB, hext, hmB, hhB, hisoB⟩ :=
    cutExec_sim_boundary ctx (Frame.frame targets tenv resultLocs [] fn.id :: kCaller)
      (Frame.frame targets tenv resultLocs [] fn.id :: kCaller) hprog trivial trivial rfl hLocal hm₀ hh₀ hiso₀
      (Nat.le_trans hb0 hszA) hclA (Or.inl hseqB)
  have hfrB := cutExec_frame ctx (Frame.frame targets tenv resultLocs [] fn.id :: kCaller) hprog trivial
    (Nat.le_trans hb0 hszA) hclA hExecB
  have hresBody : LocListIso σBody resultLocs resultLocs := hres₀.mono hext
  obtain ⟨resB, trB, hResB, hvs⟩ :=
    loadResults_iso ctx sLBody sBBody hhB resultLocs resultLocs resL trL hresBody hResL
  have hcallerB : ∀ i, i < sCaller.heap.size → sBBody.heap[i]? = sCaller.heap[i]? := by
    intro i hi
    rw [hfrB.1.preserved i hi]
    exact hcallerA i hi
  have hszB : sCaller.heap.size ≤ sBBody.heap.size :=
    Nat.le_trans (Nat.le_trans hb0 hszA) hfrB.1.size_le
  refine ⟨cBExit, sBBody, σBody, resB, trB, hIter, hExecB, hmB, hhB, hisoB, hResB, hvs, ?_, ?_⟩
  · intro i hi
    rw [hcallerB i hi, hStateless.preserved i hi]
  · intro sBFinal pers'' hRet
    have hresLt : ∀ loc ∈ resultLocs, (Footprint.locBaseAddr loc).id < sBBody.heap.size := fun loc hl =>
      Nat.lt_of_lt_of_le (hE.resultsInFrame loc hl).2 (Nat.le_trans hszA hfrB.1.size_le)
    have hsound := onReturn_copyByValue_sound ctx pers' pers'' saved resultLocs sBBody sBFinal
      (by rw [hsaved]; trivial) hresLt hRet
    refine ⟨fun i hi => ⟨?_, hStateless.preserved i hi⟩, ?_⟩
    · have hnotRes : ¬ inLocIds i resultLocs := by
        rintro ⟨l, hl, hid⟩
        have := (hE.resultsInFrame l hl).1
        omega
      have hnotG : ¬ inSavedGlobals i saved.savedCallerGlobals := by
        rw [hsaved]
        rintro ⟨c, hc⟩
        cases hc
      rw [hsound.2.2.2.1 i (Nat.lt_of_lt_of_le hi hszB) hnotG hnotRes, hcallerB i hi,
        hStateless.preserved i hi]
    · exact (onReturn_preserves_results ctx hsaved hresLt hResB hRet).1

/-- **Stateless Cut Preservation — exact equality for pure value returns.**
Under the hypotheses of `stateless_cut_preservation`, when every local result
is pointer-free (`int`, `bool`, `string`, a `Point`-like struct of scalars,
…), the boundary run returns *exactly* the local results after
`Boundary.onReturn`, and the caller heap is exactly the original one. -/
theorem stateless_cut_preservation_eq (ctx : ProgramCtx) (hprog : SeqProgram ctx)
    (hglob : ctx.globals = #[]) {cut : FuncId} {fn : Func}
    (hfn : findFunctionIn? ctx.program.funcs cut = some fn)
    {sCaller sEntered sAfterEntry sLBody : Store} {frameEnv : LocalEnv} {resultLocs : List Loc}
    {targets : List (TargetShape × List GoCore.Expr)} {tenv : LocalEnv} {kCaller : Cont}
    {pers pers' : PersistentState} {saved : SavedInvocation}
    {n : Nat} {ch chExit : Choices} {cLExit : Config} {resL : List GoValue} {trL : AccessTrace}
    (hE : CleanCutEntry fn sCaller sEntered frameEnv resultLocs)
    (hEntry : onEntry ctx .copyByValue cut pers
      (.exec fn.body frameEnv (Frame.frame targets tenv resultLocs [] fn.id :: kCaller)) sEntered =
      .ok (sAfterEntry, saved, pers'))
    (hLocal : CutExec ctx 0 (Frame.frame targets tenv resultLocs [] fn.id :: kCaller) n
      sEntered (.exec fn.body frameEnv (Frame.frame targets tenv resultLocs [] fn.id :: kCaller)) ch
      sLBody cLExit chExit)
    (hStateless : HeapExtends sCaller.heap.size sCaller.heap sLBody.heap)
    (hResL : loadResults ctx sLBody resultLocs = .ok (resL, trL))
    (hpf : ∀ v ∈ resL, IsPointerFree v) :
    ∃ cBExit sBBody,
      stepFnIter ctx n sAfterEntry
        (.exec fn.body frameEnv (Frame.frame targets tenv resultLocs [] fn.id :: kCaller)) ch =
        .ok (cBExit, sBBody, chExit) ∧
      CutExec ctx sCaller.heap.size (Frame.frame targets tenv resultLocs [] fn.id :: kCaller) n
        sAfterEntry (.exec fn.body frameEnv (Frame.frame targets tenv resultLocs [] fn.id :: kCaller)) ch
        sBBody cBExit chExit ∧
      ∀ sBFinal pers'', onReturn ctx .copyByValue pers' saved resultLocs sBBody = .ok (sBFinal, pers'') →
        (∃ trF, loadResults ctx sBFinal resultLocs = .ok (resL, trF)) ∧
        (∀ i, i < sCaller.heap.size → sBFinal.heap[i]? = sCaller.heap[i]?) := by
  obtain ⟨cBExit, sBBody, σBody, resB, trB, hIter, hExecB, _, _, _, hResB, hvs, _, hRet⟩ :=
    stateless_cut_preservation ctx hprog hglob hfn hE hEntry hLocal hStateless hResL
  have hsaved := (onEntry_copyByValue_eq ctx hglob cut fn hfn hEntry).1
  have hresEq : resB = resL := valueListIso_eq_of_pointerFree hvs hpf
  subst hresEq
  refine ⟨cBExit, sBBody, hIter, hExecB, ?_⟩
  intro sBFinal pers'' hR
  have hcaller := (hRet sBFinal pers'' hR).1
  refine ⟨⟨trB, ?_⟩, fun i hi => (hcaller i hi).1.trans (hcaller i hi).2⟩
  have hresLt : ∀ loc ∈ resultLocs, (Footprint.locBaseAddr loc).id < sBBody.heap.size := by
    intro loc hl
    obtain ⟨a, ty, v, rfl, hget⟩ := loadResults_cells hResB loc hl
    exact (Array.getElem?_eq_some_iff.mp hget).1
  exact (onReturn_preserves_results ctx hsaved hresLt hResB hR).2 hpf

end Monolift.CutPreservation

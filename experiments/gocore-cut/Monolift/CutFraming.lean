import Monolift.CutFragment

namespace Monolift.CutFraming

open GoLean GoLean.GoCore GoLean.GoCore.Machine
open Monolift.Boundary Monolift.BoundaryProofs Monolift.CutFragment

/-!
Layer 2 (Cut Body Framing) — Part 2:
Proves directly over GoCore's real executable `stepFn`
(zero `sorry`, zero custom axioms):

1. `stepFn_cut_frame`: any single GoCore step inside a global-free sequential
   cut (`SeqCutConfig`) preserves every caller heap cell `< baseSize`, keeps
   the fresh region `[baseSize, s'.heap.size)` closed, and either stays inside
   `SeqCutConfig` or reaches `AtCutExit kOuter`.
2. `cutExec_frame`: lifts single-step framing to arbitrary `n`-step
   executions inside the cut body.
3. `onEntry_then_body_frame`: connects Layer 1 (`Boundary.onEntry` under
   `copyByValue`) directly into Layer 2 (`cutExec_frame`), showing that
   entering a sequential global-free cut under `copyByValue` and executing its
   body for any number of steps before exit leaves every non-global caller
   heap cell unchanged.
-/

private theorem innerHead {baseSize : Nat} {f : Frame} {kRest : List Frame}
    (hk : IsSeqInnerCont baseSize (f :: kRest)) : IsSeqFrame baseSize f :=
  hk.1 f (List.mem_cons_self ..)

private theorem innerTail {baseSize : Nat} {f : Frame} {kRest : List Frame}
    (hk : IsSeqInnerCont baseSize (f :: kRest)) : IsSeqInnerCont baseSize kRest :=
  ⟨fun g hg => hk.1 g (List.mem_cons_of_mem _ hg), hk.2.tail⟩

private theorem consStmtInner {baseSize : Nat} {f : Frame} {kRest : List Frame}
    (hf : IsSeqFrame baseSize f) (hnot : ¬ IsExprFrame f)
    (hk : IsSeqInnerCont baseSize kRest) : IsSeqInnerCont baseSize (f :: kRest) :=
  ⟨fun g hg => by
      rcases List.mem_cons.mp hg with rfl | hm
      · exact hf
      · exact hk.1 g hm,
   hk.2.cons_stmt hnot⟩

private theorem consNonemptyInner {baseSize : Nat} {f g : Frame} {kRest : List Frame}
    (hf : IsSeqFrame baseSize f)
    (hk : IsSeqInnerCont baseSize (g :: kRest)) : IsSeqInnerCont baseSize (f :: g :: kRest) :=
  ⟨fun x hx => by
      rcases List.mem_cons.mp hx with rfl | hm
      · exact hf
      · exact hk.1 x hm,
   hk.2.cons_nonempty⟩

private theorem replaceHeadInner {baseSize : Nat} {f f' : Frame} {kRest : List Frame}
    (hf' : IsSeqFrame baseSize f')
    (hBot : ¬ IsExprFrame f' ∨ kRest ≠ [])
    (hk : IsSeqInnerCont baseSize (f :: kRest)) : IsSeqInnerCont baseSize (f' :: kRest) := by
  refine ⟨fun x hx => by
      rcases List.mem_cons.mp hx with rfl | hm
      · exact hf'
      · exact hk.1 x (List.mem_cons_of_mem _ hm), ?_⟩
  cases kRest with
  | nil =>
      rcases hBot with hnot | hne
      · exact hnot
      · exact (hne rfl).elim
  | cons _ _ => exact hk.2

/-- An outer cut barrier continuation cannot start with a `.preprintK` frame
(which would absorb a resultless frame exit) or a `.seq` frame (which `seqCont`
could coalesce with an inner `.seqn`). Every real cut frame
`Frame.frame targets tenv resultLocs [] fn.id :: kCaller` satisfies this trivially. -/
def ValidCutBarrier (kOuter : Cont) : Prop :=
  match kOuter with
  | .preprintK _ _ _ :: _ | .seq _ _ :: _ => False
  | _ => True

private theorem targetPlan_parts {sh : TargetShape} {e : GoCore.Expr} {erest : List GoCore.Expr}
    (hp : IsSeqTargetPlan (sh, e :: erest)) :
    (match (generalizing := false) sh with | .chain _ => True | .mapElem _ _ => False) ∧
    IsSeqExpr e ∧
    (∀ x ∈ erest, IsSeqExpr x) := by
  cases sh with
  | mapElem _ _ => exact hp.elim
  | chain steps =>
      exact ⟨trivial, hp e (List.mem_cons_self ..), fun x hx => hp x (List.mem_cons_of_mem _ hx)⟩

private theorem seqCont_inner {baseSize : Nat} {ss : List Stmt} {env : LocalEnv}
    {kInner : List Frame} {kOuter : Cont}
    (hOuter : ValidCutBarrier kOuter)
    (henv : EnvFresh baseSize env) (hss : ∀ s ∈ ss, IsSeqStmt s)
    (hk : IsSeqInnerCont baseSize kInner) :
    ∃ kInner', seqCont ss env (kInner ++ kOuter) = kInner' ++ kOuter ∧ IsSeqInnerCont baseSize kInner' := by
  cases kInner with
  | nil =>
      refine ⟨[.seq ss env], ?_, consStmtInner ⟨henv, hss⟩ (by simp [IsExprFrame]) hk⟩
      cases kOuter with
      | nil => rfl
      | cons hd tl =>
          cases hd with
          | seq _ _ => exact hOuter.elim
          | _ => rfl
  | cons f kRest =>
      cases f with
      | seq rest env' =>
          have hseq := innerHead hk
          simp only [List.cons_append, seqCont]
          by_cases heq : env' = env
          · subst heq
            simp only [↓reduceIte]
            refine ⟨.seq (ss ++ rest) env' :: kRest, rfl, ?_⟩
            refine replaceHeadInner ⟨henv, fun s hs => ?_⟩ (Or.inl (by simp [IsExprFrame])) hk
            rcases List.mem_append.mp hs with h1 | h2
            · exact hss s h1
            · exact hseq.2 s h2
          · simp only [heq, ↓reduceIte]
            exact ⟨.seq ss env :: .seq rest env' :: kRest, rfl,
              consStmtInner ⟨henv, hss⟩ (by simp [IsExprFrame]) hk⟩
      | _ =>
          exact ⟨.seq ss env :: _ :: kRest, rfl,
            consStmtInner ⟨henv, hss⟩ (by simp [IsExprFrame]) hk⟩

private theorem nextOrExit {baseSize : Nat} {kRest : List Frame} {kOuter : Cont}
    (hk : IsSeqInnerCont baseSize kRest) :
    SeqCutConfig baseSize kOuter (.next (kRest ++ kOuter)) ∨
    AtCutExit kOuter (.next (kRest ++ kOuter)) := by
  cases kRest with
  | nil => exact Or.inr rfl
  | cons f rest => exact Or.inl ⟨f, rest, rfl, hk⟩

private theorem signalOrExit {baseSize : Nat} {sg : Signal} {kRest : List Frame} {kOuter : Cont}
    (hk : IsSeqInnerCont baseSize kRest) :
    SeqCutConfig baseSize kOuter (.signal sg (kRest ++ kOuter)) ∨
    AtCutExit kOuter (.signal sg (kRest ++ kOuter)) := by
  cases kRest with
  | nil => exact Or.inr rfl
  | cons f rest => exact Or.inl ⟨f, rest, rfl, hk⟩

private theorem stepFrameExit_inner_frame {baseSize : Nat} (ctx : ProgramCtx)
    (s s' : Store) (choices choices' : Choices) (lbl : StepLabel)
    (targets : List (TargetShape × List GoCore.Expr)) (tenv : LocalEnv)
    (results : List Loc) (kRest : List Frame) (kOuter : Cont) (fr : FuncId) (c' : Config)
    (hOuter : ValidCutBarrier kOuter)
    (henv : EnvFresh baseSize tenv)
    (htgts : ∀ p ∈ targets, IsSeqTargetPlan p)
    (hres : ∀ l ∈ results, LocFresh baseSize l)
    (hk : IsSeqInnerCont baseSize kRest)
    (hcl : FreshRegionClosed baseSize s.heap)
    (h : stepFrameExit ctx s targets tenv results [] (kRest ++ kOuter) fr choices =
      .ok (c', s', choices', lbl)) :
    HeapExtends baseSize s.heap s'.heap ∧
    FreshRegionClosed baseSize s'.heap ∧
    (SeqCutConfig baseSize kOuter c' ∨ AtCutExit kOuter c') := by
  unfold stepFrameExit at h
  cases targets with
  | nil =>
      cases results with
      | nil =>
          simp only [pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at h
          rcases h with ⟨rfl, rfl, _, _⟩
          exact ⟨HeapExtends.refl _ _, hcl, nextOrExit hk⟩
      | cons rl rls =>
          have hNotPreprint : ∀ older entry newer tl, kRest ++ kOuter ≠ .preprintK older entry newer :: tl := by
            intro older entry newer tl heq
            cases kRest with
            | nil =>
                simp only [List.nil_append] at heq
                rw [heq] at hOuter
                exact hOuter
            | cons hd _ =>
                simp only [List.cons_append, List.cons.injEq] at heq
                rcases heq with ⟨rfl, _⟩
                have := innerHead hk
                simp [IsSeqFrame] at this
          cases hkr : kRest ++ kOuter with
          | nil =>
              simp only [hkr] at h
              cases hl : loadResults ctx s (rl :: rls) <;> simp [hl, bind, Except.bind] at h
          | cons hd tl =>
              cases hd with
              | preprintK o e n => exact (hNotPreprint o e n tl hkr).elim
              | _ =>
                  simp only [hkr] at h
                  cases hl : loadResults ctx s (rl :: rls) <;> simp [hl, bind, Except.bind] at h
  | cons p prest =>
      rcases p with ⟨sh, ops⟩
      cases ops with
      | nil => simp at h
      | cons e erest =>
          cases hl : loadResults ctx s results with
          | error err => simp [hl, bind, Except.bind] at h
          | ok pair =>
              rcases pair with ⟨vs, tr⟩
              simp only [hl, bind, Except.bind, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at h
              rcases h with ⟨rfl, rfl, _, _⟩
              rcases targetPlan_parts (htgts (sh, e :: erest) (List.mem_cons_self ..)) with ⟨hsh, heSeq, herestSeq⟩
              have hvs := loadResults_fresh ctx s hcl results vs tr hres hl
              refine ⟨HeapExtends.refl _ _, hcl, Or.inl ?_⟩
              refine ⟨heSeq, henv,
                .tgtOpK sh [] erest [] prest .vals [] vs (.seqn #[]) tenv, kRest, rfl, ?_⟩
              refine consStmtInner ?_ (by simp [IsExprFrame]) hk
              exact ⟨hsh, rfl, henv, (fun _ hc => by cases hc), herestSeq,
                (fun _ hc => by cases hc),
                (fun q hq => htgts q (List.mem_cons_of_mem _ hq)),
                (fun _ hc => by cases hc),
                hvs, IsSeqStmt.seqn (fun _ hc => by cases hc)⟩

/-- **Layer 2 Single-Step Frame Theorem (`stepFn_cut_frame`):**
For any program in the global-free sequential fragment (`SeqProgram ctx`),
any single GoCore step from a cut configuration `SeqCutConfig baseSize kOuter c`
with `baseSize ≤ s.heap.size` and `FreshRegionClosed baseSize s.heap`:
1. Preserves every caller heap cell `< baseSize` (`HeapExtends baseSize s.heap s'.heap`);
2. Preserves `FreshRegionClosed baseSize s'.heap`;
3. Either stays inside `SeqCutConfig baseSize kOuter c'` or reaches `AtCutExit kOuter c'`. -/
theorem stepFn_cut_frame {baseSize : Nat} (ctx : ProgramCtx) (kOuter : Cont)
    (hprog : SeqProgram ctx)
    (hOuter : ValidCutBarrier kOuter)
    (s s' : Store) (c c' : Config) (choices choices' : Choices) (lbl : StepLabel)
    (hsize : baseSize ≤ s.heap.size)
    (hcl : FreshRegionClosed baseSize s.heap)
    (hc : SeqCutConfig baseSize kOuter c)
    (hstep : stepFn ctx s c choices = .ok (c', s', choices', lbl)) :
    HeapExtends baseSize s.heap s'.heap ∧
    FreshRegionClosed baseSize s'.heap ∧
    (SeqCutConfig baseSize kOuter c' ∨ AtCutExit kOuter c') := by
  cases c with
  | panicking _ _ | blockedSend _ _ _ | blockedRecv _ _ _ _ _ | blockedSelect _ _ _ | blockedSync _ _ _ _ =>
      simp [SeqCutConfig] at hc
  | exec stmt env k =>
      rcases hc with ⟨hstmt, henv, kInner, rfl, hk⟩
      cases hstmt with
      | @seqn ss hss =>
          simp only [stepFn, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
          rcases hstep with ⟨rfl, rfl, _, _⟩
          rcases seqCont_inner hOuter henv hss hk with ⟨k', hkEq, hk'⟩
          rw [hkEq]
          exact ⟨HeapExtends.refl _ _, hcl, nextOrExit hk'⟩
      | @block decls ss hss =>
          dsimp only [stepFn] at hstep
          cases ha : allocDecls ctx env.pushScope s decls.toList with
          | error e => simp [ha, bind, Except.bind] at hstep
          | ok pair =>
              rcases pair with ⟨env', s1⟩
              simp only [ha, bind, Except.bind, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
              rcases hstep with ⟨rfl, hsEq, _, _⟩
              rw [← hsEq]
              have ra := allocDecls_fresh_extends ctx decls.toList hsize henv.pushScope hcl ha
              exact ⟨ra.1, ra.2.2, Or.inl ⟨.seq ss.toList env', kInner, rfl,
                consStmtInner ⟨ra.2.1, hss⟩ (by simp [IsExprFrame]) hk⟩⟩
      | @breakable b hb =>
          simp only [stepFn, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
          rcases hstep with ⟨rfl, rfl, _, _⟩
          exact ⟨HeapExtends.refl _ _, hcl, Or.inl ⟨hb, henv, .breakableK :: kInner, rfl,
            consStmtInner trivial (by simp [IsExprFrame]) hk⟩⟩
      | @labeled name b hb =>
          simp only [stepFn, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
          rcases hstep with ⟨rfl, rfl, _, _⟩
          exact ⟨HeapExtends.refl _ _, hcl, Or.inl ⟨hb, henv, .labelK name :: kInner, rfl,
            consStmtInner trivial (by simp [IsExprFrame]) hk⟩⟩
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
                  rcases hstep with ⟨rfl, rfl, _, _⟩
                  rcases targetPlan_parts (targetPlan_seq hl htp) with ⟨hsh, heSeq, herestSeq⟩
                  refine ⟨HeapExtends.refl _ _, hcl, Or.inl ?_⟩
                  refine ⟨heSeq, henv,
                    .tgtOpK sh [] erest [] [] .vals [r] [] (.seqn #[]) env, kInner, rfl, ?_⟩
                  refine consStmtInner ?_ (by simp [IsExprFrame]) hk
                  exact ⟨hsh, rfl, henv, (fun _ hc => by cases hc), herestSeq,
                    (fun _ hc => by cases hc), (fun _ hc => by cases hc),
                    (fun x hx => by simp only [List.mem_singleton] at hx; subst hx; exact hr),
                    (fun _ hc => by cases hc), IsSeqStmt.seqn (fun _ hc => by cases hc)⟩
      | @assignMany ls rs hls hrs =>
          dsimp only [stepFn] at hstep
          split at hstep
          · cases htp : targetsPlan ls.toList with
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
                        rcases hstep with ⟨rfl, rfl, _, _⟩
                        have hps := targetsPlan_seq hls htp
                        rcases targetPlan_parts (hps (sh, e :: erest) (List.mem_cons_self ..)) with ⟨hsh, heSeq, herestSeq⟩
                        refine ⟨HeapExtends.refl _ _, hcl, Or.inl ?_⟩
                        refine ⟨heSeq, henv,
                          .tgtOpK sh [] erest [] prest .vals rs.toList [] (.seqn #[]) env, kInner, rfl, ?_⟩
                        refine consStmtInner ?_ (by simp [IsExprFrame]) hk
                        exact ⟨hsh, rfl, henv, (fun _ hc => by cases hc), herestSeq,
                          (fun _ hc => by cases hc),
                          (fun q hq => hps q (List.mem_cons_of_mem _ hq)),
                          hrs, (fun _ hc => by cases hc),
                          IsSeqStmt.seqn (fun _ hc => by cases hc)⟩
          · simp at hstep
      | @allocNew t v ty ht hv =>
          dsimp only [stepFn] at hstep
          simp only [stmtPlan] at hstep
          cases hae : assigneeExpr t with
          | none => simp [hae] at hstep
          | some te =>
              simp only [hae, bind, Option.bind, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
              rcases hstep with ⟨rfl, rfl, _, _⟩
              have hte := assigneeExpr_seq ht hae
              refine ⟨HeapExtends.refl _ _, hcl, Or.inl ?_⟩
              refine ⟨hte, henv, .stmtOpK (.allocNew ty) 1 [] [v] env, kInner, rfl, ?_⟩
              refine consStmtInner ?_ (by simp [IsExprFrame]) hk
              exact ⟨henv, (fun _ hc => by cases hc),
                (fun x hx => by simp only [List.mem_singleton] at hx; subst hx; exact hv)⟩
      | @call ts fid args hts hargs =>
          dsimp only [stepFn] at hstep
          cases htp : targetsPlan ts.toList with
          | none => simp [htp] at hstep
          | some plans =>
              simp only [htp] at hstep
              have hps := targetsPlan_seq hts htp
              cases haList : args.toList with
              | cons a arest =>
                  simp only [haList, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
                  rcases hstep with ⟨rfl, rfl, _, _⟩
                  refine ⟨HeapExtends.refl _ _, hcl, Or.inl ?_⟩
                  refine ⟨hargs a (by rw [haList]; exact List.mem_cons_self ..), henv,
                    .callArgsK fid plans [] arest env, kInner, rfl, ?_⟩
                  refine consStmtInner ?_ (by simp [IsExprFrame]) hk
                  exact ⟨henv, hps, (fun _ hc => by cases hc),
                    (fun x hx => hargs x (by rw [haList]; exact List.mem_cons_of_mem _ hx))⟩
              | nil =>
                  simp only [haList] at hstep
                  cases he : enterFramePickV ctx s fid [] choices with
                  | error err => simp [he, bind, Except.bind] at hstep
                  | ok res =>
                      rcases res with ⟨r, ch1, ps1⟩
                      simp only [he, bind, Except.bind] at hstep
                      cases r with
                      | panic msg =>
                          simp only [deliverV_panic, Except.ok.injEq, Prod.mk.injEq] at hstep
                          rcases hstep with ⟨rfl, rfl, _, _⟩
                          exact ⟨HeapExtends.refl _ _, hcl, Or.inr trivial⟩
                      | ok commit =>
                          simp only [deliverV_ok] at hstep
                          cases hrc : runCommit commit s with
                          | error err => simp [hrc, Functor.map, Except.map] at hstep
                          | ok triple =>
                              rcases triple with ⟨ent, s1, tr1⟩
                              simp only [hrc, Functor.map, Except.map, Except.ok.injEq, Prod.mk.injEq] at hstep
                              rcases hstep with ⟨rfl, hsEq, _, _⟩
                              rw [← hsEq]
                              have re := enterFrame_seq_fresh_extends ctx s s1 fid [] choices ch1 commit ent tr1 ps1
                                hprog hsize hcl (fun _ hc => by cases hc) he (runCommit_ok_iff hrc)
                              rcases re.2.2 with ⟨fn, frameEnv, rlocs, rfl, hfnBody, hfnEnv, hrl⟩
                              refine ⟨re.1, re.2.1, Or.inl ?_⟩
                              exact ⟨hfnBody, hfnEnv, .frame plans env rlocs [] fn.id :: kInner, rfl,
                                consStmtInner ⟨rfl, henv, hps, hrl⟩ (by simp [IsExprFrame]) hk⟩
      | @ifThenElse c t e hc' ht he =>
          simp only [stepFn, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
          rcases hstep with ⟨rfl, rfl, _, _⟩
          exact ⟨HeapExtends.refl _ _, hcl, Or.inl ⟨hc', henv, .ifK t e env, kInner, rfl,
            consStmtInner ⟨henv, ht, he⟩ (by simp [IsExprFrame]) hk⟩⟩
      | @«while» c b hc' hb =>
          simp only [stepFn, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
          rcases hstep with ⟨rfl, rfl, _, _⟩
          exact ⟨HeapExtends.refl _ _, hcl, Or.inl ⟨hc', henv, .whileK c b env, kInner, rfl,
            consStmtInner ⟨henv, hc', hb⟩ (by simp [IsExprFrame]) hk⟩⟩
      | returnStmt | breakStmt | continueStmt | breakTo _ | continueTo _ =>
          simp only [stepFn, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
          rcases hstep with ⟨rfl, rfl, _, _⟩
          exact ⟨HeapExtends.refl _ _, hcl, signalOrExit hk⟩
      | inertLabel _ =>
          simp only [stepFn, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
          rcases hstep with ⟨rfl, rfl, _, _⟩
          exact ⟨HeapExtends.refl _ _, hcl, nextOrExit hk⟩
  | evalE e env k =>
      rcases hc with ⟨he, henv, f, kRest, rfl, hk⟩
      cases he with
      | var id =>
          dsimp only [stepFn] at hstep
          cases hlu : LocalEnv.lookup env id with
          | none => simp [hlu] at hstep
          | some loc =>
              simp only [hlu, List.cons_append] at hstep
              cases hm : Mem.loadBindingFor ctx s loc (projChainTarget ctx s (f :: (kRest ++ kOuter)) loc) with
              | error err => simp [hm, bind, Except.bind] at hstep
              | ok pair =>
                  rcases pair with ⟨v, tr⟩
                  simp only [hm, bind, Except.bind, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
                  rcases hstep with ⟨rfl, rfl, _, _⟩
                  have hloc := henv.lookup hlu
                  have hvF : ValueFresh baseSize v := by
                    unfold Mem.loadBindingFor at hm
                    cases hr : loadRoot ctx s loc with
                    | error e => simp [hr, bind, Except.bind] at hm
                    | ok v0 =>
                        simp only [hr, bind, Except.bind, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hm
                        rcases hm with ⟨hvEq, _⟩
                        rw [← hvEq]
                        cases loc with
                        | base a => exact loadLoc_fresh ctx s hcl (.base a) v0 hloc hr
                        | field _ _ _ | index _ _ => simp [loadRoot] at hr
                  exact ⟨HeapExtends.refl _ _, hcl, Or.inl ⟨hvF, f, kRest, rfl, hk⟩⟩
      | ref id =>
          dsimp only [stepFn] at hstep
          cases hlu : LocalEnv.lookup env id with
          | none => simp [hlu] at hstep
          | some loc =>
              simp only [hlu, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
              rcases hstep with ⟨rfl, rfl, _, _⟩
              exact ⟨HeapExtends.refl _ _, hcl, Or.inl ⟨by simpa [ValueFresh, LocFresh] using henv.lookup hlu, f, kRest, rfl, hk⟩⟩
      | intLit _ _ | boolLit _ | stringLit _ =>
          simp only [stepFn, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
          rcases hstep with ⟨rfl, rfl, _, _⟩
          exact ⟨HeapExtends.refl _ _, hcl, Or.inl ⟨by simp [ValueFresh], f, kRest, rfl, hk⟩⟩
      | @and l r hl hr =>
          simp only [stepFn, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
          rcases hstep with ⟨rfl, rfl, _, _⟩
          exact ⟨HeapExtends.refl _ _, hcl, Or.inl ⟨hl, henv, .andK r env, f :: kRest, rfl,
            consNonemptyInner ⟨henv, hr⟩ hk⟩⟩
      | @or l r hl hr =>
          simp only [stepFn, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
          rcases hstep with ⟨rfl, rfl, _, _⟩
          exact ⟨HeapExtends.refl _ _, hcl, Or.inl ⟨hl, henv, .orK r env, f :: kRest, rfl,
            consNonemptyInner ⟨henv, hr⟩ hk⟩⟩
      | nil ty =>
          dsimp only [stepFn, strictPlan] at hstep
          cases ha : applyStrictOp ctx s (projChainTarget ctx s ((f :: kRest) ++ kOuter)) (.nilLit ty) [] with
          | error err =>
              simp only [ha, toResult, bind, Except.bind] at hstep
              cases err with
              | terminal t =>
                  cases t with
                  | panic msg =>
                      simp only [deliverS_panic, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
                      rcases hstep with ⟨rfl, rfl, _, _⟩
                      exact ⟨HeapExtends.refl _ _, hcl, Or.inr trivial⟩
                  | _ => simp at hstep
              | _ => simp at hstep
          | ok res =>
              rcases res with ⟨v, s1, tr⟩
              simp only [ha, toResult, bind, Except.bind, deliverS_ok, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
              rcases hstep with ⟨rfl, hsEq, _, _⟩
              rw [← hsEq]
              have r := applyStrictOp_seq_fresh ctx s _ (.nilLit ty) [] v s1 tr trivial hcl (fun _ hc => by cases hc) ha
              rw [r.1]
              exact ⟨HeapExtends.refl _ _, hcl, Or.inl ⟨r.2, f, kRest, rfl, hk⟩⟩
      | defaultValue ty =>
          dsimp only [stepFn, strictPlan] at hstep
          cases ha : applyStrictOp ctx s (projChainTarget ctx s ((f :: kRest) ++ kOuter)) (.defaultValueOf ty) [] with
          | error err =>
              simp only [ha, toResult, bind, Except.bind] at hstep
              cases err with
              | terminal t =>
                  cases t with
                  | panic msg =>
                      simp only [deliverS_panic, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
                      rcases hstep with ⟨rfl, rfl, _, _⟩
                      exact ⟨HeapExtends.refl _ _, hcl, Or.inr trivial⟩
                  | _ => simp at hstep
              | _ => simp at hstep
          | ok res =>
              rcases res with ⟨v, s1, tr⟩
              simp only [ha, toResult, bind, Except.bind, deliverS_ok, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
              rcases hstep with ⟨rfl, hsEq, _, _⟩
              rw [← hsEq]
              have r := applyStrictOp_seq_fresh ctx s _ (.defaultValueOf ty) [] v s1 tr trivial hcl (fun _ hc => by cases hc) ha
              rw [r.1]
              exact ⟨HeapExtends.refl _ _, hcl, Or.inl ⟨r.2, f, kRest, rfl, hk⟩⟩
      | @add l r hl hr | @sub l r hl hr | @mul l r hl hr | @div l r hl hr | @mod l r hl hr
      | @eqCmp _ l r hl hr | @neqCmp _ l r hl hr | @atMostCmp l r hl hr | @atLeastCmp l r hl hr
      | @lessCmp l r hl hr | @greaterCmp l r hl hr =>
          simp only [stepFn, strictPlan, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
          rcases hstep with ⟨rfl, rfl, _, _⟩
          refine ⟨HeapExtends.refl _ _, hcl, Or.inl ⟨hl, henv, .strictK _ [] [r] env, f :: kRest, rfl, ?_⟩⟩
          exact consNonemptyInner ⟨trivial, henv, (fun _ hc => by cases hc),
            (fun x hx => by simp only [List.mem_singleton] at hx; subst hx; exact hr)⟩ hk
      | neg he' | not he' | deref he' | addrOfDeref he' | fieldGet he' | fieldAddr he' | toInterface he' =>
          simp only [stepFn, strictPlan, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
          rcases hstep with ⟨rfl, rfl, _, _⟩
          refine ⟨HeapExtends.refl _ _, hcl, Or.inl ⟨he', henv, .strictK _ [] [] env, f :: kRest, rfl, ?_⟩⟩
          exact consNonemptyInner ⟨trivial, henv, (fun _ hc => by cases hc), (fun _ hc => by cases hc)⟩ hk
      | @structLit ty args hargs =>
          dsimp only [stepFn, strictPlan] at hstep
          cases haList : args.toList with
          | cons e erest =>
              simp only [haList, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
              rcases hstep with ⟨rfl, rfl, _, _⟩
              refine ⟨HeapExtends.refl _ _, hcl, Or.inl ?_⟩
              refine ⟨hargs e (by rw [haList]; exact List.mem_cons_self ..), henv,
                .strictK (.structLit ty) [] erest env, f :: kRest, rfl, ?_⟩
              exact consNonemptyInner ⟨trivial, henv, (fun _ hc => by cases hc),
                (fun x hx => hargs x (by rw [haList]; exact List.mem_cons_of_mem _ hx))⟩ hk
          | nil =>
              simp only [haList] at hstep
              cases ha : applyStrictOp ctx s (projChainTarget ctx s ((f :: kRest) ++ kOuter)) (.structLit ty) [] with
              | error err =>
                  simp only [ha, toResult, bind, Except.bind] at hstep
                  cases err with
                  | terminal t =>
                      cases t with
                      | panic msg =>
                          simp only [deliverS_panic, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
                          rcases hstep with ⟨rfl, rfl, _, _⟩
                          exact ⟨HeapExtends.refl _ _, hcl, Or.inr trivial⟩
                      | _ => simp at hstep
                  | _ => simp at hstep
              | ok res =>
                  rcases res with ⟨v, s1, tr⟩
                  simp only [ha, toResult, bind, Except.bind, deliverS_ok, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
                  rcases hstep with ⟨rfl, hsEq, _, _⟩
                  rw [← hsEq]
                  have r := applyStrictOp_seq_fresh ctx s _ (.structLit ty) [] v s1 tr trivial hcl (fun _ hc => by cases hc) ha
                  rw [r.1]
                  exact ⟨HeapExtends.refl _ _, hcl, Or.inl ⟨r.2, f, kRest, rfl, hk⟩⟩
  | retV v k =>
      rcases hc with ⟨hv, f, kRest, rfl, hk⟩
      have hf := innerHead hk
      have hkTail := innerTail hk
      simp only [List.cons_append] at hstep
      cases f with
      | strictK op done pending env =>
          rcases hf with ⟨hop, henv, hdone, hpend⟩
          cases pending with
          | cons e erest =>
              simp only [stepFn, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
              rcases hstep with ⟨rfl, rfl, _, _⟩
              have hkNe : kRest ≠ [] := by
                intro hnil; subst hnil; exact hk.2 trivial
              refine ⟨HeapExtends.refl _ _, hcl, Or.inl ?_⟩
              refine ⟨hpend e (List.mem_cons_self ..), henv,
                .strictK op (v :: done) erest env, kRest, rfl, ?_⟩
              refine replaceHeadInner ?_ (Or.inr hkNe) hk
              exact ⟨hop, henv,
                (fun x hx => by rcases List.mem_cons.mp hx with rfl | hm; exact hv; exact hdone x hm),
                (fun x hx => hpend x (List.mem_cons_of_mem _ hx))⟩
          | nil =>
              dsimp only [stepFn] at hstep
              have hall : ∀ x ∈ (v :: done).reverse, ValueFresh baseSize x := by
                intro x hx
                rw [List.mem_reverse] at hx
                rcases List.mem_cons.mp hx with rfl | hm
                · exact hv
                · exact hdone x hm
              cases ha : applyStrictOpPick ctx s (projChainTarget ctx s (kRest ++ kOuter)) op (v :: done).reverse choices with
              | error err =>
                  simp only [ha, toResult, bind, Except.bind] at hstep
                  cases err with
                  | terminal t =>
                      cases t with
                      | panic msg =>
                          simp only [deliverS_panic, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
                          rcases hstep with ⟨rfl, rfl, _, _⟩
                          exact ⟨HeapExtends.refl _ _, hcl, Or.inr trivial⟩
                      | _ => simp at hstep
                  | _ => simp at hstep
              | ok res =>
                  rcases res with ⟨⟨out, s1, tr⟩, ch1, ps1⟩
                  simp only [ha, toResult, bind, Except.bind, deliverS_ok, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
                  rcases hstep with ⟨rfl, hsEq, _, _⟩
                  rw [← hsEq]
                  have r := applyStrictOpPick_seq_fresh ctx s _ op (v :: done).reverse choices ch1 out s1 tr ps1 hop hcl hall ha
                  rw [r.1]
                  cases kRest with
                  | nil => exact (hk.2 trivial).elim
                  | cons f2 rest2 =>
                      exact ⟨HeapExtends.refl _ _, hcl, Or.inl ⟨r.2, f2, rest2, rfl, hkTail⟩⟩
      | andK r env =>
          rcases hf with ⟨henv, hr⟩
          dsimp only [stepFn] at hstep
          cases hb : valueAsBool v with
          | error e => simp [hb, bind, Except.bind] at hstep
          | ok b =>
              simp only [hb, bind, Except.bind] at hstep
              cases b with
              | true =>
                  simp only [↓reduceIte, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
                  rcases hstep with ⟨rfl, rfl, _, _⟩
                  have hkNe : kRest ≠ [] := by
                    intro hnil; subst hnil; exact hk.2 trivial
                  exact ⟨HeapExtends.refl _ _, hcl, Or.inl ⟨hr, henv, .boolK, kRest, rfl,
                    replaceHeadInner trivial (Or.inr hkNe) hk⟩⟩
              | false =>
                  simp only [Bool.false_eq_true, ↓reduceIte, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
                  rcases hstep with ⟨rfl, rfl, _, _⟩
                  cases kRest with
                  | nil => exact (hk.2 trivial).elim
                  | cons f2 rest2 =>
                      exact ⟨HeapExtends.refl _ _, hcl, Or.inl ⟨by simp [ValueFresh], f2, rest2, rfl, hkTail⟩⟩
      | orK r env =>
          rcases hf with ⟨henv, hr⟩
          dsimp only [stepFn] at hstep
          cases hb : valueAsBool v with
          | error e => simp [hb, bind, Except.bind] at hstep
          | ok b =>
              simp only [hb, bind, Except.bind] at hstep
              cases b with
              | true =>
                  simp only [↓reduceIte, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
                  rcases hstep with ⟨rfl, rfl, _, _⟩
                  cases kRest with
                  | nil => exact (hk.2 trivial).elim
                  | cons f2 rest2 =>
                      exact ⟨HeapExtends.refl _ _, hcl, Or.inl ⟨by simp [ValueFresh], f2, rest2, rfl, hkTail⟩⟩
              | false =>
                  simp only [Bool.false_eq_true, ↓reduceIte, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
                  rcases hstep with ⟨rfl, rfl, _, _⟩
                  have hkNe : kRest ≠ [] := by
                    intro hnil; subst hnil; exact hk.2 trivial
                  exact ⟨HeapExtends.refl _ _, hcl, Or.inl ⟨hr, henv, .boolK, kRest, rfl,
                    replaceHeadInner trivial (Or.inr hkNe) hk⟩⟩
      | boolK =>
          dsimp only [stepFn] at hstep
          cases hb : valueAsBool v with
          | error e => simp [hb, bind, Except.bind] at hstep
          | ok b =>
              simp only [hb, bind, Except.bind, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
              rcases hstep with ⟨rfl, rfl, _, _⟩
              cases kRest with
              | nil => exact (hk.2 trivial).elim
              | cons f2 rest2 =>
                  exact ⟨HeapExtends.refl _ _, hcl, Or.inl ⟨by simp [ValueFresh], f2, rest2, rfl, hkTail⟩⟩
      | ifK t e env =>
          rcases hf with ⟨henv, ht, he⟩
          dsimp only [stepFn] at hstep
          cases hb : valueAsBool v with
          | error err => simp [hb, bind, Except.bind] at hstep
          | ok b =>
              simp only [hb, bind, Except.bind] at hstep
              cases b with
              | true =>
                  simp only [↓reduceIte, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
                  rcases hstep with ⟨rfl, rfl, _, _⟩
                  exact ⟨HeapExtends.refl _ _, hcl, Or.inl ⟨ht, henv, kRest, rfl, hkTail⟩⟩
              | false =>
                  simp only [Bool.false_eq_true, ↓reduceIte, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
                  rcases hstep with ⟨rfl, rfl, _, _⟩
                  exact ⟨HeapExtends.refl _ _, hcl, Or.inl ⟨he, henv, kRest, rfl, hkTail⟩⟩
      | whileK c b env =>
          rcases hf with ⟨henv, hc', hb'⟩
          dsimp only [stepFn] at hstep
          cases hb : valueAsBool v with
          | error err => simp [hb, bind, Except.bind] at hstep
          | ok condB =>
              simp only [hb, bind, Except.bind] at hstep
              cases condB with
              | true =>
                  simp only [↓reduceIte, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
                  rcases hstep with ⟨rfl, rfl, _, _⟩
                  exact ⟨HeapExtends.refl _ _, hcl, Or.inl ⟨hb', henv, .loop c b env :: kRest, rfl,
                    consStmtInner ⟨henv, hc', hb'⟩ (by simp [IsExprFrame]) hkTail⟩⟩
              | false =>
                  simp only [Bool.false_eq_true, ↓reduceIte, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
                  rcases hstep with ⟨rfl, rfl, _, _⟩
                  exact ⟨HeapExtends.refl _ _, hcl, nextOrExit hkTail⟩
      | callArgsK fid plans vals pending env =>
          rcases hf with ⟨henv, hplans, hvals, hpend⟩
          cases pending with
          | cons a arest =>
              simp only [stepFn, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
              rcases hstep with ⟨rfl, rfl, _, _⟩
              refine ⟨HeapExtends.refl _ _, hcl, Or.inl ?_⟩
              refine ⟨hpend a (List.mem_cons_self ..), henv,
                .callArgsK fid plans (vals ++ [v]) arest env, kRest, rfl, ?_⟩
              refine replaceHeadInner ?_ (Or.inl (by simp [IsExprFrame])) hk
              exact ⟨henv, hplans,
                (fun x hx => by
                  rw [List.mem_append, List.mem_singleton] at hx
                  rcases hx with hm | rfl
                  · exact hvals x hm
                  · exact hv),
                (fun x hx => hpend x (List.mem_cons_of_mem _ hx))⟩
          | nil =>
              dsimp only [stepFn] at hstep
              have hall : ∀ x ∈ vals ++ [v], ValueFresh baseSize x := by
                intro x hx
                rw [List.mem_append, List.mem_singleton] at hx
                rcases hx with hm | rfl
                · exact hvals x hm
                · exact hv
              cases he : enterFramePickV ctx s fid (vals ++ [v]) choices with
              | error err => simp [he, bind, Except.bind] at hstep
              | ok res =>
                  rcases res with ⟨r, ch1, ps1⟩
                  simp only [he, bind, Except.bind] at hstep
                  cases r with
                  | panic msg =>
                      simp only [deliverV_panic, Except.ok.injEq, Prod.mk.injEq] at hstep
                      rcases hstep with ⟨rfl, rfl, _, _⟩
                      exact ⟨HeapExtends.refl _ _, hcl, Or.inr trivial⟩
                  | ok commit =>
                      simp only [deliverV_ok] at hstep
                      cases hrc : runCommit commit s with
                      | error err => simp [hrc, Functor.map, Except.map] at hstep
                      | ok triple =>
                          rcases triple with ⟨ent, s1, tr1⟩
                          simp only [hrc, Functor.map, Except.map, Except.ok.injEq, Prod.mk.injEq] at hstep
                          rcases hstep with ⟨rfl, hsEq, _, _⟩
                          rw [← hsEq]
                          have re := enterFrame_seq_fresh_extends ctx s s1 fid (vals ++ [v]) choices ch1 commit ent tr1 ps1
                            hprog hsize hcl hall he (runCommit_ok_iff hrc)
                          rcases re.2.2 with ⟨fn, frameEnv, rlocs, rfl, hfnBody, hfnEnv, hrl⟩
                          refine ⟨re.1, re.2.1, Or.inl ?_⟩
                          exact ⟨hfnBody, hfnEnv, .frame plans env rlocs [] fn.id :: kRest, rfl,
                            consStmtInner ⟨rfl, henv, hplans, hrl⟩ (by simp [IsExprFrame]) hkTail⟩
      | stmtOpK op nt done pending env =>
          cases op with
          | allocNew ty =>
              rcases hf with ⟨henv, hdone, hpend⟩
              cases pending with
              | cons e erest =>
                  dsimp only [stepFn] at hstep
                  split at hstep
                  · cases hl : valueAsLoc v with
                    | error err =>
                        simp only [hl, toResult, bind, Except.bind] at hstep
                        cases err with
                        | terminal t =>
                            cases t with
                            | panic msg =>
                                simp only [deliverS_panic, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
                                rcases hstep with ⟨rfl, rfl, _, _⟩
                                exact ⟨HeapExtends.refl _ _, hcl, Or.inr trivial⟩
                            | _ => simp at hstep
                        | _ => simp at hstep
                    | ok loc =>
                        simp only [hl, toResult, bind, Except.bind, deliverS_ok, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
                        rcases hstep with ⟨rfl, rfl, _, _⟩
                        refine ⟨HeapExtends.refl _ _, hcl, Or.inl ?_⟩
                        refine ⟨hpend e (List.mem_cons_self ..), henv,
                          .stmtOpK (.allocNew ty) nt (v :: done) erest env, kRest, rfl, ?_⟩
                        refine replaceHeadInner ?_ (Or.inl (by simp [IsExprFrame])) hk
                        exact ⟨henv,
                          (fun x hx => by rcases List.mem_cons.mp hx with rfl | hm; exact hv; exact hdone x hm),
                          (fun x hx => hpend x (List.mem_cons_of_mem _ hx))⟩
                  · simp only [pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
                    rcases hstep with ⟨rfl, rfl, _, _⟩
                    refine ⟨HeapExtends.refl _ _, hcl, Or.inl ?_⟩
                    refine ⟨hpend e (List.mem_cons_self ..), henv,
                      .stmtOpK (.allocNew ty) nt (v :: done) erest env, kRest, rfl, ?_⟩
                    refine replaceHeadInner ?_ (Or.inl (by simp [IsExprFrame])) hk
                    exact ⟨henv,
                      (fun x hx => by rcases List.mem_cons.mp hx with rfl | hm; exact hv; exact hdone x hm),
                      (fun x hx => hpend x (List.mem_cons_of_mem _ hx))⟩
              | nil =>
                  dsimp only [stepFn] at hstep
                  have hall : ∀ x ∈ (v :: done).reverse, ValueFresh baseSize x := by
                    intro x hx
                    rw [List.mem_reverse] at hx
                    rcases List.mem_cons.mp hx with rfl | hm
                    · exact hv
                    · exact hdone x hm
                  cases hp : applyStmtOp.plan ctx s choices (.allocNew ty) nt (v :: done).reverse with
                  | error err =>
                      simp only [hp, toResult, bind, Except.bind] at hstep
                      cases err with
                      | terminal t =>
                          cases t with
                          | panic msg =>
                              simp only [deliverV_panic, Except.ok.injEq, Prod.mk.injEq] at hstep
                              rcases hstep with ⟨rfl, rfl, _, _⟩
                              exact ⟨HeapExtends.refl _ _, hcl, Or.inr trivial⟩
                          | _ => simp at hstep
                      | _ => simp at hstep
                  | ok commit =>
                      simp only [hp, toResult, bind, Except.bind, deliverV_ok] at hstep
                      cases hr : runCommit commit s with
                      | error err => simp [hr, Functor.map, Except.map] at hstep
                      | ok res =>
                          rcases res with ⟨s1, ch1, ps1, tr1⟩
                          simp only [hr, Functor.map, Except.map, Except.ok.injEq, Prod.mk.injEq] at hstep
                          rcases hstep with ⟨rfl, hsEq, _, _⟩
                          rw [← hsEq]
                          have ra := applyStmtOp_allocNew_fresh_extends ctx s s1 choices ch1 ty nt
                            (v :: done).reverse ps1 tr1 hsize hcl hall hp (runCommit_ok_iff hr)
                          exact ⟨ra.1, ra.2, nextOrExit hkTail⟩
          | _ => simp [IsSeqFrame] at hf
      | tgtOpK sh ops pending refs targets rop rhs vals body env =>
          rcases hf with ⟨hsh, rfl, henv, hops, hpend, hrefs, htgts, hrhs, hvals, hbody⟩
          cases pending with
          | cons e erest =>
              simp only [stepFn, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
              rcases hstep with ⟨rfl, rfl, _, _⟩
              refine ⟨HeapExtends.refl _ _, hcl, Or.inl ?_⟩
              refine ⟨hpend e (List.mem_cons_self ..), henv,
                .tgtOpK sh (v :: ops) erest refs targets .vals rhs vals body env, kRest, rfl, ?_⟩
              refine replaceHeadInner ?_ (Or.inl (by simp [IsExprFrame])) hk
              exact ⟨hsh, rfl, henv,
                (fun x hx => by rcases List.mem_cons.mp hx with rfl | hm; exact hv; exact hops x hm),
                (fun x hx => hpend x (List.mem_cons_of_mem _ hx)),
                hrefs, htgts, hrhs, hvals, hbody⟩
          | nil =>
              dsimp only [stepFn] at hstep
              rw [List.reverse_cons] at hstep
              cases hct : completeTargetRef sh (ops.reverse ++ [v]) with
              | none => simp [hct] at hstep
              | some ref =>
                  rw [hct] at hstep
                  dsimp only at hstep
                  have hrefNew : IsSeqTargetRef baseSize ref := by
                    cases sh with
                    | mapElem _ _ => exact hsh.elim
                    | chain steps =>
                        unfold completeTargetRef at hct
                        cases hrev : ops.reverse ++ [v] with
                        | nil => simp [hrev] at hct
                        | cons anc idxs =>
                            simp only [hrev] at hct
                            split at hct
                            · simp only [Option.some.injEq] at hct
                              subst hct
                              have hall : ∀ x ∈ anc :: idxs, ValueFresh baseSize x := by
                                intro x hx
                                rw [← hrev, List.mem_append, List.mem_reverse, List.mem_singleton] at hx
                                rcases hx with hm | rfl
                                · exact hops x hm
                                · exact hv
                              exact ⟨hall anc (List.mem_cons_self ..),
                                fun x hx => hall x (List.mem_cons_of_mem _ hx)⟩
                            · simp at hct
                  have hrefs' : ∀ r ∈ refs ++ [ref], IsSeqTargetRef baseSize r := by
                    intro r hr
                    rw [List.mem_append, List.mem_singleton] at hr
                    rcases hr with hm | rfl
                    · exact hrefs r hm
                    · exact hrefNew
                  cases targets with
                  | cons p prest =>
                      rcases p with ⟨sh', ops'⟩
                      cases ops' with
                      | nil => simp at hstep
                      | cons e' erest' =>
                          simp only [pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
                          rcases hstep with ⟨rfl, rfl, _, _⟩
                          rcases targetPlan_parts (htgts (sh', e' :: erest') (List.mem_cons_self ..)) with ⟨hsh', he'Seq, herest'Seq⟩
                          refine ⟨HeapExtends.refl _ _, hcl, Or.inl ?_⟩
                          refine ⟨he'Seq, henv,
                            .tgtOpK sh' [] erest' (refs ++ [ref]) prest .vals rhs vals body env, kRest, rfl, ?_⟩
                          refine replaceHeadInner ?_ (Or.inl (by simp [IsExprFrame])) hk
                          exact ⟨hsh', rfl, henv, (fun _ hc => by cases hc), herest'Seq,
                            hrefs', (fun q hq => htgts q (List.mem_cons_of_mem _ hq)),
                            hrhs, hvals, hbody⟩
                  | nil =>
                      cases rhs with
                      | cons e' erest' =>
                          simp only [pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
                          rcases hstep with ⟨rfl, rfl, _, _⟩
                          refine ⟨HeapExtends.refl _ _, hcl, Or.inl ?_⟩
                          refine ⟨hrhs e' (List.mem_cons_self ..), henv,
                            .rhsK .vals (refs ++ [ref]) [] erest' body env, kRest, rfl, ?_⟩
                          refine replaceHeadInner ?_ (Or.inl (by simp [IsExprFrame])) hk
                          exact ⟨rfl, henv, hrefs', (fun _ hc => by cases hc),
                            (fun x hx => hrhs x (List.mem_cons_of_mem _ hx)), hbody⟩
                      | nil =>
                          simp only [pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
                          rcases hstep with ⟨rfl, rfl, _, _⟩
                          exact ⟨HeapExtends.refl _ _, hcl, Or.inl
                            ⟨.storeK (refs ++ [ref]) vals body env, kRest, rfl,
                              replaceHeadInner ⟨henv, hrefs', hvals, hbody⟩ (Or.inl (by simp [IsExprFrame])) hk⟩⟩
      | rhsK rop refs done pending body env =>
          rcases hf with ⟨rfl, henv, hrefs, hdone, hpend, hbody⟩
          cases pending with
          | cons e erest =>
              simp only [stepFn, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
              rcases hstep with ⟨rfl, rfl, _, _⟩
              refine ⟨HeapExtends.refl _ _, hcl, Or.inl ?_⟩
              refine ⟨hpend e (List.mem_cons_self ..), henv,
                .rhsK .vals refs (v :: done) erest body env, kRest, rfl, ?_⟩
              refine replaceHeadInner ?_ (Or.inl (by simp [IsExprFrame])) hk
              exact ⟨rfl, henv, hrefs,
                (fun x hx => by rcases List.mem_cons.mp hx with rfl | hm; exact hv; exact hdone x hm),
                (fun x hx => hpend x (List.mem_cons_of_mem _ hx)), hbody⟩
          | nil =>
              simp only [stepFn, applyRhsOp, toResult, bind, Except.bind, deliverS_ok, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
              rcases hstep with ⟨rfl, rfl, _, _⟩
              have hall : ∀ x ∈ (v :: done).reverse, ValueFresh baseSize x := by
                intro x hx
                rw [List.mem_reverse] at hx
                rcases List.mem_cons.mp hx with rfl | hm
                · exact hv
                · exact hdone x hm
              exact ⟨HeapExtends.refl _ _, hcl, Or.inl
                ⟨.storeK refs (v :: done).reverse body env, kRest, rfl,
                  replaceHeadInner ⟨henv, hrefs, hall, hbody⟩ (Or.inl (by simp [IsExprFrame])) hk⟩⟩
      | _ =>
          simp [IsSeqFrame] at hf
          all_goals (
            dsimp only [stepFn] at hstep
            simp [stepRetOther] at hstep)
  | next k =>
      rcases hc with ⟨f, kRest, rfl, hk⟩
      have hf := innerHead hk
      have hkTail := innerTail hk
      simp only [List.cons_append] at hstep
      cases f with
      | seq ss env =>
          rcases hf with ⟨henv, hss⟩
          cases ss with
          | nil =>
              simp only [stepFn, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
              rcases hstep with ⟨rfl, rfl, _, _⟩
              exact ⟨HeapExtends.refl _ _, hcl, nextOrExit hkTail⟩
          | cons t rest =>
              simp only [stepFn, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
              rcases hstep with ⟨rfl, rfl, _, _⟩
              refine ⟨HeapExtends.refl _ _, hcl, Or.inl ?_⟩
              exact ⟨hss t (List.mem_cons_self ..), henv, .seq rest env :: kRest, rfl,
                replaceHeadInner ⟨henv, fun x hx => hss x (List.mem_cons_of_mem _ hx)⟩
                  (Or.inl (by simp [IsExprFrame])) hk⟩
      | loop c b env =>
          rcases hf with ⟨henv, hc', hb'⟩
          simp only [stepFn, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
          rcases hstep with ⟨rfl, rfl, _, _⟩
          exact ⟨HeapExtends.refl _ _, hcl, Or.inl ⟨IsSeqStmt.while hc' hb', henv, kRest, rfl, hkTail⟩⟩
      | frame targets tenv results defers fr =>
          rcases hf with ⟨rfl, henv, htgts, hres⟩
          dsimp only [stepFn] at hstep
          exact stepFrameExit_inner_frame ctx s s' choices choices' lbl targets tenv results kRest kOuter fr c'
            hOuter henv htgts hres hkTail hcl hstep
      | breakableK | labelK _ =>
          simp only [stepFn, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
          rcases hstep with ⟨rfl, rfl, _, _⟩
          exact ⟨HeapExtends.refl _ _, hcl, nextOrExit hkTail⟩
      | storeK refs vals body env =>
          rcases hf with ⟨henv, hrefs, hvals, hbody⟩
          cases refs with
          | nil =>
              cases vals with
              | nil =>
                  simp only [stepFn, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
                  rcases hstep with ⟨rfl, rfl, _, _⟩
                  exact ⟨HeapExtends.refl _ _, hcl, Or.inl ⟨hbody, henv, kRest, rfl, hkTail⟩⟩
              | cons _ _ => simp [stepFn] at hstep
          | cons ref rs =>
              cases vals with
              | nil => simp [stepFn] at hstep
              | cons val vrest =>
                  dsimp only [stepFn] at hstep
                  have href := hrefs ref (List.mem_cons_self ..)
                  cases ref with
                  | mapElem _ _ _ _ => exact href.elim
                  | chain anchor idxs steps =>
                      cases hp : storeTarget.plan ctx s (.chain anchor idxs steps) val with
                      | error err =>
                          simp only [hp, toResult, bind, Except.bind] at hstep
                          cases err with
                          | terminal t =>
                              cases t with
                              | panic msg =>
                                  simp only [deliverV_panic, Except.ok.injEq, Prod.mk.injEq] at hstep
                                  rcases hstep with ⟨rfl, rfl, _, _⟩
                                  exact ⟨HeapExtends.refl _ _, hcl, Or.inr trivial⟩
                              | _ => simp at hstep
                          | _ => simp at hstep
                      | ok commit =>
                          simp only [hp, toResult, bind, Except.bind, deliverV_ok] at hstep
                          cases hr : runCommit commit s with
                          | error err => simp [hr, Functor.map, Except.map] at hstep
                          | ok pair =>
                              rcases pair with ⟨s1, tr1⟩
                              simp only [hr, Functor.map, Except.map, Except.ok.injEq, Prod.mk.injEq] at hstep
                              rcases hstep with ⟨rfl, hsEq, _, _⟩
                              rw [← hsEq]
                              have rst := storeTarget_chain_fresh_extends ctx s s1 anchor idxs steps val tr1
                                href.1 (hvals val (List.mem_cons_self ..)) hcl hp (runCommit_ok_iff hr)
                              refine ⟨rst.1, rst.2, Or.inl ?_⟩
                              exact ⟨.storeK rs vrest body env, kRest, rfl,
                                replaceHeadInner
                                  ⟨henv,
                                   (fun x hx => hrefs x (List.mem_cons_of_mem _ hx)),
                                   (fun x hx => hvals x (List.mem_cons_of_mem _ hx)),
                                   hbody⟩
                                  (Or.inl (by simp [IsExprFrame])) hk⟩
      | _ =>
          simp [IsSeqFrame] at hf
          all_goals (
            dsimp only [stepFn] at hstep
            simp [stepNextOther] at hstep)
  | signal sg k =>
      rcases hc with ⟨f, kRest, rfl, hk⟩
      have hf := innerHead hk
      have hkTail := innerTail hk
      simp only [List.cons_append] at hstep
      dsimp only [stepFn] at hstep
      cases hss : signalStep sg (f :: (kRest ++ kOuter)) with
      | some c1 =>
          simp only [hss, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hstep
          rcases hstep with ⟨rfl, rfl, _, _⟩
          cases f with
          | seq _ _ =>
              simp only [signalStep, Option.some.injEq] at hss
              subst hss
              exact ⟨HeapExtends.refl _ _, hcl, signalOrExit hkTail⟩
          | loop c b env =>
              rcases hf with ⟨henv, hc', hb'⟩
              cases sg with
              | brk =>
                  simp only [signalStep, Option.some.injEq] at hss; subst hss
                  exact ⟨HeapExtends.refl _ _, hcl, nextOrExit hkTail⟩
              | cont =>
                  simp only [signalStep, Option.some.injEq] at hss; subst hss
                  exact ⟨HeapExtends.refl _ _, hcl, Or.inl ⟨IsSeqStmt.while hc' hb', henv, kRest, rfl, hkTail⟩⟩
              | contTo L =>
                  simp only [signalStep] at hss
                  split at hss
                  · simp only [Option.some.injEq] at hss; subst hss
                    exact ⟨HeapExtends.refl _ _, hcl, Or.inl ⟨IsSeqStmt.while hc' hb', henv, kRest, rfl, hkTail⟩⟩
                  · simp only [Option.some.injEq] at hss; subst hss
                    exact ⟨HeapExtends.refl _ _, hcl, signalOrExit hkTail⟩
              | ret | brkTo _ =>
                  simp only [signalStep, Option.some.injEq] at hss; subst hss
                  exact ⟨HeapExtends.refl _ _, hcl, signalOrExit hkTail⟩
          | breakableK =>
              cases sg with
              | brk =>
                  simp only [signalStep, Option.some.injEq] at hss; subst hss
                  exact ⟨HeapExtends.refl _ _, hcl, nextOrExit hkTail⟩
              | _ =>
                  simp only [signalStep, Option.some.injEq] at hss; subst hss
                  exact ⟨HeapExtends.refl _ _, hcl, signalOrExit hkTail⟩
          | labelK lblName =>
              cases sg with
              | brkTo target =>
                  simp only [signalStep] at hss
                  split at hss
                  · simp only [Option.some.injEq] at hss; subst hss
                    exact ⟨HeapExtends.refl _ _, hcl, nextOrExit hkTail⟩
                  · simp only [Option.some.injEq] at hss; subst hss
                    exact ⟨HeapExtends.refl _ _, hcl, signalOrExit hkTail⟩
              | contTo target =>
                  simp only [signalStep] at hss
                  split at hss
                  · simp at hss
                  · simp only [Option.some.injEq] at hss; subst hss
                    exact ⟨HeapExtends.refl _ _, hcl, signalOrExit hkTail⟩
              | _ =>
                  simp only [signalStep, Option.some.injEq] at hss; subst hss
                  exact ⟨HeapExtends.refl _ _, hcl, signalOrExit hkTail⟩
          | _ =>
              simp [IsSeqFrame] at hf
              all_goals simp [signalStep] at hss
      | none =>
          simp only [hss] at hstep
          cases sg with
          | ret =>
              cases f with
              | frame targets tenv results defers fr =>
                  rcases hf with ⟨rfl, henv, htgts, hres⟩
                  exact stepFrameExit_inner_frame ctx s s' choices choices' lbl targets tenv results kRest kOuter fr c'
                    hOuter henv htgts hres hkTail hcl hstep
              | _ => simp at hstep
          | _ => simp at hstep

/-- Predicate stating an `n`-step execution stays inside the cut body
(never taking a step *from* an `AtCutExit` configuration). -/
inductive CutExec (ctx : ProgramCtx) (baseSize : Nat) (kOuter : Cont) :
    Nat → Store → Config → Choices → Store → Config → Choices → Prop where
  | zero (s : Store) (c : Config) (ch : Choices) :
      CutExec ctx baseSize kOuter 0 s c ch s c ch
  | step {n : Nat} {s s₁ s₂ : Store} {c c₁ c₂ : Config} {ch ch₁ ch₂ : Choices} {lbl : StepLabel} :
      SeqCutConfig baseSize kOuter c →
      stepFn ctx s c ch = .ok (c₁, s₁, ch₁, lbl) →
      CutExec ctx baseSize kOuter n s₁ c₁ ch₁ s₂ c₂ ch₂ →
      CutExec ctx baseSize kOuter (n + 1) s c ch s₂ c₂ ch₂

/-- **Layer 2 Whole-Body Framing Theorem (`cutExec_frame`):**
Any `n`-step execution inside a global-free sequential cut body preserves every
caller heap cell `< baseSize` and keeps the fresh region `[baseSize, s'.heap.size)`
closed throughout the entire run. -/
theorem cutExec_frame {baseSize : Nat} (ctx : ProgramCtx) (kOuter : Cont)
    (hprog : SeqProgram ctx)
    (hOuter : ValidCutBarrier kOuter)
    {n : Nat} {s s' : Store} {c c' : Config} {ch ch' : Choices}
    (hsize : baseSize ≤ s.heap.size)
    (hcl : FreshRegionClosed baseSize s.heap)
    (hexec : CutExec ctx baseSize kOuter n s c ch s' c' ch') :
    HeapExtends baseSize s.heap s'.heap ∧
    FreshRegionClosed baseSize s'.heap := by
  induction hexec with
  | zero _ _ _ => exact ⟨HeapExtends.refl _ _, hcl⟩
  | step hc hstep _ ih =>
      have r1 := stepFn_cut_frame ctx kOuter hprog hOuter _ _ _ _ _ _ _ hsize hcl hc hstep
      have r2 := ih (Nat.le_trans hsize r1.1.size_le) r1.2.1
      exact ⟨r1.1.trans r2.1, r2.2⟩

private theorem onEntry_copyByValue_preserves_notPayload (ctx : ProgramCtx) (cut : FuncId)
    (pers pers' : PersistentState) (body : Stmt) (frameEnv : LocalEnv)
    (targets : List (TargetShape × List GoCore.Expr)) (tenv : LocalEnv)
    (resultLocs : List Loc) (defers : List (GoValue × List GoValue))
    (fid : FuncId) (k : Cont)
    (s s' : Store) (saved : SavedInvocation) (i : Nat)
    (hglob : ctx.globals.size ≤ s.heap.size)
    (hparams : ∀ loc ∈ entryParamLocs ctx cut frameEnv resultLocs,
      (Footprint.locBaseAddr loc).id < s.heap.size)
    (hi : i < s.heap.size)
    (hnp : ∀ cell, s.heap[i]? = some cell → NotPayload cell)
    (h : onEntry ctx .copyByValue cut pers
      (.exec body frameEnv (Frame.frame targets tenv resultLocs defers fid :: k)) s =
      .ok (s', saved, pers')) :
    ∀ cell, s'.heap[i]? = some cell → NotPayload cell := by
  unfold onEntry at h
  have hneqShared : (GlobalPolicy.isolatePerCall != GlobalPolicy.shared) = true := rfl
  have heqCopy : (TransportPolicy.copyByValue == TransportPolicy.copyByValue) = true := rfl
  simp only [BoundaryModel.copyByValue, hneqShared, heqCopy, ↓reduceIte, bind, Except.bind] at h
  cases hg : copyCellsInPlace .copyEnvironment { store := s } (globalLocList 0 ctx.globals.size) with
  | error e => simp [hg] at h
  | ok st1 =>
      simp only [hg] at h
      have hglobLt : ∀ loc ∈ globalLocList 0 ctx.globals.size, (Footprint.locBaseAddr loc).id < s.heap.size := by
        intro loc hl
        have := globalLocList_lt 0 ctx.globals.size loc hl
        omega
      have rg := copyCellsInPlace_sound (globalLocList 0 ctx.globals.size)
        (Nat.le_refl _) (MemoFresh.nil _) (FreshRegionClosed.of_size s.heap) hglobLt hg
      have hnp1 := copyCellsInPlace_preserves_notPayload (globalLocList 0 ctx.globals.size)
        (Nat.le_refl _) (MemoFresh.nil _) (FreshRegionClosed.of_size s.heap) hglobLt hi hnp hg
      split at h
      · simp at h
      · rename_i st2 hp
        have hp' : copyCellsInPlace .copyEnvironment st1 (entryParamLocs ctx cut frameEnv resultLocs) = .ok st2 := by
          unfold entryParamLocs
          cases hfind : findFunctionIn? ctx.program.funcs cut <;> simpa [hfind] using hp
        simp only [Except.ok.injEq, Prod.mk.injEq] at h
        rcases h with ⟨rfl, rfl, rfl⟩
        exact copyCellsInPlace_preserves_notPayload (entryParamLocs ctx cut frameEnv resultLocs)
          rg.1 rg.2.1 rg.2.2.1 hparams hi hnp1 hp'

private theorem valueFresh_of_reachable_ge {baseSize enteredSize : Nat} {h : Heap}
    (hge : baseSize ≤ enteredSize) :
    ∀ w : GoValue,
      (∀ dst, ValueReachable h w dst → enteredSize ≤ dst.id) →
      ValueFresh baseSize w
  | .unit, _ | .bool _, _ | .int _ _, _ | .float _ _, _ | .string _, _ | .nil, _ | .syncData _, _ => by
      simp [ValueFresh]
  | .addr l, hw => by
      simp only [ValueFresh]
      have := hw (Footprint.locBaseAddr l) ⟨Footprint.locBaseAddr l, by simp [ValueRef], .refl _⟩
      exact Nat.le_trans hge this
  | .interface _ inner, hw => by
      simp only [ValueFresh]
      exact valueFresh_of_reachable_ge hge inner (fun d ⟨r, hr, hp⟩ => hw d ⟨r, by simpa [ValueRef] using hr, hp⟩)
  | .struct _ fs, hw => by
      simp only [ValueFresh]
      intro p hp
      exact valueFresh_of_reachable_ge hge p.2
        (fun d ⟨r, hr, hp'⟩ => hw d ⟨r, by simp only [ValueRef]; exact ⟨p, hp, hr⟩, hp'⟩)
  | .array es, hw => by
      simp only [ValueFresh]
      intro e he
      exact valueFresh_of_reachable_ge hge e
        (fun d ⟨r, hr, hp'⟩ => hw d ⟨r, by simp only [ValueRef]; exact ⟨e, he, hr⟩, hp'⟩)
  | .slice sv, hw => by
      simp only [ValueFresh]
      intro l hl
      have := hw (Footprint.locBaseAddr l) ⟨Footprint.locBaseAddr l, by simp only [ValueRef]; exact ⟨l, hl, rfl⟩, .refl _⟩
      exact Nat.le_trans hge this
  | .map mv, hw => by
      simp only [ValueFresh]
      intro l hl
      have := hw (Footprint.locBaseAddr l) ⟨Footprint.locBaseAddr l, by simp only [ValueRef]; exact ⟨l, hl, rfl⟩, .refl _⟩
      exact Nat.le_trans hge this
  | .chan cv, hw => by
      simp only [ValueFresh]
      intro l hl
      have := hw (Footprint.locBaseAddr l) ⟨Footprint.locBaseAddr l, by simp only [ValueRef]; exact ⟨l, hl, rfl⟩, .refl _⟩
      exact Nat.le_trans hge this
  | .funcVal _ cap, hw => by
      simp only [ValueFresh]
      intro c hc
      exact valueFresh_of_reachable_ge hge c
        (fun d ⟨r, hr, hp'⟩ => hw d ⟨r, by simp only [ValueRef]; exact ⟨c, hc, hr⟩, hp'⟩)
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

private theorem valueFresh_weaken {b1 b2 : Nat} (hge : b1 ≤ b2) :
    ∀ w : GoValue, ValueFresh b2 w → ValueFresh b1 w
  | .unit, _ | .bool _, _ | .int _ _, _ | .float _ _, _ | .string _, _ | .nil, _ | .syncData _, _ => by
      simp [ValueFresh]
  | .addr _, hw => by
      simp only [ValueFresh] at hw ⊢
      exact Nat.le_trans hge hw
  | .interface _ inner, hw => by
      simp only [ValueFresh] at hw ⊢
      exact valueFresh_weaken hge inner hw
  | .struct _ fs, hw => by
      simp only [ValueFresh] at hw ⊢
      intro p hp
      exact valueFresh_weaken hge p.2 (hw p hp)
  | .array es, hw => by
      simp only [ValueFresh] at hw ⊢
      intro e he
      exact valueFresh_weaken hge e (hw e he)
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
      exact valueFresh_weaken hge c (hw c hc)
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

/-- **Layer 1 + Layer 2 Bridge (`onEntry_then_body_frame`):**
Starting from a caller store `sBeforeEntry` (`baseSize = sBeforeEntry.heap.size`),
suppose:
1. GoCore enters the cut frame (`enterFrame` allocates fresh parameter and result
   cells `≥ baseSize`, producing `sEntered` with `frameEnv` and `resultLocs`);
2. `Boundary.onEntry` runs under `BoundaryModel.copyByValue` (Layer 1) to isolate
   all parameters and globals, producing `sAfterEntry`;
3. The cut body executes for `n` steps inside the global-free sequential fragment
   (`CutExec`, Layer 2), reaching `(sFinal, cFinal)`.

Then **every** pre-existing caller heap cell `i < sBeforeEntry.heap.size` outside
package globals (`i ≥ ctx.globals.size`) is **completely unchanged** in `sFinal`
(`sFinal.heap[i]? = sBeforeEntry.heap[i]?`), and `FreshRegionClosed sBeforeEntry.heap.size sFinal.heap`
holds at exit! -/
theorem onEntry_then_body_frame (ctx : ProgramCtx) (cut : FuncId) (fn : Func)
    (hprog : SeqProgram ctx)
    (hfn : findFunctionIn? ctx.program.funcs cut = some fn)
    (pers pers' : PersistentState) (saved : SavedInvocation)
    (targets : List (TargetShape × List GoCore.Expr)) (tenv : LocalEnv)
    (kCaller : Cont)
    (sBeforeEntry sEntered sAfterEntry sFinal : Store)
    (frameEnv : LocalEnv) (resultLocs : List Loc)
    (cFinal : Config) (ch chFinal : Choices) (n : Nat)
    (hglob : ctx.globals.size ≤ sBeforeEntry.heap.size)
    (hEnteredExt : HeapExtends sBeforeEntry.heap.size sBeforeEntry.heap sEntered.heap)
    (hFrameEnvFresh : EnvFresh sBeforeEntry.heap.size frameEnv)
    (hParamsLt : ∀ loc ∈ entryParamLocs ctx cut frameEnv resultLocs,
      (Footprint.locBaseAddr loc).id < sEntered.heap.size)
    (hParamCellsNotPayload : ∀ loc ∈ entryParamLocs ctx cut frameEnv resultLocs,
      ∀ cell, sEntered.heap[(Footprint.locBaseAddr loc).id]? = some cell → NotPayload cell)
    (hNonParamFresh : ∀ i : Nat, sBeforeEntry.heap.size ≤ i → i < sEntered.heap.size →
      ¬ inLocIds i (entryParamLocs ctx cut frameEnv resultLocs) →
      ∀ cell, sEntered.heap[i]? = some cell → CellFresh sBeforeEntry.heap.size cell)
    (hEntry : onEntry ctx .copyByValue cut pers
      (.exec fn.body frameEnv (Frame.frame targets tenv resultLocs [] fn.id :: kCaller)) sEntered =
      .ok (sAfterEntry, saved, pers'))
    (hExec : CutExec ctx sBeforeEntry.heap.size
      (Frame.frame targets tenv resultLocs [] fn.id :: kCaller) n
      sAfterEntry (.exec fn.body frameEnv (Frame.frame targets tenv resultLocs [] fn.id :: kCaller)) ch
      sFinal cFinal chFinal) :
    FreshRegionClosed sBeforeEntry.heap.size sFinal.heap ∧
    (∀ i : Nat, i < sBeforeEntry.heap.size → ctx.globals.size ≤ i →
      sFinal.heap[i]? = sBeforeEntry.heap[i]?) := by
  have hGlobLeEntered : ctx.globals.size ≤ sEntered.heap.size :=
    Nat.le_trans hglob hEnteredExt.size_le
  have rEntry := onEntry_copyByValue_sound ctx cut pers pers' fn.body frameEnv targets tenv
    resultLocs [] fn.id kCaller sEntered sAfterEntry saved hGlobLeEntered hParamsLt hEntry
  -- Show FreshRegionClosed at `sBeforeEntry.heap.size` in `sAfterEntry.heap`
  have hClAfter : FreshRegionClosed sBeforeEntry.heap.size sAfterEntry.heap := by
    intro i hi _ cell hget
    by_cases hlt : i < sEntered.heap.size
    · by_cases hParam : inLocIds i (entryParamLocs ctx cut frameEnv resultLocs)
      · rcases hParam with ⟨loc, hlocMem, hlocId⟩
        cases cell with
        | dead => trivial
        | value ty v' =>
            rw [← hlocId] at hget
            have hreach := rEntry.2.2.2 loc hlocMem ty v' hget
            exact valueFresh_of_reachable_ge hEnteredExt.size_le v' hreach
        | mapPayload _ _ | chanPayload _ _ _ =>
            have hnpEntered : ∀ c0, sEntered.heap[i]? = some c0 → NotPayload c0 := by
              rw [← hlocId]
              exact hParamCellsNotPayload loc hlocMem
            have hnpAfter := onEntry_copyByValue_preserves_notPayload ctx cut pers pers'
              fn.body frameEnv targets tenv resultLocs [] fn.id kCaller
              sEntered sAfterEntry saved i hGlobLeEntered hParamsLt hlt hnpEntered hEntry _ hget
            exact False.elim hnpAfter
      · have hgeGlob : ctx.globals.size ≤ i := Nat.le_trans hglob hi
        rw [rEntry.2.2.1 i hlt hgeGlob hParam] at hget
        exact hNonParamFresh i hi hlt hParam cell hget
    · have hgeEnt : sEntered.heap.size ≤ i := Nat.le_of_not_lt hlt
      have hcfEnt := rEntry.2.1 i hgeEnt (by simp) cell hget
      cases cell with
      | dead => trivial
      | value _ v => exact valueFresh_weaken hEnteredExt.size_le v hcfEnt
      | mapPayload es _ =>
          intro e he
          exact ⟨valueFresh_weaken hEnteredExt.size_le _ (hcfEnt e he).1,
                 valueFresh_weaken hEnteredExt.size_le _ (hcfEnt e he).2⟩
      | chanPayload vs _ _ =>
          intro v hv
          exact valueFresh_weaken hEnteredExt.size_le v (hcfEnt v hv)
  have rBody := cutExec_frame ctx (Frame.frame targets tenv resultLocs [] fn.id :: kCaller)
    hprog trivial (Nat.le_trans hEnteredExt.size_le rEntry.1) hClAfter hExec
  refine ⟨rBody.2, ?_⟩
  intro i hi hgeGlob
  have hNotParam : ¬ inLocIds i (entryParamLocs ctx cut frameEnv resultLocs) := by
    rintro ⟨loc, hlocMem, hlocId⟩
    have hlocFresh : LocFresh sBeforeEntry.heap.size loc := by
      unfold entryParamLocs at hlocMem
      rw [hfn] at hlocMem
      suffices ∀ ps, loc ∈ paramLocsOf frameEnv ps → LocFresh sBeforeEntry.heap.size loc from
        this fn.args.toList hlocMem
      intro ps
      induction ps with
      | nil => intro hm; simp [paramLocsOf] at hm
      | cons p rest ih =>
          intro hm
          unfold paramLocsOf at hm
          cases hl : frameEnv.lookup p.id with
          | none => simp [hl] at hm; exact ih hm
          | some l =>
              simp [hl] at hm
              rcases hm with rfl | htail
              · exact hFrameEnvFresh.lookup hl
              · exact ih htail
    unfold LocFresh at hlocFresh
    omega
  rw [rBody.1.preserved i hi]
  rw [rEntry.2.2.1 i (Nat.lt_of_lt_of_le hi hEnteredExt.size_le) hgeGlob hNotParam]
  exact hEnteredExt.preserved i hi

end Monolift.CutFraming

import Monolift.Boundary

namespace Monolift.BoundaryProofs

open GoLean GoLean.GoCore GoLean.GoCore.Machine
open Monolift.Boundary

/-!
Kernel-checked safety properties proved directly over the executable
`Monolift.Boundary` definitions (zero `sorry`, zero custom axioms).

Key theorems:
1. `copyValue_preserves_caller_heap`: copying a value graph never modifies any
   pre-existing heap cell at index `< s.heap.size`.
2. `copyValue_disjoint_from_caller`: every heap reference in a copied value
   points strictly to a fresh cell (`≥ s.heap.size`), severing aliasing with
   the caller heap.
3. `copyValue_refuses_chan`: channels fail closed under boundary copying.
4. `copyValue_refuses_closure_when_strict`: closures fail closed under
   `ClosurePolicy.refuse`.
5. `deliverError_requires_error_channel`: `deliverError` returns `none`
   whenever the cut function lacks a trailing `error` return slot.
-/

/-- `h₂` extends `h₁` without mutating any pre-existing cell `< baseSize`. -/
structure HeapExtends (baseSize : Nat) (h₁ h₂ : Heap) : Prop where
  size_le : h₁.size ≤ h₂.size
  preserved : ∀ i : Nat, i < baseSize → h₂[i]? = h₁[i]?

theorem HeapExtends.refl (baseSize : Nat) (h : Heap) : HeapExtends baseSize h h :=
  ⟨Nat.le_refl _, fun _ _ => rfl⟩

theorem HeapExtends.trans {baseSize : Nat} {h₁ h₂ h₃ : Heap}
    (h12 : HeapExtends baseSize h₁ h₂) (h23 : HeapExtends baseSize h₂ h₃) :
    HeapExtends baseSize h₁ h₃ :=
  ⟨Nat.le_trans h12.size_le h23.size_le,
   fun i hi => (h23.preserved i hi).trans (h12.preserved i hi)⟩

/-- Every target address recorded in a copy memo is fresh (`≥ baseSize`). -/
def MemoFresh (baseSize : Nat) (memo : List (Addr × Addr)) : Prop :=
  ∀ p ∈ memo, baseSize ≤ p.2.id

theorem MemoFresh.nil (baseSize : Nat) : MemoFresh baseSize [] := by
  intro _ h
  cases h

theorem MemoFresh.cons {baseSize : Nat} {oldAddr newAddr : Addr} {memo : List (Addr × Addr)}
    (hnew : baseSize ≤ newAddr.id) (hm : MemoFresh baseSize memo) :
    MemoFresh baseSize ((oldAddr, newAddr) :: memo) := by
  intro p hp
  rcases List.mem_cons.mp hp with rfl | hmem
  · exact hnew
  · exact hm p hmem

theorem lookupMemo_fresh {baseSize : Nat} {memo : List (Addr × Addr)} {oldAddr newAddr : Addr}
    (hm : MemoFresh baseSize memo) (hl : lookupMemo memo oldAddr = some newAddr) :
    baseSize ≤ newAddr.id := by
  induction memo with
  | nil => simp [lookupMemo] at hl
  | cons p rest ih =>
      rcases p with ⟨a, b⟩
      simp only [lookupMemo] at hl
      split at hl
      · cases hl
        exact hm _ (List.mem_cons_self ..)
      · exact ih (fun q hq => hm q (List.mem_cons_of_mem _ hq)) hl

/-- Replacing the base address of any location sets its `locBaseAddr` to `newAddr`. -/
theorem locBaseAddr_replaceBaseAddr (newAddr : Addr) (loc : Loc) :
    Footprint.locBaseAddr (replaceBaseAddr newAddr loc) = newAddr := by
  induction loc with
  | base _ => rfl
  | field b _ _ ih => exact ih
  | index b _ ih => exact ih

/-- Every heap reference directly contained in `v` targets a fresh address `≥ baseSize`. -/
def ValueFresh (baseSize : Nat) : GoValue → Prop
  | .unit | .bool _ | .int _ _ | .float _ _ | .string _ | .nil | .syncData _ => True
  | .addr loc => baseSize ≤ (Footprint.locBaseAddr loc).id
  | .interface _ inner => ValueFresh baseSize inner
  | .struct _ fields => ∀ p ∈ fields.toList, ValueFresh baseSize p.2
  | .array elems => ∀ e ∈ elems.toList, ValueFresh baseSize e
  | .slice sv => ∀ loc, sv.base = some loc → baseSize ≤ (Footprint.locBaseAddr loc).id
  | .map mv => ∀ loc, mv.base = some loc → baseSize ≤ (Footprint.locBaseAddr loc).id
  | .chan cv => ∀ loc, cv.base = some loc → baseSize ≤ (Footprint.locBaseAddr loc).id
  | .funcVal _ captured => ∀ c ∈ captured, ValueFresh baseSize c
termination_by v => sizeOf v
decreasing_by
  · simp_wf; omega
  · simp_wf
    cases fields with
    | mk l =>
        have hlt := List.sizeOf_lt_of_mem ‹_›
        rcases p with ⟨k, val⟩
        simp only [Array.mk.sizeOf_spec, Prod.mk.sizeOf_spec] at hlt ⊢
        omega
  · simp_wf
    cases elems with
    | mk l =>
        have hlt := List.sizeOf_lt_of_mem ‹_›
        simp only [Array.mk.sizeOf_spec] at hlt ⊢
        omega
  · simp_wf
    have hlt := List.sizeOf_lt_of_mem ‹_›
    omega

/-- Allocating a new cell preserves all existing cells `< baseSize` when
`baseSize ≤ s.heap.size`, and yields a fresh base address `≥ baseSize`. -/
theorem allocCell_extends {baseSize : Nat} {s : Store} {cell : HeapCell}
    (hsize : baseSize ≤ s.heap.size) :
    let res := s.allocCell cell
    HeapExtends baseSize s.heap res.2.heap ∧
    baseSize ≤ (Footprint.locBaseAddr res.1).id := by
  refine ⟨⟨?_, ?_⟩, ?_⟩
  · simp [Store.allocCell]
  · intro i hi
    have hlt : i < s.heap.size := Nat.lt_of_lt_of_le hi hsize
    simp [Store.allocCell, Array.getElem?_push_lt hlt]
  · simpa [Store.allocCell, Footprint.locBaseAddr] using hsize

/-- Updating a fresh cell (`baseSize ≤ a.id`) preserves all caller cells `< baseSize`. -/
theorem updateCell_fresh_extends {baseSize : Nat} {s s' : Store} {a : Addr}
    {f : HeapCell → Except Stop HeapCell}
    (ha : baseSize ≤ a.id) (hu : s.updateCell a f = .ok s') :
    HeapExtends baseSize s.heap s'.heap := by
  unfold Store.updateCell at hu
  split at hu
  · rename_i hlt
    cases hf : f s.heap[a.id] with
    | error e => simp [hf, bind, Except.bind] at hu
    | ok cell' =>
        simp [hf, bind, Except.bind] at hu
        cases hu
        refine ⟨by simp, ?_⟩
        intro i hi
        have hne : a.id ≠ i := Nat.ne_of_gt (Nat.lt_of_lt_of_le hi ha)
        simp [hne]
  · simp at hu

/-- Core mutual induction theorem over `fuel`: all five mutually recursive
copy functions preserve caller cells `< baseSize`, preserve `MemoFresh`, and
produce strictly fresh target addresses / values. -/
theorem copy_all_sound (baseSize : Nat) (closures : ClosurePolicy) :
    ∀ fuel : Nat,
      (∀ st oldAddr newAddr st',
        baseSize ≤ st.store.heap.size →
        MemoFresh baseSize st.memo →
        copyCell fuel closures st oldAddr = .ok (newAddr, st') →
        HeapExtends baseSize st.store.heap st'.store.heap ∧
        MemoFresh baseSize st'.memo ∧
        baseSize ≤ newAddr.id) ∧
      (∀ st v v' st',
        baseSize ≤ st.store.heap.size →
        MemoFresh baseSize st.memo →
        copyValue fuel closures st v = .ok (v', st') →
        HeapExtends baseSize st.store.heap st'.store.heap ∧
        MemoFresh baseSize st'.memo ∧
        ValueFresh baseSize v') ∧
      (∀ st vs vs' st',
        baseSize ≤ st.store.heap.size →
        MemoFresh baseSize st.memo →
        copyValueList fuel closures st vs = .ok (vs', st') →
        HeapExtends baseSize st.store.heap st'.store.heap ∧
        MemoFresh baseSize st'.memo ∧
        (∀ e ∈ vs', ValueFresh baseSize e)) ∧
      (∀ st fs fs' st',
        baseSize ≤ st.store.heap.size →
        MemoFresh baseSize st.memo →
        copyStructFields fuel closures st fs = .ok (fs', st') →
        HeapExtends baseSize st.store.heap st'.store.heap ∧
        MemoFresh baseSize st'.memo ∧
        (∀ p ∈ fs', ValueFresh baseSize p.2)) ∧
      (∀ st es es' st',
        baseSize ≤ st.store.heap.size →
        MemoFresh baseSize st.memo →
        copyMapEntries fuel closures st es = .ok (es', st') →
        HeapExtends baseSize st.store.heap st'.store.heap ∧
        MemoFresh baseSize st'.memo) := by
  intro fuel
  induction fuel with
  | zero =>
      refine ⟨?_, ?_, ?_, ?_, ?_⟩
      · intro st oldAddr newAddr st' _ hm h
        unfold copyCell at h
        cases hl : lookupMemo st.memo oldAddr with
        | some a =>
            simp [hl] at h
            rcases h with ⟨rfl, rfl⟩
            exact ⟨HeapExtends.refl _ _, hm, lookupMemo_fresh hm hl⟩
        | none => simp [hl] at h
      · intro st v v' st' _ _ h
        simp [copyValue] at h
      · intro st vs vs' st' _ hm h
        cases vs with
        | nil =>
            simp [copyValueList] at h
            rcases h with ⟨rfl, rfl⟩
            exact ⟨HeapExtends.refl _ _, hm, fun _ hc => by cases hc⟩
        | cons v rest =>
            simp [copyValueList, copyValue, bind, Except.bind] at h
      · intro st fs fs' st' _ hm h
        cases fs with
        | nil =>
            simp [copyStructFields] at h
            rcases h with ⟨rfl, rfl⟩
            exact ⟨HeapExtends.refl _ _, hm, fun _ hc => by cases hc⟩
        | cons p rest =>
            rcases p with ⟨name, v⟩
            simp [copyStructFields, copyValue, bind, Except.bind] at h
      · intro st es es' st' _ hm h
        cases es with
        | nil =>
            simp [copyMapEntries] at h
            rcases h with ⟨rfl, rfl⟩
            exact ⟨HeapExtends.refl _ _, hm⟩
        | cons e rest =>
            rcases e with ⟨id, k, v⟩
            simp [copyMapEntries, copyValue, bind, Except.bind] at h
  | succ fuel' ih =>
      rcases ih with ⟨ihCell, ihVal, ihList, ihFields, ihMap⟩
      have hCell :
          ∀ st oldAddr newAddr st',
            baseSize ≤ st.store.heap.size →
            MemoFresh baseSize st.memo →
            copyCell (fuel' + 1) closures st oldAddr = .ok (newAddr, st') →
            HeapExtends baseSize st.store.heap st'.store.heap ∧
            MemoFresh baseSize st'.memo ∧
            baseSize ≤ newAddr.id := by
        intro st oldAddr newAddr st' hsize hm h
        unfold copyCell at h
        cases hl : lookupMemo st.memo oldAddr with
        | some a =>
            simp [hl] at h
            rcases h with ⟨rfl, rfl⟩
            exact ⟨HeapExtends.refl _ _, hm, lookupMemo_fresh hm hl⟩
        | none =>
            simp only [hl] at h
            cases hlu : Heap.lookup st.store.heap (.base oldAddr) with
            | none => simp [hlu] at h
            | some cell =>
                simp only [hlu] at h
                cases cell with
                | dead =>
                    simp only [Except.ok.injEq, Prod.mk.injEq] at h
                    rcases h with ⟨rfl, rfl⟩
                    have ha := allocCell_extends (cell := .dead) hsize
                    exact ⟨ha.1, MemoFresh.cons ha.2 hm, ha.2⟩
                | chanPayload _ _ _ =>
                    simp at h
                | value ty v =>
                    dsimp only at h
                    have ha := allocCell_extends (cell := .value ty v) hsize
                    let allocRes := st.store.allocCell (.value ty v)
                    let aNew := Footprint.locBaseAddr allocRes.1
                    let st1 : CopyState := { store := allocRes.2, memo := (oldAddr, aNew) :: st.memo }
                    have h1Size : baseSize ≤ st1.store.heap.size := Nat.le_trans hsize ha.1.size_le
                    have h1Memo : MemoFresh baseSize st1.memo := MemoFresh.cons ha.2 hm
                    cases hcv : copyValue fuel' closures st1 v with
                    | error e => simp [st1, aNew, allocRes, hcv, bind, Except.bind] at h
                    | ok pair =>
                        rcases pair with ⟨v', st2⟩
                        simp only [show copyValue fuel' closures
                            { store := (st.store.allocCell (.value ty v)).2,
                              memo := (oldAddr, Footprint.locBaseAddr (st.store.allocCell (.value ty v)).1) :: st.memo }
                            v = .ok (v', st2) from hcv, bind, Except.bind] at h
                        have hv := ihVal st1 v v' st2 h1Size h1Memo hcv
                        cases hup : st2.store.updateCell aNew (fun _ => .ok (.value ty v')) with
                        | error e => simp [aNew, allocRes, hup] at h
                        | ok s3 =>
                            simp only [show st2.store.updateCell
                                (Footprint.locBaseAddr (st.store.allocCell (.value ty v)).1)
                                (fun _ => .ok (.value ty v')) = .ok s3 from hup,
                                Except.ok.injEq, Prod.mk.injEq] at h
                            rcases h with ⟨rfl, rfl⟩
                            have hu := updateCell_fresh_extends ha.2 hup
                            exact ⟨(ha.1.trans hv.1).trans hu, hv.2.1, ha.2⟩
                | mapPayload entries nextId =>
                    dsimp only at h
                    have ha := allocCell_extends (cell := .mapPayload #[] nextId) hsize
                    let allocRes := st.store.allocCell (.mapPayload #[] nextId)
                    let aNew := Footprint.locBaseAddr allocRes.1
                    let st1 : CopyState := { store := allocRes.2, memo := (oldAddr, aNew) :: st.memo }
                    have h1Size : baseSize ≤ st1.store.heap.size := Nat.le_trans hsize ha.1.size_le
                    have h1Memo : MemoFresh baseSize st1.memo := MemoFresh.cons ha.2 hm
                    cases hcm : copyMapEntries fuel' closures st1 entries.toList with
                    | error e => simp [st1, aNew, allocRes, hcm, bind, Except.bind] at h
                    | ok pair =>
                        rcases pair with ⟨entries', st2⟩
                        simp only [show copyMapEntries fuel' closures
                            { store := (st.store.allocCell (.mapPayload #[] nextId)).2,
                              memo := (oldAddr, Footprint.locBaseAddr (st.store.allocCell (.mapPayload #[] nextId)).1) :: st.memo }
                            entries.toList = .ok (entries', st2) from hcm, bind, Except.bind] at h
                        have hmap := ihMap st1 entries.toList entries' st2 h1Size h1Memo hcm
                        cases hup : st2.store.updateCell aNew (fun _ => .ok (.mapPayload entries'.toArray nextId)) with
                        | error e => simp [aNew, allocRes, hup] at h
                        | ok s3 =>
                            simp only [show st2.store.updateCell
                                (Footprint.locBaseAddr (st.store.allocCell (.mapPayload #[] nextId)).1)
                                (fun _ => .ok (.mapPayload entries'.toArray nextId)) = .ok s3 from hup,
                                Except.ok.injEq, Prod.mk.injEq] at h
                            rcases h with ⟨rfl, rfl⟩
                            have hu := updateCell_fresh_extends ha.2 hup
                            exact ⟨(ha.1.trans hmap.1).trans hu, hmap.2, ha.2⟩
      have hVal :
          ∀ st v v' st',
            baseSize ≤ st.store.heap.size →
            MemoFresh baseSize st.memo →
            copyValue (fuel' + 1) closures st v = .ok (v', st') →
            HeapExtends baseSize st.store.heap st'.store.heap ∧
            MemoFresh baseSize st'.memo ∧
            ValueFresh baseSize v' := by
        intro st v v' st' hsize hm h
        unfold copyValue at h
        cases v with
        | unit | bool _ | int _ _ | float _ _ | string _ | nil | syncData _ =>
            simp only [Except.ok.injEq, Prod.mk.injEq] at h
            rcases h with ⟨rfl, rfl⟩
            exact ⟨HeapExtends.refl _ _, hm, by simp [ValueFresh]⟩
        | addr loc =>
            dsimp only at h
            cases hc : copyCell fuel' closures st (Footprint.locBaseAddr loc) with
            | error e => simp [hc, bind, Except.bind] at h
            | ok pair =>
                rcases pair with ⟨newAddr, st1⟩
                simp only [hc, bind, Except.bind, Except.ok.injEq, Prod.mk.injEq] at h
                rcases h with ⟨rfl, rfl⟩
                have hr := ihCell st (Footprint.locBaseAddr loc) newAddr st1 hsize hm hc
                refine ⟨hr.1, hr.2.1, ?_⟩
                simpa [ValueFresh, locBaseAddr_replaceBaseAddr] using hr.2.2
        | interface dyn inner =>
            dsimp only at h
            cases hc : copyValue fuel' closures st inner with
            | error e => simp [hc, bind, Except.bind] at h
            | ok pair =>
                rcases pair with ⟨inner', st1⟩
                simp only [hc, bind, Except.bind, Except.ok.injEq, Prod.mk.injEq] at h
                rcases h with ⟨rfl, rfl⟩
                have hr := ihVal st inner inner' st1 hsize hm hc
                exact ⟨hr.1, hr.2.1, by simpa [ValueFresh] using hr.2.2⟩
        | struct tid fields =>
            dsimp only at h
            cases hc : copyStructFields fuel' closures st fields.toList with
            | error e => simp [hc, bind, Except.bind] at h
            | ok pair =>
                rcases pair with ⟨fields', st1⟩
                simp only [hc, bind, Except.bind, Except.ok.injEq, Prod.mk.injEq] at h
                rcases h with ⟨rfl, rfl⟩
                have hr := ihFields st fields.toList fields' st1 hsize hm hc
                refine ⟨hr.1, hr.2.1, ?_⟩
                simpa [ValueFresh] using hr.2.2
        | array elems =>
            dsimp only at h
            cases hc : copyValueList fuel' closures st elems.toList with
            | error e => simp [hc, bind, Except.bind] at h
            | ok pair =>
                rcases pair with ⟨elems', st1⟩
                simp only [hc, bind, Except.bind, Except.ok.injEq, Prod.mk.injEq] at h
                rcases h with ⟨rfl, rfl⟩
                have hr := ihList st elems.toList elems' st1 hsize hm hc
                refine ⟨hr.1, hr.2.1, ?_⟩
                simpa [ValueFresh] using hr.2.2
        | slice sv =>
            dsimp only at h
            cases hbase : sv.base with
            | none =>
                simp only [hbase, Except.ok.injEq, Prod.mk.injEq] at h
                rcases h with ⟨rfl, rfl⟩
                refine ⟨HeapExtends.refl _ _, hm, ?_⟩
                simp [ValueFresh, hbase]
            | some loc =>
                simp only [hbase] at h
                cases hc : copyCell fuel' closures st (Footprint.locBaseAddr loc) with
                | error e => simp [hc, bind, Except.bind] at h
                | ok pair =>
                    rcases pair with ⟨newAddr, st1⟩
                    simp only [hc, bind, Except.bind, Except.ok.injEq, Prod.mk.injEq] at h
                    rcases h with ⟨rfl, rfl⟩
                    have hr := ihCell st (Footprint.locBaseAddr loc) newAddr st1 hsize hm hc
                    refine ⟨hr.1, hr.2.1, ?_⟩
                    simp [ValueFresh, locBaseAddr_replaceBaseAddr, hr.2.2]
        | map mv =>
            dsimp only at h
            cases hbase : mv.base with
            | none =>
                simp only [hbase, Except.ok.injEq, Prod.mk.injEq] at h
                rcases h with ⟨rfl, rfl⟩
                refine ⟨HeapExtends.refl _ _, hm, ?_⟩
                simp [ValueFresh, hbase]
            | some loc =>
                simp only [hbase] at h
                cases hc : copyCell fuel' closures st (Footprint.locBaseAddr loc) with
                | error e => simp [hc, bind, Except.bind] at h
                | ok pair =>
                    rcases pair with ⟨newAddr, st1⟩
                    simp only [hc, bind, Except.bind, Except.ok.injEq, Prod.mk.injEq] at h
                    rcases h with ⟨rfl, rfl⟩
                    have hr := ihCell st (Footprint.locBaseAddr loc) newAddr st1 hsize hm hc
                    refine ⟨hr.1, hr.2.1, ?_⟩
                    simp [ValueFresh, locBaseAddr_replaceBaseAddr, hr.2.2]
        | chan _ =>
            simp at h
        | funcVal fid captured =>
            dsimp only at h
            cases closures with
            | refuse => simp at h
            | copyEnvironment =>
                dsimp only at h
                cases hc : copyValueList fuel' .copyEnvironment st captured with
                | error e => simp [hc, bind, Except.bind] at h
                | ok pair =>
                    rcases pair with ⟨captured', st1⟩
                    simp only [hc, bind, Except.bind, Except.ok.injEq, Prod.mk.injEq] at h
                    rcases h with ⟨rfl, rfl⟩
                    have hr := ihList st captured captured' st1 hsize hm hc
                    exact ⟨hr.1, hr.2.1, by simpa [ValueFresh] using hr.2.2⟩
      have hList :
          ∀ st vs vs' st',
            baseSize ≤ st.store.heap.size →
            MemoFresh baseSize st.memo →
            copyValueList (fuel' + 1) closures st vs = .ok (vs', st') →
            HeapExtends baseSize st.store.heap st'.store.heap ∧
            MemoFresh baseSize st'.memo ∧
            (∀ e ∈ vs', ValueFresh baseSize e) := by
        intro st vs
        induction vs generalizing st with
        | nil =>
            intro vs' st' _ hm h
            simp [copyValueList] at h
            rcases h with ⟨rfl, rfl⟩
            exact ⟨HeapExtends.refl _ _, hm, fun _ hc => by cases hc⟩
        | cons v rest ihv =>
            intro vs' st' hsize hm h
            unfold copyValueList at h
            cases hv : copyValue (fuel' + 1) closures st v with
            | error e => simp [hv, bind, Except.bind] at h
            | ok pair1 =>
                rcases pair1 with ⟨v', st1⟩
                simp only [hv, bind, Except.bind] at h
                have r1 := hVal st v v' st1 hsize hm hv
                have h1Size : baseSize ≤ st1.store.heap.size := Nat.le_trans hsize r1.1.size_le
                cases hr : copyValueList (fuel' + 1) closures st1 rest with
                | error e => simp [hr] at h
                | ok pair2 =>
                    rcases pair2 with ⟨rest', st2⟩
                    simp only [hr, Except.ok.injEq, Prod.mk.injEq] at h
                    rcases h with ⟨rfl, rfl⟩
                    have r2 := ihv st1 rest' st2 h1Size r1.2.1 hr
                    refine ⟨r1.1.trans r2.1, r2.2.1, ?_⟩
                    intro e he
                    rcases List.mem_cons.mp he with rfl | hmem
                    · exact r1.2.2
                    · exact r2.2.2 e hmem
      have hFields :
          ∀ st fs fs' st',
            baseSize ≤ st.store.heap.size →
            MemoFresh baseSize st.memo →
            copyStructFields (fuel' + 1) closures st fs = .ok (fs', st') →
            HeapExtends baseSize st.store.heap st'.store.heap ∧
            MemoFresh baseSize st'.memo ∧
            (∀ p ∈ fs', ValueFresh baseSize p.2) := by
        intro st fs
        induction fs generalizing st with
        | nil =>
            intro fs' st' _ hm h
            simp [copyStructFields] at h
            rcases h with ⟨rfl, rfl⟩
            exact ⟨HeapExtends.refl _ _, hm, fun _ hc => by cases hc⟩
        | cons p rest ihf =>
            rcases p with ⟨name, v⟩
            intro fs' st' hsize hm h
            unfold copyStructFields at h
            cases hv : copyValue (fuel' + 1) closures st v with
            | error e => simp [hv, bind, Except.bind] at h
            | ok pair1 =>
                rcases pair1 with ⟨v', st1⟩
                simp only [hv, bind, Except.bind] at h
                have r1 := hVal st v v' st1 hsize hm hv
                have h1Size : baseSize ≤ st1.store.heap.size := Nat.le_trans hsize r1.1.size_le
                cases hr : copyStructFields (fuel' + 1) closures st1 rest with
                | error e => simp [hr] at h
                | ok pair2 =>
                    rcases pair2 with ⟨rest', st2⟩
                    simp only [hr, Except.ok.injEq, Prod.mk.injEq] at h
                    rcases h with ⟨rfl, rfl⟩
                    have r2 := ihf st1 rest' st2 h1Size r1.2.1 hr
                    refine ⟨r1.1.trans r2.1, r2.2.1, ?_⟩
                    intro q hq
                    rcases List.mem_cons.mp hq with rfl | hmem
                    · exact r1.2.2
                    · exact r2.2.2 q hmem
      have hMap :
          ∀ st es es' st',
            baseSize ≤ st.store.heap.size →
            MemoFresh baseSize st.memo →
            copyMapEntries (fuel' + 1) closures st es = .ok (es', st') →
            HeapExtends baseSize st.store.heap st'.store.heap ∧
            MemoFresh baseSize st'.memo := by
        intro st es
        induction es generalizing st with
        | nil =>
            intro es' st' _ hm h
            simp [copyMapEntries] at h
            rcases h with ⟨rfl, rfl⟩
            exact ⟨HeapExtends.refl _ _, hm⟩
        | cons e rest ihm =>
            rcases e with ⟨id, k, v⟩
            intro es' st' hsize hm h
            unfold copyMapEntries at h
            cases hk : copyValue (fuel' + 1) closures st k with
            | error err => simp [hk, bind, Except.bind] at h
            | ok pair1 =>
                rcases pair1 with ⟨k', st1⟩
                simp only [hk, bind, Except.bind] at h
                have r1 := hVal st k k' st1 hsize hm hk
                have h1Size : baseSize ≤ st1.store.heap.size := Nat.le_trans hsize r1.1.size_le
                cases hv : copyValue (fuel' + 1) closures st1 v with
                | error err => simp [hv] at h
                | ok pair2 =>
                    rcases pair2 with ⟨v', st2⟩
                    simp only [hv] at h
                    have r2 := hVal st1 v v' st2 h1Size r1.2.1 hv
                    have h2Size : baseSize ≤ st2.store.heap.size := Nat.le_trans h1Size r2.1.size_le
                    cases hr : copyMapEntries (fuel' + 1) closures st2 rest with
                    | error err => simp [hr] at h
                    | ok pair3 =>
                        rcases pair3 with ⟨rest', st3⟩
                        simp only [hr, Except.ok.injEq, Prod.mk.injEq] at h
                        rcases h with ⟨rfl, rfl⟩
                        have r3 := ihm st2 rest' st3 h2Size r2.2.1 hr
                        exact ⟨(r1.1.trans r2.1).trans r3.1, r3.2⟩
      exact ⟨hCell, hVal, hList, hFields, hMap⟩

/-- **Theorem 1 (Caller-heap preservation):** Deep-copying any GoValue starting
from an empty memo never modifies any pre-existing heap cell `< s.heap.size`. -/
theorem copyValue_preserves_caller_heap (fuel : Nat) (closures : ClosurePolicy)
    (s : Store) (v v' : GoValue) (st' : CopyState)
    (h : copyValue fuel closures { store := s } v = .ok (v', st')) :
    ∀ i : Nat, i < s.heap.size → st'.store.heap[i]? = s.heap[i]? := by
  have hsound := (copy_all_sound s.heap.size closures fuel).2.1
    { store := s } v v' st' (Nat.le_refl _) (MemoFresh.nil _) h
  exact hsound.1.preserved

/-- **Theorem 2 (Freshness / aliasing severance):** Every heap reference
directly inside a copied value `v'` targets a newly allocated cell at index
`≥ s.heap.size`, disjoint from the pre-existing caller heap `[0, s.heap.size)`. -/
theorem copyValue_disjoint_from_caller (fuel : Nat) (closures : ClosurePolicy)
    (s : Store) (v v' : GoValue) (st' : CopyState)
    (h : copyValue fuel closures { store := s } v = .ok (v', st')) :
    ValueFresh s.heap.size v' := by
  have hsound := (copy_all_sound s.heap.size closures fuel).2.1
    { store := s } v v' st' (Nat.le_refl _) (MemoFresh.nil _) h
  exact hsound.2.2

/-- **Theorem 3 (Channel transport fails closed):** For any positive fuel,
copying a channel value always fails with an unsupported refusal. -/
theorem copyValue_refuses_chan (fuel : Nat) (closures : ClosurePolicy)
    (st : CopyState) (cv : ChanValue) :
    copyValue (fuel + 1) closures st (.chan cv) =
      .error (.unsupported "boundary copy: cannot copy channel across cut") := by
  simp [copyValue]

/-- **Theorem 4 (Strict closure policy fails closed):** Under
`ClosurePolicy.refuse`, copying any function/closure value always fails with
an unsupported refusal. -/
theorem copyValue_refuses_closure_when_strict (fuel : Nat) (st : CopyState)
    (fid : FuncId) (captured : List GoValue) :
    copyValue (fuel + 1) .refuse st (.funcVal fid captured) =
      .error (.unsupported s!"boundary copy: cannot serialize closure {fid.key} across cut") := by
  simp [copyValue]

/-- **Theorem 5 (Error-channel guard):** `deliverError` never fabricates an
error result when the cut function lacks a trailing `error` return slot. -/
theorem deliverError_requires_error_channel (ctx : ProgramCtx) (cut : FuncId)
    (phase : String) (c : Config) (s : Store) (fn : Func)
    (hfind : findFunctionIn? ctx.program.funcs cut = some fn)
    (hnoerr : hasErrorChannel ctx fn = false) :
    deliverError ctx cut phase c s = .ok none := by
  simp [deliverError, hfind, hnoerr]

end Monolift.BoundaryProofs

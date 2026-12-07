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
2. `copyValue_disjoint_from_caller`: every heap reference directly inside a
   copied value points to a fresh cell (`≥ s.heap.size`).
3. `copyValue_transitively_disjoint`: every address *transitively reachable*
   in any number of heap hops from a copied value lies in the fresh region
   `≥ s.heap.size`, completely disjoint from the caller heap `[0, s.heap.size)`.
4. `onEntry_copyByValue_preserves_caller_heap` &
   `onEntry_copyByValue_params_transitively_disjoint`: lifts caller-heap
   preservation and transitive heap-graph disjointness to `Boundary.onEntry`
   under `BoundaryModel.copyByValue`.
5. `copyValue_refuses_chan`, `copyValue_refuses_closure_when_strict`,
   `deliverError_requires_error_channel`: explicit refusal guards.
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
    have h1 := List.sizeOf_lt_of_mem ‹p ∈ fields.toList›
    cases fields with | mk l => simp only [Array.mk.sizeOf_spec] at *; cases p; simp only [Prod.mk.sizeOf_spec] at *; omega
  · simp_wf
    have h1 := List.sizeOf_lt_of_mem ‹e ∈ elems.toList›
    cases elems with | mk l => simp only [Array.mk.sizeOf_spec] at *; omega
  · simp_wf
    have h1 := List.sizeOf_lt_of_mem ‹c ∈ captured›
    omega

/-- Every heap reference inside a `HeapCell` targets a fresh address `≥ baseSize`. -/
def CellFresh (baseSize : Nat) : HeapCell → Prop
  | .dead => True
  | .value _ v => ValueFresh baseSize v
  | .mapPayload entries _ =>
      ∀ e ∈ entries.toList, ValueFresh baseSize e.2.1 ∧ ValueFresh baseSize e.2.2
  | .chanPayload vals _ _ =>
      ∀ v ∈ vals.toList, ValueFresh baseSize v

/-- Every freshly allocated cell (`i ≥ baseSize`) outside the currently-being-copied
`pending` list contains only fresh references (`≥ baseSize`). -/
def FreshRegionClosedExcept (baseSize : Nat) (pending : List Addr) (h : Heap) : Prop :=
  ∀ i : Nat, baseSize ≤ i → Addr.mk i ∉ pending → ∀ cell, h[i]? = some cell → CellFresh baseSize cell

/-- Every freshly allocated cell (`i ≥ baseSize`) in `h` contains only fresh
references (`≥ baseSize`), making the fresh region closed under heap traversal. -/
abbrev FreshRegionClosed (baseSize : Nat) (h : Heap) : Prop :=
  FreshRegionClosedExcept baseSize [] h

theorem FreshRegionClosed.of_size (h : Heap) : FreshRegionClosed h.size h := by
  intro i hi _ cell hget
  have hlt : i < h.size := (Array.getElem?_eq_some_iff.mp hget).1
  omega

/-- Direct heap address reference inside a `GoValue`. -/
def ValueRef : GoValue → Addr → Prop
  | .unit, _ | .bool _, _ | .int _ _, _ | .float _ _, _ | .string _, _ | .nil, _ | .syncData _, _ => False
  | .addr loc, a => Footprint.locBaseAddr loc = a
  | .interface _ inner, a => ValueRef inner a
  | .struct _ fields, a => ∃ p, ∃ (_ : p ∈ fields.toList), ValueRef p.2 a
  | .array elems, a => ∃ e, ∃ (_ : e ∈ elems.toList), ValueRef e a
  | .slice sv, a => ∃ loc, sv.base = some loc ∧ Footprint.locBaseAddr loc = a
  | .map mv, a => ∃ loc, mv.base = some loc ∧ Footprint.locBaseAddr loc = a
  | .chan cv, a => ∃ loc, cv.base = some loc ∧ Footprint.locBaseAddr loc = a
  | .funcVal _ captured, a => ∃ c, ∃ (_ : c ∈ captured), ValueRef c a
termination_by v _ => sizeOf v
decreasing_by
  · simp_wf; omega
  · simp_wf
    have h1 := List.sizeOf_lt_of_mem ‹p ∈ fields.toList›
    cases fields with | mk l => simp only [Array.mk.sizeOf_spec] at *; cases p; simp only [Prod.mk.sizeOf_spec] at *; omega
  · simp_wf
    have h1 := List.sizeOf_lt_of_mem ‹e ∈ elems.toList›
    cases elems with | mk l => simp only [Array.mk.sizeOf_spec] at *; omega
  · simp_wf
    have h1 := List.sizeOf_lt_of_mem ‹c ∈ captured›
    omega

/-- Direct heap address reference inside a `HeapCell`. -/
def CellRef : HeapCell → Addr → Prop
  | .dead, _ => False
  | .value _ v, a => ValueRef v a
  | .mapPayload entries _, a => ∃ e ∈ entries.toList, ValueRef e.2.1 a ∨ ValueRef e.2.2 a
  | .chanPayload vals _ _, a => ∃ v ∈ vals.toList, ValueRef v a

/-- Single heap-graph edge `src → dst` in heap `h`. -/
def HeapStep (h : Heap) (src dst : Addr) : Prop :=
  ∃ cell, h[src.id]? = some cell ∧ CellRef cell dst

/-- Reflexive-transitive reachability in heap `h`. -/
inductive HeapReachable (h : Heap) : Addr → Addr → Prop where
  | refl (a : Addr) : HeapReachable h a a
  | step {a b c : Addr} : HeapStep h a b → HeapReachable h b c → HeapReachable h a c

/-- An address `dst` is transitively reachable from value `v` in heap `h`. -/
def ValueReachable (h : Heap) (v : GoValue) (dst : Addr) : Prop :=
  ∃ root, ValueRef v root ∧ HeapReachable h root dst

theorem valueFresh_implies_ref_fresh {baseSize : Nat} :
    ∀ {v : GoValue} {a : Addr}, ValueFresh baseSize v → ValueRef v a → baseSize ≤ a.id
  | .unit, _, _, hr | .bool _, _, _, hr | .int _ _, _, _, hr | .float _ _, _, _, hr
  | .string _, _, _, hr | .nil, _, _, hr | .syncData _, _, _, hr => by
      simp [ValueRef] at hr
  | .addr loc, _, hf, hr => by
      simp only [ValueFresh] at hf
      simp only [ValueRef] at hr
      subst hr
      exact hf
  | .interface _ inner, _, hf, hr => by
      simp only [ValueFresh] at hf
      simp only [ValueRef] at hr
      exact valueFresh_implies_ref_fresh hf hr
  | .struct _ fields, _, hf, hr => by
      simp only [ValueFresh] at hf
      simp only [ValueRef] at hr
      rcases hr with ⟨p, hp, hpr⟩
      exact valueFresh_implies_ref_fresh (hf p hp) hpr
  | .array elems, _, hf, hr => by
      simp only [ValueFresh] at hf
      simp only [ValueRef] at hr
      rcases hr with ⟨e, he, her⟩
      exact valueFresh_implies_ref_fresh (hf e he) her
  | .slice sv, _, hf, hr => by
      simp only [ValueFresh] at hf
      simp only [ValueRef] at hr
      rcases hr with ⟨loc, hbase, rfl⟩
      exact hf loc hbase
  | .map mv, _, hf, hr => by
      simp only [ValueFresh] at hf
      simp only [ValueRef] at hr
      rcases hr with ⟨loc, hbase, rfl⟩
      exact hf loc hbase
  | .chan cv, _, hf, hr => by
      simp only [ValueFresh] at hf
      simp only [ValueRef] at hr
      rcases hr with ⟨loc, hbase, rfl⟩
      exact hf loc hbase
  | .funcVal _ captured, _, hf, hr => by
      simp only [ValueFresh] at hf
      simp only [ValueRef] at hr
      rcases hr with ⟨c, hc, hcr⟩
      exact valueFresh_implies_ref_fresh (hf c hc) hcr
termination_by v _ _ _ => sizeOf v
decreasing_by
  · simp_wf; omega
  · simp_wf
    have h1 := List.sizeOf_lt_of_mem hp
    cases fields with | mk l => simp only [Array.mk.sizeOf_spec] at *; cases p; simp only [Prod.mk.sizeOf_spec] at *; omega
  · simp_wf
    have h1 := List.sizeOf_lt_of_mem he
    cases elems with | mk l => simp only [Array.mk.sizeOf_spec] at *; omega
  · simp_wf
    have h1 := List.sizeOf_lt_of_mem hc
    omega

theorem cellFresh_implies_ref_fresh {baseSize : Nat} {cell : HeapCell} {a : Addr}
    (hf : CellFresh baseSize cell) (hr : CellRef cell a) : baseSize ≤ a.id := by
  cases cell with
  | dead => simp [CellRef] at hr
  | value _ v => exact valueFresh_implies_ref_fresh hf hr
  | mapPayload entries _ =>
      rcases hr with ⟨e, he, hkr | hvr⟩
      · exact valueFresh_implies_ref_fresh (hf e he).1 hkr
      · exact valueFresh_implies_ref_fresh (hf e he).2 hvr
  | chanPayload vals _ _ =>
      rcases hr with ⟨v, hv, hvr⟩
      exact valueFresh_implies_ref_fresh (hf v hv) hvr

/-- If the fresh region `[baseSize, h.size)` is closed, any multi-hop path
starting at a fresh address stays inside `[baseSize, h.size)`. -/
theorem heapReachable_preserves_fresh {baseSize : Nat} {h : Heap}
    (hclosed : FreshRegionClosed baseSize h) {src dst : Addr}
    (hsrc : baseSize ≤ src.id) (hreach : HeapReachable h src dst) :
    baseSize ≤ dst.id := by
  induction hreach with
  | refl _ => exact hsrc
  | step hstep _ ih =>
      rcases hstep with ⟨cell, hget, href⟩
      have hcf := hclosed _ hsrc (by simp) cell hget
      exact ih (cellFresh_implies_ref_fresh hcf href)

/-- Any address transitively reachable from a `ValueFresh` value in a closed
fresh region lies at index `≥ baseSize`. -/
theorem valueReachable_fresh {baseSize : Nat} {h : Heap} {v : GoValue} {dst : Addr}
    (hclosed : FreshRegionClosed baseSize h) (hf : ValueFresh baseSize v)
    (hreach : ValueReachable h v dst) :
    baseSize ≤ dst.id := by
  rcases hreach with ⟨root, href, hp⟩
  exact heapReachable_preserves_fresh hclosed (valueFresh_implies_ref_fresh hf href) hp

/-- Allocating a new cell preserves all existing cells `< baseSize` when
`baseSize ≤ s.heap.size`, yields a fresh base address `≥ baseSize`, and
preserves `FreshRegionClosedExcept` when the new address is added to `pending`
(or if the allocated cell is already `CellFresh`). -/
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

theorem allocCell_closed_pending {baseSize : Nat} {pending : List Addr}
    {s : Store} {cell : HeapCell}
    (hclosed : FreshRegionClosedExcept baseSize pending s.heap) :
    let res := s.allocCell cell
    FreshRegionClosedExcept baseSize (Footprint.locBaseAddr res.1 :: pending) res.2.heap := by
  dsimp only
  intro i hi hnotmem c' hget
  have hnotHere : Addr.mk i ≠ Footprint.locBaseAddr (s.allocCell cell).1 := by
    intro heq
    exact hnotmem (by simp [heq])
  have hnotRest : Addr.mk i ∉ pending := by
    intro hm
    exact hnotmem (List.mem_cons_of_mem _ hm)
  have hne : i ≠ s.heap.size := by
    intro heq
    apply hnotHere
    simp [Store.allocCell, Footprint.locBaseAddr, heq]
  simp only [Store.allocCell] at hget
  have hlt : i < s.heap.size + 1 := by
    have := (Array.getElem?_eq_some_iff.mp hget).1
    simpa using this
  have hlt' : i < s.heap.size := Nat.lt_of_le_of_ne (Nat.lt_succ_iff.mp hlt) hne
  rw [Array.getElem?_push_lt hlt', ← Array.getElem?_eq_getElem hlt'] at hget
  exact hclosed i hi hnotRest c' hget

theorem allocCell_dead_closed {baseSize : Nat} {pending : List Addr}
    {s : Store}
    (hclosed : FreshRegionClosedExcept baseSize pending s.heap) :
    FreshRegionClosedExcept baseSize pending (s.allocCell .dead).2.heap := by
  intro i hi hnotmem c' hget
  simp only [Store.allocCell] at hget
  by_cases hlt : i < s.heap.size
  · rw [Array.getElem?_push_lt hlt, ← Array.getElem?_eq_getElem hlt] at hget
    exact hclosed i hi hnotmem c' hget
  · have hle : i < s.heap.size + 1 := by
      have := (Array.getElem?_eq_some_iff.mp hget).1
      simpa using this
    have heq : i = s.heap.size := by omega
    subst heq
    rw [Array.getElem?_push_size] at hget
    cases hget
    trivial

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

/-- Updating cell `a` with a `CellFresh` value discharges `a` from `pending`. -/
theorem updateCell_discharges_pending {baseSize : Nat} {pending : List Addr}
    {s s' : Store} {a : Addr} {cell' : HeapCell}
    (hclosed : FreshRegionClosedExcept baseSize (a :: pending) s.heap)
    (hcf : CellFresh baseSize cell')
    (hu : s.updateCell a (fun _ => .ok cell') = .ok s') :
    FreshRegionClosedExcept baseSize pending s'.heap := by
  unfold Store.updateCell at hu
  split at hu
  · rename_i hlt
    simp [bind, Except.bind] at hu
    cases hu
    intro i hi hnotmem c hget
    by_cases heq : a.id = i
    · subst heq
      simp [hlt] at hget
      cases hget
      exact hcf
    · simp [heq] at hget
      have hnotCons : Addr.mk i ∉ a :: pending := by
        intro hm
        rcases List.mem_cons.mp hm with h1 | h2
        · apply heq
          cases a
          simp_all
        · exact hnotmem h2
      exact hclosed i hi hnotCons c hget
  · simp at hu

/-- Updating an existing caller cell (`a.id < baseSize`) preserves
`FreshRegionClosed baseSize` and leaves every other cell untouched. -/
theorem updateCell_below_preserves_closed {baseSize : Nat} {s s' : Store} {a : Addr}
    {f : HeapCell → Except Stop HeapCell}
    (ha : a.id < baseSize)
    (hclosed : FreshRegionClosed baseSize s.heap)
    (hu : s.updateCell a f = .ok s') :
    s'.heap.size = s.heap.size ∧
    FreshRegionClosed baseSize s'.heap ∧
    (∀ i : Nat, i ≠ a.id → s'.heap[i]? = s.heap[i]?) := by
  unfold Store.updateCell at hu
  split at hu
  · rename_i hlt
    cases hf : f s.heap[a.id] with
    | error e => simp [hf, bind, Except.bind] at hu
    | ok cell' =>
        simp [hf, bind, Except.bind] at hu
        cases hu
        refine ⟨by simp, ?_, ?_⟩
        · intro i hi hnotmem c hget
          have hne : a.id ≠ i := Nat.ne_of_lt (Nat.lt_of_lt_of_le ha hi)
          simp [hne] at hget
          exact hclosed i hi hnotmem c hget
        · intro i hne
          have hne' : a.id ≠ i := Ne.symm hne
          simp [hne']
  · simp at hu

/-- Core mutual induction theorem over `fuel`: all five mutually recursive
copy functions preserve caller cells `< baseSize`, preserve `MemoFresh`,
preserve `FreshRegionClosedExcept baseSize pending`, and produce strictly
fresh target addresses / values. -/
theorem copy_all_sound (baseSize : Nat) (closures : ClosurePolicy) :
    ∀ fuel : Nat,
      (∀ pending st oldAddr newAddr st',
        baseSize ≤ st.store.heap.size →
        MemoFresh baseSize st.memo →
        FreshRegionClosedExcept baseSize pending st.store.heap →
        copyCell fuel closures st oldAddr = .ok (newAddr, st') →
        HeapExtends baseSize st.store.heap st'.store.heap ∧
        MemoFresh baseSize st'.memo ∧
        FreshRegionClosedExcept baseSize pending st'.store.heap ∧
        baseSize ≤ newAddr.id) ∧
      (∀ pending st v v' st',
        baseSize ≤ st.store.heap.size →
        MemoFresh baseSize st.memo →
        FreshRegionClosedExcept baseSize pending st.store.heap →
        copyValue fuel closures st v = .ok (v', st') →
        HeapExtends baseSize st.store.heap st'.store.heap ∧
        MemoFresh baseSize st'.memo ∧
        FreshRegionClosedExcept baseSize pending st'.store.heap ∧
        ValueFresh baseSize v') ∧
      (∀ pending st vs vs' st',
        baseSize ≤ st.store.heap.size →
        MemoFresh baseSize st.memo →
        FreshRegionClosedExcept baseSize pending st.store.heap →
        copyValueList fuel closures st vs = .ok (vs', st') →
        HeapExtends baseSize st.store.heap st'.store.heap ∧
        MemoFresh baseSize st'.memo ∧
        FreshRegionClosedExcept baseSize pending st'.store.heap ∧
        (∀ e ∈ vs', ValueFresh baseSize e)) ∧
      (∀ pending st fs fs' st',
        baseSize ≤ st.store.heap.size →
        MemoFresh baseSize st.memo →
        FreshRegionClosedExcept baseSize pending st.store.heap →
        copyStructFields fuel closures st fs = .ok (fs', st') →
        HeapExtends baseSize st.store.heap st'.store.heap ∧
        MemoFresh baseSize st'.memo ∧
        FreshRegionClosedExcept baseSize pending st'.store.heap ∧
        (∀ p ∈ fs', ValueFresh baseSize p.2)) ∧
      (∀ pending st es es' st',
        baseSize ≤ st.store.heap.size →
        MemoFresh baseSize st.memo →
        FreshRegionClosedExcept baseSize pending st.store.heap →
        copyMapEntries fuel closures st es = .ok (es', st') →
        HeapExtends baseSize st.store.heap st'.store.heap ∧
        MemoFresh baseSize st'.memo ∧
        FreshRegionClosedExcept baseSize pending st'.store.heap ∧
        (∀ e ∈ es', ValueFresh baseSize e.2.1 ∧ ValueFresh baseSize e.2.2)) := by
  intro fuel
  induction fuel with
  | zero =>
      refine ⟨?_, ?_, ?_, ?_, ?_⟩
      · intro pending st oldAddr newAddr st' _ hm hcl h
        unfold copyCell at h
        cases hl : lookupMemo st.memo oldAddr with
        | some a =>
            simp [hl] at h
            rcases h with ⟨rfl, rfl⟩
            exact ⟨HeapExtends.refl _ _, hm, hcl, lookupMemo_fresh hm hl⟩
        | none => simp [hl] at h
      · intro pending st v v' st' _ _ _ h
        simp [copyValue] at h
      · intro pending st vs vs' st' _ hm hcl h
        cases vs with
        | nil =>
            simp [copyValueList] at h
            rcases h with ⟨rfl, rfl⟩
            exact ⟨HeapExtends.refl _ _, hm, hcl, fun _ hc => by cases hc⟩
        | cons v rest =>
            simp [copyValueList, copyValue, bind, Except.bind] at h
      · intro pending st fs fs' st' _ hm hcl h
        cases fs with
        | nil =>
            simp [copyStructFields] at h
            rcases h with ⟨rfl, rfl⟩
            exact ⟨HeapExtends.refl _ _, hm, hcl, fun _ hc => by cases hc⟩
        | cons p rest =>
            rcases p with ⟨name, v⟩
            simp [copyStructFields, copyValue, bind, Except.bind] at h
      · intro pending st es es' st' _ hm hcl h
        cases es with
        | nil =>
            simp [copyMapEntries] at h
            rcases h with ⟨rfl, rfl⟩
            exact ⟨HeapExtends.refl _ _, hm, hcl, fun _ hc => by cases hc⟩
        | cons e rest =>
            rcases e with ⟨id, k, v⟩
            simp [copyMapEntries, copyValue, bind, Except.bind] at h
  | succ fuel' ih =>
      rcases ih with ⟨ihCell, ihVal, ihList, ihFields, ihMap⟩
      have hCell :
          ∀ pending st oldAddr newAddr st',
            baseSize ≤ st.store.heap.size →
            MemoFresh baseSize st.memo →
            FreshRegionClosedExcept baseSize pending st.store.heap →
            copyCell (fuel' + 1) closures st oldAddr = .ok (newAddr, st') →
            HeapExtends baseSize st.store.heap st'.store.heap ∧
            MemoFresh baseSize st'.memo ∧
            FreshRegionClosedExcept baseSize pending st'.store.heap ∧
            baseSize ≤ newAddr.id := by
        intro pending st oldAddr newAddr st' hsize hm hcl h
        unfold copyCell at h
        cases hl : lookupMemo st.memo oldAddr with
        | some a =>
            simp [hl] at h
            rcases h with ⟨rfl, rfl⟩
            exact ⟨HeapExtends.refl _ _, hm, hcl, lookupMemo_fresh hm hl⟩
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
                    have hcl' := allocCell_dead_closed hcl
                    exact ⟨ha.1, MemoFresh.cons ha.2 hm, hcl', ha.2⟩
                | chanPayload _ _ _ =>
                    simp at h
                | value ty v =>
                    dsimp only at h
                    have ha := allocCell_extends (cell := .value ty v) hsize
                    have hcl1 := allocCell_closed_pending (cell := .value ty v) hcl
                    let allocRes := st.store.allocCell (.value ty v)
                    let aNew := Footprint.locBaseAddr allocRes.1
                    let st1 : CopyState := { store := allocRes.2, memo := (oldAddr, aNew) :: st.memo }
                    have h1Size : baseSize ≤ st1.store.heap.size := Nat.le_trans hsize ha.1.size_le
                    have h1Memo : MemoFresh baseSize st1.memo := MemoFresh.cons ha.2 hm
                    cases hcv : copyValue fuel' closures st1 v with
                    | error e =>
                        have hcv' : copyValue fuel' closures { store := (st.store.allocCell (.value ty v)).2, memo := (oldAddr, Footprint.locBaseAddr (st.store.allocCell (.value ty v)).1) :: st.memo } v = .error e := hcv
                        simp [hcv', bind, Except.bind] at h
                    | ok pair =>
                        rcases pair with ⟨v', st2⟩
                        have hcv' : copyValue fuel' closures { store := (st.store.allocCell (.value ty v)).2, memo := (oldAddr, Footprint.locBaseAddr (st.store.allocCell (.value ty v)).1) :: st.memo } v = .ok (v', st2) := hcv
                        simp only [hcv', bind, Except.bind] at h
                        have hv := ihVal (aNew :: pending) st1 v v' st2 h1Size h1Memo hcl1 hcv
                        cases hup : st2.store.updateCell aNew (fun _ => .ok (.value ty v')) with
                        | error e =>
                            have hup' : st2.store.updateCell (Footprint.locBaseAddr (st.store.allocCell (.value ty v)).1) (fun _ => .ok (.value ty v')) = .error e := hup
                            simp [hup'] at h
                        | ok s3 =>
                            have hup' : st2.store.updateCell (Footprint.locBaseAddr (st.store.allocCell (.value ty v)).1) (fun _ => .ok (.value ty v')) = .ok s3 := hup
                            simp only [hup', Except.ok.injEq, Prod.mk.injEq] at h
                            rcases h with ⟨rfl, rfl⟩
                            have hu := updateCell_fresh_extends ha.2 hup
                            have hcf : CellFresh baseSize (.value ty v') := hv.2.2.2
                            have hcl3 := updateCell_discharges_pending hv.2.2.1 hcf hup
                            exact ⟨(ha.1.trans hv.1).trans hu, hv.2.1, hcl3, ha.2⟩
                | mapPayload entries nextId =>
                    dsimp only at h
                    have ha := allocCell_extends (cell := .mapPayload #[] nextId) hsize
                    have hcl1 := allocCell_closed_pending (cell := .mapPayload #[] nextId) hcl
                    let allocRes := st.store.allocCell (.mapPayload #[] nextId)
                    let aNew := Footprint.locBaseAddr allocRes.1
                    let st1 : CopyState := { store := allocRes.2, memo := (oldAddr, aNew) :: st.memo }
                    have h1Size : baseSize ≤ st1.store.heap.size := Nat.le_trans hsize ha.1.size_le
                    have h1Memo : MemoFresh baseSize st1.memo := MemoFresh.cons ha.2 hm
                    cases hcm : copyMapEntries fuel' closures st1 entries.toList with
                    | error e =>
                        have hcm' : copyMapEntries fuel' closures { store := (st.store.allocCell (.mapPayload #[] nextId)).2, memo := (oldAddr, Footprint.locBaseAddr (st.store.allocCell (.mapPayload #[] nextId)).1) :: st.memo } entries.toList = .error e := hcm
                        simp [hcm', bind, Except.bind] at h
                    | ok pair =>
                        rcases pair with ⟨entries', st2⟩
                        have hcm' : copyMapEntries fuel' closures { store := (st.store.allocCell (.mapPayload #[] nextId)).2, memo := (oldAddr, Footprint.locBaseAddr (st.store.allocCell (.mapPayload #[] nextId)).1) :: st.memo } entries.toList = .ok (entries', st2) := hcm
                        simp only [hcm', bind, Except.bind] at h
                        have hmap := ihMap (aNew :: pending) st1 entries.toList entries' st2 h1Size h1Memo hcl1 hcm
                        cases hup : st2.store.updateCell aNew (fun _ => .ok (.mapPayload entries'.toArray nextId)) with
                        | error e =>
                            have hup' : st2.store.updateCell (Footprint.locBaseAddr (st.store.allocCell (.mapPayload #[] nextId)).1) (fun _ => .ok (.mapPayload entries'.toArray nextId)) = .error e := hup
                            simp [hup'] at h
                        | ok s3 =>
                            have hup' : st2.store.updateCell (Footprint.locBaseAddr (st.store.allocCell (.mapPayload #[] nextId)).1) (fun _ => .ok (.mapPayload entries'.toArray nextId)) = .ok s3 := hup
                            simp only [hup', Except.ok.injEq, Prod.mk.injEq] at h
                            rcases h with ⟨rfl, rfl⟩
                            have hu := updateCell_fresh_extends ha.2 hup
                            have hcf : CellFresh baseSize (.mapPayload entries'.toArray nextId) := by
                              simpa [CellFresh] using hmap.2.2.2
                            have hcl3 := updateCell_discharges_pending hmap.2.2.1 hcf hup
                            exact ⟨(ha.1.trans hmap.1).trans hu, hmap.2.1, hcl3, ha.2⟩
      have hVal :
          ∀ pending st v v' st',
            baseSize ≤ st.store.heap.size →
            MemoFresh baseSize st.memo →
            FreshRegionClosedExcept baseSize pending st.store.heap →
            copyValue (fuel' + 1) closures st v = .ok (v', st') →
            HeapExtends baseSize st.store.heap st'.store.heap ∧
            MemoFresh baseSize st'.memo ∧
            FreshRegionClosedExcept baseSize pending st'.store.heap ∧
            ValueFresh baseSize v' := by
        intro pending st v v' st' hsize hm hcl h
        unfold copyValue at h
        cases v with
        | unit | bool _ | int _ _ | float _ _ | string _ | nil | syncData _ =>
            simp only [Except.ok.injEq, Prod.mk.injEq] at h
            rcases h with ⟨rfl, rfl⟩
            exact ⟨HeapExtends.refl _ _, hm, hcl, by simp [ValueFresh]⟩
        | addr loc =>
            dsimp only at h
            cases hc : copyCell fuel' closures st (Footprint.locBaseAddr loc) with
            | error e => simp [hc, bind, Except.bind] at h
            | ok pair =>
                rcases pair with ⟨newAddr, st1⟩
                simp only [hc, bind, Except.bind, Except.ok.injEq, Prod.mk.injEq] at h
                rcases h with ⟨rfl, rfl⟩
                have hr := ihCell pending st (Footprint.locBaseAddr loc) newAddr st1 hsize hm hcl hc
                refine ⟨hr.1, hr.2.1, hr.2.2.1, ?_⟩
                simpa [ValueFresh, locBaseAddr_replaceBaseAddr] using hr.2.2.2
        | interface dyn inner =>
            dsimp only at h
            cases hc : copyValue fuel' closures st inner with
            | error e => simp [hc, bind, Except.bind] at h
            | ok pair =>
                rcases pair with ⟨inner', st1⟩
                simp only [hc, bind, Except.bind, Except.ok.injEq, Prod.mk.injEq] at h
                rcases h with ⟨rfl, rfl⟩
                have hr := ihVal pending st inner inner' st1 hsize hm hcl hc
                exact ⟨hr.1, hr.2.1, hr.2.2.1, by simpa [ValueFresh] using hr.2.2.2⟩
        | struct tid fields =>
            dsimp only at h
            cases hc : copyStructFields fuel' closures st fields.toList with
            | error e => simp [hc, bind, Except.bind] at h
            | ok pair =>
                rcases pair with ⟨fields', st1⟩
                simp only [hc, bind, Except.bind, Except.ok.injEq, Prod.mk.injEq] at h
                rcases h with ⟨rfl, rfl⟩
                have hr := ihFields pending st fields.toList fields' st1 hsize hm hcl hc
                refine ⟨hr.1, hr.2.1, hr.2.2.1, ?_⟩
                simpa [ValueFresh] using hr.2.2.2
        | array elems =>
            dsimp only at h
            cases hc : copyValueList fuel' closures st elems.toList with
            | error e => simp [hc, bind, Except.bind] at h
            | ok pair =>
                rcases pair with ⟨elems', st1⟩
                simp only [hc, bind, Except.bind, Except.ok.injEq, Prod.mk.injEq] at h
                rcases h with ⟨rfl, rfl⟩
                have hr := ihList pending st elems.toList elems' st1 hsize hm hcl hc
                refine ⟨hr.1, hr.2.1, hr.2.2.1, ?_⟩
                simpa [ValueFresh] using hr.2.2.2
        | slice sv =>
            dsimp only at h
            cases hbase : sv.base with
            | none =>
                simp only [hbase, Except.ok.injEq, Prod.mk.injEq] at h
                rcases h with ⟨rfl, rfl⟩
                refine ⟨HeapExtends.refl _ _, hm, hcl, ?_⟩
                simp only [ValueFresh]
                intro loc hloc
                simp [hbase] at hloc
            | some loc =>
                simp only [hbase] at h
                cases hc : copyCell fuel' closures st (Footprint.locBaseAddr loc) with
                | error e => simp [hc, bind, Except.bind] at h
                | ok pair =>
                    rcases pair with ⟨newAddr, st1⟩
                    simp only [hc, bind, Except.bind, Except.ok.injEq, Prod.mk.injEq] at h
                    rcases h with ⟨rfl, rfl⟩
                    have hr := ihCell pending st (Footprint.locBaseAddr loc) newAddr st1 hsize hm hcl hc
                    refine ⟨hr.1, hr.2.1, hr.2.2.1, ?_⟩
                    simp only [ValueFresh]
                    intro loc' hloc'
                    simp only [Option.some.injEq] at hloc'
                    subst hloc'
                    simpa [locBaseAddr_replaceBaseAddr] using hr.2.2.2
        | map mv =>
            dsimp only at h
            cases hbase : mv.base with
            | none =>
                simp only [hbase, Except.ok.injEq, Prod.mk.injEq] at h
                rcases h with ⟨rfl, rfl⟩
                refine ⟨HeapExtends.refl _ _, hm, hcl, ?_⟩
                simp only [ValueFresh]
                intro loc hloc
                simp [hbase] at hloc
            | some loc =>
                simp only [hbase] at h
                cases hc : copyCell fuel' closures st (Footprint.locBaseAddr loc) with
                | error e => simp [hc, bind, Except.bind] at h
                | ok pair =>
                    rcases pair with ⟨newAddr, st1⟩
                    simp only [hc, bind, Except.bind, Except.ok.injEq, Prod.mk.injEq] at h
                    rcases h with ⟨rfl, rfl⟩
                    have hr := ihCell pending st (Footprint.locBaseAddr loc) newAddr st1 hsize hm hcl hc
                    refine ⟨hr.1, hr.2.1, hr.2.2.1, ?_⟩
                    simp only [ValueFresh]
                    intro loc' hloc'
                    simp only [Option.some.injEq] at hloc'
                    subst hloc'
                    simpa [locBaseAddr_replaceBaseAddr] using hr.2.2.2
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
                    have hr := ihList pending st captured captured' st1 hsize hm hcl hc
                    exact ⟨hr.1, hr.2.1, hr.2.2.1, by simpa [ValueFresh] using hr.2.2.2⟩
      have hList :
          ∀ pending st vs vs' st',
            baseSize ≤ st.store.heap.size →
            MemoFresh baseSize st.memo →
            FreshRegionClosedExcept baseSize pending st.store.heap →
            copyValueList (fuel' + 1) closures st vs = .ok (vs', st') →
            HeapExtends baseSize st.store.heap st'.store.heap ∧
            MemoFresh baseSize st'.memo ∧
            FreshRegionClosedExcept baseSize pending st'.store.heap ∧
            (∀ e ∈ vs', ValueFresh baseSize e) := by
        intro pending st vs
        induction vs generalizing st with
        | nil =>
            intro vs' st' _ hm hcl h
            simp [copyValueList] at h
            rcases h with ⟨rfl, rfl⟩
            exact ⟨HeapExtends.refl _ _, hm, hcl, fun _ hc => by cases hc⟩
        | cons v rest ihv =>
            intro vs' st' hsize hm hcl h
            unfold copyValueList at h
            cases hv : copyValue (fuel' + 1) closures st v with
            | error e => simp [hv, bind, Except.bind] at h
            | ok pair1 =>
                rcases pair1 with ⟨v', st1⟩
                simp only [hv, bind, Except.bind] at h
                have r1 := hVal pending st v v' st1 hsize hm hcl hv
                have h1Size : baseSize ≤ st1.store.heap.size := Nat.le_trans hsize r1.1.size_le
                cases hr : copyValueList (fuel' + 1) closures st1 rest with
                | error e => simp [hr] at h
                | ok pair2 =>
                    rcases pair2 with ⟨rest', st2⟩
                    simp only [hr, Except.ok.injEq, Prod.mk.injEq] at h
                    rcases h with ⟨rfl, rfl⟩
                    have r2 := ihv st1 rest' st2 h1Size r1.2.1 r1.2.2.1 hr
                    refine ⟨r1.1.trans r2.1, r2.2.1, r2.2.2.1, ?_⟩
                    intro e he
                    rcases List.mem_cons.mp he with rfl | hmem
                    · exact r1.2.2.2
                    · exact r2.2.2.2 e hmem
      have hFields :
          ∀ pending st fs fs' st',
            baseSize ≤ st.store.heap.size →
            MemoFresh baseSize st.memo →
            FreshRegionClosedExcept baseSize pending st.store.heap →
            copyStructFields (fuel' + 1) closures st fs = .ok (fs', st') →
            HeapExtends baseSize st.store.heap st'.store.heap ∧
            MemoFresh baseSize st'.memo ∧
            FreshRegionClosedExcept baseSize pending st'.store.heap ∧
            (∀ p ∈ fs', ValueFresh baseSize p.2) := by
        intro pending st fs
        induction fs generalizing st with
        | nil =>
            intro fs' st' _ hm hcl h
            simp [copyStructFields] at h
            rcases h with ⟨rfl, rfl⟩
            exact ⟨HeapExtends.refl _ _, hm, hcl, fun _ hc => by cases hc⟩
        | cons p rest ihf =>
            rcases p with ⟨name, v⟩
            intro fs' st' hsize hm hcl h
            unfold copyStructFields at h
            cases hv : copyValue (fuel' + 1) closures st v with
            | error e => simp [hv, bind, Except.bind] at h
            | ok pair1 =>
                rcases pair1 with ⟨v', st1⟩
                simp only [hv, bind, Except.bind] at h
                have r1 := hVal pending st v v' st1 hsize hm hcl hv
                have h1Size : baseSize ≤ st1.store.heap.size := Nat.le_trans hsize r1.1.size_le
                cases hr : copyStructFields (fuel' + 1) closures st1 rest with
                | error e => simp [hr] at h
                | ok pair2 =>
                    rcases pair2 with ⟨rest', st2⟩
                    simp only [hr, Except.ok.injEq, Prod.mk.injEq] at h
                    rcases h with ⟨rfl, rfl⟩
                    have r2 := ihf st1 rest' st2 h1Size r1.2.1 r1.2.2.1 hr
                    refine ⟨r1.1.trans r2.1, r2.2.1, r2.2.2.1, ?_⟩
                    intro q hq
                    rcases List.mem_cons.mp hq with rfl | hmem
                    · exact r1.2.2.2
                    · exact r2.2.2.2 q hmem
      have hMap :
          ∀ pending st es es' st',
            baseSize ≤ st.store.heap.size →
            MemoFresh baseSize st.memo →
            FreshRegionClosedExcept baseSize pending st.store.heap →
            copyMapEntries (fuel' + 1) closures st es = .ok (es', st') →
            HeapExtends baseSize st.store.heap st'.store.heap ∧
            MemoFresh baseSize st'.memo ∧
            FreshRegionClosedExcept baseSize pending st'.store.heap ∧
            (∀ e ∈ es', ValueFresh baseSize e.2.1 ∧ ValueFresh baseSize e.2.2) := by
        intro pending st es
        induction es generalizing st with
        | nil =>
            intro es' st' _ hm hcl h
            simp [copyMapEntries] at h
            rcases h with ⟨rfl, rfl⟩
            exact ⟨HeapExtends.refl _ _, hm, hcl, fun _ hc => by cases hc⟩
        | cons e rest ihm =>
            rcases e with ⟨id, k, v⟩
            intro es' st' hsize hm hcl h
            unfold copyMapEntries at h
            cases hk : copyValue (fuel' + 1) closures st k with
            | error err => simp [hk, bind, Except.bind] at h
            | ok pair1 =>
                rcases pair1 with ⟨k', st1⟩
                simp only [hk, bind, Except.bind] at h
                have r1 := hVal pending st k k' st1 hsize hm hcl hk
                have h1Size : baseSize ≤ st1.store.heap.size := Nat.le_trans hsize r1.1.size_le
                cases hv : copyValue (fuel' + 1) closures st1 v with
                | error err => simp [hv] at h
                | ok pair2 =>
                    rcases pair2 with ⟨v', st2⟩
                    simp only [hv] at h
                    have r2 := hVal pending st1 v v' st2 h1Size r1.2.1 r1.2.2.1 hv
                    have h2Size : baseSize ≤ st2.store.heap.size := Nat.le_trans h1Size r2.1.size_le
                    cases hr : copyMapEntries (fuel' + 1) closures st2 rest with
                    | error err => simp [hr] at h
                    | ok pair3 =>
                        rcases pair3 with ⟨rest', st3⟩
                        simp only [hr, Except.ok.injEq, Prod.mk.injEq] at h
                        rcases h with ⟨rfl, rfl⟩
                        have r3 := ihm st2 rest' st3 h2Size r2.2.1 r2.2.2.1 hr
                        refine ⟨(r1.1.trans r2.1).trans r3.1, r3.2.1, r3.2.2.1, ?_⟩
                        intro q hq
                        rcases List.mem_cons.mp hq with rfl | hmem
                        · exact ⟨r1.2.2.2, r2.2.2.2⟩
                        · exact r3.2.2.2 q hmem
      exact ⟨hCell, hVal, hList, hFields, hMap⟩

/-- **Theorem 1 (Caller-heap preservation):** Deep-copying any GoValue starting
from an empty memo never modifies any pre-existing heap cell `< s.heap.size`. -/
theorem copyValue_preserves_caller_heap (fuel : Nat) (closures : ClosurePolicy)
    (s : Store) (v v' : GoValue) (st' : CopyState)
    (h : copyValue fuel closures { store := s } v = .ok (v', st')) :
    ∀ i : Nat, i < s.heap.size → st'.store.heap[i]? = s.heap[i]? := by
  have hsound := (copy_all_sound s.heap.size closures fuel).2.1
    [] { store := s } v v' st' (Nat.le_refl _) (MemoFresh.nil _) (FreshRegionClosed.of_size s.heap) h
  exact hsound.1.preserved

/-- **Theorem 2 (Direct reference freshness):** Every heap reference directly
inside a copied value `v'` targets a newly allocated cell at index `≥ s.heap.size`. -/
theorem copyValue_disjoint_from_caller (fuel : Nat) (closures : ClosurePolicy)
    (s : Store) (v v' : GoValue) (st' : CopyState)
    (h : copyValue fuel closures { store := s } v = .ok (v', st')) :
    ValueFresh s.heap.size v' := by
  have hsound := (copy_all_sound s.heap.size closures fuel).2.1
    [] { store := s } v v' st' (Nat.le_refl _) (MemoFresh.nil _) (FreshRegionClosed.of_size s.heap) h
  exact hsound.2.2.2

/-- **Theorem 3 (Transitive heap-graph disjointness):** Starting from an empty
memo, deep-copying `v` produces a closed fresh region `[s.heap.size, st'.store.heap.size)`
and guarantees that *every* address transitively reachable from `v'` in any
number of heap hops lies at index `≥ s.heap.size`, completely disjoint from
every pre-existing caller heap cell `< s.heap.size`. -/
theorem copyValue_transitively_disjoint (fuel : Nat) (closures : ClosurePolicy)
    (s : Store) (v v' : GoValue) (st' : CopyState)
    (h : copyValue fuel closures { store := s } v = .ok (v', st')) :
    FreshRegionClosed s.heap.size st'.store.heap ∧
    ∀ dst : Addr, ValueReachable st'.store.heap v' dst → s.heap.size ≤ dst.id := by
  have hsound := (copy_all_sound s.heap.size closures fuel).2.1
    [] { store := s } v v' st' (Nat.le_refl _) (MemoFresh.nil _) (FreshRegionClosed.of_size s.heap) h
  refine ⟨hsound.2.2.1, ?_⟩
  intro dst hreach
  exact valueReachable_fresh hsound.2.2.1 hsound.2.2.2 hreach

/-- Helper: `copyCellInPlace` preserves all cells `< baseSize` other than
`locBaseAddr loc`, preserves `FreshRegionClosed baseSize`, and leaves `loc`
holding a `ValueFresh baseSize` value (if it is a `.value` cell). -/
theorem copyCellInPlace_sound {baseSize : Nat} {closures : ClosurePolicy}
    {st st' : CopyState} {loc : Loc}
    (hsize : baseSize ≤ st.store.heap.size)
    (hm : MemoFresh baseSize st.memo)
    (hcl : FreshRegionClosed baseSize st.store.heap)
    (hloc : (Footprint.locBaseAddr loc).id < baseSize)
    (h : copyCellInPlace closures st loc = .ok st') :
    st.store.heap.size ≤ st'.store.heap.size ∧
    MemoFresh baseSize st'.memo ∧
    FreshRegionClosed baseSize st'.store.heap ∧
    (∀ i : Nat, i < baseSize → i ≠ (Footprint.locBaseAddr loc).id →
      st'.store.heap[i]? = st.store.heap[i]?) ∧
    (∀ ty v', st'.store.heap[(Footprint.locBaseAddr loc).id]? = some (.value ty v') →
      ValueFresh baseSize v') := by
  unfold copyCellInPlace at h
  cases hlu : Heap.lookup st.store.heap (.base (Footprint.locBaseAddr loc)) with
  | none =>
      simp [hlu] at h
      cases h
      refine ⟨Nat.le_refl _, hm, hcl, fun _ _ _ => rfl, ?_⟩
      intro ty v' hget
      simp [Heap.lookup] at hlu
      have hlt := (Array.getElem?_eq_some_iff.mp hget).1
      omega
  | some cell =>
      simp only [hlu] at h
      cases cell with
      | dead | mapPayload _ _ | chanPayload _ _ _ =>
          simp at h
          cases h
          refine ⟨Nat.le_refl _, hm, hcl, fun _ _ _ => rfl, ?_⟩
          intro ty v' hget
          simp [Heap.lookup] at hlu
          rw [hlu] at hget
          cases hget
      | value ty v =>
          dsimp only at h
          cases hcv : copyValue (copyFuel st.store) closures st v with
          | error e => simp [hcv, bind, Except.bind] at h
          | ok pair =>
              rcases pair with ⟨v', st1⟩
              simp only [hcv, bind, Except.bind] at h
              have hs := (copy_all_sound baseSize closures (copyFuel st.store)).2.1
                [] st v v' st1 hsize hm hcl hcv
              cases hup : st1.store.updateCell (Footprint.locBaseAddr loc) (fun _ => .ok (.value ty v')) with
              | error e => simp [hup] at h
              | ok s' =>
                  simp only [hup, Except.ok.injEq] at h
                  cases h
                  have hub := updateCell_below_preserves_closed hloc hs.2.2.1 hup
                  refine ⟨by rw [hub.1]; exact hs.1.size_le, hs.2.1, hub.2.1, ?_, ?_⟩
                  · intro i hi hne
                    rw [hub.2.2 i hne]
                    exact hs.1.preserved i hi
                  · intro ty' v'' hget
                    unfold Store.updateCell at hup
                    split at hup
                    · rename_i hlt
                      simp [bind, Except.bind] at hup
                      cases hup
                      simp [hlt] at hget
                      rcases hget with ⟨rfl, rfl⟩
                      exact hs.2.2.2
                    · simp at hup

/-- Whether index `i` is targeted by any location in `locs`. -/
def inLocIds (i : Nat) (locs : List Loc) : Prop :=
  ∃ loc ∈ locs, (Footprint.locBaseAddr loc).id = i

/-- Helper: `copyCellsInPlace` over a list of pre-existing cells `< baseSize`
preserves every other cell `< baseSize`, maintains `FreshRegionClosed baseSize`,
and guarantees that every `.value` cell in `locs` now holds a `ValueFresh` value. -/
theorem copyCellsInPlace_sound {baseSize : Nat} {closures : ClosurePolicy}
    (locs : List Loc) :
    ∀ {st st' : CopyState},
      baseSize ≤ st.store.heap.size →
      MemoFresh baseSize st.memo →
      FreshRegionClosed baseSize st.store.heap →
      (∀ loc ∈ locs, (Footprint.locBaseAddr loc).id < baseSize) →
      copyCellsInPlace closures st locs = .ok st' →
      st.store.heap.size ≤ st'.store.heap.size ∧
      MemoFresh baseSize st'.memo ∧
      FreshRegionClosed baseSize st'.store.heap ∧
      (∀ i : Nat, i < baseSize → ¬ inLocIds i locs →
        st'.store.heap[i]? = st.store.heap[i]?) ∧
      (∀ loc ∈ locs, ∀ ty v',
        st'.store.heap[(Footprint.locBaseAddr loc).id]? = some (.value ty v') →
        ValueFresh baseSize v') := by
  induction locs with
  | nil =>
      intro st st' _ hm hcl _ h
      simp [copyCellsInPlace] at h
      cases h
      exact ⟨Nat.le_refl _, hm, hcl, fun _ _ _ => rfl, fun _ hc => by cases hc⟩
  | cons loc rest ih =>
      intro st st' hsize hm hcl hall h
      unfold copyCellsInPlace at h
      cases h1 : copyCellInPlace closures st loc with
      | error e => simp [h1, bind, Except.bind] at h
      | ok st1 =>
          simp only [h1, bind, Except.bind] at h
          have hlocLt : (Footprint.locBaseAddr loc).id < baseSize :=
            hall loc (List.mem_cons_self ..)
          have hrestLt : ∀ l ∈ rest, (Footprint.locBaseAddr l).id < baseSize :=
            fun l hl => hall l (List.mem_cons_of_mem _ hl)
          have r1 := copyCellInPlace_sound hsize hm hcl hlocLt h1
          have h1Size : baseSize ≤ st1.store.heap.size := Nat.le_trans hsize r1.1
          have r2 := ih h1Size r1.2.1 r1.2.2.1 hrestLt h
          refine ⟨Nat.le_trans r1.1 r2.1, r2.2.1, r2.2.2.1, ?_, ?_⟩
          · intro i hi hnot
            have hne : i ≠ (Footprint.locBaseAddr loc).id := by
              intro heq
              exact hnot ⟨loc, List.mem_cons_self .., heq.symm⟩
            have hnotRest : ¬ inLocIds i rest := by
              rintro ⟨l, hl, hid⟩
              exact hnot ⟨l, List.mem_cons_of_mem _ hl, hid⟩
            rw [r2.2.2.2.1 i hi hnotRest]
            exact r1.2.2.2.1 i hi hne
          · intro l hl ty v' hget
            rcases List.mem_cons.mp hl with rfl | hmem
            · by_cases hInRest : inLocIds (Footprint.locBaseAddr l).id rest
              · rcases hInRest with ⟨l2, hl2, hid⟩
                rw [← hid] at hget
                exact r2.2.2.2.2 l2 hl2 ty v' hget
              · rw [r2.2.2.2.1 _ hlocLt hInRest] at hget
                exact r1.2.2.2.2 ty v' hget
            · exact r2.2.2.2.2 l hmem ty v' hget

theorem globalLocList_lt (start count : Nat) :
    ∀ loc ∈ globalLocList start count, (Footprint.locBaseAddr loc).id < start + count := by
  induction count generalizing start with
  | zero =>
      intro _ hc
      cases hc
  | succ n ih =>
      intro loc hl
      simp only [globalLocList] at hl
      rcases List.mem_cons.mp hl with rfl | hmem
      · simp [Footprint.locBaseAddr]
      · have := ih (start + 1) loc hmem
        omega

theorem not_inLocIds_globalLocList {i start count : Nat}
    (hge : start + count ≤ i) : ¬ inLocIds i (globalLocList start count) := by
  rintro ⟨loc, hl, hid⟩
  have hlt := globalLocList_lt start count loc hl
  omega

/-- Parameter locations targeted by `Boundary.onEntry` for a cut frame. -/
def entryParamLocs (ctx : ProgramCtx) (cut : FuncId) (frameEnv : LocalEnv)
    (resultLocs : List Loc) : List Loc :=
  match findFunctionIn? ctx.program.funcs cut with
  | some fn => paramLocsOf frameEnv fn.args.toList
  | none => Footprint.difference (Footprint.envRoots frameEnv) resultLocs

/-- **Theorem 4 (`onEntry` under `copyByValue` preserves caller heap and isolates parameters):**
When `Boundary.onEntry` runs under `BoundaryModel.copyByValue` at cut frame
`.exec body frameEnv (Frame.frame targets tenv resultLocs defers fid :: k)`
with all globals and parameter cells pre-existing in `s`:
1. Every caller heap cell `i < s.heap.size` that is neither a package global
   (`i ≥ ctx.globals.size`) nor a cut parameter cell is completely unchanged;
2. The fresh region `[s.heap.size, s'.heap.size)` is closed under heap traversal;
3. Every cut parameter cell holding `.value ty v'` in `s'` has its *entire*
   transitively reachable heap graph inside `[s.heap.size, s'.heap.size)`,
   disjoint from every pre-existing caller heap cell `< s.heap.size`. -/
theorem onEntry_copyByValue_sound (ctx : ProgramCtx) (cut : FuncId)
    (pers pers' : PersistentState) (body : Stmt) (frameEnv : LocalEnv)
    (targets : List (TargetShape × List GoCore.Expr)) (tenv : LocalEnv)
    (resultLocs : List Loc) (defers : List (GoValue × List GoValue))
    (fid : FuncId) (k : Cont)
    (s s' : Store) (saved : SavedInvocation)
    (hglob : ctx.globals.size ≤ s.heap.size)
    (hparams : ∀ loc ∈ entryParamLocs ctx cut frameEnv resultLocs,
      (Footprint.locBaseAddr loc).id < s.heap.size)
    (h : onEntry ctx .copyByValue cut pers
      (.exec body frameEnv (Frame.frame targets tenv resultLocs defers fid :: k)) s =
      .ok (s', saved, pers')) :
    s.heap.size ≤ s'.heap.size ∧
    FreshRegionClosed s.heap.size s'.heap ∧
    (∀ i : Nat, i < s.heap.size → ctx.globals.size ≤ i →
      ¬ inLocIds i (entryParamLocs ctx cut frameEnv resultLocs) →
      s'.heap[i]? = s.heap[i]?) ∧
    (∀ loc ∈ entryParamLocs ctx cut frameEnv resultLocs,
      ∀ ty v', s'.heap[(Footprint.locBaseAddr loc).id]? = some (.value ty v') →
      ∀ dst : Addr, ValueReachable s'.heap v' dst → s.heap.size ≤ dst.id) := by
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
      have h1Size : s.heap.size ≤ st1.store.heap.size := rg.1
      split at h
      · simp at h
      · rename_i st2 hp
        have hp' : copyCellsInPlace .copyEnvironment st1 (entryParamLocs ctx cut frameEnv resultLocs) = .ok st2 := by
          unfold entryParamLocs
          cases hfind : findFunctionIn? ctx.program.funcs cut <;> simpa [hfind] using hp
        simp only [Except.ok.injEq, Prod.mk.injEq] at h
        rcases h with ⟨rfl, rfl, rfl⟩
        have rp := copyCellsInPlace_sound (entryParamLocs ctx cut frameEnv resultLocs)
          h1Size rg.2.1 rg.2.2.1 hparams hp'
        refine ⟨Nat.le_trans rg.1 rp.1, rp.2.2.1, ?_, ?_⟩
        · intro i hi hge hnotParam
          rw [rp.2.2.2.1 i hi hnotParam]
          have hnotGlob : ¬ inLocIds i (globalLocList 0 ctx.globals.size) :=
            not_inLocIds_globalLocList (by omega)
          exact rg.2.2.2.1 i hi hnotGlob
        · intro loc hloc ty v' hget dst hreach
          have hvf := rp.2.2.2.2 loc hloc ty v' hget
          exact valueReachable_fresh rp.2.2.1 hvf hreach

/-- **Theorem 5 (Channel transport fails closed):** For any positive fuel,
copying a channel value always fails with an unsupported refusal. -/
theorem copyValue_refuses_chan (fuel : Nat) (closures : ClosurePolicy)
    (st : CopyState) (cv : ChanValue) :
    copyValue (fuel + 1) closures st (.chan cv) =
      .error (.unsupported "boundary copy: cannot copy channel across cut") := by
  simp [copyValue]

/-- **Theorem 6 (Strict closure policy fails closed):** Under
`ClosurePolicy.refuse`, copying any function/closure value always fails with
an unsupported refusal. -/
theorem copyValue_refuses_closure_when_strict (fuel : Nat) (st : CopyState)
    (fid : FuncId) (captured : List GoValue) :
    copyValue (fuel + 1) .refuse st (.funcVal fid captured) =
      .error (.unsupported s!"boundary copy: cannot serialize closure {fid.key} across cut") := by
  simp [copyValue]

/-- **Theorem 7 (Error-channel guard):** `deliverError` never fabricates an
error result when the cut function lacks a trailing `error` return slot. -/
theorem deliverError_requires_error_channel (ctx : ProgramCtx) (cut : FuncId)
    (phase : String) (c : Config) (s : Store) (fn : Func)
    (hfind : findFunctionIn? ctx.program.funcs cut = some fn)
    (hnoerr : hasErrorChannel ctx fn = false) :
    deliverError ctx cut phase c s = .ok none := by
  simp [deliverError, hfind, hnoerr]

end Monolift.BoundaryProofs

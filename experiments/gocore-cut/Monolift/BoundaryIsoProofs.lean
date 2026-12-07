import Monolift.BoundaryProofs

namespace Monolift.BoundaryIsoProofs

open GoLean GoLean.GoCore GoLean.GoCore.Machine
open Monolift.Boundary Monolift.BoundaryProofs

/-!
Completes Stage 1 (Boundary Transition Isolation) directly over executable
`Monolift.Boundary` with zero `sorry` and zero custom axioms:

1. `onReturn_copyByValue_sound`: symmetric exit counterpart to
   `onEntry_copyByValue_sound` — restoring saved caller globals and copying
   returned values preserves every other heap cell `< s.heap.size`, restores
   every saved global cell, keeps `[s.heap.size, s'.heap.size)` closed, and
   makes every returned value transitively disjoint from `< s.heap.size`.
2. `copyValue_isomorphic`: proves that deep copying preserves data and pointer
   graph structure (`ValueIso` and `MemoGraphIso`), including cycles and
   shared internal pointers, under the memo bijection produced by `copyValue`.
-/

/-! ## Part 1: Return Soundness (`onReturn_copyByValue_sound`) -/

/-- Whether index `i` appears as a global id in `saved`. -/
def inSavedGlobals (i : Nat) (saved : List (Nat × HeapCell)) : Prop :=
  ∃ cell, (i, cell) ∈ saved

/-- All global ids in `saved` are pairwise distinct. -/
def SavedGlobalsUnique : List (Nat × HeapCell) → Prop
  | [] => True
  | (gid, _) :: rest => (¬ inSavedGlobals gid rest) ∧ SavedGlobalsUnique rest

theorem restoreGlobalsAux_sound (saved : List (Nat × HeapCell)) :
    ∀ {s s' : Store},
      SavedGlobalsUnique saved →
      restoreGlobalsAux s saved = .ok s' →
      s'.heap.size = s.heap.size ∧
      (∀ i : Nat, ¬ inSavedGlobals i saved → s'.heap[i]? = s.heap[i]?) ∧
      (∀ gid cell, (gid, cell) ∈ saved → s'.heap[gid]? = some cell) := by
  induction saved with
  | nil =>
      intro s s' _ h
      simp [restoreGlobalsAux] at h
      cases h
      exact ⟨rfl, fun _ _ => rfl, fun _ _ hc => by cases hc⟩
  | cons entry rest ih =>
      rcases entry with ⟨gid, cell⟩
      intro s s' huniq h
      rcases huniq with ⟨hnotInRest, hrestUniq⟩
      unfold restoreGlobalsAux at h
      cases hu : s.updateCell ⟨gid⟩ (fun _ => .ok cell) with
      | error e => simp [hu, bind, Except.bind] at h
      | ok s1 =>
          simp only [hu, bind, Except.bind] at h
          have rRest := ih hrestUniq h
          -- Extract size and cell updates from `hu`
          unfold Store.updateCell at hu
          split at hu
          · rename_i hlt
            simp [bind, Except.bind] at hu
            cases hu
            refine ⟨by simpa using rRest.1, ?_, ?_⟩
            · intro i hnot
              have hne : gid ≠ i := by
                intro heq
                subst heq
                exact hnot ⟨cell, List.mem_cons_self ..⟩
              have hnotRest : ¬ inSavedGlobals i rest := by
                rintro ⟨c, hc⟩
                exact hnot ⟨c, List.mem_cons_of_mem _ hc⟩
              rw [rRest.2.1 i hnotRest]
              simp [hne]
            · intro g c hmem
              rcases List.mem_cons.mp hmem with heq | htail
              · rcases heq with ⟨rfl, rfl⟩
                rw [rRest.2.1 gid hnotInRest]
                simp [hlt]
              · exact rRest.2.2 g c htail
          · simp at hu

/-- **Theorem (`onReturn_copyByValue_sound`):**
When `Boundary.onReturn` runs under `BoundaryModel.copyByValue` with distinct
saved caller globals and pre-existing `resultLocs` disjoint from saved globals:
1. `s.heap.size ≤ s'.heap.size` and `FreshRegionClosed s.heap.size s'.heap`;
2. Every saved caller global `(gid, cell)` not overwritten by `resultLocs` is
   restored in `s'`;
3. Every heap cell `i < s.heap.size` outside saved globals and `resultLocs` is
   completely unchanged;
4. Every returned `.value ty v'` in `resultLocs` has its *entire* transitively
   reachable heap graph inside `[s.heap.size, s'.heap.size)`, completely
   disjoint from all pre-return cells `< s.heap.size`. -/
theorem onReturn_copyByValue_sound (ctx : ProgramCtx)
    (pers pers' : PersistentState) (saved : SavedInvocation)
    (resultLocs : List Loc) (s s' : Store)
    (huniq : SavedGlobalsUnique saved.savedCallerGlobals)
    (hres : ∀ loc ∈ resultLocs, (Footprint.locBaseAddr loc).id < s.heap.size)
    (h : onReturn ctx .copyByValue pers saved resultLocs s = .ok (s', pers')) :
    s.heap.size ≤ s'.heap.size ∧
    FreshRegionClosed s.heap.size s'.heap ∧
    (∀ gid cell, (gid, cell) ∈ saved.savedCallerGlobals →
      gid < s.heap.size → ¬ inLocIds gid resultLocs → s'.heap[gid]? = some cell) ∧
    (∀ i : Nat, i < s.heap.size →
      ¬ inSavedGlobals i saved.savedCallerGlobals →
      ¬ inLocIds i resultLocs →
      s'.heap[i]? = s.heap[i]?) ∧
    (∀ loc ∈ resultLocs,
      ∀ ty v', s'.heap[(Footprint.locBaseAddr loc).id]? = some (.value ty v') →
      ∀ dst : Addr, ValueReachable s'.heap v' dst → s.heap.size ≤ dst.id) := by
  unfold onReturn at h
  have heqCopy : (TransportPolicy.copyByValue == TransportPolicy.copyByValue) = true := rfl
  simp only [BoundaryModel.copyByValue, heqCopy, ↓reduceIte, bind, Except.bind] at h
  cases hr : restoreGlobals saved.savedCallerGlobals s with
  | error e => simp [hr] at h
  | ok sRestored =>
      simp only [hr] at h
      have rGlob := restoreGlobalsAux_sound saved.savedCallerGlobals huniq hr
      cases hc : copyCellsInPlace .copyEnvironment { store := sRestored } resultLocs with
      | error e => simp [hc] at h
      | ok stFinal =>
          simp only [hc, Except.ok.injEq, Prod.mk.injEq] at h
          rcases h with ⟨rfl, rfl⟩
          have hsizeEq : sRestored.heap.size = s.heap.size := rGlob.1
          have hcl0 : FreshRegionClosed s.heap.size sRestored.heap := by
            rw [← hsizeEq]
            exact FreshRegionClosed.of_size sRestored.heap
          have rCopy := copyCellsInPlace_sound resultLocs
            (Nat.le_of_eq hsizeEq.symm) (MemoFresh.nil _) hcl0 hres hc
          have hleSize : s.heap.size ≤ stFinal.store.heap.size :=
            Nat.le_trans (Nat.le_of_eq hsizeEq.symm) rCopy.1
          refine ⟨hleSize, rCopy.2.2.1, ?_, ?_, ?_⟩
          · intro gid cell hmem hlt hnotRes
            rw [rCopy.2.2.2.1 gid hlt hnotRes]
            exact rGlob.2.2 gid cell hmem
          · intro i hi hnotGlob hnotRes
            rw [rCopy.2.2.2.1 i hi hnotRes]
            exact rGlob.2.1 i hnotGlob
          · intro loc hloc ty v' hget dst hreach
            have hvf := rCopy.2.2.2.2 loc hloc ty v' hget
            exact valueReachable_fresh rCopy.2.2.1 hvf hreach

/-! ## Part 2: Copy Graph Isomorphism (`copyValue_isomorphic`) -/

/-- All heap addresses referenced inside `v` are bounded strictly below `bound`. -/
def ValueBounded (bound : Nat) (v : GoValue) : Prop :=
  ∀ a : Addr, ValueRef v a → a.id < bound

/-- All heap addresses referenced inside `cell` are bounded strictly below `bound`. -/
def CellBounded (bound : Nat) (cell : HeapCell) : Prop :=
  ∀ a : Addr, CellRef cell a → a.id < bound

/-- Every cell at index `< bound` in `h` references only addresses `< bound`. -/
def HeapBounded (bound : Nat) (h : Heap) : Prop :=
  ∀ i : Nat, i < bound → ∀ cell, h[i]? = some cell → CellBounded bound cell

/-- Memo extension: `memo₂` preserves every lookup already defined in `memo₁`. -/
def MemoExtends (memo₁ memo₂ : List (Addr × Addr)) : Prop :=
  ∀ oldAddr newAddr, lookupMemo memo₁ oldAddr = some newAddr →
    lookupMemo memo₂ oldAddr = some newAddr

theorem MemoExtends.refl (memo : List (Addr × Addr)) : MemoExtends memo memo :=
  fun _ _ h => h

theorem MemoExtends.trans {m₁ m₂ m₃ : List (Addr × Addr)}
    (h12 : MemoExtends m₁ m₂) (h23 : MemoExtends m₂ m₃) : MemoExtends m₁ m₃ :=
  fun a b h => h23 a b (h12 a b h)

theorem MemoExtends.cons_fresh {memo : List (Addr × Addr)} {oldAddr newAddr : Addr}
    (hnone : lookupMemo memo oldAddr = none) :
    MemoExtends memo ((oldAddr, newAddr) :: memo) := by
  intro a b h
  simp only [lookupMemo]
  split
  · rename_i heq
    have hEq : oldAddr = a := beq_iff_eq.mp heq
    subst hEq
    rw [hnone] at h
    cases h
  · exact h

/-- Every key in `memo` is `< baseSize` and every target is in `[baseSize, curSize)`,
with no duplicate keys and no duplicate targets. -/
structure MemoWf (baseSize curSize : Nat) (memo : List (Addr × Addr)) : Prop where
  keys_lt : ∀ p ∈ memo, p.1.id < baseSize
  vals_ge : ∀ p ∈ memo, baseSize ≤ p.2.id
  vals_lt : ∀ p ∈ memo, p.2.id < curSize
  keys_nodup : (memo.map Prod.fst).Nodup
  vals_nodup : (memo.map Prod.snd).Nodup

theorem MemoWf.nil (baseSize curSize : Nat) : MemoWf baseSize curSize [] where
  keys_lt _ h := by cases h
  vals_ge _ h := by cases h
  vals_lt _ h := by cases h
  keys_nodup := List.nodup_nil
  vals_nodup := List.nodup_nil

theorem MemoWf.weaken_size {baseSize s₁ s₂ : Nat} {memo : List (Addr × Addr)}
    (hle : s₁ ≤ s₂) (hw : MemoWf baseSize s₁ memo) : MemoWf baseSize s₂ memo where
  keys_lt := hw.keys_lt
  vals_ge := hw.vals_ge
  vals_lt p hp := Nat.lt_of_lt_of_le (hw.vals_lt p hp) hle
  keys_nodup := hw.keys_nodup
  vals_nodup := hw.vals_nodup

theorem lookupMemo_none_iff_not_mem_keys (memo : List (Addr × Addr)) (oldAddr : Addr) :
    lookupMemo memo oldAddr = none ↔ oldAddr ∉ memo.map Prod.fst := by
  induction memo with
  | nil => simp [lookupMemo]
  | cons p rest ih =>
      rcases p with ⟨a, b⟩
      simp only [lookupMemo, List.map_cons, List.mem_cons, not_or]
      by_cases heq : a == oldAddr
      · have hEq : a = oldAddr := beq_iff_eq.mp heq
        simp [hEq]
      · have hNe : oldAddr ≠ a := fun h => heq (beq_iff_eq.mpr h.symm)
        simp [heq, hNe, ih]

theorem lookupMemo_eq_some_of_mem_nodup {memo : List (Addr × Addr)}
    (hnodup : (memo.map Prod.fst).Nodup) {oldAddr newAddr : Addr}
    (hmem : (oldAddr, newAddr) ∈ memo) :
    lookupMemo memo oldAddr = some newAddr := by
  induction memo with
  | nil => cases hmem
  | cons p rest ih =>
      rcases p with ⟨a, b⟩
      simp only [List.map_cons, List.nodup_cons] at hnodup
      rcases List.mem_cons.mp hmem with heq | htail
      · rcases heq with ⟨rfl, rfl⟩
        simp [lookupMemo]
      · have hne : a ≠ oldAddr := by
          intro hEq
          subst hEq
          exact hnodup.1 (List.mem_map.mpr ⟨(a, newAddr), htail, rfl⟩)
        have hbeq : (a == oldAddr) = false := beq_false_of_ne hne
        simp only [lookupMemo, hbeq]
        exact ih hnodup.2 htail

theorem lookupMemo_some_implies_mem {memo : List (Addr × Addr)} {oldAddr newAddr : Addr}
    (hl : lookupMemo memo oldAddr = some newAddr) :
    (oldAddr, newAddr) ∈ memo := by
  induction memo with
  | nil => simp [lookupMemo] at hl
  | cons p rest ih =>
      rcases p with ⟨a, b⟩
      simp only [lookupMemo] at hl
      split at hl
      · rename_i heq
        have hEq : a = oldAddr := beq_iff_eq.mp heq
        cases hl
        subst hEq
        exact List.mem_cons_self ..
      · exact List.mem_cons_of_mem _ (ih hl)

theorem MemoWf.cons_fresh {baseSize curSize : Nat} {memo : List (Addr × Addr)}
    {oldAddr newAddr : Addr}
    (hw : MemoWf baseSize curSize memo)
    (hkey : oldAddr.id < baseSize)
    (hnone : lookupMemo memo oldAddr = none)
    (hge : baseSize ≤ curSize)
    (hvalEq : newAddr.id = curSize) :
    MemoWf baseSize (curSize + 1) ((oldAddr, newAddr) :: memo) where
  keys_lt p hp := by
    rcases List.mem_cons.mp hp with rfl | hm
    · exact hkey
    · exact hw.keys_lt p hm
  vals_ge p hp := by
    rcases List.mem_cons.mp hp with rfl | hm
    · dsimp only; omega
    · exact hw.vals_ge p hm
  vals_lt p hp := by
    rcases List.mem_cons.mp hp with rfl | hm
    · dsimp only; omega
    · exact Nat.lt_trans (hw.vals_lt p hm) (Nat.lt_succ_self _)
  keys_nodup := by
    rw [List.map_cons, List.nodup_cons]
    exact ⟨(lookupMemo_none_iff_not_mem_keys memo oldAddr).mp hnone, hw.keys_nodup⟩
  vals_nodup := by
    rw [List.map_cons, List.nodup_cons]
    refine ⟨?_, hw.vals_nodup⟩
    intro hm
    rcases List.mem_map.mp hm with ⟨q, hq, hqEq⟩
    have hlt := hw.vals_lt q hq
    rw [hqEq, hvalEq] at hlt
    exact Nat.lt_irrefl _ hlt

theorem MemoWf.toMemoFresh {baseSize curSize : Nat} {memo : List (Addr × Addr)}
    (hw : MemoWf baseSize curSize memo) : MemoFresh baseSize memo :=
  hw.vals_ge

theorem MemoWf.target_unique {baseSize curSize : Nat} {memo : List (Addr × Addr)}
    (hw : MemoWf baseSize curSize memo) {a₁ a₂ b : Addr}
    (h₁ : (a₁, b) ∈ memo) (h₂ : (a₂, b) ∈ memo) : a₁ = a₂ := by
  have hn := hw.vals_nodup
  clear hw
  induction memo with
  | nil => cases h₁
  | cons p rest ih =>
      rcases p with ⟨x, y⟩
      simp only [List.map_cons, List.nodup_cons] at hn
      rcases List.mem_cons.mp h₁ with heq1 | ht1 <;>
      rcases List.mem_cons.mp h₂ with heq2 | ht2
      · rcases heq1 with ⟨rfl, rfl⟩; rcases heq2 with ⟨rfl, _⟩; rfl
      · rcases heq1 with ⟨rfl, rfl⟩
        exact absurd (List.mem_map.mpr ⟨(a₂, b), ht2, rfl⟩) hn.1
      · rcases heq2 with ⟨rfl, rfl⟩
        exact absurd (List.mem_map.mpr ⟨(a₁, b), ht1, rfl⟩) hn.1
      · exact ih ht1 ht2 hn.2

/-- Location isomorphism under `memo`: same field/index projection path, with
base address mapped by `lookupMemo`. -/
def LocIso (memo : List (Addr × Addr)) (loc₁ loc₂ : Loc) : Prop :=
  ∃ newAddr, lookupMemo memo (Footprint.locBaseAddr loc₁) = some newAddr ∧
    loc₂ = replaceBaseAddr newAddr loc₁

def OptLocIso (memo : List (Addr × Addr)) : Option Loc → Option Loc → Prop
  | none, none => True
  | some l₁, some l₂ => LocIso memo l₁ l₂
  | _, _ => False

theorem LocIso.mono {m₁ m₂ : List (Addr × Addr)} (hext : MemoExtends m₁ m₂)
    {l₁ l₂ : Loc} (h : LocIso m₁ l₁ l₂) : LocIso m₂ l₁ l₂ := by
  rcases h with ⟨a, hl, rfl⟩
  exact ⟨a, hext _ _ hl, rfl⟩

theorem OptLocIso.mono {m₁ m₂ : List (Addr × Addr)} (hext : MemoExtends m₁ m₂)
    {o₁ o₂ : Option Loc} (h : OptLocIso m₁ o₁ o₂) : OptLocIso m₂ o₁ o₂ := by
  cases o₁ <;> cases o₂ <;> simp only [OptLocIso] at h ⊢
  exact h.mono hext

/-- Structural value isomorphism under `memo`: identical primitives, types,
struct fields, slice/map headers, closure identities, and pointer targets
mapped consistently through `memo`. -/
def ValueIso (memo : List (Addr × Addr)) : GoValue → GoValue → Prop
  | .unit, .unit => True
  | .bool b₁, .bool b₂ => b₁ = b₂
  | .int n₁ k₁, .int n₂ k₂ => n₁ = n₂ ∧ k₁ = k₂
  | .float b₁ k₁, .float b₂ k₂ => b₁ = b₂ ∧ k₁ = k₂
  | .string s₁, .string s₂ => s₁ = s₂
  | .nil, .nil => True
  | .syncData p₁, .syncData p₂ => p₁ = p₂
  | .addr l₁, .addr l₂ => LocIso memo l₁ l₂
  | .interface d₁ i₁, .interface d₂ i₂ => d₁ = d₂ ∧ ValueIso memo i₁ i₂
  | .struct t₁ f₁, .struct t₂ f₂ =>
      t₁ = t₂ ∧
      f₁.toList.length = f₂.toList.length ∧
      ∀ idx : Nat, (h₁ : idx < f₁.toList.length) → (h₂ : idx < f₂.toList.length) →
        (f₁.toList[idx]'h₁).1 = (f₂.toList[idx]'h₂).1 ∧
        ValueIso memo (f₁.toList[idx]'h₁).2 (f₂.toList[idx]'h₂).2
  | .array e₁, .array e₂ =>
      e₁.toList.length = e₂.toList.length ∧
      ∀ idx : Nat, (h₁ : idx < e₁.toList.length) → (h₂ : idx < e₂.toList.length) →
        ValueIso memo (e₁.toList[idx]'h₁) (e₂.toList[idx]'h₂)
  | .slice s₁, .slice s₂ =>
      s₁.offset = s₂.offset ∧ s₁.len = s₂.len ∧ s₁.cap = s₂.cap ∧
      OptLocIso memo s₁.base s₂.base
  | .map m₁, .map m₂ => OptLocIso memo m₁.base m₂.base
  | .chan c₁, .chan c₂ => OptLocIso memo c₁.base c₂.base
  | .funcVal id₁ cap₁, .funcVal id₂ cap₂ =>
      id₁ = id₂ ∧
      cap₁.length = cap₂.length ∧
      ∀ idx : Nat, (h₁ : idx < cap₁.length) → (h₂ : idx < cap₂.length) →
        ValueIso memo (cap₁[idx]'h₁) (cap₂[idx]'h₂)
  | _, _ => False
termination_by v₁ _ => sizeOf v₁
decreasing_by
  · simp_wf; omega
  · simp_wf
    have hmem : f₁[idx] ∈ f₁ := Array.getElem_mem (by simpa using h₁)
    have hsz := Array.sizeOf_lt_of_mem hmem
    have hp : sizeOf (f₁[idx]).2 < sizeOf (f₁[idx]) := by
      cases f₁[idx]; simp only [Prod.mk.sizeOf_spec]; omega
    omega
  · simp_wf
    have hmem : e₁[idx] ∈ e₁ := Array.getElem_mem (by simpa using h₁)
    have hsz := Array.sizeOf_lt_of_mem hmem
    omega
  · simp_wf
    have hmem : (cap₁[idx]'h₁) ∈ cap₁ := List.getElem_mem h₁
    have hsz := List.sizeOf_lt_of_mem hmem
    omega

theorem ValueIso.mono {m₁ m₂ : List (Addr × Addr)} (hext : MemoExtends m₁ m₂)
    {v₁ v₂ : GoValue} (h : ValueIso m₁ v₁ v₂) : ValueIso m₂ v₁ v₂ := by
  match v₁ with
  | .unit | .bool _ | .int _ _ | .float _ _ | .string _ | .nil | .syncData _ =>
      cases v₂ <;> simp only [ValueIso] at h ⊢ <;> exact h
  | .addr _ =>
      cases v₂ <;> simp only [ValueIso] at h ⊢
      exact h.mono hext
  | .interface _ inner =>
      cases v₂ <;> simp only [ValueIso] at h ⊢
      exact ⟨h.1, ValueIso.mono hext h.2⟩
  | .struct _ f₁ =>
      cases v₂ <;> simp only [ValueIso] at h ⊢
      exact ⟨h.1, h.2.1, fun idx h₁ h₂ =>
        ⟨(h.2.2 idx h₁ h₂).1, ValueIso.mono hext (h.2.2 idx h₁ h₂).2⟩⟩
  | .array e₁ =>
      cases v₂ <;> simp only [ValueIso] at h ⊢
      exact ⟨h.1, fun idx h₁ h₂ => ValueIso.mono hext (h.2 idx h₁ h₂)⟩
  | .slice _ =>
      cases v₂ <;> simp only [ValueIso] at h ⊢
      exact ⟨h.1, h.2.1, h.2.2.1, h.2.2.2.mono hext⟩
  | .map _ =>
      cases v₂ <;> simp only [ValueIso] at h ⊢
      exact h.mono hext
  | .chan _ =>
      cases v₂ <;> simp only [ValueIso] at h ⊢
      exact h.mono hext
  | .funcVal _ cap₁ =>
      cases v₂ <;> simp only [ValueIso] at h ⊢
      exact ⟨h.1, h.2.1, fun idx h₁ h₂ => ValueIso.mono hext (h.2.2 idx h₁ h₂)⟩
termination_by sizeOf v₁
decreasing_by
  · simp_wf; omega
  · simp_wf
    have hmem : f₁[idx] ∈ f₁ := Array.getElem_mem (by simpa using h₁)
    have hsz := Array.sizeOf_lt_of_mem hmem
    have hp : sizeOf (f₁[idx]).2 < sizeOf (f₁[idx]) := by
      cases f₁[idx]; simp only [Prod.mk.sizeOf_spec]; omega
    omega
  · simp_wf
    have hmem : e₁[idx] ∈ e₁ := Array.getElem_mem (by simpa using h₁)
    have hsz := Array.sizeOf_lt_of_mem hmem
    omega
  · simp_wf
    have hmem : (cap₁[idx]'h₁) ∈ cap₁ := List.getElem_mem h₁
    have hsz := List.sizeOf_lt_of_mem hmem
    omega

/-- Structural `HeapCell` isomorphism under `memo`. -/
def CellIso (memo : List (Addr × Addr)) : HeapCell → HeapCell → Prop
  | .dead, .dead => True
  | .value t₁ v₁, .value t₂ v₂ => t₁ = t₂ ∧ ValueIso memo v₁ v₂
  | .mapPayload e₁ n₁, .mapPayload e₂ n₂ =>
      n₁ = n₂ ∧
      e₁.toList.length = e₂.toList.length ∧
      ∀ idx : Nat, (h₁ : idx < e₁.toList.length) → (h₂ : idx < e₂.toList.length) →
        (e₁.toList[idx]'h₁).1 = (e₂.toList[idx]'h₂).1 ∧
        ValueIso memo (e₁.toList[idx]'h₁).2.1 (e₂.toList[idx]'h₂).2.1 ∧
        ValueIso memo (e₁.toList[idx]'h₁).2.2 (e₂.toList[idx]'h₂).2.2
  | _, _ => False

theorem CellIso.mono {m₁ m₂ : List (Addr × Addr)} (hext : MemoExtends m₁ m₂)
    {c₁ c₂ : HeapCell} (h : CellIso m₁ c₁ c₂) : CellIso m₂ c₁ c₂ := by
  cases c₁ <;> cases c₂ <;> simp only [CellIso] at h ⊢
  · exact ⟨h.1, h.2.mono hext⟩
  · exact ⟨h.1, h.2.1, fun idx h₁ h₂ =>
      ⟨(h.2.2 idx h₁ h₂).1, (h.2.2 idx h₁ h₂).2.1.mono hext, (h.2.2 idx h₁ h₂).2.2.mono hext⟩⟩

/-- Every completed `(oldAddr, newAddr)` pair in `memo` (outside `pending`)
maps an original cell in `hOrig` to an isomorphic copied cell in `hCur`. -/
def MemoGraphIsoExcept (pending : List Addr) (memo : List (Addr × Addr))
    (hOrig hCur : Heap) : Prop :=
  ∀ oldAddr newAddr, (oldAddr, newAddr) ∈ memo → newAddr ∉ pending →
    ∃ c₁ c₂, hOrig[oldAddr.id]? = some c₁ ∧ hCur[newAddr.id]? = some c₂ ∧ CellIso memo c₁ c₂

abbrev MemoGraphIso (memo : List (Addr × Addr)) (hOrig hCur : Heap) : Prop :=
  MemoGraphIsoExcept [] memo hOrig hCur

/-- List-level `ValueIso` helper. -/
def ValueListIso (memo : List (Addr × Addr)) (xs ys : List GoValue) : Prop :=
  xs.length = ys.length ∧
  ∀ idx : Nat, (h₁ : idx < xs.length) → (h₂ : idx < ys.length) →
    ValueIso memo (xs[idx]'h₁) (ys[idx]'h₂)

def StructFieldsIso (memo : List (Addr × Addr))
    (xs ys : List (String × GoValue)) : Prop :=
  xs.length = ys.length ∧
  ∀ idx : Nat, (h₁ : idx < xs.length) → (h₂ : idx < ys.length) →
    (xs[idx]'h₁).1 = (ys[idx]'h₂).1 ∧
    ValueIso memo (xs[idx]'h₁).2 (ys[idx]'h₂).2

def MapEntriesIso (memo : List (Addr × Addr))
    (xs ys : List (Nat × GoValue × GoValue)) : Prop :=
  xs.length = ys.length ∧
  ∀ idx : Nat, (h₁ : idx < xs.length) → (h₂ : idx < ys.length) →
    (xs[idx]'h₁).1 = (ys[idx]'h₂).1 ∧
    ValueIso memo (xs[idx]'h₁).2.1 (ys[idx]'h₂).2.1 ∧
    ValueIso memo (xs[idx]'h₁).2.2 (ys[idx]'h₂).2.2

theorem ValueListIso.cons {memo : List (Addr × Addr)} {v v' : GoValue}
    {xs ys : List GoValue} (hv : ValueIso memo v v') (hrest : ValueListIso memo xs ys) :
    ValueListIso memo (v :: xs) (v' :: ys) := by
  refine ⟨by simp [hrest.1], ?_⟩
  intro idx h₁ h₂
  cases idx with
  | zero => exact hv
  | succ k => exact hrest.2 k (Nat.lt_of_succ_lt_succ h₁) (Nat.lt_of_succ_lt_succ h₂)

theorem StructFieldsIso.cons {memo : List (Addr × Addr)} {name : String} {v v' : GoValue}
    {xs ys : List (String × GoValue)} (hv : ValueIso memo v v')
    (hrest : StructFieldsIso memo xs ys) :
    StructFieldsIso memo ((name, v) :: xs) ((name, v') :: ys) := by
  refine ⟨by simp [hrest.1], ?_⟩
  intro idx h₁ h₂
  cases idx with
  | zero => exact ⟨rfl, hv⟩
  | succ k => exact hrest.2 k (Nat.lt_of_succ_lt_succ h₁) (Nat.lt_of_succ_lt_succ h₂)

theorem MapEntriesIso.cons {memo : List (Addr × Addr)} {id : Nat} {k k' v v' : GoValue}
    {xs ys : List (Nat × GoValue × GoValue)} (hk : ValueIso memo k k')
    (hv : ValueIso memo v v') (hrest : MapEntriesIso memo xs ys) :
    MapEntriesIso memo ((id, k, v) :: xs) ((id, k', v') :: ys) := by
  refine ⟨by simp [hrest.1], ?_⟩
  intro idx h₁ h₂
  cases idx with
  | zero => exact ⟨rfl, hk, hv⟩
  | succ j => exact hrest.2 j (Nat.lt_of_succ_lt_succ h₁) (Nat.lt_of_succ_lt_succ h₂)

private theorem addr_eq_of_id_eq {a b : Addr} (h : a.id = b.id) : a = b := by
  cases a; cases b; cases h; rfl

private theorem updateCell_const_spec {s s' : Store} {a : Addr} {cell : HeapCell}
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

theorem copy_iso_all (hOrig : Heap) (closures : ClosurePolicy)
    (hOrigBnd : HeapBounded hOrig.size hOrig) :
    ∀ fuel : Nat,
      (∀ pending st oldAddr newAddr st',
        HeapExtends hOrig.size hOrig st.store.heap →
        MemoWf hOrig.size st.store.heap.size st.memo →
        MemoGraphIsoExcept pending st.memo hOrig st.store.heap →
        oldAddr.id < hOrig.size →
        copyCell fuel closures st oldAddr = .ok (newAddr, st') →
        HeapExtends hOrig.size hOrig st'.store.heap ∧
        st.store.heap.size ≤ st'.store.heap.size ∧
        MemoExtends st.memo st'.memo ∧
        MemoWf hOrig.size st'.store.heap.size st'.memo ∧
        MemoGraphIsoExcept pending st'.memo hOrig st'.store.heap ∧
        lookupMemo st'.memo oldAddr = some newAddr) ∧
      (∀ pending st v v' st',
        HeapExtends hOrig.size hOrig st.store.heap →
        MemoWf hOrig.size st.store.heap.size st.memo →
        MemoGraphIsoExcept pending st.memo hOrig st.store.heap →
        ValueBounded hOrig.size v →
        copyValue fuel closures st v = .ok (v', st') →
        HeapExtends hOrig.size hOrig st'.store.heap ∧
        st.store.heap.size ≤ st'.store.heap.size ∧
        MemoExtends st.memo st'.memo ∧
        MemoWf hOrig.size st'.store.heap.size st'.memo ∧
        MemoGraphIsoExcept pending st'.memo hOrig st'.store.heap ∧
        ValueIso st'.memo v v') ∧
      (∀ pending st vs vs' st',
        HeapExtends hOrig.size hOrig st.store.heap →
        MemoWf hOrig.size st.store.heap.size st.memo →
        MemoGraphIsoExcept pending st.memo hOrig st.store.heap →
        (∀ v ∈ vs, ValueBounded hOrig.size v) →
        copyValueList fuel closures st vs = .ok (vs', st') →
        HeapExtends hOrig.size hOrig st'.store.heap ∧
        st.store.heap.size ≤ st'.store.heap.size ∧
        MemoExtends st.memo st'.memo ∧
        MemoWf hOrig.size st'.store.heap.size st'.memo ∧
        MemoGraphIsoExcept pending st'.memo hOrig st'.store.heap ∧
        ValueListIso st'.memo vs vs') ∧
      (∀ pending st fs fs' st',
        HeapExtends hOrig.size hOrig st.store.heap →
        MemoWf hOrig.size st.store.heap.size st.memo →
        MemoGraphIsoExcept pending st.memo hOrig st.store.heap →
        (∀ p ∈ fs, ValueBounded hOrig.size p.2) →
        copyStructFields fuel closures st fs = .ok (fs', st') →
        HeapExtends hOrig.size hOrig st'.store.heap ∧
        st.store.heap.size ≤ st'.store.heap.size ∧
        MemoExtends st.memo st'.memo ∧
        MemoWf hOrig.size st'.store.heap.size st'.memo ∧
        MemoGraphIsoExcept pending st'.memo hOrig st'.store.heap ∧
        StructFieldsIso st'.memo fs fs') ∧
      (∀ pending st es es' st',
        HeapExtends hOrig.size hOrig st.store.heap →
        MemoWf hOrig.size st.store.heap.size st.memo →
        MemoGraphIsoExcept pending st.memo hOrig st.store.heap →
        (∀ e ∈ es, ValueBounded hOrig.size e.2.1 ∧ ValueBounded hOrig.size e.2.2) →
        copyMapEntries fuel closures st es = .ok (es', st') →
        HeapExtends hOrig.size hOrig st'.store.heap ∧
        st.store.heap.size ≤ st'.store.heap.size ∧
        MemoExtends st.memo st'.memo ∧
        MemoWf hOrig.size st'.store.heap.size st'.memo ∧
        MemoGraphIsoExcept pending st'.memo hOrig st'.store.heap ∧
        MapEntriesIso st'.memo es es') := by
  intro fuel
  induction fuel with
  | zero =>
      refine ⟨?_, ?_, ?_, ?_, ?_⟩
      · intro pending st oldAddr newAddr st' hext hw hiso _ h
        unfold copyCell at h
        cases hl : lookupMemo st.memo oldAddr with
        | some a =>
            simp [hl] at h
            rcases h with ⟨rfl, rfl⟩
            exact ⟨hext, Nat.le_refl _, MemoExtends.refl _, hw, hiso, hl⟩
        | none => simp [hl] at h
      · intro pending st v v' st' _ _ _ _ h
        simp [copyValue] at h
      · intro pending st vs vs' st' hext hw hiso _ h
        cases vs with
        | nil =>
            simp [copyValueList] at h
            rcases h with ⟨rfl, rfl⟩
            exact ⟨hext, Nat.le_refl _, MemoExtends.refl _, hw, hiso, ⟨rfl, fun _ h₁ => by cases h₁⟩⟩
        | cons v rest =>
            simp [copyValueList, copyValue, bind, Except.bind] at h
      · intro pending st fs fs' st' hext hw hiso _ h
        cases fs with
        | nil =>
            simp [copyStructFields] at h
            rcases h with ⟨rfl, rfl⟩
            exact ⟨hext, Nat.le_refl _, MemoExtends.refl _, hw, hiso, ⟨rfl, fun _ h₁ => by cases h₁⟩⟩
        | cons p rest =>
            rcases p with ⟨name, v⟩
            simp [copyStructFields, copyValue, bind, Except.bind] at h
      · intro pending st es es' st' hext hw hiso _ h
        cases es with
        | nil =>
            simp [copyMapEntries] at h
            rcases h with ⟨rfl, rfl⟩
            exact ⟨hext, Nat.le_refl _, MemoExtends.refl _, hw, hiso, ⟨rfl, fun _ h₁ => by cases h₁⟩⟩
        | cons e rest =>
            rcases e with ⟨id, k, v⟩
            simp [copyMapEntries, copyValue, bind, Except.bind] at h
  | succ fuel' ih =>
      rcases ih with ⟨ihCell, ihVal, ihList, ihFields, ihMap⟩
      have hCell :
          ∀ pending st oldAddr newAddr st',
            HeapExtends hOrig.size hOrig st.store.heap →
            MemoWf hOrig.size st.store.heap.size st.memo →
            MemoGraphIsoExcept pending st.memo hOrig st.store.heap →
            oldAddr.id < hOrig.size →
            copyCell (fuel' + 1) closures st oldAddr = .ok (newAddr, st') →
            HeapExtends hOrig.size hOrig st'.store.heap ∧
            st.store.heap.size ≤ st'.store.heap.size ∧
            MemoExtends st.memo st'.memo ∧
            MemoWf hOrig.size st'.store.heap.size st'.memo ∧
            MemoGraphIsoExcept pending st'.memo hOrig st'.store.heap ∧
            lookupMemo st'.memo oldAddr = some newAddr := by
        intro pending st oldAddr newAddr st' hext hw hiso holdLt h
        unfold copyCell at h
        cases hl : lookupMemo st.memo oldAddr with
        | some a =>
            simp [hl] at h
            rcases h with ⟨rfl, rfl⟩
            exact ⟨hext, Nat.le_refl _, MemoExtends.refl _, hw, hiso, hl⟩
        | none =>
            simp only [hl] at h
            cases hlu : Heap.lookup st.store.heap (.base oldAddr) with
            | none => simp [hlu] at h
            | some cell =>
                simp only [hlu] at h
                have hCellCur : st.store.heap[oldAddr.id]? = some cell := by
                  simpa [Heap.lookup] using hlu
                have hCellOrig : hOrig[oldAddr.id]? = some cell := by
                  rw [← hext.preserved oldAddr.id holdLt]
                  exact hCellCur
                cases cell with
                | dead =>
                    simp only [Except.ok.injEq, Prod.mk.injEq] at h
                    rcases h with ⟨rfl, rfl⟩
                    have ha := allocCell_extends (cell := .dead) hext.size_le
                    let aNew := Footprint.locBaseAddr (st.store.allocCell .dead).1
                    have haId : aNew.id = st.store.heap.size := by
                      simp [aNew, Store.allocCell, Footprint.locBaseAddr]
                    have hmExt : MemoExtends st.memo ((oldAddr, aNew) :: st.memo) :=
                      MemoExtends.cons_fresh hl
                    have hw' : MemoWf hOrig.size (st.store.allocCell .dead).2.heap.size ((oldAddr, aNew) :: st.memo) := by
                      simpa [Store.allocCell] using hw.cons_fresh holdLt hl hext.size_le haId
                    have hiso' : MemoGraphIsoExcept pending ((oldAddr, aNew) :: st.memo) hOrig (st.store.allocCell .dead).2.heap := by
                      intro o n hmem hnotp
                      rcases List.mem_cons.mp hmem with hpair | htail
                      · rcases hpair with ⟨rfl, rfl⟩
                        refine ⟨.dead, .dead, hCellOrig, ?_, trivial⟩
                        simp [aNew, Store.allocCell, Footprint.locBaseAddr]
                      · rcases hiso o n htail hnotp with ⟨c₁, c₂, ho, hc, hci⟩
                        have hnlt : n.id < st.store.heap.size := hw.vals_lt (o, n) htail
                        refine ⟨c₁, c₂, ho, ?_, hci.mono hmExt⟩
                        simp only [Store.allocCell, Array.getElem?_push_lt hnlt]
                        rw [← Array.getElem?_eq_getElem hnlt]
                        exact hc
                    refine ⟨hext.trans ha.1, ha.1.size_le, hmExt, hw', hiso', ?_⟩
                    simp [lookupMemo]
                | chanPayload _ _ _ => simp at h
                | value ty v =>
                    dsimp only at h
                    have ha := allocCell_extends (cell := .value ty v) hext.size_le
                    let allocRes := st.store.allocCell (.value ty v)
                    let aNew := Footprint.locBaseAddr allocRes.1
                    have haId : aNew.id = st.store.heap.size := by
                      simp [aNew, allocRes, Store.allocCell, Footprint.locBaseAddr]
                    let st1 : CopyState := { store := allocRes.2, memo := (oldAddr, aNew) :: st.memo }
                    have hmExt1 : MemoExtends st.memo st1.memo := MemoExtends.cons_fresh hl
                    have hext1 : HeapExtends hOrig.size hOrig st1.store.heap := hext.trans ha.1
                    have hw1 : MemoWf hOrig.size st1.store.heap.size st1.memo := by
                      simpa [st1, allocRes, Store.allocCell] using hw.cons_fresh holdLt hl hext.size_le haId
                    have hiso1 : MemoGraphIsoExcept (aNew :: pending) st1.memo hOrig st1.store.heap := by
                      intro o n hmem hnotp
                      rcases List.mem_cons.mp hmem with hpair | htail
                      · rcases hpair with ⟨rfl, rfl⟩
                        exfalso
                        exact hnotp (List.mem_cons_self ..)
                      · have hnotp' : n ∉ pending := fun hp => hnotp (List.mem_cons_of_mem _ hp)
                        rcases hiso o n htail hnotp' with ⟨c₁, c₂, ho, hc, hci⟩
                        have hnlt : n.id < st.store.heap.size := hw.vals_lt (o, n) htail
                        refine ⟨c₁, c₂, ho, ?_, hci.mono hmExt1⟩
                        simp only [st1, allocRes, Store.allocCell, Array.getElem?_push_lt hnlt]
                        rw [← Array.getElem?_eq_getElem hnlt]
                        exact hc
                    have hvBnd : ValueBounded hOrig.size v := by
                      have hcb := hOrigBnd oldAddr.id holdLt (.value ty v) hCellOrig
                      intro a haRef
                      exact hcb a haRef
                    cases hcv : copyValue fuel' closures st1 v with
                    | error e =>
                        have hcv' : copyValue fuel' closures { store := (st.store.allocCell (.value ty v)).2, memo := (oldAddr, Footprint.locBaseAddr (st.store.allocCell (.value ty v)).1) :: st.memo } v = .error e := hcv
                        simp [hcv', bind, Except.bind] at h
                    | ok pair =>
                        rcases pair with ⟨v', st2⟩
                        have hcv' : copyValue fuel' closures { store := (st.store.allocCell (.value ty v)).2, memo := (oldAddr, Footprint.locBaseAddr (st.store.allocCell (.value ty v)).1) :: st.memo } v = .ok (v', st2) := hcv
                        simp only [hcv', bind, Except.bind] at h
                        have rv := ihVal (aNew :: pending) st1 v v' st2 hext1 hw1 hiso1 hvBnd hcv
                        cases hup : st2.store.updateCell aNew (fun _ => .ok (.value ty v')) with
                        | error e =>
                            have hup' : st2.store.updateCell (Footprint.locBaseAddr (st.store.allocCell (.value ty v)).1) (fun _ => .ok (.value ty v')) = .error e := hup
                            simp [hup'] at h
                        | ok s3 =>
                            have hup' : st2.store.updateCell (Footprint.locBaseAddr (st.store.allocCell (.value ty v)).1) (fun _ => .ok (.value ty v')) = .ok s3 := hup
                            simp only [hup', Except.ok.injEq, Prod.mk.injEq] at h
                            rcases h with ⟨rfl, rfl⟩
                            have huExt := updateCell_fresh_extends ha.2 hup
                            have hupSpec := updateCell_const_spec hup
                            have hs3Size : s3.heap.size = st2.store.heap.size := hupSpec.1
                            have hLookupOld : lookupMemo st2.memo oldAddr = some aNew :=
                              rv.2.2.1 oldAddr aNew (by simp [st1, lookupMemo])
                            have hMemOld : (oldAddr, aNew) ∈ st2.memo :=
                              lookupMemo_some_implies_mem hLookupOld
                            have hiso3 : MemoGraphIsoExcept pending st2.memo hOrig s3.heap := by
                              intro o n hmem hnotp
                              by_cases hEqN : n = aNew
                              · subst hEqN
                                have hEqO : o = oldAddr := rv.2.2.2.1.target_unique hmem hMemOld
                                subst hEqO
                                exact ⟨.value ty v, .value ty v', hCellOrig, hupSpec.2.1, ⟨rfl, rv.2.2.2.2.2⟩⟩
                              · have hnotCons : n ∉ aNew :: pending := by
                                  intro hm
                                  rcases List.mem_cons.mp hm with h1 | h2
                                  · exact hEqN h1
                                  · exact hnotp h2
                                rcases rv.2.2.2.2.1 o n hmem hnotCons with ⟨c₁, c₂, ho, hc, hci⟩
                                have hneId : n.id ≠ aNew.id := fun heqId => hEqN (addr_eq_of_id_eq heqId)
                                exact ⟨c₁, c₂, ho, by rw [hupSpec.2.2 n.id hneId]; exact hc, hci⟩
                            refine ⟨rv.1.trans huExt, by rw [hs3Size]; exact Nat.le_trans ha.1.size_le rv.2.1,
                              hmExt1.trans rv.2.2.1, by rw [hs3Size]; exact rv.2.2.2.1, hiso3, hLookupOld⟩
                | mapPayload entries nextId =>
                    dsimp only at h
                    have ha := allocCell_extends (cell := .mapPayload #[] nextId) hext.size_le
                    let allocRes := st.store.allocCell (.mapPayload #[] nextId)
                    let aNew := Footprint.locBaseAddr allocRes.1
                    have haId : aNew.id = st.store.heap.size := by
                      simp [aNew, allocRes, Store.allocCell, Footprint.locBaseAddr]
                    let st1 : CopyState := { store := allocRes.2, memo := (oldAddr, aNew) :: st.memo }
                    have hmExt1 : MemoExtends st.memo st1.memo := MemoExtends.cons_fresh hl
                    have hext1 : HeapExtends hOrig.size hOrig st1.store.heap := hext.trans ha.1
                    have hw1 : MemoWf hOrig.size st1.store.heap.size st1.memo := by
                      simpa [st1, allocRes, Store.allocCell] using hw.cons_fresh holdLt hl hext.size_le haId
                    have hiso1 : MemoGraphIsoExcept (aNew :: pending) st1.memo hOrig st1.store.heap := by
                      intro o n hmem hnotp
                      rcases List.mem_cons.mp hmem with hpair | htail
                      · rcases hpair with ⟨rfl, rfl⟩
                        exfalso
                        exact hnotp (List.mem_cons_self ..)
                      · have hnotp' : n ∉ pending := fun hp => hnotp (List.mem_cons_of_mem _ hp)
                        rcases hiso o n htail hnotp' with ⟨c₁, c₂, ho, hc, hci⟩
                        have hnlt : n.id < st.store.heap.size := hw.vals_lt (o, n) htail
                        refine ⟨c₁, c₂, ho, ?_, hci.mono hmExt1⟩
                        simp only [st1, allocRes, Store.allocCell, Array.getElem?_push_lt hnlt]
                        rw [← Array.getElem?_eq_getElem hnlt]
                        exact hc
                    have heBnd : ∀ e ∈ entries.toList, ValueBounded hOrig.size e.2.1 ∧ ValueBounded hOrig.size e.2.2 := by
                      have hcb := hOrigBnd oldAddr.id holdLt (.mapPayload entries nextId) hCellOrig
                      intro e he
                      refine ⟨fun a haRef => hcb a ⟨e, he, Or.inl haRef⟩,
                              fun a haRef => hcb a ⟨e, he, Or.inr haRef⟩⟩
                    cases hcm : copyMapEntries fuel' closures st1 entries.toList with
                    | error e =>
                        have hcm' : copyMapEntries fuel' closures { store := (st.store.allocCell (.mapPayload #[] nextId)).2, memo := (oldAddr, Footprint.locBaseAddr (st.store.allocCell (.mapPayload #[] nextId)).1) :: st.memo } entries.toList = .error e := hcm
                        simp [hcm', bind, Except.bind] at h
                    | ok pair =>
                        rcases pair with ⟨entries', st2⟩
                        have hcm' : copyMapEntries fuel' closures { store := (st.store.allocCell (.mapPayload #[] nextId)).2, memo := (oldAddr, Footprint.locBaseAddr (st.store.allocCell (.mapPayload #[] nextId)).1) :: st.memo } entries.toList = .ok (entries', st2) := hcm
                        simp only [hcm', bind, Except.bind] at h
                        have rm := ihMap (aNew :: pending) st1 entries.toList entries' st2 hext1 hw1 hiso1 heBnd hcm
                        cases hup : st2.store.updateCell aNew (fun _ => .ok (.mapPayload entries'.toArray nextId)) with
                        | error e =>
                            have hup' : st2.store.updateCell (Footprint.locBaseAddr (st.store.allocCell (.mapPayload #[] nextId)).1) (fun _ => .ok (.mapPayload entries'.toArray nextId)) = .error e := hup
                            simp [hup'] at h
                        | ok s3 =>
                            have hup' : st2.store.updateCell (Footprint.locBaseAddr (st.store.allocCell (.mapPayload #[] nextId)).1) (fun _ => .ok (.mapPayload entries'.toArray nextId)) = .ok s3 := hup
                            simp only [hup', Except.ok.injEq, Prod.mk.injEq] at h
                            rcases h with ⟨rfl, rfl⟩
                            have huExt := updateCell_fresh_extends ha.2 hup
                            have hupSpec := updateCell_const_spec hup
                            have hs3Size : s3.heap.size = st2.store.heap.size := hupSpec.1
                            have hLookupOld : lookupMemo st2.memo oldAddr = some aNew :=
                              rm.2.2.1 oldAddr aNew (by simp [st1, lookupMemo])
                            have hMemOld : (oldAddr, aNew) ∈ st2.memo :=
                              lookupMemo_some_implies_mem hLookupOld
                            have hiso3 : MemoGraphIsoExcept pending st2.memo hOrig s3.heap := by
                              intro o n hmem hnotp
                              by_cases hEqN : n = aNew
                              · subst hEqN
                                have hEqO : o = oldAddr := rm.2.2.2.1.target_unique hmem hMemOld
                                subst hEqO
                                refine ⟨.mapPayload entries nextId, .mapPayload entries'.toArray nextId, hCellOrig, hupSpec.2.1, ?_⟩
                                simp only [CellIso, List.toList_toArray]
                                exact ⟨trivial, rm.2.2.2.2.2.1, rm.2.2.2.2.2.2⟩
                              · have hnotCons : n ∉ aNew :: pending := by
                                  intro hm
                                  rcases List.mem_cons.mp hm with h1 | h2
                                  · exact hEqN h1
                                  · exact hnotp h2
                                rcases rm.2.2.2.2.1 o n hmem hnotCons with ⟨c₁, c₂, ho, hc, hci⟩
                                have hneId : n.id ≠ aNew.id := fun heqId => hEqN (addr_eq_of_id_eq heqId)
                                exact ⟨c₁, c₂, ho, by rw [hupSpec.2.2 n.id hneId]; exact hc, hci⟩
                            refine ⟨rm.1.trans huExt, by rw [hs3Size]; exact Nat.le_trans ha.1.size_le rm.2.1,
                              hmExt1.trans rm.2.2.1, by rw [hs3Size]; exact rm.2.2.2.1, hiso3, hLookupOld⟩
      have hVal :
          ∀ pending st v v' st',
            HeapExtends hOrig.size hOrig st.store.heap →
            MemoWf hOrig.size st.store.heap.size st.memo →
            MemoGraphIsoExcept pending st.memo hOrig st.store.heap →
            ValueBounded hOrig.size v →
            copyValue (fuel' + 1) closures st v = .ok (v', st') →
            HeapExtends hOrig.size hOrig st'.store.heap ∧
            st.store.heap.size ≤ st'.store.heap.size ∧
            MemoExtends st.memo st'.memo ∧
            MemoWf hOrig.size st'.store.heap.size st'.memo ∧
            MemoGraphIsoExcept pending st'.memo hOrig st'.store.heap ∧
            ValueIso st'.memo v v' := by
        intro pending st v v' st' hext hw hiso hvb h
        unfold copyValue at h
        cases v with
        | unit =>
            simp only [Except.ok.injEq, Prod.mk.injEq] at h; rcases h with ⟨rfl, rfl⟩
            exact ⟨hext, Nat.le_refl _, MemoExtends.refl _, hw, hiso, by simp [ValueIso]⟩
        | bool _ =>
            simp only [Except.ok.injEq, Prod.mk.injEq] at h; rcases h with ⟨rfl, rfl⟩
            exact ⟨hext, Nat.le_refl _, MemoExtends.refl _, hw, hiso, by simp [ValueIso]⟩
        | int _ _ =>
            simp only [Except.ok.injEq, Prod.mk.injEq] at h; rcases h with ⟨rfl, rfl⟩
            exact ⟨hext, Nat.le_refl _, MemoExtends.refl _, hw, hiso, by simp [ValueIso]⟩
        | float _ _ =>
            simp only [Except.ok.injEq, Prod.mk.injEq] at h; rcases h with ⟨rfl, rfl⟩
            exact ⟨hext, Nat.le_refl _, MemoExtends.refl _, hw, hiso, by simp [ValueIso]⟩
        | string _ =>
            simp only [Except.ok.injEq, Prod.mk.injEq] at h; rcases h with ⟨rfl, rfl⟩
            exact ⟨hext, Nat.le_refl _, MemoExtends.refl _, hw, hiso, by simp [ValueIso]⟩
        | nil =>
            simp only [Except.ok.injEq, Prod.mk.injEq] at h; rcases h with ⟨rfl, rfl⟩
            exact ⟨hext, Nat.le_refl _, MemoExtends.refl _, hw, hiso, by simp [ValueIso]⟩
        | syncData _ =>
            simp only [Except.ok.injEq, Prod.mk.injEq] at h; rcases h with ⟨rfl, rfl⟩
            exact ⟨hext, Nat.le_refl _, MemoExtends.refl _, hw, hiso, by simp [ValueIso]⟩
        | addr loc =>
            dsimp only at h
            have hlt : (Footprint.locBaseAddr loc).id < hOrig.size := hvb _ (by simp [ValueRef])
            cases hc : copyCell fuel' closures st (Footprint.locBaseAddr loc) with
            | error e => simp [hc, bind, Except.bind] at h
            | ok pair =>
                rcases pair with ⟨newAddr, st1⟩
                simp only [hc, bind, Except.bind, Except.ok.injEq, Prod.mk.injEq] at h
                rcases h with ⟨rfl, rfl⟩
                have hr := ihCell pending st (Footprint.locBaseAddr loc) newAddr st1 hext hw hiso hlt hc
                refine ⟨hr.1, hr.2.1, hr.2.2.1, hr.2.2.2.1, hr.2.2.2.2.1, ?_⟩
                simp only [ValueIso]
                exact ⟨newAddr, hr.2.2.2.2.2, rfl⟩
        | interface dyn inner =>
            dsimp only at h
            have hiBnd : ValueBounded hOrig.size inner := fun a ha => hvb a (by simpa [ValueRef] using ha)
            cases hc : copyValue fuel' closures st inner with
            | error e => simp [hc, bind, Except.bind] at h
            | ok pair =>
                rcases pair with ⟨inner', st1⟩
                simp only [hc, bind, Except.bind, Except.ok.injEq, Prod.mk.injEq] at h
                rcases h with ⟨rfl, rfl⟩
                have hr := ihVal pending st inner inner' st1 hext hw hiso hiBnd hc
                refine ⟨hr.1, hr.2.1, hr.2.2.1, hr.2.2.2.1, hr.2.2.2.2.1, ?_⟩
                simp only [ValueIso]
                exact ⟨trivial, hr.2.2.2.2.2⟩
        | struct tid fields =>
            dsimp only at h
            have hfBnd : ∀ p ∈ fields.toList, ValueBounded hOrig.size p.2 := fun p hp a ha =>
              hvb a (by simp only [ValueRef]; exact ⟨p, hp, ha⟩)
            cases hc : copyStructFields fuel' closures st fields.toList with
            | error e => simp [hc, bind, Except.bind] at h
            | ok pair =>
                rcases pair with ⟨fields', st1⟩
                simp only [hc, bind, Except.bind, Except.ok.injEq, Prod.mk.injEq] at h
                rcases h with ⟨rfl, rfl⟩
                have hr := ihFields pending st fields.toList fields' st1 hext hw hiso hfBnd hc
                refine ⟨hr.1, hr.2.1, hr.2.2.1, hr.2.2.2.1, hr.2.2.2.2.1, ?_⟩
                simp only [ValueIso, List.toList_toArray]
                exact ⟨trivial, hr.2.2.2.2.2.1, hr.2.2.2.2.2.2⟩
        | array elems =>
            dsimp only at h
            have heBnd : ∀ e ∈ elems.toList, ValueBounded hOrig.size e := fun e he a ha =>
              hvb a (by simp only [ValueRef]; exact ⟨e, he, ha⟩)
            cases hc : copyValueList fuel' closures st elems.toList with
            | error e => simp [hc, bind, Except.bind] at h
            | ok pair =>
                rcases pair with ⟨elems', st1⟩
                simp only [hc, bind, Except.bind, Except.ok.injEq, Prod.mk.injEq] at h
                rcases h with ⟨rfl, rfl⟩
                have hr := ihList pending st elems.toList elems' st1 hext hw hiso heBnd hc
                refine ⟨hr.1, hr.2.1, hr.2.2.1, hr.2.2.2.1, hr.2.2.2.2.1, ?_⟩
                simp only [ValueIso, List.toList_toArray]
                exact ⟨hr.2.2.2.2.2.1, hr.2.2.2.2.2.2⟩
        | slice sv =>
            dsimp only at h
            cases hbase : sv.base with
            | none =>
                simp only [hbase, Except.ok.injEq, Prod.mk.injEq] at h
                rcases h with ⟨rfl, rfl⟩
                refine ⟨hext, Nat.le_refl _, MemoExtends.refl _, hw, hiso, ?_⟩
                simp only [ValueIso, OptLocIso, hbase]
                exact ⟨trivial, trivial, trivial, trivial⟩
            | some loc =>
                simp only [hbase] at h
                have hlt : (Footprint.locBaseAddr loc).id < hOrig.size :=
                  hvb _ (by simp only [ValueRef]; exact ⟨loc, hbase, rfl⟩)
                cases hc : copyCell fuel' closures st (Footprint.locBaseAddr loc) with
                | error e => simp [hc, bind, Except.bind] at h
                | ok pair =>
                    rcases pair with ⟨newAddr, st1⟩
                    simp only [hc, bind, Except.bind, Except.ok.injEq, Prod.mk.injEq] at h
                    rcases h with ⟨rfl, rfl⟩
                    have hr := ihCell pending st (Footprint.locBaseAddr loc) newAddr st1 hext hw hiso hlt hc
                    refine ⟨hr.1, hr.2.1, hr.2.2.1, hr.2.2.2.1, hr.2.2.2.2.1, ?_⟩
                    simp only [ValueIso, OptLocIso, hbase]
                    exact ⟨trivial, trivial, trivial, ⟨newAddr, hr.2.2.2.2.2, rfl⟩⟩
        | map mv =>
            dsimp only at h
            cases hbase : mv.base with
            | none =>
                simp only [hbase, Except.ok.injEq, Prod.mk.injEq] at h
                rcases h with ⟨rfl, rfl⟩
                exact ⟨hext, Nat.le_refl _, MemoExtends.refl _, hw, hiso, by simp [ValueIso, OptLocIso, hbase]⟩
            | some loc =>
                simp only [hbase] at h
                have hlt : (Footprint.locBaseAddr loc).id < hOrig.size :=
                  hvb _ (by simp only [ValueRef]; exact ⟨loc, hbase, rfl⟩)
                cases hc : copyCell fuel' closures st (Footprint.locBaseAddr loc) with
                | error e => simp [hc, bind, Except.bind] at h
                | ok pair =>
                    rcases pair with ⟨newAddr, st1⟩
                    simp only [hc, bind, Except.bind, Except.ok.injEq, Prod.mk.injEq] at h
                    rcases h with ⟨rfl, rfl⟩
                    have hr := ihCell pending st (Footprint.locBaseAddr loc) newAddr st1 hext hw hiso hlt hc
                    refine ⟨hr.1, hr.2.1, hr.2.2.1, hr.2.2.2.1, hr.2.2.2.2.1, ?_⟩
                    simp [ValueIso, OptLocIso, hbase]
                    exact ⟨newAddr, hr.2.2.2.2.2, rfl⟩
        | chan _ => simp at h
        | funcVal fid captured =>
            dsimp only at h
            cases closures with
            | refuse => simp at h
            | copyEnvironment =>
                dsimp only at h
                have hcBnd : ∀ c ∈ captured, ValueBounded hOrig.size c := fun c hc a ha =>
                  hvb a (by simp only [ValueRef]; exact ⟨c, hc, ha⟩)
                cases hc : copyValueList fuel' .copyEnvironment st captured with
                | error e => simp [hc, bind, Except.bind] at h
                | ok pair =>
                    rcases pair with ⟨captured', st1⟩
                    simp only [hc, bind, Except.bind, Except.ok.injEq, Prod.mk.injEq] at h
                    rcases h with ⟨rfl, rfl⟩
                    have hr := ihList pending st captured captured' st1 hext hw hiso hcBnd hc
                    refine ⟨hr.1, hr.2.1, hr.2.2.1, hr.2.2.2.1, hr.2.2.2.2.1, ?_⟩
                    simp only [ValueIso]
                    exact ⟨trivial, hr.2.2.2.2.2.1, hr.2.2.2.2.2.2⟩
      have hList :
          ∀ pending st vs vs' st',
            HeapExtends hOrig.size hOrig st.store.heap →
            MemoWf hOrig.size st.store.heap.size st.memo →
            MemoGraphIsoExcept pending st.memo hOrig st.store.heap →
            (∀ v ∈ vs, ValueBounded hOrig.size v) →
            copyValueList (fuel' + 1) closures st vs = .ok (vs', st') →
            HeapExtends hOrig.size hOrig st'.store.heap ∧
            st.store.heap.size ≤ st'.store.heap.size ∧
            MemoExtends st.memo st'.memo ∧
            MemoWf hOrig.size st'.store.heap.size st'.memo ∧
            MemoGraphIsoExcept pending st'.memo hOrig st'.store.heap ∧
            ValueListIso st'.memo vs vs' := by
        intro pending st vs
        induction vs generalizing st with
        | nil =>
            intro vs' st' hext hw hiso _ h
            simp [copyValueList] at h
            rcases h with ⟨rfl, rfl⟩
            exact ⟨hext, Nat.le_refl _, MemoExtends.refl _, hw, hiso, ⟨rfl, fun _ h₁ => by cases h₁⟩⟩
        | cons v rest ihv =>
            intro vs' st' hext hw hiso hall h
            unfold copyValueList at h
            cases hv : copyValue (fuel' + 1) closures st v with
            | error e => simp [hv, bind, Except.bind] at h
            | ok pair1 =>
                rcases pair1 with ⟨v', st1⟩
                simp only [hv, bind, Except.bind] at h
                have r1 := hVal pending st v v' st1 hext hw hiso (hall v (List.mem_cons_self ..)) hv
                cases hr : copyValueList (fuel' + 1) closures st1 rest with
                | error e => simp [hr] at h
                | ok pair2 =>
                    rcases pair2 with ⟨rest', st2⟩
                    simp only [hr, Except.ok.injEq, Prod.mk.injEq] at h
                    rcases h with ⟨rfl, rfl⟩
                    have r2 := ihv st1 rest' st2 r1.1 r1.2.2.2.1 r1.2.2.2.2.1
                      (fun x hx => hall x (List.mem_cons_of_mem _ hx)) hr
                    exact ⟨r2.1, Nat.le_trans r1.2.1 r2.2.1, r1.2.2.1.trans r2.2.2.1,
                      r2.2.2.2.1, r2.2.2.2.2.1,
                      ValueListIso.cons (r1.2.2.2.2.2.mono r2.2.2.1) r2.2.2.2.2.2⟩
      have hFields :
          ∀ pending st fs fs' st',
            HeapExtends hOrig.size hOrig st.store.heap →
            MemoWf hOrig.size st.store.heap.size st.memo →
            MemoGraphIsoExcept pending st.memo hOrig st.store.heap →
            (∀ p ∈ fs, ValueBounded hOrig.size p.2) →
            copyStructFields (fuel' + 1) closures st fs = .ok (fs', st') →
            HeapExtends hOrig.size hOrig st'.store.heap ∧
            st.store.heap.size ≤ st'.store.heap.size ∧
            MemoExtends st.memo st'.memo ∧
            MemoWf hOrig.size st'.store.heap.size st'.memo ∧
            MemoGraphIsoExcept pending st'.memo hOrig st'.store.heap ∧
            StructFieldsIso st'.memo fs fs' := by
        intro pending st fs
        induction fs generalizing st with
        | nil =>
            intro fs' st' hext hw hiso _ h
            simp [copyStructFields] at h
            rcases h with ⟨rfl, rfl⟩
            exact ⟨hext, Nat.le_refl _, MemoExtends.refl _, hw, hiso, ⟨rfl, fun _ h₁ => by cases h₁⟩⟩
        | cons p rest ihf =>
            rcases p with ⟨name, v⟩
            intro fs' st' hext hw hiso hall h
            unfold copyStructFields at h
            cases hv : copyValue (fuel' + 1) closures st v with
            | error e => simp [hv, bind, Except.bind] at h
            | ok pair1 =>
                rcases pair1 with ⟨v', st1⟩
                simp only [hv, bind, Except.bind] at h
                have r1 := hVal pending st v v' st1 hext hw hiso (hall (name, v) (List.mem_cons_self ..)) hv
                cases hr : copyStructFields (fuel' + 1) closures st1 rest with
                | error e => simp [hr] at h
                | ok pair2 =>
                    rcases pair2 with ⟨rest', st2⟩
                    simp only [hr, Except.ok.injEq, Prod.mk.injEq] at h
                    rcases h with ⟨rfl, rfl⟩
                    have r2 := ihf st1 rest' st2 r1.1 r1.2.2.2.1 r1.2.2.2.2.1
                      (fun x hx => hall x (List.mem_cons_of_mem _ hx)) hr
                    exact ⟨r2.1, Nat.le_trans r1.2.1 r2.2.1, r1.2.2.1.trans r2.2.2.1,
                      r2.2.2.2.1, r2.2.2.2.2.1,
                      StructFieldsIso.cons (r1.2.2.2.2.2.mono r2.2.2.1) r2.2.2.2.2.2⟩
      have hMap :
          ∀ pending st es es' st',
            HeapExtends hOrig.size hOrig st.store.heap →
            MemoWf hOrig.size st.store.heap.size st.memo →
            MemoGraphIsoExcept pending st.memo hOrig st.store.heap →
            (∀ e ∈ es, ValueBounded hOrig.size e.2.1 ∧ ValueBounded hOrig.size e.2.2) →
            copyMapEntries (fuel' + 1) closures st es = .ok (es', st') →
            HeapExtends hOrig.size hOrig st'.store.heap ∧
            st.store.heap.size ≤ st'.store.heap.size ∧
            MemoExtends st.memo st'.memo ∧
            MemoWf hOrig.size st'.store.heap.size st'.memo ∧
            MemoGraphIsoExcept pending st'.memo hOrig st'.store.heap ∧
            MapEntriesIso st'.memo es es' := by
        intro pending st es
        induction es generalizing st with
        | nil =>
            intro es' st' hext hw hiso _ h
            simp [copyMapEntries] at h
            rcases h with ⟨rfl, rfl⟩
            exact ⟨hext, Nat.le_refl _, MemoExtends.refl _, hw, hiso, ⟨rfl, fun _ h₁ => by cases h₁⟩⟩
        | cons e rest ihm =>
            rcases e with ⟨id, k, v⟩
            intro es' st' hext hw hiso hall h
            unfold copyMapEntries at h
            have hkv := hall (id, k, v) (List.mem_cons_self ..)
            cases hk : copyValue (fuel' + 1) closures st k with
            | error err => simp [hk, bind, Except.bind] at h
            | ok pair1 =>
                rcases pair1 with ⟨k', st1⟩
                simp only [hk, bind, Except.bind] at h
                have r1 := hVal pending st k k' st1 hext hw hiso hkv.1 hk
                cases hv : copyValue (fuel' + 1) closures st1 v with
                | error err => simp [hv] at h
                | ok pair2 =>
                    rcases pair2 with ⟨v', st2⟩
                    simp only [hv] at h
                    have r2 := hVal pending st1 v v' st2 r1.1 r1.2.2.2.1 r1.2.2.2.2.1 hkv.2 hv
                    cases hr : copyMapEntries (fuel' + 1) closures st2 rest with
                    | error err => simp [hr] at h
                    | ok pair3 =>
                        rcases pair3 with ⟨rest', st3⟩
                        simp only [hr, Except.ok.injEq, Prod.mk.injEq] at h
                        rcases h with ⟨rfl, rfl⟩
                        have r3 := ihm st2 rest' st3 r2.1 r2.2.2.2.1 r2.2.2.2.2.1
                          (fun x hx => hall x (List.mem_cons_of_mem _ hx)) hr
                        exact ⟨r3.1, Nat.le_trans (Nat.le_trans r1.2.1 r2.2.1) r3.2.1,
                          (r1.2.2.1.trans r2.2.2.1).trans r3.2.2.1,
                          r3.2.2.2.1, r3.2.2.2.2.1,
                          MapEntriesIso.cons
                            (r1.2.2.2.2.2.mono (r2.2.2.1.trans r3.2.2.1))
                            (r2.2.2.2.2.2.mono r3.2.2.1)
                            r3.2.2.2.2.2⟩
      exact ⟨hCell, hVal, hList, hFields, hMap⟩

/-- **Theorem (`copyValue_isomorphic`):**
For any well-formed heap (`HeapBounded s.heap.size s.heap`) and value
(`ValueBounded s.heap.size v`), deep-copying `v` produces a value `v'` that is
structurally isomorphic to `v` under the bijective memo `st'.memo`, and every
memoized heap cell in `st'.memo` is structurally isomorphic to its original
cell in `s.heap` (preserving primitives, struct layouts, slice/map headers,
closure identities, shared internal aliases, and cycles). -/
theorem copyValue_isomorphic (fuel : Nat) (closures : ClosurePolicy)
    (s : Store) (v v' : GoValue) (st' : CopyState)
    (hHeapBnd : HeapBounded s.heap.size s.heap)
    (hValBnd : ValueBounded s.heap.size v)
    (h : copyValue fuel closures { store := s } v = .ok (v', st')) :
    MemoWf s.heap.size st'.store.heap.size st'.memo ∧
    ValueIso st'.memo v v' ∧
    MemoGraphIso st'.memo s.heap st'.store.heap := by
  have r := (copy_iso_all s.heap closures hHeapBnd fuel).2.1
    [] { store := s } v v' st'
    (HeapExtends.refl _ _) (MemoWf.nil _ _) (fun _ _ hm => by cases hm) hValBnd h
  exact ⟨r.2.2.2.1, r.2.2.2.2.2, r.2.2.2.2.1⟩

end Monolift.BoundaryIsoProofs

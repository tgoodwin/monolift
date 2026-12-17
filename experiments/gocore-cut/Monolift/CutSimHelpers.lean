import Monolift.BoundaryIsoProofs
import Monolift.CutFragment

namespace Monolift.CutSimHelpers

open GoLean GoLean.GoCore GoLean.GoCore.Machine
open Monolift.Boundary Monolift.BoundaryProofs Monolift.BoundaryIsoProofs Monolift.CutFragment

/-!
Layer 3A (Simulation Helpers):
Bijective heap/environment/configuration isomorphism (`SimMemo`, `HeapIso`,
`EnvIso`, `CutConfigIso`) and operation-level isomorphism lemmas over GoCore's
real `Ops` and `Machine` helpers (`loadLoc`, `storeLoc`, `Store.alloc`,
`allocDecls`, `bindParams`, `loadResults`, `valueEq`, `applyStrictOpPick`,
`storeTarget.plan`, `applyStmtOp.plan`, `enterFramePickV`), plus exact equality
for pointer-free values (`valueIso_eq_of_pointerFree`).

Every operation lemma is a FORWARD simulation: an `.ok` result of the local
(`L`) run is matched by an `.ok` result of the boundary (`B`) run with
isomorphic payloads, and — where the operation can raise a recoverable Go
panic — a panic of the local run is the same panic of the boundary run.
The one place the converse direction is needed (`Mem.storeThrough`, whose
retag fallback branches on the strict store's FAILURE) is obtained from the
forward lemma under the inverse map (`SimMemo.symm`, `HeapIso.symm`).
-/

/-! ## Index-wise list relations -/

/-- Index-wise lifting of a relation to two lists of equal length. -/
def ListRel {α β : Type} (R : α → β → Prop) (xs : List α) (ys : List β) : Prop :=
  xs.length = ys.length ∧
  ∀ idx : Nat, (h₁ : idx < xs.length) → (h₂ : idx < ys.length) → R (xs[idx]'h₁) (ys[idx]'h₂)

theorem ListRel.nil {α β : Type} (R : α → β → Prop) : ListRel R [] [] :=
  ⟨rfl, fun _ h => absurd h (Nat.not_lt_zero _)⟩

theorem ListRel.cons_iff {α β : Type} {R : α → β → Prop} {x : α} {y : β}
    {xs : List α} {ys : List β} :
    ListRel R (x :: xs) (y :: ys) ↔ R x y ∧ ListRel R xs ys := by
  constructor
  · intro h
    exact ⟨h.2 0 (Nat.zero_lt_succ _) (Nat.zero_lt_succ _),
      by simpa using h.1,
      fun k h₁ h₂ => h.2 (k + 1) (Nat.succ_lt_succ h₁) (Nat.succ_lt_succ h₂)⟩
  · rintro ⟨hxy, hl, hr⟩
    refine ⟨by simp [hl], ?_⟩
    intro idx h₁ h₂
    cases idx with
    | zero => exact hxy
    | succ k => exact hr k (Nat.lt_of_succ_lt_succ h₁) (Nat.lt_of_succ_lt_succ h₂)

theorem ListRel.cons {α β : Type} {R : α → β → Prop} {x : α} {y : β}
    {xs : List α} {ys : List β} (hxy : R x y) (h : ListRel R xs ys) :
    ListRel R (x :: xs) (y :: ys) :=
  ListRel.cons_iff.mpr ⟨hxy, h⟩

theorem ListRel.nil_cons {α β : Type} {R : α → β → Prop} {y : β} {ys : List β} :
    ¬ ListRel R [] (y :: ys) := fun h => by have := h.1; simp at this

theorem ListRel.cons_nil {α β : Type} {R : α → β → Prop} {x : α} {xs : List α} :
    ¬ ListRel R (x :: xs) [] := fun h => by have := h.1; simp at this

theorem ListRel.imp {α β : Type} {R S : α → β → Prop} (himp : ∀ a b, R a b → S a b)
    {xs : List α} {ys : List β} (h : ListRel R xs ys) : ListRel S xs ys :=
  ⟨h.1, fun idx h₁ h₂ => himp _ _ (h.2 idx h₁ h₂)⟩

theorem ListRel.append {α β : Type} {R : α → β → Prop} {a₁ b₁ : List α} {a₂ b₂ : List β}
    (ha : ListRel R a₁ a₂) (hb : ListRel R b₁ b₂) : ListRel R (a₁ ++ b₁) (a₂ ++ b₂) := by
  induction a₁ generalizing a₂ with
  | nil =>
      cases a₂ with
      | nil => simpa using hb
      | cons _ _ => exact absurd ha ListRel.nil_cons
  | cons x xs ih =>
      cases a₂ with
      | nil => exact absurd ha ListRel.cons_nil
      | cons y ys =>
          rcases ListRel.cons_iff.mp ha with ⟨hxy, hr⟩
          exact ListRel.cons hxy (ih hr)

theorem ListRel.reverse {α β : Type} {R : α → β → Prop} {xs : List α} {ys : List β}
    (h : ListRel R xs ys) : ListRel R xs.reverse ys.reverse := by
  induction xs generalizing ys with
  | nil =>
      cases ys with
      | nil => exact ListRel.nil R
      | cons _ _ => exact absurd h ListRel.nil_cons
  | cons x xs ih =>
      cases ys with
      | nil => exact absurd h ListRel.cons_nil
      | cons y ys =>
          rcases ListRel.cons_iff.mp h with ⟨hxy, hr⟩
          simp only [List.reverse_cons]
          exact ListRel.append (ih hr) (ListRel.cons hxy (ListRel.nil R))

theorem ListRel.of_toList {α β : Type} {R : α → β → Prop} {xs : Array α} {ys : Array β}
    (h : ListRel R xs.toList ys.toList) :
    xs.size = ys.size ∧ ∀ idx (h₁ : idx < xs.size) (h₂ : idx < ys.size), R xs[idx] ys[idx] := by
  refine ⟨by simpa using h.1, fun idx h₁ h₂ => ?_⟩
  have := h.2 idx (by simpa using h₁) (by simpa using h₂)
  simpa using this

theorem ListRel.to_toList {α β : Type} {R : α → β → Prop} {xs : Array α} {ys : Array β}
    (hs : xs.size = ys.size) (h : ∀ idx (h₁ : idx < xs.size) (h₂ : idx < ys.size), R xs[idx] ys[idx]) :
    ListRel R xs.toList ys.toList := by
  refine ⟨by simpa using hs, fun idx h₁ h₂ => ?_⟩
  have := h idx (by simpa using h₁) (by simpa using h₂)
  simpa using this

theorem ListRel.toArray_append_singleton {α β : Type} {R : α → β → Prop}
    {xs : Array α} {ys : Array β} {x : α} {y : β}
    (hxy : R x y) (h : ListRel R xs.toList ys.toList) :
    ListRel R (#[x] ++ xs).toList (#[y] ++ ys).toList := by
  simpa using ListRel.cons hxy h

theorem ListRel.push {α β : Type} {R : α → β → Prop}
    {xs : Array α} {ys : Array β} {x : α} {y : β}
    (h : ListRel R xs.toList ys.toList) (hxy : R x y) :
    ListRel R (xs.push x).toList (ys.push y).toList := by
  simpa using ListRel.append h (ListRel.cons hxy (ListRel.nil R))

/-! ## Bijective Simulation Map (`SimMemo`) and Heap Isomorphism (`HeapIso`) -/

/-- A bijective address correspondence `σ` between a local heap of size `sLSize`
and a boundary heap of size `sBSize`. -/
structure SimMemo (sLSize sBSize : Nat) (σ : List (Addr × Addr)) : Prop where
  keys_lt : ∀ p ∈ σ, p.1.id < sLSize
  vals_lt : ∀ p ∈ σ, p.2.id < sBSize
  keys_nodup : (σ.map Prod.fst).Nodup
  vals_nodup : (σ.map Prod.snd).Nodup

theorem SimMemo.nil (sLSize sBSize : Nat) : SimMemo sLSize sBSize [] where
  keys_lt _ h := by cases h
  vals_lt _ h := by cases h
  keys_nodup := List.nodup_nil
  vals_nodup := List.nodup_nil

theorem SimMemo.weaken_sizes {sL₁ sB₁ sL₂ sB₂ : Nat} {σ : List (Addr × Addr)}
    (hL : sL₁ ≤ sL₂) (hB : sB₁ ≤ sB₂) (h : SimMemo sL₁ sB₁ σ) :
    SimMemo sL₂ sB₂ σ where
  keys_lt p hp := Nat.lt_of_lt_of_le (h.keys_lt p hp) hL
  vals_lt p hp := Nat.lt_of_lt_of_le (h.vals_lt p hp) hB
  keys_nodup := h.keys_nodup
  vals_nodup := h.vals_nodup

theorem SimMemo.cons_fresh {sLSize sBSize : Nat} {σ : List (Addr × Addr)}
    (h : SimMemo sLSize sBSize σ) :
    SimMemo (sLSize + 1) (sBSize + 1) ((⟨sLSize⟩, ⟨sBSize⟩) :: σ) where
  keys_lt p hp := by
    rcases List.mem_cons.mp hp with rfl | hm
    · exact Nat.lt_succ_self _
    · exact Nat.lt_trans (h.keys_lt p hm) (Nat.lt_succ_self _)
  vals_lt p hp := by
    rcases List.mem_cons.mp hp with rfl | hm
    · exact Nat.lt_succ_self _
    · exact Nat.lt_trans (h.vals_lt p hm) (Nat.lt_succ_self _)
  keys_nodup := by
    rw [List.map_cons, List.nodup_cons]
    refine ⟨?_, h.keys_nodup⟩
    intro hm
    rcases List.mem_map.mp hm with ⟨q, hq, hqEq⟩
    have hlt := h.keys_lt q hq
    rw [hqEq] at hlt
    exact Nat.lt_irrefl _ hlt
  vals_nodup := by
    rw [List.map_cons, List.nodup_cons]
    refine ⟨?_, h.vals_nodup⟩
    intro hm
    rcases List.mem_map.mp hm with ⟨q, hq, hqEq⟩
    have hlt := h.vals_lt q hq
    rw [hqEq] at hlt
    exact Nat.lt_irrefl _ hlt

theorem SimMemo.lookup_fresh_none {sLSize sBSize : Nat} {σ : List (Addr × Addr)}
    (h : SimMemo sLSize sBSize σ) : lookupMemo σ ⟨sLSize⟩ = none := by
  rw [lookupMemo_none_iff_not_mem_keys]
  intro hm
  rcases List.mem_map.mp hm with ⟨q, hq, hqEq⟩
  have hlt := h.keys_lt q hq
  rw [hqEq] at hlt
  exact Nat.lt_irrefl _ hlt

theorem SimMemo.key_unique {sLSize sBSize : Nat} {σ : List (Addr × Addr)}
    (h : SimMemo sLSize sBSize σ) {a b₁ b₂ : Addr}
    (h₁ : (a, b₁) ∈ σ) (h₂ : (a, b₂) ∈ σ) : b₁ = b₂ := by
  have hl₁ := lookupMemo_eq_some_of_mem_nodup h.keys_nodup h₁
  have hl₂ := lookupMemo_eq_some_of_mem_nodup h.keys_nodup h₂
  rw [hl₁] at hl₂
  exact Option.some.inj hl₂

theorem SimMemo.target_unique {sLSize sBSize : Nat} {σ : List (Addr × Addr)}
    (h : SimMemo sLSize sBSize σ) {a₁ a₂ b : Addr}
    (h₁ : (a₁, b) ∈ σ) (h₂ : (a₂, b) ∈ σ) : a₁ = a₂ := by
  have hn := h.vals_nodup
  clear h
  induction σ with
  | nil => cases h₁
  | cons p rest ih =>
      rcases p with ⟨x, y⟩
      simp only [List.map_cons, List.nodup_cons] at hn
      rcases List.mem_cons.mp h₁ with heq1 | ht1 <;>
      rcases List.mem_cons.mp h₂ with heq2 | ht2
      · rcases heq1 with ⟨rfl, rfl⟩; rcases heq2 with ⟨rfl, _⟩; rfl
      · rcases heq1 with ⟨rfl, rfl⟩
        exact (hn.1 (List.mem_map.mpr ⟨(a₂, b), ht2, rfl⟩)).elim
      · rcases heq2 with ⟨rfl, rfl⟩
        exact (hn.1 (List.mem_map.mpr ⟨(a₁, b), ht1, rfl⟩)).elim
      · exact ih ht1 ht2 hn.2

theorem SimMemo.lookup_mem {sLSize sBSize : Nat} {σ : List (Addr × Addr)}
    (h : SimMemo sLSize sBSize σ) {a b : Addr} (hm : (a, b) ∈ σ) :
    lookupMemo σ a = some b :=
  lookupMemo_eq_some_of_mem_nodup h.keys_nodup hm

theorem SimMemo.eq_iff {sLSize sBSize : Nat} {σ : List (Addr × Addr)}
    (h : SimMemo sLSize sBSize σ) {a₁ a₂ b₁ b₂ : Addr}
    (h₁ : lookupMemo σ a₁ = some b₁) (h₂ : lookupMemo σ a₂ = some b₂) :
    a₁ = a₂ ↔ b₁ = b₂ := by
  have hm₁ := lookupMemo_some_implies_mem h₁
  have hm₂ := lookupMemo_some_implies_mem h₂
  constructor
  · intro ha; subst ha; exact h.key_unique hm₁ hm₂
  · intro hb; subst hb; exact h.target_unique hm₁ hm₂

/-- The inverse correspondence. -/
def memoInv (σ : List (Addr × Addr)) : List (Addr × Addr) := σ.map Prod.swap

theorem mem_memoInv {σ : List (Addr × Addr)} {a b : Addr} :
    (b, a) ∈ memoInv σ ↔ (a, b) ∈ σ := by
  simp only [memoInv, List.mem_map, Prod.exists, Prod.swap_prod_mk, Prod.mk.injEq]
  constructor
  · rintro ⟨x, y, hm, rfl, rfl⟩; exact hm
  · intro hm; exact ⟨a, b, hm, rfl, rfl⟩

theorem SimMemo.symm {sLSize sBSize : Nat} {σ : List (Addr × Addr)}
    (h : SimMemo sLSize sBSize σ) : SimMemo sBSize sLSize (memoInv σ) where
  keys_lt p hp := by
    rcases p with ⟨b, a⟩
    exact h.vals_lt (a, b) (mem_memoInv.mp hp)
  vals_lt p hp := by
    rcases p with ⟨b, a⟩
    exact h.keys_lt (a, b) (mem_memoInv.mp hp)
  keys_nodup := by
    have : (memoInv σ).map Prod.fst = σ.map Prod.snd := by
      simp [memoInv, List.map_map]
    rw [this]; exact h.vals_nodup
  vals_nodup := by
    have : (memoInv σ).map Prod.snd = σ.map Prod.fst := by
      simp [memoInv, List.map_map]
    rw [this]; exact h.keys_nodup

theorem SimMemo.lookup_inv {sLSize sBSize : Nat} {σ : List (Addr × Addr)}
    (h : SimMemo sLSize sBSize σ) {a b : Addr} (hl : lookupMemo σ a = some b) :
    lookupMemo (memoInv σ) b = some a :=
  h.symm.lookup_mem (mem_memoInv.mpr (lookupMemo_some_implies_mem hl))

theorem SimMemo.of_memoWf {baseSize curSize : Nat} {σ : List (Addr × Addr)}
    (hw : MemoWf baseSize curSize σ) : SimMemo baseSize curSize σ where
  keys_lt := hw.keys_lt
  vals_lt := hw.vals_lt
  keys_nodup := hw.keys_nodup
  vals_nodup := hw.vals_nodup

/-! ## Location algebra under `replaceBaseAddr` -/

theorem replaceBaseAddr_canon (a : Addr) (l : Loc) :
    (replaceBaseAddr a l).canon = replaceBaseAddr a l.canon := by
  induction l with
  | base _ => rfl
  | field b tid fn ih => simp [replaceBaseAddr, Loc.canon, ih]
  | index b idx ih => simp [replaceBaseAddr, Loc.canon, ih]

theorem replaceBaseAddr_eq_iff {a₁ a₂ b₁ b₂ : Addr} (heq : a₁ = a₂ ↔ b₁ = b₂) :
    ∀ l₁ l₂ : Loc,
      (replaceBaseAddr b₁ l₁ = replaceBaseAddr b₂ l₂) ↔
      (replaceBaseAddr a₁ l₁ = replaceBaseAddr a₂ l₂) := by
  intro l₁
  induction l₁ with
  | base _ =>
      intro l₂
      cases l₂ with
      | base _ => simp [replaceBaseAddr, heq]
      | field _ _ _ | index _ _ => simp [replaceBaseAddr]
  | field base₁ t₁ f₁ ih =>
      intro l₂
      cases l₂ with
      | field base₂ t₂ f₂ => simp [replaceBaseAddr, ih base₂]
      | base _ | index _ _ => simp [replaceBaseAddr]
  | index base₁ i₁ ih =>
      intro l₂
      cases l₂ with
      | index base₂ i₂ => simp [replaceBaseAddr, ih base₂]
      | base _ | field _ _ _ => simp [replaceBaseAddr]

theorem replaceBaseAddr_self (l : Loc) :
    replaceBaseAddr (Footprint.locBaseAddr l) l = l := by
  induction l with
  | base _ => rfl
  | field b tid fn ih => simp [replaceBaseAddr, Footprint.locBaseAddr, ih]
  | index b idx ih => simp [replaceBaseAddr, Footprint.locBaseAddr, ih]

theorem replaceBaseAddr_replaceBaseAddr (a b : Addr) (l : Loc) :
    replaceBaseAddr a (replaceBaseAddr b l) = replaceBaseAddr a l := by
  induction l with
  | base _ => rfl
  | field _ _ _ ih => simp [replaceBaseAddr, ih]
  | index _ _ ih => simp [replaceBaseAddr, ih]

theorem locBaseAddr_replaceBaseAddr (a : Addr) (l : Loc) :
    Footprint.locBaseAddr (replaceBaseAddr a l) = a := by
  induction l with
  | base _ => rfl
  | field _ _ _ ih => simpa [replaceBaseAddr, Footprint.locBaseAddr] using ih
  | index _ _ ih => simpa [replaceBaseAddr, Footprint.locBaseAddr] using ih

theorem locBaseAddr_canon (l : Loc) :
    Footprint.locBaseAddr l.canon = Footprint.locBaseAddr l := by
  induction l with
  | base _ => rfl
  | field b _ _ ih => simpa [Loc.canon, Footprint.locBaseAddr] using ih
  | index b _ ih => simpa [Loc.canon, Footprint.locBaseAddr] using ih

theorem rootPath_replaceBaseAddr (a : Addr) (l : Loc) :
    Loc.rootPath (replaceBaseAddr a l) = (a, (Loc.rootPath l).2) := by
  induction l with
  | base _ => rfl
  | field b tid fn ih => simp [replaceBaseAddr, Loc.rootPath, ih]
  | index b idx ih => simp [replaceBaseAddr, Loc.rootPath, ih]

theorem LocIso.symm {sLSize sBSize : Nat} {σ : List (Addr × Addr)}
    (hm : SimMemo sLSize sBSize σ) {l₁ l₂ : Loc} (h : LocIso σ l₁ l₂) :
    LocIso (memoInv σ) l₂ l₁ := by
  rcases h with ⟨b, hl, rfl⟩
  refine ⟨Footprint.locBaseAddr l₁, ?_, ?_⟩
  · rw [locBaseAddr_replaceBaseAddr]; exact hm.lookup_inv hl
  · rw [replaceBaseAddr_replaceBaseAddr, replaceBaseAddr_self]

theorem OptLocIso.symm {sLSize sBSize : Nat} {σ : List (Addr × Addr)}
    (hm : SimMemo sLSize sBSize σ) {o₁ o₂ : Option Loc} (h : OptLocIso σ o₁ o₂) :
    OptLocIso (memoInv σ) o₂ o₁ := by
  cases o₁ <;> cases o₂ <;> simp only [OptLocIso] at h ⊢
  exact LocIso.symm hm h

theorem SimMemo.loc_canon_eq_iff {sLSize sBSize : Nat} {σ : List (Addr × Addr)}
    (h : SimMemo sLSize sBSize σ) {l₁ l₁' l₂ l₂' : Loc}
    (h₁ : LocIso σ l₁ l₁') (h₂ : LocIso σ l₂ l₂') :
    (l₁.canon == l₂.canon) = (l₁'.canon == l₂'.canon) := by
  rcases h₁ with ⟨b₁, hl₁, rfl⟩
  rcases h₂ with ⟨b₂, hl₂, rfl⟩
  rw [replaceBaseAddr_canon, replaceBaseAddr_canon]
  have hba := h.eq_iff hl₁ hl₂
  have hiff := replaceBaseAddr_eq_iff hba l₁.canon l₂.canon
  rw [← locBaseAddr_canon l₁, replaceBaseAddr_self l₁.canon,
      ← locBaseAddr_canon l₂, replaceBaseAddr_self l₂.canon] at hiff
  by_cases hc : l₁.canon = l₂.canon
  · have hc' : replaceBaseAddr b₁ l₁.canon = replaceBaseAddr b₂ l₂.canon := hiff.mpr hc
    rw [beq_iff_eq.mpr hc, beq_iff_eq.mpr hc']
  · have hc' : replaceBaseAddr b₁ l₁.canon ≠ replaceBaseAddr b₂ l₂.canon := fun he => hc (hiff.mp he)
    rw [beq_false_of_ne hc, beq_false_of_ne hc']

theorem SimMemo.loc_eq_iff {sLSize sBSize : Nat} {σ : List (Addr × Addr)}
    (h : SimMemo sLSize sBSize σ) {l₁ l₁' l₂ l₂' : Loc}
    (h₁ : LocIso σ l₁ l₁') (h₂ : LocIso σ l₂ l₂') :
    (l₁ == l₂) = (l₁' == l₂') := by
  rcases h₁ with ⟨b₁, hl₁, rfl⟩
  rcases h₂ with ⟨b₂, hl₂, rfl⟩
  have hba := h.eq_iff hl₁ hl₂
  have hiff := replaceBaseAddr_eq_iff hba l₁ l₂
  rw [replaceBaseAddr_self l₁, replaceBaseAddr_self l₂] at hiff
  by_cases hc : l₁ = l₂
  · have hc' : replaceBaseAddr b₁ l₁ = replaceBaseAddr b₂ l₂ := hiff.mpr hc
    rw [beq_iff_eq.mpr hc, beq_iff_eq.mpr hc']
  · have hc' : replaceBaseAddr b₁ l₁ ≠ replaceBaseAddr b₂ l₂ := fun he => hc (hiff.mp he)
    rw [beq_false_of_ne hc, beq_false_of_ne hc']

/-! ## Value isomorphism: characterizations and symmetry -/

/-- Field-wise isomorphism of one struct field. -/
abbrev FieldIso (σ : List (Addr × Addr)) (p q : String × GoValue) : Prop :=
  p.1 = q.1 ∧ ValueIso σ p.2 q.2

theorem valueListIso_iff {σ : List (Addr × Addr)} {xs ys : List GoValue} :
    ValueListIso σ xs ys ↔ ListRel (ValueIso σ) xs ys := Iff.rfl

theorem structFieldsIso_iff {σ : List (Addr × Addr)} {xs ys : List (String × GoValue)} :
    StructFieldsIso σ xs ys ↔ ListRel (FieldIso σ) xs ys := Iff.rfl

theorem valueIso_struct_iff {σ : List (Addr × Addr)} {t₁ t₂ : TypeId}
    {f₁ f₂ : Array (String × GoValue)} :
    ValueIso σ (.struct t₁ f₁) (.struct t₂ f₂) ↔
      t₁ = t₂ ∧ ListRel (FieldIso σ) f₁.toList f₂.toList := by
  simp only [ValueIso]; exact Iff.rfl

theorem valueIso_array_iff {σ : List (Addr × Addr)} {e₁ e₂ : Array GoValue} :
    ValueIso σ (.array e₁) (.array e₂) ↔ ListRel (ValueIso σ) e₁.toList e₂.toList := by
  simp only [ValueIso]; exact Iff.rfl

theorem ValueIso.symm {sLSize sBSize : Nat} {σ : List (Addr × Addr)}
    (hm : SimMemo sLSize sBSize σ) :
    ∀ {v₁ v₂ : GoValue}, ValueIso σ v₁ v₂ → ValueIso (memoInv σ) v₂ v₁
  | .unit, v₂, h | .bool _, v₂, h | .int _ _, v₂, h | .float _ _, v₂, h
  | .string _, v₂, h | .nil, v₂, h | .syncData _, v₂, h => by
      cases v₂ <;> simp only [ValueIso] at h ⊢ <;> simp_all
  | .addr _, v₂, h => by
      cases v₂ <;> simp only [ValueIso] at h ⊢
      exact LocIso.symm hm h
  | .interface _ i₁, v₂, h => by
      cases v₂ <;> simp only [ValueIso] at h ⊢
      exact ⟨h.1.symm, ValueIso.symm hm h.2⟩
  | .struct _ f₁, v₂, h => by
      cases v₂ <;> simp only [ValueIso] at h ⊢
      refine ⟨h.1.symm, h.2.1.symm, fun idx h₂ h₁ => ?_⟩
      have hp := h.2.2 idx h₁ h₂
      have hlt : idx < f₁.size := by simpa using h₁
      have hrec : ValueIso (memoInv σ) _ _ := ValueIso.symm hm (v₁ := (f₁[idx]'hlt).2) (by simpa using hp.2)
      exact ⟨hp.1.symm, by simpa using hrec⟩
  | .array e₁, v₂, h => by
      cases v₂ <;> simp only [ValueIso] at h ⊢
      refine ⟨h.1.symm, fun idx h₂ h₁ => ?_⟩
      have hp := h.2 idx h₁ h₂
      have hlt : idx < e₁.size := by simpa using h₁
      have hrec : ValueIso (memoInv σ) _ _ := ValueIso.symm hm (v₁ := e₁[idx]'hlt) (by simpa using hp)
      simpa using hrec
  | .slice _, v₂, h => by
      cases v₂ <;> simp only [ValueIso] at h ⊢
      exact ⟨h.1.symm, h.2.1.symm, h.2.2.1.symm, OptLocIso.symm hm h.2.2.2⟩
  | .map _, v₂, h => by
      cases v₂ <;> simp only [ValueIso] at h ⊢
      exact OptLocIso.symm hm h
  | .chan _, v₂, h => by
      cases v₂ <;> simp only [ValueIso] at h ⊢
      exact OptLocIso.symm hm h
  | .funcVal _ c₁, v₂, h => by
      cases v₂ <;> simp only [ValueIso] at h ⊢
      refine ⟨h.1.symm, h.2.1.symm, fun idx h₂ h₁ => ValueIso.symm hm (h.2.2 idx h₁ h₂)⟩
termination_by v₁ => sizeOf v₁
decreasing_by
  all_goals simp_wf
  · omega
  · have hmem : f₁[idx] ∈ f₁ := Array.getElem_mem hlt
    have hsz := Array.sizeOf_lt_of_mem hmem
    have hp : sizeOf (f₁[idx]).2 < sizeOf (f₁[idx]) := by
      cases f₁[idx]; simp only [Prod.mk.sizeOf_spec]; omega
    omega
  · have hmem : e₁[idx] ∈ e₁ := Array.getElem_mem hlt
    have hsz := Array.sizeOf_lt_of_mem hmem
    omega
  · have hmem : (c₁[idx]'h₁) ∈ c₁ := List.getElem_mem h₁
    have hsz := List.sizeOf_lt_of_mem hmem
    omega

theorem CellIso.symm {sLSize sBSize : Nat} {σ : List (Addr × Addr)}
    (hm : SimMemo sLSize sBSize σ) {c₁ c₂ : HeapCell} (h : CellIso σ c₁ c₂) :
    CellIso (memoInv σ) c₂ c₁ := by
  cases c₁ <;> cases c₂ <;> simp only [CellIso] at h ⊢
  · exact ⟨h.1.symm, ValueIso.symm hm h.2⟩
  · exact ⟨h.1.symm, h.2.1.symm, fun idx h₂ h₁ =>
      ⟨(h.2.2 idx h₁ h₂).1.symm, ValueIso.symm hm (h.2.2 idx h₁ h₂).2.1,
        ValueIso.symm hm (h.2.2 idx h₁ h₂).2.2⟩⟩

/-- Heap isomorphism under bijective map `σ`: every mapped pair `(aL, aB) ∈ σ`
holds structurally isomorphic cells in `hL` and `hB`. -/
def HeapIso (σ : List (Addr × Addr)) (hL hB : Heap) : Prop :=
  ∀ aL aB, (aL, aB) ∈ σ →
    ∃ cL cB, hL[aL.id]? = some cL ∧ hB[aB.id]? = some cB ∧ CellIso σ cL cB

theorem HeapIso.of_memoGraphIso {σ : List (Addr × Addr)} {hL hB : Heap}
    (h : MemoGraphIso σ hL hB) : HeapIso σ hL hB :=
  fun a b hm => h a b hm (by simp)

theorem HeapIso.symm {sLSize sBSize : Nat} {σ : List (Addr × Addr)}
    (hm : SimMemo sLSize sBSize σ) {hL hB : Heap} (h : HeapIso σ hL hB) :
    HeapIso (memoInv σ) hB hL := by
  intro b a hmem
  rcases h a b (mem_memoInv.mp hmem) with ⟨cL, cB, hgL, hgB, hc⟩
  exact ⟨cB, cL, hgB, hgL, CellIso.symm hm hc⟩

/-! ## Pointer-Free Values ⇒ Exact Equality (`valueIso_eq_of_pointerFree`) -/

/-- A `GoValue` containing no heap references (primitives, nil, syncData, and
structs/arrays/interfaces built purely from pointer-free values). -/
def IsPointerFree : GoValue → Prop
  | .unit | .bool _ | .int _ _ | .float _ _ | .string _ | .nil | .syncData _ => True
  | .interface _ inner => IsPointerFree inner
  | .struct _ fields => ∀ p ∈ fields.toList, IsPointerFree p.2
  | .array elems => ∀ e ∈ elems.toList, IsPointerFree e
  | .slice sv => sv.base = none
  | .map mv => mv.base = none
  | .chan cv => cv.base = none
  | .addr _ | .funcVal _ _ => False
termination_by v => sizeOf v
decreasing_by
  all_goals simp_wf
  · omega
  · have h1 := Array.sizeOf_lt_of_mem (Array.mem_toList_iff.mp ‹p ∈ fields.toList›)
    have hp : sizeOf p.2 < sizeOf p := by
      cases p; simp only [Prod.mk.sizeOf_spec]; omega
    omega
  · have h1 := Array.sizeOf_lt_of_mem (Array.mem_toList_iff.mp ‹e ∈ elems.toList›)
    omega

theorem valueIso_eq_of_pointerFree {σ : List (Addr × Addr)} :
    ∀ {v₁ v₂ : GoValue}, IsPointerFree v₁ → ValueIso σ v₁ v₂ → v₁ = v₂
  | .unit, v₂, _, h | .bool _, v₂, _, h | .int _ _, v₂, _, h | .float _ _, v₂, _, h
  | .string _, v₂, _, h | .nil, v₂, _, h | .syncData _, v₂, _, h => by
      cases v₂ <;> simp only [ValueIso] at h <;> simp_all
  | .addr _, _, hpf, _ | .funcVal _ _, _, hpf, _ => by simp [IsPointerFree] at hpf
  | .interface _ i₁, v₂, hpf, h => by
      cases v₂ <;> simp only [ValueIso] at h
      simp only [IsPointerFree] at hpf
      rcases h with ⟨rfl, hi⟩
      rw [valueIso_eq_of_pointerFree hpf hi]
  | .struct _ f₁, v₂, hpf, h => by
      cases v₂ <;> simp only [ValueIso] at h
      rename_i t₂ f₂
      simp only [IsPointerFree] at hpf
      rcases h with ⟨rfl, hlen, hfields⟩
      have hsz : f₁.size = f₂.size := by simpa using hlen
      congr 1
      apply Array.ext hsz
      intro idx h₁ h₂
      have hpair := hfields idx (by simpa using h₁) (by simpa using h₂)
      have hpf_i : IsPointerFree (f₁[idx]'h₁).2 :=
        hpf _ (Array.mem_toList_iff.mpr (Array.getElem_mem h₁))
      have hrec := valueIso_eq_of_pointerFree hpf_i (v₂ := (f₂[idx]'h₂).2) (by simpa using hpair.2)
      exact Prod.ext (by simpa using hpair.1) hrec
  | .array e₁, v₂, hpf, h => by
      cases v₂ <;> simp only [ValueIso] at h
      rename_i e₂
      simp only [IsPointerFree] at hpf
      rcases h with ⟨hlen, helems⟩
      have hsz : e₁.size = e₂.size := by simpa using hlen
      congr 1
      apply Array.ext hsz
      intro idx h₁ h₂
      have hpf_i : IsPointerFree (e₁[idx]'h₁) :=
        hpf _ (Array.mem_toList_iff.mpr (Array.getElem_mem h₁))
      have hp := helems idx (by simpa using h₁) (by simpa using h₂)
      simp only [Array.getElem_toList] at hp
      exact valueIso_eq_of_pointerFree hpf_i (v₂ := e₂[idx]'h₂) hp
  | .slice s₁, v₂, hpf, h => by
      cases v₂ <;> simp only [ValueIso] at h
      rename_i s₂
      simp only [IsPointerFree] at hpf
      rcases s₁ with ⟨b₁, o₁, l₁, c₁⟩
      rcases s₂ with ⟨b₂, o₂, l₂, c₂⟩
      simp only at h hpf
      rcases h with ⟨rfl, rfl, rfl, hb⟩
      subst hpf
      cases b₂ with
      | none => rfl
      | some _ => simp [OptLocIso] at hb
  | .map m₁, v₂, hpf, h => by
      cases v₂ <;> simp only [ValueIso] at h
      rename_i m₂
      simp only [IsPointerFree] at hpf
      rcases m₁ with ⟨b₁⟩; rcases m₂ with ⟨b₂⟩
      simp only at h hpf; subst hpf
      cases b₂ with
      | none => rfl
      | some _ => simp [OptLocIso] at h
  | .chan c₁, v₂, hpf, h => by
      cases v₂ <;> simp only [ValueIso] at h
      rename_i c₂
      simp only [IsPointerFree] at hpf
      rcases c₁ with ⟨b₁⟩; rcases c₂ with ⟨b₂⟩
      simp only at h hpf; subst hpf
      cases b₂ with
      | none => rfl
      | some _ => simp [OptLocIso] at h
termination_by v₁ => sizeOf v₁
decreasing_by
  all_goals simp_wf
  · omega
  · have hmem : f₁[idx] ∈ f₁ := Array.getElem_mem h₁
    have hsz := Array.sizeOf_lt_of_mem hmem
    have hp : sizeOf (f₁[idx]).2 < sizeOf (f₁[idx]) := by
      cases f₁[idx]; simp only [Prod.mk.sizeOf_spec]; omega
    omega
  · have hmem : e₁[idx] ∈ e₁ := Array.getElem_mem h₁
    have hsz := Array.sizeOf_lt_of_mem hmem
    omega

theorem valueIso_interface_iff {σ : List (Addr × Addr)} {d₁ d₂ : Ty} {i₁ i₂ : GoValue} :
    ValueIso σ (.interface d₁ i₁) (.interface d₂ i₂) ↔ d₁ = d₂ ∧ ValueIso σ i₁ i₂ := by
  simp only [ValueIso]

theorem valueIso_slice_iff {σ : List (Addr × Addr)} {s₁ s₂ : SliceValue} :
    ValueIso σ (.slice s₁) (.slice s₂) ↔
      s₁.offset = s₂.offset ∧ s₁.len = s₂.len ∧ s₁.cap = s₂.cap ∧ OptLocIso σ s₁.base s₂.base := by
  simp only [ValueIso]

/-- Every pointer-free value is self-isomorphic under any map. -/
theorem valueIso_refl_of_pointerFree {σ : List (Addr × Addr)} :
    ∀ {v : GoValue}, IsPointerFree v → ValueIso σ v v
  | .unit, _ | .bool _, _ | .int _ _, _ | .float _ _, _ | .string _, _ | .nil, _
  | .syncData _, _ => by simp [ValueIso]
  | .addr _, hpf | .funcVal _ _, hpf => by simp [IsPointerFree] at hpf
  | .interface _ i, hpf => by
      simp only [IsPointerFree] at hpf
      exact valueIso_interface_iff.mpr ⟨rfl, valueIso_refl_of_pointerFree hpf⟩
  | .struct _ fs, hpf => by
      simp only [IsPointerFree] at hpf
      refine valueIso_struct_iff.mpr ⟨rfl, rfl, fun idx h₁ _ => ⟨rfl, ?_⟩⟩
      have hlt : idx < fs.size := by simpa using h₁
      have := valueIso_refl_of_pointerFree (σ := σ)
        (hpf _ (Array.mem_toList_iff.mpr (Array.getElem_mem hlt)))
      simpa using this
  | .array es, hpf => by
      simp only [IsPointerFree] at hpf
      refine valueIso_array_iff.mpr ⟨rfl, fun idx h₁ _ => ?_⟩
      have hlt : idx < es.size := by simpa using h₁
      have := valueIso_refl_of_pointerFree (σ := σ)
        (hpf _ (Array.mem_toList_iff.mpr (Array.getElem_mem hlt)))
      simpa using this
  | .slice sv, hpf => by
      simp only [IsPointerFree] at hpf
      exact valueIso_slice_iff.mpr ⟨rfl, rfl, rfl, by rw [hpf]; trivial⟩
  | .map mv, hpf => by
      simp only [IsPointerFree] at hpf
      simp only [ValueIso]
      rw [hpf]; trivial
  | .chan cv, hpf => by
      simp only [IsPointerFree] at hpf
      simp only [ValueIso]
      rw [hpf]; trivial
termination_by v => sizeOf v
decreasing_by
  all_goals simp_wf
  · omega
  · have hmem : fs[idx] ∈ fs := Array.getElem_mem hlt
    have hsz := Array.sizeOf_lt_of_mem hmem
    have hp : sizeOf (fs[idx]).2 < sizeOf (fs[idx]) := by
      cases fs[idx]; simp only [Prod.mk.sizeOf_spec]; omega
    omega
  · have hmem : es[idx] ∈ es := Array.getElem_mem hlt
    have hsz := Array.sizeOf_lt_of_mem hmem
    omega

/-! ## Environment, TargetRef, Frame, and Config Isomorphism -/

abbrev ScopeIso (σ : List (Addr × Addr)) (scL scB : Scope) : Prop :=
  ListRel (fun p q => p.1 = q.1 ∧ LocIso σ p.2 q.2) scL scB

abbrev EnvIso (σ : List (Addr × Addr)) (envL envB : LocalEnv) : Prop :=
  ListRel (ScopeIso σ) envL envB

abbrev LocListIso (σ : List (Addr × Addr)) (xs ys : List Loc) : Prop :=
  ListRel (LocIso σ) xs ys

theorem ScopeIso.mono {σ₁ σ₂ : List (Addr × Addr)} (hext : MemoExtends σ₁ σ₂)
    {sL sB : Scope} (h : ScopeIso σ₁ sL sB) : ScopeIso σ₂ sL sB :=
  ListRel.imp (fun _ _ hp => ⟨hp.1, hp.2.mono hext⟩) h

theorem EnvIso.mono {σ₁ σ₂ : List (Addr × Addr)} (hext : MemoExtends σ₁ σ₂)
    {eL eB : LocalEnv} (h : EnvIso σ₁ eL eB) : EnvIso σ₂ eL eB :=
  ListRel.imp (fun _ _ hs => ScopeIso.mono hext hs) h

theorem LocListIso.mono {σ₁ σ₂ : List (Addr × Addr)} (hext : MemoExtends σ₁ σ₂)
    {xs ys : List Loc} (h : LocListIso σ₁ xs ys) : LocListIso σ₂ xs ys :=
  ListRel.imp (fun _ _ hl => hl.mono hext) h

theorem ValueListIso.mono {σ₁ σ₂ : List (Addr × Addr)} (hext : MemoExtends σ₁ σ₂)
    {xs ys : List GoValue} (h : ValueListIso σ₁ xs ys) : ValueListIso σ₂ xs ys :=
  ListRel.imp (fun _ _ hv => hv.mono hext) h

theorem ValueListIso.reverse {σ : List (Addr × Addr)} {xs ys : List GoValue}
    (h : ValueListIso σ xs ys) : ValueListIso σ xs.reverse ys.reverse :=
  ListRel.reverse h

theorem ValueListIso.append {σ : List (Addr × Addr)} {a₁ a₂ b₁ b₂ : List GoValue}
    (ha : ValueListIso σ a₁ a₂) (hb : ValueListIso σ b₁ b₂) :
    ValueListIso σ (a₁ ++ b₁) (a₂ ++ b₂) :=
  ListRel.append ha hb

theorem EnvIso.nil (σ : List (Addr × Addr)) : EnvIso σ [] [] := ListRel.nil _

theorem EnvIso.pushScope {σ : List (Addr × Addr)} {eL eB : LocalEnv}
    (h : EnvIso σ eL eB) : EnvIso σ eL.pushScope eB.pushScope :=
  ListRel.cons (ListRel.nil _) h

theorem EnvIso.declare {σ : List (Addr × Addr)} {eL eB : LocalEnv} {id : VarId} {lL lB : Loc}
    (he : EnvIso σ eL eB) (hl : LocIso σ lL lB) :
    EnvIso σ (eL.declare id lL) (eB.declare id lB) := by
  cases eL with
  | nil =>
      cases eB with
      | nil => exact ListRel.cons (ListRel.cons ⟨rfl, hl⟩ (ListRel.nil _)) (ListRel.nil _)
      | cons _ _ => exact absurd he ListRel.nil_cons
  | cons sL rL =>
      cases eB with
      | nil => exact absurd he ListRel.cons_nil
      | cons sB rB =>
          rcases ListRel.cons_iff.mp he with ⟨h0, hr⟩
          exact ListRel.cons (ListRel.cons ⟨rfl, hl⟩ h0) hr

theorem ScopeIso.lookup {σ : List (Addr × Addr)} {sL sB : Scope} (id : VarId)
    (hs : ScopeIso σ sL sB) :
    (Scope.lookup sL id = none ∧ Scope.lookup sB id = none) ∨
    (∃ lL lB, Scope.lookup sL id = some lL ∧ Scope.lookup sB id = some lB ∧ LocIso σ lL lB) := by
  induction sL generalizing sB with
  | nil =>
      cases sB with
      | nil => exact Or.inl ⟨rfl, rfl⟩
      | cons _ _ => exact absurd hs ListRel.nil_cons
  | cons pL rL ih =>
      cases sB with
      | nil => exact absurd hs ListRel.cons_nil
      | cons pB rB =>
          rcases ListRel.cons_iff.mp hs with ⟨h0, hrest⟩
          rcases pL with ⟨kL, lL⟩
          rcases pB with ⟨kB, lB⟩
          rcases h0 with ⟨hk, hl0⟩
          simp only at hk hl0
          subst hk
          simp only [Scope.lookup]
          by_cases heq : (kL == id) = true
          · simp only [heq, ↓reduceIte]
            exact Or.inr ⟨lL, lB, rfl, rfl, hl0⟩
          · simp only [heq, Bool.false_eq_true, ↓reduceIte]
            exact ih hrest

theorem EnvIso.lookup {σ : List (Addr × Addr)} {eL eB : LocalEnv} {id : VarId} {lL : Loc}
    (he : EnvIso σ eL eB) (hl : LocalEnv.lookup eL id = some lL) :
    ∃ lB, LocalEnv.lookup eB id = some lB ∧ LocIso σ lL lB := by
  induction eL generalizing eB with
  | nil => simp [LocalEnv.lookup] at hl
  | cons sL rL ih =>
      cases eB with
      | nil => exact absurd he ListRel.cons_nil
      | cons sB rB =>
          rcases ListRel.cons_iff.mp he with ⟨h0, hrest⟩
          simp only [LocalEnv.lookup] at hl ⊢
          rcases ScopeIso.lookup id h0 with ⟨hnL, hnB⟩ | ⟨l₁, l₂, hsL, hsB, hiso⟩
          · rw [hnL] at hl; rw [hnB]; exact ih hrest hl
          · rw [hsL] at hl; rw [hsB]; simp only [Option.some.injEq] at hl; subst hl
            exact ⟨l₂, rfl, hiso⟩

def TargetRefIso (σ : List (Addr × Addr)) : TargetRef → TargetRef → Prop
  | .chain aL iL sL, .chain aB iB sB =>
      sL = sB ∧ ValueIso σ aL aB ∧ ValueListIso σ iL iB
  | _, _ => False

theorem TargetRefIso.mono {σ₁ σ₂ : List (Addr × Addr)} (hext : MemoExtends σ₁ σ₂)
    {rL rB : TargetRef} (h : TargetRefIso σ₁ rL rB) : TargetRefIso σ₂ rL rB := by
  cases rL <;> cases rB <;> simp only [TargetRefIso] at h ⊢
  exact ⟨h.1, h.2.1.mono hext, ValueListIso.mono hext h.2.2⟩

abbrev TargetRefListIso (σ : List (Addr × Addr)) (xs ys : List TargetRef) : Prop :=
  ListRel (TargetRefIso σ) xs ys

theorem TargetRefListIso.mono {σ₁ σ₂ : List (Addr × Addr)} (hext : MemoExtends σ₁ σ₂)
    {xs ys : List TargetRef} (h : TargetRefListIso σ₁ xs ys) : TargetRefListIso σ₂ xs ys :=
  ListRel.imp (fun _ _ hr => hr.mono hext) h

theorem TargetRefListIso.append_singleton {σ : List (Addr × Addr)} {xs ys : List TargetRef}
    {rL rB : TargetRef} (hl : TargetRefListIso σ xs ys) (hr : TargetRefIso σ rL rB) :
    TargetRefListIso σ (xs ++ [rL]) (ys ++ [rB]) :=
  ListRel.append hl (ListRel.cons hr (ListRel.nil _))

/-- Frame-by-frame isomorphism for frames inside the sequential cut fragment. -/
def FrameIso (σ : List (Addr × Addr)) : Frame → Frame → Prop
  | .seq ssL eL, .seq ssB eB => ssL = ssB ∧ EnvIso σ eL eB
  | .loop cL bL eL, .loop cB bB eB => cL = cB ∧ bL = bB ∧ EnvIso σ eL eB
  | .frame tL eL rL dL fL, .frame tB eB rB dB fB =>
      tL = tB ∧ dL = [] ∧ dB = [] ∧ fL = fB ∧ EnvIso σ eL eB ∧ LocListIso σ rL rB
  | .breakableK, .breakableK => True
  | .labelK nL, .labelK nB => nL = nB
  | .boolK, .boolK => True
  | .strictK oL dL pL eL, .strictK oB dB pB eB =>
      oL = oB ∧ pL = pB ∧ EnvIso σ eL eB ∧ ValueListIso σ dL dB
  | .andK rL eL, .andK rB eB => rL = rB ∧ EnvIso σ eL eB
  | .orK rL eL, .orK rB eB => rL = rB ∧ EnvIso σ eL eB
  | .ifK tL fL eL, .ifK tB fB eB => tL = tB ∧ fL = fB ∧ EnvIso σ eL eB
  | .whileK cL bL eL, .whileK cB bB eB => cL = cB ∧ bL = bB ∧ EnvIso σ eL eB
  | .callArgsK fL plL vL peL eL, .callArgsK fB plB vB peB eB =>
      fL = fB ∧ plL = plB ∧ peL = peB ∧ EnvIso σ eL eB ∧ ValueListIso σ vL vB
  | .stmtOpK oL nL dL pL eL, .stmtOpK oB nB dB pB eB =>
      oL = oB ∧ nL = nB ∧ pL = pB ∧ EnvIso σ eL eB ∧ ValueListIso σ dL dB
  | .tgtOpK shL oL pL rL tL roL rhL vL bL eL, .tgtOpK shB oB pB rB tB roB rhB vB bB eB =>
      shL = shB ∧ pL = pB ∧ tL = tB ∧ roL = roB ∧ rhL = rhB ∧ bL = bB ∧
      EnvIso σ eL eB ∧ ValueListIso σ oL oB ∧ TargetRefListIso σ rL rB ∧ ValueListIso σ vL vB
  | .rhsK roL rL dL pL bL eL, .rhsK roB rB dB pB bB eB =>
      roL = roB ∧ pL = pB ∧ bL = bB ∧ EnvIso σ eL eB ∧ TargetRefListIso σ rL rB ∧ ValueListIso σ dL dB
  | .storeK rL vL bL eL, .storeK rB vB bB eB =>
      bL = bB ∧ EnvIso σ eL eB ∧ TargetRefListIso σ rL rB ∧ ValueListIso σ vL vB
  | _, _ => False

theorem FrameIso.mono {σ₁ σ₂ : List (Addr × Addr)} (hext : MemoExtends σ₁ σ₂)
    {fL fB : Frame} (h : FrameIso σ₁ fL fB) : FrameIso σ₂ fL fB := by
  have hE := @EnvIso.mono σ₁ σ₂ hext
  have hV := @ValueListIso.mono σ₁ σ₂ hext
  have hT := @TargetRefListIso.mono σ₁ σ₂ hext
  have hL := @LocListIso.mono σ₁ σ₂ hext
  cases fL <;> cases fB <;> simp only [FrameIso] at h ⊢
  all_goals (first
    | exact h
    | exact ⟨h.1, hE h.2⟩
    | exact ⟨h.1, h.2.1, hE h.2.2⟩
    | exact ⟨h.1, h.2.1, h.2.2.1, h.2.2.2.1, hE h.2.2.2.2.1, hL h.2.2.2.2.2⟩
    | exact ⟨h.1, h.2.1, hE h.2.2.1, hV h.2.2.2⟩
    | exact ⟨h.1, h.2.1, h.2.2.1, hE h.2.2.2.1, hV h.2.2.2.2⟩
    | exact ⟨h.1, h.2.1, h.2.2.1, h.2.2.2.1, h.2.2.2.2.1, h.2.2.2.2.2.1,
        hE h.2.2.2.2.2.2.1, hV h.2.2.2.2.2.2.2.1,
        hT h.2.2.2.2.2.2.2.2.1, hV h.2.2.2.2.2.2.2.2.2⟩
    | exact ⟨h.1, h.2.1, h.2.2.1, hE h.2.2.2.1, hT h.2.2.2.2.1, hV h.2.2.2.2.2⟩
    | exact ⟨h.1, hE h.2.1, hT h.2.2.1, hV h.2.2.2⟩)

abbrev InnerContIso (σ : List (Addr × Addr)) (kL kB : List Frame) : Prop :=
  ListRel (FrameIso σ) kL kB

theorem InnerContIso.mono {σ₁ σ₂ : List (Addr × Addr)} (hext : MemoExtends σ₁ σ₂)
    {kL kB : List Frame} (h : InnerContIso σ₁ kL kB) : InnerContIso σ₂ kL kB :=
  ListRel.imp (fun _ _ hf => hf.mono hext) h

theorem InnerContIso.nil (σ : List (Addr × Addr)) : InnerContIso σ [] [] := ListRel.nil _

theorem InnerContIso.cons {σ : List (Addr × Addr)} {fL fB : Frame} {kL kB : List Frame}
    (hf : FrameIso σ fL fB) (hk : InnerContIso σ kL kB) :
    InnerContIso σ (fL :: kL) (fB :: kB) :=
  ListRel.cons hf hk

/-- Configuration isomorphism inside a cut (above outer barriers `kOuterL` and `kOuterB`),
including matching cut exit shapes. -/
def CutConfigIso (σ : List (Addr × Addr)) (kOuterL kOuterB : Cont) : Config → Config → Prop
  | .exec sL eL kL, .exec sB eB kB =>
      sL = sB ∧ EnvIso σ eL eB ∧
      ∃ iL iB, kL = iL ++ kOuterL ∧ kB = iB ++ kOuterB ∧ InnerContIso σ iL iB
  | .evalE eL envL kL, .evalE eB envB kB =>
      eL = eB ∧ EnvIso σ envL envB ∧
      ∃ fL rL fB rB, kL = (fL :: rL) ++ kOuterL ∧ kB = (fB :: rB) ++ kOuterB ∧
        FrameIso σ fL fB ∧ InnerContIso σ rL rB
  | .retV vL kL, .retV vB kB =>
      ValueIso σ vL vB ∧
      ∃ fL rL fB rB, kL = (fL :: rL) ++ kOuterL ∧ kB = (fB :: rB) ++ kOuterB ∧
        FrameIso σ fL fB ∧ InnerContIso σ rL rB
  | .next kL, .next kB =>
      ∃ iL iB, kL = iL ++ kOuterL ∧ kB = iB ++ kOuterB ∧ InnerContIso σ iL iB
  | .signal sgL kL, .signal sgB kB =>
      sgL = sgB ∧ ∃ iL iB, kL = iL ++ kOuterL ∧ kB = iB ++ kOuterB ∧ InnerContIso σ iL iB
  | .panicking _ _, .panicking _ _ => True
  | _, _ => False

theorem CutConfigIso.mono {σ₁ σ₂ : List (Addr × Addr)} (hext : MemoExtends σ₁ σ₂)
    {kOuterL kOuterB : Cont} {cL cB : Config}
    (h : CutConfigIso σ₁ kOuterL kOuterB cL cB) : CutConfigIso σ₂ kOuterL kOuterB cL cB := by
  cases cL <;> cases cB <;> simp only [CutConfigIso] at h ⊢
  · rcases h with ⟨rfl, he, iL, iB, hkL, hkB, hi⟩
    exact ⟨rfl, he.mono hext, iL, iB, hkL, hkB, hi.mono hext⟩
  · rcases h with ⟨rfl, he, fL, rL, fB, rB, hkL, hkB, hf, hr⟩
    exact ⟨rfl, he.mono hext, fL, rL, fB, rB, hkL, hkB, hf.mono hext, hr.mono hext⟩
  · rcases h with ⟨hv, fL, rL, fB, rB, hkL, hkB, hf, hr⟩
    exact ⟨hv.mono hext, fL, rL, fB, rB, hkL, hkB, hf.mono hext, hr.mono hext⟩
  · rcases h with ⟨iL, iB, hkL, hkB, hi⟩
    exact ⟨iL, iB, hkL, hkB, hi.mono hext⟩
  · rcases h with ⟨rfl, iL, iB, hkL, hkB, hi⟩
    exact ⟨rfl, iL, iB, hkL, hkB, hi.mono hext⟩

/-! ## Operation-Level Isomorphism Lemmas over GoCore `Ops` and `Machine` -/

theorem except_bind_ok' {ε α β : Type} (a : α) (f : α → Except ε β) :
    (Except.ok a >>= f) = f a := rfl

/-! ### Default values are pointer-free -/

theorem defaultFieldsWith_pointerFree {f : Ty → Except Stop GoValue}
    (hf : ∀ ty v, f ty = .ok v → IsPointerFree v) :
    ∀ (fields : List FieldDef) (out : Array (String × GoValue)),
      defaultFieldsWith f fields = .ok out → ∀ p ∈ out.toList, IsPointerFree p.2 := by
  intro fields
  induction fields with
  | nil =>
      intro out h
      simp [defaultFieldsWith, pure, Except.pure] at h
      subst h
      intro _ hc; cases hc
  | cons fld rest ih =>
      intro out h
      unfold defaultFieldsWith at h
      cases h1 : f fld.typ with
      | error e => simp [h1, bind, Except.bind] at h
      | ok v =>
          simp only [h1, bind, Except.bind] at h
          cases h2 : defaultFieldsWith f rest with
          | error e => simp [h2] at h
          | ok tail =>
              simp only [h2, pure, Except.pure, Except.ok.injEq] at h
              subst h
              intro p hp
              simp only [Array.toList_append, List.mem_append, List.mem_singleton] at hp
              rcases hp with rfl | hmem
              · exact hf fld.typ v h1
              · exact ih tail h2 p hmem

theorem defaultValueTy_pointerFree {atD : TypeIdx → Except Stop GoValue}
    (hat : ∀ i v, atD i = .ok v → IsPointerFree v) :
    ∀ ty v, defaultValueTy atD ty = .ok v → IsPointerFree v
  | .bool, v, h | .int _, v, h | .float _, v, h | .string, v, h
  | .slice _, v, h | .map _ _, v, h | .chan _ _, v, h | .sync _, v, h
  | .pointer _, v, h | .funcType _ _ _, v, h | .interface _, v, h => by
      simp [defaultValueTy, pure, Except.pure] at h
      subst h
      simp [IsPointerFree]
  | .array len elem, v, h => by
      unfold defaultValueTy at h
      split at h
      · simp [pure, Except.pure] at h; subst h; simp [IsPointerFree]
      · cases he : defaultValueTy atD elem with
        | error e => simp [he, bind, Except.bind] at h
        | ok ev =>
            simp only [he, bind, Except.bind, pure, Except.pure, Except.ok.injEq] at h
            subst h
            simp only [IsPointerFree]
            intro e heMem
            have hEq : e = ev := by
              rw [Array.toList_replicate] at heMem
              exact List.eq_of_mem_replicate heMem
            rw [hEq]
            exact defaultValueTy_pointerFree hat elem ev he
  | .defined i, v, h => hat i v h
  | .unsupported _, v, h => by
      simp [defaultValueTy, unsupported] at h

theorem defaultValueAt_pointerFree (types : TypeEnv) :
    ∀ bound i v, defaultValueAt types bound i = .ok v → IsPointerFree v := by
  intro bound
  induction bound with
  | zero =>
      intro i v h
      simp [defaultValueAt, typeIndexExhausted] at h
  | succ b ih =>
      intro i v h
      unfold defaultValueAt at h
      cases hget : types[i]? with
      | none => simp [hget, unsupported] at h
      | some entry =>
          simp only [hget] at h
          rcases entry with ⟨name, decl⟩
          cases decl with
          | struct fields =>
              cases hf : defaultFieldsWith (defaultValueTy (defaultValueAt types b)) fields.toList with
              | error e => simp [hf, Functor.map, Except.map] at h
              | ok out =>
                  simp only [hf, Functor.map, Except.map, Except.ok.injEq] at h
                  subst h
                  simp only [IsPointerFree]
                  exact defaultFieldsWith_pointerFree (defaultValueTy_pointerFree ih) fields.toList out hf
          | defined target => exact defaultValueTy_pointerFree ih target v h
          | opaqueDecl _ => simp [unsupported] at h
          | interfaceDef _ => simp [unsupported] at h

theorem defaultValue_pointerFree (ctx : ProgramCtx) (ty : Ty) (v : GoValue)
    (h : defaultValue ctx ty = .ok v) : IsPointerFree v :=
  defaultValueTy_pointerFree (defaultValueAt_pointerFree ctx.types ctx.types.size) ty v h

theorem defaultValue_iso {σ : List (Addr × Addr)} (ctx : ProgramCtx) :
    ∀ ty v, defaultValue ctx ty = .ok v → ValueIso σ v v :=
  fun ty v h => valueIso_refl_of_pointerFree (defaultValue_pointerFree ctx ty v h)

/-! ### Normalization -/

theorem normalizeListWithAux_iso {σ : List (Addr × Addr)} {f : GoValue → Except Stop GoValue}
    (hf : ∀ x y x', ValueIso σ x y → f x = .ok x' → ∃ y', f y = .ok y' ∧ ValueIso σ x' y') :
    ∀ (xs ys : List GoValue) (accL accB outL : Array GoValue),
      ListRel (ValueIso σ) accL.toList accB.toList →
      ListRel (ValueIso σ) xs ys →
      normalizeListWithAux f accL xs = .ok outL →
      ∃ outB, normalizeListWithAux f accB ys = .ok outB ∧
        ListRel (ValueIso σ) outL.toList outB.toList := by
  intro xs
  induction xs with
  | nil =>
      intro ys accL accB outL hacc hxy h
      cases ys with
      | nil =>
          simp [normalizeListWithAux, pure, Except.pure] at h
          subst h
          exact ⟨accB, rfl, hacc⟩
      | cons _ _ => exact absurd hxy ListRel.nil_cons
  | cons x xr ih =>
      intro ys accL accB outL hacc hxy h
      cases ys with
      | nil => exact absurd hxy ListRel.cons_nil
      | cons y yr =>
          rcases ListRel.cons_iff.mp hxy with ⟨h0, hr⟩
          unfold normalizeListWithAux at h ⊢
          cases h1 : f x with
          | error e => simp [h1, bind, Except.bind] at h
          | ok x' =>
              rw [h1, except_bind_ok'] at h
              rcases hf x y x' h0 h1 with ⟨y', hy', hxy'⟩
              rw [hy', except_bind_ok']
              exact ih yr (accL.push x') (accB.push y') outL (ListRel.push hacc hxy') hr h

theorem normalizeFieldsWithAux_iso {σ : List (Addr × Addr)} {f : Ty → GoValue → Except Stop GoValue}
    (hf : ∀ ty x y x', ValueIso σ x y → f ty x = .ok x' → ∃ y', f ty y = .ok y' ∧ ValueIso σ x' y') :
    ∀ (defs : List FieldDef) (xs ys : List (String × GoValue)) (accL accB outL : Array (String × GoValue)),
      ListRel (FieldIso σ) accL.toList accB.toList →
      ListRel (FieldIso σ) xs ys →
      normalizeFieldsWithAux f accL defs xs = .ok outL →
      ∃ outB, normalizeFieldsWithAux f accB defs ys = .ok outB ∧
        ListRel (FieldIso σ) outL.toList outB.toList := by
  intro defs
  induction defs with
  | nil =>
      intro xs ys accL accB outL hacc _ h
      simp [normalizeFieldsWithAux, pure, Except.pure] at h
      subst h
      exact ⟨accB, by simp [normalizeFieldsWithAux, pure, Except.pure], hacc⟩
  | cons d dr ih =>
      intro xs ys accL accB outL hacc hxy h
      cases xs with
      | nil =>
          cases ys with
          | nil =>
              simp [normalizeFieldsWithAux, pure, Except.pure] at h
              subst h
              exact ⟨accB, by simp [normalizeFieldsWithAux, pure, Except.pure], hacc⟩
          | cons _ _ => exact absurd hxy ListRel.nil_cons
      | cons p xr =>
          cases ys with
          | nil => exact absurd hxy ListRel.cons_nil
          | cons q yr =>
              rcases ListRel.cons_iff.mp hxy with ⟨⟨hk, hv⟩, hr⟩
              rcases p with ⟨k, x⟩
              rcases q with ⟨k', y⟩
              simp only at hk hv
              subst hk
              unfold normalizeFieldsWithAux at h ⊢
              by_cases hne : (k != d.name) = true
              · simp [hne, stuck, bind, Except.bind] at h
              · simp only [hne, Bool.false_eq_true, ↓reduceIte] at h ⊢
                cases h1 : f d.typ x with
                | error e => simp [h1, bind, Except.bind] at h
                | ok x' =>
                    rw [h1, except_bind_ok'] at h
                    rcases hf d.typ x y x' hv h1 with ⟨y', hy', hxy'⟩
                    rw [hy', except_bind_ok']
                    exact ih xr yr _ _ outL (ListRel.push (x := (d.name, x')) (y := (d.name, y')) hacc ⟨rfl, hxy'⟩) hr h

theorem normalizeValueForTyTy_iso {σ : List (Addr × Addr)}
    {atD : TypeIdx → GoValue → Except Stop GoValue}
    (hat : ∀ i x y x', ValueIso σ x y → atD i x = .ok x' → ∃ y', atD i y = .ok y' ∧ ValueIso σ x' y') :
    ∀ ty x y x', ValueIso σ x y → normalizeValueForTyTy atD ty x = .ok x' →
      ∃ y', normalizeValueForTyTy atD ty y = .ok y' ∧ ValueIso σ x' y'
  | .int kind, x, y, x', hxy, h => by
      have h0 := h
      cases x <;> simp [normalizeValueForTyTy, stuck, pure, Except.pure] at h
      obtain rfl := valueIso_eq_of_pointerFree (by simp [IsPointerFree]) hxy
      subst h
      exact ⟨_, h0, valueIso_refl_of_pointerFree (by simp [IsPointerFree])⟩
  | .float kind, x, y, x', hxy, h => by
      have h0 := h
      cases x <;> simp [normalizeValueForTyTy, stuck, pure, Except.pure] at h
      obtain rfl := valueIso_eq_of_pointerFree (by simp [IsPointerFree]) hxy
      split at h
      · simp only [Except.ok.injEq] at h
        subst h
        exact ⟨_, h0, valueIso_refl_of_pointerFree (by simp [IsPointerFree])⟩
      · simp at h
  | .sync kind, x, y, x', hxy, h => by
      have h0 := h
      cases x <;> simp [normalizeValueForTyTy, stuck, pure, Except.pure] at h
      obtain rfl := valueIso_eq_of_pointerFree (by simp [IsPointerFree]) hxy
      split at h
      · simp only [Except.ok.injEq] at h
        subst h
        exact ⟨_, h0, valueIso_refl_of_pointerFree (by simp [IsPointerFree])⟩
      · simp at h
  | .bool, x, y, x', hxy, h | .string, x, y, x', hxy, h => by
      have h0 := h
      cases x <;> simp [normalizeValueForTyTy, stuck, pure, Except.pure] at h
      obtain rfl := valueIso_eq_of_pointerFree (by simp [IsPointerFree]) hxy
      subst h
      exact ⟨_, h0, valueIso_refl_of_pointerFree (by simp [IsPointerFree])⟩
  | .array len elem, x, y, x', hxy, h => by
      cases x with
      | array vals =>
          cases y with
          | array vals' =>
              have hrel := valueIso_array_iff.mp hxy
              have hsz : vals.size = vals'.size := by simpa using hrel.1
              unfold normalizeValueForTyTy at h ⊢
              rw [← hsz]
              split at h
              · simp [stuck, bind, Except.bind] at h
              · rename_i hne
                simp only [hne, Bool.false_eq_true, ↓reduceIte] at h ⊢
                cases hnl : normalizeListWith (normalizeValueForTyTy atD elem) vals.toList with
                | error e => simp [hnl, Functor.map, Except.map] at h
                | ok out =>
                    simp only [hnl, Functor.map, Except.map, Except.ok.injEq] at h
                    subst h
                    rcases normalizeListWithAux_iso (normalizeValueForTyTy_iso hat elem)
                      vals.toList vals'.toList #[] #[] out (ListRel.nil _) hrel hnl with ⟨outB, hB, hrelB⟩
                    refine ⟨.array outB, ?_, valueIso_array_iff.mpr hrelB⟩
                    simp only [normalizeListWith, hB, Functor.map, Except.map]
          | _ => simp [ValueIso] at hxy
      | _ => simp [normalizeValueForTyTy, stuck] at h
  | .interface _, x, y, x', hxy, h => by
      cases x <;> simp [normalizeValueForTyTy, stuck, pure, Except.pure] at h
      · subst h
        cases y <;> simp only [ValueIso] at hxy
        exact ⟨.nil, by simp [normalizeValueForTyTy, pure, Except.pure], by simp [ValueIso]⟩
      · subst h
        cases y <;> simp only [ValueIso] at hxy
        exact ⟨_, rfl, valueIso_interface_iff.mpr hxy⟩
  | .funcType _ _ _, x, y, x', hxy, h => by
      cases x <;> simp [normalizeValueForTyTy, stuck, pure, Except.pure] at h
      · subst h
        cases y <;> simp only [ValueIso] at hxy
        exact ⟨.nil, by simp [normalizeValueForTyTy, pure, Except.pure], by simp [ValueIso]⟩
      · subst h
        cases y <;> simp only [ValueIso] at hxy
        exact ⟨_, rfl, by simp only [ValueIso]; exact hxy⟩
  | .chan _ _, x, y, x', hxy, h => by
      cases x <;> simp [normalizeValueForTyTy, stuck, pure, Except.pure] at h
      · subst h
        cases y <;> simp only [ValueIso] at hxy
        exact ⟨_, rfl, by simp [ValueIso, OptLocIso]⟩
      · subst h
        cases y <;> simp only [ValueIso] at hxy
        exact ⟨_, rfl, by simp only [ValueIso]; exact hxy⟩
  | .slice _, x, y, x', hxy, h => by
      cases x <;> simp [normalizeValueForTyTy, stuck, pure, Except.pure] at h
      · subst h
        cases y <;> simp only [ValueIso] at hxy
        exact ⟨_, rfl, by simp [ValueIso, OptLocIso]⟩
      · subst h
        cases y <;> simp only [ValueIso] at hxy
        exact ⟨_, rfl, valueIso_slice_iff.mpr hxy⟩
  | .map _ _, x, y, x', hxy, h => by
      cases x <;> simp [normalizeValueForTyTy, stuck, pure, Except.pure] at h
      · subst h
        cases y <;> simp only [ValueIso] at hxy
        exact ⟨_, rfl, by simp [ValueIso, OptLocIso]⟩
      · subst h
        cases y <;> simp only [ValueIso] at hxy
        exact ⟨_, rfl, by simp only [ValueIso]; exact hxy⟩
  | .pointer _, x, y, x', hxy, h => by
      cases x <;> simp [normalizeValueForTyTy, stuck, pure, Except.pure] at h
      · subst h
        cases y <;> simp only [ValueIso] at hxy
        exact ⟨_, rfl, by simp only [ValueIso]; exact hxy⟩
      · subst h
        cases y <;> simp only [ValueIso] at hxy
        exact ⟨.nil, by simp [normalizeValueForTyTy, pure, Except.pure], by simp [ValueIso]⟩
  | .defined i, x, y, x', hxy, h => hat i x y x' hxy h
  | .unsupported _, _, _, _, _, h => by
      simp [normalizeValueForTyTy, unsupported] at h

theorem normalizeValueForTyAt_iso {σ : List (Addr × Addr)} (types : TypeEnv) :
    ∀ bound i x y x', ValueIso σ x y →
      normalizeValueForTyAt types bound i x = .ok x' →
      ∃ y', normalizeValueForTyAt types bound i y = .ok y' ∧ ValueIso σ x' y' := by
  intro bound
  induction bound with
  | zero => intro _ _ _ _ _ h; simp [normalizeValueForTyAt, typeIndexExhausted] at h
  | succ b ih =>
      intro i x y x' hxy h
      unfold normalizeValueForTyAt at h ⊢
      cases hget : types[i]? with
      | none => simp [hget, unsupported] at h
      | some entry =>
          rcases entry with ⟨name, decl⟩
          cases decl with
          | defined target =>
              simp only [hget] at h ⊢
              exact normalizeValueForTyTy_iso ih target x y x' hxy h
          | opaqueDecl _ => simp [hget, unsupported] at h
          | interfaceDef _ => simp [hget, unsupported] at h
          | struct flds =>
              simp only [hget] at h ⊢
              cases x with
              | struct actual vals =>
                  cases y with
                  | struct actual' vals' =>
                      rcases valueIso_struct_iff.mp hxy with ⟨rfl, hrel⟩
                      have hsz : vals.size = vals'.size := by simpa using hrel.1
                      dsimp only [normalizeStructValueWith] at h ⊢
                      by_cases hneq : (actual != name) = true
                      · simp only [hneq, ↓reduceIte] at h ⊢
                        have hemp : emptyStructAssignable actual name flds vals =
                            emptyStructAssignable actual name flds vals' := by
                          simp [emptyStructAssignable, Array.isEmpty, hsz]
                        rw [← hemp]
                        by_cases he : emptyStructAssignable actual name flds vals = true
                        · simp only [he, ↓reduceIte, pure, Except.pure, Except.ok.injEq] at h ⊢
                          subst h
                          refine ⟨_, ?_, valueIso_refl_of_pointerFree (by simp [IsPointerFree])⟩
                          simp
                        · simp [he, stuck, bind, Except.bind] at h
                      · simp only [hneq, Bool.false_eq_true, ↓reduceIte, bind, Except.bind] at h ⊢
                        rw [← hsz]
                        by_cases hs : (vals.size != flds.size) = true
                        · simp [hs, stuck] at h
                        · simp only [hs, Bool.false_eq_true, ↓reduceIte] at h ⊢
                          cases hnf : normalizeFieldsWith (normalizeValueForTyTy (normalizeValueForTyAt types b))
                              flds.toList vals.toList with
                          | error e => simp [hnf, Functor.map, Except.map] at h
                          | ok out =>
                              simp only [hnf, Functor.map, Except.map, Except.ok.injEq] at h
                              subst h
                              rcases normalizeFieldsWithAux_iso (normalizeValueForTyTy_iso ih)
                                flds.toList vals.toList vals'.toList #[] #[] out (ListRel.nil _) hrel hnf
                                with ⟨outB, hB, hrelB⟩
                              refine ⟨.struct name outB, ?_, valueIso_struct_iff.mpr ⟨rfl, hrelB⟩⟩
                              simp only [normalizeFieldsWith, hB, Functor.map, Except.map]
                  | _ => simp [ValueIso] at hxy
              | _ => simp [normalizeStructValueWith, stuck] at h

/-! ### Box-head checks depend only on the value's head shape -/

/-- The head shape of a value: every component a box-head check can observe
(constructor, struct tag and field names/count, array length, scalar payloads),
with every heap reference and every nested payload erased. -/
def headShape : GoValue → GoValue
  | .struct t f => .struct t (f.map fun p => (p.1, .unit))
  | .array e => .array (e.map fun _ => .unit)
  | .addr _ => .addr (.base ⟨0⟩)
  | .slice _ => .slice { base := none, offset := 0, len := 0, cap := 0 }
  | .map _ => .map { base := none }
  | .chan _ => .chan { base := none }
  | .funcVal i _ => .funcVal i []
  | .interface d _ => .interface d .unit
  | v => v

theorem headShape_iso {σ : List (Addr × Addr)} {v w : GoValue} (h : ValueIso σ v w) :
    headShape v = headShape w := by
  cases v <;> cases w <;> simp only [ValueIso] at h <;> try (simp_all [headShape]; done)
  · rename_i t f t' f'
    rcases h with ⟨rfl, hlen, hel⟩
    simp only [headShape, GoValue.struct.injEq, true_and]
    apply Array.ext (by simpa using hlen)
    intro i h₁ h₂
    simp only [Array.getElem_map]
    have := (hel i (by simpa using h₁) (by simpa using h₂)).1
    simp only [Array.getElem_toList] at this
    exact Prod.ext this rfl
  · rename_i e e'
    simp only [headShape, GoValue.array.injEq]
    apply Array.ext (by simpa using h.1)
    intro i h₁ h₂
    simp

theorem boxHeadTy_headShape (t : Ty) (w : GoValue) :
    boxHeadTy t (headShape w) = boxHeadTy t w := by
  cases t <;> cases w <;> simp [boxHeadTy, headShape]

theorem boxHeadAt_headShape (types : TypeEnv) :
    ∀ bound i w, boxHeadAt types bound i (headShape w) = boxHeadAt types bound i w := by
  intro bound
  induction bound with
  | zero => intro _ _; rfl
  | succ b ih =>
      intro i w
      unfold boxHeadAt
      split
      · cases w <;> simp [headShape]
      · exact ih _ w
      · exact boxHeadTy_headShape _ w
      · rfl
      · rfl
      · rfl

theorem boxHeadNormal_headShape (types : TypeEnv) (dyn : Ty) (w : GoValue) :
    boxHeadNormal types dyn (headShape w) = boxHeadNormal types dyn w := by
  unfold boxHeadNormal
  split
  · rfl
  · rw [boxHeadAt_headShape]
    cases w <;> simp [headShape]
  · exact boxHeadTy_headShape _ w

theorem boxHeadNormal_iso {σ : List (Addr × Addr)} (types : TypeEnv) (dyn : Ty)
    {wL wB : GoValue} (h : ValueIso σ wL wB) :
    boxHeadNormal types dyn wL = boxHeadNormal types dyn wB := by
  rw [← boxHeadNormal_headShape types dyn wL, ← boxHeadNormal_headShape types dyn wB,
    headShape_iso h]

theorem boxesNormal_iso {σ : List (Addr × Addr)} (types : TypeEnv) :
    ∀ {vL vB : GoValue}, ValueIso σ vL vB →
      GoValue.boxesNormal types vL = GoValue.boxesNormal types vB
  | .interface dL iL, vB, h => by
      cases vB <;> simp only [ValueIso] at h
      rcases h with ⟨rfl, hi⟩
      simp only [GoValue.boxesNormal]
      exact boxHeadNormal_iso types dL hi
  | .struct tL fL, vB, h => by
      cases vB with
      | struct tB fB =>
          rcases valueIso_struct_iff.mp h with ⟨rfl, hrel⟩
          simp only [GoValue.boxesNormal]
          have key : ∀ (xs ys : List (String × GoValue)), ListRel (FieldIso σ) xs ys →
              (∀ p ∈ xs, ∀ q, ValueIso σ p.2 q →
                GoValue.boxesNormal types p.2 = GoValue.boxesNormal types q) →
              boxesNormalFields types xs = boxesNormalFields types ys := by
            intro xs
            induction xs with
            | nil =>
                intro ys hr _
                cases ys with
                | nil => rfl
                | cons _ _ => exact absurd hr ListRel.nil_cons
            | cons x xr ih =>
                intro ys hr hall
                cases ys with
                | nil => exact absurd hr ListRel.cons_nil
                | cons y yr =>
                    rcases ListRel.cons_iff.mp hr with ⟨⟨_, hv⟩, hrest⟩
                    rcases x with ⟨kx, vx⟩
                    rcases y with ⟨ky, vy⟩
                    simp only [boxesNormalFields]
                    rw [hall (kx, vx) (List.mem_cons_self ..) vy hv,
                      ih yr hrest (fun p hp q hq => hall p (List.mem_cons_of_mem _ hp) q hq)]
          exact key fL.toList fB.toList hrel (fun p hp q hq => boxesNormal_iso types hq)
      | _ => simp [ValueIso] at h
  | .array eL, vB, h => by
      cases vB with
      | array eB =>
          have hrel := valueIso_array_iff.mp h
          simp only [GoValue.boxesNormal]
          have key : ∀ (xs ys : List GoValue), ListRel (ValueIso σ) xs ys →
              (∀ p ∈ xs, ∀ q, ValueIso σ p q →
                GoValue.boxesNormal types p = GoValue.boxesNormal types q) →
              boxesNormalList types xs = boxesNormalList types ys := by
            intro xs
            induction xs with
            | nil =>
                intro ys hr _
                cases ys with
                | nil => rfl
                | cons _ _ => exact absurd hr ListRel.nil_cons
            | cons x xr ih =>
                intro ys hr hall
                cases ys with
                | nil => exact absurd hr ListRel.cons_nil
                | cons y yr =>
                    rcases ListRel.cons_iff.mp hr with ⟨hv, hrest⟩
                    simp only [boxesNormalList]
                    rw [hall x (List.mem_cons_self ..) y hv,
                      ih yr hrest (fun p hp q hq => hall p (List.mem_cons_of_mem _ hp) q hq)]
          exact key eL.toList eB.toList hrel (fun p hp q hq => boxesNormal_iso types hq)
      | _ => simp [ValueIso] at h
  | .unit, vB, h | .bool _, vB, h | .int _ _, vB, h | .float _ _, vB, h
  | .string _, vB, h | .addr _, vB, h | .nil, vB, h | .slice _, vB, h
  | .map _, vB, h | .chan _, vB, h | .funcVal _ _, vB, h | .syncData _, vB, h => by
      cases vB <;> simp only [ValueIso] at h <;> simp [GoValue.boxesNormal]
termination_by vL => sizeOf vL
decreasing_by
  all_goals simp_wf
  · have hmem : p ∈ fL := Array.mem_toList_iff.mp hp
    have hsz := Array.sizeOf_lt_of_mem hmem
    have hp2 : sizeOf p.2 < sizeOf p := by
      cases p; simp only [Prod.mk.sizeOf_spec]; omega
    omega
  · have hmem : p ∈ eL := Array.mem_toList_iff.mp hp
    have hsz := Array.sizeOf_lt_of_mem hmem
    omega

theorem boxesGuard_iso {σ : List (Addr × Addr)} (ctx : ProgramCtx) {wL wB wL' : GoValue}
    (h : ValueIso σ wL wB) (hg : boxesGuard ctx wL = .ok wL') :
    ∃ wB', boxesGuard ctx wB = .ok wB' ∧ ValueIso σ wL' wB' := by
  unfold boxesGuard at hg ⊢
  rw [← boxesNormal_iso ctx.types h]
  split at hg
  · rename_i hc
    simp only [pure, Except.pure, Except.ok.injEq] at hg
    subst hg
    exact ⟨wB, by simp [hc, pure, Except.pure], h⟩
  · simp [stuck] at hg

theorem normalizeValueForTy_iso {σ : List (Addr × Addr)} (ctx : ProgramCtx) :
    ∀ ty vL vB vL', ValueIso σ vL vB →
      normalizeValueForTy ctx ty vL = .ok vL' →
      ∃ vB', normalizeValueForTy ctx ty vB = .ok vB' ∧ ValueIso σ vL' vB' := by
  intro ty vL vB vL' h hok
  unfold normalizeValueForTy at hok ⊢
  cases hn : normalizeValueForTyTy (normalizeValueForTyAt ctx.types ctx.types.size) ty vL with
  | error err => simp [hn, bind, Except.bind] at hok
  | ok wL =>
      rw [hn, except_bind_ok'] at hok
      rcases normalizeValueForTyTy_iso (normalizeValueForTyAt_iso ctx.types ctx.types.size)
        ty vL vB wL h hn with ⟨wB, hwB, hwIso⟩
      rw [hwB, except_bind_ok']
      exact boxesGuard_iso ctx hwIso hok

/-! ### Forward simulation of `Except Stop` computations (`ExFwd`) -/

/-- Forward simulation under a payload relation `R`: a local `.ok` is matched by
a boundary `.ok` related by `R`, and a local recoverable panic is the SAME panic
(same message) on the boundary side. Other local errors impose nothing. -/
def ExFwd {α β : Type} (R : α → β → Prop) (x : Except Stop α) (y : Except Stop β) : Prop :=
  (∀ a, x = .ok a → ∃ b, y = .ok b ∧ R a b) ∧
  (∀ msg, x = .error (.panic msg) → y = .error (.panic msg))

theorem ExFwd.bind {α β γ δ : Type} {R : α → β → Prop} {S : γ → δ → Prop}
    {x : Except Stop α} {y : Except Stop β} {f : α → Except Stop γ} {g : β → Except Stop δ}
    (hxy : ExFwd R x y) (hfg : ∀ a b, R a b → ExFwd S (f a) (g b)) :
    ExFwd S (x >>= f) (y >>= g) := by
  cases x with
  | ok a =>
      rcases hxy.1 a rfl with ⟨b, rfl, hab⟩
      exact hfg a b hab
  | error e =>
      refine ⟨(fun c hc => by cases hc), (fun msg hm => ?_)⟩
      have he : e = .panic msg := by cases hm; rfl
      subst he
      rw [hxy.2 msg rfl]
      rfl

theorem ExFwd.ok {α β : Type} {R : α → β → Prop} {a : α} {b : β} (h : R a b) :
    ExFwd R (.ok a) (.ok b) :=
  ⟨(fun a' ha => by cases ha; exact ⟨b, rfl, h⟩), (fun _ hm => by cases hm)⟩

theorem ExFwd.pure {α β : Type} {R : α → β → Prop} {a : α} {b : β} (h : R a b) :
    ExFwd R (Pure.pure a) (Pure.pure b) := ExFwd.ok h

theorem ExFwd.error_of_not_panic {α β : Type} {R : α → β → Prop} {e : Stop}
    (he : ∀ msg, e ≠ .panic msg) (y : Except Stop β) : ExFwd R (.error e : Except Stop α) y :=
  ⟨(fun _ ha => by cases ha), (fun msg hm => by cases hm; exact absurd rfl (he msg))⟩

theorem ExFwd.stuck {α β : Type} {R : α → β → Prop} (m : String) (y : Except Stop β) :
    ExFwd R (GoCore.stuck m : Except Stop α) y :=
  ExFwd.error_of_not_panic (fun _ h => by cases h) y

theorem ExFwd.same_error {α β : Type} {R : α → β → Prop} (e : Stop) :
    ExFwd R (.error e : Except Stop α) (.error e : Except Stop β) :=
  ⟨(fun _ ha => by cases ha), (fun _ hm => by cases hm; rfl)⟩

theorem ExFwd.self_of_not_ok {α : Type} {R : α → α → Prop} {x : Except Stop α}
    (hx : ∀ a, x ≠ .ok a) : ExFwd R x x :=
  ⟨fun a ha => absurd ha (hx a), fun _ hm => hm⟩

theorem indexOutOfRangePanic_not_ok {α : Type} (idx : Int) (n : Nat) (a : α) :
    (indexOutOfRangePanic idx n : Except Stop α) ≠ .ok a := by
  unfold indexOutOfRangePanic
  split <;> simp [GoCore.panic, throw, throwThe, MonadExceptOf.throw]

theorem ExFwd.of_ok_noPanic {α β : Type} {R : α → β → Prop}
    {x : Except Stop α} {y : Except Stop β}
    (hok : ∀ a, x = .ok a → ∃ b, y = .ok b ∧ R a b) (hnp : NoPanic x) : ExFwd R x y :=
  ⟨hok, fun msg hm => absurd hm (hnp msg)⟩

theorem ExFwd.map {α β γ δ : Type} {R : α → β → Prop} {S : γ → δ → Prop}
    {x : Except Stop α} {y : Except Stop β} {f : α → γ} {g : β → δ}
    (hxy : ExFwd R x y) (hfg : ∀ a b, R a b → S (f a) (g b)) :
    ExFwd S (f <$> x) (g <$> y) := by
  cases x with
  | ok a =>
      rcases hxy.1 a rfl with ⟨b, rfl, hab⟩
      exact ExFwd.ok (hfg a b hab)
  | error e =>
      refine ⟨(fun c hc => by cases hc), (fun msg hm => ?_)⟩
      have he : e = .panic msg := by cases hm; rfl
      subst he
      rw [hxy.2 msg rfl]
      rfl

/-! ### Structure-field lookup and pointee retag -/

theorem retagStruct_iso {σ : List (Addr × Addr)} (types : TypeEnv) (name : TypeId)
    {vL vB : GoValue} (h : ValueIso σ vL vB) :
    ValueIso σ (retagStruct types name vL) (retagStruct types name vB) := by
  cases vL with
  | struct actual fL =>
      cases vB with
      | struct actual' fB =>
          obtain ⟨hEq, hrel⟩ := valueIso_struct_iff.mp h
          subst hEq
          simp only [retagStruct]
          by_cases hc : (actual != name && types.structTagCompatible actual name) = true
          · simp only [hc, ↓reduceIte]; exact valueIso_struct_iff.mpr ⟨rfl, hrel⟩
          · simp only [hc, Bool.false_eq_true, ↓reduceIte]; exact valueIso_struct_iff.mpr ⟨rfl, hrel⟩
      | _ => simp [ValueIso] at h
  | _ =>
      have hw : retagStruct types name vB = vB := by
        cases vB with
        | struct _ _ => simp [ValueIso] at h
        | _ => rfl
      rw [hw]
      exact h

theorem derefRetag_iso {σ : List (Addr × Addr)} (ctx : ProgramCtx) (ty : Ty)
    {vL vB : GoValue} (h : ValueIso σ vL vB) :
    ValueIso σ (derefRetag ctx ty vL) (derefRetag ctx ty vB) := by
  unfold derefRetag
  split
  · exact retagStruct_iso _ _ h
  · exact h

theorem structFields_lookup_iso {σ : List (Addr × Addr)}
    {fL fB : Array (String × GoValue)} {fn : String} {vL : GoValue}
    (h : ListRel (FieldIso σ) fL.toList fB.toList)
    (hlu : StructFields.lookup fL fn = some vL) :
    ∃ vB, StructFields.lookup fB fn = some vB ∧ ValueIso σ vL vB := by
  dsimp only [StructFields.lookup] at hlu ⊢
  rw [← Array.foldl_toList] at hlu ⊢
  have hConst : ∀ (zs : List (String × GoValue)) (w : GoValue),
      zs.foldl (fun found (x : String × GoValue) =>
        match found with
        | some value => some value
        | none => if x.1 == fn then some x.2 else none) (some w) = some w := by
    intro zs
    induction zs with
    | nil => intro _; rfl
    | cons _ t ihC => intro w; exact ihC w
  suffices ∀ (xs ys : List (String × GoValue)), ListRel (FieldIso σ) xs ys →
      xs.foldl (fun found (x : String × GoValue) =>
        match found with
        | some value => some value
        | none => if x.1 == fn then some x.2 else none) none = some vL →
      ∃ vB, ys.foldl (fun found (x : String × GoValue) =>
        match found with
        | some value => some value
        | none => if x.1 == fn then some x.2 else none) none = some vB ∧ ValueIso σ vL vB by
    exact this fL.toList fB.toList h hlu
  intro xs
  induction xs with
  | nil => intro ys _ hf; simp at hf
  | cons p xr ih =>
      intro ys hs hf
      cases ys with
      | nil => exact absurd hs ListRel.cons_nil
      | cons q yr =>
          rcases ListRel.cons_iff.mp hs with ⟨⟨hk, hv⟩, hr⟩
          simp only [List.foldl_cons] at hf ⊢
          by_cases heq : (p.1 == fn) = true
          · have heq' : (q.1 == fn) = true := by rw [← hk]; exact heq
            simp only [heq, heq', ↓reduceIte] at hf ⊢
            rw [hConst] at hf ⊢
            cases hf
            exact ⟨q.2, rfl, hv⟩
          · have heq' : ¬ (q.1 == fn) = true := by rw [← hk]; exact heq
            simp only [heq, heq', Bool.false_eq_true, ↓reduceIte] at hf ⊢
            exact ih yr hr hf

theorem fieldNames_iso {σ : List (Addr × Addr)} {fL fB : Array (String × GoValue)}
    (h : ListRel (FieldIso σ) fL.toList fB.toList) :
    ∀ i : Nat, (fL[i]?).map Prod.fst = (fB[i]?).map Prod.fst := by
  rcases ListRel.of_toList h with ⟨hsz, hel⟩
  intro i
  by_cases hi : i < fL.size
  · have hi' : i < fB.size := hsz ▸ hi
    rw [Array.getElem?_eq_getElem hi, Array.getElem?_eq_getElem hi']
    simp [(hel i hi hi').1]
  · have hi' : ¬ i < fB.size := hsz ▸ hi
    rw [Array.getElem?_eq_none (Nat.le_of_not_lt hi), Array.getElem?_eq_none (Nat.le_of_not_lt hi')]

theorem fieldIdx?_iso {σ : List (Addr × Addr)} {fL fB : Array (String × GoValue)}
    (h : ListRel (FieldIso σ) fL.toList fB.toList) (f : String) :
    fieldIdx? fL f = fieldIdx? fB f := by
  have hn := fieldNames_iso h
  have hsz : fL.size = fB.size := (ListRel.of_toList h).1
  have key : ∀ fuel i, fieldIdxFrom fL f fuel i = fieldIdxFrom fB f fuel i := by
    intro fuel
    induction fuel with
    | zero => intro _; rfl
    | succ n ih =>
        intro i
        unfold fieldIdxFrom
        have hni := hn i
        cases hL : fL[i]? with
        | none =>
            cases hB : fB[i]? with
            | none => rfl
            | some _ => rw [hL, hB] at hni; simp at hni
        | some p =>
            cases hB : fB[i]? with
            | none => rw [hL, hB] at hni; simp at hni
            | some q =>
                rw [hL, hB] at hni
                simp only [Option.map_some, Option.some.injEq] at hni
                rcases p with ⟨n₁, v₁⟩
                rcases q with ⟨n₂, v₂⟩
                simp only at hni
                subst hni
                simp only [ih]
  unfold fieldIdx?
  rw [hsz]
  exact key _ _

/-! ### Loads -/

theorem arrayIndexNat_size_eq {vL vB : Array GoValue} (hsz : vL.size = vB.size) (idx : Int) :
    arrayIndexNat vL idx = arrayIndexNat vB idx := by
  simp only [arrayIndexNat, hsz]

theorem arrayGet_iso {σ : List (Addr × Addr)} {vL vB : Array GoValue}
    (h : ListRel (ValueIso σ) vL.toList vB.toList) (idx : Int) :
    ExFwd (ValueIso σ) (arrayGet vL idx) (arrayGet vB idx) := by
  rcases ListRel.of_toList h with ⟨hsz, hel⟩
  unfold arrayGet
  rw [arrayIndexNat_size_eq hsz]
  cases hai : arrayIndexNat vB idx with
  | error e => exact ExFwd.same_error e
  | ok k =>
      simp only [except_bind_ok']
      by_cases hk : k < vL.size
      · have hk' : k < vB.size := hsz ▸ hk
        rw [Array.getElem?_eq_getElem hk, Array.getElem?_eq_getElem hk']
        exact ExFwd.pure (hel k hk hk')
      · have hk' : ¬ k < vB.size := hsz ▸ hk
        rw [Array.getElem?_eq_none (Nat.le_of_not_lt hk), Array.getElem?_eq_none (Nat.le_of_not_lt hk'),
          hsz]
        exact ExFwd.self_of_not_ok (indexOutOfRangePanic_not_ok idx vB.size)

theorem loadLoc_fwd {σ : List (Addr × Addr)} (ctx : ProgramCtx) (sL sB : Store)
    (hh : HeapIso σ sL.heap sB.heap) :
    ∀ lL lB, LocIso σ lL lB → ExFwd (ValueIso σ) (loadLoc ctx sL lL) (loadLoc ctx sB lB) := by
  intro lL
  induction lL with
  | base aL =>
      intro lB hloc
      rcases hloc with ⟨aB, hl, rfl⟩
      simp only [Footprint.locBaseAddr] at hl
      simp only [replaceBaseAddr]
      rcases hh aL aB (lookupMemo_some_implies_mem hl) with ⟨cL, cB, hgetL, hgetB, hci⟩
      unfold loadLoc
      have hluL : Heap.lookup sL.heap (.base aL) = some cL := by
        rcases aL with ⟨i⟩; simpa [Heap.lookup] using hgetL
      have hluB : Heap.lookup sB.heap (.base aB) = some cB := by
        rcases aB with ⟨i⟩; simpa [Heap.lookup] using hgetB
      rw [hluL, hluB]
      cases cL <;> cases cB <;> simp only [CellIso] at hci <;> dsimp only <;>
        first | exact ExFwd.pure hci.2 | exact ExFwd.stuck _ _
  | field bL tid fn ih =>
      intro lB hloc
      rcases hloc with ⟨aB, hl, rfl⟩
      simp only [Footprint.locBaseAddr] at hl
      simp only [replaceBaseAddr]
      unfold loadLoc
      refine ExFwd.bind (ih (replaceBaseAddr aB bL) ⟨aB, hl, rfl⟩) ?_
      intro xL xB hx
      cases xL with
      | struct tL fL =>
          cases xB with
          | struct tB fB =>
              rcases valueIso_struct_iff.mp hx with ⟨rfl, hrel⟩
              dsimp only
              by_cases hbad : (tL != tid && !structTagCompatible ctx tL tid) = true
              · simp only [hbad, ↓reduceIte]
                exact ExFwd.error_of_not_panic (fun _ h => by cases h) _
              · simp only [hbad, Bool.false_eq_true, ↓reduceIte]
                split
                · rename_i v hlu
                  rcases structFields_lookup_iso hrel hlu with ⟨w, hw, hvw⟩
                  rw [hw]
                  exact ExFwd.pure hvw
                · exact ExFwd.stuck _ _
          | _ => simp [ValueIso] at hx
      | _ => exact ExFwd.stuck _ _
  | index bL idx ih =>
      intro lB hloc
      rcases hloc with ⟨aB, hl, rfl⟩
      simp only [Footprint.locBaseAddr] at hl
      simp only [replaceBaseAddr]
      unfold loadLoc
      refine ExFwd.bind (ih (replaceBaseAddr aB bL) ⟨aB, hl, rfl⟩) ?_
      intro xL xB hx
      cases xL with
      | array eL =>
          cases xB with
          | array eB => exact arrayGet_iso (valueIso_array_iff.mp hx) idx
          | _ => simp [ValueIso] at hx
      | _ => exact ExFwd.stuck _ _

theorem loadLoc_iso {σ : List (Addr × Addr)} (ctx : ProgramCtx) (sL sB : Store)
    (hh : HeapIso σ sL.heap sB.heap) :
    ∀ lL lB vL, LocIso σ lL lB → loadLoc ctx sL lL = .ok vL →
      ∃ vB, loadLoc ctx sB lB = .ok vB ∧ ValueIso σ vL vB :=
  fun lL lB vL hloc h => (loadLoc_fwd ctx sL sB hh lL lB hloc).1 vL h

theorem loadRoot_fwd {σ : List (Addr × Addr)} (ctx : ProgramCtx) (sL sB : Store)
    (hh : HeapIso σ sL.heap sB.heap) {lL lB : Loc} (hloc : LocIso σ lL lB) :
    ExFwd (ValueIso σ) (loadRoot ctx sL lL) (loadRoot ctx sB lB) := by
  cases lL with
  | base aL =>
      rcases hloc with ⟨aB, hl, rfl⟩
      exact loadLoc_fwd ctx sL sB hh (.base aL) (.base aB) ⟨aB, hl, rfl⟩
  | field _ _ _ | index _ _ =>
      exact ExFwd.error_of_not_panic (fun _ h => by cases h) _

theorem loadRoot_iso {σ : List (Addr × Addr)} (ctx : ProgramCtx) (sL sB : Store)
    (hh : HeapIso σ sL.heap sB.heap) {lL lB : Loc} {vL : GoValue}
    (hloc : LocIso σ lL lB) (h : loadRoot ctx sL lL = .ok vL) :
    ∃ vB, loadRoot ctx sB lB = .ok vB ∧ ValueIso σ vL vB :=
  (loadRoot_fwd ctx sL sB hh hloc).1 vL h

theorem loadResults_iso {σ : List (Addr × Addr)} (ctx : ProgramCtx) (sL sB : Store)
    (hh : HeapIso σ sL.heap sB.heap) :
    ∀ lL lB vsL trL, LocListIso σ lL lB →
      loadResults ctx sL lL = .ok (vsL, trL) →
      ∃ vsB trB, loadResults ctx sB lB = .ok (vsB, trB) ∧ ValueListIso σ vsL vsB := by
  intro lL
  induction lL with
  | nil =>
      intro lB vsL trL hl h
      cases lB with
      | nil =>
          simp [loadResults, pure, Except.pure] at h
          rcases h with ⟨rfl, _⟩
          exact ⟨[], [], rfl, ListRel.nil _⟩
      | cons _ _ => exact absurd hl ListRel.nil_cons
  | cons xL rL ih =>
      intro lB vsL trL hl h
      cases lB with
      | nil => exact absurd hl ListRel.cons_nil
      | cons xB rB =>
          rcases ListRel.cons_iff.mp hl with ⟨h0, hrest⟩
          unfold loadResults at h ⊢
          cases h1 : Mem.loadBinding ctx sL xL with
          | error e => simp [h1, bind, Except.bind] at h
          | ok p1 =>
              rcases p1 with ⟨vL, tr1⟩
              simp only [h1, bind, Except.bind] at h
              cases h2 : loadResults ctx sL rL with
              | error e => simp [h2] at h
              | ok p2 =>
                  rcases p2 with ⟨vsRest, tr2⟩
                  simp only [h2, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at h
                  rcases h with ⟨rfl, _⟩
                  unfold Mem.loadBinding at h1
                  cases hr : loadRoot ctx sL xL with
                  | error e => simp [hr, bind, Except.bind] at h1
                  | ok v0 =>
                      simp only [hr, bind, Except.bind, pure, Except.pure, Except.ok.injEq,
                        Prod.mk.injEq] at h1
                      rcases h1 with ⟨rfl, _⟩
                      rcases loadRoot_iso ctx sL sB hh h0 hr with ⟨vB, hvB, hvIso⟩
                      rcases ih rB vsRest tr2 hrest h2 with ⟨vsB, trB, hresB, hvsIso⟩
                      refine ⟨vB :: vsB, [.access .read (.data xB.canon)] ++ trB, ?_,
                        ValueListIso.cons hvIso hvsIso⟩
                      simp [Mem.loadBinding, hvB, hresB, bind, Except.bind, pure, Except.pure]

/-! ### Stores -/

theorem modifyM_iso {α β : Type} {R : α → β → Prop} {xs : Array α} {ys : Array β} {k : Nat}
    {f : α → Except Stop α} {g : β → Except Stop β} {out : Array α}
    (hrel : ListRel R xs.toList ys.toList)
    (hfg : ∀ x y x', R x y → f x = .ok x' → ∃ y', g y = .ok y' ∧ R x' y')
    (h : xs.modifyM k f = .ok out) :
    ∃ out', ys.modifyM k g = .ok out' ∧ ListRel R out.toList out'.toList := by
  rcases ListRel.of_toList hrel with ⟨hsz, hel⟩
  unfold Array.modifyM at h ⊢
  by_cases hk : k < xs.size
  · have hk' : k < ys.size := hsz ▸ hk
    simp only [hk, hk', ↓reduceDIte] at h ⊢
    cases hfx : f xs[k] with
    | error e => rw [hfx] at h; cases h
    | ok x' =>
        rw [hfx, except_bind_ok'] at h
        simp only [pure, Except.pure, Except.ok.injEq] at h
        subst h
        rcases hfg xs[k] ys[k] x' (hel k hk hk') hfx with ⟨y', hy', hxy'⟩
        rw [hy', except_bind_ok']
        refine ⟨_, rfl, ListRel.to_toList (by simp [hsz]) ?_⟩
        intro i h₁ h₂
        simp only [Array.getElem_set]
        by_cases hik : k = i
        · simp only [hik, ↓reduceIte]; exact hxy'
        · simp only [hik, ↓reduceIte]
          exact hel i (by simpa using h₁) (by simpa using h₂)
  · have hk' : ¬ k < ys.size := hsz ▸ hk
    simp only [hk, hk', ↓reduceDIte, pure, Except.pure, Except.ok.injEq] at h ⊢
    subst h
    exact ⟨ys, rfl, hrel⟩

theorem arrayIndexNatFormed_size_eq {vL vB : Array GoValue} (hsz : vL.size = vB.size) (idx : Int) :
    arrayIndexNatFormed vL idx = arrayIndexNatFormed vB idx := by
  simp only [arrayIndexNatFormed, hsz]

theorem normalizeLeaf_iso {σ : List (Addr × Addr)} (ctx : ProgramCtx) (b : Nat) (ty : Ty)
    {vL vB out : GoValue} (hv : ValueIso σ vL vB)
    (h : (do
      let w ← normalizeValueForTyTy (normalizeValueForTyAt ctx.types b) ty vL
      boxesGuard ctx w) = .ok out) :
    ∃ outB, (do
      let w ← normalizeValueForTyTy (normalizeValueForTyAt ctx.types b) ty vB
      boxesGuard ctx w) = .ok outB ∧ ValueIso σ out outB := by
  cases hn : normalizeValueForTyTy (normalizeValueForTyAt ctx.types b) ty vL with
  | error e => rw [hn] at h; cases h
  | ok wL =>
      rw [hn, except_bind_ok'] at h
      rcases normalizeValueForTyTy_iso (normalizeValueForTyAt_iso ctx.types b) ty vL vB wL hv hn
        with ⟨wB, hwB, hwIso⟩
      rw [hwB, except_bind_ok']
      exact boxesGuard_iso ctx hwIso h

theorem writeAt_iso {σ : List (Addr × Addr)} (ctx : ProgramCtx) :
    ∀ path b ty rootL rootB vL vB outL,
      ValueIso σ rootL rootB →
      ValueIso σ vL vB →
      writeAt ctx b ty rootL path vL = .ok outL →
      ∃ outB, writeAt ctx b ty rootB path vB = .ok outB ∧ ValueIso σ outL outB := by
  intro path
  induction path with
  | nil =>
      intro b ty _ _ vL vB outL _ hv h
      unfold writeAt at h ⊢
      exact normalizeLeaf_iso ctx b ty hv h
  | cons step rest ih =>
      intro b ty rootL rootB vL vB outL hroot hv h
      cases step with
      | field tid fn =>
          cases rootL with
          | struct actual fL =>
              cases rootB with
              | struct actual' fB =>
                  rcases valueIso_struct_iff.mp hroot with ⟨rfl, hrel⟩
                  unfold writeAt at h ⊢
                  by_cases hbad : (actual != tid && !structTagCompatible ctx actual tid) = true
                  · simp [hbad, stuck, bind, Except.bind] at h
                  · simp only [hbad, Bool.false_eq_true, ↓reduceIte] at h ⊢
                    rw [← fieldIdx?_iso hrel fn]
                    cases hfi : fieldIdx? fL fn with
                    | none => simp [hfi, stuck] at h
                    | some k =>
                        simp only [hfi] at h ⊢
                        cases hsd : Ty.stepDown ctx.types b ty (.field tid fn) with
                        | error e => simp [hsd, bind, Except.bind] at h
                        | ok pair =>
                            rcases pair with ⟨fty, b'⟩
                            simp only [hsd, except_bind_ok'] at h ⊢
                            cases hm : fL.modifyM k (fun p => do return (p.1, ← writeAt ctx b' fty p.2 rest vL)) with
                            | error e => rw [hm] at h; cases h
                            | ok fL' =>
                                rw [hm, except_bind_ok'] at h
                                simp only [pure, Except.pure, Except.ok.injEq] at h
                                subst h
                                have hfg : ∀ (p q : String × GoValue) (p' : String × GoValue), FieldIso σ p q →
                                    (do return (p.1, ← writeAt ctx b' fty p.2 rest vL)) = Except.ok p' →
                                    ∃ q', (do return (q.1, ← writeAt ctx b' fty q.2 rest vB)) = Except.ok q' ∧
                                      FieldIso σ p' q' := by
                                  intro p q p' hpq hp
                                  cases hw : writeAt ctx b' fty p.2 rest vL with
                                  | error e => rw [hw] at hp; cases hp
                                  | ok w =>
                                      rw [hw, except_bind_ok'] at hp
                                      simp only [pure, Except.pure, Except.ok.injEq] at hp
                                      subst hp
                                      rcases ih b' fty p.2 q.2 vL vB w hpq.2 hv hw with ⟨w', hw', hww'⟩
                                      refine ⟨(q.1, w'), ?_, hpq.1, hww'⟩
                                      rw [hw', except_bind_ok']
                                      rfl
                                rcases modifyM_iso hrel hfg hm with ⟨fB', hB, hrelB⟩
                                refine ⟨.struct actual fB', ?_, valueIso_struct_iff.mpr ⟨rfl, hrelB⟩⟩
                                rw [hB, except_bind_ok']
                                rfl
              | _ => simp [ValueIso] at hroot
          | _ =>
              unfold writeAt at h
              split at h <;> simp [stuck] at h
      | index idx =>
          cases rootL with
          | array eL =>
              cases rootB with
              | array eB =>
                  have hrel := valueIso_array_iff.mp hroot
                  have hsz : eL.size = eB.size := (ListRel.of_toList hrel).1
                  unfold writeAt at h ⊢
                  rw [← arrayIndexNatFormed_size_eq hsz]
                  cases hai : arrayIndexNatFormed eL idx with
                  | error e => rw [hai] at h; cases h
                  | ok k =>
                      rw [hai, except_bind_ok'] at h
                      rw [except_bind_ok']
                      cases hsd : Ty.stepDown ctx.types b ty (.index idx) with
                      | error e => rw [hsd] at h; cases h
                      | ok pair =>
                          rcases pair with ⟨ety, b'⟩
                          rw [hsd, except_bind_ok'] at h
                          rw [except_bind_ok']
                          dsimp only at h ⊢
                          cases hm : eL.modifyM k (fun old => writeAt ctx b' ety old rest vL) with
                          | error e => rw [hm] at h; cases h
                          | ok eL' =>
                              rw [hm, except_bind_ok'] at h
                              simp only [pure, Except.pure, Except.ok.injEq] at h
                              subst h
                              rcases modifyM_iso hrel (fun x y x' hxy hx => ih b' ety x y vL vB x' hxy hv hx) hm
                                with ⟨eB', hB, hrelB⟩
                              refine ⟨.array eB', ?_, valueIso_array_iff.mpr hrelB⟩
                              rw [hB, except_bind_ok']
                              rfl
              | _ => simp [ValueIso] at hroot
          | _ =>
              unfold writeAt at h
              split at h <;> simp [stuck] at h

theorem HeapIso.set {sLSize sBSize : Nat} {σ : List (Addr × Addr)}
    (hm : SimMemo sLSize sBSize σ) {hL hB : Heap} (hh : HeapIso σ hL hB)
    {aL aB : Addr} (hmem : (aL, aB) ∈ σ) {cL cB : HeapCell} (hc : CellIso σ cL cB)
    (hiL : aL.id < hL.size) (hiB : aB.id < hB.size) :
    HeapIso σ (hL.set aL.id cL hiL) (hB.set aB.id cB hiB) := by
  intro x y hxy
  by_cases hx : x = aL
  · subst hx
    have hy : y = aB := hm.key_unique hxy hmem
    subst hy
    refine ⟨cL, cB, ?_, ?_, hc⟩
    · simp
    · simp
  · have hy : y ≠ aB := fun hy => hx (hm.target_unique hxy (hy ▸ hmem))
    have hxid : aL.id ≠ x.id := fun he => hx (by cases x; cases aL; simp at he; simp [he])
    have hyid : aB.id ≠ y.id := fun he => hy (by cases y; cases aB; simp at he; simp [he])
    rcases hh x y hxy with ⟨c₁, c₂, h₁, h₂, hc'⟩
    refine ⟨c₁, c₂, ?_, ?_, hc'⟩
    · rw [Array.getElem?_set_ne hiL hxid]; exact h₁
    · rw [Array.getElem?_set_ne hiB hyid]; exact h₂

theorem storeLoc_iso {σ : List (Addr × Addr)} (ctx : ProgramCtx) (sL sB sL' : Store)
    (lL lB : Loc) (vL vB : GoValue)
    (hm : SimMemo sL.heap.size sB.heap.size σ)
    (hh : HeapIso σ sL.heap sB.heap)
    (hloc : LocIso σ lL lB)
    (hv : ValueIso σ vL vB)
    (h : storeLoc ctx sL lL vL = .ok sL') :
    ∃ sB', storeLoc ctx sB lB vB = .ok sB' ∧
      sL'.heap.size = sL.heap.size ∧
      sB'.heap.size = sB.heap.size ∧
      HeapIso σ sL'.heap sB'.heap := by
  rcases hloc with ⟨aB, hl, rfl⟩
  have hmem := lookupMemo_some_implies_mem hl
  rw [locBaseAddr_eq_rootPath_fst] at hmem
  unfold storeLoc at h ⊢
  rw [rootPath_replaceBaseAddr]
  dsimp only at h ⊢
  rcases hh _ _ hmem with ⟨cL, cB, hgL, hgB, hc⟩
  have hiL : (Loc.rootPath lL).1.id < sL.heap.size := (Array.getElem?_eq_some_iff.mp hgL).1
  have hiB : aB.id < sB.heap.size := (Array.getElem?_eq_some_iff.mp hgB).1
  have hcL : sL.heap[(Loc.rootPath lL).1.id] = cL := (Array.getElem?_eq_some_iff.mp hgL).2
  have hcB : sB.heap[aB.id] = cB := (Array.getElem?_eq_some_iff.mp hgB).2
  unfold Store.updateCell at h ⊢
  simp only [hiL, ↓reduceDIte] at h
  simp only [hiB, ↓reduceDIte]
  rw [hcL] at h
  rw [hcB]
  cases cL with
  | value ty root =>
      cases cB with
      | value ty' root' =>
          rcases hc with ⟨rfl, hroot⟩
          cases hw : writeAt ctx ctx.types.size ty root (Loc.rootPath lL).2 vL with
          | error e => simp [hw, Functor.map, Except.map, bind, Except.bind] at h
          | ok out =>
              simp only [hw, Functor.map, Except.map, except_bind_ok', pure, Except.pure,
                Except.ok.injEq] at h
              subst h
              rcases writeAt_iso ctx _ _ ty root root' vL vB out hroot hv hw with ⟨out', hw', hout⟩
              refine ⟨{ heap := sB.heap.set aB.id (.value ty out') hiB },
                by simp only [hw', Functor.map, Except.map, except_bind_ok', pure, Except.pure],
                by simp, by simp, ?_⟩
              exact HeapIso.set hm hh hmem (cL := .value ty out) (cB := .value ty out') ⟨rfl, hout⟩ hiL hiB
      | _ => simp [CellIso] at hc
  | mapPayload _ _ | chanPayload _ _ _ | dead =>
      dsimp only at h
      split at h <;> simp [stuck, bind, Except.bind] at h

theorem Store.alloc_iso {σ : List (Addr × Addr)} (ctx : ProgramCtx) (sL sB sL' : Store)
    (vL vB : GoValue) (ty : Ty) (locL : Loc)
    (hm : SimMemo sL.heap.size sB.heap.size σ)
    (hh : HeapIso σ sL.heap sB.heap)
    (hv : ValueIso σ vL vB)
    (h : Store.alloc ctx sL vL ty = .ok (locL, sL')) :
    ∃ locB sB' σ', Store.alloc ctx sB vB ty = .ok (locB, sB') ∧
      MemoExtends σ σ' ∧
      SimMemo sL'.heap.size sB'.heap.size σ' ∧
      HeapIso σ' sL'.heap sB'.heap ∧
      LocIso σ' locL locB := by
  unfold Store.alloc at h ⊢
  cases hn : normalizeValueForTy ctx ty vL with
  | error e => simp [hn, bind, Except.bind] at h
  | ok wL =>
      simp only [hn, except_bind_ok', pure, Except.pure, Except.ok.injEq] at h
      rcases normalizeValueForTy_iso ctx ty vL vB wL hv hn with ⟨wB, hwB, hwIso⟩
      rw [hwB, except_bind_ok']
      rcases h with ⟨rfl, rfl⟩
      let σ' := (⟨sL.heap.size⟩, ⟨sB.heap.size⟩) :: σ
      have hmExt : MemoExtends σ σ' := MemoExtends.cons_fresh hm.lookup_fresh_none
      have hm' : SimMemo (sL.allocCell (.value ty wL)).2.heap.size
          (sB.allocCell (.value ty wB)).2.heap.size σ' := by
        simpa [Store.allocCell] using hm.cons_fresh
      refine ⟨(sB.allocCell (.value ty wB)).1, (sB.allocCell (.value ty wB)).2, σ', rfl, hmExt, hm', ?_, ?_⟩
      · intro a b hmem
        rcases List.mem_cons.mp hmem with hpair | htail
        · simp only [Prod.mk.injEq] at hpair
          rcases hpair with ⟨rfl, rfl⟩
          refine ⟨.value ty wL, .value ty wB, ?_, ?_, ⟨rfl, hwIso.mono hmExt⟩⟩
          · simp
          · simp [Store.allocCell]
        · rcases hh a b htail with ⟨cL, cB, hgL, hgB, hci⟩
          have hltL : a.id < sL.heap.size := hm.keys_lt (a, b) htail
          have hltB : b.id < sB.heap.size := hm.vals_lt (a, b) htail
          refine ⟨cL, cB, ?_, ?_, hci.mono hmExt⟩
          · rw [Array.getElem?_eq_getElem hltL] at hgL
            rw [Array.getElem?_push_lt hltL]; exact hgL
          · rw [Array.getElem?_eq_getElem hltB] at hgB
            simp only [Store.allocCell]; rw [Array.getElem?_push_lt hltB]; exact hgB
      · refine ⟨⟨sB.heap.size⟩, ?_, by simp [Store.allocCell, replaceBaseAddr]⟩
        simp [σ', Footprint.locBaseAddr, lookupMemo]

theorem Mem.store_iso {σ : List (Addr × Addr)} (ctx : ProgramCtx) (sL sB sL' : Store)
    (lL lB : Loc) (vL vB : GoValue) (trL : AccessTrace)
    (hm : SimMemo sL.heap.size sB.heap.size σ)
    (hh : HeapIso σ sL.heap sB.heap)
    (hloc : LocIso σ lL lB)
    (hv : ValueIso σ vL vB)
    (h : Mem.store ctx sL lL vL = .ok (sL', trL)) :
    ∃ sB' trB, Mem.store ctx sB lB vB = .ok (sB', trB) ∧
      sL'.heap.size = sL.heap.size ∧
      sB'.heap.size = sB.heap.size ∧
      HeapIso σ sL'.heap sB'.heap := by
  unfold Mem.store at h ⊢
  cases hs : storeLoc ctx sL lL vL with
  | error e => simp [hs, bind, Except.bind] at h
  | ok s1 =>
      simp only [hs, except_bind_ok', pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at h
      rcases h with ⟨rfl, _⟩
      rcases storeLoc_iso ctx sL sB s1 lL lB vL vB hm hh hloc hv hs with ⟨sB', hB, h1, h2, h3⟩
      exact ⟨sB', _, by rw [hB, except_bind_ok']; rfl, h1, h2, h3⟩

/-- The strict store's FAILURE transfers forward: by the forward lemma under the
inverse correspondence, a boundary success would force a local success. -/
theorem Mem.store_error_iso {σ : List (Addr × Addr)} (ctx : ProgramCtx) (sL sB : Store)
    (lL lB : Loc) (vL vB : GoValue) (e : Stop)
    (hm : SimMemo sL.heap.size sB.heap.size σ)
    (hh : HeapIso σ sL.heap sB.heap)
    (hloc : LocIso σ lL lB)
    (hv : ValueIso σ vL vB)
    (h : Mem.store ctx sL lL vL = .error e) :
    ∃ e', Mem.store ctx sB lB vB = .error e' := by
  cases hB : Mem.store ctx sB lB vB with
  | error e' => exact ⟨e', rfl⟩
  | ok r =>
      rcases r with ⟨sB', trB⟩
      rcases Mem.store_iso ctx sB sL sB' lB lL vB vL trB hm.symm (HeapIso.symm hm hh)
        (LocIso.symm hm hloc) (ValueIso.symm hm hv) hB with ⟨sL', trL, hL, _⟩
      rw [hL] at h
      cases h

theorem cellLeafTy_iso {σ : List (Addr × Addr)} (ctx : ProgramCtx) (sL sB : Store)
    (hh : HeapIso σ sL.heap sB.heap) {lL lB : Loc} (hloc : LocIso σ lL lB) :
    cellLeafTy ctx sL lL = cellLeafTy ctx sB lB := by
  rcases hloc with ⟨aB, hl, rfl⟩
  have hmem := lookupMemo_some_implies_mem hl
  rw [locBaseAddr_eq_rootPath_fst] at hmem
  rcases hh _ _ hmem with ⟨cL, cB, hgL, hgB, hc⟩
  unfold cellLeafTy
  rw [rootPath_replaceBaseAddr]
  dsimp only
  have hluL : Heap.lookup sL.heap (.base (Loc.rootPath lL).1) = some cL := by
    revert hgL; generalize (Loc.rootPath lL).1 = a; rcases a with ⟨i⟩; intro hgL
    simpa [Heap.lookup] using hgL
  have hluB : Heap.lookup sB.heap (.base aB) = some cB := by
    rcases aB with ⟨i⟩; simpa [Heap.lookup] using hgB
  rw [hluL, hluB]
  cases cL <;> cases cB <;> simp only [CellIso] at hc <;> first | rfl | simp only [hc.1]

theorem cellRetag_iso {σ : List (Addr × Addr)} (ctx : ProgramCtx) (sL sB : Store)
    (hh : HeapIso σ sL.heap sB.heap) {lL lB : Loc} {vL vB vL' : GoValue}
    (hloc : LocIso σ lL lB) (hv : ValueIso σ vL vB)
    (h : cellRetag? ctx sL lL vL = some vL') :
    ∃ vB', cellRetag? ctx sB lB vB = some vB' ∧ ValueIso σ vL' vB' := by
  unfold cellRetag? at h ⊢
  rw [← cellLeafTy_iso ctx sL sB hh hloc]
  cases vL with
  | struct actual fL =>
      cases vB with
      | struct actual' fB =>
          rcases valueIso_struct_iff.mp hv with ⟨rfl, hrel⟩
          cases hty : cellLeafTy ctx sL lL with
          | none => simp [hty] at h
          | some ty =>
              simp only [hty] at h ⊢
              cases hr : ctx.types.resolve ctx.types.size ty with
              | error e => simp [hr] at h
              | ok res =>
                  simp only [hr] at h ⊢
                  cases res with
                  | struct name _ =>
                      dsimp only at h ⊢
                      split at h
                      · rename_i hc
                        simp only [Option.some.injEq] at h
                        subst h
                        exact ⟨_, by simp [hc], valueIso_struct_iff.mpr ⟨rfl, hrel⟩⟩
                      · simp at h
                  | _ => simp at h
      | _ => simp [ValueIso] at hv
  | _ => simp at h

theorem Mem.storeThrough_iso {σ : List (Addr × Addr)} (ctx : ProgramCtx) (sL sB sL' : Store)
    (lL lB : Loc) (vL vB : GoValue) (trL : AccessTrace)
    (hm : SimMemo sL.heap.size sB.heap.size σ)
    (hh : HeapIso σ sL.heap sB.heap)
    (hloc : LocIso σ lL lB)
    (hv : ValueIso σ vL vB)
    (h : Mem.storeThrough ctx sL lL vL = .ok (sL', trL)) :
    ∃ sB' trB, Mem.storeThrough ctx sB lB vB = .ok (sB', trB) ∧
      sL'.heap.size = sL.heap.size ∧
      sB'.heap.size = sB.heap.size ∧
      HeapIso σ sL'.heap sB'.heap := by
  unfold Mem.storeThrough at h ⊢
  cases hs : Mem.store ctx sL lL vL with
  | ok pair =>
      rw [hs] at h
      simp only [Except.ok.injEq] at h
      subst h
      rcases Mem.store_iso ctx sL sB sL' lL lB vL vB trL hm hh hloc hv hs with ⟨sB', trB, hB, h1, h2, h3⟩
      exact ⟨sB', trB, by rw [hB], h1, h2, h3⟩
  | error e =>
      rw [hs] at h
      dsimp only at h
      rcases Mem.store_error_iso ctx sL sB lL lB vL vB e hm hh hloc hv hs with ⟨e', hB⟩
      rw [hB]
      dsimp only
      cases hre : cellRetag? ctx sL lL vL with
      | none => rw [hre] at h; cases h
      | some vL' =>
          rw [hre] at h
          dsimp only at h
          rcases cellRetag_iso ctx sL sB hh hloc hv hre with ⟨vB', hreB, hvv⟩
          rw [hreB]
          exact Mem.store_iso ctx sL sB sL' lL lB vL' vB' trL hm hh hloc hvv h

/-! ### Frame-entry list operations -/

theorem allocDecls_iso (ctx : ProgramCtx) (decls : List Param) :
    ∀ {σ : List (Addr × Addr)} {envL envB envL' : LocalEnv} {sL sB sL' : Store},
      SimMemo sL.heap.size sB.heap.size σ →
      HeapIso σ sL.heap sB.heap →
      EnvIso σ envL envB →
      allocDecls ctx envL sL decls = .ok (envL', sL') →
      ∃ envB' sB' σ', allocDecls ctx envB sB decls = .ok (envB', sB') ∧
        MemoExtends σ σ' ∧
        SimMemo sL'.heap.size sB'.heap.size σ' ∧
        HeapIso σ' sL'.heap sB'.heap ∧
        EnvIso σ' envL' envB' := by
  induction decls with
  | nil =>
      intro σ envL envB envL' sL sB sL' hm hh he h
      simp [allocDecls, pure, Except.pure] at h
      rcases h with ⟨rfl, rfl⟩
      exact ⟨envB, sB, σ, by simp [allocDecls, pure, Except.pure], MemoExtends.refl σ, hm, hh, he⟩
  | cons p rest ih =>
      intro σ envL envB envL' sL sB sL' hm hh he h
      unfold allocDecls at h ⊢
      cases hd : defaultValue ctx p.typ with
      | error e => simp [hd, bind, Except.bind] at h
      | ok zv =>
          rw [hd, except_bind_ok'] at h
          rw [except_bind_ok']
          cases ha : Store.alloc ctx sL zv p.typ with
          | error e => rw [ha] at h; cases h
          | ok pair =>
              rcases pair with ⟨locL, s1⟩
              rw [ha, except_bind_ok'] at h
              dsimp only at h
              rcases Store.alloc_iso ctx sL sB s1 zv zv p.typ locL hm hh (defaultValue_iso ctx p.typ zv hd) ha
                with ⟨locB, sB1, σ1, haB, hext1, hm1, hh1, hloc1⟩
              rw [haB, except_bind_ok']
              dsimp only
              rcases ih hm1 hh1 ((he.mono hext1).declare hloc1) h with
                ⟨envB', sB', σ', hB, hext2, hm2, hh2, he2⟩
              exact ⟨envB', sB', σ', hB, hext1.trans hext2, hm2, hh2, he2⟩

theorem bindParams_iso (ctx : ProgramCtx) (ps : List Param) :
    ∀ {σ : List (Addr × Addr)} {vsL vsB : List GoValue} {envL envB envL' : LocalEnv} {sL sB sL' : Store},
      SimMemo sL.heap.size sB.heap.size σ →
      HeapIso σ sL.heap sB.heap →
      EnvIso σ envL envB →
      ValueListIso σ vsL vsB →
      bindParams ctx envL sL ps vsL = .ok (envL', sL') →
      ∃ envB' sB' σ', bindParams ctx envB sB ps vsB = .ok (envB', sB') ∧
        MemoExtends σ σ' ∧
        SimMemo sL'.heap.size sB'.heap.size σ' ∧
        HeapIso σ' sL'.heap sB'.heap ∧
        EnvIso σ' envL' envB' := by
  induction ps with
  | nil =>
      intro σ vsL vsB envL envB envL' sL sB sL' hm hh he hvs h
      cases vsL with
      | nil =>
          cases vsB with
          | nil =>
              simp [bindParams, pure, Except.pure] at h
              rcases h with ⟨rfl, rfl⟩
              exact ⟨envB, sB, σ, by simp [bindParams, pure, Except.pure], MemoExtends.refl σ, hm, hh, he⟩
          | cons _ _ => exact absurd hvs ListRel.nil_cons
      | cons _ _ => simp [bindParams, stuck] at h
  | cons p rest ih =>
      intro σ vsL vsB envL envB envL' sL sB sL' hm hh he hvs h
      cases vsL with
      | nil => simp [bindParams, stuck] at h
      | cons vL vrL =>
          cases vsB with
          | nil => exact absurd hvs ListRel.cons_nil
          | cons vB vrB =>
              rcases ListRel.cons_iff.mp hvs with ⟨hv, hvr⟩
              unfold bindParams at h ⊢
              cases hn : normalizeValueForTy ctx p.typ vL with
              | error e => simp [hn, bind, Except.bind] at h
              | ok vL' =>
                  rw [hn, except_bind_ok'] at h
                  rcases normalizeValueForTy_iso ctx p.typ vL vB vL' hv hn with ⟨vB', hnB, hvv⟩
                  rw [hnB, except_bind_ok']
                  cases ha : Store.alloc ctx sL vL' p.typ with
                  | error e => rw [ha] at h; cases h
                  | ok pair =>
                      rcases pair with ⟨locL, s1⟩
                      rw [ha, except_bind_ok'] at h
                      dsimp only at h
                      rcases Store.alloc_iso ctx sL sB s1 vL' vB' p.typ locL hm hh hvv ha
                        with ⟨locB, sB1, σ1, haB, hext1, hm1, hh1, hloc1⟩
                      rw [haB, except_bind_ok']
                      dsimp only
                      rcases ih hm1 hh1 ((he.mono hext1).declare hloc1) (ValueListIso.mono hext1 hvr) h with
                        ⟨envB', sB', σ', hB, hext2, hm2, hh2, he2⟩
                      exact ⟨envB', sB', σ', hB, hext1.trans hext2, hm2, hh2, he2⟩

theorem pinResultLocs_iso {σ : List (Addr × Addr)} {envL envB : LocalEnv} (he : EnvIso σ envL envB) :
    ∀ (ps : List Param) (locsL : List Loc),
      pinResultLocs envL ps = .ok locsL →
      ∃ locsB, pinResultLocs envB ps = .ok locsB ∧ LocListIso σ locsL locsB := by
  intro ps
  induction ps with
  | nil =>
      intro locsL h
      simp [pinResultLocs, pure, Except.pure] at h
      subst h
      exact ⟨[], by simp [pinResultLocs, pure, Except.pure], ListRel.nil _⟩
  | cons p rest ih =>
      intro locsL h
      unfold pinResultLocs at h ⊢
      cases hl : envL.lookup p.id with
      | none => simp [hl, stuck] at h
      | some locL =>
          rcases he.lookup hl with ⟨locB, hlB, hloc⟩
          rw [hl] at h
          rw [hlB]
          dsimp only at h ⊢
          cases hr : pinResultLocs envL rest with
          | error e => rw [hr] at h; cases h
          | ok rlocs =>
              rw [hr, except_bind_ok'] at h
              simp only [pure, Except.pure, Except.ok.injEq] at h
              subst h
              rcases ih rlocs hr with ⟨rlocsB, hrB, hrel⟩
              refine ⟨locB :: rlocsB, ?_, ListRel.cons hloc hrel⟩
              rw [hrB, except_bind_ok']
              rfl

/-! ### Go `==` (`valueEq`) -/

theorem ExFwd.refl {α : Type} (x : Except Stop α) : ExFwd Eq x x :=
  ⟨fun a h => ⟨a, h, rfl⟩, fun _ h => h⟩

theorem ExFwd.of_left_error {α β : Type} {R : α → β → Prop} {x : Except Stop α} (y : Except Stop β)
    (h : ∃ e, x = .error e ∧ ∀ msg, e ≠ .panic msg) : ExFwd R x y := by
  rcases h with ⟨e, rfl, he⟩
  exact ExFwd.error_of_not_panic he y

theorem validateSlice_fwd {σ : List (Addr × Addr)} {l l' : SliceValue}
    (h : ValueIso σ (.slice l) (.slice l')) :
    ExFwd (fun (_ _ : Unit) => True) (validateSlice l) (validateSlice l') := by
  rcases valueIso_slice_iff.mp h with ⟨ho, hl, hc, hb⟩
  rcases l with ⟨b, o, n, c⟩
  rcases l' with ⟨b', o', n', c'⟩
  simp only at ho hl hc hb
  subst ho hl hc
  unfold validateSlice
  by_cases hnc : n > c
  · simp only [hnc, ↓reduceIte]
    exact ExFwd.of_left_error _ ⟨_, rfl, fun _ h => by cases h⟩
  · simp only [hnc, ↓reduceIte]
    cases b <;> cases b' <;> simp only [OptLocIso] at hb
    · by_cases hz : (o == 0 && n == 0 && c == 0) = true
      · simp only [hz, ↓reduceIte]; exact ExFwd.pure trivial
      · simp only [hz, Bool.false_eq_true, ↓reduceIte]
        exact ExFwd.of_left_error _ ⟨_, rfl, fun _ h => by cases h⟩
    · exact ExFwd.pure trivial

theorem OptLocIso.isNone_eq {σ : List (Addr × Addr)} {a b : Option Loc} (h : OptLocIso σ a b) :
    a.isNone = b.isNone := by
  cases a <;> cases b <;> simp only [OptLocIso] at h <;> rfl

theorem refusal_ne_panic (r : Refusal) : ∀ msg, Stop.refusal r ≠ Stop.panic msg :=
  fun _ h => Stop.noConfusion h

/-- The pointer-free scalar heads (decidable by evaluation). -/
def isScalarValue : GoValue → Bool
  | .unit | .bool _ | .int _ _ | .float _ _ | .string _ | .nil | .syncData _ => true
  | _ => false

theorem isPointerFree_of_isScalarValue : ∀ {v : GoValue}, isScalarValue v = true → IsPointerFree v
  | .unit, _ | .bool _, _ | .int _ _, _ | .float _ _, _ | .string _, _ | .nil, _
  | .syncData _, _ => by simp [IsPointerFree]

theorem chanValue_beq_mk (a b : Option Loc) :
    (ChanValue.mk a == ChanValue.mk b) = (a == b) := rfl

theorem chanValue_beq_iso {sLSize sBSize : Nat} {σ : List (Addr × Addr)}
    (hm : SimMemo sLSize sBSize σ) {a a' b b' : Option Loc}
    (ha : OptLocIso σ a a') (hb : OptLocIso σ b b') :
    (ChanValue.mk a == ChanValue.mk b) = (ChanValue.mk a' == ChanValue.mk b') := by
  rw [chanValue_beq_mk, chanValue_beq_mk]
  cases a <;> cases a' <;> simp only [OptLocIso] at ha <;>
    cases b <;> cases b' <;> simp only [OptLocIso] at hb
  · rfl
  · rfl
  · rfl
  · rename_i x x' y y'
    have := hm.loc_eq_iff ha hb
    simpa [Option.some_beq_some] using this

/-- `valueEq`, `valueEqFields`, and `valueEqList` respect the isomorphism:
`.ok` results agree exactly and recoverable panics agree exactly. -/
theorem valueEq_iso_all {sLSize sBSize : Nat} {σ : List (Addr × Addr)}
    (hm : SimMemo sLSize sBSize σ) (ctx : ProgramCtx) :
    (∀ ty l r, ∀ lB rB, ValueIso σ l lB → ValueIso σ r rB →
        ExFwd Eq (valueEq ctx ty l r) (valueEq ctx ty lB rB)) ∧
    (∀ fs l r, ∀ lB rB, ListRel (FieldIso σ) l lB → ListRel (FieldIso σ) r rB →
        ExFwd Eq (valueEqFields ctx fs l r) (valueEqFields ctx fs lB rB)) ∧
    (∀ elem l r, ∀ lB rB, ListRel (ValueIso σ) l lB → ListRel (ValueIso σ) r rB →
        ExFwd Eq (valueEqList ctx elem l r) (valueEqList ctx elem lB rB)) := by
  apply valueEq.mutual_induct ctx
    (fun ty l r => ∀ lB rB, ValueIso σ l lB → ValueIso σ r rB →
        ExFwd Eq (valueEq ctx ty l r) (valueEq ctx ty lB rB))
    (fun fs l r => ∀ lB rB, ListRel (FieldIso σ) l lB → ListRel (FieldIso σ) r rB →
        ExFwd Eq (valueEqFields ctx fs l r) (valueEqFields ctx fs lB rB))
    (fun elem l r => ∀ lB rB, ListRel (ValueIso σ) l lB → ListRel (ValueIso σ) r rB →
        ExFwd Eq (valueEqList ctx elem l r) (valueEqList ctx elem lB rB))
  all_goals intros
  all_goals rename_i lB rB hl hr
  -- the local side refuses (stuck / unsupported / internal): nothing to match
  all_goals first
    | (refine ExFwd.of_left_error _ ?_
       first
         | (unfold valueEq; simp only [*]; exact ⟨_, rfl, refusal_ne_panic _⟩)
         | (unfold valueEqList; simp only [*]; exact ⟨_, rfl, refusal_ne_panic _⟩)
         | (unfold valueEqFields; simp only [*]; exact ⟨_, rfl, refusal_ne_panic _⟩))
    | skip
  -- both operands are pointer-free scalars: the boundary run is the local run
  all_goals first
    | (obtain rfl := valueIso_eq_of_pointerFree (isPointerFree_of_isScalarValue rfl) hl
       obtain rfl := valueIso_eq_of_pointerFree (isPointerFree_of_isScalarValue rfl) hr
       exact ExFwd.refl _)
    | skip
  case case1 =>
    rename_i ty left right e hres
    unfold valueEq; simp only [hres]; exact ExFwd.same_error e
  case case13 =>
    rename_i ty params results variadic fid captured hres
    cases lB <;> simp only [ValueIso] at hl
    cases rB <;> simp only [ValueIso] at hr
    unfold valueEq; simp only [hres]; exact ExFwd.refl _
  case case14 =>
    rename_i ty params results variadic fid captured hres
    cases lB <;> simp only [ValueIso] at hl
    cases rB <;> simp only [ValueIso] at hr
    unfold valueEq; simp only [hres]; exact ExFwd.refl _
  case case16 =>
    rename_i ty elem l r hres
    cases lB <;> simp only [ValueIso] at hl
    cases rB <;> simp only [ValueIso] at hr
    unfold valueEq; simp only [hres]
    exact ExFwd.pure (hm.loc_canon_eq_iff hl hr)
  case case18 =>
    rename_i ty elem loc hres
    cases lB <;> simp only [ValueIso] at hl
    cases rB <;> simp only [ValueIso] at hr
    unfold valueEq; simp only [hres]; exact ExFwd.refl _
  case case19 =>
    rename_i ty elem loc hres
    cases lB <;> simp only [ValueIso] at hl
    cases rB <;> simp only [ValueIso] at hr
    unfold valueEq; simp only [hres]; exact ExFwd.refl _
  case case22 =>
    rename_i ty length elem l r hres hlen ih
    cases lB with
    | array aB =>
        cases rB with
        | array bB =>
            rcases aB with ⟨lB'⟩
            rcases bB with ⟨rB'⟩
            have hrl : ListRel (ValueIso σ) l lB' := valueIso_array_iff.mp hl
            have hrr : ListRel (ValueIso σ) r rB' := valueIso_array_iff.mp hr
            unfold valueEq; simp only [hres]
            rw [← hrl.1, ← hrr.1]
            simp only [hlen, Bool.false_eq_true, ↓reduceIte]
            by_cases h2 : (r.length != length) = true
            · simp only [h2, ↓reduceIte]
              exact ExFwd.of_left_error _ ⟨_, rfl, refusal_ne_panic _⟩
            · simp only [h2, Bool.false_eq_true, ↓reduceIte]
              exact ih lB' rB' hrl hrr
        | _ => simp [ValueIso] at hr
    | _ => simp [ValueIso] at hl
  case case24 =>
    rename_i ty elem l r hres
    cases lB with
    | slice lB' =>
        cases rB with
        | slice rB' =>
            unfold valueEq; simp only [hres]
            refine ExFwd.bind (validateSlice_fwd hl) (fun _ _ _ =>
              ExFwd.bind (validateSlice_fwd hr) (fun _ _ _ => ?_))
            have hbl := (valueIso_slice_iff.mp hl).2.2.2
            have hbr := (valueIso_slice_iff.mp hr).2.2.2
            rcases l with ⟨lb, lo, ln, lc⟩
            rcases r with ⟨rb, ro, rn, rc⟩
            rcases lB' with ⟨lb', lo', ln', lc'⟩
            rcases rB' with ⟨rb', ro', rn', rc'⟩
            simp only at hbl hbr ⊢
            cases lb <;> cases lb' <;> simp only [OptLocIso] at hbl <;>
              cases rb <;> cases rb' <;> simp only [OptLocIso] at hbr <;>
              first
                | exact ExFwd.refl _
                | exact ExFwd.pure rfl
                | exact ExFwd.of_left_error _ ⟨_, rfl, refusal_ne_panic _⟩
        | _ => simp [ValueIso] at hr
    | _ => simp [ValueIso] at hl
  case case25 =>
    rename_i ty elem l hres
    cases lB with
    | slice lB' =>
        cases rB <;> simp only [ValueIso] at hr
        unfold valueEq; simp only [hres]
        exact ExFwd.bind (validateSlice_fwd hl) (fun _ _ _ =>
          ExFwd.pure (OptLocIso.isNone_eq (valueIso_slice_iff.mp hl).2.2.2))
    | _ => simp [ValueIso] at hl
  case case26 =>
    rename_i ty elem r hres
    cases rB with
    | slice rB' =>
        cases lB <;> simp only [ValueIso] at hl
        unfold valueEq; simp only [hres]
        exact ExFwd.bind (validateSlice_fwd hr) (fun _ _ _ =>
          ExFwd.pure (OptLocIso.isNone_eq (valueIso_slice_iff.mp hr).2.2.2))
    | _ => simp [ValueIso] at hr
  case case28 =>
    rename_i ty key value l r hres hrb hlb
    cases lB <;> simp only [ValueIso] at hl
    cases rB <;> simp only [ValueIso] at hr
    rename_i lB' rB'
    rcases l with ⟨lb⟩; rcases r with ⟨rb⟩; rcases lB' with ⟨lb'⟩; rcases rB' with ⟨rb'⟩
    simp only at hlb hrb hl hr
    subst hlb hrb
    cases lb' <;> simp only [OptLocIso] at hl
    cases rb' <;> simp only [OptLocIso] at hr
    unfold valueEq; simp only [hres]; exact ExFwd.refl _
  case case29 =>
    rename_i ty key value l r hres val hrb hlb
    cases lB <;> simp only [ValueIso] at hl
    cases rB <;> simp only [ValueIso] at hr
    rename_i lB' rB'
    rcases l with ⟨lb⟩; rcases r with ⟨rb⟩; rcases lB' with ⟨lb'⟩; rcases rB' with ⟨rb'⟩
    simp only at hlb hrb hl hr
    subst hlb hrb
    cases lb' <;> simp only [OptLocIso] at hl
    cases rb' <;> simp only [OptLocIso] at hr
    unfold valueEq; simp only [hres]; exact ExFwd.pure rfl
  case case30 =>
    rename_i ty key value l r hres val hrb hlb
    cases lB <;> simp only [ValueIso] at hl
    cases rB <;> simp only [ValueIso] at hr
    rename_i lB' rB'
    rcases l with ⟨lb⟩; rcases r with ⟨rb⟩; rcases lB' with ⟨lb'⟩; rcases rB' with ⟨rb'⟩
    simp only at hlb hrb hl hr
    subst hlb hrb
    cases lb' <;> simp only [OptLocIso] at hl
    cases rb' <;> simp only [OptLocIso] at hr
    unfold valueEq; simp only [hres]; exact ExFwd.pure rfl
  case case32 =>
    rename_i ty key value l hres
    cases lB <;> simp only [ValueIso] at hl
    cases rB <;> simp only [ValueIso] at hr
    unfold valueEq; simp only [hres]
    exact ExFwd.pure (OptLocIso.isNone_eq hl)
  case case33 =>
    rename_i ty key value r hres
    cases lB <;> simp only [ValueIso] at hl
    cases rB <;> simp only [ValueIso] at hr
    unfold valueEq; simp only [hres]
    exact ExFwd.pure (OptLocIso.isNone_eq hr)
  case case35 =>
    rename_i ty dir elem l r hres
    cases lB <;> simp only [ValueIso] at hl
    cases rB <;> simp only [ValueIso] at hr
    rename_i lB' rB'
    rcases l with ⟨lb⟩; rcases r with ⟨rb⟩; rcases lB' with ⟨lb'⟩; rcases rB' with ⟨rb'⟩
    simp only at hl hr
    unfold valueEq; simp only [hres]
    exact ExFwd.pure (chanValue_beq_iso hm hl hr)
  case case36 =>
    rename_i ty dir elem l hres
    cases lB <;> simp only [ValueIso] at hl
    cases rB <;> simp only [ValueIso] at hr
    unfold valueEq; simp only [hres]
    exact ExFwd.pure (OptLocIso.isNone_eq hl)
  case case37 =>
    rename_i ty dir elem r hres
    cases lB <;> simp only [ValueIso] at hl
    cases rB <;> simp only [ValueIso] at hr
    unfold valueEq; simp only [hres]
    exact ExFwd.pure (OptLocIso.isNone_eq hr)
  case case41 =>
    rename_i ty right id hres hne
    cases lB <;> simp only [ValueIso] at hl
    cases right <;> cases rB <;> simp only [ValueIso] at hr <;>
      first
        | exact absurd rfl hne
        | (unfold valueEq; simp only [hres]; exact ExFwd.refl _)
  case case42 =>
    rename_i ty left id hres hne
    cases rB <;> simp only [ValueIso] at hr
    cases left <;> cases lB <;> simp only [ValueIso] at hl <;>
      first
        | exact absurd rfl hne
        | (unfold valueEq; simp only [hres]; exact ExFwd.refl _)
  case case43 =>
    rename_i ty id dynL innerL dynR innerR hres hne
    cases lB <;> simp only [ValueIso] at hl
    cases rB <;> simp only [ValueIso] at hr
    rcases hl with ⟨rfl, _⟩
    rcases hr with ⟨rfl, _⟩
    unfold valueEq; simp only [hres, hne, ↓reduceIte]; exact ExFwd.refl _
  case case44 =>
    rename_i ty id dynL innerL dynR innerR hres hne htu
    cases lB <;> simp only [ValueIso] at hl
    cases rB <;> simp only [ValueIso] at hr
    rcases hl with ⟨rfl, _⟩
    rcases hr with ⟨rfl, _⟩
    unfold valueEq; simp only [hres, hne, htu, Bool.false_eq_true, ↓reduceIte]; exact ExFwd.refl _
  case case45 =>
    rename_i ty id dynL innerL dynR innerR hres hne htu ih
    cases lB <;> simp only [ValueIso] at hl
    cases rB <;> simp only [ValueIso] at hr
    rcases hl with ⟨rfl, hil⟩
    rcases hr with ⟨rfl, hir⟩
    unfold valueEq; simp only [hres, hne, Bool.false_eq_true, ↓reduceIte]
    cases htu' : tyUncomparable ctx dynL with
    | none => exact ih _ _ hil hir
    | some b =>
        cases b with
        | true => exact absurd htu' htu
        | false => exact ih _ _ hil hir
  case case49 =>
    rename_i ty name fields lt lfs rt rfs hres hne ih
    cases lB with
    | struct lt' aB =>
        cases rB with
        | struct rt' bB =>
            rcases aB with ⟨lfsB⟩
            rcases bB with ⟨rfsB⟩
            obtain ⟨rfl, hrl⟩ := valueIso_struct_iff.mp hl
            obtain ⟨rfl, hrr⟩ := valueIso_struct_iff.mp hr
            have hrl' : ListRel (FieldIso σ) lfs lfsB := hrl
            have hrr' : ListRel (FieldIso σ) rfs rfsB := hrr
            have hempL : emptyStructAssignable lt name fields ⟨lfs⟩ =
                emptyStructAssignable lt name fields ⟨lfsB⟩ := by
              have hsz : lfs.length = lfsB.length := hrl'.1
              simp [emptyStructAssignable, Array.isEmpty, hsz]
            have hempR : emptyStructAssignable rt name fields ⟨rfs⟩ =
                emptyStructAssignable rt name fields ⟨rfsB⟩ := by
              have hsz : rfs.length = rfsB.length := hrr'.1
              simp [emptyStructAssignable, Array.isEmpty, hsz]
            unfold valueEq; simp only [hres]
            rw [← hempL, ← hempR, ← hrl'.1, ← hrr'.1]
            simp only [hne, Bool.false_eq_true, ↓reduceIte]
            split
            · exact ExFwd.of_left_error _ ⟨_, rfl, refusal_ne_panic _⟩
            · split
              · exact ExFwd.of_left_error _ ⟨_, rfl, refusal_ne_panic _⟩
              · split
                · exact ExFwd.of_left_error _ ⟨_, rfl, refusal_ne_panic _⟩
                · exact ih lfsB rfsB hrl' hrr'
        | _ => simp [ValueIso] at hr
    | _ => simp [ValueIso] at hl
  case case55 =>
    rename_i elem lv lr rv rr ih2 ih1
    cases lB with
    | nil => exact absurd hl ListRel.cons_nil
    | cons lvB lrB =>
        cases rB with
        | nil => exact absurd hr ListRel.cons_nil
        | cons rvB rrB =>
            rcases ListRel.cons_iff.mp hl with ⟨hlv, hlr⟩
            rcases ListRel.cons_iff.mp hr with ⟨hrv, hrr⟩
            unfold valueEqList
            refine ExFwd.bind (ih2 lvB rvB hlv hrv) ?_
            intro a b hab
            subst hab
            cases a
            · exact ExFwd.refl _
            · exact ih1 lrB rrB hlr hrr
  case case56 =>
    cases lB with
    | nil =>
        cases rB with
        | nil => exact ExFwd.refl _
        | cons _ _ => exact absurd hr ListRel.nil_cons
    | cons _ _ => exact absurd hl ListRel.nil_cons
  case case59 =>
    rename_i field fr ln lv lr rn rv rr hne ih2 ih1
    cases lB with
    | nil => exact absurd hl ListRel.cons_nil
    | cons pB lrB =>
        cases rB with
        | nil => exact absurd hr ListRel.cons_nil
        | cons qB rrB =>
            rcases ListRel.cons_iff.mp hl with ⟨⟨hln, hlv⟩, hlr⟩
            rcases ListRel.cons_iff.mp hr with ⟨⟨hrn, hrv⟩, hrr⟩
            rcases pB with ⟨lnB, lvB⟩
            rcases qB with ⟨rnB, rvB⟩
            simp only at hln hlv hrn hrv
            subst hln hrn
            unfold valueEqFields
            simp only [hne, Bool.false_eq_true, ↓reduceIte]
            split
            · exact ExFwd.of_left_error _ ⟨_, rfl, refusal_ne_panic _⟩
            · refine ExFwd.bind (ih2 lvB rvB hlv hrv) ?_
              intro a b hab
              subst hab
              cases a
              · exact ExFwd.refl _
              · exact ih1 lrB rrB hlr hrr
  case case60 =>
    cases lB with
    | nil =>
        cases rB with
        | nil => exact ExFwd.refl _
        | cons _ _ => exact absurd hr ListRel.nil_cons
    | cons _ _ => exact absurd hl ListRel.nil_cons

theorem valueEq_iso {sLSize sBSize : Nat} {σ : List (Addr × Addr)}
    (hm : SimMemo sLSize sBSize σ) (ctx : ProgramCtx) (ty : Ty) {lL lB rL rB : GoValue}
    (hl : ValueIso σ lL lB) (hr : ValueIso σ rL rB) :
    (∀ b, valueEq ctx ty lL rL = .ok b → valueEq ctx ty lB rB = .ok b) ∧
    (∀ msg, valueEq ctx ty lL rL = .error (.panic msg) →
      valueEq ctx ty lB rB = .error (.panic msg)) := by
  have h := (valueEq_iso_all hm ctx).1 ty lL rL lB rB hl hr
  refine ⟨fun b hb => ?_, h.2⟩
  rcases h.1 b hb with ⟨b', hb', rfl⟩
  exact hb'


/-! ### Strict operators of the sequential fragment -/

/-- Result relation of a strict operator: the local run returns the local store,
the boundary run the boundary store, and the values are isomorphic. -/
def StrictRel (σ : List (Addr × Addr)) (sL sB : Store)
    (rL rB : GoValue × Store × AccessTrace) : Prop :=
  rL.2.1 = sL ∧ rB.2.1 = sB ∧ ValueIso σ rL.1 rB.1

theorem ExFwd.bind_same {α β γ : Type} {R : β → γ → Prop} {x : Except Stop α}
    {f : α → Except Stop β} {g : α → Except Stop γ}
    (h : ∀ a, x = .ok a → ExFwd R (f a) (g a)) : ExFwd R (x >>= f) (x >>= g) := by
  cases x with
  | ok a => exact h a rfl
  | error e => exact ExFwd.same_error e

theorem scalar_eq {σ : List (Addr × Addr)} {v w : GoValue} (hv : ValueIso σ v w)
    (hs : isScalarValue v = true) : w = v :=
  (valueIso_eq_of_pointerFree (isPointerFree_of_isScalarValue hs) hv).symm

theorem ExFwd.strict_scalar {σ : List (Addr × Addr)} {sL sB : Store} {x : Except Stop GoValue}
    (hx : ∀ v, x = .ok v → isScalarValue v = true) :
    ExFwd (StrictRel σ sL sB) (x >>= fun v => Pure.pure (v, sL, ([] : AccessTrace)))
      (x >>= fun v => Pure.pure (v, sB, ([] : AccessTrace))) :=
  ExFwd.bind_same fun v hv =>
    ExFwd.pure ⟨rfl, rfl, valueIso_refl_of_pointerFree (isPointerFree_of_isScalarValue (hx v hv))⟩

theorem ExFwd.strict_bool {σ : List (Addr × Addr)} {sL sB : Store} {x : Except Stop Bool}
    (f : Bool → Bool) :
    ExFwd (StrictRel σ sL sB) (x >>= fun b => Pure.pure (GoValue.bool (f b), sL, ([] : AccessTrace)))
      (x >>= fun b => Pure.pure (GoValue.bool (f b), sB, ([] : AccessTrace))) :=
  ExFwd.bind_same fun _ _ => ExFwd.pure ⟨rfl, rfl, by simp [ValueIso]⟩

theorem ListRel.single {α β : Type} {R : α → β → Prop} {a : α} {ys : List β}
    (h : ListRel R [a] ys) : ∃ c, ys = [c] ∧ R a c := by
  cases ys with
  | nil => exact absurd h ListRel.cons_nil
  | cons c cs =>
      rcases ListRel.cons_iff.mp h with ⟨hac, hr⟩
      cases cs with
      | nil => exact ⟨c, rfl, hac⟩
      | cons _ _ => exact absurd hr ListRel.nil_cons

theorem ListRel.pair {α β : Type} {R : α → β → Prop} {a b : α} {ys : List β}
    (h : ListRel R [a, b] ys) : ∃ c d, ys = [c, d] ∧ R a c ∧ R b d := by
  cases ys with
  | nil => exact absurd h ListRel.cons_nil
  | cons c cs =>
      rcases ListRel.cons_iff.mp h with ⟨hac, hr⟩
      rcases ListRel.single hr with ⟨d, rfl, hbd⟩
      exact ⟨c, d, rfl, hac, hbd⟩

theorem ListRel.nil_right {α β : Type} {R : α → β → Prop} {ys : List β}
    (h : ListRel R ([] : List α) ys) : ys = [] := by
  cases ys with
  | nil => rfl
  | cons _ _ => exact absurd h ListRel.nil_cons

theorem valueAsIntValue_ok {v : GoValue} {p : Int × IntKind} (h : valueAsIntValue v = .ok p) :
    v = .int p.1 p.2 := by
  cases v <;> simp [valueAsIntValue, stuck, pure, Except.pure] at h
  subst h; rfl

theorem valueAsInt_ok {v : GoValue} {d : Int} (h : valueAsInt v = .ok d) : ∃ k, v = .int d k := by
  cases v <;> simp [valueAsInt, stuck, pure, Except.pure] at h
  subst h; exact ⟨_, rfl⟩

theorem valueAsInt_noPanic (v : GoValue) : NoPanic (valueAsInt v) := by
  intro msg h
  cases v <;> simp [valueAsInt, stuck, pure, Except.pure, throw, throwThe, MonadExceptOf.throw] at h

theorem intBinaryResult_spec {name : String} {op : Int → Int → Int} {l r v : GoValue}
    (h : intBinaryResult name op l r = .ok v) :
    isScalarValue v = true ∧ isScalarValue l = true ∧ isScalarValue r = true := by
  unfold intBinaryResult at h
  cases h1 : valueAsIntValue l with
  | error e => simp [h1, bind, Except.bind] at h
  | ok p1 =>
      simp only [h1, bind, Except.bind] at h
      cases h2 : valueAsIntValue r with
      | error e => simp [h2] at h
      | ok p2 =>
          simp only [h2] at h
          rw [valueAsIntValue_ok h1, valueAsIntValue_ok h2]
          cases hk : IntKind.compatibleResult p1.2 p2.2 with
          | none => simp [hk, stuck] at h
          | some kind =>
              simp only [hk, pure, Except.pure, Except.ok.injEq] at h
              subst h; exact ⟨rfl, rfl, rfl⟩

theorem intBinaryResult_noPanic (name : String) (op : Int → Int → Int) (l r : GoValue) :
    NoPanic (intBinaryResult name op l r) := by
  intro msg h
  unfold intBinaryResult at h
  cases h1 : valueAsIntValue l with
  | error e =>
      simp only [h1, bind, Except.bind] at h
      cases h
      cases l <;> simp [valueAsIntValue, stuck, throw, throwThe, MonadExceptOf.throw] at h1
  | ok p1 =>
      simp only [h1, bind, Except.bind] at h
      cases h2 : valueAsIntValue r with
      | error e =>
          simp only [h2] at h
          cases h
          cases r <;> simp [valueAsIntValue, stuck, throw, throwThe, MonadExceptOf.throw] at h2
      | ok p2 =>
          simp only [h2] at h
          cases hk : IntKind.compatibleResult p1.2 p2.2 with
          | none => simp [hk, stuck, throw, throwThe, MonadExceptOf.throw] at h
          | some kind => simp [hk, pure, Except.pure] at h

theorem floatBinaryResult_spec {name : String} {op64 op32 : Nat → Nat → Nat} {l r v : GoValue}
    (h : floatBinaryResult name op64 op32 l r = .ok v) : isScalarValue v = true := by
  unfold floatBinaryResult at h
  cases l <;> cases r <;> simp [stuck] at h
  split at h
  · split at h <;> (simp at h; subst h; rfl)
  · simp at h

theorem floatBinaryResult_noPanic (name : String) (op64 op32 : Nat → Nat → Nat) (l r : GoValue) :
    NoPanic (floatBinaryResult name op64 op32 l r) := by
  intro msg h
  unfold floatBinaryResult at h
  cases l <;> cases r <;> simp [stuck, throw, throwThe, MonadExceptOf.throw] at h
  split at h
  · split at h <;> simp at h
  · simp at h

theorem compare_spec {cmp : GoValue → GoValue → Except Stop Bool}
    (hcmp : cmp = valueLess ∨ cmp = valueAtMost ∨ cmp = valueGreater ∨ cmp = valueAtLeast)
    {l r : GoValue} {b : Bool} (h : cmp l r = .ok b) :
    isScalarValue l = true ∧ isScalarValue r = true := by
  rcases hcmp with rfl | rfl | rfl | rfl <;>
  · cases l <;> cases r <;> simp only [isScalarValue, and_self] <;>
      simp [valueLess, valueAtMost, valueGreater, valueAtLeast, floatCompareResult, stuck] at h

theorem compare_noPanic {cmp : GoValue → GoValue → Except Stop Bool}
    (hcmp : cmp = valueLess ∨ cmp = valueAtMost ∨ cmp = valueGreater ∨ cmp = valueAtLeast)
    (l r : GoValue) : NoPanic (cmp l r) := by
  intro msg h
  rcases hcmp with rfl | rfl | rfl | rfl <;>
  · cases l <;> cases r <;>
      simp [valueLess, valueAtMost, valueGreater, valueAtLeast, floatCompareResult, stuck,
        throw, throwThe, MonadExceptOf.throw] at h <;>
      (split at h) <;> (try split at h) <;> simp at h


theorem valueAsLoc_fwd {σ : List (Addr × Addr)} {v w : GoValue} (h : ValueIso σ v w) :
    ExFwd (LocIso σ) (valueAsLoc v) (valueAsLoc w) := by
  cases v with
  | addr l =>
      cases w <;> simp only [ValueIso] at h
      exact ExFwd.pure h
  | nil =>
      cases w <;> simp only [ValueIso] at h
      exact ⟨fun a ha => by simp [valueAsLoc, GoCore.panic, throw, throwThe, MonadExceptOf.throw] at ha,
        fun _ hm => hm⟩
  | _ => exact ExFwd.of_left_error _ ⟨_, rfl, refusal_ne_panic _⟩

theorem normalizeValueForTy_fwd {σ : List (Addr × Addr)} (ctx : ProgramCtx) (ty : Ty)
    {v w : GoValue} (h : ValueIso σ v w) :
    ExFwd (ValueIso σ) (normalizeValueForTy ctx ty v) (normalizeValueForTy ctx ty w) :=
  ExFwd.of_ok_noPanic (fun a ha => normalizeValueForTy_iso ctx ty v w a h ha)
    (normalizeValueForTy_noPanic ty v)

theorem buildStructFields_fwd {σ : List (Addr × Addr)} (ctx : ProgramCtx) :
    ∀ (defs : List FieldDef) (vs ws : List GoValue), ListRel (ValueIso σ) vs ws →
      ExFwd (fun (a b : Array (String × GoValue)) => ListRel (FieldIso σ) a.toList b.toList)
        (buildStructFields ctx defs vs) (buildStructFields ctx defs ws) := by
  intro defs
  induction defs with
  | nil =>
      intro vs ws h
      cases vs with
      | nil =>
          rw [ListRel.nil_right h]
          exact ExFwd.pure (ListRel.nil _)
      | cons _ _ => exact ExFwd.of_left_error _ ⟨_, rfl, refusal_ne_panic _⟩
  | cons d dr ih =>
      intro vs ws h
      cases vs with
      | nil => exact ExFwd.of_left_error _ ⟨_, rfl, refusal_ne_panic _⟩
      | cons v vr =>
          cases ws with
          | nil => exact absurd h ListRel.cons_nil
          | cons w wr =>
              rcases ListRel.cons_iff.mp h with ⟨hvw, hr⟩
              unfold buildStructFields
              exact ExFwd.bind (normalizeValueForTy_fwd ctx d.typ hvw) (fun a b hab =>
                ExFwd.bind (ih vr wr hr) (fun t t' ht =>
                  ExFwd.pure (ListRel.toArray_append_singleton (x := (d.name, a)) (y := (d.name, b))
                    ⟨rfl, hab⟩ ht)))

theorem buildStructValue_fwd {σ : List (Addr × Addr)} (ctx : ProgramCtx) (ty : Ty)
    {vs ws : List GoValue} (h : ListRel (ValueIso σ) vs ws) :
    ExFwd (ValueIso σ) (buildStructValue ctx ty vs.toArray) (buildStructValue ctx ty ws.toArray) := by
  unfold buildStructValue
  cases hr : ctx.types.resolve ctx.types.size ty with
  | error e => exact ExFwd.same_error e
  | ok res =>
      cases res with
      | struct name fields =>
          dsimp only
          have hsz : vs.toArray.size = ws.toArray.size := by simpa using h.1
          rw [← hsz]
          by_cases hc : (fields.size != vs.toArray.size) = true
          · simp only [hc, ↓reduceIte]
            exact ExFwd.of_left_error _ ⟨_, rfl, refusal_ne_panic _⟩
          · simp only [hc, Bool.false_eq_true, ↓reduceIte]
            exact ExFwd.map (buildStructFields_fwd ctx fields.toList vs ws (by simpa using h))
              (fun a b hab => valueIso_struct_iff.mpr ⟨rfl, hab⟩)
      | plain t => cases t <;> exact ExFwd.of_left_error _ ⟨_, rfl, refusal_ne_panic _⟩
      | _ => exact ExFwd.of_left_error _ ⟨_, rfl, refusal_ne_panic _⟩

theorem LocIso.field {σ : List (Addr × Addr)} {l l' : Loc} (h : LocIso σ l l') (tid : TypeId)
    (fn : String) : LocIso σ (.field l tid fn) (.field l' tid fn) := by
  rcases h with ⟨b, hb, rfl⟩
  exact ⟨b, hb, rfl⟩

theorem LocIso.index {σ : List (Addr × Addr)} {l l' : Loc} (h : LocIso σ l l') (i : Int) :
    LocIso σ (.index l i) (.index l' i) := by
  rcases h with ⟨b, hb, rfl⟩
  exact ⟨b, hb, rfl⟩

theorem valueAsBool_ok {v : GoValue} {b : Bool} (h : valueAsBool v = .ok b) : v = .bool b := by
  cases v <;> simp [valueAsBool, stuck, pure, Except.pure] at h
  subst h; rfl

theorem valueAsBool_noPanic (v : GoValue) : NoPanic (valueAsBool v) := by
  intro msg h
  cases v <;> simp [valueAsBool, stuck, pure, Except.pure, throw, throwThe, MonadExceptOf.throw] at h

theorem loadFor_fwd {σ : List (Addr × Addr)} (ctx : ProgramCtx) (sL sB : Store)
    (hh : HeapIso σ sL.heap sB.heap) {l l' : Loc} (hl : LocIso σ l l') (leaf leaf' : Loc) :
    ExFwd (fun (p : GoValue × AccessTrace) (q : GoValue × AccessTrace) => ValueIso σ p.1 q.1)
      (Mem.loadFor ctx sL l leaf) (Mem.loadFor ctx sB l' leaf') := by
  unfold Mem.loadFor
  exact ExFwd.bind (loadLoc_fwd ctx sL sB hh l l' hl) (fun a b hab => ExFwd.pure hab)

theorem ExFwd.panic_bind {α β γ δ : Type} {R : γ → δ → Prop} (m : String)
    (f : α → Except Stop γ) (g : β → Except Stop δ) :
    ExFwd R (GoCore.panic m >>= f) (GoCore.panic m >>= g) :=
  ⟨(fun a ha => by cases ha), (fun msg hm => by cases hm; rfl)⟩

/-- Strict operators of the sequential fragment respect the isomorphism: an
`.ok` result of the local run is matched by an `.ok` result of the boundary
run, both leaving their stores untouched, with isomorphic values; a local
recoverable panic is the same panic on the boundary side. -/
theorem applyStrictOp_seq_iso {σ : List (Addr × Addr)} (ctx : ProgramCtx) (sL sB : Store)
    (leafOfL leafOfB : Loc → Loc) (op : StrictOp) (vsL vsB : List GoValue)
    (hop : IsSeqStrictOp op)
    (hm : SimMemo sL.heap.size sB.heap.size σ)
    (hh : HeapIso σ sL.heap sB.heap)
    (hvs : ValueListIso σ vsL vsB) :
    ExFwd (StrictRel σ sL sB) (applyStrictOp ctx sL leafOfL op vsL) (applyStrictOp ctx sB leafOfB op vsB) := by
  have hvs' : ListRel (ValueIso σ) vsL vsB := hvs
  cases op <;> simp only [IsSeqStrictOp] at hop
  case add =>
    rcases vsL with _ | ⟨l, _ | ⟨r, _ | ⟨x, xs⟩⟩⟩
    all_goals first
      | exact ExFwd.of_left_error _ ⟨_, rfl, refusal_ne_panic _⟩
      | skip
    obtain ⟨lB, rB, rfl, hl, hr⟩ := ListRel.pair hvs'
    simp only [applyStrictOp]
    split
    · obtain rfl := scalar_eq hl rfl
      obtain rfl := scalar_eq hr rfl
      exact ExFwd.strict_scalar (fun v hv => (intBinaryResult_spec hv).1)
    · obtain rfl := scalar_eq hl rfl
      obtain rfl := scalar_eq hr rfl
      exact ExFwd.strict_scalar (fun v hv => floatBinaryResult_spec hv)
    · obtain rfl := scalar_eq hl rfl
      obtain rfl := scalar_eq hr rfl
      exact ExFwd.pure ⟨rfl, rfl, by simp [ValueIso]⟩
    · exact ExFwd.of_left_error _ ⟨_, rfl, refusal_ne_panic _⟩
  case sub =>
    rcases vsL with _ | ⟨l, _ | ⟨r, _ | ⟨x, xs⟩⟩⟩
    all_goals first
      | exact ExFwd.of_left_error _ ⟨_, rfl, refusal_ne_panic _⟩
      | skip
    obtain ⟨lB, rB, rfl, hl, hr⟩ := ListRel.pair hvs'
    simp only [applyStrictOp]
    split
    · obtain rfl := scalar_eq hl rfl
      obtain rfl := scalar_eq hr rfl
      exact ExFwd.strict_scalar (fun v hv => floatBinaryResult_spec hv)
    · rename_i hnf
      cases hi : intBinaryResult "-" (· - ·) l r with
      | error e =>
          exact ExFwd.of_left_error _ ⟨e, rfl, fun msg hme =>
            intBinaryResult_noPanic _ _ l r msg (hme ▸ hi)⟩
      | ok v =>
          obtain ⟨hv, hsl, hsr⟩ := intBinaryResult_spec hi
          obtain rfl := scalar_eq hl hsl
          obtain rfl := scalar_eq hr hsr
          split
          · rename_i lb lk rb rk
            exact (hnf lb lk rb rk rfl rfl).elim
          · rw [hi]
            exact ExFwd.pure ⟨rfl, rfl, valueIso_refl_of_pointerFree (isPointerFree_of_isScalarValue hv)⟩
  case mul =>
    rcases vsL with _ | ⟨l, _ | ⟨r, _ | ⟨x, xs⟩⟩⟩
    all_goals first
      | exact ExFwd.of_left_error _ ⟨_, rfl, refusal_ne_panic _⟩
      | skip
    obtain ⟨lB, rB, rfl, hl, hr⟩ := ListRel.pair hvs'
    simp only [applyStrictOp]
    split
    · obtain rfl := scalar_eq hl rfl
      obtain rfl := scalar_eq hr rfl
      exact ExFwd.strict_scalar (fun v hv => floatBinaryResult_spec hv)
    · rename_i hnf
      cases hi : intBinaryResult "*" (· * ·) l r with
      | error e =>
          exact ExFwd.of_left_error _ ⟨e, rfl, fun msg hme =>
            intBinaryResult_noPanic _ _ l r msg (hme ▸ hi)⟩
      | ok v =>
          obtain ⟨hv, hsl, hsr⟩ := intBinaryResult_spec hi
          obtain rfl := scalar_eq hl hsl
          obtain rfl := scalar_eq hr hsr
          split
          · rename_i lb lk rb rk
            exact (hnf lb lk rb rk rfl rfl).elim
          · rw [hi]
            exact ExFwd.pure ⟨rfl, rfl, valueIso_refl_of_pointerFree (isPointerFree_of_isScalarValue hv)⟩
  case div =>
    rcases vsL with _ | ⟨l, _ | ⟨r, _ | ⟨x, xs⟩⟩⟩
    all_goals first
      | exact ExFwd.of_left_error _ ⟨_, rfl, refusal_ne_panic _⟩
      | skip
    obtain ⟨lB, rB, rfl, hl, hr⟩ := ListRel.pair hvs'
    simp only [applyStrictOp]
    split
    · obtain rfl := scalar_eq hl rfl
      obtain rfl := scalar_eq hr rfl
      exact ExFwd.strict_scalar (fun v hv => floatBinaryResult_spec hv)
    · rename_i hnf
      cases hd : valueAsInt r with
      | error e =>
          exact ExFwd.of_left_error _ ⟨e, rfl, fun msg hme => valueAsInt_noPanic r msg (hme ▸ hd)⟩
      | ok d =>
          obtain ⟨k, rfl⟩ := valueAsInt_ok hd
          obtain rfl := scalar_eq hr rfl
          split
          · rename_i heq
            cases heq
          · rw [hd, except_bind_ok', except_bind_ok']
            by_cases hz : (d == 0) = true
            · simp only [hz, ↓reduceIte]
              exact ExFwd.panic_bind _ _ _
            · simp only [hz, Bool.false_eq_true, ↓reduceIte]
              cases hi : intBinaryResult "/" Int.tdiv l (.int d k) with
              | error e =>
                  exact ExFwd.of_left_error _ ⟨e, rfl, fun msg hme =>
                    intBinaryResult_noPanic _ _ _ _ msg (hme ▸ hi)⟩
              | ok v =>
                  obtain ⟨hv, hsl, _⟩ := intBinaryResult_spec hi
                  obtain rfl := scalar_eq hl hsl
                  rw [hi]
                  exact ExFwd.pure ⟨rfl, rfl,
                    valueIso_refl_of_pointerFree (isPointerFree_of_isScalarValue hv)⟩
  case mod =>
    rcases vsL with _ | ⟨l, _ | ⟨r, _ | ⟨x, xs⟩⟩⟩
    all_goals first
      | exact ExFwd.of_left_error _ ⟨_, rfl, refusal_ne_panic _⟩
      | skip
    obtain ⟨lB, rB, rfl, hl, hr⟩ := ListRel.pair hvs'
    simp only [applyStrictOp]
    cases hd : valueAsInt r with
    | error e =>
        exact ExFwd.of_left_error _ ⟨e, rfl, fun msg hme => valueAsInt_noPanic r msg (hme ▸ hd)⟩
    | ok d =>
        obtain ⟨k, rfl⟩ := valueAsInt_ok hd
        obtain rfl := scalar_eq hr rfl
        rw [hd, except_bind_ok', except_bind_ok']
        by_cases hz : (d == 0) = true
        · simp only [hz, ↓reduceIte]
          exact ExFwd.panic_bind _ _ _
        · simp only [hz, Bool.false_eq_true, ↓reduceIte]
          cases hi : intBinaryResult "%" Int.tmod l (.int d k) with
          | error e =>
              exact ExFwd.of_left_error _ ⟨e, rfl, fun msg hme =>
                intBinaryResult_noPanic _ _ _ _ msg (hme ▸ hi)⟩
          | ok v =>
              obtain ⟨hv, hsl, _⟩ := intBinaryResult_spec hi
              obtain rfl := scalar_eq hl hsl
              rw [hi]
              exact ExFwd.pure ⟨rfl, rfl,
                valueIso_refl_of_pointerFree (isPointerFree_of_isScalarValue hv)⟩
  case neg =>
    rcases vsL with _ | ⟨v, _ | ⟨x, xs⟩⟩
    all_goals first
      | exact ExFwd.of_left_error _ ⟨_, rfl, refusal_ne_panic _⟩
      | skip
    obtain ⟨vB, rfl, hv⟩ := ListRel.single hvs'
    simp only [applyStrictOp]
    split
    · obtain rfl := scalar_eq hv rfl
      exact ExFwd.pure ⟨rfl, rfl, by simp [ValueIso]⟩
    · obtain rfl := scalar_eq hv rfl
      exact ExFwd.pure ⟨rfl, rfl, by simp [ValueIso]⟩
    · exact ExFwd.of_left_error _ ⟨_, rfl, refusal_ne_panic _⟩
  case not =>
    rcases vsL with _ | ⟨v, _ | ⟨x, xs⟩⟩
    all_goals first
      | exact ExFwd.of_left_error _ ⟨_, rfl, refusal_ne_panic _⟩
      | skip
    obtain ⟨vB, rfl, hv⟩ := ListRel.single hvs'
    simp only [applyStrictOp]
    cases hb : valueAsBool v with
    | error e =>
        exact ExFwd.of_left_error _ ⟨e, rfl, fun msg hme => valueAsBool_noPanic v msg (hme ▸ hb)⟩
    | ok b =>
        obtain rfl := valueAsBool_ok hb
        obtain rfl := scalar_eq hv rfl
        rw [hb]
        exact ExFwd.strict_bool (fun b => !b)
  case lessCmp =>
    rcases vsL with _ | ⟨l, _ | ⟨r, _ | ⟨x, xs⟩⟩⟩
    all_goals first
      | exact ExFwd.of_left_error _ ⟨_, rfl, refusal_ne_panic _⟩
      | skip
    obtain ⟨lB, rB, rfl, hl, hr⟩ := ListRel.pair hvs'
    simp only [applyStrictOp]
    cases hc : valueLess l r with
    | error e =>
        exact ExFwd.of_left_error _ ⟨e, rfl, fun msg hme =>
          compare_noPanic (Or.inl rfl) l r msg (hme ▸ hc)⟩
    | ok b =>
        obtain ⟨hsl, hsr⟩ := compare_spec (Or.inl rfl) hc
        obtain rfl := scalar_eq hl hsl
        obtain rfl := scalar_eq hr hsr
        rw [hc]
        exact ExFwd.strict_bool (fun b => b)
  case atMostCmp =>
    rcases vsL with _ | ⟨l, _ | ⟨r, _ | ⟨x, xs⟩⟩⟩
    all_goals first
      | exact ExFwd.of_left_error _ ⟨_, rfl, refusal_ne_panic _⟩
      | skip
    obtain ⟨lB, rB, rfl, hl, hr⟩ := ListRel.pair hvs'
    simp only [applyStrictOp]
    cases hc : valueAtMost l r with
    | error e =>
        exact ExFwd.of_left_error _ ⟨e, rfl, fun msg hme =>
          compare_noPanic (Or.inr (Or.inl rfl)) l r msg (hme ▸ hc)⟩
    | ok b =>
        obtain ⟨hsl, hsr⟩ := compare_spec (Or.inr (Or.inl rfl)) hc
        obtain rfl := scalar_eq hl hsl
        obtain rfl := scalar_eq hr hsr
        rw [hc]
        exact ExFwd.strict_bool (fun b => b)
  case greaterCmp =>
    rcases vsL with _ | ⟨l, _ | ⟨r, _ | ⟨x, xs⟩⟩⟩
    all_goals first
      | exact ExFwd.of_left_error _ ⟨_, rfl, refusal_ne_panic _⟩
      | skip
    obtain ⟨lB, rB, rfl, hl, hr⟩ := ListRel.pair hvs'
    simp only [applyStrictOp]
    cases hc : valueGreater l r with
    | error e =>
        exact ExFwd.of_left_error _ ⟨e, rfl, fun msg hme =>
          compare_noPanic (Or.inr (Or.inr (Or.inl rfl))) l r msg (hme ▸ hc)⟩
    | ok b =>
        obtain ⟨hsl, hsr⟩ := compare_spec (Or.inr (Or.inr (Or.inl rfl))) hc
        obtain rfl := scalar_eq hl hsl
        obtain rfl := scalar_eq hr hsr
        rw [hc]
        exact ExFwd.strict_bool (fun b => b)
  case atLeastCmp =>
    rcases vsL with _ | ⟨l, _ | ⟨r, _ | ⟨x, xs⟩⟩⟩
    all_goals first
      | exact ExFwd.of_left_error _ ⟨_, rfl, refusal_ne_panic _⟩
      | skip
    obtain ⟨lB, rB, rfl, hl, hr⟩ := ListRel.pair hvs'
    simp only [applyStrictOp]
    cases hc : valueAtLeast l r with
    | error e =>
        exact ExFwd.of_left_error _ ⟨e, rfl, fun msg hme =>
          compare_noPanic (Or.inr (Or.inr (Or.inr rfl))) l r msg (hme ▸ hc)⟩
    | ok b =>
        obtain ⟨hsl, hsr⟩ := compare_spec (Or.inr (Or.inr (Or.inr rfl))) hc
        obtain rfl := scalar_eq hl hsl
        obtain rfl := scalar_eq hr hsr
        rw [hc]
        exact ExFwd.strict_bool (fun b => b)
  case eqCmp ty =>
    rcases vsL with _ | ⟨l, _ | ⟨r, _ | ⟨x, xs⟩⟩⟩
    all_goals first
      | exact ExFwd.of_left_error _ ⟨_, rfl, refusal_ne_panic _⟩
      | skip
    obtain ⟨lB, rB, rfl, hl, hr⟩ := ListRel.pair hvs'
    simp only [applyStrictOp]
    exact ExFwd.bind ((valueEq_iso_all hm ctx).1 ty l r lB rB hl hr) (fun a b hab => by
      subst hab; exact ExFwd.pure ⟨rfl, rfl, by simp [ValueIso]⟩)
  case neqCmp ty =>
    rcases vsL with _ | ⟨l, _ | ⟨r, _ | ⟨x, xs⟩⟩⟩
    all_goals first
      | exact ExFwd.of_left_error _ ⟨_, rfl, refusal_ne_panic _⟩
      | skip
    obtain ⟨lB, rB, rfl, hl, hr⟩ := ListRel.pair hvs'
    simp only [applyStrictOp]
    exact ExFwd.bind ((valueEq_iso_all hm ctx).1 ty l r lB rB hl hr) (fun a b hab => by
      subst hab; exact ExFwd.pure ⟨rfl, rfl, by simp [ValueIso]⟩)
  case deref ty =>
    rcases vsL with _ | ⟨v, _ | ⟨x, xs⟩⟩
    all_goals first
      | exact ExFwd.of_left_error _ ⟨_, rfl, refusal_ne_panic _⟩
      | skip
    obtain ⟨vB, rfl, hv⟩ := ListRel.single hvs'
    simp only [applyStrictOp]
    refine ExFwd.bind (valueAsLoc_fwd hv) (fun l l' hll => ?_)
    refine ExFwd.bind (loadFor_fwd ctx sL sB hh hll (leafOfL l) (leafOfB l')) (fun p q hpq => ?_)
    rcases p with ⟨x, tr⟩
    rcases q with ⟨x', tr'⟩
    exact ExFwd.pure ⟨rfl, rfl, derefRetag_iso ctx ty hpq⟩
  case addrOfDeref =>
    rcases vsL with _ | ⟨v, _ | ⟨x, xs⟩⟩
    all_goals first
      | exact ExFwd.of_left_error _ ⟨_, rfl, refusal_ne_panic _⟩
      | skip
    obtain ⟨vB, rfl, hv⟩ := ListRel.single hvs'
    simp only [applyStrictOp]
    exact ExFwd.bind (valueAsLoc_fwd hv) (fun l l' hll =>
      ExFwd.pure ⟨rfl, rfl, by simp only [ValueIso]; exact hll⟩)
  case fieldAddr tid fn =>
    rcases vsL with _ | ⟨v, _ | ⟨x, xs⟩⟩
    all_goals first
      | exact ExFwd.of_left_error _ ⟨_, rfl, refusal_ne_panic _⟩
      | skip
    obtain ⟨vB, rfl, hv⟩ := ListRel.single hvs'
    simp only [applyStrictOp]
    exact ExFwd.bind (valueAsLoc_fwd hv) (fun l l' hll =>
      ExFwd.pure ⟨rfl, rfl, by simp only [ValueIso]; exact LocIso.field hll tid fn⟩)
  case fieldGet tid fn =>
    rcases vsL with _ | ⟨v, _ | ⟨x, xs⟩⟩
    all_goals first
      | exact ExFwd.of_left_error _ ⟨_, rfl, refusal_ne_panic _⟩
      | skip
    obtain ⟨vB, rfl, hv⟩ := ListRel.single hvs'
    simp only [applyStrictOp]
    cases v with
    | struct tL fL =>
        cases vB with
        | struct tB fB =>
            obtain ⟨rfl, hrel⟩ := valueIso_struct_iff.mp hv
            dsimp only
            by_cases hbad : (tL != tid && !structTagCompatible ctx tL tid) = true
            · simp only [hbad, ↓reduceIte]
              exact ExFwd.of_left_error _ ⟨_, rfl, refusal_ne_panic _⟩
            · simp only [hbad, Bool.false_eq_true, ↓reduceIte]
              split
              · rename_i val hlu
                rcases structFields_lookup_iso hrel hlu with ⟨w, hw, hvw⟩
                rw [hw]
                exact ExFwd.pure ⟨rfl, rfl, hvw⟩
              · exact ExFwd.of_left_error _ ⟨_, rfl, refusal_ne_panic _⟩
        | _ => simp [ValueIso] at hv
    | _ => exact ExFwd.of_left_error _ ⟨_, rfl, refusal_ne_panic _⟩
  case structLit ty =>
    simp only [applyStrictOp]
    exact ExFwd.bind (buildStructValue_fwd ctx ty hvs') (fun a b hab => ExFwd.pure ⟨rfl, rfl, hab⟩)
  case toInterface tgt dyn =>
    rcases vsL with _ | ⟨v, _ | ⟨x, xs⟩⟩
    all_goals first
      | exact ExFwd.of_left_error _ ⟨_, rfl, refusal_ne_panic _⟩
      | skip
    obtain ⟨vB, rfl, hv⟩ := ListRel.single hvs'
    simp only [applyStrictOp]
    refine ExFwd.bind_same (fun dynTy _ => ?_)
    cases dynTy <;> first
      | exact ExFwd.pure ⟨rfl, rfl, hv⟩
      | exact ExFwd.pure ⟨rfl, rfl, valueIso_interface_iff.mpr ⟨rfl, hv⟩⟩
  case defaultValueOf ty =>
    rcases vsL with _ | ⟨v, vs⟩
    · rw [ListRel.nil_right hvs']
      simp only [applyStrictOp]
      exact ExFwd.bind_same (fun v hv => ExFwd.pure ⟨rfl, rfl, defaultValue_iso ctx ty v hv⟩)
    · exact ExFwd.of_left_error _ ⟨_, rfl, refusal_ne_panic _⟩
  case nilLit typ =>
    rcases vsL with _ | ⟨v, vs⟩
    · rw [ListRel.nil_right hvs']
      simp only [applyStrictOp]
      cases typ with
      | none => exact ExFwd.pure ⟨rfl, rfl, by simp [ValueIso]⟩
      | some ty =>
          cases ty <;> first
            | exact ExFwd.pure ⟨rfl, rfl, by simp [ValueIso, OptLocIso]⟩
            | exact ExFwd.bind_same (fun v hv => ExFwd.pure ⟨rfl, rfl, defaultValue_iso ctx _ v hv⟩)
            | exact ExFwd.of_left_error _ ⟨_, rfl, refusal_ne_panic _⟩
    · exact ExFwd.of_left_error _ ⟨_, rfl, refusal_ne_panic _⟩

/-- The stream-holding strict apply of the sequential fragment (no conversion
head): `.ok` results correspond under `StrictRel` with the SAME returned stream
and pick records; a local recoverable panic is the same panic on the boundary. -/
theorem applyStrictOpPick_seq_iso {σ : List (Addr × Addr)} (ctx : ProgramCtx) (sL sB : Store)
    (leafOfL leafOfB : Loc → Loc) (op : StrictOp) (vsL vsB : List GoValue) (ch : Choices)
    (hop : IsSeqStrictOp op)
    (hm : SimMemo sL.heap.size sB.heap.size σ)
    (hh : HeapIso σ sL.heap sB.heap)
    (hvs : ValueListIso σ vsL vsB) :
    ExFwd (fun (rL rB : (GoValue × Store × AccessTrace) × Choices × List PickRecord) =>
        StrictRel σ sL sB rL.1 rB.1 ∧ rL.2 = rB.2)
      (applyStrictOpPick ctx sL leafOfL op vsL ch) (applyStrictOpPick ctx sB leafOfB op vsB ch) := by
  have hk : op.convKind? = none := by
    cases op <;> simp [IsSeqStrictOp] at hop <;> rfl
  rw [applyStrictOpPick_of_convKind?_none hk, applyStrictOpPick_of_convKind?_none hk]
  have h := applyStrictOp_seq_iso ctx sL sB leafOfL leafOfB op vsL vsB hop hm hh hvs
  exact ExFwd.map (f := fun r => (r, ch, ([] : List PickRecord)))
    (g := fun r => (r, ch, ([] : List PickRecord))) h (fun a b hab => ⟨hab, rfl⟩)

/-! ### Assignment-target chains (`resolveChain`, `storeTarget.plan`) -/

theorem sliceIndexLoc_fwd {σ : List (Addr × Addr)} {sv sv' : SliceValue}
    (h : ValueIso σ (.slice sv) (.slice sv')) (idx : Int) :
    ExFwd (LocIso σ) (sliceIndexLoc sv idx) (sliceIndexLoc sv' idx) := by
  unfold sliceIndexLoc
  refine ExFwd.bind (validateSlice_fwd h) (fun _ _ _ => ?_)
  rcases valueIso_slice_iff.mp h with ⟨ho, hl, hc, hb⟩
  rcases sv with ⟨b, o, n, c⟩
  rcases sv' with ⟨b', o', n', c'⟩
  simp only at ho hl hc hb ⊢
  subst ho hl hc
  refine ExFwd.bind_same (fun i _ => ?_)
  by_cases hi : i < n
  · simp only [hi, ↓reduceIte]
    cases b <;> cases b' <;> simp only [OptLocIso] at hb
    · exact ExFwd.of_left_error _ ⟨_, rfl, refusal_ne_panic _⟩
    · exact ExFwd.pure (LocIso.index hb _)
  · simp only [hi, ↓reduceIte]
    exact ExFwd.self_of_not_ok (indexOutOfRangePanic_not_ok idx n)

theorem indexTargetLoc_fwd {σ : List (Addr × Addr)} (ctx : ProgramCtx) (sL sB : Store)
    (hh : HeapIso σ sL.heap sB.heap) {b bB i iB : GoValue}
    (hb : ValueIso σ b bB) (hi : ValueIso σ i iB) :
    ExFwd (LocIso σ) (indexTargetLoc ctx sL b i) (indexTargetLoc ctx sB bB iB) := by
  unfold indexTargetLoc
  cases hd : valueAsInt i with
  | error e =>
      exact ExFwd.of_left_error _ ⟨e, rfl, fun msg hme => valueAsInt_noPanic i msg (hme ▸ hd)⟩
  | ok d =>
      obtain ⟨k, rfl⟩ := valueAsInt_ok hd
      obtain rfl := scalar_eq hi rfl
      rw [hd, except_bind_ok', except_bind_ok']
      cases b with
      | slice sv =>
          cases bB with
          | slice sv' => exact sliceIndexLoc_fwd hb d
          | _ => simp [ValueIso] at hb
      | nil =>
          cases bB <;> simp only [ValueIso] at hb
          exact ExFwd.self_of_not_ok (fun a ha => by
            simp [GoCore.panic, throw, throwThe, MonadExceptOf.throw] at ha)
      | addr bl =>
          cases bB with
          | addr bl' =>
              have hbl : LocIso σ bl bl' := by simpa only [ValueIso] using hb
              dsimp only
              refine ExFwd.bind (loadLoc_fwd ctx sL sB hh bl bl' hbl) (fun v v' hv => ?_)
              cases v with
              | array vals =>
                  cases v' with
                  | array vals' =>
                      have hsz : vals.size = vals'.size := (ListRel.of_toList (valueIso_array_iff.mp hv)).1
                      dsimp only
                      rw [arrayIndexNat_size_eq hsz]
                      exact ExFwd.bind_same (fun _ _ => ExFwd.pure (LocIso.index hbl d))
                  | _ => simp [ValueIso] at hv
              | slice sv =>
                  cases v' with
                  | slice sv' => exact sliceIndexLoc_fwd hv d
                  | _ => simp [ValueIso] at hv
              | _ => exact ExFwd.of_left_error _ ⟨_, rfl, refusal_ne_panic _⟩
          | _ => simp [ValueIso] at hb
      | _ => exact ExFwd.of_left_error _ ⟨_, rfl, refusal_ne_panic _⟩

/-- Target-chain replay respects the isomorphism (`.ok` and recoverable panics). -/
theorem resolveChain_iso {σ : List (Addr × Addr)} (ctx : ProgramCtx) (sL sB : Store)
    (hh : HeapIso σ sL.heap sB.heap) :
    ∀ (steps : List TargetStep) (cur curB : GoValue) (idxs idxsB : List GoValue),
      ValueIso σ cur curB → ValueListIso σ idxs idxsB →
      ExFwd (ValueIso σ) (resolveChain ctx sL cur steps idxs) (resolveChain ctx sB curB steps idxsB) := by
  intro steps
  induction steps with
  | nil =>
      intro cur curB idxs idxsB hc hi
      cases idxs with
      | nil =>
          rw [ListRel.nil_right hi]
          exact ExFwd.pure hc
      | cons _ _ => exact ExFwd.of_left_error _ ⟨_, rfl, refusal_ne_panic _⟩
  | cons st rest ih =>
      intro cur curB idxs idxsB hc hi
      cases st with
      | index =>
          cases idxs with
          | nil => exact ExFwd.of_left_error _ ⟨_, rfl, refusal_ne_panic _⟩
          | cons i irest =>
              cases idxsB with
              | nil => exact absurd hi ListRel.cons_nil
              | cons iB irestB =>
                  rcases ListRel.cons_iff.mp hi with ⟨hiB, hrest⟩
                  simp only [resolveChain]
                  exact ExFwd.bind (indexTargetLoc_fwd ctx sL sB hh hc hiB) (fun l l' hl =>
                    ih (.addr l) (.addr l') irest irestB (by simp only [ValueIso]; exact hl) hrest)
      | field tid fn =>
          simp only [resolveChain]
          exact ExFwd.bind (valueAsLoc_fwd hc) (fun l l' hl =>
            ih _ _ idxs idxsB (by simp only [ValueIso]; exact LocIso.field hl tid fn) hi)

/-- The commit relation of a store-bearing apply: each local `.ok` commit
result is matched by a boundary `.ok` commit result over isomorphic heaps. -/
def StoreCommitRel (σ : List (Addr × Addr)) (sL sB : Store)
    (cL cB : Commit (Store × AccessTrace)) : Prop :=
  ∀ sL' trL, cL sL = .ok (sL', trL) →
    ∃ sB' trB, cB sB = .ok (sB', trB) ∧
      sL'.heap.size = sL.heap.size ∧
      sB'.heap.size = sB.heap.size ∧
      HeapIso σ sL'.heap sB'.heap

/-- The validate phase of a chain assignment target respects the isomorphism:
a local commit is matched by a boundary commit whose run on the boundary store
matches the local run on the local store; a local recoverable panic during chain
resolution (nil address, index out of range) is the same panic on the boundary. -/
theorem storeTarget_chain_iso {σ : List (Addr × Addr)} (ctx : ProgramCtx) (sL sB : Store)
    (anchorL anchorB : GoValue) (idxsL idxsB : List GoValue) (steps : List TargetStep)
    (vL vB : GoValue)
    (hm : SimMemo sL.heap.size sB.heap.size σ)
    (hh : HeapIso σ sL.heap sB.heap)
    (ha : ValueIso σ anchorL anchorB)
    (hi : ValueListIso σ idxsL idxsB)
    (hv : ValueIso σ vL vB) :
    ExFwd (StoreCommitRel σ sL sB)
      (storeTarget.plan ctx sL (.chain anchorL idxsL steps) vL)
      (storeTarget.plan ctx sB (.chain anchorB idxsB steps) vB) := by
  simp only [storeTarget.plan]
  refine ExFwd.bind (resolveChain_iso ctx sL sB hh steps anchorL anchorB idxsL idxsB ha hi)
    (fun r r' hr => ExFwd.bind (valueAsLoc_fwd hr) (fun l l' hl => ExFwd.pure ?_))
  intro sL' trL hrun
  exact Mem.storeThrough_iso ctx sL sB sL' l l' vL vB trL hm hh hl hv hrun

/-! ### `new(T)` allocation (`applyStmtOp.plan` at `.allocNew`) -/

/-- The commit relation of an allocating apply: the local `.ok` commit result is
matched by a boundary `.ok` commit result with the same stream and pick
records, over an extended bijection. -/
def AllocCommitRel (σ : List (Addr × Addr)) (sL sB : Store)
    (cL cB : Commit (Store × Choices × List PickRecord × AccessTrace)) : Prop :=
  ∀ sL' chL psL trL, cL sL = .ok (sL', chL, psL, trL) →
    ∃ σ' sB' trB, cB sB = .ok (sB', chL, psL, trB) ∧
      MemoExtends σ σ' ∧
      SimMemo sL'.heap.size sB'.heap.size σ' ∧
      HeapIso σ' sL'.heap sB'.heap

theorem applyStmtOp_allocNew_iso {σ : List (Addr × Addr)} (ctx : ProgramCtx) (sL sB : Store)
    (choices : Choices) (ty : Ty) (nt : Nat) (vsL vsB : List GoValue)
    (hm : SimMemo sL.heap.size sB.heap.size σ)
    (hh : HeapIso σ sL.heap sB.heap)
    (hvs : ValueListIso σ vsL vsB) :
    ExFwd (AllocCommitRel σ sL sB)
      (applyStmtOp.plan ctx sL choices (.allocNew ty) nt vsL)
      (applyStmtOp.plan ctx sB choices (.allocNew ty) nt vsB) := by
  have hvs' : ListRel (ValueIso σ) vsL vsB := hvs
  simp only [applyStmtOp.plan]
  rcases vsL with _ | ⟨tv, _ | ⟨val, _ | ⟨x, xs⟩⟩⟩
  all_goals first
    | exact ExFwd.of_left_error _ ⟨_, rfl, refusal_ne_panic _⟩
    | skip
  obtain ⟨tvB, valB, rfl, htv, hval⟩ := ListRel.pair hvs'
  simp only [applyStmtOpCore.plan]
  refine ExFwd.bind (ExFwd.bind (valueAsLoc_fwd htv) (fun l l' hl => ExFwd.pure (R :=
    fun (cL cB : Commit (Store × AccessTrace)) =>
      ∀ sL' trL, cL sL = .ok (sL', trL) →
        ∃ σ' sB' trB, cB sB = .ok (sB', trB) ∧ MemoExtends σ σ' ∧
          SimMemo sL'.heap.size sB'.heap.size σ' ∧ HeapIso σ' sL'.heap sB'.heap) ?_))
    (fun cL cB hc => ExFwd.pure ?_)
  · intro sL' trL hrun
    cases ha : Store.alloc ctx sL val ty with
    | error e => rw [ha] at hrun; cases hrun
    | ok pair =>
        rcases pair with ⟨nlocL, s1⟩
        rw [ha] at hrun
        simp only [except_bind_ok'] at hrun
        rcases Store.alloc_iso ctx sL sB s1 val valB ty nlocL hm hh hval ha with
          ⟨nlocB, sB1, σ1, haB, hext1, hm1, hh1, hloc1⟩
        rcases Mem.store_iso ctx s1 sB1 sL' l l' (.addr nlocL) (.addr nlocB) trL hm1 hh1
          (LocIso.mono hext1 hl) (by simp only [ValueIso]; exact hloc1) hrun with
          ⟨sB', trB, hsB, hsz1, hsz2, hh2⟩
        refine ⟨σ1, sB', trB, ?_, hext1, ?_, hh2⟩
        · rw [haB]
          simp only [except_bind_ok']
          exact hsB
        · rw [hsz1, hsz2]; exact hm1
  · intro sL' chL psL trL hrun
    simp only [Commit.withStream] at hrun ⊢
    cases hc' : cL sL with
    | error e => rw [hc'] at hrun; cases hrun
    | ok r =>
        rcases r with ⟨s2, tr2⟩
        rw [hc'] at hrun
        simp only [except_bind_ok', pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hrun
        rcases hrun with ⟨rfl, rfl, rfl, rfl⟩
        rcases hc _ _ hc' with ⟨σ', sB', trB, hB, hext, hm', hh'⟩
        refine ⟨σ', sB', trB, ?_, hext, hm', hh'⟩
        rw [hB]
        rfl

/-! ### Frame entry (`enterFramePickV`) in the sequential fragment -/

theorem findFunctionIn?_mem {fns : Array Func} {fid : FuncId} {fn : Func}
    (hfind : findFunctionIn? fns fid = some fn) : fn ∈ fns.toList := by
  unfold findFunctionIn? at hfind
  rw [← Array.foldl_toList] at hfind
  suffices ∀ (xs : List Func) (acc : Option Func),
      xs.foldl (fun found func => match found with
        | some f => some f
        | none => if func.id == fid then some func else none) acc = some fn →
      (acc = some fn ∨ fn ∈ xs) by
    rcases this fns.toList none hfind with h0 | hm
    · cases h0
    · exact hm
  intro xs
  induction xs with
  | nil => intro acc hf; exact Or.inl hf
  | cons f rest ih =>
      intro acc hf
      simp only [List.foldl_cons] at hf
      cases acc with
      | some g =>
          rcases ih (some g) hf with h0 | hm
          · exact Or.inl h0
          · exact Or.inr (List.mem_cons_of_mem _ hm)
      | none =>
          by_cases heq : (f.id == fid) = true
          · simp only [heq, ↓reduceIte] at hf
            rcases ih (some f) hf with h0 | hm
            · cases h0; exact Or.inr (List.mem_cons_self ..)
            · exact Or.inr (List.mem_cons_of_mem _ hm)
          · simp only [heq, Bool.false_eq_true, ↓reduceIte] at hf
            rcases ih none hf with h0 | hm
            · cases h0
            · exact Or.inr (List.mem_cons_of_mem _ hm)

/-- Frame entry in the sequential fragment respects the isomorphism: when the
local validate phase yields a commit, the boundary validate phase yields a
commit with the same stream and pick records, and running the two commits on
their stores enters the SAME function with isomorphic frame environments and
pinned result locations over an extended bijection. -/
theorem enterFrame_seq_iso {σ : List (Addr × Addr)} (ctx : ProgramCtx) (hprog : SeqProgram ctx)
    (sL sB : Store) (fid : FuncId) (argsL argsB : List GoValue) (ch : Choices)
    (hm : SimMemo sL.heap.size sB.heap.size σ)
    (hh : HeapIso σ sL.heap sB.heap)
    (hargs : ValueListIso σ argsL argsB)
    {cL : Commit (Entry × Store × AccessTrace)} {chL : Choices} {psL : List PickRecord}
    (h : enterFramePickV ctx sL fid argsL ch = .ok (.ok cL, chL, psL)) :
    ∃ cB, enterFramePickV ctx sB fid argsB ch = .ok (.ok cB, chL, psL) ∧
      ∀ eL sL' trL, cL sL = .ok (eL, sL', trL) →
        ∃ σ' eB sB' trB, cB sB = .ok (eB, sB', trB) ∧
          MemoExtends σ σ' ∧
          SimMemo sL'.heap.size sB'.heap.size σ' ∧
          HeapIso σ' sL'.heap sB'.heap ∧
          ∃ fn envL envB locsL locsB,
            eL = .run fn envL locsL ∧ eB = .run fn envB locsB ∧
            IsSeqStmt fn.body ∧ EnvIso σ' envL envB ∧ LocListIso σ' locsL locsB := by
  have hlenArgs : argsL.length = argsB.length := hargs.1
  unfold enterFramePickV at h ⊢
  cases hplan : enterFrame.plan ctx sL fid argsL with
  | error err =>
      simp only [hplan, toResult] at h
      cases err with
      | terminal t => cases t <;> simp at h
      | _ => simp at h
  | ok c0 =>
      simp only [hplan, toResult, Except.ok.injEq, Prod.mk.injEq, Result.ok.injEq] at h
      rcases h with ⟨rfl, rfl, rfl⟩
      unfold enterFrame.plan at hplan ⊢
      have hNoProm : ctx.promotions.find? (fun p => methodFuncId p.type.key p.member == fid) = none := by
        simp [hprog.noPromotions]
      unfold callee? at hplan ⊢
      cases hfind : findFunctionIn? ctx.functions fid with
      | none => simp [hfind, hNoProm, stuck, bind, Except.bind] at hplan
      | some fn =>
          simp only [hfind] at hplan ⊢
          by_cases hsz : (fn.args.size != argsL.length) = true
          · simp [hsz, stuck, bind, Except.bind] at hplan
          · have hszB : ¬ (fn.args.size != argsB.length) = true := by rw [← hlenArgs]; exact hsz
            simp only [hsz, Bool.false_eq_true, ↓reduceIte] at hplan
            simp only [hszB, Bool.false_eq_true, ↓reduceIte]
            have hNoMeth : methodInfoByFuncId? ctx fn.id = none := by
              unfold methodInfoByFuncId?
              simp [hprog.noMethods]
            have hDyn : ∀ (s : Store) (args : List GoValue),
                dynamicDispatch? ctx s fn args.toArray = .ok (none, []) := by
              intro s args
              unfold dynamicDispatch?
              simp [hNoMeth]
            simp only [hDyn, bind, Except.bind, pure, Except.pure] at hplan ⊢
            have hlen : fn.args.size = argsL.length := by simpa using hsz
            have hlenB : fn.args.size = argsB.length := hlen.trans hlenArgs
            simp only [hlen, List.size_toArray, bne_self_eq_false, Bool.false_eq_true, ↓reduceIte,
              Except.ok.injEq] at hplan
            simp only [hlenB, List.size_toArray, bne_self_eq_false, Bool.false_eq_true, ↓reduceIte]
            subst hplan
            refine ⟨_, rfl, ?_⟩
            intro eL sL' trL hrun
            cases hbp : bindParams ctx [] sL fn.args.toList argsL with
            | error err => simp [hbp] at hrun
            | ok p1 =>
                rcases p1 with ⟨argsEnv, s1⟩
                simp only [hbp] at hrun
                rcases bindParams_iso ctx fn.args.toList hm hh (EnvIso.nil σ) hargs hbp with
                  ⟨argsEnvB, sB1, σ1, hbpB, hext1, hm1, hh1, he1⟩
                cases had : allocDecls ctx argsEnv s1 fn.results.toList with
                | error err => simp [had] at hrun
                | ok p2 =>
                    rcases p2 with ⟨frameEnv, s2⟩
                    simp only [had] at hrun
                    rcases allocDecls_iso ctx fn.results.toList hm1 hh1 he1 had with
                      ⟨frameEnvB, sB2, σ2, hadB, hext2, hm2, hh2, he2⟩
                    cases hpin : pinResultLocs frameEnv fn.results.toList with
                    | error err => simp [hpin] at hrun
                    | ok rlocs =>
                        simp only [hpin, Except.ok.injEq, Prod.mk.injEq] at hrun
                        rcases hrun with ⟨rfl, rfl, rfl⟩
                        rcases pinResultLocs_iso he2 fn.results.toList rlocs hpin with
                          ⟨rlocsB, hpinB, hrl⟩
                        refine ⟨σ2, .run fn frameEnvB rlocsB, sB2, [], ?_, hext1.trans hext2, hm2, hh2,
                          fn, frameEnv, frameEnvB, rlocs, rlocsB, rfl, rfl,
                          hprog.funcsSeq fn (findFunctionIn?_mem hfind), he2, hrl⟩
                        simp [hbpB, hadB, hpinB]

end Monolift.CutSimHelpers

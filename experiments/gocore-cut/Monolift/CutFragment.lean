import Monolift.BoundaryProofs

namespace Monolift.CutFragment

open GoLean GoLean.GoCore GoLean.GoCore.Machine
open Monolift.Boundary Monolift.BoundaryProofs

/-!
Layer 2 (Cut Body Framing) — Part 1:
Freshness lemmas over GoCore's real `Ops`/`Machine` helpers (`defaultValue`,
`normalizeValueForTy`, `loadLoc`, `storeLoc`, `Store.alloc`, `allocDecls`,
`bindParams`, `resolveChain`, `storeTarget.plan`, `applyStrictOp`, `enterFrame`)
and the global-free sequential GoCore fragment (`SeqExpr`, `SeqStmt`,
`SeqCutConfig`, `SeqProgram`).
-/

/-! ## Environment and Location Freshness Helpers -/

def LocFresh (baseSize : Nat) (l : Loc) : Prop :=
  baseSize ≤ (Footprint.locBaseAddr l).id

theorem locBaseAddr_eq_rootPath_fst (l : Loc) :
    Footprint.locBaseAddr l = (Loc.rootPath l).1 := by
  induction l with
  | base a => rfl
  | field b tid fn ih =>
      simp only [Footprint.locBaseAddr, Loc.rootPath]
      exact ih
  | index b idx ih =>
      simp only [Footprint.locBaseAddr, Loc.rootPath]
      exact ih

def ScopeFresh (baseSize : Nat) (sc : Scope) : Prop :=
  ∀ p ∈ sc, LocFresh baseSize p.2

def EnvFresh (baseSize : Nat) (env : LocalEnv) : Prop :=
  ∀ sc ∈ env, ScopeFresh baseSize sc

theorem EnvFresh.nil (baseSize : Nat) : EnvFresh baseSize [] := by
  intro _ h; cases h

theorem EnvFresh.pushScope {baseSize : Nat} {env : LocalEnv}
    (h : EnvFresh baseSize env) : EnvFresh baseSize env.pushScope := by
  intro sc hsc
  simp only [LocalEnv.pushScope] at hsc
  rcases List.mem_cons.mp hsc with rfl | hmem
  · intro _ hp; cases hp
  · exact h sc hmem

theorem EnvFresh.declare {baseSize : Nat} {env : LocalEnv} {id : VarId} {loc : Loc}
    (henv : EnvFresh baseSize env) (hloc : LocFresh baseSize loc) :
    EnvFresh baseSize (env.declare id loc) := by
  cases env with
  | nil =>
      intro sc hsc
      simp only [LocalEnv.declare, List.mem_singleton] at hsc
      subst hsc
      intro p hp
      simp only [List.mem_singleton] at hp
      subst hp
      exact hloc
  | cons hd tl =>
      intro sc hsc
      simp only [LocalEnv.declare, List.mem_cons] at hsc
      rcases hsc with rfl | htail
      · intro p hp
        rcases List.mem_cons.mp hp with rfl | hmem
        · exact hloc
        · exact henv hd (List.mem_cons_self ..) p hmem
      · exact henv sc (List.mem_cons_of_mem _ htail)

theorem ScopeFresh.lookup {baseSize : Nat} {sc : Scope} {id : VarId} {loc : Loc}
    (hsc : ScopeFresh baseSize sc) (hl : Scope.lookup sc id = some loc) :
    LocFresh baseSize loc := by
  induction sc with
  | nil => simp [Scope.lookup] at hl
  | cons p rest ih =>
      rcases p with ⟨name, l⟩
      simp only [Scope.lookup] at hl
      split at hl
      · cases hl
        exact hsc (name, loc) (List.mem_cons_self ..)
      · exact ih (fun q hq => hsc q (List.mem_cons_of_mem _ hq)) hl

theorem EnvFresh.lookup {baseSize : Nat} {env : LocalEnv} {id : VarId} {loc : Loc}
    (henv : EnvFresh baseSize env) (hl : LocalEnv.lookup env id = some loc) :
    LocFresh baseSize loc := by
  induction env with
  | nil => simp [LocalEnv.lookup] at hl
  | cons sc rest ih =>
      simp only [LocalEnv.lookup] at hl
      have hsc := henv sc (List.mem_cons_self ..)
      have hrest : EnvFresh baseSize rest := fun s hs => henv s (List.mem_cons_of_mem _ hs)
      cases hfind : Scope.lookup sc id with
      | some l =>
          simp only [hfind, Option.some.injEq] at hl
          subst hl
          exact hsc.lookup hfind
      | none =>
          simp only [hfind] at hl
          exact ih hrest hl

/-! ## Value Freshness under GoCore `Ops` Helpers -/

theorem defaultFieldsWith_fresh {baseSize : Nat}
    {f : Ty → Except Stop GoValue}
    (hf : ∀ ty v, f ty = .ok v → ValueFresh baseSize v)
    (fields : List FieldDef) (out : Array (String × GoValue))
    (h : defaultFieldsWith f fields = .ok out) :
    ∀ p ∈ out.toList, ValueFresh baseSize p.2 := by
  induction fields generalizing out with
  | nil =>
      simp [defaultFieldsWith] at h
      subst h
      intro _ hc; cases hc
  | cons fld rest ih =>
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

theorem defaultValueTy_fresh {baseSize : Nat}
    {atDefined : TypeIdx → Except Stop GoValue}
    (hat : ∀ i v, atDefined i = .ok v → ValueFresh baseSize v) :
    ∀ ty v, defaultValueTy atDefined ty = .ok v → ValueFresh baseSize v
  | .bool, v, h | .int _, v, h | .float _, v, h | .string, v, h
  | .slice _, v, h | .map _ _, v, h | .chan _ _, v, h | .sync _, v, h
  | .pointer _, v, h | .funcType _ _ _, v, h | .interface _, v, h => by
      simp [defaultValueTy, pure, Except.pure] at h
      subst h
      simp [ValueFresh]
  | .array len elem, v, h => by
      unfold defaultValueTy at h
      split at h
      · simp [pure, Except.pure] at h; subst h; simp [ValueFresh]
      · cases he : defaultValueTy atDefined elem with
        | error e => simp [he, bind, Except.bind] at h
        | ok ev =>
            simp only [he, bind, Except.bind, pure, Except.pure, Except.ok.injEq] at h
            subst h
            simp only [ValueFresh]
            intro e heMem
            have hEq : e = ev := by
              rw [Array.toList_replicate] at heMem
              exact List.eq_of_mem_replicate heMem
            rw [hEq]
            exact defaultValueTy_fresh hat elem ev he
  | .defined i, v, h => hat i v h
  | .unsupported _, v, h => by
      simp [defaultValueTy, unsupported] at h

theorem defaultValueAt_fresh {baseSize : Nat} (types : TypeEnv) :
    ∀ bound i v, defaultValueAt types bound i = .ok v → ValueFresh baseSize v := by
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
                  simp only [ValueFresh]
                  exact defaultFieldsWith_fresh (defaultValueTy_fresh (ih)) fields.toList out hf
          | defined target =>
              exact defaultValueTy_fresh ih target v h
          | opaqueDecl _ => simp [unsupported] at h
          | interfaceDef _ => simp [unsupported] at h

theorem defaultValue_fresh {baseSize : Nat} (ctx : ProgramCtx) (ty : Ty) (v : GoValue)
    (h : defaultValue ctx ty = .ok v) : ValueFresh baseSize v :=
  defaultValueTy_fresh (defaultValueAt_fresh ctx.types ctx.types.size) ty v h

theorem normalizeListWithAux_fresh {baseSize : Nat}
    {f : GoValue → Except Stop GoValue}
    (hf : ∀ v v', ValueFresh baseSize v → f v = .ok v' → ValueFresh baseSize v')
    (xs : List GoValue) :
    ∀ (acc out : Array GoValue),
      (∀ v ∈ acc.toList, ValueFresh baseSize v) →
      (∀ v ∈ xs, ValueFresh baseSize v) →
      normalizeListWithAux f acc xs = .ok out →
      ∀ v' ∈ out.toList, ValueFresh baseSize v' := by
  induction xs with
  | nil =>
      intro acc out hacc _ h
      simp [normalizeListWithAux, pure, Except.pure] at h
      subst h
      exact hacc
  | cons x rest ih =>
      intro acc out hacc hall h
      unfold normalizeListWithAux at h
      cases h1 : f x with
      | error e => simp [h1, bind, Except.bind] at h
      | ok x' =>
          simp only [h1, bind, Except.bind] at h
          refine ih (acc.push x') out ?_ (fun y hy => hall y (List.mem_cons_of_mem _ hy)) h
          intro y hy
          rw [Array.toList_push, List.mem_append, List.mem_singleton] at hy
          rcases hy with hm | rfl
          · exact hacc y hm
          · exact hf x y (hall x (List.mem_cons_self ..)) h1

theorem normalizeListWith_fresh {baseSize : Nat}
    {f : GoValue → Except Stop GoValue}
    (hf : ∀ v v', ValueFresh baseSize v → f v = .ok v' → ValueFresh baseSize v')
    (xs : List GoValue) (out : Array GoValue)
    (hall : ∀ v ∈ xs, ValueFresh baseSize v)
    (h : normalizeListWith f xs = .ok out) :
    ∀ v' ∈ out.toList, ValueFresh baseSize v' :=
  normalizeListWithAux_fresh hf xs #[] out (fun _ hc => by cases hc) hall h

theorem normalizeFieldsWithAux_fresh {baseSize : Nat}
    {f : Ty → GoValue → Except Stop GoValue}
    (hf : ∀ ty v v', ValueFresh baseSize v → f ty v = .ok v' → ValueFresh baseSize v')
    (defs : List FieldDef) :
    ∀ (acc : Array (String × GoValue)) (vals : List (String × GoValue)) (out : Array (String × GoValue)),
      (∀ p ∈ acc.toList, ValueFresh baseSize p.2) →
      (∀ p ∈ vals, ValueFresh baseSize p.2) →
      normalizeFieldsWithAux f acc defs vals = .ok out →
      ∀ p ∈ out.toList, ValueFresh baseSize p.2 := by
  induction defs with
  | nil =>
      intro acc vals out hacc _ h
      simp [normalizeFieldsWithAux, pure, Except.pure] at h
      subst h
      exact hacc
  | cons fld rest ih =>
      intro acc vals out hacc hall h
      cases vals with
      | nil =>
          simp [normalizeFieldsWithAux, pure, Except.pure] at h
          subst h
          exact hacc
      | cons vp vrest =>
          rcases vp with ⟨actualField, fv⟩
          unfold normalizeFieldsWithAux at h
          split at h
          · simp [stuck, bind, Except.bind] at h
          · cases h1 : f fld.typ fv with
            | error e => simp [h1, bind, Except.bind] at h
            | ok fv' =>
                simp only [h1, bind, Except.bind] at h
                refine ih (acc.push (fld.name, fv')) vrest out ?_
                  (fun p hp => hall p (List.mem_cons_of_mem _ hp)) h
                intro p hp
                rw [Array.toList_push, List.mem_append, List.mem_singleton] at hp
                rcases hp with hm | rfl
                · exact hacc p hm
                · exact hf fld.typ fv fv' (hall (actualField, fv) (List.mem_cons_self ..)) h1

theorem normalizeFieldsWith_fresh {baseSize : Nat}
    {f : Ty → GoValue → Except Stop GoValue}
    (hf : ∀ ty v v', ValueFresh baseSize v → f ty v = .ok v' → ValueFresh baseSize v')
    (defs : List FieldDef) (vals : List (String × GoValue))
    (out : Array (String × GoValue))
    (hall : ∀ p ∈ vals, ValueFresh baseSize p.2)
    (h : normalizeFieldsWith f defs vals = .ok out) :
    ∀ p ∈ out.toList, ValueFresh baseSize p.2 :=
  normalizeFieldsWithAux_fresh hf defs #[] vals out (fun _ hc => by cases hc) hall h

theorem normalizeValueForTyTy_fresh {baseSize : Nat}
    {atDefined : TypeIdx → GoValue → Except Stop GoValue}
    (hat : ∀ i v v', ValueFresh baseSize v → atDefined i v = .ok v' → ValueFresh baseSize v') :
    ∀ ty v v', ValueFresh baseSize v → normalizeValueForTyTy atDefined ty v = .ok v' → ValueFresh baseSize v'
  | .int kind, v, v', _, h => by
      cases v <;> simp [normalizeValueForTyTy, stuck, pure, Except.pure] at h
      subst h; simp [ValueFresh]
  | .float kind, v, v', _, h => by
      cases v <;> simp [normalizeValueForTyTy, stuck, pure, Except.pure] at h
      split at h
      · simp at h; subst h; simp [ValueFresh]
      · simp at h
  | .array len elem, v, v', hvf, h => by
      cases v with
      | array values =>
          unfold normalizeValueForTyTy at h
          split at h
          · simp [stuck, bind, Except.bind] at h
          · cases hnl : normalizeListWith (normalizeValueForTyTy atDefined elem) values.toList with
            | error e => simp [hnl, Functor.map, Except.map] at h
            | ok out =>
                simp only [hnl, Functor.map, Except.map, Except.ok.injEq] at h
                subst h
                simp only [ValueFresh] at hvf ⊢
                exact normalizeListWith_fresh (normalizeValueForTyTy_fresh hat elem) values.toList out hvf hnl
      | _ => simp [normalizeValueForTyTy, stuck] at h
  | .interface _, v, v', hvf, h => by
      cases v <;> simp [normalizeValueForTyTy, stuck, pure, Except.pure] at h <;> (subst h; exact hvf)
  | .funcType _ _ _, v, v', hvf, h => by
      cases v <;> simp [normalizeValueForTyTy, stuck, pure, Except.pure] at h <;> (subst h; exact hvf)
  | .chan _ _, v, v', hvf, h => by
      cases v <;> simp [normalizeValueForTyTy, stuck, pure, Except.pure] at h
      · subst h; simp [ValueFresh]
      · subst h; exact hvf
  | .sync kind, v, v', _, h => by
      cases v <;> simp [normalizeValueForTyTy, stuck, pure, Except.pure] at h
      split at h
      · simp at h; subst h; simp [ValueFresh]
      · simp at h
  | .defined i, v, v', hvf, h => hat i v v' hvf h
  | .unsupported _, v, v', _, h => by
      simp [normalizeValueForTyTy, unsupported] at h
  | .bool, v, v', hvf, h => by
      cases v <;> simp [normalizeValueForTyTy, stuck, pure, Except.pure] at h
      subst h; exact hvf
  | .string, v, v', hvf, h => by
      cases v <;> simp [normalizeValueForTyTy, stuck, pure, Except.pure] at h
      subst h; exact hvf
  | .slice _, v, v', hvf, h => by
      cases v <;> simp [normalizeValueForTyTy, stuck, pure, Except.pure] at h
      · subst h; simp [ValueFresh]
      · subst h; exact hvf
  | .map _ _, v, v', hvf, h => by
      cases v <;> simp [normalizeValueForTyTy, stuck, pure, Except.pure] at h
      · subst h; simp [ValueFresh]
      · subst h; exact hvf
  | .pointer _, v, v', hvf, h => by
      cases v <;> simp [normalizeValueForTyTy, stuck, pure, Except.pure] at h <;> (subst h; exact hvf)

theorem normalizeValueForTyAt_fresh {baseSize : Nat} (types : TypeEnv) :
    ∀ bound i v v', ValueFresh baseSize v → normalizeValueForTyAt types bound i v = .ok v' → ValueFresh baseSize v' := by
  intro bound
  induction bound with
  | zero =>
      intro i v v' _ h
      simp [normalizeValueForTyAt, typeIndexExhausted] at h
  | succ b ih =>
      intro i v v' hvf h
      unfold normalizeValueForTyAt at h
      cases hget : types[i]? with
      | none => simp [hget, unsupported] at h
      | some entry =>
          rcases entry with ⟨name, decl⟩
          cases decl with
          | struct fields =>
              simp only [hget] at h
              cases v with
              | struct actualType vals =>
                  dsimp only [normalizeStructValueWith] at h
                  by_cases hneq : (actualType != name) = true
                  · simp only [hneq, ↓reduceIte] at h
                    by_cases hemp : emptyStructAssignable actualType name fields vals = true
                    · simp only [hemp, ↓reduceIte, pure, Except.pure, Except.ok.injEq] at h
                      subst h; simp [ValueFresh]
                    · simp [hemp, stuck, bind, Except.bind] at h
                  · simp only [hneq, Bool.false_eq_true, ↓reduceIte, bind, Except.bind] at h
                    by_cases hsz : (vals.size != fields.size) = true
                    · simp [hsz, stuck] at h
                    · simp only [hsz, Bool.false_eq_true, ↓reduceIte] at h
                      cases hnf : normalizeFieldsWith (normalizeValueForTyTy (normalizeValueForTyAt types b)) fields.toList vals.toList with
                      | error e => simp [hnf, Functor.map, Except.map] at h
                      | ok out =>
                          simp only [hnf, Functor.map, Except.map, Except.ok.injEq] at h
                          subst h
                          simp only [ValueFresh] at hvf ⊢
                          exact normalizeFieldsWith_fresh (normalizeValueForTyTy_fresh ih) fields.toList vals.toList out hvf hnf
              | _ => simp [normalizeStructValueWith, stuck] at h
          | defined target =>
              simp only [hget] at h
              exact normalizeValueForTyTy_fresh ih target v v' hvf h
          | opaqueDecl _ => simp [hget, unsupported] at h
          | interfaceDef _ => simp [hget, unsupported] at h

theorem normalizeValueForTy_fresh {baseSize : Nat} (ctx : ProgramCtx) (ty : Ty) (v v' : GoValue)
    (hvf : ValueFresh baseSize v) (h : normalizeValueForTy ctx ty v = .ok v') :
    ValueFresh baseSize v' := by
  unfold normalizeValueForTy at h
  cases hn : normalizeValueForTyTy (normalizeValueForTyAt ctx.types ctx.types.size) ty v with
  | error e => simp [hn, bind, Except.bind] at h
  | ok w =>
      simp only [hn, bind, Except.bind] at h
      unfold boxesGuard at h
      split at h
      · simp at h; subst h
        exact normalizeValueForTyTy_fresh (normalizeValueForTyAt_fresh ctx.types ctx.types.size) ty v w hvf hn
      · simp [stuck] at h

theorem derefRetag_fresh {baseSize : Nat} (ctx : ProgramCtx) (ty : Ty) (v : GoValue)
    (hvf : ValueFresh baseSize v) : ValueFresh baseSize (derefRetag ctx ty v) := by
  unfold derefRetag
  split
  · rename_i name _ _
    unfold retagStruct
    cases v with
    | struct actual fields =>
        dsimp only
        split
        · simpa [ValueFresh] using hvf
        · exact hvf
    | _ => exact hvf
  · exact hvf

theorem structFields_lookup_mem {fields : Array (String × GoValue)} {fn : String} {fv : GoValue}
    (h : StructFields.lookup fields fn = some fv) :
    ∃ p ∈ fields.toList, p.2 = fv := by
  dsimp only [StructFields.lookup] at h
  rw [← Array.foldl_toList] at h
  suffices ∀ (xs : List (String × GoValue)) (acc : Option GoValue),
      xs.foldl (fun found (name, value) =>
        match found with
        | some value => some value
        | none => if name == fn then some value else none) acc = some fv →
      (acc = some fv ∨ ∃ p ∈ xs, p.2 = fv) by
    rcases this fields.toList none h with h0 | hm
    · cases h0
    · exact hm
  intro xs
  induction xs with
  | nil => intro acc hf; exact Or.inl hf
  | cons p rest ih =>
      intro acc hf
      rcases p with ⟨name, val⟩
      simp only [List.foldl_cons] at hf
      cases acc with
      | some g =>
          rcases ih (some g) hf with h0 | ⟨q, hq, hqv⟩
          · exact Or.inl h0
          · exact Or.inr ⟨q, List.mem_cons_of_mem _ hq, hqv⟩
      | none =>
          by_cases heq : (name == fn) = true
          · simp only [heq, ↓reduceIte] at hf
            rcases ih (some val) hf with h0 | ⟨q, hq, hqv⟩
            · cases h0; exact Or.inr ⟨(name, fv), List.mem_cons_self .., rfl⟩
            · exact Or.inr ⟨q, List.mem_cons_of_mem _ hq, hqv⟩
          · simp only [heq, Bool.false_eq_true, ↓reduceIte] at hf
            rcases ih none hf with h0 | ⟨q, hq, hqv⟩
            · cases h0
            · exact Or.inr ⟨q, List.mem_cons_of_mem _ hq, hqv⟩

theorem loadLoc_fresh {baseSize : Nat} (ctx : ProgramCtx) (s : Store)
    (hcl : FreshRegionClosed baseSize s.heap) :
    ∀ loc v, LocFresh baseSize loc → loadLoc ctx s loc = .ok v → ValueFresh baseSize v := by
  intro loc
  induction loc with
  | base a =>
      intro v hloc h
      unfold loadLoc at h
      cases hlu : Heap.lookup s.heap (.base a) with
      | none => simp [hlu, stuck] at h
      | some cell =>
          simp only [hlu] at h
          cases cell with
          | value ty val =>
              simp at h; subst h
              have hget : s.heap[a.id]? = some (.value ty val) := by simpa [Heap.lookup] using hlu
              exact hcl a.id hloc (by simp) (.value ty val) hget
          | mapPayload _ _ | chanPayload _ _ _ | dead => simp [stuck] at h
  | field base tid fn ih =>
      intro v hloc h
      unfold loadLoc at h
      cases hl : loadLoc ctx s base with
      | error e => simp [hl, bind, Except.bind] at h
      | ok bv =>
          simp only [hl, bind, Except.bind] at h
          have hbFresh := ih bv hloc hl
          cases bv with
          | struct actual fields =>
              dsimp only at h
              split at h
              · simp [stuck] at h
              · cases hfl : StructFields.lookup fields fn with
                | none => simp [hfl, stuck] at h
                | some fv =>
                    simp only [hfl, pure, Except.pure, Except.ok.injEq] at h
                    subst h
                    rcases structFields_lookup_mem hfl with ⟨p, hpMem, hpEq⟩
                    subst hpEq
                    simp only [ValueFresh] at hbFresh
                    exact hbFresh p hpMem
          | _ => simp [stuck] at h
  | index base idx ih =>
      intro v hloc h
      unfold loadLoc at h
      cases hl : loadLoc ctx s base with
      | error e => simp [hl, bind, Except.bind] at h
      | ok bv =>
          simp only [hl, bind, Except.bind] at h
          have hbFresh := ih bv hloc hl
          cases bv with
          | array vals =>
              unfold arrayGet at h
              cases hai : arrayIndexNat vals idx with
              | error e => simp [hai, bind, Except.bind] at h
              | ok k =>
                  simp only [hai, bind, Except.bind] at h
                  cases hget : vals[k]? with
                  | none =>
                      simp only [hget] at h
                      unfold indexOutOfRangePanic at h
                      split at h <;> simp [GoCore.panic] at h
                  | some val =>
                      simp only [hget, pure, Except.pure, Except.ok.injEq] at h
                      subst h
                      have hmem := Array.getElem?_eq_some_iff.mp hget
                      rcases hmem with ⟨hlt, rfl⟩
                      simp only [ValueFresh] at hbFresh
                      exact hbFresh vals[k] (Array.mem_toList_iff.mpr (Array.getElem_mem hlt))
          | _ => simp [stuck] at h

theorem arrayModifyM_fresh {α : Type}
    {P : α → Prop} {xs out : Array α} {k : Nat} {f : α → Except Stop α}
    (hall : ∀ x ∈ xs.toList, P x)
    (hf : ∀ x x', P x → f x = .ok x' → P x')
    (h : xs.modifyM k f = .ok out) :
    ∀ x ∈ out.toList, P x := by
  unfold Array.modifyM at h
  split at h
  · rename_i hlt
    cases hfx : f xs[k] with
    | error e => simp [hfx, bind, Except.bind] at h
    | ok x' =>
        simp only [hfx, bind, Except.bind, pure, Except.pure, Except.ok.injEq] at h
        subst h
        intro y hy
        have hmem : y ∈ (xs.set k x' hlt).toList := hy
        rw [Array.mem_toList_iff] at hmem
        rcases Array.mem_iff_getElem.mp hmem with ⟨i, hi, rfl⟩
        by_cases heq : i = k
        · subst heq
          simp only [Array.getElem_set_self]
          exact hf xs[i] x' (hall xs[i] (Array.mem_toList_iff.mpr (Array.getElem_mem hlt))) hfx
        · have hi' : i < xs.size := by simpa using hi
          rw [Array.getElem_set_ne hlt hi' (Ne.symm heq)]
          exact hall xs[i] (Array.mem_toList_iff.mpr (Array.getElem_mem hi'))
  · simp [pure, Except.pure] at h; subst h; exact hall

private theorem except_bind_ok {ε α β : Type} (a : α) (f : α → Except ε β) :
    (Except.ok a >>= f) = f a := rfl

theorem writeAt_fresh {baseSize : Nat} (ctx : ProgramCtx) :
    ∀ path b ty root v out,
      ValueFresh baseSize root →
      ValueFresh baseSize v →
      writeAt ctx b ty root path v = .ok out →
      ValueFresh baseSize out := by
  intro path
  induction path with
  | nil =>
      intro b ty root v out _ hvf h
      unfold writeAt at h
      cases hn : normalizeValueForTyTy (normalizeValueForTyAt ctx.types b) ty v with
      | error e => simp [hn, bind, Except.bind] at h
      | ok w =>
          simp only [hn, bind, Except.bind] at h
          unfold boxesGuard at h
          split at h
          · simp [pure, Except.pure] at h; subst h
            exact normalizeValueForTyTy_fresh (normalizeValueForTyAt_fresh ctx.types b) ty v w hvf hn
          · simp [stuck] at h
  | cons step rest ih =>
      intro b ty root v out hroot hvf h
      cases step with
      | field tid fn =>
          cases root with
          | struct actual fields =>
              unfold writeAt at h
              by_cases hbad : (actual != tid && !structTagCompatible ctx actual tid) = true
              · simp [hbad, stuck, bind, Except.bind] at h
              · simp only [hbad, Bool.false_eq_true, ↓reduceIte] at h
                cases hfi : fieldIdx? fields fn with
                | none => simp [hfi, stuck] at h
                | some k =>
                    simp only [hfi] at h
                    cases hsd : Ty.stepDown ctx.types b ty (.field tid fn) with
                    | error e => simp [hsd, bind, Except.bind] at h
                    | ok pair =>
                        rcases pair with ⟨fty, b'⟩
                        simp only [hsd, bind, Except.bind, pure, Except.pure] at h
                        split at h
                        · cases h
                        · rename_i fields' hm
                          simp only [Except.ok.injEq] at h
                          subst h
                          simp only [ValueFresh] at hroot ⊢
                          refine arrayModifyM_fresh (P := fun p => ValueFresh baseSize p.2) hroot ?_ hm
                          intro p p' hp hfp
                          cases hw : writeAt ctx b' fty p.2 rest v with
                          | error e => simp [hw] at hfp
                          | ok pv' =>
                              simp only [hw, Except.ok.injEq] at hfp
                              subst hfp
                              exact ih b' fty p.2 v pv' hp hvf hw
          | _ =>
              unfold writeAt at h
              split at h <;> simp [stuck] at h
      | index idx =>
          cases root with
          | array vals =>
              unfold writeAt at h
              cases hai : arrayIndexNatFormed vals idx with
              | error e => simp [hai, bind, Except.bind] at h
              | ok k =>
                  simp only [hai] at h
                  rw [except_bind_ok] at h
                  cases hsd : Ty.stepDown ctx.types b ty (.index idx) with
                  | error e => simp [hsd, bind, Except.bind] at h
                  | ok pair =>
                      rcases pair with ⟨ety, b'⟩
                      simp only [hsd] at h
                      rw [except_bind_ok] at h
                      cases hm : vals.modifyM k (fun old => writeAt ctx b' ety old rest v) with
                      | error e => simp [hm, bind, Except.bind] at h
                      | ok vals' =>
                          simp only [hm, bind, Except.bind, pure, Except.pure, Except.ok.injEq] at h
                          subst h
                          simp only [ValueFresh] at hroot ⊢
                          exact arrayModifyM_fresh hroot (fun old old' hold hwo => ih b' ety old v old' hold hvf hwo) hm
          | _ =>
              unfold writeAt at h
              split at h <;> simp [stuck] at h

theorem storeLoc_fresh_extends {baseSize : Nat} (ctx : ProgramCtx) (s s' : Store)
    (l : Loc) (v : GoValue)
    (hloc : LocFresh baseSize l)
    (hcl : FreshRegionClosed baseSize s.heap)
    (hvf : ValueFresh baseSize v)
    (h : storeLoc ctx s l v = .ok s') :
    HeapExtends baseSize s.heap s'.heap ∧ FreshRegionClosed baseSize s'.heap := by
  unfold storeLoc at h
  dsimp only at h
  have ha : baseSize ≤ (Loc.rootPath l).1.id := by
    rw [← locBaseAddr_eq_rootPath_fst]
    exact hloc
  have hext := updateCell_fresh_extends ha h
  refine ⟨hext, ?_⟩
  unfold Store.updateCell at h
  split at h
  · rename_i hlt
    cases hcell : s.heap[(Loc.rootPath l).1.id] with
    | value ty root =>
        simp only [hcell] at h
        cases hw : writeAt ctx ctx.types.size ty root (Loc.rootPath l).2 v with
        | error e => simp [hw, Functor.map, Except.map, bind, Except.bind] at h
        | ok root' =>
            simp only [hw, Functor.map, Except.map, bind, Except.bind, pure, Except.pure, Except.ok.injEq] at h
            subst h
            have hrootFresh : ValueFresh baseSize root := by
              have hget : s.heap[(Loc.rootPath l).1.id]? = some (.value ty root) := by
                rw [Array.getElem?_eq_getElem hlt, hcell]
              exact hcl _ ha (by simp) (.value ty root) hget
            have hroot'Fresh : ValueFresh baseSize root' :=
              writeAt_fresh ctx _ _ _ _ _ _ hrootFresh hvf hw
            intro i hi _ cell' hget'
            by_cases heq : (Loc.rootPath l).1.id = i
            · subst heq
              simp [hlt] at hget'
              cases hget'
              exact hroot'Fresh
            · simp [heq] at hget'
              exact hcl i hi (by simp) cell' hget'
    | mapPayload _ _ | chanPayload _ _ _ | dead =>
        simp only [hcell] at h
        split at h <;> simp [stuck, bind, Except.bind] at h
  · simp at h

theorem Store.alloc_fresh_extends {baseSize : Nat} (ctx : ProgramCtx) (s s' : Store)
    (v : GoValue) (ty : Ty) (loc : Loc)
    (hsize : baseSize ≤ s.heap.size)
    (hcl : FreshRegionClosed baseSize s.heap)
    (hvf : ValueFresh baseSize v)
    (h : Store.alloc ctx s v ty = .ok (loc, s')) :
    HeapExtends baseSize s.heap s'.heap ∧
    FreshRegionClosed baseSize s'.heap ∧
    LocFresh baseSize loc := by
  unfold Store.alloc at h
  cases hn : normalizeValueForTy ctx ty v with
  | error e => simp [hn, bind, Except.bind] at h
  | ok w =>
      simp only [hn, bind, Except.bind, pure, Except.pure, Except.ok.injEq] at h
      have hwFresh := normalizeValueForTy_fresh ctx ty v w hvf hn
      have ha := allocCell_extends (cell := .value ty w) hsize
      rcases h with ⟨rfl, rfl⟩
      refine ⟨ha.1, ?_, ha.2⟩
      intro i hi _ cell hget
      by_cases hlt : i < s.heap.size
      · rw [Array.getElem?_push_lt hlt, ← Array.getElem?_eq_getElem hlt] at hget
        exact hcl i hi (by simp) cell hget
      · have hle : i < s.heap.size + 1 := by
          have := (Array.getElem?_eq_some_iff.mp hget).1
          simpa using this
        have heq : i = s.heap.size := by omega
        subst heq
        rw [Array.getElem?_push_size] at hget
        cases hget
        exact hwFresh

theorem allocDecls_fresh_extends {baseSize : Nat} (ctx : ProgramCtx)
    (decls : List Param) :
    ∀ {env env' : LocalEnv} {s s' : Store},
      baseSize ≤ s.heap.size →
      EnvFresh baseSize env →
      FreshRegionClosed baseSize s.heap →
      allocDecls ctx env s decls = .ok (env', s') →
      HeapExtends baseSize s.heap s'.heap ∧
      EnvFresh baseSize env' ∧
      FreshRegionClosed baseSize s'.heap := by
  induction decls with
  | nil =>
      intro env env' s s' _ henv hcl h
      simp [allocDecls] at h
      rcases h with ⟨rfl, rfl⟩
      exact ⟨HeapExtends.refl _ _, henv, hcl⟩
  | cons p rest ih =>
      intro env env' s s' hsize henv hcl h
      unfold allocDecls at h
      cases hd : defaultValue ctx p.typ with
      | error e => simp [hd, bind, Except.bind] at h
      | ok zv =>
          simp only [hd, bind, Except.bind] at h
          cases ha : Store.alloc ctx s zv p.typ with
          | error e => simp [ha] at h
          | ok pair =>
              rcases pair with ⟨loc, s1⟩
              simp only [ha] at h
              have r1 := Store.alloc_fresh_extends ctx s s1 zv p.typ loc hsize hcl
                (defaultValue_fresh ctx p.typ zv hd) ha
              have r2 := ih (Nat.le_trans hsize r1.1.size_le) (henv.declare r1.2.2) r1.2.1 h
              exact ⟨r1.1.trans r2.1, r2.2.1, r2.2.2⟩

theorem bindParams_fresh_extends {baseSize : Nat} (ctx : ProgramCtx)
    (ps : List Param) :
    ∀ {vs : List GoValue} {env env' : LocalEnv} {s s' : Store},
      baseSize ≤ s.heap.size →
      EnvFresh baseSize env →
      FreshRegionClosed baseSize s.heap →
      (∀ v ∈ vs, ValueFresh baseSize v) →
      bindParams ctx env s ps vs = .ok (env', s') →
      HeapExtends baseSize s.heap s'.heap ∧
      EnvFresh baseSize env' ∧
      FreshRegionClosed baseSize s'.heap := by
  induction ps with
  | nil =>
      intro vs env env' s s' _ henv hcl _ h
      cases vs with
      | nil =>
          simp [bindParams] at h
          rcases h with ⟨rfl, rfl⟩
          exact ⟨HeapExtends.refl _ _, henv, hcl⟩
      | cons _ _ => simp [bindParams, stuck] at h
  | cons p rest ih =>
      intro vs env env' s s' hsize henv hcl hvs h
      cases vs with
      | nil => simp [bindParams, stuck] at h
      | cons v vrest =>
          unfold bindParams at h
          cases hn : normalizeValueForTy ctx p.typ v with
          | error e => simp [hn, bind, Except.bind] at h
          | ok v' =>
              simp only [hn, bind, Except.bind] at h
              cases ha : Store.alloc ctx s v' p.typ with
              | error e => simp [ha] at h
              | ok pair =>
                  rcases pair with ⟨loc, s1⟩
                  simp only [ha] at h
                  have hv' := normalizeValueForTy_fresh ctx p.typ v v' (hvs v (List.mem_cons_self ..)) hn
                  have r1 := Store.alloc_fresh_extends ctx s s1 v' p.typ loc hsize hcl hv' ha
                  have r2 := ih (Nat.le_trans hsize r1.1.size_le) (henv.declare r1.2.2) r1.2.1
                    (fun x hx => hvs x (List.mem_cons_of_mem _ hx)) h
                  exact ⟨r1.1.trans r2.1, r2.2.1, r2.2.2⟩

theorem pinResultLocs_fresh {baseSize : Nat} {env : LocalEnv} {ps : List Param} {locs : List Loc}
    (henv : EnvFresh baseSize env)
    (h : pinResultLocs env ps = .ok locs) :
    ∀ l ∈ locs, LocFresh baseSize l := by
  induction ps generalizing locs with
  | nil =>
      simp [pinResultLocs] at h
      subst h
      intro _ hc; cases hc
  | cons p rest ih =>
      unfold pinResultLocs at h
      cases hl : env.lookup p.id with
      | none => simp [hl, stuck] at h
      | some loc =>
          simp only [hl, bind, Except.bind] at h
          cases hrest : pinResultLocs env rest with
          | error e => simp [hrest] at h
          | ok rlocs =>
              simp only [hrest, pure, Except.pure, Except.ok.injEq] at h
              subst h
              intro l hlMem
              rcases List.mem_cons.mp hlMem with rfl | htail
              · exact henv.lookup hl
              · exact ih hrest l htail

theorem loadResults_fresh {baseSize : Nat} (ctx : ProgramCtx) (s : Store)
    (hcl : FreshRegionClosed baseSize s.heap) :
    ∀ locs vs tr, (∀ l ∈ locs, LocFresh baseSize l) →
      loadResults ctx s locs = .ok (vs, tr) →
      ∀ v ∈ vs, ValueFresh baseSize v := by
  intro locs
  induction locs with
  | nil =>
      intro vs tr _ h
      simp [loadResults] at h
      rcases h with ⟨rfl, _⟩
      intro _ hc; cases hc
  | cons l rest ih =>
      intro vs tr hall h
      unfold loadResults at h
      cases hl : Mem.loadBinding ctx s l with
      | error e => simp [hl, bind, Except.bind] at h
      | ok p1 =>
          rcases p1 with ⟨v, tr1⟩
          simp only [hl, bind, Except.bind] at h
          cases hrest : loadResults ctx s rest with
          | error e => simp [hrest] at h
          | ok p2 =>
              rcases p2 with ⟨vrest, tr2⟩
              simp only [hrest, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at h
              rcases h with ⟨rfl, _⟩
              intro x hx
              rcases List.mem_cons.mp hx with rfl | htail
              · unfold Mem.loadBinding at hl
                cases hr : loadRoot ctx s l with
                | error e => simp [hr, bind, Except.bind] at hl
                | ok v0 =>
                    simp only [hr, bind, Except.bind, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hl
                    rcases hl with ⟨hvEq, _⟩
                    rw [← hvEq]
                    cases l with
                    | base a => exact loadLoc_fresh ctx s hcl (.base a) v0 (hall _ (List.mem_cons_self ..)) hr
                    | field _ _ _ | index _ _ => simp [loadRoot] at hr
              · exact ih vrest tr2 (fun y hy => hall y (List.mem_cons_of_mem _ hy)) hrest x htail

theorem Mem.store_fresh_extends {baseSize : Nat} (ctx : ProgramCtx) (s s' : Store)
    (l : Loc) (v : GoValue) (tr : AccessTrace)
    (hloc : LocFresh baseSize l)
    (hcl : FreshRegionClosed baseSize s.heap)
    (hvf : ValueFresh baseSize v)
    (h : Mem.store ctx s l v = .ok (s', tr)) :
    HeapExtends baseSize s.heap s'.heap ∧ FreshRegionClosed baseSize s'.heap := by
  unfold Mem.store at h
  cases hs : storeLoc ctx s l v with
  | error e => simp [hs, bind, Except.bind] at h
  | ok s1 =>
      simp only [hs, bind, Except.bind, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at h
      rcases h with ⟨hsEq, _⟩
      rw [← hsEq]
      exact storeLoc_fresh_extends ctx s s1 l v hloc hcl hvf hs

theorem cellRetag_fresh {baseSize : Nat} (ctx : ProgramCtx) (s : Store)
    (l : Loc) (v v' : GoValue)
    (hvf : ValueFresh baseSize v)
    (h : cellRetag? ctx s l v = some v') :
    ValueFresh baseSize v' := by
  unfold cellRetag? at h
  cases v with
  | struct actual fields =>
      cases hty : cellLeafTy ctx s l with
      | none => simp [hty] at h
      | some ty =>
          simp only [hty] at h
          cases hr : ctx.types.resolve ctx.types.size ty with
          | error e => simp [hr] at h
          | ok res =>
              simp only [hr] at h
              cases res with
              | struct name _ =>
                  dsimp only at h
                  split at h
                  · simp only [Option.some.injEq] at h
                    subst h
                    simpa [ValueFresh] using hvf
                  · simp at h
              | _ => simp at h
  | _ => simp at h

theorem Mem.storeThrough_fresh_extends {baseSize : Nat} (ctx : ProgramCtx) (s s' : Store)
    (l : Loc) (v : GoValue) (tr : AccessTrace)
    (hloc : LocFresh baseSize l)
    (hcl : FreshRegionClosed baseSize s.heap)
    (hvf : ValueFresh baseSize v)
    (h : Mem.storeThrough ctx s l v = .ok (s', tr)) :
    HeapExtends baseSize s.heap s'.heap ∧ FreshRegionClosed baseSize s'.heap := by
  unfold Mem.storeThrough at h
  cases hs : Mem.store ctx s l v with
  | ok pair =>
      simp only [hs, Except.ok.injEq] at h
      subst h
      exact Mem.store_fresh_extends ctx s s' l v tr hloc hcl hvf hs
  | error e =>
      simp only [hs] at h
      cases hre : cellRetag? ctx s l v with
      | none => simp [hre] at h
      | some v' =>
          simp only [hre] at h
          have hv' := cellRetag_fresh ctx s l v v' hvf hre
          exact Mem.store_fresh_extends ctx s s' l v' tr hloc hcl hv' h

theorem sliceIndexLoc_fresh {baseSize : Nat} (sv : SliceValue) (iv : Int) (loc : Loc)
    (hsv : ValueFresh baseSize (.slice sv))
    (h : sliceIndexLoc sv iv = .ok loc) :
    LocFresh baseSize loc := by
  unfold sliceIndexLoc at h
  cases hv : validateSlice sv with
  | error e => simp [hv, bind, Except.bind] at h
  | ok u =>
      simp only [hv, bind, Except.bind] at h
      by_cases hneg : iv < 0
      · simp only [hneg, ↓reduceIte, indexOutOfRangePanic, GoCore.panic, throw, throwThe, MonadExceptOf.throw] at h
        cases h
      · simp only [hneg, ↓reduceIte, pure, Except.pure] at h
        by_cases hlt : iv.toNat < sv.len
        · simp only [hlt, ↓reduceIte] at h
          cases hsb : sv.base with
          | none => simp [hsb, stuck] at h
          | some sl =>
              simp only [hsb, Except.ok.injEq] at h
              subst h
              simp only [ValueFresh] at hsv
              exact hsv sl hsb
        · simp only [hlt, ↓reduceIte] at h
          unfold indexOutOfRangePanic at h
          split at h <;> simp [GoCore.panic] at h

theorem indexTargetLoc_fresh {baseSize : Nat} (ctx : ProgramCtx) (s : Store)
    (hcl : FreshRegionClosed baseSize s.heap)
    (base idx : GoValue) (loc : Loc)
    (hb : ValueFresh baseSize base)
    (h : indexTargetLoc ctx s base idx = .ok loc) :
    LocFresh baseSize loc := by
  unfold indexTargetLoc at h
  cases hi : valueAsInt idx with
  | error e => simp [hi, bind, Except.bind] at h
  | ok iv =>
      simp only [hi, bind, Except.bind] at h
      cases base with
      | addr bl =>
          dsimp only at h
          have hbl : LocFresh baseSize bl := by simpa [ValueFresh, LocFresh] using hb
          cases hl : loadLoc ctx s bl with
          | error e => simp [hl] at h
          | ok loaded =>
              simp only [hl] at h
              have hldF := loadLoc_fresh ctx s hcl bl loaded hbl hl
              cases loaded with
              | array vals =>
                  dsimp only at h
                  cases hai : arrayIndexNat vals iv with
                  | error e => simp [hai] at h
                  | ok k =>
                      simp only [hai, pure, Except.pure, Except.ok.injEq] at h
                      subst h
                      exact hbl
              | slice sv =>
                  exact sliceIndexLoc_fresh sv iv loc hldF h
              | _ => simp [stuck] at h
      | slice sv =>
          exact sliceIndexLoc_fresh sv iv loc hb h
      | _ => simp [GoCore.panic, stuck] at h

theorem resolveChain_fresh {baseSize : Nat} (ctx : ProgramCtx) (s : Store)
    (hcl : FreshRegionClosed baseSize s.heap) :
    ∀ steps cur idxs out,
      ValueFresh baseSize cur →
      resolveChain ctx s cur steps idxs = .ok out →
      ValueFresh baseSize out := by
  intro steps
  induction steps with
  | nil =>
      intro cur idxs out hcur h
      cases idxs with
      | nil => simp [resolveChain] at h; subst h; exact hcur
      | cons _ _ => simp [resolveChain, stuck] at h
  | cons st rest ih =>
      intro cur idxs out hcur h
      cases st with
      | index =>
          cases idxs with
          | nil => simp [resolveChain, stuck] at h
          | cons i irest =>
              unfold resolveChain at h
              cases hit : indexTargetLoc ctx s cur i with
              | error e => simp [hit, bind, Except.bind] at h
              | ok loc =>
                  simp only [hit, bind, Except.bind] at h
                  have hloc := indexTargetLoc_fresh ctx s hcl cur i loc hcur hit
                  exact ih (.addr loc) irest out (by simpa [ValueFresh, LocFresh] using hloc) h
      | field tid fn =>
          unfold resolveChain at h
          cases hvl : valueAsLoc cur with
          | error e => simp [hvl, bind, Except.bind] at h
          | ok loc =>
              simp only [hvl, bind, Except.bind] at h
              have hloc : LocFresh baseSize loc := by
                cases cur <;> simp [valueAsLoc, GoCore.panic, stuck] at hvl
                subst hvl; simpa [ValueFresh, LocFresh] using hcur
              exact ih (.addr (.field loc tid fn)) idxs out (by simpa [ValueFresh, LocFresh, Footprint.locBaseAddr] using hloc) h

theorem storeTarget_chain_fresh_extends {baseSize : Nat} (ctx : ProgramCtx) (s s' : Store)
    (anchor : GoValue) (idxs : List GoValue) (steps : List TargetStep)
    (val : GoValue) (tr : AccessTrace)
    (hanc : ValueFresh baseSize anchor)
    (hval : ValueFresh baseSize val)
    (hcl : FreshRegionClosed baseSize s.heap)
    (hplan : storeTarget.plan ctx s (.chain anchor idxs steps) val = .ok c)
    (hrun : c s = .ok (s', tr)) :
    HeapExtends baseSize s.heap s'.heap ∧ FreshRegionClosed baseSize s'.heap := by
  unfold storeTarget.plan at hplan
  cases hrc : resolveChain ctx s anchor steps idxs with
  | error e => simp [hrc, bind, Except.bind] at hplan
  | ok res =>
      simp only [hrc, bind, Except.bind] at hplan
      cases hvl : valueAsLoc res with
      | error e => simp [hvl] at hplan
      | ok loc =>
          simp only [hvl, pure, Except.pure, Except.ok.injEq] at hplan
          subst hplan
          have hresF := resolveChain_fresh ctx s hcl steps anchor idxs res hanc hrc
          have hloc : LocFresh baseSize loc := by
            cases res <;> simp [valueAsLoc, GoCore.panic, stuck] at hvl
            subst hvl; simpa [ValueFresh, LocFresh] using hresF
          exact Mem.storeThrough_fresh_extends ctx s s' loc val tr hloc hcl hval hrun

/-! ## Global-Free Sequential GoCore Fragment Definitions -/

/-- Structural predicate over `GoCore.Expr` for the global-free sequential fragment
(no `Expr.global`, no allocating/choice-consuming conversions, no `recoverCall`,
no `mapGet`/`slice`). -/
inductive IsSeqExpr : GoCore.Expr → Prop where
  | var (id : VarId) : IsSeqExpr (.var id)
  | nil (ty : Option Ty) : IsSeqExpr (.nil ty)
  | intLit (v : Int) (k : IntKind) : IsSeqExpr (.intLit v k)
  | boolLit (b : Bool) : IsSeqExpr (.boolLit b)
  | stringLit (s : GoString) : IsSeqExpr (.stringLit s)
  | ref (id : VarId) : IsSeqExpr (.ref id)
  | defaultValue (ty : Ty) : IsSeqExpr (.defaultValue ty)
  | add {l r} : IsSeqExpr l → IsSeqExpr r → IsSeqExpr (.add l r)
  | sub {l r} : IsSeqExpr l → IsSeqExpr r → IsSeqExpr (.sub l r)
  | mul {l r} : IsSeqExpr l → IsSeqExpr r → IsSeqExpr (.mul l r)
  | div {l r} : IsSeqExpr l → IsSeqExpr r → IsSeqExpr (.div l r)
  | mod {l r} : IsSeqExpr l → IsSeqExpr r → IsSeqExpr (.mod l r)
  | neg {e} : IsSeqExpr e → IsSeqExpr (.neg e)
  | not {e} : IsSeqExpr e → IsSeqExpr (.not e)
  | eqCmp {ty l r} : IsSeqExpr l → IsSeqExpr r → IsSeqExpr (.eqCmp ty l r)
  | neqCmp {ty l r} : IsSeqExpr l → IsSeqExpr r → IsSeqExpr (.neqCmp ty l r)
  | atMostCmp {l r} : IsSeqExpr l → IsSeqExpr r → IsSeqExpr (.atMostCmp l r)
  | atLeastCmp {l r} : IsSeqExpr l → IsSeqExpr r → IsSeqExpr (.atLeastCmp l r)
  | lessCmp {l r} : IsSeqExpr l → IsSeqExpr r → IsSeqExpr (.lessCmp l r)
  | greaterCmp {l r} : IsSeqExpr l → IsSeqExpr r → IsSeqExpr (.greaterCmp l r)
  | and {l r} : IsSeqExpr l → IsSeqExpr r → IsSeqExpr (.and l r)
  | or {l r} : IsSeqExpr l → IsSeqExpr r → IsSeqExpr (.or l r)
  | deref {e ty} : IsSeqExpr e → IsSeqExpr (.deref e ty)
  | addrOfDeref {e} : IsSeqExpr e → IsSeqExpr (.addrOfDeref e)
  | structLit {ty args} : (∀ e ∈ args.toList, IsSeqExpr e) → IsSeqExpr (.structLit ty args)
  | fieldGet {e tid fn} : IsSeqExpr e → IsSeqExpr (.fieldGet e tid fn)
  | fieldAddr {e tid fn} : IsSeqExpr e → IsSeqExpr (.fieldAddr e tid fn)
  | toInterface {tgt dyn e} : IsSeqExpr e → IsSeqExpr (.toInterface tgt dyn e)

/-- Strict operators produced by `strictPlan` on `IsSeqExpr`. Every one leaves
the store unchanged and preserves `ValueFresh baseSize`. -/
def IsSeqStrictOp : StrictOp → Prop
  | .add | .sub | .mul | .div | .mod | .neg | .not
  | .eqCmp _ | .neqCmp _ | .atMostCmp | .atLeastCmp | .lessCmp | .greaterCmp
  | .deref _ | .addrOfDeref | .structLit _ | .fieldGet _ _ | .fieldAddr _ _
  | .toInterface _ _ | .defaultValueOf _ | .nilLit _ => True
  | _ => False

inductive IsSeqAssignee : Assignee → Prop where
  | var (id : VarId) : IsSeqAssignee (.var id)
  | addr {e} : IsSeqExpr e → IsSeqAssignee (.addr e)

inductive IsSeqStmt : Stmt → Prop where
  | seqn {ss} : (∀ s ∈ ss.toList, IsSeqStmt s) → IsSeqStmt (.seqn ss)
  | block {decls ss} : (∀ s ∈ ss.toList, IsSeqStmt s) → IsSeqStmt (.block decls ss)
  | breakable {b} : IsSeqStmt b → IsSeqStmt (.breakable b)
  | labeled {name b} : IsSeqStmt b → IsSeqStmt (.labeled name b)
  | assign {l r} : IsSeqAssignee l → IsSeqExpr r → IsSeqStmt (.assign l r)
  | assignMany {ls rs} :
      (∀ l ∈ ls.toList, IsSeqAssignee l) →
      (∀ r ∈ rs.toList, IsSeqExpr r) →
      IsSeqStmt (.assignMany ls rs)
  | allocNew {t v ty} : IsSeqAssignee t → IsSeqExpr v → IsSeqStmt (.allocNew t v ty)
  | call {ts fid args} :
      (∀ t ∈ ts.toList, IsSeqAssignee t) →
      (∀ a ∈ args.toList, IsSeqExpr a) →
      IsSeqStmt (.call ts fid args)
  | ifThenElse {c t e} : IsSeqExpr c → IsSeqStmt t → IsSeqStmt e → IsSeqStmt (.ifThenElse c t e)
  | while {c b} : IsSeqExpr c → IsSeqStmt b → IsSeqStmt (.while c b)
  | returnStmt : IsSeqStmt .returnStmt
  | breakStmt : IsSeqStmt .breakStmt
  | continueStmt : IsSeqStmt .continueStmt
  | breakTo (name : String) : IsSeqStmt (.breakTo name)
  | continueTo (name : String) : IsSeqStmt (.continueTo name)
  | inertLabel (name : String) : IsSeqStmt (.inertLabel name)

/-- A program context in the global-free sequential fragment: no interface
methods or promotions, and every declared function body satisfies `IsSeqStmt`. -/
structure SeqProgram (ctx : ProgramCtx) : Prop where
  noMethods : ctx.methods = #[]
  noPromotions : ctx.promotions = #[]
  funcsSeq : ∀ f ∈ ctx.functions.toList, IsSeqStmt f.body

/-- Target plan well-formedness in the sequential fragment: `.chain` shape only,
with `IsSeqExpr` operands. -/
def IsSeqTargetPlan : TargetShape × List GoCore.Expr → Prop
  | (.chain _, ops) => ∀ e ∈ ops, IsSeqExpr e
  | (.mapElem _ _, _) => False

def IsSeqTargetRef (baseSize : Nat) : TargetRef → Prop
  | .chain anchor idxs _ => ValueFresh baseSize anchor ∧ ∀ i ∈ idxs, ValueFresh baseSize i
  | .mapElem _ _ _ _ => False

theorem targetSpine_seq {e : GoCore.Expr} (he : IsSeqExpr e) :
    ∀ op ∈ (targetSpine e).2, IsSeqExpr op := by
  induction he with
  | fieldAddr he' ih =>
      intro op hop
      simpa [targetSpine] using ih op hop
  | _ =>
      intro op hop
      simp only [targetSpine, List.mem_singleton] at hop
      subst hop
      constructor <;> assumption

theorem targetPlan_seq {a : Assignee} (ha : IsSeqAssignee a) {p}
    (hp : targetPlan a = some p) : IsSeqTargetPlan p := by
  cases ha with
  | var id =>
      simp only [targetPlan, Option.some.injEq] at hp
      subst hp
      intro e he
      simp only [List.mem_singleton] at he
      subst he
      exact IsSeqExpr.ref id
  | addr he =>
      simp only [targetPlan, Option.some.injEq] at hp
      subst hp
      exact targetSpine_seq he

theorem targetsPlan_seq {as : List Assignee} (has : ∀ a ∈ as, IsSeqAssignee a) {ps}
    (hps : targetsPlan as = some ps) : ∀ p ∈ ps, IsSeqTargetPlan p := by
  induction as generalizing ps with
  | nil =>
      simp [targetsPlan] at hps
      subst hps
      intro _ hc; cases hc
  | cons a rest ih =>
      unfold targetsPlan at hps
      simp only [List.mapM_cons] at hps
      cases h1 : targetPlan a with
      | none => simp [h1, bind, Option.bind] at hps
      | some p =>
          simp only [h1, bind, Option.bind] at hps
          cases h2 : rest.mapM targetPlan with
          | none => simp [h2] at hps
          | some prest =>
              simp only [h2, pure, Option.some.injEq] at hps
              subst hps
              intro q hq
              rcases List.mem_cons.mp hq with rfl | htail
              · exact targetPlan_seq (has a (List.mem_cons_self ..)) h1
              · exact ih (fun x hx => has x (List.mem_cons_of_mem _ hx)) h2 q htail

theorem assigneeExpr_seq {a : Assignee} (ha : IsSeqAssignee a) {e}
    (he : assigneeExpr a = some e) : IsSeqExpr e := by
  cases ha with
  | var id =>
      simp [assigneeExpr] at he
      subst he
      exact IsSeqExpr.ref id
  | addr hexpr =>
      simp [assigneeExpr] at he
      subst he
      exact hexpr

theorem strictPlan_seq {e : GoCore.Expr} (he : IsSeqExpr e) {op args}
    (hp : strictPlan e = some (op, args)) :
    IsSeqStrictOp op ∧ ∀ a ∈ args, IsSeqExpr a := by
  cases he with
  | var _ | ref _ | intLit _ _ | boolLit _ | stringLit _ =>
      simp [strictPlan] at hp
  | nil _ | defaultValue _ =>
      simp [strictPlan] at hp
      rcases hp with ⟨rfl, rfl⟩
      exact ⟨trivial, fun _ hc => by cases hc⟩
  | add hl hr | sub hl hr | mul hl hr | div hl hr | mod hl hr
  | eqCmp hl hr | neqCmp hl hr | atMostCmp hl hr | atLeastCmp hl hr
  | lessCmp hl hr | greaterCmp hl hr =>
      simp [strictPlan] at hp
      rcases hp with ⟨rfl, rfl⟩
      refine ⟨trivial, ?_⟩
      intro a ha
      simp only [List.mem_cons, List.not_mem_nil, or_false] at ha
      rcases ha with rfl | rfl <;> assumption
  | and _ _ | or _ _ =>
      simp [strictPlan] at hp
  | neg he' | not he' | deref he' | addrOfDeref he' | fieldGet he' | fieldAddr he' | toInterface he' =>
      simp [strictPlan] at hp
      rcases hp with ⟨rfl, rfl⟩
      refine ⟨trivial, ?_⟩
      intro a ha
      simp only [List.mem_singleton] at ha
      subst ha
      exact he'
  | structLit hargs =>
      simp [strictPlan] at hp
      rcases hp with ⟨rfl, rfl⟩
      exact ⟨trivial, hargs⟩

theorem buildStructFields_fresh {baseSize : Nat} (ctx : ProgramCtx) :
    ∀ defs vals out,
      (∀ v ∈ vals, ValueFresh baseSize v) →
      buildStructFields ctx defs vals = .ok out →
      ∀ p ∈ out.toList, ValueFresh baseSize p.2 := by
  intro defs
  induction defs with
  | nil =>
      intro vals out _ h
      cases vals with
      | nil => simp [buildStructFields] at h; subst h; intro _ hc; cases hc
      | cons _ _ => simp [buildStructFields] at h
  | cons fld rest ih =>
      intro vals out hvals h
      cases vals with
      | nil => simp [buildStructFields] at h
      | cons v vrest =>
          unfold buildStructFields at h
          cases hn : normalizeValueForTy ctx fld.typ v with
          | error e => simp [hn, bind, Except.bind] at h
          | ok v' =>
              simp only [hn, bind, Except.bind] at h
              cases hrest : buildStructFields ctx rest vrest with
              | error e => simp [hrest] at h
              | ok tail =>
                  simp only [hrest, pure, Except.pure, Except.ok.injEq] at h
                  subst h
                  intro p hp
                  simp only [Array.toList_append, List.mem_append, List.mem_singleton] at hp
                  rcases hp with rfl | hmem
                  · exact normalizeValueForTy_fresh ctx fld.typ v v' (hvals v (List.mem_cons_self ..)) hn
                  · exact ih vrest tail (fun x hx => hvals x (List.mem_cons_of_mem _ hx)) hrest p hmem

theorem buildStructValue_fresh {baseSize : Nat} (ctx : ProgramCtx) (ty : Ty)
    (args : Array GoValue) (out : GoValue)
    (hargs : ∀ v ∈ args.toList, ValueFresh baseSize v)
    (h : buildStructValue ctx ty args = .ok out) :
    ValueFresh baseSize out := by
  unfold buildStructValue at h
  cases hr : ctx.types.resolve ctx.types.size ty with
  | error e => simp [hr] at h
  | ok resolved =>
      simp only [hr] at h
      cases resolved with
      | struct name fields =>
          dsimp only at h
          by_cases hsz : (fields.size != args.size) = true
          · simp [hsz, stuck, bind, Except.bind] at h
          · simp only [hsz, Bool.false_eq_true, ↓reduceIte] at h
            cases hbf : buildStructFields ctx fields.toList args.toList with
            | error e => simp [hbf, Functor.map, Except.map] at h
            | ok outF =>
                simp only [hbf, Functor.map, Except.map, Except.ok.injEq] at h
                subst h
                simp only [ValueFresh]
                exact buildStructFields_fresh ctx fields.toList args.toList outF hargs hbf
      | interfaceDecl _ | «opaque» _ _ =>
          simp [unsupported] at h
      | plain t =>
          cases t <;> simp [unsupported] at h

theorem intBinaryResult_fresh {baseSize : Nat} (opName : String) (op : Int → Int → Int)
    (l r v : GoValue) (h : intBinaryResult opName op l r = .ok v) :
    ValueFresh baseSize v := by
  unfold intBinaryResult at h
  cases h1 : valueAsIntValue l with
  | error e => simp [h1, bind, Except.bind] at h
  | ok p1 =>
      simp only [h1, bind, Except.bind] at h
      cases h2 : valueAsIntValue r with
      | error e => simp [h2] at h
      | ok p2 =>
          simp only [h2] at h
          cases hk : IntKind.compatibleResult p1.2 p2.2 with
          | none => simp [hk, stuck] at h
          | some kind =>
              simp only [hk, pure, Except.pure, Except.ok.injEq] at h
              subst h; simp [ValueFresh]

theorem floatBinaryResult_fresh {baseSize : Nat} (opName : String) (op64 op32 : Nat → Nat → Nat)
    (l r v : GoValue) (h : floatBinaryResult opName op64 op32 l r = .ok v) :
    ValueFresh baseSize v := by
  unfold floatBinaryResult at h
  cases l <;> cases r <;> simp [stuck] at h
  split at h
  · split at h <;> (simp at h; subst h; simp [ValueFresh])
  · simp at h

theorem applyStrictOp_seq_fresh {baseSize : Nat} (ctx : ProgramCtx) (s : Store)
    (leafOf : Loc → Loc) (op : StrictOp) (vs : List GoValue)
    (out : GoValue) (s' : Store) (tr : AccessTrace)
    (hop : IsSeqStrictOp op)
    (hcl : FreshRegionClosed baseSize s.heap)
    (hvs : ∀ v ∈ vs, ValueFresh baseSize v)
    (h : applyStrictOp ctx s leafOf op vs = .ok (out, s', tr)) :
    s' = s ∧ ValueFresh baseSize out := by
  cases op with
  | add =>
      cases vs with
      | cons l rest =>
          cases rest with
          | cons r tail =>
              cases tail with
              | nil =>
                  unfold applyStrictOp at h
                  split at h
                  · rename_i lv lk rv rk
                    cases hi : intBinaryResult "+" (· + ·) (.int lv lk) (.int rv rk) with
                    | error e => simp [hi, bind, Except.bind] at h
                    | ok v =>
                        simp only [hi, bind, Except.bind, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at h
                        rcases h with ⟨rfl, rfl, _⟩
                        exact ⟨rfl, intBinaryResult_fresh "+" (· + ·) _ _ v hi⟩
                  · rename_i lb lk rb rk
                    cases hf : floatBinaryResult "+" FloatBits.fadd64 FloatBits.fadd32 (.float lb lk) (.float rb rk) with
                    | error e => simp [hf, bind, Except.bind] at h
                    | ok v =>
                        simp only [hf, bind, Except.bind, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at h
                        rcases h with ⟨rfl, rfl, _⟩
                        exact ⟨rfl, floatBinaryResult_fresh "+" FloatBits.fadd64 FloatBits.fadd32 _ _ v hf⟩
                  · simp only [pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at h
                    rcases h with ⟨rfl, rfl, _⟩
                    exact ⟨rfl, by simp [ValueFresh]⟩
                  · simp [stuck] at h
              | cons _ _ => simp [applyStrictOp, stuck] at h
          | nil => simp [applyStrictOp, stuck] at h
      | nil => simp [applyStrictOp, stuck] at h
  | sub =>
      cases vs with
      | cons l rest =>
          cases rest with
          | cons r tail =>
              cases tail with
              | nil =>
                  unfold applyStrictOp at h
                  split at h
                  · rename_i lb lk rb rk
                    cases hf : floatBinaryResult "-" FloatBits.fsub64 FloatBits.fsub32 (.float lb lk) (.float rb rk) with
                    | error e => simp [hf, bind, Except.bind] at h
                    | ok v =>
                        simp only [hf, bind, Except.bind, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at h
                        rcases h with ⟨rfl, rfl, _⟩
                        exact ⟨rfl, floatBinaryResult_fresh "-" FloatBits.fsub64 FloatBits.fsub32 _ _ v hf⟩
                  · cases hi : intBinaryResult "-" (· - ·) l r with
                    | error e => simp [hi, bind, Except.bind] at h
                    | ok v =>
                        simp only [hi, bind, Except.bind, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at h
                        rcases h with ⟨rfl, rfl, _⟩
                        exact ⟨rfl, intBinaryResult_fresh "-" (· - ·) l r v hi⟩
              | cons _ _ => simp [applyStrictOp, stuck] at h
          | nil => simp [applyStrictOp, stuck] at h
      | nil => simp [applyStrictOp, stuck] at h
  | mul =>
      cases vs with
      | cons l rest =>
          cases rest with
          | cons r tail =>
              cases tail with
              | nil =>
                  unfold applyStrictOp at h
                  split at h
                  · rename_i lb lk rb rk
                    cases hf : floatBinaryResult "*" FloatBits.fmul64 FloatBits.fmul32 (.float lb lk) (.float rb rk) with
                    | error e => simp [hf, bind, Except.bind] at h
                    | ok v =>
                        simp only [hf, bind, Except.bind, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at h
                        rcases h with ⟨rfl, rfl, _⟩
                        exact ⟨rfl, floatBinaryResult_fresh "*" FloatBits.fmul64 FloatBits.fmul32 _ _ v hf⟩
                  · cases hi : intBinaryResult "*" (· * ·) l r with
                    | error e => simp [hi, bind, Except.bind] at h
                    | ok v =>
                        simp only [hi, bind, Except.bind, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at h
                        rcases h with ⟨rfl, rfl, _⟩
                        exact ⟨rfl, intBinaryResult_fresh "*" (· * ·) l r v hi⟩
              | cons _ _ => simp [applyStrictOp, stuck] at h
          | nil => simp [applyStrictOp, stuck] at h
      | nil => simp [applyStrictOp, stuck] at h
  | div =>
      cases vs with
      | cons l rest =>
          cases rest with
          | cons r tail =>
              cases tail with
              | nil =>
                  unfold applyStrictOp at h
                  split at h
                  · rename_i lb lk rb rk
                    cases hf : floatBinaryResult "/" FloatBits.fdiv64 FloatBits.fdiv32 (.float lb lk) (.float rb rk) with
                    | error e => simp [hf, bind, Except.bind] at h
                    | ok v =>
                        simp only [hf, bind, Except.bind, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at h
                        rcases h with ⟨rfl, rfl, _⟩
                        exact ⟨rfl, floatBinaryResult_fresh "/" FloatBits.fdiv64 FloatBits.fdiv32 _ _ v hf⟩
                  · cases hr : valueAsInt r with
                    | error e => simp [hr, bind, Except.bind] at h
                    | ok d =>
                        simp only [hr, bind, Except.bind] at h
                        by_cases hz : (d == 0) = true
                        · simp [hz, GoCore.panic] at h
                        · simp only [hz, Bool.false_eq_true, ↓reduceIte, pure, Except.pure] at h
                          cases hi : intBinaryResult "/" Int.tdiv l r with
                          | error e => simp [hi] at h
                          | ok v =>
                              simp only [hi, Except.ok.injEq, Prod.mk.injEq] at h
                              rcases h with ⟨rfl, rfl, _⟩
                              exact ⟨rfl, intBinaryResult_fresh "/" Int.tdiv l r v hi⟩
              | cons _ _ => simp [applyStrictOp, stuck] at h
          | nil => simp [applyStrictOp, stuck] at h
      | nil => simp [applyStrictOp, stuck] at h
  | mod =>
      cases vs with
      | cons l rest =>
          cases rest with
          | cons r tail =>
              cases tail with
              | nil =>
                  unfold applyStrictOp at h
                  cases hr : valueAsInt r with
                  | error e => simp [hr, bind, Except.bind] at h
                  | ok d =>
                      simp only [hr, bind, Except.bind] at h
                      by_cases hz : (d == 0) = true
                      · simp [hz, GoCore.panic] at h
                      · simp only [hz, Bool.false_eq_true, ↓reduceIte, pure, Except.pure] at h
                        cases hi : intBinaryResult "%" Int.tmod l r with
                        | error e => simp [hi] at h
                        | ok res =>
                            simp only [hi, Except.ok.injEq, Prod.mk.injEq] at h
                            rcases h with ⟨rfl, rfl, _⟩
                            exact ⟨rfl, intBinaryResult_fresh "%" Int.tmod l r res hi⟩
              | cons _ _ => simp [applyStrictOp, stuck] at h
          | nil => simp [applyStrictOp, stuck] at h
      | nil => simp [applyStrictOp, stuck] at h
  | neg =>
      cases vs with
      | cons v tail =>
          cases tail with
          | nil =>
              unfold applyStrictOp at h
              cases v <;> simp [stuck, pure, Except.pure] at h
              all_goals (rcases h with ⟨rfl, rfl, _⟩; exact ⟨rfl, by simp [ValueFresh]⟩)
          | cons _ _ => simp [applyStrictOp, stuck] at h
      | nil => simp [applyStrictOp, stuck] at h
  | not =>
      cases vs with
      | cons v tail =>
          cases tail with
          | nil =>
              unfold applyStrictOp at h
              cases hb : valueAsBool v with
              | error e => simp [hb, bind, Except.bind] at h
              | ok b =>
                  simp only [hb, bind, Except.bind, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at h
                  rcases h with ⟨rfl, rfl, _⟩
                  exact ⟨rfl, by simp [ValueFresh]⟩
          | cons _ _ => simp [applyStrictOp, stuck] at h
      | nil => simp [applyStrictOp, stuck] at h
  | eqCmp ty | neqCmp ty =>
      cases vs with
      | cons l rest =>
          cases rest with
          | cons r tail =>
              cases tail with
              | nil =>
                  unfold applyStrictOp at h
                  cases heq : valueEq ctx ty l r with
                  | error e => simp [heq, bind, Except.bind] at h
                  | ok b =>
                      simp only [heq, bind, Except.bind, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at h
                      rcases h with ⟨rfl, rfl, _⟩
                      exact ⟨rfl, by simp [ValueFresh]⟩
              | cons _ _ => simp [applyStrictOp, stuck] at h
          | nil => simp [applyStrictOp, stuck] at h
      | nil => simp [applyStrictOp, stuck] at h
  | atMostCmp =>
      cases vs with
      | cons l rest =>
          cases rest with
          | cons r tail =>
              cases tail with
              | nil =>
                  unfold applyStrictOp at h
                  cases hc : valueAtMost l r with
                  | error e => simp [hc, bind, Except.bind] at h
                  | ok b =>
                      simp only [hc, bind, Except.bind, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at h
                      rcases h with ⟨rfl, rfl, _⟩; exact ⟨rfl, by simp [ValueFresh]⟩
              | cons _ _ => simp [applyStrictOp, stuck] at h
          | nil => simp [applyStrictOp, stuck] at h
      | nil => simp [applyStrictOp, stuck] at h
  | atLeastCmp =>
      cases vs with
      | cons l rest =>
          cases rest with
          | cons r tail =>
              cases tail with
              | nil =>
                  unfold applyStrictOp at h
                  cases hc : valueAtLeast l r with
                  | error e => simp [hc, bind, Except.bind] at h
                  | ok b =>
                      simp only [hc, bind, Except.bind, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at h
                      rcases h with ⟨rfl, rfl, _⟩; exact ⟨rfl, by simp [ValueFresh]⟩
              | cons _ _ => simp [applyStrictOp, stuck] at h
          | nil => simp [applyStrictOp, stuck] at h
      | nil => simp [applyStrictOp, stuck] at h
  | lessCmp =>
      cases vs with
      | cons l rest =>
          cases rest with
          | cons r tail =>
              cases tail with
              | nil =>
                  unfold applyStrictOp at h
                  cases hc : valueLess l r with
                  | error e => simp [hc, bind, Except.bind] at h
                  | ok b =>
                      simp only [hc, bind, Except.bind, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at h
                      rcases h with ⟨rfl, rfl, _⟩; exact ⟨rfl, by simp [ValueFresh]⟩
              | cons _ _ => simp [applyStrictOp, stuck] at h
          | nil => simp [applyStrictOp, stuck] at h
      | nil => simp [applyStrictOp, stuck] at h
  | greaterCmp =>
      cases vs with
      | cons l rest =>
          cases rest with
          | cons r tail =>
              cases tail with
              | nil =>
                  unfold applyStrictOp at h
                  cases hc : valueGreater l r with
                  | error e => simp [hc, bind, Except.bind] at h
                  | ok b =>
                      simp only [hc, bind, Except.bind, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at h
                      rcases h with ⟨rfl, rfl, _⟩; exact ⟨rfl, by simp [ValueFresh]⟩
              | cons _ _ => simp [applyStrictOp, stuck] at h
          | nil => simp [applyStrictOp, stuck] at h
      | nil => simp [applyStrictOp, stuck] at h
  | deref ty =>
      cases vs with
      | cons v tail =>
          cases tail with
          | nil =>
              unfold applyStrictOp at h
              cases hl : valueAsLoc v with
              | error e => simp [hl, bind, Except.bind] at h
              | ok loc =>
                  simp only [hl, bind, Except.bind] at h
                  cases hm : Mem.loadFor ctx s loc (leafOf loc) with
                  | error e => simp [hm] at h
                  | ok pair =>
                      rcases pair with ⟨x, tr0⟩
                      simp only [hm, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at h
                      rcases h with ⟨rfl, rfl, _⟩
                      have hloc : LocFresh baseSize loc := by
                        have hvf := hvs v (List.mem_cons_self ..)
                        cases v <;> simp [valueAsLoc, GoCore.panic, stuck] at hl
                        subst hl; simpa [ValueFresh, LocFresh] using hvf
                      have hxF : ValueFresh baseSize x := by
                        unfold Mem.loadFor at hm
                        cases hld : loadLoc ctx s loc with
                        | error e => simp [hld, bind, Except.bind] at hm
                        | ok x0 =>
                            simp only [hld, bind, Except.bind, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hm
                            rcases hm with ⟨hxEq, _⟩
                            rw [← hxEq]
                            exact loadLoc_fresh ctx s hcl loc x0 hloc hld
                      exact ⟨rfl, derefRetag_fresh ctx ty x hxF⟩
          | cons _ _ => simp [applyStrictOp, stuck] at h
      | nil => simp [applyStrictOp, stuck] at h
  | addrOfDeref =>
      cases vs with
      | cons v tail =>
          cases tail with
          | nil =>
              unfold applyStrictOp at h
              cases hl : valueAsLoc v with
              | error e => simp [hl, bind, Except.bind] at h
              | ok loc =>
                  simp only [hl, bind, Except.bind, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at h
                  rcases h with ⟨rfl, rfl, _⟩
                  have hvf := hvs v (List.mem_cons_self ..)
                  cases v <;> simp [valueAsLoc, GoCore.panic, stuck] at hl
                  subst hl
                  exact ⟨rfl, hvf⟩
          | cons _ _ => simp [applyStrictOp, stuck] at h
      | nil => simp [applyStrictOp, stuck] at h
  | fieldGet tid fn =>
      cases vs with
      | cons v tail =>
          cases tail with
          | nil =>
              unfold applyStrictOp at h
              have hvf := hvs v (List.mem_cons_self ..)
              cases v with
              | struct actual fields =>
                  dsimp only at h
                  by_cases hbad : (actual != tid && !structTagCompatible ctx actual tid) = true
                  · simp [hbad, stuck, bind, Except.bind] at h
                  · simp only [hbad, Bool.false_eq_true, ↓reduceIte, pure, Except.pure] at h
                    cases hfl : StructFields.lookup fields fn with
                    | none => simp [hfl, stuck] at h
                    | some fv =>
                        simp only [hfl, Except.ok.injEq, Prod.mk.injEq] at h
                        rcases h with ⟨rfl, rfl, _⟩
                        refine ⟨rfl, ?_⟩
                        rcases structFields_lookup_mem hfl with ⟨p, hpMem, hpEq⟩
                        subst hpEq
                        simp only [ValueFresh] at hvf
                        exact hvf p hpMem
              | _ => simp [stuck] at h
          | cons _ _ => simp [applyStrictOp, stuck] at h
      | nil => simp [applyStrictOp, stuck] at h
  | fieldAddr tid fn =>
      cases vs with
      | cons v tail =>
          cases tail with
          | nil =>
              unfold applyStrictOp at h
              cases hl : valueAsLoc v with
              | error e => simp [hl, bind, Except.bind] at h
              | ok loc =>
                  simp only [hl, bind, Except.bind, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at h
                  rcases h with ⟨rfl, rfl, _⟩
                  have hvf := hvs v (List.mem_cons_self ..)
                  cases v <;> simp [valueAsLoc, GoCore.panic, stuck] at hl
                  subst hl
                  exact ⟨rfl, by simpa [ValueFresh, Footprint.locBaseAddr] using hvf⟩
          | cons _ _ => simp [applyStrictOp, stuck] at h
      | nil => simp [applyStrictOp, stuck] at h
  | structLit ty =>
      unfold applyStrictOp at h
      cases hb : buildStructValue ctx ty vs.toArray with
      | error e => simp [hb, bind, Except.bind] at h
      | ok sv =>
          simp only [hb, bind, Except.bind, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at h
          rcases h with ⟨rfl, rfl, _⟩
          exact ⟨rfl, buildStructValue_fresh ctx ty vs.toArray sv (by simpa using hvs) hb⟩
  | toInterface tgt dyn =>
      cases vs with
      | cons v tail =>
          cases tail with
          | nil =>
              unfold applyStrictOp at h
              cases hc : checkedDynamicTy dyn with
              | error e => simp [hc, bind, Except.bind] at h
              | ok dynTy =>
                  simp only [hc, bind, Except.bind] at h
                  have hvf := hvs v (List.mem_cons_self ..)
                  cases dynTy <;> simp only [pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at h
                  all_goals (rcases h with ⟨rfl, rfl, _⟩; exact ⟨rfl, by simpa [ValueFresh] using hvf⟩)
          | cons _ _ => simp [applyStrictOp, stuck] at h
      | nil => simp [applyStrictOp, stuck] at h
  | defaultValueOf ty =>
      cases vs with
      | nil =>
          unfold applyStrictOp at h
          cases hd : defaultValue ctx ty with
          | error e => simp [hd, bind, Except.bind] at h
          | ok zv =>
              simp only [hd, bind, Except.bind, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at h
              rcases h with ⟨rfl, rfl, _⟩
              exact ⟨rfl, defaultValue_fresh ctx ty zv hd⟩
      | cons _ _ => simp [applyStrictOp, stuck] at h
  | nilLit ty =>
      cases vs with
      | nil =>
          unfold applyStrictOp at h
          cases ty with
          | none =>
              simp [pure, Except.pure] at h; rcases h with ⟨rfl, rfl, _⟩; exact ⟨rfl, by simp [ValueFresh]⟩
          | some t =>
              cases t with
              | slice _ | map _ _ | chan _ _ =>
                  simp [defaultValue, defaultValueTy, bind, Except.bind, pure, Except.pure] at h
                  rcases h with ⟨rfl, rfl, _⟩
                  exact ⟨rfl, by simp [ValueFresh]⟩
              | pointer _ | interface _ | funcType _ _ _ =>
                  simp [pure, Except.pure] at h
                  rcases h with ⟨rfl, rfl, _⟩
                  exact ⟨rfl, by simp [ValueFresh]⟩
              | _ => simp [stuck, unsupported] at h
      | cons _ _ => simp [applyStrictOp, stuck] at h
  | _ => simp [IsSeqStrictOp] at hop

theorem applyStrictOpPick_seq_fresh {baseSize : Nat} (ctx : ProgramCtx) (s : Store)
    (leafOf : Loc → Loc) (op : StrictOp) (vs : List GoValue) (choices choices' : Choices)
    (out : GoValue) (s' : Store) (tr : AccessTrace) (ps : List PickRecord)
    (hop : IsSeqStrictOp op)
    (hcl : FreshRegionClosed baseSize s.heap)
    (hvs : ∀ v ∈ vs, ValueFresh baseSize v)
    (h : applyStrictOpPick ctx s leafOf op vs choices = .ok ((out, s', tr), choices', ps)) :
    s' = s ∧ ValueFresh baseSize out := by
  have hk : op.convKind? = none := by
    cases op <;> simp [IsSeqStrictOp] at hop <;> rfl
  rw [applyStrictOpPick_of_convKind?_none hk] at h
  cases ha : applyStrictOp ctx s leafOf op vs with
  | error e => simp [ha, Except.map] at h
  | ok res =>
      rcases res with ⟨o, st, tr0⟩
      simp only [ha, Except.map, Except.ok.injEq, Prod.mk.injEq] at h
      rcases h with ⟨⟨h1, h2, _⟩, _, _⟩
      rw [← h1, ← h2]
      exact applyStrictOp_seq_fresh ctx s leafOf op vs o st tr0 hop hcl hvs ha

theorem runCommit_ok_iff {α : Type} {c : Commit α} {s : Store} {x : α}
    (h : runCommit c s = .ok x) : c s = .ok x := by
  unfold runCommit at h
  cases hc : c s with
  | ok y => simp [hc] at h; subst h; rfl
  | error e =>
      cases e with
      | terminal t => cases t <;> simp [hc] at h
      | _ => simp [hc] at h

theorem applyStmtOp_allocNew_fresh_extends {baseSize : Nat} (ctx : ProgramCtx)
    (s s' : Store) (choices choices' : Choices) (ty : Ty) (nt : Nat)
    (vs : List GoValue) (ps : List PickRecord) (tr : AccessTrace)
    (hsize : baseSize ≤ s.heap.size)
    (hcl : FreshRegionClosed baseSize s.heap)
    (hvs : ∀ v ∈ vs, ValueFresh baseSize v)
    (hplan : applyStmtOp.plan ctx s choices (.allocNew ty) nt vs = .ok c)
    (hrun : c s = .ok (s', choices', ps, tr)) :
    HeapExtends baseSize s.heap s'.heap ∧ FreshRegionClosed baseSize s'.heap := by
  unfold applyStmtOp.plan at hplan
  cases hc : applyStmtOpCore.plan ctx s (.allocNew ty) vs with
  | error e => simp [hc, bind, Except.bind] at hplan
  | ok core =>
      simp only [hc, bind, Except.bind, pure, Except.pure, Except.ok.injEq] at hplan
      subst hplan
      simp only [Commit.withStream] at hrun
      cases hr : core s with
      | error e => simp [hr, bind, Except.bind] at hrun
      | ok pair =>
          rcases pair with ⟨s1, tr1⟩
          simp only [hr, bind, Except.bind, pure, Except.pure, Except.ok.injEq, Prod.mk.injEq] at hrun
          rcases hrun with ⟨hsEq, _, _, _⟩
          rw [← hsEq]
          unfold applyStmtOpCore.plan at hc
          cases vs with
          | cons tv rest =>
              cases rest with
              | cons val tail =>
                  cases tail with
                  | nil =>
                      cases hvl : valueAsLoc tv with
                      | error e => simp [hvl, bind, Except.bind] at hc
                      | ok loc =>
                          simp only [hvl, bind, Except.bind, pure, Except.pure, Except.ok.injEq] at hc
                          subst hc
                          have hloc : LocFresh baseSize loc := by
                            have htv := hvs tv (List.mem_cons_self ..)
                            cases tv <;> simp [valueAsLoc, GoCore.panic, stuck] at hvl
                            subst hvl; simpa [ValueFresh, LocFresh] using htv
                          have hvalF : ValueFresh baseSize val :=
                            hvs val (List.mem_cons_of_mem _ (List.mem_cons_self ..))
                          cases ha : Store.alloc ctx s val ty with
                          | error e => simp [ha] at hr
                          | ok apair =>
                              rcases apair with ⟨nloc, sMid⟩
                              simp only [ha] at hr
                              have r1 := Store.alloc_fresh_extends ctx s sMid val ty nloc hsize hcl hvalF ha
                              have r2 := Mem.store_fresh_extends ctx sMid s1 loc (.addr nloc) tr1 hloc r1.2.1 (by simpa [ValueFresh, LocFresh] using r1.2.2) hr
                              exact ⟨r1.1.trans r2.1, r2.2⟩
                  | cons _ _ => simp [stuck] at hc
              | nil => simp [stuck] at hc
          | nil => simp [stuck] at hc

theorem enterFrame_seq_fresh_extends {baseSize : Nat} (ctx : ProgramCtx) (s s' : Store)
    (fid : FuncId) (args : List GoValue) (choices choices' : Choices)
    (commit : Commit (Entry × Store × AccessTrace))
    (e : Entry) (tr : AccessTrace) (ps : List PickRecord)
    (hprog : SeqProgram ctx)
    (hsize : baseSize ≤ s.heap.size)
    (hcl : FreshRegionClosed baseSize s.heap)
    (hargs : ∀ v ∈ args, ValueFresh baseSize v)
    (h : enterFramePickV ctx s fid args choices = .ok (.ok commit, choices', ps))
    (hrun : commit s = .ok (e, s', tr)) :
    HeapExtends baseSize s.heap s'.heap ∧
    FreshRegionClosed baseSize s'.heap ∧
    ∃ fn frameEnv resultLocs,
      e = .run fn frameEnv resultLocs ∧
      IsSeqStmt fn.body ∧
      EnvFresh baseSize frameEnv ∧
      (∀ l ∈ resultLocs, LocFresh baseSize l) := by
  unfold enterFramePickV at h
  cases hplan : enterFrame.plan ctx s fid args with
  | error err =>
      simp only [hplan, toResult] at h
      cases err with
      | terminal t => cases t <;> simp at h
      | _ => simp at h
  | ok c0 =>
      simp only [hplan, toResult, Except.ok.injEq, Prod.mk.injEq, Result.ok.injEq] at h
      rcases h with ⟨rfl, _, _⟩
      unfold enterFrame.plan at hplan
      have hNoProm : ctx.promotions.find? (fun p => methodFuncId p.type.key p.member == fid) = none := by
        simp [hprog.noPromotions]
      unfold callee? at hplan
      cases hfind : findFunctionIn? ctx.functions fid with
      | none => simp [hfind, hNoProm, stuck, bind, Except.bind] at hplan
      | some fn =>
          simp only [hfind] at hplan
          by_cases hsz : (fn.args.size != args.length) = true
          · simp [hsz, stuck, bind, Except.bind] at hplan
          · simp only [hsz, Bool.false_eq_true, ↓reduceIte] at hplan
            have hNoMeth : methodInfoByFuncId? ctx fn.id = none := by
              unfold methodInfoByFuncId?
              simp [hprog.noMethods]
            have hDyn : dynamicDispatch? ctx s fn args.toArray = .ok (none, []) := by
              unfold dynamicDispatch?
              simp [hNoMeth]
            simp only [hDyn, bind, Except.bind, pure, Except.pure] at hplan
            have hlen : fn.args.size = args.length := by simpa using hsz
            simp only [hlen, List.size_toArray, bne_self_eq_false, Bool.false_eq_true, ↓reduceIte, Except.ok.injEq] at hplan
            subst hplan
            cases hbp : bindParams ctx [] s fn.args.toList args with
            | error err => simp [hbp] at hrun
            | ok p1 =>
                rcases p1 with ⟨argsEnv, s1⟩
                simp only [hbp] at hrun
                cases had : allocDecls ctx argsEnv s1 fn.results.toList with
                | error err => simp [had] at hrun
                | ok p2 =>
                    rcases p2 with ⟨frameEnv, s2⟩
                    simp only [had] at hrun
                    cases hpin : pinResultLocs frameEnv fn.results.toList with
                    | error err => simp [hpin] at hrun
                    | ok rlocs =>
                        simp only [hpin, Except.ok.injEq, Prod.mk.injEq] at hrun
                        rcases hrun with ⟨rfl, rfl, _⟩
                        have r1 := bindParams_fresh_extends ctx fn.args.toList hsize
                          (EnvFresh.nil baseSize) hcl hargs hbp
                        have r2 := allocDecls_fresh_extends ctx fn.results.toList
                          (Nat.le_trans hsize r1.1.size_le) r1.2.1 r1.2.2 had
                        have hrl := pinResultLocs_fresh r2.2.1 hpin
                        have hfnMem : fn ∈ ctx.functions.toList := by
                          unfold findFunctionIn? at hfind
                          rw [← Array.foldl_toList] at hfind
                          clear hbp had hpin r1 r2 hrl hNoMeth hDyn hNoProm hsz hlen
                          suffices ∀ (xs : List Func) (acc : Option Func),
                              xs.foldl (fun found func => match found with | some f => some f | none => if func.id == fid then some func else none) acc = some fn →
                              (acc = some fn ∨ fn ∈ xs) by
                            rcases this ctx.functions.toList none hfind with h0 | hm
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
                        exact ⟨r1.1.trans r2.1, r2.2.2, fn, frameEnv, rlocs, rfl,
                          hprog.funcsSeq fn hfnMem, r2.2.1, hrl⟩

/-- A heap cell is not a map/channel payload (i.e. `.value` or `.dead`). -/
def NotPayload : HeapCell → Prop
  | .value _ _ | .dead => True
  | .mapPayload _ _ | .chanPayload _ _ _ => False

theorem copyCellInPlace_preserves_notPayload {baseSize : Nat} {closures : ClosurePolicy}
    {st st' : CopyState} {loc : Loc} {i : Nat}
    (hsize : baseSize ≤ st.store.heap.size)
    (hm : MemoFresh baseSize st.memo)
    (hcl : FreshRegionClosed baseSize st.store.heap)
    (hloc : (Footprint.locBaseAddr loc).id < baseSize)
    (hi : i < baseSize)
    (hnp : ∀ cell, st.store.heap[i]? = some cell → NotPayload cell)
    (h : copyCellInPlace closures st loc = .ok st') :
    ∀ cell, st'.store.heap[i]? = some cell → NotPayload cell := by
  by_cases hne : i ≠ (Footprint.locBaseAddr loc).id
  · have r := copyCellInPlace_sound hsize hm hcl hloc h
    intro cell hget
    rw [r.2.2.2.1 i hi hne] at hget
    exact hnp cell hget
  · have heq : i = (Footprint.locBaseAddr loc).id := Classical.not_not.mp hne
    subst heq
    unfold copyCellInPlace at h
    cases hlu : Heap.lookup st.store.heap (.base (Footprint.locBaseAddr loc)) with
    | none => simp [hlu] at h; subst h; exact hnp
    | some c0 =>
        simp only [hlu] at h
        cases c0 with
        | dead | mapPayload _ _ | chanPayload _ _ _ =>
            simp at h; subst h; exact hnp
        | value ty v =>
            dsimp only at h
            cases hcv : copyValue (copyFuel st.store) closures st v with
            | error e => simp [hcv, bind, Except.bind] at h
            | ok pair =>
                rcases pair with ⟨v', st1⟩
                simp only [hcv, bind, Except.bind] at h
                cases hup : st1.store.updateCell (Footprint.locBaseAddr loc) (fun _ => .ok (.value ty v')) with
                | error e => simp [hup] at h
                | ok s' =>
                    simp only [hup, Except.ok.injEq] at h
                    subst h
                    intro cell hget
                    unfold Store.updateCell at hup
                    split at hup
                    · rename_i hlt
                      simp [bind, Except.bind] at hup
                      subst hup
                      simp [hlt] at hget
                      subst hget
                      trivial
                    · simp at hup

theorem copyCellsInPlace_preserves_notPayload {baseSize : Nat} {closures : ClosurePolicy}
    (locs : List Loc) :
    ∀ {st st' : CopyState} {i : Nat},
      baseSize ≤ st.store.heap.size →
      MemoFresh baseSize st.memo →
      FreshRegionClosed baseSize st.store.heap →
      (∀ loc ∈ locs, (Footprint.locBaseAddr loc).id < baseSize) →
      i < baseSize →
      (∀ cell, st.store.heap[i]? = some cell → NotPayload cell) →
      copyCellsInPlace closures st locs = .ok st' →
      ∀ cell, st'.store.heap[i]? = some cell → NotPayload cell := by
  induction locs with
  | nil =>
      intro st st' i _ _ _ _ _ hnp h
      simp [copyCellsInPlace] at h; subst h; exact hnp
  | cons loc rest ih =>
      intro st st' i hsize hm hcl hall hi hnp h
      unfold copyCellsInPlace at h
      cases h1 : copyCellInPlace closures st loc with
      | error e => simp [h1, bind, Except.bind] at h
      | ok st1 =>
          simp only [h1, bind, Except.bind] at h
          have hlocLt := hall loc (List.mem_cons_self ..)
          have r1 := copyCellInPlace_sound hsize hm hcl hlocLt h1
          have hnp1 := copyCellInPlace_preserves_notPayload hsize hm hcl hlocLt hi hnp h1
          exact ih (Nat.le_trans hsize r1.1) r1.2.1 r1.2.2.1
            (fun l hl => hall l (List.mem_cons_of_mem _ hl)) hi hnp1 h

/-! ## Sequential Cut Inner Frames & Configuration Invariant -/

/-- Frames allowed strictly *inside* an active cut execution (above the outer
cut barrier continuation `kOuter`). -/
def IsSeqFrame (baseSize : Nat) : Frame → Prop
  | .seq ss env => EnvFresh baseSize env ∧ ∀ s ∈ ss, IsSeqStmt s
  | .loop c b env => EnvFresh baseSize env ∧ IsSeqExpr c ∧ IsSeqStmt b
  | .frame targets tenv results defers _ =>
      defers = [] ∧
      EnvFresh baseSize tenv ∧
      (∀ p ∈ targets, IsSeqTargetPlan p) ∧
      (∀ l ∈ results, LocFresh baseSize l)
  | .breakableK | .labelK _ | .boolK => True
  | .strictK op done pending env =>
      IsSeqStrictOp op ∧ EnvFresh baseSize env ∧
      (∀ v ∈ done, ValueFresh baseSize v) ∧
      (∀ e ∈ pending, IsSeqExpr e)
  | .andK r env | .orK r env => EnvFresh baseSize env ∧ IsSeqExpr r
  | .ifK t e env => EnvFresh baseSize env ∧ IsSeqStmt t ∧ IsSeqStmt e
  | .whileK c b env => EnvFresh baseSize env ∧ IsSeqExpr c ∧ IsSeqStmt b
  | .callArgsK _ plans vals pending env =>
      EnvFresh baseSize env ∧
      (∀ p ∈ plans, IsSeqTargetPlan p) ∧
      (∀ v ∈ vals, ValueFresh baseSize v) ∧
      (∀ e ∈ pending, IsSeqExpr e)
  | .stmtOpK (.allocNew _) _ done pending env =>
      EnvFresh baseSize env ∧
      (∀ v ∈ done, ValueFresh baseSize v) ∧
      (∀ e ∈ pending, IsSeqExpr e)
  | .tgtOpK sh ops pending refs targets rop rhs vals body env =>
      (match sh with | .chain _ => True | .mapElem _ _ => False) ∧
      rop = .vals ∧
      EnvFresh baseSize env ∧
      (∀ v ∈ ops, ValueFresh baseSize v) ∧
      (∀ e ∈ pending, IsSeqExpr e) ∧
      (∀ r ∈ refs, IsSeqTargetRef baseSize r) ∧
      (∀ p ∈ targets, IsSeqTargetPlan p) ∧
      (∀ e ∈ rhs, IsSeqExpr e) ∧
      (∀ v ∈ vals, ValueFresh baseSize v) ∧
      IsSeqStmt body
  | .rhsK rop refs done pending body env =>
      rop = .vals ∧
      EnvFresh baseSize env ∧
      (∀ r ∈ refs, IsSeqTargetRef baseSize r) ∧
      (∀ v ∈ done, ValueFresh baseSize v) ∧
      (∀ e ∈ pending, IsSeqExpr e) ∧
      IsSeqStmt body
  | .storeK refs vals body env =>
      EnvFresh baseSize env ∧
      (∀ r ∈ refs, IsSeqTargetRef baseSize r) ∧
      (∀ v ∈ vals, ValueFresh baseSize v) ∧
      IsSeqStmt body
  | _ => False

def IsExprFrame : Frame → Prop
  | .strictK _ _ _ _ | .andK _ _ | .orK _ _ | .boolK => True
  | _ => False

def BottomNotExpr : List Frame → Prop
  | [] => True
  | [f] => ¬ IsExprFrame f
  | _ :: rest => BottomNotExpr rest

def IsSeqInnerCont (baseSize : Nat) (kInner : List Frame) : Prop :=
  (∀ f ∈ kInner, IsSeqFrame baseSize f) ∧ BottomNotExpr kInner

theorem BottomNotExpr.tail {f : Frame} {rest : List Frame} (h : BottomNotExpr (f :: rest)) :
    BottomNotExpr rest := by
  cases rest with
  | nil => trivial
  | cons _ _ => exact h

theorem BottomNotExpr.not_expr_of_nil {f : Frame} (h : BottomNotExpr [f]) : ¬ IsExprFrame f := h

theorem BottomNotExpr.cons_nonempty {f g : Frame} {rest : List Frame}
    (h : BottomNotExpr (g :: rest)) : BottomNotExpr (f :: g :: rest) := h

theorem BottomNotExpr.cons_stmt {f : Frame} {rest : List Frame}
    (hf : ¬ IsExprFrame f) (h : BottomNotExpr rest) : BottomNotExpr (f :: rest) := by
  cases rest with
  | nil => exact hf
  | cons _ _ => exact h

/-- Active configuration executing *inside* the cut body above the outer cut
barrier `kOuter` (i.e., `k = kInner ++ kOuter`, and not yet exiting `kOuter`). -/
def SeqCutConfig (baseSize : Nat) (kOuter : Cont) : Config → Prop
  | .exec stmt env k =>
      IsSeqStmt stmt ∧ EnvFresh baseSize env ∧
      ∃ kInner, k = kInner ++ kOuter ∧ IsSeqInnerCont baseSize kInner
  | .evalE e env k =>
      IsSeqExpr e ∧ EnvFresh baseSize env ∧
      ∃ f kRest, k = (f :: kRest) ++ kOuter ∧ IsSeqInnerCont baseSize (f :: kRest)
  | .retV v k =>
      ValueFresh baseSize v ∧
      ∃ f kRest, k = (f :: kRest) ++ kOuter ∧ IsSeqInnerCont baseSize (f :: kRest)
  | .next k =>
      ∃ f kRest, k = (f :: kRest) ++ kOuter ∧ IsSeqInnerCont baseSize (f :: kRest)
  | .signal _ k =>
      ∃ f kRest, k = (f :: kRest) ++ kOuter ∧ IsSeqInnerCont baseSize (f :: kRest)
  | .panicking _ _ => False
  | .blockedSend _ _ _ | .blockedRecv _ _ _ _ _ | .blockedSelect _ _ _ | .blockedSync _ _ _ _ => False

/-- The cut body has finished or raised a panic reaching the outer cut barrier `kOuter`. -/
def AtCutExit (kOuter : Cont) : Config → Prop
  | .next k => k = kOuter
  | .signal _ k => k = kOuter
  | .panicking _ _ => True
  | _ => False

end Monolift.CutFragment

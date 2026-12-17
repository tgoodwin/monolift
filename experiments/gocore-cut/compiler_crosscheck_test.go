package gocorecut_test

import (
	"fmt"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"testing"

	"github.com/tgoodwin/monolift/pkg/compiler/extract"
	"github.com/tgoodwin/monolift/pkg/compiler/liftability"
	"github.com/tgoodwin/monolift/pkg/compiler/reportv2"
)

type crossCheckCase struct {
	name       string
	fixture    string
	declName   string
	surface    extract.Surface
	declKind   string
	objectName string
	entryFn    string
	cutFn      string // empty => find method suffix on singleton-counter
	methodSuf  string
}

// stageFixtureModule copies a fixture's main.go into an isolated temporary
// module. extract.LoadModule loads "./..." from the nearest go.mod, so loading
// the fixture in place would type-check the entire monolift repository.
func stageFixtureModule(t *testing.T, repoRoot, fixture string) string {
	t.Helper()
	src, err := os.ReadFile(filepath.Join(repoRoot, "testdata", "liftability", fixture, "main.go"))
	if err != nil {
		t.Fatalf("read fixture %s: %v", fixture, err)
	}
	dir := t.TempDir()
	goMod := fmt.Sprintf("module example.com/liftability/%s\n\ngo 1.24.0\n", fixture)
	if err := os.WriteFile(filepath.Join(dir, "go.mod"), []byte(goMod), 0o644); err != nil {
		t.Fatalf("write go.mod for %s: %v", fixture, err)
	}
	if err := os.WriteFile(filepath.Join(dir, "main.go"), src, 0o644); err != nil {
		t.Fatalf("write main.go for %s: %v", fixture, err)
	}
	return dir
}

func runStaticLiftability(t *testing.T, repoRoot string, tc crossCheckCase) (liftability.Classification, []string) {
	t.Helper()
	fixtureDir := stageFixtureModule(t, repoRoot, tc.fixture)
	mainFile := filepath.Join(fixtureDir, "main.go")
	opts := map[string]string{"name": tc.declName}
	if tc.surface == extract.SurfaceStruct && tc.methodSuf != "" {
		opts["methods"] = tc.methodSuf
	}
	req := extract.Request{
		Sources: []string{fixtureDir},
		Pragmas: []extract.Pragma{{
			Name:     tc.declName,
			Surface:  tc.surface,
			DeclName: tc.declName,
			DeclKind: tc.declKind,
			Options:  opts,
			Span: extract.Span{
				Filename: mainFile,
				Line:     1,
				EndLine:  1,
			},
		}},
	}
	loaded, err := extract.LoadModule(req)
	if err != nil {
		t.Fatalf("%s: LoadModule: %v", tc.name, err)
	}
	program, err := extract.BuildProgram(loaded)
	if err != nil {
		t.Fatalf("%s: BuildProgram: %v", tc.name, err)
	}

	modulePath := loaded.RootPkg.PkgPath
	if loaded.RootPkg.Module != nil && loaded.RootPkg.Module.Path != "" {
		modulePath = loaded.RootPkg.Module.Path
	}

	kind := "function"
	if tc.surface == extract.SurfaceStruct {
		kind = "type"
	}
	root := reportv2.Root{
		Identity: reportv2.SymbolIdentity{
			ModulePath:  modulePath,
			PackagePath: loaded.RootPkg.PkgPath,
			ObjectName:  tc.declName,
			Kind:        kind,
		},
	}
	if tc.surface == extract.SurfaceStruct && tc.objectName != "" {
		root.ExposedOperations = []reportv2.SymbolIdentity{{
			ModulePath:  modulePath,
			PackagePath: loaded.RootPkg.PkgPath,
			ObjectName:  tc.objectName,
			Kind:        "method",
		}}
	}

	res, err := liftability.Classify(loaded, program, root)
	if err != nil {
		t.Fatalf("%s: liftability.Classify: %v", tc.name, err)
	}

	var violated []string
	for _, prop := range res.Root.Properties {
		if prop.Verdict == liftability.VerdictViolate {
			violated = append(violated, fmt.Sprintf("%s(%s)", prop.PropertyID, prop.Detail))
		}
	}
	return res.Root, violated
}

func runGoCoreOracle(t *testing.T, h *testHarness, tc crossCheckCase) (copyVerdict, errorVerdict string) {
	t.Helper()
	cutFn := tc.cutFn
	if cutFn == "" && tc.methodSuf != "" {
		cutFn = h.findMethodFuncID(t, tc.fixture, tc.methodSuf)
	}

	if tc.fixture == "unmodeled-io" {
		res := h.runCut(t, tc.fixture, tc.entryFn, cutFn, "failure-free", true)
		return fmt.Sprintf("unsupported(%s)", res.Status), "n/a"
	}

	ordinary := h.runCut(t, tc.fixture, tc.entryFn, cutFn, "failure-free", false)
	if tc.fixture == "channel-boundary" {
		refused := h.runCut(t, tc.fixture, tc.entryFn, cutFn, "copy-by-value", true)
		copyVerdict = fmt.Sprintf("refused(%s)", refused.Status)
	} else {
		copied := h.runCut(t, tc.fixture, tc.entryFn, cutFn, "copy-by-value", false)
		if slices.Equal(ordinary.ProbeResults, copied.ProbeResults) {
			copyVerdict = fmt.Sprintf("AGREE(%s)", ordinary.Footprint.Status)
		} else {
			copyVerdict = fmt.Sprintf("DIVERGE(%s)", ordinary.Footprint.Status)
		}
	}

	errRun := h.runCut(t, tc.fixture, tc.entryFn, cutFn, "error-at-entry", false)
	if errRun.Status == "no-error-channel" {
		errorVerdict = "no-error-channel"
	} else {
		errorVerdict = fmt.Sprintf("err-ok(%s)", errRun.Status)
	}
	return copyVerdict, errorVerdict
}

// TestCompilerOracleCrossCheck compares Monolift's static SSA liftability
// analyzer (`pkg/compiler/liftability`) against our GoCore differential oracle
// across the fixtures in `testdata/liftability/`.
//
// This test logs the full comparison matrix. It fails when static analysis
// admits a cut that GoCore shows diverging or refusing, unless the cut is
// listed in knownGaps.
func TestCompilerOracleCrossCheck(t *testing.T) {
	h := newTestHarness(t)

	cases := []crossCheckCase{
		{
			name: "stateless/Shift", fixture: "stateless",
			declName: "Shift", surface: extract.SurfaceFunction, declKind: "func",
			entryFn: "ProbeShift", cutFn: "Shift",
		},
		{
			name: "pointer-mutation/Mutate", fixture: "pointer-mutation",
			declName: "Mutate", surface: extract.SurfaceFunction, declKind: "func",
			entryFn: "ProbeMutate", cutFn: "Mutate",
		},
		{
			name: "shared-global/Increment", fixture: "shared-global",
			declName: "Increment", surface: extract.SurfaceFunction, declKind: "func",
			entryFn: "ProbeIncrement", cutFn: "Increment",
		},
		{
			name: "closure-mutation/RunClosure", fixture: "closure-mutation",
			declName: "RunClosure", surface: extract.SurfaceFunction, declKind: "func",
			entryFn: "ProbeClosure", cutFn: "RunClosure",
		},
		{
			name: "singleton-counter/Increment", fixture: "singleton-counter",
			declName: "Counter", surface: extract.SurfaceStruct, declKind: "type",
			objectName: "(*Counter).Increment", entryFn: "ProbeCounter", methodSuf: "Increment",
		},
		{
			name: "nested-cuts/Shift", fixture: "nested-cuts",
			declName: "Shift", surface: extract.SurfaceFunction, declKind: "func",
			entryFn: "ProbeRun", cutFn: "Shift",
		},
		{
			name: "nested-cuts/ApplyShift", fixture: "nested-cuts",
			declName: "ApplyShift", surface: extract.SurfaceFunction, declKind: "func",
			entryFn: "ProbeRun", cutFn: "ApplyShift",
		},
		{
			name: "nested-cuts/Run", fixture: "nested-cuts",
			declName: "Run", surface: extract.SurfaceFunction, declKind: "func",
			entryFn: "ProbeRun", cutFn: "Run",
		},
		{
			name: "unmodeled-io/LogAndShift", fixture: "unmodeled-io",
			declName: "LogAndShift", surface: extract.SurfaceFunction, declKind: "func",
			entryFn: "ProbeLogAndShift", cutFn: "LogAndShift",
		},
		{
			name: "slice-aliasing/SumSlice", fixture: "slice-aliasing",
			declName: "SumSlice", surface: extract.SurfaceFunction, declKind: "func",
			entryFn: "ProbeSliceRead", cutFn: "SumSlice",
		},
		{
			name: "slice-aliasing/BumpSlice", fixture: "slice-aliasing",
			declName: "BumpSlice", surface: extract.SurfaceFunction, declKind: "func",
			entryFn: "ProbeSliceMutation", cutFn: "BumpSlice",
		},
		{
			name: "map-mutation/PutKey", fixture: "map-mutation",
			declName: "PutKey", surface: extract.SurfaceFunction, declKind: "func",
			entryFn: "ProbeMapMutation", cutFn: "PutKey",
		},
		{
			name: "map-mutation/PutKeyErr", fixture: "map-mutation",
			declName: "PutKeyErr", surface: extract.SurfaceFunction, declKind: "func",
			entryFn: "ProbeMapMutationErr", cutFn: "PutKeyErr",
		},
		{
			name: "pointer-mutation/MutateErr", fixture: "pointer-mutation",
			declName: "MutateErr", surface: extract.SurfaceFunction, declKind: "func",
			entryFn: "ProbeMutateErr", cutFn: "MutateErr",
		},
		{
			name: "returned-pointer/MakePtr", fixture: "returned-pointer",
			declName: "MakePtr", surface: extract.SurfaceFunction, declKind: "func",
			entryFn: "ProbeReturnedPtr", cutFn: "MakePtr",
		},
		{
			name: "channel-boundary/SendOne", fixture: "channel-boundary",
			declName: "SendOne", surface: extract.SurfaceFunction, declKind: "func",
			entryFn: "ProbeChannel", cutFn: "SendOne",
		},
	}

	// knownGaps lists cuts the static analyzer admits even though GoCore shows
	// them diverging. Any other gap fails the test.
	knownGaps := map[string]string{
		"singleton-counter/Increment": "admission does not yet separate stateless cuts from contained singletons",
	}

	var rows []string
	var soundnessGaps []string

	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			staticCls, violated := runStaticLiftability(t, h.repoRoot, tc)
			copyV, errV := runGoCoreOracle(t, h, tc)

			status := "ALIGNED"
			isStaticLiftable := staticCls.Admission == liftability.AdmissionLiftable
			oracleUnsafe := strings.HasPrefix(copyV, "DIVERGE") ||
				strings.HasPrefix(copyV, "refused") ||
				errV == "no-error-channel"

			if isStaticLiftable && oracleUnsafe {
				status = "SOUNDNESS_GAP"
				soundnessGaps = append(soundnessGaps, fmt.Sprintf("%s: static=Liftable vs oracle=(%s, %s)", tc.name, copyV, errV))
				if reason, known := knownGaps[tc.name]; known {
					status = "KNOWN_GAP"
					t.Logf("known soundness gap: %s", reason)
				} else {
					t.Errorf("soundness gap: static analyzer admits %s but GoCore reports copy=%s err=%s", tc.name, copyV, errV)
				}
			} else if !isStaticLiftable && !oracleUnsafe && !strings.HasPrefix(copyV, "unsupported") {
				status = "CONSERVATIVE"
			}

			row := fmt.Sprintf("%-30s | %-10s | %-30s | %-24s | %-16s | %s",
				tc.name, staticCls.Admission, staticCls.RefusalCode, copyV, errV, status)
			rows = append(rows, row)
			t.Logf("\n  static: admission=%s refusal=%q\n  violated: %v\n  oracle: copy=%s err=%s => %s",
				staticCls.Admission, staticCls.RefusalCode, violated, copyV, errV, status)
		})
	}

	t.Logf("\n=== Compiler (pkg/compiler/liftability) vs GoCore Oracle ===\n%-30s | %-10s | %-30s | %-24s | %-16s | %s\n%s\n%s",
		"Fixture/Cut", "Static", "RefusalCode", "GoCore copy-by-value", "GoCore error", "CrossCheck",
		strings.Repeat("-", 135),
		strings.Join(rows, "\n"))
	if len(soundnessGaps) > 0 {
		t.Logf("\nDetected soundness gaps:\n  - %s", strings.Join(soundnessGaps, "\n  - "))
	}
}

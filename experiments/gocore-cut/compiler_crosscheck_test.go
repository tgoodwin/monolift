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
	entryFns   []string // every probe in the fixture that reaches the cut
	cutFn      string   // empty => find method suffix on singleton-counter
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

// Deployment kinds the cross-check infers from the static result. Each kind
// selects the GoCore boundary preset that models how Monolift would deploy
// the cut.
const (
	deployReplicated = "replicated"
	deploySingleton  = "singleton"
)

// impliedDeployment reads the deployment kind from the static result. An
// operation that mutates its receiver needs one persistent remote instance;
// every other admitted operation is deployed as a stateless replica.
func impliedDeployment(cls liftability.Classification) string {
	for _, prop := range cls.Properties {
		if prop.PropertyID == liftability.PropertyContractReceiverReadOnly && prop.Verdict == liftability.VerdictViolate {
			return deploySingleton
		}
	}
	return deployReplicated
}

func oraclePreset(deployment string) string {
	if deployment == deploySingleton {
		return "singleton-copy"
	}
	return "copy-by-value"
}

// runGoCoreOracle compares ordinary execution with the boundary preset for
// the deployment kind across every probe. Static analysis judges the whole
// program, so the cut counts as diverging if any probe diverges.
func runGoCoreOracle(t *testing.T, h *testHarness, tc crossCheckCase, deployment string) (copyVerdict, errorVerdict string) {
	t.Helper()
	cutFn := tc.cutFn
	if cutFn == "" && tc.methodSuf != "" {
		cutFn = h.findMethodFuncID(t, tc.fixture, tc.methodSuf)
	}
	preset := oraclePreset(deployment)
	firstProbe := tc.entryFns[0]

	if tc.fixture == "unmodeled-io" {
		res := h.runCut(t, tc.fixture, firstProbe, cutFn, "failure-free", true)
		return fmt.Sprintf("unsupported(%s)", res.Status), "n/a"
	}

	if tc.fixture == "channel-boundary" {
		refused := h.runCut(t, tc.fixture, firstProbe, cutFn, preset, true)
		copyVerdict = fmt.Sprintf("refused(%s)", refused.Status)
	} else {
		var diverging []string
		status := ""
		for _, probe := range tc.entryFns {
			ordinary := h.runCut(t, tc.fixture, probe, cutFn, "failure-free", false)
			copied := h.runCut(t, tc.fixture, probe, cutFn, preset, false)
			if status == "" {
				status = ordinary.Footprint.Status
			}
			if !slices.Equal(ordinary.ProbeResults, copied.ProbeResults) {
				diverging = append(diverging, probe)
				status = ordinary.Footprint.Status
			}
		}
		if len(diverging) == 0 {
			copyVerdict = fmt.Sprintf("AGREE(%s)", status)
		} else {
			copyVerdict = fmt.Sprintf("DIVERGE(%s)", status)
			t.Logf("diverging probes under %s: %v", preset, diverging)
		}
	}

	errRun := h.runCut(t, tc.fixture, firstProbe, cutFn, "error-at-entry", false)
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
			entryFns: []string{"ProbeShift"}, cutFn: "Shift",
		},
		{
			name: "pointer-mutation/Mutate", fixture: "pointer-mutation",
			declName: "Mutate", surface: extract.SurfaceFunction, declKind: "func",
			entryFns: []string{"ProbeMutate"}, cutFn: "Mutate",
		},
		{
			name: "shared-global/Increment", fixture: "shared-global",
			declName: "Increment", surface: extract.SurfaceFunction, declKind: "func",
			entryFns: []string{"ProbeIncrement"}, cutFn: "Increment",
		},
		{
			name: "closure-mutation/RunClosure", fixture: "closure-mutation",
			declName: "RunClosure", surface: extract.SurfaceFunction, declKind: "func",
			entryFns: []string{"ProbeClosure"}, cutFn: "RunClosure",
		},
		{
			name: "singleton-counter/Increment", fixture: "singleton-counter",
			declName: "Counter", surface: extract.SurfaceStruct, declKind: "type",
			objectName: "(*Counter).Increment", methodSuf: "Increment",
			entryFns: []string{"ProbeCounter", "ProbeCounterCallerInit", "ProbeCounterDirectRead", "ProbeCounterRetryOnError"},
		},
		{
			name: "singleton-contained/Increment", fixture: "singleton-contained",
			declName: "Counter", surface: extract.SurfaceStruct, declKind: "type",
			objectName: "(*Counter).Increment", methodSuf: "Increment",
			entryFns: []string{"ProbeContainedCounter"},
		},
		{
			name: "nested-cuts/Shift", fixture: "nested-cuts",
			declName: "Shift", surface: extract.SurfaceFunction, declKind: "func",
			entryFns: []string{"ProbeRun"}, cutFn: "Shift",
		},
		{
			name: "nested-cuts/ApplyShift", fixture: "nested-cuts",
			declName: "ApplyShift", surface: extract.SurfaceFunction, declKind: "func",
			entryFns: []string{"ProbeRun"}, cutFn: "ApplyShift",
		},
		{
			name: "nested-cuts/Run", fixture: "nested-cuts",
			declName: "Run", surface: extract.SurfaceFunction, declKind: "func",
			entryFns: []string{"ProbeRun"}, cutFn: "Run",
		},
		{
			name: "unmodeled-io/LogAndShift", fixture: "unmodeled-io",
			declName: "LogAndShift", surface: extract.SurfaceFunction, declKind: "func",
			entryFns: []string{"ProbeLogAndShift"}, cutFn: "LogAndShift",
		},
		{
			name: "slice-aliasing/SumSlice", fixture: "slice-aliasing",
			declName: "SumSlice", surface: extract.SurfaceFunction, declKind: "func",
			entryFns: []string{"ProbeSliceRead"}, cutFn: "SumSlice",
		},
		{
			name: "slice-aliasing/BumpSlice", fixture: "slice-aliasing",
			declName: "BumpSlice", surface: extract.SurfaceFunction, declKind: "func",
			entryFns: []string{"ProbeSliceMutation"}, cutFn: "BumpSlice",
		},
		{
			name: "map-mutation/PutKey", fixture: "map-mutation",
			declName: "PutKey", surface: extract.SurfaceFunction, declKind: "func",
			entryFns: []string{"ProbeMapMutation"}, cutFn: "PutKey",
		},
		{
			name: "map-mutation/PutKeyErr", fixture: "map-mutation",
			declName: "PutKeyErr", surface: extract.SurfaceFunction, declKind: "func",
			entryFns: []string{"ProbeMapMutationErr"}, cutFn: "PutKeyErr",
		},
		{
			name: "pointer-mutation/MutateErr", fixture: "pointer-mutation",
			declName: "MutateErr", surface: extract.SurfaceFunction, declKind: "func",
			entryFns: []string{"ProbeMutateErr"}, cutFn: "MutateErr",
		},
		{
			name: "returned-pointer/MakePtr", fixture: "returned-pointer",
			declName: "MakePtr", surface: extract.SurfaceFunction, declKind: "func",
			entryFns: []string{"ProbeReturnedPtr"}, cutFn: "MakePtr",
		},
		{
			name: "channel-boundary/SendOne", fixture: "channel-boundary",
			declName: "SendOne", surface: extract.SurfaceFunction, declKind: "func",
			entryFns: []string{"ProbeChannel"}, cutFn: "SendOne",
		},
	}

	// knownGaps lists cuts the static analyzer admits even though GoCore shows
	// them diverging. Any other gap fails the test.
	knownGaps := map[string]string{
		"singleton-counter/Increment": "admission does not yet check singleton containment or startup state",
	}

	var rows []string
	var soundnessGaps []string

	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			staticCls, violated := runStaticLiftability(t, h.repoRoot, tc)
			deployment := impliedDeployment(staticCls)
			copyV, errV := runGoCoreOracle(t, h, tc, deployment)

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

			row := fmt.Sprintf("%-30s | %-10s | %-10s | %-30s | %-24s | %-16s | %s",
				tc.name, staticCls.Admission, deployment, staticCls.RefusalCode, copyV, errV, status)
			rows = append(rows, row)
			t.Logf("\n  static: admission=%s deployment=%s refusal=%q\n  violated: %v\n  oracle (%s): copy=%s err=%s => %s",
				staticCls.Admission, deployment, staticCls.RefusalCode, violated, oraclePreset(deployment), copyV, errV, status)
		})
	}

	t.Logf("\n=== Compiler (pkg/compiler/liftability) vs GoCore Oracle ===\n%-30s | %-10s | %-10s | %-30s | %-24s | %-16s | %s\n%s\n%s",
		"Fixture/Cut", "Static", "Deploy", "RefusalCode", "GoCore boundary", "GoCore error", "CrossCheck",
		strings.Repeat("-", 148),
		strings.Join(rows, "\n"))
	if len(soundnessGaps) > 0 {
		t.Logf("\nDetected soundness gaps:\n  - %s", strings.Join(soundnessGaps, "\n  - "))
	}
}

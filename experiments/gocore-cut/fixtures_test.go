package gocorecut_test

import (
	"encoding/json"
	"os"
	"os/exec"
	"path/filepath"
	"slices"
	"strings"
	"testing"
)

type funcList struct {
	Funcs   []string `json:"funcs"`
	Globals []string `json:"globals"`
}

type exitSnapshot struct {
	ReturnValueRoots     []string `json:"returnValueRoots"`
	CutExitReachable     []string `json:"cutExitReachable"`
	ContextExitReachable []string `json:"contextExitReachable"`
	EscapedToContext     []string `json:"escapedToContext"`
}

type footprintReport struct {
	Status                         string        `json:"status"`
	EntryNextAddr                  int           `json:"entryNextAddr"`
	CutLocalRoots                  []string      `json:"cutLocalRoots"`
	CutGlobalNames                 []string      `json:"cutGlobalNames"`
	CutGlobalRoots                 []string      `json:"cutGlobalRoots"`
	CutRoots                       []string      `json:"cutRoots"`
	ContextStackRoots              []string      `json:"contextStackRoots"`
	ContextGlobalNames             []string      `json:"contextGlobalNames"`
	ContextGlobalRoots             []string      `json:"contextGlobalRoots"`
	ContextRoots                   []string      `json:"contextRoots"`
	TransferRoots                  []string      `json:"transferRoots"`
	CutReachable                   []string      `json:"cutReachable"`
	ContextReachable               []string      `json:"contextReachable"`
	Shared                         []string      `json:"shared"`
	Reads                          []string      `json:"reads"`
	Writes                         []string      `json:"writes"`
	WritesOutsideTransfer          []string      `json:"writesOutsideTransfer"`
	ReadsFromContext               []string      `json:"readsFromContext"`
	WritesIntoContext              []string      `json:"writesIntoContext"`
	UnaccountedPreExistingAccesses []string      `json:"unaccountedPreExistingAccesses"`
	CutHasDynamicCallee            bool          `json:"cutHasDynamicCallee"`
	ContextHasDynamicCallee        bool          `json:"contextHasDynamicCallee"`
	Exit                           *exitSnapshot `json:"exit"`
}

type invocationReport struct {
	Index      int             `json:"index"`
	EntryStep  int             `json:"entryStep"`
	ReturnStep *int            `json:"returnStep"`
	Args       []string        `json:"args"`
	Results    []string        `json:"results"`
	Footprint  footprintReport `json:"footprint"`
}

type cutResult struct {
	Cut            string             `json:"cut"`
	Status         string             `json:"status"`
	PanicMessage   *string            `json:"panicMessage"`
	Message        string             `json:"message"`
	Hit            bool               `json:"hit"`
	EntryCount     int                `json:"entryCount"`
	ReturnObserved bool               `json:"returnObserved"`
	Boundary       string             `json:"boundary"`
	Steps          int                `json:"steps"`
	Transport      string             `json:"transport"`
	ProbeResults   []string           `json:"probeResults"`
	Footprint      footprintReport    `json:"footprint"`
	Invocations    []invocationReport `json:"invocations"`
}

type testHarness struct {
	repoRoot    string
	frontendBin string
	cutBin      string
	wires       map[string]string
	metas       map[string]funcList
}

func newTestHarness(t *testing.T) *testHarness {
	t.Helper()

	wd, err := os.Getwd()
	if err != nil {
		t.Fatalf("getwd: %v", err)
	}
	repoRoot := filepath.Clean(filepath.Join(wd, "..", ".."))
	cutBin := filepath.Join(wd, ".lake", "build", "bin", "monolift-cut")
	if _, err := os.Stat(cutBin); err != nil {
		t.Fatalf("monolift-cut binary missing at %s (run `cd experiments/gocore-cut && lake build monolift-cut`): %v", cutBin, err)
	}

	tmpDir := t.TempDir()
	frontendBin := filepath.Join(tmpDir, "nativefrontend")
	buildCmd := exec.Command("go", "build", "-o", frontendBin, ".")
	buildCmd.Dir = filepath.Join(repoRoot, "third_party", "golean", "tools", "nativefrontend")
	buildCmd.Env = append(os.Environ(), "GO111MODULE=off")
	if out, err := buildCmd.CombinedOutput(); err != nil {
		t.Fatalf("build nativefrontend: %v\n%s", err, out)
	}

	h := &testHarness{
		repoRoot:    repoRoot,
		frontendBin: frontendBin,
		cutBin:      cutBin,
		wires:       make(map[string]string),
		metas:       make(map[string]funcList),
	}

	fixtures := []string{
		"stateless",
		"pointer-mutation",
		"shared-global",
		"closure-mutation",
		"singleton-counter",
		"singleton-contained",
		"nested-cuts",
		"unmodeled-io",
		"slice-aliasing",
		"map-mutation",
		"returned-pointer",
		"channel-boundary",
	}
	for _, name := range fixtures {
		fixtureDir := filepath.Join(repoRoot, "testdata", "liftability", name)
		wirePath := filepath.Join(tmpDir, name+".wire.json")
		emitCmd := exec.Command(frontendBin, "-dir", fixtureDir, "-out", wirePath)
		emitCmd.Dir = filepath.Join(repoRoot, "third_party", "golean")
		emitCmd.Env = append(os.Environ(), "GOOS=linux", "GOARCH=amd64")
		if out, err := emitCmd.CombinedOutput(); err != nil {
			t.Fatalf("emit wire for %s: %v\n%s", name, err, out)
		}
		h.wires[name] = wirePath
		h.metas[name] = h.listFuncs(t, wirePath)
	}

	return h
}

func (h *testHarness) listFuncs(t *testing.T, wirePath string) funcList {
	t.Helper()
	cmd := exec.Command(h.cutBin, "run-with-cut", "--input", wirePath, "--list-funcs")
	out, err := cmd.CombinedOutput()
	if err != nil {
		t.Fatalf("list-funcs %s: %v\n%s", wirePath, err, out)
	}
	var meta funcList
	if err := json.Unmarshal(out, &meta); err != nil {
		t.Fatalf("unmarshal list-funcs: %v\n%s", err, out)
	}
	return meta
}

func (h *testHarness) runCut(t *testing.T, fixture, entryFn, cutFn, boundary string, expectError bool) cutResult {
	t.Helper()
	cmd := exec.Command(
		h.cutBin,
		"run-with-cut",
		"--input", h.wires[fixture],
		"--function", entryFn,
		"--cut", cutFn,
		"--boundary", boundary,
	)
	out, err := cmd.Output()
	if expectError {
		if err == nil {
			t.Fatalf("%s/%s: expected non-zero exit, got success:\n%s", fixture, cutFn, out)
		}
	} else if err != nil {
		var stderr string
		if ee, ok := err.(*exec.ExitError); ok {
			stderr = string(ee.Stderr)
		}
		t.Fatalf("%s/%s: monolift-cut failed: %v\nstdout:\n%s\nstderr:\n%s", fixture, cutFn, err, out, stderr)
	}

	lines := strings.Split(strings.TrimSpace(string(out)), "\n")
	if len(lines) == 0 || strings.TrimSpace(lines[len(lines)-1]) == "" {
		t.Fatalf("%s/%s: empty output", fixture, cutFn)
	}
	var res cutResult
	if err := json.Unmarshal([]byte(lines[len(lines)-1]), &res); err != nil {
		t.Fatalf("%s/%s: unmarshal cutResult: %v\nline: %s", fixture, cutFn, err, lines[len(lines)-1])
	}
	return res
}

func (h *testHarness) findMethodFuncID(t *testing.T, fixture, suffix string) string {
	t.Helper()
	var matches []string
	for _, fn := range h.metas[fixture].Funcs {
		if strings.HasSuffix(fn, suffix) {
			matches = append(matches, fn)
		}
	}
	if len(matches) != 1 {
		t.Fatalf("%s: expected 1 func ending with %q, got %v (all: %v)", fixture, suffix, matches, h.metas[fixture].Funcs)
	}
	return matches[0]
}

func assertNoUnaccountedAccesses(t *testing.T, res cutResult) {
	t.Helper()
	for _, inv := range res.Invocations {
		if len(inv.Footprint.UnaccountedPreExistingAccesses) != 0 {
			t.Errorf("invocation %d had unaccounted pre-existing accesses: %v",
				inv.Index, inv.Footprint.UnaccountedPreExistingAccesses)
		}
	}
}

func TestLiftabilityFixtures(t *testing.T) {
	h := newTestHarness(t)

	t.Run("stateless/Shift", func(t *testing.T) {
		res := h.runCut(t, "stateless", "ProbeShift", "Shift", "failure-free", false)
		if res.Status != "ok" || res.EntryCount != 1 || !res.ReturnObserved {
			t.Fatalf("unexpected run status: %+v", res)
		}
		if len(res.ProbeResults) != 1 || !strings.Contains(res.ProbeResults[0], "3") || !strings.Contains(res.ProbeResults[0], "7") {
			t.Fatalf("unexpected probeResults: %v", res.ProbeResults)
		}
		if res.Footprint.Status != "disjoint" {
			t.Fatalf("expected disjoint, got %q (shared=%v writesIntoContext=%v)",
				res.Footprint.Status, res.Footprint.Shared, res.Footprint.WritesIntoContext)
		}
		if len(res.Footprint.Shared) != 0 || len(res.Footprint.WritesIntoContext) != 0 {
			t.Fatalf("expected empty shared/writesIntoContext, got shared=%v writes=%v",
				res.Footprint.Shared, res.Footprint.WritesIntoContext)
		}
		assertNoUnaccountedAccesses(t, res)
	})

	t.Run("pointer-mutation/Mutate", func(t *testing.T) {
		res := h.runCut(t, "pointer-mutation", "ProbeMutate", "Mutate", "failure-free", false)
		if res.Status != "ok" || res.EntryCount != 1 {
			t.Fatalf("unexpected run status: %+v", res)
		}
		if len(res.ProbeResults) != 1 || !strings.Contains(res.ProbeResults[0], "1") {
			t.Fatalf("unexpected probeResults: %v", res.ProbeResults)
		}
		if res.Footprint.Status != "context-write" || len(res.Footprint.Shared) == 0 || len(res.Footprint.WritesIntoContext) == 0 {
			t.Fatalf("expected context-write with shared cell, got %+v", res.Footprint)
		}
		assertNoUnaccountedAccesses(t, res)
	})

	t.Run("shared-global/Increment", func(t *testing.T) {
		res := h.runCut(t, "shared-global", "ProbeIncrement", "Increment", "failure-free", false)
		if res.Status != "ok" || res.EntryCount != 1 {
			t.Fatalf("unexpected run status: %+v", res)
		}
		if len(res.ProbeResults) != 1 || !strings.Contains(res.ProbeResults[0], "1") {
			t.Fatalf("unexpected probeResults: %v", res.ProbeResults)
		}
		if !slices.Contains(res.Footprint.CutGlobalNames, "count") {
			t.Fatalf("expected count in cutGlobalNames, got %v", res.Footprint.CutGlobalNames)
		}
		if !slices.Contains(res.Footprint.ContextGlobalNames, "count") {
			t.Fatalf("expected count in contextGlobalNames, got %v", res.Footprint.ContextGlobalNames)
		}
		if res.Footprint.Status != "context-write" || len(res.Footprint.Shared) == 0 || len(res.Footprint.WritesIntoContext) == 0 {
			t.Fatalf("expected context-write on shared global, got %+v", res.Footprint)
		}
		assertNoUnaccountedAccesses(t, res)
	})

	t.Run("closure-mutation/RunClosure", func(t *testing.T) {
		res := h.runCut(t, "closure-mutation", "ProbeClosure", "RunClosure", "failure-free", false)
		if res.Status != "ok" || res.EntryCount != 1 {
			t.Fatalf("unexpected run status: %+v", res)
		}
		if len(res.ProbeResults) != 1 || !strings.Contains(res.ProbeResults[0], "1") {
			t.Fatalf("unexpected probeResults: %v", res.ProbeResults)
		}
		if res.Footprint.Status != "context-write" || len(res.Footprint.Shared) == 0 || len(res.Footprint.WritesIntoContext) == 0 {
			t.Fatalf("expected context-write on captured closure cell, got %+v", res.Footprint)
		}
		if !res.Footprint.CutHasDynamicCallee {
			t.Fatalf("expected cutHasDynamicCallee=true for closure callValue")
		}
		assertNoUnaccountedAccesses(t, res)
	})

	t.Run("singleton-counter/Increment", func(t *testing.T) {
		incFID := h.findMethodFuncID(t, "singleton-counter", "Increment")
		res := h.runCut(t, "singleton-counter", "ProbeCounter", incFID, "failure-free", false)
		if res.Status != "ok" || res.EntryCount != 2 || len(res.Invocations) != 2 {
			t.Fatalf("expected 2 invocations, got status=%s entryCount=%d len=%d",
				res.Status, res.EntryCount, len(res.Invocations))
		}
		if len(res.ProbeResults) != 1 || !strings.Contains(res.ProbeResults[0], "2") {
			t.Fatalf("unexpected probeResults: %v", res.ProbeResults)
		}
		for _, inv := range res.Invocations {
			if inv.Footprint.Status != "context-write" || len(inv.Footprint.Shared) == 0 || len(inv.Footprint.WritesIntoContext) == 0 {
				t.Fatalf("invocation %d: expected context-write on receiver cell, got %+v", inv.Index, inv.Footprint)
			}
		}
		assertNoUnaccountedAccesses(t, res)
	})

	for _, cutName := range []string{"Shift", "ApplyShift", "Run"} {
		t.Run("nested-cuts/"+cutName, func(t *testing.T) {
			res := h.runCut(t, "nested-cuts", "ProbeRun", cutName, "failure-free", false)
			if res.Status != "ok" || res.EntryCount != 1 {
				t.Fatalf("unexpected run status: %+v", res)
			}
			if len(res.ProbeResults) != 1 || !strings.Contains(res.ProbeResults[0], "3") || !strings.Contains(res.ProbeResults[0], "7") {
				t.Fatalf("unexpected probeResults: %v", res.ProbeResults)
			}
			if res.Footprint.Status != "disjoint" || len(res.Footprint.Shared) != 0 || len(res.Footprint.WritesIntoContext) != 0 {
				t.Fatalf("expected disjoint, got %+v", res.Footprint)
			}
			assertNoUnaccountedAccesses(t, res)
		})
	}

	t.Run("unmodeled-io/LogAndShift", func(t *testing.T) {
		res := h.runCut(t, "unmodeled-io", "ProbeLogAndShift", "LogAndShift", "failure-free", true)
		if res.Status != "unsupported" {
			t.Fatalf("expected unsupported status, got %q (msg=%q)", res.Status, res.Message)
		}
		if !strings.Contains(res.Message, "fmt.Println") {
			t.Fatalf("expected fmt.Println refusal message, got %q", res.Message)
		}
	})

	t.Run("shared-global/fail-at-entry", func(t *testing.T) {
		res := h.runCut(t, "shared-global", "ProbeIncrement", "Increment", "fail-at-entry", false)
		if res.Status != "boundary-failure" || res.EntryCount != 1 || res.ReturnObserved {
			t.Fatalf("unexpected fail-at-entry result: %+v", res)
		}
		if res.Footprint.Status != "overlap" {
			t.Fatalf("expected pre-entry overlap, got %q", res.Footprint.Status)
		}
		if !slices.Contains(res.Footprint.CutGlobalNames, "count") || !slices.Contains(res.Footprint.ContextGlobalNames, "count") {
			t.Fatalf("expected count in both global root sets, got cut=%v context=%v",
				res.Footprint.CutGlobalNames, res.Footprint.ContextGlobalNames)
		}
	})

	t.Run("pointer-mutation/fail-at-return", func(t *testing.T) {
		res := h.runCut(t, "pointer-mutation", "ProbeMutate", "Mutate", "fail-at-return", false)
		if res.Status != "boundary-failure" || res.EntryCount != 1 || !res.ReturnObserved {
			t.Fatalf("unexpected fail-at-return result: %+v", res)
		}
		if res.Footprint.Status != "context-write" || res.Footprint.Exit == nil {
			t.Fatalf("expected context-write with exit snapshot, got %+v", res.Footprint)
		}
	})
}

func TestCopyBoundaryDifferential(t *testing.T) {
	h := newTestHarness(t)

	// Disjoint cuts: ordinary and copy-by-value must produce identical probe results.
	agreeCases := []struct {
		name    string
		fixture string
		entry   string
		cut     string
	}{
		{"stateless/Shift", "stateless", "ProbeShift", "Shift"},
		{"nested-cuts/Shift", "nested-cuts", "ProbeRun", "Shift"},
		{"nested-cuts/ApplyShift", "nested-cuts", "ProbeRun", "ApplyShift"},
		{"nested-cuts/Run", "nested-cuts", "ProbeRun", "Run"},
	}
	for _, tc := range agreeCases {
		t.Run("agree/"+tc.name, func(t *testing.T) {
			ordinary := h.runCut(t, tc.fixture, tc.entry, tc.cut, "failure-free", false)
			copied := h.runCut(t, tc.fixture, tc.entry, tc.cut, "copy-by-value", false)
			if ordinary.Status != "ok" || copied.Status != "ok" {
				t.Fatalf("expected both ok, got ordinary=%q copied=%q", ordinary.Status, copied.Status)
			}
			if !slices.Equal(ordinary.ProbeResults, copied.ProbeResults) {
				t.Fatalf("expected identical probeResults, got ordinary=%v copied=%v",
					ordinary.ProbeResults, copied.ProbeResults)
			}
		})
	}

	// Shared-state cuts: copy-by-value must sever sharing and diverge from ordinary execution.
	incFID := h.findMethodFuncID(t, "singleton-counter", "Increment")
	divergeCases := []struct {
		name         string
		fixture      string
		entry        string
		cut          string
		wantOrdinary string
		wantCopied   string
	}{
		{"pointer-mutation/Mutate", "pointer-mutation", "ProbeMutate", "Mutate", "int 1 ", "int 0 "},
		{"shared-global/Increment", "shared-global", "ProbeIncrement", "Increment", "int 1 ", "int 0 "},
		{"closure-mutation/RunClosure", "closure-mutation", "ProbeClosure", "RunClosure", "int 1 ", "int 0 "},
		{"singleton-counter/Increment", "singleton-counter", "ProbeCounter", incFID, "int 2 ", "int 1 "},
	}
	for _, tc := range divergeCases {
		t.Run("diverge/"+tc.name, func(t *testing.T) {
			ordinary := h.runCut(t, tc.fixture, tc.entry, tc.cut, "failure-free", false)
			copied := h.runCut(t, tc.fixture, tc.entry, tc.cut, "copy-by-value", false)
			if ordinary.Status != "ok" || copied.Status != "ok" {
				t.Fatalf("expected both ok, got ordinary=%q copied=%q", ordinary.Status, copied.Status)
			}
			if slices.Equal(ordinary.ProbeResults, copied.ProbeResults) {
				t.Fatalf("expected divergence under copy-by-value, both returned %v", ordinary.ProbeResults)
			}
			if len(ordinary.ProbeResults) != 1 || !strings.Contains(ordinary.ProbeResults[0], tc.wantOrdinary) {
				t.Fatalf("unexpected ordinary probeResults: %v (want substring %q)", ordinary.ProbeResults, tc.wantOrdinary)
			}
			if len(copied.ProbeResults) != 1 || !strings.Contains(copied.ProbeResults[0], tc.wantCopied) {
				t.Fatalf("unexpected copied probeResults: %v (want substring %q)", copied.ProbeResults, tc.wantCopied)
			}
		})
	}

	// Strict RPC policy refuses closures crossing the boundary.
	t.Run("refuse/closure-no-closures", func(t *testing.T) {
		res := h.runCut(t, "closure-mutation", "ProbeClosure", "RunClosure", "copy-no-closures", true)
		if res.Status != "unsupported" || !strings.Contains(res.Message, "closure") {
			t.Fatalf("expected unsupported closure refusal, got status=%q msg=%q", res.Status, res.Message)
		}
	})
}

func TestFailureBoundarySemantics(t *testing.T) {
	h := newTestHarness(t)

	// Shift has no `error` return slot: delivering a boundary error must fail closed.
	t.Run("nested-cuts/Shift/no-error-channel", func(t *testing.T) {
		res := h.runCut(t, "nested-cuts", "ProbeRun", "Shift", "error-at-entry", false)
		if res.Status != "no-error-channel" {
			t.Fatalf("expected no-error-channel for Shift, got status=%q", res.Status)
		}
	})

	// Run returns (Point, error): ProbeRun panics on err != nil.
	for _, boundary := range []string{"error-at-entry", "error-at-return"} {
		t.Run("nested-cuts/Run/panic/"+boundary, func(t *testing.T) {
			res := h.runCut(t, "nested-cuts", "ProbeRun", "Run", boundary, false)
			if res.Status != "panic" {
				t.Fatalf("expected panic when ProbeRun receives boundary error, got status=%q", res.Status)
			}
			if res.PanicMessage == nil || !strings.Contains(*res.PanicMessage, "boundary failure") {
				t.Fatalf("expected boundary failure panic message, got %v", res.PanicMessage)
			}
		})

		// ProbeRunHandleError handles err != nil and returns sentinel Point{-1, -1}.
		t.Run("nested-cuts/Run/handled/"+boundary, func(t *testing.T) {
			res := h.runCut(t, "nested-cuts", "ProbeRunHandleError", "Run", boundary, false)
			if res.Status != "ok" {
				t.Fatalf("expected ok when caller handles boundary error, got status=%q panic=%v",
					res.Status, res.PanicMessage)
			}
			if len(res.ProbeResults) != 1 || !strings.Contains(res.ProbeResults[0], "-1") {
				t.Fatalf("expected sentinel Point{-1, -1}, got %v", res.ProbeResults)
			}
		})
	}
}

func TestSingletonBoundarySemantics(t *testing.T) {
	h := newTestHarness(t)
	incFID := h.findMethodFuncID(t, "singleton-counter", "Increment")

	// Contained singleton: ProbeCounter never directly touches counter.n outside
	// Increment, so singleton-copy preserves the exact result (2) while stateless
	// copy-by-value diverges (1).
	t.Run("singleton-counter/contained-preserved", func(t *testing.T) {
		ordinary := h.runCut(t, "singleton-counter", "ProbeCounter", incFID, "failure-free", false)
		singleton := h.runCut(t, "singleton-counter", "ProbeCounter", incFID, "singleton-copy", false)
		if ordinary.Status != "ok" || singleton.Status != "ok" {
			t.Fatalf("expected both ok, got ordinary=%q singleton=%q", ordinary.Status, singleton.Status)
		}
		if !slices.Equal(ordinary.ProbeResults, singleton.ProbeResults) {
			t.Fatalf("expected singleton-copy to preserve ProbeCounter, got ordinary=%v singleton=%v",
				ordinary.ProbeResults, singleton.ProbeResults)
		}
		if len(singleton.ProbeResults) != 1 || !strings.Contains(singleton.ProbeResults[0], "int 2 ") {
			t.Fatalf("expected 2 from singleton-copy, got %v", singleton.ProbeResults)
		}
	})

	// Broken containment: caller reads counter.n directly after Increment().
	// Ordinary returns 1, while singleton-copy updates the remote receiver so the
	// caller's local counter.n stays 0.
	t.Run("singleton-counter/direct-read-diverges", func(t *testing.T) {
		ordinary := h.runCut(t, "singleton-counter", "ProbeCounterDirectRead", incFID, "failure-free", false)
		singleton := h.runCut(t, "singleton-counter", "ProbeCounterDirectRead", incFID, "singleton-copy", false)
		if ordinary.Status != "ok" || singleton.Status != "ok" {
			t.Fatalf("expected both ok, got ordinary=%q singleton=%q", ordinary.Status, singleton.Status)
		}
		if !strings.Contains(ordinary.ProbeResults[0], "int 1 ") || !strings.Contains(singleton.ProbeResults[0], "int 0 ") {
			t.Fatalf("expected ordinary=1 singleton=0, got ordinary=%v singleton=%v",
				ordinary.ProbeResults, singleton.ProbeResults)
		}
	})

	// Caller-built initial state: the remote singleton starts from its own zero
	// value instead of copying the caller's object, so it never sees n=5.
	// Ordinary returns 7, singleton-copy returns 2.
	t.Run("singleton-counter/caller-init-diverges", func(t *testing.T) {
		ordinary := h.runCut(t, "singleton-counter", "ProbeCounterCallerInit", incFID, "failure-free", false)
		singleton := h.runCut(t, "singleton-counter", "ProbeCounterCallerInit", incFID, "singleton-copy", false)
		if ordinary.Status != "ok" || singleton.Status != "ok" {
			t.Fatalf("expected both ok, got ordinary=%q singleton=%q", ordinary.Status, singleton.Status)
		}
		if !strings.Contains(ordinary.ProbeResults[0], "int 7 ") || !strings.Contains(singleton.ProbeResults[0], "int 2 ") {
			t.Fatalf("expected ordinary=7 singleton=2, got ordinary=%v singleton=%v",
				ordinary.ProbeResults, singleton.ProbeResults)
		}
	})

	// Shared-state cuts still diverge under singleton-copy when the caller reads
	// the mutated pointer or global directly.
	t.Run("shared-global/still-diverges-under-singleton", func(t *testing.T) {
		ordinary := h.runCut(t, "shared-global", "ProbeIncrement", "Increment", "failure-free", false)
		singleton := h.runCut(t, "shared-global", "ProbeIncrement", "Increment", "singleton-copy", false)
		if !strings.Contains(ordinary.ProbeResults[0], "int 1 ") || !strings.Contains(singleton.ProbeResults[0], "int 0 ") {
			t.Fatalf("expected ordinary=1 singleton=0, got ordinary=%v singleton=%v",
				ordinary.ProbeResults, singleton.ProbeResults)
		}
	})

	// Retry after lost request (error-at-entry-once) vs lost reply after execution
	// (error-at-return-once): lost request + retry produces 1; lost reply + retry
	// duplicates the increment on the remote singleton and produces 2.
	t.Run("singleton-counter/lost-request-vs-lost-reply", func(t *testing.T) {
		lostReq := h.runCut(t, "singleton-counter", "ProbeCounterRetryOnError", incFID, "singleton-error-at-entry-once", false)
		lostRep := h.runCut(t, "singleton-counter", "ProbeCounterRetryOnError", incFID, "singleton-error-at-return-once", false)
		if lostReq.Status != "ok" || lostRep.Status != "ok" {
			t.Fatalf("expected both ok, got lostReq=%q lostRep=%q", lostReq.Status, lostRep.Status)
		}
		if lostReq.EntryCount != 2 || lostRep.EntryCount != 2 {
			t.Fatalf("expected 2 invocations (fail + retry), got lostReq=%d lostRep=%d",
				lostReq.EntryCount, lostRep.EntryCount)
		}
		if !strings.Contains(lostReq.ProbeResults[0], "int 1 ") {
			t.Fatalf("expected lost-request+retry = 1, got %v", lostReq.ProbeResults)
		}
		if !strings.Contains(lostRep.ProbeResults[0], "int 2 ") {
			t.Fatalf("expected lost-reply+retry = 2 (duplicate effect), got %v", lostRep.ProbeResults)
		}
	})
}

func TestDataGraphEdgeCases(t *testing.T) {
	h := newTestHarness(t)

	// Subslice with non-zero offset: read-only agrees under copy-by-value; write diverges.
	t.Run("slice-aliasing/read-agrees", func(t *testing.T) {
		ordinary := h.runCut(t, "slice-aliasing", "ProbeSliceRead", "SumSlice", "failure-free", false)
		copied := h.runCut(t, "slice-aliasing", "ProbeSliceRead", "SumSlice", "copy-by-value", false)
		if !slices.Equal(ordinary.ProbeResults, copied.ProbeResults) || !strings.Contains(copied.ProbeResults[0], "int 5 ") {
			t.Fatalf("expected both 5, got ordinary=%v copied=%v", ordinary.ProbeResults, copied.ProbeResults)
		}
		assertNoUnaccountedAccesses(t, ordinary)
	})

	t.Run("slice-aliasing/mutation-diverges", func(t *testing.T) {
		ordinary := h.runCut(t, "slice-aliasing", "ProbeSliceMutation", "BumpSlice", "failure-free", false)
		copied := h.runCut(t, "slice-aliasing", "ProbeSliceMutation", "BumpSlice", "copy-by-value", false)
		if ordinary.Footprint.Status != "context-write" {
			t.Fatalf("expected context-write on subslice write, got %+v", ordinary.Footprint)
		}
		assertNoUnaccountedAccesses(t, ordinary)
		if !strings.Contains(ordinary.ProbeResults[0], "int 99 ") || !strings.Contains(copied.ProbeResults[0], "int 2 ") {
			t.Fatalf("expected ordinary=99 copied=2, got ordinary=%v copied=%v", ordinary.ProbeResults, copied.ProbeResults)
		}
	})

	// Shared map payload mutation diverges under copy-by-value.
	t.Run("map-mutation/PutKey", func(t *testing.T) {
		ordinary := h.runCut(t, "map-mutation", "ProbeMapMutation", "PutKey", "failure-free", false)
		copied := h.runCut(t, "map-mutation", "ProbeMapMutation", "PutKey", "copy-by-value", false)
		if ordinary.Footprint.Status != "context-write" {
			t.Fatalf("expected context-write on map mutation, got %+v", ordinary.Footprint)
		}
		assertNoUnaccountedAccesses(t, ordinary)
		if !strings.Contains(ordinary.ProbeResults[0], "int 42 ") || !strings.Contains(copied.ProbeResults[0], "int 1 ") {
			t.Fatalf("expected ordinary=42 copied=1, got ordinary=%v copied=%v", ordinary.ProbeResults, copied.ProbeResults)
		}
	})

	// Cut-allocated returned pointer: disjoint at entry, escapes at exit, agrees under copy-by-value.
	t.Run("returned-pointer/MakePtr", func(t *testing.T) {
		ordinary := h.runCut(t, "returned-pointer", "ProbeReturnedPtr", "MakePtr", "failure-free", false)
		copied := h.runCut(t, "returned-pointer", "ProbeReturnedPtr", "MakePtr", "copy-by-value", false)
		if ordinary.Footprint.Status != "disjoint" {
			t.Fatalf("expected disjoint at entry, got %+v", ordinary.Footprint)
		}
		if ordinary.Footprint.Exit == nil || len(ordinary.Footprint.Exit.EscapedToContext) == 0 {
			t.Fatalf("expected non-empty escapedToContext at exit, got %+v", ordinary.Footprint.Exit)
		}
		assertNoUnaccountedAccesses(t, ordinary)
		if !slices.Equal(ordinary.ProbeResults, copied.ProbeResults) || !strings.Contains(copied.ProbeResults[0], "int 42 ") {
			t.Fatalf("expected both 42, got ordinary=%v copied=%v", ordinary.ProbeResults, copied.ProbeResults)
		}
	})

	// Channel crossing a cut: refused fail-closed under copy-by-value.
	t.Run("channel-boundary/refuse-copy", func(t *testing.T) {
		ordinary := h.runCut(t, "channel-boundary", "ProbeChannel", "SendOne", "failure-free", false)
		if !strings.Contains(ordinary.ProbeResults[0], "int 7 ") {
			t.Fatalf("expected ordinary=7, got %v", ordinary.ProbeResults)
		}
		if len(ordinary.Footprint.Shared) == 0 {
			t.Fatalf("expected channel cell in shared roots, got %+v", ordinary.Footprint)
		}
		assertNoUnaccountedAccesses(t, ordinary)

		refused := h.runCut(t, "channel-boundary", "ProbeChannel", "SendOne", "copy-by-value", true)
		if refused.Status != "unsupported" || !strings.Contains(refused.Message, "channel") {
			t.Fatalf("expected unsupported channel refusal, got status=%q msg=%q", refused.Status, refused.Message)
		}
	})
}

package engine

import (
	"math"
	"reflect"
	"testing"
)

func TestCandidateIndexPreservesWindowOrder(t *testing.T) {
	names := []string{"docker", "git", "go", "编译", "cat", "kubernetes", ""}
	index := newCommandCandidateIndex(commandRuneCandidatesFromStrings(names))
	for _, tt := range []struct {
		name     string
		command  string
		distance int
		want     []string
	}{
		{"partial window", "gti", 2, []string{"go", "编译", "git", "cat"}},
		{"unicode length", "本日", 0, []string{"go", "编译"}},
		{"empty name", "", 0, []string{""}},
		{"below range", "x", 0, nil},
		{"above range", "very-long-command", 1, nil},
		{"full window", "gti", math.MaxInt, names},
		{"unlimited", "gti", -1, names},
	} {
		t.Run(tt.name, func(t *testing.T) {
			var got []string
			for _, candidate := range index.candidatesFor(tt.command, tt.distance) {
				got = append(got, candidate.name)
			}
			if !reflect.DeepEqual(got, tt.want) {
				t.Fatalf("candidatesFor(%q, %d) = %q, want %q", tt.command, tt.distance, got, tt.want)
			}
		})
	}
}

func TestCandidateIndexWindowDoesNotAllocate(t *testing.T) {
	index := newCommandCandidateIndex(commandRuneCandidatesFromStrings([]string{"go", "git", "docker", "kubectl", "kubernetes"}))
	var candidates []commandRuneCandidate
	allocs := testing.AllocsPerRun(100, func() {
		candidates = index.candidatesFor("gti", 2)
	})
	if len(candidates) != 2 || allocs != 0 {
		t.Fatalf("window returned %d candidates with %g allocations, want 2 candidates and zero allocations", len(candidates), allocs)
	}
}

func BenchmarkCandidateIndexWindow(b *testing.B) {
	index := newCommandCandidateIndex(commandRuneCandidatesFromStrings([]string{"go", "git", "docker", "kubectl", "kubernetes"}))
	b.ReportAllocs()
	for b.Loop() {
		index.candidatesFor("gti", 2)
	}
}

package commands

import (
	"reflect"
	"testing"

	"github.com/yuluo-yx/typo/internal/utils"
)

func TestMergeChildTokensPreservesOrderAndOwnership(t *testing.T) {
	sets := [][]string{nil, {"a"}, {"a", "c"}, {"b", "d"}, {"", "a", "z"}, {"编译", "运行"}}
	for _, primaryNames := range sets {
		for _, fallbackNames := range sets {
			primary := tokenMergeFixture(primaryNames)
			fallback := tokenMergeFixture(fallbackNames)
			want := utils.MergeUniqueStrings(primaryNames, fallbackNames...)
			if len(primaryNames) == 0 {
				want = append([]string(nil), fallbackNames...)
			}
			got := mergeChildTokens(primary, fallback)
			if !reflect.DeepEqual(got, want) {
				t.Fatalf("mergeChildTokens(%q, %q) = %q, want %q", primaryNames, fallbackNames, got, want)
			}
			if len(got) > 0 {
				got[0] = "mutated"
				if !reflect.DeepEqual(primary.childTokens(), primaryNames) || !reflect.DeepEqual(fallback.childTokens(), fallbackNames) {
					t.Fatal("mutating returned tokens changed a source tree")
				}
			}
		}
	}
}

func tokenMergeFixture(names []string) *TreeNode {
	node := &TreeNode{Children: make(map[string]*TreeNode, len(names))}
	for _, name := range names {
		node.Children[name] = &TreeNode{}
	}
	node.refreshChildTokens()
	return node
}

func BenchmarkMergeChildTokens(b *testing.B) {
	primary := tokenMergeFixture([]string{"checkout", "commit", "push", "status"})
	fallback := builtinTreeForTool("git")
	b.ReportAllocs()
	for b.Loop() {
		mergeChildTokens(primary, fallback)
	}
}

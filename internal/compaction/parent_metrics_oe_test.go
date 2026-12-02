package compaction

import (
	"testing"

	"github.com/basekick-labs/arc/internal/metrics"
)

// The compaction subprocess's metrics are never scraped, so the parent must
// count each attempt itself (upstream #1343). Counters are process-global, so
// the test asserts deltas.
func TestRecordAttemptMetricsCountsInParent(t *testing.T) {
	read := func() (total, success, failed int64) {
		s := metrics.Get().Snapshot()
		return s["compaction_jobs_total"].(int64), s["compaction_jobs_success"].(int64), s["compaction_jobs_failed"].(int64)
	}
	t0, s0, f0 := read()

	recordAttemptMetrics(true, false, &SubprocessJobResult{Success: true, FilesCompacted: 3, BytesBefore: 300, BytesAfter: 100})
	recordAttemptMetrics(false, false, &SubprocessJobResult{Error: "boom"})
	recordAttemptMetrics(false, false, nil) // subprocess crashed: no result
	recordAttemptMetrics(false, true, nil)  // cycle cancelled

	t1, s1, f1 := read()
	if got := t1 - t0; got != 4 {
		t.Errorf("jobs_total delta = %d, want 4", got)
	}
	if got := s1 - s0; got != 1 {
		t.Errorf("jobs_success delta = %d, want 1", got)
	}
	if got := f1 - f0; got != 2 {
		t.Errorf("jobs_failed delta = %d, want 2 (interrupted is neither)", got)
	}
}

//go:build linux && cgo

package memtrim

/*
#include <stdio.h>
#include <stdlib.h>
#ifdef __GLIBC__
#include <malloc.h>

// arc_malloc_info_xml captures glibc's malloc_info(3) XML into a
// heap-allocated C string (caller frees). malloc_info reports aggregate
// across ALL arenas — unlike mallinfo2, which covers only the main arena
// and would therefore under-report on a process with MALLOC_ARENA_MAX>1.
// Returns NULL on failure.
static char *arc_malloc_info_xml(void) {
	char *buf = NULL;
	size_t size = 0;
	FILE *f = open_memstream(&buf, &size);
	if (f == NULL) {
		return NULL;
	}
	if (malloc_info(0, f) != 0) {
		fclose(f);
		free(buf);
		return NULL;
	}
	fclose(f);
	return buf;
}
#else
// musl, uClibc, and other Linux libcs do not provide malloc_trim/malloc_info.
// Treat as no-ops so cgo builds on Alpine etc. still compile.
static int malloc_trim(size_t pad) { (void)pad; return 0; }
static char *arc_malloc_info_xml(void) { return NULL; }
#endif
*/
import "C"

import (
	"encoding/xml"
	"sync/atomic"
	"time"
	"unsafe"
)

// minTrimInterval throttles ReleaseToOS so concurrent retention/delete/compaction
// callers can't serialize the process under glibc's allocator lock.
const minTrimInterval = 30 * time.Second

// processStart anchors the throttle to the monotonic clock so wall-clock
// adjustments (NTP steps, daylight saving, manual `date` changes) cannot
// cause the throttle window to misbehave.
var processStart = time.Now()

// lastTrimNanos stores nanoseconds since processStart (monotonic).
var lastTrimNanos atomic.Int64

// ReleaseToOS asks glibc to return free heap pages to the OS via malloc_trim(0).
// debug.FreeOSMemory only releases Go-managed memory; CGo allocations from the
// DuckDB httpfs extension live in glibc arenas that need an explicit trim.
//
// Throttled to once per minTrimInterval across the whole process. Calls that
// arrive inside the window return false without invoking the C function.
// On non-glibc Linux libcs (musl, uClibc) the C call is a stub and always
// returns 0; outside Linux see memtrim_other.go.
func ReleaseToOS() bool {
	now := time.Since(processStart).Nanoseconds()
	last := lastTrimNanos.Load()
	// last==0 means "never fired" — that's not a real moment in monotonic
	// time on a process that has been alive for any nonzero duration, so
	// we treat it as eligible.
	if last != 0 && now-last < int64(minTrimInterval) {
		return false
	}
	if !lastTrimNanos.CompareAndSwap(last, now) {
		return false
	}
	return C.malloc_trim(0) == 1
}

// MallocStats is a snapshot of glibc allocator accounting aggregated across
// all arenas (from malloc_info). On non-glibc libcs Available is false and the
// byte fields are zero.
type MallocStats struct {
	SystemBytes uint64 // total address space obtained from the OS (all arenas + mmap)
	InUseBytes  uint64 // SystemBytes minus free (fastbin + rest) — the live working set
	FreeBytes   uint64 // freed-but-retained chunks (fastbin + rest); candidate for malloc_trim
	MmapBytes   uint64 // memory served via mmap (large allocations)
	Available   bool   // false if malloc_info is unavailable (musl/uClibc) or parse failed
}

// mallocInfoXML maps the top-level (direct-child) <total>/<system> elements of
// glibc's malloc_info output. Per-arena <heap> blocks contain their own
// <total>/<system>, but encoding/xml only binds direct children to these
// fields, so we get the process-wide aggregate that glibc emits at the end.
type mallocInfoXML struct {
	Totals  []mallocInfoEntry `xml:"total"`
	Systems []mallocInfoEntry `xml:"system"`
}

type mallocInfoEntry struct {
	Type string `xml:"type,attr"`
	Size uint64 `xml:"size,attr"`
}

// MallocInfo returns a glibc allocator snapshot via malloc_info(3). This is the
// instrumentation counterpart to ReleaseToOS: it lets operators graph whether
// the resident climb is live working set (InUse) or freed-but-retained pages
// (Free, which malloc_trim can return), distinguishing a real leak from
// allocator retention without attaching a debugger.
func MallocInfo() MallocStats {
	cstr := C.arc_malloc_info_xml()
	if cstr == nil {
		return MallocStats{}
	}
	defer C.free(unsafe.Pointer(cstr))

	var parsed mallocInfoXML
	if err := xml.Unmarshal([]byte(C.GoString(cstr)), &parsed); err != nil {
		return MallocStats{}
	}

	stats := MallocStats{Available: true}
	var fast, rest uint64
	for _, t := range parsed.Totals {
		switch t.Type {
		case "fast":
			fast = t.Size
		case "rest":
			rest = t.Size
		case "mmap":
			stats.MmapBytes = t.Size
		}
	}
	for _, s := range parsed.Systems {
		if s.Type == "current" {
			stats.SystemBytes = s.Size
		}
	}
	stats.FreeBytes = fast + rest
	if stats.SystemBytes > stats.FreeBytes {
		stats.InUseBytes = stats.SystemBytes - stats.FreeBytes
	}
	return stats
}

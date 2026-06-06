//go:build !(linux && cgo)

package memtrim

// ReleaseToOS is a no-op outside Linux+cgo. The bug it addresses (glibc malloc
// arenas holding pages after CGo frees) does not exist on darwin's allocator.
func ReleaseToOS() bool { return false }

// MallocStats mirrors the Linux type; Available is always false off Linux+cgo.
type MallocStats struct {
	SystemBytes uint64
	InUseBytes  uint64
	FreeBytes   uint64
	MmapBytes   uint64
	Available   bool
}

// MallocInfo returns an empty (unavailable) snapshot outside Linux+cgo.
func MallocInfo() MallocStats { return MallocStats{} }

#pragma once
// Sampling profiler. Every ms: where is the main thread, in which script line and in which engine function? Off unless
// the environment variable BOULDERCAT_PROBE=<file> is set. BOULDERCAT_PROBE_US=<interval in us, default 1000>.
#include <cstdint>

constexpr int BC_DEPTH = 14; // script layers per sample
constexpr int BC_RETURNS = 10; // return addresses in the executable per sample

struct BcSample {
	uint32_t t_ms;
	uint16_t n; // script layers
	uint16_t k; // return addresses
	uint64_t rip;
	void *f[BC_DEPTH];
	int32_t l[BC_DEPTH];
	uint32_t r[BC_RETURNS]; // relative to the base of the executable
};

// Reads the script stack. Called while the main thread is suspended: only read, no locks, no allocations.
typedef void (*BcReader)(BcSample &r_m);

bool bc_probe_begin(BcReader p_read); // on the main thread; false if the profiler is off
BcSample *bc_probe_pause(uint32_t &r_count); // on the main thread: read samples
void bc_probe_resume(); // on the main thread: empty the buffer and measure again
void bc_probe_end();
uint64_t bc_probe_base();
uint64_t bc_probe_lost();

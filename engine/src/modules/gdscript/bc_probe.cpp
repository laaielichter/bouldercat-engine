#include "bc_probe.h"

#include <cstdio>
#include <cstdlib>

static constexpr uint32_t BC_MAX = 200000; // 200 s without a pause; 48 MB, only when the profiler is on
static BcSample *bc_m = nullptr;
static volatile uint32_t bc_n = 0;
static volatile bool bc_wait = false;
static uint64_t bc_lost = 0;
static BcReader bc_read_scripts = nullptr;
static uint64_t bc_exe0 = 0; // base of the executable
static uint64_t bc_txt0 = 0; // code of the executable
static uint64_t bc_txt1 = 0;
static uint64_t bc_stack = 0; // end of the stack of the main thread

uint64_t bc_probe_base() { return bc_exe0; }
uint64_t bc_probe_lost() { return bc_lost; }

// Is there a CALL right before this address? Then it's a real return address and not a stray function pointer.
static inline bool bc_after_call(uint64_t p_address) {
	const uint8_t *b = (const uint8_t *)p_address;
	if (b[-5] == 0xE8) { // call rel32
		return true;
	}
	// call through register or memory: FF /2, with 0, 1 or 4 bytes of displacement and sometimes a SIB byte
	return (b[-2] == 0xFF && (b[-1] & 0x38) == 0x10) || (b[-3] == 0xFF && (b[-2] & 0x38) == 0x10) || (b[-4] == 0xFF && (b[-3] & 0x38) == 0x10) || (b[-6] == 0xFF && (b[-5] & 0x38) == 0x10) || (b[-7] == 0xFF && (b[-6] & 0x38) == 0x10);
}

// The main thread is suspended. Values on its stack that point to code right after a CALL are return addresses,
// sometimes an old one of an earlier call. No frame pointers or unwind data are needed this way, and there is no lock
// that can get stuck.
static void bc_sample(uint32_t p_ms, uint64_t p_rip, uint64_t p_rsp) {
	if (bc_wait) {
		return;
	}
	const uint32_t i = bc_n;
	if (i >= BC_MAX) {
		bc_lost++;
		return;
	}
	BcSample &m = bc_m[i];
	m.t_ms = p_ms;
	m.rip = p_rip;
	m.n = 0;
	m.k = 0;
	bc_read_scripts(m);
	const uint64_t *s = (const uint64_t *)((p_rsp + 7) & ~uint64_t(7));
	for (int j = 0; j < 400 && m.k < BC_RETURNS && (uint64_t)(s + j + 1) <= bc_stack; j++) {
		if (s[j] >= bc_txt0 + 8 && s[j] < bc_txt1 && bc_after_call(s[j])) {
			m.r[m.k++] = uint32_t(s[j] - bc_exe0);
		}
	}
	bc_n = i + 1;
}

BcSample *bc_probe_pause(uint32_t &r_count) {
	bc_wait = true;
	r_count = bc_n;
	return bc_m;
}

void bc_probe_resume() {
	bc_n = 0;
	bc_wait = false;
}

#ifdef _WIN32

#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#undef IGNORE // Also a name in gdscript_warning.h, which follows in a build with scu_build=yes.

static HANDLE bc_main = nullptr;
static HANDLE bc_thread = nullptr;
static volatile bool bc_stop = false;
static long bc_us = 1000;

static DWORD WINAPI bc_loop(LPVOID) {
	SetThreadPriority(GetCurrentThread(), THREAD_PRIORITY_TIME_CRITICAL);
	LARGE_INTEGER f, t0, now;
	QueryPerformanceFrequency(&f);
	QueryPerformanceCounter(&t0);
	// 2 = CREATE_WAITABLE_TIMER_HIGH_RESOLUTION (Windows 10 1803 and later)
	HANDLE clock = CreateWaitableTimerExW(nullptr, nullptr, 2, TIMER_ALL_ACCESS);
	while (!bc_stop) {
		if (clock) {
			LARGE_INTEGER w;
			w.QuadPart = -(LONGLONG)bc_us * 10;
			SetWaitableTimer(clock, &w, 0, nullptr, nullptr, FALSE);
			WaitForSingleObject(clock, 100);
		} else {
			Sleep(1);
		}
		QueryPerformanceCounter(&now);
		alignas(16) CONTEXT c;
		c.ContextFlags = CONTEXT_CONTROL;
		if (SuspendThread(bc_main) == (DWORD)-1) {
			continue;
		}
		if (GetThreadContext(bc_main, &c)) { // wait until the thread is really suspended
			bc_sample(uint32_t((now.QuadPart - t0.QuadPart) * 1000 / f.QuadPart), c.Rip, c.Rsp);
		}
		ResumeThread(bc_main);
	}
	if (clock) {
		CloseHandle(clock);
	}
	return 0;
}

bool bc_probe_begin(BcReader p_read) {
	if (!getenv("BOULDERCAT_PROBE") || bc_m) {
		return bc_m != nullptr;
	}
	if (getenv("BOULDERCAT_PROBE_US")) {
		bc_us = atol(getenv("BOULDERCAT_PROBE_US"));
	}
	bc_m = (BcSample *)calloc(BC_MAX, sizeof(BcSample));
	if (!bc_m) {
		return false;
	}
	bc_read_scripts = p_read;
	bc_exe0 = (uint64_t)GetModuleHandleW(nullptr);
	const IMAGE_NT_HEADERS *nt = (const IMAGE_NT_HEADERS *)(bc_exe0 + ((const IMAGE_DOS_HEADER *)bc_exe0)->e_lfanew);
	bc_txt0 = bc_exe0 + nt->OptionalHeader.BaseOfCode;
	bc_txt1 = bc_txt0 + nt->OptionalHeader.SizeOfCode;
	bc_stack = (uint64_t)((const NT_TIB *)NtCurrentTeb())->StackBase;
	DuplicateHandle(GetCurrentProcess(), GetCurrentThread(), GetCurrentProcess(), &bc_main, THREAD_SUSPEND_RESUME | THREAD_GET_CONTEXT | THREAD_QUERY_INFORMATION, FALSE, 0);
	bc_thread = CreateThread(nullptr, 0, bc_loop, nullptr, 0, nullptr);
	return true;
}

void bc_probe_end() {
	bc_stop = true;
	if (bc_thread) {
		WaitForSingleObject(bc_thread, 1000);
		CloseHandle(bc_thread);
		CloseHandle(bc_main);
		bc_thread = nullptr;
	}
}

#elif defined(__linux__) && defined(__x86_64__)

#include <pthread.h>
#include <signal.h>
#include <sys/syscall.h>
#include <time.h>
#include <ucontext.h>
#include <unistd.h>

extern "C" char __executable_start;
extern "C" char etext;
static timespec bc_t0;
static timer_t bc_timer;

static void bc_signal(int, siginfo_t *, void *p_ctx) {
	timespec now;
	clock_gettime(CLOCK_MONOTONIC, &now);
	const ucontext_t *u = (const ucontext_t *)p_ctx;
	bc_sample(uint32_t((now.tv_sec - bc_t0.tv_sec) * 1000 + (now.tv_nsec - bc_t0.tv_nsec) / 1000000), u->uc_mcontext.gregs[REG_RIP], u->uc_mcontext.gregs[REG_RSP]);
}

bool bc_probe_begin(BcReader p_read) {
	if (!getenv("BOULDERCAT_PROBE") || bc_m) {
		return bc_m != nullptr;
	}
	const long us = getenv("BOULDERCAT_PROBE_US") ? atol(getenv("BOULDERCAT_PROBE_US")) : 1000;
	bc_m = (BcSample *)calloc(BC_MAX, sizeof(BcSample));
	if (!bc_m) {
		return false;
	}
	bc_read_scripts = p_read;
	bc_exe0 = bc_txt0 = (uint64_t)&__executable_start;
	bc_txt1 = (uint64_t)&etext;
	pthread_attr_t a;
	void *layer = nullptr;
	size_t measure = 0;
	pthread_getattr_np(pthread_self(), &a);
	pthread_attr_getstack(&a, &layer, &measure);
	pthread_attr_destroy(&a);
	bc_stack = (uint64_t)layer + measure;
	clock_gettime(CLOCK_MONOTONIC, &bc_t0);
	struct sigaction sa = {};
	sa.sa_flags = SA_RESTART | SA_SIGINFO;
	sa.sa_sigaction = bc_signal;
	sigaction(SIGPROF, &sa, nullptr);
	sigevent se = {};
	se.sigev_notify = SIGEV_THREAD_ID;
	se.sigev_signo = SIGPROF;
	se._sigev_un._tid = (pid_t)syscall(SYS_gettid);
	timer_create(CLOCK_MONOTONIC, &se, &bc_timer);
	itimerspec it = {};
	it.it_interval.tv_nsec = it.it_value.tv_nsec = us * 1000;
	timer_settime(bc_timer, 0, &it, nullptr);
	return true;
}

void bc_probe_end() {
	timer_delete(bc_timer);
}

#else

bool bc_probe_begin(BcReader) { return false; }
void bc_probe_end() {}

#endif

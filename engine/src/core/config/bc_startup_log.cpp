/**************************************************************************/
/*  bc_startup_log.cpp                                                    */
/**************************************************************************/
/*  Part of Bouldercat Engine, not of Godot Engine. MIT license.          */
/**************************************************************************/

#include "bc_startup_log.h"

#include "core/os/os.h"
#include "core/string/print_string.h"
#include "core/variant/variant.h"

#include <atomic>

#ifdef WINDOWS_ENABLED
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#endif

struct BcStartupMark {
	const char *name;
	double ms;
	double number;
	std::atomic<bool> ready;
};

static const int AT_MOST = 48;
static BcStartupMark marks[AT_MOST];
static std::atomic<int> count{ 0 };
static std::atomic<bool> reported{ false };

static bool _enabled() {
	static const bool enabled = OS::get_singleton()->get_environment("BOULDERCAT_STARTUP_LOG") == "1";
	return enabled;
}

static double _since_start() {
#ifdef WINDOWS_ENABLED
	FILETIME made, finish, core, user, now;
	if (GetProcessTimes(GetCurrentProcess(), &made, &finish, &core, &user)) {
		GetSystemTimePreciseAsFileTime(&now);
		const uint64_t a = (uint64_t(made.dwHighDateTime) << 32) | made.dwLowDateTime;
		const uint64_t b = (uint64_t(now.dwHighDateTime) << 32) | now.dwLowDateTime;
		return (b - a) / 10000.0;
	}
#endif
	return OS::get_singleton()->get_ticks_usec() / 1000.0;
}

void BcStartup::mark(const char *p_name, double p_number) {
	if (reported || !_enabled()) {
		return;
	}
	const int i = count.fetch_add(1);
	if (i >= AT_MOST) {
		return;
	}
	marks[i].name = p_name;
	marks[i].ms = _since_start();
	marks[i].number = p_number;
	marks[i].ready = true;
}

void BcStartup::ready() {
	if (reported) {
		return;
	}
	mark("first frame");
	reported = true;
	if (!_enabled()) {
		return;
	}
	for (int i = 0; i < MIN((int)count, AT_MOST); i++) {
		if (marks[i].ready) {
			print_line(vformat("BCSTARTUP %7.1f ms %s%s", marks[i].ms, marks[i].name, marks[i].number != 0.0 ? vformat(" (%.1f)", marks[i].number) : String()));
		}
	}
}

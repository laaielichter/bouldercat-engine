/**************************************************************************/
/*  bc_memory.cpp                                                         */
/**************************************************************************/
/*  Part of Bouldercat Engine, not of Godot Engine. MIT license.          */
/**************************************************************************/

#ifdef BC_MIMALLOC_ENABLED

#include "core/typedefs.h"

#include "bc_memory.h"

#ifdef WINDOWS_ENABLED
#include <windows.h>
#endif

#include <cstdio>
#include <cstring>

namespace BcMemory {

uint8_t choice = 0;

// This runs for every allocation, so without any help from the engine itself.
static bool disabled(const wchar_t *p_name_wide, const char *p_name) {
#ifdef WINDOWS_ENABLED
	wchar_t value[4] = {};
	return GetEnvironmentVariableW(p_name_wide, value, 4) > 0 && value[0] == L'0';
#else
	const char *value = getenv(p_name);
	return value && value[0] == '0';
#endif
}

// Only in the checking build (bc_mimalloc_check=yes, which turns show_errors on): everything mimalloc finds wrong goes
// to bouldercat_memory.log next to the executable, with the address of the caller.
static void report(const char *p_text, void *p_arg) {
#ifdef WINDOWS_ENABLED
	static HANDLE file = INVALID_HANDLE_VALUE;
	if (file == INVALID_HANDLE_VALUE) {
		file = CreateFileW(L"bouldercat_memory.log", FILE_APPEND_DATA, FILE_SHARE_READ, nullptr, CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
	}
	if (file == INVALID_HANDLE_VALUE) {
		return;
	}
	DWORD written = 0;
	WriteFile(file, p_text, DWORD(strlen(p_text)), &written, nullptr);
	if (strstr(p_text, "double free") || strstr(p_text, "corrupt") || strstr(p_text, "overflow") || strstr(p_text, "invalid")) {
		void *stack[40];
		const USHORT count = CaptureStackBackTrace(0, 40, stack, nullptr);
		const uintptr_t begin = uintptr_t(GetModuleHandleW(nullptr));
		char line[32];
		for (USHORT i = 0; i < count; i++) {
			const int length = snprintf(line, sizeof(line), " +0x%llx", (unsigned long long)(uintptr_t(stack[i]) - begin));
			WriteFile(file, line, DWORD(length), &written, nullptr);
		}
		WriteFile(file, "\n", 1, &written, nullptr);
	}
#endif
}

void choose() {
	const bool fast_memory = !disabled(L"BOULDERCAT_MEMORY", "BOULDERCAT_MEMORY");
	if (fast_memory) {
		if (mi_option_is_enabled(mi_option_show_errors)) {
			mi_register_output(report, nullptr);
			mi_option_set(mi_option_max_errors, 200);
		}
		// Free memory is returned to the system after one second: asking for it again within that time then costs nothing.
		mi_option_set(mi_option_purge_delay, 1000);
		// After every 10,000 requests that didn't succeed right away, mimalloc looked for empty places in all pages of the thread.
		// With a large world in memory that took 2 to 3 ms in one frame. Empty pages also become free without that round, as soon
		// as something of the same size is asked for. So now once per million, the most that mimalloc allows.
		if (!disabled(L"BOULDERCAT_MEMORY_CALM", "BOULDERCAT_MEMORY_CALM")) {
			mi_option_set(mi_option_generic_collect, 1000000);
		}
	}
	choice = fast_memory ? 2 : 1;
}

} // namespace BcMemory

#endif // BC_MIMALLOC_ENABLED

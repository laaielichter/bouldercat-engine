/**************************************************************************/
/*  bc_cores.cpp                                                          */
/**************************************************************************/
/*  Part of Bouldercat Engine, not of Godot Engine. MIT license.          */
/**************************************************************************/

#ifdef WINDOWS_ENABLED

#include "core/os/bc_cores.h"

#include "core/config/bc_switch.h"
#include "core/os/os.h"
#include "core/string/print_string.h"
#include "core/templates/local_vector.h"
#include "core/variant/variant.h"

#include <windows.h>

namespace {

bool configured = false;
DWORD_PTR background_cores = 0; // Cores for background work; 0 if that switch is off.
DWORD_PTR large_cache = 0; // Logical processors that share the largest L3 cache.
DWORD_PTR all = 0;

// Finds the group of processors with the largest L3 cache. Only answers when there is a clear difference: two equal core
// groups (a regular Ryzen) or a single cache (Intel, Ryzen with one core group) are left alone.
DWORD_PTR find_large_cache() {
	DWORD length = 0;
	GetLogicalProcessorInformationEx(RelationCache, nullptr, &length);
	if (length == 0) {
		return 0;
	}
	LocalVector<uint8_t> data;
	data.resize(length);
	if (!GetLogicalProcessorInformationEx(RelationCache, reinterpret_cast<SYSTEM_LOGICAL_PROCESSOR_INFORMATION_EX *>(data.ptr()), &length)) {
		return 0;
	}

	DWORD largest = 0;
	DWORD smallest = 0xFFFFFFFF;
	DWORD_PTR mask = 0;
	for (DWORD place = 0; place < length;) {
		const SYSTEM_LOGICAL_PROCESSOR_INFORMATION_EX *block = reinterpret_cast<const SYSTEM_LOGICAL_PROCESSOR_INFORMATION_EX *>(data.ptr() + place);
		if (block->Relationship == RelationCache && block->Cache.Level == 3) {
			if (block->Cache.GroupMask.Group != 0) {
				return 0; // More than 64 logical processors: not meant for that.
			}
			if (block->Cache.CacheSize > largest) {
				largest = block->Cache.CacheSize;
				mask = block->Cache.GroupMask.Mask;
			}
			smallest = MIN(smallest, block->Cache.CacheSize);
		}
		place += block->Size;
	}
	return largest >= smallest * 2ull ? mask : 0;
}

int count_up(DWORD_PTR p_mask) {
	int output = 0;
	for (; p_mask; p_mask &= p_mask - 1) {
		output++;
	}
	return output;
}

// CPU sets are a preference per thread, apart from the mask of the process. A thread without its own preference follows
// that of the process, so the threads of the graphics driver do too.
typedef BOOL(WINAPI *CpuSetInfo)(void *, ULONG, PULONG, HANDLE, ULONG);
typedef BOOL(WINAPI *CpuSetSetter)(HANDLE, const ULONG *, ULONG);
CpuSetSetter set_thread = nullptr;
LocalVector<ULONG> sets_shader; // Empty: not available.
DWORD_PTR shader_prepass = 0; // Mask of the process when there is no batch of shaders.
DWORD_PTR shader_wide = 0;

} // namespace

void BcCores::begin() {
	BcSwitch cores("cores", true);
	if (!cores.enabled()) {
		return;
	}

	DWORD_PTR proc = 0;
	if (!GetProcessAffinityMask(GetCurrentProcess(), &proc, &all)) {
		return;
	}
	large_cache = find_large_cache() & all;
	if (count_up(large_cache) < 8) {
		large_cache = 0;
		return;
	}
	configured = true;

	BcSwitch behind("background_cores", false);
	background_cores = behind.enabled() ? all & ~large_cache : 0;

	SetProcessAffinityMask(GetCurrentProcess(), large_cache | background_cores);
	if (GetPriorityClass(GetCurrentProcess()) == NORMAL_PRIORITY_CLASS) {
		SetPriorityClass(GetCurrentProcess(), HIGH_PRIORITY_CLASS);
	}
	role(ROLE_MAIN);
}

void BcCores::role(Role p_role) {
	if (!configured) {
		return;
	}
	if (p_role != ROLE_WORK) {
		SetThreadPriority(GetCurrentThread(), THREAD_PRIORITY_ABOVE_NORMAL);
	}
	if (background_cores) {
		SetThreadAffinityMask(GetCurrentThread(), large_cache);
	}
}

void BcCores::to_background_cores(bool p_background) {
	static thread_local bool is_behind = false;
	if (!background_cores || is_behind == p_background) {
		return;
	}
	is_behind = p_background;
	SetThreadAffinityMask(GetCurrentThread(), p_background ? background_cores : large_cache);
}

int BcCores::count() {
	return configured ? count_up(large_cache) : 0;
}

int BcCores::count_background_cores() {
	return count_up(background_cores);
}

int BcCores::shader_cores_begin() {
	if (background_cores || !BcSwitch("shader_cores", true).enabled()) {
		return 0; // With "background_cores" those threads are there already.
	}
	DWORD_PTR proc = 0;
	DWORD_PTR machine = 0;
	if (!GetProcessAffinityMask(GetCurrentProcess(), &proc, &machine)) {
		return 0;
	}
	const DWORD_PTR cache = find_large_cache() & machine;
	const DWORD_PTR rest = machine & ~cache;
	if (count_up(cache) < 8 || count_up(rest) < 8 || proc != cache) {
		return 0; // Only if the program is exactly on the cores with the large cache.
	}

	HMODULE kernel = GetModuleHandleW(L"kernel32.dll");
	CpuSetInfo info = reinterpret_cast<CpuSetInfo>(reinterpret_cast<void *>(GetProcAddress(kernel, "GetSystemCpuSetInformation")));
	CpuSetSetter set_process = reinterpret_cast<CpuSetSetter>(reinterpret_cast<void *>(GetProcAddress(kernel, "SetProcessDefaultCpuSets")));
	set_thread = reinterpret_cast<CpuSetSetter>(reinterpret_cast<void *>(GetProcAddress(kernel, "SetThreadSelectedCpuSets")));
	if (!info || !set_process || !set_thread) {
		return 0;
	}
	ULONG length = 0;
	info(nullptr, 0, &length, GetCurrentProcess(), 0);
	if (length == 0) {
		return 0;
	}
	LocalVector<uint8_t> data;
	data.resize(length);
	if (!info(data.ptr(), length, &length, GetCurrentProcess(), 0)) {
		return 0;
	}
	LocalVector<ULONG> sets_cache;
	LocalVector<ULONG> sets_rest;
	for (ULONG place = 0; place + sizeof(SYSTEM_CPU_SET_INFORMATION) <= length;) {
		const SYSTEM_CPU_SET_INFORMATION *block = reinterpret_cast<const SYSTEM_CPU_SET_INFORMATION *>(data.ptr() + place);
		if (block->Size == 0) {
			break;
		}
		if (block->Type == CpuSetInformation && block->CpuSet.Group == 0) {
			const DWORD_PTR bit = DWORD_PTR(1) << block->CpuSet.LogicalProcessorIndex;
			if (cache & bit) {
				sets_cache.push_back(block->CpuSet.Id);
			} else if (rest & bit) {
				sets_rest.push_back(block->CpuSet.Id);
			}
		}
		place += block->Size;
	}
	if (int(sets_cache.size()) != count_up(cache) || int(sets_rest.size()) != count_up(rest) || !set_process(GetCurrentProcess(), sets_cache.ptr(), sets_cache.size())) {
		return 0;
	}
	sets_shader = sets_rest;
	shader_prepass = cache;
	shader_wide = machine;
	return sets_shader.size();
}

void BcCores::shader_cores_thread() {
	if (!sets_shader.is_empty()) {
		set_thread(GetCurrentThread(), sets_shader.ptr(), sets_shader.size());
	}
}

void BcCores::shader_cores_open(bool p_open) {
	if (!sets_shader.is_empty()) {
		SetProcessAffinityMask(GetCurrentProcess(), p_open ? shader_wide : shader_prepass);
	}
}

#endif // WINDOWS_ENABLED

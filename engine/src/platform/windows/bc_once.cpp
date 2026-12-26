// std::call_once for clang builds that link MinGW-GCC's libstdc++.
//
// That library keeps these two per-thread variables in emulated TLS, clang uses native TLS, so the
// names never meet and the link fails. mutex.o in libstdc++.a is their only user, and defining all
// three symbols here keeps it out of the link.

#if defined(__MINGW32__) && defined(__clang__)

#include <mutex>

namespace std {
__thread void *__once_callable;
__thread void (*__once_call)();

extern "C" void __once_proxy() {
	void (*call)() = __once_call;
	__once_call = nullptr;
	call();
}
} // namespace std

#endif

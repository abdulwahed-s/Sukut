// Windows on ARM only: Microsoft's delay-load helper, built from the source that comes with the compiler.
// It expects the narrow Windows names and Microsoft's own intrinsics.
#undef UNICODE
#undef _UNICODE
#include <cstdint>
#include <arm_neon.h>
#include <delayhlp.cpp>

// The defaults of delayimp.lib: no hooks, and each address is unprotected alone while it is written.
extern "C" {
const PfnDliHook __pfnDliNotifyHook2 = nullptr;
const PfnDliHook __pfnDliFailureHook2 = nullptr;
const BOOL __bChangeProtectionOfWholeDloadSection = FALSE;
}

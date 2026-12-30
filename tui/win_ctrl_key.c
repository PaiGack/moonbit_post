/*
 * Detect whether the physical Ctrl key is currently held down.
 *
 * Some Windows terminals encode Ctrl+Enter as a plain CR, dropping the Ctrl
 * modifier bit. The TUI uses this helper to disambiguate that case.
 *
 * The stub is compiled on every platform so moon.pkg needs no platform-specific
 * link flags; non-Windows builds simply report "not held".
 */
#include <stdint.h>

#ifdef _WIN32
#include <windows.h>

#if defined(_MSC_VER)
#pragma comment(lib, "user32.lib")
#endif

int32_t mpost_ctrl_key_held(void) {
  return (int32_t)GetAsyncKeyState(VK_CONTROL);
}
#else
int32_t mpost_ctrl_key_held(void) {
  return 0;
}
#endif

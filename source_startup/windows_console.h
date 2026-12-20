#ifndef WITTY_SOURCE_STARTUP_WINDOWS_CONSOLE_H
#define WITTY_SOURCE_STARTUP_WINDOWS_CONSOLE_H
#if defined(_WIN32)
#include <windows.h>
#include <stdio.h>
static int witty_windows_std_handle_valid(DWORD id) {
    HANDLE handle = GetStdHandle(id);
    return handle != NULL && handle != INVALID_HANDLE_VALUE && GetFileType(handle) != FILE_TYPE_UNKNOWN;
}
static void witty_windows_report_launch_error(const WCHAR *message) {
    if (!witty_windows_std_handle_valid(STD_ERROR_HANDLE)) {
        MessageBoxW(NULL, message, L"Witty", MB_OK | MB_ICONERROR);
    }
}
/* The executable uses the GUI subsystem, so a terminal does not give it a
 * console. Keep inherited (redirected) handles; otherwise write CLI output to
 * the console of the parent process, if there is one. */
static void witty_windows_attach_parent_console(void) {
    int out_valid = witty_windows_std_handle_valid(STD_OUTPUT_HANDLE);
    int err_valid = witty_windows_std_handle_valid(STD_ERROR_HANDLE);
    if ((out_valid && err_valid) || !AttachConsole(ATTACH_PARENT_PROCESS)) return;
    HANDLE console = CreateFileW(L"CONOUT$", GENERIC_READ | GENERIC_WRITE,
        FILE_SHARE_READ | FILE_SHARE_WRITE, NULL, OPEN_EXISTING, 0, NULL);
    if (console == INVALID_HANDLE_VALUE) return;
    if (!out_valid) {
        SetStdHandle(STD_OUTPUT_HANDLE, console);
        freopen("CONOUT$", "w", stdout);
    }
    if (!err_valid) {
        SetStdHandle(STD_ERROR_HANDLE, console);
        freopen("CONOUT$", "w", stderr);
    }
}
#else
static void witty_windows_attach_parent_console(void) {}
#endif
#endif

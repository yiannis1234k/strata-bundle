/*
 * Strata SteamWebHelper CEF 126 Wrapper (Windows x64, statically linked)
 * Built with: x86_64-w64-mingw32-gcc -municode -O2 -static -lshell32 -mwindows
 *
 * Prepends `--disable-gpu --single-process` directly to `steamwebhelper_real.exe`
 * so Steam's CEF 126 UI renders visibly via CPU Skia on macOS Wine 11 instead of
 * painting a solid black window.
 */
#ifndef UNICODE
#define UNICODE
#endif
#ifndef _UNICODE
#define _UNICODE
#endif

#include <windows.h>
#include <stdio.h>
#include <stdlib.h>
#include <wchar.h>

#define EXTRA_FLAGS_SUFFIX \
    L"--disable-gpu --disable-gpu-compositing --single-process " \
    L"--disable-features=IsolateOrigins,site-per-process,SpareRendererForSitePerProcess"
#define REAL_BINARY L"steamwebhelper_real.exe"

static const wchar_t *args_tail(void) {
    const wchar_t *cmd = GetCommandLineW();
    if (!cmd) return L"";
    int in_quotes = 0;
    while (*cmd) {
        wchar_t c = *cmd;
        if (c == L'"') in_quotes = !in_quotes;
        else if (c == L' ' && !in_quotes) break;
        ++cmd;
    }
    while (*cmd == L' ') ++cmd;
    return cmd;
}

int wmain(void) {
    wchar_t self_path[MAX_PATH * 2];
    DWORD len = GetModuleFileNameW(NULL, self_path, (DWORD)(sizeof(self_path) / sizeof(wchar_t)));
    if (len == 0 || len >= (sizeof(self_path) / sizeof(wchar_t)) - 32) {
        return 1;
    }

    wchar_t *slash = wcsrchr(self_path, L'\\');
    if (!slash) slash = wcsrchr(self_path, L'/');
    if (!slash) return 1;

    wchar_t real_path[MAX_PATH * 2];
    size_t dir_len = (size_t)(slash - self_path + 1);
    wcsncpy(real_path, self_path, dir_len);
    real_path[dir_len] = L'\0';
    wcscat(real_path, REAL_BINARY);

    const wchar_t *tail = args_tail();
    size_t cap = wcslen(real_path) + wcslen(EXTRA_FLAGS_SUFFIX) + wcslen(tail) + 16;
    wchar_t *cmdline = (wchar_t *)calloc(cap, sizeof(wchar_t));
    if (!cmdline) return 1;

    /* Append flags AFTER Steam's args so Chromium's last-flag-wins rule overrides
       --valve-enable-site-isolation and any GPU flags Steam passes. */
    _snwprintf(cmdline, cap, L"\"%ls\" %ls %ls", real_path, tail, EXTRA_FLAGS_SUFFIX);

    STARTUPINFOW si;
    PROCESS_INFORMATION pi;
    ZeroMemory(&si, sizeof(si));
    si.cb = sizeof(si);
    ZeroMemory(&pi, sizeof(pi));

    BOOL ok = CreateProcessW(
        real_path,
        cmdline,
        NULL,
        NULL,
        TRUE,
        0,
        NULL,
        NULL,
        &si,
        &pi
    );

    free(cmdline);
    if (!ok) return 1;

    WaitForSingleObject(pi.hProcess, INFINITE);
    DWORD exitCode = 0;
    GetExitCodeProcess(pi.hProcess, &exitCode);
    CloseHandle(pi.hThread);
    CloseHandle(pi.hProcess);
    return (int)exitCode;
}

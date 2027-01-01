/*
 * Strata SteamWebHelper CEF Wrapper (Windows x64)
 * Fixes the Wine 11 + CEF 126 solid black window bug on Apple Silicon macOS
 * by injecting --disable-gpu --disable-gpu-compositing --disable-gpu-sandbox
 * --no-sandbox --single-process directly into steamwebhelper_real.exe.
 */
#define UNICODE
#define _UNICODE
#include <windows.h>
#include <wchar.h>
#include <stdlib.h>

static int has_flag(const wchar_t *cmd, const wchar_t *flag) {
    return wcsstr(cmd, flag) != NULL;
}

int WINAPI wWinMain(HINSTANCE hInstance, HINSTANCE hPrevInstance, LPWSTR lpCmdLine, int nCmdShow) {
    (void)hInstance; (void)hPrevInstance; (void)lpCmdLine; (void)nCmdShow;

    wchar_t selfPath[MAX_PATH * 2];
    DWORD len = GetModuleFileNameW(NULL, selfPath, (DWORD)(sizeof(selfPath) / sizeof(wchar_t)));
    if (len == 0 || len >= (sizeof(selfPath) / sizeof(wchar_t)) - 32) {
        return 1;
    }

    /* Build path to sibling steamwebhelper_real.exe */
    wchar_t *lastSlash = wcsrchr(selfPath, L'\\');
    if (!lastSlash) lastSlash = wcsrchr(selfPath, L'/');
    if (!lastSlash) return 1;

    wchar_t realPath[MAX_PATH * 2];
    size_t dirLen = (size_t)(lastSlash - selfPath + 1);
    wcsncpy(realPath, selfPath, dirLen);
    realPath[dirLen] = L'\0';
    wcscat(realPath, L"steamwebhelper_real.exe");

    /* Extract original arguments after argv[0] */
    const wchar_t *origCmd = GetCommandLineW();
    const wchar_t *args = origCmd;
    if (*args == L'"') {
        args++;
        while (*args && *args != L'"') args++;
        if (*args == L'"') args++;
    } else {
        while (*args && *args != L' ' && *args != L'\t') args++;
    }
    while (*args == L' ' || *args == L'\t') args++;

    int isChildSubprocess = has_flag(args, L"--type=");

    size_t bufChars = wcslen(realPath) + wcslen(args) + 512;
    wchar_t *newCmd = (wchar_t *)calloc(bufChars, sizeof(wchar_t));
    if (!newCmd) return 1;

    wcscat(newCmd, L"\"");
    wcscat(newCmd, realPath);
    wcscat(newCmd, L"\"");

    if (*args) {
        wcscat(newCmd, L" ");
        wcscat(newCmd, args);
    }

    /* Inject CEF 126 software-rendering flags for macOS Wine 11 */
    if (!has_flag(args, L"--disable-gpu"))
        wcscat(newCmd, L" --disable-gpu");
    if (!has_flag(args, L"--disable-gpu-compositing"))
        wcscat(newCmd, L" --disable-gpu-compositing");
    if (!has_flag(args, L"--disable-gpu-sandbox"))
        wcscat(newCmd, L" --disable-gpu-sandbox");
    if (!has_flag(args, L"--no-sandbox"))
        wcscat(newCmd, L" --no-sandbox");
    if (!isChildSubprocess && !has_flag(args, L"--single-process"))
        wcscat(newCmd, L" --single-process");

    STARTUPINFOW si;
    PROCESS_INFORMATION pi;
    ZeroMemory(&si, sizeof(si));
    si.cb = sizeof(si);
    ZeroMemory(&pi, sizeof(pi));

    BOOL ok = CreateProcessW(
        realPath,
        newCmd,
        NULL,
        NULL,
        TRUE,
        0,
        NULL,
        NULL,
        &si,
        &pi
    );

    free(newCmd);
    if (!ok) return 1;

    WaitForSingleObject(pi.hProcess, INFINITE);
    DWORD exitCode = 0;
    GetExitCodeProcess(pi.hProcess, &exitCode);
    CloseHandle(pi.hThread);
    CloseHandle(pi.hProcess);
    return (int)exitCode;
}

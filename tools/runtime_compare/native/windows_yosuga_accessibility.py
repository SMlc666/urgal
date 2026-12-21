"""Bounded Windows accessibility hints for the launch-owned Yosuga Title.

The native runner, not this helper, owns and brackets the game process.
This does not issue input, invoke accessibility patterns, or attest clicks.
"""
from contextlib import contextmanager
import ctypes as C
from ctypes import wintypes as W
import os
from pathlib import Path
import subprocess

from native.windows_game_input import foreground_owned_client


# Standard Windows .NET UIA provider only. Never query Name, coordinates or
# a desktop root. Expose only a fixed outcome, not the provider's raw tree.
_PROBE = r"""
$ErrorActionPreference = 'Stop'
try {
    Add-Type -AssemblyName UIAutomationClient
    Add-Type -AssemblyName UIAutomationTypes
    $A = [System.Windows.Automation.AutomationElement]
    $walker = [System.Windows.Automation.TreeWalker]::ControlViewWalker
    $button = [System.Windows.Automation.ControlType]::Button
    function Census {
        $root = $A::FromHandle([IntPtr]$ExpectedWindow)
        if ($null -eq $root) { return @{status="owner_unavailable"} }
        $owner = $root.GetCurrentPropertyValue($A::ProcessIdProperty, $true)
        if ($owner -isnot [int] -or $owner -ne $ExpectedPid -or
            $root.GetCurrentPropertyValue($A::NativeWindowHandleProperty, $true) -ne $ExpectedWindow) {
            return @{status="owner_unavailable"}
        }
        $queue = New-Object 'System.Collections.Generic.Queue[Object]'
        $queue.Enqueue(@($root, 0))
        $scheduled = 1
        $ids = @{}
        $keys = @{}
        while ($queue.Count -gt 0) {
            $entry = $queue.Dequeue()
            $node = $entry[0]
            $depth = $entry[1]
            $process = $node.GetCurrentPropertyValue($A::ProcessIdProperty, $true)
            if ($process -isnot [int] -or $process -ne $ExpectedPid) {
                return @{status="owner_unavailable"}
            }
            if ($depth -gt 0) {
                $id = $node.GetCurrentPropertyValue($A::AutomationIdProperty, $true)
                $alias = if ($id -is [string] -and $id -ceq 'ID_CONFIG') { 'config' }
                         elseif ($id -is [string] -and $id -ceq 'ID_CONTINUE') { 'continue' }
                if ($alias) {
                    if ($ids.ContainsKey($alias)) { return @{status="ambiguous_id"} }
                    $ids[$alias] = $true
                    $role = $node.GetCurrentPropertyValue($A::ControlTypeProperty, $true)
                    $enabled = $node.GetCurrentPropertyValue($A::IsEnabledProperty, $true)
                    $offscreen = $node.GetCurrentPropertyValue($A::IsOffscreenProperty, $true)
                    if ($role -isnot [System.Windows.Automation.ControlType] -or $role.Id -ne $button.Id -or
                        $enabled -isnot [bool] -or $offscreen -isnot [bool] -or !$enabled -or $offscreen) {
                        return @{status="properties_unavailable"}
                    }
                    $runtime = @($node.GetRuntimeId())
                    if ($runtime.Length -lt 1 -or $runtime.Length -gt 32) {
                        return @{status="properties_unavailable"}
                    }
                    foreach ($part in $runtime) {
                        if ($part -isnot [int]) { return @{status="properties_unavailable"} }
                    }
                    $keys[$alias] = ($runtime -join ':')
                }
            }
            for ($child = $walker.GetFirstChild($node); $null -ne $child; $child = $walker.GetNextSibling($child)) {
                if ($depth -ge 6 -or $scheduled -ge 64) { return @{status="tree_limit"} }
                $queue.Enqueue(@($child, $depth + 1))
                $scheduled++
            }
        }
        if ($keys.Count -ne 2 -or $keys.config -ceq $keys.continue) { return @{status="no_supported_pair"} }
        return @{status="pair"; key=($keys.config + '|' + $keys.continue)}
    }
    $first = Census
    $second = Census
    if ($first.status -cne $second.status -or $first.key -cne $second.key) {
        [Console]::WriteLine('provider_changed')
    } else {
        [Console]::WriteLine($first.status)
    }
} catch {
    [Console]::WriteLine('provider_unavailable')
}
"""
STATUSES = frozenset({"pair", "owner_unavailable", "ambiguous_id", "properties_unavailable",
                      "tree_limit", "no_supported_pair", "provider_changed", "provider_unavailable"})


def snapshot(pid, window, timeout):
    """Read only the bound foreground HWND, never invoke a provider action."""
    if (type(pid) is not int or not 0 < pid < 2**32
            or type(window) is not int or not 0 < window < 2**63
            or foreground_owned_client(pid) != window):
        return "owner_unavailable"
    if timeout <= 0:
        return "provider_timeout"
    try:
        powershell = Path(os.environ["SystemRoot"]) / "System32/WindowsPowerShell/v1.0/powershell.exe"
        command = f"$ExpectedPid = {pid}; $ExpectedWindow = [Int64]{window};\n" + _PROBE
        run = subprocess.run(
            [str(powershell), "-NoLogo", "-NoProfile", "-NonInteractive", "-Command", command],
            stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
            timeout=min(timeout, 8), creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0))
        if run.returncode or len(run.stdout) > 64:
            return "provider_unavailable"
        result = run.stdout.decode("ascii").strip()
        return result if result in STATUSES else "provider_unavailable"
    except subprocess.TimeoutExpired:  # run() kills and waits for its own worker.
        return "provider_timeout"
    except (KeyError, OSError, ValueError):
        return "provider_unavailable"


@contextmanager
def watch_focus(pid, window):
    """Track delivered foreground changes without querying any foreign HWND."""
    if foreground_owned_client(pid) != window:
        raise OSError("unowned_focus")
    u = C.WinDLL("user32", use_last_error=True)
    callback = C.WINFUNCTYPE(None, W.HANDLE, W.DWORD, W.HWND, W.LONG, W.LONG, W.DWORD, W.DWORD)
    u.SetWinEventHook.argtypes = [W.DWORD, W.DWORD, W.HMODULE, callback, W.DWORD, W.DWORD, W.DWORD]
    u.SetWinEventHook.restype = W.HANDLE
    u.UnhookWinEvent.argtypes, u.UnhookWinEvent.restype = [W.HANDLE], W.BOOL
    u.PeekMessageW.argtypes = [C.POINTER(W.MSG), W.HWND, W.UINT, W.UINT, W.UINT]
    u.PeekMessageW.restype = W.BOOL
    u.DispatchMessageW.argtypes, u.DispatchMessageW.restype = [C.POINTER(W.MSG)], W.LPARAM
    lost = False

    @callback
    def focus(_hook, event, hwnd, *_):
        # Global foreground event comparison only. Never read another
        # process's pid, title or provider; observe local focus changes too.
        nonlocal lost
        if event == 0x8005 or hwnd != window:  # EVENT_OBJECT_FOCUS
            lost = True

    message = W.MSG()
    hooks = []

    def intact():
        for _ in range(128):
            if not u.PeekMessageW(C.byref(message), None, 0, 0, 1):  # PM_REMOVE
                return not lost and foreground_owned_client(pid) == window
            u.DispatchMessageW(C.byref(message))
        return False

    try:
        # EVENT_SYSTEM_FOREGROUND (global) and EVENT_OBJECT_FOCUS (owned
        # child only). OUTOFCONTEXT callbacks are delivered on this thread
        # when its bounded message pump runs; no hook DLL is loaded.
        for event, source in ((3, 0), (0x8005, pid)):
            hook = u.SetWinEventHook(event, event, None, focus, source, 0, 0)
            if not hook:
                raise OSError("focus_watch_unavailable")
            hooks.append(hook)
        yield intact
    finally:
        if not all([u.UnhookWinEvent(hook) for hook in reversed(hooks)]):
            raise OSError("focus_watch_cleanup_unavailable")

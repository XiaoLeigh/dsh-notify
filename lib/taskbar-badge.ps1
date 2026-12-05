# taskbar-badge.ps1 - numbered "unread" badge on the DeepSeek Harness taskbar button.
#
# Windows has no cross-process badge API, but ITaskbarList3::SetOverlayIcon is
# callable from any process for any window that owns a taskbar button, so we
# borrow the running app's window handle instead of asking DSH to do it.
#
#   -Action bump   count unread notifications (only while the window is in the
#                  background) and repaint the badge
#   -Action clear  drop the badge and reset the counter
#   -Action set    force a specific count (for manual testing)
#
# The counter lives in %TEMP%\dsh-notify-badge.txt so the short-lived helper
# processes share it.
param(
  [ValidateSet('bump', 'clear', 'set')] [string] $Action = 'bump',
  [int] $Count = 0,
  [string] $ProcessName = 'DeepSeek Harness'
)

$ErrorActionPreference = 'Stop'
$logPath = Join-Path $env:TEMP 'dsh-notify.log'
$statePath = Join-Path $env:TEMP 'dsh-notify-badge.txt'

function Note([string] $text) {
  try {
    $line = '{0} badge {1}' -f (Get-Date -Format 'HH:mm:ss'), $text
    [System.IO.File]::AppendAllText($logPath, $line + [Environment]::NewLine)
  } catch { }
}

function Read-Count {
  try {
    if (Test-Path -LiteralPath $statePath) {
      return [int] (([System.IO.File]::ReadAllText($statePath)).Trim())
    }
  } catch { }
  return 0
}

function Write-Count([int] $value) {
  try {
    [System.IO.File]::WriteAllText($statePath, [string] $value)
  } catch { }
}

function Get-DshWindow {
  $proc = Get-Process -Name $ProcessName -ErrorAction SilentlyContinue |
    Where-Object { $_.MainWindowHandle -ne [IntPtr]::Zero } |
    Select-Object -First 1
  if ($null -eq $proc) { return [IntPtr]::Zero }
  return [IntPtr] $proc.MainWindowHandle
}

if (-not ('DshNotify.Badge' -as [type])) {
  Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;

namespace DshNotify {
[ComImport, Guid("ea1afb91-9e28-4b86-90e9-9e9f8a5eefaf"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
public interface ITaskbarList3 {
  void HrInit();
  void AddTab(IntPtr hwnd);
  void DeleteTab(IntPtr hwnd);
  void ActivateTab(IntPtr hwnd);
  void SetActiveAlt(IntPtr hwnd);
  void MarkFullscreenWindow(IntPtr hwnd, [MarshalAs(UnmanagedType.Bool)] bool fFullscreen);
  void SetProgressValue(IntPtr hwnd, ulong ullCompleted, ulong ullTotal);
  void SetProgressState(IntPtr hwnd, int tbpFlags);
  void RegisterTab(IntPtr hwndTab, IntPtr hwndMDI);
  void UnregisterTab(IntPtr hwndTab);
  void SetTabOrder(IntPtr hwndTab, IntPtr hwndInsertBefore);
  void SetTabActive(IntPtr hwndTab, IntPtr hwndInsertBefore, int dwReserved);
  void ThumbBarAddButtons(IntPtr hwnd, uint cButtons, IntPtr pButtons);
  void ThumbBarUpdateButtons(IntPtr hwnd, uint cButtons, IntPtr pButtons);
  void ThumbBarSetImageList(IntPtr hwnd, IntPtr himl);
  void SetOverlayIcon(IntPtr hwnd, IntPtr hIcon, [MarshalAs(UnmanagedType.LPWStr)] string pszDescription);
  void SetThumbnailTooltip(IntPtr hwnd, [MarshalAs(UnmanagedType.LPWStr)] string pszTip);
  void SetThumbnailClip(IntPtr hwnd, IntPtr prcClip);
}

[ComImport, Guid("56FDF344-FD6D-11d0-958A-006097C9A090"), ClassInterface(ClassInterfaceType.None)]
public class TaskbarList { }

public static class Badge {
  [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();

  // Returns the HRESULT so the caller can tell "accepted" from "ignored".
  public static int SetOverlay(IntPtr hwnd, IntPtr hIcon, string description) {
    try {
      var list = (ITaskbarList3) new TaskbarList();
      list.HrInit();
      list.SetOverlayIcon(hwnd, hIcon, description ?? "");
      return 0;
    } catch (Exception error) {
      return error.HResult;
    }
  }
}
}
'@
}

# 32x32 is what Windows asks overlay icons to be; it downscales for the 16px
# taskbar slot and keeps the digit legible on high-DPI displays.
function New-BadgeIcon([string] $text) {
  Add-Type -AssemblyName System.Drawing
  $size = 32
  $bmp = New-Object System.Drawing.Bitmap $size, $size
  $g = [System.Drawing.Graphics]::FromImage($bmp)
  try {
    $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $g.TextRenderingHint = [System.Drawing.Text.TextRenderingHint]::AntiAliasGridFit
    $g.Clear([System.Drawing.Color]::Transparent)

    $red = [System.Drawing.Color]::FromArgb(255, 229, 72, 77)
    $brush = New-Object System.Drawing.SolidBrush $red
    $g.FillEllipse($brush, 1, 1, $size - 2, $size - 2)
    $brush.Dispose()

    # A hairline light rim keeps the dot readable against a light taskbar.
    $pen = New-Object System.Drawing.Pen ([System.Drawing.Color]::FromArgb(80, 255, 255, 255)), 1.5
    $g.DrawEllipse($pen, 1, 1, $size - 3, $size - 3)
    $pen.Dispose()

    $pixels = switch ($text.Length) { 1 { 20 } 2 { 15 } default { 12 } }
    $font = New-Object System.Drawing.Font 'Segoe UI', $pixels, ([System.Drawing.FontStyle]::Bold), ([System.Drawing.GraphicsUnit]::Pixel)
    $format = New-Object System.Drawing.StringFormat
    $format.Alignment = [System.Drawing.StringAlignment]::Center
    $format.LineAlignment = [System.Drawing.StringAlignment]::Center
    $rect = New-Object System.Drawing.RectangleF 0, 0, $size, $size
    $g.DrawString($text, $font, [System.Drawing.Brushes]::White, $rect, $format)
    $font.Dispose()
    $format.Dispose()

    return $bmp.GetHicon()
  } finally {
    $g.Dispose()
    $bmp.Dispose()
  }
}

$hwnd = Get-DshWindow
if ($hwnd -eq [IntPtr]::Zero) {
  Note 'no window, skipped'
  exit 0
}

$isForeground = ([DshNotify.Badge]::GetForegroundWindow() -eq $hwnd)

if ($Action -eq 'clear') {
  Write-Count 0
  [void][DshNotify.Badge]::SetOverlay($hwnd, [IntPtr]::Zero, '')
  Note 'cleared'
  exit 0
}

if ($Action -eq 'set') {
  $unread = $Count
} elseif ($isForeground) {
  # The user is looking at DSH: nothing is unread, drop any stale badge.
  $unread = 0
} else {
  $unread = (Read-Count) + 1
}

if ($unread -le 0) {
  Write-Count 0
  $hr = [DshNotify.Badge]::SetOverlay($hwnd, [IntPtr]::Zero, '')
  Note ('empty, cleared hr=' + $hr)
  exit 0
}

Write-Count $unread
$label = if ($unread -gt 9) { '9+' } else { [string] $unread }
$icon = New-BadgeIcon $label
$hr = [DshNotify.Badge]::SetOverlay($hwnd, $icon, "$unread unread notification(s)")
Note ('shown=' + $label + ' fg=' + $isForeground + ' hwnd=' + $hwnd + ' hr=' + $hr)
' focus-window.vbs - run focus-window.ps1 without flashing a console window.
'
' The toast's click action is a protocol handler, which Windows starts from
' Explorer. A handler pointing straight at powershell.exe always creates a
' console window for a split second (that is a console-subsystem app), even
' with -WindowStyle Hidden.
'
' wscript.exe is a GUI-subsystem host, so nothing is created on screen and the
' PowerShell child is started with window style 0 (hidden).
Option Explicit

Dim shell, fso, here, target, command, index
Set shell = CreateObject("WScript.Shell")
Set fso = CreateObject("Scripting.FileSystemObject")

here = fso.GetParentFolderName(WScript.ScriptFullName)
target = here & "\focus-window.ps1"

command = "powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass" & _
          " -WindowStyle Hidden -File """ & target & """"

' Forward the activation URI (dshnotify://focus) so the script can tell which
' notification was clicked; it ignores the value today but keeps the contract.
For index = 0 To WScript.Arguments.Count - 1
  command = command & " """ & WScript.Arguments(index) & """"
Next

' 0 = hidden window, False = do not wait for the script to finish.
shell.Run command, 0, False
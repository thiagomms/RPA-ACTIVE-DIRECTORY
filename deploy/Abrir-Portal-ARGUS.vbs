' Portal ARGUS - Operacional (copia local em OPERACIONAL\ARGUS)
Set fso = CreateObject("Scripting.FileSystemObject")
Set ws = CreateObject("WScript.Shell")

Function TryLaunchPortal(rootPath)
    Dim launcher
    launcher = rootPath & "\scripts\Portal-Acessos-Admin.exe"
    If fso.FileExists(launcher) Then
        ws.Run """" & launcher & """", 1, False
        TryLaunchPortal = True
        Exit Function
    End If
    launcher = rootPath & "\scripts\Portal-Acessos-Admin.vbs"
    If fso.FileExists(launcher) Then
        ws.Run """" & launcher & """", 0, False
        TryLaunchPortal = True
    Else
        TryLaunchPortal = False
    End If
End Function

baseDir = fso.GetParentFolderName(WScript.ScriptFullName)

If TryLaunchPortal(baseDir) Then
    WScript.Quit 0
End If

MsgBox "Nao foi possivel abrir o portal ARGUS." & vbCrLf & vbCrLf & _
       "Pasta testada:" & vbCrLf & baseDir & vbCrLf & vbCrLf & _
       "Peça ao TI executar Publish-PortalParaOperacional.ps1" & vbCrLf & _
       "ou verifique permissao em OPERACIONAL\ARGUS.", _
       vbCritical, "Portal ARGUS - BSB"
WScript.Quit 1

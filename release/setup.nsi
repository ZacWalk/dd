; The per-user setup of a small application: one exe, its notices and a Start menu shortcut, in
; %LOCALAPPDATA%\Programs\<name>, without administrator rights. release.ps1 compiles it once for each application
; apps.json gives a "setup", and writes APP_INCLUDE, which defines:
;   APP_NAME, APP_KEY, APP_EXE, APP_STEM, APP_VERSION, APP_VERSION4, APP_URL, APP_EXIT_HINT, APP_ICON, APP_SIZE,
;   STAGE_DIR, OUTPUT_FILE, WIZARD_IMAGE and HEADER_IMAGE; APP_STARTUP where it can start at sign-in; SIGN_COMMAND
;   where it is signed; and the macro RemoveAppData.
Unicode True
!include "MUI2.nsh"
!include "WinVer.nsh"
!include "x64.nsh"
!include "Sections.nsh"
!include "${APP_INCLUDE}"

!define UNINSTALL_KEY "Software\Microsoft\Windows\CurrentVersion\Uninstall\${APP_KEY}"
!define RUN_KEY "Software\Microsoft\Windows\CurrentVersion\Run"
!define APPROVED_KEY "Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run"

Name "${APP_NAME}"
OutFile "${OUTPUT_FILE}"
InstallDir "$LOCALAPPDATA\Programs\${APP_NAME}"
InstallDirRegKey HKCU "${UNINSTALL_KEY}" "InstallLocation"
RequestExecutionLevel user
SetCompressor /SOLID lzma
AllowSkipFiles off
BrandingText "${APP_NAME} ${APP_VERSION}"

VIProductVersion "${APP_VERSION4}"
VIAddVersionKey "ProductName" "${APP_NAME}"
VIAddVersionKey "ProductVersion" "${APP_VERSION}"
VIAddVersionKey "FileDescription" "${APP_NAME} Setup"
VIAddVersionKey "FileVersion" "${APP_VERSION4}"
VIAddVersionKey "CompanyName" "Zac Walker"
VIAddVersionKey "LegalCopyright" "Copyright (c) Zac Walker"

!define MUI_ICON "${APP_ICON}"
!define MUI_UNICON "${APP_ICON}"
!define MUI_HEADERIMAGE
!define MUI_HEADERIMAGE_RIGHT
!define MUI_HEADERIMAGE_BITMAP "${HEADER_IMAGE}"
!define MUI_HEADERIMAGE_UNBITMAP "${HEADER_IMAGE}"
!define MUI_WELCOMEFINISHPAGE_BITMAP "${WIZARD_IMAGE}"
!define MUI_ABORTWARNING
!define MUI_COMPONENTSPAGE_NODESC
!define MUI_WELCOMEPAGE_TEXT "This installs ${APP_NAME} ${APP_VERSION} for you alone, without administrator rights, and adds it to the Start menu."
!define MUI_FINISHPAGE_RUN "$INSTDIR\${APP_EXE}"
!insertmacro MUI_PAGE_WELCOME
!ifdef APP_STARTUP
    !insertmacro MUI_PAGE_COMPONENTS
!endif
!insertmacro MUI_PAGE_INSTFILES
!insertmacro MUI_PAGE_FINISH
!insertmacro MUI_UNPAGE_COMPONENTS
!insertmacro MUI_UNPAGE_INSTFILES
!insertmacro MUI_LANGUAGE "English"

!ifdef SIGN_COMMAND
    !uninstfinalize '${SIGN_COMMAND} "%1"' = 0
!endif

; A running exe cannot be opened for writing. The user closes it: setup never ends a process.
!macro WaitUntilClosed Label
    ${Label}:
    ${If} ${FileExists} "$INSTDIR\${APP_EXE}"
        ClearErrors
        FileOpen $0 "$INSTDIR\${APP_EXE}" a
        ${If} ${Errors}
            MessageBox MB_RETRYCANCEL|MB_ICONEXCLAMATION "${APP_NAME} is running or its file is in use.$\r$\n$\r$\nTo close it, ${APP_EXIT_HINT}. Then choose Retry." /SD IDCANCEL IDRETRY ${Label}
            DetailPrint "${APP_NAME} is in use."
            Abort "${APP_NAME} is in use. Nothing was changed."
        ${EndIf}
        FileClose $0
    ${EndIf}
!macroend

Section "${APP_NAME}" SectionApp
    SectionIn RO
    !insertmacro WaitUntilClosed retry_install

    ClearErrors
    SetOutPath "$INSTDIR\Licenses"
    Delete "$INSTDIR\Licenses\*.*"
    SetOutPath "$INSTDIR"
    File /r "${STAGE_DIR}\*.*"
    WriteUninstaller "$INSTDIR\Uninstall.exe"
    CreateShortcut "$SMPROGRAMS\${APP_NAME}.lnk" "$INSTDIR\${APP_EXE}"

    WriteRegStr HKCU "${UNINSTALL_KEY}" "DisplayName" "${APP_NAME}"
    WriteRegStr HKCU "${UNINSTALL_KEY}" "DisplayVersion" "${APP_VERSION}"
    WriteRegStr HKCU "${UNINSTALL_KEY}" "Publisher" "Zac Walker"
    WriteRegStr HKCU "${UNINSTALL_KEY}" "DisplayIcon" "$INSTDIR\${APP_EXE}"
    WriteRegStr HKCU "${UNINSTALL_KEY}" "InstallLocation" "$INSTDIR"
    WriteRegStr HKCU "${UNINSTALL_KEY}" "UninstallString" '"$INSTDIR\Uninstall.exe"'
    WriteRegStr HKCU "${UNINSTALL_KEY}" "QuietUninstallString" '"$INSTDIR\Uninstall.exe" /S'
    WriteRegStr HKCU "${UNINSTALL_KEY}" "URLInfoAbout" "${APP_URL}"
    WriteRegDWORD HKCU "${UNINSTALL_KEY}" "EstimatedSize" ${APP_SIZE}
    WriteRegDWORD HKCU "${UNINSTALL_KEY}" "NoModify" 1
    WriteRegDWORD HKCU "${UNINSTALL_KEY}" "NoRepair" 1
    ${If} ${Errors}
        Abort "${APP_NAME} could not be installed completely."
    ${EndIf}
SectionEnd

!ifdef APP_STARTUP
Section /o "Start ${APP_NAME} when I sign in" SectionStartup
SectionEnd

; Ticked or not, the entry ends as the box says.
Section "-Startup"
    ${If} ${SectionIsSelected} ${SectionStartup}
        WriteRegStr HKCU "${RUN_KEY}" "${APP_KEY}" '"$INSTDIR\${APP_EXE}"'
    ${Else}
        DeleteRegValue HKCU "${RUN_KEY}" "${APP_KEY}"
        DeleteRegValue HKCU "${APPROVED_KEY}" "${APP_KEY}"
    ${EndIf}
SectionEnd
!endif

Function .onInit
    ${IfNot} ${AtLeastWin10}
        MessageBox MB_OK|MB_ICONSTOP "${APP_NAME} needs Windows 10 or later." /SD IDOK
        SetErrorLevel 1
        Abort
    ${EndIf}
    ${If} ${IsNativeARM64}
        ${IfNot} ${AtLeastBuild} 22000
            MessageBox MB_OK|MB_ICONSTOP "${APP_NAME} needs Windows 11 on an ARM64 PC." /SD IDOK
            SetErrorLevel 1
            Abort
        ${EndIf}
    ${ElseIfNot} ${IsNativeAMD64}
        MessageBox MB_OK|MB_ICONSTOP "${APP_NAME} needs 64-bit Windows." /SD IDOK
        SetErrorLevel 1
        Abort
    ${EndIf}
    !ifdef APP_STARTUP
        ReadRegStr $0 HKCU "${RUN_KEY}" "${APP_KEY}"
        ${If} $0 != ""
            !insertmacro SelectSection ${SectionStartup}
        ${EndIf}
    !endif
FunctionEnd

Section "un.${APP_NAME}"
    SectionIn RO
    !insertmacro WaitUntilClosed retry_uninstall

    ClearErrors
    Delete "$INSTDIR\${APP_EXE}"
    ${If} ${Errors}
        Abort "${APP_NAME} could not be removed."
    ${EndIf}
    Delete "$INSTDIR\README.txt"
    Delete "$INSTDIR\LICENSE.txt"
    Delete "$INSTDIR\SOURCE.txt"
    Delete "$INSTDIR\Licenses\*.*"
    RMDir "$INSTDIR\Licenses"
    Delete "$INSTDIR\${APP_STEM}.log"
    Delete "$INSTDIR\${APP_STEM}.previous.log"
    Delete "$SMPROGRAMS\${APP_NAME}.lnk"
    !ifdef APP_STARTUP
        DeleteRegValue HKCU "${RUN_KEY}" "${APP_KEY}"
        DeleteRegValue HKCU "${APPROVED_KEY}" "${APP_KEY}"
    !endif
    DeleteRegKey HKCU "${UNINSTALL_KEY}"
    Delete "$INSTDIR\Uninstall.exe"
    SetOutPath "$TEMP"
    RMDir "$INSTDIR"
SectionEnd

Section /o "un.Remove my settings and history"
    !insertmacro RemoveAppData
SectionEnd

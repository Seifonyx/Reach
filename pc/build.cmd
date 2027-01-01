@echo off
rem Builds Reach.exe with the C# compiler that comes with Windows. Nothing to install.
set FW=C:\Windows\Microsoft.NET\Framework64\v4.0.30319
cd /d "%~dp0"
"%FW%\csc.exe" /nologo /target:winexe /codepage:65001 /unsafe /optimize+ /platform:x64 /warnaserror /out:Reach.new.exe /win32icon:Reach.ico /win32manifest:Reach.manifest ^
  /resource:src\Window.xaml,Window.xaml /resource:Reach.ico,Reach.ico ^
  /r:"%FW%\WPF\PresentationFramework.dll" /r:"%FW%\WPF\PresentationCore.dll" /r:"%FW%\WPF\WindowsBase.dll" /r:System.Xaml.dll /r:System.Windows.Forms.dll /r:System.Drawing.dll /r:System.Core.dll /r:System.Security.dll /r:System.ServiceProcess.dll /r:Microsoft.CSharp.dll ^
  src\*.cs
if errorlevel 1 exit /b 1
rem A running copy is moved aside, so building never stops it.
del /q Reach.old-*.exe 2>nul
if exist Reach.exe ren Reach.exe Reach.old-%RANDOM%.exe
ren Reach.new.exe Reach.exe
echo Reach.exe is built

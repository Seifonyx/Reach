@echo off
rem Builds and runs the PC's tests. "test.cmd bench real" measures this PC (see tests\Tests.cs).
cd /d "%~dp0"
if not exist out mkdir out
C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe /nologo /codepage:65001 /unsafe /optimize+ /platform:x64 /warnaserror /out:out\tests.exe /r:System.Security.dll /r:System.Core.dll /r:System.Drawing.dll /r:System.Windows.Forms.dll /r:Microsoft.CSharp.dll /r:System.ServiceProcess.dll ^
  tests\Tests.cs src\Com.cs src\Crypt.cs src\Noise.cs src\Wire.cs src\Store.cs src\Host.cs src\Input.cs src\Air.cs src\Encoder.cs src\Video.cs src\Meet.cs src\Desk.cs src\Files.cs src\Apps.cs src\Clip.cs src\Sound.cs src\Core.cs src\Service.cs
if errorlevel 1 exit /b 1
out\tests.exe %*

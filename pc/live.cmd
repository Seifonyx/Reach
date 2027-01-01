@echo off
rem The phone's own code (in WSL) against the real PC program: pairing, opening, the picture, clicks. Takes 15 s.
rem Run test.cmd and "wsl bash ios/test.sh build" first. It uses a made picture and presses nothing on this PC.
cd /d "%~dp0"
node live.js

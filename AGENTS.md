# Reach

Controls the owner's Windows PC from their iPhone, to take AnyDesk's place: live screen, mouse, keyboard; later sound,
files, shared copy and paste, volume, lock, sleep, starting apps. "Reach" is a working name. AnyDesk stays installed until the
owner says this does the job. `BRIEF.md` (the task as it was given) and `NOTES.local.md` (what is
known about the owner's PC and line, and the plan for away from home) are only on the owner's PC. Never commit them: this project is public.

## Rules
- Ask the owner before: firewall or router changes, a Windows service, driver or anything that starts with Windows, prebuilt
  programs of others, making anything public, removing AnyDesk. Accounts, passwords and accepting terms are theirs.
- Nothing typed, copied or shown is ever logged, and no addresses. No personal details in code, commits or requests.
- Nothing works "on the phone" until the owner said so or `reach.log` shows it.
- Everything is free. Plain words in the app, dark graphite looks. One build per batch of changes.
- `pc/src/Wire.cs` and `ios/Core/Wire.swift` are the same format: change both, then run the live test.

## How it works
- Reach runs inside Tandem. What that means for an app is in `docs/apps-inside.md` of Tandem's repository (on the owner's PC: `D:/Development/Projects/Tandem/docs/apps-inside.md`). Go by it.
- One UDP socket at the PC, port 47800. Packets: pairing (NNpsk0), opening (IK), then AES-256-GCM with a counter. The
  handshakes are Noise's, with SHA-256 of the shared X as DH because Windows hands out nothing else. Both sides' own code
  checks the other's in `pc/live.cmd`.
- Who isn't paired gets no answer at all. A recorded greeting can't end a running connection: the first sealed packet decides.
- Pairing is a typed code (80 random bits, 5 minutes, once). No QR code yet: Tandem has the camera's permission text, but the camera hasn't been tried in Reach.
- The phone finds the PC by greeting its last address, then every address of the Wi-Fi. No Bonjour: Tandem's process lists only a few service names.
- Video: Desktop Duplication, the chip's converter to NV12, the AMD H.264 encoder through Media Foundation, pieces of 1150 bytes. The phone asks
  again for missing ones and for a whole picture after 400 ms. `Pace` sets the bit rate from loss and waiting time. The AMD encoder ignores a new
  mean rate unless the maximum rate and buffer are set too (measured).
- The pointer isn't in the picture: its place and shape are sent and the phone draws it.
- The PC program is C# 5 (Windows' own `csc.exe`), calls COM by method table slots (`Com.cs`), and keeps its key and the phones in
  `%USERPROFILE%\.reach\keys.dat` (DPAPI). The log is `reach.log` beside it. Not in AppData: what a Claude session writes there only it can see.
- Away from home (`pc/src/Meet.cs`, `ios/Core/Meet.swift`): the PC listens at a secret place on two free message services (ntfy.sh, ntfy.adminforge.de).
  The phone asks STUN servers for its own address, leaves it there sealed, the PC answers with its own, and both send first. Everything after that goes
  directly. Places and seal come from both lasting keys. Each service sees sealed text and both internet addresses, no more. ntfy.sh allows 250
  messages a day for one address, so the phone waits longer after each failed try (60 s at most).
- Pairing works from outside too: while a code is shown the PC also listens at a place made from the code.
- A network that gives a new door to everybody: the phone opens 220 sockets and the PC guesses 2000 doors.
- From outside the bit rate starts at 2.5 Mbit/s and ends at 8 (mobile data); below 1.8 the picture becomes 1280x720 at 30, above 4.5 full size again. The rate goes up only when it is used.
- iOS doesn't tell Reach that it was left, Tandem does (`ios/App/Rest.swift`): two Darwin notifications, and `hidden` in `.tandem-state` behind another app.
  Then no pictures are sent. A paused app may hear it late or never, so the PC ends a silent connection after 8 s, and the phone opens a new one after
  3 s of silence (5 s from outside).

## Limits known so far
- Sign-in screen and lock screen: Windows gives them only to a service. The phone says so instead of showing black.
- Windows that run as administrator (Task Manager) take no input from a program that doesn't.
- Away from home needs Reach open and the PC awake and signed in. No relay: when no direct way is found the phone says so. IPv4 only.
- HDR, a turned screen and a second screen aren't handled: the first screen is shown.

## Why not an existing app
RustDesk (AGPL-3.0) has a free iPhone app with files and most of the list, Sunshine with Moonlight (GPL-3.0) is the smoothest
for games but has no files. Both need a prebuilt Windows program with a service. Own code was chosen for one app that does the whole list inside Tandem.

## Build and test
- `pc\build.cmd` makes `pc\Reach.exe`; a running copy is moved aside. `pc\test.cmd` tests (2 s). `pc\out\tests.exe bench real` measures this PC (numbers only).
- `wsl bash ios/test.sh` tests the phone's core (3 s). `wsl bash ios/test.sh build`, then `pc\live.cmd` runs it against the PC program.
  Both listen on their own machine only and are joined through a pipe. Never let a test listen on anything but loopback: Windows then asks the
  owner about its firewall (it did on 1 January 2027, and made two rules by itself that block `tests.exe`; leave them).
- From outside: `Reach.exe -trial <folder>` shows a made picture to a made-up phone (key in `<folder>\key.txt`, a pairing code in `code.txt`, Reach itself closed), and `coretest away <key or code> <seconds>`
  on a machine elsewhere connects to it. `coretest ears` tries the message services.
- The app: push, and `.github/workflows/ios.yml` builds the unsigned .ipa and runs it on a simulator (`-demo` plays `sample.h264`, a made picture
  from the PC's encoder). `gh run download` gives `Reach.ipa`, `results.txt` and the screenshots.
- `ci/icon.ps1` draws the icon. `pc\shortcut.ps1` puts Reach into the Start menu, with `-Startup` also at sign-in (the owner said yes on 1 January 2027; run it in the owner's terminal, not in a Claude session's shell).
- `pc\tests\window-test.ps1` (30 s) closes and opens Reach like a person does. On 1 January 2027 its window sat at -32000,-32000, so it looked as if it
  didn't open. What moved it isn't known; opening brings it back and logs `the window was off the screen`.

## Measured on 1 January 2027, on the owner's laptop
Made picture, 1920x1080: 58 to 60 a second, encoded in 8 ms, ready to send 10 to 11 ms after the change. Real screen: ready after 18 ms. Whole at the
phone's code in WSL: 12 ms. On the real iPhone: not measured yet.

## Letting the phone in, and releases
- `pc\allow.ps1` (administrator) adds the one firewall rule and marks the Wi-Fi as Private; `-Undo` takes both back. The rule goes by the path
  of `pc\Reach.exe`. Starting Reach.exe from another place makes Windows ask.
- A release: the version in `ios/project.yml`, a push, and after a run that passed `gh release create v<version> Reach.ipa`. The first time it is
  installed from the .ipa's address. From then on tell the owner: close Reach, then tap Update in Tandem, or wait.
